### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**: `Windows 11 (64-bit) / Windows PowerShell 5.1 / mise 2026.12.0 (windows-x64) / Dart SDK 3.14.1 (stable, mise exec -- dart 経由) / Jujutsu (jj) 0.48.0 colocated Git`
2. **対象ソース版・成果物**:
   - 対象参照:
     - 基準ソース版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`（`jj` `@-` `unwpszzy f9729a4f`、`packages/**`, `pubspec.yaml`, `pubspec.lock`, `mise.toml` に未コミット変更 0 件）
     - 基準本番ソース件数: 全 7 パッケージ `packages/*/lib/**/*.dart` 計 **179** ファイル（`agent_wire: 8`, `agent_kernel: 29`, `agent_domain: 9`, `agent_drivers: 80`, `agent_runtime: 32`, `agent_acp: 15`, `agent_workbench: 6`）＋ `packages/*/bin/*.dart` **3** ファイル ＋ `packages/agent_workbench/web/**` **7** 実アセット ＋ `packages/agent_workbench/tool/embed_web_assets.dart`
     - 初回計画版 `r1` 成果物（`docs/plan_20261208_kanban_workbench_renewal/` 配下、バイトサイズおよび SHA-256 ハッシュ）:
       - `acp_kanban_app_renewal_requirements.md` (`30,449` bytes): `5c34c73cf82eedf1744b0b94540c6b0173928401a98b2173874a84081383ae10`
       - `10_claim.md` (`16,925` bytes): `1ae77916956438060a7ee2b93c50af3e63a28ed45837bfd5c67e6ca8d2fd3d52`
       - `20_app_requirement.md` (`25,677` bytes): `77d3fa257d02ec56ddf30bd4df07885c5f8d79b9630c48d81d9e22ea9187b48d`
       - `30_requirement.md` (`66,678` bytes): `1e308fdc51bb02726c6220063b190d913c6802d5e2bc6a3bf803f2f7a56dc441`
       - `40_specification.md` (`34,886` bytes): `256b2849f33d0830e725338041eac1008cbd42af4eb1b5bdc0d932a31ced7c19`
       - `41_work_packages.md` (`79,483` bytes): `07cce1f615c0e12ebcd707af206210da44dc9dd60bc5677891bb3e1a523d5aa9`
       - `42_spec_domain_drivers_and_runtime.md` (`69,990` bytes): `ff81b5e9466d16526e3ed09aa8631f209d5e84ef7f4a76f3ffa83f37fb54538d`
       - `42_spec_acp_and_workbench_server.md` (`35,671` bytes): `a640d6d06c4fe5bdbaeb3a27a2d6e362ee6a5c7bb7ca4bd64bb1f83e83ef21e2`
       - `42_spec_web_ui_and_markdown.md` (`38,391` bytes): `0403eeddb71693d0d8bf130580cec91aae60492bb0a59a6d6fa9d8220416fe16`
       - `50_review_notes.md` (`63,674` bytes): `f75105fc63aa800a07157cbb7c4a2b58c1592255ccd5903318a62d7fb60294cb`
       - `60_review_packet.md` (`12,865` bytes): `b1980a87e3c4dd1605559625878d05cbbc3c97f3fff42c0b507a60bc6de8670e`
     - 計画開始時点の既存 Windows AOT バイナリ（旧ベースライン）:
       - `build/agent_os_daemon.exe` (`12,019,200` bytes): `f63bae68ec012311fd20285b2f296778d9a9ab1671e281fe2c01a145da9e2b03`
       - `build/acp_cli_client.exe` (`7,705,600` bytes): `631574f9855c6c779386d0f30b2df204bb6e93b496058369164a40b08f6cfa2a`
       - `build/acp_kanban_app.exe` (`7,419,904` bytes): `7048dc51276e56dc5264aa11f27373b42caa17f2f4ca5e8d2f7d94700909c5ef`
     - 実装完了後（`WP-1`〜`WP-6` 凍結・`WP-7` 先行再ビルド済み）の受け入れ対象 Windows AOT バイナリ（`mise run build` 採取・leader 独立照合済み）:
       - `build/agent_os_daemon.exe` (`12,454,912` bytes): `AFF68EB01254460B744DAA4FCE53AC0674B09BDD92EFD2A8ABB5D96DBE49B5C7`
       - `build/acp_cli_client.exe` (`7,723,008` bytes): `09D083962E0654EE34105881692214421317645AD7A841586987C17671CA3213`
       - `build/acp_kanban_app.exe` (`7,762,944` bytes): `567AB15F6D69F916DA256CCCF93141E79B2F40EE9CB614593928EA5B39471018`
   - 対象範囲: リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` 配下の現行 7 パッケージ（`packages/agent_wire/`, `packages/agent_kernel/`, `packages/agent_domain/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/`, `packages/agent_workbench/`）、ルート `pubspec.yaml`、`mise.toml`、`README.md`、`docs/cheatsheet/`、および `docs/plan_20261208_kanban_workbench_renewal/`
   - 特定・照合方法: `git rev-parse HEAD`、`git status --short`、および PowerShell `Get-FileHash -Algorithm SHA256` による計画文書・バイナリ同一性の独立照合（Python スクリプト `artifact_identity.py` は不使用）
3. **テスト資産・fixture**:
   - 対象範囲: 全 7 パッケージの `test/**`（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の純度検証 `E3-1`〜`E3-5`・AOT 3 バイナリ単体検証、および `packages/agent_workbench/test/kanban_workbench_ui_test.dart` を含む。実装工程 `WP-1`〜`WP-7` で新設・更新されるユニット／統合／実プロセス `E2` テストを含む）
   - 期待件数・出所 / 確認件数:
     - 基準 HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3` 時点: 全 7 パッケージ `*_test.dart` 計 **106** ファイル（`agent_wire: 2`, `agent_kernel: 21`, `agent_domain: 3`, `agent_drivers: 34`, `agent_runtime: 26`, `agent_acp: 15`, `agent_workbench: 5`）、`test/**/*.dart` 計 **113** ファイル
   - 対象参照: 計画開始時 HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
   - 特記事項:
     - 本環境では `dart` がデフォルト `PATH` 直下ではなく `mise` 管理下にあるため、各 CLI コマンドは `mise exec -- dart ...` または `mise run ...` で実行する。また単体 `.exe` の `E2` 実プロセス検証では Dart SDK を含まないクリーン `PATH` でも動作することを確認する。
     - 故障注入や決定的フェイク LLM はテスト専用のコンストラクタ／コールバック DI またはローカルループバックスタブのみで隔離し、本番 CLI エントリポイントには故障注入や SSRF 緩和フラグを一切追加しない（`E3-5` 準拠）。
     - 外部クラウド API キー環境変数（`OPENROUTER_API_KEY`, `GEMINI_API_KEY`, `OPENAI_API_KEY` 等）に依存しない隔離環境で全自動テストおよびローカル実プロセス HTTP/WS `E2` 観測を完結させ、有償クラウド LLM ライブ通信および人間目視ブラウザ確認は自動受け入れ合否ゲートから除外する（`30_requirement.md` §1.2）。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git rev-parse HEAD`, `git status --short`, `jj --no-pager status`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-Item`, `Get-FileHash -Algorithm SHA256`）
   - 機械IDを使わない場合: `artifact_identity.py` 固有 JSON スナップショットは使わず、Git コミットハッシュと各計画成果物の標準 SHA-256 ハッシュおよびバイトサイズ・ファイル件数で独立照合可能としている
   - 照合結果:
     - **照合済み（一致・計画版 `r1`）**: 基準ソース HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3` において製品コード（`packages/**`）の未コミット変更が 0 件であること、本番 `lib/` 179 ファイル・`bin/` 3 ファイル・`web/` 7 ファイル・テスト `*_test.dart` 106 ファイルが実在すること、および計画版 `r1` の全 11 固定文書（`acp_kanban_app_renewal_requirements.md` + `10`〜`60`）が上記 SHA-256 ハッシュと完全一致し、要求定義（`PT-01`）・設計（`PT-02` / `PT-05a`）・作業分解（`PT-03` / `PT-05b`）・独立計画レビューおよび差分再レビュー（`PT-04` / `PT-06`）がすべて同一の対象版を参照していることを確認済み。
     - **自己申告のみ / 対象外**: ホスト OS エディション（コマンド実測により `mise 2026.12.0`, `Dart 3.14.1`, `jj 0.48.0` は出力確認済み）。有償クラウド実 LLM ライブ通信・人間目視ブラウザ操作・根拠なき数値性能計測（`E4`）は対象外。
5. **変更履歴（ready以降）**:
   - `2026-12-08` / 初回計画版 `r1` `ready` 確定（Lv.2 `fm-dev-plan` leader `conversation://adaeb64a-e1a2-4221-b246-cbc4a6f07ea8`） / 基準ソース版 `f9729a4fbbd6dd7965da2b2c1c380797009baaf3` および計画固定文書 11 本のバイトサイズ・SHA-256 を記録 / 製品実装未着手（`packages/**` 変更 0 件）
   - `2026-12-08` / `WP-1`〜`WP-6` 全実装完了および `WP-7` 独立統合検証・AOT 3 `.exe` 先行再ビルド完了（`fm-dev-tester` `conversation://97054a20-a202-404f-afa9-689109e38972`、永続証跡 `55_wp7_verification_report.md`） / 対象ソース版 Git HEAD `da974672b6170a4d0a960779866890e8176157a8` + `WP-1`〜`WP-6` 凍結作業ツリー、`kanban_ui_assets.dart` (`377,838` bytes LF)、最新 AOT 3 `.exe` SHA-256 を更新 / 全 7 パッケージ `dart analyze` 0 issues・全 752 テスト pass・2 形態 `E2` 必須 6 項目＆別 PID 再起動復元すべて PASS（`REQ-01`〜`REQ-10` 独立受入判定中）
