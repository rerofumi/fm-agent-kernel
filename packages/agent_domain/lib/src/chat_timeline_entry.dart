import 'package:meta/meta.dart';

const Object _chatTimelineUnset = Object();

/// Kind of persisted chat timeline entry ([D-1406]).
enum ChatTimelineEntryKind {
  userMessage('user_message'),
  botMessage('bot_message'),
  taskNotification('task_notification'),
  systemNotice('system_notice');

  const ChatTimelineEntryKind(this.wireValue);

  final String wireValue;

  static ChatTimelineEntryKind? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in ChatTimelineEntryKind.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Pure immutable chat timeline record persisted per stream (`chat:direct:*`, `chat:group`) ([D-1406]).
@immutable
final class ChatTimelineEntry {
  ChatTimelineEntry({
    required this.entryId,
    required this.streamContextId,
    required this.kind,
    required this.timestampUtc,
    this.personaId,
    this.displayName,
    required this.text,
    this.cwd,
    Map<String, dynamic> metadata = const <String, dynamic>{},
  }) : metadata = Map<String, dynamic>.unmodifiable(_deepCopyMap(metadata));

  final String entryId;
  final String streamContextId;
  final ChatTimelineEntryKind kind;
  final String timestampUtc;
  final String? personaId;
  final String? displayName;
  final String text;
  final String? cwd;
  final Map<String, dynamic> metadata;

  ChatTimelineEntry copyWith({
    String? entryId,
    String? streamContextId,
    ChatTimelineEntryKind? kind,
    String? timestampUtc,
    Object? personaId = _chatTimelineUnset,
    Object? displayName = _chatTimelineUnset,
    String? text,
    Object? cwd = _chatTimelineUnset,
    Map<String, dynamic>? metadata,
  }) {
    return ChatTimelineEntry(
      entryId: entryId ?? this.entryId,
      streamContextId: streamContextId ?? this.streamContextId,
      kind: kind ?? this.kind,
      timestampUtc: timestampUtc ?? this.timestampUtc,
      personaId: identical(personaId, _chatTimelineUnset)
          ? this.personaId
          : personaId as String?,
      displayName: identical(displayName, _chatTimelineUnset)
          ? this.displayName
          : displayName as String?,
      text: text ?? this.text,
      cwd: identical(cwd, _chatTimelineUnset) ? this.cwd : cwd as String?,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'entryId': entryId,
        'streamContextId': streamContextId,
        'kind': kind.wireValue,
        'timestampUtc': timestampUtc,
        'personaId': personaId,
        'displayName': displayName,
        'text': text,
        'cwd': cwd,
        'metadata': _deepCopyMap(metadata),
      };

  factory ChatTimelineEntry.fromJson(Map<String, dynamic> json) {
    final entryId = json['entryId'];
    if (entryId is! String || entryId.trim().isEmpty) {
      throw const FormatException(
        'ChatTimelineEntry.entryId must be a non-empty string.',
      );
    }
    final streamContextId = json['streamContextId'];
    if (streamContextId is! String || streamContextId.trim().isEmpty) {
      throw const FormatException(
        'ChatTimelineEntry.streamContextId must be a non-empty string.',
      );
    }
    final rawKind = json['kind'];
    if (rawKind is! String) {
      throw const FormatException('ChatTimelineEntry.kind must be a string.');
    }
    final kind = ChatTimelineEntryKind.tryParse(rawKind);
    if (kind == null) {
      throw FormatException('Unknown ChatTimelineEntryKind "$rawKind".');
    }
    final timestampUtc = json['timestampUtc'];
    if (timestampUtc is! String || timestampUtc.trim().isEmpty) {
      throw const FormatException(
        'ChatTimelineEntry.timestampUtc must be a non-empty string.',
      );
    }
    final text = json['text'];
    if (text is! String) {
      throw const FormatException('ChatTimelineEntry.text must be a string.');
    }
    final personaId = json['personaId'];
    if (personaId != null && personaId is! String) {
      throw const FormatException(
        'ChatTimelineEntry.personaId must be a string or null.',
      );
    }
    final displayName = json['displayName'];
    if (displayName != null && displayName is! String) {
      throw const FormatException(
        'ChatTimelineEntry.displayName must be a string or null.',
      );
    }
    final cwd = json['cwd'];
    if (cwd != null && cwd is! String) {
      throw const FormatException(
        'ChatTimelineEntry.cwd must be a string or null.',
      );
    }
    final rawMeta = json['metadata'];
    final Map<String, dynamic> metadata;
    if (rawMeta == null) {
      metadata = const <String, dynamic>{};
    } else if (rawMeta is Map) {
      metadata = Map<String, dynamic>.from(rawMeta);
    } else {
      throw const FormatException(
        'ChatTimelineEntry.metadata must be an object or null.',
      );
    }

    return ChatTimelineEntry(
      entryId: entryId,
      streamContextId: streamContextId,
      kind: kind,
      timestampUtc: timestampUtc,
      personaId: personaId as String?,
      displayName: displayName as String?,
      text: text,
      cwd: cwd as String?,
      metadata: metadata,
    );
  }

  static Map<String, dynamic> _deepCopyMap(Map<String, dynamic> input) {
    final out = <String, dynamic>{};
    for (final entry in input.entries) {
      out[entry.key] = _deepCopyValue(entry.value);
    }
    return out;
  }

  static dynamic _deepCopyValue(dynamic value) {
    if (value is Map) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        out[entry.key.toString()] = _deepCopyValue(entry.value);
      }
      return Map<String, dynamic>.unmodifiable(out);
    }
    if (value is List) {
      return List<dynamic>.unmodifiable(value.map(_deepCopyValue));
    }
    return value;
  }

  @override
  bool operator ==(Object other) {
    return other is ChatTimelineEntry &&
        other.entryId == entryId &&
        other.streamContextId == streamContextId &&
        other.kind == kind &&
        other.timestampUtc == timestampUtc &&
        other.personaId == personaId &&
        other.displayName == displayName &&
        other.text == text &&
        other.cwd == cwd &&
        _deepEquals(other.metadata, metadata);
  }

  @override
  int get hashCode => Object.hash(
        entryId,
        streamContextId,
        kind,
        timestampUtc,
        personaId,
        displayName,
        text,
        cwd,
        _deepHash(metadata),
      );

  static bool _deepEquals(dynamic a, dynamic b) {
    if (identical(a, b)) {
      return true;
    }
    if (a is Map && b is Map) {
      if (a.length != b.length) {
        return false;
      }
      for (final key in a.keys) {
        if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) {
          return false;
        }
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) {
        return false;
      }
      for (var i = 0; i < a.length; i++) {
        if (!_deepEquals(a[i], b[i])) {
          return false;
        }
      }
      return true;
    }
    return a == b;
  }

  static int _deepHash(dynamic value) {
    if (value is Map) {
      return Object.hashAllUnordered(
        value.entries.map((e) => Object.hash(e.key, _deepHash(e.value))),
      );
    }
    if (value is List) {
      return Object.hashAll(value.map(_deepHash));
    }
    return value.hashCode;
  }
}
