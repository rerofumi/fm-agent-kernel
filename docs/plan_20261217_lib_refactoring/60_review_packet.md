# 60_review_packet — 利用者向け計画レビュー案内（`plan_20261217_lib_refactoring` / 初回計画版 `r1`）

## 1. 結論と現在のステータス（単体要約）

- **計画ステータス**: **`ready`**（初回計画版 `r1` 確定・独立計画レビュー `PT-04` および独立差分再確認 `PT-04b` 完了、未解消 `Critical` **0 件** / 未解消 `Must-fix` **0 件** / 未確認事項 **0 件**）
- **対象ソース基準版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`（既存自動テスト `151` ファイル、`packages/**` 未変更）
- **誰のどんな操作・結果が変わるか**:
  - **エンドユーザー／外部 ACP クライアント／永続データの挙動は一切変わりません**（`agent_os_daemon.exe`、`acp_cli_client.exe`、`acp_kanban_app.exe` の CLI 引数、ACP v1・全 `_fm_agent_os/*` RPC、全システムコール JSON スキーマ／エラーコード、Kanban Web UI、`.agent_os/**` や `card.md` 等の永続データ読み書きは 100% 後方互換を維持します）。
  - **保守開発者および AI エージェントワーカーのコード読解・機能追加体験が大幅に改善されます**：
    1. **GodClass の解体**: 最大の `WorkspaceTaskLedger`（7,160 行）を筆頭に、`KanbanAcpBridge`（`part` 合算 3,336 行）、`board_card.dart`（2,296 行・11 型）、`persona_board_syscalls.dart`（2,206 行）等の 1,000 行超クラス群を 300〜600 行目安の単一責務モジュールへ分解し、既存クラスは公開シグネチャ不変の薄い Facade または `export` バレルとして維持します。
    2. **デザインパターンによる重複集約**: `LedgerTransaction`（Unit of Work：永続化先行・ロック解放後イベント配信の 30+ 箇所一本化）、`CardMutationValidator`（SoD・モデルポリシー・3 色 DFS 循環検査共通化）、`Quota` 3 次元記述子、`GatewayOpenAiCompatDriver` & `LlmWireJsonCodec`、`KernelBootstrapConfig.deriveChildSession`（設定継承ビルダ）、`WorkspaceScopedRegistry<T>` & `DrainableAsyncQueue`、`WireJsonParamsReader` & `AcpMethods` を導入します。
    3. **4 大拡張ホットスポットの局所化（Open-Closed 化）**:
       - 新規 Syscall 追加（6〜7 ファイル横断 → `SyscallCatalog` + `kAcpSyscallCatalog` 登録へ集約）
       - 新規 LLM プロバイダ／モデル系統追加（最大 9 ファイル横断 → `LlmProviderStrategy` / `ModelFamilyCatalog` へ集約）
       - 新規 RPC / CLI スラッシュコマンド / HTTP API 追加（巨大 `switch`/`if` → `AcpRpcRouter` 自己登録・`CliSlashRegistry`・`KanbanApiRouter` へ集約）
       - `BoardCard` 永続項目追加（JSON と `card.md` YAML 二重管理 → `BoardCardFrontmatterSchema` 自動同期・網羅検証へ集約）

---

## 2. 今回の範囲・対象外・主要な制約

- **今回の範囲（In-Scope）**:
  - 下位レイヤー順の **Wave 1〜5 ＋ 最終統合（全 13 ワークパッケージ：`WP-1A`〜`WP-6`）** による全 7 パッケージ手書き `lib/` の構造整理、抽出コンポーネントの単体テスト整備、`mise run check` 全件合格、`mise run build` による Windows 単体 AOT 3 `.exe` 再生成＆クリーン `PATH` 起動・NDJSON 純度検証、および `docs/architect.md` の As-Built 同期。
- **対象外（Out-of-Scope）**:
  - 外部プロトコル・システムコール・永続スキーマの変更、自動生成 `kanban_ui_assets.dart`（16,045 行）の手書き編集、`packages/agent_workbench/web/`（全 10 ファイル）の再構成、新規外部パッケージ依存追加、恣意的な機械的行数上限合否ゲート、外部ライブ LLM 課金通信／実ブラウザ操作 `E2`。
- **厳守する主要ハード制約**:
  - 全 7 パッケージの **公開 12 バレル** および既存テストが直接 import している **17 本の `lib/src/` パス（11 テストファイル・25 import 文）** の完全維持。
  - 単方向ロック階層 `Level 0（ロック外） -> Level 1（LedgerStateStore._cardMutex） -> Level 2（JjDriver._mutex） -> Level 3（JjCliRunner）` の厳守。
  - `Stage 3 E3-1`〜`E3-5` 純粋性・セキュリティ静的検査ガード（`agent_kernel` 内の `dart:io` は `lib/src/vfs_namespace.dart` 1 ファイルのみ、子 Isolate の `JjDriver` 非参照と単一 `_mutex`、非 CLI `stdout` ゼロ、`kanban_ui_*` 単一ファイル制約、`kanban_server.dart` の `InternetAddress.loopbackIPv4` 直接保持、`reasoning_effort_wire.dart` の `package:` import ゼロ、CLI 必須 4 ファイルと禁止バックドア語不在）。

---

## 3. 利用者の判断事項と未確認事項

- **新たな利用者判断事項**: **なし（新たな判断は不要です）**
  - リファクタリング 4 目標、Wave 1〜5 の段階順序、および `Full` 区分での計画化（合意 `C1`・`C2`）に基づき、すべての要求（`REQ-01`〜`REQ-10`）・設計（`[D-1901]`〜`[D-1925]`）・作業分割（`WP-1A`〜`WP-6`）が実コードと矛盾なく確定しています。
  - **実装着手に際しての運用選択（参考案内）**:
    - **推奨案**: `fm-dev-implement`（または `fm-dev-process`）でこの計画版 `r1` を採用し、Wave 1（`WP-1A`, `WP-1B`, `WP-1C` の 3 並列）から Wave 節目検証ゲートを通しながら `WP-6` まで段階実装を進める。
    - **意味のある代案**: `41_work_packages.md` §1.2 形態 B に定義した通り、各 `WP-*` を FM Agent OS カンバン（`acp_kanban_app.exe` + `ao-dev-kanban` スキル）の隔離 `jj workspace` カード（`dependsOnCardIds` 付き全 13 カード）として起票・自律実行することも可能です（並列 WP 間のファイル所有権が 100% 排他であるため、どちらの運用形態でもマージ競合を起こさず進行できます）。
- **未確認事項と影響**: **0 件**（既存 `docs/cheatsheet/` と基準版実コード照合により全技術前提が裏取り済みであり、先行調査 WP は不要です）。

---

## 4. 今回固有のレビュー結果・確認点（`PT-04` → `PT-04b`）

1. **初回独立レビュー指摘（`Must-fix` 3 件）の完全解消**:
   - `RV-001`: `[D-1906]` の `BoardCard`（全 46 永続フィールド＝フロントマター 43 + 本文 3、`copyWith` 64 引数＝値 44 + `clear*` 20）・`BoardCardState` 全 10 状態＆旧エイリアス・`BoardStateMachine` 公開静的メソッド＆遷移ガード理由コードを実コード `board_card.dart` に 100% 一致させました。
   - `RV-002`: `[D-1912]` の `BoardCardFrontmatterSchema` を先頭 `schemaVersion: 1`＋実在 43 キー順序、`assigned_reasoning_effort` のダブルクォート付き出力、`## Discussion Timeline` 見出し、`decode(String)` / `redactCard(BoardCard, {SecretRedactor?})` シグネチャおよび全 10 マスク対象に完全一致させました。
   - `RV-003`: `[D-1902]` の `WireJsonParamsReader` を現行 `AcpRpcParams` および `acp_rpc_params_test.dart` の完全上位互換契約（`optionalNonEmptyString` 空白→`null`、`optionalMap` 既定非 Map 拒否、`fieldFormatter` 等）に統一しました。
   - ※任意改善提案 `Suggest` 3 件（`RV-004`〜`RV-006`）は通常モード規律に従い `50_review_notes.md` §1.5・§2 に記録保持しています（進行非阻害）。
2. **最終統合 `WP-6` での旧 AOT `.exe` 失効更新確認点**:
   - `acp_cli_client` / `acp_kanban_app` は `build/agent_os_daemon.exe` が存在すると優先起動するため、`WP-6` では必ず **`mise run check` → `mise run build`（3 `.exe` 再生成）→ `stage3_architecture_and_purity_test.dart` 全件実行** の順序で検証します。

---

## 5. 計画正本ドキュメントへのリンク一覧

- 進捗管理正本: [90_status.md](./90_status.md)
- 環境宣言: [env_manifest.md](./env_manifest.md)
- 要望・背景・定量診断: [10_claim.md](./10_claim.md)
- 利用場面・対象環境・範囲／対象外: [20_app_requirement.md](./20_app_requirement.md)
- 要求定義・受入条件・ハード制約（`REQ-01`〜`REQ-10`）: [30_requirement.md](./30_requirement.md)
- 全体統合仕様書（`[D-1901]`〜`[D-1925]` マスターマップ）: [40_specification.md](./40_specification.md)
- 分割詳細設計書（Wave 1〜5）:
  - Wave 1（`agent_wire` / `agent_kernel` / `agent_domain`）: [42_spec_wave1_foundation_wire_kernel_domain.md](./42_spec_wave1_foundation_wire_kernel_domain.md)
  - Wave 2（`agent_drivers`）: [42_spec_wave2_drivers_catalogs_and_splits.md](./42_spec_wave2_drivers_catalogs_and_splits.md)
  - Wave 3〜4（`agent_runtime` 台帳＆実行系・カタログ）: [42_spec_wave3_4_runtime_ledger_and_catalog.md](./42_spec_wave3_4_runtime_ledger_and_catalog.md)
  - Wave 5＆横断互換（`agent_acp` / `agent_workbench` / 12 バレル＆17 パス互換表）: [42_spec_wave5_acp_cli_and_workbench.md](./42_spec_wave5_acp_cli_and_workbench.md)
- ワークパッケージ分解・排他ファイル所有権・依存 DAG（`WP-1A`〜`WP-6`）: [41_work_packages.md](./41_work_packages.md)
- 独立計画レビュー所見・差分再確認記録: [50_review_notes.md](./50_review_notes.md)
