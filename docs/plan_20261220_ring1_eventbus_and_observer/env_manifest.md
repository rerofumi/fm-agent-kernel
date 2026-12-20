# 環境宣言（Environment Manifest）

- **対象プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`（`tier: Full`, 計画版 `r1`）
- **作成時点**: 2026-12-20（計画策定 `PT-04`）

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告・`WP-4A` 実測照合済み）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell (pwsh)`
   - 実測ツールチェーン（2026-12-20 `WP-4A` 確認）:
     - `dart --version`: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
     - `jj --version`: `jj 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412`
     - `mise --version`: `2026.12.6 windows-x64 (2026-12-09)`
     - ローカル Ollama（`WP-3C` 実測環境）: `http://127.0.0.1:11434` / `gemma4:12b` (`Q4_K_M`, `11.9B`, `llamacpp`, `context_length: 131072`)
2. **対象ソース版・成果物**:
   - 基準参照: Git `HEAD` commit **`cfbaba5`**（リポジトリルート `e:/programming/AI_generative/fm-agent-kernel`）
   - 実装対象版: `cfbaba5` + Step 3 実装済み作業ツリー（`WP-1`〜`WP-4B` 全完了、未コミット差分）
   - 3 単体 AOT バイナリ成果物（`WP-4A` `mise run build` 採取、`WP-4B` 後も無変更）:
     - `build/agent_os_daemon.exe`: `13629440` bytes / SHA-256 `83BBDA1328DB2D9D6C891DE3CEBFD10877BEB35C837E06BBDA7AA5587654EEF6`
     - `build/acp_cli_client.exe`: `8294400` bytes / SHA-256 `A2F94FD4E1A4B33268F2047A481266AF25AE3A3C3839AD43014E39B469B04041`
     - `build/acp_kanban_app.exe`: `8108032` bytes / SHA-256 `75EB11DA9222DDBBCB598039A2BA713F91DD8DE0347BD5CA9FB0FC11AD1E83ED`
   - 対象範囲:
     - 計画文書一式: `docs/plan_20261220_ring1_eventbus_and_observer/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_eventbus_and_publishers,42_spec_observer_and_benchmarks,50_review_notes,60_review_packet,90_status,env_manifest}.md`
     - 実装・文書変更済み範囲: `packages/agent_runtime/`, `packages/agent_kanban/`, `packages/agent_shared_board/`, `packages/agent_observer/`（新規）, `packages/agent_acp/`, ルート `pubspec.yaml`, `mise.toml`, `docs/cheatsheet/{ring1_tool_exposure_benchmarks,index}.md`, `docs/{service_architect,architect,ref_kernel,ref_cli}.md`
     - **変更禁止領域（不変条件）**: `packages/agent_kernel/**`（`git diff cfbaba5 -- packages/agent_kernel/` 空・差分 0 行を確認済み）
   - 特定・照合方法: Git commit ハッシュ `cfbaba5` に対する `git status --short` / `git diff cfbaba5 -- packages/agent_kernel/`、3 `.exe` の SHA-256、および各ファイルの実内容比較
3. **テスト資産・fixture**:
   - 対象範囲:
     - 全 10 パッケージテスト資産: `packages/*/test/**/*_test.dart`
     - 新規追加テスト資産: `packages/agent_runtime/test/{system_event_bus,event_bus_core_publishers}_test.dart`, `packages/agent_kanban/test/kanban_system_event_bus_test.dart`, `packages/agent_observer/test/{observer_system_service,exposure_benchmark_analyzer}_test.dart`, `packages/agent_acp/test/observer_integration_test.dart`
   - 期待件数・出所 / 確認件数: 全 10 パッケージ総テスト件数 **1289 件**（`WP-4A` 確認：`mise run check` 並列 1287/1289 合格＋並列負荷 30s timeout 2 件を `dart test -j 1` 逐次 22/22 合格確認済み、`stage3_architecture_and_purity_test.dart` 10/10 合格）
   - 対象参照: `cfbaba5` + 作業ツリー差分
   - 特記事項:
     - `REQ-05` の実 LLM 計測はローカル Ollama `gemma4:12b` で実測 **`E2`** 完了（`docs/cheatsheet/ring1_tool_exposure_benchmarks.md`）。決定論的 JSONL fixture による `exposure_benchmark_analyzer_test.dart`（`E1` 3/3 pass）と併せて両立。
     - 故障注入モック（例外送出購読者・失敗 `AuditLogSink`）は各単体テスト内に隔離済み（`E3-5` 維持）。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git status --short`, `git diff cfbaba5 -- packages/agent_kernel/`）、`Get-FileHash -Algorithm SHA256`、`mise run build` / `mise run check` / `dart test`、read-only ファイル実読解（任意機械 ID スクリプト不使用）
   - 機械 ID を使わない理由と代替照合方法: 基準 commit `cfbaba5`＋作業ツリー差分＋3 `.exe` SHA-256 で一意に特定できるため。独立 `fm-dev-acceptance` が read-only で独立再採取・照合する。
   - 照合結果:
     - 基準 commit `cfbaba5`・Ring 0 差分 0 行: **照合済み（一致）**
     - 3 `.exe` バイト数＆SHA-256・全 10 pkg 1289 テスト・`stage3_*` 10/10・クリーン `PATH` 観測: **照合済み（一致）**
     - As-Built 文書 4 本・`docs/cheatsheet/` 2 本: **照合済み（一致）**
5. **変更履歴（`ready` 以降）**:
   - `2026-12-20` / `WP-1`〜`WP-4B` 実装完了・ツール実測値・全 10 pkg 1289 テスト・3 `.exe` SHA-256・`gemma4:12b` `E2` 実測結果を反映 / 実装完了に伴う受け入れ対象版固定 / 独立 `fm-dev-acceptance` にて全 `REQ-01`〜`REQ-08` を独立照合予定
