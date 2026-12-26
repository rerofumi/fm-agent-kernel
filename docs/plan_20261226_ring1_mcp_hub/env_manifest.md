# 環境宣言（Environment Manifest）— Step 2-2: `agent_mcp_hub`

本ファイルは、`docs/plan_20261226_ring1_mcp_hub/` の計画・実装・試験・独立受け入れの各担当が同一の成果版およびテスト資産を指していることを確認するための基準宣言である（`document-roles.md`「環境宣言」準拠）。

---

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: Windows 11 (64-bit) / PowerShell (`pwsh`)
   - Dart SDK: `3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
   - mise: `2026.12.15 windows-x64 (2026-12-21)`
   - 注記: サンドボックス内では `jj --version` が `C:\Users\rero2\AppData\Roaming\jj\...` へのアクセス拒否（`os error 5`）となるため、計画時の版特定は Git VCS 参照（`git rev-parse HEAD` / `git status`）を使用する。

2. **対象ソース版・成果物（計画時ベースライン `r1`）**:
   - 対象参照: Git commit `092e7fdf8b787507c2e143afd939a0ad35d5ac4d`（短縮 `092e7fd`、Step 2-1 `agent_conference` 完了・12 パッケージ構成）
   - 対象範囲:
     - リポジトリルート `e:/programming/AI_generative/fm-agent-kernel` 配下の `packages/**`, `pubspec.yaml`, `mise.toml`, `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`, `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`
     - **変更禁止領域（不変条件）**: `packages/agent_kernel/**`（`git diff 092e7fd -- packages/agent_kernel/` が空であること）
     - 計画文書集合（本プラン作成物）: `docs/plan_20261226_ring1_mcp_hub/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_wire_drivers_and_core_cleanup,42_spec_mcp_hub_service_and_security,42_spec_rpc_cli_profiles_and_purity,50_review_notes,60_review_packet,90_status,env_manifest}.md`
     - 更新済み cheatsheet: `docs/cheatsheet/mcp_and_supervisor_signals.md`（§1.5 追記・§3 未確認事項 1 解消）、`docs/cheatsheet/index.md`
   - 既存 3 AOT `.exe` ベースライン（計画開始時点 `092e7fd`）:
     - `build/agent_os_daemon.exe`: `13,876,224` bytes / SHA-256 `2E30DE3EF4843CE660ED6DA730E2D05B82D8B5067A8C669BCE6D8EF585818EF2`
     - `build/acp_cli_client.exe`: `8,297,472` bytes / SHA-256 `7CA8E31AF9994D6A712C72260FBB2965B45A97D9DBC5B5EB256B2675C1A9A518`
     - `build/acp_kanban_app.exe`: `8,128,512` bytes / SHA-256 `0DBDFFE012E2A37810BE9752E683D1C74D99F23C343458AB26F76A65509D124C`
   - 特定・照合方法: `git rev-parse HEAD`・`git status --short`・`git diff 092e7fd -- packages/agent_kernel/`・`Get-FileHash -Algorithm SHA256` による独立照合。

3. **テスト資産・fixture**:
   - 対象範囲: `packages/**/test/**/*_test.dart` および `packages/agent_drivers/test/fixtures/mock_stdio_mcp_server.dart` 等の既存 fixture 群
   - 期待件数・出所 / 確認件数: 計画開始時点（`092e7fd`）全 12 パッケージ **`226`** テストファイル（`Get-ChildItem -Path packages -Recurse -Filter *_test.dart` 実測一致）。本プラン実装完了後は新規 5 テストファイル（`streamable_http_mcp_transport_test.dart`, `mcp_hub_broker_lifecycle_test.dart`, `mcp_hub_config_acl_and_quarantine_test.dart`, `mcp_hub_progressive_disclosure_and_service_test.dart`, `mcp_hub_service_integration_test.dart`）を追加し、13 パッケージ **`231`** テストファイルとなる見込み。
   - 対象参照: Git commit `092e7fdf8b787507c2e143afd939a0ad35d5ac4d` の `packages/**/test/**`
   - 特記事項: モック `stdio` MCP サーバー（`mock_stdio_mcp_server.dart`）およびローカル `dart:io` `HttpServer` モック Streamable HTTP サーバーはテストコード内のみに隔離し、本番 CLI・バイナリにはテスト専用バックドアや SSRF 緩和フラグを一切追加しない（`E3-5`）。

4. **採取・突合手段と結果**:
   - 使用手段: Git 標準ツール（`git rev-parse`, `git status`）および PowerShell 標準コマンド（`Get-ChildItem`, `Get-FileHash`）。専用 Python 同一性スクリプトは不使用。
   - 機械IDを使わない理由: 本リポジトリは Git commit ハッシュと PowerShell `Get-FileHash -Algorithm SHA256` により、追加ツール依存なく独立再採取・完全照合が可能なため。
   - 照合結果（計画時 `r1`）:
     - `git HEAD` = `092e7fdf8b787507c2e143afd939a0ad35d5ac4d`: **照合済み（一致）**
     - 既存 12 パッケージ `*_test.dart` 件数 = `226`: **照合済み（一致）**
     - 既存 3 AOT `.exe` サイズおよび SHA-256: **照合済み（一致）**
     - 実行環境 OS / SDK バージョン: **自己申告のみ（`dart --version` / `mise --version` 出力確認済み）**

5. **変更履歴（`ready` 以降）**:
   - `2026-12-26` / `implement` (`WP-1A`〜`WP-4A`) / 計画版 `r1` の全コード実装（13 パッケージ・コア 43 syscall・ACP 42 記述子・フル 64 RPC・テストファイル **231** 件［新規 5 本追加］）および `mise run build` による 3 AOT `.exe` 再生成完了 / 再確認範囲: 全 13 pkg `dart analyze` = 0、`web:check` OK、`stage3_architecture_and_purity_test.dart` 10/10 合格、全 13 pkg `dart test --concurrency=4` +1417/1417 合格、クリーン `PATH` 3 `.exe` 実観測、Ring 0 差分 0 行 / 成果物 SHA-256:
     - `build/agent_os_daemon.exe`: `14,103,040` bytes / SHA-256 `B45467C769215ADC1F1F20616FFA04C2804F1D0CC8432064F23AB152AEBDBB6E`
     - `build/acp_cli_client.exe`: `8,335,872` bytes / SHA-256 `7B109924FD1494DF6C65CEB4609317F7776010224CC98215302D7E0E3B99DFB7`
     - `build/acp_kanban_app.exe`: `8,130,048` bytes / SHA-256 `548C6B6C0042CE92D1F6DF23542A36B78DBECE9E9DB9D7E60EB002AD9BC680BE`
   - `2026-12-26` / 独立受け入れ `ACC-01`（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1`） / Read-Only 独立再採取・照合完了: `git HEAD`・Ring 0 差分 0 行・`sys_mcp_*` 0 件・3 `.exe` サイズ＆SHA-256・テストファイル総数 231 件・Dart/mise 版すべて **照合済み（一致）**、`REQ-01`〜`REQ-09` 全 9 件 **`pass`**（`Critical: 0 / Must-fix: 0 / Suggest: 1`）。
