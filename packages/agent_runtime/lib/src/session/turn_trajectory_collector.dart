import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import '../skill_usage_tracker_hook.dart';

/// A single friction event observed during task execution ([D-809], [D-2506]).
class TrajectoryFrictionEvent {
  const TrajectoryFrictionEvent({
    required this.kind,
    required this.syscallName,
    this.errorCode,
    this.errorReason,
    this.argsSummary,
    required this.detail,
  });

  factory TrajectoryFrictionEvent.fromJson(Map<String, dynamic> json) {
    return TrajectoryFrictionEvent(
      kind: (json['kind'] as String?) ?? 'syscall_error',
      syscallName: (json['syscallName'] as String?) ?? '',
      errorCode: json['errorCode'] as String?,
      errorReason: json['errorReason'] as String?,
      argsSummary: json['argsSummary'] as String?,
      detail: (json['detail'] as String?) ?? '',
    );
  }

  /// One of `'syscall_error'`, `'exec_nonzero'`, `'denied_by_user'`, `'supervisor_retry'`.
  final String kind;
  final String syscallName;
  final String? errorCode;
  final String? errorReason;
  final String? argsSummary;
  final String detail;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind,
        'syscallName': syscallName,
        if (errorCode != null) 'errorCode': errorCode,
        if (errorReason != null) 'errorReason': errorReason,
        if (argsSummary != null) 'argsSummary': argsSummary,
        'detail': detail,
      };

  String formatCompact() {
    final buf = StringBuffer('[$kind] $syscallName');
    if (errorCode != null || errorReason != null) {
      buf.write(
        ' (${errorCode ?? ''}${errorCode != null && errorReason != null ? ':' : ''}${errorReason ?? ''})',
      );
    }
    if (argsSummary != null && argsSummary!.isNotEmpty) {
      buf.write(' args={$argsSummary}');
    }
    if (detail.isNotEmpty) {
      buf.write(' -> $detail');
    }
    return buf.toString();
  }
}

/// Unified mutable accumulator for multi-turn task trajectories shared across
/// core session management and Ring 1 services ([D-1313], [D-2506]).
///
/// Deduplicates [ActivatedSkillRecord]s case-insensitively by skill name and
/// [editedFiles], appends [TrajectoryFrictionEvent]s in order, and tracks the
/// latest non-empty [jjDiffStat] and [finalResponseSummary].
class TrajectoryAccumulator {
  TrajectoryAccumulator({
    this.initialUserPrompt = '',
    this.outcome = 'succeeded',
    this.firstTurnIndex = 0,
    int? lastTurnIndex,
  }) : lastTurnIndex = lastTurnIndex ?? firstTurnIndex;

  String initialUserPrompt;
  int firstTurnIndex;
  int lastTurnIndex;
  String finalResponseSummary = '';
  String outcome;
  String jjDiffStat = '';

  final List<ActivatedSkillRecord> _activatedSkills = <ActivatedSkillRecord>[];
  final Set<String> _seenSkillNamesLower = <String>{};
  final List<TrajectoryFrictionEvent> _frictionEvents =
      <TrajectoryFrictionEvent>[];
  final List<String> _editedFiles = <String>[];
  final Set<String> _seenEditedFiles = <String>{};

  /// Case-insensitively deduplicated activated skills in first-seen order.
  List<ActivatedSkillRecord> get activatedSkills =>
      List<ActivatedSkillRecord>.unmodifiable(_activatedSkills);

  /// Friction events accumulated across turns in arrival order.
  List<TrajectoryFrictionEvent> get frictionEvents =>
      List<TrajectoryFrictionEvent>.unmodifiable(_frictionEvents);

  /// Deduplicated edited file paths in first-seen order.
  List<String> get editedFiles => List<String>.unmodifiable(_editedFiles);

  /// Whether any skills, friction events, or edited files have been recorded.
  bool get hasActivity =>
      _activatedSkills.isNotEmpty ||
      _frictionEvents.isNotEmpty ||
      _editedFiles.isNotEmpty;

  /// Absorbs a single completed turn's telemetry into this accumulator.
  void addTurn({
    int? turnIndex,
    String? userPrompt,
    String? finalResponse,
    String? outcome,
    Iterable<ActivatedSkillRecord> activatedSkills =
        const <ActivatedSkillRecord>[],
    Iterable<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    Iterable<String> editedFiles = const <String>[],
    String? jjDiffStat,
    bool overwriteFinalResponseIfEmpty = false,
  }) {
    if (turnIndex != null) {
      if (firstTurnIndex == 0 && lastTurnIndex == 0) {
        firstTurnIndex = turnIndex;
      }
      lastTurnIndex = turnIndex;
    }
    if (userPrompt != null &&
        userPrompt.trim().isNotEmpty &&
        initialUserPrompt.isEmpty) {
      initialUserPrompt = userPrompt;
    }
    if (finalResponse != null &&
        (overwriteFinalResponseIfEmpty || finalResponse.trim().isNotEmpty)) {
      finalResponseSummary = finalResponse;
    }
    if (outcome != null && outcome.trim().isNotEmpty) {
      this.outcome = outcome;
    }
    addActivatedSkills(activatedSkills);
    addFrictionEvents(frictionEvents);
    addEditedFiles(editedFiles);
    updateDiffStat(jjDiffStat);
  }

  /// Adds [skills] with case-insensitive name deduplication.
  void addActivatedSkills(Iterable<ActivatedSkillRecord> skills) {
    for (final skill in skills) {
      final key = skill.name.trim().toLowerCase();
      if (key.isNotEmpty && _seenSkillNamesLower.add(key)) {
        _activatedSkills.add(skill);
      }
    }
  }

  /// Appends [events] in order.
  void addFrictionEvents(Iterable<TrajectoryFrictionEvent> events) {
    _frictionEvents.addAll(events);
  }

  /// Adds [files] with exact trimmed-path deduplication.
  void addEditedFiles(Iterable<String> files) {
    for (final file in files) {
      final clean = file.trim();
      if (clean.isNotEmpty && _seenEditedFiles.add(clean)) {
        _editedFiles.add(clean);
      }
    }
  }

  /// Updates [jjDiffStat] when [diffStat] is non-empty.
  void updateDiffStat(String? diffStat) {
    if (diffStat != null && diffStat.trim().isNotEmpty) {
      jjDiffStat = diffStat;
    }
  }
}

/// Lightweight per-turn telemetry snapshot collected by [TrajectoryCollectorHook].
class TurnSyscallActivity {
  const TurnSyscallActivity({
    required this.mutatingOrExecCount,
    required this.frictionEvents,
    required this.editedFiles,
  });

  final int mutatingOrExecCount;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
}

/// Stage 6 [SyscallHook] collecting friction events, edited paths, and mutating syscall counts
/// for downstream EventBus consumers ([D-808], [D-809], [D-2506]).
class TrajectoryCollectorHook extends BaseSyscallHook {
  /// Syscalls that mark a turn as substantive (non-chitchat) ([D-808] §1.3).
  static const Set<String> substantiveSyscalls = <String>{
    'sys_write_file',
    'sys_edit_block',
    'sys_exec',
    'sys_spawn',
    'sys_tx_squash',
    'sys_jj_merge',
    'sys_jj_integrate',
  };

  int _turnMutatingOrExecCount = 0;
  final List<TrajectoryFrictionEvent> _turnFrictionEvents =
      <TrajectoryFrictionEvent>[];
  final List<String> _turnEditedFiles = <String>[];
  final Set<String> _turnEditedFileSet = <String>{};

  @override
  String get name => 'trajectory_collector';

  /// Returns and resets the activity collected during the current turn.
  TurnSyscallActivity consumeTurnActivity() {
    final activity = TurnSyscallActivity(
      mutatingOrExecCount: _turnMutatingOrExecCount,
      frictionEvents: List<TrajectoryFrictionEvent>.unmodifiable(
        _turnFrictionEvents,
      ),
      editedFiles: List<String>.unmodifiable(_turnEditedFiles),
    );
    _turnMutatingOrExecCount = 0;
    _turnFrictionEvents.clear();
    _turnEditedFiles.clear();
    _turnEditedFileSet.clear();
    return activity;
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    final syscall = context.syscallName;
    if (substantiveSyscalls.contains(syscall)) {
      _turnMutatingOrExecCount += 1;
    }

    if ((syscall == 'sys_write_file' || syscall == 'sys_edit_block') &&
        result.ok) {
      final path = context.args['path'];
      if (path is String &&
          path.trim().isNotEmpty &&
          _turnEditedFileSet.add(path.trim())) {
        _turnEditedFiles.add(path.trim());
      }
    }

    if (!result.ok && result.error != null) {
      final err = result.error!;
      final isDeniedByUser = err.reason == 'USER_DENIED' ||
          err.reason == 'APPROVAL_DENIED' ||
          err.reason.toUpperCase().contains('DENIED_BY_USER');
      _turnFrictionEvents.add(
        TrajectoryFrictionEvent(
          kind: isDeniedByUser ? 'denied_by_user' : 'syscall_error',
          syscallName: syscall,
          errorCode: err.code.codeName,
          errorReason: err.reason,
          argsSummary: _summarizeArgs(context.args),
          detail: err.message,
        ),
      );
      return;
    }

    final value = result.value;
    if (value == null) {
      return;
    }

    if (syscall == 'sys_exec') {
      final exitCode = (value['exitCode'] as num?)?.toInt();
      if (exitCode != null && exitCode != 0) {
        final stderrText = (value['stderr'] as String?) ?? '';
        final stdoutText = (value['output'] as String?) ?? '';
        final excerpt = stderrText.trim().isNotEmpty
            ? _tail(stderrText.trim(), 300)
            : _tail(stdoutText.trim(), 300);
        _turnFrictionEvents.add(
          TrajectoryFrictionEvent(
            kind: 'exec_nonzero',
            syscallName: syscall,
            errorCode: 'EXIT_$exitCode',
            argsSummary: _summarizeArgs(context.args),
            detail: 'exitCode=$exitCode ${excerpt.isEmpty ? '' : excerpt}'.trim(),
          ),
        );
      }
      return;
    }

    if (syscall == 'sys_wait') {
      final children = value['children'];
      if (children is List) {
        for (final child in children.whereType<Map<dynamic, dynamic>>()) {
          final attempts = child['attempts'];
          if (attempts is List && attempts.length > 1) {
            for (final attempt in attempts.whereType<Map<dynamic, dynamic>>()) {
              final ok = attempt['ok'] == true;
              if (!ok) {
                final reason =
                    (attempt['errorReason'] ?? attempt['summary'] ?? 'retry')
                        .toString();
                _turnFrictionEvents.add(
                  TrajectoryFrictionEvent(
                    kind: 'supervisor_retry',
                    syscallName: 'sys_wait',
                    errorReason: 'CHILD_RETRY',
                    detail: 'pid=${child['pid']} attempt failed: $reason',
                  ),
                );
              }
            }
          }
        }
      }
    }
  }

  static String _summarizeArgs(Map<String, dynamic> args) {
    if (args.isEmpty) {
      return '';
    }
    final parts = <String>[];
    for (final entry in args.entries) {
      if (parts.length >= 4) {
        break;
      }
      final v = entry.value;
      final rendered = v is String ? v : jsonEncode(v);
      final clipped =
          rendered.length > 48 ? '${rendered.substring(0, 45)}...' : rendered;
      parts.add('${entry.key}=$clipped');
    }
    return parts.join(', ');
  }

  static String _tail(String text, int maxChars) {
    if (text.length <= maxChars) {
      return text;
    }
    return '...${text.substring(text.length - maxChars + 3)}';
  }
}
