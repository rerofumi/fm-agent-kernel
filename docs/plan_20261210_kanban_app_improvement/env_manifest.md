# 環境宣言（Environment Manifest）— `plan_20261210_kanban_app_improvement`

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 / Windows PowerShell 5.1`
   - ツールチェーン管理: `mise`（`mise.toml` による Dart SDK / タスク管理、`jj` ワークスペース連携）

2. **対象ソース版・成果物**:
   - **対象参照**:
     - 基準製品ソース版: Git HEAD commit `0fd86710adcff3882b6bd03631b38d42cdc4d866`（`packages/**`, `pubspec.yaml`, `mise.toml` に未コミット変更 `0` 件）
     - 初回計画版 `r1`（`ready` 確定版）の計画文書一式（`docs/plan_20261210_kanban_app_improvement/` 配下、SHA-256 記録）:
       - `00_memo.md`: `d044d825c3abae2cdd1177a11508c7befaa5ffed68892a639348b99839dabcb6` (2,329 bytes)
       - `10_claim.md`: `3192ff433f660dfbc4746b24fed7fcc5a25bc17827aacdc3a0edc94a0898e160` (21,832 bytes)
       - `20_app_requirement.md`: `3d136cd96a1a90b1cd99be069d5d59e1742ff45cd1a59a97a671d13c1a4206da` (19,140 bytes)
       - `30_requirement.md`: `cf5cbda376faa385fc69dba6788a22e37e9990e77dd4cc72113c36dd99b31226` (51,225 bytes)
       - `40_specification.md`: `afc203269b42a89855ccf4c2be2c0ef587c5b944fbeb547c16e09318766a1d8f` (15,244 bytes)
       - `41_work_packages.md`: `e0148026aefde8d259ba0df0c1e1a96e07846a460fb9ea6da9098599f0c85c47` (61,876 bytes)
       - `42_spec_model_and_runtime_limits.md`: `a7409d23b3a31e5c8f05a07d648a057098db77011e0b762b6c38c2ddc14f5c48` (28,530 bytes)
       - `42_spec_board_review_and_resume.md`: `dd61f21f00298752d93303277590e5c354f4d4931b113da90ba305fbf18127cc` (30,692 bytes)
       - `42_spec_acp_workbench_and_ui.md`: `38f56ab14683665b368df8068cf15807e447675211005628e0e9bdb624862351` (39,902 bytes)
       - `50_review_notes.md`: `2af0cf2eb9ffd5de568bc3072a9f3927bad9b90a6f920b97d3c088426c71b827` (57,752 bytes)
       - `60_review_packet.md`: `f8c5aeef33273613a2e7001de1673c981e783fbaec76be6cbc4e3e2c8d5f170c` (12,750 bytes)
   - **対象範囲**:
     - リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` を起点とする 7 パッケージ（`packages/{agent_wire,agent_kernel,agent_domain,agent_drivers,agent_runtime,agent_acp,agent_workbench}`）、ルート設定（`pubspec.yaml`, `mise.toml`）、生成実行バイナリ（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）、および本プランディレクトリ `docs/plan_20261210_kanban_app_improvement/`。
   - **特定・照合方法**:
     - VCS 参照（`git rev-parse HEAD` と `git status --short` / `git diff`）による製品コード基準版および実装差分の確認、ならびに PowerShell 標準 `Get-FileHash -Algorithm SHA256` による計画文書 `r1` の内容ハッシュ照合。

3. **テスト資産・fixture**:
   - **対象範囲**: リポジトリルート起点 `packages/*/test/*_test.dart`（全 7 パッケージのテストスイート）および `packages/agent_workbench/web/**`（埋め込み対象 Web アセット厳密 10 ファイル）。
   - **期待件数・出所 / 確認件数**:
     - 計画 `ready` 時点（Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866`）の既存 `*_test.dart` ファイル数: **`112` 件**（確認件数 `112` 件、未コミット変更 `0` 件）。
     - 埋め込み対象 `packages/agent_workbench/web/` ソースファイル数: **`10` 件**（`index.html`, `styles.css`, `js/01..08.js`）。
     - 実装工程（`WP-1`〜`WP-5`）では、`41_work_packages.md` §1.3 に定義した新規テスト 7 ファイルの追加と、`[D-1519]` §5.2 で特定済みの既存 2 テスト（`model_resolver_six_stage_and_inspect_test.dart`, `actor_session_and_resume_test.dart`）の期待値更新が予定されている。
   - **対象参照**: Git commit `0fd86710adcff3882b6bd03631b38d42cdc4d866` 収録の `packages/*/test/**` および `packages/agent_workbench/web/**`。
   - **特記事項**:
     - 外部有償クラウド LLM API へのライブ課金通信は一切行わず、テストおよび実機観測（`E2`）用の LLM 応答・故障注入はすべてインメモリフェイクドライバまたはローカルループバック決定論的 HTTP モックサーバーで分離実行する（本番 API キーやホスト環境変数への依存・汚染なし）。

4. **採取・突合手段と結果**:
   - **使用手段**: Git CLI（`git rev-parse HEAD`, `git status --short`）および Windows PowerShell 5.1 標準コマンドレット（`Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）。外部 Python ID 生成スクリプトは不使用。
   - **機械IDを使わない場合 / 標準ハッシュ併用**:
     - 同梱 Python スクリプトに依存せず、どの担当役も標準 VCS 参照とファイル単位 SHA-256（`Get-FileHash -Algorithm SHA256`）および read-only 内容確認で独立に同一性を検証できる方式を採用。
   - **照合結果**:
     - 基準 Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` における `packages/**` 未変更（差分 0 件）: **照合済み（一致）**
     - 既存テスト資産 `packages/*/test/*_test.dart` 件数（112 件）および `packages/agent_workbench/web/**`（10 件）: **照合済み（一致）**
     - 計画文書 `00_memo.md`〜`60_review_packet.md` 全 11 ファイルの実在・非空・SHA-256 採取: **照合済み（一致）**

5. **変更履歴（ready 以降）**:
   - `2026-12-10` / 初回計画 `ready`（計画版 `r1`）確定 / `PT-01`〜`PT-07` 完了に伴い基準ソース版・計画文書ハッシュ・テスト資産初期件数（112 件）を記録。
   - `2026-12-10` / 実装完了・受け入れ対象版（`WP-1`〜`WP-5` 統合後） / 基準 Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` に対する未コミット作業ツリー差分（製品コード＋既存テスト整合 4 ファイル＋新規テスト 7 ファイル追加で全 7 パッケージ `*_test.dart` 計 **119 ファイル・786 テスト**、`web/` 厳密 10 ファイル・`kanban_ui_assets.dart` 463,681 bytes LF 同期済み）および `mise run build` により最新再ビルドした単体 AOT 3 `.exe` を記録：
     - `build/agent_os_daemon.exe`: `12,551,680` bytes / SHA-256 `13C39E75442F658979A6A632D04FCC16A5629478B6F366B2D08F4C3E2DDBB4F3`
     - `build/acp_cli_client.exe`: `7,723,520` bytes / SHA-256 `88656F1FD1E3A1102EA8C3016968428A74F7A0B46D810EEAFBA536C64423CAC7`
     - `build/acp_kanban_app.exe`: `7,866,880` bytes / SHA-256 `6ABE7578724435F479602C633B7375082D627BBA05FBEFFB1B8F245A99CA88DB`
     - 再確認範囲・影響: 全 7 パッケージ `dart analyze` (`0 issues`)・全 7 パッケージ `dart test` (`119 ファイル 786 pass / 0 fail / 0 skip`)・形態 A（JIT）＆形態 B（正規 `build/acp_kanban_app.exe` クリーン `PATH` AOT）実機観測全項目 PASS 済み。独立 `fm-dev-acceptance` による read-only 照合対象。
