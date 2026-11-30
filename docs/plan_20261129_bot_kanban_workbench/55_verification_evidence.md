# 55_verification_evidence.md — `WP-7` 最終独立総合検証証跡（`plan_20261129_bot_kanban_workbench`）

- **担当役**: Lv.3 `fm-dev-tester`（実装者 `fm-dev-develop` から独立した検証専門役）
- **対象プラン**: `docs/plan_20261129_bot_kanban_workbench/`（採用計画版 `r1`）
- **検証日時**: `2026-11-30`（UTC `2026-11-29T15:47Z`〜`16:08Z`）
- **対象ソース版**: Git `HEAD` commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` ＋ `WP-1`〜`WP-6` 実装完了作業ツリー（製品コード・既存テストコード・計画正本文書は一切変更せず read-only で検証）
- **対象 REQ / WP / 設計 ID**: `WP-7` / `REQ-01`〜`REQ-08`（全 8 要求） / `D-901`〜`D-920`（全 20 設計項目）
- **実行環境**: Windows 11 (`windows_x64`) / PowerShell (`pwsh`) / `Dart SDK 3.14.1 (stable)` / `jj 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`
- **証跡区分**: `E1`, `E2`, `E3`（`EX` 不使用）
- **Acceptance 判定**: 該当なし（本書は期待値 vs 観測値の事実証跡のみを記録し、最終合否は独立 `fm-dev-acceptance` が判定する）

---

## 0. 検証サマリー（総合観測結果と検出指摘）

- **Step 1（先行 3 `.exe` 再ビルド `TA-P4-01`）**: 全 3 本コンパイル成功・SHA-256 確定（アンカー: `WP7-STEP1-EXE-SHA256`）。
- **Step 2（`E1` / `E3` 自動全件検証）**:
  - `mise exec -- dart analyze`: **`No issues found!`**（`exitCode == 0`）。
  - `stage3_architecture_and_purity_test.dart`: **`+8: All tests passed!`**（`E3-1`〜`E3-5` および SDK 除外 `PATH` 単体起動・NDJSON 純度全件通過、`0 fail / 0 skip`）。
  - 全 4 パッケージ `-j 1` 直列回帰テスト: **89 ファイル / 541 テスト全件通過（`0 fail / 0 skip`）**（アンカー: `WP7-STEP2-REGRESSION-541`）。
- **Step 3（`E2` 単一コマンド自己完結ローカルサーバー実観測・形態 A `dart run` ＆ 形態 B `.exe` SDK 除外 `PATH` 双方）**:
  - `E2-1`（起動両対応・3 ペイン HTML/CSP/`https?://` ゼロ・Bootstrap `[genesis:]`・代表 Bot ＆ `@architect` 対話と WS アクター属性）: **形態 A・形態 B 双方で期待一致**（アンカー: `WP7-STEP3-E2-1`）。
  - `E2-2`（`sys_ask_persona` ＆ `sys_dispatch_card(autoStart: true)`・職務分掌 `403 SEGREGATION_OF_DUTIES_VIOLATION` 非破壊維持・独立レビュアー承認 `done`・`card-skill` `tentative -> verified` 自動昇格・`CardBudget` `500/400` 記録と代表 Bot `600/480` 非減算・`POST /api/skills/promote` `[growth:shared]`・並行カードファイル無傷での `POST /api/growth/revert`）: **主要フローは形態 A・形態 B 双方で期待一致。ただし実 `jj` ワークスペースの `@` 変化照合にて `WP7-MF-02`（`Must-fix`）を検出**（アンカー: `WP7-STEP3-E2-2`）。
  - `E2-3`（`needs_input` 回答 Resume ＆ `daemonPid1 != daemonPid2` 完全再起動復元 ＆ モード A 互換）: **`daemonPid1 != daemonPid2` 再起動、`in_progress -> paused` 安全降格、Stacked 親子差分復元、`pendingInput` 復元、およびモード A `.json` 永続復元・本線 VCS 非汚染・Bot 専用ファイル非生成は形態 A・形態 B 双方で期待一致。一方、Bot ホーム内で複数カード作成後に再起動して `POST /api/board/answer` で Resume したカードが `sys_write_file` 実行時に `jj` stale working copy エラーで書込失敗する `WP7-MF-01`（`Must-fix`）を形態 A・形態 B 双方で再現確認**（アンカー: `WP7-STEP3-E2-3`）。
- **Step 4（`E3` 実装構造独立照合・`.planworks/` 清掃）**: Ring 0 `BoardCard` 純粋性、職務分掌カーネルゲート強制、Pure-Wire import グラフ、全 UI ファイル `https?://` / SVG `xmlns` / インラインイベントハンドラ `0` 件を read-only 照合済み、かつ `.planworks/` 完全清掃済み（アンカー: `WP7-STEP4-E3-STRUCT`）。

---

## 1. Step 1（先行必須 `TA-P4-01` / `[D-920]`）：全 3 本の単体 AOT `.exe` 再ビルド証跡

アンカー: `WP7-STEP1-EXE-SHA256`

### 実行コマンド
```powershell
mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe
Get-FileHash build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -Algorithm SHA256
```

### 期待値 vs 観測値
- **期待値**: 全 3 コマンドが `exitCode == 0` で最新ソースから `.exe` を生成し、SHA-256・サイズ・更新時刻が確定すること。
- **観測値**: 全 3 コマンド `exitCode == 0` で成功。

| バイナリ | SHA-256 | サイズ (bytes) | 更新日時 (JST) |
| :--- | :--- | ---: | :--- |
| `build/agent_os_daemon.exe` | `939AF856B82B7AF016C0AE078B44DAF7A8AC3E749742ACEFCBE9DF8F911EA995` | `11,725,824` | `2026/11/30 0:48:20` |
| `build/acp_cli_client.exe` | `553CAD78F9D2E67F3AFC2C1BACA1F5759C0D535C984E5735275B9A51B8766F8C` | `7,617,024` | `2026/11/30 0:48:24` |
| `build/acp_kanban_app.exe` | `708973F66991B101FB13FCFD222220F2C6F71F942F963898B9206C0B96793CE9` | `7,414,784` | `2026/11/30 0:48:26` |

---

## 2. Step 2（`E1` / `E3` 自動全件検証）

アンカー: `WP7-STEP2-REGRESSION-541`

### 2.1 静的解析（`mise exec -- dart analyze`）
- **実行コマンド**: `mise exec -- dart analyze`
- **期待値**: 全 4 パッケージでエラー・警告 `0` 件（`No issues found!`、`exitCode == 0`）。
- **観測値**: `Analyzing fm-agent-kernel... No issues found!`（`ANALYZE_EXIT=0`）。

### 2.2 純粋性検査 ＆ SDK 除外単体 AOT 起動・NDJSON 純度（`stage3_architecture_and_purity_test.dart`）
- **実行コマンド**: `mise exec -- dart test -r expanded packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
- **期待値**: `E3-1`〜`E3-5`（`TA-P4-06` 全 UI アセット `https?://` ゼロ含む）および SDK 除外 `PATH` 単体 3 `.exe` 起動・NDJSON 純度・子 Isolate 例外隔離の全 8 件が `0 fail / 0 skip` で通過すること。
- **観測値**: `00:10 +8: All tests passed!`（`STAGE3_EXIT=0`、`0 fail / 0 skip`）。
  - `E3-1`: `packages/agent_kernel` 禁止依存 `0` 件・`stdout` 参照 `0` 件 → pass
  - `E3-2`: 子 Isolate に `JjDriver` 非複製・`JjDriver._mutex` 宣言厳密に 1 箇所 → pass
  - `E3-3`: `JsonRpcPeer`/`WireJsonRpcPeer` 以外の直接 `stdout` 出力 `0` 件 → pass
  - `E3-4`: `acp_kanban_app` 推移的 import にエンジン依存 `0` 件・全 `kanban_ui_*.dart` ＆合成 `kanbanIndexHtml` `https?://` `0` 件・`InternetAddress.loopbackIPv4` 限定 → pass
  - `E3-5`: 本番 3 バイナリ CLI に禁止バックドアフラグ `0` 件 → pass
  - SDK 除外 `PATH` での 3 `.exe` 単体起動・NDJSON 純度・子 Isolate 例外隔離 3 件 → pass

### 2.3 全 4 パッケージ直列回帰テスト（`-j 1`）
- **実行コマンド**:
  ```powershell
  mise exec -- dart test -j 1 packages/agent_kernel/test
  mise exec -- dart test -j 1 packages/agent_drivers/test
  mise exec -- dart test -j 1 packages/agent_runtime/test
  mise exec -- dart test -j 1 packages/agent_acp/test
  ```
- **期待値**: Phase 1〜3 基準（76 ファイル・470 件）＋ Phase 4 新規追加テスト（13 ファイル・71 件）の全 4 パッケージが `0 fail / 0 skip` で完走すること。
- **観測値**: 全 4 パッケージ `exitCode == 0`、**合計 89 ファイル / 541 テスト（`0 fail / 0 skip`）** 全件通過。

| パッケージ | テストファイル数 (`*_test.dart`) | 実行テスト件数 | 失敗 | スキップ | 所要時間 | 終了コード |
| :--- | ---: | ---: | ---: | ---: | :---: | :---: |
| `packages/agent_kernel` | 19 | 140 | 0 | 0 | `00:03` | `0` |
| `packages/agent_drivers` | 27 | 194 | 0 | 0 | `02:06` | `0` |
| `packages/agent_runtime` | 25 | 123 | 0 | 0 | `05:00` | `0` |
| `packages/agent_acp` | 18 | 84 | 0 | 0 | `03:10` | `0` |
| **合計** | **89** | **541** | **0** | **0** | — | **`0`** |

---

## 3. Step 3（`E2` 単一コマンド自己完結ローカル HTTP/WS サーバー実観測、`TA-P4-02` / `[D-920]`）

一時ハーネス `.planworks/wp7_e2_harness.dart`（実 `jj 0.47.1` リポジトリ＋決定論的ローカル Ollama HTTP ハーネス）を単一コマンド `mise exec -- dart run .planworks/wp7_e2_harness.dart` で実行し、以下の 2 起動形態の双方で `E2-1`〜`E2-3`（およびモード A 互換）を連続実観測した：

- **形態 A (`formA_dart_run`)**: `mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botHome> --port 0 --no-open-browser --model local-ollama/gemma4:12b --ollama-url <llmUrl> --permission-policy allow_once`
- **形態 B (`formB_aot_exe`)**: `dart` / `mise` を `PATH` から完全除外（`where.exe dart != 0` かつ `where.exe mise != 0` を事前検証済み）し、書き込み可能な `APPDATA` / `LOCALAPPDATA` / `TEMP` / `TMP` を `.planworks/` 下へ設定した環境で `build/acp_kanban_app.exe --bot-home <botHome> --port 0 --no-open-browser --model local-ollama/gemma4:12b --ollama-url <llmUrl> --permission-policy allow_once` を起動（`includeParentEnvironment: false`）。

### 3.1 `E2-1`（起動両対応・Bootstrap・マルチペルソナ対話）

アンカー: `WP7-STEP3-E2-1`

| 観測項目 | 期待値（`30_requirement.md` §5.1 / `REQ-05`〜`REQ-08`） | 形態 A (`dart run`) 実測値 | 形態 B (`.exe` SDK 除外) 実測値 | 一致 |
| :--- | :--- | :--- | :--- | :---: |
| `KANBAN_READY` 出力 | `127.0.0.1:<port>` 出力、CSRF トークン非露出 | `KANBAN_READY url=http://127.0.0.1:55535/`（トークン非露出） | `KANBAN_READY url=http://127.0.0.1:55607/`（トークン非露出） | 一致 |
| `GET /` HTML / CSP / 外部 URL | `200`・3 ペイン DOM・厳格 CSP・`https?://` `0` 件 | 3 ペイン完備、`default-src 'self'; ... connect-src 'self' ws://127.0.0.1:55535; ...`、外部 URL `0` 件 | 3 ペイン完備、`default-src 'self'; ... connect-src 'self' ws://127.0.0.1:55607; ...`、外部 URL `0` 件 | 一致 |
| CSRF 拒否・WS 初期スナップショット | 無認証 `/api/state` は `403`、`/ws?token=...` で初回 `snapshot` 受信 | `403 Forbidden` 確認、WS `type: snapshot` 受信 | `403 Forbidden` 確認、WS `type: snapshot` 受信 | 一致 |
| Bootstrap 誕生確定 (`TA-P4-03`) | `needsBootstrap: true -> false`、`SOUL.md` 生成、`jj log -r 'description(substring:"[genesis:")'` 記録 | `sntqvqtzovxr [genesis:default] Initialize partner bot persona` | `ostpznyvrxzv [genesis:default] Initialize partner bot persona` | 一致 |
| ペルソナ一覧・代表＆`@architect` 対話と WS 識別 | `GET /api/personas` 一覧取得、HTTP/WS 双方で `(personaId, contextId, runPhase)` 識別 | `personas: [default, architect, implementer, reviewer]`、WS タグ `architect\|chat:main\|task`, `default\|chat:main\|task` | `personas: [default, architect, implementer, reviewer]`、WS タグ `architect\|chat:main\|task`, `default\|chat:main\|task` | 一致 |

### 3.2 `E2-2`（自律カンバン・職務分掌・二階層予算・成熟度＆共有昇格・無傷 Revert）

アンカー: `WP7-STEP3-E2-2`

| 観測項目 | 期待値（`30_requirement.md` §5.1 / `REQ-02`〜`REQ-05`, `REQ-07`） | 形態 A (`dart run`) 実測値 | 形態 B (`.exe` SDK 除外) 実測値 | 一致 |
| :--- | :--- | :--- | :--- | :---: |
| `sys_ask_persona` ＆ `sys_dispatch_card(autoStart: true)` | 代表 Bot が相談＆カード起票後即時復帰し、サブ Bot (`implementer`) が自律実行し `review` 到達、`implementedByPersonaIds` に `implementer` 記録 | `card_auto_e2` が `review` 到達、`implementedByPersonaIds: ["implementer"]` | `card_auto_e2` が `review` 到達、`implementedByPersonaIds: ["implementer"]` | 一致 |
| 二階層予算（`CardBudget` 記録と代表 Bot 非減算） | カード実行（2 step × `200+50` = `500` total / `400` uncached）が `CardBudget` のみに計上され、代表 Bot セッションの `quotaUsage` は不変 | `CardBudget: {consumedTotalTokens: 500, consumedUncachedPromptTokens: 400}`、代表 Bot 実行前後 `totalTokensUsed: 600 -> 600` / `uncachedPromptTokensUsed: 480 -> 480`（増分 `0`） | `CardBudget: {consumedTotalTokens: 500, consumedUncachedPromptTokens: 400}`、代表 Bot 実行前後 `totalTokensUsed: 600 -> 600` / `uncachedPromptTokensUsed: 480 -> 480`（増分 `0`） | 一致 |
| 自己承認拒否（職務分掌） | `implementer` (`actorType: bot`) の `review -> done` が `403 SEGREGATION_OF_DUTIES_VIOLATION` で拒否され、`card.md` は `state: review` かつ `card-skill` は `maturity: tentative` を非破壊維持 | `403 SEGREGATION_OF_DUTIES_VIOLATION`、`card.md` `state: review` 維持、`card-skill` `tentative` 維持 | `403 SEGREGATION_OF_DUTIES_VIOLATION`、`card.md` `state: review` 維持、`card-skill` `tentative` 維持 | 一致 |
| 独立レビュアー承認 `done` ＆ 自動 `verified` 昇格 | `reviewer` (`actorType: bot`) 承認で `done` 遷移、非同期ジョブ完了後に `card-skill` が `success_count: 3` / `maturity: verified` へ自動昇格 | `state: done`、`card-skill` `maturity: verified` / `success_count: 3` 確認 | `state: done`、`card-skill` `maturity: verified` / `success_count: 3` 確認 | 一致 |
| `POST /api/skills/promote` 共有昇格 | `shared/skills/card-skill/SKILL.md` 生成＆`[growth:shared]` コミット確定 | `shared/skills/card-skill/SKILL.md` 存在、`ltnytpuywzzy [growth:shared] promote_shared: card-skill (from: implementer)` | `shared/skills/card-skill/SKILL.md` 存在、`yyvvnloyskxl [growth:shared] promote_shared: card-skill (from: implementer)` | 一致 |
| 並行カード無傷での `POST /api/growth/revert` | `temp-revert` のみ逆差分打ち消しされ、並行稼働中 `card_parallel` の `parallel_work.txt` が無傷 | `rnkvoquuzrzw` 打ち消し成功、`temp-revert` 消失、`parallel_work.txt` 完全無傷、`description(substring:"[growth:")` に revert コミット確認 | `mxtqppzqkypk` 打ち消し成功、`temp-revert` 消失、`parallel_work.txt` 完全無傷、`description(substring:"[growth:")` に revert コミット確認 | 一致 |
| **カード実装の `workingChangeId` 一致（`WP7-MF-02`）** | `card_auto_e2` の `card.md` 記録 `workingChangeId` と `ws-card-card_auto_e2` 実 `@` が一致し、`POST /api/diff` で `e2_auto_output.txt` が参照できること | **不一致**: 記録 `vsxzlqlvpolv`（diff 空） vs 実 `@` `lvzomtuwvvkz`（`A e2_auto_output.txt`） | **不一致**: 記録 `mqvrztppkwmp` vs 実 `@` `yxxpvxuzzzqm` | **不一致 (`Must-fix`)** |

### 3.3 `E2-3`（`needs_input` 回答 Resume ＆ `daemonPid1 != daemonPid2` 完全再起動復元 ＆ モード A 互換）

アンカー: `WP7-STEP3-E2-3`

| 観測項目 | 期待値（`30_requirement.md` §5.1 / `REQ-01`, `REQ-05`, `REQ-06`, `REQ-08`） | 形態 A (`dart run`) 実測値 | 形態 B (`.exe` SDK 除外) 実測値 | 一致 |
| :--- | :--- | :--- | :--- | :---: |
| 完全終了 ＆ 別プロセス再起動 (`TA-P4-02`) | `POST /api/shutdown` で `exitCode == 0` 終了、再起動後 `daemonPid1 != daemonPid2` かつ `serverPid1 != serverPid2` | `daemonPid: 52408 -> 53824`, `serverPid: 29792 -> 29176`, `exitCodes: [0, 0]` | `daemonPid: 31604 -> 39748`, `serverPid: 15900 -> 53800`, `exitCodes: [0, 0]` | 一致 |
| `in_progress -> paused` 安全降格 ＆ Stacked 親子復元 | 再起動後 `card_inprog_e2` が `paused` 降格、`card_stack_parent` / `card_stack_child` 親子関係＆`POST /api/diff` 完全復元 | `card_inprog_e2: paused`、`card_stack_child.parentTaskId: card_stack_parent`、親子 `jj diff` (`parent layer v1` / `child layer v1`) 完全復元 | `card_inprog_e2: paused`、`card_stack_child.parentTaskId: card_stack_parent`、親子 `jj diff` (`parent layer v1` / `child layer v1`) 完全復元 | 一致 |
| `needs_input` 状態・`pendingInput` 復元 | 再起動後 `card_ni_e2` の `state: needs_input`、`workingChangeId`、`pendingInput.question` が欠損なく復元 | `state: needs_input`, `workingChangeId: twslqpmrolxo`, `question: Choose target env?` 完全復元 | `state: needs_input`, `workingChangeId: ozyuzrzkrumq`, `question: Choose target env?` 完全復元 | 一致 |
| `POST /api/board/answer` Resume 状態遷移 | `POST /api/board/answer` が `200 OK`、同一 `workingChangeId` 維持で `review` 遷移 | `200 OK`, `workingChangeId: twslqpmrolxo == twslqpmrolxo`, `state: review` | `200 OK`, `workingChangeId: ozyuzrzkrumq == ozyuzrzkrumq`, `state: review` | 一致 |
| **Resume ターン内 `sys_write_file` 実書込（`WP7-MF-01`）** | Resume 後の実装ステップで `sys_write_file('/workspace/deployed_env.txt', 'staging\n')` が成功し、`POST /api/diff` に `staging` が含まれること | **不一致**: `sys_write_file` が `EIO: JJ_COMMAND_FAILED`（`Error: The working copy is stale (not updated since operation 018fd6f504c5). Hint: Run jj workspace update-stale to update it.`）で失敗し、`deployed_env.txt` 未作成・`diff: ""` | **不一致**: `sys_write_file` が `EIO: JJ_COMMAND_FAILED`（`Error: The working copy is stale (not updated since operation fd1ffe83853a). Hint: Run jj workspace update-stale to update it.`）で失敗し、`deployed_env.txt` 未作成・`diff: ""` | **不一致 (`Must-fix`)** |
| モード A 互換（`--bot-home` 未指定） | `.agent_os/kanban/cards/modea_card_1.json` 永続復元、`daemonPidA1 != daemonPidA2`、本線 VCS `jj diff --summary` 空、Bot 専用ファイル（`SOUL.md`, `board/`, `profiles/`, `shared/`, `.agent_os/jobs/` 等）非生成 | `daemonPidA: 44028 -> 640`, `exitCodes: [0, 0]`, JSON 存在・再起動後 diff 復元、本線 VCS 空、Bot 専用ファイル 0 件 | `daemonPidA: 20088 -> 46416`, `exitCodes: [0, 0]`, JSON 存在・再起動後 diff 復元、本線 VCS 空、Bot 専用ファイル 0 件 | 一致 |

---

## 4. 検出された不具合詳細（再現条件・期待値 vs 観測値・構造所見）

アンカー: `WP7-DEFECTS-MF`

### 4.1 `WP7-MF-01`（指摘レベル: **`Must-fix`** / 対応 REQ: `REQ-01`, `REQ-05` / 設計 ID: `[D-905]`, `[D-912]`）

- **事象（観測事実）**:
  - モード B/C（`--bot-home` 指定）でカード `card_ni_e2` が `needs_input` 停止した後、同一 Bot ホーム内で別カード（`card_inprog_e2`, `card_stack_parent`, `card_stack_child`）を作成・更新してから `POST /api/shutdown` → 新プロセス再起動 → `POST /api/board/answer` で `card_ni_e2` を Resume すると、Resume ターン内でサブ Bot が発行した `sys_write_file('/workspace/deployed_env.txt', 'staging\n')` が以下のツールエラーで失敗する（形態 A `dart run`・形態 B `.exe` 双方で 100% 再現）：
    ```json
    {"code":"EIO","reason":"JJ_COMMAND_FAILED","message":"Error: The working copy is stale (not updated since operation ...).\nHint: Run `jj workspace update-stale` to update it.\nSee https://docs.jj-vcs.dev/latest/working-copy/#stale-working-copy for more information.","recoverable":true}
    ```
  - 結果として `deployed_env.txt` はディスクに作成されず、`POST /api/diff` は `diff: ""` を返したままカードは `review` へ進んでしまった。
- **期待値**:
  - `REQ-01`(3)(4)・`REQ-05`(2) の通り、同一 Bot ホーム内で複数カードが並行存在し、サーバー／デーモン再起動をまたいで `POST /api/board/answer` により Resume した際も、対象カードのワークスペース上でファイル変更（`sys_write_file` 等）が正常に完走すること。
- **原因に関する構造所見（観測事実とは分離したコード照合結果）**:
  1. モード B/C では `board/cards/<cardId>/card.md` が Bot ホーム本線 `@` に書き込まれるため、後続カードの作成／状態更新後に `jj` が本線 `@` をスナップショットすると、本線 `@` を親とする既存カードワークスペース（`ws-card-card_ni_e2` 等）のコミットが自動 rebase され、ワークスペース作業コピーが `stale` 状態になる。
  2. `packages/agent_drivers/lib/src/jj/jj_driver.dart` の `_ensureActiveTransactionLocked()`（L755）および `syncWorkingCopySnapshot()`（L370）が `_runJjWithAutoUpdateStale(...)` ではなく `_runJjRaw(['op', 'log', ...])` を直接呼び出しているため、`stale` 状態のカードワークスペースで即座に `JJ_COMMAND_FAILED` となる。
  3. また `packages/agent_runtime/lib/src/board_coordinator.dart` の `restoreAndReconcile()`（L902–951）および `_executeCardImplementation()` / `_executeResumeAfterAnswer()` でも、カードセッション起動・Resume 前に stale ワークスペースへ `jj workspace update-stale` を適用していない。

### 4.2 `WP7-MF-02`（指摘レベル: **`Must-fix`** / 対応 REQ: `REQ-01`, `REQ-05` / 設計 ID: `[D-905]`）

- **事象（観測事実）**:
  - `E2-2` において `sys_dispatch_card(autoStart: true)` で自律実装された `card_auto_e2` が `sys_write_file('/workspace/e2_auto_output.txt', ...)` を実行して `review` へ到達した後、`card.md` に記録された `workingChangeId` と `ws-card-card_auto_e2` の実 `jj` `@` changeId が乖離していることを形態 A・形態 B 双方で観測した：
    - 形態 A: `card.md` 記録 `workingChangeId = vsxzlqlvpolv`（`jj diff -r vsxzlqlvpolv --summary` は **空**） vs `ws-card-card_auto_e2` 実 `@` = `lvzomtuwvvkz`（`jj diff -r lvzomtuwvvkz --summary` は **`A e2_auto_output.txt`**）。
    - 形態 B: `card.md` 記録 `workingChangeId = mqvrztppkwmp` vs `ws-card-card_auto_e2` 実 `@` = `yxxpvxuzzzqm`。
  - また `implementer__card_card_auto_e2__*.jsonl` のヘッダでも `workspaceBinding.jjWorkspaceName: "default"`, `jjTxContext.parentChangeId: "svzxuvmmzsxk"`, `jjTxContext.workingChangeId: "nzwmuqqkwxzk"` となっており、既に隔離されたカード専用ワークスペース上でさらに `jj new` が発行されて子チェンジへ分岐していた。
- **期待値**:
  - カード専用隔離ワークスペース（`ws-card-<cardId>`）内での実装・Resume 編集は、`card.md` に記録された `card.workingChangeId` 上に反映され、`POST /api/diff`（`-r card.workingChangeId`）および `REQ-01` / `REQ-05` の「同一 `workingChangeId` 上での Resume 完走」と一致すること。
- **原因に関する構造所見（観測事実とは分離したコード照合結果）**:
  - `BoardCoordinator` が `ActorSessionManager.openOrRestoreSession(cwd: card.workspaceRoot, ...)` でカードセッションを開く際、PCB の `jjWorkspaceName` が `'default'` のまま（`pcb.hasIsolatedJjWorkspace == false`）になっているため、`JjDriver.ensureActiveTransactionForPcb`（`jj_driver.dart` L352–362）が隔離ワークスペースとしてスキップせず `ensureActiveTransaction()` → `jj new` を実行して新規子チェンジを切ってしまい、`card.workingChangeId` と乖離する（かつこの経路が `WP7-MF-01` の `_ensureActiveTransactionLocked()` stale エラーの直接トリガーにもなっている）。

---

## 5. Step 4（`E3` 実装構造独立照合・`.planworks/` 清掃証跡）

アンカー: `WP7-STEP4-E3-STRUCT`

### 5.1 実装構造 read-only 照合結果

| 照合対象 | 確認箇所 | 期待構造 | 照合結果 |
| :--- | :--- | :--- | :---: |
| Ring 0 `BoardCard` 純粋契約（`REQ-01`, `REQ-08`） | `packages/agent_kernel/pubspec.yaml`, `packages/agent_kernel/lib/src/board_card.dart` | 依存は `collection`, `crypto`, `meta`, `path` のみ。`board_card.dart` の import は `pcb.dart`, `stacked_task.dart`, `syscall_error.dart` のみで YAML / I/O / `stdout` / `http` 非依存 | 一致（照合済み） |
| 職務分掌カーネルゲート強制（`REQ-02`） | `packages/agent_kernel/lib/src/board_card.dart` (`BoardStateMachine.evaluateTransition` L1180–1289), `packages/agent_runtime/lib/src/board_coordinator.dart` (`transitionCard` L1263, `CardImplementationTrackerHook` L2950–2975), `packages/agent_runtime/lib/src/kernel_bootstrap.dart` (`VfsAclPolicyBuilder` L68–73, L165, L809, L1636) | 遷移判定は Ring 0 `BoardStateMachine` で `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` を強制、`implementedByPersonaIds` はランタイムフックで自動記録、`/workspace/board` を Read-Only とし `/workspace/board/cards/*/artifacts` のみ例外許可 | 一致（照合済み） |
| Pure-Wire import グラフ ＆ Loopback 限定（`REQ-06`, `REQ-08`） | `packages/agent_acp/bin/acp_kanban_app.dart`, `packages/agent_acp/lib/src/kanban/*.dart`, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` (`E3-4`) | 推移的 import に `agent_kernel*` / `agent_drivers*` / `agent_runtime*` / `agent_acp.dart` が `0` 件、`kanban_server.dart` は `InternetAddress.loopbackIPv4` のみ（`anyIPv4=0`, `0.0.0.0=0`） | 一致（照合済み） |
| 全 UI アセット外部 URL・SVG `xmlns`・インラインハンドラ不在（`REQ-07`, `TA-P4-06`） | `packages/agent_acp/lib/src/kanban/kanban_ui_{assets,styles,script}.dart` | 3 ファイルすべてで `https?://` = `0`、`xmlns=` = `0`、`on(click\|error\|load\|...)=` = `0` | 一致（照合済み） |

### 5.2 `.planworks/` 清掃・作業ツリー整合確認
- 一時検証ハーネス `.planworks/wp7_e2_harness.dart` および検証用一時 `.jj` リポジトリ群 `.planworks/e2_run/` をすべて削除し、リポジトリに一時ファイルが残存していないことを `git status --short` にて確認済み。

---

## 6. `WP-7-retest` 最終独立差分再検証結果（`WP-7-fix` 適用後・最新確定版）

アンカー: `WP7-RETEST-FINAL`

- **検証日時**: `2026-11-30`（UTC `2026-11-29T16:39Z`〜`16:56Z`）
- **対象ソース版**: Git `HEAD` commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` ＋ `WP-1`〜`WP-6` ＋ `WP-7-fix`（`conversation://3a97ca87-e4b7-4577-9ca0-03ce5eeff3a0` による `jj_driver.dart`, `kernel_bootstrap.dart`, `actor_session_manager.dart`, `board_coordinator.dart` 修正および回帰テスト 2 件追加済み作業ツリー）
- **結論サマリー（観測事実）**: 初回 `WP-7` で検出された `Must-fix` 2 件（`WP7-MF-01`, `WP7-MF-02`）は、引き渡し再現テスト 2 本・全 4 パッケージ直列回帰（89 ファイル / 543 テスト）・形態 A（`dart run`）および形態 B（`acp_kanban_app.exe` SDK 除外 `PATH`）双方の厳格 E2 実観測のすべてにおいて**期待値と完全一致へ解消**したことを確認した（残存指摘: `Critical: 0 / Must-fix: 0 / Suggest: 0`）。

### 6.1 Step 1（最新ソースからの全 3 `.exe` 独立再ビルド ＆ SHA-256 確定、`TA-P4-01`）

アンカー: `WP7-RETEST-STEP1-SHA256`

| バイナリ | SHA-256（`WP-7-retest` 最新確定版） | サイズ (bytes) | 更新日時 (JST) | 備考 |
| :--- | :--- | ---: | :--- | :--- |
| `build/agent_os_daemon.exe` | `05F9B32DD602DF1CB0B5CEBD2865A491FC38F45DFDAB2845C9CBD0EDA21BBD65` | `11,743,744` | `2026/11/30 1:39:46` | `WP-7-fix` 反映済み |
| `build/acp_cli_client.exe` | `8AA64042BC233DA4CF0626261CF72B5453B8AD34A96E96139E2EFA220CBD90D0` | `7,617,024` | `2026/11/30 1:39:49` | 最新再ビルド確定 |
| `build/acp_kanban_app.exe` | `708973F66991B101FB13FCFD222220F2C6F71F942F963898B9206C0B96793CE9` | `7,414,784` | `2026/11/30 1:39:51` | Pure-Wire（エンジン非依存のためハッシュ不変） |

### 6.2 Step 2（`E1` / `E3` 独立再実行・引き渡し再現テスト 2 本・全 4 パッケージ直列 543 件）

アンカー: `WP7-RETEST-STEP2-543`

1. **`mise exec -- dart analyze`**: `Analyzing fm-agent-kernel... No issues found!`（`ANALYZE_EXIT=0`）。
2. **`mise exec -- dart test -r expanded packages/agent_acp/test/stage3_architecture_and_purity_test.dart`**: `00:11 +8: All tests passed!`（`STAGE3_EXIT=0`、`E3-1`〜`E3-5` および SDK 除外 `PATH` 3 `.exe` 単体起動・NDJSON 純度・子 Isolate 例外隔離 すべて pass）。
3. **引き渡し再現コマンド 2 本の独立再実行**:
   - `mise exec -- dart test -r expanded packages/agent_runtime/test/board_persistence_and_restore_test.dart -n "WP7-MF-01"` → `00:06 +1: All tests passed!`（`REPRO1_EXIT=0`）。
   - `mise exec -- dart test -r expanded packages/agent_acp/test/kanban_bot_workbench_e2e_test.dart -n "WP7-MF-01"` → `00:20 +1: All tests passed!`（`REPRO2_EXIT=0`）。
4. **全 4 パッケージ `-j 1` 直列回帰テスト（最新一体証跡）**:

| パッケージ | テストファイル数 (`*_test.dart`) | 実行テスト件数 | 失敗 | スキップ | 所要時間 | 終了コード |
| :--- | ---: | ---: | ---: | ---: | :---: | :---: |
| `packages/agent_kernel` | 19 | 140 | 0 | 0 | `00:03` | `0` |
| `packages/agent_drivers` | 27 | 194 | 0 | 0 | `02:05` | `0` |
| `packages/agent_runtime` | 25 | 124 | 0 | 0 | `05:12` | `0` |
| `packages/agent_acp` | 18 | 85 | 0 | 0 | `03:33` | `0` |
| **合計** | **89** | **543** | **0** | **0** | — | **`0`** |

### 6.3 Step 3（`E2` 厳格再観測 — 形態 A `dart run` ＆ 形態 B `.exe` SDK 除外 `PATH` 双方、`WP7-MF-01` / `WP7-MF-02` 完全解消確認）

アンカー: `WP7-RETEST-STEP3-E2`

単一コマンド自己完結ハーネス（`mise exec -- dart run .planworks/wp7_retest_e2_harness.dart`、`exitCode == 0`）にて、形態 A（`mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart ...`）と形態 B（`dart`/`mise` 除外 `PATH` ＋ 書き込み可能 `APPDATA`/`LOCALAPPDATA`/`TEMP`/`TMP` 下の `build/acp_kanban_app.exe ...`）の双方で全項目厳格アサート完走（`Form A STRICT PASS` / `Form B STRICT PASS`）。

| シナリオ・検証項目 | 期待値 | 形態 A (`dart run`) 実測値 | 形態 B (`.exe` SDK 除外) 実測値 | 一致 |
| :--- | :--- | :--- | :--- | :---: |
| **`E2-1`** 起動・3 ペイン・CSP・外部 URL 0・Bootstrap `[genesis:]`・WS アクター属性 | 全条件成立 | `KANBAN_READY url=http://127.0.0.1:54692/`, `htmlExternalUrls=0`, `xuynuvzzsoxk [genesis:default]`, WS `[architect\|chat:main\|task, default\|chat:main\|task]` | `KANBAN_READY url=http://127.0.0.1:54866/`, `htmlExternalUrls=0`, `qvqvpyluxqyw [genesis:default]`, WS `[architect\|chat:main\|task, default\|chat:main\|task]` | 一致 |
| **`E2-2`** 自律実行・二階層予算・職務分掌・自動昇格・共有昇格・無傷 Revert | 全条件成立 | `implementedBy=[implementer]`, `CardBudget={500, 400}`, `defaultQuota=600/480 -> 600/480`, `403 SEGREGATION_OF_DUTIES_VIOLATION`, `reviewer -> done`, `card-skill verified`, `xwmxvtkvlrwt [growth:shared]`, `npquyzmnsovz` revert 後 `parallel_work.txt` 無傷 | `implementedBy=[implementer]`, `CardBudget={500, 400}`, `defaultQuota=600/480 -> 600/480`, `403 SEGREGATION_OF_DUTIES_VIOLATION`, `reviewer -> done`, `card-skill verified`, `owlvnnzoluxy [growth:shared]`, `vpqxostxqzqr` revert 後 `parallel_work.txt` 無傷 | 一致 |
| **`E2-2` (`WP7-MF-02` 解消確認)** `card.workingChangeId == ws @` ＆ `POST /api/diff` | 記録 changeId と実 `@` 完全一致・`POST /api/diff` に `e2_auto_output.txt` 含有 | **`ywvlvwvlnpxw == ywvlvwvlnpxw`**, `autoCardDiffContainsOutputFile=true` | **`rskxrvyxnykx == rskxrvyxnykx`**, `autoCardDiffContainsOutputFile=true` | **一致（解消）** |
| **`E2-3`** 完全再起動 (`daemonPid1 != daemonPid2`)・`in_progress -> paused`・Stacked 親子復元 | `exitCode == 0`、PID 変化、全状態・差分復元 | `daemonPid: 19596 -> 13564`, `serverPid: 49020 -> 8736`, `exitCodes=[0,0]`, `card_inprog_e2=paused`, `stackedChildParent=card_stack_parent`（親子 diff 復元） | `daemonPid: 33240 -> 52592`, `serverPid: 32208 -> 29936`, `exitCodes=[0,0]`, `card_inprog_e2=paused`, `stackedChildParent=card_stack_parent`（親子 diff 復元） | 一致 |
| **`E2-3` (`WP7-MF-01` 解消確認)** 複数カード作成＋再起動後 `POST /api/board/answer` Resume 実書込 | stale エラーなしで `deployed_env.txt` 書込成功・同一 `workingChangeId` 維持・`POST /api/diff` に `staging` 含有 | **`orig == resumed == wsActual == zmkmtunsxpuk`**, `state=review`, `needsInputResumedWriteSucceeded=true`, `needsInputDiffContainsStaging=true`, `needsInputWsStaleError=""` | **`orig == resumed == wsActual == xksppwlwxnyq`**, `state=review`, `needsInputResumedWriteSucceeded=true`, `needsInputDiffContainsStaging=true`, `needsInputWsStaleError=""` | **一致（解消）** |
| **`E2-3` モード A 互換** (`--bot-home` 未指定) | `.json` 永続復元・PID 変化・本線 VCS 空・Bot 専用ファイル 0 件 | `daemonPidA: 52532 -> 49584`, `exitCodes=[0,0]`, `modeAJsonExists=true`, `modeAMainlineVcsClean=true`, `modeABotFilesAbsent=true` | `daemonPidA: 51268 -> 53512`, `exitCodes=[0,0]`, `modeAJsonExists=true`, `modeAMainlineVcsClean=true`, `modeABotFilesAbsent=true` | 一致 |

### 6.4 保持証跡と `.planworks/` 清掃確認

アンカー: `WP7-RETEST-RETENTION-AND-CLEANUP`

- **保持した旧証跡**: `packages/agent_kernel`（未変更）の Ring 0 純粋性構造照合および `packages/agent_acp/lib/src/kanban/kanban_ui_{assets,styles,script}.dart`（未変更）の UI `E3` 構造照合は、`WP-7-fix` で対象ファイルが無変更かつ `WP-7-retest` の `stage3_architecture_and_purity_test.dart`（8/8 pass）および `agent_kernel/test`（140/140 pass）で再確認済みのため §5.1（`WP7-STEP4-E3-STRUCT`）の照合結果を有効保持。
- **`.planworks/` 清掃確認**: 一時ハーネス `.planworks/wp7_retest_e2_harness.dart` および検証用一時 `.jj` リポジトリ群 `.planworks/e2_retest/` を完全削除し、`Test-Path .planworks == False` かつ `git status --short` に一時ファイルが残存しないことを確認済み。
