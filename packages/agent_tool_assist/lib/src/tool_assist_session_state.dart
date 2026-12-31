import 'dart:collection';

import 'package:agent_kernel/agent_kernel.dart';

/// Per-`(sessionId, pid)` consecutive failure tracker for Doom-Loop detection ([D-4101], [D-4104]).
final class ToolAssistActorFailureTracker {
  ToolAssistActorFailureTracker({
    this.lastFingerprint,
    this.lastSyscallName,
    this.consecutiveCount = 0,
    this.softWarnedForFingerprint = false,
  });

  String? lastFingerprint;
  String? lastSyscallName;
  int consecutiveCount;
  bool softWarnedForFingerprint;

  void reset() {
    lastFingerprint = null;
    lastSyscallName = null;
    consecutiveCount = 0;
    softWarnedForFingerprint = false;
  }
}

/// Session-scoped state shared between [ToolAssistSyscallHook] and [ToolAssistLlmHook] ([D-4101], [D-4104]).
///
/// Tracks consecutive failures keyed by `(sessionId, pid)` so parent and child
/// processes inherited via `KernelBootstrapConfig.deriveChildSession` never
/// cross-contaminate each other's counters. Entries are bounded by an LRU cap.
final class ToolAssistSessionState {
  ToolAssistSessionState({this.maxTrackedActors = defaultMaxTrackedActors}) {
    if (maxTrackedActors < 1) {
      throw ArgumentError.value(
        maxTrackedActors,
        'maxTrackedActors',
        'Must be >= 1.',
      );
    }
  }

  static const int defaultMaxTrackedActors = 256;

  final int maxTrackedActors;
  final LinkedHashMap<String, ToolAssistActorFailureTracker> _trackers =
      LinkedHashMap<String, ToolAssistActorFailureTracker>();

  /// Number of currently tracked `(sessionId, pid)` entries.
  int get trackedActorCount => _trackers.length;

  /// Deterministically builds a failure fingerprint for `(syscallName, args)`
  /// using [ApprovalGate.canonicalJsonEncode] ([D-4104]).
  static String computeFingerprint(
    String syscallName,
    Map<String, dynamic> args,
  ) {
    return '$syscallName\u0000${ApprovalGate.canonicalJsonEncode(args)}';
  }

  static String _actorKey(String sessionId, Pid pid) => '$sessionId\u0000$pid';

  /// Returns the current tracker for `(sessionId, pid)` without mutating LRU order.
  ToolAssistActorFailureTracker? peek({
    required String sessionId,
    required Pid pid,
  }) {
    return _trackers[_actorKey(sessionId, pid)];
  }

  /// Resets the consecutive failure counter for `(sessionId, pid)` after a successful syscall.
  void recordSuccess({required String sessionId, required Pid pid}) {
    final key = _actorKey(sessionId, pid);
    final existing = _trackers.remove(key);
    if (existing != null) {
      existing.reset();
      _trackers[key] = existing;
    }
  }

  /// Records a failed syscall for `(sessionId, pid)` and returns the updated tracker.
  ToolAssistActorFailureTracker recordFailure({
    required String sessionId,
    required Pid pid,
    required String syscallName,
    required String fingerprint,
  }) {
    final key = _actorKey(sessionId, pid);
    final existing = _trackers.remove(key);
    final tracker = existing ?? ToolAssistActorFailureTracker();

    if (tracker.lastFingerprint == fingerprint) {
      tracker.consecutiveCount += 1;
      tracker.lastSyscallName = syscallName;
    } else {
      tracker.lastFingerprint = fingerprint;
      tracker.lastSyscallName = syscallName;
      tracker.consecutiveCount = 1;
      tracker.softWarnedForFingerprint = false;
    }

    _trackers[key] = tracker;
    while (_trackers.length > maxTrackedActors) {
      _trackers.remove(_trackers.keys.first);
    }
    return tracker;
  }

  /// Clears all tracked actor states.
  void clear() {
    _trackers.clear();
  }
}
