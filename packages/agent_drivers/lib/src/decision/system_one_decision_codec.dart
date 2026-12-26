import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import '../llm/model_family_catalog.dart';
import 'decision_models.dart';

/// Encoded/decoded result for a single Decision HTTP chunk ([D-3004]).
final class DecodedDecisionChunk {
  DecodedDecisionChunk({
    required Map<String, DecisionAnswer> answers,
    required this.usage,
  }) : answers = Map<String, DecisionAnswer>.unmodifiable(answers);

  final Map<String, DecisionAnswer> answers;
  final DecisionUsage usage;
}

/// Wire codec for Map-based System One / Decisions APIs ([D-3004]):
/// - `local-ollama` / `ollama-cloud` (`POST /v1/systemone`)
/// - `gemini` (`POST /v1beta/decisions`)
/// - `openrouter` (`POST /api/v1/decisions`)
/// - `openai-compat` (`wireFormat: systemone` / `auto`, `POST /v1/systemone`,
///   including single-level Cloudflare `{"result": {"answers": ...}}` unwrapping)
final class SystemOneDecisionCodec {
  const SystemOneDecisionCodec._();

  static const double _clampEpsilon = 1e-6;

  /// Builds the JSON request body for a single Map-based Decision HTTP chunk ([D-3004]).
  static Map<String, dynamic> encodeRequest({
    required LlmProviderId provider,
    required ModelIdentifier model,
    String? stateText,
    Object? stateJson,
    required List<DecisionImageInput> images,
    required List<DecisionQuestion> questions,
  }) {
    final isGemini = provider == LlmProviderId.gemini;
    final questionsMap = <String, dynamic>{};

    for (final q in questions) {
      switch (q) {
        case DecisionPredicateQuestion():
          final instructions = buildPredicateInstructions(
            q.instructions,
            trueDescription: q.trueDescription,
            falseDescription: q.falseDescription,
          );
          final entry = <String, dynamic>{
            'type': 'noul',
            'instructions': instructions,
          };
          final criteria = <String, String>{};
          if (q.trueDescription != null &&
              q.trueDescription!.trim().isNotEmpty) {
            criteria[isGemini ? 'true_description' : 'true'] =
                q.trueDescription!.trim();
          }
          if (q.falseDescription != null &&
              q.falseDescription!.trim().isNotEmpty) {
            criteria[isGemini ? 'false_description' : 'false'] =
                q.falseDescription!.trim();
          }
          if (criteria.isNotEmpty) {
            entry['criteria'] = criteria;
          }
          questionsMap[q.id] = entry;

        case DecisionChoiceQuestion():
          final criteria = <String, dynamic>{};
          for (final opt in q.options.entries) {
            if (isGemini) {
              criteria[opt.key] = opt.value?.trim() ?? '';
            } else {
              criteria[opt.key] = opt.value;
            }
          }
          questionsMap[q.id] = <String, dynamic>{
            'type': 'choice',
            'instructions': q.instructions,
            'criteria': criteria,
          };

        case DecisionScoreQuestion():
          final criteria = <String>[
            for (final level in q.levels)
              (level.description == null || level.description!.trim().isEmpty)
                  ? level.label
                  : '${level.label}: ${level.description!.trim()}',
          ];
          questionsMap[q.id] = <String, dynamic>{
            'type': 'score',
            'instructions': q.instructions,
            'criteria': criteria,
          };
      }
    }

    if (isGemini) {
      final textContent = _resolveTextRepresentation(
        stateText: stateText,
        stateJson: stateJson,
      );
      final Object inputPayload;
      if (images.isEmpty) {
        inputPayload = textContent;
      } else {
        inputPayload = <Map<String, dynamic>>[
          if (textContent.isNotEmpty) <String, dynamic>{'text': textContent},
          for (final img in images)
            <String, dynamic>{
              'inline_data': <String, dynamic>{
                'mime_type': img.mimeType,
                'data': base64Encode(img.bytes),
              },
            },
        ];
      }
      return <String, dynamic>{
        'model': ModelFamilyCatalog.cleanGeminiModelName(model.modelName),
        'input': inputPayload,
        'questions': questionsMap,
      };
    }

    if (provider == LlmProviderId.openRouter) {
      final Object statePayload;
      if (images.isEmpty) {
        statePayload = stateJson ?? stateText ?? '';
      } else {
        final textContent = _resolveTextRepresentation(
          stateText: stateText,
          stateJson: stateJson,
        );
        statePayload = <Object>[
          if (textContent.isNotEmpty) textContent,
          for (final img in images)
            <String, dynamic>{
              'type': 'image_url',
              'image_url': <String, dynamic>{
                'url': 'data:${img.mimeType};base64,${base64Encode(img.bytes)}',
              },
            },
        ];
      }
      return <String, dynamic>{
        'model': model.modelName,
        'state': statePayload,
        'questions': questionsMap,
      };
    }

    // local-ollama, ollama-cloud, openai-compat (systemone dialect)
    final body = <String, dynamic>{
      'model': model.modelName,
      'state': stateJson ?? stateText ?? '',
      'questions': questionsMap,
    };
    if (images.isNotEmpty) {
      body['images'] = <String>[
        for (final img in images) base64Encode(img.bytes),
      ];
    }
    return body;
  }

  /// Decodes a Map-based System One / Decisions JSON response into normalized
  /// answers (zero free-form model text / zero `legend` strings) and [DecisionUsage] ([D-3004]).
  static SyscallResult<DecodedDecisionChunk> decodeResponse({
    required Object? decodedJson,
    required List<DecisionQuestion> questions,
  }) {
    if (decodedJson is! Map) {
      return const SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_DECISION_RESPONSE',
          message: 'Decision response root must be a JSON object.',
          recoverable: false,
        ),
      );
    }

    final root = Map<String, dynamic>.from(decodedJson);
    // Single-level Cloudflare Workers AI envelope unwrap: {"result": {"answers": ...}}
    Map<String, dynamic> effectiveRoot = root;
    if (root['answers'] == null && root['result'] is Map) {
      final unwrapped = Map<String, dynamic>.from(root['result'] as Map);
      if (unwrapped['answers'] != null) {
        effectiveRoot = unwrapped;
      }
    }

    final rawAnswers = effectiveRoot['answers'];
    if (rawAnswers is! Map) {
      return const SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_DECISION_RESPONSE',
          message: 'Decision response is missing an "answers" object.',
          recoverable: false,
        ),
      );
    }

    final normalizedAnswers = <String, DecisionAnswer>{};
    for (final q in questions) {
      final rawEntry = rawAnswers[q.id];
      if (rawEntry is! Map) {
        return SyscallResult<DecodedDecisionChunk>.failure(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_DECISION_RESPONSE',
            message: 'Decision response is missing answer for question "${q.id}".',
            recoverable: false,
          ),
        );
      }
      final parsed = decodeAnswerEntry(
        question: q,
        rawEntry: Map<String, dynamic>.from(rawEntry),
      );
      if (!parsed.ok || parsed.value == null) {
        return SyscallResult<DecodedDecisionChunk>.failure(parsed.error!);
      }
      normalizedAnswers[q.id] = parsed.value!;
    }

    final usage = decodeUsage(effectiveRoot, fallbackRoot: root);
    return SyscallResult<DecodedDecisionChunk>.success(
      DecodedDecisionChunk(answers: normalizedAnswers, usage: usage),
    );
  }

  /// Appends deterministic `True when:` / `False when:` clauses when predicate criteria are present ([D-3004]).
  static String buildPredicateInstructions(
    String baseInstructions, {
    String? trueDescription,
    String? falseDescription,
  }) {
    final buf = StringBuffer(baseInstructions.trim());
    final t = trueDescription?.trim();
    final f = falseDescription?.trim();
    if (t != null && t.isNotEmpty) {
      buf.write('\nTrue when: $t');
    }
    if (f != null && f.isNotEmpty) {
      buf.write('\nFalse when: $f');
    }
    return buf.toString();
  }

  /// Shared answer normalizer used by both [SystemOneDecisionCodec] and [OpenAiDecisionsCodec].
  static SyscallResult<DecisionAnswer> decodeAnswerEntry({
    required DecisionQuestion question,
    required Map<String, dynamic> rawEntry,
  }) {
    if (rawEntry['refusal'] == true ||
        rawEntry['type']?.toString().trim().toLowerCase() == 'refusal') {
      return SyscallResult<DecisionAnswer>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'DECISION_REFUSAL',
          message:
              'Decision provider refused to evaluate question "${question.id}".',
          recoverable: false,
          details: <String, dynamic>{'questionId': question.id},
        ),
      );
    }

    final rawConf = rawEntry['confidence'];
    double? confidence;
    if (rawConf != null) {
      final parsedConf = parseClampedUnitDouble(rawConf);
      if (parsedConf == null) {
        return SyscallResult<DecisionAnswer>.failure(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_DECISION_RESPONSE',
            message:
                'Invalid confidence value for question "${question.id}".',
            recoverable: false,
          ),
        );
      }
      confidence = parsedConf;
    }

    switch (question) {
      case DecisionPredicateQuestion():
        final rawProb =
            rawEntry['noul'] ?? rawEntry['p_true'] ?? rawEntry['probability'];
        final prob = parseClampedUnitDouble(rawProb);
        if (prob == null) {
          return SyscallResult<DecisionAnswer>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Invalid or out-of-range predicate probability for question "${question.id}".',
              recoverable: false,
            ),
          );
        }
        return SyscallResult<DecisionAnswer>.success(
          DecisionPredicateAnswer(
            id: question.id,
            probability: prob,
            confidence: confidence,
          ),
        );

      case DecisionChoiceQuestion():
        final rawChoice = rawEntry['choice'];
        if (rawChoice is! String || !question.options.containsKey(rawChoice)) {
          return SyscallResult<DecisionAnswer>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Choice answer for question "${question.id}" is missing or not among requested options.',
              recoverable: false,
            ),
          );
        }
        final probsRes = _parseChoiceProbabilities(
          rawEntry['probabilities'],
          allowedKeys: question.options.keys.toSet(),
          questionId: question.id,
        );
        if (!probsRes.ok || probsRes.value == null) {
          return SyscallResult<DecisionAnswer>.failure(probsRes.error!);
        }
        return SyscallResult<DecisionAnswer>.success(
          DecisionChoiceAnswer(
            id: question.id,
            choice: rawChoice,
            probabilities: probsRes.value!,
            confidence: confidence,
          ),
        );

      case DecisionScoreQuestion():
        final scaleMax = question.scaleMax;
        final rawScore = rawEntry['score'];
        final score = parseClampedRangeDouble(
          rawScore,
          min: 0.0,
          max: scaleMax.toDouble(),
        );
        if (score == null) {
          return SyscallResult<DecisionAnswer>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Invalid or out-of-range score for question "${question.id}".',
              recoverable: false,
            ),
          );
        }
        final probsRes = _parseScoreProbabilities(
          rawEntry['probabilities'],
          scaleMax: scaleMax,
          questionId: question.id,
        );
        if (!probsRes.ok || probsRes.value == null) {
          return SyscallResult<DecisionAnswer>.failure(probsRes.error!);
        }
        final normalizedScore =
            scaleMax > 0 ? (score / scaleMax).clamp(0.0, 1.0) : 0.0;
        return SyscallResult<DecisionAnswer>.success(
          DecisionScoreAnswer(
            id: question.id,
            score: score,
            normalizedScore: normalizedScore,
            scaleMax: scaleMax,
            probabilities: probsRes.value!,
            confidence: confidence,
          ),
        );
    }
  }

  /// Normalizes provider usage objects across Ollama, Gemini (`usage` and `usageMetadata`),
  /// OpenAI, OpenRouter, and `openai-compat` ([D-3003], [D-3004]).
  static DecisionUsage decodeUsage(
    Map<String, dynamic> root, {
    Map<String, dynamic>? fallbackRoot,
  }) {
    final rawUsage = root['usage'] ?? fallbackRoot?['usage'];
    final usageMap =
        rawUsage is Map ? Map<String, dynamic>.from(rawUsage) : null;

    final rawMeta = root['usageMetadata'] ?? fallbackRoot?['usageMetadata'];
    final metaMap = rawMeta is Map ? Map<String, dynamic>.from(rawMeta) : null;

    if (usageMap == null && metaMap == null) {
      return DecisionUsage.zero;
    }

    final promptTokens = _asNonNegativeInt(
          usageMap?['total_input_tokens'] ??
              usageMap?['prompt_tokens'] ??
              usageMap?['input_tokens'] ??
              metaMap?['promptTokenCount'],
        ) ??
        0;

    final completionTokens = _asNonNegativeInt(
          usageMap?['total_output_tokens'] ??
              usageMap?['completion_tokens'] ??
              usageMap?['output_tokens'] ??
              metaMap?['candidatesTokenCount'],
        ) ??
        0;

    final totalTokens = _asNonNegativeInt(
      usageMap?['total_tokens'] ?? metaMap?['totalTokenCount'],
    );

    final promptDetails = usageMap?['prompt_tokens_details'];
    final inputDetails = usageMap?['input_tokens_details'];
    final cachedTokens = _asNonNegativeInt(
          (promptDetails is Map ? promptDetails['cached_tokens'] : null) ??
              (inputDetails is Map ? inputDetails['cached_tokens'] : null) ??
              usageMap?['cached_tokens'] ??
              metaMap?['cachedContentTokenCount'],
        ) ??
        0;

    final rawCost = usageMap?['cost'];
    final costUsd =
        (rawCost is num && rawCost.isFinite && rawCost >= 0) ? rawCost.toDouble() : null;

    return DecisionUsage.fromRaw(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: totalTokens,
      cachedTokens: cachedTokens,
      costUsd: costUsd,
    );
  }

  static double? parseClampedUnitDouble(Object? raw) =>
      parseClampedRangeDouble(raw, min: 0.0, max: 1.0);

  static double? parseClampedRangeDouble(
    Object? raw, {
    required double min,
    required double max,
  }) {
    if (raw is! num) {
      return null;
    }
    final value = raw.toDouble();
    if (!value.isFinite) {
      return null;
    }
    if (value < min - _clampEpsilon || value > max + _clampEpsilon) {
      return null;
    }
    return value.clamp(min, max).toDouble();
  }

  static SyscallResult<Map<String, double>> _parseChoiceProbabilities(
    Object? raw, {
    required Set<String> allowedKeys,
    required String questionId,
  }) {
    if (raw == null) {
      return const SyscallResult<Map<String, double>>.success(
        <String, double>{},
      );
    }
    final result = <String, double>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final key = entry.key.toString();
        if (!allowedKeys.contains(key)) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Unexpected option key "$key" in choice probabilities for "$questionId".',
              recoverable: false,
            ),
          );
        }
        final prob = parseClampedUnitDouble(entry.value);
        if (prob == null) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Invalid probability value for option "$key" in "$questionId".',
              recoverable: false,
            ),
          );
        }
        result[key] = prob;
      }
      return SyscallResult<Map<String, double>>.success(result);
    }
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Malformed choice probabilities array entry in "$questionId".',
              recoverable: false,
            ),
          );
        }
        final key = item['value']?.toString();
        if (key == null || !allowedKeys.contains(key)) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Unexpected option key "$key" in choice probabilities array for "$questionId".',
              recoverable: false,
            ),
          );
        }
        final prob = parseClampedUnitDouble(item['probability']);
        if (prob == null) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Invalid probability value for option "$key" in "$questionId".',
              recoverable: false,
            ),
          );
        }
        result[key] = prob;
      }
      return SyscallResult<Map<String, double>>.success(result);
    }

    return SyscallResult<Map<String, double>>.failure(
      SyscallError(
        code: SyscallErrorCode.eprovider,
        reason: 'INVALID_DECISION_RESPONSE',
        message: 'Invalid choice probabilities structure in "$questionId".',
        recoverable: false,
      ),
    );
  }

  static SyscallResult<Map<String, double>> _parseScoreProbabilities(
    Object? raw, {
    required int scaleMax,
    required String questionId,
  }) {
    if (raw == null) {
      return const SyscallResult<Map<String, double>>.success(
        <String, double>{},
      );
    }
    final result = <String, double>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final idx = int.tryParse(entry.key.toString().trim());
        if (idx == null || idx < 0 || idx > scaleMax) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Invalid score index "${entry.key}" in probabilities for "$questionId".',
              recoverable: false,
            ),
          );
        }
        final prob = parseClampedUnitDouble(entry.value);
        if (prob == null) {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Invalid score probability at index "$idx" for "$questionId".',
              recoverable: false,
            ),
          );
        }
        result['$idx'] = prob;
      }
      return SyscallResult<Map<String, double>>.success(result);
    }

    if (raw is List) {
      for (var i = 0; i < raw.length; i++) {
        final item = raw[i];
        if (item is num) {
          if (i > scaleMax) {
            return SyscallResult<Map<String, double>>.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_DECISION_RESPONSE',
                message:
                    'Score probabilities list length exceeds scaleMax ($scaleMax) for "$questionId".',
                recoverable: false,
              ),
            );
          }
          final prob = parseClampedUnitDouble(item);
          if (prob == null) {
            return SyscallResult<Map<String, double>>.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_DECISION_RESPONSE',
                message:
                    'Invalid score probability at index $i for "$questionId".',
                recoverable: false,
              ),
            );
          }
          result['$i'] = prob;
        } else if (item is Map) {
          final rawIdx = item['value'];
          final idx = rawIdx is int
              ? rawIdx
              : int.tryParse(rawIdx?.toString().trim() ?? '');
          if (idx == null || idx < 0 || idx > scaleMax) {
            return SyscallResult<Map<String, double>>.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_DECISION_RESPONSE',
                message:
                    'Invalid score index "$rawIdx" in probabilities array for "$questionId".',
                recoverable: false,
              ),
            );
          }
          final prob = parseClampedUnitDouble(item['probability']);
          if (prob == null) {
            return SyscallResult<Map<String, double>>.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'INVALID_DECISION_RESPONSE',
                message:
                    'Invalid score probability for index $idx in "$questionId".',
                recoverable: false,
              ),
            );
          }
          // Explicitly drop `label` / `legend` strings (semantic data diode).
          result['$idx'] = prob;
        } else {
          return SyscallResult<Map<String, double>>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'Malformed score probabilities array entry in "$questionId".',
              recoverable: false,
            ),
          );
        }
      }
      return SyscallResult<Map<String, double>>.success(result);
    }

    return SyscallResult<Map<String, double>>.failure(
      SyscallError(
        code: SyscallErrorCode.eprovider,
        reason: 'INVALID_DECISION_RESPONSE',
        message: 'Invalid score probabilities structure in "$questionId".',
        recoverable: false,
      ),
    );
  }

  static int? _asNonNegativeInt(Object? raw) {
    if (raw is int) {
      return raw >= 0 ? raw : 0;
    }
    if (raw is num && raw.isFinite) {
      final rounded = raw.round();
      return rounded >= 0 ? rounded : 0;
    }
    return null;
  }

  static String _resolveTextRepresentation({
    String? stateText,
    Object? stateJson,
  }) {
    if (stateText != null && stateText.isNotEmpty) {
      return stateText;
    }
    if (stateJson != null) {
      return jsonEncode(stateJson);
    }
    return '';
  }
}
