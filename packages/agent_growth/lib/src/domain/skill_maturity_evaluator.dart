import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';

/// Pure maturity promotion evaluator for `tentative -> verified` ([D-811], [D-1320]).
final class SkillMaturityEvaluator {
  const SkillMaturityEvaluator._();

  /// Minimum cumulative successful activations required for automatic promotion.
  static const int minSuccessCount = 3;

  /// Minimum success rate (`successCount / max(activatedCount, successCount + reworkCount)`) required.
  static const double minSuccessRate = 0.75;

  /// Returns `true` iff a `tentative` skill qualifies for automatic promotion to `verified` ([D-811] §4.3).
  static bool shouldPromoteTentativeToVerified({
    required SkillMaturity currentMaturity,
    required SkillTelemetryStats stats,
  }) {
    if (currentMaturity != SkillMaturity.tentative) {
      return false;
    }
    if (stats.successCount < minSuccessCount) {
      return false;
    }
    final total = math.max(
      stats.activatedCount,
      stats.successCount + stats.reworkCount,
    );
    if (total <= 0) {
      return false;
    }
    final successRate = stats.successCount / total;
    return successRate >= minSuccessRate;
  }
}
