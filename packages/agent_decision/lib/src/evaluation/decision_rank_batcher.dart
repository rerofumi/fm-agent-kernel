import 'dart:math' as math;

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../resolvers/decision_target_resolver.dart';

/// Parsed ranking criterion (`predicate` or `score`) for `decision.rank` ([D-3007]).
final class DecisionRankCriterion {
  const DecisionRankCriterion({
    required this.type,
    required this.instructions,
    this.trueDescription,
    this.falseDescription,
    this.levels = const <DecisionScoreLevel>[],
  });

  final String type; // 'predicate' | 'score'
  final String instructions;
  final String? trueDescription;
  final String? falseDescription;
  final List<DecisionScoreLevel> levels;

  DecisionQuestion buildQuestion({
    required String questionId,
    String? candidateIdForTextBatch,
  }) {
    final effectiveInstructions = candidateIdForTextBatch != null
        ? 'Evaluate candidate "$candidateIdForTextBatch" in state.candidates["$candidateIdForTextBatch"]. $instructions'
        : instructions;
    if (type == 'score') {
      return DecisionScoreQuestion(
        id: questionId,
        instructions: effectiveInstructions,
        levels: levels,
      );
    }
    return DecisionPredicateQuestion(
      id: questionId,
      instructions: effectiveInstructions,
      trueDescription: trueDescription,
      falseDescription: falseDescription,
    );
  }
}

/// Aggregated result of [DecisionRankBatcher.execute] preserving [accumulatedUsage]
/// even on Fail-Closed partial batch failure ([D-3007], [D-3009]).
final class DecisionRankBatchOutcome {
  const DecisionRankBatchOutcome.success({
    required this.results,
    required this.evaluatedCount,
    required this.accumulatedUsage,
    required this.httpRequests,
  })  : ok = true,
        error = null;

  const DecisionRankBatchOutcome.failure(
    SyscallError this.error, {
    required this.accumulatedUsage,
    required this.httpRequests,
  })  : ok = false,
        results = const <Map<String, dynamic>>[],
        evaluatedCount = 0;

  final bool ok;
  final SyscallError? error;
  final List<Map<String, dynamic>> results;
  final int evaluatedCount;
  final DecisionUsage accumulatedUsage;
  final int httpRequests;
}

/// Packs candidates into bounded Decisions HTTP batches, executes Fail-Closed,
/// normalizes scores to `[0.0, 1.0]`, and applies deterministic tie-breaking ([D-3007] §2.3).
final class DecisionRankBatcher {
  const DecisionRankBatcher._();

  static const int maxCandidatesPerTextBatch = 16;
  static const int maxTextBytesPerBatch = 48 * 1024; // 48 KiB
  static const double _tieEpsilon = 1e-12;

  /// Evaluates [candidates] in bounded batches and returns deterministic top-K
  /// ranked metadata entries (ZERO raw text / excerpts / free-form model text).
  static Future<DecisionRankBatchOutcome> execute({
    required DecisionDriver driver,
    required ModelIdentifier model,
    required DecisionModelConfig decisionConfig,
    required int effectiveMaxQuestionsPerCall,
    required List<ResolvedRankCandidate> candidates,
    required DecisionRankCriterion criterion,
    required int topK,
    required double minScore,
    ExecutionPriority priority = ExecutionPriority.normal,
    CancellationToken? cancelToken,
    SyscallError? Function(DecisionUsage accumulatedUsage)?
        beforeChunkQuotaCheck,
  }) async {
    if (candidates.isEmpty) {
      return const DecisionRankBatchOutcome.success(
        results: <Map<String, dynamic>>[],
        evaluatedCount: 0,
        accumulatedUsage: DecisionUsage.zero,
        httpRequests: 0,
      );
    }

    var accumulatedUsage = DecisionUsage.zero;
    var totalHttpRequests = 0;
    final scored = <_ScoredCandidate>[];

    final isImageMode = candidates.first.isImage;
    if (isImageMode) {
      for (final candidate in candidates) {
        if (cancelToken?.isCancelled ?? false) {
          return DecisionRankBatchOutcome.failure(
            const SyscallError(
              code: SyscallErrorCode.ecancelled,
              reason: 'CANCELLED',
              message: 'Decision rank cancelled before image evaluation.',
              recoverable: true,
            ),
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }
        final quotaErr = beforeChunkQuotaCheck?.call(accumulatedUsage);
        if (quotaErr != null) {
          return DecisionRankBatchOutcome.failure(
            quotaErr,
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }

        final q = criterion.buildQuestion(questionId: 'c0');
        final execRes = await driver.evaluate(
          DecisionRequest(
            model: model,
            images: <DecisionImageInput>[candidate.imageInput!],
            questions: <DecisionQuestion>[q],
            decisionConfig: decisionConfig,
            priority: priority,
            cancelToken: cancelToken,
            beforeChunkQuotaCheck: beforeChunkQuotaCheck == null
                ? null
                : (chunkUsage) =>
                    beforeChunkQuotaCheck(accumulatedUsage + chunkUsage),
          ),
        );
        accumulatedUsage = accumulatedUsage + execRes.accumulatedUsage;
        totalHttpRequests += execRes.httpRequests;

        if (!execRes.ok || execRes.response == null) {
          return DecisionRankBatchOutcome.failure(
            execRes.error!,
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }

        final answer = execRes.response!.answers['c0'];
        if (answer == null) {
          return DecisionRankBatchOutcome.failure(
            const SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'MISSING_DECISION_ANSWER',
              message: 'Decision driver omitted answer for ranked candidate.',
              recoverable: false,
            ),
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }
        scored.add(_toScoredCandidate(candidate, answer));
      }
    } else {
      final batches = packTextBatches(
        candidates,
        maxQuestionsPerBatch: math.min(
          maxCandidatesPerTextBatch,
          math.max(1, effectiveMaxQuestionsPerCall),
        ),
      );

      for (final batch in batches) {
        if (cancelToken?.isCancelled ?? false) {
          return DecisionRankBatchOutcome.failure(
            const SyscallError(
              code: SyscallErrorCode.ecancelled,
              reason: 'CANCELLED',
              message: 'Decision rank cancelled before batch dispatch.',
              recoverable: true,
            ),
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }
        final quotaErr = beforeChunkQuotaCheck?.call(accumulatedUsage);
        if (quotaErr != null) {
          return DecisionRankBatchOutcome.failure(
            quotaErr,
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }

        final candidatesJson = <String, dynamic>{};
        final questions = <DecisionQuestion>[];
        for (var i = 0; i < batch.length; i++) {
          final cid = 'c$i';
          candidatesJson[cid] = <String, dynamic>{
            'id': cid,
            'content': batch[i].textContent ?? '',
          };
          questions.add(
            criterion.buildQuestion(
              questionId: cid,
              candidateIdForTextBatch: cid,
            ),
          );
        }

        final execRes = await driver.evaluate(
          DecisionRequest(
            model: model,
            stateJson: <String, dynamic>{'candidates': candidatesJson},
            questions: questions,
            decisionConfig: decisionConfig,
            priority: priority,
            cancelToken: cancelToken,
            beforeChunkQuotaCheck: beforeChunkQuotaCheck == null
                ? null
                : (chunkUsage) =>
                    beforeChunkQuotaCheck(accumulatedUsage + chunkUsage),
          ),
        );
        accumulatedUsage = accumulatedUsage + execRes.accumulatedUsage;
        totalHttpRequests += execRes.httpRequests;

        if (!execRes.ok || execRes.response == null) {
          // Fail-Closed: never return partial ranking on batch failure.
          return DecisionRankBatchOutcome.failure(
            execRes.error!,
            accumulatedUsage: accumulatedUsage,
            httpRequests: totalHttpRequests,
          );
        }

        for (var i = 0; i < batch.length; i++) {
          final cid = 'c$i';
          final answer = execRes.response!.answers[cid];
          if (answer == null) {
            return DecisionRankBatchOutcome.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'MISSING_DECISION_ANSWER',
                message: 'Decision driver omitted answer for candidate "$cid".',
                recoverable: false,
              ),
              accumulatedUsage: accumulatedUsage,
              httpRequests: totalHttpRequests,
            );
          }
          scored.add(_toScoredCandidate(batch[i], answer));
        }
      }
    }

    // Filter by minScore and apply deterministic sort + tie-breaking ([D-3007] §2.3(2)).
    final filtered = scored
        .where((s) => s.score >= minScore)
        .toList(growable: false)
      ..sort(_compareScored);

    final limited = filtered.take(topK).toList(growable: false);
    final results = <Map<String, dynamic>>[];
    for (var i = 0; i < limited.length; i++) {
      final item = limited[i];
      results.add(<String, dynamic>{
        'rank': i + 1,
        ...item.candidate.resultMetadata,
        'score': item.score,
        if (item.rawScore != null) 'rawScore': item.rawScore,
        if (item.confidence != null) 'confidence': item.confidence,
      });
    }

    return DecisionRankBatchOutcome.success(
      results: results,
      evaluatedCount: candidates.length,
      accumulatedUsage: accumulatedUsage,
      httpRequests: totalHttpRequests,
    );
  }

  /// Deterministically packs text candidates into batches of at most
  /// [maxQuestionsPerBatch] candidates and <= 48 KiB total UTF-8 bytes
  /// (single candidates > 48 KiB up to 128 KiB get their own 1-candidate batch).
  static List<List<ResolvedRankCandidate>> packTextBatches(
    List<ResolvedRankCandidate> candidates, {
    required int maxQuestionsPerBatch,
  }) {
    final batches = <List<ResolvedRankCandidate>>[];
    var current = <ResolvedRankCandidate>[];
    var currentBytes = 0;

    for (final candidate in candidates) {
      final bytes = candidate.textByteLength;
      if (current.isNotEmpty &&
          (current.length >= maxQuestionsPerBatch ||
              currentBytes + bytes > maxTextBytesPerBatch)) {
        batches.add(current);
        current = <ResolvedRankCandidate>[];
        currentBytes = 0;
      }
      current.add(candidate);
      currentBytes += bytes;
      if (currentBytes > maxTextBytesPerBatch) {
        // Oversized single candidate (> 48 KiB <= 128 KiB) runs alone.
        batches.add(current);
        current = <ResolvedRankCandidate>[];
        currentBytes = 0;
      }
    }
    if (current.isNotEmpty) {
      batches.add(current);
    }
    return batches;
  }

  static _ScoredCandidate _toScoredCandidate(
    ResolvedRankCandidate candidate,
    DecisionAnswer answer,
  ) {
    return switch (answer) {
      DecisionPredicateAnswer() => _ScoredCandidate(
          candidate: candidate,
          score: answer.probability,
          confidence: answer.confidence,
        ),
      DecisionScoreAnswer() => _ScoredCandidate(
          candidate: candidate,
          score: answer.normalizedScore,
          rawScore: answer.score,
          confidence: answer.confidence,
        ),
      DecisionChoiceAnswer() => _ScoredCandidate(
          candidate: candidate,
          score: 0.0,
          confidence: answer.confidence,
        ),
    };
  }

  static int _compareScored(_ScoredCandidate a, _ScoredCandidate b) {
    final diff = b.score - a.score;
    if (diff.abs() >= _tieEpsilon) {
      return diff > 0 ? 1 : -1;
    }
    final keyCmp = a.candidate.sortKey.compareTo(b.candidate.sortKey);
    if (keyCmp != 0) {
      return keyCmp;
    }
    final lineA = a.candidate.startLine ?? 0;
    final lineB = b.candidate.startLine ?? 0;
    if (lineA != lineB) {
      return lineA.compareTo(lineB);
    }
    return a.candidate.inputIndex.compareTo(b.candidate.inputIndex);
  }
}

final class _ScoredCandidate {
  const _ScoredCandidate({
    required this.candidate,
    required this.score,
    this.rawScore,
    this.confidence,
  });

  final ResolvedRankCandidate candidate;
  final double score;
  final double? rawScore;
  final double? confidence;
}
