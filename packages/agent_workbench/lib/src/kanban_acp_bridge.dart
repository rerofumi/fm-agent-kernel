import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';

part 'kanban_acp_bridge_renewal.dart';

/// A queued `session/prompt` execution item in [KanbanAcpBridge]'s FIFO queue ([D-323] §4.3).
class KanbanQueuedRun {
  KanbanQueuedRun({
    required this.taskId,
    required this.prompt,
    this.model,
    this.reasoningEffort,
    this.executionMode = 'single',
    DateTime? queuedAt,
  }) : queuedAt = queuedAt ?? DateTime.now().toUtc();

  final String taskId;
  final String prompt;
  final String? model;
  final String? reasoningEffort;
  final String executionMode;
  final DateTime queuedAt;
  final Completer<Map<String, dynamic>> completer =
      Completer<Map<String, dynamic>>();

  Map<String, dynamic> toJson(int queuePosition) {
    return <String, dynamic>{
      'taskId': taskId,
      'prompt': prompt,
      'model': ?model,
      'reasoningEffort': ?reasoningEffort,
      'executionMode': executionMode,
      'queuedAt': queuedAt.toIso8601String(),
      'queuePosition': queuePosition,
    };
  }
}

/// Pending `session/request_permission` prompt awaiting user decision in the Kanban UI ([D-709]).
class KanbanPendingPermission {
  KanbanPendingPermission({
    required this.requestId,
    required this.sessionId,
    required this.toolCall,
    required this.options,
    this.taskId,
    this.personaId,
    this.contextId,
    this.daemonRequestId,
    this.toolCallId,
    this.approvalMeta,
  }) : completer = Completer<Map<String, dynamic>>();

  final String requestId;
  final String sessionId;
  final Map<String, dynamic> toolCall;
  final List<Map<String, dynamic>> options;
  final String? taskId;
  final String? personaId;
  final String? contextId;
  final String? daemonRequestId;
  final String? toolCallId;
  final Map<String, dynamic>? approvalMeta;
  final Completer<Map<String, dynamic>> completer;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'requestId': requestId,
      'sessionId': sessionId,
      if (taskId != null) 'taskId': taskId,
      if (personaId != null) 'personaId': personaId,
      if (contextId != null) 'contextId': contextId,
      'toolCall': toolCall,
      'options': options,
      'approvalMeta': ?approvalMeta,
    };
  }
}

/// Pure-wire ACP v1 `stdio` bridge connecting `acp_kanban_app` to `agent_os_daemon`
/// without importing any engine packages ([D-320], [D-322], [D-323], [D-916]).
class KanbanAcpBridge {
  KanbanAcpBridge._({
    required Process? daemonProcess,
    required WireJsonRpcPeer peer,
    required String cwd,
    required this.redactor,
    String? botHome,
    this.defaultModel,
    String permissionPolicy = 'interactive',
    this.mcpServers = const <WireMcpServerSpec>[],
    this.maxContextTokens,
    int? initialDaemonPid,
    void Function(String line)? onDaemonStderr,
  })  : _daemonProcess = daemonProcess,
        _peer = peer,
        _cwd = cwd,
        _botHome = botHome,
        _permissionPolicy = permissionPolicy,
        _daemonPidFromStatus = initialDaemonPid {
    _recordRecentWorkspace(cwd);
    _peer.onRequest = _handleIncomingRequest;
    _peer.onNotification = _handleIncomingNotification;
    if (daemonProcess != null) {
      _stderrSub = daemonProcess.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
        final safe = redactor.redactString(line);
        onDaemonStderr?.call(safe);
      });
      daemonProcess.exitCode.then((code) {
        if (!_unexpectedExitCompleter.isCompleted) {
          _unexpectedExitCompleter.complete(code);
        }
      });
    } else {
      _peer.done.then((_) {
        if (!_unexpectedExitCompleter.isCompleted) {
          _unexpectedExitCompleter.complete(0);
        }
      });
    }
  }

  /// Spawns `agent_os_daemon` via `Process.start(..., runInShell: false)` and attaches [WireJsonRpcPeer].
  static Future<KanbanAcpBridge> spawn({
    required String executable,
    required List<String> arguments,
    required String cwd,
    String? botHome,
    String? defaultModel,
    Map<String, String>? environment,
    WireSecretRedactor? redactor,
    String permissionPolicy = 'interactive',
    List<WireMcpServerSpec> mcpServers = const <WireMcpServerSpec>[],
    int? maxContextTokens,
    void Function(String line)? onDaemonStderr,
  }) async {
    final effectiveRedactor = redactor ?? WireSecretRedactor()
      ..registerFromEnvironment(Platform.environment);
    if (environment != null) {
      effectiveRedactor.registerFromEnvironment(environment);
    }
    for (final mcp in mcpServers) {
      for (final envVar in mcp.env) {
        effectiveRedactor.registerSecret(envVar.value);
      }
    }

    final proc = await Process.start(
      executable,
      arguments,
      workingDirectory: cwd,
      runInShell: false,
      environment: environment,
    );

    final peer = WireJsonRpcPeer(
      input: proc.stdout,
      output: proc.stdin,
      redactor: effectiveRedactor,
    );

    return KanbanAcpBridge._(
      daemonProcess: proc,
      peer: peer,
      cwd: cwd,
      botHome: botHome,
      defaultModel: defaultModel,
      redactor: effectiveRedactor,
      permissionPolicy: permissionPolicy,
      mcpServers: mcpServers,
      maxContextTokens: maxContextTokens,
      onDaemonStderr: onDaemonStderr,
    );
  }

  /// Constructs a Pure-Wire [KanbanAcpBridge] over an existing [WireJsonRpcPeer]
  /// (useful for deterministic in-memory unit/integration tests without spawning subprocesses).
  factory KanbanAcpBridge.fromPeer({
    required WireJsonRpcPeer peer,
    required String cwd,
    String? botHome,
    String? defaultModel,
    WireSecretRedactor? redactor,
    String permissionPolicy = 'interactive',
    List<WireMcpServerSpec> mcpServers = const <WireMcpServerSpec>[],
    int? maxContextTokens,
    int? daemonPid,
  }) {
    final effectiveRedactor = redactor ?? WireSecretRedactor();
    return KanbanAcpBridge._(
      daemonProcess: null,
      peer: peer,
      cwd: cwd,
      botHome: botHome,
      defaultModel: defaultModel,
      redactor: effectiveRedactor,
      permissionPolicy: permissionPolicy,
      mcpServers: mcpServers,
      maxContextTokens: maxContextTokens,
      initialDaemonPid: daemonPid,
    );
  }

  static final RegExp _mentionPattern = RegExp(
    r'^@([a-zA-Z0-9_-]{1,48})(?:\s+|$)(.*)$',
    dotAll: true,
  );

  final Process? _daemonProcess;
  final WireJsonRpcPeer _peer;
  String _cwd;
  String? _botHome;
  final List<String> _recentWorkspaces = <String>[];
  String _primaryContextId = 'chat:main';
  bool _isGroupChatActive = false;
  final String? defaultModel;
  final WireSecretRedactor redactor;
  String _permissionPolicy;
  final List<WireMcpServerSpec> mcpServers;
  final int? maxContextTokens;
  Map<String, dynamic>? _cachedRuntimeSettings;
  String? _primarySessionSelectedModel;
  String? _primaryModelResolutionLayer;

  StreamSubscription<String>? _stderrSub;
  final Completer<int> _unexpectedExitCompleter = Completer<int>();
  final StreamController<Map<String, dynamic>> _eventsController =
      StreamController<Map<String, dynamic>>.broadcast();

  String? _sessionId;
  String? _currentModel;
  List<Map<String, dynamic>> _availableModels = <Map<String, dynamic>>[];
  String _currentReasoningEffort = 'default';
  List<Map<String, dynamic>> _availableReasoningEfforts =
      <Map<String, dynamic>>[];
  String? _jjChangeId;
  String? _jjOpId;
  int _swappedDirtyPagesTotal = 0;
  int? _daemonPidFromStatus;
  String? _primaryRunPhase;
  bool _needsBootstrap = false;
  bool _supportsBoardRpc = true;
  bool _supportsStatusRpc = true;

  /// Multi-actor session map (`'personaId::contextId' -> sessionId`) ([D-916] §2.2).
  final Map<String, String> _sessionsByActorKey = <String, String>{};
  final Map<String, Map<String, String>> _actorBySessionId =
      <String, Map<String, String>>{};
  final Map<String, Completer<String>> _openingActorSessions =
      <String, Completer<String>>{};
  final Set<String> _knownPersonaIds = <String>{'default'};

  final Queue<KanbanQueuedRun> _queuedRuns = Queue<KanbanQueuedRun>();
  KanbanQueuedRun? _activeRun;
  bool _drainingQueue = false;
  bool _disposed = false;

  int _permSeq = 0;
  final Map<String, KanbanPendingPermission> _pendingPermissions =
      <String, KanbanPendingPermission>{};

  String get cwd => _cwd;
  String? get botHome => _botHome;
  String get permissionPolicy => _permissionPolicy;
  bool get autoApproveEnabled =>
      _permissionPolicy == 'allow_once' || _permissionPolicy == 'allow_always';
  List<String> get recentWorkspaces =>
      List<String>.unmodifiable(_recentWorkspaces);
  bool get activeGroupChat => _isGroupChatActive;
  String? get sessionId => _sessionId;
  String get currentReasoningEffort => _currentReasoningEffort;
  List<Map<String, dynamic>> get availableReasoningEfforts =>
      _availableReasoningEfforts;
  bool get isBotMode => _botHome != null && _botHome!.trim().isNotEmpty;
  int? get daemonPid => _daemonProcess?.pid ?? _daemonPidFromStatus;
  bool get needsBootstrap => _needsBootstrap;
  String? get primaryRunPhase => _primaryRunPhase;
  bool get isDisposed => _disposed;
  bool get hasActiveRun => _activeRun != null;
  int get queuedRunCount => _queuedRuns.length;

  /// Broadcast stream of UI-facing events
  /// (`session_update`, `board_event`, `team_event`, `growth_event`, `permission_requested`, `queue_changed`).
  Stream<Map<String, dynamic>> get events => _eventsController.stream;

  /// Completes if the child daemon process exits.
  Future<int> get daemonExitCode => _unexpectedExitCompleter.future;

  static String _actorKey(String personaId, String contextId) =>
      '$personaId::$contextId';

  void _recordRecentWorkspace(String workspacePath) {
    final trimmed = workspacePath.trim();
    if (trimmed.isEmpty) {
      return;
    }
    _recentWorkspaces.removeWhere((p) => p == trimmed);
    _recentWorkspaces.insert(0, trimmed);
    if (_recentWorkspaces.length > 12) {
      _recentWorkspaces.removeRange(12, _recentWorkspaces.length);
    }
  }

  Future<void> _reopenPrimarySessionAfterModeSwitch() async {
    final nextPrimaryContext =
        isBotMode ? 'chat:direct:default' : 'chat:direct:mode_a';
    final meta = <String, dynamic>{
      if (maxContextTokens != null)
        'fm_agent_os/maxContextTokens': maxContextTokens,
      if (isBotMode) ...<String, dynamic>{
        'fm_agent_os/agentHomeDir': _botHome,
        'fm_agent_os/personaId': 'default',
        'fm_agent_os/contextId': nextPrimaryContext,
        'fm_agent_os/resume': true,
      },
    };
    final rawSession = await _peer.sendRequest('session/new', <String, dynamic>{
      'cwd': _cwd,
      'mcpServers': mcpServers.map((s) => s.toWireJson()).toList(growable: false),
      if (meta.isNotEmpty) '_meta': meta,
    });
    String? newSid;
    if (rawSession is Map) {
      final sessionMap = Map<String, dynamic>.from(rawSession);
      newSid = sessionMap['sessionId'] as String?;
      _applyConfigOptions(sessionMap['configOptions']);
      final rawMeta = sessionMap['_meta'];
      if (rawMeta is Map) {
        final phase = rawMeta['fm_agent_os/runPhase'];
        if (phase is String && phase.isNotEmpty) {
          _primaryRunPhase = phase;
          _needsBootstrap = phase == 'bootstrap';
        }
      }
    }
    if (newSid != null && newSid.isNotEmpty) {
      _sessionId = newSid;
      _primaryContextId = nextPrimaryContext;
      if (isBotMode) {
        _sessionsByActorKey[_actorKey('default', _primaryContextId)] = newSid;
        _actorBySessionId[newSid] = <String, String>{
          'personaId': 'default',
          'contextId': _primaryContextId,
          'runPhase': _primaryRunPhase ?? (_needsBootstrap ? 'bootstrap' : 'task'),
        };
      } else {
        _primaryRunPhase = 'task';
        _needsBootstrap = false;
        _actorBySessionId[newSid] = <String, String>{
          'personaId': 'mode_a',
          'contextId': 'chat:direct:mode_a',
          'runPhase': 'task',
        };
      }
    }
  }

  /// Performs ACP `initialize` and `session/new` handshake ([D-916] §2.1).
  Future<void> connect() async {
    await _peer.sendRequest('initialize', <String, dynamic>{
      'protocolVersion': 1,
      'clientInfo': <String, dynamic>{
        'name': 'acp_kanban_app',
        'version': '0.2.0',
      },
      'capabilities': <String, dynamic>{
        'fs': <String, dynamic>{'readTextFile': true, 'writeTextFile': true},
      },
    });

    final meta = <String, dynamic>{
      if (maxContextTokens != null)
        'fm_agent_os/maxContextTokens': maxContextTokens,
      if (isBotMode) ...<String, dynamic>{
        'fm_agent_os/agentHomeDir': botHome,
        'fm_agent_os/personaId': 'default',
        'fm_agent_os/contextId': 'chat:main',
        'fm_agent_os/resume': true,
      },
    };

    final rawSession = await _peer.sendRequest('session/new', <String, dynamic>{
      'cwd': cwd,
      'mcpServers': mcpServers.map((s) => s.toWireJson()).toList(growable: false),
      if (meta.isNotEmpty) '_meta': meta,
    });

    if (rawSession is Map) {
      final sessionMap = Map<String, dynamic>.from(rawSession);
      _sessionId = sessionMap['sessionId'] as String?;
      _applyConfigOptions(sessionMap['configOptions']);
      final rawMeta = sessionMap['_meta'];
      if (rawMeta is Map) {
        final phase = rawMeta['fm_agent_os/runPhase'];
        if (phase is String && phase.isNotEmpty) {
          _primaryRunPhase = phase;
          _needsBootstrap = phase == 'bootstrap';
        }
      }
    }

    if (_sessionId == null || _sessionId!.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.internalError,
        'Daemon session/new did not return a valid sessionId.',
      );
    }

    if (isBotMode) {
      _sessionsByActorKey[_actorKey('default', 'chat:main')] = _sessionId!;
      _actorBySessionId[_sessionId!] = <String, String>{
        'personaId': 'default',
        'contextId': 'chat:main',
        'runPhase': _primaryRunPhase ?? 'task',
      };
    } else {
      _actorBySessionId[_sessionId!] = <String, String>{
        'personaId': 'mode_a',
        'contextId': 'session:${_sessionId!}',
        'runPhase': 'task',
      };
    }
  }

  /// Lazily opens or retrieves a dedicated `(personaId, contextId)` session ([D-916] §2.2).
  Future<String> ensureActorSession({
    required String personaId,
    String contextId = 'chat:main',
  }) async {
    if (!isBotMode) {
      return _requireSessionId();
    }
    final normalizedPersona = personaId.trim().isEmpty ? 'default' : personaId.trim();
    final normalizedContext =
        contextId.trim().isEmpty ? 'chat:main' : contextId.trim();
    final key = _actorKey(normalizedPersona, normalizedContext);

    final existing = _sessionsByActorKey[key];
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final inFlight = _openingActorSessions[key];
    if (inFlight != null) {
      return inFlight.future;
    }

    final completer = Completer<String>();
    _openingActorSessions[key] = completer;
    try {
      final rawSession = await _peer.sendRequest(
        'session/new',
        <String, dynamic>{
          'cwd': cwd,
          'mcpServers': mcpServers.map((s) => s.toWireJson()).toList(growable: false),
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHome,
            'fm_agent_os/personaId': normalizedPersona,
            'fm_agent_os/contextId': normalizedContext,
            'fm_agent_os/resume': true,
            if (maxContextTokens != null)
              'fm_agent_os/maxContextTokens': maxContextTokens,
          },
        },
      );
      String? newSid;
      String runPhase = 'task';
      if (rawSession is Map) {
        final sessionMap = Map<String, dynamic>.from(rawSession);
        newSid = sessionMap['sessionId'] as String?;
        final rawMeta = sessionMap['_meta'];
        if (rawMeta is Map && rawMeta['fm_agent_os/runPhase'] is String) {
          runPhase = rawMeta['fm_agent_os/runPhase'] as String;
        }
      }
      if (newSid == null || newSid.isEmpty) {
        throw const WireJsonRpcException(
          WireJsonRpcErrorCodes.internalError,
          'Daemon session/new did not return a valid sessionId for actor session.',
        );
      }
      _sessionsByActorKey[key] = newSid;
      _actorBySessionId[newSid] = <String, String>{
        'personaId': normalizedPersona,
        'contextId': normalizedContext,
        'runPhase': runPhase,
      };
      if (!completer.isCompleted) {
        completer.complete(newSid);
      }
      return newSid;
    } catch (e, st) {
      if (!completer.isCompleted) {
        completer.completeError(e, st);
      }
      rethrow;
    } finally {
      _openingActorSessions.remove(key);
    }
  }

  /// Sends a high-priority chat prompt WITHOUT going through [_queuedRuns],
  /// guaranteeing real-time chat is never blocked by background card execution ([D-916] §2.2).
  Future<Map<String, dynamic>> sendChatPrompt({
    required String message,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    String? targetPersonaId,
    String contextId = 'chat:main',
    String? modelOverride,
    String? reasoningEffortOverride,
  }) async {
    _requireSessionId();
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty && images.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Chat message must not be empty.',
      );
    }

    final normalizedEffort = _validateOptionalReasoningEffort(
      reasoningEffortOverride,
    );

    final rawContextId = contextId.trim();
    final isDirectContext = rawContextId.startsWith('chat:direct:');
    final explicitTarget = targetPersonaId?.trim();
    final hasExplicitTarget = explicitTarget != null && explicitTarget.isNotEmpty;

    String resolvedPersonaId = isBotMode ? 'default' : 'mode_a';
    String effectiveContextId;
    var pinSinglePersonaTarget = false;

    if (isBotMode) {
      if (hasExplicitTarget || isDirectContext) {
        pinSinglePersonaTarget = true;
        if (hasExplicitTarget) {
          resolvedPersonaId = explicitTarget;
        } else {
          final fromContext = rawContextId.substring('chat:direct:'.length).trim();
          resolvedPersonaId = fromContext.isEmpty ? 'default' : fromContext;
        }
        effectiveContextId = _needsBootstrap
            ? 'chat:direct:default'
            : 'chat:direct:$resolvedPersonaId';
      } else {
        effectiveContextId = rawContextId.isEmpty ? 'chat:main' : rawContextId;
        final mentionMatch = _mentionPattern.firstMatch(trimmedMessage);
        if (mentionMatch != null) {
          final candidate = mentionMatch.group(1)!;
          if (_knownPersonaIds.length <= 1) {
            try {
              await listPersonas();
            } catch (_) {
              // Best-effort refresh for mention resolution.
            }
          }
          if (_knownPersonaIds.contains(candidate)) {
            resolvedPersonaId = candidate;
          }
        }
      }
    } else {
      resolvedPersonaId = 'mode_a';
      effectiveContextId = 'chat:direct:mode_a';
    }

    final chatSid = isBotMode
        ? await ensureActorSession(
            personaId: resolvedPersonaId,
            contextId: effectiveContextId,
          )
        : _requireSessionId();

    final meta = <String, dynamic>{
      'fm_agent_os/priority': 'high',
      if (isBotMode) ...<String, dynamic>{
        'fm_agent_os/agentHomeDir': _botHome,
        'fm_agent_os/personaId': resolvedPersonaId,
        'fm_agent_os/contextId': effectiveContextId,
        if (pinSinglePersonaTarget)
          'fm_agent_os/targetPersonaId': resolvedPersonaId,
      } else ...<String, dynamic>{
        'fm_agent_os/contextId': effectiveContextId,
      },
      if (modelOverride != null && modelOverride.trim().isNotEmpty)
        'fm_agent_os/modelOverride': modelOverride.trim(),
      'fm_agent_os/reasoningEffortOverride': ?normalizedEffort,
    };

    final raw = await _peer.sendRequest(
      'session/prompt',
      <String, dynamic>{
        'sessionId': chatSid,
        'prompt': <Map<String, dynamic>>[
          if (trimmedMessage.isNotEmpty)
            <String, dynamic>{'type': 'text', 'text': trimmedMessage},
          for (final img in images)
            <String, dynamic>{
              'type': 'image',
              'mimeType': img['mimeType'] as String,
              'data': img['data'] as String,
            },
        ],
        '_meta': meta,
      },
    );

    final resultMap = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};

    if (isBotMode && _needsBootstrap) {
      try {
        await listPersonas();
      } catch (_) {}
    }

    final actor = _actorBySessionId[chatSid];
    final runPhase =
        (actor?['runPhase']) ?? (_needsBootstrap ? 'bootstrap' : 'task');

    return <String, dynamic>{
      'ok': true,
      'sessionId': chatSid,
      'personaId': resolvedPersonaId,
      'contextId': effectiveContextId,
      'runPhase': runPhase,
      'needsBootstrap': _needsBootstrap,
      'turnSummary': resultMap,
      if (resultMap['stopReason'] != null)
        'stopReason': resultMap['stopReason'],
    };
  }

  /// Cancels an active chat prompt on the target actor session.
  Future<Map<String, dynamic>> cancelChatPrompt({
    String? personaId,
    String contextId = 'chat:main',
  }) async {
    final normalizedPersona =
        (personaId != null && personaId.trim().isNotEmpty)
            ? personaId.trim()
            : (isBotMode ? 'default' : 'mode_a');
    final normalizedContext =
        contextId.trim().isEmpty ? 'chat:main' : contextId.trim();
    final targetSid = isBotMode
        ? (_sessionsByActorKey[_actorKey(normalizedPersona, normalizedContext)] ??
            _requireSessionId())
        : _requireSessionId();

    _peer.sendNotification('session/cancel', <String, dynamic>{
      'sessionId': targetSid,
    });

    return <String, dynamic>{
      'ok': true,
      'cancelled': true,
      'sessionId': targetSid,
      'personaId': normalizedPersona,
      'contextId': normalizedContext,
    };
  }

  /// Fetches persona inventory and bootstrap status via `_fm_agent_os/persona_list` ([D-912], [D-1514]).
  Future<Map<String, dynamic>> listPersonas() async {
    final sid = _requireSessionId();
    try {
      final raw = await _peer.sendRequest(
        '_fm_agent_os/persona_list',
        <String, dynamic>{
          'sessionId': sid,
          if (isBotMode) 'agentHomeDir': botHome,
          'cwd': cwd,
        },
      );
      if (raw is Map) {
        final result = Map<String, dynamic>.from(raw);
        if (result['needsBootstrap'] is bool) {
          _needsBootstrap = result['needsBootstrap'] as bool;
          if (!_needsBootstrap && _primaryRunPhase == 'bootstrap') {
            _primaryRunPhase = 'task';
          }
        }
        if (result['personas'] is List) {
          _knownPersonaIds
            ..clear()
            ..add('default');
          for (final item in result['personas'] as List) {
            if (item is Map && item['personaId'] is String) {
              _knownPersonaIds.add(item['personaId'] as String);
            }
          }
        }
        return result;
      }
      return <String, dynamic>{
        'botMode': isBotMode,
        'needsBootstrap': _needsBootstrap,
        'personas': const <Map<String, dynamic>>[],
      };
    } on WireJsonRpcException catch (e) {
      if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
        return <String, dynamic>{
          'botMode': false,
          'needsBootstrap': false,
          'personas': const <Map<String, dynamic>>[],
        };
      }
      rethrow;
    }
  }

  /// Fetches detailed files, manifest, skills, and proposals via `_fm_agent_os/persona_inspect` ([D-912]).
  Future<Map<String, dynamic>> inspectPersona({
    required String personaId,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/persona_inspect',
      <String, dynamic>{
        'sessionId': sid,
        'personaId': personaId,
        if (isBotMode) 'agentHomeDir': botHome,
        'cwd': cwd,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'personaId': personaId};
  }

  /// Reloads persona context & skills via `_fm_agent_os/context_reload` ([D-917]).
  Future<Map<String, dynamic>> reloadPersonaContext({
    String? personaId,
    String contextId = 'chat:main',
  }) async {
    final normalizedPersona =
        (personaId != null && personaId.trim().isNotEmpty)
            ? personaId.trim()
            : 'default';
    final normalizedContext =
        contextId.trim().isEmpty ? 'chat:main' : contextId.trim();
    final targetSid = isBotMode
        ? (_sessionsByActorKey[_actorKey(normalizedPersona, normalizedContext)] ??
            _requireSessionId())
        : _requireSessionId();

    final raw = await _peer.sendRequest(
      '_fm_agent_os/context_reload',
      <String, dynamic>{
        'sessionId': targetSid,
        if (personaId != null && personaId.trim().isNotEmpty)
          'personaId': normalizedPersona,
        if (isBotMode) 'agentHomeDir': botHome,
      },
    );
    _emitEvent(<String, dynamic>{
      'type': 'persona_reloaded',
      'personaId': normalizedPersona,
      'contextId': normalizedContext,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Creates a persistent board card via `_fm_agent_os/board_create`
  /// with transparent `-32601` fallback to `_fm_agent_os/stack_create` ([D-916] §2.3).
  Future<Map<String, dynamic>> createBoardCard({
    String? cardId,
    required String title,
    String? description,
    String? acceptanceCriteria,
    String? assigneePersonaId,
    String? reviewerPersonaId,
    String? targetWorkspaceDir,
    String? parentTaskId,
    List<String>? dependsOnCardIds,
    String? assignedModel,
    String? assignedReasoningEffort,
    bool autoStart = false,
    int? maxReworks,
    int? maxReplans,
    Map<String, dynamic>? budget,
    int? sortOrder,
    String? position,
    String? originChatContextId,
    String? originPersonaId,
  }) async {
    final sid = _requireSessionId();
    final normalizedEffort = _validateOptionalReasoningEffort(
      assignedReasoningEffort,
    );
    final normalizedDeps = dependsOnCardIds
        ?.map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (!_supportsBoardRpc) {
      return createCard(
        taskId: cardId,
        title: title,
        description: description,
        parentTaskId: parentTaskId,
        model: assignedModel,
        reasoningEffort: normalizedEffort,
        autoStart: autoStart,
      );
    }

    try {
      final raw = await _peer.sendRequest(
        '_fm_agent_os/board_create',
        <String, dynamic>{
          'sessionId': sid,
          if (isBotMode) 'agentHomeDir': botHome,
          'cwd': cwd,
          if (cardId != null && cardId.trim().isNotEmpty)
            'cardId': cardId.trim(),
          'title': title,
          'description': description ?? title,
          'acceptanceCriteria':
              (acceptanceCriteria != null && acceptanceCriteria.trim().isNotEmpty)
                  ? acceptanceCriteria.trim()
                  : (description != null && description.trim().isNotEmpty
                      ? description.trim()
                      : title),
          if (assigneePersonaId != null && assigneePersonaId.trim().isNotEmpty)
            'assigneePersonaId': assigneePersonaId.trim(),
          if (reviewerPersonaId != null && reviewerPersonaId.trim().isNotEmpty)
            'reviewerPersonaId': reviewerPersonaId.trim(),
          if (targetWorkspaceDir != null && targetWorkspaceDir.trim().isNotEmpty)
            'targetWorkspaceDir': targetWorkspaceDir.trim(),
          if (parentTaskId != null && parentTaskId.trim().isNotEmpty)
            'parentTaskId': parentTaskId.trim(),
          'dependsOnCardIds': ?normalizedDeps,
          if (assignedModel != null && assignedModel.trim().isNotEmpty)
            'assignedModel': assignedModel.trim(),
          'assignedReasoningEffort': ?normalizedEffort,
          'autoStart': autoStart,
          'maxReworks': ?maxReworks,
          'maxReplans': ?maxReplans,
          'budget': ?budget,
          'sortOrder': ?sortOrder,
          if (position != null && position.trim().isNotEmpty)
            'position': position.trim(),
          if (originChatContextId != null &&
              originChatContextId.trim().isNotEmpty)
            'originChatContextId': originChatContextId.trim(),
          if (originPersonaId != null && originPersonaId.trim().isNotEmpty)
            'originPersonaId': originPersonaId.trim(),
        },
      );
      final result = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{'card': raw};
      if (result['card'] is Map) {
        final normalized = _normalizeCard(
          Map<String, dynamic>.from(result['card'] as Map),
        );
        result['card'] = normalized;
        result.putIfAbsent('task', () => normalized);
      }
      final createdId = (result['card'] is Map
              ? ((result['card'] as Map)['cardId'] as String?)
              : null) ??
          cardId ??
          '';
      _emitEvent(<String, dynamic>{
        'type': 'card_created',
        'taskId': createdId,
        'cardId': createdId,
      });
      return result;
    } on WireJsonRpcException catch (e) {
      if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
        _supportsBoardRpc = false;
        return createCard(
          taskId: cardId,
          title: title,
          description: description,
          parentTaskId: parentTaskId,
          model: assignedModel,
          reasoningEffort: normalizedEffort,
          autoStart: autoStart,
        );
      }
      rethrow;
    }
  }

  /// Transitions a card state via `_fm_agent_os/board_transition` ([D-912]).
  Future<Map<String, dynamic>> transitionBoardCard({
    required String cardId,
    required String toState,
    String? comment,
    String actorType = 'human',
    String? actorPersonaId,
    String? originChatContextId,
    String? originPersonaId,
    bool? dispatchNextReady,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_transition',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': botHome,
        'cwd': cwd,
        'cardId': cardId,
        'toState': toState,
        'comment': ?comment,
        'actorType': actorType,
        if (actorPersonaId != null && actorPersonaId.trim().isNotEmpty)
          'actorPersonaId': actorPersonaId.trim(),
        if (originChatContextId != null &&
            originChatContextId.trim().isNotEmpty)
          'originChatContextId': originChatContextId.trim(),
        if (originPersonaId != null && originPersonaId.trim().isNotEmpty)
          'originPersonaId': originPersonaId.trim(),
        'dispatchNextReady': ?dispatchNextReady,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] =
          _normalizeCard(Map<String, dynamic>.from(result['card'] as Map));
    }
    return result;
  }

  /// Answers a `needs_input` card prompt and resumes its session via `_fm_agent_os/board_answer_input` ([D-912], [D-1514]).
  Future<Map<String, dynamic>> answerBoardInput({
    required String cardId,
    String answerText = '',
    String? selectedOption,
    Map<String, dynamic>? updatedBudget,
    bool continueRun = false,
    bool wait = false,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_answer_input',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': botHome,
        'cwd': cwd,
        'cardId': cardId,
        'answerText': answerText,
        if (selectedOption != null && selectedOption.trim().isNotEmpty)
          'selectedOption': selectedOption.trim(),
        'updatedBudget': ?updatedBudget,
        'continueRun': continueRun,
        'wait': wait,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] =
          _normalizeCard(Map<String, dynamic>.from(result['card'] as Map));
    }
    return result;
  }

  /// Fetches Growth Timeline commits, conflict-pending jobs, and shared skill proposals ([D-913]).
  Future<Map<String, dynamic>> getGrowthTimeline() async {
    final sid = _requireSessionId();
    try {
      final raw = await _peer.sendRequest(
        '_fm_agent_os/growth_timeline',
        <String, dynamic>{
          'sessionId': sid,
          if (isBotMode) 'agentHomeDir': botHome,
        },
      );
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{
              'commits': const <Map<String, dynamic>>[],
              'conflictPendingJobs': const <Map<String, dynamic>>[],
              'sharedSkillProposals': const <Map<String, dynamic>>[],
            };
    } on WireJsonRpcException catch (e) {
      if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
        return <String, dynamic>{
          'commits': const <Map<String, dynamic>>[],
          'conflictPendingJobs': const <Map<String, dynamic>>[],
          'sharedSkillProposals': const <Map<String, dynamic>>[],
        };
      }
      rethrow;
    }
  }

  /// Reverts a `[growth:*]` commit or discards a `conflict_pending` job via `_fm_agent_os/growth_revert` ([D-913]).
  Future<Map<String, dynamic>> revertGrowth({
    String? changeId,
    String? jobId,
    String? reason,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/growth_revert',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': botHome,
        if (changeId != null && changeId.trim().isNotEmpty)
          'changeId': changeId.trim(),
        if (jobId != null && jobId.trim().isNotEmpty) 'jobId': jobId.trim(),
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Promotes a `verified` / `core` personal skill to `shared/skills/` via `_fm_agent_os/skill_promote_shared` ([D-913]).
  Future<Map<String, dynamic>> promoteSharedSkill({
    required String personaId,
    required String skillName,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/skill_promote_shared',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': botHome,
        'personaId': personaId,
        'skillName': skillName,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Fetches current workbench state while preserving the exact legacy `'type': 'snapshot'`
  /// and `'session': {...}` nested structure ([D-916] §2.3).
  Future<Map<String, dynamic>> getState() async {
    final sid = _requireSessionId();
    List<Map<String, dynamic>> cards = <Map<String, dynamic>>[];
    List<Map<String, dynamic>> processes = <Map<String, dynamic>>[];
    String? boardMode;
    Map<String, dynamic>? boardStatus;
    int? integratingCardCount;

    // 1. Cards: try `_fm_agent_os/board_list` first; transparently fall back to `stack_list` on -32601.
    var loadedFromBoard = false;
    if (_supportsBoardRpc) {
      try {
        final rawBoard = await _peer.sendRequest(
          '_fm_agent_os/board_list',
          <String, dynamic>{
            'sessionId': sid,
            if (isBotMode) 'agentHomeDir': botHome,
            'cwd': cwd,
          },
        );
        if (rawBoard is Map && rawBoard['cards'] is List) {
          cards = (rawBoard['cards'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => _normalizeCard(Map<String, dynamic>.from(e)))
              .toList(growable: false);
          if (rawBoard['mode'] is String) {
            boardMode = rawBoard['mode'] as String;
          }
          if (rawBoard['integratingCardCount'] is num) {
            integratingCardCount =
                (rawBoard['integratingCardCount'] as num).toInt();
          }
          if (rawBoard['isIdle'] is bool ||
              rawBoard['activeCardRuns'] is num ||
              integratingCardCount != null) {
            boardStatus = <String, dynamic>{
              if (rawBoard['isIdle'] is bool) 'isIdle': rawBoard['isIdle'],
              if (rawBoard['activeCardRuns'] is num)
                'activeCardRuns': (rawBoard['activeCardRuns'] as num).toInt(),
              'integratingCardCount': ?integratingCardCount,
            };
          }
          loadedFromBoard = true;
        }
      } on WireJsonRpcException catch (e) {
        if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
          _supportsBoardRpc = false;
        } else {
          rethrow;
        }
      }
    }

    if (!loadedFromBoard) {
      try {
        final rawStack = await _peer.sendRequest(
          '_fm_agent_os/stack_list',
          <String, dynamic>{'sessionId': sid},
        );
        if (rawStack is Map && rawStack['tasks'] is List) {
          cards = (rawStack['tasks'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => _normalizeCard(Map<String, dynamic>.from(e)))
              .toList(growable: false);
        } else if (rawStack is List) {
          cards = rawStack
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => _normalizeCard(Map<String, dynamic>.from(e)))
              .toList(growable: false);
        }
      } on WireJsonRpcException catch (e) {
        if (e.code != WireJsonRpcErrorCodes.methodNotFound) {
          rethrow;
        }
      }
    }

    // 2. Processes & JJ lead metadata
    try {
      final rawProcs = await _peer.sendRequest(
        '_fm_agent_os/processes',
        <String, dynamic>{'sessionId': sid},
      );
      if (rawProcs is Map) {
        if (rawProcs['lead'] is Map) {
          final lead = Map<String, dynamic>.from(rawProcs['lead'] as Map);
          _jjChangeId = (lead['jjChangeId'] as String?) ?? _jjChangeId;
          _jjOpId = (lead['jjOpId'] as String?) ?? _jjOpId;
        }
        if (rawProcs['processes'] is List) {
          processes = (rawProcs['processes'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false);
        }
      }
    } on WireJsonRpcException catch (e) {
      if (e.code != WireJsonRpcErrorCodes.methodNotFound) {
        rethrow;
      }
    }

    // 3. Optional daemon status (`daemonPid` and `board` idle anchor, TA-P4-02 / TA-P4-05)
    if (_supportsStatusRpc) {
      try {
        final rawStatus = await _peer.sendRequest(
          '_fm_agent_os/status',
          <String, dynamic>{'sessionId': sid},
        );
        if (rawStatus is Map) {
          final rawPid = rawStatus['daemonPid'];
          if (rawPid is num) {
            _daemonPidFromStatus = rawPid.toInt();
          }
          if (rawStatus['board'] is Map) {
            final fromStatus = Map<String, dynamic>.from(
              rawStatus['board'] as Map,
            );
            if (!fromStatus.containsKey('integratingCardCount') &&
                integratingCardCount != null) {
              fromStatus['integratingCardCount'] = integratingCardCount;
            }
            boardStatus = fromStatus;
          }
          if (rawStatus['runtimeSettings'] is Map) {
            _cachedRuntimeSettings = Map<String, dynamic>.from(
              rawStatus['runtimeSettings'] as Map,
            );
          }
          if (rawStatus['primarySessionModel'] is Map) {
            final pm = Map<String, dynamic>.from(
              rawStatus['primarySessionModel'] as Map,
            );
            if (pm['effectiveModel'] is String &&
                (pm['effectiveModel'] as String).isNotEmpty) {
              _currentModel = pm['effectiveModel'] as String;
            }
            if (pm.containsKey('sessionSelectedModel')) {
              final sel = pm['sessionSelectedModel'];
              _primarySessionSelectedModel =
                  (sel is String && sel.isNotEmpty) ? sel : null;
            }
            if (pm['selectedLayer'] is String &&
                (pm['selectedLayer'] as String).isNotEmpty) {
              _primaryModelResolutionLayer = pm['selectedLayer'] as String;
            }
          }
        }
      } on WireJsonRpcException catch (e) {
        if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
          _supportsStatusRpc = false;
        }
      }
    }

    // 4. Bot mode persona & growth summary
    List<Map<String, dynamic>> personas = const <Map<String, dynamic>>[];
    Map<String, dynamic>? growthSummary;
    if (isBotMode) {
      try {
        final pRes = await listPersonas();
        if (pRes['personas'] is List) {
          personas = (pRes['personas'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false);
        }
      } catch (_) {}

      try {
        final gRes = await getGrowthTimeline();
        final commits =
            gRes['commits'] is List ? (gRes['commits'] as List).length : 0;
        final conflicts = gRes['conflictPendingJobs'] is List
            ? (gRes['conflictPendingJobs'] as List).length
            : 0;
        final proposals = gRes['sharedSkillProposals'] is List
            ? (gRes['sharedSkillProposals'] as List)
                .whereType<Map<dynamic, dynamic>>()
                .where((p) => (p['status'] ?? 'proposed') == 'proposed')
                .length
            : 0;
        growthSummary = <String, dynamic>{
          'commitCount': commits,
          'conflictPendingCount': conflicts,
          'pendingProposalCount': proposals,
        };
      } catch (_) {}
    }

    final queuedMap = <String, int>{};
    var pos = 1;
    for (final item in _queuedRuns) {
      queuedMap[item.taskId] = pos++;
    }

    final enrichedCards = cards.map((c) {
      final taskId = (c['taskId'] as String?) ?? (c['cardId'] as String?) ?? '';
      final qPos = queuedMap[taskId];
      if (qPos != null) {
        return <String, dynamic>{
          ...c,
          'queued': true,
          'queuePosition': qPos,
        };
      }
      return c;
    }).toList(growable: false);

    return <String, dynamic>{
      'type': 'snapshot',
      'session': <String, dynamic>{
        'sessionId': sid,
        'cwd': cwd,
        'currentModel': _currentModel,
        'sessionSelectedModel': _primarySessionSelectedModel,
        'modelResolutionLayer': _primaryModelResolutionLayer,
        'availableModels': _availableModels,
        'currentReasoningEffort': _currentReasoningEffort,
        'availableReasoningEfforts': _availableReasoningEfforts,
        'jjChangeId': _jjChangeId,
        'jjOpId': _jjOpId,
        'swappedDirtyPagesTotal': _swappedDirtyPagesTotal,
        'activeTaskId': _activeRun?.taskId,
      },
      'cards': enrichedCards,
      'processes': processes,
      'queuedRuns': _queuedRuns
          .toList(growable: false)
          .asMap()
          .entries
          .map((e) => e.value.toJson(e.key + 1))
          .toList(growable: false),
      'pendingPermissions': _pendingPermissions.values
          .map((p) => p.toJson())
          .toList(growable: false),
      'daemonPid': daemonPid,
      'mode': boardMode ?? (isBotMode ? 'bot' : 'mode_a'),
      'botMode': isBotMode,
      'botHome': botHome,
      'needsBootstrap': _needsBootstrap,
      'personas': personas,
      'growthSummary': ?growthSummary,
      'boardStatus': ?boardStatus,
      if (integratingCardCount != null)
        'integratingCardCount': integratingCardCount
      else if (boardStatus != null && boardStatus['integratingCardCount'] is num)
        'integratingCardCount':
            (boardStatus['integratingCardCount'] as num).toInt(),
      'recentWorkspaces': List<String>.unmodifiable(_recentWorkspaces),
      'activeGroupChat': _isGroupChatActive,
      'permissionPolicy': _permissionPolicy,
      'autoApprove': autoApproveEnabled,
      'runtimeSettings': _cachedRuntimeSettings ?? _defaultRuntimeSettings(),
    };
  }

  static Map<String, dynamic> _defaultRuntimeSettings() {
    return const <String, dynamic>{
      'chatMaxStepsPerTurn': 64,
      'kanbanMaxStepsPerTurn': 200,
      'minAllowedStepsPerTurn': 1,
      'maxAllowedStepsPerTurn': 1000,
      'explicitMaxSyscallsPerTurn': null,
      'cliExplicitModel': null,
      'startupFallbackModel': null,
      'defaultModelId': 'local-ollama/gemma4:12b',
    };
  }

  /// Creates a Kanban card via `_fm_agent_os/stack_create` (Mode A) or `_fm_agent_os/board_create`
  /// (Bot mode, with `-32601` fallback) and optionally enqueues execution ([D-916], [D-917]).
  Future<Map<String, dynamic>> createCard({
    String? taskId,
    required String title,
    String? description,
    String? parentTaskId,
    String? baseChangeId,
    String? model,
    String? reasoningEffort,
    String executionMode = 'single',
    bool autoStart = false,
    String? prompt,
  }) async {
    final normalizedEffort = _validateOptionalReasoningEffort(reasoningEffort);
    if (isBotMode && _supportsBoardRpc) {
      return createBoardCard(
        cardId: taskId,
        title: title,
        description: description ?? prompt ?? title,
        acceptanceCriteria: description ?? prompt ?? title,
        parentTaskId: parentTaskId,
        assignedModel: model,
        assignedReasoningEffort: normalizedEffort,
        autoStart: autoStart,
      );
    }

    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/stack_create',
      <String, dynamic>{
        'sessionId': sid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
        'title': title,
        'description': ?description,
        if (parentTaskId != null && parentTaskId.isNotEmpty)
          'parentTaskId': parentTaskId,
        if (baseChangeId != null && baseChangeId.isNotEmpty)
          'baseChangeId': baseChangeId,
        if (model != null && model.isNotEmpty) 'model': model,
        'reasoningEffort': ?normalizedEffort,
      },
    );

    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'task': raw};
    final createdTask = result['task'] is Map
        ? Map<String, dynamic>.from(result['task'] as Map)
        : result;
    final createdId = (createdTask['taskId'] as String?) ?? taskId ?? '';

    if (autoStart && createdId.isNotEmpty) {
      final runFuture = enqueueRun(
        taskId: createdId,
        prompt: (prompt != null && prompt.trim().isNotEmpty)
            ? prompt.trim()
            : (description != null && description.trim().isNotEmpty
                ? description.trim()
                : title),
        model: model,
        reasoningEffort: normalizedEffort,
        executionMode: executionMode,
      );
      unawaited(runFuture.catchError((_) => <String, dynamic>{}));
    }

    _emitEvent(<String, dynamic>{'type': 'card_created', 'taskId': createdId});
    return result;
  }

  /// Enqueues a card prompt into the FIFO queue so concurrent `session/prompt` (-32000)
  /// is never sent to the daemon in Mode A ([D-323] §4.3).
  Future<Map<String, dynamic>> enqueueRun({
    required String taskId,
    String? prompt,
    String? model,
    String? reasoningEffort,
    String executionMode = 'single',
  }) {
    _requireSessionId();
    final normalizedEffort = _validateOptionalReasoningEffort(reasoningEffort);
    if (_disposed) {
      return Future<Map<String, dynamic>>.error(
        const WireJsonRpcPeerClosedException(),
      );
    }

    final item = KanbanQueuedRun(
      taskId: taskId,
      prompt: (prompt != null && prompt.trim().isNotEmpty)
          ? prompt.trim()
          : 'Execute task $taskId',
      model: model,
      reasoningEffort: normalizedEffort,
      executionMode: executionMode,
    );
    _queuedRuns.addLast(item);
    _emitEvent(<String, dynamic>{
      'type': 'queue_changed',
      'taskId': taskId,
      'queuedCount': _queuedRuns.length,
    });
    _drainQueue();
    return item.completer.future;
  }

  void _drainQueue() {
    if (_drainingQueue || _disposed) {
      return;
    }
    _drainingQueue = true;
    unawaited(_drainLoop());
  }

  Future<void> _drainLoop() async {
    try {
      while (!_disposed && _activeRun == null && _queuedRuns.isNotEmpty) {
        final next = _queuedRuns.removeFirst();
        _activeRun = next;
        _emitEvent(<String, dynamic>{
          'type': 'run_started',
          'taskId': next.taskId,
        });

        try {
          final meta = <String, dynamic>{
            'fm_agent_os/taskId': next.taskId,
            'fm_agent_os/executionMode': next.executionMode,
            if (next.model != null && next.model!.isNotEmpty)
              'fm_agent_os/modelOverride': next.model,
            if (next.reasoningEffort != null && next.reasoningEffort!.isNotEmpty)
              'fm_agent_os/reasoningEffortOverride': next.reasoningEffort,
          };
          final raw = await _peer.sendRequest(
            'session/prompt',
            <String, dynamic>{
              'sessionId': _requireSessionId(),
              'prompt': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': next.prompt},
              ],
              '_meta': meta,
            },
          );
          final res = raw is Map
              ? Map<String, dynamic>.from(raw)
              : <String, dynamic>{'result': raw};
          if (!next.completer.isCompleted) {
            next.completer.complete(res);
          }
        } catch (e, st) {
          if (!next.completer.isCompleted) {
            next.completer.completeError(e, st);
          }
        } finally {
          _cancelPendingPermissionsForRun(next.taskId);
          _activeRun = null;
          _emitEvent(<String, dynamic>{
            'type': 'run_finished',
            'taskId': next.taskId,
          });
        }
      }
    } finally {
      _drainingQueue = false;
    }
  }

  /// Edits a file inside a card's workspace and cascades `update-stale` via `_fm_agent_os/stack_edit`.
  Future<Map<String, dynamic>> editCard({
    required String taskId,
    required String relativePath,
    required String content,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/stack_edit',
      <String, dynamic>{
        'sessionId': sid,
        'taskId': taskId,
        'relativePath': relativePath,
        'content': content,
      },
    );
    _emitEvent(<String, dynamic>{'type': 'card_edited', 'taskId': taskId});
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Changes the 1on1 session or card model, with `'default'` / `resetToAuto` support ([D-1514]).
  Future<Map<String, dynamic>> setModel({
    String? taskId,
    String? personaId,
    String? contextId,
    String? model,
    bool resetToAuto = false,
  }) async {
    final sid = _requireSessionId();
    final trimmedModel = model?.trim() ?? '';
    final isReset = resetToAuto ||
        trimmedModel.isEmpty ||
        trimmedModel == 'default' ||
        trimmedModel == '__auto__';

    final trimmedTaskId = taskId?.trim();
    if (trimmedTaskId != null && trimmedTaskId.isNotEmpty) {
      if (isBotMode && _supportsBoardRpc) {
        try {
          final raw = await _peer.sendRequest(
            '_fm_agent_os/board_update',
            <String, dynamic>{
              'sessionId': sid,
              'agentHomeDir': _botHome,
              'cwd': _cwd,
              'cardId': trimmedTaskId,
              'assignedModel': isReset ? null : trimmedModel,
            },
          );
          _emitEvent(<String, dynamic>{
            'type': 'model_changed',
            'taskId': trimmedTaskId,
            'model': isReset ? null : trimmedModel,
            'resetToAuto': isReset,
          });
          return raw is Map
              ? Map<String, dynamic>.from(raw)
              : <String, dynamic>{
                  'ok': true,
                  'taskId': trimmedTaskId,
                  'model': isReset ? null : trimmedModel,
                  'resetToAuto': isReset,
                };
        } on WireJsonRpcException catch (e) {
          if (e.code != WireJsonRpcErrorCodes.methodNotFound) {
            rethrow;
          }
        }
      }
      final raw = await _peer.sendRequest(
        '_fm_agent_os/stack_update',
        <String, dynamic>{
          'sessionId': sid,
          'taskId': trimmedTaskId,
          'model': isReset ? null : trimmedModel,
        },
      );
      _emitEvent(<String, dynamic>{
        'type': 'model_updated',
        'taskId': trimmedTaskId,
        'model': isReset ? null : trimmedModel,
        'resetToAuto': isReset,
      });
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{
              'ok': true,
              'taskId': trimmedTaskId,
              'model': isReset ? null : trimmedModel,
              'resetToAuto': isReset,
            };
    }

    final String resolvedPersona;
    final String resolvedContext;
    final String targetSid;
    if (isBotMode) {
      resolvedPersona = (personaId != null && personaId.trim().isNotEmpty)
          ? personaId.trim()
          : 'default';
      resolvedContext = (contextId != null && contextId.trim().isNotEmpty)
          ? contextId.trim()
          : 'chat:direct:$resolvedPersona';
      targetSid = await ensureActorSession(
        personaId: resolvedPersona,
        contextId: resolvedContext,
      );
    } else {
      resolvedPersona = 'mode_a';
      resolvedContext = 'chat:direct:mode_a';
      targetSid = sid;
    }

    final wireValue = isReset ? 'default' : trimmedModel;
    final raw = await _peer.sendRequest(
      'session/set_config_option',
      <String, dynamic>{
        'sessionId': targetSid,
        'configId': 'model',
        'value': wireValue,
      },
    );
    if (targetSid == _sessionId) {
      _primarySessionSelectedModel = isReset ? null : wireValue;
      if (!isReset) {
        _currentModel = wireValue;
      }
      if (raw is Map) {
        _applyConfigOptions(raw['configOptions']);
      }
    }
    _emitEvent(<String, dynamic>{
      'type': 'model_changed',
      'sessionId': targetSid,
      'personaId': resolvedPersona,
      'contextId': resolvedContext,
      'model': isReset ? null : wireValue,
      'resetToAuto': isReset,
    });
    final configOptions = raw is Map ? raw['configOptions'] : null;
    return <String, dynamic>{
      if (raw is Map) ...Map<String, dynamic>.from(raw),
      'ok': true,
      'personaId': resolvedPersona,
      'contextId': resolvedContext,
      'model': isReset ? null : wireValue,
      'resetToAuto': isReset,
      'configOptions': ?configOptions,
    };
  }

  /// Changes the session or card reasoning effort ([D-1012]).
  Future<Map<String, dynamic>> setReasoningEffort({
    String? taskId,
    String? personaId,
    String? contextId,
    required String reasoningEffort,
  }) async {
    final String normalized;
    try {
      normalized = requireValidWireReasoningEffort(reasoningEffort);
    } on FormatException catch (e) {
      throw WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        e.message,
      );
    }

    final primarySid = _requireSessionId();
    final trimmedTaskId = taskId?.trim();
    if (trimmedTaskId != null && trimmedTaskId.isNotEmpty) {
      final raw = await _peer.sendRequest(
        '_fm_agent_os/stack_update',
        <String, dynamic>{
          'sessionId': primarySid,
          'taskId': trimmedTaskId,
          'reasoningEffort': normalized,
        },
      );
      _emitEvent(<String, dynamic>{
        'type': 'reasoning_effort_updated',
        'reasoningEffort': normalized,
        'taskId': trimmedTaskId,
      });
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{
              'ok': true,
              'taskId': trimmedTaskId,
              'reasoningEffort': normalized,
            };
    }

    final trimmedPersonaId = personaId?.trim();
    final trimmedContextId = contextId?.trim();
    final String targetSid;
    if (isBotMode && trimmedPersonaId != null && trimmedPersonaId.isNotEmpty) {
      targetSid = await ensureActorSession(
        personaId: trimmedPersonaId,
        contextId: (trimmedContextId != null && trimmedContextId.isNotEmpty)
            ? trimmedContextId
            : 'chat:main',
      );
    } else {
      targetSid = primarySid;
    }

    final raw = await _peer.sendRequest(
      'session/set_config_option',
      <String, dynamic>{
        'sessionId': targetSid,
        'configId': 'reasoning_effort',
        'value': normalized,
      },
    );
    if (targetSid == _sessionId) {
      _currentReasoningEffort = normalized;
      if (raw is Map) {
        _applyConfigOptions(raw['configOptions']);
      }
    }
    final reportedEffort =
        targetSid == _sessionId ? _currentReasoningEffort : normalized;
    _emitEvent(<String, dynamic>{
      'type': 'reasoning_effort_updated',
      'reasoningEffort': reportedEffort,
      'sessionId': targetSid,
      if (trimmedPersonaId != null && trimmedPersonaId.isNotEmpty)
        'personaId': trimmedPersonaId,
      if (trimmedContextId != null && trimmedContextId.isNotEmpty)
        'contextId': trimmedContextId,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'ok': true,
            'sessionId': targetSid,
            'reasoningEffort': reportedEffort,
          };
  }

  void _applyConfigOptions(Object? configOptions) {
    if (configOptions is! List) {
      return;
    }
    for (final opt in configOptions) {
      if (opt is Map && opt['id'] == 'model') {
        final current = opt['currentValue'];
        if (current is String && current.isNotEmpty) {
          _currentModel = current;
        }
        final rawOpts = opt['options'];
        if (rawOpts is List) {
          _availableModels = rawOpts
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false);
        }
      } else if (opt is Map && opt['id'] == 'reasoning_effort') {
        final current = opt['currentValue'];
        if (current is String && current.isNotEmpty) {
          _currentReasoningEffort = current;
        }
        final rawOpts = opt['options'];
        if (rawOpts is List) {
          _availableReasoningEfforts = rawOpts
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false);
        }
      }
    }
  }

  /// Sends a signal (`SIGSTOP`/`SIGCONT`/`SIGKILL`). If `SIGKILL` targets a card
  /// currently waiting in the FIFO queue, removes it immediately without hitting the daemon.
  Future<Map<String, dynamic>> sendSignal({
    required String signal,
    int? pid,
    String? taskId,
    String? constraintMessage,
    bool cascadeChildren = true,
  }) async {
    final sid = _requireSessionId();
    if (signal == 'SIGKILL' && taskId != null && taskId.isNotEmpty) {
      KanbanQueuedRun? removed;
      final remaining = Queue<KanbanQueuedRun>();
      while (_queuedRuns.isNotEmpty) {
        final item = _queuedRuns.removeFirst();
        if (removed == null && item.taskId == taskId) {
          removed = item;
        } else {
          remaining.addLast(item);
        }
      }
      _queuedRuns.addAll(remaining);
      if (removed != null) {
        if (!removed.completer.isCompleted) {
          removed.completer.complete(<String, dynamic>{
            'stopReason': 'cancelled',
            'removedFromQueue': true,
          });
        }
        _emitEvent(<String, dynamic>{
          'type': 'queue_changed',
          'taskId': taskId,
          'removedFromQueue': true,
        });
        return <String, dynamic>{
          'ok': true,
          'signal': 'SIGKILL',
          'taskId': taskId,
          'removedFromQueue': true,
          'affectedPids': const <int>[],
        };
      }
    }

    final raw = await _peer.sendRequest(
      '_fm_agent_os/signal',
      <String, dynamic>{
        'sessionId': sid,
        'signal': signal,
        'pid': ?pid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
        if (constraintMessage != null && constraintMessage.isNotEmpty)
          'constraintMessage': constraintMessage,
        'cascadeChildren': cascadeChildren,
      },
    );
    _emitEvent(<String, dynamic>{
      'type': 'signal_sent',
      'signal': signal,
      'taskId': ?taskId,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Fetches non-destructive `jj diff` and `conflictedFiles` via `_fm_agent_os/jj_diff`.
  Future<Map<String, dynamic>> getDiff({String? rev, String? taskId}) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/jj_diff',
      <String, dynamic>{
        'sessionId': sid,
        if (rev != null && rev.isNotEmpty) 'rev': rev,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'diff': ''};
  }

  /// Dynamically toggles auto-approve permission policy (`'allow_once'` vs `'interactive'`)
  /// without ever polluting Ring 0 `ApprovalGate` with `'allow_always'` ([D-1514] §2.1).
  Map<String, dynamic> setPermissionPolicy({
    bool? autoApprove,
    String? policy,
  }) {
    const validPolicies = <String>{
      'interactive',
      'allow_once',
      'allow_always',
      'reject_once',
    };
    if (autoApprove == null && (policy == null || policy.trim().isEmpty)) {
      throw const FormatException(
        'Requires boolean "autoApprove" or string "policy".',
      );
    }
    String? normalizedPolicy;
    if (policy != null && policy.trim().isNotEmpty) {
      normalizedPolicy = policy.trim().toLowerCase();
      if (!validPolicies.contains(normalizedPolicy)) {
        throw FormatException(
          'Invalid permission policy "$policy". Expected interactive, allow_once, allow_always, or reject_once.',
        );
      }
    }

    final String nextPolicy;
    if (autoApprove != null) {
      nextPolicy = autoApprove ? 'allow_once' : 'interactive';
    } else if (normalizedPolicy == 'allow_once' ||
        normalizedPolicy == 'allow_always') {
      // Never set 'allow_always' dynamically to avoid Ring 0 ApprovalGate PID cache pollution ([D-1514]).
      nextPolicy = 'allow_once';
    } else {
      nextPolicy = normalizedPolicy!;
    }

    _permissionPolicy = nextPolicy;
    var drainedCount = 0;

    if (autoApproveEnabled && _pendingPermissions.isNotEmpty) {
      final pendingList = _pendingPermissions.values.toList(growable: false);
      _pendingPermissions.clear();
      for (final pending in pendingList) {
        if (!pending.completer.isCompleted) {
          pending.completer.complete(<String, dynamic>{
            'outcome': <String, dynamic>{
              'outcome': 'selected',
              'optionId': 'allow_once',
            },
          });
        }
        drainedCount += 1;
        _emitEvent(<String, dynamic>{
          'type': 'permission_resolved',
          'requestId': pending.requestId,
          'optionId': 'allow_once',
          'autoApproved': true,
          if (pending.taskId != null) 'taskId': pending.taskId,
          if (pending.personaId != null) 'personaId': pending.personaId,
          if (pending.contextId != null) 'contextId': pending.contextId,
          'toolCall': pending.toolCall,
        });
      }
    }

    _emitEvent(<String, dynamic>{
      'type': 'permission_policy_updated',
      'permissionPolicy': _permissionPolicy,
      'autoApprove': autoApproveEnabled,
      'resolvedCount': drainedCount,
    });

    return <String, dynamic>{
      'ok': true,
      'permissionPolicy': _permissionPolicy,
      'autoApprove': autoApproveEnabled,
      'resolvedCount': drainedCount,
    };
  }

  /// Responds to a pending `session/request_permission` prompt ([D-709]).
  Future<Map<String, dynamic>> respondPermission({
    required String requestId,
    required String optionId,
  }) async {
    const validOptions = <String>{'allow_once', 'allow_always', 'reject_once'};
    if (!validOptions.contains(optionId)) {
      throw WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Invalid permission optionId "$optionId". Expected allow_once, allow_always, or reject_once.',
      );
    }
    final pending = _pendingPermissions.remove(requestId);
    if (pending == null) {
      throw WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Unknown or already resolved permission requestId: $requestId',
      );
    }
    if (!pending.completer.isCompleted) {
      pending.completer.complete(<String, dynamic>{
        'outcome': <String, dynamic>{
          'outcome': 'selected',
          'optionId': optionId,
        },
      });
    }
    _emitEvent(<String, dynamic>{
      'type': 'permission_resolved',
      'requestId': requestId,
      'optionId': optionId,
    });
    return <String, dynamic>{
      'ok': true,
      'requestId': requestId,
      'optionId': optionId,
    };
  }

  /// Triggers `_fm_agent_os/tx_squash` for the session or a specific card.
  Future<Map<String, dynamic>> squash({String? taskId, String? message}) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/tx_squash',
      <String, dynamic>{
        'sessionId': sid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
        if (message != null && message.isNotEmpty) 'message': message,
      },
    );
    _emitEvent(<String, dynamic>{
      'type': 'squash_completed',
      'taskId': ?taskId,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Triggers `_fm_agent_os/stack_sync`.
  Future<Map<String, dynamic>> syncStack({String? taskId}) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/stack_sync',
      <String, dynamic>{
        'sessionId': sid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
      },
    );
    _emitEvent(<String, dynamic>{'type': 'stack_synced'});
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Cleanly shuts down the daemon: cancels active turn, closes `stdin` EOF,
  /// waits up to 5 seconds, and falls back to `SIGKILL` ([D-322] §3.4).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;

    while (_queuedRuns.isNotEmpty) {
      final item = _queuedRuns.removeFirst();
      if (!item.completer.isCompleted) {
        item.completer.completeError(const WireJsonRpcPeerClosedException());
      }
    }

    for (final pending in _pendingPermissions.values.toList(growable: false)) {
      if (!pending.completer.isCompleted) {
        pending.completer.complete(<String, dynamic>{
          'outcome': <String, dynamic>{'outcome': 'cancelled'},
        });
      }
    }
    _pendingPermissions.clear();

    if (!_peer.isClosed) {
      final sessionIdsToCancel = <String>{
        if (_activeRun != null && _sessionId != null) _sessionId!,
        ..._sessionsByActorKey.values,
      };
      for (final sid in sessionIdsToCancel) {
        try {
          _peer.sendNotification('session/cancel', <String, dynamic>{
            'sessionId': sid,
          });
        } catch (_) {}
      }
    }

    final proc = _daemonProcess;
    if (proc != null) {
      try {
        await proc.stdin.close();
      } catch (_) {}
      try {
        await proc.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        proc.kill(ProcessSignal.sigkill);
        try {
          await proc.exitCode.timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      await _peer.close(closeOutput: false);
    } else {
      await _peer.close(closeOutput: true);
    }

    await _stderrSub?.cancel();
    if (!_eventsController.isClosed) {
      await _eventsController.close();
    }
  }

  Future<Object?> _handleIncomingRequest(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method == 'session/request_permission') {
      final sid = (params['sessionId'] as String?) ?? _sessionId ?? '';
      final toolCall = params['toolCall'] is Map
          ? Map<String, dynamic>.from(params['toolCall'] as Map)
          : <String, dynamic>{};
      final rawOpts = params['options'];
      final options = rawOpts is List
          ? rawOpts
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false)
          : <Map<String, dynamic>>[];

      Map<String, dynamic>? approvalMeta;
      Map<String, dynamic>? actorMeta;
      final rawMeta = params['_meta'];
      if (rawMeta is Map) {
        if (rawMeta['fm_agent_os/approval'] is Map) {
          approvalMeta = Map<String, dynamic>.from(
            rawMeta['fm_agent_os/approval'] as Map,
          );
        }
        if (rawMeta['fm_agent_os/actor'] is Map) {
          actorMeta = Map<String, dynamic>.from(
            rawMeta['fm_agent_os/actor'] as Map,
          );
        }
      }
      final daemonRequestId = approvalMeta?['requestId'] as String?;
      final toolCallId = toolCall['toolCallId'] as String?;
      final knownActor = _actorBySessionId[sid];
      final personaId = (actorMeta?['personaId'] as String?) ??
          knownActor?['personaId'];
      final contextId = (actorMeta?['contextId'] as String?) ??
          knownActor?['contextId'];
      final resolvedTaskId = (approvalMeta?['taskId'] as String?) ??
          _extractCardIdFromContextId(contextId) ??
          _activeRun?.taskId;

      final policy = _permissionPolicy.trim().toLowerCase();
      if (policy == 'allow_once' ||
          policy == 'allow_always' ||
          policy == 'reject_once') {
        _emitEvent(<String, dynamic>{
          'type': 'permission_auto_approved',
          'sessionId': sid,
          'taskId': ?resolvedTaskId,
          'personaId': ?personaId,
          'contextId': ?contextId,
          'optionId': policy,
          'autoApproved': true,
          'toolCall': toolCall,
        });
        return <String, dynamic>{
          'outcome': <String, dynamic>{
            'outcome': 'selected',
            'optionId': policy,
          },
        };
      }

      final reqId = 'perm_${++_permSeq}';
      final pending = KanbanPendingPermission(
        requestId: reqId,
        sessionId: sid,
        toolCall: toolCall,
        options: options,
        taskId: resolvedTaskId,
        personaId: personaId,
        contextId: contextId,
        daemonRequestId: daemonRequestId,
        toolCallId: toolCallId,
        approvalMeta: approvalMeta,
      );
      _pendingPermissions[reqId] = pending;
      _emitEvent(<String, dynamic>{
        'type': 'permission_requested',
        'permission': pending.toJson(),
      });
      return pending.completer.future;
    }

    throw WireJsonRpcException(
      WireJsonRpcErrorCodes.methodNotFound,
      'Unsupported client method: $method',
    );
  }

  void _cancelPendingPermissionsForRun(String finishedTaskId) {
    if (_pendingPermissions.isEmpty) {
      return;
    }
    final keysToCancel = <String>[];
    for (final entry in _pendingPermissions.entries) {
      final p = entry.value;
      if (p.sessionId == _sessionId &&
          (p.taskId == null || p.taskId == finishedTaskId)) {
        keysToCancel.add(entry.key);
      }
    }
    for (final key in keysToCancel) {
      final pending = _pendingPermissions.remove(key);
      if (pending == null) {
        continue;
      }
      if (!pending.completer.isCompleted) {
        pending.completer.complete(<String, dynamic>{
          'outcome': <String, dynamic>{'outcome': 'cancelled'},
        });
      }
      _emitEvent(<String, dynamic>{
        'type': 'permission_cancelled',
        'requestId': pending.requestId,
      });
    }
  }

  void _handleIncomingNotification(
    String method,
    Map<String, dynamic> params,
  ) {
    if (method == '_fm_agent_os/permission_cancelled') {
      final targetReqId = params['requestId'] as String?;
      final targetToolCallId = params['toolCallId'] as String?;
      final matchedKeys = <String>[];
      for (final entry in _pendingPermissions.entries) {
        final pending = entry.value;
        final matchesReq = targetReqId != null &&
            targetReqId.isNotEmpty &&
            pending.daemonRequestId == targetReqId;
        final matchesTc = targetToolCallId != null &&
            targetToolCallId.isNotEmpty &&
            pending.toolCallId == targetToolCallId;
        if (matchesReq || matchesTc) {
          matchedKeys.add(entry.key);
        }
      }
      for (final key in matchedKeys) {
        final removed = _pendingPermissions.remove(key);
        if (removed != null) {
          if (!removed.completer.isCompleted) {
            removed.completer.complete(<String, dynamic>{
              'outcome': <String, dynamic>{'outcome': 'cancelled'},
            });
          }
          _emitEvent(<String, dynamic>{
            'type': 'permission_cancelled',
            'requestId': removed.requestId,
          });
        }
      }
      return;
    }

    if (method == '_fm_agent_os/board_event') {
      final normalizedParams = Map<String, dynamic>.from(params);
      if (normalizedParams['card'] is Map) {
        normalizedParams['card'] = _normalizeCard(
          Map<String, dynamic>.from(normalizedParams['card'] as Map),
        );
      }
      if (normalizedParams['cards'] is List) {
        normalizedParams['cards'] = (normalizedParams['cards'] as List)
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => _normalizeCard(Map<String, dynamic>.from(e)))
            .toList(growable: false);
      }
      _emitEvent(<String, dynamic>{
        ...normalizedParams,
        'type': 'board_event',
        'method': method,
        'params': normalizedParams,
      });
      return;
    }

    if (method == '_fm_agent_os/team_event') {
      _emitEvent(<String, dynamic>{
        ...params,
        'type': 'team_event',
        'method': method,
        'params': params,
      });
      return;
    }

    if (method == '_fm_agent_os/growth_event') {
      if (params['kind'] == 'persona_bootstrapped') {
        _needsBootstrap = false;
      }
      _emitEvent(<String, dynamic>{
        ...params,
        'type': 'growth_event',
        'method': method,
        'params': params,
      });
      return;
    }

    if (method == '_fm_agent_os/chat_event') {
      final eventKind = params['eventKind'];
      final streamCtx =
          (params['streamContextId'] ?? params['contextId']) as String?;
      final activity = (params['activity'] ?? params['state']) as String?;
      if (eventKind == 'group_round_finished' ||
          (eventKind == 'speaking_state' &&
              streamCtx == 'chat:group' &&
              activity == 'idle' &&
              params['personaId'] == null)) {
        _isGroupChatActive = false;
      } else if (eventKind == 'speaking_state' &&
          streamCtx == 'chat:group' &&
          activity != 'idle') {
        _isGroupChatActive = true;
      }
      _emitEvent(<String, dynamic>{
        ...params,
        'type': 'chat_event',
        'method': method,
        'params': params,
      });
      return;
    }

    if (method == '_fm_agent_os/shared_board_event') {
      _emitEvent(<String, dynamic>{
        ...params,
        'type': 'shared_board_event',
        'method': method,
        'params': params,
      });
      return;
    }

    if (method == '_fm_agent_os/persona_event') {
      _emitEvent(<String, dynamic>{
        ...params,
        'type': 'persona_event',
        'method': method,
        'params': params,
      });
      return;
    }

    if (method == '_fm_agent_os/workspace_event') {
      final nextCwd = params['cwd'];
      if (nextCwd is String && nextCwd.trim().isNotEmpty) {
        _cwd = nextCwd.trim();
        _recordRecentWorkspace(_cwd);
      }
      if (params.containsKey('agentHomeDir')) {
        final nextHome = params['agentHomeDir'];
        _botHome = (nextHome is String && nextHome.trim().isNotEmpty)
            ? nextHome.trim()
            : null;
      }
      if (params['jjChangeId'] is String) {
        _jjChangeId = params['jjChangeId'] as String;
      }
      if (params['jjOpId'] is String) {
        _jjOpId = params['jjOpId'] as String;
      }
      if (params['needsBootstrap'] is bool) {
        _needsBootstrap = params['needsBootstrap'] as bool;
      }
      _emitEvent(<String, dynamic>{
        ...params,
        'type': 'workspace_event',
        'method': method,
        'params': params,
      });
      return;
    }

    Map<String, dynamic>? actor;
    if (method == 'session/update') {
      final sid = params['sessionId'] as String?;
      final update = params['update'];
      if (update is Map) {
        if (update['sessionUpdate'] == 'config_option_update' &&
            (sid == null || sid == _sessionId)) {
          _applyConfigOptions(update['configOptions']);
        }
        final meta = update['_meta'];
        if (meta is Map) {
          final telemetry = meta['fm_agent_os/llmTelemetry'];
          if (telemetry is Map) {
            final swapped = telemetry['swappedDirtyPagesTotal'];
            if (swapped is int) {
              _swappedDirtyPagesTotal = swapped;
            }
          }
          final rawActor = meta['fm_agent_os/actor'];
          if (rawActor is Map) {
            actor = Map<String, dynamic>.from(rawActor);
            if (sid != null && sid.isNotEmpty) {
              _actorBySessionId[sid] = <String, String>{
                if (actor['personaId'] is String)
                  'personaId': actor['personaId'] as String,
                if (actor['contextId'] is String)
                  'contextId': actor['contextId'] as String,
                if (actor['runPhase'] is String)
                  'runPhase': actor['runPhase'] as String,
              };
            }
          }
        }
      }
      actor ??= sid != null ? _actorBySessionId[sid] : null;
      if (actor != null &&
          actor['personaId'] == 'default' &&
          actor['runPhase'] == 'task' &&
          _needsBootstrap) {
        _needsBootstrap = false;
      }
    }

    final contextId = actor?['contextId'] as String?;
    final resolvedTaskId =
        _extractCardIdFromContextId(contextId) ?? _activeRun?.taskId;

    _emitEvent(<String, dynamic>{
      'type': 'session_update',
      'method': method,
      'params': params,
      'actor': ?actor,
      if (actor?['personaId'] != null) 'personaId': actor!['personaId'],
      'contextId': ?contextId,
      if (actor?['runPhase'] != null) 'runPhase': actor!['runPhase'],
      'taskId': ?resolvedTaskId,
    });
  }

  static String? _extractCardIdFromContextId(String? contextId) {
    if (contextId == null || !contextId.startsWith('card:')) {
      return null;
    }
    var rest = contextId.substring('card:'.length);
    if (rest.endsWith(':review')) {
      rest = rest.substring(0, rest.length - ':review'.length);
    }
    return rest.isEmpty ? null : rest;
  }

  static List<String> _normalizeStringList(Object? raw) {
    if (raw is! List) {
      return const <String>[];
    }
    final result = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item == null) {
        continue;
      }
      final trimmed = item.toString().trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return List<String>.unmodifiable(result);
  }

  static String? _optionalTrimmedString(Object? raw) {
    if (raw is! String) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, dynamic> _normalizeCard(Map<String, dynamic> card) {
    final normalized = Map<String, dynamic>.from(card);
    final cardId = normalized['cardId'] as String?;
    final taskId = normalized['taskId'] as String?;
    if ((taskId == null || taskId.isEmpty) &&
        cardId != null &&
        cardId.isNotEmpty) {
      normalized['taskId'] = cardId;
    } else if ((cardId == null || cardId.isEmpty) &&
        taskId != null &&
        taskId.isNotEmpty) {
      normalized['cardId'] = taskId;
    }
    normalized['dependsOnCardIds'] =
        _normalizeStringList(normalized['dependsOnCardIds']);
    normalized['unmetDependencyCardIds'] =
        _normalizeStringList(normalized['unmetDependencyCardIds']);
    normalized['integrationStatus'] =
        _optionalTrimmedString(normalized['integrationStatus']) ??
            'not_integrated';
    normalized['integratedCommitId'] =
        _optionalTrimmedString(normalized['integratedCommitId']);
    normalized['integrationMergeChangeId'] =
        _optionalTrimmedString(normalized['integrationMergeChangeId']);
    normalized['finalizerChangeId'] =
        _optionalTrimmedString(normalized['finalizerChangeId']);
    normalized['finalizerCommitId'] =
        _optionalTrimmedString(normalized['finalizerCommitId']);
    normalized['squashedChangeId'] =
        _optionalTrimmedString(normalized['squashedChangeId']);
    normalized['squashedCommitId'] =
        _optionalTrimmedString(normalized['squashedCommitId']);
    normalized['integratedAtUtc'] =
        _optionalTrimmedString(normalized['integratedAtUtc']);
    normalized['integratedBy'] =
        _optionalTrimmedString(normalized['integratedBy']);
    normalized['integrationOpId'] =
        _optionalTrimmedString(normalized['integrationOpId']);
    normalized['workspaceArchived'] = normalized['workspaceArchived'] == true;
    return normalized;
  }

  void _emitEvent(Map<String, dynamic> event) {
    if (!_disposed && !_eventsController.isClosed) {
      _eventsController.add(redactor.redactJson(event) as Map<String, dynamic>);
    }
  }

  String? _validateOptionalReasoningEffort(String? raw) {
    try {
      return normalizeWireReasoningEffort(raw);
    } on FormatException catch (e) {
      throw WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        e.message,
      );
    }
  }

  String _requireSessionId() {
    final sid = _sessionId;
    if (sid == null || sid.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.internalError,
        'ACP session is not initialized.',
      );
    }
    return sid;
  }
}
