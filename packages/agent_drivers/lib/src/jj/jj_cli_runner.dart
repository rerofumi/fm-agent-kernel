import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/utf8_text_guard.dart';
import 'jj_workspace_ops.dart';

/// Lock-free Jujutsu (`jj`) CLI execution layer ([D-1307]).
///
/// This class is the **sole** issuer of `Process.run(jjExecutable, ...)` across
/// all production packages. It intentionally holds **no** [AsyncMutex] so callers
/// that already hold Level 2 (`JjDriver._mutex` / `JjRepositoryLockRegistry`)
/// can execute `jj` commands without self-deadlocking on the non-reentrant lock.
class JjCliRunner {
  const JjCliRunner({
    this.jjExecutable = 'jj',
    this.defaultWorkingDirectory,
  });

  /// Path or executable name of the `jj` binary (default `'jj'`).
  final String jjExecutable;

  /// Fallback working directory used when a call omits `workingDirectory`.
  final String? defaultWorkingDirectory;

  /// Canonical validation regex for Jujutsu short/full reverse-hex change IDs ([D-1805]).
  static final RegExp validJjChangeIdPattern = RegExp(r'^[k-z]{8,32}$');

  /// Validates [rawId] against [validJjChangeIdPattern] before revset interpolation ([D-1805]).
  static SyscallError? validateChangeId(
    String rawId, {
    String fieldName = 'changeId',
  }) {
    final trimmed = rawId.trim();
    if (!validJjChangeIdPattern.hasMatch(trimmed)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CHANGE_ID',
        message:
            'Invalid $fieldName "$rawId": must match 8-32 reverse-hex [k-z] characters.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Custom JSON Lines `-T` template exposing `conflict` and `empty` omitted by `json(self)` ([D-014]).
  static const String commitJsonTemplate =
      r'"{\"change_id\":" ++ json(change_id.short(12)) ++ '
      r'",\"change_id_full\":" ++ json(change_id) ++ '
      r'",\"commit_id\":" ++ json(commit_id) ++ '
      r'",\"parents\":" ++ json(parents.map(|c| c.commit_id())) ++ '
      r'",\"conflict\":" ++ json(conflict) ++ '
      r'",\"empty\":" ++ json(empty) ++ '
      r'",\"description\":" ++ json(description) ++ '
      r'"}\n"';

  /// Non-interactive environment injected into every `jj` child process ([D-014]).
  static Map<String, String> buildNonInteractiveEnvironment() {
    final nonInteractiveEditor =
        Platform.isWindows ? 'cmd /c exit 1' : 'false';
    return <String, String>{
      'JJ_EDITOR': nonInteractiveEditor,
      'GIT_EDITOR': nonInteractiveEditor,
      'EDITOR': nonInteractiveEditor,
      'VISUAL': nonInteractiveEditor,
      'GIT_TERMINAL_PROMPT': '0',
      'PAGER': '',
      'JJ_PAGER': '',
      'NO_COLOR': '1',
    };
  }

  /// Runs `jj --no-pager [-R <repositoryPath>] <args>` with `runInShell: false` and checks `exitCode == 0`.
  ///
  /// Lock-free: callers performing mutating operations MUST hold the repository mutex.
  Future<SyscallResult<ProcessResult>> run(
    List<String> args, {
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final hasNoPager = args.isNotEmpty && args.first == '--no-pager';
    final effectiveArgs = hasNoPager ? args.sublist(1) : args;
    final fullArgs = <String>[
      '--no-pager',
      if (repositoryPath != null && repositoryPath.trim().isNotEmpty) ...<String>[
        '-R',
        p.normalize(p.absolute(repositoryPath)),
      ],
      ...effectiveArgs,
    ];
    final effectiveWorkingDir = workingDirectory ?? defaultWorkingDirectory;

    final ProcessResult procResult;
    try {
      procResult = await Process.run(
        jjExecutable,
        fullArgs,
        workingDirectory: effectiveWorkingDir,
        runInShell: false,
        environment: buildNonInteractiveEnvironment(),
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      );
    } on ProcessException catch (e) {
      return SyscallResult<ProcessResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EXECUTABLE_ERROR',
          message: 'Failed to execute "$jjExecutable": ${e.message}',
          recoverable: false,
        ),
      );
    } on Object catch (e) {
      return SyscallResult<ProcessResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_PROCESS_ERROR',
          message: 'Unexpected error running "$jjExecutable": $e',
          recoverable: false,
        ),
      );
    }

    if (procResult.exitCode != 0) {
      return SyscallResult<ProcessResult>.failure(
        mapNonZeroExit(
          args: fullArgs,
          exitCode: procResult.exitCode,
          stderrText: (procResult.stderr as String).trim(),
        ),
      );
    }

    return SyscallResult<ProcessResult>.success(procResult);
  }

  /// Runs [run] and automatically recovers once via `jj workspace update-stale` on stale working copy errors ([D-308], [D-905], [D-912]).
  Future<SyscallResult<ProcessResult>> runWithAutoUpdateStale(
    List<String> args, {
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final res = await run(
      args,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok &&
        JjWorkspaceOps.isStaleWorkingCopyError(res.error!.message)) {
      final updateRes = await run(
        JjWorkspaceOps.buildWorkspaceUpdateStaleArgs(),
        workingDirectory: workingDirectory,
        repositoryPath: repositoryPath,
      );
      if (updateRes.ok) {
        return run(
          args,
          workingDirectory: workingDirectory,
          repositoryPath: repositoryPath,
        );
      }
    }
    return res;
  }

  /// Reads a UTF-8 text file at [rev] using `--ignore-working-copy` (returns `null` if missing or binary).
  Future<String?> readTextFileAtRevIgnoreWc(
    String rev,
    String relPath, {
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final fullArgs = <String>[
      '--no-pager',
      if (repositoryPath != null && repositoryPath.trim().isNotEmpty) ...<String>[
        '-R',
        p.normalize(p.absolute(repositoryPath)),
      ],
      'file',
      'show',
      '-r',
      rev,
      '--ignore-working-copy',
      relPath,
    ];
    try {
      final res = await Process.run(
        jjExecutable,
        fullArgs,
        workingDirectory: workingDirectory ?? defaultWorkingDirectory,
        runInShell: false,
        environment: buildNonInteractiveEnvironment(),
        stdoutEncoding: null,
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      );
      if (res.exitCode != 0) {
        return null;
      }
      final bytes = res.stdout as List<int>;
      return Utf8TextGuard.tryDecodeStrictUtf8(bytes);
    } on Object {
      return null;
    }
  }

  /// Reads the current `op_id` via `jj op log --no-graph --limit 1`.
  ///
  /// Defaults to `ignoreWorkingCopy: true` (non-destructive).
  Future<SyscallResult<String>> readCurrentOpId({
    String? workingDirectory,
    String? repositoryPath,
    String? atOp,
    bool ignoreWorkingCopy = true,
    bool autoUpdateStale = false,
  }) async {
    final args = <String>[
      'op',
      'log',
      '--no-graph',
      '--limit',
      '1',
      if (ignoreWorkingCopy) '--ignore-working-copy',
      if (atOp != null && atOp.trim().isNotEmpty) ...<String>[
        '--at-op',
        atOp.trim(),
      ],
      '-T',
      'self.id()',
    ];
    final res = autoUpdateStale
        ? await runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : await run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
    if (!res.ok) {
      return SyscallResult<String>.failure(res.error!);
    }
    return SyscallResult<String>.success((res.value!.stdout as String).trim());
  }

  /// Reads `commit_id` for [rev] non-destructively (returns `null` on failure or empty output).
  Future<String?> readCurrentCommitId({
    String rev = '@',
    String? atOp,
    bool ignoreWorkingCopy = true,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final res = await run(
      <String>[
        'log',
        '--no-graph',
        '-r',
        rev,
        if (ignoreWorkingCopy) '--ignore-working-copy',
        if (atOp != null && atOp.trim().isNotEmpty) ...<String>[
          '--at-op',
          atOp.trim(),
        ],
        '-T',
        'commit_id',
      ],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return null;
    }
    final commitId = (res.value!.stdout as String).trim();
    return commitId.isEmpty ? null : commitId;
  }

  /// Reads `change_id.short(12)` for [rev] (returns `null` on failure or empty output).
  Future<String?> readShortChangeId({
    String rev = '@',
    bool ignoreWorkingCopy = true,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final res = await run(
      <String>[
        'log',
        '--no-graph',
        '-r',
        rev,
        if (ignoreWorkingCopy) '--ignore-working-copy',
        '-T',
        'change_id.short(12)',
      ],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return null;
    }
    final changeId = (res.value!.stdout as String).trim();
    return changeId.isEmpty ? null : changeId;
  }

  /// Runs `jj log --no-graph` with a JSON Lines template and decodes each line.
  Future<SyscallResult<List<Map<String, dynamic>>>> logJson({
    required String revset,
    String template = commitJsonTemplate,
    int? limit,
    String? atOp,
    bool ignoreWorkingCopy = true,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final args = <String>[
      'log',
      '--no-graph',
      if (limit != null) ...<String>['--limit', '$limit'],
      '-r',
      revset,
      if (ignoreWorkingCopy) '--ignore-working-copy',
      if (atOp != null && atOp.trim().isNotEmpty) ...<String>[
        '--at-op',
        atOp.trim(),
      ],
      '-T',
      template,
    ];
    final res = autoUpdateStale
        ? await runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : await run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
    if (!res.ok) {
      return SyscallResult<List<Map<String, dynamic>>>.failure(res.error!);
    }
    return parseJsonLines(res.value!.stdout as String);
  }

  /// Runs `jj log --no-graph` with [template] and returns trimmed non-empty output lines.
  Future<SyscallResult<List<String>>> logLines({
    required String revset,
    required String template,
    int? limit,
    bool ignoreWorkingCopy = true,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final res = await run(
      <String>[
        'log',
        '--no-graph',
        if (limit != null) ...<String>['--limit', '$limit'],
        '-r',
        revset,
        if (ignoreWorkingCopy) '--ignore-working-copy',
        '-T',
        template,
      ],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return SyscallResult<List<String>>.failure(res.error!);
    }
    return SyscallResult<List<String>>.success(
      parseNonEmptyLines(res.value!.stdout as String),
    );
  }

  /// Runs `jj diff --stat` (lock-free).
  Future<SyscallResult<String>> diffStat({
    String? rev,
    String? fromRev,
    String? toRev,
    bool ignoreWorkingCopy = true,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final args = <String>[
      'diff',
      '--stat',
      if (ignoreWorkingCopy) '--ignore-working-copy',
      if (rev != null && rev.trim().isNotEmpty) ...<String>['-r', rev.trim()],
      if (fromRev != null && fromRev.trim().isNotEmpty) ...<String>[
        '--from',
        fromRev.trim(),
      ],
      if (toRev != null && toRev.trim().isNotEmpty) ...<String>[
        '--to',
        toRev.trim(),
      ],
    ];
    final res = await run(
      args,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return SyscallResult<String>.failure(res.error!);
    }
    return SyscallResult<String>.success((res.value!.stdout as String).trim());
  }

  /// Runs `jj diff --summary` (lock-free).
  Future<SyscallResult<String>> diffSummary({
    String? rev,
    String? fromRev,
    String? toRev,
    List<String> paths = const <String>[],
    String? atOp,
    bool ignoreWorkingCopy = true,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final args = <String>[
      'diff',
      '--summary',
      if (rev != null && rev.trim().isNotEmpty) ...<String>['-r', rev.trim()],
      if (fromRev != null && fromRev.trim().isNotEmpty) ...<String>[
        '--from',
        fromRev.trim(),
      ],
      if (toRev != null && toRev.trim().isNotEmpty) ...<String>[
        '--to',
        toRev.trim(),
      ],
      if (ignoreWorkingCopy) '--ignore-working-copy',
      if (atOp != null && atOp.trim().isNotEmpty) ...<String>[
        '--at-op',
        atOp.trim(),
      ],
      if (paths.isNotEmpty) ...<String>['--', ...paths],
    ];
    final res = autoUpdateStale
        ? await runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : await run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
    if (!res.ok) {
      return SyscallResult<String>.failure(res.error!);
    }
    return SyscallResult<String>.success(
      (res.value!.stdout as String).trimRight(),
    );
  }

  /// Runs `jj diff --git` (lock-free).
  Future<SyscallResult<String>> diffGit({
    String? rev,
    String? fromRev,
    String? toRev,
    List<String> paths = const <String>[],
    String? atOp,
    bool ignoreWorkingCopy = true,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final args = <String>[
      'diff',
      '--git',
      if (rev != null && rev.trim().isNotEmpty) ...<String>['-r', rev.trim()],
      if (fromRev != null && fromRev.trim().isNotEmpty) ...<String>[
        '--from',
        fromRev.trim(),
      ],
      if (toRev != null && toRev.trim().isNotEmpty) ...<String>[
        '--to',
        toRev.trim(),
      ],
      if (ignoreWorkingCopy) '--ignore-working-copy',
      if (atOp != null && atOp.trim().isNotEmpty) ...<String>[
        '--at-op',
        atOp.trim(),
      ],
      if (paths.isNotEmpty) ...<String>['--', ...paths],
    ];
    final res = await run(
      args,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return SyscallResult<String>.failure(res.error!);
    }
    return SyscallResult<String>.success(res.value!.stdout as String);
  }

  /// Runs `jj describe [-r <rev>] -m <message>` (lock-free).
  Future<SyscallResult<ProcessResult>> describe({
    required String message,
    String? rev,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    final args = <String>[
      'describe',
      if (rev != null && rev.trim().isNotEmpty) ...<String>['-r', rev.trim()],
      '-m',
      message,
    ];
    return autoUpdateStale
        ? runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
  }

  /// Runs `jj new [--no-edit] [-m <message>] [parentRevs...]` (lock-free) ([D-1805]).
  Future<SyscallResult<ProcessResult>> newRevision({
    required List<String> parentRevs,
    String? message,
    bool noEdit = false,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    final args = <String>[
      'new',
      if (noEdit) '--no-edit',
      if (message != null) ...<String>['-m', message],
      ...parentRevs,
    ];
    return autoUpdateStale
        ? runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
  }

  /// Runs `jj simplify-parents -r <rev>` (lock-free) ([D-1805]).
  Future<SyscallResult<ProcessResult>> simplifyParents({
    required String rev,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    return run(
      <String>['simplify-parents', '-r', rev],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj op restore <opId>` (lock-free) ([D-1805], [D-1806]).
  Future<SyscallResult<ProcessResult>> opRestore({
    required String opId,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    final trimmed = opId.trim();
    if (trimmed.isEmpty || trimmed.startsWith('-')) {
      return Future<SyscallResult<ProcessResult>>.value(
        const SyscallResult<ProcessResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_OP_ID',
            message: 'opId must be a non-empty non-flag operation ID.',
            recoverable: true,
          ),
        ),
      );
    }
    return run(
      <String>['op', 'restore', trimmed],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj rebase -s <sourceRev> -d <d1> [-d <d2> ...]` (lock-free) ([D-1805]..[D-1808]).
  Future<SyscallResult<ProcessResult>> rebaseSource({
    required String sourceRev,
    required List<String> destinationRevs,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    if (destinationRevs.isEmpty) {
      return Future<SyscallResult<ProcessResult>>.value(
        const SyscallResult<ProcessResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_REVISION',
            message: 'destinationRevs must not be empty.',
            recoverable: true,
          ),
        ),
      );
    }
    final args = <String>[
      'rebase',
      '-s',
      sourceRev,
      for (final dest in destinationRevs) ...<String>['-d', dest],
    ];
    return run(
      args,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj rebase -r <rev> -d <d1> [-d <d2> ...]` (single-revision move, lock-free) ([D-1805]).
  Future<SyscallResult<ProcessResult>> rebaseRevision({
    required String rev,
    required List<String> destinationRevs,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    if (destinationRevs.isEmpty) {
      return Future<SyscallResult<ProcessResult>>.value(
        const SyscallResult<ProcessResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_REVISION',
            message: 'destinationRevs must not be empty.',
            recoverable: true,
          ),
        ),
      );
    }
    final args = <String>[
      'rebase',
      '-r',
      rev,
      for (final dest in destinationRevs) ...<String>['-d', dest],
    ];
    return run(
      args,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj squash --from <fromRevset> --into <intoRev> (-u | -m <msg>) [-- <paths...>]` (lock-free) ([D-1808]).
  Future<SyscallResult<ProcessResult>> squashRangeInto({
    required String fromRevset,
    required String intoRev,
    List<String> paths = const <String>[],
    String? message,
    bool useDestinationMessage = true,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    final args = <String>[
      'squash',
      '--from',
      fromRevset,
      '--into',
      intoRev,
      if (message != null)
        ...<String>['-m', message]
      else if (useDestinationMessage)
        '-u',
      if (paths.isNotEmpty) ...<String>['--', ...paths],
    ];
    return run(
      args,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Evaluates [JjWorkspaceOps.conflictsJsonTemplate] for [rev] and returns
  /// structured conflict info, optionally projecting paths through
  /// [projectToNamespace] ([D-1805], [D-1806], [D-1910]).
  Future<
      SyscallResult<
          ({
            String changeId,
            String commitId,
            bool hasConflicts,
            List<String> conflictedFiles,
          })>> readConflictedFiles({
    required String rev,
    bool ignoreWorkingCopy = true,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
    VfsNamespace? projectToNamespace,
  }) async {
    final logRes = await logJson(
      revset: rev,
      template: JjWorkspaceOps.conflictsJsonTemplate,
      ignoreWorkingCopy: ignoreWorkingCopy,
      autoUpdateStale: autoUpdateStale,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!logRes.ok) {
      return SyscallResult<
          ({
            String changeId,
            String commitId,
            bool hasConflicts,
            List<String> conflictedFiles,
          })>.failure(logRes.error!);
    }
    final rows = logRes.value!;
    if (rows.isEmpty) {
      return SyscallResult<
          ({
            String changeId,
            String commitId,
            bool hasConflicts,
            List<String> conflictedFiles,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_TARGET_NOT_FOUND',
          message: 'Revision "$rev" matched 0 commits.',
          recoverable: true,
        ),
      );
    }
    if (rows.length > 1) {
      return SyscallResult<
          ({
            String changeId,
            String commitId,
            bool hasConflicts,
            List<String> conflictedFiles,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'AMBIGUOUS_REVISION',
          message:
              'Revision "$rev" matched ${rows.length} commits; expected single revision.',
          recoverable: true,
        ),
      );
    }
    final row = rows.first;
    final changeId = (row['change_id'] as String?)?.trim() ?? '';
    final commitId = (row['commit_id'] as String?)?.trim() ?? '';
    final hasConflicts = row['conflict'] == true;
    final rawFiles =
        row['files'] is List ? row['files'] as List : const <dynamic>[];
    final files = List<String>.unmodifiable(
      JjWorkspaceOps.normalizeConflictedVirtualPaths(
        rawFiles,
        namespace: projectToNamespace,
      ),
    );
    return SyscallResult<
        ({
          String changeId,
          String commitId,
          bool hasConflicts,
          List<String> conflictedFiles,
        })>.success(
      (
        changeId: changeId,
        commitId: commitId,
        hasConflicts: hasConflicts,
        conflictedFiles: files,
      ),
    );
  }

  /// Captures `children(parentRevset)` (or [childrenRevset] when provided)
  /// before running [commandArgs], executes [commandArgs], and resolves the
  /// newly created child short `change_id` via set difference ([D-1910]).
  Future<SyscallResult<String>> runAndDiscoverNewChildChangeId({
    required String parentRevset,
    required List<String> commandArgs,
    String? childrenRevset,
    Set<String> excludeChangeIds = const <String>{},
    String? workingDirectory,
    String? repositoryPath,
    String notFoundReason = 'JJ_EMPTY_STATUS',
    String? commandFailureReason,
  }) async {
    final effectiveChildrenRevset =
        childrenRevset ?? 'children($parentRevset)';
    final beforeRes = await logLines(
      revset: effectiveChildrenRevset,
      template: r'change_id.short(12) ++ "\n"',
      ignoreWorkingCopy: true,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    final beforeIds = beforeRes.ok ? beforeRes.value!.toSet() : <String>{};

    final cmdRes = await run(
      commandArgs,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!cmdRes.ok) {
      if (commandFailureReason != null) {
        return SyscallResult<String>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: commandFailureReason,
            message:
                'jj ${commandArgs.join(' ')} failed: ${cmdRes.error!.message}',
            recoverable: false,
          ),
        );
      }
      return SyscallResult<String>.failure(cmdRes.error!);
    }

    final afterRes = await logLines(
      revset: effectiveChildrenRevset,
      template: r'change_id.short(12) ++ "\n"',
      ignoreWorkingCopy: true,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!afterRes.ok) {
      return SyscallResult<String>.failure(afterRes.error!);
    }

    final newIds = afterRes.value!
        .toSet()
        .difference(beforeIds)
        .difference(excludeChangeIds);
    if (newIds.length != 1) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: notFoundReason,
          message:
              'Expected 1 newly created child under "$parentRevset", found ${newIds.length}.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<String>.success(newIds.single);
  }

  /// Resolves [rev] to exactly one short `change_id` (`ENOENT: [notFoundReason]`
  /// if 0 or command fails, `EINVAL: AMBIGUOUS_REVISION` if >1) ([D-1910]).
  Future<SyscallResult<String>> resolveSingleShortChangeId({
    required String rev,
    String? workingDirectory,
    String? repositoryPath,
    bool ignoreWorkingCopy = true,
    String notFoundReason = 'JJ_TARGET_NOT_FOUND',
  }) async {
    final trimmed = rev.trim();
    if (trimmed.isEmpty || trimmed.startsWith('-')) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message: 'Revision must be a non-empty non-flag expression.',
          recoverable: true,
        ),
      );
    }
    final res = await logLines(
      revset: trimmed,
      template: r'change_id.short(12) ++ "\n"',
      ignoreWorkingCopy: ignoreWorkingCopy,
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: notFoundReason,
          message:
              'Revision "$trimmed" was not found: ${res.error!.message}',
          recoverable: true,
        ),
      );
    }
    final lines = res.value!;
    if (lines.isEmpty) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: notFoundReason,
          message: 'Revision "$trimmed" resolved to 0 commits.',
          recoverable: true,
        ),
      );
    }
    if (lines.length > 1) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'AMBIGUOUS_REVISION',
          message:
              'Revision "$trimmed" resolved to ${lines.length} commits.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<String>.success(lines.first);
  }

  /// Executes [action] and automatically runs `jj op restore <preOpId>` if
  /// [action] throws or returns a result matching [shouldRollback] (default:
  /// `(r) => !r.ok`) ([D-1910]).
  Future<SyscallResult<T>> withOpRestoreRollback<T>({
    required String preOpId,
    required Future<SyscallResult<T>> Function() action,
    bool Function(SyscallResult<T> result)? shouldRollback,
    Future<void> Function()? afterRollback,
    String? workingDirectory,
    String? repositoryPath,
  }) async {
    final predicate = shouldRollback ?? ((SyscallResult<T> r) => !r.ok);

    Future<void> rollback() async {
      await opRestore(
        opId: preOpId,
        workingDirectory: workingDirectory,
        repositoryPath: repositoryPath,
      );
      if (afterRollback != null) {
        try {
          await afterRollback();
        } on Object {
          // Post-rollback refresh is strictly best-effort ([D-2006]).
        }
      }
    }

    try {
      final result = await action();
      if (predicate(result)) {
        await rollback();
      }
      return result;
    } catch (_) {
      await rollback();
      rethrow;
    }
  }

  /// Runs `jj new [parents...] [-m <message>]` (lock-free).
  Future<SyscallResult<ProcessResult>> newWorkingCopy({
    List<String> parents = const <String>[],
    String? message,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    final args = <String>[
      'new',
      ...parents,
      if (message != null) ...<String>['-m', message],
    ];
    return autoUpdateStale
        ? runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
  }

  /// Runs path-scoped `jj commit -m <message> [paths...]` (lock-free).
  Future<SyscallResult<ProcessResult>> commitPaths({
    required String message,
    List<String> paths = const <String>[],
    String? workingDirectory,
    String? repositoryPath,
  }) {
    return run(
      <String>['commit', '-m', message, ...paths],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj squash [-m <message> | -u] [paths...]` (lock-free).
  Future<SyscallResult<ProcessResult>> squashPaths({
    String? message,
    List<String> paths = const <String>[],
    bool useDestinationMessage = false,
    bool autoUpdateStale = false,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    final args = <String>[
      'squash',
      if (message != null) ...<String>['-m', message] else if (useDestinationMessage) '-u',
      ...paths,
    ];
    return autoUpdateStale
        ? runWithAutoUpdateStale(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          )
        : run(
            args,
            workingDirectory: workingDirectory,
            repositoryPath: repositoryPath,
          );
  }

  /// Runs `jj rebase -s <sourceRev> -d <destinationRev>` (lock-free).
  Future<SyscallResult<ProcessResult>> rebase({
    required String sourceRev,
    required String destinationRev,
    String? workingDirectory,
    String? repositoryPath,
  }) {
    return run(
      <String>['rebase', '-s', sourceRev, '-d', destinationRev],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj abandon <revisions...>` (lock-free).
  Future<SyscallResult<ProcessResult>> abandon(
    List<String> revisions, {
    String? workingDirectory,
    String? repositoryPath,
  }) {
    return run(
      <String>['abandon', ...revisions],
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj workspace update-stale` (lock-free).
  Future<SyscallResult<ProcessResult>> updateStale({
    String? workingDirectory,
    String? repositoryPath,
  }) {
    return run(
      JjWorkspaceOps.buildWorkspaceUpdateStaleArgs(),
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj workspace forget <workspaceName>` (lock-free).
  Future<SyscallResult<ProcessResult>> workspaceForget(
    String workspaceName, {
    String? workingDirectory,
    String? repositoryPath,
  }) {
    return run(
      JjWorkspaceOps.buildWorkspaceForgetArgs(workspaceName),
      workingDirectory: workingDirectory,
      repositoryPath: repositoryPath,
    );
  }

  /// Runs `jj git init --colocate` (lock-free).
  Future<SyscallResult<ProcessResult>> gitInitColocated({
    String? workingDirectory,
  }) {
    return run(
      const <String>['git', 'init', '--colocate'],
      workingDirectory: workingDirectory,
    );
  }

  /// Maps a non-zero `jj` exit code and stderr output into a typed [SyscallError].
  static SyscallError mapNonZeroExit({
    required List<String> args,
    required int exitCode,
    required String stderrText,
  }) {
    final lower = stderrText.toLowerCase();
    if (lower.contains('there is no jj repo in')) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'NOT_A_JJ_REPO',
        message: stderrText,
        recoverable: false,
      );
    }
    if (lower.contains("doesn't exist") ||
        lower.contains('no such operation') ||
        lower.contains('failed to resolve') ||
        lower.contains('not found')) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'JJ_TARGET_NOT_FOUND',
        message: stderrText.isEmpty
            ? 'jj ${args.join(' ')} exited with $exitCode.'
            : stderrText,
        recoverable: true,
      );
    }
    if (lower.contains('failed to parse') ||
        lower.contains('invalid') ||
        lower.contains('ambiguous')) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'JJ_INVALID_QUERY',
        message: stderrText.isEmpty
            ? 'jj ${args.join(' ')} failed with exit code $exitCode.'
            : stderrText,
        recoverable: true,
      );
    }
    return SyscallError(
      code: SyscallErrorCode.eio,
      reason: 'JJ_COMMAND_FAILED',
      message: stderrText.isEmpty
          ? 'jj ${args.join(' ')} exited with code $exitCode.'
          : stderrText,
      recoverable: true,
    );
  }

  /// Parses JSON Lines template output from `jj log -T ...`.
  static SyscallResult<List<Map<String, dynamic>>> parseJsonLines(
    String rawStdout,
  ) {
    final commits = <Map<String, dynamic>>[];
    if (rawStdout.trim().isEmpty) {
      return SyscallResult<List<Map<String, dynamic>>>.success(commits);
    }

    for (final line in const LineSplitter().convert(rawStdout)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map<String, dynamic>) {
          return const SyscallResult<List<Map<String, dynamic>>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'JJ_JSON_PARSE_ERROR',
              message: 'Expected JSON object line from jj template output.',
              recoverable: false,
            ),
          );
        }
        commits.add(decoded);
      } on FormatException catch (e) {
        return SyscallResult<List<Map<String, dynamic>>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_JSON_PARSE_ERROR',
            message: 'Failed to parse jj JSON Lines output: ${e.message}',
            recoverable: false,
          ),
        );
      }
    }
    return SyscallResult<List<Map<String, dynamic>>>.success(commits);
  }

  /// Splits [rawStdout] into trimmed non-empty lines.
  static List<String> parseNonEmptyLines(String rawStdout) {
    return const LineSplitter()
        .convert(rawStdout)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);
  }

  /// Parses `jj diff --summary` output lines into `{status, path}` maps.
  static List<Map<String, String>> parseDiffSummary(String summaryText) {
    if (summaryText.trim().isEmpty) {
      return const <Map<String, String>>[];
    }
    final files = <Map<String, String>>[];
    for (final line in const LineSplitter().convert(summaryText)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final spaceIdx = trimmed.indexOf(RegExp(r'\s+'));
      if (spaceIdx <= 0) {
        files.add(<String, String>{'status': '?', 'path': trimmed});
      } else {
        files.add(<String, String>{
          'status': trimmed.substring(0, spaceIdx),
          'path': trimmed.substring(spaceIdx).trim(),
        });
      }
    }
    return files;
  }

  /// Parses rename expressions from `jj diff --summary` (e.g. `a/{b => c}.dart` or `old => new`).
  static ({String oldPath, String newPath}) parseSummaryRename(String raw) {
    final arrowIdx = raw.indexOf(' => ');
    if (arrowIdx < 0) {
      return (oldPath: raw, newPath: raw);
    }
    final openBrace = raw.indexOf('{');
    final closeBrace = raw.indexOf('}', arrowIdx);
    if (openBrace >= 0 && openBrace < arrowIdx && closeBrace > arrowIdx) {
      final prefix = raw.substring(0, openBrace);
      final suffix = raw.substring(closeBrace + 1);
      final inner = raw.substring(openBrace + 1, closeBrace);
      final parts = inner.split(' => ');
      if (parts.length == 2) {
        return (
          oldPath: '$prefix${parts[0]}$suffix',
          newPath: '$prefix${parts[1]}$suffix',
        );
      }
    }
    final oldPart = raw.substring(0, arrowIdx).trim();
    final newPart = raw.substring(arrowIdx + 4).trim();
    return (oldPath: oldPart, newPath: newPart);
  }
}
