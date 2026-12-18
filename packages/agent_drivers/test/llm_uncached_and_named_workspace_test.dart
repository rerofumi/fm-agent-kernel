import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

Directory _createTempDir(String prefix) => createTempTestDir(prefix);

void _initJjRepo(String repoDir) {
  initJjRepoAt(
    repoDir,
    userName: 'WP2 Test',
    userEmail: 'wp2@example.com',
    initialFiles: const <String, String>{'README.md': '# Test Repo\n'},
  );
  mustRunJjSync(repoDir, const <String>['describe', '-m', 'initial seed']);
  mustRunJjSync(repoDir, const <String>['new', '-m', 'working copy']);
}

LlmDriver _fixedUsageLlmDriver(LlmUsageTelemetry usage) {
  return FakeLlmDriver(
    onChat: (_, _) => <LlmStreamEvent>[
      LlmDoneEvent(
        LlmChatResponse(
          content: 'ok',
          usage: usage,
          finishReason: 'stop',
          endpoint: 'http://127.0.0.1:11434/api/chat',
        ),
      ),
    ],
  );
}

class _BlockingAfterLlmHook extends BaseLlmHook {
  @override
  String get name => 'test_blocking_after_hook';

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async {
    return const LlmHookAfterBlock(
      reason: 'TEST_AFTER_BLOCK',
      message: 'Blocked after inference',
    );
  }
}

void main() {
  group('JjDriver.allocateNamedWorkspace & SysExecClassifier [D-904], [D-905]', () {
    test('allocateNamedWorkspace prevents main @ empty advancement and skips missing dart executable safely', () async {
      final repoDir = _createTempDir('fm_wp2_card_ws_');
      _initJjRepo(repoDir.path);
      File(p.join(repoDir.path, 'pubspec.yaml')).writeAsStringSync(
        'name: sample_pkg\nenvironment:\n  sdk: ^3.10.0\n',
      );
      final env = JjDriver.buildNonInteractiveEnvironment();
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'describe', '-m', 'add pubspec'],
        workingDirectory: repoDir.path,
        environment: env,
      );
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'new', '-m', 'empty main wc'],
        workingDirectory: repoDir.path,
        environment: env,
      );

      final beforeWc = Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: repoDir.path,
        environment: env,
      );
      final beforeParent = Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@-',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: repoDir.path,
        environment: env,
      );
      final wcBeforeId = (beforeWc.stdout as String).trim();
      final parentBeforeId = (beforeParent.stdout as String).trim();

      final driver = JjDriver.forWorkspace(repoDir.path);
      final allocRes = await driver.allocateNamedWorkspace(
        workspaceName: 'ws-card-card_no_advance',
        workspaceRoot: p.join(
          repoDir.path,
          '.agent_os',
          'ws',
          'card_card_no_advance',
        ),
        description: 'card(card_no_advance): test',
        resolvePubOffline: true,
        // Simulate SDK-excluded AOT environment where `dart` is absent from PATH.
        dartExecutable: 'nonexistent_dart_binary_for_aot_test',
      );
      expect(allocRes.ok, isTrue, reason: '${allocRes.error}');
      final ws = allocRes.value!;
      expect(ws.workspaceName, equals('ws-card-card_no_advance'));
      expect(ws.baseChangeId, equals(parentBeforeId));
      expect(Directory(ws.workspaceRoot).existsSync(), isTrue);

      // Verify main `@` did NOT advance!
      final afterWc = Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: repoDir.path,
        environment: env,
      );
      expect((afterWc.stdout as String).trim(), equals(wcBeforeId));
    });

    test('SysExecClassifier.validateCommandAcl honors readOnlyExceptionSubpaths for board artifacts', () {
      final rootDir = _createTempDir('fm_wp2_exec_acl_');
      Directory(p.join(rootDir.path, 'board', 'cards', 'card_01', 'artifacts'))
          .createSync(recursive: true);
      File(p.join(rootDir.path, 'board', 'cards', 'card_01', 'card.md'))
          .writeAsStringSync('card content\n');

      final ns = VfsNamespace(
        workspaceHostRoot: rootDir.path,
        readOnlySubpaths: const <String>['/workspace/board'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/board/cards/*/artifacts',
        ],
      );
      final classifier = SysExecClassifier(namespace: ns);

      // Writing to card.md via -o is rejected.
      final cardWriteErr = classifier.validateCommandAcl(
        command: 'custom_tool',
        args: const <String>['-o', 'board/cards/card_01/card.md'],
        workingVirtualDir: '/workspace',
      );
      expect(cardWriteErr, isNotNull);
      expect(cardWriteErr!.code, equals(SyscallErrorCode.eacces));
      expect(cardWriteErr.reason, equals('READ_ONLY_SUBPATH'));

      // Writing to artifacts/report.md via -o is permitted.
      final artifactWriteErr = classifier.validateCommandAcl(
        command: 'custom_tool',
        args: const <String>['-o', 'board/cards/card_01/artifacts/report.md'],
        workingVirtualDir: '/workspace',
      );
      expect(artifactWriteErr, isNull);

      // In-place `dart format` with workingVirtualDir inside read-only board dir is rejected.
      final inPlaceErr = classifier.validateCommandAcl(
        command: 'dart',
        args: const <String>['format', '.'],
        workingVirtualDir: '/workspace/board/cards/card_01',
      );
      expect(inPlaceErr, isNotNull);
      expect(inPlaceErr!.code, equals(SyscallErrorCode.eacces));
      expect(inPlaceErr.reason, equals('READ_ONLY_SUBPATH'));
    });
  });

  group('LlmRouter uncachedPromptTokens accounting [D-907]', () {
    Future<({QuotaConsumption usage, SyscallResult<Map<String, dynamic>> res})>
        runLlmCall(
      LlmUsageTelemetry telemetry, {
      List<LlmHook> hooks = const <LlmHook>[],
    }) async {
      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.localOllama: _fixedUsageLlmDriver(telemetry),
        },
      );
      final auditDir = _createTempDir('fm_wp2_llm_audit_');
      final redactor = SecretRedactor();
      final auditLogger = AuditLogger(
        workspaceHostRoot: auditDir.path,
        sessionId: 'sess_llm_test',
        redactor: redactor,
      );
      final processTable = KernelProcessTable.stage2();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        state: ProcessState.running,
        cspace: CapabilityTable.stage2LeadAgent(),
        namespace: VfsNamespace(workspaceHostRoot: auditDir.path),
        quota: const ResourceQuota(
          maxTotalTokens: 100000,
          maxUncachedPromptTokens: 100000,
        ),
        memory: VirtualContextMemory(
          sessionId: 'sess_llm_test',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);
      final capHandle = pcb.cspace.entries.first.handle;
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: auditDir.path,
        ),
        auditLogger: auditLogger,
        redactor: redactor,
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
          llmHooks: hooks,
        ),
      );
      final res = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capHandle,
          sessionId: 'sess_llm_test',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'local-ollama/gemma4:12b',
            'turnIndex': 0,
          },
        ),
      );
      return (usage: pcb.quotaUsage, res: res);
    }

    test('computes uncachedPromptTokens = promptTokens - cachedTokens', () async {
      final out = await runLlmCall(
        const LlmUsageTelemetry(
          promptTokens: 2000,
          completionTokens: 500,
          cachedTokens: 1200,
          costMicroUsd: 3000,
          durationMs: 10,
        ),
      );
      expect(out.res.ok, isTrue);
      expect(out.usage.totalTokensUsed, equals(2500));
      expect(out.usage.uncachedPromptTokensUsed, equals(800));
      expect(out.usage.costMicroUsdUsed, equals(3000));
      expect(
        (out.res.value!['usage'] as Map<String, dynamic>)['uncachedPromptTokens'],
        equals(800),
      );
    });

    test('clamps uncachedPromptTokens to 0 when cachedTokens > promptTokens', () async {
      final out = await runLlmCall(
        const LlmUsageTelemetry(
          promptTokens: 2000,
          completionTokens: 100,
          cachedTokens: 3000,
          durationMs: 10,
        ),
      );
      expect(out.res.ok, isTrue);
      expect(out.usage.uncachedPromptTokensUsed, equals(0));
      expect(
        (out.res.value!['usage'] as Map<String, dynamic>)['uncachedPromptTokens'],
        equals(0),
      );
    });

    test('treats negative cachedTokens as 0 and still records uncachedPromptTokens on LlmHookAfterBlock', () async {
      final out = await runLlmCall(
        const LlmUsageTelemetry(
          promptTokens: 1500,
          completionTokens: 200,
          cachedTokens: -50,
          costMicroUsd: 400,
          durationMs: 10,
        ),
        hooks: <LlmHook>[_BlockingAfterLlmHook()],
      );
      expect(out.res.ok, isFalse);
      expect(out.res.error!.reason, equals('HOOK_BLOCKED'));
      expect(out.usage.totalTokensUsed, equals(1700));
      expect(out.usage.uncachedPromptTokensUsed, equals(1500));
      expect(out.usage.costMicroUsdUsed, equals(400));
    });
  });

}
