import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Logical identity of a long-lived persona conversation or task session ([D-815]).
final class SessionKey {
  factory SessionKey({
    required String personaId,
    required String contextId,
  }) {
    final normalizedPersona =
        personaId.trim().isEmpty ? 'default' : personaId.trim();
    final normalizedContext = contextId.trim();
    if (normalizedContext.isEmpty) {
      throw ArgumentError.value(
        contextId,
        'contextId',
        'SessionKey.contextId must not be empty.',
      );
    }
    return SessionKey._(
      personaId: normalizedPersona,
      contextId: normalizedContext,
    );
  }

  const SessionKey._({
    required this.personaId,
    required this.contextId,
  });

  factory SessionKey.fromJson(Map<String, dynamic> json) {
    final rawPersona = json['personaId'];
    final rawContext = json['contextId'];
    if (rawPersona is! String || rawContext is! String) {
      throw const FormatException(
        'SessionKey requires string personaId and contextId fields.',
      );
    }
    return SessionKey(personaId: rawPersona, contextId: rawContext);
  }

  static final RegExp _unsafeFileChars = RegExp(r'[^a-zA-Z0-9_-]');

  /// `'default'` in Mode B, `<id>` in Mode C, or `'mode_a'` in Mode A.
  final String personaId;

  /// Logical channel/task identifier, e.g. `'chat:main'`, `'card:01'`, `'task:t1'`,
  /// or `'session:<sessionId>'` when caller omitted `fm_agent_os/contextId`.
  final String contextId;

  /// Canonical string form `<personaId>::<contextId>`.
  String get canonicalKey => '$personaId::$contextId';

  /// Returns `true` when [contextId] identifies a multi-persona group/conference
  /// discussion session (`'chat:group'` or `'conference:*'`; [D-2702]).
  static bool isGroupChatContextId(String contextId) {
    final normalized = contextId.trim();
    return normalized == 'chat:group' || normalized.startsWith('conference:');
  }

  /// Whether this session key belongs to a group/conference discussion context ([D-2702]).
  bool get isGroupChatContext => isGroupChatContextId(contextId);

  /// Encodes [contextId] into a deterministic, collision-free, single directory segment
  /// `<safeContextPrefix>__<sha256_12>` (only `[a-zA-Z0-9_-]`, never `.` or `..` or separators; [D-1702]).
  static String encodeContextDirectoryName(String contextId) {
    final normalized = contextId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(
        contextId,
        'contextId',
        'contextId must not be empty.',
      );
    }
    final safePrefix = _sanitizeStemPart(normalized, maxLen: 32);
    final hash12 =
        sha256.convert(utf8.encode(normalized)).toString().substring(0, 12);
    return '${safePrefix}__$hash12';
  }

  /// Deterministic, collision-free directory segment for [contextId] under `.agent_os/media/` ([D-1702]).
  String get encodedContextDirectoryName =>
      encodeContextDirectoryName(contextId);

  /// Deterministic, collision-free filename stem `<safePersona>__<safeCtxPrefix>__<sha256_12>`
  /// used under `<stateRootDir>/.agent_os/sessions/<encodedFileStem>.jsonl`.
  String get encodedFileStem {
    final safePersona = _sanitizeStemPart(personaId, maxLen: 24);
    final safeCtx = _sanitizeStemPart(contextId, maxLen: 24);
    final hash12 =
        sha256.convert(utf8.encode(canonicalKey)).toString().substring(0, 12);
    return '${safePersona}__${safeCtx}__$hash12';
  }

  static String _sanitizeStemPart(String raw, {required int maxLen}) {
    final replaced = raw.replaceAll(_unsafeFileChars, '_');
    final collapsed = replaced.replaceAll(RegExp(r'_+'), '_');
    final trimmed = collapsed.replaceAll(RegExp(r'^_+|_+$'), '');
    final base = trimmed.isEmpty ? 'x' : trimmed;
    return base.length <= maxLen ? base : base.substring(0, maxLen);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'personaId': personaId,
        'contextId': contextId,
        'canonicalKey': canonicalKey,
      };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SessionKey &&
        other.personaId == personaId &&
        other.contextId == contextId;
  }

  @override
  int get hashCode => Object.hash(personaId, contextId);

  @override
  String toString() => canonicalKey;
}
