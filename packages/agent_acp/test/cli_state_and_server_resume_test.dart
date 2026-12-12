import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_mode_and_session_state.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

void main() {
  group('CliSessionState multi-session state machine [D-1603]', () {
    test('formats mode, kernelModeWire, targetSummary, and REPL prompt', () {
      final single = CliSessionState(
        cliMode: ResolvedCliMode.single,
        cwd: p.join(Directory.systemTemp.path, 'repo_a'),
      );
      expect(single.isBotMode, isFalse);
      expect(single.kernelModeWire, equals('mode_a'));
      expect(single.targetKind, equals(CliTargetKind.single));
      expect(single.targetSummary, equals('single (mode_a)'));
      expect(single.formatReplPrompt(), equals('> '));

      final botHome = p.join(Directory.systemTemp.path, 'bot_home');
      final extCwd = p.join(Directory.systemTemp.path, 'ext_repo');

      final botB = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: botHome,
        agentHomeDir: botHome,
      );
      expect(botB.isBotMode, isTrue);
      expect(botB.kernelModeWire, equals('mode_b'));
      expect(botB.targetKind, equals(CliTargetKind.group));
      expect(botB.targetSummary, equals('group (chat:group)'));
      expect(botB.formatReplPrompt(), equals('[bot:group]> '));

      final botC = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: extCwd,
        agentHomeDir: botHome,
        targetKind: CliTargetKind.direct,
        activeDirectPersonaId: 'reviewer',
      );
      expect(botC.kernelModeWire, equals('mode_c'));
      expect(botC.targetSummary, equals('@reviewer (chat:direct:reviewer)'));
      expect(botC.formatReplPrompt(), equals('[bot:@reviewer]> '));
    });

    test(
      'syncs projected fields bidirectionally across group <-> direct switches and evictDeletedPersona',
      () {
        final botHome = p.join(Directory.systemTemp.path, 'bot_sync');
        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: botHome,
          agentHomeDir: botHome,
        );

        final defaultEntry = CliPersonaSessionEntry(
          personaId: 'default',
          contextId: 'chat:direct:default',
          sessionId: 'sess_default',
          currentModel: 'local-ollama/gemma4:12b',
          currentReasoningEffort: 'low',
          jjChangeId: 'chg_def',
          jjOpId: 'op_def',
          txState: 'readOnly',
          totalTokensUsed: 100,
        );
        state.registerDirectSession(defaultEntry);
        state.loadProjectedFromEntry(defaultEntry);
        expect(state.baselineDefaultSession, same(defaultEntry));
        expect(state.sessionId, equals('sess_default'));

        // Mutate projected fields while on group target -> syncs to baselineDefaultSession.
        state.updateConfigOptions(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'model',
            'currentValue': 'openrouter/openai/gpt-4.1',
            'options': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': 'openrouter/openai/gpt-4.1',
                'name': 'GPT-4.1',
              },
            ],
          },
          <String, dynamic>{
            'id': 'reasoning_effort',
            'currentValue': 'high',
            'options': <Map<String, dynamic>>[
              <String, dynamic>{'value': 'default', 'name': 'auto'},
              <String, dynamic>{'value': 'high', 'name': 'High'},
            ],
          },
        ]);
        state.updateJjMeta(<String, dynamic>{
          'jjChangeId': 'chg_def_2',
          'jjOpId': 'op_def_2',
          'txState': 'active',
        });
        expect(defaultEntry.currentModel, equals('openrouter/openai/gpt-4.1'));
        expect(defaultEntry.currentReasoningEffort, equals('high'));
        expect(defaultEntry.jjChangeId, equals('chg_def_2'));

        // Switch to @reviewer direct session.
        final reviewerEntry = CliPersonaSessionEntry(
          personaId: 'reviewer',
          contextId: 'chat:direct:reviewer',
          sessionId: 'sess_reviewer',
          currentModel: 'local-ollama/qwen3.8:27b',
          currentReasoningEffort: 'medium',
          jjChangeId: 'chg_rev',
          jjOpId: 'op_rev',
          txState: 'readOnly',
          totalTokensUsed: 42,
        );
        state.activateDirectEntry(reviewerEntry);
        expect(state.targetKind, equals(CliTargetKind.direct));
        expect(state.activeDirectPersonaId, equals('reviewer'));
        expect(state.sessionId, equals('sess_reviewer'));
        expect(state.currentModel, equals('local-ollama/qwen3.8:27b'));
        expect(state.currentReasoningEffort, equals('medium'));
        expect(state.formatReplPrompt(), equals('[bot:@reviewer]> '));

        // Apply turn summary on reviewer -> syncs only to reviewerEntry.
        state.applyTurnSummary(<String, dynamic>{
          'jjChangeId': 'chg_rev_2',
          'jjOpId': 'op_rev_2',
          'txState': 'committed',
          'totalTokensUsed': 250,
        });
        expect(reviewerEntry.totalTokensUsed, equals(250));
        expect(defaultEntry.totalTokensUsed, equals(100));

        // Switch back to group -> restores baselineDefaultSession projection.
        state.activateGroupTarget();
        expect(state.targetKind, equals(CliTargetKind.group));
        expect(state.activeDirectPersonaId, isNull);
        expect(state.sessionId, equals('sess_default'));
        expect(state.currentModel, equals('openrouter/openai/gpt-4.1'));
        expect(state.totalTokensUsed, equals(100));

        // Switch back to reviewer and evict reviewer -> falls back to group & removes cache.
        state.activateDirectEntry(reviewerEntry);
        expect(state.sessionId, equals('sess_reviewer'));
        final affected = state.evictDeletedPersona('REVIEWER');
        expect(affected, isTrue);
        expect(state.directSessionsByLowerPersona.containsKey('reviewer'),
            isFalse);
        expect(state.targetKind, equals(CliTargetKind.group));
        expect(state.activeDirectPersonaId, isNull);
        expect(state.sessionId, equals('sess_default'));
        expect(state.currentModel, equals('openrouter/openai/gpt-4.1'));
      },
    );

    test('retainOnlyActiveDirectSessionForSameBotHome drops non-primary cache',
        () {
      final botHome = p.join(Directory.systemTemp.path, 'bot_retain');
      final state = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: botHome,
        agentHomeDir: botHome,
      );
      final defEntry = CliPersonaSessionEntry(
        personaId: 'default',
        contextId: 'chat:direct:default',
        sessionId: 'sess_def',
      );
      final revEntry = CliPersonaSessionEntry(
        personaId: 'reviewer',
        contextId: 'chat:direct:reviewer',
        sessionId: 'sess_rev',
      );
      state.registerDirectSession(defEntry);
      state.activateDirectEntry(revEntry);

      state.retainOnlyActiveDirectSessionForSameBotHome();
      expect(state.directSessionsByLowerPersona.keys, equals(<String>['reviewer']));
      expect(state.baselineDefaultSession, isNull);
    });

    test('CliLineAction and cliAsStringMap helpers work as expected', () {
      const ok = CliLineAction();
      expect(ok.shouldQuit, isFalse);
      expect(ok.failed, isFalse);

      const fail = CliLineAction(failed: true);
      expect(fail.failed, isTrue);

      expect(cliAsStringMap(null), isEmpty);
      expect(cliAsStringMap('not-a-map'), isEmpty);
      expect(
        cliAsStringMap(<Object, Object>{'k': 1}),
        equals(<String, dynamic>{'k': 1}),
      );
    });
  });

  group('AcpServer cold --resume-session reload & onStatus configOptions [D-1613]',
      () {
    late Directory botHomeDir;
    late Directory targetRepoDir;

    void initJjRepo(Directory dir) {
      final res = Process.runSync(
        'jj',
        const <String>['--no-pager', 'git', 'init', '--colocate'],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      expect(res.exitCode, equals(0), reason: '${res.stderr}');
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'config', 'set', '--repo', 'user.name', 'WP1'],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'config',
          'set',
          '--repo',
          'user.email',
          'wp1@example.com',
        ],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
    }

    setUp(() {
      botHomeDir = Directory.systemTemp.createTempSync('fm_wp1_bot_home_');
      targetRepoDir = Directory.systemTemp.createTempSync('fm_wp1_target_');
      initJjRepo(botHomeDir);
      initJjRepo(targetRepoDir);
      File(p.join(botHomeDir.path, 'SOUL.md')).writeAsStringSync('# Bot Soul\n');
    });

    tearDown(() {
      safeDeleteDir(botHomeDir);
      safeDeleteDir(targetRepoDir);
    });

    test(
      'cold AcpServer reloads persisted Bot session in 1 _fm_agent_os/status call with configOptions and rejects unknown ID',
      () async {
        // 1. First server: open Bot session, select a model, persist snapshot, then dispose.
        final pair1 = InMemoryAcpStreamPair();
        final server1 = AcpServer(
          peer: JsonRpcPeer(input: pair1.serverIn, output: pair1.serverOut),
        );
        final client1 = JsonRpcPeer(
          input: pair1.clientIn,
          output: pair1.clientOut,
        );

        final newRes = await client1.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': targetRepoDir.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHomeDir.path,
              'fm_agent_os/personaId': 'default',
              'fm_agent_os/contextId': 'chat:direct:default',
            },
          },
        ) as Map<String, dynamic>;
        final persistedSessionId = newRes['sessionId'] as String;
        expect(persistedSessionId, isNotEmpty);

        // Explicitly persist snapshot via session/set_config_option (triggers saveSessionSnapshot in Bot mode).
        await client1.sendRequest(
          'session/set_config_option',
          <String, dynamic>{
            'sessionId': persistedSessionId,
            'configId': 'reasoning_effort',
            'value': 'high',
          },
        );

        await server1.dispose();
        await pair1.close();

        // 2. Cold second server (no session/new called): _fm_agent_os/status reloads from disk in 1 call.
        final pair2 = InMemoryAcpStreamPair();
        final server2 = AcpServer(
          peer: JsonRpcPeer(input: pair2.serverIn, output: pair2.serverOut),
        );
        addTearDown(() async {
          await server2.dispose();
          await pair2.close();
        });
        final client2 = JsonRpcPeer(
          input: pair2.clientIn,
          output: pair2.clientOut,
        );

        final statusRes = await client2.sendRequest(
          '_fm_agent_os/status',
          <String, dynamic>{
            'sessionId': persistedSessionId,
            'cwd': targetRepoDir.path,
            'agentHomeDir': botHomeDir.path,
          },
        ) as Map<String, dynamic>;

        expect(statusRes['sessionId'], equals(persistedSessionId));
        expect(statusRes['model'], isA<String>());
        expect(statusRes['selectedReasoningEffort'], equals('high'));
        expect(statusRes['executionRoots'], isA<Map<String, dynamic>>());
        expect(statusRes['sessionKey'], isA<Map<String, dynamic>>());
        expect(statusRes['jjChangeId'], isA<String>());
        expect(statusRes['jjOpId'], isA<String>());
        expect(statusRes['txState'], isA<String>());

        final configOptions = statusRes['configOptions'];
        expect(configOptions, isA<List<dynamic>>());
        final optIds = (configOptions as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map((m) => m['id'])
            .toSet();
        expect(optIds, containsAll(<String>['model', 'reasoning_effort']));

        // 3. Non-existent sessionId fails closed with JsonRpcException (-32602).
        await expectLater(
          client2.sendRequest(
            '_fm_agent_os/status',
            <String, dynamic>{
              'sessionId': 'sess_does_not_exist_9999',
              'cwd': targetRepoDir.path,
              'agentHomeDir': botHomeDir.path,
            },
          ),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              equals(JsonRpcErrorCodes.invalidParams),
            ),
          ),
        );
      },
    );
  });
}
