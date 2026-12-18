import 'dart:convert';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/atomic_file_writer.dart';
import 'session_snapshot_models.dart';
import 'session_snapshot_redactor.dart';

export 'session_snapshot_models.dart';
export 'session_snapshot_redactor.dart';

/// Atomic JSONL persistence store for Suspend/Resume and idle eviction ([D-815], [D-817], [D-1911]).
///
/// Stores snapshots under `<stateRootDir>/.agent_os/sessions/<encodedFileStem>.jsonl`
/// and maintains `<stateRootDir>/.agent_os/sessions/index.json`.
class SessionSnapshotStore {
  SessionSnapshotStore({
    required this.stateRootDir,
    SecretRedactor? defaultRedactor,
  }) : _defaultRedactor = defaultRedactor ?? SecretRedactor();

  final String stateRootDir;
  final SecretRedactor _defaultRedactor;

  /// Root directory `<stateRootDir>/.agent_os/sessions`.
  String get sessionsDirPath =>
      p.normalize(p.join(stateRootDir, '.agent_os', 'sessions'));

  /// Index file `<stateRootDir>/.agent_os/sessions/index.json`.
  String get indexFilePath => p.join(sessionsDirPath, 'index.json');

  /// Snapshot JSONL file path for [sessionKey].
  String snapshotFilePathForKey(SessionKey sessionKey) =>
      snapshotFilePathForStem(sessionKey.encodedFileStem);

  /// Snapshot JSONL file path for [encodedFileStem].
  String snapshotFilePathForStem(String encodedFileStem) =>
      p.join(sessionsDirPath, '$encodedFileStem.jsonl');

  /// Atomically saves [snapshot] using selective signature-preserving redaction
  /// and updates `index.json`.
  Future<String> save(
    SessionSnapshot snapshot, {
    SecretRedactor? redactor,
  }) async {
    final effectiveRedactor = redactor ?? _defaultRedactor;
    final dir = Directory(sessionsDirPath);
    await dir.create(recursive: true);

    final stem = snapshot.header.sessionKey.encodedFileStem;
    final targetPath = snapshotFilePathForStem(stem);

    final redactedHeader = redactSnapshotHeader(
      snapshot.header,
      effectiveRedactor,
    );
    final lines = <String>[jsonEncode(redactedHeader.toJson())];

    for (var i = 0; i < snapshot.turns.length; i++) {
      final redactedTurn =
          redactTurnPreservingSignatures(snapshot.turns[i], effectiveRedactor);
      final turnMap = <String, dynamic>{
        'recordType': 'turn',
        'index': i,
        ...redactedTurn.toJson(),
      };
      lines.add(jsonEncode(turnMap));
    }

    for (final page in snapshot.pages) {
      if (page.pageId == 'pg_0000') {
        continue;
      }
      final redactedPage = redactPagePreservingMeta(page, effectiveRedactor);
      final pageMap = <String, dynamic>{
        'recordType': 'page',
        ...redactedPage.toJson(),
      };
      lines.add(jsonEncode(pageMap));
    }

    await _writeTextAtomic(targetPath, '${lines.join('\n')}\n');
    await _updateIndex(
      SessionIndexEntry(
        sessionId: snapshot.header.sessionId,
        canonicalKey: snapshot.header.sessionKey.canonicalKey,
        encodedFileStem: stem,
        updatedAtUtc: snapshot.header.savedAtUtc,
        suspended: snapshot.header.suspendState.suspended,
      ),
    );
    return targetPath;
  }

  /// Loads a persisted snapshot by [sessionKey].
  Future<SyscallResult<SessionSnapshot>> loadBySessionKey(
    SessionKey sessionKey,
  ) {
    return loadByStem(sessionKey.encodedFileStem);
  }

  /// Loads a persisted snapshot by [sessionId] using `index.json` (with fallback scan).
  Future<SyscallResult<SessionSnapshot>> loadBySessionId(
    String sessionId,
  ) async {
    final trimmed = sessionId.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SESSION_ID',
          message: 'sessionId must not be empty.',
          recoverable: false,
        ),
      );
    }

    final index = await _readIndexMap();
    final stem = index.bySessionId[trimmed];
    if (stem != null) {
      return loadByStem(stem);
    }

    // Fallback scan if index.json was missing or out of sync.
    final dir = Directory(sessionsDirPath);
    if (dir.existsSync()) {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.jsonl')) {
          continue;
        }
        final res = await _loadFile(entity);
        if (res.ok && res.value!.header.sessionId == trimmed) {
          return res;
        }
      }
    }

    return SyscallResult<SessionSnapshot>.failure(
      SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'SESSION_SNAPSHOT_NOT_FOUND',
        message: 'No persisted session snapshot found for sessionId "$trimmed".',
        recoverable: false,
      ),
    );
  }

  /// Loads a persisted snapshot by its [encodedFileStem].
  Future<SyscallResult<SessionSnapshot>> loadByStem(
    String encodedFileStem,
  ) async {
    if (encodedFileStem.isEmpty ||
        encodedFileStem.contains('/') ||
        encodedFileStem.contains(r'\') ||
        encodedFileStem.contains('..')) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SESSION_STEM',
          message: 'Invalid session snapshot stem "$encodedFileStem".',
          recoverable: false,
        ),
      );
    }
    final file = File(snapshotFilePathForStem(encodedFileStem));
    if (!file.existsSync()) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SESSION_SNAPSHOT_NOT_FOUND',
          message:
              'Session snapshot "$encodedFileStem.jsonl" was not found under "$sessionsDirPath".',
          recoverable: false,
        ),
      );
    }
    return _loadFile(file);
  }

  /// Lists all indexed session entries.
  Future<List<SessionIndexEntry>> listIndex() async {
    final index = await _readIndexMap();
    final list = index.entriesByStem.values.toList(growable: false)
      ..sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    return List<SessionIndexEntry>.unmodifiable(list);
  }

  /// Deletes a persisted session snapshot and removes it from `index.json`.
  Future<bool> deleteBySessionKey(SessionKey sessionKey) async {
    final stem = sessionKey.encodedFileStem;
    final file = File(snapshotFilePathForStem(stem));
    var deleted = false;
    if (file.existsSync()) {
      await file.delete();
      deleted = true;
    }

    final index = await _readIndexMap();
    final removed = index.entriesByStem.remove(stem);
    if (removed != null) {
      index.bySessionId.removeWhere((_, v) => v == stem);
      index.byCanonicalKey.removeWhere((_, v) => v == stem);
      await _writeIndexMap(index);
    }
    return deleted;
  }

  /// Deletes a persisted session snapshot by [sessionId] using `index.json`.
  Future<bool> deleteBySessionId(String sessionId) async {
    final trimmed = sessionId.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final index = await _readIndexMap();
    final stem = index.bySessionId[trimmed];
    if (stem == null) {
      return false;
    }
    final file = File(snapshotFilePathForStem(stem));
    var deleted = false;
    if (file.existsSync()) {
      await file.delete();
      deleted = true;
    }
    index.entriesByStem.remove(stem);
    index.bySessionId.remove(trimmed);
    index.byCanonicalKey.removeWhere((_, v) => v == stem);
    await _writeIndexMap(index);
    return deleted;
  }

  /// Deletes all persisted session snapshots whose canonical key ends with
  /// `::<contextId>` (for example all personas' `chat:group` snapshots).
  Future<int> deleteByContextId(String contextId) async {
    final trimmed = contextId.trim();
    if (trimmed.isEmpty) {
      return 0;
    }
    final suffix = '::$trimmed';
    final index = await _readIndexMap();
    final stems = <String>{};
    for (final entry in index.entriesByStem.entries) {
      if (entry.value.canonicalKey.endsWith(suffix)) {
        stems.add(entry.key);
      }
    }
    for (final entry in index.byCanonicalKey.entries) {
      if (entry.key.endsWith(suffix)) {
        stems.add(entry.value);
      }
    }
    if (stems.isEmpty) {
      return 0;
    }
    var deletedCount = 0;
    for (final stem in stems) {
      final file = File(snapshotFilePathForStem(stem));
      if (file.existsSync()) {
        await file.delete();
        deletedCount += 1;
      }
      index.entriesByStem.remove(stem);
      index.bySessionId.removeWhere((_, v) => v == stem);
      index.byCanonicalKey.removeWhere((_, v) => v == stem);
    }
    await _writeIndexMap(index);
    return deletedCount;
  }

  Future<SyscallResult<SessionSnapshot>> _loadFile(File file) async {
    final String raw;
    try {
      raw = await file.readAsString();
    } on FileSystemException catch (e) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Failed to read session snapshot "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    final nonEmptyLines = const LineSplitter()
        .convert(raw)
        .where((line) => line.trim().isNotEmpty)
        .toList(growable: false);
    if (nonEmptyLines.isEmpty) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Session snapshot "${file.path}" is empty.',
          recoverable: false,
        ),
      );
    }

    try {
      final firstDecoded = jsonDecode(nonEmptyLines.first);
      if (firstDecoded is! Map<String, dynamic>) {
        throw const FormatException('Header line is not a JSON object.');
      }
      final header = SessionSnapshotHeader.fromJson(firstDecoded);

      final turns = <CanonicalTurn>[];
      final pages = <ContextPage>[];

      for (var lineIdx = 1; lineIdx < nonEmptyLines.length; lineIdx++) {
        final decoded = jsonDecode(nonEmptyLines[lineIdx]);
        if (decoded is! Map<String, dynamic>) {
          throw FormatException(
            'Line ${lineIdx + 1} is not a JSON object.',
          );
        }
        final recordType = decoded['recordType'];
        switch (recordType) {
          case 'turn':
            turns.add(CanonicalTurn.fromJson(decoded));
          case 'page':
            pages.add(ContextPage.fromJson(decoded));
          default:
            throw FormatException(
              'Unknown recordType "$recordType" at line ${lineIdx + 1}.',
            );
        }
      }

      return SyscallResult<SessionSnapshot>.success(
        SessionSnapshot(
          header: header,
          turns: turns,
          pages: pages,
        ),
      );
    } on FormatException catch (e) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Corrupted session snapshot "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    } on Object catch (e) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Failed to parse session snapshot "${file.path}": $e',
          recoverable: false,
        ),
      );
    }
  }

  Future<_SessionIndexData> _readIndexMap() async {
    final file = File(indexFilePath);
    if (!file.existsSync()) {
      return _SessionIndexData.empty();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return _SessionIndexData.empty();
      }
      final bySessionId = <String, String>{};
      final rawBySess = decoded['bySessionId'];
      if (rawBySess is Map) {
        for (final entry in rawBySess.entries) {
          if (entry.value is String) {
            bySessionId[entry.key.toString()] = entry.value as String;
          }
        }
      }
      final byCanonicalKey = <String, String>{};
      final rawByKey = decoded['byCanonicalKey'];
      if (rawByKey is Map) {
        for (final entry in rawByKey.entries) {
          if (entry.value is String) {
            byCanonicalKey[entry.key.toString()] = entry.value as String;
          }
        }
      }
      final entriesByStem = <String, SessionIndexEntry>{};
      final rawEntries = decoded['entries'];
      if (rawEntries is Map) {
        for (final entry in rawEntries.entries) {
          if (entry.value is Map) {
            try {
              entriesByStem[entry.key.toString()] = SessionIndexEntry.fromJson(
                _toStringKeyMap(entry.value as Map),
              );
            } on FormatException {
              // Skip malformed index entry.
            }
          }
        }
      }
      return _SessionIndexData(
        bySessionId: bySessionId,
        byCanonicalKey: byCanonicalKey,
        entriesByStem: entriesByStem,
      );
    } on Object {
      return _SessionIndexData.empty();
    }
  }

  Future<void> _updateIndex(SessionIndexEntry entry) async {
    final index = await _readIndexMap();
    index.bySessionId[entry.sessionId] = entry.encodedFileStem;
    index.byCanonicalKey[entry.canonicalKey] = entry.encodedFileStem;
    index.entriesByStem[entry.encodedFileStem] = entry;
    await _writeIndexMap(index);
  }

  Future<void> _writeIndexMap(_SessionIndexData index) async {
    final payload = <String, dynamic>{
      'schemaVersion': 1,
      'bySessionId': index.bySessionId,
      'byCanonicalKey': index.byCanonicalKey,
      'entries': <String, dynamic>{
        for (final e in index.entriesByStem.entries) e.key: e.value.toJson(),
      },
    };
    await _writeTextAtomic(
      indexFilePath,
      '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
    );
  }

  static Future<void> _writeTextAtomic(String targetPath, String content) =>
      AtomicFileWriter.writeStringAtomic(targetPath, content);
}

class _SessionIndexData {
  _SessionIndexData({
    required this.bySessionId,
    required this.byCanonicalKey,
    required this.entriesByStem,
  });

  factory _SessionIndexData.empty() => _SessionIndexData(
        bySessionId: <String, String>{},
        byCanonicalKey: <String, String>{},
        entriesByStem: <String, SessionIndexEntry>{},
      );

  final Map<String, String> bySessionId;
  final Map<String, String> byCanonicalKey;
  final Map<String, SessionIndexEntry> entriesByStem;
}

Map<String, dynamic> _toStringKeyMap(Map<dynamic, dynamic> raw) {
  return raw.map<String, dynamic>(
    (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
  );
}
