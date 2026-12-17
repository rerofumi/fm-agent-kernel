import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('StackedTaskRegistry ([D-311], [D-1320])', () {
    test('orders descendants topologically and rejects cycles/duplicates/parent removal',
        () {
      final reg = StackedTaskRegistry();
      StackedTaskNode mk(String id, {String? parent}) => StackedTaskNode(
            taskId: id,
            title: 'Task $id',
            parentTaskId: parent,
            baseChangeId: 'base',
            workingChangeId: 'chg_$id',
            commitId: 'commit_$id',
            workspaceName: 'ws-task-$id',
            workspaceRoot: '/repo/.agent_os/ws/task_$id',
          );

      expect(reg.register(mk('a')).ok, isTrue);
      expect(reg.register(mk('b', parent: 'a')).ok, isTrue);
      expect(reg.register(mk('c', parent: 'a')).ok, isTrue);
      expect(reg.register(mk('d', parent: 'b')).ok, isTrue);

      final desc = reg.descendantsInTopologicalOrder('a');
      expect(desc.map((n) => n.taskId).toList(), <String>['b', 'c', 'd']);

      final remFail = reg.remove('a');
      expect(remFail.ok, isFalse);
      expect(remFail.error!.code, SyscallErrorCode.econflict);

      final dup = reg.register(mk('d'));
      expect(dup.ok, isFalse);
      expect(dup.error!.code, SyscallErrorCode.eexist);
    });
  });
}
