import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  group('WP-2 chat session reset [D-2113][D-2115]', () {
    late Directory tempDir;
    late ActorSessionManager manager;
    late BackgroundJobScheduler scheduler;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_chat_reset_');
      final repoLock = JjRepositoryLockRegistry();
      final providerQueue = ProviderExecutionQueue();
      scheduler = BackgroundJobScheduler(
        repoLockRegistry: repoLock,
        providerQueue: providerQueue,
      );
      manager = ActorSessionManager(
        providerQueue: providerQueue,
        repoLockRegistry: repoLock,
        jobScheduler: scheduler,
      );
    });

    tearDown(() async {
      await manager.dispose();
      await scheduler.dispose();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('resetChatSessions and resetChatSessionBySessionId are idempotent and validate args', () async {
      final emptyGroup = await manager.resetChatSessions(
        stateRootDir: tempDir.path,
        contextId: 'chat:group',
        allPersonas: true,
      );
      expect(emptyGroup.ok, isTrue, reason: '${emptyGroup.error}');
      expect(emptyGroup.value!.evictedSessionIds, isEmpty);
      expect(emptyGroup.value!.deletedSnapshotCount, 0);

      final emptySingle = await manager.resetChatSessions(
        stateRootDir: tempDir.path,
        contextId: 'chat:direct:default',
        personaId: 'default',
      );
      expect(emptySingle.ok, isTrue, reason: '${emptySingle.error}');

      final invalid = await manager.resetChatSessions(
        stateRootDir: tempDir.path,
        contextId: 'chat:direct:default',
      );
      expect(invalid.ok, isFalse);
      expect(invalid.error!.code, SyscallErrorCode.einval);

      final byId = await manager.resetChatSessionBySessionId(
        sessionId: 'sess_missing',
        stateRootDir: tempDir.path,
      );
      expect(byId.ok, isTrue, reason: '${byId.error}');
      expect(byId.value!.matchedActiveSession, isFalse);

      final badByid = await manager.resetChatSessionBySessionId(
        sessionId: ' ',
        stateRootDir: tempDir.path,
      );
      expect(badByid.ok, isFalse);
      expect(badByid.error!.reason, 'INVALID_ARGS');
    });
  });
}
