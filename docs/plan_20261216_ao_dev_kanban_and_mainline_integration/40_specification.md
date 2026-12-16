# 全体仕様書: カンバンカード本流自動統合・実行依存ゲート・プラン一括 Squash・`ao-dev-kanban` 完成化

- 対象プラン: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- 対象要求: `REQ-01`〜`REQ-09`（`30_requirement.md` `A-01`〜`A-07`）
- ベース版: Git `HEAD` / `jj @-` `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`）、`jj 0.48.0` 実測根拠 `docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md`

---

## 1. アーキテクチャ全体像とパッケージ責務境界

7 パッケージ DAG と Pure-Wire 原則（`E3-1`〜`E3-5`）を維持し、隔離 WS `ws-card-<cardId>` で完了（`done`）したカードの本流自動マージ、`dependsOnCardIds` 自動連鎖、`PlanStatusMainlineFinalizer` による原子的プランクローズ、`ApprovalGate` 連動プラン一括 `squash`、および `ws-card-*` 自動アーカイブを一気通貫で実現する。

```mermaid
flowchart TD
  UI["agent_workbench (Pure-Wire REST / WS / UI)"] -->|JSON-RPC + CSRF| ACP["agent_acp (BoardRpcHandlers / CLI)"]
  ACP --> BC["BoardCoordinator (agent_runtime)"]
  BC --> LEDGER["WorkspaceTaskLedger (Level 1 _cardMutex / Dep Gate / Archive)"]
  BC --> BUS["BoardEventBusRunner (Unstarted Root Rebase + Actor Turn)"]
  BC --> INT["BoardMainlineIntegrator (Per-Repo Async FIFO / 3-Layer Idempotency)"]
  INT --> FIN["PlanStatusMainlineFinalizer (Deterministic 90_status & plan_index Close)"]
  INT --> JJ["JjDriver + JjMainlineMergeOps (Level 2 _mutex -> Level 3 JjCliRunner)"]
  BC -->|RingDecision.askUser| GATE["ApprovalGate (Human Approval / Audit)"]
  GATE --> JJ
```

| レイヤ | 責務（やること） | 越権禁止境界（やらないこと） |
|---|---|---|
| `agent_domain` | `BoardCard` 拡張、`BoardIntegrationStatus`、`Plan/Kind` 純粋パーサ、`BoardStateMachine`（`system` 限定 `done` エスカレーション） | `dart:io`・YAML・VCS 依存（`E3-1`） |
| `agent_drivers` | Frontmatter コーデック、`resolveNonDestructiveBaseChangeIdLocked` 2 親 `@` 防御、`JjMainlineMergeOps`（本流マージ・中間 `empty` 掃除・B-1 競合隔離・未着手 `rebase`・一括 `squash`） | `JjCliRunner` 以外の `jj` 起動、`JjDriver._mutex` 以外の多重ロック（`E3-2`） |
| `agent_runtime` | `BoardMainlineIntegrator`、`dependsOnCardIds` 循環検査／遷移ゲート／自動 `ready` 昇格、`PlanStatusMainlineFinalizer`、`ApprovalGate` 連動 `squash`、6 条件自動＆連鎖 `archiveCard`、Syscall 拡張 | LLM による `state: done` 更新、競合時の自動リトライ |
| `agent_acp` | `_fm_agent_os/board_*` 既存 4 RPC 拡張＋新規 4 RPC、`/kanban` CLI 拡張、`_fm_agent_os/board_event` 通知 | `session/update` ルートキーへの独自キー混入（`E3-5`） |
| `agent_workbench` | CSRF 保護 `/api/board/*` 中継、依存選択・統合バッジ・再統合／アーカイブ／削除／Squash UI、`embed_web_assets.dart` 同期 | エンジン型 import（`E3-1`）、外部 URL（`E3-3`）、未検証 POST（`E3-4`） |
| `ao-dev-kanban` | 暫定措置記述の全面撤去、一括起票・自動統合・B-1 競合解消・Finalizer・一括 Squash 手順への改訂 | 上流汎用 `ao-dev-*` 7 スキルへの変更（`REQ-08`） |

---

## 2. ロック階層・優先順位・副作用境界（単一正本表）

- **ロック順序**: 常に **`Level 1 (WorkspaceTaskLedger._cardMutex)` → `Level 2 (JjDriver._mutex / JjRepositoryLockRegistry)` → `Level 3 (JjCliRunner)`** の単方向とし、逆順取得を禁止する。
- **待機中ロック非保持**: `BoardMainlineIntegrator` キュー待機、LLM ターン実行、および `ApprovalGate.evaluate()` 承認待ちの間は Level 1 / Level 2 ロックを保持しない。

| 項目 | 優先順位・副作用ルール |
|---|---|
| `autoIntegrateOnDone` | 明示引数 ＞ `BoardCoordinatorRegistry` 既定 `true`（Workbench/Daemon Mode A/B/C） ＞ `BoardCoordinator` 直接生成時の `store.isBotMode`（Mode A 単体テスト互換）。 |
| 統合キュー取出順 | 同一 `.jj/repo` 内で ① `parentTaskId` 親先行 → ② `Plan/Kind` 順（`plan` → `wp`/`replan`/通常 → `acceptance`） → ③ FIFO 到達順 / `BoardCard.comparePriority`。 |
| 依存検証・遷移ゲート | `dependsOnCardIds` 検証（存在・自己依存・DFS 循環）と `UNMET_CARD_DEPENDENCIES` 検査は **`allocateCardWorkspace` と `store.save` の前** に行い、違反時は副作用ゼロで拒否する。 |
| VCS 無傷保護 | 本流マージと `squash` は直前の `preOpId` を記録し、競合・例外時は即 `jj op restore <preOpId>` で本流 `@`（未確定編集 `H` 含む）を無傷復元する。Git `main` bookmark は移動しない。 |
| Squash 承認後再検証 | `ApprovalGate` 承認後に `<C_base>`・`<planTip>`・ガード①②を再検証し、待機中の履歴変化検知時は無改変で `ECONFLICT: PLAN_SQUASH_STALE_STATE` を返す。 |

---

## 3. 状態機械 × 本流統合ライフサイクルと再起動収束

```mermaid
stateDiagram-v2
  [*] --> backlog
  backlog --> ready: 依存0件 or 全依存(done & 統合完)で自動昇格
  ready --> in_progress: 着手 (未着手ルートWSは最新確定本流へrebase)
  in_progress --> review: 実装完了
  review --> done: 承認 (アンロック後にIntegratorへFIFO投入)
  done --> done: 統合完 (integrated / skipped_empty -> Finalizer -> 6条件AND自動WS回収)
  done --> conflict: system限定 / 本流ベース競合 (B-1でws-card内に隔離)
  done --> needs_input: system限定 / 人間未確定@競合 or Finalizer失敗 or 再起動中断
  done --> blocked: system限定 / jj CLI・ロック障害
  conflict --> in_progress: Bot再実装で競合解消
  conflict --> done: 解消後 board_retry_integrate (1a FF統合)
  needs_input --> done: 要因解消後 board_retry_integrate
```

- **`done` 保護境界**: `BoardActorType.human` / `bot` からの `done -> *` 遷移は全面拒否を維持し、`BoardActorType.system` のみ `done -> conflict | needs_input | blocked` を許可する。
- **再起動収束（`restoreAndReconcile`）**: ① `workspaceArchived == true` カードは WS 検査・`WORKSPACE_MISSING_ON_RESTORE` 降格をスキップし `done` を維持。② `integrationStatus == integrating` 中断カードは自動再実行せず、本流 `jj log` 到達済み（かつ `acceptance` なら Finalizer 済み）なら `integrated` 収束、未達なら `done -> needs_input`（`INTEGRATION_INTERRUPTED_ON_RESTART`）へ遷移する。

---

## 4. 設計項目定義一覧（`D-1801`〜`D-1822`）

D-1801: `BoardCard` 実行依存・本流統合・WS アーカイブ拡張モデルと `Plan/Kind` ヘッダ純粋パーサ
D-1802: `BoardStateMachine` の `BoardActorType.system` 限定 `done` 後エスカレーション遷移ガード
D-1803: `BoardCardMarkdownCodec` Frontmatter 拡張と旧版完全後方互換・秘密情報レダクション
D-1804: `JjWorkspaceManager.resolveNonDestructiveBaseChangeIdLocked` の 2 親 `@` 防御と最新確定本流ベース解決
D-1805: `JjMainlineMergeOps` による本流 `@`（空／非空 `H`）非破壊マージ・中間 `empty` 自動掃除・冪等 revset 判定
D-1806: 本流マージ競合時の `jj op restore` 無傷復元と 2 経路コンフリクト隔離（パターン B-1 vs 人間未確定 `H` 単独衝突分離）
D-1807: 未着手ルートカード作業チェンジの最新確定本流ベース追従リベース操作
D-1808: 多親マージを含むプランコミット群の安全範囲検査（ガード①・②）と非対話 1 コミット一括 `squash` ドライバ操作
D-1809: `BoardCoordinator.transitionCard(done)` 非同期分離と `BoardMainlineIntegrator`（単一 `.jj/repo` FIFO・決定的優先順・3 重冪等・`waitForIdle` 合算）
D-1810: コンフリクト／統合失敗時のカード状態遷移・構造化イベント／チャット通知・解消後 `retryIntegrateCard` フロー
D-1811: `dependsOnCardIds` 作成／一括作成（`tempId` 対応）／更新時の無副作用検証（存在・自己依存・3 色 DFS 循環検出）
D-1812: 「`done` かつ本流統合完了」遷移ゲート（`UNMET_CARD_DEPENDENCIES`）と統合確定直後の `backlog -> ready` 自動昇格・自動ディスパッチ連鎖
D-1813: `BoardEventBusRunner._executeCardImplementation` 着手時の未着手ルートカード最新本流追従と親統合後の `syncCardAndCascade`
D-1814: `PlanStatusMainlineFinalizer` による `Kind: acceptance` 本流マージ直後の決定論的検証とパス限定原子的クローズコミット
D-1815: プラン一括 `squash` の `ApprovalGate`（`RingDecision.askUser`）連携・状態失効再検証・SHA-1 自己参照矛盾回避メタデータ整合
D-1816: 6 条件 AND 自動 `archiveCard(abandonChange: false)`・未アーカイブ子孫判定による親祖先連鎖回収・`restoreAndReconcile` 再起動収束
D-1817: Bot システムコール（`sys_dispatch_card`, `sys_board_update`, `sys_board_list`）の `dependsOnCardIds`・統合状態入出力拡張
D-1818: ACP `_fm_agent_os/board_*` 既存拡張・新規 4 RPC（`board_retry_integrate`, `board_archive`, `board_delete`, `board_plan_squash`）・`board_event` 通知
D-1819: `acp_cli_client` `/kanban` サブコマンド拡張（`--depends-on`, `integrate`, `archive`, `delete`, `plan-squash`）
D-1820: `agent_workbench` Pure-Wire ブリッジ・CSRF 保護 REST API・3 ペインカンバン Web UI 拡張と `embed_web_assets.dart` 同期
D-1821: `misc/skills/ao-dev-kanban/` 3 ファイルの暫定記述全面解消と完成版ワークフロー改訂仕様（上流 `ao-dev-*` 7 本無改変維持）
D-1822: 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・ロック階層・後方互換・単体 AOT 3 `.exe` クリーン `PATH` `E2` 検証契約

---

## 5. `REQ-01`〜`REQ-09` 対応表と分割詳細仕様書マップ

- `42_A`: `42_spec_domain_and_jj_mainline_ops.md`（ドメイン・コーデック・`jj 0.48.0` 本流マージ／競合隔離／リベース／一括 Squash）
- `42_B`: `42_spec_runtime_integrator_deps_and_finalizer.md`（Integrator・依存ゲート・Finalizer・承認連動 Squash・自動 WS アーカイブ）
- `42_C`: `42_spec_syscalls_acp_workbench_and_skill.md`（Syscall・ACP RPC・CLI・Workbench UI・`ao-dev-kanban` 完成改訂・AOT E2E）

| REQ | 要件要旨 | 対応設計項目 | 詳細仕様書 |
|---|---|---|---|
| `REQ-01` | `done` 自動本流マージ・中間 `empty` 掃除・3 重冪等 | `[D-1801]`, `[D-1803]`, `[D-1804]`, `[D-1805]`, `[D-1809]`, `[D-1816]` | `42_A`, `42_B` |
| `REQ-02` | マージ競合時の本流無傷保護と隔離 WS 内解決フロー | `[D-1802]`, `[D-1806]`, `[D-1810]` | `42_A`, `42_B` |
| `REQ-03` | `dependsOnCardIds` ゲート・自動 `ready` 昇格・着手時本流追従 | `[D-1801]`, `[D-1803]`, `[D-1804]`, `[D-1807]`, `[D-1811]`, `[D-1812]`, `[D-1813]` | `42_A`, `42_B` |
| `REQ-04` | `PlanStatusMainlineFinalizer` 原子的クローズ | `[D-1801]`, `[D-1802]`, `[D-1814]` | `42_B` |
| `REQ-05` | 人間承認（`ApprovalGate`）付きプラン一括 `squash` | `[D-1801]`, `[D-1803]`, `[D-1808]`, `[D-1815]`, `[D-1818]` | `42_A`, `42_B`, `42_C` |
| `REQ-06` | `ws-card-*` 6 条件 AND 自動・連鎖回収と再起動収束 | `[D-1801]`, `[D-1803]`, `[D-1816]` | `42_B` |
| `REQ-07` | Syscall・ACP RPC・CLI・Workbench UI 一気通貫拡張 | `[D-1810]`, `[D-1817]`, `[D-1818]`, `[D-1819]`, `[D-1820]` | `42_C` |
| `REQ-08` | `ao-dev-kanban` 暫定記述解消と完成版改訂（上流無改変） | `[D-1821]` | `42_C` |
| `REQ-09` | パッケージ境界・Pure-Wire・ロック階層・後方互換・AOT 維持 | `[D-1801]`〜`[D-1805]`, `[D-1809]`, `[D-1813]`, `[D-1815]`, `[D-1816]`, `[D-1818]`, `[D-1820]`, `[D-1822]` | `42_A`, `42_B`, `42_C` |

---

## 6. 変更・新規ファイル一覧、既存テスト互換性、却下した代替案

### 6.1 対象ファイル一覧

- **`agent_domain`**: `lib/src/board_card.dart`
- **`agent_drivers`**: `lib/src/board/board_card_markdown_codec.dart`, `lib/src/jj/{jj_workspace_manager.dart,jj_cli_runner.dart,jj_driver.dart}`, `lib/src/jj/jj_mainline_merge_ops.dart`（**新規**）, `lib/agent_drivers.dart`
- **`agent_runtime`**: `lib/src/board/board_mainline_integrator.dart`（**新規**）, `lib/src/board/plan_status_mainline_finalizer.dart`（**新規**）, `lib/src/board/{board_coordinator.dart,workspace_task_ledger.dart,board_event_bus_runner.dart,persona_board_syscalls.dart}`, `lib/src/chat/chat_notification_bridge.dart`, `lib/agent_runtime.dart`
- **`agent_acp`**: `lib/src/acp_server.dart`, `lib/src/server/{board_rpc_handlers.dart,acp_rpc_params.dart}`, `lib/src/cli/cli_kanban_and_board_commands.dart`
- **`agent_workbench`**: `lib/src/{kanban_acp_bridge_renewal.dart,kanban_server.dart,kanban_ui_assets.dart}`, `web/{index.html,styles.css,js/01_state_and_api.js,js/05_pane_right_kanban.js,js/08_ws_and_init.js}`
- **`misc/skills/ao-dev-kanban`**: `SKILL.md`, `references/templates_plan.md`, `references/templates_receipt_90.md`

### 6.2 既存テスト影響と後方互換性

- 旧版 Frontmatter（新規 12 キー欠落）は `BoardCard.fromJson` 既定値で 100% 互換読込される。
- `BoardCoordinator` を Mode A で直接生成する既存単体テストは `autoIntegrateOnDone` 既定 `false` により挙動不変。Mode B/C と `AcpServer` 経由テストでは `waitForIdle()` が `integrator.isIdle` を合算待機するためレースを起こさない（`done` 後の `ws-card-*` 物理残存を検査する単体テストは `autoArchiveOnIntegrated: false` または `autoIntegrateOnDone: false` で制御可能）。

### 6.3 却下した主要代替案

1. **競合マージコミットを本流 `@` に残す案（Pattern A）**: 本流作業ツリーに競合マーカーが露出し人間作業を壊すため却下し、`jj op restore`＋カード WS 側へ隔離する Pattern B-1（`[D-1806]`）を採用。
2. **本流 `@` 非空（人間編集中 `H`）時に単純 `jj new @ <W_c>` する案**: `H` が途中確定され作業が分断されるため却下し、`--no-edit` マージ＋`jj rebase -s <H>`（`[D-1805]`）を採用。
3. **`jj squash -o` や `90_status.md` への圧縮後 40 文字 SHA 自己埋め込み**: `jj 0.48.0` に `-o` は存在せず、自身の確定 SHA-1 の同一コミット埋め込みは循環不可能なため、`new --no-edit`＋`squash --from --into -u`＋`rebase -s <wc>` と不変 `squashedChangeId` 記録方式（`[D-1808]`, `[D-1815]`）を採用。
