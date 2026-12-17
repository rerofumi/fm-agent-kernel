import 'package:agent_domain/agent_domain.dart';

/// Event kind emitted by `WorkspaceTaskLedger` / `BoardCoordinator` for UI/ACP
/// and `BoardEventBus` observers ([D-905], [D-910], [D-1323]).
enum BoardEventKind {
  cardCreated('card_created'),
  cardUpdated('card_updated'),
  cardsReordered('cards_reordered'),
  cardTransitioned('card_transitioned'),
  cardDeleted('card_deleted'),
  cardRunStarted('card_run_started'),
  cardRunFinished('card_run_finished'),
  cardReviewStarted('card_review_started'),
  cardReviewFinished('card_review_finished'),
  cardReviewAttentionRequired('card_review_attention_required'),
  cardInputRequested('card_input_requested'),
  cardBudgetExceeded('card_budget_exceeded'),
  cardIntegrationStarted('card_integration_started'),
  cardIntegrated('card_integrated'),
  cardIntegrationFailed('card_integration_failed'),
  cardWorkspaceArchived('card_workspace_archived'),
  planSquashed('plan_squashed');

  const BoardEventKind(this.wireValue);

  final String wireValue;
}

/// Structured board lifecycle event emitted strictly after persistence succeeds
/// and Level 1 `_cardMutex` is released ([D-905], [D-910], [D-914], [D-1323]).
class BoardEvent {
  BoardEvent({
    required this.kind,
    required this.cardId,
    this.card,
    this.fromState,
    this.toState,
    this.personaId,
    this.contextId,
    this.runPhase,
    required this.timestampUtc,
    Map<String, dynamic> details = const <String, dynamic>{},
  }) : details = Map<String, dynamic>.unmodifiable(details);

  final BoardEventKind kind;
  final String cardId;
  final BoardCard? card;
  final BoardCardState? fromState;
  final BoardCardState? toState;
  final String? personaId;
  final String? contextId;
  final String? runPhase;
  final String timestampUtc;
  final Map<String, dynamic> details;

  Map<String, dynamic> toJson() {
    final effectivePersona = personaId ?? 'default';
    final effectiveContext = contextId ?? 'card:$cardId';
    final effectivePhase = runPhase ?? 'task';
    return <String, dynamic>{
      'kind': kind.wireValue,
      'eventKind': kind.wireValue,
      'cardId': cardId,
      if (card != null) 'card': card!.toJson(),
      if (fromState != null) 'fromState': fromState!.wireValue,
      if (toState != null) 'toState': toState!.wireValue,
      'personaId': effectivePersona,
      'contextId': effectiveContext,
      'runPhase': effectivePhase,
      'actor': <String, dynamic>{
        'personaId': effectivePersona,
        'contextId': effectiveContext,
        'runPhase': effectivePhase,
      },
      'timestampUtc': timestampUtc,
      if (details.isNotEmpty) 'details': details,
    };
  }
}

/// Callback invoked after a card transition has been committed to disk and `_cardMutex` released.
typedef BoardTransitionCommittedCallback = Future<void> Function(
  BoardTransitionOutcome outcome,
);
