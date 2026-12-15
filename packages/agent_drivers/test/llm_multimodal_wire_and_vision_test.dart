import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

class _AppendTailNoteHook extends BaseLlmHook {
  _AppendTailNoteHook(this.note);

  final String note;

  @override
  String get name => 'append_tail_note_test_hook';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    return LlmHookAppendTailNote(note);
  }
}

class _FixedContextWindowSource implements ContextWindowSource {
  const _FixedContextWindowSource(this.windowTokens);

  final int windowTokens;

  @override
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  }) async {
    return ContextWindowSpec(
      contextWindowTokens: windowTokens,
      source: 'test-fixed',
    );
  }
}

ImageAttachmentRef _makeImageRef(
  Uint8List bytes, {
  String mimeType = 'image/png',
  int width = 128,
  int height = 64,
  String? caption,
  int? exifOrientation,
}) {
  final digest = sha256.convert(bytes).toString();
  return ImageAttachmentRef(
    mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(digest),
    sha256: digest,
    mimeType: mimeType,
    byteLength: bytes.length,
    width: width,
    height: height,
    caption: caption,
    exifOrientation: exifOrientation,
  );
}

ProcessControlBlock _makePcb({
  int pid = 1,
  int? parentPid,
  String name = 'lead',
  ProcessProfileId? profile,
  String sessionId = 'sess_vision_1',
}) {
  final memory = VirtualContextMemory(
    sessionId: sessionId,
    systemInstruction: PinnedSystemInstruction(
      instruction: 'You are helpful.',
      tools: const <SyscallToolSchema>[],
    ),
  );
  return ProcessControlBlock(
    pid: pid,
    parentPid: parentPid,
    name: name,
    profile: profile,
    ring: ProtectionRing.ring2,
    state: ProcessState.running,
    cspace: CapabilityTable.stage2LeadAgent(),
    namespace: VfsNamespace(workspaceHostRoot: '/tmp/vision_test_workspace'),
    quota: const ResourceQuota(
      maxTotalTokens: 100000,
      maxUncachedPromptTokens: 100000,
    ),
    memory: memory,
  );
}

SyscallExecutionContext _makeExecContext({
  required ProcessControlBlock pcb,
  required Map<String, dynamic> args,
  String sessionId = 'sess_vision_1',
}) {
  return SyscallExecutionContext(
    syscallSeq: 1,
    context: SyscallContext(
      sessionId: sessionId,
      pid: pcb.pid,
      capHandle: pcb.cspace.entries.first.handle,
    ),
    pcb: pcb,
    syscallName: 'sys_llm_chat',
    args: args,
  );
}

List<Map<String, dynamic>> _llmIoJsonRecords(InMemoryAuditLogSink sink) {
  return sink.records
      .where((r) => r.fileName == 'llm_io.jsonl')
      .map((r) => Map<String, dynamic>.from(jsonDecode(r.encodedJsonLine) as Map))
      .toList(growable: false);
}

void main() {
  final samplePngBytes = Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0xDE, 0xAD, 0xBE, 0xEF, 0xCA, 0xFE, 0xBA, 0xBE,
  ]);
  final samplePngB64 = base64Encode(samplePngBytes);
  final samplePngRef = _makeImageRef(samplePngBytes);

  final sampleJpegBytes = Uint8List.fromList(<int>[
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0xFF, 0xD9,
  ]);
  final sampleJpegB64 = base64Encode(sampleJpegBytes);
  final sampleJpegRef = _makeImageRef(
    sampleJpegBytes,
    mimeType: 'image/jpeg',
    width: 640,
    height: 480,
  );

  group('All 7 LLM providers multimodal wire projection ([D-1705])', () {
    ProjectedPrompt makePrompt({
      required String userText,
      List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
    }) {
      return ProjectedPrompt(
        messages: <ProjectedMessage>[
          ProjectedMessage(
            role: ProjectedRole.system,
            content: 'You are helpful.',
            segmentIndex: 0,
          ),
          ProjectedMessage(
            role: ProjectedRole.user,
            content: 'Earlier text-only turn',
            segmentIndex: 1,
          ),
          ProjectedMessage(
            role: ProjectedRole.user,
            content: userText,
            images: images,
            segmentIndex: 2,
          ),
        ],
        tools: const <SyscallToolSchema>[],
      );
    }

    test('OpenAiDriver (/v1/responses): text-only unchanged, text+image uses string image_url + detail:high, image-only omits input_text', () {
      final driver = OpenAiDriver(apiKey: 'sk-test');

      // 1. Text-only message remains plain String content.
      final textOnlyReq = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-5.4',
        ),
        prompt: makePrompt(userText: 'Hello'),
      );
      final textOnlyBody = driver.buildRequestBody(textOnlyReq);
      final textInput = textOnlyBody['input'] as List<dynamic>;
      expect(textInput[0], <String, dynamic>{
        'type': 'message',
        'role': 'user',
        'content': 'Earlier text-only turn',
      });
      expect(textInput[1], <String, dynamic>{
        'type': 'message',
        'role': 'user',
        'content': 'Hello',
      });

      // 2. Text + images: string image_url + explicit detail: "high".
      final textAndImgReq = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-5.6-sol',
        ),
        prompt: makePrompt(
          userText: 'Describe these',
          images: <ImageAttachmentRef>[samplePngRef, sampleJpegRef],
        ),
        resolvedImages: <String, Uint8List>{
          samplePngRef.mediaId: samplePngBytes,
          sampleJpegRef.mediaId: sampleJpegBytes,
        },
      );
      final textAndImgBody = driver.buildRequestBody(textAndImgReq);
      final items = textAndImgBody['input'] as List<dynamic>;
      expect(items[0]['content'], isA<String>());
      final parts = items[1]['content'] as List<dynamic>;
      expect(parts, hasLength(3));
      expect(parts[0], <String, dynamic>{
        'type': 'input_text',
        'text': 'Describe these',
      });
      expect(parts[1], <String, dynamic>{
        'type': 'input_image',
        'image_url': 'data:image/png;base64,$samplePngB64',
        'detail': 'high',
      });
      expect(parts[2], <String, dynamic>{
        'type': 'input_image',
        'image_url': 'data:image/jpeg;base64,$sampleJpegB64',
        'detail': 'high',
      });

      // 3. Image-only omits input_text block.
      final imgOnlyReq = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-5.4',
        ),
        prompt: makePrompt(
          userText: '',
          images: <ImageAttachmentRef>[samplePngRef],
        ),
        resolvedImages: <String, Uint8List>{
          samplePngRef.mediaId: samplePngBytes,
        },
      );
      final imgOnlyBody = driver.buildRequestBody(imgOnlyReq);
      final imgOnlyParts =
          (imgOnlyBody['input'] as List<dynamic>)[1]['content'] as List<dynamic>;
      expect(imgOnlyParts, hasLength(1));
      expect(imgOnlyParts[0]['type'], 'input_image');
      expect(imgOnlyParts[0]['detail'], 'high');
    });

    test('OpenAiCompatDriver (openrouter, nous-portal, openai-compat): text-only unchanged, text+image uses image_url object, image-only omits empty text part', () {
      final drivers = <(LlmProviderId, OpenAiCompatDriver, String)>[
        (
          LlmProviderId.openRouter,
          OpenRouterDriver(apiKey: 'or-key'),
          'anthropic/claude-sonnet-4',
        ),
        (
          LlmProviderId.nousPortal,
          NousPortalDriver(apiKey: 'nous-key'),
          'Hermes-4-70B',
        ),
        (
          LlmProviderId.openaiCompat,
          LocalOpenAiCompatDriver(baseUrl: 'http://127.0.0.1:8080/v1'),
          'qwen2.5-vl',
        ),
      ];

      for (final (providerId, driver, modelName) in drivers) {
        final textOnlyReq = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(provider: providerId, modelName: modelName),
          prompt: makePrompt(userText: 'Plain text'),
        );
        final textMessages = driver.buildMessages(textOnlyReq);
        expect(textMessages[2], <String, dynamic>{
          'role': 'user',
          'content': 'Plain text',
        }, reason: 'text-only wire unchanged for ${providerId.id}');

        final textAndImgReq = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(provider: providerId, modelName: modelName),
          prompt: makePrompt(
            userText: 'What is shown?',
            images: <ImageAttachmentRef>[samplePngRef],
          ),
          resolvedImages: <String, Uint8List>{
            samplePngRef.mediaId: samplePngBytes,
          },
        );
        final mmMessages = driver.buildMessages(textAndImgReq);
        expect(mmMessages[1]['content'], isA<String>());
        expect(mmMessages[2], <String, dynamic>{
          'role': 'user',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'What is shown?'},
            <String, dynamic>{
              'type': 'image_url',
              'image_url': <String, dynamic>{
                'url': 'data:image/png;base64,$samplePngB64',
              },
            },
          ],
        }, reason: 'text+image wire for ${providerId.id}');

        final imgOnlyReq = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(provider: providerId, modelName: modelName),
          prompt: makePrompt(
            userText: '',
            images: <ImageAttachmentRef>[samplePngRef],
          ),
          resolvedImages: <String, Uint8List>{
            samplePngRef.mediaId: samplePngBytes,
          },
        );
        final imgOnlyMessages = driver.buildMessages(imgOnlyReq);
        final parts = imgOnlyMessages[2]['content'] as List<dynamic>;
        expect(
          parts,
          hasLength(1),
          reason: 'image-only must omit empty text block for ${providerId.id}',
        );
        expect(parts[0]['type'], 'image_url');
      }
    });

    test('GeminiDriver (v1beta): text-only unchanged, inlineData uses raw base64, image-only omits text, cachedContent coexists', () {
      final driver = GeminiDriver(apiKey: 'gem-key');

      final textOnlyReq = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-2.5-pro',
        ),
        prompt: makePrompt(userText: 'Hello Gemini'),
      );
      final textBody = driver.buildRequestBody(textOnlyReq);
      final textContents = textBody['contents'] as List<dynamic>;
      expect(textContents[1], <String, dynamic>{
        'role': 'user',
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': 'Hello Gemini'},
        ],
      });

      final textAndImgReq = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-2.5-pro',
        ),
        prompt: makePrompt(
          userText: 'Analyze this',
          images: <ImageAttachmentRef>[samplePngRef],
        ),
        resolvedImages: <String, Uint8List>{
          samplePngRef.mediaId: samplePngBytes,
        },
      );
      final mmBody = driver.buildRequestBody(
        textAndImgReq,
        cachedContentName: 'cachedContents/abc123',
      );
      expect(mmBody['cachedContent'], 'cachedContents/abc123');
      expect(mmBody.containsKey('systemInstruction'), isFalse);
      final mmContents = mmBody['contents'] as List<dynamic>;
      expect(mmContents[1], <String, dynamic>{
        'role': 'user',
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': 'Analyze this'},
          <String, dynamic>{
            'inlineData': <String, dynamic>{
              'mimeType': 'image/png',
              'data': samplePngB64,
            },
          },
        ],
      });
      expect(
        ((mmContents[1]['parts'] as List<dynamic>)[1]['inlineData']
            as Map<String, dynamic>)['data'],
        isNot(startsWith('data:')),
      );

      final imgOnlyReq = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-2.5-pro',
        ),
        prompt: makePrompt(
          userText: '',
          images: <ImageAttachmentRef>[samplePngRef],
        ),
        resolvedImages: <String, Uint8List>{
          samplePngRef.mediaId: samplePngBytes,
        },
      );
      final imgOnlyBody = driver.buildRequestBody(imgOnlyReq);
      final imgOnlyParts =
          (imgOnlyBody['contents'] as List<dynamic>)[1]['parts'] as List<dynamic>;
      expect(imgOnlyParts, hasLength(1));
      expect((imgOnlyParts[0] as Map).containsKey('inlineData'), isTrue);
    });

    test('OllamaDriver (local-ollama & ollama-cloud): text-only omits images key, multimodal emits raw base64 images array', () {
      final drivers = <(LlmProviderId, OllamaDriver)>[
        (LlmProviderId.localOllama, OllamaDriver.local()),
        (LlmProviderId.ollamaCloud, OllamaDriver.cloud(apiKey: 'ollama-key')),
      ];

      for (final (providerId, driver) in drivers) {
        final textOnlyReq = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(provider: providerId, modelName: 'gemma3:12b'),
          prompt: makePrompt(userText: 'Hi Ollama'),
        );
        final textBody = driver.buildRequestBody(textOnlyReq);
        final textMsgs = textBody['messages'] as List<dynamic>;
        expect(textMsgs[2], <String, dynamic>{
          'role': 'user',
          'content': 'Hi Ollama',
        });
        expect((textMsgs[2] as Map).containsKey('images'), isFalse);

        final mmReq = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(provider: providerId, modelName: 'gemma3:12b'),
          prompt: makePrompt(
            userText: 'Look at this',
            images: <ImageAttachmentRef>[samplePngRef, sampleJpegRef],
          ),
          resolvedImages: <String, Uint8List>{
            samplePngRef.mediaId: samplePngBytes,
            sampleJpegRef.mediaId: sampleJpegBytes,
          },
        );
        final mmBody = driver.buildRequestBody(mmReq);
        final mmMsgs = mmBody['messages'] as List<dynamic>;
        expect(mmMsgs[2], <String, dynamic>{
          'role': 'user',
          'content': 'Look at this',
          'images': <String>[samplePngB64, sampleJpegB64],
        });

        final imgOnlyReq = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(provider: providerId, modelName: 'gemma3:12b'),
          prompt: makePrompt(
            userText: '',
            images: <ImageAttachmentRef>[samplePngRef],
          ),
          resolvedImages: <String, Uint8List>{
            samplePngRef.mediaId: samplePngBytes,
          },
        );
        final imgOnlyBody = driver.buildRequestBody(imgOnlyReq);
        final imgOnlyMsgs = imgOnlyBody['messages'] as List<dynamic>;
        expect(imgOnlyMsgs[2], <String, dynamic>{
          'role': 'user',
          'content': '',
          'images': <String>[samplePngB64],
        });
      }
    });
  });

  group('Stage 1 VisionCapability detection ([D-1712])', () {
    test('ModelCatalogService extracts supportsVision with 0 extra HTTP calls and propagates to manual entries', () async {
      var httpCallCount = 0;
      final client = MockClient((request) async {
        httpCallCount++;
        final url = request.url.toString();
        if (url.contains('openrouter.ai')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'vision/model-a',
                  'name': 'Vision A',
                  'architecture': <String, dynamic>{
                    'input_modalities': <String>['text', 'image'],
                    'output_modalities': <String>['text'],
                  },
                },
                <String, dynamic>{
                  'id': 'text/model-b',
                  'name': 'Text B',
                  'architecture': <String, dynamic>{
                    'input_modalities': <String>['text'],
                    'output_modalities': <String>['text'],
                  },
                },
              ],
            }),
            200,
          );
        }
        if (url.contains('nousresearch.com')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'Hermes-Vision',
                  'architecture': <String, dynamic>{
                    'input_modalities': <String>['text', 'image'],
                    'output_modalities': <String>['text'],
                  },
                },
                <String, dynamic>{
                  'id': 'Hermes-Text',
                  'architecture': <String, dynamic>{
                    'input_modalities': <String>['text'],
                    'output_modalities': <String>['text'],
                  },
                },
              ],
            }),
            200,
          );
        }
        if (url.contains('11434/api/tags')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'models': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'gemma3:12b',
                  'capabilities': <String>['completion', 'vision'],
                },
                <String, dynamic>{
                  'name': 'llama3.2:3b',
                  'capabilities': <String>['completion'],
                },
                <String, dynamic>{
                  'name': 'clef:27b',
                  'capabilities': <String>['decision', 'vision'],
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = ModelCatalogService(httpClient: client);
      final env = LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OPENROUTER_API_KEY': 'or-key',
          'NOUS_API_KEY': 'nous-key',
        },
      );
      final config = ModelsConfig(
        providers: <LlmProviderId, ProviderModelsConfig>{
          for (final p in LlmProviderId.values)
            p: ProviderModelsConfig(provider: p, enable: false),
          LlmProviderId.openRouter: ProviderModelsConfig(
            provider: LlmProviderId.openRouter,
            enable: true,
            autoFetch: true,
            models: const <String>['text/model-b'],
          ),
          LlmProviderId.nousPortal: ProviderModelsConfig(
            provider: LlmProviderId.nousPortal,
            enable: true,
            autoFetch: true,
          ),
          LlmProviderId.localOllama: ProviderModelsConfig(
            provider: LlmProviderId.localOllama,
            enable: true,
            autoFetch: true,
            models: const <String>['gemma3:12b'],
          ),
        },
      );
      final policy = ModelPolicy(config: config, envLoader: env);

      final options = await service.resolveOptions(policy);
      expect(httpCallCount, 3);

      final manualOr = options.firstWhere(
        (e) => e.id == 'openrouter/text/model-b',
      );
      expect(manualOr.isManual, isTrue);
      expect(manualOr.supportsVision, isFalse);

      final manualOllama = options.firstWhere(
        (e) => e.id == 'local-ollama/gemma3:12b',
      );
      expect(manualOllama.isManual, isTrue);
      expect(manualOllama.supportsVision, isTrue);

      expect(options.any((e) => e.modelName == 'clef:27b'), isFalse);

      final callsBeforeLookup = httpCallCount;
      expect(
        service.cachedSupportsVision(
          const ModelIdentifier(
            provider: LlmProviderId.openRouter,
            modelName: 'vision/model-a',
          ),
        ),
        isTrue,
      );
      expect(
        service.cachedSupportsVision(
          const ModelIdentifier(
            provider: LlmProviderId.openRouter,
            modelName: 'text/model-b',
          ),
        ),
        isFalse,
      );
      expect(
        service.cachedSupportsVision(
          const ModelIdentifier(
            provider: LlmProviderId.nousPortal,
            modelName: 'Hermes-Vision',
          ),
        ),
        isTrue,
      );
      expect(
        service.cachedSupportsVision(
          const ModelIdentifier(
            provider: LlmProviderId.nousPortal,
            modelName: 'Hermes-Text',
          ),
        ),
        isFalse,
      );
      expect(
        service.cachedSupportsVision(
          const ModelIdentifier(
            provider: LlmProviderId.localOllama,
            modelName: 'llama3.2:3b',
          ),
        ),
        isFalse,
      );
      expect(
        service.cachedSupportsVision(
          const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-5.4',
          ),
        ),
        isNull,
      );
      expect(httpCallCount, callsBeforeLookup);
    });

    test('OllamaMetadataClient.resolveVisionCapability ignores thinkingNegativeUntilUtc and reuses 10m showPayload with 0 extra HTTP', () async {
      var showCalls = 0;
      var now = DateTime.utc(2026, 12, 15, 10, 0, 0);
      final client = MockClient((request) async {
        showCalls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final model = body['model'] as String;
        if (model == 'gemma3:12b') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'capabilities': <String>['completion', 'vision'],
            }),
            200,
          );
        }
        if (model == 'llama3.2:3b') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'capabilities': <String>['completion'],
            }),
            200,
          );
        }
        if (model == 'legacy-no-caps') {
          return http.Response(
            jsonEncode(<String, dynamic>{'details': <String, dynamic>{}}),
            200,
          );
        }
        return http.Response('server error', 500);
      });

      final meta = OllamaMetadataClient(
        httpClient: client,
        clock: () => now,
      );
      final root = Uri.parse('http://127.0.0.1:11434');

      // 1. resolveThinkingCapability sets thinkingNegativeUntilUtc (30s) for non-thinking gemma3.
      final thinkingCap = await meta.resolveThinkingCapability(root, 'gemma3:12b');
      expect(thinkingCap, isNull);
      expect(showCalls, 1);

      // 2. resolveVisionCapability ignores thinkingNegativeUntilUtc and reuses showPayload (0 extra HTTP).
      final visionCap = await meta.resolveVisionCapability(root, 'gemma3:12b');
      expect(visionCap, VisionCapability.supported);
      expect(showCalls, 1);
      expect(
        meta.cachedVisionCapability(root, 'gemma3:12b'),
        VisionCapability.supported,
      );

      // 3. Text-only model returns unsupported.
      expect(
        await meta.resolveVisionCapability(root, 'llama3.2:3b'),
        VisionCapability.unsupported,
      );
      expect(showCalls, 2);

      // 4. Legacy payload without `capabilities` returns unknown.
      expect(
        await meta.resolveVisionCapability(root, 'legacy-no-caps'),
        VisionCapability.unknown,
      );
      expect(showCalls, 3);

      // 5. Failed probe returns unknown and does not pollute cache.
      expect(
        await meta.resolveVisionCapability(root, 'broken-model'),
        VisionCapability.unknown,
      );
      expect(
        meta.cachedVisionCapability(root, 'broken-model'),
        VisionCapability.unknown,
      );

      // 6. After 10m TTL expiry, cachedVisionCapability returns unknown.
      now = now.add(const Duration(minutes: 11));
      expect(
        meta.cachedVisionCapability(root, 'gemma3:12b'),
        VisionCapability.unknown,
      );
    });

    test('VisionCapabilityResolver static family rules for OpenAI, Gemini, and other providers', () {
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(provider: LlmProviderId.openai, modelName: 'gpt-4o'),
        ),
        VisionCapability.supported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(provider: LlmProviderId.openai, modelName: 'gpt-5.4'),
        ),
        VisionCapability.supported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(provider: LlmProviderId.openai, modelName: 'o3'),
        ),
        VisionCapability.supported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(provider: LlmProviderId.openai, modelName: 'o4-mini'),
        ),
        VisionCapability.supported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(provider: LlmProviderId.openai, modelName: 'o1-mini'),
        ),
        VisionCapability.unsupported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(provider: LlmProviderId.openai, modelName: 'o3-mini'),
        ),
        VisionCapability.unsupported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-4o-audio-preview',
          ),
        ),
        VisionCapability.unsupported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.gemini,
            modelName: 'gemini-2.5-pro',
          ),
        ),
        VisionCapability.supported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.gemini,
            modelName: 'gemini-2.5-flash-tts',
          ),
        ),
        VisionCapability.unsupported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.gemini,
            modelName: 'text-embedding-004',
          ),
        ),
        VisionCapability.unsupported,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.openaiCompat,
            modelName: 'custom-local-llm',
          ),
        ),
        VisionCapability.unknown,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.openaiCompat,
            modelName: 'nomic-embed-text',
          ),
        ),
        VisionCapability.unsupported,
      );
    });
  });

  group('Stage 2 HTTP & NDJSON error normalization and 0-retry ([D-1712])', () {
    test('LlmHttpTransport.mapHttpError truth table (Conditions A, B, D)', () {
      final transport = LlmHttpTransport(providerDisplayName: 'TestProvider');

      // Condition A: unknown model + 400/422 -> EPROVIDER: VISION_NOT_SUPPORTED (recoverable: false).
      for (final status in const <int>[400, 422]) {
        final ex = transport.mapHttpError(
          statusCode: status,
          errorBody: '{"error":"bad request"}',
          endpointStr: 'http://example.test/chat',
          hasImageInput: true,
          preflightVisionCapability: VisionCapability.unknown,
        );
        expect(ex.error.code, SyscallErrorCode.eprovider);
        expect(ex.error.reason, 'VISION_NOT_SUPPORTED');
        expect(ex.error.recoverable, isFalse);
        expect(const LlmRetryPolicy().shouldRetry(ex.error), isFalse);
      }

      // Condition B: Ollama HTTP 500 missing data required for image input -> VISION_NOT_SUPPORTED, 0 retry.
      final ollama500 = transport.mapHttpError(
        statusCode: 500,
        errorBody:
            '{"error":"Failed to create new sequence: failed to process inputs: this model is missing data required for image input"}',
        endpointStr: 'http://127.0.0.1:11434/api/chat',
        mapBadRequestAndServerError: false,
        hasImageInput: true,
        preflightVisionCapability: VisionCapability.unknown,
      );
      expect(ollama500.error.code, SyscallErrorCode.eprovider);
      expect(ollama500.error.reason, 'VISION_NOT_SUPPORTED');
      expect(ollama500.error.recoverable, isFalse);
      expect(const LlmRetryPolicy().shouldRetry(ollama500.error), isFalse);

      // Condition B: OpenRouter 404 no endpoints found that support image.
      final or404 = transport.mapHttpError(
        statusCode: 404,
        errorBody: '{"error":{"message":"No endpoints found that support image input"}}',
        endpointStr: 'https://openrouter.ai/api/v1/chat/completions',
        hasImageInput: true,
        preflightVisionCapability: VisionCapability.supported,
      );
      expect(or404.error.reason, 'VISION_NOT_SUPPORTED');
      expect(or404.error.recoverable, isFalse);

      // Condition B: known supported model hitting single-image limit ("only supports one image").
      final mllama400 = transport.mapHttpError(
        statusCode: 400,
        errorBody:
            '{"error":"this model only supports one image while more than one image requested"}',
        endpointStr: 'http://127.0.0.1:11434/api/chat',
        mapBadRequestAndServerError: false,
        hasImageInput: true,
        preflightVisionCapability: VisionCapability.supported,
      );
      expect(mllama400.error.reason, 'VISION_NOT_SUPPORTED');
      expect(mllama400.error.recoverable, isFalse);

      // Condition D: known supported model with unrelated 400 stays PROVIDER_BAD_REQUEST / HTTP_400.
      final unrelated400 = transport.mapHttpError(
        statusCode: 400,
        errorBody: '{"error":{"code":"context_length_exceeded","message":"too many tokens"}}',
        endpointStr: 'https://api.openai.com/v1/responses',
        hasImageInput: true,
        preflightVisionCapability: VisionCapability.supported,
      );
      expect(unrelated400.error.reason, 'PROVIDER_BAD_REQUEST');
      expect(unrelated400.error.recoverable, isFalse);

      final unrelatedOllama400 = transport.mapHttpError(
        statusCode: 400,
        errorBody: '{"error":"invalid tool schema"}',
        endpointStr: 'http://127.0.0.1:11434/api/chat',
        mapBadRequestAndServerError: false,
        hasImageInput: true,
        preflightVisionCapability: VisionCapability.supported,
      );
      expect(unrelatedOllama400.error.reason, 'HTTP_400');
      expect(unrelatedOllama400.error.recoverable, isFalse);
    });

    test('OllamaDriver normalizes HTTP 500 and NDJSON chunk["error"] vision rejections with 0 retries', () async {
      final client500 = MockClient((request) async {
        return http.Response(
          '{"error":"this model is missing data required for image input"}',
          500,
        );
      });
      final driver500 = OllamaDriver.local(httpClient: client500);
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.localOllama,
          modelName: 'custom-gguf',
        ),
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(
              role: ProjectedRole.user,
              content: 'See?',
              images: <ImageAttachmentRef>[samplePngRef],
              segmentIndex: 2,
            ),
          ],
          tools: const <SyscallToolSchema>[],
        ),
        resolvedImages: <String, Uint8List>{
          samplePngRef.mediaId: samplePngBytes,
        },
        preflightVisionCapability: VisionCapability.unknown,
      );
      await expectLater(
        driver500.chatStream(req).toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'VISION_NOT_SUPPORTED')
              .having((e) => e.error.recoverable, 'recoverable', isFalse),
        ),
      );

      final clientNdjson = MockClient.streaming((request, bodyStream) async {
        final stream = Stream<List<int>>.fromIterable(<List<int>>[
          utf8.encode('{"error":"model does not support image inputs"}\n'),
        ]);
        return http.StreamedResponse(stream, 200);
      });
      final driverNdjson = OllamaDriver.local(httpClient: clientNdjson);
      await expectLater(
        driverNdjson.chatStream(req).toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.reason, 'reason', 'VISION_NOT_SUPPORTED')
              .having((e) => e.error.recoverable, 'recoverable', isFalse),
        ),
      );
    });

    test('GeminiDriver normalizes 400 after cachedContent fallback retry for unknown model', () async {
      var generateCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/cachedContents')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'name': 'cachedContents/test-cache-1',
              'expireTime': DateTime.now()
                  .toUtc()
                  .add(const Duration(minutes: 5))
                  .toIso8601String(),
            }),
            200,
          );
        }
        generateCalls++;
        return http.Response(
          '{"error":{"status":"INVALID_ARGUMENT","message":"image modality is not supported"}}',
          400,
        );
      });

      final driver = GeminiDriver(
        apiKey: 'gem-key',
        httpClient: client,
        enableExplicitCaching: true,
        explicitCacheMinTokensOverride: 1,
      );
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-custom-unknown',
        ),
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(
              role: ProjectedRole.system,
              content: 'System prompt for cache',
              segmentIndex: 0,
            ),
            ProjectedMessage(
              role: ProjectedRole.user,
              content: 'Look',
              images: <ImageAttachmentRef>[samplePngRef],
              segmentIndex: 2,
            ),
          ],
          tools: const <SyscallToolSchema>[],
        ),
        resolvedImages: <String, Uint8List>{
          samplePngRef.mediaId: samplePngBytes,
        },
        preflightVisionCapability: VisionCapability.unknown,
      );

      await expectLater(
        driver.chatStream(req).toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'VISION_NOT_SUPPORTED')
              .having((e) => e.error.recoverable, 'recoverable', isFalse),
        ),
      );
      expect(generateCalls, 2);
    });
  });

  group('LlmChatSyscallExecutor guards, Stage 1 block, blob resolution, and 0B base64 audit ([D-1703], [D-1705], [D-1710], [D-1712])', () {
    test('Stage 1 blocks known unsupported model with 0 HTTP calls and EINVAL: VISION_NOT_SUPPORTED', () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response('{}', 200);
      });
      final router = LlmRouter.withDefaults(
        httpClient: client,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{'OPENAI_API_KEY': 'sk-test'},
        ),
      );
      final sink = InMemoryAuditLogSink();
      final auditLogger = AuditLogger(
        workspaceHostRoot: '/tmp/vision_test_workspace',
        sessionId: 'sess_vision_1',
        sink: sink,
      );
      final blobStore = InMemoryMediaBlobStore();
      await blobStore.putBlob(
        contextId: 'ctx_1',
        item: MediaBlobWriteItem(
          ref: samplePngRef,
          strippedBytes: samplePngBytes,
        ),
      );

      final executor = LlmChatSyscallExecutor(
        router: router,
        auditLogger: auditLogger,
        mediaBlobStore: blobStore,
        contextIdProvider: () => 'ctx_1',
      );
      final pcb = _makePcb();
      pcb.memory.ephemeralSegment.currentUserInput = 'Check image';
      pcb.memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[
        samplePngRef,
      ];

      final res = await executor.execute(
        _makeExecContext(
          pcb: pcb,
          args: <String, dynamic>{'model': 'openai/o1-mini'},
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.einval);
      expect(res.error!.reason, 'VISION_NOT_SUPPORTED');
      expect(res.error!.recoverable, isFalse);
      expect(httpCalls, 0);
      final records = _llmIoJsonRecords(sink);
      expect(records, hasLength(1));
      expect(jsonEncode(records.single), isNot(contains(samplePngB64)));
    });

    test('Guard 1 preserves Segment 2 images across LlmHookAppendTailNote, resolves blob in-memory, and writes 0B base64 in llm_io.jsonl', () async {
      Map<String, dynamic>? capturedRequestBody;
      final client = MockClient.streaming((request, bodyStream) async {
        final raw = await bodyStream.bytesToString();
        capturedRequestBody = jsonDecode(raw) as Map<String, dynamic>;
        final sse = 'data: ${jsonEncode(<String, dynamic>{
              'type': 'response.output_text.delta',
              'delta': 'I see the PNG.',
            })}\n\n'
            'data: ${jsonEncode(<String, dynamic>{
              'type': 'response.completed',
              'response': <String, dynamic>{
                'usage': <String, dynamic>{
                  'input_tokens': 300,
                  'output_tokens': 10,
                },
                'output': <dynamic>[],
              },
            })}\n\n';
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(sse)),
          200,
        );
      });

      final router = LlmRouter.withDefaults(
        httpClient: client,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{'OPENAI_API_KEY': 'sk-test'},
        ),
      );
      final sink = InMemoryAuditLogSink();
      final auditLogger = AuditLogger(
        workspaceHostRoot: '/tmp/vision_test_workspace',
        sessionId: 'sess_vision_1',
        sink: sink,
      );
      final blobStore = InMemoryMediaBlobStore();
      await blobStore.putBlob(
        contextId: 'chat:direct:alice',
        item: MediaBlobWriteItem(
          ref: samplePngRef,
          strippedBytes: samplePngBytes,
        ),
      );

      final executor = LlmChatSyscallExecutor(
        router: router,
        auditLogger: auditLogger,
        llmHooks: <LlmHook>[
          _AppendTailNoteHook('[HookNote] Keep answers concise.'),
        ],
        mediaBlobStore: blobStore,
        contextIdProvider: () => 'chat:direct:alice',
      );
      final pcb = _makePcb();
      pcb.memory.ephemeralSegment.currentUserInput = 'Inspect this screenshot';
      pcb.memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[
        samplePngRef,
      ];

      final res = await executor.execute(
        _makeExecContext(
          pcb: pcb,
          args: <String, dynamic>{'model': 'openai/gpt-5.4'},
        ),
      );

      expect(res.ok, isTrue);
      expect(capturedRequestBody, isNotNull);
      final input = capturedRequestBody!['input'] as List<dynamic>;
      final tailMsg = input.last as Map<String, dynamic>;
      final parts = tailMsg['content'] as List<dynamic>;
      expect(parts, hasLength(2));
      expect(parts[0]['text'], contains('Inspect this screenshot'));
      expect(parts[0]['text'], contains('[HookNote] Keep answers concise.'));
      expect(parts[1], <String, dynamic>{
        'type': 'input_image',
        'image_url': 'data:image/png;base64,$samplePngB64',
        'detail': 'high',
      });

      final records = _llmIoJsonRecords(sink);
      expect(records, hasLength(1));
      final reqDebug = records.single['requestDebug'] as Map<String, dynamic>;
      expect(reqDebug['imageCount'], 1);
      expect(reqDebug['imageTotalBytes'], samplePngBytes.length);
      expect(reqDebug['mediaIds'], <String>[samplePngRef.mediaId]);
      expect(jsonEncode(records.single), isNot(contains(samplePngB64)));

      // Text-only step keeps existing requestDebug keys without imageCount/imageTotalBytes/mediaIds.
      pcb.memory.ephemeralSegment.clearAllEphemeral();
      pcb.memory.ephemeralSegment.currentUserInput = 'Text only follow-up';
      final res2 = await executor.execute(
        _makeExecContext(
          pcb: pcb,
          args: <String, dynamic>{'model': 'openai/gpt-5.4', 'turnIndex': 1},
        ),
      );
      expect(res2.ok, isTrue);
      final records2 = _llmIoJsonRecords(sink);
      final textReqDebug =
          records2.last['requestDebug'] as Map<String, dynamic>;
      expect(textReqDebug.containsKey('imageCount'), isFalse);
      expect(textReqDebug.containsKey('imageTotalBytes'), isFalse);
      expect(textReqDebug.containsKey('mediaIds'), isFalse);
      expect(textReqDebug.keys.toSet(), <String>{'messageCount', 'toolsCount'});
    });

    test('Guard 2 handles image-only turn with pendingPageDelta as Case A and rolls back on missing blob with 0 HTTP calls', () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response('{}', 200);
      });
      final router = LlmRouter.withDefaults(
        httpClient: client,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{'OPENAI_API_KEY': 'sk-test'},
        ),
      );
      final sink = InMemoryAuditLogSink();
      final auditLogger = AuditLogger(
        workspaceHostRoot: '/tmp/vision_test_workspace',
        sessionId: 'sess_vision_1',
        sink: sink,
      );
      final blobStore = InMemoryMediaBlobStore();

      final executor = LlmChatSyscallExecutor(
        router: router,
        auditLogger: auditLogger,
        contextWindowSource: const _FixedContextWindowSource(8192),
        mediaBlobStore: blobStore,
        contextIdProvider: () => 'ctx_missing',
      );
      final pcb = _makePcb();
      final page = pcb.memory.pageTable.registerHistoryPage(
        kind: PageKind.fileView,
        historyTurnIndex: 0,
        currentTurn: 1,
        dirty: false,
        estimatedTokens: 20,
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{
            'path': '/workspace/a.dart',
            'startLine': 1,
            'endLine': 10,
          },
          virtualPath: '/workspace/a.dart',
          startLine: 1,
          endLine: 10,
        ),
      );
      page.resident = false;

      // Image-only turn: currentUserInput == null, currentUserImages non-empty.
      pcb.memory.ephemeralSegment.currentUserInput = null;
      pcb.memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[
        samplePngRef,
      ];
      expect(pcb.memory.ephemeralSegment.hasInitialUserTurnPending, isTrue);

      final res = await executor.execute(
        _makeExecContext(
          pcb: pcb,
          args: <String, dynamic>{'model': 'openai/gpt-5.4'},
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.enoent);
      expect(res.error!.reason, 'MEDIA_BLOB_NOT_FOUND');
      expect(httpCalls, 0);
      // Case A rollback restored dynamicContextSummary to null and did NOT append Case B notice to Segment 1.
      expect(pcb.memory.ephemeralSegment.dynamicContextSummary, isNull);
      expect(pcb.memory.historySegment.turns, isEmpty);
    });

    test('WebResearcher profile is denied media blob access with EPERM: MEDIA_ACCESS_DENIED and 0 HTTP calls', () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response('{}', 200);
      });
      final router = LlmRouter.withDefaults(
        httpClient: client,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{'OPENAI_API_KEY': 'sk-test'},
        ),
      );
      final sink = InMemoryAuditLogSink();
      final auditLogger = AuditLogger(
        workspaceHostRoot: '/tmp/vision_test_workspace',
        sessionId: 'sess_vision_1',
        sink: sink,
      );
      final blobStore = InMemoryMediaBlobStore();
      await blobStore.putBlob(
        contextId: 'ctx_wr',
        item: MediaBlobWriteItem(
          ref: samplePngRef,
          strippedBytes: samplePngBytes,
        ),
      );

      final executor = LlmChatSyscallExecutor(
        router: router,
        auditLogger: auditLogger,
        mediaBlobStore: blobStore,
        contextIdProvider: () => 'ctx_wr',
      );
      final wrPcb = _makePcb(
        pid: 2,
        parentPid: 1,
        name: 'web_researcher',
        profile: ProcessProfileId.webResearcher,
      );
      wrPcb.memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[
        samplePngRef,
      ];

      final res = await executor.execute(
        _makeExecContext(
          pcb: wrPcb,
          args: <String, dynamic>{'model': 'openai/gpt-5.4'},
        ),
      );
      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.eperm);
      expect(res.error!.reason, 'MEDIA_ACCESS_DENIED');
      expect(httpCalls, 0);
    });

    test('Stage 2 Ollama HTTP 500 vision error through LlmChatSyscallExecutor triggers 0 retries', () async {
      var chatCalls = 0;
      var retryEvents = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/show')) {
          return http.Response('not found', 404);
        }
        chatCalls++;
        return http.Response(
          '{"error":"Failed to create new sequence: this model is missing data required for image input"}',
          500,
        );
      });
      final router = LlmRouter.withDefaults(httpClient: client);
      final sink = InMemoryAuditLogSink();
      final auditLogger = AuditLogger(
        workspaceHostRoot: '/tmp/vision_test_workspace',
        sessionId: 'sess_vision_1',
        sink: sink,
      );
      final blobStore = InMemoryMediaBlobStore();
      await blobStore.putBlob(
        contextId: 'ctx_ol',
        item: MediaBlobWriteItem(
          ref: samplePngRef,
          strippedBytes: samplePngBytes,
        ),
      );

      final executor = LlmChatSyscallExecutor(
        router: router,
        auditLogger: auditLogger,
        mediaBlobStore: blobStore,
        contextIdProvider: () => 'ctx_ol',
        retryPolicy: const LlmRetryPolicy(maxRetries: 2, retryDelaysMs: <int>[1, 1]),
        onRetry: (_) => retryEvents++,
      );
      final pcb = _makePcb();
      pcb.memory.ephemeralSegment.currentUserInput = 'Describe';
      pcb.memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[
        samplePngRef,
      ];

      final res = await executor.execute(
        _makeExecContext(
          pcb: pcb,
          args: <String, dynamic>{'model': 'local-ollama/custom-mmproj-missing'},
        ),
      );
      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.eprovider);
      expect(res.error!.reason, 'VISION_NOT_SUPPORTED');
      expect(res.error!.recoverable, isFalse);
      expect(chatCalls, 1);
      expect(retryEvents, 0);
    });
  });
}
