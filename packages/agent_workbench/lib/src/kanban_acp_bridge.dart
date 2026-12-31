import 'dart:async';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';

import 'bridge/bridge_actor_session_pool.dart';
import 'bridge/bridge_board_rpc_client.dart';
import 'bridge/bridge_chat_workspace_rpc_client.dart';
import 'bridge/bridge_notification_router.dart';
import 'bridge/bridge_permission_broker.dart';
import 'bridge/bridge_persona_growth_rpc_client.dart';
import 'bridge/bridge_run_queue.dart';
import 'bridge/bridge_snapshot_builder.dart';
import 'bridge/bridge_transport_state.dart';

export 'bridge/bridge_permission_broker.dart' show KanbanPendingPermission;
export 'bridge/bridge_run_queue.dart' show KanbanQueuedRun;

/// Pure-wire ACP v1 `stdio` bridge connecting `acp_kanban_app` to `agent_os_daemon`
/// without importing any engine packages ([D-320], [D-322], [D-323], [D-916], [D-1923]).
///
/// Composes [BridgeTransportState] with dedicated session pool, FIFO run queue,
/// permission broker, notification router, snapshot builder, and domain RPC sub-clients.
class KanbanAcpBridge {
  KanbanAcpBridge._({
    required Process? daemonProcess,
    required WireJsonRpcPeer peer,
    required String cwd,
    required WireSecretRedactor redactor,
    String? botHome,
    String? defaultModel,
    String permissionPolicy = 'interactive',
    List<WireMcpServerSpec> mcpServers = const <WireMcpServerSpec>[],
    int? maxContextTokens,
    int? initialDaemonPid,
    void Function(String line)? onDaemonStderr,
  }) {
    _state = BridgeTransportState(
      daemonProcess: daemonProcess,
      peer: peer,
      cwd: cwd,
      botHome: botHome,
      defaultModel: defaultModel,
      redactor: redactor,
      permissionPolicy: permissionPolicy,
      mcpServers: mcpServers,
      maxContextTokens: maxContextTokens,
      initialDaemonPid: initialDaemonPid,
      onDaemonStderr: onDaemonStderr,
      onUnexpectedExit: _handleUnexpectedDaemonExit,
    );
    _sessionPool = BridgeActorSessionPool(_state);
    _runQueue = BridgeRunQueue(
      state: _state,
      onRunFinishedCancelPermissions: (taskId) =>
          _permissionBroker.cancelPendingPermissionsForRun(taskId),
    );
    _permissionBroker = BridgePermissionBroker(
      state: _state,
      sessionPool: _sessionPool,
      activeTaskIdProvider: () => _runQueue.activeTaskId,
    );
    _notificationRouter = BridgeNotificationRouter(
      state: _state,
      sessionPool: _sessionPool,
      permissionBroker: _permissionBroker,
      activeTaskIdProvider: () => _runQueue.activeTaskId,
    );
    _boardRpc = BridgeBoardRpcClient(
      state: _state,
      runQueue: _runQueue,
    );
    _personaGrowthRpc = BridgePersonaGrowthRpcClient(
      state: _state,
      sessionPool: _sessionPool,
      runQueue: _runQueue,
    );
    _chatWorkspaceRpc = BridgeChatWorkspaceRpcClient(
      state: _state,
      sessionPool: _sessionPool,
      listPersonas: _personaGrowthRpc.listPersonas,
    );
    _snapshotBuilder = BridgeSnapshotBuilder(
      state: _state,
      runQueue: _runQueue,
      permissionBroker: _permissionBroker,
      listPersonas: _personaGrowthRpc.listPersonas,
      getGrowthTimeline: _personaGrowthRpc.getGrowthTimeline,
    );

    _state.peer.onRequest = _permissionBroker.handleIncomingRequest;
    _state.peer.onNotification = _notificationRouter.dispatch;
  }

  /// Spawns `agent_os_daemon` via `Process.start(..., runInShell: false)` and attaches [WireJsonRpcPeer].
  static Future<KanbanAcpBridge> spawn({
    required String executable,
    required List<String> arguments,
    required String cwd,
    String? botHome,
    String? defaultModel,
    Map<String, String>? environment,
    WireSecretRedactor? redactor,
    String permissionPolicy = 'interactive',
    List<WireMcpServerSpec> mcpServers = const <WireMcpServerSpec>[],
    int? maxContextTokens,
    void Function(String line)? onDaemonStderr,
  }) async {
    final effectiveRedactor = redactor ?? WireSecretRedactor()
      ..registerFromEnvironment(Platform.environment);
    if (environment != null) {
      effectiveRedactor.registerFromEnvironment(environment);
    }
    for (final mcp in mcpServers) {
      for (final envVar in mcp.env) {
        effectiveRedactor.registerSecret(envVar.value);
      }
    }

    final proc = await Process.start(
      executable,
      arguments,
      workingDirectory: cwd,
      runInShell: false,
      environment: environment,
    );

    final peer = WireJsonRpcPeer(
      input: proc.stdout,
      output: proc.stdin,
      redactor: effectiveRedactor,
    );

    return KanbanAcpBridge._(
      daemonProcess: proc,
      peer: peer,
      cwd: cwd,
      botHome: botHome,
      defaultModel: defaultModel,
      redactor: effectiveRedactor,
      permissionPolicy: permissionPolicy,
      mcpServers: mcpServers,
      maxContextTokens: maxContextTokens,
      onDaemonStderr: onDaemonStderr,
    );
  }

  /// Constructs a Pure-Wire [KanbanAcpBridge] over an existing [WireJsonRpcPeer]
  /// (useful for deterministic in-memory unit/integration tests without spawning subprocesses).
  factory KanbanAcpBridge.fromPeer({
    required WireJsonRpcPeer peer,
    required String cwd,
    String? botHome,
    String? defaultModel,
    WireSecretRedactor? redactor,
    String permissionPolicy = 'interactive',
    List<WireMcpServerSpec> mcpServers = const <WireMcpServerSpec>[],
    int? maxContextTokens,
    int? daemonPid,
  }) {
    final effectiveRedactor = redactor ?? WireSecretRedactor();
    return KanbanAcpBridge._(
      daemonProcess: null,
      peer: peer,
      cwd: cwd,
      botHome: botHome,
      defaultModel: defaultModel,
      redactor: effectiveRedactor,
      permissionPolicy: permissionPolicy,
      mcpServers: mcpServers,
      maxContextTokens: maxContextTokens,
      initialDaemonPid: daemonPid,
    );
  }

  late final BridgeTransportState _state;
  late final BridgeActorSessionPool _sessionPool;
  late final BridgeRunQueue _runQueue;
  late final BridgePermissionBroker _permissionBroker;
  late final BridgeNotificationRouter _notificationRouter;
  late final BridgeSnapshotBuilder _snapshotBuilder;
  late final BridgeBoardRpcClient _boardRpc;
  late final BridgeChatWorkspaceRpcClient _chatWorkspaceRpc;
  late final BridgePersonaGrowthRpcClient _personaGrowthRpc;

  String? get defaultModel => _state.defaultModel;
  WireSecretRedactor get redactor => _state.redactor;
  List<WireMcpServerSpec> get mcpServers => _state.mcpServers;
  int? get maxContextTokens => _state.maxContextTokens;

  String get cwd => _state.cwd;
  String? get botHome => _state.botHome;
  String get permissionPolicy => _state.permissionPolicy;
  bool get autoApproveEnabled => _state.autoApproveEnabled;
  List<String> get recentWorkspaces => _state.unmodifiableRecentWorkspaces;
  bool get activeGroupChat => _state.isGroupChatActive;
  String? get sessionId => _state.sessionId;
  String get currentReasoningEffort => _state.currentReasoningEffort;
  List<Map<String, dynamic>> get availableReasoningEfforts =>
      _state.availableReasoningEfforts;
  bool get isBotMode => _state.isBotMode;
  int? get daemonPid => _state.daemonPid;
  bool get needsBootstrap => _state.needsBootstrap;
  String? get primaryRunPhase => _state.primaryRunPhase;
  bool get isDisposed => _state.disposed;
  bool get hasActiveRun => _runQueue.hasActiveRun;
  int get queuedRunCount => _runQueue.queuedRunCount;

  /// Broadcast stream of UI-facing events
  /// (`session_update`, `board_event`, `team_event`, `growth_event`, `permission_requested`, `queue_changed`).
  Stream<Map<String, dynamic>> get events => _state.events;

  /// Completes if the child daemon process exits.
  Future<int> get daemonExitCode => _state.daemonExitCode;

  void _handleUnexpectedDaemonExit() {
    _runQueue.failAllQueued();
    _permissionBroker.cancelAllPending();
  }

  /// Performs ACP `initialize` and `session/new` handshake ([D-916] §2.1).
  Future<void> connect() => _sessionPool.connect();

  /// Lazily opens or retrieves a dedicated `(personaId, contextId)` session ([D-916] §2.2).
  Future<String> ensureActorSession({
    required String personaId,
    String contextId = 'chat:main',
  }) =>
      _sessionPool.ensureActorSession(
        personaId: personaId,
        contextId: contextId,
      );

  // --- Chat / Workspace / Shared Board RPCs ---

  Future<Map<String, dynamic>> sendChatPrompt({
    required String message,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    String? targetPersonaId,
    String contextId = 'chat:main',
    String? modelOverride,
    String? reasoningEffortOverride,
  }) =>
      _chatWorkspaceRpc.sendChatPrompt(
        message: message,
        images: images,
        targetPersonaId: targetPersonaId,
        contextId: contextId,
        modelOverride: modelOverride,
        reasoningEffortOverride: reasoningEffortOverride,
      );

  Future<Map<String, dynamic>> cancelChatPrompt({
    String? personaId,
    String contextId = 'chat:main',
  }) =>
      _chatWorkspaceRpc.cancelChatPrompt(
        personaId: personaId,
        contextId: contextId,
      );

  Future<Map<String, dynamic>> getChatHistory({
    required String mode,
    String? personaId,
    int limit = 200,
  }) =>
      _chatWorkspaceRpc.getChatHistory(
        mode: mode,
        personaId: personaId,
        limit: limit,
      );

  Future<Map<String, dynamic>> sendGroupChat({
    required String message,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    String protocol = 'brainstorm',
    int maxBotTurns = 6,
    String? defaultResponderPersonaId,
    bool interrupt = false,
  }) =>
      _chatWorkspaceRpc.sendGroupChat(
        message: message,
        images: images,
        protocol: protocol,
        maxBotTurns: maxBotTurns,
        defaultResponderPersonaId: defaultResponderPersonaId,
        interrupt: interrupt,
      );

  Future<Map<String, dynamic>> cancelGroupChat() =>
      _chatWorkspaceRpc.cancelGroupChat();

  Future<Map<String, dynamic>> newChatSession({
    required String mode,
    String? personaId,
  }) {
    if (mode.trim().toLowerCase() == 'single' &&
        !_state.isBotMode &&
        (hasActiveRun || queuedRunCount > 0)) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'ECONFLICT: CHAT_PROMPT_ACTIVE: Wait for active card runs to finish before starting a new session.',
        data: <String, dynamic>{
          'code': 'ECONFLICT',
          'reason': 'CHAT_PROMPT_ACTIVE',
        },
      );
    }
    return _chatWorkspaceRpc.newChatSession(
      mode: mode,
      personaId: personaId,
    );
  }

  Future<Map<String, dynamic>> browseWorkspace({String? path}) =>
      _chatWorkspaceRpc.browseWorkspace(path: path);

  Future<Map<String, dynamic>> switchWorkspace({
    String? cwd,
    String? botHome,
    bool initJjIfMissing = false,
    bool detachBotHome = false,
    bool cancelActiveChat = true,
  }) =>
      _chatWorkspaceRpc.switchWorkspace(
        cwd: cwd,
        botHome: botHome,
        initJjIfMissing: initJjIfMissing,
        detachBotHome: detachBotHome,
        cancelActiveChat: cancelActiveChat,
      );

  Future<Map<String, dynamic>> listSharedBoards() =>
      _chatWorkspaceRpc.listSharedBoards();

  Future<Map<String, dynamic>> getSharedBoard({String? boardId}) =>
      _chatWorkspaceRpc.getSharedBoard(boardId: boardId);

  Future<Map<String, dynamic>> saveSharedBoard(Map<String, dynamic> params) =>
      _chatWorkspaceRpc.saveSharedBoard(params);

  Future<Map<String, dynamic>> activateSharedBoard({
    required String boardId,
  }) =>
      _chatWorkspaceRpc.activateSharedBoard(boardId: boardId);

  Future<Map<String, dynamic>> deleteSharedBoard({
    required String boardId,
  }) =>
      _chatWorkspaceRpc.deleteSharedBoard(boardId: boardId);

  // --- Persona / Growth / Model / Signal / Runtime Settings RPCs ---

  Future<Map<String, dynamic>> listPersonas() =>
      _personaGrowthRpc.listPersonas();

  Future<Map<String, dynamic>> inspectPersona({required String personaId}) =>
      _personaGrowthRpc.inspectPersona(personaId: personaId);

  Future<Map<String, dynamic>> reloadPersonaContext({
    String? personaId,
    String contextId = 'chat:main',
  }) =>
      _personaGrowthRpc.reloadPersonaContext(
        personaId: personaId,
        contextId: contextId,
      );

  Future<Map<String, dynamic>> createPersona(Map<String, dynamic> params) =>
      _personaGrowthRpc.createPersona(params);

  Future<Map<String, dynamic>> updatePersona(Map<String, dynamic> params) =>
      _personaGrowthRpc.updatePersona(params);

  Future<Map<String, dynamic>> deletePersona({required String personaId}) =>
      _personaGrowthRpc.deletePersona(personaId: personaId);

  Future<Map<String, dynamic>> getGrowthTimeline() =>
      _personaGrowthRpc.getGrowthTimeline();

  Future<Map<String, dynamic>> getGrowthStatus({int recentJobLimit = 30}) =>
      _personaGrowthRpc.getGrowthStatus(recentJobLimit: recentJobLimit);

  Future<Map<String, dynamic>> revertGrowth({
    String? changeId,
    String? jobId,
    String? reason,
  }) =>
      _personaGrowthRpc.revertGrowth(
        changeId: changeId,
        jobId: jobId,
        reason: reason,
      );

  Future<Map<String, dynamic>> promoteSharedSkill({
    required String personaId,
    required String skillName,
  }) =>
      _personaGrowthRpc.promoteSharedSkill(
        personaId: personaId,
        skillName: skillName,
      );

  Future<Map<String, dynamic>> triggerReflect({
    String? personaId,
    bool wait = false,
  }) =>
      _personaGrowthRpc.triggerReflect(personaId: personaId, wait: wait);

  Future<Map<String, dynamic>> setModel({
    String? taskId,
    String? personaId,
    String? contextId,
    String? model,
    bool resetToAuto = false,
  }) =>
      _personaGrowthRpc.setModel(
        taskId: taskId,
        personaId: personaId,
        contextId: contextId,
        model: model,
        resetToAuto: resetToAuto,
      );

  Future<Map<String, dynamic>> setReasoningEffort({
    String? taskId,
    String? personaId,
    String? contextId,
    required String reasoningEffort,
  }) =>
      _personaGrowthRpc.setReasoningEffort(
        taskId: taskId,
        personaId: personaId,
        contextId: contextId,
        reasoningEffort: reasoningEffort,
      );

  Future<Map<String, dynamic>> sendSignal({
    required String signal,
    int? pid,
    String? taskId,
    String? constraintMessage,
    bool cascadeChildren = true,
  }) =>
      _personaGrowthRpc.sendSignal(
        signal: signal,
        pid: pid,
        taskId: taskId,
        constraintMessage: constraintMessage,
        cascadeChildren: cascadeChildren,
      );

  Future<Map<String, dynamic>> getRuntimeSettings() =>
      _personaGrowthRpc.getRuntimeSettings();

  Future<Map<String, dynamic>> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  }) =>
      _personaGrowthRpc.updateRuntimeSettings(
        chatMaxStepsPerTurn: chatMaxStepsPerTurn,
        kanbanMaxStepsPerTurn: kanbanMaxStepsPerTurn,
      );

  // --- Snapshot / Board / Stack / Queue / Permissions ---

  Future<Map<String, dynamic>> getState() => _snapshotBuilder.getState();

  Future<Map<String, dynamic>> createCard({
    String? taskId,
    required String title,
    String? description,
    String? parentTaskId,
    String? baseChangeId,
    String? model,
    String? reasoningEffort,
    String executionMode = 'single',
    bool autoStart = false,
    String? prompt,
  }) =>
      _boardRpc.createCard(
        taskId: taskId,
        title: title,
        description: description,
        parentTaskId: parentTaskId,
        baseChangeId: baseChangeId,
        model: model,
        reasoningEffort: reasoningEffort,
        executionMode: executionMode,
        autoStart: autoStart,
        prompt: prompt,
      );

  Future<Map<String, dynamic>> enqueueRun({
    required String taskId,
    String? prompt,
    String? model,
    String? reasoningEffort,
    String executionMode = 'single',
  }) =>
      _runQueue.enqueueRun(
        taskId: taskId,
        prompt: prompt,
        model: model,
        reasoningEffort: reasoningEffort,
        executionMode: executionMode,
      );

  Future<Map<String, dynamic>> editCard({
    required String taskId,
    required String relativePath,
    required String content,
  }) =>
      _boardRpc.editCard(
        taskId: taskId,
        relativePath: relativePath,
        content: content,
      );

  Future<Map<String, dynamic>> getDiff({String? rev, String? taskId}) =>
      _boardRpc.getDiff(rev: rev, taskId: taskId);

  Future<Map<String, dynamic>> squash({String? taskId, String? message}) =>
      _boardRpc.squash(taskId: taskId, message: message);

  Future<Map<String, dynamic>> syncStack({String? taskId}) =>
      _boardRpc.syncStack(taskId: taskId);

  Future<Map<String, dynamic>> createBoardCard({
    String? cardId,
    required String title,
    String? description,
    String? acceptanceCriteria,
    String? assigneePersonaId,
    String? reviewerPersonaId,
    String? targetWorkspaceDir,
    String? parentTaskId,
    List<String>? dependsOnCardIds,
    String? assignedModel,
    String? assignedReasoningEffort,
    bool autoStart = false,
    int? maxReworks,
    int? maxReplans,
    Map<String, dynamic>? budget,
    int? sortOrder,
    String? position,
    String? originChatContextId,
    String? originPersonaId,
  }) =>
      _boardRpc.createBoardCard(
        cardId: cardId,
        title: title,
        description: description,
        acceptanceCriteria: acceptanceCriteria,
        assigneePersonaId: assigneePersonaId,
        reviewerPersonaId: reviewerPersonaId,
        targetWorkspaceDir: targetWorkspaceDir,
        parentTaskId: parentTaskId,
        dependsOnCardIds: dependsOnCardIds,
        assignedModel: assignedModel,
        assignedReasoningEffort: assignedReasoningEffort,
        autoStart: autoStart,
        maxReworks: maxReworks,
        maxReplans: maxReplans,
        budget: budget,
        sortOrder: sortOrder,
        position: position,
        originChatContextId: originChatContextId,
        originPersonaId: originPersonaId,
      );

  Future<Map<String, dynamic>> updateBoardCard(Map<String, dynamic> patch) =>
      _boardRpc.updateBoardCard(patch);

  Future<Map<String, dynamic>> reorderBoardCards(Map<String, dynamic> params) =>
      _boardRpc.reorderBoardCards(params);

  Future<Map<String, dynamic>> decomposeBoardPreview(
    Map<String, dynamic> params,
  ) =>
      _boardRpc.decomposeBoardPreview(params);

  Future<Map<String, dynamic>> batchCreateBoardCards(
    Map<String, dynamic> params,
  ) =>
      _boardRpc.batchCreateBoardCards(params);

  Future<Map<String, dynamic>> transitionBoardCard({
    required String cardId,
    required String toState,
    String? comment,
    String actorType = 'human',
    String? actorPersonaId,
    String? originChatContextId,
    String? originPersonaId,
    bool? dispatchNextReady,
  }) =>
      _boardRpc.transitionBoardCard(
        cardId: cardId,
        toState: toState,
        comment: comment,
        actorType: actorType,
        actorPersonaId: actorPersonaId,
        originChatContextId: originChatContextId,
        originPersonaId: originPersonaId,
        dispatchNextReady: dispatchNextReady,
      );

  Future<Map<String, dynamic>> dispatchBoardCard({
    required String cardId,
    String? originChatContextId,
    String? originPersonaId,
  }) =>
      _boardRpc.dispatchBoardCard(
        cardId: cardId,
        originChatContextId: originChatContextId,
        originPersonaId: originPersonaId,
      );

  Future<Map<String, dynamic>> answerBoardInput({
    required String cardId,
    String answerText = '',
    String? selectedOption,
    Map<String, dynamic>? updatedBudget,
    bool continueRun = false,
    bool wait = false,
  }) =>
      _boardRpc.answerBoardInput(
        cardId: cardId,
        answerText: answerText,
        selectedOption: selectedOption,
        updatedBudget: updatedBudget,
        continueRun: continueRun,
        wait: wait,
      );

  Future<Map<String, dynamic>> triggerBoardReview({
    required String cardId,
    String? reviewerPersonaId,
    bool wait = false,
  }) =>
      _boardRpc.triggerBoardReview(
        cardId: cardId,
        reviewerPersonaId: reviewerPersonaId,
        wait: wait,
      );

  Future<Map<String, dynamic>> boardRetryIntegrate({
    required String cardId,
    String actorId = 'user',
  }) =>
      _boardRpc.boardRetryIntegrate(cardId: cardId, actorId: actorId);

  Future<Map<String, dynamic>> boardArchive({
    required String cardId,
    bool abandonChange = false,
  }) =>
      _boardRpc.boardArchive(cardId: cardId, abandonChange: abandonChange);

  Future<Map<String, dynamic>> boardDelete({
    required String cardId,
    bool? abandonChange,
    bool? force,
  }) =>
      _boardRpc.boardDelete(
        cardId: cardId,
        abandonChange: abandonChange,
        force: force,
      );

  Future<Map<String, dynamic>> boardBatchDelete({
    List<String>? cardIds,
    List<String>? states,
    bool? abandonChange,
    bool? force,
  }) =>
      _boardRpc.boardBatchDelete(
        cardIds: cardIds,
        states: states,
        abandonChange: abandonChange,
        force: force,
      );

  Future<Map<String, dynamic>> boardPlanSquash({
    String? planDir,
    String? cardId,
    String? message,
  }) =>
      _boardRpc.boardPlanSquash(
        planDir: planDir,
        cardId: cardId,
        message: message,
      );

  Future<Map<String, dynamic>> setPermissionPolicy({
    bool? autoApprove,
    String? policy,
  }) =>
      _permissionBroker.setPermissionPolicy(
        autoApprove: autoApprove,
        policy: policy,
      );

  Future<Map<String, dynamic>> respondPermission({
    required String requestId,
    required String optionId,
  }) =>
      _permissionBroker.respondPermission(
        requestId: requestId,
        optionId: optionId,
      );

  /// Cleanly shuts down the daemon: cancels active turn, closes `stdin` EOF,
  /// waits up to 5 seconds, and falls back to `SIGKILL` ([D-322] §3.4).
  Future<void> dispose() {
    final sessionIdsToCancel = <String>{
      if (_runQueue.hasActiveRun && _state.sessionId != null) _state.sessionId!,
      ..._sessionPool.activeSessionIds,
    };
    return _state.dispose(
      sessionIdsToCancel: sessionIdsToCancel,
      onBeforeCancel: () {
        _runQueue.failAllQueued();
        _permissionBroker.cancelAllPending();
      },
    );
  }
}
