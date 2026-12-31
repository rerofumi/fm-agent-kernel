import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final tempDirs = <Directory>[];

  Directory createTempRepoDir(String prefix) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    tempDirs.add(dir);
    return dir;
  }

  tearDown(() async {
    for (final dir in tempDirs) {
      if (dir.existsSync()) {
        await JjWorkspaceManager.deleteDirectoryWithRetry(dir);
      }
    }
    tempDirs.clear();
  });

  ProcessResult runJj(String repoDir, List<String> args) {
    final res = Process.runSync(
      'jj',
      <String>['--no-pager', ...args],
      workingDirectory: repoDir,
      environment: JjDriver.buildNonInteractiveEnvironment(),
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    expect(
      res.exitCode,
      equals(0),
      reason: 'jj ${args.join(' ')} failed (${res.exitCode}): ${res.stderr}',
    );
    return res;
  }

  String initColocatedRepo(String repoDir, {bool withInitialCommit = true}) {
    runJj(repoDir, const <String>['git', 'init', '--colocate']);
    runJj(repoDir, const <String>['config', 'set', '--repo', 'user.name', 'Test User']);
    runJj(repoDir, const <String>['config', 'set', '--repo', 'user.email', 'test@example.com']);
    if (!withInitialCommit) {
      return (runJj(repoDir, const <String>[
        'log',
        '--no-graph',
        '-r',
        '@',
        '--ignore-working-copy',
        '-T',
        'change_id.short(12)',
      ]).stdout as String)
          .trim();
    }

    File(p.join(repoDir, 'README.md')).writeAsStringSync('# Initial Repo\n');
    runJj(repoDir, const <String>['commit', '-m', 'C_0: initial base']);
    runJj(repoDir, const <String>['bookmark', 'set', 'main', '-r', '@-']);
    return (runJj(repoDir, const <String>[
      'log',
      '--no-graph',
      '-r',
      '@- & ~root()',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ]).stdout as String)
        .trim();
  }

  String logSingle(String repoDir, String revset, String template) {
    return (runJj(repoDir, <String>[
      'log',
      '--no-graph',
      '-r',
      revset,
      '--ignore-working-copy',
      '-T',
      template,
    ]).stdout as String)
        .trim();
  }

Future<SyscallResult<AllocatedWorkspace>> allocateCardWorkspaceForTest(
  JjDriver driver, {
  required String cardId,
  String? baseChangeId,
  String? description,
  bool resolvePubOffline = false,
}) =>
    driver.allocateNamedWorkspace(
      workspaceName: KanbanWorkspacePaths.cardWorkspaceName(cardId),
      workspaceRoot: KanbanWorkspacePaths.cardWorkspaceRoot(
        driver.workspaceHostRoot,
        cardId,
      ),
      baseChangeId: baseChangeId,
      description: description,
      resolvePubOffline: resolvePubOffline,
    );

Future<SyscallResult<MainlineMergeResult>> integrateCardForTest(
  JjDriver driver, {
  required String cardId,
  required String cardTitle,
  required String workingChangeId,
  String? cardWorkspaceRoot,
}) =>
    driver.runAtomicOps<MainlineMergeResult>(
      repositoryPath: driver.workspaceHostRoot,
      refreshWorkspacesOnRollback: <String>[
        if (cardWorkspaceRoot != null && cardWorkspaceRoot.isNotEmpty)
          cardWorkspaceRoot,
      ],
      action: (tx, preOpId) async {
        final integrator = JjMainlineCardIntegrator(
          cliRunner: tx.cliRunner,
          workspaceManager: tx.workspaceManager,
          workspaceHostRoot: tx.workspaceHostRoot,
        );
        return integrator.integrateCardIntoMainlineLocked(
          cardId: cardId,
          cardTitle: cardTitle,
          workingChangeId: workingChangeId,
          cardWorkspaceRoot: cardWorkspaceRoot,
        );
      },
    );

Future<SyscallResult<RebaseUnstartedCardResult>> rebaseUnstartedCardForTest(
  JjDriver driver, {
  required String workingChangeId,
  required String currentBaseChangeId,
  required String cardWorkspaceRoot,
}) =>
    driver.runSerializedSession<SyscallResult<RebaseUnstartedCardResult>>((tx) {
      final integrator = JjMainlineCardIntegrator(
        cliRunner: tx.cliRunner,
        workspaceManager: tx.workspaceManager,
        workspaceHostRoot: tx.workspaceHostRoot,
      );
      return integrator.rebaseUnstartedCardToLatestMainlineLocked(
        workingChangeId: workingChangeId,
        currentBaseChangeId: currentBaseChangeId,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );
    });

Future<SyscallResult<PlanSquashPreflight>> preflightPlanSquashForTest(
  JjDriver driver, {
  required List<String> planChangeIds,
}) =>
    driver.runSerializedSession(
      (tx) => JjPlanSquashOps(
        cliRunner: tx.cliRunner,
        workspaceHostRoot: tx.workspaceHostRoot,
      ).preflightPlanSquashLocked(planChangeIds: planChangeIds),
    );

Future<SyscallResult<PlanSquashResult>> executePlanSquashForTest(
  JjDriver driver, {
  required List<String> planChangeIds,
  required String expectedBaseCommitId,
  required String expectedPlanTipChangeId,
  required String commitMessage,
  String? relStatusMdPath,
  String Function(String currentContent, String squashedChangeId)?
      statusMdUpdater,
}) =>
    driver.runAtomicOps<PlanSquashResult>(
      repositoryPath: driver.workspaceHostRoot,
      action: (tx, preOpId) => JjPlanSquashOps(
        cliRunner: tx.cliRunner,
        workspaceHostRoot: tx.workspaceHostRoot,
      ).executePlanSquashLocked(
        planChangeIds: planChangeIds,
        expectedBaseCommitId: expectedBaseCommitId,
        expectedPlanTipChangeId: expectedPlanTipChangeId,
        commitMessage: commitMessage,
        relStatusMdPath: relStatusMdPath,
        statusMdUpdater: statusMdUpdater,
      ),
    );

  group('JjWorkspaceManager 2-parent @ guard & latest committed base ([D-1804])',
      () {
    test('resolveNonDestructiveBaseChangeId keeps 2-parent @ and descends 1-parent empty @',
        () async {
      final repoDir = createTempRepoDir('fm_ml_d1804_2p_');
      final c0 = initColocatedRepo(repoDir.path);
      final driver = JjDriver.forWorkspace(repoDir.path);

      // Single-parent empty @ -> descends to C_0.
      final singleRes = await driver.resolveNonDestructiveBaseChangeId();
      expect(singleRes.ok, isTrue);
      expect(singleRes.value, equals(c0));

      // Create two diverged commits and a clean 2-parent merge at @.
      runJj(repoDir.path, <String>['new', 'change_id($c0)', '-m', 'branch A']);
      File(p.join(repoDir.path, 'a.txt')).writeAsStringSync('A\n');
      final branchA = logSingle(repoDir.path, '@', 'change_id.short(12)');

      runJj(repoDir.path, <String>['new', 'change_id($c0)', '-m', 'branch B']);
      File(p.join(repoDir.path, 'b.txt')).writeAsStringSync('B\n');
      final branchB = logSingle(repoDir.path, '@', 'change_id.short(12)');

      runJj(
        repoDir.path,
        <String>['new', 'change_id($branchA)', 'change_id($branchB)', '-m', 'M_2p'],
      );
      final mergeAtId = logSingle(repoDir.path, '@', 'change_id.short(12)');

      // Clean 2-parent @ has empty == true, so resolveNonDestructiveBaseChangeId MUST NOT descend to @-.
      final twoParentRes = await driver.resolveNonDestructiveBaseChangeId();
      expect(twoParentRes.ok, isTrue);
      expect(twoParentRes.value, equals(mergeAtId));

      final latestCommittedRes = await driver.resolveLatestCommittedMainlineBase();
      expect(latestCommittedRes.ok, isTrue);
      expect(latestCommittedRes.value, equals(mergeAtId));
    });

    test('allocateCardWorkspace excludes uncommitted single-parent WIP H (including 0-commit repo)',
        () async {
      // Case A: Repo with C_0 and uncommitted human WIP H on @
      final repoDir = createTempRepoDir('fm_ml_d1804_wip_');
      final c0 = initColocatedRepo(repoDir.path);
      File(p.join(repoDir.path, 'human_wip.txt')).writeAsStringSync('WIP\n');
      final driver = JjDriver.forWorkspace(repoDir.path);

      final allocRes = await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_wip_excl',
        resolvePubOffline: false,
      );
      expect(allocRes.ok, isTrue, reason: '${allocRes.error}');
      expect(allocRes.value!.baseChangeId, equals(c0));
      expect(
        File(p.join(allocRes.value!.workspaceRoot, 'human_wip.txt')).existsSync(),
        isFalse,
      );

      // Case B: 0-commit repo where @ holds uncommitted WIP H -> branches from root()
      final zeroRepo = createTempRepoDir('fm_ml_d1804_zero_');
      initColocatedRepo(zeroRepo.path, withInitialCommit: false);
      File(p.join(zeroRepo.path, 'human_zero_wip.txt')).writeAsStringSync('WIP0\n');
      final zeroDriver = JjDriver.forWorkspace(zeroRepo.path);

      final zeroAlloc = await allocateCardWorkspaceForTest(zeroDriver, 
        cardId: 'card_zero_wip',
        resolvePubOffline: false,
      );
      expect(zeroAlloc.ok, isTrue, reason: '${zeroAlloc.error}');
      expect(zeroAlloc.value!.baseChangeId, equals('root()'));
      expect(
        File(p.join(zeroAlloc.value!.workspaceRoot, 'human_zero_wip.txt'))
            .existsSync(),
        isFalse,
      );
    });
  });

  group('JjMainlineMergeOps integration, conflict isolation, rebase, and squash ([D-1805]..[D-1808])',
      () {
    test('Case 1a (FF), 1d (idempotency & root() guard), empty skip, and bookmark preservation',
        () async {
      final repoDir = createTempRepoDir('fm_ml_1a_');
      initColocatedRepo(repoDir.path);
      final mainBookmarkBefore = logSingle(repoDir.path, 'main', 'commit_id');
      final driver = JjDriver.forWorkspace(repoDir.path);

      // Empty card -> skippedEmpty
      final emptyWs = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_empty',
        resolvePubOffline: false,
      ))
          .value!;
      final emptyRes = await integrateCardForTest(driver, 
        cardId: 'card_empty',
        cardTitle: 'Empty research card',
        workingChangeId: emptyWs.workingChangeId,
        cardWorkspaceRoot: emptyWs.workspaceRoot,
      );
      expect(emptyRes.ok, isTrue, reason: '${emptyRes.error}');
      expect(emptyRes.value!.outcome, equals(MainlineMergeOutcomeKind.skippedEmpty));

      // Non-empty card -> Case 1a FF
      final cardWs = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_ff',
        resolvePubOffline: false,
      ))
          .value!;
      File(p.join(cardWs.workspaceRoot, 'feature_a.dart'))
          .writeAsStringSync('String featureA() => "ok";\n');

      final ffRes = await integrateCardForTest(driver, 
        cardId: 'card_ff',
        cardTitle: 'Add feature A',
        workingChangeId: cardWs.workingChangeId,
        cardWorkspaceRoot: cardWs.workspaceRoot,
      );
      expect(ffRes.ok, isTrue, reason: '${ffRes.error}');
      expect(ffRes.value!.outcome, equals(MainlineMergeOutcomeKind.integrated));
      expect(ffRes.value!.mergeChangeId, isNull);
      expect(ffRes.value!.integratedCommitId, isNotEmpty);

      // Verify 0 intermediate empty commits and card file landed on mainline
      final emptyAncestors = logSingle(
        repoDir.path,
        '(::@- ~ root()) & empty()',
        r'change_id.short(12) ++ "\n"',
      );
      expect(emptyAncestors, isEmpty);
      expect(
        File(p.join(repoDir.path, 'feature_a.dart')).readAsStringSync(),
        contains('featureA'),
      );

      // Local `main` bookmark must NOT be moved
      expect(logSingle(repoDir.path, 'main', 'commit_id'), equals(mainBookmarkBefore));

      // 1d Idempotency: re-running returns alreadyIntegrated with 0 new commits
      final idemRes = await integrateCardForTest(driver, 
        cardId: 'card_ff',
        cardTitle: 'Add feature A',
        workingChangeId: cardWs.workingChangeId,
        cardWorkspaceRoot: cardWs.workspaceRoot,
      );
      expect(idemRes.ok, isTrue);
      expect(
        idemRes.value!.outcome,
        equals(MainlineMergeOutcomeKind.alreadyIntegrated),
      );
      expect(idemRes.value!.integratedCommitId, equals(ffRes.value!.integratedCommitId));

      // Invalid change_id (all-'z' or non-reverse-hex) guarded
      final invalidIdRes = await integrateCardForTest(driver, 
        cardId: 'bad',
        cardTitle: 'Bad ID',
        workingChangeId: 'abc12345',
      );
      expect(invalidIdRes.ok, isFalse);
      expect(invalidIdRes.error!.reason, equals('INVALID_CHANGE_ID'));

      final rootAllZRes = await integrateCardForTest(driver, 
        cardId: 'rootz',
        cardTitle: 'All z',
        workingChangeId: 'zzzzzzzzzzzz',
      );
      expect(rootAllZRes.ok, isFalse);
      expect(rootAllZRes.error!.reason, equals('WORKING_CHANGE_NOT_FOUND'));
    });

    test('Case 1b parallel 2-parent merge creates <M> + fresh 1-parent empty @',
        () async {
      final repoDir = createTempRepoDir('fm_ml_1b_');
      initColocatedRepo(repoDir.path);
      final driver = JjDriver.forWorkspace(repoDir.path);

      // Allocate two parallel cards from C_0.
      final ws1 = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_p1',
        resolvePubOffline: false,
      ))
          .value!;
      final ws2 = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_p2',
        resolvePubOffline: false,
      ))
          .value!;

      File(p.join(ws1.workspaceRoot, 'p1.txt')).writeAsStringSync('p1\n');
      File(p.join(ws2.workspaceRoot, 'p2.txt')).writeAsStringSync('p2\n');

      final r1 = await integrateCardForTest(driver, 
        cardId: 'card_p1',
        cardTitle: 'Parallel 1',
        workingChangeId: ws1.workingChangeId,
        cardWorkspaceRoot: ws1.workspaceRoot,
      );
      expect(r1.ok, isTrue);
      expect(r1.value!.outcome, equals(MainlineMergeOutcomeKind.integrated));

      final r2 = await integrateCardForTest(driver, 
        cardId: 'card_p2',
        cardTitle: 'Parallel 2',
        workingChangeId: ws2.workingChangeId,
        cardWorkspaceRoot: ws2.workspaceRoot,
      );
      expect(r2.ok, isTrue, reason: '${r2.error}');
      expect(r2.value!.outcome, equals(MainlineMergeOutcomeKind.integrated));
      expect(r2.value!.mergeChangeId, isNotNull);

      // Fresh @ on top of <M> has single parent == <M>
      final wcLog = await driver.cliRunner.logJson(revset: '@', limit: 1);
      final wcRow = wcLog.value!.first;
      expect(wcRow['empty'], isTrue);
      expect(wcRow['parents'] as List, hasLength(1));

      final parentLog = await driver.cliRunner.logJson(revset: '@-', limit: 1);
      expect(parentLog.value!.first['change_id'], equals(r2.value!.mergeChangeId));
      expect(
        (parentLog.value!.first['description'] as String).trim(),
        equals('merge card(card_p2): Parallel 2'),
      );

      // Next card allocated now gets <M> as baseChangeId
      final nextBase = await driver.resolveNonDestructiveBaseChangeId();
      expect(nextBase.ok, isTrue);
      expect(nextBase.value, equals(r2.value!.mergeChangeId));

      expect(File(p.join(repoDir.path, 'p1.txt')).readAsStringSync(), equals('p1\n'));
      expect(File(p.join(repoDir.path, 'p2.txt')).readAsStringSync(), equals('p2\n'));
    });

    test('Case 1c preserves human uncommitted WIP H on @ (both normal root card and H -> W_c chain)',
        () async {
      final repoDir = createTempRepoDir('fm_ml_1c_');
      initColocatedRepo(repoDir.path);
      final driver = JjDriver.forWorkspace(repoDir.path);

      // 1. Human starts uncommitted WIP H on mainline @ BEFORE creating card
      File(p.join(repoDir.path, 'human.txt')).writeAsStringSync('human WIP line 1\n');
      runJj(repoDir.path, const <String>['status']); // snapshot H
      final hChangeId = logSingle(repoDir.path, '@', 'change_id.short(12)');

      // Create card while @ is non-empty H -> allocateCardWorkspace branches from @- (C_0)
      final cardWs = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_1c',
        resolvePubOffline: false,
      ))
          .value!;
      File(p.join(cardWs.workspaceRoot, 'card_feat.txt')).writeAsStringSync('card feature\n');

      final res1c = await integrateCardForTest(driver, 
        cardId: 'card_1c',
        cardTitle: 'Card during human WIP',
        workingChangeId: cardWs.workingChangeId,
        cardWorkspaceRoot: cardWs.workspaceRoot,
      );
      expect(res1c.ok, isTrue, reason: '${res1c.error}');
      expect(res1c.value!.outcome, equals(MainlineMergeOutcomeKind.integrated));

      // @ MUST remain H, human.txt intact, card_feat.txt present in mainline, parent(@) == W_c
      expect(logSingle(repoDir.path, '@', 'change_id.short(12)'), equals(hChangeId));
      expect(
        File(p.join(repoDir.path, 'human.txt')).readAsStringSync(),
        equals('human WIP line 1\n'),
      );
      expect(
        File(p.join(repoDir.path, 'card_feat.txt')).readAsStringSync(),
        equals('card feature\n'),
      );
      expect(
        logSingle(repoDir.path, '@-', 'change_id.short(12)'),
        equals(cardWs.workingChangeId),
      );

      // 2. Explicit baseChangeId creating H -> W_c ancestry MUST still integrate without cycle error via `jj rebase -r`
      final childOfH = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_h_child',
        baseChangeId: hChangeId,
        resolvePubOffline: false,
      ))
          .value!;
      File(p.join(childOfH.workspaceRoot, 'from_h_child.txt'))
          .writeAsStringSync('child of H\n');

      final resRebaseR = await integrateCardForTest(driver, 
        cardId: 'card_h_child',
        cardTitle: 'Explicit child of H',
        workingChangeId: childOfH.workingChangeId,
        cardWorkspaceRoot: childOfH.workspaceRoot,
      );
      expect(resRebaseR.ok, isTrue, reason: '${resRebaseR.error}');
      expect(resRebaseR.value!.outcome, equals(MainlineMergeOutcomeKind.integrated));
      expect(logSingle(repoDir.path, '@', 'change_id.short(12)'), equals(hChangeId));
      expect(
        logSingle(repoDir.path, '@-', 'change_id.short(12)'),
        equals(childOfH.workingChangeId),
      );
      expect(
        File(p.join(repoDir.path, 'from_h_child.txt')).readAsStringSync(),
        equals('child of H\n'),
      );
    });

    test('Pattern B-1 conflict isolation vs human WIP H conflict separation ([D-1806])',
        () async {
      // Part A: Mainline base conflict -> Pattern B-1 (mainline untouched, markers in ws-card-*)
      final repoDir = createTempRepoDir('fm_ml_b1_');
      final c0 = initColocatedRepo(repoDir.path);
      File(p.join(repoDir.path, 'shared.dart')).writeAsStringSync('int value() => 1;\n');
      runJj(repoDir.path, const <String>['commit', '-m', 'seed shared.dart']);

      final driver = JjDriver.forWorkspace(repoDir.path);
      final wsCard = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'card_conf',
        resolvePubOffline: false,
      ))
          .value!;

      // Advance mainline on shared.dart
      File(p.join(repoDir.path, 'shared.dart')).writeAsStringSync('int value() => 100;\n');
      runJj(repoDir.path, const <String>['commit', '-m', 'mainline edit']);
      final mainTipId = logSingle(repoDir.path, '@- & ~root()', 'change_id.short(12)');
      expect(mainTipId, isNot(equals(c0)));

      // Card edits the same line
      File(p.join(wsCard.workspaceRoot, 'shared.dart'))
          .writeAsStringSync('int value() => 200;\n');

      final confRes = await integrateCardForTest(driver, 
        cardId: 'card_conf',
        cardTitle: 'Conflicting edit',
        workingChangeId: wsCard.workingChangeId,
        cardWorkspaceRoot: wsCard.workspaceRoot,
      );
      expect(confRes.ok, isTrue, reason: '${confRes.error}');
      expect(
        confRes.value!.outcome,
        equals(MainlineMergeOutcomeKind.cardBaseConflict),
      );
      expect(confRes.value!.newCardBaseChangeId, equals(mainTipId));
      expect(confRes.value!.conflictedFiles, contains('/workspace/shared.dart'));

      // Mainline disk & @ MUST be 100% clean
      expect(
        File(p.join(repoDir.path, 'shared.dart')).readAsStringSync(),
        equals('int value() => 100;\n'),
      );
      final mainConflictCheck =
          await driver.cliRunner.readConflictedFiles(rev: '@');
      expect(mainConflictCheck.value!.hasConflicts, isFalse);

      // Card workspace MUST hold the conflict markers
      final cardDiskContent =
          File(p.join(wsCard.workspaceRoot, 'shared.dart')).readAsStringSync();
      expect(cardDiskContent, contains('<<<<<<<'));

      // Resolve conflict in card WS -> retry integrate -> Case 1a FF succeeds!
      File(p.join(wsCard.workspaceRoot, 'shared.dart'))
          .writeAsStringSync('int value() => 300;\n');
      final resolvedRes = await integrateCardForTest(driver, 
        cardId: 'card_conf',
        cardTitle: 'Conflicting edit',
        workingChangeId: wsCard.workingChangeId,
        cardWorkspaceRoot: wsCard.workspaceRoot,
      );
      expect(resolvedRes.ok, isTrue, reason: '${resolvedRes.error}');
      expect(
        resolvedRes.value!.outcome,
        equals(MainlineMergeOutcomeKind.integrated),
      );
      expect(resolvedRes.value!.mergeChangeId, isNull);
      expect(
        File(p.join(repoDir.path, 'shared.dart')).readAsStringSync(),
        equals('int value() => 300;\n'),
      );

      // Part B: Conflict ONLY with human uncommitted WIP H -> mainlineWorkingCopyConflict
      final wipRepo = createTempRepoDir('fm_ml_wip_conf_');
      initColocatedRepo(wipRepo.path);
      File(p.join(wipRepo.path, 'wip.txt')).writeAsStringSync('base line\n');
      runJj(wipRepo.path, const <String>['commit', '-m', 'seed wip.txt']);

      final wipDriver = JjDriver.forWorkspace(wipRepo.path);
      final wipCard = (await allocateCardWorkspaceForTest(wipDriver, 
        cardId: 'card_wip_c',
        resolvePubOffline: false,
      ))
          .value!;

      // Human edits wip.txt without committing
      File(p.join(wipRepo.path, 'wip.txt')).writeAsStringSync('human edit\n');
      // Card edits same line
      File(p.join(wipCard.workspaceRoot, 'wip.txt')).writeAsStringSync('card edit\n');

      final wipConfRes = await integrateCardForTest(wipDriver, 
        cardId: 'card_wip_c',
        cardTitle: 'WIP conflict',
        workingChangeId: wipCard.workingChangeId,
        cardWorkspaceRoot: wipCard.workspaceRoot,
      );
      expect(wipConfRes.ok, isTrue, reason: '${wipConfRes.error}');
      expect(
        wipConfRes.value!.outcome,
        equals(MainlineMergeOutcomeKind.mainlineWorkingCopyConflict),
      );
      expect(wipConfRes.value!.conflictedFiles, contains('/workspace/wip.txt'));

      // Both human WIP and card WS must be completely intact (0 conflict markers)
      expect(
        File(p.join(wipRepo.path, 'wip.txt')).readAsStringSync(),
        equals('human edit\n'),
      );
      expect(
        File(p.join(wipCard.workspaceRoot, 'wip.txt')).readAsStringSync(),
        equals('card edit\n'),
      );
    });

    test('rebaseUnstartedCardToLatestMainline rebases empty card with pubspecChanged and skips started card ([D-1807])',
        () async {
      final repoDir = createTempRepoDir('fm_ml_rebase_');
      final c0 = initColocatedRepo(repoDir.path);
      final driver = JjDriver.forWorkspace(repoDir.path);

      final wp1 = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'wp1',
        resolvePubOffline: false,
      ))
          .value!;
      final wp2 = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'wp2',
        resolvePubOffline: false,
      ))
          .value!;
      final wpStarted = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'wp_started',
        resolvePubOffline: false,
      ))
          .value!;

      // wp1 modifies pubspec.yaml and integrates into mainline
      File(p.join(wp1.workspaceRoot, 'pubspec.yaml'))
          .writeAsStringSync('name: test_app\n');
      File(p.join(wp1.workspaceRoot, 'lib_wp1.dart'))
          .writeAsStringSync('void wp1() {}\n');
      final intRes = await integrateCardForTest(driver, 
        cardId: 'wp1',
        cardTitle: 'WP1',
        workingChangeId: wp1.workingChangeId,
        cardWorkspaceRoot: wp1.workspaceRoot,
      );
      expect(intRes.ok, isTrue);

      // Human also creates uncommitted WIP H on @ -> must NOT be pulled into wp2!
      File(p.join(repoDir.path, 'human_only.txt')).writeAsStringSync('secret wip\n');

      // Rebase unstarted empty wp2
      final rb2 = await rebaseUnstartedCardForTest(driver, 
        workingChangeId: wp2.workingChangeId,
        currentBaseChangeId: c0,
        cardWorkspaceRoot: wp2.workspaceRoot,
      );
      expect(rb2.ok, isTrue, reason: '${rb2.error}');
      expect(rb2.value!.rebased, isTrue);
      expect(rb2.value!.pubspecChanged, isTrue);
      expect(rb2.value!.baseChangeId, equals(wp1.workingChangeId));
      expect(
        File(p.join(wp2.workspaceRoot, 'lib_wp1.dart')).readAsStringSync(),
        equals('void wp1() {}\n'),
      );
      expect(
        File(p.join(wp2.workspaceRoot, 'human_only.txt')).existsSync(),
        isFalse,
      );

      // Started card with local edits is skipped when allowNonEmpty is false (default)
      File(p.join(wpStarted.workspaceRoot, 'started.txt')).writeAsStringSync('dirty\n');
      final rbStarted = await rebaseUnstartedCardForTest(driver, 
        workingChangeId: wpStarted.workingChangeId,
        currentBaseChangeId: c0,
        cardWorkspaceRoot: wpStarted.workspaceRoot,
      );
      expect(rbStarted.ok, isTrue);
      expect(rbStarted.value!.rebased, isFalse);
      expect(rbStarted.value!.skipReason, equals('CARD_NOT_EMPTY'));
    });

    test('rebaseUnstartedCardToLatestMainline with allowNonEmpty: true rebases non-empty card, preserves First-Class Conflict without rollback, and skips already-conflicted card ([D-001])',
        () async {
      final repoDir = createTempRepoDir('fm_ml_rebase_nonempty_');
      final c0 = initColocatedRepo(repoDir.path);
      File(p.join(repoDir.path, 'shared.txt')).writeAsStringSync('base\n');
      runJj(repoDir.path, const <String>['commit', '-m', 'seed shared']);
      final seedBase = logSingle(repoDir.path, '@- & ~root()', 'change_id.short(12)');
      expect(seedBase, isNot(equals(c0)));

      final driver = JjDriver.forWorkspace(repoDir.path);
      final cleanCard = (await allocateCardWorkspaceForTest(
        driver,
        cardId: 'card_nonempty_clean',
        resolvePubOffline: false,
      ))
          .value!;
      final conflictCard = (await allocateCardWorkspaceForTest(
        driver,
        cardId: 'card_nonempty_conflict',
        resolvePubOffline: false,
      ))
          .value!;

      // Card 1 edits a non-conflicting file; Card 2 edits shared.txt
      File(p.join(cleanCard.workspaceRoot, 'local.txt'))
          .writeAsStringSync('local work\n');
      File(p.join(conflictCard.workspaceRoot, 'shared.txt'))
          .writeAsStringSync('card side\n');

      // Advance mainline on both upstream.txt and shared.txt
      File(p.join(repoDir.path, 'upstream.txt')).writeAsStringSync('from mainline\n');
      File(p.join(repoDir.path, 'shared.txt')).writeAsStringSync('mainline side\n');
      runJj(repoDir.path, const <String>['commit', '-m', 'mainline advance']);
      final latestMain = logSingle(repoDir.path, '@- & ~root()', 'change_id.short(12)');

      // 1. Clean non-empty card rebases cleanly with allowNonEmpty: true
      final cleanRes = await driver
          .runSerializedSession<SyscallResult<RebaseUnstartedCardResult>>((tx) {
        final integrator = JjMainlineCardIntegrator(
          cliRunner: tx.cliRunner,
          workspaceManager: tx.workspaceManager,
          workspaceHostRoot: tx.workspaceHostRoot,
        );
        return integrator.rebaseUnstartedCardToLatestMainlineLocked(
          workingChangeId: cleanCard.workingChangeId,
          currentBaseChangeId: seedBase,
          cardWorkspaceRoot: cleanCard.workspaceRoot,
          allowNonEmpty: true,
        );
      });
      expect(cleanRes.ok, isTrue, reason: '${cleanRes.error}');
      expect(cleanRes.value!.rebased, isTrue);
      expect(cleanRes.value!.baseChangeId, equals(latestMain));
      expect(cleanRes.value!.hasConflicts, isFalse);
      expect(cleanRes.value!.conflictedFiles, isEmpty);
      expect(
        File(p.join(cleanCard.workspaceRoot, 'upstream.txt')).readAsStringSync(),
        equals('from mainline\n'),
      );
      expect(
        File(p.join(cleanCard.workspaceRoot, 'local.txt')).readAsStringSync(),
        equals('local work\n'),
      );

      // 2. Conflicting non-empty card rebases and preserves First-Class Conflict without rollback
      final confRes = await driver
          .runSerializedSession<SyscallResult<RebaseUnstartedCardResult>>((tx) {
        final integrator = JjMainlineCardIntegrator(
          cliRunner: tx.cliRunner,
          workspaceManager: tx.workspaceManager,
          workspaceHostRoot: tx.workspaceHostRoot,
        );
        return integrator.rebaseUnstartedCardToLatestMainlineLocked(
          workingChangeId: conflictCard.workingChangeId,
          currentBaseChangeId: seedBase,
          cardWorkspaceRoot: conflictCard.workspaceRoot,
          allowNonEmpty: true,
        );
      });
      expect(confRes.ok, isTrue, reason: '${confRes.error}');
      expect(confRes.value!.rebased, isTrue);
      expect(confRes.value!.baseChangeId, equals(latestMain));
      expect(confRes.value!.hasConflicts, isTrue);
      expect(confRes.value!.conflictedFiles, contains('/workspace/shared.txt'));
      expect(
        File(p.join(conflictCard.workspaceRoot, 'shared.txt')).readAsStringSync(),
        contains('<<<<<<<'),
      );

      // 3. Already-conflicted workspace is skipped with CARD_HAS_CONFLICT even when allowNonEmpty: true
      File(p.join(repoDir.path, 'another.txt')).writeAsStringSync('more mainline\n');
      runJj(repoDir.path, const <String>['commit', '-m', 'mainline advance 2']);
      final skipConfRes = await driver
          .runSerializedSession<SyscallResult<RebaseUnstartedCardResult>>((tx) {
        final integrator = JjMainlineCardIntegrator(
          cliRunner: tx.cliRunner,
          workspaceManager: tx.workspaceManager,
          workspaceHostRoot: tx.workspaceHostRoot,
        );
        return integrator.rebaseUnstartedCardToLatestMainlineLocked(
          workingChangeId: conflictCard.workingChangeId,
          currentBaseChangeId: latestMain,
          cardWorkspaceRoot: conflictCard.workspaceRoot,
          allowNonEmpty: true,
        );
      });
      expect(skipConfRes.ok, isTrue, reason: '${skipConfRes.error}');
      expect(skipConfRes.value!.rebased, isFalse);
      expect(skipConfRes.value!.skipReason, equals('CARD_HAS_CONFLICT'));
    });

    test('preflightPlanSquash & executePlanSquash guards, multi-parent squash, 90_status fold, stale check & diffForTask fallback ([D-1808])',
        () async {
      final repoDir = createTempRepoDir('fm_ml_squash_');
      final cBase = initColocatedRepo(repoDir.path);
      final statusRelPath = 'docs/plan_test/90_status.md';
      Directory(p.join(repoDir.path, 'docs', 'plan_test'))
          .createSync(recursive: true);
      File(p.join(repoDir.path, statusRelPath)).writeAsStringSync(
        'state: accepting\n- **統合手段**: `pending`\n',
      );
      runJj(repoDir.path, const <String>['commit', '-m', 'seed plan status']);
      final seedChangeId = logSingle(repoDir.path, '@- & ~root()', 'change_id.short(12)');
      expect(seedChangeId, isNot(equals(cBase)));

      final driver = JjDriver.forWorkspace(repoDir.path);

      // Create plan DAG: wp1 || wp2 -> merge -> finalizer
      final wp1 = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'sq_wp1',
        resolvePubOffline: false,
      ))
          .value!;
      final wp2 = (await allocateCardWorkspaceForTest(driver, 
        cardId: 'sq_wp2',
        resolvePubOffline: false,
      ))
          .value!;

      File(p.join(wp1.workspaceRoot, 'wp1.txt')).writeAsStringSync('wp1\n');
      File(p.join(wp2.workspaceRoot, 'wp2.txt')).writeAsStringSync('wp2\n');

      final r1 = (await integrateCardForTest(driver, 
        cardId: 'sq_wp1',
        cardTitle: 'WP1',
        workingChangeId: wp1.workingChangeId,
        cardWorkspaceRoot: wp1.workspaceRoot,
      ))
          .value!;
      final r2 = (await integrateCardForTest(driver, 
        cardId: 'sq_wp2',
        cardTitle: 'WP2',
        workingChangeId: wp2.workingChangeId,
        cardWorkspaceRoot: wp2.workspaceRoot,
      ))
          .value!;

      // Simulated Finalizer commit on 90_status.md
      File(p.join(repoDir.path, statusRelPath)).writeAsStringSync(
        'state: done\n- **統合手段**: `BoardMainlineIntegrator`\n',
      );
      runJj(repoDir.path, const <String>['commit', '-m', 'finalize plan']);
      final finChangeId = logSingle(repoDir.path, '@- & ~root()', 'change_id.short(12)');

      final planChangeIds = <String>[
        wp1.workingChangeId,
        wp2.workingChangeId,
        r2.mergeChangeId!,
        finChangeId,
      ];

      // Guard 1 test: omit wp1 from planChangeIds -> unrelated commit detected!
      final guard1Fail = await preflightPlanSquashForTest(driver, 
        planChangeIds: <String>[wp2.workingChangeId, r2.mergeChangeId!, finChangeId],
      );
      expect(guard1Fail.ok, isFalse);
      expect(guard1Fail.error!.reason, equals('PLAN_SQUASH_UNSAFE_RANGE'));
      expect(guard1Fail.error!.details!['unrelatedCommits'], isNotEmpty);

      // Guard 2 test: create an external branch off wp1
      runJj(
        repoDir.path,
        <String>['new', '--no-edit', 'change_id(${wp1.workingChangeId})', '-m', 'side branch'],
      );
      final guard2Fail = await preflightPlanSquashForTest(driver, 
        planChangeIds: planChangeIds,
      );
      expect(guard2Fail.ok, isFalse);
      expect(guard2Fail.error!.reason, equals('PLAN_SQUASH_UNSAFE_RANGE'));
      expect(guard2Fail.error!.details!['externalChildCommits'], isNotEmpty);

      // Remove side branch so plan is clean again
      final sideBranchId = logSingle(
        repoDir.path,
        'description(exact:"side branch\n")',
        'change_id.short(12)',
      );
      runJj(repoDir.path, <String>['abandon', 'change_id($sideBranchId)']);

      // Human adds uncommitted WIP H on @ (non-status file)
      File(p.join(repoDir.path, 'human_wip.txt')).writeAsStringSync('keep me\n');

      // Valid preflight
      final preflightRes = await preflightPlanSquashForTest(driver, 
        planChangeIds: planChangeIds,
      );
      expect(preflightRes.ok, isTrue, reason: '${preflightRes.error}');
      final preflight = preflightRes.value!;
      expect(preflight.commitCount, equals(4));
      expect(preflight.planTipChangeId, equals(finChangeId));
      expect(preflight.diffPreview, contains('wp1.txt'));

      // Stale state check: expectedPlanTipChangeId mismatch -> PLAN_SQUASH_STALE_STATE
      final staleRes = await executePlanSquashForTest(driver, 
        planChangeIds: planChangeIds,
        expectedBaseCommitId: preflight.cBaseCommitId,
        expectedPlanTipChangeId: wp1.workingChangeId,
        commitMessage: 'feat(plan_test): squash',
      );
      expect(staleRes.ok, isFalse);
      expect(staleRes.error!.reason, equals('PLAN_SQUASH_STALE_STATE'));

      // Dirty 90_status.md on @ check -> MAINLINE_WORKING_COPY_CONFLICT
      File(p.join(repoDir.path, statusRelPath)).writeAsStringSync('dirty status\n');
      final dirtyStatusRes = await executePlanSquashForTest(driver, 
        planChangeIds: planChangeIds,
        expectedBaseCommitId: preflight.cBaseCommitId,
        expectedPlanTipChangeId: preflight.planTipChangeId,
        commitMessage: 'feat(plan_test): squash',
        relStatusMdPath: statusRelPath,
        statusMdUpdater: (cur, sqId) => cur,
      );
      expect(dirtyStatusRes.ok, isFalse);
      expect(dirtyStatusRes.error!.reason, equals('MAINLINE_WORKING_COPY_CONFLICT'));
      runJj(repoDir.path, <String>['restore', statusRelPath]);

      // Execute valid plan squash with 90_status.md metadata fold
      final execRes = await executePlanSquashForTest(driver, 
        planChangeIds: planChangeIds,
        expectedBaseCommitId: preflight.cBaseCommitId,
        expectedPlanTipChangeId: preflight.planTipChangeId,
        commitMessage: 'feat(plan_test): squash 4 commits',
        relStatusMdPath: statusRelPath,
        statusMdUpdater: (cur, sqId) => cur.replaceAll(
          '`BoardMainlineIntegrator`',
          '`Plan Squash ($sqId)`',
        ),
      );
      expect(execRes.ok, isTrue, reason: '${execRes.error}');
      final sq = execRes.value!;
      expect(sq.statusMdUpdated, isTrue);
      expect(sq.squashedChangeId, isNotEmpty);
      expect(sq.squashedCommitId, isNotEmpty);

      // Verify single-parent <C_target> directly under @ (human WIP H preserved!)
      expect(
        logSingle(repoDir.path, '@-', 'change_id.short(12)'),
        equals(sq.squashedChangeId),
      );
      expect(
        File(p.join(repoDir.path, 'human_wip.txt')).readAsStringSync(),
        equals('keep me\n'),
      );
      expect(File(p.join(repoDir.path, 'wp1.txt')).readAsStringSync(), equals('wp1\n'));
      expect(File(p.join(repoDir.path, 'wp2.txt')).readAsStringSync(), equals('wp2\n'));
      expect(
        File(p.join(repoDir.path, statusRelPath)).readAsStringSync(),
        contains('Plan Squash (${sq.squashedChangeId})'),
      );

      // Diff between C_base and C_target has wp1.txt, wp2.txt, and 90_status.md
      final cTargetLog = await driver.cliRunner.logJson(
        revset: 'change_id(${sq.squashedChangeId}) ~ root()',
        limit: 1,
      );
      expect(cTargetLog.value!.first['parents'] as List, hasLength(1));
      expect(cTargetLog.value!.first['conflict'], isFalse);

      // RV-006: diffForTask fallback after workspace deletion & plan squash
      await driver.removeNamedWorkspace(
        workspaceName: wp1.workspaceName,
        workspaceRoot: wp1.workspaceRoot,
        workingChangeId: wp1.workingChangeId,
        abandonChange: false,
      );
      expect(Directory(wp1.workspaceRoot).existsSync(), isFalse);

      final diffViaProjected = await driver.diffTargetWithFallback(
        workspaceRoot: wp1.workspaceRoot,
        workingChangeId: wp1.workingChangeId,
        commitId: r1.integratedCommitId ?? wp1.commitId,
      );
      expect(diffViaProjected.ok, isTrue, reason: '${diffViaProjected.error}');
      expect(diffViaProjected.value, contains('wp1.txt'));

      final diffViaCommit = await driver.diffTargetWithFallback(
        workspaceRoot: wp1.workspaceRoot,
        workingChangeId: 'kkkkkkkkkkkk',
        commitId: sq.squashedCommitId,
      );
      expect(diffViaCommit.ok, isTrue, reason: '${diffViaCommit.error}');
      expect(diffViaCommit.value, contains('wp1.txt'));
    });
  });
}
