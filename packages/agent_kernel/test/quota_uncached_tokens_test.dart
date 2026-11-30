import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('ProcessControlBlock.updateQuota & uncachedPromptTokens conservation ([D-907], [D-908], TA-P4-04)',
      () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_quota_uncached_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    ProcessControlBlock buildPcb(Pid pid, {required ResourceQuota quota}) {
      return ProcessControlBlock(
        pid: pid,
        parentPid: pid == 1 ? null : 1,
        name: 'proc-$pid',
        ring: pid == 1 ? ProtectionRing.ring2 : ProtectionRing.ring3,
        state: ProcessState.running,
        cspace: CapabilityTable.stage2LeadAgent(),
        quota: quota,
        namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_quota',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'system',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
    }

    test('ProcessControlBlock.updateQuota dynamically updates and restores effective quota ceiling',
        () {
      const baseQuota = ResourceQuota(
        maxChildProcesses: 4,
        maxTotalTokens: 100000,
        maxUncachedPromptTokens: 50000,
      );
      final pcb = buildPcb(1, quota: baseQuota);
      expect(pcb.quota.maxUncachedPromptTokens, equals(50000));

      pcb.quotaUsage.recordUsage(tokens: 2000, uncachedPromptTokens: 800);
      expect(pcb.quotaUsage.checkBeforeSyscall(pcb.quota), isNull);

      // Inject tight per-run CardBudget ceiling: beforeUncached (800) + remaining (700) = 1500
      const runCeiling = ResourceQuota(
        maxChildProcesses: 4,
        maxTotalTokens: 10000,
        maxUncachedPromptTokens: 1500,
      );
      pcb.updateQuota(runCeiling);
      expect(pcb.quota.maxUncachedPromptTokens, equals(1500));
      expect(pcb.quotaUsage.availableUncachedPromptTokens(pcb.quota), equals(700));

      // Spending 700 more uncached hits 1500 -> EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED
      pcb.quotaUsage.recordUsage(tokens: 1000, uncachedPromptTokens: 700);
      final exceeded = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
      expect(exceeded, isNotNull);
      expect(exceeded!.code, equals(SyscallErrorCode.edquot));
      expect(exceeded.reason, equals('UNCACHED_TOKEN_QUOTA_EXCEEDED'));
      expect(exceeded.recoverable, isFalse);

      // Restoring baseQuota returns to session baseline without losing cumulative usage
      pcb.updateQuota(baseQuota);
      expect(pcb.quotaUsage.uncachedPromptTokensUsed, equals(1500));
      expect(pcb.quotaUsage.checkBeforeSyscall(pcb.quota), isNull);
    });

    test('QuotaConsumption tracks uncachedPromptTokens, clamps negative inputs, and round-trips JSON snapshots',
        () {
      const quota = ResourceQuota(
        maxTotalTokens: 20000,
        maxUncachedPromptTokens: 1500,
      );
      final usage = QuotaConsumption();
      expect(usage.availableUncachedPromptTokens(quota), equals(1500));
      expect(
        usage.availableUncachedPromptTokens(const ResourceQuota()),
        isNull,
      );

      // Step 1: 800 uncached prompt tokens
      usage.recordUsage(tokens: 2500, uncachedPromptTokens: 800, costMicroUsd: 3000);
      expect(usage.uncachedPromptTokensUsed, equals(800));
      expect(usage.availableUncachedPromptTokens(quota), equals(700));
      expect(usage.checkBeforeSyscall(quota), isNull);

      // Negative uncached input (e.g. abnormal cached > prompt) clamped to 0
      usage.recordUsage(tokens: 500, uncachedPromptTokens: -1000, costMicroUsd: 100);
      expect(usage.uncachedPromptTokensUsed, equals(800));

      // Snapshot JSON round-trip preserves uncachedPromptTokensUsed and resets donatedUncachedPromptTokensOut
      usage.donatedUncachedPromptTokensOut = 300;
      final serialized = jsonDecode(jsonEncode(usage.toJson())) as Map<String, dynamic>;
      expect(serialized['uncachedPromptTokensUsed'], equals(800));

      final restored = QuotaConsumption.fromJson(serialized);
      expect(restored.totalTokensUsed, equals(3000));
      expect(restored.uncachedPromptTokensUsed, equals(800));
      expect(restored.costMicroUsdUsed, equals(3100));
      expect(restored.donatedUncachedPromptTokensOut, equals(0));

      // Legacy snapshot without uncachedPromptTokensUsed defaults cleanly to 0
      final legacyRestored = QuotaConsumption.fromJson(<String, dynamic>{
        'totalSyscallsExecuted': 4,
        'totalTokensUsed': 1000,
        'costMicroUsdUsed': 500,
      });
      expect(legacyRestored.uncachedPromptTokensUsed, equals(0));

      // Negative uncachedPromptTokensUsed in corrupt JSON throws FormatException
      expect(
        () => QuotaConsumption.fromJson(<String, dynamic>{
          'uncachedPromptTokensUsed': -5,
        }),
        throwsFormatException,
      );
    });

    test('QuotaLedger preserves exact parent-child uncachedPromptTokens conservation law (TA-P4-04)',
        () {
      final ledger = QuotaLedger();
      final parent = buildPcb(
        1,
        quota: const ResourceQuota(
          maxChildProcesses: 4,
          maxTotalTokens: 10000,
          maxUncachedPromptTokens: 2000,
          maxCostMicroUsd: 10000,
        ),
      );

      // Parent initially spends 200 uncached (available = 1800)
      parent.quotaUsage.recordUsage(
        tokens: 500,
        uncachedPromptTokens: 200,
        costMicroUsd: 500,
      );
      final parentUncachedBeforeChildren =
          parent.quotaUsage.uncachedPromptTokensUsed;
      expect(parent.quotaUsage.availableUncachedPromptTokens(parent.quota), equals(1800));

      // Invalid requestedUncachedPromptTokens <= 0 rejected with EINVAL
      final invalidArg = ledger.donateToChild(
        parent: parent,
        childPid: 99,
        requestedUncachedPromptTokens: 0,
      );
      expect(invalidArg.ok, isFalse);
      expect(invalidArg.error!.code, equals(SyscallErrorCode.einval));
      expect(invalidArg.error!.reason, equals('INVALID_QUOTA_ARG'));

      // Child 2 requests 1200 total tokens -> min(1200, 1800) = 1200 uncached donated
      final d2 = ledger.donateToChild(
        parent: parent,
        childPid: 2,
        requestedTokens: 1200,
        requestedCostMicroUsd: 2000,
      );
      expect(d2.ok, isTrue);
      expect(d2.value!.donatedUncachedPromptTokens, equals(1200));
      expect(d2.value!.childQuota.maxUncachedPromptTokens, equals(1200));
      expect(d2.value!.toJson()['donatedUncachedPromptTokens'], equals(1200));
      expect(d2.value!.toJson()['maxUncachedPromptTokens'], equals(1200));
      expect(parent.quotaUsage.donatedUncachedPromptTokensOut, equals(1200));
      expect(parent.quotaUsage.availableUncachedPromptTokens(parent.quota), equals(600));

      // Child 3 requests 1500 total tokens (> remaining 600 uncached) -> clamped to min(1500, 600) = 600 uncached!
      final d3 = ledger.donateToChild(
        parent: parent,
        childPid: 3,
        requestedTokens: 1500,
        requestedCostMicroUsd: 2000,
      );
      expect(d3.ok, isTrue);
      expect(d3.value!.donatedUncachedPromptTokens, equals(600));
      expect(d3.value!.childQuota.maxUncachedPromptTokens, equals(600));
      expect(parent.quotaUsage.donatedUncachedPromptTokensOut, equals(1800));
      expect(parent.quotaUsage.availableUncachedPromptTokens(parent.quota), equals(0));

      // Parent's own syscall check now blocked because committed (200 + 1800) == 2000
      final parentBlocked = parent.quotaUsage.checkBeforeSyscall(parent.quota);
      expect(parentBlocked, isNotNull);
      expect(parentBlocked!.code, equals(SyscallErrorCode.edquot));
      expect(parentBlocked.reason, equals('UNCACHED_TOKEN_QUOTA_EXCEEDED'));

      // Child 4 spawn rejected with EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED without mutating parent
      final d4Fail = ledger.donateToChild(
        parent: parent,
        childPid: 4,
        requestedTokens: 500,
      );
      expect(d4Fail.ok, isFalse);
      expect(d4Fail.error!.code, equals(SyscallErrorCode.edquot));
      expect(d4Fail.error!.reason, equals('UNCACHED_TOKEN_QUOTA_EXCEEDED'));
      expect(parent.quotaUsage.activeChildProcesses, equals(2));
      expect(parent.quotaUsage.donatedUncachedPromptTokensOut, equals(1800));

      // Child 2 finishes after consuming 450 uncached -> 750 returned
      final child2 = buildPcb(2, quota: d2.value!.childQuota);
      child2.quotaUsage.recordUsage(
        tokens: 900,
        uncachedPromptTokens: 450,
        costMicroUsd: 800,
      );
      final s2 = ledger.settleChildExit(parent: parent, child: child2);
      expect(s2, isNotNull);
      expect(s2!.donatedUncachedPromptTokens, equals(1200));
      expect(s2.consumedUncachedPromptTokens, equals(450));
      expect(s2.returnedUncachedPromptTokens, equals(750));

      // Idempotent guard: settling child 2 again returns null and does not double-count
      expect(ledger.settleChildExit(parent: parent, child: child2), isNull);

      // Parent is now unblocked (200 + 450 + 600 donated = 1250 < 2000 -> available 750)
      expect(parent.quotaUsage.availableUncachedPromptTokens(parent.quota), equals(750));
      expect(parent.quotaUsage.checkBeforeSyscall(parent.quota), isNull);

      // Child 3 finishes after consuming 600 uncached -> 0 returned
      final child3 = buildPcb(3, quota: d3.value!.childQuota);
      child3.quotaUsage.recordUsage(
        tokens: 1000,
        uncachedPromptTokens: 600,
        costMicroUsd: 900,
      );
      final s3 = ledger.settleChildExit(parent: parent, child: child3);
      expect(s3, isNotNull);
      expect(s3!.donatedUncachedPromptTokens, equals(600));
      expect(s3.consumedUncachedPromptTokens, equals(600));
      expect(s3.returnedUncachedPromptTokens, equals(0));

      // Exact conservation law verification:
      // parentUsed_after == parentUsed_before (200) + child2 (450) + child3 (600) == 1250
      expect(parent.quotaUsage.donatedUncachedPromptTokensOut, equals(0));
      expect(
        parent.quotaUsage.uncachedPromptTokensUsed,
        equals(parentUncachedBeforeChildren + 450 + 600),
      );
      expect(parent.quotaUsage.uncachedPromptTokensUsed, equals(1250));
      expect(parent.quotaUsage.availableUncachedPromptTokens(parent.quota), equals(750));
    });
  });
}
