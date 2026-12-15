import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'prompts/agent_prompts.dart';

/// Output of [MemoryTurnRecorder.recordAssistantStep] carrying both canonical
/// Ring 2 [CanonicalToolCall] objects and Ring 3 wire-formatted tool call maps ([D-1313]).
class RecordedAssistantStep {
  const RecordedAssistantStep({
    required this.canonicalCalls,
    required this.wireToolCalls,
  });

  final List<CanonicalToolCall> canonicalCalls;
  final List<Map<String, dynamic>> wireToolCalls;
}

/// Unified Ring 2 (`LeadAgent`) and Ring 3 (`IsolateWorkerHost`) memory turn
/// recorder consolidating the 5 shared virtual context memory operations ([D-1313]).
class MemoryTurnRecorder {
  const MemoryTurnRecorder();

  /// Step 1: Waits through any active `SIGSTOP` suspension and injects queued
  /// `SIGCONT` constraint text either into Segment 2 (before prompt commit) or
  /// as a committed Segment 1 user turn (after prompt commit) ([D-312], [D-313]).
  ///
  /// Returns `false` if the process was cancelled or terminated while suspended.
  Future<bool> awaitSuspendAndInjectConstraints(
    ProcessControlBlock pcb, {
    required bool isPromptCommitted,
    required String fallbackUserInput,
    CancellationToken? cancelToken,
    void Function()? onPaused,
    void Function()? onResumed,
    bool Function()? isTerminated,
  }) async {
    if (pcb.suspendController.isSuspended) {
      onPaused?.call();
      await pcb.suspendController.waitIfSuspended(
        pcb: pcb,
        cancelToken: cancelToken,
      );
      if ((isTerminated?.call() ?? false) ||
          (cancelToken?.isCancelled ?? false)) {
        return false;
      }
      onResumed?.call();
    }

    final injectedConstraint =
        pcb.suspendController.drainPendingConstraintText();
    if (injectedConstraint != null && injectedConstraint.isNotEmpty) {
      if (!isPromptCommitted) {
        final baseInput =
            pcb.memory.ephemeralSegment.currentUserInput ?? fallbackUserInput;
        pcb.memory.ephemeralSegment.currentUserInput =
            AgentPrompts.formatSigcontConstraint(
          baseInput: baseInput,
          constraint: injectedConstraint,
        );
      } else {
        pcb.memory.appendUserTurn(
          AgentPrompts.formatSigcontConstraint(
            constraint: injectedConstraint,
          ),
        );
      }
    }
    return true;
  }

  /// Step 2: Commits the Segment 2 ephemeral user prompt and attached images
  /// (plus optional dynamic context summary) into Segment 1 once the first
  /// `sys_llm_chat` succeeds, clearing Segment 2 afterwards ([D-1313], [D-1703] Guard 3).
  ///
  /// On subsequent ReAct steps (`alreadyCommitted == true`), never appends a
  /// duplicate user turn to Segment 1; if `pagedInImages` were projected on
  /// this step via `sys_mem_pagein`, immediately clears `pagedInImages` and
  /// invalidates the prompt-token anchor so KV Prefix Cache stays intact.
  bool commitInitialUserPromptIfNeeded(
    VirtualContextMemory memory, {
    required bool alreadyCommitted,
    required String fallbackUserInput,
  }) {
    if (alreadyCommitted) {
      if (memory.ephemeralSegment.pagedInImages.isNotEmpty) {
        memory.ephemeralSegment.clearPagedInImages();
        memory.invalidateTokenAnchor();
      }
      return true;
    }
    final dynSummary = memory.ephemeralSegment.dynamicContextSummary?.trim();
    final baseInput =
        memory.ephemeralSegment.currentUserInput ?? fallbackUserInput;
    final committedInput = (dynSummary != null && dynSummary.isNotEmpty)
        ? (baseInput.isNotEmpty ? '$dynSummary\n\n$baseInput' : dynSummary)
        : baseInput;
    final committedImages = memory.ephemeralSegment.currentUserImages;
    final hadPagedIn = memory.ephemeralSegment.pagedInImages.isNotEmpty;
    memory.appendUserTurn(committedInput, images: committedImages);
    memory.ephemeralSegment.clearAllEphemeral();
    if (committedImages.isNotEmpty || hadPagedIn) {
      memory.invalidateTokenAnchor();
    }
    return true;
  }

  /// Step 3: Assigns canonical `sc_XXXX` tool call IDs, appends the
  /// [CanonicalAssistantTurn] into [memory], and returns both canonical calls
  /// and wire-serialized tool call maps for Ring 3 children.
  RecordedAssistantStep recordAssistantStep(
    VirtualContextMemory memory,
    Map<String, dynamic> responsePayload, {
    required ModelIdentifier model,
    required int Function() nextCallSeq,
  }) {
    final rawToolCalls =
        (responsePayload['toolCalls'] as List<dynamic>?) ?? const <dynamic>[];
    final canonicalCalls = <CanonicalToolCall>[];
    final wireToolCalls = <Map<String, dynamic>>[];

    for (final item in rawToolCalls) {
      if (item is! Map) {
        continue;
      }
      final tcMap = Map<String, dynamic>.from(item);
      final tcName = (tcMap['name'] as String?) ?? '';
      final rawArgs = tcMap['arguments'];
      final tcArgs = rawArgs is Map
          ? Map<String, dynamic>.from(rawArgs)
          : const <String, dynamic>{};
      final callId = 'sc_${nextCallSeq().toString().padLeft(4, '0')}';
      canonicalCalls.add(
        CanonicalToolCall(
          canonicalCallId: callId,
          name: tcName,
          arguments: tcArgs,
        ),
      );
      wireToolCalls.add(<String, dynamic>{
        'id': tcMap['id'] ?? callId,
        'canonicalCallId': callId,
        'name': tcName,
        'arguments': tcArgs,
      });
    }

    memory.appendAssistantTurn(
      CanonicalAssistantTurn(
        originProvider: model.provider.id,
        originModel: model.modelName,
        content: (responsePayload['content'] as String?) ?? '',
        thoughtText: responsePayload['thoughtText'] as String?,
        rawReasoningDetails: responsePayload['rawReasoningDetails'],
        toolCalls: canonicalCalls,
      ),
    );

    return RecordedAssistantStep(
      canonicalCalls: canonicalCalls,
      wireToolCalls: wireToolCalls,
    );
  }

  /// Step 4: Records a tool execution result into [memory] with deterministic
  /// [CleanPageSourceMeta] attached for reproducible read-only syscalls.
  void recordToolResult(
    VirtualContextMemory memory, {
    required String callId,
    required String toolName,
    required Map<String, dynamic> args,
    required SyscallResult<Map<String, dynamic>> result,
  }) {
    final resultText = result.ok
        ? jsonEncode(result.value ?? const <String, dynamic>{})
        : result.error!.toJsonString();
    final cleanSource = (result.ok && result.value != null)
        ? buildCleanPageSourceMeta(
            CanonicalToolCall(
              canonicalCallId: callId,
              name: toolName,
              arguments: args,
            ),
            result.value!,
          )
        : null;
    memory.appendToolResultTurn(
      CanonicalToolResultTurn(
        canonicalCallId: callId,
        toolName: toolName,
        content: resultText,
        isError: !result.ok,
      ),
      cleanSource: cleanSource,
    );
  }

  /// Step 5: Appends synthetic error tool results for unexecuted trailing tool
  /// calls to maintain strict 1:1 `tool_call_id` pairing on abort, quota overrun,
  /// or structured turn suspension ([D-207], [D-214], [D-817]).
  void appendAbortedToolResults(
    VirtualContextMemory memory,
    List<CanonicalToolCall> remainingCalls,
    SyscallError abortError, {
    bool wrapInEnvelope = false,
  }) {
    final content = wrapInEnvelope
        ? jsonEncode(<String, dynamic>{
            'ok': false,
            'error': abortError.toJson(),
          })
        : abortError.toJsonString();
    for (final remaining in remainingCalls) {
      memory.appendToolResultTurn(
        CanonicalToolResultTurn(
          canonicalCallId: remaining.canonicalCallId,
          toolName: remaining.name,
          content: content,
          isError: true,
        ),
      );
    }
  }

  /// Convenience overload for Ring 3 wire-formatted remaining tool call maps.
  void appendAbortedWireToolResults(
    VirtualContextMemory memory,
    List<Map<String, dynamic>> remainingWireCalls,
    SyscallError abortError,
  ) {
    final calls = <CanonicalToolCall>[
      for (final tc in remainingWireCalls)
        CanonicalToolCall(
          canonicalCallId: (tc['canonicalCallId'] as String?) ??
              (tc['id'] as String?) ??
              'sc_aborted',
          name: (tc['name'] as String?) ?? 'unknown',
          arguments: const <String, dynamic>{},
        ),
    ];
    appendAbortedToolResults(memory, calls, abortError);
  }

  /// Builds [CleanPageSourceMeta] for reproducible Read-Only syscalls ([D-202], [D-206], `OM-203`).
  ///
  /// Returns `null` for side-effecting, non-deterministic, or incomplete results
  /// so they remain Dirty Pages.
  static CleanPageSourceMeta? buildCleanPageSourceMeta(
    CanonicalToolCall tc,
    Map<String, dynamic> resultPayload,
  ) {
    switch (tc.name) {
      case 'sys_read_lines':
        final sha = (resultPayload['sha256'] as String?)?.trim();
        if (sha == null || sha.isEmpty) {
          return null;
        }
        final virtualPath = (resultPayload['path'] as String?) ??
            (tc.arguments['path'] as String?);
        final isSkill =
            virtualPath != null && virtualPath.startsWith('/skills');
        final rawModified = resultPayload['modifiedUtc'];
        final modifiedUtc = rawModified is String
            ? DateTime.tryParse(rawModified)?.toUtc()
            : null;
        final byteLength = (resultPayload['byteLength'] as num?)?.toInt();
        final startLine = (resultPayload['startLine'] as num?)?.toInt() ??
            (tc.arguments['startLine'] as num?)?.toInt();
        final endLine = (resultPayload['endLine'] as num?)?.toInt() ??
            (tc.arguments['endLine'] as num?)?.toInt();
        return CleanPageSourceMeta(
          sourceKind: isSkill
              ? CleanSourceKind.skillFile
              : CleanSourceKind.workspaceFile,
          syscallName: tc.name,
          replayArgs: tc.arguments,
          virtualPath: virtualPath,
          startLine: startLine,
          endLine: endLine,
          readSha256: sha,
          readModifiedUtc: modifiedUtc,
          readByteLength: byteLength,
        );
      case 'sys_skill_read':
        final sha = (resultPayload['sha256'] as String?)?.trim();
        if (sha == null || sha.isEmpty) {
          return null;
        }
        final virtualPath = (resultPayload['virtualPath'] as String?) ??
            (resultPayload['path'] as String?) ??
            (tc.arguments['path'] as String?);
        final rawModified = resultPayload['modifiedUtc'];
        final modifiedUtc = rawModified is String
            ? DateTime.tryParse(rawModified)?.toUtc()
            : null;
        final byteLength = (resultPayload['byteLength'] as num?)?.toInt();
        return CleanPageSourceMeta(
          sourceKind: CleanSourceKind.skillFile,
          syscallName: tc.name,
          replayArgs: tc.arguments,
          virtualPath: virtualPath,
          readSha256: sha,
          readModifiedUtc: modifiedUtc,
          readByteLength: byteLength,
        );
      case 'sys_jj_status':
      case 'sys_jj_log':
      case 'sys_jj_diff':
      case 'sys_jj_conflicts':
      case 'sys_glob':
      case 'sys_grep':
        var commitId = (resultPayload['commitId'] as String?)?.trim();
        if (commitId == null || commitId.isEmpty) {
          final wc = resultPayload['workingCopy'];
          if (wc is Map) {
            commitId = (wc['commit_id'] as String?)?.trim();
          }
        }
        if (commitId == null || commitId.isEmpty) {
          return null;
        }
        final opId = (resultPayload['opId'] as String?)?.trim();
        return CleanPageSourceMeta(
          sourceKind: CleanSourceKind.vcsSnapshot,
          syscallName: tc.name,
          replayArgs: tc.arguments,
          readCommitId: commitId,
          readOpId: (opId == null || opId.isEmpty) ? null : opId,
        );
      default:
        return null;
    }
  }
}
