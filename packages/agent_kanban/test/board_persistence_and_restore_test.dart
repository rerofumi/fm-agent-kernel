import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCardStore, CardBudget, PendingInputPrompt;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCoordinator, BoardCoordinatorRegistry, BoardEvent, BoardExecutionRunner, CardBudget, CardImplementationTrackerHook, InMemoryBoardCardStore, PendingInputPrompt, StackedTaskManager, WorkspaceTaskLedger;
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

String _readJjChangeIdSync(String dirPath, {String rev = '@'}) {
  final res = Process.runSync(
    'jj',
    <String>[
      '--no-pager',
      'log',
      '--no-graph',
      '-r',
      rev,
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError('jj log failed in $dirPath: ${res.stderr}');
  }
  return (res.stdout as String).trim();
}

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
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
  File(p.join(dirPath, initialFile)).writeAsStringSync('# Initial\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(String botHomePath) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  final implDir = Directory(p.join(botHomePath, 'profiles', 'implementer'))
    ..createSync(recursive: true);
  File(p.join(implDir.path, 'SOUL.md'))
      .writeAsStringSync('# Soul\nImplementer persona.\n');
  _runJjSync(botHomePath, const <String>['commit', '-m', '[genesis:default] init']);
}

/// Advances the committed mainline (`@-`) with an isolated file commit and rebases
/// [targetChangeId] onto `@-`, altering its tree so its card workspace becomes stale.
void _advanceMainlineAndRebaseChangeSync(
  String repoDir, {
  required String targetChangeId,
  required String fileName,
  required String message,
}) {
  File(p.join(repoDir, fileName)).writeAsStringSync('$message\n');
  _runJjSync(repoDir, <String>['commit', '-m', message, fileName]);
  _runJjSync(repoDir, <String>['rebase', '-r', targetChangeId, '-d', '@-']);
}

Future<void> _safeDeleteDir(Directory dir) => safeDeleteDir(dir);

class _DeterministicLlmDriver implements LlmDriver {
  _DeterministicLlmDriver(this._responses);

  final List<LlmChatResponse> _responses;
  int _callIndex = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final idx =
        _callIndex < _responses.length ? _callIndex : _responses.length - 1;
    _callIndex += 1;
    final resp = _responses[idx];
    yield LlmDoneEvent(resp);
  }
}

void main() {
  group(
    'BoardCoordinator Persistence, Workspace Retention, Restore & VFS ACL ([D-904], [D-905], [D-908], REQ-01, REQ-03)',
    () {
      late Directory tempRoot;
      late String botHome;
      late String externalRepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp3_board_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        externalRepo = p.normalize(p.join(tempRoot.path, 'external_repo'));
        _initBotHome(botHome);
        _initJjRepo(externalRepo, initialFile: 'app.txt');
      });

      tearDown(() => _safeDeleteDir(tempRoot));

      test(
        'shares BoardCoordinator via registry, supports mixed Bot Home & external .jj cards without advancing main @, rejects non-jj/cross-repo, and preserves workspaces on dispose() and sweepIdleSessions()',
        () async {
          var now = DateTime.utc(2026, 11, 29, 12, 0, 0);
          final repoLockRegistry = JjRepositoryLockRegistry();
          final registry = BoardCoordinatorRegistry(
            repoLockRegistry: repoLockRegistry,
            clock: () => now,
          );

          final coordA = registry.getOrCreate(
            agentHomeDir: botHome,
            targetWorkspaceDir: botHome,
          );
          final coordB = registry.getOrCreate(
            agentHomeDir: botHome,
            targetWorkspaceDir: externalRepo,
          );
          expect(identical(coordA, coordB), isTrue);

          final botMainBefore = _readJjChangeIdSync(botHome);
          final extMainBefore = _readJjChangeIdSync(externalRepo);

          // Card 1 in Bot Home.
          final botCardRes = await coordA.createCard(
            cardId: 'card_bot',
            title: 'Bot home task',
            description: 'Work inside bot home',
            acceptanceCriteria: 'Done cleanly',
            assigneePersonaId: 'implementer',
            targetWorkspaceDir: botHome,
          );
          expect(botCardRes.ok, isTrue, reason: '${botCardRes.error}');
          final botCard = botCardRes.value!;

          // Card 2 in External .jj repo.
          final extCardRes = await coordA.createCard(
            cardId: 'card_ext',
            title: 'External repo task',
            description: 'Work inside external repo',
            acceptanceCriteria: 'External tests pass',
            assigneePersonaId: 'implementer',
            targetWorkspaceDir: externalRepo,
          );
          expect(extCardRes.ok, isTrue, reason: '${extCardRes.error}');
          final extCard = extCardRes.value!;

          // Main @ must NOT advance with empty commits in either repository.
          expect(_readJjChangeIdSync(botHome), equals(botMainBefore));
          expect(_readJjChangeIdSync(externalRepo), equals(extMainBefore));

          // Both card.md files live under botHome/board/cards/ (external repo stays clean).
          expect(
            File(p.join(botHome, 'board', 'cards', 'card_bot', 'card.md'))
                .existsSync(),
            isTrue,
          );
          expect(
            File(p.join(botHome, 'board', 'cards', 'card_ext', 'card.md'))
                .existsSync(),
            isTrue,
          );
          expect(
            Directory(p.join(externalRepo, 'board')).existsSync(),
            isFalse,
          );

          // Non-.jj target rejected with EINVAL: NOT_A_JJ_REPO.
          final plainDir = Directory(p.join(tempRoot.path, 'plain_dir'))
            ..createSync(recursive: true);
          final nonJjRes = await coordA.createCard(
            cardId: 'card_non_jj',
            title: 'Invalid repo',
            targetWorkspaceDir: plainDir.path,
          );
          expect(nonJjRes.ok, isFalse);
          expect(nonJjRes.error!.code, SyscallErrorCode.einval);
          expect(nonJjRes.error!.reason, 'NOT_A_JJ_REPO');

          // Cross-repo Stacked parent rejected with EINVAL: CROSS_REPO_STACK_NOT_ALLOWED.
          final crossRepoRes = await coordA.createCard(
            cardId: 'card_cross',
            title: 'Cross repo child',
            parentTaskId: 'card_bot',
            targetWorkspaceDir: externalRepo,
          );
          expect(crossRepoRes.ok, isFalse);
          expect(crossRepoRes.error!.code, SyscallErrorCode.einval);
          expect(crossRepoRes.error!.reason, 'CROSS_REPO_STACK_NOT_ALLOWED');

          // Open a session via ActorSessionManager sharing coordA.stackedTaskManager,
          // then advance clock past 30 min and sweepIdleSessions() + dispose coordinator.
          final providerQueue = ProviderExecutionQueue();
          final jobScheduler = BackgroundJobScheduler(
            providerQueue: providerQueue,
            repoLockRegistry: repoLockRegistry,
            clock: () => now,
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLockRegistry,
            jobScheduler: jobScheduler,
            clock: () => now,
          );
          final openRes = await actorManager.openOrRestoreSession(
            cwd: botCard.workspaceRoot,
            agentHomeDir: botHome,
            personaId: 'implementer',
            contextId: 'card:card_bot',
            customizeConfig: (base) =>
                KanbanSystemService.applyContributionToConfig(
              KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                repoLockRegistry: base.repoLockRegistry,
                providerExecutionQueue: base.providerExecutionQueue,
                clock: base.clock,
                hooks: base.hooks,
              ),
              boardCoordinatorProvider: () => coordA,
              stackedTaskManagerProvider: () => coordA.stackedTaskManager,
            ),
          );
          expect(openRes.ok, isTrue, reason: '${openRes.error}');

          now = now.add(const Duration(minutes: 35));
          final evicted = await actorManager.sweepIdleSessions();
          expect(evicted, contains(openRes.value!.session.sessionId));

          // Disposing StackedTaskManager & BoardCoordinator MUST NOT remove incomplete workspaces.
          await coordA.stackedTaskManager.dispose();
          await registry.disposeAll();
          await actorManager.dispose();
          await jobScheduler.dispose();

          expect(Directory(botCard.workspaceRoot).existsSync(), isTrue);
          expect(Directory(extCard.workspaceRoot).existsSync(), isTrue);

          final botWsList = await JjDriver.forWorkspace(botHome).listWorkspaces();
          expect(botWsList.ok, isTrue);
          expect(
            botWsList.value!.any((w) => w['name'] == botCard.workspaceName),
            isTrue,
          );
          final extWsList =
              await JjDriver.forWorkspace(externalRepo).listWorkspaces();
          expect(extWsList.ok, isTrue);
          expect(
            extWsList.value!.any((w) => w['name'] == extCard.workspaceName),
            isTrue,
          );
        },
      );

      test(
        'cascades Stacked Changes parent edits to child & grandchild in BFS order, detects conflicts, blocks deleting parents with TASK_HAS_DESCENDANTS, and reclaims leaf workspaces',
        () async {
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: externalRepo,
          );

          final pRes = await coord.createCard(
            cardId: 'card_p',
            title: 'Parent card',
            targetWorkspaceDir: externalRepo,
          );
          expect(pRes.ok, isTrue, reason: '${pRes.error}');
          final cRes = await coord.createCard(
            cardId: 'card_c',
            title: 'Child card',
            parentTaskId: 'card_p',
          );
          expect(cRes.ok, isTrue, reason: '${cRes.error}');
          final gRes = await coord.createCard(
            cardId: 'card_g',
            title: 'Grandchild card',
            parentTaskId: 'card_c',
          );
          expect(gRes.ok, isTrue, reason: '${gRes.error}');

          final parentCard = pRes.value!;
          final childCard = cRes.value!;
          final grandCard = gRes.value!;

          // Edit parent workspace and cascade to child -> grandchild.
          File(p.join(parentCard.workspaceRoot, 'shared.txt'))
              .writeAsStringSync('from parent v1\n');
          final syncRes = await coord.syncCardAndCascade('card_p');
          expect(syncRes.ok, isTrue, reason: '${syncRes.error}');
          expect(
            syncRes.value!.cascadedCards.map((c) => c.cardId).toList(),
            equals(<String>['card_c', 'card_g']),
          );
          expect(
            File(p.join(childCard.workspaceRoot, 'shared.txt'))
                .readAsStringSync(),
            equals('from parent v1\n'),
          );
          expect(
            File(p.join(grandCard.workspaceRoot, 'shared.txt'))
                .readAsStringSync(),
            equals('from parent v1\n'),
          );

          // Introduce conflicting edits in parent & child on `app.txt`.
          File(p.join(childCard.workspaceRoot, 'app.txt'))
              .writeAsStringSync('child line\n');
          await coord.syncCardAndCascade('card_c');
          File(p.join(parentCard.workspaceRoot, 'app.txt'))
              .writeAsStringSync('parent conflicting line\n');
          final conflictSync = await coord.syncCardAndCascade('card_p');
          expect(conflictSync.ok, isTrue, reason: '${conflictSync.error}');

          final updatedChild = coord.getCard('card_c')!;
          expect(updatedChild.hasConflicts, isTrue);
          expect(updatedChild.state, BoardCardState.conflict);
          expect(updatedChild.conflictedFiles, contains('/workspace/app.txt'));

          // Parent / intermediate cards with descendants cannot be deleted.
          final delParent = await coord.deleteCard('card_p');
          expect(delParent.ok, isFalse);
          expect(delParent.error!.code, SyscallErrorCode.econflict);
          expect(delParent.error!.reason, 'TASK_HAS_DESCENDANTS');

          final delChild = await coord.deleteCard('card_c');
          expect(delChild.ok, isFalse);
          expect(delChild.error!.code, SyscallErrorCode.econflict);
          expect(delChild.error!.reason, 'TASK_HAS_DESCENDANTS');

          // Leaf card deletion succeeds and reclaims workspace + card.md.
          final delLeaf = await coord.deleteCard('card_g', abandonChange: true);
          expect(delLeaf.ok, isTrue, reason: '${delLeaf.error}');
          expect(Directory(grandCard.workspaceRoot).existsSync(), isFalse);
          expect(
            File(p.join(botHome, 'board', 'cards', 'card_g', 'card.md'))
                .existsSync(),
            isFalse,
          );
          expect(coord.getCard('card_g'), isNull);

          await coord.dispose();
        },
      );

      test(
        'restoreAndReconcile demotes in_progress -> paused, preserves needs_input/review/conflict/pendingInput, quarantines corrupted files, reattaches deleted workspace dirs, and isolates missing repos',
        () async {
          final coord1 = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: externalRepo,
          );

          // 1. in_progress card (must demote to paused on restart).
          final runCard = (await coord1.createCard(
            cardId: 'card_running',
            title: 'Running card',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
          ))
              .value!;

          // 2. needs_input card with PendingInputPrompt (must preserve exact prompt).
          final needCard = (await coord1.createCard(
            cardId: 'card_needs_input',
            title: 'Needs input card',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
          ))
              .value!;
          final prompt = PendingInputPrompt(
            question: 'Which API version should be targeted?',
            options: const <String>['v1', 'v2'],
            contextSummary: 'Ambiguous endpoint spec',
            sessionKey: 'implementer::card:card_needs_input',
            escalationReason: PendingInputPrompt.reasonUserQuestion,
            requestedAtUtc: '2026-11-29T12:10:00.000Z',
          );
          final toNeedsInput = await coord1.transitionCard(
            cardId: needCard.cardId,
            toState: BoardCardState.needsInput,
            actorType: BoardActorType.system,
            pendingInput: prompt,
          );
          expect(toNeedsInput.ok, isTrue, reason: '${toNeedsInput.error}');

          // 3. review card (must stay review).
          final revCard = (await coord1.createCard(
            cardId: 'card_review',
            title: 'Review card',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
          ))
              .value!;
          await coord1.transitionCard(
            cardId: revCard.cardId,
            toState: BoardCardState.review,
            actorType: BoardActorType.system,
          );

          // 4. Externally deleted workspace directory whose change still exists (Case B: auto-reattach).
          final reattachCard = (await coord1.createCard(
            cardId: 'card_reattach',
            title: 'Reattach card',
            initialState: BoardCardState.paused,
          ))
              .value!;
          File(p.join(reattachCard.workspaceRoot, 'saved_work.txt'))
              .writeAsStringSync('important work preserved in jj store\n');
          await coord1.syncCardAndCascade('card_reattach');
          // Simulate external manual deletion of the workspace directory.
          await _safeDeleteDir(Directory(reattachCard.workspaceRoot));
          expect(Directory(reattachCard.workspaceRoot).existsSync(), isFalse);

          // 5. Card whose target repository no longer exists (Case C: blocked WORKSPACE_MISSING_ON_RESTORE).
          final missingRepoCard = BoardCard(
            cardId: 'card_missing',
            title: 'Missing repo card',
            state: BoardCardState.paused,
            targetWorkspaceDir: p.join(tempRoot.path, 'deleted_repo'),
            workspaceName: 'ws-card-card_missing',
            workspaceRoot: p.join(
              tempRoot.path,
              'deleted_repo',
              '.agent_os',
              'ws',
              'card_card_missing',
            ),
            workingChangeId: 'deadbeef1234',
            createdAtUtc: '2026-11-29T12:00:00.000Z',
          );
          await coord1.store.save(missingRepoCard);

          // 6. Corrupted card.md on disk (must quarantine without crashing or overwriting).
          final corruptDir = Directory(
            p.join(botHome, 'board', 'cards', 'card_corrupt'),
          )..createSync(recursive: true);
          const corruptRaw = '---\n: [invalid yaml\n---\nbody';
          final corruptFile = File(p.join(corruptDir.path, 'card.md'))
            ..writeAsStringSync(corruptRaw);

          await coord1.dispose();

          // Simulate daemon restart with a brand new BoardCoordinator.
          final coord2 = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: externalRepo,
          );
          final restored = await coord2.restoreAndReconcile();
          expect(restored.length, greaterThanOrEqualTo(6));

          // in_progress -> paused persisted on disk.
          final rRun = coord2.getCard(runCard.cardId)!;
          expect(rRun.state, BoardCardState.paused);
          final reloadedRunFromDisk = await coord2.store.load(runCard.cardId);
          expect(reloadedRunFromDisk.ok, isTrue);
          expect(reloadedRunFromDisk.value!.state, BoardCardState.paused);

          // needs_input + pendingInput preserved.
          final rNeed = coord2.getCard(needCard.cardId)!;
          expect(rNeed.state, BoardCardState.needsInput);
          expect(rNeed.pendingInput, isNotNull);
          expect(rNeed.pendingInput!.question, prompt.question);
          expect(rNeed.pendingInput!.options, equals(<String>['v1', 'v2']));
          expect(rNeed.pendingInput!.sessionKey, prompt.sessionKey);

          // review preserved.
          final rRev = coord2.getCard(revCard.cardId)!;
          expect(rRev.state, BoardCardState.review);

          // Case B: reattached workspace directory exists with preserved work!
          final rReattach = coord2.getCard(reattachCard.cardId)!;
          expect(rReattach.state, BoardCardState.paused);
          expect(Directory(rReattach.workspaceRoot).existsSync(), isTrue);
          expect(
            File(p.join(rReattach.workspaceRoot, 'saved_work.txt'))
                .readAsStringSync(),
            equals('important work preserved in jj store\n'),
          );

          // Case C: missing repo isolated as blocked without crash.
          final rMissing = coord2.getCard('card_missing')!;
          expect(rMissing.state, BoardCardState.blocked);
          expect(rMissing.diagnosticReason, 'WORKSPACE_MISSING_ON_RESTORE');

          // Corrupted card quarantined as failed and original file preserved untouched.
          final rCorrupt = coord2.getCard('card_corrupt')!;
          expect(rCorrupt.state, BoardCardState.failed);
          expect(rCorrupt.diagnosticReason, startsWith('CORRUPTED_CARD_FILE:'));
          expect(corruptFile.readAsStringSync(), equals(corruptRaw));

          await coord2.dispose();
        },
      );

      test(
        'Mode A StackedTaskManager <-> BoardCardStore bidirectional sync persists .json without polluting main VCS and restores after restart',
        () async {
          final coord1 = BoardCoordinator(
            defaultTargetWorkspaceDir: externalRepo,
          );
          expect(coord1.isBotMode, isFalse);

          final createRes = await coord1.stackedTaskManager.createTask(
            taskId: 'mode_a_01',
            title: 'Legacy stack card',
            description: 'Created via stack_create',
          );
          expect(createRes.ok, isTrue, reason: '${createRes.error}');

          final editRes = await coord1.stackedTaskManager.editTaskFile(
            taskId: 'mode_a_01',
            relativePath: 'mode_a_edit.txt',
            content: 'edited via stack_edit\n',
          );
          expect(editRes.ok, isTrue, reason: '${editRes.error}');

          final focusRes = await coord1.stackedTaskManager.focusTask(
            taskId: 'mode_a_01',
            state: 'review',
          );
          expect(focusRes.ok, isTrue, reason: '${focusRes.error}');

          // Verify .json exists under .agent_os/kanban/cards/ and main repo VCS is clean.
          final jsonFile = File(
            p.join(
              externalRepo,
              '.agent_os',
              'kanban',
              'cards',
              'mode_a_01.json',
            ),
          );
          expect(jsonFile.existsSync(), isTrue);

          final jjStatus = Process.runSync(
            'jj',
            const <String>['--no-pager', 'diff', '--summary'],
            workingDirectory: externalRepo,
            runInShell: false,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          );
          expect(jjStatus.exitCode, 0);
          expect((jjStatus.stdout as String).trim(), isEmpty);

          await coord1.dispose();

          // Restart Mode A coordinator and verify state == review & workspace edits persist.
          final coord2 = BoardCoordinator(
            defaultTargetWorkspaceDir: externalRepo,
          );
          await coord2.restoreAndReconcile();
          final restored = coord2.getCard('mode_a_01');
          expect(restored, isNotNull);
          expect(restored!.state, BoardCardState.review);
          expect(
            File(p.join(restored.workspaceRoot, 'mode_a_edit.txt'))
                .readAsStringSync(),
            equals('edited via stack_edit\n'),
          );

          await coord2.dispose();
        },
      );

      test(
        'VFS ACL [D-904] TA-P4-06: allows /workspace/board/cards/*/artifacts writes, rejects card.md & proposals writes and NTFS mklink /J junction writes with EACCES: READ_ONLY_SUBPATH',
        () async {
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
          );
          final cardRes = await coord.createCard(
            cardId: 'card_acl',
            title: 'ACL test card',
            targetWorkspaceDir: botHome,
          );
          expect(cardRes.ok, isTrue, reason: '${cardRes.error}');

          final cardMdPath =
              p.join(botHome, 'board', 'cards', 'card_acl', 'card.md');
          final originalCardMd = File(cardMdPath).readAsStringSync();

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              personaId: 'implementer',
            ),
          );

          // Verify reloadContext() preserves readOnlyExceptionSubpaths.
          final reloadRes = bootstrap.reloadContext();
          expect(reloadRes.ok, isTrue, reason: '${reloadRes.error}');
          expect(
            bootstrap.namespace.readOnlySubpaths,
            contains('/workspace/board'),
          );
          expect(
            bootstrap.namespace.readOnlyExceptionSubpaths,
            contains('/workspace/board/cards/*/artifacts'),
          );

          final ctx = SyscallContext(
            pid: 1,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );

          // 1. Writing inside /workspace/board/cards/card_acl/artifacts/out.txt MUST succeed.
          final artifactWrite = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_write_file',
              args: const <String, dynamic>{
                'path': '/workspace/board/cards/card_acl/artifacts/out.txt',
                'content': 'artifact report ok\n',
              },
            ),
          );
          expect(artifactWrite.ok, isTrue, reason: '${artifactWrite.error}');
          expect(
            File(
              p.join(
                botHome,
                'board',
                'cards',
                'card_acl',
                'artifacts',
                'out.txt',
              ),
            ).readAsStringSync(),
            equals('artifact report ok\n'),
          );

          // 2. Direct write to card.md MUST fail with EACCES: READ_ONLY_SUBPATH.
          final cardMdWrite = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_write_file',
              args: const <String, dynamic>{
                'path': '/workspace/board/cards/card_acl/card.md',
                'content': 'tampered state: done\n',
              },
            ),
          );
          expect(cardMdWrite.ok, isFalse);
          expect(cardMdWrite.error!.code, SyscallErrorCode.eacces);
          expect(cardMdWrite.error!.reason, 'READ_ONLY_SUBPATH');
          expect(File(cardMdPath).readAsStringSync(), equals(originalCardMd));

          // 3. Direct write to /workspace/board/proposals/x.json MUST fail with EACCES: READ_ONLY_SUBPATH.
          final proposalWrite = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_write_file',
              args: const <String, dynamic>{
                'path': '/workspace/board/proposals/x.json',
                'content': '{"status":"promoted"}\n',
              },
            ),
          );
          expect(proposalWrite.ok, isFalse);
          expect(proposalWrite.error!.code, SyscallErrorCode.eacces);
          expect(proposalWrite.error!.reason, 'READ_ONLY_SUBPATH');

          // 4. Windows NTFS directory junction (cmd /c mklink /J) from artifacts/junc -> card dir
          //    MUST NOT bypass READ_ONLY_SUBPATH when writing artifacts/junc/card.md (TA-P4-06).
          if (Platform.isWindows) {
            final junctionPath = p.join(
              botHome,
              'board',
              'cards',
              'card_acl',
              'artifacts',
              'junc',
            );
            final cardDirPath = p.join(botHome, 'board', 'cards', 'card_acl');
            final mklink = Process.runSync(
              'cmd',
              <String>['/c', 'mklink', '/J', junctionPath, cardDirPath],
              runInShell: false,
            );
            expect(
              mklink.exitCode,
              0,
              reason: 'mklink /J failed: ${mklink.stdout} ${mklink.stderr}',
            );
            try {
              final juncWrite = await bootstrap.syscallGate.invoke(
                ctx,
                SyscallRequest(
                  name: 'sys_write_file',
                  args: const <String, dynamic>{
                    'path':
                        '/workspace/board/cards/card_acl/artifacts/junc/card.md',
                    'content': 'tampered via ntfs junction\n',
                  },
                ),
              );
              expect(juncWrite.ok, isFalse);
              expect(juncWrite.error!.code, SyscallErrorCode.eacces);
              expect(juncWrite.error!.reason, 'READ_ONLY_SUBPATH');
              expect(File(cardMdPath).readAsStringSync(), equals(originalCardMd));
            } finally {
              // Remove junction directory entry without deleting target directory contents.
              Process.runSync(
                'cmd',
                <String>['/c', 'rmdir', junctionPath],
                runInShell: false,
              );
            }
          }

          await bootstrap.dispose();
          await coord.dispose();
        },
      );

      test(
        'BoardExecutionRunner [D-908] RV-001: catches uncachedPromptTokens overrun even on final StopReason.endTurn text step, transitions to needs_input(QUOTA_EXCEEDED), preserves workspace edits, and does not hold _cardMutex during runTurn',
        () async {
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: externalRepo,
          );
          final cardRes = await coord.createCard(
            cardId: 'card_budget',
            title: 'Budget overrun test',
            initialState: BoardCardState.inProgress,
            assigneePersonaId: 'implementer',
            budget: const CardBudget(maxUncachedPromptTokens: 1500),
          );
          expect(cardRes.ok, isTrue, reason: '${cardRes.error}');
          final card = cardRes.value!;

          // Step 1: write a file (prompt=1200, cached=400 -> uncached=800, total=1300).
          // Step 2: text-only final answer (canonicalCalls.isEmpty -> StopReason.endTurn)
          //         with prompt=1200, cached=400 -> +800 = 1600 >= 1500!
          final llm = _DeterministicLlmDriver(<LlmChatResponse>[
            LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'tc_1',
                  name: 'sys_write_file',
                  arguments: <String, dynamic>{
                    'path': '/workspace/preserved.txt',
                    'content': 'keep this edit on EDQUOT\n',
                  },
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 1200,
                completionTokens: 100,
                cachedTokens: 400,
                costMicroUsd: 500,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            ),
            LlmChatResponse(
              content: 'All done!',
              toolCalls: const <LlmToolCallSpec>[],
              usage: const LlmUsageTelemetry(
                promptTokens: 1200,
                completionTokens: 100,
                cachedTokens: 400,
                costMicroUsd: 500,
                durationMs: 1,
              ),
              finishReason: 'stop',
            ),
          ]);

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: card.workspaceRoot,
              agentHomeDir: botHome,
              personaId: 'implementer',
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: llm,
              },
              hooks: <SyscallHook>[
                CardImplementationTrackerHook(
                  coordinator: coord,
                  cardId: card.cardId,
                  personaId: 'implementer',
                  workspaceRoot: card.workspaceRoot,
                ),
              ],
            ),
          );

          final originalQuota = bootstrap.pcb.quota;
          var concurrentCardCreatedDuringTurn = false;

          final runRes = await BoardExecutionRunner.executeCardRun(
            coordinator: coord,
            cardId: card.cardId,
            pcb: bootstrap.pcb,
            sessionKey: 'implementer::card:${card.cardId}',
            runTurn: () async {
              // Prove _cardMutex is NOT held while runTurn executes ([D-901] §4.2):
              // creating another card concurrently must not deadlock!
              final other = await coord.createCard(
                cardId: 'card_concurrent',
                title: 'Created while card_budget runs',
                targetWorkspaceDir: externalRepo,
              );
              concurrentCardCreatedDuringTurn = other.ok;

              return bootstrap.leadAgent.runTurn(
                userInput: 'Implement preserved.txt and summarize.',
              );
            },
          );

          expect(concurrentCardCreatedDuringTurn, isTrue);
          expect(runRes.ok, isTrue, reason: '${runRes.error}');
          final outcome = runRes.value!;

          // Base quota must be restored on PCB after run.
          expect(
            bootstrap.pcb.quota.maxUncachedPromptTokens,
            equals(originalQuota.maxUncachedPromptTokens),
          );

          // Underlying turn ended with endTurn (final text step had no tool calls),
          // yet RV-001 post-run check caught uncachedPromptTokens 1600 >= 1500!
          expect(outcome.turnResult!.stopReason, StopReason.endTurn);
          expect(outcome.budgetExceeded, isTrue);
          expect(outcome.budgetError, isNotNull);
          expect(outcome.budgetError!.code, SyscallErrorCode.edquot);
          expect(outcome.budgetError!.reason, 'UNCACHED_TOKEN_QUOTA_EXCEEDED');

          // Exact usage deltas persisted onto CardBudget; implementer recorded too!
          expect(outcome.deltaTotalTokens, equals(2600));
          expect(outcome.deltaUncachedPromptTokens, equals(1600));
          expect(outcome.deltaCostMicroUsd, equals(1000));
          expect(outcome.card.state, BoardCardState.needsInput);
          expect(
            outcome.card.pendingInput?.escalationReason,
            PendingInputPrompt.reasonQuotaExceeded,
          );
          expect(
            outcome.card.implementedByPersonaIds,
            contains('implementer'),
          );
          expect(outcome.card.budget.consumedUncachedPromptTokens, equals(1600));

          // Workspace edits from Step 1 MUST remain completely intact (never rolled back).
          expect(
            File(p.join(card.workspaceRoot, 'preserved.txt')).readAsStringSync(),
            equals('keep this edit on EDQUOT\n'),
          );

          // Reload from disk and verify persistence matches.
          final diskCard = await coord.store.load(card.cardId);
          expect(diskCard.ok, isTrue);
          expect(diskCard.value!.state, BoardCardState.needsInput);
          expect(diskCard.value!.budget.consumedUncachedPromptTokens, 1600);
          expect(
            diskCard.value!.implementedByPersonaIds,
            contains('implementer'),
          );

          await bootstrap.dispose();
          await coord.dispose();
        },
      );

      test(
        'WP7-MF-01 & WP7-MF-02: card:* session binds isolated jjWorkspaceName/jjContext without splitting jj new, and stale card workspace recovers on restart Resume sys_write_file',
        () async {
          final repoLockRegistry = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          final jobScheduler = BackgroundJobScheduler(
            providerQueue: providerQueue,
            repoLockRegistry: repoLockRegistry,
          );

          // Instance #1: card_ni stops with needs_input before any file write.
          final llm1 = _DeterministicLlmDriver(<LlmChatResponse>[
            LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'call_ni_1',
                  name: 'sys_request_input',
                  arguments: const <String, dynamic>{
                    'question': 'Choose target env?',
                    'options': <String>['staging', 'prod'],
                    'contextSummary': 'Need env before writing config',
                  },
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 80,
                completionTokens: 20,
                costMicroUsd: 10,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            ),
          ]);

          late BoardCoordinator coord1;
          final actorManager1 = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLockRegistry,
            jobScheduler: jobScheduler,
            defaultCustomizeConfig: (base) =>
                KanbanSystemService.applyContributionToConfig(
              KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                repoLockRegistry: base.repoLockRegistry,
                providerExecutionQueue: base.providerExecutionQueue,
                clock: base.clock,
                hooks: base.hooks,
                jjWorkspaceName: base.jjWorkspaceName,
                jjWorkspaceRoot: base.jjWorkspaceRoot,
                initialJjTxContext: base.initialJjTxContext,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: llm1,
                },
              ),
              boardCoordinatorProvider: () => coord1,
              stackedTaskManagerProvider: () => coord1.stackedTaskManager,
            ),
          );

          coord1 = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLockRegistry,
            actorSessionManager: actorManager1,
            jobScheduler: jobScheduler,
          );

          // Seed an initial card and snapshot main `@` before creating `card_ni`
          // (under [D-1804], new root cards branch from committed mainline `@-`).
          final seedRes = await coord1.createCard(
            cardId: 'card_seed',
            title: 'Seed card making main @ non-empty',
            assigneePersonaId: 'implementer',
            targetWorkspaceDir: botHome,
          );
          expect(seedRes.ok, isTrue, reason: '${seedRes.error}');
          _runJjSync(botHome, const <String>['status']);

          final createNiRes = await coord1.createCard(
            cardId: 'card_ni',
            title: 'Needs input stale recovery card',
            description: 'Ask env then write deployed_env.txt on resume',
            acceptanceCriteria: 'deployed_env.txt created on original workingChangeId',
            assigneePersonaId: 'implementer',
            targetWorkspaceDir: botHome,
            autoStart: true,
          );
          expect(createNiRes.ok, isTrue, reason: '${createNiRes.error}');
          final origCard = createNiRes.value!;
          final origChangeId = origCard.workingChangeId;

          await coord1.waitForIdle(timeout: const Duration(seconds: 15));
          final pausedCard = coord1.getCard('card_ni')!;
          expect(pausedCard.state, BoardCardState.needsInput);
          expect(pausedCard.workingChangeId, equals(origChangeId));
          expect(
            _readJjChangeIdSync(origCard.workspaceRoot),
            equals(origChangeId),
          );

          // Verify persisted session snapshot recorded isolated card workspace binding.
          final snapStore = SessionSnapshotStore(stateRootDir: botHome);
          final snapRes = await snapStore.loadBySessionKey(
            SessionKey(personaId: 'implementer', contextId: 'card:card_ni'),
          );
          expect(snapRes.ok, isTrue, reason: '${snapRes.error}');
          expect(
            snapRes.value!.header.workspaceBinding.jjWorkspaceName,
            equals(origCard.workspaceName),
          );
          expect(
            snapRes.value!.header.jjTxContext.workingChangeId,
            equals(origChangeId),
          );

          // Create a sibling card in the same Bot Home, snapshot main `@`, then advance
          // committed mainline `@-` and rebase `card_ni` onto `@-` so its tree changes
          // and `ws-card-card_ni` becomes genuinely stale (`working copy is stale`).
          final siblingRes = await coord1.createCard(
            cardId: 'card_sibling',
            title: 'Sibling card triggering main @ snapshot',
            assigneePersonaId: 'implementer',
            targetWorkspaceDir: botHome,
          );
          expect(siblingRes.ok, isTrue, reason: '${siblingRes.error}');
          _runJjSync(botHome, const <String>['status']);
          _advanceMainlineAndRebaseChangeSync(
            botHome,
            targetChangeId: origChangeId,
            fileName: 'mainline_advance_1.txt',
            message: 'mainline advance before restore',
          );

          final preRestoreStaleProbe = Process.runSync(
            'jj',
            const <String>['--no-pager', 'status'],
            workingDirectory: origCard.workspaceRoot,
            runInShell: false,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          );
          expect(preRestoreStaleProbe.exitCode, isNot(0));
          expect(
            (preRestoreStaleProbe.stderr as String).toLowerCase(),
            contains('working copy is stale'),
          );

          // Simulate daemon restart by disposing Instance #1 and creating fresh Instance #2.
          await actorManager1.dispose();
          await coord1.dispose();

          final llm2 = _DeterministicLlmDriver(<LlmChatResponse>[
            LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'call_write_resume',
                  name: 'sys_write_file',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/deployed_env.txt',
                    'content': 'staging\n',
                    'createOnly': true,
                  },
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 90,
                completionTokens: 25,
                costMicroUsd: 12,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            ),
            LlmChatResponse(
              content: 'Wrote deployed_env.txt after resume.',
              toolCalls: const <LlmToolCallSpec>[],
              usage: const LlmUsageTelemetry(
                promptTokens: 95,
                completionTokens: 20,
                costMicroUsd: 12,
                durationMs: 1,
              ),
              finishReason: 'stop',
            ),
          ]);

          late BoardCoordinator coord2;
          final actorManager2 = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLockRegistry,
            jobScheduler: jobScheduler,
            defaultCustomizeConfig: (base) =>
                KanbanSystemService.applyContributionToConfig(
              KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                repoLockRegistry: base.repoLockRegistry,
                providerExecutionQueue: base.providerExecutionQueue,
                clock: base.clock,
                hooks: base.hooks,
                jjWorkspaceName: base.jjWorkspaceName,
                jjWorkspaceRoot: base.jjWorkspaceRoot,
                initialJjTxContext: base.initialJjTxContext,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: llm2,
                },
              ),
              boardCoordinatorProvider: () => coord2,
              stackedTaskManagerProvider: () => coord2.stackedTaskManager,
            ),
          );

          coord2 = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLockRegistry,
            actorSessionManager: actorManager2,
            jobScheduler: jobScheduler,
          );

          await coord2.restoreAndReconcile();
          expect(coord2.getCard('card_ni')?.state, BoardCardState.needsInput);

          // Confirm restoreAndReconcile() already healed the stale working copy.
          final postRestoreProbe = Process.runSync(
            'jj',
            const <String>['--no-pager', 'status'],
            workingDirectory: origCard.workspaceRoot,
            runInShell: false,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          );
          expect(
            postRestoreProbe.exitCode,
            0,
            reason:
                'restoreAndReconcile must heal stale card workspace: ${postRestoreProbe.stderr}',
          );

          // Make it stale AGAIN after restart (create a sibling card, then advance
          // committed mainline `@-` and rebase `card_ni` onto `@-` before Resume).
          final sibling2Res = await coord2.createCard(
            cardId: 'card_sibling_after_restart',
            title: 'Post-restart sibling making card_ni stale again',
            assigneePersonaId: 'implementer',
            targetWorkspaceDir: botHome,
          );
          expect(sibling2Res.ok, isTrue, reason: '${sibling2Res.error}');
          _runJjSync(botHome, const <String>['status']);
          _advanceMainlineAndRebaseChangeSync(
            botHome,
            targetChangeId: origChangeId,
            fileName: 'mainline_advance_2.txt',
            message: 'mainline advance before resume',
          );

          final preResumeStaleProbe = Process.runSync(
            'jj',
            const <String>['--no-pager', 'status'],
            workingDirectory: origCard.workspaceRoot,
            runInShell: false,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          );
          expect(preResumeStaleProbe.exitCode, isNot(0));
          expect(
            (preResumeStaleProbe.stderr as String).toLowerCase(),
            contains('working copy is stale'),
          );

          // Answer & resume across restart; stale workspace must recover cleanly and
          // write directly onto the original `workingChangeId` without splitting `jj new`.
          final ansRes = await coord2.answerCardInput(
            cardId: 'card_ni',
            answerText: 'staging',
            selectedOption: 'staging',
            wait: true,
          );
          expect(ansRes.ok, isTrue, reason: '${ansRes.error}');
          final resumedCard = ansRes.value!;
          expect(resumedCard.state, BoardCardState.review);
          expect(resumedCard.workingChangeId, equals(origChangeId));
          expect(
            _readJjChangeIdSync(resumedCard.workspaceRoot),
            equals(origChangeId),
            reason:
                'Card workspace @ must match card.workingChangeId without extra jj new',
          );
          expect(
            File(p.join(resumedCard.workspaceRoot, 'deployed_env.txt'))
                .readAsStringSync(),
            equals('staging\n'),
          );

          final restoredSession = actorManager2.getActiveByKey(
            SessionKey(personaId: 'implementer', contextId: 'card:card_ni'),
            stateRootDir: botHome,
          );
          expect(restoredSession, isNotNull);
          expect(restoredSession!.bootstrap.pcb.hasIsolatedJjWorkspace, isTrue);
          expect(
            restoredSession.bootstrap.pcb.jjWorkspaceName,
            equals(resumedCard.workspaceName),
          );

          final diffRes = await JjDriver.forWorkspace(
            botHome,
            lockRegistry: repoLockRegistry,
          ).diff(rev: origChangeId, forceIgnoreWorkingCopy: true);
          expect(diffRes.ok, isTrue, reason: '${diffRes.error}');
          expect(diffRes.value!['diff'], contains('deployed_env.txt'));
          expect(diffRes.value!['diff'], contains('staging'));

          await actorManager2.dispose();
          await coord2.dispose();
          await jobScheduler.dispose();
        },
      );
    },
  );

  group(
    '[D-1323] Single SSOT WorkspaceTaskLedger, Forward-Locked HostFs Auto Cascade & Partial Failure Invalidation',
    () {
      late Directory tempRoot;
      late String repoDir;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp10_ledger_');
        repoDir = p.join(tempRoot.path, 'repo');
        _initJjRepo(repoDir);
      });

      tearDown(() => _safeDeleteDir(tempRoot));

      test(
        'HostFsDriver sys_write_file on parent card auto-cascades to stacked descendants via Level 1 -> Level 2 forward lock and persists latest commits',
        () async {
          final repoLockRegistry = JjRepositoryLockRegistry();
          final coord = BoardCoordinator(
            defaultTargetWorkspaceDir: repoDir,
            repoLockRegistry: repoLockRegistry,
          );
          addTearDown(coord.dispose);

          final parent = (await coord.createCard(
            cardId: 'stack_p',
            title: 'Parent card',
            targetWorkspaceDir: repoDir,
          ))
              .value!;
          final child = (await coord.createCard(
            cardId: 'stack_c',
            title: 'Child card',
            parentTaskId: parent.cardId,
            targetWorkspaceDir: repoDir,
          ))
              .value!;
          final grand = (await coord.createCard(
            cardId: 'stack_g',
            title: 'Grandchild card',
            parentTaskId: child.cardId,
            targetWorkspaceDir: repoDir,
          ))
              .value!;

          final origChildCommit = child.commitId;
          final origGrandCommit = grand.commitId;

          // Wire KernelBootstrap with boardCoordinator so HostFsDriver uses
          // WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb (Level 1 -> Level 2).
          final boot = KernelBootstrap.create(
            KanbanSystemService.applyContributionToConfig(
              KernelBootstrapConfig(
                workspaceHostRoot: parent.workspaceRoot,
                jjWorkspaceName: parent.workspaceName,
                jjWorkspaceRoot: parent.workspaceRoot,
                initialJjTxContext: JjTxContext(
                  state: TxState.active,
                  baseOpId: parent.lastSyncedOpId,
                  parentChangeId: parent.baseChangeId,
                  workingChangeId: parent.workingChangeId,
                  currentOpId: parent.lastSyncedOpId,
                  anchorWorkingChangeId: parent.workingChangeId,
                ),
                repoLockRegistry: repoLockRegistry,
                enableStage3Team: true,
              ),
              boardCoordinatorProvider: () => coord,
              stackedTaskManagerProvider: () => coord.stackedTaskManager,
            ),
          );
          addTearDown(boot.dispose);

          final writeRes = await boot.syscallGate.invoke(
            SyscallContext(
              pid: boot.pcb.pid,
              capHandle: boot.capHandle,
              sessionId: boot.sessionId,
            ),
            SyscallRequest(
              name: 'sys_write_file',
              args: const <String, dynamic>{
                'path': '/workspace/from_parent.txt',
                'content': 'auto cascaded via forward lock\n',
              },
            ),
          );
          expect(writeRes.ok, isTrue, reason: '${writeRes.error}');

          // Descendant workspaces on disk received parent's write automatically!
          expect(
            File(p.join(child.workspaceRoot, 'from_parent.txt'))
                .readAsStringSync(),
            equals('auto cascaded via forward lock\n'),
          );
          expect(
            File(p.join(grand.workspaceRoot, 'from_parent.txt'))
                .readAsStringSync(),
            equals('auto cascaded via forward lock\n'),
          );

          // Single SSOT ledger and persisted Mode A JSON both reflect refreshed commitIds.
          final updatedChild = coord.getCard('stack_c')!;
          final updatedGrand = coord.getCard('stack_g')!;
          expect(updatedChild.commitId, isNot(equals(origChildCommit)));
          expect(updatedGrand.commitId, isNot(equals(origGrandCommit)));
          expect(updatedChild.hasConflicts, isFalse);
          expect(updatedGrand.hasConflicts, isFalse);

          final persistedChild = (await coord.store.load('stack_c')).value!;
          expect(persistedChild.commitId, equals(updatedChild.commitId));
          expect(
            coord.stackedTaskManager.getTask('stack_c')!.commitId,
            equals(updatedChild.commitId),
          );
        },
      );

      test(
        'partial cascade command failure preserves committed parent/upper descendants and marks failed + downstream descendants with diagnosticReason',
        () async {
          final coord = BoardCoordinator(
            defaultTargetWorkspaceDir: repoDir,
          );
          addTearDown(coord.dispose);

          final cardA = (await coord.createCard(
            cardId: 'node_a',
            title: 'Root A',
            targetWorkspaceDir: repoDir,
          ))
              .value!;
          final cardB = (await coord.createCard(
            cardId: 'node_b',
            title: 'Child B',
            parentTaskId: cardA.cardId,
            targetWorkspaceDir: repoDir,
          ))
              .value!;
          final cardD = (await coord.createCard(
            cardId: 'node_d',
            title: 'Broken Grandchild D',
            parentTaskId: cardB.cardId,
            targetWorkspaceDir: repoDir,
          ))
              .value!;
          final cardE = (await coord.createCard(
            cardId: 'node_e',
            title: 'Downstream Great-Grandchild E',
            parentTaskId: cardD.cardId,
            targetWorkspaceDir: repoDir,
          ))
              .value!;

          final prevCommitA = cardA.commitId;
          final prevCommitB = cardB.commitId;

          // Corrupt D's working copy directory so `jj workspace update-stale` fails on D.
          await _safeDeleteDir(Directory(cardD.workspaceRoot));
          expect(Directory(cardD.workspaceRoot).existsSync(), isFalse);

          // Edit A and trigger cascade.
          File(p.join(cardA.workspaceRoot, 'a_edit.txt'))
              .writeAsStringSync('parent change before D fails\n');
          final cascadeRes = await coord.syncCardAndCascade(cardA.cardId);
          expect(cascadeRes.ok, isFalse);
          expect(
            cascadeRes.error!.details?['failedTaskId'],
            equals('node_d'),
          );
          expect(
            cascadeRes.error!.details?['succeededCascadedTaskIds'],
            equals(<String>['node_b']),
          );
          expect(
            cascadeRes.error!.details?['invalidatedTaskIds'],
            equals(<String>['node_d', cardE.cardId]),
          );

          // Parent A and upper descendant B keep their persisted latest commits.
          final savedA = (await coord.store.load('node_a')).value!;
          final savedB = (await coord.store.load('node_b')).value!;
          expect(savedA.commitId, isNot(equals(prevCommitA)));
          expect(savedB.commitId, isNot(equals(prevCommitB)));
          expect(savedA.diagnosticReason, isNull);
          expect(savedB.diagnosticReason, isNull);
          expect(
            File(p.join(cardB.workspaceRoot, 'a_edit.txt')).readAsStringSync(),
            equals('parent change before D fails\n'),
          );

          // Failed D and downstream E are persisted with diagnosticReason so stale commits are never treated as fresh.
          final savedD = (await coord.store.load('node_d')).value!;
          final savedE = (await coord.store.load('node_e')).value!;
          expect(
            savedD.diagnosticReason,
            startsWith('CASCADE_SYNC_FAILED:'),
          );
          expect(
            savedE.diagnosticReason,
            startsWith('CASCADE_ANCESTOR_SYNC_FAILED: node_d:'),
          );
        },
      );

      test(
        'createCard/createTask performs compensation workspace rollback and emits zero events when store persistence fails',
        () async {
          final failingStore = _FailingBoardCardStore(
            targetWorkspaceDir: repoDir,
          );
          final emittedEvents = <BoardEvent>[];
          final coord = BoardCoordinator(
            defaultTargetWorkspaceDir: repoDir,
            store: failingStore,
          );
          final sub = coord.events.listen(emittedEvents.add);
          addTearDown(() async {
            await sub.cancel();
            await coord.dispose();
          });

          final createRes = await coord.createCard(
            cardId: 'card_fail_save',
            title: 'Should roll back workspace',
            targetWorkspaceDir: repoDir,
          );
          expect(createRes.ok, isFalse);
          expect(createRes.error!.reason, equals('CARD_WRITE_FAILED'));
          expect(coord.getCard('card_fail_save'), isNull);
          expect(coord.stackedTaskManager.getTask('card_fail_save'), isNull);
          expect(emittedEvents, isEmpty);

          final expectedWsRoot = JjWorkspaceOps.cardWorkspaceRoot(
            repoDir,
            'card_fail_save',
          );
          expect(Directory(expectedWsRoot).existsSync(), isFalse);
        },
      );

      test(
        'BoardCoordinatorRegistry.scopeKey isolates Mode A and Mode B/C coordinators for the same directory path',
        () async {
          final botHome = p.join(repoDir, 'bot_home_scope');
          final externalRepo = p.join(repoDir, 'ext_repo_scope');
          final registry = BoardCoordinatorRegistry(
            repoLockRegistry: JjRepositoryLockRegistry(),
          );
          addTearDown(() async {
            await registry.disposeAll();
          });

          final modeAKey = BoardCoordinatorRegistry.scopeKey(
            agentHomeDir: null,
            targetWorkspaceDir: botHome,
          );
          final botKey = BoardCoordinatorRegistry.scopeKey(
            agentHomeDir: botHome,
            targetWorkspaceDir: externalRepo,
          );
          expect(modeAKey, isNot(equals(botKey)));

          // Opening botHome in Mode A first must not poison subsequent Mode B/C lookups.
          final modeACoord = registry.getOrCreate(
            agentHomeDir: null,
            targetWorkspaceDir: botHome,
          );
          expect(modeACoord.isBotMode, isFalse);
          expect(modeACoord.agentHomeDir, isNull);

          final botCoord = registry.getOrCreate(
            agentHomeDir: botHome,
            targetWorkspaceDir: externalRepo,
          );
          expect(identical(modeACoord, botCoord), isFalse);
          expect(botCoord.isBotMode, isTrue);
          expect(botCoord.agentHomeDir, equals(p.normalize(p.absolute(botHome))));

          expect(
            identical(
              registry.getExisting(
                agentHomeDir: null,
                targetWorkspaceDir: botHome,
              ),
              modeACoord,
            ),
            isTrue,
          );
          expect(
            identical(
              registry.getExisting(
                agentHomeDir: botHome,
                targetWorkspaceDir: externalRepo,
              ),
              botCoord,
            ),
            isTrue,
          );
        },
      );
    },
  );
}

class _FailingBoardCardStore extends InMemoryBoardCardStore {
  _FailingBoardCardStore({super.targetWorkspaceDir});

  @override
  Future<SyscallResult<BoardCard>> save(BoardCard card) async {
    return SyscallResult<BoardCard>.failure(
      SyscallError(
        code: SyscallErrorCode.eio,
        reason: 'CARD_WRITE_FAILED',
        message: 'Injected persistence failure for "${card.cardId}".',
        recoverable: true,
      ),
    );
  }
}
