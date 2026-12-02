import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('SecretRedactor sorted cache invalidation [D-1201]', () {
    test('invalidates cache on new registerSecret so longer superset secret wins',
        () {
      final redactor = SecretRedactor(initialSecrets: const <String>['secret1234']);

      // Populate _sortedSecretsCache before adding longer secret.
      expect(
        redactor.redactString('first=secret1234'),
        equals('first=<REDACTED>'),
      );

      // Register a longer secret that contains the shorter secret as a prefix.
      redactor.registerSecret('secret1234_longer_token');
      // Duplicate registration should remain safe and idempotent.
      redactor.registerSecret('secret1234_longer_token');

      expect(
        redactor.redactString('second=secret1234_longer_token'),
        equals('second=<REDACTED>'),
      );
      expect(
        redactor.redactString('both=secret1234 and secret1234_longer_token'),
        equals('both=<REDACTED> and <REDACTED>'),
      );
    });
  });

  group('AuditLogger poisoning recovery & SyscallGate resilience [D-1203]', () {
    late Directory workspaceDir;

    setUp(() {
      workspaceDir = Directory.systemTemp.createTempSync('audit_resilience_');
    });

    tearDown(() {
      if (workspaceDir.existsSync()) {
        workspaceDir.deleteSync(recursive: true);
      }
    });

    test('AuditLogger recovers _writeChain after a transient write failure',
        () async {
      var attempt = 0;
      final logger = AuditLogger(
        workspaceHostRoot: workspaceDir.path,
        sessionId: 'sess_recover_01',
        writeLineOverride: (String filePath, String line) async {
          attempt += 1;
          if (attempt == 1) {
            throw const FileSystemException('Simulated transient I/O error');
          }
          await File(filePath).writeAsString(
            '$line\n',
            mode: FileMode.append,
            encoding: utf8,
            flush: true,
          );
        },
      );

      final record1 = SyscallAuditRecord(
        seq: 1,
        timestamp: DateTime.utc(2026, 12, 2, 0, 0, 1),
        sessionId: 'sess_recover_01',
        pid: 1,
        ring: ProtectionRing.ring2,
        syscallName: 'sys_read_lines',
        argsSummary: const <String, dynamic>{'path': '/workspace/a.txt'},
        approvalRequired: false,
        decision: AuditDecision.allowed,
        ok: true,
        truncated: false,
        durationMs: 3,
      );

      await expectLater(
        logger.logSyscall(record1),
        throwsA(isA<FileSystemException>()),
      );

      // Subsequent writes and flush MUST succeed without poisoning.
      final record2 = SyscallAuditRecord(
        seq: 2,
        timestamp: DateTime.utc(2026, 12, 2, 0, 0, 2),
        sessionId: 'sess_recover_01',
        pid: 1,
        ring: ProtectionRing.ring2,
        syscallName: 'sys_read_lines',
        argsSummary: const <String, dynamic>{'path': '/workspace/b.txt'},
        approvalRequired: false,
        decision: AuditDecision.allowed,
        ok: true,
        truncated: false,
        durationMs: 4,
      );
      await logger.logSyscall(record2);

      await logger.logLlmIo(
        LlmIoAuditRecord(
          seq: 1,
          turnIndex: 0,
          timestamp: DateTime.utc(2026, 12, 2, 0, 0, 3),
          sessionId: 'sess_recover_01',
          provider: 'local-ollama',
          model: 'test-model',
          ok: true,
          promptTokens: 10,
          completionTokens: 5,
          totalTokens: 15,
          durationMs: 12,
          toolCallsCount: 0,
        ),
      );
      await logger.flush();

      final syscallLines = File(logger.syscallsLogPath).readAsLinesSync();
      expect(syscallLines, hasLength(1));
      final parsedSyscall =
          jsonDecode(syscallLines.single) as Map<String, dynamic>;
      expect(parsedSyscall['seq'], equals(2));

      final llmLines = File(logger.llmIoLogPath).readAsLinesSync();
      expect(llmLines, hasLength(1));
      final parsedLlm = jsonDecode(llmLines.single) as Map<String, dynamic>;
      expect(parsedLlm['model'], equals('test-model'));
    });

    test('SyscallGate.invoke returns SyscallResult even when AuditLogger throws',
        () async {
      final observedErrors = <Object>[];
      final auditLogger = AuditLogger(
        workspaceHostRoot: workspaceDir.path,
        sessionId: 'sess_gate_audit_fail',
        writeLineOverride: (String _, String _) async {
          throw const FileSystemException('Simulated audit disk failure');
        },
      );

      final processTable = KernelProcessTable();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        state: ProcessState.running,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: const ResourceQuota(
          maxChildProcesses: 0,
          maxSyscallCountPerTurn: 10,
        ),
        namespace: VfsNamespace(workspaceHostRoot: workspaceDir.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_gate_audit_fail',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);

      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler.alwaysAllow(),
        ),
        ioCapper: IoPayloadCapper(workspaceHostRoot: workspaceDir.path),
        auditLogger: auditLogger,
        onAuditError: (Object error, StackTrace _) {
          observedErrors.add(error);
          // Even if the observer itself throws, SyscallGate must not crash.
          throw StateError('Observer failure must be swallowed');
        },
      );

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_test_ping',
          requiredRight: CapRight.read,
          kind: 'read',
          applyIoCap: false,
          handler: (execContext) async {
            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'pong': execContext.args['msg']},
            );
          },
        ),
      );

      const ctx = SyscallContext(
        pid: 1,
        capHandle: CapHandle('cap_workspace_rw'),
        sessionId: 'sess_gate_audit_fail',
      );

      final res1 = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_test_ping',
          args: const <String, dynamic>{'msg': 'one'},
        ),
      );
      final res2 = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_test_ping',
          args: const <String, dynamic>{'msg': 'two'},
        ),
      );

      expect(res1.ok, isTrue);
      expect(res1.value?['pong'], equals('one'));
      expect(res2.ok, isTrue);
      expect(res2.value?['pong'], equals('two'));
      expect(observedErrors, hasLength(2));
      expect(observedErrors.first, isA<FileSystemException>());
      expect(observedErrors.last, isA<FileSystemException>());
    });
  });

  group('AuditLogger & IoPayloadCapper path traversal isolation [D-1204]', () {
    late Directory workspaceDir;

    setUp(() {
      workspaceDir = Directory.systemTemp.createTempSync('audit_traversal_');
    });

    tearDown(() {
      if (workspaceDir.existsSync()) {
        workspaceDir.deleteSync(recursive: true);
      }
    });

    test('AuditLogger isolates "..", ".", "", "...", "a/../b", trailing dots under .agent_os/logs/',
        () async {
      final logsRoot = p.normalize(p.join(workspaceDir.path, '.agent_os', 'logs'));
      const maliciousSessionIds = <String>[
        '..',
        '.',
        '',
        '   ',
        '...',
        'a/../b',
        'sess.',
        '../escape',
      ];

      for (final sid in maliciousSessionIds) {
        final logger = AuditLogger(
          workspaceHostRoot: workspaceDir.path,
          sessionId: sid,
        );
        final normalizedLogDir = p.normalize(logger.sessionLogDirPath);
        expect(
          p.isWithin(logsRoot, normalizedLogDir),
          isTrue,
          reason: 'sessionId="$sid" resolved to "$normalizedLogDir" outside "$logsRoot"',
        );
        expect(
          p.dirname(normalizedLogDir),
          equals(logsRoot),
          reason: 'sessionId="$sid" must resolve to a single child directory under logs/',
        );

        await logger.logSyscall(
          SyscallAuditRecord(
            seq: 1,
            timestamp: DateTime.utc(2026, 12, 2, 0, 0, 0),
            sessionId: sid,
            pid: 1,
            ring: ProtectionRing.ring2,
            syscallName: 'sys_test',
            argsSummary: const <String, dynamic>{},
            approvalRequired: false,
            decision: AuditDecision.allowed,
            ok: true,
            truncated: false,
            durationMs: 1,
          ),
        );
        expect(File(logger.syscallsLogPath).existsSync(), isTrue);
      }
    });

    test('IoPayloadCapper isolates malicious sessionId, syscallName, and fieldSuffix under .agent_os/io_spill/',
        () async {
      final spillRoot =
          p.normalize(p.join(workspaceDir.path, '.agent_os', 'io_spill'));
      final capper = IoPayloadCapper(
        config: const IoCapConfig(maxLines: 4, headLines: 2, tailLines: 1),
        workspaceHostRoot: workspaceDir.path,
      );

      final bigText = List<String>.generate(20, (i) => 'line_$i').join('\n');
      final capped = await capper.capText(
        text: bigText,
        sessionId: '..',
        syscallSeq: 7,
        syscallName: '../evil..name.',
        fieldSuffix: '..',
      );

      expect(capped.truncated, isTrue);
      expect(capped.spillPath, isNotNull);
      expect(capped.spillPath, startsWith('/workspace/.agent_os/io_spill/'));
      expect(capped.spillPath, isNot(contains('/../')));
      expect(capped.spillPath, isNot(contains('/./')));

      final relFromWorkspace =
          capped.spillPath!.substring('/workspace/'.length);
      final hostSpillPath = p.normalize(p.join(workspaceDir.path, relFromWorkspace));
      expect(p.isWithin(spillRoot, hostSpillPath), isTrue);
      expect(File(hostSpillPath).existsSync(), isTrue);
      expect(File(hostSpillPath).readAsStringSync(), equals(bigText));
    });
  });
}
