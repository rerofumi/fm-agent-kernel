import 'dart:async';

import 'package:agent_domain/agent_domain.dart' show ExecutionRoots, SessionKey;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        GroupChatRpcDelegate,
        ManagedActorSession,
        ServiceCommandSpec,
        ServiceHostCore,
        ServiceHostExtensions,
        ServiceHostRuntime,
        ServiceHostWorkspace,
        ServiceManifest,
        ServiceRpcRegistrar,
        ServiceSessionCompilationContext,
        ServiceSessionContribution,
        SessionLifecyclePolicy,
        SystemService,
        SystemServiceHost,
        listPersonaIdsInBotHome;
import 'package:agent_wire/agent_wire.dart';

import 'conference_protocol.dart';
import 'convene/conference_convene_runner.dart';
import 'group_chat_models.dart';
import 'group_chat_orchestrator.dart';
import 'rpc/conference_rpc_handlers.dart';
import 'syscalls/conference_command_specs.dart';

/// Ring 1 [SystemService] providing multi-persona read-only conference orchestration
/// (`brainstorm`, `delphi`, `debate`) for both human-facing `chat:group` discussions
/// and agent-initiated `conference_convene` mini-conferences ([D-2704], [D-2708], [D-2709]).
class ConferenceSystemService implements SystemService, GroupChatRpcDelegate {
  ConferenceSystemService({
    GroupChatOrchestrator? orchestrator,
    ConferenceConveneRunner? conveneRunner,
    DateTime Function()? clock,
  })  : _injectedOrchestrator = orchestrator,
        _injectedConveneRunner = conveneRunner,
        _clock = clock;

  static const String kServiceId = 'conference';
  static const String kVersion = '1.0.0';
  static const String kDisplayName =
      'Multi-Persona Conference & Discussion Protocols';
  static const String kDescription =
      'Multi-persona read-only conference orchestration supporting brainstorm, delphi (anti-anchoring independent synthesis), and debate (proponent/opponent/adjudicator) protocols.';
  static const String kWhenToUse =
      'Convening an isolated read-only multi-persona conference (`conference_convene`) when trade-offs, design options, or root-cause hypotheses benefit from structured specialist deliberation.';
  static const String kCapabilityScope = 'svc:conference';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_conference');

  static const Set<String> kOwnedSessionKeyPrefixes = <String>{
    'chat:group',
    'conference:',
  };

  static const Set<String> kRpcMethods = <String>{
    AcpMethods.groupChatSend,
    AcpMethods.groupChatCancel,
  };

  static const Set<String> kRpcNotifications = <String>{
    AcpNotifications.chatEvent,
  };

  final GroupChatOrchestrator? _injectedOrchestrator;
  final ConferenceConveneRunner? _injectedConveneRunner;
  final DateTime Function()? _clock;

  late ServiceHostCore _core;
  late ServiceHostWorkspace _workspace;
  late GroupChatOrchestrator _orchestrator;
  late ConferenceConveneRunner _conveneRunner;
  bool _mounted = false;
  bool _disposed = false;

  late final ServiceManifest _manifest = ServiceManifest(
    serviceId: kServiceId,
    version: kVersion,
    displayName: kDisplayName,
    description: kDescription,
    whenToUse: kWhenToUse,
    ownedSessionKeyPrefixes: kOwnedSessionKeyPrefixes,
    ownedWorkspacePrefixes: const <String>{},
    botHomeReadOnlySubpaths: const <String>[],
    botHomeWritableExceptions: const <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
    rpcMethods: kRpcMethods,
    rpcNotifications: kRpcNotifications,
    commands: <ServiceCommandSpec>[
      buildConferenceConveneCommandSpec(
        runnerProvider: () => conveneRunner,
      ),
    ],
  );

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  /// The active human-facing `chat:group` orchestrator (available after mount or injection).
  GroupChatOrchestrator get orchestrator =>
      _mounted ? _orchestrator : _injectedOrchestrator!;

  /// The active agent-facing `conference_convene` runner (available after mount or injection).
  ConferenceConveneRunner get conveneRunner =>
      _mounted ? _conveneRunner : _injectedConveneRunner!;

  /// Mounts this service with the 4 narrow host facades ([D-2704] §4.2).
  void mountWith({
    required ServiceHostCore core,
    required ServiceHostWorkspace workspace,
    required ServiceHostRuntime runtime,
    required ServiceHostExtensions extensions,
  }) {
    _core = core;
    _workspace = workspace;
    final effectiveClock = _clock ?? core.clock;

    if (_injectedOrchestrator != null) {
      _orchestrator = _injectedOrchestrator;
      final existingListener = _orchestrator.onEvent;
      _orchestrator.onEvent = (event) {
        existingListener?.call(event);
        _forwardGroupChatEvent(event);
      };
    } else {
      _orchestrator = GroupChatOrchestrator(
        sessionManager: runtime.actorManager,
        clock: effectiveClock,
        onEvent: _forwardGroupChatEvent,
        decisionPortProvider: () => runtime.decisionEvaluationPort,
      );
    }

    _conveneRunner = _injectedConveneRunner ??
        ConferenceConveneRunner(
          clock: effectiveClock,
          onRoundStarted: _onConveneRoundStarted,
          onRoundCompleted: _onConveneRoundCompleted,
        );

    _mounted = true;
    _disposed = false;

    extensions.registerGroupChatRpcDelegate(this);
    extensions.registerPersonaUsageGuard(_checkPersonaInUse);
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    ConferenceRpcHandlers(
      core: _core,
      workspace: _workspace,
      orchestrator: _orchestrator,
      onRoundStarted: _onGroupRoundStarted,
      onRoundCompleted: _onGroupRoundCompleted,
    ).registerRoutes(registrar);
  }

  void _forwardGroupChatEvent(GroupChatEvent event) {
    if (_disposed || !_mounted || _core.isDisposed) {
      return;
    }
    _core.sendNotification(AcpNotifications.chatEvent, event.toJson());
  }

  void _publishEvent(String topic, Map<String, dynamic> payload) {
    if (_disposed || !_mounted || _core.isDisposed) {
      return;
    }
    _core.eventBus.publish(topic, payload);
  }

  void _onGroupRoundStarted({
    required String groupRunId,
    required String agentHomeDir,
    required ConferenceProtocol protocol,
    required int maxBotTurns,
    required String timestampUtc,
  }) {
    _publishEvent('conference.round.started', <String, dynamic>{
      'source': 'group_chat',
      'runId': groupRunId,
      'protocol': protocol.wireValue,
      'agentHomeDir': agentHomeDir,
      'streamContextId': GroupChatOrchestrator.groupStreamContextId,
      'participants': listPersonaIdsInBotHome(agentHomeDir),
      'maxBotTurns': maxBotTurns,
      'timestampUtc': timestampUtc,
    });
  }

  void _onGroupRoundCompleted({
    required String groupRunId,
    required String agentHomeDir,
    required ConferenceProtocol protocol,
    required List<String> speakers,
    required int botTurnsExecuted,
    required int maxBotTurns,
    required int passCount,
    required String stopReason,
    required String timestampUtc,
  }) {
    _publishEvent('conference.round.completed', <String, dynamic>{
      'source': 'group_chat',
      'runId': groupRunId,
      'protocol': protocol.wireValue,
      'agentHomeDir': agentHomeDir,
      'streamContextId': GroupChatOrchestrator.groupStreamContextId,
      'participants': listPersonaIdsInBotHome(agentHomeDir),
      'speakers': speakers,
      'botTurnsExecuted': botTurnsExecuted,
      'maxBotTurns': maxBotTurns,
      'passCount': passCount,
      'stopReason': stopReason,
      'timestampUtc': timestampUtc,
    });
  }

  void _onConveneRoundStarted({
    required String conveneId,
    required String contextId,
    required String agentHomeDir,
    required ConferenceProtocol protocol,
    required List<String> participants,
    required int maxBotTurns,
    required String timestampUtc,
  }) {
    _publishEvent('conference.round.started', <String, dynamic>{
      'source': 'convene',
      'runId': conveneId,
      'protocol': protocol.wireValue,
      'agentHomeDir': agentHomeDir,
      'streamContextId': contextId,
      'participants': participants,
      'maxBotTurns': maxBotTurns,
      'timestampUtc': timestampUtc,
    });
  }

  void _onConveneRoundCompleted({
    required String conveneId,
    required String contextId,
    required String agentHomeDir,
    required ConferenceProtocol protocol,
    required List<String> participants,
    required List<String> speakers,
    required int botTurnsExecuted,
    required int maxBotTurns,
    required int passCount,
    required String stopReason,
    required String timestampUtc,
  }) {
    _publishEvent('conference.round.completed', <String, dynamic>{
      'source': 'convene',
      'runId': conveneId,
      'protocol': protocol.wireValue,
      'agentHomeDir': agentHomeDir,
      'streamContextId': contextId,
      'participants': participants,
      'speakers': speakers,
      'botTurnsExecuted': botTurnsExecuted,
      'maxBotTurns': maxBotTurns,
      'passCount': passCount,
      'stopReason': stopReason,
      'timestampUtc': timestampUtc,
    });
  }

  FutureOr<SyscallError?> _checkPersonaInUse({
    required String agentHomeDir,
    required String canonicalPersonaId,
  }) {
    if (!_mounted || _disposed) {
      return null;
    }
    if (_orchestrator.isPersonaParticipating(agentHomeDir, canonicalPersonaId) ||
        _conveneRunner.isPersonaParticipating(
          agentHomeDir,
          canonicalPersonaId,
        )) {
      return SyscallError(
        code: SyscallErrorCode.econflict,
        reason: 'PERSONA_IN_USE',
        message:
            'Persona "$canonicalPersonaId" is currently participating in an active conference discussion.',
        recoverable: true,
      );
    }
    return null;
  }

  // --- GroupChatRpcDelegate ---

  @override
  bool isGroupDiscussionActive(String agentHomeDir) {
    if (!_mounted || _disposed) {
      return false;
    }
    return _orchestrator.isDiscussionActive(agentHomeDir);
  }

  @override
  FutureOr<void> onGroupChatSessionReset(String agentHomeDir) {}

  // --- SystemService ---

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    // Layer 1 recursion & privilege guard ([D-2708] §3.2):
    // Grant `svc:conference` (`CapRight.read`) ONLY in Bot Mode outside group/consult/conference sessions.
    final allowed = ctx.roots.isBotMode &&
        ctx.roots.agentHomeDir != null &&
        ctx.roots.agentHomeDir!.trim().isNotEmpty &&
        !ctx.isGroupChatSession &&
        !ctx.isConsultSession &&
        !(ctx.sessionKey?.isGroupChatContext ?? false);
    if (!allowed) {
      return ServiceSessionContribution.empty;
    }
    return ServiceSessionContribution(
      extraServiceCapabilities: <CapabilityEntry>[
        CapabilityEntry(
          handle: kCapabilityHandle,
          resourceScope: kCapabilityScope,
          rights: const <CapRight>{CapRight.read},
        ),
      ],
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    final activeGroup =
        (_mounted && !_disposed) ? _orchestrator.activeDiscussionCount : 0;
    final activeConvene =
        (_mounted && !_disposed) ? _conveneRunner.activeRunCount : 0;
    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        'conference': <String, dynamic>{
          'activeGroupDiscussions': activeGroup,
          'activeConveneRuns': activeConvene,
        },
      },
    };
  }

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) {
    if (!_mounted || _disposed) {
      return false;
    }
    return _orchestrator.isDiscussionActive(previousAgentHomeDir) ||
        _conveneRunner.hasActiveRunsForHome(previousAgentHomeDir);
  }

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    if (_mounted) {
      await _orchestrator.dispose();
      await _conveneRunner.dispose();
    } else {
      await _injectedOrchestrator?.dispose();
      await _injectedConveneRunner?.dispose();
    }
  }
}
