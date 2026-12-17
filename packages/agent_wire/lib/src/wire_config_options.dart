import 'acp_protocol_constants.dart';

/// Normalized option item inside an ACP `configOptions` entry ([D-1901]).
final class WireConfigOptionChoice {
  const WireConfigOptionChoice({
    required this.value,
    required this.name,
    this.description,
  });

  final String value;
  final String name;
  final String? description;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'value': value,
        'name': name,
        if (description != null) 'description': description,
      };
}

/// Parsed snapshot of an ACP `configOptions` list ([D-1901]).
final class WireConfigOptionsSnapshot {
  const WireConfigOptionsSnapshot({
    required this.isValidList,
    required this.hasModelEntry,
    required this.modelCurrentValue,
    required this.modelOptionMaps,
    required this.hasReasoningEffortEntry,
    required this.reasoningEffortCurrentValue,
    required this.reasoningEffortOptionMaps,
  });

  static const WireConfigOptionsSnapshot empty = WireConfigOptionsSnapshot(
    isValidList: false,
    hasModelEntry: false,
    modelCurrentValue: null,
    modelOptionMaps: <Map<String, dynamic>>[],
    hasReasoningEffortEntry: false,
    reasoningEffortCurrentValue: null,
    reasoningEffortOptionMaps: <Map<String, dynamic>>[],
  );

  /// Tolerance parser for `session/new`, `session_resume`, `set_config_option`,
  /// and `config_option_update` payloads. Never throws on malformed elements.
  factory WireConfigOptionsSnapshot.parse(Object? raw) {
    if (raw is! List) {
      return empty;
    }

    var hasModelEntry = false;
    String? modelCurrentValue;
    var modelOptionMaps = const <Map<String, dynamic>>[];

    var hasReasoningEffortEntry = false;
    String? reasoningEffortCurrentValue;
    var reasoningEffortOptionMaps = const <Map<String, dynamic>>[];

    for (final item in raw) {
      if (item is! Map) {
        continue;
      }
      final id = item['id'];
      if (id == AcpConfigOptionIds.model) {
        hasModelEntry = true;
        final rawCurrent = item['currentValue'];
        modelCurrentValue = rawCurrent is String ? rawCurrent : null;
        final rawOptions = item['options'];
        if (rawOptions is List) {
          modelOptionMaps = _copyOptionMaps(rawOptions);
        }
      } else if (id == AcpConfigOptionIds.reasoningEffort) {
        hasReasoningEffortEntry = true;
        final rawCurrent = item['currentValue'];
        reasoningEffortCurrentValue = rawCurrent is String ? rawCurrent : null;
        final rawOptions = item['options'];
        if (rawOptions is List) {
          reasoningEffortOptionMaps = _copyOptionMaps(rawOptions);
        }
      }
    }

    return WireConfigOptionsSnapshot(
      isValidList: true,
      hasModelEntry: hasModelEntry,
      modelCurrentValue: modelCurrentValue,
      modelOptionMaps: modelOptionMaps,
      hasReasoningEffortEntry: hasReasoningEffortEntry,
      reasoningEffortCurrentValue: reasoningEffortCurrentValue,
      reasoningEffortOptionMaps: reasoningEffortOptionMaps,
    );
  }

  final bool isValidList;
  final bool hasModelEntry;
  final String? modelCurrentValue;
  final List<Map<String, dynamic>> modelOptionMaps;
  final bool hasReasoningEffortEntry;
  final String? reasoningEffortCurrentValue;
  final List<Map<String, dynamic>> reasoningEffortOptionMaps;

  /// Non-empty raw model identifier if present, else `null`.
  String? get nonEmptyModelValue =>
      (modelCurrentValue != null && modelCurrentValue!.isNotEmpty)
          ? modelCurrentValue
          : null;

  static List<Map<String, dynamic>> _copyOptionMaps(List<dynamic> rawList) {
    final copied = <Map<String, dynamic>>[];
    for (final element in rawList) {
      if (element is! Map) {
        continue;
      }
      copied.add(
        element.map<String, dynamic>(
          (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
        ),
      );
    }
    return List<Map<String, dynamic>>.unmodifiable(copied);
  }
}
