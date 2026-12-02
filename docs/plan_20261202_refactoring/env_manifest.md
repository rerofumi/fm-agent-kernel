### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**: `Windows 11 (64-bit) / PowerShell / mise 2026.12.0 / Dart SDK 3.14.1 (workspace ^3.10.0) / Jujutsu (jj) colocated Git`
2. **対象ソース版・成果物**:
   - 対象参照:
     - 基準ソース版: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 完了コミット `a7366d1` 反映済み。`packages/**`, `pubspec.yaml`, `pubspec.lock`, `mise.toml` に未コミット変更 0 件）
     - 初回計画版 `r1` 成果物（`docs/plan_20261202_refactoring/` 配下、SHA-256 ハッシュ）:
       - `refactoring_audit.md` (`35,833` bytes): `9df307603adf7d5a3c164fba9dd0e07da293e9c5395fe82a16a12f2e6ea53e54`
       - `10_claim.md` (`9,937` bytes): `7153fea618b6aaa0ba1e2a574f7d662d825c5d126e66ef0c3d310d144af85405`
       - `20_app_requirement.md` (`15,507` bytes): `a9bbb0666c5521d759fa846a4a6fed09b68b5c19dfbec850aac512f95f68e235`
       - `30_requirement.md` (`35,777` bytes): `9eab80aeae7fae8d062dd05277e0fb2890163cb56da2b19ddaee8428279c7ba4`
       - `40_specification.md` (`27,685` bytes): `76501e63e3f29d80c34b165d334674e837e8121afc4a901e5d426a8eecdb719b`
       - `41_work_packages.md` (`77,094` bytes): `e74f73c9a9da6757451fca18066b7cf21c23c0f0daf31c38b064b6e9684bfe58`
       - `42_spec_phase2_core_and_splits.md` (`37,427` bytes): `ad08e1d5d9a59036411a5a0ca0bd873ac63989916e0093e15449d1f6c24d3488`
       - `42_spec_phase3_packages_and_ledger.md` (`25,935` bytes): `5809becf39d5baf60cda3cf2e4fc5cfe3bd77ca072727baa8ba8690cc22f4cef`
       - `42_spec_phase4_cli_ui_and_tests.md` (`17,289` bytes): `b6904299f00467e2dc0285437413b86ecd0ab529b4c31fb2d9ae185e7ae3a09f`
       - `50_review_notes.md` (`43,879` bytes): `68117e347b5d3df080b1815135b756194d7347d6dfb63980abd1d68f8b8f60ae`
       - `60_review_packet.md` (`12,037` bytes): `545057ac90a861529281831a0dc5d12c72090544b710581abfe76ddc194b2524`
     - 計画開始時点の既存 AOT バイナリ（旧ベースライン）:
       - `build/agent_os_daemon.exe` (`11,890,688` bytes): `adfca6851d61df5e586d427fa2df9a310c7fe437f9f491a6b3c5803dd96faa2b`
       - `build/acp_cli_client.exe` (`7,699,456` bytes): `c8268d98e9287f10da9e06828da47b3c6ef93329441cbb333bd482c3c0c866ba`
       - `build/acp_kanban_app.exe` (`7,433,728` bytes): `08e930025e37552d8ff8024241f2f5ebd6b7e76cd9b1e37964c4f7806be2273b`
     - **受け入れ対象版（`WP-1`〜`WP-13` 完了時点・`2026-12-03`）**:
       - ベース Git HEAD: `52a163b36d4b5d2de3695022781cd731ce9660d3` ＋ `WP-1`〜`WP-12` 全実装完了作業ツリー（全 7 パッケージ構成：`packages/agent_wire`, `packages/agent_kernel`, `packages/agent_domain`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`, `packages/agent_workbench`）
       - 本番ソース件数: `packages/*/lib/**/*.dart` 計 **178** ファイル（`agent_wire: 8`, `agent_kernel: 29`, `agent_domain: 9`, `agent_drivers: 79`, `agent_runtime: 32`, `agent_acp: 15`, `agent_workbench: 6`）＋ `bin/*.dart` **3** ファイル ＋ `packages/agent_workbench/web/**` **7** 実アセット ＋ `packages/agent_workbench/tool/embed_web_assets.dart`
       - 最新 Windows AOT 3 バイナリ（`WP-13` `mise run --force build` 再生成後 SHA-256）:
         - `build/agent_os_daemon.exe` (`12,001,280` bytes): `a162adb7262f0680f0b7b238648d6e996fc6cc142d6e577583a471a5ed07c599`
         - `build/acp_cli_client.exe` (`7,705,600` bytes): `f99b51ee011f02867c3390b1e71de00e1fe2b3f7a0f251b0a31494d3caba8eed`
         - `build/acp_kanban_app.exe` (`7,419,904` bytes): `3893538d16150d8824140e0e05cdabe66a441b02fb6311ff4aa6a4bb9ddeacb5`
       - 独立統合検証証跡レポート:
         - `docs/plan_20261202_refactoring/evidence_wp13_test_report.md`: `6a3c0e501d00312736b4687d7a3e6b9b3febe88ef51c3ec0c38b62a103b87ef6`
   - 対象範囲: リポジトリルート `e:\programming\AI_generative\fm-agent-kernel` 配下の現行 4 パッケージ（`packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/`：本番 `lib/**/*.dart` 計 129 ファイル）、実装工程（Phase 3）で新設される 3 パッケージ（`packages/agent_wire/`, `packages/agent_domain/`, `packages/agent_workbench/`）、ルート `pubspec.yaml`、`mise.toml`、`README.md`、および `docs/plan_20261202_refactoring/`
   - 特定・照合方法: `git rev-parse HEAD`、`git status --short`、および PowerShell `Get-FileHash -Algorithm SHA256` による計画文書・バイナリ同一性の独立照合（Python スクリプト `artifact_identity.py` は不使用）
3. **テスト資産・fixture**:
   - 対象範囲: 基準版 `packages/agent_kernel/test/**`, `packages/agent_drivers/test/**`, `packages/agent_runtime/test/**`, `packages/agent_acp/test/**`（`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` および AOT 3-Binary Standalone & NDJSON Purity グループを含む。実装後は全 7 パッケージの `test/**` および `test/support/**` が対象）
   - 期待件数・出所 / 確認件数:
     - 基準 HEAD `d7f0417c54f74dde9152847a9992e303132519c9` 時点: `*_test.dart` 98 ファイル（`test/` 配下全 `.dart` 99 ファイル）
     - 受け入れ対象版（`WP-1`〜`WP-13` 完了時点）: 全 7 パッケージ `*_test.dart` **105** ファイル（`agent_wire: 2`, `agent_kernel: 21`, `agent_domain: 3`, `agent_drivers: 33`, `agent_runtime: 26`, `agent_acp: 15`, `agent_workbench: 5`）＋ `test/support/*_test_support.dart` **6** ファイル ＋ `fixtures` **1** ファイル ＝ `test/**/*.dart` 計 **112** ファイル（`WP-13` 全件実行 `698 passed / 0 failed / 0 skipped`）
   - 対象参照: 計画開始時 HEAD `d7f0417c54f74dde9152847a9992e303132519c9` / 受け入れ対象版 HEAD `52a163b36d4b5d2de3695022781cd731ce9660d3` ＋ `WP-1`〜`WP-12` 全実装完了作業ツリー
   - 特記事項:
     - 故障注入モックはコンストラクタ／コールバック DI（`writeLineOverride`, `renameOverride` 等）のみで隔離し、本番 CLI エントリポイントには故障注入や SSRF 緩和フラグを一切持たせない（`E3-5` 準拠）。
     - 外部 API キー環境変数（`OPENROUTER_API_KEY`, `GEMINI_API_KEY` 等）の影響を排除した隔離環境で自動テストを実行する。`B-04` 合意により実クラウド／実ローカル LLM ライブ通信と実ブラウザ操作（`E2`）は対象外とする。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git rev-parse HEAD`, `git status --short`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）
   - 機械IDを使わない場合: `artifact_identity.py` 固有 JSON スナップショットは使わず、Git コミットハッシュと各計画成果物の標準 SHA-256 ハッシュおよびファイル件数で独立照合可能としている
   - 照合結果:
     - **照合済み（一致・計画開始時 `r1`）**: 基準ソース HEAD `d7f0417c54f74dde9152847a9992e303132519c9` において製品パッケージ（`packages/**`）の未コミット変更が 0 件であること、本番 `lib/` 129 ファイル・テスト `*_test.dart` 98 ファイルが実在すること、および計画版 `r1` の全 11 文書（`refactoring_audit.md` + `10`〜`60`）が上記 SHA-256 ハッシュと完全一致し、要求整理（`PT-01`/`PT-01b`）・設計（`PT-02`/`PT-05a`）・作業分解（`PT-03`/`PT-05b`）・独立差分再レビュー（`PT-04`/`PT-06`）が同一の対象版を参照していることを確認済み。
     - **照合済み（一致・受け入れ対象版 `ACC-01` / `REL-01`）**: `ACC-01`（`fm-dev-acceptance` `conversation://88ef4f7d-2fc1-437a-842c-ccc69212c0d7`）および `REL-01`（`fm-dev-release`）にて、受け入れ対象版 HEAD `52a163b36d4b5d2de3695022781cd731ce9660d3` ＋ `WP-1`〜`WP-12` 完了作業ツリー（7 パッケージ本番 `lib/` 178・`bin/` 3・テスト `*_test.dart` 105 / `test/` 計 112 ファイル）、最新 Windows AOT 3 `.exe` SHA-256、`evidence_wp13_test_report.md` SHA-256、および計画版 `r1` 固定文書 SHA-256 が完全一致することを独立照合確認済み（`ACC-01` にて `REQ-01`〜`REQ-10` 全 10 件 `pass`）。
     - **自己申告のみ / 対象外**: 実行 OS / SDK バージョン（`WP-13` で実測コマンド出力確認済み）。実クラウド／実ローカル LLM ライブ通信・実ブラウザ操作（`E2`）・性能計測（`E4`）は `B-04` 合意により対象外。
5. **変更履歴（ready以降）**:
   - `2026-12-02` / 初回計画版 `r1` `ready` 確定（Lv.2 `fm-dev-plan` leader `conversation://88ab48a7-5a9c-4bba-8aba-7eef09408b55`） / 基準ソース版 `d7f0417c54f74dde9152847a9992e303132519c9` および計画文書 11 本の SHA-256 を記録 / 実装未着手
   - `2026-12-03` / `WP-1`〜`WP-12` 全実装および `WP-13`（`fm-dev-tester` `conversation://b52bfcbc-f81a-4005-9c6d-265b5abb2c25`）独立統合検証完了に伴い受け入れ対象版へ更新（Lv.2 `fm-dev-implement` leader `conversation://6cb49a7c-7182-4184-b33c-6a7e2abe9aff`） / 7 パッケージ本番 178・テスト 105（`test/` 計 112）ファイル・最新 Windows AOT 3 `.exe` SHA-256・`evidence_wp13_test_report.md` SHA-256 を記録 / 再確認範囲: `REQ-01`〜`REQ-10` 全 10 件を独立受入担当 `fm-dev-acceptance` にて read-only 独立照合・判定予定
   - `2026-12-03` / `ACC-01`（`fm-dev-acceptance` `conversation://88ef4f7d-2fc1-437a-842c-ccc69212c0d7`）独立照合一致・`REQ-01`〜`REQ-10` 全 10 件 `pass`（`Critical: 0`, `Must-fix: 0`, `Suggest: 1`）を反映、あわせて `REL-01`（`fm-dev-release`）にて §3 対象参照の整合・`50_review_notes.md` §7 追記・`README.md` / `docs/cheatsheet/` の最小 as-built 整合・`.planworks/` 清掃を実施 / 製品コード・テスト・ビルド成果物・計画版 `r1` 固定文書（`refactoring_audit.md`, `10`〜`42`, `60`）は非変更のため既存 `pass` 判定への影響なし（再試験・再受け入れ不要）
