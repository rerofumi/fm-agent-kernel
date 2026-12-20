import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_syscall_catalog.dart';

export 'acp_syscall_catalog.dart';

/// Actor identity metadata attached to `session/update._meta["fm_agent_os/actor"]` ([D-914]).
class AcpActorDescriptor {
  const AcpActorDescriptor({
    required this.personaId,
    required this.contextId,
    required this.runPhase,
  });

  final String personaId;
  final String contextId;
  final String runPhase;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'personaId': personaId,
        'contextId': contextId,
        'runPhase': runPhase,
      };
}

/// Stage 3/6 [SyscallHook] capturing syscall arguments and results for [AcpEventMapper]
/// with both eager and deferred (lazy) mapper resolution ([D-019], [D-1920]).
class AcpSyscallObserverHook extends BaseSyscallHook {
  AcpSyscallObserverHook(AcpEventMapper mapper) : _mapperProvider = (() => mapper);

  /// Creates an observer hook that resolves [AcpEventMapper] lazily per syscall invocation.
  AcpSyscallObserverHook.lazy(this._mapperProvider);

  final AcpEventMapper? Function() _mapperProvider;

  @override
  String get name => 'acp_syscall_observer';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (!context.isApprovalPrecheck &&
        context.pid == 1 &&
        context.syscallName != 'sys_llm_chat') {
      _mapperProvider()?.recordBeforeSyscall(context);
    }
    return const HookAllow();
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (!context.isApprovalPrecheck &&
        context.pid == 1 &&
        context.syscallName != 'sys_llm_chat') {
      _mapperProvider()?.recordAfterSyscall(context, result);
    }
  }
}

/// Maps [LeadAgent] loop events, [LlmDoneEvent]s, and syscall outputs into
/// ACP v1 `session/update` notifications without placing custom keys at root ([D-019], [D-1921]).
class AcpEventMapper {
  AcpEventMapper({
    required this.sessionId,
    required JsonRpcPeer peer,
    required VfsNamespace namespace,
    required JjTxContext jjContext,
    SecretRedactor? redactor,
    int contextWindowSize = 32768,
    AcpActorDescriptor? actor,
    this.actorProvider,
    this.extraSyscallDescriptors = const <String, AcpSyscallDescriptor>{},
    this.toolCallNormalizer,
  })  : _peer = peer,
        _namespace = namespace,
        _jjContext = jjContext,
        _redactor = redactor ?? SecretRedactor(),
        _contextWindowSize = contextWindowSize,
        _actor = actor ??
            AcpActorDescriptor(
              personaId: 'mode_a',
              contextId: 'session:$sessionId',
              runPhase: 'task',
            );

  final String sessionId;
  final JsonRpcPeer _peer;
  final VfsNamespace _namespace;
  final JjTxContext _jjContext;
  final SecretRedactor _redactor;
  int _contextWindowSize;
  AcpActorDescriptor _actor;

  /// Optional live actor descriptor provider (reflects dynamic `runPhase` transitions e.g. bootstrap -> task; [D-914]).
  AcpActorDescriptor Function()? actorProvider;

  /// Service-contributed display descriptors merged over the core catalog
  /// ([D-2010] §6.2; retained as an optional override alongside [toolCallNormalizer]).
  final Map<String, AcpSyscallDescriptor> extraSyscallDescriptors;

  /// Normalizer resolving `direct`, `legacyAliases`, and `sys_service_call`
  /// into `(serviceId, command, innerArgs)` across all 3 paths ([D-2215]).
  final ToolCallNormalizer? toolCallNormalizer;

  /// Resolves display metadata for [toolName]: core catalog first, then
  /// service-contributed [extraSyscallDescriptors] ([D-2010] §6.2).
  AcpSyscallDescriptor? _lookupDescriptor(String toolName) =>
      kAcpSyscallCatalog[toolName] ?? extraSyscallDescriptors[toolName];

  /// Resolves a Ring 1 service command target across all 3 invocation forms
  /// (`direct`, `legacyAliases`, `sys_service_call`) ([D-2215]).
  ({
    String serviceId,
    String command,
    ServiceCommandSpec spec,
    Map<String, dynamic> innerArgs,
    String? invokedViaAlias,
  })? _inspectServiceTarget(String toolName, Map<String, dynamic> args) =>
      toolCallNormalizer?.inspectServiceTarget(toolName, args);

  /// Current actor descriptor injected into `session/update._meta["fm_agent_os/actor"]` ([D-914]).
  AcpActorDescriptor get currentActor => actorProvider?.call() ?? _actor;

  /// Updates the static fallback actor descriptor when [actorProvider] is not set.
  void updateActor(AcpActorDescriptor actor) {
    _actor = actor;
  }

  /// Current effective context window size reflected in ACP `usage_update.size` ([D-209]).
  int get contextWindowSize => _contextWindowSize;

  ContextPagingReport? _lastPagingReport;
  Map<String, dynamic>? _lastPagingSummary;

  /// Latest [ContextPagingReport] recorded for `pid == 1`, if any.
  ContextPagingReport? get lastPagingReport => _lastPagingReport;

  /// Updates the effective context window size used for ACP `usage_update.size` ([D-209]).
  void updateEffectiveContextWindow(int size) {
    if (size > 0) {
      _contextWindowSize = size;
    }
  }

  /// Records a pre-inference [ContextPagingReport] and updates [contextWindowSize] ([D-209], [D-215]).
  void recordPagingReport(ContextPagingReport report) {
    _lastPagingReport = report;
    if (report.effectiveWindowTokens > 0) {
      _contextWindowSize = report.effectiveWindowTokens;
    }
    _lastPagingSummary = <String, dynamic>{
      'effectiveWindowTokens': report.effectiveWindowTokens,
      'effectiveInputBudget': report.effectiveInputBudget,
      'evictedPagesInStep': report.evictedPagesInStep,
      'residentCleanPages': report.residentCleanPages,
      'evictedCleanPages': report.evictedCleanPages,
      'stalePagesCount': report.stalePagesCount,
      'swappedDirtyPagesInStep': report.swappedDirtyPagesInStep,
      'swappedDirtyPagesTotal': report.swappedDirtyPagesTotal,
      'swappedTurnGroupsInStep': report.swappedTurnGroupsInStep,
      if (report.dirtySwapSkippedReason != null)
        'dirtySwapSkippedReason': report.dirtySwapSkippedReason,
    };
  }

  /// Builds paging telemetry fields suitable for `turnSummary._meta` and `_fm_agent_os/status` ([D-215], [D-305]).
  Map<String, dynamic> buildTurnSummaryPagingMeta(
    VirtualContextMemory memory,
  ) {
    return <String, dynamic>{
      'effectiveContextWindow': _contextWindowSize,
      'residentCleanPagesCount': memory.pageTable.residentCleanPagesCount,
      'evictedCleanPagesCount': memory.pageTable.evictedCleanPagesCount,
      'stalePagesCount': memory.pageTable.stalePagesCount,
      'swappedDirtyPagesTotal': _lastPagingReport?.swappedDirtyPagesTotal ?? 0,
      if (_lastPagingReport != null) ...<String, dynamic>{
        'lastEvictedPagesInStep': _lastPagingReport!.evictedPagesInStep,
        'swappedDirtyPagesInStep': _lastPagingReport!.swappedDirtyPagesInStep,
        'swappedTurnGroupsInStep': _lastPagingReport!.swappedTurnGroupsInStep,
        if (_lastPagingReport!.dirtySwapSkippedReason != null)
          'dirtySwapSkippedReason': _lastPagingReport!.dirtySwapSkippedReason,
      },
    };
  }

  /// Emits a Stage 3 team/signal/stacked event inside ACP `session/update._meta["fm_agent_os/teamEvent"]` ([D-320]).
  void emitTeamEvent(Map<String, dynamic> teamEvent) {
    _sendUpdate(<String, dynamic>{
      'sessionUpdate': 'plan',
      'entries': const <Object>[],
      '_meta': <String, dynamic>{
        AcpMetaKeys.teamEvent: _redactor.redactJson(teamEvent),
      },
    });
  }

  ModelIdentifier? _currentTurnModel;
  String? _activeCallId;
  String? _activeToolName;
  Map<String, dynamic> _activeToolArgs = const <String, dynamic>{};
  bool _beforeHookReached = false;
  SyscallResult<Map<String, dynamic>>? _afterSyscallResult;
  ApprovalDecision? _lastApprovalDecision;
  List<Map<String, dynamic>> _lastApprovalContent = const <Map<String, dynamic>>[];

  /// Exposes the currently executing toolCallId for [AcpApprovalHandler] correlation.
  String? get activeToolCallId => _activeCallId;

  /// Records Stage 3 entry for non-LLM syscalls.
  ///
  /// Preserves normalized `serviceInnerArgs` when the active flat tool call
  /// (`direct` or `legacyAliases`) was desugared into `sys_service_call`
  /// ([D-2215] §2.2).
  void recordBeforeSyscall(SyscallHookContext context) {
    _beforeHookReached = true;
    _activeToolArgs = context.serviceId != null &&
            _activeToolName != kSysServiceCallName
        ? (context.serviceInnerArgs ?? context.args)
        : context.args;
  }

  /// Records Stage 6 syscall result for `tool_call_update` enrichment.
  void recordAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) {
    _activeToolArgs = context.serviceId != null &&
            _activeToolName != kSysServiceCallName
        ? (context.serviceInnerArgs ?? context.args)
        : context.args;
    _afterSyscallResult = result;
  }

  /// Records the Stage 4 approval request preview and decision for `tool_call_update` ([D-708]).
  void recordApprovalResolution(
    ApprovalRequest request,
    ApprovalDecision decision,
  ) {
    if (request.pid != 1) {
      return;
    }
    _lastApprovalDecision = decision;
    if (request.content.isNotEmpty) {
      _lastApprovalContent = request.content;
    }
  }

  /// Records a consumed one-time [ApprovalGrant] for `pid == 1` ([D-704]).
  void recordGrantConsumed(ApprovalGrant grant) {
    if (grant.pid != 1) {
      return;
    }
    _lastApprovalDecision = switch (grant.decisionOption) {
      ApprovalOption.allowOnce => const ApprovalDecision.allowOnce(),
      ApprovalOption.allowAlways => const ApprovalDecision.allowAlways(),
      ApprovalOption.rejectOnce => const ApprovalDecision.rejectOnce(),
    };
    if (grant.preview != null && grant.preview!.content.isNotEmpty) {
      _lastApprovalContent = grant.preview!.content;
    }
  }

  /// Forwards `LlmDoneEvent` from `sys_llm_chat` (strictly for `pid == 1`) as an ACP `usage_update` ([D-019], [D-215]).
  void onLlmStreamEvent(
    String eventSessionId,
    int turnIndex,
    LlmStreamEvent event, {
    Pid pid = 1,
  }) {
    if (pid != 1 || eventSessionId != sessionId) {
      return;
    }
    if (event is LlmDoneEvent) {
      final model = _currentTurnModel;
      if (model != null) {
        _emitUsageUpdate(model, event.response.usage);
      }
    }
  }

  /// Translates a [LeadAgent] [AgentLoopEvent] into ACP `session/update` notifications.
  void onAgentLoopEvent(AgentLoopEvent event) {
    if (event.sessionId != sessionId) {
      return;
    }

    switch (event) {
      case AgentTurnStartedEvent(:final model):
        _currentTurnModel = model;
        _resetActiveCall();
      case AgentThoughtDeltaEvent(:final text):
        if (text.isNotEmpty) {
          _sendUpdate(<String, dynamic>{
            'sessionUpdate': 'agent_thought_chunk',
            'content': <String, dynamic>{
              'type': 'text',
              'text': _redactor.redactString(text),
            },
          });
        }
      case AgentTextDeltaEvent(:final text):
        if (text.isNotEmpty) {
          _sendUpdate(<String, dynamic>{
            'sessionUpdate': 'agent_message_chunk',
            'content': <String, dynamic>{
              'type': 'text',
              'text': _redactor.redactString(text),
            },
          });
        }
      case AgentToolCallStartedEvent(
          :final callId,
          :final toolName,
          :final arguments,
        ):
        _resetActiveCall();
        _activeCallId = callId;
        _activeToolName = toolName;
        _activeToolArgs = arguments;

        _sendUpdate(<String, dynamic>{
          'sessionUpdate': 'tool_call',
          'toolCallId': callId,
          'title': formatToolTitle(toolName, arguments),
          'kind': mapToolKind(toolName, arguments),
          'status': 'in_progress',
          '_meta': <String, dynamic>{
            AcpMetaKeys.tool: _buildToolMeta(toolName, arguments),
          },
        });
      case AgentToolCallCompletedEvent(
          :final callId,
          :final toolName,
          :final ok,
          :final errorCode,
        ):
        final decision = _resolveAuditDecision(
          toolName: toolName,
          ok: ok,
          errorCode: errorCode,
        );
        final content = _buildToolResultContent(
          toolName: toolName,
          args: _activeToolArgs,
          ok: ok,
          errorCode: errorCode,
          result: _afterSyscallResult,
          approvalContent: _lastApprovalContent,
          decision: decision,
        );

        _sendUpdate(<String, dynamic>{
          'sessionUpdate': 'tool_call_update',
          'toolCallId': callId,
          'status': ok ? 'completed' : 'failed',
          if (content.isNotEmpty) 'content': content,
          '_meta': <String, dynamic>{
            AcpMetaKeys.jj: <String, dynamic>{
              'jjChangeId': _jjContext.workingChangeId,
              'jjOpId': _jjContext.currentOpId,
              'decision': decision,
            },
            AcpMetaKeys.tool: _buildToolMeta(toolName, _activeToolArgs),
          },
        });
        _resetActiveCall();
      case AgentTurnCompletedEvent(:final pagingSummary):
        if (pagingSummary != null) {
          _lastPagingSummary = pagingSummary;
          final effWin = (pagingSummary['effectiveWindowTokens'] as num?)?.toInt();
          if (effWin != null && effWin > 0) {
            _contextWindowSize = effWin;
          }
        }
        _resetActiveCall();
      case AgentTurnFailedEvent():
        _resetActiveCall();
    }
  }

  Map<String, dynamic> _buildToolMeta(
    String toolName, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) {
    final target = _inspectServiceTarget(toolName, args);
    final descriptor = target == null ? _lookupDescriptor(toolName) : null;
    return <String, dynamic>{
      'syscallName': toolName,
      'isSubprocess': descriptor?.isSubprocess ?? false,
      if (target != null) 'serviceId': target.serviceId,
      if (target != null) 'serviceCommand': target.command,
    };
  }

  /// Maps syscall names to ACP standard `tool_call.kind` enumeration values ([D-019], [D-202], [D-1921], [D-2215]).
  String mapToolKind(
    String toolName, [
    Map<String, dynamic> args = const <String, dynamic>{},
  ]) {
    final target = _inspectServiceTarget(toolName, args);
    if (target != null) {
      return target.spec.displayKind;
    }
    return _lookupDescriptor(toolName)?.kind ?? 'other';
  }

  /// Formats a human-readable ACP `tool_call.title` ([D-1921], [D-2215]).
  String formatToolTitle(String toolName, Map<String, dynamic> args) {
    final target = _inspectServiceTarget(toolName, args);
    if (target != null) {
      return target.spec.formatDisplayTitle(target.innerArgs);
    }
    final descriptor = _lookupDescriptor(toolName);
    if (descriptor != null) {
      return descriptor.formatTitle(args);
    }
    return toolName;
  }

  void _emitUsageUpdate(ModelIdentifier model, LlmUsageTelemetry usage) {
    final update = <String, dynamic>{
      'sessionUpdate': 'usage_update',
      'used': usage.totalTokens,
      'size': _contextWindowSize,
      if (usage.costMicroUsd != null)
        'cost': <String, dynamic>{
          'amount': double.parse((usage.costMicroUsd! / 1e6).toStringAsFixed(6)),
          'currency': 'USD',
        },
      '_meta': <String, dynamic>{
        AcpMetaKeys.llmTelemetry: <String, dynamic>{
          'provider': model.provider.id,
          'model': model.modelName,
          'promptTokens': usage.promptTokens,
          'completionTokens': usage.completionTokens,
          'cachedTokens': usage.cachedTokens,
          'cacheWriteTokens': usage.cacheWriteTokens,
          'cacheHitRate': usage.cacheHitRate,
          'ttftMs': usage.ttftMs,
          'durationMs': usage.durationMs,
          'effectiveContextWindow': _contextWindowSize,
          if (_lastPagingReport != null) ...<String, dynamic>{
            'swappedDirtyPagesInStep':
                _lastPagingReport!.swappedDirtyPagesInStep,
            'swappedDirtyPagesTotal': _lastPagingReport!.swappedDirtyPagesTotal,
            if (_lastPagingReport!.dirtySwapSkippedReason != null)
              'dirtySwapSkippedReason':
                  _lastPagingReport!.dirtySwapSkippedReason,
          },
          if (_lastPagingSummary != null) 'paging': _lastPagingSummary,
          if (usage.cacheMissWarning != null)
            'cacheMissWarning': usage.cacheMissWarning!.toJson(),
        },
      },
    };
    _sendUpdate(update);
  }

  String _resolveAuditDecision({
    required String toolName,
    required bool ok,
    required String? errorCode,
  }) {
    final approval = _lastApprovalDecision;
    if (approval != null) {
      if (approval.cancelled || !approval.isAllowed) {
        return AuditDecision.deniedByUser.wireValue;
      }
      return AuditDecision.approvedByUser.wireValue;
    }

    if (ok) {
      return AuditDecision.allowed.wireValue;
    }

    final errReason = _afterSyscallResult?.error?.reason;
    if (errReason == 'HOOK_BLOCKED' ||
        errReason == 'HOOK_TARGET_MUTATION_FORBIDDEN') {
      return AuditDecision.hookBlocked.wireValue;
    }

    if (!_beforeHookReached &&
        errorCode == SyscallErrorCode.eperm.codeName &&
        toolName == 'sys_exec') {
      return AuditDecision.hookBlocked.wireValue;
    }

    if (errorCode == SyscallErrorCode.einval.codeName) {
      return AuditDecision.invalidArgs.wireValue;
    }
    if (errorCode == SyscallErrorCode.edquot.codeName) {
      return AuditDecision.quotaExceeded.wireValue;
    }
    return AuditDecision.deniedByPolicy.wireValue;
  }

  List<Map<String, dynamic>> _buildToolResultContent({
    required String toolName,
    required Map<String, dynamic> args,
    required bool ok,
    required String? errorCode,
    required SyscallResult<Map<String, dynamic>>? result,
    required List<Map<String, dynamic>> approvalContent,
    required String decision,
  }) {
    if (!ok) {
      final err = result?.error;
      final text = err != null
          ? err.toJsonString()
          : jsonEncode(<String, dynamic>{
              'code': errorCode ?? 'EIO',
              'decision': decision,
              'tool': toolName,
            });
      return <Map<String, dynamic>>[
        acpTextContentBlock(_redactor.redactString(text)),
      ];
    }

    final value = result?.value;
    final target = _inspectServiceTarget(toolName, args);
    final customContent = target != null
        ? target.spec.buildDisplayResultContent?.call(
            args: target.innerArgs,
            resultValue: value,
            approvalContent: approvalContent,
            resolveHostForwardSlash: _resolveHostForwardSlash,
            redactor: _redactor,
          )
        : _lookupDescriptor(toolName)?.buildResultContent?.call(
            args: args,
            resultValue: value,
            approvalContent: approvalContent,
            resolveHostForwardSlash: _resolveHostForwardSlash,
            redactor: _redactor,
          );
    if (customContent != null) {
      return customContent;
    }

    if (value != null) {
      return <Map<String, dynamic>>[
        acpTextContentBlock(_redactor.redactString(jsonEncode(value))),
      ];
    }
    return const <Map<String, dynamic>>[];
  }

  String? _resolveHostForwardSlash(String? virtualPath) {
    if (virtualPath == null || virtualPath.trim().isEmpty) {
      return null;
    }
    final res = _namespace.resolveVirtualPath(
      virtualPath,
      allowRoot: false,
      checkProtected: false,
      checkSymlinks: false,
    );
    if (!res.ok) {
      return null;
    }
    return res.value!.hostPath.replaceAll('\\', '/');
  }

  void _sendUpdate(Map<String, dynamic> update) {
    final payload = Map<String, dynamic>.from(update);
    final rawMeta = payload['_meta'];
    final mergedMeta = rawMeta is Map
        ? Map<String, dynamic>.from(rawMeta)
        : <String, dynamic>{};
    mergedMeta[AcpMetaKeys.actor] = currentActor.toJson();
    payload['_meta'] = mergedMeta;

    _peer.sendNotification(AcpNotifications.sessionUpdate, <String, dynamic>{
      'sessionId': sessionId,
      'update': payload,
    });
  }

  void _resetActiveCall() {
    _activeCallId = null;
    _activeToolName = null;
    _activeToolArgs = const <String, dynamic>{};
    _beforeHookReached = false;
    _afterSyscallResult = null;
    _lastApprovalDecision = null;
    _lastApprovalContent = const <Map<String, dynamic>>[];
  }
}
