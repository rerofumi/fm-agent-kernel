import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Single declarative command step inside a verification suite ([D-4301]).
final class VerificationStepSpec {
  VerificationStepSpec({
    required this.name,
    required this.executable,
    List<String> args = const <String>[],
    this.workingDir = '.',
    this.timeoutMs = defaultStepTimeoutMs,
  }) : args = List<String>.unmodifiable(args);

  static const int minTimeoutMs = 100;
  static const int maxTimeoutMs = 600000;
  static const int defaultStepTimeoutMs = 60000;

  final String name;
  final String executable;
  final List<String> args;

  /// Relative working directory within the isolated workspace (e.g. `'.'` or `'packages/foo'`).
  final String workingDir;

  /// Per-step timeout in milliseconds (`100..600000`).
  final int timeoutMs;

  /// Converts [workingDir] to the virtual `/workspace` path expected by `Win32JobExecDriver`.
  String toVirtualWorkingDir() {
    final trimmed = workingDir.trim();
    if (trimmed.isEmpty || trimmed == '.') {
      return VfsNamespace.virtualRoot;
    }
    final segments = trimmed
        .replaceAll('\\', '/')
        .split('/')
        .where((s) => s.isNotEmpty && s != '.')
        .toList(growable: false);
    if (segments.isEmpty) {
      return VfsNamespace.virtualRoot;
    }
    return '${VfsNamespace.virtualRoot}/${segments.join('/')}';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'executable': executable,
        'args': args,
        'workingDir': workingDir,
        'timeoutMs': timeoutMs,
      };
}

/// Named verification suite composed of sequential [VerificationStepSpec] entries ([D-4301]).
final class VerificationSuiteSpec {
  VerificationSuiteSpec({
    required this.name,
    required List<VerificationStepSpec> steps,
    this.timeoutMs = defaultSuiteTimeoutMs,
  }) : steps = List<VerificationStepSpec>.unmodifiable(steps);

  static const int defaultSuiteTimeoutMs = 180000;

  final String name;
  final List<VerificationStepSpec> steps;

  /// Overall suite timeout budget in milliseconds (`100..600000`).
  final int timeoutMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'timeoutMs': timeoutMs,
        'steps': steps.map((s) => s.toJson()).toList(growable: false),
      };
}

/// Parsed `.agent_os/services/verification/suites.json` configuration ([D-4301]).
final class VerificationSuitesConfig {
  VerificationSuitesConfig({
    required this.version,
    required Map<String, VerificationSuiteSpec> suites,
    required this.configPath,
    required this.mainRepoRoot,
  }) : suites = Map<String, VerificationSuiteSpec>.unmodifiable(suites);

  static const int supportedVersion = 1;
  static const int maxSuites = 16;
  static final RegExp validSuiteNamePattern =
      RegExp(r'^[a-z][a-z0-9_-]{0,31}$');

  final int version;
  final Map<String, VerificationSuiteSpec> suites;
  final String configPath;
  final String mainRepoRoot;

  List<String> get availableSuites {
    final names = suites.keys.toList(growable: false)..sort();
    return names;
  }

  VerificationSuiteSpec? suiteByName(String name) => suites[name];
}

/// Result of attempting to load `.agent_os/services/verification/suites.json` ([D-4301]).
final class VerificationConfigLoadResult {
  const VerificationConfigLoadResult._({
    required this.configured,
    required this.configPath,
    required this.mainRepoRoot,
    this.config,
    this.error,
  });

  const VerificationConfigLoadResult.notConfigured({
    required String configPath,
    required String mainRepoRoot,
  }) : this._(
          configured: false,
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
        );

  VerificationConfigLoadResult.loaded(VerificationSuitesConfig config)
      : this._(
          configured: true,
          configPath: config.configPath,
          mainRepoRoot: config.mainRepoRoot,
          config: config,
        );

  const VerificationConfigLoadResult.invalid({
    required String configPath,
    required String mainRepoRoot,
    required SyscallError error,
  }) : this._(
          configured: true,
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
          error: error,
        );

  /// Whether `suites.json` exists on disk.
  final bool configured;
  final String configPath;
  final String mainRepoRoot;
  final VerificationSuitesConfig? config;
  final SyscallError? error;

  /// True when `suites.json` exists and parsed without validation errors.
  bool get ok => configured && config != null && error == null;
}

/// Loader and strict Fail-Closed validator for `.agent_os/services/verification/suites.json` ([D-4301]).
final class VerificationSuitesConfigLoader {
  const VerificationSuitesConfigLoader._();

  static const Set<String> _allowedTopKeys = <String>{'version', 'suites'};
  static const Set<String> _allowedSuiteKeys = <String>{'timeoutMs', 'steps'};
  static const Set<String> _allowedStepKeys = <String>{
    'name',
    'executable',
    'args',
    'workingDir',
    'timeoutMs',
  };

  static final RegExp _shellMetaPattern = RegExp(r'[;&|`$><\r\n\x00]');
  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:');

  /// Resolves `<mainRepoRoot>/.agent_os/services/verification/suites.json` from [workspaceCwd].
  static ({String mainRepoRoot, String configPath}) resolveConfigLocation(
    String workspaceCwd,
  ) {
    final mainRepoRoot = HostPathUtils.inferMainRepositoryRoot(workspaceCwd);
    final configPath = p.normalize(
      p.join(
        mainRepoRoot,
        '.agent_os',
        'services',
        'verification',
        'suites.json',
      ),
    );
    return (mainRepoRoot: mainRepoRoot, configPath: configPath);
  }

  /// Loads and validates `suites.json` for [workspaceCwd].
  ///
  /// - Missing file -> [VerificationConfigLoadResult.notConfigured] (0-execution skip).
  /// - Malformed JSON or schema violation -> [VerificationConfigLoadResult.invalid] (`EINVAL`).
  static VerificationConfigLoadResult loadForWorkspace(String workspaceCwd) {
    final trimmedCwd = workspaceCwd.trim();
    if (trimmedCwd.isEmpty) {
      return const VerificationConfigLoadResult.notConfigured(
        configPath: '',
        mainRepoRoot: '',
      );
    }
    final loc = resolveConfigLocation(trimmedCwd);
    final file = File(loc.configPath);
    if (!file.existsSync()) {
      return VerificationConfigLoadResult.notConfigured(
        configPath: loc.configPath,
        mainRepoRoot: loc.mainRepoRoot,
      );
    }

    final String rawText;
    try {
      rawText = file.readAsStringSync();
    } on FileSystemException catch (e) {
      return VerificationConfigLoadResult.invalid(
        configPath: loc.configPath,
        mainRepoRoot: loc.mainRepoRoot,
        error: _invalidConfigError(
          'Failed to read verification suites config: ${e.message}',
        ),
      );
    }

    return parseJsonString(
      rawText,
      configPath: loc.configPath,
      mainRepoRoot: loc.mainRepoRoot,
    );
  }

  /// Parses and validates a raw JSON string as [VerificationSuitesConfig].
  static VerificationConfigLoadResult parseJsonString(
    String rawJson, {
    required String configPath,
    required String mainRepoRoot,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      return VerificationConfigLoadResult.invalid(
        configPath: configPath,
        mainRepoRoot: mainRepoRoot,
        error: _invalidConfigError(
          'Invalid JSON in suites.json: ${e.message}',
        ),
      );
    }

    if (decoded is! Map) {
      return VerificationConfigLoadResult.invalid(
        configPath: configPath,
        mainRepoRoot: mainRepoRoot,
        error: _invalidConfigError('suites.json root must be a JSON object.'),
      );
    }

    final root = <String, dynamic>{};
    for (final entry in decoded.entries) {
      if (entry.key is! String) {
        return VerificationConfigLoadResult.invalid(
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
          error: _invalidConfigError('suites.json keys must be strings.'),
        );
      }
      final key = entry.key as String;
      if (!_allowedTopKeys.contains(key)) {
        return VerificationConfigLoadResult.invalid(
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
          error: _invalidConfigError('Unknown top-level key "$key" in suites.json.'),
        );
      }
      root[key] = entry.value;
    }

    final version = root['version'];
    if (version is! int || version != VerificationSuitesConfig.supportedVersion) {
      return VerificationConfigLoadResult.invalid(
        configPath: configPath,
        mainRepoRoot: mainRepoRoot,
        error: _invalidConfigError(
          'suites.json "version" must be integer ${VerificationSuitesConfig.supportedVersion}.',
        ),
      );
    }

    final rawSuites = root['suites'];
    if (rawSuites is! Map) {
      return VerificationConfigLoadResult.invalid(
        configPath: configPath,
        mainRepoRoot: mainRepoRoot,
        error: _invalidConfigError('suites.json "suites" must be a JSON object.'),
      );
    }

    if (rawSuites.length > VerificationSuitesConfig.maxSuites) {
      return VerificationConfigLoadResult.invalid(
        configPath: configPath,
        mainRepoRoot: mainRepoRoot,
        error: _invalidConfigError(
          'suites.json defines ${rawSuites.length} suites, exceeding maximum ${VerificationSuitesConfig.maxSuites}.',
        ),
      );
    }

    final suites = <String, VerificationSuiteSpec>{};
    for (final entry in rawSuites.entries) {
      if (entry.key is! String) {
        return VerificationConfigLoadResult.invalid(
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
          error: _invalidConfigError('Suite names must be strings.'),
        );
      }
      final suiteName = entry.key as String;
      if (!VerificationSuitesConfig.validSuiteNamePattern.hasMatch(suiteName)) {
        return VerificationConfigLoadResult.invalid(
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
          error: _invalidConfigError(
            'Invalid suite name "$suiteName": must match ${VerificationSuitesConfig.validSuiteNamePattern.pattern}.',
          ),
        );
      }

      final parsedSuite = _parseSuite(suiteName, entry.value);
      if (!parsedSuite.ok) {
        return VerificationConfigLoadResult.invalid(
          configPath: configPath,
          mainRepoRoot: mainRepoRoot,
          error: parsedSuite.error!,
        );
      }
      suites[suiteName] = parsedSuite.value!;
    }

    return VerificationConfigLoadResult.loaded(
      VerificationSuitesConfig(
        version: version,
        suites: suites,
        configPath: configPath,
        mainRepoRoot: mainRepoRoot,
      ),
    );
  }

  static SyscallResult<VerificationSuiteSpec> _parseSuite(
    String suiteName,
    Object? rawSuite,
  ) {
    if (rawSuite is! Map) {
      return SyscallResult<VerificationSuiteSpec>.failure(
        _invalidConfigError('Suite "$suiteName" must be a JSON object.'),
      );
    }

    for (final key in rawSuite.keys) {
      if (key is! String || !_allowedSuiteKeys.contains(key)) {
        return SyscallResult<VerificationSuiteSpec>.failure(
          _invalidConfigError(
            'Unknown key "$key" in suite "$suiteName".',
          ),
        );
      }
    }

    var suiteTimeoutMs = VerificationSuiteSpec.defaultSuiteTimeoutMs;
    if (rawSuite.containsKey('timeoutMs')) {
      final rawTimeout = rawSuite['timeoutMs'];
      if (rawTimeout is! int ||
          rawTimeout < VerificationStepSpec.minTimeoutMs ||
          rawTimeout > VerificationStepSpec.maxTimeoutMs) {
        return SyscallResult<VerificationSuiteSpec>.failure(
          _invalidConfigError(
            'Suite "$suiteName" timeoutMs must be an integer in ${VerificationStepSpec.minTimeoutMs}..${VerificationStepSpec.maxTimeoutMs}.',
          ),
        );
      }
      suiteTimeoutMs = rawTimeout;
    }

    final rawSteps = rawSuite['steps'];
    if (rawSteps is! List || rawSteps.isEmpty) {
      return SyscallResult<VerificationSuiteSpec>.failure(
        _invalidConfigError(
          'Suite "$suiteName" must declare a non-empty "steps" array.',
        ),
      );
    }

    final steps = <VerificationStepSpec>[];
    for (var i = 0; i < rawSteps.length; i++) {
      final parsedStep = _parseStep(
        suiteName: suiteName,
        stepIndex: i,
        rawStep: rawSteps[i],
        suiteTimeoutMs: suiteTimeoutMs,
      );
      if (!parsedStep.ok) {
        return SyscallResult<VerificationSuiteSpec>.failure(parsedStep.error!);
      }
      steps.add(parsedStep.value!);
    }

    return SyscallResult<VerificationSuiteSpec>.success(
      VerificationSuiteSpec(
        name: suiteName,
        steps: steps,
        timeoutMs: suiteTimeoutMs,
      ),
    );
  }

  static SyscallResult<VerificationStepSpec> _parseStep({
    required String suiteName,
    required int stepIndex,
    required Object? rawStep,
    required int suiteTimeoutMs,
  }) {
    if (rawStep is! Map) {
      return SyscallResult<VerificationStepSpec>.failure(
        _invalidConfigError(
          'Suite "$suiteName" step[$stepIndex] must be a JSON object.',
        ),
      );
    }

    for (final key in rawStep.keys) {
      if (key is! String || !_allowedStepKeys.contains(key)) {
        return SyscallResult<VerificationStepSpec>.failure(
          _invalidConfigError(
            'Unknown key "$key" in suite "$suiteName" step[$stepIndex].',
          ),
        );
      }
    }

    final rawName = rawStep['name'];
    if (rawName is! String || rawName.trim().isEmpty) {
      return SyscallResult<VerificationStepSpec>.failure(
        _invalidConfigError(
          'Suite "$suiteName" step[$stepIndex] requires a non-empty string "name".',
        ),
      );
    }
    final stepName = rawName.trim();

    final rawExe = rawStep['executable'];
    if (rawExe is! String || rawExe.trim().isEmpty) {
      return SyscallResult<VerificationStepSpec>.failure(
        _invalidConfigError(
          'Suite "$suiteName" step "$stepName" requires a non-empty string "executable".',
        ),
      );
    }
    final executable = rawExe.trim();
    final exeError = _validateExecutable(
      suiteName: suiteName,
      stepName: stepName,
      executable: executable,
    );
    if (exeError != null) {
      return SyscallResult<VerificationStepSpec>.failure(exeError);
    }

    final args = <String>[];
    if (rawStep.containsKey('args')) {
      final rawArgs = rawStep['args'];
      if (rawArgs is! List) {
        return SyscallResult<VerificationStepSpec>.failure(
          _invalidConfigError(
            'Suite "$suiteName" step "$stepName" "args" must be an array of strings.',
          ),
        );
      }
      for (var i = 0; i < rawArgs.length; i++) {
        final item = rawArgs[i];
        if (item is! String) {
          return SyscallResult<VerificationStepSpec>.failure(
            _invalidConfigError(
              'Suite "$suiteName" step "$stepName" args[$i] must be a string.',
            ),
          );
        }
        args.add(item);
      }
    }

    var workingDir = '.';
    if (rawStep.containsKey('workingDir')) {
      final rawWd = rawStep['workingDir'];
      if (rawWd is! String) {
        return SyscallResult<VerificationStepSpec>.failure(
          _invalidConfigError(
            'Suite "$suiteName" step "$stepName" "workingDir" must be a string.',
          ),
        );
      }
      final wdError = _validateWorkingDir(
        suiteName: suiteName,
        stepName: stepName,
        workingDir: rawWd,
      );
      if (wdError != null) {
        return SyscallResult<VerificationStepSpec>.failure(wdError);
      }
      workingDir = rawWd.trim().isEmpty ? '.' : rawWd.trim();
    }

    var timeoutMs = suiteTimeoutMs < VerificationStepSpec.defaultStepTimeoutMs
        ? suiteTimeoutMs
        : VerificationStepSpec.defaultStepTimeoutMs;
    if (rawStep.containsKey('timeoutMs')) {
      final rawTimeout = rawStep['timeoutMs'];
      if (rawTimeout is! int ||
          rawTimeout < VerificationStepSpec.minTimeoutMs ||
          rawTimeout > VerificationStepSpec.maxTimeoutMs) {
        return SyscallResult<VerificationStepSpec>.failure(
          _invalidConfigError(
            'Suite "$suiteName" step "$stepName" timeoutMs must be an integer in ${VerificationStepSpec.minTimeoutMs}..${VerificationStepSpec.maxTimeoutMs}.',
          ),
        );
      }
      timeoutMs = rawTimeout;
    }

    return SyscallResult<VerificationStepSpec>.success(
      VerificationStepSpec(
        name: stepName,
        executable: executable,
        args: args,
        workingDir: workingDir,
        timeoutMs: timeoutMs,
      ),
    );
  }

  static SyscallError? _validateExecutable({
    required String suiteName,
    required String stepName,
    required String executable,
  }) {
    if (_shellMetaPattern.hasMatch(executable)) {
      return _invalidConfigError(
        'Suite "$suiteName" step "$stepName" executable contains forbidden shell metacharacters.',
      );
    }
    final segments = executable.split(RegExp(r'[/\\]'));
    if (segments.any((seg) => seg == '..')) {
      return _invalidConfigError(
        'Suite "$suiteName" step "$stepName" executable must not contain ".." path traversal.',
      );
    }
    final normalizedBase = ExecAllowRule.normalizeCommandBasename(executable);
    if (normalizedBase.isEmpty ||
        ExecPolicyConfig.shellWrappers.contains(normalizedBase)) {
      return _invalidConfigError(
        'Suite "$suiteName" step "$stepName" executable "$executable" is a disallowed shell wrapper.',
      );
    }
    return null;
  }

  static SyscallError? _validateWorkingDir({
    required String suiteName,
    required String stepName,
    required String workingDir,
  }) {
    final trimmed = workingDir.trim();
    if (trimmed.isEmpty || trimmed == '.') {
      return null;
    }
    if (trimmed.startsWith('/') ||
        trimmed.startsWith('\\') ||
        _windowsDrivePrefix.hasMatch(trimmed) ||
        p.isAbsolute(trimmed)) {
      return _invalidConfigError(
        'Suite "$suiteName" step "$stepName" workingDir "$workingDir" must be a relative path inside the workspace.',
      );
    }
    final segments = trimmed.split(RegExp(r'[/\\]'));
    for (final seg in segments) {
      if (seg == '..') {
        return _invalidConfigError(
          'Suite "$suiteName" step "$stepName" workingDir "$workingDir" must not contain ".." path traversal.',
        );
      }
      if (seg.isNotEmpty && VfsNamespace.isProtectedSegment(seg)) {
        return _invalidConfigError(
          'Suite "$suiteName" step "$stepName" workingDir "$workingDir" targets protected segment "$seg".',
        );
      }
    }
    return null;
  }

  static SyscallError _invalidConfigError(String message) => SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_VERIFICATION_SUITES_CONFIG',
        message: message,
        recoverable: true,
        hint:
            'Fix .agent_os/services/verification/suites.json to match version 1 schema.',
      );
}
