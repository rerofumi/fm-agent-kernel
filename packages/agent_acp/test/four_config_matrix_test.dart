import 'package:agent_acp/agent_acp.dart';
import 'package:agent_observer/agent_observer.dart' show ObserverRpcMethods;
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

Future<({
  AcpServer server,
  JsonRpcPeer client,
  String sessionId,
})> _startServer({
  required String botHomePath,
  required AcpServerConfig config,
}) async {
  final pair = InMemoryAcpStreamPair();
  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: config,
  );
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onRequest: (method, params) async {
      throw JsonRpcException(
        JsonRpcErrorCodes.methodNotFound,
        'Unhandled client request: $method',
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
      'cwd': botHomePath,
      'mcpServers': const <Object>[],
      '_meta': <String, dynamic>{
        'fm_agent_os/agentHomeDir': botHomePath,
        'fm_agent_os/personaId': 'default',
        'fm_agent_os/contextId': 'chat:direct:default',
      },
    },
  ) as Map<String, dynamic>;

  return (
    server: server,
    client: client,
    sessionId: newRes['sessionId'] as String,
  );
}

Future<void> _expectMethodNotFound(
  JsonRpcPeer client,
  String method,
  Map<String, dynamic> params,
) async {
  await expectLater(
    client.sendRequest(method, params),
    throwsA(
      isA<JsonRpcException>().having(
        (e) => e.code,
        'code',
        JsonRpcErrorCodes.methodNotFound,
      ),
    ),
    reason: 'Expected $method to return -32601 when unmounted',
  );
}

void main() {
  group('Profile matrix & AcpServerConfig precedence [D-2309], [D-2512], [D-2713], [D-2814], [D-3015], [D-4002]', () {
    final matrix = <({
      String name,
      List<String> cliArgs,
      List<String> expectedMounted,
      List<String> expectedDirectTools,
      bool expectKanbanRpc,
      bool expectSharedBoardRpc,
      bool expectObserverRpc,
      bool expectGrowthRpc,
      bool expectConferenceRpc,
      bool expectMcpHubRpc,
      bool expectDecisionRpc,
      bool expectAutoApprovalRpc,
      bool expectVerificationRpc,
    })>[
      (
        name: '① core (no Ring 1 services)',
        cliArgs: const <String>['--profile', 'core'],
        expectedMounted: const <String>[],
        expectedDirectTools: const <String>[],
        expectKanbanRpc: false,
        expectSharedBoardRpc: false,
        expectObserverRpc: false,
        expectGrowthRpc: false,
        expectConferenceRpc: false,
        expectMcpHubRpc: false,
        expectDecisionRpc: false,
        expectAutoApprovalRpc: false,
        expectVerificationRpc: false,
      ),
      (
        name: '② coding (--profile coding: 8 services, no growth/conference)',
        cliArgs: const <String>['--profile', 'coding'],
        expectedMounted: const <String>[
          'auto_approval',
          'decision',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ],
        expectedDirectTools: const <String>[
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
          'shared_board_list',
          'shared_board_read',
          'shared_board_write',
        ],
        expectKanbanRpc: true,
        expectSharedBoardRpc: true,
        expectObserverRpc: true,
        expectGrowthRpc: false,
        expectConferenceRpc: false,
        expectMcpHubRpc: true,
        expectDecisionRpc: true,
        expectAutoApprovalRpc: true,
        expectVerificationRpc: true,
      ),
      (
        name: '③ kanban only (--profile core --enable-service kanban)',
        cliArgs: const <String>['--profile', 'core', '--enable-service', 'kanban'],
        expectedMounted: const <String>['kanban'],
        expectedDirectTools: const <String>[
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
        ],
        expectKanbanRpc: true,
        expectSharedBoardRpc: false,
        expectObserverRpc: false,
        expectGrowthRpc: false,
        expectConferenceRpc: false,
        expectMcpHubRpc: false,
        expectDecisionRpc: false,
        expectAutoApprovalRpc: false,
        expectVerificationRpc: false,
      ),
      (
        name: '④ growth only (--profile core --enable-service growth)',
        cliArgs: const <String>['--profile', 'core', '--enable-service', 'growth'],
        expectedMounted: const <String>['growth'],
        expectedDirectTools: const <String>[],
        expectKanbanRpc: false,
        expectSharedBoardRpc: false,
        expectObserverRpc: false,
        expectGrowthRpc: true,
        expectConferenceRpc: false,
        expectMcpHubRpc: false,
        expectDecisionRpc: false,
        expectAutoApprovalRpc: false,
        expectVerificationRpc: false,
      ),
      (
        name: '⑤ 9 services without kanban (--no-kanban)',
        cliArgs: const <String>['--no-kanban'],
        expectedMounted: const <String>[
          'auto_approval',
          'conference',
          'decision',
          'growth',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ],
        expectedDirectTools: const <String>[
          'shared_board_list',
          'shared_board_read',
          'shared_board_write',
        ],
        expectKanbanRpc: false,
        expectSharedBoardRpc: true,
        expectObserverRpc: true,
        expectGrowthRpc: true,
        expectConferenceRpc: true,
        expectMcpHubRpc: true,
        expectDecisionRpc: true,
        expectAutoApprovalRpc: true,
        expectVerificationRpc: true,
      ),
      (
        name: '⑥ full --disable-service conference (no conference RPCs)',
        cliArgs: const <String>[
          '--profile',
          'full',
          '--disable-service',
          'conference',
        ],
        expectedMounted: const <String>[
          'auto_approval',
          'decision',
          'growth',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ],
        expectedDirectTools: const <String>[
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
          'shared_board_list',
          'shared_board_read',
          'shared_board_write',
        ],
        expectKanbanRpc: true,
        expectSharedBoardRpc: true,
        expectObserverRpc: true,
        expectGrowthRpc: true,
        expectConferenceRpc: false,
        expectMcpHubRpc: true,
        expectDecisionRpc: true,
        expectAutoApprovalRpc: true,
        expectVerificationRpc: true,
      ),
      (
        name: '⑦ coding --enable-service conference',
        cliArgs: const <String>[
          '--profile',
          'coding',
          '--enable-service',
          'conference',
        ],
        expectedMounted: const <String>[
          'auto_approval',
          'conference',
          'decision',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ],
        expectedDirectTools: const <String>[
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
          'shared_board_list',
          'shared_board_read',
          'shared_board_write',
        ],
        expectKanbanRpc: true,
        expectSharedBoardRpc: true,
        expectObserverRpc: true,
        expectGrowthRpc: false,
        expectConferenceRpc: true,
        expectMcpHubRpc: true,
        expectDecisionRpc: true,
        expectAutoApprovalRpc: true,
        expectVerificationRpc: true,
      ),
      (
        name: '⑧ conference only (--profile core --enable-service conference)',
        cliArgs: const <String>[
          '--profile',
          'core',
          '--enable-service',
          'conference',
        ],
        expectedMounted: const <String>['conference'],
        expectedDirectTools: const <String>[],
        expectKanbanRpc: false,
        expectSharedBoardRpc: false,
        expectObserverRpc: false,
        expectGrowthRpc: false,
        expectConferenceRpc: true,
        expectMcpHubRpc: false,
        expectDecisionRpc: false,
        expectAutoApprovalRpc: false,
        expectVerificationRpc: false,
      ),
      (
        name: '⑨ full --disable-service decision (no decision RPC)',
        cliArgs: const <String>[
          '--profile',
          'full',
          '--disable-service',
          'decision',
        ],
        expectedMounted: const <String>[
          'auto_approval',
          'conference',
          'growth',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ],
        expectedDirectTools: const <String>[
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
          'shared_board_list',
          'shared_board_read',
          'shared_board_write',
        ],
        expectKanbanRpc: true,
        expectSharedBoardRpc: true,
        expectObserverRpc: true,
        expectGrowthRpc: true,
        expectConferenceRpc: true,
        expectMcpHubRpc: true,
        expectDecisionRpc: false,
        expectAutoApprovalRpc: true,
        expectVerificationRpc: true,
      ),
      (
        name: '⑩ full (--profile full: all 10 services)',
        cliArgs: const <String>['--profile', 'full'],
        expectedMounted: const <String>[
          'auto_approval',
          'conference',
          'decision',
          'growth',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ],
        expectedDirectTools: const <String>[
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
          'shared_board_list',
          'shared_board_read',
          'shared_board_write',
        ],
        expectKanbanRpc: true,
        expectSharedBoardRpc: true,
        expectObserverRpc: true,
        expectGrowthRpc: true,
        expectConferenceRpc: true,
        expectMcpHubRpc: true,
        expectDecisionRpc: true,
        expectAutoApprovalRpc: true,
        expectVerificationRpc: true,
      ),
    ];

    for (final c in matrix) {
      test(c.name, () async {
        final botHome = initTempJjRepo(
          prefix: 'fm_4cfg_',
          initialFiles: <String, String>{'SOUL.md': '# Matrix Bot\n'},
          initialCommit: true,
        );
        final resolved = ServiceProfileResolver.resolveFromArgs(c.cliArgs);
        expect(resolved.enabledServiceIds, equals(c.expectedMounted));

        final started = await _startServer(
          botHomePath: botHome.path,
          config: AcpServerConfig(
            startupModel: 'local-ollama/test-model',
            defaultAgentHomeDir: botHome.path,
            enableKanban: resolved.enabledServiceIds.contains('kanban'),
            enabledServiceIds: resolved.enabledServiceIdSet,
          ),
        );

        expect(SyscallCatalog.coreEntries.length, 43);
        expect(kAcpSyscallCatalog.length, 42);

        final status = await started.client.sendRequest(
          AcpMethods.status,
          <String, dynamic>{'sessionId': started.sessionId},
        ) as Map<String, dynamic>;
        final mountedReport = (status['mountedServices'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(
          mountedReport.map((e) => e['id'] as String).toList(),
          equals(c.expectedMounted),
        );
        final actualDirectTools = mountedReport
            .expand((e) => (e['directTools'] as List<dynamic>).cast<String>())
            .toList()
          ..sort();
        expect(actualDirectTools, equals(c.expectedDirectTools));

        final scopeParams = <String, dynamic>{
          'sessionId': started.sessionId,
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
        };

        // Core skills_list is always available regardless of mounted services.
        final skillsRes = await started.client.sendRequest(
          AcpMethods.skillsList,
          scopeParams,
        );
        expect(skillsRes, isA<Map<String, dynamic>>());

        if (c.expectKanbanRpc) {
          final res = await started.client.sendRequest(
            '_fm_agent_os/board_list',
            scopeParams,
          );
          expect(res, isA<Map<String, dynamic>>());
        } else {
          await _expectMethodNotFound(
            started.client,
            '_fm_agent_os/board_list',
            scopeParams,
          );
          await _expectMethodNotFound(
            started.client,
            '_fm_agent_os/stack_list',
            scopeParams,
          );
        }

        if (c.expectSharedBoardRpc) {
          final res = await started.client.sendRequest(
            AcpMethods.sharedBoardList,
            scopeParams,
          );
          expect(res, isA<Map<String, dynamic>>());
        } else {
          await _expectMethodNotFound(
            started.client,
            AcpMethods.sharedBoardList,
            scopeParams,
          );
        }

        if (c.expectObserverRpc) {
          final res = await started.client.sendRequest(
            ObserverRpcMethods.summary,
            scopeParams,
          );
          expect(res, isA<Map<String, dynamic>>());
        } else {
          await _expectMethodNotFound(
            started.client,
            ObserverRpcMethods.summary,
            scopeParams,
          );
        }

        if (c.expectGrowthRpc) {
          final res = await started.client.sendRequest(
            AcpMethods.growthStatus,
            scopeParams,
          );
          expect(res, isA<Map<String, dynamic>>());
        } else {
          for (final growthMethod in const <String>[
            AcpMethods.reflect,
            AcpMethods.growthStatus,
            AcpMethods.growthTimeline,
            AcpMethods.growthRevert,
            AcpMethods.skillPromoteShared,
          ]) {
            await _expectMethodNotFound(
              started.client,
              growthMethod,
              scopeParams,
            );
          }
        }

        if (c.expectConferenceRpc) {
          final hist = await started.client.sendRequest(
            AcpMethods.chatHistory,
            <String, dynamic>{...scopeParams, 'mode': 'group'},
          ) as Map<String, dynamic>;
          expect(hist['mode'], equals('group'));
          final cancel = await started.client.sendRequest(
            AcpMethods.groupChatCancel,
            scopeParams,
          ) as Map<String, dynamic>;
          expect(cancel['ok'], isTrue);
        } else {
          await _expectMethodNotFound(
            started.client,
            AcpMethods.groupChatSend,
            <String, dynamic>{...scopeParams, 'message': 'hello'},
          );
          await _expectMethodNotFound(
            started.client,
            AcpMethods.groupChatCancel,
            scopeParams,
          );
          await expectLater(
            started.client.sendRequest(
              AcpMethods.chatHistory,
              <String, dynamic>{...scopeParams, 'mode': 'group'},
            ),
            throwsA(
              isA<JsonRpcException>()
                  .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
                  .having(
                    (e) => (e.data as Map<String, dynamic>?)?['reason'],
                    'reason',
                    'CONFERENCE_SERVICE_NOT_MOUNTED',
                  ),
            ),
          );
        }

        if (c.expectMcpHubRpc) {
          final res = await started.client.sendRequest(
            AcpMethods.mcpHubStatus,
            scopeParams,
          );
          expect(res, isA<Map<String, dynamic>>());
        } else {
          for (final mcpMethod in const <String>[
            AcpMethods.mcpHubStatus,
            AcpMethods.mcpHubServers,
            AcpMethods.mcpHubReload,
            AcpMethods.mcpHubDisconnect,
          ]) {
            await _expectMethodNotFound(
              started.client,
              mcpMethod,
              scopeParams,
            );
          }
        }

        if (c.expectDecisionRpc) {
          final res = await started.client.sendRequest(
            AcpMethods.decisionStatus,
            scopeParams,
          ) as Map<String, dynamic>;
          expect(res['serviceId'], equals('decision'));
          expect(res['available'], isFalse);
        } else {
          await _expectMethodNotFound(
            started.client,
            AcpMethods.decisionStatus,
            scopeParams,
          );
        }

        if (c.expectAutoApprovalRpc) {
          final res = await started.client.sendRequest(
            AcpMethods.autoApprovalStatus,
            scopeParams,
          ) as Map<String, dynamic>;
          expect(res['mounted'], isTrue);
          expect(res['mode'], equals('interactive'));
        } else {
          await _expectMethodNotFound(
            started.client,
            AcpMethods.autoApprovalStatus,
            scopeParams,
          );
          await _expectMethodNotFound(
            started.client,
            AcpMethods.autoApprovalSetMode,
            <String, dynamic>{...scopeParams, 'mode': 'interactive'},
          );
        }

        if (c.expectVerificationRpc) {
          final res = await started.client.sendRequest(
            AcpMethods.verificationStatus,
            scopeParams,
          ) as Map<String, dynamic>;
          expect(res['mounted'], isTrue);
          expect(res['configured'], isFalse);
        } else {
          await _expectMethodNotFound(
            started.client,
            AcpMethods.verificationStatus,
            scopeParams,
          );
        }
      });
    }

    test('AcpServerConfig.services takes absolute precedence over enabledServiceIds and enableKanban', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_cfg_prec_',
        initialFiles: <String, String>{'SOUL.md': '# Precedence Bot\n'},
        initialCommit: true,
      );
      final started = await _startServer(
        botHomePath: botHome.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          enableKanban: true,
          enabledServiceIds: const <String>{'kanban', 'shared_board'},
          services: const <SystemService>[],
        ),
      );
      expect(started.server.mountedServices, isEmpty);
    });

    test('enableKanban: false excludes kanban even if enabledServiceIds contains it', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_cfg_nokanban_',
        initialFiles: <String, String>{'SOUL.md': '# NoKanban Bot\n'},
        initialCommit: true,
      );
      final started = await _startServer(
        botHomePath: botHome.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          enableKanban: false,
          enabledServiceIds: const <String>{'kanban', 'shared_board'},
        ),
      );
      expect(
        started.server.mountedServices.map((s) => s.serviceId).toList(),
        equals(<String>['shared_board']),
      );
    });
  });
}
