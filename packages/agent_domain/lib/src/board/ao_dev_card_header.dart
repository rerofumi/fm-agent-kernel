import 'package:meta/meta.dart';

/// Parsed `Plan: <planDir> | Kind: <kind>` header from an `ao-dev-kanban` card ([D-1801]).
@immutable
class AoDevCardHeader {
  const AoDevCardHeader({
    required this.planDir,
    required this.kind,
  });

  /// Normalized relative POSIX plan directory (e.g. `docs/plan_20261216_...`).
  final String planDir;

  /// Normalized lowercase card kind: `plan`, `wp`, `acceptance`, or `replan`.
  final String kind;

  bool get isPlan => kind == 'plan';
  bool get isWp => kind == 'wp';
  bool get isAcceptance => kind == 'acceptance';
  bool get isReplan => kind == 'replan';

  static final RegExp _headerPattern = RegExp(
    r'^Plan:\s*([^|\r\n]+?)\s*\|\s*Kind:\s*(plan|wp|acceptance|replan)\b',
    caseSensitive: false,
  );
  static final RegExp _driveLetterPattern = RegExp(r'^[a-zA-Z]:');

  /// Extracts and normalizes an [AoDevCardHeader] from [acceptanceCriteria] (first non-empty line),
  /// falling back to [description] (first non-empty line). Returns `null` if absent or invalid.
  static AoDevCardHeader? parse({
    String acceptanceCriteria = '',
    String description = '',
  }) {
    final firstAcLine = _firstNonEmptyLine(acceptanceCriteria);
    if (firstAcLine != null) {
      final parsed = _parseLine(firstAcLine);
      if (parsed != null) {
        return parsed;
      }
    }
    final firstDescLine = _firstNonEmptyLine(description);
    if (firstDescLine != null) {
      return _parseLine(firstDescLine);
    }
    return null;
  }

  static String? _firstNonEmptyLine(String raw) {
    if (raw.isEmpty) {
      return null;
    }
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        return trimmed;
      }
    }
    return null;
  }

  static AoDevCardHeader? _parseLine(String trimmedLine) {
    final match = _headerPattern.firstMatch(trimmedLine);
    if (match == null) {
      return null;
    }
    final normPlanDir = normalizePlanDir(match.group(1)!);
    if (normPlanDir == null) {
      return null;
    }
    final kind = match.group(2)!.toLowerCase();
    return AoDevCardHeader(planDir: normPlanDir, kind: kind);
  }

  /// Normalizes a raw `Plan:` path into relative POSIX form and rejects `..` or drive letters.
  static String? normalizePlanDir(String rawPlanDir) {
    var normalized = rawPlanDir.trim().replaceAll('\\', '/');
    if (normalized.isEmpty ||
        _driveLetterPattern.hasMatch(normalized) ||
        normalized.startsWith('//')) {
      return null;
    }
    if (normalized == '/workspace') {
      return null;
    }
    if (normalized.startsWith('/workspace/')) {
      normalized = normalized.substring('/workspace/'.length);
    } else if (normalized.startsWith('/')) {
      return null;
    }
    while (normalized.startsWith('./')) {
      normalized = normalized.substring(2);
    }
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    if (normalized.isEmpty) {
      return null;
    }
    final segments = normalized.split('/');
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        return null;
      }
    }
    return normalized;
  }

  @override
  bool operator ==(Object other) =>
      other is AoDevCardHeader &&
      other.planDir == planDir &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(planDir, kind);

  @override
  String toString() => 'AoDevCardHeader(planDir: $planDir, kind: $kind)';
}

/// Pure top-level helper for parsing `Plan: <dir> | Kind: <kind>` headers ([D-1801]).
AoDevCardHeader? parseAoDevHeader({
  String acceptanceCriteria = '',
  String description = '',
}) =>
    AoDevCardHeader.parse(
      acceptanceCriteria: acceptanceCriteria,
      description: description,
    );
