import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';

import '../common/utf8_text_guard.dart';

/// Kernel syscall driver for `sys_skill_list` (#23) and `sys_skill_read` (#24) ([D-202], [D-204], [D-219], [D-1911]).
class SkillSyscallDriver {
  const SkillSyscallDriver();

  /// Lists mounted skills visible to the calling process's [CapabilityTable] and [VfsNamespace].
  Future<SyscallResult<Map<String, dynamic>>> listSkills({
    required CapabilityTable cspace,
    required VfsNamespace namespace,
  }) async {
    final registry = namespace.skillsMount;
    if (registry == null) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SKILLS_NOT_MOUNTED',
          message: '/skills is not mounted in this namespace.',
          recoverable: false,
        ),
      );
    }

    final accessible = registry.listAccessibleBy(cspace, namespace);
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'skills': accessible.map((s) => s.toSummaryJson()).toList(growable: false),
      'totalCount': accessible.length,
    });
  }

  /// Reads the full UTF-8 content of a mounted skill after CSpace & real-path validation ([D-204], [D-219]).
  Future<SyscallResult<Map<String, dynamic>>> readSkill({
    required String name,
    required CapabilityTable cspace,
    required VfsNamespace namespace,
  }) async {
    final registry = namespace.skillsMount;
    if (registry == null) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SKILLS_NOT_MOUNTED',
          message: '/skills is not mounted in this namespace.',
          recoverable: false,
        ),
      );
    }

    final trimmedName = name.trim();
    if (!SkillRegistry.isValidSkillName(trimmedName)) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_NAME',
          message: 'Invalid skill name "$name".',
          recoverable: true,
        ),
      );
    }

    final manifest = registry.lookup(trimmedName);
    if (manifest == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SKILL_NOT_FOUND',
          message: 'Skill "$trimmedName" is not mounted under /skills.',
          recoverable: true,
          hint: 'Call sys_skill_list to inspect available skills.',
        ),
      );
    }

    // Enforce CSpace matching without ever escalating caller capabilities.
    final accessErr = registry.checkAccess(cspace, namespace, manifest);
    if (accessErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(accessErr);
    }

    final sortedCaps = manifest.requiredCapabilities.map((r) => r.name).toList()
      ..sort();

    // Run-local snapshot consistency ([D-806] §5.3): return load-time snapshot
    // even if host SKILL.md was edited or deleted mid-run.
    if (manifest.snapshotContent != null && manifest.snapshotSha256 != null) {
      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'name': manifest.name,
        'description': manifest.description,
        'virtualPath': manifest.virtualPath,
        'maturity': manifest.maturity.wireValue,
        'scope': manifest.scope.wireValue,
        'version': manifest.version,
        'sha256': manifest.snapshotSha256!,
        'modifiedUtc': (manifest.snapshotModifiedUtc ??
                DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
            .toUtc()
            .toIso8601String(),
        'byteLength': manifest.snapshotByteLength ??
            utf8.encode(manifest.snapshotContent!).length,
        'requiredCapabilities': sortedCaps,
        'content': manifest.snapshotContent!,
      });
    }

    // Re-verify real-path & symlink boundary at read time ([D-204] §3.2(2)).
    final resolvedResult = namespace.resolveVirtualPath(
      manifest.virtualPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(resolvedResult.error!);
    }
    final resolved = resolvedResult.value!;

    final entityType =
        FileSystemEntity.typeSync(resolved.hostPath, followLinks: true);
    if (entityType == FileSystemEntityType.notFound) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SKILL_FILE_NOT_FOUND',
          message:
              'Skill file "${manifest.virtualPath}" no longer exists on host.',
          recoverable: true,
        ),
      );
    }
    if (entityType != FileSystemEntityType.file) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_REGULAR_FILE',
          message: 'Skill path "${manifest.virtualPath}" is not a regular file.',
          recoverable: true,
        ),
      );
    }

    final List<int> bytes;
    final FileStat stat;
    try {
      final file = File(resolved.hostPath);
      stat = await file.stat();
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'SKILL_READ_FAILED',
          message: 'Failed to read skill "${manifest.name}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (Utf8TextGuard.containsNulByte(bytes)) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message: 'Skill file "${manifest.virtualPath}" appears to be binary.',
          recoverable: true,
        ),
      );
    }

    final String decoded;
    try {
      decoded = Utf8TextGuard.decodeStrictUtf8OrThrow(
        bytes,
        rejectNulByte: false,
      );
    } on FormatException {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message:
              'Skill file "${manifest.virtualPath}" is not valid UTF-8 text.',
          recoverable: true,
        ),
      );
    }

    final fileSha256 = sha256.convert(bytes).toString();

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'name': manifest.name,
      'description': manifest.description,
      'virtualPath': manifest.virtualPath,
      'maturity': manifest.maturity.wireValue,
      'scope': manifest.scope.wireValue,
      'version': manifest.version,
      'sha256': fileSha256,
      'modifiedUtc': stat.modified.toUtc().toIso8601String(),
      'byteLength': bytes.length,
      'requiredCapabilities': sortedCaps,
      'content': decoded,
    });
  }

  /// Registers `sys_skill_list` and `sys_skill_read` on [gate].
  void registerSyscalls(SyscallGate gate) {
    for (final def in buildSyscallDefinitions()) {
      gate.registerSyscall(def);
    }
  }

  /// Builds [SyscallDefinition] entries for `sys_skill_list` and `sys_skill_read` ([D-202], [D-219]).
  List<SyscallDefinition> buildSyscallDefinitions() {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_skill_list',
        requiredRight: CapRight.read,
        kind: 'read',
        applyIoCap: false,
        checkPreconditions: (pcb, _) async {
          if (!pcb.namespace.isSkillsMounted) {
            return const SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'SKILLS_NOT_MOUNTED',
              message: '/skills is not mounted in this namespace.',
              recoverable: false,
            );
          }
          return null;
        },
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => listSkills(
          cspace: exec.pcb.cspace,
          namespace: exec.pcb.namespace,
        ),
      ),
      SyscallDefinition(
        name: 'sys_skill_read',
        requiredRight: CapRight.read,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['content'],
        validateArgs: _validateSkillReadArgs,
        checkPreconditions: (pcb, args) async {
          if (!pcb.namespace.isSkillsMounted) {
            return const SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'SKILLS_NOT_MOUNTED',
              message: '/skills is not mounted in this namespace.',
              recoverable: false,
            );
          }
          final rawName = (args['name'] as String).trim();
          if (!SkillRegistry.isValidSkillName(rawName)) {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_SKILL_NAME',
              message: 'Invalid skill name "$rawName".',
              recoverable: true,
            );
          }
          final manifest = pcb.namespace.skillsMount!.lookup(rawName);
          if (manifest != null) {
            final accessErr = pcb.namespace.skillsMount!.checkAccess(
              pcb.cspace,
              pcb.namespace,
              manifest,
            );
            if (accessErr != null) {
              return accessErr;
            }
          }
          return null;
        },
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => readSkill(
          name: exec.args['name'] as String,
          cspace: exec.pcb.cspace,
          namespace: exec.pcb.namespace,
        ),
      ),
    ];
  }

  /// Returns canonical tool schemas for `sys_skill_list` and `sys_skill_read` ([D-202], [D-219]).
  static List<SyscallToolSchema> toolSchemas() {
    return <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_skill_list',
        description:
            'List read-only external SKILL.md packages mounted under /skills that are permitted for this process.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
      ),
      SyscallToolSchema(
        name: 'sys_skill_read',
        description:
            'Read the full UTF-8 Markdown content of a mounted skill under /skills/<name>/SKILL.md on demand.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{
              'type': 'string',
              'description':
                  'Skill identifier returned by sys_skill_list (e.g. "jj-stacked-workflow").',
            },
          },
          'required': <String>['name'],
        },
      ),
    ];
  }

  static SyscallError? _validateSkillReadArgs(Map<String, dynamic> args) {
    final name = args['name'];
    if (name is! String || name.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGS',
        message: 'Argument "name" must be a non-empty skill identifier string.',
        recoverable: true,
      );
    }
    return null;
  }
}
