import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Test double wrapping [InMemoryBoardCardStore] with controllable failure/throw hooks.
class _FaultInjectableCardStore extends InMemoryBoardCardStore {
  _FaultInjectableCardStore({super.targetWorkspaceDir});

  SyscallError? nextSaveError;
  Object? nextSaveException;
  SyscallError? nextDeleteError;
  Object? nextDeleteException;
  int saveCalls = 0;
  int deleteCalls = 0;

  @override
  Future<SyscallResult<BoardCard>> save(BoardCard card) async {
    saveCalls += 1;
    final err = nextSaveError;
    if (err != null) {
      nextSaveError = null;
      return SyscallResult<BoardCard>.failure(err);
    }
    final ex = nextSaveException;
    if (ex != null) {
      nextSaveException = null;
      throw ex;
    }
    return super.save(card);
  }

  @override
  Future<SyscallResult<bool>> delete(String cardId) async {
    deleteCalls += 1;
    final err = nextDeleteError;
    if (err != null) {
      nextDeleteError = null;
      return SyscallResult<bool>.failure(err);
    }
    final ex = nextDeleteException;
    if (ex != null) {
      nextDeleteException = null;
      throw ex;
    }
    return super.delete(cardId);
  }
}

BoardCard _sampleCard({
  String cardId = 'card_01',
  String title = 'Sample card',
  BoardCardState state = BoardCardState.backlog,
  String? parentTaskId,
  List<String> implementedByPersonaIds = const <String>[],
}) {
  return BoardCard(
    cardId: cardId,
    title: title,
    state: state,
    parentTaskId: parentTaskId,
    implementedByPersonaIds: implementedByPersonaIds,
    targetWorkspaceDir: '/tmp/ws',
    workspaceName: 'ws-$cardId',
    workspaceRoot: '/tmp/ws-$cardId',
    workingChangeId: 'chg_$cardId',
    createdAtUtc: '2026-12-17T00:00:00Z',
    updatedAtUtc: '2026-12-17T00:00:00Z',
  );
}

BoardEvent _event(BoardEventKind kind, String cardId) => BoardEvent(
      kind: kind,
      cardId: cardId,
      timestampUtc: '2026-12-17T00:00:00Z',
    );

void main() {
  group('LedgerStateStore & LedgerTransaction ([D-1913])', () {
    late Directory tempDir;
    late _FaultInjectableCardStore cardStore;
    late List<BoardEvent> emittedEvents;
    late List<({BoardCard previous, BoardCard updated})> stateChanges;
    void Function(BoardCard previous, BoardCard updated)? activeStateHook;
    late LedgerStateStore stateStore;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('ledger_tx_test_');
      cardStore = _FaultInjectableCardStore(targetWorkspaceDir: tempDir.path);
      emittedEvents = <BoardEvent>[];
      stateChanges = <({BoardCard previous, BoardCard updated})>[];
      activeStateHook = (prev, next) {
        stateChanges.add((previous: prev, updated: next));
      };
      stateStore = LedgerStateStore(
        agentHomeDir: null,
        initialDefaultTargetWorkspaceDir: tempDir.path,
        store: cardStore,
        repoLockRegistry: JjRepositoryLockRegistry(),
        jjExecutable: 'jj',
        clock: () => DateTime.utc(2026, 12, 17),
        onEmitEvent: emittedEvents.add,
        onCardStateChangedProvider: () => activeStateHook,
      );
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'persists before updating memory, maintains parent-child index, and emits FIFO events & transitions after unlock',
      () async {
        final parent = _sampleCard(cardId: 'card_01', state: BoardCardState.backlog);
        final child = _sampleCard(
          cardId: 'card_02',
          parentTaskId: 'card_01',
          state: BoardCardState.backlog,
        );

        final res = await stateStore.runTransaction((tx) async {
          final r1 = await tx.saveCard(
            parent,
            eventOnCommit: _event(BoardEventKind.cardCreated, parent.cardId),
          );
          expect(r1.ok, isTrue);
          // Events must NOT be emitted while _cardMutex is still held.
          expect(emittedEvents, isEmpty);

          final r2 = await tx.saveCard(
            child,
            eventOnCommit: _event(BoardEventKind.cardCreated, child.cardId),
          );
          expect(r2.ok, isTrue);
          expect(emittedEvents, isEmpty);
          return r2;
        });

        expect(res.ok, isTrue);
        expect(stateStore.getCard('card_01'), isNotNull);
        expect(stateStore.getCard('card_02'), isNotNull);
        expect(stateStore.childIdsOf('card_01'), equals(<String>['card_02']));
        expect(stateStore.nextCardId(), equals('card_03'));

        // FIFO order after lock release.
        expect(emittedEvents.map((e) => e.cardId), equals(<String>['card_01', 'card_02']));
        expect(stateChanges, isEmpty);

        // Transition card_01 backlog -> ready triggers onCardStateChanged after unlock.
        final updatedParent = parent.copyWith(state: BoardCardState.ready);
        await stateStore.runTransaction((tx) async {
          final r = await tx.saveCard(
            updatedParent,
            eventOnCommit: _event(BoardEventKind.cardTransitioned, parent.cardId),
          );
          expect(r.ok, isTrue);
          expect(stateChanges, isEmpty);
        });

        expect(stateChanges, hasLength(1));
        expect(stateChanges.single.previous.state, BoardCardState.backlog);
        expect(stateChanges.single.updated.state, BoardCardState.ready);
      },
    );

    test(
      'post-unlock callbacks can safely re-enter runTransaction without deadlocking',
      () async {
        final c1 = _sampleCard(cardId: 'card_01', state: BoardCardState.backlog);
        await stateStore.runTransaction((tx) => tx.saveCard(c1));

        var reentrantCompleted = false;
        activeStateHook = (prev, next) {
          // Reading and scheduling a nested transaction from callback must not deadlock.
          expect(stateStore.getCard(next.cardId)?.state, next.state);
          stateStore.runTransaction((innerTx) async {
            final c2 = _sampleCard(cardId: 'card_02', state: BoardCardState.ready);
            await innerTx.saveCard(c2);
            reentrantCompleted = true;
          });
        };

        await stateStore.runTransaction((tx) async {
          await tx.saveCard(c1.copyWith(state: BoardCardState.ready));
        });

        // Allow microtask/future from callback-triggered transaction to complete.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(reentrantCompleted, isTrue);
        expect(stateStore.getCard('card_02'), isNotNull);
      },
    );

    test(
      'does not mutate memory or emit events when store.save returns failure or throws',
      () async {
        final initial = _sampleCard(cardId: 'card_01', state: BoardCardState.backlog);
        await stateStore.runTransaction((tx) => tx.saveCard(initial));
        emittedEvents.clear();
        stateChanges.clear();

        // Failure result
        cardStore.nextSaveError = const SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'DISK_FULL',
          message: 'Simulated disk full',
          recoverable: true,
        );
        final failRes = await stateStore.runTransaction((tx) async {
          return tx.saveCard(
            initial.copyWith(state: BoardCardState.ready),
            eventOnCommit: _event(BoardEventKind.cardTransitioned, initial.cardId),
          );
        });

        expect(failRes.ok, isFalse);
        expect(failRes.error!.reason, 'DISK_FULL');
        expect(stateStore.getCard('card_01')!.state, BoardCardState.backlog);
        expect(emittedEvents, isEmpty);
        expect(stateChanges, isEmpty);

        // Thrown exception
        cardStore.nextSaveException = const FileSystemException('Simulated crash');
        await expectLater(
          stateStore.runTransaction((tx) async {
            return tx.saveCard(
              initial.copyWith(state: BoardCardState.inProgress),
              eventOnCommit: _event(BoardEventKind.cardTransitioned, initial.cardId),
            );
          }),
          throwsA(isA<FileSystemException>()),
        );

        expect(stateStore.getCard('card_01')!.state, BoardCardState.backlog);
        expect(emittedEvents, isEmpty);
        expect(stateChanges, isEmpty);
      },
    );

    test(
      'suppressStateChangeHook suppresses onCardStateChanged while still updating memory and emitting event',
      () async {
        final running = _sampleCard(
          cardId: 'card_01',
          state: BoardCardState.inProgress,
        );
        await stateStore.runTransaction((tx) => tx.saveCard(running));
        emittedEvents.clear();
        stateChanges.clear();

        await stateStore.runTransaction((tx) async {
          final r = await tx.saveCard(
            running.copyWith(state: BoardCardState.paused),
            suppressStateChangeHook: true,
            eventOnCommit: _event(BoardEventKind.cardTransitioned, running.cardId),
          );
          expect(r.ok, isTrue);
        });

        expect(stateStore.getCard('card_01')!.state, BoardCardState.paused);
        expect(emittedEvents, hasLength(1));
        expect(stateChanges, isEmpty);
      },
    );

    test(
      'deleteCardRecord preserves memory on failure and cleans indexes & emits after unlock on success',
      () async {
        final parent = _sampleCard(cardId: 'card_01');
        final child = _sampleCard(cardId: 'card_02', parentTaskId: 'card_01');
        await stateStore.runTransaction((tx) async {
          await tx.saveCard(parent);
          await tx.saveCard(child);
        });
        stateStore.activePidByTaskId['card_02'] = 42;
        emittedEvents.clear();

        // Failure case
        cardStore.nextDeleteError = const SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'DELETE_IO_FAIL',
          message: 'Simulated delete failure',
          recoverable: true,
        );
        final failDel = await stateStore.runTransaction((tx) async {
          return tx.deleteCardRecord(
            'card_02',
            eventOnCommit: _event(BoardEventKind.cardDeleted, 'card_02'),
          );
        });
        expect(failDel.ok, isFalse);
        expect(stateStore.getCard('card_02'), isNotNull);
        expect(stateStore.childIdsOf('card_01'), equals(<String>['card_02']));
        expect(stateStore.activePidByTaskId['card_02'], 42);
        expect(emittedEvents, isEmpty);

        // Success case
        final okDel = await stateStore.runTransaction((tx) async {
          return tx.deleteCardRecord(
            'card_02',
            eventOnCommit: _event(BoardEventKind.cardDeleted, 'card_02'),
          );
        });
        expect(okDel.ok, isTrue);
        expect(stateStore.getCard('card_02'), isNull);
        expect(stateStore.childIdsOf('card_01'), isEmpty);
        expect(stateStore.activePidByTaskId.containsKey('card_02'), isFalse);
        expect(emittedEvents.map((e) => e.kind), equals(<BoardEventKind>[BoardEventKind.cardDeleted]));
      },
    );

    test(
      'isolates listener exceptions so subsequent events and transactions still succeed',
      () async {
        var callIndex = 0;
        final observed = <String>[];
        final resilientStore = LedgerStateStore(
          agentHomeDir: null,
          initialDefaultTargetWorkspaceDir: tempDir.path,
          store: cardStore,
          repoLockRegistry: JjRepositoryLockRegistry(),
          jjExecutable: 'jj',
          clock: () => DateTime.utc(2026, 12, 17),
          onEmitEvent: (event) {
            callIndex += 1;
            if (callIndex == 1) {
              throw StateError('Simulated listener crash');
            }
            observed.add(event.cardId);
          },
          onCardStateChangedProvider: () => activeStateHook,
        );

        await resilientStore.runTransaction((tx) async {
          tx.emit(_event(BoardEventKind.cardCreated, 'card_01'));
          tx.emit(_event(BoardEventKind.cardCreated, 'card_02'));
        });

        expect(observed, equals(<String>['card_02']));
        // Lock must remain healthy for subsequent transactions.
        final nextResult = await resilientStore.runTransaction((tx) async => 123);
        expect(nextResult, 123);
      },
    );
  });

  group('CardMutationValidator ([D-1914])', () {
    test('validateOptionalPersona enforces Bot Home existence in Bot mode and normalizes casing', () {
      final botHome = Directory.systemTemp.createTempSync('bot_home_val_');
      addTearDown(() {
        if (botHome.existsSync()) {
          botHome.deleteSync(recursive: true);
        }
      });
      Directory(p.join(botHome.path, 'profiles', 'AliceDev')).createSync(recursive: true);

      // Empty/null returns null
      expect(
        CardMutationValidator.validateOptionalPersona(
          rawPersonaId: '   ',
          agentHomeDir: botHome.path,
          isBotMode: true,
        ).value,
        isNull,
      );

      // Case-insensitive resolution to canonical directory name
      final found = CardMutationValidator.validateOptionalPersona(
        rawPersonaId: 'alicedev',
        agentHomeDir: botHome.path,
        isBotMode: true,
      );
      expect(found.ok, isTrue);
      expect(found.value, 'AliceDev');

      // Missing persona in Bot mode fails with ENOENT: PERSONA_NOT_FOUND
      final missing = CardMutationValidator.validateOptionalPersona(
        rawPersonaId: 'ghost',
        agentHomeDir: botHome.path,
        isBotMode: true,
      );
      expect(missing.ok, isFalse);
      expect(missing.error!.code, SyscallErrorCode.enoent);
      expect(missing.error!.reason, 'PERSONA_NOT_FOUND');

      // Mode A allows arbitrary persona ID
      final modeA = CardMutationValidator.validateOptionalPersona(
        rawPersonaId: 'any_persona',
        agentHomeDir: null,
        isBotMode: false,
      );
      expect(modeA.ok, isTrue);
      expect(modeA.value, 'any_persona');
    });

    test('validateSegregationOfDuties rejects same assignee/reviewer and prior implementer', () {
      final sameErr = CardMutationValidator.validateSegregationOfDuties(
        cardId: 'card_01',
        assigneePersonaId: 'dev_a',
        reviewerPersonaId: 'DEV_A',
      );
      expect(sameErr, isNotNull);
      expect(sameErr!.reason, 'REVIEWER_SAME_AS_ASSIGNEE');

      final historyErr = CardMutationValidator.validateSegregationOfDuties(
        cardId: 'card_01',
        assigneePersonaId: 'dev_b',
        reviewerPersonaId: 'dev_a',
        implementedByPersonaIds: const <String>['dev_a'],
      );
      expect(historyErr, isNotNull);
      expect(historyErr!.reason, 'REVIEWER_ALREADY_IMPLEMENTER');

      final ok = CardMutationValidator.validateSegregationOfDuties(
        cardId: 'card_01',
        assigneePersonaId: 'dev_a',
        reviewerPersonaId: 'rev_b',
        implementedByPersonaIds: const <String>['dev_a'],
      );
      expect(ok, isNull);
    });

    test('validateModelAndEffortPatch handles unset, null clear, canonical values, and invalid inputs', () {
      final unsetRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: WorkspaceTaskLedger.unset,
        rawEffortOrUnset: WorkspaceTaskLedger.unset,
      );
      expect(unsetRes.ok, isTrue);
      expect(identical(unsetRes.value!.canonicalModel, WorkspaceTaskLedger.unset), isTrue);
      expect(identical(unsetRes.value!.canonicalEffort, WorkspaceTaskLedger.unset), isTrue);

      final clearRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: null,
        rawEffortOrUnset: null,
      );
      expect(clearRes.ok, isTrue);
      expect(clearRes.value!.canonicalModel, isNull);
      expect(clearRes.value!.canonicalEffort, isNull);

      final validRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: 'openai/gpt-5.4',
        rawEffortOrUnset: 'high',
      );
      expect(validRes.ok, isTrue);
      expect(validRes.value!.canonicalModel, 'openai/gpt-5.4');
      expect(validRes.value!.canonicalEffort, ReasoningEffort.high);

      final badEffort = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: WorkspaceTaskLedger.unset,
        rawEffortOrUnset: 'turbo_max',
      );
      expect(badEffort.ok, isFalse);
      expect(badEffort.error!.code, SyscallErrorCode.einval);
    });

    test('validateLimitsAndBudget rejects negative limits and invalid budget', () {
      expect(
        CardMutationValidator.validateLimitsAndBudget(maxReworks: -1)?.reason,
        'INVALID_CARD_LIMITS',
      );
      expect(
        CardMutationValidator.validateLimitsAndBudget(maxReplans: -2)?.reason,
        'INVALID_CARD_LIMITS',
      );
      expect(
        CardMutationValidator.validateLimitsAndBudget(
          maxReworks: 2,
          maxReplans: 1,
          budget: const CardBudget(maxTotalTokens: 10000),
        ),
        isNull,
      );
    });

    test('validateDependencyGraph normalizes IDs, rejects self/missing/cycles via 3-color DFS', () {
      final existing = <String, List<String>>{
        'card_01': const <String>[],
        'card_02': const <String>['card_01'],
      };

      // Self dependency
      final selfErr = CardMutationValidator.validateDependencyGraph(
        subjectCardId: 'card_01',
        rawDependsOnIds: const <String>['card_01'],
        existingDepsByCardId: existing,
        cardExists: existing.containsKey,
      );
      expect(selfErr.ok, isFalse);
      expect(selfErr.error!.reason, 'DEPENDENCY_CYCLE_DETECTED');

      // Missing card
      final missingErr = CardMutationValidator.validateDependencyGraph(
        subjectCardId: 'card_02',
        rawDependsOnIds: const <String>['card_99'],
        existingDepsByCardId: existing,
        cardExists: existing.containsKey,
      );
      expect(missingErr.ok, isFalse);
      expect(missingErr.error!.reason, 'DEPENDENCY_CARD_NOT_FOUND');

      // Indirect cycle: card_01 -> card_02 -> card_01
      final cycleErr = CardMutationValidator.validateDependencyGraph(
        subjectCardId: 'card_01',
        rawDependsOnIds: const <String>['card_02'],
        existingDepsByCardId: existing,
        cardExists: existing.containsKey,
      );
      expect(cycleErr.ok, isFalse);
      expect(cycleErr.error!.reason, 'DEPENDENCY_CYCLE_DETECTED');

      // Valid deduplicated dependencies
      final ok = CardMutationValidator.validateDependencyGraph(
        subjectCardId: 'card_03',
        rawDependsOnIds: const <String>[' card_01 ', 'card_02', 'card_01'],
        existingDepsByCardId: existing,
        cardExists: existing.containsKey,
      );
      expect(ok.ok, isTrue);
      expect(ok.value, equals(<String>['card_01', 'card_02']));
    });

    test('validateBotPatchGuard rejects modification of kernel-managed implementedByPersonaIds', () {
      final card = _sampleCard(implementedByPersonaIds: const <String>['dev_a']);

      final err = CardMutationValidator.validateBotPatchGuard(
        actorType: BoardActorType.bot,
        actorId: 'dev_a',
        existingCard: card,
        rawPatch: <String, dynamic>{
          'implementedByPersonaIds': <String>[],
        },
      );
      expect(err, isNotNull);
      expect(err!.reason, 'IMMUTABLE_GOVERNANCE_FIELD');

      // Unchanged list is permitted
      final ok = CardMutationValidator.validateBotPatchGuard(
        actorType: BoardActorType.bot,
        actorId: 'dev_a',
        existingCard: card,
        rawPatch: <String, dynamic>{
          'implementedByPersonaIds': <String>['dev_a'],
        },
      );
      expect(ok, isNull);
    });
  });

  group('WP-3A architectural invariants (E3)', () {
    final directBoardDir = Directory(
      p.join(Directory.current.path, 'lib', 'src', 'ledger'),
    );
    final boardDir = directBoardDir.existsSync()
        ? directBoardDir
        : Directory(
            p.join(
              Directory.current.path,
              'packages',
              'agent_kanban',
              'lib',
              'src',
              'ledger',
            ),
          );

    test('_cardMutex is declared exclusively in ledger_state_store.dart within lib/src/ledger/', () {
      expect(boardDir.existsSync(), isTrue);
      final declPattern = RegExp(r'AsyncMutex\s+_cardMutex\b');
      final matches = <String>[];
      for (final entity in boardDir.listSync().whereType<File>()) {
        if (!entity.path.endsWith('.dart')) {
          continue;
        }
        final content = entity.readAsStringSync();
        if (declPattern.hasMatch(content)) {
          matches.add(p.basename(entity.path));
        }
      }
      expect(matches, equals(<String>['ledger_state_store.dart']));
    });

    test('ledger modules have zero reverse imports of persona_board_syscalls.dart or actor_session_manager.dart', () {
      const ledgerFiles = <String>[
        'workspace_task_ledger.dart',
        'board_events.dart',
        'board_ledger_models.dart',
        'in_memory_board_card_store.dart',
        'ledger_state_store.dart',
        'board_dag_inspector.dart',
        'card_validation_policy.dart',
        'card_crud_service.dart',
        'board_restore_reconciler.dart',
        'stacked_cascade_service.dart',
        'card_governance_service.dart',
        'card_deletion_archive_service.dart',
        'card_resume_target_resolver.dart',
      ];
      final forbiddenImport = RegExp(
        r'''^\s*import\s+['"][^'"]*(persona_board_syscalls|actor_session_manager)\.dart['"]''',
        multiLine: true,
      );
      for (final name in ledgerFiles) {
        final file = File(p.join(boardDir.path, name));
        expect(file.existsSync(), isTrue, reason: '$name must exist');
        final content = file.readAsStringSync();
        expect(
          forbiddenImport.hasMatch(content),
          isFalse,
          reason: '$name must not import persona_board_syscalls.dart or actor_session_manager.dart',
        );
      }
    });

    test('persona_directory_router.dart has zero dependencies on KernelBootstrap or BoardCoordinator', () {
      final directPersonaDir = Directory(
        p.join(Directory.current.path, 'lib', 'src', 'persona'),
      );
      final personaDir = directPersonaDir.existsSync()
          ? directPersonaDir
          : Directory(
              p.join(
                Directory.current.path,
                'packages',
                'agent_runtime',
                'lib',
                'src',
                'persona',
              ),
            );
      final file = File(p.join(personaDir.path, 'persona_directory_router.dart'));
      final content = file.readAsStringSync();
      expect(content.contains('kernel_bootstrap.dart'), isFalse);
      expect(content.contains('board_coordinator.dart'), isFalse);
    });
  });
}
