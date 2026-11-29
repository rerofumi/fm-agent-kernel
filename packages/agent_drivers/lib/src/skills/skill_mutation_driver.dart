import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'skill_frontmatter_codec.dart';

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

/// Kernel-validated driver for the 7 `CapRight.skillGrow` mutation syscalls ([D-810]).
///
/// Operates exclusively inside the isolated retrospective workspace [workspaceRoot]
/// for a single target [personaId] (`'default'` -> root; otherwise `profiles/<personaId>`).
class SkillMutationDriver {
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
        _clock = clock ?? DateTime.now;

  static const int maxDescriptionChars = 200;
  static const int maxSkillBodyLines = 300;
  static const int maxMemoryConsolidateChars = 12000;
  static const int maxJournalEntryChars = 4000;
  static const int maxResourceFileBytes = 64 * 1024;

  static const Set<String> allowedResourcePrefixes = <String>{
    'references',
    'templates',
    'scripts',
  };

  final String workspaceRoot;
  final String personaId;
  final Set<CapRight> _personaAllowedCapabilitiesCeiling;
  final bool allowMemoryConsolidate;
  final DateTime Function() _clock;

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

  Future<SyscallResult<Map<String, dynamic>>> skillNoop({
    required String reason,
  }) async {
    final nulErr = _checkUtf8AndNoNul(reason, fieldName: 'reason');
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

  Future<SyscallResult<Map<String, dynamic>>> skillCreate({
    required String name,
    required String description,
    required String bodyMarkdown,
    List<String> requiredCapabilities = const <String>[],
    Map<String, String> references = const <String, String>{},
  }) async {
    final trimmedName = name.trim();
    final nameErr = _validateSkillName(trimmedName);
    if (nameErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nameErr);
    }

    final descErr = _validateDescription(description);
    if (descErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(descErr);
    }
    final trimmedDesc = description.trim();

    final bodyNulErr = _checkUtf8AndNoNul(bodyMarkdown, fieldName: 'bodyMarkdown');
    if (bodyNulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyNulErr);
    }
    final cleanBody = SkillFrontmatterCodec.stripLeadingFrontmatter(bodyMarkdown);
    final bodyLineErr = _validateSkillBodyLines(cleanBody);
    if (bodyLineErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyLineErr);
    }

    final capsRes = _validateAndParseCapabilities(requiredCapabilities);
    if (!capsRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(capsRes.error!);
    }

    final refErr = _validateResourceMap(references);
    if (refErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(refErr);
    }

    // Duplicate & similarity guard across personal + shared skills ([D-810] §3.3(4)).
    final similarErr = _checkSimilarityGuard(
      newName: trimmedName,
      newDescription: trimmedDesc,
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
    await _writeFileAtomic(skillFile, encoded);

    for (final entry in references.entries) {
      final relPosix = entry.key.trim();
      final resPath = p.joinAll(<String>[skillDir, ...relPosix.split('/')]);
      await _writeFileAtomic(resPath, entry.value);
    }

    final fileSha = sha256.convert(utf8.encode(encoded)).toString();
    final virtualPath = '${VfsNamespace.skillsVirtualRoot}/$trimmedName/SKILL.md';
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
  // 3. sys_skill_patch
  // ---------------------------------------------------------------------------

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
    final nameErr = _validateSkillName(trimmedName);
    if (nameErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nameErr);
    }

    for (final pair in <MapEntry<String, String>>[
      MapEntry<String, String>('summaryOfLearning', summaryOfLearning),
      MapEntry<String, String>('oldBlock', oldBlock),
      MapEntry<String, String>('newBlock', newBlock),
    ]) {
      final err = _checkUtf8AndNoNul(pair.value, fieldName: pair.key);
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
      final descErr = _validateDescription(updatedDescription);
      if (descErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(descErr);
      }
    }

    final refErr = _validateResourceMap(referenceFiles);
    if (refErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(refErr);
    }

    final skillDir = p.join(personaSkillsHostDir, trimmedName);
    final skillFile = File(p.join(skillDir, 'SKILL.md'));
    if (!skillFile.existsSync()) {
      final sharedFile = File(p.join(sharedSkillsHostDir, trimmedName, 'SKILL.md'));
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
    final normalizedOld = oldBlock.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final strippedNew = SkillFrontmatterCodec.stripLeadingFrontmatter(newBlock);

    final matchCount = _countOccurrences(existing.bodyMarkdown, normalizedOld);
    if (matchCount == 0) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PATCH_BLOCK_NOT_FOUND',
          message:
              'oldBlock was not found in personal skill "$trimmedName".',
          recoverable: true,
          hint: 'Read the latest skill body before patching.',
        ),
      );
    }
    if (matchCount > 1) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PATCH_BLOCK_AMBIGUOUS',
          message:
              'oldBlock matched $matchCount locations in "$trimmedName"; provide a more specific block.',
          recoverable: true,
        ),
      );
    }

    final updatedBody = SkillFrontmatterCodec.stripLeadingFrontmatter(
      existing.bodyMarkdown.replaceFirst(normalizedOld, strippedNew),
    );
    final bodyLineErr = _validateSkillBodyLines(updatedBody);
    if (bodyLineErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyLineErr);
    }

    final existingDesc = (existing.metadata['description'] as String?)?.trim() ?? '';
    final effectiveDesc = (updatedDescription ?? existingDesc).trim();
    if (effectiveDesc.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_DESCRIPTION',
          message: 'Skill description must be 1..200 characters without newlines.',
          recoverable: true,
        ),
      );
    }

    final existingCaps = _extractExistingCapabilities(existing.metadata);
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

    await _writeFileAtomic(skillFile.path, encoded);
    for (final entry in referenceFiles.entries) {
      final relPosix = entry.key.trim();
      final resPath = p.joinAll(<String>[skillDir, ...relPosix.split('/')]);
      await _writeFileAtomic(resPath, entry.value);
    }

    final fileSha = sha256.convert(utf8.encode(encoded)).toString();
    final virtualPath = '${VfsNamespace.skillsVirtualRoot}/$trimmedName/SKILL.md';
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
      final err = _validateSkillName(trimmed);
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
    final targetErr = _validateSkillName(trimmedTarget);
    if (targetErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(targetErr);
    }

    final descErr = _validateDescription(updatedDescription);
    if (descErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(descErr);
    }

    final bodyNulErr =
        _checkUtf8AndNoNul(mergedBodyMarkdown, fieldName: 'mergedBodyMarkdown');
    if (bodyNulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyNulErr);
    }
    final cleanBody =
        SkillFrontmatterCodec.stripLeadingFrontmatter(mergedBodyMarkdown);
    final bodyLineErr = _validateSkillBodyLines(cleanBody);
    if (bodyLineErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(bodyLineErr);
    }

    final capsRes = _validateAndParseCapabilities(requiredCapabilities);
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
        final parsed = SkillFrontmatterCodec.parse(await srcFile.readAsString());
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
    await _writeFileAtomic(targetSkillFile, encoded);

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

    final fileSha = sha256.convert(utf8.encode(encoded)).toString();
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

  Future<SyscallResult<Map<String, dynamic>>> skillProposeShared({
    required String name,
    required String reason,
  }) async {
    final trimmedName = name.trim();
    final nameErr = _validateSkillName(trimmedName);
    if (nameErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nameErr);
    }
    final reasonErr = _checkUtf8AndNoNul(reason, fieldName: 'reason');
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

    final skillFile = File(p.join(personaSkillsHostDir, trimmedName, 'SKILL.md'));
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
    await _writeFileAtomic(
      proposalHostPath,
      const JsonEncoder.withIndent('  ').convert(proposalPayload),
    );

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
  // 6. sys_memory_journal_append
  // ---------------------------------------------------------------------------

  Future<SyscallResult<Map<String, dynamic>>> memoryJournalAppend({
    required String entryMarkdown,
    List<String> tags = const <String>[],
  }) async {
    final nulErr =
        _checkUtf8AndNoNul(entryMarkdown, fieldName: 'entryMarkdown');
    if (nulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nulErr);
    }
    final trimmed = entryMarkdown.trim();
    if (trimmed.isEmpty || trimmed.length > maxJournalEntryChars) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_JOURNAL_ENTRY',
          message:
              'entryMarkdown must be 1..$maxJournalEntryChars characters (got ${trimmed.length}).',
          recoverable: true,
        ),
      );
    }

    final cleanTags = <String>[];
    for (final tag in tags) {
      final tagErr = _checkUtf8AndNoNul(tag, fieldName: 'tags');
      if (tagErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(tagErr);
      }
      final t = tag.trim();
      if (t.isNotEmpty) {
        cleanTags.add(t);
      }
    }

    final now = _clock().toUtc();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final journalFile = File(p.join(personaHostDir, 'journal', '$dateStr.md'));
    final existing =
        journalFile.existsSync() ? await journalFile.readAsString() : '';

    final header = StringBuffer()..write('## ${now.toIso8601String()}');
    if (cleanTags.isNotEmpty) {
      header.write(' [${cleanTags.join(', ')}]');
    }
    final entryBlock = '${header.toString()}\n\n$trimmed\n';
    final nextContent = existing.trimRight().isEmpty
        ? entryBlock
        : '${existing.trimRight()}\n\n$entryBlock';
    await _writeFileAtomic(journalFile.path, nextContent);

    final relVirtual = personaRelativeDir.isEmpty
        ? '/workspace/journal/$dateStr.md'
        : '/workspace/$personaRelativeDir/journal/$dateStr.md';
    _mutations.add(
      SkillMutationRecord(
        action: 'journal_append',
        target: '$dateStr.md',
        virtualPath: relVirtual,
      ),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'status': 'appended',
      'date': dateStr,
      'virtualPath': relVirtual,
      'tags': cleanTags,
    });
  }

  // ---------------------------------------------------------------------------
  // 7. sys_memory_consolidate
  // ---------------------------------------------------------------------------

  Future<SyscallResult<Map<String, dynamic>>> memoryConsolidate({
    required String updatedMemoryMarkdown,
  }) async {
    if (!allowMemoryConsolidate) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'CONSOLIDATE_REQUIRES_SLEEP_JOB',
          message:
              'sys_memory_consolidate is only permitted during sleep/memory_consolidate jobs.',
          recoverable: false,
        ),
      );
    }

    final nulErr = _checkUtf8AndNoNul(
      updatedMemoryMarkdown,
      fieldName: 'updatedMemoryMarkdown',
    );
    if (nulErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(nulErr);
    }

    final stripped =
        SkillFrontmatterCodec.stripLeadingFrontmatter(updatedMemoryMarkdown)
            .trim();
    if (stripped.isEmpty || stripped.length > maxMemoryConsolidateChars) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MEMORY_CONSOLIDATION_TOO_LARGE',
          message:
              'updatedMemoryMarkdown must be 1..$maxMemoryConsolidateChars characters after stripping frontmatter (got ${stripped.length}).',
          recoverable: true,
          hint:
              'Distill older entries so MEMORY.md fits within $maxMemoryConsolidateChars characters.',
        ),
      );
    }

    final memoryFile = File(p.join(personaHostDir, 'MEMORY.md'));
    await _writeFileAtomic(memoryFile.path, '$stripped\n');

    final relVirtual = personaRelativeDir.isEmpty
        ? '/workspace/MEMORY.md'
        : '/workspace/$personaRelativeDir/MEMORY.md';
    _mutations.add(
      SkillMutationRecord(
        action: 'memory_consolidate',
        target: 'MEMORY.md',
        virtualPath: relVirtual,
      ),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'status': 'consolidated',
      'virtualPath': relVirtual,
      'charLength': stripped.length,
    });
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
  List<SyscallDefinition> buildSyscallDefinitions() {
    return <SyscallDefinition>[
      SyscallDefinition(
        name: 'sys_skill_noop',
        requiredRight: CapRight.skillGrow,
        kind: 'other',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final reason = exec.args['reason'];
          if (reason is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message: 'Argument "reason" must be a string.',
                  recoverable: true,
                ),
              ),
            );
          }
          return skillNoop(reason: reason);
        },
      ),
      SyscallDefinition(
        name: 'sys_skill_create',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final name = exec.args['name'];
          final description = exec.args['description'];
          final bodyMarkdown = exec.args['bodyMarkdown'];
          if (name is! String ||
              description is! String ||
              bodyMarkdown is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message:
                      'Arguments "name", "description", and "bodyMarkdown" must be strings.',
                  recoverable: true,
                ),
              ),
            );
          }
          final rawCaps = exec.args['requiredCapabilities'];
          final caps = rawCaps is List
              ? rawCaps.whereType<String>().toList(growable: false)
              : const <String>[];
          final rawRefs = exec.args['references'];
          final refs = _coerceStringMap(rawRefs);
          if (rawRefs != null && refs == null) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message:
                      'Argument "references" must be a map of relative path -> UTF-8 string.',
                  recoverable: true,
                ),
              ),
            );
          }
          return skillCreate(
            name: name,
            description: description,
            bodyMarkdown: bodyMarkdown,
            requiredCapabilities: caps,
            references: refs ?? const <String, String>{},
          );
        },
      ),
      SyscallDefinition(
        name: 'sys_skill_patch',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final name = exec.args['name'];
          final summary = exec.args['summaryOfLearning'];
          final oldBlock = exec.args['oldBlock'];
          final newBlock = exec.args['newBlock'];
          if (name is! String ||
              summary is! String ||
              oldBlock is! String ||
              newBlock is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message:
                      'Arguments "name", "summaryOfLearning", "oldBlock", and "newBlock" must be strings.',
                  recoverable: true,
                ),
              ),
            );
          }
          final updatedDescription = exec.args['updatedDescription'];
          if (updatedDescription != null && updatedDescription is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message: 'Argument "updatedDescription" must be a string.',
                  recoverable: true,
                ),
              ),
            );
          }
          final rawRefs = exec.args['referenceFiles'];
          final refs = _coerceStringMap(rawRefs);
          if (rawRefs != null && refs == null) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message:
                      'Argument "referenceFiles" must be a map of relative path -> UTF-8 string.',
                  recoverable: true,
                ),
              ),
            );
          }
          return skillPatch(
            name: name,
            summaryOfLearning: summary,
            updatedDescription: updatedDescription as String?,
            oldBlock: oldBlock,
            newBlock: newBlock,
            resetToTentative: (exec.args['resetToTentative'] as bool?) ?? false,
            referenceFiles: refs ?? const <String, String>{},
          );
        },
      ),
      SyscallDefinition(
        name: 'sys_skill_consolidate',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final rawSources = exec.args['sourceSkillNames'];
          final targetName = exec.args['targetName'];
          final updatedDescription = exec.args['updatedDescription'];
          final mergedBodyMarkdown = exec.args['mergedBodyMarkdown'];
          if (rawSources is! List ||
              targetName is! String ||
              updatedDescription is! String ||
              mergedBodyMarkdown is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message:
                      'Invalid arguments for sys_skill_consolidate.',
                  recoverable: true,
                ),
              ),
            );
          }
          final sources =
              rawSources.whereType<String>().toList(growable: false);
          final rawCaps = exec.args['requiredCapabilities'];
          final caps = rawCaps is List
              ? rawCaps.whereType<String>().toList(growable: false)
              : const <String>[];
          return skillConsolidate(
            sourceSkillNames: sources,
            targetName: targetName,
            updatedDescription: updatedDescription,
            mergedBodyMarkdown: mergedBodyMarkdown,
            requiredCapabilities: caps,
          );
        },
      ),
      SyscallDefinition(
        name: 'sys_skill_propose_shared',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final name = exec.args['name'];
          final reason = exec.args['reason'];
          if (name is! String || reason is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message: 'Arguments "name" and "reason" must be strings.',
                  recoverable: true,
                ),
              ),
            );
          }
          return skillProposeShared(name: name, reason: reason);
        },
      ),
      SyscallDefinition(
        name: 'sys_memory_journal_append',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final entryMarkdown = exec.args['entryMarkdown'];
          if (entryMarkdown is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message: 'Argument "entryMarkdown" must be a string.',
                  recoverable: true,
                ),
              ),
            );
          }
          final rawTags = exec.args['tags'];
          final tags = rawTags is List
              ? rawTags.whereType<String>().toList(growable: false)
              : const <String>[];
          return memoryJournalAppend(
            entryMarkdown: entryMarkdown,
            tags: tags,
          );
        },
      ),
      SyscallDefinition(
        name: 'sys_memory_consolidate',
        requiredRight: CapRight.skillGrow,
        kind: 'edit',
        applyIoCap: false,
        evaluatePolicy: (_, _) async => RingDecision.allow,
        handler: (exec) {
          final updated = exec.args['updatedMemoryMarkdown'];
          if (updated is! String) {
            return Future<SyscallResult<Map<String, dynamic>>>.value(
              const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'INVALID_ARGS',
                  message:
                      'Argument "updatedMemoryMarkdown" must be a string.',
                  recoverable: true,
                ),
              ),
            );
          }
          return memoryConsolidate(updatedMemoryMarkdown: updated);
        },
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

  // ---------------------------------------------------------------------------
  // Kernel Validator helpers ([D-810] §3.3)
  // ---------------------------------------------------------------------------

  SyscallError? _validateSkillName(String name) {
    final nulErr = _checkUtf8AndNoNul(name, fieldName: 'name');
    if (nulErr != null) {
      return nulErr;
    }
    if (!SkillRegistry.isValidSkillName(name)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_NAME',
        message:
            'Invalid skill name "$name" (must match ${SkillRegistry.skillNamePattern.pattern} without path traversal).',
        recoverable: true,
      );
    }
    return null;
  }

  SyscallError? _validateDescription(String description) {
    final nulErr = _checkUtf8AndNoNul(description, fieldName: 'description');
    if (nulErr != null) {
      return nulErr;
    }
    final trimmed = description.trim();
    if (trimmed.isEmpty ||
        trimmed.length > maxDescriptionChars ||
        trimmed.contains('\n') ||
        trimmed.contains('\r')) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_DESCRIPTION',
        message:
            'Skill description must be 1..$maxDescriptionChars characters on a single line without newlines (got ${trimmed.length}).',
        recoverable: true,
      );
    }
    return null;
  }

  SyscallError? _validateSkillBodyLines(String cleanBody) {
    final trimmed = cleanBody.trim();
    if (trimmed.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_BODY',
        message: 'SKILL.md body must not be empty.',
        recoverable: true,
      );
    }
    final lineCount = const LineSplitter().convert(cleanBody).length;
    if (lineCount > maxSkillBodyLines) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'SKILL_BODY_TOO_LONG',
        message:
            'SKILL.md body has $lineCount lines, exceeding the $maxSkillBodyLines-line limit.',
        recoverable: true,
        hint:
            'Move verbose examples or reference tables into references/*.md files and keep SKILL.md within $maxSkillBodyLines lines.',
      );
    }
    return null;
  }

  SyscallResult<Set<CapRight>> _validateAndParseCapabilities(
    List<String> rawCaps,
  ) {
    final parsedCaps = <CapRight>{};
    for (final raw in rawCaps) {
      final nulErr = _checkUtf8AndNoNul(raw, fieldName: 'requiredCapabilities');
      if (nulErr != null) {
        return SyscallResult<Set<CapRight>>.failure(nulErr);
      }
      final cap = SkillRegistry.parseCapabilityName(raw);
      if (cap == null) {
        return SyscallResult<Set<CapRight>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'UNKNOWN_CAPABILITY',
            message: 'Unknown capability "$raw" in requiredCapabilities.',
            recoverable: true,
          ),
        );
      }
      if (!_personaAllowedCapabilitiesCeiling.contains(cap)) {
        return SyscallResult<Set<CapRight>>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'SKILL_CAPABILITY_ESCALATION_DENIED',
            message:
                'Capability "${cap.name}" exceeds persona "$personaId" CSpace ceiling.',
            recoverable: true,
            hint:
                'Remove "${cap.name}" from requiredCapabilities; skills cannot require rights beyond the persona normal ceiling.',
          ),
        );
      }
      parsedCaps.add(cap);
    }
    return SyscallResult<Set<CapRight>>.success(parsedCaps);
  }

  SyscallError? _validateResourceMap(Map<String, String> resources) {
    for (final entry in resources.entries) {
      final keyErr = _checkUtf8AndNoNul(entry.key, fieldName: 'resourcePath');
      if (keyErr != null) {
        return keyErr;
      }
      final valErr = _checkUtf8AndNoNul(entry.value, fieldName: entry.key);
      if (valErr != null) {
        return valErr;
      }
      final relPath = entry.key.trim();
      if (relPath.isEmpty ||
          relPath.startsWith('/') ||
          relPath.contains(r'\') ||
          relPath.contains('..')) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_RESOURCE_PATH',
          message:
              'Invalid skill resource path "$relPath": must be a relative POSIX path under references/, templates/, or scripts/.',
          recoverable: true,
        );
      }
      final segments = relPath.split('/');
      if (segments.length < 2 ||
          !allowedResourcePrefixes.contains(segments.first) ||
          segments.any((s) => s.isEmpty || s == '.' || s == '..') ||
          segments.any(_isProtectedSegment)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_RESOURCE_PATH',
          message:
              'Resource path "$relPath" must start with references/, templates/, or scripts/ and contain no protected segments.',
          recoverable: true,
        );
      }
      final byteLen = utf8.encode(entry.value).length;
      if (byteLen > maxResourceFileBytes) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SKILL_RESOURCE_PATH',
          message:
              'Resource "$relPath" is $byteLen bytes, exceeding the $maxResourceFileBytes-byte limit.',
          recoverable: true,
        );
      }
    }
    return null;
  }

  SyscallError? _checkSimilarityGuard({
    required String newName,
    required String newDescription,
  }) {
    final existingSkills = _scanExistingSkillsForSimilarity();
    final newLower = newName.toLowerCase();
    final newNameTokens = wordTokens(newName);
    final newDescTokens = mixedTokens('$newName $newDescription');

    final matches = <Map<String, dynamic>>[];
    for (final existing in existingSkills) {
      final exact = existing.name.toLowerCase() == newLower;
      final nameSim = jaccard(newNameTokens, wordTokens(existing.name));
      final descSim = jaccard(
        newDescTokens,
        mixedTokens('${existing.name} ${existing.description}'),
      );
      if (exact ||
          nameSim >= 0.60 ||
          descSim >= 0.55 ||
          (nameSim >= 0.40 && descSim >= 0.40)) {
        matches.add(<String, dynamic>{
          'name': existing.name,
          'scope': existing.scope,
          'description': existing.description,
          'nameSimilarity': double.parse(nameSim.toStringAsFixed(3)),
          'descriptionSimilarity': double.parse(descSim.toStringAsFixed(3)),
        });
      }
    }

    if (matches.isNotEmpty) {
      return SyscallError(
        code: SyscallErrorCode.eexist,
        reason: 'SIMILAR_SKILL_EXISTS',
        message:
            'A skill with the same or highly similar name/description already exists.',
        recoverable: true,
        hint:
            'Use sys_skill_patch on the existing skill instead of creating a duplicate.',
        details: <String, dynamic>{
          'similarSkills': matches,
        },
      );
    }
    return null;
  }

  List<_ExistingSkillSummary> _scanExistingSkillsForSimilarity() {
    final result = <_ExistingSkillSummary>[];
    final roots = <MapEntry<String, String>>[
      MapEntry<String, String>(personaSkillsHostDir, 'persona'),
      MapEntry<String, String>(sharedSkillsHostDir, 'shared'),
    ];
    for (final root in roots) {
      final dir = Directory(root.key);
      if (!dir.existsSync()) {
        continue;
      }
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! Directory) {
          continue;
        }
        final skillMd = File(p.join(entity.path, 'SKILL.md'));
        if (!skillMd.existsSync()) {
          continue;
        }
        try {
          final content = skillMd.readAsStringSync();
          final parsed = SkillFrontmatterCodec.parse(content);
          if (!parsed.ok) {
            continue;
          }
          final meta = parsed.document!.metadata;
          final sName =
              (meta['name'] is String && (meta['name'] as String).trim().isNotEmpty)
                  ? (meta['name'] as String).trim()
                  : p.basename(entity.path);
          final sDesc = (meta['description'] is String)
              ? (meta['description'] as String).trim()
              : '';
          result.add(
            _ExistingSkillSummary(
              name: sName,
              description: sDesc,
              scope: root.value,
            ),
          );
        } on Object {
          // Ignore unreadable entries during similarity scan.
        }
      }
    }
    return result;
  }

  static Set<CapRight> _extractExistingCapabilities(
    Map<String, dynamic> metadata,
  ) {
    final raw = metadata['required_capabilities'];
    if (raw is! List) {
      return const <CapRight>{};
    }
    final caps = <CapRight>{};
    for (final item in raw) {
      if (item is String) {
        final cap = SkillRegistry.parseCapabilityName(item);
        if (cap != null) {
          caps.add(cap);
        }
      }
    }
    return caps;
  }

  static SyscallError? _checkUtf8AndNoNul(
    String value, {
    required String fieldName,
  }) {
    if (value.contains('\u0000')) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_UTF8_OR_NUL',
        message: 'Argument "$fieldName" contains NUL bytes.',
        recoverable: true,
      );
    }
    return null;
  }

  static bool _isProtectedSegment(String segment) {
    final lower = segment.toLowerCase();
    return lower == '.jj' ||
        lower == '.git' ||
        lower == '.agent_os' ||
        lower == '.env' ||
        lower.startsWith('.env.');
  }

  static Map<String, String>? _coerceStringMap(dynamic raw) {
    if (raw == null) {
      return const <String, String>{};
    }
    if (raw is! Map) {
      return null;
    }
    final out = <String, String>{};
    for (final entry in raw.entries) {
      if (entry.key is! String || entry.value is! String) {
        return null;
      }
      out[entry.key as String] = entry.value as String;
    }
    return out;
  }

  static int _countOccurrences(String haystack, String needle) {
    var count = 0;
    var index = 0;
    while (true) {
      final found = haystack.indexOf(needle, index);
      if (found < 0) {
        break;
      }
      count += 1;
      index = found + needle.length;
    }
    return count;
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

  // ---------------------------------------------------------------------------
  // Deterministic tokenizers & Jaccard similarity (English + CJK) ([D-810])
  // ---------------------------------------------------------------------------

  /// Lowercased ASCII/alphanumeric word tokens of length >= 2 split on `[._\-\s/]+`.
  static Set<String> wordTokens(String input) {
    final lower = input.toLowerCase();
    final parts = lower.split(RegExp(r'[._\-\s/:,;()\[\]{}]+'));
    final tokens = <String>{};
    for (final part in parts) {
      final trimmed = part.trim();
      if (trimmed.length >= 2) {
        tokens.add(trimmed);
      }
    }
    return tokens;
  }

  /// Combines [wordTokens] with CJK/Japanese character bigrams (`codeUnit >= 0x3000`).
  static Set<String> mixedTokens(String input) {
    final tokens = wordTokens(input);
    final cjkRun = StringBuffer();
    void flushRun() {
      final run = cjkRun.toString();
      cjkRun.clear();
      if (run.length < 2) {
        return;
      }
      for (var i = 0; i < run.length - 1; i++) {
        tokens.add(run.substring(i, i + 2));
      }
    }

    for (final unit in input.codeUnits) {
      if (unit >= 0x3000) {
        cjkRun.writeCharCode(unit);
      } else {
        flushRun();
      }
    }
    flushRun();
    return tokens;
  }

  /// Jaccard similarity coefficient `|A ∩ B| / |A ∪ B|` (0.0 when both sets are empty).
  static double jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty && b.isEmpty) {
      return 0.0;
    }
    final intersection = a.intersection(b).length;
    final union = a.length + b.length - intersection;
    if (union == 0) {
      return 0.0;
    }
    return intersection / union;
  }
}

class _ExistingSkillSummary {
  const _ExistingSkillSummary({
    required this.name,
    required this.description,
    required this.scope,
  });

  final String name;
  final String description;
  final String scope;
}
