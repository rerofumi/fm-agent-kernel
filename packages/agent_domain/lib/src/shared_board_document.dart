import 'package:agent_kernel/agent_kernel.dart';
import 'package:meta/meta.dart';

/// Pure immutable value object representing a collaborative Markdown shared board ([D-1404], U-04).
@immutable
final class SharedBoardDocument {
  const SharedBoardDocument({
    required this.boardId,
    required this.title,
    this.contentMarkdown = '',
    required this.createdAtUtc,
    String? updatedAtUtc,
    this.lastEditedByActorType = 'human',
    this.lastEditedById = 'human',
  }) : updatedAtUtc = updatedAtUtc ?? createdAtUtc;

  /// Safe board identifier pattern preventing path traversal (`[D-1404]`).
  static final RegExp validBoardIdPattern =
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$');

  /// Reserved names that must not be used as board identifiers.
  static const Set<String> reservedBoardIds = <String>{
    '_index',
    '_active',
  };

  /// Validates [boardId] against traversal, reserved names, and [validBoardIdPattern].
  static SyscallError? validateBoardId(String boardId) {
    if (boardId.isEmpty ||
        boardId.contains('..') ||
        boardId.contains('/') ||
        boardId.contains(r'\') ||
        reservedBoardIds.contains(boardId.toLowerCase()) ||
        !validBoardIdPattern.hasMatch(boardId)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SHARED_BOARD_ID',
        message:
            'Invalid shared boardId "$boardId": must match ${validBoardIdPattern.pattern}.',
        recoverable: true,
      );
    }
    return null;
  }

  final String boardId;
  final String title;
  final String contentMarkdown;
  final String createdAtUtc;
  final String updatedAtUtc;
  final String lastEditedByActorType;
  final String lastEditedById;

  /// Character length of [contentMarkdown].
  int get charCount => contentMarkdown.length;

  /// Validates this document's [boardId] and [title].
  SyscallError? validate() {
    final idErr = validateBoardId(boardId);
    if (idErr != null) {
      return idErr;
    }
    if (title.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_SHARED_BOARD_TITLE',
        message: 'SharedBoardDocument.title must not be empty.',
        recoverable: true,
      );
    }
    return null;
  }

  SharedBoardDocument copyWith({
    String? title,
    String? contentMarkdown,
    String? updatedAtUtc,
    String? lastEditedByActorType,
    String? lastEditedById,
  }) {
    return SharedBoardDocument(
      boardId: boardId,
      title: title ?? this.title,
      contentMarkdown: contentMarkdown ?? this.contentMarkdown,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
      lastEditedByActorType:
          lastEditedByActorType ?? this.lastEditedByActorType,
      lastEditedById: lastEditedById ?? this.lastEditedById,
    );
  }

  /// Metadata-only JSON summary for board listing responses.
  Map<String, dynamic> toSummaryJson() => <String, dynamic>{
        'boardId': boardId,
        'title': title,
        'createdAtUtc': createdAtUtc,
        'updatedAtUtc': updatedAtUtc,
        'lastEditedByActorType': lastEditedByActorType,
        'lastEditedById': lastEditedById,
        'charCount': charCount,
      };

  /// Full JSON representation including [contentMarkdown].
  Map<String, dynamic> toJson() => <String, dynamic>{
        ...toSummaryJson(),
        'contentMarkdown': contentMarkdown,
      };

  factory SharedBoardDocument.fromJson(Map<String, dynamic> json) {
    final rawBoardId = json['boardId'];
    if (rawBoardId is! String) {
      throw const FormatException(
        'INVALID_SHARED_BOARD_ID: SharedBoardDocument.boardId must be a string.',
      );
    }
    final idErr = validateBoardId(rawBoardId);
    if (idErr != null) {
      throw FormatException('${idErr.reason}: ${idErr.message}');
    }

    final rawTitle = json['title'];
    if (rawTitle is! String || rawTitle.trim().isEmpty) {
      throw const FormatException(
        'INVALID_SHARED_BOARD_TITLE: SharedBoardDocument.title must be a non-empty string.',
      );
    }

    final rawContent = json['contentMarkdown'];
    if (rawContent != null && rawContent is! String) {
      throw const FormatException(
        'SharedBoardDocument.contentMarkdown must be a string.',
      );
    }

    final nowFallback = DateTime.now().toUtc().toIso8601String();
    final createdAtUtc =
        json['createdAtUtc'] is String && (json['createdAtUtc'] as String).isNotEmpty
            ? json['createdAtUtc'] as String
            : nowFallback;
    final updatedAtUtc =
        json['updatedAtUtc'] is String && (json['updatedAtUtc'] as String).isNotEmpty
            ? json['updatedAtUtc'] as String
            : createdAtUtc;
    final actorType = json['lastEditedByActorType'] is String &&
            (json['lastEditedByActorType'] as String).trim().isNotEmpty
        ? (json['lastEditedByActorType'] as String).trim()
        : 'human';
    final actorId = json['lastEditedById'] is String &&
            (json['lastEditedById'] as String).trim().isNotEmpty
        ? (json['lastEditedById'] as String).trim()
        : 'human';

    return SharedBoardDocument(
      boardId: rawBoardId,
      title: rawTitle,
      contentMarkdown: (rawContent as String?) ?? '',
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
      lastEditedByActorType: actorType,
      lastEditedById: actorId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SharedBoardDocument &&
        other.boardId == boardId &&
        other.title == title &&
        other.contentMarkdown == contentMarkdown &&
        other.createdAtUtc == createdAtUtc &&
        other.updatedAtUtc == updatedAtUtc &&
        other.lastEditedByActorType == lastEditedByActorType &&
        other.lastEditedById == lastEditedById;
  }

  @override
  int get hashCode => Object.hash(
        boardId,
        title,
        contentMarkdown,
        createdAtUtc,
        updatedAtUtc,
        lastEditedByActorType,
        lastEditedById,
      );
}
