# アーキテクチャ設計仕様（40_specification.md）

> 基準ソース版: `commitId=225cc101566f`（`changeId=qwzoqxrstlto`、`packages/**` 変更 0 件）
> 対象プラン: `docs/plan_20270101_ring1_tool_assist_approval_verification/`（区分: `Full`）
> 要求正本: [30_requirement.md](./30_requirement.md)

本書は新規 Ring 1 サービス 3 本（`agent_tool_assist`, `agent_auto_approval`, `agent_verification`）の導入に伴う全体構成、17 パッケージ DAG、共通境界、設計 ID マップ、および全変更箇所の棚卸しを定義する。各サービスの詳細設計と確認手順は分割文書（`42_spec_*.md`）へ委譲する。

## 1. 分割設計文書マップと設計 ID 一覧

| 設計 ID | 対象 REQ | 概要 | 正本詳細文書 |
| :--- | :--- | :--- | :--- |
| `[D-4001]` | `REQ-01` | 17 パッケージ DAG・Ring 0 差分 0 行・コア 43 syscall・`E3-4`/`E3-6` 境界 | 本書 §2 |
| `[D-4002]` | `REQ-02` | 10 サービス起動プロファイル同期（`ServiceProfileResolver` / `KanbanCliRunner` / `context inspect` / `AcpServer`） | 本書 §3 |
| `[D-4003]` | `REQ-15` | 17 パッケージ構成同期・Web 埋め込み整合・AOT 3 `.exe` ビルドと自律検証手順 | 本書 §6〜§7 |
| `[D-4101]` | `REQ-03` | `ToolAssistSystemService` 契約・`hidden`（0 tok）・セッション状態共有・非偽装／非バイパス | [42_spec_tool_assist.md](./42_spec_tool_assist.md) |
| `[D-4102]` | `REQ-04` | 柱 1: `sys_edit_block` ファジー近傍アンカー提示（VFS 読取境界＋`SecretRedactor`） | [42_spec_tool_assist.md](./42_spec_tool_assist.md) |
| `[D-4103]` | `REQ-05` | 柱 2: Stage 1 `EINVAL`・未知サービス／コマンド訂正案 | [42_spec_tool_assist.md](./42_spec_tool_assist.md) |
| `[D-4104]` | `REQ-06` | 柱 3: 2 段階 Doom-Loop Breaker（`LlmHookAppendTailNote` → `HookBlock`・リセット条件） | [42_spec_tool_assist.md](./42_spec_tool_assist.md) |
| `[D-4201]` | `REQ-07` | `AutoApprovalSystemService` 契約・`ApprovalInterceptor` 登録・Ring 0 実行時 state 0 | [42_spec_auto_approval.md](./42_spec_auto_approval.md) |
| `[D-4202]` | `REQ-07` | `.agent_os/models.json` 静的設定拡張（既存 `"decision"`＋`"autoApproval"`・Bot モデル非流用） | [42_spec_auto_approval.md](./42_spec_auto_approval.md) |
| `[D-4203]` | `REQ-08` | Decision 判定可能範囲評価・完全 Fail-Closed 人間承認フォールバック・`allow_once` 固定 | [42_spec_auto_approval.md](./42_spec_auto_approval.md) |
| `[D-4204]` | `REQ-09` | CLI / Daemon `--permission-policy decision`・`/permission decision`・Plane 2 RPC 契約 | [42_spec_auto_approval.md](./42_spec_auto_approval.md) |
| `[D-4205]` | `REQ-10` | Web UI 統合設定ダイアログ「実行・承認」3 択承認スイッチ・`/api/permissions/policy`・10 ファイル維持 | [42_spec_auto_approval.md](./42_spec_auto_approval.md) |
| `[D-4301]` | `REQ-11` | `VerificationSystemService` 契約・`suites.json` スキーマ・VFS 保護・未配置スキップ・注入禁止 | [42_spec_verification.md](./42_spec_verification.md) |
| `[D-4302]` | `REQ-11` | 無菌室 `ws-verify-*` 作成・`Win32JobExecDriver` 隔離実行・確実回収・残骸掃除 | [42_spec_verification.md](./42_spec_verification.md) |
| `[D-4303]` | `REQ-12` | モード A: `TxHook.onTxSquash` 同期 Pre-Squash ゲート（`fast` 失敗時 `HookBlock`） | [42_spec_verification.md](./42_spec_verification.md) |
| `[D-4304]` | `REQ-13` | モード B: カンバン `review` 遷移連動非同期検証（`kanban.card_transitioned` → `BackgroundJobPort`） | [42_spec_verification.md](./42_spec_verification.md) |
| `[D-4305]` | `REQ-14` | モード C: `discoverable` コマンド `verification_run` / `verification_status`・RPC・状態照会 | [42_spec_verification.md](./42_spec_verification.md) |

---

## 2. 17 パッケージ DAG と不変境界

D-4001: 17 パッケージ DAG・Ring 0 差分 0 行・コア 43 syscall・E3-4/E3-6 境界

### 2.1 パッケージ構成（14 → 17 パッケージ）

```mermaid
flowchart TD
  W["agent_wire"] --> K["agent_kernel (Ring 0 / 差分 0 行)"]
  K --> D["agent_domain"]
  D --> DR["agent_drivers"]
  DR --> RT["agent_runtime (ServiceHost / Registry / Ports)"]

  RT --> S1["既存 Ring 1 (7): kanban, shared_board, observer, growth, conference, mcp_hub, decision"]
  RT --> S2["新規 Ring 1 (3): agent_tool_assist, agent_auto_approval, agent_verification"]

  S1 --> ACP["agent_acp (AcpServer / CLI / Daemon)"]
  S2 --> ACP
  W --> WB["agent_workbench (Pure-Wire / Web 10 ファイル)"]
```

### 2.2 厳守する不変条件（`REQ-01`）

1. **Ring 0 差分 0 行**: `packages/agent_kernel/` 配下は 1 行も編集しない。既存の Hook V2 契約（`SyscallHook`, `TxHook`, `LlmHook`, `HookAfterEnrichError`, `LlmHookAppendTailNote`, `HookBlock`, `ServiceAttributed*Hook`）および `ApprovalHandler` / `ApprovalGate` のみをそのまま利用する。
2. **コア固定 43 syscall 維持**: `SyscallCatalog.coreEntries`（43 種）および `kAcpSyscallCatalog`（42 記述子）は変更しない。
3. **依存境界（DAG）**:
   - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）は全 10 Ring 1 パッケージに依存しない。
   - 全 10 Ring 1 パッケージ間の相互 `pubspec.yaml` 依存・`package:` import（90 順序対）は **0 件**（`E3-6`）。サービス間連携はすべて `agent_runtime` の疎結合ポート（`RuntimeDecisionEvaluationPort`, `SystemEventBus`, `BackgroundJobPort`, `ServiceHostExtensions`）経由で行う。
   - `agent_workbench` は `agent_wire` のみに依存する Pure-Wire クライアント（`E3-4`）であり、`packages/agent_workbench/web/` は既存 10 ファイル構成・外部 URL ゼロを維持する。
   - `agent_tool_assist`, `agent_auto_approval`, `agent_verification` の各 `lib/` は `stdout` 直接参照 0 件（`E3-3`）とする。

---

## 3. 10 サービス起動プロファイルとオフライン診断

D-4002: 10 サービス起動プロファイル同期

### 3.1 プロファイル定義（`REQ-02`）

| プロファイル | マウント数 | 既定有効サービス ID（昇順） |
| :--- | :---: | :--- |
| `full`（既定） | 10 | `auto_approval`, `conference`, `decision`, `growth`, `kanban`, `mcp_hub`, `observer`, `shared_board`, `tool_assist`, `verification` |
| `coding` | 8 | `auto_approval`, `decision`, `kanban`, `mcp_hub`, `observer`, `shared_board`, `tool_assist`, `verification`（`growth`, `conference` のみ OFF） |
| `core` | 0 | なし（コア 43 syscall のみ） |

- `--enable-service <id>` / `--disable-service <id>` / `--no-kanban` は左から右の後勝ち（last-write-wins）を維持する。
- 未知の `--profile` または 10 ID 以外の `--enable-service` / `--disable-service` は `FormatException` → 終了コード `64` で Fail-Closed 終了する。
- 同期対象:
  - `packages/agent_acp/lib/src/server/service_profile_resolver.dart`（`ServiceProfile`, `kKnownBuiltinServiceIds`, help 文言）
  - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`（`_allowedServiceIds`, help 文言。Pure-Wire 制約により `agent_acp` を import せず定数同期）
  - `packages/agent_acp/lib/src/acp_server.dart`（`enabledServiceIds != null` および既定分岐での 3 サービス生成）
  - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`（オフライン検査用 10 サービス生成）

### 3.2 Segment 0 トークン予算への影響

- `tool_assist`: `commands: []`（`hidden`）→ Segment 0 増分 `0 tok`。
- `auto_approval`: `commands: []`（`hidden`）→ Segment 0 増分 `0 tok`。
- `verification`: `discoverable` 2 コマンド（`verification_run`, `verification_status`）→ 個別ツールスキーマ `0 tok`、`[Available System Services]` に 1 行索引のみ追加。

---

## 4. 共通優先順位・副作用境界・失効規則

1. **Hook 実行順序と優先順位**:
   - `ServiceRegistry.applyContributionsToConfig` は `serviceId` 昇順で寄与を合成するため、Hook 実行順は決定論的である（`tool_assist` → `verification`）。
   - Stage 3 `beforeSyscall` / Stage 3.5 `onTxSquash` は FIFO 短絡評価。1 つでも `HookBlock` を返せば Stage 4 `ApprovalGate`・Stage 5 ドライバを実行しない。
   - Stage 6 `transformAfterSyscall` は FIFO 適用。`HookAfterEnrichError` は失敗結果（`!result.ok`）にのみ適用され、保護フィールド（`ok`, `code`, `reason`, `message`, `recoverable`）を不変に保ち、`SecretRedactor` を無条件適用する。
2. **承認の優先順位（競合時の勝敗規則）**:
   - Stage 3 / Stage 3.5 `HookBlock`（Doom-Loop 遮断・Pre-Squash 検証失敗）は Stage 4 承認より優先し、承認ポップアップを一切出さずに拒否する。
   - Stage 4 到達時の優先順位: ① Ring 0 `ApprovalGate` の既存 PID `allow_always` / 一回限り `ApprovalGrant` → ② Daemon 側 `ApprovalInterceptor`（`agent_auto_approval`: `decision` モード有効かつ対象内かつ高確信安全時のみ `allowOnce`、それ以外は Fail-Closed フォールバック）→ ③ `AcpApprovalHandler` 経由クライアント（CLI `CliPermissionHandler` または Workbench `BridgePermissionBroker` の `allow_once` / `reject_once` / `interactive`）。
   - Ring 0 には実行時承認モード state を一切持たせない。
3. **副作用の許容境界**:
   - `tool_assist`: 読み取り専用（VFS 読取権限内のファイル走査のみ、ファイル変更・外部プロセス起動なし）。
   - `auto_approval`: 判定結果の自動許可は `allowOnce` のみ（`allowAlways` による Ring 0 キャッシュ汚染禁止）。評価失敗・タイムアウト・キャンセル・未設定時は一切の副作用を起こさず人間承認へ回す。
   - `verification`: 対象作業ツリー・main `@` を直接変更せず、隔離 `ws-verify-*` 上の Win32 Job Object 隔離下でのみ `suites.json` 宣言済みコマンドを実行し、終了後 `ws-verify-*` を必ず回収する。
4. **秘密情報保護**:
   - `tool_assist` の抜粋・ヒント、`auto_approval` の判定理由ログ、`verification` の stdout/stderr 要約はすべて `SecretRedactor` を経由する。`.agent_os/models.json` の生 API キー直書き禁止を維持する。

---

## 5. 新規 RPC・イベント・プレフィックス一覧

| サービス | RPC メソッド（`manifest.rpcMethods`） | Plane 3 イベント（`<serviceId>.*`） | 所有プレフィックス |
| :--- | :--- | :--- | :--- |
| `tool_assist` | なし | `tool_assist.hint_enriched`, `tool_assist.doom_loop_warned`, `tool_assist.doom_loop_blocked` | なし |
| `auto_approval` | `_fm_agent_os/auto_approval/status`, `_fm_agent_os/auto_approval/set_mode` | `auto_approval.evaluated`, `auto_approval.mode_changed` | なし |
| `verification` | `_fm_agent_os/verification/status` | `verification.started`, `verification.completed`, `verification.skipped` | `ownedWorkspacePrefixes: {'ws-verify-'}` |

- コア RPC メソッド数および `agent_workbench` の HTTP ルート数（52 ルート: 10 GET + 42 POST）は **増減 0**（`/api/permissions/policy` と `/api/state` を後方互換拡張）。
- `AcpServer` 既定マウント時の総 RPC リクエストメソッド数は `+3`（`auto_approval` 2 件 + `verification` 1 件）となる。

---

## 6. 変更・新規・追従対象ファイル全数棚卸し

D-4003: 17 パッケージ構成同期・Web 埋め込み整合・AOT 3 .exe ビルドと自律検証手順

### 6.1 新規作成パッケージ（3 パッケージ）

| パッケージ | 主な作成ファイル |
| :--- | :--- |
| `packages/agent_tool_assist/` | `pubspec.yaml`, `lib/agent_tool_assist.dart`, `lib/src/tool_assist_system_service.dart`, `lib/src/tool_assist_session_state.dart`, `lib/src/edit_block_anchor_suggester.dart`, `lib/src/einval_hint_suggester.dart`, `lib/src/doom_loop_breaker.dart`, `test/*_test.dart` |
| `packages/agent_auto_approval/` | `pubspec.yaml`, `lib/agent_auto_approval.dart`, `lib/src/auto_approval_system_service.dart`, `lib/src/auto_approval_evaluator.dart`, `lib/src/auto_approval_rpc_handlers.dart`, `test/*_test.dart` |
| `packages/agent_verification/` | `pubspec.yaml`, `lib/agent_verification.dart`, `lib/src/verification_system_service.dart`, `lib/src/verification_suites_config.dart`, `lib/src/verification_sandbox_runner.dart`, `lib/src/verification_report_store.dart`, `lib/src/verification_command_specs.dart`, `test/*_test.dart` |

### 6.2 既存ファイル変更箇所（機械検索棚卸し結果）

| カテゴリ | ファイルパス | 変更内容 |
| :--- | :--- | :--- |
| 構成 | `pubspec.yaml`, `mise.toml` | 3 パッケージ追加（`workspace`, `build:daemon`/`build:cli` `sources`, `test`） |
| `agent_wire` | `packages/agent_wire/lib/src/acp_protocol_constants.dart` | 新規 3 RPC 定数追加（`auto_approval/*`, `verification/status`） |
| `agent_drivers` | `packages/agent_drivers/lib/src/llm/models_config.dart` | `AutoApprovalStaticConfig` パース（`"autoApproval"`・生キー拒否） |
| `agent_runtime` | `packages/agent_runtime/lib/src/services/system_service.dart`, `approval_interceptor.dart`（新規） | `ApprovalInterceptor` と `ServiceHostExtensions.registerApprovalInterceptor` 追加 |
| `agent_acp` | `pubspec.yaml`, `acp_server.dart`, `acp_bootstrap_wiring.dart`, `service_profile_resolver.dart`, `context_inspect_subcommand.dart`, `cli_permission_and_stdin.dart`, `cli_session_control_commands.dart`, `acp_cli_runner.dart`, `bin/agent_os_daemon.dart` | 3 サービス依存・マウント・10 サービスプロファイル・`ApprovalInterceptor` 接続・`--permission-policy decision` / `/permission decision` 同期 |
| `agent_workbench` | `kanban_cli_runner.dart`, `bridge_transport_state.dart`, `bridge_permission_broker.dart`, `bridge_snapshot_builder.dart`, `kanban_acp_bridge.dart`, `web/{index.html,styles.css,js/01_state_and_api.js,js/03_pane_left_and_header.js,js/08_ws_and_init.js}`, `kanban_ui_assets.dart` | 10 サービス ID 同期、`decision` ポリシー・可否キャッシュ、3 択承認 UI、`mise run web:embed` 再生成 |
| テスト追従 | `packages/agent_acp/test/{stage3_architecture_and_purity_test.dart,service_profile_resolver_test.dart,acp_rpc_router_and_syscall_catalog_test.dart,four_config_matrix_test.dart,acp_cli_profile_forwarding_test.dart,context_inspect_tokens_test.dart}`, `packages/agent_workbench/test/{kanban_cli_runner_profile_test.dart,kanban_improvement_ui_test.dart}` | 17 パッケージ・10 サービス・+3 RPC・3 択 UI 要素への期待値追従（既存 `autoApprove` 互換維持） |

---

## 7. 全体確認手順（`REQ-01`, `REQ-02`, `REQ-15`）

1. **Ring 0 差分 0 行（`REQ-01`, E3）**: `jj diff -r 225cc101566f::@ -- packages/agent_kernel` が空出力。
2. **解析・Web 整合・全テスト（`REQ-01`, `REQ-02`, `REQ-15`, E1）**: `mise run web:embed && mise run check` が全 17 パッケージ警告・エラー 0 で合格。
3. **AOT 3 `.exe` 自律検証（`REQ-02`, `REQ-15`, E2）**: `mise run build` 後、`acp_cli_client.exe context inspect --profile full|coding|core --json` で 10/8/0 サービス構成とトークン内訳、未知フラグ終了コード `64` を確認。
