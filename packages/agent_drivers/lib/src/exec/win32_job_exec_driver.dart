import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import '../audit/file_payload_spill_backend.dart';
import '../common/win32_job_object.dart';
import '../fs/host_fs_driver.dart';
import 'exec_policy_config.dart';
import 'sys_exec_classifier.dart';

export '../common/win32_job_object.dart';

/// Executes external commands inside a Windows Job Object (`KILL_ON_JOB_CLOSE`, no breakaway) ([D-016]).
class Win32JobExecDriver {
  Win32JobExecDriver({
    required this.namespace,
    EnsureActiveTransactionCallback? ensureActiveTransaction,
    SyncWorkingCopySnapshotCallback? syncWorkingCopySnapshot,
    EnsureActiveTransactionForPcbCallback? ensureActiveTransactionForPcb,
    SyncWorkingCopySnapshotForPcbCallback? syncWorkingCopySnapshotForPcb,
    IoPayloadCapper? ioCapper,
    SysExecClassifier? classifier,
    Win32Kernel32? kernel32,
  })  : _ensureActiveTransaction = ensureActiveTransaction,
        _syncWorkingCopySnapshot = syncWorkingCopySnapshot,
        _ensureActiveTransactionForPcb = ensureActiveTransactionForPcb,
        _syncWorkingCopySnapshotForPcb = syncWorkingCopySnapshotForPcb,
        _ioCapper = ioCapper ??
            IoPayloadCapper(
              workspaceHostRoot: namespace.workspaceHostRoot,
              spillBackend: namespace.workspaceHostRoot == null
                  ? null
                  : FilePayloadSpillBackend(
                      workspaceHostRoot: namespace.workspaceHostRoot!,
                    ),
            ),
        classifier = classifier ?? SysExecClassifier(namespace: namespace),
        _kernel32 = kernel32;

  factory Win32JobExecDriver.forWorkspace(
    String workspaceHostRoot, {
    EnsureActiveTransactionCallback? ensureActiveTransaction,
    SyncWorkingCopySnapshotCallback? syncWorkingCopySnapshot,
    EnsureActiveTransactionForPcbCallback? ensureActiveTransactionForPcb,
    SyncWorkingCopySnapshotForPcbCallback? syncWorkingCopySnapshotForPcb,
    IoPayloadCapper? ioCapper,
    ExecPolicyConfig? execPolicy,
  }) {
    final ns = VfsNamespace(workspaceHostRoot: workspaceHostRoot);
    return Win32JobExecDriver(
      namespace: ns,
      ensureActiveTransaction: ensureActiveTransaction,
      syncWorkingCopySnapshot: syncWorkingCopySnapshot,
      ensureActiveTransactionForPcb: ensureActiveTransactionForPcb,
      syncWorkingCopySnapshotForPcb: syncWorkingCopySnapshotForPcb,
      ioCapper: ioCapper,
      classifier: SysExecClassifier(namespace: ns, policy: execPolicy),
    );
  }

  static const int defaultTimeoutMs = 60000;
  static const int minTimeoutMs = 100;
  static const int maxTimeoutMs = 600000;
  static const int jobExtendedLimitInfoStructBytes =
      Win32JobObject.jobExtendedLimitInfoStructBytes;
  static const int jobLimitFlagsByteOffset =
      Win32JobObject.jobLimitFlagsByteOffset;
  static const int killOnJobCloseFlag = Win32JobObject.killOnJobCloseFlag;

  static final RegExp _sensitiveEnvPattern = RegExp(
    r'^(OPENROUTER_API_KEY|OLLAMA_API_KEY|.*_(API_KEY|SECRET|TOKEN|PASSWORD))$',
    caseSensitive: false,
  );

  static const Set<String> _shellExecutables = ExecPolicyConfig.shellWrappers;

  final VfsNamespace namespace;
  final EnsureActiveTransactionCallback? _ensureActiveTransaction;
  final SyncWorkingCopySnapshotCallback? _syncWorkingCopySnapshot;
  final EnsureActiveTransactionForPcbCallback? _ensureActiveTransactionForPcb;
  final SyncWorkingCopySnapshotForPcbCallback? _syncWorkingCopySnapshotForPcb;
  final IoPayloadCapper _ioCapper;
  final SysExecClassifier classifier;
  Win32Kernel32? _kernel32;

  Win32Kernel32 get _k32 => _kernel32 ??= Win32Kernel32();

  /// Removes API keys, secrets, and tokens from [baseEnvironment] before spawning child processes ([D-016]).
  static Map<String, String> buildSanitizedEnvironment([
    Map<String, String>? baseEnvironment,
  ]) {
    final source = baseEnvironment ?? Platform.environment;
    final sanitized = <String, String>{};
    for (final entry in source.entries) {
      if (_sensitiveEnvPattern.hasMatch(entry.key)) {
        continue;
      }
      sanitized[entry.key] = entry.value;
    }
    return sanitized;
  }

  /// Executes a command inside an isolated Win32 Job Object and returns structured results ([D-016]).
  Future<SyscallResult<Map<String, dynamic>>> execute({
    required String command,
    List<String>? args,
    String? workingDir,
    int? timeoutMs,
    CancellationToken? cancelToken,
    String sessionId = 'exec',
    int syscallSeq = 0,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    final validationError = validateRawArgs(<String, dynamic>{
      'command': command,
      'args': ?args,
      'workingDir': ?workingDir,
      'timeoutMs': ?timeoutMs,
    });
    if (validationError != null) {
      return SyscallResult<Map<String, dynamic>>.failure(validationError);
    }

    final normalized = SysExecCommandNormalizer.normalize(
      command: command,
      args: args,
    );
    if (callerPcb?.ring == ProtectionRing.ring3 &&
        (normalized.hadShellMeta ||
            _shellExecutables.contains(_normalizeExeBase(normalized.command)))) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'DENIED_BY_POLICY',
          message:
              'Ring 3 child processes are prohibited from executing shell wrappers or shell metacharacters ("${normalized.command}").',
          recoverable: false,
        ),
      );
    }
    final effectiveWorkingDir =
        (workingDir == null || workingDir.trim().isEmpty)
            ? VfsNamespace.virtualRoot
            : workingDir.trim();
    final effectiveTimeoutMs = timeoutMs ?? defaultTimeoutMs;

    final wdPrecheck = _resolveWorkingDir(
      effectiveWorkingDir,
      namespaceOverride: effectiveNamespace,
    );
    if (!wdPrecheck.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(wdPrecheck.error!);
    }
    final aclError = classifier.validateCommandAcl(
      command: normalized.command,
      args: normalized.args,
      workingVirtualDir: wdPrecheck.value!.virtualPath,
      namespaceOverride: effectiveNamespace,
    );
    if (aclError != null) {
      return SyscallResult<Map<String, dynamic>>.failure(aclError);
    }
    final hostWorkingDir = wdPrecheck.value!.hostPath;

    if (cancelToken?.isCancelled ?? false) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'sys_exec cancelled before execution.',
          recoverable: true,
        ),
      );
    }

    if (!Platform.isWindows) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'UNSUPPORTED_PLATFORM',
          message: 'Win32JobExecDriver requires Windows.',
          recoverable: false,
        ),
      );
    }

    // 1. Ensure isolated CoW working change before running external process ([D-015], [D-016]).
    if (callerPcb != null && _ensureActiveTransactionForPcb != null) {
      final txRes = await _ensureActiveTransactionForPcb(callerPcb);
      if (!txRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(txRes.error!);
      }
    } else if (_ensureActiveTransaction != null) {
      final txRes = await _ensureActiveTransaction();
      if (!txRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(txRes.error!);
      }
    }

    Win32JobObject? job;
    var txIsolated = true;

    try {
      // 2. Create and configure Win32 Job Object.
      try {
        job = Win32JobObject.create(kernel32: _k32);
      } on Win32JobObjectException catch (e) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: e.operation,
            message: e.message,
            recoverable: false,
          ),
        );
      }

      // 3. Resolve executable/args and sanitized environment.
      final spawnPlan = _buildSpawnPlan(
        normalized: normalized,
        hostWorkingDir: hostWorkingDir,
        effectiveNamespace: effectiveNamespace,
      );
      final sanitizedEnv = buildSanitizedEnvironment();

      final stopwatch = Stopwatch()..start();
      final Process process;
      try {
        process = await Process.start(
          spawnPlan.executable,
          spawnPlan.arguments,
          workingDirectory: hostWorkingDir,
          environment: sanitizedEnv,
          includeParentEnvironment: false,
          runInShell: false,
        );
      } on ProcessException catch (e) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PROCESS_START_FAILED',
            message:
                'Failed to start "${spawnPlan.executable}": ${e.message}',
            recoverable: true,
          ),
        );
      }

      // 4. Immediately assign process to Job Object synchronously before stream consumption.
      try {
        await job.assignProcess(process);
      } on Win32JobObjectException catch (e) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: e.operation,
            message: e.message,
            recoverable: false,
          ),
        );
      }

      // 5. Collect stdout/stderr and manage timeout / cooperative cancellation.
      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();
      final stdoutSub = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(stdoutBuffer.write);
      final stderrSub = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(stderrBuffer.write);

      var timedOut = false;
      var cancelled = false;
      var terminatedByKernel = false;

      void terminateTree() {
        if (terminatedByKernel) {
          return;
        }
        terminatedByKernel = true;
        job?.terminate(exitCode: 137);
      }

      final timer = Timer(Duration(milliseconds: effectiveTimeoutMs), () {
        if (!cancelled) {
          timedOut = true;
          terminateTree();
        }
      });

      StreamSubscription<void>? cancelSub;
      if (cancelToken != null) {
        cancelSub = cancelToken.onCancel.asStream().listen((_) {
          if (!timedOut) {
            cancelled = true;
            terminateTree();
          }
        });
        if (cancelToken.isCancelled && !timedOut) {
          cancelled = true;
          terminateTree();
        }
      }

      final int exitCode;
      try {
        exitCode = await process.exitCode;
        await Future.wait<void>(<Future<void>>[
          stdoutSub.asFuture<void>(),
          stderrSub.asFuture<void>(),
        ]).timeout(
          const Duration(seconds: 2),
          onTimeout: () => const <void>[],
        );
      } finally {
        timer.cancel();
        await cancelSub?.cancel();
        await stdoutSub.cancel();
        await stderrSub.cancel();
      }

      stopwatch.stop();
      final durationMs = stopwatch.elapsedMilliseconds;
      final rawStdout = stdoutBuffer.toString();
      final rawStderr = stderrBuffer.toString();

      if (cancelled) {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'External command execution was cancelled; process tree terminated.',
            recoverable: true,
          ),
        );
      }

      if (timedOut) {
        // Allow brief kernel cleanup window for descendant process teardown.
        await Future<void>.delayed(const Duration(milliseconds: 100));

        final cappedOut = await _ioCapper.capText(
          text: rawStdout,
          sessionId: sessionId,
          syscallSeq: syscallSeq,
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
        );
        final cappedErr = await _ioCapper.capText(
          text: rawStderr,
          sessionId: sessionId,
          syscallSeq: syscallSeq,
          syscallName: 'sys_exec',
          fieldSuffix: 'stderr',
        );

        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.etimedout,
            reason: 'EXEC_TIMEOUT',
            message:
                'Command "${normalized.command}" timed out after ${effectiveTimeoutMs}ms and its Job Object process tree was terminated.',
            recoverable: true,
            hint:
                'Inspect partial stdout/stderr in details, optimize or narrow the command, or increase timeoutMs (up to ${maxTimeoutMs}ms).',
            details: <String, dynamic>{
              'exitCode': exitCode,
              'stdout': cappedOut.text,
              'stderr': cappedErr.text,
              'timedOut': true,
              'durationMs': durationMs,
              'truncatedStdout': cappedOut.truncated,
              'truncatedStderr': cappedErr.truncated,
            },
          ),
        );
      }

      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'exitCode': exitCode,
        'stdout': rawStdout,
        'stderr': rawStderr,
        'timedOut': false,
        'durationMs': durationMs,
        'truncatedStdout': false,
        'truncatedStderr': false,
      });
    } finally {
      job?.close();
      if (txIsolated) {
        if (callerPcb != null && _syncWorkingCopySnapshotForPcb != null) {
          await _syncWorkingCopySnapshotForPcb(callerPcb);
        } else if (_syncWorkingCopySnapshot != null) {
          await _syncWorkingCopySnapshot();
        }
      }
    }
  }

  ({String executable, List<String> arguments}) _buildSpawnPlan({
    required NormalizedExecCommand normalized,
    required String hostWorkingDir,
    VfsNamespace? effectiveNamespace,
  }) {
    final ns = effectiveNamespace ?? namespace;
    final exeBase = _normalizeExeBase(normalized.command);
    if (normalized.hadShellMeta && !_shellExecutables.contains(exeBase)) {
      // Execute approved shell-syntax commands via explicit powershell.exe with runInShell: false
      // so the root PID is directly captured and bound to the Job Object ([D-016]).
      final fullCommand = normalized.args.isEmpty
          ? normalized.command
          : '${normalized.command} ${normalized.args.map(_quotePowerShellArg).join(' ')}';
      return (
        executable: 'powershell.exe',
        arguments: <String>[
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          fullCommand,
        ],
      );
    }

    final resolvedArgs = !_shellExecutables.contains(exeBase)
        ? normalized.args
            .map((a) => SysExecClassifier.resolveHostCommandArg(
                  ns,
                  hostWorkingDir,
                  a,
                ))
            .toList(growable: false)
        : normalized.args;

    return (
      executable: normalized.command,
      arguments: resolvedArgs,
    );
  }

  SyscallResult<VfsPathResolution> _resolveWorkingDir(
    String rawWorkingDir, {
    VfsNamespace? namespaceOverride,
  }) {
    final effectiveNamespace = namespaceOverride ?? namespace;
    final resolved = effectiveNamespace.resolveVirtualPath(
      rawWorkingDir,
      allowRoot: true,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolved.ok) {
      return resolved;
    }
    final res = resolved.value!;
    if (res.isSkillsMount) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'OUT_OF_WORKSPACE_SCOPE',
          message:
              'workingDir "${res.virtualPath}" must be inside mutable /workspace (read-only /skills mount is not permitted).',
          recoverable: true,
        ),
      );
    }
    if (res.isReadOnly) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'READ_ONLY_SUBPATH',
          message:
              'workingDir "${res.virtualPath}" is inside a read-only subpath and cannot be used for sys_exec.',
          recoverable: true,
          details: <String, dynamic>{
            'virtualPath': res.virtualPath,
          },
        ),
      );
    }
    final type = FileSystemEntity.typeSync(res.hostPath, followLinks: true);
    if (type == FileSystemEntityType.notFound) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKING_DIR_NOT_FOUND',
          message: 'workingDir "${res.virtualPath}" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (type != FileSystemEntityType.directory) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'WORKING_DIR_NOT_A_DIRECTORY',
          message: 'workingDir "${res.virtualPath}" is not a directory.',
          recoverable: true,
        ),
      );
    }
    return resolved;
  }

  /// Registers `sys_exec` on [gate].
  void registerSyscalls(SyscallGate gate) {
    gate.registerSyscall(buildSyscallDefinition());
  }

  /// Builds the Stage 1..8 [SyscallDefinition] for `sys_exec` ([D-002], [D-006], [D-016]).
  SyscallDefinition buildSyscallDefinition() {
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
        final res = _resolveWorkingDir(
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
        return execute(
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

  static String _normalizeExeBase(String rawExe) =>
      ExecAllowRule.normalizeCommandBasename(rawExe);

  static String _quotePowerShellArg(String arg) {
    if (arg.isEmpty) {
      return "''";
    }
    final safe = RegExp(r'^[a-zA-Z0-9._:/\\-]+$');
    if (safe.hasMatch(arg)) {
      return arg;
    }
    return "'${arg.replaceAll("'", "''")}'";
  }
}
