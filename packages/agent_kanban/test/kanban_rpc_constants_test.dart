import 'package:agent_kanban/agent_kanban.dart';
import 'package:test/test.dart';

void main() {
  group('KanbanRpcMethods & KanbanRpcNotifications [D-2012]', () {
    test(
        'KanbanRpcMethods defines all 20 _fm_agent_os/* kanban methods with unique wire names',
        () {
      const kanbanMethods = <String>[
        KanbanRpcMethods.boardList,
        KanbanRpcMethods.boardCreate,
        KanbanRpcMethods.boardUpdate,
        KanbanRpcMethods.boardReorder,
        KanbanRpcMethods.boardDecomposePreview,
        KanbanRpcMethods.boardBatchCreate,
        KanbanRpcMethods.boardTransition,
        KanbanRpcMethods.boardDispatch,
        KanbanRpcMethods.boardAnswerInput,
        KanbanRpcMethods.boardRunReview,
        KanbanRpcMethods.boardRetryIntegrate,
        KanbanRpcMethods.boardArchive,
        KanbanRpcMethods.boardDelete,
        KanbanRpcMethods.boardBatchDelete,
        KanbanRpcMethods.boardPlanSquash,
        KanbanRpcMethods.stackList,
        KanbanRpcMethods.stackCreate,
        KanbanRpcMethods.stackUpdate,
        KanbanRpcMethods.stackEdit,
        KanbanRpcMethods.stackSync,
      ];

      expect(
        kanbanMethods,
        equals(const <String>[
          '_fm_agent_os/board_list',
          '_fm_agent_os/board_create',
          '_fm_agent_os/board_update',
          '_fm_agent_os/board_reorder',
          '_fm_agent_os/board_decompose_preview',
          '_fm_agent_os/board_batch_create',
          '_fm_agent_os/board_transition',
          '_fm_agent_os/board_dispatch',
          '_fm_agent_os/board_answer_input',
          '_fm_agent_os/board_run_review',
          '_fm_agent_os/board_retry_integrate',
          '_fm_agent_os/board_archive',
          '_fm_agent_os/board_delete',
          '_fm_agent_os/board_batch_delete',
          '_fm_agent_os/board_plan_squash',
          '_fm_agent_os/stack_list',
          '_fm_agent_os/stack_create',
          '_fm_agent_os/stack_update',
          '_fm_agent_os/stack_edit',
          '_fm_agent_os/stack_sync',
        ]),
      );
      expect(kanbanMethods, hasLength(20));
      expect(
        kanbanMethods.every((m) => m.startsWith('_fm_agent_os/')),
        isTrue,
      );
      expect(kanbanMethods.toSet(), hasLength(kanbanMethods.length));
    });

    test('KanbanRpcNotifications defines the board_event notification', () {
      const notifications = <String>[
        KanbanRpcNotifications.boardEvent,
      ];

      expect(
        notifications,
        equals(const <String>[
          '_fm_agent_os/board_event',
        ]),
      );
      expect(notifications.toSet(), hasLength(1));
    });
  });
}
