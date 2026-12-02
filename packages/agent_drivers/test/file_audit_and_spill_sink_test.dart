import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

void main() {
  group('FileAuditLogSink & FilePayloadSpillBackend ([D-1203], [D-1204], [D-1321])',
      () {
    late Directory workspaceDir;

    setUp(() {
      workspaceDir = Directory.systemTemp.createTempSync('fm_file_audit_sink_');
    });

    tearDown(() => safeDeleteDir(workspaceDir));

    test('FileAuditLogSink lazily creates .agent_os/.gitignore once, caches flag, and writes redacted JSONL',
        () async {
      final redactor = SecretRedactor()..registerSecret('my-secret-ollama-key');
      final sink = FileAuditLogSink(workspaceHostRoot: workspaceDir.path);
      final logger = AuditLogger(
        workspaceHostRoot: workspaceDir.path,
        sessionId: 'sess_file_audit_01',
        redactor: redactor,
        sink: sink,
      );

      final gitignore =
          File(p.join(workspaceDir.path, '.agent_os', '.gitignore'));
      // Lazy: constructor does not perform synchronous filesystem I/O.
      expect(sink.gitignoreEnsured, isFalse);
      expect(gitignore.existsSync(), isFalse);

      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 1,
          timestamp: DateTime.utc(2026, 12, 2, 0, 0, 0),
          sessionId: 'sess_file_audit_01',
          pid: 1,
          ring: ProtectionRing.ring2,
          syscallName: 'sys_exec',
          argsSummary: const <String, dynamic>{
            'command': 'curl -H "Authorization: Bearer my-secret-ollama-key"',
          },
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: true,
          truncated: false,
          durationMs: 12,
        ),
      );
      expect(sink.gitignoreEnsured, isTrue);
      expect(gitignore.existsSync(), isTrue);
      expect(gitignore.readAsStringSync(), equals('*\n'));

      // Verify flag cache prevents re-creating .gitignore on subsequent writes.
      gitignore.deleteSync();
      await logger.logLlmIo(
        LlmIoAuditRecord(
          seq: 1,
          turnIndex: 0,
          timestamp: DateTime.utc(2026, 12, 2, 0, 0, 1),
          sessionId: 'sess_file_audit_01',
          provider: 'ollama-cloud',
          model: 'gpt-oss:120b',
          ok: true,
          promptTokens: 10,
          completionTokens: 5,
          totalTokens: 15,
          durationMs: 25,
          toolCallsCount: 0,
          requestDebug: const <String, dynamic>{
            'authHeader': 'Bearer my-secret-ollama-key',
          },
        ),
      );
      await logger.flush();
      expect(gitignore.existsSync(), isFalse);

      final syscallsLines = File(logger.syscallsLogPath).readAsLinesSync();
      expect(syscallsLines, hasLength(1));
      expect(syscallsLines.single, isNot(contains('my-secret-ollama-key')));
      expect(syscallsLines.single, contains('<REDACTED>'));

      final llmLines = File(logger.llmIoLogPath).readAsLinesSync();
      expect(llmLines, hasLength(1));
      expect(llmLines.single, isNot(contains('my-secret-ollama-key')));
      expect(llmLines.single, contains('<REDACTED>'));
    });

    test('FileAuditLogSink isolates path traversal segments and recovers from transient write error',
        () async {
      final logsRoot =
          p.normalize(p.join(workspaceDir.path, '.agent_os', 'logs'));
      for (final sid in const <String>[
        '..',
        '.',
        '',
        '   ',
        '...',
        'a/../b',
        'sess.',
        '../escape',
      ]) {
        final sink = FileAuditLogSink(workspaceHostRoot: workspaceDir.path);
        final logger = AuditLogger(
          workspaceHostRoot: workspaceDir.path,
          sessionId: sid,
          sink: sink,
        );
        final normalizedLogDir = p.normalize(logger.sessionLogDirPath);
        expect(p.isWithin(logsRoot, normalizedLogDir), isTrue);
        expect(p.dirname(normalizedLogDir), equals(logsRoot));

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
        await logger.flush();
        expect(File(logger.syscallsLogPath).existsSync(), isTrue);
      }

      // Transient write failure recovery (non-poisoning).
      var attempt = 0;
      final flakySink = FileAuditLogSink(
        workspaceHostRoot: workspaceDir.path,
        writeLineOverride: (String filePath, String line) async {
          attempt += 1;
          if (attempt == 1) {
            throw const FileSystemException('Simulated disk hiccup');
          }
          await File(filePath).writeAsString(
            '$line\n',
            mode: FileMode.append,
            encoding: utf8,
            flush: true,
          );
        },
      );
      final logger = AuditLogger(
        workspaceHostRoot: workspaceDir.path,
        sessionId: 'sess_flaky_disk',
        sink: flakySink,
      );
      await expectLater(
        logger.logSyscall(
          SyscallAuditRecord(
            seq: 1,
            timestamp: DateTime.utc(2026, 12, 2, 0, 0, 1),
            sessionId: 'sess_flaky_disk',
            pid: 1,
            ring: ProtectionRing.ring2,
            syscallName: 'sys_read_lines',
            argsSummary: const <String, dynamic>{},
            approvalRequired: false,
            decision: AuditDecision.allowed,
            ok: true,
            truncated: false,
            durationMs: 1,
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );
      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 2,
          timestamp: DateTime.utc(2026, 12, 2, 0, 0, 2),
          sessionId: 'sess_flaky_disk',
          pid: 1,
          ring: ProtectionRing.ring2,
          syscallName: 'sys_read_lines',
          argsSummary: const <String, dynamic>{},
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: true,
          truncated: false,
          durationMs: 2,
        ),
      );
      await logger.flush();
      final lines = File(logger.syscallsLogPath).readAsLinesSync();
      expect(lines, hasLength(1));
      expect((jsonDecode(lines.single) as Map<String, dynamic>)['seq'], 2);
    });

    test('FilePayloadSpillBackend persists truncated payloads safely under .agent_os/io_spill/ and isolates traversal',
        () async {
      final spillRoot =
          p.normalize(p.join(workspaceDir.path, '.agent_os', 'io_spill'));
      final backend = FilePayloadSpillBackend(
        workspaceHostRoot: workspaceDir.path,
      );
      final capper = IoPayloadCapper(
        config: const IoCapConfig(maxLines: 4, headLines: 2, tailLines: 1),
        workspaceHostRoot: workspaceDir.path,
        spillBackend: backend,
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
      final hostSpillPath =
          p.normalize(p.join(workspaceDir.path, relFromWorkspace));
      expect(p.isWithin(spillRoot, hostSpillPath), isTrue);
      expect(File(hostSpillPath).existsSync(), isTrue);
      expect(File(hostSpillPath).readAsStringSync(), equals(bigText));

      final gitignore =
          File(p.join(workspaceDir.path, '.agent_os', '.gitignore'));
      expect(gitignore.existsSync(), isTrue);
      expect(gitignore.readAsStringSync(), equals('*\n'));
      expect(backend.gitignoreEnsured, isTrue);
    });
  });
}
