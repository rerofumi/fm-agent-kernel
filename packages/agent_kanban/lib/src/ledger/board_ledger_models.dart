import '../domain/board_card.dart';
import '../domain/stacked_task.dart';
import '../jj/kanban_workspace_paths.dart';

import 'card_resume_target_resolver.dart';

export 'card_resume_target_resolver.dart'
    show CardResumeTarget, resolveCardResumeTarget;

/// Result of cascading parent workspace updates to Stacked Changes descendants ([D-905] §4.2, [D-1323]).
class BoardCascadeResult {
  const BoardCascadeResult({
    required this.card,
    required this.cascadedCards,
    required this.opId,
  });

  final BoardCard card;
  final List<BoardCard> cascadedCards;
  final String opId;
}

/// Result of a Stacked Changes operation projected as [StackedTaskNode] + immutable descendant results ([D-1323]).
class TaskCascadeOutcome {
  TaskCascadeOutcome({
    required this.task,
    required List<StackedCascadeTaskResult> cascaded,
    required this.opId,
  }) : cascaded = List<StackedCascadeTaskResult>.unmodifiable(cascaded);

  final StackedTaskNode task;
  final List<StackedCascadeTaskResult> cascaded;
  final String opId;
}

/// Prepared result returned by `WorkspaceTaskLedger.prepareAnswerCardInput`.
class PreparedCardAnswer {
  const PreparedCardAnswer({
    required this.card,
    required this.resumeTarget,
  });

  final BoardCard card;
  final CardResumeTarget resumeTarget;
}

/// Single failure item returned by `WorkspaceTaskLedger.batchDeleteCards`.
class BoardBatchDeleteFailure {
  const BoardBatchDeleteFailure({
    required this.cardId,
    required this.code,
    required this.reason,
    required this.message,
  });

  final String cardId;
  final String code;
  final String reason;
  final String message;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cardId': cardId,
        'code': code,
        'reason': reason,
        'message': message,
      };
}

/// Aggregated result returned by `WorkspaceTaskLedger.batchDeleteCards`.
class BoardBatchDeleteResult {
  BoardBatchDeleteResult({
    required List<String> deletedCardIds,
    required List<BoardBatchDeleteFailure> failedCards,
    List<String> cascadedArchivedCardIds = const <String>[],
    List<String> clearedDependencyCardIds = const <String>[],
    List<String> detachedChildCardIds = const <String>[],
  })  : deletedCardIds = List<String>.unmodifiable(deletedCardIds),
        failedCards = List<BoardBatchDeleteFailure>.unmodifiable(failedCards),
        cascadedArchivedCardIds =
            List<String>.unmodifiable(cascadedArchivedCardIds),
        clearedDependencyCardIds =
            List<String>.unmodifiable(clearedDependencyCardIds),
        detachedChildCardIds = List<String>.unmodifiable(detachedChildCardIds);

  final List<String> deletedCardIds;
  final List<BoardBatchDeleteFailure> failedCards;
  final List<String> cascadedArchivedCardIds;
  final List<String> clearedDependencyCardIds;
  final List<String> detachedChildCardIds;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'deletedCardIds': deletedCardIds,
        'deletedCount': deletedCardIds.length,
        'failedCards': failedCards.map((f) => f.toJson()).toList(),
        'failedCount': failedCards.length,
        'cascadedArchivedCardIds': cascadedArchivedCardIds,
        if (clearedDependencyCardIds.isNotEmpty)
          'clearedDependencyCardIds': clearedDependencyCardIds,
        if (detachedChildCardIds.isNotEmpty)
          'detachedChildCardIds': detachedChildCardIds,
      };
}

/// Single confirmed subtask item submitted to `WorkspaceTaskLedger.batchCreateCards` ([D-1408]).
class BatchCreateCardItem {
  const BatchCreateCardItem({
    this.tempId,
    required this.title,
    this.description = '',
    this.acceptanceCriteria = '',
    this.assigneePersonaId,
    this.reviewerPersonaId,
    this.targetWorkspaceDir,
    this.parentTaskId,
    this.stackOnTempId,
    this.dependsOnCardIds = const <String>[],
    this.dependsOnTempIds = const <String>[],
    this.assignedModel,
    this.assignedReasoningEffort,
    this.maxReworks = BoardCard.defaultMaxReworks,
    this.maxReplans = BoardCard.defaultMaxReplans,
    this.budget = const CardBudget(),
    this.sortOrder,
    this.initialState,
  });

  final String? tempId;
  final String title;
  final String description;
  final String acceptanceCriteria;
  final String? assigneePersonaId;
  final String? reviewerPersonaId;
  final String? targetWorkspaceDir;
  final String? parentTaskId;
  final String? stackOnTempId;
  final List<String> dependsOnCardIds;
  final List<String> dependsOnTempIds;
  final String? assignedModel;
  final String? assignedReasoningEffort;
  final int maxReworks;
  final int maxReplans;
  final CardBudget budget;
  final int? sortOrder;
  final BoardCardState? initialState;
}

/// Workspace allocation style for `WorkspaceTaskLedger.createTaskOrCard` ([D-1323]).
enum WorkspaceAllocationMode {
  /// Kanban card workspace (`ws-card-<id>`, non-destructive base without advancing main `@`).
  card,

  /// Legacy Stacked Changes task workspace (`ws-task-<id>`, activates main tx when `baseChangeId` is omitted).
  legacyTask,
}
