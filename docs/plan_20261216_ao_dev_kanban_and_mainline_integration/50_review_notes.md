# 50_review_notes.md — 独立計画準備完了（Readiness）レビュー記録

- **プラン**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- **対象計画版**: `r1`（初回計画候補 → `PT-03b`/`PT-04b` 差分改訂反映版）
- **レビュー作業ID / 担当役**:
  - 初回レビュー: `PT-05` / `fm-dev-reviewer`（独立レビュー）
  - 差分再確認: `PT-05b` / `fm-dev-reviewer`（Delta Readiness Check）
- **レビュー実施日**: `2026-12-16`
- **基準ソース版（実コード突合対象）**:
  - Git `HEAD` / `jj @-`: `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`, `opId=f08c38392b9c`）
  - 突合対象実体: `mise.toml`, `misc/skills/**`, `packages/{agent_domain,agent_kernel,agent_drivers,agent_runtime,agent_acp,agent_workbench}/**`, `docs/plan_index.md`, `docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md`
- **指摘対応モード**: 通常（`90_status.md` 合意済み：`Critical` / `Must-fix` のみ修正必須、`Suggest` は記録のうえ見送り可）

---

## 1. レビュー結論と次工程（`implement`）進行可否

- **次工程と確認ゴール（一文）**: 計画版 `r1`（`REQ-01`〜`REQ-09`、`D-1801`〜`D-1822`、`WP-1`〜`WP-6`）が、利用者合意 `A1`〜`A4` および現行 7 パッケージの実コード・既存テスト契約・`jj 0.48.0` 実測仕様と矛盾なく `implement` 工程へ進行できる状態かを確認する。
- **総合判定（`PT-05b` 差分再確認後・最新）**: **`ready`**
  - 初回 `PT-05` 判定: `not_ready`（`Critical: 0`, `Must-fix: 7`［`RV-001`〜`RV-007`］, `Suggest: 2`［`RV-008`, `RV-009`］）
  - 差分再確認 `PT-05b` 判定: **`ready`**（`PT-03b` による `42_spec_*.md` 3 本改訂および `PT-04b` による `41_work_packages.md` 同期を実ファイル＆実コードと再突合し、`RV-001`〜`RV-007` 全 7 件の完全解消と新規退行 `0` 件を確認）
- **指摘件数サマリ（`PT-05b` 時点）**:
  - `Critical`: **`0` 件**
  - `Must-fix`（未解消）: **`0` 件**（初回検出 `7` 件 `RV-001`〜`RV-007` はすべて解消確認済み、新規検出 `0` 件）
  - `Suggest`: **`2` 件**（`RV-008`, `RV-009`：通常モード規定に従い見送り記録保持・ゲート外）
  - 未確認（次の作業を妨げる未知事実）: **`0` 件**

---

## 2. 成立を確認できた範囲（保持可能な計画資産）

1. **利用者合意 `A1`〜`A4`・要求定義（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`）**:
   - `REQ-01`〜`REQ-09`（全 9 件）および設計項目 `D-1801`〜`D-1822`（全 22 件）はすべて ID 一意（重複 `0` 件）であり、`未確定` REQ = `0` 件、未解消の区分 B = `0` 件であることを確認した。
   - サブエージェント（親 Ring 2 `LeadAgent` の `sys_wait` → `sys_jj_integrate` → `sys_tx_squash`）とカンバンカード（外側の親 `LeadAgent` 不在・`groupChatDeniedSyscalls` 境界）の構造比較（`10_claim.md` §2）、および `A4`（`--skills-dir misc/skills` 常時マウントは製品改修対象外・フォールバック維持）の境界が `REQ-01`〜`REQ-09` と完全整合している。
2. **ロック階層・承認待機分離・Pure-Wire アーキテクチャ大枠（`40_specification.md`）**:
   - `Level 1 (WorkspaceTaskLedger._cardMutex) → Level 2 (JjDriver._mutex / JjRepositoryLockRegistry) → Level 3 (JjCliRunner)` の単方向順序に逆転はなく、`ApprovalGate.evaluate()` 承認待機中および LLM ターン実行中に Level 1 / Level 2 ロックを保持しない構造、承認後の Stale State 再検証（`PLAN_SQUASH_STALE_STATE`）、および `preOpId` + `jj op restore` による本流無傷ロールバック方針は妥当である。
3. **排他ファイル所有権の基本構造（`41_work_packages.md`）**:
   - §3 マトリクスの全 47 エントリについて現行リポジトリ上の実在／新規作成区分を実測照合し、WP 間のファイル重複が `0` 件であること、および `PT-04b` 差分同期後も 47 ファイルの排他所有権と変更禁止境界（`agent_wire`, `agent_kernel`, 上流 `ao-dev-*` 7 スキル）が不変であることを確認した。

---

## 3. 初回レビュー所見一覧（`PT-05`: `RV-001` 〜 `RV-009`）と対応状態

### 3.1 `Must-fix`（初回 7 件 → `PT-05b` にて全 7 件解消確認済み）

```text
所見ID: RV-001
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-001 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_domain_and_jj_mainline_ops.md §3.1 [D-1804] ("新規カード分岐（allocateCardWorkspace）では従来どおり @ を返し得る") および §3.3 [D-1805] ("ケース 1c: 本流 @ が非空", "jj rebase -s change_id($wcId) -d $mergedTipRev")
Evidence class / Evidence: E3, E1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/30_requirement.md:"本流 `@` が `empty` の場合および非 `empty`（人間の未確定ローカル編集あり）の場合のいずれにおいても"、packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart:"resolveNonDestructiveBaseChangeIdLocked"、jj 0.48.0 `jj rebase --help` (`--source/-s` vs `--revisions/-r`)
未実施・未解決（初回 PT-05 時点）: [D-1804] では新規カード割当（allocateCardWorkspaceLocked）時に本流 `@` が非空（人間の未確定編集 `H`、または Mode B で `botHome` 直下に `board/cards/.../card.md` がスナップショットされた状態）だと `H` 自身を `baseChangeId` として返し `<W_c>` が `H` の子コミット（`C_0 -> H -> W_c` または初期リポジトリ `root() -> H -> W_c`）になり得る。このカードが（`BoardEventBusRunner` 経由のリベースを通らない手動・単体テスト遷移や 0 コミット初期リポジトリ等で）`H` の子孫のまま `done` に到達すると、[D-1805] ケース 1c は `<mainBase>`（`C_0` または `root()`）が `<W_c>` の祖先であるため FF 分岐（`<mergedTipRev> = change_id($workingChangeId)`）を選択し、続けて `jj rebase -s change_id($wcId) -d change_id($workingChangeId)`（`jj rebase -s H -d W_c`）を実行する。`<W_c>` は `H::`（`H` の子孫）に含まれるため、`jj 0.48.0` は自己子孫への `-s` リベースを循環エラーで拒否し、カードが `done -> blocked`（`MAINLINE_INTEGRATION_FAILED`）に遷移して `REQ-01` 受入条件 2（非空 `@` 共存マージ）に反する。また他カード `<W_other>` が `H` から分岐していた場合も `-s H` は `<W_other>` を巻き込んでリベースしてしまう。
次の作業への影響: `WP-1` の `JjWorkspaceManager` / `JjMainlineMergeOps` 実装および Mode B / 非空 `@` シナリオの自動統合が失敗する。
対応候補 / 解消を確認する方法:
1) [D-1804] でルートカードの新規割当（`allocateCardWorkspaceLocked` で明示 `baseChangeId == null` の場合）も原則 `resolveLatestCommittedMainlineBaseLocked()` を用い、単一親の未確定 WIP `H` の上に新規カードを乗せない（`PT-01` §4 経験則と統一する）。
2) [D-1805] ケース 1c で `H`（`wcId`）を `<mergedTipRev>` の上へ移動する際は、`-s` ではなく単一リビジョン指定の `jj rebase -r change_id($wcId) -d $mergedTipRev` を使用する（`jj rebase -r` は `H -> W_c` の親子関係が残っていた場合も `<W_c>` を `<mainBase>` へ穴埋めリベースしたうえで `H` を `<W_c'>` の直上へ非循環で並べ替え、他の `H` 派生ブランチも巻き込まない。実行後は `<W_c'>` と `H` の双方の `conflict == false` を確認し、競合時は `jj op restore $preOpId` で復元する）。
3) 改訂後の `42_spec_domain_and_jj_mainline_ops.md` に「本流 `@` が非空 `H` の状態でカードを起票し、そのまま `done` にしたケース」の手順と `WP-1` 単体テストケースが明記されていることを確認する。
```

```text
所見ID: RV-002
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-002 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_domain_and_jj_mainline_ops.md §1.2 [D-1802]、42_spec_runtime_integrator_deps_and_finalizer.md §1.3 [D-1810] ("解消後の手動／RPC 再統合（BoardCoordinator.retryIntegrateCard）")、42_spec_syscalls_acp_workbench_and_skill.md §2.2 [D-1818] & §4.2 [D-1820]
Evidence class / Evidence: E3 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/30_requirement.md:"コンフリクト解消アクションを実行して競合を解消した後、再統合（`board_retry_integrate` または再 `done`）で本流へ両方の変更が正常反映されること"、packages/agent_domain/lib/src/board_card.dart:"_humanAllowedDoneSourceStates"、packages/agent_domain/lib/src/board_card.dart:"final PendingInputPrompt? pendingInput;"
未実施・未解決（初回 PT-05 時点）:
1) 実コード `BoardStateMachine.evaluateTransition`（`board_card.dart` L1446-1466, L1780-1786）では、`toState == BoardCardState.done` の許可遷移元が `BoardActorType.human` で `{review, inProgress, paused, needsInput}`（`conflict` と `blocked` を含まない）、`BoardActorType.system` で `{review}` のみとなっている。[D-1802]（`WP-1` 所有）は `system` による `done -> conflict | needsInput | blocked` しか追加していないため、[D-1810]（`WP-2` 所有）の `retryIntegrateCard` が競合・一時障害解消後に `conflict` または `blocked` から `done` へ戻そうとすると `ECONFLICT: INVALID_BOARD_TRANSITION` で必ず拒否される（WP 間の所有権分離により `WP-2` 側では修正不能）。また逆に、一度も独立レビュー承認を経ていない通常の `in_progress -> conflict` / `blocked` カードまで `retryIntegrateCard` で `done` 化できると職務分掌（SoD）を迂回する恐れがある。
2) [D-1820] §4.2 の `[本流へ再統合]` ボタン表示条件に、[D-1810] 分岐 D で遷移した `state === 'blocked' && diagnosticReason === 'MAINLINE_INTEGRATION_FAILED'` が含まれていない。
3) [D-1802]（L83）および [D-1810] 分岐 C（L73）が `pendingInputPrompt` と記述しているが、`BoardCard` の実フィールド名は `pendingInput`（クリア時は `clearPendingInput: true`、`PendingInputPrompt` 生成時は `requestedAtUtc` 必須）である。
次の作業への影響: `REQ-02` 受入条件 3 および `REQ-07` の `board_retry_integrate` / `[本流へ再統合]` フローが `conflict`・`blocked` 状態で動作せず、`WP-1` と `WP-2` の結合時に遷移エラーまたはコンパイル不一致が発生する。
対応候補 / 解消を確認する方法:
1) [D-1802] と [D-1810] で、`retryIntegrateCard` の受付対象を「`state == done`（未統合）または本流統合エスカレーション後のカード（`state` が `conflict | needsInput | blocked` かつ `integrationStatus` が `conflict | failed`［または該当統合系 `diagnosticReason`］）」と明確に定義し、カード WS スナップショット上で `conflict == false` を確認した後に `BoardStateMachine` が当該統合復帰の `conflict | needsInput | blocked -> done`（`hasConflicts: false, conflictedFiles: const [], clearPendingInput: true, clearDiagnosticReason: true`）を許可する規則を明記する（未承認の通常 `conflict` / `blocked` カードは拒否して SoD を維持）。
2) [D-1820] §4.2 の `[本流へ再統合]` ボタン表示条件に `state === 'blocked' && diagnosticReason === 'MAINLINE_INTEGRATION_FAILED'`（または `integrationStatus === 'failed' || integrationStatus === 'conflict'`）を追加し、[D-1802] / [D-1810] のフィールド名を実コードどおり `pendingInput`（`requestedAtUtc` 付与）に統一する。
```

```text
所見ID: RV-003
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-003 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_runtime_integrator_deps_and_finalizer.md §3.1〜§3.2 [D-1814] ("- state: accepting", "ヘッダ列から REQ / 状態 / Acceptance 列インデックス", "## 本流統合状態") および 42_spec_syscalls_acp_workbench_and_skill.md §5.3 [D-1821]
Evidence class / Evidence: E3 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/30_requirement.md:"`90_status.md` の先頭 `state: accepting` → **`state: done`**"、misc/skills/ao-dev-kanban/references/templates_receipt_90.md:"state: ready"、misc/skills/ao-dev-kanban/references/templates_receipt_90.md:"| ID | Requirement summary |"、misc/skills/ao-dev-framework/references/documents_and_90.md:"| ID | Requirement summary |"
未実施・未解決（初回 PT-05 時点）: `PlanStatusMainlineFinalizer`（[D-1814], `WP-2`）の Markdown パース・更新仕様と、実在する `templates_receipt_90.md`（`WP-5` 改訂元）・上流 `documents_and_90.md`・現行 `90_status.md` の実書式に以下の 3 点の具体的食い違いがある：
1) 先頭 `state` 行: 実テンプレート・実 `90_status.md`・`REQ-04` AC2 は箇条書き無しの `state: accepting` / `state: done` であるのに対し、[D-1814] はハイフン付きの `- state: accepting` → `- state: done` を検査・置換対象としている。
2) REQ 受け入れ表のヘッダ名とセル装飾: 実テンプレートおよび `90_status.md` の先頭列ヘッダは `ID`（`REQ` ではない）であり、セル値も `` `REQ-01` ``・`` `今回実装` ``・`` `pass` `` のようにバッククォートで囲まれる場合があるが、[D-1814] §3.1 #4 は `REQ / 状態 / Acceptance` 列名を前提としている。
3) `## 本流統合状態` セクションの見出し・6 項目キー記法: `templates_receipt_90.md` L85-91 は見出しが `## 本流統合状態（6 項目必須...）`（前方一致）、各行が `- **統合状態**: \`...\`` / `- **対象 \`changeId\`**: \`...\`` / `- **確定 \`commitId\`**: \`...\`` の太字＋バッククォート形式であるのに対し、[D-1814] L161・L179-185 は装飾無しの `- 対象 changeId:` / `- 統合状態: 統合済み` となっている。
Finalizer は Fail-Closed（不一致時は 0 バイト無改変で `done -> needs_input` / `PLAN_FINALIZER_FAILED` へ遷移）であるため、並列進行する `WP-5` と `WP-2` の間で正常な `Kind: acceptance` カードが必ず失敗停止する。
次の作業への影響: `WP-2` と `WP-5` の統合時（`WP-6` E2E および実運用）に `REQ-04` 自動クローズが `PLAN_FINALIZER_FAILED` で不成立となる。
対応候補 / 解消を確認する方法:
[D-1814] と [D-1821] §5.3 の双方で正規書式と許容パーサ規則を統一する：
1) 先頭 `state` 行は正規形 `state: accepting` → `state: done`（`^(?:-\s*)?state:\s*accepting\b` で読み取り、元の接頭辞を維持または正規形 `state: done` で出力）。
2) `## REQの実装・受け入れ`（`## REQ\s*の実装・受け入れ`）表の先頭列は `ID` または `REQ` を許容し、各セル値（`状態` / `Acceptance`）は前後の空白およびバッククォート `` ` ``・太字 `**` を除去して判定する。
3) 見出しは `^##\s+本流統合状態`（括弧注記許容）で検出し、6 項目のキー読み書きは `templates_receipt_90.md` の `- **統合状態**: ...` / `- **対象 \`changeId\`**: ...` 等と完全一致する単一の正規フォーマットを [D-1814] と [D-1821] §5.3 に明記する。
```

```text
所見ID: RV-004
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-004 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_runtime_integrator_deps_and_finalizer.md §1.1 [D-1809] ("learningHooks.isIdle", "learningHooks.waitForIdle()"), §5.1〜§5.2 [D-1816] ("ECONFLICT: HAS_DESCENDANT_TASKS", "!eventBus.isCardRunning(c.cardId)")、42_spec_syscalls_acp_workbench_and_skill.md §2.2 [D-1818] ("HAS_DESCENDANT_TASKS")、41_work_packages.md §3 & §4 WP-2
Evidence class / Evidence: E3, E1 / packages/agent_runtime/lib/src/board/board_learning_hooks.dart:"class BoardLearningHooks"、packages/agent_runtime/lib/src/board/board_coordinator.dart:"Future<void> waitForIdle({Duration? timeout})"、packages/agent_runtime/lib/src/board/board_coordinator.dart:"bool isCardRunActive(String cardId) => eventBus.isCardActive(cardId);"、packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"reason: 'TASK_HAS_DESCENDANTS'"、packages/agent_runtime/test/board_persistence_and_restore_test.dart:"expect(delParent.error!.reason, 'TASK_HAS_DESCENDANTS');"
未実施・未解決（初回 PT-05 時点）:
1) `BoardLearningHooks`（`board_learning_hooks.dart`）には `isIdle` ゲッターも `waitForIdle()` メソッドも存在せず（`handleConfirmedTransitionLearning` は `transitionCard` 内で `await` 実行される）、かつ `board_learning_hooks.dart` は `41_work_packages.md` §3 の所有権マトリクスに含まれていない（非同期 in-flight 待機を持つのは `eventBus`、`integrator`、および `chatNotificationBridge.waitForIdle()`）。さらに `BoardCoordinator.waitForIdle({Duration? timeout})` のオプション引数 `{Duration? timeout}` を維持しないと既存テスト（`persona_syscalls_and_event_bus_test.dart` L960 等）がコンパイルエラーとなる。
2) `BoardEventBusRunner` の稼働中判定メソッドの実名は `isCardActive(cardId)`（`WorkspaceTaskLedger.isCardActiveProbe`）であり、[D-1816] §5.2 条件⑥の `eventBus.isCardRunning(c.cardId)` は未定義識別子である。
3) `deleteLeafTask` / `deleteCard` の子カード残存エラー理由の実コードは `TASK_HAS_DESCENDANTS` であり、既存テスト `board_persistence_and_restore_test.dart`（L342, L347）および `kanban_server.dart`（L928）が `TASK_HAS_DESCENDANTS` を検証している。[D-1816]・[D-1818]・`41_work_packages.md` `WP-2` の `HAS_DESCENDANT_TASKS` へ変更すると既存テスト回帰（`REQ-09` AC2 違反）を起こす。
次の作業への影響: `WP-2` 実装時に未定義メンバーによるコンパイル破綻および既存テスト `board_persistence_and_restore_test.dart` の失敗が発生する。
対応候補 / 解消を確認する方法:
1) [D-1809] と `41_work_packages.md` `WP-2` の `isIdle` / `waitForIdle({Duration? timeout})` を実コードに合わせて `eventBus.isIdle && integrator.isIdle` および `eventBus.waitForIdle` ⇄ `integrator.waitForIdle`（＋`chatNotificationBridge.waitForIdle()`）のタイムアウト付き収束ループへ修正する（`board_learning_hooks.dart` の編集は不要）。
2) [D-1816] 条件⑥を `!eventBus.isCardActive(c.cardId)`（`isCardActiveProbe`）へ修正する。
3) [D-1816]・[D-1818]・`41_work_packages.md` `WP-2` の `deleteLeafTask` / `deleteCard` エラー理由を現行どおり `ECONFLICT: TASK_HAS_DESCENDANTS` に統一する（`archiveCard` 用の新規 `HAS_UNARCHIVED_DESCENDANT_WORKSPACES` との分離はそのまま維持）。
```

```text
所見ID: RV-005
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-005 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_runtime_integrator_deps_and_finalizer.md §4 #3 [D-1815] ("ApprovalRequest:")、42_spec_syscalls_acp_workbench_and_skill.md §2.2 [D-1818] ("_fm_agent_os/board_plan_squash")、41_work_packages.md §4 WP-2 / WP-3 / WP-4
Evidence class / Evidence: E3 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/30_requirement.md:"自動承認スイッチ ON `allow_once` のときのみ自動応答＋監査ログ `autoApproved: true` 記録を通すこと"、packages/agent_kernel/lib/src/approval_gate.dart:"class ApprovalRequest"、packages/agent_acp/lib/src/acp_approval_handler.dart:"final baseContent = request.content.isNotEmpty"、packages/agent_runtime/lib/src/kernel_bootstrap.dart:"final AuditLogger auditLogger;"、packages/agent_workbench/lib/src/kanban_acp_bridge.dart:"'type': 'permission_auto_approved'"
未実施・未解決（初回 PT-05 時点）:
1) `packages/agent_kernel/**`（`41_work_packages.md` §3 で 0 バイト変更禁止）の `ApprovalRequest` コンストラクタは `required String requestId`, `required Map<String, dynamic> argsSummary`, `List<Map<String, dynamic>> content`（`AcpApprovalHandler` 準拠の `[{'type': 'content', 'content': {'type': 'text', 'text': ...}}]` 配列）を要求する。[D-1815] の `argsSummary: 'planDir=...'`（`String`）・`content: preflight.diffPreview`（`String`）・`requestId` 省略は型不一致でコンパイルできない。
2) `ApprovalGate` 単体は `AuditLogger` を保持していないため、[D-1818]（`WP-3`）から `coordinator.squashPlanCommits`（`WP-2`）へ `approvalGate` のみを渡しても、[D-1815] L217 が求めるデーモン監査シンクへの記録が行われない。また `kanban_acp_bridge.dart` L2088（`WP-4`）の自動承認イベント `'type': 'permission_auto_approved'` には現在 `'autoApproved': true` フィールドが付与されておらず（L1880 の保留ドレイン時のみ付与）、`REQ-05` AC3 の `autoApproved: true` 監査記録契約が `WP-2`/`WP-3`/`WP-4` 間で完結していない。
次の作業への影響: `WP-2` のコンパイルエラーおよび `WP-2`・`WP-3`・`WP-4` 結合時の `REQ-05` AC3 監査証跡欠落を招く。
対応候補 / 解消を確認する方法:
1) [D-1815] の `ApprovalRequest` 生成仕様を実コンストラクタ型（`requestId: 'sq_${...}'`, `argsSummary: <String, dynamic>{'planDir': normPlanDir, ...}`, `content: <Map<String, dynamic>>[{'type': 'content', 'content': {'type': 'text', 'text': preflight.diffPreview}}]`）へ修正する。
2) `BoardCoordinator.squashPlanCommits`（[D-1815] / `WP-2`）と `onBoardPlanSquash`（[D-1818] / `WP-3`）の共有シグネチャに `AuditLogger? auditLogger`（`session.bootstrap.auditLogger`）を追加して承認結果・圧縮結果を監査シンクへ記録し、`WP-4`（`kanban_acp_bridge.dart` の `permission_auto_approved` イベント）にも `'autoApproved': true` を明示付与することを仕様書・WP に明記する。
```

```text
所見ID: RV-006
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-006 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_domain_and_jj_mainline_ops.md §3（`JjDriver`）、42_spec_runtime_integrator_deps_and_finalizer.md §4 [D-1815] & §5.3 [D-1816]、41_work_packages.md §4 WP-1 / WP-2
Evidence class / Evidence: E3 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/30_requirement.md:"既存の CLI オプション・ACP RPC・REST API・および既存の全単体／統合テストスイートとの後方互換を維持すること"、packages/agent_drivers/lib/src/jj/jj_driver.dart:"Future<SyscallResult<String>> diffForTask"、packages/agent_acp/lib/src/server/vcs_stack_rpc_handlers.dart:"final diffRes = await diffDriver.diffForTask(taskNode: node);"、packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"Future<SyscallResult<({StackedTaskNode task, String diff})>> focusTask"、packages/agent_workbench/web/js/01_state_and_api.js:"const res = await api('/api/diff', 'POST', cardId ? { taskId: cardId } : {});"
未実施・未解決（初回 PT-05 時点）: 現行のカンバン UI の `[jj diff]` 表示（`POST /api/diff` → `_fm_agent_os/jj_diff` → `JjDriver.diffForTask`）および `WorkspaceTaskLedger.focusTask` は、無条件に `repositoryPath: taskNode.workspaceRoot`（`jj -R .agent_os/ws/card_<cardId>`）を指定して `jj` を呼び出す。今回の `REQ-06` により `done` カードは統合完了直後に自動アーカイブ（`.agent_os/ws/card_<cardId>` ディレクトリ削除＋`jj workspace forget`）されるため、完了カードの Diff を開く既存操作が状態失効により `NOT_A_JJ_REPO` / `JJ_COMMAND_FAILED` で 100% 失敗する（さらに `REQ-05` プラン一括 `squash` 後は元の `workingChangeId` も `abandon` されて `squashedChangeId` / `squashedCommitId` に置き換わる）。[D-1816] §5.3 の `jj -R` ガード対象一覧から `diffForTask` と `focusTask` が漏れている。
次の作業への影響: 自動アーカイブ完了後（およびプラン一括 `squash` 後）の `Done` カードに対する既存の `POST /api/diff` / `_fm_agent_os/jj_diff` / `focusTask` がエラー破壊される。
対応候補 / 解消を確認する方法:
新たなファイル所有権を追加せず、既存所有ファイル内で以下の状態失効フォールバックを明記する：
1) `WP-1`（`board_card.dart` / `jj_driver.dart`）: `BoardCard.toStackedTaskNode()`（または `[D-1815]` 保存時の `commitId` 更新）で一括 `squash` 後の有効リビジョン（`squashedChangeId` / `squashedCommitId` または `integratedCommitId`）が辿れるようにし、`JjDriver.diffForTask` は `taskNode.workspaceRoot` がディスク上に存在しない場合にメインリポジトリ（`workspaceHostRoot`）に対して `workingChangeId`（不在時は `commitId`）で `diff(forceIgnoreWorkingCopy: true)` を取得する。
2) `WP-2`（`workspace_task_ledger.dart`）: [D-1816] §5.3 の `workspaceArchived == true` スキップ対象に `focusTask` 内の `inspectTaskNodeMetadata` 呼び出しを追加する。
```

```text
所見ID: RV-007
状態（PT-05b）: 解消確認済み（詳細は §5.2 RV-007 参照）
分類 / 対象版 / 対象箇所: Must-fix / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_syscalls_acp_workbench_and_skill.md §2 冒頭注記 (`allowedUpdateKeys`)、§4 冒頭注記 (`X-Kanban-Token`)、§5 冒頭注記 (`misc/skills/ao-dev-{process,...}`)、§6 #3 (`acp_server.exe`, `kanban_workbench.exe`, `GET /api/board/list`)
Evidence class / Evidence: E3 / packages/agent_acp/test/acp_server_test.dart:"const allowedUpdateKeys = <String>{"、packages/agent_workbench/lib/src/kanban_csrf.dart:"final headerToken = request.headers.value('x-csrf-token');"、mise.toml:"outputs = [\"build/agent_os_daemon.exe\"]"、packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"final daemonExe = p.join(buildDir, 'agent_os_daemon.exe');"、docs/plan_20261216_ao_dev_kanban_and_mainline_integration/env_manifest.md:"`misc/skills/` 直下スキルディレクトリ件数: **`8` ディレクトリ**"
未実施・未解決（初回 PT-05 時点）: `42_spec_syscalls_acp_workbench_and_skill.md` 内に、実コード・既存テスト・`mise.toml`・実在ディレクトリと食い違う 4 箇所の具体的誤記がある：
1) ACP `session/update` 許容ルートキー（§2 L38）: 仕様書は `{'sessionUpdate', 'content', 'toolCallId', 'title', 'kind', 'status', 'rawInput', 'rawOutput', 'locations', 'entries', 'availableCommands', 'modeId', 'configOptions'}` と記述しているが、`acp_server_test.dart`（L394-408）の実定義は `{'sessionUpdate', 'content', 'toolCallId', 'title', 'kind', 'status', 'locations', 'used', 'size', 'cost', 'configOptions', 'entries', '_meta'}` であり、`rawInput` / `rawOutput` / `availableCommands` / `modeId` を出すと既存テストが即 fail する。
2) CSRF ヘッダ名（§4 L100）: 仕様書は `X-Kanban-Token` と記述しているが、`KanbanCsrfGuard`（`kanban_csrf.dart` L74）および `01_state_and_api.js`（L153）の実ヘッダ名は `X-CSRF-Token` である。
3) 上流 7 スキルのディレクトリ名（§5 L140）: 仕様書は `misc/skills/ao-dev-{process,plan,implement,requirement,architect,cheatsheet,taskplanner,develop,tester,reviewer,acceptance,release}/`（12 名称）と記述しているが、実在する上流 7 スキルは `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/`（かつ VCS 差分確認も `jj diff` と併記統一が望ましい）である。
4) AOT 3 `.exe` 名および状態取得 REST パス（§6 #3 L182, L188）: 仕様書は `acp_server.exe, acp_cli_client.exe, kanban_workbench.exe` および `GET /api/board/list` と記述しているが、`mise.toml`・`stage3_architecture_and_purity_test.dart`・`30_requirement.md` `REQ-09` の実バイナリ名は `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` であり、`KanbanServer` のカード一覧取得ルートは `GET /api/state`（`GET /api/board/list` は `404`）である。
次の作業への影響: `WP-3`・`WP-4`・`WP-5`・`WP-6` の担当者が `42_spec_syscalls_acp_workbench_and_skill.md` を参照して実装・監査・AOT ビルドを行うと、CSRF `403`・`404`・スキルパス不在・`stage3_architecture_and_purity_test.dart` の古い `.exe` 参照ミスが発生する。
対応候補 / 解消を確認する方法: `42_spec_syscalls_acp_workbench_and_skill.md` §2・§4・§5・§6 の上記 4 箇所を実コード・`mise.toml`・`30_requirement.md`・`41_work_packages.md` と完全一致する識別子へ修正する。
```

---

### 3.2 `Suggest`（任意改善：通常モード規定により見送り記録保持・進行阻害なし）

```text
所見ID: RV-008
状態（PT-05b）: 見送り記録保持（通常モード・ゲート外）
分類 / 対象版 / 対象箇所: Suggest / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/env_manifest.md §3 ("新規追加テスト 9 ファイルを含む計 `147` テストファイル予定")、および 10_claim.md / 20_app_requirement.md / 30_requirement.md の `jj 0.47.1` 表記
Evidence class / Evidence: E3 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/41_work_packages.md §3 (`#10, #11, #19, #20, #21, #22, #24, #31, #32, #42, #46, #47` の新規 12 テストファイル)、docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md:"jj 0.48.0"
未実施・未解決: `41_work_packages.md` §3 で新規作成される `*_test.dart` は計 12 ファイル（既存 `138` + 新規 `12` = 計 `150` ファイル）であるのに対し、`env_manifest.md` §3 の予定記述は「新規追加テスト 9 ファイルを含む計 `147` テストファイル予定」となっている。また `PT-01` 実測前に作成された `10`/`20`/`30` には `jj 0.47.1` 表記が残っている（`90_status.md`・`env_manifest.md`・`40`/`42`・チートシートは実機 `jj 0.48.0`）。
次の作業への影響: 実装自体を妨げるものではないが、`env_manifest.md` の予定件数を `12` ファイル（計 `150` ファイル）へ合わせておくと、`complete` / `acceptance` 時のテスト資産件数照合で不要な確認コストを防げる。
対応候補 / 解消を確認する方法: `ready` 確定時または実装完了時の `env_manifest.md` 更新（任意）で新規追加予定テスト件数を `12` ファイル（計 `150` 件）に揃える。
```

```text
所見ID: RV-009
状態（PT-05b）: 見送り記録保持（通常モード・ゲート外）
分類 / 対象版 / 対象箇所: Suggest / r1 / docs/plan_20261216_ao_dev_kanban_and_mainline_integration/41_work_packages.md §1.2 & §4 WP-1 / WP-5（共有作業ツリー並列時のテスト実行単位）、および 42_spec_runtime_integrator_deps_and_finalizer.md §1.3（`BoardEvent` 発火タイミング）
Evidence class / Evidence: E3 / packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"Both `BoardEvent` emission and caller post-commit hooks (`onTransitionCommitted`, `BoardEventBus` auto-dispatch) execute strictly AFTER `_cardMutex` is released."
未実施・未解決:
1) Wave 1 で `WP-1` と `WP-5` を**共有作業ツリー**上で同時並列実行する場合、編集ファイルは完全排他だが両方とも `packages/agent_drivers/test/` 配下に新規テストを作成するため、`WP-5` のテスト執筆途中に `WP-1` がディレクトリ指定 `dart test packages/agent_drivers/test` を実行すると執筆途中のファイルを拾う可能性がある。
2) `BoardMainlineIntegrator` で追加される新規 `BoardEvent`（`cardIntegrationStarted`, `cardIntegrated`, `cardIntegrationFailed`, `cardWorkspaceArchived`, `planSquashed`）についても、既存 `WorkspaceTaskLedger` 規約どおり `_cardMutex` 解放後に `onEmitEvent` を呼ぶことを徹底するとリスナーからの再入リスクをゼロに保てる。
次の作業への影響: 現行仕様に反するものではなく、実装・運用上の補助的な安全策である。
対応候補 / 解消を確認する方法: 共有ツリー並列時は `WP-1` の自己確認で対象テストファイルを明示指定（合流後にパッケージ全体テスト実行）し、`WP-2` で post-unlock イベント送出を維持する（通常モードでは記録のみで見送り可）。
```

---

## 4. 再レビュー（差分確認）に向けた解消条件（初回 `PT-05` 設定）

Lv.2 plan leader が以下 2 担当へ範囲限定の差分改訂を依頼し、改訂箇所の差分再確認で `RV-001`〜`RV-007` の解消が確認されれば `ready` へ進行可能である（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md` の変更および利用者への再ヒアリングは不要）：

1. **`fm-dev-architect`（対象: `42_spec_domain_and_jj_mainline_ops.md`, `42_spec_runtime_integrator_deps_and_finalizer.md`, `42_spec_syscalls_acp_workbench_and_skill.md`）**: `RV-001`〜`RV-007` の全 7 件解消
2. **`fm-dev-taskplanner`（対象: `41_work_packages.md`）**: `WP-1`〜`WP-5` のタスク記述・完了確認内容の `RV-001`〜`RV-006` 同期（47 ファイル排他所有権リスト不変）

---

## 5. 差分再確認記録（`PT-05b`: Delta Readiness Check）

### 5.1 差分再確認のスコープ（`workflow-contract.md`「差分に応じた再確認」準拠）

- **変更された成果物（今回実体精読・コード再突合した 4 ファイル）**:
  1. `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_domain_and_jj_mainline_ops.md`（`PT-03b`: `RV-001`, `RV-002`, `RV-006`）
  2. `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_runtime_integrator_deps_and_finalizer.md`（`PT-03b`: `RV-002`, `RV-003`, `RV-004`, `RV-005`, `RV-006`）
  3. `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/42_spec_syscalls_acp_workbench_and_skill.md`（`PT-03b`: `RV-002`, `RV-003`, `RV-004`, `RV-005`, `RV-007`）
  4. `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/41_work_packages.md`（`PT-04b`: `RV-001`〜`RV-006` の `WP-1`〜`WP-5` 同期）
- **無変更の保持範囲と妥当性確認**:
  - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `env_manifest.md`, `docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md` は `PT-05` から無変更であり、今回の 4 ファイルの限定差分はすべて合意済み `REQ-01`〜`REQ-09` および `40_specification.md` §1〜§4 のアーキテクチャ・ロック階層不変条件の内部整合化に閉じているため、`PT-05` の確認証跡をそのまま保持可能と判定した（注: `40_specification.md` §6.3 #2 の概要説明文にのみ旧表記 `jj rebase -s <H>` が残るが、実装正本である `42_spec_domain_and_jj_mainline_ops.md` §3.3 `[D-1805]` および `41_work_packages.md` `WP-1` の双方で `-s` 禁止・`-r` 必須が明記されているため実装判断の曖昧さは生じない）。

### 5.2 `Must-fix` 全 7 件（`RV-001` 〜 `RV-007`）の解消確認結果

| 所見 ID | 判定 | 実ファイルおよび実コード突合による解消根拠（`E3` / `E1`） |
| :--- | :---: | :--- |
| **`RV-001`** | **解消** | ① `42_spec_domain_and_jj_mainline_ops.md:"resolveLatestCommittedMainlineBaseLocked() ヘルパを以下の規則で定義し"` にて、新規ルートカード割当（`allocateCardWorkspaceLocked` の明示 `baseChangeId == null` 時および `WorkspaceTaskLedger._resolveMainlineBaseChangeId`）を確定本流ベース解決に統一（0 コミット初期リポジトリで `@` が非空 `H` の場合も `'root()'` を返し、実コード `JjWorkspaceOps.buildWorkspaceAddArgs` の `-r root()` と `jj 0.48.0` `jj workspace add -r` 仕様で `H` の兄弟として分岐可能であることを確認）。<br>② 同文書 `:"jj rebase -r change_id($wcId) -d $mergedTipRev"` および `:"JjCliRunner 追加メソッド"`（`rebaseRevision`）にて単一リビジョン `-r` 移動＋`<mergedTipRev>` / `H` 双方の競合検査＋`jj op restore $preOpId` 復元が明記され、`41_work_packages.md:"1c dirty @ 裏 --no-edit マージ＋単一リビジョン jj rebase -r"` および `WP-1` 単体テストケースまで一貫同期済み。 |
| **`RV-002`** | **解消** | ① `42_spec_domain_and_jj_mainline_ops.md:"bool get isPostApprovalIntegrationEscalation =>"` および `:"card.isPostApprovalIntegrationEscalation == true のカード"` にて、一度独立レビュー承認 `done` を経て本流統合からエスカレーションされたカードに限り競合解消後の `conflict \| needsInput \| blocked -> done` 復帰を許可し、未承認の通常 `conflict` / `blocked` カードは `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否して SoD を厳格維持する規則が確定。<br>② `42_spec_runtime_integrator_deps_and_finalizer.md:"PendingInputPrompt(question:"` にて実コード `board_card.dart` の `pendingInput`（`clearPendingInput: true`, `requestedAtUtc: nowUtc`）と完全一致（全計画文書で旧誤記 `pendingInputPrompt` が `0` 件であることを確認）。<br>③ `42_spec_syscalls_acp_workbench_and_skill.md:"[本流へ再統合] ボタン"` および `41_work_packages.md` `WP-1`/`WP-2`/`WP-4` に `state === 'blocked'`（統合失敗エスカレーション時）の表示条件が同期済み。 |
| **`RV-003`** | **解消** | `42_spec_runtime_integrator_deps_and_finalizer.md:"90_status.md 状態検証（実書式 state: accepting 準拠）"`・`:"全 今回実装 REQ の Acceptance 合格検証（ID / REQ 列およびセル装飾対応）"`・`:"- **統合状態**: \`統合済み\`"` と、`42_spec_syscalls_acp_workbench_and_skill.md:"references/templates_receipt_90.md 改訂内容"` および `41_work_packages.md` `WP-2`/`WP-5` において、先頭 `state: accepting` → `state: done`（箇条書き無し正規形）、`ID` 列ヘッダ＆バッククォート／太字除去、`^##\s+本流統合状態`（括弧注記維持）配下の太字＋バッククォート 6 項目キーが 1 文字単位で完全一致していることを確認。 |
| **`RV-004`** | **解消** | ① `42_spec_runtime_integrator_deps_and_finalizer.md:"BoardCoordinator.waitForIdle({Duration? timeout}):"` にて未定義の `learningHooks.isIdle` / `waitForIdle` が除去され、既存テスト互換の `{Duration? timeout}` シグネチャを維持した `eventBus` ⇄ `integrator` ＋ `chatNotificationBridge.waitForIdle()` 収束ループに統一。<br>② 同文書 `:"!eventBus.isCardActive(c.cardId)"` にて実メソッド名 `isCardActive` に修正。<br>③ 同文書 `:"ECONFLICT: TASK_HAS_DESCENDANTS"`、`42_spec_syscalls_acp_workbench_and_skill.md:"_fm_agent_os/board_delete"`、`41_work_packages.md` `WP-2`/`WP-3`/`WP-4` にて子カードレコード残存時の削除拒否コードが既存テスト契約 `TASK_HAS_DESCENDANTS` に統一（旧 `HAS_DESCENDANT_TASKS` 残存 `0` 件）。 |
| **`RV-005`** | **解消** | ① `42_spec_runtime_integrator_deps_and_finalizer.md:"final approvalReq = ApprovalRequest("` が変更禁止の `packages/agent_kernel/lib/src/approval_gate.dart` 実コンストラクタ（`required String requestId`, `required Map<String, dynamic> argsSummary`, `List<Map<String, dynamic>> content`）と完全型一致。<br>② `BoardCoordinator.squashPlanCommits`（`WP-2`）と `_fm_agent_os/board_plan_squash`（`42_spec_syscalls_acp_workbench_and_skill.md:"auditLogger: session.bootstrap.auditLogger"`、`WP-3`）の共有シグネチャに `AuditLogger? auditLogger` が追加され、`packages/agent_kernel/lib/src/audit_logger.dart` 実在の `AuditLogger.logSyscall(SyscallAuditRecord(..., syscallName: 'board_plan_squash', decision: AuditDecision.approvedByUser / deniedByUser, ...))` で `syscalls.jsonl` へ記録可能であることを確認（実装時は `SyscallAuditRecord` の実フィールド名 `syscallName` を指定）。<br>③ `42_spec_syscalls_acp_workbench_and_skill.md:"'autoApproved': true フィールドを明示付与"` および `41_work_packages.md` `#33` / `WP-4` で `kanban_acp_bridge.dart` の `permission_auto_approved` イベント監査フラグが完結。 |
| **`RV-006`** | **解消** | ① `42_spec_domain_and_jj_mainline_ops.md:"toStackedTaskNode({Pid? activePid}) の有効リビジョン投影"` および `:"3.6 JjDriver.diffForTask の WS アーカイブ後・プラン一括 Squash 後フォールバック"` にて、`ws-card-*` 削除後および一括 `squash` 後もメインリポジトリ履歴（`squashedChangeId ?? workingChangeId` / `squashedCommitId ?? commitId`、`forceIgnoreWorkingCopy: true`）から非破壊で差分取得する仕様を新ファイル追加なしで確立。<br>② `42_spec_runtime_integrator_deps_and_finalizer.md:"focusTask 内の driver.inspectTaskNodeMetadata 呼び出し"` にて `workspaceArchived == true`（またはディレクトリ不在）時の `jj -R` スキップが明記され、`41_work_packages.md` `WP-1`/`WP-2` および `42_spec_syscalls_acp_workbench_and_skill.md` §6 #3.4 の実機 E2E 検証項目まで同期済み。 |
| **`RV-007`** | **解消** | `42_spec_syscalls_acp_workbench_and_skill.md` の全 4 箇所を実コード・`mise.toml` と再照合し、① `allowedUpdateKeys`（`acp_server_test.dart` 実定義の 13 キー完全一致）、② `X-CSRF-Token`（`KanbanCsrfGuard` 実ヘッダ名一致）、③ 上流 7 スキル `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/` 実ディレクトリ名一致、④ AOT 3 バイナリ `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` および `GET /api/state` 一致（旧誤記トークン全件 `0` 件）を確認。 |

### 5.3 差分改訂に伴う退行・排他所有権・実行可能性の最終確認

1. **旧誤記トークン残存スキャン**: `40_specification.md`・`41_work_packages.md`・`42_spec_*.md` 3 本に対し、初回指摘した 13 種の誤記パターン（`pendingInputPrompt`, `learningHooks.isIdle`, `learningHooks.waitForIdle`, `isCardRunning`, `HAS_DESCENDANT_TASKS`, `X-Kanban-Token`, `acp_server.exe`, `kanban_workbench.exe`, `/api/board/list`, `rawInput`, `availableCommands`, `ao-dev-{process`, `rebase -s change_id($wcId)`）を機械検査し、全件 `0` ヒットであることを確認した。
2. **全 47 ファイル排他所有権と Wave 依存整合**: `41_work_packages.md` §3 の全 47 行を機械集計し、重複パス `0` 件・`WP-1 -> WP-2 -> WP-3 -> WP-6` 直列 IF（`isPostApprovalIntegrationEscalation`, `resolveLatestCommittedMainlineBase`, `diffForTask`, `waitForIdle({Duration? timeout})`, `squashPlanCommits(..., AuditLogger? auditLogger)`, `TASK_HAS_DESCENDANTS` / `HAS_UNARCHIVED_DESCENDANT_WORKSPACES`）および並列 `WP-4`・`WP-5` のワイヤ／テンプレート契約が矛盾なく閉じていることを確認した。
3. **最終結論**: 未解消の `Critical` / `Must-fix` / 未知事実はすべて **`0` 件** であり、本計画版 `r1` は次工程 **`implement` への進行準備完了（`ready`）** と独立判定する。
