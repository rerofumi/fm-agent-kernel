import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ManagedActorSession,
        RuntimeDecisionEvaluationPort,
        RuntimeDecisionPredicateOutcome,
        RuntimeDecisionPredicateQuery,
        ServiceCommandBindingContext,
        ServiceHostCore,
        ServiceHostRuntime,
        ServiceHostWorkspace,
        ServiceManifest,
        ServiceRpcRegistrar,
        ServiceSessionCompilationContext,
        ServiceSessionContribution,
        SessionLifecyclePolicy,
        SystemService,
        SystemServiceHost;
import 'package:agent_wire/agent_wire.dart';
import 'package:http/http.dart' as http;

import 'decision_availability_resolver.dart';
import 'rpc/decision_rpc_handlers.dart';
import 'syscalls/decision_command_specs.dart';

/// Ring 1 [SystemService] providing context-free multi-question rubric scoring
/// (`evaluate`) and bulk candidate ranking (`rank`) via calibrated Decisions /
/// System One models (`serviceId: 'decision'`) ([D-3006]..[D-3009], [D-3012], [D-3015]).
///
/// Least-privilege boundary: mounts with [ServiceHostCore], [ServiceHostWorkspace],
/// and [ServiceHostRuntime] only (no extension-host surface and zero Ring 1 peers).
final class DecisionSystemService
    implements SystemService, DecisionCommandRuntimeBridge {
  DecisionSystemService({
    DateTime Function()? clock,
    http.Client? httpClient,
    DnsLookupCallback? dnsLookup,
    Map<String, String>? processEnvironment,
    Map<String, String> providerBaseUrls = const <String, String>{},
    OllamaMetadataClient? ollamaMetadataClient,
  })  : _clock = clock,
        _injectedHttpClient = httpClient,
        _dnsLookup = dnsLookup,
        _processEnvironment = processEnvironment == null
            ? null
            : Map<String, String>.unmodifiable(processEnvironment),
        _providerBaseUrls = Map<String, String>.unmodifiable(<String, String>{
          for (final entry in providerBaseUrls.entries)
            if (entry.key.trim().isNotEmpty && entry.value.trim().isNotEmpty)
              entry.key.trim(): entry.value.trim(),
        }),
        _ollamaMetadataClient = ollamaMetadataClient;

  static const String kServiceId = 'decision';
  static const String kVersion = '1.0.0';
  static const String kDisplayName = 'Decision Evaluator';
  static const String kDescription =
      'Context-free multi-question rubric scoring and bulk candidate ranking over VFS files/globs, own-session io_spill logs, jj diff, and PNG/JPEG/WebP images via calibrated Decisions / System One models.';
  static const String kWhenToUse =
      'Filtering many candidate files/logs/diffs or scoring structured rubrics and screenshots without loading raw contents into your context window (evaluate, rank).';
  static const String kCapabilityScope = 'svc:decision';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_decision');

  static const Set<String> kRpcMethods = <String>{
    AcpMethods.decisionStatus,
  };

  final DateTime Function()? _clock;
  final http.Client? _injectedHttpClient;
  final DnsLookupCallback? _dnsLookup;
  final Map<String, String>? _processEnvironment;
  final Map<String, String> _providerBaseUrls;
  final OllamaMetadataClient? _ollamaMetadataClient;

  final DecisionServiceStats stats = DecisionServiceStats();

  http.Client? _ownedHttpClient;
  ServiceHostCore? _core;
  ServiceHostWorkspace? _workspace;
  ServiceHostRuntime? _runtime;
  _InternalDecisionEvaluationPort? _internalPort;
  bool _mounted = false;
  bool _disposed = false;

  late final ServiceManifest _manifest = ServiceManifest(
    serviceId: kServiceId,
    version: kVersion,
    displayName: kDisplayName,
    description: kDescription,
    whenToUse: kWhenToUse,
    commands: buildDecisionCommandSpecs(bridge: this),
    rpcMethods: kRpcMethods,
    rpcNotifications: const <String>{},
    ownedSessionKeyPrefixes: const <String>{},
    ownedWorkspacePrefixes: const <String>{},
    botHomeReadOnlySubpaths: const <String>[],
    botHomeWritableExceptions: const <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
  );

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  /// Whether this service has been disposed.
  bool get isDisposed => _disposed;

  @override
  DateTime Function() get clock => _clock ?? _core?.clock ?? DateTime.now;

  @override
  Map<String, String>? get processEnvironment => _processEnvironment;

  Map<String, String> get providerBaseUrls => _providerBaseUrls;

  http.Client get _sharedHttpClient =>
      _injectedHttpClient ?? (_ownedHttpClient ??= http.Client());

  /// Least-privilege mount accepting only [ServiceHostCore], [ServiceHostWorkspace],
  /// and [ServiceHostRuntime] ([D-3006] §1.1, [D-3012] §1.2).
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
    final port = _InternalDecisionEvaluationPort(this);
    _internalPort = port;
    runtime.setDecisionEvaluationPort(port);
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(
        core: host,
        workspace: host,
        runtime: host,
      );

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    final workspace = _workspace;
    if (workspace == null) {
      throw StateError(
        'DecisionSystemService must be mounted before registering RPC routes.',
      );
    }
    DecisionRpcHandlers(
      workspace: workspace,
      inspectScope: ({required String cwd, String? agentHomeDir}) =>
          DecisionAvailabilityResolver.inspectOffline(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        processEnvironment: _processEnvironment,
        providerBaseUrls: _providerBaseUrls,
      ),
      stats: stats,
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
  ) {
    if (_disposed) {
      return ServiceSessionContribution.empty;
    }
    final snapshot = DecisionAvailabilityResolver.inspectOffline(
      cwd: ctx.roots.targetWorkspaceDir,
      agentHomeDir: ctx.roots.agentHomeDir,
      preloadedConfig: ctx.modelsConfig,
      preloadedEnvLoader: ctx.envLoader,
      processEnvironment: ctx.environment ?? _processEnvironment,
      providerBaseUrls: _providerBaseUrls,
      runPhase: ctx.runPhaseOverride,
    );
    if (!snapshot.available) {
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
    final cwd = session?.bootstrap.executionRoots.targetWorkspaceDir ??
        _core?.activeWorkspaceCwd ??
        '';
    final homeDir = session?.bootstrap.executionRoots.agentHomeDir ??
        _core?.activeAgentHomeDir;
    final snapshot = DecisionAvailabilityResolver.inspectOffline(
      cwd: cwd,
      agentHomeDir: homeDir,
      preloadedConfig: session?.bootstrap.modelPolicy.config,
      preloadedSourcePath: session?.bootstrap.modelPolicySourcePath,
      preloadedEnvLoader: session?.bootstrap.envLoader,
      processEnvironment: _processEnvironment,
      providerBaseUrls: _providerBaseUrls,
    );

    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        kServiceId: <String, dynamic>{
          'configured': snapshot.configured,
          'available': snapshot.available,
          'model': snapshot.model?.canonicalId,
          'effectiveWireFormat': snapshot.effectiveWireFormat,
          'evaluateCalls': stats.evaluateCalls,
          'rankCalls': stats.rankCalls,
          'internalGateCalls': stats.internalGateCalls,
          'totalHttpRequests': stats.totalHttpRequests,
          'totalQuestionsEvaluated': stats.totalQuestionsEvaluated,
          'errorCount': stats.errorCount,
        },
      },
    };
  }

  @override
  bool hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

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
    _mounted = false;

    final runtime = _runtime;
    if (runtime != null &&
        identical(runtime.decisionEvaluationPort, _internalPort)) {
      runtime.setDecisionEvaluationPort(null);
    }
    _internalPort = null;
    _runtime = null;
    _workspace = null;
    _core = null;

    final ownedClient = _ownedHttpClient;
    _ownedHttpClient = null;
    ownedClient?.close();
  }

  @override
  DecisionAvailabilitySnapshot inspectForSession(
    ServiceCommandBindingContext sessionContext,
  ) {
    final bootstrap = sessionContext.bootstrap;
    return DecisionAvailabilityResolver.inspectOffline(
      cwd: bootstrap.executionRoots.targetWorkspaceDir,
      agentHomeDir: bootstrap.executionRoots.agentHomeDir,
      preloadedConfig: bootstrap.modelPolicy.config,
      preloadedSourcePath: bootstrap.modelPolicySourcePath,
      preloadedEnvLoader: bootstrap.envLoader,
      processEnvironment: _processEnvironment,
      providerBaseUrls: _providerBaseUrls,
      runPhase: bootstrap.runPhase,
    );
  }

  @override
  DecisionDriver createDriverForSnapshot(
    DecisionAvailabilitySnapshot snapshot, {
    required ServiceCommandBindingContext sessionContext,
  }) {
    return DecisionRouter(
      modelsConfig: snapshot.modelsConfig,
      envLoader: snapshot.envLoader,
      processEnvironment: _processEnvironment,
      providerBaseUrls: _providerBaseUrls,
      httpClient: _sharedHttpClient,
      redactor: sessionContext.bootstrap.redactor,
      executionQueue: _runtime?.providerQueue,
      ollamaMetadataClient:
          _ollamaMetadataClient ?? sessionContext.bootstrap.ollamaMetadataClient,
      dnsLookup: _dnsLookup,
    );
  }

  @override
  void recordCommandSuccess({
    required String source,
    required ModelIdentifier model,
    required int questionCount,
    int? candidateCount,
    required int httpRequests,
    required DecisionUsage usage,
    required int durationMs,
    String? callerTag,
  }) {
    switch (source) {
      case 'evaluate':
        stats.evaluateCalls += 1;
      case 'rank':
        stats.rankCalls += 1;
      case 'internal_gate':
        stats.internalGateCalls += 1;
    }
    stats.totalHttpRequests += httpRequests;
    stats.totalQuestionsEvaluated += questionCount;
    stats.totalPromptTokens += usage.promptTokens;
    stats.totalCostMicroUsd += usage.costMicroUsd;

    _emitEvent('decision.evaluated', <String, dynamic>{
      'source': source,
      'callerTag': ?callerTag,
      'model': model.canonicalId,
      'provider': model.provider.id,
      'questionCount': questionCount,
      'candidateCount': ?candidateCount,
      'httpRequests': httpRequests,
      'promptTokens': usage.promptTokens,
      'costMicroUsd': usage.costMicroUsd,
      'durationMs': durationMs,
    });
  }

  @override
  void recordCommandError({
    required String source,
    ModelIdentifier? model,
    required SyscallError error,
    String? callerTag,
    SecretRedactor? redactor,
  }) {
    stats.errorCount += 1;
    final safeMessage =
        redactor != null ? redactor.redactString(error.message) : error.message;
    _emitEvent('decision.error', <String, dynamic>{
      'source': source,
      'callerTag': ?callerTag,
      if (model != null) 'model': model.canonicalId,
      'reason': error.reason,
      'recoverable': error.recoverable,
      'message': safeMessage,
    });
  }

  void _emitEvent(String topic, Map<String, dynamic> payload) {
    final core = _core;
    if (_disposed || !_mounted || core == null || core.isDisposed) {
      return;
    }
    core.eventBus.publish(topic, payload);
  }

  Future<RuntimeDecisionPredicateOutcome?> _evaluateInternalPredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) async {
    if (_disposed || !_mounted) {
      return null;
    }
    if (query.cancelToken?.isCancelled ?? false) {
      return null;
    }

    final snapshot = DecisionAvailabilityResolver.inspectOffline(
      cwd: query.cwd,
      agentHomeDir: query.agentHomeDir,
      processEnvironment: _processEnvironment,
      providerBaseUrls: _providerBaseUrls,
    );
    if (!snapshot.available ||
        snapshot.decisionConfig == null ||
        snapshot.model == null) {
      return null;
    }

    final startedAt = clock();
    final redactor = snapshot.envLoader.redactor;
    final driver = DecisionRouter(
      modelsConfig: snapshot.modelsConfig,
      envLoader: snapshot.envLoader,
      processEnvironment: _processEnvironment,
      providerBaseUrls: _providerBaseUrls,
      httpClient: _sharedHttpClient,
      redactor: redactor,
      executionQueue: _runtime?.providerQueue,
      ollamaMetadataClient: _ollamaMetadataClient,
      dnsLookup: _dnsLookup,
      requestTimeout: query.timeout,
    );

    try {
      final execRes = await driver.evaluate(
        DecisionRequest(
          model: snapshot.model!,
          stateText: query.stateText,
          questions: <DecisionQuestion>[
            DecisionPredicateQuestion(
              id: query.questionId,
              instructions: query.instructions,
              trueDescription: query.trueDescription,
              falseDescription: query.falseDescription,
            ),
          ],
          decisionConfig: snapshot.decisionConfig,
          priority: query.priority,
          cancelToken: query.cancelToken,
          timeout: query.timeout,
        ),
      );

      if (!execRes.ok || execRes.response == null) {
        if (execRes.error != null) {
          recordCommandError(
            source: 'internal_gate',
            model: snapshot.model,
            error: execRes.error!,
            callerTag: query.callerTag,
            redactor: redactor,
          );
        }
        return null;
      }

      final answer = execRes.response!.answers[query.questionId];
      if (answer is! DecisionPredicateAnswer) {
        return null;
      }

      final durationMs =
          clock().difference(startedAt).inMilliseconds.clamp(0, 1 << 30);
      recordCommandSuccess(
        source: 'internal_gate',
        model: execRes.response!.model,
        questionCount: 1,
        httpRequests: execRes.response!.httpRequests,
        usage: execRes.response!.usage,
        durationMs: durationMs,
        callerTag: query.callerTag,
      );

      return RuntimeDecisionPredicateOutcome(
        probability: answer.probability,
        confidence: answer.confidence,
        resolvedModel: execRes.response!.model.canonicalId,
        promptTokens: execRes.response!.usage.promptTokens,
      );
    } catch (_) {
      // Fail-Open contract ([D-3012]): internal port MUST NEVER throw.
      return null;
    } finally {
      driver.close();
    }
  }
}

final class _InternalDecisionEvaluationPort
    implements RuntimeDecisionEvaluationPort {
  _InternalDecisionEvaluationPort(this._service);

  final DecisionSystemService _service;

  @override
  bool isAvailableForScope({
    required String cwd,
    String? agentHomeDir,
  }) {
    if (_service.isDisposed) {
      return false;
    }
    return DecisionAvailabilityResolver.inspectOffline(
      cwd: cwd,
      agentHomeDir: agentHomeDir,
      processEnvironment: _service.processEnvironment,
      providerBaseUrls: _service.providerBaseUrls,
    ).available;
  }

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) =>
      _service._evaluateInternalPredicateOrNull(query);
}
