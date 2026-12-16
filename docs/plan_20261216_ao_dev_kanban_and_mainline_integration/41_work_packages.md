# 41_work_packages.md — ワークパッケージ分解・排他ファイル所有権・依存と検証計画

- **対象プラン**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- **基準ソース版**: Git `HEAD` / `jj @-` `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`, `opId=f08c38392b9c`）
- **対象要求**: `REQ-01` 〜 `REQ-09`（正本: [30_requirement.md](./30_requirement.md) §2）
- **対象設計項目**: `D-1801` 〜 `D-1822`（正本: [40_specification.md](./40_specification.md)、[42_spec_domain_and_jj_mainline_ops.md](./42_spec_domain_and_jj_mainline_ops.md)、[42_spec_runtime_integrator_deps_and_finalizer.md](./42_spec_runtime_integrator_deps_and_finalizer.md)、[42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md)）
- **進捗管理正本**: [90_status.md](./90_status.md)

---

## 1. WP 分解方針・依存 DAG・並列実行計画

### 1.1 分解原則

1. **100% 網羅**: `REQ-01`〜`REQ-09` および `D-1801`〜`D-1822` の全製品コード、バレル公開、単体／統合／E2E テスト、`misc/skills/ao-dev-kanban/` 3 ファイル改訂、現行リファレンス文書の as-built 反映、単体 AOT 3 バイナリ（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）再ビルド、およびクリーン `PATH` 環境での実機 `E2` 確認までを `WP-1`〜`WP-6` に漏れなく割り当てる。
2. **全 WP 横断の完全排他ファイル所有権（重複 `0` 件）**: 並列実行可能な WP 間だけでなく、`WP-1`〜`WP-6` の全 6 WP を通じて編集・新規作成対象ファイル（計 47 ファイル）の所有権を **1 ファイル = 1 WP の完全排他（重複 `0` 件）** に分離する。
3. **単体完了時の静的解析・テスト自己完結境界**: 各 WP は単体完了時点で `mise exec -- dart analyze` が `0 issues` となり、かつ担当パッケージの `dart test`（`WP-4` では `embed_web_assets.dart --check` 含む）が全件グリーンで閉じられる境界とする。
4. **判断規則の単一正本参照**: ロック階層・優先順位・副作用境界・エラーコード等の判断規則は [40_specification.md](./40_specification.md) §2〜§3 および各 `42_spec_*.md` の `[D-18xx]` を唯一の正本として参照し、本書で別表現に書き直さない。
5. **実装完了と独立受け入れの分離**: 各 WP の完了条件は作業結果の自己確認（および `WP-6` での統合確認）であり、`REQ-01`〜`REQ-09` の最終合否判定は実装者・leader から独立した `acceptance` 担当（`fm-dev-acceptance` / `Kind: acceptance` 別ペルソナ）が行う。

### 1.2 依存 DAG と並列実行ウェーブ

```mermaid
flowchart LR
  WP1["WP-1: Domain & Drivers<br/>(D-1801..D-1808)"] --> WP2["WP-2: Runtime Core<br/>(D-1809..D-1816)"]
  WP2 --> WP3["WP-3: Syscalls, ACP RPC & CLI<br/>(D-1817..D-1819)"]
  WP3 --> WP6["WP-6: Real-Daemon E2E, Docs,<br/>AOT 3 .exe & Clean-PATH E2<br/>(D-1822)"]
  WP4["WP-4: Pure-Wire Workbench & UI<br/>(D-1820) [並列開始可]"] --> WP6
  WP5["WP-5: ao-dev-kanban 3 Files & Audit<br/>(D-1821) [並列開始可]"] --> WP6
  WP6 --> ACC["独立 Acceptance 判定<br/>(REQ-01..REQ-09)"]
```

- **今すぐ並列開始できる作業（Wave 1：編集範囲・依存パッケージ完全非重複）**:
  - **`WP-1`**（`agent_domain` + `agent_drivers` 本流マージ／Squash ドライバ）
  - **`WP-4`**（`agent_workbench` Pure-Wire ブリッジ・REST・Web UI・`embed_web_assets.dart` 同期：`agent_wire` のみに依存しエンジン 5 パッケージ非依存のため `WP-1`〜`WP-3` を待たず着手可能）
  - **`WP-5`**（`misc/skills/ao-dev-kanban/` 3 ファイル改訂＋スキル監査テスト：既存 `SkillDirectoryLoader` のみ使用し他 WP ファイルと重複ゼロ）
- **前提完了後に開始する作業**:
  - **`WP-2`**（開始条件: `WP-1` 完了）
  - **`WP-3`**（開始条件: `WP-2` 完了）
  - **`WP-6`**（開始条件: `WP-3`, `WP-4`, `WP-5` のすべてが完了）
  - **独立 `Acceptance`**（開始条件: `WP-6` 完了および証跡回収済み）

### 1.3 WP サマリ一覧と `fm-dev-implement` / `ao-dev-kanban` 実行対応表

| WP ID | 目的（要約） | 対応 REQ | 対応設計 ID | 担当専門役（`fm-dev-implement`） | `ao-dev-kanban` 起票時の先頭ヘッダ & `dependsOnCardIds` |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`WP-1`** | ドメイン拡張・`system` 限定 `done` 後状態機械・Frontmatter コーデック・`jj 0.48.0` 本流マージ／競合隔離／リベース／一括 Squash ドライバ | `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-09` | `D-1801`〜`D-1808` | `fm-dev-develop` | `Plan: docs/plan_20261216_ao_dev_kanban_and_mainline_integration \| Kind: wp`<br>`dependsOnCardIds: []`（Plan 完了後即時 `ready`） |
| **`WP-2`** | `BoardMainlineIntegrator`・`dependsOnCardIds` 循環検査＆自動 `ready` 昇格・未着手ルート最新本流追従・`PlanStatusMainlineFinalizer`・`ApprovalGate` 一括 Squash・6 条件自動＆連鎖 WS 回収 | `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-09` | `D-1809`〜`D-1816` | `fm-dev-develop` | `Plan: docs/plan_20261216_ao_dev_kanban_and_mainline_integration \| Kind: wp`<br>`dependsOnCardIds: ["<WP-1 cardId>"]` |
| **`WP-3`** | Bot システムコール拡張・ACP `_fm_agent_os/board_*` 既存 4 拡張＋新規 4 RPC＋`board_event` 通知・`acp_cli_client` `/kanban` 拡張 | `REQ-02`, `REQ-05`, `REQ-07`, `REQ-09` | `D-1810`, `D-1817`〜`D-1819` | `fm-dev-develop` | `Plan: docs/plan_20261216_ao_dev_kanban_and_mainline_integration \| Kind: wp`<br>`dependsOnCardIds: ["<WP-2 cardId>"]` |
| **`WP-4`** | `agent_workbench` Pure-Wire ブリッジ・CSRF 保護 REST API・3 ペイン Web UI 拡張・`embed_web_assets.dart` 同期＆モックデーモン検証 | `REQ-02`, `REQ-05`, `REQ-07`, `REQ-09` | `D-1820` | `fm-dev-develop` | `Plan: docs/plan_20261216_ao_dev_kanban_and_mainline_integration \| Kind: wp`<br>`dependsOnCardIds: []`（`WP-1` と並列 `ready` 可） |
| **`WP-5`** | `misc/skills/ao-dev-kanban/` 3 ファイル完成版改訂（暫定記述解消）＆スキルロード・上流 `ao-dev-*` 7 本無改変監査テスト | `REQ-08`, `REQ-09` | `D-1821` | `fm-dev-develop` | `Plan: docs/plan_20261216_ao_dev_kanban_and_mainline_integration \| Kind: wp`<br>`dependsOnCardIds: []`（`WP-1`/`WP-4` と並列 `ready` 可） |
| **`WP-6`** | 実デーモン×Workbench 結合 E2E テスト・現行リファレンス文書 as-built 更新・全 7 パッケージ検査・単体 AOT 3 `.exe` 再ビルド＆クリーン `PATH` `E2` 確認 | `REQ-01`〜`REQ-09` | `D-1822`（全 `D-1801`〜`D-1821` 統合検証） | `fm-dev-develop`（統合＋as-built） / `fm-dev-tester`（実機 `E2` 独立検証可） | `Plan: docs/plan_20261216_ao_dev_kanban_and_mainline_integration \| Kind: wp`<br>`dependsOnCardIds: ["<WP-3 cardId>", "<WP-4 cardId>", "<WP-5 cardId>"]` |

---

## 2. `REQ-01`〜`REQ-09` および `D-1801`〜`D-1822` 網羅トレーサビリティ表

### 2.1 要求 ID ⇄ WP・確認方法対応表（`90_status.md` 転記用正本）

| REQ ID | 要求要旨 | 割り当て WP（`90_status.md` `WP` 列） | 対応設計 ID | 確認の完結箇所 |
| :--- | :--- | :--- | :--- | :--- |
| **`REQ-01`** | `done` 時の非同期自動本流マージ・中間 `empty` 掃除・FIFO 直列化・3 重冪等 | `WP-1, WP-2, WP-6` | `D-1801, D-1803, D-1804, D-1805, D-1809, D-1816` | `WP-1`（ドライバ `E1`）→ `WP-2`（Integrator/再起動 `E1`/`E3`）→ `WP-6`（実機 AOT `E2`） |
| **`REQ-02`** | マージ競合時の本流無傷保護・B-1/dirty `@` 状態遷移・解消後再統合 | `WP-1, WP-2, WP-3, WP-4, WP-6` | `D-1802, D-1806, D-1810` | `WP-1`（B-1/`op restore` `E1`/`E3`）→ `WP-2`（状態遷移/通知/再統合 `E1`）→ `WP-3`/`WP-4`（RPC/CLI/UI `E1`）→ `WP-6`（実機 `E2`） |
| **`REQ-03`** | `dependsOnCardIds` 循環検証・未達ブロック・自動 `ready` 昇格・未着手ルート最新本流追従・子 cascade | `WP-1, WP-2, WP-6` | `D-1801, D-1803, D-1804, D-1807, D-1811, D-1812, D-1813` | `WP-1`（モデル/未着手 `rebase` `E1`）→ `WP-2`（DFS/ゲート/一括起票自動連鎖 `E1`）→ `WP-6`（実機連鎖 `E2`） |
| **`REQ-04`** | `Kind: acceptance` 2 段階確定と決定論的 `PlanStatusMainlineFinalizer` 自動クローズ | `WP-1, WP-2, WP-6` | `D-1801, D-1802, D-1814` | `WP-1`（`AoDevCardHeader` `E1`）→ `WP-2`（Finalizer 正常・異常無改変 `E1`）→ `WP-6`（実機クローズ `E2`） |
| **`REQ-05`** | プラン完了時の人間承認（`ApprovalGate` `askUser`）付き複数 WP 一括 `squash` | `WP-1, WP-2, WP-3, WP-4, WP-6` | `D-1801, D-1803, D-1808, D-1815, D-1818` | `WP-1`（ガード①②/圧縮 `E1`）→ `WP-2`（`ApprovalGate` 連動 `E1`）→ `WP-3`/`WP-4`（RPC/CLI/UI `E1`）→ `WP-6`（実機承認 Squash `E2`） |
| **`REQ-06`** | `ws-card-*` 6 条件 AND 自動・親連鎖回収と `workspaceArchived` 再起動保護 | `WP-1, WP-2, WP-6` | `D-1801, D-1803, D-1816` | `WP-1`（永続化 `E1`）→ `WP-2`（`hasUnarchivedDescendantsLocked` 連鎖回収・再起動非劣化 `E1`）→ `WP-6`（実機回収＆再起動 `E2`） |
| **`REQ-07`** | Bot Syscall・ACP RPC・CLI・`acp_kanban_app` REST & 3 ペイン Web UI 拡張 | `WP-2, WP-3, WP-4, WP-6` | `D-1810, D-1817, D-1818, D-1819, D-1820` | `WP-2`（Coordinator API）→ `WP-3`（Syscall/RPC/CLI `E1`）→ `WP-4`（Pure-Wire REST/CSRF/UI `E1`/`E3`）→ `WP-6`（実デーモン HTTP/WS `E2`） |
| **`REQ-08`** | `misc/skills/ao-dev-kanban/` 3 ファイル完成版改訂と上流 `ao-dev-*` 7 本無改変維持 | `WP-5, WP-6` | `D-1821` | `WP-5`（3 ファイル改訂・ローダー＆禁止語監査 `E1`/`E3`）→ `WP-6`（最終 `jj diff` 上流 7 スキル差分ゼロ確認 `E3`） |
| **`REQ-09`** | 7 パッケージ Pure-Wire 境界・ロック階層・後方互換・全テスト・単体 AOT 3 `.exe` 再ビルド＆クリーン `PATH` `E2` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6` | `D-1801`〜`D-1805`, `D-1809`, `D-1813`, `D-1815`, `D-1816`, `D-1818`, `D-1820`, `D-1822` | 各 WP 単体 `analyze`/`test` → `WP-6`（`mise run check` + `mise run build` AOT 3 `.exe` + クリーン `PATH` 実機 `E2` + `stage3_architecture_and_purity_test.dart`） |

### 2.2 設計項目 `D-1801`〜`D-1822` 割当一覧（漏れ・重複チェック）

- **`WP-1`**: `D-1801`, `D-1802`, `D-1803`, `D-1804`, `D-1805`, `D-1806`, `D-1807`, `D-1808`（8 件）
- **`WP-2`**: `D-1809`, `D-1810`（ランタイム遷移・`retryIntegrateCard`）, `D-1811`, `D-1812`, `D-1813`, `D-1814`, `D-1815`, `D-1816`（8 件）
- **`WP-3`**: `D-1817`, `D-1818`, `D-1819`（＋`D-1810` の RPC/CLI 露出）（3 件）
- **`WP-4`**: `D-1820`（1 件）
- **`WP-5`**: `D-1821`（1 件）
- **`WP-6`**: `D-1822`（1 件、全 22 設計項目の結合検証）
- **合計**: `D-1801`〜`D-1822` 全 22 項目すべて割当済み（未割当 `0` 件）。

---

## 3. 全ファイル排他所有権マトリクス（重複 `0` 件証明）

以下の全 47 ファイルはそれぞれ **単一の WP のみ** が編集または新規作成を所有する。他 WP の所有ファイルを編集してはならない（変更が必要と判明した場合は担当内で勝手に越境編集せず leader へ報告すること）。なお、`packages/agent_wire/**`、`packages/agent_kernel/**`、および上流 `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/**` は **全 WP を通じて変更禁止（0 バイト変更）** とする。

| # | リポジトリ相対ファイルパス | 種別 | 所有 WP | 役割・関連設計 ID |
| :---: | :--- | :---: | :---: | :--- |
| 1 | `packages/agent_domain/lib/src/board_card.dart` | 既存編集 | **`WP-1`** | `BoardIntegrationStatus`, `BoardCard` 12 属性, `AoDevCardHeader`, `BoardStateMachine` `system` 限定遷移 (`D-1801`, `D-1802`) |
| 2 | `packages/agent_domain/test/board_card_and_state_machine_test.dart` | 既存編集 | **`WP-1`** | ドメインモデル・ヘッダパーサ・`system` 限定 `done` エスカレーション単体テスト (`D-1801`, `D-1802`) |
| 3 | `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart` | 既存編集 | **`WP-1`** | Frontmatter 12 キー往復・旧版互換・`redactCard` (`D-1803`) |
| 4 | `packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart` | 既存編集 | **`WP-1`** | `resolveNonDestructiveBaseChangeIdLocked` 2 親 `@` 防御・`resolveLatestCommittedMainlineBaseLocked` 新規ルート割当統一 (`D-1804`) |
| 5 | `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart` | 既存編集 | **`WP-1`** | `validJjChangeIdPattern`, `newRevision`, `simplifyParents`, `opRestore`, `rebaseRevision`, `rebaseSource`, `squashRangeInto`, `readConflictedFiles` (`D-1805`〜`D-1808`) |
| 6 | `packages/agent_drivers/lib/src/jj/jj_mainline_merge_ops.dart` | **新規作成** | **`WP-1`** | 本流マージ 1a/1b/1c（`rebase -r` 非循環）・中間 `empty` 掃除・B-1 競合隔離 vs dirty `H` 分離・未着手リベース・一括 Squash (`D-1805`〜`D-1808`) |
| 7 | `packages/agent_drivers/lib/src/jj/jj_driver.dart` | 既存編集 | **`WP-1`** | `runSerialized` 下の本流マージ・未着手リベース・一括 Squash ファサード公開、`diffForTask` アーカイブ／Squash 後メインリポジトリフォールバック (`D-1804`〜`D-1808`) |
| 8 | `packages/agent_drivers/lib/fs_jj_drivers.dart` | 既存編集 | **`WP-1`** | `src/jj/jj_mainline_merge_ops.dart` バレル公開 (`D-1805`〜`D-1808`) |
| 9 | `packages/agent_drivers/lib/agent_drivers.dart` | 既存確認/編集 | **`WP-1`** | `fs_jj_drivers.dart` 経由の公開型再確認（必要時のみ編集） |
| 10 | `packages/agent_drivers/test/board_card_markdown_codec_test.dart` | **新規作成** | **`WP-1`** | コーデック往復・旧版互換・自己依存拒否・レダクション単体テスト (`D-1801`, `D-1803`) |
| 11 | `packages/agent_drivers/test/jj_mainline_merge_ops_test.dart` | **新規作成** | **`WP-1`** | 実 `jj 0.48.0` リポジトリでの 1a/1b/1c・空掃除・B-1/dirty `H` 競合・未着手リベース・一括 Squash テスト (`D-1804`〜`D-1808`) |
| 12 | `packages/agent_runtime/lib/src/board/board_mainline_integrator.dart` | **新規作成** | **`WP-2`** | リポジトリ単位 FIFO キュー・決定的優先順・3 重冪等・競合/失敗遷移 (`D-1809`, `D-1810`) |
| 13 | `packages/agent_runtime/lib/src/board/plan_status_mainline_finalizer.dart` | **新規作成** | **`WP-2`** | `Kind: acceptance` 決定論的 5+1 段階検証とパス限定原子的クローズコミット (`D-1814`) |
| 14 | `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart` | 既存編集 | **`WP-2`** | `BoardEventKind` 拡張、`dependsOnCardIds` DFS 循環検査＆遷移ゲート＆自動昇格、`hasUnarchivedDescendantsLocked` 分離＆6 条件連鎖アーカイブ、`restoreAndReconcile` 再起動収束 (`D-1809`〜`D-1813`, `D-1816`) |
| 15 | `packages/agent_runtime/lib/src/board/board_coordinator.dart` | 既存編集 | **`WP-2`** | `autoIntegrateOnDone` 配線、`waitForIdle` 合算、`retryIntegrateCard`、`ApprovalGate` 連動 `squashPlanCommits`、`dispose` 安全停止 (`D-1809`, `D-1810`, `D-1815`, `D-1816`) |
| 16 | `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart` | 既存編集 | **`WP-2`** | `_executeCardImplementation` 着手時の未着手ルート最新確定本流追従＆レビュアー承認 `done` 経路連動 (`D-1809`, `D-1813`) |
| 17 | `packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart` | 既存編集 | **`WP-2`** | コンフリクト／統合失敗エスカレーション時のチャット通知拡張（既存正常 `done` 通知件数の後方互換維持） (`D-1810`) |
| 18 | `packages/agent_runtime/lib/agent_runtime.dart` | 既存編集 | **`WP-2`** | `board_mainline_integrator.dart`, `plan_status_mainline_finalizer.dart` バレル公開 |
| 19 | `packages/agent_runtime/test/board_mainline_integrator_test.dart` | **新規作成** | **`WP-2`** | FIFO・優先順・3 重冪等・B-1/dirty `@` 競合遷移・`retryIntegrateCard` テスト (`REQ-01`, `REQ-02`) |
| 20 | `packages/agent_runtime/test/board_card_dependencies_test.dart` | **新規作成** | **`WP-2`** | 循環検証・未達ブロック・一括起票エンドツーエンド自動昇格＆最新本流追従・親子 cascade テスト (`REQ-03`) |
| 21 | `packages/agent_runtime/test/plan_status_mainline_finalizer_and_squash_test.dart` | **新規作成** | **`WP-2`** | Finalizer 正常／異常無改変・`ApprovalGate` 連動プラン一括 Squash テスト (`REQ-04`, `REQ-05`) |
| 22 | `packages/agent_runtime/test/board_workspace_auto_archive_test.dart` | **新規作成** | **`WP-2`** | 6 条件 AND 自動回収・ボトムアップ親連鎖回収・`restoreAndReconcile` 再起動保護＆中断収束テスト (`REQ-01`, `REQ-06`) |
| 23 | `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart` | 既存編集 | **`WP-3`** | `sys_dispatch_card`, `sys_board_update`, `sys_board_list` の `dependsOnCardIds`・統合状態入出力拡張 (`D-1817`) |
| 24 | `packages/agent_runtime/test/persona_board_syscalls_dependencies_test.dart` | **新規作成** | **`WP-3`** | Bot システムコール `dependsOnCardIds`・未達時 `backlog` 自動待機・統合メタデータ単体テスト (`D-1817`) |
| 25 | `packages/agent_acp/lib/src/server/acp_rpc_params.dart` | 既存編集 | **`WP-3`** | `optionalStringList` 等の型安全 RPC パラメータリーダ補完 (`D-1818`) |
| 26 | `packages/agent_acp/lib/src/server/board_rpc_handlers.dart` | 既存編集 | **`WP-3`** | 既存 4 RPC 拡張＋新規 4 RPC (`board_retry_integrate`, `board_archive`, `board_delete`, `board_plan_squash`) (`D-1818`) |
| 27 | `packages/agent_acp/lib/src/acp_server.dart` | 既存編集 | **`WP-3`** | 新規 4 RPC ルーティング登録・`_fm_agent_os/board_event` 新規 5 `kind` 通知配線 (`D-1818`) |
| 28 | `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart` | 既存編集 | **`WP-3`** | `/kanban` `--depends-on`, 一覧/詳細表示拡張, `integrate`, `archive`, `delete`, `plan-squash` (`D-1819`) |
| 29 | `packages/agent_acp/lib/src/cli/cli_slash_commands.dart` | 既存編集 | **`WP-3`** | `/help` の `/kanban` サブコマンド一覧テキスト更新 (`D-1819`) |
| 30 | `packages/agent_acp/lib/src/cli/cli_session_renderer.dart` | 既存編集 | **`WP-3`** | `_fm_agent_os/board_event` 新規 5 `kind` の CLI 表示対応 (`D-1818`, `D-1819`) |
| 31 | `packages/agent_acp/test/acp_board_mainline_integration_rpc_test.dart` | **新規作成** | **`WP-3`** | 既存 4＋新規 4 ACP RPC・`session/request_permission` 承認連動・`board_event` テスト (`REQ-05`, `REQ-07`) |
| 32 | `packages/agent_acp/test/cli_kanban_mainline_commands_test.dart` | **新規作成** | **`WP-3`** | `acp_cli_client` `/kanban` 新規オプション・新規 4 サブコマンドテスト (`REQ-07`) |
| 33 | `packages/agent_workbench/lib/src/kanban_acp_bridge.dart` | 既存編集 | **`WP-4`** | `createBoardCard` `dependsOnCardIds` 透過、`_normalizeCard` 新規 12 属性＋`unmetDependencyCardIds` 正規化、`board_event` 透過、`permission_auto_approved` への `autoApproved: true` 明示付与 (`D-1820`) |
| 34 | `packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart` | 既存編集 | **`WP-4`** | `boardRetryIntegrate`, `boardArchive`, `boardDelete`, `boardPlanSquash` および `update`/`batch_create` 透過 (`D-1820`) |
| 35 | `packages/agent_workbench/lib/src/kanban_server.dart` | 既存編集 | **`WP-4`** | `KanbanCsrfGuard` 付き `POST /api/board/{retry_integrate,archive,delete,plan_squash}` と `400`/`403`/`404`/`409` マッピング (`D-1820`) |
| 36 | `packages/agent_workbench/web/index.html` | 既存編集 | **`WP-4`** | 先行依存カード選択 UI・詳細モーダル操作領域 (`D-1820`) |
| 37 | `packages/agent_workbench/web/styles.css` | 既存編集 | **`WP-4`** | 依存待機バッジ・本流統合ステータス・WS 回収バッジ・操作ボタン CSS (`D-1820`) |
| 38 | `packages/agent_workbench/web/js/01_state_and_api.js` | 既存編集 | **`WP-4`** | 新規 4 REST API 呼び出しヘルパ・状態管理 (`D-1820`) |
| 39 | `packages/agent_workbench/web/js/05_pane_right_kanban.js` | 既存編集 | **`WP-4`** | 依存選択・バッジ描画・再統合／アーカイブ／削除／プラン一括 Squash ボタン（DOM XSS 無害構築） (`D-1820`) |
| 40 | `packages/agent_workbench/web/js/08_ws_and_init.js` | 既存編集 | **`WP-4`** | `board_event` 新規 5 `kind` の WebSocket リアルタイム反映 (`D-1820`) |
| 41 | `packages/agent_workbench/lib/src/kanban_ui_assets.dart` | 生成同期 | **`WP-4`** | `embed_web_assets.dart` による決定論的埋め込み生成物 (`D-1820`, `REQ-09`) |
| 42 | `packages/agent_workbench/test/kanban_mainline_integration_bridge_and_ui_test.dart` | **新規作成** | **`WP-4`** | Pure-Wire モックデーモンによる REST/CSRF/エラーマッピング/UI アセット/XSS/`embed_web_assets --check` テスト (`REQ-07`, `REQ-09`) |
| 43 | `misc/skills/ao-dev-kanban/SKILL.md` | 既存編集 | **`WP-5`** | 暫定記述撤去・一括起票＆自動統合＆B-1 競合＆Finalizer＆一括 Squash 完成版プロトコル (`D-1821`) |
| 44 | `misc/skills/ao-dev-kanban/references/templates_plan.md` | 既存編集 | **`WP-5`** | 4 `Kind` 必須ヘッダ・`dependsOnCardIds` 起票例・`Acceptance` `state: accepting` 提出契約 (`D-1821`) |
| 45 | `misc/skills/ao-dev-kanban/references/templates_receipt_90.md` | 既存編集 | **`WP-5`** | 暫定バナー削除・Finalizer 出力 6 項目＆`squashedChangeId` 記録形式整合 (`D-1821`) |
| 46 | `packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` | **新規作成** | **`WP-5`** | `SkillDirectoryLoader` ロード・`required_capabilities`・暫定禁止語 0 件・参照リンク監査テスト (`REQ-08`) |
| 47 | `packages/agent_workbench/test/kanban_mainline_integration_daemon_e2e_test.dart`<br>＋現行文書 `docs/{ref_app.md,ref_cli.md,ref_kernel.md,feature.md}` | **新規作成** ＋ 既存文書更新 | **`WP-6`** | 実 `agent_os_daemon` × `KanbanServer` 一気通貫 E2E テスト＋現行リファレンス as-built 更新＋AOT 3 `.exe` クリーン `PATH` `E2` 確認 (`D-1822`) |

---

## 4. 各ワークパッケージ詳細定義（`WP-1` 〜 `WP-6`）

---

### `WP-1`: ドメイン拡張・`system` 限定状態機械・Frontmatter コーデック・`jj 0.48.0` 本流マージ＆一括 Squash ドライバ

- **WP-ID / 目的 / 対応 REQ**:
  - `WP-1` / `agent_domain` のカードモデル・状態機械拡張と、`agent_drivers` の Frontmatter 永続化および `jj 0.48.0` 実測準拠の本流マージ・中間 `empty` 掃除・B-1 競合隔離・未着手ルートリベース・プラン一括 Squash ドライバ操作を確立する / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-09`（対応設計: `[D-1801]`〜`[D-1808]`）
- **必要な入力・参照版**:
  - 基準ソース版: `e97dfab651c5261ec5485c395b8645cfd62336c4`
  - 正本仕様: [40_specification.md](./40_specification.md) §1〜§4、[42_spec_domain_and_jj_mainline_ops.md](./42_spec_domain_and_jj_mainline_ops.md) §1〜§4（`[D-1801]`〜`[D-1808]`）
  - 実測根拠: [docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md](../cheatsheet/jj_mainline_card_merge_and_plan_squash.md)
- **開始条件・依存**:
  - 依存 WP なし（即時着手可能。`WP-4`, `WP-5` と並列実行可能）。
- **変更する範囲（排他所有ファイル）と維持する振る舞い**:
  - **編集・新規作成ファイル**: §3 マトリクス `#1`〜`#11` の 11 ファイルのみ。
  - **維持する振る舞い**:
    - `agent_domain` の Pure Dart 純粋性（`E3-1`: `dart:io`・`package:yaml`・ドライバへの import `0` 件）。
    - `BoardActorType.human` / `bot` による `done -> *` 遷移の全面拒否（`ECONFLICT: INVALID_BOARD_TRANSITION`）維持。
    - `BoardCardMarkdownCodec.currentSchemaVersion = 1` 維持および新規 12 キーを持たない旧版カード Frontmatter / JSON の 100% 後方互換デコード。
    - 全 `jj` プロセス起動の `JjCliRunner` 集約と `JjDriver._mutex` / `JjRepositoryLockRegistry` 直列化（`E3-2`）、Colocated Git の `main` 等ローカル bookmark 非移動。
- **作る成果・具体的な実装タスク**:
  1. **`agent_domain` 拡張（`[D-1801]`, `[D-1802]`）**:
     - `BoardIntegrationStatus`（`isSatisfiedForDependency`, `tryParse` 含む）、`BoardCard` の新規 12 フィールド（`dependsOnCardIds`, `integrationStatus`, `integratedCommitId`, `integrationMergeChangeId`, `finalizerChangeId`, `finalizerCommitId`, `squashedChangeId`, `squashedCommitId`, `integratedAtUtc`, `integratedBy`, `integrationOpId`, `workspaceArchived`）、`copyWith` センチネル、`validate()`（ID 形式検証・自己依存拒否・順序保持重複除去）、`fromJson` / `toJson` 既定値フォールバック、およびアーカイブ／一括 `squash` 後も有効リビジョン（`squashedChangeId` / `workingChangeId` / `squashedCommitId` / `integratedCommitId` / `commitId`）を辿れる `toStackedTaskNode()` 連携を実装する。
     - `AoDevCardHeader` と `parseAoDevHeader()`（`acceptanceCriteria` 先頭非空行 → `description` 先頭非空行、`planDir` 正規化・`..`/ドライブレター拒否）、ならびに `BoardDiscussionEntry` / `PendingInputPrompt` の追加定数を実装する。
     - `BoardStateMachine.evaluateTransition` で以下を実装する（`RV-002` 整合）:
       - `BoardActorType.system` のみ `done -> conflict | needsInput | blocked` を許可する（`human` / `bot` からの `done -> *` は従来どおり拒否）。
       - **一度独立レビュー承認を経て本流統合エスカレーションされたカード（`state` が `conflict | needsInput | blocked` かつ `integrationStatus` が `conflict | failed`［または該当統合系 `diagnosticReason`］）に限定**して、競合・阻害要因解消後の再統合復帰 `conflict | needsInput | blocked -> done` を許可する（一度も独立承認を経ていない通常の `conflict` / `blocked` カードからの直接 `done` 遷移は `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否し職務分掌 SoD を維持）。
       - 再 `done` 到達・復帰時の競合・プロンプト・診断クリアは `BoardCard` の実フィールド名 **`pendingInput`**（`clearPendingInput: true`、`PendingInputPrompt` 生成時は `requestedAtUtc` 必須、`clearDiagnosticReason: true`, `hasConflicts: false`, `conflictedFiles: const []`）を使用する。
  2. **`BoardCardMarkdownCodec` 拡張（`[D-1803]`）**:
     - 新規 12 キーの Frontmatter エンコード／旧版互換デコード、および `redactCard` における `integratedBy` 等の秘密マスク通しを実装する。
  3. **`JjWorkspaceManager`・`JjCliRunner`・`JjMainlineMergeOps`・`JjDriver` 実装（`[D-1804]`〜`[D-1808]`）**:
     - `resolveNonDestructiveBaseChangeIdLocked` に `parents.length <= 1` 条件（2 親以上の空マージコミット `@` で `@-` へ降りて祖先を失う罠の防御）を追加し、人間の単一親未確定編集 `H` を除外して確定本流先端を返す `resolveLatestCommittedMainlineBaseLocked()` を実装したうえで、**新規ルートカード割当（`allocateCardWorkspaceLocked` で明示 `baseChangeId == null` の場合）も `resolveLatestCommittedMainlineBaseLocked()` に統一**して単一親 WIP `H` の上に新規カードを乗せないようにする（`[D-1804]`, `RV-001`）。
     - `JjCliRunner` に `validJjChangeIdPattern` 検証と `newRevision`, `simplifyParents`, `opRestore`, `rebaseRevision`（単一リビジョン `jj rebase -r`）, `rebaseSource`（`jj rebase -s`）, `squashRangeInto`, `readConflictedFiles` を追加する。
     - `jj_mainline_merge_ops.dart` を新規作成し、[42_spec_domain_and_jj_mainline_ops.md](./42_spec_domain_and_jj_mainline_ops.md) §3.3〜§3.5 の手順どおり以下を実装して `JjDriver` / `fs_jj_drivers.dart` から公開する:
       - `integrateCardIntoMainlineLocked`（事前検証、`(::@- ~ root()) & change_id(<W_c>)` 冪等判定、空カード `skippedEmpty`、ケース 1a FF / 1b 2 親マージ＋`jj new @` / **1c dirty `@` 裏 `--no-edit` マージ＋単一リビジョン `jj rebase -r change_id($wcId) -d $mergedTipRev` による非循環並べ替え＆`<mergedTipRev>`・`H` 双方の無競合検証**［`RV-001`］、`preOpId` `jj op restore` ロールバック＋パターン B-1 `ws-card-*` 競合隔離 vs 人間未確定 `H` 単独競合 `mainlineWorkingCopyConflict` 分離）。
       - `rebaseUnstartedCardToLatestMainlineLocked`（`empty == true && conflict == false` ガード、確定本流ベースへの `rebase` + `workspace update-stale`、`pubspecChanged` 判定）。
       - `preflightPlanSquashLocked`（`<planTip>`, `<C_base>`, ガード①無関係コミット混入検査、ガード②中間／先端外部分岐検査、プレビュー diff 生成）および `executePlanSquashLocked`（状態失効 `PLAN_SQUASH_STALE_STATE` 再検証、`new --no-edit` → `squash --from --into -u` → **`rebase -s <wc> -d <squashedChangeId>` による `@` 落下防止** → `90_status.md` パス限定不変 `squashedChangeId` 折り込み、失敗時 `op restore`）。
     - **アーカイブ／一括 `squash` 後の `JjDriver.diffForTask` 状態失効フォールバック（`RV-006`）**:
       - `taskNode.workspaceRoot` がディスク上に存在しない（自動アーカイブで `.agent_os/ws/card_<cardId>` が削除済み）場合、およびプラン一括 `squash` 後に元の `workingChangeId` が圧縮済みの場合でも既存の `[jj diff]`（`_fm_agent_os/jj_diff` / `POST /api/diff`）が成功するよう、メインリポジトリ（`workspaceHostRoot`）に対して有効リビジョン（`squashedChangeId` / `workingChangeId`、不在時は `commitId`）で `diff(forceIgnoreWorkingCopy: true)` を取得するフォールバックを実装する。
  4. **単体・実 `jj` 統合テスト作成**:
     - `board_card_and_state_machine_test.dart`（統合エスカレーション済みカードの `conflict | needsInput | blocked -> done` 再統合復帰許可と未承認カードの SoD 拒否を含む）、`board_card_markdown_codec_test.dart`、`jj_mainline_merge_ops_test.dart`（[42_spec_domain_and_jj_mainline_ops.md](./42_spec_domain_and_jj_mainline_ops.md) §4.2 の全ケースに加え、**「本流 `@` が非空 `H` の状態でカードを起票し、そのまま `done` にしたケース」**［`RV-001`］およびアーカイブ／一括 `squash` 後の `diffForTask` フォールバック検証［`RV-006`］を網羅）を実装する。
- **完了条件・自己確認コマンド**:
  - `mise exec -- dart analyze packages/agent_domain packages/agent_drivers` が `0 issues` であること。
  - `mise exec -- dart test packages/agent_domain/test packages/agent_drivers/test` が `0 fail / 0 skip` で全件 pass すること。
- **統合先・後続への引き渡し**:
  - `WP-2` へ `BoardCard` 新規 12 属性・`AoDevCardHeader`・`BoardStateMachine` `system` 遷移・`JjDriver` の本流マージ／未着手リベース／プラン Squash API を引き渡す。
- **未実施・未解決（実行前に決めること）**:
  - なし（`PT-01` 実機 `jj 0.48.0` 検証済み）。

---

### `WP-2`: `agent_runtime` 本流統合キュー・実行依存ゲート・`PlanStatusMainlineFinalizer`・承認連動 Squash・6 条件自動 WS 回収

- **WP-ID / 目的 / 対応 REQ**:
  - `WP-2` / `done` 承認と非同期分離された `BoardMainlineIntegrator`、`dependsOnCardIds` 循環検査・遷移ゲート・自動 `ready` 昇格・未着手ルートカード最新本流追従、決定論的 `PlanStatusMainlineFinalizer`、`ApprovalGate` 連携プラン一括 Squash、および `hasUnarchivedDescendantsLocked` 分離を含む 6 条件 AND 自動／連鎖 WS 回収と再起動収束を実装する / `REQ-01`〜`REQ-07`, `REQ-09`（対応設計: `[D-1809]`〜`[D-1816]`）
- **必要な入力・参照版**:
  - `WP-1` の完了成果物
  - 正本仕様: [40_specification.md](./40_specification.md) §2〜§3、[42_spec_runtime_integrator_deps_and_finalizer.md](./42_spec_runtime_integrator_deps_and_finalizer.md) §1〜§6（`[D-1809]`〜`[D-1816]`）
- **開始条件・依存**:
  - `WP-1` が完了し、`agent_domain` / `agent_drivers` の静的解析・テストがグリーンであること。
- **変更する範囲（排他所有ファイル）と維持する振る舞い**:
  - **編集・新規作成ファイル**: §3 マトリクス `#12`〜`#22` の 11 ファイルのみ（`persona_board_syscalls.dart` は `WP-3` 所有のため本 WP では編集しない）。
  - **維持する振る舞い**:
    - ロック階層 `Level 1 (_cardMutex) → Level 2 (JjDriver._mutex) → Level 3 (JjCliRunner)` の単方向厳守と、`ApprovalGate.evaluate()` 承認待ち・LLM ターン実行・キュー待機中のロック非保持（[40_specification.md](./40_specification.md) §2）。
    - Mode A で `BoardCoordinator` を直接 `new` する既存単体テストの後方互換（`autoIntegrateOnDone` 未指定時は `store.isBotMode`、`BoardCoordinatorRegistry` 経由では既定 `true`）。
    - **既存チャット通知テスト後方互換の注意**: 既存の `kanban_ledger_shared_board_and_growth_status_test.dart`（`transitionCard -> done` 直後の `ChatTimelineEntryKind.taskNotification` 件数検査）を壊さないよう、正常統合完了・WS 自動回収は `BoardEvent`（`cardIntegrated`, `cardWorkspaceArchived`）で配信し、`ChatNotificationBridge` の追加 `taskNotification` 発火は人間／Bot の介入を要する統合コンフリクト・統合失敗エスカレーション時（`cardIntegrationFailed`）に限定すること。また `BoardCoordinator.dispose()` 時に `BoardMainlineIntegrator` を安全に停止・ドレインしてから `ledger` を破棄し、テスト `tearDown` と非同期統合が競合しないようにすること。
- **作る成果・具体的な実装タスク**:
  1. **`BoardMainlineIntegrator` と `BoardCoordinator` 非同期配線（`[D-1809]`, `[D-1810]`）**:
     - `board_mainline_integrator.dart` を新規作成し、`canonicalStoreKey` 単位の単一優先度付き FIFO キュー（① `parentTaskId` 親先行 → ② `Plan/Kind` 順 `plan -> wp/replan/通常 -> acceptance` → ③ FIFO / `comparePriority`）、3 重冪等ガード、自動リトライ禁止、競合／失敗時の `BoardActorType.system` 限定遷移（パターン B-1: `done -> conflict`、人間 dirty `@` 競合: `done -> needsInput`［実フィールド名 `pendingInput` に `requestedAtUtc` 付き `PendingInputPrompt` を設定］、その他 CLI 障害: `done -> blocked`）を実装する。
     - `BoardCoordinator` に `autoIntegrateOnDone` / `autoArchiveOnIntegrated`、`transitionCard(done)` アンロック後 enqueue、**実コード準拠の `isIdle`（`eventBus.isIdle && integrator.isIdle`）および `waitForIdle({Duration? timeout})`（未定義の `learningHooks` は参照せず、既存 `{Duration? timeout}` シグネチャを維持したまま `eventBus.waitForIdle` ⇄ `integrator.waitForIdle` ＋ `chatNotificationBridge.waitForIdle()` が同時収束するまで待機するタイムアウト付きループ、`RV-004`）** を実装する。
     - 解消後の `retryIntegrateCard`（`RV-002` 整合）を実装する: 受付対象を「`state == done`（未統合）または本流統合エスカレーション後のカード（`state` が `conflict | needsInput | blocked` かつ `integrationStatus` が `conflict | failed`［または該当統合系 `diagnosticReason`］）」に限定し、カード WS スナップショットで `conflict == false` を確認（未解消時は `ECONFLICT: CARD_STILL_HAS_CONFLICTS`）した後に `[D-1802]` の統合復帰 `-> done`（`clearPendingInput: true`, `clearDiagnosticReason: true`）を経て `integrator.enqueueAndWait` を実行する。
  2. **`dependsOnCardIds` 無副作用検証・遷移ゲート・自動 `ready` 昇格・着手時最新本流追従（`[D-1811]`〜`[D-1813]`）**:
     - `WorkspaceTaskLedger` の `createTaskOrCard` / `batchCreateCards`（`tempId` 間依存解決＆Phase 2 トポロジカル採番含む） / `updateCard` において、`allocateCardWorkspace` と `store.save` の **前** に存在確認・自己依存・3 色 DFS 循環検査を行い、違反時は副作用ゼロで `EINVAL`（`DEPENDENCY_CARD_NOT_FOUND` / `DEPENDENCY_CYCLE_DETECTED`）を返す。
     - `isDependencySatisfiedLocked`（`done` かつ `integrationStatus.isSatisfiedForDependency`、さらに `Kind: acceptance` は `finalizerCommitId != null`）による `UNMET_CARD_DEPENDENCIES`（`ECONFLICT`）遷移ゲートと、統合確定直後の `backlog -> ready` 自動昇格＋`enqueueAutoDispatch` を実装する。
     - `BoardEventBusRunner._executeCardImplementation` 着手冒頭での未着手ルートカード最新確定本流 `rebase` 追従（`catchUpUnstartedRootCardToMainline` + `pubspecChanged` 時の `_cardMutex` 外オフライン `pub get`）と、親カード本流統合直後の Stacked 子孫 `syncCardAndCascadeLocked` を実装する。
  3. **`PlanStatusMainlineFinalizer` と `ApprovalGate` 連携プラン一括 Squash（`[D-1814]`, `[D-1815]`）**:
     - `plan_status_mainline_finalizer.dart` を新規作成し、`Kind: acceptance` 本流マージ直後の 5+1 段階事前検証（パス境界、`90_status.md` 状態、全対象 `changeId` 本流到達＆無競合、全 `今回実装` REQ `pass`、`plan_index.md` 対象行存在、人間 dirty `@` 上の当該 2 ファイル非競合）、検証失敗時の 0 バイト無改変 `done -> needsInput`（`PLAN_FINALIZER_FAILED`、実フィールド名 `pendingInput` 設定）、合格時の `90_status.md` ＆ `docs/plan_index.md`（`done`＋UTC `YYYY-MM-DD`）パス限定 `jj commit`（`progress/*.md` 完全保持）を実装する。
       - **`90_status.md` パーサ／出力書式の実テンプレート完全一致（`RV-003`）**: ① 先頭 `state` 行はハイフン無しの正規形 **`state: accepting` → `state: done`**（読み取りは `^(?:-\s*)?state:\s*accepting\b` を許容）、② `## REQの実装・受け入れ`（空白ゆれ許容）表の先頭列ヘッダは **`ID`**（または `REQ`）を許容し、`状態` / `Acceptance` セル値は前後の空白・バッククォート `` ` ``・太字 `**` を除去して判定、③ `^##\s+本流統合状態`（括弧注記許容）配下の 6 項目は `templates_receipt_90.md` と完全一致する **`- **統合状態**: ...` / `- **対象 \`changeId\`**: ...` / `- **確定 \`commitId\`**: ...` / `- **統合手段**: ...` / `- **統合者**: ...` / `- **統合後検証結果**: ...`** の正規書式で読み書きする。
     - `BoardCoordinator.squashPlanCommits` を実装する（`RV-005`・`RV-006` 整合）: 引数に `ApprovalGate? approvalGate` に加えて **`AuditLogger? auditLogger`** を受け取り、所属集合 $P$ 収集 → `preflightPlanSquash` → **ロック解放状態で `agent_kernel` 実コンストラクタ型に準拠した `ApprovalRequest`（`required String requestId`, `Map<String, dynamic> argsSummary`, `List<Map<String, dynamic>> content`［`[{'type': 'content', 'content': {'type': 'text', 'text': preflight.diffPreview}}]`］, `syscallName: 'board_plan_squash'`）を `ApprovalGate.evaluate` へ渡して承認待機**（未接続時 `EPERM: APPROVAL_GATE_REQUIRED`、拒否時 `EPERM: APPROVAL_DENIED`、承認決定を `auditLogger` へ記録） → `executePlanSquash`（待機中変化時 `ECONFLICT: PLAN_SQUASH_STALE_STATE`、`90_status.md` の `- **統合手段**: ...` / `- **確定 \`commitId\`**: ...` への不変 `squashedChangeId` 非循環記録） → 全対象カードへの `squashedChangeId` / `squashedCommitId`（および `integratedCommitId` / `commitId`）保存、`auditLogger` 記録、`BoardEventKind.planSquashed` 発火を実装する。
  4. **子孫判定分離・6 条件 AND 自動／親連鎖アーカイブ・`restoreAndReconcile` 再起動収束（`[D-1816]` — `PT-03` 引き継ぎ & `RV-004`/`RV-006` 整合）**:
     - **`deleteLeafTask` と `archiveCard` の子孫判定分離（必須）**:
       - `deleteLeafTask(cardId)` / `deleteCard` は既存テスト契約どおり `_cards` 内に子カードレコードが 1 件でも残っていれば **`ECONFLICT: TASK_HAS_DESCENDANTS`** で拒否する（`RV-004`；さらに他カードの `dependsOnCardIds` から未完了状態で参照されている場合は `ECONFLICT: REFERENCED_BY_DEPENDENT_CARDS` で拒否）。
       - `archiveCard(cardId)` は新設する **`hasUnarchivedDescendantsLocked(cardId)`** を使用し、未アーカイブの子孫 WS（`!descendant.workspaceArchived`）が残存している場合のみ `ECONFLICT: HAS_UNARCHIVED_DESCENDANT_WORKSPACES` で拒否し、全子孫が `workspaceArchived == true`（または削除済み）であれば親カードの WS アーカイブを許可する。
     - 6 つの AND 条件（条件⑥のアクティブ実行なし判定は実メソッド名 **`!eventBus.isCardActive(c.cardId)`** / `isCardActiveProbe` を使用、`RV-004`）すべてを満たした時点での `archiveCardLocked(abandonChange: false)`（`done` カードへの `abandonChange: true` は `EINVAL: CANNOT_ABANDON_INTEGRATED_CHANGE` で拒否）および葉アーカイブ／削除完了時の **子 → 親 → 祖父母ボトムアップ連鎖自動回収** を実装する。
     - `restoreAndReconcile` で ① `card.workspaceArchived == true` カードの WS 再アタッチ＆`WORKSPACE_MISSING_ON_RESTORE` `blocked` 降格を最優先スキップし（`syncCardAndCascadeLocked` / `listTasksRefreshed` / `disposeWorkspaces` に加え、**`WorkspaceTaskLedger.focusTask` 内の `inspectTaskNodeMetadata`** でも `jj -R <card.workspaceRoot>` 呼び出しをスキップする、`RV-006`）、② `integrationStatus == integrating` クラッシュ中断カードは自動再実行せず本流到達済みなら `integrated` 収束、未到達なら `done -> needsInput`（`INTEGRATION_INTERRUPTED_ON_RESTART`、`pendingInput` 設定）へ安全停止させる。
  5. **ランタイム自動テスト 4 本の新規作成**:
     - `board_mainline_integrator_test.dart`, `board_card_dependencies_test.dart`, `plan_status_mainline_finalizer_and_squash_test.dart`, `board_workspace_auto_archive_test.dart`（[42_spec_runtime_integrator_deps_and_finalizer.md](./42_spec_runtime_integrator_deps_and_finalizer.md) §6 の全検証項目およびアーカイブ／Squash 後の `focusTask` / `diffForTask` 非破壊検証を網羅）を作成する。
- **完了条件・自己確認コマンド**:
  - `mise exec -- dart analyze packages/agent_domain packages/agent_drivers packages/agent_runtime` が `0 issues` であること。
  - `mise exec -- dart test packages/agent_runtime/test`（新規 4 テスト＋`board_persistence_and_restore_test.dart` を含む既存全ランタイムテスト）が `0 fail / 0 skip` で全件 pass すること。
- **統合先・後続への引き渡し**:
  - `WP-3` へ `BoardCoordinator` / `WorkspaceTaskLedger` の全公開 API（`dependsOnCardIds`, `unmetDependencyCardIds`, `integratingCardCount`, `retryIntegrateCard`, `archiveCard`, `deleteCard`［`TASK_HAS_DESCENDANTS` 維持］, `squashPlanCommits`［`AuditLogger? auditLogger` 対応］, 新規 5 `BoardEventKind`）を引き渡す。
- **未実施・未解決（実行前に決めること）**:
  - なし。

---

### `WP-3`: Bot システムコール・ACP `_fm_agent_os/board_*` RPC・`acp_cli_client` `/kanban` コマンド拡張

- **WP-ID / 目的 / 対応 REQ**:
  - `WP-3` / `WP-2` のランタイム機能を Bot システムコール（`sys_dispatch_card`, `sys_board_update`, `sys_board_list`）、ACP JSON-RPC（既存 4 拡張＋新規 4 RPC＋`board_event` ストリーム）、および `acp_cli_client` の `/kanban` サブコマンドへ一気通貫で露出する / `REQ-02`, `REQ-05`, `REQ-07`（AC1・AC2）, `REQ-09`（対応設計: `[D-1810]`, `[D-1817]`, `[D-1818]`, `[D-1819]`）
- **必要な入力・参照版**:
  - `WP-2` の完了成果物
  - 正本仕様: [42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md) §1〜§3（`[D-1817]`〜`[D-1819]`）
- **開始条件・依存**:
  - `WP-2` が完了し、`agent_runtime` の静的解析・テストがグリーンであること。
- **変更する範囲（排他所有ファイル）と維持する振る舞い**:
  - **編集・新規作成ファイル**: §3 マトリクス `#23`〜`#32` の 10 ファイルのみ。
  - **維持する振る舞い**:
    - `groupChatDeniedSyscalls`（グループチャット相談ターン内の `sys_dispatch_card` 拒否）、職務分掌（`SEGREGATION_OF_DUTIES_VIOLATION`）、および Bot から `board_plan_squash`（人間 `askUser` 専用）を直接呼ぶシステムコールを作らない権限境界（`[D-1817]`）。
    - ACP 標準 `session/update` の `params.update` ルートキー純粋性（`E3-5`：新規通知はすべて `_fm_agent_os/board_event` にのみ流す）。
    - 既存 `/kanban` サブコマンド・オプションの後方互換と未知スラッシュコマンド／Bot 専用モードの Fail-Closed 挙動。
- **作る成果・具体的な実装タスク**:
  1. **Bot システムコール拡張（`[D-1817]`）**:
     - `persona_board_syscalls.dart` で `sys_dispatch_card`（`dependsOnCardIds` 追加、未充足依存があり `autoStart: true` の場合はエラー停止させず `initialState: backlog`＋`deferredUntilDependenciesIntegrated: true`＋`unmetDependencyCardIds` で起票）、`sys_board_update`（`dependsOnCardIds` 更新・未達 `ready`/`in_progress` 遷移時の `ECONFLICT: UNMET_CARD_DEPENDENCIES` 構造化返却）、`sys_board_list` 等の返却 JSON（新規統合・依存・アーカイブフィールド一式）を実装し、`persona_board_syscalls_dependencies_test.dart` で検証する。
  2. **ACP `_fm_agent_os/board_*` RPC 拡張・新設（`[D-1818]`）**:
     - `acp_rpc_params.dart`・`board_rpc_handlers.dart`・`acp_server.dart` で既存 `board_{create,batch_create,update,list}`（`board_list` の各カード `unmetDependencyCardIds` 付与およびルート `integratingCardCount` 追加含む）を拡張する。
     - 新規 4 RPC `_fm_agent_os/board_retry_integrate`, `_fm_agent_os/board_archive`（未アーカイブ子孫 WS 残存時 `ECONFLICT: HAS_UNARCHIVED_DESCENDANT_WORKSPACES`）, `_fm_agent_os/board_delete`（子カードレコード残存時は既存契約どおり **`ECONFLICT: TASK_HAS_DESCENDANTS`**、未完了依存参照時は `ECONFLICT: REFERENCED_BY_DEPENDENT_CARDS`、`RV-004`）, **`_fm_agent_os/board_plan_squash`（`onBoardPlanSquash` から `coordinator.squashPlanCommits` へ `approvalGate: session.bootstrap.approvalGate` に加えて `auditLogger: session.bootstrap.auditLogger` を渡して `session/request_permission` 発火とデーモン監査記録を両立させる、`RV-005`）**、および `_fm_agent_os/board_event` の新規 5 `kind` 配信を実装し、`acp_board_mainline_integration_rpc_test.dart` で検証する。
  3. **`acp_cli_client` `/kanban` サブコマンド拡張（`[D-1819]`）**:
     - `cli_kanban_and_board_commands.dart`（および `/help` 表示の `cli_slash_commands.dart`、イベント表示の `cli_session_renderer.dart`）で `/kanban create|update --depends-on`、`/kanban list|show` の統合・依存状態表示、および新規 `/kanban integrate <cardId>`, `/kanban archive <cardId>`, `/kanban delete <cardId> [--keep-change]`, `/kanban plan-squash <planDirOrCardId> [--message "<msg>"]` を実装し、`cli_kanban_mainline_commands_test.dart` で検証する。
- **完了条件・自己確認コマンド**:
  - `mise exec -- dart analyze packages/agent_runtime packages/agent_acp` が `0 issues` であること。
  - `mise exec -- dart test packages/agent_runtime/test/persona_board_syscalls_dependencies_test.dart packages/agent_acp/test`（`stage3_architecture_and_purity_test.dart` を含む全テスト）が `0 fail / 0 skip` で全件 pass すること。
- **統合先・後続への引き渡し**:
  - `WP-6` へ実 `agent_os_daemon` / `acp_cli_client` の全 JSON-RPC・CLI 機能を引き渡す（ワイヤ仕様は `WP-4` と [42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md) §2 で一致済み）。
- **未実施・未解決（実行前に決めること）**:
  - なし。

---

### `WP-4`: `agent_workbench` Pure-Wire ブリッジ・CSRF 保護 REST API・3 ペイン Web UI 拡張＆`embed_web_assets.dart` 同期

- **WP-ID / 目的 / 対応 REQ**:
  - `WP-4` / Pure-Wire 境界（`agent_wire` のみ依存）・CSRF 保護・外部 URL ゼロ・DOM XSS 無害化を維持したまま、`acp_kanban_app`（`agent_workbench`）のブリッジ・REST API・3 ペイン Web UI に依存カード選択・待機／統合バッジ・再統合／アーカイブ／削除／プラン一括 Squash 操作を実装し、`kanban_ui_assets.dart` を同期する / `REQ-02`, `REQ-05`, `REQ-07`（AC3）, `REQ-09`（対応設計: `[D-1820]`）
- **必要な入力・参照版**:
  - 基準ソース版: `e97dfab651c5261ec5485c395b8645cfd62336c4`
  - 正本仕様: [42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md) §2（ワイヤ契約）および §4（`[D-1820]` REST・Web UI 仕様）
- **開始条件・依存**:
  - **依存 WP なし（即時着手可能。`WP-1`〜`WP-3` および `WP-5` と完全並列実行可能）**。
  - ※ 単体検証は `InMemoryByteStreamPair` + `WireJsonRpcPeer` モックデーモンで行うため、エンジン側の実装完了を待たずに `packages/agent_workbench` 単体で完結検証できる（実 `agent_os_daemon` とのプロセス結合 E2E は `WP-6` で実施）。
- **変更する範囲（排他所有ファイル）と維持する振る舞い**:
  - **編集・新規作成ファイル**: §3 マトリクス `#33`〜`#42` の 10 ファイルのみ（`packages/agent_workbench/pubspec.yaml` は変更禁止）。
  - **維持する振る舞い**:
    - Pure-Wire 境界（`E3-1`: `agent_domain` / `agent_kernel` / `agent_drivers` / `agent_runtime` / `agent_acp` への依存 `0` 件）。
    - 外部 URL ゼロ（`E3-3`: `web/**` および生成後 `kanban_ui_assets.dart` 内にコメントを含め `http://`・`https://` 文字列 `0` 件）。
    - 全 `/api/*`（新規 4 POST ルート含む）および `/ws` への `KanbanCsrfGuard`（`X-CSRF-Token`＋`Origin` 検証、欠落・不一致時 `403`）適用、厳格 CSP、`document.createElement` + `textContent` による DOM XSS 無害構築（未サニタイズ `innerHTML` 禁止、`E3-4`）。
- **作る成果・具体的な実装タスク**:
  1. **Pure-Wire ブリッジ拡張（`kanban_acp_bridge.dart`, `kanban_acp_bridge_renewal.dart`）**:
     - `createBoardCard`, `updateBoardCard`, `batchCreateBoardCards` で `dependsOnCardIds` を透過し、`_normalizeCard` で新規 12 属性＋`unmetDependencyCardIds` を欠落なく正規化し、`board_list` の `integratingCardCount` と `_fm_agent_os/board_event` の新規 5 `kind` を透過する。
     - `boardRetryIntegrate`, `boardArchive`, `boardDelete`, `boardPlanSquash`（`sessionId` 必須付与）の 4 ブリッジメソッドを実装する。
     - `kanban_acp_bridge.dart` の自動承認（`allow_once` / `allow_always`）応答時に送出する `'type': 'permission_auto_approved'` イベントのすべての経路に **`'autoApproved': true`** フィールドを明示付与する（`RV-005`, `REQ-05` AC3 整合）。
  2. **CSRF 保護 HTTP REST エンドポイント拡張（`kanban_server.dart`）**:
     - `POST /api/board/retry_integrate`, `POST /api/board/archive`, `POST /api/board/delete`, `POST /api/board/plan_squash` を `KanbanCsrfGuard` 保護下で追加する。
     - `_sendRpcError` で `ECONFLICT`（既存の `TASK_HAS_DESCENDANTS` に加え、`UNMET_CARD_DEPENDENCIES`, `CARD_STILL_HAS_CONFLICTS`, `HAS_UNARCHIVED_DESCENDANT_WORKSPACES`, `REFERENCED_BY_DEPENDENT_CARDS`, `PLAN_SQUASH_UNSAFE_RANGE`, `PLAN_SQUASH_STALE_STATE` 等）→ HTTP `409`、`EPERM`（`APPROVAL_DENIED` 等）→ HTTP `403`、`ENOENT` → HTTP `404`、`EINVAL` → HTTP `400` にマッピングし、`data` 内の構造化詳細（`unmetDependencyCardIds`, `conflictedFiles`, `unrelatedCommits` 等）をレスポンス JSON に保持する。
  3. **3 ペインカンバン Web UI 拡張（`web/index.html`, `web/styles.css`, `web/js/{01_state_and_api,05_pane_right_kanban,08_ws_and_init}.js`）**:
     - カード作成・編集モーダルおよびタスク分解プレビューへの先行依存カード（`dependsOnCardIds`）マルチセレクト UI 追加。
     - カンバンカード上の `⏳ 依存待機 (N)` バッジ、`409 UNMET_CARD_DEPENDENCIES` 時の明示エラー表示、および本流統合・WS 回収ステータスバッジ（`integrating` / `integrated` / `squashed` / `skipped_empty` / `conflict` / `failed` / `workspaceArchived`）表示。
     - カード詳細モーダル／ドロワーの **`[本流へ再統合]` ボタン**（表示条件: 未統合 `done`、`state === 'conflict'`、統合系 `needs_input`［`MAINLINE_WORKING_COPY_CONFLICT` / `PLAN_FINALIZER_FAILED` / `INTEGRATION_INTERRUPTED_ON_RESTART`］、および **統合失敗エスカレーション後の `state === 'blocked' && (integrationStatus === 'failed' || diagnosticReason === 'MAINLINE_INTEGRATION_FAILED')`**、`RV-002`）、`[WSアーカイブ]`, `[カード削除]`, `[プラン一括 Squash]`（既存の WebSocket `permission_request` 承認モーダルと連動）ボタン実装、および `08_ws_and_init.js` での新規 `board_event` 5 `kind` リアルタイム反映。
  4. **Web アセット埋め込み同期（必須手順 — `PT-03` 引き継ぎ事項）**:
     - `web/` 配下の編集完了後、**必ず同一 WP 内で以下を順番に実行**して `packages/agent_workbench/lib/src/kanban_ui_assets.dart` を再生成・一致検証すること:
       1. `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart`
       2. `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`
  5. **Pure-Wire ブリッジ・サーバー・UI 単体テスト作成**:
     - `kanban_mainline_integration_bridge_and_ui_test.dart` を新規作成し、モックデーモンに対する全拡張／新規 REST ルート（正常系・`400`/`403` CSRF 欠落/`404`/`409` 構造化詳細）、UI アセットコンポーネント存在・XSS 無害化・`https?://` `0` 件・`embed_web_assets.dart --check` を検証する。
- **完了条件・自己確認コマンド**:
  - `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check` が終了コード `0` で成功すること。
  - `mise exec -- dart analyze packages/agent_workbench` が `0 issues` であること。
  - `mise exec -- dart test packages/agent_workbench/test` が `0 fail / 0 skip` で全件 pass すること。
- **統合先・後続への引き渡し**:
  - `WP-6` へ実 `agent_os_daemon` との結合 E2E および `build/acp_kanban_app.exe` AOT コンパイル可能な Web UI 資産一式を引き渡す。
- **未実施・未解決（実行前に決めること）**:
  - なし。

---

### `WP-5`: `misc/skills/ao-dev-kanban/`（3 ファイル）完成版改訂とスキルローダー・上流無改変監査テスト

- **WP-ID / 目的 / 対応 REQ**:
  - `WP-5` / `misc/skills/ao-dev-kanban/` 配下 3 ファイルから旧暫定措置・未実装記述を全面解消して今回の完成版ランタイム動作と 100% 整合させるとともに、上流 `ao-dev-*` 7 スキルが無改変であることとスキルローダー互換性を自動テストで保証する / `REQ-08`, `REQ-09`（対応設計: `[D-1821]`）
- **必要な入力・参照版**:
  - 基準ソース版: `e97dfab651c5261ec5485c395b8645cfd62336c4`
  - 正本仕様: [30_requirement.md](./30_requirement.md) §2 `REQ-08`、[42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md) §5（`[D-1821]`）
- **開始条件・依存**:
  - **依存 WP なし（即時着手可能。`WP-1`〜`WP-4` と完全並列実行可能）**。
- **変更する範囲（排他所有ファイル）と維持する振る舞い**:
  - **編集・新規作成ファイル**: §3 マトリクス `#43`〜`#46` の 4 ファイルのみ。
  - **維持する振る舞い**:
    - **上流 `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/` 配下の全ファイルは 1 バイトも編集禁止（差分 `0` 件）**。
    - `SKILL.md` Frontmatter の `name: ao-dev-kanban` および `metadata.required_capabilities: [read, vcsRead]`、`card:*` かつ Light / Full 専用位置付け、全 `Kind` でのカード内 `sys_spawn` 禁止、`Kind: wp` の `90_status.md` 本体編集禁止＆1 カード 1 ファイル `progress/<cardId>.md` receipt 9 項目保持、`Kind: acceptance` の完全別人 `assignee` 強制、`--skills-dir misc/skills` 未指定時の `/workspace/misc/skills/ao-dev-kanban/...` 直接 `read_file` フォールバック案内（`A4` 合意整合）の完全維持。
- **作る成果・具体的な実装タスク**:
  1. **`misc/skills/ao-dev-kanban/SKILL.md` 完成版改訂（`[D-1821]` §5.1）**:
     - 「未実装」「機能拡張待ち」「暫定措置」「手動統合待ちエスカレーション」等の旧暫定記述を全文から `0` 件にする。
     - ① `dependsOnCardIds` 付き一括起票（`sys_dispatch_card` / `board_batch_create`）と先行本流統合完了による自動 `backlog -> ready` 昇格＆未着手ルート最新確定本流 `rebase` 追従、② `done` 承認直後の `BoardMainlineIntegrator` による `jj new` 自動本流マージ＆中間 `empty` 自動掃除＆`ws-card-*` 自動アーカイブ回収（`abandonChange: false`）、③ パターン B-1 競合隔離（`done -> conflict`）および人間 dirty `@` 単独競合（`done -> needs_input`）からの解消・再統合手順、④ `Kind: acceptance` カードでの `state: accepting` 提出契約と本流マージ直後の `PlanStatusMainlineFinalizer` による `90_status.md`（`state: done`＋6 項目）＆`docs/plan_index.md` 自動クローズ、⑤ プラン完了後の `ApprovalGate`（`askUser`）承認付き一括 `squash` オプション運用を明文化する。
  2. **`references/templates_plan.md`・`references/templates_receipt_90.md` 改訂（`[D-1821]` §5.2〜§5.3）**:
     - `templates_plan.md`: `Plan` / `WP` / `Acceptance` / `Replan` 全 4 テンプレートの先頭行必須ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: <plan|wp|acceptance|replan>`、`dependsOnCardIds` 指定例、`Acceptance` の `state: accepting` 提出契約へ統一する。
     - `templates_receipt_90.md`: 先頭の暫定措置バナーを完全撤去し、先頭ハイフン無しの正規形 `state: accepting` / `state: done`、受け入れ表の `ID` 列ヘッダ、および `PlanStatusMainlineFinalizer` が出力する `## 本流統合状態` 6 項目フォーマット（`- **統合状態**: ...` / `- **対象 \`changeId\`**: ...` / `- **確定 \`commitId\`**: ...` 等、`RV-003`）ならびに `board_plan_squash` 実行時の `squashedChangeId` 記録仕様と完全一致させる。
  3. **スキルローダー・禁止語・参照リンク監査テスト作成**:
     - `packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` を新規作成し、`SkillDirectoryLoader` で `misc/skills` から `ao-dev-kanban` がエラーなくロードされ `requiredCapabilities` が `[read, vcsRead]` であること、3 ファイル内に旧暫定禁止語（`未実装`, `機能拡張待ち`, `暫定措置` 等）が `0` 件であること、および相対参照リンク先ファイルがすべて実在することを自動検証する。
- **完了条件・自己確認コマンド**:
  - `mise exec -- dart analyze packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` が `0 issues` であること。
  - `mise exec -- dart test packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` が pass すること。
  - `jj diff misc/skills/ao-dev-framework misc/skills/ao-dev-plan misc/skills/ao-dev-implement misc/skills/ao-dev-explorer misc/skills/ao-dev-reviewer misc/skills/ao-dev-worker misc/skills/ao-dev-acceptance` の出力が空（変更 `0` 件）であること。
- **統合先・後続への引き渡し**:
  - `WP-6` および独立 `Acceptance`（`REQ-08` 精読照合）へ完成版 `ao-dev-kanban` スキル 3 ファイルと監査テストを引き渡す。
- **未実施・未解決（実行前に決めること）**:
  - なし。

---

### `WP-6`: 最終結合（実デーモン×Workbench E2E・現行文書 as-built 更新・全 7 パッケージ検査・単体 AOT 3 `.exe` 再ビルド＆クリーン `PATH` `E2` 確認）

- **WP-ID / 目的 / 対応 REQ**:
  - `WP-6` / `WP-1`〜`WP-5` の全成果物を統合し、実 `agent_os_daemon` × `KanbanServer` × 実 `jj` リポジトリの一気通貫 E2E テスト作成、現行リファレンス文書の as-built 同期、全 7 パッケージ静的解析＆全テスト完走、および単体 AOT 3 `.exe` 再ビルド＋クリーン `PATH` 環境での実機 `E2` ラウンドトリップ検証を完了して独立 `Acceptance` へ引き渡せる状態にする / `REQ-01`〜`REQ-09`（対応設計: `[D-1822]` および全 `[D-1801]`〜`[D-1821]` の結合確認）
- **必要な入力・参照版**:
  - `WP-1`, `WP-2`, `WP-3`, `WP-4`, `WP-5` の全完了成果物
  - 正本仕様: [30_requirement.md](./30_requirement.md) §2・§4、[42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md) §6（`[D-1822]`）、[mise.toml](../../mise.toml)
- **開始条件・依存**:
  - `WP-3`, `WP-4`, `WP-5`（結果として `WP-1`〜`WP-5` すべて）が完了していること。
- **変更する範囲（排他所有ファイル）と維持する振る舞い**:
  - **編集・新規作成ファイル**: §3 マトリクス `#47` の新規 E2E テスト `packages/agent_workbench/test/kanban_mainline_integration_daemon_e2e_test.dart` および現行リファレンス文書 `docs/ref_app.md`, `docs/ref_cli.md`, `docs/ref_kernel.md`, `docs/feature.md`（実装で確定した as-built 事実のみ反映。`README.md` は CLI 起動手順等の事実変更が不要であれば無改変維持）。
  - **維持する振る舞い**:
    - `90_status.md`、`docs/plan_index.md`、`env_manifest.md` は Lv.2 leader 管理文書であるため worker（`fm-dev-develop` / `fm-dev-tester`）からは直接編集せず、更新材料と実行証跡を返却する。
    - クリーン `PATH` 検証で使用した一時ディレクトリ（`.planworks/` または OS 一時領域）は証跡採取後に確実にクリーンアップし、リポジトリツリーにゴミを残さない。
- **作る成果・具体的な実装タスク**:
  1. **実デーモン × Workbench 一気通貫結合 E2E テスト作成（`[D-1822]` §6.3）**:
     - `packages/agent_workbench/test/kanban_mainline_integration_daemon_e2e_test.dart` を新規作成し、実 `agent_os_daemon` プロセス＋`KanbanServer`（CSRF トークン検証付き HTTP / WebSocket）＋実 `jj` 一時リポジトリ＋決定論的モック LLM ハーネス上で以下を一気通貫検証する:
       1) `Plan -> (WP-1, WP-2) -> Acceptance` の `dependsOnCardIds` 付き一括起票と、未充足依存カードの `ready` 遷移に対する `409 UNMET_CARD_DEPENDENCIES` 拒否。
       2) `Plan` カード `done` ＆本流統合完了による `WP-1`, `WP-2` の自動 `ready` 昇格・最新本流追従・並列 2 親マージ統合（中間 `empty` コミット `0` 件）。
       3) 意図的競合カードでの `done -> conflict`（本流 `@` 無傷 `hasConflicts: false`、`ws-card-*` 保持）と競合解消後の `POST /api/board/retry_integrate` 完走。
       4) `WP-1`, `WP-2` 両方統合完了による `Acceptance` 自動昇格 → `done` ＆本流マージ直後の `PlanStatusMainlineFinalizer` による本流 `90_status.md`（`state: done`＋6 項目）＆`docs/plan_index.md`（`done`＋完了日）自動クローズ、および全カードの `ws-card-*` 自動アーカイブ回収（`jj workspace list` が `default` のみ）。
       5) `POST /api/board/plan_squash` 呼び出しによる WebSocket `permission_request` 発火と承認応答後の 1 コミット圧縮（本流 `@` 直上維持）。
       6) デーモン／ブリッジ再起動後の `GET /api/state` でアーカイブ済み `done` カードが `blocked` 降格せず `workspaceArchived: true`・`squashedCommitId` 付きで復元されること。
  2. **現行リファレンス文書の as-built 同期**:
     - `docs/ref_app.md`（§3 カンバン機能・§4 `/api/board/{retry_integrate,archive,delete,plan_squash}`）、`docs/ref_cli.md`（§3.3 `/kanban` の `--depends-on` および `integrate`, `archive`, `delete`, `plan-squash`）、`docs/ref_kernel.md`（§3 カンバンボード新規 4 RPC と `board_event`）、`docs/feature.md`（§7 カンバン自動本流マージ・依存自動昇格・Finalizer・承認付きプラン一括 `squash`・WS 自動回収）を実装結果と一致させる。
  3. **全 7 パッケージ一括チェック・単体 AOT 3 `.exe` 再ビルド・クリーン `PATH` 実機 `E2` 観測**:
     - [mise.toml](../../mise.toml) の標準タスクで Web アセット一致・全 7 パッケージ `dart analyze`・全 7 パッケージ `dart test`（`stage3_architecture_and_purity_test.dart` 含む）を実行する。
     - `mise run build` を実行し、単体 AOT 3 バイナリ **`build/agent_os_daemon.exe`**, **`build/acp_cli_client.exe`**, **`build/acp_kanban_app.exe`** を最新ソースから再ビルドする。
     - Dart SDK および `mise` を `PATH` から除外したクリーン `PATH` 環境（`jj` と Windows 標準 `System32` 等のみ）で `build/acp_kanban_app.exe`（隣接 `build/agent_os_daemon.exe` 自動起動）および `build/acp_cli_client.exe` を一時 `.jj` リポジトリに対して実起動し、`KANBAN_READY` → 依存付きカード起票〜`done` 自動本流マージ〜`ws-card-*` 自動回収〜プラン一括 `squash`〜クリーンシャットダウン（`exitCode == 0`）を実機観測（`E2`）して証跡を記録する。
- **完了条件・確認コマンド**:
  - `mise run web:check`（`dart run packages/agent_workbench/tool/embed_web_assets.dart --check`）が成功すること（`E1`）。
  - `mise run analyze`（全 7 パッケージ `dart analyze`）が `0 issues` で成功すること（`E1`）。
  - `mise run test`（全 7 パッケージ全テストスイート）が `0 fail / 0 skip` で pass すること（`E1`）。
  - `mise run build` により `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の全 3 バイナリがエラーなく生成されること（`E1`）。
  - クリーン `PATH` 環境での `build/acp_kanban_app.exe` + `build/agent_os_daemon.exe` 実プロセス起動ラウンドトリップおよび `jj diff` による上流 `misc/skills/ao-dev-*` 7 本差分 `0` 件・外部依存追加 `0` 件が確認されること（`E2`, `E3`）。
- **統合先・独立 `Acceptance` への引き渡し条件**:
  - 全 `WP-1`〜`WP-6` の変更差分（または統合コミット／スナップショット）、`env_manifest.md` 更新材料、および `E1` / `E2` / `E3` の実行コマンドと観測結果を Lv.2 leader へ返却する。
  - Lv.2 leader が成果物実体を照合して `90_status.md` を `state: accepting` へ更新した上で、実装担当とは独立した **`fm-dev-acceptance`**（`ao-dev-kanban` 運用時は実装者と異なる `assigneePersonaId` の `Kind: acceptance` カード）を起動し、[30_requirement.md](./30_requirement.md) §2 の `REQ-01`〜`REQ-09` 全受入条件に対する独立再検証・合否判定を受ける。
- **未実施・未解決（実行前に決めること）**:
  - なし（外部有償クラウド LLM API への実課金通信および `--skills-dir` 自動探索改修 `A4` は [30_requirement.md](./30_requirement.md) §4.2 の合意どおり対象外）。
