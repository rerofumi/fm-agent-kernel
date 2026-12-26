# 環境宣言（Environment Manifest）— `plan_20261226_ring1_hook_v2`

1. **実行環境（自己申告）**:
   - OS / Shell: `Windows 11 / PowerShell (pwsh)`
   - Dart SDK: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
   - タスクランナー: `mise 2026.12.15 windows-x64 (2026-12-21)`
2. **対象ソース版・成果物**:
   - 対象参照: 基準ソース版 `git HEAD 4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`）＋ `WP-01`〜`WP-04` 未コミット実装差分（実装 10 本・テスト拡張 2 本・新規テスト 3 本）＋ `WP-06` As-Built 3 文書差分
   - 対象範囲: リポジトリルート `E:\programming\AI_generative\fm-agent-kernel` 配下の全 13 パッケージ（主に `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_runtime/`, 検証対象 `packages/agent_acp/`）、現行文書 `docs/{service_architect,architect,ref_kernel}.md`、および単体 AOT 3 バイナリ `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`
   - 基準 3 バイナリ SHA-256（変更前ベースライン `4507572` 時点）:
     - `build/agent_os_daemon.exe`: `B45467C769215ADC1F1F20616FFA04C2804F1D0CC8432064F23AB152AEBDBB6E`
     - `build/acp_cli_client.exe`: `7B109924FD1494DF6C65CEB4609317F7776010224CC98215302D7E0E3B99DFB7`
     - `build/acp_kanban_app.exe`: `548C6B6C0042CE92D1F6DF23542A36B78DBECE9E9DB9D7E60EB002AD9BC680BE`
   - 再ビルド後 3 バイナリ SHA-256（`WP-05` `mise run build` 時点）:
     - `build/agent_os_daemon.exe`: `8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E`（更新）
     - `build/acp_cli_client.exe`: `AAB315FB35F44B510148D075B0B9B23D691987A8E0BC70A59C88BD9A05430C03`（更新）
     - `build/acp_kanban_app.exe`: `548C6B6C0042CE92D1F6DF23542A36B78DBECE9E9DB9D7E60EB002AD9BC680BE`（`agent_workbench`/`agent_wire` 無変更のため基準と同一）
   - 特定・照合方法: `git rev-parse HEAD`・`git status -s`・`git diff` および `Get-FileHash -Algorithm SHA256` による独立照合
3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（13 パッケージ横断）
   - 期待件数・出所 / 確認件数: 基準版 `4507572` 時点 **231 テストファイル** → 実装後 **234 テストファイル**（新規 3 ファイル: `packages/agent_kernel/test/hook_v2_contracts_test.dart`, `packages/agent_drivers/test/llm_hook_v2_resilience_test.dart`, `packages/agent_runtime/test/ring1_hook_v2_integration_test.dart`）。全 13 パッケージ自動テスト総数 **`+1440/1440` 全件合格**（`dart test --concurrency=4`）
   - 対象参照: 基準版 `git HEAD 4507572` ＋ 本プラン追加・拡張テスト 5 ファイル
   - 特記事項: テスト用モック Ring 1 サービス 3 種（`mock_tool_assist` / `mock_verification` / `mock_governor`）はテストコード配下に限定し、本番 Composition Root・本番 6 Ring 1 サービス・13 パッケージ構成には一切組み込まない。実 LLM ネットワーク通信・専用外部 API キーは不要（完全ローカル決定論的検証）
4. **採取・突合手段と結果**:
   - 使用手段: VCS（`git rev-parse HEAD`, `git status`, `git diff`）・PowerShell 標準コマンド（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）・`dart --version`・`mise --version`
   - 機械IDを使わない場合: Python 機械 ID 生成スクリプトは使用せず、Git commit SHA・未コミット差分・テストファイル総数・3 `.exe` SHA-256 を受入担当が read-only で独立再採取して照合する
   - 照合結果: `ACC-01`（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db`）にて read-only 独立再採取・照合完了（`git HEAD`・変更ファイル範囲・3 `.exe` SHA-256・234 テストファイル・Dart 3.14.1 / mise 2026.12.15・`.planworks/` 残留 0 件すべて一致）
5. **変更履歴（ready 以降）**:
   - `2026-12-26 / WP-01〜WP-04`: `agent_kernel`（4 実装＋1 新規テスト）・`agent_drivers`（1 実装＋1 新規テスト）・`agent_runtime`（5 実装＋2 拡張テスト＋1 新規統合テスト）を実装し Gate G1〜G3 通過。テストファイル数 `231 → 234`。
   - `2026-12-26 / WP-05 (Gate G4)`: `mise run build` により `agent_os_daemon.exe` / `acp_cli_client.exe` 再ビルド＆3 `.exe` SHA-256 採取完了。`web:check` OK・全 13 pkg `dart analyze` 0 件・`dart test --concurrency=4` `+1440/1440` 合格・`stage3_architecture_and_purity_test.dart` 10/10 合格・SDK 除外クリーン `PATH` 3 `.exe` 実起動回帰（`E2`）すべて合格（既定並列度 `mise run check` では既存 `jj` / `kanban` 負荷テスト 2 件が 30s タイムアウトしたため `--concurrency=4` で全件合格を確認）。
   - `2026-12-26 / WP-06 (Gate G5)`: `fm-dev-release` により As-Built 現行 3 文書（`docs/{ref_kernel,service_architect,architect}.md`）を同期完了（文書のみ `+68/-20`、ソース・`build/` 無変更）。独立受け入れ（`ACC-01`）へ引き渡し。
