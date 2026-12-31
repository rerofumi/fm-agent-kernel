import 'package:agent_kernel/agent_kernel.dart';

import 'cas_file_editor.dart';

/// Operation contract consumed by [FsSyscalls] so syscall builders stay decoupled from `HostFsDriver` ([D-1308]).
abstract interface class FsSyscallHost {
  Future<SyscallResult<Map<String, dynamic>>> readLines({
    required String path,
    int? startLine,
    int? endLine,
    VfsNamespace? namespaceOverride,
    CapabilityTable? cspace,
    String? callerSessionId,
  });

  Future<SyscallResult<Map<String, dynamic>>> glob({
    required String pattern,
    String? subpath,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  });

  Future<SyscallResult<Map<String, dynamic>>> grep({
    required String pattern,
    String? subpath,
    bool isRegex = false,
    bool caseSensitive = true,
    String? includeGlob,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
    String? callerSessionId,
  });

  Future<SyscallResult<Map<String, dynamic>>> editBlock({
    required String path,
    required String expectedSha256,
    required String oldBlock,
    required String newBlock,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  });

  Future<SyscallResult<Map<String, dynamic>>> writeFile({
    required String path,
    required String content,
    String? expectedSha256,
    bool createOnly = false,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  });

  SyscallError? checkReadPathPrecondition(
    String rawPath, {
    VfsNamespace? effectiveNamespace,
    CapabilityTable? cspace,
  });

  SyscallError? checkWritePathPrecondition(
    String rawPath, {
    VfsNamespace? effectiveNamespace,
  });
}

/// Syscall definition builders, tool schemas, and [SyscallArgsReader]-backed validators for HostFS syscalls ([D-1308], [D-1314]).
final class FsSyscalls {
  const FsSyscalls._();

  /// Builds all Read-Only and CAS Write VFS [SyscallDefinition] entries ([D-012], [D-013]).
  static List<SyscallDefinition> buildAllSyscallDefinitions(
    FsSyscallHost host,
  ) {
    return <SyscallDefinition>[
      ...buildReadSyscallDefinitions(host),
      ...buildWriteSyscallDefinitions(host),
    ];
  }

  /// Builds [SyscallDefinition] entries for Read-Only VFS syscalls (`sys_read_lines`, `sys_glob`, `sys_grep`).
  static List<SyscallDefinition> buildReadSyscallDefinitions(
    FsSyscallHost host,
  ) {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_read_lines',
        requiredRight: CapRight.read,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['content'],
        validateArgs: validateReadLinesArgs,
        checkPreconditions: (pcb, args) async => host.checkReadPathPrecondition(
          args['path'] as String,
          effectiveNamespace: pcb.namespace,
          cspace: pcb.cspace,
        ),
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.readLines(
            path: r.requireString('path', trim: false),
            startLine: r.optionalInt('startLine'),
            endLine: r.optionalInt('endLine'),
            namespaceOverride: exec.pcb.namespace,
            cspace: exec.pcb.cspace,
            callerSessionId: exec.context.sessionId,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_glob',
        requiredRight: CapRight.read,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['matches'],
        validateArgs: validateGlobArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.glob(
            pattern: r.requireString('pattern', trim: false),
            subpath: r.optionalString('subpath', trim: false),
            namespaceOverride: exec.pcb.namespace,
            callerPcb: exec.pcb,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_grep',
        requiredRight: CapRight.read,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['matches'],
        validateArgs: validateGrepArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.grep(
            pattern: r.requireString('pattern', trim: false),
            subpath: r.optionalString('subpath', trim: false),
            isRegex: r.optionalBool('isRegex', defaultValue: false),
            caseSensitive: r.optionalBool('caseSensitive', defaultValue: true),
            includeGlob: r.optionalString('includeGlob', trim: false),
            namespaceOverride: exec.pcb.namespace,
            callerPcb: exec.pcb,
            callerSessionId: exec.context.sessionId,
          );
        }),
      ),
    ];
  }

  /// Builds [SyscallDefinition] entries for CAS Write VFS syscalls (`sys_edit_block`, `sys_write_file`).
  static List<SyscallDefinition> buildWriteSyscallDefinitions(
    FsSyscallHost host,
  ) {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_edit_block',
        requiredRight: CapRight.writeCow,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateEditBlockArgs,
        checkPreconditions: (pcb, args) async =>
            host.checkWritePathPrecondition(
          args['path'] as String,
          effectiveNamespace: pcb.namespace,
        ),
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.editBlock(
            path: r.requireString('path', trim: false),
            expectedSha256: r.requireString(
              'expectedSha256',
              trim: false,
              reason: 'INVALID_SHA256',
            ),
            oldBlock: r.requireString(
              'oldBlock',
              trim: false,
              reason: 'EMPTY_OLD_BLOCK',
            ),
            newBlock: r.requireString('newBlock', trim: false, allowEmpty: true),
            namespaceOverride: exec.pcb.namespace,
            callerPcb: exec.pcb,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_write_file',
        requiredRight: CapRight.writeCow,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateWriteFileArgs,
        checkPreconditions: (pcb, args) async =>
            host.checkWritePathPrecondition(
          args['path'] as String,
          effectiveNamespace: pcb.namespace,
        ),
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.writeFile(
            path: r.requireString('path', trim: false),
            content: r.requireString('content', trim: false, allowEmpty: true),
            expectedSha256: r.optionalString(
              'expectedSha256',
              trim: false,
              reason: 'INVALID_SHA256',
            ),
            createOnly: r.optionalBool('createOnly', defaultValue: false),
            namespaceOverride: exec.pcb.namespace,
            callerPcb: exec.pcb,
          );
        }),
      ),
    ];
  }

  /// Returns canonical tool schemas for all Read-Only and CAS Write VFS syscalls ([D-012], [D-013]).
  static List<SyscallToolSchema> allToolSchemas() {
    return <SyscallToolSchema>[
      ...readToolSchemas(),
      ...writeToolSchemas(),
    ];
  }

  /// Returns canonical tool schemas for `sys_read_lines`, `sys_glob`, and `sys_grep`.
  static List<SyscallToolSchema> readToolSchemas() {
    return <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_read_lines',
        description:
            'Read a 1-based line slice of a UTF-8 file inside /workspace, returning exact text plus whole-file sha256 and totalLines.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'path': <String, dynamic>{
              'type': 'string',
              'description':
                  'Virtual path under /workspace (e.g. /workspace/lib/main.dart).',
            },
            'startLine': <String, dynamic>{
              'type': 'integer',
              'description': '1-based start line (default 1).',
            },
            'endLine': <String, dynamic>{
              'type': 'integer',
              'description':
                  '1-based inclusive end line (default startLine + 199).',
            },
          },
          'required': <String>['path'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_glob',
        description:
            'Find files matching a glob pattern inside /workspace. Protected paths (.jj, .git, .agent_os, .env*) are skipped.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'pattern': <String, dynamic>{
              'type': 'string',
              'description': 'Glob pattern such as "lib/**/*.dart".',
            },
            'subpath': <String, dynamic>{
              'type': 'string',
              'description': 'Base directory under /workspace (default /workspace).',
            },
          },
          'required': <String>['pattern'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_grep',
        description:
            'Search UTF-8 text files under /workspace for a substring or regular expression.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'pattern': <String, dynamic>{
              'type': 'string',
              'description': 'Text or regex pattern to search for.',
            },
            'subpath': <String, dynamic>{
              'type': 'string',
              'description':
                  'Directory or file under /workspace (default /workspace).',
            },
            'isRegex': <String, dynamic>{
              'type': 'boolean',
              'description':
                  'Treat pattern as regular expression (default false).',
            },
            'caseSensitive': <String, dynamic>{
              'type': 'boolean',
              'description': 'Case-sensitive search (default true).',
            },
            'includeGlob': <String, dynamic>{
              'type': 'string',
              'description': 'Optional glob filter (e.g. "*.dart").',
            },
          },
          'required': <String>['pattern'],
        },
      ),
    ];
  }

  /// Returns canonical tool schemas for `sys_edit_block` and `sys_write_file`.
  static List<SyscallToolSchema> writeToolSchemas() {
    return <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_edit_block',
        description:
            'Replace a unique block of text in an existing file inside /workspace after verifying whole-file SHA-256 (CAS).',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'path': <String, dynamic>{
              'type': 'string',
              'description': 'Virtual path under /workspace.',
            },
            'expectedSha256': <String, dynamic>{
              'type': 'string',
              'description':
                  '64-character lowercase/uppercase hex SHA-256 digest from sys_read_lines or previous edit.',
            },
            'oldBlock': <String, dynamic>{
              'type': 'string',
              'description':
                  'Exact non-empty text block to replace (must match uniquely).',
            },
            'newBlock': <String, dynamic>{
              'type': 'string',
              'description':
                  'Replacement text block (may be empty to delete oldBlock).',
            },
          },
          'required': <String>['path', 'expectedSha256', 'oldBlock', 'newBlock'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_write_file',
        description:
            'Create a new file or overwrite an existing file in /workspace with mandatory CAS SHA-256 verification for existing files.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'path': <String, dynamic>{
              'type': 'string',
              'description': 'Virtual path under /workspace.',
            },
            'content': <String, dynamic>{
              'type': 'string',
              'description': 'Complete UTF-8 text content to write.',
            },
            'expectedSha256': <String, dynamic>{
              'type': 'string',
              'description':
                  'Required 64-character hex SHA-256 when overwriting an existing file; omit when creating a new file.',
            },
            'createOnly': <String, dynamic>{
              'type': 'boolean',
              'description':
                  'When true, strictly requires the target file not to exist (default false).',
            },
          },
          'required': <String>['path', 'content'],
        },
      ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Typed argument validators via SyscallArgsReader ([D-1314])
  // ---------------------------------------------------------------------------

  static SyscallError? validateReadLinesArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.requireString(
        'path',
        trim: true,
        allowEmpty: false,
        message: 'Argument "path" must be a non-empty string.',
      );
      final start = r.optionalInt(
        'startLine',
        message: 'Argument "startLine" must be an integer.',
      );
      final end = r.optionalInt(
        'endLine',
        message: 'Argument "endLine" must be an integer.',
      );
      final effectiveStart = start ?? 1;
      final effectiveEnd = end ?? (effectiveStart + 199);
      if (effectiveStart < 1 || effectiveEnd < effectiveStart) {
        throw SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_LINE_RANGE',
            message:
                'Invalid line range: startLine=$effectiveStart, endLine=$effectiveEnd.',
            recoverable: true,
          ),
        );
      }
    });
  }

  static SyscallError? validateGlobArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.requireString(
        'pattern',
        trim: true,
        allowEmpty: false,
        message: 'Argument "pattern" must be a non-empty string.',
      );
      r.optionalString(
        'subpath',
        trim: false,
        message: 'Argument "subpath" must be a string.',
      );
    });
  }

  static SyscallError? validateGrepArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.requireString(
        'pattern',
        trim: false,
        allowEmpty: false,
        message: 'Argument "pattern" must be a non-empty string.',
      );
      r.optionalString(
        'subpath',
        trim: false,
        message: 'Argument "subpath" must be a string.',
      );
      r.optionalBool(
        'isRegex',
        defaultValue: false,
        message: 'Argument "isRegex" must be a boolean.',
      );
      r.optionalBool(
        'caseSensitive',
        defaultValue: true,
        message: 'Argument "caseSensitive" must be a boolean.',
      );
      r.optionalString(
        'includeGlob',
        trim: false,
        message: 'Argument "includeGlob" must be a string.',
      );
    });
  }

  static SyscallError? validateEditBlockArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.requireString(
        'path',
        trim: true,
        allowEmpty: false,
        message: 'Argument "path" must be a non-empty string.',
      );
      final expectedSha256 = r.requireString(
        'expectedSha256',
        trim: true,
        allowEmpty: false,
        reason: 'INVALID_SHA256',
        message:
            'Argument "expectedSha256" must be a 64-character hex SHA-256 digest.',
      );
      if (!CasFileEditor.isValidSha256(expectedSha256)) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SHA256',
            message:
                'Argument "expectedSha256" must be a 64-character hex SHA-256 digest.',
            recoverable: true,
          ),
        );
      }
      r.requireString(
        'oldBlock',
        trim: false,
        allowEmpty: false,
        reason: 'EMPTY_OLD_BLOCK',
        message: 'Argument "oldBlock" must be a non-empty string.',
      );
      r.requireString(
        'newBlock',
        trim: false,
        allowEmpty: true,
        message: 'Argument "newBlock" must be a string.',
      );
    });
  }

  static SyscallError? validateWriteFileArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.requireString(
        'path',
        trim: true,
        allowEmpty: false,
        message: 'Argument "path" must be a non-empty string.',
      );
      r.requireString(
        'content',
        trim: false,
        allowEmpty: true,
        message: 'Argument "content" must be a string.',
      );
      final expectedSha256 = r.optionalString(
        'expectedSha256',
        trim: true,
        reason: 'INVALID_SHA256',
        message:
            'Argument "expectedSha256" must be a 64-character hex SHA-256 digest when provided.',
      );
      if (expectedSha256 != null &&
          !CasFileEditor.isValidSha256(expectedSha256)) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SHA256',
            message:
                'Argument "expectedSha256" must be a 64-character hex SHA-256 digest when provided.',
            recoverable: true,
          ),
        );
      }
      r.optionalBool(
        'createOnly',
        defaultValue: false,
        message: 'Argument "createOnly" must be a boolean.',
      );
    });
  }
}
