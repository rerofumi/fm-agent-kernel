import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_drivers/src/common/atomic_file_writer.dart';
import 'package:agent_drivers/src/common/ip_address_guard.dart';
import 'package:agent_drivers/src/common/shell_tokenizer.dart';
import 'package:agent_drivers/src/common/utf8_text_guard.dart';
import 'package:agent_drivers/src/common/yaml_frontmatter_parser.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('fm_common_foundation_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('AtomicFileWriter ([D-1206])', () {
    test('retries transient FileSystemException on rename and succeeds cleanly', () async {
      final targetPath = p.join(tempDir.path, 'nested', 'state.json');
      var attempts = 0;

      await AtomicFileWriter.writeStringAtomic(
        targetPath,
        '{"ok":true}\n',
        retryDelaysMs: const <int>[1, 2, 3, 4],
        renameOverride: (File tmpFile, String dest) async {
          attempts++;
          if (attempts <= 2) {
            throw const FileSystemException('Simulated Windows lock');
          }
          await tmpFile.rename(dest);
        },
      );

      expect(attempts, 3);
      expect(await File(targetPath).readAsString(), '{"ok":true}\n');
      final tmpFiles = Directory(p.dirname(targetPath))
          .listSync()
          .where((e) => p.basename(e.path).contains('.tmp.'))
          .toList();
      expect(tmpFiles, isEmpty);
    });

    test('deletes .tmp file and rethrows when all rename retries fail', () async {
      final targetPath = p.join(tempDir.path, 'fail.json');
      var attempts = 0;

      await expectLater(
        AtomicFileWriter.writeBytesAtomic(
          targetPath,
          utf8.encode('payload'),
          retryDelaysMs: const <int>[1, 2],
          renameOverride: (File tmpFile, String dest) async {
            attempts++;
            throw const FileSystemException('Persistent lock');
          },
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(attempts, 3);
      expect(File(targetPath).existsSync(), isFalse);
      final tmpFiles = tempDir
          .listSync()
          .where((e) => p.basename(e.path).contains('.tmp.'))
          .toList();
      expect(tmpFiles, isEmpty);
    });

    test('parallel atomic writes do not collide on temp file names', () async {
      final futures = List<Future<void>>.generate(12, (i) {
        final targetPath = p.join(tempDir.path, 'parallel_$i.txt');
        return AtomicFileWriter.writeStringAtomic(
          targetPath,
          'content-$i',
          retryDelaysMs: const <int>[1, 2],
        );
      });

      await Future.wait(futures);

      for (var i = 0; i < 12; i++) {
        final targetPath = p.join(tempDir.path, 'parallel_$i.txt');
        expect(await File(targetPath).readAsString(), 'content-$i');
      }
      final tmpFiles = tempDir
          .listSync()
          .where((e) => p.basename(e.path).contains('.tmp.'))
          .toList();
      expect(tmpFiles, isEmpty);
    });
  });

  group('AsyncMutex ([D-1207])', () {
    test('preserves strict FIFO ordering and recovers after callback exception', () async {
      final mutex = AsyncMutex();
      final order = <String>[];
      final gate = Completer<void>();

      final f1 = mutex.synchronized(() async {
        order.add('t1-start');
        await gate.future;
        order.add('t1-end');
        return 1;
      });

      final f2 = mutex.synchronized<int>(() async {
        order.add('t2-throw');
        throw StateError('boom');
      });

      final f3 = mutex.synchronized(() async {
        order.add('t3-ok');
        return 3;
      });

      expect(mutex.isLocked, isTrue);
      gate.complete();

      expect(await f1, 1);
      await expectLater(f2, throwsStateError);
      expect(await f3, 3);
      expect(mutex.isLocked, isFalse);
      expect(order, <String>['t1-start', 't1-end', 't2-throw', 't3-ok']);
    });
  });

  group('HostPathUtils ([D-1208])', () {
    test('strips Windows extended-length prefixes consistently', () {
      expect(
        HostPathUtils.stripExtendedLengthPrefix(r'\\?\C:\foo\bar'),
        r'C:\foo\bar',
      );
      expect(
        HostPathUtils.stripExtendedLengthPrefix(r'\\?\UNC\srv\share\dir'),
        r'\\srv\share\dir',
      );
      expect(
        HostPathUtils.stripExtendedLengthPrefix(r'\??\C:\foo\bar'),
        r'C:\foo\bar',
      );
      expect(
        HostPathUtils.stripExtendedLengthPrefix(r'\??\UNC\srv\share'),
        r'\\srv\share',
      );
      expect(
        HostPathUtils.stripExtendedLengthPrefix(r'C:\plain\path'),
        r'C:\plain\path',
      );
    });

    test('compares paths and checks directory containment accurately', () {
      final subDir = Directory(p.join(tempDir.path, 'sub', 'inner'))
        ..createSync(recursive: true);
      final siblingDir = Directory(p.join(tempDir.path, 'sub2'))
        ..createSync(recursive: true);
      final file = File(p.join(subDir.path, 'a.txt'))..writeAsStringSync('hi');

      final realDir = HostPathUtils.resolveRealPath(subDir.path);
      final realFile = HostPathUtils.resolveRealPath(file.path);
      expect(realDir.startsWith(r'\\?\'), isFalse);
      expect(realFile.startsWith(r'\\?\'), isFalse);

      expect(
        HostPathUtils.pathsEqual(
          p.join(tempDir.path, 'sub', '.', 'inner'),
          subDir.path,
        ),
        isTrue,
      );
      if (Platform.isWindows) {
        expect(
          HostPathUtils.pathsEqual(
            subDir.path.toUpperCase(),
            subDir.path.toLowerCase(),
          ),
          isTrue,
        );
      }

      expect(HostPathUtils.isWithinDirectory(subDir.path, tempDir.path), isTrue);
      expect(HostPathUtils.isWithinDirectory(tempDir.path, tempDir.path), isTrue);
      expect(
        HostPathUtils.isWithinDirectory(
          siblingDir.path,
          p.join(tempDir.path, 'sub'),
        ),
        isFalse,
      );
    });
  });

  group('Utf8TextGuard ([D-1208])', () {
    test('detects NUL bytes, rejects invalid UTF-8, and decodes valid UTF-8', () {
      expect(Utf8TextGuard.containsNulByte(<int>[65, 0, 66]), isTrue);
      expect(Utf8TextGuard.containsNulByte(<int>[65, 66]), isFalse);

      expect(Utf8TextGuard.tryDecodeStrictUtf8(<int>[65, 0, 66]), isNull);
      expect(Utf8TextGuard.tryDecodeStrictUtf8(<int>[0xFF, 0xFE]), isNull);
      expect(
        Utf8TextGuard.tryDecodeStrictUtf8(utf8.encode('こんにちは UTF-8')),
        'こんにちは UTF-8',
      );

      expect(
        () => Utf8TextGuard.decodeStrictUtf8OrThrow(<int>[65, 0, 66]),
        throwsFormatException,
      );
      expect(
        () => Utf8TextGuard.decodeStrictUtf8OrThrow(<int>[0xC3, 0x28]),
        throwsFormatException,
      );
      expect(
        Utf8TextGuard.decodeStrictUtf8OrThrow(utf8.encode('hello')),
        'hello',
      );
    });
  });

  group('YamlFrontmatterParser ([D-1208])', () {
    test('handles BOM + CRLF, unterminated fence, unwrapYamlValue, and stacked strip', () {
      const raw = '\uFEFF---\r\nname: demo\r\ntags:\r\n  - a\r\n  - b\r\n---\r\n# Body\r\n';
      final split = YamlFrontmatterParser.split(raw);
      expect(split.hasFrontmatter, isTrue);
      expect(split.bodyMarkdown, '# Body');

      final parsed = YamlFrontmatterParser.parseYamlMap(split.yamlSource!);
      expect(parsed['name'], 'demo');
      expect(parsed['tags'], <String>['a', 'b']);

      expect(
        () => YamlFrontmatterParser.split('---\nname: unclosed\n# Body'),
        throwsFormatException,
      );

      final yamlObj = loadYaml('nested:\n  list:\n    - 1\n    - true\n');
      final unwrapped = YamlFrontmatterParser.unwrapYamlValue(yamlObj);
      expect(unwrapped, isA<Map<String, dynamic>>());
      expect((unwrapped as Map<String, dynamic>)['nested'], isA<Map<String, dynamic>>());
      expect(
        (unwrapped['nested'] as Map<String, dynamic>)['list'],
        <dynamic>[1, true],
      );

      const stacked = '---\na: 1\n---\n---\nb: 2\n...\n\nActual body';
      expect(
        YamlFrontmatterParser.stripAllLeadingFrontmatter(stacked),
        'Actual body',
      );
    });
  });

  group('ShellTokenizer & AntiGitHabitGuardHook ([D-1209])', () {
    test('blocks git.com, trailing dots, and env -C/--chdir wrappers', () async {
      final hook = AntiGitHabitGuardHook();
      final cases = <String>[
        'git.com status',
        'git.. status',
        'git.exe. status',
        'env -C /tmp git status',
        'env --chdir /tmp jj log',
        'env -S "git status"',
      ];

      for (final cmd in cases) {
        final result = await hook.beforeSyscall(
          SyscallHookContext(
            pid: 1,
            ring: ProtectionRing.ring2,
            sessionId: 'sess_test',
            syscallName: 'sys_exec',
            args: <String, dynamic>{'command': cmd},
            jjContext: JjTxContext(),
          ),
        );
        expect(
          result,
          isA<HookBlock>(),
          reason: 'Expected AntiGitHabitGuardHook to block "$cmd"',
        );
        expect((result as HookBlock).reason, 'ANTI_GIT_HABIT_GUARD');
      }
    });

    test('preserves Windows backslashes inside double quotes', () {
      expect(
        ShellTokenizer.splitQuotedCommand(
          r'tool "\\server\share\tool.exe" "C:\dir\file.txt" "a \"b\" c"',
        ),
        <String>[
          'tool',
          r'\\server\share\tool.exe',
          r'C:\dir\file.txt',
          'a "b" c',
        ],
      );
    });
  });

  group('IpAddressGuard & SysExecApprovalScope ([D-1209])', () {
    test('rejects CGNAT, TEST-NET, metadata, ULA, and IPv4-mapped loopback identically to SsrfGuard', () {
      final nonPublicHosts = <String>[
        '100.64.0.1',
        '192.0.2.1',
        '169.254.169.254',
        'fc00::1',
        '::ffff:127.0.0.1',
      ];

      for (final host in nonPublicHosts) {
        final ip = InternetAddress(host);
        expect(
          IpAddressGuard.isPublicGlobalAddress(ip),
          isFalse,
          reason: 'IpAddressGuard should reject $host',
        );
        expect(
          SsrfGuard.isPublicGlobalAddress(ip),
          isFalse,
          reason: 'SsrfGuard should reject $host',
        );
        expect(
          IpAddressGuard.isDisallowedOriginHost(host),
          isTrue,
          reason: 'IpAddressGuard.isDisallowedOriginHost should reject $host',
        );

        final urlHost = host.contains(':') ? '[$host]' : host;
        final scope = SysExecApprovalScope.build(
          command: 'curl',
          args: <String>['https://$urlHost/api'],
          workingDir: '/workspace',
        );
        expect(
          scope.isOriginScoped,
          isFalse,
          reason: 'SysExecApprovalScope must fall back to exact match for $host',
        );
      }

      expect(
        IpAddressGuard.isPublicGlobalAddress(InternetAddress('1.1.1.1')),
        isTrue,
      );
      final publicScope = SysExecApprovalScope.build(
        command: 'curl',
        args: const <String>['https://example.com/docs'],
        workingDir: '/workspace',
      );
      expect(publicScope.isOriginScoped, isTrue);
    });
  });
}
