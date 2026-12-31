import 'dart:io';

/// Compiles a Dart entrypoint to a native executable while injecting
/// `-DFM_AGENT_OS_VERSION=<version>`.
///
/// Usage:
///   `dart run tool/build_exe.dart <entrypoint.dart> <output.exe>`
///
/// Version resolution order:
/// 1. `FM_AGENT_OS_VERSION` environment variable (leading `v` stripped).
/// 2. Jujutsu (`jj`):
///    - If `@` itself has a `v*` tag, uses that tag (leading `v` stripped).
///    - Otherwise uses `<latest-ancestor-v-tag>-dev.<short-commit-id>`, or
///      `0.0.0-dev.<short-commit-id>` if no `v*` tag is reachable.
/// 3. Fallback `'dev'` when `jj` is unavailable or fails.
Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: dart run tool/build_exe.dart <entrypoint.dart> <output.exe>',
    );
    exitCode = 64;
    return;
  }

  final entrypoint = args[0];
  final output = args[1];
  final version = await _resolveVersion();

  stdout.writeln(
    '[build_exe] Compiling $entrypoint -> $output (FM_AGENT_OS_VERSION=$version)',
  );

  final process = await Process.start(
    Platform.resolvedExecutable,
    <String>[
      'compile',
      'exe',
      '-DFM_AGENT_OS_VERSION=$version',
      entrypoint,
      '-o',
      output,
    ],
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await process.exitCode;
}

Future<String> _resolveVersion() async {
  final envVersion = Platform.environment['FM_AGENT_OS_VERSION']?.trim();
  if (envVersion != null && envVersion.isNotEmpty) {
    return _stripLeadingV(envVersion);
  }

  try {
    final headResult = await Process.run(
      'jj',
      const <String>[
        'log',
        '-r',
        '@',
        '--no-graph',
        '-T',
        'tags.map(|t| t.name()).join(" ") ++ "|" ++ commit_id.short(8) ++ "\\n"',
      ],
    );
    if (headResult.exitCode != 0) {
      return 'dev';
    }
    final headLine = headResult.stdout.toString().trim();
    final parts = headLine.split('|');
    if (parts.length != 2) {
      return 'dev';
    }
    final headTag = _pickVersionTag(parts[0]);
    if (headTag != null) {
      return headTag;
    }
    final shortCommit = parts[1].trim();
    if (shortCommit.isEmpty) {
      return 'dev';
    }

    final tagResult = await Process.run(
      'jj',
      const <String>[
        'log',
        '-r',
        'latest(ancestors(@) & tags())',
        '--no-graph',
        '-T',
        'tags.map(|t| t.name()).join(" ") ++ "\\n"',
      ],
    );
    final latestTag = tagResult.exitCode == 0
        ? _pickVersionTag(tagResult.stdout.toString())
        : null;
    final base = latestTag ?? '0.0.0';
    return '$base-dev.$shortCommit';
  } on ProcessException {
    return 'dev';
  }
}

String? _pickVersionTag(String rawTags) {
  for (final token in rawTags.split(RegExp(r'\s+'))) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('v') && trimmed.length > 1) {
      return trimmed.substring(1);
    }
  }
  return null;
}

String _stripLeadingV(String value) {
  if (value.startsWith('v') && value.length > 1) {
    return value.substring(1);
  }
  return value;
}
