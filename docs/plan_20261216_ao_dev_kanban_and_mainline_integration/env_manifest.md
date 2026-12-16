# 環境宣言（Environment Manifest）— `plan_20261216_ao_dev_kanban_and_mainline_integration`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 Pro 64-bit (10.0.26300) / Windows PowerShell 5.1`
   - ツールチェイン: `mise` + `Dart SDK 3.14.1 (stable, windows_x64)`
   - VCS: `Jujutsu (jj) 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412` / `git 2.56.1.windows.2`（colocated リポジトリ）

2. **対象ソース版・成果物**:
   - 対象参照（計画基準版）:
     - Git `HEAD` / `jj @-`: `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`, `main*`）
     - 実装開始基準コミット（`jj @-`）: `110e893a`（`changeId=tqlovyyp`, "kanban task improvement plan"）
   - 対象参照（実装完了・受け入れ対象版）:
     - 作業コピー `jj @`: `pqlzmkrt`（`WP-1`〜`WP-6` + `WP-2b` の全実装変更を保持、`jj commit` 未実施）
     - 単体 AOT 3 バイナリ（`mise run build` 最新ソース生成・SHA-256）:
       - `build/agent_os_daemon.exe`: `13,061,120` bytes / `2026-12-16T13:51:01` / `SHA256 = BD28355F30D76C564F35A90C83908F195E78C62EB2070E67152C93DC392E23EC`
       - `build/acp_cli_client.exe`: `8,112,640` bytes / `2026-12-16T13:30:02` / `SHA256 = 13862E4F1D07BDA4FC4F891F1760E155C93BB5AF71007997AD0EF4449BCAFBDB`
       - `build/acp_kanban_app.exe`: `7,991,808` bytes / `2026-12-16T13:30:01` / `SHA256 = B6E03D3F5433DCABAF8A66D28A084191FE2075E313E834630F5E72C0F5AA150F`
   - 対象範囲:
     - リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` 配下の 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、スキルディレクトリ `misc/skills/{ao-dev-kanban,ao-dev-*}`、現行文書 `docs/{ref_app.md,ref_cli.md,ref_kernel.md,feature.md,plan_index.md}`、設定 `mise.toml`・`pubspec.yaml`、および単体 AOT ビルド成果物 `build/{agent_os_daemon.exe,acp_cli_client.exe,acp_kanban_app.exe}`。
   - 特定・照合方法:
     - `jj log -r "@ | @-"` / `git rev-parse HEAD` による基準コミット確認、および `jj status` / `jj diff` による未コミット変更範囲（計画完了時点では `docs/cheatsheet/{index.md,jj_mainline_card_merge_and_plan_squash.md}`、`docs/plan_20261216_ao_dev_kanban_and_mainline_integration/**`、`docs/plan_index.md` のみで、`packages/**` および `misc/skills/**` の製品変更は `0` 件）の独立照合。

3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（全 7 パッケージ自動テストスイート）および `misc/skills/ao-dev-*/**`（スキル定義資産 8 ディレクトリ：上流 7 本＋`ao-dev-kanban` 1 本）。
   - 期待件数・出所 / 確認件数:
     - 計画開始基準版（`e97dfab651c5261ec5485c395b8645cfd62336c4`）における `packages/**/*_test.dart` 件数: **`138` ファイル**（実測確認済み）。
     - 実装完了版（`WP-1`〜`WP-6` 完了時点）における `packages/**/*_test.dart` 件数: **`150` ファイル**（新規追加テスト 12 ファイルを含む、`mise exec -- dart test -j 4` 全 7 パッケージ 1,005 テストケース pass / 0 fail / 0 skip）。
     - `misc/skills/` 直下スキルディレクトリ件数: **`8` ディレクトリ**（`ao-dev-acceptance`, `ao-dev-explorer`, `ao-dev-framework`, `ao-dev-implement`, `ao-dev-kanban`, `ao-dev-plan`, `ao-dev-reviewer`, `ao-dev-worker`）。
   - 対象参照: 作業コピー `jj @`（`pqlzmkrt`、親 `110e893a`）および上記 AOT 3 `.exe` SHA-256。
   - 特記事項:
     - E1/E2 試験では OS 一時ディレクトリ上の隔離 Colocated `.jj` リポジトリとインメモリ／ローカル決定論的モック LLM ハーネスを使用し、外部クラウド LLM API キーや実課金通信に依存せず再現可能とする。故障注入用の本番 CLI バックドアフラグは `E3-5` により禁止・不在。

4. **採取・突合手段と結果**:
   - 使用手段: 標準 VCS コマンド（`jj log`, `jj status`, `jj diff`, `git rev-parse HEAD`）および PowerShell ファイル列挙（任意 ID 生成 Python スクリプトは不使用）。
   - 機械IDを使わない場合: コミットハッシュ `e97dfab651c5261ec5485c395b8645cfd62336c4` と `jj diff` 実差分、テストファイル件数（`138` 件）、および AOT ビルド完了時（`implement` / `acceptance` 工程）の各 `.exe` SHA-256 ハッシュ比較によって read-only で独立照合する。スクリプト不使用理由は VCS コミット・作業ツリー差分・SHA-256 で完全な同一性検証が可能なため。
   - 照合結果（計画策定時点）:
     - 基準コミット `e97dfab651c5261ec5485c395b8645cfd62336c4` と `packages/**`・`misc/skills/**` 作業ツリー: `照合済み（一致：製品・スキル変更 0 件）`
     - 既存テスト資産 `packages/**/*_test.dart` 件数（`138` 件）および `misc/skills/ao-dev-*` ディレクトリ（`8` 件）: `照合済み（一致）`
     - `.planworks/` 一時検証領域: `照合済み（一致：PT-01 完了後に完全削除済み・残留 0 件）`

5. **変更履歴（ready以降）**:
   - `2026-12-16` / `plan (r1)` / 初回計画策定時の基準環境宣言を作成（実装・受け入れ工程でソース版更新および AOT 3 `.exe` 再ビルド時に §2〜§5 を更新する）。
   - `2026-12-16` / `implement (WP-1..WP-6 + WP-2b 完了)` / 受け入れ対象版（`jj @ = pqlzmkrt`、テストファイル総数 `150` 件、全 7 パッケージ `dart test -j 4` 1,005 pass、AOT 3 `.exe` 再ビルド SHA-256、クリーン `PATH` `E2` 確認済み）を反映し、独立 `fm-dev-acceptance` 照合へ引き渡し。
