# 41_work_packages — Wave 1〜5 ワークパッケージ分解・排他ファイル所有権・段階検証計画

- **プラン**: `docs/plan_20261217_lib_refactoring/`（区分: `Full`）
- **基準ソース版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`
- **対象要求**: `REQ-01` 〜 `REQ-10`（全 10 件・すべて `今回実装`）
- **対象設計項目**: `[D-1901]` 〜 `[D-1925]`（全 25 件）
- **入力正本**:
  - `docs/plan_20261217_lib_refactoring/30_requirement.md`
  - `docs/plan_20261217_lib_refactoring/40_specification.md`
  - `docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md`
  - `docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md`
  - `docs/plan_20261217_lib_refactoring/42_spec_wave3_4_runtime_ledger_and_catalog.md`
  - `docs/plan_20261217_lib_refactoring/42_spec_wave5_acp_cli_and_workbench.md`
  - `mise.toml`

---

## 1. 作業編成方針・調査 WP の有無・並列実行契約

### 1.1 先行調査 WP の有無（0 件）
- **技術調査 WP は設けない（0 件）**。
- 根拠: `30_requirement.md` §4.1 のとおり、基準ソース版 `503ba4c1cba242646ae194ce47cbd29fc98279f6` における全 7 パッケージの依存 DAG、公開バレル全 12 ファイル、既存 151 テストファイル（うち直接 `lib/src/` を import する 11 テストファイル・25 import 文・17 パス）、および `Stage 3 E3-1`〜`E3-5` 純粋性・セキュリティ検査アサーション条件がすべて実コードおよび既存 `docs/cheatsheet/` で確定済みであり、未決事項（A=0 件、B=0 件）が存在しないため、初回から Wave 1 の実装 WP（`WP-1A`, `WP-1B`, `WP-1C`）を開始できる。

### 1.2 Wave 1〜5 ＋ 最終統合の段階構成と並列排他原則
1. **Wave 順序の厳守（合意 `C1`）**:
   - 下位層から上位層への依存順（**Wave 1 → Wave 2 → Wave 3 → Wave 4 → Wave 5 → 最終統合 `WP-6`**）を厳守し、各 Wave の全 WP が完了して Wave 節目検証ゲートを通過してから次 Wave を開始する。
2. **並列 WP 間の同一ファイル衝突ゼロ原則**:
   - 同一 Wave 内で並列実行可能とする WP 組（Wave 1 の 3 並列、Wave 2 の 2 並列、Wave 5 の 3 並列）は、**編集対象ファイル（公開バレル、`lib/src/**`、新規・更新テストファイル）が 1 ファイルたりとも重複しない**よう排他所有権を固定する。
   - 公開バレル `packages/agent_runtime/lib/agent_runtime.dart` や台帳・Syscall 結線境界を共有する Wave 3（`WP-3A` → `WP-3B`）および Wave 4（`WP-4A` → `WP-4B`）は、1 WP あたりの変更量を単体検証可能な適正粒度に保った上で**直列依存**とする。
3. **2 つの実装運用形態への直接マッピング**:
   - **形態 A（共有作業ツリーでの Lv.2 `fm-dev-implement` 排他並列運用）**:
     - leader は並列起動前に共有ツリー運用と基準版 commit/snapshot を宣言し、各 `fm-dev-develop` subagent は自 WP の「排他編集対象ファイル」のみを編集する。
     - 同一パッケージ内を排他分割して並列化する Wave 2（`WP-2A` / `WP-2B`）および Wave 5 `agent_acp`（`WP-5A` / `WP-5B`）では、並列 worker 双方の編集完了合流時点で統合担当（Lv.2 implement leader、および必要に応じた `fm-dev-tester`）が `git status` / `git diff` で排他境界逸脱 0 件を照合し、Wave 節目検証コマンドを一括実行してグリーンを確定させる。
   - **形態 B（FM Agent OS カンバン `jj workspace` 隔離カード運用）**:
     - 各 `WP-*` を 1 枚の `BoardCard`（`targetWpIds: ['WP-*']`、`dependsOnCardIds` に前段依存 WP のカード ID を設定）へ 1:1 対応付ける。各カードは独立した `ws-card-<id>` を持つため作業中も完全隔離で `mise run analyze` / `dart test` を実行でき、ファイル所有権が排他であるため `done` 時の本流自動マージも構造的にコンフリクトしない。
4. **判断規則の単一正本参照**:
   - ロック階層・永続化先行／ロック解放後配信・失敗時ロールバック・設定優先順位・CSRF／マスク境界などの設計判断規則は、`40_specification.md` §3 および各 `42_spec_*.md` の該当 `[D-19XX]` 節を唯一の正本とし、本 WP 文書では独自の言い換えを行わず対象安定 ID を参照する。
   - **WP 完了と REQ 受け入れの分離**: 各 WP の完了確認は実装作業結果の検証であり、`REQ-01`〜`REQ-10` の最終合否（`pass`）は独立した `fm-dev-acceptance` が `30_requirement.md` に照らして判定する。

---

## 2. WP 依存関係 DAG と Wave 構成概要

```mermaid
flowchart TD
  subgraph W1["Wave 1: 基盤・純粋モデル層 (3 並列・パッケージ完全排他)"]
    WP1A["WP-1A: agent_wire\nREQ-01 / D-1901, D-1902"]
    WP1B["WP-1B: agent_kernel\nREQ-02 / D-1903, D-1904, D-1905"]
    WP1C["WP-1C: agent_domain\nREQ-03 / D-1906 (+D-1912 定数)"]
  end

  subgraph W2["Wave 2: agent_drivers 整理 (2 並列・バレル/src/test 完全排他)"]
    WP2A["WP-2A: agent_drivers (LLM 系)\nREQ-04 / D-1907, D-1908, D-1909\n[llm_drivers.dart + src/llm/**]"]
    WP2B["WP-2B: agent_drivers (非 LLM 系)\nREQ-05, REQ-03 / D-1910, D-1911, D-1912\n[agent/fs_jj/skill バレル + src/非llm/**]"]
  end

  subgraph W3["Wave 3: agent_runtime カンバン台帳解体 (直列 2 段階)"]
    WP3A["WP-3A: LedgerTransaction & 台帳 9 分解\nREQ-06 / D-1913, D-1914 (+逆依存除去基盤)"]
    WP3B["WP-3B: PersonaSyscalls 分割 & Coordinator/EventBus\nREQ-06 / D-1915"]
  end

  subgraph W4["Wave 4: agent_runtime カタログ & 実行系分解 (直列 2 段階)"]
    WP4A["WP-4A: SyscallCatalog & deriveChildSession & 共通基盤\nREQ-07 / D-1916, D-1917"]
    WP4B["WP-4B: Session/GroupChat/Bootstrap/Worker/Retro/Runner 分解\nREQ-07 / D-1918, D-1919"]
  end

  subgraph W5["Wave 5: ACP Server / CLI / Workbench 整理 (3 並列・ファイル完全排他)"]
    WP5A["WP-5A: agent_acp (Server & EventMapper)\nREQ-08, REQ-01 / D-1920, D-1921\n[agent_acp.dart + src/acp_* + src/server/**]"]
    WP5B["WP-5B: agent_acp (CLI Registry & 分割)\nREQ-08, REQ-01 / D-1922\n[src/cli/** のみ]"]
    WP5C["WP-5C: agent_workbench (Bridge 6 分解 & Router)\nREQ-09, REQ-01 / D-1923, D-1924\n[packages/agent_workbench/**]"]
  end

  subgraph W6["最終統合・AOT 再ビルド・As-Built 同期 (直列ゲート)"]
    WP6["WP-6: 全 7 パッケージ検証・AOT 3 .exe 再生成・純度検証・architect.md 更新\nREQ-10 / D-1925"]
  end

  WP1A & WP1B & WP1C --> WP2A & WP2B
  WP2A & WP2B --> WP3A
  WP3A --> WP3B
  WP3B --> WP4A
  WP4A --> WP4B
  WP4B --> WP5A & WP5B & WP5C
  WP5A & WP5B & WP5C --> WP6
```

### 全 WP サマリ表（`document-roles.md` 準拠）

| WP | Wave | 目的・対応REQ | 主な入力・対象箇所 | 成果・完了条件 | 依存・統合・確認 |
| :--- | :-: | :--- | :--- | :--- | :--- |
| `WP-1A` | 1 | `agent_wire` 共通定数・`configOptions` 解析・JSON リーダ集約 / `REQ-01`, `REQ-10` | `42_spec_wave1_*` §2（`[D-1901]`, `[D-1902]`） / `packages/agent_wire/**` | 3 モジュール新設＋`agent_wire.dart` 公開＋単体テスト合格＋`E3-1`/`E3-3`/`E3-4` 合格 | 初期開始可（`WP-1B`, `WP-1C` と 3 並列）。Wave 5 `WP-5A/5B/5C` へ引き渡し |
| `WP-1B` | 1 | `agent_kernel` 3 軸クォータ集約・メモリ型分割・VFS 単一 `dart:io` 分離・Gate 分割 / `REQ-02`, `REQ-10` | `42_spec_wave1_*` §3（`[D-1903]`〜`[D-1905]`） / `packages/agent_kernel/**` | `quota.dart` 集約、`page_types` 3 分割＋Formatter、VFS 純粋分離、Gate 3 分割＋`E3-1` 合格 | 初期開始可（`WP-1A`, `WP-1C` と 3 並列）。Wave 2 へ引き渡し |
| `WP-1C` | 1 | `agent_domain` `board_card.dart` 6 分割・`copyWith` 整理・状態機械パイプライン化 / `REQ-03`, `REQ-10` | `42_spec_wave1_*` §4（`[D-1906]`、`[D-1912]` 定数） / `packages/agent_domain/**` | `src/board/` 6 モジュール分割＋`board_card.dart` 再 export＋スキーマ定数公開＋`E3-1` 合格 | 初期開始可（`WP-1A`, `WP-1B` と 3 並列）。Wave 2 `WP-2B` へ引き渡し |
| `WP-2A` | 2 | `agent_drivers` LLM 戦略・モデル系統カタログ・共通 JSON/Gateway・ドライバ分解 / `REQ-04`, `REQ-10` | `42_spec_wave2_*` §2（`[D-1907]`〜`[D-1909]`） / `lib/llm_drivers.dart`, `lib/src/llm/**` | 戦略・カタログ・共通デコーダ／基底・Executor 単一終端監査・Gemini/OpenAI 分離＋LLM 全テスト合格 | `WP-1A/1B/1C` 完了後（`WP-2B` と 2 並列）。Wave 3 へ引き渡し |
| `WP-2B` | 2 | `agent_drivers` JJ 2 分割・共通ヘルパ・Exec/PageIn/Skill/Session 分割・`card.md` 同期 / `REQ-05`, `REQ-03`, `REQ-10` | `42_spec_wave2_*` §3（`[D-1910]`〜`[D-1912]`） / `lib/{agent,fs_jj,skill}_drivers.dart`, `lib/src/{jj,exec,memory,skills,session,board}/**` | JJ 分割＆`JjCliRunner` 集約、Exec/PageIn Strategy/Skill/Session 分割、`BoardCardFrontmatterSchema` 同期＋`E3-2` 合格 | `WP-1A/1B/1C` 完了後（`WP-2A` と 2 並列）。Wave 3 へ引き渡し |
| `WP-3A` | 3 | `LedgerStateStore` / `LedgerTransaction` 導入・`WorkspaceTaskLedger` 9 分解・`CardMutationValidator` / `REQ-06`, `REQ-10` | `42_spec_wave3_4_*` §1, §2（`[D-1913]`, `[D-1914]`, `[D-1915]` 抽出基盤） / `packages/agent_runtime/lib/src/board/**` | UoW 一本化、9 責務サービス＋全公開メンバ Facade、共通 Validator、台帳の逆方向 import 0 件＋単体・回帰テスト合格 | `WP-2A/2B` 完了後（直列）。`WP-3B` へ引き渡し |
| `WP-3B` | 3 | `persona_board_syscalls.dart` 3 分割・`BoardCoordinator` 遷移パイプライン＆監査統合・`BoardEventBusRunner` 分割 / `REQ-06`, `REQ-10` | `42_spec_wave3_4_*` §1, §2（`[D-1915]`） / `packages/agent_runtime/lib/src/board/**`, `lib/agent_runtime.dart` | ペルソナ相談／ボード Syscall 分離、`BoardTransitionSubscriber`、`AuditedApprovalExecutor`、3 ランナー分離＋全カンバンテスト合格 | `WP-3A` 完了後（直列）。Wave 4 `WP-4A` へ引き渡し |
| `WP-4A` | 4 | `SyscallCatalog` & `SyscallAccessGuard`・`deriveChildSession`・共通 Registry/Queue 導入 / `REQ-07`, `REQ-10` | `42_spec_wave3_4_*` §1, §3（`[D-1916]`, `[D-1917]`） / `packages/agent_runtime/lib/src/{syscalls,common,bootstrap,board}/**`, `process_syscalls.dart` | 単一カタログ導出、宣言的ガード、設定派生ビルダ、`WorkspaceScopedRegistry` / `DrainableAsyncQueue`＋単体テスト合格 | `WP-3B` 完了後（直列）。`WP-4B` へ引き渡し |
| `WP-4B` | 4 | `agent_runtime` 実行系・Bootstrap・Worker・Growth・ProcessRunner GodClass 群の責務分解 / `REQ-07`, `REQ-10` | `42_spec_wave3_4_*` §1, §3（`[D-1918]`, `[D-1919]`） / `packages/agent_runtime/lib/src/{session,chat,bootstrap,worker,growth,runner,*}` | Session/GroupChat/Bootstrap/Worker/Retro/LeadAgent 分解、`src/process_runner.dart` 互換、`E3-2`/`E3-3` 合格 | `WP-4A` 完了後（直列）。Wave 5 `WP-5A/5B/5C` へ引き渡し |
| `WP-5A` | 5 | `AcpServer` 4 分離・役割別 Host IF・`AcpRpcRouter`・3 大 RPC ハンドラ分割・`AcpSyscallDescriptor` 化 / `REQ-08`, `REQ-01`, `REQ-10` | `42_spec_wave5_*` §1, §2（`[D-1920]`, `[D-1921]`） / `packages/agent_acp/lib/{agent_acp.dart,src/acp_*,src/server/**}` | 自己登録ルータ、`AcpWire` 定数＆リーダ統合、サブハンドラ分割、表示カタログ化＋Server RPC 全テスト合格 | `WP-4B` 完了後（`WP-5B`, `WP-5C` と 3 並列）。`WP-6` へ引き渡し |
| `WP-5B` | 5 | CLI `CliSlashRegistry`・`CliArgsCursor`・`CliTurnExecutor` 導入とコマンド分割 / `REQ-08`, `REQ-01`, `REQ-10` | `42_spec_wave5_*` §1, §2（`[D-1922]`） / `packages/agent_acp/lib/src/cli/**` | スラッシュコマンド登録表・ヘルプ導出・引数カーソル・コマンド分割＋テスト直接 7 パス＆`E3-3`/`E3-5` 合格 | `WP-4B` 完了後（`WP-5A`, `WP-5C` と 3 並列）。`WP-6` へ引き渡し |
| `WP-5C` | 5 | `KanbanAcpBridge` `part` 廃止＋6 コンポーネント分解・`KanbanServer` 50 ルート `KanbanApiRouter` 化 / `REQ-09`, `REQ-01`, `REQ-10` | `42_spec_wave5_*` §1, §3（`[D-1923]`, `[D-1924]`） / `packages/agent_workbench/**` | `part` 廃止、Bridge 6 分解＋Facade、50 ルート宣言表＋`WireJsonParamsReader` 統合、`web:check`＆`E3-4`/`E3-5` 合格 | `WP-4B` 完了後（`WP-5A`, `WP-5B` と 3 並列）。`WP-6` へ引き渡し |
| `WP-6` | 統合 | 最終統合検証・Windows AOT 3 `.exe` 再ビルド・クリーン `PATH` & NDJSON 純度検証・`docs/architect.md` 同期 / `REQ-10` | `42_spec_wave5_*` §4（`[D-1925]`）、`30_requirement.md` §1〜§3 / `build/*.exe`, `docs/architect.md` | `mise run check` → `mise run build` → `stage3_architecture_and_purity_test.dart` 全件合格、12 バレル＆17 `src/` パス照合、`docs/architect.md` 同期 | `WP-5A/5B/5C` 完了後（直列最終ゲート）。独立 `fm-dev-acceptance` へ引き渡し |

---

## 3. 完全対応マトリクス（`REQ-01`〜`REQ-10` × `[D-1901]`〜`[D-1925]` × 全 `WP`）

### 3.1 `REQ` → 設計 ID → `WP` 対応表（未割当 `REQ` 0 件・`90_status.md` `WP` 列転記正本）

| REQ ID | 要求要約 | 対応設計 ID | 担当 WP（`90_status.md` `WP` 列） | 完了・統合確認の役割分担 |
| :--- | :--- | :--- | :--- | :--- |
| `REQ-01` | `agent_wire` に ACP／拡張 RPC 定数・`WireJsonParamsReader`・`WireConfigOptionsSnapshot` を集約し、`agent_acp` / `agent_workbench` から共通利用 | `[D-1901]`, `[D-1902]` | `WP-1A, WP-5A, WP-5B, WP-5C` | `WP-1A` で純 Dart 定義・公開バレル追加・単体検証を行い、`WP-5A`（ACP Server）、`WP-5B`（ACP CLI）、`WP-5C`（Workbench Bridge/Server）で重複実装を置換統合する。 |
| `REQ-02` | `agent_kernel` 3 次元クォータ集約、`page_types.dart` 分割、`VfsNamespace` 単一 `dart:io` 分離、`SyscallGate` 分割 | `[D-1903]`, `[D-1904]`, `[D-1905]` | `WP-1B` | `WP-1B` 単体で全 4 項目と `E3-1` 純粋性（`vfs_namespace.dart` 単一 `dart:io` 境界）を完結確認する。 |
| `REQ-03` | `agent_domain` `board_card.dart`（11 型）の `src/board/` 6 分割・JSON/`copyWith` 整理・状態機械パイプライン化 | `[D-1906]`, `[D-1912]` | `WP-1C, WP-2B` | `WP-1C` で `agent_domain` 6 分割・`copyWith` 圧縮・状態機械整理・スキーマキー定数公開を完了し、`WP-2B` で `BoardCardMarkdownCodec` との自動同期・全永続項目網羅テストを完結させる。 |
| `REQ-04` | `agent_drivers` LLM プロバイダ戦略・モデル系統スペック表・共通 JSON/Gateway・3 大 LLM ドライバ／Executor 分解 | `[D-1907]`, `[D-1908]`, `[D-1909]` | `WP-2A` | `WP-2A` 単体で `lib/llm_drivers.dart` および `lib/src/llm/**` 内の全分解・単一終端監査出力を完結確認する。 |
| `REQ-05` | `agent_drivers` `JjMainlineMergeOps` 2 分割・`jj` 共通ヘルパ・`SysExecClassifier`・Clean Page Strategy・`BoardCardMarkdownCodec` 同期 | `[D-1910]`, `[D-1911]`, `[D-1912]` | `WP-2B` | `WP-2B` 単体で非 LLM ドライバ分割・Strategy 化・`card.md` 同期・`E3-2`（`jj_driver.dart` 単一 `_mutex`）を完結確認する。 |
| `REQ-06` | `WorkspaceTaskLedger` への `LedgerTransaction` 導入・9 責務分解・`CardMutationValidator` 共通化・`PersonaBoardSyscalls` 依存逆転解消・Coordinator/EventBus 整理 | `[D-1913]`, `[D-1914]`, `[D-1915]` | `WP-3A, WP-3B` | `WP-3A` で台帳 UoW・9 サービス・共通 Validator・台帳逆依存除去を確定させ、`WP-3B` で `PersonaBoardSyscalls` 3 分割・`BoardCoordinator`・`BoardEventBusRunner` 分離を完結させる。 |
| `REQ-07` | `SyscallCatalog`・`deriveChildSession`・共通 Registry/Queue 導入と `agent_runtime` 実行系・Bootstrap GodClass 群の分解 | `[D-1916]`, `[D-1917]`, `[D-1918]`, `[D-1919]` | `WP-4A, WP-4B` | `WP-4A` で単一カタログ・アクセスガード・設定派生・共通プリミティブを確立し、`WP-4B` で実行系・Bootstrap・Worker・Growth・ProcessRunner 群の分解を完結させる。 |
| `REQ-08` | `AcpServer` 分離と `AcpRpcRouter` 化、RPC ハンドラ分割、`AcpEventMapper` カタログ化、CLI `CliSlashRegistry` 化 | `[D-1920]`, `[D-1921]`, `[D-1922]` | `WP-5A, WP-5B` | `WP-5A`（Server / RPC / EventMapper）と `WP-5B`（`src/cli/**` スラッシュレジストリ・コマンド分割）をファイル衝突ゼロで並列実装・統合確認する。 |
| `REQ-09` | `KanbanAcpBridge` `part` 廃止＋6 コンポーネント分解と `KanbanServer` 宣言的ルートテーブル化 | `[D-1923]`, `[D-1924]` | `WP-5C` | `WP-5C` 単体で `packages/agent_workbench/**` の `part` 廃止・6 分解・全 50 ルートテーブル化・`web:check`・`E3-4`/`E3-5` を完結確認する。 |
| `REQ-10` | 全 Wave 横断の外部契約・公開 12 バレル・テスト直接 17 `src/` パス・`E3-1`〜`E3-5` 維持、`mise run check` および Windows 単体 AOT 3 `.exe` 稼働合格 | `[D-1925]`（＋`[D-1901]`〜`[D-1924]`） | `WP-1A〜WP-5C, WP-6` | 各 Wave WP で互換境界と段階テストグリーンを維持し、最終ゲート `WP-6` で `mise run check` → `mise run build` → クリーン `PATH` AOT 3 バイナリ＆NDJSON 純度検証・`docs/architect.md` 同期を完結させる。 |

### 3.2 設計 ID（`[D-1901]`〜`[D-1925]` 全 25 件）→ 実装主担当 `WP` 逆引き表（漏れ・重複定義 0 件）

| 設計 ID | 詳細設計正本 | 主実装 WP | 連携・利用 WP | 対応 REQ |
| :--- | :--- | :--- | :--- | :--- |
| `[D-1901]` | `42_spec_wave1_*` §2 | `WP-1A` | `WP-5A`, `WP-5B`, `WP-5C`（上位適用） | `REQ-01` |
| `[D-1902]` | `42_spec_wave1_*` §2 | `WP-1A` | `WP-5A`, `WP-5C`（上位適用） | `REQ-01` |
| `[D-1903]` | `42_spec_wave1_*` §3 | `WP-1B` | — | `REQ-02` |
| `[D-1904]` | `42_spec_wave1_*` §3 | `WP-1B` | — | `REQ-02` |
| `[D-1905]` | `42_spec_wave1_*` §3 | `WP-1B` | — | `REQ-02` |
| `[D-1906]` | `42_spec_wave1_*` §4 | `WP-1C` | `WP-2B`（キー定数参照） | `REQ-03` |
| `[D-1907]` | `42_spec_wave2_*` §2 | `WP-2A` | — | `REQ-04` |
| `[D-1908]` | `42_spec_wave2_*` §2 | `WP-2A` | — | `REQ-04` |
| `[D-1909]` | `42_spec_wave2_*` §2 | `WP-2A` | — | `REQ-04` |
| `[D-1910]` | `42_spec_wave2_*` §3 | `WP-2B` | — | `REQ-05` |
| `[D-1911]` | `42_spec_wave2_*` §3 | `WP-2B` | — | `REQ-05` |
| `[D-1912]` | `42_spec_wave2_*` §3 | `WP-2B` | `WP-1C`（`BoardCard` 定数先行公開） | `REQ-03`, `REQ-05` |
| `[D-1913]` | `42_spec_wave3_4_*` §2 | `WP-3A` | `WP-3B` | `REQ-06` |
| `[D-1914]` | `42_spec_wave3_4_*` §2 | `WP-3A` | `WP-3B`, `WP-5A`（`CardMutationValidator` 利用） | `REQ-06` |
| `[D-1915]` | `42_spec_wave3_4_*` §2 | `WP-3B` | `WP-3A`（`PersonaDirectoryRouter` / `CardResumeTarget` 先行抽出） | `REQ-06` |
| `[D-1916]` | `42_spec_wave3_4_*` §3 | `WP-4A` | `WP-4B`, `WP-5A`（カタログ網羅テスト） | `REQ-07` |
| `[D-1917]` | `42_spec_wave3_4_*` §3 | `WP-4A` | `WP-4B` | `REQ-07` |
| `[D-1918]` | `42_spec_wave3_4_*` §3 | `WP-4B` | — | `REQ-07` |
| `[D-1919]` | `42_spec_wave3_4_*` §3 | `WP-4B` | — | `REQ-07` |
| `[D-1920]` | `42_spec_wave5_*` §2 | `WP-5A` | — | `REQ-08` |
| `[D-1921]` | `42_spec_wave5_*` §2 | `WP-5A` | — | `REQ-08` |
| `[D-1922]` | `42_spec_wave5_*` §2 | `WP-5B` | — | `REQ-08` |
| `[D-1923]` | `42_spec_wave5_*` §3 | `WP-5C` | — | `REQ-09` |
| `[D-1924]` | `42_spec_wave5_*` §3 | `WP-5C` | — | `REQ-09` |
| `[D-1925]` | `42_spec_wave5_*` §4 | `WP-6` | `WP-1A` 〜 `WP-5C`（各 Wave 段階品質・互換遵守） | `REQ-10` |

---

## 4. 各ワークパッケージ詳細定義（Wave 1 〜 Wave 5 ＋ 最終統合）

---

### Wave 1：基盤・純粋モデル層整理（3 並列：`WP-1A`, `WP-1B`, `WP-1C`）

> **Wave 1 排他並列保証**: `WP-1A`（`packages/agent_wire/**`）、`WP-1B`（`packages/agent_kernel/**`）、`WP-1C`（`packages/agent_domain/**`）は互いの新設・変更 API に依存せず、パッケージディレクトリ単位で 100% 排他（共有ファイル 0 件）であるため 3 並列で実行可能である。

#### `WP-1A` — `agent_wire` プロトコル定数・`WireConfigOptionsSnapshot`・`WireJsonParamsReader` 集約
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-1A` / ACP 標準および `_fm_agent_os/*` 拡張プロトコル識別子定数、寛容な `configOptions` スナップショット解析器、例外ファクトリ注入型の型付き JSON パラメータリーダを `agent_wire` に純 Dart で整備し公開する / `REQ-01`, `REQ-10`（`[D-1901]`, `[D-1902]`, `[D-1925]`）
- **必要な入力・参照版**:
  - 基準ソース版 `503ba4c1cba242646ae194ce47cbd29fc98279f6`
  - `40_specification.md` §1, §3.2
  - `42_spec_wave1_foundation_wire_kernel_domain.md` §1, §2（`[D-1901]`, `[D-1902]`）
  - 現行のプロトコル語彙・エラー文言・共有リーダ契約の照合元（読み取り参照のみ・編集禁止）: `packages/agent_acp/lib/src/{acp_server.dart, acp_event_mapper.dart, acp_approval_handler.dart, server/acp_rpc_params.dart, cli/cli_mode_and_session_state.dart}`、`packages/agent_acp/test/acp_rpc_params_test.dart`、`packages/agent_workbench/lib/src/{kanban_acp_bridge.dart, kanban_server.dart}`
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_wire/` 配下のみ）**:
    - 既存更新（1 本）: `packages/agent_wire/lib/agent_wire.dart`
    - 新規作成（3 本）:
      - `packages/agent_wire/lib/src/acp_protocol_constants.dart`
      - `packages/agent_wire/lib/src/wire_config_options.dart`
      - `packages/agent_wire/lib/src/wire_json_params_reader.dart`
    - 新規テスト（3 本）:
      - `packages/agent_wire/test/acp_protocol_constants_test.dart`
      - `packages/agent_wire/test/wire_config_options_test.dart`
      - `packages/agent_wire/test/wire_json_params_reader_test.dart`
  - **編集禁止境界**:
    - `packages/agent_wire/lib/src/reasoning_effort_wire.dart`、`packages/agent_wire/pubspec.yaml`、既存テスト 3 本、および `packages/agent_wire/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - `E3-1` / `E3-3` / `E3-4`: `import 'dart:io'`、外部 `package:` import（`wire_json_params_reader.dart` はパッケージ内 `json_rpc_peer.dart` のみ参照）、`HttpClient` / `HttpServer`、`stdout` 識別子参照を 0 件とすること。`reasoning_effort_wire.dart` の `package:` import 0 件・`stdout` 0 件を維持すること。
    - `WireJsonParamsReader` は Wave 5 `WP-5A` の `AcpRpcParams`（および `acp_rpc_params_test.dart`）がそのまま委譲できる完全上位互換契約（`fieldFormatter`、`{String? message, Object? data}` オプション、`optionalNonEmptyString` の空白／空文字列→`null` 返却、`optionalMap` の既定での非 `Map` 値拒否、既定値付き non-nullable `optionalBool` と `KanbanServer` 向け `optionalNullableBool` の併設、`requireEnum` / `optionalEnum` の `wireOf` 方式および既定エラー文言一致）を満たすこと。
    - `agent_wire.dart` の既存 8 export と `agentWirePackageVersion` を完全維持すること。
- **作る成果**:
  - `AcpMethods`, `AcpNotifications`, `AcpMetaKeys`, `AcpConfigOptionIds`、`WireConfigOptionChoice` / `WireConfigOptionsSnapshot`、`WireJsonParamsReader`（`.jsonRpc` / `.formatException` プリセット・`fieldFormatter` 対応）と境界値単体テスト。
- **開始条件・依存**:
  - なし（初回から即時開始可能。担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1901]` に従い、現行 `agent_acp` / `agent_workbench` の全 RPC メソッド・通知・`_meta` キーと 1 文字も違わない定数群および Fail-Safe な `WireConfigOptionsSnapshot.parse` を実装する。
  2. `[D-1902]` に従い、現行 `AcpRpcParams` / `acp_rpc_params_test.dart` と完全上位互換（＋`KanbanServer` HTTP 400 ハンドラ対応）の `WireJsonParamsReader` を実装し、`lib/agent_wire.dart` から 3 モジュールを `export` する。
  3. 単体テスト 3 本を作成し、以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_wire`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_wire/test`（既存 3 本＋新規 3 本全件 pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-1`, `E3-3`, `E3-4` pass）
     - **`E3`**: 新設 3 ファイルに `dart:io`・外部 `package:`・`stdout` 参照がないこと、および `agent_wire.dart` 公開互換をコード照合する。
- **統合先・後続への引き渡し**:
  - Wave 1 合流ゲート（Lv.2 implement leader が差分照合）を経て、Wave 2（`WP-2A`, `WP-2B`）の開始条件を満たすとともに、Wave 5 の `WP-5A`, `WP-5B`, `WP-5C` へ共通 Wire API を引き渡す。
- **未実施・未解決**:
  - なし（上位 `agent_acp` / `agent_workbench` 側の呼び出し置換は Wave 5 `WP-5A/5B/5C` のスコープ）。

---

#### `WP-1B` — `agent_kernel` 3 次元クォータ集約・`page_types` 分割・`VfsNamespace` 単一 `dart:io` 分離・`SyscallGate` 分割
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-1B` / `quota.dart` の 3 軸クォータ重複演算を集約し、`memory/page_types.dart`（20 型）・`ContextPager` フォーマッタ・`VfsNamespace`（単一 `dart:io` 境界維持）・`SyscallGate` パイプラインを単一責務モジュールへ分割する / `REQ-02`, `REQ-10`（`[D-1903]`, `[D-1904]`, `[D-1905]`, `[D-1925]`）
- **必要な入力・参照版**:
  - 基準ソース版 `503ba4c1cba242646ae194ce47cbd29fc98279f6`
  - `40_specification.md` §1, §3.2
  - `42_spec_wave1_foundation_wire_kernel_domain.md` §1, §3（`[D-1903]`, `[D-1904]`, `[D-1905]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_kernel/` 配下のみ）**:
    - 既存更新（6 本、必要に応じ `lib/agent_kernel.dart` の再エクスポート確認を含む）:
      - `packages/agent_kernel/lib/src/quota.dart`
      - `packages/agent_kernel/lib/src/memory/page_types.dart`（再エクスポートバレル化）
      - `packages/agent_kernel/lib/src/memory/context_pager.dart`
      - `packages/agent_kernel/lib/src/context_memory.dart`（`context_page_directory_formatter.dart` の `export` 追加）
      - `packages/agent_kernel/lib/src/vfs_namespace.dart`（**唯一の `import 'dart:io'` 境界維持**）
      - `packages/agent_kernel/lib/src/syscall_gate.dart`
    - 新規作成（8 本 — **すべて `import 'dart:io'` 厳禁・純 Dart**）:
      - `packages/agent_kernel/lib/src/memory/canonical_turns.dart`（内部参照は実在の `../json_map_reader.dart` と `media_types.dart` を使用）
      - `packages/agent_kernel/lib/src/memory/page_table.dart`（内部参照は `../json_map_reader.dart`）
      - `packages/agent_kernel/lib/src/memory/memory_segments.dart`（内部参照は `media_types.dart`, `../syscall_error.dart`, `canonical_turns.dart`, `page_table.dart`）
      - `packages/agent_kernel/lib/src/memory/context_page_directory_formatter.dart`
      - `packages/agent_kernel/lib/src/vfs/vfs_path_normalizer.dart`
      - `packages/agent_kernel/lib/src/vfs/vfs_subpath_acl.dart`（`required bool caseInsensitive` 引数受け取り・`Platform` 非参照）
      - `packages/agent_kernel/lib/src/syscall_contracts.dart`
      - `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart`
    - 新規テスト（4 本）:
      - `packages/agent_kernel/test/context_page_directory_formatter_test.dart`
      - `packages/agent_kernel/test/vfs_path_normalizer_test.dart`
      - `packages/agent_kernel/test/vfs_subpath_acl_test.dart`
      - `packages/agent_kernel/test/syscall_policy_pipeline_test.dart`
  - **編集禁止境界**:
    - `packages/agent_kernel/pubspec.yaml`、既存テスト 22 本のアサーション緩和、および `packages/agent_kernel/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - **`E3-1` 最重要制約**: `packages/agent_kernel/lib/` 配下で `import 'dart:io'` が許されるのは **`packages/agent_kernel/lib/src/vfs_namespace.dart` 1 ファイルのみ**。かつ `agent_kernel/lib/` 全ファイル（コメント・文字列含む）にホスト書込 API（`writeAsString*`, `writeAsBytes*`, `openWrite`, `create*`, `delete*`, `rename*`, `copy*`）、`Process.(run|runSync|start)`、ソケット／HTTP API、`stdout` 識別子を混入させないこと。
    - `lib/agent_kernel.dart`、`lib/src/memory/page_types.dart`、`lib/src/vfs_namespace.dart`、`lib/src/syscall_gate.dart` の全既存公開型・メソッドシグネチャを 100% 維持すること。
- **作る成果**:
  - `_QuotaDimensionSpec` 集約済み `quota.dart`、単方向 3 分割されたメモリ型＋`ContextPageDirectoryFormatter`、純粋パス正規化／ACL 分離済み `VfsNamespace`、3 分割済み `SyscallGate` パイプライン、および新規単体テスト 4 本。
- **開始条件・依存**:
  - なし（初回から即時開始可能。担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1903]` の非対称仕様マトリクス（`requestedCostMicroUsd: 0` 許容 vs トークン `<= 0` 拒否、All-or-Nothing 寄付予約、各 `reason`/`details` キー）を遵守して `quota.dart` を集約する。
  2. `[D-1904]` に従い `page_types.dart` の 20 型を 3 モジュールへ分割して `page_types.dart` を純バレル化し、`ContextPageDirectoryFormatter` を分離する。
  3. `[D-1905]` に従い `VfsPathNormalizer` / `VfsSubpathAcl`（純 Dart）と `SyscallContracts` / `SyscallPolicyPipeline`（Stage 0.5/4.5 協調停止共通化・Hook 改変後 Stage 1/2 強制再検証）を分離する。
  4. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_kernel`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_kernel/test`（既存 22 本＋新規 4 本全件 pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-1` pass）
     - **`E3`**: `packages/agent_kernel/lib/` 配下で `dart:io` を import するファイルが `lib/src/vfs_namespace.dart` 1 本のみであることをコード照合する。
- **統合先・後続への引き渡し**:
  - Wave 1 合流ゲートを経て Wave 2（`WP-2A`, `WP-2B`）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-1C` — `agent_domain` `board_card.dart`（11 型）の `src/board/` 6 分割・`copyWith` 整理・`BoardStateMachine` パイプライン化
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-1C` / `board_card.dart`（2,296 行・11 型）を `src/board/` 配下の 6 責務モジュールへ分解し、`BoardCard.copyWith` / `fromJson` の重複圧縮、`BoardStateMachine.evaluateTransition` のガードパイプライン化、および Wave 2 `[D-1912]` 連携用のスキーマキー定数公開を行う / `REQ-03`, `REQ-10`（`[D-1906]`、`[D-1912]` 連携定数、`[D-1925]`）
- **必要な入力・参照版**:
  - 基準ソース版 `503ba4c1cba242646ae194ce47cbd29fc98279f6`
  - `40_specification.md` §1, §3.2
  - `42_spec_wave1_foundation_wire_kernel_domain.md` §1, §4（`[D-1906]`）
  - `42_spec_wave2_drivers_catalogs_and_splits.md` §3（`[D-1912]` の `BoardCard.derivedJsonKeys` / `BoardCard.markdownBodyJsonKeys` 仕様）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_domain/` 配下のみ）**:
    - 既存更新（1 本）:
      - `packages/agent_domain/lib/src/board_card.dart`（6 モジュールの純粋再エクスポートバレル化）
    - 新規作成（6 本 — **すべて `import 'dart:io'` 厳禁・純 Dart**）:
      - `packages/agent_domain/lib/src/board/board_enums.dart`
      - `packages/agent_domain/lib/src/board/ao_dev_card_header.dart`
      - `packages/agent_domain/lib/src/board/card_budget.dart`
      - `packages/agent_domain/lib/src/board/board_discussion_and_prompt.dart`
      - `packages/agent_domain/lib/src/board/board_card_model.dart`（`BoardCard.derivedJsonKeys` と `BoardCard.markdownBodyJsonKeys` 公開定数を含む）
      - `packages/agent_domain/lib/src/board/board_state_machine.dart`
    - 新規テスト（1 本）:
      - `packages/agent_domain/test/board_card_split_and_state_machine_pipeline_test.dart`
  - **編集禁止境界**:
    - `packages/agent_domain/pubspec.yaml`、既存テスト 5 本のアサーション緩和、および `packages/agent_domain/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - `E3-1`: `packages/agent_domain/lib/` 配下全ファイルで `import 'dart:io'`、ネットワーク／プロセス API、`stdout` 識別子参照を **0 件** とすること。
    - 実コード `packages/agent_domain/lib/src/board_card.dart` の全公開契約——`BoardCardState` 全 10 状態と旧エイリアス（`'todo'` → `backlog`, `'running'` → `inProgress`）、`AoDevCardHeader`（`parse`, `normalizePlanDir`）、`CardBudget`、`PendingInputPrompt`、`BoardDiscussionEntry`、`BoardCard` の全不変フィールド（`final`＋不変コレクションビュー）と全既存名前付きパラメータ（変更可能な全フィールドおよび 20 個の `clear*` フラグ）を持つ `copyWith` シグネチャ、`BoardStateMachine` の 2 公開静的メソッド（`parseStateOrError`, `evaluateTransition`）と上限到達時の `BoardCardState.needsInput` 昇格・`pendingInput` 生成・全 `FormatException` / `SyscallError` 理由コード（`INVALID_BOARD_TRANSITION`, `CARD_HAS_CONFLICTS`, `SEGREGATION_OF_DUTIES_VIOLATION`, `EMPTY_REWORK_COMMENT` 等）、および `lib/src/board_card.dart` / `lib/agent_domain.dart` からの全 11 シンボル公開互換——を 100% 維持すること。
- **作る成果**:
  - `src/board/` 6 モジュール、再エクスポートバレル `src/board_card.dart`、`BoardCard` スキーマ分類定数、および全フィールド JSON ラウンドトリップ／全 20 `clear*` フラグ／`BoardStateMachine` 遷移ガードパイプライン単体テスト。
- **開始条件・依存**:
  - なし（初回から即時開始可能。担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1906]` の表に従い 11 公開シンボルを `src/board/*.dart` 6 ファイルへ分割し、`board_card.dart` を純バレル化する。
  2. `board_card_model.dart` で sentinel + `_resolveNullableField<T>` と `JsonMapReader` により `copyWith` / `fromJson` を整理し、`BoardCard.derivedJsonKeys`（`{'taskId', 'column', 'legacyState'}`）と `BoardCard.markdownBodyJsonKeys`（`{'description', 'acceptanceCriteria', 'discussionLog'}`）を公開する（これにより Wave 2 `WP-2B` が `agent_domain` 無編集で完結する）。
  3. `board_state_machine.dart` で `parseStateOrError` を維持しつつ `evaluateTransition` を実コードと同一の遷移ガード・SoD・上限 `needsInput` 昇格規則を持つ内部ステップパイプラインへ整理し、単体テストを追加する。
  4. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_domain`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_domain/test`（既存 5 本＋新規 1 本全件 pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-1` pass）
     - **`E3`**: `src/board/` 6 分割・不変フィールド・`dart:io` 0 件・`board_card.dart` 再エクスポート互換をコード照合する。
- **統合先・後続への引き渡し**:
  - **Wave 1 合流確認（担当: Lv.2 implement leader）**: `WP-1A`, `WP-1B`, `WP-1C` 全完了時点で排他境界を照合し、`42_spec_wave5_acp_cli_and_workbench.md` §4 `[D-1925]` ⑤ の Wave 節目検証（`mise run analyze` → `mise run web:check` → `Stage 3 E3` → `mise run test`）が全件 pass することを確認してから Wave 2（`WP-2A`, `WP-2B`）を解放する。
- **未実施・未解決**:
  - なし。

---

### Wave 2：ドライバ層整理・拡張カタログ化（2 並列：`WP-2A`, `WP-2B`）

> **Wave 2 排他並列保証（実コード裏取り済み）**: `packages/agent_drivers/lib/agent_drivers.dart`（L8）は既に `export 'llm_drivers.dart';` を宣言しているため、`WP-2A`（LLM 系）は **`lib/llm_drivers.dart` と `lib/src/llm/**` と新規 LLM テスト 5 本のみ** を編集すればメインバレルからも自動公開される。一方 `WP-2B`（非 LLM 系）は **`lib/{agent_drivers,fs_jj_drivers,skill_drivers}.dart` と `lib/src/{jj,exec,memory,skills,session,board}/**` と新規非 LLM テスト 3 本のみ** を編集し、`WP-1C` で先行公開された `BoardCard` 定数を参照するだけで `agent_domain` にも触れない。よって **`WP-2A` と `WP-2B` の重複編集ファイルは厳密に 0 件** である。

#### `WP-2A` — `agent_drivers` LLM プロバイダ戦略・モデル系統カタログ・共通 JSON/Gateway 統合・3 大 LLM ドライバ／Executor 分解
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-2A` / 7 プロバイダ分岐とモデル系統プレフィックス規則を `LlmProviderStrategy` と `ModelFamilyCatalog` に集約し、`LlmWireJsonCodec`・`GatewayOpenAiCompatDriver` の共通化、および `LlmChatSyscallExecutor`（単一終端監査）・`GeminiDriver`・`OpenAiDriver` の責務分離を行う / `REQ-04`, `REQ-10`（`[D-1907]`, `[D-1908]`, `[D-1909]`, `[D-1925]`）
- **必要な入力・参照版**:
  - Wave 1 完了版（`WP-1A`, `WP-1B`, `WP-1C` 統合済み）
  - `40_specification.md` §3.3 #4, §4
  - `42_spec_wave2_drivers_catalogs_and_splits.md` §1, §2（`[D-1907]`, `[D-1908]`, `[D-1909]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_drivers` の LLM 領域のみ）**:
    - 既存更新（16 本）:
      - バレル: `packages/agent_drivers/lib/llm_drivers.dart`（**このバレル 1 本のみ編集可**）
      - `packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart`
      - `packages/agent_drivers/lib/src/llm/model_catalog_service.dart`（テスト直接 import パス互換維持）
      - `packages/agent_drivers/lib/src/llm/context_window_resolver.dart`
      - `packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart`
      - `packages/agent_drivers/lib/src/llm/vision_capability_resolver.dart`
      - `packages/agent_drivers/lib/src/llm/gateway_cache_policy.dart`
      - `packages/agent_drivers/lib/src/llm/llm_router.dart`
      - `packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart`（テスト直接 import パス互換維持）
      - `packages/agent_drivers/lib/src/llm/openrouter_driver.dart`
      - `packages/agent_drivers/lib/src/llm/nous_portal_driver.dart`
      - `packages/agent_drivers/lib/src/llm/llm_sse_decoder.dart`
      - `packages/agent_drivers/lib/src/llm/ollama_driver.dart`
      - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`
      - `packages/agent_drivers/lib/src/llm/gemini_driver.dart`
      - `packages/agent_drivers/lib/src/llm/openai_driver.dart`
    - 新規作成（11 本）:
      - `packages/agent_drivers/lib/src/llm/model_family_catalog.dart`
      - `packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart`
      - `packages/agent_drivers/lib/src/llm/llm_wire_json_codec.dart`
      - `packages/agent_drivers/lib/src/llm/gateway_open_ai_compat_driver.dart`
      - `packages/agent_drivers/lib/src/llm/llm_context_frame_preparer.dart`
      - `packages/agent_drivers/lib/src/llm/llm_media_input_resolver.dart`
      - `packages/agent_drivers/lib/src/llm/llm_queued_retry_invoker.dart`
      - `packages/agent_drivers/lib/src/llm/gemini_explicit_cache_manager.dart`
      - `packages/agent_drivers/lib/src/llm/gemini_wire_codec.dart`
      - `packages/agent_drivers/lib/src/llm/openai_responses_wire_codec.dart`
      - `packages/agent_drivers/lib/src/llm/openai_responses_stream_parser.dart`
    - 新規テスト（5 本）:
      - `packages/agent_drivers/test/model_family_catalog_test.dart`
      - `packages/agent_drivers/test/llm_provider_strategy_test.dart`
      - `packages/agent_drivers/test/llm_wire_json_codec_test.dart`
      - `packages/agent_drivers/test/gateway_open_ai_compat_driver_test.dart`
      - `packages/agent_drivers/test/llm_executor_and_driver_splits_test.dart`
  - **編集禁止境界**:
    - `packages/agent_drivers/lib/{agent_drivers,fs_jj_drivers,mcp_drivers,skill_drivers,web_drivers}.dart`、`packages/agent_drivers/lib/src/` 内の `llm/` 以外の全サブディレクトリ、既存テストファイル、`test/support/driver_test_support.dart`、および他パッケージは一切編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - テスト直接参照 4 パス（`package:agent_drivers/src/llm/{llm_env_loader,model_catalog_service,models_config,open_ai_compat_driver}.dart`）のファイルパスおよび既存コンストラクタ（7 個の `*BaseUrl` 引数含む）・公開静的メソッド（`GeminiCachedContentEntry` 再 export 含む）を 100% 維持すること。
    - `E3-3`: `stdout` 直接参照 0 件。エラー詳細には必ず `SecretRedactor` を適用すること。
- **作る成果**:
  - `ModelFamilyCatalog`, `LlmProviderStrategy` / `LlmProviderRegistry`, `LlmWireJsonCodec`, `GatewayOpenAiCompatDriver`、分解済み `LlmChatSyscallExecutor`（単一 `finally` 終端監査＋Case A ロールバック保証）・`GeminiDriver`・`OpenAiDriver`、および新規単体テスト 5 本。
- **開始条件・依存**:
  - Wave 1 全 WP（`WP-1A`, `WP-1B`, `WP-1C`）完了および Wave 1 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1907]` に従い `model_family_catalog.dart` と `llm_provider_strategy.dart` を実装し、既存リゾルバ／マッパ／ルータから委譲する。
  2. `[D-1908]` に従い `LlmWireJsonCodec` と `GatewayOpenAiCompatDriver` を導入し、`OpenRouterDriver` / `NousPortalDriver` および各ドライバの JSON デコードを統合する。
  3. `[D-1909]` に従い `LlmChatSyscallExecutor`（単一終端 `_emitTerminalLlmIoAudit` & `CaseAPageDeltaTransaction`）、`GeminiDriver`（キャッシュ／Wire 分離＋404/400 1 回フォールバック）、`OpenAiDriver`（Wire／SSE 分離＋暗号化推論 400 1 回フォールバック）を分解し、新設 11 本を `lib/llm_drivers.dart` に `export` する。
  4. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_drivers`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_drivers/test/model_family_catalog_test.dart packages/agent_drivers/test/llm_provider_strategy_test.dart packages/agent_drivers/test/llm_wire_json_codec_test.dart packages/agent_drivers/test/gateway_open_ai_compat_driver_test.dart packages/agent_drivers/test/llm_executor_and_driver_splits_test.dart packages/agent_drivers/test/llm_drivers_test.dart packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart packages/agent_drivers/test/llm_retry_policy_test.dart packages/agent_drivers/test/llm_router_reasoning_effort_test.dart packages/agent_drivers/test/models_config_and_catalog_test.dart packages/agent_drivers/test/new_providers_driver_test.dart packages/agent_drivers/test/ollama_metadata_and_transport_test.dart packages/agent_drivers/test/open_ai_compat_base_test.dart packages/agent_drivers/test/provider_execution_queue_test.dart packages/agent_drivers/test/provider_reasoning_effort_test.dart packages/agent_drivers/test/gemini_explicit_cache_test.dart`（全件 pass）
     - **`E3`**: モデル系統プレフィックスの `model_family_catalog.dart` 一元化、`llm_chat_syscall_executor.dart` の `logLlmIo` 単一終端化、およびテスト直接参照 4 パス維持をコード照合する。
- **統合先・後続への引き渡し**:
  - `WP-2B` と合流して Wave 2 節目検証を通過後、Wave 3 `WP-3A` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-2B` — `agent_drivers` 非 LLM 系分割（`JjMainlineMergeOps` 2 分割・`JjCliRunner` 共通化・Exec/PageIn/Skill/Session 分割・`BoardCardMarkdownCodec` 同期）
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-2B` / `JjMainlineMergeOps` の 2 分割と `JjCliRunner` 共通ヘルパ集約、`SysExecClassifier` / `Win32JobExecDriver` 分離、`sys_mem_pagein` の Strategy レジストリ化、スキル／セッション永続化の分割・バリデータ共通化、および `BoardCard.toJson()` と `BoardCardMarkdownCodec` の宣言的スキーマ同期を実装する / `REQ-05`, `REQ-03`, `REQ-10`（`[D-1910]`, `[D-1911]`, `[D-1912]`, `[D-1925]`）
- **必要な入力・参照版**:
  - Wave 1 完了版（特に `WP-1C` で公開された `BoardCard.derivedJsonKeys` / `BoardCard.markdownBodyJsonKeys`）
  - `40_specification.md` §3.1〜§3.3
  - `42_spec_wave2_drivers_catalogs_and_splits.md` §1, §3（`[D-1910]`, `[D-1911]`, `[D-1912]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_drivers` の非 LLM 領域のみ）**:
    - 既存更新（18 本）:
      - バレル: `packages/agent_drivers/lib/{agent_drivers,fs_jj_drivers,skill_drivers}.dart`（**`lib/llm_drivers.dart` は編集禁止**）
      - `packages/agent_drivers/lib/src/jj/{jj_mainline_merge_ops,jj_cli_runner,jj_driver,jj_stacked_merge_ops,jj_workspace_manager,jj_tx_manager}.dart`
      - `packages/agent_drivers/lib/src/exec/{sys_exec_classifier,win32_job_exec_driver}.dart`
      - `packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`
      - `packages/agent_drivers/lib/src/skills/{growth_revert_driver,skill_directory_loader,skill_mutation_validator,shared_skill_promoter}.dart`
      - `packages/agent_drivers/lib/src/session/session_snapshot_store.dart`
      - `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`
    - 新規作成（13 本）:
      - `packages/agent_drivers/lib/src/jj/{jj_mainline_card_integrator,jj_plan_squash_ops}.dart`
      - `packages/agent_drivers/lib/src/exec/{exec_command_normalizer,exec_path_acl_validator,builtin_dart_exec_rules,sys_exec_approval_scope,sys_exec_syscall}.dart`
      - `packages/agent_drivers/lib/src/memory/{mem_pagein_syscall,mem_pagein_media_handler}.dart`
      - `packages/agent_drivers/lib/src/skills/skill_read_syscalls.dart`
      - `packages/agent_drivers/lib/src/session/{session_snapshot_redactor,session_snapshot_models}.dart`
      - `packages/agent_drivers/lib/src/board/board_card_frontmatter_schema.dart`
    - 新規テスト（3 本）:
      - `packages/agent_drivers/test/jj_cli_runner_helpers_test.dart`
      - `packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart`
      - `packages/agent_drivers/test/board_card_schema_sync_test.dart`
  - **編集禁止境界**:
    - `packages/agent_drivers/lib/llm_drivers.dart`、`packages/agent_drivers/lib/{mcp_drivers,web_drivers}.dart`、`packages/agent_drivers/lib/src/llm/**`、テスト直接参照 5 パスを含む `packages/agent_drivers/lib/src/common/**`、既存テストファイル、`test/support/driver_test_support.dart`、および `packages/agent_domain/**` を含む他パッケージは一切編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - **`E3-2` 最重要制約**: `packages/agent_drivers/lib/src/jj/jj_driver.dart` は同パスを維持し、`final AsyncMutex _mutex` 宣言を **厳密に 1 箇所のみ** 保持すること（分割先クラスに別個の `AsyncMutex` を新設しないこと）。
    - テスト直接参照 5 パス（`package:agent_drivers/src/common/{atomic_file_writer,ip_address_guard,shell_tokenizer,utf8_text_guard,yaml_frontmatter_parser}.dart`）を無変更維持すること。
    - `SessionSnapshotRedactor` の暗号署名フィールド保全（`[D-817] §5.3`）を維持すること。
    - `BoardCardMarkdownCodec` の既存公開シグネチャ（`encode(BoardCard card, {SecretRedactor? redactor})`, `decode(String rawContent)`, `redactCard(BoardCard card, {SecretRedactor? redactor})`）、実在の全マスク対象フィールド（`title`, `pendingInput`［`question`, `options`, `contextSummary`］, `diagnosticReason`, `description`, `acceptanceCriteria`, `discussionLog[].message`, `originChatContextId`, `originPersonaId`, `decomposedFromCardId`, `integratedBy`）、および `card.md` 出力フォーマット（先頭 `schemaVersion: 1`＋実在フロントマター全キー順序 `cardId`〜`updatedAtUtc`、`assigned_reasoning_effort` の非 `null` 時ダブルクォート付き出力、`state` / `integrationStatus` のみ bare token、第 3 セクション見出し `## Discussion Timeline`）の byte-for-byte 完全一致を維持すること。
- **作る成果**:
  - `JjMainlineCardIntegrator` / `JjPlanSquashOps`＋`JjCliRunner` 共通ヘルパ、`exec/` 5 モジュール分割、`CleanPageReplayHandler` Strategy レジストリ＋`MemPageinMediaHandler`、スキル／セッション分割、`BoardCardFrontmatterSchema` 同期機構、および新規単体テスト 3 本。
- **開始条件・依存**:
  - Wave 1 全 WP（`WP-1A`, `WP-1B`, `WP-1C`）完了および Wave 1 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1910]` に従い `JjCliRunner` に 4 共通ヘルパを集約し、`JjMainlineMergeOps` を 2 分割＋Facade 再 export 化し、`JjDriver` の単一 `_mutex` を維持したまま業務検証を各 Manager/Ops へ整理する。
  2. `[D-1911]` に従い `src/exec/`、`src/memory/`（8 種ソース Syscall の `Map<String, CleanPageReplayHandler>` 化）、`src/skills/`（`SkillMutationValidator` 共通化）、`src/session/`（署名保全 Redactor / Models 分離）を分割し、元ファイルからの再 export で全バレル互換を保つ。
  3. `[D-1912]` に従い `BoardCardFrontmatterSchema`（先頭 `schemaVersion: 1`＋実在フロントマター全キー順序定義＋`assertCompleteSchemaCoverage`）を導入し、公開シグネチャと byte-for-byte 出力を維持したまま `BoardCardMarkdownCodec` の `encode` / `decode` / `redactCard` を統合する。
  4. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_drivers`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_drivers/test/jj_cli_runner_helpers_test.dart packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart packages/agent_drivers/test/board_card_schema_sync_test.dart packages/agent_drivers/test/jj_mainline_merge_ops_test.dart packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart packages/agent_drivers/test/jj_tx_test.dart packages/agent_drivers/test/jj_read_test.dart packages/agent_drivers/test/exec_policy_and_classifier_test.dart packages/agent_drivers/test/win32_job_exec_test.dart packages/agent_drivers/test/page_freshness_and_window_test.dart packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart packages/agent_drivers/test/growth_revert_and_promote_driver_test.dart packages/agent_drivers/test/skill_mutation_validator_test.dart packages/agent_drivers/test/session_snapshot_and_job_store_test.dart packages/agent_drivers/test/board_card_markdown_codec_test.dart packages/agent_drivers/test/board_card_store_test.dart packages/agent_drivers/test/common_foundation_test.dart`（全件 pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-2` pass）
     - **`E3`**: `jj_driver.dart` の単一 `final AsyncMutex _mutex`、`CleanPageReplayHandler` レジストリ化、`BoardCardMarkdownCodec` の `BoardCardFrontmatterSchema` 同期および公開シグネチャ維持をコード照合する。
- **統合先・後続への引き渡し**:
  - **Wave 2 合流確認（担当: Lv.2 implement leader）**: `WP-2A` と `WP-2B` の完了合流時に排他境界逸脱 0 件を照合し、Wave 節目検証（`mise run analyze` → `mise run web:check` → `Stage 3 E3` → `mise run test`）の全件 pass を確認してから Wave 3 `WP-3A` を解放する。
- **未実施・未解決**:
  - なし。

---

### Wave 3：カンバン台帳 GodClass 解体（直列 2 段階：`WP-3A` → `WP-3B`）

> **Wave 3 直列化理由**: `WP-3A`（`WorkspaceTaskLedger` 7,160 行の UoW 化と 9 サービス分解）と `WP-3B`（`PersonaBoardSyscalls` 3 分割・`BoardCoordinator`・`BoardEventBusRunner` 分離）は同一 `packages/agent_runtime/lib/src/board/` および `lib/agent_runtime.dart` 上で密接に連携するため、`WP-3A` で台帳 Facade と共通検証器をグリーン確定させてから `WP-3B` を直列実行する。

#### `WP-3A` — `LedgerStateStore` / `LedgerTransaction`（UoW）導入・`WorkspaceTaskLedger` 9 サービス分解・`CardMutationValidator` 共通化・台帳逆依存除去
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-3A` / `LedgerStateStore` と `LedgerTransaction`（Unit of Work）を導入して保存先行・ロック解放後 FIFO イベント配信を一本化し、`WorkspaceTaskLedger`（7,160 行）を 9 責務サービス＋全公開メンバ Facade へ分解、`CardMutationValidator` 集約および台帳からの上位逆方向 import（`persona_board_syscalls.dart`, `actor_session_manager.dart`）完全除去を行う / `REQ-06`, `REQ-10`（`[D-1913]`, `[D-1914]`、`[D-1915]` の `PersonaDirectoryRouter` / `CardResumeTarget` 先行抽出、`[D-1925]`）
- **必要な入力・参照版**:
  - Wave 2 完了版（`WP-2A`, `WP-2B` 統合済み）
  - `40_specification.md` §3.1〜§3.3
  - `42_spec_wave3_4_runtime_ledger_and_catalog.md` §1.1（ロック階層 `Level 0`→`Level 3`・永続化先行・ロック解放後配信）、§2（`[D-1913]`, `[D-1914]`, `[D-1915]` ②-1 依存逆転解消）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_runtime/` 配下）**:
    - 既存更新（4 本）:
      - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`（全公開メンバ維持 Facade＋分割型 `export`）
      - `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`（今回は `PersonaDirectoryRouter` 抽出分の委譲と `export 'persona_directory_router.dart';` のみ先行適用。残る 3 分割本体は `WP-3B` で実施）
      - `packages/agent_runtime/lib/src/actor_session_manager.dart`（`CardResumeTarget` 再 export と `resolveCardResumeTarget` 1 行委譲のみ）
      - `packages/agent_runtime/lib/agent_runtime.dart`（`persona_directory_router.dart` 等の公開整合）
    - 新規作成（15 本 — `packages/agent_runtime/lib/src/board/` 配下）:
      - `board_events.dart`
      - `board_ledger_models.dart`
      - `in_memory_board_card_store.dart`
      - `ledger_state_store.dart`（`LedgerStateStore`, `LedgerTransaction`）
      - `board_dag_inspector.dart`
      - `card_validation_policy.dart`（`CardMutationValidator`）
      - `card_crud_service.dart`
      - `board_restore_reconciler.dart`
      - `stacked_cascade_service.dart`
      - `card_governance_service.dart`
      - `card_deletion_archive_service.dart`
      - `card_mainline_integration_service.dart`
      - `plan_squash_service.dart`
      - `persona_directory_router.dart`（`KernelBootstrap` / `BoardCoordinator` 依存 0 件）
      - `card_resume_target_resolver.dart`
    - 新規テスト（1 本）:
      - `packages/agent_runtime/test/ledger_transaction_and_validator_test.dart`
  - **編集禁止境界**:
    - `packages/agent_runtime/lib/src/worker/child_isolate_bootstrap.dart`、`packages/agent_runtime/lib/src/sub_agent_worker.dart`、既存テストファイルのアサーション緩和、および `packages/agent_runtime/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - `42_spec_wave3_4_runtime_ledger_and_catalog.md` §1.1 の単方向ロック階層（`Level 1 _cardMutex` → `Level 2 JjDriver._mutex` → `Level 3 JjCliRunner`）、永続化先行（`store.save` 成功前メモリ無変更）、ロック解放後 FIFO 配信を厳守すること。
    - `[D-1914]` に列挙された `WorkspaceTaskLedger` の全公開メンバ（静的 2・プロパティ 13・ゲッタ 7・同期 14・非同期 44）のシグネチャと戻り値型を 1 つも欠かさず Facade で維持すること。
    - `E3-2` / `E3-3`: `stdout` 直接参照 0 件。
- **作る成果**:
  - `LedgerStateStore` / `LedgerTransaction`、台帳 9 責務サービス群、`CardMutationValidator`、逆方向 import 0 件の `WorkspaceTaskLedger` Facade、`PersonaDirectoryRouter` / `CardResumeTarget` 基盤、および `ledger_transaction_and_validator_test.dart`。
- **開始条件・依存**:
  - Wave 2 全 WP（`WP-2A`, `WP-2B`）完了および Wave 2 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `persona_directory_router.dart` と `card_resume_target_resolver.dart` を先行抽出し、台帳から上位モジュールへの逆方向依存を断つ。
  2. `[D-1913]` に従い単一 `_cardMutex` を保有する `LedgerStateStore` と `LedgerTransaction` を実装する。
  3. `[D-1914]` に従い `CardMutationValidator` と 9 責務サービスを実装し、`workspace_task_ledger.dart` を薄い委譲 Facade＋再 export バレルへ書き換える。
  4. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_runtime packages/agent_acp`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_runtime/test`（新規 `ledger_transaction_and_validator_test.dart` 含む全テスト pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（pass）
     - **`E3`**: `lib/src/board/` 内で `_cardMutex` 宣言が `ledger_state_store.dart` 1 箇所のみであること、および台帳モジュール群に `persona_board_syscalls.dart` / `actor_session_manager.dart` import が 0 件であることをコード照合する。
- **統合先・後続への引き渡し**:
  - `WP-3B` へ `WorkspaceTaskLedger` Facade、`CardMutationValidator`、`PersonaDirectoryRouter` を引き渡す。
- **未実施・未解決**:
  - なし（`persona_board_syscalls.dart` の残り分割および `BoardCoordinator` / `BoardEventBusRunner` 分割は次段 `WP-3B` で実施）。

---

#### `WP-3B` — `persona_board_syscalls.dart` 3 分割・`BoardCoordinator` 遷移パイプライン＆監査統合・`BoardEventBusRunner` 3 ランナー分離
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-3B` / `persona_board_syscalls.dart` を相談ランナーとボード Syscall 記述子へ分割し、`BoardCoordinator` の遷移後副作用を `BoardTransitionSubscriber` パイプラインへ、Plan Squash 承認・監査を `AuditedApprovalExecutor` へ整理し、`BoardEventBusRunner` を 3 実行ランナーへ責務分離する / `REQ-06`, `REQ-10`（`[D-1915]`, `[D-1925]`）
- **必要な入力・参照版**:
  - `WP-3A` 完了版
  - `40_specification.md` §3.1, §3.3 #2
  - `42_spec_wave3_4_runtime_ledger_and_catalog.md` §1.1, §2（`[D-1915]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_runtime/` 配下）**:
    - 既存更新（6 本）:
      - `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`（Facade 化）
      - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
      - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`（`export 'board_card_session_binder.dart' show BoardExecutionRunner;` 維持）
      - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（`persona_directory_router.dart` 直接 import へ整理）
      - `packages/agent_runtime/lib/src/persona_inspection_service.dart`（`persona_directory_router.dart` 直接 import へ整理）
      - `packages/agent_runtime/lib/agent_runtime.dart`
    - 新規作成（7 本 — `packages/agent_runtime/lib/src/board/` 配下）:
      - `persona_consult_runner.dart`
      - `board_syscall_descriptors.dart`
      - `board_transition_pipeline.dart`
      - `audited_approval_executor.dart`
      - `board_card_session_binder.dart`
      - `board_implementation_runner.dart`
      - `board_review_runner.dart`
    - 新規／補強テスト（1 本）:
      - `packages/agent_runtime/test/board_transition_pipeline_and_approval_audit_test.dart`（遷移 Subscriber 順序、Plan Squash 承認待機中キャンセル／Stale 検知 5 経路監査ログ検証）
  - **編集禁止境界**:
    - `child_isolate_bootstrap.dart`、`sub_agent_worker.dart`、既存テストファイルのアサーション緩和、および `packages/agent_runtime/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - `42_spec_wave3_4_runtime_ledger_and_catalog.md` §1.1（`ApprovalGate.evaluate` 待機中のロック非保持＋承認通過後の Stale 再検証 `ECONFLICT: PLAN_SQUASH_STALE_STATE`）、および `ChatNotificationBridge.onCardStateChanged` の `ledger.onCardStateChanged` 結線維持を厳守すること。
    - `E3-2` / `E3-3`: `stdout` 直接参照 0 件。
- **作る成果**:
  - 3 分割済み `persona_board_syscalls`、`BoardTransitionSubscriber` パイプライン、`AuditedApprovalExecutor`、3 分割済み `BoardEventBusRunner`、および単体テスト。
- **開始条件・依存**:
  - `WP-3A` 完了（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1915]` に従い `PersonaConsultRunner` と `board_syscall_descriptors.dart`（`CardMutationValidator` 利用）を分離し、`persona_board_syscalls.dart` を Facade 化する。
  2. `BoardTransitionSubscriber` 4 購読者パイプラインと `AuditedApprovalExecutor` を実装して `BoardCoordinator` を整理する。
  3. `BoardCardSessionBinder` / `BoardImplementationRunner` / `BoardReviewRunner` を分離して `BoardEventBusRunner` を整理する。
  4. **Wave 3 節目検証**を実行する:
     - **`E1`**:
       - `mise run analyze`
       - `mise run web:check`
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`
       - `mise run test`（`agent_runtime` および下流 `agent_acp` 全カンバン・相談・Plan Squash テスト含む全件 pass）
     - **`E3`**: `AuditedApprovalExecutor` への 5 重監査集約、`BoardTransitionSubscriber` 化、および逆方向依存解消をコード照合する。
- **統合先・後続への引き渡し**:
  - Wave 3 完了として Wave 4 `WP-4A` へ引き渡す。
- **未実施・未解決**:
  - なし（`PersonaConsultRunner` の `deriveChildSession` 接続と `board_syscall_descriptors.dart` の `SyscallCatalog` / `SyscallAccessGuard` 統合は次段 Wave 4 `WP-4A`/`WP-4B` で接続完了させる）。

---

### Wave 4：ランタイム実行系 & Syscall カタログ化（直列 2 段階：`WP-4A` → `WP-4B`）

#### `WP-4A` — `SyscallCatalog` & `SyscallAccessGuard`・`KernelBootstrapConfig.deriveChildSession`・共通 Registry/Queue プリミティブ導入
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-4A` / 全標準 Syscall の権限・スキーマ・露出フィルタ・PassGate 判定を単一情報源から導出する `SyscallCatalog` と宣言的 `SyscallAccessGuard`、派生セッション設定ビルダ `KernelBootstrapConfig.deriveChildSession`、および `WorkspaceScopedRegistry<T>` / `DrainableAsyncQueue` 共通プリミティブを導入する / `REQ-07`, `REQ-10`（`[D-1916]`, `[D-1917]`, `[D-1925]`）
- **必要な入力・参照版**:
  - Wave 3（`WP-3B`）完了版
  - `40_specification.md` §4
  - `42_spec_wave3_4_runtime_ledger_and_catalog.md` §1.2（セッション設定優先順位・`personaConsult` の `startupReasoningEffort` 非継承特例）、§3（`[D-1916]`, `[D-1917]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_runtime/` 配下）**:
    - 既存更新（10 本）:
      - `packages/agent_runtime/lib/src/process_syscalls.dart`
      - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
      - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`
      - `packages/agent_runtime/lib/src/board/board_syscall_descriptors.dart`
      - `packages/agent_runtime/lib/src/board/shared_board_syscalls.dart`
      - `packages/agent_runtime/lib/src/board/board_coordinator.dart`（`BoardCoordinatorRegistry` の `WorkspaceScopedRegistry` 利用）
      - `packages/agent_runtime/lib/src/board/shared_board_coordinator.dart`（`SharedBoardCoordinatorRegistry` の `WorkspaceScopedRegistry` 利用）
      - `packages/agent_runtime/lib/src/board/board_mainline_integrator.dart`（`DrainableAsyncQueue` / Idle 待機利用）
      - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`（`DrainableAsyncQueue` / Idle 待機利用）
      - `packages/agent_runtime/lib/agent_runtime.dart`
    - 新規作成（5 本 — `packages/agent_runtime/lib/src/` 配下）:
      - `syscalls/syscall_access_guard.dart`
      - `syscalls/syscall_catalog.dart`
      - `syscalls/process_syscall_descriptors.dart`
      - `common/workspace_scoped_registry.dart`
      - `common/drainable_async_queue.dart`
    - 新規テスト（2 本）:
      - `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart`
      - `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart`
  - **編集禁止境界**:
    - `child_isolate_bootstrap.dart`、`sub_agent_worker.dart`、既存テストファイルのアサーション緩和、および `packages/agent_runtime/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - `defaultSyscallRequiredRights`, `groupChatDeniedSyscalls`, `webResearcherAllowedToolNames`, `filterToolSchemasForPcb`（Prefix KV キャッシュ安定用の辞書順ソート・Stage 1 非フィルタ順序含む）、`BoardCoordinatorRegistry.scopeKey` 等の既存公開シグネチャと導出値完全一致を 100% 維持すること。
    - `E3-2` / `E3-3`: `stdout` 直接参照 0 件。
- **作る成果**:
  - `SyscallCatalog` / `SyscallCatalogEntry` / `SyscallExposurePolicy`、`SyscallAccessGuard`、`process_syscall_descriptors.dart`、`KernelBootstrapConfig.deriveChildSession`（`DerivedSessionKind` 4 種）、`WorkspaceScopedRegistry<T>`、`DrainableAsyncQueue`、および単体テスト 2 本。
- **開始条件・依存**:
  - Wave 3（`WP-3B`）完了および Wave 3 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1916]` に従い `SyscallAccessGuard`、`process_syscall_descriptors.dart`、`SyscallCatalog` を実装し、`process_syscalls.dart`・`SessionContextCompiler`・ボード／共有ボード Syscall を単一カタログ参照へ統合する。
  2. `[D-1917]` に従い `bootstrap_config.dart` に `deriveChildSession` を実装し、`WorkspaceScopedRegistry` と `DrainableAsyncQueue` を実装して既存レジストリ・キューへ適用する。
  3. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_runtime packages/agent_acp`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_runtime/test`（新規 2 本含む全テスト pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（pass）
     - **`E3`**: 権限表・露出集合・スキーマ構築が `SyscallCatalog` 単一情報源から導出されていることをコード照合する。
- **統合先・後続への引き渡し**:
  - `WP-4B` へ `SyscallCatalog`、`deriveChildSession`、および共通プリミティブを引き渡す。
- **未実施・未解決**:
  - なし（`KernelBootstrap.create`、`PersonaConsultRunner`、`RetrospectiveRunner`、`LeadAgent` 等への全面適用と実行系分解は次段 `WP-4B` で実施）。

---

#### `WP-4B` — `agent_runtime` 実行系・Bootstrap・Worker・Growth・ProcessRunner（`LeadAgent`）の責務分解
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-4B` / `WP-4A` の単一カタログと `deriveChildSession`・共通プリミティブを用いて、`ActorSessionManager`・`GroupChatOrchestrator`・`KernelBootstrap`・`IsolateWorkerHost`・`SupervisedTaskRunner`・`BackgroundJobScheduler`・`RetrospectiveRunner`・`ProcessRunner`（`LeadAgent`）を単一責務モジュール群へ分解する / `REQ-07`, `REQ-10`（`[D-1918]`, `[D-1919]`, `[D-1925]`）
- **必要な入力・参照版**:
  - `WP-4A` 完了版
  - `40_specification.md` §3.2, §3.3 #3
  - `42_spec_wave3_4_runtime_ledger_and_catalog.md` §1.2, §3（`[D-1918]`, `[D-1919]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_runtime/` 配下）**:
    - 既存更新（11 本）:
      - `packages/agent_runtime/lib/src/actor_session_manager.dart`
      - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`
      - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`SyscallCatalog.registerDefinitionsToGate` & `deriveChildSession` 利用）
      - `packages/agent_runtime/lib/src/board/persona_consult_runner.dart`（`deriveChildSession(kind: DerivedSessionKind.personaConsult)` 利用）
      - `packages/agent_runtime/lib/src/board/board_card_session_binder.dart`（`deriveChildSession(kind: DerivedSessionKind.cardExecution)` 利用）
      - `packages/agent_runtime/lib/src/worker/isolate_worker_host.dart`
      - `packages/agent_runtime/lib/src/worker/supervised_task_runner.dart`
      - `packages/agent_runtime/lib/src/background_job_scheduler.dart`
      - `packages/agent_runtime/lib/src/retrospective_runner.dart`（`deriveChildSession(kind: DerivedSessionKind.retrospective)` 利用）
      - `packages/agent_runtime/lib/src/process_runner.dart`（**テスト直接 import パス互換維持**：`export 'runner/agent_loop_events.dart';` 必須、`LeadAgent.passGateMutatingBoardTools` を `SyscallCatalog` 導出へ接続）
      - `packages/agent_runtime/lib/agent_runtime.dart`
    - 新規作成（13 本 — `packages/agent_runtime/lib/src/` 配下）:
      - `session/session_snapshot_mapper.dart`
      - `session/chat_workspace_rebind_service.dart`
      - `bootstrap/bootstrap_driver_wiring.dart`
      - `worker/child_attempt_launcher.dart`
      - `worker/worker_signal_controller.dart`
      - `worker/worker_ipc_router.dart`
      - `worker/retry_budget_policy.dart`
      - `growth/growth_status_inspector.dart`
      - `growth/retro_job_recovery_service.dart`
      - `growth/retro_vcs_integrator.dart`
      - `runner/agent_loop_events.dart`
      - `runner/leading_pass_stream_gate.dart`
      - `runner/turn_usage_aggregator.dart`
    - 新規テスト（1 本）:
      - `packages/agent_runtime/test/runtime_execution_splits_test.dart`（`LeadingPassStreamGate`、`RetryBudgetPolicy`、`SessionSnapshotMapper` ラウンドトリップ単体テスト）
  - **編集禁止境界**:
    - **`packages/agent_runtime/lib/src/worker/child_isolate_bootstrap.dart` および `packages/agent_runtime/lib/src/sub_agent_worker.dart` は無変更維持（編集禁止）**。既存テストファイルのアサーション緩和、および `packages/agent_runtime/` 以外の全パッケージも編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - **`E3-2` 最重要制約**: `child_isolate_bootstrap.dart` と `sub_agent_worker.dart` は同パスを維持し、コメントを含め `JjDriver` / `jj_driver` 文字列を一切含めないこと。
    - **テスト直接参照パス互換**: `packages/agent_runtime/test/lead_agent_loop_test.dart` が直接 import する `package:agent_runtime/src/process_runner.dart` から全 `AgentLoopEvent` 派生型・`AgentTurnResult`・`ProcessRunner`・`LeadAgent`・`GreenTaskProcessRunner` が無変更で解決されること。
    - `E3-3`: 新設全ファイルを含め `stdout` 直接参照 0 件。
- **作る成果**:
  - 13 個の単一責務ランタイムモジュール、スリム化された 8 つのランタイム中核クラス、および単体テスト。
- **開始条件・依存**:
  - `WP-4A` 完了（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1918]` に従い `SessionSnapshotMapper` と `ChatWorkspaceRebindService` を分離し、`GroupChatOrchestrator` のメンション／ラウンドロビンターンを `_executeParticipantTurn` に統合する（`VISION_NOT_SUPPORTED` 時の未読画像インデックス保護を維持）。
  2. `[D-1919]` に従い Bootstrap、Worker & Supervisor（`JjWorkspaceOps.runDartPubGetOfflineSafe` 委譲含む）、Growth & Retro、`ProcessRunner`（`LeadingPassStreamGate` / `TurnUsageAggregator` / `agent_loop_events.dart` 再 export）を分解する。
  3. **Wave 4 節目検証**を実行する:
     - **`E1`**:
       - `mise run analyze`
       - `mise run web:check`
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-2`, `E3-3` pass）
       - `mise run test`（`lead_agent_loop_test.dart` を含む全 7 パッケージ自動テスト全件 pass）
     - **`E3`**: `SyscallCatalog` 一元参照、`deriveChildSession` 利用（35+ フィールド手動転記解消）、`src/process_runner.dart` 互換、`child_isolate_bootstrap.dart` / `sub_agent_worker.dart` の `JjDriver` 不在をコード照合する。
- **統合先・後続への引き渡し**:
  - Wave 4 完了として Wave 5 の 3 並列 WP（`WP-5A`, `WP-5B`, `WP-5C`）を一斉解放する。
- **未実施・未解決**:
  - なし。

---

### Wave 5：ACP Server / CLI / Workbench 層整理（3 並列：`WP-5A`, `WP-5B`, `WP-5C`）

> **Wave 5 排他並列保証（実コード裏取り済み）**:
> 1. `packages/agent_acp` と `packages/agent_workbench` は `E3-4` により相互依存が 0 件である。
> 2. `packages/agent_acp` 内部でも、`lib/src/cli/*.dart` は `lib/src/server/**` や `acp_server.dart` / `acp_event_mapper.dart` を 1 行も import しておらず（逆方向も 0 件）、公開バレル `lib/agent_acp.dart` は `WP-5A` のみが所有し `WP-5B` は `lib/src/cli/**` と CLI 新規テスト 1 本のみを編集する。
> よって **`WP-5A`・`WP-5B`・`WP-5C` の 3 WP は編集対象ファイルの重複が厳密に 0 件** であり、3 並列実行が可能である。

#### `WP-5A` — `agent_acp` Server 4 モジュール分離・役割別 Host IF・自己登録 `AcpRpcRouter`・3 大 RPC ハンドラ分割・`AcpSyscallDescriptor` カタログ化
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-5A` / `AcpServer` を 4 モジュール＋役割別 Host IF＋自己登録型 `AcpRpcRouter` へ整理し、Wave 1 の `AcpMethods` / `AcpNotifications` / `AcpMetaKeys` / `WireJsonParamsReader` / `WireConfigOptionsSnapshot` を統合、3 大 RPC ハンドラ（Session / Board / ContextGrowth）を機能分割し、`AcpEventMapper` を `kAcpSyscallCatalog` 駆動へ置き換える / `REQ-08`, `REQ-01`, `REQ-10`（`[D-1920]`, `[D-1921]`, `[D-1901]`, `[D-1902]`, `[D-1925]`）
- **必要な入力・参照版**:
  - Wave 4（`WP-4B`）完了版（Wave 1 `WP-1A` の `agent_wire` 共通部品および Wave 3/4 の `CardMutationValidator` / `SyscallCatalog` 含む）
  - `40_specification.md` §3.2, §3.3, §4
  - `42_spec_wave5_acp_cli_and_workbench.md` §1.1, §1.2 #1, §2（`[D-1920]`, `[D-1921]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_acp/` の Server / EventMapper 領域のみ）**:
    - 既存更新（11 本、必要時の `lib/agent_acp.dart` を含む）:
      - `packages/agent_acp/lib/agent_acp.dart`（既存 6 export 維持）
      - `packages/agent_acp/lib/src/acp_server.dart`
      - `packages/agent_acp/lib/src/acp_event_mapper.dart`
      - `packages/agent_acp/lib/src/acp_approval_handler.dart`（`AcpMethods` / `AcpMetaKeys` 定数置換）
      - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`WireJsonParamsReader` 委譲＋`export 'acp_host_interfaces.dart';`）
      - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`（Facade 化）
      - `packages/agent_acp/lib/src/server/board_rpc_handlers.dart`（Facade 化）
      - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`（Facade 化）
      - `packages/agent_acp/lib/src/server/vcs_stack_rpc_handlers.dart`（`implements AcpRpcModule` 自己登録）
      - `packages/agent_acp/lib/src/server/workspace_rpc_handlers.dart`（`implements AcpRpcModule` 自己登録）
      - `packages/agent_acp/lib/src/server/shared_board_rpc_handlers.dart`（`implements AcpRpcModule` 自己登録）
      - `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`（`implements AcpRpcModule` 自己登録）
    - 新規作成（17 本）:
      - `packages/agent_acp/lib/src/acp_syscall_catalog.dart`
      - `packages/agent_acp/lib/src/server/acp_runtime_container.dart`
      - `packages/agent_acp/lib/src/server/acp_workspace_scope_state.dart`
      - `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`
      - `packages/agent_acp/lib/src/server/acp_notification_broadcaster.dart`
      - `packages/agent_acp/lib/src/server/acp_host_interfaces.dart`
      - `packages/agent_acp/lib/src/server/acp_rpc_router.dart`
      - `packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/session_process_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/board_rpc_common.dart`（`CardMutationValidator` 連携）
      - `packages/agent_acp/lib/src/server/board_crud_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/board_workflow_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/board_decompose_squash_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/context_inspect_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/growth_skills_rpc_handlers.dart`
      - `packages/agent_acp/lib/src/server/persona_rpc_handlers.dart`
    - 新規テスト（1 本）:
      - `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`
  - **編集禁止境界**:
    - **`packages/agent_acp/lib/src/cli/**`（`WP-5B` 排他領域）および `packages/agent_acp/bin/*.dart` は一切編集禁止**。既存テストファイル、`test/support/acp_test_support.dart`、および他パッケージも編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - **`E3-3` 最重要制約**: `packages/agent_acp/lib/src/server/**` および `lib/src/acp_*.dart` 内で直接の `stdout` シンク参照は **0 件** とすること。
    - ACP Extensibility ルート純度（カスタム項目は必ず `AcpMetaKeys.*` で `_meta` 配下に格納）、未登録 RPC の `-32601` 応答、退避済みセッション着信時の自動再配線（`requireOrReloadSession`）、通知・ログへの画像 Base64 非露出（0 バイト）を維持すること。
- **作る成果**:
  - `AcpServer` 4 モジュール、4 分割 Host IF、`AcpRpcRouter`（55 分岐 `switch` 廃止）、Eager/Lazy 統合 `AcpSyscallObserverHook`、10 個の分割 RPC サブハンドラ、`kAcpSyscallCatalog`、および網羅単体テスト。
- **開始条件・依存**:
  - Wave 4（`WP-4B`）完了および Wave 4 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1920]` に従い `AcpRpcRouter`、4 分割 Host IF、`AcpServer` 内部 4 コンポーネント、Eager/Lazy `AcpSyscallObserverHook`、および `AcpRpcParams` の `WireJsonParamsReader`（`fieldFormatter` 対応）委譲を実装し、既存の `acp_rpc_params_test.dart` 全境界ケースが無変更で通過することを保証する。
  2. `[D-1921]` に従い Session / Board（`CardMutationValidator` 連携） / ContextGrowth ハンドラを機能別サブハンドラへ分割し、全 7 ドメインモジュールを `AcpMethods.*` 定数で `AcpRpcRouter` に自己登録させ、`AcpEventMapper` を `kAcpSyscallCatalog` 駆動へ置き換える。
  3. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_acp`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart packages/agent_acp/test/acp_server_test.dart packages/agent_acp/test/acp_rpc_params_test.dart packages/agent_acp/test/acp_workbench_rpc_test.dart packages/agent_acp/test/acp_renewal_rpc_test.dart packages/agent_acp/test/acp_kanban_improvement_rpc_test.dart packages/agent_acp/test/acp_board_mainline_integration_rpc_test.dart packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart packages/agent_acp/test/acp_model_catalog_integration_test.dart packages/agent_acp/test/acp_profiles_skills_and_actor_server_test.dart`（全件 pass）
     - **`E3`**: 55 分岐 `switch` と `_DeferredAcpObserverHook` の消滅、`AcpMethods` / `WireJsonParamsReader` 利用、`server/**` の `stdout` 0 件をコード照合する。
- **統合先・後続への引き渡し**:
  - `WP-5B`, `WP-5C` と合流して Wave 5 節目検証を通過後、最終統合 `WP-6` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-5B` — `agent_acp` CLI `CliSlashRegistry`・`CliArgsCursor`・`CliTurnExecutor` 導入とコマンド群機能別分割
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-5B` / `packages/agent_acp/lib/src/cli/` 配下に宣言的 `CliSlashRegistry`（`/help` および Bot モード／ターン中制約の一元導出）、`CliArgsCursor`、`CliTurnExecutor`、`CliAttachmentManager` を導入して肥大 CLI クラスを分割し、Wave 1 の `AcpMethods` / `WireConfigOptionsSnapshot` を適用する / `REQ-08`, `REQ-01`, `REQ-10`（`[D-1922]`, `[D-1901]`, `[D-1925]`）
- **必要な入力・参照版**:
  - Wave 4（`WP-4B`）完了版（Wave 1 `WP-1A` の `AcpMethods` / `WireConfigOptionsSnapshot` 含む）
  - `30_requirement.md` §1.2 #2（CLI テスト直接参照 7 パス）、§1.3 #3 & #5（`E3-3`, `E3-5`）
  - `42_spec_wave5_acp_cli_and_workbench.md` §1.1, §2（`[D-1922]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_acp/lib/src/cli/**` と CLI 新規テスト 1 本のみ）**:
    - 既存更新（5 本）:
      - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`（`E3-5` 必須ファイル維持）
      - `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`（`CliSlashCommandHandler` Facade 維持、`E3-5` 必須・テスト直接参照パス維持）
      - `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`（`CliKanbanAndBoardCommands` Facade 維持・テスト直接参照パス維持）
      - `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`（`WireConfigOptionsSnapshot` / `CliArgsCursor` 利用・テスト直接参照パス維持）
      - `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`（`WireConfigOptionsSnapshot` 利用・テスト直接参照パス維持）
    - 新規作成（10 本 — **すべて必ず `packages/agent_acp/lib/src/cli/` 配下に配置**）:
      - `packages/agent_acp/lib/src/cli/cli_args_cursor.dart`
      - `packages/agent_acp/lib/src/cli/cli_slash_registry.dart`
      - `packages/agent_acp/lib/src/cli/cli_attachment_manager.dart`
      - `packages/agent_acp/lib/src/cli/cli_turn_executor.dart`
      - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`
      - `packages/agent_acp/lib/src/cli/cli_kanban_read_commands.dart`
      - `packages/agent_acp/lib/src/cli/cli_kanban_mutation_commands.dart`
      - `packages/agent_acp/lib/src/cli/cli_shared_board_commands.dart`
      - `packages/agent_acp/lib/src/cli/cli_vcs_and_growth_commands.dart`
      - `packages/agent_acp/lib/src/cli/cli_session_control_commands.dart`
    - 新規テスト（1 本）:
      - `packages/agent_acp/test/cli_slash_registry_and_args_cursor_test.dart`
  - **編集禁止境界**:
    - **`packages/agent_acp/lib/agent_acp.dart`、`packages/agent_acp/lib/src/acp_*.dart`、`packages/agent_acp/lib/src/server/**`（`WP-5A` 排他領域）、および `packages/agent_acp/bin/*.dart` は一切編集禁止**。また `cli_permission_and_stdin.dart`、`cli_session_renderer.dart`、`context_inspect_formatter.dart` のパス削除・移動禁止。既存テストファイルも編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - **`E3-3` 配置制約**: 新設する CLI ファイルは 1 本残らず `packages/agent_acp/lib/src/cli/` 配下に置くこと。
    - **`E3-5` 最重要制約**: ① `lib/src/cli/` 直下に必須 4 ファイル（`acp_cli_runner.dart`, `cli_slash_commands.dart`, `cli_session_renderer.dart`, `cli_permission_and_stdin.dart`）が存在すること、② `lib/src/cli/**/*.dart` の全文（コメント・ヘルプ文言を含む）に `30_requirement.md` §1.3 #5 指定の禁止バックドアキーワード群を **説明コメントとしてであっても 1 文字も記述しないこと**。
    - テスト直接参照 7 パス（`[D-1925]` 表 (B) #11〜#17）、送信後 `TimeoutException` 時の自動再試行禁止（`TIMEOUT: UNKNOWN_OUTCOME`）、および `/board read` 以外での `contentMarkdown` 非露出を厳守すること。
- **作る成果**:
  - `CliSlashRegistry`, `CliArgsCursor` / `CliIoHelpers`, `CliAttachmentManager`, `CliTurnExecutor`, `ContextInspectSubcommand`、5 つの機能別コマンドクラス、および単体テスト。
- **開始条件・依存**:
  - Wave 4（`WP-4B`）完了および Wave 4 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1922]` に従い `cli_args_cursor.dart`、`cli_slash_registry.dart`、`cli_attachment_manager.dart`、`cli_turn_executor.dart`、`context_inspect_subcommand.dart` を実装する。
  2. カンバン／共有ボード 3 クラスと VCS／成長・セッション制御 2 クラスへコマンド実装を分割し、`CliKanbanAndBoardCommands`・`CliSlashCommandHandler`・`AcpCliRunner` を Facade 化する。`CliModeAndSessionState` 等を `WireConfigOptionsSnapshot` と `AcpMethods.*` へ接続する。
  3. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_acp`（エラー・警告 0 件）
       - `mise exec -- dart test packages/agent_acp/test/cli_slash_registry_and_args_cursor_test.dart packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart packages/agent_acp/test/cli_kanban_and_shared_board_test.dart packages/agent_acp/test/cli_kanban_mainline_commands_test.dart packages/agent_acp/test/cli_mode_and_routing_test.dart packages/agent_acp/test/cli_personas_history_workspace_test.dart packages/agent_acp/test/cli_state_and_server_resume_test.dart packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart packages/agent_acp/test/cli_image_attachment_test.dart packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart packages/agent_acp/test/acp_cli_and_purity_test.dart`（全件 pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-3`, `E3-5` pass）
     - **`E3`**: テスト直接参照 7 パス・必須 4 ファイル維持、`WireConfigOptionsSnapshot` 利用、禁止語 0 件をコード照合する。
- **統合先・後続への引き渡し**:
  - `WP-5A`, `WP-5C` と合流して Wave 5 節目検証を通過後、最終統合 `WP-6` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-5C` — `agent_workbench` `KanbanAcpBridge` `part` 廃止＋6 コンポーネント分解・`KanbanServer` 全 50 ルート `KanbanApiRouter` 化
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-5C` / `kanban_acp_bridge.dart` と `kanban_acp_bridge_renewal.dart` の `part` / `part of` 結合を廃止して `BridgeTransportState` コンポジションの 6 コンポーネント＋Facade へ分解し、`KanbanServer` の全 50 HTTP API ルートを宣言的 `KanbanApiRouter`・`WireJsonParamsReader`・`KanbanRpcErrorStatusMapper` へ整理する / `REQ-09`, `REQ-01`, `REQ-10`（`[D-1923]`, `[D-1924]`, `[D-1901]`, `[D-1902]`, `[D-1925]`）
- **必要な入力・参照版**:
  - Wave 4（`WP-4B`）完了版（Wave 1 `WP-1A` の `AcpMethods`, `AcpNotifications`, `WireConfigOptionsSnapshot`, `WireJsonParamsReader` を直接利用）
  - `30_requirement.md` §1.1 #3, §1.3 #4 & #5（`E3-4`, `E3-5`, Workbench UI/Security 制約）
  - `42_spec_wave5_acp_cli_and_workbench.md` §1.1, §1.2 #2, §3（`[D-1923]`, `[D-1924]`）
- **変更する範囲と維持する振る舞い**:
  - **排他編集対象ファイル（`packages/agent_workbench/` 配下のみ）**:
    - 既存更新（2 本）:
      - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（`part` 宣言除去、旧 renewal 24 メソッドを本体インスタンスメソッドとして統合し Facade 委譲）
      - `packages/agent_workbench/lib/src/kanban_server.dart`（**同パス維持・`HttpServer.bind(InternetAddress.loopbackIPv4, port)` 直接保持**）
    - 既存削除（1 本）:
      - `packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart`（`part of` 廃止により削除）
    - 新規作成（13 本 — **`kanban_ui_*` で始まるファイル名は絶対禁止**）:
      - `packages/agent_workbench/lib/src/bridge/bridge_transport_state.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_actor_session_pool.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_run_queue.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_permission_broker.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_notification_router.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_snapshot_builder.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_board_rpc_client.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_chat_workspace_rpc_client.dart`
      - `packages/agent_workbench/lib/src/bridge/bridge_persona_growth_rpc_client.dart`
      - `packages/agent_workbench/lib/src/server/kanban_api_router.dart`
      - `packages/agent_workbench/lib/src/server/kanban_board_routes.dart`
      - `packages/agent_workbench/lib/src/server/kanban_chat_workspace_routes.dart`
      - `packages/agent_workbench/lib/src/server/kanban_persona_growth_system_routes.dart`
    - 新規テスト（1 本）:
      - `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart`
  - **編集禁止境界**:
    - `packages/agent_workbench/pubspec.yaml`、`packages/agent_workbench/web/**`（全 10 ファイル）、`packages/agent_workbench/lib/src/kanban_ui_assets.dart`、`packages/agent_workbench/bin/acp_kanban_app.dart`、既存テスト 12 本、および `packages/agent_workbench/` 以外の全パッケージは編集禁止。
  - **守るべき純粋性・互換ハード制約**:
    - **`E3-4` 最重要制約**:
      1. `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp` への依存・import **0 件**（`package:agent_wire` と Dart 標準ライブラリのみ使用）。
      2. `packages/agent_workbench/lib/**` 内で `kanban_ui_` 始まりの `.dart` ファイルは **`kanban_ui_assets.dart` 1 本のみ**。
      3. `packages/agent_workbench/lib/src/kanban_server.dart` は同パスを維持し、`InternetAddress.loopbackIPv4` を直接保持し、コメントを含め `30_requirement.md` §1.3 #4 の禁止ワイルドカード IP 文字列を一切含めないこと。
    - **`E3-5` 最重要制約**: `packages/agent_workbench/lib/src/**/*.dart` 全文（コメント含む）に `30_requirement.md` §1.3 #5 の禁止バックドアキーワード群を一切記述しないこと。
    - `42_spec_wave5_acp_cli_and_workbench.md` §1.2 #2 の全 `/api/*` CSRF 事前検証ゲート、単一マスク境界、4 段階デーモン終了順序、および `-32601` 時の Mode A `stack_*` フォールバックを維持すること。
- **作る成果**:
  - `part` 廃止済み `KanbanAcpBridge` Facade＋`src/bridge/` 9 ファイル、全 50 ルート対応 `KanbanApiRouter`＋`KanbanRpcErrorStatusMapper`＋`src/server/` 4 ファイル、および単体テスト。
- **開始条件・依存**:
  - Wave 4（`WP-4B`）完了および Wave 4 節目検証合格（担当役: `fm-dev-develop`）。
- **実施手順と完了条件・確認方法**:
  1. `[D-1923]` に従い `BridgeTransportState`（`WireConfigOptionsSnapshot` 利用）と 6 コンポーネント（`AcpMethods` / `AcpNotifications` 利用）を `src/bridge/` に実装し、`kanban_acp_bridge_renewal.dart` を削除して `KanbanAcpBridge` を全公開メソッド維持 Facade とする。
  2. `[D-1924]` に従い `KanbanApiRouter`（`WireJsonParamsReader.formatException` 利用）、`KanbanRpcErrorStatusMapper`、および 3 ドメインルート登録モジュール（GET 10 + POST 40 = 全 50 ルート）を実装し、`kanban_server.dart` を整理する。
  3. 以下の確認を実行する:
     - **`E1`**:
       - `mise exec -- dart analyze packages/agent_workbench`（エラー・警告 0 件）
       - `mise run web:check`（`web/` 10 ファイルと `kanban_ui_assets.dart` の完全一致）
       - `mise exec -- dart test packages/agent_workbench/test`（既存 12 本＋新規 1 本全件 pass）
       - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"`（`E3-4`, `E3-5` pass）
     - **`E3`**: `part` / `part of` 0 件、`kanban_ui_*` ファイルが `kanban_ui_assets.dart` 1 本のみ、`kanban_server.dart` 内の `InternetAddress.loopbackIPv4` 保持と禁止語 0 件をコード照合する。
- **統合先・後続への引き渡し**:
  - **Wave 5 合流確認（担当: Lv.2 implement leader）**: `WP-5A`, `WP-5B`, `WP-5C` 全完了時点で排他境界逸脱 0 件を照合し、`mise run check` が全件 pass することを確認して最終統合 `WP-6` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

### 最終統合・AOT 再ビルド・純粋性検証・現行文書同期（直列ゲート：`WP-6`）

#### `WP-6` — 全 7 パッケージ統合検証・Windows AOT 3 `.exe` 再ビルド失効更新・クリーン `PATH` & NDJSON 純度検証・`docs/architect.md` As-Built 同期
- **WP-ID / 目的 / 対応REQ・設計ID**:
  - `WP-6` / Wave 1〜5 の全リファクタリング成果を統合した状態で、旧 AOT バイナリキャッシュを最新ソースから再コンパイルして失効更新し、クリーン `PATH` 下の単体 AOT 3 バイナリ起動・並列 Worker + `stdio` MCP 下の `stdout` 100% NDJSON 純度＆秘密マスク検証・全 12 公開バレル＆テスト直接 17 `lib/src/` パス互換照合、および `docs/architect.md` の As-Built 同期を完了する / `REQ-10`（および `REQ-01`〜`REQ-09` の最終統合確認、`[D-1925]`）
- **必要な入力・参照版**:
  - Wave 5 全 WP（`WP-5A`, `WP-5B`, `WP-5C`）統合完了版
  - `30_requirement.md` §1〜§3（受入条件および対象外境界）
  - `40_specification.md` §3.3 #5, §5.1
  - `42_spec_wave5_acp_cli_and_workbench.md` §4（`[D-1925]` (A)〜(D), ③, ⑤）
  - `docs/architect.md`、`mise.toml`
- **変更する範囲と維持する振る舞い**:
  - **編集・再生成対象ファイル**:
    - 現行ドキュメント更新（1 本）: `docs/architect.md`（§1「各パッケージの責務」を確認済み As-Built 内部構造へ簡潔に同期。計画経緯・Wave 履歴は記載しない）
    - AOT ビルド成果物再生成（3 本 — `mise run build` 出力）:
      - `build/agent_os_daemon.exe`
      - `build/acp_cli_client.exe`
      - `build/acp_kanban_app.exe`
  - **編集禁止境界**:
    - 既存 151 テストファイルのアサーション緩和・削除は厳禁。`packages/agent_workbench/web/**` 無変更維持。`90_status.md` および `docs/plan_index.md` は専門役から直接編集禁止（leader へ報告返却）。
- **作る成果**:
  - 最新リファクタリング後ソースから生成された Windows AOT 3 `.exe`、全自動テスト・純粋性・単体 AOT 稼働合格の実行証跡（`E1`）、互換マトリクス差分照合結果（`E3`）、および As-Built 同期済み `docs/architect.md`。
- **開始条件・依存**:
  - `WP-5A`, `WP-5B`, `WP-5C` の全完了（担当役: `docs/architect.md` 同期とビルド統合は `fm-dev-release` または `fm-dev-develop`、独立テスト検証は `fm-dev-tester`、最終受け入れ判定は作成者・leader から独立した `fm-dev-acceptance`）。
- **実施手順と完了条件・確認方法（旧 AOT `.exe` 失効更新順序の厳守）**:
  > **重要（旧 AOT バイナリ Stale 失効対策 / `[D-1925]` ③）**: `AcpCliRunner.resolveDaemonLaunch`・`KanbanCliRunner.resolveDaemonLaunch` および `stage3_architecture_and_purity_test.dart` の後半グループ（`Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324]`）は `build/*.exe` が存在するとそちらを優先起動する。古い `build/*.exe` を走らせて誤判定することを防ぐため、**必ず以下の Step 1 → Step 2 → Step 3 → Step 4 の厳密な順序**で実行する。

  1. **Step 1（`docs/architect.md` As-Built 同期と全ワークスペース静的解析・Web 同期・全テスト確認 / `E1`）**:
     - `[D-1925]` (D) に従い `docs/architect.md` §1 のパッケージ主要コンポーネント記述を実装後の構成へ更新する。
     - `mise run check`（`analyze` + `web:check` + 全 7 パッケージ `test`）を実行し、エラー・警告 0 件かつ全テスト pass を確認する。
  2. **Step 2（Windows 単体 AOT 3 `.exe` の最新ソースからの強制再ビルド / `E1`）**:
     - `mise run build`（`build:daemon`, `build:cli`, `build:kanban`）を実行し、`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の 3 バイナリすべてがエラーなく最新タイムスタンプで再生成されることを確認する。
  3. **Step 3（再生成 AOT 3 `.exe` を用いた全純粋性 `E3-1`〜`E3-5` ＆ クリーン `PATH` 単体起動・NDJSON 純度検証 + CLI/Workbench E2E 再確認 / `E1`）**:
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` 全件、および `dart`/`mise` 除外クリーン `PATH` での `--help`・`initialize` 往復・`KANBAN_READY`・並列 `WorkspaceWorker` + `stdio` MCP 下の `stdout` 100% NDJSON 純度＆秘密非漏洩テスト全件 pass）
     - 新しい `build/agent_os_daemon.exe` が配置された状態で `mise exec -- dart test packages/agent_acp/test packages/agent_workbench/test` を再実行し、AOT 優先解決経路でも CLI / Workbench 全テストが pass することを確認する。
  4. **Step 4（横断互換マトリクスと非緩和の差分照合 / `E3`）**:
     - `[D-1925]` 表 (A) の公開 12 バレルすべてで既存公開シンボルの欠落がないこと、パッケージ間 `lib/src/` 参照が 0 件であることを照合する。
     - `[D-1925]` 表 (B) のテスト直接参照 17 `lib/src/` パス（11 テストファイル・25 import 文）がすべて維持され、既存 151 テストファイルに不当なアサーション削除・条件緩和がないことを `git diff` で照合する。
  5. **検証対象外の明示（`30_requirement.md` §3.2 準拠）**:
     - 外部ライブ LLM API／実機ローカル LLM 推論通信（`E2`）、実ブラウザ画面操作（`E2`）、性能ベンチマーク（`E4`）は合意済みの「対象外」とし、`EX` 代替承認扱いにしない。
- **統合先・後続への引き渡し**:
  - 独立した `fm-dev-acceptance` へ `REQ-01`〜`REQ-10` の全証跡（`E1` 実行結果および `E3` 実装・差分照合箇所）を引き渡し、独立受け入れ判定を実施する。
- **未実施・未解決**:
  - なし。

---

## 5. 並列 WP 間の排他ファイル所有権検証サマリ（衝突 0 件確認表）

| 並列グループ | WP | 排他所有ディレクトリ・ファイル集合 | 同グループ他 WP との共通ファイル数 |
| :--- | :--- | :--- | :-: |
| **Wave 1（3 並列）** | `WP-1A` | `packages/agent_wire/lib/agent_wire.dart`, `packages/agent_wire/lib/src/{acp_protocol_constants,wire_config_options,wire_json_params_reader}.dart`, `packages/agent_wire/test/{acp_protocol_constants_test,wire_config_options_test,wire_json_params_reader_test}.dart` | **0 件** |
| **Wave 1（3 並列）** | `WP-1B` | `packages/agent_kernel/lib/src/**`, `packages/agent_kernel/test/{context_page_directory_formatter_test,vfs_path_normalizer_test,vfs_subpath_acl_test,syscall_policy_pipeline_test}.dart` | **0 件** |
| **Wave 1（3 並列）** | `WP-1C` | `packages/agent_domain/lib/src/board_card.dart`, `packages/agent_domain/lib/src/board/**`, `packages/agent_domain/test/board_card_split_and_state_machine_pipeline_test.dart` | **0 件** |
| **Wave 2（2 並列）** | `WP-2A` | `packages/agent_drivers/lib/llm_drivers.dart`, `packages/agent_drivers/lib/src/llm/**`, `packages/agent_drivers/test/{model_family_catalog_test,llm_provider_strategy_test,llm_wire_json_codec_test,gateway_open_ai_compat_driver_test,llm_executor_and_driver_splits_test}.dart` | **0 件** |
| **Wave 2（2 並列）** | `WP-2B` | `packages/agent_drivers/lib/{agent_drivers,fs_jj_drivers,skill_drivers}.dart`, `packages/agent_drivers/lib/src/{jj,exec,memory,skills,session,board}/**`, `packages/agent_drivers/test/{jj_cli_runner_helpers_test,exec_and_mem_pagein_splits_test,board_card_schema_sync_test}.dart` | **0 件** |
| **Wave 5（3 並列）** | `WP-5A` | `packages/agent_acp/lib/agent_acp.dart`, `packages/agent_acp/lib/src/{acp_server,acp_event_mapper,acp_approval_handler,acp_syscall_catalog}.dart`, `packages/agent_acp/lib/src/server/**`, `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` | **0 件** |
| **Wave 5（3 並列）** | `WP-5B` | `packages/agent_acp/lib/src/cli/**`, `packages/agent_acp/test/cli_slash_registry_and_args_cursor_test.dart` | **0 件** |
| **Wave 5（3 並列）** | `WP-5C` | `packages/agent_workbench/lib/src/{kanban_acp_bridge.dart,kanban_acp_bridge_renewal.dart,kanban_server.dart,bridge/**,server/**}`, `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart` | **0 件** |

---

## 6. 現在の着手可否整理（`implement` 工程開始時の初期ディスパッチ状態）

計画レビュー（`PT-04`）および利用者承認を経て `implement` 工程へ移行した時点で、直ちに開始できる作業と条件待ち作業は以下のとおり一意に定まる。

1. **今すぐ並列開始できる作業（初期解放 3 件）**:
   - **`WP-1A`**（`packages/agent_wire` / `REQ-01`）
   - **`WP-1B`**（`packages/agent_kernel` / `REQ-02`）
   - **`WP-1C`**（`packages/agent_domain` / `REQ-03`）
2. **開始できない作業と解放条件（10 件）**:
   - **`WP-2A`, `WP-2B`（2 並列）**: `WP-1A`, `WP-1B`, `WP-1C` 全完了＋Wave 1 節目検証合格後に解放。
   - **`WP-3A`（直列）**: `WP-2A`, `WP-2B` 全完了＋Wave 2 節目検証合格後に解放。
   - **`WP-3B`（直列）**: `WP-3A` 完了確認後に解放。
   - **`WP-4A`（直列）**: `WP-3B` 完了＋Wave 3 節目検証合格後に解放。
   - **`WP-4B`（直列）**: `WP-4A` 完了確認後に解放。
   - **`WP-5A`, `WP-5B`, `WP-5C`（3 並列）**: `WP-4B` 完了＋Wave 4 節目検証合格後に解放。
   - **`WP-6`（直列最終ゲート）**: `WP-5A`, `WP-5B`, `WP-5C` 全完了＋Wave 5 合流 `mise run check` 合格後に解放。
