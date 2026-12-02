import 'dart:async';
import 'dart:convert';

import 'secret_redactor.dart';
import 'wire_async_mutex.dart';

/// Standard JSON-RPC 2.0 and ACP server error codes ([D-018], [D-322], [D-1316]).
abstract final class JsonRpcErrorCodes {
  static const int parseError = -32700;
  static const int invalidRequest = -32600;
  static const int methodNotFound = -32601;
  static const int invalidParams = -32602;
  static const int internalError = -32603;
  static const int serverError = -32000;
}

/// Compatibility alias for wire consumers ([D-1316]).
typedef WireJsonRpcErrorCodes = JsonRpcErrorCodes;

/// Structured JSON-RPC 2.0 error thrown by handlers or returned by remote peers ([D-018], [D-1316]).
class JsonRpcException implements Exception {
  const JsonRpcException(
    this.code,
    this.message, {
    this.data,
  });

  final int code;
  final String message;
  final Object? data;

  @override
  String toString() => 'JsonRpcException($code: $message)';
}

/// Compatibility alias for wire consumers ([D-1316]).
typedef WireJsonRpcException = JsonRpcException;

/// Exception thrown when a pending outgoing JSON-RPC request is aborted because the peer closed.
class JsonRpcPeerClosedException implements Exception {
  const JsonRpcPeerClosedException([
    this.message = 'JSON-RPC peer closed before response arrived.',
  ]);

  final String message;

  @override
  String toString() => message;
}

/// Compatibility alias for wire consumers ([D-1316]).
typedef WireJsonRpcPeerClosedException = JsonRpcPeerClosedException;

/// Request handler signature for incoming JSON-RPC 2.0 requests.
typedef JsonRpcRequestHandler = Future<Object?> Function(
  String method,
  Map<String, dynamic> params,
);

/// Compatibility alias for wire consumers ([D-1316]).
typedef WireJsonRpcRequestHandler = JsonRpcRequestHandler;

/// Notification handler signature for incoming JSON-RPC 2.0 notifications.
typedef JsonRpcNotificationHandler = FutureOr<void> Function(
  String method,
  Map<String, dynamic> params,
);

/// Compatibility alias for wire consumers ([D-1316]).
typedef WireJsonRpcNotificationHandler = JsonRpcNotificationHandler;

/// Custom line-writer override hook used for fault-injection and transport testing ([D-1203], [D-1316]).
typedef JsonRpcWriteLineOverride = Future<void> Function(
  String encodedLine,
  Future<void> Function(String line) defaultWrite,
);

/// Outgoing JSON-RPC 2.0 request ID generation strategy ([D-1316]).
abstract final class JsonRpcIdStrategy {
  const JsonRpcIdStrategy();

  /// Generates string IDs like `'rpc_1'`, `'rpc_2'`, ... (ACP / Kanban default).
  factory JsonRpcIdStrategy.prefixedString([String prefix = 'rpc_']) =>
      _PrefixedStringIdStrategy(prefix);

  /// Generates sequential positive integer IDs `1`, `2`, ... (MCP `stdio` compatible).
  factory JsonRpcIdStrategy.sequentialInt({int start = 1}) =>
      _SequentialIntIdStrategy(start: start);

  /// Returns the next unique JSON-RPC request identifier.
  Object nextId();
}

final class _PrefixedStringIdStrategy extends JsonRpcIdStrategy {
  _PrefixedStringIdStrategy(this._prefix);

  final String _prefix;
  int _counter = 0;

  @override
  Object nextId() => '$_prefix${++_counter}';
}

final class _SequentialIntIdStrategy extends JsonRpcIdStrategy {
  _SequentialIntIdStrategy({int start = 1}) : _next = start;

  int _next;

  @override
  Object nextId() => _next++;
}

/// Single Pure-Dart bidirectional UTF-8 NDJSON JSON-RPC 2.0 peer supporting
/// multiplexed requests, notifications, responses, configurable ID strategies,
/// timeouts, cancellation hooks, and poison-safe serialized writes ([D-1316]).
///
/// Strictly contains ZERO direct `stdout` or `dart:io` references (`E3-1`, `E3-3`).
class JsonRpcPeer {
  JsonRpcPeer({
    required Stream<List<int>> input,
    StreamSink<List<int>>? output,
    Future<void> Function(String encodedLine)? writeLine,
    Future<void> Function()? flushOutput,
    SecretRedactor? redactor,
    bool redactOutgoing = true,
    bool respondToParseErrors = true,
    JsonRpcIdStrategy? idStrategy,
    JsonRpcWriteLineOverride? writeLineOverride,
    this.onRequest,
    this.onNotification,
    this.onProtocolError,
  })  : _output = output,
        _writeLine = writeLine,
        _flushOutput = flushOutput,
        _redactor = redactor ?? SecretRedactor(),
        _redactOutgoing = redactOutgoing,
        _respondToParseErrors = respondToParseErrors,
        _idStrategy = idStrategy ?? JsonRpcIdStrategy.prefixedString('rpc_'),
        _writeLineOverride = writeLineOverride {
    if (output == null && writeLine == null) {
      throw ArgumentError(
        'Either output (StreamSink<List<int>>) or writeLine must be provided.',
      );
    }
    _subscription = input
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onError: (Object error, StackTrace stackTrace) {
            onProtocolError?.call(
              'Input stream error: ${_redactor.redactString(error.toString())}',
            );
            _handleEof();
          },
          onDone: _handleEof,
          cancelOnError: false,
        );
  }

  final StreamSink<List<int>>? _output;
  final Future<void> Function(String encodedLine)? _writeLine;
  final Future<void> Function()? _flushOutput;
  final SecretRedactor _redactor;
  final bool _redactOutgoing;
  final bool _respondToParseErrors;
  final JsonRpcIdStrategy _idStrategy;
  final JsonRpcWriteLineOverride? _writeLineOverride;

  /// Handler invoked for incoming JSON-RPC Requests (messages with an `id`).
  JsonRpcRequestHandler? onRequest;

  /// Handler invoked for incoming JSON-RPC Notifications (messages without an `id`).
  JsonRpcNotificationHandler? onNotification;

  /// Optional diagnostic callback invoked on malformed frames or internal dispatch errors.
  void Function(String message)? onProtocolError;

  late final StreamSubscription<String> _subscription;
  final WireAsyncMutex _writeMutex = WireAsyncMutex();
  final Map<Object, Completer<Object?>> _pendingRequests =
      <Object, Completer<Object?>>{};
  final Set<Future<void>> _inFlightHandlers = <Future<void>>{};
  final Completer<void> _doneCompleter = Completer<void>();

  bool _isFirstLine = true;
  bool _inputClosed = false;
  bool _closed = false;

  /// Completes when the input stream reaches EOF or [close] is called.
  Future<void> get done => _doneCompleter.future;

  /// Whether [close] has been called on this peer.
  bool get isClosed => _closed;

  /// Whether the incoming stream has reached EOF or [close] has been called.
  bool get isInputClosed => _inputClosed;

  /// Sends a JSON-RPC 2.0 Request and awaits its `result` (or throws [JsonRpcException],
  /// [JsonRpcPeerClosedException], [TimeoutException], or a write error).
  Future<Object?> sendRequest(
    String method,
    Map<String, dynamic>? params, {
    Duration? timeout,
    Future<void>? onCancel,
    bool Function()? isCancelled,
    FutureOr<void> Function(Object id)? onCancelledNotify,
  }) {
    if (_closed || _inputClosed) {
      return Future<Object?>.error(const JsonRpcPeerClosedException());
    }
    if (isCancelled != null && isCancelled()) {
      return Future<Object?>.error(
        const JsonRpcException(
          JsonRpcErrorCodes.serverError,
          'Request cancelled before sending.',
        ),
      );
    }

    final id = _idStrategy.nextId();
    final completer = Completer<Object?>();
    _pendingRequests[id] = completer;

    Timer? timeoutTimer;
    void completeWithError(Object error, [StackTrace? stackTrace]) {
      timeoutTimer?.cancel();
      _pendingRequests.remove(id);
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }

    if (onCancel != null) {
      unawaited(
        onCancel.then((_) async {
          final pending = _pendingRequests.remove(id);
          if (pending != null && !pending.isCompleted) {
            timeoutTimer?.cancel();
            if (onCancelledNotify != null && !_closed) {
              try {
                await onCancelledNotify(id);
              } catch (_) {
                // Best-effort cancellation notification.
              }
            }
            if (!pending.isCompleted) {
              pending.completeError(
                const JsonRpcException(
                  JsonRpcErrorCodes.serverError,
                  'Request cancelled.',
                ),
              );
            }
          }
        }),
      );
    }

    unawaited(
      _writeFrameSerialized(<String, dynamic>{
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': ?params,
      }).then(
        (_) {
          if (timeout != null && !completer.isCompleted) {
            timeoutTimer = Timer(timeout, () {
              completeWithError(
                TimeoutException(
                  'JSON-RPC request "$method" timed out after ${timeout.inMilliseconds}ms.',
                  timeout,
                ),
              );
            });
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          completeWithError(error, stackTrace);
        },
      ),
    );

    return completer.future.whenComplete(() {
      timeoutTimer?.cancel();
      _pendingRequests.remove(id);
    });
  }

  /// Sends a JSON-RPC 2.0 Notification (fire-and-forget, serialized via [WireAsyncMutex]).
  void sendNotification(
    String method, [
    Map<String, dynamic>? params,
  ]) {
    if (_closed) {
      return;
    }
    unawaited(
      _writeFrameBestEffort(<String, dynamic>{
        'jsonrpc': '2.0',
        'method': method,
        'params': ?params,
      }),
    );
  }

  /// Sends a JSON-RPC 2.0 Notification and awaits serialized write/flush completion.
  Future<void> sendNotificationAsync(
    String method, [
    Map<String, dynamic>? params,
  ]) {
    if (_closed) {
      return Future<void>.error(const JsonRpcPeerClosedException());
    }
    return _writeFrameSerialized(<String, dynamic>{
      'jsonrpc': '2.0',
      'method': method,
      'params': ?params,
    });
  }

  /// Waits for currently executing incoming request/notification handlers to settle.
  Future<void> waitForInFlightHandlers({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (_inFlightHandlers.isEmpty) {
      return;
    }
    try {
      await Future.wait<void>(_inFlightHandlers.toList(growable: false))
          .timeout(timeout);
    } catch (_) {
      // Best-effort drain on shutdown.
    }
  }

  /// Closes the incoming stream subscription and aborts any pending outgoing requests.
  Future<void> close({bool closeOutput = false}) async {
    if (!_closed) {
      _inputClosed = true;
      _closed = true;
      _failPendingRequests();
      await _subscription.cancel();
      if (closeOutput && _output != null) {
        try {
          await _output.close();
        } catch (_) {
          // Best-effort sink close.
        }
      }
      if (!_doneCompleter.isCompleted) {
        _doneCompleter.complete();
      }
    }
  }

  void _handleEof() {
    if (!_inputClosed) {
      _inputClosed = true;
      _failPendingRequests();
      if (!_doneCompleter.isCompleted) {
        _doneCompleter.complete();
      }
    }
  }

  void _failPendingRequests() {
    if (_pendingRequests.isEmpty) {
      return;
    }
    final entries = _pendingRequests.values.toList(growable: false);
    _pendingRequests.clear();
    for (final completer in entries) {
      if (!completer.isCompleted) {
        completer.completeError(const JsonRpcPeerClosedException());
      }
    }
  }

  void _onLine(String rawLine) {
    if (_closed) {
      return;
    }

    var line = rawLine;
    if (_isFirstLine) {
      _isFirstLine = false;
      if (line.startsWith('\uFEFF')) {
        line = line.substring(1);
      }
    }
    line = line.trim();
    if (line.isEmpty) {
      return;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      if (_respondToParseErrors) {
        _sendError(null, JsonRpcErrorCodes.parseError, 'Parse error');
      }
      return;
    }

    if (decoded is! Map) {
      if (_respondToParseErrors) {
        _sendError(null, JsonRpcErrorCodes.parseError, 'Parse error');
      }
      return;
    }

    final msg = Map<String, dynamic>.from(decoded);
    if (msg['jsonrpc'] != '2.0') {
      if (_respondToParseErrors) {
        final hasId = msg.containsKey('id');
        _sendError(
          hasId ? msg['id'] : null,
          JsonRpcErrorCodes.invalidRequest,
          'Invalid Request: jsonrpc must be "2.0".',
        );
      }
      return;
    }

    final hasMethod = msg.containsKey('method');
    final hasId = msg.containsKey('id');

    if (!hasMethod) {
      if (!hasId) {
        if (_respondToParseErrors) {
          _sendError(
            null,
            JsonRpcErrorCodes.invalidRequest,
            'Invalid Request: missing method or response fields.',
          );
        }
        return;
      }
      _handleResponse(msg);
      return;
    }

    final rawMethod = msg['method'];
    if (rawMethod is! String || rawMethod.isEmpty) {
      if (_respondToParseErrors) {
        _sendError(
          hasId ? msg['id'] : null,
          JsonRpcErrorCodes.invalidRequest,
          'Invalid Request: method must be a non-empty string.',
        );
      }
      return;
    }

    final rawParams = msg['params'];
    final Map<String, dynamic> params;
    if (rawParams == null) {
      params = const <String, dynamic>{};
    } else if (rawParams is Map) {
      params = Map<String, dynamic>.from(rawParams);
    } else {
      if (hasId && _respondToParseErrors) {
        _sendError(
          msg['id'],
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: params must be an object.',
        );
      }
      return;
    }

    if (hasId && msg['id'] != null) {
      _trackHandler(_handleIncomingRequest(msg['id']!, rawMethod, params));
    } else if (hasId && msg['id'] == null) {
      _trackHandler(_handleIncomingRequest(null, rawMethod, params));
    } else {
      _trackHandler(_handleIncomingNotification(rawMethod, params));
    }
  }

  void _trackHandler(Future<void> future) {
    _inFlightHandlers.add(future);
    future.whenComplete(() => _inFlightHandlers.remove(future));
  }

  void _handleResponse(Map<String, dynamic> msg) {
    final id = msg['id'];
    if (id == null) {
      return;
    }
    final completer = _pendingRequests.remove(id);
    if (completer == null || completer.isCompleted) {
      return;
    }

    if (msg.containsKey('error') && msg['error'] != null) {
      final rawErr = msg['error'];
      if (rawErr is Map) {
        final errMap = Map<String, dynamic>.from(rawErr);
        final code = (errMap['code'] as num?)?.toInt() ??
            JsonRpcErrorCodes.internalError;
        final message =
            (errMap['message'] as String?) ?? 'Remote JSON-RPC error';
        completer.completeError(
          JsonRpcException(code, message, data: errMap['data']),
        );
      } else {
        completer.completeError(
          JsonRpcException(
            JsonRpcErrorCodes.internalError,
            'Malformed error response: $rawErr',
          ),
        );
      }
      return;
    }

    completer.complete(msg['result']);
  }

  Future<void> _handleIncomingRequest(
    Object? id,
    String method,
    Map<String, dynamic> params,
  ) async {
    final handler = onRequest;
    if (handler == null) {
      _sendError(id, JsonRpcErrorCodes.methodNotFound, 'Method not found');
      return;
    }

    try {
      final result = await handler(method, params);
      if (!_closed) {
        await _writeFrameBestEffort(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': id,
          'result': result,
        });
      }
    } on JsonRpcException catch (e) {
      if (!_closed) {
        _sendError(id, e.code, e.message, data: e.data);
      }
    } catch (e) {
      final redacted = _redactor.redactString(e.toString());
      onProtocolError?.call('Unhandled request error for $method: $redacted');
      if (!_closed) {
        _sendError(
          id,
          JsonRpcErrorCodes.internalError,
          'Internal error: $redacted',
        );
      }
    }
  }

  Future<void> _handleIncomingNotification(
    String method,
    Map<String, dynamic> params,
  ) async {
    final handler = onNotification;
    if (handler == null) {
      return;
    }
    try {
      await handler(method, params);
    } catch (e) {
      onProtocolError?.call(
        'Notification handler error for $method: ${_redactor.redactString(e.toString())}',
      );
    }
  }

  void _sendError(
    Object? id,
    int code,
    String message, {
    Object? data,
  }) {
    if (_closed) {
      return;
    }
    final safeMessage = _redactor.redactString(message);
    final safeData = data == null ? null : _redactor.redactJson(data);
    unawaited(
      _writeFrameBestEffort(<String, dynamic>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, dynamic>{
          'code': code,
          'message': safeMessage,
          'data': ?safeData,
        },
      }),
    );
  }

  Future<void> _writeFrameBestEffort(Map<String, dynamic> payload) async {
    try {
      await _writeFrameSerialized(payload);
    } catch (error) {
      onProtocolError?.call(
        'Output write error: ${_redactor.redactString(error.toString())}',
      );
    }
  }

  Future<void> _defaultWriteLine(String encodedLine) async {
    final customWriter = _writeLine;
    if (customWriter != null) {
      await customWriter(encodedLine);
      return;
    }
    final sink = _output!;
    sink.add(utf8.encode(encodedLine));
    final flush = _flushOutput;
    if (flush != null) {
      await flush();
    }
  }

  Future<void> _writeFrameSerialized(Map<String, dynamic> payload) {
    final Object? wirePayload =
        _redactOutgoing ? _redactor.redactJson(payload) : payload;
    // `jsonEncode` escapes all `\n` and `\r`, guaranteeing strict 1-line NDJSON.
    final encodedLine = '${jsonEncode(wirePayload)}\n';
    return _writeMutex.synchronized(() async {
      if (_closed) {
        throw const JsonRpcPeerClosedException();
      }
      final override = _writeLineOverride;
      if (override != null) {
        await override(encodedLine, _defaultWriteLine);
        return;
      }
      await _defaultWriteLine(encodedLine);
    });
  }
}

/// Compatibility alias for wire consumers ([D-1316]).
typedef WireJsonRpcPeer = JsonRpcPeer;
