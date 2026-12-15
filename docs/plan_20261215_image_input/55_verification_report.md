# 55_verification_report.md — WP-7 最終独立統合検証報告書（Agent Kernel 画像入力＆仮想コンテキストメモリ管理拡張）

- **プラン**: `docs/plan_20261215_image_input/`（区分: `Full`、採用計画版: `r1`＋`HLP-01` 案 A、`worklog: disabled`）
- **担当役**: Lv.3 テスト専門役（`fm-dev-tester`）
- **対象 WP / REQ / 設計 ID**: `WP-7` / `REQ-01`〜`REQ-09` 全 9 件 / `D-1701`〜`D-1713` 全 13 件
- **対象ソース版**:
  - 基準ソース版（計画 `r1` `ready` 時点）: Git `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（既存 `*_test.dart` 125 件）
  - 検証時 Git `HEAD`: `68d454829564f94dfe8303fe0fe5766289755048` ＋ `WP-1`〜`WP-6` 完了済み作業ツリー（製品変更・新設、新規 `*_test.dart` 11 件、現行文書 7 件更新、既存テスト 125 件および全 `pubspec.yaml` 無変更）
- **実行環境（実測確認済み）**:
  - OS / シェル: `Windows 11 (64-bit) / PowerShell 5.1`
  - `mise`: `2026.12.6 windows-x64 (2026-12-09)`
  - `dart`: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
- **外部有償クラウド LLM API 通信回数**: **`0` 回**（`E2` 実デーモン観測は 100% 決定論的ローカルループバック `127.0.0.1` HTTP モック LLM サーバーで実施）
- **注意**: 本報告書は独立テスト実行・実機観測・構造照合の観測結果（`E1` / `E2` / `E3`）を記録するものであり、`REQ-01`〜`REQ-09` の最終受け入れ合否（`Acceptance: pass`）は独立した `fm-dev-acceptance` 専門役が判定する。

---

## 1. 検証項目 ①〜⑥ 総合結果サマリ

| # | 検証項目 | 証跡区分 | 対応 REQ | 期待結果 | 実測結果 |
| :---: | :--- | :---: | :--- | :--- | :--- |
| **①** | Web 埋め込みアセット同期チェック (`web:check`) | `E1` | `REQ-09` | `exitCode == 0` | **一致**（`exit 0`、`kanban_ui_assets.dart matches web/ sources (463717 bytes, LF)`） |
| **②** | 全 7 パッケージ静的解析 (`dart analyze`) | `E1` | `REQ-09` | `No issues found!` (`0 issues`) | **一致**（`exit 0`、`No issues found!`） |
| **③** | 単体 AOT 3 `.exe` 最新再ビルド (`mise run build`) | `E1` | `REQ-09` | 3 バイナリ生成・exit 0 | **一致**（`exit 0`、3 `.exe` 生成・SHA-256 確定） |
| **④** | 全 7 パッケージ自動テスト一括実行 (`dart test -j 2`) | `E1` / `E3-1..5` | `REQ-01`〜`REQ-09` | 136 ファイル・`0 fail / 0 skip` | **一致**（`136` ファイル / **`903` テスト全 pass・`0 fail / 0 skip`**） |
| **⑤** | ローカルループバック HTTP モック＋実デーモン実行観測（形態 A JIT ＆ 形態 B クリーン `PATH` 単体 AOT） | `E2` | `REQ-04`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09` | (a)〜(d) 全項目一致・`stdout` 100% NDJSON 純度 | **一致**（形態 A・形態 B 双方で (a)〜(d) 全項目一致、`stdout` 非 JSON-RPC 行 `0` 件） |
| **⑥** | `E3` 構造・依存・文書最終照合 ＆ `.planworks/` 清掃 | `E3` | `REQ-01`, `REQ-02`, `REQ-05`, `REQ-09` | `pubspec` 無変更・境界遵守・7 文書整合・`.planworks/` 削除 | **一致**（全項目適合・`.planworks/` 存在 `False`） |

- **検出した不具合・指摘 (`Critical` / `Must-fix` / `Suggest`)**: **`0` 件**
- **未実施・途中終了・skip**: **`0` 件**

---

## 2. 詳細観測記録（①〜⑥）

### ① Web 埋め込みアセット同期チェック（`E1` / `REQ-09`）
- **実行コマンド**:
  `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`
- **実測出力**:
  `[embed_web_assets] OK: kanban_ui_assets.dart matches web/ sources (463717 bytes, LF).`
  `WEB_CHECK_EXIT=0`
- **検索アンカー**: `WP7-CHECK-1: web:check exit 0 (463717 bytes, LF)`

### ② 全 7 パッケージ静的解析（`E1` / `REQ-09`）
- **実行コマンド**:
  `mise exec -- dart analyze`
- **実測出力**:
  `Analyzing fm-agent-kernel...`
  `No issues found!`
  `ANALYZE_EXIT=0`
- **検索アンカー**: `WP7-CHECK-2: dart analyze 0 issues across all 7 packages`

### ③ 単体 AOT 3 `.exe` 最新再ビルド（`E1` / `REQ-09` / `D-1707`）
- **実行コマンド**:
  `mise run build`（`build:daemon`, `build:cli` を最新ソースからコンパイル実行、`build:kanban` は `agent_workbench` / `agent_wire` 無変更のためソース最新 `up-to-date` 確認済み、所要 `10.12s`、`BUILD_EXIT=0`）
- **生成バイナリ・サイズ・SHA-256 実測値**:

| バイナリパス | サイズ (bytes) | SHA-256 |
| :--- | ---: | :--- |
| `build/agent_os_daemon.exe` | `12,718,080` | `e10dad1dc83e18b1014d295798c90ca76f3c0d541521f9803c42b21556e561bf` |
| `build/acp_cli_client.exe` | `7,991,296` | `43137001631a1b01617fa258963cbe073e31c61c182cc7df07a7a387e432900d` |
| `build/acp_kanban_app.exe` | `7,884,288` | `eef43491ed08b53230f89dbe525891ca8aeec52824a80860bcb9e2832a0356d0` |

- **検索アンカー**: `WP7-CHECK-3: AOT 3 exe built (agent_os_daemon=e10dad1d, acp_cli_client=43137001, acp_kanban_app=eef43491)`

### ④ 全 7 パッケージ自動テスト一括実行（`E1` / `E3-1`〜`E3-5` / `REQ-01`〜`REQ-09`）
- **テストファイル件数確認（136 件 = 既存 125 件 + 新規 11 件）**:
  - `agent_wire`: `3` 件（既存 3 + 新規 0）
  - `agent_kernel`: `22` 件（既存 21 + 新規 1：`image_ir_and_projection_test.dart`）
  - `agent_domain`: `5` 件（既存 4 + 新規 1：`session_key_context_dir_test.dart`）
  - `agent_drivers`: `41` 件（既存 36 + 新規 5：`file_media_blob_store_test.dart`, `image_validation_and_sanitizer_test.dart`, `session_snapshot_image_compat_test.dart`, `dirty_swap_image_summary_test.dart`, `llm_multimodal_wire_and_vision_test.dart`）
  - `agent_runtime`: `33` 件（既存 30 + 新規 3：`image_turn_lifecycle_and_guards_test.dart`, `image_mem_pagein_reprojection_test.dart`, `group_chat_image_and_mixed_vision_test.dart`）
  - `agent_acp`: `23` 件（既存 22 + 新規 1：`acp_image_prompt_and_group_chat_test.dart`）
  - `agent_workbench`: `9` 件（既存 9 + 新規 0）
  - **合計**: **`136` ファイル**（既存 125 ファイルは基準版 `8c8265d8` から 1 バイトも無変更）
- **実行コマンド**:
  `mise exec -- dart test -j 2 packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
- **実測結果**:
  `10:23 +903: All tests passed!`（`TEST_EXIT=0`、**`903` passed / `0` failed / `0` skipped**、`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` および `HLP-01` 案 A 維持対象の `agent_prompts_test.dart` / `context_generation_cache_test.dart` 全件 pass）
- **検索アンカー**: `WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped`

### ⑤ ローカルループバック HTTP モック LLM ＋ 実デーモンプロセス実行観測（`E2` / `REQ-04, REQ-06, REQ-07, REQ-08, REQ-09`）
- **検証構成**:
  - `.planworks/e2_verify.dart`（検証完了後に削除清掃）にて決定論的ループバック HTTP モック LLM サーバー（`http://127.0.0.1:55476`、`/api/tags`, `/api/show`, `/api/chat` 応答）および一時 `.jj` Bot Home（`@p1` / `@p2`: `local-ollama/vision-mock`、`@p_text`: `local-ollama/text-only-mock`、`@p_err400`: `local-ollama/unknown-400-mock`、`@p_err500`: `local-ollama/unknown-500-mock`）を構築。
  - **形態 A（JIT）**: `mise exec -- dart run packages/agent_acp/bin/agent_os_daemon.dart --bot-home <tmp> --ollama-url http://127.0.0.1:55476 --default-model local-ollama/vision-mock`
  - **形態 B（クリーン `PATH` 単体 AOT）**: `PATH` を `C:\Windows\System32;C:\Windows;<jj_dir>` のみに限定し、同一環境下で **`where.exe dart` exit `1`（不在）** かつ **`where.exe mise` exit `1`（不在）** を実測確認した上で、単体 `build\agent_os_daemon.exe`（および `build\acp_cli_client.exe --help` exit `0`、`build\acp_kanban_app.exe --help` exit `0`）を起動。
- **実測結果比較表（形態 A vs 形態 B）**:

| 観測項目 | 形態 A（JIT）実測値 | 形態 B（クリーン `PATH` 単体 AOT）実測値 |
| :--- | :--- | :--- |
| クリーン `PATH` 環境確認 (`where.exe dart` / `where.exe mise`) | — | `dart` exit `1` / `mise` exit `1` |
| 他 2 AOT 単体起動 (`acp_cli_client.exe --help` / `acp_kanban_app.exe --help`) | — | `exit 0` / `exit 0` |
| **(a)** `initialize` `agentCapabilities.promptCapabilities` | `{"embeddedContext": true, "image": true}` | `{"embeddedContext": true, "image": true}` |
| **(a)** デーモン `stdout` JSON-RPC 2.0 NDJSON 純度 | 総 `55` 行中 非 JSON-RPC **`0` 行** | 総 `55` 行中 非 JSON-RPC **`0` 行** |
| **(b)** Turn 1 Step 1 画像 Wire 受信・EXIF (`SECRET_GPS_EXIF_TAG`) 除去・`Orientation=6` 注記 | `1` 枚受信 / EXIF 除去 `true` / `Orientation=6` 注記 `true` | `1` 枚受信 / EXIF 除去 `true` / `Orientation=6` 注記 `true` |
| **(b)** Turn 1 Step 2 画像非送信・Segment 1 `[ImageRef ... sys_mem_pagein]` スタブのみ | 画像 `0` 枚 / スタブ有 `true` | 画像 `0` 枚 / スタブ有 `true` |
| **(b)** Turn 2 `sys_mem_pagein({"mediaId": ...})` → Step N+1 同一画像再受信 → Step N+2 自動クリア | Step 1: `0` 枚 → Step N+1: 同一 Wire `1` 枚 → Step N+2: `0` 枚 | Step 1: `0` 枚 → Step N+1: 同一 Wire `1` 枚 → Step N+2: `0` 枚 |
| **(b)** base64 非露出（`chat_history`, `llm_io.jsonl`, `syscalls.jsonl`, ACP 通知） | 全 4 チャネル **`0` 件**（ログ実在確認済） | 全 4 チャネル **`0` 件**（ログ実在確認済） |
| **(c1)** 異常系無汚染（`uri` 指定・破損 PNG・`>5 MiB` 超過） | 全 3 件エラー拒否 / Timeline `+0` / Blob `+0` / LLM `+0` 回 | 全 3 件エラー拒否 / Timeline `+0` / Blob `+0` / LLM `+0` 回 |
| **(c2)** Vision 非対応エラー（HTTP 400 / Ollama HTTP 500 `"missing data required for image input"`） | 各モック受信 **`1` 回**（リトライ `0` 回）で `VISION_NOT_SUPPORTED` | 各モック受信 **`1` 回**（リトライ `0` 回）で `VISION_NOT_SUPPORTED` |
| **(d)** グループチャット混在（`@p1`, `@p2` Vision ＋ `@p_text` 非 Vision） | `chat:group` Blob 1 回保存 / `@p1`・`@p2` Step 1 画像受信 / `@p_text` `checking_intent` 呼出 `0` 回で `converged_all_pass` 収束 | `chat:group` Blob 1 回保存 / `@p1`・`@p2` Step 1 画像受信 / `@p_text` `checking_intent` 呼出 `0` 回で `converged_all_pass` 収束 |
| **(d)** `@p_text` 単独メンション画像送信 | `stopReason: "error"` / `VISION_NOT_SUPPORTED` / LLM 呼出 `0` 回 | `stopReason: "error"` / `VISION_NOT_SUPPORTED` / LLM 呼出 `0` 回 |

- **検索アンカー**: `WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed`

### ⑥ `E3` 構造・依存・文書最終照合と `.planworks/` 清掃（`REQ-01, REQ-02, REQ-05, REQ-09`）
1. **外部画像パッケージ・FFI 追加ゼロ (`pubspec.yaml`)**:
   - `git diff --name-only 8c8265d8a046d1d838d0eae5473ab67412ee39fe -- pubspec.yaml packages/*/pubspec.yaml` の出力 **`0` 件**（ルートおよび全 7 パッケージの `pubspec.yaml` が基準版から無変更）。
2. **`agent_kernel` 純度 (`E3-1`)**:
   - `packages/agent_kernel/lib/**` 内の `dart:io` / `package:agent_domain` 走査結果は既存例外 `vfs_namespace.dart:1: import 'dart:io';` のみ（新規・変更ファイルへの混入 `0` 件、`ImageAttachmentRef` 等に生バイト列・base64 フィールドなし）。
3. **`WebResearcher` の `MediaBlobStore` 非保持 (`E3`)**:
   - `packages/agent_runtime/lib/src/kernel_bootstrap.dart` にて `effectiveMediaBlobStore` は LeadAgent の `buildMemPageinSyscallDefinition`・`buildLlmChatSyscallDefinition` 経路にのみ配線され、子 `IsolateWorkerHost` / `WebResearcher` には一切渡されないことを照合確認（アンカー: `"Intentionally never passed to child IsolateWorkerHost / WebResearcher"`）。
4. **監査ログ・ACP 通知・タイムラインの base64 非混入構造 (`E3`)**:
   - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart` の `_buildRequestDebug` / `_buildImageMetaDebug` は `imageCount`, `imageTotalBytes`, `mediaIds` のみを出力し `resolvedImages` バイナリを構造的に含まないことを照合確認。
5. **`WP-6` 更新 7 文書および非変更境界の整合 (`E3`)**:
   - 更新対象 7 文書（`README.md`, `README.en.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/reference.md`, `docs/feature.md`, `docs/cheatsheet/acp_protocol.md`）のみが更新され、`docs/cheatsheet/llm_vision_multimodal.md` の実在（`True`）、ならびに `docs/ref_cli.md` / `docs/ref_app.md` 無変更（差分 `0` 件）を照合確認。
6. **一時検証領域 `.planworks/` 完全清掃**:
   - `Remove-Item -Recurse -Force .planworks` 実行後、`Test-Path .planworks` が **`False`** であることを確認済み（`docs/` 配下への一時ファイル作成 `0` 件）。
- **検索アンカー**: `WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned`

---

## 3. `REQ-01`〜`REQ-09` 証跡検索アンカー対応表（`90_status.md` 転記用）

| REQ ID | 対象設計 ID | 証跡区分 | `E1` / `E2` / `E3` 証跡参照（ファイルパス＋検索アンカー） |
| :---: | :--- | :---: | :--- |
| **`REQ-01`** | `D-1701, D-1708, D-1710` | `E1`, `E3` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"`, `packages/agent_kernel/test/image_ir_and_projection_test.dart`, `packages/agent_drivers/test/session_snapshot_image_compat_test.dart`, `packages/agent_drivers/test/dirty_swap_image_summary_test.dart` |
| **`REQ-02`** | `D-1702` | `E1`, `E3` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"`, `packages/agent_domain/test/session_key_context_dir_test.dart`, `packages/agent_drivers/test/file_media_blob_store_test.dart` |
| **`REQ-03`** | `D-1701, D-1703` | `E1` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `packages/agent_kernel/test/image_ir_and_projection_test.dart`, `packages/agent_runtime/test/image_turn_lifecycle_and_guards_test.dart` |
| **`REQ-04`** | `D-1701, D-1703, D-1708, D-1711` | `E1`, `E2` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"`, `packages/agent_runtime/test/image_mem_pagein_reprojection_test.dart` |
| **`REQ-05`** | `D-1704, D-1708, D-1709, D-1710` | `E1`, `E3` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"`, `packages/agent_drivers/test/image_validation_and_sanitizer_test.dart`, `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart` |
| **`REQ-06`** | `D-1705, D-1710, D-1712` | `E1`, `E2` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"`, `packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart` |
| **`REQ-07`** | `D-1706, D-1710` | `E1`, `E2` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"`, `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart` |
| **`REQ-08`** | `D-1710, D-1713` | `E1`, `E2` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"`, `packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`, `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart` |
| **`REQ-09`** | `D-1707` | `E1`, `E2`, `E3` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-1: web:check exit 0 (463717 bytes, LF)"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-2: dart analyze 0 issues across all 7 packages"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-3: AOT 3 exe built (agent_os_daemon=e10dad1d, acp_cli_client=43137001, acp_kanban_app=eef43491)"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"` |
