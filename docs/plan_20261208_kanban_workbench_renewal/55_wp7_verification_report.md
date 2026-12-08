# 55_wp7_verification_report.md — WP-7 最終独立統合検証レポート

- **実施日時**: `2026-12-08T15:46:04+09:00` 〜 `2026-12-08T16:10:28+09:00`
- **担当役**: `fm-dev-tester`（Lv.3 テスト専門役・独立検証セッション）
- **対象プラン / 採用計画版**: `docs/plan_20261208_kanban_workbench_renewal/` / `r1`（`WP-1` 〜 `WP-6` 全実装完了・凍結後の作業ツリー）
- **対象 WP / REQ / 設計 ID**: `WP-7` / `REQ-01` 〜 `REQ-10`（全 10 件） / `[D-1401]` 〜 `[D-1424]`（全 24 件）
- **対象ソース版（VCS 参照）**:
  - Git `HEAD`: `da974672b6170a4d0a960779866890e8176157a8`
  - `jj` Working Copy (`@`): `ursprkvv 9187d617`（`WP-1` 〜 `WP-6` 全実装差分反映済み、`packages/**` 改変禁止を厳守）
  - `jj` Parent (`@-`): `mwtosktv da974672 kanban app update plan`
- **実行環境**: `Windows 11 (64-bit) / Windows PowerShell 5.1 / mise 2026.12.0 / Dart SDK 3.14.1 (mise exec -- dart) / Jujutsu (jj) 0.48.0`

---

## 1. ステップ 1：Web アセット同期検査 ＆ AOT 3 `.exe` 先行再ビルド・SHA-256 採取

### 1.1 Web アセット同期検査（`embed_web_assets.dart --check`）

- **実行コマンド**: `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`
- **期待結果**: 終了コード `0`、`kanban_ui_assets.dart` と `packages/agent_workbench/web/**` 全 10 ファイルが LF 正規化で完全一致。
- **実際の観測**: 終了コード `0`
  - 出力: `[embed_web_assets] OK: kanban_ui_assets.dart matches web/ sources (377838 bytes, LF).`

### 1.2 AOT 3 `.exe` 強制再ビルド ＆ SHA-256 ハッシュ

- **実行コマンド**:
  ```powershell
  Remove-Item -Force build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -ErrorAction SilentlyContinue
  mise run build
  Get-Item build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe | Select-Object Name, Length, LastWriteTime
  Get-FileHash build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -Algorithm SHA256
  ```
- **実際の観測**: `BUILD_EXIT=0`（`Finished in 10.07s`）

| バイナリ | バイトサイズ | 生成時刻（JST） | SHA-256 ハッシュ |
| :--- | ---: | :--- | :--- |
| `build/agent_os_daemon.exe` | `12,454,912` | `2026/12/08 15:46:25` | `AFF68EB01254460B744DAA4FCE53AC0674B09BDD92EFD2A8ABB5D96DBE49B5C7` |
| `build/acp_cli_client.exe` | `7,723,008` | `2026/12/08 15:46:20` | `09D083962E0654EE34105881692214421317645AD7A841586987C17671CA3213` |
| `build/acp_kanban_app.exe` | `7,762,944` | `2026/12/08 15:46:19` | `567AB15F6D69F916DA256CCCF93141E79B2F40EE9CB614593928EA5B39471018` |

---

## 2. ステップ 2（`E1` / `E3`）：全 7 パッケージ静的解析・全自動テスト・構造照合

### 2.1 全 7 パッケージ静的解析（`E1`）

- **実行コマンド**: `mise exec -- dart analyze`
- **実際の観測**: `ANALYZE_EXIT=0`（`Analyzing fm-agent-kernel... No issues found!`、エラー・警告・info すべて `0` 件）

### 2.2 全 7 パッケージ自動テスト（`E1`）

| 実行コマンド | 結果 | 所見 |
| :--- | :--- | :--- |
| `mise run test`（既定並列度・既定 30s タイムアウト） | `+750 -2`（`TEST_EXIT=1`, `262.23s`） | 失敗 2 件はいずれも `packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart` の Path A / Path B における `TimeoutException after 0:00:30.000000`（高並列負荷時の 30s 超過）。 |
| `mise exec -- dart test packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart` | **`+4: All tests passed!`**（`WW_EXIT=0`, `01:08`） | 単独実行では Path A（約 20s）・Path B（約 24s）を含め全 4 件が機能不一致なく合格。 |
| `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` | **`+8: All tests passed!`**（`STAGE3_EXIT=0`, `00:11`） | `E3-1`〜`E3-5`、AOT 3 `.exe` 単体起動（`dart`/`mise` 除外 `PATH`）、NDJSON `stdout` 100% 純度、子 Isolate `print`/未捕捉例外隔離が全件合格。 |
| `mise exec -- dart test --timeout=2x packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test` | **`+752: All tests passed!`**（`TIMEOUT2X_TEST_EXIT=0`, `04:31`） | **全 7 パッケージ全 752 件が単一実行で `752 pass / 0 fail / 0 skip` 合格**。 |

### 2.3 アーキテクチャ純度・実装構造の独立照合（`E3`）

| 照合項目 | 確認方法・対象箇所 | 観測結果 |
| :--- | :--- | :--- |
| 7 パッケージ外部依存追加ゼロ | `git diff f9729a4fbbd6dd7965da2b2c1c380797009baaf3 -- pubspec.yaml packages/*/pubspec.yaml` | 差分 **`0` 行**（外部 Pub 依存追加ゼロ・7 パッケージ DAG 不変）。 |
| `web/**` 10 ファイル構成・`https?://` ゼロ・`.innerHTML` ゼロ | `packages/agent_workbench/web/**`（10 ファイル: `index.html`, `styles.css`, `js/01_state_and_api.js`〜`js/08_ws_and_init.js`）＋ `packages/agent_workbench/lib/src/kanban_ui_assets.dart` に対する `Select-String` | `WEB_FILE_COUNT=10`、`HTTP_HITS=0`、`INNERHTML_HITS=0`。 |
| `BoardCard` 完全イミュータブル＆6 カラム分類・順列比較 | `packages/agent_domain/lib/src/board_card.dart` | `@immutable`、全フィールド `final`、コレクションは `List.unmodifiable`、`resolveColumn()` で `needs_input`/`blocked`/`conflict`/`failed`/`hasConflicts` を独立 `BoardColumnKind.blocked` へ集約、`comparePriority` で `sortOrder -> createdAtUtc -> cardId` 順列比較。 |
| `VfsAclPolicyBuilder` 保護境界 | `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart` | `botHomeTaskReadOnlySubpaths` に `/workspace/board`, `/workspace/profiles`, `/workspace/shared_boards`（および `WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, `MEMORY.md`, `journal`, `skills`, `shared/skills`）を登録し、グループチャット（`isGroupChatSession`）では `/workspace` 全体を Read-Only 保護。 |

---

## 3. ステップ 3（`E2`）：2 形態実機観測 ＆ 別 PID 再起動復元検証

一時ハーネス（`.planworks/wp7_e2_harness.dart`：ローカルループバック決定論的 Mock Ollama `/api/chat` HTTP サーバー＋隔離実 `.jj` リポジトリ `repoA`, `repoB`, `botHome` および非 `.jj` ディレクトリ `not_a_repo`）を用いて、以下の **形態 A** および **形態 B** の双方で `WP-7` ステップ 3 の必須 6 項目を一気通貫実測した。

- **形態 A（開発実行形態）**: `mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart ...`
  - 初回起動: `KANBAN_READY url=http://127.0.0.1:56145/`、`daemonPid1=21340` → 再起動後 `daemonPid2=31092`（`daemonPid1 != daemonPid2`）
- **形態 B（単体 AOT 配布形態・クリーン `PATH`）**: `build\acp_kanban_app.exe`（隣接 `build\agent_os_daemon.exe` 自動起動）
  - クリーン `PATH`: `C:\Windows\System32;C:\Windows;C:\Users\rero2\AppData\Local\Microsoft\WinGet\Links`（Dart SDK・`mise` シム・クラウド API キー環境変数を完全除外）
  - 事前確認: `where.exe dart` → `exitCode=1`（失敗確認）、`where.exe jj` → `exitCode=0`（`C:\Users\rero2\AppData\Local\Microsoft\WinGet\Links\jj.exe`）
  - 初回起動: `KANBAN_READY url=http://127.0.0.1:56211/`、`daemonPid1=18280` → 再起動後 `daemonPid2=12644`（`daemonPid1 != daemonPid2`）

### 3.1 必須 6 項目チェックリスト実測結果（形態 A / 形態 B 双方 `PASS`）

| # | 検証シナリオ（対応 REQ） | 形態 A（`dart run`） | 形態 B（単体 `.exe` クリーン `PATH`） | 主な実観測事実 |
| :---: | :--- | :---: | :---: | :--- |
| 1 | `--bot-home` 未指定 Mode A (`U-05`) 起動・`KANBAN_READY` トークン非露出・`GET /` 3 ペイン DOM & `https?://` 0 件・CSRF なし `403`・`workspace/switch` 動的接続（`<botHome>`+`<repoA>` → `<repoB>` 無再起動切替・非 `.jj` `400` 拒否＆`<repoB>` 維持）（`REQ-01`, `REQ-02`, `REQ-10`） | **PASS** | **PASS** | `GET /` 200・`https?://` 0 件・`#pane-left-bots`/`#pane-center-chat`/`#pane-right-workspace`/`#btn-connect-bothome` 確認、未認証 `GET /api/state` `403`、動的アタッチ＆`<repoA> -> <repoB>` 中も `daemonPid1` 不変、非 `.jj` 拒否 `400` 後も `cwd == repoB` 維持。 |
| 2 | `POST /api/personas/create` & `update`（アイコン付き `architect`/`implementer`/`reviewer` 追加・`architect` 更新）→ 無再起動 `/api/personas` 反映 → プロファイル別シングルチャット分離（`REQ-03`, `REQ-08`） | **PASS** | **PASS** | 再起動なしで `GET /api/personas` に `Lead Architect`（`preset:sparkles`）・`implementer`・`reviewer` が反映。`GET /api/chat/history?mode=single&personaId=architect` / `implementer` が完全に分離保持され相互混入 0 件。 |
| 3 | `POST /api/chat/group/send` での `U-01` `@mention` 連鎖 → 会話停止時ラウンドロビン口挟み＆Bot による `sys_shared_board_write` 更新 → 無言 `[PASS]` 全員収束・`maxBotTurns` 上限停止・人間側 `shared_boards/save`・過去ボード一覧呼び出し・ディスク実ファイル（`REQ-04`, `REQ-07`） | **PASS** | **PASS** | Round 1: `stopReason == converged_all_pass`, `botTurnsExecuted == 3`, `passCount == 3`（`[PASS]` 露出 0 件・カウント非消費）。Round 2 (`maxBotTurns: 2`): `stopReason == max_bot_turns_reached`, `botTurnsExecuted == 2`。WS で `chat_event` & `shared_board_event` 受信、`<botHome>/shared_boards/{design-notes,archive-notes}.md` 実在・人間＋Bot 追記内容一致。 |
| 4 | `POST /api/board/decompose`（カード増加 0 枚）→ `batch_create` 一括起票 → `board/update` 常時編集＆`implementedByPersonaIds` 改ざん/`assignee == reviewer` `400` 拒否 → `board/reorder` 順列変更 → チャット起点実行開始 → `review` WS `chat_event`(`task_notification`) → `POST /api/diff` ＆ 人間 `Approve -> Done`（`REQ-05`, `REQ-06`） | **PASS** | **PASS** | 分解プレビュー 2 件生成時点でカード増分 `0` 枚。`batch_create` で `card_01`/`card_02` 起票、`update` 正常更新＋ガバナンス改ざん・自己レビュー各 `400` 拒否、`reorder` で `card_02 < card_01` 順列化、`card_01` が `review` 到達時に WS `task_notification` 受信、`POST /api/diff` に `e2_feature_a.txt` 検出、人間承認で `done` 遷移。 |
| 5 | `GET /api/growth/status` ＆ `POST /api/growth/reflect` 手動実行後の `growth_event` および完了結果観測（`REQ-09`） | **PASS** | **PASS** | `POST /api/growth/reflect`（`personaId: implementer, wait: true`）成功、WS で `growth_event` 観測、事後 `GET /api/growth/status` で完了/`noopReason` 結果を確認。 |
| 6 | `POST /api/shutdown`（`exitCode == 0`）→ 同一 `<botHome>` / `<repoB>` 別 PID 再起動（`daemonPid2 != daemonPid1`）直後の全状態復元（`REQ-02` 〜 `REQ-10`） | **PASS** | **PASS** | 形態 A (`21340 -> 31092`)・形態 B (`18280 -> 12644`) 双方で `exitCode == 0` 終了後、`Edited Feature A`（`done`）・`card_02.sortOrder < card_01.sortOrder`・共有テキスト一覧と 3 行本文・追加/更新プロファイル・シングル/グループチャット履歴（`[PASS]` 0 件）・`task_notification` カードが欠損なく一致復元。 |

### 3.2 一時資産・プロセス後片付け確認

- `.planworks/wp7_e2_harness.dart` および `.planworks/wp7_e2_run` を完全削除（`Test-Path .planworks` → `False`）。
- 残存孤立プロセス確認: `Get-Process -Name agent_os_daemon, acp_kanban_app` → **`0` 件**。

---

## 4. `REQ-01` 〜 `REQ-10` 検証カバレッジ対応サマリ

| REQ ID | 確認した証跡区分 | 本レポート内アンカー・観測根拠 |
| :---: | :---: | :--- |
| `REQ-01` | `E1`, `E2`, `E3` | §1.1 `embed_web_assets --check`、§2.2 752 件全合格、§2.3 `web/**` 10 ファイル純度、§3.1 #1（3 ペイン DOM・Mode A `U-05` 縮退統一） |
| `REQ-02` | `E1`, `E2` | §2.2 752 件全合格、§3.1 #1（動的 `botHome`/`cwd` 切替・非 `.jj` 400 拒否維持）＆ #6（再起動後 `cwd`/`botHome` 復元） |
| `REQ-03` | `E1`, `E2` | §2.2 752 件全合格、§3.1 #2（プロファイル別シングルチャット分離）＆ #6（再起動後履歴復元） |
| `REQ-04` | `E1`, `E2` | §2.2 752 件全合格、§3.1 #3（`@mention` 連鎖・ラウンドロビン口挟み・無言 `[PASS]` 収束・`maxBotTurns` 上限停止）＆ #6 |
| `REQ-05` | `E1`, `E2`, `E3` | §2.2 752 件全合格、§2.3 `BoardCard` イミュータブル・6 カラム分類・VFS ACL、§3.1 #4（常時編集・改ざん/自己レビュー 400 拒否・`reorder`）＆ #6 |
| `REQ-06` | `E1`, `E2` | §2.2 752 件全合格、§3.1 #4（`decompose` 0 枚増加→`batch_create`→チャット起点実行→WS `task_notification`→`diff`→人間 `Approve -> Done`）＆ #6 |
| `REQ-07` | `E1`, `E2`, `E3` | §2.2 752 件全合格、§2.3 `https?://` 0 件・`.innerHTML` 0 件・`/workspace/shared_boards` ACL、§3.1 #3（Bot＋人間共同編集・過去ボード一覧・実ファイル）＆ #6 |
| `REQ-08` | `E1`, `E2` | §2.2 752 件全合格、§2.3 `/workspace/profiles` ACL、§3.1 #2（CRUD 無再起動反映・アイコン設定）＆ #6 |
| `REQ-09` | `E1`, `E2` | §2.2 752 件全合格、§3.1 #5（`GET /api/growth/status`・手動 `Reflect Now`・WS `growth_event` 観測） |
| `REQ-10` | `E1`, `E2`, `E3` | §1.2 AOT 3 `.exe` 最新再ビルド、§2.1 `dart analyze` 0 件、§2.2 752 件全合格 & `stage3_architecture_and_purity_test` 8/8、§2.3 外部依存ゼロ、§3 形態 A & クリーン `PATH` 形態 B 双方完走 |

---

## 5. 指摘事項（`Critical` / `Must-fix` / `Suggest`）

- **`Critical`**: なし（`0` 件）
- **`Must-fix`**: なし（`0` 件）
- **`Suggest`（1 件・修正ループ不要）**:
  - **対象**: `packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart`（Path A / Path B）
  - **観測事実**: 単独実行時は Path A が約 20s、Path B が約 24s で安定合格する（`4/4 All tests passed!`）が、`mise run test`（全 7 パッケージ既定並列度・既定 30s タイムアウト）下では CPU 競合により 30s タイムアウトに抵触した（`--timeout=2x` 付与時は全 752 件が単一実行で `752 pass / 0 fail / 0 skip` 合格）。本プランの変更範囲外の既存テストだが、将来的な安定運用として同テストファイルに `@Timeout.factor(2)` を検討する余地がある。
