import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

/// Public (non-hidden) command schema summary exposed to [EinvalHintSuggester] ([D-4103]).
final class PublicServiceCommandSummary {
  PublicServiceCommandSummary({
    required this.name,
    required Map<String, dynamic> inputSchema,
    Map<String, dynamic>? example,
  }) : inputSchema = Map<String, dynamic>.unmodifiable(inputSchema),
       example = example == null
           ? null
           : Map<String, dynamic>.unmodifiable(example);

  final String name;
  final Map<String, dynamic> inputSchema;
  final Map<String, dynamic>? example;
}

/// Public (non-hidden) service manifest summary exposed to [EinvalHintSuggester] ([D-4103]).
final class PublicServiceManifestSummary {
  PublicServiceManifestSummary({
    required this.serviceId,
    required Map<String, PublicServiceCommandSummary> commands,
  }) : commands = Map<String, PublicServiceCommandSummary>.unmodifiable(
         commands,
       );

  final String serviceId;
  final Map<String, PublicServiceCommandSummary> commands;
}

/// Read-only snapshot provider returning public (non-hidden) service manifests keyed by `serviceId` ([D-4103]).
typedef ServiceManifestSnapshotProvider =
    Map<String, PublicServiceManifestSummary> Function();

/// Helper for extracting read-only public manifest snapshots while stripping all `hidden` commands ([D-4103]).
final class ToolAssistManifestSnapshots {
  const ToolAssistManifestSnapshots._();

  /// Builds an immutable map of public services and non-hidden commands from [manifests].
  static Map<String, PublicServiceManifestSummary> fromManifests(
    Iterable<ServiceManifest> manifests,
  ) {
    final result = <String, PublicServiceManifestSummary>{};
    for (final manifest in manifests) {
      final publicCommands = <String, PublicServiceCommandSummary>{};
      for (final cmd in manifest.commands) {
        if (cmd.exposureTier == ServiceExposureTier.hidden) {
          continue;
        }
        publicCommands[cmd.name] = PublicServiceCommandSummary(
          name: cmd.name,
          inputSchema: cmd.inputSchema,
          example: cmd.example,
        );
      }
      if (publicCommands.isEmpty) {
        continue;
      }
      result[manifest.serviceId] = PublicServiceManifestSummary(
        serviceId: manifest.serviceId,
        commands: publicCommands,
      );
    }
    return Map<String, PublicServiceManifestSummary>.unmodifiable(result);
  }

  /// Builds an immutable snapshot map directly from a mounted [ServiceRegistry].
  static Map<String, PublicServiceManifestSummary> fromRegistry(
    ServiceRegistry registry,
  ) {
    return fromManifests(registry.sortedServices.map((s) => s.manifest));
  }
}

/// Suggestion produced by [EinvalHintSuggester] for `HookAfterEnrichError` ([D-4103]).
final class EinvalHintSuggestion {
  const EinvalHintSuggestion({
    required this.kind,
    required this.hint,
    required this.details,
  });

  final String kind;
  final String hint;
  final Map<String, dynamic> details;
}

/// Minimal probe context allowing static [SyscallCatalog.coreEntries] schema extraction
/// without importing `agent_drivers` ([D-4001], [D-4103]).
final class _CoreSchemaProbeContext implements SyscallSchemaBuildContext {
  const _CoreSchemaProbeContext();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw UnsupportedError('Probe context does not expose runtime fields.');
  }
}

/// Pillar 2: Pinpoint correction hint suggester for Stage 1 `EINVAL` and unknown
/// service/command calls ([D-4103]).
final class EinvalHintSuggester {
  EinvalHintSuggester({
    ServiceManifestSnapshotProvider? manifestSnapshotProvider,
    SecretRedactor? redactor,
  }) : _manifestSnapshotProvider = manifestSnapshotProvider,
       _redactor = redactor ?? SecretRedactor();

  static const int maxServiceDistance = 3;
  static const int maxCommandDistance = 4;
  static const int maxSuggestions = 3;

  static final Map<String, Map<String, dynamic>> _coreInputSchemas =
      _buildCoreInputSchemaMap();

  ServiceManifestSnapshotProvider? _manifestSnapshotProvider;
  final SecretRedactor _redactor;

  /// Updates the read-only public manifest snapshot provider.
  void setManifestSnapshotProvider(ServiceManifestSnapshotProvider? provider) {
    _manifestSnapshotProvider = provider;
  }

  /// Produces a pinpoint recovery hint for eligible `EINVAL` / unknown command errors,
  /// or returns `null` when no hint applies.
  ///
  /// Never intervenes on Stage 2/3/4 permission or approval errors (`EPERM`, `EACCES`, `ECANCELLED`).
  EinvalHintSuggestion? suggest(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) {
    if (result.ok || result.error == null) {
      return null;
    }
    final error = result.error!;
    if (error.code == SyscallErrorCode.eperm ||
        error.code == SyscallErrorCode.eacces ||
        error.code == SyscallErrorCode.ecancelled) {
      return null;
    }

    if (context.syscallName == kSysServiceCallName) {
      if (error.code != SyscallErrorCode.einval &&
          error.code != SyscallErrorCode.enoent) {
        return null;
      }
      return _suggestForServiceCall(context, error);
    }

    if (error.code != SyscallErrorCode.einval) {
      return null;
    }

    if (error.reason == 'UNKNOWN_SYSCALL') {
      return _suggestForUnknownSyscall(context.syscallName);
    }

    return _suggestForCoreSyscall(context.syscallName, context.args);
  }

  EinvalHintSuggestion? _suggestForServiceCall(
    SyscallHookContext context,
    SyscallError error,
  ) {
    final snapshots =
        _manifestSnapshotProvider?.call() ??
        const <String, PublicServiceManifestSummary>{};

    final rawService = context.serviceId ?? context.args['service'];
    final rawCommand = context.serviceCommand ?? context.args['command'];
    final serviceId = rawService is String ? rawService.trim() : '';
    final command = rawCommand is String ? rawCommand.trim() : '';

    if (serviceId.isEmpty) {
      const hint =
          'sys_service_call requires {"service": "<service_id>", "command": "<command>", "args": {...}}. '
          'Call sys_service_list to inspect available services.';
      return _buildSuggestion(
        kind: 'service_call_envelope_hint',
        hint: hint,
        extraDetails: const <String, dynamic>{},
      );
    }

    final serviceSummary = snapshots[serviceId];
    if (serviceSummary == null) {
      final candidates = _nearestCandidates(
        serviceId,
        snapshots.keys,
        maxDistance: maxServiceDistance,
      );
      final hint = candidates.isEmpty
          ? 'Unknown service "$serviceId". Call sys_service_list to inspect available services.'
          : 'Unknown service "$serviceId". Did you mean: ${candidates.join(', ')}? '
                'Call sys_service_list to inspect available services.';
      return _buildSuggestion(
        kind: 'unknown_service_hint',
        hint: hint,
        extraDetails: <String, dynamic>{
          'service': serviceId,
          if (candidates.isNotEmpty) 'candidates': candidates,
        },
      );
    }

    if (command.isEmpty || !serviceSummary.commands.containsKey(command)) {
      final candidates = command.isEmpty
          ? const <String>[]
          : _nearestCandidates(
              command,
              serviceSummary.commands.keys,
              maxDistance: maxCommandDistance,
            );
      final hint = candidates.isEmpty
          ? 'Unknown command "$command" for service "$serviceId". '
                'Call sys_service_describe(service: "$serviceId") to inspect valid commands.'
          : 'Unknown command "$command" for service "$serviceId". '
                'Did you mean: ${candidates.join(', ')}? '
                'Call sys_service_describe(service: "$serviceId") for full schemas.';
      return _buildSuggestion(
        kind: 'unknown_service_command_hint',
        hint: hint,
        extraDetails: <String, dynamic>{
          'service': serviceId,
          if (command.isNotEmpty) 'command': command,
          if (candidates.isNotEmpty) 'candidates': candidates,
        },
      );
    }

    if (error.code != SyscallErrorCode.einval) {
      return null;
    }

    final cmdSummary = serviceSummary.commands[command]!;
    final innerArgs = context.serviceInnerArgs ?? const <String, dynamic>{};
    final requiredSummary = _formatSchemaRequirements(
      cmdSummary.inputSchema,
      providedArgs: innerArgs,
    );
    final parts = <String>[
      'Invalid arguments for sys_service_call($serviceId.$command).',
      if (requiredSummary.isNotEmpty) requiredSummary,
    ];
    if (cmdSummary.example != null) {
      final exampleEnvelope = <String, dynamic>{
        'service': serviceId,
        'command': command,
        'args': cmdSummary.example,
      };
      parts.add('Example: ${jsonEncode(exampleEnvelope)}');
    }

    return _buildSuggestion(
      kind: 'service_command_einval_hint',
      hint: parts.join(' '),
      extraDetails: <String, dynamic>{
        'service': serviceId,
        'command': command,
        'required': _extractRequiredFields(cmdSummary.inputSchema),
      },
    );
  }

  EinvalHintSuggestion? _suggestForUnknownSyscall(String syscallName) {
    final coreNames = SyscallCatalog.coreEntries.map((e) => e.name);
    final candidates = _nearestCandidates(
      syscallName,
      coreNames,
      maxDistance: maxCommandDistance,
    );
    final hint = candidates.isEmpty
        ? 'Unknown syscall "$syscallName". Check available tool definitions or call sys_service_list for Ring 1 services.'
        : 'Unknown syscall "$syscallName". Did you mean: ${candidates.join(', ')}?';
    return _buildSuggestion(
      kind: 'unknown_syscall_hint',
      hint: hint,
      extraDetails: <String, dynamic>{
        'syscall': syscallName,
        if (candidates.isNotEmpty) 'candidates': candidates,
      },
    );
  }

  EinvalHintSuggestion? _suggestForCoreSyscall(
    String syscallName,
    Map<String, dynamic> providedArgs,
  ) {
    final schema = _coreInputSchemas[syscallName];
    if (schema == null) {
      return null;
    }
    final requirements = _formatSchemaRequirements(
      schema,
      providedArgs: providedArgs,
    );
    if (requirements.isEmpty) {
      return null;
    }
    final hint = 'Invalid arguments for $syscallName. $requirements';
    return _buildSuggestion(
      kind: 'core_syscall_einval_hint',
      hint: hint,
      extraDetails: <String, dynamic>{
        'syscall': syscallName,
        'required': _extractRequiredFields(schema),
      },
    );
  }

  EinvalHintSuggestion _buildSuggestion({
    required String kind,
    required String hint,
    required Map<String, dynamic> extraDetails,
  }) {
    final redactedHint = _redactor.redactString(hint);
    return EinvalHintSuggestion(
      kind: kind,
      hint: redactedHint,
      details: Map<String, dynamic>.unmodifiable(<String, dynamic>{
        'toolAssist': Map<String, dynamic>.unmodifiable(<String, dynamic>{
          'kind': kind,
          ...extraDetails,
        }),
      }),
    );
  }

  static List<String> _extractRequiredFields(Map<String, dynamic> schema) {
    final raw = schema['required'];
    if (raw is! List) {
      return const <String>[];
    }
    return raw.whereType<String>().toList(growable: false);
  }

  static String _formatSchemaRequirements(
    Map<String, dynamic> schema, {
    required Map<String, dynamic> providedArgs,
  }) {
    final requiredFields = _extractRequiredFields(schema);
    final rawProps = schema['properties'];
    final props = rawProps is Map ? rawProps : const <Object?, Object?>{};

    final missing = <String>[];
    final requiredTyped = <String>[];
    for (final field in requiredFields) {
      final typeLabel = _describePropertyType(props[field]);
      requiredTyped.add('$field ($typeLabel)');
      if (!providedArgs.containsKey(field) || providedArgs[field] == null) {
        missing.add('$field ($typeLabel)');
      }
    }

    final parts = <String>[];
    if (missing.isNotEmpty) {
      parts.add('Missing required: ${missing.join(', ')}.');
    }
    if (requiredTyped.isNotEmpty) {
      parts.add('Required fields: ${requiredTyped.join(', ')}.');
    } else if (props.isNotEmpty) {
      final available = props.keys
          .whereType<String>()
          .take(6)
          .map((k) => '$k (${_describePropertyType(props[k])})')
          .join(', ');
      if (available.isNotEmpty) {
        parts.add('Expected fields: $available.');
      }
    }
    return parts.join(' ');
  }

  static String _describePropertyType(Object? propSchema) {
    if (propSchema is Map) {
      final type = propSchema['type'];
      if (type is String && type.isNotEmpty) {
        return type;
      }
      if (type is List) {
        final types = type.whereType<String>().toList(growable: false);
        if (types.isNotEmpty) {
          return types.join('|');
        }
      }
    }
    return 'any';
  }

  static List<String> _nearestCandidates(
    String query,
    Iterable<String> pool, {
    required int maxDistance,
  }) {
    final scored = <({String value, int distance})>[];
    final lowerQuery = query.toLowerCase();
    for (final candidate in pool) {
      final dist = levenshteinDistance(lowerQuery, candidate.toLowerCase());
      if (dist <= maxDistance) {
        scored.add((value: candidate, distance: dist));
      }
    }
    scored.sort((a, b) {
      final cmp = a.distance.compareTo(b.distance);
      return cmp != 0 ? cmp : a.value.compareTo(b.value);
    });
    return scored
        .take(maxSuggestions)
        .map((entry) => entry.value)
        .toList(growable: false);
  }

  /// Standard iterative Levenshtein edit distance between [a] and [b].
  static int levenshteinDistance(String a, String b) {
    if (a == b) {
      return 0;
    }
    if (a.isEmpty) {
      return b.length;
    }
    if (b.isEmpty) {
      return a.length;
    }
    final prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final aChar = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = aChar == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      for (var j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }

  static Map<String, Map<String, dynamic>> _buildCoreInputSchemaMap() {
    const probe = _CoreSchemaProbeContext();
    final map = <String, Map<String, dynamic>>{};
    for (final entry in SyscallCatalog.coreEntries) {
      final builder = entry.schemaBuilder;
      if (builder == null) {
        continue;
      }
      try {
        final schema = builder(probe);
        if (schema != null) {
          map[entry.name] = schema.parametersJsonSchema;
        }
      } catch (_) {
        // Ignore entries whose schemaBuilder requires runtime-only fields (e.g. sys_exec).
      }
    }
    // Static fallback for sys_exec whose schemaBuilder inspects ctx.execPolicy.
    map.putIfAbsent(
      'sys_exec',
      () => const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'command': <String, dynamic>{'type': 'string'},
          'args': <String, dynamic>{'type': 'array'},
          'cwd': <String, dynamic>{'type': 'string'},
          'timeoutMs': <String, dynamic>{'type': 'integer'},
        },
        'required': <String>['command'],
      },
    );
    return Map<String, Map<String, dynamic>>.unmodifiable(map);
  }
}
