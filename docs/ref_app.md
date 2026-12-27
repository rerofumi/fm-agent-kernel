# `acp_kanban_app` 詳細リファレンス

`acp_kanban_app`（ビルド成果物: `build/acp_kanban_app.exe`）は、エージェント基盤システム『束石 (Tsuka-Ishi)』／FM Agent OS の `agent_os_daemon` へ ACP v1 `stdio` で接続する **Pure-Wire ローカル HTTP / WebSocket 統合ワークベンチアプリ** です。
エンジン層に一切依存せず（`agent_wire` のみ依存）、`127.0.0.1` ループバック限定・外部 URL ゼロ・同一オリジン CSRF トークン保護のもとで、ブラウザからシングル／グループチャット・6 カラムカンバンボード・共有テキストボード・プロファイル CRUD・自己改善モニター・ログ／プロセス・動的プロジェクト切替を操作できます。

---

## 1. 起動例

`dart run` での開発起動と、単体 AOT バイナリ `build\acp_kanban_app.exe` 起動の両方に対応しています。

```powershell
# モード B/C（3 ペイン統合ワークベンチ：dart run 起動）
mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart `
  --bot-home <bot_home_jj_repo> `
  --cwd <target_jj_repo> `
  --port 8765 `
  --model local-ollama/gemma4:12b

# モード B/C（単体 AOT .exe 起動：--cwd 省略時は --bot-home を作業対象として使用）
build\acp_kanban_app.exe `
  --bot-home <bot_home_jj_repo> `
  --port 8765 `
  --default-model local-ollama/gemma4:12b

# モード A（--bot-home 未指定：統一 3 ペインの縮退表示。起動後に UI から Bot フォルダ接続・初期化可能）
build\acp_kanban_app.exe `
  --cwd <jj_repo> `
  --port 8765 `
  --model local-ollama/gemma4:12b
```

- 起動完了すると `KANBAN_READY url=http://127.0.0.1:<port>/` を標準出力に出力し、既定でローカルブラウザを自動で開きます。
- **`--daemon` 省略時の自動探索順**:
  - `dart run` 実行時: 開発スクリプト `packages/agent_acp/bin/agent_os_daemon.dart` → `build/agent_os_daemon.exe` → 隣接 `agent_os_daemon.exe`
  - 単体 `acp_kanban_app.exe` 実行時: 隣接 `agent_os_daemon.exe` → `build/agent_os_daemon.exe`

---

## 2. CLI オプション一覧

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--bot-home <path>` | | なし（自動検出可） | Bot ホーム（`.jj`）パス。指定時はマルチプロファイル構成（モード B/C）で起動。未指定時でもカレントディレクトリ／`--cwd` が Bot Home（`.jj` + `SOUL.md` または `profile.yaml`）であれば自動検出してマルチプロファイル構成で起動（非 Bot Home 時は統一 3 ペインの単一 `default` 縮退表示となり、起動後に UI から接続可） |
| `--cwd <path>` | `-c` | `--bot-home` またはカレントディレクトリ | 対象 `jj` リポジトリパス |
| `--daemon <path>` | | 自動探索 | `agent_os_daemon` の明示パス（不在時は Fail-Closed 終了コード `64`） |
| `--port <n>` | | `8765` | ループバック HTTP ポート（`0` 指定で空きポート自動割当） |
| `--no-open-browser` | | `false` | 起動時の自動ブラウザ起動を抑止 |
| `--model <provider>/<model>` | `-m` | なし | CLI 明示モデル指定（プロファイル `preferredModel` / `fallbackModel` 未設定時に適用） |
| `--default-model <provider>/<model>` | | なし | マルチペルソナ時のフォールバック既定モデル（`--model` 未設定時に適用） |
| `--reasoning-effort <level>` | | なし | 起動時の推論強度（`default` \| `off` \| `minimal` \| `low` \| `medium` \| `high` \| `xhigh` \| `max`） |
| `--ollama-url <url>` | | 環境変数 | Local Ollama ベース URL 上書き |
| `--provider-url <id>=<url>` | | なし | プロバイダ ID 単位のベース URL 上書き（組み込み・動的 `openai-compat` 両対応、複数指定可・後勝ち、子デーモンへ転送。不正形式は終了コード `64`） |
| `--max-steps <n>` | | `64` | チャットセッション 1 ターンあたりの最大 ReAct ステップ数（CLI 起動時は `1` 以上、UI `/api/settings/runtime` 更新時は `1..1000`） |
| `--kanban-max-steps <n>` | | `max(200, maxSteps)` | カンバンカード実行・レビュー 1 ターンあたりの最大 ReAct ステップ数（`1..1000`） |
| `--max-syscalls <n>` | | 自動算出 | 1 ターンあたりの最大システムコール数 |
| `--skills-dir <path>` | | なし | 外部 `<skill>/SKILL.md` ディレクトリ（複数指定可） |
| `--mcp-server <spec>` | | なし | `stdio` / `Streamable HTTP` MCP サーバー登録（複数指定可。子デーモンへ転送） |
| `--max-context-tokens <n>` | | 自動解決 | 実効コンテキスト窓上限 |
| `--permission-policy <policy>` | | `interactive` | 承認ポリシー（`interactive` \| `allow_once` \| `allow_always` \| `reject_once`） |
| `--profile <full\|coding\|core>` | | `full` | 組み込み Ring 1 サービス起動プロファイル（`full`: 全 7 サービス、`coding`: `kanban` + `shared_board` + `observer` + `mcp_hub` + `decision` 5 種［`growth` / `conference` なし］、`core`: 0 件。子デーモンへ順序保持で転送、未知値は終了コード `64`） |
| `--enable-service <id>` | | なし | 組み込み Ring 1 サービス ID（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`）を有効化（複数指定可、左から右の後勝ち増減で子デーモンへ転送。未知値は終了コード `64`） |
| `--disable-service <id>` | | なし | 組み込み Ring 1 サービス ID（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`）を無効化（複数指定可、左から右の後勝ち増減で子デーモンへ転送。未知値は終了コード `64`） |
| `--no-kanban` | | 無効 | `--disable-service kanban` の後方互換エイリアス（子デーモンへ順序保持で転送） |
| `--help` | `-h` | | ヘルプを表示して終了 |

---

## 3. 3 ペイン統合 Web UI の機能

ブラウザで `http://127.0.0.1:<port>/` を開くと、ヘッダーのワークスペース制御バーと以下の 3 ペイン構成で操作できます（`--bot-home` 未指定時も統一 3 ペインの縮退表示で起動し、UI から Bot フォルダの接続・初期化が可能です）。

- **ヘッダー（動的ワークスペース制御）**:
  - 現在の `cwd`・`jj` change ID・Bot ホーム接続状態を常時表示。
  - デーモン再起動なしで対象 `.jj` リポジトリ（`cwd`）を動的切替（非 `.jj` パスは拒否し旧状態を維持、稼働中カードは非破壊継続）、および UI からの Bot ホーム選択・初期化接続。
  - **GUI 自動承認スイッチ**: 起動時 `--permission-policy` を初期反映しつつ、ワンクリックで自動承認 ON/OFF を動的切替。ON 切替時は保留中リクエストを即座に `allow_once` で解消し、OFF 解除後は直ちに手動承認へ復帰（Ring 0 カーネルハードガードは非バイパス）。
  - **1on1 モデル選択・自動リセット＆推論強度切替**: 選択プロファイルの 1on1 セッション単位でモデル指定・**「自動（プロファイル／起動設定に従う）」** リセットが可能（実効モデルと選出理由階層を明示。グループチャット表示中は各プロファイル個別設定を使用する旨を表示）。
  - **新しいセッション開始**: チャットヘッダーの「新しいセッション」ボタン（確認ダイアログ付き）で、1on1（対象ペルソナ）またはグループチャットの表示履歴・セッション文脈（スナップショット／アクティブセッション／タイムライン）をリセットし、次の発言を新しい文脈で開始できます。実行中は `CHAT_PROMPT_ACTIVE` / `GROUP_CHAT_ALREADY_ACTIVE` として拒否し既存履歴を保持します。Mode A のシングルチャットも対象です（グループは Bot フォルダ接続時のみ）。
  - **チャット／カンバン分離ループ上限の無再起動 GUI 設定**: チャット（既定 `64`）とカンバン（既定 `200`）の最大 ReAct ステップ数（`1..1000`）を個別に変更・保存し、次回ターンから即時反映（`maxSyscallCountPerTurn` も自動連動）。`Pause All` / `Resume All` / `Shutdown` に対応。

1. **左ペイン: Bots / Profiles**
   - プロファイル一覧表示（アクティブ `cwd` の `.agent_os/{.env,models.json}` を反映した実効モデル・選出理由付き）と、**選択中**・**発言中（現在ターン）**・**無言ツール／サブプロセス実行中アイコン＆要約** のリアルタイム表示。
   - `+ 追加` からの新規プロファイル作成、および Bot フォルダ選択／初期化導線。
2. **中央ペイン: シングル／グループチャット**
   - **シングルチャット**: プロファイル別に独立したチャット履歴を保持（リロード・再起動後に復元、`card:*` 実行ストリームは混入しません）。モデル優先順は `GUI 1on1 設定 > preferredModel > fallbackModel > --model > --default-model > local-ollama/gemma4:12b`。要件分析からの他プロファイル相談（`sys_ask_persona`）・作業依頼（`kanban_dispatch_card`。旧名 `sys_dispatch_card` は `legacyAliases` 互換）に対応。
   - **グループチャット（全員参加・3 議論プロトコル対応）**: シングルチャットと視覚テーマを分離した Ring 1 `conference` サービス（`packages/agent_conference`）連携のグループ議論ビュー。コントロールバー（`#group-controls-bar`）の議論方式セレクタ **`#group-protocol`**（`<select>`）から 3 プロトコル（**`Brainstorm (自由議論)`**［既定・`@mention` 連鎖＋ラウンドロビン `[PASS]` 自然収束］ / **`Delphi (独立評価→統合)`**［他者回答非混入の独立評価後に代表統合］ / **`Debate (賛否議論→裁定)`**［1/2/3+ 名ロール割当による立論→反論→裁定］）を選択でき、`maxBotTurns` 上限強制・手動停止に対応します。エージェント起点の隔離小会議（`conference:convene:*`）は `'conference:'` 非チャット隔離により人間向け `chat:group` タイムラインへ一切混入しません。各 Bot は自身の `preferredModel > fallbackModel > --model > --default-model > local-ollama/gemma4:12b` で動作し、ターン開始直後やテキスト出力なしのツール／サブプロセス実行中も現在ターン所有者・作業中アイコンを即時表示（終了・キャンセル時に自動クリア）。
   - **要件分析＆タスク分解・完了通知**: チャット入力から分解案プレビューを起動でき、カード完了・停止・レビュー時には最新レビュー／差し戻しコメント入りのタスク通知カードから差分確認・承認・差し戻し・回答 Resume・**ワンクリック「続けて」再開**・次タスク開始を操作可能。未初期化 Bot ホームの Bootstrap（誕生）対話もここで完結。
   - **画像添付と履歴メタ表示**: チャット入力欄の「画像を添付」ボタン（ファイル選択）またはフォームへのドラッグ＆ドロップでローカル画像（PNG / JPEG / WebP、拡張子フォールバック対応）を添付可能。上限は **最大 4 枚 / 1 枚 5 MiB（5,242,880 バイト） / 合計 12 MiB（12,582,912 バイト）**（正本は daemon 側 `InlineImageIngestor`）で、超過・空ファイル・未対応形式は選択時にトーストで拒否理由を表示します。送信前は `FileReader.readAsDataURL` による `data:` URL サムネイルプレビュー（既存 CSP `img-src 'self' data:` の範囲内で CSP 不変更）・ファイル名・バイト数・削除（`×`）ボタンを表示し、本文が空でも画像があれば送信可能です。送信成功時のみ本文と添付をクリアし、失敗時は双方を保持します。送信済みメッセージの履歴では `metadata.images` に基づくメタ情報（枚数・MIME・寸法・バイト数）のチップ表示のみを行い、画像バイトの再表示は行いません。
3. **右ペイン: 5 タブ動的ワークスペース**
   - **カンバン**: 横 1 列 6 カラム構成（`Backlog` / `Ready` / `In Progress` / `Blocked`［`needs_input`・`blocked`・`conflict`・`failed` を独立集約］ / `Review` / `Done`）。登録後チケットの常時ダイアログ編集（実行者／レビュアーの実効予定モデル＆選出理由表示、レビュアーはカード `assignedModel` を継承せず自身のプロファイル優先順で解決）、UI・チャット双方からの順列（`sortOrder`）変更、手動タスク追加＆要件分析・タスク分解プレビュー一括起票（`dependsOnCardIds` 先行依存マルチセレクト・`⏳ 依存待機` バッジ・先行の本流統合完了に伴う自動 `ready` 昇格＆最新本流追従）、職務分掌ガード付き状態遷移、Stacked Changes 依存積層（`parentTaskId`）、`jj diff` 確認・`squash` 確定に対応。
     - **自動本流マージ・統合バッジ・操作導線**: `done` 承認直後に `BoardMainlineIntegrator` が `jj new` ベースで非同期本流マージ（中間 `empty` 自動掃除）と 6 条件充足時の `ws-card-*` 自動回収（`abandonChange: false`）を実行し、カード上に統合状態バッジ（`🔄 本流統合中` / `✅ 本流統合済` / `📦 Squash済` / `⚪ 変更なし統合完` / `⚠️ 本流競合` / `❌ 統合失敗` / `🗄 WS回収済`）と `board_event` リアルタイム反映を提供。詳細モーダルから競合／失敗解消後の **`[本流へ再統合]`**、`[WSアーカイブ]`、`[カード削除]`（`強制削除 (force)` オプション対応）、ボード上部からの **`[一括整理]`**・**`[選択削除]`** および `Done` レーンの **`[一斉削除]`**、および `Kind: acceptance` 完了プランへの **`[プラン一括 Squash]`**（既存の WebSocket `permission_request` 承認モーダル連動）を実行可能（`Kind: acceptance` 統合直後は `PlanStatusMainlineFinalizer` が本流 `90_status.md` と `docs/plan_index.md` を自動クローズ）。
     - **ループ上限一時停止＆ワンアクション「続けて」再開**: ステップ／システムコール上限到達時は `failed` 化せずワークスペースと会話履歴を保持したまま `needs_input`（`STEP_LIMIT_REACHED`）で一時停止し、カード本体・詳細ダイアログ・チャット通知の 3 箇所からテキスト入力なしでワンクリック再開可能（再起動をまたいでも継続可）。
     - **自動レビュー確実遷移・フォールバック保存・手動再レビュー**: 自動レビューでは `kanban_board_transition` 未呼出時に 1 回リマインドし、未遷移／エラー時もレビュー本文を `discussionLog` とチャット通知へ保存。`Review` カードは「自動レビュー実行中」「人間レビュー待ち」「自動レビュー所見あり・人間確認待ち」を識別表示し、手動 **`[自動レビューを実行 / 再実行]`** およびダイアログ内の **`discussionLog` 履歴閲覧** を提供。
   - **共有テキスト**: Bot ホーム内（`<botHome>/shared_boards/*.md`）に複数 Markdown ボードを保存し、過去リストから呼び出し・ユーザー編集・全 Bot 共同読み書き/消去が可能。外部 URL ゼロの内蔵サニタイズ Markdown 装飾プレビュー切替に対応。操作は `agent_os_daemon` がマウントする Ring 1 `shared_board` サービス（`packages/agent_shared_board`）の拡張 RPC（`shared_board_*` 5 種 + `shared_board_event`）経由で実行します。
   - **プロファイル設定**: ペルソナの確認・新規作成・編集・削除、アイコン設定、`profile.yaml` および `{SOUL,AGENTS,MEMORY,WORKSPACE}.md` の編集と自動 `context_reload` による無再起動反映（VFS による Bot 自己改ざん防止と両立）。
   - **自己改善・スキル**: 個人スキル成熟度（`tentative` / `verified`）確認・共有昇格（`[growth:shared]`）、内省パイプラインのリアルタイム進行モニター（未蒸留バッファ・タイマー・稼働中ジョブ・`noopReason`・手動 `Reflect Now`）、成長履歴（`[growth:*]` / `[genesis:*]`）閲覧および 2 段階安全打ち消し（`growth_revert`）。操作は `agent_os_daemon` がマウントする Ring 1 `growth` サービス（`packages/agent_growth`）の 5 RPC 経由で実行します（非マウント時も `/api/state` は安全に動作し、他 4 ルートは `-32601` で Fail-Closed）。
   - **ログ / プロセス**: 稼働ワーカープロセス一覧、Heartbeat 進捗、`SIGSTOP` / `SIGCONT` / `SIGKILL` 送信、Ring 2 およびオプトイン子プロセスの承認応答（1 回許可 / 常に許可 / 拒否）、イベントログ表示。

---

## 4. ローカル HTTP API・WebSocket・セキュリティ境界

- **Pure-Wire パッケージ境界と Ring 1 `kanban` / `shared_board` / `growth` / `conference` / `mcp_hub` / `decision` サービスとの関係**: `packages/agent_workbench`（`build/acp_kanban_app.exe`）は `agent_wire` のみに依存し、全 **7** Ring 1 サービス（`agent_kanban` / `agent_shared_board` / `agent_observer` / `agent_growth` / `agent_conference` / `agent_mcp_hub` / `agent_decision`）を含むエンジン 5 パッケージ（`agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime`）および `agent_acp` へ一切依存しない Pure-Wire クライアントです（`E3-4` / `E3-6`）。
  - カンバン操作は `agent_os_daemon` がマウントする Ring 1 `kanban` サービス（`ServiceManifest(serviceId: 'kanban', version: '1.0.0')`: LLM 向けには 6 `direct` `kanban_*` ＋ 1 `discoverable` `board_reorder` ＋ 7 `legacyAliases`）が提供する拡張 RPC（`board_*` / `stack_*` / `board_event`）経由で実行します。この境界は `E3-4` と `kanban_wire_constants.dart` の 1:1 契約同期テスト（`WorkbenchKanbanMethods` / `WorkbenchKanbanNotifications` と `agent_acp` / `KanbanRpcMethods` の同期）で保証されます。
  - 共有テキストボード操作は `agent_os_daemon` がマウントする Ring 1 `shared_board` サービス（`ServiceManifest(serviceId: 'shared_board', version: '1.0.0')`: LLM 向けには 3 `direct` `shared_board_*` ＋ 3 `legacyAliases` `sys_shared_board_*`、最小権限 `ServiceHostCore` + `ServiceHostWorkspace`）が提供する拡張 RPC（`shared_board_list` / `shared_board_get` / `shared_board_save` / `shared_board_set_active` / `shared_board_delete`）および通知（`_fm_agent_os/shared_board_event`）経由で実行します。非マウント時（`--profile core` や `--disable-service shared_board`）は `-32601 Method not found` となります。
  - 自律成長・内省操作は `agent_os_daemon` がマウントする Ring 1 `growth` サービス（`ServiceManifest(serviceId: 'growth', version: '1.0.0')`: `hidden`・LLM ツール 0 件・Segment 0 増分 `0`）が提供する 5 RPC（`growth_timeline` / `growth_status` / `reflect` / `growth_revert` / `skill_promote_shared`）および通知（`_fm_agent_os/growth_event`）経由で実行します。`growth` 非マウント時（`--profile coding` / `--profile core` / `--disable-service growth`）も `BridgePersonaGrowthRpcClient.getGrowthTimeline()` が JSON-RPC `-32601` を捕捉して空スナップショット（`commits: []`, `conflictPendingJobs: []`, `sharedSkillProposals: []`）へフォールバックするため、**`/api/state`（`growthSummary` は 0 件集計）および `GET /api/growth/timeline` はエラーにならず正常応答**します（Mode A では `growth_timeline` 自体を呼ばず、`growthSummary` は含めません）。他の 4 成長ルート（`GET /api/growth/status`, `POST /api/growth/reflect`, `POST /api/growth/revert`, `POST /api/skills/promote`）は `-32601`（HTTP `400`）で Fail-Closed 拒否されます。
  - グループチャット・マルチペルソナ合議操作は `agent_os_daemon` がマウントする Ring 1 `conference` サービス（`ServiceManifest(serviceId: 'conference', version: '1.0.0')`: `discoverable` 1 件 `conference_convene`、3 プロトコル `brainstorm` / `delphi` / `debate`、`ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`）が提供する 2 RPC（`_fm_agent_os/group_chat_send`［`protocol` 引数］ / `_fm_agent_os/group_chat_cancel`）および通知（`_fm_agent_os/chat_event`［`protocol` 併記］）経由で実行します。`conference` 非マウント時（`--profile coding` / `--profile core` / `--disable-service conference`）も `/api/state` スナップショット取得や 1:1 シングルチャット（`POST /api/chat/send`, `GET /api/chat/history?mode=single`）はエラーなく正常応答し、グループ系エンドポイントは `-32601` / `-32602 (CONFERENCE_SERVICE_NOT_MOUNTED)` で Fail-Closed 拒否されます。
  - 外部 MCP ブローカ（Ring 1 `mcp_hub` サービス: `packages/agent_mcp_hub`）および Decisions 評価・選別（Ring 1 `decision` サービス: `packages/agent_decision`）については、`KanbanCliRunner._allowedServiceIds` の **7** サービス化により `--profile full|coding|core` および `--enable/disable-service mcp_hub` / `--enable/disable-service decision` を子デーモンへ順序保持で転送して起動構成を制御できます（`--disable-service mcp_hub` / `--disable-service decision` 指定時も `KANBAN_READY` および全既存 UI 機能は影響なく動作）。なお、**Web UI 上の MCP 専用管理パネルは後続移管（未実装）**（状態確認・再読込・切断は `acp_cli_client` `/mcp` または `_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}` から操作）、**Decision 専用管理パネルは対象外**（設定は `.agent_os/models.json` `"decision"`、診断は `acp_cli_client context inspect`・`_fm_agent_os/status` `serviceStatus.decision`・`_fm_agent_os/decision/status` で実施）です。

- **バインド制限**: `127.0.0.1`（ループバック）のみ待受。外部ネットワークへの公開は行いません。
- **CSRF / 同一オリジン保護**: `GET /` 配信時にトークンを HTML へ埋め込み、すべての `/api/*`（GET 含む）および `/ws` アップグレードで Origin と CSRF トークンを検証します。外部 CDN や外部 URL へのアクセスはゼロです。
- **変更系リクエスト本文サイズ上限**: `/api/*` の変更系（`POST`）リクエスト本文には **18,874,368 バイト（18 MiB）** の上限（daemon 側 1 ターン上限 12 MiB / base64 16,777,216 文字に JSON エンベロープ余裕 2 MiB を加えた値）を設け、超過した場合は daemon へ送らず **HTTP `413`（Payload Too Large）** で拒否します。

### 主なエンドポイント

| 種別 | パス | 用途 |
| :--- | :--- | :--- |
| **UI / WS** | `GET /`, `GET /ws` | Web UI 本体配信、リアルタイム状態・イベント差分配信 |
| **参照系 (GET)** | `/api/state`, `/api/settings/runtime`, `/api/workspace/browse`, `/api/chat/history`, `/api/personas`, `/api/personas/inspect`, `/api/shared_boards`, `/api/shared_boards/get`, `/api/growth/timeline`, `/api/growth/status` | 全体状態・分離ループ上限設定・ディレクトリ参照・チャット履歴・ペルソナ一覧/詳細・共有テキストボード・成長履歴/内省進行状態の取得 |
| **ワークスペース・チャット (POST)** | `/api/workspace/switch`, `/api/chat/send`, `/api/chat/cancel`, `/api/chat/new_session`, `/api/chat/group/send`, `/api/chat/group/cancel` | 無再起動プロジェクト／Bot ホーム切替、シングル・グループチャット送信/中断、新しいセッション開始（`/api/chat/new_session`: `mode: 'single'|'group'`, `personaId?`。履歴・セッション文脈をリセット）。`/api/chat/group/send` は任意 `protocol`（`'brainstorm' \| 'delphi' \| 'debate'`、省略時 `'brainstorm'`、不正値は RPC 送信前に HTTP `400` で拒否）を `_fm_agent_os/group_chat_send` へ転送する。`/api/chat/send`・`/api/chat/group/send` は任意の `images`（`{mimeType, data}` オブジェクト配列、`data` は `data:` 接頭辞なしの生 base64、許可キーのみ転送）を受理し、`message` は任意（`message` と `images` が両方空、または `images` 非配列・要素非オブジェクト・`mimeType`/`data` 非文字列は daemon へ送らず HTTP `400`） |
| **カンバン・タスク (POST)** | `/api/board/create`, `/api/board/update`, `/api/board/reorder`, `/api/board/decompose`, `/api/board/batch_create`, `/api/board/transition`, `/api/board/dispatch`, `/api/board/answer`, `/api/board/review`, `/api/board/retry_integrate`, `/api/board/archive`, `/api/board/delete`, `/api/board/batch_delete`, `/api/board/plan_squash`, `/api/cards`, `/api/cards/run`, `/api/cards/edit` | カード起票・常時編集（`dependsOnCardIds` 対応）・順列変更・要件分析分解プレビュー・一括起票・状態遷移・明示ディスパッチ（`ready` カードの開始、`/api/board/dispatch`）・`needs_input` 回答／ワンアクション「続けて」再開・手動自動レビュー実行／再実行・競合解消後の再統合・`ws-card-*` 手動アーカイブ・葉カード削除・条件／選択カードの一括削除（`/api/board/batch_delete`、`cardIds`/`states`/`abandonChange`/`force` 対応）・人間承認付きプラン一括 `squash`・タスク実行/編集（依存未達や範囲不安全等は `409`、承認拒否は `403` を返却） |
| **共有テキスト・ペルソナ (POST)** | `/api/shared_boards/save`, `/api/shared_boards/activate`, `/api/shared_boards/delete`, `/api/personas/create`, `/api/personas/update`, `/api/personas/delete`, `/api/personas/reload` | 共有テキストボード保存/切替/削除、プロファイル CRUD・再読込 |
| **実行制御・VCS (POST)** | `/api/model`, `/api/reasoning_effort`, `/api/settings/runtime`, `/api/permissions/policy`, `/api/permissions/respond`, `/api/signal`, `/api/diff`, `/api/squash`, `/api/shutdown` | 1on1 モデル切替＆自動リセット・推論強度切替・チャット／カンバン分離ループ上限更新・自動承認 ON/OFF 切替・承認応答・シグナル・差分・`squash`・終了 |
| **成長管理 (POST)** | `/api/growth/reflect`, `/api/growth/revert`, `/api/skills/promote` | 手動内省実行（`Reflect Now`）・成長コミット打ち消し・個人スキルの共有昇格（Ring 1 `growth` 非マウント時は `-32601` / HTTP `400` で Fail-Closed） |

---

## 5. Web UI アセットの編集と再埋め込み

単体 `.exe` でも動作するよう、実アセット（`packages/agent_workbench/web/` 配下の全 10 ファイル: `index.html`, `styles.css`, `js/01_state_and_api.js` 〜 `js/08_ws_and_init.js`）は決定論的スクリプトで Dart ソース（`packages/agent_workbench/lib/src/kanban_ui_assets.dart`）へ埋め込まれます。

```powershell
# Web UI アセット編集後に再埋め込み（mise run build / build:kanban でも自動実行）
mise run web:embed

# 埋め込み内容が実アセットと一致しているか検証
mise run web:check
```
