import 'package:agent_wire/agent_wire.dart';

import '../kanban_wire_constants.dart';
import 'bridge_permission_broker.dart';
import 'bridge_run_queue.dart';
import 'bridge_transport_state.dart';

/// Aggregates daemon board/stack, process, status, persona, growth, queue, and
/// permission state into the Web UI snapshot payload ([D-916] §2.3, [D-1923]).
class BridgeSnapshotBuilder {
  BridgeSnapshotBuilder({
    required BridgeTransportState state,
    required BridgeRunQueue runQueue,
    required BridgePermissionBroker permissionBroker,
    required Future<Map<String, dynamic>> Function() listPersonas,
    required Future<Map<String, dynamic>> Function() getGrowthTimeline,
  })  : _state = state,
        _runQueue = runQueue,
        _permissionBroker = permissionBroker,
        _listPersonas = listPersonas,
        _getGrowthTimeline = getGrowthTimeline;

  final BridgeTransportState _state;
  final BridgeRunQueue _runQueue;
  final BridgePermissionBroker _permissionBroker;
  final Future<Map<String, dynamic>> Function() _listPersonas;
  final Future<Map<String, dynamic>> Function() _getGrowthTimeline;

  /// Fetches current workbench state while preserving the exact legacy
  /// `'type': 'snapshot'` and `'session': {...}` nested structure.
  Future<Map<String, dynamic>> getState() async {
    final sid = _state.requireSessionId();
    List<Map<String, dynamic>> cards = <Map<String, dynamic>>[];
    List<Map<String, dynamic>> processes = <Map<String, dynamic>>[];
    String? boardMode;
    Map<String, dynamic>? boardStatus;
    int? integratingCardCount;

    // 1. Cards: try `_fm_agent_os/board_list` first; transparently fall back to `stack_list` on -32601.
    var loadedFromBoard = false;
    if (_state.supportsBoardRpc) {
      try {
        final rawBoard = await _state.peer.sendRequest(
          WorkbenchKanbanMethods.boardList,
          <String, dynamic>{
            'sessionId': sid,
            if (_state.isBotMode) 'agentHomeDir': _state.botHome,
            'cwd': _state.cwd,
          },
        );
        if (rawBoard is Map && rawBoard['cards'] is List) {
          cards = (rawBoard['cards'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (e) => BridgeTransportState.normalizeCard(
                  Map<String, dynamic>.from(e),
                ),
              )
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
          _state.supportsBoardRpc = false;
        } else {
          rethrow;
        }
      }
    }

    if (!loadedFromBoard) {
      try {
        final rawStack = await _state.peer.sendRequest(
          WorkbenchKanbanMethods.stackList,
          <String, dynamic>{'sessionId': sid},
        );
        if (rawStack is Map && rawStack['tasks'] is List) {
          cards = (rawStack['tasks'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (e) => BridgeTransportState.normalizeCard(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList(growable: false);
        } else if (rawStack is List) {
          cards = rawStack
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (e) => BridgeTransportState.normalizeCard(
                  Map<String, dynamic>.from(e),
                ),
              )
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
      final rawProcs = await _state.peer.sendRequest(
        AcpMethods.processes,
        <String, dynamic>{'sessionId': sid},
      );
      if (rawProcs is Map) {
        if (rawProcs['lead'] is Map) {
          final lead = Map<String, dynamic>.from(rawProcs['lead'] as Map);
          _state.jjChangeId = (lead['jjChangeId'] as String?) ?? _state.jjChangeId;
          _state.jjOpId = (lead['jjOpId'] as String?) ?? _state.jjOpId;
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
    if (_state.supportsStatusRpc) {
      try {
        final rawStatus = await _state.peer.sendRequest(
          AcpMethods.status,
          <String, dynamic>{'sessionId': sid},
        );
        if (rawStatus is Map) {
          final rawPid = rawStatus['daemonPid'];
          if (rawPid is num) {
            _state.daemonPidFromStatus = rawPid.toInt();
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
            _state.cachedRuntimeSettings = Map<String, dynamic>.from(
              rawStatus['runtimeSettings'] as Map,
            );
          }
          if (rawStatus['primarySessionModel'] is Map) {
            final pm = Map<String, dynamic>.from(
              rawStatus['primarySessionModel'] as Map,
            );
            if (pm['effectiveModel'] is String &&
                (pm['effectiveModel'] as String).isNotEmpty) {
              _state.currentModel = pm['effectiveModel'] as String;
            }
            if (pm.containsKey('sessionSelectedModel')) {
              final sel = pm['sessionSelectedModel'];
              _state.primarySessionSelectedModel =
                  (sel is String && sel.isNotEmpty) ? sel : null;
            }
            if (pm['selectedLayer'] is String &&
                (pm['selectedLayer'] as String).isNotEmpty) {
              _state.primaryModelResolutionLayer = pm['selectedLayer'] as String;
            }
          }
          Map<String, dynamic>? autoApprovalStatus;
          if (rawStatus['serviceStatus'] is Map) {
            final serviceStatus = rawStatus['serviceStatus'] as Map;
            if (serviceStatus['auto_approval'] is Map) {
              autoApprovalStatus = Map<String, dynamic>.from(
                serviceStatus['auto_approval'] as Map,
              );
            }
          }
          if (autoApprovalStatus == null && rawStatus['autoApproval'] is Map) {
            autoApprovalStatus = Map<String, dynamic>.from(
              rawStatus['autoApproval'] as Map,
            );
          }
          if (autoApprovalStatus != null) {
            _state.applyAutoApprovalStatus(autoApprovalStatus);
          } else {
            _state.decisionApprovalAvailable = false;
            _state.decisionApprovalUnavailableReason =
                'AUTO_APPROVAL_UNMOUNTED';
            _state.decisionApprovalModel = null;
          }
        }
      } on WireJsonRpcException catch (e) {
        if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
          _state.supportsStatusRpc = false;
        }
      }
    }

    // 4. Bot mode persona & growth summary
    List<Map<String, dynamic>> personas = const <Map<String, dynamic>>[];
    Map<String, dynamic>? growthSummary;
    if (_state.isBotMode) {
      try {
        final pRes = await _listPersonas();
        if (pRes['personas'] is List) {
          personas = (pRes['personas'] as List)
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false);
        }
      } catch (_) {}

      try {
        final gRes = await _getGrowthTimeline();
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

    final queuedMap = _runQueue.buildQueuedPositionMap();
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
        'cwd': _state.cwd,
        'currentModel': _state.currentModel,
        'sessionSelectedModel': _state.primarySessionSelectedModel,
        'modelResolutionLayer': _state.primaryModelResolutionLayer,
        'availableModels': _state.availableModels,
        'currentReasoningEffort': _state.currentReasoningEffort,
        'availableReasoningEfforts': _state.availableReasoningEfforts,
        'jjChangeId': _state.jjChangeId,
        'jjOpId': _state.jjOpId,
        'swappedDirtyPagesTotal': _state.swappedDirtyPagesTotal,
        'activeTaskId': _runQueue.activeTaskId,
      },
      'cards': enrichedCards,
      'processes': processes,
      'queuedRuns': _runQueue.toQueuedRunsJson(),
      'pendingPermissions': _permissionBroker.toPendingPermissionsJson(),
      'daemonPid': _state.daemonPid,
      'mode': boardMode ?? (_state.isBotMode ? 'bot' : 'mode_a'),
      'botMode': _state.isBotMode,
      'botHome': _state.botHome,
      'needsBootstrap': _state.needsBootstrap,
      'personas': personas,
      'growthSummary': ?growthSummary,
      'boardStatus': ?boardStatus,
      if (integratingCardCount != null)
        'integratingCardCount': integratingCardCount
      else if (boardStatus != null && boardStatus['integratingCardCount'] is num)
        'integratingCardCount':
            (boardStatus['integratingCardCount'] as num).toInt(),
      'recentWorkspaces': _state.unmodifiableRecentWorkspaces,
      'activeGroupChat': _state.isGroupChatActive,
      'permissionPolicy': _state.permissionPolicy,
      'autoApprove': _state.autoApproveEnabled,
      'decisionApproval': _state.toDecisionApprovalJson(),
      'runtimeSettings':
          _state.cachedRuntimeSettings ?? BridgeTransportState.defaultRuntimeSettings(),
    };
  }
}
