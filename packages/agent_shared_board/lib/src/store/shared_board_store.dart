import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart'
    show
        AtomicFileWriter,
        HostPathUtils,
        Utf8TextGuard,
        YamlFrontmatterParser;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../domain/shared_board_document.dart';

/// Atomic file-backed persistent store for Bot-home shared Markdown boards ([D-1404], [D-2304]).
///
/// Storage layout:
/// - `<agentHomeDir>/shared_boards/<boardId>.md` (YAML Frontmatter + Markdown body)
/// - `<agentHomeDir>/shared_boards/_active.json` (`{"activeBoardId": "<id>|null"}`)
class SharedBoardStore {
  SharedBoardStore({
    required String agentHomeDir,
    SecretRedactor? redactor,
    DateTime Function()? clock,
  })  : agentHomeDir = HostPathUtils.normalizePath(agentHomeDir.trim()),
        redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now {
    if (this.agentHomeDir.isEmpty) {
      throw ArgumentError.value(
        agentHomeDir,
        'agentHomeDir',
        'SharedBoardStore requires a non-empty agentHomeDir.',
      );
    }
  }

  static const int currentSchemaVersion = 1;

  final String agentHomeDir;
  final SecretRedactor redactor;
  final DateTime Function() _clock;

  /// Root directory holding `<boardId>.md` and `_active.json`.
  String get sharedBoardsRootDir =>
      p.normalize(p.join(agentHomeDir, 'shared_boards'));

  /// Path to `_active.json`.
  String get activeFilePath =>
      p.normalize(p.join(sharedBoardsRootDir, '_active.json'));

  /// Resolves the canonical host file path for [boardId] after validation.
  String boardFilePath(String boardId) {
    final err = SharedBoardDocument.validateBoardId(boardId);
    if (err != null) {
      throw ArgumentError.value(boardId, 'boardId', err.message);
    }
    return p.normalize(p.join(sharedBoardsRootDir, '$boardId.md'));
  }

  /// Encodes [doc] as YAML Frontmatter + LF-normalized Markdown with secrets redacted.
  String encode(SharedBoardDocument doc) {
    final safe = _redactAndNormalize(doc);
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('schemaVersion: $currentSchemaVersion')
      ..writeln('boardId: ${jsonEncode(safe.boardId)}')
      ..writeln('title: ${jsonEncode(safe.title)}')
      ..writeln('createdAtUtc: ${jsonEncode(safe.createdAtUtc)}')
      ..writeln('updatedAtUtc: ${jsonEncode(safe.updatedAtUtc)}')
      ..writeln(
        'lastEditedByActorType: ${jsonEncode(safe.lastEditedByActorType)}',
      )
      ..writeln('lastEditedById: ${jsonEncode(safe.lastEditedById)}')
      ..writeln('---');
    if (safe.contentMarkdown.isNotEmpty) {
      buf.write(safe.contentMarkdown);
      if (!safe.contentMarkdown.endsWith('\n')) {
        buf.writeln();
      }
    }
    return buf.toString();
  }

  /// Decodes a `<boardId>.md` file into a validated [SharedBoardDocument].
  SharedBoardDocument decode(String rawContent, {String? expectedBoardId}) {
    final split = YamlFrontmatterParser.split(rawContent);
    if (!split.hasFrontmatter) {
      throw const FormatException(
        'Missing YAML frontmatter opening fence ("---") in shared board file.',
      );
    }
    final yamlSource = split.yamlSource ?? '';
    final unwrapped = YamlFrontmatterParser.parseYamlMap(yamlSource);

    final rawSchema = unwrapped['schemaVersion'];
    if (rawSchema != null) {
      final schemaInt = rawSchema is int
          ? rawSchema
          : (rawSchema is num && rawSchema == rawSchema.toInt()
              ? rawSchema.toInt()
              : null);
      if (schemaInt == null ||
          schemaInt < 1 ||
          schemaInt > currentSchemaVersion) {
        throw FormatException(
          'Unsupported shared board schemaVersion: $rawSchema.',
        );
      }
    }

    var body = YamlFrontmatterParser.stripBomAndNormalizeNewlines(
      split.bodyMarkdown,
    );
    if (body.endsWith('\n')) {
      body = body.substring(0, body.length - 1);
    }

    final merged = Map<String, dynamic>.from(unwrapped)
      ..['contentMarkdown'] = body;
    final doc = SharedBoardDocument.fromJson(merged);
    if (expectedBoardId != null && doc.boardId != expectedBoardId) {
      throw FormatException(
        'Shared board declares boardId "${doc.boardId}" which does not match expected "$expectedBoardId".',
      );
    }
    return doc;
  }

  /// Validates, redacts, normalizes to LF, and atomically writes [doc] to disk.
  Future<SyscallResult<SharedBoardDocument>> save(
    SharedBoardDocument doc,
  ) async {
    final err = doc.validate();
    if (err != null) {
      return SyscallResult<SharedBoardDocument>.failure(err);
    }

    final safe = _redactAndNormalize(doc);
    try {
      await Directory(sharedBoardsRootDir).create(recursive: true);
      final encoded = encode(safe);
      await AtomicFileWriter.writeStringAtomic(
        boardFilePath(safe.boardId),
        encoded,
      );
      return SyscallResult<SharedBoardDocument>.success(safe);
    } on FileSystemException catch (e) {
      return SyscallResult<SharedBoardDocument>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'SHARED_BOARD_WRITE_FAILED',
          message:
              'Failed to persist shared board "${doc.boardId}": ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  /// Loads a single shared board by [boardId].
  Future<SyscallResult<SharedBoardDocument>> load(String boardId) async {
    final idErr = SharedBoardDocument.validateBoardId(boardId);
    if (idErr != null) {
      return SyscallResult<SharedBoardDocument>.failure(idErr);
    }
    final file = File(boardFilePath(boardId));
    if (!file.existsSync()) {
      return SyscallResult<SharedBoardDocument>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SHARED_BOARD_NOT_FOUND',
          message: 'Shared board "$boardId" was not found.',
          recoverable: true,
        ),
      );
    }
    return _readBoardFile(file, expectedBoardId: boardId);
  }

  /// Lists all valid shared boards sorted by `updatedAtUtc` descending (then `boardId` ascending).
  Future<List<SharedBoardDocument>> listAll({
    void Function(String filePath, String error)? onCorruptedFile,
  }) async {
    final rootDir = Directory(sharedBoardsRootDir);
    if (!rootDir.existsSync()) {
      return const <SharedBoardDocument>[];
    }

    final docs = <SharedBoardDocument>[];
    final seenIds = <String>{};
    List<FileSystemEntity> entries;
    try {
      entries = rootDir.listSync(followLinks: false);
    } on FileSystemException {
      return const <SharedBoardDocument>[];
    }

    for (final entity in entries) {
      if (entity is! File) {
        continue;
      }
      final baseName = p.basename(entity.path);
      if (!baseName.endsWith('.md') || baseName.contains('.tmp.')) {
        continue;
      }
      final stem = baseName.substring(0, baseName.length - '.md'.length);
      if (SharedBoardDocument.validateBoardId(stem) != null) {
        continue;
      }
      final res = await _readBoardFile(entity, expectedBoardId: stem);
      if (res.ok) {
        final loaded = res.value!;
        if (seenIds.add(loaded.boardId)) {
          docs.add(loaded);
        }
      } else {
        onCorruptedFile?.call(entity.path, res.error!.message);
      }
    }

    docs.sort((a, b) {
      final updatedCmp = b.updatedAtUtc.compareTo(a.updatedAtUtc);
      if (updatedCmp != 0) {
        return updatedCmp;
      }
      return a.boardId.compareTo(b.boardId);
    });
    return docs;
  }

  /// Resolves the active board ID from `_active.json`, falling back to the most
  /// recently updated board (or `null` if no boards exist).
  Future<String?> getActiveBoardId({
    List<SharedBoardDocument>? cachedBoards,
  }) async {
    final boards = cachedBoards ?? await listAll();
    if (boards.isEmpty) {
      return null;
    }

    final activeFile = File(activeFilePath);
    if (activeFile.existsSync()) {
      try {
        final raw = await activeFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final candidate = decoded['activeBoardId'];
          if (candidate is String &&
              SharedBoardDocument.validateBoardId(candidate) == null &&
              boards.any((b) => b.boardId == candidate)) {
            return candidate;
          }
        }
      } on Object {
        // Fall back to most recently updated board on malformed _active.json.
      }
    }
    return boards.first.boardId;
  }

  /// Sets the active board ID in `_active.json` (validating existence when non-null).
  Future<SyscallResult<String?>> setActiveBoardId(String? boardId) async {
    if (boardId != null) {
      final idErr = SharedBoardDocument.validateBoardId(boardId);
      if (idErr != null) {
        return SyscallResult<String?>.failure(idErr);
      }
      final file = File(boardFilePath(boardId));
      if (!file.existsSync()) {
        return SyscallResult<String?>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SHARED_BOARD_NOT_FOUND',
            message: 'Cannot activate missing shared board "$boardId".',
            recoverable: true,
          ),
        );
      }
    }

    try {
      await Directory(sharedBoardsRootDir).create(recursive: true);
      final payload =
          '${const JsonEncoder.withIndent('  ').convert(<String, dynamic>{'activeBoardId': boardId})}\n';
      await AtomicFileWriter.writeStringAtomic(activeFilePath, payload);
      return SyscallResult<String?>.success(boardId);
    } on FileSystemException catch (e) {
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'SHARED_BOARD_WRITE_FAILED',
          message: 'Failed to persist _active.json: ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  /// Deletes `<boardId>.md` and updates `_active.json` if the deleted board was active.
  Future<SyscallResult<bool>> delete(String boardId) async {
    final idErr = SharedBoardDocument.validateBoardId(boardId);
    if (idErr != null) {
      return SyscallResult<bool>.failure(idErr);
    }

    final file = File(boardFilePath(boardId));
    if (!file.existsSync()) {
      return const SyscallResult<bool>.success(false);
    }

    try {
      await file.delete();
      final remaining = await listAll();
      final currentActive = await _readRawActiveId();
      if (currentActive == boardId) {
        final nextActive = remaining.isEmpty ? null : remaining.first.boardId;
        await setActiveBoardId(nextActive);
      }
      return const SyscallResult<bool>.success(true);
    } on FileSystemException catch (e) {
      return SyscallResult<bool>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'SHARED_BOARD_DELETE_FAILED',
          message: 'Failed to delete shared board "$boardId": ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  /// Generates a valid timestamped board ID when callers omit `boardId`.
  String generateBoardId({String prefix = 'board'}) {
    final now = _clock().toUtc();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final safePrefix = prefix.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final effectivePrefix =
        safePrefix.isEmpty || !RegExp(r'^[a-zA-Z0-9]').hasMatch(safePrefix)
            ? 'board'
            : safePrefix;
    return '${effectivePrefix}_$y$m${d}_$hh$mm$ss';
  }

  SharedBoardDocument _redactAndNormalize(SharedBoardDocument doc) {
    final normTitle = YamlFrontmatterParser.stripBomAndNormalizeNewlines(
      redactor.redactString(doc.title),
    ).replaceAll('\n', ' ').trim();
    final normBody = YamlFrontmatterParser.stripBomAndNormalizeNewlines(
      redactor.redactString(doc.contentMarkdown),
    );
    return doc.copyWith(
      title: normTitle,
      contentMarkdown: normBody,
    );
  }

  Future<String?> _readRawActiveId() async {
    final activeFile = File(activeFilePath);
    if (!activeFile.existsSync()) {
      return null;
    }
    try {
      final decoded = jsonDecode(await activeFile.readAsString());
      if (decoded is Map && decoded['activeBoardId'] is String) {
        return decoded['activeBoardId'] as String;
      }
    } on Object {
      // Ignore malformed active file.
    }
    return null;
  }

  Future<SyscallResult<SharedBoardDocument>> _readBoardFile(
    File file, {
    required String expectedBoardId,
  }) async {
    try {
      final bytes = await file.readAsBytes();
      final rawText = Utf8TextGuard.decodeStrictUtf8OrThrow(bytes);
      final doc = decode(rawText, expectedBoardId: expectedBoardId);
      return SyscallResult<SharedBoardDocument>.success(doc);
    } on FormatException catch (e) {
      return SyscallResult<SharedBoardDocument>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SHARED_BOARD_FILE',
          message: 'Malformed shared board file "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    } on FileSystemException catch (e) {
      return SyscallResult<SharedBoardDocument>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SHARED_BOARD_FILE',
          message:
              'Failed to read shared board file "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    }
  }
}
