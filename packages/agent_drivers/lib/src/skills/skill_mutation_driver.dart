import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../fs/cas_file_editor.dart';
import 'skill_frontmatter_codec.dart';
import 'skill_memory_ops.dart';
import 'skill_mutation_syscalls.dart';
import 'skill_mutation_validator.dart';

/// Recorded mutation event emitted by [SkillMutationDriver] during a retrospective run ([D-810], [D-811]).
class SkillMutationRecord {
  const SkillMutationRecord({
    required this.action,
    required this.target,
    this.virtualPath,
    this.version,
    this.maturity,
    this.summary,
  });

  final String action;
  final String target;
  final String? virtualPath;
  final int? version;
  final SkillMaturity? maturity;
  final String? summary;
}

/// Kernel-validated driver for the 7 `CapRight.skillGrow` mutation syscalls ([D-810], [D-1308]).
///
/// Operates exclusively inside the isolated retrospective workspace [workspaceRoot]
/// for a single target [personaId] (`'default'` -> root; otherwise `profiles/<personaId>`).
/// Delegates validation & similarity checks to [SkillMutationValidator] / [SkillSimilarityGuard],
/// episodic memory operations to [SkillMemoryOps], block replacement & atomic writes
/// to [CasFileEditor], and syscall registration to [SkillMutationSyscalls].
class SkillMutationDriver implements SkillMutationSyscallHost {
  SkillMutationDriver({
    required this.workspaceRoot,
    required this.personaId,
    required Set<CapRight> personaAllowedCapabilitiesCeiling,
    this.allowMemoryConsolidate = false,
    DateTime Function()? clock,
  })  : _personaAllowedCapabilitiesCeiling = Set<CapRight>.unmodifiable(
          Set<CapRight>.from(personaAllowedCapabilitiesCeiling)
            ..remove(CapRight.skillGrow)
            ..remove(CapRight.admin),
        ),
        _clock = clock ?? DateTime.now {
    _memoryOps = SkillMemoryOps(
      personaHostDir: personaHostDir,
      personaRelativeDir: personaRelativeDir,
      allowMemoryConsolidate: allowMemoryConsolidate,
      clock: _clock,
    );
  }

  static const int maxDescriptionChars =
      SkillMutationValidator.maxDescriptionChars;
  static const int maxSkillBodyLines =
      SkillMutationValidator.maxSkillBodyLines;
  static const int maxMemoryConsolidateChars =
      SkillMutationValidator.maxMemoryConsolidateChars;
  static const int maxJournalEntryChars =
      SkillMutationValidator.maxJournalEntryChars;
  static const int maxResourceFileBytes =
      SkillMutationValidator.maxResourceFileBytes;
  static const Set<String> allowedResourcePrefixes =
      SkillMutationValidator.allowedResourcePrefixes;

  final String workspaceRoot;
  final String personaId;
  final Set<CapRight> _personaAllowedCapabilitiesCeiling;
  final bool allowMemoryConsolidate;
  final DateTime Function() _clock;
  late final SkillMemoryOps _memoryOps;

  final List<SkillMutationRecord> _mutations = <SkillMutationRecord>[];
  String? _noopReason;

  /// All mutations applied by this driver instance in chronological order.
  List<SkillMutationRecord> get mutations =>
      List<SkillMutationRecord>.unmodifiable(_mutations);

  /// Whether at least one file/skill/memory mutation was performed.
  bool get hasMutations => _mutations.isNotEmpty;

  /// Distinct skill names created, patched, consolidated, or proposed.
  List<String> get mutatedSkillNames {
    final seen = <String>{};
    final out = <String>[];
    for (final m in _mutations) {
      if (m.action == 'create' ||
          m.action == 'patch' ||
          m.action == 'consolidate' ||
          m.action == 'propose_shared') {
        if (seen.add(m.target)) {
          out.add(m.target);
        }
      }
    }
    return List<String>.unmodifiable(out);
  }

  /// Whether `sys_memory_journal_append` was performed.
  bool get journalAppended =>
      _mutations.any((m) => m.action == 'journal_append');

  /// Whether `sys_memory_consolidate` was performed.
  bool get memoryConsolidated =>
      _mutations.any((m) => m.action == 'memory_consolidate');

  /// Last `sys_skill_noop` reason if called.
  String? get noopReason => _noopReason;

  /// Relative directory of the target persona inside [workspaceRoot].
  String get personaRelativeDir =>
      personaId == 'default' ? '' : p.posix.join('profiles', personaId);

  /// Absolute host directory of the target persona inside [workspaceRoot].
  String get personaHostDir => personaId == 'default'
      ? p.normalize(workspaceRoot)
      : p.normalize(p.join(workspaceRoot, 'profiles', personaId));

  /// Absolute host directory for this persona's personal skills.
  String get personaSkillsHostDir => p.join(personaHostDir, 'skills');

  /// Absolute host directory for shared skills in [workspaceRoot].
  String get sharedSkillsHostDir => p.join(workspaceRoot, 'shared', 'skills');

  // ---------------------------------------------------------------------------
  // 1. sys_skill_noop
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> skillNoop({
    required String reason,
  }) async {
    final nulErr = SkillMutationValidator.checkUtf8AndNoNul(
      reason,
      fieldName: 'reason',
    );
    if (nulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nulErr);
    }
    final trimmed = reason.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "reason" must be a non-empty string.',
          recoverable: true,
        ),
      );
    }
    _noopReason = trimmed;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'status': 'noop',
      'reason': trimmed,
    });
  }

  // ---------------------------------------------------------------------------
  // 2. sys_skill_create
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> skillCreate({
    required String name,
    required String description,
    required String bodyMarkdown,
    List<String> requiredCapabilities = const <String>[],
    Map<String, String> references = const <String, String>{},
  }) async {
    final trimmedName = name.trim();
    final nameErr = SkillMutationValidator.validateSkillName(trimmedName);
    if (nameErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nameErr);
    }

    final descErr = SkillMutationValidator.validateDescription(description);
    if (descErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(descErr);
    }
    final trimmedDesc = description.trim();

    final bodyNulErr = SkillMutationValidator.checkUtf8AndNoNul(
      bodyMarkdown,
      fieldName: 'bodyMarkdown',
    );
    if (bodyNulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyNulErr);
    }
    final cleanBody =
        SkillFrontmatterCodec.stripLeadingFrontmatter(bodyMarkdown);
    final bodyLineErr =
        SkillMutationValidator.validateSkillBodyLines(cleanBody);
    if (bodyLineErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyLineErr);
    }

    final capsRes = SkillMutationValidator.validateAndParseCapabilities(
      requiredCapabilities,
      ceiling: _personaAllowedCapabilitiesCeiling,
      personaId: personaId,
    );
    if (!capsRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(capsRes.error!);
    }

    final refErr = SkillMutationValidator.validateResourceMap(references);
    if (refErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(refErr);
    }

    // Duplicate & similarity guard across personal + shared skills ([D-810] §3.3(4)).
    final similarErr = SkillSimilarityGuard.checkSimilarityGuard(
      newName: trimmedName,
      newDescription: trimmedDesc,
      personaSkillsHostDir: personaSkillsHostDir,
      sharedSkillsHostDir: sharedSkillsHostDir,
    );
    if (similarErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(similarErr);
    }

    final nowUtc = _clock().toUtc().toIso8601String();
    final encoded = SkillFrontmatterCodec.encode(
      name: trimmedName,
      description: trimmedDesc,
      bodyMarkdown: cleanBody,
      requiredCapabilities: capsRes.value!,
      maturity: SkillMaturity.tentative,
      version: 1,
      stats: SkillTelemetryStats(
        activatedCount: 0,
        successCount: 0,
        reworkCount: 0,
        lastUpdatedAtUtc: nowUtc,
      ),
    );

    final skillDir = p.join(personaSkillsHostDir, trimmedName);
    final skillFile = p.join(skillDir, 'SKILL.md');
    final writeRes = await CasFileEditor.atomicWriteString(skillFile, encoded);
    if (!writeRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(writeRes.error!);
    }

    for (final entry in references.entries) {
      final relPosix = entry.key.trim();
      final resPath = p.joinAll(<String>[skillDir, ...relPosix.split('/')]);
      final resWrite = await CasFileEditor.atomicWriteString(
        resPath,
        entry.value,
      );
      if (!resWrite.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(resWrite.error!);
      }
    }

    final fileSha = writeRes.value!;
    final virtualPath =
        '${VfsNamespace.skillsVirtualRoot}/$trimmedName/SKILL.md';
    _mutations.add(
      SkillMutationRecord(
        action: 'create',
        target: trimmedName,
        virtualPath: virtualPath,
        version: 1,
        maturity: SkillMaturity.tentative,
        summary: trimmedDesc,
      ),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'name': trimmedName,
      'version': 1,
      'maturity': SkillMaturity.tentative.wireValue,
      'virtualPath': virtualPath,
      'sha256': fileSha,
      'resourceCount': references.length,
    });
  }

  // ---------------------------------------------------------------------------
  // 3. sys_skill_patch (reuses CasFileEditor [D-1308])
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> skillPatch({
    required String name,
    required String summaryOfLearning,
    String? updatedDescription,
    required String oldBlock,
    required String newBlock,
    bool resetToTentative = false,
    Map<String, String> referenceFiles = const <String, String>{},
  }) async {
    final trimmedName = name.trim();
    final nameErr = SkillMutationValidator.validateSkillName(trimmedName);
    if (nameErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nameErr);
    }

    for (final pair in <MapEntry<String, String>>[
      MapEntry<String, String>('summaryOfLearning', summaryOfLearning),
      MapEntry<String, String>('oldBlock', oldBlock),
      MapEntry<String, String>('newBlock', newBlock),
    ]) {
      final err = SkillMutationValidator.checkUtf8AndNoNul(
        pair.value,
        fieldName: pair.key,
      );
      if (err != null) {
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
    }

    if (summaryOfLearning.trim().isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "summaryOfLearning" must not be empty.',
          recoverable: true,
        ),
      );
    }
    if (oldBlock.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "oldBlock" must not be empty.',
          recoverable: true,
        ),
      );
    }

    if (updatedDescription != null) {
      final descErr =
          SkillMutationValidator.validateDescription(updatedDescription);
      if (descErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(descErr);
      }
    }

    final refErr = SkillMutationValidator.validateResourceMap(referenceFiles);
    if (refErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(refErr);
    }

    final skillDir = p.join(personaSkillsHostDir, trimmedName);
    final skillFile = File(p.join(skillDir, 'SKILL.md'));
    if (!skillFile.existsSync()) {
      final sharedFile =
          File(p.join(sharedSkillsHostDir, trimmedName, 'SKILL.md'));
      if (sharedFile.existsSync()) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'CANNOT_MUTATE_SHARED_SKILL',
            message:
                'Skill "$trimmedName" is a shared skill and cannot be patched directly.',
            recoverable: true,
          ),
        );
      }
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SKILL_NOT_FOUND',
          message: 'Personal skill "$trimmedName" does not exist.',
          recoverable: true,
        ),
      );
    }

    final rawContent = await skillFile.readAsString();
    final parsed = SkillFrontmatterCodec.parse(rawContent);
    if (!parsed.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_EXISTING_SKILL',
          message:
              'Failed to parse existing SKILL.md for "$trimmedName": ${parsed.errorMessage}',
          recoverable: false,
        ),
      );
    }
    final existing = parsed.document!;
    final strippedNew = SkillFrontmatterCodec.stripLeadingFrontmatter(newBlock);

    // Delegate unique block replacement & EOL handling to shared CasFileEditor ([D-1308]).
    final replaceRes = CasFileEditor.replaceUniqueBlock(
      text: existing.bodyMarkdown,
      oldBlock: oldBlock,
      newBlock: strippedNew,
      targetLabel: trimmedName,
      normalizeEolFallback: true,
      notFoundCode: SyscallErrorCode.enoent,
      notFoundReason: 'PATCH_BLOCK_NOT_FOUND',
      notFoundMessage:
          'oldBlock was not found in personal skill "$trimmedName".',
      notFoundHint: 'Read the latest skill body before patching.',
      ambiguousReason: 'PATCH_BLOCK_AMBIGUOUS',
      ambiguousHint: 'Provide a more specific block in oldBlock.',
    );
    if (!replaceRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(replaceRes.error!);
    }

    final updatedBody = SkillFrontmatterCodec.stripLeadingFrontmatter(
      replaceRes.value!.updatedText,
    );
    final bodyLineErr =
        SkillMutationValidator.validateSkillBodyLines(updatedBody);
    if (bodyLineErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyLineErr);
    }

    final existingDesc =
        (existing.metadata['description'] as String?)?.trim() ?? '';
    final effectiveDesc = (updatedDescription ?? existingDesc).trim();
    if (effectiveDesc.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_DESCRIPTION',
          message:
              'Skill description must be 1..200 characters without newlines.',
          recoverable: true,
        ),
      );
    }

    final existingCaps =
        SkillMutationValidator.extractExistingCapabilities(existing.metadata);
    final nextVersion = existing.version + 1;
    final nextMaturity =
        resetToTentative ? SkillMaturity.tentative : existing.maturity;
    final nowUtc = _clock().toUtc().toIso8601String();
    final nextStats = existing.stats.copyWith(lastUpdatedAtUtc: nowUtc);

    final encoded = SkillFrontmatterCodec.encode(
      name: trimmedName,
      description: effectiveDesc,
      bodyMarkdown: updatedBody,
      requiredCapabilities: existingCaps,
      maturity: nextMaturity,
      version: nextVersion,
      stats: nextStats,
    );

    final writeRes =
        await CasFileEditor.atomicWriteString(skillFile.path, encoded);
    if (!writeRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(writeRes.error!);
    }
    for (final entry in referenceFiles.entries) {
      final relPosix = entry.key.trim();
      final resPath = p.joinAll(<String>[skillDir, ...relPosix.split('/')]);
      final resWrite = await CasFileEditor.atomicWriteString(
        resPath,
        entry.value,
      );
      if (!resWrite.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(resWrite.error!);
      }
    }

    final fileSha = writeRes.value!;
    final virtualPath =
        '${VfsNamespace.skillsVirtualRoot}/$trimmedName/SKILL.md';
    _mutations.add(
      SkillMutationRecord(
        action: 'patch',
        target: trimmedName,
        virtualPath: virtualPath,
        version: nextVersion,
        maturity: nextMaturity,
        summary: summaryOfLearning.trim(),
      ),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'name': trimmedName,
      'version': nextVersion,
      'maturity': nextMaturity.wireValue,
      'virtualPath': virtualPath,
      'sha256': fileSha,
      'stats': nextStats.toJson(),
    });
  }

  // ---------------------------------------------------------------------------
  // 4. sys_skill_consolidate
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> skillConsolidate({
    required List<String> sourceSkillNames,
    required String targetName,
    required String updatedDescription,
    required String mergedBodyMarkdown,
    List<String> requiredCapabilities = const <String>[],
  }) async {
    final normalizedSources = <String>[];
    final seenLowerSources = <String>{};
    for (final raw in sourceSkillNames) {
      final trimmed = raw.trim();
      final err = SkillMutationValidator.validateSkillName(trimmed);
      if (err != null) {
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
      if (seenLowerSources.add(trimmed.toLowerCase())) {
        normalizedSources.add(trimmed);
      }
    }
    if (normalizedSources.length < 2) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message:
              'sourceSkillNames must contain at least 2 distinct personal skill names.',
          recoverable: true,
        ),
      );
    }

    final trimmedTarget = targetName.trim();
    final targetErr = SkillMutationValidator.validateSkillName(trimmedTarget);
    if (targetErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(targetErr);
    }

    final descErr =
        SkillMutationValidator.validateDescription(updatedDescription);
    if (descErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(descErr);
    }

    final bodyNulErr = SkillMutationValidator.checkUtf8AndNoNul(
      mergedBodyMarkdown,
      fieldName: 'mergedBodyMarkdown',
    );
    if (bodyNulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyNulErr);
    }
    final cleanBody =
        SkillFrontmatterCodec.stripLeadingFrontmatter(mergedBodyMarkdown);
    final bodyLineErr =
        SkillMutationValidator.validateSkillBodyLines(cleanBody);
    if (bodyLineErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyLineErr);
    }

    final capsRes = SkillMutationValidator.validateAndParseCapabilities(
      requiredCapabilities,
      ceiling: _personaAllowedCapabilitiesCeiling,
      personaId: personaId,
    );
    if (!capsRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(capsRes.error!);
    }

    // Verify all source skills exist as personal skills.
    ParsedSkillDocument? existingTargetDoc;
    for (final src in normalizedSources) {
      final srcFile = File(p.join(personaSkillsHostDir, src, 'SKILL.md'));
      if (!srcFile.existsSync()) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SKILL_NOT_FOUND',
            message: 'Source personal skill "$src" does not exist.',
            recoverable: true,
          ),
        );
      }
      if (src.toLowerCase() == trimmedTarget.toLowerCase()) {
        final parsed =
            SkillFrontmatterCodec.parse(await srcFile.readAsString());
        if (parsed.ok) {
          existingTargetDoc = parsed.document;
        }
      }
    }

    // If targetName is not one of the source skills, ensure it does not collide with another existing skill.
    if (!seenLowerSources.contains(trimmedTarget.toLowerCase())) {
      final targetPersonal =
          File(p.join(personaSkillsHostDir, trimmedTarget, 'SKILL.md'));
      final targetShared =
          File(p.join(sharedSkillsHostDir, trimmedTarget, 'SKILL.md'));
      if (targetPersonal.existsSync() || targetShared.existsSync()) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eexist,
            reason: 'SIMILAR_SKILL_EXISTS',
            message:
                'Target skill "$trimmedTarget" already exists outside sourceSkillNames.',
            recoverable: true,
          ),
        );
      }
    }

    final nowUtc = _clock().toUtc().toIso8601String();
    final nextVersion =
        existingTargetDoc != null ? existingTargetDoc.version + 1 : 1;
    final nextStats = (existingTargetDoc?.stats ?? const SkillTelemetryStats())
        .copyWith(lastUpdatedAtUtc: nowUtc);

    final encoded = SkillFrontmatterCodec.encode(
      name: trimmedTarget,
      description: updatedDescription.trim(),
      bodyMarkdown: cleanBody,
      requiredCapabilities: capsRes.value!,
      maturity: SkillMaturity.tentative,
      version: nextVersion,
      stats: nextStats,
    );

    final targetSkillFile =
        p.join(personaSkillsHostDir, trimmedTarget, 'SKILL.md');
    final writeRes =
        await CasFileEditor.atomicWriteString(targetSkillFile, encoded);
    if (!writeRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(writeRes.error!);
    }

    final removedSources = <String>[];
    for (final src in normalizedSources) {
      if (src.toLowerCase() == trimmedTarget.toLowerCase()) {
        continue;
      }
      final srcDir = Directory(p.join(personaSkillsHostDir, src));
      if (srcDir.existsSync()) {
        await srcDir.delete(recursive: true);
        removedSources.add(src);
      }
    }

    final fileSha = writeRes.value!;
    final virtualPath =
        '${VfsNamespace.skillsVirtualRoot}/$trimmedTarget/SKILL.md';
    _mutations.add(
      SkillMutationRecord(
        action: 'consolidate',
        target: trimmedTarget,
        virtualPath: virtualPath,
        version: nextVersion,
        maturity: SkillMaturity.tentative,
        summary: 'Consolidated ${normalizedSources.join(", ")} -> $trimmedTarget',
      ),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'name': trimmedTarget,
      'version': nextVersion,
      'maturity': SkillMaturity.tentative.wireValue,
      'virtualPath': virtualPath,
      'sha256': fileSha,
      'removedSources': removedSources,
    });
  }

  // ---------------------------------------------------------------------------
  // 5. sys_skill_propose_shared
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> skillProposeShared({
    required String name,
    required String reason,
  }) async {
    final trimmedName = name.trim();
    final nameErr = SkillMutationValidator.validateSkillName(trimmedName);
    if (nameErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nameErr);
    }
    final reasonErr = SkillMutationValidator.checkUtf8AndNoNul(
      reason,
      fieldName: 'reason',
    );
    if (reasonErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(reasonErr);
    }
    if (reason.trim().isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "reason" must not be empty.',
          recoverable: true,
        ),
      );
    }

    final skillFile =
        File(p.join(personaSkillsHostDir, trimmedName, 'SKILL.md'));
    if (!skillFile.existsSync()) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SKILL_NOT_FOUND',
          message: 'Personal skill "$trimmedName" does not exist.',
          recoverable: true,
        ),
      );
    }

    final rawContent = await skillFile.readAsString();
    final parsed = SkillFrontmatterCodec.parse(rawContent);
    if (!parsed.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_EXISTING_SKILL',
          message:
              'Failed to parse SKILL.md for "$trimmedName": ${parsed.errorMessage}',
          recoverable: false,
        ),
      );
    }
    final doc = parsed.document!;
    if (doc.maturity != SkillMaturity.verified &&
        doc.maturity != SkillMaturity.core) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'SKILL_NOT_VERIFIED_FOR_SHARED',
          message:
              'Only verified or core skills can be proposed for shared/skills (current maturity: ${doc.maturity.wireValue}).',
          recoverable: true,
          hint:
              'Wait until the skill reaches verified maturity (success_count >= 3 and success_rate >= 75%).',
        ),
      );
    }

    final nowUtc = _clock().toUtc().toIso8601String();
    final proposalFileName = 'shared_skill_${personaId}_$trimmedName.json';
    final proposalHostPath =
        p.join(workspaceRoot, 'board', 'proposals', proposalFileName);
    final proposalPayload = <String, dynamic>{
      'schemaVersion': 1,
      'status': 'proposed',
      'personaId': personaId,
      'skillName': trimmedName,
      'maturity': doc.maturity.wireValue,
      'version': doc.version,
      'stats': doc.stats.toJson(),
      'reason': reason.trim(),
      'proposedAtUtc': nowUtc,
      'sourceSkillPath': p.posix.join(
        personaRelativeDir.isEmpty ? '' : personaRelativeDir,
        'skills',
        trimmedName,
        'SKILL.md',
      ),
    };
    final writeRes = await CasFileEditor.atomicWriteString(
      proposalHostPath,
      const JsonEncoder.withIndent('  ').convert(proposalPayload),
    );
    if (!writeRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(writeRes.error!);
    }

    final proposalVirtualPath = '/workspace/board/proposals/$proposalFileName';
    _mutations.add(
      SkillMutationRecord(
        action: 'propose_shared',
        target: trimmedName,
        virtualPath: proposalVirtualPath,
        version: doc.version,
        maturity: doc.maturity,
        summary: reason.trim(),
      ),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'name': trimmedName,
      'status': 'proposed',
      'maturity': doc.maturity.wireValue,
      'proposalPath': proposalVirtualPath,
      'proposedAtUtc': nowUtc,
    });
  }

  // ---------------------------------------------------------------------------
  // 6. sys_memory_journal_append & 7. sys_memory_consolidate (delegated to SkillMemoryOps)
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<Map<String, dynamic>>> memoryJournalAppend({
    required String entryMarkdown,
    List<String> tags = const <String>[],
  }) async {
    final res = await _memoryOps.memoryJournalAppend(
      entryMarkdown: entryMarkdown,
      tags: tags,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    _mutations.add(
      SkillMutationRecord(
        action: 'journal_append',
        target: res.value!.dateFile,
        virtualPath: res.value!.virtualPath,
      ),
    );
    return SyscallResult<Map<String, dynamic>>.success(res.value!.payload);
  }

  @override
  Future<SyscallResult<Map<String, dynamic>>> memoryConsolidate({
    required String updatedMemoryMarkdown,
  }) async {
    final res = await _memoryOps.memoryConsolidate(
      updatedMemoryMarkdown: updatedMemoryMarkdown,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    _mutations.add(
      SkillMutationRecord(
        action: 'memory_consolidate',
        target: 'MEMORY.md',
        virtualPath: res.value!.virtualPath,
      ),
    );
    return SyscallResult<Map<String, dynamic>>.success(res.value!.payload);
  }

  // ---------------------------------------------------------------------------
  // SyscallGate registration & tool schemas
  // ---------------------------------------------------------------------------

  /// Registers all 7 `CapRight.skillGrow` syscalls on [gate].
  void registerSyscalls(SyscallGate gate) {
    for (final def in buildSyscallDefinitions()) {
      gate.registerSyscall(def);
    }
  }

  /// Builds [SyscallDefinition]s for all 7 skill/memory mutation syscalls ([D-810]).
  List<SyscallDefinition> buildSyscallDefinitions() =>
      SkillMutationSyscalls.buildSyscallDefinitions(this);

  /// Canonical tool schemas for retrospective/sleep sessions ([D-810]).
  static List<SyscallToolSchema> toolSchemas({
    bool includeMemoryConsolidate = false,
  }) =>
      SkillMutationSyscalls.toolSchemas(
        includeMemoryConsolidate: includeMemoryConsolidate,
      );

  // ---------------------------------------------------------------------------
  // Forwarded deterministic tokenizers & Jaccard similarity ([D-810])
  // ---------------------------------------------------------------------------

  static Set<String> wordTokens(String input) =>
      SkillSimilarityGuard.wordTokens(input);

  static Set<String> mixedTokens(String input) =>
      SkillSimilarityGuard.mixedTokens(input);

  static double jaccard(Set<String> a, Set<String> b) =>
      SkillSimilarityGuard.jaccard(a, b);
}
