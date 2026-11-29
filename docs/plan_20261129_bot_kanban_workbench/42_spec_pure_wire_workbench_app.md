# 42_spec_pure_wire_workbench_app.md — Pure-Wire 仮 Bot ＆ カンバン統合サーバー・3 ペイン Web UI・非回帰完結 詳細設計書（`REQ-06`, `REQ-07`, `REQ-08`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-06`, `REQ-07`, `REQ-08`
- **実測技術根拠**: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md) Q1, Q2 / [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) Q3
- **本設計書で正式定義する設計項目 ID**: `D-915`, `D-916`, `D-917`, `D-918`, `D-919`, `D-920`

---

## 1. `KanbanCliRunner` 更新（`--bot-home` 対応と VM vs AOT デーモン解決順）

D-915: `KanbanCliRunner` 更新（`--bot-home` / `--default-model` 追加、`cwd` 解決、`TA-P4-01` VM `devScript` vs AOT `siblingExe` 解決順）（[REQ-06], [REQ-08]）

`packages/agent_acp/bin/acp_kanban_app.dart`（8 行のエントリポイントは維持）および `packages/agent_acp/lib/src/kanban/kanban_cli_runner.dart` を更新し、`dart run` と単体 AOT `build/acp_kanban_app.exe` の双方で同一の CLI 契約を提供する（エンジン import ゼロ `E3-4`・禁止フラグ語彙ゼロ `E3-5` を厳守）。

### 1.1 CLI オプション拡張と `--bot-home` / `--cwd` 解決・終了コード `64` 契約

1. **追加オプション（`buildArgParser()`）**:
   - `--bot-home`: Bot ホーム Jujutsu (`.jj`) リポジトリのパス（モード B / C 有効化）。
   - `--default-model`: マルチペルソナ稼働時のフォールバック既定モデル（`<provider>/<model>`、デーモンの `--default-model` へ転送）。
   - 既存オプション（`--cwd` / `-c`, `--daemon`, `--port`, `--no-open-browser`, `--model` / `-m`, `--ollama-url`, `--max-steps`, `--max-syscalls`, `--skills-dir`, `--mcp-server`, `--max-context-tokens`, `--permission-policy`, `--help` / `-h`）はすべてそのまま維持する。
2. **`botHome` と `cwd` の決定規則と Fail-Closed バリデーション（違反時は `stderr` 出力＋終了コード `64`）**:
   - `--bot-home <rawBotHome>` が指定された場合：
     - `botHome = p.normalize(p.absolute(rawBotHome.trim()))`。
     - `Directory(botHome).existsSync() && Directory(p.join(botHome, '.jj')).existsSync()` を検証する。満たさなければ終了コード **`64`** で即時終了する。
     - `--cwd` が省略されていれば **`cwd = botHome`** とする。`--cwd` が明示されていればそのディレクトリも実在かつ `.jj` 保有であることを検証し（違反は終了コード **`64`**）、Bot ホーム＋外部開発リポジトリ併用モードとして起動する。
   - `--bot-home` が未指定（モード A）の場合：
     - `botHome = null`, `cwd = p.normalize(p.absolute(rawCwd ?? Directory.current.path))`。従来通り `cwd` の実在と `.jj` 保有を検証し、違反は終了コード **`64`** とする。
   - `--port` が整数でない、または `< 0` / `> 65535` の場合も終了コード **`64`** とする。

### 1.2 `resolveDaemonLaunch` における VM `devScript` 優先 vs AOT `siblingExe` 優先（`TA-P4-01`）

`dart run packages/agent_acp/bin/acp_kanban_app.dart` 実行時に未再ビルドの古い `build/agent_os_daemon.exe` を誤って起動してしまう罠（[`bot_kanban_workbench_boundaries.md`](../cheatsheet/bot_kanban_workbench_boundaries.md) §1.1）を根絶するため、`resolveDaemonLaunch` を以下の決定論的順序に改める：

1. **引数転送リスト `extraArgs` の構築**:
   既存の `--model`, `--ollama-url`, `--max-steps`, `--max-syscalls`, `--skills-dir` に加え、`botHome != null` なら `['--bot-home', botHome]`、`defaultModel != null` なら `['--default-model', defaultModel]` を子デーモン起動引数へ追加する。
2. **実行バイナリ解決順**:
   - **Step 1（`--daemon <path>` 明示指定）**: 指定パスが実在すれば採用し、**未存在なら暗黙フォールバックせず `null`（→ 終了コード `64`）** を返す。
   - **Step 2（実行ランタイム判定）**:
     `exeBase = p.basenameWithoutExtension(Platform.resolvedExecutable).toLowerCase()` が `'dart'` であるか（＝ Dart VM `dart run` / `dart test` 実行中か、それともコンパイル済み `acp_kanban_app.exe` 単体実行中か）で分岐する：
     - **AOT 単体 `.exe` 実行時（`exeBase != 'dart'`）**:
       1. `siblingExe = p.join(p.dirname(Platform.resolvedExecutable), 'agent_os_daemon.exe')`（SDK 除外 `PATH` 環境でも隣接デーモン `.exe` で 100% 起動！）
       2. `buildExe = p.join(Directory.current.path, 'build', 'agent_os_daemon.exe')`
     - **Dart VM 実行時（`exeBase == 'dart'`）**:
       1. **`devScript`**（`Directory.current.path` または `Platform.script` から辿れるワークスペース内の `packages/agent_acp/bin/agent_os_daemon.dart`）が実在すれば、**`executable: Platform.resolvedExecutable, arguments: ['run', devScript, ...extraArgs]` を最優先で採用** する！
       2. `devScript` が存在しない環境でのみ `buildExe` → `siblingExe` へフォールバックする。

---

## 2. `KanbanAcpBridge` マルチセッション Pure-Wire 拡張と `stack_*` 透過フォールバック

D-916: `KanbanAcpBridge` マルチセッション Pure-Wire 拡張（並行チャット非ブロック・モード A / `-32601` `stack_*` 透過フォールバック）（[REQ-06], [REQ-08]）

`packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart` を更新する。既存テスト（`kanban_unit_and_security_test.dart`, `kanban_daemon_e2e_test.dart`）が直接呼び出すコンストラクタ・メソッドシグネチャは 1 つも破壊せず維持したまま、マルチアクター並行通信を追加する。

### 2.1 既存公開契約の維持と新規 `botHome` オプション

- `KanbanAcpBridge.spawn({... String? botHome, String? defaultModel})`：オプショナル名前付き引数を追加（既存呼び出しは無変更で動作）。`int? get daemonPid => _daemonProcess?.pid;` ゲッターを公開する（`TA-P4-02`）。
- `connect()`：
  - `initialize` 後、プライマリセッション（`botHome != null` 時は `_meta: {'fm_agent_os/agentHomeDir': botHome, 'fm_agent_os/personaId': 'default', 'fm_agent_os/contextId': 'chat:main'}`、`botHome == null` 時は従来と全く同じ引数）を `session/new` で開き、`_sessionId` に格納する。
  - `botHome != null` の場合は `_sessionsByActorKey['default::chat:main'] = _sessionId!` にも登録し、`session/new` 応答の `_meta['fm_agent_os/runPhase']`（`'bootstrap'` 等）を記録する。

### 2.2 `(personaId, contextId)` マルチセッション管理と並行チャット非ブロック設計

1. **アクター別セッション辞書と遅延オープン**:
   - `_sessionsByActorKey` (`Map<String, String>`: `'personaId::contextId' -> sessionId`) と `_actorBySessionId` (`Map<String, Map<String, String>>`: `sessionId -> {personaId, contextId, runPhase}`) を保持する。
   - `ensureActorSession({required String personaId, String contextId = 'chat:main'})`: 既知の `sessionId` があれば返し、なければ `session/new`（`cwd: botHome ?? cwd`, `_meta: {agentHomeDir: botHome, personaId, contextId, resume: true}`）を呼んで登録する（同時重複オープン防止の `Completer` 合流付き）。
2. **カード実行中の並行チャット非ブロック**:
   - 従来の `_queuedRuns` FIFO キューは、モード A の単一匿名セッション（`_sessionId`）に対する `POST /api/cards/run` 互換のためにのみ維持する。
   - **新設 `sendChatPrompt({required String message, String? targetPersonaId, String contextId = 'chat:main', String? modelOverride})`**:
     - `_queuedRuns` を**一切経由しない**！
     - 宛先ペルソナ（明示 `targetPersonaId` ＞ 先頭 `@<personaId>` ＞ `'default'`）のチャットセッション `sessionId` を取得し、`WireJsonRpcPeer.sendRequest('session/prompt', {'sessionId': chatSid, 'prompt': [{'type': 'text', 'text': effectiveText}], '_meta': {'fm_agent_os/priority': 'high', ...}})` を直接非同期送信する。
     - `WireJsonRpcPeer` は JSON-RPC `id` ごとにレスポンス `Completer` を多重管理しており、デーモン側の `ActorSessionManager` は異なる `sessionId` のプロンプトを完全並行受付し、`ProviderExecutionQueue` が 1 ステップ境界で `Priority.high` のチャットを優先割り込みさせるため、**裏でサブ Bot のカード実装 Run が何分走っていても人間のチャットはクライアント・サーバー双方で一切詰まらない**。

### 2.3 モード A および `-32601 Method not found` 応答時の `stack_*` 透過フォールバック

`kanban_unit_and_security_test.dart` の軽量モックデーモン（`_mockDaemonSource`：Stage 3 の `stack_*` のみ実装し未知メソッドには `-32601` を返す）およびモード A 既存動作を 100% 非回帰で維持するため、以下のフォールバック規則を実装する：

1. **`botHome == null`（モード A）での `getState()` / `createCard()` 等**:
   - まず `_fm_agent_os/board_list`（または `board_create`）を試行し、成功すれば永続 `.agent_os/kanban/cards/*.json` 対応のカード一覧を使用する。
   - もし `WireJsonRpcException`（`code == -32601` Method not found）が返った場合は `_supportsBoardRpc = false` を記憶し、即座に従来の `_fm_agent_os/stack_list` / `stack_create` / `stack_edit` へ透過フォールバックする！
2. **`getState()` の統合スナップショット構築（既存 `'type': 'snapshot'` ＆ `'session'` ネスト完全維持）**:
   - 既存テスト（`kanban_unit_and_security_test.dart`, `kanban_daemon_e2e_test.dart`）および現行 `kanban_acp_bridge.dart` の構造と 100% 一致する **`'type': 'snapshot'`**、**`'session': {'sessionId', 'cwd', 'currentModel', 'availableModels', 'jjChangeId', 'jjOpId', 'swappedDirtyPagesTotal', 'activeTaskId'}` ネスト構造**、およびトップレベルの `'cards'`, `'processes'`, `'queuedRuns'`, `'pendingPermissions'`（ならびに `bridge.editCard(...)` メソッド名）を 1 つも変更・削除せずそのまま維持する。
   - その上でトップレベルの非破壊追加フィールドとして **`daemonPid`**（`_daemonProcess?.pid` または `_fm_agent_os/status` の `daemonPid`）、**`mode`**（`botHome == null ? 'mode_a' : 'bot'`）、**`botHome`**、**`needsBootstrap`**、**`personas`**（`botHome != null` 時の `persona_list` 結果）、**`growthSummary`** を含める（`KanbanServer` 側の `GET /api/state` でさらに `'serverPid': pid` も併記する）。

---

## 3. `KanbanServer` HTTP REST ＆ WebSocket `/ws` 拡張と CSRF / Redactor 強制

D-917: `KanbanServer` HTTP REST ＆ WebSocket `/ws` 拡張（`KANBAN_READY` 維持・新設 API・`daemonPid` 露出 `TA-P4-02`・全ルート CSRF/Redactor）（[REQ-06]）

`packages/agent_acp/lib/src/kanban/kanban_server.dart` を拡張する。

### 3.1 不変セキュリティ・起動契約

1. **Loopback 限定バインド（`E3-4`）**: `HttpServer.bind(InternetAddress.loopbackIPv4, port)` を維持し、`kanban_server.dart` 内のコード・コメント・エラー文字列に `'anyIPv4'` および `'0.0.0.0'` を一切記述しない。
2. **`KANBAN_READY` 出力不変**: 起動完了時に `KANBAN_READY url=http://127.0.0.1:${httpServer.port}/` の 1 行のみを出力し、CSRF トークンや秘密値は標準出力・標準エラーに一切含めない。
3. **全 API・WebSocket への CSRF ＋ Origin 検証強制**:
   - `GET /`（および `/index.html`）以外の **すべての `/api/*` エンドポイント（`GET` メソッドを含む！）** に対して `_csrf.validateHttpRequest(request, port, requireToken: true)` を最初に実行し、トークン欠落・不一致・不正 `Origin` はすべて **`403 Forbidden`** で拒否する。
   - `GET /ws` は `_csrf.validateWebSocketUpgrade(request, port)`（`?token=<csrf>` または `X-CSRF-Token` ＋ `Origin` 検査）を通過した場合のみアップグレードし、違反時は `403 Forbidden` を返す。
   - すべての JSON レスポンスと WS 配信メッセージは `_bridge.redactor.redactJson(...)` を通して秘密値をマスクする。

### 3.2 HTTP REST エンドポイント全一覧（既存 9 ルート維持 ＋ 新設 11 ルート）

| メソッド & パス | 種別 | 対応する `KanbanAcpBridge` / ACP 操作 | 主なリクエスト / レスポンス仕様 |
| :--- | :---: | :--- | :--- |
| `GET /` (`/index.html`) | 既存更新 | 3 ペイン統合 UI 配信 | CSP ヘッダ付与＋`<meta name="csrf-token">` 注入済み HTML |
| `GET /ws` | 既存拡張 | 双方向イベントストリーム | 接続直後に `snapshot`（`type: 'snapshot'`）、以後 `session_update`, `board_event`, `team_event`, `growth_event`, `permission_requested` を配信 |
| `GET /api/state` | 既存拡張 | `bridge.getState()` | 既存の `type: 'snapshot'` ＆ `session: {...}` ネスト全フィールド ＋ `daemonPid`, `serverPid`, `mode`, `botHome`, `needsBootstrap`, `personas`, `growthSummary`（`TA-P4-02`） |
| `POST /api/cards` | 既存維持 | `bridge.createCard(...)` | モード A / 既存 E2E 互換（`botHome != null` 時は `board_create` 連携） |
| `POST /api/cards/run` | 既存維持 | `bridge.enqueueRun(...)` | カード実行または再開トリガー |
| `POST /api/cards/edit` | 既存維持 | `bridge.editCard(...)` | ワークスペース内ファイル編集 ＆ Stacked `update-stale` |
| `POST /api/model` | 既存維持 | `bridge.setModel(...)` | セッションモデル切替 |
| `POST /api/signal` | 既存維持 | `bridge.sendSignal(...)` | `pause` / `resume` / `cancel` シグナル |
| `POST /api/diff` | 既存維持 | `bridge.getDiff(...)` | `taskId` / `cardId` の非破壊 `jj diff` 取得 |
| `POST /api/permissions/respond` | 既存維持 | `bridge.respondPermission(...)` | `session/request_permission` への `allow_once` / `reject_once` 等応答 |
| `POST /api/squash` | 既存維持 | `bridge.squash(...)` | 変更スカッシュ確定 |
| `POST /api/shutdown` | 既存維持 | `server.shutdown()` | `{"ok": true}` 返却後に WS・HTTP・子デーモンをクリーン終了（**永続カードと `ws-card-*` は保持**） |
| **`POST /api/chat/send`** | **新設** | `bridge.sendChatPrompt(...)` | `{message, targetPersonaId?, contextId?, model?}` → ストリーム通知＋完了応答 `{turnSummary, personaId, contextId, runPhase, needsBootstrap}` |
| **`POST /api/chat/cancel`** | **新設** | `session/cancel` | `{personaId?, contextId?}` の進行中チャットターンを中断 |
| **`GET /api/personas`** | **新設** | `_fm_agent_os/persona_list` | クエリ不要。`{botMode, needsBootstrap, personas}` |
| **`GET /api/personas/inspect`** | **新設** | `_fm_agent_os/persona_inspect` | `?personaId=<id>` → `{personaId, manifest, effectiveModel, files, personalSkills, sharedSkills, proposals}` |
| **`POST /api/personas/reload`** | **新設** | `_fm_agent_os/context_reload` | `{personaId?, contextId?}` のコンテキスト＆スキル再読込 |
| **`POST /api/board/create`** | **新設** | `_fm_agent_os/board_create` | `{title, description, acceptanceCriteria, assigneePersonaId?, reviewerPersonaId?, targetWorkspaceDir?, parentTaskId?, assignedModel?, autoStart?, maxReworks?, budget?}` |
| **`POST /api/board/transition`** | **新設** | `_fm_agent_os/board_transition` | `{cardId, toState, comment?}`（UI からは `actorType: 'human'` で送信；テスト検証用に明示指定も可） |
| **`POST /api/board/answer`** | **新設** | `_fm_agent_os/board_answer_input` | `{cardId, answerText, selectedOption?, updatedBudget?}` → `needs_input` 解消＆Resume |
| **`GET /api/growth/timeline`** | **新設** | `_fm_agent_os/growth_timeline` | `{commits, conflictPendingJobs, sharedSkillProposals}` |
| **`POST /api/growth/revert`** | **新設** | `_fm_agent_os/growth_revert` | `{changeId?, jobId?, reason?}` → 2 段階安全 Revert 実行 |
| **`POST /api/skills/promote`** | **新設** | `_fm_agent_os/skill_promote_shared` | `{personaId, skillName}` → `verified` スキルの `shared/skills/` 昇格確定 |

---

## 4. 3 ペイン自己完結 Web ワークベンチ UI 設計（XSS 無害化・`https?://` ゼロ）

D-918: 3 ペイン自己完結 Web ワークベンチ UI（① Chat & Team Room / ② Kanban Board / ③ Persona & Growth、XSS 無害化、`https?://` ゼロ）（[REQ-07]）

### 4.1 アセット構成と絶対ゼロ外部 URL 規約（`E3-4` / `TA-P4-06`）

1. **ファイル構成**:
   - `packages/agent_acp/lib/src/kanban/kanban_ui_assets.dart` は改名・削除せず（`E3-4` 検査対象）、公開文字列 `String get kanbanIndexHtml`（または定数 `const String kanbanIndexHtml`）から完全な単一 HTML ドキュメントを返す。保守性のため CSS を `kanban_ui_styles.dart`、Vanilla ES2022 JS を `kanban_ui_script.dart` に分割する場合は `kanban_ui_assets.dart` で文字列補間結合する。
2. **`https?://` リテラル完全ゼロ鉄則（最重要）**:
   - `kanban_ui_assets.dart` および分割したすべての UI `.dart` ファイル全文（Dart コメント・CSS・HTML・JS コメント・プレースホルダ文字列を含む！）において、**`RegExp(r'https?://', caseSensitive: false)` のマッチ件数を厳密に `0` 件とする**。
   - **インライン SVG の注意点**: `<svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true">...</svg>` のように記述し、**`xmlns` 属性（`http://www.w3.org/...` を含むため `E3-4` 即違反になる！）を絶対に書かない**（HTML5 仕様でインライン `<svg>` の `xmlns` は不要）。
   - API 通信はすべて相対パス `fetch('/api/...', { headers: { 'X-CSRF-Token': csrfToken, 'Content-Type': 'application/json' } })` とし、WebSocket 接続は `const wsProto = location.protocol === 'https:' ? 'wss://' : 'ws://'; new WebSocket(wsProto + location.host + '/ws?token=' + encodeURIComponent(csrfToken));` で構築する（`'http://'` / `'https://'` 文字列が一切現れない！）。

### 4.2 3 ペイン統合 UI の構造・DOM ID・機能仕様

ヘッダーバー（ワークスペース／Bot ホーム表示、モードバッジ `Mode A` / `Bot Workbench`、モデル選択、プロセス／キューステータス、ペイン切替／分割トグル）の下に、デスクトップ幅では 3 カラム並列（狭幅ではタブ切替可能）の 3 ペインを配置する（モード A 起動時はペイン ② Kanban Task Board を主表示としつつ既存操作がそのまま使える）：

#### ペイン ①：Bot Chat & Team Room（コンテナ `#pane-chat-team`）
- **Bootstrap（誕生）モードバナー（`#bootstrap-banner`）**: `state.needsBootstrap == true` のとき表示。「まだ `SOUL.md` が未作成です。希望するパートナーの名前・性格・口調・主な開発分野をチャットで伝えて初期プロファイルを誕生させましょう」と案内し、`sys_persona_bootstrap_commit` 完了イベントまたは応答後の状態更新で自動的に通常代表 Bot モード表示へ切り替える。
- **サブタブ切替**: `Chat`（`#chat-stream`）と `Team Room`（`#team-room-stream`：全ペルソナの `sys_ask_persona` 相談・`sys_dispatch_card` 起票・カード遷移・内省イベントが時系列で流れる統合アクティビティログ）。
- **メッセージ描画**: `session/update` の `_meta['fm_agent_os/actor']`（`{personaId, contextId, runPhase}`）に基づき、発言者バッジ（例: `@default`, `@architect`, `[bootstrap]`）付きで `agent_message_chunk` やツール実行状況を混線なくストリーミング描画する。
- **チャット入力フォーム（`#chat-form`）**:
  - 宛先ペルソナドロップダウン（`#chat-target-persona`：`default (Partner)` ＋ `profiles/*`）
  - テキストエリア（`#chat-input`：`@architect ...` のメンション入力にも対応）＋ 送信ボタン（`#chat-send-btn`）＋ 中断ボタン（`#chat-cancel-btn`）。

#### ペイン ②：Kanban Task Board（コンテナ `#pane-kanban-board`）
- **拡張状態レーン（`#kanban-lanes`）**:
  - `backlog`, `ready`, `in_progress`, **`needs_input`**（強調ハイライト）, `review`, `done`（および `paused` / `blocked` / `conflict` / `failed` フィルタ・バッジ表示）。
- **新規カード作成フォーム／モーダル（`#board-create-form`）**:
  - `title`, `description`, `acceptanceCriteria`, `assigneePersonaId`（ペルソナ選択）, `reviewerPersonaId`（独立レビュアー選択）, `targetWorkspaceDir`（既定値プリセット＋外部リポジトリ指定可）, `parentTaskId`（既存カード選択による Stacked 作成）, `assignedModel`, `autoStart` チェックボックス, および `CardBudget`（`maxTotalTokens`, `maxUncachedPromptTokens`, `maxCostMicroUsd`）入力欄。
- **カード詳細・ガバナンスパネル（`#card-detail-panel`）**:
  1. **職務分掌＆反復メタデータ表示**: `assigneePersonaId`, `reviewerPersonaId`, **`implementedByPersonaIds` タグ一覧**、**`reworkCount / maxReworks`**、**`replanCount / maxReplans`**。
  2. **二階層予算（`CardBudget`）メーター**: `consumedTotalTokens / maxTotalTokens`、**`consumedUncachedPromptTokens / maxUncachedPromptTokens`**、および `consumedCostMicroUsd` の数値＆プログレスバー表示。
  3. **`needs_input` インライン回答 ＆ Resume フォーム（`#needs-input-box`）**:
     - `card.state === 'needs_input'` 時に表示。`pendingInput.question`、`escalationReason` バッジ（質問 / 差し戻し上限 / 予算超過）、`contextSummary`、選択肢クイック選択ボタン群（`pendingInput.options`）、自由記述回答欄（`#needs-input-answer`）、予算超過時の上限追加欄、および **「回答して再開（Answer & Resume）」ボタン**（`POST /api/board/answer`）。
  4. **人間レビュー＆状態操作アクション**:
     - **`Approve -> Done` ボタン**（`POST /api/board/transition` `{toState: 'done'}`、`actorType: 'human'` として承認確定）
     - **コメント付き差し戻しフォーム（`Request Rework`）**（コメント入力＋`toState: 'in_progress'`）
     - `Start / Resume`（`backlog -> ready` または `paused -> in_progress`）、`View jj diff`（`#card-diff-viewer` での差分・`conflictedFiles` 表示）、ワークスペース内ファイル編集（既存 `POST /api/cards/edit` 互換）、`Squash`。
  5. **ツール実行承認バナー（`#permission-banner`）**: `session/request_permission` 到着時にコマンド／差分プレビューと `Allow Once` / `Allow Always` / `Reject` ボタンを表示。

#### ペイン ③：Persona & Growth Timeline（コンテナ `#pane-persona-growth`）
- **ペルソナセレクタ＆インスペクタ（`#persona-inspector`）**:
  - ペルソナ一覧ピル（`default` + `profiles/*`）をクリックすると `GET /api/personas/inspect?personaId=...` を取得。
  - 実効モデル・`PersonaManifest`（`writableSubpaths`, `disallowedTools` 等）表示。
  - **定義ファイルビューアタブ**: `WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, `MEMORY.md` の文字数・SHA-256・全文表示と `Reload Context` ボタン。
- **スキルカタログ＆共有昇格セクション（`#persona-skills-list`）**:
  - 個人スキルと共有スキルの一覧を表示し、各スキルに成熟度バッジ（`tentative` / `verified` / `core` / `shared`）、統計（`activated_count`, `success_count`, `rework_count`）、本文アコーディオンを表示する。
  - `maturity === 'verified' || maturity === 'core'` の個人スキル（および `board/proposals/` 未承認提案）に **「共有スキルへ昇格（Promote to Shared）」ボタン**（`POST /api/skills/promote`）を表示する。
- **Growth Timeline ＆ ワンクリック Revert セクション（`#growth-timeline-list`）**:
  - `GET /api/growth/timeline`（および `growth_event` WS 通知）から `[growth:*]` / `[genesis:*]` コミット履歴と変更ファイル差分を表示し、`conflictPendingJobs` がある場合は警告バナーと破棄ボタンを表示する。
  - 各 `[growth:*]` エントリに **「この成長を巻き戻す（Revert）」ボタン**（`POST /api/growth/revert`）を配置し、実行後にタイムラインとスキル一覧を即時リフレッシュする。

### 4.3 XSS 完全防御と CSP 準拠レンダリング規則

1. **安全な DOM 構築の徹底**:
   - LLM 生成テキスト、カード `title` / `description` / `acceptanceCriteria`、`pendingInput.question` / `options`、`SKILL.md` / `SOUL.md` 本文、`jj diff`、エラーメッセージ等の外部・動的データは、原則として **`element.textContent = value`** で挿入する。
   - テンプレート文字列で HTML 断片を組む箇所では、必ず共通ヘルパ `function escapeHtml(raw)`（`& -> &amp;`, `< -> &lt;`, `> -> &gt;`, `" -> &quot;`, `' -> &#39;` の全 5 種置換）を通した文字列のみを埋め込む。`<script>`, `<img onerror=...>`, `<svg onload=...>` を含む悪性ペイロードが来ても一切スクリプト実行されないことを保証する。
2. **CSP 適合**:
   - `KanbanCsrfGuard.applyHtmlSecurityHeaders` の既存 CSP（`default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; connect-src 'self' ws://127.0.0.1:<port>; img-src 'self' data:;`）を維持し、DOM イベントは JS 内の `addEventListener` / イベントデリゲーション（`data-action` 属性）で処理する（HTML 文字列内での動的値の `onclick="..."` 展開を禁止）。

---

## 5. `E3-1`〜`E3-5` 純粋性検査網羅と 7 プロバイダキャッシュ・モード A 非回帰

D-919: `E3-1`〜`E3-5` 純粋性検査拡張（全 UI ファイル＆実配信 HTML `https?://` ゼロ `TA-P4-06`）および 7 プロバイダキャッシュ・モード A 非回帰（[REQ-07], [REQ-08]）

1. **`stage3_architecture_and_purity_test.dart` の UI スキャン拡張（`TA-P4-06`）**:
   - 現行は `kanban_ui_assets.dart` 単一ファイルのみ `RegExp(r'https?://', caseSensitive: false)` を検査しているが、UI ファイルを複数 `.dart` ファイルに分割した場合も漏れなく捕捉できるよう、**`lib/src/kanban/` 配下のすべての UI アセット `.dart` ファイルおよび合成後の `kanbanIndexHtml` 全文**（さらに統合テストでの `GET /` 実レスポンス本文）に対して `RegExp(r'https?://', caseSensitive: false)` が `isEmpty` であることを強制アサートする。
2. **モード A 100% 後方互換と 7 プロバイダプロンプトキャッシュ維持**:
   - `--bot-home` 未指定時：
     - `KernelBootstrap` の Segment 0 システムプロンプトおよび公開ツールスキーマ（既存 32 種）は Phase 3 完了時点と **1 バイトも変わらない**。
     - 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`）のキャッシュブレークポイント・Prefix 不変性・`sessionUuid` 引き回しに一切変更を加えない。
     - モード A リポジトリ直下に `SOUL.md`, `board/`, `.agent_os/jobs/` 等の Bot 専用ファイルが一切生成されないことを維持する。

---

## 6. 単体 AOT 3 `.exe` 先行再ビルド手順と `dart run` 両対応 E2 検証プロトコル

D-920: 単体 AOT 3 `.exe` 先行再ビルド手順（`TA-P4-01`）と SDK 除外単体起動 ＆ `dart run` 両対応 E2 検証プロトコル（`TA-P4-02`）（[REQ-06], [REQ-08]）

### 6.1 先行必須ビルドステップ（`TA-P4-01`）

`packages/agent_acp` の変更完了後、総合テストや受入確認を実行する**前に必ず**最新ソースから以下の 3 本を再コンパイルし、ファイルサイズ・更新日時・SHA-256 ハッシュを記録する：

```powershell
mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe
Get-FileHash build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -Algorithm SHA256
```

### 6.2 単一コマンド自己完結のローカル HTTP/WS サーバー E2 観測プロトコル（`TA-P4-02`）

Windows 環境のコマンドセッション境界で背景プロセスが孤立・回収される問題を避けるため、`E2` 実機検証は **1 回のコマンド実行（単一 Dart E2 検証ハーネスまたはテストプロセス）の内部** で以下のライフサイクルを完結させる：

1. ローカルエフェメラルポートで決定論的 LLM HTTP ハーネスサーバー（`127.0.0.1:<llmPort>`）を起動し、隔離テスト用 `.jj` リポジトリ（`newBotRepo`, `multiPersonaBotRepo`, `modeARepo`）を初期化する。
2. 対象起動形態（**形態 A: `mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart ...`** および **形態 B: `dart`/`mise` を `PATH` から除外した環境での `build/acp_kanban_app.exe ...`** の両方！）を `--port 0 --no-open-browser` で `Process.start` する。
3. 標準出力から `KANBAN_READY url=http://127.0.0.1:<actualPort>/` 行を検知してポート番号を取得し、`GET /` から `<meta name="csrf-token" content="...">` と CSP ヘッダ・`https?://` 不在を検証する。
4. `X-CSRF-Token` と `Origin: http://127.0.0.1:<actualPort>` を付与して `GET /api/state`（`daemonPid1` 記録）および `ws://127.0.0.1:<actualPort>/ws?token=<csrf>` を接続し、対象シナリオを実行・観測する。
5. `POST /api/shutdown` を呼び出してプロセス `exitCode == 0` 終了を確認する。
6. 再起動検証では、同じ `--bot-home`（またはモード A `--cwd`）に対して再度プロセスを起動し、`GET /api/state` で **`daemonPid2 != daemonPid1`** かつ永続カード・`paused` 降格・Stacked 依存・`jj diff`・`pendingInput` が完全復元されていることを検証してクリーン終了する。

---

## 7. `30_requirement.md` 受入条件の具体的確認手順（`REQ-06` 〜 `REQ-08`）

### 7.1 `REQ-06` の確認手順（`E1`, `E2`）

1. **自動テスト（`E1`）**:
   - `packages/agent_acp/test/kanban_workbench_server_test.dart`（および既存 `kanban_unit_and_security_test.dart`）:
     - `KanbanCliRunner` 引数検証：`--bot-home` 単独（`cwd == botHome`）、`--bot-home` + `--cwd` 併用、`--bot-home` 省略モード A、`--default-model` 伝播、および未存在パス・非 `.jj`・不正 `--port` での終了コード `64` を検証する。
     - `resolveDaemonLaunch` 検証（`TA-P4-01`）：VM 実行時に `devScript` が `buildExe` より優先され、AOT 実行時に `siblingExe` が優先されることを検証する。
     - セキュリティ検証：既存 9 ルート＋新設 11 ルートの全 `/api/*`（`GET /api/state`, `GET /api/personas`, `GET /api/growth/timeline` 含む）および `GET /ws` に対し、トークン欠落・不一致・外部 `Origin` がすべて **`403 Forbidden`** で拒否され、`WireSecretRedactor` 登録秘密値がレスポンスや WS に一切露出しないことを検証する。
     - マルチセッション非ブロック検証：カードの LLM ステップを `Completer` ゲートで保持した最中に `POST /api/chat/send`（代表 Bot および `@architect`）を送信し、カード完了を待たずにチャット応答と WS ストリームが先に完了することを検証する。
     - フォールバック互換：既存の `kanban_unit_and_security_test.dart`（`-32601` を返す `_mockDaemonSource` 含む）および `kanban_daemon_e2e_test.dart` が無修正または完全上位互換で全件パスすることを検証する。
   - 実行コマンド: `mise exec -- dart test packages/agent_acp/test/kanban_unit_and_security_test.dart packages/agent_acp/test/kanban_daemon_e2e_test.dart packages/agent_acp/test/kanban_workbench_server_test.dart`
2. **実機観測（`E2`、`TA-P4-02`）**:
   - §6.2 の手順により、`dart run packages/agent_acp/bin/acp_kanban_app.dart` と再ビルド済み `build/acp_kanban_app.exe` の双方で `--bot-home` 起動 → `KANBAN_READY` → API/WS 往復 → `POST /api/shutdown`（`exitCode == 0`・永続ファイル保持）→ 別 PID（`daemonPid2 != daemonPid1`）再起動復元を実観測する。

### 7.2 `REQ-07` の確認手順（`E1`, `E2`, `E3`）

1. **自動テスト（`E1`）**:
   - `packages/agent_acp/test/kanban_workbench_ui_test.dart`:
     - `GET /` レスポンスの HTML/CSS/JS を検査し、3 ペイン全コンテナ（`#pane-chat-team`, `#pane-kanban-board`, `#pane-persona-growth`）、Bootstrap バナー、メンション／宛先選択、カード作成予算欄、`#needs-input-box` 回答 Resume フォーム、`implementedByPersonaIds` / `reworkCount` / `uncachedPromptTokens` 表示ロジック、`Approve -> Done` / `Request Rework`、ファイル閲覧タブ、Promote ボタン、Revert ボタン、`<meta name="csrf-token">`、厳格 CSP ヘッダが揃っていることを検証する。
     - **XSS 防御検証**: `escapeHtml` ロジックおよびサーバー API 経由で `<script>window.__xss=1</script>`・`<img src=x onerror=alert(1)>` を含む LLM 応答・カードタイトル・`pendingInput`・`SKILL.md`・`jj diff` を投入し、未エスケープタグ露出がなく安全に無害化されることを検証する。
     - **ゼロ外部 URL 検査（`TA-P4-06`）**: `lib/src/kanban/` 配下の全 UI ファイルおよび `GET /` 実配信文字列全体に対して `RegExp(r'https?://', caseSensitive: false)` のマッチが `0` 件であることをアサートする。
   - 実行コマンド: `mise exec -- dart test packages/agent_acp/test/kanban_workbench_ui_test.dart`
2. **一気通貫シナリオ実観測（`E2`）**:
   - ローカル HTTP/WS サーバー（実 UI 配信＋REST＋WebSocket）を通じ、① 未初期化リポジトリでの Bootstrap 誕生確定（`description(substring:"[genesis:")` 確認）→ ② 代表チャット＆`@architect` 相談 → ③ `sys_dispatch_card` 自動実行 → ④ `needs_input` インライン回答 Resume（再起動またぎ含む） → ⑤ 自己承認 `SEGREGATION_OF_DUTIES_VIOLATION` 拒否確認後の承認 `done` → ⑥ ペイン ③ API でのペルソナ／スキル統計確認・`verified` スキルの `POST /api/skills/promote` 共有昇格・`POST /api/growth/revert` 巻き戻しまでを一気通貫で実観測する。
3. **構造確認（`E3`）**:
   - `lib/src/kanban/` 配下の全 UI ファイルに外部 URL（SVG `xmlns` 含む）および動的文字列のインラインイベントハンドラがないことを照合する。

### 7.3 `REQ-08` の確認手順（`E1`, `E2`, `E3`）

1. **Step 1：単体 AOT 3 バイナリの先行再ビルド（`TA-P4-01`）**:
   - §6.1 の 3 コマンドで `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` を再ビルドし、SHA-256 を記録する。
2. **Step 2：静的解析（`E1`）**:
   - `mise exec -- dart analyze` を実行し、全 4 パッケージでエラー・警告 **`0` 件**（`No issues found!`）を確認する。
3. **Step 3：全 4 パッケージ自動テスト直列完走（`E1`）**:
   - 以下の順で直列実行し、Phase 1〜3 完了時点の既存 76 ファイル・470 件＋Phase 4 新規追加テストが **`0 fail / 0 skip`** で全件パスすることを確認する：
     ```powershell
     mise exec -- dart test packages/agent_kernel/test
     mise exec -- dart test packages/agent_drivers/test
     mise exec -- dart test packages/agent_runtime/test
     mise exec -- dart test packages/agent_acp/test
     ```
4. **Step 4：自動純粋性検査 `E3-1`〜`E3-5` ＆ SDK 除外単体 AOT 起動テスト（`E1`, `E3`）**:
   - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を実行し、`E3-1`〜`E3-5`（特に `E3-4` のエンジン import `0` 件・UI `https?://` `0` 件・`loopbackIPv4` 限定）および `dart`/`mise` 除外 `PATH` 環境での 3 `.exe` 単体起動・NDJSON 純度検査が全件パスすることを確認する。
5. **Step 5：`dart run` ＆ 単体 `.exe` でのモード A / B / C 実起動確認（`E2`）**:
   - `mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart` と SDK 除外 `PATH` 下の `build/acp_kanban_app.exe` の双方で、モード A（Bot 専用ファイル非生成確認・`.agent_os/kanban/cards/*.json` 復元確認）および `--bot-home` モード B/C の起動・API/WS 往復・クリーンシャットダウンを確認する。
