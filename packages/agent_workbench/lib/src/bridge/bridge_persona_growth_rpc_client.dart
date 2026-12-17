import 'package:agent_wire/agent_wire.dart';

import '../kanban_wire_constants.dart';
import 'bridge_actor_session_pool.dart';
import 'bridge_run_queue.dart';
import 'bridge_transport_state.dart';

/// Persona, Growth, Model/ReasoningEffort, Signal, and Runtime Settings RPC sub-client ([D-1923]).
class BridgePersonaGrowthRpcClient {
  BridgePersonaGrowthRpcClient({
    required BridgeTransportState state,
    required BridgeActorSessionPool sessionPool,
    required BridgeRunQueue runQueue,
  })  : _state = state,
        _sessionPool = sessionPool,
        _runQueue = runQueue;

  final BridgeTransportState _state;
  final BridgeActorSessionPool _sessionPool;
  final BridgeRunQueue _runQueue;

  /// Fetches persona inventory and bootstrap status via `_fm_agent_os/persona_list` ([D-912], [D-1514]).
  Future<Map<String, dynamic>> listPersonas() async {
    final sid = _state.requireSessionId();
    try {
      final raw = await _state.peer.sendRequest(
        AcpMethods.personaList,
        <String, dynamic>{
          'sessionId': sid,
          if (_state.isBotMode) 'agentHomeDir': _state.botHome,
          'cwd': _state.cwd,
        },
      );
      if (raw is Map) {
        final result = Map<String, dynamic>.from(raw);
        if (result['needsBootstrap'] is bool) {
          _state.needsBootstrap = result['needsBootstrap'] as bool;
          if (!_state.needsBootstrap && _state.primaryRunPhase == 'bootstrap') {
            _state.primaryRunPhase = 'task';
          }
        }
        if (result['personas'] is List) {
          final ids = <String>[];
          for (final item in result['personas'] as List) {
            if (item is Map && item['personaId'] is String) {
              ids.add(item['personaId'] as String);
            }
          }
          _sessionPool.replaceKnownPersonaIds(ids);
        }
        return result;
      }
      return <String, dynamic>{
        'botMode': _state.isBotMode,
        'needsBootstrap': _state.needsBootstrap,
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
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.personaInspect,
      <String, dynamic>{
        'sessionId': sid,
        'personaId': personaId,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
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
    final targetSid = _state.isBotMode
        ? (_sessionPool.lookupSessionId(normalizedPersona, normalizedContext) ??
            _state.requireSessionId())
        : _state.requireSessionId();

    final raw = await _state.peer.sendRequest(
      AcpMethods.contextReload,
      <String, dynamic>{
        'sessionId': targetSid,
        if (personaId != null && personaId.trim().isNotEmpty)
          'personaId': normalizedPersona,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
      },
    );
    _state.emitEvent(<String, dynamic>{
      'type': 'persona_reloaded',
      'personaId': normalizedPersona,
      'contextId': normalizedContext,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Creates a persona profile via `_fm_agent_os/persona_create` ([D-1414], [D-1416]).
  Future<Map<String, dynamic>> createPersona(
    Map<String, dynamic> params,
  ) async {
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    payload.putIfAbsent('cwd', () => _state.cwd);

    final raw = await _state.peer.sendRequest(AcpMethods.personaCreate, payload);
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'created': true};
    final createdId = payload['personaId'];
    if (createdId is String && createdId.trim().isNotEmpty) {
      _sessionPool.addKnownPersonaId(createdId);
    }
    return result;
  }

  /// Updates a persona profile via `_fm_agent_os/persona_update` ([D-1414], [D-1416]).
  Future<Map<String, dynamic>> updatePersona(
    Map<String, dynamic> params,
  ) async {
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    payload.putIfAbsent('cwd', () => _state.cwd);

    final raw = await _state.peer.sendRequest(AcpMethods.personaUpdate, payload);
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Archives/deletes a persona profile via `_fm_agent_os/persona_delete` ([D-1414], [D-1416]).
  Future<Map<String, dynamic>> deletePersona({
    required String personaId,
  }) async {
    final sid = _state.requireSessionId();
    final trimmed = personaId.trim();
    final raw = await _state.peer.sendRequest(
      AcpMethods.personaDelete,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'personaId': trimmed,
      },
    );
    _sessionPool.removePersona(trimmed);
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'deleted': true, 'personaId': trimmed};
  }

  /// Fetches Growth Timeline commits, conflict-pending jobs, and shared skill proposals ([D-913]).
  Future<Map<String, dynamic>> getGrowthTimeline() async {
    final sid = _state.requireSessionId();
    try {
      final raw = await _state.peer.sendRequest(
        AcpMethods.growthTimeline,
        <String, dynamic>{
          'sessionId': sid,
          if (_state.isBotMode) 'agentHomeDir': _state.botHome,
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

  /// Fetches real-time non-blocking growth progress diagnostics via `_fm_agent_os/growth_status` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> getGrowthStatus({
    int recentJobLimit = 30,
  }) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.growthStatus,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'recentJobLimit': recentJobLimit,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'personas': const <Map<String, dynamic>>[],
            'recentJobs': const <Map<String, dynamic>>[],
          };
  }

  /// Reverts a `[growth:*]` commit or discards a `conflict_pending` job via `_fm_agent_os/growth_revert` ([D-913]).
  Future<Map<String, dynamic>> revertGrowth({
    String? changeId,
    String? jobId,
    String? reason,
  }) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.growthRevert,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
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
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.skillPromoteShared,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'personaId': personaId,
        'skillName': skillName,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Triggers manual retrospective reflection via `_fm_agent_os/reflect` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> triggerReflect({
    String? personaId,
    bool wait = false,
  }) async {
    final sid = _state.requireSessionId();
    final trimmedPersona = personaId?.trim();
    final params = <String, dynamic>{
      if (trimmedPersona == null || trimmedPersona.isEmpty) 'sessionId': sid,
      if (_state.isBotMode) 'agentHomeDir': _state.botHome,
      if (trimmedPersona != null && trimmedPersona.isNotEmpty)
        'personaId': trimmedPersona,
      'wait': wait,
    };
    final raw = await _state.peer.sendRequest(AcpMethods.reflect, params);
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Changes the 1on1 session or card model, with `'default'` / `resetToAuto` support ([D-1514]).
  Future<Map<String, dynamic>> setModel({
    String? taskId,
    String? personaId,
    String? contextId,
    String? model,
    bool resetToAuto = false,
  }) async {
    final sid = _state.requireSessionId();
    final trimmedModel = model?.trim() ?? '';
    final isReset = resetToAuto ||
        trimmedModel.isEmpty ||
        trimmedModel == 'default' ||
        trimmedModel == '__auto__';

    final trimmedTaskId = taskId?.trim();
    if (trimmedTaskId != null && trimmedTaskId.isNotEmpty) {
      if (_state.isBotMode && _state.supportsBoardRpc) {
        try {
          final raw = await _state.peer.sendRequest(
            WorkbenchKanbanMethods.boardUpdate,
            <String, dynamic>{
              'sessionId': sid,
              'agentHomeDir': _state.botHome,
              'cwd': _state.cwd,
              'cardId': trimmedTaskId,
              'assignedModel': isReset ? null : trimmedModel,
            },
          );
          _state.emitEvent(<String, dynamic>{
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
      final raw = await _state.peer.sendRequest(
        WorkbenchKanbanMethods.stackUpdate,
        <String, dynamic>{
          'sessionId': sid,
          'taskId': trimmedTaskId,
          'model': isReset ? null : trimmedModel,
        },
      );
      _state.emitEvent(<String, dynamic>{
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
    if (_state.isBotMode) {
      resolvedPersona = (personaId != null && personaId.trim().isNotEmpty)
          ? personaId.trim()
          : 'default';
      resolvedContext = (contextId != null && contextId.trim().isNotEmpty)
          ? contextId.trim()
          : 'chat:direct:$resolvedPersona';
      targetSid = await _sessionPool.ensureActorSession(
        personaId: resolvedPersona,
        contextId: resolvedContext,
      );
    } else {
      resolvedPersona = 'mode_a';
      resolvedContext = 'chat:direct:mode_a';
      targetSid = sid;
    }

    final wireValue = isReset ? 'default' : trimmedModel;
    final raw = await _state.peer.sendRequest(
      AcpMethods.sessionSetConfigOption,
      <String, dynamic>{
        'sessionId': targetSid,
        'configId': AcpConfigOptionIds.model,
        'value': wireValue,
      },
    );
    if (targetSid == _state.sessionId) {
      _state.primarySessionSelectedModel = isReset ? null : wireValue;
      if (!isReset) {
        _state.currentModel = wireValue;
      }
      if (raw is Map) {
        _state.applyConfigOptions(raw['configOptions']);
      }
    }
    _state.emitEvent(<String, dynamic>{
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

    final primarySid = _state.requireSessionId();
    final trimmedTaskId = taskId?.trim();
    if (trimmedTaskId != null && trimmedTaskId.isNotEmpty) {
      final raw = await _state.peer.sendRequest(
        WorkbenchKanbanMethods.stackUpdate,
        <String, dynamic>{
          'sessionId': primarySid,
          'taskId': trimmedTaskId,
          'reasoningEffort': normalized,
        },
      );
      _state.emitEvent(<String, dynamic>{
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
    if (_state.isBotMode &&
        trimmedPersonaId != null &&
        trimmedPersonaId.isNotEmpty) {
      targetSid = await _sessionPool.ensureActorSession(
        personaId: trimmedPersonaId,
        contextId: (trimmedContextId != null && trimmedContextId.isNotEmpty)
            ? trimmedContextId
            : 'chat:main',
      );
    } else {
      targetSid = primarySid;
    }

    final raw = await _state.peer.sendRequest(
      AcpMethods.sessionSetConfigOption,
      <String, dynamic>{
        'sessionId': targetSid,
        'configId': AcpConfigOptionIds.reasoningEffort,
        'value': normalized,
      },
    );
    if (targetSid == _state.sessionId) {
      _state.currentReasoningEffort = normalized;
      if (raw is Map) {
        _state.applyConfigOptions(raw['configOptions']);
      }
    }
    final reportedEffort =
        targetSid == _state.sessionId ? _state.currentReasoningEffort : normalized;
    _state.emitEvent(<String, dynamic>{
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

  /// Sends a signal (`SIGSTOP`/`SIGCONT`/`SIGKILL`). If `SIGKILL` targets a card
  /// currently waiting in the FIFO queue, removes it immediately without hitting the daemon.
  Future<Map<String, dynamic>> sendSignal({
    required String signal,
    int? pid,
    String? taskId,
    String? constraintMessage,
    bool cascadeChildren = true,
  }) async {
    final sid = _state.requireSessionId();
    if (signal == 'SIGKILL' && taskId != null && taskId.isNotEmpty) {
      if (_runQueue.removeQueuedTask(taskId)) {
        return <String, dynamic>{
          'ok': true,
          'signal': 'SIGKILL',
          'taskId': taskId,
          'removedFromQueue': true,
          'affectedPids': const <int>[],
        };
      }
    }

    final raw = await _state.peer.sendRequest(
      AcpMethods.signal,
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
    _state.emitEvent(<String, dynamic>{
      'type': 'signal_sent',
      'signal': signal,
      'taskId': ?taskId,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Fetches daemon runtime step-limit settings via `_fm_agent_os/runtime_settings_get` ([D-1513], [D-1514]).
  Future<Map<String, dynamic>> getRuntimeSettings() async {
    final sid = _state.requireSessionId();
    try {
      final raw = await _state.peer.sendRequest(
        AcpMethods.runtimeSettingsGet,
        <String, dynamic>{'sessionId': sid},
      );
      if (raw is Map) {
        final result = Map<String, dynamic>.from(raw);
        _state.cachedRuntimeSettings = result;
        return result;
      }
      return _state.cachedRuntimeSettings ??
          BridgeTransportState.defaultRuntimeSettings();
    } on WireJsonRpcException catch (e) {
      if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
        return _state.cachedRuntimeSettings ??
            BridgeTransportState.defaultRuntimeSettings();
      }
      rethrow;
    }
  }

  /// Updates daemon runtime step-limit settings via `_fm_agent_os/runtime_settings_set` ([D-1513], [D-1514]).
  Future<Map<String, dynamic>> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  }) async {
    if (chatMaxStepsPerTurn == null && kanbanMaxStepsPerTurn == null) {
      throw const FormatException(
        'Requires at least one of "chatMaxStepsPerTurn" or "kanbanMaxStepsPerTurn".',
      );
    }
    if (chatMaxStepsPerTurn != null &&
        (chatMaxStepsPerTurn < 1 || chatMaxStepsPerTurn > 1000)) {
      throw const FormatException(
        'Field "chatMaxStepsPerTurn" must be an integer between 1 and 1000.',
      );
    }
    if (kanbanMaxStepsPerTurn != null &&
        (kanbanMaxStepsPerTurn < 1 || kanbanMaxStepsPerTurn > 1000)) {
      throw const FormatException(
        'Field "kanbanMaxStepsPerTurn" must be an integer between 1 and 1000.',
      );
    }

    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.runtimeSettingsSet,
      <String, dynamic>{
        'sessionId': sid,
        'chatMaxStepsPerTurn': ?chatMaxStepsPerTurn,
        'kanbanMaxStepsPerTurn': ?kanbanMaxStepsPerTurn,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            ...(_state.cachedRuntimeSettings ??
                BridgeTransportState.defaultRuntimeSettings()),
            'chatMaxStepsPerTurn': ?chatMaxStepsPerTurn,
            'kanbanMaxStepsPerTurn': ?kanbanMaxStepsPerTurn,
          };
    _state.cachedRuntimeSettings = result;
    _state.emitEvent(<String, dynamic>{
      'type': 'runtime_settings_updated',
      'runtimeSettings': result,
    });
    return result;
  }
}
