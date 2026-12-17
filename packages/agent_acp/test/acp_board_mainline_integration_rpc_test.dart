import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

const Set<String> _allowedUpdateKeys = <String>{
  'sessionUpdate',
  'content',
  'toolCallId',
  'title',
  'kind',
  'status',
  'locations',
  'used',
  'size',
  'cost',
  'configOptions',
  'entries',
  '_meta',
};

Directory _initBotHome(
  String prefix, {
  List<String> personas = const <String>['architect', 'implementer', 'reviewer'],
}) {
  return initTempJjRepo(
    prefix: prefix,
    initialFiles: <String, String>{
      'SOUL.md': '# Default Lead\nLead orchestrator.\n',
      'AGENTS.md': '# Agents\n',
      'MEMORY.md': '# Memory\n',
      'WORKSPACE.md': '# Workspace\n',
      'profile.yaml': 'display_name: Lead\nicon: preset:lead\n',
      for (final id in personas) ...<String, String>{
        'profiles/$id/SOUL.md': '# $id\nSpecialist $id.\n',
        'profiles/$id/AGENTS.md': '# $id Rules\n',
        'profiles/$id/MEMORY.md': '# $id Memory\n',
        'profiles/$id/profile.yaml': 'display_name: $id\n',
      },
    },
    initialCommit: true,
    initialCommitMessage: 'seed bot home',
  );
}

ModelPolicy _allowLocalPolicy() => ModelPolicy(
      config: ModelsConfig.defaults(),
      envLoader: LlmEnvLoader(processEnvironment: const <String, String>{}),
    );

Future<void> _waitForCondition(
  Future<bool> Function() predicate, {
  Duration timeout = const Duration(seconds: 20),
  Duration pollInterval = const Duration(milliseconds: 50),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await predicate()) {
      return;
    }
    await Future<void>.delayed(pollInterval);
  }
  fail('Condition not met within ${timeout.inMilliseconds}ms.');
}

void main() {
  group('WP-3 [D-1818] ACP Board Mainline Integration RPCs & Notifications', () {
    test(
      'board_create / batch_create / update / list support dependsOnCardIds, unmetDependencyCardIds, integratingCardCount, and board_event notifications while keeping session/update pure',
      () async {
        final botHome = _initBotHome('fm_wp3_rpc_deps_home_');
        final repo = initTempJjRepo(
          prefix: 'fm_wp3_rpc_deps_repo_',
          initialFiles: const <String, String>{'README.md': '# RPC Deps\n'},
          initialCommit: true,
        );

        final fakeLlm = ScriptedFakeLlmDriver(
          onChat: (request, cancelToken) => <LlmStreamEvent>[
            makeLlmDoneEvent(content: 'Done'),
          ],
        );

        final sessionUpdates = <Map<String, dynamic>>[];
        final boardEvents = <Map<String, dynamic>>[];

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
                  LlmProviderId.localOllama: fakeLlm,
                },
                contextWindowSource: const FixedContextWindowSource(),
              ),
            ),
          ),
        );
        final client = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onNotification: (method, params) {
            if (method == 'session/update') {
              sessionUpdates.add(Map<String, dynamic>.from(params));
            } else if (method == '_fm_agent_os/board_event') {
              boardEvents.add(Map<String, dynamic>.from(params));
            }
          },
        );
        addTearDown(() async {
          await server.dispose();
          await client.close();
          await pair.close();
        });

        await client.sendRequest(
          'initialize',
          const <String, dynamic>{'protocolVersion': 1},
        );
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
        final sid = newRes['sessionId'] as String;

        // 1. Create root card_1, then board_create(autoStart: true) depending on card_1 -> ECONFLICT: UNMET_CARD_DEPENDENCIES.
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'card_1',
          'title': 'Root Card',
          'assigneePersonaId': 'implementer',
          'reviewerPersonaId': 'reviewer',
        });

        await expectLater(
          client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
            'sessionId': sid,
            'cardId': 'card_blocked',
            'title': 'Blocked Start',
            'dependsOnCardIds': const <String>['card_1'],
            'autoStart': true,
          }),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'UNMET_CARD_DEPENDENCIES',
            ),
          ),
        );

        // 2. board_batch_create with existing cardId + intra-batch tempId dependencies.
        final batchRes = await client.sendRequest(
          '_fm_agent_os/board_batch_create',
          <String, dynamic>{
            'sessionId': sid,
            'items': const <Map<String, dynamic>>[
              <String, dynamic>{
                'tempId': 'step_a',
                'title': 'Batch Step A',
                'dependsOnCardIds': <String>['card_1'],
                'assigneePersonaId': 'implementer',
              },
              <String, dynamic>{
                'tempId': 'step_b',
                'title': 'Batch Step B',
                'dependsOnCardIds': <String>['step_a'],
                'assigneePersonaId': 'implementer',
              },
            ],
          },
        ) as Map<String, dynamic>;
        final batchCards =
            (batchRes['cards'] as List<dynamic>).cast<Map<String, dynamic>>();
        expect(batchCards, hasLength(2));
        final stepACard = batchCards[0];
        final stepBCard = batchCards[1];
        expect(stepACard['dependsOnCardIds'], equals(<String>['card_1']));
        expect(stepACard['unmetDependencyCardIds'], equals(<String>['card_1']));
        expect(
          stepBCard['dependsOnCardIds'],
          equals(<String>[stepACard['cardId'] as String]),
        );

        // 3. board_update clears dependsOnCardIds with [] and null.
        final updAdd = await client.sendRequest(
          '_fm_agent_os/board_update',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': stepACard['cardId'],
            'dependsOnCardIds': const <String>['card_1'],
          },
        ) as Map<String, dynamic>;
        expect(
          (updAdd['card'] as Map<String, dynamic>)['dependsOnCardIds'],
          equals(<String>['card_1']),
        );

        final updClearNull = await client.sendRequest(
          '_fm_agent_os/board_update',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': stepACard['cardId'],
            'dependsOnCardIds': null,
          },
        ) as Map<String, dynamic>;
        expect(
          (updClearNull['card'] as Map<String, dynamic>)['dependsOnCardIds'],
          isEmpty,
        );
        expect(
          (updClearNull['card'] as Map<String, dynamic>)['unmetDependencyCardIds'],
          isEmpty,
        );

        // Restore dependency on card_1 for auto-promotion check.
        await client.sendRequest(
          '_fm_agent_os/board_update',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': stepACard['cardId'],
            'dependsOnCardIds': const <String>['card_1'],
          },
        );

        // 4. board_list exposes unmetDependencyCardIds and integratingCardCount.
        final listBefore = await client.sendRequest(
          '_fm_agent_os/board_list',
          <String, dynamic>{'sessionId': sid},
        ) as Map<String, dynamic>;
        expect(listBefore['integratingCardCount'], isA<int>());
        final cardsBefore =
            (listBefore['cards'] as List<dynamic>).cast<Map<String, dynamic>>();
        final listedStepA =
            cardsBefore.firstWhere((c) => c['cardId'] == stepACard['cardId']);
        expect(listedStepA['unmetDependencyCardIds'], equals(<String>['card_1']));

        // 5. Transition card_1 through review -> done -> auto-integrate & auto-archive.
        await client.sendRequest(
          '_fm_agent_os/board_transition',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'card_1',
            'toState': 'ready',
          },
        );
        final coord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repo.path,
        )!;
        await coord.waitForIdle(timeout: const Duration(seconds: 20));

        // Write a real change into card_1 workspace so it integrates as `integrated` (not skipped_empty).
        final ws1 = coord.getCard('card_1')!.workspaceRoot;
        File(p.join(ws1, 'feature_1.txt')).writeAsStringSync('feature 1\n');
        await coord.syncCardAndCascade('card_1');

        await client.sendRequest(
          '_fm_agent_os/board_transition',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'card_1',
            'toState': 'done',
            'actorType': 'bot',
            'actorPersonaId': 'reviewer',
          },
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));

        await _waitForCondition(
          () async =>
              boardEvents.any((e) => e['kind'] == 'card_workspace_archived'),
        );
        final kinds = boardEvents.map((e) => e['kind']).toSet();
        expect(
          kinds,
          containsAll(<String>[
            'card_integration_started',
            'card_integrated',
            'card_workspace_archived',
          ]),
        );

        // Verify integrated event carries standard schema fields.
        final integratedEv =
            boardEvents.firstWhere((e) => e['kind'] == 'card_integrated');
        expect(integratedEv['cardId'], 'card_1');
        expect(integratedEv['state'], 'done');
        expect(integratedEv['card'], isA<Map<String, dynamic>>());
        expect(integratedEv['timestampUtc'], isA<String>());

        // Verify session/update purity (E3-5: zero extra root keys).
        expect(sessionUpdates, isNotEmpty);
        for (final frame in sessionUpdates) {
          final update = Map<String, dynamic>.from(frame['update'] as Map);
          for (final key in update.keys) {
            expect(
              _allowedUpdateKeys.contains(key),
              isTrue,
              reason: 'Forbidden root key "$key" in session/update: $update',
            );
          }
        }
      },
    );

    test(
      'board_retry_integrate, board_archive, and board_delete enforce conflict/SoD/descendant/dependency contracts',
      () async {
        final botHome = _initBotHome('fm_wp3_rpc_ops_home_');
        final repo = initTempJjRepo(
          prefix: 'fm_wp3_rpc_ops_repo_',
          initialFiles: const <String, String>{'shared.txt': 'line1\n'},
          initialCommit: true,
        );

        final boardEvents = <Map<String, dynamic>>[];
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
          onNotification: (method, params) {
            if (method == '_fm_agent_os/board_event') {
              boardEvents.add(Map<String, dynamic>.from(params));
            }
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
        final sid = newRes['sessionId'] as String;

        // 1. Create two overlapping cards for B-1 conflict + a backlog card to check SoD guard.
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'c_win',
          'title': 'Winner',
        });
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'c_lose',
          'title': 'Conflict Card',
        });
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'c_unapproved',
          'title': 'Unapproved Conflict',
        });

        final coord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repo.path,
        )!;

        // Unapproved card in conflict cannot bypass review via board_retry_integrate (SoD).
        await coord.transitionCard(
          cardId: 'c_unapproved',
          toState: kanban.BoardCardState.ready,
        );
        await coord.transitionCard(
          cardId: 'c_unapproved',
          toState: kanban.BoardCardState.inProgress,
        );
        await coord.transitionCard(
          cardId: 'c_unapproved',
          toState: kanban.BoardCardState.conflict,
        );
        await expectLater(
          client.sendRequest(
            '_fm_agent_os/board_retry_integrate',
            <String, dynamic>{
              'sessionId': sid,
              'cardId': 'c_unapproved',
            },
          ),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'INVALID_BOARD_TRANSITION',
            ),
          ),
        );

        // Edit shared.txt differently in c_win and c_lose.
        for (final cid in const <String>['c_win', 'c_lose']) {
          await coord.transitionCard(cardId: cid, toState: kanban.BoardCardState.ready);
          await coord.transitionCard(
            cardId: cid,
            toState: kanban.BoardCardState.inProgress,
          );
          File(p.join(coord.getCard(cid)!.workspaceRoot, 'shared.txt'))
              .writeAsStringSync('from $cid\n');
          await coord.syncCardAndCascade(cid);
          await coord.transitionCard(
            cardId: cid,
            toState: kanban.BoardCardState.review,
          );
        }

        await coord.transitionCard(
          cardId: 'c_win',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));
        expect(
          coord.getCard('c_win')!.integrationStatus,
          kanban.BoardIntegrationStatus.integrated,
        );

        await coord.transitionCard(
          cardId: 'c_lose',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));

        final loseAfterFail = coord.getCard('c_lose')!;
        expect(loseAfterFail.state, kanban.BoardCardState.conflict);
        expect(
          loseAfterFail.integrationStatus,
          kanban.BoardIntegrationStatus.conflict,
        );
        expect(
          boardEvents.any(
            (e) =>
                e['kind'] == 'card_integration_failed' &&
                e['cardId'] == 'c_lose',
          ),
          isTrue,
        );

        // Retry before resolving conflicts -> ECONFLICT: CARD_STILL_HAS_CONFLICTS.
        await expectLater(
          client.sendRequest(
            '_fm_agent_os/board_retry_integrate',
            <String, dynamic>{
              'sessionId': sid,
              'cardId': 'c_lose',
            },
          ),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'CARD_STILL_HAS_CONFLICTS',
            ),
          ),
        );

        // Resolve conflict in c_lose workspace & retry via board_retry_integrate -> succeeds!
        File(p.join(loseAfterFail.workspaceRoot, 'shared.txt'))
            .writeAsStringSync('from c_win + c_lose resolved\n');
        await coord.syncCardAndCascade('c_lose');
        final retryRes = await client.sendRequest(
          '_fm_agent_os/board_retry_integrate',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'c_lose',
            'actorId': 'alice',
          },
        ) as Map<String, dynamic>;
        final retriedCard = retryRes['card'] as Map<String, dynamic>;
        expect(retriedCard['state'], 'done');
        expect(retriedCard['integrationStatus'], 'integrated');
        expect(retriedCard['integratedCommitId'], isNotNull);

        // 2. Test board_archive / board_delete descendant & dependency guards.
        final parentRes = await client.sendRequest(
          '_fm_agent_os/board_create',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'p_card',
            'title': 'Parent Card',
          },
        ) as Map<String, dynamic>;
        expect(parentRes['card'], isA<Map<String, dynamic>>());

        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'child_card',
          'title': 'Child Card',
          'parentTaskId': 'p_card',
        });

        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'dep_target',
          'title': 'Dependency Target',
        });
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'dep_holder',
          'title': 'Dependency Holder',
          'dependsOnCardIds': const <String>['dep_target'],
        });

        // board_delete on p_card while child_card exists -> ECONFLICT: TASK_HAS_DESCENDANTS (RV-004).
        await expectLater(
          client.sendRequest('_fm_agent_os/board_delete', <String, dynamic>{
            'sessionId': sid,
            'cardId': 'p_card',
          }),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'TASK_HAS_DESCENDANTS',
            ),
          ),
        );

        // board_delete on dep_target while active dep_holder depends on it -> ECONFLICT: REFERENCED_BY_DEPENDENT_CARDS.
        await expectLater(
          client.sendRequest('_fm_agent_os/board_delete', <String, dynamic>{
            'sessionId': sid,
            'cardId': 'dep_target',
          }),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'REFERENCED_BY_DEPENDENT_CARDS',
            ),
          ),
        );

        // Complete p_card while child_card is still backlog so p_card is not auto-archived.
        await coord.transitionCard(
          cardId: 'p_card',
          toState: kanban.BoardCardState.ready,
        );
        await coord.transitionCard(
          cardId: 'p_card',
          toState: kanban.BoardCardState.inProgress,
        );
        await coord.transitionCard(
          cardId: 'p_card',
          toState: kanban.BoardCardState.review,
        );
        await coord.transitionCard(
          cardId: 'p_card',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));
        // p_card is done, child_card is unarchived backlog -> p_card is NOT auto-archived!
        expect(coord.getCard('p_card')!.workspaceArchived, isFalse);

        // board_archive with abandonChange: true on done card -> EINVAL: CANNOT_ABANDON_INTEGRATED_CHANGE.
        await expectLater(
          client.sendRequest('_fm_agent_os/board_archive', <String, dynamic>{
            'sessionId': sid,
            'cardId': 'p_card',
            'abandonChange': true,
          }),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'CANNOT_ABANDON_INTEGRATED_CHANGE',
            ),
          ),
        );

        // board_archive on p_card while child_card is unarchived -> ECONFLICT: HAS_UNARCHIVED_DESCENDANT_WORKSPACES.
        await expectLater(
          client.sendRequest('_fm_agent_os/board_archive', <String, dynamic>{
            'sessionId': sid,
            'cardId': 'p_card',
          }),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'HAS_UNARCHIVED_DESCENDANT_WORKSPACES',
            ),
          ),
        );

        // Delete child_card via board_delete -> succeeds and cascades archive onto p_card!
        final delChildRes = await client.sendRequest(
          '_fm_agent_os/board_delete',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'child_card',
          },
        ) as Map<String, dynamic>;
        expect(delChildRes['deletedCardId'], 'child_card');
        expect(
          delChildRes['cascadedArchivedCardIds'],
          equals(<String>['p_card']),
        );

        // Now board_archive on p_card reports alreadyArchived: true.
        final archAgain = await client.sendRequest(
          '_fm_agent_os/board_archive',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'p_card',
          },
        ) as Map<String, dynamic>;
        expect(archAgain['alreadyArchived'], isTrue);
        expect((archAgain['card'] as Map<String, dynamic>)['workspaceArchived'], isTrue);
      },
    );

    test(
      'board_plan_squash triggers session/request_permission, passes AuditLogger, enforces reject/unsafe errors, and emits plan_squashed',
      () async {
        const planDir = 'docs/plan_20261216_rpc_sq';
        final botHome = _initBotHome('fm_wp3_rpc_sq_home_');
        final repo = initTempJjRepo(
          prefix: 'fm_wp3_rpc_sq_repo_',
          initialFiles: <String, String>{
            'README.md': '# Base\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_rpc_sq` | Standard | RPC Squash | accepting | — | wip |\n',
            '$planDir/90_status.md': 'tier: Standard\n'
                'state: accepting\n'
                'worklog: disabled\n\n'
                '## REQの実装・受け入れ\n'
                '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                '| REQ-01 | Feature | D-01 | 今回実装 | dart test | E1 | WP-1 | implemented | ok | pass |\n\n'
                '## 本流統合状態\n'
                '- **統合状態**: `統合待ち`\n',
          },
          initialCommit: true,
        );

        final permissionRequests = <Map<String, dynamic>>[];
        final boardEvents = <Map<String, dynamic>>[];
        var nextDecision = 'reject_once';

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
          onNotification: (method, params) {
            if (method == '_fm_agent_os/board_event') {
              boardEvents.add(Map<String, dynamic>.from(params));
            }
          },
          onRequest: (method, params) async {
            if (method == 'session/request_permission') {
              permissionRequests.add(Map<String, dynamic>.from(params));
              return <String, dynamic>{
                'outcome': <String, dynamic>{
                  'outcome': 'selected',
                  'optionId': nextDecision,
                },
              };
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
        final sid = newRes['sessionId'] as String;

        // Missing both planDir & cardId -> invalidParams (-32602).
        await expectLater(
          client.sendRequest(
            '_fm_agent_os/board_plan_squash',
            <String, dynamic>{'sessionId': sid},
          ),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
          ),
        );

        // Create WP-1 and Acceptance cards and integrate them sequentially.
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'sq_wp1',
          'title': 'WP-1',
          'acceptanceCriteria': 'Plan: $planDir | Kind: wp',
        });
        await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sid,
          'cardId': 'sq_acc',
          'title': 'Acceptance',
          'acceptanceCriteria': 'Plan: $planDir | Kind: acceptance',
          'dependsOnCardIds': const <String>['sq_wp1'],
        });

        final coord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repo.path,
        )!;
        await coord.transitionCard(
          cardId: 'sq_wp1',
          toState: kanban.BoardCardState.ready,
        );
        await coord.transitionCard(
          cardId: 'sq_wp1',
          toState: kanban.BoardCardState.inProgress,
        );
        File(p.join(coord.getCard('sq_wp1')!.workspaceRoot, 'wp1_work.txt'))
            .writeAsStringSync('wp1 work\n');
        await coord.syncCardAndCascade('sq_wp1');
        await coord.transitionCard(
          cardId: 'sq_wp1',
          toState: kanban.BoardCardState.review,
        );
        await coord.transitionCard(
          cardId: 'sq_wp1',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));

        // sq_acc auto-promoted to ready. Complete it so Finalizer runs.
        expect(coord.getCard('sq_acc')!.state, kanban.BoardCardState.ready);
        await coord.transitionCard(
          cardId: 'sq_acc',
          toState: kanban.BoardCardState.inProgress,
        );
        File(p.join(coord.getCard('sq_acc')!.workspaceRoot, 'acc_note.txt'))
            .writeAsStringSync('accepted\n');
        await coord.syncCardAndCascade('sq_acc');
        await coord.transitionCard(
          cardId: 'sq_acc',
          toState: kanban.BoardCardState.review,
        );
        await coord.transitionCard(
          cardId: 'sq_acc',
          toState: kanban.BoardCardState.done,
          actorType: kanban.BoardActorType.human,
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 20));
        expect(coord.getCard('sq_acc')!.finalizerCommitId, isNotNull);

        // 1. User rejects permission -> EPERM: APPROVAL_DENIED + AuditLogger record.
        nextDecision = 'reject_once';
        await expectLater(
          client.sendRequest(
            '_fm_agent_os/board_plan_squash',
            <String, dynamic>{
              'sessionId': sid,
              'planDir': planDir,
            },
          ),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>)['reason'],
              'reason',
              'APPROVAL_DENIED',
            ),
          ),
        );
        expect(permissionRequests, hasLength(1));
        final meta1 = (permissionRequests.first['_meta']
            as Map<String, dynamic>)['fm_agent_os/approval'] as Map;
        expect(meta1['syscallName'], 'board_plan_squash');

        // 2. User approves -> squashes cleanly, updates cards, emits plan_squashed, and writes AuditLogger (RV-005).
        nextDecision = 'allow_once';
        final squashRes = await client.sendRequest(
          '_fm_agent_os/board_plan_squash',
          <String, dynamic>{
            'sessionId': sid,
            'cardId': 'sq_acc',
            'message': 'feat(rpc_sq): squashed release',
          },
        ) as Map<String, dynamic>;
        expect(squashRes['planDir'], planDir);
        expect(squashRes['squashedChangeId'], isNotEmpty);
        expect(squashRes['squashedCommitId'], isNotEmpty);
        expect(
          squashRes['squashedCardIds'],
          containsAll(<String>['sq_wp1', 'sq_acc']),
        );
        expect(squashRes['opId'], isNotEmpty);

        await _waitForCondition(
          () async => boardEvents.any((e) => e['kind'] == 'plan_squashed'),
        );

        final session = await server.requireOrReloadSession(
          <String, dynamic>{'sessionId': sid},
        );
        await session.bootstrap.auditLogger.flush();
        final auditLines = File(session.bootstrap.auditLogger.syscallsLogPath)
            .readAsLinesSync()
            .map((l) => jsonDecode(l) as Map<String, dynamic>)
            .where((r) => r['syscallName'] == 'board_plan_squash')
            .toList(growable: false);
        expect(
          auditLines.any(
            (r) =>
                r['decision'] == AuditDecision.deniedByUser.wireValue &&
                r['ok'] == false &&
                r['errorReason'] == 'APPROVAL_DENIED',
          ),
          isTrue,
          reason: 'auditLines=$auditLines',
        );
        expect(
          auditLines.any(
            (r) =>
                r['decision'] == AuditDecision.approvedByUser.wireValue &&
                r['ok'] == true,
          ),
          isTrue,
          reason: 'auditLines=$auditLines',
        );
      },
    );
  });
}
