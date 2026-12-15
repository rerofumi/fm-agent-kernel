import '../audit_logger.dart';
import '../json_map_reader.dart';
import '../pcb.dart';
import '../syscall_error.dart';
import 'media_types.dart';
import 'page_types.dart';

/// JSONL record representing a single Dirty Page persisted to the Swap Store ([D-317], [D-1708]).
class DirtySwapRecord {
  DirtySwapRecord({
    required this.swapBatchId,
    required this.summaryPageId,
    required this.pageId,
    required this.sessionId,
    required this.pid,
    required this.createdAtTurn,
    required this.turnType,
    this.originProvider,
    this.originModel,
    required this.content,
    this.thoughtText,
    List<Map<String, dynamic>> toolCalls = const <Map<String, dynamic>>[],
    List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
    this.canonicalCallId,
    this.toolName,
    this.isError = false,
    required this.originalTokens,
    required this.swappedAtUtc,
  })  : toolCalls = List<Map<String, dynamic>>.unmodifiable(
          toolCalls.map((e) => Map<String, dynamic>.unmodifiable(e)),
        ),
        images = List<ImageAttachmentRef>.unmodifiable(images);

  factory DirtySwapRecord.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final rawImages = json['images'];
    final parsedImages = <ImageAttachmentRef>[];
    if (rawImages != null) {
      if (rawImages is! List) {
        throw const FormatException(
          'DirtySwapRecord.images must be a list when present.',
        );
      }
      for (final entry in rawImages) {
        if (entry is! Map) {
          throw const FormatException(
            'DirtySwapRecord.images entries must be JSON objects.',
          );
        }
        parsedImages.add(
          ImageAttachmentRef.fromJson(Map<String, dynamic>.from(entry)),
        );
      }
    }
    return DirtySwapRecord(
      swapBatchId: reader.requireString('swapBatchId'),
      summaryPageId: reader.requireString('summaryPageId'),
      pageId: reader.requireString('pageId'),
      sessionId: reader.requireString('sessionId'),
      pid: reader.requireInt('pid'),
      createdAtTurn: reader.requireInt('createdAtTurn'),
      turnType: reader.requireString('turnType'),
      originProvider: reader.optionalString('originProvider'),
      originModel: reader.optionalString('originModel'),
      content: reader.stringOr('content', ''),
      thoughtText: reader.optionalString('thoughtText'),
      toolCalls: reader.mapList('toolCalls'),
      images: parsedImages,
      canonicalCallId: reader.optionalString('canonicalCallId'),
      toolName: reader.optionalString('toolName'),
      isError: reader.boolOr('isError', false),
      originalTokens: reader.intOr('originalTokens', 0),
      swappedAtUtc: reader.requireUtcDateTime('swappedAtUtc'),
    );
  }

  final String swapBatchId;
  final String summaryPageId;
  final String pageId;
  final String sessionId;
  final Pid pid;
  final int createdAtTurn;
  final String turnType;
  final String? originProvider;
  final String? originModel;
  final String content;
  final String? thoughtText;
  final List<Map<String, dynamic>> toolCalls;
  final List<ImageAttachmentRef> images;
  final String? canonicalCallId;
  final String? toolName;
  final bool isError;
  final int originalTokens;
  final DateTime swappedAtUtc;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'swapBatchId': swapBatchId,
      'summaryPageId': summaryPageId,
      'pageId': pageId,
      'sessionId': sessionId,
      'pid': pid,
      'createdAtTurn': createdAtTurn,
      'turnType': turnType,
      'originProvider': originProvider,
      'originModel': originModel,
      'content': content,
      'thoughtText': thoughtText,
      'toolCalls': toolCalls,
      if (images.isNotEmpty)
        'images': images.map((e) => e.toJson()).toList(growable: false),
      'canonicalCallId': canonicalCallId,
      'toolName': toolName,
      'isError': isError,
      'originalTokens': originalTokens,
      'swappedAtUtc': swappedAtUtc.toUtc().toIso8601String(),
    };
  }
}

/// Ring 0 persistence contract for Dirty Page Swap Store write-back and `sys_mem_pagein` reload ([D-317]).
abstract interface class DirtySwapBackend {
  Future<SyscallResult<void>> writeBackTurnGroups({
    required String sessionId,
    Pid pid = 1,
    ProcessControlBlock? pcb,
    required String swapBatchId,
    required String summaryPageId,
    required List<DirtySwapRecord> records,
  });

  Future<SyscallResult<List<DirtySwapRecord>>> readSwappedPages({
    required String sessionId,
    Pid pid = 1,
    ProcessControlBlock? pcb,
    String? pageId,
    String? swapBatchId,
  });
}

/// Abstract Ring 0 interface for generating structured `SummaryPage` text from evicted turns ([D-317]).
abstract interface class DirtyPageSummarizer {
  Future<String> summarize({
    required String summaryPageId,
    required String swapBatchId,
    required List<String> evictedPageIds,
    required int originalTokens,
    required List<CanonicalTurn> turns,
    SecretRedactor? redactor,
  });
}

/// Zero-token deterministic structured summarizer for Dirty Page Swap ([D-317], `B-02`).
class DeterministicDirtyPageSummarizer implements DirtyPageSummarizer {
  const DeterministicDirtyPageSummarizer();

  static const int maxSnippetChars = 240;
  static const int maxSyscallSummaries = 12;

  @override
  Future<String> summarize({
    required String summaryPageId,
    required String swapBatchId,
    required List<String> evictedPageIds,
    required int originalTokens,
    required List<CanonicalTurn> turns,
    SecretRedactor? redactor,
  }) async {
    String redact(String input) =>
        redactor == null ? input : redactor.redactString(input);

    String clip(String input) {
      final singleLine = input.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (singleLine.length <= maxSnippetChars) {
        return singleLine;
      }
      return '${singleLine.substring(0, maxSnippetChars)}...';
    }

    final pageRangeLabel = evictedPageIds.isEmpty
        ? 'none'
        : evictedPageIds.length == 1
            ? evictedPageIds.first
            : '${evictedPageIds.first}..${evictedPageIds.last}';

    final userRequests = <String>[];
    final attachedImages = <ImageAttachmentRef>[];
    final syscallSummaries = <String>[];
    final assistantConclusions = <String>[];
    final callsById = <String, CanonicalToolCall>{};

    for (final turn in turns) {
      switch (turn) {
        case CanonicalUserTurn(:final text, :final images):
          final clean = clip(redact(text));
          if (clean.isNotEmpty) {
            userRequests.add('"$clean"');
          }
          if (images.isNotEmpty) {
            attachedImages.addAll(images);
          }
        case CanonicalSummaryTurn(:final text):
          final clean = clip(redact(text));
          if (clean.isNotEmpty) {
            assistantConclusions.add('"$clean"');
          }
        case CanonicalAssistantTurn():
          for (final tc in turn.toolCalls) {
            callsById[tc.canonicalCallId] = tc;
          }
          final clean = clip(redact(turn.content));
          if (clean.isNotEmpty) {
            assistantConclusions.add('"$clean"');
          }
        case CanonicalToolResultTurn():
          if (syscallSummaries.length < maxSyscallSummaries) {
            final call = callsById[turn.canonicalCallId];
            final target = _extractSyscallTarget(call?.arguments, redact);
            final status = turn.isError ? 'error' : 'ok';
            final label = target == null
                ? '${turn.toolName}($status)'
                : '${turn.toolName}($target -> $status)';
            syscallSummaries.add(label);
          }
      }
    }

    final lines = <String>[
      '[SummaryPage $summaryPageId | swap=$swapBatchId | evictedPages=$pageRangeLabel (${evictedPageIds.length} pages, orig: $originalTokens tokens)]',
    ];
    if (userRequests.isNotEmpty) {
      lines.add('- User requests: ${userRequests.take(3).join('; ')}');
    }
    if (attachedImages.isNotEmpty) {
      final imageSummaries = attachedImages
          .map(
            (img) => '${img.mediaId} (${img.mimeType} ${img.width}x${img.height})',
          )
          .join(', ');
      lines.add(
        '- Attached images: $imageSummaries — re-inspect via sys_mem_pagein({"mediaId": "${attachedImages.first.mediaId}"})',
      );
    }
    if (syscallSummaries.isNotEmpty) {
      lines.add('- Executed syscalls: ${syscallSummaries.join(', ')}');
    }
    if (assistantConclusions.isNotEmpty) {
      lines.add(
        '- Assistant key conclusions: ${assistantConclusions.take(3).join('; ')}',
      );
    }
    lines.add(
      '- Reload full verbatim turns if needed: sys_mem_pagein({"pageId": "$summaryPageId"}) or specific pageId in $pageRangeLabel.',
    );
    return lines.join('\n');
  }

  static String? _extractSyscallTarget(
    Map<String, dynamic>? args,
    String Function(String) redact,
  ) {
    if (args == null || args.isEmpty) {
      return null;
    }
    final path = args['path'];
    if (path is String && path.isNotEmpty) {
      return redact(path);
    }
    final cmd = args['command'];
    if (cmd is String && cmd.isNotEmpty) {
      final rawArgs = args['args'];
      if (rawArgs is List && rawArgs.isNotEmpty) {
        return redact('$cmd ${rawArgs.join(' ')}');
      }
      return redact(cmd);
    }
    final server = args['server'];
    final tool = args['tool'];
    if (server is String && tool is String) {
      return redact('$server:$tool');
    }
    return null;
  }
}

/// Pure Dirty Page Turn Group partitioning and swap-record serialization helpers ([D-316], [D-317], [D-1309]).
class DirtyPageSwapper {
  const DirtyPageSwapper._();

  /// Splits Segment 1 [turns] into atomic [TurnGroupRange]s preserving `assistant(toolCalls) + tool*` pairing ([D-316]).
  static List<TurnGroupRange> splitIntoTurnGroups(List<CanonicalTurn> turns) {
    final groups = <TurnGroupRange>[];
    var i = 0;
    while (i < turns.length) {
      final turn = turns[i];
      if (turn is CanonicalAssistantTurn && turn.toolCalls.isNotEmpty) {
        var end = i;
        while (end + 1 < turns.length &&
            turns[end + 1] is CanonicalToolResultTurn) {
          end += 1;
        }
        groups.add(
          TurnGroupRange(
            startTurnIndex: i,
            endTurnIndexInclusive: end,
            isToolStep: true,
          ),
        );
        i = end + 1;
      } else {
        groups.add(
          TurnGroupRange(
            startTurnIndex: i,
            endTurnIndexInclusive: i,
            isToolStep: false,
          ),
        );
        i += 1;
      }
    }
    return groups;
  }

  /// Builds a persistent [DirtySwapRecord] from a Segment 1 [CanonicalTurn] ([D-317]).
  static DirtySwapRecord buildDirtySwapRecord({
    required CanonicalTurn turn,
    required String swapBatchId,
    required String summaryPageId,
    required String pageId,
    required String sessionId,
    required Pid pid,
    required int createdAtTurn,
    required int originalTokens,
    required DateTime swappedAtUtc,
  }) {
    switch (turn) {
      case CanonicalUserTurn(:final text, :final images):
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'user',
          content: text,
          images: images,
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
      case CanonicalAssistantTurn():
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'assistant',
          originProvider: turn.originProvider,
          originModel: turn.originModel,
          content: turn.content,
          thoughtText: turn.thoughtText,
          toolCalls: turn.toolCalls
              .map(
                (tc) => <String, dynamic>{
                  'canonicalCallId': tc.canonicalCallId,
                  'name': tc.name,
                  'arguments': tc.arguments,
                },
              )
              .toList(growable: false),
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
      case CanonicalToolResultTurn():
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'tool',
          content: turn.content,
          canonicalCallId: turn.canonicalCallId,
          toolName: turn.toolName,
          isError: turn.isError,
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
      case CanonicalSummaryTurn(:final text):
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'summary',
          content: text,
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
    }
  }
}
