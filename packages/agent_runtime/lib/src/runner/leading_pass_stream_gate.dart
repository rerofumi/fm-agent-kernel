import 'package:agent_kernel/agent_kernel.dart';

import '../syscalls/syscall_catalog.dart';

/// Buffered LLM stream entry held while [LeadingPassStreamGate] awaits
/// disambiguation of a leading `[PASS]` / `PASS` token ([D-1407], [D-1919]).
typedef BufferedPassStreamEntry = ({
  int turnIndex,
  LlmStreamEvent event,
  void Function(LlmStreamEvent event)? externalSink,
});

/// Callback dispatching a single [LlmStreamEvent] downstream once the gate is open.
typedef PassStreamDispatcher = void Function(
  int turnIndex,
  LlmStreamEvent event,
  void Function(LlmStreamEvent event)? externalSink,
);

/// Callback evaluating whether a tool call `(toolName, toolArgs)` should open
/// [LeadingPassStreamGate] and flush buffered stream events ([D-2211]).
typedef PassGateOpeningPredicate = bool Function(
  String toolName,
  Map<String, dynamic> toolArgs,
);

/// Single-layer leading `[PASS]` / `PASS` stream suppression state machine ([D-1407], [D-1919], [D-2211]).
///
/// Buffers incremental [LlmStreamEvent] deltas during round-robin intent checks
/// while accumulated text could still resolve to `[PASS]` or `PASS`, and
/// immediately releases + flushes the buffer whenever:
/// - accumulated text diverges from a `[PASS]` / `PASS` prefix, or
/// - any mutating tool (derived from [SyscallCatalog.passGateOpeningToolNames]
///   or [opensPassGatePredicate]) is called.
class LeadingPassStreamGate {
  LeadingPassStreamGate({
    Set<String>? passGateOpeningTools,
    PassGateOpeningPredicate? opensPassGatePredicate,
  })  : _passGateOpeningTools =
            passGateOpeningTools ?? SyscallCatalog.passGateOpeningToolNames(),
        _opensPassGatePredicate = opensPassGatePredicate;

  final Set<String> _passGateOpeningTools;
  final PassGateOpeningPredicate? _opensPassGatePredicate;

  Set<String> get passGateOpeningTools => _passGateOpeningTools;

  bool _opensPassGate(String toolName, Map<String, dynamic> toolArgs) {
    if (_passGateOpeningTools.contains(toolName)) {
      return true;
    }
    final predicate = _opensPassGatePredicate;
    if (predicate != null) {
      return predicate(toolName, toolArgs);
    }
    return false;
  }

  bool _active = false;
  bool _released = false;
  bool _mutatingToolCalled = false;
  final StringBuffer _accumulatedText = StringBuffer();
  final List<BufferedPassStreamEntry> _buffer = <BufferedPassStreamEntry>[];

  bool get isActive => _active;
  bool get isReleased => _released;
  bool get mutatingToolCalled => _mutatingToolCalled;
  int get bufferedEventCount => _buffer.length;

  /// Returns `true` when [text] (after trimming and uppercasing) is strictly
  /// `[PASS]` or `PASS` ([D-1407]).
  static bool isPassToken(String text) {
    final normalized = text.trim().toUpperCase();
    return normalized == '[PASS]' || normalized == 'PASS';
  }

  /// Returns `true` while [accumulatedText] could still end up being `[PASS]` or `PASS` ([D-1407]).
  static bool couldStillBePassPrefix(String accumulatedText) {
    final trimmedLeft = accumulatedText.trimLeft();
    if (trimmedLeft.isEmpty) {
      return true;
    }
    final trimmedRight = trimmedLeft.trimRight();
    if (trimmedRight.length > 8) {
      return false;
    }
    final upper = trimmedRight.toUpperCase();
    return '[PASS]'.startsWith(upper) || 'PASS'.startsWith(upper);
  }

  /// Initializes gate state at the start of a turn.
  void beginTurn({required bool suppressLeadingPassStream}) {
    _active = suppressLeadingPassStream;
    _released = !suppressLeadingPassStream;
    _mutatingToolCalled = false;
    _accumulatedText.clear();
    _buffer.clear();
  }

  /// Resets all gate state at turn exit.
  void reset() {
    _active = false;
    _released = false;
    _mutatingToolCalled = false;
    _accumulatedText.clear();
    _buffer.clear();
  }

  /// Processes an incoming [LlmStreamEvent], buffering or dispatching via [dispatch].
  void handleStreamEvent({
    required int turnIndex,
    required LlmStreamEvent event,
    void Function(LlmStreamEvent event)? externalSink,
    required PassStreamDispatcher dispatch,
  }) {
    if (_active && !_released) {
      if (event is LlmToolCallEvent &&
          _opensPassGate(event.toolCall.name, event.toolCall.arguments)) {
        _mutatingToolCalled = true;
        release(dispatch);
        dispatch(turnIndex, event, externalSink);
        return;
      }

      _buffer.add((
        turnIndex: turnIndex,
        event: event,
        externalSink: externalSink,
      ));

      if (event is LlmTextDelta) {
        _accumulatedText.write(event.text);
        if (!couldStillBePassPrefix(_accumulatedText.toString())) {
          release(dispatch);
        }
      }
      return;
    }

    dispatch(turnIndex, event, externalSink);
  }

  /// Records canonical tool calls selected by an assistant step; if any is a
  /// mutating board tool, immediately opens the gate and flushes buffered events.
  void noteCanonicalToolCalls(
    Iterable<String> toolNames,
    PassStreamDispatcher dispatch,
  ) {
    if (!_active) {
      return;
    }
    if (toolNames.any((name) => _opensPassGate(name, const <String, dynamic>{}))) {
      _mutatingToolCalled = true;
      release(dispatch);
    }
  }

  /// Records canonical tool calls with their full arguments so `(toolName, args)`
  /// predicates (e.g. `sys_service_call` dispatch) are evaluated accurately ([D-2211]).
  void noteCanonicalToolCallEntries(
    Iterable<({String name, Map<String, dynamic> arguments})> calls,
    PassStreamDispatcher dispatch,
  ) {
    if (!_active) {
      return;
    }
    if (calls.any((tc) => _opensPassGate(tc.name, tc.arguments))) {
      _mutatingToolCalled = true;
      release(dispatch);
    }
  }

  /// Returns `true` when the turn's final response should be suppressed as `[PASS]`.
  bool shouldSuppressFinalText(String finalText) =>
      _active && !_mutatingToolCalled && isPassToken(finalText);

  /// Discards all buffered events without emitting them (used on confirmed `[PASS]`).
  void discardBuffered() {
    _buffer.clear();
  }

  /// Opens the gate and flushes all buffered stream events in FIFO order.
  void release(PassStreamDispatcher dispatch) {
    if (_released) {
      return;
    }
    _released = true;
    if (_buffer.isEmpty) {
      return;
    }
    final buffered = List<BufferedPassStreamEntry>.of(_buffer);
    _buffer.clear();
    for (final item in buffered) {
      dispatch(item.turnIndex, item.event, item.externalSink);
    }
  }
}
