# WP-13 独立統合検証・AOT 3 バイナリビルド＆純度検証 証跡レポート

- **担当専門役**: Lv.3 `fm-dev-tester`（実装担当から独立した実行・観測）
- **対象 WP / 対象 REQ / 設計 ID**: `WP-13` / `REQ-01`〜`REQ-10` 全件（特に `REQ-10`, `[D-1328]`, 合意 `B-04` 上限）
- **対象プラン**: `docs/plan_20261202_refactoring/`（Full 区分・採用計画版 `r1`）
- **対象ソース版**: Git HEAD `52a163b36d4b5d2de3695022781cd731ce9660d3` ＋ `WP-1`〜`WP-12` 全実装完了作業ツリー（`git status --short` 差分エントリ数 `233`）
- **実行日時**: `2026-12-03`（JST）
- **実行環境（実測）**:
  - OS / Shell: Windows 11 (64-bit) / PowerShell (`BypassSandbox: true` にて `mise` / `jj` ユーザープロファイル参照およびローカルループバック試験を実行)
  - `mise`: `2026.12.0 windows-x64 (2026-12-01)`
  - `dart`: `Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
  - `jj`: `jj 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`
- **実行順序遵守**: ステップ 1（依存解決）→ ステップ 2（静的解析）→ ステップ 3（Web UI アセット同期検証）→ **ステップ 4（Windows AOT 3 `.exe` 先行再ビルド）** → **ステップ 5（隔離環境での全 7 パッケージ自動テスト＆最新 3 `.exe` 純度テスト）** → ステップ 6（横断構造検査 `E3`）の順序で実施。

---

## 1. 検証結果サマリ（`WP-13` 全 6 ステップ）

| ステップ | 確認項目 | Evidence class | 期待結果 | 実測結果 | 観測一致 |
| --- | --- | --- | --- | --- | --- |
| Step 1 | ワークスペース依存解決 (`dart pub get`) | `E1` | 終了コード `0` | 終了コード `0`（`Got dependencies!`） | 一致 |
| Step 2 | 全 7 パッケージ静的解析 (`dart analyze`) | `E1` | 全 7 パッケージでエラー・警告 `0` 件 | 終了コード `0`（`No issues found!`） | 一致 |
| Step 3 | Web UI アセット決定論同期検証 (`embed_web_assets.dart --check`) | `E1` | 終了コード `0`・LF バイト完全一致 | 終了コード `0`（`146689 bytes, LF` 一致） | 一致 |
| Step 4 | Windows AOT 3 バイナリ先行強制再ビルド (`mise run --force build`) | `E1` | 全 3 本ビルド成功・計画開始時 SHA-256 から全件更新 | 終了コード `0`（`7.56s`）・3 本すべて最新生成＆SHA-256 更新確認 | 一致 |
| Step 5a | 隔離環境・全 7 パッケージ自動テスト (`dart test -j 4`) | `E1` | 全件 pass（`0 failure`, `0 skip`） | 終了コード `0`（**`698 passed, 0 failed, 0 skipped`**, 所要 `03:40`） | 一致 |
| Step 5b | 純度＆最新 3 `.exe` クリーン `PATH` テスト (`stage3_architecture_and_purity_test.dart -r expanded`) | `E1` + `E3` | `E3-1`〜`E3-5` および最新 3 `.exe` 単体起動・NDJSON 純度全件 pass | 終了コード `0`（**`8 passed, 0 failed, 0 skipped`**, 所要 `00:09`） | 一致 |
| Step 6 | 横断構造検査（生 `jj`・レガシー 3 種・二重台帳・`deleteSync`・7 パッケージ `pubspec.yaml`・Ring 0 純度・`bin/` 移設・ファイル件数） | `E3` | 設計 `[D-1301]`〜`[D-1328]` および `40_specification.md` §1.2 に全件一致 | 全 8 観点すべて期待通り（違反 0 件） | 一致 |

---

## 2. Step 1〜Step 3 実行詳細（依存解決・静的解析・Web UI 同期）

### Step 1: 依存解決
- **コマンド**: `mise exec -- dart --suppress-analytics pub get`
- **期待値**: 終了コード `0`
- **実測値**: 終了コード `0`
  ```text
  Resolving dependencies...
  Downloading packages...
  Got dependencies!
  ```

### Step 2: 全 7 パッケージ静的解析
- **コマンド**: `mise exec -- dart --suppress-analytics analyze`
- **期待値**: 全 7 パッケージでエラー・警告 `0` 件（終了コード `0`）
- **実測値**: 終了コード `0`
  ```text
  Analyzing fm-agent-kernel...
  No issues found!
  ```

### Step 3: Web UI アセット決定論同期検証
- **コマンド**: `mise exec -- dart --suppress-analytics run packages/agent_workbench/tool/embed_web_assets.dart --check`
- **期待値**: 終了コード `0`、`packages/agent_workbench/lib/src/kanban_ui_assets.dart` が `packages/agent_workbench/web/**` からの決定論 LF 出力と完全一致
- **実測値**: 終了コード `0`
  ```text
  [embed_web_assets] OK: kanban_ui_assets.dart matches web/ sources (146689 bytes, LF).
  ```

---

## 3. Step 4 実行詳細（Windows AOT 3 バイナリ最新先行再ビルド＆SHA-256 比較）

- **コマンド**: `mise run --force build`（`mise.toml` 定義：`build:daemon`, `build:cli`, `build:kanban`）
  - `build:daemon`: `dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe`（`7.47s`）
  - `build:cli`: `dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe`（`3.41s`）
  - `build:kanban`: `dart compile exe packages/agent_workbench/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe`（`2.25s`）
- **期待値**: 終了コード `0`、全 3 本が最新ソースから再生成され、`env_manifest.md` 記録の計画開始時点 SHA-256 からすべて更新されていること
- **実測値**: 終了コード `0`（全体 `7.56s`）。全 3 本とも更新確認済み。

| バイナリ | 計画開始時サイズ (`env_manifest.md`) | 計画開始時 SHA-256 (`env_manifest.md`) | WP-13 再ビルド後サイズ | WP-13 最終更新時刻 (JST) | WP-13 再ビルド後 SHA-256 | 更新確認 |
| --- | ---: | --- | ---: | --- | --- | --- |
| `build/agent_os_daemon.exe` | `11,890,688` bytes | `adfca6851d61df5e586d427fa2df9a310c7fe437f9f491a6b3c5803dd96faa2b` | `12,001,280` bytes | `2026-12-03T04:11:18.8598368+09:00` | `a162adb7262f0680f0b7b238648d6e996fc6cc142d6e577583a471a5ed07c599` | 更新済み |
| `build/acp_cli_client.exe` | `7,699,456` bytes | `c8268d98e9287f10da9e06828da47b3c6ef93329441cbb333bd482c3c0c866ba` | `7,705,600` bytes | `2026-12-03T04:11:14.7990422+09:00` | `f99b51ee011f02867c3390b1e71de00e1fe2b3f7a0f251b0a31494d3caba8eed` | 更新済み |
| `build/acp_kanban_app.exe` | `7,433,728` bytes | `08e930025e37552d8ff8024241f2f5ebd6b7e76cd9b1e37964c4f7806be2273b` | `7,419,904` bytes | `2026-12-03T04:11:13.6336089+09:00` | `3893538d16150d8824140e0e05cdabe66a441b02fb6311ff4aa6a4bb9ddeacb5` | 更新済み（WP-8 中間版 `106d4621...` からも更新） |

---

## 4. Step 5 実行詳細（隔離環境・全 7 パッケージ自動テスト＆最新 3 `.exe` 純度検証）

### 環境隔離条件
実行直前のプロセス環境から以下の外部 API キー環境変数を除去した上で実行:
`OPENROUTER_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `NOUS_API_KEY`, `OLLAMA_API_KEY`, `OPENAI_COMPAT_API_KEY`, `ANTHROPIC_API_KEY`, `GOOGLE_API_KEY`, `NOUS_PORTAL_API_KEY`, `LOCAL_OPENAI_API_KEY`

### Step 5a: 全 7 パッケージ自動テスト一括実行
- **コマンド**:
  ```powershell
  mise exec -- dart --suppress-analytics test -j 4 -r compact packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test
  ```
- **期待値**: 全 7 パッケージのテストが全件 pass（`0 failure`, `0 skip`、終了コード `0`）
- **実測値**: 終了コード `0`
  - 最終サマリ行: **`03:40 +698: All tests passed!`**
  - 集計: **698 passed / 0 failed / 0 skipped**（ログ全体で `~N` skip 表記 0 件、`-N` failure 表記 0 件を確認）

### Step 5b: `stage3_architecture_and_purity_test.dart` 個別詳細実行（`-r expanded`）
- **コマンド**:
  ```powershell
  mise exec -- dart --suppress-analytics test -r expanded packages/agent_acp/test/stage3_architecture_and_purity_test.dart
  ```
- **対象バイナリ**: Step 4 で直前に再ビルドした最新 `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`
- **期待値**: `E3-1`〜`E3-5` および AOT 3 バイナリ単体起動・クリーン `PATH`（`dart`/`mise` 除外）・`--help`・`initialize`・`KANBAN_READY`・並列 `WorkspaceWorker` + `stdio` MCP 下の `stdout` 100% NDJSON 純度＆秘密非漏洩・子 Isolate 異常時 `stderr` リダイレクトの全テストが pass
- **実測値**: 終了コード `0`（**`00:09 +8: All tests passed!`** — 8 passed / 0 failed / 0 skipped）

| # | テスト名（`-r expanded` 実測出力） | 結果 |
| --- | --- | --- |
| 1 | `Stage 3 E3 Automated Architecture & Purity Checks [D-301]..[D-324] E3-1 [D-301], [D-1316], [D-1320], [D-1321], [D-1328]: 7-package workspace & agent_wire, agent_kernel & agent_domain enforce purity boundaries` | PASS |
| 2 | `Stage 3 E3 Automated Architecture & Purity Checks [D-301]..[D-324] E3-2 [D-308]: child Isolate code does not replicate JjDriver; host owns single JjDriver._mutex` | PASS |
| 3 | `Stage 3 E3 Automated Architecture & Purity Checks [D-301]..[D-324] E3-3 [D-324], [D-1316]: daemon/engine path has 0 direct stdout refs outside agent_wire JsonRpcPeer` | PASS |
| 4 | `Stage 3 E3 Automated Architecture & Purity Checks [D-301]..[D-324] E3-4 [D-322], [D-323], [D-1318], [D-1319]: agent_workbench has 0 engine deps/imports, no agent_acp shim, 0 external CDN URLs, loopbackIPv4 only` | PASS |
| 5 | `Stage 3 E3 Automated Architecture & Purity Checks [D-301]..[D-324] E3-5 [D-315], [D-324], [D-1318], [D-1324]: production 3 binary CLIs and split CLI/workbench modules have 0 SSRF relaxation flags or crash-injection backdoors` | PASS |
| 6 | `Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324] all 3 built .exe binaries start standalone with dart/mise excluded from PATH` | PASS |
| 7 | `Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324] AOT agent_os_daemon.exe maintains 100% NDJSON stdout purity under parallel WorkspaceWorkers + stdio MCP subprocess + secret redaction` | PASS |
| 8 | `Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324] Child Isolate intentional print() and uncaught exception redirect to stderr with 0 stdout bytes` | PASS |

---

## 5. Step 6 実行詳細（横断構造検査 `E3` の独立確認）

### 5.1 本番 `packages/*/lib/` における生 `jj` 実行呼び出し検査（`[D-1307]`）
- **期待値**: `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart` 以外で `jj` を実行する `Process.run` / `Process.runSync` / `Process.start` が **0 件**。
- **実測値**: **0 件**（全 `Process.run` / `Process.start` ヒットを全件分類確認済み）:
  - `jj` 実行（唯一の許可箇所）: `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart`（L77, L169）
  - 非 `jj` 実行（すべて正当な別用途）:
    - `packages/agent_drivers/lib/src/jj/jj_workspace_ops.dart:254`: `dart pub get --offline`
    - `packages/agent_runtime/lib/src/worker/isolate_worker_host.dart:386`: `dart pub get --offline`
    - `packages/agent_drivers/lib/src/exec/win32_job_exec_driver.dart:233`: Win32 Job Object 配下コマンド実行
    - `packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart:101`: `stdio` MCP サーバー起動
    - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart:397`: `agent_os_daemon` 起動
    - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart:149`: `agent_os_daemon` 起動
    - `packages/agent_workbench/lib/src/kanban_cli_runner.dart:367,373,375`: ローカルブラウザ起動（`cmd`/`open`/`xdg-open`）

### 5.2 レガシー 3 種残存検査（`[D-1315]`, `B-03`）
`packages/*/{lib,test}/**/*.dart` 全件検索:
- `JjProcessAuditInfoProvider`: **0 件**
- `ProcessAwarePageFreshnessChecker`: **0 件**
- `checkFreshnessForProcess`: **0 件**
- `SyscallAfterTransformHook`: **0 件**
- 同期 `\bprepareFrameForModel\s*\(`: **0 件**
- `sys_proc_control`: **0 件**

### 5.3 旧二重台帳同期コールバック・可変レジストリ検査（`[D-1323]`）
`packages/*/{lib,test}/**/*.dart` 全件検索:
- `syncFromTaskNode`: **0 件**
- `onTaskMutated`: **0 件**
- `onTaskRemoved`: **0 件**
- `attachBoardSyncCallbacks`: **0 件**
- `notifyTaskMutated`: **0 件**
- `stackedTaskRegistry`（大文字小文字区別・フィールド参照）: **0 件**
  - （参考：`packages/*/lib/` における `StackedTaskRegistry` 型参照は `agent_domain/lib/src/stacked_task.dart:143` のクラス定義、および `board_card.dart:656` / `workspace_task_ledger.dart:633` での静的 ID バリデーション `validTaskIdPattern` / `isValidTaskId` 呼び出しのみであり、`JjDriver`・`BoardCoordinator`・`StackedTaskManager` の可変レジストリ保持は 0 件）

### 5.4 一時ディレクトリ生 `.deleteSync(recursive: true)` 検査（`[D-1327]`）
- `packages/*/test/**/*.dart` 全件検索（正規表現 `deleteSync\s*\([^)]*recursive\s*:\s*true`）: **0 件**（全 7 パッケージで `safeDeleteDir` へ統一済み）

### 5.5 ルートおよび全 7 パッケージ `pubspec.yaml` 依存上限照合（`40_specification.md` §1.2）
全 8 ファイル（ルート + 7 パッケージ）を直接読み取り照合した結果、すべて `version: 0.1.0` / `publish_to: none` / `environment: sdk: ^3.10.0` / `resolution: workspace` / `dev_dependencies: lints: ">=5.0.0 <7.0.0", test: ^1.25.0` を満たし、`dependencies` 上限と完全一致:

| ファイル | 実測 `dependencies` | `40_specification.md` §1.2 一致 |
| --- | --- | --- |
| `pubspec.yaml`（ルート） | `workspace`: 7 パッケージ全登録（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`） | 一致 |
| `packages/agent_wire/pubspec.yaml` | `path: ^1.9.0` | 一致 |
| `packages/agent_kernel/pubspec.yaml` | `agent_wire: ^0.1.0`, `collection: ^1.19.0`, `crypto: ^3.0.6`, `meta: ^1.15.0`, `path: ^1.9.0` | 一致 |
| `packages/agent_domain/pubspec.yaml` | `agent_kernel: ^0.1.0`, `agent_wire: ^0.1.0`, `crypto: ^3.0.6`, `meta: ^1.15.0`, `path: ^1.9.0` | 一致 |
| `packages/agent_drivers/pubspec.yaml` | `agent_domain: ^0.1.0`, `agent_kernel: ^0.1.0`, `agent_wire: ^0.1.0`, `crypto: ^3.0.6`, `ffi: ^2.1.3`, `glob: ^2.1.2`, `html: ^0.15.7`, `http: ^1.2.2`, `path: ^1.9.0`, `yaml: ^3.1.2` | 一致 |
| `packages/agent_runtime/pubspec.yaml` | `agent_domain: ^0.1.0`, `agent_drivers: ^0.1.0`, `agent_kernel: ^0.1.0`, `agent_wire: ^0.1.0`, `meta: ^1.15.0`, `path: ^1.9.0` | 一致 |
| `packages/agent_acp/pubspec.yaml` | `agent_domain: ^0.1.0`, `agent_drivers: ^0.1.0`, `agent_kernel: ^0.1.0`, `agent_runtime: ^0.1.0`, `agent_wire: ^0.1.0`, `args: ^2.5.0`, `path: ^1.9.0` | 一致 |
| `packages/agent_workbench/pubspec.yaml` | `agent_wire: ^0.1.0`, `args: ^2.5.0`, `path: ^1.9.0`（エンジン依存・`agent_acp` 依存ともに 0 件） | 一致 |

### 5.6 Ring 0 (`agent_kernel`)・`agent_domain` 純度および `bin/acp_kanban_app.dart` 移設検査
- `packages/agent_kernel/lib/` 内 `dart:io` import: **1 件**（`packages/agent_kernel/lib/src/vfs_namespace.dart:1` のみ。`[D-008]` 読取専用シンボリックリンク実体解決例外）
- `packages/agent_kernel/lib/` 内 `agent_domain` 参照: **0 件**
- `packages/agent_domain/lib/` 内 `dart:io` import: **0 件**
- `packages/agent_acp/bin/acp_kanban_app.dart`: **不在**（`Test-Path = False`、`B-02` 準拠）
- `packages/agent_workbench/bin/acp_kanban_app.dart`: **存在**（`Test-Path = True`、`B-02` 準拠）
- `README.md` 7 パッケージ構成表・`embed_web_assets.dart --check`・全 7 パッケージ `dart test`・`packages/agent_workbench/bin/acp_kanban_app.dart` 起動例: 記載確認済み（旧 `packages/agent_acp/bin/acp_kanban_app` 参照なし）

### 5.7 全 7 パッケージ ファイル件数内訳（`env_manifest.md` 更新材料）

| パッケージ | 本番 `lib/**/*.dart` | `bin/*.dart` | テスト `*_test.dart` | `test/support/*.dart` | その他テスト資産 | `test/**/*.dart` 計 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `packages/agent_wire` | 8 | 0 | 2 | 1 | 0 | 3 |
| `packages/agent_kernel` | 29 | 0 | 21 | 1 | 0 | 22 |
| `packages/agent_domain` | 9 | 0 | 3 | 0 | 0 | 3 |
| `packages/agent_drivers` | 79 | 0 | 33 | 1 | 1 (`fixtures/mock_stdio_mcp_server.dart`) | 35 |
| `packages/agent_runtime` | 32 | 0 | 26 | 1 | 0 | 27 |
| `packages/agent_acp` | 15 | 2 | 15 | 1 | 0 | 16 |
| `packages/agent_workbench` | 6 | 1 | 5 | 1 | 0 | 6 |
| **合計（7 パッケージ）** | **178** | **3** | **105** | **6** | **1** | **112** |

（参考：計画開始時ベースライン `env_manifest.md` では 4 パッケージ構成、本番 `lib/**/*.dart` 129 ファイル、`*_test.dart` 98 ファイル、`test/**/*.dart` 99 ファイル。）

---

## 6. 対象外（`B-04` 合意）と観測境界

- **対象外（実施せず、`30_requirement.md` §3.2 および `B-04` 合意準拠）**:
  - 実クラウド／実ローカル LLM サーバーへのライブ通信（モック HTTP による `E1` 自動テストで検証）
  - 実ブラウザ（GUI / Headless）による画面操作観測（`E2`；Web UI は `embed_web_assets.dart --check`・`kanban_workbench_ui_test.dart`・`KanbanServer` HTTP/WS 統合テスト・`E3-4` 静的/実行時検査で検証）
  - 性能ベンチマーク計測（`E4`）
- **独立判定の境界**: 本レポートは `fm-dev-tester` による独立実行・観測結果（`E1` + `E3`）であり、`REQ-01`〜`REQ-10` の最終 `Acceptance` 合否判定は後続の独立受入担当 `fm-dev-acceptance` が実施する。
