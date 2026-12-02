import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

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

void _initJjRepo(String dirPath, {String initialFile = 'main.txt'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 SoD'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'sod@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('line 1\nline 2\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(String botHomePath) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  for (final id in const <String>['implementer', 'reviewer', 'coder_b']) {
    final dir = Directory(p.join(botHomePath, 'profiles', id))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$id\n');
  }
  _runJjSync(botHomePath, const <String>['commit', '-m', '[genesis:default] init']);
}

Future<void> _safeDeleteDir(Directory dir) => safeDeleteDir(dir);

class _FixedUsageLlmDriver implements LlmDriver {
  _FixedUsageLlmDriver(this._responses);

  final List<LlmChatResponse> _responses;
  int _idx = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final i = _idx < _responses.length ? _idx : _responses.length - 1;
    _idx += 1;
    final resp = _responses[i];
    yield LlmDoneEvent(resp);
  }
}

void main() {
  group(
    'Segregation of Duties, Automatic Implementer Tracking & Rework Escalation ([D-906], [D-907], REQ-02, REQ-03)',
    () {
      late Directory tempRoot;
      late String botHome;
      late String targetRepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp3_sod_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        targetRepo = p.normalize(p.join(tempRoot.path, 'target_repo'));
        _initBotHome(botHome);
        _initJjRepo(targetRepo, initialFile: 'main.txt');
      });

      tearDown(() => _safeDeleteDir(tempRoot));

      test(
        'automatically records implementedByPersonaIds across all 5 edit pathways (sys_write_file, sys_edit_block, mutating sys_exec, integrate_worker, Bot stack_edit) while NOT recording read-only ops, artifact writes, or human edits',
        () async {
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
          );

          // Card 1: sys_write_file, sys_edit_block, read-only ops, artifacts write.
          final card1 = (await coord.createCard(
            cardId: 'card_paths',
            title: 'Track all 5 edit pathways',
            initialState: BoardCardState.inProgress,
            targetWorkspaceDir: botHome,
          ))
              .value!;

          // Pathway 0 (Non-recording): read-only sys_read_lines and artifacts/ write by `reviewer`.
          final reviewerBoot = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: card1.workspaceRoot,
              agentHomeDir: botHome,
              personaId: 'reviewer',
              hooks: <SyscallHook>[
                CardImplementationTrackerHook(
                  coordinator: coord,
                  cardId: card1.cardId,
                  personaId: 'reviewer',
                  workspaceRoot: card1.workspaceRoot,
                ),
              ],
            ),
          );
          final revCtx = SyscallContext(
            pid: 1,
            capHandle: reviewerBoot.capHandle,
            sessionId: reviewerBoot.sessionId,
          );
          final readRes = await reviewerBoot.syscallGate.invoke(
            revCtx,
            SyscallRequest(
              name: 'sys_read_lines',
              args: const <String, dynamic>{
                'path': '/workspace/WORKSPACE.md',
                'startLine': 1,
                'endLine': 5,
              },
            ),
          );
          expect(readRes.ok, isTrue, reason: '${readRes.error}');

          // Writing to /workspace/board/cards/card_paths/artifacts/notes.md must NOT record reviewer.
          final artRes = await reviewerBoot.syscallGate.invoke(
            revCtx,
            SyscallRequest(
              name: 'sys_write_file',
              args: const <String, dynamic>{
                'path': '/workspace/board/cards/card_paths/artifacts/notes.md',
                'content': 'review notes\n',
              },
            ),
          );
          expect(artRes.ok, isTrue, reason: '${artRes.error}');

          // Read-only sys_exec on a fresh session must NOT record reviewer!
          final roExecRes = await reviewerBoot.syscallGate.invoke(
            revCtx,
            SyscallRequest(
              name: 'sys_exec',
              args: const <String, dynamic>{
                'command': 'cmd',
                'args': <String>['/c', 'echo', 'readonly check'],
              },
            ),
          );
          expect(roExecRes.ok, isTrue, reason: '${roExecRes.error}');
          expect(
            coord.getCard(card1.cardId)!.implementedByPersonaIds,
            isEmpty,
            reason:
                'Read-only sys_read_lines, artifacts/ write, and read-only sys_exec must NOT record reviewer',
          );
          await reviewerBoot.dispose();

          // Pathway 1: sys_write_file by `implementer` records `implementer`.
          final card2 = (await coord.createCard(
            cardId: 'card_write',
            title: 'Pathway 1 write',
            initialState: BoardCardState.inProgress,
            targetWorkspaceDir: targetRepo,
          ))
              .value!;
          final bootWrite = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: card2.workspaceRoot,
              agentHomeDir: botHome,
              personaId: 'implementer',
              hooks: <SyscallHook>[
                CardImplementationTrackerHook(
                  coordinator: coord,
                  cardId: card2.cardId,
                  personaId: 'implementer',
                  workspaceRoot: card2.workspaceRoot,
                ),
              ],
            ),
          );
          final wCtx = SyscallContext(
            pid: 1,
            capHandle: bootWrite.capHandle,
            sessionId: bootWrite.sessionId,
          );
          final writeRes = await bootWrite.syscallGate.invoke(
            wCtx,
            SyscallRequest(
              name: 'sys_write_file',
              args: const <String, dynamic>{
                'path': '/workspace/feature.txt',
                'content': 'alpha\nbeta\n',
              },
            ),
          );
          expect(writeRes.ok, isTrue, reason: '${writeRes.error}');
          expect(
            coord.getCard('card_write')!.implementedByPersonaIds,
            equals(<String>['implementer']),
          );
          // Persisted to disk card.md!
          final loadedWrite = await coord.store.load('card_write');
          expect(
            loadedWrite.value!.implementedByPersonaIds,
            equals(<String>['implementer']),
          );
          await bootWrite.dispose();

          // Pathway 2: sys_edit_block by `coder_b` appends `coder_b`.
          final bootEdit = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: card2.workspaceRoot,
              agentHomeDir: botHome,
              personaId: 'coder_b',
              hooks: <SyscallHook>[
                CardImplementationTrackerHook(
                  coordinator: coord,
                  cardId: card2.cardId,
                  personaId: 'coder_b',
                  workspaceRoot: card2.workspaceRoot,
                ),
              ],
            ),
          );
          final eCtx = SyscallContext(
            pid: 1,
            capHandle: bootEdit.capHandle,
            sessionId: bootEdit.sessionId,
          );
          final writeSha = writeRes.value!['newSha256'] as String;
          final editRes = await bootEdit.syscallGate.invoke(
            eCtx,
            SyscallRequest(
              name: 'sys_edit_block',
              args: <String, dynamic>{
                'path': '/workspace/feature.txt',
                'expectedSha256': writeSha,
                'oldBlock': 'beta',
                'newBlock': 'beta_edited',
              },
            ),
          );
          expect(editRes.ok, isTrue, reason: '${editRes.error}');
          expect(
            coord.getCard('card_write')!.implementedByPersonaIds,
            equals(<String>['implementer', 'coder_b']),
          );
          await bootEdit.dispose();

          // Pathway 3: Mutating sys_exec (changes commitId + workspace file) records `implementer`.
          final cardExec = (await coord.createCard(
            cardId: 'card_exec',
            title: 'Pathway 3 mutating sys_exec',
            initialState: BoardCardState.inProgress,
            targetWorkspaceDir: targetRepo,
          ))
              .value!;
          final bootExec = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cardExec.workspaceRoot,
              agentHomeDir: botHome,
              personaId: 'implementer',
              hooks: <SyscallHook>[
                CardImplementationTrackerHook(
                  coordinator: coord,
                  cardId: cardExec.cardId,
                  personaId: 'implementer',
                  workspaceRoot: cardExec.workspaceRoot,
                ),
              ],
            ),
          );
          final execCtx = SyscallContext(
            pid: 1,
            capHandle: bootExec.capHandle,
            sessionId: bootExec.sessionId,
          );
          final mutExecRes = await bootExec.syscallGate.invoke(
            execCtx,
            SyscallRequest(
              name: 'sys_exec',
              args: const <String, dynamic>{
                'command': 'cmd',
                'args': <String>['/c', 'echo mutated > exec_out.txt'],
              },
            ),
          );
          expect(mutExecRes.ok, isTrue, reason: '${mutExecRes.error}');
          expect(
            coord.getCard('card_exec')!.implementedByPersonaIds,
            equals(<String>['implementer']),
          );
          await bootExec.dispose();

          // Pathway 4: integrate_worker (`sys_task_stack(action: 'integrate_worker')` & `sys_jj_integrate`).
          final cardIntegrate = (await coord.createCard(
            cardId: 'card_integrate',
            title: 'Pathway 4 integrate_worker',
            initialState: BoardCardState.inProgress,
            targetWorkspaceDir: targetRepo,
          ))
              .value!;
          final targetDriver = coord.jjDriverForCard(cardIntegrate)!;
          final workerWs = (await targetDriver.allocateWorkerWorkspace(
            pid: 99,
            baseChangeId: cardIntegrate.workingChangeId,
            description: 'worker edit for integration',
          ))
              .value!;
          File(p.join(workerWs.workspaceRoot, 'worker_file.txt'))
              .writeAsStringSync('from worker\n');
          final cleanup = await targetDriver.cleanupWorkerWorkspace(
            workspaceName: workerWs.workspaceName,
            workspaceRoot: workerWs.workspaceRoot,
            workingChangeId: workerWs.workingChangeId,
            baseChangeId: workerWs.baseChangeId,
            abandonChange: false,
          );
          expect(cleanup.finalChangeId, isNotNull);

          final bootInt = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cardIntegrate.workspaceRoot,
              agentHomeDir: botHome,
              personaId: 'implementer',
              stackedTaskManager: coord.stackedTaskManager,
              hooks: <SyscallHook>[
                CardImplementationTrackerHook(
                  coordinator: coord,
                  cardId: cardIntegrate.cardId,
                  personaId: 'implementer',
                  workspaceRoot: cardIntegrate.workspaceRoot,
                ),
              ],
            ),
          );
          final intCtx = SyscallContext(
            pid: 1,
            capHandle: bootInt.capHandle,
            sessionId: bootInt.sessionId,
          );
          final intRes = await bootInt.syscallGate.invoke(
            intCtx,
            SyscallRequest(
              name: 'sys_task_stack',
              args: <String, dynamic>{
                'action': 'integrate_worker',
                'taskId': cardIntegrate.cardId,
                'workerChangeIds': <String>[cleanup.finalChangeId!],
              },
            ),
          );
          expect(intRes.ok, isTrue, reason: '${intRes.error}');
          expect(
            coord.getCard('card_integrate')!.implementedByPersonaIds,
            equals(<String>['implementer']),
          );

          // Also verify hook handles sys_jj_integrate and ignores non-mutating sys_kill ([D-1315]).
          final cardJjInt = (await coord.createCard(
            cardId: 'card_jj_int',
            title: 'Pathway 4b sys_jj_integrate',
            initialState: BoardCardState.inProgress,
            targetWorkspaceDir: targetRepo,
          ))
              .value!;
          final hookJjInt = CardImplementationTrackerHook(
            coordinator: coord,
            cardId: cardJjInt.cardId,
            personaId: 'coder_b',
          );
          await hookJjInt.afterSyscall(
            SyscallHookContext(
              pid: 1,
              ring: ProtectionRing.ring2,
              sessionId: 's_kill',
              syscallName: 'sys_kill',
              args: const <String, dynamic>{'pid': 2, 'signal': 'SIGSTOP'},
              jjContext: JjTxContext(),
            ),
            const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'signal': 'SIGSTOP'},
            ),
          );
          expect(
            coord.getCard('card_jj_int')!.implementedByPersonaIds,
            isEmpty,
            reason: 'Non-mutating sys_kill must not record an implementer',
          );
          await hookJjInt.afterSyscall(
            SyscallHookContext(
              pid: 1,
              ring: ProtectionRing.ring2,
              sessionId: 's_jj_int',
              syscallName: 'sys_jj_integrate',
              args: const <String, dynamic>{'rev': 'abc123'},
              jjContext: JjTxContext(),
            ),
            const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'integrated': true},
            ),
          );
          expect(
            coord.getCard('card_jj_int')!.implementedByPersonaIds,
            equals(<String>['coder_b']),
          );
          await bootInt.dispose();

          // Pathway 5: Bot-context stack_edit records Bot personaId; human stack_edit does NOT record 'human'.
          final cardStackEdit = (await coord.createCard(
            cardId: 'card_stack_edit',
            title: 'Pathway 5 stack_edit',
            initialState: BoardCardState.inProgress,
            targetWorkspaceDir: targetRepo,
          ))
              .value!;
          // Human edit via StackedTaskManager (actorPersonaId: null) -> NOT recorded.
          final humanEdit = await coord.stackedTaskManager.editTaskFile(
            taskId: cardStackEdit.cardId,
            relativePath: 'human_file.txt',
            content: 'human edit\n',
          );
          expect(humanEdit.ok, isTrue, reason: '${humanEdit.error}');
          expect(
            coord.getCard(cardStackEdit.cardId)!.implementedByPersonaIds,
            isEmpty,
          );

          // Bot-context stack_edit -> records `default`!
          final botEdit = await coord.stackedTaskManager.editTaskFile(
            taskId: cardStackEdit.cardId,
            relativePath: 'bot_file.txt',
            content: 'bot stack edit\n',
            actorPersonaId: 'default',
          );
          expect(botEdit.ok, isTrue, reason: '${botEdit.error}');
          expect(
            coord.getCard(cardStackEdit.cardId)!.implementedByPersonaIds,
            equals(<String>['default']),
          );

          await coord.dispose();
        },
      );

      test(
        'blocks self-approval by implementer AND self-implementing default with EPERM: SEGREGATION_OF_DUTIES_VIOLATION leaving card.md untouched and 0 callbacks; allows independent reviewer, non-implementing default, and human',
        () async {
          var committedCallbackCount = 0;
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            onTransitionCommitted: (_) async {
              committedCallbackCount += 1;
            },
          );

          // 1. Card implemented by `implementer`.
          final card1 = (await coord.createCard(
            cardId: 'card_sod_1',
            title: 'Implementer card',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
          ))
              .value!;
          await coord.recordImplementer(card1.cardId, 'implementer');
          await coord.transitionCard(
            cardId: card1.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          committedCallbackCount = 0;

          final card1MdFile =
              File(p.join(botHome, 'board', 'cards', 'card_sod_1', 'card.md'));
          final beforeCardMdBytes = card1MdFile.readAsStringSync();

          // Self-approval attempt by `implementer` -> EPERM: SEGREGATION_OF_DUTIES_VIOLATION.
          final selfApprove = await coord.transitionCard(
            cardId: card1.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
            comment: 'Looks good to me!',
          );
          expect(selfApprove.ok, isFalse);
          expect(selfApprove.error!.code, SyscallErrorCode.eperm);
          expect(selfApprove.error!.reason, 'SEGREGATION_OF_DUTIES_VIOLATION');
          expect(selfApprove.error!.recoverable, isFalse);

          // Strict zero-side-effect guarantee: card.md unchanged, state still review, 0 callbacks.
          expect(coord.getCard(card1.cardId)!.state, BoardCardState.review);
          expect(card1MdFile.readAsStringSync(), equals(beforeCardMdBytes));
          expect(committedCallbackCount, equals(0));

          // Independent `reviewer` approval -> SUCCEEDS.
          final revApprove = await coord.transitionCard(
            cardId: card1.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'Verified all tests.',
          );
          expect(revApprove.ok, isTrue, reason: '${revApprove.error}');
          expect(coord.getCard(card1.cardId)!.state, BoardCardState.done);
          expect(committedCallbackCount, equals(1));

          // 2. Card implemented directly by root `default` -> `default` CANNOT self-approve!
          final card2 = (await coord.createCard(
            cardId: 'card_sod_2',
            title: 'Default self-edited card',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'default',
          ))
              .value!;
          await coord.recordImplementer(card2.cardId, 'default');
          await coord.transitionCard(
            cardId: card2.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          committedCallbackCount = 0;

          final defaultSelfApprove = await coord.transitionCard(
            cardId: card2.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'default',
          );
          expect(defaultSelfApprove.ok, isFalse);
          expect(defaultSelfApprove.error!.code, SyscallErrorCode.eperm);
          expect(
            defaultSelfApprove.error!.reason,
            'SEGREGATION_OF_DUTIES_VIOLATION',
          );
          expect(coord.getCard(card2.cardId)!.state, BoardCardState.review);
          expect(committedCallbackCount, equals(0));

          // Human approval of card2 -> SUCCEEDS.
          final humanApprove = await coord.transitionCard(
            cardId: card2.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
            comment: 'Human approved.',
          );
          expect(humanApprove.ok, isTrue, reason: '${humanApprove.error}');
          expect(coord.getCard(card2.cardId)!.state, BoardCardState.done);

          // 3. Card implemented by `implementer` ONLY -> non-implementing root `default` CAN approve.
          final card3 = (await coord.createCard(
            cardId: 'card_sod_3',
            title: 'Sub-bot card approved by non-implementing default',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
          ))
              .value!;
          await coord.recordImplementer(card3.cardId, 'implementer');
          await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          final defaultApprove = await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'default',
            comment: 'Non-implementing root approves.',
          );
          expect(defaultApprove.ok, isTrue, reason: '${defaultApprove.error}');
          expect(coord.getCard(card3.cardId)!.state, BoardCardState.done);

          await coord.dispose();
        },
      );

      test(
        'enforces maxReworks = 3, maxReworks = 0, and maxReplans = 2 escalation boundaries and rejects invalid transitions (ENOENT, ECONFLICT, EINVAL)',
        () async {
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
          );

          // 1. maxReworks = 3 boundary: 1st & 2nd -> in_progress, 3rd -> needs_input(MAX_REWORKS_EXCEEDED).
          final card3 = (await coord.createCard(
            cardId: 'card_rework_3',
            title: 'Rework 3 boundary',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            maxReworks: 3,
          ))
              .value!;

          // Empty rework comment rejected with EINVAL: EMPTY_REWORK_COMMENT.
          await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          final emptyComment = await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: '   ',
          );
          expect(emptyComment.ok, isFalse);
          expect(emptyComment.error!.code, SyscallErrorCode.einval);
          expect(emptyComment.error!.reason, 'EMPTY_REWORK_COMMENT');

          // Rework #1 -> in_progress (reworkCount = 1).
          final rw1 = await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'Fix edge case 1',
          );
          expect(rw1.ok, isTrue, reason: '${rw1.error}');
          expect(rw1.value!.toState, BoardCardState.inProgress);
          expect(rw1.value!.card.reworkCount, 1);
          expect(rw1.value!.wasEscalatedToNeedsInput, isFalse);

          // Rework #2 -> in_progress (reworkCount = 2).
          await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          final rw2 = await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'Fix edge case 2',
          );
          expect(rw2.ok, isTrue, reason: '${rw2.error}');
          expect(rw2.value!.toState, BoardCardState.inProgress);
          expect(rw2.value!.card.reworkCount, 2);
          expect(rw2.value!.wasEscalatedToNeedsInput, isFalse);

          // Rework #3 -> automatic escalation to needs_input (MAX_REWORKS_EXCEEDED)!
          await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          final rw3 = await coord.transitionCard(
            cardId: card3.cardId,
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'Still broken on attempt 3',
          );
          expect(rw3.ok, isTrue, reason: '${rw3.error}');
          expect(rw3.value!.toState, BoardCardState.needsInput);
          expect(rw3.value!.card.state, BoardCardState.needsInput);
          expect(rw3.value!.card.reworkCount, 3);
          expect(rw3.value!.wasEscalatedToNeedsInput, isTrue);
          expect(
            rw3.value!.card.pendingInput?.escalationReason,
            PendingInputPrompt.reasonMaxReworksExceeded,
          );

          // 2. maxReworks = 0 boundary: immediate needs_input on 1st rework.
          final card0 = (await coord.createCard(
            cardId: 'card_rework_0',
            title: 'Rework 0 boundary',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
            maxReworks: 0,
          ))
              .value!;
          await coord.transitionCard(
            cardId: card0.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          final rw0 = await coord.transitionCard(
            cardId: card0.cardId,
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'Immediate escalation expected',
          );
          expect(rw0.ok, isTrue, reason: '${rw0.error}');
          expect(rw0.value!.toState, BoardCardState.needsInput);
          expect(rw0.value!.card.reworkCount, 1);
          expect(
            rw0.value!.card.pendingInput?.escalationReason,
            PendingInputPrompt.reasonMaxReworksExceeded,
          );

          // 3. maxReplans = 2 boundary: 1st -> blocked, 2nd -> needs_input(MAX_REPLANS_EXCEEDED).
          final cardReplan = (await coord.createCard(
            cardId: 'card_replan',
            title: 'Replan boundary',
            initialState: BoardCardState.inProgress,
            maxReplans: 2,
          ))
              .value!;
          final rp1 = await coord.transitionCard(
            cardId: cardReplan.cardId,
            toState: BoardCardState.blocked,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
            comment: 'Need API change 1',
            isReplanBlocker: true,
          );
          expect(rp1.ok, isTrue, reason: '${rp1.error}');
          expect(rp1.value!.toState, BoardCardState.blocked);
          expect(rp1.value!.card.replanCount, 1);

          await coord.transitionCard(
            cardId: cardReplan.cardId,
            toState: BoardCardState.ready,
            actorType: BoardActorType.human,
          );
          await coord.transitionCard(
            cardId: cardReplan.cardId,
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.system,
          );
          final rp2 = await coord.transitionCard(
            cardId: cardReplan.cardId,
            toState: BoardCardState.blocked,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
            comment: 'Need API change 2',
            isReplanBlocker: true,
          );
          expect(rp2.ok, isTrue, reason: '${rp2.error}');
          expect(rp2.value!.toState, BoardCardState.needsInput);
          expect(rp2.value!.card.replanCount, 2);
          expect(
            rp2.value!.card.pendingInput?.escalationReason,
            PendingInputPrompt.reasonMaxReplansExceeded,
          );

          // 4. Negative / invalid transition guards.
          final missing = await coord.transitionCard(
            cardId: 'non_existent',
            toState: BoardCardState.done,
          );
          expect(missing.ok, isFalse);
          expect(missing.error!.code, SyscallErrorCode.enoent);
          expect(missing.error!.reason, 'CARD_NOT_FOUND');

          final backlogCard = (await coord.createCard(
            cardId: 'card_backlog',
            title: 'Backlog card',
            initialState: BoardCardState.backlog,
          ))
              .value!;
          final shortcut = await coord.transitionCard(
            cardId: backlogCard.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
          );
          expect(shortcut.ok, isFalse);
          expect(shortcut.error!.code, SyscallErrorCode.econflict);
          expect(shortcut.error!.reason, 'INVALID_BOARD_TRANSITION');

          // Live conflict detection blocks review -> done with ECONFLICT: CARD_HAS_CONFLICTS.
          final pCard = (await coord.createCard(
            cardId: 'card_conf_p',
            title: 'Conflict parent',
          ))
              .value!;
          final cCard = (await coord.createCard(
            cardId: 'card_conf_c',
            title: 'Conflict child',
            parentTaskId: pCard.cardId,
            initialState: BoardCardState.inProgress,
          ))
              .value!;
          await coord.transitionCard(
            cardId: cCard.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );
          File(p.join(cCard.workspaceRoot, 'main.txt'))
              .writeAsStringSync('child edit\n');
          await coord.syncCardAndCascade(cCard.cardId);
          File(p.join(pCard.workspaceRoot, 'main.txt'))
              .writeAsStringSync('parent conflicting edit\n');
          await coord.syncCardAndCascade(pCard.cardId);

          // Even if someone forces state back to review in memory, live conflict check rejects done!
          final conflictDone = await coord.transitionCard(
            cardId: cCard.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
          );
          expect(conflictDone.ok, isFalse);
          expect(conflictDone.error!.code, SyscallErrorCode.econflict);
          // Either INVALID_BOARD_TRANSITION (since state became conflict) or CARD_HAS_CONFLICTS.
          expect(
            const <String>{
              'CARD_HAS_CONFLICTS',
              'INVALID_BOARD_TRANSITION',
            },
            contains(conflictDone.error!.reason),
          );

          // Explicitly test CARD_HAS_CONFLICTS directly on a review card with hasConflicts=true.
          final conflictReview = BoardStateMachine.evaluateTransition(
            card: coord.getCard(cCard.cardId)!.copyWith(
                  state: BoardCardState.review,
                  hasConflicts: true,
                  conflictedFiles: const <String>['/workspace/main.txt'],
                ),
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
          );
          expect(conflictReview.ok, isFalse);
          expect(conflictReview.error!.code, SyscallErrorCode.econflict);
          expect(conflictReview.error!.reason, 'CARD_HAS_CONFLICTS');

          await coord.dispose();
        },
      );

      test(
        'IsolateWorkerHost [D-907] enforces maxUncachedPromptTokens in _checkPostUsageQuota and suppresses Supervisor retry on UNCACHED_TOKEN_QUOTA_EXCEEDED',
        () async {
          // Child step 1 returns promptTokens=1000, cachedTokens=100 -> 900 uncached >= 500 limit,
          // along with a tool call that MUST be aborted before execution!
          var toolCallExecuted = false;
          final llm = _FixedUsageLlmDriver(<LlmChatResponse>[
            LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'tc_child_1',
                  name: 'sys_read_lines',
                  arguments: <String, dynamic>{
                    'path': '/workspace/main.txt',
                    'startLine': 1,
                    'endLine': 2,
                  },
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 1000,
                completionTokens: 50,
                cachedTokens: 100,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            ),
          ]);

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: targetRepo,
              enableStage2Multiprocess: true,
              quota: const ResourceQuota(
                maxChildProcesses: 4,
                maxSyscallCountPerTurn: 64,
                maxTotalTokens: 10000,
                maxUncachedPromptTokens: 600,
              ),
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: llm,
              },
              childWorkerBackend: const GreenTaskChildWorkerBackend(),
              hooks: <SyscallHook>[
                _ReadLinesSpyHook(() => toolCallExecuted = true),
              ],
            ),
          );

          final ctx = SyscallContext(
            pid: 1,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );

          final spawnRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_spawn',
              args: const <String, dynamic>{
                'profile': 'explorer',
                'taskPrompt': 'Read main.txt',
                'maxTotalTokens': 5000,
                'supervision': <String, dynamic>{
                  'restart': 'on_failure',
                  'maxRetries': 2,
                },
              },
            ),
          );
          expect(spawnRes.ok, isTrue, reason: '${spawnRes.error}');
          final childPid = spawnRes.value!['childPid'] as int;

          final waitRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_wait',
              args: <String, dynamic>{
                'pids': <int>[childPid],
                'timeoutMs': 15000,
              },
            ),
          );
          expect(waitRes.ok, isTrue, reason: '${waitRes.error}');
          final children = (waitRes.value!['children'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          expect(children, hasLength(1));
          final childExit = children.first;
          expect(childExit['ok'], isFalse);
          expect(childExit['reason'], 'UNCACHED_TOKEN_QUOTA_EXCEEDED');
          expect(childExit['errorCode'], 'EDQUOT');
          // Must NOT have executed the aborted tool call after post-usage quota check!
          expect(toolCallExecuted, isFalse);
          // Must NOT have retried despite maxRetries: 2 (UNCACHED_TOKEN_QUOTA_EXCEEDED is non-retryable)!
          final attempts = childExit['attempts'] as List<dynamic>;
          expect(attempts, hasLength(1));
          // Parent quotaUsage received exact settled uncachedPromptTokensUsed (900) and 0 donatedOut!
          expect(bootstrap.pcb.quotaUsage.uncachedPromptTokensUsed, equals(900));
          expect(bootstrap.pcb.quotaUsage.donatedUncachedPromptTokensOut, 0);

          await bootstrap.dispose();
        },
      );
    },
  );
}

class _ReadLinesSpyHook extends BaseSyscallHook {
  _ReadLinesSpyHook(this._onRead);

  final void Function() _onRead;

  @override
  String get name => 'read_lines_spy';

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (context.syscallName == 'sys_read_lines') {
      _onRead();
    }
  }
}
