import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../store/board_card_markdown_codec.dart';
import '../store/board_card_store.dart';

/// Pure in-memory [BoardCardStore] backend for standalone Mode A `StackedTaskManager`
/// sessions and tests that do not persist card files to disk ([D-1323]).
class InMemoryBoardCardStore implements BoardCardStore {
  InMemoryBoardCardStore({
    this.targetWorkspaceDir,
    SecretRedactor? redactor,
  }) : redactor = redactor ?? SecretRedactor();

  @override
  final String? agentHomeDir = null;

  @override
  final String? targetWorkspaceDir;

  @override
  final SecretRedactor redactor;

  final Map<String, BoardCard> _cards = <String, BoardCard>{};

  @override
  bool get isBotMode => false;

  @override
  String get cardsRootDir => targetWorkspaceDir == null
      ? ''
      : p.normalize(
          p.join(targetWorkspaceDir!.trim(), '.agent_os', 'kanban', 'cards'),
        );

  @override
  String cardFilePath(String cardId) {
    final err = BoardCard.validateCardId(cardId);
    if (err != null) {
      throw ArgumentError.value(cardId, 'cardId', err.message);
    }
    return p.normalize(p.join(cardsRootDir, '$cardId.json'));
  }

  @override
  String? cardArtifactsDirPath(String cardId) {
    final err = BoardCard.validateCardId(cardId);
    if (err != null) {
      throw ArgumentError.value(cardId, 'cardId', err.message);
    }
    return null;
  }

  @override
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
    _cards[redacted.cardId] = redacted;
    return SyscallResult<BoardCard>.success(redacted);
  }

  @override
  Future<SyscallResult<BoardCard>> load(String cardId) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<BoardCard>.failure(idErr);
    }
    final card = _cards[cardId];
    if (card == null) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Card "$cardId" was not found in memory store.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<BoardCard>.success(card);
  }

  @override
  Future<List<BoardCard>> loadAll({
    void Function(String filePath, String error)? onCorruptedFile,
  }) async {
    final list = _cards.values.toList(growable: false)
      ..sort(BoardCard.comparePriority);
    return list;
  }

  @override
  Future<SyscallResult<bool>> delete(String cardId) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<bool>.failure(idErr);
    }
    return SyscallResult<bool>.success(_cards.remove(cardId) != null);
  }
}
