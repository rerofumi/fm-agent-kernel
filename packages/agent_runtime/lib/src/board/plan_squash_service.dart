import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'board_events.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';

/// Plan Squash membership validation and post-squash ledger recording service ([D-1914]).
class PlanSquashService {
  const PlanSquashService({
    required LedgerStateStore stateStore,
  }) : _stateStore = stateStore;

  final LedgerStateStore _stateStore;

  /// Reads and validates plan-squash membership & pre-conditions under a brief Level 1 lock ([D-1815]).
  Future<
      SyscallResult<
          ({
            String normPlanDir,
            List<BoardCard> planCards,
            List<String> planChangeIds,
            JjDriver jjDriver,
          })>> readPlanSquashInputs({
    String? planDir,
    String? cardId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final String? normPlanDir;
      if (planDir != null && planDir.trim().isNotEmpty) {
        normPlanDir = AoDevCardHeader.normalizePlanDir(planDir);
        if (normPlanDir == null || !normPlanDir.startsWith('docs/plan_')) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PLAN_DIR',
              message: 'Invalid planDir "$planDir".',
              recoverable: true,
            ),
          );
        }
      } else if (cardId != null && cardId.trim().isNotEmpty) {
        final target = _stateStore.getCard(cardId.trim());
        if (target == null) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(CardMutationValidator.cardNotFound(cardId.trim()));
        }
        final header = target.parseAoDevHeader();
        if (header == null) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'MISSING_PLAN_HEADER',
              message:
                  'Card "$cardId" does not carry a valid "Plan: <dir> | Kind: <kind>" header.',
              recoverable: true,
            ),
          );
        }
        normPlanDir = header.planDir;
      } else {
        return const SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Either planDir or cardId is required for board_plan_squash.',
            recoverable: true,
          ),
        );
      }

      final planCards = _stateStore.cards
          .where((c) => c.parseAoDevHeader()?.planDir == normPlanDir)
          .toList(growable: false)
        ..sort(BoardCard.comparePriority);
      if (planCards.isEmpty) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PLAN_CARDS_NOT_FOUND',
            message: 'No board cards found for plan "$normPlanDir".',
            recoverable: true,
          ),
        );
      }

      for (final c in planCards) {
        final h = c.parseAoDevHeader();
        final finReady = h?.isAcceptance != true ||
            (c.finalizerCommitId != null &&
                c.finalizerCommitId!.trim().isNotEmpty);
        if (c.state != BoardCardState.done ||
            !c.integrationStatus.isSatisfiedForDependency ||
            !finReady) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_NOT_FULLY_INTEGRATED',
              message:
                  'Cannot squash plan "$normPlanDir" because card "${c.cardId}" is not done, integrated, and finalized (state=${c.state.wireValue}, integrationStatus=${c.integrationStatus.wireValue}).',
              recoverable: true,
            ),
          );
        }
      }

      if (planCards.every(
        (c) =>
            c.squashedCommitId != null &&
            c.squashedCommitId!.trim().isNotEmpty,
      )) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PLAN_ALREADY_SQUASHED',
            message: 'Plan "$normPlanDir" has already been squashed.',
            recoverable: true,
          ),
        );
      }

      final driver = _stateStore.jjDriverForCard(planCards.first);
      if (driver == null) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target repository for plan "$normPlanDir" is unavailable.',
            recoverable: true,
          ),
        );
      }
      final expectedRepoKey =
          JjRepositoryIdentity.tryResolve(driver.workspaceHostRoot)
              .value
              ?.canonicalStoreKey;

      final planChangeIds = <String>[];
      final seenIds = <String>{};
      void addChangeId(String? raw) {
        if (raw == null) {
          return;
        }
        final trimmed = raw.trim();
        if (JjCliRunner.validJjChangeIdPattern.hasMatch(trimmed) &&
            seenIds.add(trimmed)) {
          planChangeIds.add(trimmed);
        }
      }

      for (final c in planCards) {
        final cRepoKey = JjRepositoryIdentity.tryResolve(c.targetWorkspaceDir)
            .value
            ?.canonicalStoreKey;
        if (expectedRepoKey != null &&
            cRepoKey != null &&
            cRepoKey != expectedRepoKey) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_SQUASH_UNSAFE_RANGE',
              message:
                  'Plan "$normPlanDir" spans multiple repositories and cannot be squashed as one commit.',
              recoverable: true,
            ),
          );
        }
        if (c.integrationStatus == BoardIntegrationStatus.integrated) {
          addChangeId(c.workingChangeId);
        }
        addChangeId(c.integrationMergeChangeId);
        addChangeId(c.finalizerChangeId);
      }

      return SyscallResult<
          ({
            String normPlanDir,
            List<BoardCard> planCards,
            List<String> planChangeIds,
            JjDriver jjDriver,
          })>.success(
        (
          normPlanDir: normPlanDir,
          planCards: List<BoardCard>.unmodifiable(planCards),
          planChangeIds: List<String>.unmodifiable(planChangeIds),
          jjDriver: driver,
        ),
      );
    });
  }

  /// Persists `squashedChangeId` / `squashedCommitId` onto all cards of [planCardIds]
  /// under `_cardMutex` and emits [BoardEventKind.planSquashed] after unlock ([D-1815]).
  Future<SyscallResult<List<BoardCard>>> recordPlanSquashed({
    required String normPlanDir,
    required List<String> planCardIds,
    required PlanSquashResult squashResult,
  }) {
    return _stateStore.runTransaction((tx) async {
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updatedCards = <BoardCard>[];
      for (final id in planCardIds) {
        final card = _stateStore.getCard(id);
        if (card == null) {
          continue;
        }
        final updated = card
            .copyWith(
              squashedChangeId: squashResult.squashedChangeId,
              squashedCommitId: squashResult.squashedCommitId,
              integratedCommitId: squashResult.squashedCommitId,
              commitId: squashResult.squashedCommitId,
              integrationOpId: squashResult.opId,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: 'board_plan_squash',
                eventKind: BoardDiscussionEntry.eventKindPlanSquashed,
                fromState: card.state.wireValue,
                toState: card.state.wireValue,
                message:
                    'Plan squashed into 1 commit: squashedChangeId=${squashResult.squashedChangeId}, squashedCommitId=${squashResult.squashedCommitId}.',
              ),
              updatedAtUtc: nowUtc,
            );
        final saveRes = await tx.saveCard(updated);
        if (!saveRes.ok) {
          return SyscallResult<List<BoardCard>>.failure(saveRes.error!);
        }
        updatedCards.add(saveRes.value!);
      }

      final primaryCardId =
          updatedCards.isNotEmpty ? updatedCards.last.cardId : '';
      tx.emit(
        BoardEvent(
          kind: BoardEventKind.planSquashed,
          cardId: primaryCardId,
          card: updatedCards.isNotEmpty ? updatedCards.last : null,
          toState: BoardCardState.done,
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'planDir': normPlanDir,
            'squashedChangeId': squashResult.squashedChangeId,
            'squashedCommitId': squashResult.squashedCommitId,
            'squashedCardIds':
                updatedCards.map((c) => c.cardId).toList(growable: false),
            'opId': squashResult.opId,
          },
        ),
      );
      return SyscallResult<List<BoardCard>>.success(
        List<BoardCard>.unmodifiable(updatedCards),
      );
    });
  }
}
