import 'package:agent_drivers/agent_drivers.dart' show ModelPolicy;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'growth_coordinator.dart';
import 'rpc/growth_rpc_handlers.dart';
import 'runner/growth_status_inspector.dart';
import 'runner/retrospective_runner.dart';
import 'distiller/trajectory_distiller.dart';

/// Hidden Ring 1 [SystemService] providing autonomous retrospective learning,
/// skill telemetry/maturity promotion, revert, and shared skill promotion ([D-2508]).
///
/// Declares zero LLM-exposed commands (`Segment 0` token delta = `0`) and integrates
/// solely via Plane 3 [SystemEventBus], generic [BackgroundJobPort], and 5 ACP RPCs.
final class GrowthSystemService implements SystemService {
  GrowthSystemService({
    RetrospectiveJobExecutor? executor,
    this.distiller = const TrajectoryDistiller(),
    this.retrospectiveIdleDelay = const Duration(minutes: 3),
    this.retrospectiveTriageThreshold =
        GrowthCoordinator.defaultRetrospectiveTriageThreshold,
    this.decisionTriageTimeout =
        GrowthCoordinator.defaultDecisionTriageTimeout,
    this.modelPolicy,
    this.startupModel,
    this.startupFallbackModel,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openCodeGoBaseUrl,
    this.openAiCompatBaseUrl,
    this.providerBaseUrls = const <String, String>{},
    this.jjExecutable,
    this.redactor,
    this.clock,
  }) : _injectedExecutor = executor;

  static const Set<String> kRpcMethods = GrowthRpcMethods.all;

  static const ServiceManifest kManifest = ServiceManifest(
    serviceId: 'growth',
    version: '1.0.0',
    displayName: 'Autonomous Growth & Retrospective',
    description:
        'Background trajectory distillation, isolated ws-retro retrospective learning, skill telemetry/maturity promotion, revert, and shared skill governance.',
    whenToUse:
        'Not exposed to LLM agents (hidden background service driven by SystemEventBus, BackgroundJobPort, and ACP governance RPCs).',
    commands: <ServiceCommandSpec>[],
    ownedSessionKeyPrefixes: <String>{'retro:'},
    ownedWorkspacePrefixes: <String>{'ws-retro-'},
    botHomeReadOnlySubpaths: <String>[],
    botHomeWritableExceptions: <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
    rpcMethods: kRpcMethods,
    rpcNotifications: <String>{AcpNotifications.growthEvent},
  );

  static const List<String> kSubscribedTopics = <String>[
    'kernel.session.prompt_started',
    'kernel.session.turn_settled',
    'kernel.session.evicted',
    'kernel.session.rollback_completed',
    'kernel.session.persona_bootstrapped',
    'kanban.learning_confirmed',
  ];

  final RetrospectiveJobExecutor? _injectedExecutor;
  final TrajectoryDistiller distiller;
  final Duration retrospectiveIdleDelay;
  final double retrospectiveTriageThreshold;
  final Duration decisionTriageTimeout;
  final ModelPolicy? modelPolicy;
  final String? startupModel;
  final String? startupFallbackModel;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openCodeGoBaseUrl;
  final String? openAiCompatBaseUrl;
  final Map<String, String> providerBaseUrls;
  final String? jjExecutable;
  final SecretRedactor? redactor;
  final DateTime Function()? clock;

  ServiceHostCore? _core;
  ServiceHostWorkspace? _workspace;
  ServiceHostRuntime? _runtime;
  GrowthCoordinator? _coordinator;
  final List<SystemEventSubscription> _subscriptions =
      <SystemEventSubscription>[];
  bool _disposed = false;

  @override
  ServiceManifest get manifest => kManifest;

  @override
  String get serviceId => kManifest.serviceId;

  bool get isDisposed => _disposed;

  /// Active [GrowthCoordinator] once mounted via [mountWith] / [onMount].
  GrowthCoordinator? get coordinator => _coordinator;

  /// Narrow-facade mount requiring only [ServiceHostCore], [ServiceHostWorkspace],
  /// and [ServiceHostRuntime] (never `ServiceHostExtensions`) ([D-2508]).
  void mountWith({
    required ServiceHostCore core,
    required ServiceHostWorkspace workspace,
    required ServiceHostRuntime runtime,
  }) {
    if (_disposed) {
      return;
    }
    _cancelSubscriptions();
    _core = core;
    _workspace = workspace;
    _runtime = runtime;

    final effectiveClock = clock ?? core.clock;
    final effectiveJjExecutable = jjExecutable ?? workspace.jjExecutable;

    final executor = _injectedExecutor ??
        RetrospectiveRunner(
          repoLockRegistry: workspace.repoLockRegistry,
          providerQueue: runtime.providerQueue,
          modelPolicy: modelPolicy,
          startupModel: startupModel,
          startupFallbackModel: startupFallbackModel,
          localOllamaBaseUrl: localOllamaBaseUrl,
          ollamaCloudBaseUrl: ollamaCloudBaseUrl,
          openRouterBaseUrl: openRouterBaseUrl,
          openAiBaseUrl: openAiBaseUrl,
          geminiBaseUrl: geminiBaseUrl,
          nousPortalBaseUrl: nousPortalBaseUrl,
          openCodeGoBaseUrl: openCodeGoBaseUrl,
          openAiCompatBaseUrl: openAiCompatBaseUrl,
          providerBaseUrls: providerBaseUrls,
          jjExecutable: effectiveJjExecutable,
          redactor: redactor,
          clock: effectiveClock,
        );

    final coord = GrowthCoordinator(
      jobPort: runtime.backgroundJobs,
      repoLockRegistry: workspace.repoLockRegistry,
      executor: executor,
      distiller: distiller,
      retrospectiveIdleDelay: retrospectiveIdleDelay,
      decisionPortProvider: () => runtime.decisionEvaluationPort,
      retrospectiveTriageThreshold: retrospectiveTriageThreshold,
      decisionTriageTimeout: decisionTriageTimeout,
      jjExecutable: effectiveJjExecutable,
      redactor: redactor,
      clock: effectiveClock,
      onGrowthEvent: _emitGrowthEvent,
      onSkillsLearned: (
        agentHomeDir,
        personaId,
        learnedSkills, {
        growthNotice,
      }) {
        if (_disposed || core.isDisposed) {
          return;
        }
        runtime.actorManager.applyLearnedSkillsToActiveSessions(
          agentHomeDir,
          personaId,
          learnedSkills,
          growthNotice: growthNotice,
        );
      },
    );
    _coordinator = coord;

    _subscriptions.add(
      core.eventBus.subscribe(
        'kernel.session.prompt_started',
        (event) {
          if (_disposed || core.isDisposed) return;
          final sessionId = (event.payload['sessionId'] as String?) ?? '';
          coord.onPromptStarted(sessionId);
        },
      ),
    );
    _subscriptions.add(
      core.eventBus.subscribe(
        'kernel.session.turn_settled',
        (event) {
          if (_disposed || core.isDisposed) return;
          runtime.backgroundJobs.trackTask(
            coord.handleTurnSettledEvent(event.payload).then((_) {}),
          );
        },
      ),
    );
    _subscriptions.add(
      core.eventBus.subscribe(
        'kernel.session.evicted',
        (event) {
          if (_disposed || core.isDisposed) return;
          runtime.backgroundJobs.trackTask(
            coord.handleSessionEvictedEvent(event.payload).then((_) {}),
          );
        },
      ),
    );
    _subscriptions.add(
      core.eventBus.subscribe(
        'kernel.session.rollback_completed',
        (event) {
          if (_disposed || core.isDisposed) return;
          runtime.backgroundJobs.trackTask(
            coord.handleRollbackCompletedEvent(event.payload).then((_) {}),
          );
        },
      ),
    );
    _subscriptions.add(
      core.eventBus.subscribe(
        'kernel.session.persona_bootstrapped',
        (event) {
          if (_disposed || core.isDisposed) return;
          coord.handlePersonaBootstrappedEvent(event.payload);
        },
      ),
    );
    _subscriptions.add(
      core.eventBus.subscribe(
        'kanban.learning_confirmed',
        (event) {
          if (_disposed || core.isDisposed) return;
          runtime.backgroundJobs.trackTask(
            coord.handleKanbanLearningConfirmedEvent(event.payload).then((_) {}),
          );
        },
      ),
    );
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(
        core: host,
        workspace: host,
        runtime: host,
      );

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    final core = _core;
    final workspace = _workspace;
    final runtime = _runtime;
    final coord = _coordinator;
    if (core == null || workspace == null || runtime == null || coord == null) {
      throw StateError(
        'GrowthSystemService.registerRpcRoutes called before mountWith/onMount.',
      );
    }
    GrowthRpcHandlers(
      core: core,
      workspace: workspace,
      runtime: runtime,
      coordinator: coord,
      emitGrowthEvent: _emitGrowthEvent,
      redactor: redactor,
    ).registerRoutes(registrar);
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    final coord = _coordinator;
    if (coord == null) {
      return const <String, dynamic>{};
    }
    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        'growth': coord.buildCompactStatus(),
      },
    };
  }

  @override
  Future<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) async {
    final coord = _coordinator;
    if (coord == null) {
      return false;
    }
    return coord.hasActiveJobsForBotHome(previousAgentHomeDir);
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
    _cancelSubscriptions();
    final coord = _coordinator;
    _coordinator = null;
    if (coord != null) {
      await coord.dispose();
    }
    _core = null;
    _workspace = null;
    _runtime = null;
  }

  void _cancelSubscriptions() {
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
  }

  void _emitGrowthEvent(GrowthEvent event) {
    final core = _core;
    if (_disposed || core == null || core.isDisposed) {
      return;
    }
    core.sendNotification(AcpNotifications.growthEvent, event.toJson());
  }
}
