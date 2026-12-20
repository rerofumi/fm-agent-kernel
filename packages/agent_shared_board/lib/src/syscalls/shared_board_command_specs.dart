import 'package:agent_domain/agent_domain.dart' show ExecutionRoots;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ServiceCommandBindingContext,
        ServiceCommandEffect,
        ServiceCommandSpec,
        ServiceExposureTier,
        SyscallAccessContext,
        SyscallAccessGuard,
        SyscallExposurePolicy;

import '../coordinator/shared_board_coordinator.dart';
import '../domain/shared_board_document.dart';

/// Legacy flat syscall alias for listing Bot-home shared Markdown boards ([D-1404], [D-2303]).
const String sysSharedBoardListName = 'sys_shared_board_list';

/// Legacy flat syscall alias for reading a Bot-home shared Markdown board ([D-1404], [D-2303]).
const String sysSharedBoardReadName = 'sys_shared_board_read';

/// Legacy flat syscall alias for mutating a Bot-home shared Markdown board ([D-1404], [D-2303]).
const String sysSharedBoardWriteName = 'sys_shared_board_write';

/// Complete set of canonical command names declared in `SharedBoardSystemService.manifest`.
const Set<String> sharedBoardCommandNames = <String>{
  'list',
  'read',
  'write',
};

const Map<String, dynamic> _listInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{},
};

const Map<String, dynamic> _readInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'boardId': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional board ID matching ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}\$. Defaults to activeBoardId when omitted.',
    },
  },
};

const Map<String, dynamic> _writeInputSchema = <String, dynamic>{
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
};

/// Single-source builder assembling the 3 [ServiceCommandSpec]s (`list`, `read`, `write`)
/// for `SharedBoardSystemService.manifest` ([D-2303]).
List<ServiceCommandSpec> buildSharedBoardCommandSpecs({
  required SharedBoardCoordinator Function(String agentHomeDir)
      coordinatorForHome,
}) {
  String callerPersonaIdFor(ExecutionRoots roots) =>
      roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a';

  SyscallAccessContext buildAccessContext(
    ServiceCommandBindingContext sessionContext,
    ProcessControlBlock pcb,
  ) =>
      SyscallAccessContext(
        executionRoots: sessionContext.bootstrap.executionRoots,
        runPhase: sessionContext.bootstrap.runPhase,
        isConsultSession: sessionContext.bootstrap.isConsultSession,
        isGroupChatSession: false,
        pcb: pcb,
      );

  final accessGuard = SyscallAccessGuard.compose(<SyscallAccessGuard>[
    SyscallAccessGuard.denyRing3(
      message: 'Ring 3 child workers cannot invoke shared board syscalls.',
    ),
    SyscallAccessGuard.denyConsultSession(
      reason: 'CONSULT_MUTATION_DENIED',
      message:
          'Shared board syscalls are forbidden inside a read-only consultation session.',
    ),
    SyscallAccessGuard.requireBotMode(
      message: 'Shared board syscalls require Bot Mode (--bot-home).',
    ),
    SyscallAccessGuard.requireTaskPhase(
      messageBuilder: (phase) =>
          'Shared board syscalls are only permitted during Task Phase (current: ${phase.wireValue}).',
    ),
  ]);

  Future<SyscallError?> guardPrecondition(
    ServiceCommandBindingContext sessionContext,
    ProcessControlBlock pcb,
    Map<String, dynamic> _,
  ) async =>
      accessGuard.evaluate(
        buildAccessContext(sessionContext, pcb),
      );

  SyscallExposurePolicy sharedBoardExposure({required bool opensPassGate}) =>
      SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        allowedInGroupChat: true,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: opensPassGate,
      );

  SharedBoardCoordinator resolveCoordinator(
    ServiceCommandBindingContext sessionContext,
  ) {
    final agentHomeDir = sessionContext.bootstrap.executionRoots.agentHomeDir;
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      throw StateError(
        'Shared board command invoked without a valid agentHomeDir.',
      );
    }
    return coordinatorForHome(agentHomeDir);
  }

  return <ServiceCommandSpec>[
    // -------------------------------------------------------------------------
    // 1. list (direct -> shared_board_list)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'list',
      description:
          'List all collaborative shared Markdown boards stored under Bot Home together with the current activeBoardId.',
      inputSchema: _listInputSchema,
      example: const <String, dynamic>{},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: sharedBoardExposure(opensPassGate: false),
      opensPassGateOnMutation: false,
      applyIoCap: false,
      legacyAliases: const <String>[sysSharedBoardListName],
      displayKind: 'read',
      formatDisplayTitle: (_) => 'List shared boards',
      checkPreconditions: guardPrecondition,
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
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
      handler: (sessionContext, _) async {
        final coordinator = resolveCoordinator(sessionContext);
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
    // 2. read (direct -> shared_board_read)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'read',
      description:
          'Read metadata and Markdown body of a collaborative shared board (defaults to the active shared board when boardId is omitted).',
      inputSchema: _readInputSchema,
      example: const <String, dynamic>{'boardId': 'default_notes'},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: sharedBoardExposure(opensPassGate: false),
      opensPassGateOnMutation: false,
      applyIoCap: false,
      legacyAliases: const <String>[sysSharedBoardReadName],
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final id = args['boardId'];
        return (id is String && id.trim().isNotEmpty)
            ? 'Read shared board: ${id.trim()}'
            : 'Read active shared board';
      },
      checkPreconditions: guardPrecondition,
      validateArgs: (args) {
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
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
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
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final boardId = reader.optionalString(
            'boardId',
            trim: true,
            emptyAsNull: true,
            reason: 'INVALID_SHARED_BOARD_ID',
          );
          final coordinator = resolveCoordinator(sessionContext);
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
    // 3. write (direct -> shared_board_write)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'write',
      description:
          'Atomically update, append, prepend, replace text in, or clear a collaborative shared Markdown board under Bot Home.',
      inputSchema: _writeInputSchema,
      example: const <String, dynamic>{
        'mode': 'append',
        'boardId': 'default_notes',
        'content': '- Added note item',
      },
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.writeCow,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: sharedBoardExposure(opensPassGate: true),
      opensPassGateOnMutation: true,
      applyIoCap: false,
      legacyAliases: const <String>[sysSharedBoardWriteName],
      displayKind: 'edit',
      formatDisplayTitle: (args) {
        final mode = args['mode'] ?? 'write';
        final id = args['boardId'];
        final target =
            (id is String && id.trim().isNotEmpty) ? id.trim() : 'active';
        return 'Update shared board ($mode): $target';
      },
      checkPreconditions: guardPrecondition,
      validateArgs: (args) {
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
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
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
      handler: (sessionContext, exec) =>
          SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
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
          final setActive =
              reader.optionalBool('setActive', defaultValue: true);

          final callerPersonaId =
              callerPersonaIdFor(sessionContext.bootstrap.executionRoots);
          final coordinator = resolveCoordinator(sessionContext);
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
