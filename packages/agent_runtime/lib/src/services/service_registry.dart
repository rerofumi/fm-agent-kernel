import 'dart:convert';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../kernel_bootstrap.dart';
import '../session/session_lifecycle_policy.dart';
import '../syscalls/syscall_catalog.dart';
import 'service_manifest.dart';
import 'system_service.dart';

/// Structured error thrown when [ServiceRegistry] rejects an invalid or conflicting
/// [ServiceManifest] during startup validation ([D-2208]).
final class ServiceRegistrationError extends StateError {
  ServiceRegistrationError({
    required this.reason,
    required String message,
  }) : super('[$reason] $message');

  final String reason;
}

/// Resolved command metadata used by [ToolCallNormalizer], `LeadingPassStreamGate`,
/// and `AcpEventMapper` ([D-2210], [D-2211], [D-2215]).
final class RegisteredServiceCommand {
  const RegisteredServiceCommand({
    required this.serviceId,
    required this.manifest,
    required this.spec,
  });

  final String serviceId;
  final ServiceManifest manifest;
  final ServiceCommandSpec spec;
}

/// Multi-service coordinator owning 0..N Ring 1 [SystemService]s, performing startup
/// Fail-Fast validation, deterministic `serviceId`-sorted synthesis, Ring 0
/// [ServiceCommandResolver] lookup, and reverse-order disposal ([REQ-02], [D-2208], [D-2209]).
final class ServiceRegistry implements ServiceCommandResolver {
  ServiceRegistry(
    Iterable<SystemService> services, {
    Set<String> reservedCoreRpcMethods = const <String>{},
    Set<String> reservedCoreRpcNotifications = const <String>{},
    ServiceCommandBindingContext Function()? bindingContextProvider,
  })  : _mountOrderServices = List<SystemService>.unmodifiable(services),
        _bindingContextProvider = bindingContextProvider {
    final coreNames = <String>{
      for (final entry in SyscallCatalog.coreEntries) entry.name,
    };

    final manifestServices = <SystemService>[];
    final seenServiceIds = <String>{};
    final seenToolNames = <String>{...coreNames};
    final seenRpcMethods = <String>{...reservedCoreRpcMethods};
    final seenRpcNotifications = <String>{...reservedCoreRpcNotifications};
    final seenSessionPrefixes = <({String owner, String prefix})>[
      for (final reserved in _reservedSessionKeyPrefixes)
        (owner: 'core', prefix: reserved),
    ];
    final seenWorkspacePrefixes = <({String owner, String prefix})>[
      for (final reserved in _reservedWorkspacePrefixes)
        (owner: 'core', prefix: reserved),
    ];

    final commandsByService = <String, Map<String, ServiceCommandSpec>>{};
    final directToolIndex = <String, RegisteredServiceCommand>{};
    final legacyAliasIndex = <String, RegisteredServiceCommand>{};
    final manifestsById = <String, ServiceManifest>{};

    for (final service in _mountOrderServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;

      // 1. serviceId & required metadata format
      if (!kServiceIdPattern.hasMatch(sid) || sid == 'sys') {
        throw ArgumentError.value(
          sid,
          'manifest.serviceId',
          '[INVALID_SERVICE_MANIFEST] Service ID must match ^[a-z][a-z0-9_]{1,31}\$ and must not be "sys".',
        );
      }
      if (manifest.version.trim().isEmpty ||
          manifest.description.trim().isEmpty ||
          manifest.whenToUse.trim().isEmpty) {
        throw ArgumentError(
          '[INVALID_SERVICE_MANIFEST] Service "$sid" requires non-empty version, description, and whenToUse.',
        );
      }

      // 3a. Duplicate serviceId
      if (!seenServiceIds.add(sid)) {
        throw ServiceRegistrationError(
          reason: 'DUPLICATE_SERVICE_OR_COMMAND',
          message: 'Duplicate serviceId "$sid".',
        );
      }

      final cmdMap = <String, ServiceCommandSpec>{};
      for (final cmd in manifest.commands) {
        // 3b. Command name format & uniqueness within service
        if (!kServiceCommandPattern.hasMatch(cmd.name)) {
          throw ServiceRegistrationError(
            reason: 'DUPLICATE_SERVICE_OR_COMMAND',
            message:
                'Invalid command name "${cmd.name}" in service "$sid".',
          );
        }
        if (cmdMap.containsKey(cmd.name)) {
          throw ServiceRegistrationError(
            reason: 'DUPLICATE_SERVICE_OR_COMMAND',
            message:
                'Duplicate command "${cmd.name}" in service "$sid".',
          );
        }

        // 2. effect == read mutation/right conflict
        if (cmd.effect == ServiceCommandEffect.read) {
          if (cmd.opensPassGateOnMutation ||
              cmd.requiredRight == CapRight.writeCow ||
              cmd.requiredRight == CapRight.vcsTx) {
            throw ArgumentError(
              '[READ_COMMAND_MUTATION_CONFLICT] Read command "$sid.${cmd.name}" '
              'cannot set opensPassGateOnMutation=true or require writeCow/vcsTx.',
            );
          }
        }

        // 4. Schema & example completeness / JSON round-trip for non-hidden commands
        if (cmd.exposureTier == ServiceExposureTier.hidden) {
          if (cmd.legacyAliases.isNotEmpty) {
            throw ArgumentError(
              '[INVALID_COMMAND_SCHEMA_OR_EXAMPLE] Hidden command "$sid.${cmd.name}" '
              'must not declare legacyAliases.',
            );
          }
        } else {
          if (cmd.description.trim().isEmpty) {
            throw ArgumentError(
              '[INVALID_COMMAND_SCHEMA_OR_EXAMPLE] Non-hidden command "$sid.${cmd.name}" '
              'must have a non-empty description.',
            );
          }
          if (cmd.inputSchema['type'] != 'object') {
            throw ArgumentError(
              '[INVALID_COMMAND_SCHEMA_OR_EXAMPLE] Non-hidden command "$sid.${cmd.name}" '
              'must declare inputSchema with type="object".',
            );
          }
          if (cmd.example == null) {
            throw ArgumentError(
              '[INVALID_COMMAND_SCHEMA_OR_EXAMPLE] Non-hidden command "$sid.${cmd.name}" '
              'must declare a non-null example map.',
            );
          }
          _assertJsonRoundTrippable(
            cmd.inputSchema,
            label: '$sid.${cmd.name}.inputSchema',
          );
          _assertJsonRoundTrippable(
            cmd.example!,
            label: '$sid.${cmd.name}.example',
          );
        }

        cmdMap[cmd.name] = cmd;
        final registered = RegisteredServiceCommand(
          serviceId: sid,
          manifest: manifest,
          spec: cmd,
        );

        // 5. Tool name / legacyAlias / core 48 collision
        final directName = cmd.directToolNameFor(sid);
        if (directName != null) {
          if (!seenToolNames.add(directName)) {
            throw ServiceRegistrationError(
              reason: 'TOOL_NAME_COLLISION',
              message:
                  'Direct tool name "$directName" for "$sid.${cmd.name}" collides with an existing tool or core syscall.',
            );
          }
          directToolIndex[directName] = registered;
        }
        for (final alias in cmd.legacyAliases) {
          if (!seenToolNames.add(alias)) {
            throw ServiceRegistrationError(
              reason: 'TOOL_NAME_COLLISION',
              message:
                  'Legacy alias "$alias" for "$sid.${cmd.name}" collides with an existing tool or core syscall.',
            );
          }
          legacyAliasIndex[alias] = registered;
        }
      }

      // 6. RPC method / notification collisions
      for (final method in manifest.rpcMethods) {
        if (!seenRpcMethods.add(method)) {
          throw ServiceRegistrationError(
            reason: 'RPC_METHOD_COLLISION',
            message:
                'RPC method "$method" declared by "$sid" collides with a core or existing service method.',
          );
        }
      }
      for (final notif in manifest.rpcNotifications) {
        if (!seenRpcNotifications.add(notif)) {
          throw ServiceRegistrationError(
            reason: 'RPC_METHOD_COLLISION',
            message:
                'RPC notification "$notif" declared by "$sid" collides with a core or existing service notification.',
          );
        }
      }

      // 7. Owned prefix collisions (bidirectional prefix overlap)
      for (final prefix in manifest.ownedSessionKeyPrefixes) {
        if (prefix.isEmpty) {
          throw ArgumentError(
            '[INVALID_SERVICE_MANIFEST] Service "$sid" has an empty ownedSessionKeyPrefixes entry.',
          );
        }
        for (final existing in seenSessionPrefixes) {
          if (prefix.startsWith(existing.prefix) ||
              existing.prefix.startsWith(prefix)) {
            throw ServiceRegistrationError(
              reason: 'OWNED_PREFIX_COLLISION',
              message:
                  'Session prefix "$prefix" in "$sid" overlaps "${existing.prefix}" (${existing.owner}).',
            );
          }
        }
        seenSessionPrefixes.add((owner: sid, prefix: prefix));
      }
      for (final prefix in manifest.ownedWorkspacePrefixes) {
        if (prefix.isEmpty) {
          throw ArgumentError(
            '[INVALID_SERVICE_MANIFEST] Service "$sid" has an empty ownedWorkspacePrefixes entry.',
          );
        }
        for (final existing in seenWorkspacePrefixes) {
          if (prefix.startsWith(existing.prefix) ||
              existing.prefix.startsWith(prefix)) {
            throw ServiceRegistrationError(
              reason: 'OWNED_PREFIX_COLLISION',
              message:
                  'Workspace prefix "$prefix" in "$sid" overlaps "${existing.prefix}" (${existing.owner}).',
            );
          }
        }
        seenWorkspacePrefixes.add((owner: sid, prefix: prefix));
      }

      manifestServices.add(service);
      manifestsById[sid] = manifest;
      commandsByService[sid] = Map<String, ServiceCommandSpec>.unmodifiable(
        cmdMap,
      );
    }

    manifestServices.sort(
      (a, b) => a.manifest.serviceId.compareTo(b.manifest.serviceId),
    );
    _sortedManifestServices =
        List<SystemService>.unmodifiable(manifestServices);
    _manifestsById = Map<String, ServiceManifest>.unmodifiable(manifestsById);
    _commandsByService = Map<String, Map<String, ServiceCommandSpec>>.unmodifiable(
      commandsByService,
    );
    _directToolIndex =
        Map<String, RegisteredServiceCommand>.unmodifiable(directToolIndex);
    _legacyAliasIndex =
        Map<String, RegisteredServiceCommand>.unmodifiable(legacyAliasIndex);
  }

  static const Set<String> _reservedSessionKeyPrefixes = <String>{
    'chat:direct:',
    'chat:main',
    'consult:',
    'default',
  };
  static const Set<String> _reservedWorkspacePrefixes = <String>{
    'default',
  };

  final List<SystemService> _mountOrderServices;
  final ServiceCommandBindingContext Function()? _bindingContextProvider;
  late final List<SystemService> _sortedManifestServices;
  late final Map<String, ServiceManifest> _manifestsById;
  late final Map<String, Map<String, ServiceCommandSpec>> _commandsByService;
  late final Map<String, RegisteredServiceCommand> _directToolIndex;
  late final Map<String, RegisteredServiceCommand> _legacyAliasIndex;

  /// All registered services in mount order.
  List<SystemService> get mountOrderServices => _mountOrderServices;

  /// All registered services sorted deterministically ascending by `serviceId`.
  List<SystemService> get sortedServices => _sortedManifestServices;

  /// Returns `true` if no manifest-backed services are mounted.
  bool get isEmpty => _sortedManifestServices.isEmpty;

  /// Returns the [ServiceManifest] for [serviceId], or `null` if unmounted.
  ServiceManifest? manifestFor(String serviceId) => _manifestsById[serviceId];

  /// Looks up a registered command by its canonical `direct` tool name (`<serviceId>_<name>`).
  RegisteredServiceCommand? lookupByDirectToolName(String toolName) =>
      _directToolIndex[toolName];

  /// Looks up a registered command by a declared `legacyAliases` name.
  RegisteredServiceCommand? lookupByLegacyAlias(String aliasName) =>
      _legacyAliasIndex[aliasName];

  /// Looks up a registered command by `(serviceId, command)` pair (including `hidden`).
  RegisteredServiceCommand? lookupCommand(String serviceId, String command) {
    final manifest = _manifestsById[serviceId];
    final spec = _commandsByService[serviceId]?[command];
    if (manifest == null || spec == null) {
      return null;
    }
    return RegisteredServiceCommand(
      serviceId: serviceId,
      manifest: manifest,
      spec: spec,
    );
  }

  /// Creates a session-bound [ServiceCommandResolver] adapter that supplies the
  /// concrete [ServiceCommandBindingContext] lazily at execution time ([D-2212]).
  ServiceCommandResolver bindSession(
    ServiceCommandBindingContext Function() bindingContextProvider,
  ) {
    return _BoundServiceCommandResolver(
      registry: this,
      bindingContextProvider: bindingContextProvider,
    );
  }

  /// Evaluates whether [spec] of [serviceId] is executable by [callerPcb]
  /// (exposure policy + CSpace `'svc:$serviceId'` scoped `requiredRight`).
  bool isCommandExecutableForPcb({
    required String serviceId,
    required ServiceCommandSpec spec,
    required ProcessControlBlock callerPcb,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    bool allowHidden = false,
    bool checkCapability = true,
  }) {
    if (!allowHidden && spec.exposureTier == ServiceExposureTier.hidden) {
      return false;
    }
    final exp = spec.exposurePolicy;
    if (isConsultSession && !exp.allowedInConsultSession) {
      return false;
    }
    if (isGroupChatSession && !exp.allowedInGroupChat) {
      return false;
    }
    if (callerPcb.ring == ProtectionRing.ring2 && !exp.allowedInRing2) {
      return false;
    }
    if (callerPcb.ring == ProtectionRing.ring3) {
      if (!exp.allowedInRing3) {
        return false;
      }
      if (callerPcb.profile == ProcessProfileId.webResearcher &&
          !exp.allowedInWebResearcher) {
        return false;
      }
    }
    if (checkCapability &&
        !callerPcb.cspace.allowsScopedRight(
          spec.requiredRight,
          requiredScope: 'svc:$serviceId',
        )) {
      return false;
    }
    return true;
  }

  /// Evaluates whether [spec] is visible in schema compilation context [ctx].
  bool isCommandVisibleInSchemaContext(
    ServiceCommandSpec spec,
    SyscallSchemaBuildContext ctx,
  ) {
    if (spec.exposureTier == ServiceExposureTier.hidden) {
      return false;
    }
    final exp = spec.exposurePolicy;
    if (ctx.phase == SessionRunPhase.bootstrap) {
      if (!exp.allowedInBootstrapPhase) {
        return false;
      }
      if (exp.customSchemaPredicate != null &&
          !exp.customSchemaPredicate!(ctx)) {
        return false;
      }
      return true;
    }
    if (ctx.phase == SessionRunPhase.retrospective ||
        ctx.phase == SessionRunPhase.memoryConsolidate) {
      return false;
    }
    if (exp.bootstrapPhaseOnly) {
      return false;
    }
    if (exp.customSchemaPredicate != null && !exp.customSchemaPredicate!(ctx)) {
      return false;
    }
    if (ctx.effectiveStage < exp.minStage) {
      return false;
    }
    if (exp.requiresBotModeTaskPhase &&
        !(ctx.roots.isBotMode &&
            ctx.phase == SessionRunPhase.task &&
            !ctx.isConsultSession)) {
      return false;
    }
    if (ctx.isConsultSession && !exp.allowedInConsultSession) {
      return false;
    }
    if (ctx.isGroupChatSession && !exp.allowedInGroupChat) {
      return false;
    }
    return true;
  }

  @override
  List<ServiceSummaryRecord> listVisibleServices(ProcessControlBlock callerPcb) {
    final result = <ServiceSummaryRecord>[];
    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;
      var visibleCount = 0;
      for (final cmd in manifest.commands) {
        if (isCommandExecutableForPcb(
          serviceId: sid,
          spec: cmd,
          callerPcb: callerPcb,
        )) {
          visibleCount += 1;
        }
      }
      if (visibleCount > 0) {
        result.add(
          ServiceSummaryRecord(
            id: sid,
            version: manifest.version,
            description: manifest.description,
            whenToUse: manifest.whenToUse,
            visibleCommandCount: visibleCount,
          ),
        );
      }
    }
    return List<ServiceSummaryRecord>.unmodifiable(result);
  }

  @override
  ServiceDescriptionRecord? describeVisibleService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  }) {
    final manifest = _manifestsById[serviceId];
    if (manifest == null) {
      return null;
    }
    if (command != null) {
      final spec = _commandsByService[serviceId]?[command];
      if (spec == null ||
          !isCommandExecutableForPcb(
            serviceId: serviceId,
            spec: spec,
            callerPcb: callerPcb,
          )) {
        return null;
      }
      return ServiceDescriptionRecord.singleCommand(
        id: manifest.serviceId,
        version: manifest.version,
        commandDetail: ServiceCommandDetailRecord(
          name: spec.name,
          description: spec.description,
          effect: spec.effect.name,
          exposureTier: spec.exposureTier.name,
          inputSchema: spec.inputSchema,
          example: spec.example ?? const <String, dynamic>{},
        ),
      );
    }

    final overviews = <ServiceCommandOverviewRecord>[];
    for (final cmd in manifest.commands) {
      if (isCommandExecutableForPcb(
        serviceId: serviceId,
        spec: cmd,
        callerPcb: callerPcb,
      )) {
        overviews.add(
          ServiceCommandOverviewRecord(
            name: cmd.name,
            description: cmd.description,
            effect: cmd.effect.name,
            exposureTier: cmd.exposureTier.name,
          ),
        );
      }
    }
    if (overviews.isEmpty) {
      return null;
    }
    overviews.sort((a, b) => a.name.compareTo(b.name));
    return ServiceDescriptionRecord.serviceOverview(
      id: manifest.serviceId,
      version: manifest.version,
      description: manifest.description,
      whenToUse: manifest.whenToUse,
      commands: List<ServiceCommandOverviewRecord>.unmodifiable(overviews),
    );
  }

  @override
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  }) {
    return _resolveCommandWithBinding(
      serviceId: serviceId,
      command: command,
      callerPcb: callerPcb,
      bindingContextProvider: _bindingContextProvider,
    );
  }

  ResolvedServiceCommand? _resolveCommandWithBinding({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
    required ServiceCommandBindingContext Function()? bindingContextProvider,
  }) {
    final spec = _commandsByService[serviceId]?[command];
    if (spec == null) {
      return null;
    }
    final bindingCtx = bindingContextProvider?.call();
    // Check exposure policy (ring/session) here; Stage 2 CSpace capability check
    // ('svc:$serviceId' + requiredRight) is enforced mechanically by Ring 0 so
    // unauthorized callers get EPERM: CAPABILITY_DENIED rather than ENOENT ([D-2203], [D-2702]).
    if (!isCommandExecutableForPcb(
      serviceId: serviceId,
      spec: spec,
      callerPcb: callerPcb,
      isConsultSession: bindingCtx?.bootstrap.isConsultSession ?? false,
      isGroupChatSession: bindingCtx?.bootstrap.isGroupChatSession ?? false,
      checkCapability: false,
    )) {
      return null;
    }

    return ResolvedServiceCommand(
      serviceId: serviceId,
      command: command,
      requiredRight: spec.requiredRight,
      kind: spec.displayKind,
      applyIoCap: spec.applyIoCap,
      cappedTextFields: spec.cappedTextFields,
      validateArgs: spec.validateArgs,
      normalizeArgs: spec.normalizeArgs,
      checkPreconditions: spec.checkPreconditions == null
          ? null
          : (pcb, innerArgs) async {
              final ctx = bindingContextProvider?.call();
              if (ctx == null) {
                return const SyscallError(
                  code: SyscallErrorCode.eio,
                  reason: 'SERVICE_BINDING_MISSING',
                  message: 'Service binding context is not initialized.',
                  recoverable: false,
                );
              }
              return spec.checkPreconditions!(ctx, pcb, innerArgs);
            },
      evaluatePolicy: spec.evaluatePolicy == null
          ? null
          : (pcb, innerArgs) async {
              final ctx = bindingContextProvider?.call();
              if (ctx == null) {
                return RingDecision.deny;
              }
              return spec.evaluatePolicy!(ctx, pcb, innerArgs);
            },
      approvalPreviewBuilder: spec.approvalPreviewBuilder,
      approvalSignatureBuilder: spec.approvalSignatureBuilder,
      resultSummaryBuilder: spec.resultSummaryBuilder,
      handler: (execContext) async {
        final ctx = bindingContextProvider?.call();
        if (ctx == null) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'SERVICE_BINDING_MISSING',
              message: 'Service binding context is not initialized.',
              recoverable: false,
            ),
          );
        }
        return spec.handler(ctx, execContext);
      },
    );
  }

  /// Projects all visible `direct` commands as `<serviceId>_<name>` [SyscallToolSchema]s,
  /// sorted lexicographically by tool name ([D-2209]). Never emits `legacyAliases`.
  List<SyscallToolSchema> buildDirectToolSchemas({
    required SyscallSchemaBuildContext schemaContext,
    CapabilityTable? cspace,
  }) {
    final schemas = <SyscallToolSchema>[];
    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;
      for (final cmd in manifest.commands) {
        if (cmd.exposureTier != ServiceExposureTier.direct) {
          continue;
        }
        if (!isCommandVisibleInSchemaContext(cmd, schemaContext)) {
          continue;
        }
        if (cspace != null &&
            !cspace.allowsScopedRight(
              cmd.requiredRight,
              requiredScope: 'svc:$sid',
            )) {
          continue;
        }
        schemas.add(
          SyscallToolSchema(
            name: '${sid}_${cmd.name}',
            description: cmd.description,
            parametersJsonSchema: cmd.inputSchema,
          ),
        );
      }
    }
    schemas.sort((a, b) => a.name.compareTo(b.name));
    return List<SyscallToolSchema>.unmodifiable(schemas);
  }

  /// Builds the 1-line `[Available System Services]` index appended to Segment 0
  /// in `serviceId` ascending order. Returns `''` if zero services have >= 1 visible
  /// non-`hidden` command ([D-2209]).
  String buildServiceIndexBlock({
    required SyscallSchemaBuildContext schemaContext,
    CapabilityTable? cspace,
  }) {
    final lines = <String>[];
    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;
      var hasVisible = false;
      for (final cmd in manifest.commands) {
        if (!isCommandVisibleInSchemaContext(cmd, schemaContext)) {
          continue;
        }
        if (cspace != null &&
            !cspace.allowsScopedRight(
              cmd.requiredRight,
              requiredScope: 'svc:$sid',
            )) {
          continue;
        }
        hasVisible = true;
        break;
      }
      if (hasVisible) {
        lines.add(
          '- $sid: ${manifest.description} When to use: ${manifest.whenToUse}',
        );
      }
    }
    if (lines.isEmpty) {
      return '';
    }
    return '[Available System Services]\n${lines.join('\n')}';
  }

  /// Synthesizes Bot Home read-only VFS subpaths in deterministic `serviceId` ascending order ([D-2208]).
  List<String> synthesizeBotHomeReadOnlySubpaths() {
    final seen = <String>{};
    final result = <String>[];
    for (final service in _sortedManifestServices) {
      for (final subpath in service.manifest.botHomeReadOnlySubpaths) {
        final normalized = _normalizeBotHomeSubpath(subpath);
        if (seen.add(normalized)) {
          result.add(normalized);
        }
      }
    }
    return List<String>.unmodifiable(result);
  }

  /// Synthesizes Bot Home writable VFS exception subpaths in deterministic `serviceId` ascending order ([D-2208]).
  List<String> synthesizeBotHomeWritableExceptions() {
    final seen = <String>{};
    final result = <String>[];
    for (final service in _sortedManifestServices) {
      for (final subpath in service.manifest.botHomeWritableExceptions) {
        final normalized = _normalizeBotHomeSubpath(subpath);
        if (seen.add(normalized)) {
          result.add(normalized);
        }
      }
    }
    return List<String>.unmodifiable(result);
  }

  static String _normalizeBotHomeSubpath(String raw) {
    final trimmed = raw.trim().replaceAll(r'\', '/');
    if (trimmed.startsWith('/workspace')) {
      return trimmed;
    }
    var rel = trimmed;
    while (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    return rel.isEmpty ? '/workspace' : '/workspace/$rel';
  }

  /// Evaluates all mounted services for [sessionKey] and throws [StateError]
  /// (`SESSION_POLICY_CONFLICT`) if 2+ services claim the same session ([D-2212]).
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) {
    SessionLifecyclePolicy? matched;
    String? matchedOwner;
    for (final service in _sortedManifestServices) {
      final policy = service.resolveSessionPolicy(sessionKey, roots);
      if (policy != null) {
        if (matched != null) {
          throw StateError(
            'SESSION_POLICY_CONFLICT: Both "$matchedOwner" and "${service.serviceId}" '
            'returned a SessionLifecyclePolicy for "${sessionKey.contextId}".',
          );
        }
        matched = policy;
        matchedOwner = service.serviceId;
      }
    }
    return matched;
  }

  /// Returns `true` if [jjWorkspaceName] matches any service's `ownedWorkspacePrefixes`
  /// with `usesServiceMaxStepsForOwnedWorkspaces == true` ([D-2212]).
  bool usesAutonomousMaxStepsForWorkspace(String? jjWorkspaceName) {
    final ws = jjWorkspaceName?.trim();
    if (ws == null || ws.isEmpty || ws == 'default') {
      return false;
    }
    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      if (!manifest.usesServiceMaxStepsForOwnedWorkspaces) {
        continue;
      }
      for (final prefix in manifest.ownedWorkspacePrefixes) {
        if (ws.startsWith(prefix)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Idempotently applies per-service session contributions onto [base] using
  /// `base.appliedServiceIds` (zero marker heuristics; [D-2212], [D-2908]).
  KernelBootstrapConfig applyContributionsToConfig(
    KernelBootstrapConfig base,
    ServiceSessionCompilationContext ctx,
  ) {
    final nextApplied = <String>{...base.appliedServiceIds};
    final nextCapabilities = <CapabilityEntry>[...base.extraServiceCapabilities];
    final nextReadOnly = <String>[...base.extraBotHomeReadOnlySubpaths];
    final nextWritable = <String>[...base.extraBotHomeWritableExceptionSubpaths];
    final nextStage3Bullets = <String>[...base.extraStage3ToolBullets];
    final nextGroupChatHints = <String>[...base.extraGroupChatActionHints];
    final nextServiceSyscallHooks = <SyscallHook>[...base.serviceSyscallHooks];
    final nextServiceTxHooks = <TxHook>[...base.serviceTxHooks];
    final nextServiceLlmHooks = <LlmHook>[...base.serviceLlmHooks];
    var nextPostWorkerHint = base.customPostWorkerHint;
    var nextCustomSync = base.customWorkingCopySyncForPcb;
    var suppressDefaultTeamEventForwarding = false;

    for (final service in _sortedManifestServices) {
      final sid = service.manifest.serviceId;
      if (!nextApplied.add(sid)) {
        continue;
      }
      final contribution = service.contributeToSession(ctx);
      nextCapabilities.addAll(contribution.extraServiceCapabilities);
      nextReadOnly.addAll(
        contribution.extraBotHomeReadOnlySubpaths.isNotEmpty
            ? contribution.extraBotHomeReadOnlySubpaths
            : service.manifest.botHomeReadOnlySubpaths.map(_normalizeBotHomeSubpath),
      );
      nextWritable.addAll(
        contribution.extraBotHomeWritableExceptionSubpaths.isNotEmpty
            ? contribution.extraBotHomeWritableExceptionSubpaths
            : service.manifest.botHomeWritableExceptions.map(_normalizeBotHomeSubpath),
      );
      nextStage3Bullets.addAll(contribution.extraStage3ToolBullets);
      nextGroupChatHints.addAll(contribution.extraGroupChatActionHints);
      for (final hook in contribution.extraSyscallHooks) {
        nextServiceSyscallHooks.add(
          ServiceAttributedSyscallHook(
            serviceId: sid,
            delegate: unwrapAttributedSyscallHook(hook),
          ),
        );
      }
      for (final txHook in contribution.extraTxHooks) {
        nextServiceTxHooks.add(
          ServiceAttributedTxHook(
            serviceId: sid,
            delegate: unwrapAttributedTxHook(txHook),
          ),
        );
      }
      for (final llmHook in contribution.extraLlmHooks) {
        nextServiceLlmHooks.add(
          ServiceAttributedLlmHook(
            serviceId: sid,
            delegate: unwrapAttributedLlmHook(llmHook),
          ),
        );
      }
      if (nextPostWorkerHint == null &&
          contribution.customPostWorkerHint != null) {
        nextPostWorkerHint = contribution.customPostWorkerHint;
      }
      if (nextCustomSync == null &&
          contribution.customWorkingCopySyncForPcb != null) {
        nextCustomSync = contribution.customWorkingCopySyncForPcb;
      }
      if (contribution.suppressDefaultTeamEventForwarding) {
        suppressDefaultTeamEventForwarding = true;
      }
    }

    return base.copyWith(
      serviceRegistry: this,
      appliedServiceIds: Set<String>.unmodifiable(nextApplied),
      extraServiceCapabilities: nextCapabilities,
      extraBotHomeReadOnlySubpaths: nextReadOnly,
      extraBotHomeWritableExceptionSubpaths: nextWritable,
      extraStage3ToolBullets: nextStage3Bullets,
      customPostWorkerHint: nextPostWorkerHint,
      extraGroupChatActionHints: nextGroupChatHints,
      customWorkingCopySyncForPcb: nextCustomSync,
      serviceSyscallHooks:
          List<SyscallHook>.unmodifiable(nextServiceSyscallHooks),
      serviceTxHooks: List<TxHook>.unmodifiable(nextServiceTxHooks),
      serviceLlmHooks: List<LlmHook>.unmodifiable(nextServiceLlmHooks),
      onTeamEvent: suppressDefaultTeamEventForwarding ? null : base.onTeamEvent,
      clearOnTeamEvent: suppressDefaultTeamEventForwarding,
    );
  }

  /// Derives monotonically attenuated Ring 3 child service capabilities from
  /// [parent] using each service manifest's `exposurePolicy` and Ring 0
  /// [CapabilityTable.deriveForChild] (zero service-ID hardcoding; [D-3010]).
  List<CapabilityEntry> deriveAttenuatedChildServiceCapabilities({
    required ProcessControlBlock parent,
    required ProcessProfileId profile,
  }) {
    final entries = <CapabilityEntry>[];
    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;
      final rights = <CapRight>{};
      for (final cmd in manifest.commands) {
        if (cmd.exposureTier == ServiceExposureTier.hidden) {
          continue;
        }
        final exp = cmd.exposurePolicy;
        if (!exp.allowedInRing3) {
          continue;
        }
        if (profile == ProcessProfileId.webResearcher &&
            !exp.allowedInWebResearcher) {
          continue;
        }
        if (CapabilityTable.stage2ForbiddenChildRights
            .contains(cmd.requiredRight)) {
          continue;
        }
        if (!parent.cspace.allowsScopedRight(
          cmd.requiredRight,
          requiredScope: 'svc:$sid',
        )) {
          continue;
        }
        rights.add(cmd.requiredRight);
      }
      if (rights.isEmpty) {
        continue;
      }
      final derivedRes = parent.cspace.deriveForChild(
        requestedRights: rights,
        childHandle: CapHandle('cap_child_svc_$sid'),
        resourceScope: 'svc:$sid',
        enforceStage2ReadOnlyChildLock: true,
      );
      if (derivedRes.ok) {
        entries.addAll(derivedRes.value!.entries);
      }
    }
    return List<CapabilityEntry>.unmodifiable(entries);
  }

  /// Applies strictly read-only (`CapRight.read`) service capabilities onto an
  /// isolated consult/conference child [KernelBootstrapConfig] without granting
  /// hooks or writable VFS exceptions (zero service-ID hardcoding; [D-3010]).
  KernelBootstrapConfig applyReadOnlyIsolatedSessionContributions(
    KernelBootstrapConfig base,
    ServiceSessionCompilationContext ctx,
  ) {
    if (!ctx.isConsultSession) {
      return base;
    }
    if (ctx.runPhaseOverride != null &&
        ctx.runPhaseOverride != SessionRunPhase.task) {
      return base;
    }
    final nextApplied = <String>{...base.appliedServiceIds};
    final readOnlyCaps = <CapabilityEntry>[...base.extraServiceCapabilities];
    var addedAny = false;

    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;
      if (nextApplied.contains(sid)) {
        continue;
      }
      var hasConsultReadCommand = false;
      for (final cmd in manifest.commands) {
        if (cmd.exposureTier == ServiceExposureTier.hidden) {
          continue;
        }
        if (cmd.effect != ServiceCommandEffect.read ||
            cmd.requiredRight != CapRight.read) {
          continue;
        }
        final exp = cmd.exposurePolicy;
        if (!exp.allowedInConsultSession) {
          continue;
        }
        if (ctx.isGroupChatSession && !exp.allowedInGroupChat) {
          continue;
        }
        hasConsultReadCommand = true;
        break;
      }
      if (!hasConsultReadCommand) {
        continue;
      }

      final contribution = service.contributeToSession(ctx);
      final expectedScope = 'svc:$sid';
      final hasReadCap = contribution.extraServiceCapabilities.any(
        (cap) =>
            cap.resourceScope == expectedScope && cap.allows(CapRight.read),
      );
      if (!hasReadCap) {
        continue;
      }
      final attenuated = CapabilityEntry(
        handle: CapHandle('cap_svc_${sid}_ro'),
        resourceScope: expectedScope,
        rights: const <CapRight>{CapRight.read},
      );
      readOnlyCaps.add(attenuated);
      base.leadCspace?.grant(attenuated);
      nextApplied.add(sid);
      addedAny = true;
    }

    if (!addedAny) {
      return base;
    }
    return base.copyWith(
      serviceRegistry: this,
      appliedServiceIds: Set<String>.unmodifiable(nextApplied),
      extraServiceCapabilities: List<CapabilityEntry>.unmodifiable(readOnlyCaps),
    );
  }

  /// Builds the `mountedServices` diagnostic array in deterministic `serviceId` ascending order
  /// matching `context inspect` and `_fm_agent_os/status` schema ([D-2217], [D-2310], [D-3011]).
  List<Map<String, dynamic>> buildMountedServicesReport({
    CapabilityTable? cspace,
    SyscallSchemaBuildContext? schemaContext,
    List<SyscallToolSchema> leadToolSchemas = const <SyscallToolSchema>[],
    TokenEstimator tokenEstimator = const TokenEstimator(),
    List<String> extraGroupChatActionHints = const <String>[],
  }) {
    final result = <Map<String, dynamic>>[];
    for (final service in _sortedManifestServices) {
      final manifest = service.manifest;
      final sid = manifest.serviceId;
      var directCount = 0;
      var discoverableCount = 0;
      var hiddenCount = 0;
      final directTools = <String>[];
      final discoverableCommands = <String>[];
      for (final cmd in manifest.commands) {
        switch (cmd.exposureTier) {
          case ServiceExposureTier.direct:
            directCount += 1;
            directTools.add('${sid}_${cmd.name}');
          case ServiceExposureTier.discoverable:
            discoverableCount += 1;
            discoverableCommands.add(cmd.name);
          case ServiceExposureTier.hidden:
            hiddenCount += 1;
        }
      }
      directTools.sort();
      discoverableCommands.sort();

      final directToolSet = directTools.toSet();
      var estimatedToolSchemaTokens = 0;
      if (directToolSet.isNotEmpty && leadToolSchemas.isNotEmpty) {
        for (final tool in leadToolSchemas) {
          if (directToolSet.contains(tool.name)) {
            estimatedToolSchemaTokens +=
                tokenEstimator.estimateTextTokens(jsonEncode(tool.toJson())) +
                TokenEstimator.toolSchemaOverheadTokens;
          }
        }
      }
      var hasVisibleIndexCommand = false;
      if (cspace == null && schemaContext == null) {
        hasVisibleIndexCommand = discoverableCount > 0;
      } else {
        for (final cmd in manifest.commands) {
          if (cmd.exposureTier == ServiceExposureTier.hidden) {
            continue;
          }
          if (schemaContext != null &&
              !isCommandVisibleInSchemaContext(cmd, schemaContext)) {
            continue;
          }
          if (cspace != null &&
              !cspace.allowsScopedRight(
                cmd.requiredRight,
                requiredScope: 'svc:$sid',
              )) {
            continue;
          }
          hasVisibleIndexCommand = true;
          break;
        }
      }
      final estimatedServiceIndexTokens = hasVisibleIndexCommand
          ? tokenEstimator.estimateTextTokens(
              '- $sid: ${manifest.description} When to use: ${manifest.whenToUse}',
            )
          : 0;
      final estimatedSegment0Tokens =
          estimatedToolSchemaTokens + estimatedServiceIndexTokens;

      final entry = <String, dynamic>{
        'id': sid,
        'version': manifest.version,
        'description': manifest.description,
        'whenToUse': manifest.whenToUse,
        'commandCounts': <String, int>{
          'direct': directCount,
          'discoverable': discoverableCount,
          'hidden': hiddenCount,
        },
        'directTools': directTools,
        'discoverableCommands': discoverableCommands,
        'estimatedToolSchemaTokens': estimatedToolSchemaTokens,
        'estimatedServiceIndexTokens': estimatedServiceIndexTokens,
        'estimatedSegment0Tokens': estimatedSegment0Tokens,
      };
      if (cspace != null) {
        final requiredScope = 'svc:$sid';
        final grantedScopes = <String>{};
        final grantedRights = <String>{};
        for (final cap in cspace.entries) {
          if (cap.resourceScope == requiredScope) {
            grantedScopes.add(cap.resourceScope);
            for (final right in cap.rights) {
              grantedRights.add(right.name);
            }
          }
        }
        entry['grantedScopes'] = grantedScopes.toList(growable: false)..sort();
        entry['grantedRights'] = grantedRights.toList(growable: false)..sort();
      }
      result.add(entry);
    }
    return List<Map<String, dynamic>>.unmodifiable(result);
  }

  /// Mounts all registered services in registration order.
  void mountAll(SystemServiceHost host) {
    for (final service in _mountOrderServices) {
      service.onMount(host);
    }
  }

  /// Disposes all registered services in strict reverse mount order, isolating
  /// exceptions so every remaining service completes cleanup before rethrowing ([D-2208]).
  Future<void> disposeAll() async {
    final errors = <Object>[];
    for (var i = _mountOrderServices.length - 1; i >= 0; i--) {
      try {
        await _mountOrderServices[i].dispose();
      } catch (err) {
        errors.add(err);
      }
    }
    if (errors.isNotEmpty) {
      throw StateError(
        'ServiceRegistry.disposeAll encountered ${errors.length} error(s): '
        '${errors.join('; ')}',
      );
    }
  }

  static void _assertJsonRoundTrippable(
    Map<String, dynamic> value, {
    required String label,
  }) {
    try {
      final encoded = jsonEncode(value);
      final decoded = jsonDecode(encoded);
      if (decoded is! Map || jsonEncode(decoded) != encoded) {
        throw ArgumentError(
          '[INVALID_COMMAND_SCHEMA_OR_EXAMPLE] "$label" did not round-trip identically via JSON.',
        );
      }
    } on ArgumentError {
      rethrow;
    } catch (err) {
      throw ArgumentError(
        '[INVALID_COMMAND_SCHEMA_OR_EXAMPLE] "$label" is not JSON-serializable: $err',
      );
    }
  }
}

final class _BoundServiceCommandResolver implements ServiceCommandResolver {
  const _BoundServiceCommandResolver({
    required this.registry,
    required this.bindingContextProvider,
  });

  final ServiceRegistry registry;
  final ServiceCommandBindingContext Function() bindingContextProvider;

  @override
  List<ServiceSummaryRecord> listVisibleServices(
    ProcessControlBlock callerPcb,
  ) =>
      registry.listVisibleServices(callerPcb);

  @override
  ServiceDescriptionRecord? describeVisibleService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  }) =>
      registry.describeVisibleService(
        serviceId: serviceId,
        command: command,
        callerPcb: callerPcb,
      );

  @override
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  }) =>
      registry._resolveCommandWithBinding(
        serviceId: serviceId,
        command: command,
        callerPcb: callerPcb,
        bindingContextProvider: bindingContextProvider,
      );
}
