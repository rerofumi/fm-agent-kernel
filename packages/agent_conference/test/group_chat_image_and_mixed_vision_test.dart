import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_conference/agent_conference.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP4 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp4@example.com'],
  );
  final file = File(p.join(dirPath, initialFile));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('# Init\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'init']);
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
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nDefault\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nDefault\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Default"\nicon: "preset:lead"\npreferred_model: "$defaultModel"\n',
  );

  for (final entry in personaModels.entries) {
    final dir = Directory(p.join(botHomePath, 'profiles', entry.key))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n${entry.key}\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n${entry.key}\n');
    File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n${entry.key}\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "${entry.key}"\nicon: "preset:${entry.key}"\npreferred_model: "${entry.value}"\n',
    );
  }
  _runJjSync(botHomePath, const <String>['commit', '-m', '[genesis:default] init']);
}

Uint8List _buildMinimalPngBytes({int seed = 1}) {
  final raw = Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00,
    0x90, 0x77, 0x53, 0xDE,
    0x00, 0x00, 0x00, 0x0C,
    0x49, 0x44, 0x41, 0x54,
    0x08, 0xD7, 0x63, (seed & 0xFF), 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00,
    0x49, 0x45, 0x4E, 0x44,
    0xAE, 0x42, 0x60, 0x82,
  ]);
  var crc = 0xFFFFFFFF;
  for (final byte in raw.sublist(37, 53)) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? ((crc >>> 1) ^ 0xEDB88320) : (crc >>> 1);
    }
  }
  ByteData.sublistView(raw).setUint32(53, (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF, Endian.big);
  return raw;
}

Map<String, dynamic> _pngRawBlock({int seed = 1, String? caption}) {
  return <String, dynamic>{
    'type': 'image',
    'mimeType': 'image/png',
    'data': base64Encode(_buildMinimalPngBytes(seed: seed)),
    'caption': ?caption,
  };
}

class _RecordedCall {
  _RecordedCall({
    required this.personaId,
    required this.request,
    required this.isRoundRobin,
  });

  final String personaId;
  final LlmChatRequest request;
  final bool isRoundRobin;
}

class _PersonaAwareScriptedDriver implements LlmDriver {
  _PersonaAwareScriptedDriver(this._responder);

  final Future<List<LlmStreamEvent>> Function(
    String personaId,
    LlmChatRequest request,
    bool isRoundRobin,
  ) _responder;

  final List<_RecordedCall> calls = <_RecordedCall>[];

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final userTexts = request.prompt.messages
        .where((m) => m.role == ProjectedRole.user)
        .map((m) => m.content)
        .toList();
    String personaId = 'unknown';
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
    calls.add(_RecordedCall(
      personaId: personaId,
      request: request,
      isRoundRobin: isRoundRobin,
    ));
    final events = await _responder(personaId, request, isRoundRobin);
    for (final e in events) {
      yield e;
    }
  }
}

List<LlmStreamEvent> _textEvents(String text) {
  return <LlmStreamEvent>[
    LlmTextDelta(text),
    LlmDoneEvent(
      LlmChatResponse(
        content: text,
        usage: const LlmUsageTelemetry(
          promptTokens: 80,
          completionTokens: 12,
          durationMs: 4,
        ),
      ),
    ),
  ];
}

List<LlmStreamEvent> _toolCallEvents(
  String callId,
  String name,
  Map<String, dynamic> args,
) {
  return <LlmStreamEvent>[
    LlmToolCallEvent(LlmToolCallSpec(id: callId, name: name, arguments: args)),
    LlmDoneEvent(
      LlmChatResponse(
        content: '',
        toolCalls: <LlmToolCallSpec>[
          LlmToolCallSpec(id: callId, name: name, arguments: args),
        ],
        usage: const LlmUsageTelemetry(
          promptTokens: 80,
          completionTokens: 10,
          durationMs: 4,
        ),
      ),
    ),
  ];
}

ActorSessionManager _createActorManager(LlmDriver driver, {bool stage2 = false}) {
  final queue = ProviderExecutionQueue();
  final locks = JjRepositoryLockRegistry();
  return ActorSessionManager(
    providerQueue: queue,
    repoLockRegistry: locks,
    defaultCustomizeConfig: (base) => base.copyWith(
      enableStage2Multiprocess: stage2,
      envLoader: LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OPENAI_API_KEY': 'sk-test-wp4',
        },
      ),
      llmDrivers: <LlmProviderId, LlmDriver>{
        LlmProviderId.openai: driver,
      },
    ),
  );
}

void main() {
  group('WP-4 GroupChatOrchestrator Image Sharing, Mixed Vision & RV-002 Counterexamples ([D-1713])', () {
    late Directory tempRoot;
    late String botHome;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_grp_img_');
      botHome = p.join(tempRoot.path, 'bot_home');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'Shared chat:group single blob, @p1 -> @p2 -> @p1 zero duplicate resend, '
      'next-round sys_mem_pagein, and image-only post placeholder without mention misfire',
      () async {
        _initBotHome(
          botHome,
          personaModels: const <String, String>{
            'p1': 'openai/gpt-4o',
            'p2': 'openai/gpt-4o',
          },
        );

        var p1SpeakCount = 0;
        var p1Round2Step = 0;
        String? savedMediaId;

        final driver = _PersonaAwareScriptedDriver((persona, req, isRr) async {
          if (isRr) {
            return _textEvents('[PASS]');
          }
          if (persona == 'p1') {
            p1SpeakCount += 1;
            if (p1SpeakCount == 1) {
              return _textEvents('I see the image! Asking @p2 to review.');
            }
            if (p1SpeakCount == 2) {
              return _textEvents('Thanks @p2, noted.');
            }
            // Round 2: page in the image from Round 1
            p1Round2Step += 1;
            if (p1Round2Step == 1 && savedMediaId != null) {
              return _toolCallEvents(
                'tc_grp_pagein',
                'sys_mem_pagein',
                <String, dynamic>{'mediaId': savedMediaId},
              );
            }
            return _textEvents('Re-inspected shared group image via sys_mem_pagein.');
          }
          if (persona == 'p2') {
            return _textEvents('I also see it clearly! Back to @p1.');
          }
          return _textEvents('Default handled image-only post.');
        });

        final actorManager = _createActorManager(driver, stage2: true);
        addTearDown(actorManager.dispose);

        final orchestrator = GroupChatOrchestrator(sessionManager: actorManager);
        addTearDown(orchestrator.dispose);

        // Round 1: text + image mentioning @p1
        final r1 = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 please inspect this mockup',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 7)],
          maxBotTurns: 3,
        );
        expect(r1.ok, isTrue);
        expect(r1.value!.botTurnCount, 3);

        // Verify single blob stored under chat:group
        final blobStore = FileMediaBlobStore(stateRootDir: botHome);
        final groupBlobDir = Directory(blobStore.contextDirPath('chat:group'));
        expect(groupBlobDir.existsSync(), isTrue);
        final blobFiles = groupBlobDir.listSync().whereType<File>().toList();
        expect(blobFiles, hasLength(1));

        // Capture mediaId from timeline metadata
        final userEntry = r1.value!.appendedEntries.first;
        final imgs = userEntry.metadata['images'] as List<dynamic>;
        expect(imgs, hasLength(1));
        savedMediaId = (imgs.first as Map)['mediaId'] as String;

        // Check calls: p1 #1 (has image), p2 #1 (has image), p1 #2 (0 images - no duplicate!)
        final speakCalls = driver.calls.where((c) => !c.isRoundRobin).toList();
        expect(speakCalls, hasLength(3));
        expect(speakCalls[0].personaId, 'p1');
        expect(speakCalls[0].request.resolvedImages.keys, contains(savedMediaId));
        expect(speakCalls[1].personaId, 'p2');
        expect(speakCalls[1].request.resolvedImages.keys, contains(savedMediaId));
        expect(speakCalls[2].personaId, 'p1');
        expect(speakCalls[2].request.hasImageInput, isFalse);

        // Round 2: text-only @p1 calls sys_mem_pagein on shared chat:group blob
        final callsBeforeR2 = driver.calls.length;
        final r2 = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 please re-check the mockup',
          maxBotTurns: 1,
        );
        expect(r2.ok, isTrue);
        final r2Calls = driver.calls.sublist(callsBeforeR2);
        // Step 1 (no image) -> sys_mem_pagein -> Step 2 (re-projected image!)
        expect(r2Calls[0].request.hasImageInput, isFalse);
        expect(r2Calls[1].request.hasImageInput, isTrue);
        expect(r2Calls[1].request.resolvedImages.keys, contains(savedMediaId));

        // Round 3: image-only post (userText == '') routes to default without mention misfire
        final r3 = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 8)],
          maxBotTurns: 1,
        );
        expect(r3.ok, isTrue);
        expect(r3.value!.appendedEntries.first.text, '[Attached 1 image(s)]');
        expect(r3.value!.appendedEntries[1].personaId, 'default');
      },
    );

    test(
      'Mixed Vision state machine: (a) checking_intent non-consuming skip & converge, '
      '(b) @p_text + @p1 system_notice & continue, (c) @p_text alone halts with stopReason: error (0 hallucinations)',
      () async {
        _initBotHome(
          botHome,
          personaModels: const <String, String>{
            'p1': 'openai/gpt-4o',
            'p_text': 'openai/gpt-3.5-turbo', // known non-vision
          },
        );

        final driver = _PersonaAwareScriptedDriver((persona, req, isRr) async {
          if (isRr) {
            return _textEvents('[PASS]');
          }
          return _textEvents('Vision response from @$persona');
        });

        final actorManager = _createActorManager(driver);
        addTearDown(actorManager.dispose);

        final events = <GroupChatEvent>[];
        final orchestrator = GroupChatOrchestrator(
          sessionManager: actorManager,
          onEvent: events.add,
        );
        addTearDown(orchestrator.dispose);

        // (a) @p1 responds -> round-robin checks @p_text (non-vision) -> non-consuming skip -> converged_all_pass
        final ra = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 look at this',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 10)],
          maxBotTurns: 4,
        );
        expect(ra.ok, isTrue);
        expect(ra.value!.stopReason, 'converged_all_pass');
        expect(ra.value!.botTurnCount, 1);
        expect(
          events.any(
            (e) =>
                e.eventKind == 'speaking_state' &&
                e.personaId == 'p_text' &&
                e.activity == 'skipped_vision_unsupported',
          ),
          isTrue,
        );
        expect(driver.calls.where((c) => c.personaId == 'p_text'), isEmpty);

        // (b) @p_text + @p1 mentioned together -> system_notice for @p_text, @p1 responds
        events.clear();
        final rb = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p_text @p1 both check this new image',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 11)],
          maxBotTurns: 2,
        );
        expect(rb.ok, isTrue);
        expect(rb.value!.stopReason, isNot('error'));
        expect(rb.value!.botTurnCount, 1);
        final skipNotices = rb.value!.appendedEntries
            .where((e) => e.kind == ChatTimelineEntryKind.systemNotice)
            .toList();
        expect(skipNotices, hasLength(1));
        expect(skipNotices.first.metadata['reason'], 'VISION_NOT_SUPPORTED');
        expect(skipNotices.first.metadata['personaId'], 'p_text');
        expect(
          rb.value!.appendedEntries.any(
            (e) => e.kind == ChatTimelineEntryKind.botMessage && e.personaId == 'p1',
          ),
          isTrue,
        );

        // (c) @p_text mentioned alone -> 0 hallucinations, stopReason == 'error', VISION_NOT_SUPPORTED
        final callsBeforeC = driver.calls.length;
        final rc = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p_text only you inspect this image',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 12)],
          maxBotTurns: 2,
        );
        expect(rc.ok, isTrue);
        expect(rc.value!.stopReason, 'error');
        expect(rc.value!.botTurnCount, 0);
        expect(rc.value!.error?.reason, 'VISION_NOT_SUPPORTED');
        expect(driver.calls.length, callsBeforeC); // 0 LLM calls to p_text!
        final errNotice = rc.value!.appendedEntries.last;
        expect(errNotice.kind, ChatTimelineEntryKind.systemNotice);
        expect(errNotice.metadata['stopReason'], 'error');
        expect(errNotice.metadata['errorReason'], 'VISION_NOT_SUPPORTED');
      },
    );

    test(
      'RV-002 Counterexample A: @p2 [PASS] rollback in checking_intent followed by @p2 mention in same round '
      'still projects unread image on Step 1 and supports subsequent sys_mem_pagein',
      () async {
        _initBotHome(
          botHome,
          personaModels: const <String, String>{
            'p1': 'openai/gpt-4o',
            'p2': 'openai/gpt-4o',
            'p3': 'openai/gpt-4o',
          },
        );

        // Participant list order: ['default', 'p1', 'p2', 'p3']
        // After @p1 speaks, round-robin order is: p2 -> p3 -> default.
        // p2 responds [PASS], then p3 speaks and mentions @p2!
        var p2Round2Step = 0;
        String? mediaId;

        final driver = _PersonaAwareScriptedDriver((persona, req, isRr) async {
          if (persona == 'p1' && !isRr) {
            return _textEvents('Initial analysis done.');
          }
          if (persona == 'p2' && isRr) {
            return _textEvents('[PASS]');
          }
          if (persona == 'p3' && isRr) {
            return _textEvents('Actually @p2 please look closely at this image!');
          }
          if (persona == 'p2' && !isRr) {
            if (req.turnIndex == 1 && req.hasImageInput) {
              return _textEvents('Got it after mention, I see the image!');
            }
            // Round 2: page in the image
            p2Round2Step += 1;
            if (p2Round2Step == 1 && mediaId != null) {
              return _toolCallEvents(
                'tc_p2_pagein',
                'sys_mem_pagein',
                <String, dynamic>{'mediaId': mediaId},
              );
            }
            return _textEvents('p2 paged in image successfully.');
          }
          return _textEvents('[PASS]');
        });

        final actorManager = _createActorManager(driver, stage2: true);
        addTearDown(actorManager.dispose);

        final orchestrator = GroupChatOrchestrator(sessionManager: actorManager);
        addTearDown(orchestrator.dispose);

        final r1 = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 check this diagram',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 21)],
          maxBotTurns: 4,
        );
        expect(r1.ok, isTrue);
        mediaId = ((r1.value!.appendedEntries.first.metadata['images'] as List).first
            as Map)['mediaId'] as String;

        // Verify @p2 had a [PASS] round-robin call AND then a real mention call WITH the image!
        final p2Calls = driver.calls.where((c) => c.personaId == 'p2').toList();
        expect(p2Calls.length, greaterThanOrEqualTo(2));
        expect(p2Calls[0].isRoundRobin, isTrue);
        expect(p2Calls[1].isRoundRobin, isFalse);
        expect(p2Calls[1].request.hasImageInput, isTrue);
        expect(p2Calls[1].request.resolvedImages.keys, contains(mediaId));

        // Round 2: @p2 can sys_mem_pagein the image committed during its non-[PASS] turn
        final callsBeforeR2 = driver.calls.length;
        final r2 = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p2 please page in the diagram again',
          maxBotTurns: 1,
        );
        expect(r2.ok, isTrue);
        final r2P2Calls = driver.calls
            .sublist(callsBeforeR2)
            .where((c) => c.personaId == 'p2')
            .toList();
        expect(r2P2Calls, hasLength(2));
        expect(r2P2Calls[1].request.resolvedImages.keys, contains(mediaId));
      },
    );

    test(
      'RV-002 Counterexample B: @p_text skipped for VISION_NOT_SUPPORTED in checking_intent '
      'and then mentioned by @p2 in same round still skips with system_notice (0 hallucinated text replies)',
      () async {
        _initBotHome(
          botHome,
          personaModels: const <String, String>{
            'p1': 'openai/gpt-4o',
            'p_text': 'openai/gpt-3.5-turbo', // non-vision
            'p2': 'openai/gpt-4o',
          },
        );

        // Participant order: ['default', 'p1', 'p2', 'p_text'] -> Wait: sorted alphabetically!
        // 'p1', 'p2', 'p_text'. Let's name the non-vision persona 'p1_text' so after 'p1' it's checked BEFORE 'p2'!
        final botHome2 = p.join(tempRoot.path, 'bot_home_b');
        _initBotHome(
          botHome2,
          personaModels: const <String, String>{
            'p1': 'openai/gpt-4o',
            'p1_text': 'openai/gpt-3.5-turbo',
            'p2': 'openai/gpt-4o',
          },
        );

        final driver = _PersonaAwareScriptedDriver((persona, req, isRr) async {
          if (persona == 'p1' && !isRr) {
            return _textEvents('p1 done.');
          }
          if (persona == 'p2' && isRr) {
            return _textEvents('Hey @p1_text what do you think?');
          }
          if (persona == 'p1_text') {
            return _textEvents('HALLUCINATED RESPONSE WITHOUT IMAGE');
          }
          return _textEvents('[PASS]');
        });

        final actorManager = _createActorManager(driver);
        addTearDown(actorManager.dispose);

        final orchestrator = GroupChatOrchestrator(sessionManager: actorManager);
        addTearDown(orchestrator.dispose);

        final res = await orchestrator.sendGroupMessage(
          cwd: botHome2,
          agentHomeDir: botHome2,
          userText: '@p1 look at this',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 31)],
          maxBotTurns: 4,
        );
        expect(res.ok, isTrue);
        // p1_text must NEVER receive a text-only LLM call (0 hallucinations)
        expect(driver.calls.where((c) => c.personaId == 'p1_text'), isEmpty);
        // Must have recorded explicit VISION_NOT_SUPPORTED system_notice for @p1_text
        expect(
          res.value!.appendedEntries.any(
            (e) =>
                e.kind == ChatTimelineEntryKind.systemNotice &&
                e.metadata['reason'] == 'VISION_NOT_SUPPORTED' &&
                e.metadata['personaId'] == 'p1_text',
          ),
          isTrue,
        );
      },
    );

    test(
      'RV-002 Counterexample C: @p2 skipped/unexecuted in Round 1 image post receives unread Round 1 image '
      '(and latest-4 cap across multi-round unread images) on Round 2 text-only @p2 mention',
      () async {
        _initBotHome(
          botHome,
          personaModels: const <String, String>{
            'p1': 'openai/gpt-4o',
            'p2': 'openai/gpt-4o',
          },
        );

        final driver = _PersonaAwareScriptedDriver((persona, req, isRr) async {
          if (isRr) {
            return _textEvents('[PASS]');
          }
          return _textEvents('Reply from @$persona');
        });

        final actorManager = _createActorManager(driver);
        addTearDown(actorManager.dispose);

        final orchestrator = GroupChatOrchestrator(sessionManager: actorManager);
        addTearDown(orchestrator.dispose);

        // Round 1a: 3 images sent to @p1 (maxBotTurns: 1 so @p2 does not run)
        final r1a = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 batch 1',
          rawImages: <Map<String, dynamic>>[
            _pngRawBlock(seed: 41),
            _pngRawBlock(seed: 42),
            _pngRawBlock(seed: 43),
          ],
          maxBotTurns: 1,
        );
        expect(r1a.ok, isTrue);
        final ids1a = (r1a.value!.appendedEntries.first.metadata['images'] as List)
            .map((e) => (e as Map)['mediaId'] as String)
            .toList();

        // Round 1b: 2 more images sent to @p1 (total 5 unread images for @p2)
        final r1b = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 batch 2',
          rawImages: <Map<String, dynamic>>[
            _pngRawBlock(seed: 44),
            _pngRawBlock(seed: 45),
          ],
          maxBotTurns: 1,
        );
        expect(r1b.ok, isTrue);
        final ids1b = (r1b.value!.appendedEntries.first.metadata['images'] as List)
            .map((e) => (e as Map)['mediaId'] as String)
            .toList();

        // Round 2: text-only message mentioning @p2 -> must project latest 4 unread images in chronological order!
        final callsBeforeR2 = driver.calls.length;
        final r2 = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p2 what do you think about the images above?',
          maxBotTurns: 1,
        );
        expect(r2.ok, isTrue);
        final r2P2Call = driver.calls.sublist(callsBeforeR2).first;
        expect(r2P2Call.personaId, 'p2');
        final projectedIds = r2P2Call.request.prompt.messages.last.images
            .map((e) => e.mediaId)
            .toList();
        expect(projectedIds, <String>[ids1a[1], ids1a[2], ids1b[0], ids1b[1]]);
      },
    );

    test(
      'Fail-Closed zero-side-effect on validation error and EDQUOT: '
      '0 timeline entries, 0 blobs written, 0 GroupChatEvents emitted',
      () async {
        _initBotHome(botHome);
        final driver = _PersonaAwareScriptedDriver((_, _, _) async => _textEvents('no'));

        final actorManager = _createActorManager(driver);
        addTearDown(actorManager.dispose);

        final emittedEvents = <GroupChatEvent>[];
        final orchestrator = GroupChatOrchestrator(
          sessionManager: actorManager,
          onEvent: emittedEvents.add,
        );
        addTearDown(orchestrator.dispose);

        // 1. Validation failure (URI not supported)
        final badUriRes = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 look',
          rawImages: const <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'image',
              'mimeType': 'image/png',
              'uri': 'file:///secret.png',
            },
          ],
        );
        expect(badUriRes.ok, isFalse);
        expect(badUriRes.error?.code, SyscallErrorCode.einval);
        expect(badUriRes.error?.reason, 'IMAGE_URI_NOT_SUPPORTED');
        expect(emittedEvents, isEmpty);
        expect(driver.calls, isEmpty);

        // 2. EDQUOT failure (quota = 0 blobs)
        final tinyQuotaStore = FileMediaBlobStore(
          stateRootDir: botHome,
          maxBlobsPerContext: 0,
        );
        final quotaRes = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: '@p1 look',
          rawImages: <Map<String, dynamic>>[_pngRawBlock(seed: 99)],
          mediaBlobStore: tinyQuotaStore,
        );
        expect(quotaRes.ok, isFalse);
        expect(quotaRes.error?.code, SyscallErrorCode.edquot);
        expect(quotaRes.error?.reason, 'MEDIA_QUOTA_EXCEEDED');
        expect(emittedEvents, isEmpty);
        expect(driver.calls, isEmpty);

        // Verify 0 timeline entries and 0 blobs on disk
        final timelineStore = ChatTimelineStore(stateRootDir: botHome);
        final recent = await timelineStore.loadRecent('chat:group', limit: 10);
        expect(recent, isEmpty);
        final mediaDir = Directory(tinyQuotaStore.contextDirPath('chat:group'));
        final diskFiles = mediaDir.existsSync()
            ? mediaDir.listSync().whereType<File>().toList()
            : <File>[];
        expect(diskFiles, isEmpty);
      },
    );
  });
}
