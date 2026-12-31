import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_conference/agent_conference.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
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
    const <String>['config', 'set', '--repo', 'user.name', 'Protocol Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'proto@example.com'],
  );
  final file = File(p.join(dirPath, initialFile));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('# Init\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'init']);
}

void _initBotHome(
  String botHomePath, {
  List<String> subPersonas = const <String>['architect', 'reviewer'],
  Map<String, String> personaModels = const <String, String>{},
  String? defaultModel,
}) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nDefault\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nDefault\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  final defModelLine =
      defaultModel != null ? 'preferred_model: "$defaultModel"\n' : '';
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead"\nicon: "preset:lead"\n$defModelLine',
  );

  for (final name in subPersonas) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n$name\n');
    final modelLine = personaModels[name] != null
        ? 'preferred_model: "${personaModels[name]}"\n'
        : '';
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n$modelLine',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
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
  ByteData.sublistView(raw)
      .setUint32(53, (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF, Endian.big);
  return raw;
}

class _RecordedCall {
  const _RecordedCall({
    required this.model,
    required this.allMessagesText,
    required this.lastUserMessage,
    required this.imageCount,
  });

  final String model;
  final String allMessagesText;
  final String lastUserMessage;
  final int imageCount;
}

class _CapturingLlmDriver implements LlmDriver {
  _CapturingLlmDriver(
    this._responder, {
    this.providerId = LlmProviderId.localOllama,
  });

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _responder;

  @override
  final LlmProviderId providerId;

  final List<_RecordedCall> calls = <_RecordedCall>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final allText =
        request.prompt.messages.map((m) => m.content).join('\n---MSG---\n');
    final imgCount = request.prompt.messages
        .fold<int>(0, (sum, m) => sum + m.images.length);
    calls.add(
      _RecordedCall(
        model: request.model.canonicalId,
        allMessagesText: allText,
        lastUserMessage: request.prompt.messages.last.content,
        imageCount: imgCount,
      ),
    );
    final events = await _responder(request, cancelToken);
    for (final event in events) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      yield event;
    }
  }
}

List<LlmStreamEvent> _textEvents(String text) => <LlmStreamEvent>[
      LlmTextDelta(text),
      LlmDoneEvent(
        LlmChatResponse(
          content: text,
          usage: const LlmUsageTelemetry(
            promptTokens: 24,
            completionTokens: 12,
            durationMs: 4,
          ),
        ),
      ),
    ];

class _StubHostCore implements ServiceHostCore {
  final List<({String method, Map<String, dynamic> params})> notifications =
      <({String method, Map<String, dynamic> params})>[];

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  bool get isDisposed => false;

  @override
  String? get activeWorkspaceCwd => null;

  @override
  String? get activeAgentHomeDir => null;

  @override
  SystemEventPort get eventBus => throw UnimplementedError();

  @override
  void sendNotification(String method, Map<String, dynamic> params) {
    notifications.add((method: method, params: params));
  }
}

class _StubHostWorkspace implements ServiceHostWorkspace {
  _StubHostWorkspace(this.homeDir);
  final String homeDir;

  @override
  JjRepositoryLockRegistry get repoLockRegistry => throw UnimplementedError();

  @override
  String get jjExecutable => 'jj';

  @override
  Set<String> get knownAgentHomeDirs => <String>{homeDir};

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      homeDir;

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) => homeDir;
}

void main() {
  group('Invalid protocol zero-side-effect Fail-Closed ([D-2706], [D-2710])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late GroupChatOrchestrator orchestrator;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_conf_invalid_proto_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome);
      sessionManager = ActorSessionManager(
        providerQueue: ProviderExecutionQueue(),
        repoLockRegistry: JjRepositoryLockRegistry(),
      );
      orchestrator = GroupChatOrchestrator(sessionManager: sessionManager);
    });

    tearDown(() async {
      await orchestrator.dispose();
      await sessionManager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('unknown, empty, whitespace, and non-string protocol fail with EINVAL and ZERO side effects', () async {
      final driver = _CapturingLlmDriver((req, _) async => _textEvents('nope'));
      final pngBase64 = base64Encode(_buildMinimalPngBytes(seed: 42));
      final validImage = <String, dynamic>{
        'mimeType': 'image/png',
        'data': pngBase64,
      };
      final events = <GroupChatEvent>[];
      final sub = orchestrator.events.listen(events.add);
      addTearDown(sub.cancel);

      for (final badProtocol in <Object?>['unknown', '', '   ', 123, true]) {
        final res = await orchestrator.sendGroupMessage(
          cwd: botHome,
          agentHomeDir: botHome,
          userText: 'Evaluate caching',
          protocol: badProtocol,
          rawImages: <Map<String, dynamic>>[validImage],
          customizeConfig: (base) => base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          ),
        );
        expect(res.ok, isFalse, reason: 'protocol=$badProtocol must fail');
        expect(res.error!.code, SyscallErrorCode.einval);
        expect(res.error!.reason, 'INVALID_CONFERENCE_PROTOCOL');
      }

      // Zero LLM calls, zero timeline entries, zero events, zero media blobs saved.
      expect(driver.calls, isEmpty);
      expect(events, isEmpty);
      final timeline = await ChatTimelineStore(stateRootDir: botHome)
          .loadRecent('chat:group');
      expect(timeline, isEmpty);
      final mediaDir = Directory(p.join(botHome, '.agent_os', 'media'));
      expect(mediaDir.existsSync(), isFalse);
    });

    test('ConferenceRpcHandlers.onGroupChatSend rejects invalid protocol with JSON-RPC -32602', () async {
      final core = _StubHostCore();
      final workspace = _StubHostWorkspace(botHome);
      final handlers = ConferenceRpcHandlers(
        core: core,
        workspace: workspace,
        orchestrator: orchestrator,
      );

      await expectLater(
        () => handlers.onGroupChatSend(<String, dynamic>{
          'message': 'Evaluate options',
          'protocol': 'nonexistent_proto',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map<String, dynamic>)['reason'],
                'reason',
                'INVALID_CONFERENCE_PROTOCOL',
              ),
        ),
      );
      expect(core.notifications, isEmpty);
    });
  });

  group('Delphi protocol: anti-anchoring Stage 1 + real-time chat:group + Stage 2 synthesis ([D-2706])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late GroupChatOrchestrator orchestrator;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_conf_delphi_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(
        botHome,
        subPersonas: const <String>['architect', 'reviewer'],
      );
      sessionManager = ActorSessionManager(
        providerQueue: ProviderExecutionQueue(),
        repoLockRegistry: JjRepositoryLockRegistry(),
      );
      orchestrator = GroupChatOrchestrator(sessionManager: sessionManager);
    });

    tearDown(() async {
      await orchestrator.dispose();
      await sessionManager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('Stage 1 strictly isolates other panelists current-round answers (0 leaks), streams real-time to chat:group, and Stage 2 synthesizes all opinions', () async {
      const markerDefault = 'UNIQUE_DEFAULT_OPINION_ALPHA_991';
      const markerArch = 'UNIQUE_ARCHITECT_OPINION_BETA_992';
      const markerRev = 'UNIQUE_REVIEWER_OPINION_GAMMA_993';
      const markerSynth = 'FINAL_DELPHI_SYNTHESIS_OMEGA_994';

      final stage1CallsByPersona = <String, _RecordedCall>{};
      _RecordedCall? stage2Call;

      final driver = _CapturingLlmDriver((req, _) async {
        final prompt = req.prompt.messages.last.content;
        final recorded = _RecordedCall(
          model: req.model.canonicalId,
          allMessagesText: req.prompt.messages.map((m) => m.content).join('\n'),
          lastUserMessage: prompt,
          imageCount: 0,
        );
        if (prompt.contains('Stage 2 (Synthesis)')) {
          stage2Call = recorded;
          return _textEvents(markerSynth);
        }
        if (prompt.contains('Your personaId: @default')) {
          stage1CallsByPersona['default'] = recorded;
          return _textEvents(markerDefault);
        }
        if (prompt.contains('Your personaId: @architect')) {
          stage1CallsByPersona['architect'] = recorded;
          return _textEvents(markerArch);
        }
        if (prompt.contains('Your personaId: @reviewer')) {
          stage1CallsByPersona['reviewer'] = recorded;
          return _textEvents(markerRev);
        }
        return _textEvents('unexpected');
      });

      final events = <GroupChatEvent>[];
      final sub = orchestrator.events.listen(events.add);
      addTearDown(sub.cancel);

      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Should we use JSONL or SQLite WAL for local event logs?',
        protocol: ConferenceProtocol.delphi,
        maxBotTurns: 6,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      expect(res.ok, isTrue);
      final result = res.value!;
      expect(result.protocol, ConferenceProtocol.delphi);
      expect(result.stopReason, 'delphi_synthesized');
      // 3 Stage 1 panelists + 1 Stage 2 synthesis = 4 bot turns.
      expect(result.botTurnCount, 4);

      // Strict anti-anchoring assertion: ZERO cross-panelist leaks in Stage 1 LLM messages!
      expect(stage1CallsByPersona.keys, containsAll(<String>['default', 'architect', 'reviewer']));
      expect(stage1CallsByPersona['default']!.allMessagesText, isNot(contains(markerArch)));
      expect(stage1CallsByPersona['default']!.allMessagesText, isNot(contains(markerRev)));

      expect(stage1CallsByPersona['architect']!.allMessagesText, isNot(contains(markerDefault)));
      expect(stage1CallsByPersona['architect']!.allMessagesText, isNot(contains(markerRev)));

      expect(stage1CallsByPersona['reviewer']!.allMessagesText, isNot(contains(markerDefault)));
      expect(stage1CallsByPersona['reviewer']!.allMessagesText, isNot(contains(markerArch)));

      // Stage 2 synthesizer receives ALL Stage 1 opinions.
      expect(stage2Call, isNotNull);
      expect(stage2Call!.lastUserMessage, contains(markerDefault));
      expect(stage2Call!.lastUserMessage, contains(markerArch));
      expect(stage2Call!.lastUserMessage, contains(markerRev));

      // Real-time timeline & chat_event order: user -> default -> architect -> reviewer -> synthesis (default).
      final timeline = await ChatTimelineStore(stateRootDir: botHome)
          .loadRecent('chat:group');
      expect(timeline.length, 5);
      expect(timeline[0].kind, ChatTimelineEntryKind.userMessage);
      expect(timeline[1].text, markerDefault);
      expect(timeline[2].text, markerArch);
      expect(timeline[3].text, markerRev);
      expect(timeline[4].text, markerSynth);
      expect(timeline[4].personaId, 'default');

      final appendedEvents =
          events.where((e) => e.eventKind == 'message_appended').toList();
      expect(appendedEvents.length, 5);
      expect(appendedEvents.every((e) => e.protocol == 'delphi'), isTrue);
    });

    test('Delphi boundaries: 1 participant solo, maxBotTurns=1, maxBotTurns=2, maxBotTurns=3 (budgeted synthesis)', () async {
      final driver = _CapturingLlmDriver((req, _) async {
        final prompt = req.prompt.messages.last.content;
        if (prompt.contains('Stage 2 (Synthesis)')) {
          return _textEvents('Synthesized conclusion');
        }
        return _textEvents('Independent evaluation');
      });

      KernelBootstrapConfig customizer(KernelBootstrapConfig base) =>
          base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          );

      // 1) Single participant via explicit @mention -> solo 1 turn.
      final soloRes = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect evaluate solo',
        protocol: 'delphi',
        maxBotTurns: 6,
        customizeConfig: customizer,
      );
      expect(soloRes.ok, isTrue);
      expect(soloRes.value!.stopReason, 'single_participant_completed');
      expect(soloRes.value!.botTurnCount, 1);

      // 2) maxBotTurns == 1 with 3 participants -> 1 Stage 1 turn, max_bot_turns_reached.
      final m1Res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Evaluate with budget 1',
        protocol: 'delphi',
        maxBotTurns: 1,
        customizeConfig: customizer,
      );
      expect(m1Res.ok, isTrue);
      expect(m1Res.value!.stopReason, 'max_bot_turns_reached');
      expect(m1Res.value!.botTurnCount, 1);

      // 3) maxBotTurns == 2 with 3 participants -> 2 Stage 1 turns, NO Stage 2, max_bot_turns_reached.
      final m2Res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Evaluate with budget 2',
        protocol: 'delphi',
        maxBotTurns: 2,
        customizeConfig: customizer,
      );
      expect(m2Res.ok, isTrue);
      expect(m2Res.value!.stopReason, 'max_bot_turns_reached');
      expect(m2Res.value!.botTurnCount, 2);

      // 4) maxBotTurns == 3 with 3 participants -> 2 Stage 1 turns + 1 Stage 2 synthesis = 3 turns.
      final m3Res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Evaluate with budget 3',
        protocol: 'delphi',
        maxBotTurns: 3,
        customizeConfig: customizer,
      );
      expect(m3Res.ok, isTrue);
      expect(m3Res.value!.stopReason, 'delphi_synthesized');
      expect(m3Res.value!.botTurnCount, 3);
    });

    test('Delphi mixed vision (VISION_NOT_SUPPORTED) skips non-vision panelist, falls back Stage 2 synthesizer, and preserves next-round consistency', () async {
      final visionRoot = Directory.systemTemp.createTempSync('fm_conf_delphi_vis_');
      addTearDown(() {
        if (visionRoot.existsSync()) {
          visionRoot.deleteSync(recursive: true);
        }
      });
      final vHome = p.join(visionRoot.path, 'bot_home');
      _initBotHome(
        vHome,
        subPersonas: const <String>['p_vision1', 'p_vision2'],
        defaultModel: 'openai/gpt-3.5-turbo', // Text-only (VISION_NOT_SUPPORTED)
        personaModels: const <String, String>{
          'p_vision1': 'openai/gpt-4o',
          'p_vision2': 'openai/gpt-4o',
        },
      );

      final openaiDriver = _CapturingLlmDriver(
        (req, _) async {
          final prompt = req.prompt.messages.last.content;
          if (prompt.contains('Stage 2 (Synthesis)')) {
            return _textEvents('Vision-capable fallback synthesis');
          }
          return _textEvents('Vision analysis from ${req.model}');
        },
        providerId: LlmProviderId.openai,
      );

      final visionEnvLoader = LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OPENAI_API_KEY': 'sk-test-delphi',
        },
        currentDirectoryPath: visionRoot.path,
      );

      final pngBase64 = base64Encode(_buildMinimalPngBytes(seed: 7));
      final res = await orchestrator.sendGroupMessage(
        cwd: vHome,
        agentHomeDir: vHome,
        userText: 'Inspect this diagram independently',
        protocol: ConferenceProtocol.delphi,
        rawImages: <Map<String, dynamic>>[
          <String, dynamic>{'mimeType': 'image/png', 'data': pngBase64},
        ],
        maxBotTurns: 6,
        customizeConfig: (base) => base.copyWith(
          envLoader: visionEnvLoader,
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: openaiDriver,
          },
        ),
      );

      expect(res.ok, isTrue);
      final outcome = res.value!;
      expect(outcome.stopReason, 'delphi_synthesized');
      // p_vision1 (Stage 1) + p_vision2 (Stage 1) + p_vision1 (Stage 2 fallback) = 3 turns.
      // default (gpt-3.5-turbo) was skipped without consuming botTurnCount.
      expect(outcome.botTurnCount, 3);
      expect(
        outcome.appendedEntries.any(
          (e) =>
              e.kind == ChatTimelineEntryKind.systemNotice &&
              e.metadata['reason'] == 'VISION_NOT_SUPPORTED',
        ),
        isTrue,
      );

      // Next round without images succeeds cleanly and does not duplicate already-committed images.
      openaiDriver.calls.clear();
      final nextRes = await orchestrator.sendGroupMessage(
        cwd: vHome,
        agentHomeDir: vHome,
        userText: '@p_vision1 @p_vision2 follow-up question',
        protocol: ConferenceProtocol.delphi,
        maxBotTurns: 4,
        customizeConfig: (base) => base.copyWith(
          envLoader: visionEnvLoader,
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: openaiDriver,
          },
        ),
      );
      expect(nextRes.ok, isTrue);
      expect(nextRes.value!.stopReason, 'delphi_synthesized');
      expect(
        openaiDriver.calls.every((c) => c.imageCount == 0),
        isTrue,
        reason: 'Already-committed images must not be re-sent in subsequent rounds',
      );
    });
  });

  group('Debate protocol: deterministic 1/2/3/4+ role assignment & budget boundaries ([D-2707])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late GroupChatOrchestrator orchestrator;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_conf_debate_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(
        botHome,
        subPersonas: const <String>['architect', 'implementer', 'reviewer'],
      );
      sessionManager = ActorSessionManager(
        providerQueue: ProviderExecutionQueue(),
        repoLockRegistry: JjRepositoryLockRegistry(),
      );
      orchestrator = GroupChatOrchestrator(sessionManager: sessionManager);
    });

    tearDown(() async {
      await orchestrator.dispose();
      await sessionManager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('1 participant -> solo_balanced 1 turn (single_participant_completed)', () async {
      final driver = _CapturingLlmDriver(
        (req, _) async => _textEvents('Balanced solo analysis and ruling'),
      );

      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect evaluate monolith vs microservices',
        protocol: ConferenceProtocol.debate,
        maxBotTurns: 6,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!.protocol, ConferenceProtocol.debate);
      expect(res.value!.stopReason, 'single_participant_completed');
      expect(res.value!.botTurnCount, 1);
      expect(driver.calls.single.lastUserMessage, contains('Role: solo_balanced'));
    });

    test('2 participants -> Proponent / Opponent -> neutral Adjudication by representative', () async {
      final driver = _CapturingLlmDriver(
        (req, _) async => _textEvents('Debate contribution'),
      );

      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect @reviewer debate monolith vs modular',
        protocol: ConferenceProtocol.debate,
        maxBotTurns: 3,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!.stopReason, 'debate_adjudicated');
      expect(res.value!.botTurnCount, 3);
      expect(driver.calls[0].lastUserMessage, contains('Your personaId: @architect'));
      expect(driver.calls[0].lastUserMessage, contains('Role: proponent | Phase: opening'));
      expect(driver.calls[1].lastUserMessage, contains('Your personaId: @reviewer'));
      expect(driver.calls[1].lastUserMessage, contains('Role: opponent | Phase: opening'));
      expect(driver.calls[2].lastUserMessage, contains('Your personaId: @architect'));
      expect(driver.calls[2].lastUserMessage, contains('Role: adjudicator | Phase: adjudication'));
      expect(driver.calls[2].lastUserMessage, contains('NEUTRAL ADJUDICATOR'));
    });

    test('3 participants -> Opening -> Rebuttal -> Adjudication flow', () async {
      final driver = _CapturingLlmDriver(
        (req, _) async => _textEvents('Structured debate argument'),
      );

      // 3 participants: default (adjudicator), architect (proponent), reviewer (opponent).
      // maxBotTurns = 5 -> 2 opening + 2 rebuttal + 1 adjudication = 5 turns.
      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@default @architect @reviewer debate cache strategy',
        protocol: ConferenceProtocol.debate,
        maxBotTurns: 5,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!.stopReason, 'debate_adjudicated');
      expect(res.value!.botTurnCount, 5);
      expect(driver.calls[0].lastUserMessage, contains('Your personaId: @architect'));
      expect(driver.calls[0].lastUserMessage, contains('Role: proponent | Phase: opening'));
      expect(driver.calls[1].lastUserMessage, contains('Your personaId: @reviewer'));
      expect(driver.calls[1].lastUserMessage, contains('Role: opponent | Phase: opening'));
      expect(driver.calls[2].lastUserMessage, contains('Your personaId: @architect'));
      expect(driver.calls[2].lastUserMessage, contains('Role: proponent | Phase: rebuttal'));
      expect(driver.calls[3].lastUserMessage, contains('Your personaId: @reviewer'));
      expect(driver.calls[3].lastUserMessage, contains('Role: opponent | Phase: rebuttal'));
      expect(driver.calls[4].lastUserMessage, contains('Your personaId: @default'));
      expect(driver.calls[4].lastUserMessage, contains('Role: adjudicator | Phase: adjudication'));
    });

    test('4 participants -> deterministic alternating Proponent/Opponent + Adjudicator', () async {
      final driver = _CapturingLlmDriver(
        (req, _) async => _textEvents('4-way debate point'),
      );

      // All 4 personas: ['default', 'architect', 'implementer', 'reviewer'].
      // Adjudicator = default; debaters = [architect(proponent), implementer(opponent), reviewer(proponent)].
      // maxBotTurns = 4 -> 3 opening + 1 adjudication = 4 turns.
      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Debate plugin architecture across all specialists',
        protocol: ConferenceProtocol.debate,
        maxBotTurns: 4,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!.stopReason, 'debate_adjudicated');
      expect(res.value!.botTurnCount, 4);
      expect(driver.calls[0].lastUserMessage, contains('Your personaId: @architect'));
      expect(driver.calls[0].lastUserMessage, contains('Role: proponent | Phase: opening'));
      expect(driver.calls[1].lastUserMessage, contains('Your personaId: @implementer'));
      expect(driver.calls[1].lastUserMessage, contains('Role: opponent | Phase: opening'));
      expect(driver.calls[2].lastUserMessage, contains('Your personaId: @reviewer'));
      expect(driver.calls[2].lastUserMessage, contains('Role: proponent | Phase: opening'));
      expect(driver.calls[3].lastUserMessage, contains('Your personaId: @default'));
      expect(driver.calls[3].lastUserMessage, contains('Role: adjudicator | Phase: adjudication'));
    });

    test('maxBotTurns=1 and maxBotTurns=2 degrade gracefully without premature adjudication', () async {
      final driver = _CapturingLlmDriver(
        (req, _) async => _textEvents('Opening statement'),
      );

      KernelBootstrapConfig customizer(KernelBootstrapConfig base) =>
          base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          );

      final m1 = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@default @architect @reviewer debate budget 1',
        protocol: 'debate',
        maxBotTurns: 1,
        customizeConfig: customizer,
      );
      expect(m1.ok, isTrue);
      expect(m1.value!.stopReason, 'max_bot_turns_reached');
      expect(m1.value!.botTurnCount, 1);
      expect(driver.calls.single.lastUserMessage, contains('Role: proponent | Phase: opening'));

      driver.calls.clear();
      final m2 = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@default @architect @reviewer debate budget 2',
        protocol: 'debate',
        maxBotTurns: 2,
        customizeConfig: customizer,
      );
      expect(m2.ok, isTrue);
      expect(m2.value!.stopReason, 'max_bot_turns_reached');
      expect(m2.value!.botTurnCount, 2);
      expect(driver.calls[0].lastUserMessage, contains('Role: proponent | Phase: opening'));
      expect(driver.calls[1].lastUserMessage, contains('Role: opponent | Phase: opening'));
    });
  });
}
