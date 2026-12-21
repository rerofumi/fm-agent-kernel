import 'package:agent_kernel/agent_kernel.dart';

import 'skill_mutation_validator.dart';

/// Operation contract consumed by [SkillMutationSyscalls] ([D-810], [D-1308]).
abstract interface class SkillMutationSyscallHost {
  Future<SyscallResult<Map<String, dynamic>>> skillNoop({
    required String reason,
  });

  Future<SyscallResult<Map<String, dynamic>>> skillCreate({
    required String name,
    required String description,
    required String bodyMarkdown,
    List<String> requiredCapabilities = const <String>[],
    Map<String, String> references = const <String, String>{},
  });

  Future<SyscallResult<Map<String, dynamic>>> skillPatch({
    required String name,
    required String summaryOfLearning,
    String? updatedDescription,
    required String oldBlock,
    required String newBlock,
    bool resetToTentative = false,
    Map<String, String> referenceFiles = const <String, String>{},
  });

  Future<SyscallResult<Map<String, dynamic>>> skillConsolidate({
    required List<String> sourceSkillNames,
    required String targetName,
    required String updatedDescription,
    required String mergedBodyMarkdown,
    List<String> requiredCapabilities = const <String>[],
  });

  Future<SyscallResult<Map<String, dynamic>>> skillProposeShared({
    required String name,
    required String reason,
  });

  Future<SyscallResult<Map<String, dynamic>>> memoryJournalAppend({
    required String entryMarkdown,
    List<String> tags = const <String>[],
  });

  Future<SyscallResult<Map<String, dynamic>>> memoryConsolidate({
    required String updatedMemoryMarkdown,
  });
}

/// Syscall definitions and tool schemas for the 7 `CapRight.skillGrow` mutation syscalls using [SyscallArgsReader] ([D-810], [D-1308], [D-1314]).
final class SkillMutationSyscalls {
  const SkillMutationSyscalls._();

  /// Builds [SyscallDefinition]s for all 7 skill/memory mutation syscalls ([D-810]).
  static List<SyscallDefinition> buildSyscallDefinitions(
    SkillMutationSyscallHost host,
  ) {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_skill_noop',
        requiredRight: CapRight.skillGrow,
        kind: 'other',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final reason = r.requireString(
            'reason',
            trim: false,
            allowEmpty: true,
            message: 'Argument "reason" must be a string.',
          );
          return host.skillNoop(reason: reason);
        }),
      ),
      SyscallDefinition(
        name: 'sys_skill_create',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final name = r.requireString(
            'name',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "description", and "bodyMarkdown" must be strings.',
          );
          final description = r.requireString(
            'description',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "description", and "bodyMarkdown" must be strings.',
          );
          final bodyMarkdown = r.requireString(
            'bodyMarkdown',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "description", and "bodyMarkdown" must be strings.',
          );
          final rawCaps = exec.args['requiredCapabilities'];
          final caps = rawCaps is List
              ? rawCaps.whereType<String>().toList(growable: false)
              : const <String>[];
          final rawRefs = exec.args['references'];
          final refs = SkillMutationValidator.coerceStringMap(rawRefs);
          if (rawRefs != null && refs == null) {
            throw const SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_ARGS',
                message:
                    'Argument "references" must be a map of relative path -> UTF-8 string.',
                recoverable: true,
              ),
            );
          }
          return host.skillCreate(
            name: name,
            description: description,
            bodyMarkdown: bodyMarkdown,
            requiredCapabilities: caps,
            references: refs ?? const <String, String>{},
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_skill_patch',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final name = r.requireString(
            'name',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "summaryOfLearning", "oldBlock", and "newBlock" must be strings.',
          );
          final summary = r.requireString(
            'summaryOfLearning',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "summaryOfLearning", "oldBlock", and "newBlock" must be strings.',
          );
          final oldBlock = r.requireString(
            'oldBlock',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "summaryOfLearning", "oldBlock", and "newBlock" must be strings.',
          );
          final newBlock = r.requireString(
            'newBlock',
            trim: false,
            allowEmpty: true,
            message:
                'Arguments "name", "summaryOfLearning", "oldBlock", and "newBlock" must be strings.',
          );
          final updatedDescription = r.optionalString(
            'updatedDescription',
            trim: false,
            message: 'Argument "updatedDescription" must be a string.',
          );
          final rawRefs = exec.args['referenceFiles'];
          final refs = SkillMutationValidator.coerceStringMap(rawRefs);
          if (rawRefs != null && refs == null) {
            throw const SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_ARGS',
                message:
                    'Argument "referenceFiles" must be a map of relative path -> UTF-8 string.',
                recoverable: true,
              ),
            );
          }
          return host.skillPatch(
            name: name,
            summaryOfLearning: summary,
            updatedDescription: updatedDescription,
            oldBlock: oldBlock,
            newBlock: newBlock,
            resetToTentative: r.optionalBool('resetToTentative'),
            referenceFiles: refs ?? const <String, String>{},
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_skill_consolidate',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final rawSources = exec.args['sourceSkillNames'];
          if (rawSources is! List) {
            throw const SyscallArgValidationException(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_ARGS',
                message: 'Invalid arguments for sys_skill_consolidate.',
                recoverable: true,
              ),
            );
          }
          final targetName = r.requireString(
            'targetName',
            trim: false,
            allowEmpty: true,
            message: 'Invalid arguments for sys_skill_consolidate.',
          );
          final updatedDescription = r.requireString(
            'updatedDescription',
            trim: false,
            allowEmpty: true,
            message: 'Invalid arguments for sys_skill_consolidate.',
          );
          final mergedBodyMarkdown = r.requireString(
            'mergedBodyMarkdown',
            trim: false,
            allowEmpty: true,
            message: 'Invalid arguments for sys_skill_consolidate.',
          );
          final sources =
              rawSources.whereType<String>().toList(growable: false);
          final rawCaps = exec.args['requiredCapabilities'];
          final caps = rawCaps is List
              ? rawCaps.whereType<String>().toList(growable: false)
              : const <String>[];
          return host.skillConsolidate(
            sourceSkillNames: sources,
            targetName: targetName,
            updatedDescription: updatedDescription,
            mergedBodyMarkdown: mergedBodyMarkdown,
            requiredCapabilities: caps,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_skill_propose_shared',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final name = r.requireString(
            'name',
            trim: false,
            allowEmpty: true,
            message: 'Arguments "name" and "reason" must be strings.',
          );
          final reason = r.requireString(
            'reason',
            trim: false,
            allowEmpty: true,
            message: 'Arguments "name" and "reason" must be strings.',
          );
          return host.skillProposeShared(name: name, reason: reason);
        }),
      ),
      SyscallDefinition(
        name: 'sys_memory_journal_append',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final entryMarkdown = r.requireString(
            'entryMarkdown',
            trim: false,
            allowEmpty: true,
            message: 'Argument "entryMarkdown" must be a string.',
          );
          final rawTags = exec.args['tags'];
          final tags = rawTags is List
              ? rawTags.whereType<String>().toList(growable: false)
              : const <String>[];
          return host.memoryJournalAppend(
            entryMarkdown: entryMarkdown,
            tags: tags,
          );
        }),
      ),
      SyscallDefinition(
        name: 'sys_memory_consolidate',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) => SyscallArgsReader.runHandler(exec.args, (r) {
          final updated = r.requireString(
            'updatedMemoryMarkdown',
            trim: false,
            allowEmpty: true,
            message: 'Argument "updatedMemoryMarkdown" must be a string.',
          );
          return host.memoryConsolidate(updatedMemoryMarkdown: updated);
        }),
      ),
    ];
  }

  /// Canonical tool schemas for retrospective/sleep sessions ([D-810]).
  static List<SyscallToolSchema> toolSchemas({
    bool includeMemoryConsolidate = false,
  }) {
    final schemas = <SyscallToolSchema>[
      SyscallToolSchema(
        name: 'sys_skill_noop',
        description:
            'Explicitly finish retrospective without modifying any skill or memory.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'reason': <String, dynamic>{'type': 'string'},
          },
          'required': <String>['reason'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_skill_create',
        description:
            'Create a new personal tentative skill under skills/<name>/SKILL.md (description <= 200 chars, body <= 300 lines).',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
            'description': <String, dynamic>{'type': 'string'},
            'bodyMarkdown': <String, dynamic>{'type': 'string'},
            'requiredCapabilities': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
            },
            'references': <String, dynamic>{
              'type': 'object',
              'additionalProperties': <String, dynamic>{'type': 'string'},
            },
          },
          'required': <String>['name', 'description', 'bodyMarkdown'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_skill_patch',
        description:
            'Patch an existing personal skill using unique oldBlock -> newBlock replacement.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
            'summaryOfLearning': <String, dynamic>{'type': 'string'},
            'updatedDescription': <String, dynamic>{'type': 'string'},
            'oldBlock': <String, dynamic>{'type': 'string'},
            'newBlock': <String, dynamic>{'type': 'string'},
            'resetToTentative': <String, dynamic>{'type': 'boolean'},
            'referenceFiles': <String, dynamic>{
              'type': 'object',
              'additionalProperties': <String, dynamic>{'type': 'string'},
            },
          },
          'required': <String>[
            'name',
            'summaryOfLearning',
            'oldBlock',
            'newBlock',
          ],
        },
      ),
      SyscallToolSchema(
        name: 'sys_skill_consolidate',
        description:
            'Merge 2 or more personal skills into a single consolidated skill and remove obsolete source directories.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'sourceSkillNames': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
            },
            'targetName': <String, dynamic>{'type': 'string'},
            'updatedDescription': <String, dynamic>{'type': 'string'},
            'mergedBodyMarkdown': <String, dynamic>{'type': 'string'},
            'requiredCapabilities': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
            },
          },
          'required': <String>[
            'sourceSkillNames',
            'targetName',
            'updatedDescription',
            'mergedBodyMarkdown',
          ],
        },
      ),
      SyscallToolSchema(
        name: 'sys_skill_propose_shared',
        description:
            'Create a promotion proposal record for a verified/core personal skill to be reviewed for shared/skills.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
            'reason': <String, dynamic>{'type': 'string'},
          },
          'required': <String>['name', 'reason'],
        },
      ),
      SyscallToolSchema(
        name: 'sys_memory_journal_append',
        description:
            'Append a timestamped learning entry to the persona daily journal (journal/YYYY-MM-DD.md).',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'entryMarkdown': <String, dynamic>{'type': 'string'},
            'tags': <String, dynamic>{
              'type': 'array',
              'items': <String, dynamic>{'type': 'string'},
            },
          },
          'required': <String>['entryMarkdown'],
        },
      ),
    ];

    if (includeMemoryConsolidate) {
      schemas.add(
        SyscallToolSchema(
          name: 'sys_memory_consolidate',
          description:
              'Distill and atomically replace MEMORY.md within 12,000 characters (sleep/consolidation jobs only).',
          parametersJsonSchema: const <String, dynamic>{
            'type': 'object',
            'properties': <String, dynamic>{
              'updatedMemoryMarkdown': <String, dynamic>{'type': 'string'},
            },
            'required': <String>['updatedMemoryMarkdown'],
          },
        ),
      );
    }
    return List<SyscallToolSchema>.unmodifiable(schemas);
  }
}
