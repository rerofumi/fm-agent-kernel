# 40. 実装仕様書 — 全体構造・マップ（40_specification.md）

- **プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`
- **プロセス区分**: `Full`
- **基準ソース版**: Git `HEAD` `cfbaba5`（9 パッケージ・コア 45 syscall・`kAcpSyscallCatalog` 44）
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`〜`REQ-08`
- **設計項目 ID 範囲**: `D-2401`〜`D-2412`（前プラン `D-23xx` と非重複）
- **関連文書**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [docs/service_architect.md](../service_architect.md) / [03_ring1_inprocess_design_and_operations.md](../plan_20261220_ring1_service_architect/03_ring1_inprocess_design_and_operations.md)

---

## 1. 分割設計書マップ

本書は全体の構造・境界・設計項目 ID マップ・優先順位／失効規約・採用理由を定め、詳細は以下の 2 ファイルへ分割する。

| 文書 | 担当 REQ | 含まれる設計項目 ID | 主な内容 |
| :--- | :--- | :--- | :--- |
| [42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) | `REQ-01`, `REQ-02`, `REQ-03` | `D-2401`〜`D-2406` | `SystemEventBus` / `ScopedEventBus` / `ServiceHostCore.eventBus`、`EventBusAuditLogSink`、`kernel.turn.completed`、`AcpServer` → 全セッション共有配線、`kanban.*` / `shared_board.*` 配信、確認手順 |
| [42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) | `REQ-04`〜`REQ-08` | `D-2407`〜`D-2412` | `packages/agent_observer`、`ObserverAggregator`、RPC / `serviceStatus.observer` / CLI 診断 / 着脱、露出比較計測ロジック＆`docs/cheatsheet/`、`E3-1`/`E3-6`/`E3-7`、`pubspec.yaml`/`mise.toml`、As-Built 同期、確認手順 |

---

## 2. 全体アーキテクチャ（Plane 3 `SystemEventBus` ＋ 10 パッケージ構成）

```mermaid
flowchart TD
  subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ・Ring 0 差分 0 行）"]
    kernel["agent_kernel<br/>AuditLogSink / AuditLogger<br/>(編集禁止・45 syscall 維持)"]
    runtime["agent_runtime<br/>SystemEventBus / ScopedEventBus<br/>EventBusAuditLogSink<br/>ProcessRunner.onTurnCompleted"]
  end

  subgraph Ring1["Ring 1 System Services（相互 import ゼロ・E3-6 強制）"]
    kanban["agent_kanban<br/>kanban.* 発行"]
    sboard["agent_shared_board<br/>shared_board.* 発行"]
    observer["agent_observer (新規)<br/>hidden / LLM ツール 0 件<br/>kernel.* / kanban.* / shared_board.* 購読"]
  end

  subgraph Root["Composition Root"]
    acp["agent_acp<br/>AcpRuntimeContainer (単一 SystemEventBus)<br/>AcpServer (_ScopedSystemServiceHost)<br/>ServiceProfile.full / cli observer"]
  end

  runtime --> kernel
  kanban --> runtime
  sboard --> runtime
  observer --> runtime
  acp --> runtime
  acp --> kanban
  acp --> sboard
  acp --> observer
```

---

## 3. 設計項目 ID と `REQ` の対応表

| 設計ID | 概要 | 対応 REQ | 定義文書 |
| :--- | :--- | :--- | :--- |
| `[D-2401]` | `SystemEvent` / `SystemEventSubscription` / `SystemEventBus` データ契約・JSON 互換検証・所有権強制・FIFO 配信・例外隔離 | `REQ-01` | `42_spec_eventbus_and_publishers.md` |
| `[D-2402]` | `ScopedEventBus` と `ServiceHostCore.eventBus` 統合・`_ScopedSystemServiceHost` による所有権の構造的強制 | `REQ-01` | `42_spec_eventbus_and_publishers.md` |
| `[D-2403]` | `EventBusAuditLogSink`（`AuditLogSink` ラッパー）による `kernel.syscall.audited` / `kernel.llm.io` 配信と Ring 0 無変更 | `REQ-02` | `42_spec_eventbus_and_publishers.md` |
| `[D-2404]` | `LeadAgent.onTurnCompleted` からの `kernel.turn.completed` 配信と `AcpServer` → 全セッション共有配線 | `REQ-02` | `42_spec_eventbus_and_publishers.md` |
| `[D-2405]` | `KanbanSystemService._forwardBoardEvent` からの `kanban.*` 配信（persistence-before-emit・ACP 互換） | `REQ-03` | `42_spec_eventbus_and_publishers.md` |
| `[D-2406]` | `SharedBoardSystemService._emitEvent` からの `shared_board.*` 配信（persistence-before-emit・ACP 互換） | `REQ-03` | `42_spec_eventbus_and_publishers.md` |
| `[D-2407]` | `packages/agent_observer` 新設・`ObserverSystemService` Manifest（`hidden`・コマンド 0 件・最小権限 `mountWith(core:)`） | `REQ-04` | `42_spec_observer_and_benchmarks.md` |
| `[D-2408]` | `ObserverAggregator` リアルタイム集計（トークン・KV キャッシュ・ページング・`INVALID_ARGS` 率・反復兆候・イベント件数）と上限ポリシー | `REQ-04` | `42_spec_observer_and_benchmarks.md` |
| `[D-2409]` | `_fm_agent_os/observer/*` RPC・`serviceStatus.observer`・`acp_cli_client` 診断・`ServiceProfile.full` 着脱 | `REQ-04` | `42_spec_observer_and_benchmarks.md` |
| `[D-2410]` | `direct` vs `discoverable` 比較指標の決定論的集計ロジックと `docs/cheatsheet/` 定着・実測境界（`EX`） | `REQ-05` | `42_spec_observer_and_benchmarks.md` |
| `[D-2411]` | `stage3_architecture_and_purity_test.dart`（`E3-1` 10 pkg / `E3-3` / `E3-4` / `E3-6` 3 Ring 1 相互非依存 / `E3-7`） | `REQ-06` | `42_spec_observer_and_benchmarks.md` |
| `[D-2412]` | ルート `pubspec.yaml` / `mise.toml` 10 パッケージ対応・3 `.exe` 検証・As-Built 現行文書同期 | `REQ-07`, `REQ-08` | `42_spec_observer_and_benchmarks.md` |

---

## 4. 競合優先順位・副作用境界・状態失効の一元規約

| 規約 | 内容 |
| :--- | :--- |
| **所有権と発行権限** | `kernel.*` は `SystemEventBus.publishKernel`（`agent_runtime` / `AcpServer` 内部保持）のみが発行可能。`<serviceId>.*` は `AcpServer` が `_ScopedSystemServiceHost` 経由で注入する `ScopedEventBus(sourceServiceId: service.serviceId)` からのみ発行可能。`publish(topic, payload)` は `sourceServiceId` 引数を持たないため他サービスや `kernel.*` のなりすましは構造的に不可能。 |
| **副作用の許容境界** | 1) **監査ログ**: `EventBusAuditLogSink` は `delegate.appendRecord(...)`（ファイル永続化）を先に `await` し、その後に `SystemEventBus` へ配信する。バス配信例外はファイル書き込みを失敗させない。<br/>2) **Kanban / SharedBoard**: 既存どおり永続化完了＋mutex（`_cardMutex` / `_boardMutex`）解放後に ACP 通知および `SystemEventBus` 配信を行う。<br/>3) **購読者例外**: 購読者コールバックごとに `try/catch` で隔離し、`stderr.writeln` へ記録（`stdout` 汚染ゼロ）。 |
| **サービス起動優先順位** | 既存の `AcpServer` 解決規則を維持する：`AcpServerConfig.services != null` ＞ `config.enabledServiceIds != null`（`--profile`＋`--enable-service`/`--disable-service` 後勝ち＋`enableKanban: false`）＞ 既定（`kanban`, `shared_board`, `observer` ＋ `extraServices`）。 |
| **状態失効条件と失効後動作** | 1) **`SystemEventSubscription.cancel()`**: 以後の配信対象から除外。配信ループ中はスナップショット反復のため次回配信から反映。<br/>2) **`ScopedEventBus.dispose()`**: 当該サービスが登録した全購読を解除し、以後の `publish` は `false` を返却（または無視）、`subscribe` は即キャンセル済みの no-op subscription を返す。他サービスやバス本体は影響を受けない。<br/>3) **`SystemEventBus.dispose()`**: 全購読解除・内部マップ破棄。以後の `publish` は no-op、`subscribe` は no-op subscription を返す。<br/>4) **`ObserverSystemService.dispose()`**: `_disposed = true` を設定し `ScopedEventBus.dispose()` を呼ぶ。冪等。<br/>5) **`_fm_agent_os/observer/*`（非マウント時）**: ルート未登録のため JSON-RPC `-32601`（Method not found）で Fail-Closed 拒否。 |

---

## 5. 変更ファイル一覧（計画時点）

### 5.1 新規作成
- `packages/agent_runtime/lib/src/services/system_event_bus.dart`（`[D-2401]`, `[D-2402]`）
- `packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart`（`[D-2403]`）
- `packages/agent_runtime/test/system_event_bus_test.dart`（`REQ-01`）
- `packages/agent_runtime/test/event_bus_core_publishers_test.dart`（`REQ-02`）
- `packages/agent_observer/pubspec.yaml`（`[D-2407]`）
- `packages/agent_observer/lib/agent_observer.dart`
- `packages/agent_observer/lib/src/observer_system_service.dart`
- `packages/agent_observer/lib/src/observer_aggregator.dart`
- `packages/agent_observer/lib/src/observer_rpc_handlers.dart`
- `packages/agent_observer/lib/src/exposure_benchmark_analyzer.dart`（`[D-2410]`）
- `packages/agent_observer/test/observer_system_service_test.dart`
- `packages/agent_observer/test/exposure_benchmark_analyzer_test.dart`
- `packages/agent_acp/test/observer_integration_test.dart`
- `docs/cheatsheet/ring1_tool_exposure_benchmarks.md`（`[D-2410]`）

### 5.2 既存編集
- `packages/agent_runtime/lib/src/services/system_service.dart`（`ServiceHostCore.eventBus` 追加）
- `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`（`KernelBootstrapConfig.eventBus` 追加・`copyWith` / `deriveChildSession` 伝播）
- `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`（`EventBusAuditLogSink` ラップ）
- `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`onTurnCompleted` 配線）
- `packages/agent_runtime/lib/agent_runtime.dart`（export 追加）
- `packages/agent_kanban/lib/src/kanban_system_service.dart`（`_forwardBoardEvent` 配信）
- `packages/agent_shared_board/lib/src/shared_board_system_service.dart`（`_emitEvent` 配信）
- `packages/agent_acp/pubspec.yaml`（`agent_observer` 依存追加）
- `packages/agent_acp/lib/src/server/service_profile_resolver.dart`（`observer` 登録）
- `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpServerConfig.eventBus` 任意注入追加）
- `packages/agent_acp/lib/src/server/acp_runtime_container.dart`（単一 `SystemEventBus` 所有・解放）
- `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`（全セッションへの `eventBus` 伝播）
- `packages/agent_acp/lib/src/server/session_process_rpc_handlers.dart`（`serviceStatus` 名前空間マージの互換維持確認・必要時対応）
- `packages/agent_acp/lib/src/acp_server.dart`（`_ScopedSystemServiceHost`・`observer` マウント）
- `packages/agent_acp/lib/src/cli/acp_cli_runner.dart` / `cli_slash_commands.dart` / `context_inspect_subcommand.dart` / 診断コマンド（`observer` 診断参照・`context inspect` での `ObserverSystemService()` 条件マウント）
- `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`, `E3-3`, `E3-4`, `E3-6`, `E3-7`）
- `packages/agent_acp/test/service_profile_resolver_test.dart`（`ServiceProfile.full` 既定・`--profile=full`・`--no-kanban`→`--enable-service kanban` の期待値に `'observer'` を追従）
- `packages/agent_acp/test/four_config_matrix_test.dart`（`full` 構成等の `expectedMounted` に `'observer'` を追従）
- `packages/agent_acp/test/context_inspect_tokens_test.dart`（`full` の `mountedServices` 件数 3・ID 一覧に `'observer'` を追従し、`observer` の `estimatedToolSchemaTokens == 0` / `estimatedServiceIndexTokens == 0` / `estimatedSegment0Tokens == 0` を検証）
- `pubspec.yaml` / `mise.toml`（10 パッケージ対応）
- `docs/cheatsheet/index.md`
- `docs/{service_architect,architect,ref_kernel,ref_cli}.md`（As-Built 同期）

### 5.3 編集禁止（厳守）
- **`packages/agent_kernel/**`**（基準 `cfbaba5` から差分 **0 行**、`REQ-02`）

---

## 6. 主要な採用理由と見送り案

| 論点 | 採用案 | 見送り案と理由 |
| :--- | :--- | :--- |
| サービス別トピック所有権の強制 | `ScopedEventBus` を `_ScopedSystemServiceHost` 経由でサービスごとに注入し、`publish(topic, payload)` に `sourceServiceId` 引数を持たせない | `publish(sourceServiceId:, topic:, payload:)` 案: 共有 `ServiceHostCore` 上では任意サービスが他サービス ID を詐称できるため不採用。 |
| `AuditLogSink` ラップ順序 | `delegate.appendRecord`（永続化）完了後に `SystemEventBus` 配信 | 配信先行案: 永続化失敗した監査レコードが `Observer` に事実として記録されるため不採用。 |
| `_fm_agent_os/status` への寄与 | `{'serviceStatus': {'observer': summary}}` で名前空間分離 | トップレベル直置き案: 将来の他サービスとキー衝突する恐れがあり、`03_ring1_inprocess_design_and_operations.md` §6.5 に反するため不採用。 |
| `Observer` パッケージ配置 | 独立パッケージ `packages/agent_observer`（10 pkg 構成） | `agent_runtime` 内蔵案: 「Ring 1 サービスを `E3-6` で相互非依存・着脱可能にする」という Step 3 の実証目的に反するため不採用。 |
| 反復呼び出し兆候検出 | スライディングウィンドウ（直近 N 呼び出し）＋`(sessionId, normalizedToolKey, argsHash)` の連続／高頻度検出（有界メモリ） | 全履歴無制限保持案: 長時間デーモン稼働でメモリが無制限増大するため不採用。 |

---

## 7. 未解決事項

- 実 LLM（ローカル Ollama / クラウド API）の稼働・認証状態は実行環境に依存するため、実測値そのものは計画時点で確定しない（`[D-2410]` で決定論的検証と `EX` 境界を明記）。それ以外の設計上の未決事項は**なし**。
