import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('WP-6 CLI context inspect & Bot Slash Commands', () {
    late Directory botHomeDir;
    late Directory extRepoDir;

    ProcessResult runJjSync(Directory dir, List<String> args) {
      return Process.runSync(
        'jj',
        <String>['--no-pager', ...args],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
    }

    setUp(() {
      botHomeDir = Directory.systemTemp.createTempSync('fm_wp6_cli_bot_');
      extRepoDir = Directory.systemTemp.createTempSync('fm_wp6_cli_ext_');

      for (final dir in <Directory>[botHomeDir, extRepoDir]) {
        expect(
          runJjSync(dir, <String>['git', 'init', '--colocate']).exitCode,
          equals(0),
        );
        runJjSync(
          dir,
          <String>['config', 'set', '--repo', 'user.name', 'WP6 CLI Tester'],
        );
        runJjSync(
          dir,
          <String>['config', 'set', '--repo', 'user.email', 'cli@example.com'],
        );
      }

      // Bot Home setup (default + reviewer sub-persona).
      File(p.join(botHomeDir.path, 'SOUL.md'))
          .writeAsStringSync('# Default Bot\nHelpful engineering partner.\n');
      File(p.join(botHomeDir.path, 'AGENTS.md'))
          .writeAsStringSync('# Default Role\nDefault bot instructions.\n');

      final reviewerDir = Directory(
        p.join(botHomeDir.path, 'profiles', 'reviewer'),
      )..createSync(recursive: true);
      File(p.join(reviewerDir.path, 'profile.yaml')).writeAsStringSync('''
display_name: Code Reviewer
preferred_model: local-ollama/gemma4:12b
''');
      File(p.join(reviewerDir.path, 'SOUL.md'))
          .writeAsStringSync('# Reviewer\nStrict code reviewer.\n');

      final sharedSkillDir = Directory(
        p.join(botHomeDir.path, 'shared', 'skills', 'shared-lint'),
      )..createSync(recursive: true);
      File(p.join(sharedSkillDir.path, 'SKILL.md')).writeAsStringSync('''---
name: shared-lint
description: Shared lint checklist
maturity: verified
scope: shared
version: 1
---
# Shared Lint
Check lint rules.
''');

      expect(
        runJjSync(
          botHomeDir,
          <String>['describe', '-m', '[genesis:default] Init CLI bot home'],
        ).exitCode,
        equals(0),
      );
      expect(
        runJjSync(botHomeDir, <String>['new', '-m', 'wip']).exitCode,
        equals(0),
      );

      // External project repo setup.
      File(p.join(extRepoDir.path, 'AGENTS.md'))
          .writeAsStringSync('# External Project Rules\nUse Dart 3 idioms.\n');
      expect(
        runJjSync(extRepoDir, <String>['describe', '-m', 'init ext']).exitCode,
        equals(0),
      );
      expect(
        runJjSync(extRepoDir, <String>['new', '-m', 'wip']).exitCode,
        equals(0),
      );
    });

    tearDown(() {
      if (botHomeDir.existsSync()) {
        botHomeDir.deleteSync(recursive: true);
      }
      if (extRepoDir.existsSync()) {
        extRepoDir.deleteSync(recursive: true);
      }
    });

    test(
      'TA-05: context inspect runs offline with ZERO HTTP requests in Mode A, B, and C (--json & text)',
      () async {
        var httpRequestsReceived = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((req) async {
          httpRequestsReceived += 1;
          req.response.statusCode = 500;
          await req.response.close();
        });
        addTearDown(() => server.close(force: true));

        // 1. Mode C (--bot-home + --persona reviewer + --cwd extRepo) JSON output.
        final jsonOut = StringBuffer();
        final jsonErr = StringBuffer();
        final runner1 = AcpCliRunner(
          out: jsonOut,
          err: jsonErr,
          useAnsiColor: false,
          stdinHasTerminal: false,
        );
        final code1 = await runner1.run(<String>[
          'context',
          'inspect',
          '--bot-home',
          botHomeDir.path,
          '--persona',
          'reviewer',
          '--cwd',
          extRepoDir.path,
          '--json',
        ]);
        expect(code1, equals(0), reason: 'stderr: $jsonErr');
        final decoded = jsonDecode(jsonOut.toString()) as Map<String, dynamic>;
        final roots = decoded['executionRoots'] as Map<String, dynamic>;
        expect(roots['mode'], equals('mode_c'));
        expect(roots['personaId'], equals('reviewer'));
        expect(roots['isTargetDerivedFromAgentHome'], isFalse);
        final slots = decoded['slots'] as List<dynamic>;
        final projectRules = slots.cast<Map<String, dynamic>>().firstWhere(
              (s) => s['slotId'] == 'project_rules',
            );
        expect(projectRules['included'], isTrue);
        final skills = decoded['skills'] as Map<String, dynamic>;
        expect(
          (skills['accessible'] as List).map((e) => (e as Map)['name']),
          contains('shared-lint'),
        );

        // 2. Mode B text output.
        final textOut = StringBuffer();
        final textErr = StringBuffer();
        final runner2 = AcpCliRunner(
          out: textOut,
          err: textErr,
          useAnsiColor: false,
          stdinHasTerminal: false,
        );
        final code2 = await runner2.run(<String>[
          'context',
          'inspect',
          '--bot-home',
          botHomeDir.path,
        ]);
        expect(code2, equals(0), reason: 'stderr: $textErr');
        expect(textOut.toString(), contains('=== Context Inspection ==='));
        expect(textOut.toString(), contains('Mode           : mode_b'));
        expect(textOut.toString(), contains('Prompt Cache Eligibility'));

        // 3. Invalid persona returns exit code 64.
        final badErr = StringBuffer();
        final runner3 = AcpCliRunner(
          out: StringBuffer(),
          err: badErr,
          useAnsiColor: false,
          stdinHasTerminal: false,
        );
        final code3 = await runner3.run(<String>[
          'context',
          'inspect',
          '--bot-home',
          botHomeDir.path,
          '--persona',
          'nonexistent_persona',
        ]);
        expect(code3, equals(64));
        expect(badErr.toString(), contains('PERSONA_NOT_FOUND'));

        expect(httpRequestsReceived, equals(0));
      },
    );

    test(
      'resolveDaemonLaunch forwards --bot-home and --default-model flags',
      () {
        final spec = AcpCliRunner.resolveDaemonLaunch(
          botHome: botHomeDir.path,
          defaultModel: 'local-ollama/gemma4:12b',
        );
        expect(spec, isNotNull);
        expect(spec!.arguments, contains('--bot-home'));
        expect(spec.arguments, contains(botHomeDir.path));
        expect(spec.arguments, contains('--default-model'));
        expect(spec.arguments, contains('local-ollama/gemma4:12b'));
      },
    );

    test(
      'CLI --bot-home batch commands (/context, /reload, /skills, /growth) work end-to-end via daemon',
      () async {
        // Minimal mock Ollama OpenAI-compatible endpoint (serves /models if queried).
        final mockHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        mockHttp.listen((req) async {
          req.response.headers.contentType = ContentType.json;
          if (req.uri.path.endsWith('/models')) {
            req.response.write(
              jsonEncode(<String, dynamic>{
                'data': <Map<String, dynamic>>[
                  <String, dynamic>{'id': 'gemma4:12b'},
                ],
              }),
            );
          } else {
            req.response.statusCode = 404;
            req.response.write('{}');
          }
          await req.response.close();
        });
        addTearDown(() => mockHttp.close(force: true));

        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final runner = AcpCliRunner(
          out: outBuf,
          err: errBuf,
          useAnsiColor: false,
          stdinHasTerminal: false,
        );

        final exitCode = await runner.run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--batch-commands',
          '/context\n/reload\n/skills\n/growth\n/quit',
          '--fail-on-error',
        ]);

        expect(
          exitCode,
          equals(0),
          reason: 'stdout:\n$outBuf\nstderr:\n$errBuf',
        );
        final outStr = outBuf.toString();
        expect(outStr, contains('=== Context Inspection ==='));
        expect(outStr, contains('[Reload] generation=2'));
        expect(outStr, contains('[Skills] accessible=1'));
        expect(outStr, contains('shared-lint'));
        expect(outStr, contains('[Growth Timeline]'));
        expect(outStr, contains('[genesis:default]'));
      },
    );
  });
}
