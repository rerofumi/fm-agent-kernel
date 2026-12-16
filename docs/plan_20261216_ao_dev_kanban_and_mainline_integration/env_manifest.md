# 環境宣言（Environment Manifest）— `plan_20261216_ao_dev_kanban_and_mainline_integration`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 Pro 64-bit (10.0.26300) / Windows PowerShell 5.1`
   - ツールチェイン: `mise` + `Dart SDK 3.14.1 (stable, windows_x64)`
   - VCS: `Jujutsu (jj) 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412` / `git 2.56.1.windows.2`（colocated リポジトリ）

2. **対象ソース版・成果物**:
   - 対象参照（計画基準版）:
     - Git `HEAD` / `jj @-`: `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`, `main*`）
     - 計画開始時 `jj @`: `947faf17`（`changeId=tqlovyyp`, `empty=true`）、`opId=f08c38392b9c`
   - 対象範囲:
     - リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` 配下の 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、スキルディレクトリ `misc/skills/{ao-dev-kanban,ao-dev-*}`、現行文書 `docs/{ref_app.md,ref_cli.md,ref_kernel.md,feature.md,plan_index.md}`、設定 `mise.toml`・`pubspec.yaml`、および単体 AOT ビルド成果物 `build/{agent_os_daemon.exe,acp_cli_client.exe,acp_kanban_app.exe}`。
   - 特定・照合方法:
     - `jj log -r "@ | @-"` / `git rev-parse HEAD` による基準コミット確認、および `jj status` / `jj diff` による未コミット変更範囲（計画完了時点では `docs/cheatsheet/{index.md,jj_mainline_card_merge_and_plan_squash.md}`、`docs/plan_20261216_ao_dev_kanban_and_mainline_integration/**`、`docs/plan_index.md` のみで、`packages/**` および `misc/skills/**` の製品変更は `0` 件）の独立照合。

3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（全 7 パッケージ自動テストスイート）および `misc/skills/ao-dev-*/**`（スキル定義資産 8 ディレクトリ：上流 7 本＋`ao-dev-kanban` 1 本）。
   - 期待件数・出所 / 確認件数:
     - 計画開始基準版（`e97dfab651c5261ec5485c395b8645cfd62336c4`）における `packages/**/*_test.dart` 件数: **`138` ファイル**（実測確認済み）。
     - `misc/skills/` 直下スキルディレクトリ件数: **`8` ディレクトリ**（`ao-dev-acceptance`, `ao-dev-explorer`, `ao-dev-framework`, `ao-dev-implement`, `ao-dev-kanban`, `ao-dev-plan`, `ao-dev-reviewer`, `ao-dev-worker`）。
   - 対象参照: 基準コミット `e97dfab651c5261ec5485c395b8645cfd62336c4` 時点のツリー（`WP-1`〜`WP-6` 実装完了時は新規追加テスト 9 ファイルを含む計 `147` テストファイル予定）。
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
