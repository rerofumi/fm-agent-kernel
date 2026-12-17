# 60_review_packet — 利用者向け計画レビュー案内（`plan_20261217_ring1_kanban_service` / 初回計画版 `r1`）

## 1. 結論と現在のステータス（単体要約）

- **計画ステータス**: **`ready`**（初回計画版 `r1` 確定・独立計画準備完了レビュー `PT-04` および独立差分再確認 `PT-04b` 完了、残存 `Critical` **0 件** / 残存 `Must-fix` **0 件** / 残存 `Suggest` **0 件** / 未確認事項 **0 件**）
- **対象ソース基準版**: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`（`"kanban skill audit update"`、既存テスト `175` ファイル、`packages/**`・`misc/**` 未変更）
- **誰のどんな操作・結果が変わるか**:
  1. **既存のカンバン・Web ワークベンチ・CLI・`ao-dev-kanban` 利用者（既定起動時は 100% 互換）**:
     - `.exe` の分割は行わず、既存の 3 バイナリ構成（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）を維持します。
     - 無効化フラグなしの既定起動では Composition Root（`agent_acp`）が Ring 1 `KanbanSystemService`（新規独立パッケージ `packages/agent_kanban`）を自動マウントし、6 カラムカンバン・職務分掌・自動レビュー・本流自動マージ・`PlanStatusMainlineFinalizer`・承認付き `board_plan_squash`・`StackedTaskManager`（`/stack`, `sys_task_stack`）・永続 `card.md`（43 項目＋`artifacts/`）/ `.json` が従来と 100% 同一のワイヤ契約で動作します。
     - 内部の権限モデルでは、グループチャット（`chat:group`）での `/workspace` `CapRight.vcsTx` 間借りが撤廃され、Ring 0 の `'svc:kanban'` / `'svc:shared_board'` `resourceScope` Capability による最小権限制御へ正常化されます。
  2. **純粋マイクロカーネル・コーディングエージェント利用者（`--no-kanban` による完全着脱）**:
     - `agent_os_daemon.exe --no-kanban`（または `acp_cli_client.exe --no-kanban`、`AcpServerConfig(enableKanban: false)`）で起動すると、Ring 1 カンバンサービスを一切マウントしない純粋なシングル／マルチプロセス／マルチペルソナ ACP コーディングエージェントとして稼働します。
     - 非マウント時は Segment 0 のツールスキーマ（および `context inspect --no-kanban`）やシステムプロンプトからカンバン・積層タスク系 6 syscall が完全消滅し、`board_*` / `stack_*` RPC は `-32601 Method not found`、`taskId` 指定は `-32602 (EINVAL: TASK_SERVICE_NOT_MOUNTED)` で Fail-Closed 拒否されます。
  3. **基盤開発者・アーキテクチャ保守者（コア 5 パッケージの純粋性回復）**:
     - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）および Pure-Wire UI パッケージ（`agent_workbench`）から `packages/agent_kanban` への依存とカンバン固有概念が完全ゼロとなり、新設の自動検査 **`E3-6`** とコア各パッケージ単体 `dart test` で恒久的に強制されます。

---

## 2. 今回の範囲・対象外・主要な制約

- **今回の範囲（In-Scope）**:
  - 8 パッケージ単方向 DAG（`agent_wire -> agent_kernel -> agent_domain -> agent_drivers -> agent_runtime -> agent_kanban -> agent_acp`、および `agent_workbench -> agent_wire`）への再編。
  - コア層 4 大純粋 OS プリミティブ（① Ring 0 `'svc:*'` 非アンビエント `resourceScope` Capability 照合、② Ring 1 `SystemService` 動的マウント＆`--no-kanban` 着脱境界、③ 汎用 `SessionLifecyclePolicy`・`PersonaUsageGuard`・VFS ACL 寄与・遅延学習公開 API、④ `JjDriver` の純粋 VCS 機構化と Zone 再入検知＆`jj op restore` 付き `JjTransactionSession` / `runAtomicOps`）の実装。
  - 全 50 旧カンバン関連ファイルの `packages/agent_kanban` への移設・再配線、`agent_workbench` の Pure-Wire 定数分離と 1:1 同期契約テスト、全 175 既存テストの境界整合＋新規 5 テストスイート追加、Windows AOT 3 `.exe` クリーン `PATH` 検証、現行文書 4 本（`docs/{architect,ref_kernel,ref_cli,ref_app}.md`）の As-Built 同期。
- **対象外（Out-of-Scope）**:
  - 別 `.exe` OS プロセスへのバイナリ分割（案 B）、カンバン UX・6 カラム進行ルールの新規仕様追加、稼働中デーモンでのホットプラグ／ホットアンマウント、`SharedBoard` や `RetrospectiveRunner` のさらなる別パッケージ分割、非機能数値目標の新設、外部商用 LLM 実課金通信テスト。
- **厳守する主要ハード制約**:
  - 各 Wave / WP 完了境界で Workspace 全体の `dart analyze` エラー・警告 **0 件** を維持する 4-Wave（全 10 WP：`WP-1A`〜`WP-4B`）段階移行。
  - 単方向ロック階層 `Level 1 (LedgerStateStore._cardMutex) -> Level 2 (JjDriver._mutex)`、および LLM 推論／`ApprovalGate` 承認待機中のロック完全非保持。
  - 既存 `E3-1`〜`E3-5` 純粋性検査（`vfs_namespace.dart` 単一 `dart:io`、単一 `JjDriver._mutex`、非 CLI `stdout` ゼロ、`agent_workbench` Pure-Wire＆外部 URL ゼロ＆`127.0.0.1` 限定、バックドアフラグゼロ）＋新設 `E3-6`（コア 5 パッケージのカンバン依存・識別子ゼロ）。

---

## 3. 利用者の判断事項と未確認事項

- **新たな利用者判断事項**: **なし（新たな判断は不要です）**
  - 合意済みの案 A（Framekernel 型インプロセス Ring 1 サービス分離・単一 `agent_os_daemon.exe` 維持）および `Full` 区分での計画指示に基づき、全要求（`REQ-01`〜`REQ-10`）・全設計項目（`[D-2001]`〜`[D-2020]`）・全作業パッケージ（`WP-1A`〜`WP-4B`）が実コード 100% 突合で確定しています。
  - **次工程への進め方（推奨案内）**:
    - **推奨**: 本計画版 `r1` で `fm-dev-implement`（または `fm-dev-process`）を開始し、Wave 1.1（排他ファイル所有権を持つ `WP-1A` と `WP-1B` の並列着手）から段階実装を進める。
    - **代案**: `--no-kanban` の既定値や CLI フラグ名称等を変更したい場合は、実装開始前にご指示いただければ該当箇所のみ即時調整可能です。
- **未確認事項と影響**: **0 件**（新規外部依存は 0 件であり、既存の検証済み `docs/cheatsheet/` 4 件と基準版実コード照合で全技術前提が確定しているため、先行調査 WP は不要です）。

---

## 4. 今回固有のレビュー結果・確認点（`PT-04` → `PT-04b`）

独立計画レビュー（`PT-04`）で検出された全 6 所見（`Must-fix` 4 件 `RV-001`〜`RV-004` および任意改善 `Suggest` 2 件 `RV-005`〜`RV-006`）を設計書・WP 分解書へ反映し、独立差分再確認（`PT-04b`）で全件解消を確認済みです：

1. **`RV-001`（Mode B `--no-kanban` 時の VFS 保護維持）**: コア自己成長機能の昇格提案 JSON（`/workspace/board/proposals/*.json`）および既存 `card.md` を `--no-kanban` 時も保護（`TA-P4-06`）するため、コア `VfsAclPolicyBuilder` に `'/workspace/board'` Read-Only 保護を維持し、`KanbanSystemService` マウント時のみ `'/workspace/board/cards/*/artifacts'` 書込例外を開放する仕様に統一しました。
2. **`RV-002`（Genesis Bootstrap → Task 遷移時のサービス権限昇格）**: 未初期化 Bot Home の `bootstrap -> task` 自動遷移（`reloadContext`）時に `'svc:shared_board'` と `'svc:kanban'` が `pcb.cspace` へ冪等昇格付与され、明示減衰セッション（相談・内省・分解）には昇格しない規則を確定しました。
3. **`RV-003`（`KernelBootstrapConfig` 初期化順序・`deriveChildSession`・単体適用ヘルパ）**: `KernelBootstrap._` 生成直後の `runtimeSyscallBuilders` 登録、`autonomousTaskExecution`（自動レビュー `'card:<id>:review'` 含む）/ `rehydratedActor` での継承と `personaConsult` / `retrospective` での隔離、および単体テスト向け冪等ヘルパ `KanbanSystemService.applyContributionToConfig` を確定しました。
4. **`RV-004`〜`RV-006`（全 175 テスト完全網羅・過渡ゲート整合・`E3-6` 強化）**: 全 175 テストを漏れなく分類（移設 `18`＋分割／適合更新 `37`＋無変更 `120` ＝ `175`、新規テスト追加後 `189` 本）、`WP-1C` 過渡 `coreEntries` 並設で未編集テスト全件合格を保証、`--no-open-browser` フラグ名一致、および `E3-6` への大文字小文字無視 `kanban` 検査追加（正当コアコード誤検知 0 件確認済み）を反映しました。
5. **最終統合 `WP-4A` の旧 AOT `.exe` 優先解決回避**: `build/agent_os_daemon.exe` が残存していると子デーモン解決で優先参照されるため、`WP-4A` では必ず **`mise run build`（3 `.exe` 先行再生成）→ `stage3_architecture_and_purity_test.dart` → E2E → `mise run check`** の順序で検証します。

---

## 5. 計画正本ドキュメントへのリンク一覧

- 進捗管理正本: [90_status.md](./90_status.md)
- 環境宣言: [env_manifest.md](./env_manifest.md)
- 要望・背景・課題と解決仮説: [10_claim.md](./10_claim.md)
- 利用場面・機能境界・範囲／対象外: [20_app_requirement.md](./20_app_requirement.md)
- 要求定義・受入条件・検証範囲（`REQ-01`〜`REQ-10`）: [30_requirement.md](./30_requirement.md)
- 全体統合仕様書（`[D-2001]`〜`[D-2020]` マスターマップ）: [40_specification.md](./40_specification.md)
- 分割詳細設計書:
  - コア層 4 大 OS プリミティブ・Ring 1 `SystemService` 契約・純粋 `JjDriver`（`[D-2001]`〜`[D-2011]`）: [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md)
  - `packages/agent_kanban`・クライアント統合・`E3-6`・175 テスト再配置・AOT ビルド（`[D-2012]`〜`[D-2020]`）: [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md)
- ワークパッケージ分解・排他ファイル所有権・段階移行手順（`WP-1A`〜`WP-4B`）: [41_work_packages.md](./41_work_packages.md)
- 独立計画レビュー所見・差分再確認記録（`PT-04` / `PT-04b`）: [50_review_notes.md](./50_review_notes.md)
