/// Kanban RPC method and notification names ([D-2012], [D-2014]).
///
/// Values are byte-identical to the `agent_wire` originals
/// (`AcpMethods.board_*` / `AcpMethods.stack_*` and
/// `AcpNotifications.boardEvent`) so existing clients keep working.
abstract final class KanbanRpcMethods {
  // Kanban Board `_fm_agent_os/*` methods (board_* 15).
  static const String boardList = '_fm_agent_os/board_list';
  static const String boardCreate = '_fm_agent_os/board_create';
  static const String boardUpdate = '_fm_agent_os/board_update';
  static const String boardReorder = '_fm_agent_os/board_reorder';
  static const String boardDecomposePreview =
      '_fm_agent_os/board_decompose_preview';
  static const String boardBatchCreate = '_fm_agent_os/board_batch_create';
  static const String boardTransition = '_fm_agent_os/board_transition';
  static const String boardAnswerInput = '_fm_agent_os/board_answer_input';
  static const String boardRunReview = '_fm_agent_os/board_run_review';
  static const String boardRetryIntegrate =
      '_fm_agent_os/board_retry_integrate';
  static const String boardArchive = '_fm_agent_os/board_archive';
  static const String boardDelete = '_fm_agent_os/board_delete';
  static const String boardBatchDelete = '_fm_agent_os/board_batch_delete';
  static const String boardPlanSquash = '_fm_agent_os/board_plan_squash';
  static const String boardDispatch = '_fm_agent_os/board_dispatch';

  // Stacked Changes `_fm_agent_os/*` methods (stack_* 5).
  static const String stackList = '_fm_agent_os/stack_list';
  static const String stackCreate = '_fm_agent_os/stack_create';
  static const String stackUpdate = '_fm_agent_os/stack_update';
  static const String stackEdit = '_fm_agent_os/stack_edit';
  static const String stackSync = '_fm_agent_os/stack_sync';

  /// All 20 request method names registered by `KanbanSystemService`
  /// (`board_*` 15 + `stack_*` 5) ([D-2214]).
  static const Set<String> allRequestMethods = <String>{
    boardList,
    boardCreate,
    boardUpdate,
    boardReorder,
    boardDecomposePreview,
    boardBatchCreate,
    boardTransition,
    boardAnswerInput,
    boardRunReview,
    boardRetryIntegrate,
    boardArchive,
    boardDelete,
    boardBatchDelete,
    boardPlanSquash,
    boardDispatch,
    stackList,
    stackCreate,
    stackUpdate,
    stackEdit,
    stackSync,
  };
}

/// Kanban RPC notification names ([D-2012], [D-2014]).
abstract final class KanbanRpcNotifications {
  static const String boardEvent = '_fm_agent_os/board_event';
}
