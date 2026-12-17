import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/atomic_file_writer.dart';
import '../common/utf8_text_guard.dart';
import '../jj/jj_driver.dart';
import '../jj/jj_repository_lock_registry.dart';
import 'skill_frontmatter_codec.dart';
import 'skill_mutation_validator.dart';

/// Result returned by [SharedSkillPromoter.promoteShared] ([D-913] §5.3).
class SharedSkillPromoteResult {
  const SharedSkillPromoteResult({
    required this.personaId,
    required this.skillName,
    required this.sharedSkillPath,
    this.copiedResourceFiles = const <String>[],
    this.proposalUpdated = false,
    this.proposalPath,
    this.jjChangeId,
    required this.commitDescription,
  });

  final String personaId;
  final String skillName;
  final String sharedSkillPath;
  final List<String> copiedResourceFiles;
  final bool proposalUpdated;
  final String? proposalPath;
  final String? jjChangeId;
  final String commitDescription;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'personaId': personaId,
        'skillName': skillName,
        'sharedSkillPath': sharedSkillPath,
        'copiedResourceFiles': copiedResourceFiles,
        'proposalUpdated': proposalUpdated,
        if (proposalPath != null) 'proposalPath': proposalPath,
        if (jjChangeId != null) 'jjChangeId': jjChangeId,
        'commitDescription': commitDescription,
      };
}

/// Promotes a validated `verified` or `core` personal skill into `<agentHomeDir>/shared/skills/<skillName>/`
/// and commits ONLY the promoted skill & proposal paths as `[growth:shared]` ([D-913] §5.3).
class SharedSkillPromoter {
  SharedSkillPromoter({
    this.jjDriver,
    this.lockRegistry,
    this.jjExecutable = 'jj',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static final RegExp _validPersonaIdPattern = RegExp(r'^[a-zA-Z0-9_-]{1,48}$');

  final JjDriver? jjDriver;
  final JjRepositoryLockRegistry? lockRegistry;
  final String jjExecutable;
  final DateTime Function() _clock;

  /// Validates and atomically promotes `<personaDir>/skills/<skillName>/` to `shared/skills/<skillName>/`.
  Future<SyscallResult<SharedSkillPromoteResult>> promoteShared({
    required String agentHomeDir,
    required String personaId,
    required String skillName,
  }) async {
    final trimmedPersona = personaId.trim();
    if (!_validPersonaIdPattern.hasMatch(trimmedPersona)) {
      return SyscallResult<SharedSkillPromoteResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message:
              'Invalid personaId "$personaId": must match [a-zA-Z0-9_-]{1,48}.',
          recoverable: true,
        ),
      );
    }

    final trimmedSkill = skillName.trim();
    if (!SkillRegistry.isValidSkillName(trimmedSkill)) {
      return SyscallResult<SharedSkillPromoteResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_NAME',
          message: 'Invalid skillName "$skillName".',
          recoverable: true,
        ),
      );
    }

    final driver = _resolveDriver(agentHomeDir);
    return driver.runSerialized(() async {
      final normHome = p.normalize(agentHomeDir);
      final personaDir = trimmedPersona == 'default'
          ? normHome
          : p.normalize(p.join(normHome, 'profiles', trimmedPersona));
      final sourceSkillDir = Directory(
        p.join(personaDir, 'skills', trimmedSkill),
      );
      final sourceSkillFile = File(p.join(sourceSkillDir.path, 'SKILL.md'));

      if (!sourceSkillFile.existsSync()) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SKILL_NOT_FOUND',
            message:
                'Personal skill "$trimmedSkill" was not found for persona "$trimmedPersona".',
            recoverable: true,
          ),
        );
      }

      // 1. Read & parse source SKILL.md (Fail-Closed).
      final String rawSkillContent;
      try {
        final bytes = await sourceSkillFile.readAsBytes();
        if (Utf8TextGuard.containsNulByte(bytes)) {
          return const SyscallResult<SharedSkillPromoteResult>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_UTF8_OR_NUL',
              message: 'Source SKILL.md contains NUL bytes.',
              recoverable: false,
            ),
          );
        }
        rawSkillContent =
            Utf8TextGuard.decodeStrictUtf8OrThrow(bytes, rejectNulByte: false);
      } on Object catch (e) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'INVALID_EXISTING_SKILL',
            message: 'Failed to read source SKILL.md for "$trimmedSkill": $e',
            recoverable: false,
          ),
        );
      }

      final parsed = SkillFrontmatterCodec.parse(
        rawSkillContent,
        defaultMaturity: SkillMaturity.tentative,
      );
      if (!parsed.ok) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SKILL_FRONTMATTER',
            message:
                'Failed to parse SKILL.md for "$trimmedSkill": ${parsed.errorMessage}',
            recoverable: false,
          ),
        );
      }

      final doc = parsed.document!;
      if (doc.maturity != SkillMaturity.verified &&
          doc.maturity != SkillMaturity.core) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'SKILL_NOT_VERIFIED_FOR_SHARED',
            message:
                'Only verified or core skills can be promoted to shared/skills (current maturity: ${doc.maturity.wireValue}).',
            recoverable: true,
            hint:
                'Wait until the skill reaches verified maturity (success_count >= 3 and success_rate >= 75%).',
          ),
        );
      }

      // 2. Kernel Validator checks (description 1..200 no newlines, body <= 300 lines, safe resources).
      final rawDesc = doc.metadata['description'];
      if (rawDesc is! String) {
        return const SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SKILL_DESCRIPTION',
            message: 'Skill frontmatter must include a string "description".',
            recoverable: true,
          ),
        );
      }
      final descErr = SkillMutationValidator.validateDescription(rawDesc);
      if (descErr != null) {
        return SyscallResult<SharedSkillPromoteResult>.failure(descErr);
      }
      final bodyErr = SkillMutationValidator.validateSkillBodyLines(
        doc.bodyMarkdown,
        allowEmpty: true,
      );
      if (bodyErr != null) {
        return SyscallResult<SharedSkillPromoteResult>.failure(bodyErr);
      }

      final resourceRes =
          await SkillMutationValidator.collectAndValidateDirectoryResources(
        sourceSkillDir,
      );
      if (!resourceRes.ok) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          resourceRes.error!,
        );
      }
      final resources = resourceRes.value!;

      // 3. Atomic copy to `<agentHomeDir>/shared/skills/<skillName>/`.
      final targetSkillDirPath = p.normalize(
        p.join(normHome, 'shared', 'skills', trimmedSkill),
      );
      final targetSkillFilePath = p.join(targetSkillDirPath, 'SKILL.md');
      await _writeFileAtomic(targetSkillFilePath, rawSkillContent);

      final copiedRelPaths = <String>[];
      for (final entry in resources.entries) {
        final relPosix = entry.key;
        final dstPath = p.joinAll(<String>[
          targetSkillDirPath,
          ...relPosix.split('/'),
        ]);
        await _writeFileAtomic(dstPath, entry.value);
        copiedRelPaths.add(relPosix);
      }
      copiedRelPaths.sort();

      // 4. Update matching Phase 2 proposal JSON if present.
      final nowUtc = _clock().toUtc().toIso8601String();
      final proposalFileName =
          'shared_skill_${trimmedPersona}_$trimmedSkill.json';
      final proposalHostPath = p.normalize(
        p.join(normHome, 'board', 'proposals', proposalFileName),
      );
      final proposalFile = File(proposalHostPath);
      var proposalUpdated = false;
      String? proposalRelPosix;
      if (proposalFile.existsSync()) {
        try {
          final existingRaw = await proposalFile.readAsString();
          final decoded = jsonDecode(existingRaw);
          if (decoded is Map) {
            final updatedMap = Map<String, dynamic>.from(decoded)
              ..['status'] = 'promoted'
              ..['promotedAtUtc'] = nowUtc
              ..['sharedSkillPath'] =
                  p.posix.join('shared', 'skills', trimmedSkill, 'SKILL.md');
            await _writeFileAtomic(
              proposalHostPath,
              '${const JsonEncoder.withIndent('  ').convert(updatedMap)}\n',
            );
            proposalUpdated = true;
            proposalRelPosix = p.posix.join(
              'board',
              'proposals',
              proposalFileName,
            );
          }
        } on Object catch (e) {
          return SyscallResult<SharedSkillPromoteResult>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'PROPOSAL_UPDATE_FAILED',
              message:
                  'Failed to update shared skill proposal "$proposalHostPath": $e',
              recoverable: false,
            ),
          );
        }
      }

      // 5. Path-scoped `[growth:shared]` commit (never pulls in uncommitted `board/cards/*`).
      final commitDescription =
          '[growth:shared] promote_shared: $trimmedSkill (from: $trimmedPersona)';
      final commitPaths = <String>[
        p.posix.join('shared', 'skills', trimmedSkill),
        ?proposalRelPosix,
      ];

      final cli = driver.cliRunner;
      final commitRes = await cli.commitPaths(
        message: commitDescription,
        paths: commitPaths,
        workingDirectory: normHome,
      );
      if (!commitRes.ok) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_PROMOTE_SHARED_COMMIT_FAILED',
            message:
                'jj commit failed while promoting shared skill "$trimmedSkill": ${commitRes.error!.message}',
            recoverable: false,
          ),
        );
      }

      final jjChangeId = await cli.readShortChangeId(
        rev: '@-',
        workingDirectory: normHome,
      );

      return SyscallResult<SharedSkillPromoteResult>.success(
        SharedSkillPromoteResult(
          personaId: trimmedPersona,
          skillName: trimmedSkill,
          sharedSkillPath: p.posix.join(
            'shared',
            'skills',
            trimmedSkill,
            'SKILL.md',
          ),
          copiedResourceFiles: List<String>.unmodifiable(copiedRelPaths),
          proposalUpdated: proposalUpdated,
          proposalPath: proposalRelPosix,
          jjChangeId: (jjChangeId == null || jjChangeId.isEmpty)
              ? null
              : jjChangeId,
          commitDescription: commitDescription,
        ),
      );
    });
  }

  JjDriver _resolveDriver(String agentHomeDir) {
    if (jjDriver != null) {
      return jjDriver!;
    }
    return JjDriver.forWorkspace(
      agentHomeDir,
      lockRegistry: lockRegistry,
      jjExecutable: jjExecutable,
    );
  }

  static Future<void> _writeFileAtomic(String targetPath, String content) =>
      AtomicFileWriter.writeStringAtomic(targetPath, content);
}
