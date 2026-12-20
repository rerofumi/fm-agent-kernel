import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'acp_notification_broadcaster.dart';
import 'acp_rpc_params.dart';
import 'acp_workspace_scope_state.dart';

/// DI container owning the lifecycle (construction, wiring, reverse-order disposal)
/// of all daemon-wide runtime services for `AcpServer` ([D-1920]).
class AcpRuntimeContainer {
  AcpRuntimeContainer({
    required AcpServerConfig config,
    required AcpNotificationBroadcaster broadcaster,
    required AcpWorkspaceScopeState scopeState,
    required KernelBootstrap Function(KernelBootstrapConfig) bootstrapFactory,
    required KernelBootstrapConfig Function(KernelBootstrapConfig)
        defaultCustomizeConfig,
    required void Function(ManagedActorSession, {required bool restored})
        onSessionMaterialized,
    SessionLifecyclePolicyResolver? sessionPolicyResolver,
  }) {
    if (config.modelCatalogService != null) {
      modelCatalogService = config.modelCatalogService!;
      _ownsModelCatalogService = false;
    } else {
      modelCatalogService = ModelCatalogService(
        localOllamaBaseUrl: config.localOllamaBaseUrl,
        ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
        openRouterBaseUrl: config.openRouterBaseUrl,
        openAiBaseUrl: config.openAiBaseUrl,
        geminiBaseUrl: config.geminiBaseUrl,
        nousPortalBaseUrl: config.nousPortalBaseUrl,
        openAiCompatBaseUrl: config.openAiCompatBaseUrl,
        onWarning: (msg) => stderr.writeln('[model_catalog] $msg'),
      );
      _ownsModelCatalogService = true;
    }

    // Daemon-wide singletons shared across all sessions, workers, and retrospective jobs (`TA-01`, [D-813]).
    providerQueue = config.providerExecutionQueue ??
        ProviderExecutionQueue(clock: config.clock);
    repoLockRegistry = config.repoLockRegistry ?? JjRepositoryLockRegistry();
    if (config.eventBus != null) {
      eventBus = config.eventBus!;
      _ownsEventBus = false;
    } else {
      eventBus = SystemEventBus(clock: config.clock);
      _ownsEventBus = true;
    }

    final retroExecutor = config.retrospectiveExecutor ??
        RetrospectiveRunner(
          repoLockRegistry: repoLockRegistry,
          providerQueue: providerQueue,
          modelPolicy: config.modelPolicy,
          startupModel: config.startupModel,
          startupFallbackModel: config.startupFallbackModel,
          localOllamaBaseUrl: config.localOllamaBaseUrl,
          ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
          openRouterBaseUrl: config.openRouterBaseUrl,
          openAiBaseUrl: config.openAiBaseUrl,
          geminiBaseUrl: config.geminiBaseUrl,
          nousPortalBaseUrl: config.nousPortalBaseUrl,
          openAiCompatBaseUrl: config.openAiCompatBaseUrl,
          jjExecutable: config.jjExecutable,
          clock: config.clock,
        );

    jobScheduler = BackgroundJobScheduler(
      repoLockRegistry: repoLockRegistry,
      providerQueue: providerQueue,
      executor: retroExecutor,
      retrospectiveIdleDelay: config.retrospectiveIdleDelay,
      jjExecutable: config.jjExecutable,
      clock: config.clock,
      onGrowthEvent: broadcaster.emitGrowthEventNotification,
      onSkillsLearned: (homeDir, personaId, learnedSkills, {growthNotice}) {
        actorManager.applyLearnedSkillsToActiveSessions(
          homeDir,
          personaId,
          learnedSkills,
          growthNotice: growthNotice,
        );
      },
    );

    actorManager = ActorSessionManager(
      providerQueue: providerQueue,
      repoLockRegistry: repoLockRegistry,
      jobScheduler: jobScheduler,
      clock: config.clock,
      sessionIdleEvictThreshold: config.sessionIdleEvictThreshold,
      snapshotIdleReloadThreshold: config.snapshotIdleReloadThreshold,
      bootstrapFactory: bootstrapFactory,
      defaultCustomizeConfig: defaultCustomizeConfig,
      onSessionMaterialized: onSessionMaterialized,
      sessionPolicyResolver: sessionPolicyResolver,
      turnExecutionLimitsProvider: (session, {bool hasBoundTask = false}) {
        final steps = scopeState.effectiveMaxStepsForSession(
          session,
          hasBoundTask: hasBoundTask,
        );
        return (
          effectiveMaxSteps: steps,
          minSyscallsPerTurn: config.maxSyscallsPerTurn,
        );
      },
      jjExecutable: config.jjExecutable,
    );

    personaInspectionService = const PersonaInspectionService();
    // Persona-in-use protection is contributed by mounted Ring 1 services
    // via `PersonaManagementService.addUsageGuard` during `onMount`
    // (`SystemServiceHost.registerPersonaUsageGuard`; [D-2008], [D-2010]).
    personaManagementService = PersonaManagementService(
      repoLockRegistry: repoLockRegistry,
      actorSessionManager: actorManager,
      clock: config.clock,
      onEvent: broadcaster.emitPersonaEventNotification,
    );
    groupChatOrchestrator = GroupChatOrchestrator(
      sessionManager: actorManager,
      clock: config.clock,
      onEvent: broadcaster.emitGroupChatEventNotification,
    );
    processSignalDispatcher = ProcessSignalDispatcher(
      actorManager: actorManager,
    );
  }

  late final ModelCatalogService modelCatalogService;
  late final bool _ownsModelCatalogService;
  late final ProviderExecutionQueue providerQueue;
  late final JjRepositoryLockRegistry repoLockRegistry;
  late final SystemEventBus eventBus;
  late final bool _ownsEventBus;
  late final BackgroundJobScheduler jobScheduler;
  late final ActorSessionManager actorManager;
  late final PersonaInspectionService personaInspectionService;
  late final PersonaManagementService personaManagementService;
  late final GroupChatOrchestrator groupChatOrchestrator;
  late final ProcessSignalDispatcher processSignalDispatcher;

  /// Disposes runtime services in safe reverse dependency order.
  ///
  /// Mounted Ring 1 services are disposed by `AcpServer.dispose` before this
  /// runs ([D-2011] §6.4).
  Future<void> dispose({
    required Future<void> Function() disposeSessions,
  }) async {
    await groupChatOrchestrator.dispose();
    await personaManagementService.dispose();
    await jobScheduler.dispose();
    await disposeSessions();
    await actorManager.dispose();
    if (_ownsModelCatalogService) {
      modelCatalogService.close();
    }
    if (_ownsEventBus) {
      await eventBus.dispose();
    }
  }
}
