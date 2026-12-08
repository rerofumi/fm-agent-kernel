import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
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

void _initJjRepo(
  String dirPath, {
  String initialFile = 'README.md',
  String initialContent = '# Initial\n',
}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp3@example.com'],
  );
  final file = File(p.join(dirPath, initialFile));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(initialContent);
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(
  String botHomePath, {
  List<String> subPersonas = const <String>[
    'architect',
    'implementer',
    'reviewer',
  ],
}) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nLead bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nLead\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead Bot"\nicon: "preset:lead"\n',
  );

  for (final name in subPersonas) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n$name\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._responder);

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _responder;

  int callCount = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    callCount += 1;
    final events = await _responder(request, cancelToken);
    for (final event in events) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      yield event;
    }
  }
}

List<LlmStreamEvent> _textEvents(List<String> chunks) {
  final full = chunks.join();
  return <LlmStreamEvent>[
    for (final c in chunks) LlmTextDelta(c),
    LlmDoneEvent(
      LlmChatResponse(
        content: full,
        usage: const LlmUsageTelemetry(
          promptTokens: 20,
          completionTokens: 10,
          durationMs: 5,
        ),
      ),
    ),
  ];
}

void main() {
  group('WP-3 Permissions, Schema Wiring & VFS ACL ([D-1403], [D-1404], [D-1407])', () {
    late Directory tempRoot;
    late String botHome;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_acl_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('defaultSyscallRequiredRights and filterToolSchemasForPcb enforce consult, Ring 3, and groupChat exclusions', () {
      expect(defaultSyscallRequiredRights['sys_board_list'], CapRight.llmInfer);
      expect(defaultSyscallRequiredRights['sys_board_update'], CapRight.vcsTx);
      expect(defaultSyscallRequiredRights['sys_board_reorder'], CapRight.vcsTx);
      expect(
        defaultSyscallRequiredRights['sys_shared_board_list'],
        CapRight.llmInfer,
      );
      expect(
        defaultSyscallRequiredRights['sys_shared_board_read'],
        CapRight.llmInfer,
      );
      expect(
        defaultSyscallRequiredRights['sys_shared_board_write'],
        CapRight.vcsTx,
      );

      final roots = ExecutionRootsResolver.resolve(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'architect',
      ).value!;
      const compiler = SessionContextCompiler();

      // Normal Mode B/C Task Phase exposes extended board + shared board tools.
      final normalCompiled = compiler.compile(
        roots: roots,
        stage: 3,
        execPolicy: ExecPolicyConfig(),
      ).value!;
      final normalNames =
          normalCompiled.leadToolSchemas.map((s) => s.name).toSet();
      expect(normalNames, contains('sys_board_list'));
      expect(normalNames, contains('sys_board_update'));
      expect(normalNames, contains('sys_board_reorder'));
      expect(normalNames, contains('sys_shared_board_list'));
      expect(normalNames, contains('sys_shared_board_read'));
      expect(normalNames, contains('sys_shared_board_write'));
      expect(
        normalCompiled.aclPolicy.readOnlySubpaths,
        contains('/workspace/shared_boards'),
      );

      // Consult session excludes all 6 new tools + existing board/consult tools.
      final consultCompiled = compiler.compile(
        roots: roots,
        stage: 3,
        execPolicy: ExecPolicyConfig(),
        isConsultSession: true,
      ).value!;
      final consultNames =
          consultCompiled.leadToolSchemas.map((s) => s.name).toSet();
      for (final excluded in const <String>[
        'sys_ask_persona',
        'sys_dispatch_card',
        'sys_board_transition',
        'sys_board_list',
        'sys_board_update',
        'sys_board_reorder',
        'sys_shared_board_list',
        'sys_shared_board_read',
        'sys_shared_board_write',
      ]) {
        expect(consultNames, isNot(contains(excluded)));
      }

      // Ring 3 child excludes all 6 new tools via filterToolSchemasForPcb.
      final ring3Pcb = ProcessControlBlock(
        pid: 2,
        parentPid: 1,
        name: 'worker',
        ring: ProtectionRing.ring3,
        profile: ProcessProfileId.workspaceWorker,
        cspace: normalCompiled.cspace,
        quota: ResourceQuota.stage2Default,
        namespace: normalCompiled.namespace,
        memory: VirtualContextMemory(
          sessionId: 'ring3',
          systemInstruction: PinnedSystemInstruction(
            instruction: '',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      final ring3Filtered = filterToolSchemasForPcb(
        pcb: ring3Pcb,
        allSchemas: normalCompiled.allToolSchemas,
      ).map((s) => s.name).toSet();
      for (final excluded in const <String>[
        'sys_board_list',
        'sys_board_update',
        'sys_board_reorder',
        'sys_shared_board_list',
        'sys_shared_board_read',
        'sys_shared_board_write',
      ]) {
        expect(ring3Filtered, isNot(contains(excluded)));
      }

      // Group chat session preserves vcsTx, sets /workspace read-only, disables structured stop,
      // and excludes all groupChatDeniedSyscalls.
      final groupCompiled = compiler.compile(
        roots: roots,
        stage: 3,
        execPolicy: ExecPolicyConfig(),
        isGroupChatSession: true,
      ).value!;
      expect(
        groupCompiled.cspace.allRights,
        equals(const <CapRight>{
          CapRight.read,
          CapRight.vcsRead,
          CapRight.vcsTx,
          CapRight.llmInfer,
          CapRight.memManage,
        }),
      );
      expect(groupCompiled.enableStructuredStop, isFalse);
      expect(groupCompiled.aclPolicy.readOnlySubpaths, equals(const ['/workspace']));
      expect(
        groupCompiled.aclPolicy.deniedSubpaths,
        contains('/workspace/profiles/implementer/MEMORY.md'),
      );
      final groupAllNames =
          groupCompiled.allToolSchemas.map((s) => s.name).toSet();
      final groupLeadNames =
          groupCompiled.leadToolSchemas.map((s) => s.name).toSet();
      for (final denied in groupChatDeniedSyscalls) {
        expect(groupAllNames, isNot(contains(denied)));
        expect(groupLeadNames, isNot(contains(denied)));
      }
      expect(groupLeadNames, contains('sys_shared_board_write'));
      expect(groupLeadNames, contains('sys_board_list'));
      expect(groupLeadNames, contains('sys_board_reorder'));
    });

    test('KernelBootstrap enforces EACCES on /workspace/shared_boards direct write and blocks groupChatDeniedSyscalls at SyscallGate', () async {
      final sharedCoordinator = SharedBoardCoordinator(agentHomeDir: botHome);
      final normalBootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: botHome,
          agentHomeDir: botHome,
          personaId: 'architect',
          enableStage3Team: true,
          sharedBoardCoordinator: sharedCoordinator,
        ),
      );
      addTearDown(normalBootstrap.dispose);
      addTearDown(sharedCoordinator.dispose);

      // Direct sys_write_file to /workspace/shared_boards/notes.md must fail with EACCES.
      final directWriteRes = await normalBootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: normalBootstrap.capHandle,
          sessionId: normalBootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_write_file',
          args: const <String, dynamic>{
            'path': '/workspace/shared_boards/notes.md',
            'content': 'bypass attempt\n',
          },
        ),
      );
      expect(directWriteRes.ok, isFalse);
      expect(directWriteRes.error!.code, SyscallErrorCode.eacces);

      // Group chat bootstrap: sys_write_file & sys_tx_begin are NOT registered,
      // while sys_shared_board_write succeeds.
      final groupBootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: botHome,
          agentHomeDir: botHome,
          personaId: 'architect',
          enableStage3Team: true,
          isGroupChatSession: true,
          sharedBoardCoordinator: sharedCoordinator,
        ),
      );
      addTearDown(groupBootstrap.dispose);

      final ctx = SyscallContext(
        pid: 1,
        capHandle: groupBootstrap.capHandle,
        sessionId: groupBootstrap.sessionId,
      );
      final deniedWrite = await groupBootstrap.syscallGate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_write_file',
          args: const <String, dynamic>{
            'path': '/workspace/hack.txt',
            'content': 'nope',
          },
        ),
      );
      expect(deniedWrite.ok, isFalse);

      final deniedTx = await groupBootstrap.syscallGate.invoke(
        ctx,
        SyscallRequest(name: 'sys_tx_begin'),
      );
      expect(deniedTx.ok, isFalse);

      final allowedSharedWrite = await groupBootstrap.syscallGate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_shared_board_write',
          args: const <String, dynamic>{
            'mode': 'overwrite',
            'boardId': 'group_notes',
            'title': 'Group Notes',
            'content': '# Agreed Architecture\n',
          },
        ),
      );
      expect(allowedSharedWrite.ok, isTrue);
      final readBack = await sharedCoordinator.getBoard(boardId: 'group_notes');
      expect(readBack.ok, isTrue);
      expect(readBack.value!.contentMarkdown, contains('Agreed Architecture'));
    });
  });

  group('WP-3 PersonaManagementService CRUD & Auto Reload ([D-1405])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late BoardCoordinator boardCoordinator;
    late PersonaManagementService personaService;

    setUp(() async {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_persona_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome, subPersonas: const <String>['architect']);

      final lockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      final scheduler = BackgroundJobScheduler(
        repoLockRegistry: lockRegistry,
        providerQueue: queue,
      );
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
        jobScheduler: scheduler,
      );
      boardCoordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: botHome,
        repoLockRegistry: lockRegistry,
        actorSessionManager: sessionManager,
      );
      await boardCoordinator.restoreAndReconcile();
      personaService = PersonaManagementService(
        repoLockRegistry: lockRegistry,
        actorSessionManager: sessionManager,
        boardCoordinatorProvider: (_) => boardCoordinator,
      );
    });

    tearDown(() async {
      await personaService.dispose();
      await boardCoordinator.dispose();
      await sessionManager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('createPersona, updatePersona with auto context_reload, validation rejections, and deletePersona protection/archiving', () async {
      // 1. Validation rejections (zero side effects).
      final reservedRes = await personaService.createPersona(
        agentHomeDir: botHome,
        personaId: 'group',
      );
      expect(reservedRes.ok, isFalse);
      expect(reservedRes.error!.reason, 'RESERVED_PERSONA_ID');

      final dupRes = await personaService.createPersona(
        agentHomeDir: botHome,
        personaId: 'ARCHITECT',
      );
      expect(dupRes.ok, isFalse);
      expect(dupRes.error!.code, SyscallErrorCode.eexist);

      final badTempRes = await personaService.createPersona(
        agentHomeDir: botHome,
        personaId: 'qa',
        manifest: PersonaManifest(personaId: 'qa', temperature: 2.5),
      );
      expect(badTempRes.ok, isFalse);
      expect(badTempRes.error!.code, SyscallErrorCode.einval);
      expect(Directory(p.join(botHome, 'profiles', 'qa')).existsSync(), isFalse);

      final svgIconRes = await personaService.createPersona(
        agentHomeDir: botHome,
        personaId: 'qa',
        manifest: PersonaManifest(
          personaId: 'qa',
          icon: 'data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=',
        ),
      );
      expect(svgIconRes.ok, isFalse);
      expect(svgIconRes.error!.reason, 'INVALID_PERSONA_ICON');

      // 2. Valid createPersona with valid PNG Data URI icon.
      const validPngDataUri =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final createRes = await personaService.createPersona(
        agentHomeDir: botHome,
        personaId: 'qa',
        manifest: PersonaManifest(
          personaId: 'qa',
          displayName: 'QA Specialist',
          icon: validPngDataUri,
          temperature: 0.4,
        ),
        soulMd: '# QA Specialist\nFocus on edge cases.\n',
      );
      expect(createRes.ok, isTrue);
      expect(File(p.join(botHome, 'profiles', 'qa', 'profile.yaml')).existsSync(), isTrue);
      expect(Directory(p.join(botHome, 'profiles', 'qa', 'skills')).existsSync(), isTrue);

      final listed = const PersonaInspectionService().listPersonas(
        agentHomeDir: botHome,
      );
      final qaEntry = (listed['personas'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((e) => e['personaId'] == 'qa');
      expect(qaEntry['icon'], validPngDataUri);

      // 3. Open session for `qa` and verify updatePersona auto-reloads snapshotGeneration +1.
      final openRes = await sessionManager.openOrRestoreSession(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'qa',
        contextId: 'chat:direct:qa',
      );
      expect(openRes.ok, isTrue);
      final qaSession = openRes.value!.session;
      expect(qaSession.bootstrap.snapshotGeneration, 1);

      final updateRes = await personaService.updatePersona(
        agentHomeDir: botHome,
        personaId: 'qa',
        soulMd: '# QA Specialist v2\nUpdated rules.\n',
      );
      expect(updateRes.ok, isTrue);
      expect(updateRes.value!.reloadedSessionCount, 1);
      expect(qaSession.bootstrap.snapshotGeneration, 2);

      // 4. Delete default persona is rejected.
      final delDefault = await personaService.deletePersona(
        agentHomeDir: botHome,
        personaId: 'default',
      );
      expect(delDefault.ok, isFalse);
      expect(delDefault.error!.reason, 'CANNOT_DELETE_DEFAULT_PERSONA');

      // 5. Delete persona assigned to an active/unfinished card is rejected with PERSONA_IN_USE.
      final cardRes = await boardCoordinator.createCard(
        title: 'QA Verification Task',
        assigneePersonaId: 'qa',
        initialState: BoardCardState.backlog,
      );
      expect(cardRes.ok, isTrue);
      final delInUse = await personaService.deletePersona(
        agentHomeDir: botHome,
        personaId: 'qa',
      );
      expect(delInUse.ok, isFalse);
      expect(delInUse.error!.reason, 'PERSONA_IN_USE');

      // 6. Once card is deleted (or done), deletePersona archives profile and evicts idle session.
      await boardCoordinator.deleteCard(cardRes.value!.cardId);
      final delOk = await personaService.deletePersona(
        agentHomeDir: botHome,
        personaId: 'qa',
      );
      expect(delOk.ok, isTrue);
      expect(Directory(p.join(botHome, 'profiles', 'qa')).existsSync(), isFalse);
      expect(Directory(delOk.value!.archivedPath!).existsSync(), isTrue);
      expect(sessionManager.getActiveById(qaSession.sessionId), isNull);
    });
  });

  group('WP-3 GroupChatOrchestrator (U-01) & Single-Layer [PASS] Gate ([D-1407])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late BackgroundJobScheduler scheduler;
    late GroupChatOrchestrator orchestrator;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_group_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(
        botHome,
        subPersonas: const <String>['architect', 'implementer', 'reviewer'],
      );
      final lockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      scheduler = BackgroundJobScheduler(
        repoLockRegistry: lockRegistry,
        providerQueue: queue,
      );
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
        jobScheduler: scheduler,
      );
      orchestrator = GroupChatOrchestrator(sessionManager: sessionManager);
    });

    tearDown(() async {
      await orchestrator.dispose();
      await sessionManager.dispose();
      await scheduler.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('pre-validation rejects Mode A and out-of-range maxBotTurns', () async {
      final modeARes = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: null,
        userText: 'Hello team',
      );
      expect(modeARes.ok, isFalse);
      expect(modeARes.error!.reason, 'GROUP_CHAT_REQUIRES_BOT_HOME');

      final lowTurns = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Hello team',
        maxBotTurns: 0,
      );
      expect(lowTurns.ok, isFalse);
      expect(lowTurns.error!.reason, 'INVALID_MAX_BOT_TURNS');

      final highTurns = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Hello team',
        maxBotTurns: 31,
      );
      expect(highTurns.ok, isFalse);
      expect(highTurns.error!.reason, 'INVALID_MAX_BOT_TURNS');
    });

    test('hybrid @mention chain -> round-robin chunked [PASS] suppression (0 chunks, memory rollback) -> substantive interjection -> converged_all_pass', () async {
      var architectTurns = 0;
      var reviewerTurns = 0;
      final emittedStreamChunksByPersona = <String, List<String>>{};

      final driver = _ScriptedLlmDriver((req, _) async {
        final userMsg = req.prompt.messages.last.content;
        if (userMsg.contains('Your personaId: @architect')) {
          architectTurns += 1;
          if (architectTurns == 1) {
            return _textEvents(const <String>[
              'Design proposal: ',
              'use isolated VFS cache.',
            ]);
          }
          return _textEvents(const <String>[
            'Good catch, I will add TTL invalidation.',
          ]);
        }
        if (userMsg.contains('Your personaId: @implementer')) {
          // Streamed chunk-by-chunk [PASS]: must emit 0 downstream chunks and roll back memory.
          return _textEvents(const <String>['[PA', 'SS]']);
        }
        if (userMsg.contains('Your personaId: @reviewer')) {
          reviewerTurns += 1;
          if (reviewerTurns == 1) {
            return _textEvents(const <String>[
              '@architect please address cache invalidation edge cases.',
            ]);
          }
          return _textEvents(const <String>['PASS']);
        }
        // default persona passes during round-robin.
        return _textEvents(const <String>['[PASS]']);
      });

      final events = <GroupChatEvent>[];
      final sub = orchestrator.events.listen(events.add);
      addTearDown(sub.cancel);

      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect please propose caching architecture',
        maxBotTurns: 10,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
          onLlmStreamEvent: (sid, turnIndex, ev) {
            if (ev is LlmTextDelta) {
              final persona = base.personaId ?? 'default';
              emittedStreamChunksByPersona
                  .putIfAbsent(persona, () => <String>[])
                  .add(ev.text);
            }
          },
        ),
      );

      expect(res.ok, isTrue);
      final outcome = res.value!;
      expect(outcome.stopReason, 'converged_all_pass');
      // Substantive turns: architect(1) -> reviewer(1) -> architect(2) = 3 turns.
      expect(outcome.botTurnCount, 3);
      expect(outcome.passCount, greaterThanOrEqualTo(3));

      // Implementer only returned [PASS]: 0 chunks emitted, 0 timeline entries, 0 memory turns kept.
      expect(emittedStreamChunksByPersona['implementer'], isNull);
      final implSession = sessionManager.getActiveByKey(
        SessionKey(personaId: 'implementer', contextId: 'chat:group'),
        stateRootDir: botHome,
      );
      expect(implSession, isNotNull);
      expect(implSession!.bootstrap.pcb.memory.historySegment.turns, isEmpty);

      // Timeline contains user message + 3 substantive bot messages, ZERO [PASS] entries.
      final timeline = await ChatTimelineStore(stateRootDir: botHome)
          .loadRecent('chat:group');
      expect(timeline.length, 4);
      expect(
        timeline.any((e) => e.text.toUpperCase().contains('PASS')),
        isFalse,
      );

      // Final speaking_state event must reset to idle.
      final speakingEvents =
          events.where((e) => e.eventKind == 'speaking_state').toList();
      expect(speakingEvents.last.activity, 'idle');
      expect(speakingEvents.last.personaId, isNull);
    });

    test('mutual @mention infinite loop stops strictly at maxBotTurns=1 and maxBotTurns=3 with system_notice', () async {
      final driver = _ScriptedLlmDriver((req, _) async {
        final userMsg = req.prompt.messages.last.content;
        if (userMsg.contains('Your personaId: @architect')) {
          return _textEvents(const <String>['Handing to @implementer']);
        }
        return _textEvents(const <String>['Handing back to @architect']);
      });

      KernelBootstrapConfig customizer(KernelBootstrapConfig base) =>
          base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          );

      final res1 = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect start loop',
        maxBotTurns: 1,
        customizeConfig: customizer,
      );
      expect(res1.ok, isTrue);
      expect(res1.value!.stopReason, 'max_bot_turns_reached');
      expect(res1.value!.botTurnCount, 1);
      expect(
        res1.value!.appendedEntries
            .any((e) => e.kind == ChatTimelineEntryKind.systemNotice),
        isTrue,
      );

      final res3 = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect start loop 3',
        maxBotTurns: 3,
        customizeConfig: customizer,
      );
      expect(res3.ok, isTrue);
      expect(res3.value!.stopReason, 'max_bot_turns_reached');
      expect(res3.value!.botTurnCount, 3);
    });

    test('cancelActiveDiscussion halts an in-flight group round cleanly and emits idle state', () async {
      final started = Completer<void>();
      final gate = Completer<void>();

      final driver = _ScriptedLlmDriver((req, cancelToken) async {
        if (!started.isCompleted) {
          started.complete();
        }
        if (cancelToken != null) {
          await Future.any<void>(<Future<void>>[
            gate.future,
            cancelToken.onCancel,
          ]);
        }
        return _textEvents(const <String>['late response']);
      });

      final future = orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect wait for cancel',
        maxBotTurns: 6,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      await started.future;
      expect(orchestrator.isDiscussionActive(botHome), isTrue);
      expect(orchestrator.cancelActiveDiscussion(botHome), isTrue);

      final res = await future;
      expect(res.ok, isTrue);
      expect(res.value!.stopReason, 'cancelled');
      expect(orchestrator.isDiscussionActive(botHome), isFalse);
    });
  });

  group('WP-3 TaskDecompositionService (U-02) & batchCreateCards integration ([D-1408])', () {
    late Directory tempRoot;
    late String botHome;
    late String repoDir;
    late BoardCoordinator boardCoordinator;

    setUp(() async {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_decomp_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoDir = p.join(tempRoot.path, 'repo');
      _initBotHome(
        botHome,
        subPersonas: const <String>['implementer', 'reviewer'],
      );
      _initJjRepo(repoDir, initialFile: 'lib/app.dart', initialContent: 'void main() {}\n');

      boardCoordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoDir,
        repoLockRegistry: JjRepositoryLockRegistry(),
      );
      await boardCoordinator.restoreAndReconcile();
    });

    tearDown(() async {
      await boardCoordinator.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('preview creates 0 cards, auto-corrects assignee==reviewer, and commits edited subset via batchCreateCards', () async {
      final driver = _ScriptedLlmDriver((req, _) async {
        return _textEvents(const <String>[
          '''
```json
{
  "analysisSummary": "Analyzed lib/app.dart and split into 3 subtasks.",
  "subtasks": [
    {
      "tempId": "sub_1",
      "title": "Add schema validation",
      "description": "Validate payloads",
      "acceptanceCriteria": "Unit tests pass",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "implementer",
      "stackOnTempId": null
    },
    {
      "tempId": "sub_2",
      "title": "Wire API endpoint",
      "description": "Expose handler",
      "acceptanceCriteria": "API returns 200",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": "sub_1"
    },
    {
      "tempId": "sub_3",
      "title": "Optional polish",
      "description": "Drop me in UI",
      "acceptanceCriteria": "N/A",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": null
    }
  ]
}
```
''',
        ]);
      });

      final service = TaskDecompositionService(
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      // Missing input fails with EINVAL.
      final missingRes = await service.generateDecompositionPreview(
        targetWorkspaceDir: repoDir,
        agentHomeDir: botHome,
      );
      expect(missingRes.ok, isFalse);
      expect(missingRes.error!.reason, 'MISSING_DECOMPOSITION_INPUT');

      // Generate preview: 0 cards created yet, assignee==reviewer auto-corrected.
      final previewRes = await service.generateDecompositionPreview(
        requirementText: 'Implement validated API endpoint',
        targetWorkspaceDir: repoDir,
        agentHomeDir: botHome,
        originChatContextId: 'chat:direct:default',
      );
      expect(previewRes.ok, isTrue);
      expect(boardCoordinator.cards, isEmpty);

      final preview = previewRes.value!;
      expect(preview.subtasks.length, 3);
      expect(preview.subtasks[0].assigneePersonaId, 'implementer');
      expect(
        preview.subtasks[0].reviewerPersonaId,
        isNot('implementer'),
      );
      expect(preview.subtasks[0].sortOrder, 10);
      expect(preview.subtasks[1].sortOrder, 20);

      // User drops sub_3 and commits sub_1 + sub_2 via batchCreateCards.
      final commitItems = preview.subtasks
          .take(2)
          .map((s) => s.toBatchCreateCardItem(targetWorkspaceDir: repoDir))
          .toList(growable: false);
      final batchRes = await boardCoordinator.batchCreateCards(
        items: commitItems,
        originChatContextId: preview.originChatContextId,
        originPersonaId: 'default',
      );
      expect(batchRes.ok, isTrue);
      expect(batchRes.value!.length, 2);
      expect(boardCoordinator.cards.length, 2);
      expect(batchRes.value![1].parentTaskId, batchRes.value![0].cardId);
    });
  });

  group('WP-3 Dynamic Workspace Rebind ([D-1409])', () {
    late Directory tempRoot;
    late String botHome;
    late String repoA;
    late String repoB;
    late String nonJjDir;
    late ActorSessionManager sessionManager;
    late BackgroundJobScheduler scheduler;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_rebind_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoA = p.join(tempRoot.path, 'repo_a');
      repoB = p.join(tempRoot.path, 'repo_b');
      nonJjDir = p.join(tempRoot.path, 'plain_dir');

      _initBotHome(botHome, subPersonas: const <String>['implementer']);
      _initJjRepo(
        repoA,
        initialFile: 'repo_a.txt',
        initialContent: 'hello from repo A\n',
      );
      _initJjRepo(
        repoB,
        initialFile: 'repo_b.txt',
        initialContent: 'hello from repo B\n',
      );
      Directory(nonJjDir).createSync(recursive: true);

      final lockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      scheduler = BackgroundJobScheduler(
        repoLockRegistry: lockRegistry,
        providerQueue: queue,
      );
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
        jobScheduler: scheduler,
      );
    });

    tearDown(() async {
      await sessionManager.dispose();
      await scheduler.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('cleanly re-bootstraps chat session to repoB, purges old-repo VfsCleanPages, preserves card:* session on repoA, and rejects non-.jj', () async {
      // 1. Open chat session on repoA and seed conversation history + old-repo VfsCleanPage.
      final chatOpen = await sessionManager.openOrRestoreSession(
        cwd: repoA,
        agentHomeDir: botHome,
        personaId: 'default',
        contextId: 'chat:direct:default',
      );
      expect(chatOpen.ok, isTrue);
      final chatSession = chatOpen.value!.session;
      chatSession.bootstrap.pcb.memory.appendUserTurn('Inspect repo A');
      chatSession.bootstrap.pcb.memory.appendToolResultTurn(
        CanonicalToolResultTurn(
          canonicalCallId: 'call_1',
          toolName: 'sys_read_lines',
          content: '{"content":"hello from repo A"}',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/repo_a.txt'},
          virtualPath: '/workspace/repo_a.txt',
          readSha256: 'abc123',
        ),
      );
      expect(chatSession.bootstrap.pcb.memory.pageTable.cleanPages.length, 1);

      // 2. Open a card:* session bound to repoA (must remain untouched).
      final cardOpen = await sessionManager.openOrRestoreSession(
        cwd: repoA,
        agentHomeDir: botHome,
        personaId: 'implementer',
        contextId: 'card:card_01',
      );
      expect(cardOpen.ok, isTrue);
      final cardSession = cardOpen.value!.session;

      // 3. Reject non-.jj directory with EINVAL: NOT_A_JJ_REPO (zero side effects).
      final badSwitch = await sessionManager.rebindChatSessionsWorkspace(
        newCwd: nonJjDir,
        newAgentHomeDir: botHome,
        primarySessionId: chatSession.sessionId,
      );
      expect(badSwitch.ok, isFalse);
      expect(badSwitch.error!.reason, 'NOT_A_JJ_REPO');
      expect(
        sessionManager
            .getActiveById(chatSession.sessionId)!
            .bootstrap
            .workspaceHostRoot,
        p.normalize(p.absolute(repoA)),
      );

      // 4. Reject detachBotHome when bot jobs are active.
      final detachBlocked = await sessionManager.rebindChatSessionsWorkspace(
        newCwd: repoB,
        detachBotHome: true,
        hasActiveBotJobsCheck: () => true,
      );
      expect(detachBlocked.ok, isFalse);
      expect(detachBlocked.error!.reason, 'BOT_JOBS_ACTIVE');

      // 5. Switch active cwd from repoA -> repoB.
      var materializedRestored = false;
      sessionManager.onSessionMaterialized = (session, {required restored}) {
        if (session.sessionId == chatSession.sessionId && restored) {
          materializedRestored = true;
        }
      };

      final rebindRes = await sessionManager.rebindChatSessionsWorkspace(
        newCwd: repoB,
        newAgentHomeDir: botHome,
        primarySessionId: chatSession.sessionId,
      );
      expect(rebindRes.ok, isTrue);
      final rebind = rebindRes.value!;
      expect(materializedRestored, isTrue);
      expect(rebind.purgedCleanPageCount, 1);
      expect(rebind.preservedCardSessionIds, contains(cardSession.sessionId));

      // Rebound chat session carries conversation turns, has 0 old-repo CleanPages,
      // and reads repo_b.txt from /workspace.
      final reboundChat = rebind.reboundPrimarySession!;
      expect(
        reboundChat.bootstrap.workspaceHostRoot,
        p.normalize(p.absolute(repoB)),
      );
      expect(reboundChat.bootstrap.pcb.memory.historySegment.turns.length, 2);
      expect(reboundChat.bootstrap.pcb.memory.pageTable.cleanPages, isEmpty);

      final readRepoB = await reboundChat.bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: reboundChat.bootstrap.capHandle,
          sessionId: reboundChat.sessionId,
        ),
        SyscallRequest(
          name: 'sys_read_lines',
          args: const <String, dynamic>{'path': '/workspace/repo_b.txt'},
        ),
      );
      expect(readRepoB.ok, isTrue);
      expect(readRepoB.value!['content'], contains('hello from repo B'));

      // Card session remains alive and bound to repoA.
      final liveCard = sessionManager.getActiveById(cardSession.sessionId)!;
      expect(
        liveCard.bootstrap.workspaceHostRoot,
        p.normalize(p.absolute(repoA)),
      );
      final readRepoAFromCard = await liveCard.bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: liveCard.bootstrap.capHandle,
          sessionId: liveCard.sessionId,
        ),
        SyscallRequest(
          name: 'sys_read_lines',
          args: const <String, dynamic>{'path': '/workspace/repo_a.txt'},
        ),
      );
      expect(readRepoAFromCard.ok, isTrue);
      expect(
        readRepoAFromCard.value!['content'],
        contains('hello from repo A'),
      );
    });
  });
}
