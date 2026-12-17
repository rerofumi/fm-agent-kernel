import 'package:agent_kernel/agent_kernel.dart';

import 'exec_path_acl_validator.dart';

/// Classification outcome produced by [SysExecClassifier] (`40_specification.md` §2.3, [D-1911]).
class SysExecClassification {
  const SysExecClassification({
    required this.decision,
    required this.reason,
  });

  final RingDecision decision;
  final String reason;
}

/// Alias for [SysExecClassification] ([D-1911]).
typedef ExecClassification = SysExecClassification;

/// Declarative built-in command rule interface for `sys_exec` auto-allow classification ([D-1911]).
abstract interface class ExecCommandRule {
  String get subcommand;

  SysExecClassification evaluate({
    required List<String> restArgs,
    required VfsNamespace namespace,
    required String workingVirtualDir,
  });
}

/// Built-in auto-allow rule for `dart test` ([D-016], [D-1911]).
final class DartTestExecRule implements ExecCommandRule {
  const DartTestExecRule();

  static final RegExp _concurrencyEqualsPattern =
      RegExp(r'^--concurrency=([1-8])$');

  static const Set<String> _flagOnly = <String>{
    '--fail-fast',
  };

  static const Set<String> _valueOptions = <String>{
    '-r',
    '--reporter',
    '-n',
    '--name',
    '-N',
    '--plain-name',
    '-t',
    '--tags',
    '-x',
    '--exclude-tags',
  };

  static const Set<String> _equalsPrefixes = <String>{
    '--reporter=',
    '--name=',
    '--plain-name=',
    '--tags=',
    '--exclude-tags=',
  };

  @override
  String get subcommand => 'test';

  @override
  SysExecClassification evaluate({
    required List<String> restArgs,
    required VfsNamespace namespace,
    required String workingVirtualDir,
  }) {
    var i = 0;
    while (i < restArgs.length) {
      final arg = restArgs[i];
      if (_flagOnly.contains(arg) || _concurrencyEqualsPattern.hasMatch(arg)) {
        i++;
        continue;
      }
      if (_equalsPrefixes.any((prefix) => arg.startsWith(prefix))) {
        final eqIdx = arg.indexOf('=');
        if (eqIdx < 0 || eqIdx == arg.length - 1) {
          return const SysExecClassification(
            decision: RingDecision.askUser,
            reason: 'EMPTY_DART_TEST_OPTION_VALUE',
          );
        }
        i++;
        continue;
      }
      if (_valueOptions.contains(arg)) {
        if (i + 1 >= restArgs.length) {
          return const SysExecClassification(
            decision: RingDecision.askUser,
            reason: 'MISSING_DART_TEST_OPTION_VALUE',
          );
        }
        final value = restArgs[i + 1];
        if (value.isEmpty || value.startsWith('-')) {
          return const SysExecClassification(
            decision: RingDecision.askUser,
            reason: 'INVALID_DART_TEST_OPTION_VALUE',
          );
        }
        i += 2;
        continue;
      }
      if (arg.startsWith('-')) {
        return const SysExecClassification(
          decision: RingDecision.askUser,
          reason: 'UNALLOWED_DART_TEST_OPTION',
        );
      }
      if (!ExecPathAclValidator.isSafeWorkspaceToken(
        namespace,
        arg,
        workingVirtualDir: workingVirtualDir,
      )) {
        return const SysExecClassification(
          decision: RingDecision.askUser,
          reason: 'UNSAFE_PATH_ARGUMENT',
        );
      }
      i++;
    }

    return const SysExecClassification(
      decision: RingDecision.allow,
      reason: 'ALLOWLISTED_DART_TEST',
    );
  }
}

/// Built-in auto-allow rule for `dart analyze` ([D-016], [D-1911]).
final class DartAnalyzeExecRule implements ExecCommandRule {
  const DartAnalyzeExecRule();

  static const Set<String> _flagOnly = <String>{
    '--fatal-infos',
    '--fatal-warnings',
  };

  @override
  String get subcommand => 'analyze';

  @override
  SysExecClassification evaluate({
    required List<String> restArgs,
    required VfsNamespace namespace,
    required String workingVirtualDir,
  }) {
    var i = 0;
    while (i < restArgs.length) {
      final arg = restArgs[i];
      if (_flagOnly.contains(arg)) {
        i++;
        continue;
      }
      if (arg.startsWith('--format=')) {
        final fmtVal = arg.substring('--format='.length);
        if (fmtVal.isEmpty) {
          return const SysExecClassification(
            decision: RingDecision.askUser,
            reason: 'EMPTY_DART_ANALYZE_FORMAT',
          );
        }
        i++;
        continue;
      }
      if (arg == '--format') {
        if (i + 1 >= restArgs.length ||
            restArgs[i + 1].isEmpty ||
            restArgs[i + 1].startsWith('-')) {
          return const SysExecClassification(
            decision: RingDecision.askUser,
            reason: 'INVALID_DART_ANALYZE_FORMAT',
          );
        }
        i += 2;
        continue;
      }
      if (arg.startsWith('-')) {
        return const SysExecClassification(
          decision: RingDecision.askUser,
          reason: 'UNALLOWED_DART_ANALYZE_OPTION',
        );
      }
      if (!ExecPathAclValidator.isSafeWorkspaceToken(
        namespace,
        arg,
        workingVirtualDir: workingVirtualDir,
      )) {
        return const SysExecClassification(
          decision: RingDecision.askUser,
          reason: 'UNSAFE_PATH_ARGUMENT',
        );
      }
      i++;
    }

    return const SysExecClassification(
      decision: RingDecision.allow,
      reason: 'ALLOWLISTED_DART_ANALYZE',
    );
  }
}

/// Built-in auto-allow rule for dry-run `dart format --output=none` ([D-016], [D-1911]).
final class DartFormatDryRunExecRule implements ExecCommandRule {
  const DartFormatDryRunExecRule();

  @override
  String get subcommand => 'format';

  @override
  SysExecClassification evaluate({
    required List<String> restArgs,
    required VfsNamespace namespace,
    required String workingVirtualDir,
  }) {
    var hasOutputNone = false;
    for (final arg in restArgs) {
      if (arg == '--output=none') {
        hasOutputNone = true;
        continue;
      }
      if (arg == '--set-exit-if-changed') {
        continue;
      }
      if (arg.startsWith('-')) {
        return const SysExecClassification(
          decision: RingDecision.askUser,
          reason: 'UNALLOWED_DART_FORMAT_OPTION',
        );
      }
      if (!ExecPathAclValidator.isSafeWorkspaceToken(
        namespace,
        arg,
        workingVirtualDir: workingVirtualDir,
      )) {
        return const SysExecClassification(
          decision: RingDecision.askUser,
          reason: 'UNSAFE_PATH_ARGUMENT',
        );
      }
    }

    if (!hasOutputNone) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'DART_FORMAT_WITHOUT_OUTPUT_NONE',
      );
    }

    return const SysExecClassification(
      decision: RingDecision.allow,
      reason: 'ALLOWLISTED_DART_FORMAT_CHECK',
    );
  }
}

/// Registry and evaluator for built-in safe `dart` subcommand rules ([D-1911]).
abstract final class BuiltinDartExecRules {
  static const int maxAutoAllowTimeoutMs = 120000;

  static const Map<String, ExecCommandRule> rulesBySubcommand =
      <String, ExecCommandRule>{
    'test': DartTestExecRule(),
    'analyze': DartAnalyzeExecRule(),
    'format': DartFormatDryRunExecRule(),
  };

  static SysExecClassification classify({
    required List<String> args,
    required VfsNamespace namespace,
    required String resolvedWorkingVirtualDir,
    required int timeoutMs,
  }) {
    if (timeoutMs > maxAutoAllowTimeoutMs) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'TIMEOUT_EXCEEDS_AUTO_ALLOW_LIMIT',
      );
    }
    if (args.isEmpty) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'MISSING_DART_SUBCOMMAND',
      );
    }

    final rule = rulesBySubcommand[args.first];
    if (rule == null) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'NON_ALLOWLISTED_DART_SUBCOMMAND',
      );
    }
    return rule.evaluate(
      restArgs: args.sublist(1),
      namespace: namespace,
      workingVirtualDir: resolvedWorkingVirtualDir,
    );
  }
}
