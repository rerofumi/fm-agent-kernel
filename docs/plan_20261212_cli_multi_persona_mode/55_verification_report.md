# 55_verification_report.md — WP-6 最終統合検証レポート（`E1` / `E2` / `E3` 証跡）

- **プラン**: `docs/plan_20261212_cli_multi_persona_mode/`（採用計画版 `r1`、区分 `Full`、`worklog: disabled`）
- **担当役**: `fm-dev-tester`（Lv.3 テスト設計・実行担当）
- **対象 WP / REQ / 設計 ID**: `WP-6` / `REQ-01` 〜 `REQ-08` 全件 / `D-1601` 〜 `D-1616` 全件
- **検証日時**: `2026-12-12`
- **実行環境**: Windows 11 (64-bit) / PowerShell / `mise 2026.12.6` / Dart SDK `3.14.1` (`windows_x64`) / `jj` (`C:\Users\rero2\AppData\Local\Microsoft\WinGet\Packages\jj-vcs.jj_Microsoft.Winget.Source_8wekyb3d8bbwe\jj.exe`)
- **対象ソース版**: Git `HEAD` `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` + `WP-1` 〜 `WP-5` 変更一式（製品 `.dart` 12 ファイル＋新規 `*_test.dart` 6 ファイル＋現行文書 5 ファイル＝計 23 ファイル、未変更の既存テスト 119 ファイル維持）
- **外部クラウド LLM 通信**: **0 回**（`E2` 実機観測はすべてローカルループバック決定論的 HTTP モック `http://127.0.0.1:<port>/v1` を使用）

> [!NOTE]
> 本レポートは `fm-dev-tester` による検証実行・実機観測・構造照合の事実記録（`E1` / `E2` / `E3`）であり、`REQ-01` 〜 `REQ-08` の独立受け入れ判定（`Acceptance: pass / fail`）は後続の `fm-dev-acceptance` が本証跡と正本仕様を照合して行う。

---

## 検証サマリ（`WP-6` 完了条件 ①〜⑥）

| # | 検証項目（`41_work_packages.md` §3 WP-6） | 証跡区分 | 実行結果 | 主要アンカー |
| :---: | :--- | :---: | :---: | :--- |
| ① | Web 埋め込みアセット一致確認（`embed_web_assets.dart --check`） | `E1` | **一致（`exitCode == 0`）** | `WP6-E1-WEB-CHECK` |
| ② | 全 7 パッケージ静的解析（`dart analyze`） | `E1` | **一致（`No issues found!`, `0 issues`）** | `WP6-E1-ANALYZE` |
| ③ | 単体 AOT 3 `.exe` 最新ソース再ビルド（`mise run build`） | `E1` | **一致（3 `.exe` 全生成, `exitCode == 0`）** | `WP6-E1-AOT-BUILD` |
| ④ | 全 7 パッケージ自動テスト一括実行（125 テストファイル） | `E1` | **一致（`--concurrency=4` 一括 `+830`, `0 fail / 0 skip`, `exitCode == 0`）※注記あり** | `WP6-E1-ALL-TESTS` |
| ⑤ | 形態 A（`dart run` JIT）＆形態 B（クリーン `PATH` 単体 `build/acp_cli_client.exe`）実機観測 | `E2` | **一致（両形態で (a)〜(d) 全シナリオ観測成功）** | `WP6-E2-MODE-A` / `WP6-E2-MODE-B` |
| ⑥ | `E3` 最終構造・文書照合と `.planworks/` 一時領域清掃 | `E3` | **一致（外部依存増 `0`、`agent_acp.dart` 無変更、5 文書整合、過剰断定 `0` 件、清掃完了）** | `WP6-E3-STRUCTURE-DOCS` |

---

## ① Web 埋め込みアセット一致確認（`WP6-E1-WEB-CHECK`）

- **コマンド**: `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`
- **期待結果**: `exitCode == 0`、埋め込み済み `kanban_ui_assets.dart` と `packages/agent_workbench/web/` ソースが一致すること。
- **観測結果**:
  ```text
  [embed_web_assets] OK: kanban_ui_assets.dart matches web/ sources (463681 bytes, LF).
  WEB_CHECK_EXIT=0
  ```

---

## ② 全 7 パッケージ静的解析（`WP6-E1-ANALYZE`）

- **コマンド**: `mise exec -- dart analyze`
- **期待結果**: 全 7 パッケージで `No issues found!`（`0 issues`）、`exitCode == 0`。
- **観測結果**:
  ```text
  Analyzing fm-agent-kernel...
  No issues found!
  ANALYZE_EXIT=0
  ```

---

## ③ 単体 AOT 3 `.exe` の最新ソースからの再ビルド（`WP6-E1-AOT-BUILD`）

- **コマンド**: `mise run build`
- **期待結果**: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の全 3 バイナリが最新ソースからエラーなく再生成されること（`exitCode == 0`）。
- **観測結果**: `BUILD_EXIT=0`（所要 `13.22s`、`build:kanban` `2.89s` / `build:cli` `4.74s` / `build:daemon` `9.35s`）。生成バイナリのメタデータおよび SHA-256 は以下の通り。

| バイナリ | 生成日時 | ファイルサイズ | SHA-256 |
| :--- | :--- | ---: | :--- |
| `build/acp_cli_client.exe` | `2026-12-12 16:55:28 +09:00` | `7,991,296 bytes` | `FDB575B1AA7B9C05EC52102135C76D0AB92E5C63D7CC5172B5411C885C9BA5C3` |
| `build/acp_kanban_app.exe` | `2026-12-12 16:55:26 +09:00` | `7,884,288 bytes` | `82DEDF33CED6E1294456DE834BBF4F051493C38DCB20BA95134AF33A44D7E0BC` |
| `build/agent_os_daemon.exe` | `2026-12-12 16:55:33 +09:00` | `12,551,680 bytes` | `EC23961F9C203FCA0827EBDC3D218C0614F2D8A022BDF4985A4D602D274FFD95` |

---

## ④ 全 7 パッケージ自動テスト一括実行（`WP6-E1-ALL-TESTS`）

### 4.1 テストファイル件数照合

- **確認結果**: `TEST_FILE_COUNT=125`（基準版 119 ファイル＋本プラン新規 6 ファイル＝計 125 ファイル。既存テストの削除・変更・skip なし）。
  - `agent_acp`: `22`（新規 5: `cli_state_and_server_resume_test.dart`, `cli_personas_history_workspace_test.dart`, `cli_kanban_and_shared_board_test.dart`, `cli_mode_and_routing_test.dart`, `cli_foundation_fixes_and_rpc_test.dart`）
  - `agent_domain`: `4`
  - `agent_drivers`: `36`
  - `agent_kernel`: `21`
  - `agent_runtime`: `30`
  - `agent_wire`: `3`（新規 1: `workspace_mode_resolver_test.dart`）
  - `agent_workbench`: `9`

### 4.2 テスト実行結果（一括実行＋並列負荷タイムアウトの事実記録）

1. **初回実行（並列数デフォルト）**:
   - コマンド: `mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
   - 観測結果: `02:54 +827 -3: Some tests failed.`（`TEST_EXIT=1`）
   - 失敗 3 件の内訳（いずれも本プラン未変更の既存 `jj` 並列ワークスペース／ネスト `dart test` 実行テストにおけるデフォルト 30 秒タイムアウト超過）：
     - `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart`: `high-frequency concurrent updates across 3+ workspaces keep jj op log strictly linear (parent count == 1)`（30s timeout）
     - `packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart`: `Path A: LeadAgent merges conflicting WorkspaceWorkers...`（30s timeout）
     - `packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart`: `parallel Isolate WorkspaceWorkers edit Pub Workspaces independently...`（30s timeout）
   - 本プラン変更・新規追加テスト（`agent_wire`, `agent_acp`, `agent_workbench` 全件および `stage3_architecture_and_purity_test.dart` `E3-1`〜`E3-5`）は初回から全件 pass。
2. **タイムアウト 2 ファイルの単独再実行**:
   - コマンド: `mise exec -- dart test packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart`
   - 観測結果: `01:13 +12: All tests passed!`（`RERUN2_EXIT=0`, `0 fail / 0 skip`）
3. **全 7 パッケージ 125 ファイル一括実行（`--concurrency=4` で CPU 過負荷を回避）**:
   - コマンド: `mise exec -- dart test --concurrency=4 packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
   - 観測結果: `05:24 +830: All tests passed!`（`FULL_TEST_C4_EXIT=0`, **`830 passed / 0 failed / 0 skipped`**）
   - `stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5`（`agent_wire` / `agent_workbench` 純度、CLI 必須 4 ファイル＆バックドア語ゼロ、クリーン `PATH` 単体 AOT 3 バイナリ起動・`stdout` NDJSON 純度）を含め、全 125 ファイル全件が単一コマンド実行で 100% pass したことを観測。

---

## ⑤ 形態 A（`dart run` JIT）＆形態 B（クリーン `PATH` 単体 `build/acp_cli_client.exe` AOT）実機観測（`E2`）

### 5.1 観測条件・分離環境

- **一時リポジトリ・フィクスチャ配置**: `.planworks/e2_tmp/` 配下に独立した 3 つの `.jj` リポジトリ（`normal_repo`, `other_repo`, `bot_home`［`SOUL.md`, `profile.yaml`, `profiles/reviewer/` 定義済み］）、秘密マーカー入り入力ファイル `secret_note.md`（内容: `SECRET_E2_BOARD_MARKER_7749\n日本語の共有メモ行2`）、および `#` コメント行を含むバッチファイルを生成して実行（観測完了後に全削除済み）。
- **ローカル決定論的 HTTP モック**: `127.0.0.1:61809`（`/v1/models`, `/api/tags`, `/api/ps`, `/api/show`, `/api/chat` 応答）を同一実行プロセス内で起動し、`--ollama-url http://127.0.0.1:61809/v1` 経由で接続（合計 14 件の決定論的チャット応答を処理、外部クラウド API 通信 0 回）。
- **形態 A（`WP6-E2-MODE-A`）**: `mise exec -- dart run packages/agent_acp/bin/acp_cli_client.dart ...`（子デーモン: `dart.exe` 経由で `agent_os_daemon.dart` を起動）。
- **形態 B（`WP6-E2-MODE-B`）**: `PATH` を `C:\Windows\System32;C:\Windows;C:\Users\rero2\AppData\Local\Microsoft\WinGet\Packages\jj-vcs.jj_Microsoft.Winget.Source_8wekyb3d8bbwe` のみに制限（`includeParentEnvironment: false`）し、`build\acp_cli_client.exe` を直接実行。
  - **クリーン `PATH` 実測確認**:
    ```text
    [Clean PATH check] where dart=1, where mise=1, where jj=0 (C:\Users\rero2\AppData\Local\Microsoft\WinGet\Packages\jj-vcs.jj_Microsoft.Winget.Source_8wekyb3d8bbwe\jj.exe)
    ```
  - **隣接 AOT デーモン自動解決の確認**: 全シナリオの起動バナーにて `Daemon : E:\programming\AI_generative\fm-agent-kernel\build\agent_os_daemon.exe` を観測。

### 5.2 シナリオ別観測結果（形態 A / 形態 B 対比）

| シナリオ | 対応 REQ | 形態 A (`dart run`) 終了コード・観測要点 | 形態 B (クリーン `PATH` `.exe`) 終了コード・観測要点 |
| :--- | :---: | :--- | :--- |
| **(a1) 通常 `.jj` Single モード起動＋`/help`・`/diff @-`・`/rpc runtime_settings_get`** | `REQ-01`, `REQ-06` | `exitCode=0`。バナー `Mode : single (mode_a)`、`[Single Agent Mode (mode_a) Commands]`、`[Diff] rev=@- conflicts=false`（`hello.txt` unified diff）、`/rpc runtime_settings_get` 整形 JSON 出力 | `exitCode=0`。形態 A と完全一致（`Daemon : ...\build\agent_os_daemon.exe`） |
| **(a2) Bot Home 内 `--mode single` 強制起動** | `REQ-01` | `exitCode=0`。バナー `Mode : single (mode_a)`、`/workspace status` で `botHome=(none) target=single (mode_a)` を観測 | `exitCode=0`。形態 A と完全一致 |
| **(a3) Single モード `/board list` 拒否＋未知 `/borad` 拒否（`--fail-on-error`）** | `REQ-01`, `REQ-06` | `exitCode=1`。`[Mode Error] Command "/board" is only available in Multi-Persona Bot mode ...` および `[Command Error] Unknown slash command "/borad" (type /help for available commands).` を出力 | `exitCode=1`。形態 A と完全一致 |
| **(a4) 不正 `--mode invalid_mode`** | `REQ-01` | `exitCode=64`。`stderr`: `Invalid --mode "invalid_mode": expected auto, single, or bot.` | `exitCode=64`。形態 A と完全一致 |
| **(a5) 不在 `--batch-file`** | `REQ-06` | `exitCode=64`。`stderr`: `Invalid --batch-file: file does not exist or is not a regular file: ...` | `exitCode=64`。形態 A と完全一致 |
| **(b1) Bot Home `--bot-home` 省略自動検出（`mode_b`）＋`/help`・`/personas`・`/personas inspect reviewer`** | `REQ-01`, `REQ-05` | `exitCode=0`。`[acp_cli_client] Auto-detected Bot Home: ...`、バナー `Mode : bot (mode_b)` / `Target : group (chat:group)`、`[Multi-Persona Bot Mode (mode_b / mode_c) Commands]`、`[Personas] ... count=2`、`[Persona Inspect] @reviewer`（4 定義ファイル `exists=true`・モデル解決詳細） | `exitCode=0`。形態 A と完全一致 |
| **(b2) 外部 `--cwd`（`mode_c`）＋`group` 対話 ⇔ `/use @reviewer` 1:1 往復＋`/history`＋`/workspace [status\|browse\|switch]`** | `REQ-01`, `REQ-02`, `REQ-05` | `exitCode=0`。バナー `Mode : bot (mode_c)`。`group` 対話で `[@default]` / `[@reviewer]` 識別出力＆収束サマリ `[Group Round] turns=6/6 pass=0 stopReason=max_bot_turns_reached speakers=[default, reviewer, ...]`。`/use @reviewer`（`session=sess_8_a253`）→ 1:1 応答 → `/status` → `/use group` → `/use @reviewer` → `/status` で **同一 `session=sess_8_a253` 維持**。`/history group --limit 5`（5 件）＆`/history --limit 5`（`chat:direct:reviewer` 2 件）。`/workspace browse`（`[jj,bot,git]` / `[jj,git]` タグ）＆`/workspace switch`（`other_repo` へ切替反映） | `exitCode=0`。形態 A と完全一致（`session=sess_8_a253` 往復維持、`/history` 蓄積確認、`/workspace switch` 反映） |
| **(c) `/kanban create` → `list` → `transition` → `show`（`[Kanban Event]`＋`discussionLog`）** | `REQ-03` | `exitCode=0`。`[Kanban Create] cardId=card_e2_modea`、`[Kanban Event] kind=card_created` / `kind=card_transitioned`（`backlog->blocked`, `blocked->backlog`）、`/kanban show` で `discussionLog (3)`（作成＋遷移コメント 2 件の全文）を観測 | `exitCode=0`。`card_e2_modeb` 作成・一覧（計 2 件）・遷移・`[Kanban Event]`・`discussionLog (3)` 全文を観測 |
| **(d1) `--batch-file`（`#` コメント含）`/board list` → `append --file`（D-3 本文非露出）→ `active` → `read --raw`** | `REQ-04`, `REQ-06` | `exitCode=0`。`#` コメント行スキップ、`[Shared Board Event] kind=board_created ... chars=38`、`[Shared Board Append] boardId=memo_e2_modea created=true ... chars=38`、`[Shared Board Active] activeBoardId=memo_e2_modea`。**`append`・`active`・イベント通知出力への秘密マーカー `SECRET_E2_BOARD_MARKER_7749` 出現回数 = `0` 回**。続く `--quiet` `/board read memo_e2_modea --raw` で `SECRET_E2_BOARD_MARKER_7749\n日本語の共有メモ行2` が完全一致で取得完了 | `exitCode=0`。既存 `memo_e2_modea` がアクティブの状態で `memo_e2_modeb` を `append` した際、`created=true activeBoardId=memo_e2_modea`（`setActive=false` 維持）を観測後、`/board active memo_e2_modeb` で切替。**秘密マーカー出現回数 = `0` 回**、`/board read --raw` 完全一致 |
| **(d2) `--quiet` + `--fail-fast` で非存在ボード `read` 時即停止** | `REQ-04`, `REQ-06` | `exitCode=1`。バナー抑止、`[Shared Board Error] (-32602 ENOENT:SHARED_BOARD_NOT_FOUND) Shared board "nonexistent_board_9999" was not found.` のみ出力し、後続の `/rpc runtime_settings_get` が実行されず即終了 | `exitCode=1`。形態 A と完全一致（後続 `/rpc` 未実行） |

---

## ⑥ `E3` 最終構造・文書照合と一時領域清掃（`WP6-E3-STRUCTURE-DOCS`）

1. **7 パッケージ `pubspec.yaml` 変更 0 件**:
   - `git diff --name-only -- pubspec.yaml packages/*/pubspec.yaml` -> 出力 0 行（新規外部 Pub 依存追加なし）。
2. **`packages/agent_acp/lib/agent_acp.dart` 無変更**:
   - `git diff --name-only -- packages/agent_acp/lib/agent_acp.dart` -> 出力 0 行（公開 export 境界不変）。
3. **変更ファイル集合照合（`git status --short`）**:
   - 基準版 `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` からの製品・文書・テスト差分は、`41_work_packages.md` §1.3 の排他所有権マトリクスに定義された 23 ファイル（製品 12 ファイル＋現行文書 5 ファイル＋新規テスト 6 ファイル）と完全一致（他に計画管理ファイル `docs/plan_index.md`, `docs/plan_20261212_cli_multi_persona_mode/` のみ）。
4. **`REQ-07` 対象 5 文書の実装整合・日英同義・リンク・過剰断定照合**:
   - `README.md` / `README.en.md`: 「運用上の注意」/「Operational Notes」に 3 点（① 同一 Bot ホームへの複数 `agent_os_daemon` 同時起動禁止・整合性非保証・非サポート、② `/board read` の本文標準出力と CI ログ等への露出注意、③ `actorType`/`actorId` の `human`/`human` 固定と非監査性）および `build/acp_cli_client.exe` の Single / Multi-Persona Bot 2 モード起動例が日英同義で記載されていることを確認。
   - `docs/ref_cli.md`: `AcpCliRunner.buildArgParser()` の全 26 オプション／フラグ（`--mode`, `--cwd`/`-c`, `--daemon`, `--model`/`-m`, `--default-model`, `--reasoning-effort`, `--bot-home`, `--persona`, `--context-id`, `--resume-session`, `--ollama-url`, `--max-steps`, `--kanban-max-steps`, `--max-syscalls`, `--skills-dir`, `--max-context-tokens`, `--mcp-server`, `--batch-file`, `--batch-commands`, `--permission-policy`, `--quiet`/`-q`, `--verbose`/`-v`, `--fail-on-error`, `--fail-fast`, `--no-color`, `--help`/`-h`）および全モード別スラッシュコマンド・安全既定値（`mode=append`, `setActive=false`, 本文非露出, timeout 非再試行）・終了コード（`0` / `1` / `64`）が実装と一致していることを確認。
   - `docs/cheatsheet/shared_board_cli_ops.md` ＆ `docs/cheatsheet/index.md`: `shared_board_cli_ops.md` の実在（`Test-Path == True`）、単一 daemon 内 `_boardMutex` 直列化・別 daemon 間 last-write-wins 非サポート境界（再現試験未実施）・D-2/D-3 責務分離・`human/human` 監査限界の記載、および `index.md` からの相対リンク整合を確認。
   - 過剰断定表現検索（対象 5 文書に対し `未再現なので安全|未再現だから安全|再現していないので安全|実害はない|実害はありません|問題ない|not reproduced.*safe|safe because.*not reproduced`）: **`OVERCLAIM_HITS=0`**。
5. **`.planworks/` 一時領域清掃**:
   - `.planworks/e2_tmp` および `.planworks/wp6_e2_driver.dart` を削除し、`Get-ChildItem .planworks -Force` が 0 件（空）であることを確認。

---

## 未確認・スコープ外事項（`30_requirement.md` §4.2 準拠）

- 外部有償クラウド LLM API へのライブ課金通信、複数 `agent_os_daemon` プロセス間同時書き込み再現試験（非サポート運用前提）、新規性能ベンチマーク数値評価は合意済み対象外のため未実施。
- 全 125 テストファイルのデフォルト並列実行時のみ、本プラン未変更の既存 `jj`/ネスト `dart test` テスト 3 件が 30 秒タイムアウトとなったが、単独実行（`+12`, `0 fail`）および `--concurrency=4` での全 125 ファイル一括実行（`+830`, `0 fail / 0 skip`）で 100% pass を確認済み。
