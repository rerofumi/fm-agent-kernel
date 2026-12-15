import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

Uint8List _buildPngWithTextChunk({
  int seed = 1,
  String? textChunkContent,
}) {
  Uint8List makeChunk(String type, List<int> data) {
    final typeBytes = ascii.encode(type);
    final chunk = Uint8List(12 + data.length);
    final bd = ByteData.sublistView(chunk);
    bd.setUint32(0, data.length, Endian.big);
    chunk.setRange(4, 8, typeBytes);
    chunk.setRange(8, 8 + data.length, data);
    var crc = 0xFFFFFFFF;
    for (var i = 4; i < 8 + data.length; i++) {
      crc ^= chunk[i];
      for (var b = 0; b < 8; b++) {
        crc = (crc & 1) != 0 ? ((crc >>> 1) ^ 0xEDB88320) : (crc >>> 1);
      }
    }
    bd.setUint32(8 + data.length, (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF, Endian.big);
    return chunk;
  }

  final out = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(
      makeChunk('IHDR', const <int>[
        0x00, 0x00, 0x00, 0x02, // width = 2
        0x00, 0x00, 0x00, 0x02, // height = 2
        0x08, 0x02, 0x00, 0x00, 0x00,
      ]),
    );
  if (textChunkContent != null) {
    out.add(makeChunk('tEXt', utf8.encode('Comment\x00$textChunkContent')));
  }
  out
    ..add(
      makeChunk('IDAT', <int>[
        0x08, 0xD7, 0x63,
        (seed & 0xFF), ((seed + 17) & 0xFF), ((seed + 33) & 0xFF),
        0x55, 0xAA, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0,
        0x00, 0x05, 0x00, 0x01,
      ]),
    )
    ..add(makeChunk('IEND', const <int>[]));
  return out.toBytes();
}

Map<String, dynamic> _pngImageBlock({
  int seed = 1,
  String? caption,
  String? textChunkContent,
}) {
  return <String, dynamic>{
    'type': 'image',
    'mimeType': 'image/png',
    'data': base64Encode(
      _buildPngWithTextChunk(seed: seed, textChunkContent: textChunkContent),
    ),
    'caption': ?caption,
  };
}

void _initBotHome(
  String botHomePath, {
  Map<String, String> personaModels = const <String, String>{
    'p1': 'openai/gpt-4o',
    'p2': 'openai/gpt-4o',
    'p_text': 'openai/gpt-3.5-turbo',
  },
  String defaultModel = 'openai/gpt-4o',
}) {
  initJjRepoAt(
    botHomePath,
    initialFiles: const <String, String>{'WORKSPACE.md': '# Workspace\n'},
    initialCommit: true,
    initialCommitMessage: 'init workspace',
  );
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nDefault\n');
  File(p.join(botHomePath, 'AGENTS.md'))
      .writeAsStringSync('# Agents\nDefault\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Default"\nicon: "preset:lead"\npreferred_model: "$defaultModel"\n',
  );

  for (final entry in personaModels.entries) {
    final dir = Directory(p.join(botHomePath, 'profiles', entry.key))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n${entry.key}\n');
    File(p.join(dir.path, 'AGENTS.md'))
        .writeAsStringSync('# Agents\n${entry.key}\n');
    File(p.join(dir.path, 'MEMORY.md'))
        .writeAsStringSync('# Memory\n${entry.key}\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "${entry.key}"\nicon: "preset:${entry.key}"\npreferred_model: "${entry.value}"\n',
    );
  }
  mustRunJjSync(botHomePath, const <String>['commit', '-m', '[genesis:default] init']);
}

class _RecordedGroupCall {
  _RecordedGroupCall({
    required this.personaId,
    required this.request,
    required this.isRoundRobin,
  });

  final String personaId;
  final LlmChatRequest request;
  final bool isRoundRobin;
}

class _PersonaAwareFakeDriver implements LlmDriver {
  _PersonaAwareFakeDriver(this._responder);

  final FutureOr<List<LlmStreamEvent>> Function(
    String personaId,
    LlmChatRequest request,
    bool isRoundRobin,
  ) _responder;

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  final List<_RecordedGroupCall> calls = <_RecordedGroupCall>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final userTexts = request.prompt.messages
        .where((m) => m.role == ProjectedRole.user)
        .map((m) => m.content)
        .toList();
    var personaId = 'unknown';
    for (var i = userTexts.length - 1; i >= 0; i--) {
      final m = RegExp(r'Your personaId: @([a-zA-Z0-9_-]+)')
          .firstMatch(userTexts[i]);
      if (m != null) {
        personaId = m.group(1)!;
        break;
      }
    }
    final lastUserText = userTexts.lastOrNull ?? '';
    final isRoundRobin = lastUserText.contains('[Group Chat Round-Robin Check:');
    calls.add(
      _RecordedGroupCall(
        personaId: personaId,
        request: request,
        isRoundRobin: isRoundRobin,
      ),
    );
    final events = await _responder(personaId, request, isRoundRobin);
    for (final e in events) {
      yield e;
    }
  }
}

ModelPolicy _testAllowPolicy({
  String openAiKey = 'test-openai-key',
}) {
  return ModelPolicy(
    config: ModelsConfig(
      providers: <LlmProviderId, ProviderModelsConfig>{
        for (final provider in LlmProviderId.values)
          provider: ProviderModelsConfig(
            provider: provider,
            enable: true,
            autoFetch: false,
            models: provider == LlmProviderId.openai
                ? const <String>['gpt-4o', 'gpt-3.5-turbo']
                : const <String>[],
          ),
      },
    ),
    envLoader: LlmEnvLoader(
      processEnvironment: <String, String>{
        'OPENAI_API_KEY': openAiKey,
        'OPENROUTER_API_KEY': 'test-openrouter-key',
      },
    ),
  );
}

void main() {
  group('ACP v1 image prompt, routing-after ingestion, group_chat_send, and 0B base64 [D-1706][D-1710][D-1712][D-1713]',
      () {
    test(
      'initialize advertises promptCapabilities.image: true without unknown root keys [REQ-07(1)][REQ-09]',
      () async {
        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(peer: serverPeer);
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await clientPeer.close(closeOutput: true);
          await server.dispose();
          await pair.close();
        });

        final initRes = await clientPeer.sendRequest(
          'initialize',
          <String, dynamic>{
            'protocolVersion': 1,
            'clientInfo': <String, dynamic>{'name': 'test', 'version': '1.0'},
            'clientCapabilities': const <String, dynamic>{},
          },
        ) as Map<String, dynamic>;

        expect(
          initRes.keys.toSet(),
          equals(<String>{
            'protocolVersion',
            'agentInfo',
            'agentCapabilities',
            'authMethods',
          }),
        );
        final caps = initRes['agentCapabilities'] as Map<String, dynamic>;
        expect(
          caps['promptCapabilities'],
          equals(<String, dynamic>{
            'embeddedContext': true,
            'image': true,
          }),
        );
      },
    );

    test(
      'Mode A text+image & image-only session/prompt, sys_mem_pagein title, secret redaction, and 0B base64 across all outputs [REQ-07(2)][REQ-05(4)]',
      () async {
        final repoDir = initTempJjRepo(
          prefix: 'fm_wp5_mode_a_',
          initialFiles: const <String, String>{'hello.txt': 'hello\n'},
          initialCommit: true,
        );
        final recordedRequests = <LlmChatRequest>[];
        var callIndex = 0;
        String? capturedMediaId;

        final fakeDriver = ScriptedFakeLlmDriver(
          providerId: LlmProviderId.openai,
          onChat: (req, _) {
            recordedRequests.add(req);
            callIndex += 1;
            if (callIndex == 1) {
              final tailImages = req.prompt.messages.last.images;
              capturedMediaId = tailImages.single.mediaId;
              return <LlmStreamEvent>[
                const LlmTextDelta('Saw first image.'),
                makeLlmDoneEvent(content: 'Saw first image.'),
              ];
            }
            if (callIndex == 2) {
              return <LlmStreamEvent>[
                const LlmTextDelta('Saw image-only turn.'),
                makeLlmDoneEvent(content: 'Saw image-only turn.'),
              ];
            }
            if (callIndex == 3) {
              return <LlmStreamEvent>[
                LlmToolCallEvent(
                  LlmToolCallSpec(
                    id: 'call_pagein_1',
                    name: 'sys_mem_pagein',
                    arguments: <String, dynamic>{'mediaId': capturedMediaId},
                  ),
                ),
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'call_pagein_1',
                      name: 'sys_mem_pagein',
                      arguments: <String, dynamic>{'mediaId': capturedMediaId},
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              const LlmTextDelta('Re-inspected paged-in media.'),
              makeLlmDoneEvent(content: 'Re-inspected paged-in media.'),
            ];
          },
        );

        const secretToken = 'ghp_1234567890abcdefghijklmnopqrstuvwx';
        final pair = InMemoryAcpStreamPair();
        final notifications = <Map<String, dynamic>>[];
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            startupModel: 'openai/gpt-4o',
            modelPolicy: _testAllowPolicy(openAiKey: secretToken),
            bootstrapFactory: (cfg) {
              final envLoader = LlmEnvLoader(
                processEnvironment: const <String, String>{
                  'OPENAI_API_KEY': secretToken,
                },
              );
              return KernelBootstrap.create(
                cfg.copyWith(
                  envLoader: envLoader,
                  redactor: envLoader.redactor,
                  llmDrivers: <LlmProviderId, LlmDriver>{
                    LlmProviderId.openai: fakeDriver,
                  },
                ),
              );
            },
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onNotification: (method, params) {
            notifications.add(<String, dynamic>{
              'method': method,
              'params': params,
            });
          },
        );
        addTearDown(() async {
          await clientPeer.close(closeOutput: true);
          await server.dispose();
          await pair.close();
        });

        final newRes = await clientPeer.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': repoDir.path,
            'mcpServers': const <Object>[],
          },
        ) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        final rawPng1 = _buildPngWithTextChunk(
          seed: 42,
          textChunkContent: 'PRIVATE_GPS_MARKER_12345',
        );
        final rawB64_1 = base64Encode(rawPng1);
        final strippedSanitize1 = PureDartImageSanitizer.validateAndStrip(
          declaredMimeType: 'image/png',
          bytes: rawPng1,
        );
        expect(strippedSanitize1.ok, isTrue);
        final strippedB64_1 = base64Encode(strippedSanitize1.value!.strippedBytes);
        final b64Probe = strippedB64_1.substring(8, 36);

        // Turn 1: text + image with secret caption and tEXt chunk to strip.
        final prompt1 = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'Describe this PNG.'},
              <String, dynamic>{
                'type': 'image',
                'mimeType': 'image/png',
                'data': rawB64_1,
                'caption': 'screenshot with $secretToken inside',
              },
            ],
          },
        ) as Map<String, dynamic>;
        expect(prompt1['stopReason'], equals('end_turn'));
        expect(recordedRequests, hasLength(1));
        expect(recordedRequests.first.resolvedImages, hasLength(1));
        expect(capturedMediaId, isNotNull);

        // Verify EXIF/tEXt-stripped blob exists under Mode A context directory.
        final encodedCtx = SessionKey.encodeContextDirectoryName(
          'session:$sessionId',
        );
        final mediaDir = Directory(
          p.join(repoDir.path, '.agent_os', 'media', encodedCtx),
        );
        expect(mediaDir.existsSync(), isTrue);
        final blobFiles = mediaDir.listSync().whereType<File>().toList();
        expect(blobFiles, hasLength(1));
        final storedBytes = blobFiles.single.readAsBytesSync();
        expect(utf8.decode(storedBytes, allowMalformed: true),
            isNot(contains('PRIVATE_GPS_MARKER_12345')));

        // Turn 2: image-only turn (no text block).
        final rawPng2 = _buildPngWithTextChunk(seed: 99);
        final rawB64_2 = base64Encode(rawPng2);
        final prompt2 = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'image',
                'mimeType': 'image/png',
                'data': rawB64_2,
              },
            ],
          },
        ) as Map<String, dynamic>;
        expect(prompt2['stopReason'], equals('end_turn'));
        expect(recordedRequests, hasLength(2));
        expect(recordedRequests[1].resolvedImages, hasLength(1));

        // Turn 3: sys_mem_pagein({"mediaId": capturedMediaId}) re-projects past image.
        final prompt3 = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'Check first image again.'},
            ],
          },
        ) as Map<String, dynamic>;
        expect(prompt3['stopReason'], equals('end_turn'));
        expect(recordedRequests, hasLength(4));
        expect(
          recordedRequests[3].resolvedImages.containsKey(capturedMediaId),
          isTrue,
        );

        // Verify AcpEventMapper emitted `Page in media <mediaId>` title.
        final toolCalls = notifications
            .where((n) => n['method'] == 'session/update')
            .map((n) => (n['params'] as Map<String, dynamic>)['update']
                as Map<String, dynamic>)
            .where((u) => u['sessionUpdate'] == 'tool_call')
            .toList();
        expect(
          toolCalls.any((u) => u['title'] == 'Page in media $capturedMediaId'),
          isTrue,
        );

        // Verify chat_history records metadata.images, image-only placeholder, and redacted caption with intact sha256/mediaId.
        final historyRes = await clientPeer.sendRequest(
          '_fm_agent_os/chat_history',
          <String, dynamic>{
            'mode': 'single',
            'cwd': repoDir.path,
          },
        ) as Map<String, dynamic>;
        final entries = (historyRes['entries'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final userEntries =
            entries.where((e) => e['kind'] == 'user_message').toList();
        expect(userEntries, hasLength(3));

        final firstImages =
            (userEntries[0]['metadata'] as Map<String, dynamic>)['images']
                as List<dynamic>;
        expect(firstImages, hasLength(1));
        final firstMeta = firstImages.single as Map<String, dynamic>;
        expect(firstMeta['mediaId'], equals(capturedMediaId));
        expect(
          RegExp(r'^[0-9a-f]{64}$').hasMatch(firstMeta['sha256'] as String),
          isTrue,
        );
        expect(firstMeta['caption'], contains('<REDACTED>'));
        expect(firstMeta['caption'], isNot(contains(secretToken)));

        expect(userEntries[1]['text'], equals('[Attached 1 image(s)]'));
        expect(
          ((userEntries[1]['metadata'] as Map<String, dynamic>)['images']
                  as List<dynamic>)
              .length,
          equals(1),
        );

        // Flush audit logs & save snapshot, then verify 0 bytes of base64 across ALL output channels.
        await server.actorManager.saveSessionSnapshot(
          server.actorManager.getActiveById(sessionId)!,
        );

        final serializedNotifications = jsonEncode(notifications);
        final serializedHistory = jsonEncode(historyRes);
        expect(serializedNotifications, isNot(contains(b64Probe)));
        expect(serializedNotifications, isNot(contains(rawB64_1)));
        expect(serializedNotifications, isNot(contains(rawB64_2)));
        expect(serializedHistory, isNot(contains(b64Probe)));
        expect(serializedHistory, isNot(contains(rawB64_1)));
        expect(serializedHistory, isNot(contains(rawB64_2)));

        final agentOsDir = Directory(p.join(repoDir.path, '.agent_os'));
        final auditAndStateFiles = agentOsDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) =>
                f.path.endsWith('.jsonl') || f.path.endsWith('.json'))
            .toList();
        expect(auditAndStateFiles, isNotEmpty);
        for (final file in auditAndStateFiles) {
          final content = file.readAsStringSync();
          expect(
            content,
            isNot(contains(b64Probe)),
            reason: 'Base64 leaked into ${file.path}',
          );
          expect(
            content,
            isNot(contains(rawB64_1)),
            reason: 'Raw base64 leaked into ${file.path}',
          );
          expect(
            content,
            isNot(contains(secretToken)),
            reason: 'Unredacted secret leaked into ${file.path}',
          );
        }
      },
    );

    test(
      'Mode C direct 1:1 & @<personaId> routing saves blob only under effectiveContextId in botHome (external targetWorkspaceDir unpolluted) [REQ-07(2)][REQ-02]',
      () async {
        final targetRepo = initTempJjRepo(
          prefix: 'fm_wp5_mode_c_repo_',
          initialFiles: const <String, String>{'app.dart': 'void main() {}\n'},
          initialCommit: true,
        );
        final botHomeDir = createTempTestDir('fm_wp5_mode_c_home_');
        _initBotHome(
          botHomeDir.path,
          personaModels: const <String, String>{
            'kurumi': 'openai/gpt-4o',
          },
          defaultModel: 'openai/gpt-4o',
        );

        final fakeDriver = ScriptedFakeLlmDriver(
          providerId: LlmProviderId.openai,
          onChat: (req, _) => <LlmStreamEvent>[
            const LlmTextDelta('Routed image received.'),
            makeLlmDoneEvent(content: 'Routed image received.'),
          ],
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            defaultAgentHomeDir: botHomeDir.path,
            modelPolicy: _testAllowPolicy(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.openai: fakeDriver,
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await clientPeer.close(closeOutput: true);
          await server.dispose();
          await pair.close();
        });

        // Open legacy `chat:main` session for `default`.
        final newRes = await clientPeer.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': targetRepo.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHomeDir.path,
              'fm_agent_os/contextId': 'chat:main',
            },
          },
        ) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        // 1. Explicit `_meta["fm_agent_os/targetPersonaId"]: "kurumi"` from `chat:main` routes to
        //    `chat:direct:kurumi`; blob must be stored ONLY under `chat:direct:kurumi` (not `chat:main`).
        final explicitRoutedRes = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'check this UI'},
              _pngImageBlock(seed: 11),
            ],
            '_meta': const <String, dynamic>{
              'fm_agent_os/targetPersonaId': 'kurumi',
            },
          },
        ) as Map<String, dynamic>;
        expect(explicitRoutedRes['stopReason'], equals('end_turn'));

        final kurumiCtxDir = Directory(
          p.join(
            botHomeDir.path,
            '.agent_os',
            'media',
            SessionKey.encodeContextDirectoryName('chat:direct:kurumi'),
          ),
        );
        final mainCtxDir = Directory(
          p.join(
            botHomeDir.path,
            '.agent_os',
            'media',
            SessionKey.encodeContextDirectoryName('chat:main'),
          ),
        );
        expect(kurumiCtxDir.existsSync(), isTrue);
        expect(kurumiCtxDir.listSync().whereType<File>().length, equals(1));
        expect(mainCtxDir.existsSync(), isFalse);
        expect(
          Directory(p.join(targetRepo.path, '.agent_os', 'media')).existsSync(),
          isFalse,
        );

        // 2. Leading `@kurumi` mention on legacy `chat:main` routes to persona `kurumi` under `chat:main`.
        final mentionRoutedRes = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': '@kurumi check this too'},
              _pngImageBlock(seed: 14),
            ],
          },
        ) as Map<String, dynamic>;
        expect(mentionRoutedRes['stopReason'], equals('end_turn'));
        final mentionSummary = ((mentionRoutedRes['_meta']
            as Map<String, dynamic>)['fm_agent_os/turnSummary']
            as Map<String, dynamic>);
        expect(
          (mentionSummary['sessionKey'] as Map<String, dynamic>)['personaId'],
          equals('kurumi'),
        );
        expect(mainCtxDir.existsSync(), isTrue);
        expect(mainCtxDir.listSync().whereType<File>().length, equals(1));

        // 3. Image-only turn on `chat:main` safely skips legacy @mention routing and stores under `chat:main`.
        final imgOnlyMainRes = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              _pngImageBlock(seed: 12),
            ],
          },
        ) as Map<String, dynamic>;
        expect(imgOnlyMainRes['stopReason'], equals('end_turn'));
        expect(mainCtxDir.listSync().whereType<File>().length, equals(2));

        // 3. Direct 1:1 session (`chat:direct:kurumi`) image-only turn succeeds.
        final directRes = await clientPeer.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': targetRepo.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHomeDir.path,
              'fm_agent_os/personaId': 'kurumi',
              'fm_agent_os/contextId': 'chat:direct:kurumi',
            },
          },
        ) as Map<String, dynamic>;
        final directSessionId = directRes['sessionId'] as String;
        final directImgOnly = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': directSessionId,
            'prompt': <Map<String, dynamic>>[
              _pngImageBlock(seed: 13),
            ],
          },
        ) as Map<String, dynamic>;
        expect(directImgOnly['stopReason'], equals('end_turn'));
        expect(kurumiCtxDir.listSync().whereType<File>().length, equals(2));
      },
    );

    test(
      'Fail-closed zero-pollution on invalid prompts, uri, >4 images, corrupt image, and EDQUOT (0 timeline, 0 blobs, 0 turns, 0 LLM calls, 0 base64 in error) [REQ-07(3)]',
      () async {
        final repoDir = initTempJjRepo(
          prefix: 'fm_wp5_fail_closed_',
          initialFiles: const <String, String>{'a.txt': 'a\n'},
          initialCommit: true,
        );
        var llmCalls = 0;
        final fakeDriver = ScriptedFakeLlmDriver(
          providerId: LlmProviderId.openai,
          onChat: (req, _) {
            llmCalls += 1;
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'unexpected'),
            ];
          },
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            startupModel: 'openai/gpt-4o',
            modelPolicy: _testAllowPolicy(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.openai: fakeDriver,
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await clientPeer.close(closeOutput: true);
          await server.dispose();
          await pair.close();
        });

        final newRes = await clientPeer.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': repoDir.path,
            'mcpServers': const <Object>[],
          },
        ) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;
        final managed = server.actorManager.getActiveById(sessionId)!;

        Future<JsonRpcException> expectPromptError(List<dynamic> prompt) async {
          try {
            await clientPeer.sendRequest(
              'session/prompt',
              <String, dynamic>{
                'sessionId': sessionId,
                'prompt': prompt,
              },
            );
            fail('Expected JsonRpcException for invalid prompt');
          } on JsonRpcException catch (e) {
            return e;
          }
        }

        // 1. Empty text + 0 images -> -32602
        final eEmpty = await expectPromptError(const <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': '   '},
        ]);
        expect(eEmpty.code, equals(JsonRpcErrorCodes.invalidParams));

        // 2. Non-object element -> -32602
        final eNonObj = await expectPromptError(const <dynamic>['not-an-object']);
        expect(eNonObj.code, equals(JsonRpcErrorCodes.invalidParams));

        // 3. URI image -> -32602 IMAGE_URI_NOT_SUPPORTED
        final eUri = await expectPromptError(const <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'image',
            'mimeType': 'image/png',
            'uri': 'file:///C:/secret.png',
          },
        ]);
        expect(eUri.code, equals(JsonRpcErrorCodes.invalidParams));
        expect((eUri.data as Map<String, dynamic>)['reason'],
            equals('IMAGE_URI_NOT_SUPPORTED'));

        // 4. 5 images -> -32602 TOO_MANY_IMAGES
        final eTooMany = await expectPromptError(
          List<Map<String, dynamic>>.generate(
            5,
            (i) => _pngImageBlock(seed: i + 1),
          ),
        );
        expect(eTooMany.code, equals(JsonRpcErrorCodes.invalidParams));
        expect((eTooMany.data as Map<String, dynamic>)['reason'],
            equals('TOO_MANY_IMAGES'));

        // 5. Corrupt image bytes -> -32602 INVALID_IMAGE_FORMAT (no base64 echo in error)
        final corruptB64 = base64Encode(utf8.encode('NOT_A_REAL_PNG_PAYLOAD_XYZ'));
        final eCorrupt = await expectPromptError(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'image',
            'mimeType': 'image/png',
            'data': corruptB64,
          },
        ]);
        expect(eCorrupt.code, equals(JsonRpcErrorCodes.invalidParams));
        expect((eCorrupt.data as Map<String, dynamic>)['reason'],
            equals('INVALID_IMAGE_FORMAT'));
        expect(eCorrupt.message, isNot(contains(corruptB64)));
        expect(jsonEncode(eCorrupt.data), isNot(contains(corruptB64)));

        // Verify zero side effects across all 5 invalid requests above.
        final historyBeforeQuota = await clientPeer.sendRequest(
          '_fm_agent_os/chat_history',
          <String, dynamic>{'mode': 'single', 'cwd': repoDir.path},
        ) as Map<String, dynamic>;
        expect(historyBeforeQuota['entries'], isEmpty);
        expect(managed.bootstrap.pcb.memory.historySegment.turns, isEmpty);
        expect(llmCalls, equals(0));
        expect(
          Directory(p.join(repoDir.path, '.agent_os', 'media')).existsSync(),
          isFalse,
        );

        // 6. EDQUOT: pre-fill 50 blobs in the context dir, then send 51st via session/prompt.
        final blobStore = managed.bootstrap.mediaBlobStore as FileMediaBlobStore;
        final prefillItems = <MediaBlobWriteItem>[];
        for (var i = 0; i < 50; i++) {
          final bytes = _buildPngWithTextChunk(seed: 100 + i);
          final sanitized = PureDartImageSanitizer.validateAndStrip(
            declaredMimeType: 'image/png',
            bytes: bytes,
          ).value!;
          final digest = i.toRadixString(16).padLeft(64, 'a');
          prefillItems.add(
            MediaBlobWriteItem(
              ref: ImageAttachmentRef(
                mediaId: 'img_${digest.substring(0, 16)}',
                sha256: digest,
                mimeType: 'image/png',
                byteLength: sanitized.strippedBytes.length,
                width: sanitized.width,
                height: sanitized.height,
              ),
              strippedBytes: sanitized.strippedBytes,
            ),
          );
        }
        final prefillRes = await blobStore.putBlobsBatch(
          contextId: managed.sessionKey.contextId,
          items: prefillItems,
        );
        expect(prefillRes.ok, isTrue);

        final eQuota = await expectPromptError(<Map<String, dynamic>>[
          _pngImageBlock(seed: 250),
        ]);
        expect(eQuota.code, equals(JsonRpcErrorCodes.serverError));
        expect((eQuota.data as Map<String, dynamic>)['code'], equals('EDQUOT'));
        expect((eQuota.data as Map<String, dynamic>)['reason'],
            equals('MEDIA_QUOTA_EXCEEDED'));

        // Still 0 timeline entries, 0 history turns, 0 LLM calls, and blob count remains 50.
        final historyAfterQuota = await clientPeer.sendRequest(
          '_fm_agent_os/chat_history',
          <String, dynamic>{'mode': 'single', 'cwd': repoDir.path},
        ) as Map<String, dynamic>;
        expect(historyAfterQuota['entries'], isEmpty);
        expect(managed.bootstrap.pcb.memory.historySegment.turns, isEmpty);
        expect(llmCalls, equals(0));
        final ctxDir = Directory(
          p.join(
            repoDir.path,
            '.agent_os',
            'media',
            SessionKey.encodeContextDirectoryName(managed.sessionKey.contextId),
          ),
        );
        expect(ctxDir.listSync().whereType<File>().length, equals(50));
      },
    );

    test(
      'AcpServer wires shared ModelCatalogService into sessions for preflight VISION_NOT_SUPPORTED (0 LLM HTTP calls) [D-1712§2.1]',
      () async {
        final repoDir = initTempJjRepo(
          prefix: 'fm_wp5_shared_catalog_',
          initialFiles: const <String, String>{'x.txt': 'x\n'},
          initialCommit: true,
        );
        var llmCalls = 0;
        final fakeOpenRouter = ScriptedFakeLlmDriver(
          providerId: LlmProviderId.openRouter,
          onChat: (req, _) {
            llmCalls += 1;
            return <LlmStreamEvent>[makeLlmDoneEvent(content: 'should not run')];
          },
        );

        final mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => mockServer.close(force: true));
        unawaited(() async {
          await for (final request in mockServer) {
            if (request.uri.path.endsWith('/models')) {
              request.response
                ..statusCode = 200
                ..headers.contentType = ContentType.json
                ..write(
                  jsonEncode(<String, dynamic>{
                    'data': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'acme/text-only-pro',
                        'name': 'Text Only Pro',
                        'architecture': <String, dynamic>{
                          'input_modalities': <String>['text'],
                        },
                      },
                    ],
                  }),
                );
            } else {
              request.response.statusCode = 404;
            }
            await request.response.close();
          }
        }());

        final sharedCatalog = ModelCatalogService(
          openRouterBaseUrl:
              'http://${mockServer.address.address}:${mockServer.port}/api/v1',
        );
        addTearDown(sharedCatalog.close);

        // Pre-populate catalog cache via resolveOptions (as session/new does).
        final policy = ModelPolicy(
          config: ModelsConfig(
            providers: <LlmProviderId, ProviderModelsConfig>{
              LlmProviderId.openRouter: ProviderModelsConfig(
                provider: LlmProviderId.openRouter,
                enable: true,
              ),
            },
          ),
          envLoader: LlmEnvLoader(
            processEnvironment: const <String, String>{
              'OPENROUTER_API_KEY': 'test-key',
            },
          ),
        );
        await sharedCatalog.resolveOptions(policy);
        expect(
          sharedCatalog.cachedSupportsVision(
            ModelIdentifier.parse('openrouter/acme/text-only-pro').value!,
          ),
          isFalse,
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            startupModel: 'openrouter/acme/text-only-pro',
            modelPolicy: policy,
            modelCatalogService: sharedCatalog,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.openRouter: fakeOpenRouter,
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await clientPeer.close(closeOutput: true);
          await server.dispose();
          await pair.close();
        });

        final newRes = await clientPeer.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': repoDir.path,
            'mcpServers': const <Object>[],
          },
        ) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        await expectLater(
          clientPeer.sendRequest(
            'session/prompt',
            <String, dynamic>{
              'sessionId': sessionId,
              'prompt': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': 'See this?'},
                _pngImageBlock(seed: 7),
              ],
            },
          ),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['reason'],
                  'reason',
                  'VISION_NOT_SUPPORTED',
                ),
          ),
        );
        expect(llmCalls, equals(0));
      },
    );

    test(
      'JSON-RPC _fm_agent_os/group_chat_send: text+image, image-only, next-round sys_mem_pagein, invalid param rejection, mixed vision 3 patterns, and RV-002 counterexamples A/B/C [REQ-08][D-1713]',
      () async {
        final botHomeDir = createTempTestDir('fm_wp5_group_home_');
        _initBotHome(botHomeDir.path);

        String? scenario;
        String? capturedGroupMediaId;
        var p1Turn = 0;

        final fakeDriver = _PersonaAwareFakeDriver((personaId, req, isRr) {
          final currentImages = req.prompt.messages.last.images;
          if (currentImages.isNotEmpty) {
            capturedGroupMediaId ??= currentImages.first.mediaId;
          }

          if (scenario == 'basic_chain') {
            if (personaId == 'p1' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'p1 saw image! @p2 take a look.'),
              ];
            }
            if (personaId == 'p2' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'p2 also saw it.'),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          if (scenario == 'pagein_next_round') {
            if (personaId == 'p1' && !isRr) {
              p1Turn += 1;
              if (p1Turn == 1) {
                return <LlmStreamEvent>[
                  LlmToolCallEvent(
                    LlmToolCallSpec(
                      id: 'grp_pagein_1',
                      name: 'sys_mem_pagein',
                      arguments: <String, dynamic>{
                        'mediaId': capturedGroupMediaId,
                      },
                    ),
                  ),
                  makeLlmDoneEvent(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'grp_pagein_1',
                        name: 'sys_mem_pagein',
                        arguments: <String, dynamic>{
                          'mediaId': capturedGroupMediaId,
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'p1 re-checked image via pagein.'),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          if (scenario == 'mixed_both') {
            if (personaId == 'p1' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'p1 responded despite p_text skip.'),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          if (scenario == 'counterexample_a') {
            // Round-robin checking_intent: p2 returns [PASS], p1 speaks and mentions @p2.
            if (personaId == 'p1' && !isRr) {
              p1Turn += 1;
              if (p1Turn == 1) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(content: 'p1 starting without mention.'),
                ];
              }
            }
            if (personaId == 'p2' && isRr) {
              return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
            }
            if (personaId == 'default' && isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'default asks @p2 to inspect image.'),
              ];
            }
            if (personaId == 'p2' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  content:
                      'p2 saw ${currentImages.length} image(s) after PASS.',
                ),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          if (scenario == 'counterexample_b') {
            // p1 speaks -> round-robin checks p_text (skipped_vision_unsupported) ->
            // default speaks and mentions @p_text -> p_text MUST NOT hallucinate text-only!
            if (personaId == 'p1' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'p1 noticed something.'),
              ];
            }
            if (personaId == 'p2' && isRr) {
              return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
            }
            if (personaId == 'default' && isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'default mentions @p_text now.'),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          if (scenario == 'counterexample_c_r1') {
            if (personaId == 'p1' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'p1 saw R1 image.'),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          if (scenario == 'counterexample_c_r2') {
            if (personaId == 'p2' && !isRr) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  content: 'p2 saw R1 unread images=${currentImages.length}.',
                ),
              ];
            }
            return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
          }

          return <LlmStreamEvent>[makeLlmDoneEvent(content: '[PASS]')];
        });

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            defaultAgentHomeDir: botHomeDir.path,
            modelPolicy: _testAllowPolicy(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.openai: fakeDriver,
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await clientPeer.close(closeOutput: true);
          await server.dispose();
          await pair.close();
        });

        // 0. Invalid RPC arguments must fail with -32602 and 0 side effects.
        await expectLater(
          clientPeer.sendRequest('_fm_agent_os/group_chat_send', <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': 12345,
          }),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
          ),
        );
        await expectLater(
          clientPeer.sendRequest('_fm_agent_os/group_chat_send', <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': 'hi',
            'images': 'not-a-list',
          }),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
          ),
        );
        await expectLater(
          clientPeer.sendRequest('_fm_agent_os/group_chat_send', <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'images': const <dynamic>['not-a-map'],
          }),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
          ),
        );
        await expectLater(
          clientPeer.sendRequest('_fm_agent_os/group_chat_send', <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'images': const <Map<String, dynamic>>[
              <String, dynamic>{
                'mimeType': 'image/png',
                'uri': 'https://example.com/a.png',
              },
            ],
          }),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['reason'],
                  'reason',
                  'IMAGE_URI_NOT_SUPPORTED',
                ),
          ),
        );
        expect(fakeDriver.calls, isEmpty);
        expect(
          Directory(p.join(botHomeDir.path, '.agent_os', 'media')).existsSync(),
          isFalse,
        );

        // 1. Text + image group round: @p1 -> @p2 both see image on Step 1, checking_intent skips @p_text cleanly.
        scenario = 'basic_chain';
        final r1 = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p1 check this diagram',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 31)],
          },
        ) as Map<String, dynamic>;
        expect(r1['stopReason'], equals('converged_all_pass'));
        expect(r1['speakers'], equals(<String>['p1', 'p2']));
        expect(capturedGroupMediaId, isNotNull);

        final p1Call = fakeDriver.calls
            .firstWhere((c) => c.personaId == 'p1' && !c.isRoundRobin);
        final p2Call = fakeDriver.calls
            .firstWhere((c) => c.personaId == 'p2' && !c.isRoundRobin);
        expect(p1Call.request.resolvedImages.containsKey(capturedGroupMediaId),
            isTrue);
        expect(p2Call.request.resolvedImages.containsKey(capturedGroupMediaId),
            isTrue);

        // 2. Next round: p1 re-projects past image via sys_mem_pagein.
        scenario = 'pagein_next_round';
        p1Turn = 0;
        final callsBeforePagein = fakeDriver.calls.length;
        final r2 = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p1 check diagram again',
          },
        ) as Map<String, dynamic>;
        expect(r2['stopReason'], equals('converged_all_pass'));
        final pageinStep2Call = fakeDriver.calls
            .skip(callsBeforePagein)
            .where((c) => c.personaId == 'p1' && !c.isRoundRobin)
            .elementAt(1);
        expect(
          pageinStep2Call.request.resolvedImages
              .containsKey(capturedGroupMediaId),
          isTrue,
        );

        // 3. Image-only group_chat_send (message omitted) succeeds.
        scenario = 'basic_chain';
        final rImgOnly = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'defaultResponderPersonaId': 'p1',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 32)],
          },
        ) as Map<String, dynamic>;
        expect(rImgOnly['stopReason'], equals('converged_all_pass'));
        expect(rImgOnly['speakers'], contains('p1'));

        // 4. Mixed Vision Pattern (b): @p_text + @p1 simultaneous mention -> system_notice + @p1 continues.
        scenario = 'mixed_both';
        final rMixed = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p_text @p1 review this screenshot',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 33)],
          },
        ) as Map<String, dynamic>;
        expect(rMixed['stopReason'], equals('converged_all_pass'));
        expect(rMixed['speakers'], equals(<String>['p1']));
        final mixedEntries = (rMixed['appendedEntries'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(
          mixedEntries.any(
            (e) =>
                e['kind'] == 'system_notice' &&
                (e['metadata'] as Map<String, dynamic>)['reason'] ==
                    'VISION_NOT_SUPPORTED',
          ),
          isTrue,
        );

        // 5. Mixed Vision Pattern (c): @p_text solo mention -> stopReason == 'error', error.reason == 'VISION_NOT_SUPPORTED', 0 hallucination.
        final callsBeforeSolo = fakeDriver.calls.length;
        final rSolo = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p_text only you look at this',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 34)],
          },
        ) as Map<String, dynamic>;
        expect(rSolo['stopReason'], equals('error'));
        expect(rSolo['speakers'], isEmpty);
        expect(
          (rSolo['error'] as Map<String, dynamic>)['reason'],
          equals('VISION_NOT_SUPPORTED'),
        );
        expect(
          fakeDriver.calls
              .skip(callsBeforeSolo)
              .where((c) => c.personaId == 'p_text'),
          isEmpty,
        );

        // 6. RV-002 Counterexample A: p2 returns [PASS] in checking_intent, then default mentions @p2 in same round -> p2 MUST receive image.
        scenario = 'counterexample_a';
        p1Turn = 0;
        final callsBeforeA = fakeDriver.calls.length;
        final rA = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p1 start discussion',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 35)],
          },
        ) as Map<String, dynamic>;
        expect(rA['speakers'], contains('p2'));
        final p2SpeakCallA = fakeDriver.calls
            .skip(callsBeforeA)
            .firstWhere((c) => c.personaId == 'p2' && !c.isRoundRobin);
        expect(p2SpeakCallA.request.resolvedImages, isNotEmpty);

        // 7. RV-002 Counterexample B: p_text skipped in checking_intent, then default mentions @p_text -> NO text-only hallucination, emits system_notice.
        scenario = 'counterexample_b';
        final callsBeforeB = fakeDriver.calls.length;
        final rB = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p1 check this',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 36)],
          },
        ) as Map<String, dynamic>;
        expect(
          fakeDriver.calls
              .skip(callsBeforeB)
              .where((c) => c.personaId == 'p_text'),
          isEmpty,
        );
        final bEntries = (rB['appendedEntries'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(
          bEntries.any(
            (e) =>
                e['kind'] == 'system_notice' &&
                (e['metadata'] as Map<String, dynamic>)['personaId'] ==
                    'p_text' &&
                (e['metadata'] as Map<String, dynamic>)['reason'] ==
                    'VISION_NOT_SUPPORTED',
          ),
          isTrue,
        );

        // 8. RV-002 Counterexample C: Round 1 image for @p1 (p2 passes) -> Round 2 text-only @p2 sees R1 unread image.
        scenario = 'counterexample_c_r1';
        await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p1 look at R1 photo',
            'images': <Map<String, dynamic>>[_pngImageBlock(seed: 37)],
          },
        );
        scenario = 'counterexample_c_r2';
        final callsBeforeC2 = fakeDriver.calls.length;
        final rC2 = await clientPeer.sendRequest(
          '_fm_agent_os/group_chat_send',
          <String, dynamic>{
            'agentHomeDir': botHomeDir.path,
            'message': '@p2 what do you think of the photo above?',
          },
        ) as Map<String, dynamic>;
        expect(rC2['speakers'], contains('p2'));
        final p2SpeakCallC2 = fakeDriver.calls
            .skip(callsBeforeC2)
            .firstWhere((c) => c.personaId == 'p2' && !c.isRoundRobin);
        expect(p2SpeakCallC2.request.resolvedImages, isNotEmpty);

        // Verify chat_history(mode: 'group') has 0 bytes of raw base64.
        final groupHistory = await clientPeer.sendRequest(
          '_fm_agent_os/chat_history',
          <String, dynamic>{
            'mode': 'group',
            'agentHomeDir': botHomeDir.path,
          },
        ) as Map<String, dynamic>;
        final rawSampleB64 = base64Encode(_buildPngWithTextChunk(seed: 31));
        expect(jsonEncode(groupHistory), isNot(contains(rawSampleB64)));
      },
    );
  });
}
