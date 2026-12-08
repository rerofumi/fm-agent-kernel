# マルチペルソナ Bot＆カンバン統合ワークベンチ境界リファレンス（Phase 4 設計基盤）

- **確認日**: `2026-12-08`（初版 `2026-11-29`、Phase 4 実装知見を §6 へ追記、`2026-12-03` に 7 パッケージ再編後の現行パス・Pure-Wire 強制・Web UI 実アセット埋め込み知見を §6.5 へ追記、`2026-12-08` に 3 ペイン統合ワークベンチ全面リニューアル後の 10 ファイル Web アセット・`mise` 自動埋め込み・内蔵セーフ Markdown・7 ドメイン RPC ハンドラ構成を §6.6 へ追記。§1〜§5 の旧 `packages/agent_acp/lib/src/kanban/*` 記述は当時の調査記録であり、現行配置は §6.5〜§6.6 を参照）
- **基準ソース版**: Git `HEAD` commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` ＋ Phase 4（`WP-1`〜`WP-6`・`WP-7-fix`）実装・受入完了済み作業ツリー（初版調査は `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 完了ツリー）
- **対象環境**: Windows 11 (`Microsoft Windows NT 10.0.26300.0`) / PowerShell (`pwsh`)
- **対象技術・版**:
  - Dart SDK `3.14.1 (stable)` (`windows_x64`) / Pub Workspaces（4 パッケージ・3 AOT `.exe` 構成）
  - Jujutsu CLI 実機導入版: **`jj 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`**
  - ACP v1 (`protocolVersion: 1`, JSON-RPC 2.0 over `stdio`)
- **確認方法**: 4 パッケージ現行実装およびテストスイート（`stage3_architecture_and_purity_test.dart`, `kanban_unit_and_security_test.dart`, `kanban_daemon_e2e_test.dart`, `acp_server_test.dart`）の精査、ならびに `.planworks/pt02_phase4_probe/` 隔離リポジトリ上での `jj 0.47.1` 実機 CLI 検証（確認完了後に `.planworks/` は完全削除済み）

---

## 1. 問い Q1：カンバン仮アプリ（`acp_kanban_app`）の現行構成・起動経路・`E3-4`/`E3-5` 機械制約

### 1.1 ローカルで確認した実装事実（現行構成とデーモン解決順）

現行の `acp_kanban_app` は以下の 6 ファイル（＋ `lib/src/wire/*` 3 ファイル）のみで構成されるエンジン非依存の Pure-Wire アプリケーションである。

| ファイル | 現行の役割・公開契約 |
| :--- | :--- |
| `packages/agent_acp/bin/acp_kanban_app.dart` | `KanbanCliRunner().run(args)` を呼び `exitCode` に設定する 8 行のエントリポイント |
| `packages/agent_acp/lib/src/kanban/kanban_cli_runner.dart` | CLI 引数解析、`resolveDaemonLaunch` による `agent_os_daemon` 実行ファイル解決、`KanbanAcpBridge.spawn` → `connect()` → `KanbanServer.start` 起動 |
| `packages/agent_acp/lib/src/kanban/kanban_server.dart` | `InternetAddress.loopbackIPv4` 限定バインド、`KANBAN_READY` 出力、CSRF 検証、REST API（9 ルート）＋ WebSocket `/ws` 配信、連鎖クリーンシャットダウン |
| `packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart` | 単一 `sessionId` を保持する `WireJsonRpcPeer` ラッパー、FIFO 実行キュー（`-32000` 回避）、`session/request_permission` 仲介 |
| `packages/agent_acp/lib/src/kanban/kanban_csrf.dart` | 256-bit 乱数 64 文字 hex トークン生成、`<meta name="csrf-token">` 注入、CSP ヘッダ付与、定数時間トークン比較＋`Origin` 検証 |
| `packages/agent_acp/lib/src/kanban/kanban_ui_assets.dart` | 単一 raw 文字列定数 `kanbanIndexHtml`（HTML + CSS + Vanilla ES2022 JS インライン同梱） |

#### `KanbanCliRunner.resolveDaemonLaunch` の解決優先順と開発・AOT 両立上の注意点
`kanban_cli_runner.dart`（`"static KanbanDaemonLaunchSpec? resolveDaemonLaunch"`）は以下の順で子プロセス `agent_os_daemon` を解決する：
1. `--daemon <path>` 明示指定（存在しなければ `null` → `exitCode = 64`）
2. `p.join(p.dirname(Platform.resolvedExecutable), 'agent_os_daemon.exe')`（`build/acp_kanban_app.exe` 単体起動時は隣接 `build/agent_os_daemon.exe` が選ばれ、`dart` が `PATH` に無くても起動する）
3. **`p.join(Directory.current.path, 'build', 'agent_os_daemon.exe')`**
4. `Platform.resolvedExecutable run packages/agent_acp/bin/agent_os_daemon.dart ...`

- **【判断・経験則：古い `build/agent_os_daemon.exe` の優先ヒット罠】**:
  リポジトリルートで `dart run packages/agent_acp/bin/acp_kanban_app.dart ...` を実行した場合でも、`build/agent_os_daemon.exe` が既に存在すると **手順 3 が手順 4（`bin/agent_os_daemon.dart`）より先に選ばれる**。デーモン側に `--bot-home` 引数転送や新 `_fm_agent_os/*` RPC を追加した際は、① 検証・受入前に必ず `build/agent_os_daemon.exe` と `build/acp_kanban_app.exe` を再ビルドするか、② Dart VM スクリプト実行テスト（`kanban_daemon_e2e_test.dart` と同様）では `--daemon` または `KanbanAcpBridge.spawn` に `bin/agent_os_daemon.dart` を明示指定すること。
- **現行 CLI オプションの差分**:
  `agent_os_daemon.dart` には既に `--bot-home` と `--default-model` が実装済みだが、`KanbanCliRunner.buildArgParser()` にはまだ `--bot-home` と `--default-model` が存在せず、かつ `--cwd` 省略時は `Directory.current.path` が `.jj` リポジトリであることを必須検査している（`kanban_cli_runner.dart` `"Target --cwd must be an existing .jj repository"`）。`--bot-home <botRepo>` 指定時は `--cwd` 省略時に `cwd = botHome` とし、`resolveDaemonLaunch` から `--bot-home` / `--default-model` を子デーモンへ引き渡す拡張が必要である。

### 1.2 ローカルで確認した機械制約（`E3-4` / `E3-5` / 既存カンバンテスト互換）

`stage3_architecture_and_purity_test.dart` および `kanban_unit_and_security_test.dart` / `kanban_daemon_e2e_test.dart` が強制している不変条件は以下の通りである。

| 検査項目 | 出典テスト | 機械的に強制される正確な条件 | Phase 4 更新時の遵守ルール |
| :--- | :--- | :--- | :--- |
| **`KANBAN_READY` 契約** | `stage3_architecture_and_purity_test.dart`<br>`kanban_unit_and_security_test.dart`<br>`kanban_daemon_e2e_test.dart` | 起動完了時に `stdout` へ **`KANBAN_READY url=http://127.0.0.1:<port>/`** の 1 行を出力し、`stdout` / `stderr` のいずれにも `csrfToken` を含めないこと。`stdin` EOF 受信時は Web サーバーと子デーモンを連鎖終了し `exitCode == 0` で終わること。 | アプリ名称・UI を Bot＆カンバン統合ワークベンチへ更新しても、起動完了マーカー文字列 **`KANBAN_READY url=http://127.0.0.1:<port>/` は絶対に変更しない**。 |
| **推移的 import 禁止（`E3-4`）** | `stage3_architecture_and_purity_test.dart`<br>`kanban_unit_and_security_test.dart` | 起点：① `bin/acp_kanban_app.dart` ＋ **`lib/src/kanban/**/*.dart` 全 `.dart` ファイル**（`stage3` 側）、② `bin/acp_kanban_app.dart` からの `import` / `export` / `part` 全推移閉包（`kanban_unit` 側）。<br>条件：`visited.length >= 8` かつ `package:agent_kernel*`, `package:agent_drivers*`, `package:agent_runtime*`, `package:agent_acp/agent_acp.dart` が **0 件**。 | `lib/src/kanban/` 配下に新ファイル（例: `workbench_acp_bridge.dart`, `kanban_ui_chat_pane.dart` 等）を追加すると自動的に `E3-4` のスキャン起点に含まれる。エンジン層の型（`BoardCard`, `SessionKey`, `StopReason` 等）は import せず、`src/wire/*` またはプレーン JSON マップとして扱うこと。 |
| **外部 URL 禁止（`https?://`）とファイル名固定** | `stage3_architecture_and_purity_test.dart`<br>`kanban_unit_and_security_test.dart` | **`lib/src/kanban/kanban_ui_assets.dart` が実在し**、生ファイル全文に対して `RegExp(r'https?://', caseSensitive: false)` のマッチが **0 件** であること。 | 1. `kanban_ui_assets.dart` を削除・改名しないこと。<br>2. UI 資産を別ファイルに分割する場合も、全 UI ファイルで `http://` / `https://`（**インライン SVG の `xmlns="http://www.w3.org/2000/svg"` や JS コメント内の URL 例を含む**）を一切書かないこと（SVG は HTML5 インライン `<svg viewBox="...">` で `xmlns` 省略可）。 |
| **Loopback バインド固定** | 同上 | **`lib/src/kanban/kanban_server.dart` が実在し**、`InternetAddress.loopbackIPv4` を含み、生テキスト中に `'anyIPv4'` と `'0.0.0.0'` を一切含まないこと。 | `kanban_server.dart` 内のコメントやエラーメッセージにも `'0.0.0.0'` や `'anyIPv4'` と書かないこと。 |
| **CSRF & CSP 契約** | `kanban_csrf.dart`<br>`kanban_unit_and_security_test.dart` | 1. `GET /`（および `/index.html`）が `<meta name="csrf-token" content="<token>">` と CSP（`default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; connect-src 'self' ws://127.0.0.1:<port>; img-src 'self' data:;`）を返す。<br>2. **`GET /api/state` を含む全 `/api/*` ルート**で `X-CSRF-Token` 必須＋`Origin`（付与時は `http://127.0.0.1:<port>` 一致）検査、違反時は `403`。<br>3. `GET /ws` は `?token=<csrf>` または `X-CSRF-Token` 必須＋`Origin` 検査。 | 新設する `/api/chat/*`, `/api/board/*`, `/api/personas/*`, `/api/growth/*` 等の全エンドポイント（`GET` 含む）に `validateHttpRequest(request, port, requireToken: true)` を通すこと。UI は別 `.js`/`.css` 配信ルートを増やすより単一 HTML 文字列へ合成して `GET /` で返す方が CSP・CSRF 境界が単純に保てる。 |
| **CLI バックドア語禁止（`E3-5`）** | `stage3_architecture_and_purity_test.dart` | `bin/{agent_os_daemon,acp_cli_client,acp_kanban_app}.dart`, `acp_cli_runner.dart`, `kanban_cli_runner.dart` に `allow[-_]?private[-_]?ip`, `disable[-_]?ssrf`, `no[-_]?ssrf`, `inject[-_]?crash`, `fault[-_]?inject`, `crash[-_]?inject` が 0 件。 | `--help` 説明文やコメントにも該当語を入れないこと。 |
| **既存テストの API・モック互換** | `kanban_unit_and_security_test.dart`<br>`kanban_daemon_e2e_test.dart` | 1. `KanbanAcpBridge.spawn(...)`, `bridge.connect()`, `bridge.hasActiveRun`, `bridge.daemonExitCode`, `KanbanServer.start(bridge:, port:, out:, err:)` を直接呼び出している。<br>2. `kanban_unit_and_security_test.dart` の `_mockDaemonSource` は Stage 3 時点の RPC（`stack_*`, `processes`, `signal`, `jj_diff`, `tx_squash`, `session/prompt` 等）のみ実装し、未知メソッドには `-32601 Method not found` を返す。 | 1. `KanbanAcpBridge` と `KanbanServer` の既存コンストラクタ／メソッドシグネチャおよび既存 9 REST ルート（`GET /api/state`, `POST /api/{cards,cards/run,cards/edit,model,signal,diff,permissions/respond,squash,shutdown}`）を維持すること。<br>2. `connect()` や `getState()` から新設 `_fm_agent_os/board_*` / `persona_*` を呼ぶ際は、モード A または `-32601 Method not found` 応答時に既存の `_fm_agent_os/stack_*` へ透過フォールバックさせること。 |

---

## 2. 問い Q2：Phase 1〜3 実装済みインターフェースの棚卸しと Phase 4 拡張差分

### 2.1 ローカルで確認した実装済みコンポーネントと既存 ACP メソッド一覧

#### 1. `AcpServer` に実装済みの全 22 リクエストメソッドと通知構造（`packages/agent_acp/lib/src/acp_server.dart`, `acp_event_mapper.dart`）
- **標準 ACP メソッド（5 種）**:
  `initialize`, `session/new`（`_meta["fm_agent_os/{maxContextTokens,agentHomeDir,personaId,contextId,resume}"]` 対応済み）, `session/set_config_option`, `session/set_mode`, `session/prompt`（`_meta["fm_agent_os/{modelOverride,priority,taskId,executionMode}"]` 対応済み）＋ 通知 `session/cancel`
- **既存 `_fm_agent_os/*` 拡張メソッド（17 種）**:
  - Stage 1〜3 実装（11 種）: `tx_rollback`, `status`（`sessionId` 省略時はデーモン全体のセッション数・`providerQueue`・`backgroundJobs` 件数を返却）, `signal`, `processes`, `stack_list`, `stack_create`, `stack_update`, `stack_edit`, `stack_sync`, `jj_diff`, `tx_squash`
  - Phase 1〜3 追加済み（6 種）:
    1. `_fm_agent_os/context_inspect`（HTTP 通信ゼロのオフラインコンテキスト・スキル・6 段階モデル解決診断）
    2. `_fm_agent_os/context_reload`（Segment 0 と `/skills` の再読込、`snapshotGeneration` `+1`）
    3. `_fm_agent_os/reflect`（手動内省トリガー、`wait: true` 既定）
    4. `_fm_agent_os/skills_list`（`accessible`, `hiddenByCapabilities`, `skipped` と `stats` / `maturity` 一覧）
    5. `_fm_agent_os/growth_timeline`（`description(substring:"[growth:") | description(substring:"[genesis:")` のコミット一覧＋`conflictPendingJobs` 一覧）
    6. `_fm_agent_os/session_resume`（`sessionId` または `(agentHomeDir, personaId, contextId)` 指定で `SessionSnapshotStore` から復元して `answerText` / `selectedOption` でターン再開）
- **既存サーバー発通知・クライアント要求**:
  - `session/update`（標準 ACP ストリーム通知）
  - `_fm_agent_os/growth_event`（ペイロード: `{agentHomeDir, personaId, jobId, kind, skills, jjChangeId, conflictedFiles?}`）
  - `_fm_agent_os/permission_cancelled`
  - `session/request_permission`（サーバー → クライアント双方向 JSON-RPC リクエスト）

> **【極めて重要な既存テスト制約】`session/update` のルートキー厳格検査**:
> `packages/agent_acp/test/acp_server_test.dart`（`"Verify ACP Extensibility: no custom keys at root of any update object"`）は、`session/update` 通知の `params['update']` マップ直下のキーが `allowedUpdateKeys`（`sessionUpdate`, `content`, `toolCallId`, `title`, `kind`, `status`, `locations`, `used`, `size`, `cost`, `configOptions`, `entries`, **`_meta`**）のみであることを全件アサートしている。
> したがって、ストリーム通知に `personaId`, `contextId`, `runPhase` を付与する際は **`update` 直下にキーを置かず、必ず `update['_meta']['fm_agent_os/actor'] = {'personaId': ..., 'contextId': ..., 'runPhase': ...}`（または `_meta` 配下）に格納する**こと。

#### 2. ランタイム・ドライバ主要クラスの現行シグネチャ（Phase 1〜3 到達点）
- **`ActorSessionManager`**（`packages/agent_runtime/lib/src/actor_session_manager.dart`）:
  - `openOrRestoreSession({required String cwd, String? agentHomeDir, String? personaId, String? contextId, bool resume = true, String modeId = 'code', customizeConfig})`
  - `runPrompt({required String sessionId, required String userInput, ExecutionPriority? explicitPriority, bool hasBoundTask = false, String? modelOverride, String? dynamicContextSummary, CancellationToken? cancelToken, ...})`
    - 同一 `sessionId` の並行実行のみ `ECONFLICT: PROMPT_ALREADY_ACTIVE` で即時排他し、異なる `(personaId, contextId)` セッション同士は `ProviderExecutionQueue` と `JjRepositoryLockRegistry` を共有して完全並行稼働する。
    - `resolveTurnPriority`: `explicitPriority` > (`hasBoundTask` または `contextId` が `'task:'` / `'card:'` 始まりなら `ExecutionPriority.normal`) > `ExecutionPriority.high`。
  - `resumeSession({String? cwd, String? agentHomeDir, String? sessionId, String? personaId, String? contextId, required String answerText, String? selectedOption, ...})`
  - `sweepIdleSessions()` / `applyLearnedSkillsToActiveSessions(...)`
- **`BackgroundJobScheduler`**（`packages/agent_runtime/lib/src/background_job_scheduler.dart`）:
  - `onTurnCompleted({...})`: モード B/C のターン完了時に `SkillTelemetryUpdater.recordRunOutcome` を即時呼び、雑談でない実質ターンなら `retrospectiveIdleDelay`（3 分）タイマー後に `RetrospectiveRunner` へ投入。
  - `onRollbackTriggered({...})`: `success_count - 1, rework_count + 1` のロールバック補正＋`[Suspect Tentative Skill]` 付き即時内省投入。
  - `triggerReflectNow({...})`, `enqueueJob(...)`, `recoverJobsForAgentHome(...)`, `growthTimeline(String agentHomeDir)`.
- **`SkillTelemetryUpdater` & `SkillMutationDriver`**（`packages/agent_drivers/lib/src/skills/`）:
  - `SkillTelemetryUpdater.recordRunOutcome({required String agentHomeDir, required String personaId, required Iterable<String> activatedSkillNames, required bool succeeded, required String originSessionId, bool rollbackCorrection = false})`:
    - `<personaDir>/skills/<name>/SKILL.md` の `stats` をアトミック更新し、`SkillMaturityEvaluator.shouldPromoteTentativeToVerified`（`successCount >= 3` かつ成功率 `>= 0.75`）を満たした `tentative` スキルを自動で `verified` へ書き換え、`[growth:<personaId>] promote: ... tentative -> verified` チェンジを Bot ホーム本線に確定する。
  - `SkillMutationDriver.skillProposeShared`（実装済み）:
    - `verified` / `core` の個人スキルに対し、既に **`<workspaceRoot>/board/proposals/shared_skill_<personaId>_<skillName>.json`**（`status: "proposed"`, `personaId`, `skillName`, `sourceSkillPath`, `reason` 等）を書き出す仕様で実装されている。

### 2.2 Phase 4 で新設・拡張が必要な差分と接続境界

| 機能領域 | 現状（Phase 3 完了時点） | Phase 4 で新設・拡張すべき差分と接続点 |
| :--- | :--- | :--- |
| **ペルソナ一覧・詳細 RPC** | `context_inspect` / `skills_list` は単一ペルソナ指定のみ。`VfsAclPolicyBuilder._discoverOtherPersonaIds` が内部で `profiles/*` を走査しているのみ。 | - `_fm_agent_os/persona_list`: `<agentHomeDir>` 直下（`default`）＋ `<agentHomeDir>/profiles/<id>` を列挙し、各ペルソナの `PersonaManifest`・所持スキル数・稼働中セッション有無を返す。<br>- `_fm_agent_os/persona_inspect`: 指定 `personaId` の `{SOUL, AGENTS, MEMORY}.md` メタ情報・本文プレビュー・`PersonaManifest`・スキル一覧（`stats`/`maturity` 含む）・未承認の共有スキル提案一覧（`board/proposals/shared_skill_<personaId>_*.json`）を返す。 |
| **永続カンバン RPC（`board_*`）** | インメモリの `stack_*`（`StackedTaskNode`）のみ。職務分掌・`CardBudget`・`needs_input` 回答連動なし。 | - `_fm_agent_os/board_list`, `board_create`, `board_transition`, `board_answer_input`（およびカード詳細/編集・削除）を新設。<br>- `board_answer_input` はカードの `pendingInput` を解消して `in_progress` へ戻し、`ActorSessionManager.resumeSession(personaId: ..., contextId: 'card:<cardId>', answerText: ...)`（または `BoardEventBus` 経由の再開 Run）を起動する。<br>- 既存の `stack_*` は後方互換として残す。 |
| **成長打ち消し・共有昇格確定 RPC** | `growth_timeline`（コミット取得）と `sys_skill_propose_shared`（提案 JSON 出力）まで実装済み。 | - `_fm_agent_os/growth_revert`: 指定 `changeId`（または `conflict_pending` の `jobId`）を §5 の手順で安全に打ち消し、該当ペルソナのアクティブセッションに `markPendingContextUpdates` / リロード通知を行う。<br>- `_fm_agent_os/skill_promote_shared`: `board/proposals/shared_skill_<personaId>_<skillName>.json`（または直接指定された `verified` 個人スキル）を検証し、`<personaDir>/skills/<name>/`（付随 `references/`, `templates/`, `scripts/` 含む）を `<agentHomeDir>/shared/skills/<name>/` へコピー、提案 JSON の `status` を `"promoted"` に更新して `[growth:<personaId>] promote_shared: <name>` コミットを確定する。 |
| **ペルソナ間連携システムコール（3 種）** | 未実装。`AcpEventMapper.mapToolKind` / `formatToolTitle` にも未登録。 | - `sys_ask_persona`（同期 Read-Only 相談、`ExecutionPriority.high`、再帰呼び出し禁止）<br>- `sys_dispatch_card`（カード作成＋`autoStart` 時は `BoardEventBus` へ非同期投入して即時 return）<br>- `sys_board_transition`（職務分掌検査＋差し戻し上限エスカレーション付き状態遷移）<br>- 併せて `KernelBootstrap._buildAllToolSchemasForPhase`, `ContextInspectionService._buildSchemasForInspection`, `AcpEventMapper` に登録する。 |
| **カード `done` / `rework` とスキルテレメトリ・内省の接続（重要ギャップ）** | **現状のままだと `ActorSessionManager.runPrompt` が毎ターン終了時に `jobScheduler.onTurnCompleted(..., succeeded: turnResult.ok)` を呼ぶため、カード実装ターンが終わった（まだ `review` 前の）時点で `success_count` が `+1` され、3 分アイドルタイマーで内省が走ってしまう。** | - カード実行・レビューセッション（`contextId` が `card:` 始まり、またはカードバインド時）では、`runPrompt` 終了時の即時 `recordRunOutcome` と 3 分アイドル内省タイマーを抑止し、発動スキルと摩擦イベントをカード実行コンテキストに保持する。<br>- `BoardStateMachine` / `sys_board_transition` で **`review -> done` 確定時**に初めて実装ペルソナの発動スキルに対して `SkillTelemetryUpdater.recordRunOutcome(succeeded: true)`（`tentative -> verified` 自動昇格判定）と成功内省ジョブ投入を実行する。<br>- **`review -> in_progress`（差し戻し `rework`）遷移時**には `recordRunOutcome(succeeded: false)`（`rework_count + 1`）と、`[Suspect Tentative Skill]` ＋ レビュアー差し戻しコメントを含む失敗回避内省ジョブを即時投入する。 |

---

## 3. 問い Q3：`StackedTaskRegistry` / `StackedTaskManager` / `JjDriver` のワークスペース管理と外部リポジトリ・再起動復元境界

### 3.1 ローカルで確認した現行コードの構造的制約（5 点）

1. **セッション単位インスタンス化による台帳分断**:
   - `KernelBootstrap.create`（`kernel_bootstrap.dart` `"effectiveStackedManager ="`）はセッションごとに独立した `StackedTaskManager` と空の `StackedTaskRegistry` を生成する。そのため、マルチアクター（代表 Bot セッション・`implementer` セッション・`reviewer` セッション）間で現在の `StackedTaskRegistry` は共有されていない。
2. **`dispose()` 時の無条件ワークスペース削除**:
   - `KernelBootstrap.dispose()` → `StackedTaskManager.dispose()`（`stacked_task_manager.dart` L434-444）が、登録済み全ノードに対して無条件に **`jjDriver.removeTaskWorkspace(..., abandonChange: false)`** を呼び、`jj workspace forget` と `.agent_os/ws/task_<id>` ディレクトリ削除を実行している。
   - さらに `ActorSessionManager.sweepIdleSessions()`（30 分アイドル退避）も内部で `session.bootstrap.dispose()` を呼ぶため、現行のままではアイドル退避やデーモン終了のたびに作業中カードのワークスペースが消失する。
3. **`ws-task-*` と `ws-card-*` の命名ヘルパ状況**:
   - `JjWorkspaceOps`（`jj_workspace_ops.dart` L184-223）には、Stage 3 用の `taskWorkspaceName`（`'ws-task-$taskId'` / `.agent_os/ws/task_$taskId`）に加え、**Phase 4 用の `cardWorkspaceName`（`'ws-card-${sanitizeIdToken(cardId)}'`）と `cardWorkspaceRoot`（`<mainWorkspaceRoot>/.agent_os/ws/card_${sanitizeIdToken(cardId)}`）が既に実装済み**である。
   - ただし `JjDriver.allocateTaskWorkspace`（`jj_driver.dart` L1152-1153）は現在 `taskWorkspaceName` / `taskWorkspaceRoot` をハードコード呼び出ししているため、カード用命名を使うにはオプションパラメータ（または `allocateCardWorkspace` メソッド）の追加が必要である。
4. **`allocateTaskWorkspace(baseChangeId: null)` がメイン `@` を進める副作用**:
   - `JjDriver.allocateTaskWorkspace`（`jj_driver.dart` L1140-1150）は、`baseChangeId == null` かつ `txContext.state == TxState.readOnly` のとき `_ensureActiveTransactionLocked()` を呼び、**メインリポジトリのワーキングコピー `@` 上で `jj new` を実行してしまう**。
   - `JjDriver.forWorkspace(...)` で都度ドライバーを作る場合、`txContext` は毎回 `readOnly` であるため、`baseChangeId: null` で呼ぶとカードを切るたびにメインリポジトリの `@` が空コミットで前進してしまう。カード作成時は、`parentTaskId` があれば親カードの `workingChangeId`、なければメインリポジトリの基準チェンジ（`@` が `empty == true` かつ親が root でない場合は `@-` または `@`）を非破壊取得して **`baseChangeId` を明示指定**すべきである。
5. **`_refreshTaskNodeMetadataLocked` の状態上書き副作用と DAG 登録順序**:
   - `JjDriver.inspectTaskNodeMetadata`（`jj_driver.dart` L1613-1617）は、競合解消時に `if (node.state == StackedTaskState.conflict) node.state = StackedTaskState.todo;` と状態を直接書き換える。拡張された `BoardCardState`（`backlog`, `ready`, `in_progress`, `review`, `needs_input` 等）とは状態語彙が異なるため、カード側の競合メタデータ更新には非破壊の `jjDriver.inspectConflictsNonDestructive(rev: card.workingChangeId, repositoryPath: card.workspaceRoot)` を直接使うか、状態書き換えを行わないメタデータ取得を使う方が安全である。
   - また `StackedTaskRegistry.register`（`stacked_task.dart` L163-172）は `parentTaskId` が未登録だと `ENOENT: TASK_NOT_FOUND` で失敗するため、ディスクからカード群を再起動復元する際は **必ず親から子のトポロジカル順（ルートカード → 子カード → 孫カード）で登録** しなければならない。

### 3.2 判断・経験則：① Bot ホーム内作業 vs ② 外部 `.jj` リポジトリ作業での `JjDriver` 配線と再起動突合

| 項目 | ① `targetWorkspaceDir` が Bot ホーム自身（モード B/C 内部作業） | ② `targetWorkspaceDir` が外部 `.jj` リポジトリ（モード B/C 外部開発） | モード A（`--bot-home` なし単体リポジトリ） |
| :--- | :--- | :--- | :--- |
| **カード定義の永続化先** | `<agentHomeDir>/board/cards/<cardId>/card.md`<br>（`VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` に `/workspace/board` は含まれず、Bot ホームの `jj` 追跡対象） | **`<agentHomeDir>/board/cards/<cardId>/card.md`**<br>（外部開発リポジトリのコミットツリーは一切汚さず、Bot ホーム側で一元管理） | `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json`<br>（`.agent_os/.gitignore` により対象リポジトリの VCS 非追跡） |
| **カード用 `jj workspace` の作成先パス** | `<agentHomeDir>/.agent_os/ws/card_<cardId>`<br>（ワークスペース名: `ws-card-<cardId>`） | **`<targetRepoRoot>/.agent_os/ws/card_<cardId>`**<br>（ワークスペース名: `ws-card-<cardId>`、`ensureAgentOsGitignoreSync` により外部 VCS 非追跡） | `<targetRepoRoot>/.agent_os/ws/card_<cardId>`（旧 `stack_create` 経由時は `task_<id>` 互換） |
| **ワークスペース操作に使う `JjDriver`** | `JjDriver.forWorkspace(agentHomeDir, lockRegistry: repoLockRegistry)` | **`JjDriver.forWorkspace(targetRepoRoot, lockRegistry: repoLockRegistry)`**<br>（※`JjRepositoryIdentityResolver` で外部リポジトリ実体を検証し、同一 `.jj/repo` ストアの共有 `AsyncMutex` を取得する） | `JjDriver.forWorkspace(targetRepoRoot, lockRegistry: repoLockRegistry)` |
| **カード実行セッションの起動引数** | `openOrRestoreSession(cwd: card.workspaceRoot, agentHomeDir: agentHomeDir, personaId: assignee, contextId: 'card:<cardId>')`<br>→ `.jj/repo` ポインタ解決により `isTargetDerivedFromAgentHome == true` となり、ルートの代表 `AGENTS.md` 二重読込が自動スキップされる | `openOrRestoreSession(cwd: card.workspaceRoot, agentHomeDir: agentHomeDir, personaId: assignee, contextId: 'card:<cardId>')`<br>→ `isTargetDerivedFromAgentHome == false` となり、サブ Bot の人格＋外部リポジトリの `AGENTS.md` / `.agents/skills/` が合成され、API キーは Bot ホーム `.env` へ自動フォールバックする | `openOrRestoreSession(cwd: card.workspaceRoot, contextId: 'card:<cardId>')` |
| **デーモン再起動時の `jj workspace list` 突合** | `agentHome` の `JjDriver.listWorkspaces()` で `ws-card-<cardId>` を照合 | `card.md` Frontmatter の `targetWorkspaceDir` ごとにグループ化し、各外部リポジトリの `JjDriver.listWorkspaces()` で `ws-card-<cardId>` を照合 | `targetWorkspaceDir` の `JjDriver.listWorkspaces()` で照合 |

- **再起動整合復元の不変条件**:
  1. 永続ストアから全カードをロード後、クラッシュ時点で `in_progress`（または `running`）だったカードは安全のため **`paused`** へ遷移させて保存する（勝手に裏で LLM Run を再開暴走させない）。
  2. 完了済み（`done`）以外のカードについて、対象リポジトリの `listWorkspaces()` 結果（`name -> {change_id, commit_id, parents, empty}`）と `Directory(card.workspaceRoot).existsSync()` を確認する。
     - 両方存在する場合は `workingChangeId = ws['change_id']`、`commitId = ws['commit_id']` を同期し、`inspectConflictsNonDestructive` で `hasConflicts` / `conflictedFiles` を更新する（競合があれば `conflict` 状態へ反映）。
     - 万一ワークスペースディレクトリが欠損しているがリポジトリ内に `workingChangeId` コミットが存在する場合は、`buildWorkspaceAddArgs` で再アタッチするか、存在しない場合はカードを `blocked`（`WORKSPACE_MISSING_ON_RESTORE`）へ遷移させてデーモン全体の起動失敗は防ぐ。
  3. AOT 単体環境（`dart` が `PATH` に無い環境）への配慮：`StackedTaskManager.createTask`（L116-159）は `pubspec.yaml` が存在すると `dart pub get --offline` を実行し、`ProcessException` 時にエラー返却する。AOT 単体起動時に `dart` バイナリが存在しない環境で Dart 以外のプロジェクトや `dart` 不在環境を扱う場合に備え、`ProcessException`（`dart` 未検出）時は警告ログに留めるか `Platform.environment` 上の `dart` 解決可否を確認する設計が安全である。

---

## 4. 問い Q4：`QuotaLimits` / `QuotaConsumption` / `QuotaLedger` / `LeadAgent` のトークン・コスト会計と二階層予算の接続境界

### 4.1 ローカルで確認した現行クオータ精算パイプラインの実態

`packages/agent_kernel/lib/src/quota.dart`、`syscall_gate.dart`、`packages/agent_drivers/lib/src/llm/llm_router.dart`、`packages/agent_runtime/lib/src/{process_runner,isolate_worker_host}.dart` における現行のトークン・コスト会計は以下の 4 ステージで動作している。

```text
[Stage A: 事前検査]
  LeadAgent.runTurn ステップ先頭 (process_runner.dart L758)
  ＆ SyscallGate Stage 2 全システムコール入口 (syscall_gate.dart L951, 親 pid=1・子 pid>=2 共通)
    └─ pcb.quotaUsage.checkBeforeSyscall(pcb.quota)
         ├─ syscallCountInTurn >= maxSyscallCountPerTurn     -> EDQUOT: SYSCALL_QUOTA_EXCEEDED
         ├─ totalSyscallsExecuted >= maxTotalSyscalls        -> EDQUOT: TOTAL_SYSCALL_QUOTA_EXCEEDED
         ├─ totalTokensUsed + donatedTokensOut >= maxTotalTokens -> EDQUOT: TOKEN_QUOTA_EXCEEDED
         ├─ costMicroUsdUsed + donatedCostMicroUsdOut >= maxCostMicroUsd -> EDQUOT: COST_QUOTA_EXCEEDED
         └─ elapsedMs >= maxWallTimeMs                       -> EDQUOT: WALL_TIME_QUOTA_EXCEEDED
                (すべて recoverable: false)

[Stage B: 実消費の記録（唯一の計上点）]
  buildLlmChatSyscallDefinition (llm_router.dart L617-620 [afterHook block時], L690-693 [通常完了時])
    └─ doneResponse.usage (LlmUsageTelemetry: promptTokens, completionTokens, cachedTokens, costMicroUsd)
    └─ pcb.quotaUsage.recordUsage(tokens: usage.totalTokens, costMicroUsd: usage.costMicroUsd ?? 0)

[Stage C: 推論直後のツール実行抑止]
  - 子ワーカー (IsolateWorkerHost L1576-1586): _checkPostUsageQuota(child.pcb) で超過時は後続ツールを実行せず中断。
  - 親 LeadAgent (process_runner.dart L991 -> L1114-1135): 1 個目のツール呼び出し時に SyscallGate Stage 2 が
    EDQUOT (recoverable: false) を返し、isFatalQuota 分岐で残りツールに合成エラー結果を詰めて即座にターン失敗終了。

[Stage D: 親子 QuotaLedger 予約と終了時 1 回精算]
  - sys_spawn / Supervisor retry (IsolateWorkerHost L137, L1988):
      quotaLedger.donateToChild(parent: parent, childPid: childPid, ...)
        -> parent.quotaUsage.donatedTokensOut += donatedTokens
        -> parent.quotaUsage.donatedCostMicroUsdOut += donatedCost
  - 子プロセス終了時 (IsolateWorkerHost L1744):
      quotaLedger.settleChildExit(parent: parent, child: child.pcb)
        -> parent.quotaUsage.donatedTokensOut -= donation.donatedTokens
        -> parent.quotaUsage.totalTokensUsed += child.quotaUsage.totalTokensUsed
        -> parent.quotaUsage.donatedCostMicroUsdOut -= donation.donatedCostMicroUsd
        -> parent.quotaUsage.costMicroUsdUsed += child.quotaUsage.costMicroUsdUsed
```

### 4.2 判断・経験則：保存則を壊さない `uncachedPromptTokens` 強制と二階層予算のフック箇所

#### 1. `uncachedPromptTokensUsed` 上限強制（`EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED`）の正確なフック箇所
以下の 4 箇所にフィールド・検査を追加するだけで、親 `LeadAgent`・Ring 3 子ワーカー・Supervisor リトライ・永続 Suspend/Resume のすべてで一貫して機能する：
1. **`ResourceQuota` & `QuotaConsumption`（`agent_kernel/lib/src/quota.dart`）**:
   - `ResourceQuota` に `final int? maxUncachedPromptTokens;` を追加。
   - `QuotaConsumption` に `int uncachedPromptTokensUsed = 0;` と `int donatedUncachedPromptTokensOut = 0;`、`availableUncachedPromptTokens(ResourceQuota quota)` を追加し、`toJson()` / `restoreFromJson()` にも `'uncachedPromptTokensUsed'`（旧 JSON 欠落時は `0` フォールバックで後方互換維持）を追加。
   - `QuotaConsumption.checkBeforeSyscall` に以下を追加：
     ```dart
     final committedUncached =
         uncachedPromptTokensUsed + donatedUncachedPromptTokensOut;
     if (quota.maxUncachedPromptTokens != null &&
         committedUncached >= quota.maxUncachedPromptTokens!) {
       return SyscallError(
         code: SyscallErrorCode.edquot,
         reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
         message: 'Uncached prompt token quota exceeded (...)',
         recoverable: false,
         details: <String, dynamic>{ ... },
       );
     }
     ```
   - `recordUsage({int tokens = 0, int uncachedPromptTokens = 0, int costMicroUsd = 0})` にオプショナル引数を追加（既存呼び出しコードを壊さない）。
2. **`buildLlmChatSyscallDefinition`（`agent_drivers/lib/src/llm/llm_router.dart` L617, L690）**:
   - `final uncachedPrompt = usage.promptTokens > (usage.cachedTokens ?? 0) ? usage.promptTokens - (usage.cachedTokens ?? 0) : 0;` を算出し、2 箇所の `pcb.quotaUsage.recordUsage(...)` に `uncachedPromptTokens: uncachedPrompt` を渡す。
3. **`QuotaLedger`（`agent_kernel/lib/src/quota.dart`）& `IsolateWorkerHost._checkPostUsageQuota`（`agent_runtime/lib/src/isolate_worker_host.dart` L2095）**:
   - `donateToChild`: 親に `maxUncachedPromptTokens` がある場合、`availableUncachedPromptTokens` から子への予約枠 `donatedUncachedPromptTokens`（例: `childMaxTokens != null ? min(childMaxTokens, availUncached) : availUncached`、`<= 0` なら `EDQUOT: INSUFFICIENT_PARENT_UNCACHED_TOKEN_QUOTA`）を `donatedUncachedPromptTokensOut` に予約し、`childQuota.maxUncachedPromptTokens` に設定する。
   - `settleChildExit`: `parent.quotaUsage.donatedUncachedPromptTokensOut -= donation.donatedUncachedPromptTokens` し、`parent.quotaUsage.uncachedPromptTokensUsed += child.quotaUsage.uncachedPromptTokensUsed` で実消費のみを親へ合算する。
   - `_checkPostUsageQuota` および Supervisor リトライ残予算検査（L1907 付近）にも `maxUncachedPromptTokens` チェックを加える。

#### 2. 代表 Bot 予算・カード予算（`CardBudget`）・`sys_ask_persona` ミニバケットの二階層分離アーキテクチャ
- **なぜ既存の `QuotaLedger` を変更せずに二階層分離が成立するか**:
  `ActorSessionManager` では、代表 Bot の対話セッション（例: `('default', 'chat:main')`）と、カンバンカードを実行・レビューするセッション（例: `('implementer', 'card:card_01')`, `('reviewer', 'card:card_01:review')`）は、**完全に独立した別個の `KernelBootstrap` インスタンス（＝別個の `pcb`・`QuotaConsumption`・`QuotaLedger`）** を持つ。
- **カード予算（`CardBudget`）の接続手順**:
  1. 代表 Bot が `sys_dispatch_card` を呼んだ際、代表 Bot 側では `sys_dispatch_card` の 1 syscall のみが記録され、カード実行は `BoardEventBus` 経由で非同期に別アクターセッションを起動するため、代表 Bot の `pcb.quotaUsage` にはカード消費が一切混入しない。
  2. カード実行ランナー（`BoardExecutionRunner`）が担当ペルソナのセッションでカード Run を開始する直前に、`card.budget` の残り予算（`remainingTotalTokens = maxTotalTokens - consumedTotalTokens`, `remainingUncachedPromptTokens`, `remainingCostMicroUsd`）から当 Run 用の `ResourceQuota` を構成して対象セッションの `pcb.quota` に設定し（または Run 開始前の `pcb.quotaUsage` スナップショット `beforeUsage` を記録し）、Run 終了時（`finally`）に増分 `delta = afterUsage - beforeUsage`（当該 Run 内で `sys_spawn` された全子ワーカーの `settleChildExit` 精算結果を含む！）を `card.budget.consumed*` へ加算して `card.md` に永続化する。
  3. これにより、**同一カードで実装ターン → 差し戻し再実装ターン → レビュアーターンと複数セッションを跨いでも 1 つの `CardBudget` 上限が厳密に共有・強制され**、かつ `turnResult.error?.code == SyscallErrorCode.edquot` で停止した際にはカード状態を自動的に `needs_input`（予算上限到達による判断待ち）へ遷移させられる。
- **`sys_ask_persona` 相談ミニバケットの接続手順**:
  - `sys_ask_persona` ハンドラ内で、`RetrospectiveRunner` と同様に**呼び出し元セッションとは別の短命 `ProcessControlBlock` + `LeadAgent`** を構築する：
    - `cspace`: `{CapRight.read, CapRight.vcsRead, CapRight.llmInfer, CapRight.memManage}` のみ（`writeCow`, `vcsTx`, `exec`, `procSpawn`, `skillGrow` なし、かつツールスキーマに `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition` を含めないことで再帰呼び出しと副作用を機械的に 100% 遮断）。
    - `quota`: 相談専用ミニバケット（既定: `maxStepsPerTurn: 6`, `maxSyscallCountPerTurn: 24`, `maxTotalTokens: 16384`）を持つ独立 `QuotaConsumption`。
    - `executionPriority`: `ExecutionPriority.high`（リアルタイム対話をブロックしない）。
  - 相談セッションの消費トークンは呼び出し元の `pcb.quotaUsage` には合算せず、システムコール戻り値の `usage` フィールドとして構造化返却する。

---

## 5. 問い Q5：`jj 0.47.1` における成長チェンジの安全な打ち消し（`growth_revert`）方法

### 5.1 ローカルで確認した実行結果（`jj 0.47.1` 実機 CLI 観測）

確認日 `2026-11-29` に隔離ディレクトリ `.planworks/pt02_phase4_probe/`（`APPDATA` 分離環境）上で `jj 0.47.1` のサブコマンドとコミットグラフ挙動を実測した結果は以下の通りである。

| 検証ケース | 実行コマンド | 終了コード | 実際の観測結果 |
| :--- | :--- | :---: | :--- |
| **1. `jj backout` の有無確認** | `jj backout --help` | **`2`** | **`error: unrecognized subcommand 'backout'`**。`jj 0.47.1` では `backout` サブコマンドは廃止されており、**`jj revert`** に置き換わっている（`00_nextplan.md` 記載の `jj backout` をそのまま実装すると実行時エラーになる）。 |
| **2. `jj revert` の宛先省略時** | `jj revert -r <G1>` | **`2`** | `error: the following required arguments were not provided: <--onto <REVSETS>\|--insert-after <REVSETS>\|--insert-before <REVSETS>>`。`jj revert` は `-r <rev>` に加えて**挿入位置フラグ（`--onto` / `-A` / `-B` のいずれか）が必須**である。 |
| **3. 2 段階ステージング無競合打ち消し**<br>（`G1`: `bad-skill` 作成 → `G2`: `good-skill` 作成 → `@`: 未コミットの `board/cards/card_01/card.md` あり） | ① `jj status`（`@` スナップショット）<br>② `jj revert -r <G1> --onto <@-のchangeId>`<br>③ `jj describe -r <R_rev> -m "[growth:implementer] revert: ..."`<br>④ `jj rebase -s <@のchangeId> -d <R_rev>` | **`0`** | - ②の時点で `@-`（`G2`）の上に別枝として `Revert "..."` コミット `<R_rev>` が生成され、本線 `@` はまだ無変更。<br>- ③で `[growth:<personaId>] revert: ...` 形式のコミット説明に統一。<br>- ④で `@` が `<R_rev>` の上にリベースされ、ワーキングコピーから **`bad-skill/SKILL.md` のみが削除され、後続 `G2` の `good-skill/SKILL.md` と `@` の未コミット `card.md` は完全に無傷で保持された**（全コミット `conflict=false`）。 |
| **4. 後続チェンジと競合する打ち消し**<br>（`G1`: `dup-skill` 作成 → `G2`: `dup-skill` を `patch` 変更済み） | ① `jj revert -r <G1> --onto <G2>`<br>② `jj log -r <R_rev> --ignore-working-copy -T conflictsJsonTemplate`<br>③ `jj abandon <R_rev>` | **`0`** | - ①は `exitCode == 0` で完了し、ステージングコミット `<R_rev>` に First-Class Conflict が記録される（**本線 `@` は `conflict=false` のまま一切汚染されない**）。<br>- ②で `conflict=true, files=["skills/dup-skill/SKILL.md"]` を非破壊検知。<br>- ③ `jj abandon <R_rev>` により競合コミットを破棄でき、本線ワーキングコピーの `SKILL.md` は 1 バイトも変化しなかった。 |

### 5.2 判断・経験則：`_fm_agent_os/growth_revert` の決定論的実装手順

本線ワーキングコピー `@` に直接 `--insert-before @` を実行すると、後続コミットとの競合時に本線 `@` 自体へ `<<<<<<<` コンフリクトマーカーが出現してしまう。そのため、`RetrospectiveRunner`（Phase 3）と同じ **`repoLockRegistry` 排他ロック下の 2 段階ステージング方式** を採用すべきである。

1. **対象種別の分岐**:
   - **ケース 1（`conflict_pending` ジョブの破棄）**: `BackgroundJobStore` 上で `status == conflictPending` の `jobId`（未統合チェンジ `conflictedChangeId`）が指定された場合は、本線には未統合であるため `jj abandon <conflictedChangeId>` を実行し、ジョブ状態を `cancelled` に更新するだけで完了する。
   - **ケース 2（本線統合済み `[growth:<personaId>]` コミットの打ち消し）**:
     1. `jj log --no-graph -r <targetChangeId> --ignore-working-copy -T commitJsonTemplate` で対象チェンジが実在し、かつ `description` に `[growth:` が含まれることを検証する（任意の無関係コミットに対する誤 revert 防止：`EINVAL: NOT_A_GROWTH_COMMIT`）。
     2. 本線 `@` をスナップショットし（`--ignore-working-copy` なしの `jj log -r @`）、`@` の `wcChangeId` と `empty`、および `@` が `empty == true` なら `@-` の `parentChangeId`（`empty == false` でも `@-` の `parentChangeId`、または `@` 自身にスキル手編集がない前提で `@-`）を取得し、実行前の `children(baseRev)` 集合を控える。
     3. **`jj --no-pager revert -r <targetChangeId> --onto <baseRev>`** を実行し、`children(baseRev)` の差分から生成された新しい revert チェンジ ID `revChangeId` を特定する。
     4. `JjWorkspaceOps.conflictsJsonTemplate` で `revChangeId` の `conflict` を検査する：
        - **`conflict == true` の場合**: 即座に **`jj --no-pager abandon <revChangeId>`** を実行して本線を無傷に保ち、構造化エラー `ECONFLICT: GROWTH_REVERT_CONFLICT`（`conflictedFiles` 付き：後続の成長パッチを先に revert するよう案内）を返す。
        - **`conflict == false` の場合**:
          `jj --no-pager describe -r <revChangeId> -m "[growth:<personaId>] revert: <summary> (reverted: <targetChangeId>)"` で説明文を設定し、`jj --no-pager rebase -s <wcChangeId> -d <revChangeId>`（万一 rebase 後の `wcChangeId` に競合が生じた場合も事前 `opId` への `jj op restore` で即時ロールバック可能）および `jj --no-pager workspace update-stale` で本線ワーキングコピーへ反映する。
     5. 完了後、`ActorSessionManager` 上の当該 `(agentHomeDir, personaId)` セッション群に対して `reloadContext()`（または `markPendingContextUpdates`）を実行し、打ち消されたスキルが以降の Run で参照されないようにする。

---

## 6. Phase 4 実装・検証で確立された再利用知見（`WP-2`〜`WP-7-fix` 実測）

確認日 `2026-11-30`（Windows 11 / Dart SDK `3.14.1` / `jj 0.47.1`）の統合テスト（89 ファイル / 543 テスト）および形態 A（`dart run`）・形態 B（単体 AOT `.exe` SDK 除外 `PATH`）双方の E2 実機検証で確立された、再発防止と再利用のための技術知見を以下に整理する。

### 6.1 `card:*` 隔離ワークスペースの `jjWorkspaceName`/`jjContext` バインドと stale 自動回復

- **事象と根本原因**:
  1. **隔離ワークスペース上での余分な `jj new` 分岐**: カード専用隔離ワークスペース（`ws-card-<cardId>`）に対して `ActorSessionManager.openOrRestoreSession(cwd: card.workspaceRoot, ...)` を呼ぶ際、PCB の `jjWorkspaceName` が既定 `'default'` のままだと `pcb.hasIsolatedJjWorkspace == false` となり、`JjDriver.ensureActiveTransactionForPcb` が既に隔離された `@` 上でさらに `jj new` を発行して新規子チェンジを切ってしまう。その結果、`card.md` 記録の `workingChangeId` とワークスペースの実 `@` が乖離する。
  2. **複数カード更新・再起動時の `stale working copy` エラー**: モード B/C では `board/cards/<cardId>/card.md` の更新が Bot ホーム本線 `@` へスナップショットされるたびに、本線 `@` を親とする既存カードワークスペース（`ws-card-*`）の作業コピーが `jj` の `stale working copy` 状態になる。この状態でデーモン再起動をまたぎ `board_answer_input` 等で Resume し `sys_write_file` を実行すると、`jj` が `Error: The working copy is stale ... Hint: Run jj workspace update-stale` で失敗する。
- **確立された対策パターン**:
  1. **PCB バインドの明示引き回し**: `BoardCoordinator` → `KernelBootstrapConfig`（`jjWorkspaceName`, `jjWorkspaceRoot`, `initialJjTxContext`）および `ActorSessionManager` のスナップショット復元経路で、隔離カードワークスペース（`ws-card-<cardId>`）の `jjWorkspaceName`・`jjWorkspaceRoot` と `TxState.active` / `workingChangeId` を明示的に PCB へバインドする。これにより `pcb.hasIsolatedJjWorkspace == true` が維持され、`ensureActiveTransactionForPcb` は余分な `jj new` を発行せず既存 `workingChangeId` 上へ直接書き込む。
  2. **単一 `_mutex` 下の自動 `jj workspace update-stale` 回復**:
     - `JjDriver.ensureActiveTransactionForPcb`（隔離ワークスペース側）、`syncWorkingCopySnapshot`、`_ensureActiveTransactionLocked` において、生 `_runJjRaw` ではなく `_runJjWithAutoUpdateStale` を経由する。
     - `JjDriver.updateStaleWorkspace({repositoryPath})`（最新時は no-op `exitCode == 0`）を単一 `_mutex` 内で提供し、`BoardCoordinator` の再起動整合復元（`restoreAndReconcile`）およびカード実装・Resume 起動前に必ず適用する。
- **検証済み結果**: 同一 Bot ホームで複数カードを作成・更新し、プロセス再起動（`daemonPid1 != daemonPid2`）後に `POST /api/board/answer` で Resume しても、`orig == resumed == wsActual` の同一 `workingChangeId` 上で `sys_write_file` が stale エラーなしで完走することを確認済み（`board_persistence_and_restore_test.dart`, `kanban_bot_workbench_e2e_test.dart`, `E2-2`/`E2-3` 形態 A・B 双方）。

### 6.2 パス限定 `[growth:*]` コミットによる未コミット `card.md` 非混入

- **事象と根本原因**:
  Bot ホーム本線 `@` には、稼働中・待機中カードの `board/cards/<cardId>/card.md` 等の未コミット変更が常時存在し得る。スキル自動昇格（`SkillTelemetryUpdater`）や共有スキル昇格（`SharedSkillPromoter`）で従来の `jj describe -m "..."` ＋ `jj new` を行うと、本線 `@` 上の無関係な未コミット `card.md` まで `[growth:*]` コミットに巻き込まれてしまう（後続の `growth_revert` 時にカード定義まで巻き戻る危険がある）。
- **確立された対策パターン**:
  - 変更対象ファイルのみを相対パス指定する **パス限定コミット** を実行する：
    ```powershell
    jj --no-pager commit -m "[growth:<personaId>] ..." <relativePath1> [<relativePath2> ...]
    ```
  - 確定したコミットのチェンジ ID は直後に `jj --no-pager log --no-graph -r @- --ignore-working-copy -T 'change_id.short(12)'` で取得する（`jj commit` は指定パスのみを `@-` へ確定し、残りの未コミット変更を新しい `@` に自動保持するため追加の `jj new` は不要）。
- **検証済み結果**: `SkillTelemetryUpdater`（`tentative -> verified` 昇格）および `SharedSkillPromoter`（`shared/skills/<name>/` 昇格）の双方で、本線 `@` の未コミット `card.md` が `[growth:*]` コミットへ一切混入しないことを確認済み。

### 6.3 `RetrospectiveRunner` の不変親 `@- & ~root()` 分岐による並行発散防止

- **事象と根本原因**:
  `RetrospectiveRunner` が隔離内省ワークスペース `ws-retro-<jobId>` を作成する際、本線 `@`（未コミットの可変チェンジ）を起点にすると、内省の並行実行中に Bot ホーム本線 `@` へカード更新・`SharedSkillPromoter` コミット・ユーザー手編集が走った場合に change ID の発散（divergent change）や `ws-retro-*` の stale 化を引き起こす。
- **確立された対策パターン**:
  - `_resolveMainlineBaseRevLocked` において、まず不変の直前確定コミット **`@- & ~root()`** を `--ignore-working-copy` で照会し、存在すればその `commit_id` を `ws-retro-<jobId>` の分岐ベースとして固定する（初回リポジトリ等で `@-` が `root()` のみの場合に限って `@` へフォールバック）。
- **検証済み結果**: 内省ジョブとカンバン更新・共有スキル昇格が並行稼働する統合テストおよび E2 シナリオで発散・stale 競合ゼロを確認済み。

### 6.4 `KanbanCliRunner.resolveDaemonLaunch` の Dart VM / 単体 AOT `.exe` 分岐

- **確立された対策パターン**:
  - §1.1 に記した「`dart run` 時に古い `build/agent_os_daemon.exe` を誤って拾う罠」に対し、`Platform.resolvedExecutable` のベース名（拡張子除去・小文字化）が `'dart'` か否かで解決順を明確に分岐させた：
    - `--daemon <path>` 明示時: 存在しなければ即 Fail-Closed（`exitCode = 64`）。
    - Dart VM 実行時（`dart run` / `dart test`）: `devScript (packages/agent_acp/bin/agent_os_daemon.dart)` → `build/agent_os_daemon.exe` → 隣接 `agent_os_daemon.exe`。
    - 単体 AOT `.exe` 実行時（`build/acp_kanban_app.exe`）: 隣接 `agent_os_daemon.exe` → `build/agent_os_daemon.exe`。
  - これにより、開発時の `dart run` は常に最新ソースのデーモンを起動し、`dart`/`mise` が `PATH` に無い環境での単体 `.exe` 起動は隣接 AOT `agent_os_daemon.exe` を決定論的に起動できる。

### 6.5 7 パッケージ再編後の現行パス・Pure-Wire 静的強制・実アセット埋め込み（`2026-12-03` 更新）

確認日 `2026-12-03`（Windows 11 / Dart SDK `3.14.1` / `jj 0.47.1`、7 パッケージ構成、`698/698 pass`・`stage3_architecture_and_purity_test` `8/8 pass`・AOT 3 `.exe` 単体起動検証済み）における現行境界の再利用知見は以下の通りである。

- **現行配置（`packages/agent_workbench` ＋ `packages/agent_wire`）**:
  - 旧 `packages/agent_acp/bin/acp_kanban_app.dart` および `packages/agent_acp/lib/src/kanban/*` は独立パッケージ `packages/agent_workbench` へ完全移設され（`agent_acp` 側の互換転送シム・依存なし）、旧 `packages/agent_acp/lib/src/wire/*` は `packages/agent_wire`（`JsonRpcPeer`, `SecretRedactor`, `SharedDaemonLauncher` 等、`path` 依存のみ）へ統合された。
  - `packages/agent_workbench/pubspec.yaml` の `dependencies` は `agent_wire`, `args`, `path` のみに限定されており、エンジン・ドメイン 5 パッケージ（`agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`）への依存は Pub 依存解決（コンパイラ）レベルおよび `E3-4` 二段検査で禁止される。
  - `SharedDaemonLauncher`（`packages/agent_wire/lib/src/shared_daemon_launcher.dart`）が 6 階層親遡及探索と Dart VM / 単体 AOT 分岐を共通提供し、`mise.toml` の `build:kanban` は `packages/agent_workbench/bin/acp_kanban_app.dart` を `build/acp_kanban_app.exe` へコンパイルする。
- **Web UI 実アセット分離と決定論的埋め込み生成の運用注意点**:
  - UI ソースは `packages/agent_workbench/web/{index.html,styles.css,js/01_state_and_api.js..05_ws_and_init.js}` の 7 実ファイルへ分離され、`packages/agent_workbench/tool/embed_web_assets.dart` が AOT 埋め込み用の `packages/agent_workbench/lib/src/kanban_ui_assets.dart` を LF 正規化で決定論的に生成する（`kanbanIndexHtml` / `kanbanUiStyles` / `kanbanUiScript` の 3 定数を公開維持）。
  - `mise.toml` の `build:kanban` は `sources = ["packages/**/*.dart", ...]` を監視するため、`web/**` を編集した際はビルド前に必ず以下を実行して埋め込み定数を同期・検証すること:
    ```powershell
    mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart
    mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check
    ```
  - `E3-4` は `packages/agent_workbench/web/**` および生成済み `kanban_ui_assets.dart` の双方に `https?://` が 0 件であることを検査する。また `05_ws_and_init.js` はイベント種別に応じて `scheduleStateOnlyRefresh` と詳細再取得を分離し、無関係な `board_event` での重複 RPC を抑止している。

### 6.6 3 ペイン統合ワークベンチ全面リニューアル後の現行構成（`2026-12-08` 更新）

確認日 `2026-12-08`（`plan_20261208_kanban_workbench_renewal` 完了、`752/752 pass`・`stage3_architecture_and_purity_test` `8/8 pass`・AOT 3 `.exe` 2 形態 E2 検証済み）における現行の更新点は以下の通りである。

- **Web UI 実アセットの 10 ファイル構成と `mise` 自動埋め込み**:
  - `packages/agent_workbench/web/` は `index.html`, `styles.css`, `js/01_state_and_api.js` 〜 `js/08_ws_and_init.js` の **10 ファイル** 構成へ拡張された（`02_markdown_renderer.js` に `createElement` + `textContent` ベース・外部 URL ゼロの内蔵サニタイズ Markdown レンダラを同梱）。
  - `mise.toml` に `web:embed` / `web:check` タスクが追加され、`mise run build:kanban`（および `mise run build`）は `web:embed` へ自動依存し、`mise run check` が `web:check` を自動検証する。
- **統一 3 ペイン UI と 7 ドメイン RPC ハンドラ構成**:
  - `--bot-home` 未指定時（モード A）も統一 3 ペインの縮退表示（単一 `default` プロファイル＋UI からの Bot ホーム動的接続導線）となり、ヘッダーから無再起動での `cwd` / Bot ホーム切替（`_fm_agent_os/workspace_browse` / `workspace_switch`）に対応する。
  - `AcpServer`（`packages/agent_acp/lib/src/server/`）は 7 ドメイン RPC ハンドラ（`session`, `vcs_stack`, `context_growth`, `board`, `workspace`, `shared_board`, `chat`）へ拡張され、新規 REST API（`/api/workspace/*`, `/api/chat/history`, `/api/chat/group/*`, `/api/board/{update,reorder,decompose,batch_create}`, `/api/shared_boards/*`, `/api/personas/{create,update,delete}`, `/api/growth/{status,reflect}`）もすべて同一の CSRF / Origin 検証および `127.0.0.1` ループバック境界下に統一されている。

---

## 7. 未確認事項と再確認条件

- **未確認事項**:
  - 今回の実装・検証（`WP-1`〜`WP-7-retest`・`ACC-01`）で §1〜§6 の技術境界および形態 A（`dart run`）・形態 B（SDK 除外単体 AOT `.exe`）双方の HTTP/WebSocket・HTML/CSP・実 `jj` E2E 動作は確認済み。なお、実ブラウザ（Chromium/Edge 等）上での対話的視覚レイアウト・レスポンシブ描画確認は今回の自動・CLI E2 検証範囲外（配信 HTML/CSS/JS DOM 構造・XSS エスケープ・`https?://` ゼロ・HTTP/WS 全 API 経路は確認済み）。
- **再確認トリガー**:
  - Jujutsu (`jj`) が `0.48+` へ更新された場合（`jj revert`・`jj commit <paths>`・`jj workspace update-stale`・`@- & ~root()` revset の仕様変更有無）。
  - `stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` ルールまたは `acp_server_test.dart` の `allowedUpdateKeys` リストが変更された場合。
