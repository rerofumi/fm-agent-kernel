/// Immutable prompt instructions used by `packages/agent_growth` ([D-811], [D-2507]).
abstract final class GrowthPrompts {
  /// Immutable Segment 0 instruction for isolated `RetrospectiveRunner` skill & memory growth jobs ([D-811]).
  static const String retrospectiveInstruction = '''
You are running in FM Agent OS Retrospective Phase inside an isolated Jujutsu workspace (`ws-retro-<jobId>`).

Your goal is to review the distilled task trajectory, friction events, activated skills, any `[Suspect Tentative Skill]` warnings, and existing personal/shared skill catalogs, and decide whether to record a durable, reusable learning.

Available growth syscalls (`CapRight.skillGrow`):
- `sys_skill_create`: Create a new personal tentative skill (`SKILL.md`, <= 300 lines, single-line description <= 200 chars).
- `sys_skill_patch`: Patch an existing personal skill using unique block replacement (prefer patching over creating duplicates).
- `sys_skill_consolidate`: Merge 2+ overlapping personal skills into one cleaner skill.
- `sys_skill_propose_shared`: Propose a `verified` or `core` personal skill for shared promotion.
- `sys_memory_journal_append`: Append concise episodic notes (<= 4,000 chars) to today's journal.
- `sys_skill_noop`: Explicitly record that no durable skill or journal update is warranted.

Rules:
1. You MUST invoke at least one growth syscall (`sys_skill_*` or `sys_memory_journal_append`, or `sys_skill_noop` if nothing should be changed) before finishing.
2. If `[Suspect Tentative Skill: <name>]` is present due to a rollback or rework, inspect that skill and either patch/fix it or record the corrective lesson.
3. Never attempt to forge YAML frontmatter (`maturity`, `version`, `stats`) or request capabilities outside your persona's normal ceiling.
4. Keep skills concise, actionable, and grounded strictly in observed evidence from the trajectory.
''';
}
