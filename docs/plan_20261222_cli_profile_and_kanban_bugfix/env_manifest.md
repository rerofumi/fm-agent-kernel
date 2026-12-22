### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**: `Windows 11 / PowerShell`
2. **対象ソース版・成果物**:
   - 対象参照: git commit `e0bfac1`（`ring1 step4 growth service`）+ 作業ツリー差分（WP-A / WP-B / WP-C 実装・テスト反映済み、未コミット）
   - 対象範囲: リポジトリルート `e:/programming/AI_generative/fm-agent-kernel` 以下の `packages/agent_acp/`, `packages/agent_kanban/`, `packages/agent_workbench/`, 現行文書 `docs/ref_app.md`（as-built 同期）, および計画文書 `docs/plan_20261222_cli_profile_and_kanban_bugfix/`
   - 特定・照合方法: `git log -n 5 --oneline` / `git status --short` / `git diff --stat` による基準版と未コミット差分の確認。`packages/agent_wire/` は無変更維持（`git diff --stat packages/agent_wire/` 差分 0 確認済み）
3. **テスト資産・fixture**:
   - 対象範囲（全 11 ファイル: 既存 9 + 新規 2）:
     - `packages/agent_acp/test/service_profile_resolver_test.dart`
     - `packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart`
     - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
     - `packages/agent_acp/test/acp_cli_and_purity_test.dart`
     - `packages/agent_acp/test/acp_cli_profile_forwarding_test.dart`（新規: REQ-01 用）
     - `packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart`
     - `packages/agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart`
     - `packages/agent_kanban/test/board_dispatch_and_ready_recovery_test.dart`
     - `packages/agent_workbench/test/kanban_workbench_ui_test.dart`
     - `packages/agent_workbench/test/kanban_improvement_bridge_and_server_test.dart`
     - `packages/agent_workbench/test/kanban_cli_runner_profile_test.dart`（新規: REQ-01 用）
   - 期待件数・出所 / 確認件数:
     - 計画時点（`e0bfac1`）: 既存 9 ファイル、未実行
     - 独立検証（Lv.3 tester `e466dad9-e87a-4292-8d3d-c18c2405679e`）および独立受け入れ（Lv.3 acceptance `9e5573f3-db2b-4a41-af47-a3dc6b0fe2c5`）実測: **全 11 ファイル 86/86 通過**（`agent_acp` 5 ファイル 30/30、`agent_kanban` 3 ファイル 23/23、`agent_workbench` 3 ファイル 33/33）、`dart analyze` **0 issues**
   - 対象参照: commit `e0bfac1` + 作業ツリー差分
   - 特記事項: 新規テスト資産 2 件を追加済み（REQ-01 用）。故障注入モックや専用環境変数の新規追加なし
4. **採取・突合手段と結果**:
   - 使用手段: VCS・標準ツール（`git status`, `git log`, `git diff --stat`, `git grep`, `dart test`, `dart analyze`, `read_file`）
   - 機械IDを使わない場合: Light tier の局所修正であり、基準 commit `e0bfac1` と対象ファイル一覧・`git diff` による内容比較で同一性を照合する（Python ID スクリプト未使用）
   - 照合結果:
     - 計画時点（`e0bfac1`）: 基準版に対する製品コード差分なし
     - 受け入れ時点（`e0bfac1` + 作業ツリー差分）: 独立テスト・独立受け入れともに全 11 ファイル **86/86 通過**、`dart analyze` **0 issues**、`packages/agent_wire/` 差分 **0**、REQ-04 残存シンボル **0**（`kanban_workbench_ui_test.dart` の否定アサーション除く）を確認し、`REQ-01`〜`REQ-04` 全件 `pass`
5. **変更履歴（ready以降）**:
   - `2026-12-22`（ready）: `plan.md` r2 独立レビュー `ready` 判定（Lv.3 reviewer `30260c4e-bb84-490c-8edd-050a05240684`）。基準版 `e0bfac1`
   - `2026-12-22`（implement）: WP-A / WP-B / WP-C 実装完了。新規テスト 2 ファイル追加（`acp_cli_profile_forwarding_test.dart`, `kanban_cli_runner_profile_test.dart`）
   - `2026-12-22`（verify / accept）: Lv.3 tester（`e466dad9-e87a-4292-8d3d-c18c2405679e`）および Lv.3 acceptance（`9e5573f3-db2b-4a41-af47-a3dc6b0fe2c5`）にて 11 ファイル 86/86 通過・`dart analyze` 0 issues・`packages/agent_wire/` 差分 0・REQ-04 残存シンボル 0 を独立確認し、`REQ-01`〜`REQ-04` 全件 `pass`
   - `2026-12-22`（release）: Lv.3 release（`d03170a5-f6d1-452a-92cf-d1941cb8d3b9`）にて本 `env_manifest.md` 最新化、`docs/ref_app.md` の CLI オプション表へ `--profile` / `--enable-service` / `--disable-service` / `--no-kanban` を as-built 同期、`docs/ref_cli.md` 整合確認、および `.planworks/` 残留 0 件を確認
