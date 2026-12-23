import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

/// Freshness checker that records how many times `checkFreshness` was invoked.
class _CountingFreshnessChecker implements PageFreshnessChecker {
  _CountingFreshnessChecker(this.statuses);

  final Map<String, PageFreshnessStatus> statuses;
  int callCount = 0;

  @override
  Future<Map<String, PageFreshnessStatus>> checkFreshness(
    Iterable<ContextPage> cleanPages, {
    ProcessControlBlock? pcb,
  }) async {
    callCount += 1;
    return <String, PageFreshnessStatus>{
      for (final page in cleanPages)
        if (statuses.containsKey(page.pageId))
          page.pageId: statuses[page.pageId]!,
    };
  }
}

class _InMemoryDirtySwapBackend implements DirtySwapBackend {
  int writeCalls = 0;
  final List<DirtySwapRecord> stored = <DirtySwapRecord>[];

  @override
  Future<SyscallResult<void>> writeBackTurnGroups({
    required String sessionId,
    Pid pid = 1,
    ProcessControlBlock? pcb,
    required String swapBatchId,
    required String summaryPageId,
    required List<DirtySwapRecord> records,
  }) async {
    writeCalls += 1;
    stored.addAll(records);
    return const SyscallResult<void>.success(null);
  }

  @override
  Future<SyscallResult<List<DirtySwapRecord>>> readSwappedPages({
    required String sessionId,
    Pid pid = 1,
    ProcessControlBlock? pcb,
    String? pageId,
    String? swapBatchId,
  }) async {
    final filtered = stored
        .where((r) {
          if (pageId != null && r.pageId != pageId) {
            return false;
          }
          if (swapBatchId != null && r.swapBatchId != swapBatchId) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
    return SyscallResult<List<DirtySwapRecord>>.success(filtered);
  }
}

VirtualContextMemory _createMemory({String sessionId = 'sess_skip_reason'}) {
  return VirtualContextMemory(
    sessionId: sessionId,
    systemInstruction: PinnedSystemInstruction(
      instruction: 'You are a test agent.',
      tools: const <SyscallToolSchema>[],
    ),
  );
}

List<String> _snapshotSegment0And1(ProjectedPrompt prompt) {
  return prompt.messages
      .where((m) => m.segmentIndex == 0 || m.segmentIndex == 1)
      .map(
        (m) => jsonEncode(<String, dynamic>{
          'segment': m.segmentIndex,
          'role': m.role.name,
          'content': m.content,
          'toolCallId': m.toolCallId,
          'toolName': m.toolName,
          'toolCalls': m.toolCalls
              .map(
                (tc) => <String, dynamic>{
                  'id': tc.id,
                  'name': tc.name,
                  'arguments': tc.arguments,
                },
              )
              .toList(),
        }),
      )
      .toList(growable: false);
}

const ModelIdentifier _localModel = ModelIdentifier(
  provider: LlmProviderId.localOllama,
  modelName: 'gemma4:12b',
);
const CanonicalIrProjector _projector = CanonicalIrProjector();

void _appendUserAssistantToolResultStep(
  VirtualContextMemory memory, {
  required String path,
  required String content,
}) {
  memory.appendUserTurn('Read $path');
  memory.appendAssistantTurn(
    CanonicalAssistantTurn(
      originProvider: _localModel.provider.id,
      originModel: _localModel.modelName,
      toolCalls: <CanonicalToolCall>[
        CanonicalToolCall(
          canonicalCallId: 'call_${path.hashCode}',
          name: 'sys_read_lines',
          arguments: <String, dynamic>{'path': path},
        ),
      ],
    ),
  );
  memory.appendToolResultTurn(
    CanonicalToolResultTurn(
      canonicalCallId: 'call_${path.hashCode}',
      toolName: 'sys_read_lines',
      content: content,
    ),
    cleanSource: CleanPageSourceMeta(
      sourceKind: CleanSourceKind.workspaceFile,
      syscallName: 'sys_read_lines',
      replayArgs: <String, dynamic>{'path': path},
      virtualPath: path,
      startLine: 1,
      endLine: 120,
      readSha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    ),
  );
}

/// Layout: `user -> assistant(toolCall) -> toolResult -> user -> assistant -> user`
/// groups = 5, with the trailing 2 groups (`assistant`, `user`) intentionally tiny.
VirtualContextMemory _buildThreePlusGroupDirtyMemory() {
  final memory = _createMemory(sessionId: 'sess_pair_compare');
  final big = 'x' * 12000;

  memory.appendUserTurn('step 1 $big');
  memory.appendAssistantTurn(
    CanonicalAssistantTurn(
      originProvider: _localModel.provider.id,
      originModel: _localModel.modelName,
      content: 'running',
      toolCalls: <CanonicalToolCall>[
        CanonicalToolCall(
          canonicalCallId: 'tc_1',
          name: 'sys_exec',
          arguments: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['test'],
          },
        ),
      ],
    ),
  );
  memory.appendToolResultTurn(
    CanonicalToolResultTurn(
      canonicalCallId: 'tc_1',
      toolName: 'sys_exec',
      content: big,
    ),
  );
  memory.appendUserTurn('step 2 $big');
  memory.appendAssistantTurn(
    CanonicalAssistantTurn(
      originProvider: _localModel.provider.id,
      originModel: _localModel.modelName,
      content: 'ok',
    ),
  );
  memory.appendUserTurn('thanks');
  return memory;
}

LlmIoAuditRecord _auditRecord({String? dirtySwapSkippedReason}) {
  return LlmIoAuditRecord(
    seq: 1,
    turnIndex: 1,
    timestamp: DateTime.utc(2026, 12, 19, 1, 0, 0),
    sessionId: 'sess_audit_skip_reason',
    provider: 'local-ollama',
    model: 'gemma4:12b',
    ok: true,
    promptTokens: 10,
    completionTokens: 2,
    totalTokens: 12,
    durationMs: 5,
    toolCallsCount: 0,
    dirtySwapSkippedReason: dirtySwapSkippedReason,
  );
}

void main() {
  group('1. refreshAndPrepareFrame per-step freshness', () {
    test(
      'reports not_required below high watermark with checkFreshness==1, empty pageDirectorySummary when all Fresh, STALE entry when stale, and byte-identical Segment 0/1',
      () async {
        final memory = _createMemory(sessionId: 'sess_fresh_step');
        const pager = ContextPager();
        _appendUserAssistantToolResultStep(
          memory,
          path: '/workspace/lib/a.dart',
          content: 'int a = 1;\nint b = 2;',
        );
        final cleanPage = memory.pageTable.cleanPages.firstWhere(
          (p) => p.pageId != 'pg_0000',
        );

        final freshChecker = _CountingFreshnessChecker(
          <String, PageFreshnessStatus>{},
        );

        final beforeSnapshot = _snapshotSegment0And1(
          _projector.project(
            memory,
            targetProvider: _localModel.provider.id,
            targetModel: _localModel.modelName,
          ),
        );

        // Step 1: wide window (well below high watermark), all Fresh.
        final step1 = await pager.refreshAndPrepareFrame(
          memory: memory,
          targetModel: _localModel,
          windowSpec: const ContextWindowSpec(contextWindowTokens: 32768),
          freshnessChecker: freshChecker,
        );
        expect(step1.isSuccess, isTrue, reason: step1.error?.toString());
        final report1 = step1.value!;
        expect(freshChecker.callCount, equals(1));
        expect(report1.evictedPagesInStep, equals(0));
        expect(report1.swappedDirtyPagesInStep, equals(0));
        expect(report1.dirtySwapSkippedReason, equals('not_required'));
        expect(cleanPage.freshness, PageFreshnessStatus.fresh);
        expect(memory.ephemeralSegment.pageDirectorySummary, isNull);
        expect(
          _snapshotSegment0And1(
            _projector.project(
              memory,
              targetProvider: _localModel.provider.id,
              targetModel: _localModel.modelName,
            ),
          ),
          equals(beforeSnapshot),
        );

        // Step 2: same page becomes STALE -> freshness refreshed every step.
        final staleChecker = _CountingFreshnessChecker(
          <String, PageFreshnessStatus>{
            cleanPage.pageId: PageFreshnessStatus.stale,
          },
        );
        final step2 = await pager.refreshAndPrepareFrame(
          memory: memory,
          targetModel: _localModel,
          windowSpec: const ContextWindowSpec(contextWindowTokens: 32768),
          freshnessChecker: staleChecker,
        );
        expect(step2.isSuccess, isTrue, reason: step2.error?.toString());
        final report2 = step2.value!;
        expect(staleChecker.callCount, equals(1));
        expect(report2.evictedPagesInStep, equals(0));
        expect(report2.swappedDirtyPagesInStep, equals(0));
        expect(report2.dirtySwapSkippedReason, equals('not_required'));
        expect(cleanPage.freshness, PageFreshnessStatus.stale);
        expect(memory.ephemeralSegment.pageDirectorySummary, isNotNull);
        expect(memory.ephemeralSegment.pageDirectorySummary, contains('STALE'));
        expect(
          _snapshotSegment0And1(
            _projector.project(
              memory,
              targetProvider: _localModel.provider.id,
              targetModel: _localModel.modelName,
            ),
          ),
          equals(beforeSnapshot),
        );
      },
    );
  });

  group('2. backend presence/absence pair comparison on the same memory', () {
    test(
      'null backend -> EDQUOT/no_backend; injected backend -> success with reason null',
      () async {
        final memory = _buildThreePlusGroupDirtyMemory();
        final groups = ContextPager.splitIntoTurnGroups(
          memory.historySegment.turns,
        );
        expect(groups.length, greaterThanOrEqualTo(3));
        // Trailing 2 groups are intentionally small (protected tail).
        expect(
          groups[groups.length - 1].length + groups[groups.length - 2].length,
          equals(2),
        );

        // effectiveInputBudget = 12000 - 6000 = 6000 tokens.
        const windowSpec = ContextWindowSpec(contextWindowTokens: 12000);
        const requestedMaxTokens = 6000;

        // (a) No backend -> no_backend and EDQUOT.
        const pagerNoBackend = ContextPager();
        final noBackendRes = await pagerNoBackend.prepareFrameForModelAsync(
          memory: memory,
          targetModel: _localModel,
          windowSpec: windowSpec,
          requestedMaxTokens: requestedMaxTokens,
        );
        expect(noBackendRes.isFailure, isTrue);
        expect(noBackendRes.error!.code, equals(SyscallErrorCode.edquot));
        expect(noBackendRes.error!.reason, equals('CONTEXT_FRAME_EXCEEDED'));
        expect(
          noBackendRes.error!.details?['dirtySwapSkippedReason'],
          equals('no_backend'),
        );
        // Failed swap must not have mutated Segment 1.
        expect(memory.historySegment.turns.length, equals(6));
        expect(memory.pageTable.swappedDirtyPagesTotal, equals(0));

        // (b) Same memory, injected backend -> swap succeeds with null reason.
        final backend = _InMemoryDirtySwapBackend();
        final pagerWithBackend = ContextPager(dirtySwapBackend: backend);
        final okRes = await pagerWithBackend.prepareFrameForModelAsync(
          memory: memory,
          targetModel: _localModel,
          windowSpec: windowSpec,
          requestedMaxTokens: requestedMaxTokens,
        );
        expect(okRes.isSuccess, isTrue, reason: okRes.error?.toString());
        final okReport = okRes.value!;
        expect(okReport.swappedDirtyPagesInStep, greaterThan(0));
        expect(okReport.swappedTurnGroupsInStep, greaterThan(0));
        expect(okReport.dirtySwapSkippedReason, isNull);
        expect(backend.writeCalls, equals(1));
        expect(backend.stored, isNotEmpty);
      },
    );
  });

  group('3. eligibleGroups.isEmpty, 4-value distinction, not_required paths & '
      'backward compatibility', () {
    test(
      'eligibleGroups.isEmpty when only user prompt and protected tail remain -> EDQUOT/no_eligible_groups',
      () async {
        final memory = _createMemory(sessionId: 'sess_no_eligible');
        final big = 'y' * 12000;
        // 3 groups total (protectedGroupCount = 2 -> maxEligibleGroupIndex = 1):
        // group 0 is the active user prompt (lastUserIdx == 0), and groups 1..2
        // are the protected tail, so neither Phase 0 nor Phase 1 has eligible groups.
        memory.appendUserTurn('initial $big');
        memory.appendAssistantTurn(
          CanonicalAssistantTurn(
            originProvider: _localModel.provider.id,
            originModel: _localModel.modelName,
            content: 'running',
            toolCalls: <CanonicalToolCall>[
              CanonicalToolCall(
                canonicalCallId: 'tc_ne',
                name: 'sys_exec',
                arguments: const <String, dynamic>{
                  'command': 'dart',
                  'args': <String>['test'],
                },
              ),
            ],
          ),
        );
        memory.appendToolResultTurn(
          CanonicalToolResultTurn(
            canonicalCallId: 'tc_ne',
            toolName: 'sys_exec',
            content: big,
          ),
        );
        memory.appendAssistantTurn(
          CanonicalAssistantTurn(
            originProvider: _localModel.provider.id,
            originModel: _localModel.modelName,
            content: big,
          ),
        );

        final groups = ContextPager.splitIntoTurnGroups(
          memory.historySegment.turns,
        );
        expect(groups.length, equals(3));

        final backend = _InMemoryDirtySwapBackend();
        final pager = ContextPager(dirtySwapBackend: backend);
        final res = await pager.prepareFrameForModelAsync(
          memory: memory,
          targetModel: _localModel,
          windowSpec: const ContextWindowSpec(contextWindowTokens: 12000),
          requestedMaxTokens: 6000,
        );
        expect(res.isFailure, isTrue);
        expect(res.error!.code, equals(SyscallErrorCode.edquot));
        expect(
          res.error!.details?['dirtySwapSkippedReason'],
          equals('no_eligible_groups'),
        );
        expect(backend.writeCalls, equals(0));
      },
    );

    test(
      'single-turn long ReAct loop swaps older completed tool groups after lastUserIdx while preserving user prompt and recent tail',
      () async {
        final memory = _createMemory(sessionId: 'sess_single_turn_react');
        memory.appendUserTurn('Implement feature X and verify all tests.');
        for (var i = 0; i < 6; i++) {
          final callId = 'tc_react_$i';
          memory.appendAssistantTurn(
            CanonicalAssistantTurn(
              originProvider: _localModel.provider.id,
              originModel: _localModel.modelName,
              content: 'step $i',
              toolCalls: <CanonicalToolCall>[
                CanonicalToolCall(
                  canonicalCallId: callId,
                  name: 'sys_exec',
                  arguments: <String, dynamic>{
                    'command': 'echo',
                    'args': <String>['$i'],
                  },
                ),
              ],
            ),
          );
          memory.appendToolResultTurn(
            CanonicalToolResultTurn(
              canonicalCallId: callId,
              toolName: 'sys_exec',
              content: 'output_$i ${'a' * 3000}',
            ),
          );
        }

        final backend = _InMemoryDirtySwapBackend();
        final pager = ContextPager(dirtySwapBackend: backend);
        final res = await pager.prepareFrameForModelAsync(
          memory: memory,
          targetModel: _localModel,
          windowSpec: const ContextWindowSpec(contextWindowTokens: 8000),
          requestedMaxTokens: 1000,
        );
        expect(res.ok, isTrue, reason: res.error?.message);
        expect(res.value!.swappedDirtyPagesInStep, greaterThan(0));
        expect(res.value!.dirtySwapSkippedReason, isNull);
        expect(backend.writeCalls, equals(1));
        expect(memory.historySegment.turns.first, isA<CanonicalUserTurn>());
        expect(
          (memory.historySegment.turns.first as CanonicalUserTurn).text,
          contains('Implement feature X'),
        );
        expect(memory.historySegment.turns[1], isA<CanonicalSummaryTurn>());
      },
    );

    test(
      'TokenEstimator ignores unsent thoughtText for openai-compat while counting it for same-origin local-ollama',
      () async {
        const compatModel = ModelIdentifier(
          provider: LlmProviderId.openaiCompat,
          modelName: 'qwen3.8-flash-next-iq3_xxs',
        );
        final memory = _createMemory(sessionId: 'sess_thought_est');
        memory.appendUserTurn('Review PR');
        memory.appendAssistantTurn(
          CanonicalAssistantTurn(
            originProvider: compatModel.provider.id,
            originModel: compatModel.modelName,
            content: 'done',
            thoughtText: 'reasoning ' * 6000,
          ),
        );

        final estForCompat = memory.estimateCurrentPromptTokens(compatModel);
        final estForSameOllama = const TokenEstimator().estimateTurnTokens(
          CanonicalAssistantTurn(
            originProvider: _localModel.provider.id,
            originModel: _localModel.modelName,
            content: 'done',
            thoughtText: 'reasoning ' * 6000,
          ),
          targetModel: _localModel,
        );

        expect(estForCompat, lessThan(2000));
        expect(estForSameOllama, greaterThan(15000));
      },
    );

    test(
      'single_group (groups.length <= 1 with injected backend) -> EDQUOT/single_group, distinct from no_backend',
      () async {
        final memory = _createMemory(sessionId: 'sess_single_group');
        memory.appendUserTurn('only ${'z' * 12000}');

        expect(
          ContextPager.splitIntoTurnGroups(memory.historySegment.turns).length,
          equals(1),
        );

        final backend = _InMemoryDirtySwapBackend();
        final pager = ContextPager(dirtySwapBackend: backend);
        final res = await pager.prepareFrameForModelAsync(
          memory: memory,
          targetModel: _localModel,
          // effectiveInputBudget = 12000 - 9000 = 3000 tokens.
          windowSpec: const ContextWindowSpec(contextWindowTokens: 12000),
          requestedMaxTokens: 9000,
        );
        expect(res.isFailure, isTrue);
        expect(res.error!.code, equals(SyscallErrorCode.edquot));
        expect(
          res.error!.details?['dirtySwapSkippedReason'],
          equals('single_group'),
        );
        expect('single_group', isNot(equals('no_backend')));
        expect(backend.writeCalls, equals(0));
      },
    );

    test(
      'not_required is produced by both the early return and the post-Pass-1 final return',
      () async {
        // (a) Early return: wide window, no intervention at all.
        final earlyMemory = _createMemory(sessionId: 'sess_not_required_early');
        earlyMemory.appendUserTurn('small prompt');
        const pager = ContextPager();
        final earlyRes = await pager.prepareFrameForModelAsync(
          memory: earlyMemory,
          targetModel: _localModel,
          windowSpec: const ContextWindowSpec(contextWindowTokens: 32768),
        );
        expect(earlyRes.isSuccess, isTrue, reason: earlyRes.error?.toString());
        final earlyReport = earlyRes.value!;
        expect(earlyReport.evictedPagesInStep, equals(0));
        expect(earlyReport.swappedDirtyPagesInStep, equals(0));
        expect(earlyReport.dirtySwapSkippedReason, equals('not_required'));

        // (b) Post-Pass-1 final return: Pass 1 eviction resolves the excess,
        // so Pass 2 is skipped as not_required.
        final postPass1Memory = _createMemory(
          sessionId: 'sess_not_required_post_pass1',
        );
        _appendUserAssistantToolResultStep(
          postPass1Memory,
          path: '/workspace/big.txt',
          content: 'line\n' * 600,
        );
        postPass1Memory.appendUserTurn('next question');

        final postPass1Res = await pager.prepareFrameForModelAsync(
          memory: postPass1Memory,
          targetModel: _localModel,
          // effectiveInputBudget = 1200 - 600 = 600 tokens.
          windowSpec: const ContextWindowSpec(contextWindowTokens: 1200),
          requestedMaxTokens: 600,
        );
        expect(
          postPass1Res.isSuccess,
          isTrue,
          reason: postPass1Res.error?.toString(),
        );
        final postPass1Report = postPass1Res.value!;
        expect(postPass1Report.evictedPagesInStep, greaterThanOrEqualTo(1));
        expect(postPass1Report.swappedDirtyPagesInStep, equals(0));
        expect(postPass1Report.dirtySwapSkippedReason, equals('not_required'));
        expect(
          postPass1Report.estimatedTokensAfter,
          lessThanOrEqualTo(
            pager.config.highWatermarkTokens(
              postPass1Report.effectiveInputBudget,
            ),
          ),
        );
      },
    );

    test(
      'EDQUOT after a swap reports the work done without a skip reason',
      () async {
        final memory = _buildThreePlusGroupDirtyMemory();
        // The protected latest request alone exceeds the input budget.
        memory.appendUserTurn('protected ${'a' * 40000}');
        final backend = _InMemoryDirtySwapBackend();
        final result = await ContextPager(dirtySwapBackend: backend)
            .prepareFrameForModelAsync(
              memory: memory,
              targetModel: _localModel,
              windowSpec: const ContextWindowSpec(contextWindowTokens: 12000),
              requestedMaxTokens: 6000,
            );

        expect(result.error!.code, SyscallErrorCode.edquot);
        expect(backend.stored, isNotEmpty);
        final details = result.error!.details!;
        expect(details.containsKey('dirtySwapSkippedReason'), isFalse);
        expect(details['swappedDirtyPagesInStep'], backend.stored.length);
        expect(details['swappedTurnGroupsInStep'], greaterThan(0));
        expect(
          details['swappedDirtyPagesTotal'],
          memory.pageTable.swappedDirtyPagesTotal,
        );
      },
    );

    test(
      'LlmIoAuditRecord.toJson omits dirtySwapSkippedReason when null and emits it when non-null',
      () {
        final withNull = _auditRecord().toJson();
        expect(withNull.containsKey('dirtySwapSkippedReason'), isFalse);
        expect(withNull['swappedDirtyPagesInStep'], equals(0));
        expect(withNull['swappedDirtyPagesTotal'], equals(0));
        expect(withNull['swappedTurnGroupsInStep'], equals(0));

        for (final reason in const <String>[
          'not_required',
          'no_backend',
          'single_group',
          'no_eligible_groups',
        ]) {
          final withReason = _auditRecord(
            dirtySwapSkippedReason: reason,
          ).toJson();
          expect(withReason['dirtySwapSkippedReason'], equals(reason));
        }

        // LlmIoAuditRecord intentionally has no `fromJson`: llm_io.jsonl is an
        // append-only audit log, so unknown/omitted keys stay backward compatible.
      },
    );
  });
}
