# 環境宣言（Environment Manifest）— `plan_20261215_image_input`

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (64-bit) / PowerShell 5.1`
   - ツールチェーン管理: `mise`（`mise.toml` による Dart SDK `^3.10.0` / `3.14.1` (`windows_x64`) およびタスク管理、`jj` colocated リポジトリ連携）

2. **対象ソース版・成果物**:
   - **対象参照**:
     - **基準製品ソース版（初回計画 `r1` `ready` 時点）**: Git HEAD commit `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（`jj @-`: `oqqxwqwz 8c8265d8`、`packages/**`・ルート `pubspec.yaml`・`mise.toml` への未コミット変更 **`0` 件**。計画工程でのリポジトリ変更は `docs/plan_20261215_image_input/` 配下の計画文書一式、`docs/cheatsheet/{llm_vision_multimodal.md,index.md,link.md}`、および `docs/plan_index.md` のみ）
     - **初回計画版 `r1`（`ready` 確定版）計画文書一式（`docs/plan_20261215_image_input/` 配下 11 ファイル ＋ チートシート 1 ファイル、SHA-256 記録）**:
       - `board_1797308068088.md`: `669366cb83485f7a79697aefc22b9dd95b5c455cae2fe6592bd7ba3539ea325a` (`27,850 bytes`)
       - `10_claim.md`: `622be1d4a29260fa4921b66799378e3fb82aa87e5b1c9fea44015156ca69d916` (`26,935 bytes`)
       - `20_app_requirement.md`: `4cbacf1d17208d534c4bde9d390a7396ca2625fbe08f0dfaacf3daec04d58bba` (`23,022 bytes`)
       - `30_requirement.md`: `e0ba769321e377a67a91cee5d4078929f84fca0438f83996d2775ff3bf181a03` (`66,523 bytes`)
       - `40_specification.md`: `97443d68b86a38c19aa3739f98f202708772561a7b43d56de011f5e624dd4c02` (`14,886 bytes`)
       - `41_work_packages.md`: `a7c0803174ed4a4495c53b68734cbe550b6b5b58199113e96355c3502dc7f445` (`108,217 bytes`)
       - `42_spec_blob_validation_and_exif.md`: `fa0ab5192314a9040763b7171104c4d958d66888e8a555e130592cded00c7fa7` (`31,888 bytes`)
       - `42_spec_drivers_vision_and_acp_chat.md`: `7612be0971dd88a7dc45c4df177e6ede498035dd3257eff3a22822bfd9b6fc74` (`42,438 bytes`)
       - `42_spec_ir_memory_and_pagein.md`: `5b90bbc39354d9c849b4851053159918974f25654a47482e041cb315be9ee0c0` (`42,653 bytes`)
       - `50_review_notes.md`: `74709f4fa10461eb80863aead5697ecb578d5ff997a08e92f823774fc396f0f8` (`34,968 bytes`)
       - `60_review_packet.md`: `7cdd2d9f53e56196340822e995f663d9d7407a47c9d15b8c7af9115b8533c85e` (`13,612 bytes`)
       - `docs/cheatsheet/llm_vision_multimodal.md`: `da8664795881a46c62973503357f5f29d08cf505edfee2defa36d209e9cf9917` (`48,626 bytes`)
   - **対象範囲**:
     - リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` を起点とする 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、ルート設定・現行文書（`pubspec.yaml`, `mise.toml`, `README.md`, `README.en.md`, `docs/{architect,ref_kernel,reference,feature}.md`, `docs/cheatsheet/`）、実装工程 `WP-7` で再生成する単体 AOT 3 バイナリ（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）、および本プランディレクトリ `docs/plan_20261215_image_input/`。
   - **特定・照合方法**:
     - VCS 参照（`git rev-parse HEAD` / `git status --short` / `jj status`）による基準製品ソース版と未コミット差分の確認、ならびに PowerShell 標準 `Get-FileHash -Algorithm SHA256` による計画文書 `r1`（および実装完了時の `55_verification_report.md`・AOT 3 バイナリ）の内容ハッシュ照合。

3. **テスト資産・fixture**:
   - **対象範囲**: リポジトリルート起点 `packages/*/test/*_test.dart`（全 7 パッケージのテストスイート）および `packages/agent_workbench/web/**`（埋め込み対象 Web アセット 10 ファイル）。
   - **期待件数・出所 / 確認件数**:
     - 初回計画 `ready` 時点（Git HEAD `8c8265d8a046d1d838d0eae5473ab67412ee39fe`）の既存 `*_test.dart` ファイル数: **`125` 件**（確認件数 `125` 件）
       - 内訳: `agent_acp` 22、`agent_domain` 4、`agent_drivers` 36、`agent_kernel` 21、`agent_runtime` 30、`agent_wire` 3、`agent_workbench` 9
     - 本プラン `WP-1`〜`WP-5` で追加予定の新規 `*_test.dart`: **`11` 件**（完了時の期待総件数 `136` 件、既存 `125` 件は変更禁止）
     - 埋め込み対象 `packages/agent_workbench/web/` ソースファイル数: **`10` 件**（確認件数 `10` 件）
   - **対象参照**: Git commit `8c8265d8a046d1d838d0eae5473ab67412ee39fe` 収録の既存 125 テストファイルおよび `packages/agent_workbench/web/**`（10 件）。
   - **特記事項**:
     - 外部有償クラウド LLM API へのライブ課金通信は計画・実装・検証を通じて **0 回**。実装・検証（`WP-7` の `E2` 実デーモン観測を含む）はすべてインメモリフェイクドライバ・純 Dart 最小合成テスト画像バイト列・ローカルループバック決定論的 HTTP モックサーバー（`127.0.0.1`）で分離実行し、`.planworks/` 配下の一時作業データは検証完了時に全削除する。

4. **採取・突合手段と結果**:
   - **使用手段**: Git / Jujutsu CLI（`git rev-parse HEAD`, `git status --short`, `jj status`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）。外部 Python ID 生成スクリプトは不使用。
   - **機械IDを使わない場合 / 標準ハッシュ併用**:
     - 同梱 Python スクリプトに依存せず、後続の `implement` / `tester` / `acceptance` 各担当が標準 VCS 参照とファイル単位 SHA-256（`Get-FileHash -Algorithm SHA256`）および read-only 内容確認で独立に同一性を検証できる方式を採用。
   - **照合結果**:
     - OS / シェルおよびツールチェーン版（§1）: **自己申告のみ（未照合）**（※`WP-7` / `acceptance` にて `dart analyze` / `dart test` / `mise run build` 実行により検証予定）
     - 基準製品ソース版 Git HEAD `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（`packages/**` 未コミット変更 `0` 件）: **照合済み（一致：計画 `ready` 時点）**
     - 計画版 `r1` 文書一式（11 ファイル）＋ `docs/cheatsheet/llm_vision_multimodal.md` の実在・サイズ・SHA-256、および ID 一意性（`REQ-01`〜`REQ-09`、`D-1701`〜`D-1713`、`WP-1`〜`WP-7`）: **照合済み（一致：計画 `ready` 時点）**
     - 既存テスト資産件数 `125` 件および `packages/agent_workbench/web/**` `10` 件: **照合済み（一致：計画 `ready` 時点）**

5. **変更履歴（ready 以降）**:
   - `2026-12-15` / 初回計画 `ready`（計画版 `r1`）確定 / `PT-01`〜`PT-05b` 完了に伴い基準ソース版 `8c8265d8a046d1d838d0eae5473ab67412ee39fe`・計画文書 `r1` SHA-256・既存テスト資産初期件数（`125` 件）を記録 / 再確認範囲: なし / 影響を受ける試験結果: なし。
