# 環境宣言（Environment Manifest）— `plan_20261226_ring1_decision`

1. **実行環境（自己申告）**:
   - OS / Shell: `Windows 11 / PowerShell (pwsh)`
   - Dart SDK: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
   - タスクランナー: `mise 2026.12.15 windows-x64 (2026-12-21)`
2. **対象ソース版・成果物**:
   - 対象参照: 基準ソース版 `git HEAD 41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21`）。初回計画 `r1`（`ready`）時点では `packages/**`・`build/**`・`pubspec.*`・`mise.toml` への変更は **0 件**（未コミット変更は `docs/cheatsheet/{llm_decisions_api,index,link}.md`、`docs/plan_index.md`、`docs/plan_20261226_ring1_decision/**` の文書のみ）。
   - 対象範囲:
     - リポジトリルート `E:\programming\AI_generative\fm-agent-kernel` 配下の既存 13 パッケージ ＋ 本プランで新設する 14 パッケージ目 `packages/agent_decision/`（計 14 パッケージ；**Ring 0 `packages/agent_kernel/**` は全工程を通じて差分 0 行を厳守**）
     - As-Built 同期対象の現行 5 文書 `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` および技術調査資料 `docs/cheatsheet/llm_decisions_api.md`
     - 単体 AOT 3 バイナリ `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`
   - 基準 3 バイナリ SHA-256（計画開始時点ベースライン `41491cc` 実測値）:
     - `build/agent_os_daemon.exe`: `8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E`
     - `build/acp_cli_client.exe`: `AAB315FB35F44B510148D075B0B9B23D691987A8E0BC70A59C88BD9A05430C03`
     - `build/acp_kanban_app.exe`: `548C6B6C0042CE92D1F6DF23542A36B78DBECE9E9DB9D7E60EB002AD9BC680BE`
   - 特定・照合方法: `git rev-parse HEAD`・`git status --short`・`git diff 41491cc -- packages/agent_kernel/` および `Get-FileHash -Algorithm SHA256` による read-only 独立照合
3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（計画開始時 13 パッケージ横断 → 実装後 14 パッケージ横断）
   - 期待件数・出所 / 確認件数: 基準版 `41491cc` 時点 **234 テストファイル**（実測確認済み） → 実装完了後 **239 テストファイル見込み**（新規 5 ファイル: `packages/agent_drivers/test/decision_models_config_and_catalog_test.dart`, `packages/agent_drivers/test/decision_driver_multi_provider_test.dart`, `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart`, `packages/agent_decision/test/decision_security_acl_and_quota_test.dart`, `packages/agent_acp/test/decision_service_integration_test.dart` ＋ 既存テスト拡張 16 ファイル）
   - 対象参照: 基準版 `git HEAD 41491cc` の既存テスト資産一式
   - 特記事項: 全 6 対応プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat` 2 方言）の Wire 往復およびタイムアウト／5xx／429 異常注入は、Dart 標準 `dart:io` のローカル `HttpServer` ループバックモックと隔離一時ディレクトリで完全決定論的に検証する。外部商用 Decisions API への実通信・専用 API キー・ローカル GPU 実機モデルは必須検証から分離されており不要（`EX` = 0 件）。
4. **採取・突合手段と結果**:
   - 使用手段: Colocated Git（`git rev-parse HEAD`, `git status --short`, `git diff`；サンドボックス外 `%APPDATA%\jj` を参照する `jj` CLI の代わりに同一リポジトリの `git` を使用）・PowerShell 標準コマンド（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）・`dart --version`・`mise --version`
   - 機械IDを使わない場合: Python 等の任意機械 ID 生成スクリプトは使用せず、Git commit SHA（`41491cc`）・未コミット差分の範囲（特に `packages/agent_kernel/` 差分 0 行）・`*_test.dart` 総件数・`build/*.exe` 3 本の SHA-256 を、独立レビュアーおよび受入担当が read-only で独立再採取して照合する
   - 照合結果（`plan` 策定時点）: `Lv.2 plan leader` にて `git HEAD 41491cc`、`packages/` 変更 0 件、既存テストファイル `234` 件、基準 3 `.exe` SHA-256、Dart `3.14.1` / `mise 2026.12.15` を実測確認済み（実装後の `WP-5A` および `fm-dev-acceptance` で再ビルド後成果物と read-only 独立突合を実施する）
5. **変更履歴（ready 以降）**:
   - `2026-12-27` / `WP-1A`〜`WP-5B`（Gate G1〜G6）実装・再ビルド・検証完了 / 初回計画版 `r1`（基準 `git HEAD 41491cc`）に基づく全 10 WP 完了および 3 AOT `.exe` 再ビルド（`WP-5A`）・As-Built 現行 5 文書同期（`WP-5B`） / 独立受け入れ（`fm-dev-acceptance`）にて `REQ-01`〜`REQ-09` 全 9 件を独立照合 / 採取済み実測値:
     - 基準 `git HEAD`: `41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21`）＋ 未コミット実装差分（新規 20 件＋既存編集 50 件＋`pubspec.lock`＋`build/*.exe` 3 本、`git diff 41491cc -- packages/agent_kernel/` = **0 行**）
     - 最終テスト資産件数: **239** テストファイル（14 パッケージ横断、`dart test --concurrency=4` 1,491 件＋`stage3_architecture_and_purity_test.dart` 10/10 ＝ 全 1,492 テスト合格）
     - 再ビルド後 3 `.exe` SHA-256（`mise run build` 終了コード 0、`WP-5B` 後も無変更保持）:
       - `build/agent_os_daemon.exe`: `A9FEDA8B19484BE49D1D2655B6FE81AE9DBD21075DD2BC738F49602D28CF342E`（`14,447,104` bytes）
       - `build/acp_cli_client.exe`: `0D323AEC006229A766CB2C8304CBFA2AB0B503185F97989CF35CC152AAA94304`（`8,395,776` bytes）
       - `build/acp_kanban_app.exe`: `C713F8516666786FB310D151B415D42F7873FCEEDEFA1B33605CFD83D5FD8619`（`8,130,560` bytes）
