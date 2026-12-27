import 'dart:io';

import 'package:path/path.dart' as p;

/// Launch specification for the child `agent_os_daemon` process ([D-021], [D-322], [D-915], [D-1211], [D-1317]).
class SharedDaemonLaunchSpec {
  const SharedDaemonLaunchSpec({
    required this.executable,
    required this.arguments,
  });

  final String executable;
  final List<String> arguments;
}

/// Pure-Wire daemon executable resolver shared across CLI and workbench clients
/// ([D-915] §1.2, [D-1211], [D-1317], [D-2001]).
///
/// Strictly imports ONLY `dart:io` and `package:path/path.dart` (ZERO engine imports, `E3-1`, `E3-4`).
final class SharedDaemonLauncher {
  const SharedDaemonLauncher._();

  static const int _maxAncestorDepth = 6;

  /// Resolves the daemon executable following [D-915] §1.2 and [D-1317]:
  /// 1. Explicit `--daemon` path (fails closed when missing).
  /// 2. Dart VM (`dart` / `dart.exe`): `devScript` (6-level upward search) -> `buildExe` (6-level upward search) -> `siblingExe`.
  /// 3. Standalone AOT `.exe`: `siblingExe` -> `buildExe` (6-level upward search).
  static SharedDaemonLaunchSpec? resolve({
    String? explicitDaemonPath,
    String? botHome,
    String? defaultModel,
    String? model,
    String? reasoningEffort,
    String? ollamaUrl,
    List<String> providerUrls = const <String>[],
    int? maxSteps,
    int? maxSyscalls,
    List<String> skillsDirs = const <String>[],
    int? maxContextTokens,
    List<String> mcpServerArgs = const <String>[],
    List<String> extraDaemonArgs = const <String>[],
    String? resolvedExecutableOverride,
    String? currentDirectoryOverride,
    Uri? scriptUriOverride,
  }) {
    final extraArgs = <String>[
      if (botHome != null && botHome.trim().isNotEmpty) ...<String>[
        '--bot-home',
        botHome.trim(),
      ],
      if (defaultModel != null && defaultModel.trim().isNotEmpty) ...<String>[
        '--default-model',
        defaultModel.trim(),
      ],
      if (model != null && model.trim().isNotEmpty) ...<String>[
        '--model',
        model.trim(),
      ],
      if (reasoningEffort != null && reasoningEffort.trim().isNotEmpty)
        ...<String>[
          '--reasoning-effort',
          reasoningEffort.trim(),
        ],
      if (ollamaUrl != null && ollamaUrl.trim().isNotEmpty) ...<String>[
        '--ollama-url',
        ollamaUrl.trim(),
      ],
      for (final spec in providerUrls)
        if (spec.trim().isNotEmpty) ...<String>['--provider-url', spec.trim()],
      if (maxSteps != null) ...<String>['--max-steps', '$maxSteps'],
      if (maxSyscalls != null) ...<String>['--max-syscalls', '$maxSyscalls'],
      for (final dir in skillsDirs)
        if (dir.trim().isNotEmpty) ...<String>['--skills-dir', dir.trim()],
      if (maxContextTokens != null) ...<String>[
        '--max-context-tokens',
        '$maxContextTokens',
      ],
      for (final spec in mcpServerArgs)
        if (spec.trim().isNotEmpty) ...<String>['--mcp-server', spec.trim()],
      for (final arg in extraDaemonArgs)
        if (arg.trim().isNotEmpty) arg.trim(),
    ];

    // Step 1: Explicit --daemon path (strictly fail-closed when missing).
    if (explicitDaemonPath != null && explicitDaemonPath.trim().isNotEmpty) {
      final resolved = p.normalize(p.absolute(explicitDaemonPath.trim()));
      if (!File(resolved).existsSync()) {
        return null;
      }
      return SharedDaemonLaunchSpec(executable: resolved, arguments: extraArgs);
    }

    // Step 2: Runtime branch — Dart VM (`dart run` / `dart test`) vs standalone AOT `.exe`.
    final resolvedExe = resolvedExecutableOverride ?? Platform.resolvedExecutable;
    final exeBase = p.basenameWithoutExtension(resolvedExe).toLowerCase();
    final isDartVm = exeBase == 'dart';
    final currentDir = currentDirectoryOverride ?? Directory.current.path;
    final searchScriptUri = scriptUriOverride ??
        (currentDirectoryOverride == null ? Platform.script : null);

    final siblingExe = p.join(
      p.dirname(resolvedExe),
      'agent_os_daemon.exe',
    );
    final buildExe = _findBuildDaemonExe(
      currentDir: currentDir,
      scriptUri: searchScriptUri,
    );

    if (isDartVm) {
      final devScript = _findDevDaemonScript(
        currentDir: currentDir,
        scriptUri: searchScriptUri,
      );
      if (devScript != null && File(devScript).existsSync()) {
        return SharedDaemonLaunchSpec(
          executable: resolvedExe,
          arguments: <String>['run', devScript, ...extraArgs],
        );
      }
      if (buildExe != null && File(buildExe).existsSync()) {
        return SharedDaemonLaunchSpec(executable: buildExe, arguments: extraArgs);
      }
      if (File(siblingExe).existsSync()) {
        return SharedDaemonLaunchSpec(
          executable: siblingExe,
          arguments: extraArgs,
        );
      }
      return null;
    }

    // Standalone AOT `.exe` runtime: sibling `.exe` takes precedence (works with SDK excluded).
    if (File(siblingExe).existsSync()) {
      return SharedDaemonLaunchSpec(
        executable: siblingExe,
        arguments: extraArgs,
      );
    }
    if (buildExe != null && File(buildExe).existsSync()) {
      return SharedDaemonLaunchSpec(executable: buildExe, arguments: extraArgs);
    }

    return null;
  }

  static String? _searchUpwardsFromOrigins({
    required String currentDir,
    Uri? scriptUri,
    required String? Function(Directory dir) matcher,
  }) {
    String? searchUpwards(String startDir) {
      var dir = Directory(p.normalize(p.absolute(startDir)));
      for (var i = 0; i < _maxAncestorDepth; i++) {
        final match = matcher(dir);
        if (match != null) {
          return p.normalize(match);
        }
        final parent = dir.parent;
        if (parent.path == dir.path) {
          break;
        }
        dir = parent;
      }
      return null;
    }

    final fromCwd = searchUpwards(currentDir);
    if (fromCwd != null) {
      return fromCwd;
    }
    if (scriptUri != null && scriptUri.scheme == 'file') {
      try {
        final scriptDir = p.dirname(scriptUri.toFilePath());
        return searchUpwards(scriptDir);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static String? _findDevDaemonScript({
    required String currentDir,
    Uri? scriptUri,
  }) {
    return _searchUpwardsFromOrigins(
      currentDir: currentDir,
      scriptUri: scriptUri,
      matcher: (dir) {
        final workspaceCandidate = p.join(
          dir.path,
          'packages',
          'agent_acp',
          'bin',
          'agent_os_daemon.dart',
        );
        if (File(workspaceCandidate).existsSync()) {
          return workspaceCandidate;
        }
        final pkgCandidate = p.join(dir.path, 'bin', 'agent_os_daemon.dart');
        if (File(pkgCandidate).existsSync() &&
            File(p.join(dir.path, 'pubspec.yaml')).existsSync()) {
          return pkgCandidate;
        }
        return null;
      },
    );
  }

  static String? _findBuildDaemonExe({
    required String currentDir,
    Uri? scriptUri,
  }) {
    return _searchUpwardsFromOrigins(
      currentDir: currentDir,
      scriptUri: scriptUri,
      matcher: (dir) {
        final candidate = p.join(dir.path, 'build', 'agent_os_daemon.exe');
        if (File(candidate).existsSync()) {
          return candidate;
        }
        return null;
      },
    );
  }
}
