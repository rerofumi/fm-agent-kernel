import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_kanban_and_board_commands.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

Directory _initBotHome(
  String prefix, {
  List<String> personas = const <String>['implementer', 'reviewer'],
}) {
  return initTempJjRepo(
    prefix: prefix,
    initialFiles: <String, String>{
      'SOUL.md': '# Default Lead\n',
      'AGENTS.md': '# Agents\n',
      'MEMORY.md': '# Memory\n',
      'WORKSPACE.md': '# Workspace\n',
      'profile.yaml': 'display_name: Lead\n',
      for (final id in personas) ...<String, String>{
        'profiles/$id/SOUL.md': '# $id\n',
        'profiles/$id/AGENTS.md': '# $id\n',
        'profiles/$id/profile.yaml': 'display_name: $id\n',
      },
    },
    initialCommit: true,
  );
}

ModelPolicy _allowLocalPolicy() => ModelPolicy(
      config: ModelsConfig.defaults(),
      envLoader: LlmEnvLoader(processEnvironment: const <String, String>{}),
    );

void main() {
  group('WP-3 [D-1819] acp_cli_client /kanban Mainline Commands & Renderer', () {
    test(
      '/help advertises new /kanban subcommands and CliSessionRenderer formats all 5 new board_event kinds while preserving legacy output',
      () {
        final out = StringBuffer();
        final renderer = CliSessionRenderer(out: out, useColor: false);
        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: '/repo',
          agentHomeDir: '/bot',
        )..sessionId = 'sess_cli_help';
        final pair = InMemoryAcpStreamPair();
        final dummyPeer = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);
        addTearDown(() async {
          await dummyPeer.close();
          await pair.close();
        });

        final slash = CliSlashCommandHandler(
          out: out,
          peer: dummyPeer,
          state: state,
          renderer: renderer,
          permissionHandler: CliPermissionHandler(
            out: out,
            policy: CliPermissionPolicy.parse('allow_once'),
            renderer: renderer,
          ),
        );

        unawaited(slash.tryHandle('/help'));
        final helpOut = out.toString();
        expect(
          helpOut,
          contains(
            '/kanban list|show|create|update|transition|next|answer|continue|review|integrate|archive|delete|plan-squash',
          ),
        );

        out.clear();
        // Legacy card_transitioned format preserved verbatim.
        renderer.handleBoardEvent(<String, dynamic>{
          'eventKind': 'card_transitioned',
          'cardId': 'card_01',
          'fromState': 'ready',
          'toState': 'in_progress',
          'personaId': 'default',
        }, state);
        expect(
          out.toString(),
          contains(
            '[Kanban Event] kind=card_transitioned card=card_01 ready->in_progress actor=@default',
          ),
        );

        // New 5 board_event kinds render relevant details.
        out.clear();
        renderer.handleBoardEvent(<String, dynamic>{
          'kind': 'card_integration_started',
          'cardId': 'card_02',
          'personaId': 'implementer',
        }, state);
        renderer.handleBoardEvent(<String, dynamic>{
          'kind': 'card_integrated',
          'cardId': 'card_02',
          'personaId': 'implementer',
          'details': <String, dynamic>{
            'integrationStatus': 'integrated',
            'integratedCommitId': '1234567890abcdef',
            'finalizerCommitId': 'fedcba0987654321',
          },
        }, state);
        renderer.handleBoardEvent(<String, dynamic>{
          'kind': 'card_integration_failed',
          'cardId': 'card_03',
          'fromState': 'done',
          'toState': 'conflict',
          'message': 'Merge conflict on lib/a.dart',
          'details': <String, dynamic>{
            'reason': 'MAINLINE_MERGE_CONFLICT',
            'conflictedFiles': <String>['lib/a.dart'],
          },
        }, state);
        renderer.handleBoardEvent(<String, dynamic>{
          'kind': 'card_workspace_archived',
          'cardId': 'card_02',
          'details': <String, dynamic>{'workspaceName': 'ws-card-card_02'},
        }, state);
        renderer.handleBoardEvent(<String, dynamic>{
          'kind': 'plan_squashed',
          'cardId': 'card_acc',
          'details': <String, dynamic>{
            'planDir': 'docs/plan_20261216_x',
            'squashedChangeId': 'sqchg123',
            'squashedCommitId': 'sqcom456',
          },
        }, state);

        final rendered = out.toString();
        expect(
          rendered,
          contains('[Kanban Event] kind=card_integration_started card=card_02'),
        );
        expect(rendered, contains('status=integrating'));
        expect(
          rendered,
          contains('[Kanban Event] kind=card_integrated card=card_02'),
        );
        expect(rendered, contains('commit=1234567890abcdef'));
        expect(rendered, contains('finalizer=fedcba0987654321'));
        expect(
          rendered,
          contains(
            '[Kanban Event] kind=card_integration_failed card=card_03 done->conflict',
          ),
        );
        expect(rendered, contains('reason=MAINLINE_MERGE_CONFLICT'));
        expect(rendered, contains('conflicts=[lib/a.dart]'));
        expect(
          rendered,
          contains('[Kanban Event] kind=card_workspace_archived card=card_02'),
        );
        expect(rendered, contains('workspace=ws-card-card_02'));
        expect(
          rendered,
          contains('[Kanban Event] kind=plan_squashed card=card_acc'),
        );
        expect(rendered, contains('plan=docs/plan_20261216_x'));
        expect(rendered, contains('squashedChangeId=sqchg123'));
      },
    );

    test(
      '/kanban create/update --depends-on, list/show badges, integrate, archive, delete (--keep-change), and plan-squash execute cleanly over mock/real RPC',
      () async {
        final recordedCalls = <({String method, Map<String, dynamic> params})>[];
        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
          onRequest: (method, params) async {
            recordedCalls.add(
              (method: method, params: Map<String, dynamic>.from(params)),
            );
            switch (method) {
              case '_fm_agent_os/board_create':
                return <String, dynamic>{
                  'autoStarted': false,
                  'card': <String, dynamic>{
                    'cardId': params['cardId'] ?? 'c_new',
                    'title': params['title'],
                    'state': 'backlog',
                    'workspaceName': 'ws-card-${params['cardId'] ?? 'c_new'}',
                    'dependsOnCardIds':
                        params['dependsOnCardIds'] ?? const <String>[],
                  },
                };
              case '_fm_agent_os/board_update':
                return <String, dynamic>{
                  'card': <String, dynamic>{
                    'cardId': params['cardId'],
                    'state': 'backlog',
                    'dependsOnCardIds':
                        params['dependsOnCardIds'] ?? const <String>[],
                  },
                };
              case '_fm_agent_os/board_list':
                return <String, dynamic>{
                  'mode': 'mode_c',
                  'isIdle': true,
                  'activeCardRuns': 0,
                  'queuedCardEvents': 0,
                  'integratingCardCount': 1,
                  'cards': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'cardId': 'wp_1',
                      'title': 'WP 1',
                      'state': 'done',
                      'column': 'done',
                      'integrationStatus': 'integrated',
                      'integratedCommitId': 'a1b2c3d4e5f60000',
                      'workspaceArchived': true,
                      'dependsOnCardIds': const <String>[],
                      'unmetDependencyCardIds': const <String>[],
                    },
                    <String, dynamic>{
                      'cardId': 'wp_2',
                      'title': 'WP 2',
                      'state': 'backlog',
                      'column': 'backlog',
                      'integrationStatus': 'not_integrated',
                      'workspaceArchived': false,
                      'dependsOnCardIds': const <String>['wp_1', 'wp_x'],
                      'unmetDependencyCardIds': const <String>['wp_x'],
                    },
                    <String, dynamic>{
                      'cardId': 'wp_3',
                      'title': 'WP 3',
                      'state': 'conflict',
                      'column': 'blocked',
                      'integrationStatus': 'conflict',
                      'conflictedFiles': const <String>['lib/main.dart'],
                      'workspaceArchived': false,
                      'dependsOnCardIds': const <String>[],
                      'unmetDependencyCardIds': const <String>[],
                    },
                  ],
                };
              case '_fm_agent_os/board_retry_integrate':
                return <String, dynamic>{
                  'card': <String, dynamic>{
                    'cardId': params['cardId'],
                    'state': 'done',
                    'integrationStatus': 'integrated',
                    'integratedCommitId': 'deadbeef1234',
                  },
                };
              case '_fm_agent_os/board_archive':
                return <String, dynamic>{
                  'card': <String, dynamic>{
                    'cardId': params['cardId'],
                    'state': 'done',
                    'workspaceArchived': true,
                  },
                  'archivedCardIds': <String>[params['cardId'] as String, 'p_1'],
                  'alreadyArchived': false,
                };
              case '_fm_agent_os/board_delete':
                return <String, dynamic>{
                  'deletedCardId': params['cardId'],
                  'cascadedArchivedCardIds': const <String>['p_1'],
                };
              case '_fm_agent_os/board_plan_squash':
                return <String, dynamic>{
                  'planDir': params['planDir'] ?? 'docs/plan_20261216_cli',
                  'squashedChangeId': 'sq_chg_1',
                  'squashedCommitId': 'sq_com_1',
                  'squashedCardIds': const <String>['wp_1', 'acc_1'],
                };
              default:
                throw JsonRpcException(
                  JsonRpcErrorCodes.methodNotFound,
                  'Unexpected: $method',
                );
            }
          },
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await serverPeer.close();
          await clientPeer.close();
          await pair.close();
        });

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: '/repo',
          agentHomeDir: '/bot',
        )..sessionId = 'sess_cli_ops';

        Future<(CliLineAction, String)> runCmd(String line) async {
          final out = StringBuffer();
          final cmd = CliKanbanAndBoardCommands(
            out: out,
            peer: clientPeer,
            state: state,
          );
          final act = await cmd.handleKanban(line);
          return (act, out.toString());
        }

        // 1. /kanban create --depends-on
        final (cAct, cOut) = await runCmd(
          '/kanban create "Child" --id c_child --depends-on wp_1,wp_2',
        );
        expect(cAct.failed, isFalse, reason: cOut);
        expect(cOut, contains('deps=[wp_1,wp_2]'));
        expect(
          recordedCalls.last.params['dependsOnCardIds'],
          equals(<String>['wp_1', 'wp_2']),
        );

        // Invalid empty --depends-on fails closed before RPC.
        final (badDepAct, badDepOut) = await runCmd(
          '/kanban create "Bad" --depends-on "wp_1,,wp_2"',
        );
        expect(badDepAct.failed, isTrue);
        expect(badDepOut, contains('INVALID_DEPENDENCY_CARD_ID'));

        // 2. /kanban update --depends-on none
        final (uAct, uOut) = await runCmd(
          '/kanban update c_child --depends-on none',
        );
        expect(uAct.failed, isFalse, reason: uOut);
        expect(uOut, contains('deps=[]'));
        expect(recordedCalls.last.params['dependsOnCardIds'], isEmpty);

        // 3. /kanban list & /kanban show show integrationStatus badges & deps
        final (lAct, lOut) = await runCmd('/kanban list');
        expect(lAct.failed, isFalse, reason: lOut);
        expect(lOut, contains('integrating=1'));
        expect(lOut, contains('wp_1 [done] [integrated:a1b2c3d4] [archived]'));
        expect(lOut, contains('wp_2 [backlog]'));
        expect(lOut, contains('deps=[wp_1,wp_x] unmet=[wp_x]'));
        expect(lOut, contains('wp_3 [conflict] [conflict]'));

        final (sAct, sOut) = await runCmd('/kanban show wp_1');
        expect(sAct.failed, isFalse, reason: sOut);
        expect(sOut, contains('[integrated:a1b2c3d4] [archived]'));
        expect(sOut, contains('integratedCommitId: a1b2c3d4e5f60000'));

        // 4. /kanban integrate
        final (iAct, iOut) = await runCmd('/kanban integrate wp_3');
        expect(iAct.failed, isFalse, reason: iOut);
        expect(
          iOut,
          contains(
            '[Kanban Integrate] cardId=wp_3 state=done integrationStatus=integrated integratedCommitId=deadbeef1234',
          ),
        );

        // 5. /kanban archive
        final (aAct, aOut) = await runCmd('/kanban archive wp_1');
        expect(aAct.failed, isFalse, reason: aOut);
        expect(
          aOut,
          contains(
            '[Kanban Archive] cardId=wp_1 alreadyArchived=false archivedCardIds=[wp_1,p_1]',
          ),
        );

        // 6. /kanban delete & --keep-change
        final (dAct1, dOut1) = await runCmd('/kanban delete wp_2');
        expect(dAct1.failed, isFalse, reason: dOut1);
        expect(recordedCalls.last.params.containsKey('abandonChange'), isFalse);
        expect(
          dOut1,
          contains(
            '[Kanban Delete] deletedCardId=wp_2 cascadedArchivedCardIds=[p_1]',
          ),
        );

        final (dAct2, _) = await runCmd('/kanban delete wp_2 --keep-change');
        expect(dAct2.failed, isFalse);
        expect(recordedCalls.last.params['abandonChange'], isFalse);

        // 7. /kanban plan-squash with planDir vs cardId
        final (sqPlanAct, sqPlanOut) = await runCmd(
          '/kanban plan-squash docs/plan_20261216_cli --message "feat: squash all"',
        );
        expect(sqPlanAct.failed, isFalse, reason: sqPlanOut);
        expect(recordedCalls.last.params['planDir'], 'docs/plan_20261216_cli');
        expect(recordedCalls.last.params.containsKey('cardId'), isFalse);
        expect(recordedCalls.last.params['message'], 'feat: squash all');
        expect(
          sqPlanOut,
          contains(
            '[Kanban Plan Squash] planDir=docs/plan_20261216_cli squashedChangeId=sq_chg_1 squashedCommitId=sq_com_1',
          ),
        );

        final (sqCardAct, _) = await runCmd('/kanban plan-squash acc_1');
        expect(sqCardAct.failed, isFalse);
        expect(recordedCalls.last.params['cardId'], 'acc_1');
        expect(recordedCalls.last.params.containsKey('planDir'), isFalse);
      },
    );

    test(
      'end-to-end /kanban plan-squash against real AcpServer routes session/request_permission through CliPermissionHandler',
      () async {
        const planDir = 'docs/plan_20261216_cli_e2e';
        final botHome = _initBotHome('fm_wp3_cli_sq_home_');
        final repo = initTempJjRepo(
          prefix: 'fm_wp3_cli_sq_repo_',
          initialFiles: <String, String>{
            'README.md': '# Base\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_cli_e2e` | Light | CLI Squash | accepting | — | wip |\n',
            '$planDir/90_status.md': 'tier: Light\n'
                'state: accepting\n'
                'worklog: disabled\n\n'
                '## REQの実装・受け入れ\n'
                '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                '| REQ-01 | CLI | D-01 | 今回実装 | test | E1 | WP-1 | implemented | ok | pass |\n\n'
                '## 本流統合状態\n'
                '- **統合状態**: `統合待ち`\n',
          },
          initialCommit: true,
        );

        final cliOut = StringBuffer();
        final renderer = CliSessionRenderer(out: cliOut, useColor: false);
        final permHandler = CliPermissionHandler(
          out: cliOut,
          policy: CliPermissionPolicy.parse('reject_once,allow_once'),
          renderer: renderer,
        );

        final pair = InMemoryAcpStreamPair();
        final server = AcpServer(
          peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
          config: AcpServerConfig(
            startupModel: 'local-ollama/gemma4:12b',
            modelPolicy: _allowLocalPolicy(),
            defaultAgentHomeDir: botHome.path,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: ScriptedFakeLlmDriver(),
                },
                contextWindowSource: const FixedContextWindowSource(),
              ),
            ),
          ),
        );
        final client = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onRequest: (method, params) async {
            if (method == 'session/request_permission') {
              return permHandler.handlePermissionRequest(params);
            }
            throw JsonRpcException(
              JsonRpcErrorCodes.methodNotFound,
              'Unhandled: $method',
            );
          },
        );
        addTearDown(() async {
          await server.dispose();
          await client.close();
          await pair.close();
        });

        final newRes = await client.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': repo.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHome.path,
              'fm_agent_os/personaId': 'default',
              'fm_agent_os/contextId': 'chat:main',
            },
          },
        ) as Map<String, dynamic>;

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: repo.path,
          agentHomeDir: botHome.path,
        )..sessionId = newRes['sessionId'] as String;

        final cmd = CliKanbanAndBoardCommands(
          out: cliOut,
          peer: client,
          state: state,
        );

        await cmd.handleKanban(
          '/kanban create "WP-1" --id cli_wp1 --ac "Plan: $planDir | Kind: wp"',
        );
        await cmd.handleKanban(
          '/kanban create "Acceptance" --id cli_acc --ac "Plan: $planDir | Kind: acceptance" --depends-on cli_wp1',
        );

        final coord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repo.path,
        )!;

        // Complete cli_wp1
        await coord.transitionCard(
          cardId: 'cli_wp1',
          toState: kanban.BoardCardState.ready,
        );
        await coord.transitionCard(
          cardId: 'cli_wp1',
          toState: kanban.BoardCardState.inProgress,
        );
        File(p.join(coord.getCard('cli_wp1')!.workspaceRoot, 'cli_feat.txt'))
            .writeAsStringSync('cli feat\n');
        await coord.syncCardAndCascade('cli_wp1');
        await coord.transitionCard(
          cardId: 'cli_wp1',
          toState: kanban.BoardCardState.review,
        );
        await coord.transitionCard(
          cardId: 'cli_wp1',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));

        // Complete cli_acc (auto-promoted to ready)
        await coord.transitionCard(
          cardId: 'cli_acc',
          toState: kanban.BoardCardState.inProgress,
        );
        File(p.join(coord.getCard('cli_acc')!.workspaceRoot, 'cli_acc.txt'))
            .writeAsStringSync('cli acc\n');
        await coord.syncCardAndCascade('cli_acc');
        await coord.transitionCard(
          cardId: 'cli_acc',
          toState: kanban.BoardCardState.review,
        );
        await coord.transitionCard(
          cardId: 'cli_acc',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));

        // 1st attempt: reject_once from CliPermissionHandler -> EPERM: APPROVAL_DENIED.
        cliOut.clear();
        final rejAct = await cmd.handleKanban('/kanban plan-squash $planDir');
        expect(rejAct.failed, isTrue);
        expect(cliOut.toString(), contains('APPROVAL_DENIED'));

        // 2nd attempt: allow_once from CliPermissionHandler -> squashes cleanly.
        cliOut.clear();
        final okAct = await cmd.handleKanban(
          '/kanban plan-squash $planDir --message "feat(cli): single commit"',
        );
        expect(okAct.failed, isFalse, reason: cliOut.toString());
        expect(
          cliOut.toString(),
          contains('[Kanban Plan Squash] planDir=$planDir'),
        );
        expect(
          cliOut.toString(),
          contains('cards=[cli_wp1,cli_acc]'),
        );

        // /kanban prune deletes all done cards cleanly.
        cliOut.clear();
        final pruneAct = await cmd.handleKanban('/kanban prune');
        expect(pruneAct.failed, isFalse, reason: cliOut.toString());
        expect(cliOut.toString(), contains('[Kanban Prune] deleted=2 failed=0'));
        expect(coord.cards, isEmpty);
      },
    );
  });
}
