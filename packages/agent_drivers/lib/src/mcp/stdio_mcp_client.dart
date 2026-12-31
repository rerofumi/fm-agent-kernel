import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';

import '../exec/win32_job_exec_driver.dart';
import '../net/ssrf_guard.dart';
import 'mcp_http_ssrf_policy.dart';
import 'mcp_sse_decoder.dart';
import 'mcp_transport.dart';
import 'streamable_http_mcp_transport.dart';

/// `stdio` implementation of [McpTransport] using `agent_wire`'s single [JsonRpcPeer]
/// for NDJSON framing, sanitized env, `runInShell: false`, and Win32 Job Object
/// (`KILL_ON_JOB_CLOSE`) containment ([D-318], [D-1316]).
class StdioMcpTransport implements McpTransport {
  StdioMcpTransport({
    required this.spec,
    required this.workspaceHostRoot,
    SecretRedactor? redactor,
    Win32Kernel32? kernel32,
    JsonRpcWriteLineOverride? writeLineOverride,
  })  : redactor = redactor ?? SecretRedactor(),
        _kernel32 = kernel32,
        _writeLineOverride = writeLineOverride;

  final McpServerSpec spec;
  final String workspaceHostRoot;
  final SecretRedactor redactor;
  Win32Kernel32? _kernel32;
  final JsonRpcWriteLineOverride? _writeLineOverride;

  Win32Kernel32 get _k32 => _kernel32 ??= Win32Kernel32();

  Process? _process;
  Win32JobObject? _job;
  JsonRpcPeer? _peer;
  StreamSubscription<String>? _stderrSub;
  final StreamController<Map<String, dynamic>> _notificationController =
      StreamController<Map<String, dynamic>>.broadcast();

  final ListQueue<String> _stderrRing = ListQueue<String>();
  static const int _maxStderrLines = 100;

  bool _started = false;
  bool _closed = false;

  int? get osPid => _process?.pid;
  List<String> get recentStderr => List<String>.unmodifiable(_stderrRing);

  @override
  bool get isConnected =>
      _started && !_closed && _process != null && !(_peer?.isInputClosed ?? true);

  @override
  Stream<Map<String, dynamic>> get incomingNotifications =>
      _notificationController.stream;

  /// Spawns the MCP child process, assigns it to a Win32 Job Object, and attaches [JsonRpcPeer].
  Future<void> start() async {
    if (_started) {
      return;
    }
    if (_closed) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP transport for "${spec.name}" is already closed.',
      );
    }

    // Register all spec.env and spec.headers values as secrets before spawning ([D-318], [D-2801]).
    spec.registerSecrets(redactor);

    final mergedEnv = Win32JobExecDriver.buildSanitizedEnvironment();
    for (final envVar in spec.env) {
      mergedEnv[envVar.name] = envVar.value;
    }

    final workingDir =
        (spec.cwd != null && spec.cwd!.trim().isNotEmpty)
            ? spec.cwd!.trim()
            : workspaceHostRoot;

    if (Platform.isWindows) {
      try {
        _job = Win32JobObject.create(kernel32: _k32);
      } on Win32JobObjectException catch (e) {
        throw McpTransportException(
          code: SyscallErrorCode.eio,
          reason: e.operation,
          message: '${e.message} (MCP "${spec.name}")',
          recoverable: false,
        );
      }
    }

    final Process proc;
    try {
      proc = await Process.start(
        spec.command,
        spec.args,
        workingDirectory: workingDir,
        environment: mergedEnv,
        includeParentEnvironment: false,
        runInShell: false,
      );
    } on ProcessException catch (e) {
      _closeJobHandle();
      throw McpTransportException(
        code: SyscallErrorCode.enoent,
        reason: 'MCP_PROCESS_START_FAILED',
        message:
            'Failed to start MCP server "${spec.name}" (${spec.command}): ${e.message}',
      );
    }

    _process = proc;
    _started = true;

    if (Platform.isWindows && _job != null) {
      try {
        final assigned = await _job!.assignProcess(proc);
        if (!assigned) {
          await close();
          throw McpTransportException(
            code: SyscallErrorCode.eio,
            reason: 'MCP_SERVER_EXITED_EARLY',
            message: 'MCP server "${spec.name}" exited immediately on startup.',
          );
        }
      } on Win32JobObjectException catch (e) {
        await close();
        throw McpTransportException(
          code: SyscallErrorCode.eio,
          reason: e.operation,
          message: '${e.message} (MCP "${spec.name}")',
          recoverable: false,
        );
      }
    }

    // Consume stdout/stderr strictly inside the driver; never forward to host stdout.
    final peer = JsonRpcPeer(
      input: proc.stdout,
      writeLine: (encodedLine) async {
        if (!isConnected) {
          throw McpTransportException(
            code: SyscallErrorCode.eio,
            reason: 'MCP_SERVER_DISCONNECTED',
            message: 'MCP server "${spec.name}" disconnected before write.',
          );
        }
        proc.stdin.write(encodedLine);
        await proc.stdin.flush();
      },
      redactor: redactor,
      redactOutgoing: false,
      respondToParseErrors: false,
      idStrategy: JsonRpcIdStrategy.sequentialInt(),
      writeLineOverride: _writeLineOverride,
      onNotification: (method, params) {
        if (!_notificationController.isClosed) {
          _notificationController.add(<String, dynamic>{
            'jsonrpc': '2.0',
            'method': method,
            if (params.isNotEmpty) 'params': params,
          });
        }
      },
    );
    _peer = peer;
    unawaited(
      peer.done.then((_) {
        _closed = true;
      }),
    );

    _stderrSub = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          _handleStderrLine,
          onError: (_) {},
        );
  }

  void _handleStderrLine(String rawLine) {
    final safeLine = redactor.redactString(rawLine);
    if (_stderrRing.length >= _maxStderrLines) {
      _stderrRing.removeFirst();
    }
    _stderrRing.addLast(safeLine);
  }

  @override
  Future<Map<String, dynamic>> sendRequest(
    String method, {
    Map<String, dynamic>? params,
    Duration timeout = const Duration(seconds: 30),
    CancellationToken? cancelToken,
  }) async {
    final peer = _peer;
    if (!isConnected || peer == null) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP server "${spec.name}" is disconnected.',
      );
    }
    if (cancelToken != null && cancelToken.isCancelled) {
      throw McpTransportException(
        code: SyscallErrorCode.ecancelled,
        reason: 'CANCELLED',
        message: 'MCP request "$method" cancelled before dispatch.',
      );
    }

    try {
      final rawResult = await peer.sendRequest(
        method,
        params,
        timeout: timeout,
        onCancel: cancelToken?.onCancel,
        isCancelled: cancelToken == null ? null : () => cancelToken.isCancelled,
        onCancelledNotify: (id) async {
          if (isConnected) {
            await sendNotification(
              'notifications/cancelled',
              params: <String, dynamic>{
                'requestId': id,
                'reason': cancelToken?.reason ?? 'Cancelled',
              },
            );
          }
        },
      );
      if (rawResult is Map) {
        return Map<String, dynamic>.from(rawResult);
      }
      return <String, dynamic>{'value': rawResult};
    } on McpTransportException {
      rethrow;
    } on TimeoutException {
      throw McpTransportException(
        code: SyscallErrorCode.etimedout,
        reason: 'MCP_REQUEST_TIMEOUT',
        message:
            'MCP server "${spec.name}" timed out on "$method" after ${timeout.inMilliseconds}ms.',
      );
    } on JsonRpcPeerClosedException {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP server "${spec.name}" closed stdout.',
      );
    } on JsonRpcException catch (e) {
      if (cancelToken != null && cancelToken.isCancelled) {
        throw McpTransportException(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'MCP request "$method" cancelled.',
        );
      }
      throw McpTransportException(
        code: SyscallErrorCode.eprovider,
        reason: 'MCP_JSONRPC_ERROR',
        message: redactor.redactString(e.message),
        jsonRpcCode: e.code,
        data: e.data,
      );
    } catch (e) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_WRITE_FAILED',
        message: 'Failed to send "$method" to MCP "${spec.name}": $e',
      );
    }
  }

  @override
  Future<void> sendNotification(
    String method, {
    Map<String, dynamic>? params,
  }) async {
    final peer = _peer;
    if (!isConnected || peer == null) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP server "${spec.name}" is not connected.',
      );
    }
    try {
      await peer.sendNotificationAsync(method, params);
    } on McpTransportException {
      rethrow;
    } on JsonRpcPeerClosedException {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_SERVER_DISCONNECTED',
        message: 'MCP server "${spec.name}" disconnected before write.',
      );
    } catch (e) {
      throw McpTransportException(
        code: SyscallErrorCode.eio,
        reason: 'MCP_WRITE_FAILED',
        message: 'Failed to send notification "$method" to MCP "${spec.name}": $e',
      );
    }
  }

  @override
  Future<void> close() async {
    if (_closed && _process == null && _job == null && _peer == null) {
      return;
    }
    _closed = true;
    final proc = _process;
    _process = null;
    final peer = _peer;
    _peer = null;

    await peer?.close();

    if (proc != null) {
      try {
        await proc.stdin.close();
      } catch (_) {}

      var exited = false;
      try {
        await proc.exitCode.timeout(const Duration(milliseconds: 1500));
        exited = true;
      } on TimeoutException {
        exited = false;
      } catch (_) {
        exited = true;
      }

      if (!exited) {
        if (Platform.isWindows && _job != null) {
          _job!.terminate(exitCode: 137);
        } else {
          proc.kill(ProcessSignal.sigkill);
        }
        try {
          await proc.exitCode.timeout(const Duration(milliseconds: 500));
        } catch (_) {}
      }
    }

    _closeJobHandle();
    await _stderrSub?.cancel();
    _stderrSub = null;
    if (!_notificationController.isClosed) {
      await _notificationController.close();
    }
  }

  void _closeJobHandle() {
    final job = _job;
    if (job != null) {
      _job = null;
      job.close();
    }
  }
}

/// High-level MCP client managing `2025-11-25` handshake, `tools/list` pagination,
/// `notifications/tools/list_changed` cache invalidation, and `tools/call` across
/// both `stdio` and `Streamable HTTP` transports ([D-318], [D-2804]).
class StdioMcpClient {
  StdioMcpClient({
    required this.spec,
    required McpTransport transport,
    SecretRedactor? redactor,
  }) : _transport = transport,
       redactor = redactor ?? SecretRedactor() {
    spec.registerSecrets(this.redactor);
    _notifSub = _transport.incomingNotifications.listen((msg) {
      if (msg['method'] == 'notifications/tools/list_changed') {
        _toolsCatalogStale = true;
      }
    });
  }

  factory StdioMcpClient.stdio({
    required McpServerSpec spec,
    required String workspaceHostRoot,
    SecretRedactor? redactor,
    Win32Kernel32? kernel32,
  }) {
    final effectiveRedactor = redactor ?? SecretRedactor();
    final transport = StdioMcpTransport(
      spec: spec,
      workspaceHostRoot: workspaceHostRoot,
      redactor: effectiveRedactor,
      kernel32: kernel32,
    );
    return StdioMcpClient(
      spec: spec,
      transport: transport,
      redactor: effectiveRedactor,
    );
  }

  /// Creates an MCP client backed by [StreamableHttpMcpTransport] ([D-2804]).
  factory StdioMcpClient.http({
    required McpServerSpec spec,
    SecretRedactor? redactor,
    McpHttpSsrfPolicy? ssrfPolicy,
    DnsLookupCallback? dnsLookup,
    HttpClient Function()? httpClientFactory,
    int maxResponseBytes = McpSseDecoder.defaultMaxBytes,
  }) {
    final effectiveRedactor = redactor ?? SecretRedactor();
    final transport = StreamableHttpMcpTransport(
      spec: spec,
      redactor: effectiveRedactor,
      ssrfPolicy: ssrfPolicy,
      dnsLookup: dnsLookup,
      httpClientFactory: httpClientFactory,
      maxResponseBytes: maxResponseBytes,
    );
    return StdioMcpClient(
      spec: spec,
      transport: transport,
      redactor: effectiveRedactor,
    );
  }

  /// Creates an MCP client for either `stdio` or `http` [McpServerSpec] ([D-2804]).
  factory StdioMcpClient.fromSpec({
    required McpServerSpec spec,
    required String workspaceHostRoot,
    SecretRedactor? redactor,
    Win32Kernel32? kernel32,
    McpHttpSsrfPolicy? ssrfPolicy,
    DnsLookupCallback? dnsLookup,
    HttpClient Function()? httpClientFactory,
    int maxResponseBytes = McpSseDecoder.defaultMaxBytes,
  }) {
    if (spec.isHttp) {
      return StdioMcpClient.http(
        spec: spec,
        redactor: redactor,
        ssrfPolicy: ssrfPolicy,
        dnsLookup: dnsLookup,
        httpClientFactory: httpClientFactory,
        maxResponseBytes: maxResponseBytes,
      );
    }
    if (spec.isStdio) {
      return StdioMcpClient.stdio(
        spec: spec,
        workspaceHostRoot: workspaceHostRoot,
        redactor: redactor,
        kernel32: kernel32,
      );
    }
    throw McpTransportException(
      code: SyscallErrorCode.einval,
      reason: 'UNSUPPORTED_MCP_TRANSPORT',
      message:
          'MCP server "${spec.name}" uses unsupported transport "${spec.transportType}".',
      recoverable: false,
    );
  }

  static const Set<String> supportedProtocolVersions = <String>{
    '2025-11-25',
    '2025-06-18',
    '2025-03-26',
    '2024-11-05',
  };
  static const int maxToolPages = 32;

  final McpServerSpec spec;
  final McpTransport _transport;
  final SecretRedactor redactor;
  StreamSubscription<Map<String, dynamic>>? _notifSub;

  bool _initialized = false;
  bool _toolsCatalogStale = false;
  String? _negotiatedProtocolVersion;
  List<McpToolDescriptor> _cachedTools = const <McpToolDescriptor>[];

  bool get isConnected => _initialized && _transport.isConnected;
  String? get negotiatedProtocolVersion => _negotiatedProtocolVersion;
  McpTransport get transport => _transport;
  List<McpToolDescriptor> get cachedTools => _cachedTools;

  /// Performs `initialize` -> `notifications/initialized` -> initial `tools/list` ([D-318]).
  Future<SyscallResult<void>> connect({
    Duration initializeTimeout = const Duration(seconds: 15),
  }) async {
    try {
      final t = _transport;
      if (t is StdioMcpTransport) {
        await t.start();
      }
      final initResult = await _transport.sendRequest(
        'initialize',
        params: const <String, dynamic>{
          'protocolVersion': '2025-11-25',
          'capabilities': <String, dynamic>{},
          'clientInfo': <String, dynamic>{
            'name': 'fm-agent-os',
            'version': fmAgentOsVersion,
          },
        },
        timeout: initializeTimeout,
      );

      final serverVersion = initResult['protocolVersion'] as String?;
      if (serverVersion != null &&
          !supportedProtocolVersions.contains(serverVersion)) {
        // Still allow forward-compatible dual-era servers if they responded to initialize,
        // unless version is completely missing.
        _negotiatedProtocolVersion = serverVersion;
      } else {
        _negotiatedProtocolVersion = serverVersion ?? '2025-11-25';
      }

      await _transport.sendNotification('notifications/initialized');
      _initialized = true;
      await refreshTools();
      return const SyscallResult<void>.success(null);
    } on McpTransportException catch (e) {
      return SyscallResult<void>.failure(e.toSyscallError(redactor: redactor));
    } catch (e) {
      return SyscallResult<void>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_CONNECT_FAILED',
          message: redactor.redactString(
            'Failed to initialize MCP server "${spec.name}": $e',
          ),
          recoverable: true,
        ),
      );
    }
  }

  /// Refreshes the tool catalog from the server using `nextCursor` pagination (max 32 pages).
  Future<List<McpToolDescriptor>> refreshTools() async {
    final collected = <McpToolDescriptor>[];
    String? cursor;
    for (var page = 0; page < maxToolPages; page++) {
      final res = await _transport.sendRequest(
        'tools/list',
        params: cursor == null
            ? const <String, dynamic>{}
            : <String, dynamic>{'cursor': cursor},
      );
      final rawTools = res['tools'];
      if (rawTools is List) {
        for (final item in rawTools) {
          if (item is! Map) {
            continue;
          }
          final name = item['name'];
          if (name is! String || name.trim().isEmpty) {
            continue;
          }
          final rawSchema = item['inputSchema'];
          final inputSchema = rawSchema is Map
              ? Map<String, dynamic>.from(rawSchema)
              : const <String, dynamic>{'type': 'object'};
          collected.add(
            McpToolDescriptor(
              serverName: spec.name,
              name: name.trim(),
              title: item['title'] as String?,
              description: item['description'] as String?,
              inputSchema: inputSchema,
            ),
          );
        }
      }
      final nextCursor = res['nextCursor'];
      if (nextCursor is String && nextCursor.isNotEmpty) {
        cursor = nextCursor;
      } else {
        break;
      }
    }
    _cachedTools = List<McpToolDescriptor>.unmodifiable(collected);
    _toolsCatalogStale = false;
    return _cachedTools;
  }

  /// Returns cached tools, refreshing if [refresh] is true or `tools/list_changed` arrived.
  Future<SyscallResult<List<McpToolDescriptor>>> listTools({
    bool refresh = false,
  }) async {
    if (!isConnected) {
      return SyscallResult<List<McpToolDescriptor>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_SERVER_DISCONNECTED',
          message: 'MCP server "${spec.name}" is disconnected.',
          recoverable: true,
        ),
      );
    }
    try {
      if (refresh || _toolsCatalogStale) {
        await refreshTools();
      }
      return SyscallResult<List<McpToolDescriptor>>.success(_cachedTools);
    } on McpTransportException catch (e) {
      if (e.reason == 'MCP_SESSION_EXPIRED') {
        _initialized = false;
      }
      return SyscallResult<List<McpToolDescriptor>>.failure(
        e.toSyscallError(redactor: redactor),
      );
    }
  }

  bool hasTool(String toolName) =>
      _cachedTools.any((t) => t.name == toolName);

  /// Invokes `tools/call` on [toolName] and returns a structured [McpCallOutcome].
  Future<SyscallResult<McpCallOutcome>> callTool(
    String toolName,
    Map<String, dynamic> arguments, {
    CancellationToken? cancelToken,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (!isConnected) {
      return SyscallResult<McpCallOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_SERVER_DISCONNECTED',
          message: 'MCP server "${spec.name}" is disconnected.',
          recoverable: true,
        ),
      );
    }

    try {
      if (_toolsCatalogStale) {
        await refreshTools();
      }
      if (!hasTool(toolName)) {
        return SyscallResult<McpCallOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'MCP_TOOL_NOT_FOUND',
            message:
                'Tool "$toolName" was not found on MCP server "${spec.name}".',
            recoverable: true,
          ),
        );
      }

      final result = await _transport.sendRequest(
        'tools/call',
        params: <String, dynamic>{
          'name': toolName,
          'arguments': arguments,
        },
        timeout: timeout,
        cancelToken: cancelToken,
      );

      final isError = (result['isError'] as bool?) ?? false;
      final rawContentList = <Map<String, dynamic>>[];
      final textParts = <String>[];

      final rawContent = result['content'];
      if (rawContent is List) {
        for (final item in rawContent) {
          if (item is Map) {
            final redactedBlock =
                redactor.redactJson(Map<String, dynamic>.from(item))
                    as Map<String, dynamic>;
            rawContentList.add(redactedBlock);
            final text = redactedBlock['text'];
            if (text is String && text.isNotEmpty) {
              textParts.add(text);
            } else if (redactedBlock.isNotEmpty) {
              textParts.add(jsonEncode(redactedBlock));
            }
          }
        }
      }

      final rawStructured = result['structuredContent'];
      final structured = rawStructured is Map
          ? redactor.redactJson(Map<String, dynamic>.from(rawStructured))
              as Map<String, dynamic>
          : null;

      final combinedText = textParts.isNotEmpty
          ? redactor.redactString(textParts.join('\n'))
          : (structured != null ? jsonEncode(structured) : '');

      return SyscallResult<McpCallOutcome>.success(
        McpCallOutcome(
          serverName: spec.name,
          toolName: toolName,
          isError: isError,
          contentText: combinedText,
          rawContent: rawContentList,
          structuredContent: structured,
        ),
      );
    } on McpTransportException catch (e) {
      if (e.reason == 'MCP_SESSION_EXPIRED') {
        _initialized = false;
      }
      return SyscallResult<McpCallOutcome>.failure(
        e.toSyscallError(redactor: redactor),
      );
    } catch (e) {
      return SyscallResult<McpCallOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_CALL_FAILED',
          message: redactor.redactString(
            'MCP call "${spec.name}:$toolName" failed: $e',
          ),
          recoverable: true,
        ),
      );
    }
  }

  Future<void> dispose() async {
    await _notifSub?.cancel();
    _notifSub = null;
    await _transport.close();
  }
}
