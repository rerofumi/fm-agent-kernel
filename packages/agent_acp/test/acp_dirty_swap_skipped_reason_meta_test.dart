import 'dart:async';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

ContextPagingReport _pagingReport({String? dirtySwapSkippedReason}) {
  return ContextPagingReport(
    effectiveWindowTokens: 4096,
    effectiveInputBudget: 3481,
    estimatedTokensBefore: 100,
    estimatedTokensAfter: 100,
    evictedPagesInStep: 0,
    evictedPageIds: const <String>[],
    residentCleanPages: 1,
    evictedCleanPages: 0,
    stalePagesCount: 0,
    swappedDirtyPagesInStep: 0,
    swappedDirtyPagesTotal: 0,
    swappedTurnGroupsInStep: 0,
    dirtySwapSkippedReason: dirtySwapSkippedReason,
  );
}

LlmDoneEvent _doneEvent(String content) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      usage: const LlmUsageTelemetry(
        promptTokens: 10,
        completionTokens: 2,
        durationMs: 1,
      ),
    ),
  );
}

void main() {
  group('ACP _meta dirtySwapSkippedReason passthrough/backward compatibility', () {
    test(
      'omits dirtySwapSkippedReason from _meta when null and passes value through when non-null',
      () async {
        final pair = InMemoryAcpStreamPair();
        addTearDown(pair.close);

        final receivedUpdates = <Map<String, dynamic>>[];
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onNotification: (method, params) {
            if (method == 'session/update' && params['update'] is Map) {
              receivedUpdates.add(
                Map<String, dynamic>.from(params['update'] as Map),
              );
            }
          },
        );
        addTearDown(() async {
          await clientPeer.close();
          await serverPeer.close();
        });

        final mapper = AcpEventMapper(
          sessionId: 'sess_skip_reason_meta',
          peer: serverPeer,
          namespace: const VfsNamespace.empty(),
          jjContext: JjTxContext(),
        );
        const model = ModelIdentifier(
          provider: LlmProviderId.openRouter,
          modelName: 'amazon/ergo-1.0',
        );
        mapper.onAgentLoopEvent(
          const AgentTurnStartedEvent(
            sessionId: 'sess_skip_reason_meta',
            turnIndex: 1,
            model: model,
            userInput: 'Check paging meta',
          ),
        );

        final memory = VirtualContextMemory(
          sessionId: 'sess_skip_reason_meta',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        );

        // 1) Null reason -> key must be absent from every `_meta` surface.
        mapper.recordPagingReport(_pagingReport());
        mapper.onLlmStreamEvent(
          'sess_skip_reason_meta',
          1,
          _doneEvent('step 1'),
        );
        final summaryMetaNull = mapper.buildTurnSummaryPagingMeta(memory);
        expect(summaryMetaNull.containsKey('dirtySwapSkippedReason'), isFalse);

        // 2) Non-null reason -> value must pass through every `_meta` surface.
        mapper.recordPagingReport(
          _pagingReport(dirtySwapSkippedReason: 'not_required'),
        );
        mapper.onLlmStreamEvent(
          'sess_skip_reason_meta',
          1,
          _doneEvent('step 2'),
        );
        final summaryMetaWithReason = mapper.buildTurnSummaryPagingMeta(memory);
        expect(
          summaryMetaWithReason['dirtySwapSkippedReason'],
          equals('not_required'),
        );

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(receivedUpdates, hasLength(2));

        final u1 = receivedUpdates[0];
        final telemetry1 =
            (u1['_meta'] as Map<String, dynamic>)['fm_agent_os/llmTelemetry']
                as Map<String, dynamic>;
        expect(telemetry1.containsKey('dirtySwapSkippedReason'), isFalse);
        final paging1 = telemetry1['paging'] as Map<String, dynamic>;
        expect(paging1.containsKey('dirtySwapSkippedReason'), isFalse);

        final u2 = receivedUpdates[1];
        final telemetry2 =
            (u2['_meta'] as Map<String, dynamic>)['fm_agent_os/llmTelemetry']
                as Map<String, dynamic>;
        expect(telemetry2['dirtySwapSkippedReason'], equals('not_required'));
        final paging2 = telemetry2['paging'] as Map<String, dynamic>;
        expect(paging2['dirtySwapSkippedReason'], equals('not_required'));

        // 3) A rejected frame has no LlmDoneEvent. Its report must still
        // replace the previous successful step in the ACP turn summary.
        final preparer = LlmContextFramePreparer(
          projector: const CanonicalIrProjector(),
          pager: const ContextPager(),
          onPagingReport: (report, {Pid pid = 1}) =>
              mapper.recordPagingReport(report),
        );
        memory.appendUserTurn('x' * 12000);
        final frame = await preparer.prepareFrame(
          execContext: SyscallExecutionContext(
            syscallSeq: 3,
            context: SyscallContext(
              pid: 1,
              capHandle: const CapHandle('cap_workspace_rw'),
              sessionId: memory.sessionId,
            ),
            pcb: ProcessControlBlock(
              pid: 1,
              name: 'lead-agent',
              ring: ProtectionRing.ring2,
              cspace: CapabilityTable.stage1LeadAgent(),
              quota: ResourceQuota.stage1Default,
              namespace: const VfsNamespace.empty(),
              memory: memory,
            ),
            syscallName: 'sys_llm_chat',
            args: const <String, dynamic>{},
          ),
          model: model,
          windowSpec: const ContextWindowSpec(contextWindowTokens: 2048),
          maxTokens: 512,
          isModelSwitch: false,
        );
        expect(frame.error!.code, SyscallErrorCode.edquot);
        final failedMeta = mapper.buildTurnSummaryPagingMeta(memory);
        expect(failedMeta['effectiveContextWindow'], 2048);
        expect(failedMeta['dirtySwapSkippedReason'], 'no_backend');
        expect(
          failedMeta['dirtySwapSkippedReason'],
          frame.error!.details!['dirtySwapSkippedReason'],
        );
      },
    );
  });
}
