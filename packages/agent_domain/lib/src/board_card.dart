import 'package:agent_kernel/agent_kernel.dart';
import 'package:meta/meta.dart';

import 'stacked_task.dart';

const Object _boardCardUnset = Object();

/// Lifecycle status of integrating a completed card's workspace change back into mainline ([D-1801]).
enum BoardIntegrationStatus {
  notIntegrated('not_integrated'),
  integrating('integrating'),
  integrated('integrated'),
  skippedEmpty('skipped_empty'),
  conflict('conflict'),
  failed('failed');

  const BoardIntegrationStatus(this.wireValue);

  final String wireValue;

  /// Whether this integration status satisfies downstream card dependencies (REQ-03).
  bool get isSatisfiedForDependency =>
      this == BoardIntegrationStatus.integrated ||
      this == BoardIntegrationStatus.skippedEmpty;

  /// Parses wire value into [BoardIntegrationStatus], returning `null` if unknown.
  static BoardIntegrationStatus? tryParse(String? raw) {
    if (raw == null) {
      return null;
    }
    final normalized = raw.trim().toLowerCase();
    for (final value in BoardIntegrationStatus.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Parsed `Plan: <planDir> | Kind: <kind>` header from an `ao-dev-kanban` card ([D-1801]).
@immutable
class AoDevCardHeader {
  const AoDevCardHeader({
    required this.planDir,
    required this.kind,
  });

  /// Normalized relative POSIX plan directory (e.g. `docs/plan_20261216_...`).
  final String planDir;

  /// Normalized lowercase card kind: `plan`, `wp`, `acceptance`, or `replan`.
  final String kind;

  bool get isPlan => kind == 'plan';
  bool get isWp => kind == 'wp';
  bool get isAcceptance => kind == 'acceptance';
  bool get isReplan => kind == 'replan';

  static final RegExp _headerPattern = RegExp(
    r'^Plan:\s*([^|\r\n]+?)\s*\|\s*Kind:\s*(plan|wp|acceptance|replan)\b',
    caseSensitive: false,
  );
  static final RegExp _driveLetterPattern = RegExp(r'^[a-zA-Z]:');

  /// Extracts and normalizes an [AoDevCardHeader] from [acceptanceCriteria] (first non-empty line),
  /// falling back to [description] (first non-empty line). Returns `null` if absent or invalid.
  static AoDevCardHeader? parse({
    String acceptanceCriteria = '',
    String description = '',
  }) {
    final firstAcLine = _firstNonEmptyLine(acceptanceCriteria);
    if (firstAcLine != null) {
      final parsed = _parseLine(firstAcLine);
      if (parsed != null) {
        return parsed;
      }
    }
    final firstDescLine = _firstNonEmptyLine(description);
    if (firstDescLine != null) {
      return _parseLine(firstDescLine);
    }
    return null;
  }

  static String? _firstNonEmptyLine(String raw) {
    if (raw.isEmpty) {
      return null;
    }
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        return trimmed;
      }
    }
    return null;
  }

  static AoDevCardHeader? _parseLine(String trimmedLine) {
    final match = _headerPattern.firstMatch(trimmedLine);
    if (match == null) {
      return null;
    }
    final normPlanDir = normalizePlanDir(match.group(1)!);
    if (normPlanDir == null) {
      return null;
    }
    final kind = match.group(2)!.toLowerCase();
    return AoDevCardHeader(planDir: normPlanDir, kind: kind);
  }

  /// Normalizes a raw `Plan:` path into relative POSIX form and rejects `..` or drive letters.
  static String? normalizePlanDir(String rawPlanDir) {
    var normalized = rawPlanDir.trim().replaceAll('\\', '/');
    if (normalized.isEmpty ||
        _driveLetterPattern.hasMatch(normalized) ||
        normalized.startsWith('//')) {
      return null;
    }
    if (normalized == '/workspace') {
      return null;
    }
    if (normalized.startsWith('/workspace/')) {
      normalized = normalized.substring('/workspace/'.length);
    } else if (normalized.startsWith('/')) {
      return null;
    }
    while (normalized.startsWith('./')) {
      normalized = normalized.substring(2);
    }
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    if (normalized.isEmpty) {
      return null;
    }
    final segments = normalized.split('/');
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        return null;
      }
    }
    return normalized;
  }

  @override
  bool operator ==(Object other) =>
      other is AoDevCardHeader &&
      other.planDir == planDir &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(planDir, kind);

  @override
  String toString() => 'AoDevCardHeader(planDir: $planDir, kind: $kind)';
}

/// Pure top-level helper for parsing `Plan: <dir> | Kind: <kind>` headers ([D-1801]).
AoDevCardHeader? parseAoDevHeader({
  String acceptanceCriteria = '',
  String description = '',
}) =>
    AoDevCardHeader.parse(
      acceptanceCriteria: acceptanceCriteria,
      description: description,
    );

/// Extended Kanban board card lifecycle state ([D-902]).
///
/// Canonical 10 states cover the 5 standard workflow lanes (`backlog`, `ready`,
/// `in_progress`, `review`, `done`) and 5 exception/wait states (`needs_input`,
/// `blocked`, `conflict`, `paused`, `failed`).
/// Legacy Stage 3 [StackedTaskState] wire values (`todo`, `running`) are
/// accepted bidirectionally via [tryParse] and projected via [toStackedTaskState].
enum BoardCardState {
  backlog('backlog'),
  ready('ready'),
  inProgress('in_progress'),
  review('review'),
  done('done'),
  needsInput('needs_input'),
  blocked('blocked'),
  conflict('conflict'),
  paused('paused'),
  failed('failed');

  const BoardCardState(this.wireValue);

  /// Canonical wire/Frontmatter value.
  final String wireValue;

  /// Whether this card has reached a terminal state (`done` or `failed`).
  bool get isTerminal => this == done || this == failed;

  /// Parses canonical 10 state wire values and legacy Stage 3 aliases (`todo`, `running`).
  static BoardCardState? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    if (normalized == 'todo') {
      return BoardCardState.backlog;
    }
    if (normalized == 'running') {
      return BoardCardState.inProgress;
    }
    for (final value in BoardCardState.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }

  /// Maps a legacy Stage 3 [StackedTaskState] into [BoardCardState].
  static BoardCardState fromStackedTaskState(StackedTaskState state) {
    return switch (state) {
      StackedTaskState.todo => BoardCardState.backlog,
      StackedTaskState.running => BoardCardState.inProgress,
      StackedTaskState.paused => BoardCardState.paused,
      StackedTaskState.conflict => BoardCardState.conflict,
      StackedTaskState.review => BoardCardState.review,
      StackedTaskState.done => BoardCardState.done,
      StackedTaskState.failed => BoardCardState.failed,
    };
  }

  /// Projects this state onto Stage 3 [StackedTaskState] for backward-compatible
  /// `stack_list` and [StackedTaskNode] synchronization ([D-902] §1.1).
  StackedTaskState toStackedTaskState() {
    return switch (this) {
      BoardCardState.backlog || BoardCardState.ready => StackedTaskState.todo,
      BoardCardState.inProgress => StackedTaskState.running,
      BoardCardState.paused ||
      BoardCardState.needsInput ||
      BoardCardState.blocked =>
        StackedTaskState.paused,
      BoardCardState.conflict => StackedTaskState.conflict,
      BoardCardState.review => StackedTaskState.review,
      BoardCardState.done => StackedTaskState.done,
      BoardCardState.failed => StackedTaskState.failed,
    };
  }

  /// Alias of [toStackedTaskState] matching legacy projection terminology.
  StackedTaskState toLegacyTaskState() => toStackedTaskState();
}

/// Actor category initiating a board state transition or discussion entry ([D-902], [D-906]).
enum BoardActorType {
  bot('bot'),
  human('human'),
  system('system');

  const BoardActorType(this.wireValue);

  final String wireValue;

  static BoardActorType? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in BoardActorType.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// 6-column horizontal Kanban board lane classification ([D-1401], U-03).
enum BoardColumnKind {
  backlog('backlog'),
  ready('ready'),
  inProgress('in_progress'),
  blocked('blocked'),
  review('review'),
  done('done');

  const BoardColumnKind(this.wireValue);

  /// Canonical wire value for UI/API serialization.
  final String wireValue;

  static BoardColumnKind? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in BoardColumnKind.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Card-scoped execution budget limits and cumulative consumption ([D-902], [D-908]).
@immutable
class CardBudget {
  const CardBudget({
    this.maxTotalTokens,
    this.maxUncachedPromptTokens,
    this.maxCostMicroUsd,
    this.consumedTotalTokens = 0,
    this.consumedUncachedPromptTokens = 0,
    this.consumedCostMicroUsd = 0,
  });

  final int? maxTotalTokens;
  final int? maxUncachedPromptTokens;
  final int? maxCostMicroUsd;
  final int consumedTotalTokens;
  final int consumedUncachedPromptTokens;
  final int consumedCostMicroUsd;

  /// Remaining total token budget, or `null` if unlimited.
  int? get remainingTotalTokens =>
      maxTotalTokens == null ? null : maxTotalTokens! - consumedTotalTokens;

  /// Remaining uncached prompt token budget, or `null` if unlimited.
  int? get remainingUncachedPromptTokens => maxUncachedPromptTokens == null
      ? null
      : maxUncachedPromptTokens! - consumedUncachedPromptTokens;

  /// Remaining cost budget in micro-USD, or `null` if unlimited.
  int? get remainingCostMicroUsd =>
      maxCostMicroUsd == null ? null : maxCostMicroUsd! - consumedCostMicroUsd;

  /// Validates that all non-null limits are strictly positive (`> 0`) and
  /// all consumed counters are non-negative (`>= 0`).
  SyscallError? validate() {
    if (maxTotalTokens != null && maxTotalTokens! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget.maxTotalTokens must be > 0 (got $maxTotalTokens).',
        recoverable: true,
      );
    }
    if (maxUncachedPromptTokens != null && maxUncachedPromptTokens! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget.maxUncachedPromptTokens must be > 0 (got $maxUncachedPromptTokens).',
        recoverable: true,
      );
    }
    if (maxCostMicroUsd != null && maxCostMicroUsd! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget.maxCostMicroUsd must be > 0 (got $maxCostMicroUsd).',
        recoverable: true,
      );
    }
    if (consumedTotalTokens < 0 ||
        consumedUncachedPromptTokens < 0 ||
        consumedCostMicroUsd < 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget consumed counters must be non-negative (total=$consumedTotalTokens, uncached=$consumedUncachedPromptTokens, cost=$consumedCostMicroUsd).',
        recoverable: true,
      );
    }
    return null;
  }

  /// Checks whether any configured budget ceiling has been reached or exceeded ([D-908]).
  SyscallError? checkExceeded() {
    if (maxTotalTokens != null && consumedTotalTokens >= maxTotalTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'TOKEN_QUOTA_EXCEEDED',
        message:
            'Card total token budget exceeded ($consumedTotalTokens/$maxTotalTokens).',
        recoverable: false,
        details: <String, dynamic>{
          'consumedTotalTokens': consumedTotalTokens,
          'maxTotalTokens': maxTotalTokens,
        },
      );
    }
    if (maxUncachedPromptTokens != null &&
        consumedUncachedPromptTokens >= maxUncachedPromptTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        message:
            'Card uncached prompt token budget exceeded ($consumedUncachedPromptTokens/$maxUncachedPromptTokens).',
        recoverable: false,
        details: <String, dynamic>{
          'consumedUncachedPromptTokens': consumedUncachedPromptTokens,
          'maxUncachedPromptTokens': maxUncachedPromptTokens,
        },
      );
    }
    if (maxCostMicroUsd != null && consumedCostMicroUsd >= maxCostMicroUsd!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'COST_QUOTA_EXCEEDED',
        message:
            'Card cost budget exceeded ($consumedCostMicroUsd/$maxCostMicroUsd micro-USD).',
        recoverable: false,
        details: <String, dynamic>{
          'consumedCostMicroUsd': consumedCostMicroUsd,
          'maxCostMicroUsd': maxCostMicroUsd,
        },
      );
    }
    return null;
  }

  /// Whether any configured ceiling has been reached or exceeded.
  bool get isExceeded => checkExceeded() != null;

  /// Returns an immutable copy with non-negative usage deltas accumulated.
  CardBudget addUsage({
    int totalTokens = 0,
    int uncachedPromptTokens = 0,
    int costMicroUsd = 0,
  }) {
    final safeTotal = totalTokens > 0 ? totalTokens : 0;
    final safeUncached = uncachedPromptTokens > 0 ? uncachedPromptTokens : 0;
    final safeCost = costMicroUsd > 0 ? costMicroUsd : 0;
    return CardBudget(
      maxTotalTokens: maxTotalTokens,
      maxUncachedPromptTokens: maxUncachedPromptTokens,
      maxCostMicroUsd: maxCostMicroUsd,
      consumedTotalTokens: consumedTotalTokens + safeTotal,
      consumedUncachedPromptTokens:
          consumedUncachedPromptTokens + safeUncached,
      consumedCostMicroUsd: consumedCostMicroUsd + safeCost,
    );
  }

  /// Returns a copy with selectively replaced limits or consumed values.
  CardBudget copyWith({
    int? maxTotalTokens,
    bool clearMaxTotalTokens = false,
    int? maxUncachedPromptTokens,
    bool clearMaxUncachedPromptTokens = false,
    int? maxCostMicroUsd,
    bool clearMaxCostMicroUsd = false,
    int? consumedTotalTokens,
    int? consumedUncachedPromptTokens,
    int? consumedCostMicroUsd,
  }) {
    return CardBudget(
      maxTotalTokens:
          clearMaxTotalTokens ? null : (maxTotalTokens ?? this.maxTotalTokens),
      maxUncachedPromptTokens: clearMaxUncachedPromptTokens
          ? null
          : (maxUncachedPromptTokens ?? this.maxUncachedPromptTokens),
      maxCostMicroUsd: clearMaxCostMicroUsd
          ? null
          : (maxCostMicroUsd ?? this.maxCostMicroUsd),
      consumedTotalTokens: consumedTotalTokens ?? this.consumedTotalTokens,
      consumedUncachedPromptTokens:
          consumedUncachedPromptTokens ?? this.consumedUncachedPromptTokens,
      consumedCostMicroUsd: consumedCostMicroUsd ?? this.consumedCostMicroUsd,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'maxTotalTokens': maxTotalTokens,
      'maxUncachedPromptTokens': maxUncachedPromptTokens,
      'maxCostMicroUsd': maxCostMicroUsd,
      'consumedTotalTokens': consumedTotalTokens,
      'consumedUncachedPromptTokens': consumedUncachedPromptTokens,
      'consumedCostMicroUsd': consumedCostMicroUsd,
    };
  }

  factory CardBudget.fromJson(Map<String, dynamic> json) {
    int? readNullableInt(String key) {
      final raw = json[key];
      if (raw == null) {
        return null;
      }
      if (raw is int) {
        return raw;
      }
      if (raw is num && raw == raw.toInt()) {
        return raw.toInt();
      }
      throw FormatException('CardBudget.$key must be an integer or null.');
    }

    int readIntOrZero(String key) {
      final raw = json[key];
      if (raw == null) {
        return 0;
      }
      if (raw is int) {
        return raw;
      }
      if (raw is num && raw == raw.toInt()) {
        return raw.toInt();
      }
      throw FormatException('CardBudget.$key must be an integer.');
    }

    return CardBudget(
      maxTotalTokens: readNullableInt('maxTotalTokens'),
      maxUncachedPromptTokens: readNullableInt('maxUncachedPromptTokens'),
      maxCostMicroUsd: readNullableInt('maxCostMicroUsd'),
      consumedTotalTokens: readIntOrZero('consumedTotalTokens'),
      consumedUncachedPromptTokens: readIntOrZero(
        'consumedUncachedPromptTokens',
      ),
      consumedCostMicroUsd: readIntOrZero('consumedCostMicroUsd'),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CardBudget &&
        other.maxTotalTokens == maxTotalTokens &&
        other.maxUncachedPromptTokens == maxUncachedPromptTokens &&
        other.maxCostMicroUsd == maxCostMicroUsd &&
        other.consumedTotalTokens == consumedTotalTokens &&
        other.consumedUncachedPromptTokens == consumedUncachedPromptTokens &&
        other.consumedCostMicroUsd == consumedCostMicroUsd;
  }

  @override
  int get hashCode => Object.hash(
        maxTotalTokens,
        maxUncachedPromptTokens,
        maxCostMicroUsd,
        consumedTotalTokens,
        consumedUncachedPromptTokens,
        consumedCostMicroUsd,
      );
}

/// Pending human input prompt or escalation details attached to a `needs_input` card ([D-902]).
@immutable
class PendingInputPrompt {
  PendingInputPrompt({
    required this.question,
    List<String> options = const <String>[],
    this.contextSummary = '',
    this.sessionKey,
    this.escalationReason,
    required this.requestedAtUtc,
  }) : options = List<String>.unmodifiable(options);

  static const String reasonUserQuestion = 'USER_QUESTION';
  static const String reasonMaxReworksExceeded = 'MAX_REWORKS_EXCEEDED';
  static const String reasonMaxReplansExceeded = 'MAX_REPLANS_EXCEEDED';
  static const String reasonQuotaExceeded = 'QUOTA_EXCEEDED';
  static const String reasonStepLimitReached = 'STEP_LIMIT_REACHED';
  static const String reasonMainlineWorkingCopyConflict =
      'MAINLINE_WORKING_COPY_CONFLICT';
  static const String reasonMainlineIntegrationFailed =
      'MAINLINE_INTEGRATION_FAILED';
  static const String reasonPlanFinalizerFailed = 'PLAN_FINALIZER_FAILED';
  static const String reasonIntegrationInterruptedOnRestart =
      'INTEGRATION_INTERRUPTED_ON_RESTART';

  final String question;
  final List<String> options;
  final String contextSummary;
  final String? sessionKey;
  final String? escalationReason;
  final String requestedAtUtc;

  /// Whether this prompt represents a recoverable per-turn step/syscall limit
  /// checkpoint pause rather than a user question or card budget exhaustion ([D-1506]).
  bool get isStepLimitPause => escalationReason == reasonStepLimitReached;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'question': question,
      'options': List<String>.from(options),
      'contextSummary': contextSummary,
      'sessionKey': sessionKey,
      'escalationReason': escalationReason,
      'requestedAtUtc': requestedAtUtc,
    };
  }

  factory PendingInputPrompt.fromJson(Map<String, dynamic> json) {
    final question = json['question'];
    if (question is! String || question.trim().isEmpty) {
      throw const FormatException(
        'PendingInputPrompt.question must be a non-empty string.',
      );
    }
    final rawOptions = json['options'];
    final parsedOptions = <String>[];
    if (rawOptions is List) {
      for (final item in rawOptions) {
        if (item is String) {
          parsedOptions.add(item);
        } else if (item != null) {
          parsedOptions.add(item.toString());
        }
      }
    } else if (rawOptions != null) {
      throw const FormatException('PendingInputPrompt.options must be a list.');
    }

    final contextSummary = json['contextSummary'];
    if (contextSummary != null && contextSummary is! String) {
      throw const FormatException(
        'PendingInputPrompt.contextSummary must be a string or null.',
      );
    }
    final sessionKey = json['sessionKey'];
    if (sessionKey != null && sessionKey is! String) {
      throw const FormatException(
        'PendingInputPrompt.sessionKey must be a string or null.',
      );
    }
    final escalationReason = json['escalationReason'];
    if (escalationReason != null && escalationReason is! String) {
      throw const FormatException(
        'PendingInputPrompt.escalationReason must be a string or null.',
      );
    }
    final requestedAtUtc = json['requestedAtUtc'];
    if (requestedAtUtc is! String || requestedAtUtc.trim().isEmpty) {
      throw const FormatException(
        'PendingInputPrompt.requestedAtUtc must be a non-empty string.',
      );
    }

    return PendingInputPrompt(
      question: question,
      options: parsedOptions,
      contextSummary: (contextSummary as String?) ?? '',
      sessionKey: sessionKey as String?,
      escalationReason: escalationReason as String?,
      requestedAtUtc: requestedAtUtc,
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! PendingInputPrompt) {
      return false;
    }
    if (other.question != question ||
        other.contextSummary != contextSummary ||
        other.sessionKey != sessionKey ||
        other.escalationReason != escalationReason ||
        other.requestedAtUtc != requestedAtUtc ||
        other.options.length != options.length) {
      return false;
    }
    for (var i = 0; i < options.length; i++) {
      if (other.options[i] != options[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        question,
        Object.hashAll(options),
        contextSummary,
        sessionKey,
        escalationReason,
        requestedAtUtc,
      );
}

/// Discussion / state-transition timeline entry recorded on a [BoardCard] ([D-902]).
@immutable
class BoardDiscussionEntry {
  const BoardDiscussionEntry({
    required this.timestampUtc,
    required this.actorType,
    required this.actorId,
    required this.eventKind,
    this.fromState,
    this.toState,
    required this.message,
  });

  /// Standard `eventKind` values added for checkpoint pause, continuation resume,
  /// and automated review fallback / retrigger logging ([D-1506]).
  static const String eventKindStepLimitPaused = 'step_limit_paused';
  static const String eventKindResumedContinue = 'resumed_continue';
  static const String eventKindReviewFindingsPending =
      'review_findings_pending';
  static const String eventKindReviewError = 'review_error';
  static const String eventKindReviewRetriggered = 'review_retriggered';

  /// Standard `eventKind` values for mainline integration, finalization,
  /// dependency auto-promotion, workspace archiving, and plan squash ([D-1801]).
  static const String eventKindIntegrationStarted = 'integration_started';
  static const String eventKindIntegrated = 'integrated';
  static const String eventKindIntegrationSkippedEmpty =
      'integration_skipped_empty';
  static const String eventKindIntegrationConflict = 'integration_conflict';
  static const String eventKindIntegrationFailed = 'integration_failed';
  static const String eventKindPlanFinalized = 'plan_finalized';
  static const String eventKindPlanFinalizerFailed = 'plan_finalizer_failed';
  static const String eventKindWorkspaceArchived = 'workspace_archived';
  static const String eventKindDependencyReadyPromoted =
      'dependency_ready_promoted';
  static const String eventKindPlanSquashed = 'plan_squashed';

  final String timestampUtc;
  final String actorType;
  final String actorId;
  final String eventKind;
  final String? fromState;
  final String? toState;
  final String message;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'timestampUtc': timestampUtc,
      'actorType': actorType,
      'actorId': actorId,
      'eventKind': eventKind,
      'fromState': fromState,
      'toState': toState,
      'message': message,
    };
  }

  factory BoardDiscussionEntry.fromJson(Map<String, dynamic> json) {
    final timestampUtc = json['timestampUtc'];
    final actorType = json['actorType'];
    final actorId = json['actorId'];
    final eventKind = json['eventKind'];
    final message = json['message'];
    if (timestampUtc is! String ||
        actorType is! String ||
        actorId is! String ||
        eventKind is! String ||
        message is! String) {
      throw const FormatException(
        'BoardDiscussionEntry requires string timestampUtc, actorType, actorId, eventKind, and message.',
      );
    }
    final fromState = json['fromState'];
    final toState = json['toState'];
    if ((fromState != null && fromState is! String) ||
        (toState != null && toState is! String)) {
      throw const FormatException(
        'BoardDiscussionEntry fromState/toState must be strings or null.',
      );
    }
    return BoardDiscussionEntry(
      timestampUtc: timestampUtc,
      actorType: actorType,
      actorId: actorId,
      eventKind: eventKind,
      fromState: fromState as String?,
      toState: toState as String?,
      message: message,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is BoardDiscussionEntry &&
        other.timestampUtc == timestampUtc &&
        other.actorType == actorType &&
        other.actorId == actorId &&
        other.eventKind == eventKind &&
        other.fromState == fromState &&
        other.toState == toState &&
        other.message == message;
  }

  @override
  int get hashCode => Object.hash(
        timestampUtc,
        actorType,
        actorId,
        eventKind,
        fromState,
        toState,
        message,
      );
}

/// Pure immutable persistent Kanban board card value object ([D-902], [D-906], [D-1322]).
@immutable
class BoardCard {
  BoardCard({
    required this.cardId,
    required this.title,
    this.state = BoardCardState.backlog,
    this.parentTaskId,
    required this.targetWorkspaceDir,
    String? workspaceName,
    required this.workspaceRoot,
    this.baseChangeId = '',
    this.workingChangeId = '',
    this.commitId = '',
    this.lastSyncedOpId,
    this.hasConflicts = false,
    List<String> conflictedFiles = const <String>[],
    this.assigneePersonaId,
    this.reviewerPersonaId,
    Iterable<String> implementedByPersonaIds = const <String>[],
    this.assignedModel,
    this.assignedReasoningEffort,
    this.reworkCount = 0,
    this.maxReworks = defaultMaxReworks,
    this.replanCount = 0,
    this.maxReplans = defaultMaxReplans,
    this.budget = const CardBudget(),
    this.pendingInput,
    this.diagnosticReason,
    this.description = '',
    this.acceptanceCriteria = '',
    List<BoardDiscussionEntry> discussionLog = const <BoardDiscussionEntry>[],
    this.sortOrder = 0,
    this.originChatContextId,
    this.originPersonaId,
    this.decomposedFromCardId,
    Iterable<String> dependsOnCardIds = const <String>[],
    this.integrationStatus = BoardIntegrationStatus.notIntegrated,
    this.integratedCommitId,
    this.integrationMergeChangeId,
    this.finalizerChangeId,
    this.finalizerCommitId,
    this.squashedChangeId,
    this.squashedCommitId,
    this.integratedAtUtc,
    this.integratedBy,
    this.integrationOpId,
    this.workspaceArchived = false,
    required this.createdAtUtc,
    String? updatedAtUtc,
  })  : workspaceName = (workspaceName == null || workspaceName.isEmpty)
            ? 'ws-card-$cardId'
            : workspaceName,
        conflictedFiles = List<String>.unmodifiable(conflictedFiles),
        implementedByPersonaIds = List<String>.unmodifiable(
          _deduplicatePersonaIds(implementedByPersonaIds),
        ),
        discussionLog = List<BoardDiscussionEntry>.unmodifiable(discussionLog),
        dependsOnCardIds = List<String>.unmodifiable(
          _deduplicateDependencyIds(dependsOnCardIds),
        ),
        updatedAtUtc = updatedAtUtc ?? createdAtUtc;

  static const int defaultMaxReworks = 3;
  static const int defaultMaxReplans = 2;

  /// Standardized `diagnosticReason` markers for automated review outcomes ([D-1506]).
  static const String diagnosticAutoReviewDecisionPending =
      'AUTO_REVIEW_DECISION_PENDING';
  static const String diagnosticAutoReviewFailedPrefix = 'AUTO_REVIEW_FAILED: ';
  static const String diagnosticMainlineMergeConflict =
      'MAINLINE_MERGE_CONFLICT';

  /// Returns `true` when [reason] is an automated-review diagnostic marker (`AUTO_REVIEW_*`)
  /// that should be cleared upon the next valid state transition or review retrigger ([D-1506]).
  static bool isAutoReviewDiagnosticReason(String? reason) =>
      reason != null && reason.startsWith('AUTO_REVIEW_');

  /// Returns `true` when [reason] is a mainline integration escalation marker ([D-1802]).
  static bool isIntegrationDiagnosticReason(String? reason) =>
      reason == diagnosticMainlineMergeConflict ||
      reason == PendingInputPrompt.reasonMainlineWorkingCopyConflict ||
      reason == PendingInputPrompt.reasonMainlineIntegrationFailed ||
      reason == PendingInputPrompt.reasonPlanFinalizerFailed ||
      reason == PendingInputPrompt.reasonIntegrationInterruptedOnRestart;

  final String cardId;
  final String title;
  final BoardCardState state;

  final String? parentTaskId;
  final String targetWorkspaceDir;
  final String workspaceName;
  final String workspaceRoot;
  final String baseChangeId;
  final String workingChangeId;
  final String commitId;
  final String? lastSyncedOpId;
  final bool hasConflicts;
  final List<String> conflictedFiles;

  final String? assigneePersonaId;
  final String? reviewerPersonaId;

  /// Unmodifiable ordered list of persona IDs recorded by kernel/runtime as
  /// having mutated this card's workspace ([D-906], [D-1322]).
  final List<String> implementedByPersonaIds;
  final String? assignedModel;
  final ReasoningEffort? assignedReasoningEffort;

  final int reworkCount;
  final int maxReworks;
  final int replanCount;
  final int maxReplans;

  final CardBudget budget;
  final PendingInputPrompt? pendingInput;
  final String? diagnosticReason;

  final String description;
  final String acceptanceCriteria;
  final List<BoardDiscussionEntry> discussionLog;

  /// Column-internal priority order (smaller value = higher priority / top of column) ([D-1401]).
  final int sortOrder;

  /// Originating chat stream context ID when created/started from chat (e.g. `chat:direct:architect`, `chat:group`) ([D-1401]).
  final String? originChatContextId;

  /// Originating persona ID when created/started from chat (`group` or persona ID) ([D-1401]).
  final String? originPersonaId;

  /// Source card ID when decomposed via task decomposition preview (U-02) ([D-1401]).
  final String? decomposedFromCardId;

  /// Upstream card IDs that must reach `done` and mainline integration before this card can start ([D-1801]).
  final List<String> dependsOnCardIds;

  /// Mainline integration lifecycle status ([D-1801]).
  final BoardIntegrationStatus integrationStatus;

  /// Final 40-char commit SHA merged into mainline (or squashed commit SHA) ([D-1801]).
  final String? integratedCommitId;

  /// 12-char `change_id` of the 2-parent merge commit created during parallel integration ([D-1801]).
  final String? integrationMergeChangeId;

  /// 12-char `change_id` of the atomic close commit created by `PlanStatusMainlineFinalizer` ([D-1801]).
  final String? finalizerChangeId;

  /// 40-char commit SHA of the `PlanStatusMainlineFinalizer` commit ([D-1801]).
  final String? finalizerCommitId;

  /// 12-char `change_id` of the target commit created by plan-level squash ([D-1801]).
  final String? squashedChangeId;

  /// 40-char commit SHA of the plan-level squashed commit ([D-1801]).
  final String? squashedCommitId;

  /// ISO-8601 UTC timestamp when mainline integration completed ([D-1801]).
  final String? integratedAtUtc;

  /// Actor identity that performed the mainline integration ([D-1801]).
  final String? integratedBy;

  /// Jujutsu `op_id` recorded at mainline integration / finalization / squash ([D-1801]).
  final String? integrationOpId;

  /// Whether `ws-card-<cardId>` has been forgotten and deleted after integration ([D-1801]).
  final bool workspaceArchived;

  final String createdAtUtc;
  final String updatedAtUtc;

  /// Parses `Plan: <dir> | Kind: <kind>` header from this card's acceptance criteria or description ([D-1801]).
  AoDevCardHeader? parseAoDevHeader() => AoDevCardHeader.parse(
        acceptanceCriteria: acceptanceCriteria,
        description: description,
      );

  /// Whether this card was escalated from a post-approval (`done`) mainline integration step ([D-1802]).
  bool get isPostApprovalIntegrationEscalation =>
      (state == BoardCardState.conflict ||
          state == BoardCardState.needsInput ||
          state == BoardCardState.blocked) &&
      (integrationStatus == BoardIntegrationStatus.conflict ||
          integrationStatus == BoardIntegrationStatus.failed ||
          isIntegrationDiagnosticReason(diagnosticReason));

  /// Deterministic 6-column classification for horizontal Kanban board (U-03, [D-1401]).
  BoardColumnKind resolveColumn() {
    if (state == BoardCardState.done) {
      return BoardColumnKind.done;
    }
    if (state == BoardCardState.needsInput ||
        state == BoardCardState.blocked ||
        state == BoardCardState.conflict ||
        state == BoardCardState.failed ||
        hasConflicts) {
      return BoardColumnKind.blocked;
    }
    if (state == BoardCardState.review) {
      return BoardColumnKind.review;
    }
    if (state == BoardCardState.inProgress) {
      return BoardColumnKind.inProgress;
    }
    if (state == BoardCardState.ready) {
      return BoardColumnKind.ready;
    }
    return BoardColumnKind.backlog;
  }

  /// Pure deterministic priority comparator:
  /// 1. `sortOrder` ascending
  /// 2. `createdAtUtc` ascending
  /// 3. `cardId` ascending ([D-1401]).
  static int comparePriority(BoardCard a, BoardCard b) {
    final orderCmp = a.sortOrder.compareTo(b.sortOrder);
    if (orderCmp != 0) {
      return orderCmp;
    }
    final createdCmp = a.createdAtUtc.compareTo(b.createdAtUtc);
    if (createdCmp != 0) {
      return createdCmp;
    }
    return a.cardId.compareTo(b.cardId);
  }

  /// Validates [cardId] against `StackedTaskRegistry.validTaskIdPattern`.
  static SyscallError? validateCardId(String cardId) {
    if (!StackedTaskRegistry.validTaskIdPattern.hasMatch(cardId)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_ID',
        message:
            'Invalid cardId "$cardId": must match [a-zA-Z0-9_-]{1,48}.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Validates card identifier, title, limits, parent link, and [CardBudget].
  SyscallError? validate() {
    final idErr = validateCardId(cardId);
    if (idErr != null) {
      return idErr;
    }
    if (title.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_TITLE',
        message: 'BoardCard.title must not be empty.',
        recoverable: true,
      );
    }
    if (parentTaskId != null) {
      final parentIdErr = validateCardId(parentTaskId!);
      if (parentIdErr != null) {
        return parentIdErr;
      }
      if (parentTaskId == cardId) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'STACK_CYCLE_DETECTED',
          message: 'A board card cannot be its own parent.',
          recoverable: true,
        );
      }
    }
    for (final depId in dependsOnCardIds) {
      if (!StackedTaskRegistry.validTaskIdPattern.hasMatch(depId)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_DEPENDENCY_CARD_ID',
          message:
              'Invalid dependency cardId "$depId": must match [a-zA-Z0-9_-]{1,48}.',
          recoverable: true,
        );
      }
      if (depId == cardId) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'DEPENDENCY_CYCLE_DETECTED',
          message: 'Card "$cardId" cannot depend on itself.',
          recoverable: true,
        );
      }
    }
    if (reworkCount < 0 ||
        maxReworks < 0 ||
        replanCount < 0 ||
        maxReplans < 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_LIMITS',
        message:
            'Card rework/replan counters and limits must be >= 0 (rework=$reworkCount/$maxReworks, replan=$replanCount/$maxReplans).',
        recoverable: true,
      );
    }
    return budget.validate();
  }

  /// Returns a new [BoardCard] recording [personaId] as having participated in
  /// implementing this card ([D-902], [D-906], [D-1322]).
  ///
  /// Returns `(card: this, changed: false)` if [personaId] is blank or already
  /// present (case-insensitive deduplication preserving order).
  ({BoardCard card, bool changed}) withRecordedImplementer(
    String personaId, {
    String? updatedAtUtc,
  }) {
    final trimmed = personaId.trim();
    if (trimmed.isEmpty) {
      return (card: this, changed: false);
    }
    final lower = trimmed.toLowerCase();
    for (final existing in implementedByPersonaIds) {
      if (existing.toLowerCase() == lower) {
        return (card: this, changed: false);
      }
    }
    return (
      card: copyWith(
        implementedByPersonaIds: <String>[...implementedByPersonaIds, trimmed],
        updatedAtUtc: updatedAtUtc,
      ),
      changed: true,
    );
  }

  /// Returns `true` if [personaId] is recorded in [implementedByPersonaIds]
  /// (case-insensitive comparison).
  bool hasImplementer(String personaId) {
    final lower = personaId.trim().toLowerCase();
    if (lower.isEmpty) {
      return false;
    }
    for (final existing in implementedByPersonaIds) {
      if (existing.toLowerCase() == lower) {
        return true;
      }
    }
    return false;
  }

  /// Returns a new [BoardCard] with timeline [entry] appended to [discussionLog] ([D-1322]).
  BoardCard withAppendedDiscussion(
    BoardDiscussionEntry entry, {
    String? updatedAtUtc,
  }) {
    return copyWith(
      discussionLog: <BoardDiscussionEntry>[...discussionLog, entry],
      updatedAtUtc: updatedAtUtc,
    );
  }

  /// Projects this card to a Stage 3 [StackedTaskNode] for shared registry sync ([D-905], [D-1003], [D-1801]).
  StackedTaskNode toStackedTaskNode({Pid? activePid}) {
    final effectiveWorkingChangeId =
        (squashedChangeId != null && squashedChangeId!.trim().isNotEmpty)
            ? squashedChangeId!.trim()
            : workingChangeId;
    final effectiveCommitId =
        (squashedCommitId != null && squashedCommitId!.trim().isNotEmpty)
            ? squashedCommitId!.trim()
            : (commitId.trim().isNotEmpty
                ? commitId
                : (integratedCommitId?.trim() ?? ''));
    return StackedTaskNode(
      taskId: cardId,
      title: title,
      description: description,
      parentTaskId: parentTaskId,
      baseChangeId: baseChangeId,
      workingChangeId: effectiveWorkingChangeId,
      commitId: effectiveCommitId,
      workspaceName: workspaceName,
      workspaceRoot: workspaceRoot,
      assignedModel: assignedModel,
      assignedReasoningEffort: assignedReasoningEffort,
      activePid: activePid,
      state: state.toStackedTaskState(),
      hasConflicts: hasConflicts,
      conflictedFiles: List<String>.from(conflictedFiles),
      lastSyncedOpId: lastSyncedOpId,
    );
  }

  /// Returns an immutable copy of this [BoardCard] with selected fields updated ([D-1322]).
  ///
  /// Nullable fields support both explicit `null` clearing via sentinel defaults
  /// (e.g. `card.copyWith(pendingInput: null, diagnosticReason: null)`) and
  /// backward-compatible `clear*` boolean flags.
  BoardCard copyWith({
    String? title,
    BoardCardState? state,
    Object? parentTaskId = _boardCardUnset,
    bool clearParentTaskId = false,
    String? targetWorkspaceDir,
    String? workspaceName,
    String? workspaceRoot,
    String? baseChangeId,
    String? workingChangeId,
    String? commitId,
    Object? lastSyncedOpId = _boardCardUnset,
    bool clearLastSyncedOpId = false,
    bool? hasConflicts,
    List<String>? conflictedFiles,
    Object? assigneePersonaId = _boardCardUnset,
    bool clearAssigneePersonaId = false,
    Object? reviewerPersonaId = _boardCardUnset,
    bool clearReviewerPersonaId = false,
    Iterable<String>? implementedByPersonaIds,
    Object? assignedModel = _boardCardUnset,
    bool clearAssignedModel = false,
    Object? assignedReasoningEffort = _boardCardUnset,
    bool clearAssignedReasoningEffort = false,
    int? reworkCount,
    int? maxReworks,
    int? replanCount,
    int? maxReplans,
    CardBudget? budget,
    Object? pendingInput = _boardCardUnset,
    bool clearPendingInput = false,
    Object? diagnosticReason = _boardCardUnset,
    bool clearDiagnosticReason = false,
    String? description,
    String? acceptanceCriteria,
    List<BoardDiscussionEntry>? discussionLog,
    int? sortOrder,
    Object? originChatContextId = _boardCardUnset,
    bool clearOriginChatContextId = false,
    Object? originPersonaId = _boardCardUnset,
    bool clearOriginPersonaId = false,
    Object? decomposedFromCardId = _boardCardUnset,
    bool clearDecomposedFromCardId = false,
    Iterable<String>? dependsOnCardIds,
    BoardIntegrationStatus? integrationStatus,
    Object? integratedCommitId = _boardCardUnset,
    bool clearIntegratedCommitId = false,
    Object? integrationMergeChangeId = _boardCardUnset,
    bool clearIntegrationMergeChangeId = false,
    Object? finalizerChangeId = _boardCardUnset,
    bool clearFinalizerChangeId = false,
    Object? finalizerCommitId = _boardCardUnset,
    bool clearFinalizerCommitId = false,
    Object? squashedChangeId = _boardCardUnset,
    bool clearSquashedChangeId = false,
    Object? squashedCommitId = _boardCardUnset,
    bool clearSquashedCommitId = false,
    Object? integratedAtUtc = _boardCardUnset,
    bool clearIntegratedAtUtc = false,
    Object? integratedBy = _boardCardUnset,
    bool clearIntegratedBy = false,
    Object? integrationOpId = _boardCardUnset,
    bool clearIntegrationOpId = false,
    bool? workspaceArchived,
    String? updatedAtUtc,
  }) {
    final String? resolvedParentTaskId = clearParentTaskId
        ? null
        : (identical(parentTaskId, _boardCardUnset)
            ? this.parentTaskId
            : parentTaskId as String?);
    final String? resolvedLastSyncedOpId = clearLastSyncedOpId
        ? null
        : (identical(lastSyncedOpId, _boardCardUnset)
            ? this.lastSyncedOpId
            : lastSyncedOpId as String?);
    final String? resolvedAssigneePersonaId = clearAssigneePersonaId
        ? null
        : (identical(assigneePersonaId, _boardCardUnset)
            ? this.assigneePersonaId
            : assigneePersonaId as String?);
    final String? resolvedReviewerPersonaId = clearReviewerPersonaId
        ? null
        : (identical(reviewerPersonaId, _boardCardUnset)
            ? this.reviewerPersonaId
            : reviewerPersonaId as String?);
    final String? resolvedAssignedModel = clearAssignedModel
        ? null
        : (identical(assignedModel, _boardCardUnset)
            ? this.assignedModel
            : assignedModel as String?);
    final ReasoningEffort? resolvedAssignedReasoningEffort =
        clearAssignedReasoningEffort
            ? null
            : (identical(assignedReasoningEffort, _boardCardUnset)
                ? this.assignedReasoningEffort
                : assignedReasoningEffort as ReasoningEffort?);
    final PendingInputPrompt? resolvedPendingInput = clearPendingInput
        ? null
        : (identical(pendingInput, _boardCardUnset)
            ? this.pendingInput
            : pendingInput as PendingInputPrompt?);
    final String? resolvedDiagnosticReason = clearDiagnosticReason
        ? null
        : (identical(diagnosticReason, _boardCardUnset)
            ? this.diagnosticReason
            : diagnosticReason as String?);
    final String? resolvedOriginChatContextId = clearOriginChatContextId
        ? null
        : (identical(originChatContextId, _boardCardUnset)
            ? this.originChatContextId
            : originChatContextId as String?);
    final String? resolvedOriginPersonaId = clearOriginPersonaId
        ? null
        : (identical(originPersonaId, _boardCardUnset)
            ? this.originPersonaId
            : originPersonaId as String?);
    final String? resolvedDecomposedFromCardId = clearDecomposedFromCardId
        ? null
        : (identical(decomposedFromCardId, _boardCardUnset)
            ? this.decomposedFromCardId
            : decomposedFromCardId as String?);
    final String? resolvedIntegratedCommitId = clearIntegratedCommitId
        ? null
        : (identical(integratedCommitId, _boardCardUnset)
            ? this.integratedCommitId
            : integratedCommitId as String?);
    final String? resolvedIntegrationMergeChangeId = clearIntegrationMergeChangeId
        ? null
        : (identical(integrationMergeChangeId, _boardCardUnset)
            ? this.integrationMergeChangeId
            : integrationMergeChangeId as String?);
    final String? resolvedFinalizerChangeId = clearFinalizerChangeId
        ? null
        : (identical(finalizerChangeId, _boardCardUnset)
            ? this.finalizerChangeId
            : finalizerChangeId as String?);
    final String? resolvedFinalizerCommitId = clearFinalizerCommitId
        ? null
        : (identical(finalizerCommitId, _boardCardUnset)
            ? this.finalizerCommitId
            : finalizerCommitId as String?);
    final String? resolvedSquashedChangeId = clearSquashedChangeId
        ? null
        : (identical(squashedChangeId, _boardCardUnset)
            ? this.squashedChangeId
            : squashedChangeId as String?);
    final String? resolvedSquashedCommitId = clearSquashedCommitId
        ? null
        : (identical(squashedCommitId, _boardCardUnset)
            ? this.squashedCommitId
            : squashedCommitId as String?);
    final String? resolvedIntegratedAtUtc = clearIntegratedAtUtc
        ? null
        : (identical(integratedAtUtc, _boardCardUnset)
            ? this.integratedAtUtc
            : integratedAtUtc as String?);
    final String? resolvedIntegratedBy = clearIntegratedBy
        ? null
        : (identical(integratedBy, _boardCardUnset)
            ? this.integratedBy
            : integratedBy as String?);
    final String? resolvedIntegrationOpId = clearIntegrationOpId
        ? null
        : (identical(integrationOpId, _boardCardUnset)
            ? this.integrationOpId
            : integrationOpId as String?);

    return BoardCard(
      cardId: cardId,
      title: title ?? this.title,
      state: state ?? this.state,
      parentTaskId: resolvedParentTaskId,
      targetWorkspaceDir: targetWorkspaceDir ?? this.targetWorkspaceDir,
      workspaceName: workspaceName ?? this.workspaceName,
      workspaceRoot: workspaceRoot ?? this.workspaceRoot,
      baseChangeId: baseChangeId ?? this.baseChangeId,
      workingChangeId: workingChangeId ?? this.workingChangeId,
      commitId: commitId ?? this.commitId,
      lastSyncedOpId: resolvedLastSyncedOpId,
      hasConflicts: hasConflicts ?? this.hasConflicts,
      conflictedFiles: conflictedFiles ?? this.conflictedFiles,
      assigneePersonaId: resolvedAssigneePersonaId,
      reviewerPersonaId: resolvedReviewerPersonaId,
      implementedByPersonaIds:
          implementedByPersonaIds ?? this.implementedByPersonaIds,
      assignedModel: resolvedAssignedModel,
      assignedReasoningEffort: resolvedAssignedReasoningEffort,
      reworkCount: reworkCount ?? this.reworkCount,
      maxReworks: maxReworks ?? this.maxReworks,
      replanCount: replanCount ?? this.replanCount,
      maxReplans: maxReplans ?? this.maxReplans,
      budget: budget ?? this.budget,
      pendingInput: resolvedPendingInput,
      diagnosticReason: resolvedDiagnosticReason,
      description: description ?? this.description,
      acceptanceCriteria: acceptanceCriteria ?? this.acceptanceCriteria,
      discussionLog: discussionLog ?? this.discussionLog,
      sortOrder: sortOrder ?? this.sortOrder,
      originChatContextId: resolvedOriginChatContextId,
      originPersonaId: resolvedOriginPersonaId,
      decomposedFromCardId: resolvedDecomposedFromCardId,
      dependsOnCardIds: dependsOnCardIds ?? this.dependsOnCardIds,
      integrationStatus: integrationStatus ?? this.integrationStatus,
      integratedCommitId: resolvedIntegratedCommitId,
      integrationMergeChangeId: resolvedIntegrationMergeChangeId,
      finalizerChangeId: resolvedFinalizerChangeId,
      finalizerCommitId: resolvedFinalizerCommitId,
      squashedChangeId: resolvedSquashedChangeId,
      squashedCommitId: resolvedSquashedCommitId,
      integratedAtUtc: resolvedIntegratedAtUtc,
      integratedBy: resolvedIntegratedBy,
      integrationOpId: resolvedIntegrationOpId,
      workspaceArchived: workspaceArchived ?? this.workspaceArchived,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }

  /// Serializes this card with backward-compatible `taskId` and `legacyState` keys ([D-902] §1.2, [D-1401]).
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'cardId': cardId,
      'taskId': cardId,
      'title': title,
      'state': state.wireValue,
      'column': resolveColumn().wireValue,
      'legacyState': state.toStackedTaskState().wireValue,
      'sortOrder': sortOrder,
      'originChatContextId': originChatContextId,
      'originPersonaId': originPersonaId,
      'decomposedFromCardId': decomposedFromCardId,
      'dependsOnCardIds': List<String>.from(dependsOnCardIds),
      'integrationStatus': integrationStatus.wireValue,
      'integratedCommitId': integratedCommitId,
      'integrationMergeChangeId': integrationMergeChangeId,
      'finalizerChangeId': finalizerChangeId,
      'finalizerCommitId': finalizerCommitId,
      'squashedChangeId': squashedChangeId,
      'squashedCommitId': squashedCommitId,
      'integratedAtUtc': integratedAtUtc,
      'integratedBy': integratedBy,
      'integrationOpId': integrationOpId,
      'workspaceArchived': workspaceArchived,
      'parentTaskId': parentTaskId,
      'targetWorkspaceDir': targetWorkspaceDir,
      'workspaceName': workspaceName,
      'workspaceRoot': workspaceRoot,
      'baseChangeId': baseChangeId,
      'workingChangeId': workingChangeId,
      'commitId': commitId,
      'lastSyncedOpId': lastSyncedOpId,
      'hasConflicts': hasConflicts,
      'conflictedFiles': List<String>.from(conflictedFiles),
      'assigneePersonaId': assigneePersonaId,
      'reviewerPersonaId': reviewerPersonaId,
      'implementedByPersonaIds': List<String>.from(implementedByPersonaIds),
      'assignedModel': assignedModel,
      if (assignedReasoningEffort != null)
        'assignedReasoningEffort': assignedReasoningEffort!.wireValue,
      'reworkCount': reworkCount,
      'maxReworks': maxReworks,
      'replanCount': replanCount,
      'maxReplans': maxReplans,
      'budget': budget.toJson(),
      'pendingInput': pendingInput?.toJson(),
      'diagnosticReason': diagnosticReason,
      'description': description,
      'acceptanceCriteria': acceptanceCriteria,
      'discussionLog':
          discussionLog.map((e) => e.toJson()).toList(growable: false),
      'createdAtUtc': createdAtUtc,
      'updatedAtUtc': updatedAtUtc,
    };
  }

  /// Deserializes a [BoardCard] from JSON (accepting legacy `taskId` and `todo`/`running` aliases).
  factory BoardCard.fromJson(Map<String, dynamic> json) {
    final rawCardId = json['cardId'] ?? json['taskId'];
    if (rawCardId is! String || rawCardId.trim().isEmpty) {
      throw const FormatException(
        'INVALID_CARD_ID: BoardCard.cardId must be a non-empty string.',
      );
    }
    final cardIdErr = validateCardId(rawCardId);
    if (cardIdErr != null) {
      throw FormatException('${cardIdErr.reason}: ${cardIdErr.message}');
    }

    final title = json['title'];
    if (title is! String || title.trim().isEmpty) {
      throw const FormatException(
        'INVALID_CARD_TITLE: BoardCard.title must be a non-empty string.',
      );
    }

    final rawState = json['state'];
    if (rawState is! String) {
      throw const FormatException(
        'INVALID_CARD_STATE: BoardCard.state must be a string.',
      );
    }
    final parsedState = BoardCardState.tryParse(rawState);
    if (parsedState == null) {
      throw FormatException(
        'INVALID_CARD_STATE: Unknown BoardCardState "$rawState".',
      );
    }

    final rawParentId = json['parentTaskId'];
    if (rawParentId != null && rawParentId is! String) {
      throw const FormatException(
        'BoardCard.parentTaskId must be a string or null.',
      );
    }
    if (rawParentId is String && rawParentId.isNotEmpty) {
      final parentErr = validateCardId(rawParentId);
      if (parentErr != null) {
        throw FormatException('${parentErr.reason}: ${parentErr.message}');
      }
    }

    final targetWorkspaceDir = json['targetWorkspaceDir'];
    if (targetWorkspaceDir is! String) {
      throw const FormatException(
        'BoardCard.targetWorkspaceDir must be a string.',
      );
    }
    final workspaceRoot = json['workspaceRoot'];
    if (workspaceRoot is! String) {
      throw const FormatException(
        'BoardCard.workspaceRoot must be a string.',
      );
    }

    List<String> readStringList(String key) {
      final raw = json[key];
      if (raw == null) {
        return const <String>[];
      }
      if (raw is! List) {
        throw FormatException('BoardCard.$key must be a list.');
      }
      return raw.map((e) {
        if (e is! String) {
          throw FormatException('BoardCard.$key elements must be strings.');
        }
        return e;
      }).toList(growable: false);
    }

    int readInt(String key, int fallback) {
      final raw = json[key];
      if (raw == null) {
        return fallback;
      }
      if (raw is int) {
        return raw;
      }
      if (raw is num && raw == raw.toInt()) {
        return raw.toInt();
      }
      throw FormatException('BoardCard.$key must be an integer.');
    }

    String readString(String key, {String fallback = ''}) {
      final raw = json[key];
      if (raw == null) {
        return fallback;
      }
      if (raw is! String) {
        throw FormatException('BoardCard.$key must be a string.');
      }
      return raw;
    }

    String? readNullableString(String key) {
      final raw = json[key];
      if (raw == null) {
        return null;
      }
      if (raw is! String) {
        throw FormatException('BoardCard.$key must be a string or null.');
      }
      return raw;
    }

    final rawBudget = json['budget'];
    final CardBudget parsedBudget;
    if (rawBudget == null) {
      parsedBudget = const CardBudget();
    } else if (rawBudget is Map) {
      parsedBudget = CardBudget.fromJson(
        Map<String, dynamic>.from(rawBudget),
      );
      final budgetErr = parsedBudget.validate();
      if (budgetErr != null) {
        throw FormatException('${budgetErr.reason}: ${budgetErr.message}');
      }
    } else {
      throw const FormatException('BoardCard.budget must be an object or null.');
    }

    final rawPending = json['pendingInput'];
    final PendingInputPrompt? parsedPending;
    if (rawPending == null) {
      parsedPending = null;
    } else if (rawPending is Map) {
      parsedPending = PendingInputPrompt.fromJson(
        Map<String, dynamic>.from(rawPending),
      );
    } else {
      throw const FormatException(
        'BoardCard.pendingInput must be an object or null.',
      );
    }

    final rawLog = json['discussionLog'];
    final parsedLog = <BoardDiscussionEntry>[];
    if (rawLog != null) {
      if (rawLog is! List) {
        throw const FormatException('BoardCard.discussionLog must be a list.');
      }
      for (final item in rawLog) {
        if (item is! Map) {
          throw const FormatException(
            'BoardCard.discussionLog entries must be objects.',
          );
        }
        parsedLog.add(
          BoardDiscussionEntry.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }

    final rawHasConflicts = json['hasConflicts'];
    if (rawHasConflicts != null && rawHasConflicts is! bool) {
      throw const FormatException('BoardCard.hasConflicts must be a boolean.');
    }

    final rawWorkspaceArchived = json['workspaceArchived'];
    if (rawWorkspaceArchived != null && rawWorkspaceArchived is! bool) {
      throw const FormatException(
        'BoardCard.workspaceArchived must be a boolean.',
      );
    }

    final rawIntegrationStatus = json['integrationStatus'];
    if (rawIntegrationStatus != null && rawIntegrationStatus is! String) {
      throw const FormatException(
        'BoardCard.integrationStatus must be a string or null.',
      );
    }
    final parsedIntegrationStatus =
        BoardIntegrationStatus.tryParse(rawIntegrationStatus as String?) ??
            BoardIntegrationStatus.notIntegrated;

    final rawAssignedEffort =
        json['assignedReasoningEffort'] ?? json['assigned_reasoning_effort'];
    final parsedAssignedEffort = ReasoningEffort.parseOptional(
      rawAssignedEffort,
      fieldName: 'BoardCard.assignedReasoningEffort',
    );
    if (parsedAssignedEffort.isFailure) {
      throw FormatException(
        'INVALID_REASONING_EFFORT: ${parsedAssignedEffort.error!.message}',
      );
    }

    final nowFallback = DateTime.now().toUtc().toIso8601String();
    final createdAtUtc = readString('createdAtUtc', fallback: nowFallback);
    final updatedAtUtc = readString('updatedAtUtc', fallback: createdAtUtc);

    final card = BoardCard(
      cardId: rawCardId,
      title: title,
      state: parsedState,
      parentTaskId:
          (rawParentId is String && rawParentId.isEmpty) ? null : rawParentId as String?,
      targetWorkspaceDir: targetWorkspaceDir,
      workspaceName: readNullableString('workspaceName'),
      workspaceRoot: workspaceRoot,
      baseChangeId: readString('baseChangeId'),
      workingChangeId: readString('workingChangeId'),
      commitId: readString('commitId'),
      lastSyncedOpId: readNullableString('lastSyncedOpId'),
      hasConflicts: (rawHasConflicts as bool?) ?? false,
      conflictedFiles: readStringList('conflictedFiles'),
      assigneePersonaId: readNullableString('assigneePersonaId'),
      reviewerPersonaId: readNullableString('reviewerPersonaId'),
      implementedByPersonaIds: readStringList('implementedByPersonaIds'),
      assignedModel: readNullableString('assignedModel'),
      assignedReasoningEffort: parsedAssignedEffort.value!.effort,
      reworkCount: readInt('reworkCount', 0),
      maxReworks: readInt('maxReworks', defaultMaxReworks),
      replanCount: readInt('replanCount', 0),
      maxReplans: readInt('maxReplans', defaultMaxReplans),
      budget: parsedBudget,
      pendingInput: parsedPending,
      diagnosticReason: readNullableString('diagnosticReason'),
      description: readString('description'),
      acceptanceCriteria: readString('acceptanceCriteria'),
      discussionLog: parsedLog,
      sortOrder: readInt('sortOrder', 0),
      originChatContextId: readNullableString('originChatContextId'),
      originPersonaId: readNullableString('originPersonaId'),
      decomposedFromCardId: readNullableString('decomposedFromCardId'),
      dependsOnCardIds: readStringList('dependsOnCardIds'),
      integrationStatus: parsedIntegrationStatus,
      integratedCommitId: readNullableString('integratedCommitId'),
      integrationMergeChangeId: readNullableString('integrationMergeChangeId'),
      finalizerChangeId: readNullableString('finalizerChangeId'),
      finalizerCommitId: readNullableString('finalizerCommitId'),
      squashedChangeId: readNullableString('squashedChangeId'),
      squashedCommitId: readNullableString('squashedCommitId'),
      integratedAtUtc: readNullableString('integratedAtUtc'),
      integratedBy: readNullableString('integratedBy'),
      integrationOpId: readNullableString('integrationOpId'),
      workspaceArchived: (rawWorkspaceArchived as bool?) ?? false,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
    final err = card.validate();
    if (err != null) {
      throw FormatException('${err.reason}: ${err.message}');
    }
    return card;
  }

  static List<String> _deduplicateDependencyIds(Iterable<String> rawIds) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawIds) {
      final trimmed = raw.trim();
      if (seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  static List<String> _deduplicatePersonaIds(Iterable<String> rawIds) {
    final result = <String>[];
    final seenLower = <String>{};
    for (final raw in rawIds) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (seenLower.add(trimmed.toLowerCase())) {
        result.add(trimmed);
      }
    }
    return result;
  }
}

/// Pure output of a permitted [BoardStateMachine.evaluateTransition] ([D-906]).
@immutable
class BoardTransitionOutcome {
  const BoardTransitionOutcome({
    required this.card,
    required this.fromState,
    required this.toState,
    required this.discussionEntry,
    this.wasRework = false,
    this.wasEscalatedToNeedsInput = false,
    this.escalationReason,
  });

  /// Updated deep-copied card reflecting the transition.
  final BoardCard card;

  /// Previous state before transition.
  final BoardCardState fromState;

  /// Resulting effective state (may be `needs_input` on rework/replan escalation).
  final BoardCardState toState;

  /// Timeline entry appended to [card].
  final BoardDiscussionEntry discussionEntry;

  /// Whether this transition was a `review -> in_progress` rework request
  /// (including when escalated to `needs_input` at `maxReworks`).
  final bool wasRework;

  /// Whether rework or replan limits triggered automatic escalation to `needs_input`.
  final bool wasEscalatedToNeedsInput;

  /// Escalation reason code if [wasEscalatedToNeedsInput] is `true`.
  final String? escalationReason;
}

/// Pure Ring 0 Kanban board state machine enforcing Segregation of Duties,
/// conflict guards, transition integrity, and rework/replan escalation ([D-906] §5.2).
class BoardStateMachine {
  const BoardStateMachine._();

  /// Parses [rawState] into a [BoardCardState] or returns `EINVAL: INVALID_CARD_STATE`.
  static SyscallResult<BoardCardState> parseStateOrError(String rawState) {
    final parsed = BoardCardState.tryParse(rawState);
    if (parsed == null) {
      return SyscallResult<BoardCardState>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CARD_STATE',
          message: 'Unknown board card state "$rawState".',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<BoardCardState>.success(parsed);
  }

  /// Evaluates a requested transition without mutating the input [card].
  ///
  /// Enforces all [D-906] §5.2 invariants:
  /// 1. Missing card -> `ENOENT: CARD_NOT_FOUND`.
  /// 2. `toState == done`:
  ///    - Bot/System must transition strictly from `review`; Human only from
  ///      `review`, `in_progress`, `paused`, or `needs_input` -> otherwise
  ///      `ECONFLICT: INVALID_BOARD_TRANSITION`.
  ///    - `hasConflicts || conflictedFiles.isNotEmpty` -> `ECONFLICT: CARD_HAS_CONFLICTS`.
  ///    - Bot whose `actorPersonaId` is in `implementedByPersonaIds` ->
  ///      `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` (`recoverable: false`).
  /// 3. `review -> in_progress` (rework):
  ///    - Blank comment -> `EINVAL: EMPTY_REWORK_COMMENT`.
  ///    - `reworkCount + 1 >= maxReworks` -> automatic escalation to `needs_input`
  ///      with `MAX_REWORKS_EXCEEDED`.
  /// 4. `isReplanBlocker == true`:
  ///    - `replanCount + 1 >= maxReplans` -> automatic escalation to `needs_input`
  ///      with `MAX_REPLANS_EXCEEDED`.
  static SyscallResult<BoardTransitionOutcome> evaluateTransition({
    required BoardCard? card,
    required BoardCardState toState,
    required BoardActorType actorType,
    String? actorPersonaId,
    String? comment,
    bool isReplanBlocker = false,
    PendingInputPrompt? pendingInput,
    DateTime? nowUtc,
  }) {
    if (card == null) {
      return const SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card was not found.',
          recoverable: true,
        ),
      );
    }

    final fromState = card.state;
    final ts = (nowUtc ?? DateTime.now()).toUtc().toIso8601String();
    final trimmedPersona = actorPersonaId?.trim();
    final effectiveActorId =
        (trimmedPersona != null && trimmedPersona.isNotEmpty)
            ? trimmedPersona
            : actorType.wireValue;
    final trimmedComment = comment?.trim() ?? '';

    if (fromState == toState) {
      return SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'INVALID_BOARD_TRANSITION',
          message:
              'Card "${card.cardId}" is already in state "${fromState.wireValue}".',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'fromState': fromState.wireValue,
            'toState': toState.wireValue,
          },
        ),
      );
    }

    // 1. Strict guard for transitions to `done`.
    if (toState == BoardCardState.done) {
      final allowedForDone = actorType == BoardActorType.human
          ? _humanAllowedDoneSourceStates
          : const <BoardCardState>{BoardCardState.review};
      final isPostApprovalRecovery = card.isPostApprovalIntegrationEscalation &&
          (actorType == BoardActorType.human ||
              actorType == BoardActorType.system);
      if (!allowedForDone.contains(fromState) && !isPostApprovalRecovery) {
        return SyscallResult<BoardTransitionOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'INVALID_BOARD_TRANSITION',
            message:
                '${actorType.wireValue} cannot transition card "${card.cardId}" directly from "${fromState.wireValue}" to "done".',
            recoverable: true,
            details: <String, dynamic>{
              'cardId': card.cardId,
              'actorType': actorType.wireValue,
              'fromState': fromState.wireValue,
              'toState': toState.wireValue,
            },
          ),
        );
      }

      if (card.hasConflicts || card.conflictedFiles.isNotEmpty) {
        return SyscallResult<BoardTransitionOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_HAS_CONFLICTS',
            message:
                'Cannot mark card "${card.cardId}" as done while unresolved conflicts exist.',
            recoverable: true,
            details: <String, dynamic>{
              'cardId': card.cardId,
              'conflictedFiles': List<String>.from(card.conflictedFiles),
            },
          ),
        );
      }

      if (actorType == BoardActorType.bot) {
        final botPersonaId =
            (trimmedPersona == null || trimmedPersona.isEmpty)
                ? 'default'
                : trimmedPersona;
        if (card.hasImplementer(botPersonaId)) {
          return SyscallResult<BoardTransitionOutcome>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'SEGREGATION_OF_DUTIES_VIOLATION',
              message:
                  'Self-approval denied: persona "$botPersonaId" participated in implementing card "${card.cardId}" and cannot approve review -> done.',
              recoverable: false,
              hint:
                  'Have an independent reviewer persona or a human approve this card.',
              details: <String, dynamic>{
                'cardId': card.cardId,
                'actorPersonaId': botPersonaId,
                'implementedByPersonaIds': card.implementedByPersonaIds,
              },
            ),
          );
        }
      }

      final entry = BoardDiscussionEntry(
        timestampUtc: ts,
        actorType: actorType.wireValue,
        actorId: effectiveActorId,
        eventKind: 'transition',
        fromState: fromState.wireValue,
        toState: BoardCardState.done.wireValue,
        message: trimmedComment.isNotEmpty
            ? trimmedComment
            : 'Approved and transitioned to done.',
      );
      final updated = card.copyWith(
        state: BoardCardState.done,
        hasConflicts: false,
        conflictedFiles: const <String>[],
        clearPendingInput: true,
        clearDiagnosticReason:
            BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason) ||
                BoardCard.isIntegrationDiagnosticReason(card.diagnosticReason) ||
                card.isPostApprovalIntegrationEscalation,
        updatedAtUtc: ts,
        discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
      );
      return SyscallResult<BoardTransitionOutcome>.success(
        BoardTransitionOutcome(
          card: updated,
          fromState: fromState,
          toState: BoardCardState.done,
          discussionEntry: entry,
        ),
      );
    }

    // 2. Rework (`review -> in_progress`) with mandatory comment and limit escalation.
    if (fromState == BoardCardState.review &&
        toState == BoardCardState.inProgress) {
      if (trimmedComment.isEmpty) {
        return const SyscallResult<BoardTransitionOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'EMPTY_REWORK_COMMENT',
            message:
                'A non-empty rework comment is required when sending a card from review back to in_progress.',
            recoverable: true,
          ),
        );
      }

      final nextReworkCount = card.reworkCount + 1;
      if (nextReworkCount >= card.maxReworks) {
        final escalationPrompt = pendingInput ??
            PendingInputPrompt(
              question:
                  'Rework limit reached ($nextReworkCount/${card.maxReworks}). Please advise how to proceed.',
              options: const <String>[
                'Continue with guidance',
                'Reassign / Adjust scope',
                'Pause card',
              ],
              contextSummary: trimmedComment,
              sessionKey:
                  '${card.assigneePersonaId ?? 'default'}::card:${card.cardId}',
              escalationReason: PendingInputPrompt.reasonMaxReworksExceeded,
              requestedAtUtc: ts,
            );
        final entry = BoardDiscussionEntry(
          timestampUtc: ts,
          actorType: actorType.wireValue,
          actorId: effectiveActorId,
          eventKind: 'escalation',
          fromState: fromState.wireValue,
          toState: BoardCardState.needsInput.wireValue,
          message:
              'Rework limit reached ($nextReworkCount/${card.maxReworks}): $trimmedComment',
        );
        final updated = card.copyWith(
          state: BoardCardState.needsInput,
          reworkCount: nextReworkCount,
          pendingInput: escalationPrompt,
          clearDiagnosticReason:
              BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason),
          updatedAtUtc: ts,
          discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
        );
        return SyscallResult<BoardTransitionOutcome>.success(
          BoardTransitionOutcome(
            card: updated,
            fromState: fromState,
            toState: BoardCardState.needsInput,
            discussionEntry: entry,
            wasRework: true,
            wasEscalatedToNeedsInput: true,
            escalationReason: PendingInputPrompt.reasonMaxReworksExceeded,
          ),
        );
      }

      final entry = BoardDiscussionEntry(
        timestampUtc: ts,
        actorType: actorType.wireValue,
        actorId: effectiveActorId,
        eventKind: 'rework',
        fromState: fromState.wireValue,
        toState: BoardCardState.inProgress.wireValue,
        message: trimmedComment,
      );
      final updated = card.copyWith(
        state: BoardCardState.inProgress,
        reworkCount: nextReworkCount,
        clearPendingInput: true,
        clearDiagnosticReason:
            BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason),
        updatedAtUtc: ts,
        discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
      );
      return SyscallResult<BoardTransitionOutcome>.success(
        BoardTransitionOutcome(
          card: updated,
          fromState: fromState,
          toState: BoardCardState.inProgress,
          discussionEntry: entry,
          wasRework: true,
        ),
      );
    }

    // 3. Validate non-done transition edge legality.
    final isSystemPostDoneEscalation = fromState == BoardCardState.done &&
        actorType == BoardActorType.system &&
        _systemAllowedPostDoneTargets.contains(toState);
    final allowedTargets = _allowedNonDoneTransitions[fromState];
    if (!isSystemPostDoneEscalation &&
        (allowedTargets == null || !allowedTargets.contains(toState))) {
      return SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'INVALID_BOARD_TRANSITION',
          message: fromState == BoardCardState.done
              ? 'Card "${card.cardId}" is already in terminal state "done".'
              : 'Transition "${fromState.wireValue}" -> "${toState.wireValue}" is not permitted for card "${card.cardId}".',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'fromState': fromState.wireValue,
            'toState': toState.wireValue,
          },
        ),
      );
    }

    // 4. Replan blocker limit escalation (`replanCount + 1 >= maxReplans`).
    if (isReplanBlocker && toState == BoardCardState.blocked) {
      final nextReplanCount = card.replanCount + 1;
      if (nextReplanCount >= card.maxReplans) {
        final escalationPrompt = pendingInput ??
            PendingInputPrompt(
              question:
                  'Replan limit reached ($nextReplanCount/${card.maxReplans}). Please advise how to proceed.',
              options: const <String>[
                'Approve revised plan',
                'Adjust scope',
                'Pause card',
              ],
              contextSummary: trimmedComment.isNotEmpty
                  ? trimmedComment
                  : 'Replan requested.',
              sessionKey:
                  '${card.assigneePersonaId ?? 'default'}::card:${card.cardId}',
              escalationReason: PendingInputPrompt.reasonMaxReplansExceeded,
              requestedAtUtc: ts,
            );
        final entry = BoardDiscussionEntry(
          timestampUtc: ts,
          actorType: actorType.wireValue,
          actorId: effectiveActorId,
          eventKind: 'escalation',
          fromState: fromState.wireValue,
          toState: BoardCardState.needsInput.wireValue,
          message:
              'Replan limit reached ($nextReplanCount/${card.maxReplans})${trimmedComment.isNotEmpty ? ': $trimmedComment' : ''}',
        );
        final updated = card.copyWith(
          state: BoardCardState.needsInput,
          replanCount: nextReplanCount,
          pendingInput: escalationPrompt,
          updatedAtUtc: ts,
          discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
        );
        return SyscallResult<BoardTransitionOutcome>.success(
          BoardTransitionOutcome(
            card: updated,
            fromState: fromState,
            toState: BoardCardState.needsInput,
            discussionEntry: entry,
            wasEscalatedToNeedsInput: true,
            escalationReason: PendingInputPrompt.reasonMaxReplansExceeded,
          ),
        );
      }

      final entry = BoardDiscussionEntry(
        timestampUtc: ts,
        actorType: actorType.wireValue,
        actorId: effectiveActorId,
        eventKind: 'transition',
        fromState: fromState.wireValue,
        toState: BoardCardState.blocked.wireValue,
        message: trimmedComment.isNotEmpty
            ? trimmedComment
            : 'Blocked pending replan ($nextReplanCount/${card.maxReplans}).',
      );
      final updated = card.copyWith(
        state: BoardCardState.blocked,
        replanCount: nextReplanCount,
        clearPendingInput: true,
        updatedAtUtc: ts,
        discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
      );
      return SyscallResult<BoardTransitionOutcome>.success(
        BoardTransitionOutcome(
          card: updated,
          fromState: fromState,
          toState: BoardCardState.blocked,
          discussionEntry: entry,
        ),
      );
    }

    // 5. General permitted transition.
    final isNeedsInput = toState == BoardCardState.needsInput;
    final effectivePendingInput = isNeedsInput
        ? (pendingInput ??
            card.pendingInput ??
            (trimmedComment.isNotEmpty
                ? PendingInputPrompt(
                    question: trimmedComment,
                    contextSummary: trimmedComment,
                    sessionKey:
                        '${card.assigneePersonaId ?? 'default'}::card:${card.cardId}',
                    escalationReason: PendingInputPrompt.reasonUserQuestion,
                    requestedAtUtc: ts,
                  )
                : null))
        : null;

    final eventKind = isNeedsInput
        ? (effectivePendingInput?.escalationReason ==
                PendingInputPrompt.reasonQuotaExceeded
            ? 'budget_exceeded'
            : 'needs_input')
        : 'transition';

    final entry = BoardDiscussionEntry(
      timestampUtc: ts,
      actorType: actorType.wireValue,
      actorId: effectiveActorId,
      eventKind: eventKind,
      fromState: fromState.wireValue,
      toState: toState.wireValue,
      message: trimmedComment.isNotEmpty
          ? trimmedComment
          : 'Transitioned ${fromState.wireValue} -> ${toState.wireValue}.',
    );
    final updated = card.copyWith(
      state: toState,
      pendingInput: effectivePendingInput,
      clearPendingInput: !isNeedsInput,
      updatedAtUtc: ts,
      discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
    );
    return SyscallResult<BoardTransitionOutcome>.success(
      BoardTransitionOutcome(
        card: updated,
        fromState: fromState,
        toState: toState,
        discussionEntry: entry,
      ),
    );
  }

  static const Set<BoardCardState> _systemAllowedPostDoneTargets =
      <BoardCardState>{
    BoardCardState.conflict,
    BoardCardState.needsInput,
    BoardCardState.blocked,
  };

  static const Set<BoardCardState> _humanAllowedDoneSourceStates =
      <BoardCardState>{
    BoardCardState.review,
    BoardCardState.inProgress,
    BoardCardState.paused,
    BoardCardState.needsInput,
  };

  static const Map<BoardCardState, Set<BoardCardState>>
      _allowedNonDoneTransitions = <BoardCardState, Set<BoardCardState>>{
    BoardCardState.backlog: <BoardCardState>{
      BoardCardState.ready,
      BoardCardState.inProgress,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.failed,
    },
    BoardCardState.ready: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.inProgress,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.needsInput,
      BoardCardState.failed,
    },
    BoardCardState.inProgress: <BoardCardState>{
      BoardCardState.ready,
      BoardCardState.review,
      BoardCardState.needsInput,
      BoardCardState.blocked,
      BoardCardState.conflict,
      BoardCardState.paused,
      BoardCardState.failed,
    },
    BoardCardState.review: <BoardCardState>{
      BoardCardState.needsInput,
      BoardCardState.conflict,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.failed,
    },
    BoardCardState.needsInput: <BoardCardState>{
      BoardCardState.inProgress,
      BoardCardState.ready,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.failed,
    },
    BoardCardState.paused: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.ready,
      BoardCardState.inProgress,
      BoardCardState.blocked,
      BoardCardState.needsInput,
      BoardCardState.failed,
    },
    BoardCardState.blocked: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.ready,
      BoardCardState.inProgress,
      BoardCardState.needsInput,
      BoardCardState.paused,
      BoardCardState.failed,
    },
    BoardCardState.conflict: <BoardCardState>{
      BoardCardState.inProgress,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.needsInput,
      BoardCardState.failed,
    },
    BoardCardState.failed: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.ready,
      BoardCardState.paused,
    },
    BoardCardState.done: <BoardCardState>{},
  };
}
