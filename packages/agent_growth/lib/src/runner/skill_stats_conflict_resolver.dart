import 'dart:math' as math;

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Result of attempting a 3-way `SKILL.md` frontmatter `stats`-only merge.
final class SkillStatsMergeResult {
  const SkillStatsMergeResult.resolved({
    required String this.mergedContent,
    required SkillTelemetryStats this.mergedStats,
  })  : resolved = true,
        reason = null;

  const SkillStatsMergeResult.unresolvable(String this.reason)
      : resolved = false,
        mergedContent = null,
        mergedStats = null;

  final bool resolved;
  final String? mergedContent;
  final SkillTelemetryStats? mergedStats;
  final String? reason;
}

/// Pure 3-way resolver for `SKILL.md` merge conflicts caused solely by concurrent
/// `stats` telemetry updates on mainline (`SkillTelemetryUpdater`) vs.
/// retrospective patches (`SkillMutationDriver`).
///
/// Only resolves a conflict when:
/// - All three versions (`base`, `mainline`, `retro`) parse as valid `SKILL.md`
///   documents with YAML frontmatter and contain only known frontmatter keys.
/// - No non-`stats` field (`name`, `description`, `maturity`, `version`,
///   `required_capabilities`, `bodyMarkdown`) has a concurrent conflicting edit
///   on both `mainline` and `retro`.
/// - `stats` fields are merged deterministically (additive counter deltas for
///   counts; latest UTC timestamp for `last_used_at` and `last_updated_at`).
final class SkillStatsConflictResolver {
  const SkillStatsConflictResolver._();

  static const Set<String> _knownFrontmatterKeys = <String>{
    'name',
    'description',
    'maturity',
    'version',
    'required_capabilities',
    'stats',
  };

  static const Set<String> _knownStatsKeys = <String>{
    'activated_count',
    'activatedCount',
    'success_count',
    'successCount',
    'rework_count',
    'reworkCount',
    'last_used_at',
    'lastUsedAtUtc',
    'last_updated_at',
    'lastUpdatedAtUtc',
  };

  /// Returns `true` when [relPath] is a safe repo-relative path pointing to a
  /// `SKILL.md` file.
  static bool isSkillMarkdownPath(String relPath) {
    final normalized = relPath.replaceAll(r'\', '/').trim();
    if (normalized.isEmpty || normalized.startsWith('/')) {
      return false;
    }
    final segments = normalized.split('/');
    if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) {
      return false;
    }
    return p.posix.basename(normalized) == 'SKILL.md';
  }

  /// Attempts to 3-way merge [baseContent], [mainlineContent], and [retroContent]
  /// when only `stats` (and non-conflicting fields) diverged.
  static SkillStatsMergeResult tryMergeThreeWay({
    required String baseContent,
    required String mainlineContent,
    required String retroContent,
  }) {
    final baseParse = SkillFrontmatterCodec.parse(baseContent);
    if (!baseParse.ok || baseParse.document == null) {
      return SkillStatsMergeResult.unresolvable(
        'Base SKILL.md failed to parse: ${baseParse.errorMessage}',
      );
    }
    final mainParse = SkillFrontmatterCodec.parse(mainlineContent);
    if (!mainParse.ok || mainParse.document == null) {
      return SkillStatsMergeResult.unresolvable(
        'Mainline SKILL.md failed to parse: ${mainParse.errorMessage}',
      );
    }
    final retroParse = SkillFrontmatterCodec.parse(retroContent);
    if (!retroParse.ok || retroParse.document == null) {
      return SkillStatsMergeResult.unresolvable(
        'Retro SKILL.md failed to parse: ${retroParse.errorMessage}',
      );
    }

    final baseDoc = baseParse.document!;
    final mainDoc = mainParse.document!;
    final retroDoc = retroParse.document!;

    for (final entry in <String, ParsedSkillDocument>{
      'base': baseDoc,
      'mainline': mainDoc,
      'retro': retroDoc,
    }.entries) {
      final doc = entry.value;
      if (doc.metadata.isEmpty) {
        return SkillStatsMergeResult.unresolvable(
          '${entry.key} SKILL.md has no YAML frontmatter.',
        );
      }
      final unknownTop = doc.metadata.keys
          .where((k) => !_knownFrontmatterKeys.contains(k))
          .toList(growable: false);
      if (unknownTop.isNotEmpty) {
        return SkillStatsMergeResult.unresolvable(
          '${entry.key} SKILL.md has unsupported frontmatter keys: ${unknownTop.join(', ')}.',
        );
      }
      final rawStats = doc.metadata['stats'];
      if (rawStats != null) {
        if (rawStats is! Map<String, dynamic>) {
          return SkillStatsMergeResult.unresolvable(
            '${entry.key} SKILL.md has non-map stats frontmatter.',
          );
        }
        final unknownStats = rawStats.keys
            .where((k) => !_knownStatsKeys.contains(k))
            .toList(growable: false);
        if (unknownStats.isNotEmpty) {
          return SkillStatsMergeResult.unresolvable(
            '${entry.key} SKILL.md has unsupported stats keys: ${unknownStats.join(', ')}.',
          );
        }
      }
    }

    final baseName = _readTrimmedString(baseDoc.metadata, 'name');
    final mainName = _readTrimmedString(mainDoc.metadata, 'name');
    final retroName = _readTrimmedString(retroDoc.metadata, 'name');
    final mergedName = _mergeScalar(baseName, mainName, retroName);
    if (mergedName == null || mergedName.isEmpty) {
      return const SkillStatsMergeResult.unresolvable(
        'Conflicting or empty frontmatter "name".',
      );
    }

    final baseDesc = _readTrimmedString(baseDoc.metadata, 'description');
    final mainDesc = _readTrimmedString(mainDoc.metadata, 'description');
    final retroDesc = _readTrimmedString(retroDoc.metadata, 'description');
    final mergedDesc = _mergeScalar(baseDesc, mainDesc, retroDesc);
    if (mergedDesc == null) {
      return const SkillStatsMergeResult.unresolvable(
        'Conflicting frontmatter "description".',
      );
    }

    final mergedMaturity = _mergeScalar(
      baseDoc.maturity,
      mainDoc.maturity,
      retroDoc.maturity,
    );
    if (mergedMaturity == null) {
      return const SkillStatsMergeResult.unresolvable(
        'Conflicting frontmatter "maturity".',
      );
    }

    final mergedVersion = _mergeScalar(
      baseDoc.version,
      mainDoc.version,
      retroDoc.version,
    );
    if (mergedVersion == null) {
      return const SkillStatsMergeResult.unresolvable(
        'Conflicting frontmatter "version".',
      );
    }

    final baseCaps = _parseCapabilitiesStrict(baseDoc.metadata);
    final mainCaps = _parseCapabilitiesStrict(mainDoc.metadata);
    final retroCaps = _parseCapabilitiesStrict(retroDoc.metadata);
    if (baseCaps == null || mainCaps == null || retroCaps == null) {
      return const SkillStatsMergeResult.unresolvable(
        'Unsupported or invalid "required_capabilities" entry.',
      );
    }
    final mergedCaps = _mergeCapSet(baseCaps, mainCaps, retroCaps);
    if (mergedCaps == null) {
      return const SkillStatsMergeResult.unresolvable(
        'Conflicting frontmatter "required_capabilities".',
      );
    }

    final mergedBody = _mergeScalar(
      baseDoc.bodyMarkdown.trimRight(),
      mainDoc.bodyMarkdown.trimRight(),
      retroDoc.bodyMarkdown.trimRight(),
    );
    if (mergedBody == null) {
      return const SkillStatsMergeResult.unresolvable(
        'Conflicting SKILL.md bodyMarkdown.',
      );
    }

    final mergedStats = SkillTelemetryStats(
      activatedCount: _mergeCounter(
        baseDoc.stats.activatedCount,
        mainDoc.stats.activatedCount,
        retroDoc.stats.activatedCount,
      ),
      successCount: _mergeCounter(
        baseDoc.stats.successCount,
        mainDoc.stats.successCount,
        retroDoc.stats.successCount,
      ),
      reworkCount: _mergeCounter(
        baseDoc.stats.reworkCount,
        mainDoc.stats.reworkCount,
        retroDoc.stats.reworkCount,
      ),
      lastUsedAtUtc: _mergeTimestamp(
        baseDoc.stats.lastUsedAtUtc,
        mainDoc.stats.lastUsedAtUtc,
        retroDoc.stats.lastUsedAtUtc,
      ),
      lastUpdatedAtUtc: _mergeTimestamp(
        baseDoc.stats.lastUpdatedAtUtc,
        mainDoc.stats.lastUpdatedAtUtc,
        retroDoc.stats.lastUpdatedAtUtc,
      ),
    );

    final encoded = SkillFrontmatterCodec.encode(
      name: mergedName,
      description: mergedDesc,
      bodyMarkdown: mergedBody,
      requiredCapabilities: mergedCaps,
      maturity: mergedMaturity,
      version: mergedVersion,
      stats: mergedStats,
    );

    return SkillStatsMergeResult.resolved(
      mergedContent: encoded,
      mergedStats: mergedStats,
    );
  }

  static String _readTrimmedString(Map<String, dynamic> metadata, String key) {
    final raw = metadata[key];
    return raw is String ? raw.trim() : '';
  }

  static T? _mergeScalar<T>(T base, T mainline, T retro) {
    if (mainline == base) {
      return retro;
    }
    if (retro == base) {
      return mainline;
    }
    if (mainline == retro) {
      return retro;
    }
    return null;
  }

  static Set<CapRight>? _parseCapabilitiesStrict(
    Map<String, dynamic> metadata,
  ) {
    final raw = metadata['required_capabilities'];
    if (raw == null) {
      return const <CapRight>{};
    }
    if (raw is! List) {
      return null;
    }
    final out = <CapRight>{};
    for (final item in raw) {
      if (item is! String) {
        return null;
      }
      final parsed = SkillRegistry.parseCapabilityName(item);
      if (parsed == null) {
        return null;
      }
      out.add(parsed);
    }
    return out;
  }

  static Set<CapRight>? _mergeCapSet(
    Set<CapRight> base,
    Set<CapRight> mainline,
    Set<CapRight> retro,
  ) {
    if (_sameSet(mainline, base)) {
      return retro;
    }
    if (_sameSet(retro, base)) {
      return mainline;
    }
    if (_sameSet(mainline, retro)) {
      return retro;
    }
    return null;
  }

  static bool _sameSet<T>(Set<T> a, Set<T> b) =>
      a.length == b.length && a.containsAll(b);

  static int _mergeCounter(int base, int mainline, int retro) {
    final deltaMain = mainline - base;
    final deltaRetro = retro - base;
    return math.max(0, base + deltaMain + deltaRetro);
  }

  static String? _mergeTimestamp(
    String? base,
    String? mainline,
    String? retro,
  ) {
    if (mainline == base) {
      return retro;
    }
    if (retro == base) {
      return mainline;
    }
    if (mainline == retro) {
      return retro;
    }
    if (mainline == null || mainline.trim().isEmpty) {
      return retro;
    }
    if (retro == null || retro.trim().isEmpty) {
      return mainline;
    }
    final mainDt = DateTime.tryParse(mainline)?.toUtc();
    final retroDt = DateTime.tryParse(retro)?.toUtc();
    if (mainDt != null && retroDt != null) {
      return retroDt.isBefore(mainDt) ? mainline : retro;
    }
    return retro.compareTo(mainline) >= 0 ? retro : mainline;
  }
}
