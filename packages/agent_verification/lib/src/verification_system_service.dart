import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        BackgroundJobExecutionResult,
        ManagedActorSession,
        ServiceCommandBindingContext,
        ServiceHostCore,
        ServiceHostRuntime,
        ServiceHostWorkspace,
        ServiceManifest,
        ServiceRpcRegistrar,
        ServiceSessionCompilationContext,
        ServiceSessionContribution,
        SessionLifecyclePolicy,
        SystemEvent,
        SystemEventSubscription,
        SystemService,
        SystemServiceHost;
import 'package:agent_wire/agent_wire.dart';

import 'verification_command_specs.dart';
import 'verification_report_store.dart';
import 'verification_sandbox_runner.dart';
import 'verification_suites_config.dart';

/// Ring 1 [SystemService] providing sterile `ws-verify-*` deterministic verification suites:
/// - Mode A: synchronous `TxHook.onTxSquash` pre-squash gate (`fast` suite)
/// - Mode B: `SystemEventBus` (`kanban.card_transitioned`) + `BackgroundJobPort` async review suite (`standard`)
/// - Mode C: discoverable `verification_run` / `verification_status` commands and Plane 2 status RPC
/// ([D-4301]..[D-4305]).
///
/// Zero direct dependency on `agent_kanban` or any other Ring 1 peer (`E3-6`).
final class VerificationSystemService
    implements SystemService, VerificationCommandRuntimeBridge {
  VerificationSystemService({
    DateTime Function()? clock,
    SecretRedactor? redactor,
    VerificationSandboxRunner? sandboxRunner,
    VerificationReportStore? reportStore,
  })  : _clock = clock,
        _sandboxRunner = sandboxRunner ??
            VerificationSandboxRunner(
              clock: clock,
              redactor: redactor,
            ),
        _reportStore = reportStore ?? VerificationReportStore();

  static const String kServiceId = 'verification';
  static const String kVersion = '1.0.0';
  static const String kDisplayName = 'Verification';
  static const String kDescription =
      'Sterile jj workspace deterministic verification suites and pre-squash quality gate.';
  static const String kWhenToUse =
      'Run declared verification suites (fast/standard/full) or inspect latest verification status.';
  static const String kCapabilityScope = 'svc:verification';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_verification');
  static const String kBackgroundJobType = 'verification_suite';
  static const String kKanbanCardTransitionedTopic = 'kanban.card_transitioned';
  static const String kPreSquashSuiteName = 'fast';
  static const String kReviewSuiteName = 'standard';

  static const Set<String> kRpcMethods = <String>{
    AcpMethods.verificationStatus,
  };

  static const Set<String> kOwnedWorkspacePrefixes = <String>{
    VerificationSandboxRunner.workspacePrefix,
  };

  static const List<String> kBotHomeReadOnlySubpaths = <String>[
    'services/verification',
  ];

  final DateTime Function()? _clock;
  final VerificationSandboxRunner _sandboxRunner;
  final VerificationReportStore _reportStore;

  ServiceHostCore? _core;
  ServiceHostWorkspace? _workspace;
  ServiceHostRuntime? _runtime;
  SystemEventSubscription? _kanbanTransitionSub;
  final Set<CancellationTokenSource> _activeCancelSources =
      <CancellationTokenSource>{};
  bool _mounted = false;
  bool _disposed = false;

  late final ServiceManifest _manifest = ServiceManifest(
    serviceId: kServiceId,
    version: kVersion,
    displayName: kDisplayName,
    description: kDescription,
    whenToUse: kWhenToUse,
    commands: buildVerificationCommandSpecs(bridge: this),
    rpcMethods: kRpcMethods,
    rpcNotifications: const <String>{},
    ownedSessionKeyPrefixes: const <String>{},
    ownedWorkspacePrefixes: kOwnedWorkspacePrefixes,
    botHomeReadOnlySubpaths: kBotHomeReadOnlySubpaths,
    botHomeWritableExceptions: const <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
  );

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  bool get isMounted => _mounted;
  bool get isDisposed => _disposed;

  VerificationReportStore get reportStore => _reportStore;
  VerificationSandboxRunner get sandboxRunner => _sandboxRunner;

  DateTime Function() get clock => _clock ?? _core?.clock ?? DateTime.now;

  /// Least-privilege mount accepting only [ServiceHostCore], [ServiceHostWorkspace],
  /// and [ServiceHostRuntime] (no extension-host surface, zero Ring 1 peer imports).
  void mountWith({
    required ServiceHostCore core,
    required ServiceHostWorkspace workspace,
    required ServiceHostRuntime runtime,
  }) {
    if (_disposed) {
      return;
    }
    _core = core;
    _workspace = workspace;
    _runtime = runtime;
    _mounted = true;

    runtime.backgroundJobs.registerHandler(
      kBackgroundJobType,
      _handleBackgroundVerificationJob,
    );
    _kanbanTransitionSub = core.eventBus.subscribe(
      kKanbanCardTransitionedTopic,
      _onKanbanCardTransitioned,
    );

    final activeCwd = core.activeWorkspaceCwd?.trim() ?? '';
    if (activeCwd.isNotEmpty) {
      final mainRepoRoot = HostPathUtils.inferMainRepositoryRoot(activeCwd);
      runtime.backgroundJobs.trackTask(
        _sandboxRunner
            .cleanupOrphanWorkspaces(
              mainRepoRoot: mainRepoRoot,
              lockRegistry: workspace.repoLockRegistry,
              jjExecutable: workspace.jjExecutable,
            )
            .then((_) {}),
      );
    }
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(
        core: host,
        workspace: host,
        runtime: host,
      );

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(
      AcpMethods.verificationStatus,
      _handleVerificationStatusRpc,
    );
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
  ) {
    if (_disposed) {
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
      extraTxHooks: ctx.isOfflineInspection
          ? const <TxHook>[]
          : <TxHook>[
              VerificationPreSquashTxHook(service: this),
            ],
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    final cwd = session?.bootstrap.executionRoots.targetWorkspaceDir ??
        _core?.activeWorkspaceCwd ??
        '';
    final loaded = VerificationSuitesConfigLoader.loadForWorkspace(cwd);
    final latest = _reportStore.latest();
    final inFlightCount = _effectiveInFlightCount;

    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        kServiceId: <String, dynamic>{
          'configured': loaded.configured,
          'availableSuites': loaded.ok
              ? loaded.config!.availableSuites
              : const <String>[],
          'inFlightCount': inFlightCount,
          'latestStatus': latest?.status.wireValue,
          'latestRunId': latest?.runId,
        },
      },
    };
  }

  @override
  bool hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      _effectiveInFlightCount > 0;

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
    _kanbanTransitionSub?.cancel();
    _kanbanTransitionSub = null;

    for (final source in List<CancellationTokenSource>.of(_activeCancelSources)) {
      source.cancel('VerificationSystemService disposed');
    }
    _activeCancelSources.clear();

    await _runtime?.backgroundJobs.dispose();

    final activeCwd = _core?.activeWorkspaceCwd?.trim() ?? '';
    if (activeCwd.isNotEmpty) {
      final mainRepoRoot = HostPathUtils.inferMainRepositoryRoot(activeCwd);
      try {
        await _sandboxRunner.cleanupOrphanWorkspaces(
          mainRepoRoot: mainRepoRoot,
          lockRegistry: _workspace?.repoLockRegistry,
          jjExecutable: _workspace?.jjExecutable ?? 'jj',
        );
      } on Object {
        // Best-effort cleanup on dispose.
      }
    }
  }

  int get _effectiveInFlightCount {
    final bg = _runtime?.backgroundJobs.inFlightJobCount ?? 0;
    final direct = _sandboxRunner.activeRunCount;
    return bg > direct ? bg : direct;
  }

  // ---------------------------------------------------------------------------
  // Mode A: TxHook.onTxSquash synchronous Pre-Squash gate ([D-4303])
  // ---------------------------------------------------------------------------

  Future<HookBeforeResult> evaluatePreSquashGate(
    SyscallHookContext context,
  ) async {
    if (_disposed) {
      return const HookAllow();
    }

    final sessionWorkspaceRoot =
        context.namespace?.workspaceHostRoot?.trim().isNotEmpty == true
            ? context.namespace!.workspaceHostRoot!.trim()
            : (_core?.activeWorkspaceCwd?.trim() ?? '');

    final loadRes = VerificationSuitesConfigLoader.loadForWorkspace(
      sessionWorkspaceRoot,
    );
    if (!loadRes.configured) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'SUITES_NOT_CONFIGURED',
        'mode': 'pre_squash',
        'suite': kPreSquashSuiteName,
      });
      return const HookAllow();
    }
    if (!loadRes.ok) {
      return HookBlock(
        reason: 'VERIFICATION_FAST_FAILED',
        message:
            'Pre-squash verification suite "$kPreSquashSuiteName" blocked due to invalid suites.json: ${loadRes.error!.message}',
        hint:
            'Fix .agent_os/services/verification/suites.json and retry sys_tx_squash.',
      );
    }

    final config = loadRes.config!;
    final fastSuite = config.suiteByName(kPreSquashSuiteName);
    if (fastSuite == null) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'SUITE_NOT_DEFINED',
        'mode': 'pre_squash',
        'suite': kPreSquashSuiteName,
      });
      return const HookAllow();
    }

    final revRes = await _sandboxRunner.resolveTargetRevision(
      mainRepoRoot: config.mainRepoRoot,
      sourceWorkspaceRoot: sessionWorkspaceRoot,
      lockRegistry: _workspace?.repoLockRegistry,
      jjExecutable: _workspace?.jjExecutable ?? 'jj',
    );
    final targetRev = revRes.ok
        ? revRes.value!
        : (context.jjContext.workingChangeId?.trim() ?? '');
    if (targetRev.isEmpty) {
      return HookBlock(
        reason: 'VERIFICATION_FAST_FAILED',
        message:
            'Pre-squash verification suite "$kPreSquashSuiteName" could not resolve target revision.',
        hint:
            '${revRes.error?.message ?? 'Target revision unavailable.'}\nFix the repository state and retry sys_tx_squash.',
      );
    }

    final runId = _sandboxRunner.nextRunId();
    final cancelSource = CancellationTokenSource();
    _activeCancelSources.add(cancelSource);
    _publishEvent('verification.started', <String, dynamic>{
      'runId': runId,
      'mode': 'pre_squash',
      'suite': kPreSquashSuiteName,
      'targetRev': targetRev,
    });

    final VerificationRunReport report;
    try {
      report = await _sandboxRunner.runSuite(
        mainRepoRoot: config.mainRepoRoot,
        suite: fastSuite,
        targetRev: targetRev,
        mode: 'pre_squash',
        runId: runId,
        lockRegistry: _workspace?.repoLockRegistry,
        jjExecutable: _workspace?.jjExecutable ?? 'jj',
        cancelToken: cancelSource.token,
      );
    } finally {
      _activeCancelSources.remove(cancelSource);
    }

    await _reportStore.save(
      report,
      agentHomeDir: _core?.activeAgentHomeDir,
      mainRepoRoot: config.mainRepoRoot,
    );
    _publishEvent('verification.completed', <String, dynamic>{
      'runId': report.runId,
      'mode': report.mode,
      'suite': report.suite,
      'status': report.status.wireValue,
      'targetRev': report.targetRev,
      'durationMs': report.durationMs,
    });

    if (report.status == VerificationRunStatus.passed) {
      return const HookAllow();
    }

    final failedStep = report.firstFailedStep;
    final stepName = failedStep?.name ?? 'sandbox';
    final exitCode = failedStep?.exitCode ?? -1;
    final summary = report.summary ?? 'Verification suite "$kPreSquashSuiteName" failed.';
    return HookBlock(
      reason: 'VERIFICATION_FAST_FAILED',
      message:
          'Pre-squash verification suite "$kPreSquashSuiteName" failed at step "$stepName" (exitCode=$exitCode).',
      hint: '$summary\nFix the errors and retry sys_tx_squash.',
    );
  }

  // ---------------------------------------------------------------------------
  // Mode B: kanban.card_transitioned -> BackgroundJobPort async review ([D-4304])
  // ---------------------------------------------------------------------------

  void _onKanbanCardTransitioned(SystemEvent event) {
    if (_disposed) {
      return;
    }
    final payload = event.payload;
    final rawState = (payload['state'] ?? payload['toState'])?.toString().trim().toLowerCase();
    if (rawState != 'review') {
      return;
    }

    final cardId = (payload['cardId'] ?? payload['id'] ?? 'unknown').toString().trim();
    final cwd = (payload['workspaceRoot'] ??
            payload['cwd'] ??
            _core?.activeWorkspaceCwd ??
            '')
        .toString()
        .trim();
    final agentHomeDir =
        (payload['agentHomeDir'] ?? _core?.activeAgentHomeDir)?.toString().trim();
    final rev =
        (payload['changeId'] ?? payload['workingChangeId'] ?? payload['rev'])
            ?.toString()
            .trim();
    final workspaceName = payload['workspaceName']?.toString().trim();

    final loadRes = VerificationSuitesConfigLoader.loadForWorkspace(cwd);
    if (!loadRes.configured) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'SUITES_NOT_CONFIGURED',
        'mode': 'review',
        'suite': kReviewSuiteName,
        'cardId': cardId,
      });
      return;
    }
    if (!loadRes.ok) {
      _publishEvent('verification.completed', <String, dynamic>{
        'mode': 'review',
        'suite': kReviewSuiteName,
        'cardId': cardId,
        'status': VerificationRunStatus.failed.wireValue,
        'reason': loadRes.error!.reason,
      });
      return;
    }

    final config = loadRes.config!;
    if (config.suiteByName(kReviewSuiteName) == null) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'SUITE_NOT_DEFINED',
        'mode': 'review',
        'suite': kReviewSuiteName,
        'cardId': cardId,
      });
      return;
    }

    final runtime = _runtime;
    if (runtime == null) {
      return;
    }

    final jobPayload = <String, dynamic>{
      'suite': kReviewSuiteName,
      'cardId': cardId,
      'cwd': cwd,
      'mainRepoRoot': config.mainRepoRoot,
      if (rev != null && rev.isNotEmpty) 'rev': rev,
      if (workspaceName != null && workspaceName.isNotEmpty)
        'workspaceName': workspaceName,
    };

    if (agentHomeDir != null && agentHomeDir.isNotEmpty) {
      runtime.backgroundJobs.trackTask(
        runtime.backgroundJobs
            .enqueue(
              agentHomeDir: agentHomeDir,
              jobType: kBackgroundJobType,
              scopeKey: 'card:$cardId',
              payload: jobPayload,
            )
            .then((_) {}),
      );
    } else {
      final directCancelSource = CancellationTokenSource();
      _activeCancelSources.add(directCancelSource);
      runtime.backgroundJobs.trackTask(
        _executeReviewVerification(
          suiteName: kReviewSuiteName,
          cardId: cardId,
          cwd: cwd,
          mainRepoRoot: config.mainRepoRoot,
          agentHomeDir: null,
          explicitRev: rev,
          workspaceName: workspaceName,
          cancelToken: directCancelSource.token,
        ).whenComplete(() => _activeCancelSources.remove(directCancelSource)),
      );
    }
  }

  Future<BackgroundJobExecutionResult> _handleBackgroundVerificationJob(
    BackgroundJobRecord runningRecord, {
    required CancellationToken cancelToken,
  }) async {
    final payload = runningRecord.payload;
    final suiteName =
        (payload['suite'] as String?)?.trim().isNotEmpty == true
            ? (payload['suite'] as String).trim()
            : kReviewSuiteName;
    final cardId = (payload['cardId'] as String?)?.trim() ?? 'unknown';
    final cwd = (payload['cwd'] as String?)?.trim() ??
        _core?.activeWorkspaceCwd ??
        '';
    final mainRepoRoot = (payload['mainRepoRoot'] as String?)?.trim().isNotEmpty == true
        ? (payload['mainRepoRoot'] as String).trim()
        : HostPathUtils.inferMainRepositoryRoot(cwd);
    final explicitRev = (payload['rev'] as String?)?.trim();
    final workspaceName = (payload['workspaceName'] as String?)?.trim();

    final report = await _executeReviewVerification(
      suiteName: suiteName,
      cardId: cardId,
      cwd: cwd,
      mainRepoRoot: mainRepoRoot,
      agentHomeDir: runningRecord.agentHomeDir,
      explicitRev: explicitRev,
      workspaceName: workspaceName,
      cancelToken: cancelToken,
    );

    if (report == null) {
      return BackgroundJobExecutionResult(
        status: BackgroundJobStatus.noop,
        result: <String, dynamic>{
          'status': 'skipped',
          'suite': suiteName,
          'cardId': cardId,
        },
      );
    }

    final jobStatus = cancelToken.isCancelled
        ? BackgroundJobStatus.cancelled
        : BackgroundJobStatus.completed;
    return BackgroundJobExecutionResult(
      status: jobStatus,
      result: report.toJson(),
    );
  }

  Future<VerificationRunReport?> _executeReviewVerification({
    required String suiteName,
    required String cardId,
    required String cwd,
    required String mainRepoRoot,
    required String? agentHomeDir,
    required String? explicitRev,
    required String? workspaceName,
    required CancellationToken cancelToken,
  }) async {
    final loadRes = VerificationSuitesConfigLoader.loadForWorkspace(cwd);
    if (!loadRes.configured || !loadRes.ok) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': !loadRes.configured
            ? 'SUITES_NOT_CONFIGURED'
            : loadRes.error!.reason,
        'mode': 'review',
        'suite': suiteName,
        'cardId': cardId,
      });
      return null;
    }

    final suite = loadRes.config!.suiteByName(suiteName);
    if (suite == null) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'SUITE_NOT_DEFINED',
        'mode': 'review',
        'suite': suiteName,
        'cardId': cardId,
      });
      return null;
    }

    final revRes = await _sandboxRunner.resolveTargetRevision(
      mainRepoRoot: mainRepoRoot,
      sourceWorkspaceRoot: cwd,
      explicitRev: explicitRev,
      workspaceName: workspaceName,
      lockRegistry: _workspace?.repoLockRegistry,
      jjExecutable: _workspace?.jjExecutable ?? 'jj',
    );
    if (!revRes.ok || revRes.value == null) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'TARGET_REV_UNRESOLVED',
        'mode': 'review',
        'suite': suiteName,
        'cardId': cardId,
      });
      return null;
    }

    final runId = _sandboxRunner.nextRunId();
    _publishEvent('verification.started', <String, dynamic>{
      'runId': runId,
      'mode': 'review',
      'suite': suiteName,
      'cardId': cardId,
      'targetRev': revRes.value!,
    });

    final report = await _sandboxRunner.runSuite(
      mainRepoRoot: mainRepoRoot,
      suite: suite,
      targetRev: revRes.value!,
      mode: 'review',
      runId: runId,
      cardId: cardId,
      lockRegistry: _workspace?.repoLockRegistry,
      jjExecutable: _workspace?.jjExecutable ?? 'jj',
      cancelToken: cancelToken,
    );

    final savedPath = await _reportStore.save(
      report,
      agentHomeDir: agentHomeDir,
      mainRepoRoot: mainRepoRoot,
    );
    _publishEvent('verification.completed', <String, dynamic>{
      'runId': report.runId,
      'mode': report.mode,
      'suite': report.suite,
      'cardId': cardId,
      'status': report.status.wireValue,
      'targetRev': report.targetRev,
      'durationMs': report.durationMs,
      'reportPath': ?savedPath,
    });
    return report;
  }

  // ---------------------------------------------------------------------------
  // Mode C: Discoverable commands & Plane 2 RPC ([D-4305])
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> handleVerificationRun(
    ServiceCommandBindingContext sessionContext,
    SyscallExecutionContext execContext,
  ) async {
    final validationErr = validateVerificationRunArgs(execContext.args);
    if (validationErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(validationErr);
    }

    final suiteName = (execContext.args['suite'] as String).trim();
    final sessionWorkspaceRoot =
        execContext.pcb.namespace.workspaceHostRoot?.trim().isNotEmpty == true
            ? execContext.pcb.namespace.workspaceHostRoot!.trim()
            : sessionContext.bootstrap.executionRoots.targetWorkspaceDir;
    final agentHomeDir = sessionContext.bootstrap.executionRoots.agentHomeDir ??
        _core?.activeAgentHomeDir;

    final loadRes = VerificationSuitesConfigLoader.loadForWorkspace(
      sessionWorkspaceRoot,
    );
    if (!loadRes.configured) {
      _publishEvent('verification.skipped', <String, dynamic>{
        'reason': 'SUITES_NOT_CONFIGURED',
        'mode': 'on_demand',
        'suite': suiteName,
      });
      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'status': 'skipped',
        'reason': 'SUITES_NOT_CONFIGURED',
        'suite': suiteName,
      });
    }
    if (!loadRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(loadRes.error!);
    }

    final config = loadRes.config!;
    final suite = config.suiteByName(suiteName);
    if (suite == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNKNOWN_VERIFICATION_SUITE',
          message:
              'Suite "$suiteName" is not declared in suites.json. Available suites: ${config.availableSuites.join(', ')}.',
          recoverable: true,
          details: <String, dynamic>{
            'availableSuites': config.availableSuites,
          },
        ),
      );
    }

    final revRes = await _sandboxRunner.resolveTargetRevision(
      mainRepoRoot: config.mainRepoRoot,
      sourceWorkspaceRoot: sessionWorkspaceRoot,
      lockRegistry: _workspace?.repoLockRegistry,
      jjExecutable: _workspace?.jjExecutable ?? 'jj',
    );
    if (!revRes.ok || revRes.value == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        revRes.error ??
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'TARGET_REV_UNRESOLVED',
              message: 'Unable to resolve current workspace revision.',
              recoverable: true,
            ),
      );
    }

    final runId = _sandboxRunner.nextRunId();
    final cancelSource = CancellationTokenSource();
    _activeCancelSources.add(cancelSource);
    final callerToken = execContext.context.cancelToken;
    if (callerToken != null) {
      unawaited(
        callerToken.onCancel.then(
          (_) => cancelSource.cancel(callerToken.reason),
        ),
      );
      if (callerToken.isCancelled) {
        cancelSource.cancel(callerToken.reason);
      }
    }
    _publishEvent('verification.started', <String, dynamic>{
      'runId': runId,
      'mode': 'on_demand',
      'suite': suiteName,
      'targetRev': revRes.value!,
    });

    final VerificationRunReport report;
    try {
      report = await _sandboxRunner.runSuite(
        mainRepoRoot: config.mainRepoRoot,
        suite: suite,
        targetRev: revRes.value!,
        mode: 'on_demand',
        runId: runId,
        lockRegistry: _workspace?.repoLockRegistry,
        jjExecutable: _workspace?.jjExecutable ?? 'jj',
        cancelToken: cancelSource.token,
      );
    } finally {
      _activeCancelSources.remove(cancelSource);
    }

    await _reportStore.save(
      report,
      agentHomeDir: agentHomeDir,
      mainRepoRoot: config.mainRepoRoot,
    );
    _publishEvent('verification.completed', <String, dynamic>{
      'runId': report.runId,
      'mode': report.mode,
      'suite': report.suite,
      'status': report.status.wireValue,
      'targetRev': report.targetRev,
      'durationMs': report.durationMs,
    });

    return SyscallResult<Map<String, dynamic>>.success(report.toJson());
  }

  @override
  Future<SyscallResult<Map<String, dynamic>>> handleVerificationStatus(
    ServiceCommandBindingContext sessionContext,
    SyscallExecutionContext execContext,
  ) async {
    final validationErr = validateVerificationStatusArgs(execContext.args);
    if (validationErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(validationErr);
    }

    final cwd =
        execContext.pcb.namespace.workspaceHostRoot?.trim().isNotEmpty == true
            ? execContext.pcb.namespace.workspaceHostRoot!.trim()
            : sessionContext.bootstrap.executionRoots.targetWorkspaceDir;
    final agentHomeDir = sessionContext.bootstrap.executionRoots.agentHomeDir ??
        _core?.activeAgentHomeDir;

    final runId = (execContext.args['runId'] as String?)?.trim();
    final suite = (execContext.args['suite'] as String?)?.trim();
    final limit = (execContext.args['limit'] as int?) ?? 5;

    final loadRes = VerificationSuitesConfigLoader.loadForWorkspace(cwd);
    if (runId != null && runId.isNotEmpty) {
      final found = _reportStore.findByRunId(
        runId,
        agentHomeDir: agentHomeDir,
        mainRepoRoot: loadRes.mainRepoRoot,
      );
      if (found == null) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'VERIFICATION_RUN_NOT_FOUND',
            message: 'Verification run "$runId" was not found.',
            recoverable: true,
          ),
        );
      }
      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'configured': loadRes.configured,
        'availableSuites': loadRes.ok
            ? loadRes.config!.availableSuites
            : const <String>[],
        'inFlightCount': _effectiveInFlightCount,
        'run': found.toJson(),
      });
    }

    final recent = _reportStore.listRecent(suite: suite, limit: limit);
    final latest = recent.isNotEmpty ? recent.first : null;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'configured': loadRes.configured,
      'availableSuites': loadRes.ok
          ? loadRes.config!.availableSuites
          : const <String>[],
      'inFlightCount': _effectiveInFlightCount,
      'latestRun': latest?.toJson(),
      'recentRuns': recent.map((r) => r.toJson()).toList(growable: false),
    });
  }

  Future<Map<String, dynamic>> _handleVerificationStatusRpc(
    Map<String, dynamic> params,
  ) async {
    final cwd = _workspace?.resolveActiveWorkspaceCwd(params) ??
        (params['cwd'] as String?)?.trim() ??
        _core?.activeWorkspaceCwd ??
        '';
    final suite = (params['suite'] as String?)?.trim();
    final rawLimit = params['limit'];
    final limit = rawLimit is int ? rawLimit.clamp(1, 20) : 10;

    final loadRes = VerificationSuitesConfigLoader.loadForWorkspace(cwd);
    final recent = _reportStore.listRecent(
      suite: suite?.isNotEmpty == true ? suite : null,
      limit: limit,
    );
    final latest = recent.isNotEmpty ? recent.first : null;

    return <String, dynamic>{
      'mounted': _mounted && !_disposed,
      'configured': loadRes.configured,
      'availableSuites': loadRes.ok
          ? loadRes.config!.availableSuites
          : const <String>[],
      'inFlightCount': _effectiveInFlightCount,
      'latestRun': latest?.toJson(),
      'recentRuns': recent.map((r) => r.toJson()).toList(growable: false),
      if (loadRes.configured && !loadRes.ok)
        'configError': loadRes.error!.message,
    };
  }

  void _publishEvent(String topic, Map<String, dynamic> payload) {
    final core = _core;
    if (core == null || core.eventBus.isDisposed) {
      return;
    }
    core.eventBus.publish(topic, payload);
  }
}

/// Mode A synchronous Pre-Squash [TxHook] contributed by [VerificationSystemService] ([D-4303]).
final class VerificationPreSquashTxHook implements TxHook {
  const VerificationPreSquashTxHook({required this.service});

  final VerificationSystemService service;

  @override
  String get name => 'verification_pre_squash_gate';

  @override
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context) =>
      service.evaluatePreSquashGate(context);
}
