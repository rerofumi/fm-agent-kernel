# 42_spec_bot_board_kanban_commands.md — 詳細仕様②：カンバン・共有テキストボード・ペルソナ・履歴・ワークスペース CLI 操作＆全非同期イベント描画（`D-1607` 〜 `D-1611`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-01`, `REQ-03`, `REQ-04`, `REQ-05`（おまかせ採用解釈 `OMK-02`, `OMK-04`／技術境界 `A-03`, `A-04`）
- **主対象パッケージ**: `packages/agent_acp/lib/src/cli/`

---

## 1. カンバンタスク CLI 操作（Mode B / Mode C 両対応）

D-1607: `/kanban` 全 9 サブコマンド仕様（Mode B/C 両対応・`discussionLog` 全文表示・職務分掌エラー連携）

- **対応 REQ**: `REQ-03`（`OMK-02`）
- **実装ファイル**: `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`
- **モード条件**: Multi-Persona Bot モード（`mode_b` および `mode_c` の双方）で有効。Single モード（`mode_a`）では `[D-1606]` のモード外エラーで即時拒否する。
- **共通スコープ引数**: すべての `board_*` RPC 呼び出しに `'sessionId': ?state.sessionId`, `'agentHomeDir': ?state.agentHomeDir`, `'cwd': state.cwd` を付与する。引数分割は `splitWireCommandArgs` を用い、クォート未閉鎖（`FormatException`）は RPC 送信前に `[Kanban Error]`＋`failed: true` とする。

### 1.1 サブコマンド構文と `BoardRpcHandlers` 実コード JSON マッピング

| サブコマンド構文 | 呼び出す RPC メソッド | リクエスト JSON キー（実コード照合済み） | 応答 JSON キー・CLI 出力仕様 |
| :--- | :--- | :--- | :--- |
| `/kanban` または<br>`/kanban list [--state <state>] [--cwd-only]` | `_fm_agent_os/board_list` | `sessionId`, `agentHomeDir`, `cwd`, `targetWorkspaceDirFilter`（`--cwd-only` 時のみ `state.cwd`）<br>※ `--state <state>` 指定時は `BoardCardState.tryParse` に相当する許容集合（10 正規状態 `backlog`, `ready`, `in_progress`, `review`, `done`, `needs_input`, `blocked`, `conflict`, `paused`, `failed`＋互換 `todo`→`backlog`, `running`→`in_progress`）で事前検証し、不正値は RPC 送信前に `EINVAL: INVALID_CARD_STATE` エラー（`failed: true`）とする。 | 応答: `{mode, cards, isIdle, activeCardRuns, queuedCardEvents}`。<br>1 行目: `[Kanban] mode=$mode cards=${shown.length} idle=$isIdle activeRuns=$activeCardRuns queued=$queuedCardEvents`。<br>各カード行: `  <cardId> [<state>] assignee=${assigneePersonaId ?? '(unassigned)'} reviewer=${reviewerPersonaId ?? '(none)'}${assignedModel != null ? ' model=$assignedModel' : ''}${escalationPart}${diagPart} title="$title"`（`escalationPart` は `pendingInput['escalationReason']`、`diagPart` は `diagnosticReason`）。 |
| `/kanban show <cardId>` | `_fm_agent_os/board_list` | `sessionId`, `agentHomeDir`, `cwd`（`AcpServer` には単体 `board_get` RPC が存在しないため `board_list` の `cards` から `c['cardId'] == cardId` を検索する。未一致時は `[Kanban Error] (ENOENT: CARD_NOT_FOUND) Card "$cardId" does not exist.` で `failed: true`）。 | `BoardCard.toJson` の全主要項目を表示：<br>① 基本情報（`cardId`, `title`, `state`, `column`, `parentTaskId`, `targetWorkspaceDir`, `workspaceName`, `workingChangeId`, `hasConflicts`, `conflictedFiles`）、<br>② 担当・設定（`assigneePersonaId`, `reviewerPersonaId`, `implementedByPersonaIds`, `assignedModel`, `assignedReasoningEffort`, `reworkCount`/`maxReworks`, `replanCount`/`maxReplans`, `budget`）、<br>③ 診断・保留入力（`diagnosticReason`, `pendingInput` の `escalationReason`, `question`, `options`, `contextSummary`, `requestedAtUtc`）、<br>④ `description` / `acceptanceCriteria`、<br>⑤ **`discussionLog` 全件**（各要素 `{timestampUtc, actorType, actorId, eventKind, fromState, toState, message}` を時系列で改行保持のまま全文表示）。 |
| `/kanban create <title> [options]` | `_fm_agent_os/board_create` | `title`（位置引数または `--title <text>`）, `cardId`（`--id <id>`）, `description`（`--description <text>` / `--desc <text>`）, `acceptanceCriteria`（`--ac <text>`）, `assigneePersonaId`（`--assignee <id>`, 先頭 `@` 除去）, `reviewerPersonaId`（`--reviewer <id>`, 先頭 `@` 除去）, `assignedModel`（`--model <m>`）, `assignedReasoningEffort`（`--effort <e>`）, `parentTaskId`（`--parent <id>`）, `targetWorkspaceDir`（`--target-cwd <dir>`）, `maxReworks`（`--max-reworks <n>`）, `maxReplans`（`--max-replans <n>`）, `autoStart`（`--auto-start` フラグ時 `true`） | 応答: `{card, autoStarted}`。<br>出力: `[Kanban Create] cardId=${card['cardId']} state=${card['state']} assignee=${card['assigneePersonaId'] ?? '(unassigned)'} reviewer=${card['reviewerPersonaId'] ?? '(none)'} autoStarted=${map['autoStarted']} ws=${card['workspaceName']}`。 |
| `/kanban update <cardId> [options]` | `_fm_agent_os/board_update` | `cardId`（必須）＋指定されたオプションのみ送信（1 つ以上の更新オプション必須）：`title`（`--title`）, `description`（`--description`/`--desc`）, `acceptanceCriteria`（`--ac`）, `assigneePersonaId`（`--assignee <id\|none>`, `none` 時は `null` でクリア）, `reviewerPersonaId`（`--reviewer <id\|none>`, `none` 時は `null`）, `assignedModel`（`--model <m\|default\|none>`, `default`/`none` 時は `null` でクリア）, `assignedReasoningEffort`（`--effort <e\|default\|none>`, `default`/`none` 時は `null`）, `parentTaskId`（`--parent <id\|none>`）, `maxReworks`（`--max-reworks <n>`）, `maxReplans`（`--max-replans <n>`）, `sortOrder`（`--sort-order <n>`） | 応答: `{card}`。<br>出力: `[Kanban Update] cardId=${card['cardId']} state=${card['state']} assignee=${card['assigneePersonaId'] ?? '(unassigned)'} reviewer=${card['reviewerPersonaId'] ?? '(none)'} model=${card['assignedModel'] ?? '(auto)'}`。 |
| `/kanban transition <cardId> <toState> [options]` | `_fm_agent_os/board_transition` | `cardId`, `toState`, `comment`（`--comment <text>`）, `dispatchNextReady`（`--dispatch-next` フラグ時 `true`）, 任意検証用 `actorType`（`--actor-type <human\|bot\|system>`）, `actorPersonaId`（`--actor-persona <id>`, 先頭 `@` 除去） | 応答: `{card, fromState, toState, wasRework, wasEscalatedToNeedsInput, escalationReason?, nextDispatchedCard?}`。<br>出力: `[Kanban Transition] cardId=${card['cardId']} ${map['fromState']} -> ${map['toState']}${reworkTag}${escalatedTag}${nextTag}`。 |
| `/kanban next [--cwd-only]` | `_fm_agent_os/board_transition` | `dispatchNextReady: true`（`cardId` 省略。`--cwd-only` 時は `targetWorkspaceDirFilter: state.cwd`） | 応答: `{card, dispatchedNextReady: true}`。<br>出力: `[Kanban Next] Dispatched cardId=${card['cardId']} state=${card['state']} assignee=${card['assigneePersonaId'] ?? '(unassigned)'}`。 |
| `/kanban answer <cardId> <answerText> [--option <opt>] [--wait]` | `_fm_agent_os/board_answer_input` | `cardId`, `answerText`, `selectedOption`（`--option` 時）, `continueRun: false`, `wait`（`--wait` 時 `true`） | 応答: `{card, resumed, waited}`。<br>出力: `[Kanban Answer] cardId=${card['cardId']} state=${card['state']} resumed=${map['resumed']} waited=${map['waited']}`。 |
| `/kanban continue <cardId> [--text <note>] [--wait]` | `_fm_agent_os/board_answer_input` | `cardId`, `answerText`（`--text` 指定時のみ）, `continueRun: true`, `wait`（`--wait` 時 `true`） | 応答: `{card, resumed, waited}`。<br>出力: `[Kanban Continue] cardId=${card['cardId']} state=${card['state']} resumed=${map['resumed']} waited=${map['waited']}`。 |
| `/kanban review <cardId> [--reviewer <personaId>] [--wait]` | `_fm_agent_os/board_run_review` | `cardId`, `reviewerPersonaId`（`--reviewer` 時、先頭 `@` 除去）, `wait`（`--wait` 時 `true`） | 応答: `{ok, card, waited}`。<br>出力: `[Kanban Review] cardId=${card['cardId']} state=${card['state']} reviewer=${card['reviewerPersonaId'] ?? '(auto)'} waited=${map['waited']}${diagPart}`。 |

### 1.2 異常系・職務分掌エラー処理

- `JsonRpcException` 捕捉時、`e.data` が `Map` であれば `code = data['code']`（例: `ENOENT`, `EINVAL`, `EPERM`, `ECONFLICT`）および `reason = data['reason']`（例: `CARD_NOT_FOUND`, `PERSONA_NOT_FOUND`, `INVALID_CARD_STATE`, `SEGREGATION_OF_DUTIES_VIOLATION`, `CARD_ALREADY_RUNNING`）を抽出し、以下の形式で出力して `const CliLineAction(failed: true)` を返す：
  `[Kanban Error] (${e.code}${code != null ? ' $code' : ''}${reason != null ? ':$reason' : ''}) ${e.message}`

---

## 2. 共有テキストボード CLI 操作（安全既定値・本文非露出・timeout 非再試行）

D-1608: `/board` 全 4 サブコマンド仕様（UTF-8 厳格 `--file`・`mode=append`/`setActive=false`・`created`・本文非露出・timeout 非再試行）

- **対応 REQ**: `REQ-04`（`OMK-04`, `A-03`, `A-04`）
- **実装ファイル**: `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`
- **モード条件**: Multi-Persona Bot モード専用（Single モードでは `[D-1606]` で即時拒否）。

### 2.1 サブコマンド構文と `SharedBoardRpcHandlers` マッピング

1. **`/board` または `/board list`**:
   - RPC: `_fm_agent_os/shared_board_list`
   - 引数: `{'sessionId': ?state.sessionId, 'agentHomeDir': ?state.agentHomeDir}`
   - 応答: `{'activeBoardId': String?, 'boards': List<Map>}`（各要素は `SharedBoardDocument.toSummaryJson`：`boardId`, `title`, `createdAtUtc`, `updatedAtUtc`, `lastEditedByActorType`, `lastEditedById`, `charCount`）。
   - 出力:
     ```text
     [Shared Board] active=<activeBoardId|(none)> count=<N>
       * <boardId> chars=<charCount> updated=<updatedAtUtc> by=<actorType>:<actorId> title="<title>"
     ```
2. **`/board read [boardId] [--raw]`**:
   - 余分な位置引数（2 個以上）や未知フラグは RPC 送信前に `[Shared Board Error] Usage: /board read [boardId] [--raw]`（`failed: true`）とする。
   - RPC: `_fm_agent_os/shared_board_get`
   - 引数: `{'sessionId': ?state.sessionId, 'agentHomeDir': ?state.agentHomeDir, if (boardId != null) 'boardId': boardId}`
   - 応答: `{'activeBoardId': String?, 'board': {'boardId': ..., 'title': ..., 'contentMarkdown': String, 'updatedAtUtc': ..., 'charCount': ...}}`。
   - 出力仕様（**本文を出力する唯一の CLI 経路**）:
     - `--raw` 指定時: メタデータ行や余分な改行を一切付加せず、`out.write(contentMarkdown)` で本文文字列を 1 文字の過不足もなくそのまま出力する（`--quiet` と併用したパイプ／厳密一致検証用）。
     - `--raw` 未指定時（既定）:
       1. `[Shared Board Read] boardId=${board['boardId']} title="${board['title']}" chars=${contentMarkdown.length} active=${board['boardId'] == activeBoardId} updated=${board['updatedAtUtc']}`
       2. `contentMarkdown` が非空なら `out.write(contentMarkdown)` し、末尾が `\n` でない場合は後続行分離のため `out.writeln('')` を補う。
       3. `[End Shared Board: ${board['boardId']}]`
3. **`/board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]`**:
   - **事前検証（失敗時は RPC 送信 `0` 回・本文出力 `0` 文字で `failed: true`）**:
     1. `--file <path>` が必須。未指定・空文字・未知オプション・2 個以上の位置引数は Usage エラー。
     2. `--timeout-ms <ms>` 指定時は `1` 以上の整数であることを検証（不正値は `[Shared Board Error] Invalid --timeout-ms ...`）。
     3. `resolvedPath = p.normalize(p.absolute(filePath))` の実在と通常ファイル種別を確認。不在時は `[Shared Board Error] (ENOENT: FILE_NOT_FOUND) Input file does not exist: $resolvedPath`。
     4. **UTF-8 厳格デコード**: `File(resolvedPath).readAsBytesSync()` を `const Utf8Decoder(allowMalformed: false).convert(bytes)` でデコードする。不正 UTF-8 バイト列で `FormatException` が発生した場合は、**ファイル断片を一切含めず** `[Shared Board Error] (EINVAL: INVALID_UTF8) Input file is not valid UTF-8: $resolvedPath` を出力して失敗する。
   - **RPC 呼び出し（サーバー既定 `mode='overwrite'`, `setActive=true` の明示上書き）**:
     - メソッド: `_fm_agent_os/shared_board_save`
     - 引数:
       ```json
       {
         "sessionId": "<state.sessionId>",
         "agentHomeDir": "<state.agentHomeDir>",
         "boardId": "<boardId (指定時のみ)>",
         "title": "<title (--title 指定時のみ)>",
         "mode": "append",
         "contentMarkdown": "<decodedUtf8Text>",
         "setActive": "<--set-active 指定時のみ true、既定は必ず false>"
       }
       ```
     - 呼び出し: `await peer.sendRequest('_fm_agent_os/shared_board_save', params, timeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null)`
   - **正常応答（D-3 本文完全非露出 & U-1 `created` 明示）**:
     - サーバー応答 `{activeBoardId, board, created}` のうち **`board['contentMarkdown']` は絶対に参照・出力しない**（文字数は `board['charCount']` のみ使用する）。
     - 出力:
       `[Shared Board Append] boardId=${board['boardId']} created=${map['created'] == true} activeBoardId=${map['activeBoardId'] ?? '(none)'} chars=${board['charCount'] ?? 0} updated=${board['updatedAtUtc']}`
   - **異常系・timeout 非再試行（D-2 & D-3）**:
     - `TimeoutException` 捕捉時: **自動再試行を絶対に実行しない**（送信フレーム数＝厳密に `1` 回）。本文を含めず以下を出力して `const CliLineAction(failed: true)` を返す：
       `[Shared Board Error] (TIMEOUT: UNKNOWN_OUTCOME) Request "_fm_agent_os/shared_board_save" timed out after ${timeoutMs}ms. Outcome is unknown (append may have been applied on server); automatic retry is disabled.`
     - `JsonRpcException` 捕捉時: 本文を含めず `[Shared Board Error] (${e.code}${codePart}) ${e.message}` を出力して `const CliLineAction(failed: true)` を返す。
4. **`/board active [boardId]`**:
   - `boardId` 省略時: `_fm_agent_os/shared_board_list` を呼び、`[Shared Board Active] activeBoardId=${map['activeBoardId'] ?? '(none)'}` を出力する。
   - `boardId` 指定時: `_fm_agent_os/shared_board_set_active` を `{'sessionId': ?state.sessionId, 'agentHomeDir': ?state.agentHomeDir, 'boardId': boardId}` で呼び出す。応答に `board.contentMarkdown` が含まれるため **D-3 に従い `board['contentMarkdown']` は出力せず**、`[Shared Board Active] activeBoardId=${map['activeBoardId'] ?? '(none)'}` のみを出力する。

### 2.2 `SharedBoardCoordinator` / `SharedBoardStore` 実コードとのラウンドトリップ整合条件

実コード（`shared_board_coordinator.dart` §362-372, `shared_board_store.dart` §59-118, §347-358）における永続化仕様は以下の通りであり、CLI 側で入力文字列の `trim()` 加工等を一切行わないことで完全一致を保証する：
- `SharedBoardStore` は保存時に BOM 除去と改行 LF 正規化（`\r\n` → `\n`）を行い、Frontmatter 直後に本文を書き出し、ファイル末尾の区切り改行 1 個を `decode` 時に復元除去する。
- `SharedBoardCoordinator` の `mode: 'append'` は、既存本文 `prevBody` が空なら `addition`、追加文 `addition` が空なら `prevBody` 不変、両方非空の場合は `prevBody.endsWith('\n') ? '$prevBody$addition' : '$prevBody\n$addition'` で結合する。
- したがって LF テキスト（日本語・複数行・行頭／行末スペースを含む）に対する `append` → `read` ラウンドトリップおよび同一 daemon 内 `_boardMutex` 直列化の連続 `append` は 1 文字の欠落もなく完全一致する。

---

## 3. ペルソナ一覧・詳細検査（`/personas`）とチャット履歴（`/history`）

D-1609: `/personas [list | inspect]`（HTTP 0 回）および `/history`（3 文脈対応・境界検証）仕様

- **対応 REQ**: `REQ-05`
- **実装ファイル**: `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`

### 3.1 `/personas [list | inspect <personaId>]`（Bot モード専用）

1. **`/personas` または `/personas list`**:
   - RPC: `_fm_agent_os/persona_list`（引数: `{'sessionId': ?state.sessionId, 'agentHomeDir': ?state.agentHomeDir, 'cwd': state.cwd}`、HTTP 通信 `0` 回）。
   - 応答（`PersonaInspectionService.listPersonas` 実コード）: `{botMode, agentHomeDir, needsBootstrap, personas: [...]}`。
   - 出力:
     - ヘッダ: `[Personas] botHome=${map['agentHomeDir']} count=${personas.length} needsBootstrap=${map['needsBootstrap']}`
     - 各行: 現在 `/use` 選択中の 1:1 ペルソナには `*`（`group` 中は全行 `' '`）を付け、`personaId`, `displayName`, `model=${p['directChatEffectiveModel'] ?? p['effectiveModel']} (layer=${p['directChatModelResolutionLayer'] ?? p['modelResolutionLayer']})`, `effort=${p['effectiveReasoningEffort'] ?? 'default'}`, `skills=${(p['personalSkillCount'] as num? ?? 0) + (p['sharedSkillCount'] as num? ?? 0)} (personal=${p['personalSkillCount'] ?? 0}, shared=${p['sharedSkillCount'] ?? 0})`, および `p['personaId'] == 'default' && map['needsBootstrap'] == true` のとき `[BOOTSTRAP_REQUIRED]` を表示する。
2. **`/personas inspect <personaId>`**:
   - `<personaId>` は `WorkspaceModeResolver.normalizePersonaToken` で先頭 `@` を除去して検証する。
   - RPC: `_fm_agent_os/persona_inspect`（引数: `{'sessionId': ?state.sessionId, 'agentHomeDir': ?state.agentHomeDir, 'cwd': state.cwd, 'personaId': personaId}`、HTTP 通信 `0` 回）。
   - 応答（`PersonaInspectionService.inspectPersona` 実コード）: `{personaId, agentHomeDir, manifest, effectiveModel, modelResolutionReason, reasoningEffortResolution, files, personalSkills, sharedSkills, proposals}`。
   - 出力: `personaId`, `manifest`（`displayName`, `preferredModel`, `fallbackModel`, `preferredReasoningEffort`, `temperature`, `allowedTools`, `writableSubpaths`）、モデル解決（`effectiveModel`, `modelResolutionReason`）、推論強度解決（`requestedEffort`, `selectedLayer`, `predictedWireField`/`predictedWireValue`）、4 定義ファイル（`WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, `MEMORY.md` の `exists`・`charCount`）、個人／共有スキル名一覧を表示する。
   - 不在 ID（`-32602 ENOENT: PERSONA_NOT_FOUND`）時は `[Personas Error] (${e.code}) ${e.message}` を出力して `failed: true` とする。

### 3.2 `/history [group | single [<personaId>]] [--limit <n>]`（両モード対応）

1. **引数検証（異常系・境界値は RPC 送信前に `failed: true`）**:
   - `--limit <n>`: 整数かつ `1 <= n <= 1000`（`ChatRpcHandlers.onChatHistory` 上限と一致）。`0`, `-1`, `1001`, `'abc'` 等は `[History Error] Invalid --limit "$raw": expected an integer between 1 and 1000.` で即時拒否。
   - サブモード解決:
     - Single モード時:
       - `group` 指定、または `single <personaId>`（ペルソナ指定あり）は `[History Error] Group or persona chat history is only available in Bot mode.` で即時拒否（`failed: true`）。
       - 引数省略または `single` 単独時は `mode = 'single'`, `personaId = null`（サーバー側で `chat:direct:mode_a` を解決）。
     - Bot モード時:
       - 引数省略時: `state.targetKind == CliTargetKind.group` なら `mode = 'group'`、`CliTargetKind.direct` なら `mode = 'single'`, `personaId = state.activeDirectPersonaId`。
       - `group` 指定時: `mode = 'group'`（余分な位置引数があれば Usage エラー）。
       - `single [<personaId>]` 指定時: `mode = 'single'`、`<personaId>` 指定時は先頭 `@` 除去、省略時は `state.activeDirectPersonaId ?? 'default'`。
       - `group` / `single` 以外の未知位置引数は Usage エラー（`failed: true`）。
2. **RPC 呼び出しと出力**:
   - RPC: `_fm_agent_os/chat_history`（引数: `{'sessionId': ?state.sessionId, if (state.isBotMode) 'agentHomeDir': state.agentHomeDir, 'cwd': state.cwd, 'mode': mode, if (personaId != null) 'personaId': personaId, if (limit != null) 'limit': limit}`）。
   - 応答: `{streamContextId, mode, personaId, isGroupActive, entries}`（各要素 `{entryId, streamContextId, kind, timestampUtc, personaId, displayName, text, cwd, metadata}`）。
   - 出力:
     - `[History] stream=${map['streamContextId']} mode=${map['mode']} entries=${entries.length}`
     - 空なら `  (no history entries)`、非空なら各要素を `  [${e['timestampUtc']}] [${e['kind']}] $speaker: ${e['text']}`（`speaker` は `user_message` → `User`、`bot_message` → `@${e['personaId'] ?? 'bot'}`、`task_notification` → `Task`、`system_notice` → `System`）で表示する。

---

## 4. ワークスペース確認・参照・動的切替と状態失効規則

D-1610: `/workspace [status | browse | switch]` 動的切替・キャッシュ失効・モード連動遷移・失敗時副作用ゼロ

- **対応 REQ**: `REQ-01`, `REQ-05`（`OMK-02`）
- **実装ファイル**: `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`

### 4.1 サブコマンド仕様（両モード対応）

1. **`/workspace` または `/workspace status`**:
   - RPC なしで現在の `CliSessionState` を表示する：
     `[Workspace] mode=${state.cliMode.wireValue} (${state.kernelModeWire}) cwd=${state.cwd} botHome=${state.agentHomeDir ?? '(none)'} target=${state.targetSummary} session=${state.sessionId ?? '(none)'} jjChange=${state.jjChangeId ?? '(none)'} jjOp=${state.jjOpId ?? '(none)'}`
2. **`/workspace browse [path]`**:
   - RPC: `_fm_agent_os/workspace_browse`（引数: `{'sessionId': ?state.sessionId, if (path != null) 'path': path}`）。
   - 応答（`WorkspaceDirectoryBrowseResult.toJson` 実コード）: `{currentPath, parentPath, isRootsView, currentIsJjRepo, currentIsGitRepo, currentHasBotSoul, entries, truncated}`。
   - 出力:
     - `[Workspace Browse] path=${map['currentPath']} jj=${map['currentIsJjRepo']} botSoul=${map['currentHasBotSoul']} parent=${map['parentPath'] ?? '(none)'} entries=${entries.length}${map['truncated'] == true ? ' (truncated)' : ''}`
     - 各サブディレクトリ `e`: `  ${e['name']} [${tags.join(',')}] -> ${e['path']}`（`tags`: `isJjRepo` なら `jj`、`hasBotSoul` なら `bot`、`isGitRepo` なら `git`、いずれも無ければ `dir`）。
3. **`/workspace switch <cwd> [--bot-home <dir> | --detach-bot-home] [--init-jj]`**:
   - **事前検証**: `<cwd>` 必須、`--bot-home` と `--detach-bot-home` の同時指定は `[Workspace Error] Cannot combine --bot-home and --detach-bot-home.`（RPC 送信 `0` 回、`failed: true`）。
   - **次スコープと `targetPersonaId` の決定**:
     - `nextHomePreview`: `--detach-bot-home` なら `null`、`--bot-home <dir>` 指定なら正規化絶対パス、両方未指定かつ現在 Bot モードなら `state.agentHomeDir`、現在 Single モードかつ切り替え先 `<cwd>` が `WorkspaceModeResolver.isBotHomeDirectory(normCwd)` を満たす場合は `normCwd`（Bot Home への switch 自動アタッチ）、それ以外は `null`。
     - `botHomeChanged`: `(state.agentHomeDir == null) != (nextHomePreview == null)` または両方非 `null` で `!WorkspaceModeResolver.pathsEqual(state.agentHomeDir!, nextHomePreview!)`。
     - 別 Bot Home への切替時に旧 Bot Home 固有のサブペルソナ ID で `ExecutionRootsResolver` が `PERSONA_NOT_FOUND` を起こすのを防ぐため、`nextHomePreview != null && botHomeChanged` のときは `targetPersonaId: 'default'` を明示指定する。
   - **RPC 呼び出し**:
     - メソッド: `_fm_agent_os/workspace_switch`
     - 引数（`WorkspaceRpcHandlers.onWorkspaceSwitch` 実コード準拠）:
       ```json
       {
         "primarySessionId": "<state.sessionId>",
         "cwd": "<rawCwd>",
         "agentHomeDir": "<nextHomePreview (明示 --bot-home または自動検出アタッチ時)>",
         "detachBotHome": "<true (--detach-bot-home 時)>",
         "initJjIfMissing": "<true (--init-jj 時)>",
         "cancelActiveChat": true,
         "targetPersonaId": "<'default' (nextHomePreview != null && botHomeChanged 時)>"
       }
       ```
   - **失敗時の完全不変性**:
     - `JsonRpcException`（非 `.jj` の `EINVAL: NOT_A_JJ_REPO`、不在パスの `ENOENT: WORKSPACE_NOT_FOUND` / `BOT_HOME_NOT_FOUND`、稼働中ジョブがある状態でのデタッチ拒否 `ECONFLICT: BOT_JOBS_ACTIVE` 等）が発生した場合、`[Workspace Error] (${e.code}${codePart}) ${e.message}` を出力し、**`CliSessionState` のモード・`cwd`・`agentHomeDir`・セッションキャッシュを一切変更せず** `const CliLineAction(failed: true)` を返す。
   - **成功時のキャッシュ失効とモード遷移（`WorkspaceRpcHandlers` 応答 `{ok, cwd, agentHomeDir, botMode, mode, needsBootstrap, jjChangeId, jjOpId, ...}`）**:
     1. デーモン側の `rebindChatSessionsWorkspace` は `primarySessionId` を新スコープへ再バインドし、他の待機チャットセッションをすべて退避（`removeSessionEntry`）する。
     2. これに合わせ CLI 側では：
        - `res['botMode'] == false`（Single モードへ遷移／継続）:
          `directSessionsByLowerPersona.clear()`, `baselineDefaultSession = null`, `cliMode = ResolvedCliMode.single`, `agentHomeDir = null`, `cwd = res['cwd']`, `targetKind = CliTargetKind.single`, `activeDirectPersonaId = null`。
        - `res['botMode'] == true` かつ `botHomeChanged == true`（Single → Bot 遷移、または別 Bot Home への切替）:
          `directSessionsByLowerPersona.clear()` し、再バインドされた `state.sessionId` を `'default'` ペルソナ（`chat:direct:default`）の `baselineDefaultSession` および `directSessionsByLowerPersona['default']` として登録し、`cliMode = ResolvedCliMode.bot`, `agentHomeDir = res['agentHomeDir']`, `cwd = res['cwd']`, `targetKind = CliTargetKind.group`, `activeDirectPersonaId = null` に設定する。
        - `res['botMode'] == true` かつ `botHomeChanged == false`（同一 Bot Home のまま対象 `cwd` のみ変更、`mode_b` ⇔ `mode_c`）:
          現在バインド中の `state.sessionId` に対応するエントリのみ保持し、**デーモン側で退避された他のすべての非プライマリ `directSessionsByLowerPersona` エントリ（および非アクティブだった場合の `baselineDefaultSession`）を破棄** した上で `cwd = res['cwd']` を更新する（以降の `/use <other>` で新 `cwd` スコープの `session/new` が遅延再取得される）。
     3. 続いて `_fm_agent_os/status`（`{'sessionId': state.sessionId}`）を 1 回呼び出し、新スコープの `configOptions`・`model`・`selectedReasoningEffort`・`jjChangeId`・`jjOpId`・`txState` を `state` に同期する。
     4. `[Workspace Switched] mode=${state.cliMode.wireValue} (${res['mode']}) cwd=${state.cwd} botHome=${state.agentHomeDir ?? '(none)'} jjChange=${state.jjChangeId ?? '(none)'}` を出力する。

---

## 5. 全 9 種デーモン非同期通知のルーティングと `--quiet` 連動描画

D-1611: 全 9 種非同期通知ルーティング・`--quiet` 連動描画・`shared_board_event` 本文非露出・`persona_deleted` 失効

- **対応 REQ**: `REQ-03`, `REQ-04`, `REQ-05`
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`
  - `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`

`AcpCliRunner.run` の `peer.onNotification` で `AcpServer` が送出する全 9 種の Notification を漏れなく処理する（実コードの正確な JSON フィールド名に基づく）：

| JSON-RPC Notification メソッド | `--quiet` 時 | 出力フォーマット・状態連動仕様（実コード JSON キー） |
| :--- | :---: | :--- |
| `session/update` | チャンク・応答は出力（Usage 雑音のみ抑制可、既存互換のため通常通りストリーム描画） | `[D-1605]` §5.3 に従い `_meta['fm_agent_os/actor']` 付きストリーム出力・`jj` メタ同期・`[WARN:CacheMiss]` 表示。 |
| `_fm_agent_os/permission_cancelled` | 承認待ち解除実行 | 既存 `CliPermissionHandler.handlePermissionCancelled`（ID 一致検査）を維持。 |
| `_fm_agent_os/growth_event` | **出力抑止** | 実キー `{kind, personaId, jobId, skills, jjChangeId, triggerReason, noopReason, errorMessage}` → `[Growth] kind=$kind persona=$personaId...`（既存出力互換維持）。 |
| `_fm_agent_os/board_event` | **出力抑止** | 実キー（`BoardEvent.toJson`）: `{eventKind, kind, cardId, fromState?, toState?, personaId, contextId, runPhase, details?}` → `finishTurnDisplay()` 後、`[Kanban Event] kind=${eventKind} card=$cardId${fromState != null || toState != null ? ' ${fromState ?? '?'}->${toState ?? '?'}' : ''} actor=@$personaId` を出力。 |
| `_fm_agent_os/shared_board_event` | **出力抑止** | 実キー（`SharedBoardEvent.toJson`）: `{eventKind, agentHomeDir, activeBoardId, board?, actorType, actorId, timestampUtc}`。<br>**【D-3 厳守】`board['contentMarkdown']` は絶対に参照・出力しない**。`board['boardId']` と `board['charCount']` のみを使い、`[Shared Board Event] kind=$eventKind boardId=${board['boardId'] ?? '(none)'} active=${activeBoardId ?? '(none)'} by=$actorType:$actorId${charPart}` を出力。 |
| `_fm_agent_os/chat_event` | 状態通知は抑止（未ストリームのグループ Bot 発言本文のみ出力） | 実キー（`GroupChatEvent.toJson` / `_emitChatTaskNotification` / `group_round_finished`）: `{eventKind, streamContextId, personaId?, activity?, entry?, botTurnCount?, maxBotTurns?, stopReason?, speakers?}`。<br>`[D-1605]` §5.3 の重複排除規則に加え、`eventKind == 'task_notification'` は `[Chat Task] ${entry['text']}`、`eventKind == 'system_notice'` は `[Group Notice] ${entry['text']}` を描画。 |
| `_fm_agent_os/persona_event` | キャッシュ失効は常時実行、**行出力のみ抑止** | 実キー（`PersonaEvent.toJson`）: `{eventKind, agentHomeDir, personaId, reloadedSessionCount, archivedPath?, timestampUtc}`。<br>① `eventKind == 'persona_deleted'` のとき、`state.evictDeletedPersona(personaId)` で `directSessionsByLowerPersona` から即時削除し、現在 `/use` 中のペルソナだった場合は `group` ターゲットへ戻す。<br>② `!state.quiet` なら `[Persona Event] kind=$eventKind persona=@$personaId reloaded=$reloadedSessionCount` を出力。 |
| `_fm_agent_os/workspace_event` | **出力抑止** | 実キー（`WorkspaceRpcHandlers.onWorkspaceSwitch`）: `{cwd, agentHomeDir, botMode, mode, needsBootstrap, jjChangeId, jjOpId}` → `/workspace switch` 実行中（自コマンド応答で表示するため重複抑止フラグ中）を除き、`[Workspace Event] mode=$mode cwd=$cwd botHome=${agentHomeDir ?? '(none)'}` を出力。 |
| `_fm_agent_os/team_event` | **出力抑止** | 実キー（`TeamEvent.toJson`）: `{eventKind, personaId, targetPersonaId?, contextId, runPhase, summary}` → `[Team Event] kind=$eventKind actor=@$personaId${targetPersonaId != null ? ' target=@$targetPersonaId' : ''} summary="$summary"` を出力。 |

---

## 6. `REQ-03`・`REQ-04`・`REQ-05` の具体的確認手順（[30_requirement.md](./30_requirement.md) §2 対応）

| 対象 REQ / 受入条件 | 確認手段・テストファイル（予定） | 具体的な検証操作と期待結果 |
| :--- | :--- | :--- |
| **`REQ-03` (1)(2)** Mode B / Mode C 双方での `/kanban` 一連操作・`discussionLog`・`board_event` | `E1`: `packages/agent_acp/test/cli_kanban_and_shared_board_test.dart`<br>`E2`: 実デーモン接続 CLI 観測 | ① **Mode B**（`botHome == cwd`、代表 `default` のみ）および **Mode C**（`botHome != cwd`、`implementer` / `reviewer` サブプロファイル）の双方で、`/kanban create` → `/kanban list` → `/kanban update` → `/kanban transition <id> ready`（自律実行・`STEP_LIMIT_REACHED` / `needs_input` からの `/kanban continue`・`/kanban answer`）→ `/kanban review <id> --wait` → `/kanban show <id>` を実行し、`discussionLog` のレビュー所見全文と `[Kanban Event]` 通知が出力されることを検証する。 |
| **`REQ-03` (3)** カンバン異常系・職務分掌 `EPERM`・`--fail-on-error` | `E1`: `cli_kanban_and_shared_board_test.dart` | 不在 `cardId` の `show`/`transition`（`ENOENT`）、不正状態名（`EINVAL: INVALID_CARD_STATE`）、不在担当者（`PERSONA_NOT_FOUND`）、実装ペルソナ自身による `review -> done` 遷移（`EPERM`）、稼働中カードの重複 `continue`（`ECONFLICT`）で明示エラーが表示され、`--fail-on-error` 指定時に exit `1` となることを検証する。 |
| **`REQ-04` (1)(2)** `/board` 安全既定値・ラウンドトリップ完全一致・`created` 明示・連続追記 | `E1`: `cli_kanban_and_shared_board_test.dart`<br>`E2`: 実デーモン接続 CLI 観測 | REPL・バッチ双方で `/board list` → 不在 ID への `/board append memo_01 --file p1.md --title "メモ"`（`created=true`, アクティブボード不変 `setActive=false`）→ `/board read memo_01 --raw` → `/board append memo_01 --file p2.md`（`created=false`, 自動改行挿入）→ 空ファイル `append`（本文不変）→ `/board active memo_01` → `/board read`（ID 省略でアクティブ読取）を実行し、日本語・複数行・前後空白が 100% 一致し連続追記の欠落がないことを検証する。 |
| **`REQ-04` (3)** `contentMarkdown` 完全非露出（D-3） | `E1`: `cli_kanban_and_shared_board_test.dart` | ユニークマーカー文字列 `SECRET_BOARD_BODY_MARKER_9941` を含むファイルを `/board append` および `/board active` した際、CLI の `stdout` / `stderr`（`append` 応答・エラー出力・`shared_board_event` 通知出力すべて）に当該マーカーが **`0` 回** しか出現せず、続く `/board read` 実行時のみ出現することを厳密検証する。 |
| **`REQ-04` (4)** `/board` 異常系・UTF-8 厳格検証・timeout 自動再試行ゼロ（D-2） | `E1`: `cli_kanban_and_shared_board_test.dart`<br>`E2`: 実機 `--fail-on-error` 観測 | ① 非存在 ID への `/board read no_such`（`ENOENT`）、不正 ID `../bad`（`EINVAL`）、不在 `--file`、不正 UTF-8 バイト列（`[0xFF, 0xFE, 0xC3, 0x28]`）ファイルへの `/board append` がすべて失敗し `--fail-on-error` で exit `1` となること。<br>② `shared_board_save` 応答を遅延させるモック daemon に対し `/board append ... --timeout-ms 80` を実行し、`TIMEOUT: UNKNOWN_OUTCOME` で失敗かつ daemon が受信した `shared_board_save` フレーム数が **厳密に `1` 回のみ**（再送ゼロ）であることを検証する。 |
| **`REQ-05` (1)〜(4)** `/personas`, `/history`, `/workspace`, 全非同期通知 | `E1`: `packages/agent_acp/test/cli_personas_history_workspace_test.dart`<br>`E2`: 実デーモン接続観測 | ① `/personas`・`/personas inspect` が HTTP リクエスト `0` 回でモデル・解決層・4 定義ファイル・スキルを表示し不在 ID でエラーとなること。<br>② Single / Bot 1:1 / Bot `group` の 3 文脈で `/history [--limit <n>]` が動作し、`--limit 0` / `--limit 1001` / Single での `/history group` がエラー拒否されること。<br>③ `/workspace status`, `browse`, `switch`（Single → Bot アタッチ、対象 `cwd` 切替、デタッチ、非 `.jj` 拒否、`BOT_JOBS_ACTIVE` 拒否時の状態不変）とキャッシュ失効を検証すること。<br>④ `chat_event`, `persona_event`（`persona_deleted` キャッシュ失効含む）, `workspace_event`, `team_event` の描画と `--quiet` 抑止を検証する。 |
