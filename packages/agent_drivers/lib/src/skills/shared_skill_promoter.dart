import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../jj/jj_driver.dart';
import '../jj/jj_repository_lock_registry.dart';
import 'skill_frontmatter_codec.dart';
import 'skill_mutation_driver.dart';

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
        if (bytes.contains(0)) {
          return const SyscallResult<SharedSkillPromoteResult>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_UTF8_OR_NUL',
              message: 'Source SKILL.md contains NUL bytes.',
              recoverable: false,
            ),
          );
        }
        rawSkillContent = utf8.decode(bytes, allowMalformed: false);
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
      final validatorErr = _validateSkillDocument(doc);
      if (validatorErr != null) {
        return SyscallResult<SharedSkillPromoteResult>.failure(validatorErr);
      }

      final resourceRes = await _collectAndValidateResources(sourceSkillDir);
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

      final env = JjDriver.buildNonInteractiveEnvironment();
      final commitProc = await Process.run(
        driver.jjExecutable,
        <String>[
          '--no-pager',
          'commit',
          '-m',
          commitDescription,
          ...commitPaths,
        ],
        workingDirectory: normHome,
        runInShell: false,
        environment: env,
      );
      if (commitProc.exitCode != 0) {
        return SyscallResult<SharedSkillPromoteResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_PROMOTE_SHARED_COMMIT_FAILED',
            message:
                'jj commit failed while promoting shared skill "$trimmedSkill": ${commitProc.stderr}',
            recoverable: false,
          ),
        );
      }

      final idProc = await Process.run(
        driver.jjExecutable,
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@-',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: normHome,
        runInShell: false,
        environment: env,
      );
      final jjChangeId =
          idProc.exitCode == 0 ? (idProc.stdout as String).trim() : null;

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

  static SyscallError? _validateSkillDocument(ParsedSkillDocument doc) {
    final rawDesc = doc.metadata['description'];
    if (rawDesc is! String) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_DESCRIPTION',
        message: 'Skill frontmatter must include a string "description".',
        recoverable: true,
      );
    }
    if (rawDesc.contains('\u0000') ||
        rawDesc.contains('\n') ||
        rawDesc.contains('\r')) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_DESCRIPTION',
        message:
            'Skill description must be a single line without newlines or NUL bytes.',
        recoverable: true,
      );
    }
    final trimmedDesc = rawDesc.trim();
    if (trimmedDesc.isEmpty ||
        trimmedDesc.length > SkillMutationDriver.maxDescriptionChars) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_DESCRIPTION',
        message:
            'Skill description must be 1..${SkillMutationDriver.maxDescriptionChars} characters (got ${trimmedDesc.length}).',
        recoverable: true,
      );
    }

    if (doc.bodyMarkdown.contains('\u0000')) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_UTF8_OR_NUL',
        message: 'Skill bodyMarkdown contains NUL bytes.',
        recoverable: true,
      );
    }
    final lineCount = doc.bodyMarkdown.isEmpty
        ? 0
        : const LineSplitter().convert(doc.bodyMarkdown).length;
    if (lineCount > SkillMutationDriver.maxSkillBodyLines) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'SKILL_BODY_TOO_LONG',
        message:
            'Skill bodyMarkdown exceeds ${SkillMutationDriver.maxSkillBodyLines} lines (got $lineCount).',
        recoverable: true,
      );
    }
    return null;
  }

  static Future<SyscallResult<Map<String, String>>>
      _collectAndValidateResources(Directory skillDir) async {
    final resources = <String, String>{};
    final entities = skillDir.listSync(recursive: true, followLinks: false);

    for (final entity in entities) {
      final relNative = p.relative(entity.path, from: skillDir.path);
      final relPosix = relNative.replaceAll('\\', '/');
      final segments =
          relPosix.split('/').where((s) => s.isNotEmpty).toList(growable: false);
      if (segments.isEmpty) {
        continue;
      }

      if (entity is Link) {
        return SyscallResult<Map<String, String>>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'SYMLINK_NOT_ALLOWED',
            message:
                'Symlink "$relPosix" is not allowed inside a promoted skill directory.',
            recoverable: false,
          ),
        );
      }

      for (final seg in segments) {
        if (seg == '.' || seg == '..' || _isProtectedSegment(seg)) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_SKILL_RESOURCE',
              message:
                  'Disallowed path segment "$seg" in skill resource "$relPosix".',
              recoverable: false,
            ),
          );
        }
      }

      if (segments.length == 1 && segments.first == 'SKILL.md') {
        continue;
      }

      final topDir = segments.first;
      if (!SkillMutationDriver.allowedResourcePrefixes.contains(topDir)) {
        return SyscallResult<Map<String, String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SKILL_RESOURCE',
            message:
                'Unexpected file or directory "$relPosix": only SKILL.md and references/, templates/, scripts/ are permitted.',
            recoverable: false,
          ),
        );
      }

      if (entity is Directory) {
        continue;
      }

      if (entity is File) {
        final List<int> bytes;
        try {
          bytes = await entity.readAsBytes();
        } on FileSystemException catch (e) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'INVALID_SKILL_RESOURCE',
              message: 'Failed to read skill resource "$relPosix": ${e.message}',
              recoverable: false,
            ),
          );
        }

        if (bytes.length > SkillMutationDriver.maxResourceFileBytes) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_SKILL_RESOURCE',
              message:
                  'Skill resource "$relPosix" exceeds ${SkillMutationDriver.maxResourceFileBytes} bytes.',
              recoverable: false,
            ),
          );
        }
        if (bytes.contains(0)) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_SKILL_RESOURCE',
              message:
                  'Skill resource "$relPosix" appears to be binary (contains NUL bytes).',
              recoverable: false,
            ),
          );
        }

        final String decodedText;
        try {
          decodedText = utf8.decode(bytes, allowMalformed: false);
        } on FormatException {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_SKILL_RESOURCE',
              message: 'Skill resource "$relPosix" is not valid UTF-8 text.',
              recoverable: false,
            ),
          );
        }

        resources[relPosix] = decodedText;
      }
    }

    return SyscallResult<Map<String, String>>.success(resources);
  }

  static bool _isProtectedSegment(String segment) {
    final lower = segment.toLowerCase();
    return lower == '.jj' ||
        lower == '.git' ||
        lower == '.agent_os' ||
        lower == '.env' ||
        lower.startsWith('.env.');
  }

  static Future<void> _writeFileAtomic(String targetPath, String content) async {
    final targetFile = File(targetPath);
    await targetFile.parent.create(recursive: true);
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    try {
      await tmpFile.writeAsString(content, flush: true);
      const retryDelaysMs = <int>[15, 40, 80, 150];
      for (var attempt = 0; attempt <= retryDelaysMs.length; attempt++) {
        try {
          await tmpFile.rename(targetPath);
          return;
        } on FileSystemException {
          if (attempt == retryDelaysMs.length) {
            rethrow;
          }
          await Future<void>.delayed(
            Duration(milliseconds: retryDelaysMs[attempt]),
          );
        }
      }
    } catch (_) {
      if (tmpFile.existsSync()) {
        try {
          await tmpFile.delete();
        } on Object {
          // Best-effort cleanup.
        }
      }
      rethrow;
    }
  }
}
