import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/drainable_async_queue.dart';
import '../common/workspace_scoped_registry.dart';

/// Result returned by a registered [BackgroundJobHandler] ([D-2502]).
final class BackgroundJobExecutionResult {
  BackgroundJobExecutionResult({
    required this.status,
    Map<String, dynamic> result = const <String, dynamic>{},
    this.onPersisted,
  }) : result = _validateAndCloneJsonMap(result, 'result');

  final BackgroundJobStatus status;
  final Map<String, dynamic> result;

  /// Optional post-persistence callback invoked once after the final job record
  /// has been atomically written to disk. Exceptions are isolated to `onError`.
  final void Function(BackgroundJobRecord persistedRecord)? onPersisted;
}

/// Execution callback registered by a Ring 1 service for a specific `jobType` ([D-2502]).
typedef BackgroundJobHandler = Future<BackgroundJobExecutionResult> Function(
  BackgroundJobRecord runningRecord, {
  required CancellationToken cancelToken,
});

/// Crash recovery action chosen for an unfinished (`running` / `pending`) persisted job ([D-2502]).
enum BackgroundJobRecoveryAction { requeue, finalize, keepAsIs }

/// Recovery decision returned by a service-owned [BackgroundJobRecoveryHook] ([D-2502]).
final class BackgroundJobRecoveryDecision {
  const BackgroundJobRecoveryDecision({
    required this.action,
    this.updatedRecord,
  });

  const BackgroundJobRecoveryDecision.requeue([this.updatedRecord])
      : action = BackgroundJobRecoveryAction.requeue;

  const BackgroundJobRecoveryDecision.finalize([this.updatedRecord])
      : action = BackgroundJobRecoveryAction.finalize;

  const BackgroundJobRecoveryDecision.keepAsIs()
      : action = BackgroundJobRecoveryAction.keepAsIs,
        updatedRecord = null;

  final BackgroundJobRecoveryAction action;
  final BackgroundJobRecord? updatedRecord;
}

/// Per-service startup recovery callback invoked for unfinished jobs owned by that service ([D-2502]).
typedef BackgroundJobRecoveryHook = Future<BackgroundJobRecoveryDecision>
    Function(BackgroundJobRecord record);

/// Immutable diagnostic snapshot of an active idle delay timer ([D-2502]).
final class BackgroundJobIdleTimerSnapshot {
  BackgroundJobIdleTimerSnapshot({
    required this.timerKey,
    required this.serviceId,
    required DateTime startedAtUtc,
    required DateTime dueAtUtc,
    Map<String, dynamic> metadata = const <String, dynamic>{},
  })  : startedAtUtc = startedAtUtc.toUtc(),
        dueAtUtc = dueAtUtc.toUtc(),
        metadata = Map<String, dynamic>.unmodifiable(
          _validateAndCloneJsonMap(metadata, 'metadata'),
        );

  final String timerKey;
  final String serviceId;
  final DateTime startedAtUtc;
  final DateTime dueAtUtc;
  final Map<String, dynamic> metadata;
}

/// Service-facing persistent background job port scoped to a single `serviceId` ([D-2502], [D-2503]).
abstract interface class BackgroundJobPort {
  String get serviceId;
  bool get isDisposed;
  int get inFlightJobCount;

  void registerHandler(String jobType, BackgroundJobHandler handler);
  void registerRecoveryHook(BackgroundJobRecoveryHook hook);
  String nextJobId();

  Future<BackgroundJobRecord> enqueue({
    required String agentHomeDir,
    required String jobType,
    required String scopeKey,
    String? jobId,
    Map<String, dynamic> payload = const <String, dynamic>{},
    bool wait = false,
  });

  void scheduleIdleTimer({
    required String timerKey,
    required Duration delay,
    required Future<void> Function() onElapsed,
    Map<String, dynamic> metadata = const <String, dynamic>{},
  });

  bool cancelIdleTimer(String timerKey);
  bool hasPendingIdleTimer(String timerKey);
  List<BackgroundJobIdleTimerSnapshot> listIdleTimers();

  String? runningJobIdForScope({
    required String agentHomeDir,
    required String scopeKey,
  });

  /// Snapshot of currently executing jobs owned by this service keyed by `'$canonicalHome::$scopeKey'`.
  Map<String, String> runningJobIdsSnapshot();

  /// Tracks a short-lived async reaction task owned by this service so it can be drained safely.
  void trackTask(Future<void> task);

  /// Waits until all short-lived async tasks tracked by THIS service settle.
  Future<void> drainTrackedTasks();

  /// Read-only cross-service barrier waiting for tracked async reaction tasks across all services.
  Future<void> drainAllTrackedTasks();

  Future<List<BackgroundJobRecord>> recoverForAgentHome(
    String agentHomeDir, {
    bool force = false,
  });

  Future<List<BackgroundJobRecord>> listJobs(
    String agentHomeDir, {
    String? scopeKey,
    BackgroundJobStatus? status,
  });

  Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir);

  Future<void> waitForAllInFlight();
  Future<void> waitForIdle({Duration? timeout});

  /// Idempotently cancels timers, drains this service's tracked tasks, cancels in-flight jobs
  /// (reverting interrupted jobs back to `pending`), and does not affect other services or the engine.
  Future<void> dispose();
}

/// Generic persistent background job engine providing per-`(agentHomeDir, serviceId, scopeKey)`
/// FIFO serialization, Clock DI idle timers, crash recovery delegation, non-destructive skipping
/// of unregistered services, and clean `dispose()` rollback to `pending` ([D-2502]).
final class BackgroundJobEngine {
  BackgroundJobEngine({
    DateTime Function()? clock,
    void Function(String message)? onError,
  })  : _clock = clock ?? DateTime.now,
        _onError = onError ?? _defaultErrorSink {
    _idleWaiters = IdleWaiterGroup(
      isIdle: () => _totalInFlightCount == 0,
      isClosed: () => _disposed && _totalInFlightCount == 0,
    );
  }

  static void _defaultErrorSink(String message) {
    stderr.writeln(message);
  }

  final DateTime Function() _clock;
  final void Function(String message) _onError;
  late final IdleWaiterGroup _idleWaiters;

  final WorkspaceScopedRegistry<AsyncMutex> _scopeLocks =
      WorkspaceScopedRegistry<AsyncMutex>();
  final Map<String, ScopedBackgroundJobPort> _services =
      <String, ScopedBackgroundJobPort>{};
  final Map<String, Set<String>> _recoveredServicesByHome =
      <String, Set<String>>{};

  int _jobSeq = 0;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  int get _totalInFlightCount {
    var total = 0;
    for (final port in _services.values) {
      total += port.inFlightJobCount;
    }
    return total;
  }

  /// Creates and registers a scoped [ScopedBackgroundJobPort] bound to [serviceId].
  ///
  /// Throws [ArgumentError] if [serviceId] violates [BackgroundJobRecord.validServiceIdPattern],
  /// or [StateError] if a scope for [serviceId] has already been created.
  ScopedBackgroundJobPort scopeFor(String serviceId) {
    if (!BackgroundJobRecord.validServiceIdPattern.hasMatch(serviceId)) {
      throw ArgumentError.value(
        serviceId,
        'serviceId',
        'Service ID must match ${BackgroundJobRecord.validServiceIdPattern.pattern}.',
      );
    }
    if (_services.containsKey(serviceId)) {
      throw StateError(
        'BackgroundJobPort scope for service "$serviceId" is already registered.',
      );
    }
    final port = ScopedBackgroundJobPort._(this, serviceId);
    _services[serviceId] = port;
    return port;
  }

  /// Generates a deterministic job identifier (`<YYYYMMDDTHHMMSSZ>_<seq4>_<rand4>`).
  String nextJobId() {
    _jobSeq += 1;
    final now = _clock().toUtc();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final seq = _jobSeq.toString().padLeft(4, '0');
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return '$y$m${d}T$hh$mm${ss}Z_${seq}_$rand';
  }

  /// Recovers unfinished (`running` / `pending`) persistent jobs for [agentHomeDir].
  ///
  /// Jobs owned by unregistered/disposed services or unregistered `jobType` handlers are
  /// skipped completely without reading, rewriting, deleting, or executing them.
  Future<List<BackgroundJobRecord>> recoverJobsForAgentHome(
    String agentHomeDir, {
    bool force = false,
    String? onlyServiceId,
  }) async {
    if (_disposed || agentHomeDir.trim().isEmpty) {
      return const <BackgroundJobRecord>[];
    }

    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final canonicalHome = _canonicalKeyForHome(normalizedHome);
    final alreadyRecovered = _recoveredServicesByHome.putIfAbsent(
      canonicalHome,
      () => <String>{},
    );

    final targetServiceIds = <String>{};
    if (onlyServiceId != null) {
      final port = _services[onlyServiceId];
      if (port != null &&
          !port.isDisposed &&
          (force || !alreadyRecovered.contains(onlyServiceId))) {
        targetServiceIds.add(onlyServiceId);
      }
    } else {
      for (final entry in _services.entries) {
        if (!entry.value.isDisposed &&
            (force || !alreadyRecovered.contains(entry.key))) {
          targetServiceIds.add(entry.key);
        }
      }
    }

    if (targetServiceIds.isEmpty) {
      return const <BackgroundJobRecord>[];
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final jobs = await store.listAll(
      onCorruptedFile: (filePath, error) {
        _onError(
          '[background_job_engine] skipping corrupted job file "$filePath": $error',
        );
      },
    );

    final recovered = <BackgroundJobRecord>[];
    for (final job in jobs) {
      if (!targetServiceIds.contains(job.serviceId)) {
        continue;
      }
      final port = _services[job.serviceId];
      if (port == null || port.isDisposed) {
        continue;
      }
      if (!port._handlers.containsKey(job.jobType)) {
        continue;
      }
      if (job.status != BackgroundJobStatus.running &&
          job.status != BackgroundJobStatus.pending) {
        continue;
      }
      if (port._inFlightJobs.containsKey(job.jobId)) {
        continue;
      }

      final BackgroundJobRecoveryDecision decision;
      try {
        final hook = port._recoveryHook;
        decision = hook != null
            ? await hook(job)
            : _defaultRecoveryDecision(job);
      } on Object catch (error) {
        _onError(
          '[background_job_engine] recovery hook error for "${job.serviceId}/${job.jobType}" (${job.jobId}): $error',
        );
        continue;
      }

      if (port.isDisposed || _disposed) {
        continue;
      }

      switch (decision.action) {
        case BackgroundJobRecoveryAction.requeue:
          final target = decision.updatedRecord ?? job;
          final changed = _shouldPersistRecoveryUpdate(job, target);
          final saveFuture = changed ? store.save(target) : null;
          port._dispatchJob(target, pendingPersist: saveFuture);
          if (saveFuture != null) {
            await saveFuture;
          }
          recovered.add(target);
        case BackgroundJobRecoveryAction.finalize:
          final target = decision.updatedRecord ?? job;
          await store.save(target);
          recovered.add(target);
        case BackgroundJobRecoveryAction.keepAsIs:
          break;
      }
    }

    for (final sid in targetServiceIds) {
      final port = _services[sid];
      if (port != null && !port.isDisposed) {
        alreadyRecovered.add(sid);
      }
    }

    return List<BackgroundJobRecord>.unmodifiable(recovered);
  }

  /// Returns `true` if any registered, non-disposed service currently has an in-flight
  /// job or a persisted `pending`/`running` job for [agentHomeDir].
  ///
  /// Unregistered/unmounted services' persisted jobs do NOT block Bot Home detach.
  Future<bool> hasActiveJobsForAgentHome(String agentHomeDir) async {
    if (agentHomeDir.trim().isEmpty) {
      return false;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final canonicalHome = _canonicalKeyForHome(normalizedHome);

    for (final port in _services.values) {
      if (port.isDisposed) {
        continue;
      }
      if (port._hasInFlightForCanonicalHome(canonicalHome)) {
        return true;
      }
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final jobs = await store.listAll(
      onCorruptedFile: (filePath, error) {
        _onError(
          '[background_job_engine] skipping corrupted job file "$filePath": $error',
        );
      },
    );
    for (final job in jobs) {
      final port = _services[job.serviceId];
      if (port == null || port.isDisposed) {
        continue;
      }
      if (job.status == BackgroundJobStatus.pending ||
          job.status == BackgroundJobStatus.running) {
        return true;
      }
    }
    return false;
  }

  /// Counts `pending`, `running`, and `conflictPending` persisted jobs for [agentHomeDir].
  Future<Map<String, int>> statusCountsForAgentHome(
    String agentHomeDir, {
    String? serviceId,
  }) async {
    if (agentHomeDir.trim().isEmpty) {
      return <String, int>{
        'pending': 0,
        'running': 0,
        'conflictPending': 0,
      };
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final jobs = await BackgroundJobStore(agentHomeDir: normalizedHome).listAll(
      serviceId: serviceId,
      onCorruptedFile: (filePath, error) {
        _onError(
          '[background_job_engine] skipping corrupted job file "$filePath": $error',
        );
      },
    );
    var pending = 0;
    var running = 0;
    var conflictPending = 0;
    for (final job in jobs) {
      switch (job.status) {
        case BackgroundJobStatus.pending:
          pending += 1;
        case BackgroundJobStatus.running:
          running += 1;
        case BackgroundJobStatus.conflictPending:
          conflictPending += 1;
        case BackgroundJobStatus.completed:
        case BackgroundJobStatus.noop:
        case BackgroundJobStatus.failed:
        case BackgroundJobStatus.cancelled:
          break;
      }
    }
    return <String, int>{
      'pending': pending,
      'running': running,
      'conflictPending': conflictPending,
    };
  }

  /// Waits until tracked short-lived async tasks settle (optionally scoped to [serviceId]).
  Future<void> drainTrackedTasks({String? serviceId}) async {
    if (serviceId != null) {
      final port = _services[serviceId];
      if (port != null) {
        await port.drainTrackedTasks();
      }
      return;
    }

    while (true) {
      final snapshot = <Future<void>>[];
      for (final port in _services.values) {
        if (port._trackedTasks.isNotEmpty) {
          snapshot.addAll(port._trackedTasks);
        }
      }
      if (snapshot.isEmpty) {
        break;
      }
      await Future.wait<void>(snapshot);
    }
  }

  /// Waits until all in-flight jobs settle (optionally scoped to [serviceId]).
  Future<void> waitForAllInFlight({String? serviceId}) async {
    if (serviceId != null) {
      final port = _services[serviceId];
      if (port != null) {
        await port.waitForAllInFlight();
      }
      return;
    }

    while (true) {
      final snapshot = <Future<BackgroundJobRecord>>[];
      for (final port in _services.values) {
        if (port._inFlightJobs.isNotEmpty) {
          snapshot.addAll(port._inFlightJobs.values);
        }
      }
      if (snapshot.isEmpty) {
        break;
      }
      await Future.wait<BackgroundJobRecord>(snapshot);
    }
  }

  /// Deterministically waits until all in-flight jobs across all services settle.
  Future<void> waitForIdle({Duration? timeout}) =>
      _idleWaiters.waitForIdle(timeout: timeout);

  /// Idempotently disposes all registered service ports and closes idle waiters.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final ports = List<ScopedBackgroundJobPort>.of(_services.values);
    await Future.wait<void>(ports.map((port) => port.dispose()));
    _idleWaiters.closeAllWaiters();
  }

  BackgroundJobRecoveryDecision _defaultRecoveryDecision(
    BackgroundJobRecord job,
  ) {
    if (job.status == BackgroundJobStatus.pending) {
      return BackgroundJobRecoveryDecision.requeue(job);
    }
    final nowUtc = _clock().toUtc().toIso8601String();
    if (job.recoveryAttempts < 2) {
      return BackgroundJobRecoveryDecision.requeue(
        job.copyWith(
          status: BackgroundJobStatus.pending,
          recoveryAttempts: job.recoveryAttempts + 1,
          updatedAtUtc: nowUtc,
        ),
      );
    }
    return BackgroundJobRecoveryDecision.finalize(
      job.copyWith(
        status: BackgroundJobStatus.failed,
        updatedAtUtc: nowUtc,
        result: <String, dynamic>{
          ...job.result,
          'errorMessage':
              'Exceeded maximum crash recovery attempts (2) for job "${job.jobId}".',
        },
      ),
    );
  }

  static bool _shouldPersistRecoveryUpdate(
    BackgroundJobRecord original,
    BackgroundJobRecord updated,
  ) {
    if (identical(original, updated)) {
      return false;
    }
    return original.status != updated.status ||
        original.recoveryAttempts != updated.recoveryAttempts ||
        original.updatedAtUtc != updated.updatedAtUtc ||
        !identical(original.payload, updated.payload) ||
        !identical(original.result, updated.result);
  }

  static String _canonicalKeyForHome(String normalizedHome) =>
      WorkspaceScopedRegistry.normalizePathKey(
        normalizedHome,
        resolveJjCanonicalStore: true,
      );
}

/// Service-isolated implementation of [BackgroundJobPort] created via [BackgroundJobEngine.scopeFor] ([D-2502]).
final class ScopedBackgroundJobPort implements BackgroundJobPort {
  ScopedBackgroundJobPort._(this._engine, this.serviceId) {
    _idleWaiters = IdleWaiterGroup(
      isIdle: () => _inFlightJobs.isEmpty,
      isClosed: () => isDisposed && _inFlightJobs.isEmpty,
    );
  }

  final BackgroundJobEngine _engine;

  @override
  final String serviceId;

  late final IdleWaiterGroup _idleWaiters;

  final Map<String, BackgroundJobHandler> _handlers =
      <String, BackgroundJobHandler>{};
  BackgroundJobRecoveryHook? _recoveryHook;

  final Map<String, Timer> _idleTimers = <String, Timer>{};
  final Map<String, BackgroundJobIdleTimerSnapshot> _idleTimerSnapshots =
      <String, BackgroundJobIdleTimerSnapshot>{};

  final Map<String, String> _runningJobIdsByScopeKey = <String, String>{};
  final Map<String, String> _inFlightCanonicalHomeByJobId = <String, String>{};
  final Map<String, CancellationTokenSource> _activeCancelSources =
      <String, CancellationTokenSource>{};
  final Map<String, Future<BackgroundJobRecord>> _inFlightJobs =
      <String, Future<BackgroundJobRecord>>{};
  final Set<Future<void>> _trackedTasks = <Future<void>>{};

  bool _disposed = false;

  @override
  bool get isDisposed => _disposed || _engine.isDisposed;

  @override
  int get inFlightJobCount => _inFlightJobs.length;

  @override
  void registerHandler(String jobType, BackgroundJobHandler handler) {
    if (!BackgroundJobRecord.validJobTypePattern.hasMatch(jobType)) {
      throw ArgumentError.value(
        jobType,
        'jobType',
        'Job type must match ${BackgroundJobRecord.validJobTypePattern.pattern}.',
      );
    }
    if (_handlers.containsKey(jobType)) {
      throw StateError(
        'Handler for jobType "$jobType" is already registered on service "$serviceId".',
      );
    }
    _handlers[jobType] = handler;
  }

  @override
  void registerRecoveryHook(BackgroundJobRecoveryHook hook) {
    _recoveryHook = hook;
  }

  @override
  String nextJobId() => _engine.nextJobId();

  @override
  Future<BackgroundJobRecord> enqueue({
    required String agentHomeDir,
    required String jobType,
    required String scopeKey,
    String? jobId,
    Map<String, dynamic> payload = const <String, dynamic>{},
    bool wait = false,
  }) async {
    if (isDisposed) {
      throw StateError('BackgroundJobPort is disposed ($serviceId).');
    }
    if (!_handlers.containsKey(jobType)) {
      throw StateError(
        'No handler registered for jobType "$jobType" on service "$serviceId".',
      );
    }

    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final effectiveJobId = jobId ?? nextJobId();
    if (!BackgroundJobStore.validJobIdPattern.hasMatch(effectiveJobId) ||
        effectiveJobId.contains('..')) {
      throw ArgumentError.value(
        effectiveJobId,
        'jobId',
        'Job ID must match ${BackgroundJobStore.validJobIdPattern.pattern} without "..".',
      );
    }

    final nowUtc = _engine._clock().toUtc().toIso8601String();
    final record = BackgroundJobRecord(
      jobId: effectiveJobId,
      serviceId: serviceId,
      jobType: jobType,
      scopeKey: scopeKey,
      status: BackgroundJobStatus.pending,
      agentHomeDir: normalizedHome,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
      payload: payload,
    );

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final saveFuture = store.save(record);
    // Synchronously acquire FIFO slot BEFORE awaiting async disk I/O so concurrent
    // enqueue calls strictly preserve arrival order ([D-814], [D-2502]).
    final future = _dispatchJob(record, pendingPersist: saveFuture);
    await saveFuture;
    return wait ? future : record;
  }

  @override
  void scheduleIdleTimer({
    required String timerKey,
    required Duration delay,
    required Future<void> Function() onElapsed,
    Map<String, dynamic> metadata = const <String, dynamic>{},
  }) {
    if (isDisposed) {
      return;
    }
    _idleTimers.remove(timerKey)?.cancel();
    final startedAt = _engine._clock().toUtc();
    final dueAt = startedAt.add(delay);
    _idleTimerSnapshots[timerKey] = BackgroundJobIdleTimerSnapshot(
      timerKey: timerKey,
      serviceId: serviceId,
      startedAtUtc: startedAt,
      dueAtUtc: dueAt,
      metadata: metadata,
    );
    _idleTimers[timerKey] = Timer(delay, () {
      _idleTimers.remove(timerKey);
      _idleTimerSnapshots.remove(timerKey);
      if (isDisposed) {
        return;
      }
      trackTask(Future<void>.sync(onElapsed));
    });
  }

  @override
  bool cancelIdleTimer(String timerKey) {
    _idleTimerSnapshots.remove(timerKey);
    final timer = _idleTimers.remove(timerKey);
    if (timer == null) {
      return false;
    }
    timer.cancel();
    return true;
  }

  @override
  bool hasPendingIdleTimer(String timerKey) =>
      _idleTimers.containsKey(timerKey);

  @override
  List<BackgroundJobIdleTimerSnapshot> listIdleTimers() =>
      List<BackgroundJobIdleTimerSnapshot>.unmodifiable(
        _idleTimerSnapshots.values,
      );

  @override
  String? runningJobIdForScope({
    required String agentHomeDir,
    required String scopeKey,
  }) {
    final canonicalHome =
        BackgroundJobEngine._canonicalKeyForHome(p.normalize(p.absolute(agentHomeDir)));
    return _runningJobIdsByScopeKey['$canonicalHome::$scopeKey'];
  }

  @override
  Map<String, String> runningJobIdsSnapshot() =>
      Map<String, String>.unmodifiable(_runningJobIdsByScopeKey);

  @override
  void trackTask(Future<void> task) {
    if (isDisposed) {
      unawaited(
        task.catchError((Object error) {
          _engine._onError(
            '[background_job_engine] tracked task error after dispose for "$serviceId": $error',
          );
        }),
      );
      return;
    }
    late final Future<void> tracked;
    tracked = task.catchError((Object error) {
      _engine._onError(
        '[background_job_engine] tracked task error for "$serviceId": $error',
      );
    }).whenComplete(() {
      _trackedTasks.remove(tracked);
    });
    _trackedTasks.add(tracked);
  }

  @override
  Future<void> drainTrackedTasks() async {
    while (_trackedTasks.isNotEmpty) {
      final snapshot = List<Future<void>>.of(_trackedTasks);
      await Future.wait<void>(snapshot);
    }
  }

  @override
  Future<void> drainAllTrackedTasks() => _engine.drainTrackedTasks();

  @override
  Future<List<BackgroundJobRecord>> recoverForAgentHome(
    String agentHomeDir, {
    bool force = false,
  }) =>
      _engine.recoverJobsForAgentHome(
        agentHomeDir,
        force: force,
        onlyServiceId: serviceId,
      );

  @override
  Future<List<BackgroundJobRecord>> listJobs(
    String agentHomeDir, {
    String? scopeKey,
    BackgroundJobStatus? status,
  }) {
    if (agentHomeDir.trim().isEmpty) {
      return Future<List<BackgroundJobRecord>>.value(
        const <BackgroundJobRecord>[],
      );
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    return BackgroundJobStore(agentHomeDir: normalizedHome).listAll(
      serviceId: serviceId,
      scopeKey: scopeKey,
      status: status,
      onCorruptedFile: (filePath, error) {
        _engine._onError(
          '[background_job_engine] skipping corrupted job file "$filePath": $error',
        );
      },
    );
  }

  @override
  Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir) =>
      _engine.statusCountsForAgentHome(agentHomeDir, serviceId: serviceId);

  @override
  Future<void> waitForAllInFlight() async {
    while (_inFlightJobs.isNotEmpty) {
      final snapshot = List<Future<BackgroundJobRecord>>.of(
        _inFlightJobs.values,
      );
      await Future.wait<BackgroundJobRecord>(snapshot);
    }
  }

  @override
  Future<void> waitForIdle({Duration? timeout}) =>
      _idleWaiters.waitForIdle(timeout: timeout);

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;

    for (final timer in _idleTimers.values) {
      timer.cancel();
    }
    _idleTimers.clear();
    _idleTimerSnapshots.clear();

    await drainTrackedTasks();

    for (final source in _activeCancelSources.values) {
      source.cancel('BackgroundJobPort.dispose($serviceId)');
    }

    await waitForAllInFlight();
    _idleWaiters.closeAllWaiters();
  }

  bool _hasInFlightForCanonicalHome(String canonicalHome) {
    for (final home in _inFlightCanonicalHomeByJobId.values) {
      if (home == canonicalHome) {
        return true;
      }
    }
    return false;
  }

  Future<BackgroundJobRecord> _dispatchJob(
    BackgroundJobRecord initialRecord, {
    Future<void>? pendingPersist,
  }) {
    final existing = _inFlightJobs[initialRecord.jobId];
    if (existing != null) {
      return existing;
    }

    final canonicalHome =
        BackgroundJobEngine._canonicalKeyForHome(initialRecord.agentHomeDir);
    final scopeSnapshotKey = '$canonicalHome::${initialRecord.scopeKey}';
    final lockKey = '$canonicalHome::$serviceId::${initialRecord.scopeKey}';
    final scopeLock =
        _engine._scopeLocks.getOrCreate(lockKey, AsyncMutex.new);
    final cancelSource = CancellationTokenSource();
    final cancelToken = cancelSource.token;
    _activeCancelSources[initialRecord.jobId] = cancelSource;
    _inFlightCanonicalHomeByJobId[initialRecord.jobId] = canonicalHome;

    final future = scopeLock.synchronized(() async {
      if (pendingPersist != null) {
        await pendingPersist;
      }
      final store = BackgroundJobStore(agentHomeDir: initialRecord.agentHomeDir);

      // If disposed while waiting in FIFO queue, leave persisted as pending.
      if (isDisposed || cancelToken.isCancelled) {
        final pendingRec = initialRecord.copyWith(
          status: BackgroundJobStatus.pending,
          updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
        );
        await store.save(pendingRec);
        return pendingRec;
      }

      final handler = _handlers[initialRecord.jobType];
      if (handler == null) {
        final pendingRec = initialRecord.copyWith(
          status: BackgroundJobStatus.pending,
          updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
        );
        await store.save(pendingRec);
        return pendingRec;
      }

      // Mark running atomically on disk before executing.
      final runningRec = initialRecord.copyWith(
        status: BackgroundJobStatus.running,
        updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
      );
      await store.save(runningRec);
      _runningJobIdsByScopeKey[scopeSnapshotKey] = runningRec.jobId;

      final BackgroundJobExecutionResult runResult;
      try {
        runResult = await handler(
          runningRec,
          cancelToken: cancelToken,
        );
      } on Object catch (error) {
        if (isDisposed || cancelToken.isCancelled) {
          final reverted = runningRec.copyWith(
            status: BackgroundJobStatus.pending,
            updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
          );
          await store.save(reverted);
          return reverted;
        }
        _engine._onError(
          '[background_job_engine] handler error for "${runningRec.serviceId}/${runningRec.jobType}" (${runningRec.jobId}): $error',
        );
        final failedRec = runningRec.copyWith(
          status: BackgroundJobStatus.failed,
          updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
          result: <String, dynamic>{
            'errorMessage': '$error',
          },
        );
        await store.save(failedRec);
        return failedRec;
      } finally {
        if (_runningJobIdsByScopeKey[scopeSnapshotKey] == runningRec.jobId) {
          _runningJobIdsByScopeKey.remove(scopeSnapshotKey);
        }
      }

      // If interrupted by dispose(), atomically revert status back to pending.
      if ((isDisposed || cancelToken.isCancelled) &&
          runResult.status == BackgroundJobStatus.cancelled) {
        final reverted = runningRec.copyWith(
          status: BackgroundJobStatus.pending,
          updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
        );
        await store.save(reverted);
        return reverted;
      }

      final finalRec = runningRec.copyWith(
        status: runResult.status,
        updatedAtUtc: _engine._clock().toUtc().toIso8601String(),
        result: runResult.result,
      );
      await store.save(finalRec);

      final onPersisted = runResult.onPersisted;
      if (onPersisted != null) {
        try {
          onPersisted(finalRec);
        } on Object catch (error) {
          _engine._onError(
            '[background_job_engine] onPersisted callback error for "${finalRec.serviceId}/${finalRec.jobType}" (${finalRec.jobId}): $error',
          );
        }
      }

      return finalRec;
    });

    _inFlightJobs[initialRecord.jobId] = future;
    future.whenComplete(() {
      _inFlightJobs.remove(initialRecord.jobId);
      _inFlightCanonicalHomeByJobId.remove(initialRecord.jobId);
      _activeCancelSources.remove(initialRecord.jobId);
      _idleWaiters.notifyStateChanged();
      _engine._idleWaiters.notifyStateChanged();
    });
    return future;
  }
}

Map<String, dynamic> _validateAndCloneJsonMap(
  Map<String, dynamic> source,
  String path,
) {
  final out = <String, dynamic>{};
  source.forEach((key, value) {
    out[key] = _validateAndCloneJsonValue(value, '$path.$key');
  });
  return Map<String, dynamic>.unmodifiable(out);
}

Object? _validateAndCloneJsonValue(Object? value, String path) {
  if (value == null || value is bool || value is String || value is int) {
    return value;
  }
  if (value is double) {
    if (!value.isFinite) {
      throw ArgumentError.value(
        value,
        path,
        'Non-finite double values (NaN / Infinity) are not JSON-compatible.',
      );
    }
    return value;
  }
  if (value is List) {
    final cloned = <dynamic>[
      for (var i = 0; i < value.length; i++)
        _validateAndCloneJsonValue(value[i], '$path[$i]'),
    ];
    return List<dynamic>.unmodifiable(cloned);
  }
  if (value is Map) {
    final cloned = <String, dynamic>{};
    value.forEach((key, entryValue) {
      if (key is! String) {
        throw ArgumentError.value(
          key,
          path,
          'Map keys must be String for JSON compatibility.',
        );
      }
      cloned[key] = _validateAndCloneJsonValue(entryValue, '$path.$key');
    });
    return Map<String, dynamic>.unmodifiable(cloned);
  }
  throw ArgumentError.value(
    value,
    path,
    'Value of type ${value.runtimeType} is not JSON-compatible.',
  );
}
