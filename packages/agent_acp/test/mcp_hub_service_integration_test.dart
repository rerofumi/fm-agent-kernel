import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_mcp_hub/agent_mcp_hub.dart' show McpHubSystemService;
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Minimal local Streamable HTTP MCP server for `agent_acp` integration tests.
final class _LocalStreamableHttpMcpServer {
  _LocalStreamableHttpMcpServer._(this._server, this.url);

  final HttpServer _server;
  final String url;

  int initializeCount = 0;
  int toolsListCount = 0;
  int toolsCallCount = 0;
  int deleteCount = 0;
  final List<String> receivedAuthHeaders = <String>[];

  static Future<_LocalStreamableHttpMcpServer> start({
    String sessionId = 'http-sess-1',
    List<Map<String, dynamic>>? tools,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${server.port}/mcp';
    final instance = _LocalStreamableHttpMcpServer._(server, url);
    final toolList = tools ??
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'alpha_tool',
            'description': 'Runs alpha operation.',
            'inputSchema': <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'x': <String, dynamic>{'type': 'string'},
              },
            },
          },
          <String, dynamic>{
            'name': 'beta_tool',
            'description': 'Runs beta operation.',
            'inputSchema': <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'y': <String, dynamic>{'type': 'string'},
              },
            },
          },
        ];

    unawaited(() async {
      await for (final req in server) {
        final auth = req.headers.value('authorization');
        if (auth != null) {
          instance.receivedAuthHeaders.add(auth);
        }

        if (req.method == 'DELETE') {
          instance.deleteCount++;
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          continue;
        }

        if (req.method != 'POST') {
          req.response.statusCode = HttpStatus.methodNotAllowed;
          await req.response.close();
          continue;
        }

        final bodyText = await utf8.decoder.bind(req).join();
        final decoded = jsonDecode(bodyText) as Map<String, dynamic>;
        final method = decoded['method'] as String?;
        final id = decoded['id'];

        // Notification (no id)
        if (id == null) {
          req.response.statusCode = HttpStatus.accepted;
          await req.response.close();
          continue;
        }

        if (method == 'initialize') {
          instance.initializeCount++;
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.headers.set('Mcp-Session-Id', sessionId);
          req.response.write(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'protocolVersion': '2025-03-26',
                'capabilities': const <String, dynamic>{},
                'serverInfo': const <String, dynamic>{
                  'name': 'local-http-mock',
                  'version': '1.0.0',
                },
              },
            }),
          );
          await req.response.close();
          continue;
        }

        if (method == 'tools/list') {
          instance.toolsListCount++;
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{'tools': toolList},
            }),
          );
          await req.response.close();
          continue;
        }

        if (method == 'tools/call') {
          instance.toolsCallCount++;
          final params =
              (decoded['params'] as Map<String, dynamic>?) ??
              const <String, dynamic>{};
          final toolName = params['name'] as String? ?? '';
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'text',
                    'text': 'ok:$toolName',
                  },
                ],
                'isError': false,
              },
            }),
          );
          await req.response.close();
          continue;
        }

        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': id,
            'error': <String, dynamic>{
              'code': -32601,
              'message': 'Method not found: $method',
            },
          }),
        );
        await req.response.close();
      }
    }());

    return instance;
  }

  Future<void> close() => _server.close(force: true);
}

Future<({
  AcpServer server,
  JsonRpcPeer client,
  List<Map<String, dynamic>> permissionRequests,
})> _startAcpServer({
  required AcpServerConfig config,
  String approvalOptionId = 'allow_once',
}) async {
  final pair = InMemoryAcpStreamPair();
  final permissionRequests = <Map<String, dynamic>>[];

  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: config,
  );
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onNotification: (_, _) {},
    onRequest: (method, params) async {
      if (method == 'session/request_permission') {
        permissionRequests.add(Map<String, dynamic>.from(params));
        return <String, dynamic>{
          'outcome': <String, dynamic>{
            'outcome': 'selected',
            'optionId': approvalOptionId,
          },
        };
      }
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

  return (
    server: server,
    client: client,
    permissionRequests: permissionRequests,
  );
}

void main() {
  group('McpHubSystemService ACP integration [D-2805], [D-2810], [D-2812]..[D-2814]', () {
    test('initialize advertises mcpCapabilities when mounted and omits it when unmounted', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_mcp_caps_',
        initialFiles: const <String, String>{'README.md': '# mcp\n'},
        initialCommit: true,
      );

      // Mounted (full profile default)
      final mounted = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: ServiceProfile.full.defaultServiceIds,
        ),
      );
      expect(mounted.server.isServiceMounted('mcp_hub'), isTrue);
      final initMounted = await mounted.client.sendRequest(
        AcpMethods.initialize,
        const <String, dynamic>{'protocolVersion': 1},
      ) as Map<String, dynamic>;
      final mountedCaps =
          initMounted['agentCapabilities'] as Map<String, dynamic>;
      expect(
        mountedCaps['mcpCapabilities'],
        equals(const <String, dynamic>{'http': true, 'sse': false}),
      );

      // Unmounted (core profile)
      final unmounted = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: ServiceProfile.core.defaultServiceIds,
        ),
      );
      expect(unmounted.server.isServiceMounted('mcp_hub'), isFalse);
      final initUnmounted = await unmounted.client.sendRequest(
        AcpMethods.initialize,
        const <String, dynamic>{'protocolVersion': 1},
      ) as Map<String, dynamic>;
      final unmountedCaps =
          initUnmounted['agentCapabilities'] as Map<String, dynamic>;
      expect(unmountedCaps.containsKey('mcpCapabilities'), isFalse);

      expect(repo.existsSync(), isTrue);
    });

    test('session/new accepts http lazily, rejects sse and duplicate names Fail-Closed', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_mcp_sess_new_',
        initialFiles: const <String, String>{'README.md': '# mcp\n'},
        initialCommit: true,
      );
      final httpServer = await _LocalStreamableHttpMcpServer.start();
      addTearDown(httpServer.close);

      final started = await _startAcpServer(
        config: const AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: <String>{'mcp_hub'},
        ),
      );

      // Rejects "sse" transport with -32602 EINVAL UNSUPPORTED_MCP_TRANSPORT
      await expectLater(
        started.client.sendRequest(AcpMethods.sessionNew, <String, dynamic>{
          'cwd': repo.path,
          'mcpServers': const <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'sse',
              'name': 'legacy_sse',
              'url': 'http://127.0.0.1:9999/sse',
            },
          ],
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map<String, dynamic>?)?['reason'],
                'reason',
                'UNSUPPORTED_MCP_TRANSPORT',
              ),
        ),
      );

      // Rejects duplicate server names with -32602 EINVAL DUPLICATE_MCP_SERVER_NAME
      await expectLater(
        started.client.sendRequest(AcpMethods.sessionNew, <String, dynamic>{
          'cwd': repo.path,
          'mcpServers': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'http',
              'name': 'dup_srv',
              'url': httpServer.url,
            },
            <String, dynamic>{
              'type': 'http',
              'name': 'dup_srv',
              'url': httpServer.url,
            },
          ],
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map<String, dynamic>?)?['reason'],
                'reason',
                'DUPLICATE_MCP_SERVER_NAME',
              ),
        ),
      );

      // Accepts type: "http" lazily (ZERO HTTP requests at session/new!)
      final newRes = await started.client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': repo.path,
          'mcpServers': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'http',
              'name': 'remote_http',
              'url': httpServer.url,
              'headers': const <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'Authorization',
                  'value': 'Bearer super-secret-http-token-123',
                },
              ],
            },
          ],
        },
      ) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;
      expect(httpServer.initializeCount, equals(0));

      // _fm_agent_os/mcp_hub/servers redacts headers[].value
      final serversRes = await started.client.sendRequest(
        AcpMethods.mcpHubServers,
        <String, dynamic>{'cwd': repo.path, 'sessionId': sessionId},
      ) as Map<String, dynamic>;
      final encodedServers = jsonEncode(serversRes);
      expect(encodedServers, isNot(contains('super-secret-http-token-123')));
      expect(encodedServers, contains(SecretRedactor.redactedToken));
    });

    test('CLI --mcp-server stays in shared broker scope across sessions, supports 4 RPCs, serviceStatus, EventBus, and approval signature isolation', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_mcp_shared_',
        initialFiles: const <String, String>{'README.md': '# mcp\n'},
        initialCommit: true,
      );
      final httpServer = await _LocalStreamableHttpMcpServer.start();
      addTearDown(httpServer.close);

      const secretHeader = 'Bearer cli-shared-secret-xyz';
      final bus = SystemEventBus();
      final mcpEvents = <SystemEvent>[];
      final sub = bus.subscribe('mcp_hub.*', mcpEvents.add);
      addTearDown(sub.cancel);

      final started = await _startAcpServer(
        approvalOptionId: 'allow_always',
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: const <String>{'mcp_hub'},
          eventBus: bus,
          mcpServers: <McpServerSpec>[
            McpServerSpec.http(
              name: 'shared_cli_http',
              url: httpServer.url,
              headers: const <McpHttpHeader>[
                McpHttpHeader(name: 'Authorization', value: secretHeader),
              ],
            ),
          ],
        ),
      );

      // Open two independent sessions without passing session mcpServers (RV-001).
      final s1Res = await started.client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': repo.path,
          '_meta': const <String, dynamic>{
            AcpMetaKeys.contextId: 'ctx_1',
            AcpMetaKeys.resume: false,
          },
        },
      ) as Map<String, dynamic>;
      final s1Id = s1Res['sessionId'] as String;

      final s2Res = await started.client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': repo.path,
          '_meta': const <String, dynamic>{
            AcpMetaKeys.contextId: 'ctx_2',
            AcpMetaKeys.resume: false,
          },
        },
      ) as Map<String, dynamic>;
      final s2Id = s2Res['sessionId'] as String;

      // Still lazy: 0 HTTP connections before first tool discovery/call.
      expect(httpServer.initializeCount, equals(0));

      Future<SyscallResult<Map<String, dynamic>>> callMcpHub(
        String sessionId,
        String command,
        Map<String, dynamic> args,
      ) {
        final managed = started.server.requireActiveSession(
          <String, dynamic>{'sessionId': sessionId},
        );
        return managed.bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: managed.bootstrap.pcb.pid,
            capHandle: managed.bootstrap.capHandle,
            sessionId: sessionId,
          ),
          SyscallRequest(
            name: kSysServiceCallName,
            args: <String, dynamic>{
              'service': 'mcp_hub',
              'command': command,
              'args': args,
            },
          ),
        );
      }

      // Session 1 calls search_tools -> triggers single lazy initialize.
      final search1 = await callMcpHub(s1Id, 'search_tools', const <String, dynamic>{
        'query': 'alpha',
      });
      expect(search1.ok, isTrue, reason: '${search1.error}');
      expect(httpServer.initializeCount, equals(1));

      // Session 2 calls search_tools -> reuses the exact same shared connection!
      final search2 = await callMcpHub(s2Id, 'search_tools', const <String, dynamic>{
        'query': 'beta',
      });
      expect(search2.ok, isTrue, reason: '${search2.error}');
      expect(httpServer.initializeCount, equals(1));

      // Approval signature isolation: allow_always on shared_cli_http:alpha_tool
      // must NOT auto-approve shared_cli_http:beta_tool!
      final callAlpha1 = await callMcpHub(s1Id, 'call_tool', const <String, dynamic>{
        'server': 'shared_cli_http',
        'tool': 'alpha_tool',
        'arguments': <String, dynamic>{'x': '1'},
      });
      expect(callAlpha1.ok, isTrue, reason: '${callAlpha1.error}');
      expect(started.permissionRequests, hasLength(1));

      // Second call to same tool is covered by allow_always grant.
      final callAlpha2 = await callMcpHub(s1Id, 'call_tool', const <String, dynamic>{
        'server': 'shared_cli_http',
        'tool': 'alpha_tool',
        'arguments': <String, dynamic>{'x': '2'},
      });
      expect(callAlpha2.ok, isTrue, reason: '${callAlpha2.error}');
      expect(started.permissionRequests, hasLength(1));

      // Call to different tool beta_tool MUST trigger a new approval prompt.
      final callBeta = await callMcpHub(s1Id, 'call_tool', const <String, dynamic>{
        'server': 'shared_cli_http',
        'tool': 'beta_tool',
        'arguments': <String, dynamic>{'y': '3'},
      });
      expect(callBeta.ok, isTrue, reason: '${callBeta.error}');
      expect(started.permissionRequests, hasLength(2));

      // _fm_agent_os/status includes serviceStatus.mcp_hub
      final statusRes = await started.client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': s1Id},
      ) as Map<String, dynamic>;
      final serviceStatus = statusRes['serviceStatus'] as Map<String, dynamic>;
      final mcpStatus = serviceStatus['mcp_hub'] as Map<String, dynamic>;
      expect(mcpStatus['configuredCount'], equals(1));
      expect(mcpStatus['connectedCount'], equals(1));
      expect(mcpStatus['totalCachedTools'], equals(2));

      // _fm_agent_os/mcp_hub/status
      final hubStatus = await started.client.sendRequest(
        AcpMethods.mcpHubStatus,
        <String, dynamic>{'cwd': repo.path},
      ) as Map<String, dynamic>;
      expect(hubStatus['serviceId'], equals('mcp_hub'));
      expect(hubStatus['connectedCount'], equals(1));
      expect(jsonEncode(hubStatus), isNot(contains(secretHeader)));

      // _fm_agent_os/mcp_hub/reload
      final reloadRes = await started.client.sendRequest(
        AcpMethods.mcpHubReload,
        <String, dynamic>{'cwd': repo.path},
      ) as Map<String, dynamic>;
      expect(reloadRes['reloaded'], isTrue);

      // _fm_agent_os/mcp_hub/disconnect (unknown server -> -32602)
      await expectLater(
        started.client.sendRequest(
          AcpMethods.mcpHubDisconnect,
          <String, dynamic>{'cwd': repo.path, 'server': 'nonexistent_srv'},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );

      // _fm_agent_os/mcp_hub/disconnect (known server -> HTTP DELETE sent)
      final discRes = await started.client.sendRequest(
        AcpMethods.mcpHubDisconnect,
        <String, dynamic>{'cwd': repo.path, 'server': 'shared_cli_http'},
      ) as Map<String, dynamic>;
      expect(discRes['disconnected'], equals(<String>['shared_cli_http']));
      expect(discRes['remainingConnected'], equals(0));
      expect(httpServer.deleteCount, equals(1));

      // EventBus emitted connected & disconnected without leaking secrets
      final eventTypes = mcpEvents.map((e) => e.topic).toList();
      expect(eventTypes, contains('mcp_hub.server.connected'));
      expect(eventTypes, contains('mcp_hub.server.disconnected'));
      expect(
        jsonEncode(mcpEvents.map((e) => e.payload).toList()),
        isNot(contains(secretHeader)),
      );
    });

    test('CLI /mcp commands work when mounted and print unmounted guidance when disabled', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_mcp_cli_',
        initialFiles: const <String, String>{'README.md': '# cli\n'},
        initialCommit: true,
      );
      final httpServer = await _LocalStreamableHttpMcpServer.start();
      addTearDown(httpServer.close);

      // 1. Mounted server
      final mounted = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: const <String>{'mcp_hub'},
          mcpServers: <McpServerSpec>[
            McpServerSpec.http(
              name: 'cli_demo',
              url: httpServer.url,
              headers: const <McpHttpHeader>[
                McpHttpHeader(name: 'Authorization', value: 'Bearer cli-secret-999'),
              ],
            ),
          ],
        ),
      );
      final out = StringBuffer();
      final state = CliSessionState(
        cliMode: ResolvedCliMode.single,
        cwd: repo.path,
      );
      final renderer = CliSessionRenderer(out: out, useColor: false);
      final handler = CliSlashCommandHandler(
        out: out,
        peer: mounted.client,
        state: state,
        renderer: renderer,
        permissionHandler: CliPermissionHandler(
          out: out,
          renderer: renderer,
          policy: CliPermissionPolicy.parse('interactive'),
        ),
      );

      final rStatus = await handler.tryHandle('/mcp');
      expect(rStatus?.failed, isFalse);
      expect(out.toString(), contains('[MCP Hub Status]'));
      expect(out.toString(), contains('cli_demo'));

      out.clear();
      final rServers = await handler.tryHandle('/mcp servers');
      expect(rServers?.failed, isFalse);
      expect(out.toString(), contains('[MCP Hub Servers]'));
      expect(out.toString(), isNot(contains('cli-secret-999')));
      expect(out.toString(), contains(SecretRedactor.redactedToken));

      out.clear();
      final rReload = await handler.tryHandle('/mcp reload');
      expect(rReload?.failed, isFalse);
      expect(out.toString(), contains('Reloaded configuration'));

      out.clear();
      final rDisc = await handler.tryHandle('/mcp disconnect all');
      expect(rDisc?.failed, isFalse);
      expect(out.toString(), contains('[MCP Hub] Disconnected:'));

      out.clear();
      final rBad = await handler.tryHandle('/mcp unknown_sub');
      expect(rBad?.failed, isTrue);
      expect(
        out.toString(),
        contains('Usage: /mcp [status|servers|reload|disconnect [<server>|all]]'),
      );

      // 2. Unmounted server (--profile core)
      final unmounted = await _startAcpServer(
        config: const AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: <String>{},
        ),
      );
      final outUnmounted = StringBuffer();
      final unmountedRenderer =
          CliSessionRenderer(out: outUnmounted, useColor: false);
      final handlerUnmounted = CliSlashCommandHandler(
        out: outUnmounted,
        peer: unmounted.client,
        state: state,
        renderer: unmountedRenderer,
        permissionHandler: CliPermissionHandler(
          out: outUnmounted,
          renderer: unmountedRenderer,
          policy: CliPermissionPolicy.parse('interactive'),
        ),
      );
      for (final cmd in const <String>[
        '/mcp status',
        '/mcp servers',
        '/mcp reload',
        '/mcp disconnect all',
      ]) {
        outUnmounted.clear();
        final res = await handlerUnmounted.tryHandle(cmd);
        expect(res?.failed, isTrue, reason: 'Expected $cmd to fail when unmounted');
        expect(
          outUnmounted.toString(),
          contains('MCP Hub service is not mounted.'),
        );
      }
    });

    test('unmounted mcp_hub fails closed for 4 RPCs, legacy sys_mcp_* syscalls, and sys_service_call', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_mcp_unmounted_',
        initialFiles: const <String, String>{'README.md': '# core\n'},
        initialCommit: true,
      );

      final started = await _startAcpServer(
        config: const AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          enabledServiceIds: <String>{},
        ),
      );
      expect(started.server.findService<McpHubSystemService>(), isNull);
      expect(SyscallCatalog.coreEntries.length, equals(43));
      expect(kAcpSyscallCatalog.length, equals(42));

      for (final method in const <String>[
        AcpMethods.mcpHubStatus,
        AcpMethods.mcpHubServers,
        AcpMethods.mcpHubReload,
        AcpMethods.mcpHubDisconnect,
      ]) {
        await expectLater(
          started.client.sendRequest(method, <String, dynamic>{'cwd': repo.path}),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.methodNotFound,
            ),
          ),
        );
      }

      final newRes = await started.client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{'cwd': repo.path},
      ) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;
      final managed = started.server.requireActiveSession(
        <String, dynamic>{'sessionId': sessionId},
      );
      final ctx = SyscallContext(
        pid: managed.bootstrap.pcb.pid,
        capHandle: managed.bootstrap.capHandle,
        sessionId: sessionId,
      );

      for (final req in <SyscallRequest>[
        SyscallRequest(name: 'sys_mcp_list_tools', args: const <String, dynamic>{}),
        SyscallRequest(
          name: 'sys_mcp_call',
          args: const <String, dynamic>{'server': 'x', 'tool': 'y'},
        ),
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'mcp_hub',
            'command': 'list_servers',
            'args': <String, dynamic>{},
          },
        ),
      ]) {
        final res = await managed.bootstrap.syscallGate.invoke(ctx, req);
        expect(res.ok, isFalse, reason: '${req.name} must fail closed');
      }
    });
  });
}
