# 42_spec_model_and_runtime_limits.md — 詳細仕様①：4 文脈モデル解決優先順・隔離 WS 設定探索・チャット／カンバン分離ループ上限（`D-1501` 〜 `D-1505`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-02`, `REQ-03`（バックエンド診断層）, `REQ-04`
- **主対象パッケージ**: `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`

---

## 1. `ModelResolver` 7 階層優先順刷新とセッションモデル解除

### D-1501: `ModelResolver` 7 階層優先順刷新（Persona 層の `--model` 上位化・`personaFallbackModel` 単独解決・ポリシー拒否保護・セッション選択解除）

- **対応 REQ**: `REQ-02`, `REQ-03`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/model_resolver.dart`
  - `packages/agent_runtime/lib/src/process_runner.dart`（`ModelResolver` 再エクスポート・呼び出し互換維持）
  - `packages/agent_runtime/lib/src/context_inspection_service.dart`
- **背景と設計目的**:
  - 旧 `[D-807]` 実装では Layer 3 に `cliExplicitModel`（`--model`）、Layer 4 に `personaPreferredModel` を置いており、さらに `_personaPreferredModel == null` かつ `_personaFallbackModel != null` の場合に `_personaFallbackModel` が評価されず無視されていた。
  - 利用者の 4 利用文脈（1on1 Chat / Group Chat / カンバン実行者 / カンバンレビュー者）すべてで「プロファイル設定（`preferred_model` / `fallback_model`）が起動オプション `--model` / `--default-model` より優先される」ことを保証し、かつ 1on1 チャットの GUI 明示モデル選択（`sessionSelected`）をいつでも解除（「自動」へ復帰）できるよう刷新する。

#### 1.1 新 7 階層解決順序（`ModelResolver.resolveDetailed` / `effectiveModelString`）

`ModelResolver.resolveDetailed({String? turnOverride})` は以下の厳密順序で評価し、選択された `ModelIdentifier` と `ModelResolutionLayer` を返す（下位層フィールドは一切書き換えない）。

| 優先順位 | `ModelResolutionLayer` (`wireValue`) | ソースフィールド | 各利用文脈での使われ方 |
| :---: | :--- | :--- | :--- |
| **1** | `turnOverride` (`turn_override`) | 引数 `turnOverride` | カンバン実行者のカード個別 `card.assignedModel` 指定時（未指定時は `null`）、または単発 RPC `_meta['fm_agent_os/modelOverride']` |
| **2** | `sessionSelected` (`session_selected`) | `_sessionSelectedModel` | **1on1 チャット専用**（`chat:direct:<personaId>` / Mode A `chat:direct:mode_a`）の GUI 明示モデル選択。「自動」選択時は `null` |
| **3** | `personaPreferredModel` (`persona_preferred_model`) | `_personaPreferredModel` | `profiles/<personaId>/profile.yaml`（`default` は `<botHome>/profile.yaml`）の `preferred_model` / `preferredModel`。Mode A では `null` |
| **4** | `personaFallbackModel` (`persona_fallback_model`) | `_personaFallbackModel` | 同 `profile.yaml` の `fallback_model` / `fallbackModel`。**Layer 3 未設定時の単独解決**、および **Layer 3 ポリシー不許可時の明示代替** の双方で機能する |
| **5** | `cliExplicitModel` (`cli_explicit_model`) | `_cliExplicitModel` | CLI `--model` 起動オプション（スナップショット復元時は旧デーモンの値を引き継がず現デーモンの `--model` を適用） |
| **6** | `startupFallbackModel` (`startup_fallback_model`) | `_startupFallbackModel` | CLI `--default-model` 起動オプション |
| **7** | `defaultModel` (`default_model`) | `defaultModelId` | 最終既定値 `'local-ollama/gemma4:12b'` |

#### 1.2 Persona 層（Layer 3 / Layer 4）の評価・ポリシー拒否ルール

1. **Layer 1 (`turnOverride`) または Layer 2 (`sessionSelected`) が非空文字列の場合**:
   - `_resolveSingleLayer` で構文検証＋`modelValidator`（`ModelPolicy.validateModel`）を実行する。不許可・構文不正時は下位へフォールバックせず即座に `EINVAL` を返す。
2. **Layer 3 (`_personaPreferredModel`) が非 `null` の場合**:
   - `ModelIdentifier.parse(_personaPreferredModel!)` が構文不正なら即座に `EINVAL` を返す。
   - `modelValidator` が `null`（許可）を返せば `(model: parsed, layer: ModelResolutionLayer.personaPreferredModel)` で確定する。
   - `modelValidator` がエラー `policyErr`（例: `MODEL_NOT_ALLOWED_BY_POLICY`）を返した場合:
     - `_personaFallbackModel != null` であれば `_personaFallbackModel!` を構文検証＋`modelValidator` で検査し、許可されれば `(model: fbParsed, layer: ModelResolutionLayer.personaFallbackModel)` を返す。
     - `_personaFallbackModel == null` または `_personaFallbackModel` も不許可の場合は、**Layer 5〜7（`--model` / `--default-model` / `gemma4:12b`）へ無断格下げせず**、`policyErr`（または fallback 側のエラー）を `SyscallResult.failure` として返す。
3. **Layer 3 (`_personaPreferredModel`) が `null` かつ Layer 4 (`_personaFallbackModel`) が非 `null` の場合（単独 `fallback_model` 設定）**:
   - `_resolveSingleLayer(_personaFallbackModel!, ModelResolutionLayer.personaFallbackModel)` を **Layer 5 (`_cliExplicitModel`) より前に評価** する。
   - 有効かつポリシー許可なら `ModelResolutionLayer.personaFallbackModel` で確定し、不許可なら無断格下げせず `policyErr` を返す。
4. **Layer 1〜4 がすべて `null` の場合（プロファイル未設定または Mode A）**:
   - Layer 5 (`_cliExplicitModel`) → Layer 6 (`_startupFallbackModel`) → Layer 7 (`defaultModelId`) の順で最初に非 `null` の層を `_resolveSingleLayer` で評価する。
5. **`effectiveModelString()` の同期**:
   - `resolveDetailed()` が成功した場合はその `canonicalId` を返し、ポリシーエラー時の表示フォールバック順も `_sessionSelectedModel ?? _personaPreferredModel ?? _personaFallbackModel ?? _cliExplicitModel ?? _startupFallbackModel ?? defaultModelId` に統一する。

#### 1.3 `sessionSelectedModel` のクリア（「自動」リセット）API

- `ModelResolver` に以下のメソッドを追加する:
  ```dart
  /// Clears explicit session-level model selection (`Layer 2`), reverting resolution to
  /// Persona (`Layer 3..4`) or CLI/default (`Layer 5..7`) without mutating lower layers.
  void clearSessionModel() {
    _sessionSelectedModel = null;
  }
  ```
- `ModelResolutionLayer` の `wireValue` 文字列自体は既存実装および既存テスト互換のため **`'turn_override'`, `'session_selected'`, `'persona_preferred_model'`, `'persona_fallback_model'`, `'cli_explicit_model'`, `'startup_fallback_model'`, `'default_model'`**（末尾 `_model` 付き）を **一字一句不変** で維持し、enum 宣言順と `resolveDetailed()` / `effectiveModelString()` の評価優先順のみを更新する。
- `ContextInspectionService` / `ContextInspectionReport.toJson()`（`context_inspection_service.dart`）の `'modelResolution'` オブジェクト（`{'effectiveModel': effectiveModel.canonicalId, 'provider': effectiveModel.provider.id, 'modelName': effectiveModel.modelName, 'selectedLayer': selectedModelLayer.wireValue, 'policySourcePath': policySourcePath}`）もそのまま維持し、`ModelResolver.resolveDetailed()` の新優先順結果（上記実在 `wireValue`）を `selectedLayer` に反映する。

---

## 2. 隔離ワークスペース `ws-card-*` の親リポジトリ設定探索

### D-1502: 隔離ワークスペース `ws-card-*` の親ターゲットリポジトリ逆算（`HostPathUtils.inferMainRepositoryRoot`）と `.env` / `models.json` 一貫探索

- **対応 REQ**: `REQ-02`, `REQ-03`（技術制約 `A-02`）
- **変更対象ファイル**:
  - `packages/agent_drivers/lib/src/common/host_path_utils.dart`
  - `packages/agent_drivers/lib/src/llm/llm_env_loader.dart`
  - `packages/agent_drivers/lib/src/llm/models_config.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
- **根本原因と解決方針**:
  - カンバンカードの実行・Resume・自動レビューでは、セッションの `workspaceHostRoot`（`sessionCwd`）が `<targetRepoRoot>/.agent_os/ws/<wsName>`（例: `card_01` または `ws-card-01`）となる。
  - 隔離 WS 配下には `.agent_os/.env` や `.agent_os/models.json` がコピーされないため、`sessionCwd` のみを探すと `<targetRepoRoot>/.agent_os/{.env,models.json}` に置かれたクラウド API キーやプロバイダ設定を見失い、`ModelPolicy` がクラウドモデルを閉じていた。

#### 2.1 `HostPathUtils.inferMainRepositoryRoot` の共通化

`packages/agent_drivers/lib/src/common/host_path_utils.dart` に純粋パス逆算ヘルパを追加する:

```dart
/// If [workspacePath] points inside an isolated Agent OS workspace
/// (`<mainRepoRoot>/.agent_os/ws/<wsName>[/...]`), returns normalized `<mainRepoRoot>`.
/// Otherwise returns normalized `p.absolute(workspacePath)`.
static String inferMainRepositoryRoot(String workspacePath) {
  final trimmed = workspacePath.trim();
  if (trimmed.isEmpty) {
    return trimmed;
  }
  final normalized = p.normalize(p.absolute(trimmed));
  final sep = p.separator;
  final marker = '$sep.agent_os${sep}ws$sep';
  final hay = Platform.isWindows ? normalized.toLowerCase() : normalized;
  final needle = Platform.isWindows ? marker.toLowerCase() : marker;
  final idx = hay.indexOf(needle);
  if (idx > 0) {
    return p.normalize(normalized.substring(0, idx));
  }
  // Also handle exact `<mainRepoRoot>/.agent_os/ws` without trailing segment if passed.
  final tailMarker = '$sep.agent_os${sep}ws';
  final tailNeedle = Platform.isWindows ? tailMarker.toLowerCase() : tailMarker;
  if (hay.endsWith(tailNeedle) && normalized.length > tailMarker.length) {
    return p.normalize(
      normalized.substring(0, normalized.length - tailMarker.length),
    );
  }
  return normalized;
}
```

#### 2.2 `LlmEnvLoader`・`ModelsConfigLoader`・`AcpServer` での統一探索順

現行の `LlmEnvLoader._load()`（`llm_env_loader.dart`）および `ModelsConfigLoader.load()`（`models_config.dart`）の既存階層（すべて各ルート配下の `.agent_os/.env` / `.agent_os/models.json` のみを探索し、最終階層を `_currentDirectoryPath` とする既存契約・既存テスト `execution_roots_and_config_fallback_test.dart`）を完全に維持したまま、`sessionCwd` の直後に親ターゲットリポジトリ候補を挿入する（重複パスは `HostPathUtils.pathsEqual` で正規化排除）:

1. **OS プロセス環境変数 `_processEnvironment`**（`LlmEnvLoader` のみ・最優先）
2. **`{sessionCwd}/.agent_os/{.env,models.json}`**
3. **`{HostPathUtils.inferMainRepositoryRoot(sessionCwd)}/.agent_os/{.env,models.json}`**（`sessionCwd` が非空かつ親逆算パスが `sessionCwd` と異なる場合のみ、`agentHomeDir` より **前** に挿入）
4. **`{agentHomeDir}/.agent_os/{.env,models.json}`**（Bot ホーム）
5. **`{_currentDirectoryPath}/.agent_os/{.env,models.json}`**（カレントディレクトリ、既存最終フォールバック維持）

- これにより、既存の 4 階層フォールバック単体テストを一切壊さず、ホスト環境からの非意図的な設定混入も防いだまま、`LlmEnvLoader`・`ModelsConfigLoader`・`ModelPolicy`・`LlmRuntimeFactory.build`・`ContextInspectionService.inspect`・`AcpServer.resolvePolicyForConfig` の **全経路が一箇所の規則で自動的に親 `<targetRepoRoot>/.agent_os/{.env,models.json}` を認識** する。
- `AcpServer._inferMainRepoRoot` も `HostPathUtils.inferMainRepositoryRoot` への委譲に統一する。

---

## 3. `KernelBootstrap` ポリシー配線修正と 4 利用文脈のモデル分離

### D-1503: `KernelBootstrap.create` の `effectiveModelPolicy.validateModel` 配線修正と 4 利用文脈のモデル分離（レビュアーへの `card.assignedModel` 引き継ぎ廃止）

- **対応 REQ**: `REQ-02`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
- **仕様詳細**:
  1. **`KernelBootstrap.create` のバリデータ配線修正**:
     - `kernel_bootstrap.dart` で `effectiveModelPolicy`（`config.modelPolicy ?? runtimeBundle.modelPolicy`）を確定した後、`ModelResolver(...)` 生成時の `modelValidator` 引数を `config.modelPolicy?.validateModel` から **`effectiveModelPolicy.validateModel`** に修正する。
     - これにより、`config.modelPolicy` を省略して `KernelBootstrap.create` を直接生成する経路でも、`LlmRuntimeFactory.build` が解決した `effectiveModelPolicy` によるプロファイル preferred → fallback 自動切替および不許可モデル検出が一貫動作する。
  2. **4 利用文脈の厳密なモデル適用分離**:
     - **文脈① 1on1 Chat (`chat:direct:<personaId>` / Mode A `chat:direct:mode_a`)**:
       - `turnOverride: null`。GUI モデルセレクタで明示選択されている場合のみ当該セッションの `sessionSelectedModel`（Layer 2）が効き、未選択（「自動」）時は Layer 3 (`personaPreferredModel`) → Layer 4 (`personaFallbackModel`) → Layer 5 (`--model`) → Layer 6 (`--default-model`) → Layer 7 (`local-ollama/gemma4:12b`) で解決する。
     - **文脈② Group Chat (`chat:group` / `chat:group:*`)**:
       - 各発言プロファイルは独立セッション `<personaId>::chat:group` を持ち、`sessionSelectedModel == null` かつ `turnOverride == null` で実行されるため、1on1 セッションの `sessionSelectedModel` は一切混入せず Layer 3 → 4 → 5 → 6 → 7 で解決する。
     - **文脈③ カンバンタスク実行者 (`<assignee>::card:<cardId>`)**:
       - `_executeCardImplementation` および実装セッションの `_executeResumeAfterAnswer`（`!target.contextId.endsWith(':review')`）では、`modelOverride: card.assignedModel`（未指定時は `null`）、`reasoningEffortOverride: card.assignedReasoningEffort?.wireValue`、`hasReasoningEffortOverride: card.assignedReasoningEffort != null` を渡す。
       - `card.assignedModel == null`（既定）のとき、`turnOverride == null` かつ `sessionSelectedModel == null` となり、担当プロファイル（Assignee）の Layer 3 → 4 → 5 → 6 → 7 で解決する。
     - **文脈④ カンバンタスクレビュー者 (`<reviewer>::card:<cardId>:review`)**:
       - `BoardEventBusRunner._executeCardReview`（`board_event_bus_runner.dart`）において、これまで渡していた `modelOverride: card.assignedModel` / `reasoningEffortOverride: card.assignedReasoningEffort?.wireValue` / `hasReasoningEffortOverride: card.assignedReasoningEffort != null` を **廃止** し、`modelOverride: null`, `reasoningEffortOverride: null`, `hasReasoningEffortOverride: false` に変更する。
       - 同様に `_executeResumeAfterAnswer` でも、`target.contextId.endsWith(':review')` の場合は `modelOverride: null`, `reasoningEffortOverride: null`, `hasReasoningEffortOverride: false` で再開する（[D-1508]）。
       - これにより、カードに実行者用の `assignedModel` が指定されていても、レビュアーは常にレビュアー自身のプロファイル設定（Layer 3 → 4 → 5 → 6 → 7）で推論する。

---

## 4. アクティブ `cwd` 連動のプロファイル実効モデル診断

### D-1504: アクティブ `cwd` 連動の `PersonaInspectionService.listPersonas` 実効モデル・解決階層・1on1 上書き状態・非 `null` マニフェスト診断

- **対応 REQ**: `REQ-02`, `REQ-03`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/persona_inspection_service.dart`
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpServerHost.resolveActiveWorkspaceCwd` 抽象メソッド定義）
  - `packages/agent_acp/lib/src/acp_server.dart`（`resolveActiveWorkspaceCwd` 実装）
  - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`
- **背景と設計目的**:
  - 旧 `PersonaInspectionService.listPersonas` は `ContextInspectionRequest(cwd: homeDir, agentHomeDir: homeDir, ...)` と `cwd` を `homeDir` に固定していたため、アクティブ作業対象リポジトリ `<cwd>/.agent_os/{.env,models.json}` にある認証情報が診断に反映されず、さらにポリシー不一致時に `inspectRes.ok == false` となって `manifest: null`・`effectiveModel: 'local-ollama/gemma4:12b'` に潰れていた。
  - また UI が「1on1 チャットでの現在モデル（GUI 個別設定を含む）」と「Group Chat／カンバンで使われるプロファイル本来の実効モデル（GUI 個別設定を含まないベース実効モデル）」および「どの優先階層で選ばれたか」を正確に表示できるよう、既存の `Map<String, dynamic>` 戻り値スキーマを維持したまま診断フィールドを拡張する。

#### 4.1 シグネチャと診断ロジック

`PersonaInspectionService.listPersonas`（現行戻り値 `Map<String, dynamic>` を維持）に `String? cwd` および `Map<String, String?>? directChatSessionSelectedModels` を追加する:

```dart
Map<String, dynamic> listPersonas({
  required String? agentHomeDir,
  String? cwd,
  Iterable<ManagedActorSession> activeSessions = const <ManagedActorSession>[],
  String? startupModel,
  String? startupFallbackModel,
  String? startupReasoningEffort,
  List<String> skillsDirs = const <String>[],
  String? skillsDirEnv,
  String? openAiCompatBaseUrl,
  Map<String, String?>? directChatSessionSelectedModels,
})
```

1. **`effectiveCwd` の決定**:
   - `final effectiveCwd = (cwd != null && cwd.trim().isNotEmpty) ? p.normalize(p.absolute(cwd.trim())) : homeDir;`
   - `ContextInspectionRequest` に `cwd: effectiveCwd` を渡す（`effectiveCwd` が隔離 WS パスであっても [D-1502] により親リポジトリ設定が読まれる）。
2. **ポリシー警告時の非 `null` マニフェストと診断保持**:
   - `PersonaContextLoader().load(agentHomeDir: homeDir, personaId: personaId)` をフォールバックまたは先行実行し、`inspectRes.ok == false`（例: `preferred_model` が API キー未設定で `MODEL_NOT_ALLOWED_BY_POLICY`）の場合でも `manifest` を決して `null` に落とさない。
   - ポリシー不一致時は `modelPolicyWarning: inspectRes.error!.message`、`modelResolutionLayer: 'policy_blocked'`（および `effectiveModelLayer: 'policy_blocked'`）、そして `configuredModel`（`manifest?.preferredModel ?? manifest?.fallbackModel`）を保持する。
3. **ベース実効モデル（Group Chat / カンバン用）と 1on1 チャット実効モデルの同時算出**:
   - `baseInspect`（`sessionSelectedModel: null`）により、プロファイル本来の実効モデル `baseEffectiveModel` と解決階層 `baseModelResolutionLayer`（`ModelResolutionLayer.wireValue` 実在値: `'persona_preferred_model'` | `'persona_fallback_model'` | `'cli_explicit_model'` | `'startup_fallback_model'` | `'default_model'`、またはポリシー拒否時 `'policy_blocked'`）を算出する。
   - `directChatSessionSelectedModels?[personaId]`（アクティブ `activeSessions` または `SessionSnapshotStore` 保存済みの `SessionKey(personaId: personaId, contextId: 'chat:direct:$personaId')` の `sessionSelectedModel`）が非空の場合、1on1 用実効モデル `directChatEffectiveModel`（`= sessionSelectedModel`）と `directChatModelResolutionLayer = 'session_selected'` を併せて返す（未設定時は `baseEffectiveModel` / `baseModelResolutionLayer` と同値）。
   - 後方互換・一貫性のため、既存 `effectiveModel` には `baseEffectiveModel`、`effectiveModelLayer` および `modelResolutionLayer` には `baseModelResolutionLayer`、`sessionSelectedModel` には 1on1 の明示選択値（または `null`）を格納する（`inspectPersona` の `'modelResolutionReason'` も同じく実在 `wireValue` を返す）。

#### 4.2 `personas[*]` エントリの JSON スキーマ（既存キー完全維持＋追加キー）

```json
{
  "personaId": "implementer",
  "displayName": "Implementer",
  "icon": null,
  "roleDescription": "...",
  "effectiveModel": "openai/gpt-5.4",
  "effectiveModelLayer": "persona_preferred_model",
  "modelResolutionLayer": "persona_preferred_model",
  "baseEffectiveModel": "openai/gpt-5.4",
  "baseModelResolutionLayer": "persona_preferred_model",
  "sessionSelectedModel": null,
  "directChatEffectiveModel": "openai/gpt-5.4",
  "directChatModelResolutionLayer": "persona_preferred_model",
  "modelPolicyWarning": null,
  "preferredReasoningEffort": "high",
  "effectiveReasoningEffort": "high",
  "manifest": {
    "preferredModel": "openai/gpt-5.4",
    "fallbackModel": "local-ollama/qwen3.8:27b"
  }
}
```

- `AcpServerHost`（`packages/agent_acp/lib/src/server/acp_rpc_params.dart`）に `String? resolveActiveWorkspaceCwd(Map<String, dynamic> params);` を追加し、`AcpServer`（`acp_server.dart`）で実装した上で、`ContextGrowthRpcHandlers.onPersonaList` は `cwd: reader.optionalNonEmptyString('cwd') ?? host.resolveActiveWorkspaceCwd(params)` を渡し、`actorManager`（および `SessionSnapshotStore`）から各プロファイルの `chat:direct:<personaId>` の `sessionSelectedModel` マップを収集して `listPersonas` に渡す（[D-1513]）。

---

## 5. チャット／カンバン分離ループ上限と `maxSyscallCountPerTurn` 自動連動

### D-1505: チャット／カンバン分離ループ上限（`chatMaxStepsPerTurn` 既定 `64` / `kanbanMaxStepsPerTurn` 既定 `200`）の動的保持・即時反映と `pcb.quota.maxSyscallCountPerTurn` 自動連動

- **対応 REQ**: `REQ-04`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/process_runner.dart`（`LeadAgent`）
  - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`（`KernelBootstrapConfig.maxStepsPerTurnProvider`）
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`syncTurnExecutionLimits`）
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`
  - `packages/agent_runtime/lib/src/task_bound_turn_runner.dart`
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpServerConfig.kanbanMaxStepsPerTurn` および `AcpServerHost` のランタイム上限取得・更新抽象メソッド）
  - `packages/agent_acp/lib/src/acp_server.dart`
  - `packages/agent_acp/bin/agent_os_daemon.dart`
  - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`
- **背景と設計目的**:
  - 従来は `AcpServerConfig.maxStepsPerTurn`（既定 `64`）の単一固定値が `LeadAgent.maxStepsPerTurn`（`final int`）へ焼き込まれ、さらに `pcb.quota.maxSyscallCountPerTurn = max(256, maxStepsPerTurn * 8)`（`= 512`）もセッション生成時に固定されていた。
  - チャット対話用とカンバンタスク用でループ上限を独立管理し、カンバンの既定値を `200` に引き上げるとともに、GUI からの動的変更を **再起動なしで常駐セッションの次回ターンから即時反映** し、`maxSyscallCountPerTurn` も自動連動させる。

#### 5.1 2 系統の設定値・既定値・許容範囲バリデーション

| 設定項目 | 適用対象ターン | 既定値ルール | 許容範囲 |
| :--- | :--- | :--- | :---: |
| **`chatMaxStepsPerTurn`** | 1on1 チャット（`chat:direct:*`, `chat:main`）、グループチャット発言／意思確認ターン（`chat:group*`）、Mode A 非タスク対話ターン | CLI `--max-steps` 指定時はその値、未指定時は **`64`** | `1 .. 1000`（整数） |
| **`kanbanMaxStepsPerTurn`** | カンバンカード実装（`card:<id>`）、Resume、自動レビュー（`card:<id>:review`）、および Mode A `TaskBoundTurnRunner` の `boundTask != null` ターン | CLI `--kanban-max-steps` 明示時はその値、未指定時は **`max(200, chatMaxStepsPerTurn)`**（既定 **`200`**） | `1 .. 1000`（整数） |

- **専用ミニバジェットの非干渉保護**:
  - `PersonaConsultHandler`（`sys_ask_persona`）の `PersonaConsultBudget.maxStepsPerTurn`（既定 `6`）および `RetrospectiveRunner`（固定 `16` ステップ）は独自のローカル `LeadAgent` インスタンスを生成するため、`chatMaxStepsPerTurn` / `kanbanMaxStepsPerTurn` の変更影響を受けない。
- **境界値・異常系バリデーション**:
  - 定数 `static const int minAllowedStepsPerTurn = 1; static const int maxAllowedStepsPerTurn = 1000;` を定義する。
  - RPC / REST / CLI で `int` 以外（文字列・浮動小数・真偽値・`null` 単独）または `< 1` もしくは `> 1000` が渡された場合は、`EINVAL: INVALID_MAX_STEPS`（JSON-RPC `-32602` / HTTP `400`）で拒否し、変更前の `chatMaxStepsPerTurn` / `kanbanMaxStepsPerTurn` を一切変更しない（2 項目同時指定時に片方が不正な場合もアトミックに両方変更しない）。
- **CLI 後方互換**:
  - `agent_os_daemon.dart` および `KanbanCliRunner` の既存 `--max-steps`（既定 `'64'`）と `--max-syscalls` はそのまま維持し、任意オプション `--kanban-max-steps`（省略時 `null` → デーモン側で `max(200, maxSteps)`）を追加する。`KanbanCliRunner.resolveDaemonLaunch` は `kanbanMaxSteps != null` のときのみ `--kanban-max-steps <N>` を追加転送する（既存 CLI 引数テストとの 100% 互換を維持）。

#### 5.2 `LeadAgent` 動的ステップ上限プロバイダと `pcb.quota.maxSyscallCountPerTurn` 自動連動

1. **`LeadAgent`（`packages/agent_runtime/lib/src/process_runner.dart`）**:
   - `int maxStepsPerTurn;`（非 `final` に変更）に加え、オプションの動的解決クロージャ `final int Function()? maxStepsPerTurnProvider;` をコンストラクタと `KernelBootstrapConfig` に追加する。
   - `LeadAgent.runTurn()` 冒頭で今回のターンの実効ステップ上限 `final int effectiveMaxSteps = maxStepsPerTurnProvider?.call() ?? maxStepsPerTurn;` を確定し、ループ条件 `for (var step = 0; step < effectiveMaxSteps; step++)`、85% 予算警告閾値（`step / effectiveMaxSteps`）、および上限超過エラーメッセージ `"LeadAgent exceeded maxStepsPerTurn ($effectiveMaxSteps)."` のすべてで `effectiveMaxSteps` を使用する。
2. **`pcb.quota.maxSyscallCountPerTurn` のターン開始前自動同期**:
   - `AcpServer` は可変フィールド `_chatMaxStepsPerTurn` と `_kanbanMaxStepsPerTurn` を保持し、以下のヘルパでセッション種別に応じた実効上限と必要システムコール枠を計算する:
     ```dart
     int effectiveMaxStepsForSession(ManagedActorSession session, {bool hasBoundTask = false}) {
       if (hasBoundTask || session.isCardBoundSession) {
         return _kanbanMaxStepsPerTurn;
       }
       return _chatMaxStepsPerTurn;
     }

     int computeSyscallLimitForSteps(int effectiveSteps) {
       final floorLimit = config.maxSyscallsPerTurn ?? 256;
       return math.max(floorLimit, effectiveSteps * 8);
     }
     ```
   - `ActorSessionManager.runPrompt`（および `resumeSession`）が `leadAgent.runTurn` を呼ぶ直前（および `TaskBoundTurnRunner.runTurn` が `boundTask != null` で走る直前と `finally` 復帰時）に、`session.bootstrap.syncTurnExecutionLimits(effectiveMaxSteps: ..., minSyscallsPerTurn: ...)` を呼び出し、`pcb.quota = pcb.quota.copyWith(maxSyscallCountPerTurn: computeSyscallLimitForSteps(effectiveMaxSteps))` を同期する。
   - これにより:
     - 既にメモリに常駐しているチャットセッションやカードセッションでも、UI で上限を変更した **直後の次回ターンから** 新しい `effectiveMaxSteps` と `maxSyscallCountPerTurn`（例: `kanbanMaxStepsPerTurn = 250` なら `max(256, 2000) = 2000` syscalls）が即座に適用される。
     - 明示 `--max-syscalls 777` かつ `chatMaxStepsPerTurn = 64`（`64 * 8 = 512`）の場合は `max(777, 512) = 777` が維持され、既存テスト `acp_server_test.dart` の期待値とも完全整合する。
