# 環境宣言（Environment Manifest）

> 対象プラン: `docs/plan_20270101_ring1_tool_assist_approval_verification/`（区分: `Full`）
> 作成日: `2027-01-01`（計画フェーズ `r1` 出発点 / 採用計画 `r2` / 受け入れ・完了処理最終化済み）
> 進捗正本: [90_status.md](./90_status.md)

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告＋コマンド採取確認済み）**:
   - **OS**: Windows 11 (64-bit) — `Microsoft Windows NT 10.0.26300.0`
   - **Shell**: PowerShell `7.6.11`（`pwsh`）
   - **ツールチェーン**:
     - `mise`: `2026.12.15 windows-x64 (2026-12-21)`
     - `dart`（`mise` 管理）: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
     - `jj`（Jujutsu VCS）: `jj 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412`
   - **実行ポリシー（`AGENTS.md` §1, §3 準拠・必須）**:
     - すべてのビルド・テスト・解析・`dart` コマンドはリポジトリルート（`E:\programming\AI_generative\fm-agent-kernel`）で **`mise run <task>`** または **`mise exec -- dart <args...>`** 経由で実行する（グローバル生 `dart` の直接呼び出し禁止）。
     - `packages/agent_workbench/web/` を編集した場合は必ず `mise run web:embed` を実行し、`mise run web:check` 合格を維持する（`packages/agent_workbench/lib/src/kanban_ui_assets.dart` の直接手編集禁止）。
     - AOT 3 `.exe` ビルド（`mise run build`）前に稼働中の `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` を終了する（Windows ファイルロックによる上書き失敗防止）。

2. **対象ソース版・成果物**:
   - **基準ソース版（実装ベースライン）**: `commitId=225cc101566f`（`changeId=qwzoqxrstlto`, `improbe kanban workflow`）
   - **計画作成時点の親コミット（`@-`）**: `commitId=9496042aa186`（`changeId=ptnknvkynxsk`, `ドキュメントメンテナンス`）
     - 補足: `90_status.md` 初期化時点では直前クローズ監査のドキュメント 4 ファイル（`README.md`, `README.en.md`, `docs/plan_index.md`, `docs/plan_20261218_kanban_bugfix_and_chat_session/90_status.md`）が `@` 上の未コミット変更だったが、その後 `ptnknvkynxsk` としてコミットされた。`packages/**` の変更は 0 件であり、`225cc101566f` と同一のプロダクトソース状態を維持している。
   - **計画作成時点の作業ツリー（`@`）**: `commitId=916a857a5ba2`（`changeId=qukzxqsowtlq`）
     - 変更範囲は `docs/plan_20270101_ring1_tool_assist_approval_verification/**` と `docs/plan_index.md` のみ（`packages/**` 変更 0 件）。
   - **受け入れ対象版（`ACC-01` 合格版）**: `commitId=11c8f06740e0df7c0e89d0cb387fc5edf26a139f`（`changeId=qukzxqsowtlq`）
     - 17 パッケージ構成（新規 Ring 1 サービス 3 本: `agent_tool_assist`, `agent_auto_approval`, `agent_verification`）、`agent_wire`/`agent_drivers`/`agent_runtime`/`agent_acp`/`agent_workbench` 統合、`pubspec.yaml`/`mise.toml` 同期、Web UI アセット再埋め込み（`web:check` OK）完了版。
   - **AOT ビルド成果物（`mise run build`・3 `.exe` 実測サイズ／SHA-256）**:
     - `build/agent_os_daemon.exe`: `14,763,520` bytes / SHA-256 `69AA35DDC4E2DAB96BE134ACD1523F903C0B2A9E26103EF4DFC2A27E0BF7E70F`
     - `build/acp_cli_client.exe`: `8,438,784` bytes / SHA-256 `376C480FDCA8C60FAF2350203870DD03954335A662B533859DD13960D7AEA92E`
     - `build/acp_kanban_app.exe`: `8,230,912` bytes / SHA-256 `DD46EE506FA0DFAD767ED7ED477B2D541398E14BAACA3391EA812AC5CA79756B`
   - **Ring 0 非変更境界（`REQ-01`）**:
     - 対象範囲: `packages/agent_kernel/**`
     - 照合方法: `jj diff --from 225cc101566f --to @ -- packages/agent_kernel`（および `--from @- --to @`）が空出力（0 files changed, 0 insertions, 0 deletions）であることを実装完了時・受け入れ時に独立照合する。
   - **計画文書一式（起点: `E:\programming\AI_generative\fm-agent-kernel\docs\plan_20270101_ring1_tool_assist_approval_verification\`）**:
     - `10_claim.md`: `6,374` bytes（照合済み）
     - `20_app_requirement.md`: `10,655` bytes（照合済み）
     - `30_requirement.md`: `20,055` bytes（照合済み・全 17 REQ・未確定 0 件）
     - `40_specification.md`: `15,459` bytes（照合済み・`[D-4001]`〜`[D-4305]` マップ）
     - `42_spec_tool_assist.md`: `14,111` bytes（照合済み・`[D-4101]`〜`[D-4104]`）
     - `42_spec_auto_approval.md`: `19,235` bytes（照合済み・`[D-4201]`〜`[D-4205]`）
     - `42_spec_verification.md`: `14,431` bytes（照合済み・`[D-4301]`〜`[D-4305]`）
     - `90_status.md`: `14,323` bytes（進捗正本・計画進行に応じて Lv.2 leader が更新）
     - `41_work_packages.md` / `env_manifest.md`: 本タスク（`PT-03`）で新規作成。
   - **特定・照合方法**: `jj log -r '@'` / `jj status` / `jj diff --from 225cc101566f --to @ --stat` による VCS 参照確認、および `Get-ChildItem docs/plan_20270101_ring1_tool_assist_approval_verification` によるファイル実在・バイト数・本文内容の独立確認。

3. **テスト資産・fixture**:
   - **対象範囲**: `E:\programming\AI_generative\fm-agent-kernel\packages\**\*_test.dart`
   - **期待件数・出所 / 確認件数**:
     - 基準時点（14 パッケージ）: **`250` ファイル**（PowerShell `(Get-ChildItem -Path packages -Recurse -Filter "*_test.dart").Count` により実測確認済み）
     - 実装完了・受け入れ時点（17 パッケージ）: **`262` ファイル**（基準 `250` ファイル ＋ 新規 `12` ファイル［`agent_tool_assist` 4 + `agent_auto_approval` 2 + `agent_verification` 4 + `agent_acp` 1 + `agent_workbench` 1］、PowerShell 実測確認済み）
   - **対象参照**: `commitId=225cc101566f`（`packages/**` は `@- = 9496042aa186` と同一）配下の既存 `packages/*/test/` 一式。
   - **特記事項**:
     - 外部クラウド LLM API への実課金リクエストは対象外（`REQ-17`）。
     - Decision 評価テストおよび AOT E2 スモークには、モック `RuntimeDecisionEvaluationPort` およびローカル loopback HTTP モックサーバーを使用する。
     - `agent_verification` の無菌室テスト・E2 スモークには一時 `jj` リポジトリ（テスト一時ディレクトリまたは `.planworks/` 配下）を使用し、実行後に `ws-verify-*` および一時ディレクトリを必ず回収する。
     - API キー等の秘密情報は `.env` やテストコードに直書きしない（`.env` / `.planworks/` / `build/` は `.gitignore` 対象）。

4. **採取・突合手段と結果**:
   - **使用手段**: `jj`（`jj log`, `jj status`, `jj diff`）、`mise`（`mise --version`, `mise exec -- dart --version`）、および PowerShell 標準コマンドレット（`Get-ChildItem`）による直接採取。
   - **機械 ID を使わない理由と代替照合方法**: 任意の Python 機械 ID 生成スクリプトは不使用。本リポジトリは Jujutsu (`jj`) ネイティブであり、`commitId` / `changeId`・`jj diff`・ファイル実測バイト数・テストファイル件数・本文照合で独立した read-only 照合が完結するため。受け入れ担当（`fm-dev-acceptance`）は同一の `jj` / PowerShell 手順で独立再照合を行う。
   - **照合結果（2027-01-01 計画時点）**:
     - ツールチェーン稼働（`mise 2026.12.15`, Dart `3.14.1`, `jj 0.48.0`）: **照合済み（一致）**
     - 計画文書 7 本（`10`/`20`/`30`/`40`/`42`×3）の実在・バイト数: **照合済み（一致）**
     - 現行テストファイル件数（`250` ファイル）: **照合済み（一致）**
     - `packages/agent_kernel` 差分 0 行（`225cc101566f` および `@-` 基準）: **照合済み（一致）**
     - OS / Shell 環境情報: 自己申告＋コマンド採取確認済み
   - **照合結果（2027-01-01 独立受け入れ `ACC-01`［`91ab7af2`］および完了処理 `REL-01` 最終照合）**:
     - 受け入れ対象版 `commitId=11c8f06740e0df7c0e89d0cb387fc5edf26a139f`（`changeId=qukzxqsowtlq`）: **照合済み（一致）**
     - テスト資産件数 `262` ファイル（基準 `250` ＋ 新規 `12`）: **照合済み（一致）**
     - AOT 3 `.exe` サイズ・SHA-256（`agent_os_daemon.exe` `14,763,520` / `69AA35...`、`acp_cli_client.exe` `8,438,784` / `376C48...`、`acp_kanban_app.exe` `8,230,912` / `DD46EE...`）: **照合済み（一致）**
     - Ring 0（`packages/agent_kernel`）差分 0 行（`jj diff --from 225cc101566f --to '@' -- packages/agent_kernel` 空出力）: **照合済み（一致）**
     - 独立受け入れ `ACC-01`（`91ab7af2`）判定結果: 全 15 `今回実装` REQ（`REQ-01`〜`REQ-15`） **`pass`**

5. **変更履歴（ready 以降）**:

| 日時 | 変更項目 | 理由 | 再確認範囲 | 影響を受ける試験結果 |
| :--- | :--- | :--- | :--- | :--- |
| `2027-01-01` | 初版作成（計画 `r1` 出発点） | `PT-03` 計画確定に伴う環境宣言作成 | 全 15 `今回実装` REQ（`REQ-01`〜`REQ-15`） | なし（実装未着手） |
| `2027-01-01` | 採用計画 `r2 ready` → `WP-1`〜`WP-4`・`WP-3A-fix1` 実装完了（`commitId=11c8f06740e0df7c0e89d0cb387fc5edf26a139f`） | 17 パッケージ化（新規 Ring 1 3 サービス追加）・テスト資産 250→262 ファイル・AOT 3 `.exe` リビルド・既存 5 統合テスト追従 | 全 15 `今回実装` REQ（`REQ-01`〜`REQ-15`）・Ring 0 差分 0 行・AOT 3 `.exe` | `WP-4` / `WP-3A-fix1` で再実行合格（Ring 0 差分 0 行維持） |
| `2027-01-01` | 独立受け入れ `ACC-01`（`91ab7af2`）全 15 REQ `pass` 確定および `REL-01` 最終化 | 受け入れ対象版・テスト資産 262 件・AOT 3 `.exe` ハッシュ・Ring 0 差分 0 行の最終照合と記録確定 | 現行ドキュメント（As-Built）同期および `.planworks/` クリーンアップ | 製品コード・テスト変更なし（`ACC-01` 全 15 REQ `pass` 有効維持） |
