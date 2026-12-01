import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'board_coordinator.dart';
import 'kernel_bootstrap.dart';
import 'prompts/agent_prompts.dart';

/// Syscall name for synchronous read-only specialist persona consultation ([D-909]).
const String sysAskPersonaName = 'sys_ask_persona';

/// Syscall name for asynchronous Kanban card dispatch ([D-909]).
const String sysDispatchCardName = 'sys_dispatch_card';

/// Syscall name for Segregation-of-Duties guarded board transitions ([D-906], [D-909]).
const String sysBoardTransitionName = 'sys_board_transition';

/// Complete set of Mode B/C inter-persona and board collaboration syscall names ([D-909]).
const Set<String> personaBoardSyscallNames = <String>{
  sysAskPersonaName,
  sysDispatchCardName,
  sysBoardTransitionName,
};

/// Default consultation mini-bucket step cap ([D-908] §7.2).
const int defaultConsultMaxStepsPerTurn = 6;

/// Default consultation mini-bucket syscall cap ([D-908] §7.2).
const int defaultConsultMaxSyscallsPerTurn = 24;

/// Default consultation mini-bucket total token cap ([D-908] §7.2).
const int defaultConsultMaxTotalTokens = 16384;

/// Isolated mini-bucket budget configuration for short-lived `sys_ask_persona` sessions ([D-908] §7.2).
///
/// Configured by the host/runtime only; never expandable from LLM tool arguments.
class PersonaConsultBudget {
  const PersonaConsultBudget({
    this.maxStepsPerTurn = defaultConsultMaxStepsPerTurn,
    this.maxSyscallsPerTurn = defaultConsultMaxSyscallsPerTurn,
    this.maxTotalTokens = defaultConsultMaxTotalTokens,
    this.maxUncachedPromptTokens,
    this.maxCostMicroUsd,
    this.maxWallTimeMs = 120000,
  })  : assert(maxStepsPerTurn > 0),
        assert(maxSyscallsPerTurn > 0),
        assert(maxTotalTokens > 0),
        assert(maxUncachedPromptTokens == null || maxUncachedPromptTokens > 0),
        assert(maxCostMicroUsd == null || maxCostMicroUsd > 0),
        assert(maxWallTimeMs > 0);

  final int maxStepsPerTurn;
  final int maxSyscallsPerTurn;
  final int maxTotalTokens;
  final int? maxUncachedPromptTokens;
  final int? maxCostMicroUsd;
  final int maxWallTimeMs;

  /// Converts this mini-bucket into a Ring 0 [ResourceQuota] with `maxChildProcesses: 0`.
  ResourceQuota toResourceQuota() {
    return ResourceQuota(
      maxChildProcesses: 0,
      maxSyscallCountPerTurn: maxSyscallsPerTurn,
      maxTotalTokens: maxTotalTokens,
      maxUncachedPromptTokens: maxUncachedPromptTokens,
      maxCostMicroUsd: maxCostMicroUsd,
      maxWallTimeMs: maxWallTimeMs,
    );
  }
}

/// Event kind emitted for `_fm_agent_os/team_event` collaboration timeline ([D-909], [D-914]).
enum TeamEventKind {
  personaConsultStarted('persona_consult_started'),
  personaConsultCompleted('persona_consult_completed'),
  cardDispatched('card_dispatched'),
  mentionRouted('mention_routed');

  const TeamEventKind(this.wireValue);

  final String wireValue;
}

/// Structured collaboration event carrying unified `{personaId, contextId, runPhase}` actor metadata ([D-914] §6.2).
class TeamEvent {
  TeamEvent({
    required this.kind,
    required this.personaId,
    this.targetPersonaId,
    required this.contextId,
    this.runPhase = 'task',
    required this.summary,
    required this.timestampUtc,
    Map<String, dynamic> details = const <String, dynamic>{},
  }) : details = Map<String, dynamic>.unmodifiable(details);

  final TeamEventKind kind;
  final String personaId;
  final String? targetPersonaId;
  final String contextId;
  final String runPhase;
  final String summary;
  final String timestampUtc;
  final Map<String, dynamic> details;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'eventKind': kind.wireValue,
      'personaId': personaId,
      if (targetPersonaId != null) 'targetPersonaId': targetPersonaId,
      'contextId': contextId,
      'runPhase': runPhase,
      'actor': <String, dynamic>{
        'personaId': personaId,
        'contextId': contextId,
        'runPhase': runPhase,
      },
      'summary': summary,
      'timestampUtc': timestampUtc,
      if (details.isNotEmpty) 'details': details,
    };
  }
}

/// Result of resolving a chat message's target persona and priority ([D-910] §2.2).
class ChatRouteResolution {
  const ChatRouteResolution({
    required this.personaId,
    required this.contextId,
    required this.priority,
    required this.routedByMention,
    required this.effectiveUserInput,
    required this.originalUserInput,
  });

  final String personaId;
  final String contextId;
  final ExecutionPriority priority;
  final bool routedByMention;
  final String effectiveUserInput;
  final String originalUserInput;

  /// Canonical [SessionKey] for the resolved chat route.
  SessionKey get sessionKey => SessionKey(
        personaId: personaId,
        contextId: contextId,
      );
}

final RegExp _leadingMentionPattern = RegExp(
  r'^@([a-zA-Z0-9_-]{1,48})(?:\s+|$)(.*)$',
  dotAll: true,
);

/// Lists all valid persona IDs discovered in [agentHomeDir] (`'default'` plus sorted `profiles/*` directories).
List<String> listPersonaIdsInBotHome(String agentHomeDir) {
  final normalizedHome = p.normalize(p.absolute(agentHomeDir));
  final ids = <String>['default'];
  final profilesDir = Directory(p.join(normalizedHome, 'profiles'));
  if (!profilesDir.existsSync()) {
    return List<String>.unmodifiable(ids);
  }
  final subIds = <String>[];
  try {
    for (final entity in profilesDir.listSync(followLinks: false)) {
      if (entity is! Directory) {
        continue;
      }
      final name = p.basename(entity.path);
      if (name.toLowerCase() != 'default' &&
          ExecutionRoots.isValidPersonaId(name)) {
        subIds.add(name);
      }
    }
  } on FileSystemException {
    return List<String>.unmodifiable(ids);
  }
  subIds.sort();
  ids.addAll(subIds);
  return List<String>.unmodifiable(ids);
}

/// Checks whether [personaId] exists inside [agentHomeDir] (`'default'` or an existing `profiles/<personaId>` directory).
///
/// Returns the canonical directory name if found, or `null` if not found or invalid.
String? resolveExistingPersonaIdInBotHome(
  String agentHomeDir,
  String personaId,
) {
  final trimmed = personaId.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (trimmed.toLowerCase() == 'default') {
    return 'default';
  }
  if (!ExecutionRoots.isValidPersonaId(trimmed)) {
    return null;
  }
  final normalizedHome = p.normalize(p.absolute(agentHomeDir));
  final profilesDir = Directory(p.join(normalizedHome, 'profiles'));
  if (!profilesDir.existsSync()) {
    return null;
  }
  final direct = Directory(p.join(profilesDir.path, trimmed));
  if (direct.existsSync()) {
    // On case-insensitive filesystems (Windows), verify the exact canonical directory entry name.
    try {
      for (final entity in profilesDir.listSync(followLinks: false)) {
        if (entity is Directory) {
          final base = p.basename(entity.path);
          if (base.toLowerCase() == trimmed.toLowerCase()) {
            return base;
          }
        }
      }
    } on FileSystemException {
      return trimmed;
    }
    return trimmed;
  }
  return null;
}

/// Returns `true` when [personaId] exists in [agentHomeDir].
bool personaExistsInBotHome(String agentHomeDir, String personaId) =>
    resolveExistingPersonaIdInBotHome(agentHomeDir, personaId) != null;

/// Resolves chat input routing precedence (`[D-910]` §2.2, `[D-901]` §4.1(3)):
///
/// 1. Explicit non-empty [targetPersonaId] (validated against [agentHomeDir]; unknown returns `ENOENT: PERSONA_NOT_FOUND`).
/// 2. Leading `@<personaId>` mention token ONLY when `<personaId>` matches an existing persona in [agentHomeDir]
///    (unknown tokens like `@override` fall through cleanly without false-positive routing).
/// 3. Fallback to `'default'` (Bot Mode) or `'mode_a'` (Mode A).
///
/// Always targets `SessionKey(resolvedPersonaId, contextId ?? 'chat:main')` at [ExecutionPriority.high].
SyscallResult<ChatRouteResolution> resolveChatTargetPersona({
  required String userInput,
  String? agentHomeDir,
  String? targetPersonaId,
  String? contextId,
}) {
  final effectiveContextId =
      (contextId != null && contextId.trim().isNotEmpty)
          ? contextId.trim()
          : 'chat:main';
  final hasBotHome = agentHomeDir != null && agentHomeDir.trim().isNotEmpty;

  // Priority 1: explicit targetPersonaId.
  if (targetPersonaId != null && targetPersonaId.trim().isNotEmpty) {
    final requested = targetPersonaId.trim();
    if (!hasBotHome) {
      if (requested.toLowerCase() == 'mode_a' ||
          requested.toLowerCase() == 'default') {
        return SyscallResult<ChatRouteResolution>.success(
          ChatRouteResolution(
            personaId: 'mode_a',
            contextId: effectiveContextId,
            priority: ExecutionPriority.high,
            routedByMention: false,
            effectiveUserInput: userInput,
            originalUserInput: userInput,
          ),
        );
      }
      return SyscallResult<ChatRouteResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message:
              'Persona "$requested" is not available because Bot Mode (--bot-home) is not active.',
          recoverable: true,
        ),
      );
    }
    final resolved = resolveExistingPersonaIdInBotHome(agentHomeDir, requested);
    if (resolved == null) {
      return SyscallResult<ChatRouteResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message:
              'Target persona "$requested" does not exist in Bot Home "$agentHomeDir".',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<ChatRouteResolution>.success(
      ChatRouteResolution(
        personaId: resolved,
        contextId: effectiveContextId,
        priority: ExecutionPriority.high,
        routedByMention: false,
        effectiveUserInput: userInput,
        originalUserInput: userInput,
      ),
    );
  }

  // Mode A without explicit targetPersonaId.
  if (!hasBotHome) {
    return SyscallResult<ChatRouteResolution>.success(
      ChatRouteResolution(
        personaId: 'mode_a',
        contextId: effectiveContextId,
        priority: ExecutionPriority.high,
        routedByMention: false,
        effectiveUserInput: userInput,
        originalUserInput: userInput,
      ),
    );
  }

  // Priority 2: leading `@<personaId>` matching an existing persona in Bot Home.
  final trimmedLeft = userInput.trimLeft();
  final match = _leadingMentionPattern.firstMatch(trimmedLeft);
  if (match != null) {
    final candidate = match.group(1)!;
    final resolved = resolveExistingPersonaIdInBotHome(agentHomeDir, candidate);
    if (resolved != null) {
      final remainder = (match.group(2) ?? '').trim();
      return SyscallResult<ChatRouteResolution>.success(
        ChatRouteResolution(
          personaId: resolved,
          contextId: effectiveContextId,
          priority: ExecutionPriority.high,
          routedByMention: true,
          effectiveUserInput: remainder.isNotEmpty ? remainder : userInput,
          originalUserInput: userInput,
        ),
      );
    }
  }

  // Priority 3: root coordinator 'default'.
  return SyscallResult<ChatRouteResolution>.success(
    ChatRouteResolution(
      personaId: 'default',
      contextId: effectiveContextId,
      priority: ExecutionPriority.high,
      routedByMention: false,
      effectiveUserInput: userInput,
      originalUserInput: userInput,
    ),
  );
}

/// Canonical tool schemas for the 3 Mode B/C inter-persona collaboration syscalls ([D-909] §1.2).
///
/// Exposed ONLY in Mode B/C Task Phase sessions (never Mode A, Bootstrap, Retrospective,
/// short-lived consultation sessions, or Ring 3 child workers).
List<SyscallToolSchema> buildPersonaBoardToolSchemas() {
  return <SyscallToolSchema>[
    SyscallToolSchema(
      name: sysAskPersonaName,
      description:
          'Synchronously consult another specialist persona in a short-lived, read-only session with an isolated mini-budget (no writes, no shell execution, no recursion).',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'personaId': <String, dynamic>{
            'type': 'string',
            'description':
                'Existing target persona ID ("default" or a profile directory under profiles/). Cannot be your own personaId.',
          },
          'question': <String, dynamic>{
            'type': 'string',
            'description': 'Clear, non-empty specialist question to ask.',
          },
          'targetWorkspaceDir': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional Jujutsu repository path to mount read-only for the consultation (defaults to caller workspace).',
          },
        },
        'required': <String>['personaId', 'question'],
      },
    ),
    SyscallToolSchema(
      name: sysDispatchCardName,
      description:
          'Create a persistent Kanban board card with an isolated Jujutsu workspace and optionally dispatch it asynchronously to the assigned persona via BoardEventBus without blocking the current turn.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'title': <String, dynamic>{
            'type': 'string',
            'description': 'Non-empty concise card title.',
          },
          'description': <String, dynamic>{
            'type': 'string',
            'description': 'Detailed background and implementation specification.',
          },
          'acceptanceCriteria': <String, dynamic>{
            'type': 'string',
            'description': 'Non-empty verification and completion criteria.',
          },
          'assigneePersonaId': <String, dynamic>{
            'type': 'string',
            'description': 'Existing persona ID assigned to implement the card.',
          },
          'reviewerPersonaId': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional existing independent reviewer persona ID (must differ from assigneePersonaId).',
          },
          'cardId': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional explicit card ID matching [a-zA-Z0-9_-]{1,48} (auto-generated when omitted).',
          },
          'targetWorkspaceDir': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional target Jujutsu repository directory (defaults to Bot Home / current workspace).',
          },
          'parentTaskId': <String, dynamic>{
            'type': 'string',
            'description': 'Optional Stacked Changes parent card ID.',
          },
          'assignedModel': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional "<provider>/<model>" override dedicated to this card.',
          },
          'assignedReasoningEffort': <String, dynamic>{
            'type': 'string',
            'enum': <String>[
              'default',
              'off',
              'minimal',
              'low',
              'medium',
              'high',
              'xhigh',
              'max',
            ],
            'description':
                'Optional reasoning effort override dedicated to this card ("default" clears to unspecified).',
          },
          'autoStart': <String, dynamic>{
            'type': 'boolean',
            'description':
                'When true (default), sets state to "ready" and dispatches asynchronously via BoardEventBus, returning immediately. When false, saves in "backlog".',
          },
          'maxReworks': <String, dynamic>{
            'type': 'integer',
            'description':
                'Maximum rework iterations before auto-escalating to needs_input (default 3).',
          },
          'maxReplans': <String, dynamic>{
            'type': 'integer',
            'description':
                'Maximum replan blockers before auto-escalating to needs_input (default 2).',
          },
          'budget': <String, dynamic>{
            'type': 'object',
            'description':
                'Optional card-scoped execution budget limits (each non-null limit must be > 0).',
            'properties': <String, dynamic>{
              'maxTotalTokens': <String, dynamic>{'type': 'integer'},
              'maxUncachedPromptTokens': <String, dynamic>{'type': 'integer'},
              'maxCostMicroUsd': <String, dynamic>{'type': 'integer'},
            },
          },
        },
        'required': <String>[
          'title',
          'description',
          'acceptanceCriteria',
          'assigneePersonaId',
        ],
      },
    ),
    SyscallToolSchema(
      name: sysBoardTransitionName,
      description:
          'Transition a Kanban board card state through the kernel Segregation-of-Duties gate as your current Bot persona.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'cardId': <String, dynamic>{
            'type': 'string',
            'description': 'Target card identifier.',
          },
          'toState': <String, dynamic>{
            'type': 'string',
            'description':
                'Target BoardCardState wire value (e.g., "ready", "in_progress", "review", "done", "paused", "blocked").',
          },
          'comment': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional explanation or review note (required non-empty when requesting rework to "in_progress").',
          },
        },
        'required': <String>['cardId', 'toState'],
      },
    ),
  ];
}

/// Builds the 3 [SyscallDefinition]s (`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`) ([D-908], [D-909]).
///
/// Registered in [SyscallGate] across sessions so unauthorized invocations in Mode A,
/// Bootstrap/Retrospective phases, Ring 3 workers, or short-lived consultation sessions
/// return deterministic structured `EPERM` errors instead of generic `ENOSYS`.
List<SyscallDefinition> buildPersonaBoardSyscallDefinitions({
  required ExecutionRoots executionRoots,
  required SessionRunPhase Function() runPhaseProvider,
  required String Function() workspaceHostRootProvider,
  required bool isConsultSession,
  PersonaConsultBudget consultBudget = const PersonaConsultBudget(),
  BoardCoordinator? Function()? boardCoordinatorProvider,
  void Function(TeamEvent event)? onTeamEvent,
  ModelPolicy? modelPolicy,
  KernelBootstrap Function(KernelBootstrapConfig config)? consultBootstrapFactory,
  KernelBootstrapConfig Function(KernelBootstrapConfig baseConfig)?
      consultConfigCustomizer,
  DateTime Function()? clock,
}) {
  final effectiveClock = clock ?? DateTime.now;
  final callerPersonaId =
      executionRoots.isBotMode ? (executionRoots.personaId ?? 'default') : 'mode_a';

  void emitTeam(TeamEvent event) {
    onTeamEvent?.call(event);
    boardCoordinatorProvider?.call()?.emitTeamEvent(event);
  }

  SyscallError? checkBotTaskAccess({
    required bool isAskPersona,
  }) {
    if (isConsultSession) {
      if (isAskPersona) {
        return const SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'RECURSIVE_PERSONA_CONSULT_DENIED',
          message:
              'Recursive sys_ask_persona calls inside a consultation session are strictly forbidden.',
          recoverable: false,
        );
      }
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'CONSULT_SESSION_READ_ONLY',
        message:
            'Board mutation syscalls are forbidden inside a read-only consultation session.',
        recoverable: false,
      );
    }
    if (!executionRoots.isBotMode || executionRoots.agentHomeDir == null) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'BOT_MODE_REQUIRED',
        message:
            'Persona collaboration and board syscalls require Bot Mode (--bot-home).',
        recoverable: false,
      );
    }
    final phase = runPhaseProvider();
    if (phase != SessionRunPhase.task) {
      return SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'PHASE_SYSCALL_DENIED',
        message:
            'Persona collaboration syscalls are only permitted during Task Phase (current: ${phase.wireValue}).',
        recoverable: false,
      );
    }
    return null;
  }

  return <SyscallDefinition>[
    // -------------------------------------------------------------------------
    // 1. sys_ask_persona (synchronous, read-only, isolated mini-bucket, HIGH priority)
    // -------------------------------------------------------------------------
    SyscallDefinition(
      name: sysAskPersonaName,
      requiredRight: CapRight.llmInfer,
      kind: 'think',
      applyIoCap: false,
      validateArgs: (args) {
        final accessErr = checkBotTaskAccess(isAskPersona: true);
        if (accessErr != null) {
          return accessErr;
        }
        final rawPersona = args['personaId'];
        if (rawPersona is! String || rawPersona.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_ID',
            message: 'Argument "personaId" must be a non-empty string.',
            recoverable: true,
          );
        }
        final trimmedPersona = rawPersona.trim();
        if (trimmedPersona.toLowerCase() != 'default' &&
            !ExecutionRoots.isValidPersonaId(trimmedPersona)) {
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_ID',
            message: 'Invalid personaId "$trimmedPersona".',
            recoverable: true,
          );
        }
        final rawQuestion = args['question'];
        if (rawQuestion is! String || rawQuestion.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "question" must be a non-empty string.',
            recoverable: true,
          );
        }
        final rawTarget = args['targetWorkspaceDir'];
        if (rawTarget != null &&
            (rawTarget is! String || rawTarget.trim().isEmpty)) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Argument "targetWorkspaceDir" must be a non-empty string when provided.',
            recoverable: true,
          );
        }
        return null;
      },
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'personaId': v['personaId'],
          'status': v['status'],
          'effectiveModel': v['effectiveModel'],
          'usage': v['usage'],
        };
      },
      handler: (exec) async {
        // Defense in depth: Ring 3 children can never consult personas.
        if (exec.pcb.ring == ProtectionRing.ring3) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'RING3_SYSCALL_DENIED',
              message: 'Ring 3 child workers cannot invoke sys_ask_persona.',
              recoverable: false,
            ),
          );
        }
        final accessErr = checkBotTaskAccess(isAskPersona: true);
        if (accessErr != null) {
          return SyscallResult<Map<String, dynamic>>.failure(accessErr);
        }

        final agentHomeDir = executionRoots.agentHomeDir!;
        final rawPersonaId = (exec.args['personaId'] as String).trim();
        final question = (exec.args['question'] as String).trim();

        // Reject self-consultation ([D-909] §1.2(1)).
        if (rawPersonaId.toLowerCase() == callerPersonaId.toLowerCase()) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'SELF_CONSULT_NOT_ALLOWED',
              message:
                  'Persona "$callerPersonaId" cannot consult itself via sys_ask_persona.',
              recoverable: true,
            ),
          );
        }

        final targetPersonaId = resolveExistingPersonaIdInBotHome(
          agentHomeDir,
          rawPersonaId,
        );
        if (targetPersonaId == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'PERSONA_NOT_FOUND',
              message:
                  'Persona "$rawPersonaId" does not exist in Bot Home "$agentHomeDir".',
              recoverable: true,
            ),
          );
        }

        // Validate explicit targetWorkspaceDir against Jujutsu repository rules.
        final rawTargetDir = (exec.args['targetWorkspaceDir'] as String?)?.trim();
        final String effectiveTargetDir;
        if (rawTargetDir != null && rawTargetDir.isNotEmpty) {
          final normTarget = p.normalize(p.absolute(rawTargetDir));
          if (!Directory(normTarget).existsSync()) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'WORKSPACE_NOT_FOUND',
                message: 'Target workspace "$normTarget" does not exist.',
                recoverable: true,
              ),
            );
          }
          final idRes = JjRepositoryIdentity.tryResolve(normTarget);
          if (!idRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'NOT_A_JJ_REPO',
                message:
                    'Target workspace "$normTarget" is not a valid Jujutsu repository.',
                recoverable: true,
              ),
            );
          }
          effectiveTargetDir = idRes.value!.workspaceRoot;
        } else {
          effectiveTargetDir = workspaceHostRootProvider();
        }

        final consultRootsRes = ExecutionRootsResolver.resolve(
          cwd: effectiveTargetDir,
          agentHomeDir: agentHomeDir,
          personaId: targetPersonaId,
        );
        if (!consultRootsRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(
            consultRootsRes.error!,
          );
        }
        final consultRoots = consultRootsRes.value!;

        const consultCapHandle = CapHandle('cap_workspace_rw');
        final consultCspace = CapabilityTable()
          ..grant(
            CapabilityEntry(
              handle: consultCapHandle,
              resourceScope: '/workspace',
              rights: const <CapRight>{
                CapRight.read,
                CapRight.vcsRead,
                CapRight.llmInfer,
                CapRight.memManage,
              },
            ),
          );

        final consultSessionId =
            'consult_${exec.context.sessionId}_${exec.syscallSeq}_$targetPersonaId';
        final baseConsultConfig = KernelBootstrapConfig(
          workspaceHostRoot: consultRoots.targetWorkspaceDir,
          agentHomeDir: consultRoots.agentHomeDir,
          personaId: consultRoots.personaId,
          executionRoots: consultRoots,
          runPhaseOverride: SessionRunPhase.task,
          sessionId: consultSessionId,
          systemInstruction: AgentPrompts.personaConsultInstruction,
          leadCspace: consultCspace,
          quota: consultBudget.toResourceQuota(),
          maxStepsPerTurn: consultBudget.maxStepsPerTurn,
          enableStage2Multiprocess: false,
          enableStage3Team: false,
          enableStructuredStopSyscalls: false,
          executionPriority: ExecutionPriority.high,
          isConsultSession: true,
          consultBudget: consultBudget,
          clock: effectiveClock,
        );
        final effectiveConfig =
            consultConfigCustomizer?.call(baseConsultConfig) ??
                baseConsultConfig;

        final KernelBootstrap consultBootstrap;
        try {
          consultBootstrap = (consultBootstrapFactory ?? KernelBootstrap.create)(
            effectiveConfig,
          );
        } on KernelBootstrapException catch (e) {
          return SyscallResult<Map<String, dynamic>>.failure(e.error);
        }

        final startedUtc = effectiveClock().toUtc().toIso8601String();
        emitTeam(
          TeamEvent(
            kind: TeamEventKind.personaConsultStarted,
            personaId: callerPersonaId,
            targetPersonaId: targetPersonaId,
            contextId: 'consult:$targetPersonaId',
            runPhase: 'task',
            summary: 'Consulting @$targetPersonaId: ${_clip(question, 160)}',
            timestampUtc: startedUtc,
          ),
        );

        try {
          final turnResult = await consultBootstrap.leadAgent.runTurn(
            userInput: question,
            cancelToken: exec.context.cancelToken,
            executionPriority: ExecutionPriority.high,
          );

          final usage = consultBootstrap.pcb.quotaUsage;
          final postQuotaErr = usage.checkBeforeSyscall(
            consultBootstrap.pcb.quota,
          );
          final quotaReached = turnResult.stopReason == StopReason.quotaExceeded ||
              turnResult.error?.code == SyscallErrorCode.edquot ||
              turnResult.error?.reason == 'MAX_STEPS_EXCEEDED' ||
              postQuotaErr != null;

          final effectiveModel = turnResult.model?.canonicalId ??
              consultBootstrap.modelResolver.effectiveModelString();

          final usageJson = <String, dynamic>{
            'stepsExecuted': turnResult.steps,
            'totalTokensUsed': usage.totalTokensUsed,
            'uncachedPromptTokensUsed': usage.uncachedPromptTokensUsed,
            'costMicroUsdUsed': usage.costMicroUsdUsed,
          };

          final completedUtc = effectiveClock().toUtc().toIso8601String();
          emitTeam(
            TeamEvent(
              kind: TeamEventKind.personaConsultCompleted,
              personaId: targetPersonaId,
              targetPersonaId: callerPersonaId,
              contextId: 'consult:$targetPersonaId',
              runPhase: 'task',
              summary: quotaReached
                  ? 'Consultation @$targetPersonaId reached mini-budget limit (${turnResult.error?.reason ?? postQuotaErr?.reason ?? 'CONSULT_BUDGET_EXCEEDED'}).'
                  : 'Consultation @$targetPersonaId completed (${turnResult.steps} steps, ${usage.totalTokensUsed} tokens).',
              timestampUtc: completedUtc,
              details: <String, dynamic>{
                'status': quotaReached ? 'quota_reached' : 'completed',
                'usage': usageJson,
              },
            ),
          );

          if (quotaReached) {
            final reason = turnResult.error?.reason ??
                postQuotaErr?.reason ??
                'CONSULT_BUDGET_EXCEEDED';
            return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'personaId': targetPersonaId,
              'status': 'quota_reached',
              'answer': turnResult.finalText,
              'partialAnswer': turnResult.finalText,
              'quotaReason': reason,
              'effectiveModel': effectiveModel,
              'usage': usageJson,
            });
          }

          if (!turnResult.ok && turnResult.error != null) {
            return SyscallResult<Map<String, dynamic>>.failure(
              turnResult.error!,
            );
          }

          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'personaId': targetPersonaId,
            'status': 'completed',
            'answer': turnResult.finalText,
            'effectiveModel': effectiveModel,
            'usage': usageJson,
          });
        } finally {
          await consultBootstrap.dispose();
        }
      },
    ),

    // -------------------------------------------------------------------------
    // 2. sys_dispatch_card (asynchronous card creation & EventBus dispatch)
    // -------------------------------------------------------------------------
    SyscallDefinition(
      name: sysDispatchCardName,
      requiredRight: CapRight.vcsTx,
      kind: 'edit',
      applyIoCap: false,
      validateArgs: (args) {
        final accessErr = checkBotTaskAccess(isAskPersona: false);
        if (accessErr != null) {
          return accessErr;
        }
        final title = args['title'];
        if (title is! String || title.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_TITLE',
            message: 'Argument "title" must be a non-empty string.',
            recoverable: true,
          );
        }
        final description = args['description'];
        if (description is! String) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "description" must be a string.',
            recoverable: true,
          );
        }
        final ac = args['acceptanceCriteria'];
        if (ac is! String || ac.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "acceptanceCriteria" must be a non-empty string.',
            recoverable: true,
          );
        }
        final assignee = args['assigneePersonaId'];
        if (assignee is! String || assignee.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_ID',
            message: 'Argument "assigneePersonaId" must be a non-empty string.',
            recoverable: true,
          );
        }
        final reviewer = args['reviewerPersonaId'];
        if (reviewer != null && reviewer is! String) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_ID',
            message: 'Argument "reviewerPersonaId" must be a string when provided.',
            recoverable: true,
          );
        }
        final cardId = args['cardId'];
        if (cardId != null) {
          if (cardId is! String) {
            return const SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_CARD_ID',
              message: 'Argument "cardId" must be a string when provided.',
              recoverable: true,
            );
          }
          final idErr = BoardCard.validateCardId(cardId.trim());
          if (idErr != null) {
            return idErr;
          }
        }
        final autoStart = args['autoStart'];
        if (autoStart != null && autoStart is! bool) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "autoStart" must be a boolean.',
            recoverable: true,
          );
        }
        final maxReworks = args['maxReworks'];
        if (maxReworks != null && (maxReworks is! int || maxReworks < 0)) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_LIMITS',
            message: 'Argument "maxReworks" must be a non-negative integer.',
            recoverable: true,
          );
        }
        final maxReplans = args['maxReplans'];
        if (maxReplans != null && (maxReplans is! int || maxReplans < 0)) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_LIMITS',
            message: 'Argument "maxReplans" must be a non-negative integer.',
            recoverable: true,
          );
        }
        final rawBudget = args['budget'];
        if (rawBudget != null && rawBudget is! Map) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_BUDGET',
            message: 'Argument "budget" must be an object when provided.',
            recoverable: true,
          );
        }
        final rawReasoningEffort = args['assignedReasoningEffort'];
        if (rawReasoningEffort != null) {
          final parsedEffort = ReasoningEffort.parseOptional(
            rawReasoningEffort,
            fieldName: 'assignedReasoningEffort',
          );
          if (!parsedEffort.ok) {
            return parsedEffort.error;
          }
        }
        return null;
      },
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final card = result.value!['card'];
        return <String, dynamic>{
          if (card is Map) 'cardId': card['cardId'],
          if (card is Map) 'state': card['state'],
          'autoStarted': result.value!['autoStarted'],
        };
      },
      handler: (exec) async {
        if (exec.pcb.ring == ProtectionRing.ring3) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'RING3_SYSCALL_DENIED',
              message: 'Ring 3 child workers cannot invoke sys_dispatch_card.',
              recoverable: false,
            ),
          );
        }
        final accessErr = checkBotTaskAccess(isAskPersona: false);
        if (accessErr != null) {
          return SyscallResult<Map<String, dynamic>>.failure(accessErr);
        }

        final coordinator = boardCoordinatorProvider?.call();
        if (coordinator == null) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'BOARD_COORDINATOR_UNAVAILABLE',
              message: 'No BoardCoordinator is attached to this session.',
              recoverable: false,
            ),
          );
        }

        final agentHomeDir = executionRoots.agentHomeDir!;
        final rawAssignee = (exec.args['assigneePersonaId'] as String).trim();
        final resolvedAssignee = resolveExistingPersonaIdInBotHome(
          agentHomeDir,
          rawAssignee,
        );
        if (resolvedAssignee == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'PERSONA_NOT_FOUND',
              message:
                  'Assignee persona "$rawAssignee" does not exist in Bot Home "$agentHomeDir".',
              recoverable: true,
            ),
          );
        }

        String? resolvedReviewer;
        final rawReviewer = (exec.args['reviewerPersonaId'] as String?)?.trim();
        if (rawReviewer != null && rawReviewer.isNotEmpty) {
          resolvedReviewer = resolveExistingPersonaIdInBotHome(
            agentHomeDir,
            rawReviewer,
          );
          if (resolvedReviewer == null) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'PERSONA_NOT_FOUND',
                message:
                    'Reviewer persona "$rawReviewer" does not exist in Bot Home "$agentHomeDir".',
                recoverable: true,
              ),
            );
          }
          if (resolvedReviewer.toLowerCase() ==
              resolvedAssignee.toLowerCase()) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'REVIEWER_SAME_AS_ASSIGNEE',
                message:
                    'reviewerPersonaId must differ from assigneePersonaId to satisfy Segregation of Duties.',
                recoverable: true,
              ),
            );
          }
        }

        String? assignedModel;
        final rawModel = (exec.args['assignedModel'] as String?)?.trim();
        if (rawModel != null && rawModel.isNotEmpty) {
          final parsed = ModelIdentifier.parse(rawModel);
          if (!parsed.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(parsed.error!);
          }
          final policyErr = modelPolicy?.validateModel(parsed.value!);
          if (policyErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(policyErr);
          }
          assignedModel = parsed.value!.canonicalId;
        }

        String? assignedReasoningEffort;
        final rawEffort = exec.args['assignedReasoningEffort'];
        if (rawEffort != null) {
          final parsedEffort = ReasoningEffort.parseOptional(
            rawEffort,
            fieldName: 'assignedReasoningEffort',
          );
          if (!parsedEffort.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              parsedEffort.error!,
            );
          }
          assignedReasoningEffort = parsedEffort.value!.effort?.wireValue;
        }

        CardBudget budget = const CardBudget();
        final rawBudget = exec.args['budget'];
        if (rawBudget is Map) {
          final budgetMap = rawBudget.map<String, dynamic>(
            (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
          );
          try {
            budget = CardBudget.fromJson(budgetMap);
          } on FormatException catch (e) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_CARD_BUDGET',
                message: e.message,
                recoverable: true,
              ),
            );
          }
          final budgetErr = budget.validate();
          if (budgetErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(budgetErr);
          }
        }

        final autoStart = (exec.args['autoStart'] as bool?) ?? true;
        final rawTargetDir = (exec.args['targetWorkspaceDir'] as String?)?.trim();
        final effectiveTargetDir =
            (rawTargetDir != null && rawTargetDir.isNotEmpty)
                ? rawTargetDir
                : workspaceHostRootProvider();

        final createRes = await coordinator.createCard(
          cardId: (exec.args['cardId'] as String?)?.trim(),
          title: (exec.args['title'] as String).trim(),
          description: (exec.args['description'] as String).trim(),
          acceptanceCriteria: (exec.args['acceptanceCriteria'] as String).trim(),
          parentTaskId: (exec.args['parentTaskId'] as String?)?.trim(),
          targetWorkspaceDir: effectiveTargetDir,
          assigneePersonaId: resolvedAssignee,
          reviewerPersonaId: resolvedReviewer,
          assignedModel: assignedModel,
          assignedReasoningEffort: assignedReasoningEffort,
          autoStart: autoStart,
          maxReworks:
              (exec.args['maxReworks'] as int?) ?? BoardCard.defaultMaxReworks,
          maxReplans:
              (exec.args['maxReplans'] as int?) ?? BoardCard.defaultMaxReplans,
          budget: budget,
          actorType: BoardActorType.bot,
          actorId: callerPersonaId,
        );
        if (!createRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(createRes.error!);
        }

        final card = createRes.value!;
        emitTeam(
          TeamEvent(
            kind: TeamEventKind.cardDispatched,
            personaId: callerPersonaId,
            targetPersonaId: resolvedAssignee,
            contextId: 'card:${card.cardId}',
            runPhase: 'task',
            summary:
                'Dispatched card "${card.cardId}" (${card.title}) to @$resolvedAssignee (autoStart=$autoStart).',
            timestampUtc: effectiveClock().toUtc().toIso8601String(),
            details: <String, dynamic>{
              'cardId': card.cardId,
              'autoStarted': autoStart,
              'reviewerPersonaId': ?resolvedReviewer,
            },
          ),
        );

        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'card': card.toJson(),
          'autoStarted': autoStart,
        });
      },
    ),

    // -------------------------------------------------------------------------
    // 3. sys_board_transition (Segregation-of-Duties enforced bot transition)
    // -------------------------------------------------------------------------
    SyscallDefinition(
      name: sysBoardTransitionName,
      requiredRight: CapRight.vcsTx,
      kind: 'edit',
      applyIoCap: false,
      validateArgs: (args) {
        final accessErr = checkBotTaskAccess(isAskPersona: false);
        if (accessErr != null) {
          return accessErr;
        }
        final cardId = args['cardId'];
        if (cardId is! String || cardId.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_ID',
            message: 'Argument "cardId" must be a non-empty string.',
            recoverable: true,
          );
        }
        final rawToState = args['toState'];
        if (rawToState is! String ||
            BoardCardState.tryParse(rawToState) == null) {
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_STATE',
            message: 'Invalid target board state "$rawToState".',
            recoverable: true,
          );
        }
        final comment = args['comment'];
        if (comment != null && comment is! String) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "comment" must be a string when provided.',
            recoverable: true,
          );
        }
        return null;
      },
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'cardId': v['cardId'],
          'fromState': v['fromState'],
          'toState': v['toState'],
          'wasRework': v['wasRework'],
          'wasEscalatedToNeedsInput': v['wasEscalatedToNeedsInput'],
        };
      },
      handler: (exec) async {
        if (exec.pcb.ring == ProtectionRing.ring3) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'RING3_SYSCALL_DENIED',
              message:
                  'Ring 3 child workers cannot invoke sys_board_transition.',
              recoverable: false,
            ),
          );
        }
        final accessErr = checkBotTaskAccess(isAskPersona: false);
        if (accessErr != null) {
          return SyscallResult<Map<String, dynamic>>.failure(accessErr);
        }

        final coordinator = boardCoordinatorProvider?.call();
        if (coordinator == null) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'BOARD_COORDINATOR_UNAVAILABLE',
              message: 'No BoardCoordinator is attached to this session.',
              recoverable: false,
            ),
          );
        }

        final cardId = (exec.args['cardId'] as String).trim();
        final toState = BoardCardState.tryParse(exec.args['toState'] as String)!;
        final comment = exec.args['comment'] as String?;

        // Kernel strictly binds actorType=bot and actorPersonaId=callerPersonaId ([D-909] §1.2(3)).
        final res = await coordinator.transitionCard(
          cardId: cardId,
          toState: toState,
          actorType: BoardActorType.bot,
          actorPersonaId: callerPersonaId,
          comment: comment,
        );
        if (!res.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(res.error!);
        }

        final outcome = res.value!;
        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'cardId': outcome.card.cardId,
          'fromState': outcome.fromState.wireValue,
          'toState': outcome.toState.wireValue,
          'wasRework': outcome.wasRework,
          'wasEscalatedToNeedsInput': outcome.wasEscalatedToNeedsInput,
          'escalationReason': ?outcome.escalationReason,
          'card': outcome.card.toJson(),
        });
      },
    ),
  ];
}

String _clip(String raw, int maxChars) {
  final singleLine = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (singleLine.length <= maxChars) {
    return singleLine;
  }
  return '${singleLine.substring(0, maxChars - 3)}...';
}
