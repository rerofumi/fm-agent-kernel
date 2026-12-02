import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'skill_usage_tracker_hook.dart';

/// Distilled record of a skill activated during the task turns ([D-809]).
class DistilledActivatedSkill {
  const DistilledActivatedSkill({
    required this.name,
    required this.version,
    required this.sha256,
    required this.maturity,
  });

  factory DistilledActivatedSkill.fromJson(Map<String, dynamic> json) {
    return DistilledActivatedSkill(
      name: (json['name'] as String?) ?? '',
      version: (json['version'] as num?)?.toInt() ?? 1,
      sha256: (json['sha256'] as String?) ?? '',
      maturity: (json['maturity'] as String?) ?? 'verified',
    );
  }

  factory DistilledActivatedSkill.fromRecord(ActivatedSkillRecord record) {
    return DistilledActivatedSkill(
      name: record.name,
      version: record.version,
      sha256: record.sha256,
      maturity: record.maturity.wireValue,
    );
  }

  final String name;
  final int version;
  final String sha256;
  final String maturity;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'version': version,
        'sha256': sha256,
        'maturity': maturity,
      };
}

/// A single friction event observed during task execution ([D-809]).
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

/// Deterministically distilled, secret-redacted task trajectory bounded to <= 3,200 tokens ([D-809]).
class DistilledTrajectory {
  DistilledTrajectory({
    required this.initialUserPrompt,
    required this.finalResponseSummary,
    required this.outcome,
    List<DistilledActivatedSkill> activatedSkills =
        const <DistilledActivatedSkill>[],
    List<String> suspectTentativeSkills = const <String>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    this.jjDiffStat = '',
    this.estimatedTokens = 0,
  })  : activatedSkills = List<DistilledActivatedSkill>.unmodifiable(
          activatedSkills,
        ),
        suspectTentativeSkills = List<String>.unmodifiable(
          suspectTentativeSkills,
        ),
        frictionEvents = List<TrajectoryFrictionEvent>.unmodifiable(
          frictionEvents,
        ),
        editedFiles = List<String>.unmodifiable(editedFiles);

  factory DistilledTrajectory.fromJson(Map<String, dynamic> json) {
    final rawSkills = json['activatedSkills'];
    final skills = rawSkills is List
        ? rawSkills
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (m) => DistilledActivatedSkill.fromJson(
                m.map<String, dynamic>(
                  (Object? k, Object? v) =>
                      MapEntry<String, dynamic>(k.toString(), v),
                ),
              ),
            )
            .toList(growable: false)
        : const <DistilledActivatedSkill>[];

    final rawSuspect = json['suspectTentativeSkills'];
    final suspects = rawSuspect is List
        ? rawSuspect.whereType<String>().toList(growable: false)
        : const <String>[];

    final rawFriction = json['frictionEvents'];
    final frictions = rawFriction is List
        ? rawFriction
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (m) => TrajectoryFrictionEvent.fromJson(
                m.map<String, dynamic>(
                  (Object? k, Object? v) =>
                      MapEntry<String, dynamic>(k.toString(), v),
                ),
              ),
            )
            .toList(growable: false)
        : const <TrajectoryFrictionEvent>[];

    final rawEdited = json['editedFiles'];
    final edited = rawEdited is List
        ? rawEdited.whereType<String>().toList(growable: false)
        : const <String>[];

    return DistilledTrajectory(
      initialUserPrompt: (json['initialUserPrompt'] as String?) ?? '',
      finalResponseSummary: (json['finalResponseSummary'] as String?) ?? '',
      outcome: (json['outcome'] as String?) ?? 'succeeded',
      activatedSkills: skills,
      suspectTentativeSkills: suspects,
      frictionEvents: frictions,
      editedFiles: edited,
      jjDiffStat: (json['jjDiffStat'] as String?) ?? '',
      estimatedTokens: (json['estimatedTokens'] as num?)?.toInt() ?? 0,
    );
  }

  final String initialUserPrompt;
  final String finalResponseSummary;

  /// `'succeeded' | 'rolled_back' | 'failed'`
  final String outcome;
  final List<DistilledActivatedSkill> activatedSkills;
  final List<String> suspectTentativeSkills;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
  final String jjDiffStat;
  final int estimatedTokens;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'initialUserPrompt': initialUserPrompt,
        'finalResponseSummary': finalResponseSummary,
        'outcome': outcome,
        'activatedSkills':
            activatedSkills.map((s) => s.toJson()).toList(growable: false),
        'suspectTentativeSkills': suspectTentativeSkills,
        'frictionEvents':
            frictionEvents.map((e) => e.toJson()).toList(growable: false),
        'editedFiles': editedFiles,
        'jjDiffStat': jjDiffStat,
        'estimatedTokens': estimatedTokens,
      };

  /// Renders the trajectory into a structured prompt for `RetrospectiveRunner` ([D-809], `REQ-08.3`).
  ///
  /// When [suspectTentativeSkills] is non-empty, renders `[Suspect Tentative Skill: <name>]`
  /// prominently at the top of the prompt.
  String renderPromptMarkdown() {
    final buf = StringBuffer();

    if (suspectTentativeSkills.isNotEmpty) {
      for (final name in suspectTentativeSkills) {
        buf.writeln('[Suspect Tentative Skill: $name]');
      }
      buf.writeln(
        'WARNING: The tentative skill(s) listed above were activated during a turn '
        'that suffered a rollback or rework. Inspect them and patch or record a corrective lesson.',
      );
      buf.writeln();
    }

    buf.writeln('## Task Trajectory Summary');
    buf.writeln('- Outcome: $outcome');
    if (initialUserPrompt.isNotEmpty) {
      buf.writeln('- Initial Goal: $initialUserPrompt');
    }
    if (finalResponseSummary.isNotEmpty) {
      buf.writeln('- Final Summary: $finalResponseSummary');
    }
    buf.writeln();

    if (activatedSkills.isNotEmpty) {
      buf.writeln('## Activated Skills');
      for (final s in activatedSkills) {
        buf.writeln(
          '- ${s.name} (v${s.version}, maturity=${s.maturity}, sha256=${s.sha256})',
        );
      }
      buf.writeln();
    }

    if (frictionEvents.isNotEmpty) {
      buf.writeln('## Friction Events (${frictionEvents.length})');
      for (var i = 0; i < frictionEvents.length; i++) {
        buf.writeln('${i + 1}. ${frictionEvents[i].formatCompact()}');
      }
      buf.writeln();
    }

    if (editedFiles.isNotEmpty) {
      buf.writeln('## Edited Files');
      for (final path in editedFiles) {
        buf.writeln('- $path');
      }
      buf.writeln();
    }

    if (jjDiffStat.isNotEmpty) {
      buf.writeln('## Diff Stat');
      buf.writeln('```');
      buf.writeln(jjDiffStat);
      buf.writeln('```');
    }

    return buf.toString().trimRight();
  }
}

/// Input bundle passed to [TrajectoryDistiller.distill] ([D-809]).
class TrajectoryDistillInput {
  const TrajectoryDistillInput({
    required this.initialUserPrompt,
    required this.finalResponseSummary,
    required this.outcome,
    this.activatedSkills = const <ActivatedSkillRecord>[],
    this.suspectTentativeSkills = const <String>[],
    this.frictionEvents = const <TrajectoryFrictionEvent>[],
    this.editedFiles = const <String>[],
    this.jjDiffStat = '',
  });

  final String initialUserPrompt;
  final String finalResponseSummary;
  final String outcome;
  final List<ActivatedSkillRecord> activatedSkills;
  final List<String> suspectTentativeSkills;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
  final String jjDiffStat;
}

/// Deterministic, non-LLM trajectory distiller enforcing token caps and secret redaction ([D-809]).
class TrajectoryDistiller {
  const TrajectoryDistiller({
    this.maxDistilledTokens = defaultMaxDistilledTokens,
    this.maxPromptChars = defaultMaxPromptChars,
    this.maxSummaryChars = defaultMaxSummaryChars,
    this.maxFrictionEvents = defaultMaxFrictionEvents,
    this.maxFrictionChars = defaultMaxFrictionChars,
    this.maxJjDiffStatChars = defaultMaxJjDiffStatChars,
  });

  static const int defaultMaxDistilledTokens = 3200;
  static const int defaultMaxPromptChars = 600;
  static const int defaultMaxSummaryChars = 600;
  static const int defaultMaxFrictionEvents = 16;
  static const int defaultMaxFrictionChars = 400;
  static const int defaultMaxJjDiffStatChars = 1200;

  final int maxDistilledTokens;
  final int maxPromptChars;
  final int maxSummaryChars;
  final int maxFrictionEvents;
  final int maxFrictionChars;
  final int maxJjDiffStatChars;

  /// Distills [input] deterministically (zero LLM calls) and applies [redactor] to all strings.
  DistilledTrajectory distill(
    TrajectoryDistillInput input, {
    SecretRedactor? redactor,
  }) {
    final effectiveRedactor = redactor ?? SecretRedactor();

    String redactAndClip(String raw, int maxChars) {
      final redacted = effectiveRedactor.redactString(raw).trim();
      if (redacted.length <= maxChars) {
        return redacted;
      }
      if (maxChars <= 16) {
        return redacted.substring(0, maxChars);
      }
      return '${redacted.substring(0, maxChars - 14)}...[truncated]';
    }

    var prompt = redactAndClip(input.initialUserPrompt, maxPromptChars);
    var summary = redactAndClip(input.finalResponseSummary, maxSummaryChars);
    final outcome = _normalizeOutcome(input.outcome);

    final seenSkills = <String>{};
    final skills = <DistilledActivatedSkill>[];
    for (final rec in input.activatedSkills) {
      final cleanName = effectiveRedactor.redactString(rec.name).trim();
      if (cleanName.isEmpty || !seenSkills.add(cleanName.toLowerCase())) {
        continue;
      }
      skills.add(
        DistilledActivatedSkill(
          name: cleanName,
          version: rec.version,
          sha256: effectiveRedactor.redactString(rec.sha256).trim(),
          maturity: rec.maturity.wireValue,
        ),
      );
    }

    final seenSuspects = <String>{};
    final suspects = <String>[];
    for (final name in input.suspectTentativeSkills) {
      final clean = effectiveRedactor.redactString(name).trim();
      if (clean.isNotEmpty && seenSuspects.add(clean.toLowerCase())) {
        suspects.add(clean);
      }
    }

    final frictions = <TrajectoryFrictionEvent>[];
    for (final event in input.frictionEvents) {
      if (frictions.length >= maxFrictionEvents) {
        break;
      }
      final cleanDetail = redactAndClip(event.detail, maxFrictionChars);
      final cleanArgs = event.argsSummary == null
          ? null
          : redactAndClip(event.argsSummary!, 160);
      frictions.add(
        TrajectoryFrictionEvent(
          kind: effectiveRedactor.redactString(event.kind).trim(),
          syscallName: effectiveRedactor.redactString(event.syscallName).trim(),
          errorCode: event.errorCode == null
              ? null
              : effectiveRedactor.redactString(event.errorCode!).trim(),
          errorReason: event.errorReason == null
              ? null
              : effectiveRedactor.redactString(event.errorReason!).trim(),
          argsSummary: cleanArgs,
          detail: cleanDetail,
        ),
      );
    }

    final seenFiles = <String>{};
    final editedFiles = <String>[];
    for (final path in input.editedFiles) {
      final clean = effectiveRedactor.redactString(path).trim();
      if (clean.isNotEmpty && seenFiles.add(clean)) {
        editedFiles.add(clean);
      }
    }

    var diffStat = redactAndClip(input.jjDiffStat, maxJjDiffStatChars);

    // Enforce maxDistilledTokens strictly by progressively trimming optional sections if needed.
    DistilledTrajectory buildCandidate(
      String pText,
      String sText,
      List<TrajectoryFrictionEvent> fList,
      String dText,
    ) {
      final preliminary = DistilledTrajectory(
        initialUserPrompt: pText,
        finalResponseSummary: sText,
        outcome: outcome,
        activatedSkills: skills,
        suspectTentativeSkills: suspects,
        frictionEvents: fList,
        editedFiles: editedFiles,
        jjDiffStat: dText,
      );
      final tokens = const TokenEstimator().estimateTextTokens(
        preliminary.renderPromptMarkdown(),
      );
      return DistilledTrajectory(
        initialUserPrompt: pText,
        finalResponseSummary: sText,
        outcome: outcome,
        activatedSkills: skills,
        suspectTentativeSkills: suspects,
        frictionEvents: fList,
        editedFiles: editedFiles,
        jjDiffStat: dText,
        estimatedTokens: tokens,
      );
    }

    var candidate = buildCandidate(prompt, summary, frictions, diffStat);
    if (candidate.estimatedTokens > maxDistilledTokens && diffStat.isNotEmpty) {
      diffStat = redactAndClip(diffStat, 400);
      candidate = buildCandidate(prompt, summary, frictions, diffStat);
    }
    if (candidate.estimatedTokens > maxDistilledTokens && diffStat.isNotEmpty) {
      diffStat = '';
      candidate = buildCandidate(prompt, summary, frictions, diffStat);
    }
    while (candidate.estimatedTokens > maxDistilledTokens &&
        frictions.isNotEmpty) {
      frictions.removeLast();
      candidate = buildCandidate(prompt, summary, frictions, diffStat);
    }
    if (candidate.estimatedTokens > maxDistilledTokens) {
      prompt = redactAndClip(prompt, 240);
      summary = redactAndClip(summary, 240);
      candidate = buildCandidate(prompt, summary, frictions, diffStat);
    }

    return candidate;
  }

  static String _normalizeOutcome(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'rolled_back' => 'rolled_back',
      'failed' => 'failed',
      _ => 'succeeded',
    };
  }
}

/// Unified mutable accumulator for multi-turn task trajectories shared by
/// `BackgroundJobScheduler`, `BoardLearningHooks` / `BoardCoordinator`, and
/// `ActorSessionManager` ([D-1313]).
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

  /// Builds a [TrajectoryDistillInput] from the accumulated trajectory state.
  TrajectoryDistillInput toDistillInput({
    String? initialUserPromptOverride,
    String? finalResponseSummaryOverride,
    String? outcomeOverride,
    List<String> suspectTentativeSkills = const <String>[],
    List<TrajectoryFrictionEvent>? frictionEventsOverride,
  }) {
    return TrajectoryDistillInput(
      initialUserPrompt: initialUserPromptOverride ?? initialUserPrompt,
      finalResponseSummary:
          finalResponseSummaryOverride ?? finalResponseSummary,
      outcome: outcomeOverride ?? outcome,
      activatedSkills: activatedSkills,
      suspectTentativeSkills: suspectTentativeSkills,
      frictionEvents: frictionEventsOverride ?? frictionEvents,
      editedFiles: editedFiles,
      jjDiffStat: jjDiffStat,
    );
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
/// for [TrajectoryDistiller] and chitchat-vs-task classification ([D-808], [D-809]).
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
      final isDeniedByUser =
          err.reason == 'USER_DENIED' ||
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
            for (final attempt
                in attempts.whereType<Map<dynamic, dynamic>>()) {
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
