import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

/// Minimal valid 1x1 PNG bytes for wire-level image payload tests.
final Uint8List _tinyPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

List<DecisionQuestion> _threePrimitiveQuestions() => <DecisionQuestion>[
      const DecisionPredicateQuestion(
        id: 'is_outage',
        instructions: 'Does this indicate a production outage?',
        trueDescription: 'Service is failing for users.',
        falseDescription: 'Routine inquiry.',
      ),
      DecisionChoiceQuestion(
        id: 'team',
        instructions: 'Select responsible team.',
        options: const <String, String?>{
          'billing': 'Invoices and payments',
          'sre': 'Outages and infrastructure',
        },
      ),
      DecisionScoreQuestion(
        id: 'urgency',
        instructions: 'Rate operational urgency.',
        levels: const <DecisionScoreLevel>[
          DecisionScoreLevel(label: 'Routine'),
          DecisionScoreLevel(label: 'Soon'),
          DecisionScoreLevel(label: 'Immediate'),
        ],
      ),
    ];

void main() {
  group('Multi-provider DecisionDriver wire codecs ([D-3003], [D-3004])', () {
    test(
      'local-ollama normalizes /v1 without duplication, sends raw base64 images, strips legend, and checks /api/show decision capability',
      () async {
        final capturedPaths = <String>[];
        Map<String, dynamic>? capturedBody;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          capturedPaths.add(req.uri.path);
          final bodyStr = await utf8.decoder.bind(req).join();
          if (req.uri.path == '/api/show') {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'capabilities': <String>['decision', 'vision'],
                }),
              );
            await req.response.close();
            return;
          }
          capturedBody = jsonDecode(bodyStr) as Map<String, dynamic>;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, dynamic>{
                'model': 'd3:4b',
                'answers': <String, dynamic>{
                  'is_outage': <String, dynamic>{
                    'type': 'noul',
                    'noul': 0.98,
                  },
                  'team': <String, dynamic>{
                    'type': 'choice',
                    'choice': 'sre',
                    'probabilities': <String, double>{
                      'billing': 0.02,
                      'sre': 0.98,
                    },
                    'confidence': 0.91,
                  },
                  'urgency': <String, dynamic>{
                    'type': 'score',
                    'score': 1.8,
                    'legend': <String, String>{
                      '0': 'INJECTED_FREE_TEXT_SHOULD_NOT_APPEAR',
                      '1': 'Soon',
                      '2': 'Immediate',
                    },
                    'probabilities': <String, double>{
                      '0': 0.05,
                      '1': 0.1,
                      '2': 0.85,
                    },
                    'confidence': 0.82,
                  },
                },
                'usage': <String, dynamic>{
                  'input_tokens': 174,
                  'output_tokens': 3,
                },
              }),
            );
          await req.response.close();
        });

        final metadataClient = OllamaMetadataClient();
        addTearDown(metadataClient.close);

        final router = DecisionRouter(
          ollamaMetadataClient: metadataClient,
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.localOllama,
                modelName: 'd3:4b',
              ),
              // Trailing /v1 must NOT produce /v1/v1/systemone.
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
            ),
          ),
        );
        addTearDown(router.close);

        final res = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd3:4b',
            ),
            stateText: 'HTTP 500 on checkout since 09:00 UTC.',
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/png',
                bytes: _tinyPng,
                sourceLabel: 'screen.png',
              ),
            ],
            questions: _threePrimitiveQuestions(),
          ),
        );

        expect(res.ok, isTrue);
        expect(capturedPaths, contains('/api/show'));
        expect(capturedPaths, contains('/v1/systemone'));
        expect(capturedPaths.any((p) => p.contains('/v1/v1')), isFalse);
        expect(capturedBody, isNotNull);
        expect(capturedBody!['images'], <String>[base64Encode(_tinyPng)]);
        final predAnswer =
            res.response!.answers['is_outage']! as DecisionPredicateAnswer;
        expect(predAnswer.probability, closeTo(0.98, 1e-9));
        final choiceAnswer =
            res.response!.answers['team']! as DecisionChoiceAnswer;
        expect(choiceAnswer.choice, 'sre');
        final scoreAnswer =
            res.response!.answers['urgency']! as DecisionScoreAnswer;
        expect(scoreAnswer.score, closeTo(1.8, 1e-9));
        expect(scoreAnswer.normalizedScore, closeTo(0.9, 1e-9));
        expect(scoreAnswer.scaleMax, 2);
        // Semantic data diode: legend free text MUST be stripped completely.
        expect(
          jsonEncode(scoreAnswer.toJson()),
          isNot(contains('INJECTED_FREE_TEXT_SHOULD_NOT_APPEAR')),
        );
        expect(res.response!.usage.promptTokens, 174);
        expect(res.response!.usage.completionTokens, 3);
        expect(res.response!.usage.totalTokens, 177);
      },
    );

    test(
      'local-ollama rejects model lacking "decision" capability in warm /api/show cache with 0 /v1/systemone calls',
      () async {
        var systemoneHits = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          if (req.uri.path == '/api/show') {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'capabilities': <String>['completion', 'vision'],
                }),
              );
            await req.response.close();
            return;
          }
          systemoneHits++;
          req.response.statusCode = 200;
          await req.response.close();
        });

        final metadataClient = OllamaMetadataClient();
        addTearDown(metadataClient.close);

        // Warm 10-minute positive cache via resolveVisionCapability.
        await metadataClient.resolveVisionCapability(
          Uri.parse('http://127.0.0.1:${server.port}'),
          'gemma4:latest',
        );

        final router = DecisionRouter(
          ollamaMetadataClient: metadataClient,
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.localOllama,
                modelName: 'gemma4:latest',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}',
            ),
          ),
        );
        addTearDown(router.close);

        final res = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'gemma4:latest',
            ),
            stateText: 'test',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is ok?'),
            ],
          ),
        );

        expect(res.ok, isFalse);
        expect(res.error!.reason, 'MODEL_NOT_DECISION_CAPABLE');
        expect(res.error!.recoverable, isFalse);
        expect(systemoneHits, 0);
      },
    );

    test(
      'ollama-cloud enforces 4-image and 4 MiB per-image limits with 0 HTTP calls',
      () async {
        var httpHits = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((HttpRequest req) async {
          httpHits++;
          req.response.statusCode = 200;
          await req.response.close();
        });

        final router = DecisionRouter(
          processEnvironment: const <String, String>{
            'OLLAMA_API_KEY': 'ollama-secret-token',
          },
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.ollamaCloud,
                modelName: 'clef:27b',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}',
            ),
          ),
        );
        addTearDown(router.close);

        final tooManyRes = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.ollamaCloud,
              modelName: 'clef:27b',
            ),
            stateText: 'too many images',
            images: List<DecisionImageInput>.generate(
              5,
              (i) => DecisionImageInput(
                mimeType: 'image/png',
                bytes: _tinyPng,
                sourceLabel: 'img$i.png',
              ),
            ),
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is ok?'),
            ],
          ),
        );
        expect(tooManyRes.ok, isFalse);
        expect(tooManyRes.error!.code, SyscallErrorCode.einval);
        expect(tooManyRes.error!.reason, 'IMAGE_SIZE_EXCEEDED');
        expect(tooManyRes.error!.recoverable, isFalse);

        final tooLargeRes = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.ollamaCloud,
              modelName: 'clef:27b',
            ),
            stateText: 'oversized image',
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/jpeg',
                bytes: Uint8List(4 * 1024 * 1024 + 1),
                sourceLabel: 'huge.jpg',
              ),
            ],
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is ok?'),
            ],
          ),
        );
        expect(tooLargeRes.ok, isFalse);
        expect(tooLargeRes.error!.reason, 'IMAGE_SIZE_EXCEEDED');
        expect(tooLargeRes.error!.recoverable, isFalse);
        expect(httpHits, 0);
      },
    );

    test(
      'gemini sends x-goog-api-key without ?key=, encodes inline_data parts, and decodes both usage and usageMetadata',
      () async {
        final capturedUris = <Uri>[];
        final capturedKeys = <String?>[];
        final capturedBodies = <Map<String, dynamic>>[];
        var callIndex = 0;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          capturedUris.add(req.uri);
          capturedKeys.add(req.headers.value('x-goog-api-key'));
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          capturedBodies.add(body);
          callIndex++;
          final usageSection = callIndex == 1
              ? <String, dynamic>{
                  'usage': <String, dynamic>{
                    'total_input_tokens': 284,
                    'total_output_tokens': 0,
                    'total_tokens': 284,
                  },
                }
              : <String, dynamic>{
                  'usageMetadata': <String, dynamic>{
                    'promptTokenCount': 310,
                    'candidatesTokenCount': 0,
                    'totalTokenCount': 310,
                    'cachedContentTokenCount': 100,
                  },
                };
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, dynamic>{
                'model': 'models/gemini-decision-2',
                'answers': <String, dynamic>{
                  'is_outage': <String, dynamic>{
                    'type': 'noul',
                    'noul': 0.97,
                    'confidence': 0.97,
                  },
                },
                ...usageSection,
              }),
            );
          await req.response.close();
        });

        final router = DecisionRouter(
          processEnvironment: const <String, String>{
            'GEMINI_API_KEY': 'gem-secret-key-999',
          },
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.gemini,
                modelName: 'models/gemini-decision-2',
              ),
              // Any ?key= query param MUST be stripped.
              baseUrl: 'http://127.0.0.1:${server.port}?key=should_be_stripped',
            ),
          ),
        );
        addTearDown(router.close);

        final req = DecisionRequest(
          model: const ModelIdentifier(
            provider: LlmProviderId.gemini,
            modelName: 'models/gemini-decision-2',
          ),
          stateText: 'Check return photo.',
          images: <DecisionImageInput>[
            DecisionImageInput(
              mimeType: 'image/png',
              bytes: _tinyPng,
              sourceLabel: 'photo.png',
            ),
          ],
          questions: const <DecisionQuestion>[
            DecisionPredicateQuestion(
              id: 'is_outage',
              instructions: 'Is damaged?',
              trueDescription: 'Cracked',
              falseDescription: 'Intact',
            ),
          ],
        );

        final res1 = await router.evaluate(req);
        final res2 = await router.evaluate(req);

        expect(res1.ok, isTrue);
        expect(res2.ok, isTrue);
        expect(capturedUris.first.path, '/v1beta/decisions');
        expect(capturedUris.first.queryParameters.containsKey('key'), isFalse);
        expect(capturedKeys, everyElement('gem-secret-key-999'));
        expect(capturedBodies.first['model'], 'gemini-decision-2');
        final inputParts = capturedBodies.first['input'] as List<dynamic>;
        expect((inputParts[0] as Map)['text'], 'Check return photo.');
        final inlineData =
            ((inputParts[1] as Map)['inline_data']) as Map<String, dynamic>;
        expect(inlineData['mime_type'], 'image/png');
        expect(inlineData['data'], base64Encode(_tinyPng));
        final qMap = (capturedBodies.first['questions'] as Map)['is_outage']
            as Map<String, dynamic>;
        expect(
          (qMap['criteria'] as Map)['true_description'],
          'Cracked',
        );
        expect(res1.response!.usage.promptTokens, 284);
        expect(res1.response!.usage.uncachedPromptTokens, 284);
        expect(res2.response!.usage.promptTokens, 310);
        expect(res2.response!.usage.cachedTokens, 100);
        expect(res2.response!.usage.uncachedPromptTokens, 210);
      },
    );

    test(
      'openai uses questions[]/answers[] Array with detail:"high", decodes probabilities arrays, and maps type:"refusal" to DECISION_REFUSAL',
      () async {
        Map<String, dynamic>? capturedBody;
        var returnRefusal = false;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          expect(req.uri.path, '/v1/decisions');
          expect(req.headers.value('authorization'), 'Bearer sk-openai-test');
          capturedBody = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;

          if (returnRefusal) {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'model': 'gpt-6-luna',
                  'answers': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'type': 'refusal',
                      'name': 'is_outage',
                      'refusal': 'Safety refusal',
                    },
                  ],
                }),
              );
            await req.response.close();
            return;
          }

          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, dynamic>{
                'model': 'gpt-6-luna',
                'answers': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'predicate',
                    'name': 'is_outage',
                    'probability': 0.94,
                  },
                  <String, dynamic>{
                    'type': 'choice',
                    'name': 'team',
                    'choice': 'sre',
                    'confidence': 0.91,
                    'probabilities': <Map<String, dynamic>>[
                      <String, dynamic>{'value': 'billing', 'probability': 0.09},
                      <String, dynamic>{'value': 'sre', 'probability': 0.91},
                    ],
                  },
                  <String, dynamic>{
                    'type': 'score',
                    'name': 'urgency',
                    'score': 1.85,
                    'confidence': 0.88,
                    'probabilities': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'value': 0,
                        'label': 'SHOULD_NOT_LEAK',
                        'probability': 0.03,
                      },
                      <String, dynamic>{
                        'value': 1,
                        'label': 'Soon',
                        'probability': 0.09,
                      },
                      <String, dynamic>{
                        'value': 2,
                        'label': 'Immediate',
                        'probability': 0.88,
                      },
                    ],
                  },
                ],
                'usage': <String, dynamic>{
                  'input_tokens': 812,
                  'input_tokens_details': <String, dynamic>{
                    'cached_tokens': 512,
                  },
                  'output_tokens': 0,
                  'total_tokens': 812,
                },
              }),
            );
          await req.response.close();
        });

        final router = DecisionRouter(
          processEnvironment: const <String, String>{
            'OPENAI_API_KEY': 'sk-openai-test',
          },
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.openai,
                modelName: 'gpt-6-luna',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
            ),
          ),
        );
        addTearDown(router.close);

        final res = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-6-luna',
            ),
            stateText: 'Evaluate screenshot.',
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/jpeg',
                bytes: _tinyPng,
                sourceLabel: 'ui.jpg',
              ),
            ],
            questions: _threePrimitiveQuestions(),
          ),
        );

        expect(res.ok, isTrue);
        final inputList = capturedBody!['input'] as List<dynamic>;
        final content =
            (inputList.first as Map<String, dynamic>)['content'] as List<dynamic>;
        final imgPart = content[1] as Map<String, dynamic>;
        expect(imgPart['type'], 'input_image');
        expect(imgPart['detail'], 'high');
        expect(
          imgPart['image_url'],
          'data:image/jpeg;base64,${base64Encode(_tinyPng)}',
        );
        final qArray = capturedBody!['questions'] as List<dynamic>;
        expect((qArray.first as Map)['type'], 'predicate');
        expect(
          (qArray.first as Map)['instructions'],
          contains('True when: Service is failing for users.'),
        );
        expect(res.response!.usage.promptTokens, 812);
        expect(res.response!.usage.cachedTokens, 512);
        expect(res.response!.usage.uncachedPromptTokens, 300);
        final scoreAns =
            res.response!.answers['urgency']! as DecisionScoreAnswer;
        expect(jsonEncode(scoreAns.toJson()), isNot(contains('SHOULD_NOT_LEAK')));

        returnRefusal = true;
        final refusalRes = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-6-luna',
            ),
            stateText: 'Trigger refusal.',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'is_outage', instructions: 'Test?'),
            ],
          ),
        );
        expect(refusalRes.ok, isFalse);
        expect(refusalRes.error!.reason, 'DECISION_REFUSAL');
        expect(refusalRes.error!.recoverable, isFalse);
      },
    );

    test(
      'openrouter handles state image_url array, p_true variant, list score probabilities, and costMicroUsd',
      () async {
        Map<String, dynamic>? capturedBody;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          expect(req.uri.path, '/api/v1/decisions');
          capturedBody = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, dynamic>{
                'model': 'liquid/d1.2',
                'answers': <String, dynamic>{
                  'matches': <String, dynamic>{
                    'type': 'noul',
                    'p_true': 0.965,
                    'refusal': false,
                  },
                  'wear': <String, dynamic>{
                    'type': 'score',
                    'score': 1.2,
                    'probabilities': <double>[0.1, 0.6, 0.3],
                  },
                },
                'usage': <String, dynamic>{
                  'prompt_tokens': 120,
                  'completion_tokens': 1,
                  'total_tokens': 121,
                  'cost': 0.000042,
                },
              }),
            );
          await req.response.close();
        });

        final router = DecisionRouter(
          processEnvironment: const <String, String>{
            'OPENROUTER_API_KEY': 'or-key-123',
          },
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.openRouter,
                modelName: 'liquid/d1.2',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}/api/v1',
            ),
          ),
        );
        addTearDown(router.close);

        final res = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openRouter,
              modelName: 'liquid/d1.2',
            ),
            stateText: 'Red bicycle.',
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/webp',
                bytes: _tinyPng,
                sourceLabel: 'bike.webp',
              ),
            ],
            questions: <DecisionQuestion>[
              const DecisionPredicateQuestion(
                id: 'matches',
                instructions: 'Matches listing?',
              ),
              DecisionScoreQuestion(
                id: 'wear',
                instructions: 'Wear level?',
                levels: const <DecisionScoreLevel>[
                  DecisionScoreLevel(label: 'New'),
                  DecisionScoreLevel(label: 'Light'),
                  DecisionScoreLevel(label: 'Heavy'),
                ],
              ),
            ],
          ),
        );

        expect(res.ok, isTrue);
        final stateArr = capturedBody!['state'] as List<dynamic>;
        expect(stateArr[0], 'Red bicycle.');
        expect(
          ((stateArr[1] as Map)['image_url'] as Map)['url'],
          'data:image/webp;base64,${base64Encode(_tinyPng)}',
        );
        final pred = res.response!.answers['matches']! as DecisionPredicateAnswer;
        expect(pred.probability, closeTo(0.965, 1e-9));
        final score = res.response!.answers['wear']! as DecisionScoreAnswer;
        expect(score.probabilities, <String, double>{
          '0': 0.1,
          '1': 0.6,
          '2': 0.3,
        });
        expect(res.response!.usage.costMicroUsd, 42);
      },
    );

    test(
      'openai-compat supports both systemone (+ Cloudflare result.answers unwrap) and openai_decisions dialects with isolated apiKeyEnv',
      () async {
        final capturedPaths = <String>[];
        final capturedAuth = <String?>[];

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          capturedPaths.add(req.uri.path);
          capturedAuth.add(req.headers.value('authorization'));
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;

          if (req.uri.path.endsWith('/systemone')) {
            expect(body['questions'], isA<Map<String, dynamic>>());
            // Wrap inside Cloudflare {"result": {"answers": ...}, "success": true}
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'success': true,
                  'result': <String, dynamic>{
                    'answers': <String, dynamic>{
                      'q1': <String, dynamic>{'type': 'noul', 'noul': 0.85},
                    },
                    'usage': <String, dynamic>{
                      'input_tokens': 50,
                      'output_tokens': 0,
                    },
                  },
                }),
              );
          } else {
            expect(req.uri.path, '/v1/decisions');
            expect(body['questions'], isA<List<dynamic>>());
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'answers': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'type': 'predicate',
                      'name': 'q1',
                      'probability': 0.72,
                    },
                  ],
                  'usage': <String, dynamic>{
                    'input_tokens': 60,
                    'output_tokens': 0,
                  },
                }),
              );
          }
          await req.response.close();
        });

        final env = const <String, String>{
          'OPENAI_COMPAT_API_KEY': 'chat-only-key-must-not-be-used',
          'TYPESAFE_API_KEY': 'typesafe-dedicated-key',
        };

        final systemOneRouter = DecisionRouter(
          processEnvironment: env,
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.openaiCompat,
                modelName: 'jev-latest',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
              apiKeyEnv: 'TYPESAFE_API_KEY',
              wireFormat: DecisionWireFormat.systemone,
            ),
          ),
        );
        addTearDown(systemOneRouter.close);

        final res1 = await systemOneRouter.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openaiCompat,
              modelName: 'jev-latest',
            ),
            stateText: 'SystemOne payload',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Pass?'),
            ],
          ),
        );
        expect(res1.ok, isTrue);
        expect(
          (res1.response!.answers['q1']! as DecisionPredicateAnswer).probability,
          closeTo(0.85, 1e-9),
        );

        final openAiDialectRouter = DecisionRouter(
          processEnvironment: env,
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.openaiCompat,
                modelName: 'litellm-decision',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
              apiKeyEnv: 'TYPESAFE_API_KEY',
              wireFormat: DecisionWireFormat.openaiDecisions,
            ),
          ),
        );
        addTearDown(openAiDialectRouter.close);

        final res2 = await openAiDialectRouter.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openaiCompat,
              modelName: 'litellm-decision',
            ),
            stateText: 'OpenAI Decisions dialect payload',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Pass?'),
            ],
          ),
        );
        expect(res2.ok, isTrue);
        expect(
          (res2.response!.answers['q1']! as DecisionPredicateAnswer).probability,
          closeTo(0.72, 1e-9),
        );
        expect(capturedPaths, <String>['/v1/systemone', '/v1/decisions']);
        expect(capturedAuth, everyElement('Bearer typesafe-dedicated-key'));
      },
    );

    test(
      'nous-portal fails fast with 0 HTTP calls and UNSUPPORTED_DECISION_PROVIDER (recoverable: false)',
      () async {
        var hits = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((HttpRequest req) async {
          hits++;
          req.response.statusCode = 200;
          await req.response.close();
        });

        final router = DecisionRouter(
          processEnvironment: const <String, String>{'NOUS_API_KEY': 'nous-k'},
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.nousPortal,
                modelName: 'Hermes-4-70B',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
            ),
          ),
        );
        addTearDown(router.close);

        final res = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.nousPortal,
              modelName: 'Hermes-4-70B',
            ),
            stateText: 'Should never hit HTTP.',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );

        expect(res.ok, isFalse);
        expect(res.error!.code, SyscallErrorCode.eprovider);
        expect(res.error!.reason, 'UNSUPPORTED_DECISION_PROVIDER');
        expect(res.error!.recoverable, isFalse);
        expect(hits, 0);
      },
    );

    test(
      'vision preflight rejects unsupported image MIME, non-vision Ollama/OpenAI models, and unknown-vision HTTP 400',
      () async {
        var systemoneHits = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          if (req.uri.path == '/api/show') {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'capabilities': <String>['decision'],
                }),
              );
            await req.response.close();
            return;
          }
          systemoneHits++;
          req.response
            ..statusCode = 400
            ..headers.contentType = ContentType.json
            ..write('{"error":"image input is not supported"}');
          await req.response.close();
        });

        final metadataClient = OllamaMetadataClient();
        addTearDown(metadataClient.close);

        final router = DecisionRouter(
          ollamaMetadataClient: metadataClient,
          processEnvironment: const <String, String>{
            'OPENAI_API_KEY': 'sk-test',
            'OPENROUTER_API_KEY': 'or-test',
          },
          modelsConfig: ModelsConfig(
            providers: <LlmProviderId, ProviderModelsConfig>{
              LlmProviderId.localOllama: ProviderModelsConfig(
                provider: LlmProviderId.localOllama,
                baseUrl: 'http://127.0.0.1:${server.port}',
              ),
              LlmProviderId.openai: ProviderModelsConfig(
                provider: LlmProviderId.openai,
                baseUrl: 'http://127.0.0.1:${server.port}/v1',
              ),
              LlmProviderId.openRouter: ProviderModelsConfig(
                provider: LlmProviderId.openRouter,
                baseUrl: 'http://127.0.0.1:${server.port}/api/v1',
              ),
            },
          ),
        );
        addTearDown(router.close);

        // 1. Disallowed MIME (audio/wav) -> EINVAL: INVALID_IMAGE_FORMAT, 0 HTTP.
        final badMimeRes = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd1-omni',
            ),
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'audio/wav',
                bytes: Uint8List.fromList(<int>[1, 2, 3]),
                sourceLabel: 'clip.wav',
              ),
            ],
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Audio?'),
            ],
          ),
        );
        expect(badMimeRes.ok, isFalse);
        expect(badMimeRes.error!.reason, 'INVALID_IMAGE_FORMAT');
        expect(badMimeRes.error!.recoverable, isFalse);

        // 2. Ollama model without 'vision' in /api/show -> VISION_NOT_SUPPORTED, 0 /v1/systemone hits.
        final ollamaNoVision = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'nimble',
            ),
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/png',
                bytes: _tinyPng,
                sourceLabel: 'a.png',
              ),
            ],
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(ollamaNoVision.ok, isFalse);
        expect(ollamaNoVision.error!.reason, 'VISION_NOT_SUPPORTED');
        expect(ollamaNoVision.error!.recoverable, isFalse);
        expect(systemoneHits, 0);

        // 3. OpenAI static non-vision model -> VISION_NOT_SUPPORTED, 0 HTTP.
        final openAiNoVision = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-3.5-turbo',
            ),
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/png',
                bytes: _tinyPng,
                sourceLabel: 'a.png',
              ),
            ],
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(openAiNoVision.ok, isFalse);
        expect(openAiNoVision.error!.reason, 'VISION_NOT_SUPPORTED');
        expect(openAiNoVision.error!.recoverable, isFalse);
        expect(systemoneHits, 0);

        // 4. OpenRouter unknown vision + HTTP 400 -> VISION_NOT_SUPPORTED (recoverable: false).
        final openRouterNoVision = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openRouter,
              modelName: 'typesafe/jev-1.16',
            ),
            images: <DecisionImageInput>[
              DecisionImageInput(
                mimeType: 'image/png',
                bytes: _tinyPng,
                sourceLabel: 'a.png',
              ),
            ],
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(openRouterNoVision.ok, isFalse);
        expect(openRouterNoVision.error!.reason, 'VISION_NOT_SUPPORTED');
        expect(openRouterNoVision.error!.recoverable, isFalse);
        expect(systemoneHits, 1);
      },
    );
  });

  group('SSRF guard, SecretRedactor, and Queue chunk arbitration ([D-3005])', () {
    test(
      'DecisionBaseUrlValidator blocks disallowed schemes, userInfo, 0.0.0.0/[::], metadata/link-local/multicast, and DNS rebinding; allows loopback/LAN/public',
      () async {
        final validator = DecisionBaseUrlValidator(
          dnsLookup: (String host) async {
            if (host == 'rebinding.test') {
              return <InternetAddress>[
                InternetAddress('127.0.0.1'),
                InternetAddress('93.184.216.34'),
              ];
            }
            if (host == 'public.example.com') {
              return <InternetAddress>[InternetAddress('93.184.216.34')];
            }
            return <InternetAddress>[InternetAddress('127.0.0.1')];
          },
        );

        for (final badScheme in const <String>[
          'ftp://example.com/v1',
          'file:///etc/passwd',
          'gopher://127.0.0.1:70/',
          'example.com/v1',
        ]) {
          final r = await validator.validate(badScheme);
          expect(r.ok, isFalse, reason: badScheme);
          expect(r.error!.code, SyscallErrorCode.eacces);
          expect(r.error!.reason, 'DISALLOWED_URL_SCHEME');
          expect(r.error!.recoverable, isFalse);
        }

        final userInfoRes =
            await validator.validate('http://user:pass@127.0.0.1:8000/v1');
        expect(userInfoRes.ok, isFalse);
        expect(userInfoRes.error!.reason, 'DISALLOWED_URL_USERINFO');

        for (final blockedIp in const <String>[
          'http://0.0.0.0:8000/v1',
          'http://0.0.0.1:8000/v1',
          'http://[::]:8000/v1',
          'http://169.254.169.254/latest/meta-data',
          'http://[fe80::1]:8000/v1',
          'http://224.0.0.1:8000/v1',
          'http://rebinding.test:8000/v1',
        ]) {
          final r = await validator.validate(blockedIp);
          expect(r.ok, isFalse, reason: blockedIp);
          expect(r.error!.code, SyscallErrorCode.eacces);
          expect(r.error!.reason, 'SSRF_BLOCKED_ADDRESS');
          expect(r.error!.recoverable, isFalse);
        }

        // Allowed: loopback, RFC 1918 LAN, public global IP.
        for (final allowed in const <String>[
          'http://127.0.0.1:11434/v1',
          'http://192.168.0.5:11434/v1',
          'https://public.example.com/v1',
        ]) {
          final r = await validator.validate(allowed);
          expect(r.ok, isTrue, reason: allowed);
        }
      },
    );

    test(
      'custom baseUrl http://0.0.0.0:<port> is blocked BEFORE loopback rewrite, while env OLLAMA_HOST=0.0.0.0:<port> is allowed after normalization',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        var hits = 0;
        server.listen((HttpRequest req) async {
          hits++;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, dynamic>{
                'answers': <String, dynamic>{
                  'q1': <String, dynamic>{'type': 'noul', 'noul': 0.5},
                },
              }),
            );
          await req.response.close();
        });

        // 1. Custom models.json baseUrl with 0.0.0.0 MUST be rejected with 0 HTTP.
        final customRouter = DecisionRouter(
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.localOllama,
                modelName: 'd3:4b',
              ),
              baseUrl: 'http://0.0.0.0:${server.port}',
            ),
          ),
        );
        addTearDown(customRouter.close);

        final blocked = await customRouter.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd3:4b',
            ),
            stateText: 'test',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(blocked.ok, isFalse);
        expect(blocked.error!.reason, 'SSRF_BLOCKED_ADDRESS');
        expect(hits, 0);

        // 2. Non-custom env OLLAMA_HOST=0.0.0.0:<port> normalizes to 127.0.0.1 and succeeds.
        final envRouter = DecisionRouter(
          processEnvironment: <String, String>{
            'OLLAMA_HOST': '0.0.0.0:${server.port}',
          },
          modelsConfig: ModelsConfig(
            decision: const DecisionModelConfig(
              model: ModelIdentifier(
                provider: LlmProviderId.localOllama,
                modelName: 'd3:4b',
              ),
            ),
          ),
        );
        addTearDown(envRouter.close);

        final allowed = await envRouter.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd3:4b',
            ),
            stateText: 'test',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(allowed.ok, isTrue);
        expect(hits, 1);
      },
    );

    test(
      'HTTP 302 redirect is blocked without following (followRedirects=false) and API key is redacted from error messages',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        var mode = 'redirect';
        server.listen((HttpRequest req) async {
          if (mode == 'redirect') {
            req.response
              ..statusCode = 302
              ..headers.set('location', 'http://169.254.169.254/latest/meta-data');
            await req.response.close();
            return;
          }
          req.response
            ..statusCode = 401
            ..headers.contentType = ContentType.json
            ..write('Invalid key: sk-super-secret-value-987654');
          await req.response.close();
        });

        final redactor = SecretRedactor();
        final router = DecisionRouter(
          redactor: redactor,
          processEnvironment: const <String, String>{
            'OPENAI_API_KEY': 'sk-super-secret-value-987654',
          },
          modelsConfig: ModelsConfig(
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.openai,
                modelName: 'gpt-6-luna',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
            ),
          ),
        );
        addTearDown(router.close);

        final redirectRes = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-6-luna',
            ),
            stateText: 'test',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(redirectRes.ok, isFalse);
        expect(redirectRes.error!.code, SyscallErrorCode.eacces);
        expect(redirectRes.error!.reason, 'SSRF_REDIRECT_BLOCKED');
        expect(redirectRes.error!.recoverable, isFalse);

        mode = 'auth_error';
        final authRes = await router.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-6-luna',
            ),
            stateText: 'test',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Ok?'),
            ],
          ),
        );
        expect(authRes.ok, isFalse);
        expect(authRes.error!.reason, 'AUTH_FAILED');
        expect(
          authRes.error!.message,
          isNot(contains('sk-super-secret-value-987654')),
        );
      },
    );

    test(
      'ProviderExecutionQueue isolates remote Decision bucket, shares local GPU bucket, releases lease between chunks for high-priority preemption, and preserves accumulatedUsage on Fail-Closed partial failure',
      () async {
        // 1. Bucket separation & applyModelsConfig sync.
        final queue = ProviderExecutionQueue();
        final remoteDecisionCfg = DecisionModelConfig(
          model: const ModelIdentifier(
            provider: LlmProviderId.openaiCompat,
            modelName: 'jev-latest',
          ),
          baseUrl: 'https://api.typesafe.ai/v1',
          maxConcurrency: 3,
        );
        final remoteModelsCfg = ModelsConfig(
          providers: <LlmProviderId, ProviderModelsConfig>{
            LlmProviderId.openaiCompat: ProviderModelsConfig(
              provider: LlmProviderId.openaiCompat,
              baseUrl: 'http://127.0.0.1:8080/v1',
            ),
          },
          decision: remoteDecisionCfg,
        );
        queue.applyModelsConfig(remoteModelsCfg);
        final remoteSpec = ProviderExecutionQueue.resolveDecisionQueueBucket(
          decision: remoteDecisionCfg,
          modelsConfig: remoteModelsCfg,
        );
        expect(remoteSpec.isDedicated, isTrue);
        expect(
          remoteSpec.bucketId,
          'decision:openai-compat:https://api.typesafe.ai:443',
        );
        expect(
          queue.snapshotStatus()[remoteSpec.bucketId]?.maxConcurrent,
          3,
        );

        final sharedLocalSpec = ProviderExecutionQueue.resolveDecisionQueueBucket(
          decision: const DecisionModelConfig(
            model: ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd3:4b',
            ),
          ),
        );
        expect(sharedLocalSpec.isDedicated, isFalse);
        expect(sharedLocalSpec.bucketId, 'local-ollama');

        // 2. Per-chunk lease release allows high-priority preemption between chunk 1 and chunk 2.
        final chunk1Entered = Completer<void>();
        final releaseChunk1 = Completer<void>();
        final events = <String>[];
        var chunkCounter = 0;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          chunkCounter++;
          final currentChunk = chunkCounter;
          events.add('chunk_$currentChunk');
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          final qMap = body['questions'] as Map<String, dynamic>;

          if (currentChunk == 1 && !chunk1Entered.isCompleted) {
            chunk1Entered.complete();
            await releaseChunk1.future;
          }

          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, dynamic>{
                'answers': <String, dynamic>{
                  for (final key in qMap.keys)
                    key: <String, dynamic>{'type': 'noul', 'noul': 0.8},
                },
                'usage': <String, dynamic>{
                  'input_tokens': 100,
                  'output_tokens': 0,
                },
              }),
            );
          await req.response.close();
        });

        final localQueue = ProviderExecutionQueue();
        final localRouter = DecisionRouter(
          executionQueue: localQueue,
          modelsConfig: ModelsConfig(
            providers: <LlmProviderId, ProviderModelsConfig>{
              LlmProviderId.localOllama: ProviderModelsConfig(
                provider: LlmProviderId.localOllama,
                baseUrl: 'http://127.0.0.1:${server.port}',
              ),
            },
            decision: DecisionModelConfig(
              model: const ModelIdentifier(
                provider: LlmProviderId.localOllama,
                modelName: 'd3:4b',
              ),
              baseUrl: 'http://127.0.0.1:${server.port}',
              maxQuestionsPerCall: 2,
            ),
          ),
        );
        addTearDown(localRouter.close);

        final evalFuture = localRouter.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd3:4b',
            ),
            stateText: 'Chunked evaluation test',
            priority: ExecutionPriority.low,
            questions: List<DecisionQuestion>.generate(
              4,
              (i) => DecisionPredicateQuestion(
                id: 'q$i',
                instructions: 'Question $i?',
              ),
            ),
          ),
        );

        await chunk1Entered.future;
        // Enqueue a high-priority chat call on the same single-slot local-ollama bucket.
        final highPrioFuture = localQueue
            .acquire(
              providerId: 'local-ollama',
              priority: ExecutionPriority.high,
            )
            .then((lease) {
          events.add('high_prio_acquired');
          lease.release();
        });
        releaseChunk1.complete();

        final evalRes = await evalFuture;
        await highPrioFuture;

        expect(evalRes.ok, isTrue);
        expect(evalRes.httpRequests, 2);
        expect(evalRes.response!.answers.length, 4);
        expect(evalRes.response!.usage.totalTokens, 200);
        // High-priority request MUST preempt between chunk 1 and chunk 2.
        expect(
          events,
          <String>['chunk_1', 'high_prio_acquired', 'chunk_2'],
        );

        // 3. Fail-Closed on chunk 2 quota check preserves chunk 1 accumulatedUsage.
        chunkCounter = 0;
        final failClosedRes = await localRouter.evaluate(
          DecisionRequest(
            model: const ModelIdentifier(
              provider: LlmProviderId.localOllama,
              modelName: 'd3:4b',
            ),
            stateText: 'Quota exhaustion between chunks',
            beforeChunkQuotaCheck: (DecisionUsage acc) {
              if (acc.totalTokens >= 100) {
                return const SyscallError(
                  code: SyscallErrorCode.edquot,
                  reason: 'TOKEN_QUOTA_EXCEEDED',
                  message: 'Quota exceeded before chunk 2.',
                  recoverable: false,
                );
              }
              return null;
            },
            questions: List<DecisionQuestion>.generate(
              4,
              (i) => DecisionPredicateQuestion(
                id: 'q$i',
                instructions: 'Question $i?',
              ),
            ),
          ),
        );
        expect(failClosedRes.ok, isFalse);
        expect(failClosedRes.response, isNull);
        expect(failClosedRes.error!.code, SyscallErrorCode.edquot);
        expect(failClosedRes.httpRequests, 1);
        expect(failClosedRes.accumulatedUsage.totalTokens, 100);
      },
    );

    test(
      'dynamic openai-compat supports systemone & openai_decisions dialects, providerBaseUrls, apiKeyEnv + SecretRedactor, SSRF block, and redirect block ([D-3206])',
      () async {
        final capturedPaths = <String>[];
        final capturedAuth = <String?>[];
        var returnRedirect = false;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          capturedPaths.add(req.uri.path);
          capturedAuth.add(req.headers.value('authorization'));
          if (returnRedirect) {
            req.response
              ..statusCode = 302
              ..headers.set('location', 'http://169.254.169.254/latest/meta-data');
            await req.response.close();
            return;
          }
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          if (req.uri.path.endsWith('/systemone')) {
            expect(body['questions'], isA<Map<String, dynamic>>());
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'answers': <String, dynamic>{
                    'q1': <String, dynamic>{'type': 'noul', 'noul': 0.88},
                  },
                  'usage': <String, dynamic>{
                    'input_tokens': 40,
                    'output_tokens': 0,
                  },
                }),
              );
          } else {
            expect(req.uri.path, '/v1/decisions');
            expect(body['questions'], isA<List<dynamic>>());
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'answers': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'type': 'predicate',
                      'name': 'q1',
                      'probability': 0.61,
                    },
                  ],
                  'usage': <String, dynamic>{
                    'input_tokens': 45,
                    'output_tokens': 0,
                  },
                }),
              );
          }
          await req.response.close();
        });

        final dynProvider = LlmProviderId.tryParse('my-vllm')!;
        final modelsConfig = ModelsConfig(
          providers: <LlmProviderId, ProviderModelsConfig>{
            dynProvider: ProviderModelsConfig(
              provider: dynProvider,
              type: 'openai-compat',
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
              apiKeyEnv: 'MY_VLLM_DECISION_KEY',
              isLocal: true,
            ),
          },
          decision: DecisionModelConfig(
            model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
            wireFormat: DecisionWireFormat.systemone,
          ),
        );

        final redactor = SecretRedactor();
        final router = DecisionRouter(
          modelsConfig: modelsConfig,
          redactor: redactor,
          processEnvironment: const <String, String>{
            'MY_VLLM_DECISION_KEY': 'dyn-decision-secret-xyz',
          },
        );
        addTearDown(router.close);

        // 1. systemone dialect with provider-level apiKeyEnv fallback & SecretRedactor registration.
        final sysRes = await router.evaluate(
          DecisionRequest(
            model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
            stateText: 'Check patch.',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is safe?'),
            ],
          ),
        );
        expect(sysRes.ok, isTrue);
        expect(
          (sysRes.response!.answers['q1']! as DecisionPredicateAnswer).probability,
          closeTo(0.88, 1e-9),
        );
        expect(capturedPaths.last, '/v1/systemone');
        expect(capturedAuth.last, 'Bearer dyn-decision-secret-xyz');
        expect(
          redactor.redactString('leak dyn-decision-secret-xyz'),
          isNot(contains('dyn-decision-secret-xyz')),
        );

        // 2. openai_decisions dialect + providerBaseUrls override.
        final arrayRouter = DecisionRouter(
          modelsConfig: ModelsConfig(
            providers: <LlmProviderId, ProviderModelsConfig>{
              dynProvider: ProviderModelsConfig(
                provider: dynProvider,
                type: 'openai-compat',
                apiKeyEnv: 'MY_VLLM_DECISION_KEY',
              ),
            },
            decision: DecisionModelConfig(
              model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
              wireFormat: DecisionWireFormat.openaiDecisions,
            ),
          ),
          providerBaseUrls: <String, String>{
            'my-vllm': 'http://127.0.0.1:${server.port}/v1',
          },
          processEnvironment: const <String, String>{
            'MY_VLLM_DECISION_KEY': 'dyn-decision-secret-xyz',
          },
        );
        addTearDown(arrayRouter.close);

        final arrRes = await arrayRouter.evaluate(
          DecisionRequest(
            model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
            stateText: 'Check patch array.',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is safe?'),
            ],
          ),
        );
        expect(arrRes.ok, isTrue);
        expect(
          (arrRes.response!.answers['q1']! as DecisionPredicateAnswer).probability,
          closeTo(0.61, 1e-9),
        );
        expect(capturedPaths.last, '/v1/decisions');

        // 3. HTTP 302 redirect is blocked (followRedirects = false).
        returnRedirect = true;
        final redirRes = await router.evaluate(
          DecisionRequest(
            model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
            stateText: 'Redirect test.',
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is safe?'),
            ],
          ),
        );
        expect(redirRes.ok, isFalse);
        expect(redirRes.error!.reason, 'SSRF_REDIRECT_BLOCKED');

        // 4. SSRF blocks 0.0.0.0 and metadata IP with 0 HTTP.
        final ssrfZero = await router.evaluate(
          DecisionRequest(
            model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
            stateText: 'SSRF 0.0.0.0',
            decisionConfig: DecisionModelConfig(
              model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
              baseUrl: 'http://0.0.0.0:${server.port}/v1',
            ),
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is safe?'),
            ],
          ),
        );
        expect(ssrfZero.ok, isFalse);
        expect(ssrfZero.error!.code, SyscallErrorCode.eacces);

        final ssrfMeta = await router.evaluate(
          DecisionRequest(
            model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
            stateText: 'SSRF metadata',
            decisionConfig: DecisionModelConfig(
              model: ModelIdentifier(provider: dynProvider, modelName: 'judge-v1'),
              baseUrl: 'http://169.254.169.254/v1',
            ),
            questions: const <DecisionQuestion>[
              DecisionPredicateQuestion(id: 'q1', instructions: 'Is safe?'),
            ],
          ),
        );
        expect(ssrfMeta.ok, isFalse);
        expect(ssrfMeta.error!.code, SyscallErrorCode.eacces);
      },
    );
  });
}
