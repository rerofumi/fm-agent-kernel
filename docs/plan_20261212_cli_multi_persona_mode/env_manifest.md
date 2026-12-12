# 環境宣言（Environment Manifest）— `plan_20261212_cli_multi_persona_mode`

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell`
   - ツールチェーン管理: `mise 2026.12.6`（`mise.toml` による Dart SDK `3.14.1` (`windows_x64`) / タスク管理、`jj` ワークスペース連携）

2. **対象ソース版・成果物**:
   - **対象参照**:
     - **基準製品ソース版（計画 `ready` 時点）**: Git HEAD commit `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`（開始時 `packages/**`, `pubspec.yaml`, `mise.toml` 未コミット変更 `0` 件）
     - **受け入れ対象版（`ACC-01` 確定・`REL-01` 照合版）**: 基準 Git HEAD `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` + `WP-1`〜`WP-5` 未コミット差分 **23 ファイル**（製品 `.dart` 12 ファイル［変更 8・新規 4］＋現行文書 5 ファイル［変更 4・新規 1］＋新規テスト 6 ファイル。`pubspec.yaml` / `packages/*/pubspec.yaml` / `packages/agent_acp/lib/agent_acp.dart` 無変更）
       - 製品 `.dart`（12 ファイル）:
         - 変更（8）: `packages/agent_wire/lib/agent_wire.dart`, `packages/agent_wire/lib/src/shared_daemon_launcher.dart`, `packages/agent_workbench/lib/src/kanban_cli_runner.dart`, `packages/agent_acp/lib/src/acp_server.dart`, `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`, `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`, `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`, `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`
         - 新規（4）: `packages/agent_wire/lib/src/workspace_mode_resolver.dart`, `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`, `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`, `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`
       - 現行文書（5 ファイル）:
         - 変更（4）: `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/index.md`
         - 新規（1）: `docs/cheatsheet/shared_board_cli_ops.md`
       - 新規テスト（6 ファイル）:
         - `packages/agent_wire/test/workspace_mode_resolver_test.dart`, `packages/agent_acp/test/cli_state_and_server_resume_test.dart`, `packages/agent_acp/test/cli_personas_history_workspace_test.dart`, `packages/agent_acp/test/cli_kanban_and_shared_board_test.dart`, `packages/agent_acp/test/cli_mode_and_routing_test.dart`, `packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart`
     - **再ビルド済み単体 AOT 3 バイナリ（`mise run build` 生成物、`WP-6` / `ACC-01` / `REL-01` 照合一致）**:
       | バイナリ | 生成日時 | サイズ | SHA-256 |
       | :--- | :--- | ---: | :--- |
       | `build/acp_cli_client.exe` | `2026-12-12 16:55:28 +09:00` | `7,991,296 bytes` | `fdb575b1aa7b9c05ec52102135c76d0ab92e5c63d7cc5172b5411c885c9ba5c3` |
       | `build/acp_kanban_app.exe` | `2026-12-12 16:55:26 +09:00` | `7,884,288 bytes` | `82dedf33ced6e1294456de834bbf4f051493c38dcb20ba95134af33a44d7e0bc` |
       | `build/agent_os_daemon.exe` | `2026-12-12 16:55:33 +09:00` | `12,551,680 bytes` | `ec23961f9c203fca0827ebdc3d218c0614f2d8a022bdf4985a4d602d274ffd95` |
     - **統合検証証跡レポート**:
       - `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md`: `65831675fc5f8cd9fbf9a863416538930a2787f57529138831abc99fa7938cfb` (18,818 bytes)
     - **採用計画版 `r1`（`ready` 確定版）計画文書一式（`docs/plan_20261212_cli_multi_persona_mode/` 配下 11 ファイル、SHA-256 記録）**:
       - `00_memo.md`: `74a3076870dbfa1560e920c59c004457483013b98038206436fe19186b4c33b1` (6,678 bytes)
       - `10_claim.md`: `2098169ea8470fa4c024b9574a47583e5cf5debf76dab4f4e3736e8c8f3d7437` (21,982 bytes)
       - `20_app_requirement.md`: `74bf907177ee93db8056e5f953e282ada8606a14177f9b4a3c67ada4adae7545` (19,441 bytes)
       - `30_requirement.md`: `6088100bf52048af2c421fb380a4e5bb97cea5a6f384ff7adcef0a8d98ee898f` (50,833 bytes)
       - `40_specification.md`: `b167b30543fd266a57ccf630f747e329ae557c183d4e363c3d041418cc332a7a` (14,765 bytes)
       - `41_work_packages.md`: `dc8e72184a1f8b2ac82e4b455dbb55df78bb2382df18fee41c7f8d94e5c29d2f` (72,987 bytes)
       - `42_spec_bot_board_kanban_commands.md`: `fc687d454f2f181b43f0b3d8866ee7a4a7706151918f43ea8372900069291fcb` (36,223 bytes)
       - `42_spec_cli_foundation_and_docs.md`: `19ad94a15721b86f9521f1c9908fb87d25b447c367d21f0b7207daabbadcf137` (28,004 bytes)
       - `42_spec_mode_and_session_routing.md`: `93ee8dfa63f58d56531394c5fd13034d1b118e006bf428dc79a0909660f25285` (39,949 bytes)
       - `50_review_notes.md`: `62129be1da03cfe04a9b141baeb56cd086a7d3cf650f6cc621b0f36b9832539b` (25,858 bytes)
       - `60_review_packet.md`: `3d2c4b9701abf31748e28ccec541f7fc24851fdecdd03b44ae3d4fab00897233` (12,510 bytes)
   - **対象範囲**:
     - リポジトリルート `e:\programming\AI_generative\fm-agent-kernel` を起点とする 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、ルート設定・現行文書（`pubspec.yaml`, `mise.toml`, `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/`）、生成実行バイナリ（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）、および本プランディレクトリ `docs/plan_20261212_cli_multi_persona_mode/`。
   - **特定・照合方法**:
     - VCS 参照（`git rev-parse HEAD` と `git status --short` / `git diff`）による基準版・23 ファイル差分集合の確認、ならびに PowerShell 標準 `Get-FileHash -Algorithm SHA256` による計画文書 `r1`・`55_verification_report.md`・AOT 3 バイナリのハッシュ照合。

3. **テスト資産・fixture**:
   - **対象範囲**: リポジトリルート起点 `packages/*/test/*_test.dart`（全 7 パッケージのテストスイート）および `packages/agent_workbench/web/**`（埋め込み対象 Web アセット厳密 10 ファイル）。
   - **期待件数・出所 / 確認件数**:
     - 計画 `ready` 時点（Git HEAD `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`）の既存 `*_test.dart` ファイル数: **`119` 件**
     - 完了・受け入れ時点（`WP-6` / `ACC-01` / `REL-01`）の `*_test.dart` ファイル数: **`125` 件**（確認件数 `125` 件＝既存 `119` 件非破壊維持＋新規 `6` 件追加、削除・変更・skip なし）
       - 内訳: `agent_acp` 22（新規 5）、`agent_domain` 4、`agent_drivers` 36、`agent_kernel` 21、`agent_runtime` 30、`agent_wire` 3（新規 1）、`agent_workbench` 9
     - 埋め込み対象 `packages/agent_workbench/web/` ソースファイル数: **`10` 件**（確認件数 `10` 件、`embed_web_assets.dart --check` 一致確認済み）
     - 自動テスト実行実績:
       - `WP-6`（`55_verification_report.md:"WP6-E1-ALL-TESTS"`）: 全 7 パッケージ 125 ファイル `--concurrency=4` 一括実行 **`+830` pass / 0 fail / 0 skip**（`exitCode=0`）
       - `ACC-01`（独立受け入れ再確認）: 対象 34 テストファイル **`+197` pass / 0 fail / 0 skip**
   - **対象参照**: Git commit `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` 収録の既存 119 テストファイルおよび `packages/agent_workbench/web/**`（10 件）＋本プラン新規テスト 6 ファイル。
   - **特記事項**:
     - 外部有償クラウド LLM API へのライブ課金通信は **0 回**。テストおよび `WP-6` 実機観測（`E2`：形態 A `dart run` / 形態 B クリーン `PATH` 単体 `build/acp_cli_client.exe`）はすべてインメモリフェイクドライバ・ローカルループバック決定論的 HTTP モック（`127.0.0.1`）で分離実行し、`.planworks/` 配下の一時リポジトリ・フィクスチャは観測完了後に全削除済み（残留 `0` 件）。

4. **採取・突合手段と結果**:
   - **使用手段**: Git CLI（`git rev-parse HEAD`, `git status --short`, `git diff --name-only`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`, `Test-Path`）。外部 Python ID 生成スクリプトは不使用。
   - **機械IDを使わない場合 / 標準ハッシュ併用**:
     - 同梱 Python スクリプトに依存せず、どの担当役も標準 VCS 参照とファイル単位 SHA-256（`Get-FileHash -Algorithm SHA256`）および read-only 内容確認で独立に同一性を検証できる方式を採用。
   - **照合結果**:
     - OS / シェルおよびツールチェーン版（§1）: **自己申告のみ（未照合）**（※`dart analyze` / `dart test` / `mise run build` の実コマンド成功は `55_verification_report.md` および `ACC-01` で観測済み）
     - 基準 Git HEAD `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`＋`WP-1`〜`WP-5` 差分集合（23 ファイル＋計画管理ファイルのみ、想定外・一時ファイル `0` 件）: **照合済み（一致：`WP-6`・`ACC-01`・`REL-01`）**
     - テスト資産件数 `119` → `125` 件および `packages/agent_workbench/web/**` `10` 件: **照合済み（一致：`WP-6`・`ACC-01`・`REL-01`）**
     - 再ビルド済み AOT 3 `.exe`（`acp_cli_client.exe`, `acp_kanban_app.exe`, `agent_os_daemon.exe`）の実在・サイズ・SHA-256: **照合済み（一致：`WP-6`・`ACC-01`・`REL-01`）**
     - `55_verification_report.md` 証跡アンカー（`WP6-E1-*`, `WP6-E2-*`, `WP6-E3-*`）および独立受け入れ判定 `ACC-01`（`REQ-01`〜`REQ-08` 全 8 件 `pass`、`Critical / Must-fix / Suggest: 0`）: **照合済み（一致：`ACC-01`・`REL-01`）**
     - 現行 5 文書（`README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/shared_board_cli_ops.md`, `docs/cheatsheet/index.md`）の実在・相対リンク 0 破損および `.planworks/` 残留 `0` 件: **照合済み（一致：`REL-01`）**

5. **変更履歴（ready 以降）**:
   - `2026-12-12` / 初回計画 `ready`（計画版 `r1`）確定 / `PT-01`〜`PT-04` 完了に伴い基準ソース版・計画文書 SHA-256・テスト資産初期件数（119 件）を記録 / 再確認範囲: なし / 影響を受ける試験結果: なし。
   - `2026-12-12` / `WP-1`〜`WP-5` 実装・文書反映完了 / `REQ-01`〜`REQ-08`（`D-1601`〜`D-1616`）の製品コード 12 ファイル・新規テスト 6 ファイル（計 125 件）・現行文書 5 ファイル（計 23 ファイル差分）を作成 / 再確認範囲: 全 7 パッケージ解析・AOT 3 `.exe` 再ビルド・全 125 テスト・2 形態 `E2`・`E3` 文書照合 / 影響を受ける試験結果: 全件を `WP-6` で新規実行・再検証。
   - `2026-12-12` / `WP-6` 統合検証・AOT 3 `.exe` 再ビルド完了 / `55_verification_report.md` を作成（`web:check` OK、`dart analyze` 0 issues、AOT 3 `.exe` 再生成、全 125 テスト `--concurrency=4` 一括 `+830` pass、形態 A/B `E2` 全シナリオ観測成功、`.planworks/` 清掃完了） / 再確認範囲: 独立受け入れ判定 `ACC-01` / 影響を受ける試験結果: なし（最新成果版に対する証跡確定）。
   - `2026-12-12` / `ACC-01` 独立受け入れ判定完了 / `fm-dev-acceptance` による環境宣言・3 `.exe` SHA-256・`web:check`・`dart analyze`・対象 34 テストファイル `+197` pass・5 文書照合の独立検証の結果、`REQ-01`〜`REQ-08` 全 8 件 `pass` 確定（`Critical / Must-fix / Suggest: 0`） / 再確認範囲: なし / 影響を受ける試験結果: なし。
   - `2026-12-12` / `REL-01` 完了処理・引き渡し準備（`env_manifest.md` 最新化） / `fm-dev-release` が受け入れ対象版（`aa53cbd0`＋23 ファイル差分、テスト `119 -> 125` 件、AOT 3 `.exe` メタデータ・SHA-256、`55_verification_report.md` 参照、`ACC-01` 一致結果）を本ファイルへ反映し、現行 5 文書リンク・3 `.exe` 実在・`.planworks/` 0 件・`git status --short` 整合を確認 / 再確認範囲: なし（`env_manifest.md` 管理記録更新のみ、製品コード・テスト・バイナリ・仕様文書への変更なし） / 影響を受ける試験結果: なし。
