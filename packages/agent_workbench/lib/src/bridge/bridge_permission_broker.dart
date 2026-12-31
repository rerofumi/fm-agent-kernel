import 'dart:async';

import 'package:agent_wire/agent_wire.dart';

import 'bridge_actor_session_pool.dart';
import 'bridge_transport_state.dart';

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

/// Approval broker managing `session/request_permission`, auto-approve draining,
/// and permission cancellation ([D-709], [D-1514], [D-1923]).
class BridgePermissionBroker {
  BridgePermissionBroker({
    required BridgeTransportState state,
    required BridgeActorSessionPool sessionPool,
    required String? Function() activeTaskIdProvider,
  })  : _state = state,
        _sessionPool = sessionPool,
        _activeTaskIdProvider = activeTaskIdProvider;

  final BridgeTransportState _state;
  final BridgeActorSessionPool _sessionPool;
  final String? Function() _activeTaskIdProvider;

  int _permSeq = 0;
  final Map<String, KanbanPendingPermission> _pendingPermissions =
      <String, KanbanPendingPermission>{};

  List<Map<String, dynamic>> toPendingPermissionsJson() {
    return _pendingPermissions.values
        .map((p) => p.toJson())
        .toList(growable: false);
  }

  /// Handles incoming daemon -> client RPC requests (`session/request_permission`).
  Future<Object?> handleIncomingRequest(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method == AcpMethods.sessionRequestPermission) {
      return _handlePermissionRequest(params);
    }

    throw WireJsonRpcException(
      WireJsonRpcErrorCodes.methodNotFound,
      'Unsupported client method: $method',
    );
  }

  Future<Map<String, dynamic>> _handlePermissionRequest(
    Map<String, dynamic> params,
  ) async {
    final sid = (params['sessionId'] as String?) ?? _state.sessionId ?? '';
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
      if (rawMeta[AcpMetaKeys.approval] is Map) {
        approvalMeta = Map<String, dynamic>.from(
          rawMeta[AcpMetaKeys.approval] as Map,
        );
      }
      if (rawMeta[AcpMetaKeys.actor] is Map) {
        actorMeta = Map<String, dynamic>.from(
          rawMeta[AcpMetaKeys.actor] as Map,
        );
      }
    }
    final daemonRequestId = approvalMeta?['requestId'] as String?;
    final toolCallId = toolCall['toolCallId'] as String?;
    final knownActor = _sessionPool.lookupActor(sid);
    final personaId =
        (actorMeta?['personaId'] as String?) ?? knownActor?['personaId'];
    final contextId =
        (actorMeta?['contextId'] as String?) ?? knownActor?['contextId'];
    final resolvedTaskId = (approvalMeta?['taskId'] as String?) ??
        BridgeTransportState.extractCardIdFromContextId(contextId) ??
        _activeTaskIdProvider();

    final policy = _state.permissionPolicy.trim().toLowerCase();
    if (policy == 'allow_once' ||
        policy == 'allow_always' ||
        policy == 'reject_once') {
      _state.emitEvent(<String, dynamic>{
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
    _state.emitEvent(<String, dynamic>{
      'type': 'permission_requested',
      'permission': pending.toJson(),
    });
    return pending.completer.future;
  }

  /// Dynamically switches approval policy (`'interactive'`, `'decision'`, or `'allow_once'`)
  /// while keeping `autoApprove: true|false` backward compatibility and never
  /// polluting Ring 0 `ApprovalGate` with `'allow_always'` ([D-1514] §2.1, [D-4205]).
  Future<Map<String, dynamic>> setPermissionPolicy({
    bool? autoApprove,
    String? policy,
  }) async {
    const validPolicies = <String>{
      'interactive',
      'decision',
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
          'Invalid permission policy "$policy". Expected interactive, decision, allow_once, allow_always, or reject_once.',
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

    if (nextPolicy == 'decision') {
      try {
        final rawRes = await _state.peer.sendRequest(
          AcpMethods.autoApprovalSetMode,
          <String, dynamic>{
            'mode': 'decision',
            'cwd': _state.cwd,
            if (_state.isBotMode) 'agentHomeDir': _state.botHome,
          },
        );
        if (rawRes is Map) {
          _state.applyAutoApprovalStatus(Map<String, dynamic>.from(rawRes));
        }
        if (!_state.decisionApprovalAvailable) {
          throw WireJsonRpcException(
            WireJsonRpcErrorCodes.invalidParams,
            'Decision approval model is unavailable.',
            data: <String, dynamic>{
              'reason': _state.decisionApprovalUnavailableReason ??
                  'DECISION_MODEL_UNAVAILABLE',
            },
          );
        }
      } on WireJsonRpcException catch (e) {
        if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
          _state.decisionApprovalAvailable = false;
          _state.decisionApprovalUnavailableReason = 'AUTO_APPROVAL_UNMOUNTED';
          _state.decisionApprovalModel = null;
          throw const WireJsonRpcException(
            WireJsonRpcErrorCodes.invalidParams,
            'auto_approval service is not mounted on daemon.',
            data: <String, dynamic>{
              'reason': 'AUTO_APPROVAL_UNMOUNTED',
            },
          );
        }
        if (e.data is Map) {
          final rawReason = (e.data as Map)['reason'];
          if (rawReason is String && rawReason.trim().isNotEmpty) {
            _state.decisionApprovalAvailable = false;
            _state.decisionApprovalUnavailableReason = rawReason.trim();
          }
        }
        rethrow;
      }
    } else if (!_state.peer.isClosed) {
      // Best-effort disable daemon-side AI evaluation when leaving decision mode.
      try {
        final rawRes = await _state.peer.sendRequest(
          AcpMethods.autoApprovalSetMode,
          <String, dynamic>{
            'mode': 'interactive',
            'cwd': _state.cwd,
            if (_state.isBotMode) 'agentHomeDir': _state.botHome,
          },
        );
        if (rawRes is Map) {
          _state.applyAutoApprovalStatus(Map<String, dynamic>.from(rawRes));
        }
      } on WireJsonRpcException catch (e) {
        if (e.code != WireJsonRpcErrorCodes.methodNotFound) {
          rethrow;
        }
      } catch (_) {
        // Ignore transport errors during best-effort daemon mode reset.
      }
    }

    _state.permissionPolicy = nextPolicy;
    var drainedCount = 0;

    if (_state.autoApproveEnabled && _pendingPermissions.isNotEmpty) {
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
        _state.emitEvent(<String, dynamic>{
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

    _state.emitEvent(<String, dynamic>{
      'type': 'permission_policy_updated',
      'permissionPolicy': _state.permissionPolicy,
      'autoApprove': _state.autoApproveEnabled,
      'decisionApproval': _state.toDecisionApprovalJson(),
      'resolvedCount': drainedCount,
    });

    return <String, dynamic>{
      'ok': true,
      'permissionPolicy': _state.permissionPolicy,
      'autoApprove': _state.autoApproveEnabled,
      'decisionApproval': _state.toDecisionApprovalJson(),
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
    _state.emitEvent(<String, dynamic>{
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

  void cancelPendingPermissionsForRun(String finishedTaskId) {
    if (_pendingPermissions.isEmpty) {
      return;
    }
    final keysToCancel = <String>[];
    for (final entry in _pendingPermissions.entries) {
      final p = entry.value;
      if (p.sessionId == _state.sessionId &&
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
      _state.emitEvent(<String, dynamic>{
        'type': 'permission_cancelled',
        'requestId': pending.requestId,
      });
    }
  }

  void handlePermissionCancelled(Map<String, dynamic> params) {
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
        _state.emitEvent(<String, dynamic>{
          'type': 'permission_cancelled',
          'requestId': removed.requestId,
        });
      }
    }
  }

  void cancelAllPending() {
    for (final pending in _pendingPermissions.values.toList(growable: false)) {
      if (!pending.completer.isCompleted) {
        pending.completer.complete(<String, dynamic>{
          'outcome': <String, dynamic>{'outcome': 'cancelled'},
        });
      }
    }
    _pendingPermissions.clear();
  }
}
