import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

VirtualContextMemory _buildMemory() {
  return VirtualContextMemory(
    sessionId: 'sess-fmt-1',
    systemInstruction: PinnedSystemInstruction(
      instruction: 'System prompt.',
      tools: <SyscallToolSchema>[
        SyscallToolSchema(
          name: 'sys_read_lines',
          description: 'Read file lines.',
          parametersJsonSchema: const <String, dynamic>{'type': 'object'},
        ),
      ],
    ),
  );
}

void main() {
  group('ContextPageDirectoryFormatter [D-1904]', () {
    test('buildPageStub formats workspaceFile, skillFile, vcsSnapshot, and null-meta fallback deterministically', () {
      final filePage = ContextPage(
        pageId: 'pg_0001',
        kind: PageKind.fileView,
        segmentIndex: 1,
        historyTurnIndex: 0,
        createdAtTurn: 1,
        lastReferencedTurn: 1,
        dirty: false,
        estimatedTokens: 300,
        originalTokens: 450,
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/a.dart'},
          virtualPath: '/workspace/a.dart',
          startLine: 10,
          endLine: 50,
          readSha256: '0123456789abcdef9999',
        ),
      );
      expect(
        ContextPageDirectoryFormatter.buildPageStub(filePage),
        '[PageOut pg_0001: /workspace/a.dart (L10-50, sha256: 0123456789ab, orig: 450 tokens) '
        '— Evicted clean page. Call sys_mem_pagein({"pageId":"pg_0001"}) or sys_read_lines to reload.]',
      );

      final vcsPage = ContextPage(
        pageId: 'pg_0002',
        kind: PageKind.vcsView,
        segmentIndex: 1,
        historyTurnIndex: 1,
        createdAtTurn: 1,
        lastReferencedTurn: 1,
        dirty: false,
        estimatedTokens: 200,
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.vcsSnapshot,
          syscallName: 'sys_grep',
          replayArgs: const <String, dynamic>{
            'pattern': 'foo',
            'limit': 20,
            'unused': null,
          },
          readCommitId: 'abcdef1234567890',
        ),
      );
      expect(
        ContextPageDirectoryFormatter.buildPageStub(vcsPage),
        '[PageOut pg_0002: sys_grep(limit=20, pattern="foo", commit: abcdef123456, orig: 200 tokens) '
        '— Evicted clean page. Call sys_mem_pagein({"pageId":"pg_0002"}) or re-run syscall to reload.]',
      );

      final noMetaPage = ContextPage(
        pageId: 'pg_0003',
        kind: PageKind.fileView,
        segmentIndex: 1,
        createdAtTurn: 1,
        lastReferencedTurn: 1,
        dirty: false,
        estimatedTokens: 100,
      );
      expect(
        ContextPageDirectoryFormatter.buildPageStub(noMetaPage),
        '[PageOut pg_0003: orig: 100 tokens — Evicted clean page.]',
      );
    });

    test('renderPageDirectorySummary returns null when all clean pages are resident and fresh, and lists evicted/stale/deleted pages', () {
      final memory = _buildMemory();
      memory.appendUserTurn('read files');
      final page1 = memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'c1',
          toolName: 'sys_read_lines',
          content: 'line 1',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/a.dart'},
          virtualPath: '/workspace/a.dart',
          startLine: 1,
          endLine: 10,
          readSha256: 'aaaa1111bbbb2222',
        ),
      );
      final page2 = memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'c2',
          toolName: 'sys_read_lines',
          content: 'line 2',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/b.dart'},
          virtualPath: '/workspace/b.dart',
          readSha256: 'cccc3333dddd4444',
        ),
      );

      expect(
        ContextPageDirectoryFormatter.renderPageDirectorySummary(
          memory.pageTable,
        ),
        isNull,
      );

      page1.resident = false;
      page2.freshness = PageFreshnessStatus.deleted;

      final summary = ContextPageDirectoryFormatter.renderPageDirectorySummary(
        memory.pageTable,
      );
      expect(summary, isNotNull);
      expect(summary, startsWith('[Context Page Directory]\n'));
      expect(
        summary,
        contains(
          '- ${page1.pageId}: /workspace/a.dart (L1-10) [EVICTED | FRESH — reload with sys_mem_pagein({"pageId":"${page1.pageId}"})]',
        ),
      );
      expect(
        summary,
        contains(
          '- ${page2.pageId}: /workspace/b.dart [RESIDENT | STALE: DELETED — source no longer exists]',
        ),
      );
    });

    test('buildPendingPageDirectoryDelta is side-effect free until commitNotifiedPageDirectoryStates and prunes recovered pages', () {
      final memory = _buildMemory();
      memory.appendUserTurn('inspect');
      final page = memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'c1',
          toolName: 'sys_read_lines',
          content: 'content',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/x.dart'},
          virtualPath: '/workspace/x.dart',
          readSha256: '1234567890abcdef',
        ),
      );

      page.freshness = PageFreshnessStatus.stale;

      // Calling buildPendingPageDirectoryDelta does NOT mutate notified state (Case A rollback safety).
      final delta1 = ContextPageDirectoryFormatter.buildPendingPageDirectoryDelta(
        memory,
      );
      expect(delta1, isNotNull);
      expect(delta1!.text, startsWith('[Context Page Directory Update]\n'));
      expect(memory.notifiedPageDirectoryStates, isEmpty);

      // Calling again before commit still returns the same delta.
      final delta1Repeat =
          ContextPageDirectoryFormatter.buildPendingPageDirectoryDelta(memory);
      expect(delta1Repeat, isNotNull);
      expect(delta1Repeat!.text, delta1.text);

      // Commit marks it notified; subsequent delta is null.
      ContextPageDirectoryFormatter.commitNotifiedPageDirectoryStates(
        memory,
        delta1.nextStates,
      );
      expect(memory.notifiedPageDirectoryStates, contains(page.pageId));
      expect(
        ContextPageDirectoryFormatter.buildPendingPageDirectoryDelta(memory),
        isNull,
      );

      // Recovering to resident+fresh and pruning clears the notified entry, so a future stale event re-notifies.
      page.freshness = PageFreshnessStatus.fresh;
      ContextPageDirectoryFormatter.pruneRecoveredNotifiedPageStates(memory);
      expect(memory.notifiedPageDirectoryStates, isEmpty);

      page.freshness = PageFreshnessStatus.stale;
      final delta2 = ContextPageDirectoryFormatter.buildPendingPageDirectoryDelta(
        memory,
      );
      expect(delta2, isNotNull);
      expect(delta2!.nextStates[page.pageId]?.freshness, PageFreshnessStatus.stale);
    });
  });
}
