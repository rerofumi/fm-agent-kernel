import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart' show RetrospectiveJobExecutor;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import '../acp_event_mapper.dart';

export 'acp_host_interfaces.dart';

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
    this.fallbackCwd,
    this.systemInstruction,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openCodeGoBaseUrl,
    this.openAiCompatBaseUrl,
    this.providerBaseUrls = const <String, String>{},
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
    this.backgroundJobEngine,
    this.providerExecutionQueue,
    this.repoLockRegistry,
    this.eventBus,
    this.enableKanban = true,
    this.enabledServiceIds,
    this.services,
    this.extraServices = const <SystemService>[],
    this.initialApprovalMode,
  });

  final String? startupModel;

  /// Daemon-level fallback default model (`--default-model`, Priority 5 in [ModelResolver]; [D-807]).
  final String? startupFallbackModel;

  /// Explicit startup reasoning effort (`--reasoning-effort`, Priority 3 in [ReasoningEffortResolver]; [D-1010]).
  final String? startupReasoningEffort;

  /// Optional default Bot Home directory (`--bot-home`; [D-802]).
  final String? defaultAgentHomeDir;

  /// Optional fallback `.jj` repository directory (`--fallback-cwd`) used when
  /// `session/new` receives a non-jj `cwd` (e.g. ACP client registration probes),
  /// and as a lower-priority fallback for `.agent_os/{.env,models.json}`.
  final String? fallbackCwd;

  final String? systemInstruction;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openCodeGoBaseUrl;
  final String? openAiCompatBaseUrl;

  /// Per-provider base URL overrides keyed by canonical provider ID ([D-3203]).
  ///
  /// Takes precedence over the legacy 8 `*BaseUrl` fields when both specify the same provider.
  final Map<String, String> providerBaseUrls;

  /// Merged map of legacy 8 `*BaseUrl` fields and [providerBaseUrls], with
  /// [providerBaseUrls] taking precedence on conflicts ([D-3203]).
  Map<String, String> get effectiveProviderBaseUrls {
    final merged = <String, String>{};
    void putIfPresent(String providerId, String? raw) {
      final trimmed = raw?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        merged[providerId] = trimmed;
      }
    }

    putIfPresent(LlmProviderId.localOllama.id, localOllamaBaseUrl);
    putIfPresent(LlmProviderId.ollamaCloud.id, ollamaCloudBaseUrl);
    putIfPresent(LlmProviderId.openRouter.id, openRouterBaseUrl);
    putIfPresent(LlmProviderId.openai.id, openAiBaseUrl);
    putIfPresent(LlmProviderId.gemini.id, geminiBaseUrl);
    putIfPresent(LlmProviderId.nousPortal.id, nousPortalBaseUrl);
    putIfPresent(LlmProviderId.opencodeGo.id, openCodeGoBaseUrl);
    putIfPresent(LlmProviderId.openaiCompat.id, openAiCompatBaseUrl);

    for (final entry in providerBaseUrls.entries) {
      final key = entry.key.trim();
      final value = entry.value.trim();
      if (key.isNotEmpty && value.isNotEmpty) {
        merged[key] = value;
      }
    }
    return Map<String, String>.unmodifiable(merged);
  }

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

  /// Optional shared generic [BackgroundJobEngine] (defaults to a single
  /// daemon-wide instance owned and disposed by `AcpRuntimeContainer`; [D-2511]).
  final BackgroundJobEngine? backgroundJobEngine;

  /// Optional shared [ProviderExecutionQueue] (defaults to a single daemon-wide instance, `TA-01`).
  final ProviderExecutionQueue? providerExecutionQueue;

  /// Optional shared [JjRepositoryLockRegistry] (defaults to a single daemon-wide instance, [D-813]).
  final JjRepositoryLockRegistry? repoLockRegistry;

  /// Optional shared Plane 3 [SystemEventBus] instance (defaults to a single
  /// daemon-wide bus owned and disposed by `AcpRuntimeContainer`; [D-2404]).
  final SystemEventBus? eventBus;

  /// Mounts the default Ring 1 `KanbanSystemService` when `true` (default
  /// `true`; set to `false` by `agent_os_daemon --no-kanban`; [D-2011]).
  final bool enableKanban;

  /// Optional resolved set of built-in Ring 1 service IDs from CLI profile flags
  /// (`--profile`, `--enable-service`, `--disable-service`, `--no-kanban`;
  /// [D-2308], [D-2309]). Ignored when [services] is non-null.
  final Set<String>? enabledServiceIds;

  /// Optional explicit list of [SystemService]s to mount. When non-null,
  /// overrides [enableKanban] completely (e.g. `services: const []` or
  /// `services: [MockEchoService()]`; [D-2011]).
  final List<SystemService>? services;

  /// Additional [SystemService]s mounted after the default service list
  /// when [services] is `null` ([D-2011]).
  final List<SystemService> extraServices;

  /// Optional initial daemon-side approval mode (`interactive` | `decision` | `allow_once`)
  /// passed to `AutoApprovalSystemService` ([D-4201], [D-4204]).
  final String? initialApprovalMode;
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

/// Fail-closed rejection for `taskId`-bound core RPCs when no mounted Ring 1
/// `SystemService` registered a `TaskBoundRpcDelegate` ([D-2010] §6.3).
///
/// Throws JSON-RPC `-32602` (`Invalid params`) with
/// `data: {code: EINVAL, reason: TASK_SERVICE_NOT_MOUNTED}` before any
/// side effect (image ingest, timeline append, syscall dispatch).
Never throwTaskServiceNotMountedError() {
  throw const JsonRpcException(
    JsonRpcErrorCodes.invalidParams,
    'EINVAL: TASK_SERVICE_NOT_MOUNTED: No mounted system service handles '
    'taskId-bound operations.',
    data: <String, dynamic>{
      'code': 'EINVAL',
      'reason': 'TASK_SERVICE_NOT_MOUNTED',
    },
  );
}

/// Fail-closed rejection for group-chat core RPCs when no mounted Ring 1
/// `SystemService` registered a `GroupChatRpcDelegate` ([D-2703]).
///
/// Throws JSON-RPC `-32602` (`Invalid params`) with
/// `data: {code: EINVAL, reason: CONFERENCE_SERVICE_NOT_MOUNTED}`.
Never throwConferenceServiceNotMountedError() {
  throw const JsonRpcException(
    JsonRpcErrorCodes.invalidParams,
    'EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED: Group chat requires the "conference" Ring 1 service to be mounted.',
    data: <String, dynamic>{
      'code': 'EINVAL',
      'reason': 'CONFERENCE_SERVICE_NOT_MOUNTED',
    },
  );
}

/// Type-safe parameter reader for ACP JSON-RPC 2.0 request handlers ([D-1314], [D-1902], [D-1920]).
///
/// Delegates primitive/collection/enum parsing to [WireJsonParamsReader.jsonRpc] while
/// providing domain-specific parsers (`optionalReasoningEffort`, `optionalModelId`).
/// The Kanban-specific `optionalCardBudget` parser lives in `agent_kanban`
/// ([D-2012]). Always throws [JsonRpcException] with [JsonRpcErrorCodes.invalidParams] (`-32602`).
class AcpRpcParams {
  const AcpRpcParams(
    this.raw, {
    this.fieldFormatter,
  });

  final Map<String, dynamic> raw;

  /// Optional formatter applied to field names in default error messages
  /// (e.g. `(k) => '_meta["$k"]'` or `(k) => 'budget.$k'`).
  final String Function(String key)? fieldFormatter;

  WireJsonParamsReader get _wire => WireJsonParamsReader.jsonRpc(
        raw,
        fieldFormatter: fieldFormatter,
      );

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
  }) =>
      _wire.requireString(
        key,
        trim: trim,
        allowEmpty: allowEmpty,
        message: message,
        data: data,
      );

  /// Reads an optional string parameter [key]; returns `null` when absent or `null`.
  String? optionalString(
    String key, {
    bool trim = false,
    bool emptyAsNull = false,
    bool rejectEmpty = false,
    String? message,
    Object? data,
  }) =>
      _wire.optionalString(
        key,
        trim: trim,
        emptyAsNull: emptyAsNull,
        rejectEmpty: rejectEmpty,
        message: message,
        data: data,
      );

  /// Reads an optional string parameter [key], trimming whitespace and converting empty strings to `null`.
  String? optionalNonEmptyString(
    String key, {
    String? message,
    Object? data,
  }) =>
      _wire.optionalNonEmptyString(
        key,
        message: message,
        data: data,
      );

  /// Reads a required integer parameter [key] with optional inclusive [min] / [max] bounds.
  int requireInt(
    String key, {
    int? min,
    int? max,
    String? message,
    Object? data,
  }) =>
      _wire.requireInt(
        key,
        min: min,
        max: max,
        message: message,
        data: data,
      );

  /// Reads an optional integer parameter [key] with optional inclusive [min] / [max] bounds.
  int? optionalInt(
    String key, {
    int? min,
    int? max,
    int? defaultValue,
    String? message,
    Object? data,
  }) =>
      _wire.optionalInt(
        key,
        min: min,
        max: max,
        defaultValue: defaultValue,
        message: message,
        data: data,
      );

  /// Reads an optional floating-point number parameter [key]; returns `null` when absent or `null`.
  double? optionalDouble(
    String key, {
    String? message,
    Object? data,
  }) =>
      _wire.optionalDouble(
        key,
        message: message,
        data: data,
      );

  /// Reads a required boolean parameter [key].
  bool requireBool(
    String key, {
    String? message,
    Object? data,
  }) =>
      _wire.requireBool(
        key,
        message: message,
        data: data,
      );

  /// Reads an optional boolean parameter [key], defaulting to [defaultValue] when absent or `null`.
  bool optionalBool(
    String key, {
    bool defaultValue = false,
    String? message,
    Object? data,
  }) =>
      _wire.optionalBool(
        key,
        defaultValue: defaultValue,
        message: message,
        data: data,
      );

  /// Reads an optional list parameter [key]; returns `null` when absent or `null`.
  List<dynamic>? optionalList(
    String key, {
    String? message,
    Object? data,
  }) =>
      _wire.optionalList(
        key,
        message: message,
        data: data,
      );

  /// Reads a required list parameter [key].
  List<dynamic> requireList(
    String key, {
    String? message,
    Object? data,
  }) =>
      _wire.requireList(
        key,
        message: message,
        data: data,
      );

  /// Reads an optional list of strings for [key]; returns `null` when absent or `null`.
  List<String>? optionalStringList(
    String key, {
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  }) =>
      _wire.optionalStringList(
        key,
        trimItems: trimItems,
        allowEmptyItems: allowEmptyItems,
        message: message,
        data: data,
      );

  /// Reads a required list of strings for [key].
  List<String> requireStringList(
    String key, {
    bool allowEmpty = false,
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  }) =>
      _wire.requireStringList(
        key,
        allowEmpty: allowEmpty,
        trimItems: trimItems,
        allowEmptyItems: allowEmptyItems,
        message: message,
        data: data,
      );

  /// Reads a required non-empty card identifier from [primaryKey] or [fallbackKey].
  String requireCardId({
    String primaryKey = 'cardId',
    String fallbackKey = 'taskId',
  }) =>
      _wire.requirePrimaryOrFallbackString(
        primaryKey: primaryKey,
        fallbackKey: fallbackKey,
      );

  /// Reads an optional JSON object map for [key]; returns `null` when absent or `null`.
  Map<String, dynamic>? optionalMap(
    String key, {
    String? message,
    Object? data,
  }) =>
      _wire.optionalMap(
        key,
        message: message,
        data: data,
      );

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

  /// Reads a required enum value matched via [wireOf].
  T requireEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
    String? message,
    Object? data,
  }) =>
      _wire.requireEnum<T>(
        key,
        values,
        wireOf,
        caseSensitive: caseSensitive,
        message: message,
        data: data,
      );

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
  }) =>
      _wire.optionalEnum<T>(
        key,
        values,
        wireOf,
        defaultValue: defaultValue,
        caseSensitive: caseSensitive,
        emptyAsNull: emptyAsNull,
        message: message,
        data: data,
      );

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
        'id': AcpConfigOptionIds.model,
        'name': 'Model',
        'description': 'Active LLM provider/model for subsequent turns',
        'category': 'model',
        'type': 'select',
        'currentValue': current,
        'options': _modelOptions.map((o) => o.toJson()).toList(growable: false),
      },
      <String, dynamic>{
        'id': AcpConfigOptionIds.reasoningEffort,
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

/// Platform-aware canonical equality check for host file system paths.
bool acpPathsEqual(String a, String b) {
  final normA = p.normalize(p.absolute(a));
  final normB = p.normalize(p.absolute(b));
  return Platform.isWindows
      ? normA.toLowerCase() == normB.toLowerCase()
      : normA == normB;
}
