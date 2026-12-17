import '../json_map_reader.dart';
import 'media_types.dart';

/// Canonical tool call emitted by an assistant turn ([D-007]).
class CanonicalToolCall {
  CanonicalToolCall({
    required this.canonicalCallId,
    required this.name,
    required Map<String, dynamic> arguments,
  }) : arguments = Map<String, dynamic>.unmodifiable(arguments);

  factory CanonicalToolCall.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final canonicalCallId = reader.optionalString('canonicalCallId');
    final name = reader.optionalString('name');
    if (canonicalCallId == null || name == null) {
      throw const FormatException(
        'CanonicalToolCall requires string canonicalCallId and name.',
      );
    }
    return CanonicalToolCall(
      canonicalCallId: canonicalCallId,
      name: name,
      arguments: reader.mapOrEmpty('arguments'),
    );
  }

  final String canonicalCallId;
  final String name;
  final Map<String, dynamic> arguments;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'canonicalCallId': canonicalCallId,
    'name': name,
    'arguments': arguments,
  };
}

/// Base class for append-only conversation turns in Segment 1 ([D-007], [D-817]).
sealed class CanonicalTurn {
  const CanonicalTurn();

  /// Serializes this turn with its discriminant `turnType` tag (`user`, `assistant`, `tool_result`, `summary`).
  Map<String, dynamic> toJson();

  /// Deserializes any of the 4 [CanonicalTurn] subclasses from a snapshot JSON map ([D-817]).
  static CanonicalTurn fromJson(Map<String, dynamic> json) {
    final turnType = json['turnType'];
    return switch (turnType) {
      'user' => CanonicalUserTurn.fromJson(json),
      'assistant' => CanonicalAssistantTurn.fromJson(json),
      'tool_result' => CanonicalToolResultTurn.fromJson(json),
      'summary' => CanonicalSummaryTurn.fromJson(json),
      _ => throw FormatException('Unknown CanonicalTurn.turnType "$turnType".'),
    };
  }
}

/// User prompt turn recorded in Segment 1 ([D-007], [D-817], [D-1701], [D-1708]).
class CanonicalUserTurn extends CanonicalTurn {
  const CanonicalUserTurn({required this.text})
    : images = const <ImageAttachmentRef>[];

  CanonicalUserTurn.withImages({
    required this.text,
    List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
  }) : images = List<ImageAttachmentRef>.unmodifiable(images);

  factory CanonicalUserTurn.fromJson(Map<String, dynamic> json) {
    final text = json['text'];
    if (text is! String) {
      throw const FormatException('CanonicalUserTurn.text must be a string.');
    }
    final rawImages = json['images'];
    if (rawImages == null) {
      return CanonicalUserTurn(text: text);
    }
    if (rawImages is! List) {
      throw const FormatException(
        'CanonicalUserTurn.images must be a list when present.',
      );
    }
    if (rawImages.isEmpty) {
      return CanonicalUserTurn(text: text);
    }
    final parsedImages = <ImageAttachmentRef>[];
    for (final entry in rawImages) {
      if (entry is! Map) {
        throw const FormatException(
          'CanonicalUserTurn.images entries must be JSON objects.',
        );
      }
      parsedImages.add(
        ImageAttachmentRef.fromJson(Map<String, dynamic>.from(entry)),
      );
    }
    return CanonicalUserTurn.withImages(text: text, images: parsedImages);
  }

  final String text;
  final List<ImageAttachmentRef> images;

  /// Renders the Segment 1 text content with deterministic `[ImageRef ...]` stubs ([D-1703]).
  String renderProjectedContent() {
    if (images.isEmpty) {
      return text;
    }
    final stubs = images.map(formatImageAttachmentStub).join('\n');
    if (text.isEmpty) {
      return stubs;
    }
    return '$text\n\n$stubs';
  }

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'turnType': 'user',
    'text': text,
    if (images.isNotEmpty)
      'images': images.map((img) => img.toJson()).toList(growable: false),
  };
}

/// Assistant response turn recorded in Segment 1 with origin metadata for State Spill prevention ([D-007]).
class CanonicalAssistantTurn extends CanonicalTurn {
  CanonicalAssistantTurn({
    required this.originProvider,
    required this.originModel,
    String? content,
    this.thoughtText,
    this.rawReasoningDetails,
    List<CanonicalToolCall> toolCalls = const <CanonicalToolCall>[],
  }) : content = content ?? '',
       toolCalls = List<CanonicalToolCall>.unmodifiable(toolCalls);

  factory CanonicalAssistantTurn.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final originProvider = reader.optionalString('originProvider');
    final originModel = reader.optionalString('originModel');
    if (originProvider == null || originModel == null) {
      throw const FormatException(
        'CanonicalAssistantTurn requires string originProvider and originModel.',
      );
    }
    final calls = reader
        .mapList('toolCalls')
        .map(CanonicalToolCall.fromJson)
        .toList(growable: false);
    return CanonicalAssistantTurn(
      originProvider: originProvider,
      originModel: originModel,
      content: reader.optionalString('content'),
      thoughtText: reader.optionalString('thoughtText'),
      rawReasoningDetails: json['rawReasoningDetails'],
      toolCalls: calls,
    );
  }

  final String originProvider;
  final String originModel;

  /// Normalized text content (`""` when empty on tool-call-only turns).
  final String content;
  final String? thoughtText;

  /// Provider-specific encrypted reasoning signatures (`reasoning_details` / `thought_signature`).
  final Object? rawReasoningDetails;
  final List<CanonicalToolCall> toolCalls;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'turnType': 'assistant',
    'originProvider': originProvider,
    'originModel': originModel,
    'content': content,
    'thoughtText': thoughtText,
    'rawReasoningDetails': rawReasoningDetails,
    'toolCalls': toolCalls.map((c) => c.toJson()).toList(growable: false),
  };
}

/// Syscall tool execution result turn recorded in Segment 1.
class CanonicalToolResultTurn extends CanonicalTurn {
  const CanonicalToolResultTurn({
    required this.canonicalCallId,
    required this.toolName,
    required this.content,
    this.isError = false,
  });

  factory CanonicalToolResultTurn.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final canonicalCallId = reader.optionalString('canonicalCallId');
    final toolName = reader.optionalString('toolName');
    final content = reader.optionalString('content');
    if (canonicalCallId == null || toolName == null || content == null) {
      throw const FormatException(
        'CanonicalToolResultTurn requires string canonicalCallId, toolName, and content.',
      );
    }
    return CanonicalToolResultTurn(
      canonicalCallId: canonicalCallId,
      toolName: toolName,
      content: content,
      isError: reader.boolOr('isError', false),
    );
  }

  final String canonicalCallId;
  final String toolName;
  final String content;
  final bool isError;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'turnType': 'tool_result',
    'canonicalCallId': canonicalCallId,
    'toolName': toolName,
    'content': content,
    'isError': isError,
  };
}

/// Deterministic structured summary turn replacing swapped-out Dirty Page Turn Groups ([D-317]).
class CanonicalSummaryTurn extends CanonicalTurn {
  const CanonicalSummaryTurn({
    required this.summaryPageId,
    required this.swapBatchId,
    required this.text,
  });

  factory CanonicalSummaryTurn.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final summaryPageId = reader.optionalString('summaryPageId');
    final swapBatchId = reader.optionalString('swapBatchId');
    final text = reader.optionalString('text');
    if (summaryPageId == null || swapBatchId == null || text == null) {
      throw const FormatException(
        'CanonicalSummaryTurn requires string summaryPageId, swapBatchId, and text.',
      );
    }
    return CanonicalSummaryTurn(
      summaryPageId: summaryPageId,
      swapBatchId: swapBatchId,
      text: text,
    );
  }

  final String summaryPageId;
  final String swapBatchId;
  final String text;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'turnType': 'summary',
    'summaryPageId': summaryPageId,
    'swapBatchId': swapBatchId,
    'text': text,
  };
}

/// Atomic range of Segment 1 turns that must be swapped together to preserve `tool_call_id` pairing ([D-316]).
class TurnGroupRange {
  const TurnGroupRange({
    required this.startTurnIndex,
    required this.endTurnIndexInclusive,
    required this.isToolStep,
  }) : assert(startTurnIndex >= 0),
       assert(endTurnIndexInclusive >= startTurnIndex);

  final int startTurnIndex;
  final int endTurnIndexInclusive;
  final bool isToolStep;

  int get length => endTurnIndexInclusive - startTurnIndex + 1;
}
