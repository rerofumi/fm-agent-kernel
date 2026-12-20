# 42. 分割仕様書 — `SystemEventBus`・コアイベント・既存 Ring 1 配信（`REQ-01`〜`REQ-03`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: `REQ-01`, `REQ-02`, `REQ-03`
- **基準ソース版**: Git `HEAD` `cfbaba5`

---

## 1. `SystemEventBus` と `ServiceHostCore` 統合（`REQ-01`）

D-2401: SystemEventBus と JSON 互換・所有権・隔離契約
- **配置**: `packages/agent_runtime/lib/src/services/system_event_bus.dart`（`packages/agent_runtime/lib/agent_runtime.dart` から export）
- **型定義**:
  - `final class SystemEvent`:
    - `final String topic;`（例: `'kernel.syscall.audited'`, `'kanban.card_completed'`, `'shared_board.board_updated'`）
    - `final String sourceServiceId;`（`'kernel'` または `^[a-z][a-z0-9_]{1,31}$`）
    - `final DateTime timestamp;`（UTC 正規化済み）
    - `final Map<String, dynamic> payload;`（深く不変化または JSON 互換検証済みコピー）
    - `Map<String, dynamic> toJson()` — `{ 'topic', 'sourceServiceId', 'timestamp': timestamp.toUtc().toIso8601String(), 'payload' }`
  - `typedef SystemEventHandler = void Function(SystemEvent event);`
  - `abstract interface class SystemEventSubscription`:
    - `bool get isCancelled;`
    - `void cancel();`（冪等）
  - `abstract interface class SystemEventPort`:（サービス／利用側向け共通面）
    - `String get sourceServiceId;`
    - `bool get isDisposed;`
    - `bool publish(String topic, Map<String, dynamic> payload);`（所有権違反・非 JSON 互換は `ArgumentError` / `StateError` で即時拒否。`dispose()` 後は `false` を返して no-op）
    - `SystemEventSubscription subscribe(String topicOrPrefix, SystemEventHandler handler);`
  - `final class SystemEventBus`:
    - コンストラクタ: `SystemEventBus({DateTime Function()? clock, void Function(String message)? onSubscriberError})`（既定 `onSubscriberError`: `(msg) => stderr.writeln(msg)` — **`stdout` 出力禁止**）
    - `static final RegExp topicPattern = RegExp(r'^[a-z][a-z0-9_]{1,31}(\.[a-z0-9_]+)+$');`
    - `static final RegExp serviceIdPattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');`
    - `bool publishKernel(String topic, Map<String, dynamic> payload)` — `sourceServiceId: 'kernel'` 固定、`topic.startsWith('kernel.')` 必須。
    - `ScopedEventBus scopeFor(String serviceId)` — `serviceId == 'kernel'` は `ArgumentError` で拒否し、Ring 1 サービスからの `'kernel.*'` なりすまし発行を防止。
    - `SystemEventSubscription subscribe(String pattern, SystemEventHandler handler)`
    - `Future<void> dispose()` — 冪等。全購読を解除し内部リストをクリア。
- **トピックパターン一致規則**:
  - 完全一致: `'kernel.turn.completed'`
  - 接頭辞ワイルドカード: `'kernel.*'`, `'kanban.*'`, `'shared_board.*'`, `'*'`（全トピック）
  - 不正なパターン（空文字、`'kanban.'` 等）は `ArgumentError`。
- **JSON 互換検証**:
  - `payload` を再帰検証し、`null` / `bool` / `String` / `int` / 有限 `double`（`NaN`・`Infinity` 拒否） / `List` / `Map<String, dynamic>`（文字列キーのみ）以外が混入した場合は `ArgumentError` を送出する（クロージャ・任意クラスインスタンス・非有限数値を遮断）。
  - 配信前に `jsonDecode(jsonEncode(payload))` と等価な独立コピー（または再帰クローン）を作成し、ある購読者による `payload` 書き換えが他購読者や発行元に波及しないようにする。
- **配信順序・例外隔離・再入安全**:
  - 同一トピック内の配信は **登録順かつ発行順（同期 FIFO）**。
  - 配信開始時に一致する購読者リストをスナップショット（`List.of(...)`）して反復する。配信途中で `sub.cancel()` が呼ばれた場合、既に開始した反復ではキャンセル済みフラグをチェックして呼び出しをスキップし、例外なく完了する。
  - 各購読者呼び出しを個別の `try { handler(event); } on Object catch (error, stack)` で囲み、失敗時は `onSubscriberError('[system_event_bus] subscriber error on "$topic": $error')` のみを `stderr` へ記録し、発行元処理と後続購読者を継続させる。

D-2402: ServiceHostCore.eventBus と ScopedEventBus（サービス単位所有権強制）
- **`ScopedEventBus implements SystemEventPort`**:
  - `final SystemEventBus _bus;`、`final String sourceServiceId;`
  - 自身が作成した `SystemEventSubscription` を `Set<_BusSubscription>` に保持する。
  - `publish(String topic, Map<String, dynamic> payload)`:
    - `_disposed || _bus.isDisposed` なら `false` を返す。
    - `!topic.startsWith('$sourceServiceId.')` なら `ArgumentError` を送出（他サービス・`kernel.*` 発行拒否）。
    - `_bus._publishInternal(sourceServiceId: sourceServiceId, topic: topic, payload: payload)` を呼ぶ。
  - `subscribe(String pattern, SystemEventHandler handler)`:
    - `_disposed || _bus.isDisposed` なら既にキャンセル済みの no-op subscription を返す。
    - 購読ハンドルを自身の管理集合に登録し、バスへ委譲する。
  - `dispose()`: 冪等。自身が登録した全購読を `cancel()` し、`_disposed = true` とする（**`_bus` 本体は dispose しない**）。
- **`ServiceHostCore` 拡張**（`packages/agent_runtime/lib/src/services/system_service.dart`）:
  - `SystemEventPort get eventBus;` を追加する（既存 5 メンバーは不変）。
- **`AcpServer` での所有権強制**（`packages/agent_acp/lib/src/acp_server.dart`）:
  - `AcpServer` 自身は `AcpServer.eventBus` として `_container.eventBus.scopeFor('acp_host')`（互換用・通常非公開）を返す。
  - マウントループ（`for (final service in _serviceRegistry.mountOrderServices)`）では、サービスごとに `_eventBusScopes[service.serviceId] = _container.eventBus.scopeFor(service.serviceId)` を生成し、private ラッパー **`_ScopedSystemServiceHost implements SystemServiceHost`**（`eventBus` のみそのサービス専用の `ScopedEventBus` を返し、他メンバーはすべて `AcpServer` へ委譲）を `service.onMount(scopedHost)` へ渡す。
  - これにより `SystemService.onMount(SystemServiceHost)` のシグネチャ破壊なしで、サービス単位のトピック所有権と `dispose()` 時の購読一括解除を構造的に保証する。
  - 既存の単体テスト用モック `SystemServiceHost` は、`eventBus` getter にテスト用 `SystemEventBus().scopeFor('test')` 等を返すだけで適合できる。

---

## 2. コアイベント配信と Ring 0 無変更（`REQ-02`）

**絶対制約**: `packages/agent_kernel/` は基準 commit `cfbaba5` から **1 行も編集しない**（`SyscallCatalog.coreEntries` 45 / `kAcpSyscallCatalog` 44 不変）。

D-2403: EventBusAuditLogSink による syscall 監査・LLM I/O 統計配信（Ring 0 無変更）
- 現行 `packages/agent_kernel/lib/src/audit_logger.dart` の実契約:
  - `abstract interface class AuditLogSink`:
    - `Future<void> appendRecord({required String sessionId, required String fileName, required String encodedJsonLine});`
    - `Future<void> flush();`
  - `AuditLogger.logSyscall(SyscallAuditRecord)` および `AuditLogger.logLlmIo(LlmIoAuditRecord)` は、`personaId` / `targetWorkspaceDir` を補完し、**`redactor.redactJson(json)` 適用済み**の JSON 文字列を `fileName`（`'syscalls.jsonl'` または `'llm_io.jsonl'`）とともに `sink.appendRecord(...)` へ渡す。
- **新規配置**: `packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart`
  - `final class EventBusAuditLogSink implements AuditLogSink`
  - コンストラクタ:
    - `required AuditLogSink delegate`（本番では `FileAuditLogSink(workspaceHostRoot: stateRootDir)`）
    - `required SystemEventBus eventBus`
    - `String? defaultPersonaId`
    - `void Function(String message)? onEmitError`（既定 `stderr.writeln`）
  - `appendRecord(...)` の処理順（persistence-before-emit・失敗分離）:
    1. `await delegate.appendRecord(sessionId: sessionId, fileName: fileName, encodedJsonLine: encodedJsonLine);`（**先に永続化**。失敗時はそのまま例外を呼び出し元へ伝播し、イベントは発行しない）
    2. `delegate` 成功後、`try/catch` 内で `encodedJsonLine` を `jsonDecode` して以下を `eventBus.publishKernel(...)` へ配信する（デコードや配信の失敗は `onEmitError` 経由で `stderr` へ記録し、`appendRecord` の成功を覆さない）。
  - **配信トピックとペイロード項目**（`SyscallAuditRecord.toJson()` / `LlmIoAuditRecord.toJson()` の実在フィールドのみ使用）:
    - `fileName == AuditLogger.syscallsFileName` → トピック **`'kernel.syscall.audited'`**:
      - `sessionId`, `personaId`（レコード値または `defaultPersonaId`）, `pid`, `ring`, `syscallName`, `serviceId`, `serviceCommand`, `invokedViaAlias`, `decision`, `ok`, `errorCode`, `errorReason`, `durationMs`, `truncated`, `timestamp`
    - `fileName == AuditLogger.llmIoFileName` → トピック **`'kernel.llm.io'`**:
      - `sessionId`, `personaId`（レコード値または `defaultPersonaId`）, `turnIndex`, `provider`, `model`, `ok`, `errorCode`, `promptTokens`, `completionTokens`, `totalTokens`, `cachedTokens`, `cacheWriteTokens`, `cacheHitRate`, `durationMs`, `toolCallsCount`, `effectiveWindowTokens`, `evictedPagesInStep`, `residentCleanPages`, `evictedCleanPages`, `stalePagesCount`, `swappedDirtyPagesInStep`, `swappedDirtyPagesTotal`, `swappedTurnGroupsInStep`, `cacheMissWarning`, `timestamp`
    - 上記以外の `fileName`: `delegate.appendRecord` のみ通し、イベント配信は行わない。
  - **秘密情報保護**: `EventBusAuditLogSink` は `AuditLogger` が `SecretRedactor.redactJson` を適用した後の `encodedJsonLine` のみを受け取るため、生 API キー等の秘密情報がイベントへ漏洩しない。
- **`BootstrapDriverWiring.wire`**（`packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`）:
  - `final fileSink = FileAuditLogSink(workspaceHostRoot: stateRootDir);`
  - `final effectiveSink = config.eventBus != null ? EventBusAuditLogSink(delegate: fileSink, eventBus: config.eventBus!, defaultPersonaId: roots.isBotMode ? roots.personaId : null) : fileSink;`
  - 既存の `AuditLogger(..., sink: effectiveSink)` へ渡す。

D-2404: onTurnCompleted による kernel.turn.completed 配信と全セッション共有配線
- **`KernelBootstrap.create`**（`packages/agent_runtime/lib/src/kernel_bootstrap.dart` L602）:
  - 既存の `onTurnCompleted: (result) { bootstrap._lastTurnEndedAt = effectiveClock(); ... }` に以下を追加する（`result` は実在型 `AgentTurnResult`）。
  - `config.eventBus != null` の場合、トピック **`'kernel.turn.completed'`** を `publishKernel` で配信する（`try/catch` で `stderr` 記録）。
  - ペイロード（`AgentTurnResult` の実在フィールドのみ使用）:
    - `sessionId`: `bootstrap.sessionId`
    - `personaId`: `roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a'`
    - `turnIndex`: `result.turnIndex`
    - `ok`: `result.ok`
    - `model`: `result.model?.canonicalId`
    - `steps`: `result.steps`
    - `toolCallsExecuted`: `result.toolCallsExecuted`
    - `stopReason`: `result.stopReason.wireValue`
    - `suppressedPass`: `result.suppressedPass`
    - `errorCode`: `result.error?.code`
    - `usage`: `result.usage?.toJson()`（存在時のみ）
- **単一 `SystemEventBus` の全セッション共有配線経路（実コード追跡）**:
  1. `AcpServerConfig`（`acp_rpc_params.dart`）に任意フィールド `final SystemEventBus? eventBus;` を追加（テスト注入可）。
  2. `AcpRuntimeContainer`（`acp_runtime_container.dart`）が `eventBus = config.eventBus ?? SystemEventBus(clock: config.clock)` を保持し、`dispose()` の末尾で `_ownsEventBus` が `true` の場合のみ `await eventBus.dispose()` する。
  3. `AcpBootstrapWiring.customizeBootstrapConfig(...)`（`acp_bootstrap_wiring.dart` L285）が `eventBus: base.eventBus ?? _container.eventBus` を渡す。これにより `openOrRestoreWithAcpWiring` / `defaultCustomizeBootstrapConfig` / リロードのすべてで共有される。
  4. `AcpBootstrapWiring.customizeDecompositionBootstrapConfig(...)`（L83）も `eventBus: base.eventBus ?? _container.eventBus` を渡す。
  5. `KernelBootstrapConfig`（`bootstrap_config.dart`）に `final SystemEventBus? eventBus;` を追加し、`copyWith` および `deriveChildSession`（`personaConsult`, `retrospective`, `autonomousTaskExecution`, `rehydratedActor`）でそのまま引き継ぐ。

---

## 3. 既存 Ring 1（`kanban` / `shared_board`）主要イベント配信（`REQ-03`）

D-2405: KanbanSystemService の kanban.* イベント配信
- **発生元**: `packages/agent_kanban/lib/src/kanban_system_service.dart` `_forwardBoardEvent(BoardEvent event)`（永続化完了＋`_cardMutex` 解放後の既存経路）。
- **ACP 通知互換**: 既存の `_host.sendNotification(KanbanRpcNotifications.boardEvent, payload)` をそのまま維持する。
- **EventBus 配信**:
  - 既存ガード `if (_disposed || !_mounted || _host.isDisposed) return;` を通過後に配信する（`dispose()` 後抑止）。
  - トピック名: **`'kanban.${event.kind.wireValue}'`**（`BoardEventKind` の 17 種：`kanban.card_created`, `kanban.card_updated`, `kanban.cards_reordered`, `kanban.card_transitioned`, `kanban.card_deleted`, `kanban.card_run_started`, `kanban.card_run_finished`, `kanban.card_review_started`, `kanban.card_review_finished`, `kanban.card_review_attention_required`, `kanban.card_input_requested`, `kanban.card_budget_exceeded`, `kanban.card_integration_started`, `kanban.card_integrated`, `kanban.card_integration_failed`, `kanban.card_workspace_archived`, `kanban.plan_squashed`）。
  - ペイロード: 既存 `_forwardBoardEvent` が構築した JSON 互換 `payload`（`event.toJson()` ＋ `state` ＋ `message`）。
  - 呼び出し: `_host.eventBus.publish('kanban.${event.kind.wireValue}', payload)`（`_ScopedSystemServiceHost` により `sourceServiceId: 'kanban'` に固定）。
  - `agent_kanban` は `agent_observer` を一切参照しない。

D-2406: SharedBoardSystemService の shared_board.* イベント配信
- **発生元**: `packages/agent_shared_board/lib/src/shared_board_system_service.dart` `_emitEvent(SharedBoardEvent event)`（永続化完了＋`_boardMutex` 解放後の既存経路）。
- **ACP 通知互換**: 既存の `_core.sendNotification(AcpNotifications.sharedBoardEvent, event.toJson())` をそのまま維持する。
- **EventBus 配信**:
  - 既存ガード `if (_disposed || !_mounted || _core.isDisposed) return;` を通過後に配信する（`dispose()` 後抑止）。
  - トピック名: **`'shared_board.${event.kind.wireValue}'`**（`SharedBoardEventKind` の 5 種：`shared_board.board_created`, `shared_board.board_updated`, `shared_board.board_cleared`, `shared_board.board_activated`, `shared_board.board_deleted`）。
  - ペイロード: `event.toJson()`（`eventKind`, `agentHomeDir`, `activeBoardId`, `board`, `actorType`, `actorId`, `timestampUtc`）。
  - 呼び出し: `_core.eventBus.publish('shared_board.${event.kind.wireValue}', event.toJson())`。
  - `agent_shared_board` は `agent_observer` を一切参照しない。

---

## 4. 確認手順（`REQ-01`〜`REQ-03`）

| 対象 REQ | 確認箇所・コマンド | 確認する期待結果 | 区分 |
| :--- | :--- | :--- | :---: |
| `REQ-01` | `dart test packages/agent_runtime/test/system_event_bus_test.dart` | 1) JSON 互換値成功・`NaN`/`Infinity`/任意オブジェクト/関数が `ArgumentError`。<br/>2) `scopeFor('kanban')` から `kernel.*` や `shared_board.*` 発行が拒否され、`scopeFor('kernel')` が拒否される。<br/>3) 同一トピック FIFO 順序一致。<br/>4) 購読者 1 が例外を送出しても `stderr` 記録のみで発行元・購読者 2 に到達し、`stdout` 出力 0。<br/>5) 配信中 `cancel()` で例外なく安全に反復完了し、次回以降不達。<br/>6) `ScopedEventBus.dispose()` が自サービス購読のみ解除し、バス全体や他サービス購読は生存。<br/>7) `SystemEventBus.dispose()` 後の `publish` が no-op、`subscribe` が no-op。 | `E1` |
| `REQ-02` | `dart test packages/agent_runtime/test/event_bus_core_publishers_test.dart` | 1) `EventBusAuditLogSink` が `delegate` 書込後に `kernel.syscall.audited` / `kernel.llm.io` を配信。<br/>2) `delegate` 失敗時は例外伝播しイベント不配信。<br/>3) 購読者例外が `appendRecord` の成功を覆さない。<br/>4) `SecretRedactor` 適用により生シークレットがイベントへ出ない。<br/>5) `LeadAgent.onTurnCompleted` 経由で `kernel.turn.completed` 配信。 | `E1` |
| `REQ-02` | `git diff cfbaba5 -- packages/agent_kernel/` ＆ `coreEntries == 45` / `kAcpSyscallCatalog == 44` | 差分出力が空（0 行）、コア syscall 数が不変。 | `E1`, `E3` |
| `REQ-03` | `packages/agent_kanban/test/` ＆ `packages/agent_shared_board/test/` 既存＋追加テスト | 1) 永続化完了後に `kanban.*` / `shared_board.*` と ACP 通知の双方が届く。<br/>2) `dispose()` 後はイベント抑止。<br/>3) `observer` 非マウントで全回帰が 100% 通過。 | `E1` |
