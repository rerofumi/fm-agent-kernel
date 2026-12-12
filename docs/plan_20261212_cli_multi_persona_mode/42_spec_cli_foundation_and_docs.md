# 42_spec_cli_foundation_and_docs.md — 詳細仕様③：未知 `/` Fail-Closed・汎用 `/rpc`・既存不具合修正・バッチ補助・現行ドキュメント＆Pure-Wire 維持（`D-1612` 〜 `D-1616`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-06`, `REQ-07`, `REQ-08`（おまかせ採用解釈 `OMK-05`／技術境界 `A-04`, `A-05`）
- **主対象パッケージ・文書**: `packages/agent_acp`, `packages/agent_wire`, `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/`

---

## 1. 未知 `/` スラッシュコマンド Fail-Closed 拒否と汎用 `/rpc`

D-1612: 未知 `/` コマンド Fail-Closed 拒否（LLM 送信 0 回）と汎用 `/rpc`（メソッド補完・生 JSON／`--file`・timeout 非再試行）

- **対応 REQ**: `REQ-06` (1)(2)（`A-04`）
- **変更対象ファイル**: `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`

### 1.1 未知 `/` スラッシュコマンドの即時拒否（REPL / バッチ共通）

- `CliSlashCommandHandler.tryHandle(String trimmed)` において、`trimmed.startsWith('/')` が `true` の場合は **決して `null` を返さない**。
- 既知のいずれのスラッシュコマンド（および `[D-1606]` のモード外 Bot 専用コマンド判定）にも一致しなかった場合：
  1. 第 1 トークン `cmdToken = trimmed.split(RegExp(r'\s+')).first` を抽出する。
  2. `out.writeln('[Command Error] Unknown slash command "$cmdToken" (type /help for available commands).');` を出力する。
  3. `return const CliLineAction(failed: true);` を返す。
- これにより、`/borad` や `/kanbna` のようなタイポが `AcpCliRunner._dispatchLine` へフォールスルーして `session/prompt` や `_fm_agent_os/group_chat_send` へ誤送信されることを **100% 遮断**（LLM リクエスト数 `0` 回）し、`--fail-fast` / `--fail-on-error` とも一貫連携する。

### 1.2 汎用 `/rpc` コマンド仕様（両モード共通）

- **構文**: `/rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]`
- **メソッド名正規化規則**:
  - `AcpServer._handleRequest` の実コード全 44 メソッドと照合した結果、スラッシュを含まない標準メソッドは `'initialize'` のみであり、拡張メソッドはすべて `'_fm_agent_os/<name>'` である。
  - したがって `<method>` が `'/'` を含む場合または `<method> == 'initialize'` の場合はそのまま使用し、それ以外のスラッシュなし識別子（例: `board_list`, `runtime_settings_get`）は自動的に `'_fm_agent_os/<method>'` へ正規化する。
- **インライン JSON ＆オプション解析アルゴリズム（クォート破壊防止）**:
  - 利用者が `/rpc board_list {"cwd":"E:\\repo"}` のように外側シングルクォートなしで生 JSON を入力した場合、`splitWireCommandArgs` を全体にそのままかけると内部の `"` が剥がれて不正 JSON になる。これを防ぐため以下の 2 段階で解析する：
    1. `/rpc` 直後の先頭トークン `<rawMethod>` を切り出す（空なら Usage エラー `failed: true`）。
    2. 残りの文字列 `tail` を走査する：
       - `tail` の先頭が `{`（生インライン JSON オブジェクト）または `[`（非オブジェクト JSON 検査用）で始まる場合は、JSON 文字列リテラル内のエスケープ `\"` を考慮した括弧バランス走査で JSON リテラル部分 `inlineJsonRaw` をそのまま切り出し、後続の残り文字列に対してのみ `splitWireCommandArgs` で `--timeout-ms <ms>` 等を解析する。
       - それ以外（クォートで囲まれた `'{"a":1}'` や `--file <path>` 先行指定など）は `splitWireCommandArgs(tail)` でトークン分割し、`--file <path>`, `--timeout-ms <ms>`, および最大 1 個の位置引数 `inlineJsonRaw` を抽出する。
    3. `inlineJsonRaw != null` と `--file <path>` の同時指定、未知フラグ、`--timeout-ms` の非正整数指定はすべて RPC 送信前に `[RPC Error]`＋`failed: true` とする。
    4. `--file <path>` 指定時は実在確認＋`Utf8Decoder(allowMalformed: false)` で厳格読込を行う（不在／不正 UTF-8 は `[RPC Error]`＋`failed: true`）。
    5. `inlineJsonRaw` またはファイル内容が指定された場合は `jsonDecode` し、デコード結果が **`Map`（JSON オブジェクト）であることを検証** する（配列 `[]`・数値・文字列・構文エラーは `[RPC Error] Params must be a valid JSON object ...` として RPC 送信前に `failed: true`）。両方省略時は `const <String, dynamic>{}` を `params` とする。
- **送信・出力・timeout 非再試行**:
  - `await peer.sendRequest(resolvedMethod, paramsMap, timeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null)`
  - 正常時: `const JsonEncoder.withIndent('  ').convert(result)` を `out.writeln(...)` で出力し `CliLineAction()` を返す。
  - `JsonRpcException`: `[RPC Error] code=${e.code} message=${e.message}${e.data != null ? ' data=${jsonEncode(e.data)}' : ''}` を出力し `CliLineAction(failed: true)` を返す。
  - `TimeoutException`: **自動再試行を一切行わず**（送信 1 回限り）、`[RPC Error] (TIMEOUT: UNKNOWN_OUTCOME) Request "$resolvedMethod" timed out after ${timeoutMs}ms (automatic retry disabled).` を出力し `CliLineAction(failed: true)` を返す。

---

## 2. 既存スラッシュコマンド＆セッション再開の不具合修正 4 点

D-1613: 既存不具合修正 4 点（`/diff` ハイブリッド解決、`/reflect` 整合、`--resume-session` 復元同期、`/answer` mid-turn 共通化）

- **対応 REQ**: `REQ-06` (3)（`OMK-05`, `A-05`）
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`
  - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
  - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`

### 2.1 `/diff` のリビジョン vs タスク ID ハイブリッド解決（`OMK-05`）

- **構文**: `/diff [--rev <rev> | --task <taskId> | <revOrTaskId>]`
- `VcsStackRpcHandlers.onJjDiff`（`vcs_stack_rpc_handlers.dart` §299-358）は `taskId` 指定時に `stackMgr.getTask(taskId)` を引き、`taskId` 未指定時は `jjDriver.diff(rev: rev ?? '@')` を実行する。これと完全整合する以下の解決手順を実装する：
  1. 引数なし（`/diff`）: `_fm_agent_os/jj_diff` に `{'sessionId': state.sessionId}` を送信する（`@` の差分）。
  2. `--rev <rev>` 明示時: `_fm_agent_os/jj_diff` に `{'sessionId': state.sessionId, 'rev': rev}` を送信する。
  3. `--task <taskId>` 明示時: `_fm_agent_os/jj_diff` に `{'sessionId': state.sessionId, 'taskId': taskId}` を送信する。
  4. 単一位置引数 `<arg>` 指定時（`--rev` と `--task` の同時指定や 2 個以上の位置引数は Usage エラー `failed: true`）:
     - まず `<arg>` がタスク／カード ID 許容パターン `RegExp(r'^[a-zA-Z0-9_-]{1,48}$')`（`StackedTaskRegistry.validTaskIdPattern` と同一）に一致するか判定する。`@-`, `@--`, `main..@`, `::@`, `trunk()` 等の `jj` revset 記号を含む文字列は不一致のため、追加 RPC なしで即座に **`'rev': arg`** として送信する。
     - パターンに一致する場合（例: `task_a`, `card_01`, またはブックマーク／changeId `kxyz1234`）は、`_fm_agent_os/stack_list`（`{'sessionId': state.sessionId}` — 実コードで `boardCoordinator.restoreAndReconcile()` も自動実行され `/stack` タスクと `/kanban` カードの双方が `tasks` 配列に含まれる）を 1 回照会し、`tasks` 内に `t['taskId'] == arg` が存在すれば **`'taskId': arg`**、存在しなければ（または `stack_list` 未実装モック環境なら）**`'rev': arg`** として `_fm_agent_os/jj_diff` を呼び出す。

### 2.2 `/reflect` の引数検証と `--persona` 指定時の `sessionId` 分離

- **構文**: `/reflect [wait | --wait | --no-wait] [--persona <personaId>]`
- **引数規則**:
  - 既定は `wait = true`（同期完了待機）。`wait`（旧 `docs/ref_cli.md` 後方互換の位置引数）および `--wait` も `wait = true` として受理する。`--no-wait` 指定時は `wait = false`。
  - `wait`/`--wait` と `--no-wait` の同時指定、または未知の引数・フラグ（例: `/reflect bogus`）は RPC 送信前に `[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]` で `failed: true` とする。
- **`ContextGrowthRpcHandlers.onReflect` 実コードとの重要な配線規則**:
  - `context_growth_rpc_handlers.dart` §150 は **`if (rawSessionId == null && rawPersonaId != null)`** のときのみ指定ペルソナ対象の `triggerReflectForPersona` に入り、`sessionId` が同時指定されていると `sessionId` 側のペルソナを優先してしまう。
  - したがって `--persona <id>` が指定された場合は、`normalizedId = WorkspaceModeResolver.normalizePersonaToken(id)` を検証した上で **`sessionId` を含めず** `{'agentHomeDir': ?state.agentHomeDir, 'personaId': normalizedId, 'wait': wait}` を `_fm_agent_os/reflect` に送信する（Single モードで呼ばれた場合はサーバーが `EINVAL: REFLECT_REQUIRES_BOT_MODE` を返しエラー表示される）。
  - `--persona` 未指定時は従来通り `{'sessionId': state.sessionId, 'wait': wait}` を送信する。

### 2.3 `--resume-session <sessionId>` のコールドデーモン復元・状態同期

- **現行コードで確認した課題**:
  1. `AcpCliRunner.run` で `resumeSessionId != null` のとき `state.sessionId = resumeSessionId` を代入するだけでバナーを出すため、モデル・推論強度・`jj` 状態・Bot モード情報が未同期のままになり、存在しない `sessionId` でも起動してしまう。
  2. さらに `AcpCliRunner` が起動した直後の新規子 `agent_os_daemon` は `session/new` を呼んでいないため `ActorSessionManager._knownStateRoots` が空であり、`AcpServer.requireOrReloadSession` が `hintStateRootDir` を渡さないためディスク上に実在するスナップショットも `SESSION_SNAPSHOT_NOT_FOUND` になる。
- **サーバー側最小補強（`acp_server.dart` & `session_rpc_handlers.dart`）**:
  1. `AcpServer.requireOrReloadSession(Map<String, dynamic> params)` において、`AcpRpcParams(params)` から `hintHome = reader.optionalNonEmptyString('agentHomeDir') ?? _activeAgentHomeDir ?? (!_hasDetachedBotHome ? config.defaultAgentHomeDir : null)`、`hintCwd = reader.optionalNonEmptyString('cwd') ?? _activeWorkspaceCwd` を読み取り、`hintStateRootDir: hintHome ?? hintCwd` を `actorManager.getOrReloadBySessionId(...)` に渡す。リロード成功時は `recordActiveWorkspaceFromSession` を呼び、`ensureAcpSession(..., initialCatalog: defaultModelCatalog, ...)` でモデル候補も初期化する。
  2. `SessionRpcHandlers.onStatus`（`sessionId` 指定時）の応答マップに `'configOptions': session.buildConfigOptions()` を追加する（既存キーは 100% 維持）。
- **CLI 側起動同期（`AcpCliRunner.run`）**:
  - `resumeSessionId != null` のとき、バナー出力前に `_fm_agent_os/status` を `{'sessionId': resumeSessionId, 'cwd': resolved.cwd, if (resolved.botHome != null) 'agentHomeDir': resolved.botHome}` で呼び出す。
  - 不在 `sessionId` 等で `JsonRpcException` が返った場合は既存の `on JsonRpcException` ハンドラで `[ACP Error ...]` を `stderr` に出力し、デーモンをクリーン終了して **終了コード `1`** を返す。
  - 成功時は応答の `configOptions`, `model`, `selectedReasoningEffort`, `jjChangeId`, `jjOpId`, `txState`, `totalTokensUsed`, および `executionRoots` / `sessionKey` を `state` に反映する：
    - `executionRoots['agentHomeDir'] != null` の場合:
      - もし `--mode single` が明示強制されていた場合は矛盾エラーを `stderr` に出力して終了コード `1` で終了する。
      - それ以外は `state` を Bot モード（`agentHomeDir = roots['agentHomeDir']`, `cwd = roots['targetWorkspaceDir']`）に設定し、復元されたペルソナ `pId = sessionKey['personaId'] ?? roots['personaId'] ?? 'default'`・`ctxId = sessionKey['contextId'] ?? 'chat:direct:$pId'` を `directSessionsByLowerPersona[pId.toLowerCase()]`（`pId == 'default'` なら `baselineDefaultSession` にも）へ登録し、対話ターゲットを `direct:<pId>` としてバナーを描画する。
    - バナー描画直後（`!quiet` 時）、`statusMap['suspended'] == true` の場合は `renderer.writeSuspendedSummary(statusMap)` を呼び出し、保留中の質問と `/answer <response>` 案内を即座に表示する。

### 2.4 `/answer` 再開ターン中の mid-turn 制御共通化

- `AcpCliRunner` と `CliSlashCommandHandler` で単一のターン実行ラッパー（または `CliSlashCommandHandler` への `StdinLineRouter? stdinRouter` 注入＋`runGuardedSessionTurn` ヘルパ）を共有する。
- `/answer <text>` による `_fm_agent_os/session_resume` 実行中も、通常の `session/prompt` ターンと全く同じ `stdinRouter?.setMidTurnCommandHandler(...)`（`/cancel` → `session/cancel`＋`clearPendingPermissionWait()`、および `/pause`, `/stop`, `/resume [msg]`, `/cont [msg]`, `/kill [pid]`, `/ps`）を有効化し、`finally` で確実に `state.turnActive = false`・`permissionHandler.clearPendingPermissionWait()`・`stdinRouter?.setMidTurnCommandHandler(null)` を実行する。

---

## 3. バッチ・パイプ検証補助 CLI オプション

D-1614: バッチ・パイプ補助オプション（`--quiet`, `--fail-fast`, `--batch-file`, `--kanban-max-steps`）と終了コード契約

- **対応 REQ**: `REQ-06` (4)
- **変更対象ファイル**: `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`

### 3.1 追加 CLI オプション一覧（`AcpCliRunner.buildArgParser()`）

| オプション | 短縮 | 種別・既定値 | 検証・動作仕様 |
| :--- | :---: | :--- | :--- |
| `--mode <auto\|single\|bot>` | — | `Option`（既定 `'auto'`） | `[D-1601]`, `[D-1602]` 参照（不正・矛盾時はデーモン起動前に exit `64`）。 |
| `--quiet` | `-q` | `Flag`（既定 `false`, `negatable: false`） | 起動時の `Auto-detected Bot Home` 通知、起動バナー、対話ガイダンス文、およびバックグラウンド非同期イベント雑音（`[D-1611]`）を抑止し、コマンド出力・応答本文・明示エラーのみを出力する。 |
| `--fail-fast` | — | `Flag`（既定 `false`, `negatable: false`） | バッチ実行中にある 1 行が `action.failed == true` となった時点で **後続のバッチ行を一切実行せず** ループを抜け、デーモン `stdin` を閉じてクリーンシャットダウンした上で **終了コード `1`** を返す（`--fail-on-error` 未指定でも `--fail-fast` 単独で失敗時は exit `1`、成功時は exit `0`）。既存の `--fail-on-error` 単独指定時は従来通り全行実行後に 1 件でも失敗があれば exit `1` を返す。 |
| `--batch-file <path>` | — | `MultiOption`（`splitCommas: false`） | **デーモン起動前** に各パスを検証する。空パス・ファイル不在・ディレクトリ指定・不正 UTF-8 バイト列（`Utf8Decoder(allowMalformed: false)` 失敗）の場合は `stderr` にエラーを出力し **終了コード `64`** で即終了する。各行を `trim()` し、空行および **`#` で始まるコメント行** をスキップして実行キューへ追加する（`--batch-commands` と併用時は `--batch-file` → `--batch-commands` の順で連結し、`--batch-commands` でも `#` 先頭コメント行をスキップする）。 |
| `--kanban-max-steps <n>` | — | `Option`（省略可） | `1..1000` の整数であることをデーモン起動前に検証（範囲外・非整数は `stderr` 出力＋exit `64`）。`SharedDaemonLauncher.resolve(..., kanbanMaxSteps: kanbanMaxSteps)`（`[D-1601]`）経由で子 `agent_os_daemon` に `--kanban-max-steps <n>` を転送する。 |

---

## 4. 運用前提・監査限界・現行ドキュメント＆チートシート整備

D-1615: 現行 4 文書＋索引（`README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/*`）整備と過剰断定禁止

- **対応 REQ**: `REQ-07`
- **編集対象文書**:
  1. `README.md`
  2. `README.en.md`
  3. `docs/ref_cli.md`
  4. `docs/cheatsheet/shared_board_cli_ops.md`（新設）および `docs/cheatsheet/index.md`

### 4.1 各文書の必須記載項目

1. **`README.md` および `README.en.md`（日英同義反映）**:
   - 「できるファイルの説明 / Built Files」の `build/acp_cli_client.exe` 行および「簡単な使い方 / Quick Start」を更新し、Single Agent モード（Mode A）と Multi-Persona Bot モード（Mode B/C：Bot Home 自動検出、`--mode`、`/use` グループ／1:1 切替、`/kanban`、`/board`、`/personas`、`/rpc`）に対応している旨を明記する。
   - 「簡単な使い方 / Quick Start」末尾（または専用サブセクション「運用上の注意 / Operational Notes」）に、日英同義で以下 **3 点** を明記する：
     1. **同一 Bot ホームでの複数 `agent_os_daemon` 同時起動禁止**: 共有テキストボード等の書き込み直列化は単一 `agent_os_daemon` プロセス内のミューテックスでのみ行われるため、同一 Bot ホームに対して複数の `agent_os_daemon`（複数の `acp_cli_client` / `acp_kanban_app` / 外部 ACP クライアント）を同時に起動しないこと（複数 daemon 共有構成は整合性保証およびサポートの対象外）。
     2. **`/board read` の本文出力とログ露出注意**: 共有テキストボードの `/board read` はボード本文をそのまま標準出力へ書き出すため、秘匿したい本文を CI ログや共有端末ログに残したくない場合はリダイレクト先・出力取り扱いに注意すること（なお `/board append` 応答やイベント通知には本文は出力されない）。
     3. **記録アクター（`human/human`）の非監査性**: CLI から実行する共有ボード・カンバン操作の `actorType` / `actorId` は現状 `human` / `human` 固定であり、実行ユーザー本人を認証・証明するものではないため監査証跡としては使用しないこと。
2. **`docs/ref_cli.md`（実装との 100% 同期）**:
   - §1 起動例: Single モード、Bot Home 自動検出起動（Mode B / Mode C）、`--mode single|bot` 強制、`--persona` 初期 1:1、`--resume-session`、`--batch-file` + `--quiet` + `--fail-fast`、`context inspect` 自動検出の例に刷新。
   - §2 CLI オプション一覧: `AcpCliRunner.buildArgParser()` の全オプション（`--mode`, `--kanban-max-steps`, `--batch-file`, `--fail-fast`, `--quiet` / `-q` 追加）および不正引数・矛盾指定時の終了コード `64`／実行失敗時の `--fail-on-error`・`--fail-fast` 終了コード `1` を網羅記載。
   - §3 REPL スラッシュコマンド一覧: Single / Bot モード対応表、`/use`, `/personas`, `/history`, `/kanban`（9 サブコマンド）, `/board`（4 サブコマンド、既定 `mode=append`・`setActive=false`、`created` 明示、`append` 応答・エラー・通知での本文非露出、`read` 露出注意、timeout 時自動再試行なし）, `/workspace`（3 サブコマンド）, `/rpc`、修正後の `/diff`・`/reflect`・`/answer`、および未知 `/` コマンドの fail-closed エラー化を記載。
3. **`docs/cheatsheet/shared_board_cli_ops.md`（新設）＋ `docs/cheatsheet/index.md`（索引 1 行追加）**:
   - 確認日・対象版・実コード根拠（`SharedBoardCoordinator._boardMutex`, `SharedBoardStore`, `SharedBoardRpcHandlers`, `CliKanbanAndBoardCommands`）を明記し、① 単一 daemon 内の Level 1 `AsyncMutex` 直列化と自動改行／LF 正規化仕様、② 別プロセス daemon 間には OS ファイルロックが無く last-write-wins 構造であること（複数 daemon 同時書き込みの再現試験は未実施・非サポート運用前提）、③ D-2（timeout 時再試行禁止）と D-3（CLI 側での `contentMarkdown` 非露出責務分離・`human/human` 固定の監査限界）、④ ローカル検証コマンドと観測結果を記録する。
   - `docs/cheatsheet/index.md` の表末尾にリンク切れのない参照行を追記する。
4. **過剰断定表現ゼロ規律**:
   - 上記すべての新規・更新文書において、未実施の複数 daemon 同時書き込みに関して「未再現なので安全」「実害はない」「問題ない」と読める表現を **`0` 件** とする。

---

## 5. Pure-Wire 境界・既存テスト互換・単体 AOT 3 `.exe` 維持

D-1616: 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・`stdout` 純度・秘密マスク・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` 維持

- **対応 REQ**: `REQ-08`

### 5.1 アーキテクチャ純度と秘密マスク維持条件

1. **7 パッケージ依存 DAG 不変**: いずれの `pubspec.yaml` にも新規外部依存や逆方向依存を追加しない。`embed_web_assets.dart --check` および `stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5`）が 100% 無修正 pass すること。
2. **デーモン `stdout` 純度と `session/update` ルートキー純度**: `agent_os_daemon` 側の `stdout` 直接参照ゼロ（`E3-3`）および `session/update` の `allowedUpdateKeys` 集合を一切変更しない。
3. **秘密情報マスク**: `JsonRpcPeer`（`WireSecretRedactor`）およびデーモン側 `SecretRedactor` による環境変数・API キー・Bearer トークン秘匿を全コマンド・全通知（`/rpc` や `/kanban`・`/board` 含む）で維持する。

### 5.2 既存テストスイート（119 ファイル）への影響確認結果

基準ソース版（`aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`）の全既存 CLI / Workbench テストを精査し、本設計が **既存テストの期待値変更を必要としない（後方互換 100%）** ことを確認済みである：
- `acp_cli_and_purity_test.dart`: 非 Bot `.jj` リポジトリでの `/model`, `/status`, `/quit`, `[WARN:CacheMiss]` → Single モード（`mode_a`）として既存出力アンカー完全維持。
- `acp_reasoning_effort_and_cli_test.dart`: `/help` の部分一致 `'/effort [<level|default>]'`（`[D-1606]` §6.3 で両モードの `/help` に保持）、`--fail-on-error` 未指定時の継続終了 `exit == 0` を完全維持。
- `acp_stage3_team_and_cli_test.dart`: `AcpCliRunner.buildArgParser()`, `resolveDaemonLaunch`, `writeTurnEndedSummary` の既存引数・出力完全維持。
- `acp_subprocess_permission_unit_test.dart`: バナー先頭行 `'=== FM Agent OS — ACP CLI Client ==='`、対話承認・mid-turn `/ps`・`/cancel` 完全維持。
- `cli_context_inspect_and_bot_commands_test.dart`: `context inspect` 3 モード（HTTP `0` 回）および `--bot-home` バッチ（`/context`, `/reload`, `/skills`, `/growth`, `/quit`）が `[D-1603]` の基準 `'default'` セッション保持により無修正で exit `0` pass。
- `kanban_workbench_server_test.dart`: `KanbanCliRunner.isBotHomeDirectory` / `resolveWorkspacePaths` の静的シグネチャを `[D-1602]` で維持するため無修正 pass。

---

## 6. `REQ-06`・`REQ-07`・`REQ-08` の具体的確認手順（[30_requirement.md](./30_requirement.md) §2 対応）

| 対象 REQ / 受入条件 | 確認手段・テストファイル（予定） | 具体的な検証操作と期待結果 |
| :--- | :--- | :--- |
| **`REQ-06` (1)** 未知 `/` コマンド Fail-Closed 拒否 | `E1`: `packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart` | Single モード・Bot `group`・Bot `1:1` のすべてで `/borad`, `/unknown_cmd arg` を入力した際、`[Command Error] Unknown slash command` が出力され、モック／フェイク LLM ドライバおよび `session/prompt` / `group_chat_send` 呼び出し回数が **`0` 回** であり、`--fail-on-error` / `--fail-fast` で exit `1` となることを検証する。 |
| **`REQ-06` (2)** 汎用 `/rpc` 直接呼び出し | `E1`: `cli_foundation_fixes_and_rpc_test.dart`<br>`E2`: 実デーモン接続観測 | `/rpc runtime_settings_get`（短縮名補完）、`/rpc _fm_agent_os/board_list {"cwd":"..."}`（クォートなし生 JSON）、`/rpc ... --file params.json`、非オブジェクト JSON `/rpc status [1,2]`（送信前エラー）、未知メソッド（`-32601`）、および遅延モックに対する `--timeout-ms 80`（送信厳密 `1` 回・再試行ゼロ）を検証する。 |
| **`REQ-06` (3)** `/diff`, `/reflect`, `--resume-session`, `/answer` 修正 4 点 | `E1`: `cli_foundation_fixes_and_rpc_test.dart` | ① `/diff @-` が `TASK_NOT_FOUND` にならずリビジョン差分を返し、`/diff <taskId>` および `/diff --task <id>` / `/diff --rev @-` も成功すること。<br>② `/reflect`（既定同期・`wait`・`--no-wait`・`--persona reviewer` での該当ペルソナ内省起動・未知引数エラー）を検証。<br>③ サスペンド／保存済みセッションに対する新規デーモンでの `--resume-session <id>` 起動でバナーのモデル・推論強度・`jj` 状態・Bot モードが復元され、不在 ID で exit `1` となること。<br>④ `/answer <text>` 再開ターン実行中に mid-turn `/pause` → `/resume` および `/cancel` が機能することを検証する。 |
| **`REQ-06` (4)** `--quiet`, `--fail-fast`, `--batch-file`, `--kanban-max-steps` | `E1`: `cli_foundation_fixes_and_rpc_test.dart`<br>`E2`: 実バイナリバッチ観測 | `--quiet` でのバナー・イベント抑止、`--fail-fast` で 2 行目失敗時に 3 行目が実行されず exit `1` となること、`--batch-file` の `#` コメント行スキップと不在ファイル時のデーモン起動前 exit `64`、`--kanban-max-steps` の `1..1000` 境界検査（`0` / `1001` で exit `64`）とデーモン転送（`/rpc runtime_settings_get` で `kanbanMaxStepsPerTurn` 反映確認）を検証する。 |
| **`REQ-07` (1)〜(4)** 現行 4 文書＋索引整備・断定ゼロ | `E3`: 文書内容・リンク・正規表現照合 | ① `README.md` / `README.en.md` の運用前提 3 点＋CLI 2 モード記述の同義照合、② `docs/ref_cli.md` と `buildArgParser()` / `CliSlashCommandHandler` の全オプション・全コマンド照合、③ `docs/cheatsheet/shared_board_cli_ops.md` 実在と `docs/cheatsheet/index.md` リンク確認、④ 全対象文書で「未再現＝安全」断定表現が `0` 件であることを照合する。 |
| **`REQ-08` (1)〜(3)** Pure-Wire・全テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` | `E1`, `E2`, `E3`: 全体検証スイート | ① `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`、<br>② 全 7 パッケージ `mise exec -- dart analyze`（`0 issues`）、<br>③ `mise run build`（3 `.exe` 最新ビルド）、<br>④ 全 7 パッケージ `dart test`（`stage3_architecture_and_purity_test.dart` 含む全スイート `0 fail / 0 skip`）、<br>⑤ `dart run packages/agent_acp/bin/acp_cli_client.dart` と、`dart`/`mise` を `PATH` から除外したクリーン環境下の単体 `build\acp_cli_client.exe` の双方で Single モードおよび Bot モード（自動検出・`/board`・`/kanban`・`/personas`・`/rpc`）を実行し `exitCode == 0` を実観測する。 |
