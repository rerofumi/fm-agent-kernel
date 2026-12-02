# 60_review_packet — 利用者向け計画レビュー資料（`plan_20261202_refactoring` / 計画版 `r1`）

- **プランディレクトリ**: `docs/plan_20261202_refactoring/`
- **プロセス区分 / 状態**: `Full` / `state: planned`（計画工程結果: **`ready`**、初回計画版 `r1`）
- **基準ソース版**: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 `plan_20261202_phase1_bugfix_and_common_foundation` 完了コミット `a7366d1` 反映済み）
- **進捗正本**: [90_status.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/90_status.md)
- **環境宣言**: [env_manifest.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/env_manifest.md)

---

## 1. 何が変わるか（誰のどんな操作・結果が変わるか）

[refactoring_audit.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/refactoring_audit.md) のうち完了済みの Phase 1 を除く **Phase 2・Phase 3・Phase 4 の全残課題** を、既存の外部仕様（ACP v1 `stdio` プロトコル、`_fm_agent_os/*` 拡張 RPC、全 45 種 Syscall、Mode A/B/C 永続ファイル互換、3 本の AOT `.exe` 成果物）を 100% 維持したまま段階的に完遂します。

| フェーズ | 主な変更内容と利用者・開発者にとっての結果 | 対応 REQ / WP |
| --- | --- | --- |
| **Phase 2**<br>コアロジック統合・仕様乖離解消・God クラス分割 | 1. **残存する仕様乖離バグ 2 件（#4, #7）の解消**: `LlmRuntimeFactory` と `SessionContextCompiler` の共有により、`RetrospectiveRunner` の `openai-compat` `baseUrl`／`keepAlive` 欠落と `context inspect` の Stage 1 `CapRight.memManage`／Mode A 構造化停止スキーマ不一致を解消。また `OllamaMetadataClient` により `[D-204]` と `[D-1005]` を両立したまま `/api/show` 重複通信を解消し、`OllamaDriver` の接続失敗理由を `PROVIDER_UNREACHABLE` に統一。<br>2. **God クラス分割・生 `jj` 一掃・レガシー完全撤去**: `acp_server`（4,378 行）・`jj_driver`（4,074 行）・`board_coordinator`（3,494 行）・`isolate_worker_host`（2,509 行）等の巨大クラスを責務単位へ分割し、本番 9 ファイルの生 `Process.run('jj', ...)` を非再入デッドロック防止規則のもと `JjCliRunner` / `JjDriver` に集約。型安全リーダ 3 種導入と Stage 1〜3 レガシー 3 種の完全削除・テスト移行を実施。 | `REQ-01`〜`REQ-05`<br>`WP-1`〜`WP-6` |
| **Phase 3**<br>7 パッケージ境界再編・Ring 0 純粋化・単一 DAG 台帳統合 | 1. **コンパイラ強制の 7 パッケージ構成**: `agent_wire`（単一 `JsonRpcPeer`・単一 `SecretRedactor`・`SharedDaemonLauncher` 等）、`agent_domain`（8 ドメイン要素約 4,000 行を Ring 0 から完全分離）、`agent_workbench`（`bin/acp_kanban_app.dart` 完全移設・エンジン依存ゼロを Pub 依存解決で静的強制）を創設。<br>2. **Ring 0 I/O シンク分離と単一ワークスペース DAG 台帳（SSOT）**: `AuditLogSink` / `PayloadSpillBackend` により Ring 0 のホストファイル書込 I/O を分離（`vfs_namespace.dart` の読取専用シンボリックリンク実体解決 `[D-008]` のみ維持）。`BoardCard` を完全イミュータブル化し、`BoardCoordinator` と `StackedTaskManager` の二重 DAG 台帳・双方向コールバックを単一 `WorkspaceTaskLedger`（`Level 1 -> Level 2` 順方向ロック厳守）へ統合。 | `REQ-06`〜`REQ-08`<br>`WP-7`〜`WP-10` |
| **Phase 4**<br>CLI・Web UI・テスト基盤近代化＆全体 AOT 検証 | 1. **CLI 4 分割と Kanban Web UI アセット生成化**: `acp_cli_runner.dart` を 4 ファイルへ分割。Web UI を `packages/agent_workbench/web/` の実 `.html`/`.css`/`.js` と外部依存ゼロの決定論的生成ツール `tool/embed_web_assets.dart`（LF 正規化・`--check` 検証）へ分離し、WS `board_event` 等での不要な重複 REST/RPC 再取得を解消。<br>2. **共通テストハーネス整備と全体・AOT 3 バイナリ検証**: 各パッケージに `test/support/` と Windows リトライ付き `safeDeleteDir` を整備して一時ディレクトリ生 `deleteSync(recursive: true)` を一掃し、全 7 パッケージ解析・テスト・純度検査 `E3-1`〜`E3-5`・Windows AOT 3 `.exe` 再ビルド＆クリーン `PATH` 単体起動テストを完了。 | `REQ-09`〜`REQ-10`<br>`WP-11`〜`WP-13` |

### 対象外・主要な制約
- **対象外**: 新規製品機能・新 Syscall・新 LLM プロバイダの追加、新規サードパーティ外部パッケージの導入、永続ファイル形式の破壊的変更、`VfsNamespace` シンボリックリンク実体検査（`[D-008]`）の廃止、`agent_drivers` の細分化パッケージ分割、旧 `packages/agent_acp/bin/acp_kanban_app.dart` 互換シム残置、および実 LLM ライブ通信・実ブラウザ操作（`E2`）・新規性能ベンチマーク目標設定。
- **主要な制約**: 監査レポートの行数目標（500〜600 行等）は分割設計の参考指標とし、受け入れ合否は `30_requirement.md` の構造・機能・コンパイラ境界・自動テスト合格条件（`E1 + E3`）で判定します。

---

## 2. 利用者の判断事項（現在の結論）

**新たな判断事項はありません（未決の判断待ち項目：0 件）。**

計画作成中に抽出した 4 件の判断事項（`B-01`〜`B-04`）はすべて 2026-12-02 の回答により以下の通り確定し、要求・設計・WP 全文書へ反映済みです（見送った代案と影響の詳細は [30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md) §4.2 および [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §6 を参照）。

1. **`B-01`（Ring 0 ドメイン分離 / `REQ-08`）**: `packages/agent_domain` を新設して全 8 ドメイン要素を Ring 0 から完全分離する **7 パッケージ構成** を採用。
2. **`B-02`（Kanban CLI 起動パス / `REQ-07`）**: `packages/agent_workbench/bin/acp_kanban_app.dart` へ完全移設（`build/acp_kanban_app.exe` 維持、`agent_acp` 側の互換シム・逆方向依存は作らない）。
3. **`B-03`（レガシー API・死分岐 / `REQ-05`）**: 同期版 `ContextPager.prepareFrameForModel`・単一実装サブ IF 3 組・未実装 `sys_proc_control` 分岐を完全削除・単一 IF へ統合し、参照テスト 12 本を正規 API へ更新。
4. **`B-04`（必須検証上限 / 全体）**: 全 7 パッケージ `dart pub get` / `dart analyze` / `dart test` ＋ 純度テスト `E3-1`〜`E3-5` ＋ `mise run build`（Windows AOT 3 `.exe`）＆クリーン `PATH` 単体起動・NDJSON 純度テスト（`E1 + E3`）を必須上限とし、実 LLM ライブ通信・実ブラウザ `E2` は対象外。

---

## 3. 独立計画レビュー結果と未確認事項・残リスク

- **独立レビュー結論（`PT-04` 初回 → `PT-06` 差分再レビュー完了）**:
  - 初回レビューで検出された `Must-fix` 4 件（`RV-001`: Ring 0 `vfs_namespace.dart` 読取専用 `dart:io` 例外統一、`RV-002`: `ExecutionPriority` の Ring 0 残留明記、`RV-003`: `WorkspaceTaskLedger` ⇄ `JjDriver` の順方向ロック `Level 1 -> Level 2` カスケード配線・`WP-10` 範囲・`onTaskRemoved` 識別子整合、`RV-004`: `five_tier_skills_and_snapshot_test.dart` 追加・実在ファイル名整合）は `PT-05a`・`PT-05b` で全件修正され、独立差分再レビュー（`PT-06`）にて **残存 `Critical: 0 件` / `Must-fix: 0 件` / 新規指摘 `0 件`** が確認されました。
  - `Suggest` 4 件（`RV-005`〜`RV-008`：`KernelBootstrapConfig.copyWith` の nullable クリア対応等）は通常モードに従い必須ゲートへ昇格させず、実装時の参考知見として [50_review_notes.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/50_review_notes.md) §4 に記録保持しています。
- **未確認事項と影響**:
  - 計画段階の技術的未確認事項（A / B）は **0 件** です（調査 WP なし、直ちに実装 WP から開始可能）。

---

## 4. 今回固有の確認点と次工程（`fm-dev-implement`）の進め方

1. **段階ゲートと並列境界の厳守**:
   - **Phase 2**: `WP-1`（先行基盤）→（`WP-2` ∥ `WP-3`：ファイル完全非重複のため並列可）→ `WP-4` → `WP-5` → `WP-6`（Phase 2 完了ゲート）。
   - **Phase 3**: ルート `pubspec.yaml` とパッケージ間 import を段階更新するため、`WP-7`（`agent_wire`）→ `WP-8`（`agent_workbench`）→ `WP-9`（`agent_domain` + Ring 0 I/O シンク + `BoardCard` 不変化）→ `WP-10`（単一 `WorkspaceTaskLedger`）を厳密直列で実行。
   - **Phase 4**: `WP-11`（CLI 4 分割 + Web UI 実アセット＆生成ツール＆WS 差分更新）→ `WP-12`（`test/support/` + `safeDeleteDir` 全置換 + `README.md` / 純度テスト最終化）→ `WP-13`（`fm-dev-tester` による独立総合検証；**必ず `mise run build` で 3 `.exe` を最新ビルドしてから `stage3_architecture_and_purity_test.dart` と全 7 パッケージ `dart test` を実行**）。
2. **ロック階層不変条件**:
   - 全 WP を通じて `Level 1 (WorkspaceTaskLedger._cardMutex) -> Level 2 (JjDriver._mutex) -> Level 3 (ロック非所有 JjCliRunner)` の単方向階層を守り、非再入 `AsyncMutex` の自己再取得および逆順ロック取得を行わないこと。

---

## 5. 正本文書への案内リンク一覧

- 監査インプット: [refactoring_audit.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/refactoring_audit.md)
- 要望・背景・課題整理: [10_claim.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/10_claim.md)
- 利用場面・対象範囲・対象外: [20_app_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/20_app_requirement.md)
- 要求・受入条件・検証上限正本（`REQ-01`〜`REQ-10`）: [30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md)
- 全体設計・7 パッケージ構成・優先順位・ロック階層正本: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md)
- Phase 2 詳細仕様（`D-1301`〜`D-1315`）: [42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md)
- Phase 3 詳細仕様（`D-1316`〜`D-1323`）: [42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md)
- Phase 4 詳細仕様（`D-1324`〜`D-1328`）: [42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md)
- ワークパッケージ分解・排他所有権・実行手順（`WP-1`〜`WP-13`）: [41_work_packages.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/41_work_packages.md)
- 独立計画レビュー＆差分再レビュー記録: [50_review_notes.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/50_review_notes.md)
- 環境宣言: [env_manifest.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/env_manifest.md)
- 進捗管理正本: [90_status.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/90_status.md)
