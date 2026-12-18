import 'dart:io';

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../domain/stacked_task.dart';
import '../jj/kanban_workspace_paths.dart';
import 'board_dag_inspector.dart';
import 'board_events.dart';
import 'board_ledger_models.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';

/// Stacked Changes task projection, working-copy snapshot, and BFS cascade service ([D-1914]).
class StackedCascadeService {
  const StackedCascadeService({
    required LedgerStateStore stateStore,
    required BoardDagInspector dagInspector,
  })  : _stateStore = stateStore,
        _dagInspector = dagInspector;

  final LedgerStateStore _stateStore;
  final BoardDagInspector _dagInspector;

  /// Projects [card] into a [StackedTaskNode] snapshot preserving transient `activePid`.
  StackedTaskNode toTaskNode(BoardCard card) =>
      card.toStackedTaskNode(activePid: _stateStore.activePidByTaskId[card.cardId]);

  /// Projects the card identified by [taskId] to a [StackedTaskNode], or `null` if absent.
  StackedTaskNode? getTaskNode(String taskId) {
    final card = _stateStore.getCard(taskId);
    return card == null ? null : toTaskNode(card);
  }

  JjWorkspaceTarget _cardToWorkspaceTarget(BoardCard card) => JjWorkspaceTarget(
        id: card.cardId,
        workspaceRoot: card.workspaceRoot,
        workingChangeId: card.workingChangeId,
        commitId: card.commitId,
      );

  StackedCascadeTaskResult _statusToCascadeResult(
    BoardCard? card,
    JjWorkspaceRevisionStatus status,
  ) {
    final stacked = card?.state.toStackedTaskState() ??
        StackedTaskState.todo;
    final nextState = status.hasConflicts
        ? StackedTaskState.conflict
        : (stacked == StackedTaskState.conflict
            ? StackedTaskState.todo
            : stacked);
    return StackedCascadeTaskResult(
      taskId: status.id.isNotEmpty ? status.id : (card?.cardId ?? ''),
      workingChangeId: status.workingChangeId,
      commitId: status.commitId.isNotEmpty
          ? status.commitId
          : (card?.commitId ?? ''),
      hasConflicts: status.hasConflicts,
      conflictedFiles: List<String>.from(status.conflictedFiles),
      state: nextState.wireValue,
    );
  }

  Future<SyscallResult<StackedCascadeTaskResult>> _inspectCardRevision(
    JjDriver driver,
    BoardCard card,
  ) async {
    final res = await driver.inspectWorkspaceRevision(
      target: _cardToWorkspaceTarget(card),
    );
    if (!res.ok) {
      return SyscallResult<StackedCascadeTaskResult>.failure(res.error!);
    }
    return SyscallResult<StackedCascadeTaskResult>.success(
      _statusToCascadeResult(card, res.value!),
    );
  }

  /// All registered cards projected as [StackedTaskNode]s in insertion order.
  List<StackedTaskNode> get allTaskNodes =>
      _stateStore.cards.map(toTaskNode).toList(growable: false);

  /// All root cards projected as [StackedTaskNode]s.
  List<StackedTaskNode> get rootTaskNodes =>
      _stateStore.rootCards.map(toTaskNode).toList(growable: false);

  /// Clears transient `activePid` for [taskId] without modifying card state.
  void clearActivePid(String taskId) {
    _stateStore.activePidByTaskId.remove(taskId);
  }

  /// Forward-locked working-copy snapshot + automatic stacked descendant cascade for
  /// `HostFsDriver` / `Win32JobExecDriver` ([D-1323] §2).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopyAndCascadeForPcb(
    ProcessControlBlock pcb,
    JjDriver jjDriver,
  ) {
    return _stateStore.runTransaction((tx) async {
      final snapRes = await jjDriver.syncWorkingCopySnapshotForPcb(pcb);
      if (!snapRes.ok) {
        return snapRes;
      }
      final auditInfo = snapRes.value!;
      final changeId = auditInfo.jjChangeId ?? '';
      if (changeId.isNotEmpty) {
        final card = _stateStore.findCardByWorkingChangeId(changeId);
        if (card != null &&
            card.diagnosticReason != 'BROKEN_PARENT_LINK' &&
            card.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') != true) {
          await syncCardAndCascadeLocked(
            tx,
            card.cardId,
            alreadySnapshottedOpId: auditInfo.jjOpId ?? '',
            overrideDriver: jjDriver,
            requireCardRepo: false,
          );
        }
      }
      return SyscallResult<JjAuditInfo>.success(auditInfo);
    });
  }

  /// Refreshes commit/conflict metadata for all non-archived cards and returns
  /// their [StackedTaskNode] projections (`stack_list` / `sys_task_stack(action: "list")`).
  Future<SyscallResult<List<StackedTaskNode>>> listTasksRefreshed() {
    return _stateStore.runTransaction((tx) async {
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final ids = _stateStore.cards.map((c) => c.cardId).toList(growable: false);
      for (final id in ids) {
        final card = _stateStore.getCard(id);
        if (card == null ||
            card.workspaceArchived ||
            card.workingChangeId.isEmpty ||
            card.diagnosticReason == 'BROKEN_PARENT_LINK' ||
            card.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') == true) {
          continue;
        }
        final driver = _stateStore.jjDriverForCardOrPrimary(card);
        final metaRes = await _inspectCardRevision(driver, card);
        if (!metaRes.ok) {
          return SyscallResult<List<StackedTaskNode>>.failure(metaRes.error!);
        }
        final updated = _applyCascadeMetaToCard(
          card: card,
          meta: metaRes.value!,
          nowUtc: nowUtc,
        );
        if (updated != null) {
          final saveRes = await tx.saveCard(
            updated,
            buildEventOnCommit: (saved) => BoardEvent(
              kind: BoardEventKind.cardUpdated,
              cardId: id,
              card: saved,
              toState: saved.state,
              personaId: saved.assigneePersonaId,
              contextId: 'card:$id',
              runPhase: 'task',
              timestampUtc: nowUtc,
            ),
          );
          if (!saveRes.ok) {
            return SyscallResult<List<StackedTaskNode>>.failure(saveRes.error!);
          }
        }
      }
      return SyscallResult<List<StackedTaskNode>>.success(allTaskNodes);
    });
  }

  /// Focuses a task, optionally updating `state`, `assignedModel`, or `assignedReasoningEffort`,
  /// refreshes commit/conflict metadata, persists to `store`, and returns its diff (`action: "focus"`).
  Future<SyscallResult<({StackedTaskNode task, String diff})>> focusTask({
    required String taskId,
    String? state,
    String? model,
    String? reasoningEffort,
    bool hasReasoningEffort = false,
  }) {
    return _stateStore.runTransaction((tx) async {
      final existing = _stateStore.getCard(taskId);
      if (existing == null) {
        return SyscallResult<({StackedTaskNode task, String diff})>.failure(
          CardMutationValidator.taskNotFound(taskId),
        );
      }

      // Strict zero-side-effect parameter validation before any mutation or VCS call.
      StackedTaskState? parsedState;
      if (state != null && state.trim().isNotEmpty) {
        parsedState = StackedTaskState.tryParse(state);
        if (parsedState == null) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_TASK_STATE',
              message: 'Unknown StackedTaskState "$state".',
              recoverable: true,
            ),
          );
        }
      }

      final shouldUpdateModel = model != null && model.trim().isNotEmpty;
      final shouldUpdateEffort = hasReasoningEffort || reasoningEffort != null;
      final modelEffortRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset:
            shouldUpdateModel ? model : CardMutationValidator.unset,
        rawEffortOrUnset:
            shouldUpdateEffort ? reasoningEffort : CardMutationValidator.unset,
        reasoningEffortFieldName: 'reasoningEffort',
      );
      if (!modelEffortRes.ok) {
        return SyscallResult<({StackedTaskNode task, String diff})>.failure(
          modelEffortRes.error!,
        );
      }
      final normalizedModel = shouldUpdateModel
          ? modelEffortRes.value!.canonicalModel as String?
          : null;
      final nextEffort = shouldUpdateEffort
          ? modelEffortRes.value!.canonicalEffort as ReasoningEffort?
          : null;

      final driver = _stateStore.jjDriverForCardOrPrimary(existing);
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      var candidate = existing;
      var mutated = false;

      if (parsedState != null) {
        final nextBoardState = _resolveBoardStateFromLegacy(
          existing.state,
          parsedState,
        );
        candidate = candidate.copyWith(state: nextBoardState);
        mutated = true;
      }
      if (normalizedModel != null) {
        candidate = candidate.copyWith(assignedModel: normalizedModel);
        mutated = true;
      }
      if (shouldUpdateEffort) {
        candidate = candidate.copyWith(assignedReasoningEffort: nextEffort);
        mutated = true;
      }

      if (!candidate.workspaceArchived &&
          candidate.workspaceRoot.trim().isNotEmpty &&
          Directory(candidate.workspaceRoot).existsSync()) {
        final metaRes = await _inspectCardRevision(driver, candidate);
        if (!metaRes.ok) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            metaRes.error!,
          );
        }
        final withMeta = _applyCascadeMetaToCard(
          card: candidate,
          meta: metaRes.value!,
          nowUtc: nowUtc,
        );
        if (withMeta != null) {
          candidate = withMeta;
          mutated = true;
        } else if (mutated) {
          candidate = candidate.copyWith(updatedAtUtc: nowUtc);
        }
      } else if (mutated) {
        candidate = candidate.copyWith(updatedAtUtc: nowUtc);
      }

      if (mutated) {
        final saveRes = await tx.saveCard(
          candidate,
          buildEventOnCommit: (saved) => BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: taskId,
            card: saved,
            toState: saved.state,
            personaId: saved.assigneePersonaId,
            contextId: 'card:$taskId',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
        if (!saveRes.ok) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            saveRes.error!,
          );
        }
      }

      final latestNode = toTaskNode(_stateStore.getCard(taskId)!);
      final diffRes = await driver.diffTargetWithFallback(
        workspaceRoot: latestNode.workspaceRoot,
        workingChangeId: latestNode.workingChangeId,
        commitId: latestNode.commitId,
      );
      if (!diffRes.ok) {
        return SyscallResult<({StackedTaskNode task, String diff})>.failure(
          diffRes.error!,
        );
      }

      return SyscallResult<({StackedTaskNode task, String diff})>.success(
        (task: latestNode, diff: diffRes.value!),
      );
    });
  }

  /// Atomically validates and updates card/task metadata on the single ledger ([D-1323]).
  Future<SyscallResult<BoardCard>> updateTaskMetadata({
    required String taskId,
    String? title,
    String? description,
    String? assignedModel,
    bool hasReasoningEffort = false,
    ReasoningEffort? assignedReasoningEffort,
    StackedTaskState? stackedState,
    BoardCardState? explicitBoardState,
    String? workingChangeId,
    Pid? activePid,
    bool clearActivePid = false,
    String? actorPersonaId,
    bool isMutatingEdit = false,
  }) {
    return _stateStore.runTransaction((tx) async {
      final existing = _stateStore.getCard(taskId);
      if (existing == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.taskNotFound(taskId),
        );
      }

      String? nextTitle;
      if (title != null) {
        final trimmed = title.trim();
        if (trimmed.isNotEmpty) {
          nextTitle = trimmed;
        }
      }

      String? normalizedModel;
      if (assignedModel != null) {
        final parsed = ModelIdentifier.parse(assignedModel.trim());
        if (!parsed.ok) {
          return SyscallResult<BoardCard>.failure(parsed.error!);
        }
        normalizedModel = parsed.value!.canonicalId;
      }

      final BoardCardState nextState;
      if (explicitBoardState != null) {
        nextState = explicitBoardState;
      } else if (stackedState != null) {
        nextState = _resolveBoardStateFromLegacy(existing.state, stackedState);
      } else {
        nextState = existing.state;
      }

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      var updated = existing.copyWith(
        title: nextTitle ?? existing.title,
        description: description ?? existing.description,
        workingChangeId:
            (workingChangeId != null && workingChangeId.trim().isNotEmpty)
                ? workingChangeId.trim()
                : existing.workingChangeId,
        assignedModel: normalizedModel ?? existing.assignedModel,
        assignedReasoningEffort: hasReasoningEffort
            ? assignedReasoningEffort
            : existing.assignedReasoningEffort,
        state: nextState,
        updatedAtUtc: nowUtc,
      );

      final cleanActor = CardMutationValidator.normalizeOptional(actorPersonaId);
      if (isMutatingEdit &&
          cleanActor != null &&
          cleanActor.toLowerCase() != 'human') {
        updated = updated
            .withRecordedImplementer(cleanActor, updatedAtUtc: nowUtc)
            .card;
      }

      final saveRes = await tx.saveCard(
        updated,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: taskId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      if (clearActivePid) {
        _stateStore.activePidByTaskId.remove(taskId);
      } else if (activePid != null) {
        _stateStore.activePidByTaskId[taskId] = activePid;
      }
      return SyscallResult<BoardCard>.success(saved);
    });
  }

  /// Marks [taskId] as running under [activePid] at the start of a `boundTask` turn ([D-1323]).
  Future<SyscallResult<StackedTaskNode>> beginBoundTaskTurn({
    required String taskId,
    required Pid activePid,
  }) async {
    final res = await updateTaskMetadata(
      taskId: taskId,
      explicitBoardState: BoardCardState.inProgress,
      activePid: activePid,
    );
    if (!res.ok) {
      return SyscallResult<StackedTaskNode>.failure(res.error!);
    }
    return SyscallResult<StackedTaskNode>.success(toTaskNode(res.value!));
  }

  /// Finalizes a `boundTask` turn by clearing transient `activePid` and persisting the
  /// resulting state on the single ledger ([D-1323]).
  Future<SyscallResult<StackedTaskNode>> finishBoundTaskTurn({
    required String taskId,
    BoardCardState? nextBoardState,
    String? actorPersonaId,
  }) async {
    final res = await updateTaskMetadata(
      taskId: taskId,
      explicitBoardState: nextBoardState,
      clearActivePid: true,
      actorPersonaId: actorPersonaId,
    );
    if (!res.ok) {
      return SyscallResult<StackedTaskNode>.failure(res.error!);
    }
    return SyscallResult<StackedTaskNode>.success(toTaskNode(res.value!));
  }

  /// Edits a file inside [taskId]'s workspace with VFS boundary + optional CAS check,
  /// then atomically snapshots, persists, and cascades `rebase`/`update-stale` in BFS order ([D-311], [D-1323]).
  Future<SyscallResult<TaskCascadeOutcome>> editTaskFileAndCascade({
    required String taskId,
    required String relativePath,
    required String content,
    String? expectedSha256,
    String? actorPersonaId,
  }) {
    final cleanRel = relativePath.replaceAll('\\', '/').trim();
    if (cleanRel.isEmpty) {
      return Future<SyscallResult<TaskCascadeOutcome>>.value(
        const SyscallResult<TaskCascadeOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "relativePath" must be a non-empty path.',
            recoverable: true,
          ),
        ),
      );
    }

    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(taskId);
      if (card == null) {
        return SyscallResult<TaskCascadeOutcome>.failure(
          CardMutationValidator.taskNotFound(taskId),
        );
      }

      final virtualPath =
          cleanRel.startsWith('/workspace/') ? cleanRel : '/workspace/$cleanRel';
      final taskNs = VfsNamespace(workspaceHostRoot: card.workspaceRoot);
      final fsDriver = HostFsDriver(namespace: taskNs);
      final writeRes = await fsDriver.writeFile(
        path: virtualPath,
        content: content,
        expectedSha256: expectedSha256,
        namespaceOverride: taskNs,
      );
      if (!writeRes.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(writeRes.error!);
      }

      final cascadeRes = await syncCardAndCascadeLocked(
        tx,
        taskId,
        actorPersonaId: actorPersonaId,
        isMutatingEdit: true,
        requireCardRepo: false,
      );
      if (!cascadeRes.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(cascadeRes.error!);
      }
      final boardCascade = cascadeRes.value!;
      return SyscallResult<TaskCascadeOutcome>.success(
        TaskCascadeOutcome(
          task: toTaskNode(boardCascade.card),
          cascaded: boardCascade.cascadedCards
              .map(_cardToCascadeResult)
              .toList(growable: false),
          opId: boardCascade.opId,
        ),
      );
    });
  }

  /// Squashes [taskId]'s working change into its parent and cascades
  /// `update-stale` across descendants, marking [taskId] as [BoardCardState.done].
  Future<SyscallResult<TaskCascadeOutcome>> squashTaskAndCascade({
    required String taskId,
    String? message,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(taskId);
      if (card == null) {
        return SyscallResult<TaskCascadeOutcome>.failure(
          CardMutationValidator.taskNotFound(taskId),
        );
      }
      final jjDriver = _stateStore.jjDriverForCardOrPrimary(card);
      final descendants = _dagInspector.descendantsInTopologicalOrder(taskId);
      final targets =
          descendants.map(_cardToWorkspaceTarget).toList(growable: false);
      final res = await jjDriver.squashWorkspaceAndCascade(
        target: _cardToWorkspaceTarget(card),
        descendants: targets,
        message: message,
      );
      if (!res.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(res.error!);
      }
      final payload = res.value!;
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final parentMeta = _statusToCascadeResult(card, payload.primary);
      var updatedParent = _applyCascadeMetaToCard(
            card: card,
            meta: parentMeta,
            opId: payload.opId,
            nowUtc: nowUtc,
            forceUpdate: true,
            clearCascadeDiagnostic: true,
          ) ??
          card.copyWith(updatedAtUtc: nowUtc);
      updatedParent = updatedParent.copyWith(
        workingChangeId: payload.primary.workingChangeId.isNotEmpty
            ? payload.primary.workingChangeId
            : updatedParent.workingChangeId,
        state: BoardCardState.done,
      );
      final parentSave = await tx.saveCard(
        updatedParent,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: taskId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!parentSave.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(parentSave.error!);
      }
      final savedParent = parentSave.value!;

      final cascadedCards = <BoardCard>[];
      for (var i = 0;
          i < payload.cascaded.length && i < descendants.length;
          i++) {
        final descendant = descendants[i];
        final descCard = _stateStore.getCard(descendant.cardId);
        if (descCard == null) {
          continue;
        }
        final meta = _statusToCascadeResult(descCard, payload.cascaded[i]);
        final updatedDesc = _applyCascadeMetaToCard(
              card: descCard,
              meta: meta,
              opId: payload.opId,
              nowUtc: nowUtc,
              forceUpdate: true,
              clearCascadeDiagnostic: true,
            ) ??
            descCard.copyWith(updatedAtUtc: nowUtc);
        final savedDesc = await tx.saveCard(
          updatedDesc,
          buildEventOnCommit: (saved) => BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: saved.cardId,
            card: saved,
            toState: saved.state,
            personaId: saved.assigneePersonaId,
            contextId: 'card:${saved.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
        if (!savedDesc.ok) {
          return SyscallResult<TaskCascadeOutcome>.failure(savedDesc.error!);
        }
        cascadedCards.add(savedDesc.value!);
      }

      return SyscallResult<TaskCascadeOutcome>.success(
        TaskCascadeOutcome(
          task: toTaskNode(savedParent),
          cascaded: cascadedCards
              .map(_cardToCascadeResult)
              .toList(growable: false),
          opId: payload.opId,
        ),
      );
    });
  }

  /// Integrates completed worker Change IDs into [taskId]'s change, cascades `update-stale`,
  /// and atomically updates all affected immutable [BoardCard] records ([D-311], [D-1323]).
  Future<SyscallResult<TaskCascadeOutcome>> integrateWorkers({
    required String taskId,
    required List<String> workerChangeIds,
    bool abandonWorkerChanges = true,
    String? actorPersonaId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(taskId);
      if (card == null) {
        return SyscallResult<TaskCascadeOutcome>.failure(
          CardMutationValidator.taskNotFound(taskId),
        );
      }
      final driver = _stateStore.jjDriverForCardOrPrimary(card);
      final descendants = _dagInspector.descendantsInTopologicalOrder(taskId);
      final descendantTargets =
          descendants.map(_cardToWorkspaceTarget).toList(growable: false);

      final intRes = await driver.integrateChangesIntoWorkspaceAndCascade(
        target: _cardToWorkspaceTarget(card),
        sourceChangeIds: workerChangeIds,
        abandonSourceChanges: abandonWorkerChanges,
        descendants: descendantTargets,
      );
      if (!intRes.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(intRes.error!);
      }

      final payloadRaw = intRes.value!;
      final payload = (
        task: _statusToCascadeResult(card, payloadRaw.primary),
        cascaded: payloadRaw.cascaded
            .map(
              (s) => _statusToCascadeResult(_stateStore.getCard(s.id), s),
            )
            .toList(growable: false),
        opId: payloadRaw.opId,
      );
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final cleanActor = CardMutationValidator.normalizeOptional(actorPersonaId);
      final shouldRecordBot =
          cleanActor != null && cleanActor.toLowerCase() != 'human';

      var updatedParent = _applyCascadeMetaToCard(
            card: card,
            meta: payload.task,
            opId: payload.opId,
            nowUtc: nowUtc,
            forceUpdate: true,
          ) ??
          card.copyWith(updatedAtUtc: nowUtc);
      if (shouldRecordBot) {
        updatedParent = updatedParent
            .withRecordedImplementer(cleanActor, updatedAtUtc: nowUtc)
            .card;
      }

      final parentSave = await tx.saveCard(
        updatedParent,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: taskId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!parentSave.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(parentSave.error!);
      }
      final savedParent = parentSave.value!;

      final cascadedResults = <StackedCascadeTaskResult>[];
      for (final cMeta in payload.cascaded) {
        final descCard = _stateStore.getCard(cMeta.taskId);
        if (descCard == null) {
          cascadedResults.add(cMeta);
          continue;
        }
        final updatedDesc = _applyCascadeMetaToCard(
              card: descCard,
              meta: cMeta,
              opId: payload.opId,
              nowUtc: nowUtc,
              forceUpdate: true,
            ) ??
            descCard;
        final descSave = await tx.saveCard(
          updatedDesc,
          buildEventOnCommit: (saved) => BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: saved.cardId,
            card: saved,
            toState: saved.state,
            personaId: saved.assigneePersonaId,
            contextId: 'card:${saved.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
        if (!descSave.ok) {
          return SyscallResult<TaskCascadeOutcome>.failure(descSave.error!);
        }
        cascadedResults.add(_cardToCascadeResult(descSave.value!));
      }

      return SyscallResult<TaskCascadeOutcome>.success(
        TaskCascadeOutcome(
          task: toTaskNode(savedParent),
          cascaded: cascadedResults,
          opId: payload.opId,
        ),
      );
    });
  }

  /// Snapshots [cardId]'s workspace and cascades rebase + `jj workspace update-stale`
  /// in BFS topological order to all stacked descendants ([D-905] §4.2, [D-1323] §5).
  Future<SyscallResult<BoardCascadeResult>> syncCardAndCascade(String cardId) {
    return _stateStore.runTransaction(
      (tx) => syncCardAndCascadeLocked(
        tx,
        cardId,
        requireCardRepo: true,
      ),
    );
  }

  /// Snapshots [taskId] (or all root tasks when omitted) and cascades `rebase` / `update-stale`
  /// in BFS topological order (`stack_sync` / `sys_task_stack(action: "sync")`) ([D-1323]).
  Future<
      SyscallResult<
          ({
            List<StackedTaskNode> tasks,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>> syncAndCascade({String? taskId}) {
    return _stateStore.runTransaction((tx) async {
      final allCascaded = <StackedCascadeTaskResult>[];
      var latestOpId = '';

      if (taskId != null && taskId.trim().isNotEmpty) {
        final id = taskId.trim();
        if (!_stateStore.containsCard(id)) {
          return SyscallResult<
              ({
                List<StackedTaskNode> tasks,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>.failure(
            CardMutationValidator.taskNotFound(id),
          );
        }
        final res = await syncCardAndCascadeLocked(
          tx,
          id,
          requireCardRepo: false,
        );
        if (!res.ok) {
          return SyscallResult<
              ({
                List<StackedTaskNode> tasks,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>.failure(
            res.error!,
          );
        }
        allCascaded.addAll(res.value!.cascadedCards.map(_cardToCascadeResult));
        latestOpId = res.value!.opId;
      } else {
        final roots = _stateStore.rootCards;
        for (final root in roots) {
          if (root.workingChangeId.isEmpty ||
              root.diagnosticReason == 'BROKEN_PARENT_LINK' ||
              root.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') ==
                  true) {
            continue;
          }
          final res = await syncCardAndCascadeLocked(
            tx,
            root.cardId,
            requireCardRepo: false,
          );
          if (!res.ok) {
            return SyscallResult<
                ({
                  List<StackedTaskNode> tasks,
                  List<StackedCascadeTaskResult> cascaded,
                  String opId,
                })>.failure(
              res.error!,
            );
          }
          allCascaded.addAll(res.value!.cascadedCards.map(_cardToCascadeResult));
          if (res.value!.opId.isNotEmpty) {
            latestOpId = res.value!.opId;
          }
        }
      }

      return SyscallResult<
          ({
            List<StackedTaskNode> tasks,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.success(
        (
          tasks: allTaskNodes,
          cascaded: List<StackedCascadeTaskResult>.unmodifiable(allCascaded),
          opId: latestOpId,
        ),
      );
    });
  }

  /// Core locked cascade routine preserving already-committed parent & upper descendants
  /// while marking failed descendant `D` and downstream nodes with `diagnosticReason`
  /// on command error ([D-1323] §5).
  Future<SyscallResult<BoardCascadeResult>> syncCardAndCascadeLocked(
    LedgerTransaction tx,
    String cardId, {
    String? alreadySnapshottedOpId,
    JjDriver? overrideDriver,
    String? actorPersonaId,
    bool isMutatingEdit = false,
    required bool requireCardRepo,
  }) async {
    final parentCard = _stateStore.getCard(cardId);
    if (parentCard == null) {
      return SyscallResult<BoardCascadeResult>.failure(
        CardMutationValidator.cardNotFound(cardId),
      );
    }

    final JjDriver? resolvedDriver =
        overrideDriver ?? _stateStore.jjDriverForCard(parentCard);
    if (resolvedDriver == null && requireCardRepo) {
      return SyscallResult<BoardCascadeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message:
              'Repository "${parentCard.targetWorkspaceDir}" for card "$cardId" is unavailable.',
          recoverable: true,
        ),
      );
    }
    final jjDriver = resolvedDriver ?? _stateStore.primaryJjDriver;

    final nowUtc = _stateStore.clock().toUtc().toIso8601String();
    final descendantCards = _dagInspector.descendantsInTopologicalOrder(cardId);

    // 1. Snapshot and inspect parent first (skip when archived).
    var latestOpId = alreadySnapshottedOpId ?? '';
    if (!parentCard.workspaceArchived) {
      final parentSyncRes = await jjDriver.syncWorkspaceAndCascade(
        primary: _cardToWorkspaceTarget(parentCard),
        descendants: const <JjWorkspaceTarget>[],
        alreadySnapshottedOpId: alreadySnapshottedOpId,
      );
      if (!parentSyncRes.ok) {
        return SyscallResult<BoardCascadeResult>.failure(parentSyncRes.error!);
      }
      latestOpId = parentSyncRes.value!.opId;
      final parentMeta =
          _statusToCascadeResult(parentCard, parentSyncRes.value!.primary);

      var updatedParent = _applyCascadeMetaToCard(
            card: parentCard,
            meta: parentMeta,
            opId: latestOpId,
            nowUtc: nowUtc,
            forceUpdate: true,
            clearCascadeDiagnostic: true,
          ) ??
          parentCard.copyWith(updatedAtUtc: nowUtc);

      final cleanActor = CardMutationValidator.normalizeOptional(actorPersonaId);
      if (isMutatingEdit &&
          cleanActor != null &&
          cleanActor.toLowerCase() != 'human') {
        updatedParent = updatedParent
            .withRecordedImplementer(cleanActor, updatedAtUtc: nowUtc)
            .card;
      }

      final parentSave = await tx.saveCard(
        updatedParent,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: cardId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!parentSave.ok) {
        return SyscallResult<BoardCascadeResult>.failure(parentSave.error!);
      }
    }

    // 2. Cascade BFS topological order (children -> grandchildren -> ...).
    final cascadedCards = <BoardCard>[];
    for (var i = 0; i < descendantCards.length; i++) {
      final descCard = _stateStore.getCard(descendantCards[i].cardId);
      if (descCard == null || descCard.workspaceArchived) {
        continue;
      }
      final directParent = descCard.parentTaskId != null
          ? _stateStore.getCard(descCard.parentTaskId!)
          : null;
      var nextBaseChangeId = descCard.baseChangeId;
      SyscallError? stepError;
      StackedCascadeTaskResult? stepMeta;

      if (directParent != null &&
          descCard.baseChangeId.isNotEmpty &&
          directParent.workingChangeId.isNotEmpty &&
          descCard.baseChangeId != directParent.workingChangeId) {
        final rebaseRes = await jjDriver.rebaseRevision(
          sourceRev: descCard.workingChangeId,
          destinationRev: directParent.workingChangeId,
          workspaceRoot: descCard.workspaceRoot,
        );
        if (!rebaseRes.ok) {
          stepError = rebaseRes.error!;
        } else {
          nextBaseChangeId = directParent.workingChangeId;
          if (rebaseRes.value != null && rebaseRes.value!.isNotEmpty) {
            latestOpId = rebaseRes.value!;
          }
          final metaRes = await _inspectCardRevision(jjDriver, descCard);
          if (!metaRes.ok) {
            stepError = metaRes.error!;
          } else {
            stepMeta = metaRes.value!;
          }
        }
      } else {
        if (descCard.workspaceRoot.trim().isNotEmpty) {
          final updateRes = await jjDriver.updateStaleWorkspace(
            repositoryPath: descCard.workspaceRoot,
          );
          if (!updateRes.ok) {
            stepError = updateRes.error!;
          } else if (updateRes.value != null && updateRes.value!.isNotEmpty) {
            latestOpId = updateRes.value!;
          }
        }
        if (stepError == null) {
          final metaRes = await _inspectCardRevision(jjDriver, descCard);
          if (!metaRes.ok) {
            stepError = metaRes.error!;
          } else {
            stepMeta = metaRes.value!;
          }
        }
      }

      if (stepError != null) {
        // [D-1323] §5: Preserve already-committed parent & upper descendants,
        // and invalidate failed `D` and all remaining descendants with `diagnosticReason`.
        final failedDiag =
            'CASCADE_SYNC_FAILED: ${stepError.reason}: ${stepError.message}';
        final invalidatedIds = <String>[descCard.cardId];
        final markedFailed = descCard.copyWith(
          diagnosticReason: failedDiag,
          updatedAtUtc: nowUtc,
        );
        await tx.saveCard(
          markedFailed,
          buildEventOnCommit: (saved) => BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: descCard.cardId,
            card: saved,
            toState: saved.state,
            personaId: saved.assigneePersonaId,
            contextId: 'card:${descCard.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
            details: <String, dynamic>{'diagnosticReason': failedDiag},
          ),
        );

        for (var j = i + 1; j < descendantCards.length; j++) {
          final downstream = _stateStore.getCard(descendantCards[j].cardId);
          if (downstream == null) {
            continue;
          }
          final downstreamDiag =
              'CASCADE_ANCESTOR_SYNC_FAILED: ${descCard.cardId}: ${stepError.reason}';
          invalidatedIds.add(downstream.cardId);
          final markedDownstream = downstream.copyWith(
            diagnosticReason: downstreamDiag,
            updatedAtUtc: nowUtc,
          );
          await tx.saveCard(
            markedDownstream,
            buildEventOnCommit: (saved) => BoardEvent(
              kind: BoardEventKind.cardUpdated,
              cardId: downstream.cardId,
              card: saved,
              toState: saved.state,
              personaId: saved.assigneePersonaId,
              contextId: 'card:${downstream.cardId}',
              runPhase: 'task',
              timestampUtc: nowUtc,
              details: <String, dynamic>{'diagnosticReason': downstreamDiag},
            ),
          );
        }

        return SyscallResult<BoardCascadeResult>.failure(
          SyscallError(
            code: stepError.code,
            reason: stepError.reason,
            message: stepError.message,
            recoverable: stepError.recoverable,
            hint: stepError.hint,
            details: <String, dynamic>{
              ...?stepError.details,
              'failedTaskId': descCard.cardId,
              'diagnosticReason': failedDiag,
              'succeededCascadedTaskIds':
                  cascadedCards.map((c) => c.cardId).toList(growable: false),
              'invalidatedTaskIds': invalidatedIds,
            },
          ),
        );
      }

      final updatedDesc = _applyCascadeMetaToCard(
            card: descCard.copyWith(baseChangeId: nextBaseChangeId),
            meta: stepMeta!,
            opId: latestOpId,
            nowUtc: nowUtc,
            forceUpdate: true,
            clearCascadeDiagnostic: true,
          ) ??
          descCard.copyWith(
            baseChangeId: nextBaseChangeId,
            updatedAtUtc: nowUtc,
          );

      final savedDescRes = await tx.saveCard(
        updatedDesc,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: saved.cardId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:${saved.cardId}',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!savedDescRes.ok) {
        return SyscallResult<BoardCascadeResult>.failure(savedDescRes.error!);
      }
      cascadedCards.add(savedDescRes.value!);
    }

    return SyscallResult<BoardCascadeResult>.success(
      BoardCascadeResult(
        card: _stateStore.getCard(cardId)!,
        cascadedCards: List<BoardCard>.unmodifiable(cascadedCards),
        opId: latestOpId,
      ),
    );
  }

  BoardCard? _applyCascadeMetaToCard({
    required BoardCard card,
    required StackedCascadeTaskResult meta,
    String? opId,
    required String nowUtc,
    bool forceUpdate = false,
    bool clearCascadeDiagnostic = false,
  }) {
    final nextCommitId =
        meta.commitId.isNotEmpty ? meta.commitId : card.commitId;
    final nextOpId =
        (opId != null && opId.isNotEmpty) ? opId : card.lastSyncedOpId;
    final BoardCardState nextState;
    if (meta.hasConflicts) {
      nextState = BoardCardState.conflict;
    } else if (card.state == BoardCardState.conflict &&
        !card.isPostApprovalIntegrationEscalation) {
      nextState = BoardCardState.backlog;
    } else {
      nextState = card.state;
    }

    final shouldClearDiag = clearCascadeDiagnostic &&
        card.diagnosticReason?.startsWith('CASCADE_') == true;
    final changed = forceUpdate ||
        nextCommitId != card.commitId ||
        meta.hasConflicts != card.hasConflicts ||
        !CardMutationValidator.stringListsEqual(
          meta.conflictedFiles,
          card.conflictedFiles,
        ) ||
        nextOpId != card.lastSyncedOpId ||
        nextState != card.state ||
        shouldClearDiag;
    if (!changed) {
      return null;
    }
    return card.copyWith(
      commitId: nextCommitId,
      hasConflicts: meta.hasConflicts,
      conflictedFiles: List<String>.from(meta.conflictedFiles),
      lastSyncedOpId: nextOpId,
      state: nextState,
      diagnosticReason: shouldClearDiag ? null : card.diagnosticReason,
      updatedAtUtc: nowUtc,
    );
  }

  StackedCascadeTaskResult _cardToCascadeResult(BoardCard card) {
    return StackedCascadeTaskResult(
      taskId: card.cardId,
      workingChangeId: card.workingChangeId,
      commitId: card.commitId,
      hasConflicts: card.hasConflicts,
      conflictedFiles: List<String>.from(card.conflictedFiles),
      state: card.state.toStackedTaskState().wireValue,
    );
  }

  static BoardCardState _resolveBoardStateFromLegacy(
    BoardCardState existing,
    StackedTaskState targetLegacy,
  ) {
    final projectedExisting = existing.toStackedTaskState();
    return targetLegacy != projectedExisting
        ? BoardCardState.fromStackedTaskState(targetLegacy)
        : existing;
  }
}
