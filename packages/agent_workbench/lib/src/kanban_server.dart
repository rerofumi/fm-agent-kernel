import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_wire/agent_wire.dart';

import 'kanban_acp_bridge.dart';
import 'kanban_csrf.dart';
import 'kanban_ui_assets.dart';
import 'server/kanban_api_router.dart';
import 'server/kanban_board_routes.dart';
import 'server/kanban_chat_workspace_routes.dart';
import 'server/kanban_persona_growth_system_routes.dart';

/// Thrown when a `/api/*` request body exceeds [KanbanServer.maxJsonBodyBytes] ([D-014]).
class _JsonBodyTooLargeException implements Exception {
  const _JsonBodyTooLargeException();
}

/// Local loopback-only HTTP + WebSocket server for `acp_kanban_app`
/// ([D-322], [D-323], [D-917], [D-1924]).
class KanbanServer {
  KanbanServer._({
    required HttpServer httpServer,
    required KanbanAcpBridge bridge,
    required KanbanCsrfGuard csrf,
    required StringSink err,
  })  : _httpServer = httpServer,
        _bridge = bridge,
        _csrf = csrf,
        _err = err,
        _router = buildDefaultApiRouter();

  final HttpServer _httpServer;
  final KanbanAcpBridge _bridge;
  final KanbanCsrfGuard _csrf;
  final StringSink _err;
  final KanbanApiRouter _router;

  final Set<WebSocket> _wsClients = <WebSocket>{};
  final Completer<void> _doneCompleter = Completer<void>();

  StreamSubscription<HttpRequest>? _httpSub;
  StreamSubscription<Map<String, dynamic>>? _bridgeEventSub;
  StreamSubscription<List<int>>? _stdinSub;
  final List<StreamSubscription<ProcessSignal>> _signalSubs =
      <StreamSubscription<ProcessSignal>>[];

  bool _shuttingDown = false;

  /// Builds the default [KanbanApiRouter] containing all 50 Workbench HTTP routes
  /// (10 GET + 40 POST) ([D-1924]).
  static KanbanApiRouter buildDefaultApiRouter() {
    final router = KanbanApiRouter();
    registerKanbanBoardRoutes(router);
    registerKanbanChatWorkspaceRoutes(router);
    registerKanbanPersonaGrowthSystemRoutes(router);
    return router;
  }

  /// Maximum accepted JSON request body size for all `/api/*` mutating requests ([D-014]).
  ///
  /// Derived from the daemon-side contract (the single source of truth):
  /// `InlineImageIngestor.maxTotalCleanBase64CharsPerTurn` = 16,777,216 base64 chars
  /// (== `maxTotalDecodedBytesPerTurn` 12,582,912 bytes) plus 2 MiB of JSON envelope
  /// headroom. `agent_workbench` must not import `agent_drivers` (E3-4), so the number
  /// is restated here and kept in sync with the server contract.
  static const int maxJsonBodyBytes =
      16777216 + 2 * 1024 * 1024; // 18,874,368 (18 MiB)

  int get port => _httpServer.port;
  String get url => 'http://127.0.0.1:${_httpServer.port}/';
  String get csrfToken => _csrf.token;
  Future<void> get done => _doneCompleter.future;

  /// Binds exclusively to `InternetAddress.loopbackIPv4` (`127.0.0.1`), emits `KANBAN_READY`,
  /// and wires HTTP/WS routes and chained shutdown triggers ([D-322], [D-917]).
  static Future<KanbanServer> start({
    required KanbanAcpBridge bridge,
    int port = 8765,
    KanbanCsrfGuard? csrfGuard,
    StringSink? out,
    StringSink? err,
    Stream<List<int>>? stdinEofStream,
    bool watchStdinEof = false,
    bool watchProcessSignals = false,
  }) async {
    final csrf = csrfGuard ?? KanbanCsrfGuard();
    final effectiveOut = out ?? stdout;
    final effectiveErr = err ?? stderr;

    // Security invariant ([D-322], [D-917]): strictly bind loopback IPv4 only.
    final httpServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
    );

    final server = KanbanServer._(
      httpServer: httpServer,
      bridge: bridge,
      csrf: csrf,
      err: effectiveErr,
    );

    server._startListening(
      stdinEofStream: stdinEofStream,
      watchStdinEof: watchStdinEof,
      watchProcessSignals: watchProcessSignals,
    );

    // Emit readiness line without exposing any CSRF token or secret ([D-322], [D-917]).
    effectiveOut
        .writeln('KANBAN_READY url=http://127.0.0.1:${httpServer.port}/');
    if (effectiveOut is IOSink) {
      await effectiveOut.flush();
    }

    return server;
  }

  void _startListening({
    Stream<List<int>>? stdinEofStream,
    required bool watchStdinEof,
    required bool watchProcessSignals,
  }) {
    _httpSub = _httpServer.listen(
      _handleHttpRequest,
      onError: (Object e) {
        _err.writeln(
          '[acp_kanban_app] HTTP error: ${_bridge.redactor.redactString(e.toString())}',
        );
      },
    );

    _bridgeEventSub = _bridge.events.listen((event) {
      _broadcastWs(event);
    });

    unawaited(_bridge.daemonExitCode.then((_) {
      if (!_shuttingDown) {
        unawaited(shutdown());
      }
    }));

    if (watchStdinEof || stdinEofStream != null) {
      final stream = stdinEofStream ?? stdin;
      _stdinSub = stream.listen(
        (_) {},
        onDone: () => unawaited(shutdown()),
        onError: (_) => unawaited(shutdown()),
        cancelOnError: true,
      );
    }

    if (watchProcessSignals) {
      try {
        _signalSubs.add(
          ProcessSignal.sigint.watch().listen((_) => unawaited(shutdown())),
        );
      } catch (_) {}
      if (!Platform.isWindows) {
        try {
          _signalSubs.add(
            ProcessSignal.sigterm.watch().listen((_) => unawaited(shutdown())),
          );
        } catch (_) {}
      }
    }
  }

  Future<Map<String, dynamic>> _buildStatePayload() async {
    final state = await _bridge.getState();
    return <String, dynamic>{
      ...state,
      'serverPid': pid,
    };
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    final path = request.uri.path;
    final method = request.method.toUpperCase();

    try {
      if (method == 'GET' && (path == '/' || path == '/index.html')) {
        _csrf.applyHtmlSecurityHeaders(request.response, port);
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.html;
        request.response.write(_csrf.injectIntoHtml(kanbanIndexHtml));
        await request.response.close();
        return;
      }

      if (method == 'GET' && path == '/ws') {
        if (!_csrf.validateWebSocketUpgrade(request, port)) {
          await _sendForbidden(request.response);
          return;
        }
        final ws = await WebSocketTransformer.upgrade(request);
        _wsClients.add(ws);
        ws.listen(
          (_) {},
          onDone: () => _wsClients.remove(ws),
          onError: (_) => _wsClients.remove(ws),
          cancelOnError: true,
        );
        try {
          final snapshot = await _buildStatePayload();
          if (ws.readyState == WebSocket.open) {
            ws.add(jsonEncode(_bridge.redactor.redactJson(snapshot)));
          }
        } catch (e) {
          if (ws.readyState == WebSocket.open) {
            ws.add(jsonEncode(<String, dynamic>{
              'type': 'error',
              'message': _bridge.redactor.redactString(e.toString()),
            }));
          }
        }
        return;
      }

      // Enforce CSRF + Origin on ALL `/api/*` endpoints (including GET) ([D-917] §3.1).
      if (path.startsWith('/api/')) {
        if (!_csrf.validateHttpRequest(request, port, requireToken: true)) {
          await _sendForbidden(request.response);
          return;
        }

        if (method != 'GET' && method != 'POST') {
          await _sendJson(
            request.response,
            HttpStatus.methodNotAllowed,
            <String, dynamic>{'error': 'Method not allowed'},
          );
          return;
        }

        final rawBody = method == 'POST'
            ? await _readJsonBody(request)
            : const <String, dynamic>{};

        final handler = _router.lookup(method, path);
        if (handler == null) {
          await _sendJson(
            request.response,
            HttpStatus.notFound,
            <String, dynamic>{
              'error': method == 'GET' ? 'Not found: GET $path' : 'Not found: $path',
            },
          );
          return;
        }

        var shutdownRequested = false;
        final ctx = KanbanApiContext(
          request: request,
          bridge: _bridge,
          query: WireJsonParamsReader.formatException(
            Map<String, dynamic>.from(request.uri.queryParameters),
            errorPrefix: 'Invalid query: ',
          ),
          body: WireJsonParamsReader.formatException(
            rawBody,
            errorPrefix: 'Invalid field: ',
          ),
          requestShutdown: () {
            shutdownRequested = true;
          },
        );

        final result = await handler(ctx);
        await _sendJson(request.response, HttpStatus.ok, result);
        if (shutdownRequested) {
          unawaited(shutdown());
        }
        return;
      }

      await _sendJson(request.response, HttpStatus.notFound, <String, dynamic>{
        'error': 'Not found: $method $path',
      });
    } on WireJsonRpcException catch (e) {
      final mapped = KanbanRpcErrorStatusMapper.mapException(e);
      await _sendJson(request.response, mapped.statusCode, mapped.body);
    } on _JsonBodyTooLargeException {
      request.response.persistentConnection = false;
      await _sendJson(
        request.response,
        HttpStatus.requestEntityTooLarge,
        <String, dynamic>{
          'error':
              'Request body exceeds the maximum allowed size ($maxJsonBodyBytes bytes).',
        },
      );
    } on FormatException catch (e) {
      await _sendJson(
        request.response,
        HttpStatus.badRequest,
        <String, dynamic>{'error': e.message},
      );
    } catch (e) {
      await _sendJson(
        request.response,
        HttpStatus.internalServerError,
        <String, dynamic>{'error': e.toString()},
      );
    }
  }

  /// Broadcasts an already-redacted event emitted by `BridgeTransportState.emitEvent`.
  ///
  /// Contract ([D-1202]): MUST ONLY be called from the `_bridge.events` listener
  /// so events are redacted exactly once at `BridgeTransportState.emitEvent`.
  void _broadcastWs(Map<String, dynamic> event) {
    if (_wsClients.isEmpty) {
      return;
    }
    final payload = jsonEncode(event);
    for (final ws in _wsClients.toList(growable: false)) {
      try {
        if (ws.readyState == WebSocket.open) {
          ws.add(payload);
        } else {
          _wsClients.remove(ws);
        }
      } catch (_) {
        _wsClients.remove(ws);
      }
    }
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest request) async {
    if (request.contentLength > maxJsonBodyBytes) {
      // Drain without buffering so the 413 response is not lost to a TCP reset.
      await request.drain<void>();
      throw const _JsonBodyTooLargeException();
    }
    final builder = BytesBuilder(copy: false);
    var overflowed = false;
    await for (final chunk in request) {
      if (overflowed) {
        continue;
      }
      builder.add(chunk);
      if (builder.length > maxJsonBodyBytes) {
        overflowed = true;
        builder.clear();
      }
    }
    if (overflowed) {
      throw const _JsonBodyTooLargeException();
    }
    final raw = utf8.decode(builder.takeBytes());
    if (raw.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Request body must be a JSON object.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> _sendForbidden(HttpResponse response) async {
    await _sendJson(
      response,
      HttpStatus.forbidden,
      <String, dynamic>{'error': 'Forbidden: invalid Origin or CSRF token.'},
    );
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.write(jsonEncode(_bridge.redactor.redactJson(body)));
    await response.close();
  }

  /// Chained clean shutdown: close WS clients -> close HttpServer -> dispose daemon bridge ([D-322], [D-917]).
  Future<void> shutdown() async {
    if (_shuttingDown) {
      return _doneCompleter.future;
    }
    _shuttingDown = true;

    for (final sub in _signalSubs) {
      await sub.cancel();
    }
    _signalSubs.clear();
    await _stdinSub?.cancel();
    await _bridgeEventSub?.cancel();

    for (final ws in _wsClients.toList(growable: false)) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _wsClients.clear();

    await _httpSub?.cancel();
    try {
      await _httpServer.close(force: true);
    } catch (_) {}

    await _bridge.dispose();

    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }
}
