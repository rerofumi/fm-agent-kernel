import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show ServiceHostWorkspace, ServiceRpcRegistrar;
import 'package:agent_wire/agent_wire.dart';

import '../coordinator/shared_board_coordinator.dart';

/// Converts a kernel/runtime [SyscallError] into a structured [JsonRpcException]
/// (local port avoiding any dependency on `agent_acp`, [D-2306]).
Never throwSharedBoardSyscallRpcError(
  SyscallError err, {
  SecretRedactor? redactor,
  bool mapEnoentToInvalidParams = false,
}) {
  final isInvalidParams = err.code == SyscallErrorCode.einval ||
      (mapEnoentToInvalidParams &&
          err.code == SyscallErrorCode.enoent &&
          err.reason != 'WORKSPACE_MISSING_ON_RESUME');
  final rpcCode = isInvalidParams
      ? JsonRpcErrorCodes.invalidParams
      : JsonRpcErrorCodes.serverError;
  final message =
      redactor != null ? redactor.redactString(err.message) : err.message;
  final data =
      redactor != null ? redactor.redactJson(err.toJson()) : err.toJson();
  throw JsonRpcException(rpcCode, message, data: data);
}

/// Handles collaborative shared Markdown board RPCs ([D-1413], [D-2303], [D-2306]).
///
/// Covers: `_fm_agent_os/shared_board_list`, `_fm_agent_os/shared_board_get`,
/// `_fm_agent_os/shared_board_save`, `_fm_agent_os/shared_board_set_active`,
/// and `_fm_agent_os/shared_board_delete`.
class SharedBoardRpcHandlers {
  const SharedBoardRpcHandlers({
    required this.workspace,
    required this.resolveCoordinator,
  });

  final ServiceHostWorkspace workspace;
  final SharedBoardCoordinator Function(String agentHomeDir) resolveCoordinator;

  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(AcpMethods.sharedBoardList, onSharedBoardList);
    registrar.registerRequest(AcpMethods.sharedBoardGet, onSharedBoardGet);
    registrar.registerRequest(AcpMethods.sharedBoardSave, onSharedBoardSave);
    registrar.registerRequest(
      AcpMethods.sharedBoardSetActive,
      onSharedBoardSetActive,
    );
    registrar.registerRequest(
      AcpMethods.sharedBoardDelete,
      onSharedBoardDelete,
    );
  }

  Future<SharedBoardCoordinator> _resolveCoordinator(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await workspace.resolveOptionalAgentHomeDir(params);
    if (homeDir == null || homeDir.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Shared board operations require Bot Mode (--bot-home).',
        data: <String, dynamic>{'reason': 'SHARED_BOARD_REQUIRES_BOT_HOME'},
      );
    }
    return resolveCoordinator(homeDir);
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
    final reader = WireJsonParamsReader.jsonRpc(params);
    final boardId = reader.optionalNonEmptyString('boardId');

    final res = await coordinator.getBoard(boardId: boardId);
    if (!res.ok) {
      throwSharedBoardSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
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
    final reader = WireJsonParamsReader.jsonRpc(params);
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
      throwSharedBoardSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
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
    final reader = WireJsonParamsReader.jsonRpc(params);
    final boardId = reader.requireString('boardId');

    final res = await coordinator.setActiveBoard(
      boardId,
      actorType: 'human',
      actorId: 'human',
    );
    if (!res.ok) {
      throwSharedBoardSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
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
    final reader = WireJsonParamsReader.jsonRpc(params);
    final boardId = reader.requireString('boardId');

    final res = await coordinator.deleteBoard(
      boardId,
      actorType: 'human',
      actorId: 'human',
    );
    if (!res.ok) {
      throwSharedBoardSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    return <String, dynamic>{
      'deleted': res.value!.deleted,
      'boardId': boardId,
      'activeBoardId': res.value!.activeBoardId,
    };
  }
}
