# 40_specification.md — Reasoning Effort（推論強度）全体仕様書

関連文書:
- 要求・受入条件正本: [30_requirement.md](./30_requirement.md)
- 詳細仕様（Kernel / Drivers — `[D-1001]`〜`[D-1006]`）: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)
- 詳細仕様（Runtime / ACP / CLI / Kanban — `[D-1007]`〜`[D-1012]`）: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)
- 技術リファレンス（一次資料 `PT-02b`）: [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)
- 進捗正本: [90_status.md](./90_status.md)

---

## 1. 全体アーキテクチャと 4 パッケージ責務境界

本仕様は、FM Agent OS 全 4 パッケージへプロバイダ非依存の推論強度制御 `ReasoningEffort` を一貫導入するための全体契約を定める。詳細型・テーブル・API シグネチャは [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) および [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md) へ分割し、横断的な優先順位・副作用境界・状態失効規則は本書 §3 を単一正本とする。

### 1.1 パッケージ別責務と依存方向

```text
packages/agent_acp       (ACP / Daemon / CLI / Kanban UI)
        │  ACP JSON-RPC / CLI args / configOptions / _meta
        ▼
packages/agent_runtime   (Resolver / LeadAgent / SubAgent / Board / Inspect)
        │  sys_llm_chat(reasoningEffort) / sys_spawn(reasoningEffort)
        ▼
packages/agent_drivers   (LlmRouter / 7 Providers / Nearest-Shift / Ollama /api/show / Codecs)
        │  LlmChatRequest / ReasoningEffort / Audit / Hook
        ▼
packages/agent_kernel    (Pure Dart Contracts — 外部依存・stdout 0)
```

- **`packages/agent_kernel`**（`[D-1001]`〜`[D-1003]`）: 純粋 Dart 契約層。`ReasoningEffort` enum・文字列正規化・決定的最近傍シフト純粋関数、および `LlmChatRequest` 等のデータ契約・Hook・監査レコードのみを保持する。
- **`packages/agent_drivers`**（`[D-1004]`〜`[D-1006]`）: `sys_llm_chat` 引数検証（`LlmRouter`）、全 7 プロバイダドライバのモデル別サポート集合・最近傍シフト・wire JSON 射影・Ollama `/api/show` `thinking.values` キャッシュ解決、および永続化・読込コーデック（`SessionModelState`, `PersonaContextLoader`, `BoardCardMarkdownCodec`）を担う。
- **`packages/agent_runtime`**（`[D-1007]`〜`[D-1009]`）: 優先順位付き `ReasoningEffortResolver`、`LeadAgent`/子ワーカー（Isolate・GreenTask）/Supervisor 再試行/StackedTask/BoardCard/Retrospective 伝搬、およびゼロ HTTP `ContextInspectionService` を担う。
- **`packages/agent_acp`**（`[D-1010]`〜`[D-1012]`）: ACP v1 `configOptions`（`thought_level`）・`session/prompt` `_meta`・`_fm_agent_os/*`、`agent_os_daemon` / `acp_cli_client` / `acp_kanban_app` の CLI・Bridge・Server・Web UI を担う。

### 1.2 アーキテクチャ純粋性（`E3-1`〜`E3-5`）維持条件

- `E3-1`: `packages/agent_kernel` へ外部パッケージ依存および `dart:io` / `stdout` 参照を追加しない。
- `E3-2`: 子 Isolate 側（`IsolateChildWorkerBackend` / `SubAgentWorker`）へ `JjDriver` を複製せず、プリミティブ `rawInit` マップ経由で `reasoningEffort` 文字列のみを伝搬する。
- `E3-3`: `agent_os_daemon`・ランタイム経路で `JsonRpcPeer` / `WireJsonRpcPeer` 外の `stdout` 出力を一切追加しない（CLI 引数エラーは `stderr` 出力・終了コード `64`）。
- `E3-4`: `acp_kanban_app`（`bin/acp_kanban_app.dart` および `lib/src/kanban/*` の推移 import グラフ）からエンジン層（`agent_kernel` / `agent_drivers` / `agent_runtime` および `package:agent_acp/agent_acp.dart`）を直接 import しない。Kanban UI は外部 CDN URL 0・`loopbackIPv4`（`127.0.0.1`）固定・既存 CSRF 保護を維持する。
- `E3-5`: 本番 3 バイナリ CLI へ SSRF 緩和フラグやクラッシュ注入等の非本番バックドアを追加しない。

---

## 2. 安定設計 ID マップ（D-1001〜D-1012）

本節で定義する ID（`D-1001`〜`D-1012`）は実装・レビュー・受入表の追跡キーであり、改訂で振り直さない。

D-1001: 4 パッケージ責務境界・`E3-1`〜`E3-5` 純粋性維持・共通エラー規約（[REQ-01], [REQ-07]）
- 契約: §1.1–1.2 の依存方向と純粋性を維持し、不正 `reasoningEffort` 値の拒否規約を層ごとに統一する（CLI 起動引数: `stderr` + 終了コード `64` / ペルソナ定義: Fail-Closed 例外 / Syscall: `SyscallErrorCode.einval` / ACP JSON-RPC: `InvalidParams` `-32602` / Kanban HTTP API: `400 Bad Request`）。詳細: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)。

D-1002: `ReasoningEffort` 共通順序型（`off < minimal < low < medium < high < xhigh < max`・未指定 `null`/`default`・決定的最近傍シフト＆同距離低側タイブレーク）（[REQ-01], [REQ-02]）
- 契約: 順序値 `off(0) < minimal(1) < low(2) < medium(3) < high(4) < xhigh(5) < max(6)` を `packages/agent_kernel` に定義。パースはトリム＋小文字化、`null` / `""` / `"default"` は未指定 `null`（クリア意図と区別可能な `parseOptional` / `parseStrict` を提供）、未知文字列は拒否。任意の部分集合への最近傍シフト `shiftToNearest(supported)` は `|a.rank - b.rank|` 最小を選択し、同距離時は **低側（`rank` 小）** へ決定的にタイブレークする（`B-02`）。詳細: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)。

D-1003: `agent_kernel` データモデル・Hook・監査ログ拡張（`LlmChatRequest`, `PersonaManifest`, `SpawnSpec`, `ChildRunningSnapshot`, `StackedTaskNode`, `BoardCard`, `LlmHookContext`, `LlmIoAuditRecord`）（[REQ-01]）
- 契約: 上記 8 契約型へ任意の `ReasoningEffort?`（または監査用 `requestedReasoningEffort` / `effectiveReasoningEffort` / `reasoningEffortShifted`）を追加。未指定 `null` 時は JSON 出力キー省略または後方互換デシリアライズを保証し、既存テストの JSON 表現を壊さない（`B-01`）。詳細: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)。

D-1004: `sys_llm_chat` 引数検証・受け渡しと `LlmRouter` 境界（[REQ-02]）
- 契約: `buildLlmChatSyscallDefinition`（`llm_router.dart`）で任意引数 `reasoningEffort` を受理し、不正型・未知文字列は `SyscallErrorCode.einval` で拒否、未指定・`"default"` は `null` として `LlmChatRequest`・`LlmHookContext` へ渡し、ドライバ解決結果（要求値・実効送信値・シフト有無）を `LlmIoAuditRecord` へ記録する。詳細: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)。

D-1005: 全 7 プロバイダドライバのペイロードマッピング・モデル別サポート集合・最近傍シフト＆Ollama `/api/show` `thinking.values` 解決（`B-01`〜`B-04`）（[REQ-02]）
- 契約: `request.reasoningEffort == null` 時は全 7 ドライバで reasoning/thinking キーを一切出力しない（`B-01`）。指定時はモデル別サポート集合へ `[D-1002]` でシフトし、`OpenAiDriver`（Responses `reasoning.effort`、非 reasoning 省略）、`OpenRouterDriver`（既知サブファミリ `openai/*` は OpenAI モデル表＋非 reasoning 省略、`google/gemini-*` Gemini 3+ は Gemini 3+ サブファミリ表で `shiftToNearest` し 400 回避、その他全モデルは全 7 段階 `reasoning: {effort}` / `off`→`effort: "none"`；`thinkingBudget` 非生成 `B-03`）、`GeminiDriver`（Gemini 3+ のみ `generationConfig.thinkingConfig.thinkingLevel`、2.5 系 `thinkingBudget` 非生成 `B-03`）、`OllamaDriver`（`off`→`think: false` `B-04`、`/api/show` `thinking.values`＋オフライン家族表による bool/string 安全射影）、`NousPortalDriver` / `LocalOpenAiCompatDriver` / `OpenAiCompatDriver`（OpenAI 互換 `reasoning_effort`）へ射影する。詳細: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)。

D-1006: 永続化・読込コーデック後方互換拡張（`SessionModelState`, `PersonaContextLoader`, `BoardCardMarkdownCodec`）（[REQ-03], [REQ-04]）
- 契約: `SessionModelState` に `sessionSelectedReasoningEffort`、`PersonaContextLoader` に `preferredReasoningEffort` / `preferred_reasoning_effort`（`profile.yaml` > `AGENTS.md` > `SOUL.md` First-Win、不正値 Fail-Closed）、`BoardCardMarkdownCodec` に `assignedReasoningEffort`（YAML Frontmatter）を追加。旧形式ファイルでキー欠落時はエラーなく `null` 復元する。詳細: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)。

D-1007: 優先順位付き `ReasoningEffortResolver` とランタイム本体統合（`LeadAgent`, `ProcessRunner`, `KernelBootstrap`, `ActorSessionManager`, `ContextInspectionService` ゼロ HTTP, `RetrospectiveRunner`）（[REQ-03]）
- 契約: §3.1 の優先順位に従う `ReasoningEffortResolver`（採用レイヤ追跡付き）を導入し、`LeadAgent.runTurn`・`ProcessRunner`・`KernelBootstrap`・`ActorSessionManager`・`RetrospectiveRunner` の全ターン境界で解決値を確定する。`ContextInspectionService` は外部 HTTP を一切行わず、静的ドライバ解決関数を用いて要求値・採用レイヤ・実効モデル向けシフト後送信値を報告する。詳細: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)。

D-1008: サブエージェント継承・`sys_spawn` 上書き・Isolate/GreenTask 伝搬・Supervisor `fallbackModel` 再試行保持（[REQ-04]）
- 契約: `sys_spawn` に任意 `reasoningEffort`（`default` で未指定上書き可、不正値 `EINVAL`）を追加。省略時は親ターンの有効 effort を自動継承し、`ChildWorkerLaunchConfig` -> `rawInit` / GreenTask -> `SubAgentWorker` -> `sys_llm_chat` へ欠落なく伝搬、`ChildRunningSnapshot` で観測可能にする。Supervisor `fallbackModel` 再試行時も子の抽象 effort を保持し送信時シフトを適用する。詳細: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)。

D-1009: `StackedTaskManager`・`BoardCoordinator`・`persona_board_syscalls`（`sys_dispatch_card`）・`AgentPrompts`／ツールスキーマ統合（[REQ-04]）
- 契約: `StackedTaskNode` / `BoardCard` 作成・更新・取得・実行（実装・レビュー・`needs_input` サスペンド／非サスペンド再開）経路に `assignedReasoningEffort` を通し、`BoardCoordinator` がカード単位 `reasoningEffortOverride` として実行ターン（`runSessionPrompt` および `actorManager.resumeSession`）へ渡す。`SyscallToolSchema`（`sys_spawn` / `sys_task_stack` / `sys_dispatch_card`）と `AgentPrompts` へ簡潔な説明を追記し既存 Prefix キャッシュ構造を維持する。詳細: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)。

D-1010: ACP プロトコル（`configOptions` `id: 'reasoning_effort'`, `category: 'thought_level'`、`session/set_config_option`、`_meta["fm_agent_os/reasoningEffortOverride"]`、`_fm_agent_os/*`）と `agent_os_daemon` `--reasoning-effort`（[REQ-05]）
- 契約: `AcpServer.buildConfigOptions()` へ `id: 'reasoning_effort'`, `category: 'thought_level'`（`currentValue` はセッション選択値 `sessionSelectedReasoningEffort?.wireValue ?? 'default'`、`options` 先頭 `"default"` の `name` は下位レイヤに応じた動的ラベル＋7 段階）を追加し、ルート未知キー 0 を維持。非同期 `_onSetConfigOption` で設定・`default` リセット・条件付きスナップショット保存（`isBotMode || isSuspended` のみ）・更新後全 `configOptions` 返却を行い、モデル切替時も effort 抽象値を保持する。`session/prompt` `_meta["fm_agent_os/reasoningEffortOverride"]`（および `boundTask.assignedReasoningEffort` 未指定時補完）、`_fm_agent_os/{status,context_inspect,stack_create,stack_update,board_create,session_resume,persona_list,persona_inspect}`、および `agent_os_daemon --reasoning-effort`（不正値終了コード `64`・`stdout` 0）を統合する。詳細: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)。

D-1011: `acp_cli_client`（`--reasoning-effort`, `/effort` コマンド, `/status`, `/context` `ContextInspectFormatter`）（[REQ-06]）
- 契約: `AcpCliRunner` に `--reasoning-effort`（`resolveDaemonLaunch` 転送・不正値終了コード `64`）と `/effort [value|default]` コマンド（ACP `session/set_config_option` 呼出）を追加し、`/effort`（引数なし）・`/status`（選択値＋実効解決値/採用レイヤ）・`/context`（text/JSON）・`/help` へ reasoning effort 情報を表示する。詳細: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)。

D-1012: `acp_kanban_app`（`KanbanCliRunner`, `KanbanAcpBridge`, `KanbanServer`, `kanban_ui_assets.dart`, `kanban_ui_script.dart`, `wire_reasoning_effort.dart`）（[REQ-06], [REQ-07]）
- 契約: 純粋 Wire バリデータ `wire_reasoning_effort.dart`（標準ライブラリのみ・`stdout` 0・`E3-3`/`E3-4` 準拠）を導入して `KanbanCliRunner` の `--reasoning-effort` 検証・転送に用い、`KanbanAcpBridge` / `KanbanServer` に `configOptions` 同期・セッション effort 変更 API（Bot Mode マルチアクター向け任意 `personaId`/`contextId` 対応含む）・カード作成/実行 effort 伝搬（CSRF・`127.0.0.1` 維持）を実装。Web UI トップバーと `+ New Card` モーダルへ reasoning effort ドロップダウンを追加し、Mode A カード実行ボタンからも `assignedReasoningEffort` を送信する（外部 CDN 0・`E3-4` 準拠）。詳細: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)。

---

## 3. 横断優先順位規則・副作用許容境界・状態失効と復元契約

本節は優先順位・副作用境界・状態失効の **単一正本** であり、詳細仕様書および実装は本節と矛盾してはならない。

### 3.1 優先順位規則（競合時の勝敗）

#### (A) メインセッション／ターン境界（`ReasoningEffortResolver`, `[D-1007]`）
1. **ターン一時上書き（`turnOverride`）**: ACP `session/prompt` `_meta["fm_agent_os/reasoningEffortOverride"]` または BoardCard 実行時 `assignedReasoningEffort`。明示的に `"default"` が渡された場合は「上書きあり・値 `null`」として下位レイヤを打ち消し未指定へ落とす。セッション状態は変更しない。
2. **セッション選択値（`sessionSelected`）**: ACP `session/set_config_option` / CLI `/effort` / Kanban トップバーによる設定。`"default"` 指定時はセッション選択をクリア（`null`）し、下位レイヤ（CLI/ペルソナ）へフォールバックする。
3. **CLI 明示指定（`cliExplicit`）**: プロセス起動時 `--reasoning-effort`。
4. **ペルソナ定義（`personaPreferred`）**: `PersonaManifest.preferredReasoningEffort`（`profile.yaml` > `AGENTS.md` > `SOUL.md` の First-Win）。
5. **デーモン既定フォールバック（`daemonDefault`）**: 予約スロット（現行は未設定 `null`）。
6. **未指定（`none` / `null`）**: `B-01` に従い全プロバイダへ reasoning/thinking キーを一切送信しない。

#### (B) サブエージェント解決（`IsolateWorkerHost`, `[D-1008]`）
1. **`sys_spawn` 明示指定（`spec.reasoningEffort`）**: 指定ありなら採用。`"default"` 明示時は親継承を打ち消し未指定（`null`）とする。
2. **親ターン継承**: `sys_spawn` 省略時は、親 `LeadAgent` の当該ターン解決済み抽象値をそのまま継承する。
3. **未指定（`null`）**: 親も未指定なら `null`。

#### (C) BoardCard・バックグラウンド・ペルソナ相談経路（`[D-1007]`, `[D-1009]`）
- **カード実行（`BoardCoordinator`）**: `card.assignedReasoningEffort != null` なら当該実行ターンの `turnOverride`（最優先）として渡す。`null` なら上記 (A) のセッション・CLI・ペルソナ解決へ委ねる。
- **振り返りジョブ（`RetrospectiveRunner`）**: 対象ペルソナ定義 `preferredReasoningEffort` > 未指定（`null`）で解決し、他セッション選択の影響を受けない。
- **ペルソナ相談（`sys_ask_persona`）**: 呼出元からの明示上書きが無い限り相談先ペルソナ定義 > 未指定（`null`）を適用する。

### 3.2 副作用の許容境界

- **Fail-Closed 検証境界（副作用前）**: CLI 引数（終了コード `64`・`stderr`）、ペルソナ定義読込例外、Syscall（`EINVAL`）、ACP（`-32602`、`_onStackUpdate` のような複数フィールド更新ハンドラにおける全パラメータ一括事前検証を含む）、Kanban HTTP（`400`）は、すべて **状態更新・スナップショット書込・外部 HTTP 送信の前** に判定し、失敗時は副作用 0 を保証する。
- **ターン一時上書きの非永続性**: `_meta`（および `boundTask.assignedReasoningEffort` 補完・`_fm_agent_os/session_resume` override）ならびにカード実行 override は当該ターンの解決オブジェクト内に閉じ、`SessionModelState`・スナップショットファイル・ACP `configOptions.currentValue`（セッション選択値 `sessionSelectedReasoningEffort?.wireValue ?? 'default'`）を一切変更しない。
- **セッション設定更新の永続化境界**: `session/set_config_option`（`Future<Map<String, dynamic>>`）は値検証通過後にメモリ状態更新を行い、`ActorSessionManager.runPrompt` と同一条件の **`session.bootstrap.executionRoots.isBotMode || session.managed.isSuspended`** の場合のみ `actorManager.saveSessionSnapshot(session.managed)` でスナップショット永続化を行い（Mode A のクリーンな対象 `jj` 作業コピー内に `.agent_os/sessions/` を生成して汚さないため；`configId == 'model'` 更新時も同条件で統一）、更新後の全 `configOptions` を返す。
- **診断経路のゼロ副作用・ゼロ HTTP 境界**: `ContextInspectionService`（`/context`, `_fm_agent_os/context_inspect`）は外部 HTTP（Ollama `/api/show` 含む）およびファイル書込を一切行わず、キャッシュ済みメタデータまたは静的モデルファミリ表のみでシフト予測値を算出する。
- **監査ログ境界**: `LlmIoAuditRecord` は既存 `SecretRedactor` 通過後の監査境界にて、要求抽象値・送信直前の実効シフト値・シフト有無を記録する。

### 3.3 状態失効と復元契約

- **再起動時の CLI 値非復活（`[D-1006]`, `[D-1007]`）**: `ActorSessionManager._materializeFromSnapshot` は `sessionSelectedReasoningEffort` のみを復元し、過去プロセスの `cliExplicitReasoningEffort` は復元しない（既存 `cliExplicitModel` 規約と同一）。旧スナップショット・旧カード Markdown でキー欠落時はエラーなく `null` 復元する。
- **モデル／プロバイダ切替時の抽象値保持（`B-02`, `[D-1002]`, `[D-1005]`）**: ACP `configId: 'model'` 切替や Supervisor `fallbackModel` 再試行において、保持中の抽象 `ReasoningEffort` は失効・破棄・書き換えを行わず、送信直前に新モデルへ再シフトする。元のモデルへ戻せば元の意図段階がそのまま回復する。
- **Ollama `/api/show` `thinking.values` キャッシュ失効と未取得時安全フォールバック（`[D-1005]`）**:
  - キャッシュキーは `(baseUrl, model)`、有効期限は **10 分**（プロセス再起動または TTL 超過で失効し次回送信時に再取得）。
  - `/api/show` 失敗・タイムアウト・`thinking` フィールド欠落時はキャッシュ汚染を防ぐため長期保持せず（失敗時は短時間負キャッシュ 30 秒または即時フォールバック）、静的モデルファミリ表（例: `gpt-oss` 文字列対応、`gemma4`/`qwen3.5`/`deepseek3.1` boolean-only）を参照する。未知モデルでは `off`→`think: false`、非 `off`→`think: true` の安全 boolean 射影へフォールバックし、文字列誤送出によるサイレント思考オフを回避する。

---

## 4. 採用理由と主な代案・見送り理由

| 設計判断 | 採用案と根拠（`PT-02b` / 合意事項） | 主な代案と見送り理由 |
| :--- | :--- | :--- |
| **抽象値保持＋送信時最近傍シフト（同距離低側）**（`[D-1002]`） | セッション・子・カードには 7 段階抽象値を保持し、送信時にモデル別集合へ最近傍シフト（同距離時はコスト・レイテンシ暴増を避け低側へ丸め、`B-02` 準拠）。 | (a) 非対応段階で即エラー拒否 → モデル切替時に作業中断となり `B-02` 違反。(b) 同距離高側タイブレーク → 意図せぬ高推論コスト・遅延増を招くため見送り。 |
| **Ollama `/api/show` `thinking.values` 動的解決＋静的ファミリ表**（`[D-1005]`） | 一次資料で boolean-only モデル（`gemma4` 等）へ文字列を送るとエラーなく `default: false` へサイレントオフする挙動を確認。`/api/show` 優先＋オフライン／失敗時の静的ファミリ表で安全射影する（`B-04`）。 | (a) 全モデルへ文字列直送り → 思考がサイレント無効化される重大欠陥のため却下。(b) 常時 boolean 固定 → `gpt-oss` や `qwen3.8` 等の多段階制御を失うため却下。 |
| **Gemini 3+ `thinkingLevel` 限定**（`[D-1005]`） | Gemini 3+ 判定ガードを設け `generationConfig.thinkingConfig.thinkingLevel` のみ送信。2.5 系へは送出せず `thinkingBudget` を非生成（`B-03`）。 | Gemini 2.5 系 `thinkingBudget` 独自トークン数テーブル維持 → 世代固有の保守負債が大きく `B-03` で対象外合意済みのため見送り。 |
| **Nous Portal / `openai-compat` の安全設計**（`[D-1005]`） | 未指定時は一切送出せず現行 100% 維持（`B-01`）。明示指定時のみ OpenAI 互換トップレベル `reasoning_effort`（`off`→`"none"`）を送出。 | サーバー別プローブや専用モデル表の追加 → 互換サーバーの多様性に対し実行予算・保守コスト過大であり、未指定時非送出（`B-01`）で安全性を担保できるため見送り。 |

---

## 5. REQ-01〜REQ-07 受入条件と確認手順・証跡区分マトリクス

達成条件の正本は [30_requirement.md](./30_requirement.md) §1 とする。有償・ネットワーク依存のクラウド 5 プロバイダ実機ライブ疎通は `30_requirement.md` §2 により合格必須ゲート対象外とし、一次資料（`docs/cheatsheet/llm_reasoning_effort.md`）突合＋モック HTTP 自動テストで検証する（実機未確認事項は同 cheatsheet §5 で管理）。

| REQ | 対象設計 ID | 主な確認箇所・具体的確認手順 | 証跡区分 |
| :--- | :--- | :--- | :--- |
| **REQ-01** | `[D-1001]`, `[D-1002]`, `[D-1003]` | `packages/agent_kernel` ユニットテストで `ReasoningEffort` 全 7 段階の順序・パース・`default`/空文字/不正値拒否・最近傍シフト（同距離低側含む）と、8 契約型の JSON 往復・欠落後方互換を検証。`E3-1` 純粋性検査を突合。 | `E1`, `E3` |
| **REQ-02** | `[D-1002]`, `[D-1004]`, `[D-1005]` | `packages/agent_drivers` テストで `sys_llm_chat` 不正値 `EINVAL`・`LlmIoAuditRecord` 記録、全 7 ドライバの `null` 時キー非追加（現行完全一致）、各段階マッピング・モデル別最近傍シフト（OpenRouter 既知サブファミリシフト含む）、Gemini 2.5 非生成、Ollama `off`→`think: false` ＆ `/api/show` キャッシュ・未取得フォールバックをモック HTTP で検証し cheatsheet と突合。 | `E1`, `E3` |
| **REQ-03** | `[D-1006]`, `[D-1007]` | `packages/agent_runtime` テストで 6 段階優先順位・ターン上書き非永続性・`default` クリア、`PersonaContextLoader` First-Win/Fail-Closed、`SessionSnapshotStore`/`ActorSessionManager` 保存・旧互換・再起動時 CLI 非復活・`_cloneConfigWithHooks` 保持、`ContextInspectionService` ゼロ HTTP 診断、`RetrospectiveRunner`/`sys_ask_persona` 反映を検証。 | `E1`, `E3` |
| **REQ-04** | `[D-1006]`, `[D-1008]`, `[D-1009]` | `packages/agent_runtime` テストで `sys_spawn` 親継承・明示上書き・`default`・`EINVAL`、Isolate/GreenTask 双方の `SubAgentWorker` 伝搬と `ChildRunningSnapshot`、Supervisor `fallbackModel` 再試行時保持・シフト、`BoardCardMarkdownCodec` 往復/旧互換・`StackedTaskManager`・`BoardCoordinator`（実装/レビュー/`needs_input` サスペンド再開含む）・`sys_dispatch_card` を検証。 | `E1`, `E3` |
| **REQ-05** | `[D-1010]` | `packages/agent_acp` テストで `session/new`・`session/set_config_option` の `configOptions`（`category: 'thought_level'`・`currentValue` 選択値保持・`"default"` 動的ラベル・Mode A スナップショット非生成・ルート未知キー 0・`-32602`）、モデル切替時保持、`_meta` 単ターン上書き＆`boundTask` 補完、`_fm_agent_os/*`（`stack_update` 副作用 0・`session_resume` 含む）、および `agent_os_daemon --reasoning-effort`（不正値終了コード `64`・`stdout` 0）を検証。 | `E1`, `E3` |
| **REQ-06** | `[D-1011]`, `[D-1012]` | `packages/agent_acp` テストで `AcpCliRunner`（`--reasoning-effort`, `/effort` 選択値＋実効値, `/status`, `/context` text/JSON）、`KanbanCliRunner` 転送（`wire_reasoning_effort.dart`）、`KanbanAcpBridge`/`KanbanServer` API（Bot Mode `personaId`/`contextId`・CSRF 含む）、`kanban_workbench_ui_test` の HTML/JS（Mode A カード実行ボタン含む）/WS 同期を検証。`E3-4` 静的検証を突合。 | `E1`, `E3` |
| **REQ-07** | `[D-1001]`, `[D-1012]` | 全ワークスペース `dart analyze`（0 件）、全 4 パッケージ `dart test`（既存 89 ファイル＋新規全件パス）、`stage3_architecture_and_purity_test` / `multiprocess_stdout_purity_test` パス、および Windows 3 `.exe` の `dart compile exe` 成功と SDK 除外 PATH 下での `--help` 起動・`stdout` 純度を確認。 | `E1`, `E2` |
