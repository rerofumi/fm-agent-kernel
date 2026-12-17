import 'dart:io';

import 'package:agent_acp/src/cli/cli_args_cursor.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_acp/src/cli/cli_slash_registry.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

void main() {
  group('CliArgsCursor [D-1922]', () {
    test('supports peek, takeNext, takeFlag, hasFlag, and remaining slices',
        () {
      final cursor = CliArgsCursor.parseLine(
        'create --title "Hello World" --auto-start -f pos1 --flag=val pos2',
      );
      expect(cursor.peek, equals('create'));
      expect(cursor.hasFlag('--auto-start'), isTrue);
      expect(cursor.hasFlag('--force', aliases: const <String>['-f']), isTrue);
      expect(cursor.hasFlag('--missing'), isFalse);

      expect(cursor.takeNext(), equals('create'));
      final titleFlag = cursor.takeFlagValue('--title');
      expect(titleFlag.matched, isTrue);
      expect(titleFlag.missingValue, isFalse);
      expect(titleFlag.value, equals('Hello World'));

      expect(cursor.takeFlag('--auto-start'), isTrue);
      expect(cursor.takeFlag('--force', aliases: const <String>['-f']), isTrue);
      expect(cursor.takeNext(), equals('pos1'));

      final eqFlag = cursor.takeFlagValue('--flag');
      expect(eqFlag.matched, isTrue);
      expect(eqFlag.missingValue, isFalse);
      expect(eqFlag.value, equals('val'));

      expect(cursor.remainingTokens, equals(const <String>['pos2']));
      expect(cursor.remainingPositionals, equals(const <String>['pos2']));
      expect(cursor.takeNext(), equals('pos2'));
      expect(cursor.isDone, isTrue);
      expect(cursor.peek, isNull);
      expect(cursor.takeNext(), isNull);
    });

    test('reports missing values for trailing and empty --flag= values', () {
      final trailing = CliArgsCursor(const <String>['--limit']);
      final res1 = trailing.takeFlagValue('--limit');
      expect(res1.matched, isTrue);
      expect(res1.missingValue, isTrue);
      expect(res1.value, isNull);

      final emptyEq = CliArgsCursor(const <String>['--rev=   ']);
      final res2 = emptyEq.takeFlagValue('--rev', requireNonEmpty: true);
      expect(res2.matched, isTrue);
      expect(res2.missingValue, isTrue);

      final noEquals = CliArgsCursor(const <String>['--state=ready']);
      final res3 = noEquals.takeFlagValue('--state', allowEquals: false);
      expect(res3.matched, isFalse);
      expect(noEquals.peek, equals('--state=ready'));
    });
  });

  group('CliIoHelpers [D-1922]', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_cli_io_helpers_');
    });

    tearDown(() {
      safeDeleteDir(tempDir);
    });

    test('readStrictUtf8File preserves raw content without trimming', () {
      final file = File(p.join(tempDir.path, 'note.md'))
        ..writeAsStringSync('  leading and trailing  \n\n');
      final res = CliIoHelpers.readStrictUtf8File(file.path);
      expect(res.errorCode, isNull);
      expect(res.text, equals('  leading and trailing  \n\n'));
    });

    test('readStrictUtf8File fails closed on missing file and invalid UTF-8',
        () {
      final missing = CliIoHelpers.readStrictUtf8File(
        p.join(tempDir.path, 'does_not_exist.md'),
      );
      expect(missing.text, isNull);
      expect(missing.errorCode, equals('ENOENT'));
      expect(missing.errorReason, equals('FILE_NOT_FOUND'));

      final badUtf8 = File(p.join(tempDir.path, 'bad.bin'))
        ..writeAsBytesSync(<int>[0x61, 0xFF, 0xFE, 0x62]);
      final invalid = CliIoHelpers.readStrictUtf8File(badUtf8.path);
      expect(invalid.text, isNull);
      expect(invalid.errorCode, equals('EINVAL'));
      expect(invalid.errorReason, equals('INVALID_UTF8'));
    });

    test('formatRpcError formats code, data.code, and data.reason', () {
      final out = StringBuffer();
      final err = JsonRpcException(
        -32602,
        'Bad argument',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'INVALID_CARD_STATE',
        },
      );
      CliIoHelpers.formatRpcError(out, '[Kanban Error]', err);
      expect(
        out.toString().trim(),
        equals('[Kanban Error] (-32602 EINVAL:INVALID_CARD_STATE) Bad argument'),
      );

      final simpleOut = StringBuffer();
      CliIoHelpers.formatRpcError(
        simpleOut,
        '[Diff Error]',
        err,
        includeDataDetails: false,
      );
      expect(
        simpleOut.toString().trim(),
        equals('[Diff Error] (-32602) Bad argument'),
      );
    });
  });

  group('CliSlashRegistry [D-1922]', () {
    test('rejects duplicate command or alias registration', () {
      final reg = CliSlashRegistry();
      reg.register(
        CliSlashCommandSpec(
          name: '/quit',
          aliases: const <String>['/exit'],
          execute: (_, _) async => const CliLineAction(shouldQuit: true),
        ),
      );

      expect(
        () => reg.register(
          CliSlashCommandSpec(
            name: '/exit',
            execute: (_, _) async => const CliLineAction(),
          ),
        ),
        throwsStateError,
      );
      expect(
        () => reg.register(
          CliSlashCommandSpec(
            name: '/other',
            aliases: const <String>['/quit'],
            execute: (_, _) async => const CliLineAction(),
          ),
        ),
        throwsStateError,
      );
    });

    test(
      'enforces botModeOnly, unknown command fail-closed, mid-turn check, and mode-aware help',
      () async {
        final reg = CliSlashRegistry();
        var botCalled = 0;
        reg.register(
          CliSlashCommandSpec(
            name: '/kanban',
            botModeOnly: true,
            helpCategory: 'Kanban & Board',
            usage: '/kanban list',
            execute: (_, _) async {
              botCalled += 1;
              return const CliLineAction();
            },
          ),
        );
        reg.register(
          CliSlashCommandSpec(
            name: '/ps',
            allowMidTurn: true,
            allowMidTurnArgs: false,
            helpCategory: 'Process',
            usage: '/ps',
            execute: (_, _) async => const CliLineAction(),
          ),
        );
        reg.register(
          CliSlashCommandSpec(
            name: '/kill',
            allowMidTurn: true,
            allowMidTurnArgs: true,
            helpCategory: 'Process',
            usage: '/kill [pid]',
            execute: (_, _) async => const CliLineAction(),
          ),
        );

        final out = StringBuffer();
        // Non-slash returns null.
        expect(
          await reg.tryDispatch(
            trimmedLine: 'hello world',
            isBotMode: false,
            out: out,
          ),
          isNull,
        );

        // Unknown slash fails closed.
        final unknown = await reg.tryDispatch(
          trimmedLine: '/doesnotexist',
          isBotMode: true,
          out: out,
        );
        expect(unknown?.failed, isTrue);
        expect(out.toString(), contains('[Command Error] Unknown slash command'));

        // Bot-only command rejected in Single mode.
        out.clear();
        final blocked = await reg.tryDispatch(
          trimmedLine: '/kanban list',
          isBotMode: false,
          out: out,
        );
        expect(blocked?.failed, isTrue);
        expect(botCalled, equals(0));
        expect(out.toString(), contains('[Mode Error] Command "/kanban"'));

        // Bot-only command succeeds in Bot mode.
        final allowed = await reg.tryDispatch(
          trimmedLine: '/kanban list',
          isBotMode: true,
          out: out,
        );
        expect(allowed?.failed, isFalse);
        expect(botCalled, equals(1));

        // Mid-turn control checks respect allowMidTurnArgs.
        expect(reg.isMidTurnControlCommand('/ps'), isTrue);
        expect(reg.isMidTurnControlCommand('/ps extra'), isFalse);
        expect(reg.isMidTurnControlCommand('/kill'), isTrue);
        expect(reg.isMidTurnControlCommand('/kill 2'), isTrue);
        expect(reg.isMidTurnControlCommand('/kanban'), isFalse);

        // Mode-aware help lines.
        final singleHelp = reg.formatHelpLines(isBotMode: false).join('\n');
        expect(singleHelp, contains('[Single Agent Mode (mode_a) Commands]'));
        expect(singleHelp, isNot(contains('/kanban')));
        expect(singleHelp, contains('/ps'));

        final botHelp = reg.formatHelpLines(isBotMode: true).join('\n');
        expect(
          botHelp,
          contains('[Multi-Persona Bot Mode (mode_b / mode_c) Commands]'),
        );
        expect(botHelp, contains('/kanban list'));
        expect(botHelp, contains('/ps'));
      },
    );

    test('CliSlashCommandHandler registers all standard commands and aliases',
        () {
      final out = StringBuffer();
      final renderer = CliSessionRenderer(out: out, useColor: false);
      final state = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: '/repo',
        agentHomeDir: '/bot',
      );
      final pair = InMemoryAcpStreamPair();
      final peer = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);
      addTearDown(() async {
        await peer.close();
        await pair.close();
      });

      final handler = CliSlashCommandHandler(
        out: out,
        peer: peer,
        state: state,
        renderer: renderer,
        permissionHandler: CliPermissionHandler(
          out: out,
          policy: CliPermissionPolicy.parse('allow_once'),
          renderer: renderer,
        ),
      );

      for (final token in const <String>[
        '/help',
        '/quit',
        '/exit',
        '/attach',
        '/attachments',
        '/detach',
        '/send',
        '/use',
        '/personas',
        '/history',
        '/workspace',
        '/kanban',
        '/board',
        '/rpc',
        '/model',
        '/models',
        '/effort',
        '/reasoning',
        '/permission',
        '/rollback',
        '/status',
        '/cancel',
        '/pause',
        '/stop',
        '/resume',
        '/cont',
        '/kill',
        '/ps',
        '/stack',
        '/diff',
        '/context',
        '/reload',
        '/skills',
        '/growth',
        '/reflect',
        '/answer',
      ]) {
        expect(
          handler.registry.lookup(token),
          isNotNull,
          reason: 'Missing CLI slash command registration for $token',
        );
      }
    });
  });
}
