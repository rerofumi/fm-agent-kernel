import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'board_card_markdown_codec.dart';

/// Atomic file-backed persistent Kanban card store ([D-903]).
///
/// Storage layout by operating mode:
/// - **Mode B / C (`agentHomeDir != null`)**:
///   - Card file: `<agentHomeDir>/board/cards/<cardId>/card.md`
///   - Artifacts dir: `<agentHomeDir>/board/cards/<cardId>/artifacts/`
/// - **Mode A (`agentHomeDir == null`)**:
///   - Card file: `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json`
///   - Automatically enforces `<targetWorkspaceDir>/.agent_os/.gitignore` (`*`)
///     so the target development repository VCS tree is never polluted.
class BoardCardStore {
  BoardCardStore({
    this.agentHomeDir,
    this.targetWorkspaceDir,
    SecretRedactor? redactor,
    DateTime Function()? clock,
  })  : redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now {
    final hasBotHome = agentHomeDir != null && agentHomeDir!.trim().isNotEmpty;
    final hasTarget =
        targetWorkspaceDir != null && targetWorkspaceDir!.trim().isNotEmpty;
    if (!hasBotHome && !hasTarget) {
      throw ArgumentError(
        'BoardCardStore requires either agentHomeDir (Mode B/C) or targetWorkspaceDir (Mode A).',
      );
    }
  }

  /// Bot home root directory when operating in Mode B/C, or `null` in Mode A.
  final String? agentHomeDir;

  /// Target repository root directory (required in Mode A; optional default in Mode B/C).
  final String? targetWorkspaceDir;

  /// Redactor applied to card text fields prior to writing to disk.
  final SecretRedactor redactor;

  final DateTime Function() _clock;
  static int _tmpCounter = 0;

  /// `true` when persisting Markdown cards under `<agentHomeDir>/board/cards/`.
  bool get isBotMode => agentHomeDir != null && agentHomeDir!.trim().isNotEmpty;

  /// Root directory holding persisted cards for this mode.
  String get cardsRootDir => isBotMode
      ? p.normalize(p.join(agentHomeDir!.trim(), 'board', 'cards'))
      : p.normalize(
          p.join(targetWorkspaceDir!.trim(), '.agent_os', 'kanban', 'cards'),
        );

  /// Resolves the canonical host file path for [cardId] after validating its syntax.
  String cardFilePath(String cardId) {
    final err = BoardCard.validateCardId(cardId);
    if (err != null) {
      throw ArgumentError.value(cardId, 'cardId', err.message);
    }
    return isBotMode
        ? p.normalize(p.join(cardsRootDir, cardId, 'card.md'))
        : p.normalize(p.join(cardsRootDir, '$cardId.json'));
  }

  /// Resolves the Mode B/C artifacts directory path (`<agentHomeDir>/board/cards/<cardId>/artifacts`),
  /// or `null` in Mode A.
  String? cardArtifactsDirPath(String cardId) {
    final err = BoardCard.validateCardId(cardId);
    if (err != null) {
      throw ArgumentError.value(cardId, 'cardId', err.message);
    }
    if (!isBotMode) {
      return null;
    }
    return p.normalize(p.join(cardsRootDir, cardId, 'artifacts'));
  }

  /// Validates, redacts, and atomically persists [card] to disk ([D-903] §2.3).
  Future<SyscallResult<BoardCard>> save(BoardCard card) async {
    final idErr = BoardCard.validateCardId(card.cardId);
    if (idErr != null) {
      return SyscallResult<BoardCard>.failure(idErr);
    }
    final validationErr = card.validate();
    if (validationErr != null) {
      return SyscallResult<BoardCard>.failure(validationErr);
    }

    final redacted = BoardCardMarkdownCodec.redactCard(
      card,
      redactor: redactor,
    );

    try {
      final targetPath = cardFilePath(redacted.cardId);
      final String encoded;
      if (isBotMode) {
        final artifactsDir = Directory(cardArtifactsDirPath(redacted.cardId)!);
        await artifactsDir.create(recursive: true);
        encoded = BoardCardMarkdownCodec.encode(redacted, redactor: redactor);
      } else {
        ensureAgentOsGitignoreSync(targetWorkspaceDir!.trim());
        await Directory(cardsRootDir).create(recursive: true);
        encoded = '${const JsonEncoder.withIndent('  ').convert(redacted.toJson())}\n';
      }

      await _writeFileAtomic(targetPath, encoded);
      return SyscallResult<BoardCard>.success(redacted);
    } on FileSystemException catch (e) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CARD_WRITE_FAILED',
          message: 'Failed to persist card "${card.cardId}": ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  /// Loads and parses a single [BoardCard] by [cardId].
  Future<SyscallResult<BoardCard>> load(String cardId) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<BoardCard>.failure(idErr);
    }

    final filePath = cardFilePath(cardId);
    final file = File(filePath);
    if (!file.existsSync()) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Persisted card "$cardId" was not found at "$filePath".',
          recoverable: true,
        ),
      );
    }

    return _readCardFile(file, expectedCardId: cardId);
  }

  /// Loads all persisted cards, isolating corrupted files as non-crashing
  /// `BoardCardState.failed` (`CORRUPTED_CARD_FILE`) records ([D-903] §2.3).
  Future<List<BoardCard>> loadAll({
    void Function(String filePath, String error)? onCorruptedFile,
  }) async {
    final rootDir = Directory(cardsRootDir);
    if (!rootDir.existsSync()) {
      return const <BoardCard>[];
    }

    final cards = <BoardCard>[];
    final seenCardIds = <String>{};

    if (isBotMode) {
      final entries = rootDir.listSync(followLinks: false);
      for (final entity in entries) {
        if (entity is! Directory) {
          continue;
        }
        final dirName = p.basename(entity.path);
        final cardFile = File(p.join(entity.path, 'card.md'));
        if (!cardFile.existsSync()) {
          continue;
        }
        if (BoardCard.validateCardId(dirName) != null) {
          final msg =
              'Ignoring card directory with invalid cardId "$dirName" at "${cardFile.path}".';
          stderr.writeln('[board] $msg');
          onCorruptedFile?.call(cardFile.path, msg);
          continue;
        }

        final res = await _readCardFile(cardFile, expectedCardId: dirName);
        if (res.ok) {
          final loaded = res.value!;
          if (seenCardIds.add(loaded.cardId)) {
            cards.add(loaded);
          }
        } else {
          final summary = res.error!.message;
          stderr.writeln(
            '[board] Quarantined corrupted card "$dirName" (${cardFile.path}): $summary',
          );
          onCorruptedFile?.call(cardFile.path, summary);
          if (seenCardIds.add(dirName)) {
            cards.add(_buildQuarantinedCard(dirName, summary));
          }
        }
      }
    } else {
      final entries = rootDir.listSync(followLinks: false);
      for (final entity in entries) {
        if (entity is! File) {
          continue;
        }
        final baseName = p.basename(entity.path);
        if (!baseName.endsWith('.json') || baseName.contains('.tmp.')) {
          continue;
        }
        final stem = baseName.substring(0, baseName.length - '.json'.length);
        if (BoardCard.validateCardId(stem) != null) {
          final msg =
              'Ignoring card JSON with invalid cardId "$stem" at "${entity.path}".';
          stderr.writeln('[board] $msg');
          onCorruptedFile?.call(entity.path, msg);
          continue;
        }

        final res = await _readCardFile(entity, expectedCardId: stem);
        if (res.ok) {
          final loaded = res.value!;
          if (seenCardIds.add(loaded.cardId)) {
            cards.add(loaded);
          }
        } else {
          final summary = res.error!.message;
          stderr.writeln(
            '[board] Quarantined corrupted card "$stem" (${entity.path}): $summary',
          );
          onCorruptedFile?.call(entity.path, summary);
          if (seenCardIds.add(stem)) {
            cards.add(_buildQuarantinedCard(stem, summary));
          }
        }
      }
    }

    cards.sort((a, b) {
      final cmp = a.createdAtUtc.compareTo(b.createdAtUtc);
      return cmp != 0 ? cmp : a.cardId.compareTo(b.cardId);
    });
    return cards;
  }

  /// Deletes the persisted storage for [cardId]. Returns `true` if removed.
  Future<SyscallResult<bool>> delete(String cardId) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<bool>.failure(idErr);
    }

    try {
      if (isBotMode) {
        final cardDir = Directory(p.join(cardsRootDir, cardId));
        if (!cardDir.existsSync()) {
          return const SyscallResult<bool>.success(false);
        }
        await cardDir.delete(recursive: true);
        return const SyscallResult<bool>.success(true);
      } else {
        final cardFile = File(cardFilePath(cardId));
        if (!cardFile.existsSync()) {
          return const SyscallResult<bool>.success(false);
        }
        await cardFile.delete();
        return const SyscallResult<bool>.success(true);
      }
    } on FileSystemException catch (e) {
      return SyscallResult<bool>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CARD_DELETE_FAILED',
          message: 'Failed to delete card "$cardId": ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  Future<SyscallResult<BoardCard>> _readCardFile(
    File file, {
    required String expectedCardId,
  }) async {
    try {
      final bytes = await file.readAsBytes();
      final rawText = utf8.decode(bytes, allowMalformed: false);
      final BoardCard parsed;
      if (isBotMode) {
        parsed = BoardCardMarkdownCodec.decode(rawText);
      } else {
        final decoded = jsonDecode(rawText);
        if (decoded is! Map<String, dynamic>) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'CORRUPTED_CARD_FILE',
              message: 'Card JSON "${file.path}" is not a JSON object.',
              recoverable: false,
            ),
          );
        }
        parsed = BoardCard.fromJson(decoded);
      }

      if (parsed.cardId != expectedCardId) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'CORRUPTED_CARD_FILE',
            message:
                'Card file "${file.path}" declares cardId "${parsed.cardId}" which does not match expected "$expectedCardId".',
            recoverable: false,
          ),
        );
      }

      return SyscallResult<BoardCard>.success(parsed);
    } on FormatException catch (e) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_CARD_FILE',
          message: 'Malformed card file "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    } on FileSystemException catch (e) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_CARD_FILE',
          message: 'Failed to read card file "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    } on Object catch (e) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_CARD_FILE',
          message: 'Unexpected error parsing card file "${file.path}": $e',
          recoverable: false,
        ),
      );
    }
  }

  BoardCard _buildQuarantinedCard(String cardId, String summary) {
    final nowUtc = _clock().toUtc().toIso8601String();
    final effectiveTarget = p.normalize(
      (targetWorkspaceDir != null && targetWorkspaceDir!.trim().isNotEmpty)
          ? targetWorkspaceDir!.trim()
          : (agentHomeDir?.trim() ?? ''),
    );
    final sanitizedSummary = summary.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    return BoardCard(
      cardId: cardId,
      title: '[Corrupted Card] $cardId',
      state: BoardCardState.failed,
      targetWorkspaceDir: effectiveTarget,
      workspaceName: 'ws-card-$cardId',
      workspaceRoot: effectiveTarget.isEmpty
          ? ''
          : p.normalize(
              p.join(effectiveTarget, '.agent_os', 'ws', 'card_$cardId'),
            ),
      diagnosticReason: 'CORRUPTED_CARD_FILE: $sanitizedSummary',
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
  }

  static Future<void> _writeFileAtomic(String targetPath, String content) async {
    final targetFile = File(targetPath);
    await targetFile.parent.create(recursive: true);
    final seq = ++_tmpCounter;
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.$seq';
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
          // Best-effort cleanup of temp file.
        }
      }
      rethrow;
    }
  }
}
