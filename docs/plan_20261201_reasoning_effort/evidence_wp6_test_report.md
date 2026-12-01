# WP-6 独立総合検証証跡レポート（`evidence_wp6_test_report.md`）

- **対象プラン**: `docs/plan_20261201_reasoning_effort/`（採用計画版 `r1`）
- **対象 WP / REQ / 設計 ID**: `WP-6` / `REQ-07`（および `REQ-01`〜`REQ-06` の統合・回帰検証） / `[D-1001]`〜`[D-1012]` 全件
- **検証対象ソース版**: Jujutsu 作業ツリー `ynquplrl` / commit `dafb4f7e`（親チェンジ `xrsnkvtk` `ffb80574` / 基準 `main` commit `829905128290ecfa0130e11988d5291d60b60576`）
- **検証実施日時**: `2026-12-01`
- **検証担当**: `fm-dev-tester`（`conversation://db812aec-61e4-432e-b97b-72048e517e46`、製品ソースコード変更 0 件）
- **実行環境**: `Windows 11 (windows_x64) / PowerShell`、`Dart SDK version: 3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`（`mise exec -- dart` 経由）

---

## 1. 全ワークスペース静的解析ゲート（E1: `dart analyze`）

`41_work_packages.md` §4.2 手順 1 に従い、リポジトリルートおよび全 4 パッケージで `mise exec -- dart analyze` を実行した。

| 対象 | 実行コマンド | 終了コード | 結果 |
| :--- | :--- | :---: | :--- |
| リポジトリルート (`fm-agent-kernel`) | `mise exec -- dart analyze` | `0` | `No issues found!`（警告・エラー 0 件） |
| `packages/agent_kernel` | `mise exec -- dart analyze` | `0` | `No issues found!`（警告・エラー 0 件） |
| `packages/agent_drivers` | `mise exec -- dart analyze` | `0` | `No issues found!`（警告・エラー 0 件） |
| `packages/agent_runtime` | `mise exec -- dart analyze` | `0` | `No issues found!`（警告・エラー 0 件） |
| `packages/agent_acp` | `mise exec -- dart analyze` | `0` | `No issues found!`（警告・エラー 0 件） |

**結論（E1 静的解析）**: 全 5 箇所で警告・エラー **0 件**（`dart analyze 5/5 pass`）。

---

## 2. Windows 3 `.exe` AOT ビルド成果物（E2: テスト実行前先行生成）

`41_work_packages.md` §4.2 手順 2 に従い、全テスト実行前に 3 本番バイナリを最新ソース（`ynquplrl dafb4f7e`）から AOT コンパイルした。

```powershell
New-Item -ItemType Directory -Force build | Out-Null
mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart  -o build/acp_cli_client.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart  -o build/acp_kanban_app.exe
```

| 成果物パス | 終了コード | ファイルサイズ | SHA-256 |
| :--- | :---: | :---: | :--- |
| `build/agent_os_daemon.exe` | `0` | `11850240` bytes | `5987002877b4a072afc61850d7c53c6e61fb1a82ee080a0d810216dbce4132d5` |
| `build/acp_cli_client.exe` | `0` | `7659008` bytes | `0ca35d9d4910b96fed13e18e7970c0248c56badbe215e58edd642c6c3ef27763` |
| `build/acp_kanban_app.exe` | `0` | `7433728` bytes | `d9d6c61817dcfaca35a3ce7c84ddf5dc8abb5698f7fcccc919fea0c013b65129` |

**結論（E2 AOT ビルド）**: 3 `.exe` すべてビルド成功（`3 .exe AOT build pass`）。

---

## 3. 全 4 パッケージ回帰・新規・純粋性・E2E テスト（E1: `dart test`）

### 3.1 テスト資産件数照合（`env_manifest.md` 予定: 既存 89 + 新規 5 = 94 ファイル）

| パッケージ | 既存ファイル数 | 新規ファイル数 | 実測合計 | 新規テストファイル |
| :--- | :---: | :---: | :---: | :--- |
| `packages/agent_kernel` | 19 | 1 | **20** | `packages/agent_kernel/test/reasoning_effort_test.dart` |
| `packages/agent_drivers` | 27 | 2 | **29** | `packages/agent_drivers/test/llm_router_reasoning_effort_test.dart`, `packages/agent_drivers/test/provider_reasoning_effort_test.dart` |
| `packages/agent_runtime` | 25 | 1 | **26** | `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart` |
| `packages/agent_acp` | 18 | 1 | **19** | `packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart` |
| **合計** | **89** | **5** | **94** | **`env_manifest.md` 予定 94 ファイルと完全一致** |

### 3.2 ホスト環境変数の観測状態（実行開始前）

`GEMINI_API_KEY`: `set` / `GOOGLE_API_KEY`: `unset` / `OPENAI_API_KEY`: `unset` / `OPENROUTER_API_KEY`: `unset` / `NOUS_API_KEY`: `unset` / `OLLAMA_API_KEY`: `unset`（※ 値は一切出力・記録していない）。

### 3.3 パッケージ別テスト実行結果

| パッケージ | 実行条件・コマンド | ファイル数 | 結果（件数） | 終了コード | 観測メモ |
| :--- | :--- | :---: | :--- | :---: | :--- |
| `packages/agent_kernel` | `Push-Location packages/agent_kernel; mise exec -- dart test -r compact` | 20 | **`+158: All tests passed!`** | `0` | 既存 19 + 新規 `reasoning_effort_test.dart` 全件 pass |
| `packages/agent_drivers`（参考: ホスト既定環境） | `Push-Location packages/agent_drivers; mise exec -- dart test -r compact`（`GEMINI_API_KEY=set`） | 29 | `+212 -1` | `1` | 既存 `new_providers_driver_test.dart` の `GOOGLE_API_KEY` フォールバック検証 1 件のみ、ホストの `GEMINI_API_KEY` 設定と干渉（WP-2 引き継ぎ既知条件） |
| `packages/agent_drivers`（分離環境） | `Push-Location packages/agent_drivers; $env:GEMINI_API_KEY=''; mise exec -- dart test -r expanded` | 29 | **`+213: All tests passed!`** | `0` | 既存 27 + 新規 2 ファイル（`llm_router_reasoning_effort_test.dart`, `provider_reasoning_effort_test.dart`）全件 pass |
| `packages/agent_runtime` | `Push-Location packages/agent_runtime; mise exec -- dart test -r expanded` | 26 | **`+137: All tests passed!`** | `0` | 既存 25 + 新規 `reasoning_effort_runtime_integration_test.dart` 全件 pass |
| `packages/agent_acp`（参考: ホスト既定環境） | リポジトリルートから `mise exec -- dart test packages/agent_acp/test -r expanded`（`OPENROUTER_API_KEY=unset`） | 19 | `+91 -1` | `1` | 既存 `acp_server_test.dart` L461 の `openrouter` modelOverride テスト 1 件のみ、`OPENROUTER_API_KEY` 未設定により `JsonRpcException(-32602: Provider "openrouter" is disabled or missing credentials/baseUrl.)` で失敗（WP-4 引き継ぎ既知条件）。他 91 件（`stage3_architecture_and_purity_test.dart`, `multiprocess_stdout_purity_test.dart`, `kanban_daemon_e2e_test.dart`, `kanban_bot_workbench_e2e_test.dart`, `acp_reasoning_effort_and_cli_test.dart` 含む）は全件 pass |
| `packages/agent_acp`（ダミー鍵環境） | リポジトリルートから `$env:OPENROUTER_API_KEY='dummy-test-key'; mise exec -- dart test packages/agent_acp/test -r compact` | 19 | **`+92: All tests passed!`** | `0` | 既存 18 + 新規 `acp_reasoning_effort_and_cli_test.dart` 全 92 件 pass（モックドライバ使用・実外部通信なし） |

**結論（E1 全テスト総合）**: **全 4 パッケージ 94 テストファイル・計 600 件全件 pass（`158 + 213 + 137 + 92 = 600`、失敗 0・skip 0）**。

---

## 4. 実バイナリ `--help`・SDK 除外クリーン PATH・`stdout` 純度確認（E2）

`41_work_packages.md` §4.2 手順 4 に従い、`PATH` を `C:\WINDOWS\System32;C:\WINDOWS` のみに制限し、`dart` および `mise` が完全に解決不能（`dart in PATH: NOT_FOUND`, `mise in PATH: NOT_FOUND`）な環境で 3 `.exe` を直接起動・観測した。

| 実行コマンド（`PATH=C:\WINDOWS\System32;C:\WINDOWS`） | 終了コード | `stdout` バイト数 | `stderr` バイト数 | `--reasoning-effort` 検出・観測内容 |
| :--- | :---: | :---: | :---: | :--- |
| `build\agent_os_daemon.exe --help` | `0` | `0` | `1590` | **検出 (`True`)**: `--reasoning-effort      Explicit startup reasoning effort (default|off|minimal|low|medium|high|xhigh|max).`（ヘルプも `stderr` 出力で `stdout` 0 バイト維持） |
| `build\acp_cli_client.exe --help` | `0` | `2218` | `0` | **検出 (`True`)**: `context inspect ... [--reasoning-effort <level>]` および `--reasoning-effort      Initial reasoning effort (default|off|minimal|low|medium|high|xhigh|max).` |
| `build\acp_kanban_app.exe --help` | `0` | `1667` | `0` | **検出 (`True`)**: `--reasoning-effort      Explicit startup reasoning effort (default|off|minimal|low|medium|high|xhigh|max).` |
| `build\agent_os_daemon.exe --reasoning-effort invalid` | `64` | **`0`** | `76` | `Invalid --reasoning-effort "invalid": Invalid --reasoning-effort "invalid".`（終了コード `64`・`stdout` 0 バイト・`stderr` 非空） |
| `build\acp_cli_client.exe --reasoning-effort invalid` | `64` | **`0`** | `76` | `Invalid --reasoning-effort "invalid": Invalid --reasoning-effort "invalid".`（終了コード `64`・`stdout` 0 バイト・`stderr` 非空） |
| `build\acp_kanban_app.exe --reasoning-effort invalid` | `64` | **`0`** | `135` | `Invalid --reasoning-effort: Invalid reasoning effort "invalid". Expected one of: default, off, minimal, low, medium, high, xhigh, max.`（終了コード `64`・`stdout` 0 バイト・`stderr` 非空） |

**結論（E2 実バイナリ起動・純度）**: SDK 除外クリーン PATH 下で 3 `.exe` の `--help` に `--reasoning-effort` が表示され、不正値指定時は 3 バイナリすべて終了コード `64`・`stdout` 0 バイト・`stderr` 非空で Fail-Closed 終了することを確認（`E2 3 .exe clean-PATH & stdout-purity pass`）。

---

## 5. 一次資料・設計・アーキテクチャ純粋性突合（E3）

### 5.1 アーキテクチャ純粋性（`E3-1`〜`E3-5`）

`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`・`multiprocess_stdout_purity_test.dart`・`kanban_unit_and_security_test.dart` の全件 pass および直接コード確認により、以下 5 項目の成立を確認した：

- **`E3-1`**: `packages/agent_kernel` へ外部パッケージ依存・`dart:io`・`stdout` 参照を追加していない（新規 `reasoning_effort.dart` も純粋 Dart）。
- **`E3-2`**: 子 Isolate 経路（`IsolateWorkerHost` -> `ChildWorkerLaunchConfig` -> `IsolateChildWorkerBackend` `rawInit` -> `SubAgentWorker`）はプリミティブ文字列のみ伝搬し、子 Isolate 側で `JjDriver` を非複製。
- **`E3-3`**: デーモン／ランタイム／Wire 経路（新規 `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart` 含む）で `JsonRpcPeer` / `WireJsonRpcPeer` 外の `stdout` 参照 0 件。
- **`E3-4`**: `acp_kanban_app` 推移 import グラフに `agent_kernel` / `agent_drivers` / `agent_runtime` / `package:agent_acp/agent_acp.dart` の参照 0 件（`wire_reasoning_effort.dart` は Dart stdlib のみ・import 0 件）、外部 CDN URL 0 件、`InternetAddress.loopbackIPv4` 固定、CSRF 保護維持。
- **`E3-5`**: 本番 3 バイナリ CLI に SSRF 緩和フラグ・クラッシュ注入バックドア 0 件。

### 5.2 一次資料（`docs/cheatsheet/llm_reasoning_effort.md`）と全 7 ドライバ・ACP 仕様の突合

`packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart`、全 7 ドライバ、および `packages/agent_acp/lib/src/acp_server.dart` を一次資料および `40_specification.md` / `42_spec_*.md` と突合した結果：

1. **未指定不変（`B-01`）**: `ReasoningEffortMapper` の全 7 プロバイダ経路で `requested == null` 時に `ReasoningEffortWireAction.notRequested` を返し、reasoning/thinking キーを一切出力しない。
2. **OpenAI (`openai` / `OpenAiDriver`)**: `o1`/`o3`/`o4`（`low..high`）、`gpt-5`（`minimal..high`）、`gpt-5.1`（`off,low..high`）、`gpt-5.2..5.4`（`off,low..xhigh`）、`gpt-5.4-pro`（`medium..xhigh`）、`gpt-5.5+`/`gpt-6*`（`gpt-6.1-sol` は `none`/`minimal` 除外、`gpt-6-astra`/`6.2-astra`/`6.2-sol` は `none` 除外）の値域表と非 reasoning モデル（`gpt-4o`/`4.1` 等）省略ガードが `llm_reasoning_effort.md` §2.1 と一致。
3. **OpenRouter (`openrouter` / `OpenRouterDriver`)**: `openai/*` と `google/gemini-3+*` サブファミリのゼロ HTTP 最近傍シフト、その他モデルの全 7 段階 `reasoning.effort`（`off` -> `"none"`）、および `thinkingBudget` 非生成（`B-03`）が `llm_reasoning_effort.md` §2.2 および `[D-1005]` と一致。
4. **Gemini (`gemini` / `GeminiDriver`)**: `isGemini3OrNewer` ガードにより Gemini 2.5 系以前へ `thinkingConfig` / `thinkingBudget` を生成しない（`B-03`）。Gemini 3+ モデル別値域（`3-pro`, `3.1-pro`, `3-flash` 等, `3.8-flash`/`4-carbon`/`4-argon`, `4-neon`/`4-hydrogen`）と `generationConfig.thinkingConfig.thinkingLevel` 小文字出力が `llm_reasoning_effort.md` §2.3 と一致。
5. **Ollama (`local-ollama` / `ollama-cloud` / `OllamaDriver`)**: `POST /api/show` `thinking.values` パース（正/負キャッシュ TTL 検証含む）、オフラインモデルファミリ表（`gpt-oss`, `qwen3.8`, `gemma4`/`qwen3.5`/`deepseek3.1` boolean-only、非思考ファミリ `none`、未知モデルの安全 boolean フォールバック）、および `off` -> `think: false`（`B-04`）が `llm_reasoning_effort.md` §2.4 と一致。
6. **Nous Portal (`nous-portal`) & `openai-compat` (`LocalOpenAiCompatDriver` / `OpenAiCompatDriver`)**: 未指定時は非送出（`B-01`）、指定時はトップレベル `reasoning_effort`（`off` -> `"none"`）を送出する仕様（`[D-1005]` §5.5、`llm_reasoning_effort.md` §2.5・§4.1）と一致。
7. **ACP v1 `configOptions` (`acp_server.dart`)**: `id: 'reasoning_effort'`, `category: 'thought_level'` を使用し、ルート直下の未知独自キー 0 件・更新応答で全 `configOptions` 配列を返却する仕様が `llm_reasoning_effort.md` §2.6 および `[D-1010]` と一致。

---

## 6. 対象外・未確認事項・残リスク

- **クラウド 5 プロバイダ実機ライブ API 疎通（対象外）**:
  - OpenAI / OpenRouter / Gemini / Ollama Cloud / Nous Portal への有償・ネットワーク依存の実機ライブ API 疎通テストは、`30_requirement.md` §2 および `40_specification.md` §5 により **合格必須ゲートの対象外** と合意されている。
  - 本検証では一次資料（`docs/cheatsheet/llm_reasoning_effort.md`）との突合（`E3`）およびモック HTTP / ユニットテスト（`E1`）により代替確認済み。残リスク（プロバイダ側の非互換仕様変更や新モデルの例外挙動）は `docs/cheatsheet/llm_reasoning_effort.md` §5 で管理される。
- **ホスト環境変数依存の既存テスト 2 件の再現条件**:
  - `packages/agent_drivers/test/new_providers_driver_test.dart` の `GOOGLE_API_KEY` フォールバックテストは、ホストに `GEMINI_API_KEY` が設定されている場合に干渉するため `$env:GEMINI_API_KEY = ''` で分離実行して pass を確認した。
  - `packages/agent_acp/test/acp_server_test.dart` L461 の `openrouter` modelOverride テストは、`OPENROUTER_API_KEY` が未設定の場合にプロバイダ無効扱い（`-32602`）となるため `$env:OPENROUTER_API_KEY = 'dummy-test-key'` で実行して pass を確認した（実外部通信なし）。

---

## 7. REQ-01〜REQ-07 対応証跡サマリ（`fm-dev-acceptance` 引き渡し用）

| REQ | 対象設計 ID | 証跡区分 | 本レポート内アンカー・関連テスト資産 |
| :--- | :--- | :---: | :--- |
| **REQ-01** | `D-1001`, `D-1002`, `D-1003` | `E1`, `E3` | `evidence_wp6_test_report.md:"packages/agent_kernel"`, `evidence_wp6_test_report.md:"E3-1"`, `packages/agent_kernel/test/reasoning_effort_test.dart` |
| **REQ-02** | `D-1002`, `D-1004`, `D-1005` | `E1`, `E3` | `evidence_wp6_test_report.md:"packages/agent_drivers"`, `evidence_wp6_test_report.md:"5.2 一次資料"`, `packages/agent_drivers/test/provider_reasoning_effort_test.dart`, `packages/agent_drivers/test/llm_router_reasoning_effort_test.dart` |
| **REQ-03** | `D-1006`, `D-1007` | `E1`, `E3` | `evidence_wp6_test_report.md:"packages/agent_runtime"`, `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`, `packages/agent_drivers/test/session_snapshot_and_job_store_test.dart`, `packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart` |
| **REQ-04** | `D-1006`, `D-1008`, `D-1009` | `E1`, `E3` | `evidence_wp6_test_report.md:"packages/agent_runtime"`, `evidence_wp6_test_report.md:"E3-2"`, `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`, `packages/agent_drivers/test/board_card_store_test.dart` |
| **REQ-05** | `D-1010` | `E1`, `E3` | `evidence_wp6_test_report.md:"packages/agent_acp"`, `evidence_wp6_test_report.md:"E3-3"`, `evidence_wp6_test_report.md:"ACP v1"`, `packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart` |
| **REQ-06** | `D-1011`, `D-1012` | `E1`, `E3` | `evidence_wp6_test_report.md:"packages/agent_acp"`, `evidence_wp6_test_report.md:"E3-4"`, `packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart`, `packages/agent_acp/test/kanban_unit_and_security_test.dart`, `packages/agent_acp/test/kanban_workbench_server_test.dart`, `packages/agent_acp/test/kanban_workbench_ui_test.dart` |
| **REQ-07** | `D-1001`, `D-1012` | `E1`, `E2` | `evidence_wp6_test_report.md:"dart analyze 5/5 pass"`, `evidence_wp6_test_report.md:"3 .exe AOT build pass"`, `evidence_wp6_test_report.md:"計 600 件全件 pass"`, `evidence_wp6_test_report.md:"E2 3 .exe clean-PATH & stdout-purity pass"` |
