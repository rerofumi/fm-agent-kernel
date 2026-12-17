import 'dart:io';

import 'package:agent_drivers/skill_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Directory _resolveRepoRoot() {
  var current = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    final marker = File(
      p.join(current.path, 'misc', 'skills', 'ao-dev-kanban', 'SKILL.md'),
    );
    if (marker.existsSync()) {
      return current;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      break;
    }
    current = parent;
  }
  fail(
    'Could not locate repository root containing misc/skills/ao-dev-kanban/SKILL.md '
    'from ${Directory.current.path}.',
  );
}

void main() {
  late Directory repoRoot;
  late String skillsRoot;
  late Directory skillDir;

  setUpAll(() {
    repoRoot = _resolveRepoRoot();
    skillsRoot = p.join(repoRoot.path, 'misc', 'skills');
    skillDir = Directory(p.join(skillsRoot, 'ao-dev-kanban'));
  });

  group('ao-dev-kanban skill audit', () {
    test(
      'loads via SkillDirectoryLoader without skips and enforces required_capabilities',
      () async {
        final warnings = <String>[];
        final loader = SkillDirectoryLoader(onWarning: warnings.add);
        final registry = loader.load(
          cliSkillsDirs: <String>[skillsRoot],
          captureSnapshot: true,
        );

        expect(warnings, isEmpty);
        expect(registry.skipped, isEmpty);

        final manifest = registry.lookup('ao-dev-kanban');
        expect(manifest, isNotNull);
        expect(manifest!.name, equals('ao-dev-kanban'));
        expect(
          manifest.requiredCapabilities,
          equals(const <CapRight>{CapRight.read, CapRight.vcsRead}),
        );

        final driver = const SkillSyscallDriver();
        final namespace = VfsNamespace(
          workspaceHostRoot: repoRoot.path,
          skillsMount: registry,
        );
        final reducedCspace = CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_reduced_read'),
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read, CapRight.vcsRead},
            ),
          ],
        );

        final listed = await driver.listSkills(
          cspace: reducedCspace,
          namespace: namespace,
        );
        expect(listed.ok, isTrue);
        final listedNames = (listed.value!['skills'] as List<dynamic>)
            .map((e) => (e as Map<String, dynamic>)['name'])
            .toList();
        expect(listedNames, contains('ao-dev-kanban'));

        final readRes = await driver.readSkill(
          name: 'ao-dev-kanban',
          cspace: reducedCspace,
          namespace: namespace,
        );
        expect(readRes.ok, isTrue);
        expect(readRes.value!['name'], equals('ao-dev-kanban'));
        expect(
          readRes.value!['requiredCapabilities'],
          equals(const <String>['read', 'vcsRead']),
        );
        expect(readRes.value!['content'], isA<String>());
        expect((readRes.value!['content'] as String).trim(), isNotEmpty);

        // Missing vcsRead must fail-closed with EPERM.
        final readOnlyCspace = CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_read_only'),
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        );
        final deniedRes = await driver.readSkill(
          name: 'ao-dev-kanban',
          cspace: readOnlyCspace,
          namespace: namespace,
        );
        expect(deniedRes.ok, isFalse);
        expect(deniedRes.error!.code, equals(SyscallErrorCode.eperm));
        expect(deniedRes.error!.reason, equals('SKILL_CAPABILITY_DENIED'));
      },
    );

    test(
      'contains no broken relative links, external URLs, or host/environment-specific mount instructions',
      () {
        final markdownLinkPattern = RegExp(r'\[[^\]]+\]\(([^)]+)\)');
        final fencePattern = RegExp(r'```[\s\S]*?```');
        final externalUrlPattern = RegExp(r'https?://', caseSensitive: false);
        const forbiddenEnvPhrases = <String>[
          '--skills-dir',
          'misc/skills',
          'Windows 11',
          'acp_kanban_app',
          'Workbench',
        ];

        final markdownFiles = skillDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .toList();
        expect(markdownFiles, isNotEmpty);

        for (final file in markdownFiles) {
          final content = file.readAsStringSync();
          expect(
            externalUrlPattern.hasMatch(content),
            isFalse,
            reason: '${file.path} must not contain external http/https URLs.',
          );
          for (final phrase in forbiddenEnvPhrases) {
            expect(
              content.contains(phrase),
              isFalse,
              reason:
                  '${file.path} must not contain environment-specific phrase "$phrase".',
            );
          }

          final stripped = content.replaceAll(fencePattern, '');
          for (final match in markdownLinkPattern.allMatches(stripped)) {
            final rawTarget = match.group(1)!.trim().split('#').first;
            if (rawTarget.isEmpty ||
                rawTarget.startsWith('http://') ||
                rawTarget.startsWith('https://') ||
                rawTarget.startsWith('/')) {
              continue;
            }
            final resolved = File(
              p.normalize(p.join(file.parent.path, rawTarget)),
            );
            expect(
              resolved.existsSync(),
              isTrue,
              reason:
                  'Broken relative link "$rawTarget" in ${file.path} -> ${resolved.path}',
            );
          }
        }
      },
    );
  });
}
