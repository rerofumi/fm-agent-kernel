import 'package:agent_kernel/agent_kernel.dart';

import 'exec_policy_config.dart';
import 'sys_exec_classifier.dart';

/// Builds `SyscallDefinition`, `SyscallToolSchema`, and Stage 1 argument
/// validation/normalization for `sys_exec` ([D-002], [D-006], [D-016], [D-1911]).
abstract final class SysExecSyscall {
  static const int defaultTimeoutMs = 60000;
  static const int minTimeoutMs = 100;
  static const int maxTimeoutMs = 600000;

  /// Builds the Stage 1..8 [SyscallDefinition] for `sys_exec`.
  static SyscallDefinition buildSyscallDefinition({
    required SysExecClassifier classifier,
    required SyscallResult<VfsPathResolution> Function(
      String rawWorkingDir, {
      VfsNamespace? namespaceOverride,
    })
    resolveWorkingDir,
    required Future<SyscallResult<Map<String, dynamic>>> Function({
      required String command,
      List<String>? args,
      String? workingDir,
      int? timeoutMs,
      CancellationToken? cancelToken,
      String sessionId,
      int syscallSeq,
      VfsNamespace? namespaceOverride,
      ProcessControlBlock? callerPcb,
    })
    executeCommand,
  }) {
    return SyscallDefinition(
      name: 'sys_exec',
      requiredRight: CapRight.exec,
      kind: 'execute',
      applyIoCap: true,
      cappedTextFields: const <String>['stdout', 'stderr'],
      validateArgs: validateRawArgs,
      normalizeArgs: normalizeRawArgs,
      checkPreconditions: (pcb, args) async {
        final workingDir =
            (args['workingDir'] as String?) ?? VfsNamespace.virtualRoot;
        final res = resolveWorkingDir(
          workingDir,
          namespaceOverride: pcb.namespace,
        );
        if (!res.ok) {
          return res.error;
        }
        final command = (args['command'] as String?) ?? '';
        final rawArgs = args['args'] as List<dynamic>?;
        final resolvedArgs = rawArgs?.cast<String>() ?? const <String>[];
        return classifier.validateCommandAcl(
          command: command,
          args: resolvedArgs,
          workingVirtualDir: res.value!.virtualPath,
          namespaceOverride: pcb.namespace,
        );
      },
      evaluatePolicy: (pcb, args) async {
        final command = args['command'] as String;
        final rawArgs = args['args'] as List<dynamic>?;
        final resolvedArgs = rawArgs?.cast<String>() ?? const <String>[];
        final workingDir = args['workingDir'] as String?;
        final timeoutMs = (args['timeoutMs'] as int?) ?? defaultTimeoutMs;
        return classifier
            .classify(
              command: command,
              args: resolvedArgs,
              workingDir: workingDir,
              timeoutMs: timeoutMs,
              callerRing: pcb.ring,
              namespaceOverride: pcb.namespace,
            )
            .decision;
      },
      approvalPreviewBuilder: (hookCtx) async {
        final command = (hookCtx.args['command'] as String?) ?? '';
        final argsList =
            (hookCtx.args['args'] as List<dynamic>?)?.cast<String>() ??
                const <String>[];
        final workingDir =
            (hookCtx.args['workingDir'] as String?) ?? VfsNamespace.virtualRoot;
        final timeoutMs =
            (hookCtx.args['timeoutMs'] as int?) ?? defaultTimeoutMs;
        final fullCmd =
            argsList.isEmpty ? command : '$command ${argsList.join(' ')}';
        final classification = classifier.classify(
          command: command,
          args: argsList,
          workingDir: workingDir,
          timeoutMs: timeoutMs,
          callerRing: hookCtx.ring,
          namespaceOverride: hookCtx.namespace,
        );
        final scope = SysExecApprovalScope.build(
          command: command,
          args: argsList,
          workingDir: workingDir,
        );
        final scopeLine = hookCtx.pid == 1
            ? 'Session allow_always scope: ${scope.scopeDescription}'
            : 'Process allow_always scope (pid=${hookCtx.pid} only): ${scope.scopeDescription}';
        return ApprovalPreview(
          title: 'Execute external command: $fullCmd',
          kind: 'execute',
          content: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'content',
              'content': <String, dynamic>{
                'type': 'text',
                'text':
                    'Command: $fullCmd\nWorkingDir: $workingDir\nTimeout: ${timeoutMs}ms\nReason: ${classification.reason}\n$scopeLine',
              },
            },
          ],
          metadata: <String, dynamic>{
            'command': command,
            'args': argsList,
            'workingDir': workingDir,
            'timeoutMs': timeoutMs,
            'classificationReason': classification.reason,
            'approvalScope': scope.scopeDescription,
          },
        );
      },
      approvalSignatureBuilder: (args) {
        final command = (args['command'] as String?) ?? '';
        final argsList =
            (args['args'] as List<dynamic>?)?.cast<String>() ?? const <String>[];
        final workingDir =
            (args['workingDir'] as String?) ?? VfsNamespace.virtualRoot;
        return SysExecApprovalScope.build(
          command: command,
          args: argsList,
          workingDir: workingDir,
        ).signature;
      },
      handler: (exec) {
        final rawArgs = exec.args['args'] as List<dynamic>?;
        return executeCommand(
          command: exec.args['command'] as String,
          args: rawArgs?.cast<String>(),
          workingDir: exec.args['workingDir'] as String?,
          timeoutMs: exec.args['timeoutMs'] as int?,
          cancelToken: exec.context.cancelToken,
          sessionId: exec.context.sessionId,
          syscallSeq: exec.syscallSeq,
          namespaceOverride: exec.pcb.namespace,
          callerPcb: exec.pcb,
        );
      },
    );
  }

  /// Canonical tool schema for `sys_exec` ([D-007], [D-016], [D-509]).
  static List<SyscallToolSchema> toolSchemas({ExecPolicyConfig? policy}) {
    const baseDescription =
        'Execute an external command inside a Win32 Job Object within /workspace. Safe `dart test`, `dart analyze`, and `dart format --output=none` run immediately; other commands require user approval. Raw git/jj CLI commands are blocked by kernel policy.';
    final summaries = policy?.toPromptRuleSummaries() ?? const <String>[];
    final description = summaries.isEmpty
        ? baseDescription
        : '$baseDescription Additional auto-allowed direct commands (.agent_os/exec_policy.json): ${summaries.join('; ')}.';

    return <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_exec',
        description: description,
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'command': <String, dynamic>{
              'type': 'string',
              'description':
                  'Executable name (or single command string when args is omitted).',
            },
            'args': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
              'description': 'Optional array of command-line arguments.',
            },
            'workingDir': <String, dynamic>{
              'type': 'string',
              'description':
                  'Virtual working directory under /workspace (default "/workspace").',
            },
            'timeoutMs': <String, dynamic>{
              'type': 'integer',
              'description':
                  'Timeout in milliseconds (100..600000, default 60000).',
            },
          },
          'required': <String>['command'],
        },
      ),
    ];
  }

  /// Stage 1 argument validator for `sys_exec`.
  static SyscallError? validateRawArgs(Map<String, dynamic> args) {
    final command = args['command'];
    if (command is! String || command.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGS',
        message: 'Argument "command" must be a non-empty string.',
        recoverable: true,
      );
    }

    final rawArgs = args['args'];
    if (rawArgs != null) {
      if (rawArgs is! List<dynamic> || rawArgs.any((e) => e is! String)) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "args" must be a list of strings when provided.',
          recoverable: true,
        );
      }
    } else if (!SysExecCommandNormalizer.containsShellMetacharacters(command)) {
      try {
        final split = SysExecCommandNormalizer.splitQuotedCommand(command);
        if (split.isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "command" must not be empty.',
            recoverable: true,
          );
        }
      } on FormatException catch (e) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_COMMAND_QUOTING',
          message: e.message,
          recoverable: true,
        );
      }
    }

    final workingDir = args['workingDir'];
    if (workingDir != null &&
        (workingDir is! String || workingDir.trim().isEmpty)) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGS',
        message: 'Argument "workingDir" must be a non-empty string.',
        recoverable: true,
      );
    }

    final timeoutMs = args['timeoutMs'];
    if (timeoutMs != null) {
      if (timeoutMs is! int ||
          timeoutMs < minTimeoutMs ||
          timeoutMs > maxTimeoutMs) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_TIMEOUT',
          message:
              'Argument "timeoutMs" must be an integer between $minTimeoutMs and $maxTimeoutMs.',
          recoverable: true,
        );
      }
    }

    return null;
  }

  /// Stage 1 normalizer splitting single-string `args: null` commands prior to Hook/Classifier/Exec ([D-016]).
  static Map<String, dynamic> normalizeRawArgs(Map<String, dynamic> args) {
    final normalized = SysExecCommandNormalizer.normalize(
      command: args['command'] as String,
      args: (args['args'] as List<dynamic>?)?.cast<String>(),
    );

    final out = Map<String, dynamic>.from(args);
    out['command'] = normalized.command;
    if (args['args'] != null ||
        normalized.wasSplitFromSingleString ||
        !normalized.hadShellMeta) {
      out['args'] = normalized.args;
    }
    if (out['workingDir'] == null) {
      out['workingDir'] = VfsNamespace.virtualRoot;
    } else {
      out['workingDir'] = (out['workingDir'] as String).trim();
    }
    if (out['timeoutMs'] == null) {
      out['timeoutMs'] = defaultTimeoutMs;
    }
    return out;
  }
}
