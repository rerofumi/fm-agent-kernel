import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

void main() {
  group('ModelsConfig top-level "decision" schema [D-3001]', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('decision_models_cfg_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test('preserves backwards compatibility for ModelsConfig({providers}) with default decision == null', () {
      final cfg = ModelsConfig(
        providers: <LlmProviderId, ProviderModelsConfig>{
          LlmProviderId.openai: ProviderModelsConfig(
            provider: LlmProviderId.openai,
            enable: false,
          ),
        },
      );
      expect(cfg.decision, isNull);
      expect(cfg.forProvider(LlmProviderId.openai).enable, isFalse);
      expect(ModelsConfig.defaults().decision, isNull);
    });

    test('parses shorthand string form and supports omitted "providers" key', () {
      final result = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': 'local-ollama/d3:4b',
        }),
      );

      expect(result.hasWarnings, isFalse);
      expect(result.config.decision, isNotNull);
      final decision = result.config.decision!;
      expect(decision.enable, isTrue);
      expect(decision.model.provider, equals(LlmProviderId.localOllama));
      expect(decision.model.modelName, equals('d3:4b'));
      expect(decision.model.canonicalId, equals('local-ollama/d3:4b'));
      expect(decision.baseUrl, isNull);
      expect(decision.apiKeyEnv, isNull);
      expect(decision.wireFormat, equals(DecisionWireFormat.auto));
      expect(
        decision.effectiveOpenAiCompatWireFormat,
        equals(DecisionWireFormat.systemone),
      );
      expect(decision.maxQuestionsPerCall, isNull);
      expect(decision.maxConcurrency, isNull);

      // Omitting "providers" keeps default provider settings intact.
      for (final provider in LlmProviderId.values) {
        final pCfg = result.config.forProvider(provider);
        expect(pCfg.enable, isTrue);
        expect(pCfg.autoFetch, isTrue);
        expect(pCfg.models, isEmpty);
      }
    });

    test('parses detailed object form and resolves wireFormat dialects', () {
      final result = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{
            'enable': true,
            'model': 'openai-compat/jev-latest',
            'baseUrl': '  https://api.typesafe.ai/v1  ',
            'apiKeyEnv': 'TYPESAFE_API_KEY',
            'wireFormat': 'systemone',
            'maxQuestionsPerCall': 64,
            'maxConcurrency': 2,
          },
        }),
      );

      expect(result.hasWarnings, isFalse);
      final decision = result.config.decision;
      expect(decision, isNotNull);
      expect(decision!.enable, isTrue);
      expect(decision.model.provider, equals(LlmProviderId.openaiCompat));
      expect(decision.model.modelName, equals('jev-latest'));
      expect(decision.baseUrl, equals('https://api.typesafe.ai/v1'));
      expect(decision.apiKeyEnv, equals('TYPESAFE_API_KEY'));
      expect(decision.wireFormat, equals(DecisionWireFormat.systemone));
      expect(
        decision.effectiveOpenAiCompatWireFormat,
        equals(DecisionWireFormat.systemone),
      );
      expect(decision.maxQuestionsPerCall, equals(64));
      expect(decision.maxConcurrency, equals(2));

      final openaiDialect = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{
            'model': 'openai-compat/litellm-decision',
            'wireFormat': 'openai_decisions',
          },
        }),
      );
      expect(openaiDialect.hasWarnings, isFalse);
      expect(
        openaiDialect.config.decision!.wireFormat,
        equals(DecisionWireFormat.openaiDecisions),
      );
      expect(
        openaiDialect.config.decision!.effectiveOpenAiCompatWireFormat,
        equals(DecisionWireFormat.openaiDecisions),
      );
      expect(
        DecisionWireFormat.tryParse('AUTO'),
        equals(DecisionWireFormat.auto),
      );
      expect(
        DecisionWireFormat.tryParse('openai_decisions'),
        equals(DecisionWireFormat.openaiDecisions),
      );
      expect(DecisionWireFormat.tryParse('unknown'), isNull);
    });

    test('continues parsing "decision" even when "providers" is malformed', () {
      final result = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'providers': <String>['not-a-map'],
          'decision': 'gemini/gemini-decision-2',
        }),
      );

      expect(result.warnings, hasLength(1));
      expect(result.warnings.first, contains('"providers"'));
      expect(result.config.decision, isNotNull);
      expect(
        result.config.decision!.model.canonicalId,
        equals('gemini/gemini-decision-2'),
      );
    });

    test('rejects raw API keys/secrets in "decision" object without leaking secret values into warnings', () {
      const secretKeys = <String>[
        'apiKey',
        'API_KEY',
        'token',
        'access_token',
        'secret',
        'Authorization',
        'bearer',
      ];
      const rawSecretValue = 'sk-super-secret-value-must-not-leak-987654321';

      for (final forbiddenKey in secretKeys) {
        final result = ModelsConfig.parseJsonString(
          jsonEncode(<String, dynamic>{
            'decision': <String, dynamic>{
              'model': 'openai-compat/jev-latest',
              'baseUrl': 'https://api.typesafe.ai/v1',
              forbiddenKey: rawSecretValue,
            },
          }),
        );

        expect(
          result.config.decision,
          isNull,
          reason: 'Key "$forbiddenKey" must disable decision Fail-Safe.',
        );
        expect(result.warnings, isNotEmpty);
        expect(
          result.warnings.join('\n'),
          contains('RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON'),
        );
        expect(
          result.warnings.join('\n'),
          isNot(contains(rawSecretValue)),
          reason: 'Raw secret value must never be echoed into warnings.',
        );
      }
    });

    test('fails safe with structured warnings on malformed "decision" fields without throwing', () {
      // Invalid shorthand model string
      final badShort = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{'decision': 'unknown-provider/d3:4b'}),
      );
      expect(badShort.config.decision, isNull);
      expect(badShort.warnings.single, contains('INVALID_DECISION_MODEL'));

      // Non-string / non-map top-level decision
      final badType = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{'decision': <String>['local-ollama/d3:4b']}),
      );
      expect(badType.config.decision, isNull);
      expect(badType.warnings.single, contains('INVALID_DECISION_CONFIG'));

      // Explicit disable without model -> silent null (no warning)
      final explicitDisabled = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{'enable': false},
        }),
      );
      expect(explicitDisabled.config.decision, isNull);
      expect(explicitDisabled.hasWarnings, isFalse);

      // Non-bool enable
      final badEnable = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{
            'enable': 'yes',
            'model': 'local-ollama/d3:4b',
          },
        }),
      );
      expect(badEnable.config.decision, isNull);
      expect(badEnable.warnings.single, contains('INVALID_DECISION_CONFIG'));

      // Missing model when enabled
      final missingModel = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{'enable': true},
        }),
      );
      expect(missingModel.config.decision, isNull);
      expect(missingModel.warnings.single, contains('INVALID_DECISION_MODEL'));

      // Invalid apiKeyEnv (accidentally pasted raw key)
      const pastedKey = 'sk-proj-secret-mistaken-for-env-name';
      final badEnvName = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{
            'model': 'openai/gpt-6-luna',
            'apiKeyEnv': pastedKey,
          },
        }),
      );
      expect(badEnvName.config.decision, isNull);
      expect(
        badEnvName.warnings.single,
        contains('INVALID_DECISION_API_KEY_ENV'),
      );
      expect(badEnvName.warnings.single, isNot(contains(pastedKey)));

      // Invalid wireFormat
      final badWire = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{
            'model': 'openai-compat/jev-latest',
            'wireFormat': 'invalid_dialect',
          },
        }),
      );
      expect(badWire.config.decision, isNull);
      expect(
        badWire.warnings.single,
        contains('INVALID_DECISION_WIRE_FORMAT'),
      );

      // Out-of-range maxQuestionsPerCall & maxConcurrency fall back to null while keeping decision enabled
      final outOfRangeLimits = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'decision': <String, dynamic>{
            'model': 'local-ollama/d3:4b',
            'maxQuestionsPerCall': 1001,
            'maxConcurrency': 0,
          },
        }),
      );
      expect(outOfRangeLimits.config.decision, isNotNull);
      expect(outOfRangeLimits.config.decision!.maxQuestionsPerCall, isNull);
      expect(outOfRangeLimits.config.decision!.maxConcurrency, isNull);
      expect(outOfRangeLimits.warnings, hasLength(2));
    });

    test('inherits 4-level precedence (sessionCwd > inferredMainRepoRoot > agentHomeDir > currentDir)', () {
      final mainRepo = Directory(p.join(tempRoot.path, 'repo'))..createSync();
      final isolatedWs = Directory(
        p.join(mainRepo.path, '.agent_os', 'ws', 'ws-task-1'),
      )..createSync(recursive: true);
      final agentHome = Directory(p.join(tempRoot.path, 'agent_home'))
        ..createSync();
      final currentDir = Directory(p.join(tempRoot.path, 'current'))
        ..createSync();

      void writeModelsJson(Directory root, String decisionModel) {
        final dir = Directory(p.join(root.path, '.agent_os'))
          ..createSync(recursive: true);
        File(p.join(dir.path, 'models.json')).writeAsStringSync(
          jsonEncode(<String, dynamic>{'decision': decisionModel}),
        );
      }

      // Level 4: currentDir
      writeModelsJson(currentDir, 'local-ollama/d3:4b');
      final r4 = ModelsConfigLoader(
        sessionCwd: isolatedWs.path,
        agentHomeDir: agentHome.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        r4.config.decision!.model.canonicalId,
        equals('local-ollama/d3:4b'),
      );

      // Level 3: agentHomeDir overrides currentDir
      writeModelsJson(agentHome, 'gemini/gemini-decision-1');
      final r3 = ModelsConfigLoader(
        sessionCwd: isolatedWs.path,
        agentHomeDir: agentHome.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        r3.config.decision!.model.canonicalId,
        equals('gemini/gemini-decision-1'),
      );

      // Level 2: inferredMainRepoRoot overrides agentHomeDir
      writeModelsJson(mainRepo, 'openrouter/liquid/d1.2');
      final r2 = ModelsConfigLoader(
        sessionCwd: isolatedWs.path,
        agentHomeDir: agentHome.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        r2.config.decision!.model.canonicalId,
        equals('openrouter/liquid/d1.2'),
      );

      // Level 1: sessionCwd overrides inferredMainRepoRoot
      writeModelsJson(isolatedWs, 'openai/gpt-6-luna');
      final r1 = ModelsConfigLoader(
        sessionCwd: isolatedWs.path,
        agentHomeDir: agentHome.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        r1.config.decision!.model.canonicalId,
        equals('openai/gpt-6-luna'),
      );
    });

    test('coexists independently with chat providers.openai-compat and autoFetch: false allowlists', () async {
      final loadResult = ModelsConfig.parseJsonString(
        jsonEncode(<String, dynamic>{
          'providers': <String, dynamic>{
            'local-ollama': <String, dynamic>{
              'autoFetch': false,
              'models': <String>['gemma4:12b'],
            },
            'openai-compat': <String, dynamic>{
              'enable': true,
              'autoFetch': false,
              'baseUrl': 'http://127.0.0.1:8080/v1',
              'models': <String>['qwen3-coder-30b'],
            },
          },
          'decision': <String, dynamic>{
            'model': 'openai-compat/jev-latest',
            'baseUrl': 'https://api.typesafe.ai/v1',
            'apiKeyEnv': 'TYPESAFE_API_KEY',
            'wireFormat': 'systemone',
          },
        }),
      );

      expect(loadResult.hasWarnings, isFalse);
      final cfg = loadResult.config;

      // Chat openai-compat remains pointing to local llama-server.
      expect(
        cfg.forProvider(LlmProviderId.openaiCompat).baseUrl,
        equals('http://127.0.0.1:8080/v1'),
      );
      // Decision openai-compat has its own independent endpoint and apiKeyEnv.
      expect(cfg.decision!.baseUrl, equals('https://api.typesafe.ai/v1'));
      expect(cfg.decision!.apiKeyEnv, equals('TYPESAFE_API_KEY'));
      expect(cfg.decision!.model.canonicalId, equals('openai-compat/jev-latest'));

      // Chat catalog resolution does not include the decision model and makes 0 HTTP calls.
      var httpCalls = 0;
      final policy = ModelPolicy(
        config: cfg,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{},
          currentDirectoryPath: tempRoot.path,
        ),
      );
      final service = ModelCatalogService(
        httpClient: MockClient((_) async {
          httpCalls++;
          return http.Response('{}', 200);
        }),
      );
      final options = await service.resolveOptions(policy);
      expect(httpCalls, equals(0));
      expect(
        options.map((e) => e.id).toList(),
        equals(<String>[
          'local-ollama/gemma4:12b',
          'openai-compat/qwen3-coder-30b',
        ]),
      );
      expect(
        options.any((e) => e.id.contains('jev-latest')),
        isFalse,
      );
    });
  });

  group('ModelFamilyCatalog & ModelCatalogService Decision non-pollution [D-3002]', () {
    test('excludes Decision-only model families while preserving chat models and dual-purpose gpt-6-luna', () {
      const excluded = <String>[
        'd3:4b',
        'd3',
        'd3-2b',
        'd1',
        'liquid/d1.2',
        'd1-omni',
        'd1-ultra',
        'clef',
        'clef-flash',
        'cloudflare/clef-flash',
        'jev',
        'jev-latest',
        'typesafe/jev-1.16',
        'nimble',
        'tev1:0.8b',
        'gemini-decision-1',
        'models/gemini-decision-2',
        'gemini-decision-latest',
        'autotrust',
        'autotrust-v1',
      ];
      for (final modelId in excluded) {
        expect(
          ModelFamilyCatalog.isExcludedDecisionOnlyFamily(modelId),
          isTrue,
          reason: '$modelId must be excluded from chat catalogs.',
        );
      }

      const preserved = <String>[
        'gpt-6-luna',
        'gpt-5.4',
        'gpt-4.1',
        'deepseek-r1',
        'gemma4:12b',
        'qwen3.8:27b',
        'gemini-2.5-flash',
        'anthropic/claude-sonnet-4',
      ];
      for (final modelId in preserved) {
        expect(
          ModelFamilyCatalog.isExcludedDecisionOnlyFamily(modelId),
          isFalse,
          reason: '$modelId must NOT be excluded as Decision-only.',
        );
      }

      // OpenAI dual-purpose gpt-6-luna remains allowed in OpenAI chat catalog.
      expect(
        ModelFamilyCatalog.isExcludedNonChatOpenAiFamily('gpt-6-luna'),
        isFalse,
      );
      // Future OpenAI Decision-only family would be excluded.
      expect(
        ModelFamilyCatalog.isExcludedNonChatOpenAiFamily('d3-2b'),
        isTrue,
      );
    });

    test('reports static vision capability true for gemini-decision-* models', () {
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.gemini,
          'gemini-decision-1',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.gemini,
          'gemini-decision-2',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.gemini,
          'models/gemini-decision-2',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.openai,
          'gpt-6-luna',
        ),
        isTrue,
      );
    });

    test('filters Decision-only models across provider catalog parsers while keeping gpt-6-luna', () async {
      final client = MockClient((request) async {
        final host = request.url.host;
        if (host == 'ollama-local.test') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'models': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'gemma4:12b',
                  'capabilities': <String>['completion'],
                },
                <String, dynamic>{
                  'name': 'd3:4b',
                  'capabilities': <String>['decision'],
                },
                // Fallback without capabilities field
                <String, dynamic>{'name': 'tev1:0.8b'},
                <String, dynamic>{'name': 'd1-omni:latest'},
              ],
            }),
            200,
          );
        }
        if (host == 'openrouter.test') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'anthropic/claude-sonnet-4',
                  'architecture': <String, dynamic>{
                    'output_modalities': <String>['text'],
                  },
                },
                <String, dynamic>{
                  'id': 'liquid/d1.2',
                  'architecture': <String, dynamic>{
                    'output_modalities': <String>['decision'],
                  },
                },
                // Fallback without architecture.output_modalities
                <String, dynamic>{'id': 'typesafe/jev-1.16'},
              ],
            }),
            200,
          );
        }
        if (host == 'openai.test') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'id': 'gpt-6-luna'},
                <String, dynamic>{'id': 'gpt-4.1'},
                <String, dynamic>{'id': 'jev-latest'},
              ],
            }),
            200,
          );
        }
        if (host == 'gemini.test') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'models': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'models/gemini-2.5-flash',
                  'supportedGenerationMethods': <String>['generateContent'],
                },
                <String, dynamic>{
                  'name': 'models/gemini-decision-2',
                  'supportedGenerationMethods': <String>['decide'],
                },
              ],
            }),
            200,
          );
        }
        if (host == 'nous.test') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'id': 'hermes-3-llama-3.1-70b'},
                <String, dynamic>{'id': 'clef-flash'},
                <String, dynamic>{'id': 'nimble'},
              ],
            }),
            200,
          );
        }
        if (host == 'compat.test') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'id': 'qwen3-coder-30b'},
                <String, dynamic>{'id': 'deepseek-r1'},
                <String, dynamic>{'id': 'd3:4b'},
                <String, dynamic>{'id': 'd1'},
                <String, dynamic>{'id': 'liquid/d1.2'},
                <String, dynamic>{'id': 'd1-omni'},
                <String, dynamic>{'id': 'clef-flash'},
                <String, dynamic>{'id': 'jev-latest'},
                <String, dynamic>{'id': 'typesafe/jev-1.16'},
                <String, dynamic>{'id': 'nimble'},
                <String, dynamic>{'id': 'tev1:0.8b'},
                <String, dynamic>{'id': 'gemini-decision-1'},
                <String, dynamic>{'id': 'gemini-decision-2'},
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final policy = ModelPolicy(
        config: ModelsConfig.defaults(),
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{
            'OPENROUTER_API_KEY': 'secret-or',
            'OPENAI_API_KEY': 'secret-oa',
            'GEMINI_API_KEY': 'secret-gem',
            'NOUS_API_KEY': 'secret-nous',
            'OPENAI_COMPAT_BASE_URL': 'http://compat.test:8080/v1',
          },
        ),
      );

      final service = ModelCatalogService(
        httpClient: client,
        localOllamaBaseUrl: 'http://ollama-local.test:11434',
        openRouterBaseUrl: 'https://openrouter.test/api/v1',
        openAiBaseUrl: 'https://openai.test/v1',
        geminiBaseUrl: 'https://gemini.test',
        nousPortalBaseUrl: 'https://nous.test/v1',
      );

      final entries = await service.resolveOptions(policy);
      final ids = entries.map((e) => e.id).toList();

      expect(
        ids,
        equals(<String>[
          'local-ollama/gemma4:12b',
          'openrouter/anthropic/claude-sonnet-4',
          'openai/gpt-6-luna',
          'openai/gpt-4.1',
          'gemini/gemini-2.5-flash',
          'nous-portal/hermes-3-llama-3.1-70b',
          'openai-compat/qwen3-coder-30b',
          'openai-compat/deepseek-r1',
        ]),
      );
    });
  });
}
