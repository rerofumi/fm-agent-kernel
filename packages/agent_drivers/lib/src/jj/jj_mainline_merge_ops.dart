import 'package:agent_kernel/agent_kernel.dart';

import 'jj_cli_runner.dart';
import 'jj_mainline_card_integrator.dart';
import 'jj_plan_squash_ops.dart';
import 'jj_workspace_manager.dart';

export 'jj_mainline_card_integrator.dart';
export 'jj_plan_squash_ops.dart';

/// Backward-compatible delegating facade over [JjMainlineCardIntegrator] and
/// [JjPlanSquashOps] ([D-1805]..[D-1808], [D-1910]).
///
/// All `*Locked` methods MUST be invoked while the caller holds Level 2 (`JjDriver._mutex`).
class JjMainlineMergeOps {
  JjMainlineMergeOps({
    required this.cliRunner,
    required this.workspaceManager,
    required this.workspaceHostRoot,
  })  : cardIntegrator = JjMainlineCardIntegrator(
          cliRunner: cliRunner,
          workspaceManager: workspaceManager,
          workspaceHostRoot: workspaceHostRoot,
        ),
        planSquashOps = JjPlanSquashOps(
          cliRunner: cliRunner,
          workspaceHostRoot: workspaceHostRoot,
        );

  final JjCliRunner cliRunner;
  final JjWorkspaceManager workspaceManager;
  final String workspaceHostRoot;

  final JjMainlineCardIntegrator cardIntegrator;
  final JjPlanSquashOps planSquashOps;

  /// Integrates `<W_c>` ([workingChangeId]) into mainline `@` ([D-1805], [D-1806]).
  Future<SyscallResult<MainlineMergeResult>> integrateCardIntoMainlineLocked({
    required String cardId,
    required String cardTitle,
    required String workingChangeId,
    String? cardWorkspaceRoot,
  }) =>
      cardIntegrator.integrateCardIntoMainlineLocked(
        cardId: cardId,
        cardTitle: cardTitle,
        workingChangeId: workingChangeId,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );

  /// Rebases an unstarted, clean, empty root card workspace onto the latest committed
  /// mainline base ([D-1807]).
  Future<SyscallResult<RebaseUnstartedCardResult>>
      rebaseUnstartedCardToLatestMainlineLocked({
    required String workingChangeId,
    required String currentBaseChangeId,
    required String cardWorkspaceRoot,
  }) =>
      cardIntegrator.rebaseUnstartedCardToLatestMainlineLocked(
        workingChangeId: workingChangeId,
        currentBaseChangeId: currentBaseChangeId,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );

  /// Performs non-destructive safety checks (Guards 1 & 2) and generates preview diff
  /// for plan-level squash ([D-1808]).
  Future<SyscallResult<PlanSquashPreflight>> preflightPlanSquashLocked({
    required List<String> planChangeIds,
  }) =>
      planSquashOps.preflightPlanSquashLocked(planChangeIds: planChangeIds);

  /// Executes non-interactive 1-commit plan squash with stale-state re-validation
  /// and rollback ([D-1808]).
  Future<SyscallResult<PlanSquashResult>> executePlanSquashLocked({
    required List<String> planChangeIds,
    required String expectedBaseCommitId,
    required String expectedPlanTipChangeId,
    required String commitMessage,
    String? relStatusMdPath,
    String Function(String currentContent, String squashedChangeId)?
        statusMdUpdater,
  }) =>
      planSquashOps.executePlanSquashLocked(
        planChangeIds: planChangeIds,
        expectedBaseCommitId: expectedBaseCommitId,
        expectedPlanTipChangeId: expectedPlanTipChangeId,
        commitMessage: commitMessage,
        relStatusMdPath: relStatusMdPath,
        statusMdUpdater: statusMdUpdater,
      );
}
