import 'dart:io';
import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../jj/jj_driver.dart';
import 'skill_frontmatter_codec.dart';

/// Result of a non-LLM skill telemetry update and optional maturity promotion ([D-811]).
class SkillTelemetryUpdateResult {
  const SkillTelemetryUpdateResult({
    this.updatedSkills = const <String>[],
    this.promotedSkills = const <String>[],
    this.promotionChangeId,
  });

  /// Personal skills whose `stats` were updated on disk.
  final List<String> updatedSkills;

  /// Personal skills automatically promoted from `tentative` to `verified`.
  final List<String> promotedSkills;

  /// Short `jj` change ID of the `[growth:<personaId>] promote:` commit, if any.
  final String? promotionChangeId;

  bool get hasPromotions => promotedSkills.isNotEmpty;
}

/// Non-LLM skill usage telemetry updater and `tentative -> verified` auto-promoter ([D-811] §4.3).
///
/// Accepts an injected [JjDriver] so runtime callers can pass a `JjRepositoryLockRegistry`-backed
/// driver and serialize disk + `jj` commits safely across concurrent sessions.
class SkillTelemetryUpdater {
  SkillTelemetryUpdater({
    required this.jjDriver,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final JjDriver jjDriver;
  final DateTime Function() _clock;

  /// Updates `stats` for activated personal skills of [personaId] under [agentHomeDir]
  /// and automatically promotes qualifying `tentative` skills to `verified` ([D-811]).
  Future<SyscallResult<SkillTelemetryUpdateResult>> recordRunOutcome({
    required String agentHomeDir,
    required String personaId,
    required Iterable<String> activatedSkillNames,
    required bool succeeded,
    required String originSessionId,
    bool rollbackCorrection = false,
  }) {
    final distinctNames = <String>[];
    final seen = <String>{};
    for (final raw in activatedSkillNames) {
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed.toLowerCase())) {
        distinctNames.add(trimmed);
      }
    }
    if (distinctNames.isEmpty) {
      return Future<SyscallResult<SkillTelemetryUpdateResult>>.value(
        const SyscallResult<SkillTelemetryUpdateResult>.success(
          SkillTelemetryUpdateResult(),
        ),
      );
    }

    return jjDriver.runSerialized(() async {
      final personaDir = personaId == 'default'
          ? p.normalize(agentHomeDir)
          : p.normalize(p.join(agentHomeDir, 'profiles', personaId));
      final skillsDir = p.join(personaDir, 'skills');
      final nowUtc = _clock().toUtc().toIso8601String();

      final updatedSkills = <String>[];
      final promotedSkills = <String>[];
      final promotedRelativePaths = <String>[];

      for (final skillName in distinctNames) {
        if (!SkillRegistry.isValidSkillName(skillName)) {
          continue;
        }
        final skillFile = File(p.join(skillsDir, skillName, 'SKILL.md'));
        if (!skillFile.existsSync()) {
          // Only personal skills are updated by telemetry; shared/project skills are untouched.
          continue;
        }

        final String rawContent;
        try {
          rawContent = await skillFile.readAsString();
        } on FileSystemException {
          continue;
        }

        final parsed = SkillFrontmatterCodec.parse(rawContent);
        if (!parsed.ok) {
          continue;
        }
        final doc = parsed.document!;
        final prevStats = doc.stats;

        final SkillTelemetryStats nextStats;
        if (rollbackCorrection) {
          nextStats = prevStats.copyWith(
            successCount: math.max(0, prevStats.successCount - 1),
            reworkCount: prevStats.reworkCount + 1,
            lastUsedAtUtc: nowUtc,
          );
        } else if (succeeded) {
          nextStats = prevStats.copyWith(
            activatedCount: prevStats.activatedCount + 1,
            successCount: prevStats.successCount + 1,
            lastUsedAtUtc: nowUtc,
          );
        } else {
          nextStats = prevStats.copyWith(
            activatedCount: prevStats.activatedCount + 1,
            reworkCount: prevStats.reworkCount + 1,
            lastUsedAtUtc: nowUtc,
          );
        }

        final shouldPromote =
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: doc.maturity,
          stats: nextStats,
        );
        final nextMaturity =
            shouldPromote ? SkillMaturity.verified : doc.maturity;
        final finalStats = shouldPromote
            ? nextStats.copyWith(lastUpdatedAtUtc: nowUtc)
            : nextStats;

        final existingName =
            (doc.metadata['name'] is String &&
                    (doc.metadata['name'] as String).trim().isNotEmpty)
                ? (doc.metadata['name'] as String).trim()
                : skillName;
        final existingDesc = (doc.metadata['description'] is String)
            ? (doc.metadata['description'] as String).trim()
            : '';
        final existingCaps = _extractCapabilities(doc.metadata);

        final encoded = SkillFrontmatterCodec.encode(
          name: existingName,
          description: existingDesc,
          bodyMarkdown: doc.bodyMarkdown,
          requiredCapabilities: existingCaps,
          maturity: nextMaturity,
          version: doc.version,
          stats: finalStats,
        );
        await _writeFileAtomic(skillFile.path, encoded);
        updatedSkills.add(existingName);
        if (shouldPromote) {
          promotedSkills.add(existingName);
          final relPosix = personaId == 'default'
              ? p.posix.join('skills', skillName, 'SKILL.md')
              : p.posix.join('profiles', personaId, 'skills', skillName, 'SKILL.md');
          promotedRelativePaths.add(relPosix);
        }
      }

      String? promotionChangeId;
      if (promotedSkills.isNotEmpty) {
        final targetSummary = promotedSkills.join(', ');
        final descMessage =
            '[growth:$personaId] promote: $targetSummary tentative -> verified (origin: $originSessionId)';
        final commitRes = await _commitPromotionChange(
          agentHomeDir: agentHomeDir,
          description: descMessage,
          relativePaths: promotedRelativePaths,
        );
        if (!commitRes.ok) {
          return SyscallResult<SkillTelemetryUpdateResult>.failure(
            commitRes.error!,
          );
        }
        promotionChangeId = commitRes.value;
      }

      return SyscallResult<SkillTelemetryUpdateResult>.success(
        SkillTelemetryUpdateResult(
          updatedSkills: List<String>.unmodifiable(updatedSkills),
          promotedSkills: List<String>.unmodifiable(promotedSkills),
          promotionChangeId: promotionChangeId,
        ),
      );
    });
  }

  /// Commits ONLY the promoted `SKILL.md` paths via path-scoped `jj commit` so
  /// unrelated uncommitted edits on `@` (such as `board/cards/*/card.md`) are
  /// never pulled into `[growth:*]` commits ([D-911] §3.2).
  Future<SyscallResult<String?>> _commitPromotionChange({
    required String agentHomeDir,
    required String description,
    required List<String> relativePaths,
  }) async {
    final env = JjDriver.buildNonInteractiveEnvironment();
    final commitProc = await Process.run(
      jjDriver.jjExecutable,
      <String>[
        '--no-pager',
        'commit',
        '-m',
        description,
        ...relativePaths,
      ],
      workingDirectory: agentHomeDir,
      runInShell: false,
      environment: env,
    );
    if (commitProc.exitCode != 0) {
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_PROMOTE_COMMIT_FAILED',
          message:
              'jj commit failed while recording skill promotion: ${commitProc.stderr}',
          recoverable: false,
        ),
      );
    }

    final idProc = await Process.run(
      jjDriver.jjExecutable,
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
      workingDirectory: agentHomeDir,
      runInShell: false,
      environment: env,
    );
    final changeId =
        idProc.exitCode == 0 ? (idProc.stdout as String).trim() : null;

    return SyscallResult<String?>.success(
      (changeId == null || changeId.isEmpty) ? null : changeId,
    );
  }

  static Set<CapRight> _extractCapabilities(Map<String, dynamic> metadata) {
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

  static Future<void> _writeFileAtomic(String targetPath, String content) async {
    final file = File(targetPath);
    await file.parent.create(recursive: true);
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    await tmpFile.writeAsString(content, flush: true);
    await tmpFile.rename(targetPath);
  }
}
