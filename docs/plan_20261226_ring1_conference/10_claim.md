# 10. 当初の要望・背景・課題（10_claim.md）

- **プラン**: `docs/plan_20261226_ring1_conference/`
- **プロセス区分**: `Full`（12 パッケージ目の新規ワークスペースパッケージ `packages/agent_conference` 新設、`agent_runtime` / `agent_acp` からの `GroupChatOrchestrator` 分離、1:1 とグループチャットの共有 RPC 境界整理、議論プロトコル 3 種 `brainstorm` / `delphi` / `debate` 拡張、エージェント起点の小会議招集 `conference_convene` 追加、および CLI プロファイル／Pure-Wire ワークベンチ UI 連携を伴うため）
- **参照ロードマップ・先行構想**:
  - [01_post_step4_review_and_conference_assessment.md](../plan_20261226_ring1_nextgen_services/01_post_step4_review_and_conference_assessment.md) §2, §3
  - [02_nextgen_ring1_service_catalog.md](../plan_20261226_ring1_nextgen_services/02_nextgen_ring1_service_catalog.md) §1, §2.2
  - [03_prioritization_and_roadmap_options.md](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) §1〜§4（Step 2-1）
  - [docs/service_architect.md](../service_architect.md)
- **基準ソース版**: Git `HEAD` `28162b6`（`28162b62b8d2da8427771afdbbd087007f4511e6` — Step 1〜4 ＋ CLI プロファイル転送修正完了時点・11 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC ルート）

---

## 1. 背景と当初の要望

### 1.1 利用者の依頼内容

Step 1〜4（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth` の Ring 1 分離、`SystemEventBus` Plane 3、汎用 `BackgroundJobEngine` Plane 4、3 段階 CLI プロファイル）が完了した現在、`agent_runtime` / `agent_acp` のコア層に未分離で残っている最後の大型業務・協調ポリシーが **`GroupChatOrchestrator`（1,058 行）** およびグループチャット進行関連コードである。

本プラン（**Generation 2 Step 2-1: `agent_conference`**）では、以下を達成することを目的とする：

1. **グループチャット進行基盤の Ring 1 System Service 分離（`packages/agent_conference`, `serviceId: 'conference'`）**:
   - `packages/agent_runtime` に置かれている `GroupChatOrchestrator`（`GroupChatEvent` / `GroupChatResult` 含む）およびグループ進行専用プロンプト（`buildGroupMentionTurnPrompt` / `buildGroupRoundRobinIntentPrompt`）、ならびに `packages/agent_acp` に直結されている `_fm_agent_os/group_chat_send`・`_fm_agent_os/group_chat_cancel`・`WorkspaceRpcHandlers` の個別デタッチガードを、12 パッケージ目の独立 Ring 1 パッケージ **`packages/agent_conference`** へ分離し、コアランタイムを単一アクター／プロセス実行機構へ純化する。
   - 1-exe 単一バイナリ配布（3 `.exe`）、**Ring 0（`packages/agent_kernel/`）差分 0 行**、**コア固定 45 syscall 不変**、他 Ring 1 サービスとの相互 import ゼロ（`E3-6`）、および Pure-Wire Web Workbench 境界（`E3-4`）を厳守する。
2. **交換可能な議論プロトコル（3 プロトコル：`brainstorm`, `delphi`, `debate`）と全経路での選択導線の導入**:
   - 既存の `U-01` ハイブリッド進行（`@mention` 連鎖 ＋ ラウンドロビン `[PASS]` 意図確認）を **`brainstorm`** プロトコルとして定義し、プロトコル未指定時の**既定プロトコル**として後方互換を 100% 維持する。
   - 新規プロトコルとして **`delphi`**（他ペルソナの当該ラウンド回答を見せない独立評価→代表統合で同調バイアスを排除）と **`debate`**（立場・役割を分けた賛否議論→裁定/総括）の 2 種を追加し、ACP RPC・CLI（`/use group [brainstorm|delphi|debate]` 等）・Pure-Wire Web Workbench（`#group-controls-bar` の `<select id="group-protocol">`）の全経路から計 **3 プロトコル** を利用可能にする。
3. **エージェント起点の小会議招集コマンド（`conference_convene`, `exposureTier: discoverable`）の同時導入**:
   - Bot Mode Task Phase の Ring 2 通常／カンバン実装セッションから、複数専門ペルソナによる短期 Read-Only 合議（`brainstorm` / `delphi` / `debate`）を隔離コンテキスト（`conference:convene:*`）・ミニ予算上限付きで招集し、構造化された結論サマリを取得できる `discoverable` コマンド `conference_convene`（1 件）を提供する。

---

## 2. 対象者・利用場面

| 対象者 | 主な利用場面 |
| :--- | :--- |
| **Bot Mode（`--bot-home`）利用者（Web Workbench / CLI）** | 複数専門ペルソナ（例: `default`, `architect`, `reviewer`, `security` 等）が揃った Bot Home において、自由議論・タスク整理には既定の `brainstorm`、バイアスのない設計選択肢評価・原因推定には `delphi`、トレードオフの賛否検証には `debate` を CLI または Web Workbench 上で切り替えて合議を行う。 |
| **Ring 2 `LeadAgent`（カンバンカード実装・1:1 タスク実行中）** | 1 対 1 の `sys_ask_persona` だけでは判断が分かれる設計トレードオフや不具合原因仮説に直面した際、`sys_service_describe(service: "conference", command: "conference_convene")` → `sys_service_call` を呼び出し、人間向け `chat:group` タイムラインを汚さずに隔離 Read-Only 小会議を招集して合議結論を受け取る。 |
| **CLI / デーモン運用者** | 1 本の `agent_os_daemon.exe` から、`--profile full`（全 5 サービス：`conference` 含む）、`--profile coding`（`kanban` + `shared_board` + `observer` のみ、`growth` / `conference` なし）、`--profile core`（0 件）、および `--enable-service conference` / `--disable-service conference` を切り替えて運用する。 |
| **FM Agent OS 開発者** | コア 5 パッケージおよび `agent_workbench`、ならびに他 4 Ring 1 サービス（`kanban`, `shared_board`, `observer`, `growth`）が `agent_conference` に一切依存しない構造を `E3-6` で自動保証し、`agent_runtime` のポリシー純化を完了させる。 |

---

## 3. 当初の課題と不確実性（基準 `28162b6` の実コード調査 `E3` で判明した事実）

### 3.1 現行コードで確認済みの事実（調査 A 完了・残り 0 件）

1. **`packages/agent_runtime` 内のグループチャット実装とコア隔離機構・同期相談機構の境界**:
   - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（1,058 行、`agent_runtime.dart` L14 で公開 export）:
     - `GroupChatEvent`（`message_appended`, `speaking_state`, `system_notice`）、`GroupChatResult`、`GroupChatOrchestrator`（`groupStreamContextId = 'chat:group'`, `defaultMaxBotTurns = 6`, `minMaxBotTurns = 1`, `maxAllowedBotTurns = 30`）を実装。
     - ゼロ副作用事前検証（`GROUP_CHAT_REQUIRES_BOT_HOME`, `INVALID_MAX_BOT_TURNS`, `EMPTY_MESSAGE`）、アクティブ議論重複防止（`ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE`）と `interrupt: true` 時のキャンセル待機、`InlineImageIngestor` + `FileMediaBlobStore` による EXIF 除去＆`chat:group` メディア事前原子保存（`[D-1713]`）、`@mention` 抽出とラウンドロビン順回転（`extractValidMentions`, `rotateParticipantsAfter`）、`suppressLeadingPassStream: !isMention` による `[PASS]` 無言収束（タイムライン書込 0・`botTurnCount` 非消費・`passCount` 加算）、`VISION_NOT_SUPPORTED` 時の未読画像インデックス保護（`lastCommittedImageIndexByPersona` を `lastSeenIndexByPersona` と分離）、上限／キャンセル／エラー時の日本語 `systemNotice` 記録を担う。
   - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`:
     - `buildGroupMentionTurnPrompt`（`extraGroupChatActionHints` 連結含む）と `buildGroupRoundRobinIntentPrompt` は `GroupChatOrchestrator` からのみ呼ばれる進行ポリシー固有プロンプトであり、`packages/agent_conference` へ移設可能である。
     - 一方、`isGroupChatSession` フラグおよび `groupChatExecutionPolicyNote` は、`SessionContextCompiler`・`VfsAclPolicy.build`（`/workspace` 完全 Read-Only 化＋他ペルソナ `MEMORY.md`/`journal` 遮断）・`SyscallCatalog.groupChatDeniedNames`（ファイル変更・`sys_exec`・`sys_spawn`・`sys_mcp_call`・構造化停止の禁止）・`ServiceSessionCompilationContext`（`kanban` / `shared_board` からの `extraGroupChatActionHints` 疎結合寄与）を束ねる**コア側の汎用マルチペルソナ議論セッション安全隔離機構**として機能している。
     - **重要な注意点**: 現在 `ActorSessionManager.openOrRestoreSession`（`actor_session_manager.dart` L389）、`SessionSnapshotMapper`（`session_snapshot_mapper.dart` L165）、`ChatWorkspaceRebindService`（`chat_workspace_rebind_service.dart` L387）では `final isGroupChat = sessionKey.contextId == 'chat:group';` のみで判定している。`delphi` 等の独立評価や `conference_convene` で `'conference:'` プレフィックスの隔離セッションキーを使う場合にも同じ Read-Only 安全隔離（および必要に応じた `extraGroupChatActionHints` 制御）が確実に適用されるよう整理が必要である。
   - `packages/agent_runtime/lib/src/persona/persona_consult_runner.dart`（`PersonaConsultRunner` — `conference_convene` の非デッドロック根拠）:
     - `ProviderExecutionQueue` のリースは ReAct ターン全体ではなく**個々の LLM 推論ステップ単位**（`QueuedLlmDriver`）で取得・解放されるため、親 `LeadAgent` が `SyscallGate` で `sys_service_call("conference", "conference_convene", ...)` ハンドラに入った時点では親の LLM リースは既に解放済みである。
     - したがって、`conference_convene` が呼び出し元セッションキー（`card:*` や `chat:direct:*`）や人間用 `chat:group` ロックとは独立した一時・隔離コンテキスト `conference:convene:*` を用い、かつ `conference:convene:*` 内での `svc:conference` 権限非付与・`sys_ask_persona` 禁止により再帰招集を遮断すれば、`ProviderExecutionQueue` でもセッションミューテックスでもデッドロックは発生しない。
   - `packages/agent_runtime/lib/src/services/service_registry.dart`:
     - `_reservedSessionKeyPrefixes` が現在 `{'chat:', 'consult:', 'default'}` となっており、双方向前方一致検査により Ring 1 サービスが `'chat:group'` を `ownedSessionKeyPrefixes` に宣言すると `OWNED_PREFIX_COLLISION` となる。1:1 チャットが実際に使う `'chat:direct:'` およびレガシー互換 `'chat:main'` へコア予約を精緻化することで、1:1 コア保護を損なわずに `agent_conference` が `{'chat:group', 'conference:'}` を正規に排他所有できる。
   - `packages/agent_runtime/lib/src/services/system_service.dart`:
     - `ServiceHostExtensions` には既に `TaskBoundRpcDelegate`（`kanban` 非マウント時のコア RPC 委譲パターン）が確立されている。同型の軽量 `GroupChatRpcDelegate`（仮称）を追加すれば、コアの `ChatRpcHandlers` が `agent_conference` を一切 import せずに `mode: 'group'` と `isGroupActive` を安全に委譲できる。

2. **`packages/agent_acp` サーバー・RPC・デタッチガード・プロファイルの現状**:
   - `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`:
     - `_fm_agent_os/group_chat_send` と `_fm_agent_os/group_chat_cancel` は 100% グループ議論専用であり、`ConferenceSystemService.registerRpcRoutes` へそのまま移設できる（非マウント時は自動的に `-32601 Method not found` で Fail-Closed、フル構成時の総 RPC ルート数は **60 ルート**を維持）。
     - `_fm_agent_os/chat_history` と `_fm_agent_os/chat_new_session` は `mode: 'single' | 'group'` を単一 RPC で扱っており、`chat_history(mode: 'single')` の応答にも `'isGroupActive'` が含まれる。`conference` 非マウント時は `mode: 'single'` で `isGroupActive: false` を返し、`mode: 'group'` 要求は明確な未マウントエラー（`-32602 EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED` 等）で副作用ゼロ Fail-Closed させる。
   - `packages/agent_acp/lib/src/server/workspace_rpc_handlers.dart`:
     - `host.groupChatOrchestrator.isDiscussionActive(previousHome)` の個別ハードコードを `ConferenceSystemService.hasActiveBotHomeJobs` へ統合することで、個別分岐および `AcpRuntimeContainer`・`AcpServer`・`AcpRuntimeServicesHost`・`AcpNotificationBroadcaster` 上の `GroupChatOrchestrator` / `GroupChatEvent` 参照を全撤去できる。
   - `packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart`:
     - `GroupChatOrchestrator.groupStreamContextId`（`'chat:group'`）参照を `agent_drivers` の `ChatTimelineStore` 定数へ寄せることで `GroupChatOrchestrator` 参照を除去できる。
   - `packages/agent_acp/lib/src/server/service_profile_resolver.dart` ＆ `context_inspect_subcommand.dart`:
     - `kKnownBuiltinServiceIds` に `'conference'` を追加（5 種化）し、`AcpServer` と `ContextInspectSubcommand` の双方でマウント配線する。

3. **CLI クライアント（`packages/agent_acp/lib/src/cli/`）の現状**:
   - `AcpCliRunner`（`acp_cli_runner.dart` L610-613）は、Bot Mode（`--bot-home` 指定かつ `--persona` 未指定）の起動時、初期ターゲットを `CliTargetKind.group` に設定している（同時に `'default'` ペルソナの 1:1 セッションも開いて保持している）。`--profile coding`（`B-1` 案 1 により `conference` 非含有）・`--profile core`・`--disable-service conference` 等で `conference` が非有効のときは、初期ターゲットを 1:1（`@default`）へ自動フォールバックさせることで起動直後の通常対話が `-32601` で破綻するのを防げる。
   - `CliBotPersonaWorkspaceCommands.handleUse`（`/use`）と `CliTurnExecutor.executeGroupChatTurn` を拡張することで、`/use group [brainstorm|delphi|debate]` によるプロトコル切替・現在プロトコル表示・`group_chat_send` への `protocol` 送信を一貫提供できる。

4. **Pure-Wire Web Workbench（`packages/agent_workbench`）および `agent_wire` の現状**:
   - **`kanban_cli_runner.dart` の許可サービス ID リスト**: `packages/agent_workbench/lib/src/kanban_cli_runner.dart` L40 の `_allowedServiceIds` は Pure-Wire 制約（`E3-4`）のため 4 ID を独自保持しており、`'conference'` 追加とヘルプ文言更新が必須である。
   - `BridgeSnapshotBuilder.getState()`（`/api/state`）はグループ RPC を呼ばないため、`conference` 非マウント（`--profile coding` 等）でも初期スナップショット取得は破綻しない。
   - Web UI の `#group-controls-bar`（`packages/agent_workbench/web/index.html`、`web/js/04_pane_center_chat.js`）に `<select id="group-protocol">`（`brainstorm` / `delphi` / `debate`）を追加し、`/api/chat/group/send` → `BridgeChatWorkspaceRpcClient.sendGroupChat` → `_fm_agent_os/group_chat_send` へ `protocol` を転送したうえで `mise run web:embed` により `kanban_ui_assets.dart` を再生成する。

5. **アーキテクチャ純粋性検査（`stage3_architecture_and_purity_test.dart`）と既存 cheatsheet 適用性**:
   - `E3-1`（11→12 パッケージ）、`E3-3`（`stdout` 直接参照ゼロに `agent_conference` 追加）、`E3-4`（`agent_workbench` のエンジン／全 5 Ring 1 非依存）、`E3-6`（コア 5＋Workbench の全 5 Ring 1 非依存・旧 `agent_runtime/lib/src/chat` 撤去・5 Ring 1 サービス相互 import 0 件）、`E3-7`（`ConferenceSystemService` Manifest 契約・`discoverable` 1 コマンド `conference_convene` スキーマ／例示／JSON ラウンドトリップ）の拡張対象がすべて明確である。
   - **新規外部技術調査（`fm-dev-cheatsheet`）の要否判定**: **不要**（既存の `docs/cheatsheet/` 資産と基準版 `28162b6` の実コード調査のみで設計確定可能）。

---

## 4. 解決済み判断事項記録（`B-1`〜`B-5` 全件利用者合意済み・未決 `B` = 0 件）

初回要求整理（`PT-01`）で抽出した判断カード `B-1`〜`B-5` について、利用者から以下のとおり確定回答を受領し、[20_app_requirement.md](./20_app_requirement.md) および [30_requirement.md](./30_requirement.md) の全 REQ（`REQ-01`〜`REQ-09`）へ反映済みである。

### 解決済み判断 `B-1`: `--profile coding` の既定マウントサービス集合（**採用：案 1**）

- **検討した選択肢**:
  - **案 1（採用）**: `ServiceProfile.full` のみに `'conference'` を含める（`core = {}`, `coding = {'kanban', 'shared_board', 'observer'}` 維持, `full = {'kanban', 'shared_board', 'observer', 'growth', 'conference'}`）。
  - 案 2（不採用）: `coding` と `full` の双方に `'conference'` を含める。
- **採用理由と影響**:
  - 先行構想メモ [03 §1](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) のディストリビューション設計および現行 `coding`（「軽量単一／カンバン開発構成・追加トークン増分なし」）の既存テスト期待値を維持できる。必要時は `--profile coding --enable-service conference` で個別有効化でき、`--profile coding` 単体での CLI Bot Mode 起動時は初期ターゲットを 1:1（`@default`）へ安全フォールバックする。

### 解決済み判断 `B-2`: エージェント向け小会議招集コマンド `conference_convene` の有無（**採用：案 2**）

- **検討した選択肢**:
  - 案 1（不採用）: `hidden`（LLM 公開ツール 0 件）とし人間起点のみに限定する。
  - **案 2（採用）**: **`discoverable` コマンド `conference_convene`（1 件）を今回同時実装する**（`REQ-06` を **`今回実装`** に確定）。
- **確定仕様と影響**:
  - `exposureTier: discoverable`（`direct: 0, discoverable: 1, hidden: 0`）、`effect: read`、`requiredRight: CapRight.read`（スコープ `'svc:conference'`）。Segment 0 にはフラットツールスキーマを展開せず `[Available System Services]` 索引 1 行のみを追加する。
  - Bot Mode Task Phase の Ring 2 通常／カンバン実装セッションのみに公開・権限付与し、`chat:group` セッション・`conference:*` セッション・`sys_ask_persona` 相談セッション・非 Task Phase・Mode A・Ring 3 子プロセスでは非公開かつ実行時も Fail-Closed 拒否（再帰招集完全防止）。
  - 人間向け `chat:group` タイムラインを汚染しない隔離コンテキスト `conference:convene:*`・Read-Only `/workspace`・専用ミニ予算上限内で指定プロトコル（`brainstorm` / `delphi` / `debate`）を実行し、`ProviderExecutionQueue` デッドロックゼロで構造化合議サマリを返す。

### 解決済み判断 `B-3`: CLI および Web Workbench UI のプロトコル選択導線（**採用：案 1**）

- **検討した選択肢**:
  - **案 1（採用）**: **ACP RPC ＋ CLI ＋ Pure-Wire Web Workbench UI（`#group-controls-bar`）の全経路で 3 プロトコルを選択可能にする**。
  - 案 2（不採用）: RPC ＋ CLI のみ対応。
  - 案 3（不採用）: RPC パラメータのみ対応。
- **確定仕様と影響**:
  - ACP RPC `_fm_agent_os/group_chat_send` の任意引数 `protocol`（既定 `'brainstorm'`）、CLI `/use group [brainstorm|delphi|debate]` による切替・現在値表示、および Web Workbench `#group-controls-bar` の `<select id="group-protocol">` → `/api/chat/group/send` → `BridgeChatWorkspaceRpcClient.sendGroupChat` 転送＋`mise run web:embed` 再生成まで一貫実装する。

### 解決済み判断 `B-4`: `delphi` / `debate` の進行・役割割当・タイムライン出力方式（**採用：案 1**）

- **検討した選択肢**:
  - **案 1（採用）**: **既存パラメータのみで決定論的に動作 ＋ `delphi` Stage 1 他者回答完全非混入 ＋ 人間起点 `chat:group` での全発話リアルタイムタイムライン＆`chat_event` 出力**。
  - 案 2（不採用）: `delphi` 個別意見のタイムライン非表示または `debate` 明示ロール指定必須化。
- **確定仕様と影響**:
  - 参加対象はユーザー発話に `@mention` があればその指定ペルソナ群、なければ Bot Home 全ペルソナとする。
  - `delphi`: Stage 1 で各参加者に当該ラウンドの他者回答を一切含めない独立評価を実行させ、Stage 2 で代表（`defaultResponderPersonaId` または `'default'`／先頭参加者）が全独立意見を統合する。人間起点グループチャットでは独立意見・統合結論ともリアルタイムに `chat:group` タイムラインと `_fm_agent_os/chat_event` へ出力する。
  - `debate`: 参加者数（1 名 / 2 名 / 3 名以上）に応じて推進（Proponent）・批判/リスク検証（Opponent）・裁定/総括（Adjudicator）ロールを決定論的に割り当て、立論→反論（`maxBotTurns` 内）→裁定結論をリアルタイムに `chat:group` タイムラインと `_fm_agent_os/chat_event` へ出力する。

### 解決済み判断 `B-5`: 確認の重さ（合格に必須な確認の上限）・対象外・Evidence class（**採用：案 1**）

- **検討した選択肢**:
  - **案 1（採用）**: **Step 4 先例準拠 — 決定論的モック LLM による 3 プロトコル＆`conference_convene` 自動検証（`delphi` 他者回答非混入の厳密検証含む）＋ 12 パッケージ `mise run check` ＋ Ring 0 差分 0 行・45 syscall・`E3-1`〜`E3-7` ＋ 3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 実観測（`E1` / `E2` / `E3` のみで完結、`EX` 不要）**。
  - 案 2（不採用）: 実機 `local-ollama` 稼働を合格必須ゲートに含める。
- **確定仕様と影響**:
  - 外部 API / ローカル LLM サーバー稼働状態に依存せず、本環境で 100% 再現可能な `E1` / `E2` / `E3` 証跡のみで全 REQ（`REQ-01`〜`REQ-09`）の合否を確定する（実機 LLM による主観的議論品質評価・実ブラウザ目視確認・非 Windows OS 検証は対象外）。

### 残存未決事項
- 未決の調査事項（`A`）および利用者判断事項（`B`）はともに **0 件（すべて解決済み）**。次工程の `fm-dev-architect`（`40_specification.md`）へ直ちに進める状態である。
