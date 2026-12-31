import 'package:args/args.dart';

/// Built-in Ring 1 service startup profiles supported by the 1-exe build ([D-2308], [D-2512], [D-2713], [D-2814], [D-3015], [D-4002]).
enum ServiceProfile {
  full(
    'full',
    <String>{
      'auto_approval',
      'conference',
      'decision',
      'growth',
      'kanban',
      'mcp_hub',
      'observer',
      'shared_board',
      'tool_assist',
      'verification',
    },
  ),
  coding(
    'coding',
    <String>{
      'auto_approval',
      'decision',
      'kanban',
      'mcp_hub',
      'observer',
      'shared_board',
      'tool_assist',
      'verification',
    },
  ),
  core('core', <String>{});

  const ServiceProfile(this.wireValue, this.defaultServiceIds);

  final String wireValue;
  final Set<String> defaultServiceIds;

  /// Parses a CLI `--profile` wire value or throws [FormatException].
  static ServiceProfile parse(String raw) {
    final trimmed = raw.trim();
    for (final profile in values) {
      if (profile.wireValue == trimmed) {
        return profile;
      }
    }
    final allowed = values.map((p) => p.wireValue).join(', ');
    throw FormatException(
      'Unknown --profile "$raw". Expected one of: $allowed.',
    );
  }
}

/// All known built-in Ring 1 service IDs supported by this 1-exe build ([D-2308], [D-2512], [D-2713], [D-2814], [D-3015], [D-4002]).
const Set<String> kKnownBuiltinServiceIds = <String>{
  'auto_approval',
  'conference',
  'decision',
  'growth',
  'kanban',
  'mcp_hub',
  'observer',
  'shared_board',
  'tool_assist',
  'verification',
};

/// Result of resolving `--profile`, `--enable-service`, `--disable-service`,
/// and `--no-kanban` from raw CLI arguments ([D-2308]).
final class ResolvedServiceProfile {
  const ResolvedServiceProfile({
    required this.profile,
    required this.enabledServiceIds,
  });

  final ServiceProfile profile;

  /// Deterministic ascending-sorted list of enabled built-in service IDs.
  final List<String> enabledServiceIds;

  /// Unmodifiable set view of [enabledServiceIds].
  Set<String> get enabledServiceIdSet =>
      Set<String>.unmodifiable(enabledServiceIds);
}

/// Shared CLI parser/resolver for multi-service startup profiles ([D-2308]).
///
/// Exported from `package:agent_acp/agent_acp.dart` so both
/// `bin/agent_os_daemon.dart` and `lib/src/cli/context_inspect_subcommand.dart`
/// share identical parsing, last-write-wins ordering, and validation behavior.
final class ServiceProfileResolver {
  const ServiceProfileResolver._();

  /// Registers `--profile`, `--enable-service`, `--disable-service`, and
  /// `--no-kanban` on [parser].
  static void addProfileFlags(ArgParser parser) {
    parser
      ..addOption(
        'profile',
        defaultsTo: ServiceProfile.full.wireValue,
        help:
            'Built-in Ring 1 service profile: full (all 10) | coding (auto_approval+decision+kanban+mcp_hub+observer+shared_board+tool_assist+verification, no growth/conference) | core (none).',
      )
      ..addMultiOption(
        'enable-service',
        splitCommas: false,
        help:
            'Enable a built-in Ring 1 service ID (${kKnownBuiltinServiceIds.join(', ')}); repeatable, last-write-wins.',
      )
      ..addMultiOption(
        'disable-service',
        splitCommas: false,
        help:
            'Disable a built-in Ring 1 service ID (${kKnownBuiltinServiceIds.join(', ')}); repeatable, last-write-wins.',
      )
      ..addFlag(
        'no-kanban',
        negatable: false,
        help: 'Compatibility alias for --disable-service kanban.',
      );
  }

  /// Resolves the effective [ServiceProfile] and enabled service IDs from
  /// [rawArgs], guaranteeing strict left-to-right last-write-wins semantics
  /// across `--enable-service`, `--disable-service`, and `--no-kanban`.
  ///
  /// Throws [FormatException] on unknown `--profile`, unknown or empty service
  /// IDs, or missing option values (callers should exit with code `64`).
  static ResolvedServiceProfile resolveFromArgs(List<String> rawArgs) {
    final allowedServices = (kKnownBuiltinServiceIds.toList()..sort()).join(', ');

    var profile = ServiceProfile.full;
    final operations = <({String flag, String? value})>[];

    for (var i = 0; i < rawArgs.length; i++) {
      final arg = rawArgs[i];
      if (arg == '--') {
        break;
      }

      if (arg == '--profile') {
        if (i + 1 >= rawArgs.length) {
          throw const FormatException('Missing value for --profile.');
        }
        profile = ServiceProfile.parse(rawArgs[++i]);
        continue;
      }
      if (arg.startsWith('--profile=')) {
        profile = ServiceProfile.parse(arg.substring('--profile='.length));
        continue;
      }

      if (arg == '--enable-service') {
        if (i + 1 >= rawArgs.length) {
          throw const FormatException('Missing value for --enable-service.');
        }
        operations.add((flag: '--enable-service', value: rawArgs[++i]));
        continue;
      }
      if (arg.startsWith('--enable-service=')) {
        operations.add((
          flag: '--enable-service',
          value: arg.substring('--enable-service='.length),
        ));
        continue;
      }

      if (arg == '--disable-service') {
        if (i + 1 >= rawArgs.length) {
          throw const FormatException('Missing value for --disable-service.');
        }
        operations.add((flag: '--disable-service', value: rawArgs[++i]));
        continue;
      }
      if (arg.startsWith('--disable-service=')) {
        operations.add((
          flag: '--disable-service',
          value: arg.substring('--disable-service='.length),
        ));
        continue;
      }

      if (arg == '--no-kanban') {
        operations.add((flag: '--no-kanban', value: null));
      }
    }

    final enabledIds = Set<String>.from(profile.defaultServiceIds);
    for (final op in operations) {
      if (op.flag == '--no-kanban') {
        enabledIds.remove('kanban');
        continue;
      }
      final rawId = op.value ?? '';
      final id = rawId.trim();
      if (id.isEmpty || !kKnownBuiltinServiceIds.contains(id)) {
        throw FormatException(
          'Unknown ${op.flag} "$rawId". Expected one of: $allowedServices.',
        );
      }
      if (op.flag == '--enable-service') {
        enabledIds.add(id);
      } else {
        enabledIds.remove(id);
      }
    }

    final sortedIds = enabledIds.toList(growable: false)..sort();
    return ResolvedServiceProfile(
      profile: profile,
      enabledServiceIds: sortedIds,
    );
  }
}
