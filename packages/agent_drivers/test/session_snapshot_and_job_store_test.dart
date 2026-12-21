import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

void main() {
  group('BackgroundJobStore generic v2 & legacy v1 compatibility [D-808], [D-2501]',
      () {
    late Directory tempRoot;
    late BackgroundJobStore store;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_jobs_');
      store = BackgroundJobStore(agentHomeDir: tempRoot.path);
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
        'saves, loads, lists chronologically, filters by serviceId/scopeKey/status, ignores .tmp.*, and deletes records atomically',
        () async {
      final job1 = BackgroundJobRecord(
        jobId: '20261129T070512Z_0001_a4c8',
        serviceId: 'growth',
        jobType: 'retrospective',
        scopeKey: 'persona:reviewer',
        status: BackgroundJobStatus.pending,
        agentHomeDir: tempRoot.path,
        createdAtUtc: '2026-11-29T07:05:12.104Z',
        updatedAtUtc: '2026-11-29T07:05:12.104Z',
        payload: const <String, dynamic>{
          'personaId': 'reviewer',
          'originSessionId': 'sess_01',
          'originTurnRange': <int>[1, 3],
          'triggerReason': 'idle_after_task',
          'trajectory': <String, dynamic>{'goal': 'Fix bug'},
        },
      );
      final job2 = BackgroundJobRecord(
        jobId: '20261129T070600Z_0002_b9d1',
        serviceId: 'growth',
        jobType: 'memory_consolidate',
        scopeKey: 'persona:default',
        status: BackgroundJobStatus.conflictPending,
        agentHomeDir: tempRoot.path,
        createdAtUtc: '2026-11-29T07:06:00.000Z',
        updatedAtUtc: '2026-11-29T07:06:10.000Z',
        recoveryAttempts: 1,
        result: const <String, dynamic>{
          'conflictedChangeId': 'kpqvunts1234',
          'conflictedFiles': <String>['skills/foo/SKILL.md'],
          'errorMessage': 'CONFLICT_PENDING',
        },
      );
      final job3 = BackgroundJobRecord(
        jobId: '20261129T070700Z_0003_c1e2',
        serviceId: 'mock_worker',
        jobType: 'sync_index',
        scopeKey: 'repo:main',
        status: BackgroundJobStatus.pending,
        agentHomeDir: tempRoot.path,
        createdAtUtc: '2026-11-29T07:07:00.000Z',
        updatedAtUtc: '2026-11-29T07:07:00.000Z',
        payload: const <String, dynamic>{
          'nested': <String, dynamic>{
            'items': <dynamic>[1, 'two', true, null],
          },
        },
        result: const <String, dynamic>{'indexed': 42},
      );

      await store.save(job3);
      await store.save(job2);
      await store.save(job1);

      // Temporary atomic-write staging file must be ignored.
      File(p.join(store.jobsDirPath, 'job_temp.json.tmp.1234'))
          .writeAsStringSync('{partial');

      final rawJob1 =
          jsonDecode(File(store.jobFilePath(job1.jobId)).readAsStringSync())
              as Map<String, dynamic>;
      expect(rawJob1['schemaVersion'], equals(2));
      expect(rawJob1['serviceId'], equals('growth'));
      expect(rawJob1['jobType'], equals('retrospective'));
      expect(rawJob1['scopeKey'], equals('persona:reviewer'));

      final loaded1 = await store.load(job1.jobId);
      expect(loaded1.ok, isTrue);
      expect(loaded1.value!.schemaVersion, equals(2));
      expect(loaded1.value!.serviceId, equals('growth'));
      expect(loaded1.value!.jobType, equals('retrospective'));
      expect(loaded1.value!.scopeKey, equals('persona:reviewer'));
      expect(loaded1.value!.payload['originTurnRange'], equals(<int>[1, 3]));
      expect(
        (loaded1.value!.payload['trajectory'] as Map<String, dynamic>)['goal'],
        equals('Fix bug'),
      );

      // Chronological ordering across all services.
      final all = await store.listAll();
      expect(
        all.map((j) => j.jobId),
        equals(<String>[job1.jobId, job2.jobId, job3.jobId]),
      );

      // Service, scope, and status filters.
      final growthOnly = await store.listAll(serviceId: 'growth');
      expect(
        growthOnly.map((j) => j.jobId),
        equals(<String>[job1.jobId, job2.jobId]),
      );
      final mockOnly = await store.listAll(
        serviceId: 'mock_worker',
        scopeKey: 'repo:main',
      );
      expect(mockOnly.map((j) => j.jobId), equals(<String>[job3.jobId]));
      expect(mockOnly.first.result['indexed'], equals(42));

      final conflicts =
          await store.listAll(status: BackgroundJobStatus.conflictPending);
      expect(conflicts.length, equals(1));
      expect(
        conflicts.first.result['conflictedChangeId'],
        equals('kpqvunts1234'),
      );

      final deleted = await store.delete(job1.jobId);
      expect(deleted, isTrue);
      final afterDelete = await store.load(job1.jobId);
      expect(afterDelete.ok, isFalse);
      expect(afterDelete.error?.code, equals(SyscallErrorCode.enoent));
    });

    test(
        'loads legacy schemaVersion 1 records losslessly and upgrades to v2 on save',
        () async {
      final dir = Directory(store.jobsDirPath)..createSync(recursive: true);
      for (final kind in const <String>[
        'retrospective',
        'memory_consolidate',
        'telemetry_only',
      ]) {
        final jobId = 'legacy_$kind';
        final legacyJson = <String, dynamic>{
          'schemaVersion': 1,
          'jobId': jobId,
          'kind': kind,
          'status': 'conflict_pending',
          'agentHomeDir': tempRoot.path,
          'personaId': ' reviewer ',
          'originSessionId': 'sess_legacy',
          'originTurnRange': <int>[2, 6],
          'triggerReason': 'idle_after_task',
          'createdAtUtc': '2026-11-20T01:02:03.000Z',
          'updatedAtUtc': '2026-11-20T01:03:04.000Z',
          'recoveryAttempts': 1,
          'trajectory': <String, dynamic>{
            'goal': 'Legacy $kind',
            'nested': <String, dynamic>{'ok': true},
          },
          'result': <String, dynamic>{
            'action': 'conflict_pending',
            'mutatedSkills': <String>['skill-a'],
            'journalAppended': true,
            'conflictedChangeId': 'chg_legacy_1',
            'conflictedCommitId': 'cmt_legacy_1',
            'conflictedFiles': <String>['skills/skill-a/SKILL.md'],
            'customExtra': 'preserved',
          },
        };
        File(p.join(dir.path, 'job_$jobId.json'))
            .writeAsStringSync(jsonEncode(legacyJson));
      }

      final loadedAll = await store.listAll(serviceId: 'growth');
      expect(loadedAll.length, equals(3));
      for (final rec in loadedAll) {
        expect(rec.schemaVersion, equals(1));
        expect(rec.serviceId, equals('growth'));
        expect(rec.scopeKey, equals('persona:reviewer'));
        expect(rec.status, equals(BackgroundJobStatus.conflictPending));
        expect(rec.recoveryAttempts, equals(1));
        expect(rec.payload['personaId'], equals(' reviewer '));
        expect(rec.payload['originSessionId'], equals('sess_legacy'));
        expect(rec.payload['originTurnRange'], equals(<int>[2, 6]));
        expect(rec.payload['triggerReason'], equals('idle_after_task'));
        expect(rec.result['mutatedSkills'], equals(<String>['skill-a']));
        expect(rec.result['journalAppended'], isTrue);
        expect(rec.result['conflictedChangeId'], equals('chg_legacy_1'));
        expect(rec.result['conflictedCommitId'], equals('cmt_legacy_1'));
        expect(
          rec.result['conflictedFiles'],
          equals(<String>['skills/skill-a/SKILL.md']),
        );
        expect(rec.result['customExtra'], equals('preserved'));
      }
      expect(
        loadedAll.map((r) => r.jobType).toSet(),
        equals(<String>{
          'retrospective',
          'memory_consolidate',
          'telemetry_only',
        }),
      );

      // Saving an unchanged v1 record upgrades the on-disk file atomically to schemaVersion 2.
      final first = loadedAll.first;
      await store.save(first.copyWith(status: BackgroundJobStatus.completed));
      final persistedRaw =
          jsonDecode(File(store.jobFilePath(first.jobId)).readAsStringSync())
              as Map<String, dynamic>;
      expect(persistedRaw['schemaVersion'], equals(2));
      expect(persistedRaw['serviceId'], equals('growth'));
      expect(persistedRaw['jobType'], equals(first.jobType));
      expect(persistedRaw['status'], equals('completed'));
    });

    test('reports corrupted JSON, unknown schemaVersion, invalid v2 fields, and rejects non-JSON values',
        () async {
      final dir = Directory(store.jobsDirPath)..createSync(recursive: true);
      File(p.join(dir.path, 'job_broken_1.json'))
          .writeAsStringSync('{not valid json');
      File(p.join(dir.path, 'job_future_v99.json')).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'schemaVersion': 99,
          'jobId': 'future_v99',
        }),
      );
      File(p.join(dir.path, 'job_bad_v2.json')).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'schemaVersion': 2,
          'jobId': 'bad_v2',
          'serviceId': 'INVALID-UPPER',
          'jobType': 'sync',
          'scopeKey': 'repo:main',
          'status': 'pending',
          'agentHomeDir': tempRoot.path,
          'createdAtUtc': '2026-11-29T07:05:12.104Z',
          'updatedAtUtc': '2026-11-29T07:05:12.104Z',
        }),
      );

      final loadRes = await store.load('broken_1');
      expect(loadRes.ok, isFalse);
      expect(loadRes.error?.code, equals(SyscallErrorCode.eio));
      expect(loadRes.error?.reason, equals('CORRUPTED_JOB_RECORD'));

      final futureRes = await store.load('future_v99');
      expect(futureRes.ok, isFalse);
      expect(futureRes.error?.code, equals(SyscallErrorCode.eio));
      expect(futureRes.error?.reason, equals('CORRUPTED_JOB_RECORD'));

      final badV2Res = await store.load('bad_v2');
      expect(badV2Res.ok, isFalse);
      expect(badV2Res.error?.code, equals(SyscallErrorCode.eio));
      expect(badV2Res.error?.reason, equals('CORRUPTED_JOB_RECORD'));

      final corruptedPaths = <String>[];
      final list = await store.listAll(
        onCorruptedFile: (path, _) => corruptedPaths.add(path),
      );
      expect(list, isEmpty);
      expect(corruptedPaths.length, equals(3));

      expect(
        () => BackgroundJobRecord(
          jobId: 'bad_json_val',
          serviceId: 'mock_worker',
          jobType: 'sync',
          scopeKey: 'repo:main',
          status: BackgroundJobStatus.pending,
          agentHomeDir: tempRoot.path,
          createdAtUtc: '2026-11-29T07:05:12.104Z',
          updatedAtUtc: '2026-11-29T07:05:12.104Z',
          payload: <String, dynamic>{'nan': double.nan},
        ),
        throwsArgumentError,
      );
      expect(
        () => BackgroundJobRecord(
          jobId: 'bad_closure_val',
          serviceId: 'mock_worker',
          jobType: 'sync',
          scopeKey: 'repo:main',
          status: BackgroundJobStatus.pending,
          agentHomeDir: tempRoot.path,
          createdAtUtc: '2026-11-29T07:05:12.104Z',
          updatedAtUtc: '2026-11-29T07:05:12.104Z',
          result: <String, dynamic>{'fn': () => 1},
        ),
        throwsArgumentError,
      );
    });
  });

  group('SessionSnapshotStore JSONL & signature-preserving redaction [D-817]',
      () {
    late Directory tempRoot;
    late SessionSnapshotStore store;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_sessions_');
      store = SessionSnapshotStore(stateRootDir: tempRoot.path);
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
        'round-trips all 4 CanonicalTurn types, full PageTable, 7 counters, JjTxContext, QuotaConsumption, and preserves cryptographic signatures byte-for-byte while redacting plaintext secrets',
        () async {
      final redactor = SecretRedactor(
        initialSecrets: const <String>['SUPER_SECRET_TOKEN_999'],
      );

      // Base64-like signatures intentionally embedding `sk-...` (16+ chars) that naive redactJson would corrupt!
      const anthropicSig =
          'Eq0BCkYICxgCKkAsk-SignatureMustNotBeRedacted1234567890==';
      const geminiThoughtSig =
          'Cg0IARABGgkAsk-ThoughtSigPreserved9876543210ABCDEF==';
      const encryptedBlob =
          'gAAAAABm_sk-EncryptedBlobMustStayIntact112233445566==';

      final sessionKey = SessionKey(personaId: 'reviewer', contextId: 'card:01');
      final roots = ExecutionRoots(
        agentHomeDir: tempRoot.path,
        personaId: 'reviewer',
        personaDir: p.join(tempRoot.path, 'profiles', 'reviewer'),
        targetWorkspaceDir: p.join(tempRoot.path, 'ext_repo'),
        isTargetDerivedFromAgentHome: false,
      );

      final txContext = JjTxContext(
        state: TxState.active,
        baseOpId: '8f3a1111',
        parentChangeId: 'kpqvunts1234',
        workingChangeId: 'mzvwutvl5678',
        currentOpId: '9b1c2222',
        anchorWorkingChangeId: 'mzvwutvl5678',
        pendingWorkerChangeIds: const <String>['wrk_chg_1'],
        allowedCheckpointOpIds: const <String>['8f3a1111', '9b1c2222'],
      );

      final quotaUsage = QuotaConsumption(
        totalSyscallsExecuted: 12,
        totalTokensUsed: 4820,
        costMicroUsdUsed: 14500,
        startedAtUtc: DateTime.utc(2026, 11, 29, 7, 0, 0),
      );

      final header = SessionSnapshotHeader(
        savedAtUtc: '2026-11-29T07:30:00.120Z',
        sessionId: 'sess_resume_1',
        sessionUuid: '7c9e6679-7425-40de-944b-e07fc1f90ae7',
        sessionKey: sessionKey,
        modeId: 'code',
        executionRoots: roots,
        workspaceBinding: SessionWorkspaceBinding(
          jjWorkspaceName: 'default',
          jjWorkspaceRoot: p.join(tempRoot.path, 'ext_repo'),
        ),
        jjTxContext: txContext,
        counters: const SessionSnapshotCounters(
          leadTurnCounter: 2,
          canonicalCallSeq: 7,
          memoryCurrentTurnNumber: 6,
          pageNextHistorySeq: 8,
          pageNextSwapSeq: 2,
          swappedDirtyPagesTotal: 1,
          syscallGateSeqCounter: 14,
        ),
        modelState: const SessionModelState(
          sessionSelectedModel: 'openrouter/anthropic/claude-sonnet-4',
          cliExplicitModel: null,
        ),
        quotaUsage: quotaUsage,
        suspendState: SessionSuspendState(
          suspended: true,
          stopReasonDetail: StopReason.needsInput,
          pendingInput: PendingInputRequest(
            requestId: 'req_0004',
            question: 'Use 15m or 60m? Token sk-or-v1-shouldBeMasked123456',
            options: const <String>['15m', '60m'],
            contextSummary: 'Auth middleware with Bearer secret_bearer_xyz',
            targetActor: 'user',
            requestedAtUtc: '2026-11-29T07:30:00.000Z',
          ),
        ),
        pendingGrowthNotices: const <String>[
          '[Growth Notice] Learned skill foo (v1)',
        ],
      );

      final turns = <CanonicalTurn>[
        const CanonicalUserTurn(
          text: 'Please check key sk-proj-PlaintextSecret1234567890 and SUPER_SECRET_TOKEN_999',
        ),
        CanonicalAssistantTurn(
          originProvider: 'openrouter',
          originModel: 'anthropic/claude-sonnet-4',
          content: 'Checking with Bearer my_live_bearer_token',
          thoughtText: 'Internal thought containing sk-thought-Secret1234567890',
          rawReasoningDetails: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'reasoning.text',
              'text': 'Plaintext reasoning sk-or-v1-mustBeMasked999999',
              'signature': anthropicSig,
            },
            <String, dynamic>{
              'type': 'reasoning.encrypted',
              'data': encryptedBlob,
            },
            <String, dynamic>{
              'thoughtSignature': geminiThoughtSig,
              'thought_signature': geminiThoughtSig,
              'encrypted_content': encryptedBlob,
              'reasoning_content': 'Reasoning with SUPER_SECRET_TOKEN_999',
            },
          ],
          toolCalls: <CanonicalToolCall>[
            CanonicalToolCall(
              canonicalCallId: 'sc_0001',
              name: 'sys_read_lines',
              arguments: const <String, dynamic>{
                'path': '/workspace/app.dart',
                'authorization': 'Bearer secret_arg_token',
              },
            ),
          ],
        ),
        const CanonicalToolResultTurn(
          canonicalCallId: 'sc_0001',
          toolName: 'sys_read_lines',
          content: '[PageOut pg_0002: /workspace/app.dart sk-tool-Secret1234567890]',
          isError: false,
        ),
        const CanonicalSummaryTurn(
          summaryPageId: 'pg_0007',
          swapBatchId: 'swap_0001',
          text: 'Summary of earlier work mentioning sk-summary-Secret1234567890',
        ),
      ];

      final pages = <ContextPage>[
        ContextPage(
          pageId: 'pg_0002',
          kind: PageKind.fileView,
          segmentIndex: 1,
          historyTurnIndex: 2,
          createdAtTurn: 1,
          lastReferencedTurn: 3,
          dirty: false,
          resident: false,
          estimatedTokens: 30,
          originalTokens: 450,
          cleanSource: CleanPageSourceMeta(
            sourceKind: CleanSourceKind.workspaceFile,
            syscallName: 'sys_read_lines',
            replayArgs: const <String, dynamic>{
              'path': '/workspace/app.dart',
              'api_key': 'sk-replay-MustBeRedacted1234567890',
              'note': 'contains SUPER_SECRET_TOKEN_999',
            },
            virtualPath: '/workspace/app.dart',
            startLine: 1,
            endLine: 50,
            readSha256: 'abc123',
          ),
          freshness: PageFreshnessStatus.fresh,
        ),
        ContextPage(
          pageId: 'pg_0003',
          kind: PageKind.toolOutput,
          segmentIndex: 1,
          historyTurnIndex: null,
          createdAtTurn: 1,
          lastReferencedTurn: 1,
          dirty: true,
          resident: false,
          estimatedTokens: 0,
          originalTokens: 900,
          swapMeta: const DirtySwapMeta(
            swapBatchId: 'swap_0001',
            summaryPageId: 'pg_0007',
            pid: 1,
          ),
        ),
      ];

      final snapshot = SessionSnapshot(
        header: header,
        turns: turns,
        pages: pages,
      );

      final savedPath = await store.save(snapshot, redactor: redactor);
      expect(File(savedPath).existsSync(), isTrue);

      // Load by sessionId via index.json and by SessionKey.
      final byId = await store.loadBySessionId('sess_resume_1');
      expect(byId.ok, isTrue);
      final byKey = await store.loadBySessionKey(sessionKey);
      expect(byKey.ok, isTrue);

      final loaded = byId.value!;
      // Header, 7 counters, JjTxContext, QuotaConsumption
      expect(loaded.header.sessionId, equals('sess_resume_1'));
      expect(loaded.header.sessionUuid, equals(header.sessionUuid));
      expect(loaded.header.counters.leadTurnCounter, equals(2));
      expect(loaded.header.counters.canonicalCallSeq, equals(7));
      expect(loaded.header.counters.memoryCurrentTurnNumber, equals(6));
      expect(loaded.header.counters.pageNextHistorySeq, equals(8));
      expect(loaded.header.counters.pageNextSwapSeq, equals(2));
      expect(loaded.header.counters.swappedDirtyPagesTotal, equals(1));
      expect(loaded.header.counters.syscallGateSeqCounter, equals(14));
      expect(loaded.header.jjTxContext.state, equals(TxState.active));
      expect(loaded.header.jjTxContext.workingChangeId, equals('mzvwutvl5678'));
      expect(loaded.header.quotaUsage.totalSyscallsExecuted, equals(12));
      expect(loaded.header.quotaUsage.totalTokensUsed, equals(4820));
      expect(loaded.header.quotaUsage.costMicroUsdUsed, equals(14500));
      expect(loaded.header.suspendState.suspended, isTrue);
      expect(
        loaded.header.suspendState.pendingInput?.question,
        isNot(contains('sk-or-v1-shouldBeMasked123456')),
      );

      // All 4 CanonicalTurn subclasses round-tripped
      expect(loaded.turns.length, equals(4));
      final uTurn = loaded.turns[0] as CanonicalUserTurn;
      final aTurn = loaded.turns[1] as CanonicalAssistantTurn;
      final tTurn = loaded.turns[2] as CanonicalToolResultTurn;
      final sTurn = loaded.turns[3] as CanonicalSummaryTurn;

      // Plaintext secrets redacted
      expect(uTurn.text, isNot(contains('sk-proj-PlaintextSecret1234567890')));
      expect(uTurn.text, isNot(contains('SUPER_SECRET_TOKEN_999')));
      expect(aTurn.content, isNot(contains('my_live_bearer_token')));
      expect(aTurn.thoughtText, isNot(contains('sk-thought-Secret1234567890')));
      expect(
        aTurn.toolCalls.first.arguments['authorization'],
        equals('Bearer <REDACTED>'),
      );
      expect(tTurn.content, isNot(contains('sk-tool-Secret1234567890')));
      expect(sTurn.summaryPageId, equals('pg_0007'));
      expect(sTurn.swapBatchId, equals('swap_0001'));
      expect(sTurn.text, isNot(contains('sk-summary-Secret1234567890')));

      // Cryptographic signature & encrypted blob fields preserved BYTE-FOR-BYTE!
      final details = aTurn.rawReasoningDetails as List<dynamic>;
      final d0 = details[0] as Map<String, dynamic>;
      final d1 = details[1] as Map<String, dynamic>;
      final d2 = details[2] as Map<String, dynamic>;
      expect(d0['text'], isNot(contains('sk-or-v1-mustBeMasked999999')));
      expect(d0['signature'], equals(anthropicSig));
      expect(d1['data'], equals(encryptedBlob));
      expect(d2['thoughtSignature'], equals(geminiThoughtSig));
      expect(d2['thought_signature'], equals(geminiThoughtSig));
      expect(d2['encrypted_content'], equals(encryptedBlob));
      expect(d2['reasoning_content'], isNot(contains('SUPER_SECRET_TOKEN_999')));

      // PageTable entries & CleanPageSourceMeta.replayArgs redaction
      expect(loaded.pages.length, equals(2));
      final pClean = loaded.pages[0];
      expect(pClean.pageId, equals('pg_0002'));
      expect(pClean.resident, isFalse);
      expect(
        pClean.cleanSource!.replayArgs['api_key'],
        equals('<REDACTED>'),
      );
      expect(
        pClean.cleanSource!.replayArgs['note'],
        isNot(contains('SUPER_SECRET_TOKEN_999')),
      );
      final pSwap = loaded.pages[1];
      expect(pSwap.pageId, equals('pg_0003'));
      expect(pSwap.historyTurnIndex, isNull);
      expect(pSwap.swapMeta?.swapBatchId, equals('swap_0001'));

      // Verify VirtualContextMemory.restoreFromSnapshot accepts loaded snapshot cleanly
      final restoredMem = VirtualContextMemory(
        sessionId: loaded.header.sessionId,
        systemInstruction: PinnedSystemInstruction(
          instruction: 'sys',
          tools: const <SyscallToolSchema>[],
        ),
      );
      restoredMem.restoreFromSnapshot(
        currentTurnNumber: loaded.header.counters.memoryCurrentTurnNumber,
        turns: loaded.turns,
        historyPages: loaded.pages,
        nextHistorySeq: loaded.header.counters.pageNextHistorySeq,
        nextSwapSeq: loaded.header.counters.pageNextSwapSeq,
        swappedDirtyPagesTotal: loaded.header.counters.swappedDirtyPagesTotal,
      );
      expect(restoredMem.currentTurnNumber, equals(6));
      expect(restoredMem.historySegment.turns.length, equals(4));
      expect(restoredMem.pageTable.lookup('pg_0002')?.resident, isFalse);
      expect(restoredMem.pageTable.lookup('pg_0003')?.swapMeta?.swapBatchId,
          equals('swap_0001'));
    });

    test('returns structured ENOENT for missing and EIO for corrupted JSONL snapshots',
        () async {
      final missing = await store.loadBySessionId('does_not_exist');
      expect(missing.ok, isFalse);
      expect(missing.error?.code, equals(SyscallErrorCode.enoent));
      expect(missing.error?.reason, equals('SESSION_SNAPSHOT_NOT_FOUND'));

      final dir = Directory(store.sessionsDirPath)..createSync(recursive: true);
      final brokenFile = File(p.join(dir.path, 'corrupted_stem.jsonl'));
      brokenFile.writeAsStringSync('{"recordType":"turn","turnType":"user"}\n');
      final nonHeader = await store.loadByStem('corrupted_stem');
      expect(nonHeader.ok, isFalse);
      expect(nonHeader.error?.code, equals(SyscallErrorCode.eio));
      expect(nonHeader.error?.reason, equals('CORRUPTED_SESSION_SNAPSHOT'));

      brokenFile.writeAsStringSync('{invalid json line\n');
      final badJson = await store.loadByStem('corrupted_stem');
      expect(badJson.ok, isFalse);
      expect(badJson.error?.code, equals(SyscallErrorCode.eio));
      expect(badJson.error?.reason, equals('CORRUPTED_SESSION_SNAPSHOT'));
    });

    test('SessionModelState round-trips reasoning effort, omits null keys, and restores legacy/corrupted safely [D-1006]', () {
      expect(SessionSnapshotHeader.currentSchemaVersion, equals(1));

      // Non-null round-trip
      const populated = SessionModelState(
        sessionSelectedModel: 'openai/gpt-5.4',
        cliExplicitModel: 'local-ollama/gemma4:12b',
        sessionSelectedReasoningEffort: 'high',
        cliExplicitReasoningEffort: 'low',
      );
      final json = populated.toJson();
      expect(json['sessionSelectedReasoningEffort'], equals('high'));
      expect(json['cliExplicitReasoningEffort'], equals('low'));

      final restored = SessionModelState.fromJson(json);
      expect(restored.sessionSelectedReasoningEffort, equals('high'));
      expect(restored.cliExplicitReasoningEffort, equals('low'));

      // Null omits reasoning effort keys (B-01)
      const empty = SessionModelState(sessionSelectedModel: 'openai/gpt-5.4');
      final emptyJson = empty.toJson();
      expect(emptyJson.containsKey('sessionSelectedReasoningEffort'), isFalse);
      expect(emptyJson.containsKey('cliExplicitReasoningEffort'), isFalse);

      // Legacy schemaVersion: 1 JSON missing keys -> null without error
      final legacy = SessionModelState.fromJson(const <String, dynamic>{
        'sessionSelectedModel': 'openai/gpt-5.4',
        'cliExplicitModel': null,
      });
      expect(legacy.sessionSelectedReasoningEffort, isNull);
      expect(legacy.cliExplicitReasoningEffort, isNull);

      // Corrupted / unknown / uppercase normalization without crashing startup
      final normalized = SessionModelState.fromJson(const <String, dynamic>{
        'sessionSelectedReasoningEffort': '  XHIGH ',
        'cliExplicitReasoningEffort': 'unknown_level',
      });
      expect(normalized.sessionSelectedReasoningEffort, equals('xhigh'));
      expect(normalized.cliExplicitReasoningEffort, isNull);

      final wrongType = SessionModelState.fromJson(const <String, dynamic>{
        'sessionSelectedReasoningEffort': 42,
        'cliExplicitReasoningEffort': true,
      });
      expect(wrongType.sessionSelectedReasoningEffort, isNull);
      expect(wrongType.cliExplicitReasoningEffort, isNull);
    });
  });
}
