import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../jj/jj_driver.dart';

/// Driver for `sys_persona_bootstrap_commit` initializing an uninitialized Bot Home ([D-812], `TA-07`).
///
/// Enforces:
/// - Default persona (`personaId == 'default'`) only; sub-personas are rejected with `EPERM`.
/// - Single-shot re-entry guard (`_committed || SOUL.md exists`) so even a second call in the
///   same LLM turn is deterministically rejected with `EPERM: BOOTSTRAP_ALREADY_COMPLETED`.
/// - Atomic file creation and `[genesis:default]` `jj` snapshot commit inside the injected [JjDriver] mutex.
class BootstrapCommitDriver {
  BootstrapCommitDriver({
    required this.agentHomeDir,
    required this.personaId,
    required this.jjDriver,
    this.onCommitted,
  });

  static const int maxSoulChars = 8000;
  static const int maxAgentsChars = 16000;
  static const int maxMemoryChars = 12000;
  static const int maxWorkspaceChars = 12000;

  static const String genesisCommitDescription =
      '[genesis:default] Initialize partner bot persona';

  final String agentHomeDir;
  final String personaId;
  final JjDriver jjDriver;
  final void Function()? onCommitted;

  bool _committed = false;

  /// Whether bootstrap has already been committed by this driver instance.
  bool get isCommitted => _committed;

  /// Validates and atomically writes initial persona files and records `[genesis:default]` in `jj`.
  Future<SyscallResult<Map<String, dynamic>>> commitBootstrap({
    required String soulMarkdown,
    required String agentsMarkdown,
    required String memoryMarkdown,
    String? workspaceMarkdown,
  }) async {
    // 1. Sub-persona & re-entry guard (highest priority, TA-07).
    if (personaId != 'default') {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'BOOTSTRAP_ONLY_FOR_DEFAULT_PERSONA',
          message:
              'sys_persona_bootstrap_commit is only permitted for the default persona.',
          recoverable: false,
        ),
      );
    }

    final soulFile = File(p.join(agentHomeDir, 'SOUL.md'));
    if (_committed || soulFile.existsSync()) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'BOOTSTRAP_ALREADY_COMPLETED',
          message:
              'Bot Home is already initialized (SOUL.md exists or bootstrap already committed).',
          recoverable: false,
        ),
      );
    }

    // 2. Content validation before touching disk.
    final validationErr = _validateContent(
      soulMarkdown: soulMarkdown,
      agentsMarkdown: agentsMarkdown,
      memoryMarkdown: memoryMarkdown,
      workspaceMarkdown: workspaceMarkdown,
    );
    if (validationErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(validationErr);
    }

    // 3. Atomic writes + [genesis:default] jj commit under shared JjDriver mutex.
    return jjDriver.runSerialized(() async {
      if (_committed || soulFile.existsSync()) {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'BOOTSTRAP_ALREADY_COMPLETED',
            message:
                'Bot Home is already initialized (SOUL.md exists or bootstrap already committed).',
            recoverable: false,
          ),
        );
      }

      final createdFiles = <String>[];
      await _writeFileAtomic(
        p.join(agentHomeDir, 'SOUL.md'),
        '${soulMarkdown.trim()}\n',
      );
      createdFiles.add('SOUL.md');

      await _writeFileAtomic(
        p.join(agentHomeDir, 'AGENTS.md'),
        '${agentsMarkdown.trim()}\n',
      );
      createdFiles.add('AGENTS.md');

      await _writeFileAtomic(
        p.join(agentHomeDir, 'MEMORY.md'),
        '${memoryMarkdown.trim()}\n',
      );
      createdFiles.add('MEMORY.md');

      if (workspaceMarkdown != null && workspaceMarkdown.trim().isNotEmpty) {
        await _writeFileAtomic(
          p.join(agentHomeDir, 'WORKSPACE.md'),
          '${workspaceMarkdown.trim()}\n',
        );
        createdFiles.add('WORKSPACE.md');
      }

      final env = JjDriver.buildNonInteractiveEnvironment();
      final descProc = await Process.run(
        jjDriver.jjExecutable,
        <String>['--no-pager', 'describe', '-m', genesisCommitDescription],
        workingDirectory: agentHomeDir,
        runInShell: false,
        environment: env,
      );
      if (descProc.exitCode != 0) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_GENESIS_DESCRIBE_FAILED',
            message:
                'jj describe failed for genesis commit: ${descProc.stderr}',
            recoverable: false,
          ),
        );
      }

      final idProc = await Process.run(
        jjDriver.jjExecutable,
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: agentHomeDir,
        runInShell: false,
        environment: env,
      );
      final genesisChangeId =
          idProc.exitCode == 0 ? (idProc.stdout as String).trim() : null;

      final newProc = await Process.run(
        jjDriver.jjExecutable,
        const <String>['--no-pager', 'new', '-m', 'agent-os: working change'],
        workingDirectory: agentHomeDir,
        runInShell: false,
        environment: env,
      );
      if (newProc.exitCode != 0) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_GENESIS_NEW_FAILED',
            message:
                'jj new failed after genesis commit: ${newProc.stderr}',
            recoverable: false,
          ),
        );
      }

      _committed = true;
      onCommitted?.call();

      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'status': 'committed',
        'personaId': 'default',
        'createdFiles': createdFiles,
        'genesisChangeId':
            (genesisChangeId == null || genesisChangeId.isEmpty)
                ? null
                : genesisChangeId,
        'commitDescription': genesisCommitDescription,
      });
    });
  }

  /// Registers `sys_persona_bootstrap_commit` on [gate].
  void registerSyscall(SyscallGate gate) {
    gate.registerSyscall(buildSyscallDefinition());
  }

  /// Builds the [SyscallDefinition] for `sys_persona_bootstrap_commit` ([D-812]).
  SyscallDefinition buildSyscallDefinition() {
    return SyscallDefinition(
      name: 'sys_persona_bootstrap_commit',
      requiredRight: CapRight.writeCow,
      kind: 'edit',
      applyIoCap: false,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      handler: (exec) {
        final soul = exec.args['soulMarkdown'];
        final agents = exec.args['agentsMarkdown'];
        final memory = exec.args['memoryMarkdown'];
        final workspace = exec.args['workspaceMarkdown'];
        if (soul is! String || agents is! String || memory is! String) {
          return Future<SyscallResult<Map<String, dynamic>>>.value(
            const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_BOOTSTRAP_CONTENT',
                message:
                    'Arguments "soulMarkdown", "agentsMarkdown", and "memoryMarkdown" must be strings.',
                recoverable: true,
              ),
            ),
          );
        }
        if (workspace != null && workspace is! String) {
          return Future<SyscallResult<Map<String, dynamic>>>.value(
            const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_BOOTSTRAP_CONTENT',
                message:
                    'Argument "workspaceMarkdown" must be a string when provided.',
                recoverable: true,
              ),
            ),
          );
        }
        return commitBootstrap(
          soulMarkdown: soul,
          agentsMarkdown: agents,
          memoryMarkdown: memory,
          workspaceMarkdown: workspace as String?,
        );
      },
    );
  }

  /// Canonical tool schema for `sys_persona_bootstrap_commit` ([D-812]).
  static SyscallToolSchema toolSchema() {
    return SyscallToolSchema(
      name: 'sys_persona_bootstrap_commit',
      description:
          'Commit the initial SOUL.md, AGENTS.md, MEMORY.md (and optional WORKSPACE.md) to initialize a new partner Bot Home.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'soulMarkdown': <String, dynamic>{
            'type': 'string',
            'description': 'Persona identity and tone (max 8,000 chars).',
          },
          'agentsMarkdown': <String, dynamic>{
            'type': 'string',
            'description': 'Role instructions and principles (max 16,000 chars).',
          },
          'memoryMarkdown': <String, dynamic>{
            'type': 'string',
            'description': 'Initial episodic memory notes (max 12,000 chars).',
          },
          'workspaceMarkdown': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional workspace-wide conventions (max 12,000 chars).',
          },
        },
        'required': <String>[
          'soulMarkdown',
          'agentsMarkdown',
          'memoryMarkdown',
        ],
      },
    );
  }

  static SyscallError? _validateContent({
    required String soulMarkdown,
    required String agentsMarkdown,
    required String memoryMarkdown,
    String? workspaceMarkdown,
  }) {
    SyscallError? checkRequired(String field, String value, int maxChars) {
      if (value.contains('\u0000')) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BOOTSTRAP_CONTENT',
          message: 'Field "$field" contains NUL bytes.',
          recoverable: true,
        );
      }
      final trimmed = value.trim();
      if (trimmed.isEmpty) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BOOTSTRAP_CONTENT',
          message: 'Field "$field" must not be empty.',
          recoverable: true,
        );
      }
      if (trimmed.length > maxChars) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BOOTSTRAP_CONTENT',
          message:
              'Field "$field" exceeds the $maxChars-character limit (got ${trimmed.length}).',
          recoverable: true,
        );
      }
      return null;
    }

    final soulErr = checkRequired('soulMarkdown', soulMarkdown, maxSoulChars);
    if (soulErr != null) {
      return soulErr;
    }
    final agentsErr =
        checkRequired('agentsMarkdown', agentsMarkdown, maxAgentsChars);
    if (agentsErr != null) {
      return agentsErr;
    }
    final memErr =
        checkRequired('memoryMarkdown', memoryMarkdown, maxMemoryChars);
    if (memErr != null) {
      return memErr;
    }
    if (workspaceMarkdown != null) {
      if (workspaceMarkdown.contains('\u0000')) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BOOTSTRAP_CONTENT',
          message: 'Field "workspaceMarkdown" contains NUL bytes.',
          recoverable: true,
        );
      }
      if (workspaceMarkdown.trim().length > maxWorkspaceChars) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BOOTSTRAP_CONTENT',
          message:
              'Field "workspaceMarkdown" exceeds the $maxWorkspaceChars-character limit (got ${workspaceMarkdown.trim().length}).',
          recoverable: true,
        );
      }
    }
    return null;
  }

  static Future<void> _writeFileAtomic(String targetPath, String content) async {
    final file = File(targetPath);
    await file.parent.create(recursive: true);
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    await tmpFile.writeAsString(content, flush: true);
    await tmpFile.rename(targetPath);
  }
}
