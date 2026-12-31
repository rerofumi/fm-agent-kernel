import 'dart:io';

import '../core_deps.dart';

/// Outcome classification for integrating a completed card into mainline ([D-1805], [D-1806]).
enum MainlineMergeOutcomeKind {
  integrated,
  alreadyIntegrated,
  skippedEmpty,
  cardBaseConflict,
  mainlineWorkingCopyConflict,
}

/// Result of [JjMainlineCardIntegrator.integrateCardIntoMainlineLocked] ([D-1805], [D-1806]).
class MainlineMergeResult {
  const MainlineMergeResult({
    required this.outcome,
    this.integratedCommitId,
    this.mergeChangeId,
    this.newCardBaseChangeId,
    this.latestCardCommitId,
    this.conflictedFiles = const <String>[],
    required this.opId,
  });

  final MainlineMergeOutcomeKind outcome;
  final String? integratedCommitId;
  final String? mergeChangeId;
  final String? newCardBaseChangeId;
  final String? latestCardCommitId;
  final List<String> conflictedFiles;
  final String opId;

  bool get isIntegrated =>
      outcome == MainlineMergeOutcomeKind.integrated ||
      outcome == MainlineMergeOutcomeKind.alreadyIntegrated ||
      outcome == MainlineMergeOutcomeKind.skippedEmpty;
}

/// Result of rebasing a root card workspace onto the latest committed mainline base ([D-1807], [D-001]).
class RebaseUnstartedCardResult {
  const RebaseUnstartedCardResult({
    required this.rebased,
    required this.baseChangeId,
    required this.commitId,
    required this.opId,
    this.pubspecChanged = false,
    this.skipReason,
    this.hasConflicts = false,
    this.conflictedFiles = const <String>[],
  });

  final bool rebased;
  final String baseChangeId;
  final String commitId;
  final String opId;
  final bool pubspecChanged;
  final String? skipReason;
  final bool hasConflicts;
  final List<String> conflictedFiles;
}

/// Lock-free Jujutsu card mainline integration, Pattern B-1 conflict isolation,
/// and unstarted root card rebase operations ([D-1805]..[D-1807], [D-1910]).
///
/// All `*Locked` methods MUST be invoked while the caller holds Level 2 (`JjDriver._mutex`).
class JjMainlineCardIntegrator {
  const JjMainlineCardIntegrator({
    required this.cliRunner,
    required this.workspaceManager,
    required this.workspaceHostRoot,
  });

  final JjCliRunner cliRunner;
  final JjWorkspaceManager workspaceManager;
  final String workspaceHostRoot;

  /// Integrates `<W_c>` ([workingChangeId]) into mainline `@` without intermediate empty commits
  /// and without disturbing uncommitted human WIP `H` on `@` ([D-1805], [D-1806]).
  Future<SyscallResult<MainlineMergeResult>> integrateCardIntoMainlineLocked({
    required String cardId,
    required String cardTitle,
    required String workingChangeId,
    String? cardWorkspaceRoot,
  }) async {
    final idErr = JjCliRunner.validateChangeId(
      workingChangeId,
      fieldName: 'workingChangeId',
    );
    if (idErr != null) {
      return SyscallResult<MainlineMergeResult>.failure(idErr);
    }
    final trimmedWc = workingChangeId.trim();
    final wcRevset = 'change_id($trimmedWc) ~ root()';

    // 1. Snapshot card workspace if present on disk and verify <W_c> exists uniquely.
    if (cardWorkspaceRoot != null &&
        cardWorkspaceRoot.trim().isNotEmpty &&
        Directory(cardWorkspaceRoot).existsSync()) {
      final cardSnap = await cliRunner.readCurrentOpId(
        ignoreWorkingCopy: false,
        autoUpdateStale: true,
        repositoryPath: cardWorkspaceRoot,
      );
      if (!cardSnap.ok) {
        return SyscallResult<MainlineMergeResult>.failure(cardSnap.error!);
      }
    }

    final cardLogRes = await cliRunner.logJson(revset: wcRevset, limit: 2);
    if (!cardLogRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(cardLogRes.error!);
    }
    final cardRows = cardLogRes.value!;
    if (cardRows.isEmpty) {
      return SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKING_CHANGE_NOT_FOUND',
          message:
              'Card "$cardId" working change "$trimmedWc" was not found in repository.',
          recoverable: false,
        ),
      );
    }
    if (cardRows.length > 1) {
      return SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'DIVERGENT_CARD_CHANGE',
          message:
              'Card "$cardId" working change "$trimmedWc" is divergent (${cardRows.length} commits).',
          recoverable: true,
        ),
      );
    }
    final cardRow = cardRows.first;
    final cardCommitId = (cardRow['commit_id'] as String?)?.trim() ?? '';
    final cardEmpty = cardRow['empty'] == true;

    final cardConflictRes = await cliRunner.readConflictedFiles(rev: wcRevset);
    if (!cardConflictRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(
        cardConflictRes.error!,
      );
    }
    if (cardConflictRes.value!.hasConflicts) {
      final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
      return SyscallResult<MainlineMergeResult>.success(
        MainlineMergeResult(
          outcome: MainlineMergeOutcomeKind.cardBaseConflict,
          latestCardCommitId: cardConflictRes.value!.commitId,
          conflictedFiles: cardConflictRes.value!.conflictedFiles,
          opId: opRes.ok ? opRes.value! : '',
        ),
      );
    }

    // 2. Snapshot mainline @, record preOpId, and enforce fail-closed conflict & VCS idempotency checks.
    final preOpRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
    );
    if (!preOpRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(preOpRes.error!);
    }
    final preOpId = preOpRes.value!;

    final mainWcRes = await cliRunner.logJson(revset: '@', limit: 1);
    if (!mainWcRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(mainWcRes.error!);
    }
    if (mainWcRes.value!.isEmpty) {
      return const SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'Mainline jj log -r @ returned no commit metadata.',
          recoverable: false,
        ),
      );
    }
    var mainWc = mainWcRes.value!.first;
    var wcId = (mainWc['change_id'] as String?)?.trim() ?? '';
    var wcEmpty = mainWc['empty'] == true;
    var wcParents = mainWc['parents'] is List
        ? (mainWc['parents'] as List)
        : const <Object?>[];
    final wcConflict = mainWc['conflict'] == true;

    if (wcConflict) {
      return const SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'MAINLINE_ALREADY_HAS_CONFLICTS',
          message:
              'Mainline working copy @ already contains unresolved conflicts.',
          recoverable: true,
        ),
      );
    }

    // VCS idempotency check: already reachable from @- (or @ when @ is a clean 2+ parent merge).
    final ancRes = await cliRunner.logJson(
      revset: '(::@- ~ root()) & change_id($trimmedWc)',
      limit: 1,
    );
    if (!ancRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(ancRes.error!);
    }
    if (ancRes.value!.isNotEmpty) {
      final hitCommit =
          (ancRes.value!.first['commit_id'] as String?)?.trim() ?? cardCommitId;
      return SyscallResult<MainlineMergeResult>.success(
        MainlineMergeResult(
          outcome: MainlineMergeOutcomeKind.alreadyIntegrated,
          integratedCommitId: hitCommit,
          latestCardCommitId: hitCommit,
          opId: preOpId,
        ),
      );
    }
    if (wcParents.length >= 2) {
      final mergeAncRes = await cliRunner.logJson(
        revset: '(::@ ~ root()) & change_id($trimmedWc)',
        limit: 1,
      );
      if (!mergeAncRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(mergeAncRes.error!);
      }
      if (mergeAncRes.value!.isNotEmpty) {
        final hitCommit =
            (mergeAncRes.value!.first['commit_id'] as String?)?.trim() ??
                cardCommitId;
        return SyscallResult<MainlineMergeResult>.success(
          MainlineMergeResult(
            outcome: MainlineMergeOutcomeKind.alreadyIntegrated,
            integratedCommitId: hitCommit,
            latestCardCommitId: hitCommit,
            opId: preOpId,
          ),
        );
      }
    }

    // 3. Skip empty no-op cards without polluting mainline history.
    if (cardEmpty) {
      final diffSumRes = await cliRunner.diffSummary(rev: wcRevset);
      if (!diffSumRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(diffSumRes.error!);
      }
      if (diffSumRes.value!.trim().isEmpty) {
        return SyscallResult<MainlineMergeResult>.success(
          MainlineMergeResult(
            outcome: MainlineMergeOutcomeKind.skippedEmpty,
            latestCardCommitId: cardCommitId,
            opId: preOpId,
          ),
        );
      }
    }

    final sanitizedTitle = _sanitizeCommitTitle(cardId, cardTitle);

    // Normalize empty 2+ parent merge @ into a fresh single-parent empty @ before Case 1a/1b.
    if (wcEmpty && wcParents.length >= 2) {
      final normalizeRes = await cliRunner.withOpRestoreRollback<
          Map<String, dynamic>>(
        preOpId: preOpId,
        action: () async {
          final newAboveMerge = await cliRunner.newRevision(
            parentRevs: const <String>['@'],
          );
          if (!newAboveMerge.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              newAboveMerge.error!,
            );
          }
          final refreshedWc = await cliRunner.logJson(revset: '@', limit: 1);
          if (!refreshedWc.ok || refreshedWc.value!.isEmpty) {
            return SyscallResult<Map<String, dynamic>>.failure(
              refreshedWc.error ??
                  const SyscallError(
                    code: SyscallErrorCode.eio,
                    reason: 'JJ_EMPTY_STATUS',
                    message: 'Failed to inspect @ after jj new @.',
                    recoverable: true,
                  ),
            );
          }
          return SyscallResult<Map<String, dynamic>>.success(
            refreshedWc.value!.first,
          );
        },
      );
      if (!normalizeRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(normalizeRes.error!);
      }
      mainWc = normalizeRes.value!;
      wcId = (mainWc['change_id'] as String?)?.trim() ?? '';
      wcEmpty = mainWc['empty'] == true;
      wcParents = mainWc['parents'] is List
          ? (mainWc['parents'] as List)
          : const <Object?>[];
    }

    // 4. Case 1a / 1b: Mainline @ is a single-parent (or 0-parent) empty working copy.
    if (wcEmpty && wcParents.length <= 1) {
      return _integrateIntoEmptyMainlineWorkingCopy(
        cardId: cardId,
        sanitizedTitle: sanitizedTitle,
        preOpId: preOpId,
        wcId: wcId,
        trimmedWc: trimmedWc,
        wcRevset: wcRevset,
        cardCommitId: cardCommitId,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );
    }

    // 5. Case 1c: Mainline @ holds uncommitted human WIP `H`.
    return _integratePreservingMainlineWip(
      cardId: cardId,
      sanitizedTitle: sanitizedTitle,
      preOpId: preOpId,
      wcId: wcId,
      trimmedWc: trimmedWc,
      wcRevset: wcRevset,
      cardWorkspaceRoot: cardWorkspaceRoot,
    );
  }

  Future<SyscallResult<MainlineMergeResult>>
      _integrateIntoEmptyMainlineWorkingCopy({
    required String cardId,
    required String sanitizedTitle,
    required String preOpId,
    required String wcId,
    required String trimmedWc,
    required String wcRevset,
    required String cardCommitId,
    String? cardWorkspaceRoot,
  }) async {
    var isolatedCardConflict = false;
    final res = await cliRunner.withOpRestoreRollback<MainlineMergeResult>(
      preOpId: preOpId,
      shouldRollback: (r) => !r.ok && !isolatedCardConflict,
      action: () async {
        final wcIdRev = 'change_id($wcId) ~ root()';
        final newRes = await cliRunner.newRevision(
          parentRevs: <String>[wcIdRev, wcRevset],
        );
        if (!newRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(newRes.error!);
        }

        final abandonRes = await cliRunner.abandon(<String>[wcIdRev]);
        if (!abandonRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(abandonRes.error!);
        }

        final simplifyRes = await cliRunner.simplifyParents(rev: '@');
        if (!simplifyRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(simplifyRes.error!);
        }

        final mergedConflictRes = await cliRunner.readConflictedFiles(rev: '@');
        if (!mergedConflictRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(
            mergedConflictRes.error!,
          );
        }
        if (mergedConflictRes.value!.hasConflicts) {
          isolatedCardConflict = true;
          return _rollbackAndIsolateCardBaseConflict(
            preOpId: preOpId,
            trimmedWc: trimmedWc,
            cardWorkspaceRoot: cardWorkspaceRoot,
          );
        }

        final mergedLogRes = await cliRunner.logJson(revset: '@', limit: 1);
        if (!mergedLogRes.ok || mergedLogRes.value!.isEmpty) {
          return SyscallResult<MainlineMergeResult>.failure(
            mergedLogRes.error ??
                const SyscallError(
                  code: SyscallErrorCode.eio,
                  reason: 'JJ_EMPTY_STATUS',
                  message: 'Failed to read merged @ commit.',
                  recoverable: true,
                ),
          );
        }
        final mergedRow = mergedLogRes.value!.first;
        final mergedParents = mergedRow['parents'] is List
            ? (mergedRow['parents'] as List)
            : const <Object?>[];

        if (mergedParents.length >= 2) {
          // Case 1b: 2+ parent parallel merge commit <M>.
          final descRes = await cliRunner.describe(
            rev: '@',
            message: 'merge card($cardId): $sanitizedTitle',
          );
          if (!descRes.ok) {
            return SyscallResult<MainlineMergeResult>.failure(descRes.error!);
          }
          final mLogRes = await cliRunner.logJson(revset: '@', limit: 1);
          if (!mLogRes.ok || mLogRes.value!.isEmpty) {
            return SyscallResult<MainlineMergeResult>.failure(
              mLogRes.error ??
                  const SyscallError(
                    code: SyscallErrorCode.eio,
                    reason: 'JJ_EMPTY_STATUS',
                    message: 'Failed to read merge commit <M>.',
                    recoverable: true,
                  ),
            );
          }
          final mRow = mLogRes.value!.first;
          final mergeChangeId = (mRow['change_id'] as String?)?.trim() ?? '';
          final mergeCommitId = (mRow['commit_id'] as String?)?.trim() ?? '';

          // Cut a fresh single-parent empty @ on top of <M> to protect <M> from subsequent edits.
          final newAboveM = await cliRunner.newRevision(
            parentRevs: const <String>['@'],
          );
          if (!newAboveM.ok) {
            return SyscallResult<MainlineMergeResult>.failure(newAboveM.error!);
          }

          final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
          return SyscallResult<MainlineMergeResult>.success(
            MainlineMergeResult(
              outcome: MainlineMergeOutcomeKind.integrated,
              integratedCommitId: mergeCommitId,
              mergeChangeId: mergeChangeId,
              latestCardCommitId: cardCommitId,
              opId: opRes.ok ? opRes.value! : '',
            ),
          );
        }

        // Case 1a: Fast-forward (`@` is now a clean single-parent empty commit directly on <W_c>).
        final parentLogRes = await cliRunner.logJson(
          revset: '@- & ~root()',
          limit: 1,
        );
        final ffCommitId = (parentLogRes.ok && parentLogRes.value!.isNotEmpty)
            ? ((parentLogRes.value!.first['commit_id'] as String?)?.trim() ??
                cardCommitId)
            : cardCommitId;
        final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
        return SyscallResult<MainlineMergeResult>.success(
          MainlineMergeResult(
            outcome: MainlineMergeOutcomeKind.integrated,
            integratedCommitId: ffCommitId,
            mergeChangeId: null,
            latestCardCommitId: ffCommitId,
            opId: opRes.ok ? opRes.value! : '',
          ),
        );
      },
    );
    return res;
  }

  Future<SyscallResult<MainlineMergeResult>> _integratePreservingMainlineWip({
    required String cardId,
    required String sanitizedTitle,
    required String preOpId,
    required String wcId,
    required String trimmedWc,
    required String wcRevset,
    String? cardWorkspaceRoot,
  }) async {
    final baseRes =
        await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
      ignoreWorkingCopy: true,
    );
    if (!baseRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(baseRes.error!);
    }
    final mainBase = baseRes.value!;
    final wcIdRev = 'change_id($wcId) ~ root()';

    final bool canFastForward;
    if (mainBase == 'root()') {
      canFastForward = true;
    } else {
      final ffCheckRes = await cliRunner.logLines(
        revset: '(::($wcRevset) ~ root()) & (change_id($mainBase) ~ root())',
        template: r'change_id.short(12) ++ "\n"',
        limit: 1,
      );
      if (!ffCheckRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(ffCheckRes.error!);
      }
      canFastForward = ffCheckRes.value!.isNotEmpty;
    }

    var handledConflictRollback = false;
    return cliRunner.withOpRestoreRollback<MainlineMergeResult>(
      preOpId: preOpId,
      shouldRollback: (r) => !r.ok && !handledConflictRollback,
      action: () async {
        final String mergedTipRev;
        final String? mergeChangeId;
        if (canFastForward) {
          mergedTipRev = wcRevset;
          mergeChangeId = null;
        } else {
          final mainBaseRev = 'change_id($mainBase) ~ root()';
          final newMergeIdRes = await cliRunner.runAndDiscoverNewChildChangeId(
            parentRevset: mainBaseRev,
            childrenRevset: 'children($mainBaseRev) & children($wcRevset)',
            excludeChangeIds: <String>{wcId},
            commandArgs: <String>[
              'new',
              '--no-edit',
              '-m',
              'merge card($cardId): $sanitizedTitle',
              mainBaseRev,
              wcRevset,
            ],
            notFoundReason: 'JJ_EMPTY_STATUS',
          );
          if (!newMergeIdRes.ok) {
            return SyscallResult<MainlineMergeResult>.failure(
              newMergeIdRes.error!,
            );
          }
          final mChangeId = newMergeIdRes.value!;
          final mRev = 'change_id($mChangeId) ~ root()';
          final mConflictRes = await cliRunner.readConflictedFiles(rev: mRev);
          if (!mConflictRes.ok) {
            return SyscallResult<MainlineMergeResult>.failure(
              mConflictRes.error!,
            );
          }
          if (mConflictRes.value!.hasConflicts) {
            handledConflictRollback = true;
            return _rollbackAndIsolateCardBaseConflict(
              preOpId: preOpId,
              trimmedWc: trimmedWc,
              cardWorkspaceRoot: cardWorkspaceRoot,
            );
          }
          mergeChangeId = mChangeId;
          mergedTipRev = mRev;
        }

        // Rebase only single revision H (`-r`) onto <mergedTipRev> to avoid cycle errors
        // if H -> W_c ever existed and to leave any sibling branches untouched.
        final rebaseHRes = await cliRunner.rebaseRevision(
          rev: wcIdRev,
          destinationRevs: <String>[mergedTipRev],
        );
        if (!rebaseHRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(rebaseHRes.error!);
        }

        final tipConflictRes = await cliRunner.readConflictedFiles(
          rev: mergedTipRev,
        );
        if (!tipConflictRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(
            tipConflictRes.error!,
          );
        }
        if (tipConflictRes.value!.hasConflicts) {
          handledConflictRollback = true;
          return _rollbackAndIsolateCardBaseConflict(
            preOpId: preOpId,
            trimmedWc: trimmedWc,
            cardWorkspaceRoot: cardWorkspaceRoot,
          );
        }

        final hConflictRes = await cliRunner.readConflictedFiles(rev: wcIdRev);
        if (!hConflictRes.ok) {
          return SyscallResult<MainlineMergeResult>.failure(
            hConflictRes.error!,
          );
        }
        if (hConflictRes.value!.hasConflicts) {
          handledConflictRollback = true;
          final restoreRes = await cliRunner.opRestore(opId: preOpId);
          if (!restoreRes.ok) {
            return SyscallResult<MainlineMergeResult>.failure(
              restoreRes.error!,
            );
          }
          final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
          return SyscallResult<MainlineMergeResult>.success(
            MainlineMergeResult(
              outcome: MainlineMergeOutcomeKind.mainlineWorkingCopyConflict,
              conflictedFiles: hConflictRes.value!.conflictedFiles,
              latestCardCommitId: tipConflictRes.value!.commitId,
              opId: opRes.ok ? opRes.value! : '',
            ),
          );
        }

        final latestCardLog = await cliRunner.logJson(
          revset: wcRevset,
          limit: 1,
        );
        final latestCardCommitId =
            (latestCardLog.ok && latestCardLog.value!.isNotEmpty)
                ? ((latestCardLog.value!.first['commit_id'] as String?)
                        ?.trim() ??
                    tipConflictRes.value!.commitId)
                : tipConflictRes.value!.commitId;
        final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);

        return SyscallResult<MainlineMergeResult>.success(
          MainlineMergeResult(
            outcome: MainlineMergeOutcomeKind.integrated,
            integratedCommitId: tipConflictRes.value!.commitId,
            mergeChangeId: mergeChangeId,
            latestCardCommitId: latestCardCommitId,
            opId: opRes.ok ? opRes.value! : '',
          ),
        );
      },
    );
  }

  Future<SyscallResult<MainlineMergeResult>> _rollbackAndIsolateCardBaseConflict({
    required String preOpId,
    required String trimmedWc,
    String? cardWorkspaceRoot,
  }) async {
    final restoreRes = await cliRunner.opRestore(opId: preOpId);
    if (!restoreRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(restoreRes.error!);
    }

    final baseRes =
        await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
      ignoreWorkingCopy: true,
    );
    if (!baseRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(baseRes.error!);
    }
    final mainBase = baseRes.value!;
    final mainBaseDest =
        mainBase == 'root()' ? 'root()' : 'change_id($mainBase) ~ root()';
    final wcRevset = 'change_id($trimmedWc) ~ root()';

    final rebaseCardRes = await cliRunner.rebaseSource(
      sourceRev: wcRevset,
      destinationRevs: <String>[mainBaseDest],
    );
    if (!rebaseCardRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(rebaseCardRes.error!);
    }

    if (cardWorkspaceRoot != null &&
        cardWorkspaceRoot.trim().isNotEmpty &&
        Directory(cardWorkspaceRoot).existsSync()) {
      final updateRes = await cliRunner.updateStale(
        repositoryPath: cardWorkspaceRoot,
      );
      if (!updateRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(updateRes.error!);
      }
    }

    final conflictRes = await cliRunner.readConflictedFiles(rev: wcRevset);
    if (!conflictRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(conflictRes.error!);
    }
    final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);

    return SyscallResult<MainlineMergeResult>.success(
      MainlineMergeResult(
        outcome: MainlineMergeOutcomeKind.cardBaseConflict,
        newCardBaseChangeId: mainBase,
        latestCardCommitId: conflictRes.value!.commitId,
        conflictedFiles: conflictRes.value!.conflictedFiles,
        opId: opRes.ok ? opRes.value! : '',
      ),
    );
  }

  /// Rebases a root card workspace onto the latest committed mainline base,
  /// excluding uncommitted human WIP `H` ([D-1807], [D-001]).
  ///
  /// When [allowNonEmpty] is `false` (default), only clean empty cards are rebased.
  /// When [allowNonEmpty] is `true`, already-started non-empty cards are also rebased
  /// and any Jujutsu First-Class Conflicts are preserved (never rolled back) and
  /// reported via [RebaseUnstartedCardResult.hasConflicts] / [RebaseUnstartedCardResult.conflictedFiles].
  Future<SyscallResult<RebaseUnstartedCardResult>>
      rebaseUnstartedCardToLatestMainlineLocked({
    required String workingChangeId,
    required String currentBaseChangeId,
    required String cardWorkspaceRoot,
    bool allowNonEmpty = false,
  }) async {
    final idErr = JjCliRunner.validateChangeId(
      workingChangeId,
      fieldName: 'workingChangeId',
    );
    if (idErr != null) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(idErr);
    }
    if (cardWorkspaceRoot.trim().isEmpty ||
        !Directory(cardWorkspaceRoot).existsSync()) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'WORKSPACE_NOT_FOUND',
          message:
              'Card workspace root "$cardWorkspaceRoot" does not exist on disk.',
          recoverable: true,
        ),
      );
    }

    final trimmedWc = workingChangeId.trim();
    final wcRevset = 'change_id($trimmedWc) ~ root()';
    final trimmedBase = currentBaseChangeId.trim();

    String? cachedLatestBase;
    if (allowNonEmpty) {
      final fastBaseRes =
          await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
        ignoreWorkingCopy: false,
      );
      if (!fastBaseRes.ok) {
        return SyscallResult<RebaseUnstartedCardResult>.failure(
          fastBaseRes.error!,
        );
      }
      final fastBase = fastBaseRes.value!;
      if (fastBase == 'root()' || fastBase == trimmedBase) {
        return SyscallResult<RebaseUnstartedCardResult>.success(
          RebaseUnstartedCardResult(
            rebased: false,
            baseChangeId: trimmedBase,
            commitId: '',
            opId: '',
            skipReason:
                fastBase == 'root()' ? 'MAINLINE_AT_ROOT' : 'ALREADY_ON_LATEST',
          ),
        );
      }
      cachedLatestBase = fastBase;
    }

    // Snapshot card workspace before checking emptiness / conflicts.
    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: cardWorkspaceRoot,
    );
    if (!snapRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(snapRes.error!);
    }

    final wcLogRes = await cliRunner.logJson(revset: wcRevset, limit: 1);
    if (!wcLogRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(wcLogRes.error!);
    }
    if (wcLogRes.value!.isEmpty) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKING_CHANGE_NOT_FOUND',
          message: 'Card working change "$trimmedWc" was not found.',
          recoverable: false,
        ),
      );
    }
    final wcRow = wcLogRes.value!.first;
    final currentCommitId = (wcRow['commit_id'] as String?)?.trim() ?? '';
    final isEmpty = wcRow['empty'] == true;
    final hasConflict = wcRow['conflict'] == true;

    if (hasConflict) {
      return SyscallResult<RebaseUnstartedCardResult>.success(
        RebaseUnstartedCardResult(
          rebased: false,
          baseChangeId: trimmedBase,
          commitId: currentCommitId,
          opId: snapRes.value!,
          skipReason: 'CARD_HAS_CONFLICT',
        ),
      );
    }

    if (!allowNonEmpty) {
      if (!isEmpty) {
        return SyscallResult<RebaseUnstartedCardResult>.success(
          RebaseUnstartedCardResult(
            rebased: false,
            baseChangeId: trimmedBase,
            commitId: currentCommitId,
            opId: snapRes.value!,
            skipReason: 'CARD_NOT_EMPTY',
          ),
        );
      }

      final diffSumRes = await cliRunner.diffSummary(rev: wcRevset);
      if (!diffSumRes.ok) {
        return SyscallResult<RebaseUnstartedCardResult>.failure(
          diffSumRes.error!,
        );
      }
      if (diffSumRes.value!.trim().isNotEmpty) {
        return SyscallResult<RebaseUnstartedCardResult>.success(
          RebaseUnstartedCardResult(
            rebased: false,
            baseChangeId: trimmedBase,
            commitId: currentCommitId,
            opId: snapRes.value!,
            skipReason: 'CARD_NOT_EMPTY',
          ),
        );
      }
    }

    final String latestBase;
    if (cachedLatestBase != null) {
      latestBase = cachedLatestBase;
    } else {
      final latestBaseRes =
          await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
        ignoreWorkingCopy: false,
      );
      if (!latestBaseRes.ok) {
        return SyscallResult<RebaseUnstartedCardResult>.failure(
          latestBaseRes.error!,
        );
      }
      latestBase = latestBaseRes.value!;
      if (latestBase == 'root()' || latestBase == trimmedBase) {
        return SyscallResult<RebaseUnstartedCardResult>.success(
          RebaseUnstartedCardResult(
            rebased: false,
            baseChangeId: trimmedBase,
            commitId: currentCommitId,
            opId: snapRes.value!,
            skipReason: latestBase == 'root()'
                ? 'MAINLINE_AT_ROOT'
                : 'ALREADY_ON_LATEST',
          ),
        );
      }
    }

    final fromRev = (trimmedBase.isEmpty || trimmedBase == 'root()')
        ? 'root()'
        : 'change_id($trimmedBase) ~ root()';
    final toRev = 'change_id($latestBase) ~ root()';
    final baseDiffRes = await cliRunner.diffSummary(
      fromRev: fromRev,
      toRev: toRev,
    );
    var pubspecChanged = false;
    if (baseDiffRes.ok) {
      pubspecChanged = _containsPubspecChange(baseDiffRes.value!);
    }

    final rebaseRes = await cliRunner.rebaseSource(
      sourceRev: wcRevset,
      destinationRevs: <String>[toRev],
    );
    if (!rebaseRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        rebaseRes.error!,
      );
    }

    final updateRes = await cliRunner.updateStale(
      repositoryPath: cardWorkspaceRoot,
    );
    if (!updateRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        updateRes.error!,
      );
    }

    final conflictRes = await cliRunner.readConflictedFiles(rev: wcRevset);
    if (!conflictRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        conflictRes.error!,
      );
    }
    final conflictInfo = conflictRes.value!;
    final updatedCommitId = conflictInfo.commitId.trim().isNotEmpty
        ? conflictInfo.commitId.trim()
        : currentCommitId;
    final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);

    return SyscallResult<RebaseUnstartedCardResult>.success(
      RebaseUnstartedCardResult(
        rebased: true,
        baseChangeId: latestBase,
        commitId: updatedCommitId,
        opId: opRes.ok ? opRes.value! : snapRes.value!,
        pubspecChanged: pubspecChanged,
        hasConflicts: conflictInfo.hasConflicts,
        conflictedFiles: conflictInfo.conflictedFiles,
      ),
    );
  }

  static String _sanitizeCommitTitle(String cardId, String rawTitle) {
    final cleaned = rawTitle
        .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? cardId : cleaned;
  }

  static bool _containsPubspecChange(String summaryOutput) {
    for (final entry in JjCliRunner.parseDiffSummary(summaryOutput)) {
      final rawPath = entry['path'] ?? '';
      final renamed = JjCliRunner.parseSummaryRename(rawPath);
      for (final candidate in <String>[renamed.oldPath, renamed.newPath]) {
        final norm = candidate.replaceAll('\\', '/').trim();
        if (norm == 'pubspec.yaml' ||
            norm == 'pubspec.lock' ||
            norm.endsWith('/pubspec.yaml') ||
            norm.endsWith('/pubspec.lock')) {
          return true;
        }
      }
    }
    return false;
  }
}
