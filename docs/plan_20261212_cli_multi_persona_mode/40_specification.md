# 40_specification.md — 全体アーキテクチャ・横断契約・設計 ID マップ（`acp_cli_client` マルチペルソナ Bot モード導入＆テスト CLI 実用拡張）

- **プラン**: `docs/plan_20261212_cli_multi_persona_mode/` / **基準ソース版**: Git `HEAD` `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`
- **入力要求定義（正本）**: [30_requirement.md](./30_requirement.md)（[00_memo.md](./00_memo.md), [10_claim.md](./10_claim.md), [20_app_requirement.md](./20_app_requirement.md)） / **進捗管理正本**: [90_status.md](./90_status.md)
- **分割詳細仕様書マップ**:
  1. [42_spec_mode_and_session_routing.md](./42_spec_mode_and_session_routing.md) — `agent_wire` 共通 Bot Home 自動検出・`--mode` 解決・CLI 分割・状態機械・`/use`・グループ対話＆アクター描画（`[D-1601]` 〜 `[D-1606]`）
  2. [42_spec_bot_board_kanban_commands.md](./42_spec_bot_board_kanban_commands.md) — `/kanban`・`/board`（D-2/D-3）・`/personas`・`/history`・`/workspace`・全 9 種非同期通知描画（`[D-1607]` 〜 `[D-1611]`）
  3. [42_spec_cli_foundation_and_docs.md](./42_spec_cli_foundation_and_docs.md) — 未知 `/` fail-closed・汎用 `/rpc`・既存不具合修正 4 点・バッチ補助・現行文書＆Pure-Wire／AOT 維持（`[D-1612]` 〜 `[D-1616]`）

---

## 1. アーキテクチャ全体像と主要採用判断

7 パッケージ依存 DAG と Pure-Wire 境界（[docs/architect.md](../architect.md)）を維持したまま、`REQ-01`〜`REQ-08`（`OMK-01`〜`OMK-05`, `A-01`〜`A-05`）を以下の構造で実現する。

```mermaid
flowchart LR
  subgraph WIRE["packages/agent_wire (dart:io + path only)"]
    WMR["WorkspaceModeResolver [D-1601]"]
    SDL["SharedDaemonLauncher [D-1601]"]
    PEER["JsonRpcPeer (NDJSON + timeout)"]
  end

  subgraph WB["packages/agent_workbench"]
    KCR["KanbanCliRunner [D-1602]"]
  end

  subgraph CLI["packages/agent_acp/lib/src/cli/ (E3-5 Split)"]
    ACR["AcpCliRunner [D-1602][D-1614]"]
    STATE["CliSessionState [D-1603][D-1604]"]
    SLASH["CliSlashCommandHandler [D-1606][D-1612][D-1613]"]
    BOTCMD["CliBotPersonaWorkspaceCommands [D-1604][D-1609][D-1610]"]
    KBCMD["CliKanbanAndBoardCommands [D-1607][D-1608]"]
    RND["CliSessionRenderer [D-1605][D-1611]"]
    ACR --> STATE & SLASH & RND
    SLASH --> BOTCMD & KBCMD
  end

  subgraph SRV["packages/agent_acp/lib/src/ (agent_os_daemon)"]
    ACP["AcpServer + SessionRpcHandlers [D-1613]"]
  end

  KCR --> WMR & SDL
  ACR --> WMR & SDL & PEER
  PEER <-->|"stdio NDJSON"| ACP
```

1. **Bot Home 自動検出の `agent_wire` 共通化（`[D-1601]`）**: `dart:io` + `package:path` のみ（`stdout`/`HttpClient` 不使用）の `WorkspaceModeResolver` を `agent_wire` に配置し、`KanbanCliRunner` と `AcpCliRunner`（通常起動・`context inspect`）で共用する（重複実装による判定乖離と `agent_drivers` 配置による `E3-4` 違反を同時回避）。
2. **`group` 既定時の基準 `'default'` セッション保持（`[D-1603]`, `[D-1604]`）**: `--persona` 未指定の Bot モード起動時も代表 `'default'` セッション（既定 `'chat:direct:default'`）を保持し、通常入力は `group_chat_send` へ送りつつ既存 `--bot-home` バッチ（`/context`, `/reload`, `/skills`, `/growth` 等）互換と `/use default` 即時再利用を両立する（`sessionId = null` 案は既存テスト破壊のため不採用）。
3. **共有ボード本文非露出（D-3）と timeout 非再試行（D-2）（`[D-1608]`, `[D-1611]`）**: Web UI 互換のためサーバー応答・通知スキーマは変更せず、CLI 側の `/board append`・`/board active`・エラー・`shared_board_event` 描画で `contentMarkdown` を一切参照・出力しない。`TimeoutException` 発生時は自動再送せず結果不明エラー（`failed: true`）とする。
4. **`--resume-session` のコールドデーモン復元（`[D-1613]`）**: 新規子デーモンで `session/new` 未実行時もディスクから対象セッションを 1 回でロードできるよう、`AcpServer.requireOrReloadSession` に `agentHomeDir`/`cwd` からの `hintStateRootDir` 解決を追加し、`SessionRpcHandlers.onStatus` に `configOptions` を含める。

---

## 2. 横断優先順位・副作用境界・キャッシュ失効規則（単一正本）

1. **競合時の優先順位**:
   - **CLI モード（`[D-1601]`）**: 明示 `--mode single|bot`（矛盾時は自動フォールバックせず exit `64`） ＞ 明示 `--bot-home` ＞ `--mode auto` カレントディレクトリ Bot Home 自動検出 ＞ `--cwd` Bot Home 自動検出 ＞ Single モード（`mode_a`）。
   - **Bot 初期対話ターゲット（`[D-1603]`）**: `--resume-session` 復元ペルソナ（1:1） ＞ 明示 `--persona`（`direct:<id>`） ＞ 既定 `group`（`chat:group`）。
   - **起動時モデル（`[D-1602]`）**: Bot モード起動時は `--model` を子デーモン引数としてのみ渡し、起動時の自動 `session/set_config_option` は行わない（`preferredModel > fallbackModel > --model > --default-model` を保護）。明示 `/model <id|default>` 実行時のみ `sessionSelectedModel` を変更する。
2. **副作用許容境界（Fail-Closed）**:
   - **デーモン起動前（exit `64`）**: `--mode` 不正・矛盾、非存在／非 `.jj` の `--cwd`・`--bot-home`、非存在／不正 UTF-8 の `--batch-file`、範囲外の `--max-steps`・`--kanban-max-steps`（`1..1000`）・`--max-syscalls`・`--max-context-tokens`、不正モデル／推論強度／承認ポリシー／MCP 指定は子デーモン起動前に `stderr` 出力＋exit `64` で停止する。
   - **LLM／変更 RPC 送信前**: `/` 先頭行はすべて `CliSlashCommandHandler` で処理し、未知コマンド・モード外コマンド・引数不正時は **LLM 送信および変更 RPC を 0 回** に抑止して `failed: true` を返す。
   - **送信後 timeout**: `/board append`・`/rpc` の `TimeoutException` 時はサーバー適用済みの可能性があるため自動再試行を禁止する。
3. **セッションキャッシュ失効規則（`[D-1603]`, `[D-1604]`, `[D-1610]`, `[D-1611]`）**:
   - **`/use` 失敗時**: `persona_inspect` または `session/new` 失敗時は現在のターゲット・`sessionId`・キャッシュを一切変更しない。
   - **`/workspace switch` 成功時**: デーモン側の待機チャット退避に合わせ、非アクティブ `directSessionsByLowerPersona` を即時破棄する。Bot Home 変更または Single ⇔ Bot 遷移時は全キャッシュを破棄して新モード初期状態＋`_fm_agent_os/status` 最新値へ同期する（失敗時は変更ゼロ）。
   - **`persona_deleted` 通知時**: 該当 `personaId` をキャッシュから即時削除し、選択中であれば `group` へフォールバックする。

---

## 3. パッケージ別変更影響マップ（新規外部 Pub 依存 `0` 件）

`agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime` の製品コードおよび `packages/agent_acp/lib/agent_acp.dart` の公開 export は変更しない。

| パッケージ / パス | 区分 | 変更責務と境界（`REQ-08`, `[D-1616]`） |
| :--- | :---: | :--- |
| `packages/agent_wire/lib/{agent_wire.dart,src/workspace_mode_resolver.dart,src/shared_daemon_launcher.dart}` | 新設・拡張 | `WorkspaceModeResolver` 新設・export、`SharedDaemonLauncher.resolve` に `kanbanMaxSteps` 追加（`E3-1`/`E3-3`/`E3-4` 純度厳守、`[D-1601]`）。 |
| `packages/agent_workbench/lib/src/kanban_cli_runner.dart` | 整理 | `isBotHomeDirectory` / `resolveWorkspacePaths` / `resolveDaemonLaunch` を `agent_wire` へ委譲（既存シグネチャ維持、`[D-1602]`）。 |
| `packages/agent_acp/lib/src/{acp_server.dart,server/session_rpc_handlers.dart}` | 最小補強 | `requireOrReloadSession` の `hintStateRootDir` 解決追加、`onStatus` に `configOptions` 追加（`[D-1613]`）。 |
| `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart` | 新設 | `CliTargetKind`, `CliPersonaSessionEntry`, `CliSessionState`, `CliLineAction`, `cliAsStringMap`（`[D-1603]`）。 |
| `packages/agent_acp/lib/src/cli/cli_session_renderer.dart` | 拡張 | モード対応バナー、アクター付き `session/update` ＆重複排除、全 9 種通知描画（D-3 本文非露出）（`[D-1605]`, `[D-1606]`, `[D-1611]`）。 |
| `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart` | 新設 | `/use`, `/personas`, `/history`, `/workspace` 実装（`[D-1604]`, `[D-1609]`, `[D-1610]`）。 |
| `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart` | 新設 | `/kanban`（9 サブコマンド）および `/board`（4 サブコマンド、D-2/D-3 強制）実装（`[D-1607]`, `[D-1608]`）。 |
| `packages/agent_acp/lib/src/cli/cli_slash_commands.dart` | 拡張 | モード別 `/help`、モード外拒否、委譲配線、`/rpc`、修正版 `/diff`・`/reflect`・`/answer`、未知 `/` fail-closed（`[D-1606]`, `[D-1612]`, `[D-1613]`）。 |
| `packages/agent_acp/lib/src/cli/acp_cli_runner.dart` | 拡張 | 新 CLI フラグ、起動モード解決、`--resume-session` 同期、`group`/`1:1` 送信＆キャンセル、`--batch-file`/`--fail-fast`/`--quiet`（`[D-1602]`, `[D-1605]`, `[D-1613]`, `[D-1614]`）。 |
| `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/{shared_board_cli_ops.md,index.md}` | 文書更新 | 運用前提 3 点日英同義記載、CLI 正本リファレンス、共有ボード運用境界チートシート（「未再現＝安全」断定 `0` 件）（`[D-1615]`）。 |

---

## 4. 設計 ID 一覧（`D-1601` 〜 `D-1616`）と `REQ-01` 〜 `REQ-08` 対応表

### 4.1 設計 ID マップ（各 ID の行頭定義正本はリンク先 `42_spec_*.md`）

| 設計 ID | 設計項目要約 | 対応 REQ | 定義正本 |
| :---: | :--- | :---: | :--- |
| `[D-1601]` | `agent_wire` `WorkspaceModeResolver`（Bot Home 自動検出・`--mode` 真理値表）＆ `SharedDaemonLauncher` 拡張 | `REQ-01`, `REQ-06`, `REQ-08` | [42_mode](./42_spec_mode_and_session_routing.md) §1 |
| `[D-1602]` | `AcpCliRunner`（通常起動・`context inspect`）＆ `KanbanCliRunner` 共通モード解決・exit `64` Fail-Closed | `REQ-01`, `REQ-08` | [42_mode](./42_spec_mode_and_session_routing.md) §2 |
| `[D-1603]` | CLI モジュール分割（`E3-5` 準拠）と `CliSessionState` マルチセッション・基準 `default` 保持状態機械 | `REQ-01`, `REQ-02`, `REQ-08` | [42_mode](./42_spec_mode_and_session_routing.md) §3 |
| `[D-1604]` | `/use` 動的ターゲット切替・遅延 `session/new`（`chat:direct:<id>`）・失敗時ロールバック不変性 | `REQ-02` | [42_mode](./42_spec_mode_and_session_routing.md) §4 |
| `[D-1605]` | グループチャット実行（`group_chat_send`）・協調停止（`group_chat_cancel`）・アクター識別＆重複排除描画 | `REQ-02`, `REQ-05` | [42_mode](./42_spec_mode_and_session_routing.md) §5 |
| `[D-1606]` | モード別起動バナー・REPL プロンプト・`/help` 分離・Single モードでの Bot 専用コマンド拒否 | `REQ-01`, `REQ-08` | [42_mode](./42_spec_mode_and_session_routing.md) §6 |
| `[D-1607]` | `/kanban` 全 9 サブコマンド仕様（Mode B/C 両対応・`discussionLog` 全文表示・職務分掌エラー連携） | `REQ-03` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §1 |
| `[D-1608]` | `/board` 全 4 サブコマンド仕様（UTF-8 厳格 `--file`・`mode=append`/`setActive=false`・`created`・本文非露出・timeout 非再試行） | `REQ-04` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §2 |
| `[D-1609]` | `/personas [list \| inspect]`（HTTP 0 回）および `/history`（3 文脈対応・境界検証）仕様 | `REQ-05` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §3 |
| `[D-1610]` | `/workspace [status \| browse \| switch]` 動的切替・キャッシュ失効・モード連動遷移・失敗時副作用ゼロ | `REQ-01`, `REQ-05` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §4 |
| `[D-1611]` | 全 9 種非同期通知ルーティング・`--quiet` 連動描画・`shared_board_event` 本文非露出・`persona_deleted` 失効 | `REQ-03`, `REQ-04`, `REQ-05` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §5 |
| `[D-1612]` | 未知 `/` コマンド Fail-Closed 拒否（LLM 送信 0 回）と汎用 `/rpc`（メソッド補完・生 JSON／`--file`・timeout 非再試行） | `REQ-06` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §1 |
| `[D-1613]` | 既存不具合修正 4 点（`/diff` ハイブリッド解決、`/reflect` 整合、`--resume-session` 復元同期、`/answer` mid-turn 共通化） | `REQ-06` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §2 |
| `[D-1614]` | バッチ・パイプ補助オプション（`--quiet`, `--fail-fast`, `--batch-file`, `--kanban-max-steps`）と終了コード契約 | `REQ-06` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §3 |
| `[D-1615]` | 現行 4 文書＋索引（`README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/*`）整備と過剰断定禁止 | `REQ-07` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §4 |
| `[D-1616]` | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・`stdout` 純度・秘密マスク・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` 維持 | `REQ-08` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §5 |

### 4.2 `REQ-01` 〜 `REQ-08` 逆引きトレーサビリティ表（`90_status.md` 転記用）

| REQ ID | 対象設計 ID | 確認手順の定義箇所 |
| :---: | :--- | :--- |
| `REQ-01` | `D-1601`, `D-1602`, `D-1603`, `D-1606`, `D-1610` | [42_mode](./42_spec_mode_and_session_routing.md) §7 / [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §6 |
| `REQ-02` | `D-1603`, `D-1604`, `D-1605` | [42_mode](./42_spec_mode_and_session_routing.md) §7 |
| `REQ-03` | `D-1607`, `D-1611` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §6 |
| `REQ-04` | `D-1608`, `D-1611` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §6 |
| `REQ-05` | `D-1605`, `D-1609`, `D-1610`, `D-1611` | [42_mode](./42_spec_mode_and_session_routing.md) §7 / [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §6 |
| `REQ-06` | `D-1601`, `D-1612`, `D-1613`, `D-1614` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §6 |
| `REQ-07` | `D-1615` | [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §6 |
| `REQ-08` | `D-1601`, `D-1602`, `D-1603`, `D-1606`, `D-1616` | [42_mode](./42_spec_mode_and_session_routing.md) §7 / [42_cli_docs](./42_spec_cli_foundation_and_docs.md) §6 |
