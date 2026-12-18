# 環境宣言（Environment Manifest）— `plan_20261217_ring1_kanban_service`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 64-bit / PowerShell (pwsh)`
   - ツールチェイン: `mise` + `Dart SDK 3.14.1`（`mise.toml` 定義準拠、基準版 Pub Workspaces 7 パッケージ構成 → 実装完了時 8 パッケージ構成）
   - VCS: `Git` / `Jujutsu (jj 0.47.1+)` colocated リポジトリ

2. **対象ソース版・成果物**:
   - 対象参照（計画基準版 `r1`）:
     - Git `HEAD`: `d9b534c6aa0eb0df483c311c190b2af088e18f8e`（`"kanban skill audit update"`）
     - 初回計画版 `r1`（`ready` 確定版）成果物一式 SHA-256:
       - `10_claim.md` (`14,194` bytes): `590E14731CBBAED403C767AC8F1650488A4DFCAE6A0AF806B9C5915573C465E0`
       - `20_app_requirement.md` (`16,710` bytes): `E7730325509130316B6881CF3222A315473132FFD658E04444E696E2C1BA33E4`
       - `30_requirement.md` (`24,508` bytes): `16365AC9B9F3CC77743ADCC0A90220DFC43435E69D44CB05C64BE6AFABD7BDA6`
       - `40_specification.md` (`14,837` bytes): `42254851FC59327AA8F7EC9F3FC8D1007AC963C6B4667AC0B22F9EEE963AD92F`
       - `41_work_packages.md` (`79,614` bytes): `865AFE3FF5BBCA96A8EA36510D9D1C9D99B2D901D0615E0698F1EFCFC90BB48A`
       - `42_spec_core_primitives_and_jj.md` (`122,667` bytes): `08E45B6523549FF674EC2AEF1191A880DCE842E1CD2EF8749BECD6FB917F2B7C`
       - `42_spec_kanban_service_and_clients.md` (`87,150` bytes): `01A5467C35245130CF5D6E49E250E0779A96A2F4CF06BD4730C57CEF4405C0A3`
       - `50_review_notes.md` (`51,269` bytes): `42889EF3612650F77A78B2808C73A01AFEBC81A61192B03AB6821003AFB814C6`
       - `60_review_packet.md` (`10,519` bytes): `BAC3AC6EC0D97FDAE3D6BC84324E2C36013244498864D7742D6AA6FFCD2B9B34`
     - 計画策定時点の既存単体 AOT 3 バイナリ（参考ベースライン、`WP-4A` にて `mise run build` により再生成・更新予定）:
       - `build/agent_os_daemon.exe`: `13,303,296` bytes / `SHA256 = 797BA3D09BF53721FA5B7DD07D5F252BF109D33D569425BC8B965F51E675C2D4`
       - `build/acp_cli_client.exe`: `8,175,104` bytes / `SHA256 = 9306D179231BDBBD2D7F91CAFB286920EEFF45A5557B49C31FB102FC326FD9BA`
       - `build/acp_kanban_app.exe`: `8,087,552` bytes / `SHA256 = B1BE595E8B30968C611BB7BEE9C8B268E4ADA0C1E322DF03724D9653BE8F2394`
   - 実装完了時（2026-12-18）の AOT 3 バイナリ再生成結果（`mise run build`）:
     - `build/agent_os_daemon.exe`: `13,414,912` bytes / `SHA256 = 22C781E3560A0B79EA46BE4B593D2F22A6F5331BFBDEBCF423D7C57298119404`
     - `build/acp_cli_client.exe`: `8,210,432` bytes / `SHA256 = 50084B84465D146790540778BE34E6DCA40FB8DCCAFD2DA75F3B22CF58C497B5`
     - `build/acp_kanban_app.exe`: `8,088,064` bytes / `SHA256 = 19A50004F7ADC3FEF8DC96B13C394495106EABD612FCDA75D42F8A7600AE79BD`
   - 対象範囲:
     - リポジトリルート `e:\programming\AI_generative\fm-agent-kernel` 配下の既存 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）および実装で新設する `packages/agent_kanban` の `lib/`・`bin/`・`tool/`・`test/`、スキル定義 `misc/skills/ao-dev-kanban/SKILL.md`、現行文書 `docs/{architect.md,ref_kernel.md,ref_cli.md,ref_app.md,plan_index.md}`、設定 `pubspec.yaml`・`mise.toml`、および単体 AOT ビルド成果物 `build/{agent_os_daemon.exe,acp_cli_client.exe,acp_kanban_app.exe}`。
   - 特定・照合方法:
     - `git rev-parse HEAD` および `git status --short` / `git diff` による基準コミットと未コミット変更範囲の独立照合、ならびに計画正本各ファイルの `Get-FileHash -Algorithm SHA256` 突合（計画完了 `ready` 時点では変更範囲が `docs/plan_20261217_ring1_kanban_service/**` および `docs/plan_index.md` のみであり、`packages/**`・`misc/skills/**` の製品・テスト変更が `0` 件であることを確認済み）。

3. **テスト資産・fixture**:
   - 対象範囲: `packages/*/test/**/*_test.dart`（全パッケージ自動テストスイート、アーキテクチャ純粋性検査 `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 含む）。
   - 期待件数・出所 / 確認件数:
     - 計画開始基準版（`d9b534c6aa0eb0df483c311c190b2af088e18f8e`）における `packages/**/*_test.dart` 件数: **`175` ファイル**（`agent_wire`: 6、`agent_kernel`: 26、`agent_domain`: 6、`agent_drivers`: 52、`agent_runtime`: 44、`agent_acp`: 28、`agent_workbench`: 13）。
     - 計画開始基準版における `packages/*/lib/**/*.dart` 件数: **`327` ファイル**（自動生成 `packages/agent_workbench/lib/src/kanban_ui_assets.dart` 1 ファイルを含む）。
   - 対象参照: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e` 上の既存テスト一式。
   - 特記事項:
     - 既存テストスイートは隔離一時ディレクトリ上の colocated `.jj` リポジトリおよび決定論的モック LLM／インメモリトランスポートを用いており、外部クラウド API 通信なしで再現可能。本番 3 バイナリ・CLI・Workbench 内の故障注入／SSRF 緩和バックドアフラグ不在は `E3-5` で自動検証され、コア 5 パッケージのカンバン完全非依存は実装時に新設される `E3-6` で自動検証される。

4. **採取・突合手段と結果**:
   - 使用手段: 標準 Git コマンド（`git rev-parse HEAD`, `git status --short`, `git diff`）および PowerShell ファイル列挙・`Get-FileHash -Algorithm SHA256`（任意の Python スクリプトは不使用）。
   - 機械IDを使わない場合: Git コミットハッシュ `d9b534c6aa0eb0df483c311c190b2af088e18f8e`、作業ツリー差分、パッケージ別テストファイル件数（計 `175` 件）、計画文書全 9 本の SHA-256、および実装・受け入れ完了時の AOT 3 `.exe` SHA-256 ハッシュ比較によって read-only で独立照合する。スクリプト不使用理由は VCS コミット・作業ツリー差分・SHA-256 で完全な同一性確認が可能なため。
   - 照合結果（実装・受け入れ完了時 2026-12-18）:
     - 8 パッケージ構成（`agent_wire` / `agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_kanban` / `agent_acp` / `agent_workbench`）: `dart analyze` 0 issues / `mise run check` 190 テストファイル 1184/1184 pass
     - 純粋性検査 `E3-1`〜`E3-6` および SDK 除外クリーン `PATH` AOT 3 バイナリ・NDJSON 検証（`stage3_architecture_and_purity_test.dart`）: 9/9 pass
     - AOT 3 `.exe` SHA-256: 上記 §2 実装完了値へ更新済み
     - `.planworks/` 一時領域: `清掃済み（残留 0 件）`
   - 照合結果（計画完了 `ready` 時点・履歴）:
     - 基準コミット `d9b534c6aa0eb0df483c311c190b2af088e18f8e` と `packages/**`・`misc/skills/**` 作業ツリー: `照合済み（一致：製品・テスト変更 0 件）`
     - 既存テスト資産 `packages/**/*_test.dart` 件数（`175` 件）: `照合済み（一致）`
     - 計画正本一式（`10`〜`60` 計 9 ファイル）SHA-256: `照合済み（一致）`
     - `.planworks/` 一時領域: `照合済み（一致：不存在・残留 0 件）`

5. **変更履歴（ready以降）**:
   - `2026-12-17` / `plan (r1 ready)` / 初回計画版 `r1` 確定時の環境宣言および全計画成果物 SHA-256 を記録（`implement` / `acceptance` 工程でソース版更新・`packages/agent_kanban` 追加・テスト再配置・`mise run build` AOT 3 `.exe` 再生成時に §2〜§5 を更新する）。
   - `2026-12-18` / `implement + acceptance` / WP-1A〜WP-4B 完了・8 パッケージ化・`mise run build` による AOT 3 `.exe` 再生成（SHA-256 更新）・`mise run check` 1184/1184 pass・`E3-1`〜`E3-6`＆AOT 9/9 pass・REQ-01〜REQ-10 全件 verified・`.planworks/` 清掃を記録。
