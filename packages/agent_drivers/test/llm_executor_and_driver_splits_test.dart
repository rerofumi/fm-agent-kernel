import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

class _InMemoryAuditSink implements AuditLogSink {
  final List<Map<String, dynamic>> llmIoRecords = <Map<String, dynamic>>[];

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) async {
    if (fileName == 'llm_io.jsonl') {
      llmIoRecords.add(jsonDecode(encodedJsonLine) as Map<String, dynamic>);
    }
  }

  @override
  Future<void> flush() async {}
}

class _StubDriver implements LlmDriver {
  _StubDriver({
    required this.providerId,
    required this.handler,
  });

  @override
  final LlmProviderId providerId;
  final Stream<LlmStreamEvent> Function(LlmChatRequest request) handler;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) =>
      handler(request);
}

class _BlockingAfterHook implements LlmHook {
  @override
  String get name => 'test_after_block';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async =>
      const LlmHookAllow();

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async {
    return const LlmHookAfterBlock(
      reason: 'POLICY_DENIED',
      message: 'Blocked response after token spend',
    );
  }
}

VirtualContextMemory _createMemory() {
  return VirtualContextMemory(
    sessionId: 'sess-splits',
    systemInstruction: PinnedSystemInstruction(
      instruction: 'sys',
      tools: const <SyscallToolSchema>[],
    ),
  );
}

ProcessControlBlock _createPcb({
  required String workspaceRoot,
  int pid = 1,
  String name = 'lead',
  ProcessProfileId? profile,
}) {
  return ProcessControlBlock(
    pid: pid,
    name: name,
    ring: ProtectionRing.ring2,
    profile: profile,
    cspace: CapabilityTable.stage1LeadAgent(),
    quota: ResourceQuota.stage1Default,
    namespace: VfsNamespace(workspaceHostRoot: workspaceRoot),
    memory: _createMemory(),
  );
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('fm_llm_splits_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('LlmChatSyscallExecutor splits & single terminal audit ([D-1909])', () {
    test('CaseAPageDeltaTransaction rolls back uncommitted mutation and commits idempotently', () {
      final memory = _createMemory();
      memory.ephemeralSegment.dynamicContextSummary = 'original';
      const pager = ContextPager();

      final tx1 = CaseAPageDeltaTransaction(
        memory: memory,
        pager: pager,
        prevDynamicContextSummary: 'original',
        pendingNextStates: const <String,
            ({bool resident, PageFreshnessStatus freshness})>{
          'p1': (resident: false, freshness: PageFreshnessStatus.fresh),
        },
      );
      memory.ephemeralSegment.dynamicContextSummary = 'original\n\ndelta';
      tx1.disposeRollbackIfUncommitted();
      expect(memory.ephemeralSegment.dynamicContextSummary, 'original');
      expect(memory.notifiedPageDirectoryStates, isEmpty);

      final page = memory.pageTable.registerHistoryPage(
        kind: PageKind.fileView,
        historyTurnIndex: 0,
        currentTurn: 1,
        dirty: false,
        estimatedTokens: 10,
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          virtualPath: '/workspace/a.dart',
          replayArgs: const <String, dynamic>{'path': '/workspace/a.dart'},
        ),
      )..resident = false;

      final tx2 = CaseAPageDeltaTransaction(
        memory: memory,
        pager: pager,
        prevDynamicContextSummary: 'original',
        pendingNextStates: <String,
            ({bool resident, PageFreshnessStatus freshness})>{
          page.pageId: (resident: false, freshness: PageFreshnessStatus.fresh),
        },
      );
      memory.ephemeralSegment.dynamicContextSummary = 'original\n\ndelta';
      tx2.commit();
      tx2.disposeRollbackIfUncommitted();
      expect(tx2.isCommitted, isTrue);
      expect(memory.ephemeralSegment.dynamicContextSummary, 'original\n\ndelta');
      expect(memory.notifiedPageDirectoryStates.containsKey(page.pageId), isTrue);
    });

    test('LlmMediaInputResolver denies WebResearcher and missing MediaBlobStore', () async {
      const resolver = LlmMediaInputResolver(
        visionCapabilityResolver: VisionCapabilityResolver(),
      );
      final webPcb = _createPcb(
        workspaceRoot: tempDir.path,
        pid: 2,
        name: 'researcher',
        profile: ProcessProfileId.webResearcher,
      );
      final imgRef = ImageAttachmentRef(
        mediaId: 'img_12345678',
        sha256: 'a' * 64,
        mimeType: 'image/png',
        byteLength: 4,
        width: 1,
        height: 1,
      );

      final denied = await resolver.resolveMediaBlobs(
        pcb: webPcb,
        sessionId: 's1',
        projectedImages: <ImageAttachmentRef>[imgRef],
      );
      expect(denied.ok, isFalse);
      expect(denied.error!.code, SyscallErrorCode.eperm);
      expect(denied.error!.reason, 'MEDIA_ACCESS_DENIED');

      final leadPcb = _createPcb(workspaceRoot: tempDir.path);
      final missingStore = await resolver.resolveMediaBlobs(
        pcb: leadPcb,
        sessionId: 's1',
        projectedImages: <ImageAttachmentRef>[imgRef],
      );
      expect(missingStore.ok, isFalse);
      expect(missingStore.error!.code, SyscallErrorCode.eio);
      expect(missingStore.error!.reason, 'MEDIA_BLOB_STORE_UNAVAILABLE');
    });

    test('afterLlmResponse block emits single terminal audit, records usage (anti-quota-evasion), and rolls back Case A', () async {
      final sink = _InMemoryAuditSink();
      final auditLogger = AuditLogger(
        workspaceHostRoot: tempDir.path,
        sessionId: 'sess-audit-1',
        redactor: SecretRedactor(),
        sink: sink,
      );
      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.openai: _StubDriver(
            providerId: LlmProviderId.openai,
            handler: (_) => Stream<LlmStreamEvent>.value(
              LlmDoneEvent(
                LlmChatResponse(
                  content: 'secret output',
                  toolCalls: const <LlmToolCallSpec>[],
                  finishReason: 'stop',
                  endpoint: 'https://api.openai.com/v1/responses',
                  usage: const LlmUsageTelemetry(
                    promptTokens: 120,
                    completionTokens: 30,
                    totalTokens: 150,
                    durationMs: 12,
                  ),
                ),
              ),
            ),
          ),
        },
      );

      final executor = LlmChatSyscallExecutor(
        router: router,
        auditLogger: auditLogger,
        llmHooks: <LlmHook>[_BlockingAfterHook()],
      );

      final pcb = _createPcb(workspaceRoot: tempDir.path)
        ..memory.ephemeralSegment.currentUserInput = 'hi';

      final res = await executor.execute(
        SyscallExecutionContext(
          syscallName: 'sys_llm_chat',
          syscallSeq: 1,
          pcb: pcb,
          context: const SyscallContext(
            sessionId: 'sess-audit-1',
            pid: 1,
            capHandle: CapHandle('cap_workspace_rw'),
          ),
          args: const <String, dynamic>{'model': 'openai/gpt-5'},
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.reason, 'HOOK_BLOCKED');
      expect(pcb.quotaUsage.totalTokensUsed, 150);
      expect(sink.llmIoRecords.length, 1);
      expect(sink.llmIoRecords.single['ok'], isFalse);
      expect(sink.llmIoRecords.single['totalTokens'], 150);
    });
  });

  group('Gemini & OpenAI split codecs and fallback orchestration ([D-1909])', () {
    test('GeminiWireCodec sanitizes schema and coalesces consecutive tool turns', () {
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-3-pro',
        ),
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(
              role: ProjectedRole.user,
              content: 'run tools',
              segmentIndex: 2,
            ),
            ProjectedMessage(
              role: ProjectedRole.tool,
              toolName: 'tool_a',
              content: '{"ok":true}',
              segmentIndex: 1,
            ),
            ProjectedMessage(
              role: ProjectedRole.tool,
              toolName: 'tool_b',
              content: 'plain output',
              segmentIndex: 1,
            ),
          ],
          tools: <SyscallToolSchema>[
            SyscallToolSchema(
              name: 'tool_a',
              description: 'desc',
              parametersJsonSchema: <String, dynamic>{
                r'$schema': 'https://json-schema.org/draft/2020-12/schema',
                'type': 'object',
                'additionalProperties': false,
                'properties': <String, dynamic>{
                  'x': <String, dynamic>{'type': 'string', 'default': 'a'},
                  'assigneePersonaId': <String, dynamic>{
                    'type': <String>['string', 'null'],
                  },
                  'dependsOnCardIds': <String, dynamic>{
                    'type': <String>['array', 'null'],
                    'items': <String, dynamic>{'type': 'string'},
                  },
                  'onlyNull': <String, dynamic>{
                    'type': <String>['null'],
                  },
                },
              },
            ),
          ],
        ),
        turnIndex: 0,
        reasoningEffort: ReasoningEffort.high,
      );

      final body = GeminiWireCodec.buildRequestBody(req);
      final contents = body['contents'] as List<dynamic>;
      expect(contents.length, 2);
      final toolTurn = contents[1] as Map<String, dynamic>;
      expect(toolTurn['role'], 'user');
      expect((toolTurn['parts'] as List<dynamic>).length, 2);

      final tools = body['tools'] as List<dynamic>;
      final decl = ((tools.first as Map)['functionDeclarations'] as List).first
          as Map<String, dynamic>;
      final params = decl['parameters'] as Map<String, dynamic>;
      final props = params['properties'] as Map<String, dynamic>;
      expect(params.containsKey(r'$schema'), isFalse);
      expect(params.containsKey('additionalProperties'), isFalse);
      expect((props['x'] as Map).containsKey('default'), isFalse);
      expect(
        props['assigneePersonaId'],
        equals(<String, dynamic>{'type': 'string', 'nullable': true}),
      );
      expect(
        props['dependsOnCardIds'],
        equals(<String, dynamic>{
          'type': 'array',
          'nullable': true,
          'items': <String, dynamic>{'type': 'string'},
        }),
      );
      expect(
        props['onlyNull'],
        equals(<String, dynamic>{'nullable': true}),
      );
    });

    test('OpenAiResponsesStreamParser hydrates EOF output and OpenAiDriver performs 1-time 400 fallback', () async {
      final redactor = SecretRedactor();
      final transport = LlmHttpTransport(
        providerDisplayName: 'OpenAI',
        redactor: redactor,
      );
      final ssePayload = 'data: ${jsonEncode(<String, dynamic>{
            'type': 'response.output_item.done',
            'output_index': 0,
            'item': <String, dynamic>{
              'type': 'message',
              'content': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'output_text', 'text': 'hello EOF'},
              ],
            },
          })}\n\n';
      final events = await OpenAiResponsesStreamParser.parseResponsesSseStream(
        Stream<List<int>>.value(Uint8List.fromList(utf8.encode(ssePayload))),
        transport: transport,
        redactor: redactor,
        stopwatch: Stopwatch()..start(),
        endpointStr: 'https://api.openai.com/v1/responses',
      ).toList();
      final done = events.whereType<LlmDoneEvent>().single;
      expect(done.response.content, 'hello EOF');
      transport.close();

      var attempts = 0;
      final mockClient = MockClient.streaming((request, bodyStream) async {
        attempts++;
        final bodyText = await bodyStream.bytesToString();
        final bodyMap = jsonDecode(bodyText) as Map<String, dynamic>;
        if (attempts == 1) {
          expect(OpenAiResponsesWireCodec.hasReplayedReasoningItem(bodyMap), isTrue);
          return http.StreamedResponse(
            Stream<List<int>>.value(
              utf8.encode('{"error":{"code":"invalid_encrypted_content"}}'),
            ),
            400,
          );
        }
        expect(OpenAiResponsesWireCodec.hasReplayedReasoningItem(bodyMap), isFalse);
        final okJson = jsonEncode(<String, dynamic>{
          'status': 'completed',
          'output': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'message',
              'content': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'output_text', 'text': 'recovered'},
              ],
            },
          ],
          'usage': <String, dynamic>{'input_tokens': 10, 'output_tokens': 5},
        });
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(okJson)),
          200,
        );
      });

      final driver = OpenAiDriver(apiKey: 'sk-test', httpClient: mockClient);
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-5',
        ),
        stream: false,
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(
              role: ProjectedRole.assistant,
              content: 'prev',
              segmentIndex: 1,
              rawReasoningDetails: const <String, dynamic>{
                'format': OpenAiResponsesWireCodec.reasoningDetailsFormat,
                'output': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'reasoning',
                    'encrypted_content': 'enc_blob_123',
                  },
                ],
              },
            ),
            ProjectedMessage(
              role: ProjectedRole.user,
              content: 'next',
              segmentIndex: 2,
            ),
          ],
          tools: const <SyscallToolSchema>[],
        ),
        turnIndex: 1,
      );

      final driverEvents = await driver.chatStream(req).toList();
      expect(attempts, 2);
      expect(
        driverEvents.whereType<LlmDoneEvent>().single.response.content,
        'recovered',
      );
      driver.close();
    });
  });
}
