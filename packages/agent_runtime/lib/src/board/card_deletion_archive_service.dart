import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'board_dag_inspector.dart';
import 'board_events.dart';
import 'board_ledger_models.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';

/// Card deletion, batch deletion, 6-condition bottom-up auto-archive, and workspace disposal service ([D-1914]).
class CardDeletionArchiveService {
  const CardDeletionArchiveService({
    required LedgerStateStore stateStore,
    required BoardDagInspector dagInspector,
  })  : _stateStore = stateStore,
        _dagInspector = dagInspector;

  final LedgerStateStore _stateStore;
  final BoardDagInspector _dagInspector;

  /// Explicitly deletes a card.
  Future<SyscallResult<bool>> deleteCard(
    String cardId, {
    bool abandonChange = false,
    bool force = false,
  }) async {
    final res = await deleteLeafTask(
      cardId,
      abandonChange: abandonChange,
      force: force,
      useLegacyTaskErrors: false,
    );
    if (!res.ok) {
      return SyscallResult<bool>.failure(res.error!);
    }
    return const SyscallResult<bool>.success(true);
  }

  /// Explicitly deletes a card and triggers bottom-up ancestor auto-archive
  /// when the deleted card was the last unarchived child of a `done` parent ([D-1816]).
  Future<
      SyscallResult<
          ({
            bool deleted,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>> deleteCardWithCascade(
    String cardId, {
    bool abandonChange = false,
    bool force = false,
  }) async {
    final res = await deleteLeafTask(
      cardId,
      abandonChange: abandonChange,
      force: force,
      useLegacyTaskErrors: false,
    );
    if (!res.ok) {
      return SyscallResult<
          ({
            bool deleted,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>.failure(
        res.error!,
      );
    }
    return SyscallResult<
        ({
          bool deleted,
          List<String> cascadedArchivedCardIds,
          List<String> clearedDependencyCardIds,
          List<String> detachedChildCardIds,
        })>.success(
      (
        deleted: true,
        cascadedArchivedCardIds: res.value!.cascadedArchivedCardIds,
        clearedDependencyCardIds: res.value!.clearedDependencyCardIds,
        detachedChildCardIds: res.value!.detachedChildCardIds,
      ),
    );
  }

  /// Batch-deletes cards specified by [cardIds] and/or matching [states] (e.g. `[BoardCardState.done]`).
  Future<SyscallResult<BoardBatchDeleteResult>> batchDeleteCards({
    List<String>? cardIds,
    List<BoardCardState>? states,
    bool abandonChange = true,
    bool force = false,
  }) async {
    final targetIds = <String>[];
    final seen = <String>{};

    if (cardIds != null) {
      for (final rawId in cardIds) {
        final trimmed = rawId.trim();
        if (trimmed.isNotEmpty && seen.add(trimmed)) {
          targetIds.add(trimmed);
        }
      }
    }
    if (states != null && states.isNotEmpty) {
      final stateSet = states.toSet();
      final snapshot = await _stateStore.runTransaction((tx) async {
        return _stateStore.cards
            .where((c) => stateSet.contains(c.state))
            .map((c) => c.cardId)
            .toList(growable: false);
      });
      for (final id in snapshot) {
        if (seen.add(id)) {
          targetIds.add(id);
        }
      }
    }

    if (targetIds.isEmpty) {
      return SyscallResult<BoardBatchDeleteResult>.success(
        BoardBatchDeleteResult(
          deletedCardIds: const <String>[],
          failedCards: const <BoardBatchDeleteFailure>[],
        ),
      );
    }

    // Order targets so children and dependents are deleted before their parents/prerequisites.
    final orderedIds = await _stateStore.runTransaction((tx) async {
      return _dagInspector.orderCardIdsForBatchDeletion(targetIds);
    });

    final deletedIds = <String>[];
    final failedCards = <BoardBatchDeleteFailure>[];
    final cascadedArchived = <String>{};
    final clearedDeps = <String>{};
    final detachedChildren = <String>{};

    for (final id in orderedIds) {
      final existing = _stateStore.getCard(id);
      final effectiveAbandon =
          (existing != null && existing.state == BoardCardState.done)
              ? false
              : abandonChange;
      final res = await deleteLeafTask(
        id,
        abandonChange: effectiveAbandon,
        force: force,
        useLegacyTaskErrors: false,
      );
      if (res.ok) {
        deletedIds.add(id);
        cascadedArchived.addAll(res.value!.cascadedArchivedCardIds);
        clearedDeps.addAll(res.value!.clearedDependencyCardIds);
        detachedChildren.addAll(res.value!.detachedChildCardIds);
      } else {
        final err = res.error!;
        failedCards.add(
          BoardBatchDeleteFailure(
            cardId: id,
            code: err.code.codeName,
            reason: err.reason,
            message: err.message,
          ),
        );
      }
    }

    // Exclude already-deleted cards from auxiliary update sets.
    final deletedSet = deletedIds.toSet();
    clearedDeps.removeAll(deletedSet);
    detachedChildren.removeAll(deletedSet);

    return SyscallResult<BoardBatchDeleteResult>.success(
      BoardBatchDeleteResult(
        deletedCardIds: deletedIds,
        failedCards: failedCards,
        cascadedArchivedCardIds: cascadedArchived.toList(growable: false),
        clearedDependencyCardIds: clearedDeps.toList(growable: false),
        detachedChildCardIds: detachedChildren.toList(growable: false),
      ),
    );
  }

  /// Removes a leaf task/card, cleans up its isolated `jj workspace`, deletes its persisted
  /// record, and emits `BoardEventKind.cardDeleted` after releasing `_cardMutex` ([D-311], [D-905], [D-1323]).
  Future<
      SyscallResult<
          ({
            bool cleanedUp,
            String opId,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>> deleteLeafTask(
    String taskId, {
    bool abandonChange = false,
    bool force = false,
    bool useLegacyTaskErrors = true,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(taskId);
      if (card == null) {
        return SyscallResult<
            ({
              bool cleanedUp,
              String opId,
              List<String> cascadedArchivedCardIds,
              List<String> clearedDependencyCardIds,
              List<String> detachedChildCardIds,
            })>.failure(
          useLegacyTaskErrors
              ? CardMutationValidator.taskNotFound(taskId)
              : CardMutationValidator.cardNotFound(taskId),
        );
      }

      if (!force) {
        final descendantErr = _dagInspector.checkNoDescendants(taskId);
        if (descendantErr != null) {
          return SyscallResult<
              ({
                bool cleanedUp,
                String opId,
                List<String> cascadedArchivedCardIds,
                List<String> clearedDependencyCardIds,
                List<String> detachedChildCardIds,
              })>.failure(
            descendantErr,
          );
        }

        // Reject deletion when any active (non-terminal) card depends on this card ([D-1816]).
        final referencingCards = <String>[
          for (final other in _stateStore.cards)
            if (other.cardId != taskId &&
                !other.state.isTerminal &&
                other.dependsOnCardIds.contains(taskId))
              other.cardId,
        ];
        if (referencingCards.isNotEmpty) {
          return SyscallResult<
              ({
                bool cleanedUp,
                String opId,
                List<String> cascadedArchivedCardIds,
                List<String> clearedDependencyCardIds,
                List<String> detachedChildCardIds,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'REFERENCED_BY_DEPENDENT_CARDS',
              message:
                  'Cannot delete card "$taskId" while dependent card(s) still reference it: ${referencingCards.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': taskId,
                'referencingCardIds': referencingCards,
              },
            ),
          );
        }

        if (_stateStore.isCardActive(taskId)) {
          return SyscallResult<
              ({
                bool cleanedUp,
                String opId,
                List<String> cascadedArchivedCardIds,
                List<String> clearedDependencyCardIds,
                List<String> detachedChildCardIds,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'CARD_ACTIVE',
              message: 'Cannot delete card "$taskId" while a run is active.',
              recoverable: true,
            ),
          );
        }
      }

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final detachedChildIds = <String>[];
      final clearedDepIds = <String>[];

      if (force) {
        // Detach direct children and clear dependency references on surviving cards so
        // graph invariants remain valid after force deletion.
        final affectedIds = <String>{
          for (final other in _stateStore.cards)
            if (other.cardId != taskId &&
                (other.parentTaskId == taskId ||
                    other.dependsOnCardIds.contains(taskId)))
              other.cardId,
        };
        for (final otherId in affectedIds) {
          final other = _stateStore.getCard(otherId);
          if (other == null) continue;
          final hadParent = other.parentTaskId == taskId;
          final hadDep = other.dependsOnCardIds.contains(taskId);
          final updatedOther = other.copyWith(
            clearParentTaskId: hadParent,
            dependsOnCardIds: hadDep
                ? other.dependsOnCardIds.where((d) => d != taskId)
                : null,
            updatedAtUtc: nowUtc,
          );
          final saveRes = await tx.saveCard(
            updatedOther,
            buildEventOnCommit: (saved) => BoardEvent(
              kind: BoardEventKind.cardUpdated,
              cardId: otherId,
              card: saved,
              fromState: other.state,
              toState: saved.state,
              personaId: saved.assigneePersonaId,
              contextId: 'card:$otherId',
              runPhase: 'task',
              timestampUtc: nowUtc,
            ),
          );
          if (saveRes.ok && saveRes.value != null) {
            if (hadParent) detachedChildIds.add(otherId);
            if (hadDep) clearedDepIds.add(otherId);
          }
        }
      }

      // Never abandon an already-integrated mainline commit when deleting a done card.
      final effectiveAbandon = (card.state == BoardCardState.done &&
              card.integrationStatus.isSatisfiedForDependency)
          ? false
          : abandonChange;

      var cleanedUp = true;
      var opId = '';
      final jjDriver = useLegacyTaskErrors
          ? _stateStore.jjDriverForCardOrPrimary(card)
          : _stateStore.jjDriverForCard(card);
      if (!card.workspaceArchived &&
          jjDriver != null &&
          card.workspaceRoot.trim().isNotEmpty) {
        try {
          final cleanup = await jjDriver.removeTaskWorkspace(
            workspaceName: card.workspaceName,
            workspaceRoot: card.workspaceRoot,
            workingChangeId: card.workingChangeId,
            abandonChange: effectiveAbandon,
          );
          cleanedUp = cleanup.cleanedUp;
          opId = cleanup.opId;
        } on Object catch (e) {
          if (!force) rethrow;
          cleanedUp = false;
          stderr.writeln(
            '[workspace_task_ledger] Force-delete ignored workspace cleanup error for "$taskId": $e',
          );
        }
      }

      final delRes = await tx.deleteCardRecord(
        taskId,
        eventOnCommit: BoardEvent(
          kind: BoardEventKind.cardDeleted,
          cardId: taskId,
          fromState: card.state,
          personaId: card.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!delRes.ok) {
        return SyscallResult<
            ({
              bool cleanedUp,
              String opId,
              List<String> cascadedArchivedCardIds,
              List<String> clearedDependencyCardIds,
              List<String> detachedChildCardIds,
            })>.failure(
          delRes.error!,
        );
      }

      final cascadedArchivedIds = <String>[];
      if (!useLegacyTaskErrors &&
          _stateStore.autoArchiveOnIntegrated &&
          card.parentTaskId != null) {
        await tryAutoArchiveCardAndAncestorsLocked(
          tx,
          card.parentTaskId!,
          archivedIdsOut: cascadedArchivedIds,
        );
      }

      return SyscallResult<
          ({
            bool cleanedUp,
            String opId,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>.success(
        (
          cleanedUp: cleanedUp,
          opId: opId,
          cascadedArchivedCardIds:
              List<String>.unmodifiable(cascadedArchivedIds),
          clearedDependencyCardIds: List<String>.unmodifiable(clearedDepIds),
          detachedChildCardIds: List<String>.unmodifiable(detachedChildIds),
        ),
      );
    });
  }

  /// Archives a `done` card by reclaiming its isolated `jj workspace` while
  /// keeping its persisted card record ([D-905] §4.1(3), [D-1816]).
  Future<SyscallResult<BoardCard>> archiveCard(
    String cardId, {
    bool abandonChange = false,
  }) async {
    final res = await archiveCardWithCascade(
      cardId,
      abandonChange: abandonChange,
    );
    if (!res.ok) {
      return SyscallResult<BoardCard>.failure(res.error!);
    }
    return SyscallResult<BoardCard>.success(res.value!.card);
  }

  /// Archives a `done` card (when all descendants are already archived/deleted)
  /// and chains bottom-up ancestor auto-archiving ([D-1816]).
  Future<
      SyscallResult<
          ({
            BoardCard card,
            List<String> archivedCardIds,
            bool alreadyArchived,
          })>> archiveCardWithCascade(
    String cardId, {
    bool abandonChange = false,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(CardMutationValidator.cardNotFound(cardId));
      }
      if (card.state != BoardCardState.done) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'INVALID_BOARD_TRANSITION',
            message:
                'Card "$cardId" must be in state "done" before archiving its workspace (current: "${card.state.wireValue}").',
            recoverable: true,
          ),
        );
      }
      if (abandonChange) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'CANNOT_ABANDON_INTEGRATED_CHANGE',
            message:
                'Cannot set abandonChange=true when archiving a done card; mainline commits must be preserved.',
            recoverable: true,
          ),
        );
      }
      if (_stateStore.isCardActive(cardId)) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_ACTIVE',
            message: 'Cannot archive card "$cardId" while a run is active.',
            recoverable: true,
          ),
        );
      }

      if (card.workspaceArchived) {
        final jjDriver = _stateStore.jjDriverForCard(card);
        if (jjDriver != null &&
            card.workspaceRoot.trim().isNotEmpty &&
            Directory(card.workspaceRoot).existsSync()) {
          await jjDriver.removeTaskWorkspace(
            workspaceName: card.workspaceName,
            workspaceRoot: card.workspaceRoot,
            workingChangeId: card.workingChangeId,
            abandonChange: false,
          );
        }
        final cascaded = <String>[];
        if (card.parentTaskId != null) {
          await tryAutoArchiveCardAndAncestorsLocked(
            tx,
            card.parentTaskId!,
            archivedIdsOut: cascaded,
          );
        }
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.success(
          (
            card: _stateStore.getCard(cardId)!,
            archivedCardIds: List<String>.unmodifiable(cascaded),
            alreadyArchived: true,
          ),
        );
      }

      if (_dagInspector.hasUnarchivedDescendantsLocked(cardId)) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'HAS_UNARCHIVED_DESCENDANT_WORKSPACES',
            message:
                'Cannot archive card "$cardId" while unarchived descendant workspaces remain.',
            recoverable: true,
          ),
        );
      }

      final archiveRes = await _archiveCardLocked(
        tx,
        card,
        actorType: BoardActorType.human,
        actorId: 'human',
      );
      if (!archiveRes.ok) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(archiveRes.error!);
      }

      final archivedIds = <String>[cardId];
      if (card.parentTaskId != null) {
        await tryAutoArchiveCardAndAncestorsLocked(
          tx,
          card.parentTaskId!,
          archivedIdsOut: archivedIds,
        );
      }

      return SyscallResult<
          ({
            BoardCard card,
            List<String> archivedCardIds,
            bool alreadyArchived,
          })>.success(
        (
          card: _stateStore.getCard(cardId)!,
          archivedCardIds: List<String>.unmodifiable(archivedIds),
          alreadyArchived: false,
        ),
      );
    });
  }

  /// Re-evaluates the 6-condition auto-archive gate for a completed card.
  Future<void> tryAutoArchiveCompletedCard(String cardId) {
    return _stateStore.runTransaction((tx) async {
      await tryAutoArchiveCardAndAncestorsLocked(tx, cardId);
    });
  }

  /// Evaluates the 6-condition bottom-up auto-archive gate for [startCardId] and its ancestors.
  Future<void> tryAutoArchiveCardAndAncestorsLocked(
    LedgerTransaction tx,
    String startCardId, {
    List<String>? archivedIdsOut,
    JjDriver? overrideDriver,
    List<BoardEvent>? collectEventsInsteadOfEmit,
  }) async {
    String? cursor = startCardId;
    final visited = <String>{};
    while (cursor != null && visited.add(cursor)) {
      final c = _stateStore.getCard(cursor);
      if (c == null) {
        break;
      }
      // 6-condition AND gate ([D-1816]):
      // 1. !workspaceArchived && state == done
      if (c.workspaceArchived || c.state != BoardCardState.done) {
        break;
      }
      // 2. integrationStatus == integrated || skippedEmpty
      if (!c.integrationStatus.isSatisfiedForDependency) {
        break;
      }
      // 4. Kind: acceptance requires finalizerCommitId != null
      final header = c.parseAoDevHeader();
      if (header != null &&
          header.isAcceptance &&
          (c.finalizerCommitId == null ||
              c.finalizerCommitId!.trim().isEmpty)) {
        break;
      }
      // 5. !hasUnarchivedDescendantsLocked(c.cardId)
      if (_dagInspector.hasUnarchivedDescendantsLocked(c.cardId)) {
        break;
      }
      // 6. !isCardActive(c.cardId)
      if (_stateStore.isCardActive(c.cardId)) {
        break;
      }
      // 3. skippedEmpty OR workingChangeId/squashedChangeId present in mainline history
      if (c.integrationStatus != BoardIntegrationStatus.skippedEmpty) {
        final driver = overrideDriver ?? _stateStore.jjDriverForCard(c);
        if (driver == null) {
          break;
        }
        final effectiveChangeId = (c.squashedChangeId != null &&
                c.squashedChangeId!.trim().isNotEmpty)
            ? c.squashedChangeId!.trim()
            : c.workingChangeId.trim();
        if (!JjCliRunner.validJjChangeIdPattern.hasMatch(effectiveChangeId)) {
          break;
        }
        final reached = await driver.runSerialized(() async {
          final res = await driver.cliRunner.logJson(
            revset:
                '((::@- ~ root()) | (::@ ~ root())) & (change_id($effectiveChangeId) ~ root())',
            limit: 1,
            ignoreWorkingCopy: true,
          );
          return res.ok && res.value!.isNotEmpty;
        });
        if (!reached) {
          break;
        }
      }

      final archiveRes = await _archiveCardLocked(
        tx,
        c,
        actorType: BoardActorType.system,
        actorId: 'auto_integrator',
        overrideDriver: overrideDriver,
        collectEventsInsteadOfEmit: collectEventsInsteadOfEmit,
      );
      if (!archiveRes.ok) {
        break;
      }
      archivedIdsOut?.add(c.cardId);
      cursor = c.parentTaskId;
    }
  }

  /// Cleans up all registered workspaces in reverse insertion order.
  Future<void> disposeWorkspaces() {
    return _stateStore.runTransaction((tx) async {
      final reversedCards = _stateStore.cards.reversed;
      for (final card in reversedCards) {
        if (card.workspaceArchived || card.workspaceRoot.trim().isEmpty) {
          continue;
        }
        final driver = _stateStore.jjDriverForCardOrPrimary(card);
        await driver.removeTaskWorkspace(
          workspaceName: card.workspaceName,
          workspaceRoot: card.workspaceRoot,
          workingChangeId: card.workingChangeId,
          abandonChange: false,
        );
      }
    });
  }

  Future<void> dispose() async {
    if (_stateStore.persistWorkspacesOnDispose) {
      return;
    }
    await disposeWorkspaces();
  }

  Future<SyscallResult<BoardCard>> _archiveCardLocked(
    LedgerTransaction tx,
    BoardCard card, {
    required BoardActorType actorType,
    required String actorId,
    JjDriver? overrideDriver,
    List<BoardEvent>? collectEventsInsteadOfEmit,
  }) async {
    final jjDriver = overrideDriver ?? _stateStore.jjDriverForCard(card);
    var latestOpId = card.lastSyncedOpId;
    if (jjDriver != null && card.workspaceRoot.trim().isNotEmpty) {
      final cleanup = await jjDriver.removeTaskWorkspace(
        workspaceName: card.workspaceName,
        workspaceRoot: card.workspaceRoot,
        workingChangeId: card.workingChangeId,
        abandonChange: false,
      );
      if (cleanup.opId.isNotEmpty) {
        latestOpId = cleanup.opId;
      }
    }

    final nowUtc = _stateStore.clock().toUtc().toIso8601String();
    final updatedCard = card
        .copyWith(
          workspaceArchived: true,
          lastSyncedOpId: latestOpId,
          updatedAtUtc: nowUtc,
        )
        .withAppendedDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: actorType.wireValue,
            actorId: actorId,
            eventKind: BoardDiscussionEntry.eventKindWorkspaceArchived,
            fromState: card.state.wireValue,
            toState: card.state.wireValue,
            message:
                'Archived completed card workspace "${card.workspaceName}" (abandonChange=false).',
          ),
          updatedAtUtc: nowUtc,
        );
    final saveRes = await tx.saveCard(
      updatedCard,
      buildEventOnCommit: collectEventsInsteadOfEmit != null
          ? null
          : (saved) => BoardEvent(
                kind: BoardEventKind.cardWorkspaceArchived,
                cardId: card.cardId,
                card: saved,
                fromState: saved.state,
                toState: saved.state,
                personaId: saved.assigneePersonaId,
                contextId: 'card:${card.cardId}',
                runPhase: 'task',
                timestampUtc: nowUtc,
                details: <String, dynamic>{'workspaceName': saved.workspaceName},
              ),
    );
    if (saveRes.ok &&
        saveRes.value != null &&
        collectEventsInsteadOfEmit != null) {
      final saved = saveRes.value!;
      collectEventsInsteadOfEmit.add(
        BoardEvent(
          kind: BoardEventKind.cardWorkspaceArchived,
          cardId: card.cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:${card.cardId}',
          runPhase: 'task',
          timestampUtc: nowUtc,
          details: <String, dynamic>{'workspaceName': saved.workspaceName},
        ),
      );
    }
    return saveRes;
  }
}
