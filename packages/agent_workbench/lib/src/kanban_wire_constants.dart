import 'package:agent_wire/agent_wire.dart';

/// Pure-Wire Kanban Board `_fm_agent_os/*` request method names ([D-2016]).
///
/// Values are byte-identical to the Kanban RPC methods formerly exposed
/// through the board/stack constants in `package:agent_wire`, so the
/// Web Workbench keeps its 1:1 wire contract without depending on the
/// Kanban engine package (`E3-4`).
abstract final class WorkbenchKanbanMethods {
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
  static const String stackList = '_fm_agent_os/stack_list';
  static const String stackCreate = '_fm_agent_os/stack_create';
  static const String stackUpdate = '_fm_agent_os/stack_update';
  static const String stackEdit = '_fm_agent_os/stack_edit';
  static const String stackSync = '_fm_agent_os/stack_sync';
}

/// Pure-Wire Kanban notification names ([D-2016]).
abstract final class WorkbenchKanbanNotifications {
  static const String boardEvent = '_fm_agent_os/board_event';
}

/// Reads a required card identifier (`'cardId'`, falling back to `'taskId'`)
/// from a [WireJsonParamsReader] ([D-2016]).
extension WorkbenchCardIdReader on WireJsonParamsReader {
  /// Reads a required non-empty card identifier from `'cardId'`, falling
  /// back to `'taskId'` when `'cardId'` is absent or blank.
  String requireCardId({String? message, Object? data}) =>
      requirePrimaryOrFallbackString(
        primaryKey: 'cardId',
        fallbackKey: 'taskId',
        message: message,
        data: data,
      );
}
