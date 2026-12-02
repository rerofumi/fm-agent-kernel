import 'package:agent_kernel/agent_kernel.dart';

import 'jj_tx_manager.dart';

/// Operation contract consumed by [JjSyscalls] so syscall builders stay decoupled from `JjDriver` internals ([D-1307]).
abstract interface class JjSyscallHost {
  Future<SyscallResult<Map<String, dynamic>>> status({
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  });

  Future<SyscallResult<Map<String, dynamic>>> log({
    String revset = '::@ | @-',
    int limit = 20,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  });

  Future<SyscallResult<Map<String, dynamic>>> diff({
    String rev = '@',
    List<String>? paths,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    VfsNamespace? namespaceOverride,
    String? repositoryPath,
  });

  Future<SyscallResult<Map<String, dynamic>>> inspectConflictsNonDestructive({
    String rev = '@',
    VfsNamespace? namespaceOverride,
    String? repositoryPath,
  });

  Future<SyscallResult<Map<String, dynamic>>> txBegin({String? description});

  Future<SyscallResult<Map<String, dynamic>>> txDescribe({
    required String message,
  });

  Future<ApprovalPreview?> buildSquashApprovalPreview(
    SyscallHookContext context,
  );

  Future<SyscallResult<Map<String, dynamic>>> txSquash({String? message});

  Future<SyscallResult<Map<String, dynamic>>> mergeChanges({
    required List<String> changeIds,
    String? message,
    VfsNamespace? namespaceOverride,
  });

  Future<SyscallResult<Map<String, dynamic>>> integrateIntoWorkingChange({
    String sourceRev = '@',
    List<String>? abandonChangeIds,
    Set<String> protectedChangeIds = const <String>{},
    VfsNamespace? namespaceOverride,
  });

  Future<SyscallResult<Map<String, dynamic>>> txRollback({String? targetOpId});
}

/// Syscall definition builders, tool schemas, and [SyscallArgsReader]-backed validators for Jujutsu syscalls ([D-1307], [D-1314]).
final class JjSyscalls {
  const JjSyscalls._();

  static bool _shouldForceIgnoreWc(ProcessControlBlock pcb) =>
      pcb.ring == ProtectionRing.ring3 ||
      (pcb.profile?.forcesVcsIgnoreWorkingCopy ?? false);

  /// Builds all Read-Only and CoW transaction [SyscallDefinition] entries ([D-014], [D-015]).
  static List<SyscallDefinition> buildAllSyscallDefinitions(
    JjSyscallHost host,
  ) {
    return <SyscallDefinition>[
      ...buildReadSyscallDefinitions(host),
      ...buildTxSyscallDefinitions(host),
    ];
  }

  /// Builds [SyscallDefinition] entries for Read-Only Jujutsu syscalls ([D-002], [D-006], [D-014], [D-204]).
  static List<SyscallDefinition> buildReadSyscallDefinitions(
    JjSyscallHost host,
  ) {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_jj_status',
        requiredRight: CapRight.vcsRead,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['summary'],
        validateArgs: validateStatusArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.status(
            atOp: r.optionalString('atOp', trim: false),
            forceIgnoreWorkingCopy: _shouldForceIgnoreWc(exec.pcb),
            repositoryPath: exec.pcb.jjWorkspaceRoot,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_jj_log',
        requiredRight: CapRight.vcsRead,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['commits'],
        validateArgs: validateLogArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.log(
            revset: r.optionalString('revset', trim: false) ?? '::@ | @-',
            limit: r.optionalInt('limit', min: 1, max: 500) ?? 20,
            atOp: r.optionalString('atOp', trim: false),
            forceIgnoreWorkingCopy: _shouldForceIgnoreWc(exec.pcb),
            repositoryPath: exec.pcb.jjWorkspaceRoot,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_jj_diff',
        requiredRight: CapRight.vcsRead,
        kind: 'read',
        applyIoCap: true,
        cappedTextFields: const <String>['diff'],
        validateArgs: validateDiffArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.diff(
            rev: r.optionalString('rev', trim: false) ?? '@',
            paths: r.optionalStringList('paths'),
            atOp: r.optionalString('atOp', trim: false),
            forceIgnoreWorkingCopy: _shouldForceIgnoreWc(exec.pcb),
            namespaceOverride: exec.pcb.namespace,
            repositoryPath: exec.pcb.jjWorkspaceRoot,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_jj_conflicts',
        requiredRight: CapRight.vcsRead,
        kind: 'read',
        applyIoCap: false,
        validateArgs: validateConflictsArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        resultSummaryBuilder: (_, result) {
          if (!result.ok || result.value == null) {
            return null;
          }
          final v = result.value!;
          final files = v['files'];
          return <String, dynamic>{
            'rev': v['rev'],
            'hasConflicts': v['hasConflicts'],
            'filesCount': files is List ? files.length : 0,
          };
        },
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.inspectConflictsNonDestructive(
            rev: r.optionalString('rev', trim: false) ?? '@',
            namespaceOverride: exec.pcb.namespace,
            repositoryPath: exec.pcb.jjWorkspaceRoot,
          );
        }),
      ),
    ];
  }

  /// Builds [SyscallDefinition] entries for CoW transaction syscalls ([D-002], [D-003], [D-015], [D-020]).
  static List<SyscallDefinition> buildTxSyscallDefinitions(JjSyscallHost host) {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_tx_begin',
        requiredRight: CapRight.vcsTx,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateTxBeginArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.txBegin(
            description: r.optionalString('description', trim: false),
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_tx_describe',
        requiredRight: CapRight.vcsTx,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateTxDescribeArgs,
        checkPreconditions: (pcb, _) async => JjTxManager.requireActiveTx(pcb),
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.txDescribe(
            message: r.requireString('message', trim: false),
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_tx_squash',
        requiredRight: CapRight.vcsTx,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateTxSquashArgs,
        checkPreconditions: (pcb, _) async {
          final activeErr = JjTxManager.requireActiveTx(pcb);
          if (activeErr != null) {
            return activeErr;
          }
          final conflictRes =
              await host.inspectConflictsNonDestructive(rev: '@');
          if (!conflictRes.ok) {
            return conflictRes.error;
          }
          final info = conflictRes.value!;
          if (info['hasConflicts'] == true) {
            return SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'UNRESOLVED_CONFLICTS',
              message:
                  'Unresolved First-Class Conflicts remain in @. Resolve conflicts before calling sys_tx_squash.',
              recoverable: true,
              hint:
                  'Unresolved First-Class Conflicts remain in @. Inspect conflicted files via sys_jj_conflicts / sys_read_lines, resolve all <<<<<<< ... >>>>>>> markers with sys_edit_block or a conflict_resolver worker, verify tests, then retry sys_tx_squash.',
              details: <String, dynamic>{
                'conflictedFiles': info['files'],
                'workingChangeId': info['changeId'],
              },
            );
          }
          return null;
        },
        evaluatePolicy: (_, _) async => RingDecision.askUser,
        approvalPreviewBuilder: host.buildSquashApprovalPreview,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.txSquash(
            message: r.optionalString('message', trim: false),
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_jj_merge',
        requiredRight: CapRight.vcsTx,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateMergeArgs,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        resultSummaryBuilder: (_, result) {
          if (!result.ok || result.value == null) {
            return null;
          }
          final v = result.value!;
          final files = v['conflictedFiles'];
          return <String, dynamic>{
            'mergeChangeId': v['mergeChangeId'],
            'mergeCommitId': v['mergeCommitId'],
            'hasConflicts': v['hasConflicts'],
            'conflictedFilesCount': files is List ? files.length : 0,
          };
        },
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.mergeChanges(
            changeIds: r.requireStringList(
              'changeIds',
              reason: 'INVALID_MERGE_PARENTS',
            ),
            message: r.optionalString('message', trim: false),
            namespaceOverride: exec.pcb.namespace,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_jj_integrate',
        requiredRight: CapRight.vcsTx,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateIntegrateArgs,
        checkPreconditions: (pcb, _) async => JjTxManager.requireActiveTx(pcb),
        evaluatePolicy: (_, _) async => RingDecision.allow,
        resultSummaryBuilder: (_, result) {
          if (!result.ok || result.value == null) {
            return null;
          }
          final v = result.value!;
          return <String, dynamic>{
            'targetChangeId': v['integratedChangeId'],
            'abandonedChangeIds': v['abandonedChangeIds'],
          };
        },
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.integrateIntoWorkingChange(
            sourceRev: r.optionalString('sourceRev', trim: false) ?? '@',
            abandonChangeIds: r.optionalStringList('abandonChangeIds'),
            namespaceOverride: exec.pcb.namespace,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_tx_rollback',
        requiredRight: CapRight.vcsTx,
        kind: 'edit',
        applyIoCap: false,
        validateArgs: validateTxRollbackArgs,
        checkPreconditions: (pcb, args) async {
          final targetOpId = args['targetOpId'] as String?;
          final check = JjTxManager.resolveAllowedRollbackOpId(
            pcb.jjContext,
            targetOpId: targetOpId,
          );
          return check.ok ? null : check.error;
        },
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          return host.txRollback(
            targetOpId: r.optionalString('targetOpId', trim: false),
          );
        }),
      ),
    ];
  }

  /// Returns canonical tool schemas for all Read-Only and CoW transaction Jujutsu syscalls ([D-014], [D-015]).
  static List<SyscallToolSchema> allToolSchemas() {
    return <SyscallToolSchema>[
      ...readToolSchemas(),
      ...txToolSchemas(),
    ];
  }

  /// Returns canonical tool schemas for `sys_tx_begin`, `sys_tx_describe`, `sys_tx_squash`, `sys_tx_rollback`, `sys_jj_merge`, and `sys_jj_integrate`.
  static List<SyscallToolSchema> txToolSchemas() {
    return <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_tx_begin',
        description:
            'Snapshot the current working copy and split a fresh isolated child working change (@) so @- remains untouched.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'description': <String, dynamic>{
              'type': 'string',
              'description':
                  'Optional commit message for the isolated working change.',
            },
          },
        },
      ),
      SyscallToolSchema(
        name: 'sys_tx_describe',
        description:
            'Set or update the description of the currently active isolated working change (@). Requires an active transaction.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'message': <String, dynamic>{
              'type': 'string',
              'description':
                  'Non-empty commit description for the active working change.',
            },
          },
          'required': <String>['message'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_tx_squash',
        description:
            'Squash the active working change (@) into its parent (@-) after explicit user approval.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'message': <String, dynamic>{
              'type': 'string',
              'description':
                  'Optional squash description. When omitted, preserves the parent (@-) description.',
            },
          },
        },
      ),
      SyscallToolSchema(
        name: 'sys_tx_rollback',
        description:
            'Restore the workspace to a session-recorded checkpoint operation ID (defaults to transaction baseOpId).',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'targetOpId': <String, dynamic>{
              'type': 'string',
              'description':
                  'Optional hexadecimal operation ID recorded during this session. Defaults to the session baseOpId.',
            },
          },
        },
      ),
      SyscallToolSchema(
        name: 'sys_jj_merge',
        description:
            'Create a multi-parent merge commit combining 2..16 completed worker Change IDs (`jj new c1 c2 ...`). Never aborts on First-Class Conflicts; returns `hasConflicts` and `conflictedFiles`.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'changeIds': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
              'minItems': 2,
              'maxItems': 16,
              'description':
                  'List of 2 to 16 distinct Jujutsu Change IDs or revisions to merge.',
            },
            'message': <String, dynamic>{
              'type': 'string',
              'description': 'Optional merge commit description.',
            },
          },
          'required': <String>['changeIds'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_jj_integrate',
        description:
            'Flatten a conflict-free resolved merge or worker change into the single-parent anchor working change (`W_lead`) and abandon temporary worker/merge changes so `sys_tx_squash` can proceed.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'sourceRev': <String, dynamic>{
              'type': 'string',
              'description':
                  'Revision of the resolved merge or worker change to integrate (default "@").',
            },
            'abandonChangeIds': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
              'description':
                  'Optional list of temporary worker/merge Change IDs to abandon after flattening.',
            },
          },
        },
      ),
    ];
  }

  /// Returns canonical tool schemas for `sys_jj_status`, `sys_jj_log`, `sys_jj_diff`, and `sys_jj_conflicts`.
  static List<SyscallToolSchema> readToolSchemas() {
    return <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_jj_status',
        description:
            'Inspect current Jujutsu working copy (@), parent (@-), changed files summary, and current opId without mutating the repository.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'atOp': <String, dynamic>{
              'type': 'string',
              'description': 'Optional historical operation ID to inspect.',
            },
          },
        },
      ),
      SyscallToolSchema(
        name: 'sys_jj_log',
        description:
            'List Jujutsu commits matching a revset with change_id, commit_id, parents, conflict, empty, and description.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'revset': <String, dynamic>{
              'type': 'string',
              'description': 'Jujutsu revset expression (default "::@ | @-").',
            },
            'limit': <String, dynamic>{
              'type': 'integer',
              'description':
                  'Maximum number of commits to return (default 20).',
            },
            'atOp': <String, dynamic>{
              'type': 'string',
              'description': 'Optional historical operation ID.',
            },
          },
        },
      ),
      SyscallToolSchema(
        name: 'sys_jj_diff',
        description:
            'Show unified Git-format diff for a Jujutsu revision (default @).',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'rev': <String, dynamic>{
              'type': 'string',
              'description': 'Revision or revset to diff (default "@").',
            },
            'paths': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
              'description':
                  'Optional virtual paths under /workspace to filter diff.',
            },
            'atOp': <String, dynamic>{
              'type': 'string',
              'description': 'Optional historical operation ID.',
            },
          },
        },
      ),
      SyscallToolSchema(
        name: 'sys_jj_conflicts',
        description:
            'Non-destructively inspect First-Class Conflicts on a revision (default "@"). Always succeeds whether conflicts exist or not, returning `hasConflicts` and normalized `/workspace/...` `files`.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'rev': <String, dynamic>{
              'type': 'string',
              'description': 'Revision to inspect (default "@").',
            },
          },
        },
      ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Typed argument validators via SyscallArgsReader ([D-1314])
  // ---------------------------------------------------------------------------

  static SyscallError? validateStatusArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final atOp = r.optionalString(
        'atOp',
        trim: false,
        message: 'Argument "atOp" must be a string.',
      );
      final err = JjTxManager.validateOptionalAtOp(atOp);
      if (err != null) {
        throw SyscallArgValidationException(err);
      }
    });
  }

  static SyscallError? validateLogArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final revset = r.optionalString(
        'revset',
        trim: false,
        message: 'Argument "revset" must be a non-empty string.',
      );
      if (revset != null && revset.trim().isEmpty) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "revset" must be a non-empty string.',
            recoverable: true,
          ),
        );
      }
      r.optionalInt(
        'limit',
        min: 1,
        max: 500,
        message: 'Argument "limit" must be an integer between 1 and 500.',
      );
      final atOp = r.optionalString(
        'atOp',
        trim: false,
        message: 'Argument "atOp" must be a string.',
      );
      final err = JjTxManager.validateOptionalAtOp(atOp);
      if (err != null) {
        throw SyscallArgValidationException(err);
      }
    });
  }

  static SyscallError? validateDiffArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final rev = r.optionalString(
        'rev',
        trim: false,
        message: 'Argument "rev" must be a non-empty string.',
      );
      if (rev != null && rev.trim().isEmpty) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "rev" must be a non-empty string.',
            recoverable: true,
          ),
        );
      }
      r.optionalStringList(
        'paths',
        message: 'Argument "paths" must be a list of strings.',
      );
      final atOp = r.optionalString(
        'atOp',
        trim: false,
        message: 'Argument "atOp" must be a string.',
      );
      final err = JjTxManager.validateOptionalAtOp(atOp);
      if (err != null) {
        throw SyscallArgValidationException(err);
      }
    });
  }

  static SyscallError? validateTxBeginArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.optionalString(
        'description',
        trim: false,
        message: 'Argument "description" must be a string.',
      );
    });
  }

  static SyscallError? validateTxDescribeArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.requireString(
        'message',
        trim: true,
        allowEmpty: false,
        message: 'Argument "message" must be a non-empty string.',
      );
    });
  }

  static SyscallError? validateTxSquashArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      r.optionalString(
        'message',
        trim: false,
        message: 'Argument "message" must be a string.',
      );
    });
  }

  static SyscallError? validateTxRollbackArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final targetOpId = r.optionalString(
        'targetOpId',
        trim: false,
        message: 'Argument "targetOpId" must be a string.',
      );
      final err = JjTxManager.validateOptionalAtOp(
        targetOpId,
        fieldName: 'targetOpId',
      );
      if (err != null) {
        throw SyscallArgValidationException(err);
      }
    });
  }

  static SyscallError? validateMergeArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final ids = r.requireStringList(
        'changeIds',
        allowEmpty: true,
        reason: 'INVALID_MERGE_PARENTS',
        message:
            'Argument "changeIds" must be a list of 2 to 16 revision strings.',
      );
      if (ids.length < 2 || ids.length > 16) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MERGE_PARENTS',
            message:
                'Argument "changeIds" must contain between 2 and 16 Change IDs.',
            recoverable: true,
          ),
        );
      }
      final distinct = <String>{};
      for (final item in ids) {
        final trimmed = item.trim();
        if (trimmed.isEmpty || trimmed.startsWith('-')) {
          throw const SyscallArgValidationException(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_MERGE_PARENTS',
              message:
                  'Each Change ID in "changeIds" must be non-empty and must not start with "-".',
              recoverable: true,
            ),
          );
        }
        distinct.add(trimmed);
      }
      if (distinct.length < 2) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MERGE_PARENTS',
            message:
                'Argument "changeIds" must contain at least 2 distinct Change IDs.',
            recoverable: true,
          ),
        );
      }
      r.optionalString(
        'message',
        trim: false,
        message: 'Argument "message" must be a string.',
      );
    });
  }

  static SyscallError? validateConflictsArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final rev = r.optionalString(
        'rev',
        trim: false,
        message:
            'Argument "rev" must be a non-empty string not starting with "-".',
      );
      if (rev != null && (rev.trim().isEmpty || rev.trim().startsWith('-'))) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Argument "rev" must be a non-empty string not starting with "-".',
            recoverable: true,
          ),
        );
      }
    });
  }

  static SyscallError? validateIntegrateArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (r) {
      final sourceRev = r.optionalString(
        'sourceRev',
        trim: false,
        message:
            'Argument "sourceRev" must be a non-empty string not starting with "-".',
      );
      if (sourceRev != null &&
          (sourceRev.trim().isEmpty || sourceRev.trim().startsWith('-'))) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Argument "sourceRev" must be a non-empty string not starting with "-".',
            recoverable: true,
          ),
        );
      }
      final abandonIds = r.optionalStringList(
        'abandonChangeIds',
        message: 'Argument "abandonChangeIds" must be a list of strings.',
      );
      if (abandonIds != null) {
        for (final item in abandonIds) {
          final trimmed = item.trim();
          if (trimmed.isEmpty || trimmed.startsWith('-')) {
            throw const SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_ARGS',
                message:
                    'Each element of "abandonChangeIds" must be a non-empty string not starting with "-".',
                recoverable: true,
              ),
            );
          }
        }
      }
    });
  }
}
