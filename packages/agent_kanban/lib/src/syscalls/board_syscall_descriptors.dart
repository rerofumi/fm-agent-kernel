import '../core_deps.dart';
import '../domain/board_card.dart';
import '../ledger/board_coordinator.dart';

/// Legacy flat syscall alias for asynchronous Kanban card dispatch ([D-909], [D-2214]).
const String sysDispatchCardName = 'sys_dispatch_card';

/// Legacy flat syscall alias for Segregation-of-Duties guarded board transitions ([D-906], [D-2214]).
const String sysBoardTransitionName = 'sys_board_transition';

/// Legacy flat syscall alias for listing Kanban board cards ([D-1403], [D-2214]).
const String sysBoardListName = 'sys_board_list';

/// Legacy flat syscall alias for reading one Kanban board card ([D-2109], [D-2214]).
const String sysBoardGetName = 'sys_board_get';

/// Legacy flat syscall alias for updating Kanban board card metadata ([D-1403], [D-2214]).
const String sysBoardUpdateName = 'sys_board_update';

/// Legacy flat syscall alias for reordering Kanban board cards ([D-1403], [D-2214]).
const String sysBoardReorderName = 'sys_board_reorder';

/// Canonical single-source [ServiceCommandSpec] builders for the 6 Kanban board
/// commands (`dispatch_card`, `board_transition`, `board_list`, `board_get`,
/// `board_update`, `board_reorder`) ([D-2207], [D-2214]).
///
/// Uses normalized permissions (`CapRight.read` / `CapRight.writeCow`) with
/// automatic Ring 0 `'svc:kanban'` scoping — no manual name-branching patches
/// or provisional `CapRight.vcsTx` / `CapRight.llmInfer` rights.
List<ServiceCommandSpec> buildBoardCommandSpecs({
  required BoardCoordinator? Function(
    ServiceCommandBindingContext sessionContext,
  ) boardCoordinatorProvider,
  String? Function(ServiceCommandBindingContext sessionContext)?
      sessionContextIdProvider,
  void Function(TeamEvent event)? onTeamEvent,
  DateTime Function()? clock,
}) {
  final effectiveClock = clock ?? DateTime.now;

  String callerPersonaIdFor(ExecutionRoots roots) =>
      roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a';

  ({String? streamContextId, String? originPersonaId}) resolveOriginChat(
    ServiceCommandBindingContext sessionContext,
  ) {
    final rawCtx = sessionContextIdProvider?.call(sessionContext)?.trim();
    if (rawCtx == null || rawCtx.isEmpty) {
      return (streamContextId: null, originPersonaId: null);
    }
    final roots = sessionContext.bootstrap.executionRoots;
    final callerPersonaId = callerPersonaIdFor(roots);
    final resolved = ChatTimelineStore.resolveStreamContextId(
      isBotMode: roots.isBotMode,
      personaId: callerPersonaId,
      contextId: rawCtx,
    );
    if (resolved == null) {
      return (streamContextId: null, originPersonaId: null);
    }
    final originPersona =
        resolved == 'chat:group' ? 'group' : callerPersonaId;
    return (streamContextId: resolved, originPersonaId: originPersona);
  }

  String? extractCardIdFromContextId(String? rawContextId) {
    final trimmed = rawContextId?.trim();
    if (trimmed == null || !trimmed.startsWith('card:')) {
      return null;
    }
    var rest = trimmed.substring('card:'.length);
    if (rest.endsWith(':review')) {
      rest = rest.substring(0, rest.length - ':review'.length);
    }
    final clean = rest.trim();
    return clean.isEmpty ? null : clean;
  }

  BoardCard? resolveCurrentCard(
    ServiceCommandBindingContext sessionContext,
    BoardCoordinator coordinator,
  ) {
    final rawCtx = sessionContextIdProvider?.call(sessionContext);
    final contextCardId = extractCardIdFromContextId(rawCtx);
    if (contextCardId != null) {
      final byContext = coordinator.getCard(contextCardId);
      if (byContext != null) {
        return byContext;
      }
    }
    final hostRoot = sessionContext.bootstrap.workspaceHostRoot.trim();
    if (hostRoot.isNotEmpty) {
      for (final card in coordinator.cards) {
        final wsRoot = card.workspaceRoot.trim();
        if (wsRoot.isNotEmpty &&
            HostPathUtils.pathsEqual(wsRoot, hostRoot, makeAbsolute: true)) {
          return card;
        }
      }
    }
    return null;
  }

  bool isVirtualWorkspaceAlias(String path) {
    final normalized = path.trim().replaceAll(r'\', '/');
    return normalized == '/workspace' || normalized == '/workspace/';
  }

  String resolveEffectiveTargetWorkspaceDir(
    ServiceCommandBindingContext sessionContext,
    BoardCoordinator coordinator, {
    String? explicitTargetDir,
    String? parentTaskId,
    BoardCard? currentCard,
  }) {
    final cleanExplicit = explicitTargetDir?.trim();
    if (cleanExplicit != null &&
        cleanExplicit.isNotEmpty &&
        !isVirtualWorkspaceAlias(cleanExplicit)) {
      return cleanExplicit;
    }
    final cleanParentId = parentTaskId?.trim();
    if (cleanParentId != null && cleanParentId.isNotEmpty) {
      final parentTarget =
          coordinator.getCard(cleanParentId)?.targetWorkspaceDir.trim();
      if (parentTarget != null && parentTarget.isNotEmpty) {
        return parentTarget;
      }
    }
    final activeCard =
        currentCard ?? resolveCurrentCard(sessionContext, coordinator);
    final activeTarget = activeCard?.targetWorkspaceDir.trim();
    if (activeTarget != null && activeTarget.isNotEmpty) {
      return activeTarget;
    }
    return sessionContext.bootstrap.workspaceHostRoot;
  }

  void emitTeam(ServiceCommandBindingContext sessionContext, TeamEvent event) {
    onTeamEvent?.call(event);
    boardCoordinatorProvider(sessionContext)?.emitTeamEvent(event);
  }

  SyscallAccessContext buildAccessContext(
    ServiceCommandBindingContext sessionContext,
    ProcessControlBlock pcb,
  ) =>
      SyscallAccessContext(
        executionRoots: sessionContext.bootstrap.executionRoots,
        runPhase: sessionContext.bootstrap.runPhase,
        isConsultSession: sessionContext.bootstrap.isConsultSession,
        isGroupChatSession: false,
        pcb: pcb,
      );

  SyscallAccessGuard buildLegacyBoardGuard(String displayToolName) =>
      SyscallAccessGuard.compose(<SyscallAccessGuard>[
        SyscallAccessGuard.denyRing3(
          message: 'Ring 3 child workers cannot invoke $displayToolName.',
        ),
        SyscallAccessGuard.denyConsultSession(
          reason: 'CONSULT_SESSION_READ_ONLY',
          message:
              'Board mutation syscalls are forbidden inside a read-only consultation session.',
        ),
        SyscallAccessGuard.requireBotMode(
          message:
              'Persona collaboration and board syscalls require Bot Mode (--bot-home).',
        ),
        SyscallAccessGuard.requireTaskPhase(
          messageBuilder: (phase) =>
              'Persona collaboration syscalls are only permitted during Task Phase (current: ${phase.wireValue}).',
        ),
      ]);

  final extendedBoardGuard = SyscallAccessGuard.compose(<SyscallAccessGuard>[
    SyscallAccessGuard.denyRing3(
      message: 'Ring 3 child workers cannot invoke board syscalls.',
    ),
    SyscallAccessGuard.denyConsultSession(
      reason: 'CONSULT_MUTATION_DENIED',
      message:
          'Board syscalls are forbidden inside a read-only consultation session.',
    ),
    SyscallAccessGuard.requireBotMode(
      message: 'Board syscalls require Bot Mode (--bot-home).',
    ),
    SyscallAccessGuard.requireTaskPhase(
      messageBuilder: (phase) =>
          'Board syscalls are only permitted during Task Phase (current: ${phase.wireValue}).',
    ),
  ]);

  SessionBoundPreconditionChecker guardPrecondition(SyscallAccessGuard guard) =>
      (sessionContext, pcb, _) async => guard.evaluate(
            buildAccessContext(sessionContext, pcb),
          );

  SyscallExposurePolicy boardExposure({required bool opensPassGate}) =>
      SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        allowedInGroupChat: true,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: opensPassGate,
      );

  const missingCoordinatorError = SyscallError(
    code: SyscallErrorCode.eio,
    reason: 'BOARD_COORDINATOR_UNAVAILABLE',
    message: 'No BoardCoordinator is attached to this session.',
    recoverable: false,
  );

  return <ServiceCommandSpec>[
    // -------------------------------------------------------------------------
    // 1. dispatch_card (direct -> kanban_dispatch_card)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'dispatch_card',
      description:
          'Create a persistent Kanban board card with an isolated Jujutsu workspace and optionally dispatch it asynchronously to the assigned persona via BoardEventBus without blocking the current turn.',
      inputSchema: _dispatchCardInputSchema,
      example: const <String, dynamic>{
        'title': 'Implement feature',
        'description': 'Implement the requested change.',
        'acceptanceCriteria': 'All unit tests pass.',
        'assigneePersonaId': 'coder',
      },
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.writeCow,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: boardExposure(opensPassGate: true),
      opensPassGateOnMutation: true,
      applyIoCap: false,
      legacyAliases: const <String>[sysDispatchCardName],
      displayKind: 'edit',
      formatDisplayTitle: (args) => 'Dispatch card: ${args['title'] ?? ''}',
      checkPreconditions:
          guardPrecondition(buildLegacyBoardGuard('kanban_dispatch_card')),
      validateArgs: (args) {
        return SyscallArgsReader.validate(args, (reader) {
          reader.requireString(
            'title',
            reason: 'INVALID_CARD_TITLE',
            message: 'Argument "title" must be a non-empty string.',
          );
          reader.requireString(
            'description',
            trim: false,
            allowEmpty: true,
            message: 'Argument "description" must be a string.',
          );
          reader.requireString(
            'acceptanceCriteria',
            message:
                'Argument "acceptanceCriteria" must be a non-empty string.',
          );
          reader.requireString(
            'assigneePersonaId',
            reason: 'INVALID_PERSONA_ID',
            message: 'Argument "assigneePersonaId" must be a non-empty string.',
          );
          reader.optionalString(
            'reviewerPersonaId',
            trim: false,
            reason: 'INVALID_PERSONA_ID',
            message:
                'Argument "reviewerPersonaId" must be a string when provided.',
          );
          final cardId = reader.optionalString(
            'cardId',
            trim: true,
            reason: 'INVALID_CARD_ID',
            message: 'Argument "cardId" must be a string when provided.',
          );
          if (cardId != null) {
            final idErr = BoardCard.validateCardId(cardId);
            if (idErr != null) {
              throw SyscallArgValidationException(idErr);
            }
          }
          reader.optionalBool(
            'autoStart',
            defaultValue: true,
            message: 'Argument "autoStart" must be a boolean.',
          );
          reader.optionalInt(
            'maxReworks',
            min: 0,
            reason: 'INVALID_CARD_LIMITS',
            message: 'Argument "maxReworks" must be a non-negative integer.',
          );
          reader.optionalInt(
            'maxReplans',
            min: 0,
            reason: 'INVALID_CARD_LIMITS',
            message: 'Argument "maxReplans" must be a non-negative integer.',
          );
          reader.optionalMap(
            'budget',
            reason: 'INVALID_CARD_BUDGET',
            message: 'Argument "budget" must be an object when provided.',
          );
          reader.optionalStringList(
            'dependsOnCardIds',
            trimItems: true,
            allowEmptyItems: false,
            reason: 'INVALID_ARGS',
            message:
                'Argument "dependsOnCardIds" must be an array of non-empty strings when provided.',
          );
          final rawReasoningEffort = args['assignedReasoningEffort'];
          if (rawReasoningEffort != null) {
            final parsedEffort = ReasoningEffort.parseOptional(
              rawReasoningEffort,
              fieldName: 'assignedReasoningEffort',
            );
            if (!parsedEffort.ok) {
              throw SyscallArgValidationException(parsedEffort.error!);
            }
          }
        });
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final card = result.value!['card'];
        return <String, dynamic>{
          if (card is Map) 'cardId': card['cardId'],
          if (card is Map) 'state': card['state'],
          'autoStarted': result.value!['autoStarted'],
        };
      },
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final coordinator = boardCoordinatorProvider(sessionContext);
          if (coordinator == null) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              missingCoordinatorError,
            );
          }

          final bootstrap = sessionContext.bootstrap;
          final roots = bootstrap.executionRoots;
          final callerPersonaId = callerPersonaIdFor(roots);
          final agentHomeDir = roots.agentHomeDir!;
          final rawAssignee = reader.requireString(
            'assigneePersonaId',
            reason: 'INVALID_PERSONA_ID',
          );
          final assigneeRes = CardMutationValidator.validateOptionalPersona(
            rawPersonaId: rawAssignee,
            agentHomeDir: agentHomeDir,
            isBotMode: true,
            roleLabel: 'Assignee persona',
          );
          if (!assigneeRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              assigneeRes.error!,
            );
          }
          final resolvedAssignee = assigneeRes.value!;

          final rawReviewer = reader.optionalString(
            'reviewerPersonaId',
            trim: true,
            emptyAsNull: true,
            reason: 'INVALID_PERSONA_ID',
          );
          final reviewerRes = CardMutationValidator.validateOptionalPersona(
            rawPersonaId: rawReviewer,
            agentHomeDir: agentHomeDir,
            isBotMode: true,
            roleLabel: 'Reviewer persona',
          );
          if (!reviewerRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              reviewerRes.error!,
            );
          }
          final resolvedReviewer = reviewerRes.value;
          final sodErr = CardMutationValidator.validateSegregationOfDuties(
            cardId: reader.optionalString('cardId', trim: true) ?? '',
            assigneePersonaId: resolvedAssignee,
            reviewerPersonaId: resolvedReviewer,
          );
          if (sodErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(sodErr);
          }

          final rawModel = reader.optionalString(
            'assignedModel',
            trim: true,
            emptyAsNull: true,
          );
          final modelEffortRes =
              CardMutationValidator.validateModelAndEffortPatch(
            rawModelOrUnset: rawModel ?? CardMutationValidator.unset,
            rawEffortOrUnset: exec.args.containsKey('assignedReasoningEffort')
                ? exec.args['assignedReasoningEffort']
                : CardMutationValidator.unset,
            modelPolicy: bootstrap.modelPolicy,
          );
          if (!modelEffortRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              modelEffortRes.error!,
            );
          }
          final String? assignedModel = identical(
            modelEffortRes.value!.canonicalModel,
            CardMutationValidator.unset,
          )
              ? null
              : modelEffortRes.value!.canonicalModel as String?;
          final String? assignedReasoningEffort = identical(
            modelEffortRes.value!.canonicalEffort,
            CardMutationValidator.unset,
          )
              ? null
              : (modelEffortRes.value!.canonicalEffort as ReasoningEffort?)
                  ?.wireValue;

          CardBudget budget = const CardBudget();
          final budgetMap = reader.optionalMap(
            'budget',
            reason: 'INVALID_CARD_BUDGET',
          );
          if (budgetMap != null) {
            try {
              budget = CardBudget.fromJson(budgetMap);
            } on FormatException catch (e) {
              return SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_CARD_BUDGET',
                  message: e.message,
                  recoverable: true,
                ),
              );
            }
            final budgetErr = CardMutationValidator.validateLimitsAndBudget(
              budget: budget,
            );
            if (budgetErr != null) {
              return SyscallResult<Map<String, dynamic>>.failure(budgetErr);
            }
          }

          final autoStart =
              reader.optionalBool('autoStart', defaultValue: true);
          final dependsOnCardIds = reader.optionalStringList(
                'dependsOnCardIds',
                trimItems: true,
                allowEmptyItems: false,
              ) ??
              const <String>[];
          final rawPosition = reader.optionalString(
            'position',
            trim: true,
            emptyAsNull: true,
          );
          if (rawPosition != null &&
              rawPosition.toLowerCase() != 'top' &&
              rawPosition.toLowerCase() != 'bottom') {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_ARGS',
                message:
                    'Argument "position" must be "top" or "bottom" (got "$rawPosition").',
                recoverable: true,
              ),
            );
          }
          final parentTaskId = reader.optionalString('parentTaskId', trim: true);
          final currentCard = resolveCurrentCard(sessionContext, coordinator);
          final effectiveTargetDir = resolveEffectiveTargetWorkspaceDir(
            sessionContext,
            coordinator,
            explicitTargetDir: reader.optionalString(
              'targetWorkspaceDir',
              trim: true,
              emptyAsNull: true,
            ),
            parentTaskId: parentTaskId,
            currentCard: currentCard,
          );
          final originChat = resolveOriginChat(sessionContext);
          final effectiveOriginChatContextId =
              originChat.streamContextId ?? currentCard?.originChatContextId;
          final effectiveOriginPersonaId =
              originChat.streamContextId != null
                  ? originChat.originPersonaId
                  : currentCard?.originPersonaId;

          final unmetForAutoStart = <String>[];
          if (autoStart && dependsOnCardIds.isNotEmpty) {
            final seenDeps = <String>{};
            for (final depId in dependsOnCardIds) {
              if (!seenDeps.add(depId)) {
                continue;
              }
              final dep = coordinator.getCard(depId);
              if (dep != null &&
                  !coordinator.ledger.isDependencySatisfiedLocked(dep)) {
                unmetForAutoStart.add(depId);
              }
            }
          }
          final deferredUntilDependenciesIntegrated =
              autoStart && unmetForAutoStart.isNotEmpty;
          final effectiveAutoStart =
              deferredUntilDependenciesIntegrated ? false : autoStart;
          final effectiveInitialState = deferredUntilDependenciesIntegrated
              ? BoardCardState.backlog
              : null;

          final createRes = await coordinator.createCard(
            cardId: reader.optionalString(
              'cardId',
              trim: true,
              reason: 'INVALID_CARD_ID',
            ),
            title: reader.requireString('title', reason: 'INVALID_CARD_TITLE'),
            description: reader
                .requireString('description', trim: false, allowEmpty: true)
                .trim(),
            acceptanceCriteria: reader.requireString('acceptanceCriteria'),
            parentTaskId: parentTaskId,
            targetWorkspaceDir: effectiveTargetDir,
            assigneePersonaId: resolvedAssignee,
            reviewerPersonaId: resolvedReviewer,
            assignedModel: assignedModel,
            assignedReasoningEffort: assignedReasoningEffort,
            initialState: effectiveInitialState,
            autoStart: effectiveAutoStart,
            maxReworks: reader.optionalInt(
                  'maxReworks',
                  min: 0,
                  defaultValue: BoardCard.defaultMaxReworks,
                  reason: 'INVALID_CARD_LIMITS',
                ) ??
                BoardCard.defaultMaxReworks,
            maxReplans: reader.optionalInt(
                  'maxReplans',
                  min: 0,
                  defaultValue: BoardCard.defaultMaxReplans,
                  reason: 'INVALID_CARD_LIMITS',
                ) ??
                BoardCard.defaultMaxReplans,
            budget: budget,
            position: rawPosition?.toLowerCase(),
            originChatContextId: effectiveOriginChatContextId,
            originPersonaId: effectiveOriginPersonaId,
            dependsOnCardIds: dependsOnCardIds,
            actorType: BoardActorType.bot,
            actorId: callerPersonaId,
          );
          if (!createRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              createRes.error!,
            );
          }

          final card = createRes.value!;
          final unmetAfterCreate =
              coordinator.ledger.unmetDependencyCardIds(card.cardId);
          emitTeam(
            sessionContext,
            TeamEvent(
              kind: TeamEventKind.cardDispatched,
              personaId: callerPersonaId,
              targetPersonaId: resolvedAssignee,
              contextId: 'card:${card.cardId}',
              runPhase: 'task',
              summary:
                  'Dispatched card "${card.cardId}" (${card.title}) to @$resolvedAssignee (autoStart=$effectiveAutoStart).',
              timestampUtc: effectiveClock().toUtc().toIso8601String(),
              details: <String, dynamic>{
                'cardId': card.cardId,
                'autoStarted': effectiveAutoStart,
                if (deferredUntilDependenciesIntegrated)
                  'deferredUntilDependenciesIntegrated': true,
                if (unmetAfterCreate.isNotEmpty)
                  'unmetDependencyCardIds': unmetAfterCreate,
                'reviewerPersonaId': ?resolvedReviewer,
              },
            ),
          );

          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'card': <String, dynamic>{
              ...card.toJson(),
              'unmetDependencyCardIds': unmetAfterCreate,
            },
            'autoStarted': effectiveAutoStart,
            if (deferredUntilDependenciesIntegrated) ...<String, dynamic>{
              'deferredUntilDependenciesIntegrated': true,
              'unmetDependencyCardIds': unmetAfterCreate,
            },
          });
        },
      ),
    ),

    // -------------------------------------------------------------------------
    // 2. board_transition (direct -> kanban_board_transition)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'board_transition',
      description:
          'Transition a Kanban board card state through the kernel Segregation-of-Duties gate as your current Bot persona.',
      inputSchema: _boardTransitionInputSchema,
      example: const <String, dynamic>{
        'cardId': 'card-1',
        'toState': 'review',
        'comment': 'Ready for review.',
      },
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.writeCow,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: boardExposure(opensPassGate: true),
      opensPassGateOnMutation: true,
      applyIoCap: false,
      legacyAliases: const <String>[sysBoardTransitionName],
      displayKind: 'edit',
      formatDisplayTitle: (args) =>
          'Board ${args['cardId'] ?? ''} -> ${args['toState'] ?? ''}',
      checkPreconditions:
          guardPrecondition(buildLegacyBoardGuard('kanban_board_transition')),
      validateArgs: (args) {
        return SyscallArgsReader.validate(args, (reader) {
          reader.requireString(
            'cardId',
            reason: 'INVALID_CARD_ID',
            message: 'Argument "cardId" must be a non-empty string.',
          );
          reader.requireEnum<BoardCardState>(
            'toState',
            BoardCardState.values,
            (s) => s.wireValue,
            reason: 'INVALID_CARD_STATE',
            message: 'Invalid target board state "${args['toState']}".',
          );
          reader.optionalString(
            'comment',
            trim: false,
            message: 'Argument "comment" must be a string when provided.',
          );
        });
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'cardId': v['cardId'],
          'fromState': v['fromState'],
          'toState': v['toState'],
          'wasRework': v['wasRework'],
          'wasEscalatedToNeedsInput': v['wasEscalatedToNeedsInput'],
        };
      },
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final coordinator = boardCoordinatorProvider(sessionContext);
          if (coordinator == null) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              missingCoordinatorError,
            );
          }

          final callerPersonaId =
              callerPersonaIdFor(sessionContext.bootstrap.executionRoots);
          final cardId = reader.requireString(
            'cardId',
            reason: 'INVALID_CARD_ID',
          );
          final toState = reader.requireEnum<BoardCardState>(
            'toState',
            BoardCardState.values,
            (s) => s.wireValue,
            reason: 'INVALID_CARD_STATE',
          );
          final comment = reader.optionalString('comment', trim: false);

          // Automatically bind originating chat stream when starting an unlinked card from chat ([D-1403]).
          final originChat = resolveOriginChat(sessionContext);
          if (originChat.streamContextId != null &&
              (toState == BoardCardState.ready ||
                  toState == BoardCardState.inProgress)) {
            final existingCard = coordinator.getCard(cardId);
            if (existingCard != null &&
                existingCard.originChatContextId == null &&
                (existingCard.state == BoardCardState.backlog ||
                    existingCard.state == BoardCardState.ready ||
                    existingCard.state == BoardCardState.paused)) {
              await coordinator.updateCard(
                cardId: cardId,
                originChatContextId: originChat.streamContextId,
                originPersonaId: originChat.originPersonaId,
                actorType: BoardActorType.bot,
                actorId: callerPersonaId,
              );
            }
          }

          // Kernel strictly binds actorType=bot and actorPersonaId=callerPersonaId ([D-909] §1.2(3)).
          final res = await coordinator.transitionCard(
            cardId: cardId,
            toState: toState,
            actorType: BoardActorType.bot,
            actorPersonaId: callerPersonaId,
            comment: comment,
          );
          if (!res.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(res.error!);
          }

          final outcome = res.value!;
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'cardId': outcome.card.cardId,
            'fromState': outcome.fromState.wireValue,
            'toState': outcome.toState.wireValue,
            'wasRework': outcome.wasRework,
            'wasEscalatedToNeedsInput': outcome.wasEscalatedToNeedsInput,
            'escalationReason': ?outcome.escalationReason,
            'card': outcome.card.toJson(),
          });
        },
      ),
    ),

    // -------------------------------------------------------------------------
    // 3. board_list (direct -> kanban_board_list, read)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'board_list',
      description:
          'List Kanban board cards ordered by priority (sortOrder, createdAtUtc, cardId) with optional filters and available persona IDs.',
      inputSchema: _boardListInputSchema,
      example: const <String, dynamic>{'column': 'in_progress'},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: boardExposure(opensPassGate: false),
      opensPassGateOnMutation: false,
      applyIoCap: false,
      legacyAliases: const <String>[sysBoardListName],
      displayKind: 'read',
      formatDisplayTitle: (_) => 'List board cards',
      checkPreconditions: guardPrecondition(extendedBoardGuard),
      validateArgs: (args) {
        return SyscallArgsReader.validate(args, (reader) {
          final col = reader.optionalString(
            'column',
            trim: true,
            emptyAsNull: true,
          );
          if (col != null && BoardColumnKind.tryParse(col) == null) {
            throw SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_BOARD_COLUMN',
                message: 'Unknown board column "$col".',
                recoverable: true,
              ),
            );
          }
          final stateStr = reader.optionalString(
            'state',
            trim: true,
            emptyAsNull: true,
          );
          if (stateStr != null && BoardCardState.tryParse(stateStr) == null) {
            throw SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_CARD_STATE',
                message: 'Unknown board card state "$stateStr".',
                recoverable: true,
              ),
            );
          }
          reader.optionalString('assigneePersonaId', trim: true);
          reader.optionalBool('onlyCurrentWorkspace', defaultValue: false);
        });
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final cards = result.value!['cards'];
        return <String, dynamic>{
          'count': cards is List ? cards.length : 0,
        };
      },
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final coordinator = boardCoordinatorProvider(sessionContext);
          if (coordinator == null) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              missingCoordinatorError,
            );
          }

          final bootstrap = sessionContext.bootstrap;
          final colStr = reader.optionalString(
            'column',
            trim: true,
            emptyAsNull: true,
          );
          final colFilter =
              colStr != null ? BoardColumnKind.tryParse(colStr) : null;
          final stateStr = reader.optionalString(
            'state',
            trim: true,
            emptyAsNull: true,
          );
          final stateFilter =
              stateStr != null ? BoardCardState.tryParse(stateStr) : null;
          final assigneeFilter = reader.optionalString(
            'assigneePersonaId',
            trim: true,
            emptyAsNull: true,
          );
          final onlyCurrentWs = reader.optionalBool(
            'onlyCurrentWorkspace',
            defaultValue: false,
          );
          final currentWs = resolveEffectiveTargetWorkspaceDir(
            sessionContext,
            coordinator,
          );

          final filtered = coordinator.cards.where((c) {
            if (colFilter != null && c.resolveColumn() != colFilter) {
              return false;
            }
            if (stateFilter != null && c.state != stateFilter) {
              return false;
            }
            if (assigneeFilter != null &&
                (c.assigneePersonaId == null ||
                    c.assigneePersonaId!.toLowerCase() !=
                        assigneeFilter.toLowerCase())) {
              return false;
            }
            if (onlyCurrentWs &&
                !HostPathUtils.pathsEqual(
                  c.targetWorkspaceDir,
                  currentWs,
                  makeAbsolute: true,
                )) {
              return false;
            }
            return true;
          }).toList(growable: false)
            ..sort(BoardCard.comparePriority);

          final summaries = filtered
              .map(
                (c) => <String, dynamic>{
                  'cardId': c.cardId,
                  'title': c.title,
                  'state': c.state.wireValue,
                  'column': c.resolveColumn().wireValue,
                  'sortOrder': c.sortOrder,
                  'assigneePersonaId': c.assigneePersonaId,
                  'reviewerPersonaId': c.reviewerPersonaId,
                  'targetWorkspaceDir': c.targetWorkspaceDir,
                  'parentTaskId': c.parentTaskId,
                  'hasConflicts': c.hasConflicts,
                  'conflictedFiles': List<String>.from(c.conflictedFiles),
                  'diagnosticReason': c.diagnosticReason,
                  'dependsOnCardIds': List<String>.from(c.dependsOnCardIds),
                  'unmetDependencyCardIds':
                      coordinator.ledger.unmetDependencyCardIds(c.cardId),
                  'integrationStatus': c.integrationStatus.wireValue,
                  'integratedCommitId': c.integratedCommitId,
                  'integrationMergeChangeId': c.integrationMergeChangeId,
                  'finalizerCommitId': c.finalizerCommitId,
                  'squashedChangeId': c.squashedChangeId,
                  'squashedCommitId': c.squashedCommitId,
                  'workspaceArchived': c.workspaceArchived,
                },
              )
              .toList(growable: false);

          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'cards': summaries,
            'availablePersonas': listPersonaIdsInBotHome(
              bootstrap.executionRoots.agentHomeDir!,
            ),
          });
        },
      ),
    ),

    // -------------------------------------------------------------------------
    // 4. board_get (direct -> kanban_board_get, read)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'board_get',
      description:
          'Read one Kanban board card including description, acceptance criteria, and recent discussionLog entries (Read-Only).',
      inputSchema: _boardGetInputSchema,
      example: const <String, dynamic>{
        'cardId': 'card-1',
        'discussionLimit': 20,
      },
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: boardExposure(opensPassGate: false),
      opensPassGateOnMutation: false,
      applyIoCap: true,
      cappedTextFields: const <String>[
        'description',
        'acceptanceCriteria',
        'discussionLog',
      ],
      legacyAliases: const <String>[sysBoardGetName],
      displayKind: 'read',
      formatDisplayTitle: (args) =>
          'Get board card ${args['cardId'] ?? ''}'.trim(),
      checkPreconditions: guardPrecondition(extendedBoardGuard),
      validateArgs: (args) {
        return SyscallArgsReader.validate(args, (reader) {
          reader.requireString(
            'cardId',
            reason: 'INVALID_CARD_ID',
            message: 'Argument "cardId" must be a non-empty string.',
          );
          final rawLimit = args['discussionLimit'];
          if (rawLimit != null) {
            if (rawLimit is! int || rawLimit < 1 || rawLimit > 100) {
              throw const SyscallArgValidationException(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_DISCUSSION_LIMIT',
                  message:
                      'Argument "discussionLimit" must be an integer between 1 and 100.',
                  recoverable: true,
                ),
              );
            }
          }
        });
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        final log = v['discussionLog'];
        return <String, dynamic>{
          'cardId': v['cardId'],
          'discussionCount': log is List ? log.length : 0,
          'discussionTruncated': v['discussionTruncated'],
        };
      },
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final coordinator = boardCoordinatorProvider(sessionContext);
          if (coordinator == null) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              missingCoordinatorError,
            );
          }
          final cardId = reader.requireString(
            'cardId',
            reason: 'INVALID_CARD_ID',
          );
          final card = coordinator.getCard(cardId);
          if (card == null) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'CARD_NOT_FOUND',
                message: 'Board card "$cardId" was not found.',
                recoverable: true,
              ),
            );
          }
          final limit = reader.optionalInt(
                'discussionLimit',
                min: 1,
                max: 100,
                reason: 'INVALID_DISCUSSION_LIMIT',
              ) ??
              20;
          final totalCount = card.discussionLog.length;
          final start = totalCount > limit ? totalCount - limit : 0;
          final sliced = card.discussionLog.sublist(start);
          final redactor = coordinator.store.redactor;
          String safe(String raw) => redactor.redactString(raw);
          final discussionJson = sliced.map((entry) {
            final json = entry.toJson();
            final message = json['message'];
            if (message is String) {
              json['message'] = redactor.redactString(message);
            }
            final actorId = json['actorId'];
            if (actorId is String) {
              json['actorId'] = redactor.redactString(actorId);
            }
            return json;
          }).toList(growable: false);

          return SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{
              'cardId': card.cardId,
              'title': safe(card.title),
              'state': card.state.wireValue,
              'column': card.resolveColumn().wireValue,
              'sortOrder': card.sortOrder,
              'assigneePersonaId': card.assigneePersonaId,
              'reviewerPersonaId': card.reviewerPersonaId,
              'targetWorkspaceDir': card.targetWorkspaceDir,
              'parentTaskId': card.parentTaskId,
              'hasConflicts': card.hasConflicts,
              'conflictedFiles': List<String>.from(card.conflictedFiles),
              'diagnosticReason': card.diagnosticReason == null
                  ? null
                  : safe(card.diagnosticReason!),
              'dependsOnCardIds': List<String>.from(card.dependsOnCardIds),
              'unmetDependencyCardIds':
                  coordinator.ledger.unmetDependencyCardIds(card.cardId),
              'integrationStatus': card.integrationStatus.wireValue,
              'integratedCommitId': card.integratedCommitId,
              'integrationMergeChangeId': card.integrationMergeChangeId,
              'finalizerCommitId': card.finalizerCommitId,
              'squashedChangeId': card.squashedChangeId,
              'squashedCommitId': card.squashedCommitId,
              'workspaceArchived': card.workspaceArchived,
              'description': safe(card.description),
              'acceptanceCriteria': safe(card.acceptanceCriteria),
              'discussionLog': discussionJson,
              'discussionTotalCount': totalCount,
              'discussionTruncated': totalCount > limit,
              'pendingInput': card.pendingInput?.toJson(),
              'originChatContextId': card.originChatContextId == null
                  ? null
                  : safe(card.originChatContextId!),
              'originPersonaId': card.originPersonaId == null
                  ? null
                  : safe(card.originPersonaId!),
            },
          );
        },
      ),
    ),

    // -------------------------------------------------------------------------
    // 5. board_update (direct -> kanban_board_update, write)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'board_update',
      description:
          'Update an existing Kanban board card metadata (title, description, acceptanceCriteria, assignee, reviewer, parentTaskId, model, reasoning effort, limits, budget).',
      inputSchema: _boardUpdateInputSchema,
      example: const <String, dynamic>{
        'cardId': 'card-1',
        'title': 'Updated title',
      },
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.writeCow,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: boardExposure(opensPassGate: true),
      opensPassGateOnMutation: true,
      applyIoCap: false,
      legacyAliases: const <String>[sysBoardUpdateName],
      displayKind: 'edit',
      formatDisplayTitle: (args) =>
          'Update card ${args['cardId'] ?? ''}'.trim(),
      checkPreconditions: guardPrecondition(extendedBoardGuard),
      validateArgs: (args) {
        return SyscallArgsReader.validate(args, (reader) {
          reader.requireString(
            'cardId',
            reason: 'INVALID_CARD_ID',
            message: 'Argument "cardId" must be a non-empty string.',
          );
          reader.optionalString('title', trim: false);
          reader.optionalString('description', trim: false);
          reader.optionalString('acceptanceCriteria', trim: false);
          reader.optionalInt(
            'maxReworks',
            min: 0,
            reason: 'INVALID_CARD_LIMITS',
          );
          reader.optionalInt(
            'maxReplans',
            min: 0,
            reason: 'INVALID_CARD_LIMITS',
          );
          reader.optionalMap('budget', reason: 'INVALID_CARD_BUDGET');
          reader.optionalStringList(
            'dependsOnCardIds',
            trimItems: true,
            allowEmptyItems: false,
            reason: 'INVALID_ARGS',
            message:
                'Argument "dependsOnCardIds" must be an array of non-empty strings when provided.',
          );
        });
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final card = result.value!['card'];
        return <String, dynamic>{
          if (card is Map) 'cardId': card['cardId'],
          if (card is Map) 'state': card['state'],
        };
      },
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final coordinator = boardCoordinatorProvider(sessionContext);
          if (coordinator == null) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              missingCoordinatorError,
            );
          }

          final bootstrap = sessionContext.bootstrap;
          final roots = bootstrap.executionRoots;
          final callerPersonaId = callerPersonaIdFor(roots);
          final agentHomeDir = roots.agentHomeDir!;
          final cardId = reader.requireString(
            'cardId',
            reason: 'INVALID_CARD_ID',
          );

          final assigneePatchRes = _parseOptionalPersonaPatch(
            args: exec.args,
            key: 'assigneePersonaId',
            agentHomeDir: agentHomeDir,
            roleLabel: 'Assignee persona',
          );
          if (!assigneePatchRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              assigneePatchRes.error!,
            );
          }
          final assigneeArg = assigneePatchRes.value;

          final reviewerPatchRes = _parseOptionalPersonaPatch(
            args: exec.args,
            key: 'reviewerPersonaId',
            agentHomeDir: agentHomeDir,
            roleLabel: 'Reviewer persona',
          );
          if (!reviewerPatchRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              reviewerPatchRes.error!,
            );
          }
          final reviewerArg = reviewerPatchRes.value;

          final modelEffortRes =
              CardMutationValidator.validateModelAndEffortPatch(
            rawModelOrUnset: exec.args.containsKey('assignedModel')
                ? exec.args['assignedModel']
                : WorkspaceTaskLedger.unset,
            rawEffortOrUnset: exec.args.containsKey('assignedReasoningEffort')
                ? exec.args['assignedReasoningEffort']
                : WorkspaceTaskLedger.unset,
            modelPolicy: bootstrap.modelPolicy,
            unsetSentinel: WorkspaceTaskLedger.unset,
          );
          if (!modelEffortRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              modelEffortRes.error!,
            );
          }
          final modelArg = modelEffortRes.value!.canonicalModel;
          final effortArg = modelEffortRes.value!.canonicalEffort;

          final Object? parentArg = exec.args.containsKey('parentTaskId')
              ? exec.args['parentTaskId']
              : WorkspaceTaskLedger.unset;
          if (!identical(parentArg, WorkspaceTaskLedger.unset) &&
              parentArg != null &&
              parentArg is! String) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_CARD_ID',
                message: 'Argument "parentTaskId" must be a string or null.',
                recoverable: true,
              ),
            );
          }

          CardBudget? budgetLimits;
          final budgetMap = reader.optionalMap(
            'budget',
            reason: 'INVALID_CARD_BUDGET',
          );
          if (budgetMap != null) {
            try {
              budgetLimits = CardBudget.fromJson(budgetMap);
            } on FormatException catch (e) {
              return SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_CARD_BUDGET',
                  message: e.message,
                  recoverable: true,
                ),
              );
            }
          }

          List<String>? dependsOnCardIds;
          if (exec.args.containsKey('dependsOnCardIds')) {
            dependsOnCardIds = reader.optionalStringList(
                  'dependsOnCardIds',
                  trimItems: true,
                  allowEmptyItems: false,
                ) ??
                const <String>[];
          }

          final updateRes = await coordinator.updateCard(
            cardId: cardId,
            title: reader.optionalString('title', trim: false),
            description: reader.optionalString('description', trim: false),
            acceptanceCriteria: reader.optionalString(
              'acceptanceCriteria',
              trim: false,
            ),
            assigneePersonaId: assigneeArg,
            reviewerPersonaId: reviewerArg,
            parentTaskId: parentArg,
            assignedModel: modelArg,
            assignedReasoningEffort: effortArg,
            maxReworks: reader.optionalInt(
              'maxReworks',
              min: 0,
              reason: 'INVALID_CARD_LIMITS',
            ),
            maxReplans: reader.optionalInt(
              'maxReplans',
              min: 0,
              reason: 'INVALID_CARD_LIMITS',
            ),
            budgetLimits: budgetLimits,
            dependsOnCardIds: dependsOnCardIds,
            rawPatchForGuardCheck: exec.args,
            actorType: BoardActorType.bot,
            actorId: callerPersonaId,
          );
          if (!updateRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              updateRes.error!,
            );
          }
          final updatedCard = updateRes.value!;
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'card': <String, dynamic>{
              ...updatedCard.toJson(),
              'unmetDependencyCardIds':
                  coordinator.ledger.unmetDependencyCardIds(updatedCard.cardId),
            },
          });
        },
      ),
    ),

    // -------------------------------------------------------------------------
    // 6. board_reorder (discoverable -> NOT emitted in Segment 0 tool schemas)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'board_reorder',
      description:
          'Reorder Kanban board cards either by explicit orderedCardIds or by moving a single card (top/bottom/up/down/targetIndex).',
      inputSchema: _boardReorderInputSchema,
      example: const <String, dynamic>{
        'cardId': 'card-1',
        'position': 'top',
        'scopeColumn': 'backlog',
      },
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.writeCow,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: boardExposure(opensPassGate: true),
      opensPassGateOnMutation: true,
      applyIoCap: false,
      legacyAliases: const <String>[sysBoardReorderName],
      displayKind: 'edit',
      formatDisplayTitle: (_) => 'Reorder board cards',
      checkPreconditions: guardPrecondition(extendedBoardGuard),
      validateArgs: (args) {
        return SyscallArgsReader.validate(args, (reader) {
          final rawIds = args['orderedCardIds'];
          if (rawIds != null &&
              (rawIds is! List || rawIds.any((e) => e is! String))) {
            throw const SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_REORDER_ARGS',
                message:
                    'Argument "orderedCardIds" must be an array of cardId strings.',
                recoverable: true,
              ),
            );
          }
          reader.optionalString('cardId', trim: true);
          reader.optionalString('position', trim: true);
          reader.optionalInt('targetIndex', min: 0);
          final col = reader.optionalString(
            'scopeColumn',
            trim: true,
            emptyAsNull: true,
          );
          if (col != null && BoardColumnKind.tryParse(col) == null) {
            throw SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_BOARD_COLUMN',
                message: 'Unknown scopeColumn "$col".',
                recoverable: true,
              ),
            );
          }
        });
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final cards = result.value!['cards'];
        return <String, dynamic>{
          'count': cards is List ? cards.length : 0,
        };
      },
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final coordinator = boardCoordinatorProvider(sessionContext);
          if (coordinator == null) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              missingCoordinatorError,
            );
          }

          final rawIds = exec.args['orderedCardIds'];
          final orderedCardIds = rawIds is List
              ? rawIds.cast<String>().toList(growable: false)
              : null;
          final colStr = reader.optionalString(
            'scopeColumn',
            trim: true,
            emptyAsNull: true,
          );
          final res = await coordinator.reorderCards(
            orderedCardIds: orderedCardIds,
            cardId: reader.optionalString(
              'cardId',
              trim: true,
              emptyAsNull: true,
            ),
            position: reader.optionalString(
              'position',
              trim: true,
              emptyAsNull: true,
            ),
            targetIndex: reader.optionalInt('targetIndex', min: 0),
            scopeColumn:
                colStr != null ? BoardColumnKind.tryParse(colStr) : null,
          );
          if (!res.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(res.error!);
          }
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'cards': res.value!
                .map(
                  (c) => <String, dynamic>{
                    'cardId': c.cardId,
                    'title': c.title,
                    'state': c.state.wireValue,
                    'column': c.resolveColumn().wireValue,
                    'sortOrder': c.sortOrder,
                  },
                )
                .toList(growable: false),
          });
        },
      ),
    ),
  ];
}

const Map<String, dynamic> _dispatchCardInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'title': <String, dynamic>{
      'type': 'string',
      'description': 'Non-empty concise card title.',
    },
    'description': <String, dynamic>{
      'type': 'string',
      'description': 'Detailed background and implementation specification.',
    },
    'acceptanceCriteria': <String, dynamic>{
      'type': 'string',
      'description': 'Non-empty verification and completion criteria.',
    },
    'assigneePersonaId': <String, dynamic>{
      'type': 'string',
      'description': 'Existing persona ID assigned to implement the card.',
    },
    'reviewerPersonaId': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional existing independent reviewer persona ID (must differ from assigneePersonaId).',
    },
    'cardId': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional explicit card ID matching [a-zA-Z0-9_-]{1,48} (auto-generated when omitted).',
    },
    'targetWorkspaceDir': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional target Jujutsu repository directory. Omit to inherit the current card\'s targetWorkspaceDir (inside a card session) or the current workspace repository.',
    },
    'parentTaskId': <String, dynamic>{
      'type': 'string',
      'description': 'Optional Stacked Changes parent card ID.',
    },
    'dependsOnCardIds': <String, dynamic>{
      'type': 'array',
      'items': <String, dynamic>{'type': 'string'},
      'description':
          'Optional upstream card IDs that must reach "done" and mainline integration before this card leaves "backlog".',
    },
    'assignedModel': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional "<provider>/<model>" override dedicated to this card.',
    },
    'assignedReasoningEffort': <String, dynamic>{
      'type': 'string',
      'enum': <String>[
        'default',
        'off',
        'minimal',
        'low',
        'medium',
        'high',
        'xhigh',
        'max',
      ],
      'description':
          'Optional reasoning effort override dedicated to this card ("default" clears to unspecified).',
    },
    'autoStart': <String, dynamic>{
      'type': 'boolean',
      'description':
          'When true (default), sets state to "ready" and dispatches asynchronously via BoardEventBus, returning immediately. When false, saves in "backlog".',
    },
    'position': <String, dynamic>{
      'type': 'string',
      'enum': <String>['top', 'bottom'],
      'description':
          'Optional initial priority placement ("top" places before existing cards, "bottom" appends at end).',
    },
    'maxReworks': <String, dynamic>{
      'type': 'integer',
      'description':
          'Maximum rework iterations before auto-escalating to needs_input (default 3).',
    },
    'maxReplans': <String, dynamic>{
      'type': 'integer',
      'description':
          'Maximum replan blockers before auto-escalating to needs_input (default 2).',
    },
    'budget': <String, dynamic>{
      'type': 'object',
      'description':
          'Optional card-scoped execution budget limits (each non-null limit must be > 0).',
      'properties': <String, dynamic>{
        'maxTotalTokens': <String, dynamic>{'type': 'integer'},
        'maxUncachedPromptTokens': <String, dynamic>{'type': 'integer'},
        'maxCostMicroUsd': <String, dynamic>{'type': 'integer'},
      },
    },
  },
  'required': <String>[
    'title',
    'description',
    'acceptanceCriteria',
    'assigneePersonaId',
  ],
};

const Map<String, dynamic> _boardTransitionInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'cardId': <String, dynamic>{
      'type': 'string',
      'description': 'Target card identifier.',
    },
    'toState': <String, dynamic>{
      'type': 'string',
      'description':
          'Target BoardCardState wire value (e.g., "ready", "in_progress", "review", "done", "paused", "blocked").',
    },
    'comment': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional explanation or review note (required non-empty when requesting rework to "in_progress").',
    },
  },
  'required': <String>['cardId', 'toState'],
};

const Map<String, dynamic> _boardListInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'column': <String, dynamic>{
      'type': 'string',
      'enum': <String>[
        'backlog',
        'ready',
        'in_progress',
        'blocked',
        'review',
        'done',
      ],
      'description': 'Optional 6-column lane filter.',
    },
    'state': <String, dynamic>{
      'type': 'string',
      'description': 'Optional canonical BoardCardState wire value filter.',
    },
    'assigneePersonaId': <String, dynamic>{
      'type': 'string',
      'description': 'Optional assignee persona ID filter.',
    },
    'onlyCurrentWorkspace': <String, dynamic>{
      'type': 'boolean',
      'description':
          'When true, only include cards targeting the current workspace repository (default false).',
    },
  },
};

const Map<String, dynamic> _boardUpdateInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'cardId': <String, dynamic>{
      'type': 'string',
      'description': 'Target card identifier.',
    },
    'title': <String, dynamic>{'type': 'string'},
    'description': <String, dynamic>{'type': 'string'},
    'acceptanceCriteria': <String, dynamic>{'type': 'string'},
    'assigneePersonaId': <String, dynamic>{
      'type': <String>['string', 'null'],
    },
    'reviewerPersonaId': <String, dynamic>{
      'type': <String>['string', 'null'],
    },
    'parentTaskId': <String, dynamic>{
      'type': <String>['string', 'null'],
    },
    'dependsOnCardIds': <String, dynamic>{
      'type': <String>['array', 'null'],
      'items': <String, dynamic>{'type': 'string'},
      'description':
          'Optional replacement list of upstream card IDs ([] or null clears dependencies; omit to leave unchanged).',
    },
    'assignedModel': <String, dynamic>{
      'type': <String>['string', 'null'],
    },
    'assignedReasoningEffort': <String, dynamic>{
      'type': <String>['string', 'null'],
    },
    'maxReworks': <String, dynamic>{'type': 'integer'},
    'maxReplans': <String, dynamic>{'type': 'integer'},
    'budget': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'maxTotalTokens': <String, dynamic>{'type': 'integer'},
        'maxUncachedPromptTokens': <String, dynamic>{'type': 'integer'},
        'maxCostMicroUsd': <String, dynamic>{'type': 'integer'},
      },
    },
  },
  'required': <String>['cardId'],
};

const Map<String, dynamic> _boardReorderInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'orderedCardIds': <String, dynamic>{
      'type': 'array',
      'items': <String, dynamic>{'type': 'string'},
      'description': 'Explicit ordered list of card IDs to place first.',
    },
    'cardId': <String, dynamic>{
      'type': 'string',
      'description': 'Single card ID to move within its column.',
    },
    'position': <String, dynamic>{
      'type': 'string',
      'enum': <String>['top', 'bottom', 'up', 'down'],
      'description': 'Relative move direction for single cardId.',
    },
    'targetIndex': <String, dynamic>{
      'type': 'integer',
      'description': 'Zero-based target index within the column.',
    },
    'scopeColumn': <String, dynamic>{
      'type': 'string',
      'enum': <String>[
        'backlog',
        'ready',
        'in_progress',
        'blocked',
        'review',
        'done',
      ],
    },
  },
};

const Map<String, dynamic> _boardGetInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'cardId': <String, dynamic>{
      'type': 'string',
      'description': 'Target card identifier.',
    },
    'discussionLimit': <String, dynamic>{
      'type': 'integer',
      'description':
          'Maximum number of recent discussionLog entries to return (default 20, range 1..100).',
    },
  },
  'required': <String>['cardId'],
};

SyscallResult<Object?> _parseOptionalPersonaPatch({
  required Map<String, dynamic> args,
  required String key,
  required String agentHomeDir,
  required String roleLabel,
}) {
  if (!args.containsKey(key)) {
    return const SyscallResult<Object?>.success(WorkspaceTaskLedger.unset);
  }
  final raw = args[key];
  if (raw == null) {
    return const SyscallResult<Object?>.success(null);
  }
  if (raw is! String) {
    return SyscallResult<Object?>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_PERSONA_ID',
        message: 'Argument "$key" must be a string or null.',
        recoverable: true,
      ),
    );
  }
  final res = CardMutationValidator.validateOptionalPersona(
    rawPersonaId: raw,
    agentHomeDir: agentHomeDir,
    isBotMode: true,
    roleLabel: roleLabel,
  );
  if (!res.ok) {
    return SyscallResult<Object?>.failure(res.error!);
  }
  return SyscallResult<Object?>.success(res.value);
}
