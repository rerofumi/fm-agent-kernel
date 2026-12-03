import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._handlers);

  final List<Stream<LlmStreamEvent> Function(LlmChatRequest request)> _handlers;
  int callCount = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.openaiCompat;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) {
    final idx = callCount++;
    final handler = idx < _handlers.length ? _handlers[idx] : _handlers.last;
    return handler(request);
  }
}

Stream<LlmStreamEvent> _successStream(String content) async* {
  yield LlmTextDelta(content);
  yield LlmDoneEvent(
    LlmChatResponse(
      content: content,
      usage: const LlmUsageTelemetry(
        promptTokens: 100,
        completionTokens: 20,
        totalTokens: 120,
        durationMs: 12,
      ),
      finishReason: 'stop',
      endpoint: 'http://127.0.0.1:11838/v1/chat/completions',
    ),
  );
}

Stream<LlmStreamEvent> _errorStream(SyscallError error) async* {
  throw LlmDriverException(error);
}

({
  SyscallGate gate,
  SyscallContext ctx,
  Directory tempDir,
}) _createHarness({
  required LlmDriver driver,
  LlmRetryPolicy retryPolicy = const LlmRetryPolicy(),
  LlmRetryObserver? onRetry,
  Future<void> Function(Duration delay)? retrySleep,
  ProviderExecutionQueue? executionQueue,
  CancellationToken? cancelToken,
}) {
  final tempDir = createTempTestDir('fm_llm_retry_test_');
  final redactor = SecretRedactor();
  final auditLogger = AuditLogger(
    workspaceHostRoot: tempDir.path,
    sessionId: 'sess_retry_test',
    redactor: redactor,
    sink: FileAuditLogSink(workspaceHostRoot: tempDir.path),
  );
  final router = LlmRouter(
    drivers: <LlmProviderId, LlmDriver>{driver.providerId: driver},
    executionQueue: executionQueue,
  );
  final processTable = KernelProcessTable();
  final pcb = ProcessControlBlock(
    pid: 1,
    name: 'lead-agent',
    ring: ProtectionRing.ring2,
    cspace: CapabilityTable.stage1LeadAgent(),
    quota: ResourceQuota.stage1Default,
    namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
    memory: VirtualContextMemory(
      sessionId: 'sess_retry_test',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'System',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  )..memory.ephemeralSegment.currentUserInput = 'Run task';
  processTable.registerProcess(pcb);

  final gate = SyscallGate(
    processTable: processTable,
    approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
    ioCapper: IoPayloadCapper(
      workspaceHostRoot: tempDir.path,
      config: const IoCapConfig(),
    ),
    auditLogger: auditLogger,
    redactor: redactor,
  );
  gate.registerSyscall(
    buildLlmChatSyscallDefinition(
      router: router,
      auditLogger: auditLogger,
      executionQueue: executionQueue,
      retryPolicy: retryPolicy,
      onRetry: onRetry,
      retrySleep: retrySleep,
    ),
  );

  final ctx = SyscallContext(
    pid: 1,
    capHandle: const CapHandle('cap_workspace_rw'),
    sessionId: 'sess_retry_test',
    cancelToken: cancelToken,
  );

  return (gate: gate, ctx: ctx, tempDir: tempDir);
}

void main() {
  group('LlmRetryPolicy classification', () {
    const policy = LlmRetryPolicy();

    test('retries transient recoverable provider and timeout errors', () {
      final retryableErrors = <SyscallError>[
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_TOOL_ARGUMENTS',
          message: 'Invalid tool call JSON arguments for "sys_spawn"',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_RESPONSE_FORMAT',
          message: 'Invalid JSON response',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'EMPTY_STREAM',
          message: 'Stream completed without done event',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'RATE_LIMITED',
          message: 'HTTP 429',
          recoverable: true,
          details: <String, dynamic>{'statusCode': 429},
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_ERROR',
          message: 'HTTP 503',
          recoverable: true,
          details: <String, dynamic>{'statusCode': 503},
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_UNREACHABLE',
          message: 'SocketException',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.etimedout,
          reason: 'PROVIDER_TIMEOUT',
          message: 'Timed out',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'HTTP_408',
          message: 'Request Timeout',
          recoverable: true,
          details: <String, dynamic>{'statusCode': 408},
        ),
      ];

      for (final err in retryableErrors) {
        expect(
          policy.shouldRetry(err),
          isTrue,
          reason: 'Expected ${err.code.codeName}/${err.reason} to be retryable',
        );
      }
    });

    test('does not retry non-recoverable, cancelled, auth, or bad-request errors', () {
      final nonRetryableErrors = <SyscallError>[
        const SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'Cancelled',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'AUTH_FAILED',
          message: 'HTTP 401',
          recoverable: false,
          details: <String, dynamic>{'statusCode': 401},
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_BAD_REQUEST',
          message: 'HTTP 400',
          recoverable: false,
          details: <String, dynamic>{'statusCode': 400},
        ),
        const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNREGISTERED_PROVIDER',
          message: 'No driver',
          recoverable: true,
        ),
        const SyscallError(
          code: SyscallErrorCode.edquot,
          reason: 'QUOTA_EXCEEDED',
          message: 'Quota exceeded',
          recoverable: false,
        ),
        const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_TOOL_ARGUMENTS',
          message: 'Explicitly non-recoverable',
          recoverable: false,
        ),
      ];

      for (final err in nonRetryableErrors) {
        expect(
          policy.shouldRetry(err),
          isFalse,
          reason:
              'Expected ${err.code.codeName}/${err.reason} not to be retryable',
        );
      }

      const disabled = LlmRetryPolicy.disabled();
      expect(
        disabled.shouldRetry(
          const SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_TOOL_ARGUMENTS',
            message: 'Malformed tool args',
            recoverable: true,
          ),
        ),
        isFalse,
      );
    });

    test('delayForRetry clamps out-of-range indices and handles empty list', () {
      const policy = LlmRetryPolicy(
        maxRetries: 3,
        retryDelaysMs: <int>[100, 300],
      );
      expect(policy.delayForRetry(0), const Duration(milliseconds: 100));
      expect(policy.delayForRetry(1), const Duration(milliseconds: 300));
      expect(policy.delayForRetry(2), const Duration(milliseconds: 300));
      expect(policy.delayForRetry(-1), const Duration(milliseconds: 100));

      const zeroDelay = LlmRetryPolicy(maxRetries: 2, retryDelaysMs: <int>[]);
      expect(zeroDelay.delayForRetry(0), Duration.zero);
    });
  });

  group('LlmChatSyscallExecutor retry loop', () {
    test('retries INVALID_TOOL_ARGUMENTS and succeeds on second attempt', () async {
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_TOOL_ARGUMENTS',
                message:
                    'Invalid tool call JSON arguments for "sys_spawn": FormatException: Unexpected end of input',
                recoverable: true,
              ),
            ),
        (_) => _successStream('recovered response'),
      ]);

      final retries = <LlmRetryEvent>[];
      final sleeps = <Duration>[];
      final h = _createHarness(
        driver: driver,
        retryPolicy: const LlmRetryPolicy(
          maxRetries: 2,
          retryDelaysMs: <int>[50, 150],
        ),
        onRetry: retries.add,
        retrySleep: (d) async => sleeps.add(d),
      );

      final res = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!['content'], 'recovered response');
      expect(driver.callCount, 2);
      expect(retries, hasLength(1));
      expect(retries.single.attempt, 1);
      expect(retries.single.maxAttempts, 3);
      expect(retries.single.delay, const Duration(milliseconds: 50));
      expect(retries.single.error.reason, 'INVALID_TOOL_ARGUMENTS');
      expect(sleeps, <Duration>[const Duration(milliseconds: 50)]);

      final llmIoFile = File(
        '${h.tempDir.path}/.agent_os/logs/sess_retry_test/llm_io.jsonl',
      );
      final lines = llmIoFile.readAsLinesSync();
      expect(lines, hasLength(1));
      final record = jsonDecode(lines.single) as Map<String, dynamic>;
      expect(record['ok'], isTrue);
      expect(
        (record['responseDebug'] as Map<String, dynamic>)['retryAttempts'],
        1,
      );
    });

    test('retries EMPTY_STREAM and recovers on subsequent attempt', () async {
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => const Stream<LlmStreamEvent>.empty(),
        (_) => _successStream('after empty stream'),
      ]);

      final h = _createHarness(
        driver: driver,
        retryPolicy: const LlmRetryPolicy(
          maxRetries: 2,
          retryDelaysMs: <int>[10],
        ),
        retrySleep: (_) async {},
      );

      final res = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!['content'], 'after empty stream');
      expect(driver.callCount, 2);
    });

    test('exhausts maxRetries and returns last error with audit retryAttempts', () async {
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_TOOL_ARGUMENTS',
                message: 'attempt 1 bad json',
                recoverable: true,
              ),
            ),
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_TOOL_ARGUMENTS',
                message: 'attempt 2 bad json',
                recoverable: true,
              ),
            ),
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_TOOL_ARGUMENTS',
                message: 'attempt 3 bad json',
                recoverable: true,
              ),
            ),
      ]);

      final sleeps = <Duration>[];
      final h = _createHarness(
        driver: driver,
        retryPolicy: const LlmRetryPolicy(
          maxRetries: 2,
          retryDelaysMs: <int>[25, 75],
        ),
        retrySleep: (d) async => sleeps.add(d),
      );

      final res = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.reason, 'INVALID_TOOL_ARGUMENTS');
      expect(res.error!.message, contains('attempt 3 bad json'));
      expect(driver.callCount, 3);
      expect(
        sleeps,
        <Duration>[
          const Duration(milliseconds: 25),
          const Duration(milliseconds: 75),
        ],
      );

      final llmIoFile = File(
        '${h.tempDir.path}/.agent_os/logs/sess_retry_test/llm_io.jsonl',
      );
      final record =
          jsonDecode(llmIoFile.readAsLinesSync().single) as Map<String, dynamic>;
      expect(record['ok'], isFalse);
      expect(
        (record['responseDebug'] as Map<String, dynamic>)['retryAttempts'],
        2,
      );
    });

    test('does not retry non-retryable AUTH_FAILED error', () async {
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'AUTH_FAILED',
                message: 'HTTP 401 Unauthorized',
                recoverable: false,
                details: <String, dynamic>{'statusCode': 401},
              ),
            ),
        (_) => _successStream('should not reach'),
      ]);

      final h = _createHarness(
        driver: driver,
        retryPolicy: const LlmRetryPolicy(
          maxRetries: 2,
          retryDelaysMs: <int>[10],
        ),
        retrySleep: (_) async {},
      );

      final res = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.reason, 'AUTH_FAILED');
      expect(driver.callCount, 1);
    });

    test('aborts immediately with ECANCELLED when cancelled during retry backoff', () async {
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'RATE_LIMITED',
                message: 'HTTP 429',
                recoverable: true,
                details: <String, dynamic>{'statusCode': 429},
              ),
            ),
        (_) => _successStream('should not run'),
      ]);

      final cancelSource = CancellationTokenSource();
      final sleepStarted = Completer<void>();
      final neverFinish = Completer<void>();

      final h = _createHarness(
        driver: driver,
        retryPolicy: const LlmRetryPolicy(
          maxRetries: 2,
          retryDelaysMs: <int>[5000],
        ),
        cancelToken: cancelSource.token,
        retrySleep: (_) {
          sleepStarted.complete();
          return neverFinish.future;
        },
      );

      final future = h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      await sleepStarted.future;
      cancelSource.cancel('user aborted');
      final res = await future;

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.ecancelled);
      expect(driver.callCount, 1);
    });

    test('releases ProviderExecutionQueue lease during retry backoff', () async {
      final queue = ProviderExecutionQueue(
        configuredMaxConcurrency: const <String, int>{'openai-compat': 1},
      );
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_TOOL_ARGUMENTS',
                message: 'malformed args',
                recoverable: true,
              ),
            ),
        (_) => _successStream('ok after lease release'),
      ]);

      final sleepStarted = Completer<void>();
      final resumeSleep = Completer<void>();

      final h = _createHarness(
        driver: driver,
        executionQueue: queue,
        retryPolicy: const LlmRetryPolicy(
          maxRetries: 1,
          retryDelaysMs: <int>[100],
        ),
        retrySleep: (_) {
          sleepStarted.complete();
          return resumeSleep.future;
        },
      );

      final future = h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      await sleepStarted.future;
      final otherLease = await queue.acquire(
        providerId: 'openai-compat',
        priority: ExecutionPriority.normal,
      );
      otherLease.release();

      resumeSleep.complete();
      final res = await future;
      expect(res.ok, isTrue);
      expect(res.value!['content'], 'ok after lease release');
      expect(driver.callCount, 2);
    });

    test('LlmRetryPolicy.disabled() performs only a single attempt', () async {
      final driver =
          _ScriptedLlmDriver(<Stream<LlmStreamEvent> Function(LlmChatRequest)>[
        (_) => _errorStream(
              const SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_TOOL_ARGUMENTS',
                message: 'malformed args',
                recoverable: true,
              ),
            ),
        (_) => _successStream('never reached'),
      ]);

      final h = _createHarness(
        driver: driver,
        retryPolicy: const LlmRetryPolicy.disabled(),
      );

      final res = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openai-compat/qwen3.8-flash-next-iq3_xxs',
            'turnIndex': 1,
            'stream': true,
          },
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.reason, 'INVALID_TOOL_ARGUMENTS');
      expect(driver.callCount, 1);
    });
  });
}
