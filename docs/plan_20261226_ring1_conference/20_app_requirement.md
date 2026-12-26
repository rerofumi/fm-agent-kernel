# 20. 利用場面・アプリケーション要求（20_app_requirement.md）

- **プラン**: `docs/plan_20261226_ring1_conference/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md)
- **基準ソース版**: Git `HEAD` `28162b6`
- **ステータス注記**: [10_claim.md](./10_claim.md) §4 の利用者判断事項 `B-1`〜`B-5` は全件確定済み（未決事項 0 件）であり、本書の全利用場面・範囲は確定仕様である。

---

## 1. 利用場面と代表シナリオ

### 利用場面 ①：既定プロトコル `brainstorm`（旧 `U-01` 完全互換）によるマルチペルソナ自由議論

- **誰が**: Bot Mode（`--bot-home`）で Web Workbench または `acp_cli_client` を利用する開発者・運用者（`--profile full` または `--enable-service conference` 構成）。
- **事前状態**: Bot Home に複数ペルソナ（例: `default`, `architect`, `reviewer`）が存在し、`agent_os_daemon` に `conference` サービスがマウントされている。
- **代表操作**:
  1. 従来と同一の引数（`protocol` 未指定、または `protocol: "brainstorm"` 明示）で `_fm_agent_os/group_chat_send`（CLI のグループチャット発言、または Web Workbench のグループチャット送信）を実行する。画像添付がある場合・Vision 非対応モデルを持つペルソナが混在する場合も含む。
  2. 議論進行中にキャンセル（`_fm_agent_os/group_chat_cancel` / CLI `/cancel` / `Ctrl+C` / Web UI「議論を一時停止／打ち切り」）、または `interrupt: true` 付きの新規メッセージ送信を行う。
  3. 議論進行中に `_fm_agent_os/workspace_switch(detachBotHome: true)` や、発言中ペルソナの `persona_delete` を試みる。
- **成功時の結果**:
  - `packages/agent_conference`（`ConferenceSystemService`）が進行をオーケストレーションし、従来の `U-01` 動作（`@mention` 連鎖 → 停止時のラウンドロビン発言意思確認 → `[PASS]` 時のタイムライン書込ゼロ・`botTurnCount` 非消費・ストリーム抑制 → 全員 `[PASS]` で `converged_all_pass` 収束、参加者 1 名時は `single_participant_completed`、または `maxBotTurns` `1..30` 上限到達で `max_bot_turns_reached` 一時停止通知）が **100% 後方互換**で再現される。
  - 画像添付時の事前検証・EXIF 除去・`chat:group` メディア保存、および `VISION_NOT_SUPPORTED` ペルソナの非消費スキップ・フォールバック話者投入・未読画像インデックス保護（`lastCommittedImageIndexByPersona` 非更新）が維持される。
  - `kanban` や `shared_board` がマウントされている場合は、`ServiceSessionContribution.extraGroupChatActionHints` を通じてグループ議論プロンプトへ各サービスの行動ヒントが疎結合に注入される（`agent_conference` ⇄ 他 Ring 1 サービスの直接 import は **0 件**）。
  - 議論アクティブ中の Bot Home デタッチは、`WorkspaceRpcHandlers` の個別ハードコードではなく `ConferenceSystemService.hasActiveBotHomeJobs` 経由で `ECONFLICT: BOT_JOBS_ACTIVE` により Fail-Closed 拒否される。

### 利用場面 ②：`delphi`（同調バイアス排除）および `debate`（賛否議論→裁定）プロトコルによる構造化合議（RPC・CLI・Web UI 全経路対応）

- **誰が**: 設計方針の比較・障害原因の独立推定・トレードオフ検証を複数ペルソナに行わせたい Bot Mode 利用者。
- **事前状態**: Bot Home に複数ペルソナが存在し、`conference` サービスがマウントされている。
- **代表操作**:
  1. 利用者が以下のいずれかの経路でプロトコルに **`delphi`** または **`debate`**（あるいは `brainstorm`）を選択してグループ議題を送信する（`B-3` 案 1 合意）：
     - **ACP RPC**: `_fm_agent_os/group_chat_send` に `protocol: "delphi" | "debate" | "brainstorm"` を指定する（省略時は `"brainstorm"`）。
     - **CLI (`acp_cli_client`)**: `/use group [brainstorm|delphi|debate]` でグループターゲットおよび使用プロトコルを切り替え（引数なしの `/use` でも現在のプロトコルを確認可能）、通常メッセージまたは `/send` で送信する。
     - **Web Workbench (`acp_kanban_app`)**: グループチャット画面の `#group-controls-bar` に配置された `<select id="group-protocol">` から `brainstorm` / `delphi` / `debate` を選択して送信する。
  2. 不正なプロトコル名（例: `protocol: "unknown_proto"`）を指定して `group_chat_send`（または `/use group unknown_proto` / `/api/chat/group/send`）を呼び出す。
- **成功時の結果**:
  - **不正値への Fail-Closed**: 未知の `protocol` 値は、タイムライン追記・メディア保存・LLM 呼び出し等の副作用を一切起こす前に拒否される（RPC では JSON-RPC **`-32602`** `EINVAL: INVALID_CONFERENCE_PROTOCOL`）。
  - **決定論的参加者解決（`B-4` 案 1 合意）**: ユーザー発話に有効な `@mention` が含まれる場合はその指定ペルソナ群、含まれない場合は Bot Home 全ペルソナが参加対象となる。
  - **`delphi` 指定時（`B-4` 案 1 合意）**:
    - **Stage 1（独立評価）**: 各参加ペルソナは、**当該ラウンドにおける他ペルソナの回答がプロンプトにも参照履歴にも一切含まれない隔離状態**で同一議題を評価する（最初の発言者に引きずられる同調バイアス・アンカリングを完全排除）。各独立評価発話は人間向け `chat:group` タイムラインと `_fm_agent_os/chat_event` にリアルタイム出力される。
    - **Stage 2（統合）**: 代表ペルソナ（`defaultResponderPersonaId` 指定があればそのペルソナ、なければ `'default'` または先頭参加者）が統合役（Synthesizer）となり、Stage 1 の全独立評価を受け取って一致点・対立点・推奨結論を統合発言として `chat:group` タイムラインと `_fm_agent_os/chat_event` に出力する。
  - **`debate` 指定時（`B-4` 案 1 合意）**:
    - 参加者数（1 名 / 2 名 / 3 名以上）に応じて **推進役（Proponent）・批判/リスク検証役（Opponent）・裁定/総括役（Adjudicator）** のロールが決定論的に割り当てられ、立論 → 反論・リスク指摘（`maxBotTurns` 範囲内で往復）→ 裁定結論の順で各発話がリアルタイムに `chat:group` タイムラインと `_fm_agent_os/chat_event` に出力される。
  - 全プロトコル共通で、Read-Only `/workspace` 安全隔離（ファイル書込・`sys_exec`・`sys_spawn`・`sys_mcp_call` 禁止）、`maxBotTurns`（`1..30`）ハード上限、協調キャンセル（`group_chat_cancel` / `interrupt: true`）、`VISION_NOT_SUPPORTED` スキップ保護、および `group_round_finished`（実行された `protocol` を含む）通知が一貫して動作する。

### 利用場面 ③：エージェント起点の小会議招集コマンド `conference_convene`（`exposureTier: discoverable`）

- **誰が**: Bot Mode Task Phase で動作中の Ring 2 `LeadAgent`（例: カンバンカード `card:*` を自律実装中の担当者ペルソナ、または 1:1 `chat:direct:*` セッションのペルソナ）（`B-2` 案 2 合意）。
- **事前状態**: `conference` サービスがマウントされており、呼び出し元セッションが Bot Mode Task Phase の Ring 2 通常／カンバン実装セッションである。
- **代表操作**:
  1. `LeadAgent` が Segment 0 の `[Available System Services]` 索引から `conference` サービスを見つけ、`sys_service_describe(service: "conference", command: "conference_convene")` でスキーマと例示を確認したうえで、`sys_service_call(service: "conference", command: "conference_convene", args: {"topic": "...", "participants": ["architect", "reviewer"], "protocol": "delphi", ...})` を呼び出す。
  2. 比較として、`chat:group` グループ議論セッション内、`conference:convene:*` 小会議参加セッション内、`sys_ask_persona` 相談セッション内、Mode A セッション、または Ring 3 子プロセス（`explorer` / `workspace_worker` 等）から `conference_convene` の参照・実行を試みる。
- **成功時の結果**:
  - 許可された Ring 2 セッションからの呼び出しでは、Ring 0 `SyscallGate` が `'svc:conference'` スコープの `CapRight.read` を検証し、呼び出し元の syscall クオータを **1 回だけ**消費して実行する。
  - 小会議は人間向けの `chat:group` タイムラインや呼び出し元自身のセッション履歴を一切汚染しない**隔離コンテキスト（`conference:convene:<id>`）**・完全 Read-Only `/workspace`・専用ミニ予算上限（参加者ターンあたりステップ／トークン上限および小会議全体の `maxBotTurns` 上限）のもとで指定プロトコル（既定 `'delphi'` または `'brainstorm'` / `'debate'`）を実行し、`ProviderExecutionQueue` デッドロックを起こすことなく各参加者の発言要約と最終統合／裁定結論を含む JSON 互換マップを返却する。
  - `chat:group`・`conference:*`・`consult:*`・Mode A・非 Task Phase・Ring 3 子プロセスからは `conference_convene` はスキーマ／`sys_service_list`／`sys_service_describe` に露出せず、直接 `sys_service_call` を叩いてもハンドラ到達前に Fail-Closed で拒否される（無限再帰招集の完全遮断）。

### 利用場面 ④：`conference` 非マウント構成（`--profile coding` / `--profile core` / `--disable-service conference`）でのクリーン分離運用

- **誰が**: 軽量コーディング構成（`--profile coding`: `kanban` + `shared_board` + `observer` のみ、`B-1` 案 1 合意）、最小構成（`--profile core`: Ring 1 0 件）、または個別無効化（`--disable-service conference`）を選択した運用者。
- **代表操作**:
  1. `agent_os_daemon.exe --profile coding`（または `--profile core` / `--disable-service conference`）で起動し、1:1 チャット（`session/prompt`、`_fm_agent_os/chat_history(mode: "single")`、`_fm_agent_os/chat_new_session(mode: "single")`）およびカンバン操作（`coding` 時）を実行する。
  2. クライアントから `_fm_agent_os/group_chat_send`・`_fm_agent_os/group_chat_cancel`、および `mode: "group"` 指定での `chat_history` / `chat_new_session` を呼び出す。またエージェントから `sys_service_call(service: "conference", command: "conference_convene", ...)` を試みる。
  3. `acp_kanban_app.exe --disable-service conference`（または `--profile coding`）で Web Workbench を起動し、`/api/state` 取得および 1:1 チャット操作を行う。また `acp_cli_client.exe --bot-home <dir> --profile coding` を起動して通常メッセージを送信する。
- **成功時の結果**:
  - 1:1 チャット（Mode A および Bot Mode `chat:direct:<personaId>`）、`chat_history(mode: "single")`（`isGroupActive: false`）、`chat_new_session(mode: "single")`、および Web Workbench `/api/state` スナップショット取得はエラーなく 100% 正常動作する。
  - `_fm_agent_os/group_chat_send` と `_fm_agent_os/group_chat_cancel` はルート未登録により JSON-RPC **`-32601 Method not found`** で Fail-Closed 拒否され、`chat_history(mode: "group")` と `chat_new_session(mode: "group")` も副作用ゼロで未マウントエラー（Fail-Closed）を返す。`conference_convene` も未マウントとして Stage 1 で Fail-Closed 拒否され、`--profile coding` の Segment 0 トークン数には `conference` 分が一切加算されない（`0 tok`）。
  - `acp_kanban_app` および `acp_cli_client` の双方で `--enable-service conference` / `--disable-service conference` が受理・順序保持転送され、CLI Bot Mode（`--persona` 未指定）で `conference` 非有効時は初期ターゲットが安全に 1:1（`@default`）へフォールバックして通常対話がそのまま行える。

---

## 2. 現行動作と変更後の対比

| 観点 | 現行（基準版 `28162b6`） | 変更後（本プラン完了時点） |
| :--- | :--- | :--- |
| パッケージ数 | 11 パッケージ | **12 パッケージ**（`packages/agent_conference` 新設） |
| コア固定 syscall 数 | `SyscallCatalog.coreEntries`: **45**（`kAcpSyscallCatalog`: **44**） | **45**（`kAcpSyscallCatalog`: **44**・不変） |
| Ring 0 (`packages/agent_kernel/`) | 変更なし | **差分 0 行（一切変更なし）** |
| AcpServer フル構成 RPC 数 | **60 ルート**（`group_chat_send/cancel` はコア常設） | **60 ルート**（`group_chat_send/cancel` を Ring 1 `conference` 登録へ移設） |
| グループ議論オーケストレータ配置 | `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart` ＋ `AgentPrompts` に直書き | **`packages/agent_conference`**（`ConferenceSystemService`）へ完全移設（コア `agent_runtime` から `lib/src/chat/` 撤去） |
| 利用可能な議論プロトコル | `U-01`（`@mention` ＋ ラウンドロビン `[PASS]`）の 1 種固定 | **3 種（`brainstorm`［既定・旧 `U-01` 互換］、`delphi`［他者回答非混入の独立評価→統合］、`debate`［立場別賛否議論→裁定］）** |
| 人間向けプロトコル選択導線 | なし | **ACP RPC `protocol` 引数 ＋ CLI `/use group [brainstorm\|delphi\|debate]` ＋ Web Workbench `#group-controls-bar` の `<select id="group-protocol">`** |
| エージェント向け LLM 公開コマンド | なし | **`discoverable` 1 件：`conference_convene`**（`direct: 0, discoverable: 1, hidden: 0`、Bot Mode Task Phase Ring 2 専用、隔離 `conference:convene:*`・Read-Only・ミニ予算・再帰防止付き） |
| 共有チャット RPC とデタッチ保護 | `ChatRpcHandlers` / `WorkspaceRpcHandlers` が `GroupChatOrchestrator` を直接参照 | `ChatRpcHandlers` は狭小デリゲート経由で疎結合化、`WorkspaceRpcHandlers` は `SystemService.hasActiveBotHomeJobs` ループに一本化 |
| `ServiceRegistry` コア予約プレフィックス | `{'chat:', 'consult:', 'default'}` | `{'chat:direct:', 'chat:main', 'consult:', 'default'}` へ精緻化し、`conference` が `{'chat:group', 'conference:'}` を正規に排他所有 |
| 起動プロファイル・許可サービス ID | `kKnownBuiltinServiceIds` ＆ `KanbanCliRunner._allowedServiceIds`: 4 種 | **`'conference'` を追加した 5 種**。`core = {}`、`coding = {'kanban', 'shared_board', 'observer'}`、`full = {'kanban', 'shared_board', 'observer', 'growth', 'conference'}`（既定） |
| `E3-1` / `E3-3` / `E3-4` / `E3-6` / `E3-7` | 11 パッケージ・4 Ring 1 相互非依存 | **12 パッケージ・5 Ring 1 相互 import 0 件・コア 5＋Workbench の `conference` / `GroupChatOrchestrator` シンボルゼロ・`ConferenceSystemService` Manifest & `conference_convene` 契約検査** |

---

## 3. 対象環境・範囲・省くもの

- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj` / 3 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）。
- **今回の範囲（In Scope）**:
  - `packages/agent_conference`（`serviceId: 'conference'`）新設と `GroupChatOrchestrator`・進行プロンプト・`group_chat_send` / `group_chat_cancel` RPC・デタッチ保護のコアからの完全分離。
  - `ServiceRegistry` セッション予約プレフィックス精緻化、`isGroupChatSession` Read-Only 隔離の `'conference:'` 対応、および `ChatRpcHandlers` 1:1 / Group 境界デリゲート化。
  - 3 議論プロトコル（既定 `brainstorm` 100% 互換 ＋ 新規 `delphi` ＋ 新規 `debate`）の実装（リアルタイムタイムライン出力・不正値 `-32602` Fail-Closed 含む）。
  - エージェント起点の `discoverable` コマンド `conference_convene` 実装（隔離 `conference:convene:*`・Read-Only・ミニ予算・再帰遮断・`ProviderExecutionQueue` 非デッドロック）。
  - ACP RPC・CLI（`/use group [brainstorm|delphi|debate]`、非マウント時 1:1 初期ターゲットフォールバック）・Pure-Wire Web Workbench（`KanbanCliRunner` `'conference'` 対応、`#group-controls-bar` `<select id="group-protocol">`、`mise run web:embed` 再生成）の一貫連携。
  - `ServiceProfile`（`core` / `coding` / `full`）および `--enable-service conference` / `--disable-service conference` 構成マトリクスと `context inspect` 診断。
  - Ring 0 差分 0 行・コア 45 syscall 不変・`E3-1`〜`E3-7` の 12 パッケージ拡張・3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 検証・As-Built 5 文書同期。
- **省くもの（Out of Scope / 後続移管）**:
  - 4 つ目以降の議論プロトコル（例: `structured_review` 固定ロールリレー、重み付き投票合議など）の追加。
  - 会議終了時の `shared_board` 自動 ADR 書き出しやカンバンカード自動起票などの他サービス自動連携ルール（将来の `scheduler` / Event Rule 領域）。
  - `agent_mcp_hub`（Step 2-2）や `Kernel & Runtime Hook V2`（Step 2-3）等の他ロードマップ項目。
  - 別 `.exe` 分割・稼働中ホットマウント／アンマウント。
