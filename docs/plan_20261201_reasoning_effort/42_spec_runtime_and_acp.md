# 42_spec_runtime_and_acp.md — 詳細仕様書（`agent_runtime` / `agent_acp`：`[D-1007]`〜`[D-1012]`）

関連文書:
- 全体仕様・優先順位／副作用／失効正本: [40_specification.md](./40_specification.md)
- 要求・受入条件正本: [30_requirement.md](./30_requirement.md)
- 詳細仕様（Kernel / Drivers — `[D-1001]`〜`[D-1006]`）: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)
- 一次資料リファレンス（`PT-02b`）: [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)

本書は `packages/agent_runtime`（`[D-1007]`〜`[D-1009]`）および `packages/agent_acp`（`[D-1010]`〜`[D-1012]`）の実装可能インターフェース・状態遷移・エラー契約・確認手順を定義する。優先順位・副作用境界・状態失効は [40_specification.md](./40_specification.md) §3 を単一正本とする。

---

## 1. `[D-1007]` 優先順位付き `ReasoningEffortResolver` とランタイム本体統合（`packages/agent_runtime`）

### 1.1 `ReasoningEffortResolver`（`lib/src/process_runner.dart`）
`ModelResolver` と対称な責務で、`[D-1002]` の `ReasoningEffort`（`off < minimal < low < medium < high < xhigh < max`、未指定 `null`）を解決する。

```dart
enum ReasoningEffortResolutionLayer {
  turnOverride('turn_override'),
  sessionSelected('session_selected'),
  cliExplicit('cli_explicit'),
  personaPreferred('persona_preferred'),
  daemonDefault('daemon_default'),
  unspecified('unspecified');

  const ReasoningEffortResolutionLayer(this.wireValue);
  final String wireValue;
}

class ReasoningEffortResolutionDetail {
  const ReasoningEffortResolutionDetail({
    required this.effort,
    required this.layer,
  });
  final ReasoningEffort? effort; // null = 未指定（プロバイダ既定・wire省略）
  final ReasoningEffortResolutionLayer layer;
  String get wireValueOrDefault => effort?.wireValue ?? 'default';
}
```

- **コンストラクタ／プロパティ**:
  - `ReasoningEffortResolver({String? startupReasoningEffort, String? cliExplicitReasoningEffort, String? sessionSelectedReasoningEffort, String? personaPreferredReasoningEffort, String? daemonDefaultReasoningEffort})`
  - ゲッター: `cliExplicitReasoningEffort`（エイリアス `startupReasoningEffort`）、`sessionSelectedReasoningEffort`、`personaPreferredReasoningEffort`、`daemonDefaultReasoningEffort`（すべて `ReasoningEffort?`）。
- **解決規則（[40_specification.md](./40_specification.md) §3.1(A) 準拠）**:
  - `SyscallResult<ReasoningEffortResolutionDetail> resolveDetailed({String? turnOverride, bool hasTurnOverride = false})`:
    1. `hasTurnOverride == true`（または `turnOverride != null`）: 入力を `ReasoningEffort.parseOptional`（`[D-1002]`）で検証。不正文字列は `SyscallError(code: einval, reason: 'INVALID_REASONING_EFFORT')` を返却。`"default"` / `""` / `null` の場合は `(effort: null, layer: turnOverride)` を返して下位レイヤを打ち消す（セッション状態は不変）。有効値なら `(effort: parsed, layer: turnOverride)`。
    2. `_sessionSelected != null` → `(effort: _sessionSelected, layer: sessionSelected)`。
    3. `_cliExplicit != null` → `(effort: _cliExplicit, layer: cliExplicit)`。
    4. `_personaPreferred != null` → `(effort: _personaPreferred, layer: personaPreferred)`。
    5. `_daemonDefault != null` → `(effort: _daemonDefault, layer: daemonDefault)`。
    6. 上記すべて `null` → `(effort: null, layer: unspecified)`。
  - `SyscallResult<ReasoningEffort?> resolveForTurn({String? turnOverride, bool hasTurnOverride = false})`: `resolveDetailed` の `effort` を返却。
  - `String effectiveEffortWireValue({String? turnOverride, bool hasTurnOverride = false})`: 未指定時 `'default'`、設定時 `effort.wireValue`。
  - `String get sessionSelectedWireValue => sessionSelectedReasoningEffort?.wireValue ?? 'default'`: ACP `configOptions.currentValue` 用のセッション選択値表現（未選択時は下位レイヤに実効値があっても `'default'` を返し、UI/CLI での `"default"` 選択直後の表示巻き戻りを防止する）。
  - `String get defaultOptionLabel`: ACP `configOptions` の `{ "value": "default", "name": ... }` 用動的表示名。`cliExplicitReasoningEffort != null` なら `'Default (CLI: ${cliExplicitReasoningEffort!.wireValue})'`、それ以外で `personaPreferredReasoningEffort != null` なら `'Default (Persona: ${personaPreferredReasoningEffort!.wireValue})'`、いずれも `null` なら `'Default (Provider)'` を返す。
- **更新メソッド**:
  - `SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue)`: `ReasoningEffort.parseOptional` で検証。`omitted` / `explicitDefault` は `_sessionSelected = null` へクリア（下位レイヤへフォールバック）。有効 7 段階は `_sessionSelected = parsed`。未知文字列は状態を変更せず `EINVAL: INVALID_REASONING_EFFORT`。
  - `void updatePersonaReasoningEffort(ReasoningEffort? preferredReasoningEffort)`: `/reload` や Bootstrap→Task 遷移時に `_personaPreferred` を再設定。

### 1.2 `LeadAgent`・`ProcessRunner`・`KernelBootstrap`・`ActorSessionManager`
- **`LeadAgent`（`lib/src/process_runner.dart`）**:
  - フィールド: `final ReasoningEffortResolver reasoningEffortResolver;`（未指定時は空の `ReasoningEffortResolver()` を既定生成し既存テスト互換を維持）、`ReasoningEffort? _activeTurnReasoningEffort;`（getter `activeTurnReasoningEffort`）。
  - `runTurn({..., String? reasoningEffortOverride, bool hasReasoningEffortOverride = false})`:
    1. `onBeforeTurnStart` 完了後、`modelResolver.resolveForTurn` と同じターン境界で `reasoningEffortResolver.resolveForTurn(turnOverride: reasoningEffortOverride, hasTurnOverride: hasReasoningEffortOverride)` を **1 回だけ**実行。失敗時は `AgentTurnFailedEvent` を発火し `AgentTurnResult.failure` を返す。
    2. `_activeTurnReasoningEffort = resolvedEffort` を保持し、ターン内全 ReAct ステップで固定する（`finally` で `null` へ戻す）。
    3. `sys_llm_chat` 呼出引数マップへ `if (resolvedEffort != null) 'reasoningEffort': resolvedEffort.wireValue` を付与する（`null` 時はキー省略し `B-01` を厳守）。
    4. `AgentTurnResult` に任意フィールド `final ReasoningEffort? reasoningEffort` を追加し、完了・失敗双方へ記録する。
- **`ProcessRunner` / `GreenTaskProcessRunner`（`lib/src/process_runner.dart`）**:
  - `ReasoningEffortResolver get reasoningEffortResolver;`
  - `submitPrompt({..., String? reasoningEffortOverride, bool hasReasoningEffortOverride = false})`
  - `SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue)`
- **`KernelBootstrapConfig` / `KernelBootstrap`（`lib/src/kernel_bootstrap.dart`）**:
  - `KernelBootstrapConfig` に `final String? startupReasoningEffort` と `copyWith` 対応を追加。
  - `KernelBootstrap.create` で `ReasoningEffortResolver(cliExplicitReasoningEffort: config.startupReasoningEffort, personaPreferredReasoningEffort: personaBundle.manifest?.preferredReasoningEffort?.wireValue)` を生成し、`LeadAgent` と `KernelBootstrap.reasoningEffortResolver` へ配線。
  - `KernelBootstrap.create` 内の `consultConfigCustomizer`（`kernel_bootstrap.dart` `L1492`、`sys_ask_persona` 用）では、[40_specification.md](./40_specification.md) §3.1(C) に従い **`startupReasoningEffort` を意図的に転送しない**（`null` のまま相談先ペルソナの `PersonaManifest.preferredReasoningEffort` を適用する）。
  - `KernelBootstrap.reloadContext()`（`L1730` 付近）で `reasoningEffortResolver.updatePersonaReasoningEffort(personaBundle.manifest?.preferredReasoningEffort)` を呼び出す。
- **`ActorSessionManager`（`lib/src/actor_session_manager.dart`）**:
  - `runPrompt({..., String? reasoningEffortOverride, bool hasReasoningEffortOverride = false})` を追加し `session.bootstrap.leadAgent.runTurn` へ転送。
  - `resumeSession({..., String? modelOverride, String? reasoningEffortOverride, bool hasReasoningEffortOverride = false})` を追加し、内部の `runPrompt(...)` 呼び出し（`L839` 付近）へ `modelOverride`, `reasoningEffortOverride`, `hasReasoningEffortOverride` をそのまま転送する（`needs_input` サスペンド再開時のカード設定値伝搬を保証）。
  - `ActorSessionManager._cloneConfigWithHooks`（`actor_session_manager.dart` `L1268`–`L1348`）の手動コンストラクタ列挙にも **`startupReasoningEffort: c.startupReasoningEffort`** を必ず引き継ぐ（新規 `openOrRestoreSession` および `_materializeFromSnapshot` 双方で `--reasoning-effort` 指定が `null` へ消失しないようにする）。
  - `saveSessionSnapshot`（`L885` 付近）: `SessionModelState`（`[D-1006]`）へ `sessionSelectedReasoningEffort: b.reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue` と参考値 `cliExplicitReasoningEffort: b.reasoningEffortResolver.cliExplicitReasoningEffort?.wireValue` を保存。
  - `_materializeFromSnapshot`（`L1067`–`L1097` 付近）: 既存 `cliExplicitModel` 規約と完全一致させ、**`header.modelState.cliExplicitReasoningEffort` は復元しない**。`header.modelState.sessionSelectedReasoningEffort != null` のみ `bootstrap.reasoningEffortResolver.setSessionReasoningEffort(...)` で復元する（旧スナップショットで `null` 時は無操作）。

### 1.3 `ContextInspectionService`（ゼロ HTTP 厳守）・`RetrospectiveRunner`・`sys_ask_persona`
- **`ContextInspectionService`（`lib/src/context_inspection_service.dart`）**:
  - `ContextInspectionRequest` に `reasoningEffortOverride`, `hasReasoningEffortOverride = false`, `cliExplicitReasoningEffort`, `sessionSelectedReasoningEffort`, `daemonDefaultReasoningEffort` を追加。
  - `inspect()` および `inspectBootstrap(bootstrap, {modelOverride, reasoningEffortOverride, hasReasoningEffortOverride = false})` は **外部 HTTP 呼び出し 0**（Ollama `/api/show` 非呼出）を維持しつつ、`[D-1004]` の `LlmRouter.resolveReasoningEffortStatic`（オフライン `inspect()` 時は `ReasoningEffortMapper.resolveStatic`）へ `(effectiveModel, resolvedEffort)` を渡して `ReasoningEffortWireResolution` を算出し、`reasoningEffortResolution` を構築する。
  - `ContextInspectionReport.toJson()` に `'reasoningEffortResolution'` オブジェクトを追加:
    ```json
    {
      "requestedEffort": "xhigh",
      "selectedLayer": "session_selected",
      "effectiveModel": "openai/gpt-5.4",
      "predictedEffectiveEffort": "xhigh",
      "predictedWireField": "reasoning.effort",
      "predictedWireValue": "xhigh",
      "shifted": false,
      "staticPrediction": true
    }
    ```
    ※未指定（`null`）時は `requestedEffort: null`, `selectedLayer: "unspecified"`, `predictedEffectiveEffort: null`, `predictedWireField: null`, `predictedWireValue: null`, `shifted: false`。Ollama 未知モデル等で `/api/show` 未取得時は静的ファミリ表（または安全 boolean 既定）による予測値を返し `staticPrediction: true` とする。
- **`RetrospectiveRunner`（`lib/src/retrospective_runner.dart`）**:
  - `runJob`（`L434` 付近）で `ReasoningEffortResolver(personaPreferredReasoningEffort: personaBundle.manifest?.preferredReasoningEffort?.wireValue)` を生成して `LeadAgent` へ渡す。他セッションの `sessionSelected` や CLI 指定を引き継がない（§3.1(C)）。
- **`sys_ask_persona`（`lib/src/persona_board_syscalls.dart`）**:
  - `consultBootstrap` 生成時（`L739` 付近）は `startupReasoningEffort` を引き継がず、相談先ペルソナの `PersonaManifest.preferredReasoningEffort` のみを `ReasoningEffortResolver` の優先ソースとして適用する（§3.1(C)）。

---

## 2. `[D-1008]` サブエージェント継承・`sys_spawn` 上書き・Isolate/GreenTask 伝搬・Supervisor 再試行

| 対象箇所 | 設計契約 |
| :--- | :--- |
| `process_syscalls.dart`<br>（`sys_spawn` スキーマ / `_validateSpawnArgs` / `_parseSpawnSpec`） | `SyscallToolSchema` の `properties` へ `'reasoningEffort': {'type': 'string', 'enum': ['default', 'off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'], 'description': ...}` を追加。`_validateSpawnArgs` は値が非 `null` の場合に `ReasoningEffort.parseOptional`（`[D-1002]`）で検証し、不正値は `SyscallError(code: einval, reason: 'INVALID_REASONING_EFFORT')` で拒否。`_parseSpawnSpec` は `parseOptional` 結果から `reasoningEffort`（`value` 時）および `reasoningEffortExplicitDefault`（`explicitDefault` 時 `true`）を `SpawnSpec`（`[D-1003]`）へ設定する。 |
| `IsolateWorkerHost`<br>（`isolate_worker_host.dart`） | コンストラクタに `ReasoningEffort? Function()? parentCurrentReasoningEffortProvider` を追加（`KernelBootstrap` で `() => leadAgent.activeTurnReasoningEffort ?? reasoningEffortResolver.resolveDetailed().value?.effort` を注入）。`spawnChild` で **解決順序（§3.1(B)）** を適用：<br>① `spec.hasExplicitReasoningEffort == true`（`spec.reasoningEffort != null \|\| spec.reasoningEffortExplicitDefault`）→ `spec.reasoningEffort` を採用（`"default"` 指定時は `null` となり親継承を明示的に打ち消す）<br>② 省略時 → `parentCurrentReasoningEffortProvider?.call()` を自動継承。<br>確定した抽象値 `ReasoningEffort?` を `_LogicalSupervisedTask.initialReasoningEffort` および `_ManagedChild.reasoningEffort` へ保持する。 |
| `ChildWorkerLaunchConfig` / Backend / `SubAgentWorker`<br>（`sub_agent_worker.dart`） | `ChildWorkerLaunchConfig` へ `final String? reasoningEffort`（wire 文字列 `'off'..'max'` または `null`）を追加。<br>- `IsolateChildWorkerBackend.spawn`: `if (config.reasoningEffort != null) 'reasoningEffort': config.reasoningEffort` をプリミティブ `rawInit` マップへ格納（`E3-2` 維持：`JjDriver` 非複製・プリミティブのみ）。`childIsolateEntryPoint` が `rawInit['reasoningEffort'] as String?` を読み出し `SubAgentWorker` へ渡す。<br>- `GreenTaskChildWorkerBackend.spawn`: `reasoningEffort: config.reasoningEffort` を直接 `SubAgentWorker` へ渡す。<br>- `SubAgentWorker.run()`: `sys_llm_chat` 呼出 args マップへ `if (reasoningEffort != null) 'reasoningEffort': reasoningEffort` を付与（`null` 時は省略、`B-01` 維持）。 |
| `ChildRunningSnapshot` / `snapshotProcesses` | `_buildRunningTaskSnapshot(task)` で `reasoningEffort: (child?.reasoningEffort ?? task.initialReasoningEffort)?.wireValue` を `ChildRunningSnapshot`（`[D-1003]`）へ設定し、`snapshotProcesses()` 経由で `_fm_agent_os/processes`・CLI `/ps` から観測可能にする。 |
| Supervisor 再試行（`fallbackModel` 切替） | `isolate_worker_host.dart` `L2015` 付近の再試行生成時、モデルが `policy.fallbackModel` へ切り替わっても **`task.initialReasoningEffort`（抽象値）をそのまま次試行 `_ManagedChild` / `ChildWorkerLaunchConfig` へ保持**する。切替先モデルの対応範囲との差は送信時にドライバ側 `[D-1005]` で最近傍シフトする（`B-02`）。 |

---

## 3. `[D-1009]` `StackedTaskManager`・`BoardCoordinator`・`sys_dispatch_card`・`AgentPrompts` 統合

- **`StackedTaskManager`（`lib/src/stacked_task_manager.dart`）**:
  - `createTask({..., String? reasoningEffort})`: `ReasoningEffort.parseOptional`（`[D-1002]`）で検証（`"default"` → `null`、不正値 → `EINVAL: INVALID_REASONING_EFFORT`）し、`StackedTaskNode.assignedReasoningEffort`（`[D-1003]`）へ格納。
  - `focusTask({..., String? reasoningEffort, bool hasReasoningEffort = false})`: 指定時は検証のうえ `node.assignedReasoningEffort` を更新（`"default"` / `""` で `null` クリア）し、`mutated = true` として `notifyTaskMutated` を発火。
  - `sys_task_stack` ハンドラおよび `SyscallToolSchema`: `properties` に任意 `'reasoningEffort'`（`enum: ['default', 'off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']`）を追加。
- **`BoardCoordinator`（`lib/src/board_coordinator.dart`）**:
  - `createCard({..., String? assignedReasoningEffort})`: 検証（不正値 `EINVAL: INVALID_REASONING_EFFORT`、`"default"` / `""` → `null`）のうえ `BoardCard.assignedReasoningEffort`（`[D-1003]`）へ保存し `BoardCardMarkdownCodec`（`[D-1006]`）で永続化。
  - `syncFromTaskNode`: 新規・既存カード同期双方で `card.assignedReasoningEffort = node.assignedReasoningEffort` を反映。
  - 実行経路:
    - `_executeCardImplementation`（`L2076`）、`_executeResumeAfterAnswer` の `!session.isSuspended` 分岐（`L2195`）、および `_executeCardReview`（`L2496`）: `BoardExecutionRunner.runSessionPrompt` へ `reasoningEffortOverride: card.assignedReasoningEffort?.wireValue, hasReasoningEffortOverride: card.assignedReasoningEffort != null` を渡す。
    - `_executeResumeAfterAnswer` の **`session.isSuspended == true` 分岐（`L2159` の `actorManager.resumeSession`）**: `sys_request_input` でサスペンドされたカードの回答再開時にも欠落しないよう、`actorManager.resumeSession(...)` へ `modelOverride: card.assignedModel`, `reasoningEffortOverride: card.assignedReasoningEffort?.wireValue`, `hasReasoningEffortOverride: card.assignedReasoningEffort != null` を渡す。
    - いずれの経路でも `card.assignedReasoningEffort == null` の場合は `hasReasoningEffortOverride: false` となり、セッション・CLI・ペルソナ解決へ自然フォールバックする（§3.1(C)）。
  - `BoardExecutionRunner.runSessionPrompt`: `String? reasoningEffortOverride`, `bool hasReasoningEffortOverride = false` を追加し `actorManager.runPrompt` へ転送。
- **`persona_board_syscalls.dart`（`sys_dispatch_card`）**:
  - `SyscallToolSchema` の `properties` へ `'assignedReasoningEffort'`（`type: 'string'`, `enum: ['default', 'off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']`）を追加。
  - ハンドラ（`L1065` 付近）で非 `null` 入力を検証し、不正値は `EINVAL: INVALID_REASONING_EFFORT` で拒否、有効値（`"default"` は `null`）を `boardCoordinator.createCard(..., assignedReasoningEffort: ...)` へ渡す。
- **`AgentPrompts`（`lib/src/prompts/agent_prompts.dart`）**:
  - Segment 0 既存ツール案内箇条書き内の `sys_spawn`・`sys_task_stack` 説明へ各 1 フレーズのみ簡潔に追記する（`reasoningEffort` で推論強度を上書き可能・省略時は親ターンを継承・`"default"` で未指定クリア）。Segment 0 の静的プレフィックス構造および `filterToolSchemasForPcb` のツールアルファベット順ソートは一切変更しない。

---

## 4. `[D-1010]` ACP プロトコルと `agent_os_daemon`（`packages/agent_acp`）

### 4.1 `AcpServerConfig`・`_customizeBootstrapConfig`・`buildConfigOptions()`・`_onSetConfigOption`（`lib/src/acp_server.dart`）
- **`AcpServerConfig` ＆ `_customizeBootstrapConfig`**: `AcpServerConfig` に `final String? startupReasoningEffort` を追加し、`AcpServer._customizeBootstrapConfig`（`acp_server.dart` `L888`）の手動 `KernelBootstrapConfig(...)` 生成で **`startupReasoningEffort: config.startupReasoningEffort ?? base.startupReasoningEffort`** を設定して全セッション（`_defaultCustomizeBootstrapConfig` 経由を含む）へ確実に引き継ぐ。
- **`_AcpSession.buildConfigOptions()`**: 既存 `id: 'model'` の直後に 2 つ目の標準 `thought_level` オプションを追加する（ACP v1 ルート純度 100% 維持・未知キー 0）。
  - **`currentValue` 契約**: 下位レイヤ解決後の値ではなく **セッション選択値 `sessionSelectedReasoningEffort?.wireValue ?? 'default'`**（`reasoningEffortResolver.sessionSelectedWireValue`）を返却する（UI や CLI で `"default"` を選択した直後に CLI/Persona 値へ表示が巻き戻るのを防ぎ、「セッション未選択＝下位継承」と「セッション明示固定」を明確に区別する）。
  - **`options` 先頭 `"default"` の動的表示名 `name`**: `reasoningEffortResolver.defaultOptionLabel` を用い、下位レイヤに実効値がある場合は動的ラベルを表示する（`cliExplicit != null` なら `"Default (CLI: <wireValue>)"`、それ以外で `personaPreferred != null` なら `"Default (Persona: <wireValue>)"`、いずれも無ければ `"Default (Provider)"`）。
  ```json
  {
    "id": "reasoning_effort",
    "name": "Reasoning Effort",
    "description": "Reasoning intensity for subsequent turns (auto-shifted to nearest supported level per model)",
    "category": "thought_level",
    "type": "select",
    "currentValue": "<sessionSelectedWireValue: 'default' | 'off' | ... | 'max'>",
    "options": [
      { "value": "default", "name": "<Default (Provider) | Default (CLI: <val>) | Default (Persona: <val>)>" },
      { "value": "off", "name": "Off (Disable Thinking)" },
      { "value": "minimal", "name": "Minimal" },
      { "value": "low", "name": "Low" },
      { "value": "medium", "name": "Medium" },
      { "value": "high", "name": "High" },
      { "value": "xhigh", "name": "Extra High (xhigh)" },
      { "value": "max", "name": "Max" }
    ]
  }
  ```
- **`Future<Map<String, dynamic>> _onSetConfigOption(Map<String, dynamic> params)`**（非同期化；`_handleRequest` ディスパッチ側も `Future` 対応）:
  - **条件付きスナップショット永続化規則（`configId == 'model'` / `'reasoning_effort'` 共通）**: `actorManager.saveSessionSnapshot(session.managed)` の呼び出しは、`ActorSessionManager.runPrompt`（`actor_session_manager.dart` `L604`）と同一条件の **`session.bootstrap.executionRoots.isBotMode || session.managed.isSuspended`** の場合のみ実行する（Mode A のクリーンな対象 `jj` 作業コピー内に `.agent_os/sessions/` を生成して汚さないため）。
  - `configId == 'model'`: 従来どおりモデルを切替え、保持中の `reasoningEffortResolver` 抽象値は **一切変更・失効させず**（`B-02`）、上記条件を満たす場合のみスナップショット保存を実行したうえで、更新後の全 `configOptions`（`model` + `reasoning_effort`）を返却する。
  - `configId == 'reasoning_effort'`: `params['value']` が非空文字列かつ `'default'` または 7 段階であることを `ReasoningEffort.parseOptional` で検証（不正型・未知値は副作用 0 で JSON-RPC `InvalidParams` `-32602` を送出）。検証通過後、`session.bootstrap.processRunner.setSessionReasoningEffort(value)`（`'default'` はセッション選択クリア→下位レイヤへフォールバック、`currentValue` は `'default'`）を実行し、上記条件（`isBotMode || isSuspended`）を満たす場合のみ `await actorManager.saveSessionSnapshot(session.managed)` を実行して、更新後の全 `configOptions` を返却する。
  - 上記以外の `configId` は `-32602` で拒否する。

### 4.2 `_onSessionPrompt`・`_buildTurnRpcResponse`・`_fm_agent_os/*`
- **`_onSessionPrompt` `_meta` 一時上書きと `boundTask` カード設定値補完**:
  - `_meta['fm_agent_os/reasoningEffortOverride']` が存在する場合、非空文字列かつ `'default'` または 7 段階であることを事前検証する（不正型・未知値はターン開始前に `-32602` を返却、副作用 0）。有効時は `hasMetaReasoningEffortOverride = true`, `hasReasoningEffortOverride = true`, `reasoningEffortOverride = normalized` とする（`'default'` 指定時は単ターン未指定上書きとして下位レイヤおよび `boundTask` 設定を打ち消す）。
  - **`boundTask != null` 時の補完（Mode A カード実行等）**: `!hasMetaReasoningEffortOverride && boundTask.assignedReasoningEffort != null` の場合は、`hasReasoningEffortOverride = true`, `reasoningEffortOverride = boundTask.assignedReasoningEffort!.wireValue` として単ターン override 補完する（同様に `modelOverride ??= boundTask.assignedModel` も補完する）。
  - いずれも `runPrompt` / `runTurn` への単ターン引数に留め、セッション選択状態および `configOptions.currentValue` は不変とする。
- **`_buildTurnRpcResponse`**: `_meta['fm_agent_os/turnSummary']` へ `'reasoningEffort': result.reasoningEffort?.wireValue`（未指定時は `null`）を追加（レスポンスルートは ACP 標準キーのみ維持）。
- **`_fm_agent_os/*` 拡張メソッド契約**:

| メソッド | 入力追加パラメータ | 出力追加フィールド / エラー・副作用規約 |
| :--- | :--- | :--- |
| `_fm_agent_os/status` | 変更なし | `sessionId` 指定時の応答に `'selectedReasoningEffort': b.reasoningEffortResolver.sessionSelectedWireValue`、`'reasoningEffort': detail.effort?.wireValue`（`null` 可）、`'reasoningEffortLayer': detail.layer.wireValue` を追加。 |
| `_fm_agent_os/context_inspect` | 任意 `reasoningEffortOverride`（非文字列・未知値は `-32602`） | セッション指定時はライブ `cliExplicitReasoningEffort` / `sessionSelectedReasoningEffort`、非指定時は `config.startupReasoningEffort` を `ContextInspectionRequest` へ渡し、`reasoningEffortResolution` を含むゼロ HTTP 診断 JSON を返却。 |
| `_fm_agent_os/stack_create` | 任意 `reasoningEffort`（不正値 `-32602`） | `StackedTaskManager.createTask` へ転送し、応答 `task.assignedReasoningEffort` に反映。 |
| `_fm_agent_os/stack_update` | 任意 `reasoningEffort`（`'default'`/`""` でクリア、不正値 `-32602`） | **副作用 0 検証順序**: `model`・`state`・`reasoningEffort`・`title`・`description` の **全入力パラメータ検証をすべて通過した後にのみ** `node` 各フィールドへの代入および `syncFromTaskNode` を実行する（後段パラメータが `-32602` で拒否された際に前半の `node` 変更が残る部分汚染を防止；[40_specification.md](./40_specification.md) §3.2 厳守）。 |
| `_fm_agent_os/board_create` | 任意 `assignedReasoningEffort`（エイリアス `reasoningEffort` 許容、不正値 `-32602`） | `BoardCoordinator.createCard` へ転送し、カード Frontmatter へ永続化。 |
| `_fm_agent_os/session_resume` | 任意 `modelOverride`, `reasoningEffortOverride`（非文字列・未知値は再開前に `-32602`、副作用 0；`'default'` は単ターン未指定上書き） | `actorManager.resumeSession` へ `modelOverride`, `reasoningEffortOverride`, `hasReasoningEffortOverride` を転送し、サスペンド再開ターンの `_meta['fm_agent_os/turnSummary']` に反映。 |
| `_fm_agent_os/persona_list` / `persona_inspect` | 変更なし | `ContextInspectionRequest` へ `cliExplicitReasoningEffort: config.startupReasoningEffort` を渡し、`persona_list` 各項目に `'preferredReasoningEffort'` / `'effectiveReasoningEffort'`、`persona_inspect` に `reasoningEffortResolution` を含める。 |

### 4.3 `bin/agent_os_daemon.dart`
- `ArgParser` に `--reasoning-effort`（`help: 'Explicit startup reasoning effort (default|off|minimal|low|medium|high|xhigh|max).'`）を追加。
- 起動前検証: 非空入力を `ReasoningEffort.parseOptional`（`[D-1002]`）で検証し、不正値は **`stderr` のみへエラー出力・`stdout` 0 バイト・終了コード `64`** で即時終了する（`E3-3` 維持）。`'default'` 指定時は未指定 `null` として `AcpServerConfig(startupReasoningEffort: ...)` へ渡す。

---

## 5. `[D-1011]` `acp_cli_client`（`AcpCliRunner`・`ContextInspectFormatter`）

- **`AcpCliRunner`（`lib/src/cli/acp_cli_runner.dart`）**:
  - `--reasoning-effort` フラグをメインパーサーおよび `context inspect` サブコマンド双方へ追加。不正値は `_err.writeln(...)` ＋終了コード `64`。
  - `resolveDaemonLaunch({..., String? reasoningEffort})`: 非空なら `['--reasoning-effort', reasoningEffort.trim()]` をデーモン起動引数へ転送。
  - `_CliSessionState`: `updateConfigOptions` で `id == 'reasoning_effort'` からセッション選択値 `currentReasoningEffort`（既定 `'default'`）と `reasoningEffortOptions`（先頭 `'default'` の動的表示名含む）を同期。
  - **対話コマンド `/effort`（エイリアス `/reasoning`）**:
    - 引数なし（`/effort` または `/reasoning`）: セッション選択値（`currentValue`）に加えて現在の実効解決値＋採用レイヤ（`_fm_agent_os/status` から取得、未対応サーバー時は `reasoningEffortOptions` 先頭 `'default'` の表示名を併記）が確認できるよう整形し、利用可能 8 候補を `*` 選択マーカー付きで一覧表示する（例: `Selected reasoning effort: default | Effective: high (cli_explicit)`）。
    - 引数あり（`/effort <level|default>` / `/reasoning <level|default>`）: `session/set_config_option(configId: 'reasoning_effort', value: target)` を送信し、`configOptions` 同期後に `[Reasoning Effort] Switched to <value>`（`'default'` 時は動的ラベルまたは実効フォールバック情報も添える）を出力（JSON-RPC エラー時は `[Reasoning Effort Error] (<code>) <message>`）。
  - **その他表示・操作**: 起動バナーと `/status` にもセッション選択値（`selectedReasoningEffort` / `currentValue`）および実効解決値＋採用レイヤ（`reasoningEffort` + `reasoningEffortLayer`）を表示し、`/ps` に子プロセスの `effort=<val>`（設定時）、`/stack create` に `--reasoning-effort <level>`、`/help` に `/effort [<level|default>]` を追加。
- **`ContextInspectFormatter`（`lib/src/cli/context_inspect_formatter.dart`）**:
  - `formatJson`: `reasoningEffortResolution` をそのまま整形出力。
  - `formatText`: `--- Persona Manifest ---` に `Preferred Effort`（設定時）、`--- Model Resolution ---` 直下に `--- Reasoning Effort ---`（`Requested`, `Selected Layer`, `Predicted Wire`, `Shifted`）を追記。

---

## 6. `[D-1012]` `acp_kanban_app`（Wire バリデータ・CLI・Bridge・Server・Web UI）

- **純粋 Wire バリデータ `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart`（新規、`E3-3` / `E3-4` 準拠）**:
  - `stage3_architecture_and_purity_test.dart` の `E3-4` は `bin/acp_kanban_app.dart` および `lib/src/kanban/*` の推移 import グラフに `package:agent_kernel`・`package:agent_drivers`・`package:agent_runtime`・`package:agent_acp/agent_acp.dart` が含まれることを禁止しており、かつ `lib/src/wire/*` は `E3-3` 検査対象である。
  - この両制約を満たすため、Dart 標準ライブラリのみに依存し **`package:agent_kernel` 非 import・`stdout` 参照 0** の純粋関数モジュール `wire_reasoning_effort.dart` を新設し、`[D-1002]` と完全同一の許可トークン集合（`'default'`, `'off'`, `'minimal'`, `'low'`, `'medium'`, `'high'`, `'xhigh'`, `'max'`、空白トリム＋小文字正規化）を検証・正規化する関数を提供する。
- **`KanbanCliRunner`（`lib/src/kanban/kanban_cli_runner.dart`）**:
  - `--reasoning-effort` オプションを追加し、上記 `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart` を用いて検証する（不正値は `stderr` 出力＋終了コード `64`、`E3-4` 完全維持）。有効値は `resolveDaemonLaunch` 経由で `agent_os_daemon` へ転送する。
- **`KanbanAcpBridge`（`lib/src/kanban/kanban_acp_bridge.dart`）**:
  - フィールド `_currentReasoningEffort = 'default'`（セッション選択値 `configOptions.currentValue`）、`_availableReasoningEfforts = <Map<String, dynamic>>[]`（先頭 `'default'` の動的ラベル含む）を追加し、`_applyConfigOptions`（`session/new`・`session/set_config_option`・`config_option_update` 通知）で同期。
  - `setReasoningEffort({String? taskId, String? personaId, String? contextId, required String reasoningEffort})`:
    - `wire_reasoning_effort.dart` で事前検証（不正値は `WireJsonRpcException(WireJsonRpcErrorCodes.invalidParams, ...)`）。
    - `taskId != null`（非空）の場合は `_fm_agent_os/stack_update` を呼び出す。
    - `taskId == null` の場合、**`isBotMode && personaId != null && personaId.trim().isNotEmpty`** ならば `await ensureActorSession(personaId: personaId.trim(), contextId: (contextId != null && contextId.trim().isNotEmpty) ? contextId.trim() : 'chat:main')` で対象アクターセッション ID を解決し、省略時は従来どおりプライマリ `_requireSessionId()` を対象として `session/set_config_option(sessionId: targetSid, configId: 'reasoning_effort', value: normalized)` を送信する。対象 `targetSid` がプライマリ `_sessionId` と一致する場合は応答 `configOptions` を `_applyConfigOptions` へ同期する。完了後に WS イベント `{'type': 'reasoning_effort_updated', 'reasoningEffort': normalized, 'sessionId': ?targetSid, 'taskId': ?taskId, 'personaId': ?personaId, 'contextId': ?contextId}` を配信する。
  - `sendChatPrompt(..., String? reasoningEffortOverride)`・`createCard(..., String? reasoningEffort)`・`createBoardCard(..., String? assignedReasoningEffort)`・`enqueueRun(..., String? reasoningEffort)`（`KanbanQueuedRun.reasoningEffort` → `_drainLoop` 内 `session/prompt` `_meta['fm_agent_os/reasoningEffortOverride']`）で各 RPC / `_meta` へ伝搬。
  - `getState()` の `session` オブジェクトに `'currentReasoningEffort'` と `'availableReasoningEfforts'` を露出。
- **`KanbanServer`（`lib/src/kanban/kanban_server.dart`）**:
  - `POST /api/reasoning_effort` を新設（既存 `/api/model` と対称な単一責務エンドポイント；`127.0.0.1` 固定・既存 CSRF トークン検証適用）。`{reasoningEffort, taskId?, personaId?, contextId?}` を受理して `bridge.setReasoningEffort` へ渡し、欠落・型違反・不正値・デーモン `-32602` は `400 Bad Request` を返却。
  - 既存 `POST /api/cards`（`reasoningEffort`）、`POST /api/cards/run`（`reasoningEffort`）、`POST /api/chat/send`（`reasoningEffort` / `reasoningEffortOverride`）、`POST /api/board/create`（`assignedReasoningEffort` / `reasoningEffort`）へ伝搬を追加。
- **`kanban_ui_assets.dart` / `kanban_ui_script.dart`（外部 CDN 0・`E3-4` 厳守）**:
  - トップバー `#session-model` の隣へ `<label>Effort: <select id="session-reasoning-effort"></select></label>` を追加。
  - `+ New Card` モーダル `#nc-model` の隣へ `<label for="nc-reasoning-effort">Reasoning Effort (optional)</label><select id="nc-reasoning-effort"><option value="">(Persona / Session Default)</option></select>` を追加。
  - `kanban_ui_script.dart`:
    - `applyState` で両 `<select>` を `session.availableReasoningEfforts` / `session.currentReasoningEffort` へ同期（`"default"` 選択時も `currentValue == "default"` のため下位値へ巻き戻らず動的ラベルが表示される）。
    - `#session-reasoning-effort` 変更時に `POST /api/reasoning_effort` を送信し、`#nc-submit` 時に `assignedReasoningEffort` / `reasoningEffort` を含める。
    - **Mode A カード実行ボタン伝搬**: `[Start Card]` / `[Resume Card]` ボタン（`L630` 付近）および `[Run]` ボタン（`L645` 付近）の `api('/api/cards/run', 'POST', ...)` ペイロードへ **`reasoningEffort: card.assignedReasoningEffort || undefined`** を含める。
    - カード描画時は `assignedReasoningEffort` 設定カードへ `effort: <val>` バッジを表示する。

---

## 7. 結合テスト・確認手順（REQ-03〜REQ-07）

| 対象 REQ / 設計 ID | 検証コマンド・テスト観点（モック HTTP / インメモリ / ローカル実行） | 合格条件 |
| :--- | :--- | :--- |
| **REQ-03** (`[D-1007]`) | `packages/agent_runtime`: 6 段階優先順位勝敗・`turnOverride` 非永続＆`"default"` 打消し・`setSessionReasoningEffort('default')` フォールバック・`_cloneConfigWithHooks` 経由（新規＆スナップショット復元）での `startupReasoningEffort` 保持・復元時の `sessionSelected` 復元＆`cliExplicit` 非復活・旧形式互換・`ContextInspectionService` ゼロ HTTP（HTTP クライアント非注入）・`RetrospectiveRunner`／`sys_ask_persona`（`consultConfigCustomizer` 非転送）ペルソナ優先テスト。 | 全ケースパス・外部 HTTP 呼出 0。 |
| **REQ-04** (`[D-1008]`, `[D-1009]`) | `packages/agent_runtime`: `sys_spawn` 親継承・明示上書き・`"default"` 継承解除・不正値 `EINVAL`；Isolate (`rawInit`) および GreenTask 双方の `SubAgentWorker` → `sys_llm_chat` 伝搬；`ChildRunningSnapshot` 露出；Supervisor `fallbackModel` 再試行時の抽象 effort 保持＋ドライバシフト；`StackedTaskManager`・`BoardCoordinator`（実装／**`needs_input` サスペンド再開 `isSuspended == true` 分岐 `actorManager.resumeSession`**／非サスペンド再開／レビュー）・`sys_dispatch_card` 伝搬テスト。 | 全ケースパス・`E3-2` 違反なし。 |
| **REQ-05** (`[D-1010]`) | `packages/agent_acp`: `_customizeBootstrapConfig` 経由での `--reasoning-effort` 反映；`session/new`・`session/set_config_option` の `configOptions`（`id: 'reasoning_effort'`, `category: 'thought_level'`, **`currentValue` がセッション選択値となり `"default"` リセット時に下位値へ巻き戻らないこと＆先頭 `"default"` 動的ラベル**, ルート未知キー 0, 不正値 `-32602`）；`_onSetConfigOption` が **Mode A で `.agent_os/sessions/` を生成せず Bot Mode / `isSuspended` 時のみ保存**すること；`configId: 'model'` 切替時の effort 保持；`session/prompt` `_meta["fm_agent_os/reasoningEffortOverride"]` 単ターン上書き＆**Mode A `boundTask.assignedReasoningEffort` 補完**；`_fm_agent_os/{status,context_inspect,stack_create,stack_update（不正値時先行フィールド不変の副作用 0）,board_create,session_resume,persona_list,persona_inspect}`；`agent_os_daemon --reasoning-effort invalid` の終了コード `64`・`stdout` 0・`stderr` 非空。 | 全ケースパス・`E3-3` 維持・Mode A 作業ツリー汚染 0。 |
| **REQ-06** (`[D-1011]`, `[D-1012]`) | `packages/agent_acp`: `AcpCliRunner`（`--reasoning-effort` 転送＆不正値 `64`、`/effort` 一覧［選択値＋実効値/レイヤ表示］・切替・`default` リセット、`/status`、`/context` text/JSON）；`KanbanCliRunner` 転送（`wire_reasoning_effort.dart` 利用）；`KanbanAcpBridge`（`getState()` 露出・Bot Mode 任意 `personaId`/`contextId` 指定 `setReasoningEffort`）・`KanbanServer`（`POST /api/reasoning_effort` CSRF 検証＆`400`、カード作成/実行/チャット伝搬）；`kanban_workbench_ui_test`（`#session-reasoning-effort`・`#nc-reasoning-effort`・Mode A `[Start Card]`/`[Resume Card]`/`[Run]` ボタンの `/api/cards/run` `reasoningEffort` ペイロード伝搬・バッジ・外部 CDN URL 0）。 | 全ケースパス・`E3-4` 維持。 |
| **REQ-07** (`[D-1001]`, `[D-1012]`) | ワークスペース全体で `dart analyze`、全 4 パッケージ `dart test`（既存＋新規）、`stage3_architecture_and_purity_test` / `multiprocess_stdout_purity_test`、および Windows 3 バイナリ（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）の `dart compile exe` と SDK 除外 PATH 下での `--help` 起動確認。 | `dart analyze` 0 件、全テストパス、3 `.exe` 起動成功・`stdout` 純度 100%。 |
