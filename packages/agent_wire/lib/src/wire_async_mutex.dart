import 'dart:async';

/// Strict FIFO asynchronous mutex with poison-safe lock release ([D-014], [D-1207], [D-1316]).
class WireAsyncMutex {
  bool _locked = false;
  final List<Completer<void>> _waiters = <Completer<void>>[];

  /// Whether the mutex is currently held by an active operation.
  bool get isLocked => _locked;

  /// Executes [action] exclusively in strict FIFO arrival order.
  ///
  /// If [action] throws synchronously or asynchronously, the lock is always
  /// released in `finally` so subsequent waiters are never poisoned.
  Future<T> synchronized<T>(Future<T> Function() action) async {
    if (_locked) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    } else {
      _locked = true;
    }
    try {
      return await action();
    } finally {
      if (_waiters.isNotEmpty) {
        final next = _waiters.removeAt(0);
        next.complete();
      } else {
        _locked = false;
      }
    }
  }
}
