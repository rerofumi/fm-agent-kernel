// WP-3A-2g / [D-2016] §5.2: 1:1 wire contract sync between the Kanban
// service constants (`KanbanRpcMethods` / `KanbanRpcNotifications` in
// `package:agent_kanban`) and the Pure-Wire Workbench constants
// (`WorkbenchKanbanMethods` / `WorkbenchKanbanNotifications` in
// `packages/agent_workbench/lib/src/kanban_wire_constants.dart`).
//
// `agent_acp` must not depend on `agent_workbench` (E3-4), so the
// Workbench side is verified from its source text: every
// `static const String <name> = '<value>'` declaration is extracted with a
// regex and compared 1:1 (constant-name set, wire values, and counts)
// against the enumerated `agent_kanban` constants, which are themselves
// pinned to the expected `_fm_agent_os/*` literals (19 methods + 1
// notification = 20, no more, no less).
import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Expected wire literals for the 19 Kanban RPC methods, enumerated from
/// `KanbanRpcMethods` (`lib/src/wire/kanban_rpc_constants.dart`).
const _expectedMethods = <String, String>{
  'boardList': '_fm_agent_os/board_list',
  'boardCreate': '_fm_agent_os/board_create',
  'boardUpdate': '_fm_agent_os/board_update',
  'boardReorder': '_fm_agent_os/board_reorder',
  'boardDecomposePreview': '_fm_agent_os/board_decompose_preview',
  'boardBatchCreate': '_fm_agent_os/board_batch_create',
  'boardTransition': '_fm_agent_os/board_transition',
  'boardDispatch': '_fm_agent_os/board_dispatch',
  'boardAnswerInput': '_fm_agent_os/board_answer_input',
  'boardRunReview': '_fm_agent_os/board_run_review',
  'boardRetryIntegrate': '_fm_agent_os/board_retry_integrate',
  'boardArchive': '_fm_agent_os/board_archive',
  'boardDelete': '_fm_agent_os/board_delete',
  'boardBatchDelete': '_fm_agent_os/board_batch_delete',
  'boardPlanSquash': '_fm_agent_os/board_plan_squash',
  'stackList': '_fm_agent_os/stack_list',
  'stackCreate': '_fm_agent_os/stack_create',
  'stackUpdate': '_fm_agent_os/stack_update',
  'stackEdit': '_fm_agent_os/stack_edit',
  'stackSync': '_fm_agent_os/stack_sync',
};

/// Expected wire literal for the single Kanban notification.
const _expectedNotifications = <String, String>{
  'boardEvent': '_fm_agent_os/board_event',
};

/// `agent_kanban` method constants enumerated by name (19 entries).
const _kanbanMethods = <String, String>{
  'boardList': kanban.KanbanRpcMethods.boardList,
  'boardCreate': kanban.KanbanRpcMethods.boardCreate,
  'boardUpdate': kanban.KanbanRpcMethods.boardUpdate,
  'boardReorder': kanban.KanbanRpcMethods.boardReorder,
  'boardDecomposePreview': kanban.KanbanRpcMethods.boardDecomposePreview,
  'boardBatchCreate': kanban.KanbanRpcMethods.boardBatchCreate,
  'boardTransition': kanban.KanbanRpcMethods.boardTransition,
  'boardDispatch': kanban.KanbanRpcMethods.boardDispatch,
  'boardAnswerInput': kanban.KanbanRpcMethods.boardAnswerInput,
  'boardRunReview': kanban.KanbanRpcMethods.boardRunReview,
  'boardRetryIntegrate': kanban.KanbanRpcMethods.boardRetryIntegrate,
  'boardArchive': kanban.KanbanRpcMethods.boardArchive,
  'boardDelete': kanban.KanbanRpcMethods.boardDelete,
  'boardBatchDelete': kanban.KanbanRpcMethods.boardBatchDelete,
  'boardPlanSquash': kanban.KanbanRpcMethods.boardPlanSquash,
  'stackList': kanban.KanbanRpcMethods.stackList,
  'stackCreate': kanban.KanbanRpcMethods.stackCreate,
  'stackUpdate': kanban.KanbanRpcMethods.stackUpdate,
  'stackEdit': kanban.KanbanRpcMethods.stackEdit,
  'stackSync': kanban.KanbanRpcMethods.stackSync,
};

/// `agent_kanban` notification constants enumerated by name (1 entry).
const _kanbanNotifications = <String, String>{
  'boardEvent': kanban.KanbanRpcNotifications.boardEvent,
};

final _staticConstStringPattern = RegExp(
  r"static\s+const\s+String\s+(\w+)\s*=\s*'([^']+)'",
);

/// Extracts every `static const String <name> = '<value>'` declaration from
/// [source] into a name -> value map, failing on duplicate names.
Map<String, String> _extractStaticConstStrings(String source) {
  final matches = _staticConstStringPattern.allMatches(source).toList();
  final extracted = <String, String>{
    for (final match in matches) match.group(1)!: match.group(2)!,
  };
  expect(
    extracted,
    hasLength(matches.length),
    reason: 'duplicate static const String names in source text',
  );
  return extracted;
}

void main() {
  group('Kanban wire contract sync ([D-2016] §5.2, WP-3A-2g)', () {
    test('agent_kanban constants are pinned to the 20+1 wire literals', () {
      expect(_kanbanMethods, hasLength(20));
      expect(_kanbanMethods, equals(_expectedMethods));
      expect(_kanbanNotifications, hasLength(1));
      expect(_kanbanNotifications, equals(_expectedNotifications));

      final allValues = <String>[
        ..._kanbanMethods.values,
        ..._kanbanNotifications.values,
      ];
      expect(allValues, hasLength(21));
      expect(
        allValues.toSet(),
        hasLength(allValues.length),
        reason: 'wire values must be unique: $allValues',
      );
      for (final value in allValues) {
        expect(value, startsWith('_fm_agent_os/'));
      }
    });

    test(
      'agent_workbench source constants match agent_kanban 1:1 (20+1)',
      () {
        final workbenchPath = p.join(
          resolveRepoRoot(),
          'packages',
          'agent_workbench',
          'lib',
          'src',
          'kanban_wire_constants.dart',
        );
        final workbenchFile = File(workbenchPath);
        expect(
          workbenchFile.existsSync(),
          isTrue,
          reason: 'missing Workbench wire constants: $workbenchPath',
        );
        final source = workbenchFile.readAsStringSync();

        final methodsStart = source.indexOf(
          'abstract final class WorkbenchKanbanMethods',
        );
        final notificationsStart = source.indexOf(
          'abstract final class WorkbenchKanbanNotifications',
        );
        expect(methodsStart, greaterThanOrEqualTo(0));
        expect(notificationsStart, greaterThan(methodsStart));

        final workbenchMethods = _extractStaticConstStrings(
          source.substring(methodsStart, notificationsStart),
        );
        final workbenchNotifications = _extractStaticConstStrings(
          source.substring(notificationsStart),
        );

        // Per-class 1:1 match: names, values, and counts.
        expect(workbenchMethods, hasLength(20));
        expect(workbenchMethods, equals(_kanbanMethods));
        expect(workbenchMethods, equals(_expectedMethods));
        expect(workbenchNotifications, hasLength(1));
        expect(workbenchNotifications, equals(_kanbanNotifications));
        expect(workbenchNotifications, equals(_expectedNotifications));

        // Whole-file view: exactly the 20+1 contract, nothing extra.
        final workbenchAll = _extractStaticConstStrings(source);
        expect(workbenchAll, hasLength(21));
        expect(
          workbenchAll,
          equals(<String, String>{
            ..._expectedMethods,
            ..._expectedNotifications,
          }),
        );
      },
    );
  });
}
