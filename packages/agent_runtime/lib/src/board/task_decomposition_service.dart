import 'dart:convert';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../kernel_bootstrap.dart';
import '../persona_inspection_service.dart';
import '../prompts/agent_prompts.dart';
import 'board_coordinator.dart';
import 'persona_board_syscalls.dart';

/// Immutable preview item produced by [TaskDecompositionService.generateDecompositionPreview]
/// before the user edits/filters and commits via `BoardCoordinator.batchCreateCards` ([D-1408], U-02).
class DecompositionSubtaskPreview {
  const DecompositionSubtaskPreview({
    required this.tempId,
    required this.title,
    this.description = '',
    this.acceptanceCriteria = '',
    this.assigneePersonaId,
    this.reviewerPersonaId,
    this.stackOnTempId,
    required this.sortOrder,
  });

  final String tempId;
  final String title;
  final String description;
  final String acceptanceCriteria;
  final String? assigneePersonaId;
  final String? reviewerPersonaId;
  final String? stackOnTempId;
  final int sortOrder;

  BatchCreateCardItem toBatchCreateCardItem({
    String? targetWorkspaceDir,
  }) =>
      BatchCreateCardItem(
        tempId: tempId,
        title: title,
        description: description,
        acceptanceCriteria: acceptanceCriteria,
        assigneePersonaId: assigneePersonaId,
        reviewerPersonaId: reviewerPersonaId,
        stackOnTempId: stackOnTempId,
        targetWorkspaceDir: targetWorkspaceDir,
        sortOrder: sortOrder,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'tempId': tempId,
        'title': title,
        'description': description,
        'acceptanceCriteria': acceptanceCriteria,
        'assigneePersonaId': assigneePersonaId,
        'reviewerPersonaId': reviewerPersonaId,
        'stackOnTempId': stackOnTempId,
        'sortOrder': sortOrder,
      };
}

/// Zero-side-effect structured decomposition preview returned by
/// [TaskDecompositionService.generateDecompositionPreview] ([D-1408], U-02).
class DecompositionPreview {
  DecompositionPreview({
    required this.analysisSummary,
    required List<DecompositionSubtaskPreview> subtasks,
    this.sourceCardId,
    required this.targetWorkspaceDir,
    required this.analyzerPersonaId,
    this.originChatContextId,
  }) : subtasks = List<DecompositionSubtaskPreview>.unmodifiable(subtasks);

  final String analysisSummary;
  final List<DecompositionSubtaskPreview> subtasks;
  final String? sourceCardId;
  final String targetWorkspaceDir;
  final String analyzerPersonaId;
  final String? originChatContextId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'analysisSummary': analysisSummary,
        'subtasks': subtasks.map((s) => s.toJson()).toList(growable: false),
        'sourceCardId': sourceCardId,
        'targetWorkspaceDir': targetWorkspaceDir,
        'analyzerPersonaId': analyzerPersonaId,
        'originChatContextId': originChatContextId,
      };
}

/// Short-lived read-only code investigation & structured task decomposition service ([D-1408], U-02).
///
/// Guarantees zero board mutations during preview generation: callers inspect, edit,
/// or drop items in the returned [DecompositionPreview] before committing through
/// `BoardCoordinator.batchCreateCards`.
class TaskDecompositionService {
  TaskDecompositionService({
    this.bootstrapFactory,
    this.customizeConfig,
    this.personaInspectionService = const PersonaInspectionService(),
    this.providerExecutionQueue,
    this.repoLockRegistry,
    this.jjExecutable = 'jj',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const int defaultMaxSteps = 12;

  final KernelBootstrap Function(KernelBootstrapConfig config)?
      bootstrapFactory;
  final KernelBootstrapConfig Function(KernelBootstrapConfig baseConfig)?
      customizeConfig;
  final PersonaInspectionService personaInspectionService;
  final ProviderExecutionQueue? providerExecutionQueue;
  final JjRepositoryLockRegistry? repoLockRegistry;
  final String jjExecutable;
  final DateTime Function() _clock;

  /// Investigates [targetWorkspaceDir] in a short-lived Read-Only session (`ExecutionPriority.high`,
  /// max 12 steps) and returns a normalized [DecompositionPreview] without creating any cards ([D-1408]).
  Future<SyscallResult<DecompositionPreview>> generateDecompositionPreview({
    String? sourceCardId,
    String? requirementText,
    required String targetWorkspaceDir,
    String? agentHomeDir,
    String? analyzerPersonaId,
    String? originChatContextId,
    BoardCoordinator? boardCoordinator,
    String? modelOverride,
    String? reasoningEffortOverride,
    CancellationToken? cancelToken,
    int maxSteps = defaultMaxSteps,
  }) async {
    final cleanSourceCardId = sourceCardId?.trim();
    final cleanRequirement = requirementText?.trim() ?? '';

    BoardCard? sourceCard;
    if (cleanSourceCardId != null && cleanSourceCardId.isNotEmpty) {
      if (boardCoordinator == null) {
        return const SyscallResult<DecompositionPreview>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'BOARD_COORDINATOR_REQUIRED',
            message:
                'BoardCoordinator is required when sourceCardId is specified.',
            recoverable: true,
          ),
        );
      }
      sourceCard = boardCoordinator.getCard(cleanSourceCardId);
      if (sourceCard == null) {
        return SyscallResult<DecompositionPreview>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'CARD_NOT_FOUND',
            message: 'Source card "$cleanSourceCardId" was not found.',
            recoverable: true,
          ),
        );
      }
    }

    if (sourceCard == null && cleanRequirement.isEmpty) {
      return const SyscallResult<DecompositionPreview>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_DECOMPOSITION_INPUT',
          message:
              'Either sourceCardId or non-empty requirementText is required.',
          recoverable: true,
        ),
      );
    }

    final rawTargetDir = (sourceCard?.targetWorkspaceDir.trim().isNotEmpty ??
            false)
        ? sourceCard!.targetWorkspaceDir.trim()
        : targetWorkspaceDir.trim();
    if (rawTargetDir.isEmpty) {
      return const SyscallResult<DecompositionPreview>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_WORKSPACE_PATH',
          message: 'targetWorkspaceDir must be non-empty.',
          recoverable: true,
        ),
      );
    }
    final normTargetDir = p.normalize(p.absolute(rawTargetDir));

    final hasBotHome = agentHomeDir != null && agentHomeDir.trim().isNotEmpty;
    final normBotHome =
        hasBotHome ? p.normalize(p.absolute(agentHomeDir.trim())) : null;

    final String effectiveAnalyzerId;
    final List<String> availablePersonaIds;
    final List<Map<String, dynamic>> personaSummaries;

    if (normBotHome != null) {
      availablePersonaIds = listPersonaIdsInBotHome(normBotHome);
      final requested = analyzerPersonaId?.trim();
      if (requested != null && requested.isNotEmpty) {
        final resolved = resolveExistingPersonaIdInBotHome(
          normBotHome,
          requested,
        );
        if (resolved == null) {
          return SyscallResult<DecompositionPreview>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'PERSONA_NOT_FOUND',
              message:
                  'Analyzer persona "$requested" does not exist in "$normBotHome".',
              recoverable: true,
            ),
          );
        }
        effectiveAnalyzerId = resolved;
      } else {
        effectiveAnalyzerId = 'default';
      }

      final listed = personaInspectionService.listPersonas(
        agentHomeDir: normBotHome,
      );
      final rawPersonas = listed['personas'];
      personaSummaries = rawPersonas is List
          ? rawPersonas
              .whereType<Map<Object?, Object?>>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false)
          : const <Map<String, dynamic>>[];
    } else {
      effectiveAnalyzerId = 'mode_a';
      availablePersonaIds = const <String>[];
      personaSummaries = const <Map<String, dynamic>>[];
    }

    // Build strictly read-only CSpace (read + vcsRead + llmInfer + memManage).
    final readOnlyCspace = CapabilityTable()
      ..grant(
        CapabilityEntry(
          handle: SessionContextCompiler.defaultWorkspaceCapHandle,
          resourceScope: '/workspace',
          rights: const <CapRight>{
            CapRight.read,
            CapRight.vcsRead,
            CapRight.llmInfer,
            CapRight.memManage,
          },
        ),
      );

    final ExecutionRoots roots;
    if (normBotHome != null) {
      final rootsRes = ExecutionRootsResolver.resolve(
        cwd: normTargetDir,
        agentHomeDir: normBotHome,
        personaId: effectiveAnalyzerId,
      );
      if (!rootsRes.ok) {
        return SyscallResult<DecompositionPreview>.failure(rootsRes.error!);
      }
      roots = rootsRes.value!;
    } else {
      roots = ExecutionRoots(
        targetWorkspaceDir: normTargetDir,
        isTargetDerivedFromAgentHome: false,
      );
    }

    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      personaId: roots.personaId,
      executionRoots: roots,
      runPhaseOverride: SessionRunPhase.task,
      systemInstruction: AgentPrompts.taskDecompositionSystemInstruction,
      leadCspace: readOnlyCspace,
      enableStage2Multiprocess: false,
      enableStage3Team: false,
      enableStructuredStopSyscalls: false,
      isConsultSession: true,
      isGroupChatSession: false,
      executionPriority: ExecutionPriority.high,
      maxStepsPerTurn: maxSteps.clamp(1, 24),
      quota: ResourceQuota(
        maxChildProcesses: 0,
        maxSyscallCountPerTurn: 36,
        maxTotalTokens: 32768,
        maxWallTimeMs: 180000,
      ),
      providerExecutionQueue: providerExecutionQueue,
      repoLockRegistry: repoLockRegistry,
      jjExecutable: jjExecutable,
      clock: _clock,
    );
    final effectiveConfig = customizeConfig?.call(baseConfig) ?? baseConfig;
    // Enforce read-only / consult / high-priority invariants even after customization.
    final enforcedConfig = effectiveConfig.copyWith(
      workspaceHostRoot: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      personaId: roots.personaId,
      executionRoots: roots,
      runPhaseOverride: SessionRunPhase.task,
      leadCspace: readOnlyCspace,
      enableStage2Multiprocess: false,
      enableStage3Team: false,
      enableStructuredStopSyscalls: false,
      isConsultSession: true,
      isGroupChatSession: false,
      executionPriority: ExecutionPriority.high,
    );

    final KernelBootstrap bootstrap;
    try {
      bootstrap = (bootstrapFactory ?? KernelBootstrap.create)(enforcedConfig);
    } on KernelBootstrapException catch (e) {
      return SyscallResult<DecompositionPreview>.failure(e.error);
    }

    try {
      final prompt = AgentPrompts.buildTaskDecompositionPrompt(
        requirementText: cleanRequirement.isEmpty ? null : cleanRequirement,
        sourceCard: sourceCard,
        availablePersonas: personaSummaries,
        isBotMode: normBotHome != null,
      );
      final turnResult = await bootstrap.leadAgent.runTurn(
        userInput: prompt,
        modelOverride: modelOverride,
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: reasoningEffortOverride != null,
        cancelToken: cancelToken,
        executionPriority: ExecutionPriority.high,
      );
      if (!turnResult.ok) {
        return SyscallResult<DecompositionPreview>.failure(
          turnResult.error ??
              const SyscallError(
                code: SyscallErrorCode.eio,
                reason: 'DECOMPOSITION_FAILED',
                message: 'Task decomposition analysis turn failed.',
                recoverable: true,
              ),
        );
      }

      return parseAndNormalizeOutput(
        rawOutput: turnResult.finalText,
        availablePersonaIds: availablePersonaIds,
        isBotMode: normBotHome != null,
        sourceCardId: sourceCard?.cardId,
        targetWorkspaceDir: normTargetDir,
        analyzerPersonaId: effectiveAnalyzerId,
        originChatContextId: originChatContextId?.trim().isEmpty ?? true
            ? null
            : originChatContextId!.trim(),
      );
    } finally {
      await bootstrap.dispose();
    }
  }

  /// Extracts, validates, and normalizes the JSON decomposition output, including
  /// automatic Segregation-of-Duties correction when `assigneePersonaId == reviewerPersonaId` ([D-1408]).
  static SyscallResult<DecompositionPreview> parseAndNormalizeOutput({
    required String rawOutput,
    required List<String> availablePersonaIds,
    required bool isBotMode,
    String? sourceCardId,
    required String targetWorkspaceDir,
    required String analyzerPersonaId,
    String? originChatContextId,
  }) {
    final jsonText = _extractJsonObjectText(rawOutput);
    if (jsonText == null) {
      return const SyscallResult<DecompositionPreview>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_DECOMPOSITION_OUTPUT',
          message:
              'Decomposition response did not contain a valid JSON object.',
          recoverable: true,
        ),
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException catch (e) {
      return SyscallResult<DecompositionPreview>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_DECOMPOSITION_OUTPUT',
          message: 'Failed to parse decomposition JSON: ${e.message}',
          recoverable: true,
        ),
      );
    }

    if (decoded is! Map) {
      return const SyscallResult<DecompositionPreview>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_DECOMPOSITION_OUTPUT',
          message: 'Decomposition JSON root must be an object.',
          recoverable: true,
        ),
      );
    }
    final root = Map<String, dynamic>.from(decoded);
    final rawSummary = (root['analysisSummary'] as String?)?.trim() ?? '';
    final rawSubtasks = root['subtasks'];
    if (rawSubtasks is! List || rawSubtasks.isEmpty) {
      return const SyscallResult<DecompositionPreview>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_DECOMPOSITION_OUTPUT',
          message:
              'Decomposition JSON must contain a non-empty "subtasks" array.',
          recoverable: true,
        ),
      );
    }

    final canonicalPersonaByLower = <String, String>{
      for (final id in availablePersonaIds) id.toLowerCase(): id,
    };

    String? resolvePersona(Object? raw) {
      if (!isBotMode || raw is! String) {
        return null;
      }
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        return null;
      }
      return canonicalPersonaByLower[trimmed.toLowerCase()];
    }

    final seenTempIds = <String>{};
    final subtasks = <DecompositionSubtaskPreview>[];

    for (var i = 0; i < rawSubtasks.length; i++) {
      final entry = rawSubtasks[i];
      if (entry is! Map) {
        return SyscallResult<DecompositionPreview>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'INVALID_DECOMPOSITION_OUTPUT',
            message: 'Subtask at index $i is not a JSON object.',
            recoverable: true,
          ),
        );
      }
      final map = Map<String, dynamic>.from(entry);
      final title = (map['title'] as String?)?.trim() ?? '';
      if (title.isEmpty) {
        return SyscallResult<DecompositionPreview>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'INVALID_DECOMPOSITION_OUTPUT',
            message: 'Subtask at index $i is missing a non-empty "title".',
            recoverable: true,
          ),
        );
      }

      var tempId = (map['tempId'] as String?)?.trim() ?? '';
      if (tempId.isEmpty || !seenTempIds.add(tempId)) {
        tempId = 'sub_${i + 1}';
        while (!seenTempIds.add(tempId)) {
          tempId = '${tempId}_x';
        }
      }

      final description = (map['description'] as String?)?.trim() ?? '';
      final acceptanceCriteria =
          (map['acceptanceCriteria'] as String?)?.trim() ?? '';
      final rawStackOn = (map['stackOnTempId'] as String?)?.trim();
      final stackOnTempId = (rawStackOn != null &&
              rawStackOn.isNotEmpty &&
              rawStackOn != tempId &&
              seenTempIds.contains(rawStackOn))
          ? rawStackOn
          : null;

      var assignee = resolvePersona(map['assigneePersonaId']);
      var reviewer = resolvePersona(map['reviewerPersonaId']);

      // Segregation of Duties automatic correction ([D-1408]):
      // When assignee == reviewer in Bot Mode, pick another available persona or null (human review).
      if (isBotMode &&
          assignee != null &&
          reviewer != null &&
          assignee.toLowerCase() == reviewer.toLowerCase()) {
        String? replacement;
        for (final candidate in availablePersonaIds) {
          if (candidate.toLowerCase() != assignee.toLowerCase()) {
            replacement = candidate;
            break;
          }
        }
        reviewer = replacement;
      }

      subtasks.add(
        DecompositionSubtaskPreview(
          tempId: tempId,
          title: title,
          description: description,
          acceptanceCriteria: acceptanceCriteria,
          assigneePersonaId: assignee,
          reviewerPersonaId: reviewer,
          stackOnTempId: stackOnTempId,
          sortOrder: (i + 1) * 10,
        ),
      );
    }

    return SyscallResult<DecompositionPreview>.success(
      DecompositionPreview(
        analysisSummary: rawSummary.isEmpty
            ? 'Decomposed into ${subtasks.length} subtask(s).'
            : rawSummary,
        subtasks: subtasks,
        sourceCardId: sourceCardId,
        targetWorkspaceDir: targetWorkspaceDir,
        analyzerPersonaId: analyzerPersonaId,
        originChatContextId: originChatContextId,
      ),
    );
  }

  static String? _extractJsonObjectText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    // Prefer fenced ```json ... ``` or ``` ... ``` block.
    final fencedMatch = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (fencedMatch != null) {
      final inner = fencedMatch.group(1)?.trim();
      if (inner != null && inner.startsWith('{') && inner.endsWith('}')) {
        return inner;
      }
    }
    final firstBrace = trimmed.indexOf('{');
    final lastBrace = trimmed.lastIndexOf('}');
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      return trimmed.substring(firstBrace, lastBrace + 1);
    }
    return null;
  }
}
