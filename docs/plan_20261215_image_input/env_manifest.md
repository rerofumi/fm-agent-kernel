# 環境宣言（Environment Manifest）— `plan_20261215_image_input`

### 環境宣言（Environment Manifest）

1. **実行環境（実測確認済み）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell 5.1`
   - ツールチェーン管理 (`mise`): `2026.12.6 windows-x64 (2026-12-09)`（`mise.toml` による Dart SDK・ビルドタスク管理、`jj` colocated リポジトリ連携）
   - Dart SDK: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`（`pubspec.yaml` 制約 `^3.10.0`）

2. **対象ソース版・成果物**:
   - **対象参照**:
     - **基準製品ソース版（初回計画 `r1` `ready` 時点）**: Git HEAD commit `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（`jj @-`: `oqqxwqwz 8c8265d8`、`packages/**`・ルート `pubspec.yaml`・`mise.toml` への未コミット変更 **`0` 件**）
     - **受け入れ対象版（`complete` 確定時点）**: Git HEAD commit `68d454829564f94dfe8303fe0fe5766289755048`（初回計画 `r1` 文書一式コミット済み・製品コードは `8c8265d8` と完全同一）上の `WP-1`〜`WP-7` 完了成果ツリー（採用計画版 `r1`＋`HLP-01` 案 A）：
       - 製品 `.dart` 変更・新設: **`38` ファイル**（変更 `33` 件＋新設 `5` 件：`packages/agent_kernel/lib/src/memory/media_types.dart`, `packages/agent_drivers/lib/src/llm/vision_capability_resolver.dart`, `packages/agent_drivers/lib/src/media/{file_media_blob_store.dart,inline_image_ingestor.dart,pure_dart_image_sanitizer.dart}`）
       - 新規テスト `*_test.dart`: **`11` ファイル**（既存 `125` テストファイルおよびルート・全 7 パッケージの `pubspec.yaml` は基準版 `8c8265d8` から無変更）
       - 現行文書 As-Built 更新（`WP-6`）: **`7` ファイル**（`README.md`, `README.en.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/reference.md`, `docs/feature.md`, `docs/cheatsheet/acp_protocol.md`）
       - 一時検証領域 `.planworks/`: 不在（`Test-Path .planworks == False`）
     - **単体 AOT 再ビルド 3 バイナリ（`WP-7` `mise run build` 生成・`ACC-01` / `REL-01` SHA-256 照合済み）**:
       - `build/agent_os_daemon.exe`: `e10dad1dc83e18b1014d295798c90ca76f3c0d541521f9803c42b21556e561bf` (`12,718,080 bytes`)
       - `build/acp_cli_client.exe`: `43137001631a1b01617fa258963cbe073e31c61c182cc7df07a7a387e432900d` (`7,991,296 bytes`)
       - `build/acp_kanban_app.exe`: `eef43491ed08b53230f89dbe525891ca8aeec52824a80860bcb9e2832a0356d0` (`7,884,288 bytes`)
     - **受け入れ証跡・更新済みレビュー記録（`complete` 時点 SHA-256 実測値）**:
       - `docs/plan_20261215_image_input/55_verification_report.md`（`WP-7` 最終独立統合検証報告書）: `123b5f9421014ca1690a1849f6c973eaecd7a3a1854c8087ed79593b2abfc161` (`17,942 bytes`)
       - `docs/plan_20261215_image_input/50_review_notes.md`（`HLP-01` §6 方針転換追記後）: `c14b1446d83f2083534588e67568e363beb9cac27633c360a13010ac0241e8fe` (`37,313 bytes`)
     - **初回計画版 `r1`（`ready` 確定版）計画文書一式（`docs/plan_20261215_image_input/` 配下 11 ファイル ＋ チートシート 1 ファイル、SHA-256 基準記録）**:
       - `board_1797308068088.md`: `669366cb83485f7a79697aefc22b9dd95b5c455cae2fe6592bd7ba3539ea325a` (`27,850 bytes`)
       - `10_claim.md`: `622be1d4a29260fa4921b66799378e3fb82aa87e5b1c9fea44015156ca69d916` (`26,935 bytes`)
       - `20_app_requirement.md`: `4cbacf1d17208d534c4bde9d390a7396ca2625fbe08f0dfaacf3daec04d58bba` (`23,022 bytes`)
       - `30_requirement.md`: `e0ba769321e377a67a91cee5d4078929f84fca0438f83996d2775ff3bf181a03` (`66,523 bytes`)
       - `40_specification.md`: `97443d68b86a38c19aa3739f98f202708772561a7b43d56de011f5e624dd4c02` (`14,886 bytes`)
       - `41_work_packages.md`: `a7c0803174ed4a4495c53b68734cbe550b6b5b58199113e96355c3502dc7f445` (`108,217 bytes`)
       - `42_spec_blob_validation_and_exif.md`: `fa0ab5192314a9040763b7171104c4d958d66888e8a555e130592cded00c7fa7` (`31,888 bytes`)
       - `42_spec_drivers_vision_and_acp_chat.md`: `7612be0971dd88a7dc45c4df177e6ede498035dd3257eff3a22822bfd9b6fc74` (`42,438 bytes`)
       - `42_spec_ir_memory_and_pagein.md`: `5b90bbc39354d9c849b4851053159918974f25654a47482e041cb315be9ee0c0` (`42,653 bytes`)
       - `50_review_notes.md`（`r1` `ready` 時点）: `74709f4fa10461eb80863aead5697ecb578d5ff997a08e92f823774fc396f0f8` (`34,968 bytes`)（※実装工程 `HLP-01` §6 追記により `c14b1446...` へ更新）
       - `60_review_packet.md`: `7cdd2d9f53e56196340822e995f663d9d7407a47c9d15b8c7af9115b8533c85e` (`13,612 bytes`)
       - `docs/cheatsheet/llm_vision_multimodal.md`: `da8664795881a46c62973503357f5f29d08cf505edfee2defa36d209e9cf9917` (`48,626 bytes`)
   - **対象範囲**:
     - リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` を起点とする 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、ルート設定・現行文書（`pubspec.yaml`, `mise.toml`, `README.md`, `README.en.md`, `docs/{architect,ref_kernel,reference,feature}.md`, `docs/cheatsheet/`）、単体 AOT 3 バイナリ（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）、および本プランディレクトリ `docs/plan_20261215_image_input/`。
   - **特定・照合方法**:
     - VCS 参照（`git rev-parse HEAD` / `git status --short` / `git diff --name-only`）による基準製品ソース版・未コミット差分の確認、ならびに PowerShell 標準 `Get-FileHash -Algorithm SHA256` による計画文書 `r1`・`50_review_notes.md`・`55_verification_report.md`・単体 AOT 3 バイナリの内容ハッシュ照合。

3. **テスト資産・fixture**:
   - **対象範囲**: リポジトリルート起点 `packages/*/test/*_test.dart`（全 7 パッケージのテストスイート）および `packages/agent_workbench/web/**`（埋め込み対象 Web アセット 10 ファイル）。
   - **期待件数・出所 / 確認件数**:
     - 最終 `*_test.dart` 総ファイル数（`complete` 時点）: 期待 **`136` 件** / 確認 **`136` 件**（基準版 `8c8265d8` 既存 **`125` 件無変更** ＋ `WP-1`〜`WP-5` 新規 **`11` 件**、全 7 パッケージ一括実行結果 **`903 passed / 0 failed / 0 skipped`**）
       - パッケージ別最終内訳: `agent_acp` `23`（既存 22 + 新規 1）、`agent_domain` `5`（既存 4 + 新規 1）、`agent_drivers` `41`（既存 36 + 新規 5）、`agent_kernel` `22`（既存 21 + 新規 1）、`agent_runtime` `33`（既存 30 + 新規 3）、`agent_wire` `3`（既存 3 + 新規 0）、`agent_workbench` `9`（既存 9 + 新規 0）
     - 埋め込み対象 `packages/agent_workbench/web/` ソースファイル数: 期待 **`10` 件** / 確認 **`10` 件**（`web:check` exit `0`、`kanban_ui_assets.dart matches web/ sources (463717 bytes, LF)`）
   - **対象参照**:
     - 既存 125 テストおよび `packages/agent_workbench/web/**`（10 件）: Git commit `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（`68d45482` と同一、差分 `0` 件）
     - 新規 11 テスト: `packages/agent_kernel/test/image_ir_and_projection_test.dart`, `packages/agent_domain/test/session_key_context_dir_test.dart`, `packages/agent_drivers/test/{file_media_blob_store_test,image_validation_and_sanitizer_test,session_snapshot_image_compat_test,dirty_swap_image_summary_test,llm_multimodal_wire_and_vision_test}.dart`, `packages/agent_runtime/test/{image_turn_lifecycle_and_guards_test,image_mem_pagein_reprojection_test,group_chat_image_and_mixed_vision_test}.dart`, `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart`
   - **特記事項**:
     - 外部有償クラウド LLM API へのライブ課金通信は計画・実装・検証・受け入れを通じて **`0` 回**。実装・検証（`WP-7` の `E2` 実デーモン観測 JIT ＆ クリーン `PATH` 単体 AOT 実行を含む）はすべてインメモリフェイクドライバ・純 Dart 最小合成テスト画像バイト列・ローカルループバック決定論的 HTTP モックサーバー（`127.0.0.1`）で分離実行し、`.planworks/` 配下の一時作業データは全削除済み（`Test-Path .planworks == False`）。

4. **採取・突合手段と結果**:
   - **使用手段**: Git CLI（`git rev-parse HEAD`, `git status --short`, `git diff --name-only`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`, `Test-Path`, `Select-String`）。外部 Python ID 生成スクリプトは不使用。
   - **機械IDを使わない場合 / 標準ハッシュ併用**:
     - 同梱 Python スクリプトに依存せず、`WP-7`（`fm-dev-tester`）・`ACC-01`（`fm-dev-acceptance`）・`REL-01`（`fm-dev-release`）の各独立担当が標準 VCS 参照とファイル単位 SHA-256（`Get-FileHash -Algorithm SHA256`）および read-only 内容照合により同一性を検証。
   - **照合結果**:
     - OS / シェルおよびツールチェーン版（§1：`Windows 11 (64-bit) / PowerShell 5.1`, `mise 2026.12.6`, `Dart SDK 3.14.1`）: **照合済み（一致：`WP-7` 実測確認・`ACC-01` 独立実行確認）**
     - 受け入れ対象ソース版 Git HEAD `68d454829564f94dfe8303fe0fe5766289755048`＋`WP-1`〜`WP-7` 完了成果（製品 `.dart` 38 ファイル・新規テスト 11 ファイル・現行文書 7 ファイル・既存 125 テスト＆全 `pubspec.yaml` 無変更・`.planworks/` 不在）: **照合済み（一致：`ACC-01` 独立 read-only 照合および `REL-01` 最終照合）**
     - 計画版 `r1` 文書一式＋`docs/cheatsheet/llm_vision_multimodal.md`＋`50_review_notes.md`（`HLP-01` 追記後 `c14b1446...`）＋`55_verification_report.md`（`123b5f94...`）＋単体 AOT 3 `.exe`（`agent_os_daemon=e10dad1d`, `acp_cli_client=43137001`, `acp_kanban_app=eef43491`）のサイズ・SHA-256、および ID 一意性（`REQ-01`〜`REQ-09`、`D-1701`〜`D-1713`、`WP-1`〜`WP-7`）: **照合済み（一致：`ACC-01` 独立照合および `REL-01` 再採取一致）**
     - テスト資産総件数 `136` 件（既存 125 無変更＋新規 11、`903 passed / 0 failed / 0 skipped`）および `packages/agent_workbench/web/**` `10` 件（`web:check` exit `0`）: **照合済み（一致：`WP-7`・`ACC-01`・`REL-01`）**
     - 独立受け入れ判定 `ACC-01`（`fm-dev-acceptance` / `conversation://5894a7a9-c49c-40e1-883f-26e4330ea7c6`）: `REQ-01`〜`REQ-09` 全 9 件 **`pass`**（`EX` 0 件・`fail` 0 件・`unverified` 0 件・`human-pending` 0 件、指摘 0 件）
     - 現行 7 文書＋チートシート 3 文書（`docs/cheatsheet/{llm_vision_multimodal.md,index.md,link.md}`）のリンク実在・実装整合確認（`REL-01`）: **照合済み（一致：相対リンク切れ `0` 件・対象外／後続移管機能の誤記 `0` 件）**

5. **変更履歴（ready 以降）**:
   - `2026-12-15` / 初回計画 `ready`（計画版 `r1`）確定 / `PT-01`〜`PT-05b` 完了に伴い基準ソース版 `8c8265d8a046d1d838d0eae5473ab67412ee39fe`・計画文書 `r1` SHA-256・既存テスト資産初期件数（`125` 件）を記録 / 再確認範囲: なし / 影響を受ける試験結果: なし。
   - `2026-12-15` / `WP-1`〜`WP-6` 実装・現行文書 As-Built 同期完了 / Git HEAD `68d454829564f94dfe8303fe0fe5766289755048`（計画文書コミット済み）上に採用計画版 `r1` の製品 `.dart` 38 ファイル（変更 33＋新設 5）、新規テスト 11 ファイル（既存 125 テスト＆全 `pubspec.yaml` 無変更）、現行文書 7 ファイルを実装・同期 / 再確認範囲: `WP-7` 全 7 パッケージ統合検証・AOT 再ビルド・`E2`/`E3` 実観測 / 影響を受ける試験結果: 新規・回帰全 136 ファイル（`WP-7` で一括実行）。
   - `2026-12-15` / `HLP-01` 方針転換（案 A 採用・`WP-4` 実施中） / `agent_prompts_test.dart`・`context_generation_cache_test.dart` の定数固定と既存 125 テスト無変更制約の整合のため、`AgentPrompts` 定数はベースライン無変更維持とし、`REQ-04` の `sys_mem_pagein({"mediaId": ...})` 案内は全ステップ送信の `buildMemPageinToolSchema()` と Segment 1 `[ImageRef]` スタブで提供（`50_review_notes.md` §6 追記、`SHA-256`: `74709f4f...` → `c14b1446...`） / 再確認範囲: `WP-4`・`WP-7`・`ACC-01` にて既存プロンプトテスト非回帰と `REQ-04` 達成妥当性を確認 / 影響を受ける試験結果: ゴール・機能・安全制約への退行なし。
   - `2026-12-15` / `WP-7` 最終独立統合検証・単体 AOT 3 `.exe` 再ビルド完了 / `fm-dev-tester` が `web:check` exit `0`・全 7 pkg `dart analyze` `0 issues`・`mise run build` 3 `.exe` 再生成・全 7 pkg 136 テストファイル `903 passed / 0 failed / 0 skipped`・実デーモン JIT ＆ クリーン `PATH` 単体 AOT `E2` シナリオ (a)〜(d) 全一致・`E3` 純度照合・`.planworks/` 清掃を実施し `55_verification_report.md`（`SHA-256`: `123b5f94...`）を作成 / 再確認範囲: `ACC-01` 独立受け入れ判定へ引き渡し / 影響を受ける試験結果: 全件新規観測確定。
   - `2026-12-15` / `ACC-01` 独立受け入れ判定完了 / `fm-dev-acceptance` が `REQ-01`〜`REQ-09` 全 9 件を **`pass`** と独立判定（`EX` 0 / `fail` 0 / `unverified` 0 / `human-pending` 0、指摘 0 件） / 再確認範囲: なし（製品・テスト変更なし） / 影響を受ける試験結果: なし。
   - `2026-12-15` / `REL-01` 完了処理・引き渡し準備（`complete` 同期） / `fm-dev-release` が本 `env_manifest.md` を受け入れ対象版・3 `.exe` / 証跡 SHA-256・136 テスト資産・`ACC-01` 結果へ同期し、現行 7 文書およびチートシート 3 文書のリンク・実装整合（切れ 0 件・誤記 0 件）および `.planworks/` 不在を確認 / 再確認範囲: なし（製品コード・テスト・現行文書への変更なし） / 影響を受ける試験結果: なし。
