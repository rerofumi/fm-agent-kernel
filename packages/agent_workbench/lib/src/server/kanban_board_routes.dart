import 'dart:async';

import 'package:agent_wire/agent_wire.dart';

import '../kanban_wire_constants.dart';
import 'kanban_api_router.dart';

/// Registers all 18 Kanban card, stack, diff, squash, and board workflow POST routes ([D-1924]).
void registerKanbanBoardRoutes(KanbanApiRouter router) {
  router.registerPost('/api/cards', (ctx) async {
    final title = ctx.body.requireString(
      'title',
      message: 'Missing required "title".',
    );
    return ctx.bridge.createCard(
      taskId: ctx.body.optionalString('taskId'),
      title: title,
      description: ctx.body.optionalString('description'),
      parentTaskId: ctx.body.optionalString('parentTaskId'),
      baseChangeId: ctx.body.optionalString('baseChangeId'),
      model: ctx.body.optionalString('model'),
      reasoningEffort: ctx.body.optionalString('reasoningEffort') ??
          ctx.body.optionalString('assignedReasoningEffort'),
      executionMode: ctx.body.optionalString('executionMode') ?? 'single',
      autoStart: ctx.body.raw['autoStart'] == true,
      prompt: ctx.body.optionalString('prompt'),
    );
  });

  router.registerPost('/api/cards/run', (ctx) async {
    final taskId = ctx.body.requireString(
      'taskId',
      message: 'Missing required "taskId".',
    );
    final runFuture = ctx.bridge.enqueueRun(
      taskId: taskId,
      prompt: ctx.body.optionalString('prompt'),
      model: ctx.body.optionalString('model'),
      reasoningEffort: ctx.body.optionalString('reasoningEffort'),
      executionMode: ctx.body.optionalString('executionMode') ?? 'single',
    );
    unawaited(runFuture.catchError((_) => <String, dynamic>{}));
    return <String, dynamic>{
      'ok': true,
      'queued': true,
      'taskId': taskId,
      'queuedRuns': ctx.bridge.queuedRunCount,
    };
  });

  router.registerPost('/api/cards/edit', (ctx) async {
    final taskId = (ctx.body.optionalString('taskId') ?? '').trim();
    final relativePath = (ctx.body.optionalString('relativePath') ?? '').trim();
    final content = ctx.body.raw['content'];
    if (taskId.isEmpty || relativePath.isEmpty || content is! String) {
      throw const FormatException(
        'Requires "taskId", "relativePath", and string "content".',
      );
    }
    return ctx.bridge.editCard(
      taskId: taskId,
      relativePath: relativePath,
      content: content,
    );
  });

  router.registerPost('/api/diff', (ctx) {
    return ctx.bridge.getDiff(
      rev: ctx.body.optionalString('rev'),
      taskId: ctx.body.optionalString('taskId') ??
          ctx.body.optionalString('cardId'),
    );
  });

  router.registerPost('/api/squash', (ctx) {
    return ctx.bridge.squash(
      taskId: ctx.body.optionalString('taskId') ??
          ctx.body.optionalString('cardId'),
      message: ctx.body.optionalString('message'),
    );
  });

  router.registerPost('/api/board/create', (ctx) {
    final title = ctx.body.requireString(
      'title',
      message: 'Missing required "title".',
    );
    final budget = ctx.body.optionalMap('budget', rejectNonMap: false);
    final dependsOnCardIds = readDedupedStringList(
      ctx.body,
      'dependsOnCardIds',
    );
    return ctx.bridge.createBoardCard(
      cardId: ctx.body.optionalString('cardId') ??
          ctx.body.optionalString('taskId'),
      title: title,
      description: ctx.body.optionalString('description'),
      acceptanceCriteria: ctx.body.optionalString('acceptanceCriteria'),
      assigneePersonaId: ctx.body.optionalString('assigneePersonaId'),
      reviewerPersonaId: ctx.body.optionalString('reviewerPersonaId'),
      targetWorkspaceDir: ctx.body.optionalString('targetWorkspaceDir'),
      parentTaskId: ctx.body.optionalString('parentTaskId'),
      dependsOnCardIds: dependsOnCardIds,
      assignedModel: ctx.body.optionalString('assignedModel') ??
          ctx.body.optionalString('model'),
      assignedReasoningEffort:
          ctx.body.optionalString('assignedReasoningEffort') ??
              ctx.body.optionalString('reasoningEffort'),
      autoStart: ctx.body.raw['autoStart'] == true,
      maxReworks: (ctx.body.raw['maxReworks'] as num?)?.toInt(),
      maxReplans: (ctx.body.raw['maxReplans'] as num?)?.toInt(),
      budget: budget,
      sortOrder: (ctx.body.raw['sortOrder'] as num?)?.toInt(),
      position: ctx.body.optionalString('position'),
      originChatContextId: ctx.body.optionalString('originChatContextId'),
      originPersonaId: ctx.body.optionalString('originPersonaId'),
    );
  });

  router.registerPost('/api/board/update', (ctx) {
    final cardId = WorkbenchCardIdReader(ctx.body).requireCardId(
      message: 'Missing required "cardId".',
    );
    final patch = Map<String, dynamic>.from(ctx.body.raw);
    patch['cardId'] = cardId;
    if (patch.containsKey('dependsOnCardIds') &&
        patch['dependsOnCardIds'] != null) {
      patch['dependsOnCardIds'] = readDedupedStringList(
        ctx.body,
        'dependsOnCardIds',
      );
    }
    return ctx.bridge.updateBoardCard(patch);
  });

  router.registerPost('/api/board/reorder', (ctx) {
    return ctx.bridge.reorderBoardCards(ctx.body.raw);
  });

  router.registerPost('/api/board/decompose', (ctx) {
    return ctx.bridge.decomposeBoardPreview(ctx.body.raw);
  });

  router.registerPost('/api/board/batch_create', (ctx) {
    final rawItems = ctx.body.optionalList('items');
    if (rawItems == null || rawItems.isEmpty) {
      throw const FormatException(
        'Field "items" must be a non-empty array.',
      );
    }
    for (final entry in rawItems) {
      if (entry is! Map) {
        throw const FormatException(
          'Each entry of "items" must be an object.',
        );
      }
      if (entry.containsKey('dependsOnCardIds') &&
          entry['dependsOnCardIds'] != null) {
        readDedupedStringList(
          WireJsonParamsReader.formatException(
            Map<String, dynamic>.from(entry),
          ),
          'dependsOnCardIds',
        );
      }
    }
    return ctx.bridge.batchCreateBoardCards(ctx.body.raw);
  });

  router.registerPost('/api/board/transition', (ctx) {
    final cardId = (ctx.body.optionalNonEmptyString('cardId') ??
            ctx.body.optionalNonEmptyString('taskId')) ??
        '';
    final toState = (ctx.body.optionalString('toState') ?? '').trim();
    if (cardId.isEmpty || toState.isEmpty) {
      throw const FormatException('Requires "cardId" and "toState".');
    }
    final rawActorType = ctx.body.optionalNonEmptyString('actorType');
    return ctx.bridge.transitionBoardCard(
      cardId: cardId,
      toState: toState,
      comment: ctx.body.optionalString('comment'),
      actorType: rawActorType ?? 'human',
      actorPersonaId: ctx.body.optionalString('actorPersonaId'),
      originChatContextId: ctx.body.optionalString('originChatContextId'),
      originPersonaId: ctx.body.optionalString('originPersonaId'),
      dispatchNextReady: ctx.body.raw['dispatchNextReady'] is bool
          ? ctx.body.raw['dispatchNextReady'] as bool
          : null,
    );
  });

  router.registerPost('/api/board/dispatch', (ctx) {
    final cardId = WorkbenchCardIdReader(ctx.body).requireCardId(
      message: 'Missing required "cardId".',
    );
    return ctx.bridge.dispatchBoardCard(
      cardId: cardId,
      originChatContextId: ctx.body.optionalString('originChatContextId'),
      originPersonaId: ctx.body.optionalString('originPersonaId'),
    );
  });

  router.registerPost('/api/board/answer', (ctx) {
    final cardId = (ctx.body.optionalNonEmptyString('cardId') ??
            ctx.body.optionalNonEmptyString('taskId')) ??
        '';
    final answerText = (ctx.body.optionalString('answerText') ?? '').trim();
    final selectedOption =
        (ctx.body.optionalString('selectedOption') ?? '').trim();
    final continueRun = ctx.body.optionalBool(
      'continueRun',
      message: 'Field "continueRun" must be a boolean.',
    );
    if (cardId.isEmpty ||
        (!continueRun && answerText.isEmpty && selectedOption.isEmpty)) {
      throw const FormatException(
        'Requires "cardId" and non-empty "answerText" or "selectedOption" (or "continueRun": true).',
      );
    }
    final updatedBudget =
        ctx.body.optionalMap('updatedBudget', rejectNonMap: false);
    return ctx.bridge.answerBoardInput(
      cardId: cardId,
      answerText: answerText.isNotEmpty ? answerText : selectedOption,
      selectedOption: selectedOption.isNotEmpty ? selectedOption : null,
      updatedBudget: updatedBudget,
      continueRun: continueRun,
      wait: ctx.body.raw['wait'] == true,
    );
  });

  router.registerPost('/api/board/review', (ctx) {
    final cardId = WorkbenchCardIdReader(ctx.body).requireCardId(
      message: 'Missing required "cardId".',
    );
    return ctx.bridge.triggerBoardReview(
      cardId: cardId,
      reviewerPersonaId: ctx.body.optionalString('reviewerPersonaId'),
      wait: ctx.body.raw['wait'] == true,
    );
  });

  router.registerPost('/api/board/retry_integrate', (ctx) {
    final cardId = WorkbenchCardIdReader(ctx.body).requireCardId(
      message: 'Missing required "cardId".',
    );
    final actorId = ctx.body.optionalNonEmptyString('actorId') ?? 'user';
    return ctx.bridge.boardRetryIntegrate(
      cardId: cardId,
      actorId: actorId,
    );
  });

  router.registerPost('/api/board/archive', (ctx) {
    final cardId = WorkbenchCardIdReader(ctx.body).requireCardId(
      message: 'Missing required "cardId".',
    );
    final abandonChange = ctx.body.optionalBool(
      'abandonChange',
      message: 'Field "abandonChange" must be a boolean.',
    );
    return ctx.bridge.boardArchive(
      cardId: cardId,
      abandonChange: abandonChange,
    );
  });

  router.registerPost('/api/board/delete', (ctx) {
    final cardId = WorkbenchCardIdReader(ctx.body).requireCardId(
      message: 'Missing required "cardId".',
    );
    final abandonChange = ctx.body.optionalNullableBool(
      'abandonChange',
      message: 'Field "abandonChange" must be a boolean.',
    );
    final force = ctx.body.optionalNullableBool(
      'force',
      message: 'Field "force" must be a boolean.',
    );
    return ctx.bridge.boardDelete(
      cardId: cardId,
      abandonChange: abandonChange,
      force: force,
    );
  });

  router.registerPost('/api/board/batch_delete', (ctx) {
    final cardIds = ctx.body.optionalStringList(
      'cardIds',
      trimItems: true,
      allowEmptyItems: false,
      message: 'Field "cardIds" must be an array of non-empty strings.',
    );
    final states = ctx.body.optionalStringList(
      'states',
      trimItems: true,
      allowEmptyItems: false,
      message: 'Field "states" must be an array of non-empty strings.',
    );
    if ((cardIds == null || cardIds.isEmpty) &&
        (states == null || states.isEmpty)) {
      throw const FormatException(
        'Requires at least one of non-empty "cardIds" or "states".',
      );
    }
    final abandonChange = ctx.body.optionalNullableBool(
      'abandonChange',
      message: 'Field "abandonChange" must be a boolean.',
    );
    final force = ctx.body.optionalNullableBool(
      'force',
      message: 'Field "force" must be a boolean.',
    );
    return ctx.bridge.boardBatchDelete(
      cardIds: cardIds,
      states: states,
      abandonChange: abandonChange,
      force: force,
    );
  });

  router.registerPost('/api/board/plan_squash', (ctx) {
    final planDir = ctx.body.optionalString('planDir');
    final cardId = ctx.body.optionalString('cardId') ??
        ctx.body.optionalString('taskId');
    final message = ctx.body.optionalString('message');
    if ((planDir == null || planDir.trim().isEmpty) &&
        (cardId == null || cardId.trim().isEmpty)) {
      throw const FormatException(
        'Requires at least one of "planDir" or "cardId".',
      );
    }
    return ctx.bridge.boardPlanSquash(
      planDir: planDir,
      cardId: cardId,
      message: message,
    );
  });
}
