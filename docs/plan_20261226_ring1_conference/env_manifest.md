# 環境宣言（Environment Manifest）

- **対象プラン**: `docs/plan_20261226_ring1_conference/`（`tier: Full`, 初回計画版 `r1`）
- **作成・更新時点**: 2026-12-26（`PT-04` 採取 → `WP-4A` / `WP-4B` 完了後に受け入れ対象成果物・テスト資産へ更新済み）

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告・`PT-04` 実測採取済み）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell (pwsh)`
   - 実測ツールチェーン（2026-12-26 採取）:
     - `dart --version`: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
     - `mise --version`: `2026.12.15 windows-x64 (2026-12-21)`
     - `jj`: `0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412`（`WP-4A` クリーン `PATH` 検証にて実体 `jj.exe` 照合済み）
2. **対象ソース版・成果物**:
   - 対象参照（計画出発点）: Git `HEAD` commit **`28162b6`**（フル SHA: `28162b62b8d2da8427771afdbbd087007f4511e6`、リポジトリルート `e:/programming/AI_generative/fm-agent-kernel`）
   - 計画策定時点の作業ツリー状態: `28162b6` から既存追跡ファイルの未コミット変更なし（`docs/plan_index.md` の本プラン行更新、ならびに新規未追跡ディレクトリ `docs/plan_20261226_ring1_nextgen_services/` および `docs/plan_20261226_ring1_conference/` のみ）
   - 受け入れ対象ソース版（`WP-1A`〜`WP-4B` 完了時点）: Git `HEAD` commit **`28162b6`** ＋ Wave 1〜4 未コミット作業ツリー差分（全 12 パッケージ構成・As-Built 5 文書同期済み、`git diff 28162b6 -- packages/agent_kernel/` 出力 0 行）
   - 再ビルド済み 3 単体 AOT バイナリ（2026-12-26 `WP-4A` `mise run build` 実測採取・`WP-4B` 完了後も SHA-256 完全一致確認済み）:
     - `build/agent_os_daemon.exe`: **`13876224`** bytes / `2026-12-26T12:37:03.9067141+09:00` / SHA-256 **`2E30DE3EF4843CE660ED6DA730E2D05B82D8B5067A8C669BCE6D8EF585818EF2`**
     - `build/acp_cli_client.exe`: **`8297472`** bytes / `2026-12-26T12:36:58.8552835+09:00` / SHA-256 **`7CA8E31AF9994D6A712C72260FBB2965B45A97D9DBC5B5EB256B2675C1A9A518`**
     - `build/acp_kanban_app.exe`: **`8128512`** bytes / `2026-12-26T12:36:57.1370503+09:00` / SHA-256 **`0DBDFFE012E2A37810BE9752E683D1C74D99F23C343458AB26F76A65509D124C`**
   - 計画出発点（`28162b6` 時点・旧版履歴）の 3 単体 AOT バイナリ:
     - `build/agent_os_daemon.exe`: `13732352` bytes / SHA-256 `4B2939FB2C1159228305F44871CA924164F744D3DAB50DA597F75CDD05E780BF`
     - `build/acp_cli_client.exe`: `8295424` bytes / SHA-256 `29057A5E08CE3034FAC1F0D73D03B0BFD783F6DBD73B5E184ADA6F8DFE664B2F`
     - `build/acp_kanban_app.exe`: `8128000` bytes / SHA-256 `D35A559A0A2DA8FA2B7D052DC64CAD730FC9BD603AE6FF519F8B7DA91481F81E`
   - 対象範囲:
     - 計画文書一式: `docs/plan_20261226_ring1_conference/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_core_decoupling_and_conference_service,42_spec_protocols_and_convene,42_spec_rpc_cli_workbench_and_purity,50_review_notes,60_review_packet,90_status,env_manifest}.md`
     - 予定実装変更範囲: `packages/agent_domain/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_kanban/test/`, `packages/agent_conference/`（新規・12 パッケージ目）, `packages/agent_acp/`, `packages/agent_workbench/`, ルート `pubspec.yaml`, `pubspec.lock`, `mise.toml`, `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`
     - **変更禁止領域（不変条件）**: `packages/agent_kernel/**`（`git diff 28162b6 -- packages/agent_kernel/` 空・差分 0 行を厳守）
   - 特定・照合方法: Git commit `28162b6` に対する `git status --short` / `git diff 28162b6 -- packages/agent_kernel/`、各文書・コードの実内容比較、および 3 `.exe` のバイト数・SHA-256 独立再計算照合
3. **テスト資産・fixture**:
   - 対象範囲: 全パッケージテスト資産 `packages/*/test/**/*_test.dart`
   - 期待件数・出所 / 確認件数:
     - 計画出発点 `28162b6` 実測確認値（2026-12-26 採取）: 11 パッケージ **221 ファイル**
       - 内訳: `agent_acp: 39`, `agent_domain: 4`, `agent_drivers: 48`, `agent_growth: 7`, `agent_kanban: 32`, `agent_kernel: 29`, `agent_observer: 2`, `agent_runtime: 35`, `agent_shared_board: 2`, `agent_wire: 6`, `agent_workbench: 17`
     - 実装完了時実測確認値（2026-12-26 `WP-4A` 採取）: 12 パッケージ **226 ファイル**（予定構成と完全一致）
       - 内訳: `agent_acp: 40`, `agent_conference: 4`, `agent_domain: 4`, `agent_drivers: 48`, `agent_growth: 7`, `agent_kanban: 32`, `agent_kernel: 29`, `agent_observer: 2`, `agent_runtime: 34`, `agent_shared_board: 2`, `agent_wire: 6`, `agent_workbench: 18`
   - 対象参照: `git HEAD 28162b6`（実装完了時は `28162b6`＋Wave 1〜4 未コミット差分または対象コミット）
   - 特記事項:
     - 3 プロトコル（`brainstorm`, `delphi`, `debate`）および `conference_convene` 検証用の決定論的モック LLM ドライバ・非マウント `-32601` / `-32602` モックデーモンはすべて各 `test/` 配下に隔離し、本番コードへ持ち込まない（`E3-5` 維持）。
     - 外部クラウド LLM API / 実機 `local-ollama` による議論テキストの主観的品質評価は検証対象外（利用者合意 `B-5` 案 1 に基づき、決定論的モック LLM＋実 `jj`＋3 AOT `.exe` クリーン `PATH` 実観測の `E1` / `E2` / `E3` で完結）。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git rev-parse HEAD`, `git status --short`）、PowerShell（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）、read-only ファイル実読解（任意機械 ID スクリプト不使用）
   - 機械 ID を使わない理由と代替照合方法: 基準 commit `28162b6`＋作業ツリー差分、パッケージ別テストファイル実数、および 3 `.exe` の実バイト数・SHA-256 により、後続の実装・試験・独立 `fm-dev-acceptance` 担当が read-only で同一対象版・成果物・テスト資産を完全に照合できるため。
   - 照合結果（`WP-4A` / `WP-4B` 完了・受け入れ引渡時点）:
     - 基準 commit `28162b6`＋Wave 1〜4 差分・`packages/agent_kernel/` 差分 0 行・Dart/mise/`jj` 版・再ビルド済み 3 `.exe` バイト数＆SHA-256（`WP-4A` 採取値と `WP-4B` 完了後一致）・全 12 パッケージ 226 テストファイル数: **照合済み（一致 — 独立 `fm-dev-acceptance` にて read-only 再照合対象）**
5. **変更履歴（`ready` 以降）**:
   - `2026-12-26` / Wave 1〜3 実装（`WP-1A`〜`WP-3C`、および `50_review_notes.md` §5 記載の `agent_prompts.dart` 文言純粋化・`kanban_improvement_ui_test.dart` 残置アサート追従） / 計画版 `r1` 実装 / Gate G1〜G4 順次閉鎖確認済み / 対象全 12 パッケージ
   - `2026-12-26` / Wave 4 `WP-4A`（`mise run build` による 3 AOT `.exe` 再ビルド、`stage3_*` 10/10、`web:check`＋12 pkg `analyze`=0＋12 pkg `dart test -j 4` 1380/1380、クリーン `PATH` 3 `.exe` 実観測、Ring 0 差分 0 行） / 全件検証および配布バイナリ更新 / 受け入れ対象成果物・証跡を確定 / 3 `.exe` SHA-256 更新
   - `2026-12-26` / Wave 4 `WP-4B`（As-Built 現行 5 文書 `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` 同期） / `REQ-09` 対応 / `packages/` および `build/*.exe` の未改変（SHA-256 一致）を確認済みのため `WP-4A` 証跡を 100% 保持 / 実装・テスト結果への影響なし
