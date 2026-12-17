import 'dart:async';
import 'dart:collection';

/// Deterministic `waitForIdle({Duration? timeout})` tracker reusable with custom
/// priority/deduplicating queue orchestrators ([D-1917]).
///
/// Guarantees:
/// - Zero leaked [Completer]s when `waitForIdle(timeout: ...)` expires.
/// - Safe chained-enqueue settling via microtask/event-loop turn verification.
/// - Immediate waiter release on [closeAllWaiters] to prevent shutdown hangs.
class IdleWaiterGroup {
  IdleWaiterGroup({
    required bool Function() isIdle,
    bool Function()? isClosed,
  })  : _isIdle = isIdle,
        _isClosedProvider = isClosed;

  final bool Function() _isIdle;
  final bool Function()? _isClosedProvider;
  final List<Completer<void>> _waiters = <Completer<void>>[];
  bool _closed = false;

  bool get _effectivelyClosed => _closed || (_isClosedProvider?.call() ?? false);

  /// Number of currently suspended `waitForIdle` waiters (useful for leak verification).
  int get pendingWaiterCount => _waiters.length;

  /// Waits until [_isIdle] becomes `true` and remains `true` across a `Duration.zero`
  /// turn (so chained follow-up enqueues are observed), or until closed.
  Future<void> waitForIdle({Duration? timeout}) {
    Completer<void>? activeWaiter;
    var timedOut = false;

    Future<void> drain() async {
      while (!timedOut) {
        if (!_isIdle() && !_effectivelyClosed) {
          final waiter = Completer<void>();
          activeWaiter = waiter;
          _waiters.add(waiter);
          try {
            await waiter.future;
          } finally {
            _waiters.remove(waiter);
            if (identical(activeWaiter, waiter)) {
              activeWaiter = null;
            }
          }
        }
        if (timedOut) {
          return;
        }
        await Future<void>.delayed(Duration.zero);
        if (timedOut || _isIdle() || _effectivelyClosed) {
          return;
        }
      }
    }

    final future = drain();
    if (timeout == null) {
      return future;
    }
    return future.timeout(
      timeout,
      onTimeout: () {
        timedOut = true;
        if (activeWaiter != null) {
          _waiters.remove(activeWaiter);
          activeWaiter = null;
        }
        throw TimeoutException(
          'Timed out waiting for async queue to become idle.',
          timeout,
        );
      },
    );
  }

  /// Wakes all pending waiters if the queue is currently idle or closed.
  void notifyStateChanged() {
    if (!_isIdle() && !_effectivelyClosed) {
      return;
    }
    _completeAllWaiters();
  }

  /// Marks this waiter group closed and immediately wakes all pending waiters.
  void closeAllWaiters() {
    _closed = true;
    _completeAllWaiters();
  }

  void _completeAllWaiters() {
    if (_waiters.isEmpty) {
      return;
    }
    final snapshot = List<Completer<void>>.from(_waiters);
    _waiters.clear();
    for (final waiter in snapshot) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }
}

class _LaneTask {
  _LaneTask(this.run);

  final Future<void> Function() run;
}

class _LaneQueue {
  bool active = false;
  final Queue<_LaneTask> pending = Queue<_LaneTask>();
}

/// Keyed per-lane FIFO async queue with concurrent cross-lane execution and
/// deterministic [waitForIdle] draining ([D-1917]).
class DrainableAsyncQueue {
  DrainableAsyncQueue({bool Function()? externalIsIdle})
      : _externalIsIdle = externalIsIdle {
    _idleWaiters = IdleWaiterGroup(
      isIdle: () => isIdle,
      isClosed: () => _closed,
    );
  }

  final bool Function()? _externalIsIdle;
  final Map<String, _LaneQueue> _lanes = <String, _LaneQueue>{};
  late final IdleWaiterGroup _idleWaiters;

  int _activeCount = 0;
  int _queuedCount = 0;
  bool _closed = false;

  /// Number of tasks currently executing across all lanes.
  int get activeCount => _activeCount;

  /// Number of tasks waiting in lane queues.
  int get queuedCount => _queuedCount;

  /// Whether zero tasks are active, zero are queued, and any external idle predicate holds.
  bool get isIdle =>
      _activeCount == 0 &&
      _queuedCount == 0 &&
      (_externalIsIdle?.call() ?? true);

  /// Number of pending `waitForIdle` waiters.
  int get pendingWaiterCount => _idleWaiters.pendingWaiterCount;

  /// Enqueues [task] into [laneKey] for FIFO serialization within that lane.
  ///
  /// Tasks in different [laneKey]s execute concurrently.
  Future<R> enqueueInLane<R>(
    String laneKey,
    Future<R> Function() task,
  ) {
    final completer = Completer<R>();
    final lane = _lanes.putIfAbsent(laneKey, _LaneQueue.new);
    _queuedCount += 1;
    lane.pending.add(
      _LaneTask(() async {
        try {
          final result = await task();
          if (!completer.isCompleted) {
            completer.complete(result);
          }
        } on Object catch (e, st) {
          if (!completer.isCompleted) {
            completer.completeError(e, st);
          }
        }
      }),
    );
    unawaited(_pumpLane(laneKey));
    return completer.future;
  }

  /// Deterministically waits until all active and queued tasks (including chained
  /// follow-up tasks enqueued during completion) settle.
  Future<void> waitForIdle({Duration? timeout}) =>
      _idleWaiters.waitForIdle(timeout: timeout);

  /// Notifies idle waiters when external state monitored by this queue changes.
  void notifyStateChanged() => _idleWaiters.notifyStateChanged();

  /// Completes all pending `waitForIdle` waiters immediately (e.g., on shutdown).
  void closeAllWaiters() {
    _closed = true;
    _idleWaiters.closeAllWaiters();
  }

  Future<void> _pumpLane(String laneKey) async {
    final lane = _lanes[laneKey];
    if (lane == null || lane.active || lane.pending.isEmpty) {
      notifyStateChanged();
      return;
    }

    lane.active = true;
    try {
      while (lane.pending.isNotEmpty) {
        final next = lane.pending.removeFirst();
        _queuedCount -= 1;
        _activeCount += 1;
        try {
          await next.run();
        } finally {
          _activeCount -= 1;
        }
      }
    } finally {
      lane.active = false;
      if (lane.pending.isEmpty) {
        _lanes.remove(laneKey);
      }
      notifyStateChanged();
    }
  }
}
