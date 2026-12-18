# 42. 詳細設計 — `sys_board_get` Read-Only カード詳細取得（42_spec_board_get_syscall.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **関連設計 ID**: `[D-2109]`〜`[D-2111]`（定義は `40_specification.md` §2.2）
- **関連 REQ**: `REQ-04`

---

## 1. 背景と既存契約の確認

- `packages/agent_kanban/lib/src/syscalls/board_syscall_descriptors.dart` の `sys_board_list` は一覧サマリのみを返し、`description` / `acceptanceCriteria` / `discussionLog` を含めない（`[D-2109]`）。
- `packages/agent_kanban/lib/src/syscalls/persona_board_syscalls.dart` の `personaBoardSyscallNames` は 6 種（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`）。単一カード詳細用 syscall は未定義。
- `packages/agent_kanban/lib/src/kanban_system_service.dart` の `buildCatalogEntries` は 6 種（上記 6 から `sys_ask_persona` を除く 5 + `sys_task_stack`）を `'svc:kanban'` に寄与し、`_withKanbanScope` は `sys_board_list` のみ `CapRight.read`、他を `CapRight.writeCow` に再スコープしている。
- `packages/agent_kernel/lib/src/io_payload_capper.dart` の `capStructuredPayload` は **トップレベル** の `textFields` に一致する String / List を検査する。ネストした `card` オブジェクト内のフィールドは cap 対象にならないため、`sys_board_get` の返却はトップレベルに本文系フィールドを配置する必要がある。
- `packages/agent_kernel/lib/src/syscall_gate.dart` の Stage 7 が `applyIoCap && cappedTextFields` で cap を適用し、Stage 8 が `redactor.redactJson` を全成功 payload に適用する。

---

## 2. 入出力契約（`[D-2109]`）

### 2.1 入力

| フィールド | 型 | 必須 | 既定 | 検証 |
| --- | --- | --- | --- | --- |
| `cardId` | string | ○ | — | 非空文字列（`reader.requireString`）。既存 `sys_board_update` と同様。不在は実行時 `ENOENT: CARD_NOT_FOUND` |
| `discussionLimit` | integer | — | `20` | `1..100`。範囲外・非整数は `EINVAL: INVALID_DISCUSSION_LIMIT` |

### 2.2 出力（トップレベル）

`resultSummaryBuilder` 用の要約は `{cardId, discussionCount, discussionTruncated}` など小さいものにする。完全結果は次のトップレベルオブジェクトを返す:

```json
{
  "cardId": "card_01",
  "title": "...",
  "state": "needs_input",
  "column": "blocked",
  "sortOrder": 1,
  "assigneePersonaId": "implementer",
  "reviewerPersonaId": "reviewer",
  "targetWorkspaceDir": "E:\\...",
  "parentTaskId": null,
  "hasConflicts": false,
  "conflictedFiles": [],
  "diagnosticReason": null,
  "dependsOnCardIds": [],
  "unmetDependencyCardIds": [],
  "integrationStatus": "not_integrated",
  "integratedCommitId": null,
  "integrationMergeChangeId": null,
  "finalizerCommitId": null,
  "squashedChangeId": null,
  "squashedCommitId": null,
  "workspaceArchived": false,
  "description": "...",
  "acceptanceCriteria": "...",
  "discussionLog": [
    { "timestampUtc": "...", "actorType": "human", "actorId": "human", "eventKind": "transition", "fromState": "backlog", "toState": "ready", "message": "..." }
  ],
  "discussionTotalCount": 42,
  "discussionTruncated": true,
  "pendingInput": null,
  "originChatContextId": "chat:direct:default",
  "originPersonaId": "default"
}
```

- `discussionLog` はカードの `discussionLog` の末尾 `discussionLimit` 件を古い順のまま返す（`List<BoardDiscussionEntry>` の順序を維持）。
- `discussionTotalCount` は全件数、`discussionTruncated` は `discussionTotalCount > discussionLimit`。
- サマリ項目は `sys_board_list` の項目と同一名称・同一意味とする（`unmetDependencyCardIds` は `coordinator.ledger.unmetDependencyCardIds(cardId)`）。
- `pendingInput` / `originChatContextId` / `originPersonaId` は `BoardCard.toJson()` に含まれる値をそのまま返す（null の場合は null）。

### 2.3 エラー

| 条件 | Code | Reason | Message 例 |
| --- | --- | --- | --- |
| `cardId` 不在 | `ENOENT` | `CARD_NOT_FOUND` | `Board card "<id>" was not found.` |
| `discussionLimit` 範囲外/非整数 | `EINVAL` | `INVALID_DISCUSSION_LIMIT` | `Argument "discussionLimit" must be an integer between 1 and 100.` |
| `cardId` 非文字列/空 | `EINVAL` | `INVALID_ARGS` / `INVALID_CARD_ID` | 既存 `reader.requireString` の規約に従う |
| 実行基盤なし | `EIO` | `BOARD_COORDINATOR_UNAVAILABLE` | 既存 `missingCoordinatorError` |

---

## 3. 権限・カタログ・表示記述子（`[D-2110]`）

- 直接定義（`buildBoardSyscallDefinitions`）:
  - `name: sysBoardGetName`（定数 `'sys_board_get'` を `board_syscall_descriptors.dart` に追加し、`persona_board_syscalls.dart` で re-export）。
  - `kind: 'read'`, `requiredRight: CapRight.llmInfer`, `requiredScope: 'svc:kanban'`（`sys_board_list` と同型。`KanbanSystemService` の `_withKanbanScope` が実際のマウント時に `CapRight.read` へ再スコープする）。
  - `applyIoCap: true`, `cappedTextFields: const <String>['description', 'acceptanceCriteria', 'discussionLog']`。
  - `extendedBoardGuard.wrap(...)` を適用し、Ring 3 拒否・consult 拒否・Bot モード必須・Task Phase 必須を既存 3 拡張 syscall と同一にする。
  - `evaluatePolicy: (_, _) async => RingDecision.allow`（既存ボード syscall と同じ）。
  - `resultSummaryBuilder: {cardId, discussionCount, discussionTruncated}`。
- `personaBoardSyscallNames` に `sysBoardGetName` を追加（6 → 7）。
- `buildExtendedBoardToolSchemas` に `sys_board_get` スキーマを追加（`cardId` 必須、`discussionLimit` 任意 1..100 既定 20 の説明）。コメントの「3 extended」「6 schemas」等を実数に更新。
- `KanbanSystemService.buildCatalogEntries`:
  - `boardEntry(name: sysBoardGetName, right: CapRight.read, opensPassGate: false)` を追加。
  - `_withKanbanScope` の `right` 判定を `def.name == sysBoardListName || def.name == sysBoardGetName` のとき `CapRight.read`、それ以外 `CapRight.writeCow` にする。
  - コメント「six」「other five」を 7 / 6 等の実数へ更新。
- `KanbanSystemService.syscallDisplayDescriptors` に `sys_board_get`（`kind: 'read'`, `formatTitle: (args) => 'Get board card ${args['cardId'] ?? ''}'.trim()`）を追加。
- `no_kanban_mount_and_mock_service_test.dart` の `_kanbanSyscallNames` / 直接 syscall 配列を 7 種へ、`acp_rpc_router_and_syscall_catalog_test.dart` の `kanbanNames` / `kanbanDescriptors` 件数（6 → 7）を更新する。`agent_kernel` のコア `SyscallCatalog.coreEntries`（45 件）と `kAcpSyscallCatalog`（44 件）は変更しない（`sys_board_get` はマウント時のみ寄与）。

---

## 4. 秘密マスク・I/O Cap（`[D-2111]`）

- ハンドラ内で返却値を構築する際、`coordinator.store.redactor`（`BoardCardStore.redactor`）を用いて文字列フィールド（少なくとも `title`, `description`, `acceptanceCriteria`, `diagnosticReason`, `discussionLog[].message`）を `redactString` する。これにより `SyscallGate` を通さない直接ハンドラ単体テストでも秘密が露出しない。
- `SyscallGate` Stage 8 の `redactor.redactJson(result.value!)` は既存どおり全成功 payload に適用される。
- `applyIoCap: true` ＋ `cappedTextFields: ['description', 'acceptanceCriteria', 'discussionLog']` を設定する。Kernel の Stage 7 `capStructuredPayload` が:
  - `description` / `acceptanceCriteria` が上限（既定 16,384 bytes / 200 lines）を超える場合、先頭・末尾を残して省略し、トップレベルに `truncated: true`、`originalLines`、`originalBytes`、`omittedLines`、`omittedBytes`、`spillPath`（利用可能時）を付与する。
  - `discussionLog`（List）が上限を超える場合、先頭・末尾の項目を残して `capNotice`（`... [KERNEL I/O CAP: omitted N items ...]`）、`originalCount`、`omittedCount` 等をトップレベルに付与する。
  - `discussionTruncated` は discussionLimit による件数制限のフラグであり、I/O Cap の `truncated` とは独立に返す。
- 秘密マスクは cap の前後どちらでも最終的に Stage 8 で適用されるが、ハンドラ内マスクを先に行い、cap 後に秘密が断片化して残らないようにする（ハンドラ内マスク → Stage 7 cap → Stage 8 redact の順）。

---

## 5. ドキュメント・スキル同期

- `packages/agent_kanban/lib/src/kanban_system_service.dart` の `kGroupChatHint` を更新し、`sys_board_get` でカード本文・受入条件・議論ログを確認できることを明記する（例: `'You may also manage Kanban cards via sys_board_* / sys_dispatch_card. Use sys_board_get(cardId) to read a card description, acceptanceCriteria, and recent discussionLog.'`）。
- `misc/skills/ao-dev-kanban/SKILL.md` の該当箇所（`sys_board_list` で盤面確認する手順など）に「カード本文・受入条件・議論ログの確認には `sys_board_get` を使う」を追記する。
- `docs/feature.md` のカンバン syscall 列挙へ `sys_board_get` を追加し、`docs/architect.md` の Kanban 寄与 syscall 数（6 → 7）と列挙を更新する。
- `docs/ref_app.md` には必要に応じてカード詳細参照の説明を追記する（UI 変更が主ではないが、API/ツール一覧の整合を取る）。
- 新規チートシート（例: `docs/cheatsheet/kanban_dispatch_and_chat_session_ops.md`）に、実測した契約・落とし穴（top-level `cappedTextFields`、`extendedBoardGuard`、`_withKanbanScope` の read 再スコープ、テスト件数更新箇所）を記録し、`docs/cheatsheet/index.md` に 1 行追加する（`[D-2119]`）。

---

## 6. テスト計画（`REQ-04`）

| ケース | 期待 | テスト配置（案） |
| --- | --- | --- |
| `sys_board_get` 正常（`description`/`acceptanceCriteria`/`discussionLog` あり） | サマリ全項目＋本文＋直近ログ＋`discussionTotalCount` / `discussionTruncated=false` | `packages/agent_kanban/test/persona_board_syscalls_dependencies_test.dart` または新規 `sys_board_get_test.dart` |
| `discussionLog` が limit 超過（例: 30 件、`discussionLimit` 既定 20） | 末尾 20 件、`discussionTotalCount=30`、`discussionTruncated=true` | 同上 |
| `discussionLimit=1` / `100` / `0` / `101` / 非整数 | 1・100 成功、0・101・非整数は `EINVAL: INVALID_DISCUSSION_LIMIT` | 同上 |
| 不在 cardId | `ENOENT: CARD_NOT_FOUND` | 同上 |
| 秘密マーカー入りカード（`sk-...` 等） | 返却 JSON に生秘密が現れず `<REDACTED>` 等になる | 同上（`SecretRedactor` 登録） |
| `applyIoCap` / `cappedTextFields` 設定 | 定義の `applyIoCap == true`、`cappedTextFields` が 3 字段、大きな description が SyscallGate 経由で `truncated: true` ＋ `capNotice`/省略情報 | 同上 + `SyscallGate` テスト |
| Ring 3 / consult / 非 Bot モード | `EPERM: RING3_SYSCALL_DENIED` / `EPERM: CONSULT_MUTATION_DENIED` / `EPERM` 等の既存ガードエラー | 同上 |
| `KanbanSystemService` カタログ | `buildCatalogEntries` が 7 件になり、`sys_board_get` が `CapRight.read` / `allowedInGroupChat: true` / `opensPassGateOnMutation: false` で含まれる。`_withKanbanScope` の read 集合が `{sys_board_list, sys_board_get}` になる。表示記述子が 7 件・`kind: 'read'`・`formatTitle` が `cardId` を含む | `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`（6→7・read 集合更新を WP-1B 所有で実施）+ `agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`（WP-4） |
| `--no-kanban` 非マウント | `sys_board_get` は `UNKNOWN_SYSCALL`、Segment 0 に漏れない | `packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` |
| スキーマ・定義数 | `personaBoardSyscallNames` 7 件、`buildPersonaBoardToolSchemas(includeExtendedBoardTools: true)` 7 件、既存の `sys_board_list` 等の回帰なし | `packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart` / `kanban_ledger_and_chat_bridge_test.dart` |
| E2 | 実 daemon の Bot セッションから `sys_board_get` で UI 入力の説明・受入条件が取得できる | 既存 E2E または手動観測（`REQ-08`） |
