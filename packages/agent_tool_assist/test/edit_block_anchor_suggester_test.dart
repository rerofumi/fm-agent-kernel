import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_tool_assist/agent_tool_assist.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _FakeHostCore implements ServiceHostCore {
  _FakeHostCore(this.eventBus);

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  bool get isDisposed => false;

  @override
  String? get activeWorkspaceCwd => null;

  @override
  String? get activeAgentHomeDir => null;

  @override
  final SystemEventPort eventBus;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {}
}

void main() {
  group('Pillar 1: EditBlockAnchorSuggester (REQ-04, D-4102)', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('tool_assist_anchor_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    SyscallHookContext makeEditContext({
      required VfsNamespace namespace,
      required String path,
      required String oldBlock,
      String syscallName = 'sys_edit_block',
    }) {
      return SyscallHookContext(
        pid: 1,
        ring: ProtectionRing.ring2,
        sessionId: 'sess-anchor',
        syscallName: syscallName,
        args: <String, dynamic>{
          'path': path,
          'oldBlock': oldBlock,
          'newBlock': 'replacement',
        },
        jjContext: JjTxContext(),
        namespace: namespace,
      );
    }

    const notFoundResult = SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.econflict,
        reason: 'TARGET_BLOCK_NOT_FOUND',
        message: 'oldBlock was not found in target file.',
        recoverable: true,
      ),
    );

    test('suggests closest line range and excerpt on whitespace/indentation mismatch', () async {
      final sampleFile = File(p.join(tempRoot.path, 'src', 'app.dart'));
      await sampleFile.parent.create(recursive: true);
      await sampleFile.writeAsString(
        [
          'void main() {',
          '  final title = "Hello";',
          '  final count = computeTotal(items);',
          '  if (count > 0) {',
          '    renderSummary(title, count);',
          '  }',
          '}',
        ].join('\n'),
      );

      final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
      final suggester = EditBlockAnchorSuggester();

      final suggestion = await suggester.suggest(
        makeEditContext(
          namespace: ns,
          path: '/workspace/src/app.dart',
          oldBlock:
              'final   count = computeTotal(items);\nif (count > 0) {\nrenderSummary(title, count);',
        ),
        notFoundResult,
      );

      expect(suggestion, isNotNull);
      expect(suggestion!.virtualPath, equals('/workspace/src/app.dart'));
      expect(suggestion.score, greaterThanOrEqualTo(0.45));
      expect(suggestion.startLine, lessThanOrEqualTo(3));
      expect(suggestion.endLine, greaterThanOrEqualTo(5));
      expect(
        suggestion.hint,
        contains('Closest match in /workspace/src/app.dart'),
      );
      expect(suggestion.hint, contains('renderSummary(title, count);'));
      final ta = suggestion.details['toolAssist'] as Map<String, dynamic>;
      expect(ta['kind'], equals('edit_block_fuzzy_anchor'));
      expect(ta['path'], equals('/workspace/src/app.dart'));
      expect(ta['startLine'], equals(suggestion.startLine));
      expect(ta['endLine'], equals(suggestion.endLine));
    });

    test('suggests closest match on 1-line drift in multi-line block and breaks ties to earlier line', () async {
      final sampleFile = File(p.join(tempRoot.path, 'dup.dart'));
      await sampleFile.writeAsString(
        [
          'int first() {',
          '  final alpha = 1;',
          '  final beta = 2;',
          '  return alpha + beta;',
          '}',
          'int second() {',
          '  final alpha = 1;',
          '  final beta = 2;',
          '  return alpha + beta;',
          '}',
        ].join('\n'),
      );

      final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
      final suggester = EditBlockAnchorSuggester();

      final suggestion = await suggester.suggest(
        makeEditContext(
          namespace: ns,
          path: '/workspace/dup.dart',
          oldBlock:
              '  final alpha = 1;\n  final beta = 999;\n  return alpha + beta;',
        ),
        notFoundResult,
      );

      expect(suggestion, isNotNull);
      expect(suggestion!.score, greaterThanOrEqualTo(0.45));
      expect(suggestion.startLine, equals(1));
    });

    test('redacts secrets in excerpt and hint via SecretRedactor', () async {
      const fakeOpenAiKey = 'sk-proj-1234567890abcdefghijklmnop';
      const fakeBearerToken = 'Bearer eyJhbGciOiJIUzI1NiJ9.secretpayload.sig';
      const fakeCustomSecret = 'my-super-secret-custom-token-987654';
      final sampleFile = File(p.join(tempRoot.path, 'config.dart'));
      await sampleFile.writeAsString(
        [
          'const serviceName = "demo";',
          'const apiKey = "$fakeOpenAiKey";',
          'const authHeader = "$fakeBearerToken";',
          'const customSecret = "$fakeCustomSecret";',
          'const enabled = true;',
        ].join('\n'),
      );

      final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
      final suggester = EditBlockAnchorSuggester(
        redactor: SecretRedactor(
          initialSecrets: const <String>[fakeCustomSecret],
        ),
      );

      final suggestion = await suggester.suggest(
        makeEditContext(
          namespace: ns,
          path: '/workspace/config.dart',
          oldBlock:
              'const   serviceName = "demo";\nconst   apiKey = "$fakeOpenAiKey";',
        ),
        notFoundResult,
      );

      expect(suggestion, isNotNull);
      expect(suggestion!.redactedExcerpt, isNot(contains(fakeOpenAiKey)));
      expect(suggestion.redactedExcerpt, isNot(contains('secretpayload')));
      expect(suggestion.redactedExcerpt, isNot(contains(fakeCustomSecret)));
      expect(suggestion.hint, isNot(contains(fakeOpenAiKey)));
      expect(suggestion.hint, isNot(contains('secretpayload')));
      expect(suggestion.hint, isNot(contains(fakeCustomSecret)));
    });

    test('enforces VFS read boundaries: blocks .env, deniedSubpaths, outside allowedSubpaths, and empty namespace', () async {
      final envFile = File(p.join(tempRoot.path, '.env'));
      await envFile.writeAsString('OPENAI_API_KEY=sk-secret-value\nFOO=bar\n');

      final deniedDir = Directory(p.join(tempRoot.path, 'private'));
      await deniedDir.create(recursive: true);
      final deniedFile = File(p.join(deniedDir.path, 'notes.txt'));
      await deniedFile.writeAsString('secret line 1\nsecret line 2\n');

      final outsideFile = File(p.join(tempRoot.path, 'other', 'file.txt'));
      await outsideFile.parent.create(recursive: true);
      await outsideFile.writeAsString('outside line 1\noutside line 2\n');

      final suggester = EditBlockAnchorSuggester();

      final nsFull = VfsNamespace(
        workspaceHostRoot: tempRoot.path,
        deniedSubpaths: const <String>['/workspace/private'],
      );
      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: nsFull,
            path: '/workspace/.env',
            oldBlock: 'OPENAI_API_KEY=sk-secret-value',
          ),
          notFoundResult,
        ),
        isNull,
      );

      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: nsFull,
            path: '/workspace/private/notes.txt',
            oldBlock: 'secret line 1',
          ),
          notFoundResult,
        ),
        isNull,
      );

      final nsScoped = VfsNamespace(
        workspaceHostRoot: tempRoot.path,
        allowedWorkspaceSubpaths: const <String>['/workspace/src'],
      );
      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: nsScoped,
            path: '/workspace/other/file.txt',
            oldBlock: 'outside line 1',
          ),
          notFoundResult,
        ),
        isNull,
      );

      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: const VfsNamespace.empty(),
            path: '/workspace/other/file.txt',
            oldBlock: 'outside line 1',
          ),
          notFoundResult,
        ),
        isNull,
      );
    });

    test('skips ENOENT, low similarity, binary files, and oversized files', () async {
      final textFile = File(p.join(tempRoot.path, 'unrelated.txt'));
      await textFile.writeAsString('alpha\nbeta\ngamma\n');

      final binaryFile = File(p.join(tempRoot.path, 'bin.dat'));
      await binaryFile.writeAsBytes(<int>[65, 66, 0, 67, 68]);

      final hugeFile = File(p.join(tempRoot.path, 'huge.txt'));
      await hugeFile.writeAsString(
        'a' * (EditBlockAnchorSuggester.maxFileBytes + 10),
      );

      final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
      final suggester = EditBlockAnchorSuggester();

      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: ns,
            path: '/workspace/missing.txt',
            oldBlock: 'alpha',
          ),
          const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'FILE_NOT_FOUND',
              message: 'File not found',
            ),
          ),
        ),
        isNull,
      );

      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: ns,
            path: '/workspace/unrelated.txt',
            oldBlock: 'completely different tokens xyzzy 99999',
          ),
          notFoundResult,
        ),
        isNull,
      );

      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: ns,
            path: '/workspace/bin.dat',
            oldBlock: 'AB',
          ),
          notFoundResult,
        ),
        isNull,
      );

      expect(
        await suggester.suggest(
          makeEditContext(
            namespace: ns,
            path: '/workspace/huge.txt',
            oldBlock: 'aaaa',
          ),
          notFoundResult,
        ),
        isNull,
      );
    });

    test('SyscallGate integration preserves TCB-protected error fields and publishes hint_enriched without raw file content', () async {
      final targetFile = File(p.join(tempRoot.path, 'hello.dart'));
      await targetFile.writeAsString('void greet() {\n  final msg = "hi";\n}\n');

      final bus = SystemEventBus();
      addTearDown(bus.dispose);
      final events = <SystemEvent>[];
      bus.subscribe('tool_assist.*', events.add);

      final service = ToolAssistSystemService();
      service.mountWith(core: _FakeHostCore(bus.scopeFor('tool_assist')));
      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: tempRoot.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );

      final processTable = KernelProcessTable();
      final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
      const rootCap = CapHandle('cap_root');
      final pcb = ProcessControlBlock(
        pid: processTable.allocateNextPid(),
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: rootCap,
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
          ],
        ),
        quota: ResourceQuota.stage1Default,
        namespace: ns,
        memory: VirtualContextMemory(
          sessionId: 'sess-gate-anchor',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);

      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(),
        auditLogger: AuditLogger(
          workspaceHostRoot: tempRoot.path,
          sessionId: 'sess-gate-anchor',
          sink: const NoopAuditLogSink(),
        ),
        hooks: <SyscallHook>[
          ServiceAttributedSyscallHook(
            serviceId: 'tool_assist',
            delegate: contribution.extraSyscallHooks.single,
          ),
        ],
      );
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_edit_block',
          requiredRight: CapRight.writeCow,
          kind: 'edit',
          handler: (_) async => notFoundResult,
        ),
      );

      final res = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: rootCap,
          sessionId: 'sess-gate-anchor',
        ),
        SyscallRequest(
          name: 'sys_edit_block',
          args: const <String, dynamic>{
            'path': '/workspace/hello.dart',
            'oldBlock': 'final   msg = "hi";',
            'newBlock': 'final msg = "hello";',
          },
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.econflict));
      expect(res.error!.reason, equals('TARGET_BLOCK_NOT_FOUND'));
      expect(
        res.error!.message,
        equals('oldBlock was not found in target file.'),
      );
      expect(res.error!.recoverable, isTrue);

      expect(
        res.error!.hint,
        contains('Closest match in /workspace/hello.dart'),
      );
      expect(res.error!.details, contains('toolAssist'));

      expect(events, hasLength(1));
      expect(events.single.topic, equals('tool_assist.hint_enriched'));
      expect(events.single.payload['kind'], equals('edit_block_fuzzy_anchor'));
      expect(
        events.single.payload.toString(),
        isNot(contains('final msg = "hi"')),
      );
    });
  });
}
