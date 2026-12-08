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

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP2 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp2@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('# Initial\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(String botHomePath) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nLead\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead Bot"\nicon: "preset:lead"\n',
  );

  for (final name in <String>['architect', 'implementer', 'reviewer']) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

ProcessControlBlock _makePcb({
  ProtectionRing ring = ProtectionRing.ring2,
  Set<CapRight>? rights,
}) {
  final cspace = CapabilityTable()
    ..grant(
      CapabilityEntry(
        handle: const CapHandle('cap_workspace_rw'),
        resourceScope: '/workspace',
        rights: rights ??
            const <CapRight>{
              CapRight.read,
              CapRight.writeCow,
              CapRight.vcsRead,
              CapRight.vcsTx,
              CapRight.llmInfer,
              CapRight.memManage,
            },
      ),
    );
  return ProcessControlBlock(
    pid: ring == ProtectionRing.ring3 ? 2 : 1,
    name: ring == ProtectionRing.ring3 ? 'worker' : 'lead',
    ring: ring,
    cspace: cspace,
    quota: const ResourceQuota(),
    namespace: VfsNamespace(workspaceHostRoot: Directory.systemTemp.path),
    memory: VirtualContextMemory(
      sessionId: 'sess_test',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'test',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
}

SyscallExecutionContext _makeExec({
  required String name,
  required Map<String, dynamic> args,
  ProcessControlBlock? pcb,
}) {
  final targetPcb = pcb ?? _makePcb();
  return SyscallExecutionContext(
    pcb: targetPcb,
    context: SyscallContext(
      pid: targetPcb.pid,
      capHandle: const CapHandle('cap_workspace_rw'),
      sessionId: 'sess_test',
    ),
    syscallName: name,
    args: args,
    syscallSeq: 1,
  );
}

/// Fault-injecting wrapper over [BoardCardStore] to verify `batchCreateCards` compensation rollback.
class _FailingOnNthSaveBoardCardStore implements BoardCardStore {
  _FailingOnNthSaveBoardCardStore(this._delegate, {required this.failOnCall});

  final BoardCardStore _delegate;
  final int failOnCall;
  int _saveCalls = 0;

  @override
  String? get agentHomeDir => _delegate.agentHomeDir;

  @override
  String? get targetWorkspaceDir => _delegate.targetWorkspaceDir;

  @override
  SecretRedactor get redactor => _delegate.redactor;

  @override
  bool get isBotMode => _delegate.isBotMode;

  @override
  String get cardsRootDir => _delegate.cardsRootDir;

  @override
  String cardFilePath(String cardId) => _delegate.cardFilePath(cardId);

  @override
  String? cardArtifactsDirPath(String cardId) =>
      _delegate.cardArtifactsDirPath(cardId);

  @override
  Future<SyscallResult<BoardCard>> save(BoardCard card) async {
    _saveCalls += 1;
    if (_saveCalls == failOnCall) {
      return const SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INJECTED_SAVE_FAILURE',
          message: 'Simulated disk I/O failure during batch save.',
          recoverable: true,
        ),
      );
    }
    return _delegate.save(card);
  }

  @override
  Future<SyscallResult<BoardCard>> load(String cardId) =>
      _delegate.load(cardId);

  @override
  Future<List<BoardCard>> loadAll({
    void Function(String filePath, String error)? onCorruptedFile,
  }) =>
      _delegate.loadAll(onCorruptedFile: onCorruptedFile);

  @override
  Future<SyscallResult<bool>> delete(String cardId) => _delegate.delete(cardId);
}

/// Controllable [RetrospectiveJobExecutor] for testing lock-free `inspectGrowthStatus`
/// and `GrowthEvent` extensions ([D-1410]).
class _ControllableRetroExecutor implements RetrospectiveJobExecutor {
  _ControllableRetroExecutor({
    this.startedCompleter,
    this.gateCompleter,
    required this.resultBuilder,
  });

  final Completer<String>? startedCompleter;
  final Completer<void>? gateCompleter;
  final RetrospectiveRunResult Function(BackgroundJobRecord job) resultBuilder;

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    if (startedCompleter != null && !startedCompleter!.isCompleted) {
      startedCompleter!.complete(job.jobId);
    }
    if (gateCompleter != null) {
      await gateCompleter!.future;
    }
    return resultBuilder(job);
  }
}

void main() {
  group('WP-2 [D-1402]/[D-1408]/[D-1409] WorkspaceTaskLedger & BoardCoordinator', () {
    late Directory tempRoot;
    late String botHome;
    late String repoA;
    late String repoB;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_ledger_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoA = p.join(tempRoot.path, 'repo_a');
      repoB = p.join(tempRoot.path, 'repo_b');
      _initBotHome(botHome);
      _initJjRepo(repoA);
      _initJjRepo(repoB);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('updateCard enforces governance immutability, SoD, cumulative budget, and active retarget guard', () async {
      var activeProbeIds = <String>{};
      final coordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        resolvePubOffline: false,
      );
      addTearDown(coordinator.dispose);
      coordinator.ledger.isCardActiveProbe = (id) => activeProbeIds.contains(id);

      final c1 = (await coordinator.createCard(
        title: 'Initial Card',
        description: 'Desc',
        acceptanceCriteria: 'AC',
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        budget: const CardBudget(maxTotalTokens: 10000),
      ))
          .value!;
      expect(c1.sortOrder, 10);

      // Record implementer and some cumulative budget usage.
      await coordinator.recordImplementer(c1.cardId, 'implementer');
      await coordinator.settleCardBudgetRun(
        cardId: c1.cardId,
        deltaTotalTokens: 1200,
        deltaUncachedPromptTokens: 400,
        deltaCostMicroUsd: 250,
      );

      // 1. Reject implementedByPersonaIds tampering.
      final tamperRes = await coordinator.updateCard(
        cardId: c1.cardId,
        title: 'Tampered',
        rawPatchForGuardCheck: <String, dynamic>{
          'implementedByPersonaIds': <String>[],
        },
      );
      expect(tamperRes.ok, isFalse);
      expect(tamperRes.error!.code, SyscallErrorCode.einval);
      expect(tamperRes.error!.reason, 'IMMUTABLE_GOVERNANCE_FIELD');
      expect(coordinator.getCard(c1.cardId)!.title, 'Initial Card');

      // 2. Reject reviewer == assignee.
      final sameRes = await coordinator.updateCard(
        cardId: c1.cardId,
        reviewerPersonaId: 'implementer',
      );
      expect(sameRes.ok, isFalse);
      expect(sameRes.error!.reason, 'REVIEWER_SAME_AS_ASSIGNEE');

      // 3. Reject reviewer already in implementedByPersonaIds even when assignee changes.
      final alreadyImplRes = await coordinator.updateCard(
        cardId: c1.cardId,
        assigneePersonaId: 'architect',
        reviewerPersonaId: 'implementer',
      );
      expect(alreadyImplRes.ok, isFalse);
      expect(alreadyImplRes.error!.reason, 'REVIEWER_ALREADY_IMPLEMENTER');

      // 4. Budget ceiling update preserves cumulative consumed counters.
      final budgetUpd = await coordinator.updateCard(
        cardId: c1.cardId,
        title: 'Updated Title',
        budgetLimits: const CardBudget(
          maxTotalTokens: 50000,
          maxCostMicroUsd: 9000,
          consumedTotalTokens: 0, // Must be ignored!
        ),
      );
      expect(budgetUpd.ok, isTrue);
      expect(budgetUpd.value!.title, 'Updated Title');
      expect(budgetUpd.value!.budget.maxTotalTokens, 50000);
      expect(budgetUpd.value!.budget.consumedTotalTokens, 1200);
      expect(budgetUpd.value!.budget.consumedUncachedPromptTokens, 400);
      expect(budgetUpd.value!.budget.consumedCostMicroUsd, 250);

      // 5. Active card (via isCardActiveProbe) rejects targetWorkspaceDir / parentTaskId retarget
      //    while still allowing metadata edits.
      activeProbeIds = <String>{c1.cardId};
      final activeRetarget = await coordinator.updateCard(
        cardId: c1.cardId,
        targetWorkspaceDir: repoB,
      );
      expect(activeRetarget.ok, isFalse);
      expect(activeRetarget.error!.code, SyscallErrorCode.econflict);
      expect(activeRetarget.error!.reason, 'CANNOT_RETARGET_ACTIVE_CARD');

      final activeMetaEdit = await coordinator.updateCard(
        cardId: c1.cardId,
        acceptanceCriteria: 'Updated AC while running',
      );
      expect(activeMetaEdit.ok, isTrue);
      expect(activeMetaEdit.value!.acceptanceCriteria, 'Updated AC while running');

      // 6. Inactive empty card can retarget to repoB; dirty workspace is protected.
      activeProbeIds = <String>{};
      final retargetOk = await coordinator.updateCard(
        cardId: c1.cardId,
        targetWorkspaceDir: repoB,
      );
      expect(retargetOk.ok, isTrue);
      expect(
        HostPathUtils.pathsEqual(
          retargetOk.value!.targetWorkspaceDir,
          repoB,
          makeAbsolute: true,
        ),
        isTrue,
      );

      // Dirty the new workspace and verify retargeting back to repoA is rejected.
      File(p.join(retargetOk.value!.workspaceRoot, 'dirty.txt'))
          .writeAsStringSync('dirty change\n');
      final dirtyRetarget = await coordinator.updateCard(
        cardId: c1.cardId,
        targetWorkspaceDir: repoA,
      );
      expect(dirtyRetarget.ok, isFalse);
      expect(dirtyRetarget.error!.code, SyscallErrorCode.econflict);
      expect(dirtyRetarget.error!.reason, 'WORKSPACE_HAS_CHANGES');
    });

    test('reorderCards persists normalized sortOrder, emits cardsReordered, and dispatchNextReadyCard picks top priority', () async {
      final events = <BoardEvent>[];
      final coordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        resolvePubOffline: false,
      );
      addTearDown(coordinator.dispose);
      final sub = coordinator.events.listen(events.add);
      addTearDown(sub.cancel);

      final c1 = (await coordinator.createCard(
        title: 'Card 1',
        initialState: BoardCardState.ready,
        assigneePersonaId: 'implementer',
      ))
          .value!;
      final c2 = (await coordinator.createCard(
        title: 'Card 2',
        initialState: BoardCardState.ready,
        assigneePersonaId: 'implementer',
      ))
          .value!;
      final c3 = (await coordinator.createCard(
        title: 'Card 3',
        initialState: BoardCardState.ready,
        assigneePersonaId: 'implementer',
        position: 'top',
      ))
          .value!;
      expect(c3.sortOrder, lessThan(c1.sortOrder));

      // Duplicate ID rejection.
      final dupRes = await coordinator.reorderCards(
        orderedCardIds: <String>[c1.cardId, c1.cardId],
      );
      expect(dupRes.ok, isFalse);
      expect(dupRes.error!.reason, 'DUPLICATE_CARD_ID_IN_ORDER');

      // Explicit reorder: c2 -> c1 -> c3.
      final reorderRes = await coordinator.reorderCards(
        orderedCardIds: <String>[c2.cardId, c1.cardId, c3.cardId],
      );
      expect(reorderRes.ok, isTrue);
      expect(
        reorderRes.value!.map((c) => c.cardId).toList(),
        <String>[c2.cardId, c1.cardId, c3.cardId],
      );
      expect(
        reorderRes.value!.map((c) => c.sortOrder).toList(),
        <int>[10, 20, 30],
      );

      // Single-card move 'top': c3 jumps to top.
      final moveTop = await coordinator.reorderCards(
        cardId: c3.cardId,
        position: 'top',
      );
      expect(moveTop.ok, isTrue);
      expect(
        moveTop.value!.map((c) => c.cardId).toList(),
        <String>[c3.cardId, c2.cardId, c1.cardId],
      );

      await Future<void>.delayed(Duration.zero);
      expect(
        events.where((e) => e.kind == BoardEventKind.cardsReordered).length,
        2,
      );

      // Reload from disk in a fresh coordinator to verify persistence.
      final fresh = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        resolvePubOffline: false,
      );
      addTearDown(fresh.dispose);
      final restored = await fresh.restoreAndReconcile();
      final sortedRestored = List<BoardCard>.from(restored)
        ..sort(BoardCard.comparePriority);
      expect(
        sortedRestored.map((c) => c.cardId).toList(),
        <String>[c3.cardId, c2.cardId, c1.cardId],
      );

      // dispatchNextReadyCard selects c3 and binds originChatContextId.
      final nextRes = await fresh.dispatchNextReadyCard(
        originChatContextId: 'chat:direct:architect',
        originPersonaId: 'architect',
      );
      expect(nextRes.ok, isTrue);
      expect(nextRes.value!.cardId, c3.cardId);
      expect(nextRes.value!.originChatContextId, 'chat:direct:architect');
    });

    test('batchCreateCards validates upfront (zero side effects), resolves topological stackOnTempId, and rolls back on I/O failure', () async {
      final coordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        resolvePubOffline: false,
      );
      addTearDown(coordinator.dispose);

      // 1. Empty batch rejected.
      final emptyRes = await coordinator.batchCreateCards(
        items: const <BatchCreateCardItem>[],
      );
      expect(emptyRes.ok, isFalse);
      expect(emptyRes.error!.reason, 'EMPTY_DECOMPOSITION_COMMIT');

      // 2. Cycle in stackOnTempId rejected with zero cards created.
      final cycleRes = await coordinator.batchCreateCards(
        items: const <BatchCreateCardItem>[
          BatchCreateCardItem(
            tempId: 'a',
            title: 'A',
            stackOnTempId: 'b',
          ),
          BatchCreateCardItem(
            tempId: 'b',
            title: 'B',
            stackOnTempId: 'a',
          ),
        ],
      );
      expect(cycleRes.ok, isFalse);
      expect(cycleRes.error!.reason, 'STACK_CYCLE_DETECTED');
      expect(coordinator.cards, isEmpty);

      // 3. Valid batch with child listed BEFORE parent in input -> created in topological order.
      final sourceCard = (await coordinator.createCard(
        title: 'Epic Source',
        assigneePersonaId: 'architect',
      ))
          .value!;
      final okRes = await coordinator.batchCreateCards(
        sourceCardId: sourceCard.cardId,
        originChatContextId: 'chat:group',
        originPersonaId: 'group',
        items: const <BatchCreateCardItem>[
          BatchCreateCardItem(
            tempId: 'sub_child',
            title: 'Child Task',
            stackOnTempId: 'sub_parent',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
          ),
          BatchCreateCardItem(
            tempId: 'sub_parent',
            title: 'Parent Task',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
          ),
        ],
      );
      expect(okRes.ok, isTrue);
      expect(okRes.value!.length, 2);
      final child = okRes.value![0];
      final parent = okRes.value![1];
      expect(child.parentTaskId, parent.cardId);
      expect(child.decomposedFromCardId, sourceCard.cardId);
      expect(child.originChatContextId, 'chat:group');
      expect(
        coordinator
            .getCard(sourceCard.cardId)!
            .discussionLog
            .any((e) => e.eventKind == 'decomposed'),
        isTrue,
      );

      // 4. Failure during 2nd card save triggers compensation rollback of 1st card & workspace.
      final baseStore = BoardCardStore(
        agentHomeDir: null,
        targetWorkspaceDir: repoB,
      );
      final failingStore = _FailingOnNthSaveBoardCardStore(
        baseStore,
        failOnCall: 2,
      );
      final rollbackCoordinator = BoardCoordinator(
        agentHomeDir: null,
        defaultTargetWorkspaceDir: repoB,
        store: failingStore,
        resolvePubOffline: false,
      );
      addTearDown(rollbackCoordinator.dispose);

      final failRes = await rollbackCoordinator.batchCreateCards(
        items: const <BatchCreateCardItem>[
          BatchCreateCardItem(title: 'First Subtask'),
          BatchCreateCardItem(title: 'Second Subtask Fails'),
        ],
      );
      expect(failRes.ok, isFalse);
      expect(failRes.error!.reason, 'INJECTED_SAVE_FAILURE');
      expect(rollbackCoordinator.cards, isEmpty);
    });

    test('updateDefaultTargetWorkspaceDir switches default repo non-destructively and rejects non-jj paths', () async {
      final coordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        resolvePubOffline: false,
      );
      addTearDown(coordinator.dispose);

      final cardA = (await coordinator.createCard(title: 'Card in A')).value!;
      final nonJjDir = Directory(p.join(tempRoot.path, 'not_jj'))
        ..createSync(recursive: true);

      final badRes =
          await coordinator.updateDefaultTargetWorkspaceDir(nonJjDir.path);
      expect(badRes.ok, isFalse);
      expect(badRes.error!.reason, 'NOT_A_JJ_REPO');
      expect(
        HostPathUtils.pathsEqual(
          coordinator.defaultTargetWorkspaceDir,
          repoA,
          makeAbsolute: true,
        ),
        isTrue,
      );

      final switchRes = await coordinator.updateDefaultTargetWorkspaceDir(repoB);
      expect(switchRes.ok, isTrue);
      expect(
        HostPathUtils.pathsEqual(
          coordinator.defaultTargetWorkspaceDir,
          repoB,
          makeAbsolute: true,
        ),
        isTrue,
      );

      final cardB = (await coordinator.createCard(title: 'Card in B')).value!;
      expect(
        HostPathUtils.pathsEqual(
          cardB.targetWorkspaceDir,
          repoB,
          makeAbsolute: true,
        ),
        isTrue,
      );
      // Existing cardA remains untouched in repoA.
      expect(
        HostPathUtils.pathsEqual(
          coordinator.getCard(cardA.cardId)!.targetWorkspaceDir,
          repoA,
          makeAbsolute: true,
        ),
        isTrue,
      );
    });
  });

  group('WP-2 [D-1403] Bot Board Syscalls & Origin Chat Context Recording', () {
    late Directory tempRoot;
    late String botHome;
    late String repoA;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_board_sys_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoA = p.join(tempRoot.path, 'repo_a');
      _initBotHome(botHome);
      _initJjRepo(repoA);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('sys_dispatch_card/sys_board_list/update/reorder/transition work with origin recording and Ring3/consult guards', () async {
      final coordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        resolvePubOffline: false,
      );
      addTearDown(coordinator.dispose);

      final roots = ExecutionRootsResolver.resolve(
        cwd: repoA,
        agentHomeDir: botHome,
        personaId: 'architect',
      ).value!;

      final defs = buildPersonaBoardSyscallDefinitions(
        executionRoots: roots,
        runPhaseProvider: () => SessionRunPhase.task,
        workspaceHostRootProvider: () => repoA,
        isConsultSession: false,
        sessionContextIdProvider: () => 'chat:direct:architect',
        boardCoordinatorProvider: () => coordinator,
      );
      final byName = <String, SyscallDefinition>{
        for (final d in defs) d.name: d,
      };

      expect(byName.keys, containsAll(personaBoardSyscallNames));
      expect(byName[sysBoardListName]!.requiredRight, CapRight.llmInfer);
      expect(byName[sysBoardUpdateName]!.requiredRight, CapRight.vcsTx);
      expect(byName[sysBoardReorderName]!.requiredRight, CapRight.vcsTx);

      // 1. sys_dispatch_card records originChatContextId & position: 'top'.
      final d1 = await byName[sysDispatchCardName]!.handler(
        _makeExec(
          name: sysDispatchCardName,
          args: <String, dynamic>{
            'title': 'First Card',
            'description': 'Spec',
            'acceptanceCriteria': 'Pass',
            'assigneePersonaId': 'implementer',
            'reviewerPersonaId': 'reviewer',
            'autoStart': false,
          },
        ),
      );
      expect(d1.ok, isTrue);
      final c1Id = (d1.value!['card'] as Map<String, dynamic>)['cardId'] as String;
      expect(
        coordinator.getCard(c1Id)!.originChatContextId,
        'chat:direct:architect',
      );
      expect(coordinator.getCard(c1Id)!.originPersonaId, 'architect');

      final d2 = await byName[sysDispatchCardName]!.handler(
        _makeExec(
          name: sysDispatchCardName,
          args: <String, dynamic>{
            'title': 'Top Priority Card',
            'description': 'Urgent',
            'acceptanceCriteria': 'Pass',
            'assigneePersonaId': 'implementer',
            'autoStart': false,
            'position': 'top',
          },
        ),
      );
      expect(d2.ok, isTrue);
      final c2Id = (d2.value!['card'] as Map<String, dynamic>)['cardId'] as String;

      // 2. sys_board_list returns cards in priority order + availablePersonas.
      final listRes = await byName[sysBoardListName]!.handler(
        _makeExec(name: sysBoardListName, args: const <String, dynamic>{}),
      );
      expect(listRes.ok, isTrue);
      final listedCards = (listRes.value!['cards'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(listedCards.map((c) => c['cardId']).toList(), <String>[c2Id, c1Id]);
      expect(
        listRes.value!['availablePersonas'],
        containsAll(<String>['default', 'architect', 'implementer', 'reviewer']),
      );

      // 3. sys_board_update blocks implementedByPersonaIds tampering and updates title.
      await coordinator.recordImplementer(c1Id, 'implementer');
      final badUpd = await byName[sysBoardUpdateName]!.handler(
        _makeExec(
          name: sysBoardUpdateName,
          args: <String, dynamic>{
            'cardId': c1Id,
            'implementedByPersonaIds': <String>[],
          },
        ),
      );
      expect(badUpd.ok, isFalse);
      expect(badUpd.error!.reason, 'IMMUTABLE_GOVERNANCE_FIELD');

      final okUpd = await byName[sysBoardUpdateName]!.handler(
        _makeExec(
          name: sysBoardUpdateName,
          args: <String, dynamic>{
            'cardId': c1Id,
            'title': 'Updated via Syscall',
          },
        ),
      );
      expect(okUpd.ok, isTrue);
      expect(coordinator.getCard(c1Id)!.title, 'Updated via Syscall');

      // 4. sys_board_reorder reorders cards.
      final reorderRes = await byName[sysBoardReorderName]!.handler(
        _makeExec(
          name: sysBoardReorderName,
          args: <String, dynamic>{
            'orderedCardIds': <String>[c1Id, c2Id],
          },
        ),
      );
      expect(reorderRes.ok, isTrue);
      final reordered = (reorderRes.value!['cards'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(reordered.map((c) => c['cardId']).toList(), <String>[c1Id, c2Id]);

      // 5. sys_board_transition from chat binds originChatContextId onto unlinked card.
      final manualCard = (await coordinator.createCard(
        title: 'Manual Backlog Card',
        assigneePersonaId: 'implementer',
      ))
          .value!;
      expect(manualCard.originChatContextId, isNull);
      final trRes = await byName[sysBoardTransitionName]!.handler(
        _makeExec(
          name: sysBoardTransitionName,
          args: <String, dynamic>{
            'cardId': manualCard.cardId,
            'toState': 'ready',
          },
        ),
      );
      expect(trRes.ok, isTrue);
      expect(
        coordinator.getCard(manualCard.cardId)!.originChatContextId,
        'chat:direct:architect',
      );

      // 6. Ring 3 child denied on new board syscalls.
      final ring3Pcb = _makePcb(ring: ProtectionRing.ring3);
      for (final name in <String>[
        sysBoardListName,
        sysBoardUpdateName,
        sysBoardReorderName,
      ]) {
        final r3Res = await byName[name]!.handler(
          _makeExec(name: name, args: <String, dynamic>{'cardId': c1Id}, pcb: ring3Pcb),
        );
        expect(r3Res.ok, isFalse);
        expect(r3Res.error!.code, SyscallErrorCode.eperm);
        expect(r3Res.error!.reason, 'RING3_SYSCALL_DENIED');
      }

      // 7. Consult session denied on new board syscalls.
      final consultDefs = buildPersonaBoardSyscallDefinitions(
        executionRoots: roots,
        runPhaseProvider: () => SessionRunPhase.task,
        workspaceHostRootProvider: () => repoA,
        isConsultSession: true,
        boardCoordinatorProvider: () => coordinator,
      );
      final consultByName = <String, SyscallDefinition>{
        for (final d in consultDefs) d.name: d,
      };
      for (final name in <String>[
        sysBoardListName,
        sysBoardUpdateName,
        sysBoardReorderName,
      ]) {
        final cRes = await consultByName[name]!.handler(
          _makeExec(name: name, args: <String, dynamic>{'cardId': c1Id}),
        );
        expect(cRes.ok, isFalse);
        expect(cRes.error!.code, SyscallErrorCode.eperm);
        expect(cRes.error!.reason, 'CONSULT_MUTATION_DENIED');
      }
    });
  });

  group('WP-2 [D-1404] SharedBoardCoordinator & sys_shared_board_*', () {
    late Directory tempRoot;
    late String botHome;
    late String repoA;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_shared_board_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoA = p.join(tempRoot.path, 'repo_a');
      _initBotHome(botHome);
      _initJjRepo(repoA);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('concurrent writes serialize cleanly, support all 5 modes, emit events, and enforce guards', () async {
      final registry = SharedBoardCoordinatorRegistry();
      addTearDown(registry.disposeAll);

      final events = <SharedBoardEvent>[];
      final coordinator = registry.getOrCreate(
        agentHomeDir: botHome,
        onEvent: events.add,
      );
      expect(
        identical(registry.getOrCreate(agentHomeDir: botHome), coordinator),
        isTrue,
      );

      final roots = ExecutionRootsResolver.resolve(
        cwd: repoA,
        agentHomeDir: botHome,
        personaId: 'architect',
      ).value!;
      final defs = buildSharedBoardSyscallDefinitions(
        executionRoots: roots,
        runPhaseProvider: () => SessionRunPhase.task,
        isConsultSession: false,
        sharedBoardCoordinatorProvider: () => coordinator,
      );
      final byName = <String, SyscallDefinition>{
        for (final d in defs) d.name: d,
      };

      // overwrite -> creates board.
      final w1 = await byName[sysSharedBoardWriteName]!.handler(
        _makeExec(
          name: sysSharedBoardWriteName,
          args: <String, dynamic>{
            'mode': 'overwrite',
            'boardId': 'design_notes',
            'title': 'Design Notes',
            'content': 'Line 1',
          },
        ),
      );
      expect(w1.ok, isTrue);
      expect(w1.value!['created'], isTrue);

      // Concurrent appends serialize without corruption.
      await Future.wait(<Future<SyscallResult<Map<String, dynamic>>>>[
        byName[sysSharedBoardWriteName]!.handler(
          _makeExec(
            name: sysSharedBoardWriteName,
            args: <String, dynamic>{
              'mode': 'append',
              'boardId': 'design_notes',
              'content': 'Line 2',
            },
          ),
        ),
        byName[sysSharedBoardWriteName]!.handler(
          _makeExec(
            name: sysSharedBoardWriteName,
            args: <String, dynamic>{
              'mode': 'append',
              'boardId': 'design_notes',
              'content': 'Line 3',
            },
          ),
        ),
      ]);

      // prepend + replace_text.
      await byName[sysSharedBoardWriteName]!.handler(
        _makeExec(
          name: sysSharedBoardWriteName,
          args: <String, dynamic>{
            'mode': 'prepend',
            'boardId': 'design_notes',
            'content': '# Header',
          },
        ),
      );
      final repOk = await byName[sysSharedBoardWriteName]!.handler(
        _makeExec(
          name: sysSharedBoardWriteName,
          args: <String, dynamic>{
            'mode': 'replace_text',
            'boardId': 'design_notes',
            'oldText': 'Line 1',
            'newText': 'Line 1 (edited)',
          },
        ),
      );
      expect(repOk.ok, isTrue);

      final repMiss = await byName[sysSharedBoardWriteName]!.handler(
        _makeExec(
          name: sysSharedBoardWriteName,
          args: <String, dynamic>{
            'mode': 'replace_text',
            'boardId': 'design_notes',
            'oldText': 'NON_EXISTENT_SUBSTRING',
            'newText': 'X',
          },
        ),
      );
      expect(repMiss.ok, isFalse);
      expect(repMiss.error!.code, SyscallErrorCode.econflict);
      expect(repMiss.error!.reason, 'SHARED_BOARD_TEXT_NOT_FOUND');

      final readRes = await byName[sysSharedBoardReadName]!.handler(
        _makeExec(name: sysSharedBoardReadName, args: const <String, dynamic>{}),
      );
      expect(readRes.ok, isTrue);
      final content = (readRes.value!['board'] as Map<String, dynamic>)['contentMarkdown'] as String;
      expect(content, contains('# Header'));
      expect(content, contains('Line 1 (edited)'));
      expect(content, contains('Line 2'));
      expect(content, contains('Line 3'));

      // clear emits board_cleared.
      final clrRes = await byName[sysSharedBoardWriteName]!.handler(
        _makeExec(
          name: sysSharedBoardWriteName,
          args: <String, dynamic>{
            'mode': 'clear',
            'boardId': 'design_notes',
          },
        ),
      );
      expect(clrRes.ok, isTrue);
      expect(events.last.kind, SharedBoardEventKind.boardCleared);

      // Traversal ID rejected.
      final travErr = byName[sysSharedBoardReadName]!.validateArgs!(
        <String, dynamic>{'boardId': '../SOUL'},
      );
      expect(travErr, isNotNull);
      expect(travErr!.code, SyscallErrorCode.einval);
      expect(travErr.reason, 'INVALID_SHARED_BOARD_ID');

      // Mode A rejected with BOT_MODE_REQUIRED.
      final modeARoots = ExecutionRootsResolver.resolve(cwd: repoA).value!;
      final modeADefs = buildSharedBoardSyscallDefinitions(
        executionRoots: modeARoots,
        runPhaseProvider: () => SessionRunPhase.task,
        isConsultSession: false,
      );
      final modeARes = await modeADefs.first.handler(
        _makeExec(name: sysSharedBoardListName, args: const <String, dynamic>{}),
      );
      expect(modeARes.ok, isFalse);
      expect(modeARes.error!.code, SyscallErrorCode.eperm);
      expect(modeARes.error!.reason, 'BOT_MODE_REQUIRED');

      // Consult session rejected with CONSULT_MUTATION_DENIED.
      final consultDefs = buildSharedBoardSyscallDefinitions(
        executionRoots: roots,
        runPhaseProvider: () => SessionRunPhase.task,
        isConsultSession: true,
        sharedBoardCoordinatorProvider: () => coordinator,
      );
      final consultRes = await consultDefs.first.handler(
        _makeExec(name: sysSharedBoardListName, args: const <String, dynamic>{}),
      );
      expect(consultRes.ok, isFalse);
      expect(consultRes.error!.reason, 'CONSULT_MUTATION_DENIED');

      // Ring 3 child rejected with RING3_SYSCALL_DENIED.
      final r3Res = await byName[sysSharedBoardListName]!.handler(
        _makeExec(
          name: sysSharedBoardListName,
          args: const <String, dynamic>{},
          pcb: _makePcb(ring: ProtectionRing.ring3),
        ),
      );
      expect(r3Res.ok, isFalse);
      expect(r3Res.error!.reason, 'RING3_SYSCALL_DENIED');
    });
  });

  group('WP-2 [D-1406] ChatNotificationBridge & Unified onCardStateChanged Hook', () {
    late Directory tempRoot;
    late String botHome;
    late String repoA;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_chat_notif_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoA = p.join(tempRoot.path, 'repo_a');
      _initBotHome(botHome);
      _initJjRepo(repoA);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('emits task_notification for transitionCard, settleCardBudgetRun, markCardConflict, recordRunFailure, and skips startup demotion', () async {
      final received = <ChatTimelineEntry>[];
      final coordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        onChatNotification: received.add,
        resolvePubOffline: false,
      );
      addTearDown(coordinator.dispose);

      // Card with chat origin.
      final card = (await coordinator.createCard(
        title: 'Notify Me',
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        originChatContextId: 'chat:direct:architect',
        originPersonaId: 'architect',
        initialState: BoardCardState.inProgress,
      ))
          .value!;

      // 1. transitionCard -> review.
      await coordinator.transitionCard(
        cardId: card.cardId,
        toState: BoardCardState.review,
        actorType: BoardActorType.system,
      );
      await coordinator.chatNotificationBridge.waitForIdle();
      expect(received.length, 1);
      expect(received.last.streamContextId, 'chat:direct:architect');
      expect(received.last.kind, ChatTimelineEntryKind.taskNotification);
      expect(received.last.metadata['toState'], 'review');
      expect(
        received.last.metadata['availableActions'],
        <String>['view_diff', 'approve_done', 'request_rework'],
      );

      // 2. transitionCard -> done.
      await coordinator.transitionCard(
        cardId: card.cardId,
        toState: BoardCardState.done,
        actorType: BoardActorType.human,
      );
      await coordinator.chatNotificationBridge.waitForIdle();
      expect(received.length, 2);
      expect(received.last.metadata['toState'], 'done');
      expect(
        received.last.metadata['availableActions'],
        <String>['view_diff', 'start_next_ready'],
      );

      // 3. settleCardBudgetRun quota exceeded -> needs_input.
      final card2 = (await coordinator.createCard(
        title: 'Budget Card',
        assigneePersonaId: 'implementer',
        originChatContextId: 'chat:group',
        originPersonaId: 'group',
        initialState: BoardCardState.inProgress,
      ))
          .value!;
      await coordinator.settleCardBudgetRun(
        cardId: card2.cardId,
        deltaTotalTokens: 500,
        deltaUncachedPromptTokens: 200,
        deltaCostMicroUsd: 100,
        quotaExceededError: const SyscallError(
          code: SyscallErrorCode.edquot,
          reason: 'TOKEN_QUOTA_EXCEEDED',
          message: 'Token quota exceeded.',
          recoverable: false,
        ),
      );
      await coordinator.chatNotificationBridge.waitForIdle();
      expect(received.length, 3);
      expect(received.last.streamContextId, 'chat:group');
      expect(received.last.metadata['toState'], 'needs_input');
      expect(
        received.last.metadata['availableActions'],
        <String>['answer_resume', 'view_diff'],
      );

      // 4. markCardConflict -> conflict.
      await coordinator.ledger.markCardConflict(
        cardId: card2.cardId,
        latestCommitId: 'abc123',
        conflictedFiles: const <String>['lib/a.dart'],
        personaId: 'implementer',
        contextId: 'card:${card2.cardId}',
      );
      await coordinator.chatNotificationBridge.waitForIdle();
      expect(received.length, 4);
      expect(received.last.metadata['toState'], 'conflict');
      expect(
        received.last.metadata['availableActions'],
        <String>['view_diff', 'open_card_editor'],
      );

      // 5. recordRunFailure -> failed.
      await coordinator.ledger.recordRunFailure(
        cardId: card2.cardId,
        personaId: 'implementer',
        contextId: 'card:${card2.cardId}',
        error: const SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'LLM_FAILURE',
          message: 'Upstream error',
          recoverable: true,
        ),
      );
      await coordinator.chatNotificationBridge.waitForIdle();
      expect(received.length, 5);
      expect(received.last.metadata['toState'], 'failed');

      // Verify persisted in ChatTimelineStore on disk.
      final timelineStore = ChatTimelineStore(stateRootDir: botHome);
      final directEntries =
          await timelineStore.loadRecent('chat:direct:architect');
      expect(directEntries.length, 2);
      final groupEntries = await timelineStore.loadRecent('chat:group');
      expect(groupEntries.length, 3);

      // 6. Startup demotion (in_progress -> paused) does NOT emit notification.
      await coordinator.createCard(
        title: 'Running At Crash',
        assigneePersonaId: 'implementer',
        originChatContextId: 'chat:direct:architect',
        initialState: BoardCardState.inProgress,
      );
      final restartedReceived = <ChatTimelineEntry>[];
      final restarted = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoA,
        onChatNotification: restartedReceived.add,
        resolvePubOffline: false,
      );
      addTearDown(restarted.dispose);
      await restarted.restoreAndReconcile();
      await restarted.chatNotificationBridge.waitForIdle();
      expect(restartedReceived, isEmpty);
    });
  });

  group('WP-2 [D-1405] PersonaInspectionService icon & [D-1410] BackgroundJobScheduler.inspectGrowthStatus', () {
    late Directory tempRoot;
    late String botHome;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_growth_persona_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('PersonaInspectionService outputs icon in listPersonas and inspectPersona', () async {
      const service = PersonaInspectionService();
      final listed = service.listPersonas(agentHomeDir: botHome);
      final personas =
          (listed['personas'] as List<dynamic>).cast<Map<String, dynamic>>();
      final lead = personas.firstWhere((e) => e['personaId'] == 'default');
      final arch = personas.firstWhere((e) => e['personaId'] == 'architect');
      expect(lead['icon'], 'preset:lead');
      expect(arch['icon'], 'preset:architect');

      final inspected = await service.inspectPersona(
        agentHomeDir: botHome,
        personaId: 'architect',
      );
      expect(inspected.ok, isTrue);
      expect(inspected.value!['icon'], 'preset:architect');
    });

    test('inspectGrowthStatus is lock-free during active job, exposes buffer/timer, and emits extended GrowthEvents', () async {
      final started = Completer<String>();
      final gate = Completer<void>();
      final growthEvents = <GrowthEvent>[];
      var callCount = 0;

      final executor = _ControllableRetroExecutor(
        startedCompleter: started,
        gateCompleter: gate,
        resultBuilder: (job) {
          callCount += 1;
          if (callCount == 1) {
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.noop,
              action: 'noop',
              noopReason: 'Existing skill already covers workflow.',
            );
          }
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: 'Simulated LLM outage.',
          );
        },
      );

      final scheduler = BackgroundJobScheduler(
        repoLockRegistry: JjRepositoryLockRegistry(),
        providerQueue: ProviderExecutionQueue(),
        executor: executor,
        retrospectiveIdleDelay: const Duration(seconds: 120),
        onGrowthEvent: growthEvents.add,
      );
      addTearDown(scheduler.dispose);

      // 1. Substantive turn populates pendingBuffer + idleTimer.
      await scheduler.onTurnCompleted(
        agentHomeDir: botHome,
        personaId: 'implementer',
        sessionId: 'sess_impl',
        turnIndex: 1,
        userInput: 'Fix auth bug',
        finalResponse: 'Fixed.',
        succeeded: true,
        suspended: false,
        toolCallsExecuted: 3,
        mutatingOrExecCount: 2,
        editedFiles: const <String>['/workspace/lib/auth.dart'],
      );

      final beforeRun = await scheduler.inspectGrowthStatus(botHome);
      final beforePersonas = (beforeRun['personas'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final implBefore =
          beforePersonas.firstWhere((p) => p['personaId'] == 'implementer');
      expect(implBefore['isReflecting'], isFalse);
      expect(
        (implBefore['pendingBuffer'] as Map<String, dynamic>)['hasBuffer'],
        isTrue,
      );
      expect(
        (implBefore['pendingBuffer'] as Map<String, dynamic>)['bufferedTurnCount'],
        1,
      );
      expect(
        (implBefore['idleTimer'] as Map<String, dynamic>)['active'],
        isTrue,
      );
      expect(
        (implBefore['idleTimer'] as Map<String, dynamic>)['remainingMs'] as int,
        greaterThan(0),
      );

      // 2. triggerReflectForPersona consumes the pending buffer and starts running.
      final jobFuture = scheduler.triggerReflectForPersona(
        agentHomeDir: botHome,
        personaId: 'implementer',
        wait: true,
      );
      final runningJobId = await started.future;

      // While executor is blocked on `gate`, inspectGrowthStatus MUST NOT block!
      final duringRun = await scheduler
          .inspectGrowthStatus(botHome)
          .timeout(const Duration(seconds: 2));
      final duringPersonas = (duringRun['personas'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final implDuring =
          duringPersonas.firstWhere((p) => p['personaId'] == 'implementer');
      expect(implDuring['isReflecting'], isTrue);
      expect(implDuring['activeRunningJobId'], runningJobId);
      expect(growthEvents.any((e) => e.kind == 'job_started'), isTrue);

      // Release gate -> completes as noop with noopReason.
      gate.complete();
      final finishedJob = await jobFuture;
      expect(finishedJob.status, BackgroundJobStatus.noop);
      expect(
        growthEvents.any(
          (e) =>
              e.kind == 'noop' &&
              e.noopReason == 'Existing skill already covers workflow.',
        ),
        isTrue,
      );

      // 3. Offline persona triggerReflectForPersona (no buffer/session) -> failed event with errorMessage.
      final failedJob = await scheduler.triggerReflectForPersona(
        agentHomeDir: botHome,
        personaId: 'reviewer',
        wait: true,
      );
      expect(failedJob.originSessionId, 'manual:reviewer');
      expect(failedJob.status, BackgroundJobStatus.failed);
      expect(
        growthEvents.any(
          (e) =>
              e.kind == 'job_failed' &&
              e.errorMessage == 'Simulated LLM outage.',
        ),
        isTrue,
      );

      final afterAll = await scheduler.inspectGrowthStatus(botHome);
      final afterPersonas = (afterAll['personas'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final implAfter =
          afterPersonas.firstWhere((p) => p['personaId'] == 'implementer');
      expect(implAfter['isReflecting'], isFalse);
      final lastTerm =
          implAfter['lastCompletedOrTerminalJob'] as Map<String, dynamic>;
      expect(lastTerm['status'], 'noop');
      expect(lastTerm['noopReason'], 'Existing skill already covers workflow.');
      expect((afterAll['recentJobs'] as List<dynamic>).length, 2);
    });
  });
}
