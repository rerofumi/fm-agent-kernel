# 50_review_notes — 独立計画レビュー所見・対応履歴（`plan_20261217_lib_refactoring`）

## 1. 初回独立計画準備完了レビュー（`PT-04` / 対象版: 初回計画版 `r1` 候補）

### 1.1 レビュー実施概要
- **担当役 / 作業 ID**: `fm-dev-reviewer`（Lv.3 独立計画レビュー担当） / `PT-04`
- **基準ソース版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`（`packages/**`・`misc/skills/**` 未コミット変更 `0` 件、既存自動テスト `151` ファイル）
- **対象プラン・区分・指摘対応モード**: `docs/plan_20261217_lib_refactoring/` / `Full` / 通常モード（`Critical`・`Must-fix` が進行阻害条件、`Suggest` は任意改善）
- **今回のレビューゴール**:
  - 合意されたリファクタリング 4 目標（①GodClass 解体、②デザインパターン集約、③高頻度変更箇所の整理、④外部挙動不変＆全テスト合格）および Wave 1〜5 段階方針に沿って、次工程 `fm-dev-implement`（`WP-1A`〜`WP-6` の段階的実装）へ安全に着手できる状態かを実コード・実テスト・`mise.toml` と独立突合して判定する。
- **確認した計画文書一式（全 10 文書）**:
  1. `docs/plan_20261217_lib_refactoring/10_claim.md`
  2. `docs/plan_20261217_lib_refactoring/20_app_requirement.md`
  3. `docs/plan_20261217_lib_refactoring/30_requirement.md`
  4. `docs/plan_20261217_lib_refactoring/40_specification.md`
  5. `docs/plan_20261217_lib_refactoring/41_work_packages.md`
  6. `docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md`
  7. `docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md`
  8. `docs/plan_20261217_lib_refactoring/42_spec_wave3_4_runtime_ledger_and_catalog.md`
  9. `docs/plan_20261217_lib_refactoring/42_spec_wave5_acp_cli_and_workbench.md`
  10. `docs/plan_20261217_lib_refactoring/env_manifest.md`
- **独立突合した実コード・実テスト・設定範囲**:
  - ルート `pubspec.yaml`、`mise.toml`
  - 全 7 パッケージの公開バレル全 12 ファイル（`packages/*/lib/*.dart`）、パッケージ間 `lib/src/` 参照（`0` 件）、および全 151 テストファイル中の `lib/src/` 直接 import（11 テストファイル・25 import 文・17 パス）
  - 純粋性・セキュリティ検査テスト：`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` & AOT 3-Binary Standalone）、`packages/agent_workbench/test/kanban_workbench_ui_test.dart`、`packages/agent_workbench/test/kanban_unit_and_security_test.dart`
  - 各 Wave 対象実コード：`packages/agent_kernel/lib/src/{quota.dart,context_memory.dart,vfs_namespace.dart,syscall_gate.dart,memory/page_types.dart,memory/context_pager.dart}`、`packages/agent_domain/lib/src/board_card.dart`、`packages/agent_drivers/lib/src/{board/board_card_markdown_codec.dart,board/board_card_store.dart,jj/jj_workspace_ops.dart,jj/jj_mainline_merge_ops.dart,llm/gemini_driver.dart,llm/openai_driver.dart}`、`packages/agent_runtime/lib/src/{board/workspace_task_ledger.dart,board/persona_board_syscalls.dart,bootstrap/bootstrap_config.dart,process_syscalls.dart,process_runner.dart}`、`packages/agent_acp/lib/src/{acp_server.dart,server/acp_rpc_params.dart,cli/cli_mode_and_session_state.dart,cli/cli_bot_persona_workspace_commands.dart}`、`packages/agent_acp/test/acp_rpc_params_test.dart`、`packages/agent_workbench/lib/src/{kanban_acp_bridge.dart,kanban_acp_bridge_renewal.dart,kanban_server.dart}`

---

### 1.2 総合準備完了判定と重点観点の確認結果サマリ

- **総合準備完了判定**: **`not_ready`**
  - **集計**: `Critical` **0 件** / `Must-fix` **3 件**（`RV-001`, `RV-002`, `RV-003`） / `Suggest` **3 件**（`RV-004`, `RV-005`, `RV-006`） / 未確認事項 **0 件**
  - **判定理由**: Wave 1〜5 のアーキテクチャ構成、ID 一意性、ロック階層・トランザクション設計、純粋性ガード対策、および並列 WP 間の排他ファイル所有権は極めて高品質に設計されているが、`42_spec_wave1`（`[D-1902]`, `[D-1906]`）および `42_spec_wave2`（`[D-1912]`）の 3 箇所に**実コードおよび既存単体テストと直接矛盾する非実在フィールド／状態名／エラーコード／共有リーダ契約**が含まれており、そのまま実装 subagent が仕様書どおりに実装すると既存仕様・既存テスト（`REQ-01`, `REQ-03`, `REQ-05`, `REQ-08`, `REQ-10`）を破壊するため、実装開始前に当該 3 箇所の設計書記述を実コード仕様へ整合させる必要がある。

#### 重点観点別の独立検証結果（成立確認済み事項）
1. **要求整合・ID 一意性・`.planworks` 非残存**:
   - 利用者の 4 目標および合意 `C1`・`C2` は `REQ-01`〜`REQ-10`（全 10 件 `今回実装`）→ `[D-1901]`〜`[D-1925]`（全 25 件、既存コード内の `D-19xx` 重複 `0` 件）→ `WP-1A`〜`WP-6`（全 13 件）へ漏れ・重複・欠番なく対応している。合意のない新規性能数値ゲートや機械的行数上限ゲートも設けられていない。`10`〜`42` および `env_manifest.md` 内の `.planworks` 残存参照は `0` 件。
2. **互換マトリクスとプロトコル／ルート網羅性**:
   - 公開バレル全 12 本、パッケージ間 `lib/src/` import `0` 件、テスト直接参照 17 `lib/src/` パス（11 テストファイル・25 import 文）、`41_work_packages.md` 記載の全既存テストパス、`mise.toml` の全タスク名（`analyze`, `web:check`, `test`, `check`, `build`）が実在コードと 100% 一致している。
   - `[D-1901]` の `AcpMethods`（標準 6 + `_fm_agent_os/*` 50 = 56 メソッド）・`AcpNotifications`（標準 2 + `_fm_agent_os/*` 8 = 10 通知）、`[D-1914]` の `WorkspaceTaskLedger` 全公開メンバ、`[D-1923]` の `KanbanAcpBridge`（旧 `extension KanbanAcpBridgeRenewalRpc` 全 24 メソッドを含む。リポジトリ全体で `KanbanAcpBridgeRenewalRpc` 明示型参照は `0` 件のため本体メソッド統合で 100% 互換）、`[D-1924]` の `KanbanServer` 全 50 HTTP ルート（GET 10 + POST 40）が 1 件の漏れもなく網羅されている。
3. **代表シナリオ・反例・失敗時／状態失効後の振る舞い**:
   - `LedgerTransaction`（`store.save` 失敗時メモリ非汚染・`_cardMutex` 解放後 FIFO 配信・コールバック内再入デッドロック防止）、単方向ロック階層 `L0 -> L1 (_cardMutex) -> L2 (JjDriver._mutex) -> L3 (JjCliRunner)`、`AuditedApprovalExecutor`（承認待機前ロック非保持＋承認後 Stale 再検証 `ECONFLICT: PLAN_SQUASH_STALE_STATE`）、アイドル退避セッション JSONL 復元＋`AcpEventMapper`/`AcpApprovalHandler` 再結線、Gemini 明示キャッシュ 404/400・OpenAI 暗号化推論 400 の各 1 回フォールバックと `LlmChatSyscallExecutor` の `try/finally` Case A ロールバック＋単一終端 `LlmIoAuditRecord` 出力、および `WP-6` の旧 AOT `.exe` 失効更新順序（`mise run check` → `mise run build` → `stage3_architecture_and_purity_test.dart`）に論理破綻や反例はない。
4. **Stage 3 純粋性・セキュリティ静的検査ガード（`E3-1`〜`E3-5` & Workbench/Wire テスト）**:
   - `vfs_namespace.dart` 単一 `dart:io` 境界（`vfs/*.dart` への `caseInsensitive` 注入による純 Dart 化）、`child_isolate_bootstrap.dart` / `sub_agent_worker.dart` 無変更維持（`JjDriver` / `jj_driver` 0 件）、`jj_driver.dart` 単一 `final AsyncMutex _mutex` 宣言、CLI 分割ファイルの `packages/agent_acp/lib/src/cli/` 配下強制（`E3-3` 非 CLI `stdout` 0 件 & `E3-5` 必須 4 ファイル維持）、`packages/agent_workbench/lib/` 配下の `kanban_ui_*` 単一ファイル制約（`src/bridge/*`・`src/server/*` 命名により抵触ゼロ）、`kanban_server.dart` の `InternetAddress.loopbackIPv4` 直接保持、禁止バックドア語不在のすべてがテスト実装（`stage3_architecture_and_purity_test.dart`, `kanban_workbench_ui_test.dart`, `kanban_unit_and_security_test.dart`）の正規表現・走査条件を満たしている。
5. **並列 WP 間の排他ファイル所有権**:
   - Wave 1（`WP-1A` / `WP-1B` / `WP-1C`）、Wave 2（`WP-2A`: `lib/llm_drivers.dart` + `lib/src/llm/**` vs `WP-2B`: `lib/{agent,fs_jj,skill}_drivers.dart` + 非 LLM `lib/src/**` — `agent_drivers.dart` が既に `export 'llm_drivers.dart';` を持つことを実コードで確認済み）、Wave 5（`WP-5A`: Server/EventMapper + `lib/agent_acp.dart` vs `WP-5B`: `lib/src/cli/**` のみ vs `WP-5C`: `packages/agent_workbench/**` — `src/cli/` と `src/server/` 間の相互 import が `0` 件であることを実コードで確認済み）のすべてにおいて、編集対象ファイルの衝突・未割当隙間は **厳密に 0 件** である。

#### 進められる範囲と開始条件
- **`Must-fix` 3 件（`RV-001`〜`RV-003`）の計画文書改訂後に即時並列開始可能な範囲**:
  - Wave 1 の `WP-1A`, `WP-1B`, `WP-1C`（3 並列）から `WP-6` まで、`41_work_packages.md` §2・§6 の依存 DAG どおりに段階実装を進められる（なお `WP-1B`、Wave 3 `WP-3A`/`WP-3B`、Wave 4 `WP-4A`/`WP-4B`、Wave 5 `WP-5B`/`WP-5C`、`WP-6` の設計構造自体は現状で実コードと完全整合している）。

---

### 1.3 進行を妨げる不足・矛盾（`Must-fix`: 3 件）

#### `RV-001` [`Must-fix`] `[D-1906]` における `BoardCardState`・`BoardStateMachine`・`BoardCard` の非実在状態／フィールド／エラー理由コード混入
```text
所見ID: RV-001
分類 / 指摘レベル / 対象版 / 対象箇所:
  進行を妨げる矛盾 / Must-fix / r1 候補 /
  - docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"### [D-1906]" (§4 ②・③)
  - docs/plan_20261217_lib_refactoring/41_work_packages.md:"#### `WP-1C`" ("全 64 名前付きパラメータ（21 個の `clear*` フラグ含む）")
  - docs/plan_20261217_lib_refactoring/40_specification.md:"## 4. 適用デザインパターンと 4 大拡張ホットスポット解消サマリ" ("64 引数 `copyWith`")
Evidence class / Evidence:
  E3 /
  - docs/plan_20261217_lib_refactoring/30_requirement.md:"| `REQ-03` |"
  - packages/agent_domain/lib/src/board_card.dart:"enum BoardCardState {"
  - packages/agent_domain/lib/src/board_card.dart:"class AoDevCardHeader {"
  - packages/agent_domain/lib/src/board_card.dart:"BoardCard copyWith({"
  - packages/agent_domain/lib/src/board_card.dart:"class BoardStateMachine {"
未実施・未解決（観測した不一致）:
  `42_spec_wave1` §4 `[D-1906]` の分割仕様記述に、現行 `board_card.dart` と異なる以下の非実在仕様が記載されている。
  1. `BoardCardState`: 設計書 ②-1 表に「旧 4 列エイリアス（`'todo'` → `ready`, `'blocked'` → `escalated`）」とあるが、実コードに `BoardCardState.escalated` は存在せず（全 10 状態: `backlog, ready, inProgress, review, done, needsInput, blocked, conflict, paused, failed`）、旧エイリアスは `'todo' -> BoardCardState.backlog` および `'running' -> BoardCardState.inProgress` である。
  2. `BoardStateMachine`:
     - 設計書 ②-3 に「既存の公開静的メソッド（`allowedTargets`, `isTransitionAllowed`, `evaluateTransition`）」とあるが、実在の公開静的メソッドは `parseStateOrError` と `evaluateTransition` の 2 本のみである。
     - 6 段階ガード仕様に非実在の状態・フィールド・エラーコード（`EINVAL` 自己遷移、`BoardCardState.escalated`、`approvedBy`、`approvedAtUtc`、`pendingPrompt`、`CARD_INTEGRATION_CONFLICT_UNRESOLVED`、`REVIEW_SOD_VIOLATION`［`actorType == bot` 一律拒否］、`REWORK_COMMENT_REQUIRED`、`reworkCount + 1 > budget.maxReworks`、`budget.maxReplans`）が書かれている。実コードは①自己遷移は `ECONFLICT: INVALID_BOARD_TRANSITION`、②`toState == done` の遷移元は人間 `_humanAllowedDoneSourceStates` / Bot・System `review` / `card.isPostApprovalIntegrationEscalation && (human || system)`、未解決競合は `ECONFLICT: CARD_HAS_CONFLICTS`、Bot は `review -> done` を承認可能で `card.hasImplementer(botPersonaId)` の自己承認時のみ `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`、クリア対象は `clearPendingInput: true` と条件付き `clearDiagnosticReason`、③差し戻し空コメントは `EINVAL: EMPTY_REWORK_COMMENT`、上限は `card.reworkCount + 1 >= card.maxReworks` で `BoardCardState.needsInput`（`MAX_REWORKS_EXCEEDED`）へ昇格、④再計画上限は `isReplanBlocker && toState == BoardCardState.blocked` かつ `card.replanCount + 1 >= card.maxReplans` で `BoardCardState.needsInput`（`MAX_REPLANS_EXCEEDED`）へ昇格である。
  3. `AoDevCardHeader` / `CardBudget` / `BoardCard`:
     - `AoDevCardHeader` は `Plan: <planDir> | Kind: <kind>` 解析クラス（`parse`, `normalizePlanDir`）であり `formatTitle` は存在しない。`CardBudget` に `defaultStandard` は存在しない。
     - `BoardCard.validateCardId` は `[a-zA-Z0-9_-]{1,48}`（`StackedTaskRegistry.validTaskIdPattern`）であり、`BoardCard.copyWith` は既に `_boardCardUnset` sentinel を持つ 62 名前付き引数（変更可能 42 フィールド + 20 個の `clear*` フラグ）である。
次の作業への影響:
  `WP-1C` の実装担当が `[D-1906]` の記述どおりに `BoardCardState.tryParse` や `BoardStateMachine.evaluateTransition` を実装すると、カンバン状態遷移・職務分掌（SoD）・上限エスカレーション・永続カード復元の既存挙動が変化し、`REQ-03` および `REQ-10`（外部挙動・全テスト不変）に違反する。
対応候補 / 解消を確認する方法:
  `42_spec_wave1` §4 `[D-1906]` の列挙値・エイリアス・公開静的メソッド名・ガードパイプライン条件・エラー理由コード・ID パターン、および `41_work_packages.md` `WP-1C` / `40_specification.md` §4 の `copyWith` 引数数（62 引数 / 20 `clear*`）を実コード `packages/agent_domain/lib/src/board_card.dart` に一致させる。改訂文書の該当節と `board_card.dart` の再突合で解消を確認する。
```

#### `RV-002` [`Must-fix`] `[D-1912]` における `BoardCardFrontmatterSchema` / `BoardCardMarkdownCodec` の非実在キー列挙・クォート規則・公開シグネチャ不一致
```text
所見ID: RV-002
分類 / 指摘レベル / 対象版 / 対象箇所:
  進行を妨げる矛盾 / Must-fix / r1 候補 /
  - docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md:"### [D-1912]" (§3 ①・②・③)
Evidence class / Evidence:
  E3 /
  - docs/plan_20261217_lib_refactoring/30_requirement.md:"| `REQ-05` |"
  - packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart:"final class BoardCardMarkdownCodec {"
  - packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart:"static String encode("
  - packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart:"static BoardCard decode(String rawContent)"
  - packages/agent_drivers/lib/src/board/board_card_store.dart:"final redacted = BoardCardMarkdownCodec.redactCard("
未実施・未解決（観測した不一致）:
  `42_spec_wave2` §3 `[D-1912]` が前提としている `card.md` スキーマおよび `BoardCardMarkdownCodec` API が実コードと食い違っている。
  1. フロントマターキー一覧と `schemaVersion` 先頭行:
     `orderedFields` コメントに非実在キー（`id`, `jjWorkspaceName`, `jjChangeId`, `pendingPrompt`, `blockedReason`, `approvedBy`, `approvedAtUtc`, `planTag`, `cardKey`, `planDocDir`, `targetReqIds`, `targetWpIds`, `integratedMainlineChangeId`, `integratedMainlineCommitId`, `conflictFiles`, `diagnosticCode`, `diagnosticSummary`, `diagnosticSuggestedAction`, `diagnosticUpdatedAtUtc`, `kind`, `parentEpicId`, `githubIssueNumber`, `prUrl`, `reviewVerdict`, `archived`）が列挙されている。実際の `card.md` は先頭固定ヘッダ `schemaVersion: 1`（`BoardCard.toJson()` 外の Codec 固有行、`decode` でバージョン検証）に続き、実在 40 キー（`cardId, title, state, sortOrder, originChatContextId, originPersonaId, decomposedFromCardId, parentTaskId, targetWorkspaceDir, workspaceName, workspaceRoot, baseChangeId, workingChangeId, commitId, lastSyncedOpId, hasConflicts, conflictedFiles, assigneePersonaId, reviewerPersonaId, implementedByPersonaIds, assignedModel, assigned_reasoning_effort, reworkCount, maxReworks, replanCount, maxReplans, budget, pendingInput, diagnosticReason, dependsOnCardIds, integrationStatus, integratedCommitId, integrationMergeChangeId, finalizerChangeId, finalizerCommitId, squashedChangeId, squashedCommitId, integratedAtUtc, integratedBy, integrationOpId, workspaceArchived, createdAtUtc, updatedAtUtc`）を厳密な順序で出力している。
  2. `assigned_reasoning_effort` のクォート形式:
     設計書では `nullableWireToken`（`null` or bare wire token, e.g. `assigned_reasoning_effort`）と定義されているが、実コード（`_yamlNullableScalar(safe.assignedReasoningEffort?.wireValue)`）は非 `null` 時にダブルクォート付き文字列（例: `assigned_reasoning_effort: "high"`）を出力しており、bare token なのは `state` と `integrationStatus` の 2 キーのみである。クォートなしに変えると byte-for-byte 出力一致条件に違反する。
  3. 本文見出し・公開メソッドシグネチャ・秘密マスク対象:
     - 第 3 セクション見出しは `## Discussion Log` ではなく `## Discussion Timeline`（HTML コメントマーカーのみ `discussion_log`）。
     - 公開シグネチャは `decode(String rawContent)`（`expectedCardId` 引数なし、かつ既に `BoardCard.fromJson(merged)` へ委譲済み）および `redactCard(BoardCard card, {SecretRedactor? redactor})`（名前付きオプション引数：`BoardCardStore.save` が `redactor: redactor` で呼び出し中）である。
     - `redactCard` の実在マスク対象は `title`, `pendingInput`（`question`, `options`, `contextSummary`）, `diagnosticReason`, `description`, `acceptanceCriteria`, `discussionLog[].message`, `originChatContextId`, `originPersonaId`, `decomposedFromCardId`, `integratedBy` である。
次の作業への影響:
  `WP-2B` で `[D-1912]` の記述どおり実装すると、`BoardCardStore` の呼び出しシグネチャ破壊、`card.md` 永続出力フォーマット非互換、および `origin*` / `integratedBy` 等のマスク漏れが発生する。
対応候補 / 解消を確認する方法:
  `42_spec_wave2` §3 `[D-1912]` を、先頭 `schemaVersion: 1` ヘッダ行＋実在 40 キー順序、`assigned_reasoning_effort` の引用符付き `nullableString` スタイル、`## Discussion Timeline` 見出し、現行公開シグネチャ（`decode(String rawContent)`, `redactCard(BoardCard card, {SecretRedactor? redactor})`）、および実在マスク対象フィールド一式に合わせて修正する。改訂文書と `board_card_markdown_codec.dart` の再突合で解消を確認する。
```

#### `RV-003` [`Must-fix`] `[D-1902]` `WireJsonParamsReader` の共有 IF シグネチャ・既定動作と既存 `AcpRpcParams`（および単体テスト）との契約不一致
```text
所見ID: RV-003
分類 / 指摘レベル / 対象版 / 対象箇所:
  進行を妨げる共有 IF 契約不一致 / Must-fix / r1 候補 /
  - docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"### [D-1902]" (§2 ②・③)
  - 関連利用側: docs/plan_20261217_lib_refactoring/42_spec_wave5_acp_cli_and_workbench.md:"5. **`AcpRpcParams` の `WireJsonParamsReader` 委譲**"
Evidence class / Evidence:
  E3 /
  - docs/plan_20261217_lib_refactoring/30_requirement.md:"| `REQ-01` |"
  - packages/agent_acp/lib/src/server/acp_rpc_params.dart:"class AcpRpcParams {"
  - packages/agent_acp/test/acp_rpc_params_test.dart:"group('AcpRpcParams boundary and type-safety tests [D-1314]'"
未実施・未解決（観測した不一致）:
  Wave 1 `WP-1A` で `agent_wire` に実装し、Wave 5 `WP-5A`（この時点で `agent_wire` は編集禁止）で `AcpRpcParams` がプリミティブ・配列・マップ・Enum 系メソッドをそのまま委譲する計画だが、`[D-1902]` の `WireJsonParamsReader` IF と既定動作が現行 `AcpRpcParams` および既存テスト `acp_rpc_params_test.dart` と不一致になっている。
  1. `optionalNonEmptyString` の空・空白文字列動作が逆:
     現行 `AcpRpcParams.optionalNonEmptyString` は空白／空文字列を例外にせず `null` へ変換して返す（`acp_rpc_params_test.dart` の `expect(p.optionalNonEmptyString('blank'), isNull)` で検証済み、かつ `AcpServer` 全体がこれに依存）。一方 `[D-1902]` は空白／空文字列で `'must be a non-empty string when provided.'` 例外を送出する設計になっている（現行で空文字列を拒否するのは `optionalString(key, trim: true, rejectEmpty: true)`）。
  2. `optionalMap` の非 `Map` 値動作が逆:
     現行 `AcpRpcParams.optionalMap` は非 `Map` 値に対して既定で `-32602` 例外を送出する（`acp_rpc_params_test.dart` の `p.optionalObject('badMeta')` で検証済み）が、`[D-1902]` ②・③では「`rejectNonMap: false`（既定）時は非 `Map` を `null` 扱い（現行 `AcpRpcParams.optionalMap` と完全同一）」と逆の仕様が記述されている。
  3. `fieldFormatter` および引数・戻り値・既定エラー文言の差異:
     現行 `AcpRpcParams` とそのテストは、`fieldFormatter`（`_meta["..."]`, `budget.maxTotalTokens` 整形）、統一オプション引数 `{String? message, Object? data}`、`optionalString` の `{bool trim = false, bool emptyAsNull = false, bool rejectEmpty = false}`、`optionalInt` の `{int? defaultValue}`、`optionalBool` の non-nullable `bool` 戻り値（`{bool defaultValue = false}`）、`optionalStringList` / `requireStringList` の `{bool trimItems = false, bool allowEmptyItems = true}`、`requireEnum` / `optionalEnum` の `(key, Iterable<T> values, String Function(T) wireOf, {T? defaultValue, bool caseSensitive = false, bool emptyAsNull = false})`、およびクォートなし `$label`（`min == 1` 時は `'must be a positive integer.'`）の既定文言を使用している。
次の作業への影響:
  Wave 1 `WP-1A` が `[D-1902]` のシグネチャと既定動作のまま実装すると、Wave 5 `WP-5A` で `AcpRpcParams` を委譲した際に `acp_rpc_params_test.dart` と既存 RPC ハンドラが破綻し、Wave 1 パッケージへの差し戻しが発生する。
対応候補 / 解消を確認する方法:
  `42_spec_wave1` §2 `[D-1902]` の `WireJsonParamsReader` に `fieldFormatter` および現行 `AcpRpcParams` と完全上位互換のシグネチャ・既定動作（`optionalNonEmptyString` は空白→`null`、`optionalMap` は既定 `rejectNonMap: true` で非 `Map` 拒否、`{String? message, Object? data}` 統一等。`KanbanServer` 側で nullable `bool?` 等が必要なら `optionalNullableBool` 等の補助メソッドを併設）を定義する。改訂後の `[D-1902]` と `acp_rpc_params.dart` / `acp_rpc_params_test.dart` の突合で解消を確認する。
```

---

### 1.4 未確認事項（Unknowns: 0 件）

- **該当なし（0 件）**: 基準ソース版 `503ba4c1cba242646ae194ce47cbd29fc98279f6` 上の実コード・実テスト・`mise.toml` により全設計項目と WP 境界を直接裏取りできており、先行調査待ちの未確認事項は存在しない。

---

### 1.5 任意改善提案（`Suggest`: 3 件 — 通常モードでは進行非阻害）

#### `RV-004` [`Suggest`] `42_spec_wave1` §3 `[D-1903]`・`[D-1904]` 内の既存内部 import ファイル名の表記補正（`PT-03` 確認メモ事項の独立判定）
```text
所見ID: RV-004
分類 / 指摘レベル / 対象版 / 対象箇所:
  任意改善（説明表内の内部 import 名表記ずれ） / Suggest / r1 候補 /
  - docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"`quota.dart` は純 Dart（`dart:math` と `syscall_types.dart` のみ import）" (§3 `[D-1903]` ④)
  - docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"`../media/image_attachment_ref.dart`" (§3 `[D-1904]` ② 表の「内部 import 依存」列)
Evidence class / Evidence:
  E3 /
  - packages/agent_kernel/lib/src/quota.dart:"import 'syscall_error.dart';"
  - packages/agent_kernel/lib/src/memory/page_types.dart:"import 'media_types.dart';"
  - docs/plan_20261217_lib_refactoring/41_work_packages.md:"`packages/agent_kernel/lib/src/memory/canonical_turns.dart`（内部参照は実在の `../json_map_reader.dart` と `media_types.dart` を使用）"
未実施・未解決（観測した事実と独立レベル判定理由）:
  `42_spec_wave1` の説明文・表中に `syscall_types.dart` および `../media/image_attachment_ref.dart` という非実在ファイル名が記載されている（実在パスは `pcb.dart` / `syscall_error.dart` および `memory/media_types.dart`）。
  【独立判定: Suggest】新設ファイル名や公開 API 契約の誤りではなく既存ファイルの内部 import 説明に留まること、`41_work_packages.md` `WP-1B` 側では既に実在パスへ補正済みであること、および実装時に `dart analyze` で即座に判別でき成果物の解釈差を生まないことから進行阻害（Must-fix）には当たらない。ただし `RV-001` / `RV-003` で `42_spec_wave1` を修正する際に併せて実在名へ直すと文書間の整合がより明確になる。
次の作業への影響:
  進行阻害なし。
対応候補 / 解消を確認する方法:
  `42_spec_wave1` §3 `[D-1903]` ④ を `pcb.dart`・`syscall_error.dart` に、`[D-1904]` ② 表の内部 import 列を `media_types.dart`・`../syscall_error.dart` に補正する（任意）。
```

#### `RV-005` [`Suggest`] `cli_mode_and_session_state.dart` 内クラス名の表記統一（`CliSessionState`）
```text
所見ID: RV-005
分類 / 指摘レベル / 対象版 / 対象箇所:
  任意改善（既存クラス名の表記揺れ） / Suggest / r1 候補 /
  - docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"`CliModeAndSessionState.updateConfigOptions`" (§2 `[D-1901]` ①・②)
  - docs/plan_20261217_lib_refactoring/41_work_packages.md:"`CliModeAndSessionState` 等を `WireConfigOptionsSnapshot` と `AcpMethods.*` へ接続する" (`WP-5B` 実施手順 #2)
Evidence class / Evidence:
  E3 /
  - packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart:"class CliSessionState {"
  - docs/plan_20261217_lib_refactoring/42_spec_wave5_acp_cli_and_workbench.md:"`CliSessionState.updateConfigOptions`（`cli_mode_and_session_state.dart`）"
未実施・未解決（観測した事実）:
  `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart` 内の実在クラス名は `CliSessionState`（`42_spec_wave5` では `CliSessionState` と正確に記載）だが、`42_spec_wave1` と `41_work_packages.md` の一部でファイル名由来の `CliModeAndSessionState` と表記されている。ファイルパス自体は全箇所で一致しているため実装迷いは生じない。
次の作業への影響:
  進行阻害なし。
対応候補 / 解消を確認する方法:
  該当箇所のクラス名表記を `CliSessionState` に統一する（任意）。
```

#### `RV-006` [`Suggest`] 同一パッケージ排他並列時（Wave 2 `WP-2A`/`WP-2B`・Wave 5 `WP-5A`/`WP-5B`）の共有作業ツリー運用における `dart analyze` 実行粒度の補足
```text
所見ID: RV-006
分類 / 指摘レベル / 対象版 / 対象箇所:
  任意改善（共有ツリー並列実行時の self-check ノイズ防止） / Suggest / r1 候補 /
  - docs/plan_20261217_lib_refactoring/41_work_packages.md:"3. **2 つの実装運用形態への直接マッピング**" (§1.2 #3, および `WP-2A`/`WP-2B`, `WP-5A`/`WP-5B` の完了確認コマンド)
Evidence class / Evidence:
  E3 /
  - docs/plan_20261217_lib_refactoring/41_work_packages.md:"#### `WP-2A`"
  - docs/plan_20261217_lib_refactoring/41_work_packages.md:"#### `WP-5A`"
未実施・未解決（改善した場合の利点）:
  Wave 2（`packages/agent_drivers` 内の `WP-2A` と `WP-2B`）および Wave 5（`packages/agent_acp` 内の `WP-5A` と `WP-5B`）は編集対象ファイルが 100% 排他であるが、形態 A（単一の共有作業ツリー上での並列 subagent 実行）を採る場合、一方の worker が自ファイルを編集途中の瞬間に他方の worker がパッケージ全体の `dart analyze packages/agent_drivers`（または `packages/agent_acp`）を実行すると、相手側の編集中間状態を拾って一時的な解析失敗と誤認する可能性がある（形態 B の `jj workspace` 隔離運用では発生しない）。
次の作業への影響:
  進行阻害なし（現行でも合流時点で leader が一括確認する設計になっている）。
対応候補 / 解消を確認する方法:
  共有ツリー並列運用時、各 worker の個別 self-check は自 WP 所有ディレクトリ／ファイル対象の `dart analyze` とし、パッケージ全体 `dart analyze` と Wave 節目検証は両並列 worker 完了合流時に実施する旨を implement 依頼プロンプトまたは `41_work_packages.md` §1.2 #3 に一言添えるとより円滑になる（任意）。
```

---

## 2. 所見対応・改訂履歴（leader 管理欄）

| 所見 ID | レベル | 対象文書 | 採否・対応状況 | 対応内容・確認参照 |
| :--- | :---: | :--- | :--- | :--- |
| `RV-001` | `Must-fix` | `42_spec_wave1`, `41_work_packages`, `40_specification` | **解消確認済み（`PT-02d`, `PT-03b` → `PT-04b`）** | `BoardCardState` 全 10 状態＆旧エイリアス（`'todo'->backlog`, `'running'->inProgress`）、`AoDevCardHeader` / `CardBudget` 実メンバ、`BoardCard` 全 46 永続フィールド（フロントマター 43 + 本文 3）＆更新可能 44 値パラメータ + 20 `clear*` フラグ（計 64 名前付き引数）`copyWith`、`BoardStateMachine` 2 公開静的メソッド（`parseStateOrError`, `evaluateTransition`）＆実ガード条件・理由コードと完全一致（§3.2 #1 参照） |
| `RV-002` | `Must-fix` | `42_spec_wave2`（および `41_work_packages` 参照部） | **解消確認済み（`PT-02d`, `PT-03b` → `PT-04b`）** | 先頭固定ヘッダ `schemaVersion: 1`＋実在 43 フロントマターカードキー厳密順序（`cardId`〜`updatedAtUtc`）、`assigned_reasoning_effort` 非 `null` 時ダブルクォート付き出力（bare token は `state` / `integrationStatus` のみ）、`## Discussion Timeline` 見出し、`decode(String rawContent)` / `redactCard(BoardCard card, {SecretRedactor? redactor})` 実シグネチャ＆実在マスク対象全 10 箇所と完全一致（§3.2 #2 参照） |
| `RV-003` | `Must-fix` | `42_spec_wave1`（関連: `42_spec_wave5`, `41_work_packages`） | **解消確認済み（`PT-02d`, `PT-03b` → `PT-04b`）** | `WireJsonParamsReader` が現行 `AcpRpcParams` / `acp_rpc_params_test.dart` と完全上位互換（`fieldFormatter`、統一 `{message, data}`、`optionalNonEmptyString` 空白→`null`、`optionalMap` 既定非 `Map` 拒否、`optionalInt(defaultValue)`、non-nullable `optionalBool` + `optionalNullableBool`、`requireEnum`/`optionalEnum` `wireOf`、クォートなし `$label` 既定文言）かつ純 Dart を満たすことを確認（§3.2 #3 参照） |
| `RV-004` | `Suggest` | `42_spec_wave1` | **見送り（通常モード規律・記録保持）** | 通常モード（`Must-fix` と `Suggest` 混在時は `Must-fix` のみ修正し `Suggest` は見送り記録保持）に従いゲート外保持（`41_work_packages.md` `WP-1B` に実在パス明記済み） |
| `RV-005` | `Suggest` | `42_spec_wave1`, `41_work_packages` | **見送り（通常モード規律・記録保持）** | 通常モード規律に従いゲート外保持（ファイルパス `cli_mode_and_session_state.dart` は全箇所一致済み） |
| `RV-006` | `Suggest` | `41_work_packages`（または implement 依頼時） | **見送り（通常モード規律・記録保持）** | 通常モード規律に従いゲート外保持（implement 工程での並列起動プロンプト運用時の参考知見として記録保持） |

---

## 3. 独立差分再確認記録（`PT-04b`）

### 3.1 差分再レビュー実施概要と最終総合ゲート判定
- **担当役 / 作業 ID**: `fm-dev-reviewer`（Lv.3 独立計画レビュー担当） / `PT-04b`
- **基準ソース版・対象計画版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6` / 初回計画版 `r1` 確定候補（`PT-02d`・`PT-03b` 限定差分改訂反映版）
- **今回確認した差分範囲**:
  1. `docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md`（§2 `[D-1902]`、§4 `[D-1906]`）
  2. `docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md`（§3 `[D-1912]`）
  3. `docs/plan_20261217_lib_refactoring/40_specification.md`（§4 表 Row 4、ファイルサイズ `15,243` bytes）
  4. `docs/plan_20261217_lib_refactoring/41_work_packages.md`（`WP-1A`, `WP-1C`, `WP-2B`, `WP-5A`）
  5. 保持範囲への波及有無（特に `42_spec_wave5_acp_cli_and_workbench.md` §1.1・§2 `[D-1920]` ②-5・§3 `[D-1924]` との共有 IF 整合、および旧誤記トークンの残存ゼロ検査）
- **最終総合準備完了判定**: **`ready`**
  - **前回所見のステータス**:
    - 解消（Resolved）: **`Must-fix` 全 3 件**（`RV-001`, `RV-002`, `RV-003`）
    - 継続阻害（Remaining Blockers）: **`0` 件**（`Critical` `0` 件 / `Must-fix` `0` 件）
    - 見送り保持（Deferred Suggest）: `Suggest` 3 件（`RV-004`, `RV-005`, `RV-006` — 通常モード規律に従いゲート外記録保持、進行非阻害）
    - 新規指摘（New Findings）: **`0` 件**
    - 未確認事項（Unknowns）: **`0` 件**

### 3.2 前回 `Must-fix` 3 件の実コード独立突合結果
1. **`RV-001`（解消確認済み / `E3`）**:
   - 実コード `packages/agent_domain/lib/src/board_card.dart` を機械カウント・再照合し、`BoardCard` の全 `final` 永続フィールドが **46 個**（不変 `cardId`, `createdAtUtc` の 2 個＋更新可能 44 個＝フロントマター 43 個＋本文 3 個 `description`, `acceptanceCriteria`, `discussionLog`）、`copyWith` の名前付きパラメータが **計 64 個**（値パラメータ 44 個＋`clear*` フラグ 20 個、`_boardCardUnset` sentinel 既定値）であることを確認した。
   - 改訂後の `42_spec_wave1` §4 `[D-1906]`、`40_specification.md` §4 Row 4、および `41_work_packages.md` `WP-1C` は、上記フィールド／パラメータ構成、`BoardCardState` 全 10 状態と旧エイリアス（`'todo' -> backlog`, `'running' -> inProgress`）、`AoDevCardHeader`（`parse`, `normalizePlanDir`）、`CardBudget`、`BoardStateMachine` の 2 公開静的メソッド（`parseStateOrError`, `evaluateTransition`）と全遷移ガード・理由コード（自己遷移 `ECONFLICT: INVALID_BOARD_TRANSITION`、`done` 遷移の `isPostApprovalIntegrationEscalation` / `CARD_HAS_CONFLICTS` / 実装者 Bot 自己承認のみ `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`、差し戻し `EMPTY_REWORK_COMMENT` ＆ `reworkCount + 1 >= card.maxReworks` での `needsInput`［`MAX_REWORKS_EXCEEDED`］昇格、再計画 `isReplanBlocker && toState == blocked` ＆ `replanCount + 1 >= card.maxReplans` での `needsInput`［`MAX_REPLANS_EXCEEDED`］昇格）、および `StackedTaskRegistry.validTaskIdPattern`（`^[a-zA-Z0-9_-]{1,48}$`）と 100% 一致しており、非実在トークン（`approvedBy`, `pendingPrompt`, `CARD_INTEGRATION_CONFLICT_UNRESOLVED`, `REVIEW_SOD_VIOLATION`, `REWORK_COMMENT_REQUIRED`, `defaultStandard` 等）が計画文書全体から `0` 件となったことを確認した。
2. **`RV-002`（解消確認済み / `E3`）**:
   - 実コード `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`（`encode` 出力行・`decode`・`redactCard`）および `board_card_store.dart` と改訂後の `42_spec_wave2` §3 `[D-1912]` / `41_work_packages.md` `WP-2B` を 1 項目ずつ突合した。
   - 先頭固定ヘッダ `schemaVersion: 1` に続く `BoardCardFrontmatterSchema.orderedFields` の全 43 キー（1. `cardId` 〜 22. `assigned_reasoning_effort` 〜 43. `updatedAtUtc`）の順序・キー名、`assigned_reasoning_effort` の非 `null` 時ダブルクォート付き出力（`nullableQuotedString`、bare wire token は `state` と `integrationStatus` の 2 キーのみ）、第 3 セクション見出し `## Discussion Timeline`（HTML コメントマーカー `<!-- fm-section:discussion_log -->`）、公開シグネチャ `decode(String rawContent)` / `redactCard(BoardCard card, {SecretRedactor? redactor})`、および実在マスク対象全 10 箇所（フロントマター 7 項目＋本文 3 項目）が実コードと 100% 一致していることを確認した。
3. **`RV-003`（解消確認済み / `E3`）**:
   - 実コード `packages/agent_acp/lib/src/server/acp_rpc_params.dart` および `packages/agent_acp/test/acp_rpc_params_test.dart` と改訂後の `42_spec_wave1` §2 `[D-1902]` / `41_work_packages.md` `WP-1A`・`WP-5A` を突合した。
   - `WireJsonParamsReader` が `fieldFormatter`、全メソッド統一 `{String? message, Object? data}`、`optionalString(trim = false, emptyAsNull = false, rejectEmpty = false)`、`optionalNonEmptyString`（空白・空文字列を例外にせず `null` 返却）、`requireInt`（`min == 1` 時の `'must be a positive integer.'` 含む）、`optionalInt(defaultValue)`、non-nullable `optionalBool(defaultValue = false)` と `KanbanServer` 向け `optionalNullableBool` の併設、`optionalStringList` / `requireStringList`（`trimItems = false, allowEmptyItems = true`）、`requireCardId`、`optionalMap(rejectNonMap = true)`、`optionalObject(fieldFormatter, rejectNonMap = true)`、`requireEnum` / `optionalEnum`（純 Dart `wireOf` 方式）、およびクォートなし `$label` 既定エラー文言を備えており、Wave 1 純粋性制約（`agent_wire` 内の `json_rpc_peer.dart` のみ参照、外部 `package:` / `dart:io` `0` 件）を守ったまま Wave 5 `WP-5A` の `AcpRpcParams` および `WP-5C` の `KanbanServer` から破綻なく共通利用できることを確認した。

### 3.3 保持範囲の妥当性確認と次工程（`fm-dev-implement`）への開始根拠
- **保持範囲の確認結果**:
  - 無変更の計画文書 6 本（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `42_spec_wave3_4_runtime_ledger_and_catalog.md`, `42_spec_wave5_acp_cli_and_workbench.md`, `env_manifest.md`）および無変更設計項目（`[D-1901]`, `[D-1903]`〜`[D-1905]`, `[D-1907]`〜`[D-1911]`, `[D-1913]`〜`[D-1925]`）、並列 WP 排他ファイル所有権、Stage 3 `E3-1`〜`E3-5` 適合判定については、今回の限定差分改訂による副作用・新規矛盾がないことを確認し、初回レビュー `PT-04`（本ノート §1.2）の旧証跡を根拠として適合判定を保持する。
- **次に始める実装作業と開始根拠（`ready`）**:
  - **初期並列解放対象（3 件）**: `WP-1A`（`packages/agent_wire` / `REQ-01`）、`WP-1B`（`packages/agent_kernel` / `REQ-02`）、`WP-1C`（`packages/agent_domain` / `REQ-03`）——代表シナリオ、境界・状態遷移、実コード技術前提、排他編集範囲（重複 `0` 件）、共有 IF（`[D-1901]`, `[D-1902]`, `[D-1906]` スキーマ定数）、および確認方法（`E1` + `E3`）がすべて確定しているため即時着手可能。
  - **後続段階解放対象（10 件）**: `41_work_packages.md` §2・§6 の Wave 節目検証ゲート合格を開始条件として、Wave 2（`WP-2A`, `WP-2B` 2 並列）→ Wave 3（`WP-3A` → `WP-3B` 直列）→ Wave 4（`WP-4A` → `WP-4B` 直列）→ Wave 5（`WP-5A`, `WP-5B`, `WP-5C` 3 並列）→ 最終統合・AOT 3 `.exe` 再ビルド失効更新・`docs/architect.md` 同期（`WP-6` 直列）へ順次進行可能。
