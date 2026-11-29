/// Fine-grained turn termination reason recorded in turn results and `turnSummary` ([D-817]).
enum StopReason {
  /// Model completed the turn naturally without further tool calls.
  endTurn('end_turn', acpStopReason: 'end_turn', isSuspended: false),

  /// Agent called `sys_request_input` and suspended waiting for human/caller answer.
  needsInput('needs_input', acpStopReason: 'end_turn', isSuspended: true),

  /// Agent called `sys_report_blocked` (`dependency` or `environment`) and suspended.
  blocked('blocked', acpStopReason: 'end_turn', isSuspended: true),

  /// Agent called `sys_report_blocked(blockerType: 'replan_required')` and suspended.
  replanRequired(
    'replan_required',
    acpStopReason: 'end_turn',
    isSuspended: true,
  ),

  /// Step limit (`maxTurns`) or token/cost quota reached.
  quotaExceeded(
    'quota_exceeded',
    acpStopReason: 'max_tokens',
    isSuspended: false,
  ),

  /// Explicit `session/cancel` or `CancellationToken`.
  cancelled('cancelled', acpStopReason: 'cancelled', isSuspended: false),

  /// Provider safety/policy refusal.
  refusal('refusal', acpStopReason: 'refusal', isSuspended: false);

  const StopReason(
    this.wireName, {
    required this.acpStopReason,
    required this.isSuspended,
  });

  final String wireName;

  /// Standard ACP v1 `PromptResponse.stopReason` (`"end_turn" | "max_tokens" | "cancelled" | "refusal"`).
  final String acpStopReason;

  /// Whether the session enters the resumable `suspended` state.
  final bool isSuspended;

  static StopReason? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in StopReason.values) {
      if (value.wireName == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Structured pending input request emitted by `sys_request_input` ([D-817]).
class PendingInputRequest {
  PendingInputRequest({
    required this.requestId,
    required this.question,
    List<String> options = const <String>[],
    required this.contextSummary,
    this.targetActor,
    required this.requestedAtUtc,
  }) : options = List<String>.unmodifiable(options);

  factory PendingInputRequest.fromJson(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final question = json['question'];
    final contextSummary = json['contextSummary'];
    final requestedAtUtc = json['requestedAtUtc'];
    if (requestId is! String ||
        question is! String ||
        contextSummary is! String ||
        requestedAtUtc is! String) {
      throw const FormatException(
        'PendingInputRequest missing required string fields.',
      );
    }
    final rawOptions = json['options'];
    final options = rawOptions is List
        ? rawOptions.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    return PendingInputRequest(
      requestId: requestId,
      question: question,
      options: options,
      contextSummary: contextSummary,
      targetActor: json['targetActor'] as String?,
      requestedAtUtc: requestedAtUtc,
    );
  }

  final String requestId;
  final String question;
  final List<String> options;
  final String contextSummary;
  final String? targetActor;
  final String requestedAtUtc;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'requestId': requestId,
        'question': question,
        'options': options,
        'contextSummary': contextSummary,
        'targetActor': targetActor,
        'requestedAtUtc': requestedAtUtc,
      };
}

/// Structured blocker report emitted by `sys_report_blocked` ([D-817]).
class BlockReport {
  const BlockReport({
    required this.reportId,
    required this.reason,
    required this.blockerType,
    this.details,
    required this.reportedAtUtc,
  });

  factory BlockReport.fromJson(Map<String, dynamic> json) {
    final reportId = json['reportId'];
    final reason = json['reason'];
    final blockerType = json['blockerType'];
    final reportedAtUtc = json['reportedAtUtc'];
    if (reportId is! String ||
        reason is! String ||
        blockerType is! String ||
        reportedAtUtc is! String) {
      throw const FormatException(
        'BlockReport missing required string fields.',
      );
    }
    return BlockReport(
      reportId: reportId,
      reason: reason,
      blockerType: blockerType,
      details: json['details'] as String?,
      reportedAtUtc: reportedAtUtc,
    );
  }

  static const Set<String> validBlockerTypes = <String>{
    'dependency',
    'replan_required',
    'environment',
  };

  final String reportId;
  final String reason;

  /// One of `'dependency' | 'replan_required' | 'environment'`.
  final String blockerType;
  final String? details;
  final String reportedAtUtc;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'reportId': reportId,
        'reason': reason,
        'blockerType': blockerType,
        'details': details,
        'reportedAtUtc': reportedAtUtc,
      };
}
