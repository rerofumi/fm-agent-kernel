import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('MarkdownSlotPreprocessor ([D-805], REQ-03)', () {
    test('strips UTF-8 BOM, normalizes CRLF, and strips leading YAML frontmatter',
        () {
      const raw = '\uFEFF---\r\n'
          'displayName: Architect\r\n'
          'preferredModel: openrouter/anthropic/claude-sonnet-4\r\n'
          '---\r\n'
          '\r\n'
          '# Role\r\n'
          'Design cleanly.\r\n';
      expect(
        MarkdownSlotPreprocessor.preprocess(raw),
        equals('# Role\nDesign cleanly.'),
      );
    });

    test('strips HTML comments outside code fences while preserving them inside backtick and tilde fences',
        () {
      const raw = '''
<!-- top single line comment -->
Hello <!-- inline comment --> world!
<!--
multi-line
comment outside fence
-->
```markdown
<!-- preserved inside backtick fence -->
```
~~~html
<!-- preserved inside tilde fence -->
~~~
Footer
''';
      final result = MarkdownSlotPreprocessor.preprocess(raw);
      expect(result, isNot(contains('top single line comment')));
      expect(result, isNot(contains('inline comment')));
      expect(result, isNot(contains('multi-line')));
      expect(result, contains('Hello  world!'));
      expect(result, contains('<!-- preserved inside backtick fence -->'));
      expect(result, contains('<!-- preserved inside tilde fence -->'));
      expect(result, contains('Footer'));
    });

    test('returns empty string when content contains only frontmatter, comments, and whitespace',
        () {
      const raw = '''
---
displayName: Empty
---
<!-- only a comment -->
   
''';
      expect(MarkdownSlotPreprocessor.preprocess(raw), isEmpty);
    });
  });

  group('ContextAssembler ([D-805], REQ-03)', () {
    const assembler = ContextAssembler();

    test('Mode A compatibility: omits all empty slots and matches kernelBaseInstruction byte-for-byte',
        () {
      const kernelBase = 'You are FM Agent OS LeadAgent.';
      final snapshot = assembler.assemble(
        kernelBaseInstruction: kernelBase,
        workspaceCommon: const ContextSlotInput(content: '   \n<!-- empty -->'),
        projectRules: const ContextSlotInput(content: null),
        skillCatalog: const ContextSlotInput(content: ''),
      );

      expect(snapshot.compiledInstruction, equals(kernelBase));
      expect(snapshot.truncationNotice, isNull);
      expect(snapshot.hasTruncations, isFalse);
      expect(snapshot.slots.first.slotId, 'kernel_base');
      expect(snapshot.slots.first.included, isTrue);
      for (final slot in snapshot.slots.skip(1)) {
        expect(slot.included, isFalse);
      }
    });

    test('compiles all 6 slots in fixed order with episodic_memory authority guard',
        () {
      final snapshot = assembler.assemble(
        kernelBaseInstruction: 'BASE',
        workspaceCommon: const ContextSlotInput(
          content: 'ws rules',
          sourcePath: '/bot/WORKSPACE.md',
        ),
        personaIdentity: const ContextSlotInput(
          content: 'soul text',
          sourcePath: '/bot/SOUL.md',
        ),
        personaRole: const ContextSlotInput(
          content: 'role text',
          sourcePath: '/bot/AGENTS.md',
        ),
        projectRules: const ContextSlotInput(
          content: 'proj rules',
          sourcePath: '/repo/AGENTS.md',
        ),
        skillCatalog: const ContextSlotInput(
          content: '- jj-safe [verified/shared]: Safe jj ops',
          alreadyPreprocessed: true,
        ),
        episodicMemory: const ContextSlotInput(
          content: 'learned facts',
          sourcePath: '/bot/MEMORY.md',
        ),
        generation: 2,
      );

      expect(snapshot.generation, 2);
      final text = snapshot.compiledInstruction;
      final idxBase = text.indexOf('BASE');
      final idxWs = text.indexOf('<workspace_conventions>');
      final idxSoul = text.indexOf('<persona_identity>');
      final idxRole = text.indexOf('<role_instructions>');
      final idxProj = text.indexOf('<project_rules>');
      final idxSkills = text.indexOf('<skill_catalog>');
      final idxMem = text.indexOf('<episodic_memory authority="reference_only">');

      expect(idxBase, 0);
      expect(idxWs, greaterThan(idxBase));
      expect(idxSoul, greaterThan(idxWs));
      expect(idxRole, greaterThan(idxSoul));
      expect(idxProj, greaterThan(idxRole));
      expect(idxSkills, greaterThan(idxProj));
      expect(idxMem, greaterThan(idxSkills));

      expect(text, contains(ContextAssembler.episodicMemoryAuthorityGuard));
      expect(snapshot.truncationNotice, isNull);
      expect(snapshot.slots, hasLength(7));
      expect(snapshot.slots.every((s) => s.included), isTrue);
    });

    test('exact cap vs cap + 1 deterministic truncation across all 6 slots', () {
      final cases = <(ContextSlotId, int)>[
        (ContextSlotId.workspaceCommon, 12000),
        (ContextSlotId.personaIdentity, 8000),
        (ContextSlotId.personaRole, 16000),
        (ContextSlotId.projectRules, 24000),
        (ContextSlotId.skillCatalog, 16000),
        (ContextSlotId.episodicMemory, 12000),
      ];

      for (final (slotId, cap) in cases) {
        expect(slotId.capChars, cap);

        final exactBody = 'A' * cap;
        final overBody = 'H' * (cap - 10) + 'T' * 11; // length == cap + 1

        CompiledContextSnapshot runWith(String body) {
          return assembler.assemble(
            kernelBaseInstruction: 'BASE',
            workspaceCommon: slotId == ContextSlotId.workspaceCommon
                ? ContextSlotInput(content: body, alreadyPreprocessed: true)
                : null,
            personaIdentity: slotId == ContextSlotId.personaIdentity
                ? ContextSlotInput(content: body, alreadyPreprocessed: true)
                : null,
            personaRole: slotId == ContextSlotId.personaRole
                ? ContextSlotInput(content: body, alreadyPreprocessed: true)
                : null,
            projectRules: slotId == ContextSlotId.projectRules
                ? ContextSlotInput(content: body, alreadyPreprocessed: true)
                : null,
            skillCatalog: slotId == ContextSlotId.skillCatalog
                ? ContextSlotInput(content: body, alreadyPreprocessed: true)
                : null,
            episodicMemory: slotId == ContextSlotId.episodicMemory
                ? ContextSlotInput(content: body, alreadyPreprocessed: true)
                : null,
          );
        }

        // Exact cap: NOT truncated
        final exactSnap = runWith(exactBody);
        final exactSlot =
            exactSnap.slots.firstWhere((s) => s.slotId == slotId.slotId);
        expect(exactSlot.truncated, isFalse);
        expect(exactSlot.originalChars, cap);
        expect(exactSlot.compiledChars, cap);
        expect(exactSnap.truncationNotice, isNull);

        // cap + 1: deterministic 70% + marker + 20% truncation, notice in Segment 2 only
        final overSnap = runWith(overBody);
        final overSlot =
            overSnap.slots.firstWhere((s) => s.slotId == slotId.slotId);
        expect(overSlot.truncated, isTrue);
        expect(overSlot.originalChars, cap + 1);
        final expectedHeadLen = (cap * 0.70).floor();
        final expectedTailLen = (cap * 0.20).floor();
        final expectedMarker =
            '\n...[TRUNCATED BY KERNEL: original=${cap + 1} chars, cap=$cap chars]...\n';
        expect(
          overSlot.compiledChars,
          expectedHeadLen + expectedMarker.length + expectedTailLen,
        );
        expect(overSnap.compiledInstruction, contains(expectedMarker));
        // Dynamic truncation notice must NOT leak into Segment 0.
        expect(
          overSnap.compiledInstruction,
          isNot(contains('[Context Truncation Notice]')),
        );
        expect(
          overSnap.truncationNotice,
          equals(
            '[Context Truncation Notice] Kernel truncated oversized context slots: ${slotId.slotId} (${cap + 1} -> $cap chars)',
          ),
        );
      }
    });

    test('formatSkillCatalog formats maturity and scope accurately', () {
      final catalog = ContextAssembler.formatSkillCatalog(<SkillManifest>[
        SkillManifest(
          name: 'jj-pointer',
          description: 'Resolve jj repo pointer safely',
          virtualPath: '/skills/jj-pointer/SKILL.md',
          hostFilePath: '/bot/skills/jj-pointer/SKILL.md',
          hostDirectoryPath: '/bot/skills/jj-pointer',
          sourceRootPath: '/bot/skills',
          maturity: SkillMaturity.tentative,
          scope: SkillScope.persona,
        ),
        SkillManifest(
          name: 'shared-lint',
          description: 'Lint rules',
          virtualPath: '/skills/shared-lint/SKILL.md',
          hostFilePath: '/bot/shared/skills/shared-lint/SKILL.md',
          hostDirectoryPath: '/bot/shared/skills/shared-lint',
          sourceRootPath: '/bot/shared/skills',
          maturity: SkillMaturity.verified,
          scope: SkillScope.shared,
        ),
      ]);

      expect(
        catalog,
        equals(
          '- jj-pointer [tentative/persona]: Resolve jj repo pointer safely\n'
          '- shared-lint [verified/shared]: Lint rules',
        ),
      );
    });

    test('PersonaManifest JSON round-trip and temperature validation', () {
      final manifest = PersonaManifest(
        personaId: 'architect',
        displayName: 'System Architect',
        preferredModel: 'openrouter/anthropic/claude-sonnet-4',
        fallbackModel: 'local-ollama/gemma4:12b',
        temperature: 0.2,
        allowedTools: const <String>['sys_read_lines', 'sys_glob'],
        writableSubpaths: const <String>['/workspace/docs'],
        fieldSources: const <String, String>{
          'displayName': 'profile.yaml',
          'preferredModel': 'profile.yaml',
        },
      );

      final roundTripped = PersonaManifest.fromJson(manifest.toJson());
      expect(roundTripped.personaId, 'architect');
      expect(roundTripped.displayName, 'System Architect');
      expect(roundTripped.preferredModel, 'openrouter/anthropic/claude-sonnet-4');
      expect(roundTripped.fallbackModel, 'local-ollama/gemma4:12b');
      expect(roundTripped.temperature, 0.2);
      expect(roundTripped.allowedTools, <String>['sys_read_lines', 'sys_glob']);
      expect(roundTripped.writableSubpaths, <String>['/workspace/docs']);
      expect(roundTripped.fieldSources['displayName'], 'profile.yaml');

      expect(PersonaManifest.isValidTemperature(0.0), isTrue);
      expect(PersonaManifest.isValidTemperature(2.0), isTrue);
      expect(PersonaManifest.isValidTemperature(-0.01), isFalse);
      expect(PersonaManifest.isValidTemperature(2.01), isFalse);
      expect(PersonaManifest.isValidTemperature(double.nan), isFalse);
    });
  });
}
