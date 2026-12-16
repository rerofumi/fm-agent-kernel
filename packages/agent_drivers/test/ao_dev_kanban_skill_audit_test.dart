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
  late File skillMdFile;
  late File templatesPlanFile;
  late File templatesReceipt90File;

  setUpAll(() {
    repoRoot = _resolveRepoRoot();
    skillsRoot = p.join(repoRoot.path, 'misc', 'skills');
    skillMdFile = File(p.join(skillsRoot, 'ao-dev-kanban', 'SKILL.md'));
    templatesPlanFile = File(
      p.join(skillsRoot, 'ao-dev-kanban', 'references', 'templates_plan.md'),
    );
    templatesReceipt90File = File(
      p.join(
        skillsRoot,
        'ao-dev-kanban',
        'references',
        'templates_receipt_90.md',
      ),
    );
  });

  group('ao-dev-kanban skill audit [D-1821] [REQ-08]', () {
    test(
      'loads via SkillDirectoryLoader without skips, preserves required_capabilities, and passes reduced-privilege CSpace reads',
      () async {
        final warnings = <String>[];
        final loader = SkillDirectoryLoader(onWarning: warnings.add);
        final registry = loader.load(
          cliSkillsDirs: <String>[skillsRoot],
          captureSnapshot: true,
        );

        expect(warnings, isEmpty);
        expect(registry.skipped, isEmpty);

        const upstreamNames = <String>[
          'ao-dev-framework',
          'ao-dev-plan',
          'ao-dev-implement',
          'ao-dev-explorer',
          'ao-dev-reviewer',
          'ao-dev-worker',
          'ao-dev-acceptance',
        ];
        for (final name in upstreamNames) {
          expect(
            registry.lookup(name),
            isNotNull,
            reason: 'Upstream skill $name must remain loadable.',
          );
        }

        final manifest = registry.lookup('ao-dev-kanban');
        expect(manifest, isNotNull);
        expect(manifest!.name, equals('ao-dev-kanban'));
        expect(
          manifest.requiredCapabilities,
          equals(const <CapRight>{CapRight.read, CapRight.vcsRead}),
        );

        final driver = const SkillSyscallDriver();
        final reducedNamespace = VfsNamespace(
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
          namespace: reducedNamespace,
        );
        expect(listed.ok, isTrue);
        final listedNames = (listed.value!['skills'] as List<dynamic>)
            .map((e) => (e as Map<String, dynamic>)['name'])
            .toList();
        expect(listedNames, contains('ao-dev-kanban'));

        final readRes = await driver.readSkill(
          name: 'ao-dev-kanban',
          cspace: reducedCspace,
          namespace: reducedNamespace,
        );
        expect(readRes.ok, isTrue);
        expect(readRes.value!['name'], equals('ao-dev-kanban'));
        expect(
          readRes.value!['requiredCapabilities'],
          equals(const <String>['read', 'vcsRead']),
        );
        expect(
          readRes.value!['content'],
          contains('BoardMainlineIntegrator'),
        );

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
          namespace: reducedNamespace,
        );
        expect(deniedRes.ok, isFalse);
        expect(deniedRes.error!.code, equals(SyscallErrorCode.eperm));
        expect(deniedRes.error!.reason, equals('SKILL_CAPABILITY_DENIED'));
      },
    );

    test(
      'contains zero legacy interim or unimplemented phrases and zero external URLs across all 3 files',
      () {
        const forbiddenPhrases = <String>[
          '未実装',
          '機能拡張待ち',
          '暫定措置',
          '暫定運用',
          'Phase 2 拡張',
          '手動統合待ち',
          '②実装まで',
          '②の起票',
          '暫定',
        ];
        final externalUrlPattern = RegExp(r'https?://', caseSensitive: false);

        for (final file in <File>[
          skillMdFile,
          templatesPlanFile,
          templatesReceipt90File,
        ]) {
          expect(file.existsSync(), isTrue, reason: '${file.path} must exist');
          final content = file.readAsStringSync();
          for (final phrase in forbiddenPhrases) {
            expect(
              content.contains(phrase),
              isFalse,
              reason: '${file.path} must not contain legacy phrase "$phrase".',
            );
          }
          expect(
            externalUrlPattern.hasMatch(content),
            isFalse,
            reason: '${file.path} must not contain external http/https URLs.',
          );
        }
      },
    );

    test(
      'SKILL.md and templates_plan.md enforce completed runtime contracts and safety invariants',
      () {
        final skillMd = skillMdFile.readAsStringSync();
        final templatesPlan = templatesPlanFile.readAsStringSync();

        // Core invariants & fallback preserved.
        for (final required in <String>[
          'name: ao-dev-kanban',
          'required_capabilities: [read, vcsRead]',
          'Light / Full',
          'card:*',
          'sys_spawn',
          '90_status.md` 本体は編集せず',
          'progress/<cardId>.md',
          '別人の `assignee`',
          '/workspace/misc/skills/ao-dev-kanban/SKILL.md',
          '/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md',
          '/workspace/misc/skills/ao-dev-kanban/references/templates_receipt_90.md',
        ]) {
          expect(
            skillMd,
            contains(required),
            reason: 'SKILL.md must preserve "$required".',
          );
        }

        // Completed mainline integration, dependency gate, finalizer, conflict, and squash contracts.
        for (final completedProtocol in <String>[
          'BoardMainlineIntegrator',
          'jj new',
          'skipped_empty',
          'dependsOnCardIds',
          'backlog -> ready',
          'PlanStatusMainlineFinalizer',
          'state: accepting',
          'state: done',
          'MAINLINE_MERGE_CONFLICT',
          'MAINLINE_WORKING_COPY_CONFLICT',
          'board_retry_integrate',
          'board_plan_squash',
          'ApprovalGate',
          'abandonChange: false',
          'workspaceArchived: true',
        ]) {
          expect(
            skillMd,
            contains(completedProtocol),
            reason: 'SKILL.md must document "$completedProtocol".',
          );
        }

        // templates_plan.md covers all 4 kinds, dependsOnCardIds batching, and 2-stage acceptance.
        for (final planRequired in <String>[
          'Kind: plan',
          'Kind: wp',
          'Kind: acceptance',
          'Kind: replan',
          'dependsOnCardIds',
          'board_batch_create',
          'state: accepting',
          'PlanStatusMainlineFinalizer',
          'RP-001',
        ]) {
          expect(
            templatesPlan,
            contains(planRequired),
            reason: 'templates_plan.md must contain "$planRequired".',
          );
        }
      },
    );

    test(
      'templates_receipt_90.md matches PlanStatusMainlineFinalizer and statusMdUpdater canonical format verbatim',
      () {
        final receipt90 = templatesReceipt90File.readAsStringSync();

        // Non-bulleted state lines.
        expect(
          RegExp(r'^state:\s*ready$', multiLine: true).hasMatch(receipt90),
          isTrue,
        );
        expect(receipt90, contains('state: accepting'));
        expect(receipt90, contains('state: done'));

        // All 9 receipt fields.
        for (final receiptField in <String>[
          'cardId / wp / reqs / designIds',
          'assignee / reviewer',
          'changeId',
          'implementerState',
          'evidenceStatus',
          'evidence',
          'changedFiles',
          'notes',
          'recordedAtUtc',
        ]) {
          expect(
            receipt90,
            contains('**$receiptField**'),
            reason: 'templates_receipt_90.md must keep receipt field "$receiptField".',
          );
        }

        // Exact REQ table header and Finalizer 6-item mainline integration block.
        for (final verbatimLine in <String>[
          '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |',
          '## 本流統合状態',
          '- **統合状態**: `未統合`',
          '- **統合状態**: `待ち`',
          '- **統合状態**: `統合済み`',
          '- **対象 `changeId`**:',
          '- **確定 `commitId`**:',
          '- **統合手段**: `BoardMainlineIntegrator (jj new + PlanStatusMainlineFinalizer)`',
          '- **統合者**: `system:auto_integrator`',
          '- **統合後検証結果**: `全対象changeId本流到達: OK / 全今回実装REQ pass: OK / hasConflicts=false: OK`',
          '- **確定 `commitId`**: `change_id:<squashedChangeId>`',
          '- **統合手段**: `Plan Squash (1確定コミット圧縮: squashedChangeId=<squashedChangeId>)`',
        ]) {
          expect(
            receipt90,
            contains(verbatimLine),
            reason: 'templates_receipt_90.md must match Finalizer/Squash format "$verbatimLine".',
          );
        }
      },
    );

    test(
      'has zero broken relative markdown links and valid fallback file references',
      () {
        final markdownLinkPattern = RegExp(r'\[[^\]]+\]\(([^)]+)\)');
        final fencePattern = RegExp(r'```[\s\S]*?```');

        for (final file in <File>[
          skillMdFile,
          templatesPlanFile,
          templatesReceipt90File,
        ]) {
          final stripped = file.readAsStringSync().replaceAll(fencePattern, '');
          for (final match in markdownLinkPattern.allMatches(stripped)) {
            final rawTarget = match.group(1)!.trim().split('#').first;
            if (rawTarget.isEmpty ||
                rawTarget.startsWith('http://') ||
                rawTarget.startsWith('https://') ||
                rawTarget.startsWith('/')) {
              continue;
            }
            final resolved = File(p.normalize(p.join(file.parent.path, rawTarget)));
            expect(
              resolved.existsSync(),
              isTrue,
              reason:
                  'Broken relative link "$rawTarget" in ${file.path} -> ${resolved.path}',
            );
          }
        }

        // Verify fallback virtual paths map to existing host files.
        for (final relPath in <String>[
          'misc/skills/ao-dev-kanban/SKILL.md',
          'misc/skills/ao-dev-kanban/references/templates_plan.md',
          'misc/skills/ao-dev-kanban/references/templates_receipt_90.md',
        ]) {
          expect(
            File(p.join(repoRoot.path, relPath)).existsSync(),
            isTrue,
            reason: 'Fallback target $relPath must exist in repo.',
          );
        }
      },
    );
  });
}
