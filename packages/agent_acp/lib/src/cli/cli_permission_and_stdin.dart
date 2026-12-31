import 'dart:async';
import 'dart:convert';

import 'cli_session_renderer.dart';

/// Parsed permission policy supporting interactive prompts, fixed decisions,
/// ordered sequences (`reject_once,allow_once`), and per-operation rules
/// (`squash=reject_once,exec=allow_once`) ([D-021], [D-1324]).
class CliPermissionPolicy {
  CliPermissionPolicy._({
    required this.rawSpec,
    this.isInteractive = false,
    this.isDecision = false,
    List<String> sequence = const <String>[],
    Map<String, String> rules = const <String, String>{},
  })  : _sequence = List<String>.from(sequence),
        _rules = Map<String, String>.from(rules);

  final String rawSpec;
  final bool isInteractive;
  final bool isDecision;
  final List<String> _sequence;
  final Map<String, String> _rules;
  int _seqCursor = 0;

  /// Parses `--permission-policy` value (`interactive`, `decision`, `allow_once`, `reject_once`, etc.).
  static CliPermissionPolicy parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.toLowerCase() == 'interactive' ||
        trimmed.toLowerCase() == 'prompt') {
      return CliPermissionPolicy._(rawSpec: 'interactive', isInteractive: true);
    }
    if (trimmed.toLowerCase() == 'decision') {
      return CliPermissionPolicy._(
        rawSpec: 'decision',
        isInteractive: true,
        isDecision: true,
      );
    }

    final parts = trimmed
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) {
      throw FormatException('Empty permission policy "$raw".');
    }

    if (parts.any((part) => part.contains('='))) {
      final rules = <String, String>{};
      for (final part in parts) {
        final eq = part.indexOf('=');
        if (eq <= 0 || eq == part.length - 1) {
          throw FormatException(
            'Invalid rule "$part" in permission policy "$raw". Expected key=decision.',
          );
        }
        final key = part.substring(0, eq).trim().toLowerCase();
        final decision = _normalizeOption(part.substring(eq + 1));
        rules[key] = decision;
      }
      return CliPermissionPolicy._(rawSpec: trimmed, rules: rules);
    }

    final seq = parts.map(_normalizeOption).toList(growable: false);
    return CliPermissionPolicy._(rawSpec: trimmed, sequence: seq);
  }

  /// Resolves a deterministic decision when [isInteractive] is `false`.
  String resolveAutomatic({
    required String title,
    required String kind,
    required String contentText,
  }) {
    if (_rules.isNotEmpty) {
      final hay =
          '${title.toLowerCase()} ${kind.toLowerCase()} ${contentText.toLowerCase()}';
      for (final entry in _rules.entries) {
        if (entry.key == 'default' || entry.key == '*') {
          continue;
        }
        if (hay.contains(entry.key)) {
          return entry.value;
        }
      }
      return _rules['default'] ?? _rules['*'] ?? 'reject_once';
    }

    if (_sequence.isEmpty) {
      return 'reject_once';
    }
    final idx =
        _seqCursor < _sequence.length ? _seqCursor : _sequence.length - 1;
    _seqCursor += 1;
    return _sequence[idx];
  }

  static String _normalizeOption(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'allow' || 'allow_once' || 'y' || 'yes' => 'allow_once',
      'allow_always' || 'always' || 'a' => 'allow_always',
      'deny' || 'reject' || 'reject_once' || 'n' || 'no' => 'reject_once',
      _ => throw FormatException(
          'Unknown permission decision "$raw". Expected interactive|decision|allow_once|allow_always|reject_once.',
        ),
    };
  }
}

/// Interactive `session/request_permission` prompt and cancellation handler ([D-709], [D-1324]).
class CliPermissionHandler {
  CliPermissionHandler({
    required this.out,
    required this.policy,
    required this.renderer,
    this.stdinRouter,
  });

  final StringSink out;
  CliPermissionPolicy policy;
  final CliSessionRenderer renderer;
  final StdinLineRouter? stdinRouter;

  String? _pendingPermissionRequestId;
  String? _pendingPermissionToolCallId;

  /// Clears any active interactive permission wait and its correlation IDs ([D-709]).
  void clearPendingPermissionWait() {
    _pendingPermissionRequestId = null;
    _pendingPermissionToolCallId = null;
    stdinRouter?.cancelPermissionWait();
  }

  /// Handles daemon `_fm_agent_os/permission_cancelled` only when the ID matches
  /// the currently pending interactive approval request ([D-709], RV-001).
  void handlePermissionCancelled(Map<String, dynamic> params) {
    final reqId = params['requestId'] as String?;
    final tcId = params['toolCallId'] as String?;
    final matchesReq = reqId != null &&
        reqId.isNotEmpty &&
        reqId == _pendingPermissionRequestId;
    final matchesTc = tcId != null &&
        tcId.isNotEmpty &&
        tcId == _pendingPermissionToolCallId;
    if (!matchesReq && !matchesTc) {
      return;
    }
    _pendingPermissionRequestId = null;
    _pendingPermissionToolCallId = null;
    stdinRouter?.cancelPermissionWait();
    out.writeln('');
    out.writeln('[Approval cancelled]');
  }

  /// Handles `session/request_permission` via automatic [policy] or interactive stdin prompt.
  Future<Map<String, dynamic>> handlePermissionRequest(
    Map<String, dynamic> params,
  ) async {
    renderer.finishTurnDisplay();
    final toolCall = cliAsStringMap(params['toolCall']);
    final title = (toolCall['title'] as String?) ?? 'Approve action';
    final kind = (toolCall['kind'] as String?) ?? 'other';
    final content = toolCall['content'];
    final approvalMeta = cliAsStringMap(
      cliAsStringMap(params['_meta'])['fm_agent_os/approval'],
    );
    final pid = (approvalMeta['pid'] as num?)?.toInt();
    final requestId = approvalMeta['requestId'] as String?;
    final toolCallId = toolCall['toolCallId'] as String?;

    out.writeln('');
    out.writeln('=== [RING 2 APPROVAL REQUIRED] ===');
    out.writeln('Title : $title');
    out.writeln('Kind  : $kind');
    final buffer = StringBuffer();
    renderer.renderContentList(content, captureTo: buffer);

    final String chosenOptionId;
    if (!policy.isInteractive) {
      chosenOptionId = policy.resolveAutomatic(
        title: title,
        kind: kind,
        contentText: buffer.toString(),
      );
      out.writeln(
        '[Policy:${policy.rawSpec}] -> $chosenOptionId',
      );
    } else {
      if (pid != null && pid != 1) {
        out.write('Allow? [y] once / [a] process (pid=$pid) / [n] deny: ');
      } else {
        out.write('Allow? [y] once / [a] session / [n] deny: ');
      }
      _pendingPermissionRequestId = requestId;
      _pendingPermissionToolCallId = toolCallId;
      final String? answer;
      try {
        answer = await stdinRouter!.readPermissionAnswer();
      } finally {
        if (_pendingPermissionRequestId == requestId &&
            _pendingPermissionToolCallId == toolCallId) {
          _pendingPermissionRequestId = null;
          _pendingPermissionToolCallId = null;
        }
      }
      if (answer == null) {
        return <String, dynamic>{
          'outcome': <String, dynamic>{'outcome': 'cancelled'},
        };
      }
      final norm = answer.trim().toLowerCase();
      chosenOptionId = switch (norm) {
        'y' || 'yes' => 'allow_once',
        'a' || 'always' => 'allow_always',
        _ => 'reject_once',
      };
    }

    return <String, dynamic>{
      'outcome': <String, dynamic>{
        'outcome': 'selected',
        'optionId': chosenOptionId,
      },
    };
  }
}

/// Routes stdin lines between REPL prompts, interactive permission answers,
/// and mid-turn control commands (`/cancel`, `/ps`, `/pause`, etc.) ([D-1324]).
class StdinLineRouter {
  StdinLineRouter(Stream<List<int>> stream) {
    _sub = stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onDone: _onDone,
          onError: (_) => _onDone(),
        );
  }

  late final StreamSubscription<String> _sub;
  final List<String> _replBuffer = <String>[];
  Completer<String?>? _permissionWaiter;
  Completer<String?>? _replWaiter;
  bool Function(String line)? _midTurnCommandHandler;
  bool _closed = false;

  void setMidTurnCommandHandler(bool Function(String line)? handler) {
    _midTurnCommandHandler = handler;
  }

  void _onLine(String line) {
    if (_permissionWaiter != null && !_permissionWaiter!.isCompleted) {
      final trimmed = line.trim();
      if (_midTurnCommandHandler != null && _midTurnCommandHandler!(line)) {
        if (trimmed == '/cancel') {
          cancelPermissionWait();
        }
        return;
      }
      final w = _permissionWaiter!;
      _permissionWaiter = null;
      w.complete(line);
      return;
    }
    if (_midTurnCommandHandler != null && _midTurnCommandHandler!(line)) {
      return;
    }
    if (_replWaiter != null && !_replWaiter!.isCompleted) {
      final w = _replWaiter!;
      _replWaiter = null;
      w.complete(line);
      return;
    }
    _replBuffer.add(line);
  }

  void cancelPermissionWait() {
    final w = _permissionWaiter;
    _permissionWaiter = null;
    if (w != null && !w.isCompleted) {
      w.complete(null);
    }
  }

  void _onDone() {
    _closed = true;
    if (_permissionWaiter != null && !_permissionWaiter!.isCompleted) {
      _permissionWaiter!.complete(null);
      _permissionWaiter = null;
    }
    if (_replWaiter != null && !_replWaiter!.isCompleted) {
      _replWaiter!.complete(null);
      _replWaiter = null;
    }
  }

  Future<String?> readReplLine() {
    if (_replBuffer.isNotEmpty) {
      return Future<String?>.value(_replBuffer.removeAt(0));
    }
    if (_closed) {
      return Future<String?>.value(null);
    }
    final completer = Completer<String?>();
    _replWaiter = completer;
    return completer.future;
  }

  Future<String?> readPermissionAnswer() {
    if (_permissionWaiter != null && !_permissionWaiter!.isCompleted) {
      final prev = _permissionWaiter!;
      _permissionWaiter = null;
      prev.complete(null);
    }
    if (_closed) {
      return Future<String?>.value(null);
    }
    final completer = Completer<String?>();
    _permissionWaiter = completer;
    return completer.future;
  }

  Future<void> close() async {
    _onDone();
    await _sub.cancel();
  }
}
