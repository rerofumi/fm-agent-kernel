import '../core_deps.dart';
import '../wire/kanban_rpc_constants.dart';
import 'board_crud_rpc_handlers.dart';
import 'board_decompose_squash_rpc_handlers.dart';
import 'board_rpc_common.dart';
import 'board_workflow_rpc_handlers.dart';

/// Facade module for persistent Kanban board RPC methods ([D-912], [D-1311], [D-1921], [D-2014]).
///
/// Registered by `KanbanSystemService.registerRpcRoutes` via
/// `BoardRpcHandlers(host: _host, service: this).register(registrar)`.
class BoardRpcHandlers {
  BoardRpcHandlers({
    required SystemServiceHost host,
    required KanbanRpcServiceHost service,
  })  : _host = host,
        _crud = BoardCrudRpcHandlers(systemHost: host, service: service),
        _workflow = BoardWorkflowRpcHandlers(systemHost: host, service: service),
        _decomposeSquash =
            BoardDecomposeSquashRpcHandlers(systemHost: host, service: service);

  final SystemServiceHost _host;
  final BoardCrudRpcHandlers _crud;
  final BoardWorkflowRpcHandlers _workflow;
  final BoardDecomposeSquashRpcHandlers _decomposeSquash;

  /// The daemon host this facade was bound to (exposed for embedders/tests).
  SystemServiceHost get host => _host;

  /// Registers all 14 `board_*` request routes on [registrar].
  void register(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(KanbanRpcMethods.boardList, onBoardList);
    registrar.registerRequest(KanbanRpcMethods.boardCreate, onBoardCreate);
    registrar.registerRequest(KanbanRpcMethods.boardUpdate, onBoardUpdate);
    registrar.registerRequest(KanbanRpcMethods.boardReorder, onBoardReorder);
    registrar.registerRequest(
      KanbanRpcMethods.boardDecomposePreview,
      onBoardDecomposePreview,
    );
    registrar.registerRequest(
      KanbanRpcMethods.boardBatchCreate,
      onBoardBatchCreate,
    );
    registrar.registerRequest(
      KanbanRpcMethods.boardTransition,
      onBoardTransition,
    );
    registrar.registerRequest(
      KanbanRpcMethods.boardDispatch,
      onBoardDispatch,
    );
    registrar.registerRequest(
      KanbanRpcMethods.boardAnswerInput,
      onBoardAnswerInput,
    );
    registrar.registerRequest(KanbanRpcMethods.boardRunReview, onBoardRunReview);
    registrar.registerRequest(
      KanbanRpcMethods.boardRetryIntegrate,
      onBoardRetryIntegrate,
    );
    registrar.registerRequest(KanbanRpcMethods.boardArchive, onBoardArchive);
    registrar.registerRequest(KanbanRpcMethods.boardDelete, onBoardDelete);
    registrar.registerRequest(
      KanbanRpcMethods.boardBatchDelete,
      onBoardBatchDelete,
    );
    registrar.registerRequest(
      KanbanRpcMethods.boardPlanSquash,
      onBoardPlanSquash,
    );
  }

  /// Alias matching the pre-extraction `AcpRpcModule.registerRoutes` form.
  void registerRoutes(ServiceRpcRegistrar registrar) => register(registrar);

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

  Future<Map<String, dynamic>> onBoardDispatch(Map<String, dynamic> params) =>
      _workflow.onBoardDispatch(params);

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
