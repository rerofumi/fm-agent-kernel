# 42. 分割仕様書 — 汎用バックグラウンドジョブ基盤＆`SystemEventBus` 疎結合化（`REQ-01`, `REQ-02`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: `REQ-01`, `REQ-02`
- **設計項目 ID**: `D-2501`〜`D-2506`
- **基準ソース版**: Git `HEAD` `63c66d6`

---

## 1. 汎用永続バックグラウンドジョブ基盤（`REQ-01`）

D-2501: 汎用永続ジョブ記述子（`schemaVersion: 2`）と `schemaVersion: 1` ロスレス後方互換・`BackgroundJobStore`
- **配置**: `packages/agent_drivers/lib/src/jobs/background_job_store.dart`（`packages/agent_drivers/lib/agent_drivers.dart` から継続 export）
- **撤去する成長専用型**:
  - `enum BackgroundJobKind`（`retrospective`, `memory_consolidate`, `telemetry_only`）を `agent_drivers` から完全削除する（成長固有種別定数は `agent_growth` の `GrowthJobTypes` へ移設［`[D-2507]`］）。
  - 成長固有フィールド（`mutatedSkills`, `journalAppended` 等）を持つ `class BackgroundJobResult` を `agent_drivers` から完全削除する（型付きラッパー `GrowthJobResult` は `agent_growth` へ移設［`[D-2507]`］）。
- **維持・汎用化する型定義**:
  - `enum BackgroundJobStatus`: 既存の 7 状態を維持する（`pending`, `running`, `completed`, `noop`, `conflictPending('conflict_pending')`, `failed`, `cancelled`）。
  - `class BackgroundJobRecord`:
    - `static const int currentSchemaVersion = 2;`
    - `static const int legacyV1SchemaVersion = 1;`
    - `static final RegExp validServiceIdPattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');`
    - `static final RegExp validJobTypePattern = RegExp(r'^[a-z][a-z0-9_.:-]{0,63}$');`
    - フィールド：
      - `final int schemaVersion;`（デフォルト `currentSchemaVersion` = `2`）
      - `final String jobId;`（`BackgroundJobStore.validJobIdPattern`：`^[a-zA-Z0-9._-]{1,96}$` かつ `..` 禁止）
      - `final String serviceId;`（所有 Ring 1 サービス ID。例: `'growth'`, `'mock_worker'`）
      - `final String jobType;`（サービス内ジョブ種別文字列。例: `'retrospective'`, `'memory_consolidate'`, `'telemetry_only'`, `'sync_index'`）
      - `final String scopeKey;`（同一 `agentHomeDir` 内で FIFO 直列化するスコープ識別子。非空文字列。`growth` では `'persona:<personaId>'`）
      - `final BackgroundJobStatus status;`
      - `final String agentHomeDir;`
      - `final String createdAtUtc;`（ISO-8601 UTC）
      - `final String updatedAtUtc;`（ISO-8601 UTC）
      - `final int recoveryAttempts;`（デフォルト `0`）
      - `final Map<String, dynamic> payload;`（JSON 互換ディープコピー済み入力ペイロード、デフォルト空マップ）
      - `final Map<String, dynamic> result;`（JSON 互換ディープコピー済み結果マップ、デフォルト空マップ）
    - `copyWith({BackgroundJobStatus? status, String? updatedAtUtc, int? recoveryAttempts, Map<String, dynamic>? payload, Map<String, dynamic>? result})`
    - `toJson()`: `schemaVersion: currentSchemaVersion` (`2`) で全 12 フィールドを JSON 出力する。
- **`BackgroundJobRecord.fromJson(Map<String, dynamic> json)` のバージョン別変換契約**:
  1. **`schemaVersion == 2`（現行汎用形式）**:
     - 必須文字列フィールド：`jobId`, `serviceId`, `jobType`, `scopeKey`, `agentHomeDir`, `createdAtUtc`, `updatedAtUtc` のすべてが非空 `String` であること（`serviceId` は `validServiceIdPattern`、`jobType` は `validJobTypePattern` を満たすこと）。違反時は `FormatException`。
     - `status`: `BackgroundJobStatus.tryParse(json['status'])` が非 `null`。
     - `payload` / `result`: 省略または `null` なら空マップ、`Map` なら再帰的に `Map<String, dynamic>` へコピー（非 `Map` は `FormatException`）。
  2. **`schemaVersion == 1`（レガシー成長ジョブ・ロスレス後方互換）**:
     - 旧必須文字列：`jobId`, `kind`, `status`, `agentHomeDir`, `personaId`, `originSessionId`, `triggerReason`, `createdAtUtc`, `updatedAtUtc` を検証（欠落・空 `jobId`・不正 `status` は `FormatException`）。
     - `kind` はトリム小文字化して `jobType` へ設定（`validJobTypePattern` 検証。既存の `'retrospective'`, `'memory_consolidate'`, `'telemetry_only'` をすべて受理）。
     - 変換マッピング：
       - `schemaVersion`: `legacyV1SchemaVersion`（`1` を保持し、未変更読込であることを識別可能にする。`save()` 時は `toJson()` により `schemaVersion: 2` へ原子アップグレード）
       - `serviceId`: `'growth'`
       - `jobType`: 正規化済み `kind`
       - `scopeKey`: `'persona:${personaId.trim()}'`
       - `payload`:
         ```dart
         <String, dynamic>{
           'personaId': personaId,
           'originSessionId': originSessionId,
           'originTurnRange': turnRange, // List<int>
           'triggerReason': triggerReason,
           'trajectory': traj,           // Map<String, dynamic>
         }
         ```
       - `result`: 旧 `json['result']` が `Map` なら全キーを欠損なくディープコピー、省略時は空マップ。
  3. **上記以外の `schemaVersion`**: `FormatException('Unsupported BackgroundJobRecord.schemaVersion: $schemaVersion.')` を送出。
- **`BackgroundJobStore` API**:
  - 永続化パス・命名規約は完全維持：`<agentHomeDir>/.agent_os/jobs/job_<jobId>.json`。
  - `save(BackgroundJobRecord record)`: 従来どおり `AtomicFileWriter.writeStringAtomic`（`*.tmp.*` + `flush` + `rename`）で原子書込する。
  - `load(String jobId)`: `SyscallResult<BackgroundJobRecord>`（`INVALID_JOB_ID` / `JOB_NOT_FOUND` / `CORRUPTED_JOB_RECORD` / `JOB_READ_FAILED` 維持）。
  - `listAll({String? serviceId, String? scopeKey, BackgroundJobStatus? status, void Function(String filePath, String error)? onCorruptedFile})`:
    - 従来の `personaId` 引数を汎用 `serviceId` / `scopeKey` フィルタへ置換する。
    - `*.tmp.*` は無視し、破損ファイルは `onCorruptedFile` 通知の上スキップする。
    - `(createdAtUtc, jobId)` 昇順の決定論的ソートを維持する。
  - `delete(String jobId)`: 維持。

D-2502: 汎用バックグラウンドジョブ実行基盤（`BackgroundJobEngine` / `BackgroundJobPort` / `ScopedBackgroundJobPort`）
- **配置**: `packages/agent_runtime/lib/src/services/background_job_engine.dart`（`packages/agent_runtime/lib/agent_runtime.dart` から export）
- **純粋性制約**: `RetrospectiveRunner`, `SkillTelemetryUpdater`, `TrajectoryDistiller`, `GrowthEvent`, `ws-retro-` 等の成長固有クラス・文字列・ビジネスルールを **1 行も含まない**。
- **コールバック・戻り値契約**:
  - `final class BackgroundJobExecutionResult`:
    - `final BackgroundJobStatus status;`（`completed` / `noop` / `conflictPending` / `failed` / `cancelled`）
    - `final Map<String, dynamic> result;`（JSON 互換検証済みマップ）
    - `final void Function(BackgroundJobRecord persistedRecord)? onPersisted;`（ジョブの最終ステータスがディスクへ原子書込された直後に 1 回だけ呼ばれる任意ポストフック。例外は隔離して `stderr` 出力。例：`growth` がアクティブセッション反映や `_fm_agent_os/growth_event` を永続化確定後に送出するために使用）
  - `typedef BackgroundJobHandler = Future<BackgroundJobExecutionResult> Function(BackgroundJobRecord runningRecord, {required CancellationToken cancelToken});`
  - `enum BackgroundJobRecoveryAction { requeue, finalize, keepAsIs }`
  - `final class BackgroundJobRecoveryDecision`:
    - `final BackgroundJobRecoveryAction action;`
    - `final BackgroundJobRecord? updatedRecord;`（`requeue` または `finalize` で更新保存するレコード。`null` なら元の `job` をそのまま使用）
  - `typedef BackgroundJobRecoveryHook = Future<BackgroundJobRecoveryDecision> Function(BackgroundJobRecord record);`
  - `final class BackgroundJobIdleTimerSnapshot`:
    - `final String timerKey;`（サービス内一意キー。`growth` では `sessionId`）
    - `final String serviceId;`
    - `final DateTime startedAtUtc;`
    - `final DateTime dueAtUtc;`
    - `final Map<String, dynamic> metadata;`（任意の診断メタデータ。`growth` は `{agentHomeDir, personaId}` を格納）
- **サービス向けポート契約 `abstract interface class BackgroundJobPort`**:
  - `String get serviceId;`
  - `bool get isDisposed;`
  - `int get inFlightJobCount;`（当サービス所有の実行中／キュー内ジョブ数）
  - `void registerHandler(String jobType, BackgroundJobHandler handler);`（同一 `(serviceId, jobType)` の重複登録は `StateError` で Fail-Fast）
  - `void registerRecoveryHook(BackgroundJobRecoveryHook hook);`（未登録時はデフォルト復旧ルール：`pending` は再投入、`running` は `recoveryAttempts < 2` なら `recoveryAttempts + 1` & `pending` へ戻して再投入、`>= 2` なら `failed` で確定。登録時は `running` / `pending` の各レコードに対してフック決定を採用）
  - `String nextJobId();`（既存の `<YYYYMMDDTHHMMSSZ>_<seq4>_<rand4>` 決定論フォーマット）
  - `Future<BackgroundJobRecord> enqueue({required String agentHomeDir, required String jobType, required String scopeKey, String? jobId, Map<String, dynamic> payload = const <String, dynamic>{}, bool wait = false});`
    - 事前に `jobType` のハンドラ登録を検証（未登録なら `StateError`）。
    - **重要（厳密 FIFO 順序保証）**: `BackgroundJobStore.save(record)`（非同期 NTFS I/O）の完了を `await` する**前**に、同期的に `(canonicalHome, serviceId, scopeKey)`（または `(canonicalHome, scopeKey)`）単位の `AsyncMutex` スロットを確保し、ミューテックス内で `await saveFuture` → `status: running` 原子書込 → ハンドラ実行 → 最終結果原子書込の順で実行する（旧 `BackgroundJobScheduler.enqueueJob` の同期 FIFO スロット確保契約を 100% 継承）。
  - `void scheduleIdleTimer({required String timerKey, required Duration delay, required Future<void> Function() onElapsed, Map<String, dynamic> metadata = const <String, dynamic>{}});`
    - 同一 `(serviceId, timerKey)` の既存タイマーがあればキャンセルして上書きする。Clock DI（`clock()`）に基づき `startedAtUtc` / `dueAtUtc` を記録する。発火時のコールバック例外は捕捉して `stderr` 出力する。
  - `bool cancelIdleTimer(String timerKey);`
  - `bool hasPendingIdleTimer(String timerKey);`
  - `List<BackgroundJobIdleTimerSnapshot> listIdleTimers();`
  - `String? runningJobIdForScope({required String agentHomeDir, required String scopeKey});`
  - `Map<String, String> runningJobIdsSnapshot();`（キーは `'$canonicalHome::$scopeKey'`）
  - `void trackTask(Future<void> task);`（イベント購読起点の短時間非同期リアクション［テレメトリ書込・ジョブ投入準備等］を自サービス `serviceId` に紐づけて追跡登録する。例外は隔離して `stderr` 出力）
  - `Future<void> drainTrackedTasks();`（**自サービス `serviceId` に登録された**短時間タスクのみ完了待機する：`dispose()`・自サービス単体検証用）
  - `Future<void> drainAllTrackedTasks();`（他サービスのジョブ状態を改変しない**読み取り専用の全サービス横断バリア**：内部で `BackgroundJobEngine.drainTrackedTasks()`［`serviceId: null`］へ委譲し、イベント発行元 Ring 1 サービスが他サービス側のイベント購読リアクション完了を待機するために使用する）
  - `Future<List<BackgroundJobRecord>> recoverForAgentHome(String agentHomeDir, {bool force = false});`（自サービス所有のジョブのみ復旧）
  - `Future<List<BackgroundJobRecord>> listJobs(String agentHomeDir, {String? scopeKey, BackgroundJobStatus? status});`（自サービス所有ジョブのみ一覧）
  - `Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir);`（自サービス所有ジョブの `pending` / `running` / `conflictPending` 件数）
  - `Future<void> waitForAllInFlight();`
  - `Future<void> waitForIdle({Duration? timeout});`
  - `Future<void> dispose();`（冪等。自サービススコープのタイマー停止・自サービス追跡タスクの `drainTrackedTasks()`・自サービス実行中ジョブ中断＆`pending` 原子巻き戻しのみを行い、エンジン本体や他サービスへ一切影響しない）
- **エンジン本体 `final class BackgroundJobEngine`**:
  - コンストラクタ：`BackgroundJobEngine({DateTime Function()? clock, void Function(String message)? onError})`（既定 `onError` は `stderr.writeln` — **`stdout` 汚染禁止**）。
  - `ScopedBackgroundJobPort scopeFor(String serviceId)`:
    - `serviceId` を `BackgroundJobRecord.validServiceIdPattern` で検証し、サービス専用ポートを生成・管理マップへ保持する（同一 `serviceId` の二重生成は `StateError`）。
  - **起動時クラッシュ復旧 `Future<List<BackgroundJobRecord>> recoverJobsForAgentHome(String agentHomeDir, {bool force = false, String? onlyServiceId})`**:
    - `canonicalHome = WorkspaceScopedRegistry.normalizePathKey(normalizedHome, resolveJjCanonicalStore: true)` ごとに復旧済みサービス集合を追跡（`force: false` 時は同一 `(canonicalHome, serviceId)` で 1 回のみ実行）。
    - `BackgroundJobStore(agentHomeDir: normalizedHome).listAll()` を読み込み、各レコードについて：
      - `onlyServiceId != null && job.serviceId != onlyServiceId` ならスキップ。
      - **`!_registeredServices.containsKey(job.serviceId)`（非マウント／未登録サービス所有）または当該 `job.jobType` のハンドラ未登録なら、一切の書換・削除・実行を行わず完全非破壊でスキップする**（`REQ-01` AC3）。
      - `job.status` が `completed` / `noop` / `conflictPending` / `failed` / `cancelled` の場合は再実行せずスキップする。
      - `running` / `pending` の場合は、当該サービスの `BackgroundJobRecoveryHook`（未登録なら既定復旧フック）を実行し：
        - `requeue`: 更新レコード（`updatedRecord ?? job`）が元と異なれば `store.save(...)` 後に `_dispatchJob` へ投入。
        - `finalize`: 更新レコードを `store.save(...)` して終了（再投入なし）。
        - `keepAsIs`: ディスク書換・投入ともになし。
  - **Bot Home アクティブジョブ検査 `Future<bool> hasActiveJobsForAgentHome(String agentHomeDir)`**:
    - 登録済みかつ未破棄のサービスについて、① 当該 `agentHomeDir` 向けのインメモリ `inFlight` ジョブが存在する、または ② `BackgroundJobStore.listAll()` 上に **登録済みサービス所有** の `pending` / `running` ジョブが 1 件以上存在するなら `true`。
    - **重要**: 非マウント（未登録）サービス所有のディスク残留 `pending` ジョブは `false` 扱いとし、Bot Home デタッチを不当にブロックしない。
  - **デーモン全体カウント `Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir, {String? serviceId})`**:
    - `BackgroundJobStore(agentHomeDir: normalizedHome).listAll(serviceId: serviceId)` を走査し、`{'pending': ..., 'running': ..., 'conflictPending': ...}` を返す（`_fm_agent_os/status` の `backgroundJobs` 互換）。
  - **リアクションドレイン `Future<void> drainTrackedTasks({String? serviceId})`**:
    - 追跡中の全短時間非同期タスク（`serviceId` 指定時はそのサービス分のみ）が収束するまでループで `await Future.wait(...)` する（タスク追加による連鎖も収束まで待機）。
  - **シャットダウン契約**:
    - `ScopedBackgroundJobPort.dispose()`（`SystemService.dispose()` 内で呼ばれる、および `AcpServer.dispose()` でも安全網として呼ぶ）：
      1. 当該サービスの `_disposed = true`。
      2. 当該サービスの全アイドル遅延タイマーを `cancel()` し除去。
      3. 当該サービスの追跡中短時間タスクを `drainTrackedTasks(serviceId: serviceId)`。
      4. 当該サービスの全アクティブ `CancellationTokenSource` を `cancel('BackgroundJobPort.dispose($serviceId)')`。
      5. 当該サービスの全 `inFlight` ジョブの完了を `waitForAllInFlight()`。
         - FIFO キュー待機中にキャンセル／`dispose` されたジョブは `status: pending` へ原子書込して終了。
         - 実行中にキャンセル／`dispose` され、ハンドラが `status: BackgroundJobStatus.cancelled` を返した（またはキャンセル後に例外送出した）ジョブは、**`status: BackgroundJobStatus.pending` へ原子的に巻き戻して `store.save(...)` する**（`REQ-01` AC2）。
      6. `engine` 本体や他サービスのポートは破棄しない。
    - `BackgroundJobEngine.dispose()`: 冪等。全残存スコープを `dispose()` し、全 `IdleWaiterGroup` を閉じる。

D-2503: `ServiceHostRuntime` 契約刷新・`_ScopedSystemServiceHost` 拡張と全実装／モック一覧
- **`packages/agent_runtime/lib/src/services/system_service.dart` 変更**:
  - `import '../background_job_scheduler.dart';` を撤去し、`import 'background_job_engine.dart';` を追加。
  - `ServiceHostRuntime`:
    - **削除**: `BackgroundJobScheduler get jobScheduler;`
    - **追加**: `BackgroundJobPort get backgroundJobs;`（メンバー数は 15 で不変）
  - `ServiceHostCore`（6 メンバー）・`ServiceHostWorkspace`（5 メンバー）・`ServiceHostExtensions`（2 メンバー）は**変更なし**（`ObserverSystemService`・`SharedBoardSystemService` の最小権限契約を無傷維持）。
- **`packages/agent_acp/lib/src/acp_server.dart` 変更**:
  - `AcpServer` は `_jobPortScopes = <String, ScopedBackgroundJobPort>{}` を保持する。
  - サービスマウントループで、`scopedBus = _container.eventBus.scopeFor(service.serviceId)` と同時に `scopedJobs = _container.backgroundJobEngine.scopeFor(service.serviceId)` を生成し、`_ScopedSystemServiceHost(this, scopedBus, scopedJobs)` を `service.onMount(...)` へ渡す（すべての変更・参照・`drainTrackedTasks()`・`dispose()` は `serviceId` に隔離され、イベント発行後の横断同期に限り読み取り専用の `drainAllTrackedTasks()` を利用できる）。
  - `AcpServer.dispose()` では `_serviceRegistry.disposeAll()` 後に `_jobPortScopes` の各スコープと `_eventBusScopes` の各スコープを冪等 `dispose()` し、続いて `_container.dispose(...)` で `backgroundJobEngine.dispose()` を実行する。
- **リポジトリ全体で `SystemServiceHost` / `ServiceHostRuntime` を実装・モックしている全ファイル一覧（実コード検索確認済み 7 ファイル・9 クラス）**:
  1. `packages/agent_acp/lib/src/acp_server.dart`: `AcpServer` (`implements AcpServerHost, SystemServiceHost`) および `_ScopedSystemServiceHost` (`implements SystemServiceHost`) → `jobScheduler` を `backgroundJobs` へ置換（`AcpServer` 自身は `_hostJobPort = _container.backgroundJobEngine.scopeFor('acp_host')`、`_ScopedSystemServiceHost` は `_scopedJobPort` を返す）。
  2. `packages/agent_kanban/test/kanban_system_event_bus_test.dart`: `_CapturingSystemServiceHost` (`implements SystemServiceHost`) → `jobScheduler` を `backgroundJobs`（テスト用 `BackgroundJobEngine().scopeFor('kanban')`）へ置換。
  3. `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`: `_MockSystemServiceHost` (`implements SystemServiceHost`) → 同上。
  4. `packages/agent_runtime/test/service_registry_validation_test.dart`: L800 のモック (`implements SystemServiceHost`) → 同上。（L755 の `ServiceHostCore, ServiceHostWorkspace` 実装は変更不要）
  5. `packages/agent_observer/test/observer_system_service_test.dart`: `_MinimalCoreHost` (`implements ServiceHostCore`) → **変更不要**。
  6. `packages/agent_shared_board/test/shared_board_system_service_test.dart`: `_MinimalSharedBoardHost` (`implements ServiceHostCore, ServiceHostWorkspace`) → **変更不要**。
  - あわせて `packages/agent_acp/lib/src/server/acp_host_interfaces.dart` の `AcpRuntimeServicesHost` から `BackgroundJobScheduler get jobScheduler` を撤去し、`BackgroundJobEngine get backgroundJobEngine` および `SystemEventBus get eventBus` を公開する（`AcpEventNotificationHost` から `emitGrowthEventNotification` を撤去）。

---

## 2. コアおよび `agent_kanban` の `SystemEventBus`（Plane 3）疎結合化（`REQ-02`）

D-2504: コアの `SystemEventBus`（`kernel.*`）配信化と `ObserverSystemService` 非破壊互換
- **`ObserverSystemService` 互換保証**:
  - 既存の `kernel.syscall.audited`（`EventBusAuditLogSink`）、`kernel.llm.io`（`EventBusAuditLogSink`）、および **`kernel.turn.completed`（`KernelBootstrap` 内の `LeadAgent.onTurnCompleted`）は、トピック名・ペイロード・発行位置を一切変更しない**。これにより `ObserverAggregator`（`packages/agent_observer`）および Step 3 テスト群の動作を 100% 維持する。
- **`ActorSessionManager` ＆ `ChatWorkspaceRebindService` の `BackgroundJobScheduler` 撤去**:
  - `ActorSessionManager` コンストラクタから `required BackgroundJobScheduler jobScheduler` を撤去し、代わりに任意の **`SystemEventBus? eventBus`** と **`BackgroundJobEngine? backgroundJobEngine`** を受け取る（`ChatWorkspaceRebindService` も同様）。
  - 既存単体テスト（`actor_session_and_resume_test.dart` 等）で `eventBus` / `backgroundJobEngine` を省略した場合も安全に no-op 成立するよう nullable とする。
- **コアが発行する新規 `kernel.*` トピック一覧（すべて `SystemEventBus.publishKernel`・JSON 互換検証済み・状態確定／永続化後に発行）**:

| トピック名 | 発行元と発行タイミング | JSON ペイロード契約 | 主な購読用途 |
| :--- | :--- | :--- | :--- |
| **`kernel.bot_home.attached`** | `ActorSessionManager.openOrRestoreSession` で Bot Home 解決後（併せて `await backgroundJobEngine?.recoverJobsForAgentHome(agentHomeDir)` を実行して登録済み全サービスの復旧を確定） | `{'agentHomeDir': String}` | Bot Home 接続観測（復旧自体は汎用エンジンが直接委譲） |
| **`kernel.session.prompt_started`** | `ActorSessionManager.runPrompt` で `session.isPromptActive = true` 確定直後（`leadAgent.runTurn` 進入前） | `{'sessionId': String, 'personaId': String, 'agentHomeDir': String?, 'contextId': String}` | `GrowthSystemService` が待機中アイドルタイマーを即時キャンセル |
| **`kernel.session.turn_settled`** | `ActorSessionManager.runPrompt` で `!turnResult.suppressedPass`・`suspendState` 更新・`saveSessionSnapshot` 完了・`jjDiffStat` 取得・`!session.lifecyclePolicy.deferImmediateTurnLearning` 確認の**後**に発行し、直後に `await backgroundJobEngine?.drainTrackedTasks()` | `{'agentHomeDir': String?, 'personaId': String, 'sessionId': String, 'contextId': String, 'turnIndex': int, 'userInput': String, 'finalResponse': String, 'succeeded': bool, 'suspended': bool, 'toolCallsExecuted': int, 'mutatingOrExecCount': int, 'activatedSkills': List<Map>, 'frictionEvents': List<Map>, 'editedFiles': List<String>, 'jjDiffStat': String}` | `GrowthSystemService` が非 LLM スキルテレメトリ更新・chitchat 除外・バッファ蓄積・アイドル遅延タイマー設定を実行 |
| **`kernel.session.evicted`** | `ActorSessionManager` の `sweepIdleSessions` / `evictIdleSessionsForPersona` / `resetChatSessions` / `resetChatSessionBySessionId`、および `ChatWorkspaceRebindService.rebind` でアイドルセッションを退避・破棄する直前。発行直後に `await backgroundJobEngine?.drainTrackedTasks()` | `{'sessionId': String, 'personaId': String, 'agentHomeDir': String?, 'reason': String}`（`reason`: `'idle_evict' \| 'persona_evict' \| 'chat_reset' \| 'workspace_rebind'`） | `GrowthSystemService` が未蒸留バッファを `triggerReason: 'session_evicted'` で即時フラッシュ＆永続ジョブ投入 |
| **`kernel.session.rollback_completed`** | `VcsRpcHandlers.onTxRollback` で `sys_tx_rollback` 成功後（Bot Mode 時）。発行直後に `await host.backgroundJobEngine.drainTrackedTasks()` | `{'agentHomeDir': String, 'personaId': String, 'sessionId': String, 'restoredOpId': String?, 'currentOpId': String?, 'workingChangeId': String?}` | `GrowthSystemService` がロールバックテレメトリ補正・`[Suspect Tentative Skill]` 付与・ゼロ遅延内省ジョブ投入を実行 |
| **`kernel.session.persona_bootstrapped`** | `SessionPromptRpcHandlers` で `phaseBefore == bootstrap && runPhase == task` 確定後 | `{'agentHomeDir': String, 'personaId': String, 'sessionId': String, 'contextId': String, 'runPhase': 'task'}` | `GrowthSystemService` が `_fm_agent_os/growth_event`（`kind: 'persona_bootstrapped'`, `jobId: 'bootstrap_<sessionId>'`）を送出 |

- **重要**: `kernel.session.turn_settled` 内の `activatedSkills` 各要素は `ActivatedSkillRecord.toJson()`（`name`, `version`, `sha256`, `maturity`, `scope`, `activatedAtUtc`）、`frictionEvents` 各要素は `TrajectoryFrictionEvent.toJson()`（`kind`, `syscallName`, `errorCode`, `errorReason`, `argsSummary`, `detail`）で構成する。すべてプリミティブ／List／Map の純粋 JSON 互換データとする。

D-2505: `agent_kanban` の `SystemEventBus`（`kanban.learning_confirmed`）疎結合化
- **対象ファイル**:
  - `packages/agent_kanban/lib/src/learning/board_learning_hooks.dart`
  - `packages/agent_kanban/lib/src/ledger/board_coordinator.dart`（`BoardCoordinatorRegistry` + `BoardCoordinator`）
  - `packages/agent_kanban/lib/src/kanban_system_service.dart`
- **撤去する結合**:
  - `BoardCoordinatorRegistry.getOrCreate`、`BoardCoordinator` コンストラクタ／getter／`attachRuntime`、`BoardLearningHooks` コンストラクタ、`KanbanSystemService._getOrCreateCoordinator` / `_ensureSubscribed` から **`BackgroundJobScheduler` の型・フィールド・引数・呼び出しを 100% 撤去**する。
  - `BoardLearningHooks` からの `TrajectoryDistillInput` 直接参照も撤去する（`TrajectoryDistillInput` は `agent_growth` へ移設されるため）。
- **新設する疎結合イベント配信契約**:
  - `BoardLearningHooks` は以下のコールバック（任意、未設定時は no-op）を受け取る：
    ```dart
    typedef BoardLearningEventPublisher = FutureOr<void> Function(
      String topic,
      Map<String, dynamic> payload,
    );
    ```
  - `BoardCoordinator` / `BoardCoordinatorRegistry` は `BoardLearningEventPublisher? onLearningEvent` を受け取り、`attachRuntime` でも更新可能とする。
  - `KanbanSystemService` は `_getOrCreateCoordinator` / `_ensureSubscribed` で以下を注入する：
    ```dart
    onLearningEvent: (topic, payload) async {
      if (_disposed || !_mounted || _host.isDisposed) return;
      _host.eventBus.publish(topic, payload);
      await _host.backgroundJobs.drainAllTrackedTasks();
    },
    ```
  - **`BoardLearningHooks.handleConfirmedTransitionLearning` の振る舞い**（`_cardMutex` 解放後・遷移永続化確定後に呼び出される既存タイミングを厳守）：
    1. `!isBotMode || homeDir == null || onLearningEvent == null || isDisposed()` なら即リターン。
    2. `isDoneApproval = (fromState == review && toState == done)`、`isReworkRejection = outcome.wasRework`。どちらも `false` なら即リターン。
    3. レビューセッションの軌跡は引き続き `recordCardTurnTrajectory` 入口（`if (record.isReviewSession) return;`）および `KanbanSystemService._buildPolicy`（`contextId.endsWith(':review')`）で除外する。
    4. 対象ペルソナ集合（`card.assigneePersonaId` + `card.implementedByPersonaIds` を大文字小文字無視で重複排除、空なら `'default'`）の各 `personaId` について `_cardTrajectories.remove(key)` を取り出し、以下をトピック **`kanban.learning_confirmed`** として 1 ペルソナ 1 イベントで配信する：
       ```json
       {
         "agentHomeDir": "<normalizedHome>",
         "cardId": "<card.cardId>",
         "cardTitle": "<card.title>",
         "acceptanceCriteria": "<card.acceptanceCriteria>",
         "personaId": "<personaId>",
         "originSessionId": "card:<card.cardId>",
         "outcomeKind": "card_done | card_rework",
         "succeeded": true,
         "hasImplementerHistory": true,
         "reviewComment": "<comment or empty>",
         "firstTurnIndex": 1,
         "lastTurnIndex": 3,
         "finalResponseSummary": "<accumulated finalResponse>",
         "activatedSkills": [ /* ActivatedSkillRecord.toJson() */ ],
         "frictionEvents": [ /* TrajectoryFrictionEvent.toJson() */ ],
         "editedFiles": [ "lib/a.dart" ],
         "jjDiffStat": "..."
       }
       ```
    - **単独成立性**: `growth` が非マウントでも `_host.eventBus.publish('kanban.learning_confirmed', payload)` は購読者 0 件（または `Observer` の件数カウントのみ）で正常完了し、`drainAllTrackedTasks()` も追跡タスク 0 件のため 0ms で返る。したがって `agent_kanban` の全機能・全テストが `agent_growth` なしで 100% 動作する。

D-2506: 複数層共有軽量観測型の分離配置と `E3-6` 整合
- **背景**: 現行 `packages/agent_runtime/lib/src/trajectory_distiller.dart` には、① 複数層で共有される純粋なターン観測型（`TrajectoryFrictionEvent`, `TurnSyscallActivity`, `TrajectoryCollectorHook`, `TrajectoryAccumulator`）と、② 成長専用の蒸留ロジック（`DistilledActivatedSkill`, `DistilledTrajectory`, `TrajectoryDistillInput`, `TrajectoryDistiller`）が混在している。
- **分離設計**:
  1. **コア `agent_runtime` 残留（新ファイル `packages/agent_runtime/lib/src/session/turn_trajectory_collector.dart`、`agent_runtime.dart` から export）**:
     - `TrajectoryFrictionEvent`（`toJson()` / `fromJson()` / `formatCompact()`）
     - `TurnSyscallActivity`（`mutatingOrExecCount`, `frictionEvents`, `editedFiles`）
     - `TrajectoryCollectorHook`（Stage 6 Hook、`substantiveSyscalls` 含む）
     - `TrajectoryAccumulator`（`addTurn`, `addActivatedSkills`, `addFrictionEvents`, `addEditedFiles`, `updateDiffStat`, `activatedSkills`, `frictionEvents`, `editedFiles`, `jjDiffStat`, `initialUserPrompt`, `finalResponseSummary`, `outcome`, `firstTurnIndex`, `lastTurnIndex`, `hasActivity`）
       - **重要変更**: `TrajectoryAccumulator.toDistillInput(...)` メソッドを削除する（蒸留専用型 `TrajectoryDistillInput` をコアから完全に追い出すため）。
  2. **`packages/agent_runtime/lib/src/skill_usage_tracker_hook.dart` 補強**:
     - `ActivatedSkillRecord` に `factory ActivatedSkillRecord.fromJson(Map<String, dynamic> json)` を追加し、`SystemEventBus` 経由の JSON 往復を型安全化する。
  3. **`packages/agent_growth` へ完全移設（`packages/agent_growth/lib/src/distiller/trajectory_distiller.dart`）**:
     - `DistilledActivatedSkill`, `DistilledTrajectory`, `TrajectoryDistillInput`, `TrajectoryDistiller`
     - `extension TrajectoryAccumulatorDistillExtension on TrajectoryAccumulator`（`toDistillInput(...)` を拡張メソッドとして提供し、`GrowthCoordinator` や移設済みテストからの呼び出しを 100% 互換維持）。
  4. **`E3-6` 整合**: `agent_runtime` に残る `turn_trajectory_collector.dart` と `skill_usage_tracker_hook.dart` は、成長専用のクラス名（`TrajectoryDistiller`, `DistilledTrajectory`, `TrajectoryDistillInput`, `RetrospectiveRunner` 等）を一切含まない純粋なセッション観測基盤であり、`agent_kanban` も `agent_growth` も互いに独立にコア観測型を利用できる。

---

## 3. 失敗時および状態失効後の振る舞い（`REQ-01`, `REQ-02`）

| 異常・失効ケース | 仕様上の振る舞い |
| :--- | :--- |
| 破損した `job_<id>.json` または未知 `schemaVersion`（例: `99`） | `BackgroundJobStore.load` は `SyscallError(eio, CORRUPTED_JOB_RECORD)` を返す。`listAll` は `onCorruptedFile` へ報告してスキップし、他ジョブの読込・復旧を継続する。 |
| 非 JSON 互換値（クロージャ・`NaN` 等）のジョブ `payload` / `result` またはイベント `payload` | `ArgumentError` で即時 Fail-Fast 拒否し、ファイル書込も配信も行わない。 |
| 同一 `(serviceId, jobType)` ハンドラ重複登録／未登録 `jobType` の `enqueue` | `StateError` で即時 Fail-Fast 拒否。 |
| ハンドラ未登録（非マウント）サービスの `running` / `pending` ジョブがディスクに存在 | `recoverJobsForAgentHome` は実行・書換・削除を一切行わずディスク上に保持する。`hasActiveJobsForAgentHome` も `false` とし Bot Home デタッチを妨げない。 |
| ハンドラ実行中に未捕捉例外が発生 | `BackgroundJobEngine` が捕捉し、キャンセル／`dispose` 中なら `status: pending` へ巻き戻し、それ以外なら `status: failed`, `result: {'errorMessage': '$error'}` を原子書込して `onError`（`stderr`）へ記録し、FIFO 後続ジョブを継続させる。 |
| `dispose()` 実行中の新規 `enqueue` / `scheduleIdleTimer` / `publish` | `enqueue` は `StateError('BackgroundJobPort is disposed')` を送出、`scheduleIdleTimer` は no-op、`publish` は `false` を返す。実行中ジョブは `cancelToken` 経由で中断され、`status: pending` へ原子巻き戻し後に `dispose()` が完了する。 |
| `SystemEventBus` 購読者例外または `trackTask` 内の非同期例外 | `stderr` への記録のみで隔離し、発行元（`ActorSessionManager`, `VcsRpcHandlers`, `KanbanSystemService`）のターン完了・ロールバック・カード遷移を失敗させない。 |

---

## 4. `REQ-01`・`REQ-02` の具体的な確認手順

| 対象 REQ | 確認コマンド / 箇所 | 観測すべき期待結果 | 証跡区分 |
| :--- | :--- | :--- | :---: |
| `REQ-01` | `dart test packages/agent_drivers/test/session_snapshot_and_job_store_test.dart` | 汎用 `schemaVersion: 2`（`serviceId`, `jobType`, `scopeKey`, `payload`, `result`）の原子保存・読込・フィルタ検索、およびレガシー `schemaVersion: 1`（`retrospective` / `memory_consolidate` / `telemetry_only`）のロスレス変換読込・破損 JSON 耐性が全件 pass。 | `E1` |
| `REQ-01` | `dart test packages/agent_runtime/test/background_job_engine_test.dart` | ① 同一 `(agentHomeDir, scopeKey)` の厳密 FIFO 直列化、② Clock DI アイドル遅延タイマーの登録・上書き・キャンセル・発火、③ `dispose()` 時の実行中ジョブ中断＆`status: pending` 原子巻き戻し、④ 非成長テスト用サービス（例: `mock_worker`）での登録・投入・復旧成功、⑤ 未登録サービス所有ジョブの起動時非破壊保持（ファイル内容バイト不変＆未実行）、⑥ 登録済みサービス所有ジョブのリカバリフック委譲が全件 pass。 | `E1` |
| `REQ-01` | 実装コード照合（`background_job_store.dart`, `background_job_engine.dart`, `system_service.dart`） | `BackgroundJobKind`・`BackgroundJobScheduler` がコア層に存在せず、`ServiceHostRuntime` が `BackgroundJobPort get backgroundJobs` のみを公開していること。 | `E3` |
| `REQ-02` | `dart test packages/agent_runtime/test/event_bus_core_publishers_test.dart packages/agent_runtime/test/actor_session_and_resume_test.dart` | `kernel.turn.completed` の既存互換維持に加え、`kernel.bot_home.attached`, `kernel.session.prompt_started`, `kernel.session.turn_settled`, `kernel.session.evicted` が永続化・状態確定後に JSON 互換ペイロードで発行され、`growth` なしでも全ターンが正常完了すること。 | `E1` |
| `REQ-02` | `dart test packages/agent_kanban/test/kanban_system_event_bus_test.dart packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart` | `agent_kanban` が `BackgroundJobScheduler` なしで全テスト通過し、`review -> done` およびリワーク確定時（`_cardMutex` 解放後・レビューセッション除外）に `kanban.learning_confirmed` が JSON 互換ペイロードで発行されること。 | `E1` |
| `REQ-02` | `dart test packages/agent_growth/test/growth_system_service_test.dart packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart` | ① `packages/agent_growth/test/growth_system_service_test.dart` で `SystemEventBus.scopeFor('kanban')` 経由の `kanban.learning_confirmed` 契約受信（`E3-6` Check 4 準拠で `agent_growth` に他 Ring 1 依存ゼロ）、② Composition Root 配置の `packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart` で実 `KanbanSystemService` と実 `GrowthSystemService` を同一 `SystemEventBus`＋`BackgroundJobEngine` 上にマウントし、`card_done` / `card_rework` 確定イベントが `GrowthSystemService` へ到達してテレメトリ更新＋内省ジョブ投入されること。 | `E1` |
| `REQ-02` | 実装コード照合（`actor_session_manager.dart`, `board_learning_hooks.dart`, `kanban_system_service.dart`） | `BackgroundJobScheduler` への直接呼出・import が 0 件であること。 | `E3` |
