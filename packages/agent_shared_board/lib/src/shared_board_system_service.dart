import 'dart:async';

import 'package:agent_domain/agent_domain.dart' show ExecutionRoots, SessionKey;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ManagedActorSession,
        ServiceHostCore,
        ServiceHostWorkspace,
        ServiceManifest,
        ServiceRpcRegistrar,
        ServiceSessionCompilationContext,
        ServiceSessionContribution,
        SessionLifecyclePolicy,
        SystemService,
        SystemServiceHost;
import 'package:agent_wire/agent_wire.dart';

import 'coordinator/shared_board_coordinator.dart';
import 'rpc/shared_board_rpc_handlers.dart';
import 'syscalls/shared_board_command_specs.dart';

/// Lightweight Ring 1 [SystemService] providing collaborative Bot-home Markdown
/// shared boards ([D-2301], [D-2303]〜[D-2307]).
///
/// Least-privilege design: holds ONLY [ServiceHostCore] and [ServiceHostWorkspace]
/// (never references `ServiceHostRuntime` or `ServiceHostExtensions`).
class SharedBoardSystemService implements SystemService {
  SharedBoardSystemService({
    SharedBoardCoordinatorRegistry? coordinatorRegistry,
    DateTime Function()? clock,
  })  : _injectedRegistry = coordinatorRegistry,
        _clock = clock;

  static const String kServiceId = 'shared_board';
  static const String kVersion = '1.0.0';
  static const String kDisplayName = 'Shared Markdown Boards';
  static const String kDescription =
      'Collaborative Bot-home Markdown shared boards with serialized atomic persistence.';
  static const String kWhenToUse =
      'Listing, reading, creating, appending, replacing text in, or clearing shared Markdown notes under Bot Home.';
  static const String kCapabilityScope = 'svc:shared_board';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_shared_board');

  /// Group-chat action hint contributed in Bot Mode `chat:group` ([D-2305]).
  static const String kGroupChatHint =
      'You may update shared notes via `shared_board_list`, `shared_board_read`, or `shared_board_write`.';

  static const Set<String> kRpcMethods = <String>{
    AcpMethods.sharedBoardList,
    AcpMethods.sharedBoardGet,
    AcpMethods.sharedBoardSave,
    AcpMethods.sharedBoardSetActive,
    AcpMethods.sharedBoardDelete,
  };

  static const Set<String> kRpcNotifications = <String>{
    AcpNotifications.sharedBoardEvent,
  };

  final SharedBoardCoordinatorRegistry? _injectedRegistry;
  final DateTime Function()? _clock;

  late ServiceHostCore _core;
  late ServiceHostWorkspace _workspace;
  late SharedBoardCoordinatorRegistry _coordinatorRegistry;
  bool _mounted = false;
  bool _disposed = false;

  late final ServiceManifest _manifest = ServiceManifest(
    serviceId: kServiceId,
    version: kVersion,
    displayName: kDisplayName,
    description: kDescription,
    whenToUse: kWhenToUse,
    ownedSessionKeyPrefixes: const <String>{},
    ownedWorkspacePrefixes: const <String>{},
    botHomeReadOnlySubpaths: const <String>['shared_boards'],
    botHomeWritableExceptions: const <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
    rpcMethods: kRpcMethods,
    rpcNotifications: kRpcNotifications,
    commands: buildSharedBoardCommandSpecs(
      coordinatorForHome: getOrCreateCoordinator,
    ),
  );

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  /// The coordinator registry (injected at construction or created on mount).
  SharedBoardCoordinatorRegistry get coordinatorRegistry =>
      _mounted ? _coordinatorRegistry : _injectedRegistry!;

  /// Mounts this service with the least-privilege host facades it requires ([D-2307]).
  void mountWith({
    required ServiceHostCore core,
    required ServiceHostWorkspace workspace,
  }) {
    _core = core;
    _workspace = workspace;
    _coordinatorRegistry = _injectedRegistry ??
        SharedBoardCoordinatorRegistry(
          clock: _clock ?? core.clock,
        );
    _mounted = true;
    _disposed = false;
  }

  @override
  void onMount(SystemServiceHost host) =>
      mountWith(core: host, workspace: host);

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    SharedBoardRpcHandlers(
      workspace: _workspace,
      resolveCoordinator: getOrCreateCoordinator,
    ).registerRoutes(registrar);
  }

  /// Dynamically resolves or creates the [SharedBoardCoordinator] for [agentHomeDir],
  /// binding `onEvent` to forward notifications through [_core].
  SharedBoardCoordinator getOrCreateCoordinator(String agentHomeDir) {
    final registry = _mounted
        ? _coordinatorRegistry
        : (_injectedRegistry ??
            (throw StateError(
              'SharedBoardSystemService is not mounted.',
            )));
    return registry.getOrCreate(
      agentHomeDir: agentHomeDir,
      onEvent: _emitEvent,
    );
  }

  void _emitEvent(SharedBoardEvent event) {
    if (_disposed || !_mounted || _core.isDisposed) {
      return;
    }
    _core.sendNotification(AcpNotifications.sharedBoardEvent, event.toJson());
    _core.eventBus.publish(
      'shared_board.${event.kind.wireValue}',
      event.toJson(),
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
    if (!ctx.roots.isBotMode) {
      return ServiceSessionContribution.empty;
    }
    final capabilities = !ctx.isConsultSession
        ? <CapabilityEntry>[
            CapabilityEntry(
              handle: kCapabilityHandle,
              resourceScope: kCapabilityScope,
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
          ]
        : const <CapabilityEntry>[];
    final hints = ctx.isGroupChatSession
        ? const <String>[kGroupChatHint]
        : const <String>[];
    if (capabilities.isEmpty && hints.isEmpty) {
      return ServiceSessionContribution.empty;
    }
    return ServiceSessionContribution(
      extraServiceCapabilities: capabilities,
      extraGroupChatActionHints: hints,
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async {
    if (!detachBotHome &&
        newAgentHomeDir != null &&
        newAgentHomeDir.trim().isNotEmpty) {
      getOrCreateCoordinator(newAgentHomeDir);
    }
    return null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    if (_mounted) {
      await _coordinatorRegistry.disposeAll();
    } else if (_injectedRegistry != null) {
      await _injectedRegistry.disposeAll();
    }
  }
}
