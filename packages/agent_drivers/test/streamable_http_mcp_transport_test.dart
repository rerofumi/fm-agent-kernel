import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

void main() {
  group('McpSseDecoder [D-2802]', () {
    test('decodes multi-line data events, strips single leading space, ignores comments, and flushes EOF', () async {
      final raw = [
        ': keep-alive comment\n',
        'event: message\n',
        'id: evt-1\n',
        'data: {\n',
        'data:   "jsonrpc": "2.0",\n',
        'data:   "id": 1\n',
        'data: }\n',
        '\n',
        'data:  leading-space-preserved\n',
      ].join();

      final events = await const McpSseDecoder()
          .decodeBytes(Stream<List<int>>.value(utf8.encode(raw)))
          .toList();

      expect(events.length, equals(2));
      expect(events[0].event, equals('message'));
      expect(events[0].id, equals('evt-1'));
      expect(
        jsonDecode(events[0].data),
        equals(<String, dynamic>{'jsonrpc': '2.0', 'id': 1}),
      );
      expect(events[1].data, equals(' leading-space-preserved'));
    });

    test('enforces maxBytes cumulative cap and throws MCP_HTTP_RESPONSE_TOO_LARGE', () async {
      const decoder = McpSseDecoder(maxBytes: 32);
      final chunks = Stream<List<int>>.fromIterable(<List<int>>[
        utf8.encode('data: 01234567890123456789\n'),
        utf8.encode('data: 01234567890123456789\n\n'),
      ]);

      await expectLater(
        decoder.decodeBytes(chunks).toList(),
        throwsA(
          isA<McpTransportException>()
              .having((e) => e.reason, 'reason', 'MCP_HTTP_RESPONSE_TOO_LARGE')
              .having((e) => e.recoverable, 'recoverable', isFalse),
        ),
      );
    });
  });

  group('McpHttpSsrfPolicy 4-layer defense [D-2803]', () {
    test('unconditionally blocks metadata, IPv4-mapped metadata, file scheme, userInfo, and zone-scoped IPv6 even with allowPrivateNetwork: true', () async {
      const policy = McpHttpSsrfPolicy();

      final metadataRes = await policy.resolveAndValidate(
        'http://169.254.169.254/latest/meta-data/',
        allowPrivateNetwork: true,
      );
      expect(metadataRes.ok, isFalse);
      expect(metadataRes.error!.code, SyscallErrorCode.eacces);
      expect(metadataRes.error!.reason, 'SSRF_BLOCKED_ADDRESS');

      final mappedMetadataRes = await policy.resolveAndValidate(
        'http://[::ffff:169.254.169.254]/mcp',
        allowPrivateNetwork: true,
      );
      expect(mappedMetadataRes.ok, isFalse);
      expect(mappedMetadataRes.error!.code, SyscallErrorCode.eacces);
      expect(mappedMetadataRes.error!.reason, 'SSRF_BLOCKED_ADDRESS');

      final fileSchemeRes = await policy.resolveAndValidate(
        'file:///etc/passwd',
        allowPrivateNetwork: true,
      );
      expect(fileSchemeRes.ok, isFalse);
      expect(fileSchemeRes.error!.code, SyscallErrorCode.eacces);
      expect(fileSchemeRes.error!.reason, 'DISALLOWED_URL_SCHEME');

      final userInfoRes = await policy.resolveAndValidate(
        'http://user:pass@127.0.0.1:8080/mcp',
        allowPrivateNetwork: true,
      );
      expect(userInfoRes.ok, isFalse);
      expect(userInfoRes.error!.code, SyscallErrorCode.eacces);
      expect(userInfoRes.error!.reason, 'DISALLOWED_URL_USERINFO');

      final linkLocalV6Res = await policy.resolveAndValidate(
        'http://[fe80::1]/mcp',
        allowPrivateNetwork: true,
      );
      expect(linkLocalV6Res.ok, isFalse);
      expect(linkLocalV6Res.error!.code, SyscallErrorCode.eacces);
      expect(linkLocalV6Res.error!.reason, 'SSRF_BLOCKED_ADDRESS');
    });

    test('blocks RFC 1918 private LAN by default and permits only with allowPrivateNetwork: true', () async {
      const policy = McpHttpSsrfPolicy();

      for (final url in <String>[
        'http://10.0.0.5:8080/mcp',
        'http://192.168.1.10:8080/mcp',
      ]) {
        final blocked = await policy.resolveAndValidate(url);
        expect(blocked.ok, isFalse, reason: 'Expected $url to be blocked');
        expect(blocked.error!.code, SyscallErrorCode.eacces);
        expect(blocked.error!.reason, 'SSRF_BLOCKED_ADDRESS');

        final allowed = await policy.resolveAndValidate(
          url,
          allowPrivateNetwork: true,
        );
        expect(allowed.ok, isTrue, reason: '${allowed.error}');
      }

      // Mock DNS returning mixed loopback + metadata must be blocked.
      final mixedDnsRes = await policy.resolveAndValidate(
        'http://tricky.local/mcp',
        allowPrivateNetwork: true,
        dnsLookup: (_) async => <InternetAddress>[
          InternetAddress('127.0.0.1'),
          InternetAddress('169.254.169.254'),
        ],
      );
      expect(mixedDnsRes.ok, isFalse);
      expect(mixedDnsRes.error!.reason, 'SSRF_BLOCKED_ADDRESS');

      // Mock DNS returning mixed loopback + public must be blocked.
      final mixedLoopbackPublic = await policy.resolveAndValidate(
        'http://rebind.example/mcp',
        dnsLookup: (_) async => <InternetAddress>[
          InternetAddress('127.0.0.1'),
          InternetAddress('93.184.216.34'),
        ],
      );
      expect(mixedLoopbackPublic.ok, isFalse);
      expect(mixedLoopbackPublic.error!.reason, 'SSRF_BLOCKED_ADDRESS');

      // Pure loopback is permitted for local MCP servers.
      final loopbackOk = await policy.resolveAndValidate(
        'http://127.0.0.1:9000/mcp',
      );
      expect(loopbackOk.ok, isTrue);
      expect(loopbackOk.value!.pinnedAddress.address, '127.0.0.1');
    });
  });

  group('StreamableHttpMcpTransport & StdioMcpClient.http [D-2802], [D-2803], [D-2804]', () {
    late HttpServer server;
    late int port;
    String? activeSessionId;
    bool return405OnDelete = false;
    bool expireNextSession = false;
    final observedHeaders = <Map<String, String?>>[];
    final observedMethods = <String>[];
    final cancelledRequestIds = <Object?>[];

    setUp(() async {
      activeSessionId = 'sess-http-1';
      return405OnDelete = false;
      expireNextSession = false;
      observedHeaders.clear();
      observedMethods.clear();
      cancelledRequestIds.clear();

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;

      unawaited(
        server.forEach((HttpRequest req) async {
          observedMethods.add('${req.method} ${req.uri.path}');
          observedHeaders.add(<String, String?>{
            'authorization': req.headers.value('authorization'),
            'mcp-session-id': req.headers.value('mcp-session-id'),
            'mcp-protocol-version': req.headers.value('mcp-protocol-version'),
            'accept': req.headers.value('accept'),
          });

          if (req.uri.path == '/redirect-ssrf') {
            req.response.statusCode = 302;
            req.response.headers.set(
              HttpHeaders.locationHeader,
              'http://169.254.169.254/latest/meta-data/',
            );
            await req.response.close();
            return;
          }

          if (req.uri.path == '/error-echo-auth') {
            final auth = req.headers.value('authorization') ?? '';
            req.response.statusCode = 500;
            req.response.write('Internal failure with header $auth');
            await req.response.close();
            return;
          }

          if (req.method == 'DELETE') {
            req.response.statusCode = return405OnDelete ? 405 : 204;
            activeSessionId = null;
            await req.response.close();
            return;
          }

          final bodyText = await utf8.decoder.bind(req).join();
          final msg = jsonDecode(bodyText) as Map<String, dynamic>;
          final method = msg['method'] as String?;
          final id = msg['id'];

          if (method == 'notifications/initialized') {
            req.response.statusCode = 202;
            await req.response.close();
            return;
          }

          if (method == 'notifications/cancelled') {
            final params = msg['params'] as Map<String, dynamic>?;
            cancelledRequestIds.add(params?['requestId']);
            req.response.statusCode = 202;
            await req.response.close();
            return;
          }

          if (expireNextSession && method != 'initialize') {
            expireNextSession = false;
            activeSessionId = null;
            req.response.statusCode = 404;
            await req.response.close();
            return;
          }

          if (method == 'initialize') {
            activeSessionId ??= 'sess-http-2';
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.headers.set('Mcp-Session-Id', activeSessionId!);
            req.response.write(
              jsonEncode(<String, dynamic>{
                'jsonrpc': '2.0',
                'id': id,
                'result': <String, dynamic>{
                  'protocolVersion': '2025-11-25',
                  'capabilities': <String, dynamic>{
                    'tools': <String, dynamic>{'listChanged': true},
                  },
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

          if (method == 'tools/list') {
            final params =
                (msg['params'] as Map<String, dynamic>?) ??
                const <String, dynamic>{};
            final cursor = params['cursor'] as String?;
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            if (cursor == null) {
              req.response.write(
                jsonEncode(<String, dynamic>{
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': <String, dynamic>{
                    'tools': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'name': 'add_numbers',
                        'description': 'Adds two integers',
                        'inputSchema': <String, dynamic>{'type': 'object'},
                      },
                      <String, dynamic>{
                        'name': 'slow_sse',
                        'description': 'Hangs during SSE for cancel/timeout test',
                        'inputSchema': <String, dynamic>{'type': 'object'},
                      },
                    ],
                    'nextCursor': 'page-2',
                  },
                }),
              );
            } else {
              req.response.write(
                jsonEncode(<String, dynamic>{
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': <String, dynamic>{
                    'tools': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'name': 'fail_domain',
                        'description': 'Returns isError: true',
                        'inputSchema': <String, dynamic>{'type': 'object'},
                      },
                    ],
                  },
                }),
              );
            }
            await req.response.close();
            return;
          }

          if (method == 'tools/call') {
            final params = msg['params'] as Map<String, dynamic>;
            final toolName = params['name'] as String;
            final args =
                (params['arguments'] as Map<String, dynamic>?) ??
                const <String, dynamic>{};

            if (toolName == 'slow_sse') {
              req.response.statusCode = 200;
              req.response.headers.set(
                HttpHeaders.contentTypeHeader,
                'text/event-stream; charset=utf-8',
              );
              req.response.write(': keep-alive\n\n');
              await req.response.flush();
              await Future<void>.delayed(const Duration(seconds: 5));
              try {
                await req.response.close();
              } catch (_) {}
              return;
            }

            // Streamable HTTP SSE response with keep-alive comment, preceding notification,
            // and multi-line pretty-printed JSON-RPC response.
            req.response.statusCode = 200;
            req.response.headers.set(
              HttpHeaders.contentTypeHeader,
              'text/event-stream; charset=utf-8',
            );
            req.response.write(': keep-alive\n\n');
            req.response.write(
              'event: message\n'
              'id: notif-1\n'
              'data: ${jsonEncode(<String, dynamic>{
                'jsonrpc': '2.0',
                'method': 'notifications/progress',
                'params': <String, dynamic>{'progress': 50},
              })}\n\n',
            );

            final Map<String, dynamic> resultBody;
            if (toolName == 'add_numbers') {
              final sum =
                  ((args['a'] as num?) ?? 0) + ((args['b'] as num?) ?? 0);
              resultBody = <String, dynamic>{
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{'type': 'text', 'text': 'sum=$sum'},
                ],
                'structuredContent': <String, dynamic>{'sum': sum},
                'isError': false,
              };
            } else {
              resultBody = <String, dynamic>{
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'text',
                    'text': 'Domain error: invalid input',
                  },
                ],
                'isError': true,
              };
            }

            final prettyJson = const JsonEncoder.withIndent('  ').convert(
              <String, dynamic>{
                'jsonrpc': '2.0',
                'id': id,
                'result': resultBody,
              },
            );
            final sseLines = prettyJson
                .split('\n')
                .map((line) => 'data: $line')
                .join('\n');
            req.response.write('event: message\nid: resp-1\n$sseLines\n\n');
            await req.response.close();
            return;
          }

          req.response.statusCode = 400;
          await req.response.close();
        }),
      );
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('full JSON/SSE roundtrip, header propagation, 404 session expiry, and DELETE cleanup (including 405)', () async {
      const secretToken = 'Bearer secret-token-xyz-9999';
      final redactor = SecretRedactor();
      final spec = McpServerSpec.http(
        name: 'local_http',
        url: 'http://127.0.0.1:$port/mcp',
        headers: const <McpHttpHeader>[
          McpHttpHeader(name: 'Authorization', value: secretToken),
        ],
      );

      final client = StdioMcpClient.http(spec: spec, redactor: redactor);
      final transport = client.transport as StreamableHttpMcpTransport;
      final notifications = <Map<String, dynamic>>[];
      final notifSub = transport.incomingNotifications.listen(notifications.add);
      addTearDown(notifSub.cancel);

      final connRes = await client.connect();
      expect(connRes.ok, isTrue, reason: '${connRes.error}');
      expect(client.negotiatedProtocolVersion, equals('2025-11-25'));
      expect(transport.sessionId, equals('sess-http-1'));
      expect(
        client.cachedTools.map((t) => t.name).toList(),
        equals(<String>['add_numbers', 'slow_sse', 'fail_domain']),
      );

      // Verify MCP-Protocol-Version and Mcp-Session-Id were propagated on subsequent requests.
      expect(observedHeaders.length, greaterThanOrEqualTo(3));
      expect(observedHeaders[1]['mcp-session-id'], equals('sess-http-1'));
      expect(
        observedHeaders[1]['mcp-protocol-version'],
        equals('2025-11-25'),
      );
      expect(observedHeaders[1]['authorization'], equals(secretToken));

      // tools/call via SSE (isError: false) + preceding notifications/progress.
      final okRes = await client.callTool(
        'add_numbers',
        const <String, dynamic>{'a': 19, 'b': 23},
      );
      expect(okRes.ok, isTrue, reason: '${okRes.error}');
      expect(okRes.value!.isError, isFalse);
      expect(okRes.value!.contentText, equals('sum=42'));
      expect(okRes.value!.structuredContent?['sum'], equals(42));
      expect(
        notifications.any((n) => n['method'] == 'notifications/progress'),
        isTrue,
      );

      // tools/call via SSE (isError: true).
      final errRes = await client.callTool(
        'fail_domain',
        const <String, dynamic>{},
      );
      expect(errRes.ok, isTrue);
      expect(errRes.value!.isError, isTrue);
      expect(errRes.value!.contentText, contains('Domain error: invalid input'));

      // HTTP 404 clears sessionId and propagates MCP_SESSION_EXPIRED.
      expireNextSession = true;
      final expiredRes = await client.listTools(refresh: true);
      expect(expiredRes.ok, isFalse);
      expect(expiredRes.error!.code, SyscallErrorCode.eio);
      expect(expiredRes.error!.reason, equals('MCP_SESSION_EXPIRED'));
      expect(expiredRes.error!.recoverable, isTrue);
      expect(transport.sessionId, isNull);
      expect(client.isConnected, isFalse);

      // Re-initialize establishes new session and DELETE cleans up even on HTTP 405.
      final reconnRes = await client.connect();
      expect(reconnRes.ok, isTrue, reason: '${reconnRes.error}');
      expect(transport.sessionId, equals('sess-http-2'));

      return405OnDelete = true;
      await client.dispose();
      expect(observedMethods, contains('DELETE /mcp'));
      expect(transport.isConnected, isFalse);
    });

    test('blocks 302 redirect to metadata with SSRF_BLOCKED_REDIRECT and redacts secret headers in HTTP 500 error messages', () async {
      const secretToken = 'Bearer secret-token-xyz-leak-check';
      final redactor = SecretRedactor();

      final redirectSpec = McpServerSpec.http(
        name: 'redirect_srv',
        url: 'http://127.0.0.1:$port/redirect-ssrf',
        headers: const <McpHttpHeader>[
          McpHttpHeader(name: 'Authorization', value: secretToken),
        ],
      );
      final redirectClient = StdioMcpClient.http(
        spec: redirectSpec,
        redactor: redactor,
      );
      addTearDown(redirectClient.dispose);

      final redirectRes = await redirectClient.connect();
      expect(redirectRes.ok, isFalse);
      expect(redirectRes.error!.code, SyscallErrorCode.eacces);
      expect(redirectRes.error!.reason, equals('SSRF_BLOCKED_REDIRECT'));

      final errEchoSpec = McpServerSpec.http(
        name: 'err_echo_srv',
        url: 'http://127.0.0.1:$port/error-echo-auth',
        headers: const <McpHttpHeader>[
          McpHttpHeader(name: 'Authorization', value: secretToken),
        ],
      );
      final errEchoClient = StdioMcpClient.http(
        spec: errEchoSpec,
        redactor: redactor,
      );
      addTearDown(errEchoClient.dispose);

      final errRes = await errEchoClient.connect();
      expect(errRes.ok, isFalse);
      expect(errRes.error!.reason, equals('MCP_HTTP_STATUS_ERROR'));
      expect(errRes.error!.message, isNot(contains('secret-token-xyz-leak-check')));
      expect(errRes.error!.message, contains(SecretRedactor.redactedToken));
    });

    test('aborts in-flight SSE response immediately on CancellationToken and timeout', () async {
      final spec = McpServerSpec.http(
        name: 'slow_srv',
        url: 'http://127.0.0.1:$port/mcp',
      );
      final client = StdioMcpClient.http(spec: spec);
      addTearDown(client.dispose);

      final connRes = await client.connect();
      expect(connRes.ok, isTrue);

      // 1. CancellationToken mid-SSE.
      final cancelSource = CancellationTokenSource();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 120), () {
          cancelSource.cancel('user aborted');
        }),
      );
      final cancelledRes = await client.callTool(
        'slow_sse',
        const <String, dynamic>{},
        cancelToken: cancelSource.token,
        timeout: const Duration(seconds: 5),
      );
      expect(cancelledRes.ok, isFalse);
      expect(cancelledRes.error!.code, SyscallErrorCode.ecancelled);
      expect(cancelledRes.error!.reason, equals('CANCELLED'));

      // 2. Timeout mid-SSE.
      final timedOutRes = await client.callTool(
        'slow_sse',
        const <String, dynamic>{},
        timeout: const Duration(milliseconds: 150),
      );
      expect(timedOutRes.ok, isFalse);
      expect(timedOutRes.error!.code, SyscallErrorCode.etimedout);
      expect(timedOutRes.error!.reason, equals('MCP_REQUEST_TIMEOUT'));
    });
  });
}
