import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import 'board_events.dart';
import 'card_deletion_archive_service.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';

/// Startup 3-way reconciliation service (`store` vs `jj workspace list` vs host directories) ([D-1914]).
class BoardRestoreReconciler {
  const BoardRestoreReconciler({
    required LedgerStateStore stateStore,
    required CardDeletionArchiveService deletionArchiveService,
  })  : _stateStore = stateStore,
        _deletionArchiveService = deletionArchiveService;

  final LedgerStateStore _stateStore;
  final CardDeletionArchiveService _deletionArchiveService;

  /// Restores persisted cards from disk and non-destructively reconciles them
  /// with `jj workspace list` and host directories ([D-905] §4.3, [D-1323] §5).
  Future<List<BoardCard>> restoreAndReconcile({
    void Function(String filePath, String error)? onCorruptedFile,
  }) {
    return _stateStore.runTransaction((tx) async {
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final loaded = await _stateStore.store.loadAll(
        onCorruptedFile: onCorruptedFile,
      );

      final workingById = <String, BoardCard>{};
      final dirtyIds = <String>{};
      final quarantinedCorruptIds = <String>{};

      // Step 1: Demote `in_progress` cards to `paused` and preserve all other states.
      for (final card in loaded) {
        var copy = card;
        final isCorrupted =
            copy.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') == true;
        if (isCorrupted) {
          quarantinedCorruptIds.add(copy.cardId);
        }
        if (copy.state == BoardCardState.inProgress) {
          copy = copy
              .copyWith(
                state: BoardCardState.paused,
                updatedAtUtc: nowUtc,
              )
              .withAppendedDiscussion(
                BoardDiscussionEntry(
                  timestampUtc: nowUtc,
                  actorType: BoardActorType.system.wireValue,
                  actorId: 'kernel',
                  eventKind: 'transition',
                  fromState: BoardCardState.inProgress.wireValue,
                  toState: BoardCardState.paused.wireValue,
                  message: 'Demoted in_progress -> paused on daemon restart.',
                ),
              );
          dirtyIds.add(copy.cardId);
        }
        workingById[copy.cardId] = copy;
        _stateStore.absorbCardSeq(copy.cardId);
      }

      // Step 2: Register in parent -> child BFS topological order; isolate broken parent links/cycles.
      tx.resetIndexForRestore();

      final childrenByParent = <String, List<String>>{};
      final queue = Queue<String>();
      final registeredIds = <String>{};

      for (final card in workingById.values) {
        final parentId = card.parentTaskId;
        if (parentId == null) {
          queue.add(card.cardId);
        } else if (workingById.containsKey(parentId)) {
          (childrenByParent[parentId] ??= <String>[]).add(card.cardId);
        }
      }

      final orderedForRegistration = <BoardCard>[];
      while (queue.isNotEmpty) {
        final currentId = queue.removeFirst();
        if (!registeredIds.add(currentId)) {
          continue;
        }
        final card = workingById[currentId]!;
        orderedForRegistration.add(card);
        final children = childrenByParent[currentId];
        if (children != null) {
          for (final childId in children) {
            if (!registeredIds.contains(childId)) {
              queue.add(childId);
            }
          }
        }
      }

      // Register valid DAG cards into the single `_cards` + `_childrenByParent` index.
      for (final card in orderedForRegistration) {
        tx.putRestoredCardInMemory(
          card,
          indexParentEdge: !quarantinedCorruptIds.contains(card.cardId),
        );
      }

      // Any card not reached by BFS has either a missing parent or a cycle.
      for (final card in workingById.values) {
        if (registeredIds.contains(card.cardId)) {
          continue;
        }
        var updated = card;
        if (!quarantinedCorruptIds.contains(card.cardId) &&
            card.state != BoardCardState.failed) {
          updated = card.copyWith(
            state: BoardCardState.blocked,
            diagnosticReason: 'BROKEN_PARENT_LINK',
            updatedAtUtc: nowUtc,
          );
          dirtyIds.add(card.cardId);
        }
        tx.putRestoredCardInMemory(updated, indexParentEdge: false);
      }

      // Step 3: Group active cards (`state != done && state != failed`) by targetWorkspaceDir
      // and reconcile against `jj workspace list` and host directories.
      final groupedByRepo = <String, List<BoardCard>>{};
      final displayTargetByKey = <String, String>{};
      for (final card in _stateStore.cards) {
        if (card.workspaceArchived ||
            card.state == BoardCardState.done ||
            card.state == BoardCardState.failed) {
          continue;
        }
        if (card.diagnosticReason == 'BROKEN_PARENT_LINK') {
          continue;
        }
        final targetDir = card.targetWorkspaceDir.trim().isNotEmpty
            ? p.normalize(p.absolute(card.targetWorkspaceDir))
            : _stateStore.defaultTargetWorkspaceDir;
        final key = Platform.isWindows ? targetDir.toLowerCase() : targetDir;
        displayTargetByKey[key] = targetDir;
        (groupedByRepo[key] ??= <BoardCard>[]).add(card);
      }

      for (final entry in groupedByRepo.entries) {
        final targetDir = displayTargetByKey[entry.key]!;
        final repoCards = entry.value;
        final identityRes = JjRepositoryIdentity.tryResolve(targetDir);
        if (!identityRes.ok) {
          // Case C: target repository itself is missing or not a .jj repo.
          for (final card in repoCards) {
            tx.putRestoredCardInMemory(
              card.copyWith(
                state: BoardCardState.blocked,
                diagnosticReason: 'WORKSPACE_MISSING_ON_RESTORE',
                updatedAtUtc: nowUtc,
              ),
              indexParentEdge: false,
            );
            dirtyIds.add(card.cardId);
          }
          continue;
        }

        final jjDriver = _stateStore.jjDriverForRepo(identityRes.value!);
        final listRes = await jjDriver.listWorkspaces();
        final wsByName = <String, Map<String, dynamic>>{};
        if (listRes.ok && listRes.value != null) {
          for (final row in listRes.value!) {
            final name = (row['name'] as String?)?.trim();
            if (name != null && name.isNotEmpty) {
              wsByName[name] = row;
            }
          }
        }

        for (final card in repoCards) {
          final wsInfo = wsByName[card.workspaceName];
          final dirExists = card.workspaceRoot.trim().isNotEmpty &&
              Directory(card.workspaceRoot).existsSync();

          if (wsInfo != null && dirExists) {
            // Case A: Registered in `jj workspace list` AND host directory exists.
            if (Directory(p.join(card.workspaceRoot, '.jj')).existsSync()) {
              await jjDriver.updateStaleWorkspace(
                repositoryPath: card.workspaceRoot,
              );
            }
            var updated = card;
            var changed = false;
            final wsChangeId = (wsInfo['change_id'] as String?)?.trim() ?? '';
            final wsCommitId = (wsInfo['commit_id'] as String?)?.trim() ?? '';
            if (wsChangeId.isNotEmpty && wsChangeId != updated.workingChangeId) {
              updated = updated.copyWith(workingChangeId: wsChangeId);
              changed = true;
            }
            if (wsCommitId.isNotEmpty && wsCommitId != updated.commitId) {
              updated = updated.copyWith(commitId: wsCommitId);
              changed = true;
            }

            if (updated.workingChangeId.isNotEmpty) {
              final conflictRes = await jjDriver.inspectConflictsNonDestructive(
                rev: updated.workingChangeId,
                repositoryPath: updated.workspaceRoot,
                namespaceOverride:
                    VfsNamespace(workspaceHostRoot: updated.workspaceRoot),
              );
              if (conflictRes.ok && conflictRes.value != null) {
                final info = conflictRes.value!;
                final inspectedCommit =
                    (info['commitId'] as String?)?.trim() ?? '';
                final hasConflicts = info['hasConflicts'] == true;
                final files =
                    (info['files'] as List<dynamic>).cast<String>();
                if (inspectedCommit.isNotEmpty &&
                    inspectedCommit != updated.commitId) {
                  updated = updated.copyWith(commitId: inspectedCommit);
                  changed = true;
                }
                if (updated.hasConflicts != hasConflicts ||
                    !CardMutationValidator.stringListsEqual(
                      updated.conflictedFiles,
                      files,
                    )) {
                  updated = updated.copyWith(
                    hasConflicts: hasConflicts,
                    conflictedFiles: List<String>.from(files),
                  );
                  changed = true;
                }
                if (hasConflicts && updated.state != BoardCardState.conflict) {
                  updated = updated.copyWith(state: BoardCardState.conflict);
                  changed = true;
                }
              }
            }

            if (changed) {
              tx.putRestoredCardInMemory(
                updated.copyWith(updatedAtUtc: nowUtc),
                indexParentEdge: false,
              );
              dirtyIds.add(card.cardId);
            }
          } else {
            // Case B: Host workspace directory or registration missing; try auto-reattach if change survives.
            var reattached = false;
            if (card.workingChangeId.trim().isNotEmpty &&
                card.workspaceRoot.trim().isNotEmpty) {
              final reattachRes = await jjDriver.reattachNamedWorkspace(
                workspaceName: card.workspaceName,
                workspaceRoot: card.workspaceRoot,
                targetChangeId: card.workingChangeId,
              );
              if (reattachRes.ok && reattachRes.value != null) {
                final ws = reattachRes.value!;
                var updated = card.copyWith(
                  workingChangeId: ws.workingChangeId,
                  commitId: ws.commitId,
                  lastSyncedOpId: ws.currentOpId.isNotEmpty
                      ? ws.currentOpId
                      : card.lastSyncedOpId,
                  diagnosticReason:
                      card.diagnosticReason == 'WORKSPACE_MISSING_ON_RESTORE'
                          ? null
                          : card.diagnosticReason,
                );
                final conflictRes = await jjDriver.inspectWorkspaceRevision(
                  target: JjWorkspaceTarget(
                    id: updated.cardId,
                    workspaceRoot: updated.workspaceRoot,
                    workingChangeId: updated.workingChangeId,
                    commitId: updated.commitId,
                  ),
                );
                if (conflictRes.ok && conflictRes.value != null) {
                  final info = conflictRes.value!;
                  final hasConflicts = info.hasConflicts;
                  final files = List<String>.from(info.conflictedFiles);
                  updated = updated.copyWith(
                    commitId: info.commitId.isNotEmpty
                        ? info.commitId
                        : updated.commitId,
                    hasConflicts: hasConflicts,
                    conflictedFiles: files,
                    state: (hasConflicts &&
                            updated.state != BoardCardState.conflict)
                        ? BoardCardState.conflict
                        : updated.state,
                  );
                }
                tx.putRestoredCardInMemory(
                  updated.copyWith(updatedAtUtc: nowUtc),
                  indexParentEdge: false,
                );
                dirtyIds.add(card.cardId);
                reattached = true;
              }
            }

            if (!reattached) {
              // Case C: Change or workspace cannot be recovered -> isolate as blocked.
              tx.putRestoredCardInMemory(
                card.copyWith(
                  state: BoardCardState.blocked,
                  diagnosticReason: 'WORKSPACE_MISSING_ON_RESTORE',
                  updatedAtUtc: nowUtc,
                ),
                indexParentEdge: false,
              );
              dirtyIds.add(card.cardId);
            }
          }
        }
      }

      // Step 3.5: Reconcile interrupted `integrating` or legacy `not_integrated` `done` cards
      // without automatically re-running mainline merge ([D-1812], [D-1816]).
      final recoveredIntegratedCardIds = <String>[];
      final doneSnapshot = _stateStore.cards;
      for (final card in doneSnapshot) {
        if (card.workspaceArchived || card.state != BoardCardState.done) {
          continue;
        }
        if (card.integrationStatus != BoardIntegrationStatus.integrating &&
            card.integrationStatus != BoardIntegrationStatus.notIntegrated) {
          continue;
        }
        final jjDriver = _stateStore.jjDriverForCard(card);
        if (jjDriver == null) {
          continue;
        }

        final isIntegrating =
            card.integrationStatus == BoardIntegrationStatus.integrating;
        String? mainlineHitCommit;
        if (card.workingChangeId.trim().isNotEmpty &&
            JjCliRunner.validJjChangeIdPattern
                .hasMatch(card.workingChangeId.trim())) {
          final wc = card.workingChangeId.trim();
          final reachRes = await jjDriver.runSerialized(() async {
            final cli = jjDriver.cliRunner;
            final anc = await cli.logJson(
              revset: '(::@- ~ root()) & (change_id($wc) ~ root())',
              limit: 1,
              ignoreWorkingCopy: true,
            );
            if (anc.ok && anc.value!.isNotEmpty) {
              return (anc.value!.first['commit_id'] as String?)?.trim();
            }
            final head = await cli.logJson(
              revset: '@',
              limit: 1,
              ignoreWorkingCopy: true,
            );
            final parents = (head.ok && head.value!.isNotEmpty)
                ? (head.value!.first['parents'] as List? ?? const <Object?>[])
                : const <Object?>[];
            if (parents.length >= 2) {
              final mergeAnc = await cli.logJson(
                revset: '(::@ ~ root()) & (change_id($wc) ~ root())',
                limit: 1,
                ignoreWorkingCopy: true,
              );
              if (mergeAnc.ok && mergeAnc.value!.isNotEmpty) {
                return (mergeAnc.value!.first['commit_id'] as String?)?.trim();
              }
            }
            return null;
          });
          mainlineHitCommit = reachRes;
        }

        if (isIntegrating) {
          final header = card.parseAoDevHeader();
          var acceptanceFinalized = true;
          if (header != null && header.isAcceptance) {
            final statusFile = File(
              p.joinAll(<String>[
                jjDriver.workspaceHostRoot,
                ...header.planDir.split('/'),
                '90_status.md',
              ]),
            );
            final statusDoneOnDisk = statusFile.existsSync() &&
                RegExp(r'^(?:-\s*)?state:\s*done\b', multiLine: true)
                    .hasMatch(await statusFile.readAsString());
            acceptanceFinalized = statusDoneOnDisk &&
                (card.finalizerCommitId != null &&
                    card.finalizerCommitId!.trim().isNotEmpty);
          }

          if (mainlineHitCommit != null &&
              mainlineHitCommit.isNotEmpty &&
              acceptanceFinalized) {
            final converged = card
                .copyWith(
                  integrationStatus: BoardIntegrationStatus.integrated,
                  integratedCommitId: mainlineHitCommit,
                  integratedAtUtc: card.integratedAtUtc ?? nowUtc,
                  integratedBy: card.integratedBy ?? 'system:restore_reconcile',
                  updatedAtUtc: nowUtc,
                )
                .withAppendedDiscussion(
                  BoardDiscussionEntry(
                    timestampUtc: nowUtc,
                    actorType: BoardActorType.system.wireValue,
                    actorId: 'kernel',
                    eventKind: BoardDiscussionEntry.eventKindIntegrated,
                    fromState: card.state.wireValue,
                    toState: card.state.wireValue,
                    message:
                        'Converged interrupted integration on restart (commit=$mainlineHitCommit).',
                  ),
                  updatedAtUtc: nowUtc,
                );
            tx.putRestoredCardInMemory(converged, indexParentEdge: false);
            dirtyIds.add(card.cardId);
            recoveredIntegratedCardIds.add(card.cardId);
          } else {
            final prompt = PendingInputPrompt(
              question:
                  '本流統合処理がデーモン再起動により中断されました。状態を確認のうえ再統合 (retry_integrate) を実行してください。',
              options: const <String>['再統合を実行する'],
              contextSummary:
                  'Card "${card.cardId}" was in integration_status=integrating on restart.',
              escalationReason:
                  PendingInputPrompt.reasonIntegrationInterruptedOnRestart,
              requestedAtUtc: nowUtc,
            );
            final evalRes = BoardStateMachine.evaluateTransition(
              card: card,
              toState: BoardCardState.needsInput,
              actorType: BoardActorType.system,
              actorPersonaId: 'kernel',
              comment:
                  'Mainline integration was interrupted by daemon restart.',
              pendingInput: prompt,
              nowUtc: _stateStore.clock(),
            );
            if (evalRes.ok) {
              final escalated = evalRes.value!.card.copyWith(
                integrationStatus: BoardIntegrationStatus.failed,
                diagnosticReason:
                    PendingInputPrompt.reasonIntegrationInterruptedOnRestart,
                updatedAtUtc: nowUtc,
              );
              tx.putRestoredCardInMemory(escalated, indexParentEdge: false);
              dirtyIds.add(card.cardId);
            }
          }
        } else if (mainlineHitCommit != null && mainlineHitCommit.isNotEmpty) {
          // Legacy `done` card whose working change is already in mainline history.
          final converged = card.copyWith(
            integrationStatus: BoardIntegrationStatus.integrated,
            integratedCommitId: mainlineHitCommit,
            integratedAtUtc: card.integratedAtUtc ?? nowUtc,
            integratedBy: card.integratedBy ?? 'system:restore_reconcile',
            updatedAtUtc: nowUtc,
          );
          tx.putRestoredCardInMemory(converged, indexParentEdge: false);
          dirtyIds.add(card.cardId);
        }
      }

      // Step 4: Persist dirty non-corrupted cards (suppress onCardStateChanged on startup demotion).
      for (final cardId in dirtyIds) {
        if (quarantinedCorruptIds.contains(cardId)) {
          // Preserve corrupted disk file untouched for human inspection ([D-903] §2.3).
          continue;
        }
        final card = _stateStore.getCard(cardId);
        if (card == null) {
          continue;
        }
        await tx.saveCard(
          card,
          indexParentEdge: false,
          suppressStateChangeHook: true,
        );
      }

      if (_stateStore.autoArchiveOnIntegrated &&
          recoveredIntegratedCardIds.isNotEmpty) {
        final discardedEvents = <BoardEvent>[];
        for (final recId in recoveredIntegratedCardIds) {
          await _deletionArchiveService.tryAutoArchiveCardAndAncestorsLocked(
            tx,
            recId,
            collectEventsInsteadOfEmit: discardedEvents,
          );
        }
      }

      _stateStore.isRestored = true;
      return _stateStore.cards;
    });
  }
}
