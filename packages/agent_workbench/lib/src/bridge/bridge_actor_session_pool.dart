import 'dart:async';

import 'package:agent_wire/agent_wire.dart';

import 'bridge_transport_state.dart';

/// Multi-actor ACP session pool with concurrent-open deduplication ([D-916] §2.2, [D-1923]).
class BridgeActorSessionPool {
  BridgeActorSessionPool(this._state);

  final BridgeTransportState _state;

  /// Multi-actor session map (`'personaId::contextId' -> sessionId`).
  final Map<String, String> _sessionsByActorKey = <String, String>{};
  final Map<String, Map<String, String>> _actorBySessionId =
      <String, Map<String, String>>{};
  final Map<String, Completer<String>> _openingActorSessions =
      <String, Completer<String>>{};
  final Set<String> _knownPersonaIds = <String>{'default'};

  static String actorKey(String personaId, String contextId) =>
      '$personaId::$contextId';

  Set<String> get knownPersonaIds => _knownPersonaIds;

  Iterable<String> get activeSessionIds => _sessionsByActorKey.values;

  String? lookupSessionId(String personaId, String contextId) =>
      _sessionsByActorKey[actorKey(personaId, contextId)];

  Map<String, String>? lookupActor(String sessionId) =>
      _actorBySessionId[sessionId];

  void recordActor(String sessionId, Map<String, String> actor) {
    _actorBySessionId[sessionId] = actor;
  }

  void addKnownPersonaId(String personaId) {
    final trimmed = personaId.trim();
    if (trimmed.isNotEmpty) {
      _knownPersonaIds.add(trimmed);
    }
  }

  void replaceKnownPersonaIds(Iterable<String> personaIds) {
    _knownPersonaIds
      ..clear()
      ..add('default')
      ..addAll(personaIds);
  }

  void removePersona(String personaId) {
    final trimmed = personaId.trim();
    _knownPersonaIds.remove(trimmed);
    _sessionsByActorKey.removeWhere((k, _) => k.startsWith('$trimmed::'));
  }

  /// Performs ACP `initialize` and `session/new` handshake ([D-916] §2.1).
  Future<void> connect() async {
    await _state.peer.sendRequest(AcpMethods.initialize, <String, dynamic>{
      'protocolVersion': 1,
      'clientInfo': <String, dynamic>{
        'name': 'acp_kanban_app',
        'version': fmAgentOsVersion,
      },
      'capabilities': <String, dynamic>{
        'fs': <String, dynamic>{'readTextFile': true, 'writeTextFile': true},
      },
    });

    final meta = <String, dynamic>{
      if (_state.maxContextTokens != null)
        AcpMetaKeys.maxContextTokens: _state.maxContextTokens,
      if (_state.isBotMode) ...<String, dynamic>{
        AcpMetaKeys.agentHomeDir: _state.botHome,
        AcpMetaKeys.personaId: 'default',
        AcpMetaKeys.contextId: 'chat:main',
        AcpMetaKeys.resume: true,
      },
    };

    final rawSession = await _state.peer.sendRequest(
      AcpMethods.sessionNew,
      <String, dynamic>{
        'cwd': _state.cwd,
        'mcpServers': _state.mcpServers
            .map((s) => s.toWireJson())
            .toList(growable: false),
        if (meta.isNotEmpty) '_meta': meta,
      },
    );

    if (rawSession is Map) {
      final sessionMap = Map<String, dynamic>.from(rawSession);
      _state.sessionId = sessionMap['sessionId'] as String?;
      _state.applyConfigOptions(sessionMap['configOptions']);
      final rawMeta = sessionMap['_meta'];
      if (rawMeta is Map) {
        final phase = rawMeta[AcpMetaKeys.runPhase];
        if (phase is String && phase.isNotEmpty) {
          _state.primaryRunPhase = phase;
          _state.needsBootstrap = phase == 'bootstrap';
        }
      }
    }

    if (_state.sessionId == null || _state.sessionId!.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.internalError,
        'Daemon session/new did not return a valid sessionId.',
      );
    }

    if (_state.isBotMode) {
      _sessionsByActorKey[actorKey('default', 'chat:main')] = _state.sessionId!;
      _actorBySessionId[_state.sessionId!] = <String, String>{
        'personaId': 'default',
        'contextId': 'chat:main',
        'runPhase': _state.primaryRunPhase ?? 'task',
      };
    } else {
      _actorBySessionId[_state.sessionId!] = <String, String>{
        'personaId': 'mode_a',
        'contextId': 'session:${_state.sessionId!}',
        'runPhase': 'task',
      };
    }
  }

  /// Lazily opens or retrieves a dedicated `(personaId, contextId)` session ([D-916] §2.2).
  Future<String> ensureActorSession({
    required String personaId,
    String contextId = 'chat:main',
  }) async {
    if (!_state.isBotMode) {
      return _state.requireSessionId();
    }
    final normalizedPersona =
        personaId.trim().isEmpty ? 'default' : personaId.trim();
    final normalizedContext =
        contextId.trim().isEmpty ? 'chat:main' : contextId.trim();
    final key = actorKey(normalizedPersona, normalizedContext);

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
      final rawSession = await _state.peer.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': _state.cwd,
          'mcpServers': _state.mcpServers
              .map((s) => s.toWireJson())
              .toList(growable: false),
          '_meta': <String, dynamic>{
            AcpMetaKeys.agentHomeDir: _state.botHome,
            AcpMetaKeys.personaId: normalizedPersona,
            AcpMetaKeys.contextId: normalizedContext,
            AcpMetaKeys.resume: true,
            if (_state.maxContextTokens != null)
              AcpMetaKeys.maxContextTokens: _state.maxContextTokens,
          },
        },
      );
      String? newSid;
      String runPhase = 'task';
      if (rawSession is Map) {
        final sessionMap = Map<String, dynamic>.from(rawSession);
        newSid = sessionMap['sessionId'] as String?;
        final rawMeta = sessionMap['_meta'];
        if (rawMeta is Map && rawMeta[AcpMetaKeys.runPhase] is String) {
          runPhase = rawMeta[AcpMetaKeys.runPhase] as String;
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

  /// Removes a cached actor session mapping so the next send opens a fresh session.
  String? evictActorSession(String personaId, String contextId) {
    final key = actorKey(personaId.trim(), contextId.trim());
    final sid = _sessionsByActorKey.remove(key);
    _openingActorSessions.remove(key);
    if (sid != null) {
      _actorBySessionId.remove(sid);
    }
    return sid;
  }

  /// Removes all cached actor sessions whose key ends with `::<contextId>`.
  List<String> evictActorSessionsByContext(String contextId) {
    final suffix = '::${contextId.trim()}';
    final keys = _sessionsByActorKey.keys
        .where((key) => key.endsWith(suffix))
        .toList(growable: false);
    final evicted = <String>[];
    for (final key in keys) {
      final sid = _sessionsByActorKey.remove(key);
      _openingActorSessions.remove(key);
      if (sid != null) {
        _actorBySessionId.remove(sid);
        evicted.add(sid);
      }
    }
    return evicted;
  }

  /// Opens a fresh primary session for Mode A after a chat session reset.
  Future<String?> reopenPrimarySessionForNewSession() async {
    final meta = <String, dynamic>{
      if (_state.maxContextTokens != null)
        AcpMetaKeys.maxContextTokens: _state.maxContextTokens,
      if (_state.isBotMode) ...<String, dynamic>{
        AcpMetaKeys.agentHomeDir: _state.botHome,
        AcpMetaKeys.personaId: 'default',
        AcpMetaKeys.contextId: 'chat:direct:default',
        AcpMetaKeys.resume: false,
      },
    };
    final rawSession = await _state.peer.sendRequest(
      AcpMethods.sessionNew,
      <String, dynamic>{
        'cwd': _state.cwd,
        'mcpServers': _state.mcpServers
            .map((s) => s.toWireJson())
            .toList(growable: false),
        if (meta.isNotEmpty) '_meta': meta,
      },
    );
    String? newSid;
    Map<String, dynamic>? sessionMap;
    if (rawSession is Map) {
      sessionMap = Map<String, dynamic>.from(rawSession);
      newSid = sessionMap['sessionId'] as String?;
      _state.applyConfigOptions(sessionMap['configOptions']);
      final rawMeta = sessionMap['_meta'];
      if (rawMeta is Map) {
        final phase = rawMeta[AcpMetaKeys.runPhase];
        if (phase is String && phase.isNotEmpty) {
          _state.primaryRunPhase = phase;
          _state.needsBootstrap = phase == 'bootstrap';
        }
      }
    }
    if (newSid == null || newSid.isEmpty) {
      return null;
    }
    final oldSid = _state.sessionId;
    if (oldSid != null && oldSid.isNotEmpty) {
      _actorBySessionId.remove(oldSid);
    }
    _state.sessionId = newSid;
    _state.primaryContextId = _state.isBotMode
        ? 'chat:direct:default'
        : 'chat:direct:mode_a';
    if (_state.isBotMode) {
      _sessionsByActorKey[actorKey('default', _state.primaryContextId)] = newSid;
      _actorBySessionId[newSid] = <String, String>{
        'personaId': 'default',
        'contextId': _state.primaryContextId,
        'runPhase': _state.primaryRunPhase ?? 'task',
      };
    } else {
      _state.primaryRunPhase = 'task';
      _state.needsBootstrap = false;
      _actorBySessionId[newSid] = <String, String>{
        'personaId': 'mode_a',
        'contextId': 'chat:direct:mode_a',
        'runPhase': 'task',
      };
    }
    return newSid;
  }

  Future<void> reopenPrimarySessionAfterModeSwitch() async {
    final nextPrimaryContext =
        _state.isBotMode ? 'chat:direct:default' : 'chat:direct:mode_a';
    final meta = <String, dynamic>{
      if (_state.maxContextTokens != null)
        AcpMetaKeys.maxContextTokens: _state.maxContextTokens,
      if (_state.isBotMode) ...<String, dynamic>{
        AcpMetaKeys.agentHomeDir: _state.botHome,
        AcpMetaKeys.personaId: 'default',
        AcpMetaKeys.contextId: nextPrimaryContext,
        AcpMetaKeys.resume: true,
      },
    };
    final rawSession = await _state.peer.sendRequest(
      AcpMethods.sessionNew,
      <String, dynamic>{
        'cwd': _state.cwd,
        'mcpServers': _state.mcpServers
            .map((s) => s.toWireJson())
            .toList(growable: false),
        if (meta.isNotEmpty) '_meta': meta,
      },
    );
    String? newSid;
    if (rawSession is Map) {
      final sessionMap = Map<String, dynamic>.from(rawSession);
      newSid = sessionMap['sessionId'] as String?;
      _state.applyConfigOptions(sessionMap['configOptions']);
      final rawMeta = sessionMap['_meta'];
      if (rawMeta is Map) {
        final phase = rawMeta[AcpMetaKeys.runPhase];
        if (phase is String && phase.isNotEmpty) {
          _state.primaryRunPhase = phase;
          _state.needsBootstrap = phase == 'bootstrap';
        }
      }
    }
    if (newSid != null && newSid.isNotEmpty) {
      _state.sessionId = newSid;
      _state.primaryContextId = nextPrimaryContext;
      if (_state.isBotMode) {
        _sessionsByActorKey[actorKey('default', _state.primaryContextId)] =
            newSid;
        _actorBySessionId[newSid] = <String, String>{
          'personaId': 'default',
          'contextId': _state.primaryContextId,
          'runPhase': _state.primaryRunPhase ??
              (_state.needsBootstrap ? 'bootstrap' : 'task'),
        };
      } else {
        _state.primaryRunPhase = 'task';
        _state.needsBootstrap = false;
        _actorBySessionId[newSid] = <String, String>{
          'personaId': 'mode_a',
          'contextId': 'chat:direct:mode_a',
          'runPhase': 'task',
        };
      }
    }
  }

  /// Clears cached actor sessions after a workspace/botHome switch ([D-1923]).
  Future<void> clearForWorkspaceSwitch({required bool modeChanged}) async {
    _sessionsByActorKey.clear();
    _actorBySessionId.clear();

    if (modeChanged) {
      _knownPersonaIds
        ..clear()
        ..add('default');
      await reopenPrimarySessionAfterModeSwitch();
    } else if (_state.sessionId != null && _state.sessionId!.isNotEmpty) {
      final sid = _state.sessionId!;
      if (_state.isBotMode) {
        _sessionsByActorKey[actorKey('default', _state.primaryContextId)] = sid;
        _actorBySessionId[sid] = <String, String>{
          'personaId': 'default',
          'contextId': _state.primaryContextId,
          'runPhase': _state.primaryRunPhase ??
              (_state.needsBootstrap ? 'bootstrap' : 'task'),
        };
      } else {
        _actorBySessionId[sid] = <String, String>{
          'personaId': 'mode_a',
          'contextId': 'chat:direct:mode_a',
          'runPhase': 'task',
        };
      }
    }
  }
}
