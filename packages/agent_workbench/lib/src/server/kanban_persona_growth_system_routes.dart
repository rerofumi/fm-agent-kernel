import 'kanban_api_router.dart';

/// Registers all 19 persona, growth, skill, model, reasoning effort, signal,
/// permission, runtime settings, and shutdown routes (5 GET + 14 POST) ([D-1924]).
void registerKanbanPersonaGrowthSystemRoutes(KanbanApiRouter router) {
  router.registerGet('/api/personas', (ctx) {
    return ctx.bridge.listPersonas();
  });

  router.registerGet('/api/personas/inspect', (ctx) {
    final personaId = ctx.query.requireString(
      'personaId',
      message: 'Missing required query "personaId".',
    );
    return ctx.bridge.inspectPersona(personaId: personaId);
  });

  router.registerPost('/api/personas/reload', (ctx) {
    return ctx.bridge.reloadPersonaContext(
      personaId: ctx.body.optionalString('personaId'),
      contextId: ctx.body.optionalString('contextId') ?? 'chat:main',
    );
  });

  router.registerPost('/api/personas/create', (ctx) {
    ctx.body.requireString(
      'personaId',
      message: 'Missing required "personaId".',
    );
    return ctx.bridge.createPersona(ctx.body.raw);
  });

  router.registerPost('/api/personas/update', (ctx) {
    ctx.body.requireString(
      'personaId',
      message: 'Missing required "personaId".',
    );
    return ctx.bridge.updatePersona(ctx.body.raw);
  });

  router.registerPost('/api/personas/delete', (ctx) {
    final personaId = ctx.body.requireString(
      'personaId',
      message: 'Missing required "personaId".',
    );
    return ctx.bridge.deletePersona(personaId: personaId);
  });

  router.registerGet('/api/growth/timeline', (ctx) {
    return ctx.bridge.getGrowthTimeline();
  });

  router.registerGet('/api/growth/status', (ctx) {
    final limitRaw = ctx.query.optionalString('limit') ??
        ctx.query.optionalString('recentJobLimit');
    var limit = 30;
    if (limitRaw != null && limitRaw.trim().isNotEmpty) {
      final parsed = int.tryParse(limitRaw.trim());
      if (parsed == null || parsed <= 0) {
        throw FormatException(
          'Invalid query "limit": "$limitRaw". Expected a positive integer.',
        );
      }
      limit = parsed;
    }
    return ctx.bridge.getGrowthStatus(recentJobLimit: limit);
  });

  router.registerPost('/api/growth/revert', (ctx) {
    final changeId = (ctx.body.optionalString('changeId') ?? '').trim();
    final jobId = (ctx.body.optionalString('jobId') ?? '').trim();
    if (changeId.isEmpty && jobId.isEmpty) {
      throw const FormatException('Requires "changeId" or "jobId".');
    }
    return ctx.bridge.revertGrowth(
      changeId: changeId.isNotEmpty ? changeId : null,
      jobId: jobId.isNotEmpty ? jobId : null,
      reason: ctx.body.optionalString('reason'),
    );
  });

  router.registerPost('/api/growth/reflect', (ctx) {
    return ctx.bridge.triggerReflect(
      personaId: ctx.body.optionalString('personaId'),
      wait: ctx.body.raw['wait'] == true,
    );
  });

  router.registerPost('/api/skills/promote', (ctx) {
    final personaId = (ctx.body.optionalString('personaId') ?? '').trim();
    final skillName = (ctx.body.optionalString('skillName') ?? '').trim();
    if (personaId.isEmpty || skillName.isEmpty) {
      throw const FormatException('Requires "personaId" and "skillName".');
    }
    return ctx.bridge.promoteSharedSkill(
      personaId: personaId,
      skillName: skillName,
    );
  });

  router.registerPost('/api/model', (ctx) {
    final resetToAuto = ctx.body.optionalBool(
      'resetToAuto',
      message: 'Field "resetToAuto" must be a boolean.',
    );
    final model = ctx.body.optionalString('model')?.trim();
    if (!resetToAuto && (model == null || model.isEmpty)) {
      throw const FormatException(
        'Missing required "model" (or set "resetToAuto": true).',
      );
    }
    return ctx.bridge.setModel(
      taskId: ctx.body.optionalString('taskId'),
      personaId: ctx.body.optionalString('personaId'),
      contextId: ctx.body.optionalString('contextId'),
      model: model,
      resetToAuto: resetToAuto,
    );
  });

  router.registerPost('/api/reasoning_effort', (ctx) {
    final rawEffort = ctx.body.requireString(
      'reasoningEffort',
      trim: false,
      allowEmpty: true,
      message: 'Missing or invalid required "reasoningEffort".',
    );
    if (rawEffort.trim().isEmpty) {
      throw const FormatException(
        'Missing or invalid required "reasoningEffort".',
      );
    }
    return ctx.bridge.setReasoningEffort(
      taskId: ctx.body.optionalString('taskId'),
      personaId: ctx.body.optionalString('personaId'),
      contextId: ctx.body.optionalString('contextId'),
      reasoningEffort: rawEffort,
    );
  });

  router.registerPost('/api/signal', (ctx) {
    final signal = ctx.body.requireString(
      'signal',
      message: 'Missing required "signal".',
    );
    final pidRaw = ctx.body.raw['pid'];
    final targetPid = pidRaw is num ? pidRaw.toInt() : null;
    return ctx.bridge.sendSignal(
      signal: signal,
      pid: targetPid,
      taskId: ctx.body.optionalString('taskId'),
      constraintMessage: ctx.body.optionalString('constraintMessage'),
      cascadeChildren: ctx.body.raw['cascadeChildren'] != false,
    );
  });

  router.registerPost('/api/permissions/policy', (ctx) async {
    final autoApprove = ctx.body.optionalNullableBool(
      'autoApprove',
      message: 'Field "autoApprove" must be a boolean.',
    );
    final policy = ctx.body.optionalString('policy');
    return ctx.bridge.setPermissionPolicy(
      autoApprove: autoApprove,
      policy: policy,
    );
  });

  router.registerPost('/api/permissions/respond', (ctx) {
    final requestId = (ctx.body.optionalString('requestId') ?? '').trim();
    final optionId = (ctx.body.optionalString('optionId') ?? '').trim();
    if (requestId.isEmpty || optionId.isEmpty) {
      throw const FormatException(
        'Requires "requestId" and "optionId".',
      );
    }
    return ctx.bridge.respondPermission(
      requestId: requestId,
      optionId: optionId,
    );
  });

  router.registerGet('/api/settings/runtime', (ctx) {
    return ctx.bridge.getRuntimeSettings();
  });

  router.registerPost('/api/settings/runtime', (ctx) {
    final chatSteps = ctx.body.optionalInt(
      'chatMaxStepsPerTurn',
      min: 1,
      max: 1000,
      message:
          'Field "chatMaxStepsPerTurn" must be an integer between 1 and 1000.',
    );
    final kanbanSteps = ctx.body.optionalInt(
      'kanbanMaxStepsPerTurn',
      min: 1,
      max: 1000,
      message:
          'Field "kanbanMaxStepsPerTurn" must be an integer between 1 and 1000.',
    );
    if (chatSteps == null && kanbanSteps == null) {
      throw const FormatException(
        'Requires at least one of "chatMaxStepsPerTurn" or "kanbanMaxStepsPerTurn".',
      );
    }
    return ctx.bridge.updateRuntimeSettings(
      chatMaxStepsPerTurn: chatSteps,
      kanbanMaxStepsPerTurn: kanbanSteps,
    );
  });

  router.registerPost('/api/shutdown', (ctx) async {
    ctx.requestShutdown();
    return <String, dynamic>{'ok': true, 'shuttingDown': true};
  });
}
