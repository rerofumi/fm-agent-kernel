import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

class _CapturingDriver implements LlmDriver {
  _CapturingDriver({
    required this.providerId,
    this.mode = _DriverMode.success,
  });

  @override
  final LlmProviderId providerId;
  final _DriverMode mode;

  final List<LlmChatRequest> receivedRequests = <LlmChatRequest>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    receivedRequests.add(request);
    switch (mode) {
      case _DriverMode.success:
        yield LlmDoneEvent(
          LlmChatResponse(
            content: 'ok',
            usage: const LlmUsageTelemetry(
              promptTokens: 10,
              completionTokens: 5,
              durationMs: 12,
            ),
            finishReason: 'stop',
            endpoint: 'https://mock.local/v1/responses',
          ),
        );
      case _DriverMode.driverException:
        throw const LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'UPSTREAM_500',
            message: 'Simulated provider error',
            recoverable: true,
          ),
        );
      case _DriverMode.genericException:
        throw StateError('Simulated unexpected failure');
      case _DriverMode.emptyStream:
        return;
    }
  }
}

enum _DriverMode {
  success,
  driverException,
  genericException,
  emptyStream,
}

class _RecordingHook extends BaseLlmHook {
  _RecordingHook({
    this.blockBefore = false,
    this.blockAfter = false,
  });

  final bool blockBefore;
  final bool blockAfter;

  final List<LlmHookContext> beforeContexts = <LlmHookContext>[];
  final List<LlmHookContext> afterContexts = <LlmHookContext>[];

  @override
  String get name => 'recording_hook';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    beforeContexts.add(context);
    if (blockBefore) {
      return const LlmHookBlock(
        reason: 'BEFORE_BLOCK',
        message: 'Blocked before LLM call',
      );
    }
    return const LlmHookAllow();
  }

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async {
    afterContexts.add(context);
    if (blockAfter) {
      return const LlmHookAfterBlock(
        reason: 'AFTER_BLOCK',
        message: 'Blocked after LLM call',
      );
    }
    return const LlmHookAfterKeep();
  }
}

Directory _createTempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() async {
    for (var i = 0; i < 8 && dir.existsSync(); i++) {
      try {
        dir.deleteSync(recursive: true);
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });
  return dir;
}

List<Map<String, dynamic>> _readJsonl(File file) {
  if (!file.existsSync()) {
    return const <Map<String, dynamic>>[];
  }
  return file
      .readAsLinesSync()
      .where((line) => line.trim().isNotEmpty)
      .map((line) => Map<String, dynamic>.from(jsonDecode(line) as Map))
      .toList(growable: false);
}

Future<({
  SyscallResult<Map<String, dynamic>> result,
  List<Map<String, dynamic>> llmIoRecords,
  _RecordingHook hook,
})> _dispatchLlmChat({
  required LlmRouter router,
  required Map<String, dynamic> args,
  bool blockBefore = false,
  bool blockAfter = false,
}) async {
  final tempDir = _createTempDir('fm_wp2_effort_router_');
  final redactor = SecretRedactor();
  final auditLogger = AuditLogger(
    workspaceHostRoot: tempDir.path,
    sessionId: 'sess_effort_test',
    redactor: redactor,
  );
  final hook = _RecordingHook(
    blockBefore: blockBefore,
    blockAfter: blockAfter,
  );
  final processTable = KernelProcessTable.stage2();
  final memory = VirtualContextMemory(
    sessionId: 'sess_effort_test',
    systemInstruction: PinnedSystemInstruction(
      instruction: 'sys',
      tools: const <SyscallToolSchema>[],
    ),
  );
  memory.appendUserTurn('hello');
  final pcb = ProcessControlBlock(
    pid: 1,
    name: 'lead',
    ring: ProtectionRing.ring2,
    state: ProcessState.running,
    cspace: CapabilityTable.stage2LeadAgent(),
    namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
    quota: const ResourceQuota(
      maxTotalTokens: 100000,
      maxUncachedPromptTokens: 100000,
    ),
    memory: memory,
  );
  processTable.registerProcess(pcb);
  final capHandle = pcb.cspace.entries.first.handle;
  final gate = SyscallGate(
    processTable: processTable,
    approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
    ioCapper: IoPayloadCapper(
      config: const IoCapConfig(),
      workspaceHostRoot: tempDir.path,
    ),
    auditLogger: auditLogger,
    redactor: redactor,
  );
  gate.registerSyscall(
    buildLlmChatSyscallDefinition(
      router: router,
      auditLogger: auditLogger,
      llmHooks: <LlmHook>[hook],
    ),
  );

  final res = await gate.invoke(
    SyscallContext(
      pid: pcb.pid,
      capHandle: capHandle,
      sessionId: 'sess_effort_test',
    ),
    SyscallRequest(
      name: 'sys_llm_chat',
      args: args,
    ),
  );
  await auditLogger.flush();
  return (
    result: res,
    llmIoRecords: _readJsonl(File(auditLogger.llmIoLogPath)),
    hook: hook,
  );
}

void main() {
  group('sys_llm_chat reasoningEffort validation, hooks & audit [D-1004]', () {
    test(
      'rejects invalid reasoningEffort tokens and non-strings with EINVAL and zero side effects',
      () async {
        final driver = _CapturingDriver(providerId: LlmProviderId.openai);
        final router = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{LlmProviderId.openai: driver},
        );

        for (final invalid in <Object>[
          'none',
          'turbo',
          'ultra',
          123,
          true,
          <String>[],
        ]) {
          final out = await _dispatchLlmChat(
            router: router,
            args: <String, dynamic>{
              'model': 'openai/gpt-5.4',
              'reasoningEffort': invalid,
            },
          );
          expect(out.result.ok, isFalse, reason: 'Expected EINVAL for $invalid');
          expect(out.result.error!.code, equals(SyscallErrorCode.einval));
          expect(out.result.error!.reason, equals('INVALID_REASONING_EFFORT'));
          expect(driver.receivedRequests, isEmpty);
          expect(out.hook.beforeContexts, isEmpty);
          expect(out.hook.afterContexts, isEmpty);
          expect(out.llmIoRecords, isEmpty);
        }
      },
    );

    test(
      'treats omitted, empty string, and "default" as null across request, hooks, and omits audit keys',
      () async {
        final driver = _CapturingDriver(providerId: LlmProviderId.openai);
        final router = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{LlmProviderId.openai: driver},
        );

        final inputs = <Map<String, dynamic>>[
          <String, dynamic>{'model': 'openai/gpt-5.4'},
          <String, dynamic>{'model': 'openai/gpt-5.4', 'reasoningEffort': null},
          <String, dynamic>{'model': 'openai/gpt-5.4', 'reasoningEffort': '   '},
          <String, dynamic>{
            'model': 'openai/gpt-5.4',
            'reasoningEffort': 'DEFAULT',
          },
        ];

        for (final args in inputs) {
          final out = await _dispatchLlmChat(router: router, args: args);
          expect(out.result.ok, isTrue, reason: '${out.result.error}');
          expect(driver.receivedRequests.last.reasoningEffort, isNull);
          expect(out.hook.beforeContexts.single.reasoningEffort, isNull);
          expect(out.hook.afterContexts.single.reasoningEffort, isNull);
          expect(out.llmIoRecords, hasLength(1));
          final audit = out.llmIoRecords.single;
          expect(audit.containsKey('requestedReasoningEffort'), isFalse);
          expect(audit.containsKey('effectiveReasoningEffort'), isFalse);
          expect(audit.containsKey('reasoningEffortShifted'), isFalse);
        }
      },
    );

    test(
      'records requested, effective, and shifted reasoningEffort on all 6 audit paths',
      () async {
        // 1. Success path with shift (openai/o3 + minimal -> low)
        final successDriver = _CapturingDriver(
          providerId: LlmProviderId.openai,
          mode: _DriverMode.success,
        );
        final successRouter = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: successDriver,
          },
        );
        final okOut = await _dispatchLlmChat(
          router: successRouter,
          args: const <String, dynamic>{
            'model': 'openai/o3',
            'reasoningEffort': 'minimal',
          },
        );
        expect(okOut.result.ok, isTrue);
        expect(
          successDriver.receivedRequests.single.reasoningEffort,
          equals(ReasoningEffort.minimal),
        );
        expect(
          okOut.hook.beforeContexts.single.reasoningEffort,
          equals(ReasoningEffort.minimal),
        );
        expect(
          okOut.hook.afterContexts.single.reasoningEffort,
          equals(ReasoningEffort.minimal),
        );
        expect(okOut.llmIoRecords.single['requestedReasoningEffort'], 'minimal');
        expect(okOut.llmIoRecords.single['effectiveReasoningEffort'], 'low');
        expect(okOut.llmIoRecords.single['reasoningEffortShifted'], isTrue);

        // 2. beforeLlmRequest block
        final beforeBlockOut = await _dispatchLlmChat(
          router: successRouter,
          args: const <String, dynamic>{
            'model': 'openai/gpt-4o',
            'reasoningEffort': 'high',
          },
          blockBefore: true,
        );
        expect(beforeBlockOut.result.ok, isFalse);
        expect(
          beforeBlockOut.llmIoRecords.single['requestedReasoningEffort'],
          'high',
        );
        expect(
          beforeBlockOut.llmIoRecords.single['effectiveReasoningEffort'],
          'omitted',
        );
        expect(
          beforeBlockOut.llmIoRecords.single['reasoningEffortShifted'],
          isTrue,
        );

        // 3. afterLlmResponse block
        final afterBlockOut = await _dispatchLlmChat(
          router: successRouter,
          args: const <String, dynamic>{
            'model': 'openai/gpt-5.4',
            'reasoningEffort': 'off',
          },
          blockAfter: true,
        );
        expect(afterBlockOut.result.ok, isFalse);
        expect(
          afterBlockOut.llmIoRecords.single['requestedReasoningEffort'],
          'off',
        );
        expect(
          afterBlockOut.llmIoRecords.single['effectiveReasoningEffort'],
          'none',
        );
        expect(
          afterBlockOut.llmIoRecords.single['reasoningEffortShifted'],
          isFalse,
        );

        // 4. LlmDriverException path
        final errRouter = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: _CapturingDriver(
              providerId: LlmProviderId.openai,
              mode: _DriverMode.driverException,
            ),
          },
        );
        final driverErrOut = await _dispatchLlmChat(
          router: errRouter,
          args: const <String, dynamic>{
            'model': 'openai/gpt-5.4-pro',
            'reasoningEffort': 'off',
          },
        );
        expect(driverErrOut.result.ok, isFalse);
        expect(
          driverErrOut.llmIoRecords.single['requestedReasoningEffort'],
          'off',
        );
        expect(
          driverErrOut.llmIoRecords.single['effectiveReasoningEffort'],
          'medium',
        );
        expect(
          driverErrOut.llmIoRecords.single['reasoningEffortShifted'],
          isTrue,
        );

        // 5. Generic exception path
        final genericRouter = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: _CapturingDriver(
              providerId: LlmProviderId.openai,
              mode: _DriverMode.genericException,
            ),
          },
        );
        final genericErrOut = await _dispatchLlmChat(
          router: genericRouter,
          args: const <String, dynamic>{
            'model': 'openai/gpt-5.4',
            'reasoningEffort': 'xhigh',
          },
        );
        expect(genericErrOut.result.ok, isFalse);
        expect(
          genericErrOut.llmIoRecords.single['requestedReasoningEffort'],
          'xhigh',
        );
        expect(
          genericErrOut.llmIoRecords.single['effectiveReasoningEffort'],
          'xhigh',
        );
        expect(
          genericErrOut.llmIoRecords.single['reasoningEffortShifted'],
          isFalse,
        );

        // 6. Empty stream path
        final emptyRouter = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: _CapturingDriver(
              providerId: LlmProviderId.openai,
              mode: _DriverMode.emptyStream,
            ),
          },
        );
        final emptyOut = await _dispatchLlmChat(
          router: emptyRouter,
          args: const <String, dynamic>{
            'model': 'openai/gpt-5.4',
            'reasoningEffort': 'high',
          },
        );
        expect(emptyOut.result.ok, isFalse);
        expect(
          emptyOut.llmIoRecords.single['requestedReasoningEffort'],
          'high',
        );
        expect(
          emptyOut.llmIoRecords.single['effectiveReasoningEffort'],
          'high',
        );
        expect(
          emptyOut.llmIoRecords.single['reasoningEffortShifted'],
          isFalse,
        );
      },
    );

    test(
      'resolveReasoningEffortStatic never issues HTTP and audit reflects warm Ollama /api/show cache',
      () async {
        var httpCalls = 0;
        final mockClient = MockClient.streaming((request, bodyStream) async {
          httpCalls++;
          final bodyBytes = await bodyStream.toBytes();
          final decoded =
              jsonDecode(utf8.decode(bodyBytes)) as Map<String, dynamic>;
          if (request.url.path.endsWith('/api/show')) {
            expect(decoded['model'], equals('custom-thinker:8b'));
            final payload = jsonEncode(<String, dynamic>{
              'thinking': <String, dynamic>{
                'values': <Object>['low', 'medium', 'high'],
              },
            });
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode(payload)),
              200,
            );
          }
          if (request.url.path.endsWith('/api/chat')) {
            expect(decoded['think'], equals('high'));
            final ndjson = '${jsonEncode(<String, dynamic>{
              'message': <String, dynamic>{'role': 'assistant', 'content': 'done'},
              'done': true,
              'prompt_eval_count': 12,
              'eval_count': 4,
            })}\n';
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode(ndjson)),
              200,
            );
          }
          fail('Unexpected endpoint: ${request.url}');
        });

        final ollamaDriver = OllamaDriver.local(
          baseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
        );
        final router = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: ollamaDriver,
          },
        );
        final model =
            ModelIdentifier.parse('local-ollama/custom-thinker:8b').value!;

        // Before any chatStream call, resolveReasoningEffortStatic issues 0 HTTP and uses static fallback (booleanOnly -> true)
        final staticBefore = router.resolveReasoningEffortStatic(
          model,
          ReasoningEffort.high,
        );
        expect(httpCalls, equals(0));
        expect(
          staticBefore.action,
          equals(ReasoningEffortWireAction.sendBoolean),
        );
        expect(staticBefore.wireValue, equals(true));
        expect(staticBefore.shifted, isTrue);

        // After sys_llm_chat warms /api/show cache, audit record reflects dynamic levels ['low','medium','high'] -> 'high' (shifted: false)
        final out = await _dispatchLlmChat(
          router: router,
          args: const <String, dynamic>{
            'model': 'local-ollama/custom-thinker:8b',
            'reasoningEffort': 'high',
          },
        );
        expect(out.result.ok, isTrue, reason: '${out.result.error}');
        expect(httpCalls, equals(2)); // 1 /api/show + 1 /api/chat
        final audit = out.llmIoRecords.single;
        expect(audit['requestedReasoningEffort'], equals('high'));
        expect(audit['effectiveReasoningEffort'], equals('high'));
        expect(audit['reasoningEffortShifted'], isFalse);

        // Subsequent static call hits warm cache with 0 additional HTTP
        final staticAfter = router.resolveReasoningEffortStatic(
          model,
          ReasoningEffort.max,
        );
        expect(httpCalls, equals(2));
        expect(
          staticAfter.action,
          equals(ReasoningEffortWireAction.sendEffort),
        );
        expect(staticAfter.wireValue, equals('high'));
        expect(staticAfter.shifted, isTrue);
      },
    );
  });
}
