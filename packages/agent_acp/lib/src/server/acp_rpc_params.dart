import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import '../acp_event_mapper.dart';
import '../json_rpc_peer.dart';

/// Bootstrap factory signature allowing tests to customize [KernelBootstrapConfig]
/// (e.g., injecting mock LLM drivers) while keeping ACP wiring identical ([D-018]).
typedef AcpBootstrapFactory = KernelBootstrap Function(
  KernelBootstrapConfig config,
);

/// Default model options advertised in `session/new` and `session/set_config_option` ([D-018]).
class AcpModelOption {
  const AcpModelOption({
    required this.value,
    required this.name,
    required this.description,
  });

  final String value;
  final String name;
  final String description;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'value': value,
      'name': name,
      'description': description,
    };
  }
}

/// Configuration options for `AcpServer` ([D-018], [D-022], [D-219], [D-801]..[D-818]).
class AcpServerConfig {
  const AcpServerConfig({
    this.startupModel,
    this.startupFallbackModel,
    this.startupReasoningEffort,
    this.defaultAgentHomeDir,
    this.systemInstruction,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openAiCompatBaseUrl,
    this.modelPolicy,
    this.execPolicy,
    this.modelCatalogService,
    this.maxStepsPerTurn = 64,
    this.kanbanMaxStepsPerTurn,
    this.maxSyscallsPerTurn,
    this.jjExecutable = 'jj',
    this.skillsDirs = const <String>[],
    this.skillsDirEnv,
    this.maxContextTokens,
    this.mcpServers = const <McpServerSpec>[],
    this.bootstrapFactory,
    this.clock,
    this.sessionIdleEvictThreshold = const Duration(minutes: 30),
    this.snapshotIdleReloadThreshold = const Duration(minutes: 15),
    this.retrospectiveIdleDelay = const Duration(minutes: 3),
    this.retrospectiveExecutor,
    this.providerExecutionQueue,
    this.repoLockRegistry,
    this.boardCoordinatorRegistry,
  });

  final String? startupModel;

  /// Daemon-level fallback default model (`--default-model`, Priority 5 in [ModelResolver]; [D-807]).
  final String? startupFallbackModel;

  /// Explicit startup reasoning effort (`--reasoning-effort`, Priority 3 in [ReasoningEffortResolver]; [D-1010]).
  final String? startupReasoningEffort;

  /// Optional default Bot Home directory (`--bot-home`; [D-802]).
  final String? defaultAgentHomeDir;

  final String? systemInstruction;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openAiCompatBaseUrl;

  /// Optional explicit [ModelPolicy] override (primarily for tests, [D-410]).
  final ModelPolicy? modelPolicy;

  /// Optional explicit [ExecPolicyConfig] override (primarily for tests, [D-510]).
  final ExecPolicyConfig? execPolicy;

  /// Optional shared [ModelCatalogService] instance ([D-409], [D-410]).
  final ModelCatalogService? modelCatalogService;

  final int maxStepsPerTurn;

  /// Optional explicit Kanban task/review ReAct step limit (`--kanban-max-steps`;
  /// defaults to `max(200, maxStepsPerTurn)`; [D-1505]).
  final int? kanbanMaxStepsPerTurn;

  final int? maxSyscallsPerTurn;
  final String jjExecutable;

  /// Repeatable `--skills-dir <path>` directories in priority order ([D-203], [D-219]).
  final List<String> skillsDirs;

  /// Captured `AGENT_OS_SKILLS_DIR` environment value for session skill loading ([D-203], [D-219]).
  final String? skillsDirEnv;

  /// Optional session-wide effective context window cap (`--max-context-tokens`) ([D-316], [D-320]).
  final int? maxContextTokens;

  /// CLI `--mcp-server` specifications merged with `session/new` `mcpServers` ([D-303], [D-320]).
  final List<McpServerSpec> mcpServers;

  final AcpBootstrapFactory? bootstrapFactory;

  /// Injectable clock for idle eviction, context reload, and retrospective scheduling (`TA-03`).
  final DateTime Function()? clock;

  /// Idle threshold before [ActorSessionManager.sweepIdleSessions] evicts a session to disk.
  final Duration sessionIdleEvictThreshold;

  /// Idle threshold before pending context updates trigger a Segment 0 reload.
  final Duration snapshotIdleReloadThreshold;

  /// Idle delay after a substantive Bot turn before triggering retrospective distillation.
  final Duration retrospectiveIdleDelay;

  /// Optional custom [RetrospectiveJobExecutor] override (primarily for tests).
  final RetrospectiveJobExecutor? retrospectiveExecutor;

  /// Optional shared [ProviderExecutionQueue] (defaults to a single daemon-wide instance, `TA-01`).
  final ProviderExecutionQueue? providerExecutionQueue;

  /// Optional shared [JjRepositoryLockRegistry] (defaults to a single daemon-wide instance, [D-813]).
  final JjRepositoryLockRegistry? repoLockRegistry;

  /// Optional shared [BoardCoordinatorRegistry] (defaults to a single daemon-wide instance, [D-905]).
  final BoardCoordinatorRegistry? boardCoordinatorRegistry;
}

/// Converts a kernel/runtime [SyscallError] into a structured [JsonRpcException] ([D-1314]).
///
/// Maps `SyscallErrorCode.einval` to `-32602` (`invalidParams`) and all other errors to `-32000`
/// (`serverError`), redacting both `message` and `data` when [redactor] is supplied.
/// When [mapEnoentToInvalidParams] is `true`, `SyscallErrorCode.enoent` (except
/// `WORKSPACE_MISSING_ON_RESUME`) is also mapped to `-32602` to preserve existing ACP contracts.
Never throwSyscallRpcError(
  SyscallError err, {
  SecretRedactor? redactor,
  bool mapEnoentToInvalidParams = false,
}) {
  final isInvalidParams = err.code == SyscallErrorCode.einval ||
      (mapEnoentToInvalidParams &&
          err.code == SyscallErrorCode.enoent &&
          err.reason != 'WORKSPACE_MISSING_ON_RESUME');
  final rpcCode = isInvalidParams
      ? JsonRpcErrorCodes.invalidParams
      : JsonRpcErrorCodes.serverError;
  final message =
      redactor != null ? redactor.redactString(err.message) : err.message;
  final data =
      redactor != null ? redactor.redactJson(err.toJson()) : err.toJson();
  throw JsonRpcException(rpcCode, message, data: data);
}

/// Type-safe parameter reader for ACP JSON-RPC 2.0 request handlers ([D-1314]).
///
/// Always throws [JsonRpcException] with [JsonRpcErrorCodes.invalidParams] (`-32602`)
/// when a parameter is missing, has an unexpected type, or violates bounds.
class AcpRpcParams {
  const AcpRpcParams(
    this.raw, {
    this.fieldFormatter,
  });

  final Map<String, dynamic> raw;

  /// Optional formatter applied to field names in default error messages
  /// (e.g. `(k) => '_meta["$k"]'` or `(k) => 'budget.$k'`).
  final String Function(String key)? fieldFormatter;

  bool containsKey(String key) => raw.containsKey(key);

  String _label(String key) =>
      fieldFormatter != null ? fieldFormatter!(key) : key;

  Never _invalid(String message, {Object? data}) {
    throw JsonRpcException(
      JsonRpcErrorCodes.invalidParams,
      message,
      data: data,
    );
  }

  /// Reads a required string parameter [key].
  String requireString(
    String key, {
    bool trim = true,
    bool allowEmpty = false,
    String? message,
    Object? data,
  }) {
    final value = raw[key];
    final label = _label(key);
    if (value is! String) {
      _invalid(
        message ??
            (allowEmpty
                ? 'Invalid params: $label must be a string.'
                : 'Invalid params: $label must be a non-empty string.'),
        data: data,
      );
    }
    final result = trim ? value.trim() : value;
    if (!allowEmpty && result.isEmpty) {
      _invalid(
        message ?? 'Invalid params: $label must be a non-empty string.',
        data: data,
      );
    }
    return result;
  }

  /// Reads an optional string parameter [key]; returns `null` when absent or `null`.
  String? optionalString(
    String key, {
    bool trim = false,
    bool emptyAsNull = false,
    bool rejectEmpty = false,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = _label(key);
    if (value is! String) {
      _invalid(
        message ??
            (rejectEmpty
                ? 'Invalid params: $label must be a non-empty string.'
                : 'Invalid params: $label must be a string.'),
        data: data,
      );
    }
    final result = trim ? value.trim() : value;
    if (rejectEmpty && result.isEmpty) {
      _invalid(
        message ?? 'Invalid params: $label must be a non-empty string.',
        data: data,
      );
    }
    if (emptyAsNull && result.isEmpty) {
      return null;
    }
    return result;
  }

  /// Reads an optional string parameter [key], trimming whitespace and converting empty strings to `null`.
  String? optionalNonEmptyString(
    String key, {
    String? message,
    Object? data,
  }) {
    return optionalString(
      key,
      trim: true,
      emptyAsNull: true,
      message: message,
      data: data,
    );
  }

  /// Reads a required integer parameter [key] with optional inclusive [min] / [max] bounds.
  int requireInt(
    String key, {
    int? min,
    int? max,
    String? message,
    Object? data,
  }) {
    final value = raw[key];
    final label = _label(key);
    if (value is! int) {
      _invalid(
        message ?? 'Invalid params: $label must be an integer.',
        data: data,
      );
    }
    if (min != null && value < min) {
      _invalid(
        message ??
            (min == 1
                ? 'Invalid params: $label must be a positive integer.'
                : 'Invalid params: $label must be >= $min.'),
        data: data,
      );
    }
    if (max != null && value > max) {
      _invalid(
        message ?? 'Invalid params: $label must be <= $max.',
        data: data,
      );
    }
    return value;
  }

  /// Reads an optional integer parameter [key] with optional inclusive [min] / [max] bounds.
  int? optionalInt(
    String key, {
    int? min,
    int? max,
    int? defaultValue,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    return requireInt(
      key,
      min: min,
      max: max,
      message: message,
      data: data,
    );
  }

  /// Reads an optional floating-point number parameter [key]; returns `null` when absent or `null`.
  double? optionalDouble(
    String key, {
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = _label(key);
    if (value is! num) {
      _invalid(
        message ?? 'Invalid params: $label must be a number.',
        data: data,
      );
    }
    return value.toDouble();
  }

  /// Reads a required boolean parameter [key].
  bool requireBool(
    String key, {
    String? message,
    Object? data,
  }) {
    final value = raw[key];
    final label = _label(key);
    if (value is! bool) {
      _invalid(
        message ?? 'Invalid params: $label must be a boolean.',
        data: data,
      );
    }
    return value;
  }

  /// Reads an optional boolean parameter [key], defaulting to [defaultValue] when absent or `null`.
  bool optionalBool(
    String key, {
    bool defaultValue = false,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    final value = raw[key];
    final label = _label(key);
    if (value is! bool) {
      _invalid(
        message ?? 'Invalid params: $label must be a boolean.',
        data: data,
      );
    }
    return value;
  }

  /// Reads an optional list parameter [key]; returns `null` when absent or `null`.
  List<dynamic>? optionalList(
    String key, {
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = _label(key);
    if (value is! List) {
      _invalid(
        message ?? 'Invalid params: $label must be a list.',
        data: data,
      );
    }
    return value;
  }

  /// Reads a required list parameter [key].
  List<dynamic> requireList(
    String key, {
    String? message,
    Object? data,
  }) {
    final list = optionalList(key, message: message, data: data);
    if (list == null) {
      final label = _label(key);
      _invalid(
        message ?? 'Invalid params: $label must be a list.',
        data: data,
      );
    }
    return list;
  }

  /// Reads an optional list of strings for [key]; returns `null` when absent or `null`.
  List<String>? optionalStringList(
    String key, {
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  }) {
    final list = optionalList(key, message: message, data: data);
    if (list == null) {
      return null;
    }
    final label = _label(key);
    final result = <String>[];
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! String) {
        _invalid(
          message ?? 'Invalid params: $label[$i] must be a string.',
          data: data,
        );
      }
      final normalized = trimItems ? item.trim() : item;
      if (!allowEmptyItems && normalized.isEmpty) {
        _invalid(
          message ?? 'Invalid params: $label[$i] must not be empty.',
          data: data,
        );
      }
      result.add(normalized);
    }
    return List<String>.unmodifiable(result);
  }

  /// Reads a required list of strings for [key].
  List<String> requireStringList(
    String key, {
    bool allowEmpty = false,
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  }) {
    final list = optionalStringList(
      key,
      trimItems: trimItems,
      allowEmptyItems: allowEmptyItems,
      message: message,
      data: data,
    );
    final label = _label(key);
    if (list == null) {
      _invalid(
        message ?? 'Invalid params: $label must be a list of strings.',
        data: data,
      );
    }
    if (!allowEmpty && list.isEmpty) {
      _invalid(
        message ?? 'Invalid params: $label must not be empty.',
        data: data,
      );
    }
    return list;
  }

  /// Reads a required non-empty card identifier from [primaryKey] or [fallbackKey].
  String requireCardId({
    String primaryKey = 'cardId',
    String fallbackKey = 'taskId',
  }) {
    final cardId = optionalNonEmptyString(primaryKey) ??
        optionalNonEmptyString(fallbackKey);
    if (cardId == null) {
      _invalid('Invalid params: ${_label(primaryKey)} must be a non-empty string.');
    }
    return cardId;
  }

  /// Reads an optional JSON object map for [key]; returns `null` when absent or `null`.
  Map<String, dynamic>? optionalMap(
    String key, {
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = _label(key);
    if (value is! Map) {
      _invalid(
        message ?? 'Invalid params: $label must be an object.',
        data: data,
      );
    }
    return value.map<String, dynamic>(
      (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
    );
  }

  /// Reads an optional nested JSON object wrapped in [AcpRpcParams].
  AcpRpcParams? optionalObject(
    String key, {
    String Function(String childKey)? fieldFormatter,
    String? message,
    Object? data,
  }) {
    final map = optionalMap(key, message: message, data: data);
    if (map == null) {
      return null;
    }
    return AcpRpcParams(map, fieldFormatter: fieldFormatter);
  }

  /// Reads a required enum value matched via [wireOf] using [tryParseEnumByWire].
  T requireEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
    String? message,
    Object? data,
  }) {
    final rawStr = requireString(
      key,
      trim: true,
      allowEmpty: false,
      message: message,
      data: data,
    );
    final parsed = tryParseEnumByWire<T>(
      values,
      rawStr,
      wireOf,
      caseSensitive: caseSensitive,
    );
    if (parsed == null) {
      final label = _label(key);
      final allowed = values.map(wireOf).join(', ');
      _invalid(
        message ??
            'Invalid params: unsupported $label "$rawStr". Expected one of [$allowed].',
        data: data,
      );
    }
    return parsed;
  }

  /// Reads an optional enum value matched via [wireOf], returning [defaultValue] when absent or `null`.
  T? optionalEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    T? defaultValue,
    bool caseSensitive = false,
    bool emptyAsNull = false,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    final rawStr = optionalString(
      key,
      trim: true,
      emptyAsNull: emptyAsNull,
      rejectEmpty: !emptyAsNull,
      message: message,
      data: data,
    );
    if (rawStr == null) {
      return defaultValue;
    }
    final parsed = tryParseEnumByWire<T>(
      values,
      rawStr,
      wireOf,
      caseSensitive: caseSensitive,
    );
    if (parsed == null) {
      final label = _label(key);
      final allowed = values.map(wireOf).join(', ');
      _invalid(
        message ??
            'Invalid params: unsupported $label "$rawStr". Expected one of [$allowed].',
        data: data,
      );
    }
    return parsed;
  }

  /// Parses an optional [ReasoningEffort] wire value using [ReasoningEffort.parseOptional].
  ReasoningEffortParseResult? optionalReasoningEffort(
    String key, {
    bool emptyAsNull = false,
    bool rejectEmpty = false,
    String? fieldName,
    String? typeErrorMessage,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final rawStr = optionalString(
      key,
      trim: false,
      message: typeErrorMessage ??
          (rejectEmpty
              ? 'Invalid params: ${_label(key)} must be a non-empty string.'
              : 'Invalid params: ${_label(key)} must be a string.'),
    );
    if (rawStr == null) {
      return null;
    }
    if (rawStr.trim().isEmpty) {
      if (emptyAsNull) {
        return null;
      }
      if (rejectEmpty) {
        _invalid(
          typeErrorMessage ??
              'Invalid params: ${_label(key)} must be a non-empty string.',
        );
      }
    }
    final check = ReasoningEffort.parseOptional(
      rawStr,
      fieldName: fieldName ?? _label(key),
    );
    if (!check.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        check.error!.message,
        data: check.error!.toJson(),
      );
    }
    return check.value!;
  }

  /// Parses an optional canonical `<providerId>/<modelName>` string and optionally validates it against [policy].
  String? optionalModelId(
    String key, {
    ModelPolicy? policy,
    bool includeErrorData = true,
    bool rejectEmpty = true,
    String? message,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = optionalString(
      key,
      trim: true,
      rejectEmpty: rejectEmpty,
      emptyAsNull: !rejectEmpty,
      message: message,
    );
    if (value == null) {
      return null;
    }
    final check = ModelIdentifier.parse(value);
    if (!check.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        check.error!.message,
        data: includeErrorData ? check.error!.toJson() : null,
      );
    }
    if (policy != null) {
      final policyErr = policy.validateModel(check.value!);
      if (policyErr != null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          policyErr.message,
          data: policyErr.toJson(),
        );
      }
    }
    return check.value!.canonicalId;
  }

  /// Parses an optional [CardBudget] JSON object parameter [key].
  CardBudget? optionalCardBudget(String key) {
    final obj = optionalObject(
      key,
      fieldFormatter: (child) => 'budget.$child',
      message: 'Invalid params: budget must be an object.',
    );
    if (obj == null) {
      return null;
    }
    return CardBudget(
      maxTotalTokens: obj.optionalInt('maxTotalTokens'),
      maxUncachedPromptTokens: obj.optionalInt('maxUncachedPromptTokens'),
      maxCostMicroUsd: obj.optionalInt('maxCostMicroUsd'),
    );
  }
}

/// Deferred binding between a [ManagedActorSession] and its [AcpEventMapper] subscription.
class AcpEventBinding {
  AcpEventMapper? mapper;
  StreamSubscription<AgentLoopEvent>? eventSubscription;
}

/// Registered ACP session entry combining [ManagedActorSession], [AcpEventMapper],
/// model option catalog, and [ModelPolicy] ([D-018], [D-1311]).
class AcpSessionEntry {
  AcpSessionEntry({
    required this.managed,
    required this.mapper,
    required this.eventSubscription,
    required List<AcpModelOption> initialCatalog,
    required this.modelPolicy,
  }) : _modelOptions = List<AcpModelOption>.from(initialCatalog);

  final ManagedActorSession managed;
  final AcpEventMapper mapper;
  final StreamSubscription<AgentLoopEvent> eventSubscription;
  final ModelPolicy modelPolicy;
  final List<AcpModelOption> _modelOptions;

  String get sessionId => managed.sessionId;
  KernelBootstrap get bootstrap => managed.bootstrap;
  String get modeId => managed.modeId;
  set modeId(String value) => managed.modeId = value;
  bool get isPromptActive => managed.isPromptActive;

  void ensureModelInOptions(String canonicalModelId) {
    final parsed = ModelIdentifier.parse(canonicalModelId);
    if (!parsed.ok || modelPolicy.validateModel(parsed.value!) != null) {
      return;
    }
    final exists = _modelOptions.any((opt) => opt.value == canonicalModelId);
    if (!exists) {
      _modelOptions.add(
        AcpModelOption(
          value: canonicalModelId,
          name: canonicalModelId,
          description: 'Custom configured model',
        ),
      );
    }
  }

  void mergeModelOptions(List<AcpModelOption> options) {
    for (final opt in options) {
      if (!_modelOptions.any((existing) => existing.value == opt.value)) {
        _modelOptions.add(opt);
      }
    }
  }

  List<Map<String, dynamic>> buildConfigOptions() {
    final current = bootstrap.modelResolver.effectiveModelString();
    ensureModelInOptions(current);
    final effortResolver = bootstrap.reasoningEffortResolver;
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'model',
        'name': 'Model',
        'description': 'Active LLM provider/model for subsequent turns',
        'category': 'model',
        'type': 'select',
        'currentValue': current,
        'options': _modelOptions.map((o) => o.toJson()).toList(growable: false),
      },
      <String, dynamic>{
        'id': 'reasoning_effort',
        'name': 'Reasoning Effort',
        'description':
            'Reasoning intensity for subsequent turns (auto-shifted to nearest supported level per model)',
        'category': 'thought_level',
        'type': 'select',
        'currentValue': effortResolver.sessionSelectedWireValue,
        'options': <Map<String, dynamic>>[
          <String, dynamic>{
            'value': ReasoningEffort.defaultToken,
            'name': effortResolver.defaultOptionLabel,
          },
          const <String, dynamic>{
            'value': 'off',
            'name': 'Off (Disable Thinking)',
          },
          const <String, dynamic>{'value': 'minimal', 'name': 'Minimal'},
          const <String, dynamic>{'value': 'low', 'name': 'Low'},
          const <String, dynamic>{'value': 'medium', 'name': 'Medium'},
          const <String, dynamic>{'value': 'high', 'name': 'High'},
          const <String, dynamic>{
            'value': 'xhigh',
            'name': 'Extra High (xhigh)',
          },
          const <String, dynamic>{'value': 'max', 'name': 'Max'},
        ],
      },
    ];
  }
}

/// Internal host contract exposed by `AcpServer` to the 4 domain RPC handler modules ([D-1311]).
abstract interface class AcpServerHost {
  int get acpProtocolVersion;
  AcpServerConfig get config;
  ModelCatalogService get modelCatalogService;
  ProviderExecutionQueue get providerQueue;
  JjRepositoryLockRegistry get repoLockRegistry;
  BackgroundJobScheduler get jobScheduler;
  ActorSessionManager get actorManager;
  BoardCoordinatorRegistry get boardRegistry;
  SharedBoardCoordinatorRegistry get sharedBoardRegistry;
  PersonaInspectionService get personaInspectionService;
  PersonaManagementService get personaManagementService;
  GroupChatOrchestrator get groupChatOrchestrator;
  TaskDecompositionService get taskDecompositionService;
  TaskBoundTurnRunner get taskBoundTurnRunner;
  ProcessSignalDispatcher get processSignalDispatcher;
  Set<String> get knownAgentHomeDirs;
  bool get isDisposed;

  /// Active dynamically-switched workspace `cwd`, or initial session `cwd` if known ([D-1411]).
  String? get activeWorkspaceCwd;

  /// Active dynamically-switched or default Bot Home directory (`null` in Mode A; [D-1411]).
  String? get activeAgentHomeDir;

  /// Records an initial active workspace scope from `session/new` when unset.
  void recordActiveWorkspaceFromSession({
    required String cwd,
    String? agentHomeDir,
  });

  /// Updates the mutable active workspace `cwd` and `agentHomeDir` scope ([D-1411]).
  void setActiveWorkspaceScope({
    required String cwd,
    String? agentHomeDir,
    bool detachBotHome = false,
  });

  /// Cancels and removes a stale/evicted [AcpSessionEntry] from the server registry ([D-1411]).
  Future<void> removeSessionEntry(String sessionId);

  /// Obtains or creates a [BoardCoordinator] with ACP event & chat notification wiring.
  BoardCoordinator getOrCreateBoardCoordinatorForScope({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  });

  /// Obtains or creates a [SharedBoardCoordinator] with ACP event wiring ([D-1413]).
  SharedBoardCoordinator getOrCreateSharedBoardCoordinator(String agentHomeDir);

  void emitTeamEventNotification(TeamEvent event);
  void emitGrowthEventNotification(GrowthEvent event);
  void emitWorkspaceEventNotification(Map<String, dynamic> payload);
  void emitSharedBoardEventNotification(SharedBoardEvent event);
  void emitPersonaEventNotification(PersonaEvent event);
  void emitChatEventNotification(Map<String, dynamic> payload);

  AcpSessionEntry requireSession(Map<String, dynamic> params);
  Future<AcpSessionEntry> requireOrReloadSession(Map<String, dynamic> params);

  AcpSessionEntry ensureAcpSession(
    ManagedActorSession managed, {
    required AcpEventBinding binding,
    List<AcpModelOption> initialCatalog = const <AcpModelOption>[],
    ModelPolicy? modelPolicy,
  });

  Future<SyscallResult<OpenActorSessionResult>> openOrRestoreWithAcpWiring({
    required String cwd,
    String? agentHomeDir,
    String? personaId,
    String? contextId,
    required bool resume,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
  });

  KernelBootstrapConfig customizeBootstrapConfig({
    required KernelBootstrapConfig base,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
    BoardCoordinator? boardCoordinator,
    StackedTaskManager? stackedTaskManager,
  });

  ModelPolicy resolvePolicyForConfig(KernelBootstrapConfig base);

  ModelPolicy resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  });

  Future<String?> resolveOptionalAgentHomeDir(Map<String, dynamic> params);

  Future<String> resolveRequiredAgentHomeDir(
    Map<String, dynamic> params, {
    required String missingReason,
  });

  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params);

  StackedTaskManager requireStackedTaskManager(AcpSessionEntry session);

  Map<String, dynamic> buildBoardStatusSummary({
    BoardCoordinator? coordinator,
  });

  /// Resolves the active workspace `cwd` for diagnostics (`_fm_agent_os/persona_list` etc.; [D-1504], [D-1513]).
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params);

  /// Returns current runtime execution limits and startup model configuration ([D-1505], [D-1513]).
  Map<String, dynamic> getRuntimeSettingsJson();

  /// Atomically updates runtime chat/kanban step limits and resynchronizes all resident sessions ([D-1505], [D-1513]).
  Map<String, dynamic> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  });
}

/// Platform-aware canonical equality check for host file system paths.
bool acpPathsEqual(String a, String b) {
  final normA = p.normalize(p.absolute(a));
  final normB = p.normalize(p.absolute(b));
  return Platform.isWindows
      ? normA.toLowerCase() == normB.toLowerCase()
      : normA == normB;
}
