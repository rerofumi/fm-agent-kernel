import 'package:agent_kernel/agent_kernel.dart';

import 'builtin_dart_exec_rules.dart';
import 'exec_command_normalizer.dart';
import 'exec_path_acl_validator.dart';
import 'exec_policy_config.dart';

export 'builtin_dart_exec_rules.dart';
export 'exec_command_normalizer.dart';
export 'exec_path_acl_validator.dart';
export 'sys_exec_approval_scope.dart';

/// Enforces Ring 2/3 immediate-allow conditions and common hard guards for `sys_exec` ([D-016], [D-507], [D-1911]).
class SysExecClassifier {
  SysExecClassifier({
    required this.namespace,
    ExecPolicyConfig? policy,
  }) : policy = policy ?? ExecPolicyConfig.defaults();

  final VfsNamespace namespace;
  final ExecPolicyConfig policy;

  static const int maxAutoAllowTimeoutMs =
      BuiltinDartExecRules.maxAutoAllowTimeoutMs;

  static final RegExp _envAssignPattern =
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=.*$');

  /// Enforces VFS multi-layer Path ACL (`deniedSubpaths` / `readOnlySubpaths` /
  /// `readOnlyExceptionSubpaths`) on `sys_exec` arguments ([D-804], [D-904]).
  SyscallError? validateCommandAcl({
    required String command,
    required List<String> args,
    required String workingVirtualDir,
    VfsNamespace? namespaceOverride,
  }) =>
      ExecPathAclValidator.validateCommandAcl(
        namespace: namespaceOverride ?? namespace,
        command: command,
        args: args,
        workingVirtualDir: workingVirtualDir,
      );

  /// Evaluates whether the normalized command satisfies common hard guards and allowlist rules ([D-507], [D-705]).
  SysExecClassification classify({
    required String command,
    required List<String> args,
    String? workingDir,
    int timeoutMs = 60000,
    ProtectionRing callerRing = ProtectionRing.ring2,
    VfsNamespace? namespaceOverride,
  }) {
    if (namespaceOverride != null && !identical(namespaceOverride, namespace)) {
      return SysExecClassifier(
        namespace: namespaceOverride,
        policy: policy,
      ).classify(
        command: command,
        args: args,
        workingDir: workingDir,
        timeoutMs: timeoutMs,
        callerRing: callerRing,
      );
    }

    final isRing3 = callerRing == ProtectionRing.ring3;
    final hardGuardDecision =
        isRing3 ? RingDecision.deny : RingDecision.askUser;

    // Step 1: Common hard guards (always evaluated before built-in and custom rules).
    if (SysExecCommandNormalizer.containsShellMetacharacters(command) ||
        args.any(SysExecCommandNormalizer.containsShellMetacharacters)) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason: 'SHELL_METACHARS_PRESENT',
      );
    }

    final trimmedExe = command.trim();
    if (trimmedExe.isEmpty ||
        trimmedExe.contains('/') ||
        trimmedExe.contains(r'\') ||
        trimmedExe.contains(':')) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason: 'EXECUTABLE_PATH_NOT_ALLOWLISTED',
      );
    }

    final normalizedBase = _normalizeExeBase(trimmedExe);
    if (normalizedBase.isEmpty) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason: 'EXECUTABLE_PATH_NOT_ALLOWLISTED',
      );
    }
    if (ExecPolicyConfig.shellWrappers.contains(normalizedBase)) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason: 'SHELL_WRAPPER_NOT_ALLOWLISTED',
      );
    }
    if (ExecPolicyConfig.externalNetworkCommands.contains(normalizedBase)) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason:
            'EXTERNAL_NETWORK_COMMAND: Direct network command via sys_exec (prefer delegating web lookup to web_researcher).',
      );
    }
    if (ExecPolicyConfig.blockedVcsCommands.contains(normalizedBase)) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason: 'VCS_COMMAND_NOT_ALLOWLISTED',
      );
    }

    final effectiveWorkingDir =
        (workingDir == null || workingDir.trim().isEmpty)
            ? VfsNamespace.virtualRoot
            : workingDir.trim();
    final wdRes = namespace.resolveVirtualPath(
      effectiveWorkingDir,
      allowRoot: true,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!wdRes.ok || wdRes.value!.isSkillsMount || wdRes.value!.isReadOnly) {
      return SysExecClassification(
        decision: hardGuardDecision,
        reason: 'WORKING_DIR_OUT_OF_SCOPE',
      );
    }
    final resolvedWorkingVirtualDir = wdRes.value!.virtualPath;

    SysExecClassification finalizeRing3(SysExecClassification result) {
      if (!isRing3 || result.decision != RingDecision.askUser) {
        return result;
      }
      final argsFailure = _validateCustomCommandArgs(
        args,
        workingVirtualDir: resolvedWorkingVirtualDir,
        violationDecision: RingDecision.deny,
      );
      if (argsFailure != null) {
        return argsFailure;
      }
      return result;
    }

    // Step 2: Built-in `dart` 3 rules (preserve existing timeout & reason codes).
    if (normalizedBase == 'dart') {
      final builtinResult = BuiltinDartExecRules.classify(
        args: args,
        namespace: namespace,
        resolvedWorkingVirtualDir: resolvedWorkingVirtualDir,
        timeoutMs: timeoutMs,
      );
      if (builtinResult.decision == RingDecision.allow) {
        return builtinResult;
      }
      if (policy.rulesForCommand(normalizedBase).isNotEmpty) {
        final customResult = _classifyWithExecPolicy(
          normalizedBase: normalizedBase,
          args: args,
          resolvedWorkingVirtualDir: resolvedWorkingVirtualDir,
          timeoutMs: timeoutMs,
          violationDecision: hardGuardDecision,
        );
        if (customResult.decision == RingDecision.allow) {
          return customResult;
        }
      }
      return finalizeRing3(builtinResult);
    }

    // Step 3: Custom `.agent_os/exec_policy.json` rules.
    return finalizeRing3(
      _classifyWithExecPolicy(
        normalizedBase: normalizedBase,
        args: args,
        resolvedWorkingVirtualDir: resolvedWorkingVirtualDir,
        timeoutMs: timeoutMs,
        violationDecision: hardGuardDecision,
      ),
    );
  }

  SysExecClassification _classifyWithExecPolicy({
    required String normalizedBase,
    required List<String> args,
    required String resolvedWorkingVirtualDir,
    required int timeoutMs,
    RingDecision violationDecision = RingDecision.askUser,
  }) {
    final rules = policy.rulesForCommand(normalizedBase);
    if (rules.isEmpty) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'NON_ALLOWLISTED_EXECUTABLE',
      );
    }

    final argsFailure = _validateCustomCommandArgs(
      args,
      workingVirtualDir: resolvedWorkingVirtualDir,
      violationDecision: violationDecision,
    );
    if (argsFailure != null) {
      return argsFailure;
    }

    final matchingRules =
        rules.where((rule) => rule.matchesArgs(args)).toList(growable: false);
    if (matchingRules.isEmpty) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'NON_ALLOWLISTED_SUBCOMMAND',
      );
    }

    final allowsTimeout =
        matchingRules.any((rule) => timeoutMs <= rule.maxTimeoutMs);
    if (!allowsTimeout) {
      return const SysExecClassification(
        decision: RingDecision.askUser,
        reason: 'TIMEOUT_EXCEEDS_AUTO_ALLOW_LIMIT',
      );
    }

    return const SysExecClassification(
      decision: RingDecision.allow,
      reason: 'ALLOWLISTED_BY_EXEC_POLICY',
    );
  }

  SysExecClassification? _validateCustomCommandArgs(
    List<String> args, {
    required String workingVirtualDir,
    RingDecision violationDecision = RingDecision.askUser,
  }) {
    for (var i = 0; i < args.length; i++) {
      final trimmed = args[i].trim();
      if (trimmed.isEmpty) {
        return SysExecClassification(
          decision: violationDecision,
          reason: 'EMPTY_ARGUMENT',
        );
      }

      if (trimmed == '--' && i + 1 < args.length) {
        final targetBase = _resolveEffectiveWrappedCommand(
          args.sublist(i + 1),
        );
        if (targetBase != null &&
            ExecPolicyConfig.forbiddenCommands.contains(targetBase)) {
          return SysExecClassification(
            decision: violationDecision,
            reason: 'WRAPPER_TARGET_NOT_ALLOWLISTED',
          );
        }
      }

      if (trimmed.startsWith('-') && !trimmed.contains('=')) {
        if (_hasUnsafeFlagChars(trimmed)) {
          return SysExecClassification(
            decision: violationDecision,
            reason: 'UNSAFE_FLAG_ARGUMENT',
          );
        }
      } else if (trimmed.startsWith('-') && trimmed.contains('=')) {
        final eqIdx = trimmed.indexOf('=');
        final flagPart = trimmed.substring(0, eqIdx);
        final valuePart = trimmed.substring(eqIdx + 1).trim();
        if (flagPart == '-' ||
            flagPart == '--' ||
            _hasUnsafeFlagChars(flagPart)) {
          return SysExecClassification(
            decision: violationDecision,
            reason: 'UNSAFE_FLAG_ARGUMENT',
          );
        }
        if (valuePart.isEmpty ||
            !ExecPathAclValidator.isSafeWorkspaceToken(
              namespace,
              valuePart,
              workingVirtualDir: workingVirtualDir,
            )) {
          return SysExecClassification(
            decision: violationDecision,
            reason: 'UNSAFE_PATH_ARGUMENT',
          );
        }
      } else {
        if (!ExecPathAclValidator.isSafeWorkspaceToken(
          namespace,
          trimmed,
          workingVirtualDir: workingVirtualDir,
        )) {
          return SysExecClassification(
            decision: violationDecision,
            reason: 'UNSAFE_PATH_ARGUMENT',
          );
        }
      }
    }
    return null;
  }

  /// Resolves the first effective command token after `--`, skipping leading `env`,
  /// `KEY=VAL` assignments, and `env` flags, then normalizing with [ExecAllowRule.normalizeCommandBasename] ([D-705]).
  static String? _resolveEffectiveWrappedCommand(List<String> tokens) {
    var idx = 0;
    while (idx < tokens.length) {
      final tok = tokens[idx].trim();
      if (tok.isEmpty) {
        idx++;
        continue;
      }
      if (_envAssignPattern.hasMatch(tok)) {
        idx++;
        continue;
      }
      final base = ExecAllowRule.normalizeCommandBasename(tok);
      if (base == 'env') {
        idx++;
        while (idx < tokens.length) {
          final next = tokens[idx].trim();
          if (next == '-i' || next == '--ignore-environment') {
            idx++;
            continue;
          }
          if (next == '-u' ||
              next == '--unset' ||
              next == '-C' ||
              next == '--chdir') {
            idx += 2;
            continue;
          }
          if (next.startsWith('-') || _envAssignPattern.hasMatch(next)) {
            idx++;
            continue;
          }
          break;
        }
        continue;
      }
      return base;
    }
    return null;
  }

  static bool _hasUnsafeFlagChars(String flag) {
    final lower = flag.toLowerCase();
    return flag.contains('/') ||
        flag.contains(r'\') ||
        flag.contains(':') ||
        flag.contains('..') ||
        lower.contains('.jj') ||
        lower.contains('.git') ||
        lower.contains('.agent_os') ||
        lower.contains('.env');
  }

  /// Resolves a safe `/workspace/...` argument (or `--flag=/workspace/...`) to a relative path from [hostWorkingDir].
  static String resolveHostCommandArg(
    VfsNamespace namespace,
    String hostWorkingDir,
    String rawArg,
  ) =>
      ExecPathAclValidator.resolveHostCommandArg(
        namespace,
        hostWorkingDir,
        rawArg,
      );

  static String _normalizeExeBase(String rawExe) =>
      ExecAllowRule.normalizeCommandName(rawExe);
}
