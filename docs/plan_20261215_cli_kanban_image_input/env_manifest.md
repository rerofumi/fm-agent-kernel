# 環境宣言（Environment Manifest）— `plan_20261215_cli_kanban_image_input`

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell`
   - ツールチェーン管理 (`mise`): `2026.12.6 windows-x64 (2026-12-09)`（`mise.toml` による Dart SDK・ビルドタスク管理、`jj` colocated リポジトリ連携）
   - Dart SDK: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`（`pubspec.yaml` 制約）
   - 計画工程の実行形態: FM Agent OS のサンドボックス上で Lv.2 plan leader（トップ agent、`pid=1`）が進行し、Lv.3 専門役は `explorer`（read-only）子プロセスとして起動して成果本文を `sys_send`（IPC `doc_chunk`）で返却し、leader が `sys_write_file` で保存した。実行環境の sanitized `PATH` に `dart` が無く、`workspace_worker` 起動は `dart pub get --offline` の `PUB_GET_OFFLINE_FAILED` で失敗したため、計画工程では `explorer` + IPC 方式を採った（`dart` 実行は `mise exec -- dart ...` 経由）。実装工程では `mise run ...` を正とする。

2. **対象ソース版・成果物**:
   - **対象参照**:
     - **基準製品ソース版（初回計画 `r1` `ready` 時点）**: `jj` コミット `73670d2d0c00c628ab368db604a152d11e1ba15c`（「image reading implement」、直前プラン `plan_20261215_image_input` 完了ツリー）／その上の空チェンジ `318a68a742a18e039b0deb3b398ed9f4fe7facc4`。製品コード（`packages/**`・`pubspec.yaml`・`mise.toml`）への変更は **計画工程では 0 件**（実装は未着手）。
     - **計画文書一式（初回計画版 `r1` `ready`、作業チェンジ `zusnnrpkoqwz` 配下 `docs/plan_20261215_cli_kanban_image_input/`）**:
       - `10_claim.md` (`10,698 bytes`): SHA-256 `3d762c14e170a40d39e3ee1434418ecc3eec76a554ada6289da683f1cbf809a2`
       - `20_app_requirement.md` (`10,285 bytes`): SHA-256 `c507b9025fe2ca0f32a2f84a1e72893f3228893e06c10171a45e3b5fa9767ed8`
       - `30_requirement.md` (`28,256 bytes`): SHA-256 `194374c4c30123a439ddfa7c395d0fff1f23c2ad3d6e748ad6705dca8e437333`
       - `40_specification.md` (`36,228 bytes`): SHA-256 `acc961aeedfc0645fdc3409be22513d611e4651f78d3c9447b3ca9e4598633bd`
       - `41_work_packages.md` (`42,076 bytes`): SHA-256 `ace50c4feb06efc927823ed63b51289a81def38c539e864d0b31c9ec1c540378`
       - `42_spec_cli_attachments.md` (`24,420 bytes`): SHA-256 `7434474eae7e56ac481e20f933dfb293710eb9c140c352391e4d81729a57d592`
       - `42_spec_kanban_http_and_bridge.md` (`18,974 bytes`): SHA-256 `f056d6664868d616396edc8b9edc3b7035c7e75f939ac2bc9ea019369dcad6d1`
       - `42_spec_kanban_web_ui.md` (`21,658 bytes`): SHA-256 `f62af5afeba7de488812e0494f3f9119c8bef88e35337c7cebd2212cb0ddf32f`
       - `42_spec_verification_and_docs.md` (`10,481 bytes`): SHA-256 `acae651882fba0afadc7b4f9e9676d42a45ab88941be9ddf525a2f9b3c5fc635`
       - `50_review_notes.md` (`30,813 bytes`): SHA-256 `80565f060b21d12e599ac788b6d727acbc5c077d42dec23f7a44a83600084df7`
       - `60_review_packet.md` / `env_manifest.md` / `90_status.md`: 同一作業チェンジ `zusnnrpkoqwz` に含まれる（保存後に内容を再読で照合）
     - **実装対象（計画で特定した変更予定範囲、実装は未着手）**: `packages/agent_acp/lib/src/cli/{cli_mode_and_session_state.dart, cli_slash_commands.dart, acp_cli_runner.dart}`、`packages/agent_workbench/lib/src/{kanban_server.dart, kanban_acp_bridge.dart, kanban_acp_bridge_renewal.dart}`、`packages/agent_workbench/web/{index.html, styles.css, js/01_state_and_api.js, js/04_pane_center_chat.js, js/08_ws_and_init.js}`、`packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`mise run web:embed` による再生成）、`docs/ref_cli.md`、`docs/ref_app.md`（新規製品ファイルなし。詳細は `40_specification.md` §5）。
   - **対象範囲**:
     - リポジトリルート `/workspace` を起点とする 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、ルート設定・現行文書（`pubspec.yaml`, `mise.toml`, `docs/ref_cli.md`, `docs/ref_app.md`）、および本プランディレクトリ `docs/plan_20261215_cli_kanban_image_input/`。
     - 変更対象は `agent_acp` の CLI 層と `agent_workbench` の HTTP/UI 層に限定し、`agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp/lib/src/server/**` は無変更（`30_requirement.md` §5）。
   - **特定・照合方法**:
     - `jj` 参照（基準ソース版 `73670d2d0c00c628ab368db604a152d11e1ba15c`＋空チェンジ `318a68a7`、計画文書は作業チェンジ `zusnnrpkoqwz`）と `sys_jj_status` / `sys_jj_diff` による未コミット差分確認、および `sys_read_lines` の返却 SHA-256 による文書内容の照合。
     - 同梱 ID 生成スクリプトは不使用（計画は文書成果物が主体であり、VCS 参照・作業チェンジ・ファイル単位の内容比較と SHA-256 で同一性を確認できるため）。

3. **テスト資産・fixture**:
   - **対象範囲**: リポジトリルート起点 `packages/*/test/*_test.dart`（全 7 パッケージの既存テストスイート）および計画で追加予定の E1 テスト（`packages/agent_acp/test/cli_image_attachment_test.dart` 等、`packages/agent_workbench/test/kanban_workbench_ui_test.dart` 追加、`kanban_workbench_server_test.dart` 追加または `kanban_chat_image_server_test.dart`）。既存の純度・境界テスト `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`、`packages/agent_workbench/test/kanban_workbench_ui_test.dart` は無変更で pass が条件。
   - **期待件数・出所 / 確認件数**: 計画工程ではテスト追加・実行を **未実施**（件数確認は実装工程の `WP-1`〜`WP-4` で行う）。実装時は `mise run test` で全 7 パッケージ `0 fail / 0 skip` を確認する。
   - **対象参照**: 基準ソース版 `73670d2d0c00c628ab368db604a152d11e1ba15c` の既存テスト資産（`mise.toml` の `test` タスクは 7 パッケージの `test` ディレクトリを一括実行）。新規テストは `41_work_packages.md` §4 の所有権表に従い `WP-1` / `WP-2` / `WP-3` が追加する。
   - **特記事項**: 計画工程ではテスト実行・実 daemon 観測（E2）・実ブラウザ操作をいずれも実施していない（E2 は `WP-4`、実ブラウザ手動は `B-5=5a` により合格必須外）。外部有償クラウド LLM API へのライブ課金通信は計画・実装とも 0 回。実装時の E2 一時物（一時 workspace・PNG・state-root）は `.planworks/` 配下に置き、`WP-4` 完了後に削除する。

4. **採取・突合手段と結果**:
   - **使用手段**: FM Agent OS の read-only システムコール（`sys_read_lines`, `sys_grep`, `sys_glob`, `sys_jj_status`, `sys_jj_diff`, `sys_jj_log`, `sys_jj_conflicts`）と `sys_write_file` / `sys_edit_block`（leader による保存）。`dart` 実行が必要な確認は `mise exec -- dart ...` で行う（計画工程では未実行）。
   - **機械IDを使わない場合**: `jj` 作業チェンジ `zusnnrpkoqwz` と基準ソース版コミット `73670d2d0c00c628ab368db604a152d11e1ba15c` を版参照とし、各計画文書の内容は再読と SHA-256 で照合する。独立 ID 生成スクリプトは使用しない。
   - **照合結果**:
     - 計画文書 11 ファイル（`10`〜`60`, `env_manifest.md`, `90_status.md` を含む）の保存・内容確認: **照合済み（一致：leader が `sys_read_lines` / `sys_jj_status` / `sys_jj_diff` で確認）**
     - 基準ソース版の製品コード・既存テスト資産への変更 0 件（計画工程）: **照合済み（一致：`sys_jj_status` の変更ファイルは計画文書のみ）**
     - 要求・設計・WP の独立レビュー（`PT-04` / `fm-dev-reviewer`）: **照合済み（`Critical` 0 / `Must-fix` 0 / `Suggest` 5、進行可能 `ready`）**
     - 実装・テスト実行・E2 観測・受け入れ判定: **未実施（実装工程以降）**
     - 未照合の項目: 実装後のテスト結果、単体 AOT 3 `.exe` の再生成とクリーン `PATH` 起動、実 daemon E2 観測、実ブラウザ `data:` URL 描画（合格必須外）。

5. **変更履歴（ready 以降）**:
   - `2026-12-15` / 初回計画 `ready`（計画版 `r1`）作成 / `PT-01`・`PT-01b`・`PT-02`・`PT-03`・`PT-04` 完了、区分 B 回答（B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a）反映、`PT-04` 独立レビュー（初回試行は `MAX_STEPS_EXCEEDED`、再試行で `Critical 0 / Must-fix 0 / Suggest 5`・進行可能）を受領し、`Suggest` 5 件（RV-001〜RV-005）を意味変更のない明確化として反映 / 再確認範囲: なし（製品コード・テスト未変更） / 影響を受ける試験結果: なし（実装前）。
   - `2026-12-15` / 利用者レビュー指摘の反映 / Web UI の非同期 `FileReader` 枚数・合計 12 MiB 上限予約と `data:` URL 正規化・楽観的バブル表示、CLI の `openSync().closeSync()`・送信時 `FileSystemException` 捕捉・`'` 許容、`08_ws_and_init.js` 記載漏れ補正を `40` / `41` / `42_spec_*` / `60` へ反映し、SHA-256 を更新 / 再確認範囲: なし（製品コード・テスト未変更） / 影響を受ける試験結果: なし（実装前）。
