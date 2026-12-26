import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ServiceCommandBindingContext,
        ServiceCommandEffect,
        ServiceCommandSpec,
        ServiceExposureTier,
        SyscallExposurePolicy;

import '../decision_availability_resolver.dart';
import '../evaluation/decision_rank_batcher.dart';
import '../resolvers/decision_target_resolver.dart';

/// Shared fallback hint appended to Decision availability / runtime errors ([D-3006] §1.3).
const String kDecisionSoftFallbackHint =
    'Decision model evaluation is temporarily unavailable. Fall back to standard read-only tools (sys_grep, sys_glob, sys_read_lines, sys_jj_diff) to continue your task without retrying decision repeatedly.';

/// Soft-fallback transient error reasons that must remain `recoverable: true` ([D-3006] §1.3).
const Set<String> kDecisionTransientErrorReasons = <String>{
  'PROVIDER_UNREACHABLE',
  'PROVIDER_TIMEOUT',
  'DNS_LOOKUP_FAILED',
  'RATE_LIMITED',
  'PROVIDER_ERROR',
  'MODEL_NOT_FOUND',
  'STREAM_READ_ERROR',
};

/// Permanent error reasons that must remain `recoverable: false` with fallback hint ([D-3006] §1.3).
const Set<String> kDecisionPermanentErrorReasons = <String>{
  'UNSUPPORTED_DECISION_PROVIDER',
  'VISION_NOT_SUPPORTED',
  'MODEL_NOT_DECISION_CAPABLE',
  'DECISION_REFUSAL',
  'SSRF_BLOCKED_ADDRESS',
  'SSRF_BLOCKED_HOST',
  'SSRF_REDIRECT_BLOCKED',
  'DISALLOWED_URL_SCHEME',
  'DISALLOWED_URL_USERINFO',
  'MISSING_API_KEY',
  'MISSING_BASE_URL',
};

/// Normalizes [err] according to the `[D-3006]` §1.3 soft-fallback contract.
SyscallError normalizeDecisionRuntimeError(
  SyscallError err, {
  SecretRedactor? redactor,
}) {
  final safeMessage =
      redactor != null ? redactor.redactString(err.message) : err.message;
  final isTransient = kDecisionTransientErrorReasons.contains(err.reason) ||
      err.code == SyscallErrorCode.etimedout;
  if (isTransient) {
    return SyscallError(
      code: err.code,
      reason: err.reason,
      message: safeMessage,
      recoverable: true,
      hint: kDecisionSoftFallbackHint,
      details: err.details,
    );
  }
  final isPermanent = kDecisionPermanentErrorReasons.contains(err.reason) ||
      err.code == SyscallErrorCode.eacces ||
      err.code == SyscallErrorCode.eperm;
  if (isPermanent) {
    return SyscallError(
      code: err.code,
      reason: err.reason,
      message: safeMessage,
      recoverable: false,
      hint: err.hint ?? kDecisionSoftFallbackHint,
      details: err.details,
    );
  }
  return SyscallError(
    code: err.code,
    reason: err.reason,
    message: safeMessage,
    recoverable: err.recoverable,
    hint: err.hint ?? kDecisionSoftFallbackHint,
    details: err.details,
  );
}

/// Callback interface connecting command handlers to `DecisionSystemService`
/// runtime driver creation, stats recording, and EventBus publishing.
abstract interface class DecisionCommandRuntimeBridge {
  DateTime Function() get clock;
  Map<String, String>? get processEnvironment;

  DecisionAvailabilitySnapshot inspectForSession(
    ServiceCommandBindingContext sessionContext,
  );

  DecisionDriver createDriverForSnapshot(
    DecisionAvailabilitySnapshot snapshot, {
    required ServiceCommandBindingContext sessionContext,
  });

  void recordCommandSuccess({
    required String source,
    required ModelIdentifier model,
    required int questionCount,
    int? candidateCount,
    required int httpRequests,
    required DecisionUsage usage,
    required int durationMs,
  });

  void recordCommandError({
    required String source,
    ModelIdentifier? model,
    required SyscallError error,
  });
}

/// Exposure policy shared by `evaluate` and `rank` ([D-3007] §2.1).
const SyscallExposurePolicy kDecisionCommandExposurePolicy =
    SyscallExposurePolicy(
  minStage: 1,
  allowedInBootstrapPhase: false,
  allowedInRing2: true,
  allowedInRing3: true,
  allowedInWebResearcher: false,
  allowedInConsultSession: true,
  allowedInGroupChat: true,
  opensPassGateOnMutation: false,
);

const Map<String, dynamic> _evaluateInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'target': <String, dynamic>{
      'type': 'object',
      'description':
          'Target reference to evaluate: vfs_file, vfs_files, io_spill, jj_diff, vfs_image, media, or inline.',
      'properties': <String, dynamic>{
        'kind': <String, dynamic>{
          'type': 'string',
          'enum': <String>[
            'vfs_file',
            'vfs_files',
            'io_spill',
            'jj_diff',
            'vfs_image',
            'media',
            'inline',
          ],
        },
        'path': <String, dynamic>{'type': 'string'},
        'paths': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string'},
        },
        'startLine': <String, dynamic>{'type': 'integer', 'minimum': 1},
        'endLine': <String, dynamic>{'type': 'integer', 'minimum': 1},
        'mediaId': <String, dynamic>{'type': 'string'},
        'text': <String, dynamic>{'type': 'string'},
        'data': <String, dynamic>{'type': 'object'},
      },
      'required': <String>['kind'],
      'additionalProperties': false,
    },
    'images': <String, dynamic>{
      'type': 'array',
      'maxItems': 4,
      'description':
          'Optional additional still-image references (vfs_image or media; combined max 4 images).',
      'items': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'kind': <String, dynamic>{
            'type': 'string',
            'enum': <String>['vfs_image', 'media'],
          },
          'path': <String, dynamic>{'type': 'string'},
          'mediaId': <String, dynamic>{'type': 'string'},
        },
        'required': <String>['kind'],
        'additionalProperties': false,
      },
    },
    'questions': <String, dynamic>{
      'type': 'array',
      'minItems': 1,
      'maxItems': 128,
      'description':
          'Rubric questions (predicate, choice, or score). Max 128 without images, max 64 with images.',
      'items': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'id': <String, dynamic>{'type': 'string'},
          'type': <String, dynamic>{
            'type': 'string',
            'enum': <String>['predicate', 'choice', 'score'],
          },
          'instructions': <String, dynamic>{'type': 'string'},
          'trueDescription': <String, dynamic>{'type': 'string'},
          'falseDescription': <String, dynamic>{'type': 'string'},
          'options': <String, dynamic>{'type': 'object'},
          'levels': <String, dynamic>{'type': 'array'},
        },
        'required': <String>['id', 'type', 'instructions'],
        'additionalProperties': false,
      },
    },
  },
  'required': <String>['target', 'questions'],
  'additionalProperties': false,
};

const Map<String, dynamic> _evaluateExample = <String, dynamic>{
  'target': <String, dynamic>{
    'kind': 'vfs_file',
    'path': '/workspace/README.md',
  },
  'questions': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'mentions_architecture',
      'type': 'predicate',
      'instructions': 'Does this file describe the system architecture?',
    },
  ],
};

const Map<String, dynamic> _rankInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'candidates': <String, dynamic>{
      'type': 'object',
      'description':
          'Candidate collection to rank: vfs_glob, vfs_files, io_spill_chunks, or images.',
      'properties': <String, dynamic>{
        'kind': <String, dynamic>{
          'type': 'string',
          'enum': <String>[
            'vfs_glob',
            'vfs_files',
            'io_spill_chunks',
            'images',
          ],
        },
        'pattern': <String, dynamic>{'type': 'string'},
        'subpath': <String, dynamic>{'type': 'string'},
        'maxCandidates': <String, dynamic>{
          'type': 'integer',
          'minimum': 1,
          'maximum': 64,
        },
        'paths': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string'},
        },
        'path': <String, dynamic>{'type': 'string'},
        'linesPerChunk': <String, dynamic>{
          'type': 'integer',
          'minimum': 20,
          'maximum': 1000,
        },
        'items': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{
            'type': 'object',
            'properties': <String, dynamic>{
              'kind': <String, dynamic>{
                'type': 'string',
                'enum': <String>['vfs_image', 'media'],
              },
              'path': <String, dynamic>{'type': 'string'},
              'mediaId': <String, dynamic>{'type': 'string'},
            },
            'required': <String>['kind'],
            'additionalProperties': false,
          },
        },
      },
      'required': <String>['kind'],
      'additionalProperties': false,
    },
    'criterion': <String, dynamic>{
      'type': 'object',
      'description': 'Scoring criterion applied to every candidate.',
      'properties': <String, dynamic>{
        'type': <String, dynamic>{
          'type': 'string',
          'enum': <String>['predicate', 'score'],
        },
        'instructions': <String, dynamic>{'type': 'string'},
        'trueDescription': <String, dynamic>{'type': 'string'},
        'falseDescription': <String, dynamic>{'type': 'string'},
        'levels': <String, dynamic>{'type': 'array'},
      },
      'required': <String>['instructions'],
      'additionalProperties': false,
    },
    'topK': <String, dynamic>{
      'type': 'integer',
      'minimum': 1,
      'maximum': 64,
    },
    'minScore': <String, dynamic>{
      'type': 'number',
      'minimum': 0.0,
      'maximum': 1.0,
    },
  },
  'required': <String>['candidates', 'criterion'],
  'additionalProperties': false,
};

const Map<String, dynamic> _rankExample = <String, dynamic>{
  'candidates': <String, dynamic>{
    'kind': 'vfs_glob',
    'pattern': 'packages/**/*.dart',
    'maxCandidates': 20,
  },
  'criterion': <String, dynamic>{
    'type': 'predicate',
    'instructions': 'Does this file implement model catalog filtering?',
  },
  'topK': 5,
};

/// Builds the 2 `discoverable` (`direct: 0`) [ServiceCommandSpec]s (`evaluate`, `rank`)
/// for `DecisionSystemService.manifest` ([D-3007], [D-3009]).
List<ServiceCommandSpec> buildDecisionCommandSpecs({
  required DecisionCommandRuntimeBridge bridge,
}) {
  return <ServiceCommandSpec>[
    ServiceCommandSpec(
      name: 'evaluate',
      description:
          'Evaluate one VFS file/files, own-session io_spill log, jj diff, PNG/JPEG/WebP image, session mediaId, or inline snippet against 1..128 structured rubric questions (predicate/choice/score) and return calibrated numeric probabilities/scores with zero raw content excerpts.',
      inputSchema: _evaluateInputSchema,
      example: _evaluateExample,
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: kDecisionCommandExposurePolicy,
      opensPassGateOnMutation: false,
      applyIoCap: false,
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final target = args['target'];
        final kind = target is Map ? target['kind'] : null;
        final qs = args['questions'];
        final count = qs is List ? qs.length : 0;
        return 'decision.evaluate(${kind ?? 'target'}, $count q)';
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      handler: (sessionContext, execContext) => _handleEvaluate(
        bridge: bridge,
        sessionContext: sessionContext,
        execContext: execContext,
      ),
    ),
    ServiceCommandSpec(
      name: 'rank',
      description:
          'Bulk-rank candidate VFS files/globs, own-session io_spill chunks, or still images against a predicate or rubric score criterion and return deterministic top-K ranked paths/ranges and calibrated scores with zero raw excerpts.',
      inputSchema: _rankInputSchema,
      example: _rankExample,
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: kDecisionCommandExposurePolicy,
      opensPassGateOnMutation: false,
      applyIoCap: false,
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final candidates = args['candidates'];
        final kind = candidates is Map ? candidates['kind'] : null;
        return 'decision.rank(${kind ?? 'candidates'})';
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      handler: (sessionContext, execContext) => _handleRank(
        bridge: bridge,
        sessionContext: sessionContext,
        execContext: execContext,
      ),
    ),
  ];
}

Future<SyscallResult<Map<String, dynamic>>> _handleEvaluate({
  required DecisionCommandRuntimeBridge bridge,
  required ServiceCommandBindingContext sessionContext,
  required SyscallExecutionContext execContext,
}) async {
  final boundaryErr = _checkExecutionBoundary(
    sessionContext: sessionContext,
    execContext: execContext,
  );
  if (boundaryErr != null) {
    return SyscallResult<Map<String, dynamic>>.failure(boundaryErr);
  }

  final args = execContext.args;
  final topKeyErr = _checkAllowedTopLevelKeys(
    args,
    const <String>{'target', 'images', 'questions'},
    commandName: 'evaluate',
  );
  if (topKeyErr != null) {
    return SyscallResult<Map<String, dynamic>>.failure(topKeyErr);
  }

  final rawTarget = args['target'];
  if (rawTarget is! Map) {
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_TARGET',
        message: 'evaluate requires a "target" object.',
        recoverable: false,
      ),
    );
  }
  final rawQuestions = args['questions'];
  if (rawQuestions is! List || rawQuestions.isEmpty) {
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'EMPTY_QUESTIONS',
        message: 'evaluate requires a non-empty "questions" array.',
        recoverable: false,
      ),
    );
  }
  final rawImages = args['images'];
  if (rawImages != null && rawImages is! List) {
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_IMAGES',
        message: 'evaluate "images" must be an array when provided.',
        recoverable: false,
      ),
    );
  }

  final parsedQuestionsRes = _parseQuestions(rawQuestions);
  if (!parsedQuestionsRes.ok || parsedQuestionsRes.value == null) {
    return SyscallResult<Map<String, dynamic>>.failure(
      parsedQuestionsRes.error!,
    );
  }
  final questions = parsedQuestionsRes.value!;

  final snapshot = bridge.inspectForSession(sessionContext);
  if (!snapshot.available ||
      snapshot.decisionConfig == null ||
      snapshot.model == null ||
      snapshot.provider == null) {
    final err = SyscallError(
      code: SyscallErrorCode.eprovider,
      reason: snapshot.unavailableReason ?? 'DECISION_UNAVAILABLE',
      message:
          'Decision model is not available in this scope (${snapshot.unavailableReason ?? 'not configured'}).',
      recoverable: false,
      hint: kDecisionSoftFallbackHint,
    );
    bridge.recordCommandError(
      source: 'evaluate',
      model: snapshot.model,
      error: err,
    );
    return SyscallResult<Map<String, dynamic>>.failure(err);
  }

  // Resolve target & images with full ACL/spill/media/EXIF checks BEFORE any HTTP call.
  final resolvedRes = await DecisionTargetResolver.resolveEvaluateInput(
    sessionContext: sessionContext,
    execContext: execContext,
    target: Map<String, dynamic>.from(rawTarget),
    rawImages: rawImages as List<dynamic>?,
    provider: snapshot.provider!,
  );
  if (!resolvedRes.ok || resolvedRes.value == null) {
    return SyscallResult<Map<String, dynamic>>.failure(resolvedRes.error!);
  }
  final resolvedInput = resolvedRes.value!;

  final maxQuestionsAllowed = resolvedInput.images.isNotEmpty ? 64 : 128;
  if (questions.length > maxQuestionsAllowed) {
    return SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'TOO_MANY_QUESTIONS',
        message:
            'Question count (${questions.length}) exceeds limit ($maxQuestionsAllowed${resolvedInput.images.isNotEmpty ? ' with images' : ''}).',
        recoverable: true,
        hint:
            'Reduce the number of questions per evaluate call to <= $maxQuestionsAllowed.',
      ),
    );
  }

  // Quota pre-check BEFORE HTTP dispatch ([D-3009]).
  final preQuotaErr = _checkQuotaWithAccumulated(
    execContext.pcb,
    DecisionUsage.zero,
    nowUtc: bridge.clock(),
  );
  if (preQuotaErr != null) {
    return SyscallResult<Map<String, dynamic>>.failure(preQuotaErr);
  }

  final startedAt = bridge.clock();
  final driver = bridge.createDriverForSnapshot(
    snapshot,
    sessionContext: sessionContext,
  );
  var accumulatedUsage = DecisionUsage.zero;

  try {
    final execRes = await driver.evaluate(
      DecisionRequest(
        model: snapshot.model!,
        stateText: resolvedInput.stateText,
        stateJson: resolvedInput.stateJson,
        images: resolvedInput.images,
        questions: questions,
        decisionConfig: snapshot.decisionConfig,
        priority: execContext.effectivePriority,
        cancelToken: execContext.context.cancelToken,
        beforeChunkQuotaCheck: (chunkUsage) => _checkQuotaWithAccumulated(
          execContext.pcb,
          chunkUsage,
          nowUtc: bridge.clock(),
        ),
      ),
    );
    accumulatedUsage = execRes.accumulatedUsage;

    if (!execRes.ok || execRes.response == null) {
      final normalizedErr = normalizeDecisionRuntimeError(
        execRes.error!,
        redactor: sessionContext.bootstrap.redactor,
      );
      bridge.recordCommandError(
        source: 'evaluate',
        model: snapshot.model,
        error: normalizedErr,
      );
      return SyscallResult<Map<String, dynamic>>.failure(normalizedErr);
    }

    final response = execRes.response!;
    final durationMs =
        bridge.clock().difference(startedAt).inMilliseconds.clamp(0, 1 << 30);
    bridge.recordCommandSuccess(
      source: 'evaluate',
      model: response.model,
      questionCount: questions.length,
      httpRequests: response.httpRequests,
      usage: response.usage,
      durationMs: durationMs,
    );

    // Semantic Data Diode response: strictly structured numbers/IDs, ZERO raw text excerpts ([D-3007]).
    final answersJson = <String, dynamic>{
      for (final q in questions)
        if (response.answers.containsKey(q.id))
          q.id: response.answers[q.id]!.toJson(),
    };

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'model': response.model.canonicalId,
      'target': resolvedInput.targetMetadata,
      'imageCount': resolvedInput.images.length,
      'questionCount': questions.length,
      'answers': answersJson,
      'usage': response.usage.toJson(httpRequests: response.httpRequests),
    });
  } finally {
    // [D-3009]: Record actual consumed tokens/cost once in finally;
    // NEVER update main conversation prompt-token estimation anchor.
    if (accumulatedUsage.hasAnyConsumption) {
      execContext.pcb.quotaUsage.recordUsage(
        tokens: accumulatedUsage.totalTokens,
        uncachedPromptTokens: accumulatedUsage.uncachedPromptTokens,
        costMicroUsd: accumulatedUsage.costMicroUsd,
      );
    }
    driver.close();
  }
}

Future<SyscallResult<Map<String, dynamic>>> _handleRank({
  required DecisionCommandRuntimeBridge bridge,
  required ServiceCommandBindingContext sessionContext,
  required SyscallExecutionContext execContext,
}) async {
  final boundaryErr = _checkExecutionBoundary(
    sessionContext: sessionContext,
    execContext: execContext,
  );
  if (boundaryErr != null) {
    return SyscallResult<Map<String, dynamic>>.failure(boundaryErr);
  }

  final args = execContext.args;
  final topKeyErr = _checkAllowedTopLevelKeys(
    args,
    const <String>{'candidates', 'criterion', 'topK', 'minScore'},
    commandName: 'rank',
  );
  if (topKeyErr != null) {
    return SyscallResult<Map<String, dynamic>>.failure(topKeyErr);
  }

  final rawCandidates = args['candidates'];
  if (rawCandidates is! Map) {
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CANDIDATES',
        message: 'rank requires a "candidates" object.',
        recoverable: false,
      ),
    );
  }

  final rawCriterion = args['criterion'];
  if (rawCriterion is! Map) {
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CRITERION',
        message: 'rank requires a "criterion" object.',
        recoverable: false,
      ),
    );
  }

  final criterionRes = _parseRankCriterion(
    Map<String, dynamic>.from(rawCriterion),
  );
  if (!criterionRes.ok || criterionRes.value == null) {
    return SyscallResult<Map<String, dynamic>>.failure(criterionRes.error!);
  }
  final criterion = criterionRes.value!;

  var topK = 10;
  final rawTopK = args['topK'];
  if (rawTopK != null) {
    if (rawTopK is! int || rawTopK < 1 || rawTopK > 64) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_TOP_K',
          message: 'rank topK must be an integer between 1 and 64.',
          recoverable: false,
        ),
      );
    }
    topK = rawTopK;
  }

  var minScore = 0.0;
  final rawMinScore = args['minScore'];
  if (rawMinScore != null) {
    if (rawMinScore is! num ||
        !rawMinScore.isFinite ||
        rawMinScore < 0.0 ||
        rawMinScore > 1.0) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MIN_SCORE',
          message: 'rank minScore must be a finite number in [0.0, 1.0].',
          recoverable: false,
        ),
      );
    }
    minScore = rawMinScore.toDouble();
  }

  final snapshot = bridge.inspectForSession(sessionContext);
  if (!snapshot.available ||
      snapshot.decisionConfig == null ||
      snapshot.model == null ||
      snapshot.provider == null) {
    final err = SyscallError(
      code: SyscallErrorCode.eprovider,
      reason: snapshot.unavailableReason ?? 'DECISION_UNAVAILABLE',
      message:
          'Decision model is not available in this scope (${snapshot.unavailableReason ?? 'not configured'}).',
      recoverable: false,
      hint: kDecisionSoftFallbackHint,
    );
    bridge.recordCommandError(
      source: 'rank',
      model: snapshot.model,
      error: err,
    );
    return SyscallResult<Map<String, dynamic>>.failure(err);
  }

  // Resolve all candidates Fail-Closed BEFORE any HTTP call.
  final candidatesRes = await DecisionTargetResolver.resolveRankCandidates(
    sessionContext: sessionContext,
    execContext: execContext,
    candidatesObj: Map<String, dynamic>.from(rawCandidates),
    provider: snapshot.provider!,
  );
  if (!candidatesRes.ok || candidatesRes.value == null) {
    return SyscallResult<Map<String, dynamic>>.failure(candidatesRes.error!);
  }
  final resolvedCandidates = candidatesRes.value!;

  // 0 evaluable candidates -> 0 HTTP normal response ([D-3007] §2.3(2)).
  if (resolvedCandidates.candidates.isEmpty) {
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'model': snapshot.model!.canonicalId,
      'candidatesKind': resolvedCandidates.kind,
      'evaluatedCount': 0,
      'skippedCount': resolvedCandidates.skippedCount,
      'skippedReasons': <String, int>{
        'binaryOrNonUtf8': resolvedCandidates.skippedBinaryOrNonUtf8,
        'oversized': resolvedCandidates.skippedOversized,
      },
      'results': const <Map<String, dynamic>>[],
      'usage': DecisionUsage.zero.toJson(httpRequests: 0),
    });
  }

  // Quota pre-check BEFORE HTTP dispatch ([D-3009]).
  final preQuotaErr = _checkQuotaWithAccumulated(
    execContext.pcb,
    DecisionUsage.zero,
    nowUtc: bridge.clock(),
  );
  if (preQuotaErr != null) {
    return SyscallResult<Map<String, dynamic>>.failure(preQuotaErr);
  }

  final startedAt = bridge.clock();
  final driver = bridge.createDriverForSnapshot(
    snapshot,
    sessionContext: sessionContext,
  );
  var accumulatedUsage = DecisionUsage.zero;

  try {
    final batchRes = await DecisionRankBatcher.execute(
      driver: driver,
      model: snapshot.model!,
      decisionConfig: snapshot.decisionConfig!,
      effectiveMaxQuestionsPerCall: snapshot.maxQuestionsPerCall ?? 16,
      candidates: resolvedCandidates.candidates,
      criterion: criterion,
      topK: topK,
      minScore: minScore,
      priority: execContext.effectivePriority,
      cancelToken: execContext.context.cancelToken,
      beforeChunkQuotaCheck: (usageSoFar) => _checkQuotaWithAccumulated(
        execContext.pcb,
        usageSoFar,
        nowUtc: bridge.clock(),
      ),
    );
    accumulatedUsage = batchRes.accumulatedUsage;

    if (!batchRes.ok) {
      final normalizedErr = normalizeDecisionRuntimeError(
        batchRes.error!,
        redactor: sessionContext.bootstrap.redactor,
      );
      bridge.recordCommandError(
        source: 'rank',
        model: snapshot.model,
        error: normalizedErr,
      );
      return SyscallResult<Map<String, dynamic>>.failure(normalizedErr);
    }

    final durationMs =
        bridge.clock().difference(startedAt).inMilliseconds.clamp(0, 1 << 30);
    bridge.recordCommandSuccess(
      source: 'rank',
      model: snapshot.model!,
      questionCount: batchRes.evaluatedCount,
      candidateCount: batchRes.evaluatedCount,
      httpRequests: batchRes.httpRequests,
      usage: batchRes.accumulatedUsage,
      durationMs: durationMs,
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'model': snapshot.model!.canonicalId,
      'candidatesKind': resolvedCandidates.kind,
      'evaluatedCount': batchRes.evaluatedCount,
      'skippedCount': resolvedCandidates.skippedCount,
      'skippedReasons': <String, int>{
        'binaryOrNonUtf8': resolvedCandidates.skippedBinaryOrNonUtf8,
        'oversized': resolvedCandidates.skippedOversized,
      },
      'results': batchRes.results,
      'usage': batchRes.accumulatedUsage.toJson(
        httpRequests: batchRes.httpRequests,
      ),
    });
  } finally {
    if (accumulatedUsage.hasAnyConsumption) {
      execContext.pcb.quotaUsage.recordUsage(
        tokens: accumulatedUsage.totalTokens,
        uncachedPromptTokens: accumulatedUsage.uncachedPromptTokens,
        costMicroUsd: accumulatedUsage.costMicroUsd,
      );
    }
    driver.close();
  }
}

SyscallError? _checkExecutionBoundary({
  required ServiceCommandBindingContext sessionContext,
  required SyscallExecutionContext execContext,
}) {
  if (sessionContext.bootstrap.runPhase != SessionRunPhase.task) {
    return SyscallError(
      code: SyscallErrorCode.eperm,
      reason: 'PHASE_SYSCALL_DENIED',
      message:
          'Decision commands are forbidden during "${sessionContext.bootstrap.runPhase.name}" phase.',
      recoverable: false,
    );
  }
  if (execContext.pcb.profile == ProcessProfileId.webResearcher) {
    return const SyscallError(
      code: SyscallErrorCode.eperm,
      reason: 'PROFILE_SYSCALL_DENIED',
      message: 'WebResearcher processes are forbidden from calling decision.',
      recoverable: false,
    );
  }
  return null;
}

SyscallError? _checkQuotaWithAccumulated(
  ProcessControlBlock pcb,
  DecisionUsage accumulated, {
  required DateTime nowUtc,
}) {
  final baseErr = pcb.quotaUsage.checkBeforeSyscall(pcb.quota, nowUtc: nowUtc);
  if (baseErr != null) {
    return baseErr;
  }
  final quota = pcb.quota;
  final usage = pcb.quotaUsage;
  if (quota.maxTotalTokens != null &&
      (usage.totalTokensUsed +
              usage.donatedTokensOut +
              accumulated.totalTokens) >=
          quota.maxTotalTokens!) {
    return SyscallError(
      code: SyscallErrorCode.edquot,
      reason: 'TOKEN_QUOTA_EXCEEDED',
      message:
          'Token quota exceeded during Decision evaluation (${usage.totalTokensUsed + accumulated.totalTokens}/${quota.maxTotalTokens}).',
      recoverable: false,
    );
  }
  if (quota.maxUncachedPromptTokens != null &&
      (usage.uncachedPromptTokensUsed +
              usage.donatedUncachedPromptTokensOut +
              accumulated.uncachedPromptTokens) >=
          quota.maxUncachedPromptTokens!) {
    return SyscallError(
      code: SyscallErrorCode.edquot,
      reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
      message:
          'Uncached prompt token quota exceeded during Decision evaluation.',
      recoverable: false,
    );
  }
  if (quota.maxCostMicroUsd != null &&
      (usage.costMicroUsdUsed +
              usage.donatedCostMicroUsdOut +
              accumulated.costMicroUsd) >=
          quota.maxCostMicroUsd!) {
    return SyscallError(
      code: SyscallErrorCode.edquot,
      reason: 'COST_QUOTA_EXCEEDED',
      message: 'Cost quota exceeded during Decision evaluation.',
      recoverable: false,
    );
  }
  return null;
}

SyscallError? _checkAllowedTopLevelKeys(
  Map<String, dynamic> args,
  Set<String> allowed, {
  required String commandName,
}) {
  for (final key in args.keys) {
    if (!allowed.contains(key)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'UNKNOWN_ARGUMENT',
        message: 'Unexpected argument "$key" for decision.$commandName.',
        recoverable: false,
      );
    }
  }
  return null;
}

SyscallResult<List<DecisionQuestion>> _parseQuestions(List<dynamic> rawList) {
  final questions = <DecisionQuestion>[];
  final seenIds = <String>{};

  for (var i = 0; i < rawList.length; i++) {
    final item = rawList[i];
    if (item is! Map) {
      return SyscallResult<List<DecisionQuestion>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_QUESTION',
          message: 'questions[$i] must be an object.',
          recoverable: false,
        ),
      );
    }
    final map = Map<String, dynamic>.from(item);
    for (final key in map.keys) {
      if (!const <String>{
        'id',
        'type',
        'instructions',
        'trueDescription',
        'falseDescription',
        'options',
        'levels',
      }.contains(key)) {
        return SyscallResult<List<DecisionQuestion>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'UNKNOWN_ARGUMENT',
            message: 'Unexpected property "$key" in questions[$i].',
            recoverable: false,
          ),
        );
      }
    }

    final id = map['id'];
    if (id is! String || !kDecisionQuestionIdPattern.hasMatch(id)) {
      return SyscallResult<List<DecisionQuestion>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_QUESTION_ID',
          message:
              'questions[$i].id must match ^[A-Za-z0-9_.:-]{1,64}\$.',
          recoverable: false,
        ),
      );
    }
    if (!seenIds.add(id)) {
      return SyscallResult<List<DecisionQuestion>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'DUPLICATE_QUESTION_ID',
          message: 'Duplicate question id "$id".',
          recoverable: false,
        ),
      );
    }

    final instructions = map['instructions'];
    if (instructions is! String || instructions.trim().isEmpty) {
      return SyscallResult<List<DecisionQuestion>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_QUESTION_INSTRUCTIONS',
          message: 'questions[$i].instructions must be a non-empty string.',
          recoverable: false,
        ),
      );
    }

    final type = map['type'];
    switch (type) {
      case 'predicate':
        final trueDesc = map['trueDescription'];
        final falseDesc = map['falseDescription'];
        if (trueDesc != null && trueDesc is! String) {
          return const SyscallResult<List<DecisionQuestion>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_QUESTION',
              message: 'trueDescription must be a string.',
              recoverable: false,
            ),
          );
        }
        if (falseDesc != null && falseDesc is! String) {
          return const SyscallResult<List<DecisionQuestion>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_QUESTION',
              message: 'falseDescription must be a string.',
              recoverable: false,
            ),
          );
        }
        questions.add(
          DecisionPredicateQuestion(
            id: id,
            instructions: instructions,
            trueDescription: trueDesc as String?,
            falseDescription: falseDesc as String?,
          ),
        );

      case 'choice':
        final rawOptions = map['options'];
        if (rawOptions is! Map ||
            rawOptions.length < 2 ||
            rawOptions.length > 255) {
          return SyscallResult<List<DecisionQuestion>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_CHOICE_OPTIONS',
              message:
                  'Choice question "$id" requires an "options" map with 2..255 entries.',
              recoverable: false,
            ),
          );
        }
        final options = <String, String?>{};
        for (final entry in rawOptions.entries) {
          final key = entry.key.toString();
          if (key.trim().isEmpty || key.length > 64) {
            return SyscallResult<List<DecisionQuestion>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_CHOICE_OPTION_KEY',
                message: 'Invalid option key "$key" in choice question "$id".',
                recoverable: false,
              ),
            );
          }
          if (entry.value != null && entry.value is! String) {
            return SyscallResult<List<DecisionQuestion>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_CHOICE_OPTIONS',
                message:
                    'Option description for "$key" in choice question "$id" must be a string or null.',
                recoverable: false,
              ),
            );
          }
          options[key] = entry.value as String?;
        }
        questions.add(
          DecisionChoiceQuestion(
            id: id,
            instructions: instructions,
            options: options,
          ),
        );

      case 'score':
        final levelsRes = _parseScoreLevels(
          map['levels'],
          minLevels: 2,
          maxLevels: 255,
          label: 'question "$id"',
        );
        if (!levelsRes.ok || levelsRes.value == null) {
          return SyscallResult<List<DecisionQuestion>>.failure(
            levelsRes.error!,
          );
        }
        questions.add(
          DecisionScoreQuestion(
            id: id,
            instructions: instructions,
            levels: levelsRes.value!,
          ),
        );

      default:
        return SyscallResult<List<DecisionQuestion>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_QUESTION_TYPE',
            message:
                'questions[$i].type must be "predicate", "choice", or "score" (got "$type").',
            recoverable: false,
          ),
        );
    }
  }

  return SyscallResult<List<DecisionQuestion>>.success(questions);
}

SyscallResult<DecisionRankCriterion> _parseRankCriterion(
  Map<String, dynamic> map,
) {
  for (final key in map.keys) {
    if (!const <String>{
      'type',
      'instructions',
      'trueDescription',
      'falseDescription',
      'levels',
    }.contains(key)) {
      return SyscallResult<DecisionRankCriterion>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNKNOWN_ARGUMENT',
          message: 'Unexpected property "$key" in criterion.',
          recoverable: false,
        ),
      );
    }
  }

  final rawType = map['type'];
  final type = rawType ?? 'predicate';
  if (type is! String || (type != 'predicate' && type != 'score')) {
    return const SyscallResult<DecisionRankCriterion>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CRITERION',
        message: 'criterion.type must be "predicate" or "score".',
        recoverable: false,
      ),
    );
  }

  final instructions = map['instructions'];
  if (instructions is! String || instructions.trim().isEmpty) {
    return const SyscallResult<DecisionRankCriterion>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CRITERION',
        message: 'criterion.instructions must be a non-empty string.',
        recoverable: false,
      ),
    );
  }

  if (type == 'predicate') {
    final trueDesc = map['trueDescription'];
    final falseDesc = map['falseDescription'];
    if (trueDesc != null && trueDesc is! String) {
      return const SyscallResult<DecisionRankCriterion>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CRITERION',
          message: 'criterion.trueDescription must be a string.',
          recoverable: false,
        ),
      );
    }
    if (falseDesc != null && falseDesc is! String) {
      return const SyscallResult<DecisionRankCriterion>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CRITERION',
          message: 'criterion.falseDescription must be a string.',
          recoverable: false,
        ),
      );
    }
    return SyscallResult<DecisionRankCriterion>.success(
      DecisionRankCriterion(
        type: 'predicate',
        instructions: instructions,
        trueDescription: trueDesc as String?,
        falseDescription: falseDesc as String?,
      ),
    );
  }

  final levelsRes = _parseScoreLevels(
    map['levels'],
    minLevels: 2,
    maxLevels: 10,
    label: 'rank criterion',
  );
  if (!levelsRes.ok || levelsRes.value == null) {
    return SyscallResult<DecisionRankCriterion>.failure(levelsRes.error!);
  }
  return SyscallResult<DecisionRankCriterion>.success(
    DecisionRankCriterion(
      type: 'score',
      instructions: instructions,
      levels: levelsRes.value!,
    ),
  );
}

SyscallResult<List<DecisionScoreLevel>> _parseScoreLevels(
  Object? rawLevels, {
  required int minLevels,
  required int maxLevels,
  required String label,
}) {
  if (rawLevels is! List ||
      rawLevels.length < minLevels ||
      rawLevels.length > maxLevels) {
    return SyscallResult<List<DecisionScoreLevel>>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SCORE_LEVELS',
        message:
            'Score $label requires "levels" array with $minLevels..$maxLevels items.',
        recoverable: false,
      ),
    );
  }
  final levels = <DecisionScoreLevel>[];
  for (var i = 0; i < rawLevels.length; i++) {
    final item = rawLevels[i];
    if (item is String) {
      if (item.trim().isEmpty) {
        return SyscallResult<List<DecisionScoreLevel>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SCORE_LEVEL_LABEL',
            message: 'Empty level label at index $i in $label.',
            recoverable: false,
          ),
        );
      }
      levels.add(DecisionScoreLevel(label: item));
    } else if (item is Map) {
      final map = Map<String, dynamic>.from(item);
      for (final key in map.keys) {
        if (key != 'label' && key != 'description') {
          return SyscallResult<List<DecisionScoreLevel>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'UNKNOWN_ARGUMENT',
              message: 'Unexpected property "$key" in levels[$i] of $label.',
              recoverable: false,
            ),
          );
        }
      }
      final lbl = map['label'];
      final desc = map['description'];
      if (lbl is! String || lbl.trim().isEmpty) {
        return SyscallResult<List<DecisionScoreLevel>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SCORE_LEVEL_LABEL',
            message: 'levels[$i].label must be a non-empty string in $label.',
            recoverable: false,
          ),
        );
      }
      if (desc != null && desc is! String) {
        return SyscallResult<List<DecisionScoreLevel>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SCORE_LEVEL_LABEL',
            message: 'levels[$i].description must be a string in $label.',
            recoverable: false,
          ),
        );
      }
      levels.add(
        DecisionScoreLevel(
          label: lbl,
          description: desc as String?,
        ),
      );
    } else {
      return SyscallResult<List<DecisionScoreLevel>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SCORE_LEVEL_LABEL',
          message:
              'levels[$i] in $label must be a string or {label, description?}.',
          recoverable: false,
        ),
      );
    }
  }
  return SyscallResult<List<DecisionScoreLevel>>.success(levels);
}
