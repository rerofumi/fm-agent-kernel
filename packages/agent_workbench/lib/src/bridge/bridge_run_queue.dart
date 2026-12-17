import 'dart:async';
import 'dart:collection';

import 'package:agent_wire/agent_wire.dart';

import 'bridge_transport_state.dart';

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

/// Mode A FIFO execution queue avoiding concurrent `session/prompt` (`-32000`) ([D-323] §4.3, [D-1923]).
class BridgeRunQueue {
  BridgeRunQueue({
    required BridgeTransportState state,
    required void Function(String finishedTaskId)
        onRunFinishedCancelPermissions,
  })  : _state = state,
        _onRunFinishedCancelPermissions = onRunFinishedCancelPermissions;

  final BridgeTransportState _state;
  final void Function(String finishedTaskId) _onRunFinishedCancelPermissions;

  final Queue<KanbanQueuedRun> _queuedRuns = Queue<KanbanQueuedRun>();
  KanbanQueuedRun? _activeRun;
  bool _drainingQueue = false;

  bool get hasActiveRun => _activeRun != null;
  int get queuedRunCount => _queuedRuns.length;
  String? get activeTaskId => _activeRun?.taskId;

  /// Enqueues a card prompt into the FIFO queue.
  Future<Map<String, dynamic>> enqueueRun({
    required String taskId,
    String? prompt,
    String? model,
    String? reasoningEffort,
    String executionMode = 'single',
  }) {
    _state.requireSessionId();
    final normalizedEffort =
        _state.validateOptionalReasoningEffort(reasoningEffort);
    if (_state.disposed) {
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
    _state.emitEvent(<String, dynamic>{
      'type': 'queue_changed',
      'taskId': taskId,
      'queuedCount': _queuedRuns.length,
    });
    _drainQueue();
    return item.completer.future;
  }

  /// Removes the first queued run matching [taskId] (for `SIGKILL` on queued items).
  bool removeQueuedTask(String taskId) {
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
    if (removed == null) {
      return false;
    }
    if (!removed.completer.isCompleted) {
      removed.completer.complete(<String, dynamic>{
        'stopReason': 'cancelled',
        'removedFromQueue': true,
      });
    }
    _state.emitEvent(<String, dynamic>{
      'type': 'queue_changed',
      'taskId': taskId,
      'removedFromQueue': true,
    });
    return true;
  }

  Map<String, int> buildQueuedPositionMap() {
    final queuedMap = <String, int>{};
    var pos = 1;
    for (final item in _queuedRuns) {
      queuedMap[item.taskId] = pos++;
    }
    return queuedMap;
  }

  List<Map<String, dynamic>> toQueuedRunsJson() {
    return _queuedRuns
        .toList(growable: false)
        .asMap()
        .entries
        .map((e) => e.value.toJson(e.key + 1))
        .toList(growable: false);
  }

  /// Completes all queued runs with [WireJsonRpcPeerClosedException] on dispose or unexpected exit.
  void failAllQueued() {
    while (_queuedRuns.isNotEmpty) {
      final item = _queuedRuns.removeFirst();
      if (!item.completer.isCompleted) {
        item.completer.completeError(const WireJsonRpcPeerClosedException());
      }
    }
  }

  void _drainQueue() {
    if (_drainingQueue || _state.disposed) {
      return;
    }
    _drainingQueue = true;
    unawaited(_drainLoop());
  }

  Future<void> _drainLoop() async {
    try {
      while (!_state.disposed && _activeRun == null && _queuedRuns.isNotEmpty) {
        final next = _queuedRuns.removeFirst();
        _activeRun = next;
        _state.emitEvent(<String, dynamic>{
          'type': 'run_started',
          'taskId': next.taskId,
        });

        try {
          final meta = <String, dynamic>{
            AcpMetaKeys.taskId: next.taskId,
            AcpMetaKeys.executionMode: next.executionMode,
            if (next.model != null && next.model!.isNotEmpty)
              AcpMetaKeys.modelOverride: next.model,
            if (next.reasoningEffort != null &&
                next.reasoningEffort!.isNotEmpty)
              AcpMetaKeys.reasoningEffortOverride: next.reasoningEffort,
          };
          final raw = await _state.peer.sendRequest(
            AcpMethods.sessionPrompt,
            <String, dynamic>{
              'sessionId': _state.requireSessionId(),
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
          _onRunFinishedCancelPermissions(next.taskId);
          _activeRun = null;
          _state.emitEvent(<String, dynamic>{
            'type': 'run_finished',
            'taskId': next.taskId,
          });
        }
      }
    } finally {
      _drainingQueue = false;
    }
  }
}
