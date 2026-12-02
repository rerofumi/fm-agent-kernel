import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

import 'support/kernel_test_support.dart';

void main() {
  group('CapRight.skillGrow least-privilege boundary ([D-810], REQ-07)', () {
    test('skillGrow is forbidden in all child profiles and omitted from all standard LeadAgent CSpaces',
        () {
      expect(
        CapabilityTable.stage2ForbiddenChildRights,
        contains(CapRight.skillGrow),
      );
      expect(
        CapabilityTable.stage3ForbiddenChildRights,
        contains(CapRight.skillGrow),
      );

      expect(
        CapabilityTable.stage1LeadAgent().hasAnyRight(CapRight.skillGrow),
        isFalse,
      );
      expect(
        CapabilityTable.stage2LeadAgent().hasAnyRight(CapRight.skillGrow),
        isFalse,
      );
      expect(
        CapabilityTable.stage3LeadAgent().hasAnyRight(CapRight.skillGrow),
        isFalse,
      );

      for (final profile in ProcessProfileId.values) {
        expect(profile.defaultRights, isNot(contains(CapRight.skillGrow)));
        expect(profile.optInRights, isNot(contains(CapRight.skillGrow)));
        expect(profile.maxAllowedRights, isNot(contains(CapRight.skillGrow)));
      }

      // Even a retrospective parent holding CapRight.skillGrow cannot delegate it to any child.
      final retroParent = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_retro'),
            resourceScope: '/workspace',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.writeCow,
              CapRight.exec,
              CapRight.vcsRead,
              CapRight.llmInfer,
              CapRight.memManage,
              CapRight.ipc,
              CapRight.skillGrow,
            },
          ),
        ],
      );

      final directChild = retroParent.deriveForChild(
        requestedRights: const <CapRight>{CapRight.read, CapRight.skillGrow},
      );
      expect(directChild.ok, isFalse);
      expect(directChild.error!.code, SyscallErrorCode.eperm);
      expect(directChild.error!.reason, 'STAGE2_READONLY_CHILD_LOCK');

      final workerChild = retroParent.deriveForProfile(
        ProcessProfileId.workspaceWorker,
        requestedRights: const <CapRight>{CapRight.read, CapRight.skillGrow},
      );
      expect(workerChild.ok, isFalse);
      expect(workerChild.error!.code, SyscallErrorCode.eperm);
      expect(workerChild.error!.reason, 'STAGE3_FORBIDDEN_CHILD_RIGHT');
    });
  });

  group('SkillManifest snapshot ([D-806], REQ-04)', () {
    test('SkillRegistry.withLiveLearnedSkill overlays without mutating original registry',
        () {
      const original = SkillRegistry.empty();
      final learned = SkillManifest(
        name: 'new-learned',
        description: 'Learned after retro',
        virtualPath: '/skills/new-learned/SKILL.md',
        hostFilePath: '/bot/skills/new-learned/SKILL.md',
        hostDirectoryPath: '/bot/skills/new-learned',
        sourceRootPath: '/bot/skills',
        maturity: SkillMaturity.tentative,
        scope: SkillScope.persona,
        version: 1,
        snapshotContent: '# Body',
        snapshotSha256: 'abc123',
      );

      final updated = original.withLiveLearnedSkill(learned);
      expect(original.isEmpty, isTrue);
      expect(updated.lookup('NEW-LEARNED')?.snapshotContent, '# Body');
      expect(updated.lookup('new-learned')?.toSummaryJson()['maturity'], 'tentative');
    });
  });

  group('ExecutionPriority ([D-816])', () {
    test('ExecutionPriority ordering and tryParse', () {
      expect(
        ExecutionPriority.high.compareTo(ExecutionPriority.normal),
        greaterThan(0),
      );
      expect(
        ExecutionPriority.normal.compareTo(ExecutionPriority.low),
        greaterThan(0),
      );
      expect(ExecutionPriority.tryParse('HIGH'), ExecutionPriority.high);
      expect(ExecutionPriority.tryParse('normal'), ExecutionPriority.normal);
      expect(ExecutionPriority.tryParse('low'), ExecutionPriority.low);
      expect(ExecutionPriority.tryParse('invalid'), isNull);
    });
  });

  group('Persistent Suspend/Resume round-trip & AuditLogger attribution ([D-803], [D-805], [D-816], [D-817], REQ-12)',
      () {
    test('CanonicalTurn (all 4 subclasses), PageTable (Clean + Swapped Dirty + Summary), QuotaConsumption, JjTxContext, and SyscallGate counters round-trip',
        () async {
      final tempDir = createTempTestDir('fm_kernel_resume_');

      // 1. VirtualContextMemory with all 4 CanonicalTurn subclasses & PageTable entries
      final initialPinned = PinnedSystemInstruction(
        instruction: 'Generation 1 instruction',
        tools: <SyscallToolSchema>[],
      );
      final memory = VirtualContextMemory(
        sessionId: 'sess_resume_01',
        systemInstruction: initialPinned,
      );

      // Update Segment 0 at generation boundary
      memory.recordActualPromptTokensAnchor(
        model: const ModelIdentifier(
          provider: LlmProviderId.localOllama,
          modelName: 'gemma4:12b',
        ),
        actualPromptTokens: 500,
      );
      memory.updateSystemInstructionAtGenerationBoundary(
        PinnedSystemInstruction(
          instruction: 'Generation 2 instruction with updated persona context',
          tools: <SyscallToolSchema>[],
        ),
      );
      expect(memory.lastActualPromptTokens, isNull);
      expect(
        memory.systemSegment.pinned.instruction,
        'Generation 2 instruction with updated persona context',
      );

      // Populate turns: User, Assistant (+thoughtText, rawReasoningDetails, toolCalls), Clean ToolResult, SummaryTurn
      memory.appendUserTurn('Inspect README.md');
      memory.appendAssistantTurn(
        CanonicalAssistantTurn(
          originProvider: 'openrouter',
          originModel: 'anthropic/claude-sonnet-4',
          content: 'Reading README',
          thoughtText: 'Need to read file first',
          rawReasoningDetails: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'reasoning.text',
              'signature': 'sig_opaque_sk-1234567890abcdef1234',
            },
          ],
          toolCalls: <CanonicalToolCall>[
            CanonicalToolCall(
              canonicalCallId: 'sc_0001',
              name: 'sys_read_lines',
              arguments: const <String, dynamic>{'path': '/workspace/README.md'},
            ),
          ],
        ),
      );
      final cleanPage = memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'sc_0001',
          toolName: 'sys_read_lines',
          content: '[PageOut pg_0003: /workspace/README.md]',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/README.md'},
          virtualPath: '/workspace/README.md',
          startLine: 1,
          endLine: 50,
          readSha256: 'deadbeef' * 8,
          readModifiedUtc: DateTime.utc(2026, 11, 29, 8, 0, 0),
          readByteLength: 1024,
        ),
      );
      cleanPage.resident = false;
      cleanPage.freshness = PageFreshnessStatus.stale;

      // Append a second turn group and collapse it via Dirty Swap -> CanonicalSummaryTurn + DirtySwapMeta
      memory.appendUserTurn('Second turn to swap');
      memory.appendAssistantTurn(
        CanonicalAssistantTurn(
          originProvider: 'openrouter',
          originModel: 'anthropic/claude-sonnet-4',
          content: 'Done second turn',
        ),
      );
      final swapBatchId = memory.pageTable.allocateNextSwapBatchId();
      final summaryPageId = memory.pageTable.allocateNextPageId();
      memory.historySegment.replaceTurnRangeWithSummary(
        3,
        4,
        CanonicalSummaryTurn(
          summaryPageId: summaryPageId,
          swapBatchId: swapBatchId,
          text: '[SummaryPage $summaryPageId | swap=$swapBatchId]',
        ),
      );
      memory.pageTable.applyDirtySwapSummary(
        startTurnIndex: 3,
        endTurnIndexInclusive: 4,
        currentTurn: memory.currentTurnNumber,
        swapBatchId: swapBatchId,
        summaryPageId: summaryPageId,
        pid: 1,
        summaryEstimatedTokens: 42,
      );

      // Serialize turns + PageTable snapshot through real JSON encode/decode
      final serializedTurns = jsonDecode(
        jsonEncode(
          memory.historySegment.turns.map((t) => t.toJson()).toList(),
        ),
      ) as List<dynamic>;
      final serializedPageTable = jsonDecode(
        jsonEncode(memory.pageTable.toSnapshotJson()),
      ) as Map<String, dynamic>;

      // Restore into a fresh VirtualContextMemory
      final restoredMemory = VirtualContextMemory(
        sessionId: 'sess_resume_01',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'Restored Gen 2',
          tools: <SyscallToolSchema>[],
        ),
      );
      final restoredTurns = serializedTurns
          .map((e) => CanonicalTurn.fromJson(e as Map<String, dynamic>))
          .toList();
      final restoredPages = (serializedPageTable['pages'] as List<dynamic>)
          .map((e) => ContextPage.fromJson(e as Map<String, dynamic>))
          .toList();

      restoredMemory.restoreFromSnapshot(
        currentTurnNumber: memory.currentTurnNumber,
        turns: restoredTurns,
        historyPages: restoredPages,
        nextHistorySeq: serializedPageTable['nextHistorySeq'] as int,
        nextSwapSeq: serializedPageTable['nextSwapSeq'] as int,
        swappedDirtyPagesTotal:
            serializedPageTable['swappedDirtyPagesTotal'] as int,
      );

      expect(restoredMemory.currentTurnNumber, memory.currentTurnNumber);
      expect(restoredMemory.historySegment.turns, hasLength(4));
      expect(restoredMemory.historySegment.turns[0], isA<CanonicalUserTurn>());
      final restoredAssistant =
          restoredMemory.historySegment.turns[1] as CanonicalAssistantTurn;
      expect(restoredAssistant.thoughtText, 'Need to read file first');
      expect(restoredAssistant.toolCalls.single.canonicalCallId, 'sc_0001');
      expect(
        (restoredAssistant.rawReasoningDetails as List<dynamic>).single['signature'],
        'sig_opaque_sk-1234567890abcdef1234',
      );
      expect(
        restoredMemory.historySegment.turns[2],
        isA<CanonicalToolResultTurn>(),
      );
      final restoredSummary =
          restoredMemory.historySegment.turns[3] as CanonicalSummaryTurn;
      expect(restoredSummary.summaryPageId, summaryPageId);
      expect(restoredSummary.swapBatchId, swapBatchId);

      // Verify pg_0000 preserved, Evicted Clean Page meta preserved, Swapped Dirty Page preserved
      expect(restoredMemory.pageTable.lookup('pg_0000'), isNotNull);
      final restoredClean = restoredMemory.pageTable.lookup(cleanPage.pageId)!;
      expect(restoredClean.resident, isFalse);
      expect(restoredClean.freshness, PageFreshnessStatus.stale);
      expect(restoredClean.cleanSource!.readSha256, 'deadbeef' * 8);
      expect(restoredClean.cleanSource!.virtualPath, '/workspace/README.md');

      final restoredSummaryPage =
          restoredMemory.pageTable.lookup(summaryPageId)!;
      expect(restoredSummaryPage.swapMeta!.swapBatchId, swapBatchId);
      expect(restoredSummaryPage.historyTurnIndex, 3);
      expect(
        restoredMemory.pageTable.swappedDirtyPagesTotal,
        memory.pageTable.swappedDirtyPagesTotal,
      );
      // Monotonic allocators continue strictly past previous IDs
      expect(restoredMemory.pageTable.allocateNextPageId(), 'pg_0007');
      expect(restoredMemory.pageTable.allocateNextSwapBatchId(), 'swap_0002');

      // 2. QuotaConsumption round-trip
      final quotaUsage = QuotaConsumption(
        syscallCountInTurn: 5,
        totalSyscallsExecuted: 12,
        totalTokensUsed: 4820,
        costMicroUsdUsed: 14500,
        activeChildProcesses: 1,
        donatedTokensOut: 1000,
        startedAtUtc: DateTime.utc(2026, 11, 29, 7, 0, 0),
      );
      final restoredQuota = QuotaConsumption.fromJson(quotaUsage.toJson());
      expect(restoredQuota.totalSyscallsExecuted, 12);
      expect(restoredQuota.totalTokensUsed, 4820);
      expect(restoredQuota.costMicroUsdUsed, 14500);
      expect(restoredQuota.startedAtUtc, DateTime.utc(2026, 11, 29, 7, 0, 0));
      expect(restoredQuota.syscallCountInTurn, 0);
      expect(restoredQuota.activeChildProcesses, 0);
      expect(restoredQuota.donatedTokensOut, 0);

      // 3. JjTxContext round-trip
      final jjTx = JjTxContext(
        anchorWorkingChangeId: 'anchor123456',
        pendingWorkerChangeIds: const <String>['wk1111111111'],
      )..enterActive(
          baseOpId: 'op_base_01',
          parentChangeId: 'parent_ch_01',
          workingChangeId: 'work_ch_01',
          currentOpId: 'op_curr_02',
        );
      final restoredJj = JjTxContext();
      restoredJj.restoreFromJson(jjTx.toJson());
      expect(restoredJj.state, TxState.active);
      expect(restoredJj.baseOpId, 'op_base_01');
      expect(restoredJj.parentChangeId, 'parent_ch_01');
      expect(restoredJj.workingChangeId, 'work_ch_01');
      expect(restoredJj.currentOpId, 'op_curr_02');
      expect(restoredJj.anchorWorkingChangeId, 'anchor123456');
      expect(restoredJj.pendingWorkerChangeIds, contains('wk1111111111'));
      expect(
        restoredJj.allowedCheckpointOpIds,
        containsAll(<String>['op_base_01', 'op_curr_02']),
      );

      // 4. SyscallGate seqCounter restore, ExecutionPriority propagation, and AuditLogger persona attribution
      final table = KernelProcessTable();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage2LeadAgent(),
        quota: ResourceQuota.stage2Default,
        namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
        memory: restoredMemory,
        executionPriority: ExecutionPriority.high,
      );
      table.registerProcess(pcb);

      final botSink = InMemoryAuditLogSink();
      final botAudit = AuditLogger(
        workspaceHostRoot: tempDir.path,
        sessionId: 'sess_bot_audit',
        personaId: 'reviewer',
        targetWorkspaceDir: '/repo/external',
        sink: botSink,
      );
      final gate = SyscallGate(
        processTable: table,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler(
            (_, _) async => const ApprovalDecision.allowOnce(),
          ),
        ),
        ioCapper: IoPayloadCapper(workspaceHostRoot: tempDir.path),
        auditLogger: botAudit,
      );
      gate.restoreSeqCounter(14);
      expect(gate.seqCounter, 14);

      ExecutionPriority? observedPriority;
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_test_ping',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (execCtx) async {
            observedPriority = execCtx.effectivePriority;
            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'seq': execCtx.syscallSeq},
            );
          },
        ),
      );

      final r1 = await gate.invoke(
        const SyscallContext(
          pid: 1,
          capHandle: CapHandle('cap_workspace_rw'),
          sessionId: 'sess_bot_audit',
        ),
        SyscallRequest(name: 'sys_test_ping'),
      );
      expect(r1.ok, isTrue);
      expect(r1.value!['seq'], 15);
      expect(observedPriority, ExecutionPriority.high);

      final r2 = await gate.invoke(
        const SyscallContext(
          pid: 1,
          capHandle: CapHandle('cap_workspace_rw'),
          sessionId: 'sess_bot_audit',
          executionPriority: ExecutionPriority.low,
        ),
        SyscallRequest(name: 'sys_test_ping'),
      );
      expect(r2.ok, isTrue);
      expect(r2.value!['seq'], 16);
      expect(observedPriority, ExecutionPriority.low);

      await botAudit.flush();
      final lines = botSink.syscallsLines
          .map((l) => jsonDecode(l) as Map<String, dynamic>)
          .toList();
      expect(lines.first['seq'], 15);
      expect(lines.first['personaId'], 'reviewer');
      expect(lines.first['targetWorkspaceDir'], '/repo/external');

      // Mode A AuditLogger omits personaId & targetWorkspaceDir
      final modeASink = InMemoryAuditLogSink();
      final modeAAudit = AuditLogger(
        workspaceHostRoot: tempDir.path,
        sessionId: 'sess_mode_a_audit',
        sink: modeASink,
      );
      await modeAAudit.logLlmIo(
        LlmIoAuditRecord(
          seq: 1,
          turnIndex: 1,
          timestamp: DateTime.utc(2026, 11, 29, 8, 0, 0),
          sessionId: 'sess_mode_a_audit',
          provider: 'local-ollama',
          model: 'gemma4:12b',
          ok: true,
          promptTokens: 100,
          completionTokens: 20,
          totalTokens: 120,
          durationMs: 50,
          toolCallsCount: 0,
        ),
      );
      await modeAAudit.flush();
      final modeALine = jsonDecode(
        modeASink.llmIoLines.single,
      ) as Map<String, dynamic>;
      expect(modeALine.containsKey('personaId'), isFalse);
      expect(modeALine.containsKey('targetWorkspaceDir'), isFalse);
    });
  });
}
