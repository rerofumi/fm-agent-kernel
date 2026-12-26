import 'dart:convert';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('LlmChatSyscallExecutor Hook V2 resilience & protection [D-2906], [D-2907]', () {
    test('beforeLlmRequest uncaught exception is Fail-Closed (EPERM: HOOK_ERROR), redacts secrets, suppresses provider call, and records audit attribution', () async {
      const secret = 'sk-proj-beforeHookSecret1234567890abcdef123456';
      var driverCalls = 0;
      var secondHookCalled = false;
      final hookErrors = <Map<String, dynamic>>[];

      final harness = _LlmHookTestHarness.create(
        onChat: (_) {
          driverCalls++;
          return _defaultResponse();
        },
        llmHooks: <LlmHook>[
          ServiceAttributedLlmHook(
            serviceId: 'mock_governor',
            delegate: _TestLlmHook(
              name: 'exploding_before_hook',
              onBefore: (_) async {
                throw StateError('boom with leaked key $secret');
              },
            ),
          ),
          _TestLlmHook(
            name: 'never_reached_hook',
            onBefore: (_) async {
              secondHookCalled = true;
              return const LlmHookAllow();
            },
          ),
        ],
        onHookError: ({
          required String hookName,
          String? serviceId,
          required String hookPoint,
          required bool failClosed,
          required Object error,
          required StackTrace stackTrace,
        }) {
          hookErrors.add(<String, dynamic>{
            'hookName': hookName,
            'serviceId': serviceId,
            'hookPoint': hookPoint,
            'failClosed': failClosed,
            'error': error.toString(),
          });
        },
      );

      final res = await harness.invokeChat(turnIndex: 1);

      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.eperm));
      expect(res.error!.reason, equals('HOOK_ERROR'));
      expect(res.error!.recoverable, isFalse);
      expect(res.error!.message, isNot(contains(secret)));
      expect(res.error!.details!['hookName'], equals('exploding_before_hook'));
      expect(res.error!.details!['serviceId'], equals('mock_governor'));
      expect(res.error!.details!['hookPoint'], equals('beforeLlmRequest'));
      expect(res.error!.details!['errorType'], equals('StateError'));

      // Provider and subsequent hooks must never be invoked.
      expect(driverCalls, equals(0));
      expect(secondHookCalled, isFalse);
      expect(harness.leadPcb.quotaUsage.totalTokensUsed, equals(0));

      // onHookError callback notified with failClosed: true.
      expect(hookErrors, hasLength(1));
      expect(hookErrors.single['hookName'], equals('exploding_before_hook'));
      expect(hookErrors.single['serviceId'], equals('mock_governor'));
      expect(hookErrors.single['hookPoint'], equals('beforeLlmRequest'));
      expect(hookErrors.single['failClosed'], isTrue);

      // llm_io.jsonl audit record contains attributed error_fail_closed intervention.
      await harness.auditLogger.flush();
      expect(harness.auditSink.llmIoLines, hasLength(1));
      final record =
          jsonDecode(harness.auditSink.llmIoLines.single) as Map<String, dynamic>;
      expect(record['ok'], isFalse);
      expect(record['errorCode'], equals('EPERM'));
      final interventions = record['hookInterventions'] as List<dynamic>;
      expect(interventions, hasLength(1));
      final first = interventions.single as Map<String, dynamic>;
      expect(first['hookName'], equals('exploding_before_hook'));
      expect(first['serviceId'], equals('mock_governor'));
      expect(first['hookPoint'], equals('beforeLlmRequest'));
      expect(first['action'], equals('error_fail_closed'));
      expect(first['reason'], isNot(contains(secret)));
    });

    test('afterLlmResponse uncaught exception is Fail-Open, continues subsequent hooks, and guarantees quota accounting & llm_io.jsonl emission', () async {
      const secret = 'sk-proj-afterHookSecret9876543210abcdef123456';
      final hookErrors = <Map<String, dynamic>>[];

      final harness = _LlmHookTestHarness.create(
        onChat: (_) => _defaultResponse(
          content: 'raw assistant output',
          promptTokens: 100,
          completionTokens: 50,
          totalTokens: 150,
          costMicroUsd: 420,
        ),
        llmHooks: <LlmHook>[
          ServiceAttributedLlmHook(
            serviceId: 'mock_verification',
            delegate: _TestLlmHook(
              name: 'exploding_after_hook',
              onAfter: (_, _) async {
                throw StateError('after crash with $secret');
              },
            ),
          ),
          ServiceAttributedLlmHook(
            serviceId: 'mock_governor',
            delegate: _TestLlmHook(
              name: 'post_sanitizer_hook',
              onAfter: (_, resp) async {
                expect(resp.content, equals('raw assistant output'));
                return const LlmHookAfterReplaceText('sanitized output');
              },
            ),
          ),
        ],
        onHookError: ({
          required String hookName,
          String? serviceId,
          required String hookPoint,
          required bool failClosed,
          required Object error,
          required StackTrace stackTrace,
        }) {
          hookErrors.add(<String, dynamic>{
            'hookName': hookName,
            'serviceId': serviceId,
            'hookPoint': hookPoint,
            'failClosed': failClosed,
          });
          // Throwing inside onHookError itself must also be isolated.
          throw StateError('observer crash');
        },
      );

      final res = await harness.invokeChat(turnIndex: 1);

      expect(res.ok, isTrue);
      expect(res.value!['content'], equals('sanitized output'));

      // Actual token & cost consumption must be unconditionally recorded.
      expect(harness.leadPcb.quotaUsage.totalTokensUsed, equals(150));
      expect(harness.leadPcb.quotaUsage.costMicroUsdUsed, equals(420));

      // onHookError callback notified with failClosed: false.
      expect(hookErrors, hasLength(1));
      expect(hookErrors.single['hookName'], equals('exploding_after_hook'));
      expect(hookErrors.single['serviceId'], equals('mock_verification'));
      expect(hookErrors.single['hookPoint'], equals('afterLlmResponse'));
      expect(hookErrors.single['failClosed'], isFalse);

      // llm_io.jsonl audit record contains both error_fail_open and replace_text.
      await harness.auditLogger.flush();
      expect(harness.auditSink.llmIoLines, hasLength(1));
      final record =
          jsonDecode(harness.auditSink.llmIoLines.single) as Map<String, dynamic>;
      expect(record['ok'], isTrue);
      expect(record['totalTokens'], equals(150));
      expect(record['costMicroUsd'], equals(420));
      final interventions = record['hookInterventions'] as List<dynamic>;
      expect(interventions, hasLength(2));
      final first = interventions[0] as Map<String, dynamic>;
      expect(first['hookName'], equals('exploding_after_hook'));
      expect(first['serviceId'], equals('mock_verification'));
      expect(first['hookPoint'], equals('afterLlmResponse'));
      expect(first['action'], equals('error_fail_open'));
      expect(first['reason'], isNot(contains(secret)));

      final second = interventions[1] as Map<String, dynamic>;
      expect(second['hookName'], equals('post_sanitizer_hook'));
      expect(second['serviceId'], equals('mock_governor'));
      expect(second['hookPoint'], equals('afterLlmResponse'));
      expect(second['action'], equals('replace_text'));
    });

    test('afterLlmResponse block after a Fail-Open exception still records quota and attributes both interventions', () async {
      final harness = _LlmHookTestHarness.create(
        onChat: (_) => _defaultResponse(
          promptTokens: 80,
          completionTokens: 40,
          totalTokens: 120,
          costMicroUsd: 300,
        ),
        llmHooks: <LlmHook>[
          ServiceAttributedLlmHook(
            serviceId: 'mock_tool_assist',
            delegate: _TestLlmHook(
              name: 'flaky_after_hook',
              onAfter: (_, _) async => throw Exception('transient failure'),
            ),
          ),
          ServiceAttributedLlmHook(
            serviceId: 'mock_governor',
            delegate: _TestLlmHook(
              name: 'blocking_after_hook',
              onAfter: (_, _) async => const LlmHookAfterBlock(
                reason: 'POLICY_VIOLATION',
                message: 'Blocked response',
              ),
            ),
          ),
        ],
      );

      final res = await harness.invokeChat(turnIndex: 1);

      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.eperm));
      expect(res.error!.reason, equals('HOOK_BLOCKED'));
      expect(res.error!.details!['serviceId'], equals('mock_governor'));

      // Anti-quota-evasion: consumed tokens and cost must still be accounted.
      expect(harness.leadPcb.quotaUsage.totalTokensUsed, equals(120));
      expect(harness.leadPcb.quotaUsage.costMicroUsdUsed, equals(300));

      await harness.auditLogger.flush();
      expect(harness.auditSink.llmIoLines, hasLength(1));
      final record =
          jsonDecode(harness.auditSink.llmIoLines.single) as Map<String, dynamic>;
      expect(record['ok'], isFalse);
      expect(record['totalTokens'], equals(120));
      expect(record['costMicroUsd'], equals(300));
      final interventions = record['hookInterventions'] as List<dynamic>;
      expect(interventions, hasLength(2));
      expect((interventions[0] as Map<String, dynamic>)['action'], equals('error_fail_open'));
      expect((interventions[1] as Map<String, dynamic>)['action'], equals('block'));
      expect((interventions[1] as Map<String, dynamic>)['serviceId'], equals('mock_governor'));
    });

    test('LlmHookAppendTailNote enforces SecretRedactor, single 2048 / cumulative 4096 char caps, Segment 0/1 immutability, and append_tail_note audit', () async {
      const secret = 'sk-proj-tailNoteSecret1234567890abcdef123456';
      LlmChatRequest? capturedRequest;

      final harness = _LlmHookTestHarness.create(
        onChat: (req) {
          capturedRequest = req;
          return _defaultResponse();
        },
        llmHooks: <LlmHook>[
          ServiceAttributedLlmHook(
            serviceId: 'mock_governor',
            delegate: _TestLlmHook(
              name: 'note_hook_1',
              onBefore: (_) async {
                final payload = 'NOTE1:$secret:${'A' * 3000}';
                return LlmHookAppendTailNote(payload);
              },
            ),
          ),
          ServiceAttributedLlmHook(
            serviceId: 'mock_tool_assist',
            delegate: _TestLlmHook(
              name: 'note_hook_2',
              onBefore: (_) async {
                final payload = 'NOTE2:${'B' * 2500}';
                return LlmHookAppendTailNote(payload);
              },
            ),
          ),
          ServiceAttributedLlmHook(
            serviceId: 'mock_verification',
            delegate: _TestLlmHook(
              name: 'note_hook_3_overflow',
              onBefore: (_) async {
                return const LlmHookAppendTailNote('NOTE3:should_be_skipped');
              },
            ),
          ),
        ],
      );

      // Populate Segment 1 (committed history) to verify Segment 0 & Segment 1 immutability.
      harness.leadPcb.memory.appendUserTurn('Segment 1 user prompt');

      // Snapshot Segment 0 / Segment 1 / tools from a clean baseline projection.
      final baselinePrompt = const CanonicalIrProjector().project(
        harness.leadPcb.memory,
        targetProvider: 'local-ollama',
        targetModel: 'gemma4:12b',
      );
      final baselineSeg01 = baselinePrompt.messages
          .where((m) => m.segmentIndex == 0 || m.segmentIndex == 1)
          .map((m) => '${m.segmentIndex}:${m.role.name}:${m.content}')
          .toList(growable: false);
      final baselineToolNames =
          baselinePrompt.tools.map((t) => t.name).toList(growable: false);

      final res = await harness.invokeChat(turnIndex: 1);
      expect(res.ok, isTrue);
      expect(capturedRequest, isNotNull);

      final actualPrompt = capturedRequest!.prompt;
      final actualSeg01 = actualPrompt.messages
          .where((m) => m.segmentIndex == 0 || m.segmentIndex == 1)
          .map((m) => '${m.segmentIndex}:${m.role.name}:${m.content}')
          .toList(growable: false);
      final actualToolNames =
          actualPrompt.tools.map((t) => t.name).toList(growable: false);

      // Segment 0, Segment 1, and tools must be bit-for-bit identical.
      expect(actualSeg01, equals(baselineSeg01));
      expect(actualToolNames, equals(baselineToolNames));

      // Verify Segment 2 tail message redaction and length caps.
      final tailMessage = actualPrompt.messages.last;
      expect(tailMessage.segmentIndex, equals(2));
      expect(tailMessage.content, isNot(contains(secret)));
      expect(tailMessage.content, contains('NOTE1:'));
      expect(tailMessage.content, contains('NOTE2:'));
      expect(tailMessage.content, isNot(contains('NOTE3:should_be_skipped')));

      final parts = tailMessage.content.split('\n\n');
      expect(parts, hasLength(2));
      expect(parts[0].length, equals(LlmChatSyscallExecutor.maxTailNoteChars));
      expect(parts[0], endsWith('...[truncated]'));
      expect(parts[1].length, equals(LlmChatSyscallExecutor.maxTailNoteChars));
      expect(parts[1], endsWith('...[truncated]'));
      expect(
        parts[0].length + parts[1].length,
        lessThanOrEqualTo(LlmChatSyscallExecutor.maxTotalTailNoteChars),
      );

      // Verify llm_io.jsonl recorded append_tail_note for hooks 1 & 2 only (hook 3 skipped).
      await harness.auditLogger.flush();
      expect(harness.auditSink.llmIoLines, hasLength(1));
      final record =
          jsonDecode(harness.auditSink.llmIoLines.single) as Map<String, dynamic>;
      final interventions = record['hookInterventions'] as List<dynamic>;
      expect(interventions, hasLength(2));
      expect(
        (interventions[0] as Map<String, dynamic>),
        equals(<String, dynamic>{
          'hookName': 'note_hook_1',
          'serviceId': 'mock_governor',
          'hookPoint': 'beforeLlmRequest',
          'action': 'append_tail_note',
        }),
      );
      expect(
        (interventions[1] as Map<String, dynamic>),
        equals(<String, dynamic>{
          'hookName': 'note_hook_2',
          'serviceId': 'mock_tool_assist',
          'hookPoint': 'beforeLlmRequest',
          'action': 'append_tail_note',
        }),
      );
    });

    test('omits hookInterventions key from llm_io.jsonl when zero interventions occur (100% backward compatible)', () async {
      final harness = _LlmHookTestHarness.create(
        onChat: (_) => _defaultResponse(),
        llmHooks: <LlmHook>[
          _TestLlmHook(name: 'noop_hook'),
        ],
      );

      final res = await harness.invokeChat(turnIndex: 1);
      expect(res.ok, isTrue);

      await harness.auditLogger.flush();
      expect(harness.auditSink.llmIoLines, hasLength(1));
      final record =
          jsonDecode(harness.auditSink.llmIoLines.single) as Map<String, dynamic>;
      expect(record.containsKey('hookInterventions'), isFalse);
    });
  });
}

LlmChatResponse _defaultResponse({
  String content = 'ok',
  int promptTokens = 50,
  int completionTokens = 25,
  int totalTokens = 75,
  int costMicroUsd = 100,
}) {
  return LlmChatResponse(
    content: content,
    finishReason: 'stop',
    endpoint: 'http://localhost:11434/api/chat',
    usage: LlmUsageTelemetry(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: totalTokens,
      costMicroUsd: costMicroUsd,
      durationMs: 12,
    ),
  );
}

class _LlmHookTestHarness {
  _LlmHookTestHarness._({
    required this.gate,
    required this.leadPcb,
    required this.leadCapHandle,
    required this.auditLogger,
    required this.auditSink,
  });

  factory _LlmHookTestHarness.create({
    required LlmChatResponse Function(LlmChatRequest request) onChat,
    List<LlmHook> llmHooks = const <LlmHook>[],
    HookErrorCallback? onHookError,
  }) {
    final redactor = SecretRedactor();
    final auditSink = InMemoryAuditLogSink();
    final auditLogger = AuditLogger(
      workspaceHostRoot: '/virtual/workspace',
      sessionId: 'sess_llm_hook_v2_test',
      redactor: redactor,
      sink: auditSink,
    );
    final processTable = KernelProcessTable.stage2();
    final leadPcb = ProcessControlBlock(
      pid: 1,
      name: 'lead-agent',
      ring: ProtectionRing.ring2,
      state: ProcessState.running,
      cspace: CapabilityTable.stage2LeadAgent(),
      quota: ResourceQuota.stage2Default,
      namespace: const VfsNamespace.empty(),
      memory: VirtualContextMemory(
        sessionId: 'sess_llm_hook_v2_test',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'Pinned Segment 0 System Prompt',
          tools: <SyscallToolSchema>[
            SyscallToolSchema(
              name: 'sys_read_lines',
              description: 'Read file lines',
              parametersJsonSchema: const <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{},
              },
            ),
          ],
        ),
      ),
    );
    processTable.registerProcess(leadPcb);
    final leadCapHandle = leadPcb.cspace.entries.first.handle;

    final gate = SyscallGate(
      processTable: processTable,
      approvalGate: ApprovalGate(
        handler: PolicyApprovalHandler.alwaysAllow(),
      ),
      ioCapper: IoPayloadCapper(
        config: const IoCapConfig(),
        workspaceHostRoot: '/virtual/workspace',
      ),
      auditLogger: auditLogger,
      redactor: redactor,
    );

    final router = LlmRouter(
      drivers: <LlmProviderId, LlmDriver>{
        LlmProviderId.localOllama: _FakeLlmDriver(onChat: onChat),
      },
    );

    gate.registerSyscall(
      buildLlmChatSyscallDefinition(
        router: router,
        auditLogger: auditLogger,
        llmHooks: llmHooks,
        onHookError: onHookError,
      ),
    );

    return _LlmHookTestHarness._(
      gate: gate,
      leadPcb: leadPcb,
      leadCapHandle: leadCapHandle,
      auditLogger: auditLogger,
      auditSink: auditSink,
    );
  }

  final SyscallGate gate;
  final ProcessControlBlock leadPcb;
  final CapHandle leadCapHandle;
  final AuditLogger auditLogger;
  final InMemoryAuditLogSink auditSink;

  Future<SyscallResult<Map<String, dynamic>>> invokeChat({
    int turnIndex = 0,
  }) {
    return gate.invoke(
      SyscallContext(
        pid: leadPcb.pid,
        capHandle: leadCapHandle,
        sessionId: 'sess_llm_hook_v2_test',
      ),
      SyscallRequest(
        name: 'sys_llm_chat',
        args: <String, dynamic>{
          'model': 'local-ollama/gemma4:12b',
          'turnIndex': turnIndex,
        },
      ),
    );
  }
}

class _TestLlmHook extends BaseLlmHook {
  _TestLlmHook({
    required this.name,
    this.onBefore,
    this.onAfter,
  });

  @override
  final String name;

  final Future<LlmHookBeforeResult> Function(LlmHookContext context)? onBefore;
  final Future<LlmHookAfterResult> Function(
    LlmHookContext context,
    LlmChatResponse response,
  )? onAfter;

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    if (onBefore != null) {
      return onBefore!(context);
    }
    return const LlmHookAllow();
  }

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async {
    if (onAfter != null) {
      return onAfter!(context, response);
    }
    return const LlmHookAfterKeep();
  }
}

class _FakeLlmDriver implements LlmDriver {
  _FakeLlmDriver({required this.onChat});

  final LlmChatResponse Function(LlmChatRequest request) onChat;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final resp = onChat(request);
    yield LlmTextDelta(resp.content);
    yield LlmDoneEvent(resp);
  }
}
