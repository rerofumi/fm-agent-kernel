import '../conference_protocol.dart';

/// Structured independent opinion captured during Delphi Stage 1 ([D-2706]).
class DelphiStage1Opinion {
  const DelphiStage1Opinion({
    required this.personaId,
    required this.displayName,
    required this.text,
  });

  final String personaId;
  final String displayName;
  final String text;
}

/// Prompt builders for `agent_conference` discussion protocols:
/// `brainstorm` (migrated from `AgentPrompts`), `delphi`, and `debate`
/// ([D-2701], [D-2705], [D-2706], [D-2707]).
abstract final class ConferencePrompts {
  /// Builds the user-turn prompt delivered to a directly addressed or initial speaker
  /// in a `brainstorm` multi-persona discussion room ([D-1407], [D-2705]).
  static String buildGroupMentionTurnPrompt({
    required String speakerPersonaId,
    required List<String> participants,
    required String recentTranscript,
    required bool addressedByMention,
    List<String> extraGroupChatActionHints = const <String>[],
  }) {
    final extraHints = extraGroupChatActionHints
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .join(' ');
    final extraSentence = extraHints.isEmpty ? '' : '$extraHints ';
    final others = participants
        .where((id) => id.toLowerCase() != speakerPersonaId.toLowerCase())
        .map((id) => '@$id')
        .join(', ');
    final buf = StringBuffer()
      ..writeln('[Group Chat Room: chat:group]')
      ..writeln('Your personaId: @$speakerPersonaId')
      ..writeln(
        others.isEmpty
            ? 'Other participants: (none)'
            : 'Other participants: $others',
      )
      ..writeln()
      ..writeln('## New messages since your last turn')
      ..writeln(
        recentTranscript.trim().isEmpty
            ? '(no new messages)'
            : recentTranscript.trim(),
      )
      ..writeln()
      ..writeln(
        addressedByMention
            ? 'You were explicitly addressed in the group discussion. Respond concisely from your specialist perspective. '
                'You may inspect `/workspace` read-only. '
                '$extraSentence'
                'To hand off directly to another teammate, mention them with `@<personaId>`.'
            : 'Respond concisely from your specialist perspective to move the group discussion forward. '
                'You may inspect `/workspace` read-only. '
                '$extraSentence'
                'To ask a specific teammate to weigh in next, mention them with `@<personaId>`.',
      );
    return buf.toString().trimRight();
  }

  /// Builds the round-robin intent-check prompt used when a `brainstorm` mention chain
  /// pauses ([D-1407], [D-2705]).
  static String buildGroupRoundRobinIntentPrompt(
    String recentTranscript, {
    String? candidatePersonaId,
    List<String> participants = const <String>[],
  }) {
    final buf = StringBuffer()
      ..writeln('[Group Chat Round-Robin Check: chat:group]');
    if (candidatePersonaId != null && candidatePersonaId.trim().isNotEmpty) {
      buf.writeln('Your personaId: @${candidatePersonaId.trim()}');
    }
    if (participants.isNotEmpty) {
      final others = candidatePersonaId == null
          ? participants
          : participants.where(
              (id) => id.toLowerCase() != candidatePersonaId.toLowerCase(),
            );
      final formatted = others.map((id) => '@$id').join(', ');
      if (formatted.isNotEmpty) {
        buf.writeln('Other participants: $formatted');
      }
    }
    buf
      ..writeln()
      ..writeln('## Recent group discussion')
      ..writeln(
        recentTranscript.trim().isEmpty
            ? '(no recent messages)'
            : recentTranscript.trim(),
      )
      ..writeln()
      ..writeln(
        '直前の議論に対し、あなたの専門役割から補足・異論・リスク指摘・共有ボード更新・タスク整理など口を挟むべき実質的貢献があればそのまま発言してください。'
        '追加すべき点がない場合は、他の語を一切付けず `[PASS]` とだけ返してください。',
      );
    return buf.toString().trimRight();
  }

  /// Builds a Delphi Stage 1 independent evaluation prompt using ONLY
  /// `preRoundTranscript` so no other panelist's current-round response leaks ([D-2706]).
  static String buildDelphiStage1Prompt({
    required String speakerPersonaId,
    required List<String> participants,
    required String preRoundTranscript,
    bool singleParticipantSolo = false,
    List<String> extraGroupChatActionHints = const <String>[],
  }) {
    final extraHints = extraGroupChatActionHints
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .join(' ');
    final extraSentence = extraHints.isEmpty ? '' : '$extraHints ';
    final others = participants
        .where((id) => id.toLowerCase() != speakerPersonaId.toLowerCase())
        .map((id) => '@$id')
        .join(', ');
    final buf = StringBuffer()
      ..writeln('[Conference Protocol: delphi — Stage 1 (Independent Evaluation)]')
      ..writeln('Your personaId: @$speakerPersonaId')
      ..writeln(
        others.isEmpty
            ? 'Other panelists: (none)'
            : 'Other panelists: $others',
      )
      ..writeln()
      ..writeln('## Topic & prior context (before this round)')
      ..writeln(
        preRoundTranscript.trim().isEmpty
            ? '(no prior messages)'
            : preRoundTranscript.trim(),
      )
      ..writeln()
      ..writeln(
        singleParticipantSolo
            ? 'You are the sole participant in this Delphi conference. '
                'Provide a balanced multi-angle specialist evaluation (options, trade-offs, risks) and conclude with your clear recommendation. '
                'You may inspect `/workspace` read-only. $extraSentence'
            : 'Provide your INDEPENDENT specialist evaluation before seeing any other panelist\'s current-round answer (anti-anchoring). '
                'State your position, key reasoning, concrete risks or trade-offs, and recommendation concisely. '
                'You may inspect `/workspace` read-only. '
                '${extraSentence}Do not defer to or wait for other panelists.',
      );
    return buf.toString().trimRight();
  }

  /// Builds the Delphi Stage 2 synthesis prompt combining `preRoundTranscript` and all
  /// collected Stage 1 independent opinions ([D-2706]).
  static String buildDelphiStage2SynthesisPrompt({
    required String synthesizerPersonaId,
    required String preRoundTranscript,
    required List<DelphiStage1Opinion> stage1Opinions,
    List<String> extraGroupChatActionHints = const <String>[],
  }) {
    final extraHints = extraGroupChatActionHints
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .join(' ');
    final extraSentence = extraHints.isEmpty ? '' : '$extraHints ';
    final buf = StringBuffer()
      ..writeln('[Conference Protocol: delphi — Stage 2 (Synthesis)]')
      ..writeln('Your personaId: @$synthesizerPersonaId')
      ..writeln('Role: Synthesizer')
      ..writeln()
      ..writeln('## Topic & prior context')
      ..writeln(
        preRoundTranscript.trim().isEmpty
            ? '(no prior messages)'
            : preRoundTranscript.trim(),
      )
      ..writeln()
      ..writeln('## Independent Stage 1 Panelist Evaluations');
    for (final opinion in stage1Opinions) {
      buf
        ..writeln('### @${opinion.personaId} (${opinion.displayName})')
        ..writeln(opinion.text.trim())
        ..writeln();
    }
    buf.writeln(
      'Synthesize all independent Stage 1 evaluations above into a structured final conclusion covering: '
      '(1) Points of consensus, (2) Key disagreements / risks / trade-offs, and (3) Recommended final decision and next steps. '
      'You may inspect `/workspace` read-only. $extraSentence',
    );
    return buf.toString().trimRight();
  }

  /// Builds a Debate turn prompt for the given [role] and [phase] ([D-2707]).
  static String buildDebateTurnPrompt({
    required String speakerPersonaId,
    required DebateRole role,
    required String phase,
    required List<String> participants,
    required String recentTranscript,
    bool isTwoParticipantSelfAdjudication = false,
    List<String> extraGroupChatActionHints = const <String>[],
  }) {
    final extraHints = extraGroupChatActionHints
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .join(' ');
    final extraSentence = extraHints.isEmpty ? '' : '$extraHints ';
    final others = participants
        .where((id) => id.toLowerCase() != speakerPersonaId.toLowerCase())
        .map((id) => '@$id')
        .join(', ');

    final roleDirective = switch (role) {
      DebateRole.soloBalanced =>
        'You are the sole participant in this Debate conference. '
            'Systematically argue BOTH the strongest case in favor (Proponent) and the strongest critique/risks against (Opponent), '
            'then deliver a balanced final adjudication and recommendation.',
      DebateRole.proponent => phase == 'rebuttal'
          ? 'You are assigned the PROPONENT (Rebuttal) role. '
              'Directly address the Opponent\'s critiques and risks, clarify mitigations, and reinforce why your proposal remains the strongest option.'
          : 'You are assigned the PROPONENT (Opening) role. '
              'Present the strongest structured case, benefits, and concrete execution path for the proposed direction from your specialist perspective.',
      DebateRole.opponent => phase == 'rebuttal'
          ? 'You are assigned the OPPONENT (Rebuttal) role. '
              'Challenge the Proponent\'s rebuttal, highlight unresolved failure modes, edge cases, or hidden costs, and propose safer alternatives if warranted.'
          : 'You are assigned the OPPONENT (Opening Critique) role. '
              'Critically stress-test the proposal, surface concrete risks, counter-evidence, trade-offs, and alternative approaches from your specialist perspective.',
      DebateRole.adjudicator => isTwoParticipantSelfAdjudication
          ? 'You are now acting as the NEUTRAL ADJUDICATOR for final synthesis. '
              'Step back from your earlier debating stance, weigh both Proponent and Opponent arguments fairly based on evidence, '
              'and deliver a clear final ruling (adopted approach, rejected arguments, risk mitigations, and conclusion).'
          : 'You are assigned the ADJUDICATOR role. '
              'Weigh the Proponent and Opponent arguments objectively, explain what is accepted or rejected and why, '
              'and deliver a clear, actionable final ruling.',
    };

    final buf = StringBuffer()
      ..writeln(
        '[Conference Protocol: debate — Role: ${role.wireValue} | Phase: $phase]',
      )
      ..writeln('Your personaId: @$speakerPersonaId')
      ..writeln(
        others.isEmpty
            ? 'Other participants: (none)'
            : 'Other participants: $others',
      )
      ..writeln()
      ..writeln('## Discussion transcript')
      ..writeln(
        recentTranscript.trim().isEmpty
            ? '(no messages yet)'
            : recentTranscript.trim(),
      )
      ..writeln()
      ..writeln('$roleDirective You may inspect `/workspace` read-only. $extraSentence');
    return buf.toString().trimRight();
  }
}
