import 'package:agent_kernel/agent_kernel.dart';

/// Bounded internal binary-predicate evaluation request issued by Ring 1
/// orchestrators (`Conference`, `Growth`) via `ServiceHostRuntime` ([D-3012]).
final class RuntimeDecisionPredicateQuery {
  const RuntimeDecisionPredicateQuery({
    required this.callerTag,
    required this.cwd,
    this.agentHomeDir,
    required this.stateText,
    required this.questionId,
    required this.instructions,
    this.trueDescription,
    this.falseDescription,
    this.priority = ExecutionPriority.normal,
    this.timeout = const Duration(seconds: 4),
    this.cancelToken,
  });

  /// Diagnostic origin identifier (e.g. `'conference.round_robin_intent'`, `'growth.retrospective_triage'`).
  final String callerTag;
  final String cwd;
  final String? agentHomeDir;
  final String stateText;
  final String questionId;
  final String instructions;
  final String? trueDescription;
  final String? falseDescription;
  final ExecutionPriority priority;
  final Duration timeout;
  final CancellationToken? cancelToken;
}

/// Normalized result of an internal binary-predicate gate evaluation ([D-3012]).
final class RuntimeDecisionPredicateOutcome {
  const RuntimeDecisionPredicateOutcome({
    required this.probability,
    this.confidence,
    required this.resolvedModel,
    required this.promptTokens,
  });

  final double probability;
  final double? confidence;
  final String resolvedModel;
  final int promptTokens;
}

/// Optional decoupled internal Decision evaluation port exposed on [ServiceHostRuntime] ([D-3012]).
abstract interface class RuntimeDecisionEvaluationPort {
  /// Synchronously checks local `.agent_os/models.json` and env credentials
  /// (strictly 0 HTTP calls) for `(cwd, agentHomeDir)`.
  bool isAvailableForScope({
    required String cwd,
    String? agentHomeDir,
  });

  /// Evaluates [query] through `DecisionDriver` with `ProviderExecutionQueue`
  /// lease arbitration, `SecretRedactor` registration, and [query.timeout].
  ///
  /// Fail-Open contract: returns `null` (and NEVER throws) whenever unmounted,
  /// disposed, unconfigured, missing credentials, cancelled, timed out, or on
  /// any HTTP/transport/parse failure.
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  );
}
