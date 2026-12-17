import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/utf8_text_guard.dart';
import 'skill_frontmatter_codec.dart';

/// Kernel validator helpers for skill/memory mutation syscalls ([D-810] §3.3, [D-1308]).
final class SkillMutationValidator {
  const SkillMutationValidator._();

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

  static SyscallError? validateSkillName(String name) {
    final nulErr = checkUtf8AndNoNul(name, fieldName: 'name');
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

  static SyscallError? validateDescription(String description) {
    final nulErr = checkUtf8AndNoNul(description, fieldName: 'description');
    if (nulErr != null) {
      return nulErr;
    }
    if (description.contains('\n') || description.contains('\r')) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_DESCRIPTION',
        message:
            'Skill description must be a single line without newlines.',
        recoverable: true,
      );
    }
    final trimmed = description.trim();
    if (trimmed.isEmpty || trimmed.length > maxDescriptionChars) {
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

  static SyscallError? validateSkillBodyLines(
    String cleanBody, {
    bool allowEmpty = false,
  }) {
    final nulErr = checkUtf8AndNoNul(cleanBody, fieldName: 'bodyMarkdown');
    if (nulErr != null) {
      return nulErr;
    }
    final trimmed = cleanBody.trim();
    if (!allowEmpty && trimmed.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SKILL_BODY',
        message: 'SKILL.md body must not be empty.',
        recoverable: true,
      );
    }
    final lineCount = cleanBody.isEmpty
        ? 0
        : const LineSplitter().convert(cleanBody).length;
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

  static SyscallResult<Set<CapRight>> validateAndParseCapabilities(
    List<String> rawCaps, {
    required Set<CapRight> ceiling,
    required String personaId,
  }) {
    final parsedCaps = <CapRight>{};
    for (final raw in rawCaps) {
      final nulErr = checkUtf8AndNoNul(raw, fieldName: 'requiredCapabilities');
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
      if (!ceiling.contains(cap)) {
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

  static SyscallError? validateResourceMap(Map<String, String> resources) {
    for (final entry in resources.entries) {
      final keyErr = checkUtf8AndNoNul(entry.key, fieldName: 'resourcePath');
      if (keyErr != null) {
        return keyErr;
      }
      final valErr = checkUtf8AndNoNul(entry.value, fieldName: entry.key);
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
          segments.any(isProtectedSegment)) {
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

  /// Scans [skillDir] recursively (without following symlinks) and validates
  /// all resource files under `references/`, `templates/`, or `scripts/`
  /// ([D-913], [D-1911]).
  static Future<SyscallResult<Map<String, String>>>
      collectAndValidateDirectoryResources(
    Directory skillDir, {
    String invalidReason = 'INVALID_SKILL_RESOURCE',
  }) async {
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
                'Symlink "$relPosix" is not allowed inside a skill directory.',
            recoverable: false,
          ),
        );
      }

      for (final seg in segments) {
        if (seg == '.' || seg == '..' || isProtectedSegment(seg)) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: invalidReason,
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
      if (!allowedResourcePrefixes.contains(topDir)) {
        return SyscallResult<Map<String, String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: invalidReason,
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
              reason: invalidReason,
              message: 'Failed to read skill resource "$relPosix": ${e.message}',
              recoverable: false,
            ),
          );
        }

        if (bytes.length > maxResourceFileBytes) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: invalidReason,
              message:
                  'Skill resource "$relPosix" exceeds $maxResourceFileBytes bytes.',
              recoverable: false,
            ),
          );
        }
        if (Utf8TextGuard.containsNulByte(bytes)) {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: invalidReason,
              message:
                  'Skill resource "$relPosix" appears to be binary (contains NUL bytes).',
              recoverable: false,
            ),
          );
        }

        final String decodedText;
        try {
          decodedText = Utf8TextGuard.decodeStrictUtf8OrThrow(
            bytes,
            rejectNulByte: false,
          );
        } on FormatException {
          return SyscallResult<Map<String, String>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: invalidReason,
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

  static Set<CapRight> extractExistingCapabilities(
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

  static SyscallError? checkUtf8AndNoNul(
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

  static bool isProtectedSegment(String segment) {
    final lower = segment.toLowerCase();
    return lower == '.jj' ||
        lower == '.git' ||
        lower == '.agent_os' ||
        lower == '.env' ||
        lower.startsWith('.env.');
  }

  static Map<String, String>? coerceStringMap(dynamic raw) {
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
}

/// Deterministic English + CJK tokenizer and Jaccard similarity guard for skill creation ([D-810] §3.3(4), [D-1308]).
final class SkillSimilarityGuard {
  const SkillSimilarityGuard._();

  /// Checks whether [newName] / [newDescription] duplicates or closely overlaps
  /// any personal or shared skill under [personaSkillsHostDir] / [sharedSkillsHostDir].
  static SyscallError? checkSimilarityGuard({
    required String newName,
    required String newDescription,
    required String personaSkillsHostDir,
    required String sharedSkillsHostDir,
  }) {
    final existingSkills = _scanExistingSkills(
      personaSkillsHostDir: personaSkillsHostDir,
      sharedSkillsHostDir: sharedSkillsHostDir,
    );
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

  static List<_ExistingSkillSummary> _scanExistingSkills({
    required String personaSkillsHostDir,
    required String sharedSkillsHostDir,
  }) {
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
