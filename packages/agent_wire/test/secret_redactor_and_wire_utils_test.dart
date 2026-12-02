import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/wire_test_support.dart';

void main() {
  group('SecretRedactor [D-817] §5.3, [D-1201], [D-1317]', () {
    test('preserves cryptographic signatures and encrypted reasoning blobs byte-for-byte while redacting secrets', () {
      final redactor = SecretRedactor()
        ..registerSecret('short_tok')
        ..registerSecret('short_tok_extended_longer');

      // Compatibility typedefs point to the exact same single class.
      expect(WireSecretRedactor, equals(SecretRedactor));
      expect(WireRedactor, equals(SecretRedactor));

      // Longest-first replacement via lazy sorted cache.
      expect(
        redactor.redactString('val=short_tok_extended_longer'),
        equals('val=<REDACTED>'),
      );

      // Registering a new longer secret invalidates the cache.
      redactor.registerSecret('short_tok_extended_longer_v2');
      expect(
        redactor.redactString('val=short_tok_extended_longer_v2'),
        equals('val=<REDACTED>'),
      );

      const sig = 'sig_sk-or-v1-abcdefgh12345678_short_tok_extended_longer';
      const thoughtCamel = 'tsig_sk-9876543210zyxwvutsrq';
      const thoughtSnake = 'tsig_sk-1122334455aabbccdd';
      const encryptedContent = 'enc_sk-1234567890abcdefghij_short_tok==';
      const encryptedData = 'blob_sk-or-v1-12345678abcd_short_tok';

      final redacted = redactor.redactJson(<String, dynamic>{
        'signature': sig,
        'thoughtSignature': thoughtCamel,
        'thought_signature': thoughtSnake,
        'encrypted_content': encryptedContent,
        'authorization': 'Bearer raw-jwt-token-12345',
        'api_key': 'raw-secret-api-key',
        'message': 'Leaked short_tok and sk-or-v1-abcdefgh12345678',
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'reasoning.encrypted',
            'data': encryptedData,
            'note': 'Bearer leaked-token',
          },
          <String, dynamic>{
            'type': 'plain',
            'data': 'Plain short_tok',
          },
        ],
      }) as Map<String, dynamic>;

      expect(redacted['signature'], equals(sig));
      expect(redacted['thoughtSignature'], equals(thoughtCamel));
      expect(redacted['thought_signature'], equals(thoughtSnake));
      expect(redacted['encrypted_content'], equals(encryptedContent));
      expect(redacted['authorization'], equals('Bearer <REDACTED>'));
      expect(redacted['api_key'], equals('<REDACTED>'));
      expect(redacted['message'], equals('Leaked <REDACTED> and <REDACTED>'));

      final items = redacted['items'] as List<dynamic>;
      expect((items[0] as Map<String, dynamic>)['data'], equals(encryptedData));
      expect((items[0] as Map<String, dynamic>)['note'], equals('Bearer <REDACTED>'));
      expect((items[1] as Map<String, dynamic>)['data'], equals('Plain <REDACTED>'));
    });

    test('registerFromEnvironment captures secret env vars only', () {
      final redactor = SecretRedactor()
        ..registerFromEnvironment(const <String, String>{
          'OPENROUTER_API_KEY': 'or-secret-value-999',
          'MY_SERVICE_TOKEN': 'svc-tok-8888',
          'PUBLIC_MODE': 'production-visible',
        });

      expect(
        redactor.redactString('or-secret-value-999 svc-tok-8888 production-visible'),
        equals('<REDACTED> <REDACTED> production-visible'),
      );
    });
  });

  group('CommandSplitter & McpServerSpec [D-1317]', () {
    test('splitWireCommandArgs preserves Windows backslashes and handles quotes', () {
      expect(
        splitWireCommandArgs(r'C:\tools\mcp.exe --path "C:\my dir\a.txt" --msg "say \"hi\""'),
        equals(<String>[
          r'C:\tools\mcp.exe',
          '--path',
          r'C:\my dir\a.txt',
          '--msg',
          'say "hi"',
        ]),
      );
      expect(
        () => splitWireCommandArgs('unterminated "quote'),
        throwsFormatException,
      );
    });

    test('parseWireMcpServerSpec and McpServerSpec support both wire JSON and redacted audit JSON', () {
      final redactor = SecretRedactor();
      final spec = parseWireMcpServerSpec(
        '{"name":"demo","command":"dart","args":["run","srv.dart"],"env":[{"name":"API_KEY","value":"mcp-secret-9876"}]}',
        redactor: redactor,
      );

      expect(spec.name, equals('demo'));
      expect(spec.transportType, equals('stdio'));
      expect(redactor.redactString('key=mcp-secret-9876'), equals('key=<REDACTED>'));

      final wireJson = spec.toWireJson();
      expect(wireJson['type'], equals('stdio'));
      expect((wireJson['env'] as List<dynamic>).single, equals(<String, dynamic>{
        'name': 'API_KEY',
        'value': 'mcp-secret-9876',
      }));

      final auditJson = spec.toJson();
      expect(auditJson['transportType'], equals('stdio'));
      expect((auditJson['env'] as List<dynamic>).single, equals(<String, dynamic>{
        'name': 'API_KEY',
        'value': '<REDACTED>',
      }));
    });
  });

  group('reasoning_effort_wire [D-1317]', () {
    test('validates and normalizes canonical wire tokens', () {
      expect(wireReasoningEffortDefaultToken, equals('default'));
      expect(
        wireReasoningEffortLevels,
        equals(<String>['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']),
      );
      expect(isValidWireReasoningEffort('  HIGH  '), isTrue);
      expect(isValidWireReasoningEffort('default'), isTrue);
      expect(isValidWireReasoningEffort('none'), isFalse);
      expect(normalizeWireReasoningEffort('  '), isNull);
      expect(normalizeWireReasoningEffort('XHigh'), equals('xhigh'));
      expect(requireValidWireReasoningEffort('default'), equals('default'));
      expect(() => requireValidWireReasoningEffort('invalid'), throwsFormatException);
    });
  });

  group('SharedDaemonLauncher 6-level ancestor resolution [D-1211], [D-1317]', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_agent_wire_launcher_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test('explicit --daemon fails closed when missing and succeeds when present', () {
      final missing = p.join(tempRoot.path, 'missing_daemon.exe');
      expect(
        SharedDaemonLauncher.resolve(explicitDaemonPath: missing),
        isNull,
      );

      final present = File(p.join(tempRoot.path, 'custom_daemon.exe'))
        ..writeAsStringSync('');
      final spec = SharedDaemonLauncher.resolve(
        explicitDaemonPath: present.path,
        reasoningEffort: 'high',
      );
      expect(spec, isNotNull);
      expect(spec!.executable, equals(p.normalize(present.path)));
      expect(spec.arguments, equals(<String>['--reasoning-effort', 'high']));
    });

    test('resolves devScript and buildExe via 6-level upward walk from packages/agent_workbench subdir', () {
      final workbenchSubdir = Directory(
        p.join(tempRoot.path, 'packages', 'agent_workbench', 'bin'),
      )..createSync(recursive: true);
      final buildExe = File(
        p.join(tempRoot.path, 'build', 'agent_os_daemon.exe'),
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('');
      final devScript = File(
        p.join(tempRoot.path, 'packages', 'agent_acp', 'bin', 'agent_os_daemon.dart'),
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('void main() {}');

      final fakeDartVm = p.join(tempRoot.path, 'sdk', 'bin', 'dart.exe');
      final fakeStandaloneExe =
          p.join(tempRoot.path, 'standalone', 'acp_kanban_app.exe');

      // 1. Dart VM from packages/agent_workbench/bin resolves devScript first.
      final vmDevSpec = SharedDaemonLauncher.resolve(
        resolvedExecutableOverride: fakeDartVm,
        currentDirectoryOverride: workbenchSubdir.path,
      );
      expect(vmDevSpec, isNotNull);
      expect(vmDevSpec!.executable, equals(fakeDartVm));
      expect(vmDevSpec.arguments, equals(<String>['run', p.normalize(devScript.path)]));

      // 2. Standalone AOT exe without sibling resolves ancestor build/agent_os_daemon.exe.
      final aotBuildSpec = SharedDaemonLauncher.resolve(
        resolvedExecutableOverride: fakeStandaloneExe,
        currentDirectoryOverride: workbenchSubdir.path,
      );
      expect(aotBuildSpec, isNotNull);
      expect(aotBuildSpec!.executable, equals(p.normalize(buildExe.path)));

      // 3. When devScript is removed, Dart VM falls back to ancestor build/agent_os_daemon.exe.
      devScript.deleteSync();
      final vmBuildFallback = SharedDaemonLauncher.resolve(
        resolvedExecutableOverride: fakeDartVm,
        currentDirectoryOverride: workbenchSubdir.path,
      );
      expect(vmBuildFallback, isNotNull);
      expect(vmBuildFallback!.executable, equals(p.normalize(buildExe.path)));

      // 4. Resolution also succeeds via scriptUriOverride even from an unrelated cwd.
      final unrelatedCwd = Directory(p.join(tempRoot.path, 'elsewhere'))
        ..createSync();
      final viaScriptUri = SharedDaemonLauncher.resolve(
        resolvedExecutableOverride: fakeDartVm,
        currentDirectoryOverride: unrelatedCwd.path,
        scriptUriOverride: Uri.file(
          p.join(workbenchSubdir.path, 'acp_kanban_app.dart'),
        ),
      );
      expect(viaScriptUri, isNotNull);
      expect(viaScriptUri!.executable, equals(p.normalize(buildExe.path)));
    });
  });
}
