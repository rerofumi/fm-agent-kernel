import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

Directory _createTempDir(String prefix) => createTempTestDir(prefix);

void _initJjRepo(String repoDir) {
  initJjRepoAt(
    repoDir,
    userName: 'WP2 Test',
    userEmail: 'wp2@example.com',
    initialFiles: const <String, String>{'README.md': '# Test Repo\n'},
  );
  mustRunJjSync(repoDir, const <String>['describe', '-m', 'initial seed']);
  mustRunJjSync(repoDir, const <String>['new', '-m', 'working copy']);
}

LlmDriver _fixedUsageLlmDriver(LlmUsageTelemetry usage) {
  return FakeLlmDriver(
    onChat: (_, _) => <LlmStreamEvent>[
      LlmDoneEvent(
        LlmChatResponse(
          content: 'ok',
          usage: usage,
          finishReason: 'stop',
          endpoint: 'http://127.0.0.1:11434/api/chat',
        ),
      ),
    ],
  );
}

class _BlockingAfterLlmHook extends BaseLlmHook {
  @override
  String get name => 'test_blocking_after_hook';

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async {
    return const LlmHookAfterBlock(
      reason: 'TEST_AFTER_BLOCK',
      message: 'Blocked after inference',
    );
  }
}

void main() {
  group('BoardCardMarkdownCodec & BoardCardStore [D-903]', () {
    test('Mode B/C card.md lossless round-trip with multi-line Markdown, headings, budget, pendingInput, and artifacts dir', () async {
      final botHome = _createTempDir('fm_wp2_card_md_');
      final store = BoardCardStore(agentHomeDir: botHome.path);

      final card = BoardCard(
        cardId: 'card_01',
        title: 'Implement BoardCardStore: YAML & JSON',
        state: BoardCardState.needsInput,
        parentTaskId: 'card_00',
        targetWorkspaceDir: p.normalize(p.join(botHome.path, 'external_repo')),
        workspaceName: 'ws-card-card_01',
        workspaceRoot: p.normalize(
          p.join(botHome.path, 'external_repo', '.agent_os', 'ws', 'card_card_01'),
        ),
        baseChangeId: 'kpqxywon1234',
        workingChangeId: 'mzrtsuvp5678',
        commitId: 'a1b2c3d4e5f6',
        lastSyncedOpId: '998877665544',
        hasConflicts: true,
        conflictedFiles: const <String>['/workspace/lib/a.dart'],
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        implementedByPersonaIds: const <String>['implementer', 'helper'],
        assignedModel: 'local-ollama/gemma4:12b',
        reworkCount: 2,
        maxReworks: 3,
        replanCount: 1,
        maxReplans: 2,
        budget: const CardBudget(
          maxTotalTokens: 200000,
          maxUncachedPromptTokens: 80000,
          maxCostMicroUsd: 500000,
          consumedTotalTokens: 48200,
          consumedUncachedPromptTokens: 14100,
          consumedCostMicroUsd: 92000,
        ),
        pendingInput: PendingInputPrompt(
          question: 'Which serialization strategy should we pick?',
          options: const <String>['Option A', 'Option B'],
          contextSummary: 'Two valid options remain.',
          sessionKey: 'implementer::card:card_01',
          escalationReason: PendingInputPrompt.reasonUserQuestion,
          requestedAtUtc: '2026-11-29T12:10:00.000Z',
        ),
        diagnosticReason: null,
        description: 'Line 1\n\n## Embedded Heading\n- bullet 1\n- bullet 2',
        acceptanceCriteria: '## Criteria\n1. All fields round-trip\n2. Artifacts dir exists',
        discussionLog: const <BoardDiscussionEntry>[
          BoardDiscussionEntry(
            timestampUtc: '2026-11-29T12:00:00.000Z',
            actorType: 'bot',
            actorId: 'default',
            eventKind: 'created',
            fromState: null,
            toState: 'ready',
            message: 'Dispatched to implementer',
          ),
          BoardDiscussionEntry(
            timestampUtc: '2026-11-29T12:05:00.000Z',
            actorType: 'bot',
            actorId: 'reviewer',
            eventKind: 'rework',
            fromState: 'review',
            toState: 'in_progress',
            message: 'Please fix edge cases:\n- empty input\n- unicode paths',
          ),
          BoardDiscussionEntry(
            timestampUtc: '2026-11-29T12:10:00.000Z',
            actorType: 'system',
            actorId: 'kernel',
            eventKind: 'note',
            fromState: null,
            toState: null,
            message: 'Waiting for user decision',
          ),
        ],
        createdAtUtc: '2026-11-29T12:00:00.000Z',
        updatedAtUtc: '2026-11-29T12:15:00.000Z',
      );

      final saveRes = await store.save(card);
      expect(saveRes.ok, isTrue, reason: '${saveRes.error}');
      expect(File(store.cardFilePath('card_01')).existsSync(), isTrue);
      expect(
        Directory(store.cardArtifactsDirPath('card_01')!).existsSync(),
        isTrue,
      );

      final loadRes = await store.load('card_01');
      expect(loadRes.ok, isTrue, reason: '${loadRes.error}');
      final loaded = loadRes.value!;

      expect(loaded.cardId, equals(card.cardId));
      expect(loaded.title, equals(card.title));
      expect(loaded.state, equals(BoardCardState.needsInput));
      expect(loaded.parentTaskId, equals('card_00'));
      expect(loaded.targetWorkspaceDir, equals(card.targetWorkspaceDir));
      expect(loaded.workspaceName, equals('ws-card-card_01'));
      expect(loaded.workspaceRoot, equals(card.workspaceRoot));
      expect(loaded.baseChangeId, equals('kpqxywon1234'));
      expect(loaded.workingChangeId, equals('mzrtsuvp5678'));
      expect(loaded.commitId, equals('a1b2c3d4e5f6'));
      expect(loaded.lastSyncedOpId, equals('998877665544'));
      expect(loaded.hasConflicts, isTrue);
      expect(loaded.conflictedFiles, equals(const <String>['/workspace/lib/a.dart']));
      expect(loaded.assigneePersonaId, equals('implementer'));
      expect(loaded.reviewerPersonaId, equals('reviewer'));
      expect(
        loaded.implementedByPersonaIds,
        equals(const <String>['implementer', 'helper']),
      );
      expect(loaded.assignedModel, equals('local-ollama/gemma4:12b'));
      expect(loaded.reworkCount, equals(2));
      expect(loaded.maxReworks, equals(3));
      expect(loaded.replanCount, equals(1));
      expect(loaded.maxReplans, equals(2));
      expect(loaded.budget, equals(card.budget));
      expect(loaded.pendingInput, equals(card.pendingInput));
      expect(loaded.description, equals(card.description));
      expect(loaded.acceptanceCriteria, equals(card.acceptanceCriteria));
      expect(loaded.discussionLog, equals(card.discussionLog));
      expect(loaded.createdAtUtc, equals(card.createdAtUtc));
      expect(loaded.updatedAtUtc, equals(card.updatedAtUtc));
    });

    test('BoardCardMarkdownCodec round-trips assigned_reasoning_effort, accepts legacy missing key, and rejects invalid values [D-1006]', () {
      final cardWithEffort = BoardCard(
        cardId: 'card_effort_1',
        title: 'Effort Roundtrip',
        state: BoardCardState.ready,
        targetWorkspaceDir: 'E:/repo',
        workspaceName: 'ws-card-card_effort_1',
        workspaceRoot: 'E:/repo/.agent_os/ws/card_card_effort_1',
        assignedModel: 'openai/gpt-5.4',
        assignedReasoningEffort: ReasoningEffort.xhigh,
        createdAtUtc: '2026-12-01T00:00:00.000Z',
        updatedAtUtc: '2026-12-01T00:00:00.000Z',
      );

      final encoded = BoardCardMarkdownCodec.encode(cardWithEffort);
      expect(encoded, contains('assigned_reasoning_effort: "xhigh"'));
      final decoded = BoardCardMarkdownCodec.decode(encoded);
      expect(decoded.assignedReasoningEffort, equals(ReasoningEffort.xhigh));

      // Legacy card.md without assigned_reasoning_effort -> null
      const legacyMd = '''
---
schemaVersion: 1
cardId: card_legacy_effort
title: Legacy Effort Card
state: ready
targetWorkspaceDir: E:/repo
workspaceRoot: E:/repo/.agent_os/ws/card_card_legacy_effort
createdAtUtc: "2026-12-01T00:00:00.000Z"
updatedAtUtc: "2026-12-01T00:00:00.000Z"
---
## Description

Legacy body
''';
      final decodedLegacy = BoardCardMarkdownCodec.decode(legacyMd);
      expect(decodedLegacy.assignedReasoningEffort, isNull);

      // Invalid assigned_reasoning_effort -> FormatException('INVALID_REASONING_EFFORT...')
      const invalidMd = '''
---
schemaVersion: 1
cardId: card_invalid_effort
title: Invalid Effort Card
state: ready
targetWorkspaceDir: E:/repo
workspaceRoot: E:/repo/.agent_os/ws/card_card_invalid_effort
assigned_reasoning_effort: turbo
createdAtUtc: "2026-12-01T00:00:00.000Z"
updatedAtUtc: "2026-12-01T00:00:00.000Z"
---
## Description

Invalid effort
''';
      expect(
        () => BoardCardMarkdownCodec.decode(invalidMd),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('INVALID_REASONING_EFFORT'),
          ),
        ),
      );
    });

    test('card.md supports heading-only fallback without HTML markers and legacy todo/running aliases', () {
      const handEditedTodo = '''
---
schemaVersion: 1
cardId: card_legacy_todo
title: Legacy Todo Card
state: todo
targetWorkspaceDir: E:/repo
workspaceRoot: E:/repo/.agent_os/ws/card_card_legacy_todo
createdAtUtc: "2026-11-29T12:00:00.000Z"
updatedAtUtc: "2026-11-29T12:00:00.000Z"
---
## Description

Manually edited description without section comments.

## Acceptance Criteria

- Must parse cleanly

## Discussion Timeline

- `[2026-11-29T12:00:00.000Z]` **[bot:default | created -> ready]** Started
- Plain human note
''';

      final parsedTodo = BoardCardMarkdownCodec.decode(handEditedTodo);
      expect(parsedTodo.state, equals(BoardCardState.backlog));
      expect(
        parsedTodo.description,
        equals('Manually edited description without section comments.'),
      );
      expect(parsedTodo.acceptanceCriteria, equals('- Must parse cleanly'));
      expect(parsedTodo.discussionLog, hasLength(2));
      expect(parsedTodo.discussionLog[0].eventKind, equals('created'));
      expect(parsedTodo.discussionLog[0].toState, equals('ready'));
      expect(parsedTodo.discussionLog[1].actorType, equals('human'));
      expect(parsedTodo.discussionLog[1].message, equals('Plain human note'));

      final runningDoc = handEditedTodo.replaceFirst('state: todo', 'state: running');
      final parsedRunning = BoardCardMarkdownCodec.decode(runningDoc);
      expect(parsedRunning.state, equals(BoardCardState.inProgress));
    });

    test('SecretRedactor scrubs API keys and Bearer tokens before writing card.md', () async {
      final botHome = _createTempDir('fm_wp2_card_redact_');
      final redactor = SecretRedactor(initialSecrets: const <String>['super-secret-xyz-999']);
      final store = BoardCardStore(
        agentHomeDir: botHome.path,
        redactor: redactor,
      );

      final card = BoardCard(
        cardId: 'card_sec',
        title: 'Rotate sk-or-v1-abcdefgh12345678',
        state: BoardCardState.needsInput,
        targetWorkspaceDir: botHome.path,
        workspaceRoot: p.join(botHome.path, '.agent_os', 'ws', 'card_card_sec'),
        description: 'Authorization: Bearer token1234567890 and super-secret-xyz-999',
        acceptanceCriteria: 'Ensure sk-abcdefghijklmnopqrstuvwx is redacted',
        pendingInput: PendingInputPrompt(
          question: 'Confirm super-secret-xyz-999?',
          options: const <String>['Use sk-or-v1-abcdefgh12345678'],
          contextSummary: 'Bearer abcdef123456',
          requestedAtUtc: '2026-11-29T12:00:00.000Z',
        ),
        discussionLog: const <BoardDiscussionEntry>[
          BoardDiscussionEntry(
            timestampUtc: '2026-11-29T12:00:00.000Z',
            actorType: 'bot',
            actorId: 'default',
            eventKind: 'note',
            message: 'Leaked super-secret-xyz-999',
          ),
        ],
        createdAtUtc: '2026-11-29T12:00:00.000Z',
      );

      final saveRes = await store.save(card);
      expect(saveRes.ok, isTrue);

      final rawDisk = File(store.cardFilePath('card_sec')).readAsStringSync();
      expect(rawDisk, isNot(contains('super-secret-xyz-999')));
      expect(rawDisk, isNot(contains('sk-or-v1-abcdefgh12345678')));
      expect(rawDisk, isNot(contains('sk-abcdefghijklmnopqrstuvwx')));
      expect(rawDisk, isNot(contains('token1234567890')));
      expect(rawDisk, contains(SecretRedactor.redactedToken));
    });

    test('Mode A JSON round-trip leaves target jj repository completely clean (zero VCS pollution)', () async {
      final repoDir = _createTempDir('fm_wp2_mode_a_');
      _initJjRepo(repoDir.path);

      final store = BoardCardStore(targetWorkspaceDir: repoDir.path);
      expect(store.isBotMode, isFalse);

      final card = BoardCard(
        cardId: 'card_mode_a',
        title: 'Mode A Persistent Card',
        state: BoardCardState.review,
        targetWorkspaceDir: repoDir.path,
        workspaceRoot: p.join(repoDir.path, '.agent_os', 'ws', 'card_card_mode_a'),
        description: 'Stored under .agent_os/kanban/cards/',
        acceptanceCriteria: 'Does not dirty jj status',
        createdAtUtc: '2026-11-29T12:00:00.000Z',
      );

      final saveRes = await store.save(card);
      expect(saveRes.ok, isTrue, reason: '${saveRes.error}');
      expect(
        File(p.join(repoDir.path, '.agent_os', '.gitignore')).existsSync(),
        isTrue,
      );
      expect(
        File(
          p.join(repoDir.path, '.agent_os', 'kanban', 'cards', 'card_mode_a.json'),
        ).existsSync(),
        isTrue,
      );

      final loaded = await store.loadAll();
      expect(loaded, hasLength(1));
      expect(loaded.single.cardId, equals('card_mode_a'));
      expect(loaded.single.state, equals(BoardCardState.review));

      // Verify target repository VCS tree is completely clean.
      final env = JjDriver.buildNonInteractiveEnvironment();
      final diffProc = Process.runSync(
        'jj',
        const <String>['--no-pager', 'diff', '--summary', '-r', '@'],
        workingDirectory: repoDir.path,
        environment: env,
      );
      expect(diffProc.exitCode, equals(0));
      expect((diffProc.stdout as String).trim(), isEmpty);
    });

    test('Rejects path traversal and invalid cardIds with EINVAL: INVALID_CARD_ID', () async {
      final botHome = _createTempDir('fm_wp2_invalid_id_');
      final store = BoardCardStore(agentHomeDir: botHome.path);

      for (final badId in <String>[
        '../evil',
        'a/b',
        r'a\b',
        '',
        'x' * 49,
      ]) {
        final loadRes = await store.load(badId);
        expect(loadRes.ok, isFalse, reason: 'Expected rejection for "$badId"');
        expect(loadRes.error!.code, equals(SyscallErrorCode.einval));
        expect(loadRes.error!.reason, equals('INVALID_CARD_ID'));

        final card = BoardCard(
          cardId: badId,
          title: 'Bad',
          targetWorkspaceDir: botHome.path,
          workspaceRoot: botHome.path,
          createdAtUtc: '2026-11-29T12:00:00.000Z',
        );
        final saveRes = await store.save(card);
        expect(saveRes.ok, isFalse);
        expect(saveRes.error!.code, equals(SyscallErrorCode.einval));
        expect(saveRes.error!.reason, equals('INVALID_CARD_ID'));
      }
    });

    test('Quarantines corrupted YAML/UTF-8 (Mode B/C) and corrupted JSON (Mode A) without crashing loadAll', () async {
      // Mode B/C
      final botHome = _createTempDir('fm_wp2_corrupt_md_');
      final botStore = BoardCardStore(agentHomeDir: botHome.path);

      final goodCard = BoardCard(
        cardId: 'card_good',
        title: 'Healthy Card',
        state: BoardCardState.ready,
        targetWorkspaceDir: botHome.path,
        workspaceRoot: p.join(botHome.path, '.agent_os', 'ws', 'card_card_good'),
        createdAtUtc: '2026-11-29T12:00:00.000Z',
      );
      expect((await botStore.save(goodCard)).ok, isTrue);

      final badYamlFile = File(
        p.join(botHome.path, 'board', 'cards', 'card_bad_yaml', 'card.md'),
      )..createSync(recursive: true);
      badYamlFile.writeAsStringSync('---\n[broken: yaml:\n---\nbody\n');

      final badUtf8File = File(
        p.join(botHome.path, 'board', 'cards', 'card_bad_utf8', 'card.md'),
      )..createSync(recursive: true);
      badUtf8File.writeAsBytesSync(const <int>[0xFF, 0xFE, 0x00, 0x80]);

      final reported = <String>[];
      final botCards = await botStore.loadAll(
        onCorruptedFile: (path, _) => reported.add(path),
      );
      expect(botCards, hasLength(3));
      expect(reported, hasLength(2));

      final byId = <String, BoardCard>{for (final c in botCards) c.cardId: c};
      expect(byId['card_good']!.state, equals(BoardCardState.ready));
      expect(byId['card_bad_yaml']!.state, equals(BoardCardState.failed));
      expect(byId['card_bad_yaml']!.title, equals('[Corrupted Card] card_bad_yaml'));
      expect(
        byId['card_bad_yaml']!.diagnosticReason,
        startsWith('CORRUPTED_CARD_FILE:'),
      );
      expect(byId['card_bad_utf8']!.state, equals(BoardCardState.failed));
      expect(
        byId['card_bad_utf8']!.diagnosticReason,
        startsWith('CORRUPTED_CARD_FILE:'),
      );
      // Original corrupted file preserved intact for human inspection.
      expect(badYamlFile.readAsStringSync(), contains('[broken: yaml:'));

      // Mode A
      final modeARepo = _createTempDir('fm_wp2_corrupt_json_');
      final modeAStore = BoardCardStore(targetWorkspaceDir: modeARepo.path);
      expect((await modeAStore.save(goodCard)).ok, isTrue);
      final badJsonFile = File(
        p.join(modeARepo.path, '.agent_os', 'kanban', 'cards', 'card_bad_json.json'),
      )..createSync(recursive: true);
      badJsonFile.writeAsStringSync('{not valid json');

      final modeACards = await modeAStore.loadAll();
      expect(modeACards, hasLength(2));
      final modeAById = <String, BoardCard>{
        for (final c in modeACards) c.cardId: c,
      };
      expect(modeAById['card_good']!.state, equals(BoardCardState.ready));
      expect(modeAById['card_bad_json']!.state, equals(BoardCardState.failed));
      expect(
        modeAById['card_bad_json']!.diagnosticReason,
        startsWith('CORRUPTED_CARD_FILE:'),
      );
    });
  });

  group('JjDriver.allocateCardWorkspace & SysExecClassifier [D-904], [D-905]', () {
    test('allocateCardWorkspace prevents main @ empty advancement and skips missing dart executable safely', () async {
      final repoDir = _createTempDir('fm_wp2_card_ws_');
      _initJjRepo(repoDir.path);
      File(p.join(repoDir.path, 'pubspec.yaml')).writeAsStringSync(
        'name: sample_pkg\nenvironment:\n  sdk: ^3.10.0\n',
      );
      final env = JjDriver.buildNonInteractiveEnvironment();
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'describe', '-m', 'add pubspec'],
        workingDirectory: repoDir.path,
        environment: env,
      );
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'new', '-m', 'empty main wc'],
        workingDirectory: repoDir.path,
        environment: env,
      );

      final beforeWc = Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: repoDir.path,
        environment: env,
      );
      final beforeParent = Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@-',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: repoDir.path,
        environment: env,
      );
      final wcBeforeId = (beforeWc.stdout as String).trim();
      final parentBeforeId = (beforeParent.stdout as String).trim();

      final driver = JjDriver.forWorkspace(repoDir.path);
      final allocRes = await driver.allocateCardWorkspace(
        cardId: 'card_no_advance',
        description: 'card(card_no_advance): test',
        // Simulate SDK-excluded AOT environment where `dart` is absent from PATH.
        dartExecutable: 'nonexistent_dart_binary_for_aot_test',
      );
      expect(allocRes.ok, isTrue, reason: '${allocRes.error}');
      final ws = allocRes.value!;
      expect(ws.workspaceName, equals('ws-card-card_no_advance'));
      expect(ws.baseChangeId, equals(parentBeforeId));
      expect(Directory(ws.workspaceRoot).existsSync(), isTrue);

      // Verify main `@` did NOT advance!
      final afterWc = Process.runSync(
        'jj',
        const <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          '@',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: repoDir.path,
        environment: env,
      );
      expect((afterWc.stdout as String).trim(), equals(wcBeforeId));
    });

    test('SysExecClassifier.validateCommandAcl honors readOnlyExceptionSubpaths for board artifacts', () {
      final rootDir = _createTempDir('fm_wp2_exec_acl_');
      Directory(p.join(rootDir.path, 'board', 'cards', 'card_01', 'artifacts'))
          .createSync(recursive: true);
      File(p.join(rootDir.path, 'board', 'cards', 'card_01', 'card.md'))
          .writeAsStringSync('card content\n');

      final ns = VfsNamespace(
        workspaceHostRoot: rootDir.path,
        readOnlySubpaths: const <String>['/workspace/board'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/board/cards/*/artifacts',
        ],
      );
      final classifier = SysExecClassifier(namespace: ns);

      // Writing to card.md via -o is rejected.
      final cardWriteErr = classifier.validateCommandAcl(
        command: 'custom_tool',
        args: const <String>['-o', 'board/cards/card_01/card.md'],
        workingVirtualDir: '/workspace',
      );
      expect(cardWriteErr, isNotNull);
      expect(cardWriteErr!.code, equals(SyscallErrorCode.eacces));
      expect(cardWriteErr.reason, equals('READ_ONLY_SUBPATH'));

      // Writing to artifacts/report.md via -o is permitted.
      final artifactWriteErr = classifier.validateCommandAcl(
        command: 'custom_tool',
        args: const <String>['-o', 'board/cards/card_01/artifacts/report.md'],
        workingVirtualDir: '/workspace',
      );
      expect(artifactWriteErr, isNull);

      // In-place `dart format` with workingVirtualDir inside read-only board dir is rejected.
      final inPlaceErr = classifier.validateCommandAcl(
        command: 'dart',
        args: const <String>['format', '.'],
        workingVirtualDir: '/workspace/board/cards/card_01',
      );
      expect(inPlaceErr, isNotNull);
      expect(inPlaceErr!.code, equals(SyscallErrorCode.eacces));
      expect(inPlaceErr.reason, equals('READ_ONLY_SUBPATH'));
    });
  });

  group('LlmRouter uncachedPromptTokens accounting [D-907]', () {
    Future<({QuotaConsumption usage, SyscallResult<Map<String, dynamic>> res})>
        runLlmCall(
      LlmUsageTelemetry telemetry, {
      List<LlmHook> hooks = const <LlmHook>[],
    }) async {
      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.localOllama: _fixedUsageLlmDriver(telemetry),
        },
      );
      final auditDir = _createTempDir('fm_wp2_llm_audit_');
      final redactor = SecretRedactor();
      final auditLogger = AuditLogger(
        workspaceHostRoot: auditDir.path,
        sessionId: 'sess_llm_test',
        redactor: redactor,
      );
      final processTable = KernelProcessTable.stage2();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        state: ProcessState.running,
        cspace: CapabilityTable.stage2LeadAgent(),
        namespace: VfsNamespace(workspaceHostRoot: auditDir.path),
        quota: const ResourceQuota(
          maxTotalTokens: 100000,
          maxUncachedPromptTokens: 100000,
        ),
        memory: VirtualContextMemory(
          sessionId: 'sess_llm_test',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);
      final capHandle = pcb.cspace.entries.first.handle;
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: auditDir.path,
        ),
        auditLogger: auditLogger,
        redactor: redactor,
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
          llmHooks: hooks,
        ),
      );
      final res = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capHandle,
          sessionId: 'sess_llm_test',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'local-ollama/gemma4:12b',
            'turnIndex': 0,
          },
        ),
      );
      return (usage: pcb.quotaUsage, res: res);
    }

    test('computes uncachedPromptTokens = promptTokens - cachedTokens', () async {
      final out = await runLlmCall(
        const LlmUsageTelemetry(
          promptTokens: 2000,
          completionTokens: 500,
          cachedTokens: 1200,
          costMicroUsd: 3000,
          durationMs: 10,
        ),
      );
      expect(out.res.ok, isTrue);
      expect(out.usage.totalTokensUsed, equals(2500));
      expect(out.usage.uncachedPromptTokensUsed, equals(800));
      expect(out.usage.costMicroUsdUsed, equals(3000));
      expect(
        (out.res.value!['usage'] as Map<String, dynamic>)['uncachedPromptTokens'],
        equals(800),
      );
    });

    test('clamps uncachedPromptTokens to 0 when cachedTokens > promptTokens', () async {
      final out = await runLlmCall(
        const LlmUsageTelemetry(
          promptTokens: 2000,
          completionTokens: 100,
          cachedTokens: 3000,
          durationMs: 10,
        ),
      );
      expect(out.res.ok, isTrue);
      expect(out.usage.uncachedPromptTokensUsed, equals(0));
      expect(
        (out.res.value!['usage'] as Map<String, dynamic>)['uncachedPromptTokens'],
        equals(0),
      );
    });

    test('treats negative cachedTokens as 0 and still records uncachedPromptTokens on LlmHookAfterBlock', () async {
      final out = await runLlmCall(
        const LlmUsageTelemetry(
          promptTokens: 1500,
          completionTokens: 200,
          cachedTokens: -50,
          costMicroUsd: 400,
          durationMs: 10,
        ),
        hooks: <LlmHook>[_BlockingAfterLlmHook()],
      );
      expect(out.res.ok, isFalse);
      expect(out.res.error!.reason, equals('HOOK_BLOCKED'));
      expect(out.usage.totalTokensUsed, equals(1700));
      expect(out.usage.uncachedPromptTokensUsed, equals(1500));
      expect(out.usage.costMicroUsdUsed, equals(400));
    });
  });

  group('[D-1506] STEP_LIMIT_REACHED & review discussionLog persistence compatibility',
      () {
    test('round-trips STEP_LIMIT_REACHED, AUTO_REVIEW_* diagnosticReason, and multi-line review findings in card.md and .json',
        () async {
      final botHome = _createTempDir('fm_wp2_d1506_md_');
      final modeARepo = _createTempDir('fm_wp2_d1506_json_');
      final botStore = BoardCardStore(agentHomeDir: botHome.path);
      final modeAStore = BoardCardStore(targetWorkspaceDir: modeARepo.path);

      final card = BoardCard(
        cardId: 'card_d1506_01',
        title: 'Checkpoint & Review Persistence',
        state: BoardCardState.needsInput,
        targetWorkspaceDir: modeARepo.path,
        workspaceRoot:
            p.join(modeARepo.path, '.agent_os', 'ws', 'card_card_d1506_01'),
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        implementedByPersonaIds: const <String>['implementer'],
        diagnosticReason: BoardCard.diagnosticAutoReviewDecisionPending,
        pendingInput: PendingInputPrompt(
          question:
              'エージェントループ上限に到達したため一時停止しました（途中成果物は保持されています）。確認後「続けて」で再開できます。',
          options: const <String>['続けて'],
          contextSummary: 'LeadAgent exceeded maxStepsPerTurn (3).',
          sessionKey: 'reviewer::card:card_d1506_01:review',
          escalationReason: PendingInputPrompt.reasonStepLimitReached,
          requestedAtUtc: '2026-12-10T09:10:00.000Z',
        ),
        discussionLog: const <BoardDiscussionEntry>[
          BoardDiscussionEntry(
            timestampUtc: '2026-12-10T09:05:00.000Z',
            actorType: 'system',
            actorId: 'implementer',
            eventKind: BoardDiscussionEntry.eventKindStepLimitPaused,
            fromState: 'in_progress',
            toState: 'needs_input',
            message: 'Paused at step limit (MAX_STEPS_EXCEEDED).',
          ),
          BoardDiscussionEntry(
            timestampUtc: '2026-12-10T09:06:00.000Z',
            actorType: 'human',
            actorId: 'human',
            eventKind: BoardDiscussionEntry.eventKindResumedContinue,
            fromState: 'needs_input',
            toState: 'in_progress',
            message: 'Continue remaining work.',
          ),
          BoardDiscussionEntry(
            timestampUtc: '2026-12-10T09:08:00.000Z',
            actorType: 'bot',
            actorId: 'reviewer',
            eventKind: BoardDiscussionEntry.eventKindReviewFindingsPending,
            fromState: 'review',
            toState: 'review',
            message: 'Review findings:\n- Check error handling\n- Add unit test',
          ),
          BoardDiscussionEntry(
            timestampUtc: '2026-12-10T09:09:00.000Z',
            actorType: 'human',
            actorId: 'human',
            eventKind: BoardDiscussionEntry.eventKindReviewRetriggered,
            fromState: 'review',
            toState: 'review',
            message: 'Manual automated review triggered for @reviewer.',
          ),
        ],
        createdAtUtc: '2026-12-10T09:00:00.000Z',
      );

      for (final store in <BoardCardStore>[botStore, modeAStore]) {
        final saveRes = await store.save(card);
        expect(saveRes.ok, isTrue, reason: '${saveRes.error}');
        final loadRes = await store.load(card.cardId);
        expect(loadRes.ok, isTrue, reason: '${loadRes.error}');
        final restored = loadRes.value!;
        expect(restored.pendingInput?.isStepLimitPause, isTrue);
        expect(
          restored.pendingInput?.sessionKey,
          equals('reviewer::card:card_d1506_01:review'),
        );
        expect(
          restored.diagnosticReason,
          equals(BoardCard.diagnosticAutoReviewDecisionPending),
        );
        expect(restored.discussionLog, hasLength(4));
        expect(
          restored.discussionLog[0].eventKind,
          equals(BoardDiscussionEntry.eventKindStepLimitPaused),
        );
        expect(
          restored.discussionLog[1].eventKind,
          equals(BoardDiscussionEntry.eventKindResumedContinue),
        );
        expect(
          restored.discussionLog[2].eventKind,
          equals(BoardDiscussionEntry.eventKindReviewFindingsPending),
        );
        expect(
          restored.discussionLog[2].message,
          contains('- Check error handling'),
        );
        expect(
          restored.discussionLog[3].eventKind,
          equals(BoardDiscussionEntry.eventKindReviewRetriggered),
        );
      }
    });
  });
}
