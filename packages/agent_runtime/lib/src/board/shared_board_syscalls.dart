import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'shared_board_coordinator.dart';

/// Syscall name for listing Bot-home shared Markdown boards ([D-1404]).
const String sysSharedBoardListName = 'sys_shared_board_list';

/// Syscall name for reading a Bot-home shared Markdown board ([D-1404]).
const String sysSharedBoardReadName = 'sys_shared_board_read';

/// Syscall name for mutating a Bot-home shared Markdown board ([D-1404]).
const String sysSharedBoardWriteName = 'sys_shared_board_write';

/// Complete set of shared text board syscall names ([D-1404]).
const Set<String> sharedBoardSyscallNames = <String>{
  sysSharedBoardListName,
  sysSharedBoardReadName,
  sysSharedBoardWriteName,
};

/// Canonical tool schemas for `sys_shared_board_list`, `sys_shared_board_read`,
/// and `sys_shared_board_write` ([D-1404]).
List<SyscallToolSchema> buildSharedBoardToolSchemas() {
  return <SyscallToolSchema>[
    SyscallToolSchema(
      name: sysSharedBoardListName,
      description:
          'List all collaborative shared Markdown boards stored under Bot Home together with the current activeBoardId.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{},
      },
    ),
    SyscallToolSchema(
      name: sysSharedBoardReadName,
      description:
          'Read metadata and Markdown body of a collaborative shared board (defaults to the active shared board when boardId is omitted).',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'boardId': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional board ID matching ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}\$. Defaults to activeBoardId when omitted.',
          },
        },
      },
    ),
    SyscallToolSchema(
      name: sysSharedBoardWriteName,
      description:
          'Atomically update, append, prepend, replace text in, or clear a collaborative shared Markdown board under Bot Home.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'mode': <String, dynamic>{
            'type': 'string',
            'enum': <String>[
              'overwrite',
              'append',
              'prepend',
              'replace_text',
              'clear',
            ],
            'description': 'Write mode to apply to the shared board.',
          },
          'boardId': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional board ID. Defaults to activeBoardId (or creates default_notes when no board exists yet).',
          },
          'title': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional board title when creating a new board or renaming an existing board.',
          },
          'content': <String, dynamic>{
            'type': 'string',
            'description':
                'Markdown content used by overwrite, append, or prepend modes.',
          },
          'oldText': <String, dynamic>{
            'type': 'string',
            'description':
                'Exact substring to locate and replace when mode is replace_text.',
          },
          'newText': <String, dynamic>{
            'type': 'string',
            'description': 'Replacement text when mode is replace_text.',
          },
          'setActive': <String, dynamic>{
            'type': 'boolean',
            'description':
                'Whether to set the written board as the active board (default true).',
          },
        },
        'required': <String>['mode'],
      },
    ),
  ];
}

/// Builds the 3 [SyscallDefinition]s (`sys_shared_board_list`, `sys_shared_board_read`,
/// `sys_shared_board_write`) with strict Ring 3 / consult / Mode A / Task Phase guards ([D-1404]).
List<SyscallDefinition> buildSharedBoardSyscallDefinitions({
  required ExecutionRoots executionRoots,
  required SessionRunPhase Function() runPhaseProvider,
  required bool isConsultSession,
  SharedBoardCoordinator? Function()? sharedBoardCoordinatorProvider,
  DateTime Function()? clock,
}) {
  final callerPersonaId =
      executionRoots.isBotMode ? (executionRoots.personaId ?? 'default') : 'mode_a';

  SyscallError? checkAccess({ProcessControlBlock? pcb}) {
    if (pcb != null && pcb.ring == ProtectionRing.ring3) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'RING3_SYSCALL_DENIED',
        message: 'Ring 3 child workers cannot invoke shared board syscalls.',
        recoverable: false,
      );
    }
    if (isConsultSession) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'CONSULT_MUTATION_DENIED',
        message:
            'Shared board syscalls are forbidden inside a read-only consultation session.',
        recoverable: false,
      );
    }
    if (!executionRoots.isBotMode || executionRoots.agentHomeDir == null) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'BOT_MODE_REQUIRED',
        message: 'Shared board syscalls require Bot Mode (--bot-home).',
        recoverable: false,
      );
    }
    final phase = runPhaseProvider();
    if (phase != SessionRunPhase.task) {
      return SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'PHASE_SYSCALL_DENIED',
        message:
            'Shared board syscalls are only permitted during Task Phase (current: ${phase.wireValue}).',
        recoverable: false,
      );
    }
    return null;
  }

  SharedBoardCoordinator resolveCoordinator() {
    final provided = sharedBoardCoordinatorProvider?.call();
    if (provided != null) {
      return provided;
    }
    return SharedBoardCoordinator(
      agentHomeDir: executionRoots.agentHomeDir!,
      clock: clock,
    );
  }

  return <SyscallDefinition>[
    // -------------------------------------------------------------------------
    // 1. sys_shared_board_list (CapRight.llmInfer, read)
    // -------------------------------------------------------------------------
    SyscallDefinition(
      name: sysSharedBoardListName,
      requiredRight: CapRight.llmInfer,
      kind: 'read',
      applyIoCap: false,
      validateArgs: (args) => checkAccess(),
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final boards = result.value!['boards'];
        return <String, dynamic>{
          'activeBoardId': result.value!['activeBoardId'],
          'count': boards is List ? boards.length : 0,
        };
      },
      handler: (exec) async {
        final accessErr = checkAccess(pcb: exec.pcb);
        if (accessErr != null) {
          return SyscallResult<Map<String, dynamic>>.failure(accessErr);
        }
        final coordinator = resolveCoordinator();
        final listed = await coordinator.listBoards();
        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'activeBoardId': listed.activeBoardId,
          'boards': listed.boards
              .map((b) => b.toSummaryJson())
              .toList(growable: false),
        });
      },
    ),

    // -------------------------------------------------------------------------
    // 2. sys_shared_board_read (CapRight.llmInfer, read)
    // -------------------------------------------------------------------------
    SyscallDefinition(
      name: sysSharedBoardReadName,
      requiredRight: CapRight.llmInfer,
      kind: 'read',
      applyIoCap: false,
      validateArgs: (args) {
        final accessErr = checkAccess();
        if (accessErr != null) {
          return accessErr;
        }
        return SyscallArgsReader.validate(args, (reader) {
          final boardId = reader.optionalString(
            'boardId',
            trim: true,
            emptyAsNull: true,
            reason: 'INVALID_SHARED_BOARD_ID',
          );
          if (boardId != null) {
            final idErr = SharedBoardDocument.validateBoardId(boardId);
            if (idErr != null) {
              throw SyscallArgValidationException(idErr);
            }
          }
        });
      },
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final board = result.value!['board'];
        return <String, dynamic>{
          if (board is Map) 'boardId': board['boardId'],
          if (board is Map) 'charCount': board['charCount'],
        };
      },
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final accessErr = checkAccess(pcb: exec.pcb);
          if (accessErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(accessErr);
          }
          final boardId = reader.optionalString(
            'boardId',
            trim: true,
            emptyAsNull: true,
            reason: 'INVALID_SHARED_BOARD_ID',
          );
          final coordinator = resolveCoordinator();
          final res = await coordinator.getBoard(boardId: boardId);
          if (!res.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(res.error!);
          }
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'board': res.value!.toJson(),
          });
        },
      ),
    ),

    // -------------------------------------------------------------------------
    // 3. sys_shared_board_write (CapRight.vcsTx, edit)
    // -------------------------------------------------------------------------
    SyscallDefinition(
      name: sysSharedBoardWriteName,
      requiredRight: CapRight.vcsTx,
      kind: 'edit',
      applyIoCap: false,
      validateArgs: (args) {
        final accessErr = checkAccess();
        if (accessErr != null) {
          return accessErr;
        }
        return SyscallArgsReader.validate(args, (reader) {
          final mode = reader.requireString(
            'mode',
            reason: 'INVALID_SHARED_BOARD_WRITE_MODE',
            message: 'Argument "mode" must be a non-empty string.',
          );
          const allowedModes = <String>{
            'overwrite',
            'append',
            'prepend',
            'replace_text',
            'clear',
          };
          if (!allowedModes.contains(mode.toLowerCase())) {
            throw SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_SHARED_BOARD_WRITE_MODE',
                message:
                    'Unsupported mode "$mode". Expected one of: overwrite, append, prepend, replace_text, clear.',
                recoverable: true,
              ),
            );
          }
          final boardId = reader.optionalString(
            'boardId',
            trim: true,
            emptyAsNull: true,
            reason: 'INVALID_SHARED_BOARD_ID',
          );
          if (boardId != null) {
            final idErr = SharedBoardDocument.validateBoardId(boardId);
            if (idErr != null) {
              throw SyscallArgValidationException(idErr);
            }
          }
          reader.optionalString('title', trim: false);
          reader.optionalString('content', trim: false);
          final oldText = reader.optionalString('oldText', trim: false);
          reader.optionalString('newText', trim: false);
          if (mode.toLowerCase() == 'replace_text' &&
              (oldText == null || oldText.isEmpty)) {
            throw const SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_ARGS',
                message:
                    'Mode "replace_text" requires a non-empty "oldText" argument.',
                recoverable: true,
              ),
            );
          }
          reader.optionalBool('setActive', defaultValue: true);
        });
      },
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final board = result.value!['board'];
        return <String, dynamic>{
          if (board is Map) 'boardId': board['boardId'],
          'activeBoardId': result.value!['activeBoardId'],
          'created': result.value!['created'],
        };
      },
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final accessErr = checkAccess(pcb: exec.pcb);
          if (accessErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(accessErr);
          }
          final mode = reader.requireString(
            'mode',
            reason: 'INVALID_SHARED_BOARD_WRITE_MODE',
          );
          final boardId = reader.optionalString(
            'boardId',
            trim: true,
            emptyAsNull: true,
            reason: 'INVALID_SHARED_BOARD_ID',
          );
          final title = reader.optionalString('title', trim: false);
          final content = reader.optionalString('content', trim: false);
          final oldText = reader.optionalString('oldText', trim: false);
          final newText = reader.optionalString('newText', trim: false);
          final setActive = reader.optionalBool('setActive', defaultValue: true);

          final coordinator = resolveCoordinator();
          final res = await coordinator.writeBoard(
            mode: mode,
            boardId: boardId,
            title: title,
            content: content,
            oldText: oldText,
            newText: newText,
            setActive: setActive,
            actorType: 'bot',
            actorId: callerPersonaId,
          );
          if (!res.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(res.error!);
          }
          final out = res.value!;
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'board': out.board.toJson(),
            'activeBoardId': out.activeBoardId,
            'created': out.created,
          });
        },
      ),
    ),
  ];
}
