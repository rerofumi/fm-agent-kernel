### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**: `Windows 11 (64-bit) / PowerShell (pwsh)`、ツールチェーンは `mise` 管理（`mise.toml` 定義の Dart SDK `3.14.1`、`mise exec -- dart` / `mise run check` / `mise run analyze` / `mise run web:check`）。
2. **対象ソース版・成果物**:
   - 対象参照: 基準親コミット `30be3fe5`（`main`、change `rrxyukru`）＋作業コピー change `kqlznlww`（WP-5 独立検証時点 `7af92ed7`、独立受け入れ完了時点 `ec1ad55c`、完了処理着手時点 `1b3a489c`）。
   - 本プラン対象範囲（計 50 ソース／テストファイル＋プラン文書 4 ファイル＋完了処理同期ドキュメント 4 ファイル）:
     - `docs/plan_20261227_openai_compat_plugin/plan.md`（`r2`）§4 定義の `WP-1`〜`WP-4b` 対象 8 パッケージ（`agent_wire`, `agent_kernel`, `agent_drivers`, `agent_decision`, `agent_runtime`, `agent_growth`, `agent_acp`, `agent_workbench`）の変更 50 ファイル。
     - プラン文書 4 ファイル（`docs/plan_20261227_openai_compat_plugin/{plan.md,90_status.md,env_manifest.md}`, `docs/plan_index.md`）。
     - 現行ドキュメント最小同期 4 ファイル（`docs/reference.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md`）。
   - 対象外として分離した並行別作業（8 ファイル・非編集）: `packages/agent_kanban/` 配下の 8 ファイル（`board_state_machine.dart`, `kanban_workspace_paths.dart`, `board_learning_hooks.dart`, `card_crud_service.dart`, `kanban_prompts.dart`, `board_syscall_descriptors.dart`, `kanban_prompts_test.dart`, `worker_self_close_and_nested_workspace_test.dart`）。本プランの対象外であり、`release` 工程含め一切編集していない。
   - 特定・照合方法: `jj log -r '@ | @-'` / `jj status` / `jj diff` による基準コミットおよび作業コピー差分の独立確認。
3. **テスト資産・fixture**:
   - 対象範囲: 全 14 パッケージの既存テスト一式（`mise run check` 対象）＋ `plan.md`（`r2`）§4・§5 で追加・更新したテストファイル群（`packages/agent_wire/test/provider_url_and_daemon_launcher_test.dart`, `packages/agent_kernel/test/context_memory_and_llm_test.dart`, `packages/agent_drivers/test/open_ai_compat_preset_and_dynamic_providers_test.dart`, `packages/agent_drivers/test/decision_driver_multi_provider_test.dart`, `packages/agent_drivers/test/models_config_and_catalog_test.dart`, `packages/agent_drivers/test/opencode_go_driver_test.dart`, `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart`, `packages/agent_runtime/test/lead_agent_loop_test.dart`, `packages/agent_runtime/test/kernel_bootstrap_and_model_policy_test.dart`, `packages/agent_acp/test/acp_provider_url_integration_test.dart`, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`, `packages/agent_workbench/test/kanban_cli_runner_profile_test.dart` 等）。
   - 期待件数・出所 / 確認件数:
     - `mise run analyze`: 0 issues（エラー・警告ゼロ）。
     - `mise run web:check`: OK（埋め込みアセット一致）。
     - `plan.md`（`r2`）§5 重点 15 テストファイル: `+146/146` 全件 pass。
     - DAG 境界テスト `stage3_architecture_and_purity_test.dart`: `+10/10` 全件 pass。
     - 変更 8 パッケージ全テスト: 0 fail（並列負荷による一過性 3 件は単独再実行で `+14/14` 全件 pass、全 14 パッケージ機能回帰 0 件）。
   - 対象参照: 基準親コミット `30be3fe5` + 作業コピー `kqlznlww`。
   - 特記事項: 外部実 API 通信不要（すべてローカル実行・モック HTTP サーバー使用）。`.planworks/` 一時ファイル残留 0 件を確認済み。
4. **採取・突合手段と結果**:
   - 使用手段: `jj status` / `jj diff` および対象ファイル直接読込による手動・VCS 照合（機械 ID 生成スクリプトは不使用）。
   - 機械IDを使わない場合: 基準コミット `30be3fe5` と `jj diff` のファイル一覧・内容を、tester / acceptance / release が独立に read-only で照合する。
   - 照合結果:
     - 計画 `r2` 確定時: Lv.3 `reviewer`（`abe04f09-3cfe-44b7-a384-730eb08d5e01`）にて全対象ファイル実在・WP 排他性・DAG 境界を照合し `ready` 承認（一致）。
     - WP-5 独立検証時（`7af92ed7`）: Lv.3 `tester`（`04427c4d-7b7d-451b-8f32-df15709839ae`）にて `mise run analyze` 0 issues・`web:check` OK・§5 15 ファイル `+146/146`・`stage3` `+10/10`・変更 8 パッケージ全 0 fail を独立確認（一致）。
     - 独立受け入れ判定時（`ec1ad55c`）: Lv.3 `acceptance`（`56fe7c00-9d37-42bf-a31b-fb79bedc0b52`）にて `REQ-01`〜`REQ-07` 全 7 件 `pass`（`Critical: 0 / Must-fix: 0 / Suggest: 1`）を独立照合（一致）。
     - 完了処理時（`1b3a489c`）: Lv.3 `release` にて対象ソース版・本プラン変更 50 ファイル＋プラン文書 4 ファイル・並行別作業 `packages/agent_kanban/` 8 ファイルの分離および `.planworks/` 残留 0 件を照合（一致）。
5. **変更履歴（ready 以降）**:
   - `2026-12-27`: `r2` `ready` 時の初版作成（実装着手前）。
   - `2026-12-27`: 受け入れ完了時点（`30be3fe5` + `kqlznlww`、本プラン変更 50 ファイル＋プラン文書 4 ファイル、`packages/agent_kanban/` 8 ファイル分離）の検証件数・Lv.3 `tester` / `acceptance` 独立照合結果および完了処理同期ドキュメントを反映。
