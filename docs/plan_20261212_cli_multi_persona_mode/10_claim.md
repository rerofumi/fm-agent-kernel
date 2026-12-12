# 10_claim.md — 要望・背景・現行コード調査で特定した課題と不確実性（`acp_cli_client` マルチペルソナ Bot モード導入＆テスト CLI 実用拡張）

- **プラン**: `docs/plan_20261212_cli_multi_persona_mode/`
- **プロセス区分**: `Full`（`acp_cli_client` における Single Agent モード［Mode A］／Multi-Persona Bot モード［Mode B/C］の 2 モードアーキテクチャ導入、`agent_wire` を介した Bot Home 自動検出の共通化、`/use` によるグループチャット／1:1 ペルソナ対話の動的切替、カンバン・共有テキストボード・ペルソナ・チャット履歴・ワークスペース・汎用 `/rpc` コマンド群と非同期イベント描画の追加、既存不具合修正、および運用前提ドキュメント整備を複数ワークパッケージで設計・検証する計画）
- **作成日**: `2026-12-12`
- **基準ソース版**: Git `HEAD` commit `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`（7 パッケージ構成、製品コード未コミット変更 `0` 件、既存 `*_test.dart` `119` 件）
- **主根拠**:
  - 元要望・合意決定メモ: [00_memo.md](./00_memo.md)
  - 先行検討議事録（外部共有ボード記録）: `e:\ao_bots\shared_boards\board_1796819202009.md`（`2026-12-09` 共有テキスト CLI 改良決定記録）
  - 現行 CLI / アーキテクチャ仕様: [docs/ref_cli.md](../ref_cli.md), [docs/architect.md](../architect.md), [docs/cheatsheet/acp_protocol.md](../cheatsheet/acp_protocol.md), [docs/cheatsheet/bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md)
- **関連文書**:
  - 利用場面・代表操作・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求一覧・受け入れ条件・検証範囲（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 当初の問題意識と発展の経緯

### 1.1 きっかけ：共有テキストボード CLI 検討議事録から CLI 全体の実用性評価へ

当初のきっかけとして、Bot チームによる共有テキストボード（Shared Text Board）CLI 改良の検討議事録（`board_1796819202009.md`, 2026-12-09：`/board list | read | append | active` の最小縦切り、既定 `mode=append` / `setActive=false`、`created` 明示、`append` 応答・通知での本文非露出、timeout 時の自動再試行禁止、単一 daemon 運用前提の文書化等）が提示された。

しかし、そもそも `acp_cli_client`（`packages/agent_acp/lib/src/cli/`、ビルド成果物 `build/acp_cli_client.exe`）は `fm-agent-kernel` 全体の **テスト用インタフェース・バッチ検証ランナー・デモ CLI クライアント** である。この本来の役割に立ち返って現行の `acp_cli_client` 実装を `agent_os_daemon`（`AcpServer`）の現行機能と突き合わせた結果、共有テキストボード単体の有無にとどまらない構造的なギャップと実用上の課題が明らかになった。

### 1.2 利用者との議論で合意した拡張の方向性（`00_memo.md` 要約）

1. **2 つの CLI モードの導入と体系分離**:
   - `--bot-home` が明示指定されている、または起動ディレクトリ／`--cwd` が Bot Home リポジトリとして自動検出された場合は **Multi-Persona Bot モード（Mode B / Mode C）** として起動し、それ以外は **Single Agent モード（Mode A）** として起動する。
   - モードごとに起動バナー・REPL プロンプト表示・`/help`・利用可能なコマンドを明確に分け、テスト用にモードを強制する `--mode auto|single|bot` オプションも備える。
2. **Bot モードの対話ターゲットと `/use` 動的切替**:
   - `--persona` 未指定時は既定で **グループチャット**（`_fm_agent_os/group_chat_send`）を送信先とし、`--persona <id>` 指定時（または起動後の `/use <id>` 実行後）は **そのペルソナとの 1:1 対話**（`session/prompt`）を送信先とする。
   - `/use <personaId|@personaId|group>` でグループチャットと各ペルソナ 1:1 対話を動的に往復でき、ペルソナ別セッションの会話文脈を保持する。同時に既存の `--bot-home` バッチコマンド（`/context`, `/reload`, `/skills`, `/growth` 等）の後方互換を維持する。
3. **カンバン操作の対象範囲**:
   - カンバンタスクの作成・状態遷移・実行・レビュー・回答は Mode C だけでなく **Mode B（代表 Bot 単独運用）でも有効** であるため、Bot モード全般（Mode B / Mode C 両方）を対象とする。
4. **共有テキストボード議事録（`board_1796819202009.md`）の実用要素取り込みとスコープ選別**:
   - 議事録を逐語的に全件取り込むのではなく、テスト／デモ CLI として有用な要素（`/board` 操作、安全既定値 `mode=append` / `setActive=false`、`created` 明示、`append` 応答・エラー・通知での本文非露出、timeout 自動再試行なし、`--fail-on-error` 連携、単一 daemon 運用前提と監査限界の文書化）を取り込む。
   - 全コマンド横断の JSON Lines バッチ出力プロトコル策定（元議事録 P1）、複数 daemon 間ファイルロック／単一 daemon 化、Web UI との共有テキスト操作共通化、認証ベースの監査証明は今回スコープ外（見送り）とする。
5. **テスト CLI としての足回り改善・既存バグ修正**:
   - 未知 `/` スラッシュコマンドの fail-closed エラー化（LLM 誤送信防止）、任意の daemon RPC を直接検証できる汎用 `/rpc`、`/diff` リビジョン指定バグ修正、`/reflect` 仕様整合、`--resume-session` と `/answer` の不備修正、およびバッチ検証補助オプションを整備する。

---

## 2. 対象利用者（ステークホルダー）

1. **FM Agent OS 開発者・QA テスター（主対象）**:
   - Web ブラウザ（`acp_kanban_app`）を立ち上げずに、ターミナル対話や決定論的バッチスクリプトから Mode A（単体エージェント）および Mode B/C（グループチャット、1:1 ペルソナ対話、カンバン自律実行・自動レビュー、共有テキストボード、ワークスペース切替、任意の JSON-RPC メソッド）を素早く実行・観測・再現したい利用者。
   - タイポした `/` コマンドが誤って LLM に送信されてトークンや時間を浪費する事故を防ぎ、バッチ失敗時に確実に非ゼロ終了コードで検知したい利用者。
2. **Bot Home（マルチペルソナ／代表 Bot）ターミナル運用者**:
   - Bot リポジトリ内で `acp_cli_client` を起動した際、`acp_kanban_app` と同様に自動で Bot Home が認識され、グループ議論と特定ペルソナへの個別相談（`/use @chato` 等）、共有ボードへのメモ追記・閲覧、カンバンタスクの投入・進捗確認を CLI だけで完結させたい利用者。
3. **既存 CLI スクリプト・外部 ACP クライアント・Pure-Wire アーキテクチャ保守者**:
   - 既存の `acp_cli_client context inspect`（HTTP 通信ゼロ保証）、既存 `--batch-commands` / `--permission-policy` / `--fail-on-error`、7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）、デーモン `stdout` 100% NDJSON 純度、および単体 AOT 3 `.exe` 構成が一切壊れないことを前提とする利用者。

---

## 3. 現行コードとの照合で特定した事実・課題・根本原因（事実確認 A）

基準ソース版（`aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`）を精査し、以下の技術的事実と根本原因を確認した。

| # | 課題領域 | 現行コードで確認した事実と根本原因（ファイル・シンボル根拠） |
| :---: | :--- | :--- |
| **1** | **デーモン RPC / 非同期通知に対する CLI カバー不足とモード不在** | - `AcpServer._handleRequest`（`packages/agent_acp/lib/src/acp_server.dart`）はクライアントからの JSON-RPC Request **計 44 種**（ACP 標準 5 種＋`_fm_agent_os/*` 拡張 39 種）および `session/cancel` Notification を実装し、サーバーからクライアントへ `session/request_permission` Request と **計 9 種の Notification**（`session/update` + `_fm_agent_os/{permission_cancelled, growth_event, board_event, shared_board_event, chat_event, persona_event, workspace_event, team_event}`）を配信している。<br>- 一方、`CliSlashCommandHandler`（`packages/agent_acp/lib/src/cli/cli_slash_commands.dart`）は旧世代の 18 コマンドのみで、カンバン（`board_*` 9 RPC）、共有ボード（`shared_board_*` 5 RPC）、グループチャット・履歴（`chat_history`, `group_chat_send`, `group_chat_cancel`）、ペルソナ管理・一覧（`persona_*` 5 RPC）、ワークスペース操作（`workspace_*` 2 RPC）を **0 件** しか呼び出せない。<br>- `AcpCliRunner.run` の `peer.onNotification` は `session/update`, `permission_cancelled`, `growth_event` の 3 種しか処理しておらず、`board_event`, `shared_board_event`, `chat_event`, `persona_event`, `workspace_event`, `team_event` が無言で破棄される。また `CliSessionRenderer.handleSessionUpdate`（`cli_session_renderer.dart`）は `update['_meta']['fm_agent_os/actor']`（`AcpEventMapper` が付与する `personaId` / `contextId`）を描画しないため、グループチャット中に複数ペルソナが動いても誰の出力か判別できない。 |
| **2** | **Bot Home 自動検出の欠落と `agent_wire` 共通化境界** | - `KanbanCliRunner.isBotHomeDirectory` / `resolveWorkspacePaths`（`packages/agent_workbench/lib/src/kanban_cli_runner.dart`）では、`--bot-home` 未指定時にカレントディレクトリまたは `--cwd` が `.jj` リポジトリかつルートに `SOUL.md` または `profile.yaml` を持つ場合に Bot Home として自動検出する（一般開発リポジトリに存在する `AGENTS.md` 単独は意図的に除外）。<br>- `AcpCliRunner.run` および `_runContextInspectSubcommand`（`acp_cli_runner.dart`）にはこの検出ロジックが無く、`--bot-home` を省略して Bot リポジトリ内で起動すると `botHome == null`（Mode A）として起動し、ペルソナの `preferredModel` 等が一切効かない。<br>- **パッケージ境界事実**: `stage3_architecture_and_purity_test.dart` の `E3-1` / `E3-4` により `agent_acp` と `agent_workbench` は相互 import 禁止だが、両者が依存する `packages/agent_wire` は `dart:io` と `package:path` の使用が許可されている（既存の `shared_daemon_launcher.dart` が同構成）。よって Bot Home 判定・パス解決を `agent_wire` に共通化できる。 |
| **3** | **Bot モード対話ルーティングと後方互換の境界** | - `AcpCliRunner` は起動時に `session/new` を 1 回呼んで単一の `state.sessionId` を保持するだけで、グループチャット送信（`_fm_agent_os/group_chat_send`）や `/use` によるペルソナ別 1:1 セッション（`SessionKey(personaId, 'chat:direct:<personaId>')`）の切替・保持機構を持たない。またグループチャット実行中の `Ctrl+C` / `/cancel` で `_fm_agent_os/group_chat_cancel` を呼ぶ処理もない。<br>- **既存テスト互換事実**: `cli_context_inspect_and_bot_commands_test.dart` は `--bot-home <dir>`（`--persona` 未指定）で `/context`, `/reload`, `/skills`, `/growth` をバッチ実行し成功することを検証している。したがって Bot モードで `--persona` 未指定（対話送信先＝`group`）のときも、代表ペルソナ（`default`）の基準セッション（または Bot Home スコープ）を保持して既存スラッシュコマンドがそのまま動作する構造が必要である。 |
| **4** | **共有テキストボードのサーバー既定値・本文露出・直列化・監査境界** | - `SharedBoardRpcHandlers.onSharedBoardSave`（`shared_board_rpc_handlers.dart`）のサーバー既定値は `mode: 'overwrite'`, `setActive: true` であり、応答 `board` および `_fm_agent_os/shared_board_event` の `board`（`shared_board_coordinator.dart` `SharedBoardEvent.toJson`）には Web UI のインプレース更新用に全文 `contentMarkdown` が含まれる。そのため CLI 側で明示的に `mode: 'append'`, `setActive: false` を渡し、かつ CLI の `append` 応答・エラー・イベント通知描画側で `contentMarkdown` を出力しない責務分離が必要である。<br>- `SharedBoardCoordinator._mutateBoard` は `existing == null` のとき `created: true` で新規作成し、`boardId` 省略時はアクティブボード → 無ければ `default_notes` を解決する。`append` 時は既存本文が空でなく末尾が `\n` でない場合のみ `\n` を自動挿入する。<br>- 直列化は単一 daemon プロセス内の `AsyncMutex _boardMutex` のみであり、OS ファイルロックは存在しない（別 daemon 間の同時書き込みは last-write-wins 構造、再現テストは未実施）。また `actorType/actorId` は `'human'/'human'` 固定であり実行者監査証明にはならない。 |
| **5** | **既存 CLI の不具合・テスト運用上の落とし穴（6 件）** | 1. **未知 `/` コマンドの LLM 誤送信**: `CliSlashCommandHandler.tryHandle` が `null` を返すと `AcpCliRunner._dispatchLine` がそのまま `session/prompt` を呼ぶため、コマンドのタイポやモード外コマンドが通常プロンプトとして LLM に誤送信される。<br>2. **汎用 `/rpc` 不在**: 任意の JSON-RPC メソッドを生 JSON 引数で直接呼び出して応答を検査する手段がない。<br>3. **`/diff` の常時 `taskId` 送信バグ**: `_handleDiffCommand`（`cli_slash_commands.dart`）が非空引数を常に `'taskId': arg` として `_fm_agent_os/jj_diff` に送るため、`VcsStackRpcHandlers.onJjDiff`（`vcs_stack_rpc_handlers.dart`）で `stackMgr.getTask(arg)` が `null` となり、`/diff @-` 等のリビジョン指定が常に `ENOENT: TASK_NOT_FOUND` で失敗する。<br>4. **`/reflect` の文書・実装乖離**: `docs/ref_cli.md` は `/reflect [wait]` と記載しているが、`_handleReflectCommand` は既定同期（`wait = arg != '--no-wait'`）で不正引数検査がなく、`onReflect` が対応済みの `personaId` 指定も使えない。<br>5. **`--resume-session` と `/answer` の不備**: `AcpCliRunner.run` で `resumeSessionId != null` のとき `state.sessionId` を入れるだけでモデル・推論強度・`jj` 状態を同期せず、また `_handleAnswerCommand` は `stdinRouter?.setMidTurnCommandHandler` と `clearPendingPermissionWait` を設定しないため `/answer` 再開ターン中に `/cancel` や `/pause` 等の mid-turn 制御が効かない。<br>6. **バッチ補助不足**: `--batch-commands` はファイル名衝突時の挙動が曖昧で `#` コメント行対応や明示 `--batch-file`、バナー抑止 `--quiet`、失敗時即時中断 `--fail-fast`、`--kanban-max-steps` 転送が無い。 |

---

## 4. 不確実性の仕分け（区分 A / 区分 B）とおまかせ採用方針

### 4.1 利用者判断が必要な未決事項（区分 B）の有無

- **未解決の区分 B**: **`0` 件**。
- **判定理由**:
  - [00_memo.md](./00_memo.md) にて、2 モード分離と起動判定、Bot モードの対話ターゲット（既定 `group`／`--persona` 時 1:1／`/use` 切替）、カンバンの Mode B/C 両対応、共有ボード議事録からの採用範囲と見送り範囲、および細部設計判断の「おまかせ」合意がすべて矛盾なく確定している。
  - 明示要求の縮小や合意にない性能・品質数値目標の新設は一切行わない。

### 4.2 おまかせ合意に基づき採用した細部仕様解釈（`OMK-01` 〜 `OMK-05`）

1. **`OMK-01`（`--mode` オーバーライドと矛盾指定の fail-closed 規則）**:
   - `--mode auto|single|bot`（既定 `auto`）を導入する。`--mode bot` 指定時に有効な Bot Home（`--bot-home` または自動検出された `.jj` リポジトリ）が存在しない場合、および `--mode single` 指定時に `--bot-home` または `--persona` が同時指定された場合は、曖昧なフォールバックを行わず終了コード `64` で明示エラーとする。一方、Bot Home ディレクトリ内で `--bot-home` / `--persona` を付けずに `--mode single` を指定した場合は、自動検出を抑止して強制的に Single Agent モード（Mode A）で起動できる。
2. **`OMK-02`（モード別コマンド分離における `/kanban` と `/stack` の扱い）**:
   - `/kanban`（および `/board`, `/use`, `/personas`）は Bot モード（Mode B / Mode C 両方）のコマンドとし、Single モードで実行された場合はモード外である旨を案内してエラー（`failed: true`）とする。Single モードのタスク積層操作は既存の `/stack` を維持し、任意の低レベル RPC 検証は両モード共通の `/rpc` で行えるようにする。また `/workspace switch` により実行中に Bot Home の有無（Mode A ⇔ Mode B/C）が変化した場合は CLI のアクティブモードも追従して切り替える。
3. **`OMK-03`（Bot モード `group` 既定時の基準セッション保持と既存バッチ互換）**:
   - Bot モードで `--persona` 未指定（対話ターゲット＝`group`）で起動した場合でも、Bot Home の代表ペルソナ（`default`）に対する基準セッションをオープンして保持する。これにより、通常テキスト入力は `_fm_agent_os/group_chat_send` へ送信しつつ、既存の `--bot-home` バッチコマンド（`/context`, `/reload`, `/skills`, `/growth`, `/status` 等）もエラーなく後方互換で動作させる。
4. **`OMK-04`（`/board` サブコマンド核と安全既定値）**:
   - `/board list | read [boardId] | append [boardId] --file <path> [--title <title>] [--set-active] | active [boardId]` を必須核とし、追記ファイル読込は `StdinLineRouter` と競合しない `--file <path>`（UTF-8）を採用する。CLI からの追記時は常に既定 `mode=append`, `setActive=false` を明示送信する。
5. **`OMK-05`（`/diff` のリビジョン vs タスク ID ハイブリッド解決）**:
   - `/diff [--rev <rev> | --task <taskId> | <revOrTaskId>]` とし、明示フラグがない単一引数 `<arg>` の場合は、セッションの既知タスク／カードに存在すれば `taskId`、存在しなければ `rev` として `_fm_agent_os/jj_diff` を呼び出す（既存の `/diff <taskId>` と `docs/ref_cli.md` の `/diff <rev>` の双方を両立させる）。

### 4.3 設計工程（`PT-02` `fm-dev-architect`）へ引き継ぐ技術境界条件（区分 A）

1. **`A-01`（`agent_wire` での Bot Home 自動検出共通化と `E3-1` / `E3-4` 遵守）**: `KanbanCliRunner.isBotHomeDirectory` / `resolveWorkspacePaths` と同一の判定ロジック（`.jj` + ルート `SOUL.md` または `profile.yaml`、`AGENTS.md` 単独除外）を `packages/agent_wire` にエンジン非依存（`dart:io` + `package:path` のみ、`stdout` / `Process` / `HttpClient` 不使用）で配置し、`acp_cli_client`（通常起動および `context inspect`）と `acp_kanban_app` の双方から共用すること。
2. **`A-02`（ペルソナ別 1:1 セッションキャッシュと `chat:direct:<personaId>` 整合）**: Bot モードで `/use <personaId>`（または起動時 `--persona <id>`、ただし明示 `--context-id` 指定時はそれを尊重）を使う際、`session/new` の `_meta` に `fm_agent_os/agentHomeDir`, `fm_agent_os/personaId`, `fm_agent_os/contextId`（未指定時は `'chat:direct:<canonicalPersonaId>'`）を渡してデーモン側の `ChatTimelineStore` / `KanbanAcpBridge` と同一のセッションキー規則に揃え、CLI 内の `Map<String, ...>` でペルソナごとのセッション状態（`sessionId`, `configOptions`, `jj` メタ情報）を保持・復元すること。
3. **`A-03`（共有ボード D-3 本文非露出の CLI 側責務分離）**: `_fm_agent_os/shared_board_save` 応答および `_fm_agent_os/shared_board_event` 通知のサーバー側 JSON スキーマ（`board.contentMarkdown` を含む）は Web ワークベンチ互換のため変更せず、CLI のコマンド応答フォーマッタ・エラー表示・通知レンダラ側で `contentMarkdown` を出力しないこと。
4. **`A-04`（`JsonRpcPeer.sendRequest` timeout と再試行禁止）**: `agent_wire` の `JsonRpcPeer.sendRequest` は既に `Duration? timeout` パラメータをサポートしており `TimeoutException` を送出する。`/board append` や `/rpc` 等で送信後 `TimeoutException` が発生した場合は「結果不明（サーバー側で適用済みの可能性あり）」として自動再試行を一切行わず、`failed: true` として扱うこと。
5. **`A-05`（CLI モジュール分割契約 `E3-5` と公開 API 境界）**: `stage3_architecture_and_purity_test.dart` の `E3-5` は `packages/agent_acp/lib/src/cli/` 配下に `acp_cli_runner.dart`, `cli_slash_commands.dart`, `cli_session_renderer.dart`, `cli_permission_and_stdin.dart` の存在とバックドア語（`fault_inject` 等）`0` 件を検査している。新規 CLI 補助ファイルを追加する場合も `lib/src/cli/` 配下に閉じ、`lib/agent_acp.dart` への不要な export 追加やバックドア語混入を行わないこと。
