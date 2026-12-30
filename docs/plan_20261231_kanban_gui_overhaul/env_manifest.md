### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**: `Windows 11 (64-bit) / PowerShell (pwsh)`、ツールチェーンは `mise` 管理（`mise.toml` 定義の Dart SDK `3.14.1`、`mise exec -- dart` / `mise run web:embed` / `mise run web:check` / `mise run build` / `mise run analyze` / `mise run check`）、実ブラウザ `E2` 検証用レンダラは `${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe`（Headless CDP、`1440x900`）。
2. **対象ソース版・成果物**:
   - 対象参照: 基準親コミット `0d1651b0`（`main`、change `kpvnrwko`）＋作業コピー change `ymrlquny`（`WP-4` 独立検証・独立受け入れ判定時点 `d9579570`、完了処理着手時点 `8a439dfa`、製品コード `packages/**` は `d9579570` から無変更）。
   - 対象範囲（作業コピー実変更計 21 ファイル＋無変更維持 Web UI 1 ファイル）:
     - Web UI ソース全 10 ファイル構成（実変更 9 ファイル＋無変更維持 1 ファイル）:
       - 実変更 9 ファイル: `packages/agent_workbench/web/index.html`, `packages/agent_workbench/web/styles.css`, `packages/agent_workbench/web/js/{01_state_and_api,03_pane_left_and_header,04_pane_center_chat,05_pane_right_kanban,06_pane_right_boards_profiles,07_pane_right_growth_logs,08_ws_and_init}.js`
       - 無変更維持 1 ファイル: `packages/agent_workbench/web/js/02_markdown_renderer.js`
     - 自動生成埋め込みアセット 1 ファイル: `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`mise run web:embed` 生成、`mise run web:check` にて `web/` ソース合計 `630,117 bytes` LF 完全一致）
     - UI テスト 4 ファイル（既存更新 3 ファイル＋新設 1 ファイル）:
       - 更新 3 ファイル: `packages/agent_workbench/test/{kanban_workbench_ui_test,kanban_improvement_ui_test,kanban_mainline_integration_bridge_and_ui_test}.dart`
       - 新設 1 ファイル: `packages/agent_workbench/test/kanban_gui_overhaul_ui_test.dart`
     - プラン文書 4 ファイル: `docs/plan_20261231_kanban_gui_overhaul/{plan.md,90_status.md,env_manifest.md}`, `docs/plan_index.md`
     - 現行仕様書・案内文書 3 ファイル: `docs/ref_app.md`, `docs/feature.md`（以上 2 ファイルは `WP-3b` で As-Built 同期）, `README.md`（完了処理にて旧「5 タブ機能／自己改善モニター」表記を「右ペイン 4 タブ＋統合設定ダイアログ／スキル・履歴」へ最小同期）
   - 非編集保護範囲（差分 **0 件** 確認済み）: `packages/agent_workbench/lib/src/{server,bridge}`・`kanban_server.dart`・`kanban_csrf.dart`・`kanban_cli_runner.dart`・`tool/embed_web_assets.dart`、および他 13 パッケージの製品コード・テストコードすべて（1 行も変更なし）。
   - 特定・照合方法: `jj log -r '@ | @-'` / `jj status` / `jj diff` および `mise run web:check` による基準コミット・作業コピー差分・埋め込み一致の独立確認。
3. **テスト資産・fixture**:
   - 対象範囲: 全 14 パッケージの既存テスト一式（`mise run check` 対象）＋ `plan.md`（`r2`）§3.8・§4 で更新した既存 UI テスト 3 ファイル（`packages/agent_workbench/test/{kanban_workbench_ui_test,kanban_improvement_ui_test,kanban_mainline_integration_bridge_and_ui_test}.dart`）＋新設契約テスト 1 ファイル（`packages/agent_workbench/test/kanban_gui_overhaul_ui_test.dart`）＋無変更互換維持テスト群（`kanban_dispatch_and_chat_session_ui_test.dart`, `kanban_workbench_server_test.dart`, `kanban_unit_and_security_test.dart`, `kanban_bot_workbench_e2e_test.dart`, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 等）。
   - 期待件数・出所 / 確認件数（受け入れ完了時点の実測実績）:
     - `mise run build`: 3 本の単体 AOT 実行バイナリ（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）生成成功。
     - `mise run analyze`: `0 issues`（エラー・警告ゼロ）。
     - `mise run web:check`: `OK: kanban_ui_assets.dart matches web/ sources (630117 bytes, LF).`
     - Web UI & Pure-Wire 境界スイート（`packages/agent_workbench/test` + `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`）: **`+138/138` 全件 pass**。
     - 全 14 パッケージ回帰テスト: 一括実行 **`+1554`** 合格、並列負荷による一過性 3 ファイルは単独再実行で **`+14/14` 全件 pass**（全 14 パッケージ機能回帰 **0 件**）。
     - Headless Edge `1440x900` CDP 実ブラウザ `E2`（`.planworks/e2_headless_edge_verify.dart`、検証完了後に削除済み）: `E2_HEADLESS_EDGE_ALL_PASSED`（終了コード `0`、`REQ-01`〜`REQ-07` 実ブラウザ描画・計算スタイル・全 6 シナリオ `maxShiftPx=0`・モーダル内 `:popover-open` & `#btn-settings-jump-perm`・右 4 タブ＆全 5 導線起動合格）。
   - 対象参照: 基準親コミット `0d1651b0` + 作業コピー `ymrlquny`。
   - 特記事項: 外部ネットワークアクセスゼロ（`127.0.0.1` ループバック＋インメモリ `WireJsonRpcPeer` モックデーモンのみ使用）。一時スクリプト `.planworks/e2_headless_edge_verify.dart` は `WP-4` 検証完了後に削除済みであり、`.planworks/` 残留ファイル **0 件**（ディレクトリ自体不在）を確認済み。
4. **採取・突合手段と結果**:
   - 使用手段: `jj log -r '@ | @-'` / `jj status` / `jj diff`・`mise run web:check`・対象ファイル直接読込による手動・VCS 照合（機械 ID 生成 Python スクリプトは不使用）。
   - 機械IDを使わない場合: 基準親コミット `0d1651b0` と `jj status` / `jj diff` のファイル一覧・内容を、`tester` / `acceptance` / `release` が独立に read-only で照合する。
   - 照合結果:
     - 計画 `r2` `ready` 確定時: Lv.3 `reviewer`（`5e2ed9e1-7de0-4652-ad59-80f9a490a57c`）にて `plan.md`（`r2`）の全対象ファイル実在・WP 排他性・既存テスト全件整合・Pure-Wire 境界を照合し `ready` 承認（`Critical: 0 / Must-fix: 0 / Suggest: 0`、照合済み・一致）。
     - `WP-4` 独立検証時（`0d1651b0` + `ymrlquny` / `d9579570`）: Lv.3 `tester`（`98482d2f-bb5e-4cb6-b445-25a51a8e54f6`）にて `mise run build` 3 `.exe` 生成・`mise run analyze` 0 issues・`mise run web:check` OK（`630,117 bytes` LF）・`agent_workbench/test` + `stage3_architecture_and_purity_test.dart` `+138/138` pass・全 14 パッケージ一括 `+1554` ＆並列負荷 3 ファイル単独再実行 `+14/14` 機能回帰 0 件・Headless Edge `1440x900` CDP 実ブラウザ `E2` 全 6 シナリオ `maxShiftPx=0` 合格・`.planworks/` 清掃済み（0 件）を独立確認（照合済み・一致）。
     - 独立受け入れ判定時（`0d1651b0` + `ymrlquny` / `d9579570`）: Lv.3 `acceptance`（`c659375a-c824-4752-ba85-4423f305d858`）にて対象ソース版・非編集保護範囲差分 0 件・テスト資産および `E1`/`E2`/`E3` 証跡を独立に read-only 照合し、`REQ-01`〜`REQ-08` **全 8 件 `pass`**（`Critical: 0 / Must-fix: 0 / Suggest: 0`）を判定（照合済み・一致）。
     - 完了処理時（`0d1651b0` + `ymrlquny`）: Lv.3 `release`（`ae8b3f33-f1f0-456c-bfd6-fa8d30b987bd`）にて `jj log -r '@ | @-'` / `jj status` の変更ファイル一覧と非編集保護範囲（製品コード `packages/**` 無変更・保護範囲差分 0 件）、`docs/ref_app.md`・`docs/feature.md`・`README.md`・`AGENTS.md` の As-Built 整合＆リンク実在、`mise run web:check` OK（`630,117 bytes` LF）、および `.planworks/` 一時ファイル残留 0 件を最終確認（照合済み・一致）。
5. **変更履歴（ready 以降）**:
   - `2026-12-31`: `plan.md`（`r2`）`ready` 確定時の初版作成（実装着手前、基準親コミット `0d1651b0`）。
   - `2026-12-31`: 独立受け入れ完了時点（基準親コミット `0d1651b0` + 作業コピー `ymrlquny`、Web UI 変更 9 ファイル＋無変更 `02_markdown_renderer.js`、生成 `kanban_ui_assets.dart` `630,117 bytes` LF、UI テスト更新 3＋新設 1 ファイル、プラン文書 4 ファイル、現行文書 `docs/ref_app.md`・`docs/feature.md`・`README.md` 3 ファイル、非編集保護範囲差分 0 件）の実態・検証実績・Lv.3 `tester`（`98482d2f-bb5e-4cb6-b445-25a51a8e54f6`）および Lv.3 `acceptance`（`c659375a-c824-4752-ba85-4423f305d858`、`REQ-01`〜`REQ-08` 全 8 件 `pass`）独立照合結果・Lv.3 `release` 完了処理記録を反映。
