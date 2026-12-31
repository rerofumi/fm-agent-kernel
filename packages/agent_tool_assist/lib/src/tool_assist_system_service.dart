import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'doom_loop_breaker.dart';
import 'edit_block_anchor_suggester.dart';
import 'einval_hint_suggester.dart';
import 'tool_assist_session_state.dart';

/// Ring 1 `SyscallHook` combining Pillar 1 (fuzzy anchor), Pillar 2 (`EINVAL` hints),
/// and Pillar 3 (Doom-Loop Breaker) ([D-4101]..[D-4104]).
///
/// Structurally never returns [HookAfterReplace], never intervenes on `EPERM` / `EACCES` /
/// `ECANCELLED`, and fails open on any unexpected internal exception.
final class ToolAssistSyscallHook extends BaseSyscallHook {
  ToolAssistSyscallHook({
    required this.state,
    required this.anchorSuggester,
    required this.einvalSuggester,
    required this.doomLoopBreaker,
    this.onEvent,
  });

  static const String hookName = 'tool_assist_syscall_hook';
  static const String hintEnrichedEventTopic = 'tool_assist.hint_enriched';

  final ToolAssistSessionState state;
  final EditBlockAnchorSuggester anchorSuggester;
  final EinvalHintSuggester einvalSuggester;
  final DoomLoopBreaker doomLoopBreaker;
  final ToolAssistEventEmitter? onEvent;

  @override
  String get name => hookName;

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    try {
      return doomLoopBreaker.evaluateBeforeSyscall(context);
    } catch (_) {
      return const HookAllow();
    }
  }

  @override
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    try {
      if (result.ok || result.error == null) {
        return const HookAfterKeep();
      }
      final code = result.error!.code;
      if (code == SyscallErrorCode.eperm ||
          code == SyscallErrorCode.eacces ||
          code == SyscallErrorCode.ecancelled) {
        return const HookAfterKeep();
      }

      // Pillar 1: sys_edit_block fuzzy nearby anchor suggestion.
      final anchor = await anchorSuggester.suggest(context, result);
      if (anchor != null) {
        onEvent?.call(hintEnrichedEventTopic, <String, dynamic>{
          'kind': 'edit_block_fuzzy_anchor',
          'sessionId': context.sessionId,
          'pid': context.pid,
          'syscallName': context.syscallName,
          'path': anchor.virtualPath,
          'startLine': anchor.startLine,
          'endLine': anchor.endLine,
          'score': anchor.score,
        });
        return HookAfterEnrichError(hint: anchor.hint, details: anchor.details);
      }

      // Pillar 2: Stage 1 EINVAL and unknown service/command correction hints.
      final einval = einvalSuggester.suggest(context, result);
      if (einval != null) {
        onEvent?.call(hintEnrichedEventTopic, <String, dynamic>{
          'kind': einval.kind,
          'sessionId': context.sessionId,
          'pid': context.pid,
          'syscallName': context.syscallName,
        });
        return HookAfterEnrichError(hint: einval.hint, details: einval.details);
      }

      return const HookAfterKeep();
    } catch (_) {
      return const HookAfterKeep();
    }
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    try {
      doomLoopBreaker.recordAfterSyscall(context, result);
    } catch (_) {
      // Fail-Open: never disrupt syscall return.
    }
  }
}

/// Ring 1 `LlmHook` injecting Segment 2 Doom-Loop soft warnings without mutating
/// Segment 0 or Segment 1 KV Prefix cache ([D-4101], [D-4104]).
final class ToolAssistLlmHook extends BaseLlmHook {
  ToolAssistLlmHook({required this.doomLoopBreaker});

  static const String hookName = 'tool_assist_llm_hook';

  final DoomLoopBreaker doomLoopBreaker;

  @override
  String get name => hookName;

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    try {
      return doomLoopBreaker.evaluateBeforeLlmRequest(context);
    } catch (_) {
      return const LlmHookAllow();
    }
  }
}

/// Hidden Ring 1 [SystemService] contributing self-healing syscall hints and
/// two-stage Doom-Loop protection via Kernel Hook V2 with `0 tok` Segment 0 cost ([D-4101]).
final class ToolAssistSystemService implements SystemService {
  ToolAssistSystemService({
    ServiceManifestSnapshotProvider? manifestSnapshotProvider,
    SecretRedactor? redactor,
    this.softWarnThreshold = DoomLoopBreaker.defaultSoftWarnThreshold,
    this.hardBlockThreshold = DoomLoopBreaker.defaultHardBlockThreshold,
    this.maxTrackedActors = ToolAssistSessionState.defaultMaxTrackedActors,
  }) : _manifestSnapshotProvider = manifestSnapshotProvider,
       _redactor = redactor ?? SecretRedactor() {
    if (softWarnThreshold < 1) {
      throw ArgumentError.value(
        softWarnThreshold,
        'softWarnThreshold',
        'Must be >= 1.',
      );
    }
    if (hardBlockThreshold < softWarnThreshold) {
      throw ArgumentError.value(
        hardBlockThreshold,
        'hardBlockThreshold',
        'Must be >= softWarnThreshold ($softWarnThreshold).',
      );
    }
    if (maxTrackedActors < 1) {
      throw ArgumentError.value(
        maxTrackedActors,
        'maxTrackedActors',
        'Must be >= 1.',
      );
    }
  }

  static const ServiceManifest kManifest = ServiceManifest(
    serviceId: 'tool_assist',
    version: '1.0.0',
    displayName: 'Tool Assist',
    description:
        'Execution self-healing and doom-loop protection hooks for tool calls.',
    whenToUse: 'Automatically active via kernel hooks; no direct commands.',
    commands: <ServiceCommandSpec>[],
    rpcMethods: <String>{},
    rpcNotifications: <String>{},
    ownedSessionKeyPrefixes: <String>{},
    ownedWorkspacePrefixes: <String>{},
    botHomeReadOnlySubpaths: <String>[],
    botHomeWritableExceptions: <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
  );

  final int softWarnThreshold;
  final int hardBlockThreshold;
  final int maxTrackedActors;
  final SecretRedactor _redactor;

  ServiceManifestSnapshotProvider? _manifestSnapshotProvider;
  ServiceHostCore? _core;
  bool _disposed = false;

  @override
  ServiceManifest get manifest => kManifest;

  @override
  String get serviceId => kManifest.serviceId;

  /// Whether this service has been disposed.
  bool get isDisposed => _disposed;

  /// Injects or replaces the read-only public service manifest snapshot provider ([D-4103]).
  void setManifestSnapshotProvider(ServiceManifestSnapshotProvider? provider) {
    _manifestSnapshotProvider = provider;
  }

  /// Minimum-privilege mount requiring only [ServiceHostCore].
  void mountWith({required ServiceHostCore core}) {
    if (_disposed) {
      return;
    }
    _core = core;
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(core: host);

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    // Hidden hook-only service: registers no RPC routes.
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) => null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    if (ctx.isOfflineInspection || _disposed) {
      return ServiceSessionContribution.empty;
    }

    final state = ToolAssistSessionState(maxTrackedActors: maxTrackedActors);
    final anchorSuggester = EditBlockAnchorSuggester(redactor: _redactor);
    final einvalSuggester = EinvalHintSuggester(
      manifestSnapshotProvider: () =>
          _manifestSnapshotProvider?.call() ??
          const <String, PublicServiceManifestSummary>{},
      redactor: _redactor,
    );
    final doomLoopBreaker = DoomLoopBreaker(
      state: state,
      softWarnThreshold: softWarnThreshold,
      hardBlockThreshold: hardBlockThreshold,
      onEvent: _publishEvent,
    );

    return ServiceSessionContribution(
      extraSyscallHooks: <SyscallHook>[
        ToolAssistSyscallHook(
          state: state,
          anchorSuggester: anchorSuggester,
          einvalSuggester: einvalSuggester,
          doomLoopBreaker: doomLoopBreaker,
          onEvent: _publishEvent,
        ),
      ],
      extraLlmHooks: <LlmHook>[
        ToolAssistLlmHook(doomLoopBreaker: doomLoopBreaker),
      ],
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        'tool_assist': <String, dynamic>{
          'enabled': !_disposed,
          'softWarnThreshold': softWarnThreshold,
          'hardBlockThreshold': hardBlockThreshold,
        },
      },
    };
  }

  @override
  bool hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) => false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async => null;

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _core = null;
  }

  void _publishEvent(String topic, Map<String, dynamic> payload) {
    final core = _core;
    if (_disposed || core == null || core.isDisposed) {
      return;
    }
    try {
      core.eventBus.publish(topic, payload);
    } catch (_) {
      // Plane 3 telemetry failures must never interfere with syscall execution.
    }
  }
}
