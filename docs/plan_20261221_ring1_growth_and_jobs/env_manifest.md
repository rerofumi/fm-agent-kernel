# 環境宣言（Environment Manifest）

- **対象プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`（`tier: Full`, 採用計画版 `r2`）
- **作成・更新時点**: 2026-12-21（計画策定 `PT-04` → `WP-4A` 実装・再ビルド・全件検証完了時点更新）

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告・`PT-04` / `WP-4A` 実測採取済み）**:
   - OS / シェル: `Windows 11 (64-bit) / Windows PowerShell 5.1`
   - 実測ツールチェーン（2026-12-21 採取）:
     - `mise exec -- dart --version`: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
     - `jj --version`: `jj 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412`
     - `mise --version`: `2026.12.10 windows-x64 (2026-12-16)`
2. **対象ソース版・成果物**:
   - 対象参照（計画出発点）: Git `HEAD` commit **`63c66d6`**（フル SHA: `63c66d674879b9577bbd7f4e0127c83c413cc777`、リポジトリルート `c:/Users/rero2/develop/fm-agent-kernel`）
   - 受け入れ対象作業ツリー: `63c66d6` 上の Wave 1〜4（`WP-1A`〜`WP-4B`）未コミット差分一式（`git status --short` および `git diff 63c66d6` により独立照合可能）
   - 受け入れ対象 3 単体 AOT バイナリ（`WP-4A` `mise run build` 生成・2026-12-21 実測採取）:
     - `build/agent_os_daemon.exe`: **`13715968`** bytes / `2026-12-21T16:21:16+09:00` / SHA-256 **`6FED42F69D1FE26C85177A9872D1B6EAFAED7DCE9A0F5C6160E4ED1A49C92086`**
     - `build/acp_cli_client.exe`: **`8294912`** bytes / `2026-12-21T15:57:47+09:00` / SHA-256 **`165CA954451EEE308CEED0C3704A69E79577B4E6D945D71A21AE0D588D5E869A`**
     - `build/acp_kanban_app.exe`: **`8108032`** bytes / `2026-12-21T15:57:45+09:00` / SHA-256 **`7079285786A5CBE6A0A40E7F7560710C3E1FD2532FDD055DE35F20FFEC2EB39B`**
   - （参考ベースライン: Step 3 `63c66d6` 時点の `agent_os_daemon.exe` `13629440` bytes / `B8397AA1...`, `acp_cli_client.exe` `8294400` bytes / `1345CA83...`, `acp_kanban_app.exe` `8108032` bytes / `70792857...`）
   - 対象範囲:
     - 計画文書一式: `docs/plan_20261221_ring1_growth_and_jobs/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_generic_jobs_and_eventbus,42_spec_agent_growth_service,42_spec_acp_profiles_and_purity,50_review_notes,60_review_packet,90_status,env_manifest}.md`
     - 実装変更範囲: `packages/agent_domain/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_kanban/`, `packages/agent_growth/`（新規・11 パッケージ目）, `packages/agent_acp/`, `packages/agent_workbench/test/`, ルート `pubspec.yaml`, `pubspec.lock`, `mise.toml`, `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`
     - **変更禁止領域（不変条件）**: `packages/agent_kernel/**`（`git diff 63c66d6 -- packages/agent_kernel/` 空・差分 0 行を維持）
   - 特定・照合方法: Git commit `63c66d6` に対する `git status --short` / `git diff 63c66d6 -- packages/agent_kernel/`、各文書・コードの実内容比較、および 3 `.exe` のバイト数・SHA-256 独立再計算照合
3. **テスト資産・fixture**:
   - 対象範囲: 全 11 パッケージテスト資産 `packages/*/test/**/*_test.dart`（**218 ファイル**）
     - 内訳: `agent_acp: 38`, `agent_domain: 4`, `agent_drivers: 48`, `agent_growth: 6`, `agent_kanban: 32`, `agent_kernel: 29`, `agent_observer: 2`, `agent_runtime: 35`, `agent_shared_board: 2`, `agent_wire: 6`, `agent_workbench: 16`
   - 期待件数・出所 / 確認件数:
     - 基準 `63c66d6` 時点: 10 パッケージ 212 ファイル（1289 テスト合格）
     - **`WP-4A` 実測確認値（2026-12-21）**: 11 パッケージ **218 ファイル** / `mise run check` **1319/1319 テスト全件合格**（`web:check` 合格・全 11 pkg `dart analyze` 0 issues）、`stage3_architecture_and_purity_test.dart` **10/10 全件合格**
   - 対象参照: `git HEAD 63c66d6`＋作業ツリー未コミット差分（`WP-4A` 完了後の `packages/`・`build/` 無変更維持）
   - 特記事項:
     - 既存 `schemaVersion: 1` 永続ジョブ JSON 互換検証・故障注入モック（例外送出購読者・モック非成長サービス・モック `RetrospectiveJobExecutor`・`-32601` 返却モックデーモン）はすべて各 `test/` 配下に隔離し、本番コードへ持ち込まない（`E3-5` 維持）。
     - 外部クラウド LLM API / 実機 Ollama による内省プロンプト品質評価は今回の検証対象外（既存プロンプト・アルゴリズム不変のため決定論的モック LLM＋ローカル実 `jj` で検証）。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git rev-parse HEAD`, `git status --short`, `git diff 63c66d6 -- packages/agent_kernel/`）、PowerShell（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）、`mise run build` / `mise run check` / クリーン `PATH` 実観測、read-only ファイル実読解（任意機械 ID スクリプト不使用）
   - 機械 ID を使わない理由と代替照合方法: 基準 commit `63c66d6`＋作業ツリー差分および 3 `.exe` の実 SHA-256 により、後続の独立 `fm-dev-acceptance` 担当が read-only で同一対象版・成果物・テスト資産を完全に照合できるため。
   - 照合結果（`ACC-01` 独立受け入れ完了時点・判定担当 `fm-dev-acceptance` / `f5b0f898-09ee-4c13-bc47-0fdb0b7a6101`）:
     - 基準 commit `63c66d6`・Ring 0 差分 0 行・ツールチェーン版・3 `.exe` 実バイト数＆SHA-256・全 11 パッケージ 218 テストファイル数・`dart analyze`（0 issues）・`stage3_*`（10/10 pass）・中核 9 テストファイル（51/51 pass）・SDK 除外クリーン `PATH` 3 `.exe` 実観測: **照合済み（一致 — read-only 独立再計算・独立実行）**
     - `mise run build`（`task-54.log`）および `mise run check` 全 1319 件（`steps/62/output.txt`）: **保存ログ照合済み（一致 — 残 1258 件のフルスイート再実行は所要時間のため保存ログ確認＋独立スポット検証）**
5. **変更履歴（`ready` 以降）**:
   - `2026-12-21` / `対象ソース版・3 .exe 成果物・テスト資産・環境調整` / Wave 1〜3 全 7 WP（`WP-1A`〜`WP-3C`）実装完了および `WP-4A`（`fm-dev-tester`）による 3 `.exe` 再ビルド＆全件検証完了（途中 Zed 稼働中旧 `agent_os_daemon.exe` ロック停止およびローカル管理外 `.agent_os/skills/` の `misc/skills/` 同期を利用者実施） / 全 11 パッケージ `mise run check`（1319/1319 pass）・`stage3_*`（10/10 pass）・SDK 除外クリーン `PATH` 3 `.exe` 実観測 / 計画出発点 `63c66d6` ベースラインを新版 3 `.exe` SHA-256 へ更新（`packages/**`・`build/*.exe` は `WP-4B` で無変更維持）
   - `2026-12-21` / `独立受け入れ照合（ACC-01）` / `WP-4B`（As-Built 5 文書同期）完了後の独立 `fm-dev-acceptance` による read-only 照合完了（`REQ-01`〜`REQ-08` 全 8 件 `pass`、指摘 0 件） / `env_manifest.md`・`90_status.md`（`state: done`）・`docs/plan_index.md` 最終確定 / 影響を受ける試験結果なし（`packages/**`・`build/*.exe` 無変更）
