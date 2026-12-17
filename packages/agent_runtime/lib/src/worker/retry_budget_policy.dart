import 'package:agent_kernel/agent_kernel.dart';

/// Outcome of evaluating remaining logical-task and parent retry budgets ([D-315], [D-907], [D-1919]).
class RetryBudgetDecision {
  const RetryBudgetDecision.allow({
    this.remainingTokens,
    this.remainingUncachedTokens,
    this.remainingCostMicroUsd,
  })  : canRetry = true,
        denyReason = null,
        denyErrorCode = null,
        denySummarySuffix = null,
        denyExitCode = 0;

  const RetryBudgetDecision.deny({
    required String reason,
    required String errorCode,
    required String summarySuffix,
    int exitCode = 77,
  })  : canRetry = false,
        remainingTokens = null,
        remainingUncachedTokens = null,
        remainingCostMicroUsd = null,
        denyReason = reason,
        denyErrorCode = errorCode,
        denySummarySuffix = summarySuffix,
        denyExitCode = exitCode;

  final bool canRetry;
  final int? remainingTokens;
  final int? remainingUncachedTokens;
  final int? remainingCostMicroUsd;
  final String? denyReason;
  final String? denyErrorCode;
  final String? denySummarySuffix;
  final int denyExitCode;
}

/// Pure policy encapsulating Supervisor retry-eligibility, remaining budget
/// conservation, and post-inference quota checks ([D-214], [D-315], [D-907], [D-1919]).
final class RetryBudgetPolicy {
  const RetryBudgetPolicy._();

  static const Set<String> _nonRetryableReasons = <String>{
    'KILLED_BY_SIGNAL',
    'CANCELLED',
    'PARENT_TURN_ENDED',
    'HOST_DISPOSED',
    'TOKEN_QUOTA_EXCEEDED',
    'UNCACHED_TOKEN_QUOTA_EXCEEDED',
    'COST_QUOTA_EXCEEDED',
    'RETRY_BUDGET_EXHAUSTED',
  };

  /// Returns `true` when [reason] represents a terminal/non-retryable failure.
  static bool isNonRetryableFailure({
    required String reason,
    String? errorCode,
  }) =>
      _nonRetryableReasons.contains(reason);

  /// Evaluates whether sufficient task-level and parent-level token, uncached-prompt,
  /// and cost budgets remain to authorize another Supervisor retry attempt.
  static RetryBudgetDecision evaluateRetryBudget({
    required int? initialTaskMaxTokens,
    required int cumulativeConsumedTokens,
    required int? initialTaskMaxUncachedPromptTokens,
    required int cumulativeConsumedUncachedPromptTokens,
    required int? initialTaskMaxCostMicroUsd,
    required int cumulativeConsumedCostMicroUsd,
    required ProcessControlBlock parent,
  }) {
    final int? remainingTokens = initialTaskMaxTokens != null
        ? (initialTaskMaxTokens - cumulativeConsumedTokens)
        : null;
    final int? remainingUncachedTokens =
        initialTaskMaxUncachedPromptTokens != null
            ? (initialTaskMaxUncachedPromptTokens -
                cumulativeConsumedUncachedPromptTokens)
            : null;
    final int? remainingCost = initialTaskMaxCostMicroUsd != null
        ? (initialTaskMaxCostMicroUsd - cumulativeConsumedCostMicroUsd)
        : null;

    if (remainingTokens != null &&
        remainingTokens < SupervisionPolicy.minRetryTokenReserve) {
      return RetryBudgetDecision.deny(
        reason: 'RETRY_BUDGET_EXHAUSTED',
        errorCode: SyscallErrorCode.edquot.codeName,
        summarySuffix:
            '[Supervisor stopped: remaining token budget ($remainingTokens) < ${SupervisionPolicy.minRetryTokenReserve}]',
      );
    }
    if (remainingUncachedTokens != null && remainingUncachedTokens <= 0) {
      return RetryBudgetDecision.deny(
        reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        errorCode: SyscallErrorCode.edquot.codeName,
        summarySuffix:
            '[Supervisor stopped: remaining uncached prompt token budget exhausted ($remainingUncachedTokens)]',
      );
    }
    if (remainingCost != null &&
        (remainingCost < 0 ||
            (initialTaskMaxCostMicroUsd! > 0 && remainingCost == 0))) {
      return RetryBudgetDecision.deny(
        reason: 'COST_QUOTA_EXCEEDED',
        errorCode: SyscallErrorCode.edquot.codeName,
        summarySuffix:
            '[Supervisor stopped: remaining cost budget exhausted ($remainingCost micro-USD)]',
      );
    }

    final parentAvailTokens = parent.quotaUsage.availableTokens(parent.quota);
    if (parentAvailTokens != null &&
        parentAvailTokens < SupervisionPolicy.minRetryTokenReserve) {
      return RetryBudgetDecision.deny(
        reason: 'RETRY_BUDGET_EXHAUSTED',
        errorCode: SyscallErrorCode.edquot.codeName,
        summarySuffix:
            '[Supervisor stopped: parent available tokens ($parentAvailTokens) < ${SupervisionPolicy.minRetryTokenReserve}]',
      );
    }
    final parentAvailUncached =
        parent.quotaUsage.availableUncachedPromptTokens(parent.quota);
    if (parentAvailUncached != null && parentAvailUncached <= 0) {
      return RetryBudgetDecision.deny(
        reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        errorCode: SyscallErrorCode.edquot.codeName,
        summarySuffix:
            '[Supervisor stopped: parent available uncached prompt token budget exhausted ($parentAvailUncached)]',
      );
    }
    final parentAvailCost =
        parent.quotaUsage.availableCostMicroUsd(parent.quota);
    if (parentAvailCost != null &&
        parentAvailCost <= 0 &&
        (parent.quota.maxCostMicroUsd ?? 0) > 0) {
      return RetryBudgetDecision.deny(
        reason: 'COST_QUOTA_EXCEEDED',
        errorCode: SyscallErrorCode.edquot.codeName,
        summarySuffix:
            '[Supervisor stopped: parent available cost budget exhausted]',
      );
    }

    return RetryBudgetDecision.allow(
      remainingTokens: remainingTokens,
      remainingUncachedTokens: remainingUncachedTokens,
      remainingCostMicroUsd: remainingCost,
    );
  }

  /// Checks post-inference token/uncached-token/cost quotas before executing child tool calls ([D-214] §5.3(3)).
  static SyscallError? checkPostUsageQuota(ProcessControlBlock pcb) {
    final quota = pcb.quota;
    final usage = pcb.quotaUsage;
    if (quota.maxTotalTokens != null &&
        usage.totalTokensUsed >= quota.maxTotalTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'TOKEN_QUOTA_EXCEEDED',
        message:
            'Child token quota reached after inference (${usage.totalTokensUsed}/${quota.maxTotalTokens}).',
        recoverable: false,
        details: <String, dynamic>{
          'totalTokensUsed': usage.totalTokensUsed,
          'maxTotalTokens': quota.maxTotalTokens,
        },
      );
    }
    if (quota.maxUncachedPromptTokens != null &&
        usage.uncachedPromptTokensUsed >= quota.maxUncachedPromptTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        message:
            'Child uncached prompt token quota reached after inference (${usage.uncachedPromptTokensUsed}/${quota.maxUncachedPromptTokens}).',
        recoverable: false,
        details: <String, dynamic>{
          'uncachedPromptTokensUsed': usage.uncachedPromptTokensUsed,
          'maxUncachedPromptTokens': quota.maxUncachedPromptTokens,
        },
      );
    }
    if (quota.maxCostMicroUsd != null &&
        usage.costMicroUsdUsed >= quota.maxCostMicroUsd!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'COST_QUOTA_EXCEEDED',
        message:
            'Child cost quota reached after inference (${usage.costMicroUsdUsed}/${quota.maxCostMicroUsd} micro-USD).',
        recoverable: false,
        details: <String, dynamic>{
          'costMicroUsdUsed': usage.costMicroUsdUsed,
          'maxCostMicroUsd': quota.maxCostMicroUsd,
        },
      );
    }
    return null;
  }
}
