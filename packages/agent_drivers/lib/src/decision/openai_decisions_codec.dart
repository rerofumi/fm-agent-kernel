import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'decision_models.dart';
import 'system_one_decision_codec.dart';

/// Wire codec for Array-based OpenAI Decisions API (`POST /v1/decisions`) ([D-3004]):
/// - `openai` (`gpt-6-luna`)
/// - `openai-compat` (`wireFormat: openai_decisions`, e.g., LiteLLM unified `/v1/decisions`)
final class OpenAiDecisionsCodec {
  const OpenAiDecisionsCodec._();

  /// Builds the JSON request body for an OpenAI `/v1/decisions` HTTP chunk ([D-3004]).
  static Map<String, dynamic> encodeRequest({
    required ModelIdentifier model,
    String? stateText,
    Object? stateJson,
    required List<DecisionImageInput> images,
    required List<DecisionQuestion> questions,
  }) {
    final textContent = (stateText != null && stateText.isNotEmpty)
        ? stateText
        : (stateJson != null ? jsonEncode(stateJson) : '');

    final Object inputPayload;
    if (images.isEmpty) {
      inputPayload = textContent;
    } else {
      inputPayload = <Map<String, dynamic>>[
        <String, dynamic>{
          'role': 'user',
          'content': <Map<String, dynamic>>[
            if (textContent.isNotEmpty)
              <String, dynamic>{
                'type': 'input_text',
                'text': textContent,
              },
            for (final img in images)
              <String, dynamic>{
                'type': 'input_image',
                'image_url':
                    'data:${img.mimeType};base64,${base64Encode(img.bytes)}',
                // Explicit `detail: "high"` is mandatory on gpt-6-* to prevent
                // unbounded `original` patch expansion ([D-3004]).
                'detail': 'high',
              },
          ],
        },
      ];
    }

    final questionsArray = <Map<String, dynamic>>[];
    for (final q in questions) {
      switch (q) {
        case DecisionPredicateQuestion():
          questionsArray.add(<String, dynamic>{
            'type': 'predicate',
            'name': q.id,
            'instructions': SystemOneDecisionCodec.buildPredicateInstructions(
              q.instructions,
              trueDescription: q.trueDescription,
              falseDescription: q.falseDescription,
            ),
          });

        case DecisionChoiceQuestion():
          questionsArray.add(<String, dynamic>{
            'type': 'choice',
            'name': q.id,
            'instructions': q.instructions,
            'choices': <Map<String, dynamic>>[
              for (final opt in q.options.entries)
                <String, dynamic>{
                  'value': opt.key,
                  if (opt.value != null && opt.value!.trim().isNotEmpty)
                    'description': opt.value!.trim(),
                },
            ],
          });

        case DecisionScoreQuestion():
          questionsArray.add(<String, dynamic>{
            'type': 'score',
            'name': q.id,
            'instructions': q.instructions,
            'levels': <Map<String, dynamic>>[
              for (final level in q.levels)
                <String, dynamic>{
                  'label': level.label,
                  if (level.description != null &&
                      level.description!.trim().isNotEmpty)
                    'description': level.description!.trim(),
                },
            ],
          });
      }
    }

    return <String, dynamic>{
      'model': model.modelName,
      'input': inputPayload,
      'questions': questionsArray,
    };
  }

  /// Decodes an OpenAI `/v1/decisions` JSON response (`answers[]` Array or Map fallback)
  /// into normalized answers (zero free-form model text / zero `label` strings) and [DecisionUsage] ([D-3004]).
  static SyscallResult<DecodedDecisionChunk> decodeResponse({
    required Object? decodedJson,
    required List<DecisionQuestion> questions,
  }) {
    if (decodedJson is! Map) {
      return const SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_DECISION_RESPONSE',
          message: 'OpenAI Decisions response root must be a JSON object.',
          recoverable: false,
        ),
      );
    }

    final root = Map<String, dynamic>.from(decodedJson);
    final rawAnswers = root['answers'];
    final indexed = <String, Map<String, dynamic>>{};

    if (rawAnswers is List) {
      for (final item in rawAnswers) {
        if (item is! Map) {
          return const SyscallResult<DecodedDecisionChunk>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'OpenAI Decisions response "answers" array contains a non-object element.',
              recoverable: false,
            ),
          );
        }
        final entry = Map<String, dynamic>.from(item);
        final name = entry['name']?.toString().trim();
        if (name == null || name.isEmpty) {
          return const SyscallResult<DecodedDecisionChunk>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'OpenAI Decisions answer element is missing required "name" field.',
              recoverable: false,
            ),
          );
        }
        if (indexed.containsKey(name)) {
          return SyscallResult<DecodedDecisionChunk>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_DECISION_RESPONSE',
              message:
                  'OpenAI Decisions response contains duplicate answer name "$name".',
              recoverable: false,
            ),
          );
        }
        indexed[name] = entry;
      }
    } else if (rawAnswers is Map) {
      // Gateway compatibility fallback when answers is returned as an object map.
      for (final entry in rawAnswers.entries) {
        if (entry.value is Map) {
          indexed[entry.key.toString()] =
              Map<String, dynamic>.from(entry.value as Map);
        }
      }
    } else {
      return const SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_DECISION_RESPONSE',
          message: 'OpenAI Decisions response is missing an "answers" array.',
          recoverable: false,
        ),
      );
    }

    final normalizedAnswers = <String, DecisionAnswer>{};
    for (final q in questions) {
      final rawEntry = indexed[q.id];
      if (rawEntry == null) {
        return SyscallResult<DecodedDecisionChunk>.failure(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_DECISION_RESPONSE',
            message:
                'OpenAI Decisions response is missing answer for question "${q.id}".',
            recoverable: false,
          ),
        );
      }
      final parsed = SystemOneDecisionCodec.decodeAnswerEntry(
        question: q,
        rawEntry: rawEntry,
      );
      if (!parsed.ok || parsed.value == null) {
        return SyscallResult<DecodedDecisionChunk>.failure(parsed.error!);
      }
      normalizedAnswers[q.id] = parsed.value!;
    }

    final usage = SystemOneDecisionCodec.decodeUsage(root);
    return SyscallResult<DecodedDecisionChunk>.success(
      DecodedDecisionChunk(answers: normalizedAnswers, usage: usage),
    );
  }
}
