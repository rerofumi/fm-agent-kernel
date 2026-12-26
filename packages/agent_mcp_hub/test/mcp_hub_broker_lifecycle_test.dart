import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_mcp_hub/agent_mcp_hub.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Writes a self-contained Dart stdio MCP mock script into [dir] that logs each
/// spawned PID to [pidLogPath] and supports `echo`, `trigger_list_changed`,
/// `crash_now`, and `slow_call`.
Future<String> _writeMockStdioServerScript(
  Directory dir, {
  required String pidLogPath,
  int initDelayMs = 0,
}) async {
  final scriptPath = p.join(dir.path, 'mock_mcp_hub_stdio_server.dart');
  final escapedPidLog = pidLogPath.replaceAll(r'\', r'\\');
  await File(scriptPath).writeAsString('''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  File('$escapedPidLog').writeAsStringSync('\$pid\\n', mode: FileMode.append);
  var dynamicToolAdded = false;

  void send(Map<String, dynamic> msg) {
    stdout.write('\${jsonEncode(msg)}\\n');
  }

  final sub = stdin
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((raw) async {
        final line = raw.trim();
        if (line.isEmpty) return;
        final decoded = jsonDecode(line);
        if (decoded is! Map) return;
        final msg = Map<String, dynamic>.from(decoded);
        final id = msg['id'];
        final method = msg['method'] as String?;
        final params = msg['params'] is Map
            ? Map<String, dynamic>.from(msg['params'] as Map)
            : const <String, dynamic>{};

        if (method == 'initialize') {
          if ($initDelayMs > 0) {
            await Future<void>.delayed(const Duration(milliseconds: $initDelayMs));
          }
          send(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': id,
            'result': <String, dynamic>{
              'protocolVersion': '2025-11-25',
              'capabilities': <String, dynamic>{
                'tools': <String, dynamic>{'listChanged': true},
              },
              'serverInfo': <String, dynamic>{'name': 'hub-mock', 'version': '1.0.0'},
            },
          });
          return;
        }
        if (method == 'notifications/initialized') {
          return;
        }
        if (method == 'tools/list') {
          final tools = <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'echo',
              'description': 'Echoes input text.',
              'inputSchema': <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{
                  'text': <String, dynamic>{'type': 'string'},
                },
              },
            },
            <String, dynamic>{
              'name': 'trigger_list_changed',
              'description': 'Adds dynamic_tool_v2 and emits list_changed.',
              'inputSchema': <String, dynamic>{'type': 'object'},
            },
            <String, dynamic>{
              'name': 'crash_now',
              'description': 'Terminates immediately without replying.',
              'inputSchema': <String, dynamic>{'type': 'object'},
            },
            <String, dynamic>{
              'name': 'slow_call',
              'description': 'Responds after a short delay.',
              'inputSchema': <String, dynamic>{'type': 'object'},
            },
            if (dynamicToolAdded)
              <String, dynamic>{
                'name': 'dynamic_tool_v2',
                'description': 'Dynamically added tool after list_changed.',
                'inputSchema': <String, dynamic>{'type': 'object'},
              },
          ];
          send(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': id,
            'result': <String, dynamic>{'tools': tools},
          });
          return;
        }
        if (method == 'tools/call') {
          final name = params['name'] as String?;
          final args = params['arguments'] is Map
              ? Map<String, dynamic>.from(params['arguments'] as Map)
              : const <String, dynamic>{};
          if (name == 'crash_now') {
            exit(1);
          }
          if (name == 'slow_call') {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            send(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{'type': 'text', 'text': 'slow_done'},
                ],
                'isError': false,
              },
            });
            return;
          }
          if (name == 'trigger_list_changed') {
            dynamicToolAdded = true;
            send(<String, dynamic>{
              'jsonrpc': '2.0',
              'method': 'notifications/tools/list_changed',
            });
            send(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{'type': 'text', 'text': 'notified'},
                ],
                'isError': false,
              },
            });
            return;
          }
          final text = (args['text'] ?? '').toString();
          send(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': id,
            'result': <String, dynamic>{
              'content': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': 'pid=\$pid:\$text'},
              ],
              'isError': false,
            },
          });
          return;
        }
      });

  await sub.asFuture<void>();
  await stdout.flush();
  exit(0);
}
''');
  return scriptPath;
}

List<int> _readSpawnedPids(String pidLogPath) {
  final f = File(pidLogPath);
  if (!f.existsSync()) {
    return const <int>[];
  }
  return f
      .readAsLinesSync()
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .map(int.parse)
      .toList(growable: false);
}

Future<void> _safeDeleteDir(Directory dir) async {
  for (var i = 0; i < 5; i++) {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      return;
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('fm_mcp_hub_broker_test_');
  });

  tearDown(() => _safeDeleteDir(tempDir));

  group('McpHubBroker stdio lifecycle ([D-2807])', () {
    test('Lazy spawn, 5-way single-flight coalescing, multi-session sharing, failure isolation, and 0 lingering processes on dispose', () async {
      final pidLogPath = p.join(tempDir.path, 'pids.log');
      final scriptPath = await _writeMockStdioServerScript(
        tempDir,
        pidLogPath: pidLogPath,
        initDelayMs: 80,
      );

      final goodSpec = McpServerSpec(
        name: 'good_stdio',
        command: Platform.resolvedExecutable,
        args: <String>[scriptPath],
      );
      final brokenSpec = McpServerSpec(
        name: 'broken_stdio',
        command: p.join(tempDir.path, 'definitely_missing_binary_xyz'),
      );

      final events = <(String, Map<String, dynamic>)>[];
      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final broker = McpHubBroker(
        clock: () => now,
        cliServers: <McpServerSpec>[goodSpec, brokenSpec],
        onEvent: (type, payload) => events.add((type, payload)),
      );
      addTearDown(broker.dispose);

      // 1. Registration + resolveEffectiveConfig must trigger 0 spawns (Lazy).
      final cfgRes = await broker.resolveEffectiveConfig(
        workspaceHostRoot: tempDir.path,
      );
      expect(cfgRes.ok, isTrue);
      expect(cfgRes.value!.servers.length, 2);
      expect(_readSpawnedPids(pidLogPath), isEmpty);
      expect(broker.connectedCount, 0);

      // 2. 5 concurrent first requests coalesce into a SINGLE spawn (Single-Flight).
      final goodEntry = cfgRes.value!.serverByName('good_stdio')!;
      final concurrentResults = await Future.wait(<Future<SyscallResult<Object?>>>[
        broker.listToolsForEntry(
          entry: goodEntry,
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_a',
        ),
        broker.callToolForEntry(
          entry: goodEntry,
          toolName: 'echo',
          arguments: const <String, dynamic>{'text': 'c1'},
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_a',
        ),
        broker.callToolForEntry(
          entry: goodEntry,
          toolName: 'echo',
          arguments: const <String, dynamic>{'text': 'c2'},
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_b',
        ),
        broker.listToolsForEntry(
          entry: goodEntry,
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_b',
        ),
        broker.callToolForEntry(
          entry: goodEntry,
          toolName: 'echo',
          arguments: const <String, dynamic>{'text': 'c3'},
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_c',
        ),
      ]);

      for (final res in concurrentResults) {
        expect(res.ok, isTrue, reason: '${res.error}');
      }
      final pidsAfterConcurrent = _readSpawnedPids(pidLogPath);
      expect(
        pidsAfterConcurrent.length,
        1,
        reason: 'Single-flight + multi-session sharing must spawn strictly once',
      );
      expect(broker.connectedCount, 1);

      // 3. Failure isolation: broken server fails only itself; good server keeps working.
      final brokenEntry = cfgRes.value!.serverByName('broken_stdio')!;
      final brokenRes = await broker.listToolsForEntry(
        entry: brokenEntry,
        workspaceHostRoot: tempDir.path,
      );
      expect(brokenRes.ok, isFalse);

      final goodStillWorks = await broker.callToolForEntry(
        entry: goodEntry,
        toolName: 'echo',
        arguments: const <String, dynamic>{'text': 'after_broken'},
        workspaceHostRoot: tempDir.path,
      );
      expect(goodStillWorks.ok, isTrue);
      expect(
        goodStillWorks.value!.contentText,
        'pid=${pidsAfterConcurrent.single}:after_broken',
      );
      expect(_readSpawnedPids(pidLogPath).length, 1);

      // 4. dispose() is idempotent and leaves 0 lingering OS processes.
      await broker.dispose();
      await broker.dispose();
      expect(broker.isDisposed, isTrue);
      expect(broker.connectedCount, 0);
      if (Platform.isWindows) {
        final k32 = Win32Kernel32();
        expect(k32.isProcessAlive(pidsAfterConcurrent.single), isFalse);
      }
      expect(
        events.any((e) => e.$1 == 'mcp_hub.server.connected'),
        isTrue,
      );
      expect(
        events.any((e) => e.$1 == 'mcp_hub.server.error'),
        isTrue,
      );
    });

    test('Clock DI idle reaping closes idle stdio process (0 lingering) and transparently respawns on next call; protects activeCalls > 0', () async {
      final pidLogPath = p.join(tempDir.path, 'idle_pids.log');
      final scriptPath = await _writeMockStdioServerScript(
        tempDir,
        pidLogPath: pidLogPath,
      );

      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final broker = McpHubBroker(
        clock: () => now,
        defaultIdleTtl: const Duration(seconds: 60),
        cliServers: <McpServerSpec>[
          McpServerSpec(
            name: 'reap_stdio',
            command: Platform.resolvedExecutable,
            args: <String>[scriptPath],
            idleTimeoutSeconds: 30,
          ),
        ],
      );
      addTearDown(broker.dispose);

      final cfg = (await broker.resolveEffectiveConfig(
        workspaceHostRoot: tempDir.path,
      )).value!;
      final entry = cfg.serverByName('reap_stdio')!;

      final firstCall = await broker.callToolForEntry(
        entry: entry,
        toolName: 'echo',
        arguments: const <String, dynamic>{'text': 'v1'},
        workspaceHostRoot: tempDir.path,
      );
      expect(firstCall.ok, isTrue);
      final firstPid = _readSpawnedPids(pidLogPath).single;

      // Advance 20s (< 30s TTL): must NOT reap.
      now = now.add(const Duration(seconds: 20));
      expect(await broker.reapIdleServers(), isEmpty);
      expect(broker.connectedCount, 1);

      // Start an active slow_call, advance past TTL while in-flight: must NOT reap while activeCalls > 0.
      final slowFuture = broker.callToolForEntry(
        entry: entry,
        toolName: 'slow_call',
        arguments: const <String, dynamic>{},
        workspaceHostRoot: tempDir.path,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      now = now.add(const Duration(seconds: 120));
      expect(await broker.reapIdleServers(), isEmpty);
      final slowRes = await slowFuture;
      expect(slowRes.ok, isTrue);
      expect(slowRes.value!.contentText, 'slow_done');

      // Now activeCalls == 0; advance 35s past completion -> MUST reap.
      now = now.add(const Duration(seconds: 35));
      final reaped = await broker.reapIdleServers();
      expect(reaped, <String>['reap_stdio']);
      expect(broker.connectedCount, 0);
      if (Platform.isWindows) {
        final k32 = Win32Kernel32();
        expect(k32.isProcessAlive(firstPid), isFalse);
      }

      // Next request transparently respawns a fresh process.
      final secondCall = await broker.callToolForEntry(
        entry: entry,
        toolName: 'echo',
        arguments: const <String, dynamic>{'text': 'v2'},
        workspaceHostRoot: tempDir.path,
      );
      expect(secondCall.ok, isTrue);
      final pids = _readSpawnedPids(pidLogPath);
      expect(pids.length, 2);
      expect(pids[1], isNot(equals(firstPid)));
      expect(secondCall.value!.contentText, 'pid=${pids[1]}:v2');
    });

    test('stdio crash transitions to disconnected and transparently recovers on next request; tools/list_changed refreshes catalog', () async {
      final pidLogPath = p.join(tempDir.path, 'crash_pids.log');
      final scriptPath = await _writeMockStdioServerScript(
        tempDir,
        pidLogPath: pidLogPath,
      );

      final refreshedEvents = <Map<String, dynamic>>[];
      final broker = McpHubBroker(
        cliServers: <McpServerSpec>[
          McpServerSpec(
            name: 'resilient_stdio',
            command: Platform.resolvedExecutable,
            args: <String>[scriptPath],
          ),
        ],
        onEvent: (type, payload) {
          if (type == 'mcp_hub.tools_refreshed') {
            refreshedEvents.add(payload);
          }
        },
      );
      addTearDown(broker.dispose);

      final cfg = (await broker.resolveEffectiveConfig(
        workspaceHostRoot: tempDir.path,
      )).value!;
      final entry = cfg.serverByName('resilient_stdio')!;

      // Initial list_tools: dynamic_tool_v2 not present yet.
      final initialTools = await broker.listToolsForEntry(
        entry: entry,
        workspaceHostRoot: tempDir.path,
      );
      expect(initialTools.ok, isTrue);
      expect(
        initialTools.value!.map((t) => t.name),
        isNot(contains('dynamic_tool_v2')),
      );

      // Trigger notifications/tools/list_changed -> catalog refreshes automatically.
      final notifyRes = await broker.callToolForEntry(
        entry: entry,
        toolName: 'trigger_list_changed',
        arguments: const <String, dynamic>{},
        workspaceHostRoot: tempDir.path,
      );
      expect(notifyRes.ok, isTrue);

      // Allow async notification refresh to settle, then verify via listToolsForEntry.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final updatedTools = await broker.listToolsForEntry(
        entry: entry,
        workspaceHostRoot: tempDir.path,
      );
      expect(updatedTools.ok, isTrue);
      expect(
        updatedTools.value!.map((t) => t.name),
        contains('dynamic_tool_v2'),
      );
      expect(refreshedEvents, isNotEmpty);

      // Crash the child process.
      final crashRes = await broker.callToolForEntry(
        entry: entry,
        toolName: 'crash_now',
        arguments: const <String, dynamic>{},
        workspaceHostRoot: tempDir.path,
      );
      expect(crashRes.ok, isFalse);

      final snapshotsAfterCrash = broker.buildSnapshots(
        config: cfg,
        workspaceHostRoot: tempDir.path,
      );
      expect(
        snapshotsAfterCrash.single.status,
        McpServerConnectionStatus.disconnected,
      );

      // Next request transparently respawns & succeeds.
      final recovered = await broker.callToolForEntry(
        entry: entry,
        toolName: 'echo',
        arguments: const <String, dynamic>{'text': 'recovered'},
        workspaceHostRoot: tempDir.path,
      );
      expect(recovered.ok, isTrue, reason: '${recovered.error}');
      expect(recovered.value!.contentText, endsWith(':recovered'));
      expect(_readSpawnedPids(pidLogPath).length, 2);
    });
  });

  group('McpHubBroker Streamable HTTP lifecycle ([D-2807], [D-2802])', () {
    test('Lazy connect, single-flight, HTTP 404 one-time auto-reconnect, persistent 404 fail-closed, and HTTP DELETE on idle reap', () async {
      var initializeCount = 0;
      var deleteCount = 0;
      var failNextCallWith404 = false;
      var alwaysReturn404OnCall = false;
      var sessionCounter = 0;
      String? activeSessionId;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        if (req.method == 'DELETE') {
          deleteCount++;
          req.response.statusCode = 204;
          await req.response.close();
          return;
        }
        final body = await utf8.decoder.bind(req).join();
        final msg = jsonDecode(body) as Map<String, dynamic>;
        final id = msg['id'];
        final method = msg['method'] as String?;

        if (method == 'initialize') {
          initializeCount++;
          await Future<void>.delayed(const Duration(milliseconds: 40));
          activeSessionId = 'http-sess-${++sessionCounter}';
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.headers.set('Mcp-Session-Id', activeSessionId!);
          req.response.write(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'protocolVersion': '2025-11-25',
                'capabilities': <String, dynamic>{},
                'serverInfo': <String, dynamic>{
                  'name': 'mock-http-mcp',
                  'version': '1.0.0',
                },
              },
            }),
          );
          await req.response.close();
          return;
        }

        if (method == 'notifications/initialized') {
          req.response.statusCode = 202;
          await req.response.close();
          return;
        }

        if (method == 'tools/list') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'tools': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'ping',
                    'description': 'Returns pong with session id.',
                    'inputSchema': <String, dynamic>{'type': 'object'},
                  },
                ],
              },
            }),
          );
          await req.response.close();
          return;
        }

        if (method == 'tools/call') {
          if (alwaysReturn404OnCall || failNextCallWith404) {
            failNextCallWith404 = false;
            req.response.statusCode = 404;
            await req.response.close();
            return;
          }
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': id,
              'result': <String, dynamic>{
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'text',
                    'text': 'pong:${req.headers.value('mcp-session-id')}',
                  },
                ],
                'isError': false,
              },
            }),
          );
          await req.response.close();
          return;
        }

        req.response.statusCode = 400;
        await req.response.close();
      });

      final httpSpec = McpServerSpec.http(
        name: 'local_http',
        url: 'http://127.0.0.1:${server.port}/mcp',
        idleTimeoutSeconds: 45,
      );

      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final broker = McpHubBroker(
        clock: () => now,
        cliServers: <McpServerSpec>[httpSpec],
      );
      addTearDown(broker.dispose);

      // Lazy: 0 initialize calls before first use.
      final cfg = (await broker.resolveEffectiveConfig(
        workspaceHostRoot: tempDir.path,
      )).value!;
      final entry = cfg.serverByName('local_http')!;
      expect(initializeCount, 0);

      // 3 concurrent calls coalesce into 1 initialize.
      final batch = await Future.wait(<Future<SyscallResult<McpCallOutcome>>>[
        broker.callToolForEntry(
          entry: entry,
          toolName: 'ping',
          arguments: const <String, dynamic>{},
          workspaceHostRoot: tempDir.path,
        ),
        broker.callToolForEntry(
          entry: entry,
          toolName: 'ping',
          arguments: const <String, dynamic>{},
          workspaceHostRoot: tempDir.path,
        ),
        broker.callToolForEntry(
          entry: entry,
          toolName: 'ping',
          arguments: const <String, dynamic>{},
          workspaceHostRoot: tempDir.path,
        ),
      ]);
      for (final res in batch) {
        expect(res.ok, isTrue, reason: '${res.error}');
        expect(res.value!.contentText, 'pong:http-sess-1');
      }
      expect(initializeCount, 1);

      // Single 404 -> transparent 1-time auto re-initialize & retry success!
      failNextCallWith404 = true;
      final recovered = await broker.callToolForEntry(
        entry: entry,
        toolName: 'ping',
        arguments: const <String, dynamic>{},
        workspaceHostRoot: tempDir.path,
      );
      expect(recovered.ok, isTrue, reason: '${recovered.error}');
      expect(recovered.value!.contentText, 'pong:http-sess-2');
      expect(initializeCount, 2);

      // Persistent 404 -> retries once then returns EIO: MCP_SESSION_EXPIRED (no loop).
      alwaysReturn404OnCall = true;
      final persistentFail = await broker.callToolForEntry(
        entry: entry,
        toolName: 'ping',
        arguments: const <String, dynamic>{},
        workspaceHostRoot: tempDir.path,
      );
      expect(persistentFail.ok, isFalse);
      expect(persistentFail.error!.code, SyscallErrorCode.eio);
      expect(persistentFail.error!.reason, 'MCP_SESSION_EXPIRED');
      expect(initializeCount, 3);

      // Re-establish healthy session, then advance Clock DI past idle TTL -> HTTP DELETE sent!
      alwaysReturn404OnCall = false;
      final okAgain = await broker.callToolForEntry(
        entry: entry,
        toolName: 'ping',
        arguments: const <String, dynamic>{},
        workspaceHostRoot: tempDir.path,
      );
      expect(okAgain.ok, isTrue);
      final deletesBeforeReap = deleteCount;

      now = now.add(const Duration(seconds: 50));
      final reaped = await broker.reapIdleServers();
      expect(reaped, <String>['local_http']);
      expect(deleteCount, greaterThan(deletesBeforeReap));
    });
  });
}
