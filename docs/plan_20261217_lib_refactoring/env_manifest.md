# 環境宣言（Environment Manifest）— `plan_20261217_lib_refactoring`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 64-bit / PowerShell (pwsh)`
   - ツールチェイン: `mise` + `Dart SDK 3.14.1`（`mise.toml` 定義準拠、Pub Workspaces 7 パッケージ構成）
   - VCS: `Git` / `Jujutsu (jj)` colocated リポジトリ

2. **対象ソース版・成果物**:
   - 対象参照（計画基準版 `r1`）:
     - Git `HEAD`: `503ba4c1cba242646ae194ce47cbd29fc98279f6`（`"add delete kanban task"`）
     - 初回計画版 `r1`（`ready` 確定版）成果物一式 SHA-256:
       - `10_claim.md` (`13,439` bytes): `80492654D5C2C92FDEA5AF937BEF5E1FC7B7F5560C42FF1C6E02986A12A02D7F`
       - `20_app_requirement.md` (`15,010` bytes): `DE7F72CC2DB88FE4F7BBD7C814B185B18A754B0C899BC9774B6C3302BD76D3A6`
       - `30_requirement.md` (`40,238` bytes): `28B4CF638D02A860EE1EA47555DF5B590118E096E600C9246B6F14F6DD212182`
       - `40_specification.md` (`15,243` bytes): `95BD94284A89EB1BC6135B86AEFA9698AD9CF0875B1019CF1783BB00C513C66B`
       - `41_work_packages.md` (`105,958` bytes): `FD1821836FE6EA1BE61927E1E7F7300682FEBF7C00B0A1F8BD817E6925E4E04A`
       - `42_spec_wave1_foundation_wire_kernel_domain.md` (`71,269` bytes): `3B250D4F4CA0EC43DE2207BEFA69567B499D35AFEAA5F1E40EC4EB5F70EC803E`
       - `42_spec_wave2_drivers_catalogs_and_splits.md` (`71,625` bytes): `1FD336FF27CE41413552E677D0D18F258ADACBD6C79CC14A48B31711C8E77B5D`
       - `42_spec_wave3_4_runtime_ledger_and_catalog.md` (`81,479` bytes): `BA58C36967F28D546EC041DD4A40864A966BCF0538B896DAD76B35ABD4B1EF0F`
       - `42_spec_wave5_acp_cli_and_workbench.md` (`61,747` bytes): `27F4DD23267A2B4458DA96FE3C06E29CE4E10596981AA079ACAB64C220D22D51`
       - `50_review_notes.md` (`40,846` bytes): `AB1ACE655FC6B243873A1662408942447CF28F5C930BC0A2137E78B0260CE364`
       - `60_review_packet.md` (`9,406` bytes): `72D90A5CD03AC425B80ACFCC8638000F94A46338B140BF3683FB7A079AD18AD5`
     - 計画策定時点の既存単体 AOT 3 バイナリ（参考ベースライン、`WP-6` で `mise run build` により再生成・更新予定）:
       - `build/agent_os_daemon.exe`: `13,085,696` bytes / `SHA256 = 6C0F39FE7A7E9D407D46C49AA8E0C77DB96065B25B951A976B20C0E2A764F66B`
       - `build/acp_cli_client.exe`: `8,113,152` bytes / `SHA256 = 8A90A7409458B8DC1B447CDF60EEACB52DA19EB184EC202F3AC12625B4F35D13`
       - `build/acp_kanban_app.exe`: `8,026,112` bytes / `SHA256 = 5B9D2563CA5C24F5A95271D4A9FE7815F90DB9367F15EB0287D23BDF15349AA0`
   - 対象範囲:
     - リポジトリルート `e:\programming\AI_generative\fm-agent-kernel` 配下の全 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}` の `lib/`・`bin/`・`tool/`・`test/`）、現行文書 `docs/{architect.md,ref_kernel.md,ref_cli.md,ref_app.md,plan_index.md}`、設定 `pubspec.yaml`・`mise.toml`・`analysis_options.yaml`、および単体 AOT ビルド成果物 `build/{agent_os_daemon.exe,acp_cli_client.exe,acp_kanban_app.exe}`。
   - 特定・照合方法:
     - `git rev-parse HEAD` および `git status --short` / `git diff` による基準コミットと未コミット変更範囲の独立照合、ならびに計画正本各ファイルの `Get-FileHash -Algorithm SHA256` 突合（計画完了 `ready` 時点では変更範囲が `docs/plan_20261217_lib_refactoring/**` および `docs/plan_index.md` のみであり、`packages/**`・`misc/skills/**` の製品・テスト変更が `0` 件であることを確認済み）。

3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（全 7 パッケージ自動テストスイート、アーキテクチャ純粋性検査 `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 含む）。
   - 期待件数・出所 / 確認件数:
     - 計画開始基準版（`503ba4c1cba242646ae194ce47cbd29fc98279f6`）における `packages/**/*_test.dart` 件数: **`151` ファイル**（`agent_wire`: 3、`agent_kernel`: 22、`agent_domain`: 5、`agent_drivers`: 44、`agent_runtime`: 39、`agent_acp`: 26、`agent_workbench`: 12）。
     - `packages/*/lib/**/*.dart` 件数: **`207` ファイル**（うち自動生成 `packages/agent_workbench/lib/src/kanban_ui_assets.dart` 1 ファイル、手書き `206` ファイル）。
   - 対象参照: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6` 上の既存テスト一式。
   - 特記事項:
     - 既存テストスイートは隔離一時ディレクトリ上の colocated `.jj` リポジトリおよび決定論的モック LLM／インメモリトランスポートを用いており、外部クラウド API 通信なしで再現可能。本番バイナリ・CLI・Workbench 内の故障注入／SSRF 緩和バックドアフラグ不在は `E3-5` で自動検証される。

4. **採取・突合手段と結果**:
   - 使用手段: 標準 Git コマンド（`git rev-parse HEAD`, `git status --short`, `git diff`）および PowerShell ファイル列挙・`Get-FileHash -Algorithm SHA256`（任意の Python スクリプトは不使用）。
   - 機械IDを使わない場合: Git コミットハッシュ `503ba4c1cba242646ae194ce47cbd29fc98279f6`、作業ツリー差分、パッケージ別テストファイル件数（計 `151` 件）、計画文書 SHA-256、および実装・受け入れ完了時の AOT 3 `.exe` SHA-256 ハッシュ比較によって read-only で独立照合する。スクリプト不使用理由は VCS コミット・作業ツリー差分・SHA-256 で完全な同一性確認が可能なため。
   - 照合結果（計画完了 `ready` 時点）:
     - 基準コミット `503ba4c1cba242646ae194ce47cbd29fc98279f6` と `packages/**`・`misc/skills/**` 作業ツリー: `照合済み（一致：製品・テスト変更 0 件）`
     - 既存テスト資産 `packages/**/*_test.dart` 件数（`151` 件）: `照合済み（一致）`
     - 計画正本一式（`10`〜`60` 計 11 ファイル）SHA-256: `照合済み（一致）`
     - `.planworks/` 一時領域: `照合済み（一致：完全削除済み・残留 0 件）`

5. **変更履歴（ready以降）**:
   - `2026-12-17` / `plan (r1 ready)` / 初回計画版 `r1` 確定時の環境宣言および全計画成果物 SHA-256 を記録（`implement` / `acceptance` 工程でソース版更新・新規テスト追加・`mise run build` AOT 3 `.exe` 再生成時に §2〜§5 を更新する）。
