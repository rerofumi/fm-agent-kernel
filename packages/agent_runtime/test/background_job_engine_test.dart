import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  group('BackgroundJobEngine & ScopedBackgroundJobPort ([D-2502])', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('bg_job_engine_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('validates serviceId, duplicate scopes, duplicate handlers, unregistered jobTypes, and non-JSON payloads', () async {
      final engine = BackgroundJobEngine(onError: (_) {});
      addTearDown(engine.dispose);

      expect(() => engine.scopeFor('INVALID-ID'), throwsArgumentError);
      final port = engine.scopeFor('mock_worker');
      expect(() => engine.scopeFor('mock_worker'), throwsStateError);

      port.registerHandler('sync_index', (record, {required cancelToken}) async {
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });
      expect(
        () => port.registerHandler('sync_index', (record, {required cancelToken}) async {
          return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
        }),
        throwsStateError,
      );

      await expectLater(
        () => port.enqueue(
          agentHomeDir: tempDir.path,
          jobType: 'unknown_type',
          scopeKey: 'repo:a',
        ),
        throwsStateError,
      );

      await expectLater(
        () => port.enqueue(
          agentHomeDir: tempDir.path,
          jobType: 'sync_index',
          scopeKey: 'repo:a',
          payload: <String, dynamic>{'bad': double.nan},
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => port.enqueue(
          agentHomeDir: tempDir.path,
          jobType: 'sync_index',
          scopeKey: 'repo:a',
          payload: <String, dynamic>{'fn': () {}},
        ),
        throwsArgumentError,
      );
    });

    test('enforces strict FIFO serialization per (agentHomeDir, serviceId, scopeKey) and allows concurrent scopes', () async {
      final engine = BackgroundJobEngine(onError: (_) {});
      addTearDown(engine.dispose);
      final port = engine.scopeFor('mock_worker');

      final executionOrder = <String>[];
      var inScopeA = 0;
      var maxConcurrentScopeA = 0;
      final firstStarted = Completer<void>();
      final secondScopeStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      final persistedIds = <String>[];

      port.registerHandler('index_job', (record, {required cancelToken}) async {
        final label = record.payload['label'] as String;
        executionOrder.add('start:$label');
        if (record.scopeKey == 'scope:a') {
          inScopeA += 1;
          if (inScopeA > maxConcurrentScopeA) {
            maxConcurrentScopeA = inScopeA;
          }
          if (label == 'a1') {
            firstStarted.complete();
            await releaseFirst.future;
          }
          inScopeA -= 1;
        } else if (record.scopeKey == 'scope:b') {
          secondScopeStarted.complete();
        }
        executionOrder.add('end:$label');
        return BackgroundJobExecutionResult(
          status: BackgroundJobStatus.completed,
          result: <String, dynamic>{'label': label},
          onPersisted: (persisted) => persistedIds.add(persisted.jobId),
        );
      });

      final f1 = port.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'index_job',
        scopeKey: 'scope:a',
        payload: const <String, dynamic>{'label': 'a1'},
        wait: true,
      );
      final f2 = port.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'index_job',
        scopeKey: 'scope:a',
        payload: const <String, dynamic>{'label': 'a2'},
        wait: true,
      );
      final f3 = port.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'index_job',
        scopeKey: 'scope:a',
        payload: const <String, dynamic>{'label': 'a3'},
        wait: true,
      );

      await firstStarted.future;
      expect(
        port.runningJobIdForScope(agentHomeDir: tempDir.path, scopeKey: 'scope:a'),
        isNotNull,
      );
      expect(port.runningJobIdsSnapshot(), hasLength(1));

      // Different scope runs concurrently without waiting for scope:a.
      final fb = port.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'index_job',
        scopeKey: 'scope:b',
        payload: const <String, dynamic>{'label': 'b1'},
        wait: true,
      );
      await secondScopeStarted.future.timeout(const Duration(seconds: 2));

      releaseFirst.complete();
      final results = await Future.wait<BackgroundJobRecord>(<Future<BackgroundJobRecord>>[f1, f2, f3, fb]);
      for (final rec in results) {
        expect(rec.status, BackgroundJobStatus.completed);
        expect(rec.serviceId, 'mock_worker');
        expect(rec.schemaVersion, BackgroundJobRecord.currentSchemaVersion);
      }

      expect(maxConcurrentScopeA, 1);
      final aEvents = executionOrder.where((e) => e.contains(':a')).toList();
      expect(
        aEvents,
        <String>['start:a1', 'end:a1', 'start:a2', 'end:a2', 'start:a3', 'end:a3'],
      );
      expect(persistedIds, hasLength(4));
      expect(port.runningJobIdsSnapshot(), isEmpty);
    });

    test('supports Clock DI idle timers (register, overwrite, cancel, fire, error isolation)', () async {
      final errors = <String>[];
      var now = DateTime.utc(2026, 12, 21, 9, 0, 0);
      final engine = BackgroundJobEngine(
        clock: () => now,
        onError: errors.add,
      );
      addTearDown(engine.dispose);
      final port = engine.scopeFor('timer_svc');

      var firedCount = 0;
      final firedCompleter = Completer<void>();

      port.scheduleIdleTimer(
        timerKey: 'k1',
        delay: const Duration(seconds: 10),
        metadata: const <String, dynamic>{'note': 'initial'},
        onElapsed: () async {
          firedCount += 1;
        },
      );
      expect(port.hasPendingIdleTimer('k1'), isTrue);
      expect(port.listIdleTimers().single.startedAtUtc, now);
      expect(
        port.listIdleTimers().single.dueAtUtc,
        now.add(const Duration(seconds: 10)),
      );

      // Overwrite with shorter timer that fires immediately.
      now = now.add(const Duration(seconds: 5));
      port.scheduleIdleTimer(
        timerKey: 'k1',
        delay: const Duration(milliseconds: 20),
        metadata: const <String, dynamic>{'note': 'updated'},
        onElapsed: () async {
          firedCount += 10;
          firedCompleter.complete();
        },
      );
      expect(port.listIdleTimers().single.metadata['note'], 'updated');

      // Cancelable timer never fires.
      var cancelledFired = false;
      port.scheduleIdleTimer(
        timerKey: 'k_cancel',
        delay: const Duration(milliseconds: 20),
        onElapsed: () async {
          cancelledFired = true;
        },
      );
      expect(port.cancelIdleTimer('k_cancel'), isTrue);
      expect(port.cancelIdleTimer('k_cancel'), isFalse);
      expect(port.hasPendingIdleTimer('k_cancel'), isFalse);

      // Throwing timer error is isolated to onError (stderr), never stdout/zone.
      final errorDone = Completer<void>();
      port.scheduleIdleTimer(
        timerKey: 'k_err',
        delay: const Duration(milliseconds: 20),
        onElapsed: () async {
          try {
            throw StateError('timer boom');
          } finally {
            errorDone.complete();
          }
        },
      );

      await firedCompleter.future.timeout(const Duration(seconds: 2));
      await errorDone.future.timeout(const Duration(seconds: 2));
      await port.drainTrackedTasks();

      expect(firedCount, 10);
      expect(cancelledFired, isFalse);
      expect(errors, hasLength(1));
      expect(errors.single, contains('timer boom'));
    });

    test('scoped dispose() interrupts running jobs and atomically reverts them to pending without affecting other services', () async {
      final engine = BackgroundJobEngine(onError: (_) {});
      addTearDown(engine.dispose);

      final portA = engine.scopeFor('svc_alpha');
      final portB = engine.scopeFor('svc_beta');

      final alphaStarted = Completer<String>();
      final alphaCancelled = Completer<void>();
      portA.registerHandler('long_job', (record, {required cancelToken}) async {
        alphaStarted.complete(record.jobId);
        await cancelToken.onCancel;
        alphaCancelled.complete();
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.cancelled);
      });
      portB.registerHandler('quick_job', (record, {required cancelToken}) async {
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });

      final alphaFuture = portA.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'long_job',
        scopeKey: 'item:1',
        wait: true,
      );
      final alphaJobId = await alphaStarted.future;

      await portA.dispose();
      // Idempotent second dispose.
      await portA.dispose();
      await alphaCancelled.future;

      final reverted = await alphaFuture;
      expect(reverted.status, BackgroundJobStatus.pending);

      final storedRes = await BackgroundJobStore(agentHomeDir: tempDir.path).load(alphaJobId);
      expect(storedRes.ok, isTrue);
      expect(storedRes.value!.status, BackgroundJobStatus.pending);

      // Disposing portA rejects new enqueues on portA...
      await expectLater(
        () => portA.enqueue(
          agentHomeDir: tempDir.path,
          jobType: 'long_job',
          scopeKey: 'item:2',
        ),
        throwsStateError,
      );

      // ...while portB and engine remain completely healthy!
      expect(engine.isDisposed, isFalse);
      expect(portB.isDisposed, isFalse);
      final betaDone = await portB.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'quick_job',
        scopeKey: 'item:1',
        wait: true,
      );
      expect(betaDone.status, BackgroundJobStatus.completed);
    });

    test('preserves unregistered service jobs byte-for-byte (including schema v1) and delegates recovery for registered services', () async {
      final store = BackgroundJobStore(agentHomeDir: tempDir.path);
      Directory(store.jobsDirPath).createSync(recursive: true);

      // Unregistered legacy v1 growth job written directly to disk.
      final legacyV1Path = store.jobFilePath('legacy_v1_growth_001');
      final legacyV1Content = '${const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'schemaVersion': 1,
        'jobId': 'legacy_v1_growth_001',
        'kind': 'retrospective',
        'status': 'running',
        'agentHomeDir': tempDir.path,
        'personaId': 'default',
        'originSessionId': 'sess_old',
        'originTurnRange': <int>[1, 2],
        'triggerReason': 'idle_after_task',
        'createdAtUtc': '2026-12-01T00:00:00.000Z',
        'updatedAtUtc': '2026-12-01T00:01:00.000Z',
        'recoveryAttempts': 0,
        'trajectory': <String, dynamic>{'outcome': 'succeeded'},
      })}\n';
      File(legacyV1Path).writeAsStringSync(legacyV1Content);

      // Unregistered v2 job owned by another unmounted service.
      final unmountedV2Path = store.jobFilePath('other_unmounted_002');
      final unmountedV2Record = BackgroundJobRecord(
        jobId: 'other_unmounted_002',
        serviceId: 'unmounted_svc',
        jobType: 'digest',
        scopeKey: 'global',
        status: BackgroundJobStatus.pending,
        agentHomeDir: tempDir.path,
        createdAtUtc: '2026-12-02T00:00:00.000Z',
        updatedAtUtc: '2026-12-02T00:00:00.000Z',
      );
      await store.save(unmountedV2Record);
      final unmountedV2Bytes = File(unmountedV2Path).readAsBytesSync();

      // Registered mock_worker jobs: one running (hook requeues), one over attempt limit (default finalizes failed), one pending.
      await store.save(
        BackgroundJobRecord(
          jobId: 'mw_running_requeue',
          serviceId: 'mock_worker',
          jobType: 'sync',
          scopeKey: 's:1',
          status: BackgroundJobStatus.running,
          agentHomeDir: tempDir.path,
          createdAtUtc: '2026-12-03T00:00:00.000Z',
          updatedAtUtc: '2026-12-03T00:00:00.000Z',
          recoveryAttempts: 0,
        ),
      );
      await store.save(
        BackgroundJobRecord(
          jobId: 'mw_running_exhausted',
          serviceId: 'mock_worker',
          jobType: 'sync_default',
          scopeKey: 's:2',
          status: BackgroundJobStatus.running,
          agentHomeDir: tempDir.path,
          createdAtUtc: '2026-12-03T00:01:00.000Z',
          updatedAtUtc: '2026-12-03T00:01:00.000Z',
          recoveryAttempts: 2,
        ),
      );
      await store.save(
        BackgroundJobRecord(
          jobId: 'mw_unregistered_type',
          serviceId: 'mock_worker',
          jobType: 'no_handler_yet',
          scopeKey: 's:3',
          status: BackgroundJobStatus.pending,
          agentHomeDir: tempDir.path,
          createdAtUtc: '2026-12-03T00:02:00.000Z',
          updatedAtUtc: '2026-12-03T00:02:00.000Z',
        ),
      );
      final noHandlerBytes =
          File(store.jobFilePath('mw_unregistered_type')).readAsBytesSync();

      final engine = BackgroundJobEngine(onError: (_) {});
      addTearDown(engine.dispose);
      final port = engine.scopeFor('mock_worker');
      final executed = <String>[];

      port.registerHandler('sync', (record, {required cancelToken}) async {
        executed.add(record.jobId);
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });
      port.registerHandler('sync_default', (record, {required cancelToken}) async {
        executed.add(record.jobId);
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });

      final engineDefault = BackgroundJobEngine(onError: (_) {});
      addTearDown(engineDefault.dispose);
      final portDefault = engineDefault.scopeFor('mock_worker');
      final defaultExecuted = <String>[];
      portDefault.registerHandler('sync', (record, {required cancelToken}) async {
        defaultExecuted.add(record.jobId);
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });
      portDefault.registerHandler('sync_default', (record, {required cancelToken}) async {
        defaultExecuted.add(record.jobId);
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });

      // Unregistered services must NOT block Bot Home detach!
      final engineOnlyUnmounted = BackgroundJobEngine(onError: (_) {});
      addTearDown(engineOnlyUnmounted.dispose);
      engineOnlyUnmounted.scopeFor('other_mounted');
      expect(await engineOnlyUnmounted.hasActiveJobsForAgentHome(tempDir.path), isFalse);

      // Registered service with pending/running jobs DOES block detach.
      expect(await engineDefault.hasActiveJobsForAgentHome(tempDir.path), isTrue);

      await engineDefault.recoverJobsForAgentHome(tempDir.path);
      await engineDefault.waitForIdle();

      expect(defaultExecuted, <String>['mw_running_requeue']);
      final exhausted = await store.load('mw_running_exhausted');
      expect(exhausted.value!.status, BackgroundJobStatus.failed);
      expect(exhausted.value!.result['errorMessage'], contains('maximum crash recovery attempts'));

      // Unregistered files remain byte-for-byte untouched!
      expect(File(legacyV1Path).readAsStringSync(), legacyV1Content);
      expect(File(unmountedV2Path).readAsBytesSync(), unmountedV2Bytes);
      expect(
        File(store.jobFilePath('mw_unregistered_type')).readAsBytesSync(),
        noHandlerBytes,
      );

      // Recovery hook delegation test.
      await store.save(
        BackgroundJobRecord(
          jobId: 'mw_hook_finalize',
          serviceId: 'mock_worker',
          jobType: 'sync',
          scopeKey: 's:hook',
          status: BackgroundJobStatus.running,
          agentHomeDir: tempDir.path,
          createdAtUtc: '2026-12-03T00:05:00.000Z',
          updatedAtUtc: '2026-12-03T00:05:00.000Z',
        ),
      );
      port.registerRecoveryHook((record) async {
        if (record.jobId == 'mw_hook_finalize') {
          return BackgroundJobRecoveryDecision.finalize(
            record.copyWith(
              status: BackgroundJobStatus.completed,
              result: const <String, dynamic>{'recoveredByHook': true},
            ),
          );
        }
        return const BackgroundJobRecoveryDecision.keepAsIs();
      });
      await engine.recoverJobsForAgentHome(tempDir.path, force: true);
      expect(executed, isEmpty);
      final hooked = await store.load('mw_hook_finalize');
      expect(hooked.value!.status, BackgroundJobStatus.completed);
      expect(hooked.value!.result['recoveredByHook'], isTrue);
    });

    test('handler exceptions mark job failed without stalling FIFO, and trackTask drains isolate per service vs cross-service', () async {
      final errors = <String>[];
      final engine = BackgroundJobEngine(onError: errors.add);
      addTearDown(engine.dispose);

      final portA = engine.scopeFor('svc_a');
      final portB = engine.scopeFor('svc_b');

      portA.registerHandler('flaky', (record, {required cancelToken}) async {
        if (record.payload['fail'] == true) {
          throw StateError('boom');
        }
        return BackgroundJobExecutionResult(status: BackgroundJobStatus.completed);
      });

      final r1 = await portA.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'flaky',
        scopeKey: 'k',
        payload: const <String, dynamic>{'fail': true},
        wait: true,
      );
      final r2 = await portA.enqueue(
        agentHomeDir: tempDir.path,
        jobType: 'flaky',
        scopeKey: 'k',
        payload: const <String, dynamic>{'fail': false},
        wait: true,
      );
      expect(r1.status, BackgroundJobStatus.failed);
      expect(r1.result['errorMessage'], contains('boom'));
      expect(r2.status, BackgroundJobStatus.completed);
      expect(errors, isNotEmpty);

      // Service-scoped drain vs read-only cross-service drainAllTrackedTasks.
      final taskADone = Completer<void>();
      final taskBDone = Completer<void>();
      var aFinished = false;
      var bFinished = false;

      portA.trackTask(taskADone.future.then((_) => aFinished = true));
      portB.trackTask(taskBDone.future.then((_) => bFinished = true));

      taskADone.complete();
      await portA.drainTrackedTasks();
      expect(aFinished, isTrue);
      expect(bFinished, isFalse);

      final allDrainFuture = portA.drainAllTrackedTasks();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bFinished, isFalse);
      taskBDone.complete();
      await allDrainFuture;
      expect(bFinished, isTrue);

      // Status counts & listJobs filter strictly by serviceId.
      expect(await portA.listJobs(tempDir.path), hasLength(2));
      expect(await portB.listJobs(tempDir.path), isEmpty);
      expect(
        await engine.statusCountsForAgentHome(tempDir.path, serviceId: 'svc_a'),
        <String, int>{'pending': 0, 'running': 0, 'conflictPending': 0},
      );
    });
  });
}
