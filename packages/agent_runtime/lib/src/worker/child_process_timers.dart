import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';

/// Wall-time and Heartbeat stall timer controller for a Ring 3 child process,
/// supporting coordinated pause/resume across `SIGSTOP` and `waitingApproval` ([D-312], [D-315], [D-1313]).
class ChildProcessTimers {
  ChildProcessTimers({
    required this.pcb,
    required this.maxSteps,
    required this.heartbeatTimeoutMs,
    this.remainingWallTimeMs,
    Stopwatch? stopwatch,
  })  : stopwatch = stopwatch ?? (Stopwatch()..start()),
        remainingHeartbeatMs = heartbeatTimeoutMs,
        lastHeartbeatAtUtc = DateTime.now().toUtc();

  final ProcessControlBlock pcb;
  final int maxSteps;
  final int heartbeatTimeoutMs;
  final Stopwatch stopwatch;
  final Stopwatch wallStopwatch = Stopwatch();
  final Stopwatch idleStopwatch = Stopwatch();

  Timer? wallTimer;
  int? remainingWallTimeMs;
  DateTime? pausedAtUtc;

  Timer? heartbeatTimer;
  int remainingHeartbeatMs;
  bool isHeartbeatPaused = false;
  bool isSigstopPaused = false;
  bool isApprovalPaused = false;
  DateTime lastHeartbeatAtUtc;

  bool get isTimerPaused => isSigstopPaused || isApprovalPaused;

  /// Updates `SIGSTOP` and/or `waitingApproval` pause flags.
  ///
  /// Both wall-time and heartbeat countdowns pause once when entering a paused
  /// region (either flag true) and resume once when leaving it (both flags false),
  /// shifting `pcb.quotaUsage.startedAtUtc` by the paused duration so wall-time
  /// quota enforcement never penalizes suspended or approval-waiting periods.
  void updatePauseState({
    bool? sigstopPaused,
    bool? approvalPaused,
    required bool isCompleted,
    required bool isCompleting,
    required void Function() onWallTimeout,
    required void Function() onHeartbeatTimeout,
  }) {
    final wasPaused = isTimerPaused;
    if (sigstopPaused != null) {
      isSigstopPaused = sigstopPaused;
    }
    if (approvalPaused != null) {
      isApprovalPaused = approvalPaused;
    }
    final nowPaused = isTimerPaused;

    if (!wasPaused && nowPaused) {
      if (isCompleted || isCompleting) {
        return;
      }
      // Pause wall-clock timer once on entering paused region.
      wallTimer?.cancel();
      wallTimer = null;
      wallStopwatch.stop();
      if (remainingWallTimeMs != null) {
        final rem = remainingWallTimeMs! - wallStopwatch.elapsedMilliseconds;
        remainingWallTimeMs = rem < 1 ? 1 : rem;
        wallStopwatch.reset();
      }
      pausedAtUtc = DateTime.now().toUtc();

      // Pause heartbeat timer once on entering paused region.
      heartbeatTimer?.cancel();
      heartbeatTimer = null;
      idleStopwatch.stop();
      final remHb = heartbeatTimeoutMs - idleStopwatch.elapsedMilliseconds;
      remainingHeartbeatMs = remHb < 1 ? 1 : remHb;
      isHeartbeatPaused = true;
    } else if (wasPaused && !nowPaused) {
      if (isCompleted || isCompleting) {
        return;
      }
      final pausedAt = pausedAtUtc;
      if (pausedAt != null) {
        final pausedDuration = DateTime.now().toUtc().difference(pausedAt);
        if (pcb.quotaUsage.startedAtUtc != null) {
          pcb.quotaUsage.startedAtUtc =
              pcb.quotaUsage.startedAtUtc!.add(pausedDuration);
        }
        pausedAtUtc = null;
      }
      startWallTimer(onWallTimeout, isCompleted: isCompleted);
      isHeartbeatPaused = false;
      idleStopwatch.start();
      final ms = remainingHeartbeatMs < 1 ? 1 : remainingHeartbeatMs;
      heartbeatTimer?.cancel();
      heartbeatTimer = Timer(Duration(milliseconds: ms), onHeartbeatTimeout);
    }
  }

  void startWallTimer(
    void Function() onTimeout, {
    required bool isCompleted,
  }) {
    if (remainingWallTimeMs == null || isCompleted) {
      return;
    }
    wallTimer?.cancel();
    wallStopwatch
      ..reset()
      ..start();
    final ms = remainingWallTimeMs! < 1 ? 1 : remainingWallTimeMs!;
    wallTimer = Timer(Duration(milliseconds: ms), onTimeout);
  }

  void startHeartbeatTimer(
    void Function() onTimeout, {
    required bool isCompleted,
  }) {
    if (isCompleted || isHeartbeatPaused) {
      return;
    }
    heartbeatTimer?.cancel();
    idleStopwatch
      ..reset()
      ..start();
    remainingHeartbeatMs = heartbeatTimeoutMs < 1 ? 1 : heartbeatTimeoutMs;
    heartbeatTimer = Timer(
      Duration(milliseconds: remainingHeartbeatMs),
      onTimeout,
    );
  }

  void recordHeartbeat(
    void Function() onTimeout, {
    required bool isCompleted,
  }) {
    lastHeartbeatAtUtc = DateTime.now().toUtc();
    remainingHeartbeatMs = heartbeatTimeoutMs < 1 ? 1 : heartbeatTimeoutMs;
    heartbeatTimer?.cancel();
    heartbeatTimer = null;
    if (isHeartbeatPaused || isCompleted) {
      idleStopwatch
        ..stop()
        ..reset();
      return;
    }
    idleStopwatch
      ..reset()
      ..start();
    heartbeatTimer = Timer(
      Duration(milliseconds: remainingHeartbeatMs),
      onTimeout,
    );
  }

  void stopAll() {
    wallTimer?.cancel();
    wallTimer = null;
    heartbeatTimer?.cancel();
    heartbeatTimer = null;
    wallStopwatch.stop();
    idleStopwatch.stop();
    stopwatch.stop();
  }

  ChildHeartbeatSnapshot buildHeartbeatSnapshot({
    required bool isCompleted,
    required int currentStep,
    required int totalSyscalls,
    required String? activeSyscall,
    required String? lastSyscall,
    required int consecutiveErrors,
    required String? lastErrorReason,
  }) {
    return ChildHeartbeatSnapshot(
      currentStep: currentStep,
      maxSteps: maxSteps,
      totalSyscalls: totalSyscalls,
      elapsedMs: stopwatch.elapsedMilliseconds,
      idleMs: idleStopwatch.elapsedMilliseconds,
      heartbeatTimeoutMs: heartbeatTimeoutMs,
      lastHeartbeatAt: lastHeartbeatAtUtc.toIso8601String(),
      isPaused: !isCompleted &&
          (isTimerPaused ||
              pcb.state == ProcessState.stopped ||
              pcb.state == ProcessState.waitingApproval),
      activeSyscall: activeSyscall,
      lastSyscall: lastSyscall,
      consecutiveErrors: consecutiveErrors,
      lastErrorReason: lastErrorReason,
    );
  }
}
