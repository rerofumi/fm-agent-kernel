# 環境宣言（Environment Manifest）— `plan_20261220_ring1_service_ipc`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 64-bit / PowerShell (pwsh)`
   - ツールチェイン: `mise` + `Dart SDK 3.14.1 (stable) on "windows_x64"`（`mise.toml` 定義準拠、8 パッケージ Pub Workspaces）
   - VCS: `Git` / `Jujutsu (jj)` colocated リポジトリ

2. **対象ソース版・成果物**:
   - **製品コード基準版（計画策定時点の製品ツリー）**:
     - Git `HEAD`: `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
     - 未コミット変更確認: `git status --porcelain packages/` 実測により `packages/**` の未コミット変更 **0 件**（計画作業中は `docs/plan_20261220_ring1_service_ipc/` 配下の計画文書のみ作成・更新）。
   - **対象範囲（製品ソース起点・集合定義）**:
     - リポジトリルート起点 `packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_kanban,agent_acp,agent_workbench}/lib/**/*.dart`（実測 **337 ファイル**、自動生成 `packages/agent_workbench/lib/src/kanban_ui_assets.dart` を含む）、組み込みスキル `{misc,.agent_os}/skills/**`、および現行仕様書 `docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`。
   - **計画成果物バイト数・SHA-256（`r2 ready` 確定時点：`docs/plan_20261220_ring1_service_ipc/`）**:
     - `10_claim.md` (`15,053` bytes): `6B79C982CD79FDA13F82257719CAA1DF7BB9DA7B2AF2D4960989E1868A197A4F`
     - `20_app_requirement.md` (`17,516` bytes): `CDE5CAD607CDF71294B6E7B4E6B7BDD063DEC22A953F4076F524BDF60776CDAA`
     - `30_requirement.md` (`37,384` bytes): `4A5A4738D61B4BEB4B928E49D74207D040C704EDA07E31B8B464CDBB7810D767`
     - `40_specification.md` (`15,333` bytes): `D42E374E1EC4A7285C65EA289495897060757F753C4E3C526867CA3B9DAC6C84`
     - `41_work_packages.md` (`71,436` bytes): `5CDB3ACDB8CE18C16D4DF61FFE074B226767880D7ABF490FBADA78638378677E`
     - `42_spec_ring0_service_ipc_and_gate.md` (`31,995` bytes): `6FC82674A9AFE4176899C8904B40DEF0FD58E83068341B6B7A3FAF2B3CB7BD07`
     - `42_spec_manifest_registry_and_runtime.md` (`31,598` bytes): `10D33E2B8C0044D818A0471C0B1773A638160C771A764F832D0724D3EA20BA4B`
     - `42_spec_kanban_migration_acp_and_verification.md` (`29,652` bytes): `3A7A5EC85C57C7957C5D1ED1D0BC86B83F89AA913C78E2F87BE842DC39464E57`
     - `50_review_notes.md` (`58,498` bytes): `9AA2ABD9679B47495320AA63180D9F7C8ABD71D4ABA3F056ABAC910A37AA1C8F`
     - `60_review_packet.md` (`11,369` bytes): `2386349E209924C27586C90F268DC96025666C8C336121B9B932DE16629A8D0D`
     - `90_status.md`: 進捗管理正本（工程進行に伴い随時更新）のため固定 SHA-256 一覧から除外。
   - **受け入れ対象版（実装完了時点：`WP-1`〜`WP-4B` 完了後）**:
     - Git `HEAD`: `83581205ac21b117cf74eb6b1861a79ccfa8628e`（`53b2e3ae`＋計画コミット）上の作業ツリー（Step 1 実装差分＋開始前から存在する別件 `dirty_swap_skipped_reason` の staged 変更 8 ファイルを全保持）
     - 実測ファイル件数: `packages/*/lib/**/*.dart` **`342` 件**（計画時 337 ＋新規 5 件）、`packages/*/test/**/*_test.dart` **`201` 件**（計画時 195 ＋既存 staged 2 件＋Step 1 新規 4 件）
   - **受け入れ対象 AOT 3 バイナリ（`WP-4A` `mise run build` 完了後）**:
     - `build/agent_os_daemon.exe`: `13,520,384` bytes / `SHA256 = 75F6A60097ECDB5673F6EA72E454B4BC67287C0827CBCBB8C3182D2092A6BD5A`
     - `build/acp_cli_client.exe`: `8,256,000` bytes / `SHA256 = DF070F79BFB19F0948B64C010CFC0CE35F6AB23C1EE082809BD959F4054E0C88`
     - `build/acp_kanban_app.exe`: `8,108,032` bytes / `SHA256 = 75EB11DA9222DDBBCB598039A2BA713F91DD8DE0347BD5CA9FB0FC11AD1E83ED`（sources up-to-date）
   - **計画開始時点の既存 AOT 3 バイナリ（参考基準値：`WP-4A` の `mise run build` 実行前）**:
     - `build/agent_os_daemon.exe`: `13,457,408` bytes / `SHA256 = 0997E4B7FA3ADB394CEAB35DC127BB0EE4E2DCC6771FF7B8912554EE9E1C34DD`
     - `build/acp_cli_client.exe`: `8,210,944` bytes / `SHA256 = 94252CB1167C9AF7D54A3E4383CFEB1DA6D38824358B35501B16078B0370A018`
     - `build/acp_kanban_app.exe`: `8,108,032` bytes / `SHA256 = 75EB11DA9222DDBBCB598039A2BA713F91DD8DE0347BD5CA9FB0FC11AD1E83ED`
     - ※ `stage3_architecture_and_purity_test.dart` は `build/*.exe` が存在する場合に実バイナリを起動検査するため、`WP-4A` では必ず先行して `mise run build` で 3 `.exe` を再ビルドし、受け入れ（`complete`）までに再生成後のサイズ・SHA-256 へ更新する。
   - **特定・照合方法**:
     - `git rev-parse HEAD` および `git status --porcelain`（または `jj status` / `jj diff`）による基準コミット・変更ファイル集合の照合と、PowerShell `Get-Item` / `Get-FileHash -Algorithm SHA256` による保存成果物のバイト数・SHA-256 比較。

3. **テスト資産・fixture**:
   - **対象範囲**: リポジトリルート起点 `packages/*/test/**/*_test.dart`（およびテスト補助 `packages/*/test/support/**`、組み込みスキル監査対象 `{misc,.agent_os}/skills/**`）。
   - **期待件数・出所 / 確認件数**:
     - 製品基準コミット `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa` 出所。
     - 計画策定時点の実測確認件数: **`195` ファイル**（本計画の Wave 1〜3 で新規 4 ファイル `service_ipc_gate_test.dart`, `service_registry_validation_test.dart`, `tool_call_normalizer_and_memory_pairing_test.dart`, `multi_service_coexistence_test.dart` を追加し、完了時点では **`199` ファイル** となる計画）。
   - **対象参照**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa` の `packages/*/test/**` 一式（未コミット変更 0 件）。
   - **特記事項**:
     - テスト専用の軽量モックサービス 2 種（`MockNotesService`, `MockSilentTelemetryService`）および故障注入／フェイク LLM ドライバはすべて `packages/*/test/` 配下に隔離し、本番 `lib/**` / `bin/**` へのテスト専用フラグ混入は `E3-5`（`stage3_architecture_and_purity_test.dart`）で機械的に遮断する。
     - 全自動テストは一時ディレクトリ上の隔離 `.jj` リポジトリとインメモリ／ループバックトランスポートで動作し、外部商用 LLM API 通信や専用秘密情報環境変数を必要としない。

4. **採取・突合手段と結果**:
   - **使用手段**: PowerShell 標準コマンド（`git rev-parse HEAD`, `git status --porcelain packages/`, `Get-Item`, `Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）。Python 等の任意 ID 生成スクリプトは不使用。
   - **機械IDを使わない場合**: Git 基準コミット `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`、未コミット変更有無、対象ファイル集合件数（`lib` 337 件 / `test` 195 件）、ならびに計画文書一式と `build/*.exe` 3 本のバイト数・SHA-256 を記録しており、独立した `reviewer` / `acceptance` 担当が同一コマンドで read-only 再採取・突合できるため外部スクリプトによる機械 ID は取得しない。
   - **照合結果（`r2 ready` 確定時点）**:
     - 基準コミット `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa` および `packages/**` 未コミット差分 0 件: **照合済み（一致）**
     - `packages/*/lib/**/*.dart` 件数（`337` 件）および `packages/*/test/**/*_test.dart` 件数（`195` 件）: **照合済み（一致）**
     - 計画文書 全 10 本（`10`, `20`, `30`, `40`, `41`, `42_*` 3 本, `50`, `60`）および既存 `build/*.exe` 3 本のサイズ・SHA-256: **照合済み（一致：`PT-04b` 独立突合＋leader 最終計測完了）**
     - `.planworks/` 一時領域確認: `.planworks/` ディレクトリ自体は空ディレクトリとして存在するが、`Get-ChildItem -Path .planworks -Force -Recurse` 実測により **内部ファイル・サブディレクトリ残留 0 件** であることを確認済み（**照合済み**）。
     - 未照合項目と理由: 実行環境 OS 詳細ビルド番号等は自己申告のみ（未照合）。

5. **変更履歴（ready 以降）**:
   - `2026-12-20`（計画中 `PT-03`）: 初版（`r1`）作成。基準版 `53b2e3ae…`、`lib` 337 件 / `test` 195 件、計画文書 `10`〜`42_*` 8 本および既存 `build/*.exe` 3 本のバイト数・SHA-256、`.planworks/` 残留ファイル 0 件を採取・記録。
   - `2026-12-20`（計画改訂 `PT-03b` / `r2`）: `PT-04` 所見 `RV-001`〜`RV-006` 対応に伴う `40`・`41`・`42_*` 3 本・`60` の最新バイト数・SHA-256 を再採取して反映。
   - `2026-12-20`（計画確定 `r2 ready`）: `PT-04b` 独立差分再レビュー `ready` 通過に伴い、`50_review_notes.md`（`58,498` bytes / `9AA2ABD9679B47495320AA63180D9F7C8ABD71D4ABA3F056ABAC910A37AA1C8F`）を含む全 10 計画文書の確定ハッシュを照合・固定。
   - `2026-12-20`（実装完了 `WP-1`〜`WP-4B` / 受け入れ引渡し）: 全 7 WP 完了に伴い、受け入れ対象版（Git `HEAD` `83581205…`＋作業ツリー差分、`lib` 342 件 / `test` 201 件、`WP-4A` 再生成 `build/*.exe` 3 本のバイト数・SHA-256、現行 5 文書 As-Built 同期、`.planworks/` 残留 0 件）を反映。独立 `fm-dev-acceptance` による read-only 再採取・突合対象として固定。
