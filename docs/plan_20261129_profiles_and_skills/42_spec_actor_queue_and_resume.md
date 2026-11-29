# 42_spec_actor_queue_and_resume.md — リポジトリ共有 `jj` ロック・常駐アクター・優先度実行キュー・永続 Suspend/Resume・非回帰維持仕様書（`REQ-10` 〜 `REQ-13`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対応要求 ID**: `REQ-10`, `REQ-11`, `REQ-12`, `REQ-13`
- **収録設計項目 ID**: `D-813`, `D-814`, `D-815`, `D-816`, `D-817`, `D-818`
- **関連実測リファレンス**: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md)（Q1: `.jj/repo` 実体解決、Q2: 再起動 Resume 不変条件・7 単調カウンタ・孤立 `tool_call_id` 閉鎖・署名非破壊 Redact・`PageTable` 全保存、Q3: `E3-1`〜`E3-5` 純粋性正規表現）、[acp_protocol.md](../cheatsheet/acp_protocol.md)、[jj_workspace_merge_and_stacked.md](../cheatsheet/jj_workspace_merge_and_stacked.md)、[llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md)

---

## 1. リポジトリ実体共有 `JjRepositoryLockRegistry` と一意ワークスペース命名（`REQ-10`, `REQ-13`）

D-813: `JjRepositoryLockRegistry`（`.jj/repo` 実体単位共有 `AsyncMutex`・`E3-2` 準拠配線）とセッション横断一意 `jj workspace` 命名規則（[REQ-10], [REQ-13]）

同一デーモン内で複数の対話セッション（`ActorSessionManager`）、Ring 3 子ワーカー（`IsolateWorkerHost`）、および裏の事後内省（`RetrospectiveRunner`）が同一の `.jj/repo` ストア（Bot ホームまたはプロジェクトリポジトリ）に対して同時に `jj` 操作を発行しても、`op_store` 競合やワークスペース名衝突が発生しない排他・命名構造を定義する。

### 1.1 `JjRepositoryLockRegistry`（`packages/agent_drivers/lib/src/jj/jj_repository_lock_registry.dart`）

```dart
/// Daemon-wide registry mapping canonical `.jj/repo` store keys to shared FIFO [AsyncMutex] instances.
class JjRepositoryLockRegistry {
  JjRepositoryLockRegistry({
    JjRepositoryIdentityResolver? identityResolver,
  }) : _identityResolver =
           identityResolver ?? const JjRepositoryIdentityResolver();

  final JjRepositoryIdentityResolver _identityResolver;
  final Map<String, AsyncMutex> _locksByCanonicalStoreKey =
      <String, AsyncMutex>{};

  /// Resolves `<workspaceRoot>/.jj/repo` via `[D-802]` and returns the shared [AsyncMutex]
  /// for the underlying `.jj/repo` store.
  ///
  /// Both the main repository working copy (`<repo>/.jj/repo` dir) and any derived
  /// `jj workspace add` directory (`<ws>/.jj/repo` relative pointer file) resolve to
  /// the exact same `canonicalStoreKey` and therefore receive the identical [AsyncMutex].
  AsyncMutex mutexForWorkspace(String workspaceHostRoot) {
    final identity = _identityResolver.resolve(workspaceHostRoot);
    return mutexForCanonicalStoreKey(identity.canonicalStoreKey);
  }

  /// Direct lookup/registration by an already resolved `JjRepositoryIdentity.canonicalStoreKey`.
  AsyncMutex mutexForCanonicalStoreKey(String canonicalStoreKey) {
    return _locksByCanonicalStoreKey.putIfAbsent(
      canonicalStoreKey,
      AsyncMutex.new,
    );
  }

  /// Number of distinct `.jj/repo` stores currently registered in this daemon.
  int get registeredRepositoryCount => _locksByCanonicalStoreKey.length;

  /// Diagnostic snapshot of lock states keyed by `canonicalStoreKey`.
  Map<String, bool> debugLockStates() => <String, bool>{
        for (final entry in _locksByCanonicalStoreKey.entries)
          entry.key: entry.value.isLocked,
      };
}
```

#### デーモン全体での単一インスタンス所有配線
1. `AcpServer`（または `ActorSessionManager`）がデーモン起動時に **単一の `JjRepositoryLockRegistry`** を生成・保持する。
2. `KernelBootstrap.create`、子ワーカー用ワークスペース管理（`IsolateWorkerHost` が親側で用いる `JjDriver`）、および `BackgroundJobScheduler` / `RetrospectiveRunner`（Bot ホーム本線用 `JjDriver` と `ws-retro-<jobId>` 用 `JjDriver`）のすべてに同一の `JjRepositoryLockRegistry` を渡す。
3. 同一 Bot ホームから派生した複数の `jj workspace` や、同一プロジェクトリポジトリ上の複数チャットセッションは `[D-802]` の `JjRepositoryIdentity.canonicalStoreKey`（Windows 大文字小文字正規化済み実体パス）が完全に一致するため、**同一の `AsyncMutex` インスタンス** を共有し FIFO 順で直列化される。異なるリポジトリ（例: Project Repo の `.jj/repo` と独立した Bot Home の `.jj/repo`）は異なる `canonicalStoreKey` を持つため互いにブロックしない。

### 1.2 `JjDriver` の `E3-2` 純粋性検査 100% 準拠配線（`packages/agent_drivers/lib/src/jj/jj_driver.dart`）

`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-2` は、`packages/agent_drivers/lib/src/jj/jj_driver.dart` に対して正規表現 `RegExp(r'final\s+AsyncMutex\s+_mutex\b')` の出現回数が **厳密に `1` 回** であることを機械検証する（`PT-02` Q3 実測確認済み）。したがって `_mutex` フィールドを増設・改名せず、コンストラクタ初期化リストで外部注入または新規生成する以下のシグネチャを厳守する。

```dart
class JjDriver {
  JjDriver({
    required this.namespace,
    JjTxContext? txContext,
    this.jjExecutable = 'jj',
    this.stackedTaskRegistry,
    AsyncMutex? sharedMutex,
  }) : txContext = txContext ?? JjTxContext(),
       _mutex = sharedMutex ?? AsyncMutex();

  factory JjDriver.forWorkspace(
    String workspaceHostRoot, {
    JjTxContext? txContext,
    String jjExecutable = 'jj',
    StackedTaskRegistry? stackedTaskRegistry,
    AsyncMutex? sharedMutex,
    JjRepositoryLockRegistry? lockRegistry,
  }) {
    final resolvedMutex =
        sharedMutex ?? lockRegistry?.mutexForWorkspace(workspaceHostRoot);
    return JjDriver(
      namespace: VfsNamespace(workspaceHostRoot: workspaceHostRoot),
      txContext: txContext,
      jjExecutable: jjExecutable,
      stackedTaskRegistry: stackedTaskRegistry,
      sharedMutex: resolvedMutex,
    );
  }

  final VfsNamespace namespace;
  final JjTxContext txContext;
  final String jjExecutable;
  StackedTaskRegistry? stackedTaskRegistry;
  final AsyncMutex _mutex; // E3-2: STRICTLY ONE `final AsyncMutex _mutex` match!
```

- **Ring 3 分離制約（`E3-2`）**: `packages/agent_runtime/lib/src/child_isolate_bootstrap.dart` および `sub_agent_worker.dart` には、コードのみならずコメント・文字列リテラル内にも `JjDriver` や `jj_driver` の語を含めない（Ring 3 子ワーカーの `jj` 操作は従来どおりすべて親ホスト側 IPC 中継で `JjDriver` を通す）。
- **デッドロック防止制約**: `_mutex.synchronized(...)` のクリティカルセクション内ではローカル `jj` 子プロセス実行と直後のメタデータ更新のみを行い、`ProviderExecutionQueue.acquire`（LLM 推論）や `ApprovalGate`（人間承認待ち）を絶対に待機しない（`[D-801]` §4.2）。

### 1.3 セッション横断で衝突しない `jj workspace` 命名規則（`packages/agent_drivers/lib/src/jj/jj_workspace_ops.dart`）

現行の `workspaceNameForPid(Pid pid) => 'ws-$pid'` はセッションごとに `Pid` が `2, 3, ...` から始まるため、同一リポジトリ上の複数セッションが同時に `sys_spawn` を呼ぶと両方とも `ws-2`（`.agent_os/ws/2`）を作成しようとして衝突する。一方、既存のドライバ単体テスト（`packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart`）は `driver.allocateWorkerWorkspace(pid: 2)` を `sessionShortId` なしで直接呼び出し `ws1.workspaceName == 'ws-2'` を検証している。両者を完全に両立する命名 API を以下のとおり定義する。

```dart
final class JjWorkspaceOps {
  // ... existing constants ...

  /// Derives a deterministic, filesystem- and jj-safe 8-char identifier from [sessionId].
  ///
  /// Uses lowercase alphanumeric + SHA-256 suffix (`<prefix4><hash4>`, always 8 chars `[a-z0-9]{8}`)
  /// so two distinct session IDs (e.g. `sess_1` and `sess_2`, or UUIDs sharing a prefix)
  /// never collide even under case-insensitive Windows paths.
  static String sessionShortId(String sessionId) { ... }

  /// Worker workspace name:
  /// - When [sessionShortId] is provided (ALL runtime / ACP sessions via `IsolateWorkerHost`):
  ///   returns `'ws-$sessionShortId-p$pid'` (e.g. `'ws-s1a9f0c2-p2'`).
  /// - When [sessionShortId] is null (legacy direct `JjDriver` unit tests):
  ///   returns `'ws-$pid'`.
  static String workspaceNameForPid(
    Pid pid, {
    String? sessionShortId,
  }) =>
      (sessionShortId != null && sessionShortId.trim().isNotEmpty)
          ? 'ws-${sessionShortId.trim()}-p$pid'
          : 'ws-$pid';

  /// Worker workspace host directory:
  /// - With [sessionShortId]: `<mainWorkspaceRoot>/.agent_os/ws/<sessionShortId>_p<pid>`
  /// - Without [sessionShortId]: `<mainWorkspaceRoot>/.agent_os/ws/<pid>`
  static String workspaceRootForPid(
    String mainWorkspaceRoot,
    Pid pid, {
    String? sessionShortId,
  }) {
    final leaf = (sessionShortId != null && sessionShortId.trim().isNotEmpty)
        ? '${sessionShortId.trim()}_p$pid'
        : '$pid';
    return p.normalize(
      p.absolute(p.join(mainWorkspaceRoot, '.agent_os', 'ws', leaf)),
    );
  }

  /// Retrospective runner workspace (`[D-811]`):
  /// - Name: `'ws-retro-$sanitizedJobId'`
  /// - Path: `<agentHomeDir>/.agent_os/ws/retro_$sanitizedJobId`
  static String retroWorkspaceName(String jobId) =>
      'ws-retro-${sanitizeIdToken(jobId)}';

  static String retroWorkspaceRoot(String agentHomeDir, String jobId) =>
      p.normalize(
        p.absolute(
          p.join(agentHomeDir, '.agent_os', 'ws', 'retro_${sanitizeIdToken(jobId)}'),
        ),
      );

  /// Phase 4 forward-compatible card workspace helper (`ws-card-<cardId>`):
  static String cardWorkspaceName(String cardId) =>
      'ws-card-${sanitizeIdToken(cardId)}';

  static String cardWorkspaceRoot(String mainWorkspaceRoot, String cardId) =>
      p.normalize(
        p.absolute(
          p.join(mainWorkspaceRoot, '.agent_os', 'ws', 'card_${sanitizeIdToken(cardId)}'),
        ),
      );
}
```

- `JjDriver.allocateWorkerWorkspace({required Pid pid, String? sessionShortId, String? baseChangeId, String? description})` に任意名前付き引数 `sessionShortId` を追加する。
- `IsolateWorkerHost`（`packages/agent_runtime/lib/src/isolate_worker_host.dart`）は `task.sessionId` を常に保持しているため、子ワーカー起動時に必ず `sessionShortId: JjWorkspaceOps.sessionShortId(task.sessionId)` を渡す。これにより同一リポジトリ上の 2 セッションが同時に `pid == 2` の子ワーカーを spawn しても、`ws-<shortA>-p2` と `ws-<shortB>-p2` に完全分離され一切衝突しない。

---

## 2. 同一ペルソナ内省ジョブ直列化と First-Class Conflict 保留ガード（`REQ-08`, `REQ-10`）

D-814: `BackgroundJobScheduler` の `personaId` 単位直列化と First-Class Conflict 検知・`conflict_pending` 安全保留ガード（[REQ-08], [REQ-10]）

### 2.1 `personaId` 単位の FIFO 直列化（`maxConcurrentPerPersona = 1`）

`BackgroundJobScheduler`（`packages/agent_runtime/lib/src/background_job_scheduler.dart`）は `(canonicalAgentHomeKey, personaId)` ペアをキーとする `Map<String, AsyncMutex> _personaJobLocks` を保持する。

1. 同一ペルソナ（例: `reviewer`）に対して連続で複数の内省ジョブ（`job_001`, `job_002`）または記憶蒸留ジョブがエンキューされた場合、`_personaJobLocks['$canonicalAgentHomeKey::$personaId'].synchronized(...)` により **最大並列度 `1`（FIFO 順）** で直列実行する。
2. 先行する `job_001` の本線統合（または `conflict_pending` 保留）と `ws-retro-job_001` 回収が完了した後に初めて `job_002` が最新の本線先頭をベースとして `ws-retro-job_002` を切り出すため、同一ペルソナの自己進化ジョブ同士が同じ `SKILL.md` や `MEMORY.md` で競合することを構造的に防止する。
3. 異なるペルソナ（例: `reviewer` と `architect`）の内省ジョブは、それぞれの個人領域 `profiles/<id>/` が独立しているため `BackgroundJobScheduler` 上は並行進行でき、`jj` コマンド実行瞬間のみ `[D-813]` の `JjRepositoryLockRegistry` で安全に直列化される。

### 2.2 人間手編集との競合時の本線非汚染プロトコル（First-Class Conflict 検知 → `conflict_pending`）

内省ジョブ実行中に人間（または Bootstrap / 管理操作）が Bot ホーム本線の同一 `SKILL.md` や `MEMORY.md` を直接編集していた場合、**本線ワーキングコピー（`@`）にコンフリクトマーカーや `conflict == true` コミットを決して混入させない** ため、`RetrospectiveRunner`（`[D-811]`）は以下の非破壊プリフライト統合手順を実行する。

```mermaid
sequenceDiagram
    participant Runner as RetrospectiveRunner
    participant Lock as JjRepositoryLockRegistry (Bot Home)
    participant WsRetro as ws-retro-<jobId>
    participant Main as Bot Home Mainline (@)
    participant Store as BackgroundJobStore

    Runner->>Lock: synchronized(...)
    Lock->>Main: Read current mainline target parent C_main (--ignore-working-copy)
    Lock->>WsRetro: Finalize R_retro (-m "[growth:<personaId>] ...")
    alt R_retro is empty (no skill/journal mutation)
        Lock->>WsRetro: jj workspace forget ws-retro-<jobId> +jj abandon R_retro + rm dir
        Runner->>Store: Mark job status="completed" (outcome="noop")
    else R_retro has mutations
        Lock->>WsRetro: jj rebase -r R_retro -d C_main (inside ws-retro ONLY!)
        Lock->>WsRetro: inspectConflictsNonDestructive(rev: R_retro) via conflictsJsonTemplate
        alt hasConflicts == true (First-Class Conflict detected on R_retro!)
            Note over Main: Mainline @ is NEVER touched or rebased onto R_retro!
            Lock->>WsRetro: jj workspace forget ws-retro-<jobId> + rm dir (KEEP R_retro change in repo for inspection!)
            Runner->>Store: Mark job status="conflict_pending", conflictedChangeId=R_retro, conflictedFiles=[...]
            Runner-->>Runner: Emit _fm_agent_os/growth_event (outcome="conflict_pending") + audit warning
        else hasConflicts == false (Clean fast-forward / clean rebase)
            Lock->>Main: Advance mainline base to R_retro (rebase empty @ onto R_retro or update-stale)
            Lock->>WsRetro: jj workspace forget ws-retro-<jobId> + rm dir
            Runner->>Store: Mark job status="completed", integratedChangeId=R_retro
            Runner-->>Runner: Overlay SkillRegistry + queue [Growth Notice] + emit _fm_agent_os/growth_event
        end
    end
```

#### 競合保留時の状態不変条件
1. **本線 `@` の無傷保証**: `jj rebase -r <R_retro> -d <C_main>` は隔離コミット `R_retro` 側のみを移動させるため、仮に `R_retro` 上で `conflict: true` が発生しても、Bot ホーム本線のワーキングコピー `@` および `@-` は一切変更されず、`jj log -r @` の `conflict` は `false` のまま保たれる。
2. **変更の保全と可視化**: 競合した `R_retro` は `jj abandon` せずリポジトリ内に孤立コミットとして残し、`ws-retro-<jobId>` ワークスペース登録と物理ディレクトリのみを `jj workspace forget` ＋削除する。
3. **`job_<jobId>.json` 記録項目**:
   - `"status": "conflict_pending"`
   - `"conflictedChangeId": "<12桁 change_id>"`
   - `"conflictedCommitId": "<commit_id>"`
   - `"conflictedFiles": ["profiles/reviewer/skills/foo/SKILL.md", ...]`
   - `"errorMessage": "CONFLICT_PENDING: Concurrent edit detected on mainline; preserved in change <id> without modifying mainline working copy."`
4. **通知と確認手段**: ACP 通知 `_fm_agent_os/growth_event`（`outcome: "conflict_pending"`）を送出し、CLI `/growth`（`_fm_agent_os/growth_timeline`）の出力末尾に保留中 `conflict_pending` ジョブ一覧（対象ファイルと `conflictedChangeId`）を表示する。次回のデーモン再起動時も `status == "conflict_pending"` のジョブは自動再実行せず保留状態を維持する。

---

## 3. `SessionKey(personaId, contextId)` と常駐 `ActorSessionManager`（`REQ-11`, `REQ-12`）

D-815: `SessionKey(personaId, contextId)` `ActorSessionManager`（並行プロンプト・同一セッション排他・Clock DI アイドル退避と透過復元）（[REQ-11], [REQ-12]）

### 3.1 `SessionKey` 型定義（`packages/agent_kernel/lib/src/session_key.dart`）

```dart
/// Logical identity of a long-lived persona conversation or task session ([D-815]).
final class SessionKey {
  factory SessionKey({
    required String personaId,
    required String contextId,
  }) {
    final normalizedPersona = personaId.trim().isEmpty
        ? 'default'
        : personaId.trim();
    final normalizedContext = contextId.trim();
    if (normalizedContext.isEmpty) {
      throw ArgumentError.value(
        contextId,
        'contextId',
        'SessionKey.contextId must not be empty.',
      );
    }
    return SessionKey._(
      personaId: normalizedPersona,
      contextId: normalizedContext,
    );
  }

  const SessionKey._({
    required this.personaId,
    required this.contextId,
  });

  /// `'default'` in Mode B default persona, `<id>` in sub-persona, or `'mode_a'` in Mode A.
  final String personaId;

  /// Logical channel/task identifier, e.g. `'chat:main'`, `'card:01'`, `'task:t1'`,
  /// or `'session:<sessionId>'` when caller did not specify `fm_agent_os/contextId`.
  final String contextId;

  /// Canonical string form `<personaId>::<contextId>`.
  String get canonicalKey => '$personaId::$contextId';

  /// Deterministic, collision-free filename stem `<safePersona>__<safeCtxPrefix>__<sha256_12>`
  /// used under `<stateRootDir>/.agent_os/sessions/<encodedFileStem>.jsonl`.
  String get encodedFileStem { ... }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'personaId': personaId,
        'contextId': contextId,
        'canonicalKey': canonicalKey,
      };
}
```

#### `SessionKey` の決定規則（Mode A 後方互換と明示 `contextId` 復元の両立）
- `session/new` の `params._meta["fm_agent_os/contextId"]` が非空文字列として指定された場合:
  - `personaId` は Mode B/C では実効 `personaId`（`'default'` または `<id>`）、Mode A では `'mode_a'`。
  - `contextId` は指定文字列（例: `'chat:main'`, `'card:fix-bug'`）。
  - 同一 `<stateRootDir>` 上で既に同一 `SessionKey` のアクティブセッションまたは退避済み `.agent_os/sessions/<encodedFileStem>.jsonl` が存在し、`params._meta["fm_agent_os/resume"] != false`（既定 `true`）であれば、新規空セッションを作る代わりに既存セッション（元の `sessionId`・履歴・`PageTable`・`JjTxContext`）を透過ロードして返す（`result._meta["fm_agent_os/restored"] = true`）。
- `params._meta["fm_agent_os/contextId"]` が省略された場合:
  - 新規発行した `sessionId` を用いて `contextId = 'session:$sessionId'` とする。これにより既存の Mode A テストや複数無名 `session/new` 呼び出しは従来どおり毎回独立した新規セッションとなり、同時に `sessionId` 指定でのアイドル退避・`_fm_agent_os/session_resume` からも一意に特定できる。

### 3.2 `ActorSessionManager` の並行実行・排他・アイドル退避制御（`packages/agent_runtime/lib/src/actor_session_manager.dart`）

```dart
class ActorSessionManager {
  ActorSessionManager({
    required this.providerQueue,
    required this.repoLockRegistry,
    required this.jobScheduler,
    DateTime Function()? clock,
    this.sessionIdleEvictThreshold = const Duration(minutes: 30),
    this.snapshotIdleReloadThreshold = const Duration(minutes: 15),
  }) : _clock = clock ?? DateTime.now;

  final ProviderExecutionQueue providerQueue;
  final JjRepositoryLockRegistry repoLockRegistry;
  final BackgroundJobScheduler jobScheduler;
  final DateTime Function() _clock;
  final Duration sessionIdleEvictThreshold;
  final Duration snapshotIdleReloadThreshold;
```

1. **異なるセッション間の非同期並行実行**:
   - `AcpServer` の JSON-RPC ディスパッチャは、1 本の `session/prompt` 完了を待ってから次の受信メッセージを読む直列ループではなく、受信リクエストごとに非同期タスクを起動してレスポンスを `id` 単位で返却する（既に `session/cancel` 受付のため非同期ディスパッチ構造を持つ）。
   - `SessionKey`（および `sessionId`）が異なる 2 つのセッション（例: `reviewer::card:01` と `architect::chat:main`、または `default::task:bg` と `default::chat:fg`）への `session/prompt` は同時にアクティブ実行できる。
2. **同一セッションへの同時 `session/prompt` / `session_resume` の即時排他**:
   - 各アクティブセッションは `bool isPromptActive` と `CancellationToken? activeTurnCancelToken` を持つ。
   - `isPromptActive == true` のセッションに対して 2 つ目の `session/prompt` または `_fm_agent_os/session_resume` が到着した場合、暗黙キューイングで状態を混ぜるのではなく、即座に JSON-RPC エラー `-32000`（`data: SyscallError(code: ECONFLICT, reason: 'PROMPT_ALREADY_ACTIVE', ...)`）を返す。`session/cancel` は `isPromptActive == true` の間いつでも受理し `activeTurnCancelToken.cancel()` を発火させる。
3. **Clock DI 対応のアイドル退避（Eviction）と透過再ロード（`TA-03`）**:
   - 各セッションはターン完了時および状態変更時に `lastActiveAt = _clock().toUtc()` を更新し、モード B/C（および永続化有効セッション）ではターン境界ごとに `SessionSnapshotStore.save(...)` で `<stateRootDir>/.agent_os/sessions/<encodedFileStem>.jsonl` を原子的更新する。
   - `sweepIdleSessions()`（定期タイマーおよび `session/new` / `_fm_agent_os/status` 時に評価、テストからは直接呼び出し可能）は、`!session.isPromptActive && session.activeChildCount == 0 && _clock().toUtc().difference(session.lastActiveAt) >= sessionIdleEvictThreshold` を満たすセッションを `SessionSnapshotStore.save(...)` した上でオンメモリ `_activeSessions` マップから解放（Evict）し、`<stateRootDir>/.agent_os/sessions/index.json`（`sessionId -> encodedFileStem`, `canonicalKey -> encodedFileStem`）を更新する。
   - Evict 済みの `sessionId` に対して後から `session/prompt`、`_fm_agent_os/status`、`_fm_agent_os/context_reload`、または同一 `SessionKey` の `session/new` が届いた場合、`ActorSessionManager` は `index.json` から該当スナップショットを透過的にオンメモリへ再ロードし、呼び出し元からは切断を意識せず継続利用できる。

---

## 4. デーモン共有 `ProviderExecutionQueue` と 1 ステップ境界割り込み（`REQ-11`, `REQ-13`, `TA-01`, `TA-02`）

D-816: デーモン単一共有 `ProviderExecutionQueue`（`TA-01`）・`sys_llm_chat` 1 ステップ境界優先割り込み・`_fm_agent_os/status` `providerQueue` 露出（`TA-02`）（[REQ-11], [REQ-13]）

### 4.1 `ExecutionPriority` と優先度付与規則（`packages/agent_kernel/lib/src/execution_priority.dart`, `TA-02`）

```dart
/// Scheduling priority for LLM inference steps across concurrent actors and background jobs ([D-816]).
enum ExecutionPriority implements Comparable<ExecutionPriority> {
  /// Interactive foreground user chat (`session/prompt` without background task binding).
  high(weight: 300, wireName: 'high'),

  /// Background task / card execution or Ring 3 child sub-agent worker inference.
  normal(weight: 200, wireName: 'normal'),

  /// Post-task `RetrospectiveRunner` and sleep/memory consolidation jobs.
  low(weight: 100, wireName: 'low');

  const ExecutionPriority({required this.weight, required this.wireName});

  final int weight;
  final String wireName;

  @override
  int compareTo(ExecutionPriority other) => weight.compareTo(other.weight);

  static ExecutionPriority? tryParse(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'high' => ExecutionPriority.high,
      'normal' => ExecutionPriority.normal,
      'low' => ExecutionPriority.low,
      _ => null,
    };
  }
}
```

#### Phase 3 時点での決定論的 `ExecutionPriority` 付与規則（`TA-02`）
`sys_llm_chat` 呼び出し時の実効優先度は以下の規則で決定する：
1. **Ring 3 子ワーカープロセス（`pcb.pid != 1`）からのホスト中継 `sys_llm_chat`**:
   - 親セッションが `low`（内省等）であれば `low`、それ以外は **`ExecutionPriority.normal`**（対話フロントの `high` をブロックし続けないため）。
2. **`RetrospectiveRunner` / 記憶蒸留ジョブ（`SessionRunPhase.retrospective` / `SessionRunPhase.memoryConsolidate`）**:
   - 常に **`ExecutionPriority.low`**。
3. **ルートプロセス（`pcb.pid == 1`）の `session/prompt` / `session_resume` ターン**:
   - `params._meta["fm_agent_os/priority"]` に `'high' | 'normal' | 'low'` が明示指定されていればその値（不正文字列は `-32602 invalidParams`）。
   - 未指定時、`params._meta["fm_agent_os/taskId"]` が指定されている場合、または `SessionKey.contextId` が `'task:'` もしくは `'card:'` プレフィックスで始まる場合は **`ExecutionPriority.normal`**。
   - 上記以外の通常対話 `session/prompt` / `session_resume` は **`ExecutionPriority.high`**。

### 4.2 プロバイダ別並列度設定（`models.json` 拡張）と既定値

`ProviderModelsConfig`（`packages/agent_drivers/lib/src/llm/models_config.dart`）に任意フィールド `int? maxConcurrentRequests` を追加する。

- **プロバイダ別既定並列度（`LlmProviderId` 全 7 種・`maxConcurrentRequests` 未指定時）**:
  - ローカル / 互換 2 プロバイダ（`local-ollama`, `openai-compat`）: **`1`**（ローカル GPU / VRAM スラッシングや LM Studio / llama.cpp / vLLM ローカルサーバーのタイムアウトを防止）
  - クラウド 5 プロバイダ（`openrouter`, `openai`, `gemini`, `ollama-cloud`, `nous-portal`）: **`4`**
  - ※ Anthropic Claude や DeepSeek 等のモデルは独立した `LlmProviderId` 列挙値ではなく `openrouter`（または `openai-compat` 等）経由の `<providerId>/<modelName>` としてルーティングされるため、並列度制御はその実効 `LlmProviderId.id` バケットに従う。
- **異常値検証（Fail-Closed フォールバック）**:
  - `models.json` の `maxConcurrentRequests` に `0` 以下・非整数・負数が指定された場合、起動またはリロード時に `stderr` と構造化監査ログへ警告（`INVALID_MAX_CONCURRENT_REQUESTS`）を記録し、そのプロバイダの既定値（ローカル / 互換 2 種は `1`、クラウド 5 種は `4`）へフォールバックする（無制限並列化や `0` デッドロックには絶対しない）。

### 4.3 デーモン単一共有 `ProviderExecutionQueue` の構造と 1 ステップ境界調停（`TA-01`）

```dart
/// Lease returned by [ProviderExecutionQueue.acquire]; MUST be released in a `finally` block.
abstract interface class ProviderQueueLease {
  String get providerId;
  ExecutionPriority get priority;
  Duration get waitedDuration;
  void release();
}

/// Snapshot of a single provider's queue state exposed via `_fm_agent_os/status` (`TA-02`).
class ProviderBucketStatus {
  const ProviderBucketStatus({
    required this.providerId,
    required this.maxConcurrent,
    required this.inFlightCount,
    required this.maxObservedInFlight,
    required this.queuedHigh,
    required this.queuedNormal,
    required this.queuedLow,
    required this.completedStepsTotal,
  });

  final String providerId;
  final int maxConcurrent;
  final int inFlightCount;
  final int maxObservedInFlight;
  final int queuedHigh;
  final int queuedNormal;
  final int queuedLow;
  final int completedStepsTotal;

  int get totalQueued => queuedHigh + queuedNormal + queuedLow;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'maxConcurrent': maxConcurrent,
        'inFlightCount': inFlightCount,
        'maxObservedInFlight': maxObservedInFlight,
        'completedStepsTotal': completedStepsTotal,
        'queuedByPriority': <String, int>{
          'high': queuedHigh,
          'normal': queuedNormal,
          'low': queuedLow,
        },
      };
}

/// Daemon-wide priority execution queue arbitrating `sys_llm_chat` 1-step calls per provider ([D-816]).
class ProviderExecutionQueue {
  ProviderExecutionQueue({
    Map<String, int>? configuredMaxConcurrency,
    DateTime Function()? clock,
  });

  /// Updates configured limits from merged `ModelsConfig` without dropping active leases or waiters.
  void applyModelsConfig(ModelsConfig config);

  /// Acquires 1 execution slot for [providerId] ordered by `(priority DESC, arrivalSeq ASC)`.
  ///
  /// If [cancelToken] is already cancelled or becomes cancelled while waiting in the queue,
  /// removes the waiter immediately WITHOUT consuming a slot and throws
  /// `LlmDriverException(code: SyscallErrorCode.ecancelled, message: 'Cancelled while queued...')`.
  Future<ProviderQueueLease> acquire({
    required String providerId,
    required ExecutionPriority priority,
    CancellationToken? cancelToken,
    String? debugOwnerId,
  });

  /// Returns diagnostic status for all initialized/configured providers (`TA-02`).
  Map<String, ProviderBucketStatus> snapshotStatus();
}
```

#### 所有・注入配線（`TA-01` 必須要件）と 1 ステップ境界割り込み動作
1. **デーモン単一インスタンス共有（`TA-01`）**:
   - `ProviderExecutionQueue` はセッションごとの `LlmRouter` 内部で `ProviderExecutionQueue()` を孤立生成しては**ならない**（単体テストでのフォールバックを除く）。
   - `AcpServer` が起動時に **1 個の `ProviderExecutionQueue`** を生成し、`ActorSessionManager` 経由で全セッションの `KernelBootstrap` → `LlmRouter(executionQueue: daemonQueue)`、Ring 3 子ワーカーのホスト側 `sys_llm_chat` 中継（親 `SyscallGate` 上の同一 `LlmRouter` を通る）、および `BackgroundJobScheduler` → `RetrospectiveRunner` へ**同一インスタンス**を注入する。
2. **獲得・解放スコープ（厳密な `sys_llm_chat` 1 ステップ単位）**:
   - `buildLlmChatSyscallDefinition`（`packages/agent_drivers/lib/src/llm/llm_router.dart`）において、`LlmChatRequest`（`chatRequest`）構築および `beforeLlmRequest` フック実行後・**`router.chatStream(chatRequest, cancelToken: execContext.context.cancelToken)` 呼び出し直前** に `final lease = await executionQueue.acquire(providerId: model.provider.id, priority: effectivePriority, cancelToken: execContext.context.cancelToken);`（`model` は `ModelIdentifier`、`model.provider.id` は `LlmProviderId.id`）を獲得し、`try { await for (final event in router.chatStream(...)) { ... } } finally { lease.release(); }` で当該 1 ステップの HTTP ストリーム完了・例外・キャンセル直後に**即座に解放**する。
   - これにより、`normal` または `low` のバックグラウンドジョブが 10 ステップの ReAct ループを実行中でも、Step $k$ の `sys_llm_chat` ストリームが完了してツール実行（`sys_read_lines` / `sys_write_file` / `sys_edit_block` / `sys_exec` 等）に移った瞬間にスロットが空く。その間に待機していた `high` の対話チャットは `queuedHigh` 先頭から直ちにスロットを獲得し、バックグラウンドジョブの Step $k+1$ は対話チャットのステップ完了後に再開する（協調的ステップ境界プリエンプション）。
3. **待機中キャンセル（`session/cancel`）のゼロリーク保証**:
   - キュー待機中のリクエストに対して `cancelToken` が発火した場合、`CancelableCompleter` 相当のリスナーが待機キューから該当エントリを O(1)/O(N) で即時除去し、実行枠を一度も消費せず `SyscallErrorCode.ecancelled` で終了させる。残りの待機エントリの順序や `inFlightCount` は一切乱れない。

### 4.4 `_fm_agent_os/status` への `providerQueue` 診断露出（`TA-02`）

`packages/agent_acp/lib/src/acp_server.dart` の `_onStatus` を拡張し、`E2` 統合テストおよび運用監視から `sleep` 推測なしでキュー状態を観測できるようにする。

- **`sessionId` 指定時**: 既存の全返却フィールド（`sessionId`, `model`, `modeId`, `jjChangeId`, `jjOpId`, `txState`, `baseOpId`, `parentChangeId`, `totalTokensUsed`, `activeChildProcesses`, `spawnedChildrenCount`, ページング統計）を **100% 維持** した上で、以下のフィールドを追加する：
  ```json
  {
    "sessionId": "sess_1",
    "sessionKey": { "personaId": "reviewer", "contextId": "chat:main", "canonicalKey": "reviewer::chat:main" },
    "runPhase": "task",
    "snapshotGeneration": 1,
    "suspended": false,
    "pendingInput": null,
    "providerQueue": {
      "local-ollama": {
        "maxConcurrent": 1,
        "inFlightCount": 1,
        "maxObservedInFlight": 1,
        "completedStepsTotal": 3,
        "queuedByPriority": { "high": 1, "normal": 0, "low": 1 }
      }
    }
  }
  ```
- **`sessionId` 省略時（デーモン全体診断モード）**: `params` に `sessionId` キーが含まれない（または `null`）場合はエラーにせず、`{ "daemonPid": pid, "activeSessionCount": n, "evictedSessionCount": m, "providerQueue": { ... }, "backgroundJobs": { "pending": p, "running": r, "conflictPending": c } }` を返す（存在しない非空文字列 `sessionId` が渡された場合は既存どおりエラーを返す）。

---

## 5. 構造化停止理由（`StopReason`）と再起動耐性 `SessionSnapshotStore` / Resume（`REQ-12`, `TA-04`）

D-817: 構造化停止理由（`StopReason` / `sys_request_input` / `sys_report_blocked`）・孤立 `tool_call_id` 閉鎖・署名非破壊 `SessionSnapshotStore` と再起動 Resume（`TA-04`）（[REQ-12]）

※ `30_requirement.md` §7.3 注記 2 に従い、本計画の Suspend / Resume は Phase 4 のカンバン `card.md` 永続層に一切依存せず、`SessionSnapshotStore`（`.agent_os/sessions/`）と ACP / CLI インターフェースのみで単体完結させる。

### 5.1 `StopReason`・`PendingInputRequest`・`BlockReport` 型（`packages/agent_kernel/lib/src/stop_reason.dart`）

```dart
/// Fine-grained turn termination reason recorded in `TurnResult` and `turnSummary` ([D-817]).
enum StopReason {
  /// Model completed the turn naturally without further tool calls.
  endTurn('end_turn', acpStopReason: 'end_turn', isSuspended: false),

  /// Agent called `sys_request_input` and suspended waiting for human/caller answer.
  needsInput('needs_input', acpStopReason: 'end_turn', isSuspended: true),

  /// Agent called `sys_report_blocked` (`dependency` or `environment`) and suspended.
  blocked('blocked', acpStopReason: 'end_turn', isSuspended: true),

  /// Agent called `sys_report_blocked(blockerType: 'replan_required')` and suspended.
  replanRequired('replan_required', acpStopReason: 'end_turn', isSuspended: true),

  /// Step limit (`maxTurns`) or token/cost quota reached.
  quotaExceeded('quota_exceeded', acpStopReason: 'max_tokens', isSuspended: false),

  /// Explicit `session/cancel` or `CancellationToken`.
  cancelled('cancelled', acpStopReason: 'cancelled', isSuspended: false),

  /// Provider safety/policy refusal.
  refusal('refusal', acpStopReason: 'refusal', isSuspended: false);

  const StopReason(
    this.wireName, {
    required this.acpStopReason,
    required this.isSuspended,
  });

  final String wireName;

  /// Standard ACP v1 `PromptResponse.stopReason` (`"end_turn" | "max_tokens" | "cancelled" | "refusal"`).
  final String acpStopReason;

  /// Whether the session enters the resumable `suspended` state.
  final bool isSuspended;
}

class PendingInputRequest {
  const PendingInputRequest({
    required this.requestId,
    required this.question,
    this.options = const <String>[],
    required this.contextSummary,
    this.targetActor,
    required this.requestedAtUtc,
  });

  final String requestId;
  final String question;
  final List<String> options;
  final String contextSummary;
  final String? targetActor;
  final String requestedAtUtc;

  Map<String, dynamic> toJson() => ...;
}

class BlockReport {
  const BlockReport({
    required this.reportId,
    required this.reason,
    required this.blockerType, // 'dependency' | 'replan_required' | 'environment'
    this.details,
    required this.reportedAtUtc,
  });

  final String reportId;
  final String reason;
  final String blockerType;
  final String? details;
  final String reportedAtUtc;

  Map<String, dynamic> toJson() => ...;
}
```

### 5.2 構造化停止システムコール 2 種と孤立 `tool_call_id` 完全閉鎖プロトコル（`PT-02` Q2.2）

`packages/agent_runtime/lib/src/structured_stop_syscalls.dart` に以下の 2 システムコールを定義する。モード A の既存 32 ツール構成を変えないため、これらは **モード B / C の Task Phase（`agentHomeDir != null && runPhase == SessionRunPhase.task`）** または `KernelBootstrapConfig.enableStructuredStopSyscalls == true` 指定時のみ登録・ツール露出する。

#### 1) `sys_request_input`（必須権限: `CapRight.llmInfer`）
- **引数スキーマ**:
  - `question` (`string`, 必須): 空文字列・空白のみの場合は `EINVAL: EMPTY_INPUT_QUESTION`（`recoverable: true`）を返し、ターンを終了せずモデルに再試行させる。
  - `options` (`array<string>`, 任意, 最大 10 件): 選択肢リスト。
  - `contextSummary` (`string`, 必須): 再開時や人間に提示する現在の進捗・前提要約（空の場合は `EINVAL: EMPTY_CONTEXT_SUMMARY`）。
  - `targetActor` (`string`, 任意): `'user'`（既定）または将来拡張用の宛先識別子。
- **正常戻り値**: `ok: true`, `value: { "status": "suspended_for_input", "requestId": "req_<seq>", "question": ... }`。

#### 2) `sys_report_blocked`（必須権限: `CapRight.llmInfer`）
- **引数スキーマ**:
  - `reason` (`string`, 必須): 空文字列・空白のみの場合は `EINVAL: EMPTY_BLOCK_REASON`（`recoverable: true`）。
  - `blockerType` (`string`, 必須): **`'dependency' | 'replan_required' | 'environment'`** のいずれか。これ以外の値は `EINVAL: INVALID_BLOCKER_TYPE`（`recoverable: true`）を返し、ターンを終了しない。
  - `details` (`string`, 任意): エラー出力や不足している前提条件の詳細。
- **正常戻り値**: `ok: true`, `value: { "status": "suspended_blocked", "reportId": "blk_<seq>", "blockerType": ... }`（`blockerType == 'replan_required'` の場合は `StopReason.replanRequired`、それ以外は `StopReason.blocked` に遷移）。

#### 3) `LeadAgent.runTurn` における孤立 `tool_call_id` 完全閉鎖手順（必須不変条件）
LLM が 1 回の `CanonicalAssistantTurn` 内で複数の `toolCalls`（例: `[call_1: sys_read_lines, call_2: sys_request_input, call_3: sys_write_file]`）を同時発行した場合に、そのままループを `break` すると `call_2` や `call_3` に対応する `CanonicalToolResultTurn` が欠落し、Resume 後の次回 LLM 呼び出しで上流 API（`openai`, `gemini`, `openrouter` 経由の Anthropic Claude 等）が `HTTP 400 (orphan tool_call_id / missing tool_result)` で失敗する（`PT-02` Q2.2 実測確認済み）。これを 100% 防止するため、`LeadAgent.runTurn` は以下の手順を実行する：

1. `call_i`（`sys_request_input` または `sys_report_blocked`）が `ok: true` で成功したら、まず **`call_i` 自身の `CanonicalToolResultTurn(canonicalCallId: call_i.canonicalCallId, toolName: call_i.name, content: ..., isError: false)`** を通常どおり `pcb.memory.appendToolResultTurn(...)` で Segment 1 に追加する。
2. 同じステップの後続に未実行の `canonicalCalls.sublist(i + 1)` が残っている場合、それら**すべて**に対して以下の JSON 文字列を `content` に持つ合成中断 `CanonicalToolResultTurn(canonicalCallId: trailing.canonicalCallId, toolName: trailing.name, content: skippedJson, isError: true)` を `pcb.memory.appendToolResultTurn(...)` で Segment 1 に追加し、`assistant.toolCalls` と `tool` 結果の 1 対 1 ペアリングを完全に閉じる：
   ```json
   {
     "ok": false,
     "error": {
       "code": "ECANCELLED",
       "reason": "SKIPPED_DUE_TO_TURN_SUSPEND",
       "message": "Skipped because earlier tool call in the same step suspended the turn.",
       "recoverable": true
     }
   }
   ```
3. その上で当該ステップのループを終了し、`TurnResult(stopReason: StopReason.needsInput /* or blocked / replanRequired */, pendingInput: ..., blockReport: ...)` を返す。この時点でプロセスは終了（失敗）ではなく `suspended = true` 状態となり、`BackgroundJobScheduler` の完了後内省トリガーは Resume 完走まで発火を保留する。

#### 4) ACP `session/prompt` / `_fm_agent_os/session_resume` 応答スキーマ（`TA-04`）
ACP v1 標準クライアントとの互換性を 100% 保つため、ルートの `stopReason` は ACP 標準列挙値を維持し、構造化停止の詳細は `_meta["fm_agent_os/turnSummary"]` に格納する：

```json
{
  "stopReason": "end_turn",
  "_meta": {
    "fm_agent_os/turnSummary": {
      "stopReasonDetail": "needs_input",
      "suspended": true,
      "sessionId": "sess_1",
      "sessionKey": {
        "personaId": "reviewer",
        "contextId": "card:01",
        "canonicalKey": "reviewer::card:01"
      },
      "pendingInput": {
        "requestId": "req_0004",
        "question": "認証トークンの有効期限は 15 分と 60 分のどちらにしますか？",
        "options": ["15m", "60m"],
        "contextSummary": "JWT ミドルウェア実装中。リフレッシュ仕様の確認待ち。",
        "targetActor": "user",
        "requestedAtUtc": "2026-11-29T07:30:00.000Z"
      },
      "blockReport": null,
      "totalTokensUsed": 4820,
      "activePages": 6
    }
  }
}
```

### 5.3 `SessionSnapshotStore` JSONL スキーマと 7 単調カウンタ・署名非破壊永続化（`PT-02` Q2, `TA-04`）

`packages/agent_drivers/lib/src/session/session_snapshot_store.dart` は、`<stateRootDir>/.agent_os/sessions/<encodedFileStem>.jsonl`（一時ファイル `.tmp` 書込＋原子的リネーム）および同ディレクトリの `index.json` を管理する。`stateRootDir` は `[D-803]` に従い、モード B/C では `<agentHomeDir>`、モード A では `<targetWorkspaceDir>` とする。

#### 1) JSONL レコード構成（1 行目 `header` ＋ `turn` 行群 ＋ `page` 行群）

1. **`recordType: "header"`（1 行目）**:
   ```json
   {
     "recordType": "header",
     "schemaVersion": 1,
     "savedAtUtc": "2026-11-29T07:30:00.120Z",
     "sessionId": "sess_1",
     "sessionUuid": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
     "sessionKey": { "personaId": "reviewer", "contextId": "card:01" },
     "modeId": "code",
     "executionRoots": {
       "mode": "mode_c",
       "targetWorkspaceDir": "E:\\work\\app-repo",
       "agentHomeDir": "E:\\bots\\team-home",
       "personaId": "reviewer",
       "personaDir": "E:\\bots\\team-home\\profiles\\reviewer",
       "isTargetDerivedFromAgentHome": false,
       "stateRootDir": "E:\\bots\\team-home"
     },
     "workspaceBinding": {
       "jjWorkspaceName": "default",
       "jjWorkspaceRoot": "E:\\work\\app-repo"
     },
     "jjTxContext": {
       "state": "active",
       "baseOpId": "8f3a...",
       "parentChangeId": "kpqvunts1234",
       "workingChangeId": "mzvwutvl5678",
       "currentOpId": "9b1c...",
       "anchorWorkingChangeId": "mzvwutvl5678",
       "pendingWorkerChangeIds": [],
       "allowedCheckpointOpIds": ["8f3a...", "9b1c..."]
     },
     "counters": {
       "leadTurnCounter": 2,
       "canonicalCallSeq": 7,
       "memoryCurrentTurnNumber": 6,
       "pageNextHistorySeq": 8,
       "pageNextSwapSeq": 2,
       "swappedDirtyPagesTotal": 1,
       "syscallGateSeqCounter": 14
     },
     "modelState": {
       "sessionSelectedModel": "openrouter/anthropic/claude-sonnet-4",
       "cliExplicitModel": null
     },
     "quotaUsage": {
       "totalSyscallsExecuted": 12,
       "totalTokensUsed": 4820,
       "costMicroUsdUsed": 14500
     },
     "suspendState": {
       "suspended": true,
       "stopReasonDetail": "needs_input",
       "pendingInput": { ... },
       "blockReport": null
     },
     "pendingGrowthNotices": []
   }
   ```
   - ※ `quotaUsage` は `QuotaConsumption`（`packages/agent_kernel/lib/src/quota.dart`）の累積消費フィールド（`totalSyscallsExecuted`, `totalTokensUsed`, `costMicroUsdUsed`、および設定済み時は `startedAtUtc`）を保存・復元する（1 ターン内カウンタ `syscallCountInTurn` やアクティブ子プロセス予約分はサスペンド境界時点で `0`）。
2. **`recordType: "turn"`（`VirtualContextMemory.historySegment.turns` の全要素、順序保持）**:
   - `index` および実コード `sealed class CanonicalTurn`（`packages/agent_kernel/lib/src/context_memory.dart`）の **全 4 派生型** を判別タグ `turnType` 付きで完全シリアライズする：
     1. `CanonicalUserTurn(text)` (`turnType: "user"`)
     2. `CanonicalAssistantTurn(originProvider, originModel, content, thoughtText, rawReasoningDetails, toolCalls)` (`turnType: "assistant"`、各要素 `CanonicalToolCall(canonicalCallId, name, arguments)`)
     3. `CanonicalToolResultTurn(canonicalCallId, toolName, content, isError)` (`turnType: "tool_result"`、Clean Page Evict `[D-207]` により `content` が Page Stub 文字列へインプレース置換済みのターンを含む)
     4. **`CanonicalSummaryTurn(summaryPageId, swapBatchId, text)`** (`turnType: "summary"`、Dirty Swap `[D-317]` で退避された Turn Group を置換した構造化要約ターン；退避された元ターン群の実体は `JsonlDirtySwapStore` 側の `<stateRootDir>/.agent_os/swap/<safeSessionId>/pid_1/pages.jsonl` と `swapBatchId` / `summaryPageId` で結合する)
3. **`recordType: "page"`（Segment 0 `pg_0000` を除く `PageTable` 内の全 `ContextPage` エントリ、`PT-02` Q2.4）**:
   - Evict 済み Clean Page（`resident: false`, `cleanSource: CleanPageSourceMeta`［`sourceKind`, `syscallName`, `virtualPath`, `replayArgs`, `readSha256`, `readCommitId` 等］）および Swap 済み Dirty Page / Summary Page（`resident: false` または `historyTurnIndex: null`, `swapMeta: DirtySwapMeta`［`swapBatchId`, `summaryPageId`, `pid`］）を含む全 `ContextPage`（`packages/agent_kernel/lib/src/context_pager.dart`）を完全シリアライズする。復元時は新しい `CompiledContextSnapshot` から Segment 0（`pg_0000`）を再計算し、Segment 1 の全 `ContextPage` と `_nextHistorySeq` / `_nextSwapSeq` / `_swappedDirtyPagesTotal` を `VirtualContextMemory.restoreFromSnapshot(...)` で厳密復元する。

#### 2) 7 単調カウンタと `sessionId` / `JjTxContext` 復元の必須保証（`PT-02` Q2.1, `TA-04`）
復元時には以下を漏れなく元の値へセットする：
1. **`sessionId` と `sessionUuid`**: 元の文字列をそのまま引き継ぐ（`CanonicalIrProjector.normalizeToolCallId` の 9 文字 Base62 ハッシュ変化によるプロンプトキャッシュ全失効と、`JsonlDirtySwapStore` パス不一致を防ぐため、Resume 時に新しい `sessionId` を採番してはならない）。
2. **7 個の単調カウンタ**:
   - `LeadAgent._turnCounter`
   - `LeadAgent._canonicalCallSeq`（`sc_0001` 等へのリセットによる Anthropic `tool_use ids must be unique` `HTTP 400` を防止）
   - `VirtualContextMemory._currentTurnNumber`（`0` リセットによる `lastUsedTurn` 逆転・直近ページ誤 Evict を防止）
   - `PageTable._nextHistorySeq`（`pg_XXXX` 重複防止）
   - `PageTable._nextSwapSeq`（`swap_XXXX` 重複防止）
   - `PageTable._swappedDirtyPagesTotal`
   - `SyscallGate._seqCounter`（`.agent_os/io_spill/<safeSession>/<seq>_<syscall>.txt` の既存スピルファイル上書き破壊を防止！）
3. **`JjTxContext` とワークスペース参照（`TA-04`）**:
   - `header.workspaceBinding` の `jjWorkspaceRoot` が実在しかつ有効な `.jj` ワークスペースであることを検証した上で、`pcb.jjContext.restoreFromJson(header.jjTxContext)` を実行する。
   - `TxState.active` でサスペンドしていたセッションは Resume 後も `TxState.active` と `workingChangeId` / `baseOpId` / `parentChangeId` をそのまま引き継ぐため、再開後の `sys_write_file` / `sys_edit_block` 等で余分な `jj new` が切られることなく同一作業コミット上で編集を継続し、完了時の `sys_tx_squash` や `sys_tx_rollback` も中断前と全く同じ `baseOpId` に対して機能する。

#### 3) 暗号署名フィールド非破壊の選択的 `SecretRedactor`（`PT-02` Q2.3）
`CanonicalAssistantTurn.rawReasoningDetails` には上流モデル（`openrouter` 経由の Anthropic `thinking.signature`、`gemini` の `thoughtSignature` / `thought_signature`、`openai` の `reasoning.encrypted` 内 `data` 等）の Base64 暗号署名トークンが格納される。`SecretRedactor._genericSkKeyPattern`（`sk-[A-Za-z0-9_-]{16,}`）を JSON 全体に無差別適用すると、Base64 文字列中の偶発的な `sk-...` 部分列が `[REDACTED:...]` に置換され、Resume 後の API 送信で `HTTP 400 Invalid signature` を引き起こす。

そのため `SessionSnapshotStore` は `turn` レコード保存時に **`redactTurnPreservingSignatures(CanonicalTurn turn, SecretRedactor redactor)`** を、`page` レコード保存時に **`redactPagePreservingMeta(ContextPage page, SecretRedactor redactor)`** を適用し、実コードの全平文・引数フィールドを漏れなく保護しつつ暗号署名のみを無改変保持する：
- **Redact 対象（平文・思考・要約・引数フィールド）**:
  - `turn` レコード: `CanonicalUserTurn.text`、`CanonicalAssistantTurn.content`、**`CanonicalAssistantTurn.thoughtText`**、`CanonicalToolCall.arguments`（マップ／リスト内の全文字列値を再帰マスク）、`CanonicalToolResultTurn.content`、**`CanonicalSummaryTurn.text`**、および `CanonicalAssistantTurn.rawReasoningDetails` 内の平文キー（`'text'`, `'thought'`, `'thoughtText'`, `'summary'`, `'reasoning_content'`）の文字列値。
  - `page` レコード: **`CleanPageSourceMeta.replayArgs`**（ツール再実行引数マップ内の全文字列値を再帰マスク）。
- **非破壊保持対象（不透明な暗号署名・暗号化ブロブ：バイト単位無改変）**: `CanonicalAssistantTurn.rawReasoningDetails` 内のキー名が `'signature'`, `'thoughtSignature'`, `'thought_signature'`, `'encrypted_content'` の値、および `type == 'reasoning.encrypted'` オブジェクト内の `'data'` フィールドは文字列置換を行わず完全保持する。

### 5.4 デーモン再起動をまたぐ Resume プロトコル（`_fm_agent_os/session_resume` / CLI `/answer`）

`agent_os_daemon.exe` が一度終了（Kill / OS 再起動）し別 PID の新プロセスとして起動した直後は、オンメモリの `_activeSessions` は空である（`TA-04`）。以下の 2 経路のどちらでもディスク上の `.agent_os/sessions/` から確実に復元・再開できる仕様とする。

#### 経路 A: `_fm_agent_os/session_resume`（1 RPC でディスク復元＋回答注入＋ターン完走まで実行）
- **Request `params`**:
  ```json
  {
    "cwd": "E:\\work\\app-repo",
    "agentHomeDir": "E:\\bots\\team-home",
    "sessionId": "sess_1",
    "personaId": "reviewer",
    "contextId": "card:01",
    "answerText": "60m にしてください。",
    "selectedOption": "60m"
  }
  ```
  - **検索キー規則**: `agentHomeDir` があれば `<agentHomeDir>/.agent_os/sessions/index.json`、なければ `<cwd>/.agent_os/sessions/index.json` を参照する。`sessionId` が指定されていれば `sessionId` で検索し、省略時は `(personaId ?? 'default', contextId)` の `SessionKey` で検索する（両方未指定は `-32602 invalidParams`）。既にオンメモリにロード済みであればそのインスタンスを使用する。
  - **状態検査**:
    - スナップショット不在 → `-32602` (`ENOENT: SESSION_SNAPSHOT_NOT_FOUND`)
    - JSONL 構文エラー・スキーマ不正・必須フィールド欠損 → `-32000` (`EIO: CORRUPTED_SESSION_SNAPSHOT`)
    - `jjWorkspaceRoot` ディレクトリ不在または `.jj` 破損 → `-32000` (`ENOENT: WORKSPACE_MISSING_ON_RESUME`)
    - `suspendState.suspended != true` → `-32000` (`ECONFLICT: SESSION_NOT_SUSPENDED`)
    - `answerText`（および `selectedOption`）が空文字列 → `-32602` (`EINVAL: EMPTY_RESUME_ANSWER`)
  - **再開実行**:
    1. セッション・`VirtualContextMemory`・7 カウンタ・`JjTxContext` を完全復元し、`suspendState` をクリアする。
    2. 回答テキストを構造化フォーマット（例: `[Resume Answer to <requestId>]\nSelected option: 60m\n60m にしてください。`）として通常の `CanonicalUserTurn` で注入し、`LeadAgent.runTurn` を実行する（`session/update` ストリーム通知も通常ターンと同様に `sessionId` で配信する）。
    3. ターン完了後に最新状態を `SessionSnapshotStore.save(...)` し、`session/prompt` と同一構造の `{ "stopReason": ..., "sessionId": ..., "_meta": { "fm_agent_os/turnSummary": ... } }` を返す。

#### 経路 B: `session/new`（同一 `cwd` / `agentHomeDir` + `personaId` + `contextId`）＋ `session/prompt` / CLI `/answer`
- 同一引数で `session/new` を呼ぶと `[D-815]` により退避スナップショットが透過復元され、`result.sessionId`（元の `sessionId`）と `result._meta["fm_agent_os/pendingInput"]` が返る。続けて通常の `session/prompt` または CLI REPL の `/answer <回答テキスト>`（内部で `_fm_agent_os/session_resume` を呼び出す）を実行することで、中断箇所からシームレスに再開できる。
- CLI `acp_cli_client` にはワンショット再開フラグ `--resume-session <sessionId>` および対話コマンド `/answer <text>` を追加する。

---

## 6. 既存全機能の非回帰・7 プロバイダキャッシュ・純粋性・単体 AOT 3 `.exe` 契約（`REQ-13`）

D-818: モード A 100% 後方互換・7 プロバイダキャッシュ Prefix 不変性・`E3-1`〜`E3-5` 純粋性・単体 AOT 3 `.exe` ビルド完結契約（[REQ-13]）

### 6.1 モード A（`--bot-home` 未指定）100% 後方互換チェックリスト
1. `agentHomeDir == null` の場合、`ExecutionRoots.mode == ExecutionMode.modeA` となり、既存の全 CLI フラグ・全 ACP v1 メソッド・全 32 システムコールの名前・引数・戻り値・エラーコードが一切変化しない。
2. モード A では `CapRight.skillGrow` は誰にも付与されず、`sys_request_input` / `sys_report_blocked` / `sys_persona_bootstrap_commit` も非登録となるため、Segment 0 `tools` 配列は既存実装とバイト単位で同一（スキル `0` 件時は `sys_skill_*` 非登録、スキル `>= 1` 件時は登録、`TA-06`）。
3. `ContextAssembler` はモード A では既存の `AgentPrompts.buildLeadInstruction(...)` と同一構造の Segment 0 を生成し、`--bot-home` 未指定セッションに対する不要なトークン増加を `0` に保つ。
4. `JjWorkspaceOps.workspaceNameForPid(pid)` は `sessionShortId` 省略時に `'ws-$pid'` を返し、既存の Stage 3 `jj_workspace_merge_stacked_test.dart` を無修正で 100% パスさせる。
5. `AcpServer._onSessionPrompt` における `boundTask`（`_meta['fm_agent_os/taskId']` / `stack_*`）ワークスペース切替で `origNamespace.withWorkspaceHostRoot(boundTask.workspaceRoot)`（`[D-804]`）を用いることにより、モード A では従来どおり空 ACL（`deniedSubpaths: []`, `readOnlySubpaths: []` で既存の全 Stacked Changes 動作と 100% 互換）を維持し、モード B / C では多層 Path ACL を一切脱落させずに引き継ぐ。

### 6.2 7 LLM プロバイダキャッシュ Prefix 不変性の維持（[llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md)）
1. モード B / C でも Segment 0（`tools` ＋ 6 スロット合成システムプロンプト）・Segment 1（追記専用会話履歴＋`PageTable` 固定長スタブ）・Segment 2（毎ステップ末尾の動的環境変化・`<active_Clean_Pages>`・`[Growth Notice]`）の 3 セグメント構造を厳守する。
2. `LlmProviderId` 全 7 プロバイダ（`openrouter` / `nous-portal`［Anthropic Claude 等の中継モデルを含む］の `cache_control: {"type": "ephemeral"}` ブレークポイント＋`session_id`、`openai` の `prompt_cache_key: sessionUuid`、`gemini` の `v1beta/cachedContents` 明示ハンドル再利用、および `local-ollama` / `ollama-cloud` / `openai-compat`［DeepSeek 互換エンドポイントや `openrouter` 経由の DeepSeek モデル等を含む］の Prefix 一致キャッシュ）ならびに Sticky Provider Routing（`sessionUuid` 固定）をそのまま維持し、Resume 時も元の `sessionUuid` と `sessionId` を復元してキャッシュヒット率を維持する。

### 6.3 `E3-1` 〜 `E3-5` アーキテクチャ純粋性・単体 AOT `.exe` 完結規約（`PT-02` Q3 実測反映）
実装全 WP（および統合検証）において以下の機械検査条件を 1 件の例外もなく満たすことを契約とする：
- **`E3-1`**: `packages/agent_kernel/pubspec.yaml` の依存は純粋ユーティリティ（`collection`, `crypto`, `meta`, `path`）のみ。`packages/agent_kernel/lib/**` 内に `yaml`/`http`/`win32`/`html`/上位パッケージ import、`dart:ffi`/`dart:mirrors`、裸の単語 `stdout`（文字列・コメント内含む）、`HttpClient`/`HttpServer` を一切含めない。
- **`E3-2`**: `jj_driver.dart` の `final AsyncMutex _mutex` マッチ数は厳密に **1 箇所**。`child_isolate_bootstrap.dart` / `sub_agent_worker.dart` 内に `JjDriver` / `jj_driver` を一切含めない。`process_runner.dart` と `agent_prompts.dart` から `agent_drivers` を import しない。
- **`E3-3`**: `agent_os_daemon.dart` 以外のエンジンコードで直接 `stdout.*` や `: stdout` を使わず、CLI 表示クラスはすべて `packages/agent_acp/lib/src/cli/` 配下に配置する。
- **`E3-4` / `E3-5`**: `packages/agent_acp/lib/src/wire/*` および `lib/src/kanban/*` からエンジンパッケージや `package:agent_acp/agent_acp.dart` を一切 import しない。全パッケージの `bin/` / `lib/` に禁止フラグ文字列（`no-ssrf`, `disable-ssrf`, `allow-private-network`, `unsafe-`, `skip-policy`, `bypass-acl`, `inject-crash`）を含めない。
- **単体 AOT `.exe` 3 本のビルドと SDK 非依存動作**:
  1. `mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe`
  2. `mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe`
  3. `mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe`
  - 上記 3 本すべてが `exitCode == 0` でコンパイル完了し、`PATH` から `dart` および `mise` を除外した環境で起動・動作し、かつ `agent_os_daemon.exe` の `stdout` 出力全行が 100% 有効な JSON-RPC 2.0 オブジェクト（NDJSON 汚染ゼロ）であること。

---

## 7. `30_requirement.md` 受入条件（`REQ-10` 〜 `REQ-13`）の具体的確認手順

| REQ ID | 証跡区分 | 具体的な検証手順と期待される観測結果 |
| :--- | :---: | :--- |
| **`REQ-10`** | `E1`, `E3` | **1. `JjRepositoryLockRegistry` 同一 `.jj/repo` 直列化検証 (`E1`)**: Bot ホーム本線と 2 つの派生 `jj workspace`（`<ws>/.jj/repo` ポインタ）に対して同一 `JjRepositoryLockRegistry` から生成した 3 つの `JjDriver` で並列に 20 回の `jj` 書込・履歴参照を発行し、全操作が同一 `AsyncMutex` インスタンス（`identical(m1, m2) == true`）上で FIFO 直列化され、`op_store` エラーや Stale エラー `0` 件で完了することを確認する。<br>**2. セッション横断ワークスペース非衝突検証 (`E1`)**: 同一リポジトリ上の 2 セッション（`sess_a`, `sess_b`）が同時に `pid == 2` の子ワーカー用ワークスペースを割り当てた際、`ws-<shortA>-p2` と `ws-<shortB>-p2` が別名・別ディレクトリで作成され衝突しないこと、かつ `sessionShortId` 省略時の既存ドライバテスト（`ws-2`）も通ることを確認する。<br>**3. 同一ペルソナ内省直列化＆競合保留ガード検証 (`E1`)**: ① 同一 `personaId` の 2 ジョブが並列度 `1` で順番に実行されること、② 内省実行中に本線の同一 `SKILL.md` を手編集して競合を起こした際、本線 `@` の `hasConflicts == false`（コンフリクトマーカー混入ゼロ）が維持されたまま、ジョブが `status: "conflict_pending"`（`conflictedChangeId` 記録あり）へ遷移し `_fm_agent_os/growth_event` で通知されることを確認する。<br>**4. `E3-2` 静的検査 (`E3`)**: `stage3_architecture_and_purity_test.dart` を実行し `jj_driver.dart` の `final AsyncMutex _mutex` 単一宣言検査がパスすることを確認する。 |
| **`REQ-11`** | `E1`, `E2` | **1. `ActorSessionManager` 並行・同一排他・Clock DI 退避復元検証 (`E1`)**: ① 異なる `SessionKey` への並行 `session/prompt` が相互非ブロックで完了すること、② 同一セッションへの同時 `session/prompt` が `-32000` (`ECONFLICT: PROMPT_ALREADY_ACTIVE`) で即排他されること、③ フェイク Clock を `31` 分進めて `sweepIdleSessions()` 実行後に `.agent_os/sessions/*.jsonl` へ退避され、続く `session/prompt`（または同一 `SessionKey` の `session/new`）で透過再ロードされることを確認する。<br>**2. `ProviderExecutionQueue` 優先度順・待機キャンセル・不正設定検証 (`E1`)**: 並列度 `1` のキューがビジー中に `low` → `normal` → `high` の順で `acquire` を投入し、解放時に厳密に `high` → `normal` → `low` の順で獲得されること、待機中の `cancelToken.cancel()` で枠を消費せず即時 `ECANCELLED` 離脱すること、`maxConcurrentRequests: 0` や `-1` 指定時に警告ログを出して安全既定値へフォールバックすることを確認する。<br>**3. 実デーモン `local-ollama` 並列度 `1` ステップ境界割り込み検証 (`E2`, `TA-01`, `TA-02`)**: 単一の `agent_os_daemon`（`local-ollama` 並列度 `1`）上で複数ステップを要する `normal` または `low` タスク走行中に対話セッション（`high`）から `session/prompt` を投入し、`_fm_agent_os/status` の `providerQueue['local-ollama']` で `maxObservedInFlight == 1` が厳守されたまま、バックグラウンドタスクの全ステップ完走を待たずに Step 境界で `high` セッションの推論・応答が先に完了することを確認する。 |
| **`REQ-12`** | `E1`, `E2` | **1. 構造化停止・孤立 `tool_call_id` 閉鎖・4 種 `CanonicalTurn` 往復整合・署名非破壊保存・異常系検証 (`E1`)**: ① 1 ステップ内で `[sys_request_input, sys_write_file]` が同時発行された際、`sys_request_input` の結果と後続 `sys_write_file` の合成中断結果（`SKIPPED_DUE_TO_TURN_SUSPEND`）が両方 Segment 1 に記録されて `tool_call_id` ペアリングが 100% 閉じること、② Segment 1 全 4 派生ターン（`CanonicalUserTurn`, `CanonicalAssistantTurn`［`toolCalls` + `thoughtText` + `rawReasoningDetails`］, Clean Page Stub 化済み `CanonicalToolResultTurn`, Dirty Swap 済み **`CanonicalSummaryTurn`**）の `SessionSnapshotStore` 往復シリアライズ整合が確認でき、`CanonicalUserTurn.text`・`CanonicalAssistantTurn.{content, thoughtText}`・`CanonicalToolCall.arguments`・`CanonicalToolResultTurn.content`・`CanonicalSummaryTurn.text`・`CleanPageSourceMeta.replayArgs` 内の API キー等の秘密値がすべてマスクされる一方、`rawReasoningDetails` 内の `sk-...` を含む Base64 暗号署名（`signature` / `thoughtSignature` / `thought_signature` / `encrypted_content` / `reasoning.encrypted.data`）が保存・復元後も 1 文字も変質しないこと、③ 7 単調カウンタ・`QuotaConsumption`・`PageTable`（`CleanPageSourceMeta` / `DirtySwapMeta` 両方）・`JjTxContext` が完全復元されること、④ 空 `question`・不正 `blockerType`・非サスペンド Resume・破損 JSONL・消失ワークスペースが期待エラーで拒否されデーモンがクラッシュしないことを確認する。<br>**2. 実 `agent_os_daemon.exe` プロセス Kill ＆別 PID 再起動 Resume 完走検証 (`E2`, `TA-04`)**: ビルド済み `agent_os_daemon.exe`（プロセス `pid1`）上でタスクを開始し、ファイル編集（`TxState.active`）後に `sys_request_input` で `stopReasonDetail: "needs_input"` 停止したことを確認後、`pid1` を強制終了する。新たに `agent_os_daemon.exe`（`pid2 != pid1`）を起動し、`_fm_agent_os/session_resume` で回答を送信した結果、中断前のコンテキストと同一 `workingChangeId`（余分な `jj new` なし）を引き継いで後続処理と `sys_tx_squash` まで完走することを確認する。 |
| **`REQ-13`** | `E1`, `E3` | **1. 全 4 パッケージ既存＋新規テスト全件パス (`E1`)**: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp` の全 `dart test` を実行し失敗 `0` 件であること、およびモード A（`--bot-home` 未指定）の既存動作・7 プロバイダキャッシュ生成テストが無劣化でパスすることを確認する。<br>**2. `E3-1`〜`E3-5` 純粋性検査＋単体 AOT 3 `.exe` SDK 除外起動・NDJSON 純粋性検証 (`E3`)**: `stage3_architecture_and_purity_test.dart` が全件パスすること、3 本すべての `.exe`（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）が `exitCode == 0` で AOT ビルド完了すること、`dart` / `mise` を `PATH` から除外した環境で `agent_os_daemon.exe` と `acp_cli_client.exe context inspect` が正常完走し、デーモン `stdout` 全行が有効な JSON オブジェクトのみであることを確認する。 |
