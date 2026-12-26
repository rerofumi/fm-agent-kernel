import 'dart:convert';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../audit/file_audit_log_sink.dart';
import '../common/async_mutex.dart';
import '../common/host_path_utils.dart';

/// Per-stream JSONL persistent chat timeline store ([D-1406]).
///
/// Storage layout:
/// `<stateRootDir>/.agent_os/chat_timelines/<encodedStreamId>.jsonl`
/// (with `.agent_os/.gitignore` enforced via [ensureAgentOsGitignoreSync]).
class ChatTimelineStore {
  ChatTimelineStore({
    required String stateRootDir,
    SecretRedactor? redactor,
  })  : stateRootDir = HostPathUtils.normalizePath(stateRootDir.trim()),
        redactor = redactor ?? SecretRedactor() {
    if (this.stateRootDir.isEmpty) {
      throw ArgumentError.value(
        stateRootDir,
        'stateRootDir',
        'ChatTimelineStore requires a non-empty stateRootDir.',
      );
    }
  }

  static const int defaultLimit = 200;

  /// Canonical chat timeline stream ID for the human-facing multi-persona group chat ([D-2701], [D-2702]).
  static const String groupStreamContextId = 'chat:group';

  /// Shared per-file mutex registry ensuring safe concurrent access even across
  /// multiple [ChatTimelineStore] instances pointing at the same file.
  static final Map<String, AsyncMutex> _streamMutexes = <String, AsyncMutex>{};

  final String stateRootDir;
  final SecretRedactor redactor;

  /// Root directory holding `<encodedStreamId>.jsonl` files.
  String get timelinesRootDir =>
      p.normalize(p.join(stateRootDir, '.agent_os', 'chat_timelines'));

  /// Resolves a canonical chat timeline stream ID, or `null` when the session is
  /// non-chat (card, retrospective, consult, task, or conference) and must never
  /// be mixed into chat timelines ([D-1406], [D-2702]).
  ///
  /// Rules:
  /// - `hasTaskId == true` or `contextId` starting with `card:`, `retro:`, `consult:`, `task:`, `conference:` -> `null`.
  /// - Mode A (`isBotMode == false`): `'session:<id>'`, `'chat:main'`, `'chat:direct:mode_a'` -> `'chat:direct:mode_a'`.
  /// - Mode B/C (`isBotMode == true`):
  ///   - `'chat:group'` -> `'chat:group'`
  ///   - `'chat:direct:<id>'` -> `'chat:direct:<id>'` (blank `<id>` falls back to `personaId` or `'default'`)
  ///   - legacy `'chat:main'` / `'session:<id>'` / other -> `'chat:direct:<personaId|default>'`.
  static String? resolveStreamContextId({
    required bool isBotMode,
    required String personaId,
    required String contextId,
    bool hasTaskId = false,
  }) {
    if (hasTaskId) {
      return null;
    }
    final trimmedContext = contextId.trim();
    if (trimmedContext.startsWith('card:') ||
        trimmedContext.startsWith('retro:') ||
        trimmedContext.startsWith('consult:') ||
        trimmedContext.startsWith('task:') ||
        trimmedContext.startsWith('conference:')) {
      return null;
    }

    if (!isBotMode) {
      return 'chat:direct:mode_a';
    }

    if (trimmedContext == groupStreamContextId) {
      return groupStreamContextId;
    }

    final effectivePersona =
        personaId.trim().isEmpty ? 'default' : personaId.trim();
    if (trimmedContext.startsWith('chat:direct:')) {
      final target = trimmedContext.substring('chat:direct:'.length).trim();
      final resolvedTarget = target.isEmpty ? effectivePersona : target;
      return 'chat:direct:$resolvedTarget';
    }

    return 'chat:direct:$effectivePersona';
  }

  /// Deterministically encodes [streamContextId] into a safe, reversible single file stem.
  static String encodeStreamFileStem(String streamContextId) {
    final trimmed = streamContextId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        streamContextId,
        'streamContextId',
        'streamContextId must not be empty.',
      );
    }
    // Percent-encode special characters (including `:`, `/`, `\`, `.`) so the
    // resulting filename is strictly a single path segment on Windows and POSIX.
    return Uri.encodeComponent(trimmed).replaceAll('.', '%2E');
  }

  /// Resolves the JSONL file path for [streamContextId].
  String streamFilePath(String streamContextId) {
    final stem = encodeStreamFileStem(streamContextId);
    return p.normalize(p.join(timelinesRootDir, '$stem.jsonl'));
  }

  AsyncMutex _mutexForPath(String filePath) {
    final key = HostPathUtils.platformKey(filePath);
    return _streamMutexes.putIfAbsent(key, AsyncMutex.new);
  }

  /// Redacts secrets from [entry] and appends it as a single JSON line to the
  /// stream's JSONL file under its per-stream [AsyncMutex].
  Future<ChatTimelineEntry> append(ChatTimelineEntry entry) async {
    final safeEntry = _redactEntry(entry);
    final filePath = streamFilePath(safeEntry.streamContextId);
    final mutex = _mutexForPath(filePath);

    return mutex.synchronized(() async {
      ensureAgentOsGitignoreSync(stateRootDir);
      await Directory(timelinesRootDir).create(recursive: true);
      final encodedLine = '${jsonEncode(safeEntry.toJson())}\n';
      final file = File(filePath);
      await file.writeAsString(
        encodedLine,
        mode: FileMode.append,
        encoding: utf8,
        flush: true,
      );
      return safeEntry;
    });
  }

  /// Loads up to the trailing [limit] valid entries for [streamContextId],
  /// skipping blank or corrupted lines without crashing.
  Future<List<ChatTimelineEntry>> loadRecent(
    String streamContextId, {
    int limit = defaultLimit,
    void Function(int lineNumber, String error)? onCorruptedLine,
  }) async {
    if (limit <= 0) {
      return const <ChatTimelineEntry>[];
    }
    final filePath = streamFilePath(streamContextId);
    final mutex = _mutexForPath(filePath);

    return mutex.synchronized(() async {
      final file = File(filePath);
      if (!file.existsSync()) {
        return const <ChatTimelineEntry>[];
      }

      String raw;
      try {
        raw = await file.readAsString(encoding: utf8);
      } on Object catch (e) {
        onCorruptedLine?.call(0, e.toString());
        return const <ChatTimelineEntry>[];
      }

      final lines = const LineSplitter().convert(raw);
      final entries = <ChatTimelineEntry>[];
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) {
          continue;
        }
        try {
          final decoded = jsonDecode(line);
          if (decoded is! Map) {
            onCorruptedLine?.call(i + 1, 'JSONL line is not an object.');
            continue;
          }
          entries.add(
            ChatTimelineEntry.fromJson(Map<String, dynamic>.from(decoded)),
          );
        } on Object catch (e) {
          onCorruptedLine?.call(i + 1, e.toString());
        }
      }

      if (entries.length <= limit) {
        return List<ChatTimelineEntry>.unmodifiable(entries);
      }
      return List<ChatTimelineEntry>.unmodifiable(
        entries.sublist(entries.length - limit),
      );
    });
  }

  /// Deletes the JSONL file for [streamContextId] if it exists.
  Future<void> clearStream(String streamContextId) async {
    final filePath = streamFilePath(streamContextId);
    final mutex = _mutexForPath(filePath);
    await mutex.synchronized(() async {
      final file = File(filePath);
      if (file.existsSync()) {
        await file.delete();
      }
    });
  }

  static const Set<String> _preservedImageRefKeys = <String>{
    'mediaId',
    'sha256',
    'mimeType',
    'byteLength',
    'width',
    'height',
    'sourceKind',
    'metadataStripped',
    'exifOrientation',
  };

  ChatTimelineEntry _redactEntry(ChatTimelineEntry entry) {
    final redactedText = redactor.redactString(entry.text);
    final redactedDisplayName = entry.displayName == null
        ? null
        : redactor.redactString(entry.displayName!);
    final redactedMeta = _redactMetadataPreservingImageRefs(entry.metadata);
    return entry.copyWith(
      text: redactedText,
      displayName: redactedDisplayName,
      metadata: redactedMeta,
    );
  }

  Map<String, dynamic> _redactMetadataPreservingImageRefs(
    Map<String, dynamic> metadata,
  ) {
    if (!metadata.containsKey('images')) {
      final rawRedactedMeta = redactor.redactJson(metadata);
      return rawRedactedMeta is Map
          ? Map<String, dynamic>.from(rawRedactedMeta)
          : metadata;
    }

    final out = <String, dynamic>{};
    for (final entry in metadata.entries) {
      if (entry.key == 'images' && entry.value is List) {
        final rawList = entry.value as List;
        out['images'] = rawList.map<dynamic>((item) {
          if (item is! Map) {
            return redactor.redactJson(item);
          }
          final itemOut = <String, dynamic>{};
          for (final kv in item.entries) {
            final k = kv.key.toString();
            final v = kv.value;
            if (_preservedImageRefKeys.contains(k)) {
              itemOut[k] = v;
            } else if (k == 'caption' && v is String) {
              itemOut[k] = redactor.redactString(v);
            } else {
              itemOut[k] = redactor.redactJson(v);
            }
          }
          return itemOut;
        }).toList(growable: false);
      } else {
        out[entry.key] = redactor.redactJson(entry.value);
      }
    }
    return out;
  }
}
