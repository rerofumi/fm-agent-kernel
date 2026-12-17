import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';
import 'board_crud_rpc_handlers.dart';
import 'board_decompose_squash_rpc_handlers.dart';
import 'board_workflow_rpc_handlers.dart';

/// Facade module for persistent Kanban board RPC methods ([D-912], [D-1311], [D-1921]).
class BoardRpcHandlers implements AcpRpcModule {
  BoardRpcHandlers(this.host)
      : _crud = BoardCrudRpcHandlers(host),
        _workflow = BoardWorkflowRpcHandlers(host),
        _decomposeSquash = BoardDecomposeSquashRpcHandlers(host);

  final AcpServerHost host;
  final BoardCrudRpcHandlers _crud;
  final BoardWorkflowRpcHandlers _workflow;
  final BoardDecomposeSquashRpcHandlers _decomposeSquash;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.boardList, onBoardList);
    router.registerRequest(AcpMethods.boardCreate, onBoardCreate);
    router.registerRequest(AcpMethods.boardUpdate, onBoardUpdate);
    router.registerRequest(AcpMethods.boardReorder, onBoardReorder);
    router.registerRequest(
      AcpMethods.boardDecomposePreview,
      onBoardDecomposePreview,
    );
    router.registerRequest(AcpMethods.boardBatchCreate, onBoardBatchCreate);
    router.registerRequest(AcpMethods.boardTransition, onBoardTransition);
    router.registerRequest(AcpMethods.boardAnswerInput, onBoardAnswerInput);
    router.registerRequest(AcpMethods.boardRunReview, onBoardRunReview);
    router.registerRequest(
      AcpMethods.boardRetryIntegrate,
      onBoardRetryIntegrate,
    );
    router.registerRequest(AcpMethods.boardArchive, onBoardArchive);
    router.registerRequest(AcpMethods.boardDelete, onBoardDelete);
    router.registerRequest(AcpMethods.boardBatchDelete, onBoardBatchDelete);
    router.registerRequest(AcpMethods.boardPlanSquash, onBoardPlanSquash);
  }

  Future<Map<String, dynamic>> onBoardList(Map<String, dynamic> params) =>
      _crud.onBoardList(params);

  Future<Map<String, dynamic>> onBoardCreate(Map<String, dynamic> params) =>
      _crud.onBoardCreate(params);

  Future<Map<String, dynamic>> onBoardUpdate(Map<String, dynamic> params) =>
      _crud.onBoardUpdate(params);

  Future<Map<String, dynamic>> onBoardReorder(Map<String, dynamic> params) =>
      _crud.onBoardReorder(params);

  Future<Map<String, dynamic>> onBoardArchive(Map<String, dynamic> params) =>
      _crud.onBoardArchive(params);

  Future<Map<String, dynamic>> onBoardDelete(Map<String, dynamic> params) =>
      _crud.onBoardDelete(params);

  Future<Map<String, dynamic>> onBoardBatchDelete(
    Map<String, dynamic> params,
  ) =>
      _crud.onBoardBatchDelete(params);

  Future<Map<String, dynamic>> onBoardTransition(Map<String, dynamic> params) =>
      _workflow.onBoardTransition(params);

  Future<Map<String, dynamic>> onBoardAnswerInput(
    Map<String, dynamic> params,
  ) =>
      _workflow.onBoardAnswerInput(params);

  Future<Map<String, dynamic>> onBoardRunReview(Map<String, dynamic> params) =>
      _workflow.onBoardRunReview(params);

  Future<Map<String, dynamic>> onBoardRetryIntegrate(
    Map<String, dynamic> params,
  ) =>
      _workflow.onBoardRetryIntegrate(params);

  Future<Map<String, dynamic>> onBoardDecomposePreview(
    Map<String, dynamic> params,
  ) =>
      _decomposeSquash.onBoardDecomposePreview(params);

  Future<Map<String, dynamic>> onBoardBatchCreate(
    Map<String, dynamic> params,
  ) =>
      _decomposeSquash.onBoardBatchCreate(params);

  Future<Map<String, dynamic>> onBoardPlanSquash(Map<String, dynamic> params) =>
      _decomposeSquash.onBoardPlanSquash(params);
}
