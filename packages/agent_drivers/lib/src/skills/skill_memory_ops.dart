import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../fs/cas_file_editor.dart';
import 'skill_frontmatter_codec.dart';
import 'skill_mutation_validator.dart';

/// Episodic journal append and `MEMORY.md` consolidation operations shared by `SkillMutationDriver` ([D-810], [D-1308]).
///
/// Uses [CasFileEditor.atomicWriteString] for atomic UTF-8 file persistence.
class SkillMemoryOps {
  const SkillMemoryOps({
    required this.personaHostDir,
    required this.personaRelativeDir,
    required this.allowMemoryConsolidate,
    required this.clock,
  });

  final String personaHostDir;
  final String personaRelativeDir;
  final bool allowMemoryConsolidate;
  final DateTime Function() clock;

  /// Appends a timestamped learning entry to `journal/YYYY-MM-DD.md`.
  Future<SyscallResult<({Map<String, dynamic> payload, String dateFile, String virtualPath})>>
      memoryJournalAppend({
    required String entryMarkdown,
    List<String> tags = const <String>[],
  }) async {
    final nulErr = SkillMutationValidator.checkUtf8AndNoNul(
      entryMarkdown,
      fieldName: 'entryMarkdown',
    );
    if (nulErr != null) {
      return SyscallResult<
          ({Map<String, dynamic> payload, String dateFile, String virtualPath})>.failure(
        nulErr,
      );
    }
    final trimmed = entryMarkdown.trim();
    if (trimmed.isEmpty ||
        trimmed.length > SkillMutationValidator.maxJournalEntryChars) {
      return SyscallResult<
          ({Map<String, dynamic> payload, String dateFile, String virtualPath})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_JOURNAL_ENTRY',
          message:
              'entryMarkdown must be 1..${SkillMutationValidator.maxJournalEntryChars} characters (got ${trimmed.length}).',
          recoverable: true,
        ),
      );
    }

    final cleanTags = <String>[];
    for (final tag in tags) {
      final tagErr = SkillMutationValidator.checkUtf8AndNoNul(
        tag,
        fieldName: 'tags',
      );
      if (tagErr != null) {
        return SyscallResult<
            ({Map<String, dynamic> payload, String dateFile, String virtualPath})>.failure(
          tagErr,
        );
      }
      final t = tag.trim();
      if (t.isNotEmpty) {
        cleanTags.add(t);
      }
    }

    final now = clock().toUtc();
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
    final writeRes = await CasFileEditor.atomicWriteString(
      journalFile.path,
      nextContent,
    );
    if (!writeRes.ok) {
      return SyscallResult<
          ({Map<String, dynamic> payload, String dateFile, String virtualPath})>.failure(
        writeRes.error!,
      );
    }

    final relVirtual = personaRelativeDir.isEmpty
        ? '/workspace/journal/$dateStr.md'
        : '/workspace/$personaRelativeDir/journal/$dateStr.md';

    return SyscallResult<
        ({Map<String, dynamic> payload, String dateFile, String virtualPath})>.success(
      (
        payload: <String, dynamic>{
          'status': 'appended',
          'date': dateStr,
          'virtualPath': relVirtual,
          'tags': cleanTags,
        },
        dateFile: '$dateStr.md',
        virtualPath: relVirtual,
      ),
    );
  }

  /// Consolidates `MEMORY.md` atomically during sleep/memory_consolidate jobs.
  Future<SyscallResult<({Map<String, dynamic> payload, String virtualPath})>>
      memoryConsolidate({
    required String updatedMemoryMarkdown,
  }) async {
    if (!allowMemoryConsolidate) {
      return const SyscallResult<
          ({Map<String, dynamic> payload, String virtualPath})>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'CONSOLIDATE_REQUIRES_SLEEP_JOB',
          message:
              'sys_memory_consolidate is only permitted during sleep/memory_consolidate jobs.',
          recoverable: false,
        ),
      );
    }

    final nulErr = SkillMutationValidator.checkUtf8AndNoNul(
      updatedMemoryMarkdown,
      fieldName: 'updatedMemoryMarkdown',
    );
    if (nulErr != null) {
      return SyscallResult<
          ({Map<String, dynamic> payload, String virtualPath})>.failure(nulErr);
    }

    final stripped =
        SkillFrontmatterCodec.stripLeadingFrontmatter(updatedMemoryMarkdown)
            .trim();
    if (stripped.isEmpty ||
        stripped.length > SkillMutationValidator.maxMemoryConsolidateChars) {
      return SyscallResult<
          ({Map<String, dynamic> payload, String virtualPath})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MEMORY_CONSOLIDATION_TOO_LARGE',
          message:
              'updatedMemoryMarkdown must be 1..${SkillMutationValidator.maxMemoryConsolidateChars} characters after stripping frontmatter (got ${stripped.length}).',
          recoverable: true,
          hint:
              'Distill older entries so MEMORY.md fits within ${SkillMutationValidator.maxMemoryConsolidateChars} characters.',
        ),
      );
    }

    final memoryFile = File(p.join(personaHostDir, 'MEMORY.md'));
    final writeRes = await CasFileEditor.atomicWriteString(
      memoryFile.path,
      '$stripped\n',
    );
    if (!writeRes.ok) {
      return SyscallResult<
          ({Map<String, dynamic> payload, String virtualPath})>.failure(
        writeRes.error!,
      );
    }

    final relVirtual = personaRelativeDir.isEmpty
        ? '/workspace/MEMORY.md'
        : '/workspace/$personaRelativeDir/MEMORY.md';

    return SyscallResult<
        ({Map<String, dynamic> payload, String virtualPath})>.success(
      (
        payload: <String, dynamic>{
          'status': 'consolidated',
          'virtualPath': relVirtual,
          'charLength': stripped.length,
        },
        virtualPath: relVirtual,
      ),
    );
  }
}
