import 'dart:collection';

import 'package:agent_runtime/agent_runtime.dart';

/// Detected repeated tool/syscall invocation warning within a session window ([D-2408]).
final class RepeatedToolWarning {
  const RepeatedToolWarning({
    required this.sessionId,
    required this.personaId,
    required this.syscallKey,
    required this.count,
    required this.consecutiveCount,
    this.lastErrorCode,
    required this.lastSeenUtc,
  });

  final String sessionId;
  final String? personaId;
  final String syscallKey;
  final int count;
  final int consecutiveCount;
  final String? lastErrorCode;
  final DateTime lastSeenUtc;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sessionId': sessionId,
        'personaId': personaId,
        'syscallKey': syscallKey,
        'count': count,
        'consecutiveCount': consecutiveCount,
        'lastErrorCode': lastErrorCode,
        'lastSeenUtc': lastSeenUtc.toUtc().toIso8601String(),
      };
}

/// Pure-Dart, bounded-memory real-time aggregator over Plane 3 [SystemEvent]s ([D-2408]).
///
/// Tracks totals, per-session, per-persona, and per-service token usage, KV cache
/// hit rates, paging statistics, syscall error/denial rates, turn completion stats,
/// Ring 1 (`kanban.*` / `shared_board.*`) event counts, and repeated tool call warnings.
/// Zero external I/O and strictly JSON-compatible snapshot outputs.
final class ObserverAggregator {
  ObserverAggregator({
    this.windowSize = defaultWindowSize,
    this.consecutiveThreshold = defaultConsecutiveThreshold,
    this.frequencyThreshold = defaultFrequencyThreshold,
    this.maxSessions = defaultMaxSessions,
    this.maxRepeatedWarnings = defaultMaxRepeatedWarnings,
  })  : assert(windowSize > 0),
        assert(consecutiveThreshold > 0),
        assert(frequencyThreshold > 0),
        assert(maxSessions > 0),
        assert(maxRepeatedWarnings > 0);

  static const int defaultWindowSize = 20;
  static const int defaultConsecutiveThreshold = 3;
  static const int defaultFrequencyThreshold = 5;
  static const int defaultMaxSessions = 256;
  static const int defaultMaxRepeatedWarnings = 128;

  final int windowSize;
  final int consecutiveThreshold;
  final int frequencyThreshold;
  final int maxSessions;
  final int maxRepeatedWarnings;

  final _StatsBucket _totals = _StatsBucket();
  final LinkedHashMap<String, _StatsBucket> _bySession =
      LinkedHashMap<String, _StatsBucket>();
  final Map<String, _StatsBucket> _byPersona = <String, _StatsBucket>{};
  final Map<String, _StatsBucket> _byService = <String, _StatsBucket>{};
  final Map<String, int> _kanbanEvents = <String, int>{};
  final Map<String, int> _sharedBoardEvents = <String, int>{};
  final Map<String, Queue<_SyscallWindowEntry>> _sessionWindows =
      <String, Queue<_SyscallWindowEntry>>{};
  final LinkedHashMap<String, RepeatedToolWarning> _repeatedWarnings =
      LinkedHashMap<String, RepeatedToolWarning>();

  /// Processes one [SystemEvent] from `SystemEventBus` ([D-2408]).
  void recordEvent(SystemEvent event) {
    final topic = event.topic;
    if (topic == 'kernel.llm.io') {
      _recordLlmIo(event);
    } else if (topic == 'kernel.syscall.audited') {
      _recordSyscallAudited(event);
    } else if (topic == 'kernel.turn.completed') {
      _recordTurnCompleted(event);
    } else if (topic.startsWith('kanban.')) {
      _kanbanEvents[topic] = (_kanbanEvents[topic] ?? 0) + 1;
    } else if (topic.startsWith('shared_board.')) {
      _sharedBoardEvents[topic] = (_sharedBoardEvents[topic] ?? 0) + 1;
    }
  }

  /// Resets all counters, windows, and warnings to their empty initial state.
  void reset() {
    _totals.reset();
    _bySession.clear();
    _byPersona.clear();
    _byService.clear();
    _kanbanEvents.clear();
    _sharedBoardEvents.clear();
    _sessionWindows.clear();
    _repeatedWarnings.clear();
  }

  /// Builds the full JSON-compatible diagnostic summary for `_fm_agent_os/observer/summary` ([D-2409]).
  Map<String, dynamic> buildSummary({
    String? sessionId,
    String? personaId,
    String? serviceId,
  }) {
    final sessionsOut = <String, dynamic>{};
    if (sessionId != null) {
      final bucket = _bySession[sessionId];
      if (bucket != null) {
        sessionsOut[sessionId] = bucket.toJson();
      }
    } else {
      _bySession.forEach((key, bucket) {
        sessionsOut[key] = bucket.toJson();
      });
    }

    final personasOut = <String, dynamic>{};
    if (personaId != null) {
      final bucket = _byPersona[personaId];
      if (bucket != null) {
        personasOut[personaId] = bucket.toJson();
      }
    } else {
      _byPersona.forEach((key, bucket) {
        personasOut[key] = bucket.toJson();
      });
    }

    final servicesOut = <String, dynamic>{};
    if (serviceId != null) {
      final bucket = _byService[serviceId];
      if (bucket != null) {
        servicesOut[serviceId] = bucket.toJson();
      }
    } else {
      _byService.forEach((key, bucket) {
        servicesOut[key] = bucket.toJson();
      });
    }

    final warningsOut = <Map<String, dynamic>>[];
    for (final warning in _repeatedWarnings.values) {
      if (sessionId != null && warning.sessionId != sessionId) {
        continue;
      }
      if (personaId != null && warning.personaId != personaId) {
        continue;
      }
      warningsOut.add(warning.toJson());
    }

    return <String, dynamic>{
      'totals': _totals.toJson(),
      'bySession': sessionsOut,
      'byPersona': personasOut,
      'byService': servicesOut,
      'kanbanEvents': Map<String, int>.from(_kanbanEvents),
      'sharedBoardEvents': Map<String, int>.from(_sharedBoardEvents),
      'repeatedToolWarnings': warningsOut,
    };
  }

  /// Builds a compact JSON-compatible status payload for `_fm_agent_os/status` `serviceStatus.observer` ([D-2409]).
  Map<String, dynamic> buildCompactStatus({String? sessionId}) {
    final activeBucket =
        sessionId != null ? _bySession[sessionId] : _totals;
    final warningsCount = sessionId == null
        ? _repeatedWarnings.length
        : _repeatedWarnings.values
            .where((w) => w.sessionId == sessionId)
            .length;
    final summary = activeBucket ?? _StatsBucket();
    return <String, dynamic>{
      'sessionsTracked': _bySession.length,
      'llmCalls': summary.llmCalls,
      'totalTokens': summary.totalTokens,
      'cachedTokens': summary.cachedTokens,
      'avgCacheHitRate': summary.avgCacheHitRate,
      'syscallTotal': summary.syscallTotal,
      'invalidArgsCount': summary.invalidArgsCount,
      'invalidArgsRate': summary.invalidArgsRate,
      'turnsCompleted': summary.turnsCompleted,
      'kanbanEventsCount':
          _kanbanEvents.values.fold<int>(0, (sum, count) => sum + count),
      'sharedBoardEventsCount': _sharedBoardEvents.values
          .fold<int>(0, (sum, count) => sum + count),
      'repeatedToolWarningsCount': warningsCount,
    };
  }

  void _recordLlmIo(SystemEvent event) {
    final p = event.payload;
    final sessionId = _asNonEmptyString(p['sessionId']);
    final personaId = _asNonEmptyString(p['personaId']);

    final promptTokens = _asInt(p['promptTokens']) ?? 0;
    final completionTokens = _asInt(p['completionTokens']) ?? 0;
    final totalTokens =
        _asInt(p['totalTokens']) ?? (promptTokens + completionTokens);
    final cachedTokens = _asInt(p['cachedTokens']) ?? 0;
    final cacheWriteTokens = _asInt(p['cacheWriteTokens']) ?? 0;
    final cacheHitRate = _asFiniteDouble(p['cacheHitRate']);
    final cacheMissWarning = p['cacheMissWarning'] == true;
    final evictedPagesInStep = _asInt(p['evictedPagesInStep']) ?? 0;
    final swappedDirtyPagesInStep = _asInt(p['swappedDirtyPagesInStep']);
    final swappedDirtyPagesTotal = _asInt(p['swappedDirtyPagesTotal']);
    final residentCleanPages = _asInt(p['residentCleanPages']);
    final evictedCleanPages = _asInt(p['evictedCleanPages']);
    final stalePagesCount = _asInt(p['stalePagesCount']);

    void apply(_StatsBucket bucket) {
      bucket.llmCalls += 1;
      bucket.promptTokens += promptTokens;
      bucket.completionTokens += completionTokens;
      bucket.totalTokens += totalTokens;
      bucket.cachedTokens += cachedTokens;
      bucket.cacheWriteTokens += cacheWriteTokens;
      if (cacheHitRate != null) {
        bucket._cacheHitRateSum += cacheHitRate;
        bucket._cacheHitRateSamples += 1;
      }
      if (cacheMissWarning) {
        bucket.cacheMissWarnings += 1;
      }
      bucket.evictedPagesTotal += evictedPagesInStep;
      if (swappedDirtyPagesInStep != null) {
        bucket.swappedDirtyPagesTotal += swappedDirtyPagesInStep;
      } else if (swappedDirtyPagesTotal != null &&
          swappedDirtyPagesTotal > bucket.swappedDirtyPagesTotal) {
        bucket.swappedDirtyPagesTotal = swappedDirtyPagesTotal;
      }
      if (residentCleanPages != null) {
        bucket.lastResidentCleanPages = residentCleanPages;
      }
      if (evictedCleanPages != null) {
        bucket.lastEvictedCleanPages = evictedCleanPages;
      }
      if (stalePagesCount != null) {
        bucket.lastStalePagesCount = stalePagesCount;
      }
    }

    apply(_totals);
    if (sessionId != null) {
      apply(_touchSession(sessionId));
    }
    if (personaId != null) {
      apply(_touchPersona(personaId));
    }
  }

  void _recordSyscallAudited(SystemEvent event) {
    final p = event.payload;
    final sessionId = _asNonEmptyString(p['sessionId']);
    final personaId = _asNonEmptyString(p['personaId']);
    final rawServiceId = _asNonEmptyString(p['serviceId']);
    final serviceId = rawServiceId ?? 'kernel';
    final serviceCommand = _asNonEmptyString(p['serviceCommand']);
    final syscallName = _asNonEmptyString(p['syscallName']) ?? 'unknown';
    final ok = p['ok'] == true;
    final errorCode = _asNonEmptyString(p['errorCode']);
    final errorReason = _asNonEmptyString(p['errorReason']);
    final decision = _asNonEmptyString(p['decision'])?.toLowerCase();
    final invokedViaAlias = p['invokedViaAlias'] == true;
    final durationMs = _asInt(p['durationMs']) ?? 0;

    final isInvalidArgs =
        errorCode == 'INVALID_ARGS' || errorReason == 'INVALID_ARGS';
    final isDenied = decision == 'deny' ||
        decision == 'denied' ||
        errorCode == 'EACCES' ||
        errorCode == 'DENIED' ||
        errorCode == 'POLICY_DENIED';

    void apply(_StatsBucket bucket) {
      bucket.syscallTotal += 1;
      if (ok) {
        bucket.syscallOk += 1;
      } else {
        bucket.syscallFailed += 1;
      }
      if (isInvalidArgs) {
        bucket.invalidArgsCount += 1;
      }
      if (isDenied) {
        bucket.deniedCount += 1;
      }
      if (invokedViaAlias) {
        bucket.legacyAliasCalls += 1;
      }
      bucket.totalDurationMs += durationMs;
    }

    apply(_totals);
    if (sessionId != null) {
      apply(_touchSession(sessionId));
    }
    if (personaId != null) {
      apply(_touchPersona(personaId));
    }
    apply(_touchService(serviceId));

    if (sessionId != null) {
      final syscallKey = rawServiceId != null
          ? '$rawServiceId.${serviceCommand ?? syscallName}'
          : syscallName;
      _trackRepeatedToolCall(
        sessionId: sessionId,
        personaId: personaId,
        syscallKey: syscallKey,
        errorFlag: !ok,
        errorCode: errorCode ?? errorReason,
        timestamp: event.timestamp,
      );
    }
  }

  void _recordTurnCompleted(SystemEvent event) {
    final p = event.payload;
    final sessionId = _asNonEmptyString(p['sessionId']);
    final personaId = _asNonEmptyString(p['personaId']);
    final ok = p['ok'] == true;
    final steps = _asInt(p['steps']) ?? 0;
    final toolCallsExecuted = _asInt(p['toolCallsExecuted']) ?? 0;

    void apply(_StatsBucket bucket) {
      bucket.turnsCompleted += 1;
      if (ok) {
        bucket.turnsOk += 1;
      } else {
        bucket.turnsFailed += 1;
      }
      bucket.totalSteps += steps;
      bucket.totalToolCallsExecuted += toolCallsExecuted;
    }

    apply(_totals);
    if (sessionId != null) {
      apply(_touchSession(sessionId));
    }
    if (personaId != null) {
      apply(_touchPersona(personaId));
    }
  }

  void _trackRepeatedToolCall({
    required String sessionId,
    required String? personaId,
    required String syscallKey,
    required bool errorFlag,
    required String? errorCode,
    required DateTime timestamp,
  }) {
    final queue = _sessionWindows.putIfAbsent(
      sessionId,
      Queue<_SyscallWindowEntry>.new,
    );
    queue.addLast(
      _SyscallWindowEntry(
        syscallKey: syscallKey,
        errorFlag: errorFlag,
        timestamp: timestamp.toUtc(),
      ),
    );
    while (queue.length > windowSize) {
      queue.removeFirst();
    }

    var totalCount = 0;
    for (final entry in queue) {
      if (entry.syscallKey == syscallKey) {
        totalCount += 1;
      }
    }

    var consecutiveCount = 0;
    final entries = queue.toList(growable: false);
    for (var i = entries.length - 1; i >= 0; i--) {
      if (entries[i].syscallKey == syscallKey) {
        consecutiveCount += 1;
      } else {
        break;
      }
    }

    if (consecutiveCount >= consecutiveThreshold ||
        totalCount >= frequencyThreshold) {
      final warningKey = '$sessionId::$syscallKey';
      final previous = _repeatedWarnings[warningKey];
      _repeatedWarnings[warningKey] = RepeatedToolWarning(
        sessionId: sessionId,
        personaId: personaId ?? previous?.personaId,
        syscallKey: syscallKey,
        count: totalCount,
        consecutiveCount: consecutiveCount,
        lastErrorCode: errorCode ?? previous?.lastErrorCode,
        lastSeenUtc: timestamp.toUtc(),
      );
      while (_repeatedWarnings.length > maxRepeatedWarnings) {
        _repeatedWarnings.remove(_repeatedWarnings.keys.first);
      }
    }
  }

  _StatsBucket _touchSession(String sessionId) {
    final existing = _bySession[sessionId];
    if (existing != null) {
      return existing;
    }
    while (_bySession.length >= maxSessions) {
      final oldestKey = _bySession.keys.first;
      _bySession.remove(oldestKey);
      _sessionWindows.remove(oldestKey);
    }
    final created = _StatsBucket();
    _bySession[sessionId] = created;
    return created;
  }

  _StatsBucket _touchPersona(String personaId) =>
      _byPersona.putIfAbsent(personaId, _StatsBucket.new);

  _StatsBucket _touchService(String serviceId) =>
      _byService.putIfAbsent(serviceId, _StatsBucket.new);
}

final class _SyscallWindowEntry {
  const _SyscallWindowEntry({
    required this.syscallKey,
    required this.errorFlag,
    required this.timestamp,
  });

  final String syscallKey;
  final bool errorFlag;
  final DateTime timestamp;
}

final class _StatsBucket {
  int llmCalls = 0;
  int promptTokens = 0;
  int completionTokens = 0;
  int totalTokens = 0;
  int cachedTokens = 0;
  int cacheWriteTokens = 0;
  double _cacheHitRateSum = 0.0;
  int _cacheHitRateSamples = 0;
  int cacheMissWarnings = 0;

  int evictedPagesTotal = 0;
  int swappedDirtyPagesTotal = 0;
  int? lastResidentCleanPages;
  int? lastEvictedCleanPages;
  int? lastStalePagesCount;

  int syscallTotal = 0;
  int syscallOk = 0;
  int syscallFailed = 0;
  int invalidArgsCount = 0;
  int deniedCount = 0;
  int legacyAliasCalls = 0;
  int totalDurationMs = 0;

  int turnsCompleted = 0;
  int turnsOk = 0;
  int turnsFailed = 0;
  int totalSteps = 0;
  int totalToolCallsExecuted = 0;

  double? get avgCacheHitRate => _cacheHitRateSamples == 0
      ? null
      : _cacheHitRateSum / _cacheHitRateSamples;

  double get invalidArgsRate =>
      syscallTotal == 0 ? 0.0 : invalidArgsCount / syscallTotal;

  void reset() {
    llmCalls = 0;
    promptTokens = 0;
    completionTokens = 0;
    totalTokens = 0;
    cachedTokens = 0;
    cacheWriteTokens = 0;
    _cacheHitRateSum = 0.0;
    _cacheHitRateSamples = 0;
    cacheMissWarnings = 0;
    evictedPagesTotal = 0;
    swappedDirtyPagesTotal = 0;
    lastResidentCleanPages = null;
    lastEvictedCleanPages = null;
    lastStalePagesCount = null;
    syscallTotal = 0;
    syscallOk = 0;
    syscallFailed = 0;
    invalidArgsCount = 0;
    deniedCount = 0;
    legacyAliasCalls = 0;
    totalDurationMs = 0;
    turnsCompleted = 0;
    turnsOk = 0;
    turnsFailed = 0;
    totalSteps = 0;
    totalToolCallsExecuted = 0;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'llmCalls': llmCalls,
        'promptTokens': promptTokens,
        'completionTokens': completionTokens,
        'totalTokens': totalTokens,
        'cachedTokens': cachedTokens,
        'cacheWriteTokens': cacheWriteTokens,
        'avgCacheHitRate': avgCacheHitRate,
        'cacheMissWarnings': cacheMissWarnings,
        'evictedPagesTotal': evictedPagesTotal,
        'swappedDirtyPagesTotal': swappedDirtyPagesTotal,
        'lastResidentCleanPages': lastResidentCleanPages,
        'lastEvictedCleanPages': lastEvictedCleanPages,
        'lastStalePagesCount': lastStalePagesCount,
        'syscallTotal': syscallTotal,
        'syscallOk': syscallOk,
        'syscallFailed': syscallFailed,
        'invalidArgsCount': invalidArgsCount,
        'deniedCount': deniedCount,
        'legacyAliasCalls': legacyAliasCalls,
        'totalDurationMs': totalDurationMs,
        'invalidArgsRate': invalidArgsRate,
        'turnsCompleted': turnsCompleted,
        'turnsOk': turnsOk,
        'turnsFailed': turnsFailed,
        'totalSteps': totalSteps,
        'totalToolCallsExecuted': totalToolCallsExecuted,
      };
}

String? _asNonEmptyString(Object? value) {
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return null;
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is double && value.isFinite) {
    return value.toInt();
  }
  return null;
}

double? _asFiniteDouble(Object? value) {
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  return null;
}
