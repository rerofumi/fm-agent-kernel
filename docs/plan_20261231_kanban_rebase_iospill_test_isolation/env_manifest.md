### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell (pwsh)`
   - ツールチェーン: `mise` 管理（`mise.toml` 定義: `dart = "3.14.1"`）、VCS: `jj`（Jujutsu）
   - ワークスペースルート: `E:\programming\AI_generative\fm-agent-kernel`

2. **対象ソース版・成果物**:
   - 基準リビジョン（計画開始時）: Jujutsu change `yupkyvxyrmur` / commit `0639a05c256e`（製品コード変更なし）
   - 受け入れ対象版（実装完了・独立受け入れ時）: Jujutsu change `qwzoqxrstlto` / commit `b6d013003168`（`fm-dev-acceptance` `8ac200b9-6bd5-40b7-96e4-dda5127452b1` 評価時点、作業ツリー差分 23 ファイル；以降の `@` コミット ID 変動はプラン文書・現行ドキュメント更新のみ）
   - 対象範囲（起点: `E:\programming\AI_generative\fm-agent-kernel`）:
     - WP-1（REQ-01 / `[D-001]`）: `packages/agent_kanban/lib/src/jj/jj_mainline_card_integrator.dart`, `packages/agent_kanban/lib/src/integration/card_mainline_integration_service.dart`, `packages/agent_kanban/lib/src/ledger/workspace_task_ledger.dart`, `packages/agent_kanban/lib/src/prompts/kanban_prompts.dart`, `packages/agent_kanban/lib/src/runner/board_implementation_runner.dart`
     - WP-2（REQ-02 / `[D-002]`）: `packages/agent_drivers/lib/src/fs/fs_own_session_io_spill_reader.dart`（新規）, `packages/agent_drivers/lib/src/fs/fs_syscalls.dart`, `packages/agent_drivers/lib/src/fs/fs_search_ops.dart`, `packages/agent_drivers/lib/src/fs/host_fs_driver.dart`, `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`
     - WP-3（REQ-03 / `[D-003]`）: テストファイルのみ（下記「3. テスト資産・fixture」参照）
     - 非変更境界（維持確認対象）: `packages/agent_kernel/**`（変更なし）、`packages/*/pubspec.yaml`（14 パッケージ DAG 境界維持）
   - 特定・照合方法: `jj status` / `jj log -r @-` / `jj diff` による VCS リビジョンおよび作業ツリー差分の read-only 確認。

3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（全 14 パッケージ）
   - 期待件数・出所 / 確認件数（受け入れ対象版 `qwzoqxrstlto` / `b6d013003168` 時点で実測）: 全 **250** テストファイル（基準 **247** 件 + 新規 **3** 件）
     - `agent_acp`: 44, `agent_conference`: 4, `agent_decision`: 2, `agent_domain`: 4, `agent_drivers`: 55（+1）, `agent_growth`: 7, `agent_kanban`: 34（+1）, `agent_kernel`: 30, `agent_mcp_hub`: 3, `agent_observer`: 2, `agent_runtime`: 36（+1）, `agent_shared_board`: 2, `agent_wire`: 7, `agent_workbench`: 20
   - 対象参照: 受け入れ対象版 `qwzoqxrstlto` / `b6d013003168` の上記テスト資産一式（基準 `0639a05c256e` に WP-1 新規 `packages/agent_kanban/test/board_resume_rebase_test.dart`、WP-2 新規 `packages/agent_drivers/test/own_session_io_spill_fs_test.dart`・`packages/agent_runtime/test/own_session_io_spill_runtime_test.dart` を追加し、WP-3 で既存 5 テストファイルへ `LlmEnvLoader` 隔離を適用済み）
   - 特記事項:
     - リポジトリルートに `.agent_os/.env` が存在しうるため、REQ-03 の検証では API キー環境変数（`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `OLLAMA_API_KEY`, `NOUS_API_KEY`, `OPENCODE_GO_API_KEY`, `OPENAI_COMPAT_API_KEY`）を空にしたうえで、対象 5 テストすべてに `LlmEnvLoader(processEnvironment: ..., currentDirectoryPath: <tempDir>)` を注入してホスト環境およびリポジトリ `.agent_os/.env` の双方から隔離する。
     - 外部 LLM API への実疎通は行わず、すべてモックドライバ・一時 `jj` リポジトリを使用する。

4. **採取・突合手段と結果**:
   - 使用手段: PowerShell 標準コマンドレット（`Get-ChildItem`, `Select-String`）、`jj status` / `jj log` / `jj diff`、および `mise exec -- dart test`（任意 ID 生成スクリプトは不使用）
   - 機械IDを使わない理由と代替照合方法: 単一 Jujutsu 管理リポジトリ内のコード・テスト変更であり、VCS commit/change ID と `jj diff`・ファイル一覧カウントによる read-only 照合で十分かつ再現性が高いため。
   - 照合結果（最終・受け入れ完了時点）:
     - 計画時ベースライン（`0639a05c256e`、テスト資産 247 件・影響棚卸し・要隔離 5 ファイル）: `照合済み（一致）`
     - 実装後成果版（`qwzoqxrstlto` / `b6d013003168`、差分 23 ファイル・テスト資産 250 件・非変更境界 `agent_kernel` / `pubspec.yaml`）: `照合済み（一致）`（`fm-dev-acceptance` `8ac200b9-6bd5-40b7-96e4-dda5127452b1` による独立照合、および `fm-dev-release` による最終再確認で一致）

5. **変更履歴（ready以降）**:
   - `2026-12-31`: 計画 `ready` 初期宣言作成（基準 `0639a05c256e`、テスト資産 247 件）。
   - `2026-12-31`: WP-1〜WP-3 実装完了（新規テスト 3 件追加で計 250 件、`packages/*/test` 要隔離 5 ファイル対応）→ `fm-dev-tester` 独立検証（`5142b99f-fa88-4bae-9672-4cffff17b470`, `@` `66d98d1c07aa`）→ `fm-dev-acceptance` 独立受け入れ（`8ac200b9-6bd5-40b7-96e4-dda5127452b1`, `@` `qwzoqxrstlto` / `b6d013003168`、全 3 REQ `pass`・テスト資産 250 件照合一致）→ `fm-dev-release` にて本宣言を最終化。
