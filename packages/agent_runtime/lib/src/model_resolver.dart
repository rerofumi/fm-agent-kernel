import 'package:agent_kernel/agent_kernel.dart';

/// Pure callback validating a resolved [ModelIdentifier] against an external policy ([D-005], [D-407]).
typedef ModelPolicyValidator = SyscallError? Function(ModelIdentifier model);

/// Precedence layer that supplied the effective model in [ModelResolver] ([D-807] §6.1, [D-1501]).
enum ModelResolutionLayer {
  turnOverride('turn_override'),
  sessionSelected('session_selected'),
  personaPreferredModel('persona_preferred_model'),
  personaFallbackModel('persona_fallback_model'),
  cliExplicitModel('cli_explicit_model'),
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

/// Resolves `<providerId>/<modelName>` according to 7-stage `[D-1501]` precedence:
/// 1. `turnOverride` (per-turn only, never mutates session selection)
/// 2. `sessionSelected` (1on1 GUI model selection / `session/set_config_option`)
/// 3. `personaPreferredModel` (`profile.yaml` `preferred_model`; if policy-rejected, ONLY explicit `personaFallbackModel` may substitute; otherwise `EINVAL: MODEL_NOT_ALLOWED_BY_POLICY`)
/// 4. `personaFallbackModel` (`profile.yaml` `fallback_model`; also resolves standalone when Layer 3 is unset)
/// 5. `cliExplicitModel` (CLI `--model`; legacy alias: `startupModel`)
/// 6. `startupFallbackModel` (daemon `--default-model`)
/// 7. [defaultModelId] (`local-ollama/gemma4:12b`)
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

  /// Legacy alias for Priority 5 (`cliExplicitModel`).
  String? get startupModel => _cliExplicitModel;

  /// Explicit CLI `--model` passed at startup/session creation (Priority 5).
  String? get cliExplicitModel => _cliExplicitModel;

  /// Currently persisted session model (Priority 2), if explicitly selected.
  String? get sessionSelectedModel => _sessionSelectedModel;

  /// Persona's preferred model from `PersonaManifest` (Priority 3).
  String? get personaPreferredModel => _personaPreferredModel;

  /// Persona's explicit fallback model from `PersonaManifest` (Priority 4).
  String? get personaFallbackModel => _personaFallbackModel;

  /// Daemon-level `--default-model` fallback (Priority 6).
  String? get startupFallbackModel => _startupFallbackModel;

  /// Clears explicit session-level model selection (`Layer 2`), reverting resolution to
  /// Persona (`Layer 3..4`) or CLI/default (`Layer 5..7`) without mutating lower layers ([D-1501]).
  void clearSessionModel() {
    _sessionSelectedModel = null;
  }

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
    if (_personaPreferredModel != null) {
      return _personaPreferredModel!;
    }
    if (_personaFallbackModel != null) {
      return _personaFallbackModel!;
    }
    if (_cliExplicitModel != null) {
      return _cliExplicitModel!;
    }
    if (_startupFallbackModel != null) {
      return _startupFallbackModel;
    }
    return defaultModelId;
  }

  /// Resolves and validates the model with full 7-stage layer attribution ([D-1501]).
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
    if (_personaPreferredModel != null) {
      final parsedPreferred = ModelIdentifier.parse(_personaPreferredModel!);
      if (!parsedPreferred.ok) {
        return SyscallResult<ModelResolutionDetail>.failure(
          parsedPreferred.error!,
        );
      }
      final preferredPolicyErr = modelValidator?.call(parsedPreferred.value!);
      if (preferredPolicyErr == null) {
        return SyscallResult<ModelResolutionDetail>.success(
          ModelResolutionDetail(
            model: parsedPreferred.value!,
            layer: ModelResolutionLayer.personaPreferredModel,
          ),
        );
      }
      // Policy-rejected personaPreferredModel MUST NOT silently downgrade to CLI/default ([D-1501]).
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
                'Persona preferredModel "$_personaPreferredModel" (${preferredPolicyErr.message}) '
                'and fallbackModel "$_personaFallbackModel" (${fallbackRes.error!.message}) '
                'are not allowed by the active model policy.',
            recoverable: true,
            details: <String, dynamic>{
              'preferredModel': _personaPreferredModel,
              'preferredError': preferredPolicyErr.reason,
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
              '(${preferredPolicyErr.message}), and no valid fallbackModel is configured.',
          recoverable: true,
          details: <String, dynamic>{
            'preferredModel': _personaPreferredModel,
            'preferredError': preferredPolicyErr.reason,
          },
        ),
      );
    }
    if (_personaFallbackModel != null) {
      return _resolveSingleLayer(
        _personaFallbackModel!,
        ModelResolutionLayer.personaFallbackModel,
      );
    }
    if (_cliExplicitModel != null) {
      return _resolveSingleLayer(
        _cliExplicitModel!,
        ModelResolutionLayer.cliExplicitModel,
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
