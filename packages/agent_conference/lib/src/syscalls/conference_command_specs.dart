import 'package:agent_domain/agent_domain.dart' show ExecutionRoots;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ServiceCommandBindingContext,
        ServiceCommandEffect,
        ServiceCommandSpec,
        ServiceExposureTier,
        SyscallAccessContext,
        SyscallAccessGuard,
        SyscallExposurePolicy;

import '../conference_protocol.dart';
import '../convene/conference_convene_runner.dart';

/// Canonical command name for agent-initiated isolated mini-conferences ([D-2708]).
const String kConferenceConveneCommandName = 'conference_convene';

/// JSON Schema (`type: 'object'`, JSON-round-trippable) for `conference_convene` ([D-2708] §3.1).
const Map<String, dynamic> kConferenceConveneInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'topic': <String, dynamic>{
      'type': 'string',
      'description':
          'Non-empty question, design trade-off, or hypothesis for the multi-persona conference to deliberate.',
    },
    'protocol': <String, dynamic>{
      'type': 'string',
      'enum': <String>['brainstorm', 'delphi', 'debate'],
      'description':
          'Discussion protocol: "delphi" (default; independent anti-anchoring evaluations then synthesis), "debate" (proponent vs opponent then adjudication), or "brainstorm" (@mention + round-robin [PASS]).',
    },
    'participants': <String, dynamic>{
      'type': 'array',
      'items': <String, dynamic>{'type': 'string'},
      'description':
          'Optional list of existing Bot Home persona IDs to include (defaults to @mentions in topic or all Bot Home personas).',
    },
    'maxBotTurns': <String, dynamic>{
      'type': 'integer',
      'minimum': 1,
      'maximum': 12,
      'description':
          'Maximum total participant turns for this mini-conference (1..12, default 6).',
    },
    'defaultResponderPersonaId': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional existing Bot Home persona ID acting as synthesizer (delphi), adjudicator (debate), or initial speaker (brainstorm).',
    },
    'targetWorkspaceDir': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional Jujutsu (.jj) repository path mounted read-only at /workspace for participants (defaults to caller workspace).',
    },
  },
  'required': <String>['topic'],
};

/// Concrete invocation example returned by `sys_service_describe(service: 'conference', command: 'conference_convene')` ([D-2708] §3.1).
const Map<String, dynamic> kConferenceConveneExample = <String, dynamic>{
  'topic':
      'Compare append-only JSONL vs SQLite WAL for local event persistence and recommend one.',
  'protocol': 'delphi',
  'participants': <String>['architect', 'reviewer'],
  'maxBotTurns': 4,
};

/// Validates `conference_convene` inner arguments with zero side effects ([D-2708] §3.1).
SyscallError? validateConferenceConveneArgs(Map<String, dynamic> args) {
  final rawTopic = args['topic'];
  if (rawTopic is! String || rawTopic.trim().isEmpty) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'EMPTY_CONFERENCE_TOPIC',
      message: 'conference_convene requires a non-empty string "topic".',
      recoverable: true,
    );
  }

  final protocolRes = ConferenceProtocol.parseOptional(
    args['protocol'],
    defaultProtocol: ConferenceProtocol.delphi,
  );
  if (!protocolRes.ok) {
    return protocolRes.error;
  }

  if (args.containsKey('participants') && args['participants'] != null) {
    final rawParticipants = args['participants'];
    if (rawParticipants is! List || rawParticipants.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_PARTICIPANTS',
        message: 'participants must be a non-empty array of persona IDs.',
        recoverable: true,
      );
    }
    for (final item in rawParticipants) {
      if (item is! String || item.trim().isEmpty) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PARTICIPANTS',
          message: 'Each participants entry must be a non-empty persona ID string.',
          recoverable: true,
        );
      }
      final trimmed = item.trim();
      if (trimmed.toLowerCase() != 'default' &&
          !ExecutionRoots.isValidPersonaId(trimmed)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PARTICIPANTS',
          message: 'Invalid persona ID "$trimmed" in participants.',
          recoverable: true,
        );
      }
    }
  }

  if (args.containsKey('maxBotTurns') && args['maxBotTurns'] != null) {
    final rawMax = args['maxBotTurns'];
    if (rawMax is! int ||
        rawMax < ConferenceConveneBudget.minMaxBotTurns ||
        rawMax > ConferenceConveneBudget.maxAllowedBotTurns) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_MAX_BOT_TURNS',
        message:
            'maxBotTurns must be an integer between ${ConferenceConveneBudget.minMaxBotTurns} and ${ConferenceConveneBudget.maxAllowedBotTurns}.',
        recoverable: true,
      );
    }
  }

  if (args.containsKey('defaultResponderPersonaId') &&
      args['defaultResponderPersonaId'] != null) {
    final rawDef = args['defaultResponderPersonaId'];
    if (rawDef is! String || rawDef.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_PERSONA_ID',
        message: 'defaultResponderPersonaId must be a non-empty string.',
        recoverable: true,
      );
    }
    final trimmed = rawDef.trim();
    if (trimmed.toLowerCase() != 'default' &&
        !ExecutionRoots.isValidPersonaId(trimmed)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_PERSONA_ID',
        message: 'Invalid defaultResponderPersonaId "$trimmed".',
        recoverable: true,
      );
    }
  }

  if (args.containsKey('targetWorkspaceDir') &&
      args['targetWorkspaceDir'] != null) {
    final rawDir = args['targetWorkspaceDir'];
    if (rawDir is! String || rawDir.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_TARGET_WORKSPACE',
        message: 'targetWorkspaceDir must be a non-empty string when provided.',
        recoverable: true,
      );
    }
  }

  return null;
}

/// Builds the single `discoverable` [ServiceCommandSpec] (`conference_convene`)
/// exposed by `ConferenceSystemService.manifest` ([D-2708]).
ServiceCommandSpec buildConferenceConveneCommandSpec({
  required ConferenceConveneRunner Function() runnerProvider,
}) {
  final accessGuard = SyscallAccessGuard.compose(<SyscallAccessGuard>[
    SyscallAccessGuard.denyRing3(
      message: 'Ring 3 child workers cannot invoke conference_convene.',
    ),
    SyscallAccessGuard.denyConsultSession(
      reason: 'CONSULT_CONFERENCE_DENIED',
      message:
          'conference_convene is forbidden inside a read-only consultation session.',
    ),
    SyscallAccessGuard.denyGroupChat(
      message:
          'conference_convene is forbidden inside a group-chat or conference session.',
    ),
    SyscallAccessGuard.requireBotMode(
      message: 'conference_convene requires Bot Mode (--bot-home).',
    ),
    SyscallAccessGuard.requireTaskPhase(
      messageBuilder: (phase) =>
          'conference_convene is only permitted during Task Phase (current: ${phase.wireValue}).',
    ),
  ]);

  SyscallError? evaluateLayer3Guard(
    ServiceCommandBindingContext sessionContext,
    ProcessControlBlock pcb,
  ) {
    final isGroupChat = sessionContext.bootstrap.isGroupChatSession ||
        (sessionContext.sessionKey?.isGroupChatContext ?? false);
    final ctx = SyscallAccessContext(
      executionRoots: sessionContext.bootstrap.executionRoots,
      runPhase: sessionContext.bootstrap.runPhase,
      isConsultSession: sessionContext.bootstrap.isConsultSession,
      isGroupChatSession: isGroupChat,
      pcb: pcb,
    );
    return accessGuard.evaluate(ctx);
  }

  return ServiceCommandSpec(
    name: kConferenceConveneCommandName,
    description:
        'Convene an isolated, read-only multi-persona mini-conference (delphi, debate, or brainstorm) with an isolated mini-budget and no side effects on chat:group.',
    inputSchema: kConferenceConveneInputSchema,
    example: kConferenceConveneExample,
    effect: ServiceCommandEffect.read,
    requiredRight: CapRight.read,
    exposureTier: ServiceExposureTier.discoverable,
    exposurePolicy: const SyscallExposurePolicy(
      allowedInRing2: true,
      allowedInRing3: false,
      allowedInConsultSession: false,
      allowedInGroupChat: false,
      allowedInBootstrapPhase: false,
      requiresBotModeTaskPhase: true,
      opensPassGateOnMutation: false,
    ),
    opensPassGateOnMutation: false,
    applyIoCap: true,
    cappedTextFields: const <String>['conclusion'],
    legacyAliases: const <String>[],
    displayKind: 'think',
    formatDisplayTitle: (args) =>
        'Convene conference (${args['protocol'] ?? 'delphi'})',
    validateArgs: validateConferenceConveneArgs,
    checkPreconditions: (sessionContext, pcb, _) async =>
        evaluateLayer3Guard(sessionContext, pcb),
    resultSummaryBuilder: (_, result) {
      if (!result.ok || result.value == null) {
        return null;
      }
      final v = result.value!;
      return <String, dynamic>{
        'conveneId': v['conveneId'],
        'protocol': v['protocol'],
        'participants': v['participants'],
        'speakers': v['speakers'],
        'botTurnsExecuted': v['botTurnsExecuted'],
        'stopReason': v['stopReason'],
        'usage': v['usage'],
      };
    },
    handler: (sessionContext, execContext) async {
      // Layer 3 defense-in-depth inside handler as well as checkPreconditions ([D-2708] §3.2).
      final guardErr = evaluateLayer3Guard(sessionContext, execContext.pcb);
      if (guardErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(guardErr);
      }

      final args = execContext.args;
      final validationErr = validateConferenceConveneArgs(args);
      if (validationErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(validationErr);
      }

      final topic = (args['topic'] as String).trim();
      final protocol = ConferenceProtocol.parseOptional(
        args['protocol'],
        defaultProtocol: ConferenceProtocol.delphi,
      ).value!;
      final rawParticipants = args['participants'] as List<dynamic>?;
      final explicitParticipants = rawParticipants
          ?.map((e) => (e as String).trim())
          .toList(growable: false);
      final maxBotTurns = (args['maxBotTurns'] as int?) ??
          ConferenceConveneBudget.defaultMaxBotTurns;
      final defaultResponderPersonaId =
          (args['defaultResponderPersonaId'] as String?)?.trim();
      final targetWorkspaceDir =
          (args['targetWorkspaceDir'] as String?)?.trim();

      return runnerProvider().run(
        sessionContext: sessionContext,
        execContext: execContext,
        topic: topic,
        protocol: protocol,
        explicitParticipants: explicitParticipants,
        maxBotTurns: maxBotTurns,
        defaultResponderPersonaId: defaultResponderPersonaId,
        targetWorkspaceDir: targetWorkspaceDir,
      );
    },
  );
}
