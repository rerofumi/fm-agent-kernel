# `agent_os_daemon` 詳細リファレンス

`agent_os_daemon`（ビルド成果物: `build/agent_os_daemon.exe`）は、エージェント基盤システム『束石 (Tsuka-Ishi)』／FM Agent OS の本体となる **ACP v1（JSON-RPC 2.0 over `stdio`）サーバー** です。
`acp_cli_client` や `acp_kanban_app` のバックエンドとして自動起動されるほか、Zed 等の外部 ACP v1 クライアントから直接起動して利用することもできます。

---

## 1. 起動例

```powershell
# 単体起動（stdin/stdout で JSON-RPC 2.0 NDJSON を送受信、診断ログは stderr へ出力）
build\agent_os_daemon.exe --model local-ollama/gemma4:12b

# 協調ボード＋観測＋MCP Hub＋Decisions 評価＋ツール自己修復＋自動承認＋検証あり・自律成長（growth）および合議（conference）非マウント（8 サービス・裏側 LLM 内省ゼロ）
build\agent_os_daemon.exe --profile coding

# Ring 1 サービス全非マウント（コア 43 syscall・コア常設 RPC のみ公開）
build\agent_os_daemon.exe --profile core

# Ring 1 カンバンサービスのみ非マウント（--disable-service kanban 互換エイリアス）
build\agent_os_daemon.exe --no-kanban

# 個別サービスの増減（後勝ち・複数指定可）
build\agent_os_daemon.exe --profile core --enable-service shared_board
build\agent_os_daemon.exe --profile core --enable-service conference
build\agent_os_daemon.exe --profile core --enable-service mcp_hub
build\agent_os_daemon.exe --profile core --enable-service decision
build\agent_os_daemon.exe --profile full --disable-service growth
build\agent_os_daemon.exe --profile full --disable-service conference
build\agent_os_daemon.exe --profile full --disable-service mcp_hub
build\agent_os_daemon.exe --profile full --disable-service decision

# Observer テレメトリサービスのみ無効化（_fm_agent_os/observer/* は -32601）
build\agent_os_daemon.exe --disable-service observer

# Bot ホーム（モード B/C）と推論強度・外部スキル・MCP サーバー（stdio / Streamable HTTP）を指定して起動
build\agent_os_daemon.exe `
  --bot-home C:\path\to\bot_home `
  --default-model local-ollama/gemma4:12b `
  --reasoning-effort medium `
  --skills-dir C:\path\to\skills `
  --mcp-server "mytools=npx -y @example/mcp-server" `
  --mcp-server '{"type":"http","name":"docs","url":"https://mcp.example.com/mcp"}'
```

- `stdout` は JSON-RPC 2.0 NDJSON フレーム専用として厳密に保護されており、すべての警告・エラー・`print()` 出力は `stderr` へリダイレクトされます。
- 引数不正・モデルポリシー違反・`--system-file` 不在などの起動エラー時は **Fail-Closed** で終了コード `64` を返します。

---

## 2. CLI オプション一覧

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--model <provider>/<model>` | `-m` | なし | CLI 明示モデル指定（プロファイル `preferredModel` / `fallbackModel` 未設定時に適用） |
| `--default-model <provider>/<model>` | | なし | ペルソナ・`--model` 指定がない場合のフォールバック既定モデル |
| `--reasoning-effort <level>` | | なし | 起動時の推論強度（`default` \| `off` \| `minimal` \| `low` \| `medium` \| `high` \| `xhigh` \| `max`） |
| `--bot-home <path>` | | なし | マルチペルソナ用 Bot ホーム（`.jj` リポジトリ）の既定パス |
| `--fallback-cwd <path>` | | なし | `session/new` に非 `.jj` の `cwd`（Alma 等の外部 ACP クライアント登録時のアプリカレントディレクトリ等）が渡された場合のみ使用する退避用 `.jj` リポジトリ。`.agent_os/{.env,models.json}` の下位フォールバック参照先としても利用される（有効な `.jj` リポジトリの `cwd` が渡された場合は通常動作し、`.jj` 破損時は Fail-Closed）。起動時に `.jj` 検証を行い不正時は `exitCode = 64` |
| `--ollama-url <url>` | | 環境変数 / `http://localhost:11434` | Local Ollama のベース URL 上書き |
| `--openrouter-url <url>` | | 公式 URL | OpenRouter ベース URL 上書き |
| `--ollama-cloud-url <url>` | | 公式 URL | Ollama Cloud ベース URL 上書き |
| `--openai-url <url>` | | 公式 URL | OpenAI ベース URL 上書き |
| `--gemini-url <url>` | | 公式 URL | Gemini ベース URL 上書き |
| `--nous-url <url>` | | 公式 URL | Nous Portal ベース URL 上書き |
| `--opencode-go-url <url>` | | 公式 URL | OpenCode Go ベース URL 上書き |
| `--openai-compat-url <url>` | | 環境変数 | OpenAI 互換ローカル LLM のベース URL 上書き |
| `--provider-url <id>=<url>` | | なし | プロバイダ ID 単位のベース URL 上書き（組み込み・動的 `openai-compat` 両対応、複数指定可・後勝ち、個別 `--*-url` より優先。不正形式は `exitCode = 64`） |
| `--system-file <path>` | | なし | Segment 0 システムプロンプト末尾へ追記する UTF-8 ファイル |
| `--max-steps <n>` | | `64` | チャットセッション 1 ターンあたりの最大 ReAct ステップ数（`1..1000`） |
| `--kanban-max-steps <n>` | | `max(200, maxSteps)` | カンバンタスク／レビュー 1 ターンあたりの最大 ReAct ステップ数（`1..1000`。Kanban マウント時のみ有効） |
| `--profile <full\|coding\|core>` | | `full` | 組み込み Ring 1 サービス起動プロファイル（`full`: 全 10 種, `coding`: `auto_approval` + `decision` + `kanban` + `mcp_hub` + `observer` + `shared_board` + `tool_assist` + `verification` 8 種［`growth` / `conference` なし］, `core`: 0 件）。未知値は `exitCode = 64` |
| `--enable-service <id>` | | なし | 組み込み Ring 1 サービス ID（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification`）を有効化（複数指定可、左から右の後勝ち増減）。未知値は `exitCode = 64` |
| `--disable-service <id>` | | なし | 組み込み Ring 1 サービス ID（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification`）を無効化（複数指定可、左から右の後勝ち増減）。未知値は `exitCode = 64` |
| `--permission-policy <policy>` | | `models.json` 既定 / `interactive` | デーモン初期承認モード（`interactive` \| `decision` \| `allow_once`）。未知値は `exitCode = 64` |
| `--no-kanban` | | 無効 | `--disable-service kanban` の後方互換エイリアス。未マウント時の `_fm_agent_os/board_*` / `stack_*` は `-32601 Method not found`、`taskId` 指定 `session/prompt` は `-32602 (EINVAL: TASK_SERVICE_NOT_MOUNTED)` を返す |
| `--max-syscalls <n>` | | `max(256, effectiveMaxSteps * 8)` | 1 ターンあたりの最大総システムコール数（正の整数、ループ上限に応じて自動連動） |
| `--skills-dir <path>` | | なし | 外部 `<skill>/SKILL.md` ディレクトリ（複数指定可、先指定優先） |
| `--max-context-tokens <n>` | | 自動解決 | セッション共通の実効コンテキスト窓上限（正の整数） |
| `--mcp-server <spec>` | | なし | `stdio` / `Streamable HTTP` MCP サーバー登録（複数指定可。`stdio`/`http` JSON オブジェクトまたは `"name=command [args...]"` 形式。`"sse"` は拒否） |
| `--help` | `-h` | | 使い方を `stderr` に表示して終了 |

---

## 3. 対応 ACP v1 RPC メソッド一覧

### 標準 ACP v1 メソッド

| メソッド | 種別 | 説明 |
| :--- | :--- | :--- |
| `initialize` | Request | プロトコルバージョン（`1`）・サーバー機能ネゴシエーション（`agentCapabilities.promptCapabilities`: `{"embeddedContext": true, "image": true}`。Ring 1 `mcp_hub` マウント時のみ `agentCapabilities.mcpCapabilities`: `{"http": true, "sse": false}` を宣伝、非マウント時は未宣言） |
| `session/new` | Request | 新規セッション作成（初回呼出時にモデルカタログ解決を実施。`mcpServers` は `type: "stdio"`［省略可］および `type: "http"`［`url`, 任意 `headers`/`allowPrivateNetwork`/`idleTimeoutSeconds`］を Lazy 登録し、`session/new` 時点では起動・接続しない。未対応 `"sse"` は `-32602 EINVAL: UNSUPPORTED_MCP_TRANSPORT` で Fail-Closed 拒否） |
| `session/set_config_option` | Request | モデル切替（`value: "default"` でセッション明示選択を解除し自動解決へ復帰）および `category: "thought_level"` による推論強度切替 |
| `session/set_mode` | Request | セッションモード切替 |
| `session/prompt` | Request | ユーザープロンプト実行（`type: "text"` / `"resource"` に加えインライン生 base64 の `type: "image"` ContentBlock に対応：PNG/JPEG/WebP、1 枚最大 `5 MiB`、1 ターン最大 `4 枚`・合計 `12 MiB`、`1..4096px`・`16 MP`・`20:1`、純 Dart 無劣化 EXIF 除去、画像のみターン可、`uri` 指定および `data:` プレフィックスは `EINVAL` 拒否。メンションルーティング確定後・副作用前に検証＆`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>` へ保存しコンテキストクオータ `100 MiB / 50 枚` 超過時は `EDQUOT: MEDIA_QUOTA_EXCEEDED` を返却。`_meta["fm_agent_os/reasoningEffortOverride"]` によるターン限定推論強度上書き対応） |
| `session/cancel` | Notification | 実行中ターンの協調キャンセル |

### FM Agent OS 拡張 RPC メソッド（`_fm_agent_os/*`）

下記のうち **`カンバンボード`** の `board_*` 15 種・**`VCS・Stacked Changes`** の `stack_*` 5 種は Ring 1 `KanbanSystemService` マウント時のみ有効で、非マウント時は `-32601 Method not found` を返します。**`shared_board_*`** の 5 種は Ring 1 `SharedBoardSystemService` マウント時のみ、**`observer/*`** の 2 種は Ring 1 `ObserverSystemService` マウント時のみ、**自律成長の 5 種**（`reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`）は Ring 1 `GrowthSystemService` マウント時のみ、**マルチペルソナ合議の 2 種**（`group_chat_send`, `group_chat_cancel`）は Ring 1 `ConferenceSystemService` マウント時のみ、**外部 MCP ブローカの 4 種**（`mcp_hub/{status,servers,reload,disconnect}`）は Ring 1 `McpHubSystemService` マウント時のみ、**Decisions 評価の 1 種**（`decision/status`）は Ring 1 `DecisionSystemService` マウント時のみ、**Decision 自動承認の 2 種**（`auto_approval/{status,set_mode}`）は Ring 1 `AutoApprovalSystemService` マウント時のみ、**決定論的検証の 1 種**（`verification/status`）は Ring 1 `VerificationSystemService` マウント時のみ有効で、いずれも非マウント時は `-32601 Method not found` を返します（`growth` 非マウント時は裏側 LLM 推論・`ws-retro-*` 作成・テレメトリ書込も 0 回。一方 `_fm_agent_os/skills_list`・`chat_history`・`chat_new_session` はコア常設）。フル構成の `AcpServer` リクエスト登録総数は **68 RPC ルート** です（コア 26 ＋ Ring 1 42［`kanban` 20 + `shared_board` 5 + `observer` 2 + `growth` 5 + `conference` 2 + `mcp_hub` 4 + `decision` 1 + `auto_approval` 2 + `verification` 1］、加えて通知 `session/cancel`）。`_meta["fm_agent_os/taskId"]` を指定した `session/prompt`、および `params["taskId"]` を指定した `jj_diff` / `tx_squash` / `signal` は `kanban` 未マウント時に `-32602 (EINVAL: TASK_SERVICE_NOT_MOUNTED)` を、コア常設の `chat_history` / `chat_new_session` に対する `mode: "group"` は `conference` 未マウント時に `-32602 (EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED)` を返して Fail-Closed 応答します（`mode: "single"` は `conference` 非マウント時も 100% 正常動作）。

| ドメイン | メソッド | 説明 |
| :--- | :--- | :--- |
| **セッション・プロセス制御** | `_fm_agent_os/session_resume` | 構造化停止・サスペンド済みセッションへの回答投入・再開 |
| | `_fm_agent_os/status` | セッション ID・モデル・推論強度・`jjChange`/`jjOp`・トークン統計・`mountedServices`（既存互換キー維持）・`backgroundJobs`（デーモン全体時: `pending`/`running`/`conflictPending`）・`serviceStatus`（ディープマージ済み。マウント中サービスの `observer` / `growth` / `mcp_hub` / `decision` / `auto_approval` / `verification` を含む）取得 |
| | `_fm_agent_os/runtime_settings_get` / `runtime_settings_set` | チャット／カンバン分離ループ上限（`chatMaxStepsPerTurn` / `kanbanMaxStepsPerTurn`、`1..1000`）の取得・無再起動更新 |
| | `_fm_agent_os/signal` | ワーカーへの `SIGSTOP` / `SIGCONT`（制約注入可） / `SIGKILL` 送信 |
| | `_fm_agent_os/processes` | 稼働プロセスツリーと Heartbeat 進捗（`step`/`idle`）取得 |
| **VCS・Stacked Changes** | `_fm_agent_os/tx_rollback` | 開始前または指定 `opId` へのトランザクション巻き戻し（完了時に `kernel.session.rollback_completed` 配信） |
| | `_fm_agent_os/tx_squash` | トランザクションの `squash` 確定 |
| | `_fm_agent_os/jj_diff` | 指定リビジョンまたはタスクの `jj diff` 取得 |
| | `_fm_agent_os/stack_list` / `stack_create` / `stack_update` / `stack_edit` / `stack_sync` | **Ring 1 `agent_kanban` マウント時のみ**。Stacked Changes タスクの一覧・作成・更新・編集・自動リベース同期（未マウント時 `-32601`） |
| **コンテキスト・ペルソナ（コア常設）** | `_fm_agent_os/context_inspect` | 6 スロット・スキル・モデル・推論強度・`mountedServices`（`id`, `version`, Tier 別件数, `grantedScopes`, `grantedRights`, `directTools`, `discoverableCommands`）の診断情報取得 |
| | `_fm_agent_os/context_reload` | ペルソナ定義・5 階層スキルの再読込とコンテキスト世代更新 |
| | `_fm_agent_os/skills_list` | 利用可能スキル一覧・成熟度・権限状態取得（**コア常設**: `growth` 非マウント時も成功） |
| | `_fm_agent_os/persona_list` / `persona_inspect` | ペルソナ一覧（アクティブ `cwd` 連動の実効モデル・選出理由階層含む）および個別ペルソナ詳細の取得 |
| | `_fm_agent_os/persona_create` / `persona_update` / `persona_delete` | プロファイルの作成・更新（自動 `context_reload` 込み）・削除 |
| **自律成長（Ring 1 `agent_growth` マウント時のみ、計 5 種）** | `_fm_agent_os/reflect` | バックグラウンド事後内省の手動起動（同期待機オプション対応、非マウント時 `-32601`） |
| | `_fm_agent_os/growth_timeline` | 成長履歴（`[growth:*]` / `[genesis:*]`）と内省ジョブ状態取得（非マウント時 `-32601`） |
| | `_fm_agent_os/growth_status` | 内省パイプラインのリアルタイム進行状態（未蒸留バッファ・タイマー・稼働ジョブ・`noopReason`）取得（非マウント時 `-32601`） |
| | `_fm_agent_os/growth_revert` | `jj revert --onto` 2 段階ステージングによる `[growth:*]` 安全打ち消し（非マウント時 `-32601`） |
| | `_fm_agent_os/skill_promote_shared` | `verified` 個人スキルの `shared/skills/` 共有昇格（非マウント時 `-32601`） |
| **カンバンボード（Ring 1 `agent_kanban` マウント時のみ、計 15 種）** | `_fm_agent_os/board_list` | カンバンカード一覧・6 カラム分類・順列状態・`unmetDependencyCardIds`・`integratingCardCount` 取得 |
| | `_fm_agent_os/board_create` | 新規カンバンカード作成（予算・推論強度・担当ペルソナ・`dependsOnCardIds` 指定可） |
| | `_fm_agent_os/board_update` | 登録済みカンバンカードの常時編集（職務分掌履歴・不変フィールド保護・`dependsOnCardIds` 更新＋循環検証付き） |
| | `_fm_agent_os/board_reorder` | カード順列（`sortOrder`）の更新・永続化 |
| | `_fm_agent_os/board_decompose_preview` / `board_batch_create` | 要件分析によるサブタスク分解プレビュー生成および確定後の一括起票（`dependsOnCardIds` / `dependsOnTempIds` トポロジカル解決対応） |
| | `_fm_agent_os/board_transition` | 職務分掌ガードおよび依存充足ゲート（`UNMET_CARD_DEPENDENCIES`）付きカード状態遷移 |
| | `_fm_agent_os/board_dispatch` | `ready` 状態カードの明示ディスパッチ（担当ペルソナへの即時実行投入） |
| | `_fm_agent_os/board_answer_input` | `needs_input` 停止中カードへの回答投入・予算更新・テキスト省略可能なワンアクション継続再開（`continueRun`） |
| | `_fm_agent_os/board_run_review` | `Review` カードに対する手動自動レビュー実行／再実行 |
| | `_fm_agent_os/board_retry_integrate` | 統合エスカレーション（`conflict` / `needs_input` / `blocked`）解消後または未統合 `done` カードの本流再統合 |
| | `_fm_agent_os/board_archive` | 統合済み葉カードの `ws-card-*` 手動アーカイブ（親祖先連鎖回収付き） |
| | `_fm_agent_os/board_delete` / `board_batch_delete` | 葉カードの明示削除および複数葉カードの一括削除（子孫・未完了依存参照ガード、親祖先連鎖アーカイブ付き） |
| | `_fm_agent_os/board_plan_squash` | 完了済みプラン所属コミット群の `ApprovalGate`（`session/request_permission`）承認付き本流 1 コミット圧縮 |
| **ワークスペース・共有テキスト・チャット（コア常設）** | `_fm_agent_os/workspace_browse` / `workspace_switch` | ホストディレクトリ参照および無再起動での `cwd` / `botHome` 動的切替・再バインド（Bot Home デタッチ保護は全マウント済み Ring 1 サービスの `hasActiveBotHomeJobs` で一本化） |
| | `_fm_agent_os/shared_board_list` / `shared_board_get` / `shared_board_save` / `shared_board_set_active` / `shared_board_delete` | **Ring 1 `agent_shared_board` マウント時のみ（計 5 種）**。Bot ホーム共有テキストボード（Markdown）の一覧・取得・保存・アクティブ切替・削除（非マウント時 `-32601`） |
| | `_fm_agent_os/chat_history` / `chat_new_session` | シングル／グループチャットの永続履歴取得およびセッション／履歴リセット（コア常設・`GroupChatRpcDelegate` 委譲境界）。`mode: "group"` は `conference` 非マウント時に `-32602 (EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED)` で Fail-Closed、`mode: "single"` は非マウント時も正常動作（画像付き発言は `metadata.images` にメタ参照のみ記録・base64 非出力、画像のみ発言の `text` は `"[Attached N image(s)]"`） |
| **マルチペルソナ合議（Ring 1 `agent_conference` マウント時のみ、計 2 種）** | `_fm_agent_os/group_chat_send` / `group_chat_cancel` | 3 議論プロトコル対応（任意 `protocol`: `"brainstorm"`［既定・旧 `U-01` 100% 互換 `@mention` 連鎖＋ラウンドロビン `[PASS]` 収束］ / `"delphi"`［Stage 1 他者回答完全非混入の独立評価 → Stage 2 代表統合］ / `"debate"`［1/2/3+ 名ロール割当の立論→反論→裁定］、未知 `protocol` は副作用ゼロ `-32602 EINVAL: INVALID_CONFERENCE_PROTOCOL`）グループチャット送信・中断。応答と `_fm_agent_os/chat_event` に `protocol` を併記。`images` 配列（インライン生 base64、テキスト併記／画像のみ可）を受理し `<agentHomeDir>/.agent_os/media/<encoded('chat:group')>/` へ無汚染保存して複数ペルソナ間でゼロコピー共有（Vision 非対応ペルソナ混在時は非消費スキップし、有効応答者 0 人時は `VISION_NOT_SUPPORTED` で安全停止）。非マウント時は `-32601 Method not found` |
| **観測・診断（Ring 1 `agent_observer` マウント時のみ、計 2 種）** | `_fm_agent_os/observer/summary` | 読み取り専用の集計スナップショット取得（任意フィルタ: `sessionId`, `personaId`, `serviceId`）。トークン・KV キャッシュ・ページング・`INVALID_ARGS` 率・反復呼び出し兆候・`kanban.*`/`shared_board.*` 件数を返却（非マウント時 `-32601`） |
| | `_fm_agent_os/observer/reset` | 診断用カウンタ・ウィンドウ・反復警告の明示リセット（`{ "ok": true }`。非マウント時 `-32601`） |
| **外部 MCP ブローカ（Ring 1 `agent_mcp_hub` マウント時のみ、計 4 種）** | `_fm_agent_os/mcp_hub/status` | 登録サーバー数・接続数・アイドル数・失敗数・キャッシュ済みツール総数・サーバー別状態の一覧取得（秘密値マスク済み。非マウント時 `-32601`） |
| | `_fm_agent_os/mcp_hub/servers` | 統合済み MCP サーバー一覧（`source`, `transportType`, `status`, `cachedToolCount`, `idleTimeoutSeconds`, `approvalPolicy`, `env`/`headers` 秘密マスク済み `spec`）取得（非マウント時 `-32601`） |
| | `_fm_agent_os/mcp_hub/reload` | 宣言的設定ファイル（`.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json`）の再読込・変更／削除サーバーの切断（Lazy 維持のため新規起動 0 件、不正設定は `-32602 EINVAL: INVALID_MCP_HUB_CONFIG`。非マウント時 `-32601`） |
| | `_fm_agent_os/mcp_hub/disconnect` | 指定サーバー（`server`）または全接続中サーバー（`all: true` / 省略時）のクリーン切断（`stdio` 0 残留 / `http` `HTTP DELETE`。未知サーバーは `-32602 ENOENT: MCP_SERVER_NOT_FOUND`。非マウント時 `-32601`） |
| **Decisions 評価（Ring 1 `agent_decision` マウント時のみ、計 1 種）** | `_fm_agent_os/decision/status` | 読み取り専用・HTTP 通信 0 回・秘密情報ゼロの Decision 状態診断（`configured`, `enabled`, `available`, `unavailableReason`, `model`, `provider`, `wireFormat`, `effectiveWireFormat`, `baseUrlOrigin`, `apiKeyEnv`, `hasApiKey`, `maxQuestionsPerCall`, `queueBucketId`, `stats`）。非マウント時は `-32601 Method not found` |
| **Decision 自動承認（Ring 1 `agent_auto_approval` マウント時のみ、計 2 種）** | `_fm_agent_os/auto_approval/status` | 現在の承認モード（`interactive` / `decision` / `allow_once`）・Decision 利用可否（`decisionAvailable`, `unavailableReason`, `decisionModel`）・閾値・タイムアウト・固定除外 syscall 一覧の取得（非マウント時 `-32601`） |
| | `_fm_agent_os/auto_approval/set_mode` | デーモン側承認モードの動的切替（`interactive` \| `decision` \| `allow_once`）。未知値は `-32602`、`decision` 未設定・利用不可時の `decision` 指定は `-32000 (DECISION_MODEL_UNAVAILABLE)` で Fail-Closed 拒否（非マウント時 `-32601`） |
| **決定論的検証（Ring 1 `agent_verification` マウント時のみ、計 1 種）** | `_fm_agent_os/verification/status` | `.agent_os/services/verification/suites.json` の設定状態・利用可能スイート一覧・実行中ジョブ数・最新／直近検証レポートの取得（非マウント時 `-32601`） |

---

## 4. サーバーからの通知・承認リクエスト

- **`session/update`**: テキスト出力・ツール実行・使用量（`usage_update`、`cacheMissWarning` 含む）をストリーム配信。`_meta["fm_agent_os/actor"]` にアクター情報（`personaId`, `contextId`, `runPhase`）、ツール通知の `_meta["fm_agent_os/tool"]` にツール情報（`syscallName`, `isSubprocess`）を付与。
- **`session/request_permission`**（Server → Client Request）: `sys_tx_squash`・Ring 1 `mcp_hub` `call_tool`（承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離）・未許可 `sys_exec`・オプトイン子プロセス承認時にクライアントへ承認を要求（`_meta` に `pid`, `processName`, `profile`, `requestId` を付与）。
- **`_fm_agent_os/permission_cancelled`**: 待機中承認がキャンセル・タイムアウトされた際の保留表示クリア通知。
- **`_fm_agent_os/board_event`**（Ring 1 `agent_kanban` マウント時のみ）: カンバン状態変化（`card_integration_started`, `card_integrated`, `card_integration_failed`, `card_workspace_archived`, `plan_squashed` 含む）。
- **`_fm_agent_os/shared_board_event`**（Ring 1 `agent_shared_board` マウント時のみ）: 共有ボード更新通知（persistence-before-notification 保証）。
- **`_fm_agent_os/growth_event`**（Ring 1 `agent_growth` マウント時のみ）: 自律成長・内省・リバート・共有昇格・ペルソナ誕生通知。
- **`_fm_agent_os/chat_event`**（グループ進行イベントは Ring 1 `agent_conference` マウント時のみ、`task_notification` 等はコア常設）: グループ進行中の `speaking_state` / `message_appended` / `system_notice` / `group_round_finished` 通知に実行中の `protocol` フィールドを併記して配信。
- コア常設通知（`session/update`, `session/request_permission`, `_fm_agent_os/permission_cancelled`, `team_event`, `workspace_event`, `persona_event`, `chat_event`［タスク通知］等）は `--profile core` でもすべて動作します。

---

## 5. デーモン全体の共有リソースと終了動作

デーモンプロセス全体で以下のシングルトンを共有し、複数セッション・子ワーカー・内省ジョブ間の安全性を保証します。

- **`ProviderExecutionQueue`**: プロバイダ別の並列度セマフォ（既定: ローカル/互換 `1`、クラウド `4`）とステップ境界優先割り込み。Decision 呼び出しでは 1 HTTP チャンク単位の Lease 調停を行い、チャット側と別 origin のカスタム `baseUrl` 指定時は専用バケット `'decision:<provider>:<origin>'` に分離し、同一 origin 時は既存バケットを共有して単一ローカル GPU を直列保護します。
- **`JjRepositoryLockRegistry`**: `.jj/repo` 実体単位の共有ロックで `jj op log` の競合を防止。
- **`SystemEventBus`（Plane 3）**: `AcpRuntimeContainer` が単一インスタンスを所有・解放し、各 Ring 1 サービスには `_ScopedSystemServiceHost` 経由で `<serviceId>.*` 所有権を強制する `ScopedEventBus` を注入します。`EventBusAuditLogSink`（`kernel.syscall.audited` / `kernel.llm.io`。Hook 介入発生時は秘密マスク済みの `hookInterventions` を透過配信し、0 件時はキー省略で後方互換を維持）・`ProcessRunner.onTurnCompleted`（`kernel.turn.completed`）・`ActorSessionManager` / `ChatWorkspaceRebindService` / `VcsRpcHandlers` / `SessionPromptRpcHandlers`（`kernel.bot_home.attached` / `kernel.session.{prompt_started,turn_settled,evicted,rollback_completed,persona_bootstrapped}`）・`kanban.*`（`kanban.learning_confirmed` 含む）・`shared_board.*`・`conference.round.{started,completed}`・`mcp_hub.{server.connected,server.disconnected,server.error,tools_refreshed}`・`decision.{evaluated,error}` が同一バスへ配信され、購読者例外は `stderr` へ隔離されます。
- **`BackgroundJobEngine` / `ActorSessionManager`**: `AcpRuntimeContainer` が単一の汎用 `BackgroundJobEngine` を所有し、各 Ring 1 サービスには `_ScopedSystemServiceHost` 経由でサービス分離された `ScopedBackgroundJobPort`（`ServiceHostRuntime.backgroundJobs`）を注入します。永続ストア `BackgroundJobStore`（`<agentHomeDir>/.agent_os/jobs/job_<jobId>.json`）は汎用 **`schemaVersion: 2`**（`serviceId`, `jobType`, `scopeKey`, `payload`, `result`）で原子書込しつつ既存 **`schemaVersion: 1`** をロスレス読込でき、ハンドラ未登録サービス所有ジョブは復旧時に非破壊で保持します。終了時は各サービスポートの `dispose()` が実行中ジョブを中断して `pending` へ原子復帰します。永続カンバンボード（`BoardCoordinatorRegistry` / `KanbanSystemService`）は Ring 1 `agent_kanban` が、自律成長コーディネータ（`GrowthCoordinator` / `GrowthSystemService`）は Ring 1 `agent_growth` がそれぞれマウント時に所有します。

`stdin` が閉じられる（EOF）と、実行中ターンのキャンセル・バックグラウンドジョブの安全な停止・アクターセッションのスナップショット永続化・監査ログのフラッシュを行ったうえで終了コード `0` でクリーン終了します（未完了カードのワークスペースは保持されます）。

---

## 6. Ring 1 汎用 Service IPC・5 不変条件・Hook V2 契約・`mountedServices` 仕様（Step 1〜Step 2-3 確定）

### 6.1 固定 3 システムコール（コア 43 種固定）

`SyscallCatalog.coreEntries` は **43 種**（`kAcpSyscallCatalog` **42 記述子**［内部 `sys_llm_chat` 除外］）に固定され、Ring 1 サービスの増減で変化しません（旧 `sys_mcp_list_tools` / `sys_mcp_call` はコアから完全撤去され Ring 1 `agent_mcp_hub` へ一本化）。

| システムコール | 引数 | 役割 |
| :--- | :--- | :--- |
| `sys_service_list` | なし | 呼び出し元 PCB から実行可能な非 `hidden` コマンドを 1 件以上持つサービス一覧（`id`, `version`, `description`, `whenToUse`, `visibleCommandCount`）を `id` 昇順で返却 |
| `sys_service_describe` | `service`, `command?` | `command` 省略時は可視コマンド一覧（`name`, `description`, `effect`, `exposureTier`）、指定時は単一コマンド詳細（`inputSchema`, `example`, `effect`, `exposureTier`）を業務ハンドラ未起動で返却 |
| `sys_service_call` | `service`, `command`, `args?` | `(service, command)` を解決し、Ring 0 `SyscallGate` Stage 1〜8 監視下で実行。不可視・未知時は非公開候補名を漏らさず `ENOENT: SERVICE_COMMAND_NOT_AVAILABLE` で Fail-Closed 拒否 |

### 6.2 Ring 0 `SyscallGate` が強制する 5 不変条件と監査ログ拡張

1. **`'svc:$serviceId'` スコープ自動強制**: Stage 1 宛先解決時に `requiredScope = 'svc:$serviceId'` を機械的に強制（権限不足時は Stage 2 で `EPERM: CAPABILITY_DENIED`）。
2. **Stage 3 Hook Target Lock**: `HookModifyArgs` による `service` / `command` 改変は `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`（監査分類: `HOOK_BLOCKED`）で即時拒否。内側 `args` のみの変更時はロック済み同一 `ResolvedServiceCommand` で再検証。
3. **`allow_always` 署名名前空間隔離**: 承認署名を `'svc:$serviceId:$command[:$rawSignature]'` へ自動正規化し、別サービス・別コマンドへの流用を防止。
4. **`sys_request_approval` 共通正規化**: `sys_service_call`・`direct` ツール名・`legacyAliases` のいずれで要求されても `(pid, 'sys_service_call', canonicalArgsJson)` に束縛されたワンタイム `ApprovalGrant` を発行。
5. **構造化監査ログ（`syscalls.jsonl` / `llm_io.jsonl`）帰属**: `SyscallAuditRecord` にオプショナルフィールド `serviceId`・`serviceCommand`・`invokedViaAlias`（別名経由時のみ）に加え、Hook V2 介入記録 `hookInterventions`（`LlmIoAuditRecord` 共通・0 件時はキー省略）を追加し、全終了経路で `SecretRedactor` 適用済みのレコードを出力。

### 6.3 Ring 0 / Drivers Hook V2 契約（Step 2-3 実装済み）

Ring 1 サービス（`tool_assist` / `verification` 等）およびセッション固有 Hook がシステムコール・トランザクション・LLM 推論へ安全に介入できるよう、Ring 0（`agent_kernel`）および Drivers（`agent_drivers`）で以下の不変契約を強制します。

- **`HookAfterEnrichError` 契約（`SyscallHook.transformAfterSyscall`）**:
  - 失敗結果（`!result.ok`）に対してのみ有効（`result.ok == true` の成功結果時は無視）。`SyscallGate` は `result.ok`・`SyscallError.code`・`reason`・`message`・`recoverable` を完全不変として保護する。
  - `hint` は FIFO 順の改行連結で上限 **`2,048` 文字**（`SyscallGate.maxEnrichedHintChars`、超過時は `...[truncated]` 切り詰め）。
  - `details` は既存キーを上書きしない非破壊追記（上限 **`16` キー**［`maxEnrichedDetailsKeys`］・各値 **`1,024` 文字**［`maxEnrichedDetailValueChars`］）。
  - マージ結果の `hint` および `details` には `SecretRedactor` を無条件適用する。
- **Stage 1 `EINVAL` 早期失敗の Stage 6 通知境界**:
  - `SyscallPolicyPipeline` は Stage 1 引数検証失敗（`EINVAL`・監査分類 `INVALID_ARGS`）に限り Stage 6（`transformAfterSyscall` / `afterSyscall`）へ通知し、`HookAfterEnrichError` による修正ヒント付与を許可する。
  - Stage 2 権限拒否（`EPERM`）・Stage 3 / 3.5 Hook ブロック・Stage 4 承認拒否・未公開サービスコマンド `ENOENT`（`SERVICE_COMMAND_NOT_AVAILABLE`）は Stage 6 へ一切通知しない。
- **フェーズ別ハイブリッド例外隔離規約**:
  - **事前判定系 Fail-Closed**: `SyscallHook.beforeSyscall`（Stage 3）・`TxHook.onTxSquash`（Stage 3.5）・`LlmHook.beforeLlmRequest` の未捕捉例外は即時ブロック（`EPERM: HOOK_ERROR`・監査分類 `HOOK_BLOCKED`）とし、後続フック・承認ハンドラ・ドライバ／LLM プロバイダを呼び出さない。
  - **事後系 Fail-Open**: `SyscallHook.transformAfterSyscall` / `afterSyscall`（Stage 6）・`LlmHook.afterLlmResponse` の未捕捉例外はフック単位で隔離し、直前の有効結果を保持したまま後続フックへ継続する。
  - 全例外は `HookErrorCallback`（`onHookError`）を通じて `SecretRedactor` 適用後に `stderr` へ診断出力し、`stdout` の NDJSON 純粋性を保持する。
- **`LlmChatSyscallExecutor` のクオータ計上保証と `LlmHookAppendTailNote` 保護**:
  - `afterLlmResponse` で未捕捉例外または `LlmHookAfterBlock` が発生した場合でも、`finally` 先頭の多層防御により `_recordUsageAndAnchor`（クオータ計上）および `llm_io.jsonl` 監査永続化を優先実行し、クオータ回避を構造的に防止する。
  - `LlmHookAppendTailNote` は Segment 2 末尾限定で追記し、単一上限 **`2,048` 文字**（`maxTailNoteChars`）・1 リクエスト累積上限 **`4,096` 文字**（`maxTotalTailNoteChars`）・`SecretRedactor` 無条件適用を強制する。Segment 0 / Segment 1 および `tools` 配列のビット不変性は常に維持される。
- **`ServiceAttributed*Hook` 帰属契約と `HookInterventionRecord` 監査スキーマ**:
  - `ServiceAttributedSyscallHook` / `ServiceAttributedTxHook` / `ServiceAttributedLlmHook`（および `resolveHookServiceId` / `unwrapAttributed*Hook`）により、Ring 1 サービス寄与 Hook の所有 `serviceId` を機械的に帰属させる。
  - `SyscallAuditRecord`（`syscalls.jsonl`）および `LlmIoAuditRecord`（`llm_io.jsonl`）はオプショナル配列 `hookInterventions`（`HookInterventionRecord`: `hookName`, `serviceId?`, `hookPoint`, `action`, `reason?`）を記録する。介入 0 件時は `hookInterventions` キー自体を JSON から省略し、既存監査パーサーと 100% 後方互換を維持する。

### 6.4 10 本番サービス構成（`kanban` / `shared_board` / `observer` / `growth` / `conference` / `mcp_hub` / `decision` / `tool_assist` / `auto_approval` / `verification`）と推定トークン消費量

- **`kanban`**（`ServiceManifest(serviceId: 'kanban', version: '1.0.0')`・重量: 全 4 狭小ファサード利用）:
  - `direct`（6 種）: `kanban_board_get`, `kanban_board_list`, `kanban_board_transition`, `kanban_board_update`, `kanban_dispatch_card`, `kanban_task_stack`
  - `discoverable`（1 種）: `board_reorder`（`sys_service_describe` → `sys_service_call`）
  - `hidden`（0 種）
  - `legacyAliases`（7 種・互換受理専用）: `sys_board_get`, `sys_board_list`, `sys_board_transition`, `sys_board_update`, `sys_board_reorder`, `sys_dispatch_card`, `sys_task_stack`
- **`shared_board`**（`ServiceManifest(serviceId: 'shared_board', version: '1.0.0')`・軽量: `ServiceHostCore` + `ServiceHostWorkspace` のみ）:
  - `direct`（3 種・`applyIoCap: false`）: `shared_board_list`, `shared_board_read`, `shared_board_write`
  - `discoverable`（0 種） / `hidden`（0 種）
  - `legacyAliases`（3 種・互換受理専用）: `sys_shared_board_list`, `sys_shared_board_read`, `sys_shared_board_write`
  - RPC 5 種（`shared_board_list`, `shared_board_get`, `shared_board_save`, `shared_board_set_active`, `shared_board_delete`）＋通知 1 種（`_fm_agent_os/shared_board_event`）＋ VFS 保護 `botHomeReadOnlySubpaths: ['shared_boards']`
- **`observer`**（`ServiceManifest(serviceId: 'observer', version: '1.0.0')`・最小権限: `ServiceHostCore` のみ）:
  - **LLM 公開コマンド 0 件**（`direct`: 0 / `discoverable`: 0 / `hidden`: 0、`legacyAliases`: 0 件 → Segment 0 トークン増分 **`0`**）
  - RPC 2 種（`_fm_agent_os/observer/summary`, `_fm_agent_os/observer/reset`）＋ `_fm_agent_os/status` `serviceStatus.observer`＋ CLI `/observer [summary|reset]`
  - `SystemEventBus` 購読のみでセッション／ペルソナ／サービス別のトークン・KV キャッシュ・ページング・`INVALID_ARGS` 率・反復呼び出し兆候・`kanban.*`/`shared_board.*` 件数を集計（`--disable-service observer` 時は `-32601` Fail-Closed）
- **`growth`**（`ServiceManifest(serviceId: 'growth', version: '1.0.0')`・`ServiceHostCore` + `ServiceHostWorkspace` + `ServiceHostRuntime`、`ServiceHostExtensions` 非参照）:
  - **LLM 公開コマンド 0 件**（`direct`: 0 / `discoverable`: 0 / `hidden`: 0、`legacyAliases`: 0 件 → Segment 0 トークン増分 **`0`**）
  - `ownedSessionKeyPrefixes: {'retro:'}`・`ownedWorkspacePrefixes: {'ws-retro-'}`
  - RPC 5 種（`reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`）＋通知 1 種（`_fm_agent_os/growth_event`）＋ `_fm_agent_os/status` `serviceStatus.growth`
  - 6 EventBus トピック（`kernel.session.{prompt_started,turn_settled,evicted,rollback_completed,persona_bootstrapped}`, `kanban.learning_confirmed`）購読と汎用 `BackgroundJobPort` で動作（非マウント時は 5 RPC `-32601` Fail-Closed・裏側 LLM 推論 0 回）
- **`conference`**（`ServiceManifest(serviceId: 'conference', version: '1.0.0')`・全 4 狭小ファサード利用）:
  - `direct`（0 種） / **`discoverable`（1 種）**: `conference_convene`（`CapRight.read` / `'svc:conference'` / Bot Mode Task Phase Ring 2 専用 / 3 層再帰遮断 / 隔離 `conference:convene:*`・`chat:group` 無汚染・Read-Only・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック） / `hidden`（0 種） / `legacyAliases`（0 種）
  - `ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`、3 議論プロトコル（`brainstorm` / `delphi` / `debate`）、RPC 2 種（`_fm_agent_os/group_chat_send`［`protocol` 引数］, `_fm_agent_os/group_chat_cancel`）＋通知 `_fm_agent_os/chat_event`（`protocol` 併記）＋ EventBus `conference.round.{started,completed}`＋`GroupChatRpcDelegate`・`PersonaUsageGuard`・`hasActiveBotHomeJobs`
  - 非マウント時（`--profile coding` / `--profile core` / `--disable-service conference`）は `group_chat_{send,cancel}` が `-32601`、`chat_history` / `chat_new_session` の `mode: 'group'` が `-32602 (EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED)` で Fail-Closed
- **`mcp_hub`**（`ServiceManifest(serviceId: 'mcp_hub', version: '1.0.0')`・最小権限: `ServiceHostCore` + `ServiceHostWorkspace` のみ、`ServiceHostRuntime` / `ServiceHostExtensions` 非参照）:
  - `direct`（0 種） / **`discoverable`（4 種）**: `list_servers`, `search_tools`, `describe_tool`, `call_tool`（`CapRight.read` / `CapRight.mcpCall` / `'svc:mcp_hub'`、承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離、`applyIoCap: true`・出力検疫 `<untrusted_mcp_output>`） / `hidden`（0 種） / `legacyAliases`（0 種）
  - `stdio` ＋ `Streamable HTTP`（4 層 SSRF 防御・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`・`"sse"` 非対応）、Lazy Spawn/Connect・単一接続共有・Clock DI アイドル回収・クラッシュ/`404` 透過復旧・`tools/list_changed`・`dispose()` 0 残留
  - 宣言的設定ファイル（`.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json`、`botHomeReadOnlySubpaths: ['services/mcp_hub']`）＋ `--mcp-server` / `session/new` 統合、ペルソナ別 ACL・Ring 3/グループ/相談/Bootstrap/Retrospective 遮断
  - RPC 4 種（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`）＋ `_fm_agent_os/status` `serviceStatus.mcp_hub` ＋ EventBus `mcp_hub.*` ＋ ACP `initialize` `mcpCapabilities: {"http": true, "sse": false}` ＋ CLI `/mcp`
  - 非マウント時（`--profile core` / `--disable-service mcp_hub`）は 4 管理 RPC が `-32601`、`initialize` `mcpCapabilities` 非宣伝、旧 `sys_mcp_list_tools` / `sys_mcp_call` も未知 syscall として Fail-Closed
- **`decision`**（`ServiceManifest(serviceId: 'decision', version: '1.0.0')`・最小権限: `ServiceHostCore` + `ServiceHostWorkspace` + `ServiceHostRuntime`、`ServiceHostExtensions` 非参照）:
  - `direct`（0 種） / **`discoverable`（2 種）**: `evaluate`, `rank`（`CapRight.read` / `'svc:decision'`、無承認 Read-Only、意味的データダイオード応答［自由記述テキスト 0 文字］） / `hidden`（0 種） / `legacyAliases`（0 種）
  - `.agent_os/models.json` `"decision"` 未設定・`"enable": false`・資格情報欠落・`nous-portal` / `opencode-go` 指定時は `ServiceSessionContribution.empty`（HTTP 0 回・Segment 0 増分 `0 tok`・`sys_service_list` 非露出・直接呼出 `EPERM`）。実行時到達不能／5xx／タイムアウト時は `recoverable: true` ＋標準探索ツールへのフォールバック `hint` を返却
  - VFS Path ACL（`checkProtected: true` 不変）・自セッション専用 `io_spill` リーダー（非 symlink 厳格一致）・`jj diff`・VFS 静止画（PNG/JPEG/WebP、EXIF 除去）／自セッション `mediaId` 所属検証。許可 Ring／セッション範囲は `agent_runtime` の汎用 Read-Only `'svc:*'` 減衰派生により Ring 0 差分 0 行で実現（Ring 2 + 非 `WebResearcher` Ring 3 + `chat:group`/`conference:*` + `consult:*` を許可、`WebResearcher`/`Bootstrap`/`Retrospective`/`MemoryConsolidate` を遮断）
  - トークン・コストは `QuotaLedger` にのみ計上し、メイン会話アンカー（`pcb.memory.recordActualPromptTokensAnchor`）は一切更新しない
  - RPC 1 種（`_fm_agent_os/decision/status`）＋ `_fm_agent_os/status` `serviceStatus.decision` ＋ EventBus `decision.{evaluated,error}` ＋ `ServiceHostRuntime.decisionEvaluationPort`（`Conference` `brainstorm` ラウンドロビン発言者意図ゲート＆`Growth` 自動内省トリアージ［必須 3 系統強制バイパス＆完全 Fail-Open］）
  - 非マウント時（`--profile core` / `--disable-service decision`）は `_fm_agent_os/decision/status` が `-32601` で Fail-Closed、`decisionEvaluationPort` は `null`（0 HTTP）
- **`tool_assist`**（`ServiceManifest(serviceId: 'tool_assist', version: '1.0.0')`・`hidden`）:
  - **LLM 公開コマンド 0 件**（Segment 0 トークン増分 **`0`**）。`SyscallHook` + `LlmHook` により ① `sys_edit_block` ファジー近傍アンカー提示、② Stage 1 `EINVAL`・未知コマンド訂正案（`HookAfterEnrichError` のみで非偽装／非バイパス）、③ 2 段階 Doom-Loop Breaker（`LlmHookAppendTailNote` → `HookBlock`）を提供。
- **`auto_approval`**（`ServiceManifest(serviceId: 'auto_approval', version: '1.0.0')`・`hidden`）:
  - **LLM 公開コマンド 0 件**（Segment 0 トークン増分 **`0`**）。`ApprovalInterceptor` を登録し、`RuntimeDecisionEvaluationPort`＋`.agent_os/models.json`（`"decision"` + `"autoApproval"`）で高確信安全範囲のみ `allowOnce` 自動許可（判定不能・固定除外・不確実・未設定・エラー時は完全 Fail-Closed で人間承認へ回す）。RPC 2 種（`_fm_agent_os/auto_approval/{status,set_mode}`）＋`serviceStatus.auto_approval` を提供。
- **`verification`**（`ServiceManifest(serviceId: 'verification', version: '1.0.0')`・`discoverable` 2 種）:
  - `direct`（0 種） / **`discoverable`（2 種）**: `verification_run`, `verification_status`（`CapRight.read` / `'svc:verification'`、ツールスキーマ `0 tok`＋索引）。`.agent_os/services/verification/suites.json`（VFS RO 保護・未配置 0 実行スキップ・任意引数注入禁止）を `ws-verify-*`＋Win32 Job Object 隔離下で無承認実行し、モード A（`TxHook.onTxSquash` 同期 `fast` Pre-Squash ゲート）、モード B（`kanban.card_transitioned` 購読非同期 `standard` `BackgroundJobPort`）、モード C（オンデマンド）・RPC 1 種（`_fm_agent_os/verification/status`）＋`serviceStatus.verification` を提供。
- **Segment 0 推定トークン消費量（`context inspect` / `_fm_agent_os/context_inspect`）**:
  - `buildMountedServicesReport` が CSpace 可視性と同期して `estimatedToolSchemaTokens`, `estimatedServiceIndexTokens`, `estimatedSegment0Tokens` を出力します（`TokenEstimator` 再利用）。
  - ゼロ HTTP `context inspect`（クリーン `PATH` 実測）において、`--profile full`（**10** サービス）では `tool_assist` / `auto_approval` が **`0 tok`**、`verification` が **`direct: 0, discoverable: 2, estimatedToolSchemaTokens: 0`**、`conference` が **`estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 129`**、`mcp_hub` が **`estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 71`**、`decision` が **未設定時 `estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 0`** として報告され、`--profile coding`（**8** サービス：`auto_approval`, `decision`, `kanban`, `mcp_hub`, `observer`, `shared_board`, `tool_assist`, `verification`）では `conference` / `growth` が非マウント、`--profile core`（0 サービス）では `Mounted Services: none` であることを確認済みです。
- `_fm_agent_os/status` の `mountedServices` 出力例（`--profile full` 時。`--profile core` 時は `[]`）:

```json
{
  "id": "kanban",
  "version": "1.0.0",
  "description": "Kanban board card lifecycle, Segregation-of-Duties review transitions, and isolated Jujutsu stacked task workspaces.",
  "whenToUse": "Creating, inspecting, updating, transitioning, or reordering Kanban cards, or managing stacked Jujutsu task workspaces.",
  "commandCounts": { "direct": 6, "discoverable": 1, "hidden": 0 },
  "directTools": [
    "kanban_board_get",
    "kanban_board_list",
    "kanban_board_transition",
    "kanban_board_update",
    "kanban_dispatch_card",
    "kanban_task_stack"
  ],
  "discoverableCommands": ["board_reorder"]
}
```
