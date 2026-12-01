import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('BackgroundJobStore atomic JSON persistence [D-808]', () {
    late Directory tempRoot;
    late BackgroundJobStore store;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_jobs_');
      store = BackgroundJobStore(agentHomeDir: tempRoot.path);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('saves, loads, lists chronologically, filters, and deletes records atomically',
        () async {
      final job1 = BackgroundJobRecord(
        jobId: '20261129T070512Z_0001_a4c8',
        kind: BackgroundJobKind.retrospective,
        status: BackgroundJobStatus.pending,
        agentHomeDir: tempRoot.path,
        personaId: 'reviewer',
        originSessionId: 'sess_01',
        originTurnRange: const <int>[1, 3],
        triggerReason: 'idle_after_task',
        createdAtUtc: '2026-11-29T07:05:12.104Z',
        updatedAtUtc: '2026-11-29T07:05:12.104Z',
        trajectory: const <String, dynamic>{'goal': 'Fix bug'},
      );
      final job2 = BackgroundJobRecord(
        jobId: '20261129T070600Z_0002_b9d1',
        kind: BackgroundJobKind.memoryConsolidate,
        status: BackgroundJobStatus.conflictPending,
        agentHomeDir: tempRoot.path,
        personaId: 'default',
        originSessionId: 'sess_02',
        originTurnRange: const <int>[1, 5],
        triggerReason: 'manual_reflect',
        createdAtUtc: '2026-11-29T07:06:00.000Z',
        updatedAtUtc: '2026-11-29T07:06:10.000Z',
        recoveryAttempts: 1,
        result: BackgroundJobResult(
          conflictedChangeId: 'kpqvunts1234',
          conflictedFiles: const <String>['skills/foo/SKILL.md'],
          errorMessage: 'CONFLICT_PENDING',
        ),
      );

      await store.save(job2);
      await store.save(job1);

      final loaded1 = await store.load(job1.jobId);
      expect(loaded1.ok, isTrue);
      expect(loaded1.value!.personaId, equals('reviewer'));
      expect(loaded1.value!.originTurnRange, equals(<int>[1, 3]));

      final all = await store.listAll();
      expect(all.map((j) => j.jobId), equals(<String>[job1.jobId, job2.jobId]));

      final conflicts =
          await store.listAll(status: BackgroundJobStatus.conflictPending);
      expect(conflicts.length, equals(1));
      expect(conflicts.first.result.conflictedChangeId, equals('kpqvunts1234'));

      final deleted = await store.delete(job1.jobId);
      expect(deleted, isTrue);
      final afterDelete = await store.load(job1.jobId);
      expect(afterDelete.ok, isFalse);
      expect(afterDelete.error?.code, equals(SyscallErrorCode.enoent));
    });

    test('reports corrupted job JSON without crashing', () async {
      final dir = Directory(store.jobsDirPath)..createSync(recursive: true);
      File(p.join(dir.path, 'job_broken_1.json'))
          .writeAsStringSync('{not valid json');

      final loadRes = await store.load('broken_1');
      expect(loadRes.ok, isFalse);
      expect(loadRes.error?.code, equals(SyscallErrorCode.eio));
      expect(loadRes.error?.reason, equals('CORRUPTED_JOB_RECORD'));

      final corruptedPaths = <String>[];
      final list = await store.listAll(
        onCorruptedFile: (path, _) => corruptedPaths.add(path),
      );
      expect(list, isEmpty);
      expect(corruptedPaths.length, equals(1));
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

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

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
