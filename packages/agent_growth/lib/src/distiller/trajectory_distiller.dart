import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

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

/// Extension adding [toDistillInput] onto core [TrajectoryAccumulator] without
/// leaking growth-specific distillation types into `agent_runtime` ([D-2506]).
extension TrajectoryAccumulatorDistillExtension on TrajectoryAccumulator {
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
