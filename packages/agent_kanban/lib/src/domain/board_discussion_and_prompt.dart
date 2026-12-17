import 'package:meta/meta.dart';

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
