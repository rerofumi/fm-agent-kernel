import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:agent_kernel/agent_kernel.dart';

import 'prompts/agent_prompts.dart';
import 'structured_stop_syscalls.dart';

/// Pure callback validating a resolved [ModelIdentifier] against an external policy ([D-005], [D-407]).
typedef ModelPolicyValidator = SyscallError? Function(ModelIdentifier model);

/// Precedence layer that supplied the effective model in [ModelResolver] ([D-807] §6.1).
enum ModelResolutionLayer {
  turnOverride('turn_override'),
  sessionSelected('session_selected'),
  cliExplicitModel('cli_explicit_model'),
  personaPreferredModel('persona_preferred_model'),
  personaFallbackModel('persona_fallback_model'),
  startupFallbackModel('startup_fallback_model'),
  defaultModel('default_model');

  const ModelResolutionLayer(this.wireValue);

  final String wireValue;
}

/// Detailed model resolution outcome pairing the validated [ModelIdentifier] with its [ModelResolutionLayer] ([D-807]).
class ModelResolutionDetail {
  const ModelResolutionDetail({
    required this.model,
    required this.layer,
  });

  final ModelIdentifier model;
  final ModelResolutionLayer layer;
}

/// Resolves `<providerId>/<modelName>` according to 6-stage `[D-807]` precedence:
/// 1. `turnOverride` (per-turn only, never mutates session selection)
/// 2. `sessionSelected` (`/model` or `session/set_config_option`)
/// 3. `cliExplicitModel` (CLI `--model`; legacy alias: `startupModel`)
/// 4. `personaPreferredModel` (if policy-rejected, ONLY explicit `personaFallbackModel` may substitute; otherwise `EINVAL: MODEL_NOT_ALLOWED_BY_POLICY`)
/// 5. `startupFallbackModel` (daemon `--default-model`)
/// 6. [defaultModelId] (`local-ollama/gemma4:12b`)
class ModelResolver {
  ModelResolver({
    String? startupModel,
    String? cliExplicitModel,
    String? sessionSelectedModel,
    String? personaPreferredModel,
    String? personaFallbackModel,
    String? startupFallbackModel,
    this.defaultModelId = stage1DefaultModelId,
    this.modelValidator,
  })  : _cliExplicitModel = _normalizeOptional(cliExplicitModel) ??
            _normalizeOptional(startupModel),
        _sessionSelectedModel = _normalizeOptional(sessionSelectedModel),
        _personaPreferredModel = _normalizeOptional(personaPreferredModel),
        _personaFallbackModel = _normalizeOptional(personaFallbackModel),
        _startupFallbackModel = _normalizeOptional(startupFallbackModel);

  static const String stage1DefaultModelId = 'local-ollama/gemma4:12b';

  final String defaultModelId;
  final ModelPolicyValidator? modelValidator;
  String? _cliExplicitModel;
  String? _sessionSelectedModel;
  String? _personaPreferredModel;
  String? _personaFallbackModel;
  final String? _startupFallbackModel;

  /// Legacy alias for Priority 3 (`cliExplicitModel`).
  String? get startupModel => _cliExplicitModel;

  /// Explicit CLI `--model` passed at startup/session creation (Priority 3).
  String? get cliExplicitModel => _cliExplicitModel;

  /// Currently persisted session model (Priority 2), if explicitly selected.
  String? get sessionSelectedModel => _sessionSelectedModel;

  /// Persona's preferred model from `PersonaManifest` (Priority 4).
  String? get personaPreferredModel => _personaPreferredModel;

  /// Persona's explicit fallback model from `PersonaManifest` (Priority 4 fallback).
  String? get personaFallbackModel => _personaFallbackModel;

  /// Daemon-level `--default-model` fallback (Priority 5).
  String? get startupFallbackModel => _startupFallbackModel;

  /// Updates persona model preferences after `/reload` or Bootstrap transition ([D-805], [D-812]).
  void updatePersonaModels({
    String? preferredModel,
    String? fallbackModel,
  }) {
    _personaPreferredModel = _normalizeOptional(preferredModel);
    _personaFallbackModel = _normalizeOptional(fallbackModel);
  }

  /// Returns the effective raw model string for the given optional [turnOverride] without mutating state.
  String effectiveModelString({String? turnOverride}) {
    final detailed = resolveDetailed(turnOverride: turnOverride);
    if (detailed.ok) {
      return detailed.value!.model.canonicalId;
    }
    final override = _normalizeOptional(turnOverride);
    if (override != null) {
      return override;
    }
    if (_sessionSelectedModel != null) {
      return _sessionSelectedModel!;
    }
    if (_cliExplicitModel != null) {
      return _cliExplicitModel!;
    }
    if (_personaPreferredModel != null) {
      return _personaPreferredModel!;
    }
    if (_startupFallbackModel != null) {
      return _startupFallbackModel;
    }
    return defaultModelId;
  }

  /// Resolves and validates the model with full 6-stage layer attribution ([D-807] §6.1).
  SyscallResult<ModelResolutionDetail> resolveDetailed({String? turnOverride}) {
    final override = _normalizeOptional(turnOverride);
    if (override != null) {
      return _resolveSingleLayer(override, ModelResolutionLayer.turnOverride);
    }
    if (_sessionSelectedModel != null) {
      return _resolveSingleLayer(
        _sessionSelectedModel!,
        ModelResolutionLayer.sessionSelected,
      );
    }
    if (_cliExplicitModel != null) {
      return _resolveSingleLayer(
        _cliExplicitModel!,
        ModelResolutionLayer.cliExplicitModel,
      );
    }
    if (_personaPreferredModel != null) {
      final preferredRes = _parseAndValidate(_personaPreferredModel!);
      if (preferredRes.ok) {
        return SyscallResult<ModelResolutionDetail>.success(
          ModelResolutionDetail(
            model: preferredRes.value!,
            layer: ModelResolutionLayer.personaPreferredModel,
          ),
        );
      }
      // Policy-rejected personaPreferredModel MUST NOT silently downgrade to startup/default ([D-807] §6.1).
      if (_personaFallbackModel != null) {
        final fallbackRes = _parseAndValidate(_personaFallbackModel!);
        if (fallbackRes.ok) {
          return SyscallResult<ModelResolutionDetail>.success(
            ModelResolutionDetail(
              model: fallbackRes.value!,
              layer: ModelResolutionLayer.personaFallbackModel,
            ),
          );
        }
        return SyscallResult<ModelResolutionDetail>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'MODEL_NOT_ALLOWED_BY_POLICY',
            message:
                'Persona preferredModel "$_personaPreferredModel" (${preferredRes.error!.message}) '
                'and fallbackModel "$_personaFallbackModel" (${fallbackRes.error!.message}) '
                'are not allowed by the active model policy.',
            recoverable: true,
            details: <String, dynamic>{
              'preferredModel': _personaPreferredModel,
              'preferredError': preferredRes.error!.reason,
              'fallbackModel': _personaFallbackModel,
              'fallbackError': fallbackRes.error!.reason,
            },
          ),
        );
      }
      return SyscallResult<ModelResolutionDetail>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MODEL_NOT_ALLOWED_BY_POLICY',
          message:
              'Persona preferredModel "$_personaPreferredModel" is not allowed by the active model policy '
              '(${preferredRes.error!.message}), and no valid fallbackModel is configured.',
          recoverable: true,
          details: <String, dynamic>{
            'preferredModel': _personaPreferredModel,
            'preferredError': preferredRes.error!.reason,
          },
        ),
      );
    }
    if (_startupFallbackModel != null) {
      return _resolveSingleLayer(
        _startupFallbackModel,
        ModelResolutionLayer.startupFallbackModel,
      );
    }
    return _resolveSingleLayer(
      defaultModelId,
      ModelResolutionLayer.defaultModel,
    );
  }

  /// Resolves and validates the model for a user input turn boundary ([D-002], [D-407], [D-807]).
  SyscallResult<ModelIdentifier> resolveForTurn({String? turnOverride}) {
    final detailed = resolveDetailed(turnOverride: turnOverride);
    if (!detailed.ok) {
      return SyscallResult<ModelIdentifier>.failure(detailed.error!);
    }
    return SyscallResult<ModelIdentifier>.success(detailed.value!.model);
  }

  /// Validates and persists Priority 2 (`sessionSelected`) model for subsequent turns ([D-407]).
  SyscallResult<ModelIdentifier> setSessionModel(String rawModel) {
    final parsed = _parseAndValidate(rawModel);
    if (parsed.ok) {
      _sessionSelectedModel = parsed.value!.canonicalId;
    }
    return parsed;
  }

  /// Updates Priority 3 (`cliExplicitModel` / legacy `startupModel`) if valid ([D-407]).
  SyscallResult<ModelIdentifier> setStartupModel(String rawModel) {
    final parsed = _parseAndValidate(rawModel);
    if (parsed.ok) {
      _cliExplicitModel = parsed.value!.canonicalId;
    }
    return parsed;
  }

  SyscallResult<ModelResolutionDetail> _resolveSingleLayer(
    String rawModel,
    ModelResolutionLayer layer,
  ) {
    final parsed = _parseAndValidate(rawModel);
    if (!parsed.ok) {
      return SyscallResult<ModelResolutionDetail>.failure(parsed.error!);
    }
    return SyscallResult<ModelResolutionDetail>.success(
      ModelResolutionDetail(model: parsed.value!, layer: layer),
    );
  }

  SyscallResult<ModelIdentifier> _parseAndValidate(String rawModel) {
    final parsed = ModelIdentifier.parse(rawModel);
    if (!parsed.ok) {
      return parsed;
    }
    final validator = modelValidator;
    if (validator != null) {
      final err = validator(parsed.value!);
      if (err != null) {
        return SyscallResult<ModelIdentifier>.failure(err);
      }
    }
    return parsed;
  }

  static String? _normalizeOptional(String? value) {
    if (value == null) {
      return null;
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Precedence layer that supplied the effective reasoning effort in [ReasoningEffortResolver] ([D-1007]).
enum ReasoningEffortResolutionLayer {
  turnOverride('turn_override'),
  sessionSelected('session_selected'),
  cliExplicit('cli_explicit'),
  personaPreferred('persona_preferred'),
  daemonDefault('daemon_default'),
  unspecified('unspecified');

  const ReasoningEffortResolutionLayer(this.wireValue);

  final String wireValue;
}

/// Detailed reasoning effort resolution outcome pairing [ReasoningEffort?] with its [ReasoningEffortResolutionLayer] ([D-1007]).
class ReasoningEffortResolutionDetail {
  const ReasoningEffortResolutionDetail({
    required this.effort,
    required this.layer,
  });

  /// Resolved effort level, or `null` when unspecified (provider default / wire omitted; `B-01`).
  final ReasoningEffort? effort;
  final ReasoningEffortResolutionLayer layer;

  String get wireValueOrDefault =>
      effort?.wireValue ?? ReasoningEffort.defaultToken;
}

/// Resolves [ReasoningEffort?] according to 6-stage `[D-1007]` precedence (40_specification.md §3.1(A)):
/// 1. `turnOverride` (per-turn only, never mutates session selection; `"default"` suppresses lower layers to `null`)
/// 2. `sessionSelected` (`/effort` or ACP `session/set_config_option`; `"default"` clears to `null` and falls back)
/// 3. `cliExplicit` (CLI `--reasoning-effort`; alias: `startupReasoningEffort`)
/// 4. `personaPreferred` (`PersonaManifest.preferredReasoningEffort`)
/// 5. `daemonDefault` (reserved slot; currently `null`)
/// 6. `unspecified` (`null`, wire keys omitted per `B-01`)
class ReasoningEffortResolver {
  ReasoningEffortResolver({
    String? startupReasoningEffort,
    String? cliExplicitReasoningEffort,
    String? sessionSelectedReasoningEffort,
    String? personaPreferredReasoningEffort,
    String? daemonDefaultReasoningEffort,
  })  : _cliExplicit = ReasoningEffort.tryParse(cliExplicitReasoningEffort) ??
            ReasoningEffort.tryParse(startupReasoningEffort),
        _sessionSelected =
            ReasoningEffort.tryParse(sessionSelectedReasoningEffort),
        _personaPreferred =
            ReasoningEffort.tryParse(personaPreferredReasoningEffort),
        _daemonDefault = ReasoningEffort.tryParse(daemonDefaultReasoningEffort);

  final ReasoningEffort? _cliExplicit;
  ReasoningEffort? _sessionSelected;
  ReasoningEffort? _personaPreferred;
  final ReasoningEffort? _daemonDefault;

  /// Explicit CLI `--reasoning-effort` passed at startup/session creation (Priority 3).
  ReasoningEffort? get cliExplicitReasoningEffort => _cliExplicit;

  /// Alias for Priority 3 (`cliExplicitReasoningEffort`).
  ReasoningEffort? get startupReasoningEffort => _cliExplicit;

  /// Currently selected session reasoning effort (Priority 2), if explicitly set.
  ReasoningEffort? get sessionSelectedReasoningEffort => _sessionSelected;

  /// Persona's preferred reasoning effort from `PersonaManifest` (Priority 4).
  ReasoningEffort? get personaPreferredReasoningEffort => _personaPreferred;

  /// Reserved daemon-level default reasoning effort (Priority 5).
  ReasoningEffort? get daemonDefaultReasoningEffort => _daemonDefault;

  /// ACP `configOptions.currentValue` representation (`sessionSelected` or `'default'`).
  String get sessionSelectedWireValue =>
      _sessionSelected?.wireValue ?? ReasoningEffort.defaultToken;

  /// Dynamic label for the leading `"default"` option in ACP `configOptions` ([D-1007], [D-1010]).
  String get defaultOptionLabel {
    if (_cliExplicit != null) {
      return 'Default (CLI: ${_cliExplicit.wireValue})';
    }
    if (_personaPreferred != null) {
      return 'Default (Persona: ${_personaPreferred!.wireValue})';
    }
    return 'Default (Provider)';
  }

  /// Resolves the effective reasoning effort with 6-stage layer attribution ([D-1007]).
  SyscallResult<ReasoningEffortResolutionDetail> resolveDetailed({
    String? turnOverride,
    bool hasTurnOverride = false,
  }) {
    if (hasTurnOverride || turnOverride != null) {
      final parsed = ReasoningEffort.parseOptional(
        turnOverride,
        fieldName: 'reasoningEffort',
      );
      if (!parsed.ok) {
        return SyscallResult<ReasoningEffortResolutionDetail>.failure(
          parsed.error!,
        );
      }
      return SyscallResult<ReasoningEffortResolutionDetail>.success(
        ReasoningEffortResolutionDetail(
          effort: parsed.value!.effort,
          layer: ReasoningEffortResolutionLayer.turnOverride,
        ),
      );
    }
    if (_sessionSelected != null) {
      return SyscallResult<ReasoningEffortResolutionDetail>.success(
        ReasoningEffortResolutionDetail(
          effort: _sessionSelected,
          layer: ReasoningEffortResolutionLayer.sessionSelected,
        ),
      );
    }
    if (_cliExplicit != null) {
      return SyscallResult<ReasoningEffortResolutionDetail>.success(
        ReasoningEffortResolutionDetail(
          effort: _cliExplicit,
          layer: ReasoningEffortResolutionLayer.cliExplicit,
        ),
      );
    }
    if (_personaPreferred != null) {
      return SyscallResult<ReasoningEffortResolutionDetail>.success(
        ReasoningEffortResolutionDetail(
          effort: _personaPreferred,
          layer: ReasoningEffortResolutionLayer.personaPreferred,
        ),
      );
    }
    if (_daemonDefault != null) {
      return SyscallResult<ReasoningEffortResolutionDetail>.success(
        ReasoningEffortResolutionDetail(
          effort: _daemonDefault,
          layer: ReasoningEffortResolutionLayer.daemonDefault,
        ),
      );
    }
    return const SyscallResult<ReasoningEffortResolutionDetail>.success(
      ReasoningEffortResolutionDetail(
        effort: null,
        layer: ReasoningEffortResolutionLayer.unspecified,
      ),
    );
  }

  /// Resolves and validates the reasoning effort for a turn boundary ([D-1007]).
  SyscallResult<ReasoningEffort?> resolveForTurn({
    String? turnOverride,
    bool hasTurnOverride = false,
  }) {
    final detailed = resolveDetailed(
      turnOverride: turnOverride,
      hasTurnOverride: hasTurnOverride,
    );
    if (!detailed.ok) {
      return SyscallResult<ReasoningEffort?>.failure(detailed.error!);
    }
    return SyscallResult<ReasoningEffort?>.success(detailed.value!.effort);
  }

  /// Returns the effective wire value (`'default'` when unspecified) without mutating state.
  String effectiveEffortWireValue({
    String? turnOverride,
    bool hasTurnOverride = false,
  }) {
    final detailed = resolveDetailed(
      turnOverride: turnOverride,
      hasTurnOverride: hasTurnOverride,
    );
    if (detailed.ok) {
      return detailed.value!.wireValueOrDefault;
    }
    return ReasoningEffort.defaultToken;
  }

  /// Validates and updates Priority 2 (`sessionSelected`) for subsequent turns ([D-1007]).
  ///
  /// Passing `null`, `""`, or `"default"` clears `_sessionSelected` to `null` (falling back
  /// to lower layers). Unknown strings fail closed with `EINVAL: INVALID_REASONING_EFFORT`
  /// without mutating state.
  SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue) {
    final parsed = ReasoningEffort.parseOptional(
      rawValue,
      fieldName: 'reasoningEffort',
    );
    if (!parsed.ok) {
      return SyscallResult<ReasoningEffort?>.failure(parsed.error!);
    }
    _sessionSelected = parsed.value!.effort;
    return SyscallResult<ReasoningEffort?>.success(_sessionSelected);
  }

  /// Updates Priority 4 (`personaPreferred`) after `/reload` or Bootstrap transition ([D-1007]).
  void updatePersonaReasoningEffort(ReasoningEffort? preferredReasoningEffort) {
    _personaPreferred = preferredReasoningEffort;
  }
}

/// Real-time events emitted by [LeadAgent] and [ProcessRunner] ([D-005], [D-019]).
sealed class AgentLoopEvent {
  const AgentLoopEvent({
    required this.sessionId,
    required this.turnIndex,
  });

  final String sessionId;
  final int turnIndex;
}

class AgentTurnStartedEvent extends AgentLoopEvent {
  const AgentTurnStartedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.model,
    required this.userInput,
  });

  final ModelIdentifier model;
  final String userInput;
}

class AgentThoughtDeltaEvent extends AgentLoopEvent {
  const AgentThoughtDeltaEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.text,
  });

  final String text;
}

class AgentTextDeltaEvent extends AgentLoopEvent {
  const AgentTextDeltaEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.text,
  });

  final String text;
}

class AgentToolCallStartedEvent extends AgentLoopEvent {
  AgentToolCallStartedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.callId,
    required this.toolName,
    required Map<String, dynamic> arguments,
  }) : arguments = Map<String, dynamic>.unmodifiable(arguments);

  final String callId;
  final String toolName;
  final Map<String, dynamic> arguments;
}

class AgentToolCallCompletedEvent extends AgentLoopEvent {
  const AgentToolCallCompletedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.callId,
    required this.toolName,
    required this.ok,
    this.errorCode,
  });

  final String callId;
  final String toolName;
  final bool ok;
  final String? errorCode;
}

class AgentTurnCompletedEvent extends AgentLoopEvent {
  const AgentTurnCompletedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.model,
    required this.finalText,
    required this.steps,
    required this.toolCallsExecuted,
    this.usage,
    this.pagingSummary,
    this.stopReason = StopReason.endTurn,
    this.pendingInput,
    this.blockReport,
  });

  final ModelIdentifier model;
  final String finalText;
  final int steps;
  final int toolCallsExecuted;
  final LlmUsageTelemetry? usage;
  final Map<String, dynamic>? pagingSummary;
  final StopReason stopReason;
  final PendingInputRequest? pendingInput;
  final BlockReport? blockReport;
}

class AgentTurnFailedEvent extends AgentLoopEvent {
  const AgentTurnFailedEvent({
    required super.sessionId,
    required super.turnIndex,
    this.model,
    required this.error,
  });

  final ModelIdentifier? model;
  final SyscallError error;
}

/// Outcome of a single [LeadAgent] user input turn ([D-005], [D-817], [D-1007]).
class AgentTurnResult {
  const AgentTurnResult._({
    required this.ok,
    required this.turnIndex,
    this.model,
    this.reasoningEffort,
    this.finalText = '',
    this.thoughtText,
    this.steps = 0,
    this.toolCallsExecuted = 0,
    this.usage,
    this.pagingSummary,
    this.error,
    this.stopReason = StopReason.endTurn,
    this.pendingInput,
    this.blockReport,
  });

  const AgentTurnResult.success({
    required int turnIndex,
    required ModelIdentifier model,
    ReasoningEffort? reasoningEffort,
    required String finalText,
    String? thoughtText,
    required int steps,
    required int toolCallsExecuted,
    LlmUsageTelemetry? usage,
    Map<String, dynamic>? pagingSummary,
    StopReason stopReason = StopReason.endTurn,
    PendingInputRequest? pendingInput,
    BlockReport? blockReport,
  }) : this._(
          ok: true,
          turnIndex: turnIndex,
          model: model,
          reasoningEffort: reasoningEffort,
          finalText: finalText,
          thoughtText: thoughtText,
          steps: steps,
          toolCallsExecuted: toolCallsExecuted,
          usage: usage,
          pagingSummary: pagingSummary,
          stopReason: stopReason,
          pendingInput: pendingInput,
          blockReport: blockReport,
        );

  const AgentTurnResult.failure({
    required int turnIndex,
    ModelIdentifier? model,
    ReasoningEffort? reasoningEffort,
    required SyscallError error,
    int steps = 0,
    int toolCallsExecuted = 0,
    Map<String, dynamic>? pagingSummary,
    StopReason? stopReason,
  }) : this._(
          ok: false,
          turnIndex: turnIndex,
          model: model,
          reasoningEffort: reasoningEffort,
          steps: steps,
          toolCallsExecuted: toolCallsExecuted,
          pagingSummary: pagingSummary,
          error: error,
          stopReason: stopReason ?? StopReason.endTurn,
        );

  final bool ok;
  final int turnIndex;
  final ModelIdentifier? model;
  final ReasoningEffort? reasoningEffort;
  final String finalText;
  final String? thoughtText;
  final int steps;
  final int toolCallsExecuted;
  final LlmUsageTelemetry? usage;
  final Map<String, dynamic>? pagingSummary;
  final SyscallError? error;
  final StopReason stopReason;
  final PendingInputRequest? pendingInput;
  final BlockReport? blockReport;

  /// True when the turn suspended cleanly via `sys_request_input` or `sys_report_blocked` ([D-817]).
  bool get isSuspended => stopReason.isSuspended;
}

/// Ring 2 ReAct agent loop communicating strictly through [SyscallGate.invoke] ([D-005]).
///
/// Notice this class has zero references to concrete drivers (`agent_drivers`, `http`, or OS I/O).
class LeadAgent {
  LeadAgent({
    required this.pcb,
    required this.syscallGate,
    required this.capHandle,
    required this.modelResolver,
    ReasoningEffortResolver? reasoningEffortResolver,
    String? sessionUuid,
    this.maxStepsPerTurn = 64,
    this.onTurnExitCleanup,
    this.onBeforeTurnStart,
    this.dynamicContextNoticeProvider,
    this.onTurnCompleted,
  })  : reasoningEffortResolver =
            reasoningEffortResolver ?? ReasoningEffortResolver(),
        sessionUuid = sessionUuid ?? _generateUuidV4();

  final ProcessControlBlock pcb;
  final SyscallGate syscallGate;
  final CapHandle capHandle;
  final ModelResolver modelResolver;
  final ReasoningEffortResolver reasoningEffortResolver;
  final String sessionUuid;
  final int maxStepsPerTurn;

  /// Optional pure-Dart async cleanup callback invoked in [runTurn]'s `finally` block
  /// (e.g., force-reaping active child processes and settling quotas before turn return; [D-204], [D-210]).
  final Future<void> Function()? onTurnExitCleanup;

  /// Optional turn-start boundary callback (Bootstrap transition / idle generation reload; [D-805], [D-812]).
  final Future<void> Function()? onBeforeTurnStart;

  /// Optional provider returning one-shot Segment 2 notices (`[Context Truncation Notice]`, `[Growth Notice]`; [D-805]).
  final String? Function()? dynamicContextNoticeProvider;

  /// Optional callback notified after a turn completes (used to update `lastTurnEndedAt`; [D-805]).
  final void Function(AgentTurnResult result)? onTurnCompleted;

  final StreamController<AgentLoopEvent> _eventController =
      StreamController<AgentLoopEvent>.broadcast(sync: true);

  int _turnCounter = 0;
  int _canonicalCallSeq = 0;
  ModelIdentifier? _activeTurnModel;
  ReasoningEffort? _activeTurnReasoningEffort;

  /// Current monotonic turn counter ([D-817]).
  int get turnCounter => _turnCounter;

  /// Current monotonic canonical tool call sequence counter ([D-817]).
  int get canonicalCallSeq => _canonicalCallSeq;

  /// Restores monotonic counters after persistent Suspend / Resume ([D-817] §5.3).
  void restoreCounters({
    required int turnCounter,
    required int canonicalCallSeq,
  }) {
    if (turnCounter < 0) {
      throw ArgumentError.value(turnCounter, 'turnCounter', 'Must be >= 0.');
    }
    if (canonicalCallSeq < 0) {
      throw ArgumentError.value(
        canonicalCallSeq,
        'canonicalCallSeq',
        'Must be >= 0.',
      );
    }
    _turnCounter = turnCounter;
    _canonicalCallSeq = canonicalCallSeq;
  }

  /// Model fixed at the current turn boundary, or `null` when idle ([D-203] §3.1(1)).
  ModelIdentifier? get activeTurnModel => _activeTurnModel;

  /// Reasoning effort fixed at the current turn boundary, or `null` when unspecified/idle ([D-1007]).
  ReasoningEffort? get activeTurnReasoningEffort => _activeTurnReasoningEffort;

  /// Broadcast stream of real-time agent loop events.
  Stream<AgentLoopEvent> get events => _eventController.stream;

  /// Forwards incremental [LlmStreamEvent] deltas emitted by `sys_llm_chat` into [events].
  void forwardLlmStreamEvent(int turnIndex, LlmStreamEvent event) {
    if (_eventController.isClosed) {
      return;
    }
    switch (event) {
      case LlmThoughtDelta(:final text):
        _eventController.add(
          AgentThoughtDeltaEvent(
            sessionId: pcb.memory.sessionId,
            turnIndex: turnIndex,
            text: text,
          ),
        );
      case LlmTextDelta(:final text):
        _eventController.add(
          AgentTextDeltaEvent(
            sessionId: pcb.memory.sessionId,
            turnIndex: turnIndex,
            text: text,
          ),
        );
      case LlmToolCallEvent():
      case LlmDoneEvent():
        break;
    }
  }

  /// Executes one complete user input turn (fixing model and reasoning effort at turn boundary across all ReAct steps).
  Future<AgentTurnResult> runTurn({
    required String userInput,
    String? dynamicContextSummary,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    CancellationToken? cancelToken,
    double? temperature,
    int? maxTokens,
    ExecutionPriority? executionPriority,
  }) async {
    final turnIndex = ++_turnCounter;
    final sessionId = pcb.memory.sessionId;

    if (cancelToken?.isCancelled ?? false) {
      const err = SyscallError(
        code: SyscallErrorCode.ecancelled,
        reason: 'CANCELLED',
        message: 'Turn cancelled before starting.',
        recoverable: true,
      );
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          error: err,
        ),
      );
      final res = AgentTurnResult.failure(
        turnIndex: turnIndex,
        error: err,
        stopReason: StopReason.cancelled,
      );
      onTurnCompleted?.call(res);
      return res;
    }

    // Apply turn-start boundary transitions (Bootstrap -> Mode B or idle generation reload; [D-805], [D-812]).
    if (onBeforeTurnStart != null) {
      await onBeforeTurnStart!();
    }

    // Resolve model once at user input turn boundary ([D-002] §2.1(2), [D-807]).
    final modelRes = modelResolver.resolveForTurn(turnOverride: modelOverride);
    if (!modelRes.ok) {
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          error: modelRes.error!,
        ),
      );
      final res = AgentTurnResult.failure(
        turnIndex: turnIndex,
        error: modelRes.error!,
      );
      onTurnCompleted?.call(res);
      return res;
    }
    final resolvedModel = modelRes.value!;

    // Resolve reasoning effort once at user input turn boundary ([D-1007]).
    final effortRes = reasoningEffortResolver.resolveForTurn(
      turnOverride: reasoningEffortOverride,
      hasTurnOverride: hasReasoningEffortOverride,
    );
    if (!effortRes.ok) {
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          model: resolvedModel,
          error: effortRes.error!,
        ),
      );
      final res = AgentTurnResult.failure(
        turnIndex: turnIndex,
        model: resolvedModel,
        error: effortRes.error!,
      );
      onTurnCompleted?.call(res);
      return res;
    }
    final resolvedEffort = effortRes.value;
    _activeTurnModel = resolvedModel;
    _activeTurnReasoningEffort = resolvedEffort;

    // Reset per-turn syscall counter while preserving cumulative token/cost counters.
    pcb.quotaUsage.resetTurn();
    pcb.state = ProcessState.running;

    // Combine caller dynamicContextSummary with one-shot kernel notices (truncation / growth; [D-805]).
    final extraNotices = dynamicContextNoticeProvider?.call()?.trim();
    final callerSummary = dynamicContextSummary?.trim();
    final combinedSummaryParts = <String>[
      if (extraNotices != null && extraNotices.isNotEmpty) extraNotices,
      if (callerSummary != null && callerSummary.isNotEmpty) callerSummary,
    ];
    final effectiveDynamicSummary = combinedSummaryParts.isEmpty
        ? null
        : combinedSummaryParts.join('\n\n');

    // Place current prompt and dynamic context in Segment 2 (ephemeral tail) for Step 1.
    pcb.memory.ephemeralSegment.dynamicContextSummary = effectiveDynamicSummary;
    pcb.memory.ephemeralSegment.currentUserInput = userInput;

    _emit(
      AgentTurnStartedEvent(
        sessionId: sessionId,
        turnIndex: turnIndex,
        model: resolvedModel,
        userInput: userInput,
      ),
    );

    final syscallContext = SyscallContext(
      pid: pcb.pid,
      capHandle: capHandle,
      sessionId: sessionId,
      cancelToken: cancelToken,
      executionPriority: executionPriority,
    );

    var steps = 0;
    var toolCallsExecuted = 0;
    var userTurnCommitted = false;
    var promptAgg = 0;
    var completionAgg = 0;
    var cachedAgg = 0;
    var hasAnyCached = false;
    var cacheWriteAgg = 0;
    var hasAnyCacheWrite = false;
    var costAgg = 0;
    var hasAnyCost = false;
    int? lastTtftMs;
    var durationAgg = 0;
    Map<String, dynamic>? lastPagingSummary;

    try {
      while (steps < maxStepsPerTurn) {
        if (cancelToken?.isCancelled ?? false) {
          const err = SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Turn cancelled during ReAct execution.',
            recoverable: true,
          );
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: err,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: err,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        // Cooperative step-boundary suspend gate ([D-312]) and SIGCONT constraint injection ([D-313]).
        if (pcb.suspendController.isSuspended) {
          await pcb.suspendController.waitIfSuspended(
            pcb: pcb,
            cancelToken: cancelToken,
          );
          if (cancelToken?.isCancelled ?? false) {
            const err = SyscallError(
              code: SyscallErrorCode.ecancelled,
              reason: 'CANCELLED',
              message: 'Turn cancelled while suspended.',
              recoverable: true,
            );
            _emit(
              AgentTurnFailedEvent(
                sessionId: sessionId,
                turnIndex: turnIndex,
                model: resolvedModel,
                error: err,
              ),
            );
            return AgentTurnResult.failure(
              turnIndex: turnIndex,
              model: resolvedModel,
              reasoningEffort: resolvedEffort,
              error: err,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
            );
          }
        }

        final injectedConstraint =
            pcb.suspendController.drainPendingConstraintText();
        if (injectedConstraint != null && injectedConstraint.isNotEmpty) {
          if (!userTurnCommitted) {
            final baseInput =
                pcb.memory.ephemeralSegment.currentUserInput ?? userInput;
            pcb.memory.ephemeralSegment.currentUserInput =
                AgentPrompts.formatSigcontConstraint(
              baseInput: baseInput,
              constraint: injectedConstraint,
            );
          } else {
            pcb.memory.appendUserTurn(
              AgentPrompts.formatSigcontConstraint(
                constraint: injectedConstraint,
              ),
            );
          }
        }

        final quotaCheck = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
        if (quotaCheck != null) {
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: quotaCheck,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: quotaCheck,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        if (userTurnCommitted &&
            (steps / maxStepsPerTurn >= 0.85 ||
                (pcb.quota.maxSyscallCountPerTurn > 0 &&
                    pcb.quotaUsage.syscallCountInTurn /
                            pcb.quota.maxSyscallCountPerTurn >=
                        0.85))) {
          pcb.memory.ephemeralSegment.dynamicContextSummary =
              AgentPrompts.formatBudgetWarning(
            stepsUsed: steps,
            maxSteps: maxStepsPerTurn,
            syscallsUsed: pcb.quotaUsage.syscallCountInTurn,
            maxSyscalls: pcb.quota.maxSyscallCountPerTurn,
          );
        }

        steps += 1;
        final llmResult = await syscallGate.invoke(
          syscallContext,
          SyscallRequest(
            name: 'sys_llm_chat',
            args: <String, dynamic>{
              'model': resolvedModel.canonicalId,
              if (resolvedEffort != null)
                'reasoningEffort': resolvedEffort.wireValue,
              'turnIndex': turnIndex,
              'sessionUuid': sessionUuid,
              'stream': true,
              'temperature': ?temperature,
              'maxTokens': ?maxTokens,
            },
          ),
        );

        if (!llmResult.ok) {
          final err = llmResult.error!;
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: err,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: err,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        final payload = llmResult.value!;
        final content = (payload['content'] as String?) ?? '';
        final thoughtText = payload['thoughtText'] as String?;
        final rawReasoningDetails = payload['rawReasoningDetails'];
        final rawToolCalls =
            (payload['toolCalls'] as List<dynamic>?) ?? const <dynamic>[];

        final usageMap = payload['usage'];
        if (usageMap is Map) {
          promptAgg += (usageMap['promptTokens'] as num?)?.toInt() ?? 0;
          completionAgg += (usageMap['completionTokens'] as num?)?.toInt() ?? 0;
          final cached = usageMap['cachedTokens'];
          if (cached is num) {
            cachedAgg += cached.toInt();
            hasAnyCached = true;
          }
          final cacheWrite = usageMap['cacheWriteTokens'];
          if (cacheWrite is num) {
            cacheWriteAgg += cacheWrite.toInt();
            hasAnyCacheWrite = true;
          }
          final cost = usageMap['costMicroUsd'];
          if (cost is num) {
            costAgg += cost.toInt();
            hasAnyCost = true;
          }
          final ttft = usageMap['ttftMs'];
          if (ttft is num) {
            lastTtftMs ??= ttft.toInt();
          }
          durationAgg += (usageMap['durationMs'] as num?)?.toInt() ?? 0;
        }

        final pagingMap = payload['paging'];
        if (pagingMap is Map) {
          lastPagingSummary = Map<String, dynamic>.from(pagingMap);
        }

        // Commit user prompt into Segment 1 once Step 1 succeeds and clear Segment 2.
        if (!userTurnCommitted) {
          final dynSummary =
              pcb.memory.ephemeralSegment.dynamicContextSummary?.trim();
          final baseInput =
              pcb.memory.ephemeralSegment.currentUserInput ?? userInput;
          final committedInput =
              (dynSummary != null && dynSummary.isNotEmpty)
                  ? (baseInput.isNotEmpty
                      ? '$dynSummary\n\n$baseInput'
                      : dynSummary)
                  : baseInput;
          pcb.memory.appendUserTurn(committedInput);
          pcb.memory.ephemeralSegment.dynamicContextSummary = null;
          pcb.memory.ephemeralSegment.currentUserInput = null;
          userTurnCommitted = true;
        }

        final canonicalCalls = <CanonicalToolCall>[];
        for (final item in rawToolCalls) {
          if (item is! Map) {
            continue;
          }
          final tcMap = Map<String, dynamic>.from(item);
          final name = (tcMap['name'] as String?) ?? '';
          final rawArgs = tcMap['arguments'];
          final args = rawArgs is Map
              ? Map<String, dynamic>.from(rawArgs)
              : const <String, dynamic>{};
          canonicalCalls.add(
            CanonicalToolCall(
              canonicalCallId: 'sc_${(++_canonicalCallSeq).toString().padLeft(4, '0')}',
              name: name,
              arguments: args,
            ),
          );
        }

        pcb.memory.appendAssistantTurn(
          CanonicalAssistantTurn(
            originProvider: resolvedModel.provider.id,
            originModel: resolvedModel.modelName,
            content: content,
            thoughtText: thoughtText,
            rawReasoningDetails: rawReasoningDetails,
            toolCalls: canonicalCalls,
          ),
        );

        if (canonicalCalls.isEmpty) {
          final telemetry = LlmUsageTelemetry(
            promptTokens: promptAgg,
            completionTokens: completionAgg,
            cachedTokens: hasAnyCached ? cachedAgg : null,
            cacheWriteTokens: hasAnyCacheWrite ? cacheWriteAgg : null,
            costMicroUsd: hasAnyCost ? costAgg : null,
            ttftMs: lastTtftMs,
            durationMs: durationAgg,
          );
          _emit(
            AgentTurnCompletedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              finalText: content,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              usage: telemetry,
              pagingSummary: lastPagingSummary,
            ),
          );
          final turnResult = AgentTurnResult.success(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            finalText: content,
            thoughtText: thoughtText,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
            usage: telemetry,
            pagingSummary: lastPagingSummary,
          );
          onTurnCompleted?.call(turnResult);
          return turnResult;
        }

        // Execute each requested tool syscall sequentially through SyscallGate.
        for (var i = 0; i < canonicalCalls.length; i++) {
          final tc = canonicalCalls[i];
          if (cancelToken?.isCancelled ?? false) {
            const err = SyscallError(
              code: SyscallErrorCode.ecancelled,
              reason: 'CANCELLED',
              message: 'Turn cancelled before executing tool call.',
              recoverable: true,
            );
            _appendAbortedToolResults(canonicalCalls.sublist(i), err);
            _emit(
              AgentTurnFailedEvent(
                sessionId: sessionId,
                turnIndex: turnIndex,
                model: resolvedModel,
                error: err,
              ),
            );
            final cancelledRes = AgentTurnResult.failure(
              turnIndex: turnIndex,
              model: resolvedModel,
              reasoningEffort: resolvedEffort,
              error: err,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              stopReason: StopReason.cancelled,
            );
            onTurnCompleted?.call(cancelledRes);
            return cancelledRes;
          }

          _emit(
            AgentToolCallStartedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              callId: tc.canonicalCallId,
              toolName: tc.name,
              arguments: tc.arguments,
            ),
          );

          final toolRes = await syscallGate.invoke(
            syscallContext,
            SyscallRequest(
              name: tc.name,
              args: tc.arguments,
            ),
          );
          toolCallsExecuted += 1;

          _emit(
            AgentToolCallCompletedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              callId: tc.canonicalCallId,
              toolName: tc.name,
              ok: toolRes.ok,
              errorCode: toolRes.error?.code.codeName,
            ),
          );

          final resultText = toolRes.ok
              ? jsonEncode(toolRes.value ?? const <String, dynamic>{})
              : toolRes.error!.toJsonString();

          final cleanSource = (toolRes.ok && toolRes.value != null)
              ? buildCleanPageSourceMeta(tc, toolRes.value!)
              : null;

          pcb.memory.appendToolResultTurn(
            CanonicalToolResultTurn(
              canonicalCallId: tc.canonicalCallId,
              toolName: tc.name,
              content: resultText,
              isError: !toolRes.ok,
            ),
            cleanSource: cleanSource,
          );

          // Structured turn suspension (`sys_request_input` / `sys_report_blocked`) with 100% orphan tool_call_id closure ([D-817] §5.2).
          if (toolRes.ok &&
              toolRes.value != null &&
              structuredStopSyscallNames.contains(tc.name)) {
            if (i + 1 < canonicalCalls.length) {
              const suspendSkipError = SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'SKIPPED_DUE_TO_TURN_SUSPEND',
                message:
                    'Skipped because earlier tool call in the same step suspended the turn.',
                recoverable: true,
              );
              final skippedJson = jsonEncode(<String, dynamic>{
                'ok': false,
                'error': suspendSkipError.toJson(),
              });
              for (final remaining in canonicalCalls.sublist(i + 1)) {
                pcb.memory.appendToolResultTurn(
                  CanonicalToolResultTurn(
                    canonicalCallId: remaining.canonicalCallId,
                    toolName: remaining.name,
                    content: skippedJson,
                    isError: true,
                  ),
                );
              }
            }

            final val = toolRes.value!;
            final StopReason stopReason;
            PendingInputRequest? pendingInput;
            BlockReport? blockReport;
            if (tc.name == sysRequestInputName) {
              stopReason = StopReason.needsInput;
              pendingInput = PendingInputRequest.fromJson(val);
            } else {
              blockReport = BlockReport.fromJson(val);
              stopReason = blockReport.blockerType == 'replan_required'
                  ? StopReason.replanRequired
                  : StopReason.blocked;
            }

            final telemetry = LlmUsageTelemetry(
              promptTokens: promptAgg,
              completionTokens: completionAgg,
              cachedTokens: hasAnyCached ? cachedAgg : null,
              cacheWriteTokens: hasAnyCacheWrite ? cacheWriteAgg : null,
              costMicroUsd: hasAnyCost ? costAgg : null,
              ttftMs: lastTtftMs,
              durationMs: durationAgg,
            );
            _emit(
              AgentTurnCompletedEvent(
                sessionId: sessionId,
                turnIndex: turnIndex,
                model: resolvedModel,
                finalText: content,
                steps: steps,
                toolCallsExecuted: toolCallsExecuted,
                usage: telemetry,
                pagingSummary: lastPagingSummary,
                stopReason: stopReason,
                pendingInput: pendingInput,
                blockReport: blockReport,
              ),
            );
            final suspendedRes = AgentTurnResult.success(
              turnIndex: turnIndex,
              model: resolvedModel,
              reasoningEffort: resolvedEffort,
              finalText: content,
              thoughtText: thoughtText,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              usage: telemetry,
              pagingSummary: lastPagingSummary,
              stopReason: stopReason,
              pendingInput: pendingInput,
              blockReport: blockReport,
            );
            onTurnCompleted?.call(suspendedRes);
            return suspendedRes;
          }

          if (!toolRes.ok) {
            final err = toolRes.error!;
            final isFatalQuota =
                err.code == SyscallErrorCode.edquot && !err.recoverable;
            final isCancelled = err.code == SyscallErrorCode.ecancelled;
            if (isFatalQuota || isCancelled) {
              if (i + 1 < canonicalCalls.length) {
                _appendAbortedToolResults(canonicalCalls.sublist(i + 1), err);
              }
              _emit(
                AgentTurnFailedEvent(
                  sessionId: sessionId,
                  turnIndex: turnIndex,
                  model: resolvedModel,
                  error: err,
                ),
              );
              return AgentTurnResult.failure(
                turnIndex: turnIndex,
                model: resolvedModel,
                reasoningEffort: resolvedEffort,
                error: err,
                steps: steps,
                toolCallsExecuted: toolCallsExecuted,
              );
            }
          }
        }
      }

      final stepLimitError = SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'MAX_STEPS_EXCEEDED',
        message:
            'LeadAgent exceeded maxStepsPerTurn ($maxStepsPerTurn) without a final response.',
        recoverable: false,
      );
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          model: resolvedModel,
          error: stepLimitError,
        ),
      );
      return AgentTurnResult.failure(
        turnIndex: turnIndex,
        model: resolvedModel,
        reasoningEffort: resolvedEffort,
        error: stepLimitError,
        steps: steps,
        toolCallsExecuted: toolCallsExecuted,
      );
    } finally {
      _activeTurnModel = null;
      _activeTurnReasoningEffort = null;
      pcb.memory.ephemeralSegment.dynamicContextSummary = null;
      pcb.memory.ephemeralSegment.currentUserInput = null;
      if (pcb.state != ProcessState.terminated) {
        pcb.state = ProcessState.ready;
      }
      if (onTurnExitCleanup != null) {
        await onTurnExitCleanup!();
      }
    }
  }

  /// Appends synthetic error tool results for unexecuted trailing calls to preserve 1:1 `tool_call_id` pairing ([D-207], [D-214]).
  void _appendAbortedToolResults(
    List<CanonicalToolCall> remainingCalls,
    SyscallError abortError,
  ) {
    final content = abortError.toJsonString();
    for (final remaining in remainingCalls) {
      pcb.memory.appendToolResultTurn(
        CanonicalToolResultTurn(
          canonicalCallId: remaining.canonicalCallId,
          toolName: remaining.name,
          content: content,
          isError: true,
        ),
      );
    }
  }

  /// Closes the event stream when the agent is disposed.
  Future<void> dispose() async {
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
  }

  /// Builds [CleanPageSourceMeta] for reproducible Read-Only syscalls ([D-202], [D-206], `OM-203`).
  ///
  /// Returns `null` for side-effecting, non-deterministic, or incomplete results so they remain Dirty Pages.
  static CleanPageSourceMeta? buildCleanPageSourceMeta(
    CanonicalToolCall tc,
    Map<String, dynamic> resultPayload,
  ) {
    switch (tc.name) {
      case 'sys_read_lines':
        final sha = (resultPayload['sha256'] as String?)?.trim();
        if (sha == null || sha.isEmpty) {
          return null;
        }
        final virtualPath = (resultPayload['path'] as String?) ??
            (tc.arguments['path'] as String?);
        final isSkill =
            virtualPath != null && virtualPath.startsWith('/skills');
        final rawModified = resultPayload['modifiedUtc'];
        final modifiedUtc = rawModified is String
            ? DateTime.tryParse(rawModified)?.toUtc()
            : null;
        final byteLength = (resultPayload['byteLength'] as num?)?.toInt();
        final startLine = (resultPayload['startLine'] as num?)?.toInt() ??
            (tc.arguments['startLine'] as num?)?.toInt();
        final endLine = (resultPayload['endLine'] as num?)?.toInt() ??
            (tc.arguments['endLine'] as num?)?.toInt();
        return CleanPageSourceMeta(
          sourceKind: isSkill
              ? CleanSourceKind.skillFile
              : CleanSourceKind.workspaceFile,
          syscallName: tc.name,
          replayArgs: tc.arguments,
          virtualPath: virtualPath,
          startLine: startLine,
          endLine: endLine,
          readSha256: sha,
          readModifiedUtc: modifiedUtc,
          readByteLength: byteLength,
        );
      case 'sys_skill_read':
        final sha = (resultPayload['sha256'] as String?)?.trim();
        if (sha == null || sha.isEmpty) {
          return null;
        }
        final virtualPath = (resultPayload['virtualPath'] as String?) ??
            (resultPayload['path'] as String?) ??
            (tc.arguments['path'] as String?);
        final rawModified = resultPayload['modifiedUtc'];
        final modifiedUtc = rawModified is String
            ? DateTime.tryParse(rawModified)?.toUtc()
            : null;
        final byteLength = (resultPayload['byteLength'] as num?)?.toInt();
        return CleanPageSourceMeta(
          sourceKind: CleanSourceKind.skillFile,
          syscallName: tc.name,
          replayArgs: tc.arguments,
          virtualPath: virtualPath,
          readSha256: sha,
          readModifiedUtc: modifiedUtc,
          readByteLength: byteLength,
        );
      case 'sys_jj_status':
      case 'sys_jj_log':
      case 'sys_jj_diff':
      case 'sys_jj_conflicts':
      case 'sys_glob':
      case 'sys_grep':
        var commitId = (resultPayload['commitId'] as String?)?.trim();
        if (commitId == null || commitId.isEmpty) {
          final wc = resultPayload['workingCopy'];
          if (wc is Map) {
            commitId = (wc['commit_id'] as String?)?.trim();
          }
        }
        if (commitId == null || commitId.isEmpty) {
          return null;
        }
        final opId = (resultPayload['opId'] as String?)?.trim();
        return CleanPageSourceMeta(
          sourceKind: CleanSourceKind.vcsSnapshot,
          syscallName: tc.name,
          replayArgs: tc.arguments,
          readCommitId: commitId,
          readOpId: (opId == null || opId.isEmpty) ? null : opId,
        );
      default:
        return null;
    }
  }

  void _emit(AgentLoopEvent event) {
    if (!_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  static String _generateUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}

/// Abstract process runner boundary allowing Stage 1 green tasks and Stage 2/3 Isolate runners ([D-005], [D-1007]).
abstract interface class ProcessRunner {
  Stream<AgentLoopEvent> get events;

  ModelResolver get modelResolver;

  ReasoningEffortResolver get reasoningEffortResolver;

  Future<AgentTurnResult> submitPrompt({
    required String userInput,
    String? dynamicContextSummary,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    double? temperature,
    int? maxTokens,
    ExecutionPriority? executionPriority,
  });

  SyscallResult<ModelIdentifier> setSessionModel(String rawModel);

  SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue);

  void cancelActiveTurn([String? reason]);

  Future<void> dispose();
}

/// Stage 1 single-process logical task runner executing [LeadAgent] in the host Isolate ([D-005], [D-1007]).
class GreenTaskProcessRunner implements ProcessRunner {
  GreenTaskProcessRunner({
    required this.leadAgent,
    this.onKillTree,
  });

  final LeadAgent leadAgent;
  final Future<void> Function(String reason)? onKillTree;
  CancellationTokenSource? _activeCancelSource;
  Future<void> _turnQueue = Future<void>.value();
  bool _disposed = false;
  final List<String> _pendingStopConstraints = <String>[];

  @override
  Stream<AgentLoopEvent> get events => leadAgent.events;

  @override
  ModelResolver get modelResolver => leadAgent.modelResolver;

  @override
  ReasoningEffortResolver get reasoningEffortResolver =>
      leadAgent.reasoningEffortResolver;

  @override
  Future<AgentTurnResult> submitPrompt({
    required String userInput,
    String? dynamicContextSummary,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    double? temperature,
    int? maxTokens,
    ExecutionPriority? executionPriority,
  }) {
    if (_disposed) {
      return Future<AgentTurnResult>.value(
        const AgentTurnResult.failure(
          turnIndex: 0,
          error: SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'RUNNER_DISPOSED',
            message: 'GreenTaskProcessRunner has been disposed.',
          ),
        ),
      );
    }

    final completer = Completer<AgentTurnResult>();
    _turnQueue = _turnQueue.then((_) async {
      if (_disposed) {
        completer.complete(
          const AgentTurnResult.failure(
            turnIndex: 0,
            error: SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'RUNNER_DISPOSED',
              message: 'GreenTaskProcessRunner has been disposed.',
            ),
          ),
        );
        return;
      }

      final cancelSource = CancellationTokenSource();
      _activeCancelSource = cancelSource;
      try {
        final result = await leadAgent.runTurn(
          userInput: userInput,
          dynamicContextSummary: dynamicContextSummary,
          modelOverride: modelOverride,
          reasoningEffortOverride: reasoningEffortOverride,
          hasReasoningEffortOverride: hasReasoningEffortOverride,
          cancelToken: cancelSource.token,
          temperature: temperature,
          maxTokens: maxTokens,
          executionPriority: executionPriority,
        );
        completer.complete(result);
      } catch (e) {
        completer.complete(
          AgentTurnResult.failure(
            turnIndex: 0,
            error: SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'UNHANDLED_AGENT_ERROR',
              message: e.toString(),
            ),
          ),
        );
      } finally {
        if (identical(_activeCancelSource, cancelSource)) {
          _activeCancelSource = null;
        }
      }
    });

    return completer.future;
  }

  @override
  SyscallResult<ModelIdentifier> setSessionModel(String rawModel) {
    return leadAgent.modelResolver.setSessionModel(rawModel);
  }

  @override
  SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue) {
    return leadAgent.reasoningEffortResolver.setSessionReasoningEffort(
      rawValue,
    );
  }

  @override
  void cancelActiveTurn([String? reason]) {
    leadAgent.pcb.suspendController.releaseForTermination();
    _activeCancelSource?.cancel(reason);
  }

  /// Delivers a process control signal (`SIGSTOP`, `SIGCONT`, `SIGKILL`) to the root `LeadAgent` ([D-312], [D-314]).
  void sendSignal(
    ProcessSignalKind signal, {
    String? constraintMessage,
    String? reason,
  }) {
    switch (signal) {
      case ProcessSignalKind.sigstop:
        if (constraintMessage != null && constraintMessage.trim().isNotEmpty) {
          _pendingStopConstraints.add(constraintMessage.trim());
        }
        leadAgent.pcb.suspendController.requestStop(reason: reason);
        if (leadAgent.pcb.state != ProcessState.terminated) {
          leadAgent.pcb.state = ProcessState.stopped;
        }
      case ProcessSignalKind.sigcont:
        if (_pendingStopConstraints.isNotEmpty) {
          for (final preAttached in _pendingStopConstraints) {
            leadAgent.pcb.suspendController.requestContinue(
              constraintMessage: preAttached,
            );
          }
          _pendingStopConstraints.clear();
        }
        leadAgent.pcb.suspendController.requestContinue(
          constraintMessage: constraintMessage,
        );
        if (leadAgent.pcb.state == ProcessState.stopped) {
          leadAgent.pcb.state = ProcessState.running;
        }
      case ProcessSignalKind.sigkill:
        unawaited(killActiveTurnAndTree(reason ?? 'KILLED_BY_SIGNAL'));
    }
  }

  /// Releases any suspend lock, cancels the active turn, invokes [onKillTree], and awaits turn exit ([D-314]).
  Future<void> killActiveTurnAndTree([
    String reason = 'KILLED_BY_SIGNAL',
  ]) async {
    leadAgent.pcb.suspendController.releaseForTermination();
    _activeCancelSource?.cancel(reason);
    if (onKillTree != null) {
      await onKillTree!(reason);
    }
    await _turnQueue;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    cancelActiveTurn('ProcessRunner disposed');
    await _turnQueue;
    leadAgent.pcb.state = ProcessState.terminated;
    await leadAgent.dispose();
  }
}
