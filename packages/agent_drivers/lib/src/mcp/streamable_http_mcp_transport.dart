import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';

import '../net/ssrf_guard.dart';
import 'mcp_http_ssrf_policy.dart';
import 'mcp_sse_decoder.dart';
import 'mcp_transport.dart';

/// Streamable HTTP implementation of [McpTransport] supporting both
/// `application/json` and `text/event-stream` (WHATWG SSE) responses,
/// `MCP-Protocol-Version` / `Mcp-Session-Id` header propagation,
/// HTTP `404` session-expiry signaling, `HTTP DELETE` session cleanup,
/// and 4-layer DNS-pinned SSRF protection ([D-2802], [D-2803]).
class StreamableHttpMcpTransport implements McpTransport {
  StreamableHttpMcpTransport({
    required this.spec,
    SecretRedactor? redactor,
    McpHttpSsrfPolicy? ssrfPolicy,
    DnsLookupCallback? dnsLookup,
    HttpClient Function()? httpClientFactory,
    this.maxResponseBytes = McpSseDecoder.defaultMaxBytes,
  }) : redactor = redactor ?? SecretRedactor(),
       _ssrfPolicy = ssrfPolicy ?? const McpHttpSsrfPolicy(),
       _dnsLookup = dnsLookup,
       _httpClientFactory = httpClientFactory {
    if (!spec.isHttp || spec.url == null || spec.url!.trim().isEmpty) {
      throw ArgumentError(
        'StreamableHttpMcpTransport requires an HTTP McpServerSpec with a non-empty url.',
      );
    }
    spec.registerSecrets(this.redactor);
  }

  static const Set<int> _redirectStatuses = <int>{301, 302, 303, 307, 308};
  static const Set<String> _reservedHeaderNames = <String>{
    'content-type',
    'accept',
    'mcp-session-id',
    'mcp-protocol-version',
  };

  final McpServerSpec spec;
  final SecretRedactor redactor;
  final McpHttpSsrfPolicy _ssrfPolicy;
  final DnsLookupCallback? _dnsLookup;
  final HttpClient Function()? _httpClientFactory;
  final int maxResponseBytes;

  final StreamController<Map<String, dynamic>> _notificationController =
      StreamController<Map<String, dynamic>>.broadcast();

  HttpClient? _client;
  InternetAddress? _pinnedAddress;
  int _nextId = 0;
  String? _sessionId;
  String? _negotiatedProtocolVersion;
  bool _closed = false;

  String? get sessionId => _sessionId;
  String? get negotiatedProtocolVersion => _negotiatedProtocolVersion;

  @override
  bool get isConnected => !_closed;

  @override
  Stream<Map<String, dynamic>> get incomingNotifications =>
      _notificationController.stream;

  HttpClient _obtainPinnedClient(
    SsrfResolvedTarget target,
    Duration timeout,
  ) {
    final existing = _client;
    if (existing != null && _pinnedAddress == target.pinnedAddress) {
      existing.connectionTimeout = timeout;
      return existing;
    }
    existing?.close(force: true);

    final client = _httpClientFactory?.call() ?? HttpClient();
    client
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'DIRECT';

    final pinnedIp = target.pinnedAddress;
    client.connectionFactory =
        (Uri uri, String? proxyHost, int? proxyPort) async {
          final isSecure = uri.scheme.toLowerCase() == 'https';
          final port = uri.hasPort ? uri.port : (isSecure ? 443 : 80);

          if (!isSecure) {
            return Socket.startConnect(pinnedIp, port);
          }

          var cancelled = false;
          Socket? rawRef;
          final futureSecure = Socket.connect(
            pinnedIp,
            port,
            timeout: timeout,
          ).then((raw) async {
            rawRef = raw;
            if (cancelled) {
              raw.destroy();
              throw const SocketException('Connection cancelled');
            }
            return SecureSocket.secure(raw, host: uri.host);
          });

          return ConnectionTask.fromSocket(futureSecure, () {
            cancelled = true;
            rawRef?.destroy();
          });
        };

    _client = client;
    _pinnedAddress = pinnedIp;
    return client;
  }

  void _applyRequestHeaders(HttpClientRequest req, {bool isPost = true}) {
    req.followRedirects = false;
    for (final header in spec.headers) {
      final lower = header.name.trim().toLowerCase();
      if (lower.isEmpty || _reservedHeaderNames.contains(lower)) {
        continue;
      }
      req.headers.set(header.name.trim(), header.value);
    }
    if (isPost) {
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      req.headers.set(
        HttpHeaders.acceptHeader,
        'application/json, text/event-stream',
      );
    }
    if (_negotiatedProtocolVersion != null) {
      req.headers.set('MCP-Protocol-Version', _negotiatedProtocolVersion!);
    }
    if (_sessionId != null) {
      req.headers.set('Mcp-Session-Id', _sessionId!);
    }
  }

  Future<SsrfResolvedTarget> _resolveTarget() async {
    final res = await _ssrfPolicy.resolveAndValidate(
      spec.url!,
      allowPrivateNetwork: spec.allowPrivateNetwork,
      dnsLookup: _dnsLookup,
    );
    if (!res.ok) {
      final err = res.error!;
      throw McpTransportException(
        code: err.code,
        reason: err.reason,
        message: redactor.redactString(err.message),
        recoverable: err.recoverable,
        data: err.details,
      );
    }
    return res.value!;
  }

  @override
  Future<Map<String, dynamic>> sendRequest(
    String method, {
    Map<String, dynamic>? params,
    Duration timeout = const Duration(seconds: 30),
    CancellationToken? cancelToken,
  }) async {
    if (_closed) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP HTTP transport for "${spec.name}" is closed.',
      );
    }
    if (cancelToken != null && cancelToken.isCancelled) {
      throw McpTransportException(
        code: SyscallErrorCode.ecancelled,
        reason: 'CANCELLED',
        message: 'MCP request "$method" cancelled before dispatch.',
      );
    }

    final target = await _resolveTarget();
    final requestId = ++_nextId;
    final payload = jsonEncode(<String, dynamic>{
      'jsonrpc': '2.0',
      'id': requestId,
      'method': method,
      'params': ?params,
    });
    final payloadBytes = utf8.encode(payload);

    final client = _obtainPinnedClient(target, timeout);
    final completer = Completer<Map<String, dynamic>>();
    HttpClientRequest? activeReq;
    StreamSubscription<dynamic>? activeSub;
    var aborted = false;

    void abortInFlight(McpTransportException error, {required bool notifyCancel}) {
      if (aborted) {
        return;
      }
      aborted = true;
      try {
        activeReq?.abort(error);
      } catch (_) {}
      final sub = activeSub;
      activeSub = null;
      if (sub != null) {
        unawaited(sub.cancel().catchError((_) {}));
      }
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
      if (notifyCancel && !_closed) {
        unawaited(
          _sendBestEffortCancellation(
            requestId: requestId,
            reason: cancelToken?.reason ?? error.message,
          ),
        );
      }
    }

    final timer = Timer(timeout, () {
      abortInFlight(
        McpTransportException(
          code: SyscallErrorCode.etimedout,
          reason: 'MCP_REQUEST_TIMEOUT',
          message:
              'MCP HTTP server "${spec.name}" timed out on "$method" after ${timeout.inMilliseconds}ms.',
        ),
        notifyCancel: true,
      );
    });

    if (cancelToken != null) {
      unawaited(
        cancelToken.onCancel.then((_) {
          if (!completer.isCompleted) {
            abortInFlight(
              McpTransportException(
                code: SyscallErrorCode.ecancelled,
                reason: 'CANCELLED',
                message: 'MCP HTTP request "$method" cancelled.',
              ),
              notifyCancel: true,
            );
          }
        }),
      );
    }

    () async {
      try {
        final req = await client.postUrl(target.uri);
        activeReq = req;
        if (aborted || _closed) {
          try {
            req.abort();
          } catch (_) {}
          return;
        }
        _applyRequestHeaders(req, isPost: true);
        req.contentLength = payloadBytes.length;
        req.add(payloadBytes);

        final res = await req.close();
        activeReq = null;
        if (aborted) {
          await _safeDrain(res);
          return;
        }

        final status = res.statusCode;
        if (_redirectStatuses.contains(status)) {
          await _safeDrain(res);
          throw McpTransportException(
            code: SyscallErrorCode.eacces,
            reason: 'SSRF_BLOCKED_REDIRECT',
            message:
                'MCP HTTP server "${spec.name}" attempted redirect (HTTP $status), blocked by SSRF policy.',
            recoverable: false,
          );
        }
        if (status == 404) {
          await _safeDrain(res);
          _sessionId = null;
          _negotiatedProtocolVersion = null;
          throw McpTransportException(
            code: SyscallErrorCode.eio,
            reason: 'MCP_SESSION_EXPIRED',
            message:
                'MCP HTTP session expired for "${spec.name}" (HTTP 404).',
            recoverable: true,
          );
        }
        if (status == 401 || status == 403) {
          await _safeDrain(res);
          throw McpTransportException(
            code: SyscallErrorCode.eacces,
            reason: 'MCP_HTTP_UNAUTHORIZED',
            message:
                'MCP HTTP server "${spec.name}" rejected credentials (HTTP $status).',
            recoverable: false,
          );
        }
        if (status < 200 || status >= 300) {
          final snippet = await _readBoundedErrorSnippet(res);
          throw McpTransportException(
            code: SyscallErrorCode.eio,
            reason: 'MCP_HTTP_STATUS_ERROR',
            message: redactor.redactString(
              'MCP HTTP server "${spec.name}" returned HTTP $status'
              '${snippet.isEmpty ? '' : ': $snippet'}',
            ),
            recoverable: status >= 500,
          );
        }

        final respSessionId = res.headers.value('mcp-session-id');
        if (respSessionId != null && respSessionId.trim().isNotEmpty) {
          _sessionId = respSessionId.trim();
        }

        final rawContentType =
            res.headers.value(HttpHeaders.contentTypeHeader) ?? '';
        final mime = _normalizeMimeType(rawContentType);

        if (mime == 'text/event-stream') {
          final sseStream = McpSseDecoder(
            maxBytes: maxResponseBytes,
          ).decodeBytes(res);
          final sseCompleter = Completer<Map<String, dynamic>>();

          activeSub = sseStream.listen(
            (event) {
              if (aborted || sseCompleter.isCompleted) {
                return;
              }
              final trimmedData = event.data.trim();
              if (trimmedData.isEmpty) {
                return;
              }
              final Object? decoded;
              try {
                decoded = jsonDecode(trimmedData);
              } catch (_) {
                return;
              }
              if (decoded is! Map) {
                return;
              }
              final msg = Map<String, dynamic>.from(decoded);
              if (!msg.containsKey('id') || msg['id'] == null) {
                if (!_notificationController.isClosed) {
                  _notificationController.add(msg);
                }
                return;
              }
              if (msg['id'] == requestId) {
                try {
                  final result = _extractJsonRpcResult(method, msg);
                  sseCompleter.complete(result);
                } catch (e, st) {
                  sseCompleter.completeError(e, st);
                }
                final sub = activeSub;
                activeSub = null;
                if (sub != null) {
                  unawaited(sub.cancel().catchError((_) {}));
                }
              }
            },
            onError: (Object err, StackTrace st) {
              if (!sseCompleter.isCompleted) {
                if (err is McpTransportException) {
                  sseCompleter.completeError(err, st);
                } else {
                  sseCompleter.completeError(
                    McpTransportException(
                      code: SyscallErrorCode.eio,
                      reason: 'MCP_HTTP_STREAM_ERROR',
                      message: redactor.redactString(
                        'MCP HTTP SSE stream error on "${spec.name}": $err',
                      ),
                    ),
                    st,
                  );
                }
              }
            },
            onDone: () {
              if (!sseCompleter.isCompleted) {
                sseCompleter.completeError(
                  McpTransportException(
                    code: SyscallErrorCode.eio,
                    reason: 'MCP_SSE_PREMATURE_EOF',
                    message:
                        'MCP HTTP SSE stream for "${spec.name}" closed before response to "$method".',
                    recoverable: true,
                  ),
                );
              }
            },
            cancelOnError: true,
          );

          final result = await sseCompleter.future;
          if (!completer.isCompleted) {
            completer.complete(result);
          }
          return;
        }

        if (mime == 'application/json' || mime.endsWith('+json')) {
          final bodyBytes = await _readBoundedBody(
            res,
            onSubCreated: (sub) => activeSub = sub,
          );
          activeSub = null;
          final bodyText = utf8.decode(bodyBytes, allowMalformed: true);
          final Object? decoded;
          try {
            decoded = jsonDecode(bodyText);
          } on FormatException catch (e) {
            throw McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'MCP_INVALID_JSON',
              message: redactor.redactString(
                'MCP HTTP server "${spec.name}" returned invalid JSON: ${e.message}',
              ),
              recoverable: true,
            );
          }
          if (decoded is! Map) {
            throw McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'MCP_INVALID_JSON',
              message:
                  'MCP HTTP server "${spec.name}" returned non-object JSON-RPC payload.',
              recoverable: true,
            );
          }
          final result = _extractJsonRpcResult(
            method,
            Map<String, dynamic>.from(decoded),
          );
          if (!completer.isCompleted) {
            completer.complete(result);
          }
          return;
        }

        await _safeDrain(res);
        throw McpTransportException(
          code: SyscallErrorCode.eio,
          reason: 'MCP_HTTP_UNSUPPORTED_CONTENT_TYPE',
          message:
              'MCP HTTP server "${spec.name}" returned unsupported Content-Type "${mime.isEmpty ? '(missing)' : mime}".',
          recoverable: false,
        );
      } on McpTransportException catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      } on HandshakeException catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(
            McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'TLS_HANDSHAKE_FAILED',
              message: redactor.redactString(
                'TLS handshake failed for MCP "${spec.name}": ${e.message}',
              ),
              recoverable: false,
            ),
            st,
          );
        }
      } on SocketException catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(
            McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'MCP_HTTP_NETWORK_ERROR',
              message: redactor.redactString(
                'Network error calling MCP "${spec.name}": ${e.message}',
              ),
              recoverable: true,
            ),
            st,
          );
        }
      } on HttpException catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(
            McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'MCP_HTTP_NETWORK_ERROR',
              message: redactor.redactString(
                'HTTP error calling MCP "${spec.name}": ${e.message}',
              ),
              recoverable: true,
            ),
            st,
          );
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(
            McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'MCP_HTTP_NETWORK_ERROR',
              message: redactor.redactString(
                'Failed to send "$method" to MCP "${spec.name}": $e',
              ),
              recoverable: true,
            ),
            st,
          );
        }
      }
    }();

    try {
      return await completer.future;
    } finally {
      timer.cancel();
    }
  }

  Map<String, dynamic> _extractJsonRpcResult(
    String method,
    Map<String, dynamic> msg,
  ) {
    final rawError = msg['error'];
    if (rawError is Map) {
      final errMap = Map<String, dynamic>.from(rawError);
      final errCode = (errMap['code'] as num?)?.toInt();
      final errMessage =
          (errMap['message'] as String?) ?? 'MCP JSON-RPC error';
      throw McpTransportException(
        code: SyscallErrorCode.eprovider,
        reason: 'MCP_JSONRPC_ERROR',
        message: redactor.redactString(errMessage),
        jsonRpcCode: errCode,
        data: errMap['data'],
      );
    }

    final rawResult = msg['result'];
    final resultMap = rawResult is Map
        ? Map<String, dynamic>.from(rawResult)
        : <String, dynamic>{'value': rawResult};

    if (method == 'initialize') {
      final negotiated = resultMap['protocolVersion'];
      if (negotiated is String && negotiated.trim().isNotEmpty) {
        _negotiatedProtocolVersion = negotiated.trim();
      }
    }
    return resultMap;
  }

  Future<Uint8List> _readBoundedBody(
    HttpClientResponse res, {
    void Function(StreamSubscription<List<int>> sub)? onSubCreated,
  }) async {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    var totalBytes = 0;

    late final StreamSubscription<List<int>> sub;
    sub = res.listen(
      (chunk) {
        if (completer.isCompleted) {
          return;
        }
        totalBytes += chunk.length;
        if (totalBytes > maxResponseBytes) {
          unawaited(sub.cancel().catchError((_) {}));
          completer.completeError(
            McpTransportException(
              code: SyscallErrorCode.eio,
              reason: 'MCP_HTTP_RESPONSE_TOO_LARGE',
              message:
                  'MCP HTTP JSON response exceeded maximum allowed size of $maxResponseBytes bytes.',
              recoverable: false,
            ),
          );
          return;
        }
        builder.add(chunk);
      },
      onError: (Object err, StackTrace st) {
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      cancelOnError: true,
    );
    onSubCreated?.call(sub);
    return completer.future;
  }

  @override
  Future<void> sendNotification(
    String method, {
    Map<String, dynamic>? params,
  }) async {
    if (_closed) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP HTTP transport for "${spec.name}" is closed.',
      );
    }

    final target = await _resolveTarget();
    final payloadBytes = utf8.encode(
      jsonEncode(<String, dynamic>{
        'jsonrpc': '2.0',
        'method': method,
        'params': ?params,
      }),
    );

    final client = _obtainPinnedClient(target, const Duration(seconds: 15));
    try {
      final req = await client
          .postUrl(target.uri)
          .timeout(const Duration(seconds: 15));
      _applyRequestHeaders(req, isPost: true);
      req.contentLength = payloadBytes.length;
      req.add(payloadBytes);

      final res = await req.close().timeout(const Duration(seconds: 15));
      final status = res.statusCode;
      await _safeDrain(res);

      if (_redirectStatuses.contains(status)) {
        throw McpTransportException(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_BLOCKED_REDIRECT',
          message:
              'MCP HTTP notification redirect (HTTP $status) blocked by SSRF policy.',
          recoverable: false,
        );
      }
      if (status == 404) {
        _sessionId = null;
        _negotiatedProtocolVersion = null;
        throw McpTransportException(
          code: SyscallErrorCode.eio,
          reason: 'MCP_SESSION_EXPIRED',
          message:
              'MCP HTTP session expired during notification "$method" (HTTP 404).',
          recoverable: true,
        );
      }
      if (status == 401 || status == 403) {
        throw McpTransportException(
          code: SyscallErrorCode.eacces,
          reason: 'MCP_HTTP_UNAUTHORIZED',
          message:
              'MCP HTTP server rejected notification "$method" (HTTP $status).',
          recoverable: false,
        );
      }
      if (status != 200 && status != 202 && status != 204) {
        throw McpTransportException(
          code: SyscallErrorCode.eio,
          reason: 'MCP_HTTP_STATUS_ERROR',
          message: redactor.redactString(
            'MCP HTTP server "${spec.name}" returned HTTP $status for notification "$method".',
          ),
          recoverable: status >= 500,
        );
      }
    } on McpTransportException {
      rethrow;
    } catch (e) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_HTTP_NETWORK_ERROR',
        message: redactor.redactString(
          'Failed to send notification "$method" to MCP "${spec.name}": $e',
        ),
        recoverable: true,
      );
    }
  }

  Future<void> _sendBestEffortCancellation({
    required int requestId,
    required String reason,
  }) async {
    try {
      await sendNotification(
        'notifications/cancelled',
        params: <String, dynamic>{
          'requestId': requestId,
          'reason': redactor.redactString(reason),
        },
      );
    } catch (_) {
      // Best-effort cancellation notification; ignore failures.
    }
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    final activeSessionId = _sessionId;
    final activeProtocol = _negotiatedProtocolVersion;
    _closed = true;

    if (activeSessionId != null) {
      try {
        final target = await _resolveTarget();
        final client = _obtainPinnedClient(target, const Duration(seconds: 3));
        final req = await client
            .deleteUrl(target.uri)
            .timeout(const Duration(seconds: 3));
        req.followRedirects = false;
        for (final header in spec.headers) {
          final lower = header.name.trim().toLowerCase();
          if (lower.isEmpty || _reservedHeaderNames.contains(lower)) {
            continue;
          }
          req.headers.set(header.name.trim(), header.value);
        }
        req.headers.set('Mcp-Session-Id', activeSessionId);
        if (activeProtocol != null) {
          req.headers.set('MCP-Protocol-Version', activeProtocol);
        }
        final res = await req.close().timeout(const Duration(seconds: 3));
        await _safeDrain(res);
      } catch (_) {
        // Ignore 404/405/network/timeout errors on best-effort HTTP DELETE cleanup.
      }
    }

    _sessionId = null;
    _negotiatedProtocolVersion = null;
    final client = _client;
    _client = null;
    _pinnedAddress = null;
    client?.close(force: true);

    if (!_notificationController.isClosed) {
      await _notificationController.close();
    }
  }

  static Future<void> _safeDrain(HttpClientResponse res) async {
    try {
      await res.drain<void>();
    } catch (_) {}
  }

  static Future<String> _readBoundedErrorSnippet(HttpClientResponse res) async {
    try {
      final bytes = <int>[];
      const maxSnippetBytes = 512;
      await for (final chunk in res) {
        if (bytes.length < maxSnippetBytes) {
          final remaining = maxSnippetBytes - bytes.length;
          bytes.addAll(
            chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
          );
        }
      }
      return utf8.decode(bytes, allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }

  static String _normalizeMimeType(String rawHeader) {
    final semicolon = rawHeader.indexOf(';');
    final core = semicolon >= 0 ? rawHeader.substring(0, semicolon) : rawHeader;
    return core.trim().toLowerCase();
  }
}
