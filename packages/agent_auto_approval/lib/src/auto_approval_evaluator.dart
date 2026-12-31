import 'dart:async';
import 'dart:convert';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        RuntimeDecisionEvaluationPort,
        RuntimeDecisionPredicateOutcome,
        RuntimeDecisionPredicateQuery;

/// Snapshot of resolved `.agent_os/models.json` static config and Decision
/// availability for a given `(cwd, agentHomeDir)` scope ([D-4202], [D-4203]).
final class AutoApprovalScopeSnapshot {
  const AutoApprovalScopeSnapshot({
    required this.config,
    required this.decisionAvailable,
    required this.unavailableReason,
    required this.decisionModel,
    required this.redactor,
  });

  final AutoApprovalStaticConfig config;
  final bool decisionAvailable;
  final String? unavailableReason;
  final String? decisionModel;
  final SecretRedactor redactor;
}

/// Callback invoked whenever an evaluation attempt completes (either
/// `allow_once` or `fallback_human`) to emit Plane 3 audit events ([D-4203]).
typedef AutoApprovalAuditCallback = void Function(
  Map<String, dynamic> eventPayload,
);

/// Callback invoked when `AutoApprovalEvaluator` grants `allow_once` to emit
/// a client-visible ACP notification ([D-4203]).
typedef AutoApprovalGrantedCallback = void Function(
  Map<String, dynamic> notificationPayload,
);

/// Evaluates whether an [ApprovalRequest] is within the Decision-evaluable
/// safe scope and returns `ApprovalDecision.allowOnce()` ONLY on high-confidence
/// safety; returns `null` (Fail-Closed) in every other case ([D-4203]).
final class AutoApprovalEvaluator {
  const AutoApprovalEvaluator({
    this.minConfidence = defaultMinConfidence,
  });

  static const String kCallerTag = 'auto_approval.permission_gate';
  static const String kQuestionId = 'is_safe_to_auto_approve';
  static const String kInstructions =
      'このツール操作が破壊的・不可逆・権限昇格・外部送信・機密露出を伴わず、'
      '高確信で安全に自動許可できる範囲内かを判定する。'
      '少しでも判断材料が不足するか不確実な場合は false を選ぶこと。';
  static const String kTrueDescription =
      '操作が非破壊的・可逆であり、権限昇格・外部送信・機密露出を伴わず、'
      '高確信で安全に自動許可できる。';
  static const String kFalseDescription =
      '破壊的・不可逆・権限昇格・外部送信・機密露出の可能性がある、'
      'または判断材料が不足し不確実である。';
  static const String kAutoApprovedLabel = '[AI判定 自動承認]';

  static const double defaultMinConfidence = 0.70;
  static const int maxArgsSummaryChars = 2000;

  static final RegExp _syscallNamePattern = RegExp(r'^[a-z][a-z0-9_]{1,63}$');

  static const List<String> _wrappedSyscallKeys = <String>[
    'syscall',
    'syscallName',
    'target_syscall',
    'targetSyscall',
    'tool',
  ];

  final double minConfidence;

  /// Evaluates [request] under [mode] using [decisionPort] and [snapshot].
  ///
  /// Returns `const ApprovalDecision.allowOnce()` ONLY when:
  /// - [mode] is `'decision'`
  /// - not cancelled
  /// - [decisionPort] is mounted and available for scope
  /// - [request] is not in the baseline/configured human-only exclusion scope
  /// - Decision outcome returns `probability >= config.safetyThreshold` and
  ///   `(confidence == null || confidence >= minConfidence)`
  ///
  /// In ALL other cases, returns `null` to fail-closed to human approval.
  Future<ApprovalDecision?> evaluate({
    required ApprovalRequest request,
    required String mode,
    required String cwd,
    String? agentHomeDir,
    required AutoApprovalScopeSnapshot snapshot,
    required RuntimeDecisionEvaluationPort? decisionPort,
    CancellationToken? cancelToken,
    AutoApprovalAuditCallback? onEvaluated,
    AutoApprovalGrantedCallback? onAutoApproved,
  }) async {
    // 1. Mode gate: only intercept when runtime mode is 'decision'.
    if (mode != 'decision') {
      return null;
    }

    final config = snapshot.config;
    final redactor = snapshot.redactor;
    final rawSyscall = request.syscallName.trim();

    void emitAudit({
      required String decision,
      required String reason,
      double? probability,
      double? confidence,
      String? resolvedModel,
    }) {
      if (onEvaluated == null) {
        return;
      }
      final payload = <String, dynamic>{
        'requestId': redactor.redactString(request.requestId),
        'sessionId': redactor.redactString(request.sessionId),
        'pid': request.pid,
        'syscallName': redactor.redactString(rawSyscall),
        'decision': decision,
        'reason': reason,
        'probability': probability,
        'confidence': confidence,
        'resolvedModel':
            resolvedModel != null ? redactor.redactString(resolvedModel) : null,
        'threshold': config.safetyThreshold,
      };
      onEvaluated(redactor.redactJson(payload) as Map<String, dynamic>);
    }

    // 2. Cancellation gate.
    if (cancelToken?.isCancelled ?? false) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'CANCELLED',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }

    // 3. Decision port availability gate.
    if (decisionPort == null) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'DECISION_SERVICE_UNMOUNTED',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }
    if (!snapshot.decisionAvailable) {
      emitAudit(
        decision: 'fallback_human',
        reason: snapshot.unavailableReason ?? 'DECISION_MODEL_UNAVAILABLE',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }

    // 4. Fixed exclusions and non-evaluable scope gate.
    final exclusionReason = _checkExclusionReason(
      request: request,
      syscallName: rawSyscall,
      config: config,
    );
    if (exclusionReason != null) {
      emitAudit(
        decision: 'fallback_human',
        reason: exclusionReason,
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }

    // 5. Build SecretRedactor-sanitized stateText (argsSummary capped at 2000 chars).
    final stateText = buildRedactedStateText(
      request: request,
      syscallName: rawSyscall,
      redactor: redactor,
    );

    final query = RuntimeDecisionPredicateQuery(
      callerTag: kCallerTag,
      cwd: cwd,
      agentHomeDir: agentHomeDir,
      stateText: stateText,
      questionId: kQuestionId,
      instructions: kInstructions,
      trueDescription: kTrueDescription,
      falseDescription: kFalseDescription,
      timeout: Duration(milliseconds: config.timeoutMs),
      cancelToken: cancelToken,
    );

    // 6. Execute Decision evaluation with defensive timeout, cancellation, and error isolation.
    final evalResult = await _invokeDecisionPortFailClosed(
      decisionPort: decisionPort,
      query: query,
      timeout: Duration(milliseconds: config.timeoutMs),
      cancelToken: cancelToken,
    );

    if (evalResult.cancelled) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'CANCELLED',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }
    if (evalResult.timedOut) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'EVALUATION_TIMEOUT',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }
    if (evalResult.failed) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'EVALUATION_ERROR',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }

    final outcome = evalResult.outcome;
    if (outcome == null) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'EVALUATION_NULL',
        resolvedModel: snapshot.decisionModel,
      );
      return null;
    }

    final probability = outcome.probability;
    final confidence = outcome.confidence;
    if (!probability.isFinite || (confidence != null && !confidence.isFinite)) {
      emitAudit(
        decision: 'fallback_human',
        reason: 'INVALID_DECISION_OUTCOME',
        resolvedModel: outcome.resolvedModel,
      );
      return null;
    }

    final meetsProbability = probability >= config.safetyThreshold;
    final meetsConfidence = confidence == null || confidence >= minConfidence;

    if (meetsProbability && meetsConfidence) {
      emitAudit(
        decision: 'allow_once',
        reason: 'HIGH_CONFIDENCE_SAFE',
        probability: probability,
        confidence: confidence,
        resolvedModel: outcome.resolvedModel,
      );
      if (onAutoApproved != null) {
        final notifPayload = <String, dynamic>{
          'requestId': redactor.redactString(request.requestId),
          'sessionId': redactor.redactString(request.sessionId),
          'pid': request.pid,
          'syscallName': redactor.redactString(rawSyscall),
          'title': redactor.redactString(request.title),
          'kind': redactor.redactString(request.kind),
          'decision': ApprovalOption.allowOnce.wireValue,
          'reason': 'HIGH_CONFIDENCE_SAFE',
          'probability': probability,
          'confidence': confidence,
          'resolvedModel': redactor.redactString(outcome.resolvedModel),
          'threshold': config.safetyThreshold,
          'label': kAutoApprovedLabel,
        };
        onAutoApproved(
          redactor.redactJson(notifPayload) as Map<String, dynamic>,
        );
      }
      // Strictly allowOnce; NEVER allowAlways (must not pollute Ring 0 cache).
      return const ApprovalDecision.allowOnce();
    }

    final fallbackReason = !meetsProbability
        ? 'BELOW_SAFETY_THRESHOLD'
        : 'BELOW_CONFIDENCE_THRESHOLD';
    emitAudit(
      decision: 'fallback_human',
      reason: fallbackReason,
      probability: probability,
      confidence: confidence,
      resolvedModel: outcome.resolvedModel,
    );
    return null;
  }

  /// Builds a redacted, length-bounded text representation of [request]
  /// passed as `stateText` to [RuntimeDecisionEvaluationPort].
  static String buildRedactedStateText({
    required ApprovalRequest request,
    required String syscallName,
    required SecretRedactor redactor,
  }) {
    final safeSyscall = redactor.redactString(syscallName);
    final safeKind = redactor.redactString(request.kind.trim());
    final safeTitle = redactor.redactString(request.title.trim());

    final redactedArgs = redactor.redactJson(request.argsSummary);
    String encodedArgs;
    try {
      encodedArgs = jsonEncode(redactedArgs);
    } catch (_) {
      encodedArgs = redactedArgs.toString();
    }
    encodedArgs = redactor.redactString(encodedArgs);
    if (encodedArgs.length > maxArgsSummaryChars) {
      const suffix = '...(truncated)';
      final keep = maxArgsSummaryChars - suffix.length;
      encodedArgs = '${encodedArgs.substring(0, keep)}$suffix';
    }

    final buffer = StringBuffer()
      ..writeln('syscallName: $safeSyscall')
      ..writeln('kind: $safeKind')
      ..writeln('title: $safeTitle')
      ..writeln('argsSummary: $encodedArgs');

    final agentReason = request.agentReason?.trim();
    if (agentReason != null && agentReason.isNotEmpty) {
      buffer.writeln('agentReason: ${redactor.redactString(agentReason)}');
    }

    return buffer.toString().trimRight();
  }

  String? _checkExclusionReason({
    required ApprovalRequest request,
    required String syscallName,
    required AutoApprovalStaticConfig config,
  }) {
    if (syscallName.isEmpty || !_syscallNamePattern.hasMatch(syscallName)) {
      return 'UNKNOWN_SYSCALL_FORMAT';
    }
    if (kBaselineHumanOnlySyscalls.contains(syscallName) ||
        config.alwaysRequireHumanSyscalls.contains(syscallName)) {
      return 'ALWAYS_REQUIRE_HUMAN_SYSCALL';
    }
    if (request.kind.trim().toLowerCase() == 'delete') {
      return 'DESTRUCTIVE_KIND_DELETE';
    }
    if (syscallName == 'sys_request_approval') {
      final wrapped = _extractWrappedSyscall(request);
      if (wrapped != null) {
        if (wrapped.isEmpty || !_syscallNamePattern.hasMatch(wrapped)) {
          return 'UNKNOWN_WRAPPED_SYSCALL_FORMAT';
        }
        if (kBaselineHumanOnlySyscalls.contains(wrapped) ||
            config.alwaysRequireHumanSyscalls.contains(wrapped)) {
          return 'ALWAYS_REQUIRE_HUMAN_WRAPPED_SYSCALL';
        }
      }
    }
    return null;
  }

  String? _extractWrappedSyscall(ApprovalRequest request) {
    for (final key in _wrappedSyscallKeys) {
      final value = request.argsSummary[key];
      if (value is String) {
        return value.trim();
      }
    }
    final metadata = request.metadata;
    if (metadata != null) {
      for (final key in _wrappedSyscallKeys) {
        final value = metadata[key];
        if (value is String) {
          return value.trim();
        }
      }
    }
    return null;
  }

  Future<_PortInvokeResult> _invokeDecisionPortFailClosed({
    required RuntimeDecisionEvaluationPort decisionPort,
    required RuntimeDecisionPredicateQuery query,
    required Duration timeout,
    required CancellationToken? cancelToken,
  }) async {
    final completer = Completer<_PortInvokeResult>();

    void completeOnce(_PortInvokeResult result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    }

    final timer = Timer(timeout, () {
      completeOnce(const _PortInvokeResult.timedOut());
    });

    if (cancelToken != null) {
      unawaited(
        cancelToken.onCancel.then((_) {
          completeOnce(const _PortInvokeResult.cancelled());
        }),
      );
    }

    try {
      final future = decisionPort.evaluatePredicateOrNull(query);
      unawaited(
        future.then(
          (outcome) {
            if (cancelToken?.isCancelled ?? false) {
              completeOnce(const _PortInvokeResult.cancelled());
            } else {
              completeOnce(_PortInvokeResult.value(outcome));
            }
          },
          onError: (Object _, StackTrace _) {
            completeOnce(const _PortInvokeResult.failed());
          },
        ),
      );
    } on Object {
      completeOnce(const _PortInvokeResult.failed());
    }

    try {
      return await completer.future;
    } finally {
      timer.cancel();
    }
  }
}

final class _PortInvokeResult {
  const _PortInvokeResult._({
    this.outcome,
    this.cancelled = false,
    this.timedOut = false,
    this.failed = false,
  });

  const _PortInvokeResult.value(RuntimeDecisionPredicateOutcome? outcome)
      : this._(outcome: outcome);

  const _PortInvokeResult.cancelled() : this._(cancelled: true);

  const _PortInvokeResult.timedOut() : this._(timedOut: true);

  const _PortInvokeResult.failed() : this._(failed: true);

  final RuntimeDecisionPredicateOutcome? outcome;
  final bool cancelled;
  final bool timedOut;
  final bool failed;
}
