import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) _handler;
  bool closed = false;
  int sendCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sendCount++;
    return _handler(request);
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

LlmChatRequest _buildOllamaRequest(
  String canonicalModel, {
  ReasoningEffort? reasoningEffort,
}) {
  return LlmChatRequest(
    sessionId: 'sess_meta',
    sessionUuid: 'uuid_meta',
    model: ModelIdentifier.parse(canonicalModel).value!,
    prompt: ProjectedPrompt(
      messages: <ProjectedMessage>[
        ProjectedMessage(role: ProjectedRole.system, content: 'System'),
        ProjectedMessage(role: ProjectedRole.user, content: 'Hello'),
      ],
      tools: const <SyscallToolSchema>[],
    ),
    reasoningEffort: reasoningEffort,
  );
}

void main() {
  group('OllamaMetadataClient dual-contract sharing ([D-1305], [D-204], [D-1005])', () {
    test(
      '(a) reasoningEffort != null: ContextWindowResolver + OllamaDriver share a single POST /api/show HTTP call',
      () async {
        var now = DateTime.utc(2026, 12, 2, 10, 0, 0);
        var psCalls = 0;
        var showCalls = 0;
        var chatCalls = 0;
        Object? capturedThink;

        final mockClient = MockClient.streaming((request, bodyStream) async {
          final bodyBytes = await bodyStream.toBytes();
          final bodyText = utf8.decode(bodyBytes);

          if (request.url.path.endsWith('/api/ps')) {
            psCalls++;
            // Model is cold/unloaded -> /api/ps miss triggers /api/show.
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'models': const <Map<String, dynamic>>[],
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/show')) {
            showCalls++;
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'parameters': 'num_ctx 49152\n',
                    'model_info': <String, dynamic>{
                      'qwen38.context_length': 131072,
                    },
                    'thinking': <String, dynamic>{
                      'values': <Object>[false, 'low', 'medium', 'high'],
                    },
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/chat')) {
            chatCalls++;
            final decoded = jsonDecode(bodyText) as Map<String, dynamic>;
            capturedThink = decoded['think'];
            final ndjson = '${jsonEncode(<String, dynamic>{
              'message': <String, dynamic>{'role': 'assistant', 'content': 'ok'},
              'done': true,
              'prompt_eval_count': 20,
              'eval_count': 5,
            })}\n';
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode(ndjson)),
              200,
            );
          }
          fail('Unexpected URL: ${request.url}');
        });

        final sharedMetadata = OllamaMetadataClient(
          httpClient: mockClient,
          clock: () => now,
        );
        final resolver = ContextWindowResolver(
          localOllamaBaseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          ollamaMetadataClient: sharedMetadata,
          processEnvironment: const <String, String>{},
        );
        final driver = OllamaDriver.local(
          baseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          metadataClient: sharedMetadata,
        );

        const model = ModelIdentifier(
          provider: LlmProviderId.localOllama,
          modelName: 'custom-shared:32b',
        );

        // Step 1: ContextWindowResolver probes /api/ps (miss) -> /api/show (1st HTTP call).
        final windowSpec = await resolver.resolve(model);
        expect(windowSpec.contextWindowTokens, equals(49152));
        expect(windowSpec.source, equals('local-ollama:/api/show:num_ctx'));
        expect(psCalls, equals(1));
        expect(showCalls, equals(1));

        // Step 2: OllamaDriver with reasoningEffort != null reuses the positive cache (0 extra /api/show!).
        final events = await driver
            .chatStream(
              _buildOllamaRequest(
                'local-ollama/custom-shared:32b',
                reasoningEffort: ReasoningEffort.high,
              ),
            )
            .toList();
        expect(events.whereType<LlmDoneEvent>().single.response.content, 'ok');
        expect(chatCalls, equals(1));
        expect(showCalls, equals(1));
        expect(capturedThink, equals('high'));

        // Step 3: After 10m TTL expires, next call re-probes /api/show once.
        now = now.add(const Duration(minutes: 10, seconds: 1));
        await driver
            .chatStream(
              _buildOllamaRequest(
                'local-ollama/custom-shared:32b',
                reasoningEffort: ReasoningEffort.medium,
              ),
            )
            .drain<void>();
        expect(showCalls, equals(2));
        expect(capturedThink, equals('medium'));

        // Step 4: invalidateAll() forces fresh /api/show on next call.
        sharedMetadata.invalidateAll();
        await resolver.resolve(model);
        expect(showCalls, equals(3));
      },
    );

    test(
      '(a-2) shared OllamaMetadataClient also deduplicates /api/show inside LlmChatSyscallExecutor end-to-end and for ollama-cloud',
      () async {
        final tempDir = createTempTestDir('fm_wp2_shared_meta_');

        var localShowCalls = 0;
        var cloudShowCalls = 0;
        var psLoaded = false;

        final mockClient = MockClient.streaming((request, bodyStream) async {
          await bodyStream.drain<void>();
          if (request.url.path.endsWith('/api/ps')) {
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'models': psLoaded
                        ? <Map<String, dynamic>>[
                            <String, dynamic>{
                              'name': 'shared-e2e:12b',
                              'context_length': 32768,
                            },
                          ]
                        : const <Map<String, dynamic>>[],
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/show')) {
            if (request.url.host == 'ollama.com') {
              cloudShowCalls++;
            } else {
              localShowCalls++;
            }
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'model_info': <String, dynamic>{
                      'qwen.context_length': 131072,
                    },
                    'thinking': <String, dynamic>{
                      'values': <Object>['low', 'medium', 'high'],
                    },
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/chat')) {
            psLoaded = true;
            final ndjson = '${jsonEncode(<String, dynamic>{
              'message': <String, dynamic>{'role': 'assistant', 'content': 'done'},
              'done': true,
              'prompt_eval_count': 15,
              'eval_count': 4,
            })}\n';
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode(ndjson)),
              200,
            );
          }
          fail('Unexpected URL: ${request.url}');
        });

        final sharedMetadata = OllamaMetadataClient(httpClient: mockClient);
        final resolver = ContextWindowResolver(
          localOllamaBaseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          ollamaMetadataClient: sharedMetadata,
          processEnvironment: const <String, String>{
            'OLLAMA_API_KEY': 'cloud-key-secret',
          },
        );
        final router = LlmRouter.withDefaults(
          httpClient: mockClient,
          ollamaMetadataClient: sharedMetadata,
          localOllamaBaseUrl: 'http://127.0.0.1:11434',
          envLoader: LlmEnvLoader(
            processEnvironment: const <String, String>{
              'OLLAMA_API_KEY': 'cloud-key-secret',
            },
            currentDirectoryPath: tempDir.path,
          ),
        );

        final auditLogger = AuditLogger(
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_e2e_meta',
        );
        final memory = VirtualContextMemory(
          sessionId: 'sess_e2e_meta',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        )..appendUserTurn('Hi');
        final pcb = ProcessControlBlock(
          pid: 1,
          name: 'lead',
          ring: ProtectionRing.ring2,
          state: ProcessState.running,
          cspace: CapabilityTable.stage2LeadAgent(),
          namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
          quota: const ResourceQuota(
            maxTotalTokens: 100000,
            maxUncachedPromptTokens: 100000,
          ),
          memory: memory,
        );
        final processTable = KernelProcessTable.stage2()..registerProcess(pcb);
        final gate = SyscallGate(
          processTable: processTable,
          approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
          ioCapper: IoPayloadCapper(workspaceHostRoot: tempDir.path),
          auditLogger: auditLogger,
        );
        final executor = LlmChatSyscallExecutor(
          router: router,
          auditLogger: auditLogger,
          contextWindowSource: resolver,
        );
        gate.registerSyscall(executor.buildDefinition());

        final res = await gate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: pcb.cspace.entries.first.handle,
            sessionId: 'sess_e2e_meta',
          ),
          SyscallRequest(
            name: 'sys_llm_chat',
            args: const <String, dynamic>{
              'model': 'local-ollama/shared-e2e:12b',
              'reasoningEffort': 'high',
            },
          ),
        );
        expect(res.ok, isTrue, reason: '${res.error}');
        expect(localShowCalls, equals(1));

        // Verify ollama-cloud also shares a single /api/show between resolver and driver.
        const cloudModel = ModelIdentifier(
          provider: LlmProviderId.ollamaCloud,
          modelName: 'cloud-model:70b',
        );
        final cloudWindow = await resolver.resolve(cloudModel);
        expect(cloudWindow.contextWindowTokens, equals(131072));
        expect(cloudShowCalls, equals(1));

        await router
            .chatStream(
              _buildOllamaRequest(
                'ollama-cloud/cloud-model:70b',
                reasoningEffort: ReasoningEffort.low,
              ),
            )
            .drain<void>();
        expect(cloudShowCalls, equals(1));

        await auditLogger.flush();
      },
    );

    test(
      '(b) reasoningEffort == null + /api/ps hit issues 0 POST /api/show calls',
      () async {
        var psCalls = 0;
        var showCalls = 0;
        var chatCalls = 0;
        Map<String, dynamic>? chatBody;

        final mockClient = MockClient.streaming((request, bodyStream) async {
          final bodyText = utf8.decode(await bodyStream.toBytes());
          if (request.url.path.endsWith('/api/ps')) {
            psCalls++;
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'models': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'name': 'gemma4:12b',
                        'context_length': 32768,
                      },
                    ],
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/show')) {
            showCalls++;
            fail('/api/show must not be called when /api/ps hits and reasoningEffort == null');
          }
          if (request.url.path.endsWith('/api/chat')) {
            chatCalls++;
            chatBody = jsonDecode(bodyText) as Map<String, dynamic>;
            final ndjson = '${jsonEncode(<String, dynamic>{
              'message': <String, dynamic>{'role': 'assistant', 'content': 'hi'},
              'done': true,
              'prompt_eval_count': 10,
              'eval_count': 2,
            })}\n';
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode(ndjson)),
              200,
            );
          }
          fail('Unexpected URL: ${request.url}');
        });

        final sharedMetadata = OllamaMetadataClient(httpClient: mockClient);
        final resolver = ContextWindowResolver(
          localOllamaBaseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          ollamaMetadataClient: sharedMetadata,
          processEnvironment: const <String, String>{},
        );
        final driver = OllamaDriver.local(
          baseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          metadataClient: sharedMetadata,
        );

        final spec = await resolver.resolve(
          const ModelIdentifier(
            provider: LlmProviderId.localOllama,
            modelName: 'gemma4:12b',
          ),
        );
        expect(spec.contextWindowTokens, equals(32768));
        expect(spec.isLoadedExact, isTrue);

        await driver
            .chatStream(
              _buildOllamaRequest(
                'local-ollama/gemma4:12b',
                reasoningEffort: null,
              ),
            )
            .drain<void>();

        expect(psCalls, equals(1));
        expect(chatCalls, equals(1));
        expect(showCalls, equals(0));
        expect(chatBody!.containsKey('think'), isFalse);
      },
    );

    test(
      '(c) transient /api/show failure: context window retries immediately ([D-204]) while thinking negative-caches 30s ([D-1005])',
      () async {
        var now = DateTime.utc(2026, 12, 2, 12, 0, 0);
        var showCalls = 0;
        var failShow = true;
        final sentThinkValues = <Object?>[];

        final mockClient = MockClient.streaming((request, bodyStream) async {
          final bodyText = utf8.decode(await bodyStream.toBytes());
          if (request.url.path.endsWith('/api/ps')) {
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'models': const <Map<String, dynamic>>[],
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/show')) {
            showCalls++;
            if (failShow) {
              return http.StreamedResponse(
                Stream<List<int>>.value(utf8.encode('temporary 503')),
                503,
              );
            }
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode(<String, dynamic>{
                    'parameters': 'num_ctx 65536\n',
                    'thinking': <String, dynamic>{
                      'values': <Object>[false, 'low', 'medium', 'high'],
                    },
                  }),
                ),
              ),
              200,
            );
          }
          if (request.url.path.endsWith('/api/chat')) {
            final decoded = jsonDecode(bodyText) as Map<String, dynamic>;
            sentThinkValues.add(decoded['think']);
            final ndjson = '${jsonEncode(<String, dynamic>{
              'message': <String, dynamic>{'role': 'assistant', 'content': 'ok'},
              'done': true,
            })}\n';
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode(ndjson)),
              200,
            );
          }
          fail('Unexpected URL: ${request.url}');
        });

        final sharedMetadata = OllamaMetadataClient(
          httpClient: mockClient,
          clock: () => now,
        );
        final resolver = ContextWindowResolver(
          localOllamaBaseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          ollamaMetadataClient: sharedMetadata,
          processEnvironment: const <String, String>{},
        );
        final driver = OllamaDriver.local(
          baseUrl: 'http://127.0.0.1:11434',
          httpClient: mockClient,
          metadataClient: sharedMetadata,
        );

        const model = ModelIdentifier(
          provider: LlmProviderId.localOllama,
          modelName: 'flaky-model:14b',
        );

        // 1. First thinking probe fails (503) -> sets 30s negative thinking cache + boolean fallback.
        await driver
            .chatStream(
              _buildOllamaRequest(
                'local-ollama/flaky-model:14b',
                reasoningEffort: ReasoningEffort.high,
              ),
            )
            .drain<void>();
        expect(showCalls, equals(1));
        expect(sentThinkValues.last, equals(true));

        // 2. At +10s (within 30s negative TTL): thinking probe does NOT retry /api/show ([D-1005]).
        now = now.add(const Duration(seconds: 10));
        await driver
            .chatStream(
              _buildOllamaRequest(
                'local-ollama/flaky-model:14b',
                reasoningEffort: ReasoningEffort.high,
              ),
            )
            .drain<void>();
        expect(showCalls, equals(1));
        expect(sentThinkValues.last, equals(true));

        // 3. Still at +10s (within 30s negative TTL): ContextWindowResolver MUST retry immediately ([D-204]).
        final fallbackSpec = await resolver.resolve(model);
        expect(showCalls, equals(2));
        expect(fallbackSpec.source, equals('fallback:local-ollama'));

        // 4. At +15s (still within 30s): server recovers; ContextWindowResolver retries immediately,
        //    populates 10m positive cache, and clears thinkingNegativeUntilUtc.
        now = now.add(const Duration(seconds: 5));
        failShow = false;
        final recoveredSpec = await resolver.resolve(model);
        expect(showCalls, equals(3));
        expect(recoveredSpec.contextWindowTokens, equals(65536));
        expect(recoveredSpec.source, equals('local-ollama:/api/show:num_ctx'));

        // 5. Immediately after recovery: OllamaDriver gets the positive cached capability with 0 extra HTTP.
        await driver
            .chatStream(
              _buildOllamaRequest(
                'local-ollama/flaky-model:14b',
                reasoningEffort: ReasoningEffort.medium,
              ),
            )
            .drain<void>();
        expect(showCalls, equals(3));
        expect(sentThinkValues.last, equals('medium'));
      },
    );

    test(
      '(d) OllamaDriver connection failure returns EPROVIDER PROVIDER_UNREACHABLE with secret redaction (#7)',
      () async {
        const secret = 'ollama-secret-token-xyz';
        final redactor = SecretRedactor()..registerSecret(secret);
        final client = _TrackingClient((request) async {
          throw SocketException(
            'Connection refused for key=$secret',
          );
        });

        final driver = OllamaDriver.local(
          baseUrl: 'http://127.0.0.1:11434',
          httpClient: client,
          redactor: redactor,
        );

        await expectLater(
          driver
              .chatStream(_buildOllamaRequest('local-ollama/gemma4:12b'))
              .toList(),
          throwsA(
            isA<LlmDriverException>()
                .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
                .having(
                  (e) => e.error.reason,
                  'reason',
                  'PROVIDER_UNREACHABLE',
                )
                .having((e) => e.error.recoverable, 'recoverable', isTrue)
                .having(
                  (e) => e.error.message,
                  'message',
                  isNot(contains(secret)),
                )
                .having(
                  (e) => e.error.message,
                  'message',
                  contains(SecretRedactor.redactedToken),
                ),
          ),
        );
      },
    );
  });

  group('LlmHttpTransport & LlmSseDecoder & ProviderEndpointRegistry ([D-1304])', () {
    test('LlmHttpTransport respects injected client ownership, cancellation, timeout, and network errors', () async {
      final injected = _TrackingClient((req) async {
        throw const SocketException('unreachable');
      });
      final transport = LlmHttpTransport(
        providerDisplayName: 'TestProvider',
        httpClient: injected,
        requestTimeout: const Duration(milliseconds: 50),
      );
      expect(transport.ownsClient, isFalse);

      // Pre-cancelled token does not call client.send.
      final preCancelledSource = CancellationTokenSource()..cancel();
      await expectLater(
        transport.send(
          http.Request('POST', Uri.parse('http://127.0.0.1:1/test')),
          cancelToken: preCancelledSource.token,
        ),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.ecancelled)
              .having((e) => e.error.reason, 'reason', 'CANCELLED'),
        ),
      );
      expect(injected.sendCount, equals(0));

      // SocketException maps to PROVIDER_UNREACHABLE.
      await expectLater(
        transport.send(
          http.Request('POST', Uri.parse('http://127.0.0.1:1/test')),
        ),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'PROVIDER_UNREACHABLE'),
        ),
      );
      expect(injected.sendCount, equals(1));

      // close() MUST NOT close injected client.
      transport.close();
      expect(injected.closed, isFalse);

      // Stream cancellation mid-stream terminates with ecancelled.
      final streamController = StreamController<String>();
      final tokenSource = CancellationTokenSource();
      final wrapped = transport.withStreamCancellation(
        streamController.stream,
        tokenSource.token,
      );
      final received = <String>[];
      final errorFuture = expectLater(
        wrapped.forEach(received.add),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.ecancelled)
              .having((e) => e.error.reason, 'reason', 'CANCELLED'),
        ),
      );
      streamController.add('chunk1');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      tokenSource.cancel();
      await errorFuture;
      expect(received, equals(<String>['chunk1']));
      await streamController.close();
    });

    test('LlmSseDecoder handles comments, event headers, [DONE], EOF, and malformed UTF-8', () async {
      const decoder = LlmSseDecoder();
      final bytes = <int>[
        ...utf8.encode(': keep-alive\n\n'),
        ...utf8.encode('event: message\n'),
        ...utf8.encode('data: {"text":"hello"}\n\n'),
        // Malformed UTF-8 byte sequence inside comment should not crash decoder.
        0x3A, 0x20, 0xFF, 0xFE, 0x0A,
        ...utf8.encode('data: {"text":"world"}\n'),
        ...utf8.encode('data: [DONE]\n'),
        ...utf8.encode('data: {"text":"ignored_after_done"}\n'),
      ];

      final frames = await decoder
          .decodeBytes(Stream<List<int>>.value(bytes))
          .toList();
      expect(frames, hasLength(2));
      expect(frames[0].event, equals('message'));
      expect(frames[0].data, equals('{"text":"hello"}'));
      expect(frames[1].event, isNull);
      expect(frames[1].data, equals('{"text":"world"}'));
    });

    test('ProviderEndpointRegistry & OpenAiCompatDriver.resolveApiKey unify key/URL rules', () {
      expect(
        ProviderEndpointRegistry.normalizeOllamaRootUri('http://0.0.0.0:11434/v1/')
            .toString(),
        equals('http://127.0.0.1:11434'),
      );
      expect(
        ProviderEndpointRegistry.normalizeOllamaRootUri('[::]').toString(),
        equals('http://127.0.0.1:11434'),
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenAiCompatChatUri(
          'http://0.0.0.0:8080/v1/',
        ).toString(),
        equals('http://127.0.0.1:8080/v1/chat/completions'),
      );

      final emptyEnv = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        currentDirectoryPath: Directory.systemTemp.path,
      );

      final orDriver = OpenRouterDriver(envLoader: emptyEnv);
      addTearDown(orDriver.close);
      final orKeyRes = orDriver.resolveApiKey();
      expect(orKeyRes.ok, isFalse);
      expect(orKeyRes.error!.code, equals(SyscallErrorCode.eprovider));
      expect(orKeyRes.error!.reason, equals('MISSING_API_KEY'));

      final nousDriver = NousPortalDriver(envLoader: emptyEnv, apiKey: 'nk-123');
      addTearDown(nousDriver.close);
      final nousKeyRes = nousDriver.resolveApiKey();
      expect(nousKeyRes.ok, isTrue);
      expect(nousKeyRes.value, equals('nk-123'));

      final localCompat = LocalOpenAiCompatDriver(
        baseUrl: 'http://127.0.0.1:8080',
        envLoader: emptyEnv,
      );
      addTearDown(localCompat.close);
      final localKeyRes = localCompat.resolveApiKey();
      expect(localKeyRes.ok, isTrue);
      expect(localKeyRes.value, isNull);
    });
  });
}
