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
     - 計画開始時点の既存 AOT バイナリ（参考ベースライン、`WP-13` にて再ビルド更新対象）:
       - `build/agent_os_daemon.exe` (`11,890,688` bytes): `adfca6851d61df5e586d427fa2df9a310c7fe437f9f491a6b3c5803dd96faa2b`
       - `build/acp_cli_client.exe` (`7,699,456` bytes): `c8268d98e9287f10da9e06828da47b3c6ef93329441cbb333bd482c3c0c866ba`
       - `build/acp_kanban_app.exe` (`7,433,728` bytes): `08e930025e37552d8ff8024241f2f5ebd6b7e76cd9b1e37964c4f7806be2273b`
   - 対象範囲: リポジトリルート `e:\programming\AI_generative\fm-agent-kernel` 配下の現行 4 パッケージ（`packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/`：本番 `lib/**/*.dart` 計 129 ファイル）、実装工程（Phase 3）で新設される 3 パッケージ（`packages/agent_wire/`, `packages/agent_domain/`, `packages/agent_workbench/`）、ルート `pubspec.yaml`、`mise.toml`、`README.md`、および `docs/plan_20261202_refactoring/`
   - 特定・照合方法: `git rev-parse HEAD`、`git status --short`、および PowerShell `Get-FileHash -Algorithm SHA256` による計画文書・バイナリ同一性の独立照合（Python スクリプト `artifact_identity.py` は不使用）
3. **テスト資産・fixture**:
   - 対象範囲: 基準版 `packages/agent_kernel/test/**`, `packages/agent_drivers/test/**`, `packages/agent_runtime/test/**`, `packages/agent_acp/test/**`（`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` および AOT 3-Binary Standalone & NDJSON Purity グループを含む。実装後は全 7 パッケージの `test/**` および `test/support/**` が対象）
   - 期待件数・出所 / 確認件数: 基準 HEAD `d7f0417c54f74dde9152847a9992e303132519c9` 時点で `*_test.dart` 98 ファイル（`test/` 配下全 `.dart` 99 ファイル）実在を確認済み
   - 対象参照: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`
   - 特記事項:
     - 故障注入モックはコンストラクタ／コールバック DI（`writeLineOverride`, `renameOverride` 等）のみで隔離し、本番 CLI エントリポイントには故障注入や SSRF 緩和フラグを一切持たせない（`E3-5` 準拠）。
     - 外部 API キー環境変数（`OPENROUTER_API_KEY`, `GEMINI_API_KEY` 等）の影響を排除した隔離環境で自動テストを実行する。`B-04` 合意により実クラウド／実ローカル LLM ライブ通信と実ブラウザ操作（`E2`）は対象外とする。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git rev-parse HEAD`, `git status --short`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）
   - 機械IDを使わない場合: `artifact_identity.py` 固有 JSON スナップショットは使わず、Git コミットハッシュと各計画成果物の標準 SHA-256 ハッシュおよびファイル件数で独立照合可能としている
   - 照合結果:
     - **照合済み（一致）**: 基準ソース HEAD `d7f0417c54f74dde9152847a9992e303132519c9` において製品パッケージ（`packages/**`）の未コミット変更が 0 件であること、本番 `lib/` 129 ファイル・テスト `*_test.dart` 98 ファイルが実在すること、および計画版 `r1` の全 11 文書（`refactoring_audit.md` + `10`〜`60`）が上記 SHA-256 ハッシュと完全一致し、要求整理（`PT-01`/`PT-01b`）・設計（`PT-02`/`PT-05a`）・作業分解（`PT-03`/`PT-05b`）・独立差分再レビュー（`PT-04`/`PT-06`）が同一の対象版を参照していることを確認済み。
     - **自己申告のみ（未照合／計画段階のため未実施）**: 実行 OS / SDK バージョン（自己申告）、および実装工程（`WP-1`〜`WP-13`）完了後に実施する全 7 パッケージテスト実行・Windows AOT 3 `.exe` 再ビルド結果。
5. **変更履歴（ready以降）**:
   - `2026-12-02` / 初回計画版 `r1` `ready` 確定（Lv.2 `fm-dev-plan` leader `conversation://88ab48a7-5a9c-4bba-8aba-7eef09408b55`） / 基準ソース版 `d7f0417c54f74dde9152847a9992e303132519c9` および計画文書 11 本の SHA-256 を記録 / 実装未着手（次工程 `fm-dev-implement` にて `WP-1`〜`WP-13` 実装・検証後に受け入れ対象版へ更新）
