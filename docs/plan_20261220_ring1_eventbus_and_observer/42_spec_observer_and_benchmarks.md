# 42. 分割仕様書 — `Observer` サービス・比較計測・境界ガードレール（`REQ-04`〜`REQ-08`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: `REQ-04`〜`REQ-08`
- **基準ソース版**: Git `HEAD` `cfbaba5`

---

## 1. `packages/agent_observer` と `ObserverSystemService`（`REQ-04`）

D-2407: packages/agent_observer 新設と ObserverSystemService Manifest 契約（hidden・ツール 0 件）
- **パッケージ構成**:
  - `packages/agent_observer/pubspec.yaml`（`resolution: workspace`。依存は `agent_domain`, `agent_kernel`, `agent_runtime`, `agent_wire` のみ。`agent_kanban` / `agent_shared_board` 依存 **0 件**）
  - `packages/agent_observer/lib/agent_observer.dart`（バレル export）
  - `packages/agent_observer/lib/src/observer_system_service.dart`
  - `packages/agent_observer/lib/src/observer_aggregator.dart`
  - `packages/agent_observer/lib/src/observer_rpc_handlers.dart`
  - `packages/agent_observer/lib/src/exposure_benchmark_analyzer.dart`
- **Manifest 契約**:
  - `ServiceManifest`:
    - `serviceId`: `'observer'`
    - `version`: `'1.0.0'`
    - `displayName`: `'Runtime Observer'`
    - `description`: `'Passive SystemEventBus telemetry aggregator for tokens, KV cache, syscall errors, and service events.'`
    - `whenToUse`: `'Not exposed to LLM agents (hidden read-only diagnostics via ACP RPC and status).'`
    - `commands`: `const <ServiceCommandSpec>[]`（**LLM 公開コマンド 0 件** → `direct == 0`, `discoverable == 0`, `hidden == 0`, Segment 0 推定トークン増分 **0**）
    - `ownedSessionKeyPrefixes`: `const <String>{}`
    - `ownedWorkspacePrefixes`: `const <String>{}`
    - `botHomeReadOnlySubpaths`: `const <String>[]`
    - `botHomeWritableExceptions`: `const <String>[]`
    - `usesServiceMaxStepsForOwnedWorkspaces`: `false`
    - `rpcMethods`: `ObserverRpcMethods.all`（`{'_fm_agent_os/observer/summary', '_fm_agent_os/observer/reset'}`）
    - `rpcNotifications`: `const <String>{}`
- **最小権限マウント**:
  - `void mountWith({required ServiceHostCore core})` のみを提供し、`ServiceHostWorkspace` / `ServiceHostRuntime` / `ServiceHostExtensions` は一切参照しない。
  - `onMount(SystemServiceHost host) => mountWith(core: host);`
  - マウント時に `_core.eventBus.subscribe('*', _onEvent)` で `kernel.*`, `kanban.*`, `shared_board.*` を購読する（`observer` 自身のイベントは生成しない）。
  - `contributeToSession(...)` は常に `ServiceSessionContribution.empty` を返す（Capability・VFS・プロンプト・ツールへの寄与 **0**）。
  - `dispose()` は冪等：`_disposed = true` にして `_subscription?.cancel()` を呼ぶ。

D-2408: ObserverAggregator リアルタイム集計・ゼロ除算安全・反復呼び出し兆候検出
- **配置**: `packages/agent_observer/lib/src/observer_aggregator.dart`（純 Dart・外部 I/O ゼロ）
- **集計ディメンション**:
  1. **全体 (`totals`)**
  2. **セッション別 (`bySession[sessionId]`)**
  3. **ペルソナ別 (`byPersona[personaId]`)**
  4. **サービス別 (`byService[serviceId]`)**（`serviceId` が null のコア syscall は `'kernel'` に分類）
- **集計項目**:
  - **トークン消費**（`kernel.llm.io`）: `llmCalls`, `promptTokens`, `completionTokens`, `totalTokens`, `cachedTokens`, `cacheWriteTokens`, `avgCacheHitRate`（`cacheHitRate` が非 null のサンプル平均、件数 0 なら `null`）、`cacheMissWarnings`
  - **ページング／退避統計**（`kernel.llm.io`）: `evictedPagesTotal`, `swappedDirtyPagesTotal`, `lastResidentCleanPages`, `lastEvictedCleanPages`, `lastStalePagesCount`
  - **syscall・エラー統計**（`kernel.syscall.audited`）:
    - `syscallTotal`, `syscallOk`, `syscallFailed`, `invalidArgsCount`, `deniedCount`, `legacyAliasCalls`, `totalDurationMs`
    - `invalidArgsRate`: `syscallTotal == 0 ? 0.0 : invalidArgsCount / syscallTotal`（**分母 0 安全**）
  - **ターン統計**（`kernel.turn.completed`）: `turnsCompleted`, `turnsOk`, `turnsFailed`, `totalSteps`, `totalToolCallsExecuted`
  - **Ring 1 主要イベント件数**:
    - `kanbanEvents`: `Map<String, int>`（`event.topic` ごとの件数、例: `kanban.card_completed: 2`）
    - `sharedBoardEvents`: `Map<String, int>`（`event.topic` ごとの件数、例: `shared_board.board_updated: 3`）
- **同一ツール反復呼び出し兆候の検出アルゴリズム**:
  - セッションごとに直近 **`windowSize = 20`** 件の `(syscallKey, errorFlag, timestamp)` をリングバッファ（Queue）で保持する。
  - `syscallKey` = `serviceId != null ? '$serviceId.$serviceCommand' : syscallName`（`kernel.syscall.audited` から取得。引数の生文字列はメモリ保持しない）。
  - 検出条件: ウィンドウ内で同一 `syscallKey` が **連続 3 回以上（`consecutiveThreshold = 3`）** または **累計 5 回以上（`frequencyThreshold = 5`）** 発生した場合に `RepeatedToolWarning`（`sessionId`, `personaId`, `syscallKey`, `count`, `consecutiveCount`, `lastErrorCode`, `lastSeenUtc`）を記録・更新する。
- **有界メモリポリシー**:
  - `maxSessions = 256`、`maxRepeatedWarnings = 128`（超過時は最古エントリを FIFO 退避）。
  - すべてのスナップショット出力は JSON 互換 `Map<String, dynamic>` のみ（`jsonDecode(jsonEncode(x))` 完全一致）。

D-2409: Observer RPC・serviceStatus.observer・CLI 診断・--disable-service observer 着脱
- **RPC 仕様**（`ObserverRpcMethods`、`packages/agent_observer/lib/src/observer_rpc_handlers.dart`）:
  - `_fm_agent_os/observer/summary`（読み取り専用）:
    - 任意パラメータ: `sessionId?: String`, `personaId?: String`, `serviceId?: String`
    - 応答: `{ 'totals': ..., 'bySession': ..., 'byPersona': ..., 'byService': ..., 'kanbanEvents': ..., 'sharedBoardEvents': ..., 'repeatedToolWarnings': ... }`（フィルタ指定時は該当ディメンションを絞り込み）
  - `_fm_agent_os/observer/reset`（明示リセット・診断用）:
    - 応答: `{ 'ok': true }`
  - 非マウント時（`--disable-service observer` / `--profile core`）は `AcpRpcRouter` 未登録のため **`-32601`（Method not found）** で Fail-Closed 拒否。
- **`_fm_agent_os/status` への寄与**:
  - `ObserverSystemService.contributeStatus({ManagedActorSession? session})` はキー衝突防止のため、必ず **`serviceStatus`** 名前空間で返す：
    ```dart
    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        'observer': aggregator.buildCompactStatus(sessionId: session?.sessionId),
      },
    };
    ```
  - `SessionProcessRpcHandlers.onStatus`（`packages/agent_acp/lib/src/server/session_process_rpc_handlers.dart`）では、複数サービスが `serviceStatus` マップを返しても上書き衝突せず**ディープマージ**されるよう小さなヘルパー `_mergeServiceStatus(...)` を導入する。
- **CLI 診断（`acp_cli_client`）**:
  - `packages/agent_acp/lib/src/cli/cli_slash_commands.dart` のレジストリに **`/observer`**（`summary` / `reset`、既定 `summary`）を追加し、`_fm_agent_os/observer/summary` を呼んでセッション／ペルソナ／サービス別トークン・キャッシュヒット率・`INVALID_ARGS` 率・反復呼び出し兆候・`kanban.*` / `shared_board.*` 件数を人間可読形式で出力する。
  - `-32601`（非マウント時）は `Observer service is not mounted.` と明示表示して `failed: true` を返す。
- **プロファイル登録・着脱**:
  - `packages/agent_acp/lib/src/server/service_profile_resolver.dart`:
    - `ServiceProfile.full` → `<String>{'kanban', 'shared_board', 'observer'}`
    - `kKnownBuiltinServiceIds` → `<String>{'kanban', 'shared_board', 'observer'}`
  - `packages/agent_acp/lib/src/acp_server.dart`: `ids.contains('observer')` で `ObserverSystemService()` をマウント。既定（`enabledServiceIds == null`）でも `ObserverSystemService()` をマウント。
  - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`（L159-L164）: `services:` リストに `if (resolvedServices.enabledServiceIds.contains('observer')) ObserverSystemService(),` を追加し、`context inspect` のオフライン診断でも `ServiceProfile.full` / `--enable-service observer` / `--disable-service observer` と実マウント構成を一致させる（`observer` の Segment 0 トークン増分 0 を確認可能にする）。
  - `--disable-service observer` / `--enable-service observer` / `--profile core --enable-service observer` が既存の後勝ち解決でそのまま機能する。
  - **既存テストの追従（`ServiceProfile.full` に `'observer'` が含まれることに伴う期待値更新）**:
    - `packages/agent_acp/test/service_profile_resolver_test.dart`（L10, L13, L21, L75）: 既定・`--profile full`・`--no-kanban`→`--enable-service kanban` の期待値を `['kanban', 'observer', 'shared_board']`（ソート順）へ更新。
    - `packages/agent_acp/test/four_config_matrix_test.dart`（L123 他）: `④ full (--profile full)` の `expectedMounted` に `'observer'` を追加（`③ shared_board only (--no-kanban)` 等、`ServiceProfile.full` 由来の既存ケースも必要に応じ `--disable-service observer` 指定または期待値更新）。
    - `packages/agent_acp/test/context_inspect_tokens_test.dart`（L105, L108, L122）: `full` の `mountedServices` を 3 サービス（`['kanban', 'observer', 'shared_board']`）および `--- Mounted Services (3) ---` へ更新し、`observer` については `estimatedToolSchemaTokens == 0` / `estimatedServiceIndexTokens == 0` / `estimatedSegment0Tokens == 0` をアサートする（`kanban` / `shared_board` の `greaterThan(0)` 検証は維持）。

---

## 2. 露出方式比較計測と `docs/cheatsheet/` 定着（`REQ-05`）

D-2410: 露出方式比較計測ロジック（direct vs discoverable）と docs/cheatsheet/ 定着
- **配置**: `packages/agent_observer/lib/src/exposure_benchmark_analyzer.dart`
- **決定論的ロジック**（JSONL ファイルまたは文字列リストを入力し、`ExposureBenchmarkMetrics` を返す純 Dart クラス）:
  - 入力: `llm_io.jsonl` 行一覧＋`syscalls.jsonl` 行一覧＋`mode`（`'direct'` | `'discoverable'`）＋`segment0EstimatedTokens`＋`taskSucceeded`（bool）
  - 出力指標:
    - `mode`, `taskSucceeded`, `reactSteps`（`llm_io.jsonl` 有効ターン数）
    - `segment0EstimatedTokens`
    - `promptTokens`, `completionTokens`, `cachedTokens`, `avgCacheHitRate`（分母 0／null 安全）
    - `syscallTotal`, `invalidArgsCount`, `invalidArgsRate`（`syscallTotal == 0 ? 0.0 : invalidArgsCount / syscallTotal`）
    - `serviceDescribeCalls`, `serviceCallCalls`, `legacyAliasCalls`
  - `compare(direct: ..., discoverable: ...)` で差分（`stepDelta`, `segment0TokenDelta`, `cacheHitRateDelta`, `invalidArgsRateDelta`）を算出する。
- **`docs/cheatsheet/ring1_tool_exposure_benchmarks.md`（および `docs/cheatsheet/index.md` 登録）**:
  - 記録項目:
    - 対象技術・版・確認日
    - 比較指標の定義と算出方法（`ExposureBenchmarkAnalyzer` および `acp_cli_client context inspect`）
    - 代表タスク設計（`direct` vs `discoverable`）とローカル Ollama（12B〜27B）／クラウド LLM での実行手順
    - 実測結果表（**実 LLM 環境がある場合のみ `E2` として実測値記録**。環境不在・未認証時は未実測理由・決定論的代替検証・残リスク・実測再開条件を **`EX`** として明記し、**既定 Tier 設定を根拠なく変更しない**）

---

## 3. 境界ガードレール（`REQ-06`）・ビルド／クリーン `PATH`（`REQ-07`）・As-Built（`REQ-08`）

D-2411: stage3_architecture_and_purity_test.dart（E3-1 / E3-6 / E3-7）10 パッケージ対応
- **`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`**:
  - `E3-1`: ルート `pubspec.yaml` の必須パッケージ一覧を **10 パッケージ**（`packages/agent_observer` 追加）に拡張。`agent_wire`, `agent_kernel`, `agent_domain` の禁止依存・禁止 import に `agent_observer` を追加。
  - `E3-3`: `engineDirs` に `packages/agent_observer/lib` を追加し、`stdout` 直接参照 0 件を保証。
  - `E3-4`: `agent_workbench` の禁止依存・禁止 import に `agent_observer` を追加。
  - `E3-6`:
    - `ring1Packages = ['agent_kanban', 'agent_shared_board', 'agent_observer']`
    - Check 1（コア 5 + `agent_workbench` の `pubspec.yaml`）に `agent_observer` 追加。
    - Check 3（コア 5 の `lib/` 禁止 import/シンボル/ワイヤリテラル）に `agent_observer`, `ObserverSystemService`, `ObserverAggregator`, `ObserverRpc`, `_fm_agent_os/observer/`, `svc:observer` を追加。
    - Check 4: `agent_kanban` ⇄ `agent_shared_board` ⇄ `agent_observer` の相互 `pubspec.yaml` 依存・`lib/` `package:` import **0 件** を検証。
  - `E3-7`: `ObserverSystemService` を追加し、Manifest 契約（`serviceId` 形式、メタデータ非空、JSON ラウンドトリップ、コマンド 0 件で `direct == 0` / `discoverable == 0`）を検証。

D-2412: ワークスペース／ビルド更新（pubspec.yaml / mise.toml）と As-Built 文書同期
- ルート `pubspec.yaml`: `workspace:` に `- packages/agent_observer` を追加。
- `packages/agent_acp/pubspec.yaml`: `dependencies:` に `agent_observer`（`path: ../agent_observer` または workspace 解決）を追加。
- `mise.toml`:
  - `pub:get`, `analyze`, `test` の説明文を 10 パッケージへ更新。
  - `build:daemon` と `build:cli` の `sources` に `"packages/agent_observer/**/*.dart"` を追加。
  - `test` タスクの実行対象に `packages/agent_observer/test` を追加。
- As-Built 文書同期（`REQ-08`）:
  - `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md` を 10 パッケージ・コア 45 syscall・`SystemEventBus`（Plane 3）・`Observer`（`hidden`・ツール 0 件・RPC・`/observer`・`--disable-service observer`）に一致させる（未実装の Step 4 は予定として区別）。

---

## 4. 確認手順（`REQ-04`〜`REQ-08`）

| 対象 REQ | 確認箇所・コマンド | 確認する期待結果 | 区分 |
| :--- | :--- | :--- | :---: |
| `REQ-04` | `dart test packages/agent_observer/test/observer_system_service_test.dart` | 1) セッション／ペルソナ／サービス別トークン・KV キャッシュ・ページング集計が一致。<br/>2) `syscallTotal == 0` で `invalidArgsRate == 0.0`（ゼロ除算なし）。<br/>3) 連続 3 回／ウィンドウ内 5 回で反復警告が発火し、上限超過で FIFO 退避。<br/>4) `kanban.*` / `shared_board.*` 件数計上。<br/>5) `mountWith(core:)` のみ動作、`dispose()` 後購読解除。<br/>6) RPC summary/reset が JSON ラウンドトリップ。 | `E1` |
| `REQ-04` | `dart test packages/agent_acp/test/observer_integration_test.dart packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart` | 1) 既定/`full` でマウントされ `commands` 0 件・Segment 0 トークン増分 0（`context inspect` でも `observer` の `estimatedToolSchemaTokens == 0` / `estimatedServiceIndexTokens == 0` / `estimatedSegment0Tokens == 0`）。<br/>2) `_fm_agent_os/status` の `serviceStatus.observer` に集計反映。<br/>3) `--disable-service observer` で既存サービス無影響・`_fm_agent_os/observer/summary` が `-32601` Fail-Closed。<br/>4) 既存プロファイル・4 構成マトリクス・トークン診断テストが全件合格。 | `E1` |
| `REQ-04` | ビルド済み `agent_os_daemon.exe` + `acp_cli_client.exe` 観測 | `_fm_agent_os/status`、`observer` RPC、`/observer` 診断出力が正常表示される。 | `E2` |
| `REQ-05` | `dart test packages/agent_observer/test/exposure_benchmark_analyzer_test.dart` | 決定論的 `llm_io.jsonl` / `syscalls.jsonl` fixture から指標・差分が正確に算出される（分母 0 安全含む）。 | `E1` |
| `REQ-05` | `docs/cheatsheet/ring1_tool_exposure_benchmarks.md` ＆ `index.md` 照合 | 手順・指標・実測結果（`E2`）または `EX`（理由・代替検証・残リスク・再開条件）が記録され、根拠なき Tier 変更がない。 | `E3`（条件付き `E2`/`EX`） |
| `REQ-06` | `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` | `E3-1`（10 pkg）, `E3-3`（`stdout` 純粋性）, `E3-4`, `E3-6`（コア 5 非依存＋3 Ring 1 相互 import 0）, `E3-7`（`ObserverSystemService`）すべて合格。 | `E1`, `E3` |
| `REQ-07` | `mise run build` ＆ `mise run check` | 3 `.exe` 生成成功、`web:check`・全 10 pkg `dart analyze` 0 エラー/警告・全 10 pkg `dart test` 合格。 | `E1` |
| `REQ-07` | `dart` / `mise` 除外クリーン `PATH` 起動観測 | 3 `.exe --help`、`agent_os_daemon.exe` NDJSON 純粋性、`acp_cli_client.exe context inspect` ゼロ HTTP、`acp_kanban_app.exe` `KANBAN_READY` 往復すべて合格。 | `E1`, `E2` |
| `REQ-08` | `docs/{service_architect,architect,ref_kernel,ref_cli}.md` 突合 | 実装・テスト・CLI 出力と矛盾なく同期され、Step 4 は未実装予定として区別。 | `E3` |
