import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';

import 'models_config.dart';

/// Lease returned by [ProviderExecutionQueue.acquire]; MUST be released in a `finally` block ([D-816]).
abstract interface class ProviderQueueLease {
  String get providerId;
  ExecutionPriority get priority;
  Duration get waitedDuration;
  void release();
}

/// Snapshot of a single provider's queue state exposed via `_fm_agent_os/status` ([D-816], `TA-02`).
class ProviderBucketStatus {
  const ProviderBucketStatus({
    required this.providerId,
    required this.maxConcurrent,
    required this.inFlightCount,
    required this.maxObservedInFlight,
    required this.queuedHigh,
    required this.queuedNormal,
    required this.queuedLow,
    required this.completedStepsTotal,
  });

  final String providerId;
  final int maxConcurrent;
  final int inFlightCount;
  final int maxObservedInFlight;
  final int queuedHigh;
  final int queuedNormal;
  final int queuedLow;
  final int completedStepsTotal;

  int get totalQueued => queuedHigh + queuedNormal + queuedLow;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'maxConcurrent': maxConcurrent,
        'inFlightCount': inFlightCount,
        'maxObservedInFlight': maxObservedInFlight,
        'completedStepsTotal': completedStepsTotal,
        'queuedByPriority': <String, int>{
          'high': queuedHigh,
          'normal': queuedNormal,
          'low': queuedLow,
        },
      };
}

/// Daemon-wide priority execution queue arbitrating `sys_llm_chat` 1-step calls per provider ([D-816]).
class ProviderExecutionQueue {
  ProviderExecutionQueue({
    Map<String, int>? configuredMaxConcurrency,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (configuredMaxConcurrency != null) {
      for (final entry in configuredMaxConcurrency.entries) {
        final normalizedId = entry.key.trim().toLowerCase();
        if (normalizedId.isEmpty) {
          continue;
        }
        final limit = _sanitizeConcurrencyLimit(normalizedId, entry.value);
        _buckets[normalizedId] = _ProviderBucket(
          providerId: normalizedId,
          maxConcurrent: limit,
        );
      }
    }
  }

  final DateTime Function() _clock;
  final Map<String, _ProviderBucket> _buckets = <String, _ProviderBucket>{};
  int _arrivalSeq = 0;

  /// Returns the safe default concurrency limit for [providerId] ([D-816] §4.2).
  static int defaultMaxConcurrentFor(String providerId) {
    final parsed = LlmProviderId.tryParse(providerId);
    if (parsed != null) {
      return ProviderModelsConfig.defaultMaxConcurrentRequests(parsed);
    }
    return 1;
  }

  /// Updates configured limits from merged [ModelsConfig] without dropping active leases or waiters.
  void applyModelsConfig(ModelsConfig config) {
    for (final provider in LlmProviderId.values) {
      final cfg = config.forProvider(provider);
      final limit = _sanitizeConcurrencyLimit(
        provider.id,
        cfg.effectiveMaxConcurrentRequests,
      );
      final bucket = _buckets.putIfAbsent(
        provider.id,
        () => _ProviderBucket(
          providerId: provider.id,
          maxConcurrent: limit,
        ),
      );
      bucket.maxConcurrent = limit;
      _drainBucket(bucket);
    }
  }

  /// Acquires 1 execution slot for [providerId] ordered by `(priority DESC, arrivalSeq ASC)`.
  ///
  /// If [cancelToken] is already cancelled or becomes cancelled while waiting in the queue,
  /// removes the waiter immediately WITHOUT consuming a slot and throws
  /// `LlmDriverException(SyscallError(code: SyscallErrorCode.ecancelled, ...))`.
  Future<ProviderQueueLease> acquire({
    required String providerId,
    required ExecutionPriority priority,
    CancellationToken? cancelToken,
    String? debugOwnerId,
  }) {
    final normalizedId = providerId.trim().toLowerCase();
    if (cancelToken?.isCancelled ?? false) {
      return Future<ProviderQueueLease>.error(
        _cancelledException(normalizedId),
      );
    }

    final bucket = _buckets.putIfAbsent(
      normalizedId,
      () => _ProviderBucket(
        providerId: normalizedId,
        maxConcurrent: defaultMaxConcurrentFor(normalizedId),
      ),
    );

    if (bucket.inFlightCount < bucket.maxConcurrent && bucket.waiters.isEmpty) {
      bucket.inFlightCount++;
      bucket.maxObservedInFlight = math.max(
        bucket.maxObservedInFlight,
        bucket.inFlightCount,
      );
      return Future<ProviderQueueLease>.value(
        _ProviderQueueLease(
          queue: this,
          bucket: bucket,
          priority: priority,
          waitedDuration: Duration.zero,
        ),
      );
    }

    final waiter = _QueueWaiter(
      priority: priority,
      arrivalSeq: ++_arrivalSeq,
      enqueuedAt: _clock(),
      debugOwnerId: debugOwnerId,
    );
    _insertWaiterOrdered(bucket.waiters, waiter);

    if (cancelToken != null) {
      cancelToken.onCancel.then((_) {
        if (waiter.settled) {
          return;
        }
        waiter.settled = true;
        bucket.waiters.remove(waiter);
        if (!waiter.completer.isCompleted) {
          waiter.completer.completeError(_cancelledException(normalizedId));
        }
      });
    }

    return waiter.completer.future;
  }

  /// Returns diagnostic status for all initialized/configured providers (`TA-02`).
  Map<String, ProviderBucketStatus> snapshotStatus() {
    final snapshot = <String, ProviderBucketStatus>{};
    for (final entry in _buckets.entries) {
      final bucket = entry.value;
      var qHigh = 0;
      var qNormal = 0;
      var qLow = 0;
      for (final waiter in bucket.waiters) {
        if (waiter.settled) {
          continue;
        }
        switch (waiter.priority) {
          case ExecutionPriority.high:
            qHigh++;
          case ExecutionPriority.normal:
            qNormal++;
          case ExecutionPriority.low:
            qLow++;
        }
      }
      snapshot[entry.key] = ProviderBucketStatus(
        providerId: bucket.providerId,
        maxConcurrent: bucket.maxConcurrent,
        inFlightCount: bucket.inFlightCount,
        maxObservedInFlight: bucket.maxObservedInFlight,
        queuedHigh: qHigh,
        queuedNormal: qNormal,
        queuedLow: qLow,
        completedStepsTotal: bucket.completedStepsTotal,
      );
    }
    return Map<String, ProviderBucketStatus>.unmodifiable(snapshot);
  }

  void _release(_ProviderBucket bucket) {
    if (bucket.inFlightCount > 0) {
      bucket.inFlightCount--;
    }
    bucket.completedStepsTotal++;
    _drainBucket(bucket);
  }

  void _drainBucket(_ProviderBucket bucket) {
    while (bucket.inFlightCount < bucket.maxConcurrent &&
        bucket.waiters.isNotEmpty) {
      final waiter = bucket.waiters.removeAt(0);
      if (waiter.settled || waiter.completer.isCompleted) {
        continue;
      }
      waiter.settled = true;
      bucket.inFlightCount++;
      bucket.maxObservedInFlight = math.max(
        bucket.maxObservedInFlight,
        bucket.inFlightCount,
      );
      final rawWaited = _clock().difference(waiter.enqueuedAt);
      final waited = rawWaited.isNegative ? Duration.zero : rawWaited;
      waiter.completer.complete(
        _ProviderQueueLease(
          queue: this,
          bucket: bucket,
          priority: waiter.priority,
          waitedDuration: waited,
        ),
      );
    }
  }

  static void _insertWaiterOrdered(
    List<_QueueWaiter> waiters,
    _QueueWaiter incoming,
  ) {
    var insertIdx = waiters.length;
    for (var i = 0; i < waiters.length; i++) {
      final existing = waiters[i];
      final prioCmp = incoming.priority.weight.compareTo(
        existing.priority.weight,
      );
      if (prioCmp > 0 ||
          (prioCmp == 0 && incoming.arrivalSeq < existing.arrivalSeq)) {
        insertIdx = i;
        break;
      }
    }
    waiters.insert(insertIdx, incoming);
  }

  static int _sanitizeConcurrencyLimit(String providerId, int configured) {
    if (configured > 0) {
      return configured;
    }
    final fallback = defaultMaxConcurrentFor(providerId);
    stderr.writeln(
      '[ProviderExecutionQueue] INVALID_MAX_CONCURRENT_REQUESTS: '
      'provider="$providerId" configured=$configured; falling back to $fallback.',
    );
    return fallback;
  }

  static LlmDriverException _cancelledException(String providerId) {
    return LlmDriverException(
      SyscallError(
        code: SyscallErrorCode.ecancelled,
        reason: 'CANCELLED',
        message: 'Cancelled while queued for provider "$providerId".',
        recoverable: true,
      ),
    );
  }
}

class _ProviderBucket {
  _ProviderBucket({
    required this.providerId,
    required this.maxConcurrent,
  });

  final String providerId;
  int maxConcurrent;
  int inFlightCount = 0;
  int maxObservedInFlight = 0;
  int completedStepsTotal = 0;
  final List<_QueueWaiter> waiters = <_QueueWaiter>[];
}

class _QueueWaiter {
  _QueueWaiter({
    required this.priority,
    required this.arrivalSeq,
    required this.enqueuedAt,
    this.debugOwnerId,
  });

  final ExecutionPriority priority;
  final int arrivalSeq;
  final DateTime enqueuedAt;
  final String? debugOwnerId;
  final Completer<ProviderQueueLease> completer =
      Completer<ProviderQueueLease>();
  bool settled = false;
}

class _ProviderQueueLease implements ProviderQueueLease {
  _ProviderQueueLease({
    required ProviderExecutionQueue queue,
    required _ProviderBucket bucket,
    required this.priority,
    required this.waitedDuration,
  })  : _queue = queue,
        _bucket = bucket;

  final ProviderExecutionQueue _queue;
  final _ProviderBucket _bucket;
  bool _released = false;

  @override
  String get providerId => _bucket.providerId;

  @override
  final ExecutionPriority priority;

  @override
  final Duration waitedDuration;

  @override
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _queue._release(_bucket);
  }
}
