import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';

/// Handles collaborative shared Markdown board RPCs ([D-1413], U-04, [D-1921]).
///
/// Covers: `_fm_agent_os/shared_board_list`, `_fm_agent_os/shared_board_get`,
/// `_fm_agent_os/shared_board_save`, `_fm_agent_os/shared_board_set_active`,
/// and `_fm_agent_os/shared_board_delete`.
class SharedBoardRpcHandlers implements AcpRpcModule {
  const SharedBoardRpcHandlers(this.host);

  final AcpServerHost host;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.sharedBoardList, onSharedBoardList);
    router.registerRequest(AcpMethods.sharedBoardGet, onSharedBoardGet);
    router.registerRequest(AcpMethods.sharedBoardSave, onSharedBoardSave);
    router.registerRequest(
      AcpMethods.sharedBoardSetActive,
      onSharedBoardSetActive,
    );
    router.registerRequest(AcpMethods.sharedBoardDelete, onSharedBoardDelete);
  }

  Future<SharedBoardCoordinator> _resolveCoordinator(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'SHARED_BOARD_REQUIRES_BOT_HOME',
    );
    return host.getOrCreateSharedBoardCoordinator(homeDir);
  }

  /// Lists all shared boards (sorted by `updatedAtUtc` descending) and the active board ID ([D-1413]).
  Future<Map<String, dynamic>> onSharedBoardList(
    Map<String, dynamic> params,
  ) async {
    final coordinator = await _resolveCoordinator(params);
    final listed = await coordinator.listBoards();
    return <String, dynamic>{
      'activeBoardId': listed.activeBoardId,
      'boards': listed.boards
          .map((b) => b.toSummaryJson())
          .toList(growable: false),
    };
  }

  /// Fetches a specific shared board or the active board when `boardId` is omitted ([D-1413]).
  Future<Map<String, dynamic>> onSharedBoardGet(
    Map<String, dynamic> params,
  ) async {
    final coordinator = await _resolveCoordinator(params);
    final reader = AcpRpcParams(params);
    final boardId = reader.optionalNonEmptyString('boardId');

    final res = await coordinator.getBoard(boardId: boardId);
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }
    final activeId = await coordinator.store.getActiveBoardId();
    return <String, dynamic>{
      'activeBoardId': activeId,
      'board': res.value!.toJson(),
    };
  }

  /// Creates, updates, appends, prepends, replaces text in, or clears a shared board ([D-1413]).
  Future<Map<String, dynamic>> onSharedBoardSave(
    Map<String, dynamic> params,
  ) async {
    final coordinator = await _resolveCoordinator(params);
    final reader = AcpRpcParams(params);
    final boardId = reader.optionalNonEmptyString('boardId');
    final title = reader.optionalString('title');
    final mode = reader.optionalNonEmptyString('mode') ?? 'overwrite';
    final contentMarkdown = reader.optionalString('contentMarkdown') ??
        reader.optionalString('content');
    final oldText = reader.optionalString('oldText');
    final newText = reader.optionalString('newText');
    final setActive = reader.optionalBool('setActive', defaultValue: true);

    final res = await coordinator.writeBoard(
      mode: mode,
      boardId: boardId,
      title: title,
      content: contentMarkdown ?? '',
      oldText: oldText,
      newText: newText,
      setActive: setActive,
      actorType: 'human',
      actorId: 'human',
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final saved = res.value!;
    return <String, dynamic>{
      'activeBoardId': saved.activeBoardId,
      'board': saved.board.toJson(),
      'created': saved.created,
    };
  }

  /// Activates [boardId] as the current active shared board ([D-1413]).
  Future<Map<String, dynamic>> onSharedBoardSetActive(
    Map<String, dynamic> params,
  ) async {
    final coordinator = await _resolveCoordinator(params);
    final reader = AcpRpcParams(params);
    final boardId = reader.requireString('boardId');

    final res = await coordinator.setActiveBoard(
      boardId,
      actorType: 'human',
      actorId: 'human',
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final docRes = await coordinator.getBoard(boardId: res.value);
    return <String, dynamic>{
      'activeBoardId': res.value,
      'board': docRes.ok ? docRes.value!.toJson() : null,
    };
  }

  /// Deletes [boardId] from `<botHome>/shared_boards/` ([D-1413]).
  Future<Map<String, dynamic>> onSharedBoardDelete(
    Map<String, dynamic> params,
  ) async {
    final coordinator = await _resolveCoordinator(params);
    final reader = AcpRpcParams(params);
    final boardId = reader.requireString('boardId');

    final res = await coordinator.deleteBoard(
      boardId,
      actorType: 'human',
      actorId: 'human',
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    return <String, dynamic>{
      'deleted': res.value!.deleted,
      'boardId': boardId,
      'activeBoardId': res.value!.activeBoardId,
    };
  }
}
