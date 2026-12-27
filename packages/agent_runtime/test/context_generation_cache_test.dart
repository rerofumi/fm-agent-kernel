import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

LlmDoneEvent _done({
  String content = '',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) =>
    makeLlmDoneEvent(content: content, toolCalls: toolCalls);

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._handlers);

  final List<List<LlmStreamEvent> Function(LlmChatRequest request)> _handlers;
  final List<LlmChatRequest> recordedRequests = <LlmChatRequest>[];
  int _callIndex = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    recordedRequests.add(request);
    final idx = _callIndex < _handlers.length ? _callIndex : _handlers.length - 1;
    _callIndex += 1;
    for (final event in _handlers[idx](request)) {
      yield event;
    }
  }
}

void _initJjRepo(String dirPath) => initJjRepoAt(dirPath);

void main() {
  group('Mode A backward compatibility & 6-slot ContextAssembler ([D-805], [D-818])',
      () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_ctx_gen_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
      'Mode A without AGENTS.md or skills matches AgentPrompts.buildLeadInstruction byte-for-byte and preserves tool set',
      () async {
        final repoDir = p.join(tempRoot.path, 'mode_a_repo');
        _initJjRepo(repoDir);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repoDir,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.executionRoots.mode, equals(ExecutionMode.modeA));
        expect(bootstrap.runPhase, equals(SessionRunPhase.task));
        expect(bootstrap.snapshotGeneration, equals(1));

        final expectedBase = AgentPrompts.buildLeadInstruction(stage: 3);
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          equals(expectedBase),
        );

        final toolNames = bootstrap.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(toolNames, isNot(contains('sys_skill_list')));
        expect(toolNames, isNot(contains('sys_skill_read')));
        expect(toolNames, isNot(contains('sys_request_input')));
        expect(toolNames, isNot(contains('sys_report_blocked')));
        expect(toolNames, isNot(contains('sys_persona_bootstrap_commit')));
      },
    );

    test(
      'Mode B/C always exposes sys_skill_list/sys_skill_read at 0 skills (TA-06), '
      'overlays live learned skill without mutating Segment 0, tracks usage via SkillUsageTrackerHook, '
      'and reloads Segment 0 only after Clock DI idle threshold or /reload',
      () async {
        final botHome = p.join(tempRoot.path, 'bot_home');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\nBe helpful.\n');
        File(p.join(botHome, 'AGENTS.md')).writeAsStringSync('# Role\nPartner bot.\n');

        var now = DateTime.utc(2026, 11, 29, 10, 0, 0);
        final driver = _ScriptedLlmDriver(<List<LlmStreamEvent> Function(LlmChatRequest)>[
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('Turn 1 reply'),
                _done(content: 'Turn 1 reply'),
              ],
          // Turn 2: call sys_skill_read on live-learned skill
          (_) {
            final tc = LlmToolCallSpec(
              id: 'call_skill_1',
              name: 'sys_skill_read',
              arguments: const <String, dynamic>{'name': 'live-learned'},
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(tc),
              _done(toolCalls: <LlmToolCallSpec>[tc]),
            ];
          },
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('Read live skill successfully'),
                _done(content: 'Read live skill successfully'),
              ],
          // Turn 3 (after idle threshold): final reply
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('Turn 3 after idle reload'),
                _done(content: 'Turn 3 after idle reload'),
              ],
        ]);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            clock: () => now,
            contextReloadIdleThreshold: const Duration(minutes: 15),
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.executionRoots.mode, equals(ExecutionMode.modeB));
        expect(bootstrap.runPhase, equals(SessionRunPhase.task));
        expect(bootstrap.skillRegistry.isEmpty, isTrue);

        // TA-06: sys_skill_list & sys_skill_read are advertised even at 0 skills in Mode B/C.
        final toolNames = bootstrap.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(toolNames, contains('sys_skill_list'));
        expect(toolNames, contains('sys_skill_read'));
        expect(toolNames, contains('sys_request_input'));
        expect(toolNames, contains('sys_report_blocked'));

        final gen1Instruction =
            bootstrap.pcb.memory.systemSegment.pinned.instruction;
        final gen1Sha = bootstrap.contextSnapshot.instructionSha256;

        // Turn 1
        final t1 = await bootstrap.leadAgent.runTurn(userInput: 'Hello');
        expect(t1.ok, isTrue);
        expect(bootstrap.snapshotGeneration, equals(1));

        // Background growth writes a new skill to disk AND overlays it into active session.
        final skillDir = Directory(p.join(botHome, 'skills', 'live-learned'))
          ..createSync(recursive: true);
        final skillFile = File(p.join(skillDir.path, 'SKILL.md'));
        const skillBody = '---\nname: live-learned\ndescription: Live learned skill\nmaturity: tentative\n---\n# Live Learned\nUse this!\n';
        skillFile.writeAsStringSync(skillBody);

        bootstrap.applyLiveLearnedSkill(
          SkillManifest(
            name: 'live-learned',
            description: 'Live learned skill',
            virtualPath: '/skills/live-learned/SKILL.md',
            hostFilePath: skillFile.path,
            hostDirectoryPath: skillDir.path,
            sourceRootPath: p.join(botHome, 'skills'),
            maturity: SkillMaturity.tentative,
            scope: SkillScope.persona,
            version: 1,
            snapshotContent: skillBody,
            snapshotSha256: 'a' * 64,
          ),
        );

        // Advance clock by only 5 minutes (< 15 min threshold) -> Segment 0 MUST stay immutable!
        now = now.add(const Duration(minutes: 5));
        final t2 = await bootstrap.leadAgent.runTurn(userInput: 'Use new skill');
        expect(t2.ok, isTrue);
        expect(bootstrap.snapshotGeneration, equals(1));
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          equals(gen1Instruction),
        );
        expect(bootstrap.contextSnapshot.instructionSha256, equals(gen1Sha));

        // Verify Segment 2 received [Growth Notice] on Turn 2.
        final turn2UserText = bootstrap.pcb.memory.historySegment.turns
            .whereType<CanonicalUserTurn>()
            .last
            .text;
        expect(
          turn2UserText,
          contains('[Growth Notice] Newly learned skill available via sys_skill_read: live-learned (v1)'),
        );

        // Verify SkillUsageTrackerHook recorded activation in memory.
        expect(bootstrap.skillUsageTracker.activatedSkills, hasLength(1));
        expect(
          bootstrap.skillUsageTracker.activatedSkills.first.name,
          equals('live-learned'),
        );
        expect(
          bootstrap.skillUsageTracker.activatedSkills.first.maturity,
          equals(SkillMaturity.tentative),
        );

        // Advance clock by 16 minutes (>= 15 min threshold) -> next turn triggers generation 2 reload!
        now = now.add(const Duration(minutes: 16));
        final t3 = await bootstrap.leadAgent.runTurn(userInput: 'After idle');
        expect(t3.ok, isTrue);
        expect(bootstrap.snapshotGeneration, equals(2));
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          contains('<skill_catalog>'),
        );
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          contains('live-learned'),
        );

        // Explicit /reload advances generation to 3 and picks up updated SOUL.md.
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\nUpdated soul v3.\n');
        final reloadRes = bootstrap.reloadContext();
        expect(reloadRes.ok, isTrue);
        expect(bootstrap.snapshotGeneration, equals(3));
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          contains('Updated soul v3.'),
        );
      },
    );

    test(
      'injects one-shot [Context Truncation Notice] in Segment 2 on first turn only, never in Segment 0',
      () async {
        final botHome = p.join(tempRoot.path, 'trunc_bot');
        _initJjRepo(botHome);
        // Oversized SOUL.md (> 8000 chars cap)
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('S' * 8050);

        final driver = _ScriptedLlmDriver(<List<LlmStreamEvent> Function(LlmChatRequest)>[
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('ok1'),
                _done(content: 'ok1'),
              ],
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('ok2'),
                _done(content: 'ok2'),
              ],
        ]);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.contextSnapshot.hasTruncations, isTrue);
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          isNot(contains('[Context Truncation Notice]')),
        );

        await bootstrap.leadAgent.runTurn(userInput: 'First');
        await bootstrap.leadAgent.runTurn(userInput: 'Second');

        final userTurns = bootstrap.pcb.memory.historySegment.turns
            .whereType<CanonicalUserTurn>()
            .toList();
        expect(userTurns, hasLength(2));
        expect(
          userTurns[0].text,
          contains('[Context Truncation Notice]'),
        );
        expect(
          userTurns[1].text,
          isNot(contains('[Context Truncation Notice]')),
        );
      },
    );

    test(
      'Bot Mode enforces Task Phase VfsAclPolicy and routes audit logs to agentHomeDir with persona attribution',
      () async {
        final botHome = p.join(tempRoot.path, 'acl_bot');
        final extRepo = p.join(tempRoot.path, 'ext_repo');
        _initJjRepo(botHome);
        _initJjRepo(extRepo);

        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Root Soul\n');
        final reviewerDir = Directory(p.join(botHome, 'profiles', 'reviewer'))
          ..createSync(recursive: true);
        File(p.join(reviewerDir.path, 'SOUL.md')).writeAsStringSync('# Reviewer\n');
        File(p.join(reviewerDir.path, 'MEMORY.md')).writeAsStringSync('Secret reviewer memory\n');

        final architectDir = Directory(p.join(botHome, 'profiles', 'architect'))
          ..createSync(recursive: true);
        File(p.join(architectDir.path, 'SOUL.md')).writeAsStringSync('# Architect\n');
        File(p.join(architectDir.path, 'MEMORY.md')).writeAsStringSync('Architect memory\n');

        // 1. Inside Bot Home as architect -> reviewer MEMORY.md is denied, SOUL.md is read-only.
        final inHomeBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            personaId: 'architect',
            sessionId: 'sess_acl_home',
          ),
        );
        addTearDown(inHomeBootstrap.dispose);

        final ctx = SyscallContext(
          pid: 1,
          capHandle: inHomeBootstrap.capHandle,
          sessionId: inHomeBootstrap.sessionId,
        );

        final denyRead = await inHomeBootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{
              'path': '/workspace/profiles/reviewer/MEMORY.md',
            },
          ),
        );
        expect(denyRead.ok, isFalse);
        expect(denyRead.error!.code, equals(SyscallErrorCode.eacces));
        expect(denyRead.error!.reason, equals('PROTECTED_PERSONA_PATH'));

        final roWrite = await inHomeBootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_write_file',
            args: const <String, dynamic>{
              'path': '/workspace/SOUL.md',
              'content': 'tampered',
            },
          ),
        );
        expect(roWrite.ok, isFalse);
        expect(roWrite.error!.code, equals(SyscallErrorCode.eacces));
        expect(roWrite.error!.reason, equals('READ_ONLY_SUBPATH'));

        // 2. Working on external repo as architect -> audit logs go to botHome/.agent_os/logs/...
        final extBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: extRepo,
            agentHomeDir: botHome,
            personaId: 'architect',
            sessionId: 'sess_acl_ext',
          ),
        );
        addTearDown(extBootstrap.dispose);

        expect(
          p.normalize(extBootstrap.auditLogger.workspaceHostRoot).toLowerCase(),
          equals(p.normalize(botHome).toLowerCase()),
        );
        File(p.join(extRepo, 'hello.txt')).writeAsStringSync('hi\n');
        await extBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: extBootstrap.capHandle,
            sessionId: extBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{'path': '/workspace/hello.txt'},
          ),
        );
        await extBootstrap.auditLogger.flush();

        final logFile = File(extBootstrap.auditLogger.syscallsLogPath);
        expect(logFile.existsSync(), isTrue);
        final firstLine = const LineSplitter()
            .convert(logFile.readAsStringSync())
            .firstWhere((l) => l.trim().isNotEmpty);
        final decoded = jsonDecode(firstLine) as Map<String, dynamic>;
        expect(decoded['personaId'], equals('architect'));
        expect(
          p.normalize(decoded['targetWorkspaceDir'] as String).toLowerCase(),
          equals(p.normalize(extRepo).toLowerCase()),
        );
      },
    );

    test(
      '[D-3101] Mode C Task Phase denies representative persona MEMORY.md and journal '
      'with EACCES: PROTECTED_PERSONA_PATH while allowing /workspace/skills, own memory, Mode B, and Mode C external repo',
      () async {
        final botHome = p.join(tempRoot.path, 'd3101_bot_home');
        final extRepo = p.join(tempRoot.path, 'd3101_ext_repo');
        _initJjRepo(botHome);
        _initJjRepo(extRepo);

        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Root Soul\n');
        File(p.join(botHome, 'MEMORY.md'))
            .writeAsStringSync('# Representative Secret Memory\n');
        Directory(p.join(botHome, 'journal')).createSync(recursive: true);
        File(p.join(botHome, 'journal', '2026-12-27.md'))
            .writeAsStringSync('# Representative Journal\n');
        Directory(p.join(botHome, 'skills', 'root-skill'))
            .createSync(recursive: true);
        File(p.join(botHome, 'skills', 'root-skill', 'SKILL.md'))
            .writeAsStringSync(
          '---\nname: root-skill\ndescription: Root skill\n---\n# Root Skill\n',
        );

        final archDir = Directory(p.join(botHome, 'profiles', 'architect'))
          ..createSync(recursive: true);
        File(p.join(archDir.path, 'SOUL.md')).writeAsStringSync('# Architect\n');
        File(p.join(archDir.path, 'MEMORY.md'))
            .writeAsStringSync('# Architect Own Memory\n');

        File(p.join(extRepo, 'MEMORY.md'))
            .writeAsStringSync('# External Repo Project Memory\n');

        // 1. Mode C × Bot Home Task Phase
        final modeCRoots = ExecutionRootsResolver.resolve(
          cwd: botHome,
          agentHomeDir: botHome,
          personaId: 'architect',
        ).value!;
        final modeCPolicy = VfsAclPolicyBuilder.build(
          roots: modeCRoots,
          phase: SessionRunPhase.task,
        );
        expect(
          modeCPolicy.deniedSubpaths,
          containsAll(<String>['/workspace/MEMORY.md', '/workspace/journal']),
        );
        expect(
          modeCPolicy.deniedSubpaths,
          isNot(contains('/workspace/skills')),
        );

        final modeCBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            personaId: 'architect',
            sessionId: 'sess_d3101_mode_c',
          ),
        );
        addTearDown(modeCBootstrap.dispose);
        final modeCCtx = SyscallContext(
          pid: 1,
          capHandle: modeCBootstrap.capHandle,
          sessionId: modeCBootstrap.sessionId,
        );

        for (final protectedPath in const <String>[
          '/workspace/MEMORY.md',
          '/workspace/journal/2026-12-27.md',
        ]) {
          final readRes = await modeCBootstrap.syscallGate.invoke(
            modeCCtx,
            SyscallRequest(
              name: 'sys_read_lines',
              args: <String, dynamic>{'path': protectedPath},
            ),
          );
          expect(readRes.ok, isFalse, reason: 'read $protectedPath must fail');
          expect(readRes.error!.code, equals(SyscallErrorCode.eacces));
          expect(readRes.error!.reason, equals('PROTECTED_PERSONA_PATH'));

          final writeRes = await modeCBootstrap.syscallGate.invoke(
            modeCCtx,
            SyscallRequest(
              name: 'sys_write_file',
              args: <String, dynamic>{
                'path': protectedPath,
                'content': 'tampered\n',
              },
            ),
          );
          expect(writeRes.ok, isFalse, reason: 'write $protectedPath must fail');
          expect(writeRes.error!.code, equals(SyscallErrorCode.eacces));
          expect(writeRes.error!.reason, equals('PROTECTED_PERSONA_PATH'));
        }

        // Mode C can still read /workspace/skills and own profiles/architect/MEMORY.md.
        final readSkillRes = await modeCBootstrap.syscallGate.invoke(
          modeCCtx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{
              'path': '/workspace/skills/root-skill/SKILL.md',
            },
          ),
        );
        expect(readSkillRes.ok, isTrue, reason: '${readSkillRes.error}');

        final readOwnMemoryRes = await modeCBootstrap.syscallGate.invoke(
          modeCCtx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{
              'path': '/workspace/profiles/architect/MEMORY.md',
            },
          ),
        );
        expect(readOwnMemoryRes.ok, isTrue, reason: '${readOwnMemoryRes.error}');

        // 2. Mode B (default persona) × Bot Home Task Phase -> can read own /workspace/MEMORY.md and /workspace/journal.
        final modeBRoots = ExecutionRootsResolver.resolve(
          cwd: botHome,
          agentHomeDir: botHome,
        ).value!;
        final modeBPolicy = VfsAclPolicyBuilder.build(
          roots: modeBRoots,
          phase: SessionRunPhase.task,
        );
        expect(modeBPolicy.deniedSubpaths, isNot(contains('/workspace/MEMORY.md')));
        expect(modeBPolicy.deniedSubpaths, isNot(contains('/workspace/journal')));

        final modeBBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            sessionId: 'sess_d3101_mode_b',
          ),
        );
        addTearDown(modeBBootstrap.dispose);
        final modeBCtx = SyscallContext(
          pid: 1,
          capHandle: modeBBootstrap.capHandle,
          sessionId: modeBBootstrap.sessionId,
        );
        final modeBReadMem = await modeBBootstrap.syscallGate.invoke(
          modeBCtx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{'path': '/workspace/MEMORY.md'},
          ),
        );
        expect(modeBReadMem.ok, isTrue, reason: '${modeBReadMem.error}');
        final modeBReadJournal = await modeBBootstrap.syscallGate.invoke(
          modeBCtx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{
              'path': '/workspace/journal/2026-12-27.md',
            },
          ),
        );
        expect(modeBReadJournal.ok, isTrue, reason: '${modeBReadJournal.error}');

        // 3. Mode C × External repo (!isTargetDerivedFromAgentHome) -> /workspace/MEMORY.md is NOT denied.
        final extRoots = ExecutionRootsResolver.resolve(
          cwd: extRepo,
          agentHomeDir: botHome,
          personaId: 'architect',
        ).value!;
        final extPolicy = VfsAclPolicyBuilder.build(
          roots: extRoots,
          phase: SessionRunPhase.task,
        );
        expect(extPolicy.deniedSubpaths, isEmpty);

        final extBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: extRepo,
            agentHomeDir: botHome,
            personaId: 'architect',
            sessionId: 'sess_d3101_mode_c_ext',
          ),
        );
        addTearDown(extBootstrap.dispose);
        final extReadMem = await extBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: extBootstrap.capHandle,
            sessionId: extBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{'path': '/workspace/MEMORY.md'},
          ),
        );
        expect(extReadMem.ok, isTrue, reason: '${extReadMem.error}');
      },
    );
  });
}
