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
      // SharedBoard syscalls are now Ring 1 SystemService tools (not in core catalog).
      expect(defaultSyscallRequiredRights.containsKey('sys_shared_board_list'), isFalse);
      expect(defaultSyscallRequiredRights.containsKey('sys_shared_board_read'), isFalse);
      expect(defaultSyscallRequiredRights.containsKey('sys_shared_board_write'), isFalse);

      final roots = ExecutionRootsResolver.resolve(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'architect',
      ).value!;
      const compiler = SessionContextCompiler();

      // Normal Mode B/C Task Phase does not include unmounted Ring 1 shared_board tools.
      final normalCompiled = compiler.compile(
        roots: roots,
        stage: 3,
        execPolicy: ExecPolicyConfig(),
      ).value!;
      final normalNames =
          normalCompiled.leadToolSchemas.map((s) => s.name).toSet();
      expect(normalNames, isNot(contains('sys_shared_board_list')));
      expect(normalNames, isNot(contains('sys_shared_board_read')));
      expect(normalNames, isNot(contains('sys_shared_board_write')));
      expect(
        normalCompiled.aclPolicy.readOnlySubpaths,
        isNot(contains('/workspace/shared_boards')),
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
        groupCompiled.cspace.rightsForScope('/workspace'),
        equals(const <CapRight>{
          CapRight.read,
          CapRight.vcsRead,
          CapRight.llmInfer,
          CapRight.memManage,
        }),
      );
      expect(
        groupCompiled.cspace.rightsForScope('svc:shared_board'),
        isEmpty,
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
      // SharedBoard is now a Ring 1 SystemService (not part of core catalog).
      expect(groupLeadNames, isNot(contains('sys_shared_board_write')));
    });

    test('KernelBootstrap enforces EACCES on service-contributed /workspace/shared_boards direct write and blocks groupChatDeniedSyscalls at SyscallGate', () async {
      final normalBootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: botHome,
          agentHomeDir: botHome,
          personaId: 'architect',
          enableStage3Team: true,
          extraBotHomeReadOnlySubpaths: const <String>[
            '/workspace/shared_boards',
          ],
        ),
      );
      addTearDown(normalBootstrap.dispose);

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

      // Group chat bootstrap: sys_write_file & sys_tx_begin are NOT registered.
      final groupBootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: botHome,
          agentHomeDir: botHome,
          personaId: 'architect',
          enableStage3Team: true,
          isGroupChatSession: true,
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

      final unmountedSharedWrite = await groupBootstrap.syscallGate.invoke(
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
      expect(unmountedSharedWrite.ok, isFalse);
    });

    test(
      '[D-3101] Mode C Consult and GroupChat deny representative persona MEMORY.md and journal '
      'with EACCES: PROTECTED_PERSONA_PATH while allowing /workspace/skills, own memory, Mode B, and external repo',
      () async {
        Directory(p.join(botHome, 'journal')).createSync(recursive: true);
        File(p.join(botHome, 'journal', '2026-12-27.md'))
            .writeAsStringSync('# Lead Journal\n');
        Directory(p.join(botHome, 'skills', 'root-skill'))
            .createSync(recursive: true);
        File(p.join(botHome, 'skills', 'root-skill', 'SKILL.md'))
            .writeAsStringSync(
          '---\nname: root-skill\ndescription: Root skill\n---\n# Root Skill\n',
        );

        final extRepo = p.join(tempRoot.path, 'd3101_ext_repo');
        _initJjRepo(extRepo);
        File(p.join(extRepo, 'MEMORY.md'))
            .writeAsStringSync('# External MEMORY\n');

        final modeCRoots = ExecutionRootsResolver.resolve(
          cwd: botHome,
          agentHomeDir: botHome,
          personaId: 'architect',
        ).value!;
        final modeBRoots = ExecutionRootsResolver.resolve(
          cwd: botHome,
          agentHomeDir: botHome,
        ).value!;
        final modeCExtRoots = ExecutionRootsResolver.resolve(
          cwd: extRepo,
          agentHomeDir: botHome,
          personaId: 'architect',
        ).value!;

        for (final isConsult in const <bool>[true, false]) {
          final isGroup = !isConsult;
          final label = isConsult ? 'Consult' : 'GroupChat';

          // Mode C × Bot Home: deniedSubpaths includes representative MEMORY.md & journal, excludes /workspace/skills.
          final modeCPolicy = VfsAclPolicyBuilder.build(
            roots: modeCRoots,
            phase: SessionRunPhase.task,
            isConsultSession: isConsult,
            isGroupChatSession: isGroup,
          );
          expect(
            modeCPolicy.deniedSubpaths,
            containsAll(<String>[
              '/workspace/MEMORY.md',
              '/workspace/journal',
              '/workspace/profiles/implementer/MEMORY.md',
              '/workspace/profiles/implementer/journal',
            ]),
            reason: '$label Mode C deniedSubpaths',
          );
          expect(
            modeCPolicy.deniedSubpaths,
            isNot(contains('/workspace/skills')),
            reason: '$label Mode C must not deny /workspace/skills',
          );

          // Mode B × Bot Home: representative MEMORY.md & journal are NOT denied.
          final modeBPolicy = VfsAclPolicyBuilder.build(
            roots: modeBRoots,
            phase: SessionRunPhase.task,
            isConsultSession: isConsult,
            isGroupChatSession: isGroup,
          );
          expect(
            modeBPolicy.deniedSubpaths,
            isNot(contains('/workspace/MEMORY.md')),
            reason: '$label Mode B must allow own /workspace/MEMORY.md',
          );
          expect(
            modeBPolicy.deniedSubpaths,
            isNot(contains('/workspace/journal')),
            reason: '$label Mode B must allow own /workspace/journal',
          );

          // Mode C × External repo: deniedSubpaths is empty.
          final modeCExtPolicy = VfsAclPolicyBuilder.build(
            roots: modeCExtRoots,
            phase: SessionRunPhase.task,
            isConsultSession: isConsult,
            isGroupChatSession: isGroup,
          );
          expect(
            modeCExtPolicy.deniedSubpaths,
            isEmpty,
            reason: '$label Mode C external repo must have empty deniedSubpaths',
          );

          // Runtime SyscallGate enforcement on Mode C × Bot Home.
          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              personaId: 'architect',
              enableStage3Team: true,
              isConsultSession: isConsult,
              isGroupChatSession: isGroup,
            ),
          );
          addTearDown(bootstrap.dispose);
          final ctx = SyscallContext(
            pid: 1,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );

          for (final protectedPath in const <String>[
            '/workspace/MEMORY.md',
            '/workspace/journal/2026-12-27.md',
          ]) {
            final res = await bootstrap.syscallGate.invoke(
              ctx,
              SyscallRequest(
                name: 'sys_read_lines',
                args: <String, dynamic>{'path': protectedPath},
              ),
            );
            expect(res.ok, isFalse, reason: '$label read $protectedPath must fail');
            expect(res.error!.code, equals(SyscallErrorCode.eacces));
            expect(res.error!.reason, equals('PROTECTED_PERSONA_PATH'));
          }

          final skillRead = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_read_lines',
              args: const <String, dynamic>{
                'path': '/workspace/skills/root-skill/SKILL.md',
              },
            ),
          );
          expect(skillRead.ok, isTrue, reason: '$label skill read: ${skillRead.error}');

          final ownMemoryRead = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_read_lines',
              args: const <String, dynamic>{
                'path': '/workspace/profiles/architect/MEMORY.md',
              },
            ),
          );
          expect(
            ownMemoryRead.ok,
            isTrue,
            reason: '$label own memory read: ${ownMemoryRead.error}',
          );
        }
      },
    );
  });

  group('WP-3 PersonaManagementService CRUD & Auto Reload ([D-1405])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late bool qaInUse;
    late PersonaManagementService personaService;

    setUp(() async {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_persona_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome, subPersonas: const <String>['architect']);

      final lockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
      );
      qaInUse = true;
      personaService = PersonaManagementService(
        repoLockRegistry: lockRegistry,
        actorSessionManager: sessionManager,
      );
      personaService.addUsageGuard(({
        required String agentHomeDir,
        required String canonicalPersonaId,
      }) async {
        if (qaInUse && canonicalPersonaId.toLowerCase() == 'qa') {
          return SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PERSONA_IN_USE',
            message: 'Persona is in use.',
            recoverable: true,
          );
        }
        return null;
      });
    });

    tearDown(() async {
      await personaService.dispose();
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

      // 5. External PersonaUsageGuard rejects deletePersona with PERSONA_IN_USE.
      final delInUse = await personaService.deletePersona(
        agentHomeDir: botHome,
        personaId: 'qa',
      );
      expect(delInUse.ok, isFalse);
      expect(delInUse.error!.reason, 'PERSONA_IN_USE');

      // 6. Once the guard clears, deletePersona archives profile and evicts idle session.
      qaInUse = false;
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

  group('WP-1A Conference Read-Only Isolation, sys_ask_persona Denial & deriveIsolatedReadOnlyChildConfig ([D-2702], [D-2709])', () {
    late Directory tempRoot;
    late String botHome;
    late String repoB;
    late ActorSessionManager sessionManager;
    late JjRepositoryLockRegistry lockRegistry;
    late ProviderExecutionQueue queue;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp1a_conf_iso_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoB = p.join(tempRoot.path, 'repo_b');
      _initBotHome(
        botHome,
        subPersonas: const <String>['architect', 'implementer'],
      );
      _initJjRepo(repoB);
      lockRegistry = JjRepositoryLockRegistry();
      queue = ProviderExecutionQueue();
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
      );
    });

    tearDown(() async {
      await sessionManager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('conference:* sessions enforce Read-Only group isolation on open, snapshot restore, and workspace rebind, and deny sys_ask_persona', () async {
      final openRes = await sessionManager.openOrRestoreSession(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'architect',
        contextId: 'conference:convene:conv_001',
      );
      expect(openRes.ok, isTrue, reason: '${openRes.error}');
      final session = openRes.value!.session;
      expect(session.bootstrap.isGroupChatSession, isTrue);

      Future<void> expectGroupChatSyscallsBlocked(
        KernelBootstrap bootstrap,
      ) async {
        final ctx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        );
        final askRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: const <String, dynamic>{
              'personaId': 'implementer',
              'question': 'Should be blocked',
            },
          ),
        );
        expect(askRes.ok, isFalse);
        expect(askRes.error!.reason, 'UNKNOWN_SYSCALL');

        final writeRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_write_file',
            args: const <String, dynamic>{
              'path': '/workspace/blocked.txt',
              'content': 'blocked',
            },
          ),
        );
        expect(writeRes.ok, isFalse);
        expect(writeRes.error!.reason, 'UNKNOWN_SYSCALL');
      }

      await expectGroupChatSyscallsBlocked(session.bootstrap);

      // Direct PersonaConsultRunner invocation with isGroupChatSession: true fails closed with GROUP_CHAT_SYSCALL_DENIED.
      final runner = PersonaConsultRunner(
        executionRoots: session.bootstrap.executionRoots,
        runPhaseProvider: () => SessionRunPhase.task,
        workspaceHostRootProvider: () => session.bootstrap.workspaceHostRoot,
        isConsultSession: false,
        isGroupChatSession: true,
      );
      final execRes = await runner.execute(
        SyscallExecutionContext(
          syscallName: sysAskPersonaName,
          pcb: session.bootstrap.pcb,
          context: SyscallContext(
            pid: session.bootstrap.pcb.pid,
            capHandle: session.bootstrap.capHandle,
            sessionId: session.sessionId,
          ),
          args: const <String, dynamic>{
            'personaId': 'implementer',
            'question': 'Should be blocked',
          },
          syscallSeq: 1,
        ),
      );
      expect(execRes.ok, isFalse);
      expect(execRes.error!.code, SyscallErrorCode.eperm);
      expect(execRes.error!.reason, 'GROUP_CHAT_SYSCALL_DENIED');

      // Persist snapshot and restore via a fresh ActorSessionManager -> isGroupChatSession remains true.
      await sessionManager.saveSessionSnapshot(session);
      final restoredManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
      );
      addTearDown(restoredManager.dispose);

      final restoredRes = await restoredManager.openOrRestoreSession(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'architect',
        contextId: 'conference:convene:conv_001',
      );
      expect(restoredRes.ok, isTrue, reason: '${restoredRes.error}');
      expect(restoredRes.value!.restored, isTrue);
      expect(restoredRes.value!.session.bootstrap.isGroupChatSession, isTrue);
      await expectGroupChatSyscallsBlocked(
        restoredRes.value!.session.bootstrap,
      );

      // Rebind workspace -> isGroupChatSession remains true.
      final rebindRes = await restoredManager.rebindChatSessionsWorkspace(
        primarySessionId: restoredRes.value!.session.sessionId,
        newCwd: repoB,
        newAgentHomeDir: botHome,
      );
      expect(rebindRes.ok, isTrue, reason: '${rebindRes.error}');
      final rebound = rebindRes.value!.reboundPrimarySession;
      expect(rebound, isNotNull);
      expect(rebound!.bootstrap.isGroupChatSession, isTrue);
      await expectGroupChatSyscallsBlocked(rebound.bootstrap);
    });

    test('KernelBootstrap.deriveIsolatedReadOnlyChildConfig enforces consult+group isolation and inherits runtime dependencies', () async {
      final parentRes = await sessionManager.openOrRestoreSession(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'default',
        contextId: 'chat:direct:default',
      );
      expect(parentRes.ok, isTrue, reason: '${parentRes.error}');
      final parentBootstrap = parentRes.value!.session.bootstrap;

      final childRootsRes = ExecutionRootsResolver.resolve(
        cwd: botHome,
        agentHomeDir: botHome,
        personaId: 'architect',
      );
      expect(childRootsRes.ok, isTrue, reason: '${childRootsRes.error}');
      final childRoots = childRootsRes.value!;

      final childConfig = parentBootstrap.deriveIsolatedReadOnlyChildConfig(
        childRoots: childRoots,
        childSessionId: 'conv_child_1',
        childContextId: 'conference:convene:conv_child_1',
        quota: const ResourceQuota(
          maxChildProcesses: 0,
          maxSyscallCountPerTurn: 24,
          maxTotalSyscalls: 24,
          maxTotalTokens: 16384,
          maxWallTimeMs: 120000,
        ),
        maxStepsPerTurn: 6,
      );

      expect(childConfig.isConsultSession, isTrue);
      expect(childConfig.isGroupChatSession, isTrue);
      expect(childConfig.enableStage2Multiprocess, isFalse);
      expect(childConfig.enableStage3Team, isFalse);
      expect(childConfig.enableStructuredStopSyscalls, isFalse);
      expect(childConfig.serviceRegistry, isNull);
      expect(childConfig.extraServiceCapabilities, isEmpty);
      expect(identical(childConfig.llmRouter, parentBootstrap.llmRouter), isTrue);
      expect(identical(childConfig.providerExecutionQueue, queue), isTrue);
      expect(identical(childConfig.repoLockRegistry, lockRegistry), isTrue);
      expect(
        childConfig.sessionContextIdProvider?.call(),
        equals('conference:convene:conv_child_1'),
      );

      final cspaceEntries = childConfig.leadCspace!.entries;
      expect(cspaceEntries, hasLength(1));
      expect(cspaceEntries.single.resourceScope, '/workspace');
      expect(
        cspaceEntries.single.rights,
        equals(const <CapRight>{
          CapRight.read,
          CapRight.vcsRead,
          CapRight.llmInfer,
          CapRight.memManage,
        }),
      );

      final childBootstrap = KernelBootstrap.create(childConfig);
      addTearDown(childBootstrap.dispose);
      expect(childBootstrap.isConsultSession, isTrue);
      expect(childBootstrap.isGroupChatSession, isTrue);
      final childCtx = SyscallContext(
        pid: childBootstrap.pcb.pid,
        capHandle: childBootstrap.capHandle,
        sessionId: childBootstrap.sessionId,
      );
      final childAsk = await childBootstrap.syscallGate.invoke(
        childCtx,
        SyscallRequest(
          name: sysAskPersonaName,
          args: const <String, dynamic>{
            'personaId': 'implementer',
            'question': 'Should be blocked',
          },
        ),
      );
      expect(childAsk.ok, isFalse);
      expect(childAsk.error!.reason, 'UNKNOWN_SYSCALL');
      final childWrite = await childBootstrap.syscallGate.invoke(
        childCtx,
        SyscallRequest(
          name: 'sys_write_file',
          args: const <String, dynamic>{
            'path': '/workspace/blocked.txt',
            'content': 'blocked',
          },
        ),
      );
      expect(childWrite.ok, isFalse);
      expect(childWrite.error!.reason, 'UNKNOWN_SYSCALL');
    });
  });

  group('WP-3 Dynamic Workspace Rebind ([D-1409])', () {
    late Directory tempRoot;
    late String botHome;
    late String repoA;
    late String repoB;
    late String nonJjDir;
    late ActorSessionManager sessionManager;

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
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
        sessionPolicyResolver: (sessionKey, roots) =>
            sessionKey.contextId.startsWith('card:') ||
                    sessionKey.contextId.startsWith('task:')
                ? const SessionLifecyclePolicy(
                    preserveOnWorkspaceSwitch: true,
                  )
                : SessionLifecyclePolicy.interactiveDefault,
      );
    });

    tearDown(() async {
      await sessionManager.dispose();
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
      expect(rebind.preservedSessionIds, contains(cardSession.sessionId));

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
