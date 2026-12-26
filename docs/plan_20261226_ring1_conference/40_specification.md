# 40. 実装仕様書 — 全体構造・マップ（40_specification.md）

- **プラン**: `docs/plan_20261226_ring1_conference/`
- **プロセス区分**: `Full`
- **基準ソース版**: Git `HEAD` `28162b6`（`28162b62b8d2da8427771afdbbd087007f4511e6` — 11 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC）
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`〜`REQ-09`（全 9 件 `今回実装` 確定・未決事項 0 件）
- **設計項目 ID 範囲**: `[D-2701]`〜`[D-2714]`（過去プラン `D-22xx`〜`D-26xx` と重複ゼロを機械検索で確認済み）
- **関連文書**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [docs/service_architect.md](../service_architect.md)

---

## 1. 分割設計書マップ

本書は 12 パッケージ全体構造・設計項目 ID マップ・一元規約（競合優先順位・副作用境界・状態失効）・機械検索に基づく変更／新規／削除ファイル総一覧・主要採用理由を定め、各設計項目の定義（行頭 `D-27xx:`）と受入確認手順は以下の 3 本へ分割する。

| 文書 | 担当 REQ | 定義する設計項目 ID | 主な内容 |
| :--- | :--- | :--- | :--- |
| [42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) | `REQ-01`, `REQ-02` | `[D-2701]`〜`[D-2705]` | コア（`agent_runtime` / `agent_acp`）からの `GroupChatOrchestrator`・グループ専用プロンプト撤去と全影響テスト移設マップ、`ServiceRegistry` 予約プレフィックス精緻化、`SessionKey.isGroupChatContextId`（`'chat:group'` / `'conference:'`）Read-Only 隔離＆`sys_ask_persona` 遮断、`GroupChatRpcDelegate` 共有 RPC 委譲と `hasActiveBotHomeJobs` 一本化、`packages/agent_conference`（`ConferenceSystemService`）新設・`PersonaUsageGuard`・`brainstorm` 100% 互換 |
| [42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) | `REQ-03`, `REQ-06` | `[D-2706]`〜`[D-2709]` | `ConferenceProtocol`（`brainstorm` / `delphi` / `debate`）と不正値 `-32602` ゼロ副作用拒否、`delphi`（`preRoundTranscript` による Stage 1 他者回答完全非混入＋`chat:group` リアルタイム出力両立・Stage 2 統合・未読画像インデックス整合・境界縮退）、`debate`（1/2/3/4+ 名ロール割当・`maxBotTurns` 予算配分）、`discoverable` コマンド `conference_convene`（3 層再帰遮断・`deriveIsolatedReadOnlyChildConfig`・隔離 `conference:convene:*`・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック） |
| [42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) | `REQ-04`, `REQ-05`, `REQ-07`, `REQ-08`, `REQ-09` | `[D-2710]`〜`[D-2714]` | ACP RPC `protocol` 対応＆非マウント時 `-32601` / `CONFERENCE_SERVICE_NOT_MOUNTED`、CLI `/use group [brainstorm\|delphi\|debate]`＆非有効時 `@default` 初期ターゲットフォールバック、Pure-Wire `agent_workbench`（`KanbanCliRunner` `'conference'` 追加・`#group-protocol` `<select>`・`web:embed`）、3 段階プロファイル（`core` / `coding` / `full`）と `context inspect` トークン診断、Ring 0 差分 0 行・45 syscall・`E3-1`〜`E3-7` 12 pkg 拡張・3 `.exe` クリーン `PATH` 検証・As-Built 5 文書同期 |

---

## 2. 全体アーキテクチャ（12 パッケージ構成・5 Ring 1 相互非依存）

```mermaid
flowchart TD
  subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ・Conference シンボルゼロ）"]
    wire["agent_wire<br/>(AcpMethods / AcpNotifications 定数)"]
    kernel["agent_kernel (Ring 0 TCB)<br/>差分 0 行厳守・45 syscall 固定"]
    domain["agent_domain<br/>SessionKey.isGroupChatContextId"]
    drivers["agent_drivers<br/>ChatTimelineStore (groupStreamContextId)"]
    runtime["agent_runtime<br/>ActorSessionManager / GroupChatRpcDelegate<br/>deriveIsolatedReadOnlyChildConfig / SystemEventBus"]
  end

  subgraph Ring1["Ring 1 System Services（5 サービス・横の相互 import 0 件・E3-6 強制）"]
    kanban["agent_kanban<br/>extraGroupChatActionHints 寄与"]
    sboard["agent_shared_board<br/>extraGroupChatActionHints 寄与"]
    observer["agent_observer (hidden / 0 cmd)<br/>* 購読 (conference.* 含む)"]
    growth["agent_growth (hidden / 0 cmd)<br/>kernel.session.* 購読"]
    conf["agent_conference (新規・discoverable 1 cmd)<br/>ConferenceSystemService / 3 プロトコル<br/>group_chat_send/cancel RPC・chat_event<br/>conference_convene (conference:convene:*)"]
  end

  subgraph Root["Composition Root (1-exe)"]
    acp["agent_acp<br/>AcpServer / ContextInspectSubcommand<br/>ServiceProfile (core / coding / full)<br/>CLI (/use group [protocol])"]
  end

  workbench["agent_workbench<br/>(Pure-Wire・agent_wire のみ依存・#group-protocol)"]

  kernel --> wire
  domain --> kernel
  drivers --> domain
  drivers --> kernel
  drivers --> wire
  runtime --> drivers
  runtime --> domain
  runtime --> kernel

  kanban --> runtime
  sboard --> runtime
  observer --> runtime
  growth --> runtime
  conf --> runtime

  acp --> runtime
  acp --> kanban
  acp --> sboard
  acp --> observer
  acp --> growth
  acp --> conf
  workbench --> wire
```

---

## 3. 設計項目 ID と `REQ` の対応表

| 設計ID | 概要 | 対応 REQ | 定義文書 |
| :--- | :--- | :--- | :--- |
| `[D-2701]` | コア（`agent_runtime` / `agent_acp`）からのグループ進行実装・固有プロンプト完全撤去と機械検索に基づく影響テスト移設・追従マップ | `REQ-01`, `REQ-07` | `42_spec_core_decoupling_and_conference_service.md` |
| `[D-2702]` | `ServiceRegistry` 予約プレフィックス精緻化（`'chat:direct:'` / `'chat:main'`）と `SessionKey.isGroupChatContextId`（`'chat:group'` / `'conference:'`）Read-Only 隔離・`sys_ask_persona` 遮断 | `REQ-01`, `REQ-06` | `42_spec_core_decoupling_and_conference_service.md` |
| `[D-2703]` | `GroupChatRpcDelegate` 狭小委譲契約・`ChatRpcHandlers` 1:1/Group 境界・`WorkspaceRpcHandlers` `hasActiveBotHomeJobs` デタッチ保護一本化 | `REQ-01`, `REQ-04` | `42_spec_core_decoupling_and_conference_service.md` |
| `[D-2704]` | `packages/agent_conference`（12 パッケージ目）新設・`ConferenceSystemService` Manifest・Host ファサード・`PersonaUsageGuard`・`conference.round.*` イベント配信 | `REQ-02` | `42_spec_core_decoupling_and_conference_service.md` |
| `[D-2705]` | 既定プロトコル `brainstorm`（旧 `U-01`）100% 後方互換・`extraGroupChatActionHints` 疎結合合成・画像添付＆`VISION_NOT_SUPPORTED` 未読画像保護 | `REQ-02` | `42_spec_core_decoupling_and_conference_service.md` |
| `[D-2706]` | `ConferenceProtocol` 共通検証（不正値 `-32602` Fail-Closed・参加者／代表解決）と `delphi` プロトコル（Stage 1 他者回答完全非混入＋リアルタイム出力両立・Stage 2 統合・境界縮退） | `REQ-03` | `42_spec_protocols_and_convene.md` |
| `[D-2707]` | `debate` プロトコル（1/2/3/4+ 名の決定論的 Proponent / Opponent / Adjudicator 割当・`maxBotTurns` ターン配分・縮退境界） | `REQ-03` | `42_spec_protocols_and_convene.md` |
| `[D-2708]` | `discoverable` コマンド `conference_convene` Manifest・JSON Schema・`example`・3 層 Fail-Closed 再帰／権限外遮断 | `REQ-06` | `42_spec_protocols_and_convene.md` |
| `[D-2709]` | `KernelBootstrap.deriveIsolatedReadOnlyChildConfig` と `ConferenceConveneRunner`（隔離 `conference:convene:*`・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック・JSON 応答） | `REQ-01`, `REQ-06` | `42_spec_protocols_and_convene.md` |
| `[D-2710]` | ACP RPC `_fm_agent_os/group_chat_send` `protocol` 契約・非マウント時 `-32601` / `-32602` Fail-Closed・`AcpServer` ＆ `ContextInspectSubcommand` 配線 | `REQ-02`, `REQ-04`, `REQ-05` | `42_spec_rpc_cli_workbench_and_purity.md` |
| `[D-2711]` | CLI `/use group [brainstorm\|delphi\|debate]` プロトコル切替・表示互換・`conference` 非有効時の初期ターゲット `@default` 自動フォールバック | `REQ-04` | `42_spec_rpc_cli_workbench_and_purity.md` |
| `[D-2712]` | Pure-Wire `agent_workbench`（`KanbanCliRunner` `'conference'` 追加・`/api/chat/group/send` `protocol` 転送・`#group-protocol` UI・`mise run web:embed`） | `REQ-04` | `42_spec_rpc_cli_workbench_and_purity.md` |
| `[D-2713]` | 3 段階 `ServiceProfile`（`core` / `coding` / `full`・`B-1` 案 1）と `--enable/disable-service conference` 構成マトリクス・`context inspect` Segment 0 診断 | `REQ-05` | `42_spec_rpc_cli_workbench_and_purity.md` |
| `[D-2714]` | Ring 0 差分 0 行・45 syscall 不変・`E3-1`/`E3-3`/`E3-4`/`E3-6`/`E3-7` 12 パッケージ拡張・3 AOT `.exe` 再ビルド＆クリーン `PATH` 検証・As-Built 5 文書同期 | `REQ-07`, `REQ-08`, `REQ-09` | `42_spec_rpc_cli_workbench_and_purity.md` |

---

## 4. 競合優先順位・副作用境界・状態失効の一元規約

| 規約 | 内容 |
| :--- | :--- |
| **サービスマウント優先順位** | `AcpServerConfig.services != null` ＞ `config.enabledServiceIds != null`（CLI `--profile`＋左から右後勝ちの `--enable-service` / `--disable-service` / `--no-kanban`、かつ `enableKanban: false` なら `'kanban'` 除外）＞ 既定（`enableKanban` に応じた `'kanban'`＋`'shared_board'`＋`'observer'`＋`'growth'`＋`'conference'`＋`extraServices`）。未知プロファイル・未知 ID・欠落値は `exitCode = 64`。 |
| **プロトコル解決優先順位** | 1) 人間向け `_fm_agent_os/group_chat_send`: 明示 `params['protocol']` ＞ 既定 `'brainstorm'`（CLI では `CliSessionState.groupProtocol`［初期 `'brainstorm'`、`/use group <protocol>` で更新］、Web UI では `<select id="group-protocol">` 選択値）。<br/>2) エージェント向け `conference_convene`: 明示 `args['protocol']` ＞ 既定 `'delphi'`。<br/>3) いずれも `null`/未指定以外の非文字列・空文字・未知値は副作用ゼロで `EINVAL: INVALID_CONFERENCE_PROTOCOL`（RPC では `-32602`）。 |
| **参加者・代表役解決優先順位** | 1) 参加者集合: `conference_convene` の明示 `participants`（出現順・重複除去）＞ ユーザー発話／`topic` 内の有効 `@mention`（出現順・重複除去）＞ Bot Home 全ペルソナ（`['default', ...sortedProfiles]`）。<br/>2) 代表（Synthesizer / Adjudicator / 初期話者）: 明示 `defaultResponderPersonaId`（Bot Home 実在時）＞ `'default'`（参加者集合に含まれる場合）＞ 先頭参加者 `participants.first`（`brainstorm` で `@mention` 未指定時は従来どおり明示 `defaultResponderPersonaId` 実在時 ＞ `'default'`）。 |
| **副作用の許容境界** | 1) **ゼロ副作用事前検証**: Bot Home 存在、`protocol` 妥当性、`maxBotTurns` 範囲（`chat:group` は `1..30`、`conference_convene` は `1..12`）、非空メッセージ／画像、`participants` 実在性、重複アクティブ確認（`interrupt: false` 時 `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE`）、および添付画像の検証・EXIF 除去・`chat:group` メディア保存が**すべて成功した後**にのみ、アクティブ登録・`ChatTimelineStore.append`・`_fm_agent_os/chat_event` 送出・セッション起動を行う。<br/>2) **`conference_convene` 完全無汚染**: `chat:group` タイムライン書込 0 件・`_fm_agent_os/chat_event` 送出 0 件・`.agent_os/sessions/` スナップショット書込 0 件・`GrowthCoordinator` 蒸留発火 0 件。<br/>3) **ロック階層（`E3-2`）と LLM キュー**: `JjRepositoryLockRegistry` 保持中に `ProviderExecutionQueue` / LLM 推論を待機しない。`conference_convene` 実行中は親の LLM リースが解放済みであり、参加ターンが 1 スロットずつ順次取得・解放するため単一スロット `ProviderExecutionQueue` でもデッドロックしない。 |
| **状態失効条件と失効後動作** | 1) **`interrupt: true` 新規送信 / `group_chat_cancel`**: アクティブ `chat:group` ラウンドの `CancellationTokenSource` と実行中セッションターンを即時キャンセルし、`interrupt: true` 時は前ラウンドの `finally` 完了（`speaking_state: idle` 送出・ロック解放）を `await` してから新ラウンドを開始する。<br/>2) **`VISION_NOT_SUPPORTED` / `[PASS]` ロールバック**: `lastSeenIndexByPersona` のみ進め、`lastCommittedImageIndexByPersona` は更新しない（未読画像を次回／他話者から失効させない）。<br/>3) **`chat_new_session(mode: 'group')`**: アクティブ議論中は `ECONFLICT` 拒否。アイドル時は全ペルソナの `chat:group` セッション退避・スナップショット削除・タイムライン削除・`onGroupChatSessionReset` を実行する。<br/>4) **Bot Home デタッチ / ペルソナ削除 / `dispose()`**: アクティブ `chat:group` または `conference_convene` 実行中は `hasActiveBotHomeJobs` が `BOT_JOBS_ACTIVE` でデタッチを拒否し、`PersonaUsageGuard` が参加中ペルソナの削除を `PERSONA_IN_USE` で拒否する。`AcpServer.dispose()` 時は Ring 1 逆順 `ConferenceSystemService.dispose()` で全アクティブ合議を協調キャンセルし一時 `KernelBootstrap` を解放する。 |

---

## 5. 変更・新規・削除ファイル総一覧（機械検索棚卸し済み）

基準版 `28162b6` に対し `git grep` で全パッケージの `lib/`・`bin/`・`web/`・`test/` を検索し確定した全対象ファイルは以下のとおり。

### 5.1 新規作成（`packages/agent_conference` ほか）
- `packages/agent_conference/pubspec.yaml`（`[D-2704]`：コア `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `path` のみ依存、他 4 Ring 1 依存ゼロ）
- `packages/agent_conference/lib/agent_conference.dart`（公開バレル）
- `packages/agent_conference/lib/src/conference_system_service.dart`（`[D-2704]`：`ConferenceSystemService`）
- `packages/agent_conference/lib/src/conference_protocol.dart`（`[D-2706]`：`ConferenceProtocol`, `DebateRole`, `ConferenceConveneBudget`）
- `packages/agent_conference/lib/src/group_chat_models.dart`（`[D-2705]`：`GroupChatEvent`, `GroupChatResult`［`protocol` 追加］）
- `packages/agent_conference/lib/src/group_chat_orchestrator.dart`（`[D-2705]`, `[D-2706]`, `[D-2707]`：`brainstorm` / `delphi` / `debate` 3 プロトコル対応 `GroupChatOrchestrator`）
- `packages/agent_conference/lib/src/convene/conference_convene_runner.dart`（`[D-2709]`：隔離 Read-Only `ConferenceConveneRunner`）
- `packages/agent_conference/lib/src/syscalls/conference_command_specs.dart`（`[D-2708]`：`conference_convene` `ServiceCommandSpec`）
- `packages/agent_conference/lib/src/prompts/conference_prompts.dart`（`[D-2701]`, `[D-2706]`, `[D-2707]`：旧 `AgentPrompts.buildGroup*` 移設＋`delphi` / `debate` / `convene` プロンプト）
- `packages/agent_conference/lib/src/rpc/conference_rpc_handlers.dart`（`[D-2710]`：`_fm_agent_os/group_chat_send`, `_fm_agent_os/group_chat_cancel`）
- `packages/agent_conference/test/brainstorm_orchestrator_test.dart`（`group_chat_and_rebind_test.dart` L499-739 から移設＋`extraGroupChatActionHints` 検証）
- `packages/agent_conference/test/group_chat_image_and_mixed_vision_test.dart`（`agent_runtime/test/` から完全移設）
- `packages/agent_conference/test/delphi_and_debate_protocols_test.dart`（`REQ-03`：`delphi` 他者回答 0 件厳密検証・Stage 2 統合・`debate` 1/2/3/4+ 名ロール割当・境界値・不正 `protocol`）
- `packages/agent_conference/test/conference_convene_and_service_test.dart`（`REQ-02`, `REQ-06`：Manifest・`PersonaUsageGuard`・`hasActiveBotHomeJobs`・`conference_convene` 3 プロトコル・3 層再帰拒否・単一スロット `ProviderExecutionQueue` 非デッドロック・Quota 単一消費）
- `packages/agent_acp/test/conference_service_integration_test.dart`（`REQ-04`, `REQ-05`, `REQ-06`：マウント／非マウント RPC・CLI `/use group <protocol>`・CLI `@default` 初期フォールバック・`sys_service_describe/call` 往復）
- `packages/agent_workbench/test/conference_protocol_and_unmounted_workbench_test.dart`（`REQ-04`：`/api/chat/group/send` `protocol` 転送＆不正値拒否・非マウント時 `/api/state` 正常成立）

### 5.2 削除（`agent_conference` へ移設）
- `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（`lib/src/chat/` ディレクトリごと完全削除、`E3-6` Check 2 検査対象）
- `packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`（`packages/agent_conference/test/` へ完全移設）

### 5.3 既存編集（実装・テスト・ビルド・文書）
- **`packages/agent_domain`**:
  - `lib/src/session_key.dart`（`[D-2702]`：`SessionKey.isGroupChatContextId` / `isGroupChatContext` 追加）
  - `test/session_key_context_dir_test.dart`（`'chat:group'` / `'conference:*'` 判定テスト追加）
- **`packages/agent_drivers`**:
  - `lib/src/session/chat_timeline_store.dart`（`[D-2702]`：`groupStreamContextId = 'chat:group'` 定数公開、`resolveStreamContextId` に `conference:` 除外追加）
  - `test/renewal_stores_and_browser_test.dart`（`conference:*` 非チャット隔離テスト追加）
- **`packages/agent_runtime`**:
  - `lib/agent_runtime.dart`（`group_chat_orchestrator.dart` export 削除）
  - `lib/src/prompts/agent_prompts.dart`（`[D-2701]`：`buildGroupMentionTurnPrompt` / `buildGroupRoundRobinIntentPrompt` 削除、`groupChatExecutionPolicyNote` は維持）
  - `lib/src/services/service_registry.dart`（`[D-2702]`：`_reservedSessionKeyPrefixes` 精緻化、`_BoundServiceCommandResolver` の `isConsultSession` / `isGroupChatSession` 伝播）
  - `lib/src/services/system_service.dart`（`[D-2703]`：`GroupChatRpcDelegate`、`ServiceHostExtensions.registerGroupChatRpcDelegate` 追加）
  - `lib/src/actor_session_manager.dart`, `lib/src/session/session_snapshot_mapper.dart`, `lib/src/session/chat_workspace_rebind_service.dart`（`[D-2702]`：`isGroupChat` 判定を `SessionKey.isGroupChatContextId` に統一）
  - `lib/src/syscalls/syscall_catalog.dart`, `lib/src/persona/persona_consult_runner.dart`（`[D-2702]`：`sys_ask_persona` に `allowedInGroupChat: false` ＆ `isGroupChatSession` 拒否追加）
  - `lib/src/kernel_bootstrap.dart`（`[D-2709]`：`deriveIsolatedReadOnlyChildConfig` 追加）
  - `test/group_chat_and_rebind_test.dart`（`GroupChatOrchestrator` グループを `agent_conference` へ移設し、`'conference:'` Read-Only 隔離＆再束縛テストを追加）
  - `test/service_registry_validation_test.dart`（`'chat:direct:sub'` / `'chat:main'` 衝突と `'chat:group'` / `'conference:'` 所有許可へ更新）
  - `test/syscall_catalog_and_access_guard_test.dart`（`groupChatDeniedSyscalls` に `'sys_ask_persona'` 反映）
- **`packages/agent_kanban`**:
  - `test/board_step_limit_resume_and_auto_review_test.dart`（L333-355 の `GroupChatOrchestrator` 直接生成を `ActorSessionManager` の `contextId: 'chat:group'` セッションモデル非漏洩検証へ置換、`E3-6` 遵守）
  - `test/kanban_system_event_bus_test.dart`, `test/kanban_system_service_lifecycle_test.dart`（モック `SystemServiceHost` に `registerGroupChatRpcDelegate` スタブ追加）
- **`packages/agent_acp`**:
  - `pubspec.yaml`（`agent_conference` workspace 依存追加）
  - `lib/src/acp_server.dart`, `lib/src/server/{acp_host_interfaces,acp_notification_broadcaster,acp_rpc_params,acp_runtime_container,chat_rpc_handlers,service_profile_resolver,session_prompt_rpc_handlers,workspace_rpc_handlers}.dart`（`[D-2701]`, `[D-2703]`, `[D-2710]`, `[D-2713]`）
  - `lib/src/cli/{acp_cli_runner,cli_bot_persona_workspace_commands,cli_mode_and_session_state,cli_slash_commands,cli_turn_executor,context_inspect_subcommand}.dart`（`[D-2710]`, `[D-2711]`, `[D-2713]`）
  - `test/{stage3_architecture_and_purity_test,service_profile_resolver_test,four_config_matrix_test,context_inspect_tokens_test,no_kanban_mount_and_mock_service_test,observer_integration_test,growth_service_integration_test,acp_cli_profile_forwarding_test}.dart`（`[D-2713]`, `[D-2714]`：5 サービス構成反映・`E3-1`〜`E3-7` 拡張）
- **`packages/agent_workbench`**:
  - `lib/src/kanban_cli_runner.dart`, `lib/src/kanban_acp_bridge.dart`, `lib/src/bridge/bridge_chat_workspace_rpc_client.dart`, `lib/src/server/kanban_chat_workspace_routes.dart`（`[D-2712]`）
  - `web/index.html`, `web/js/04_pane_center_chat.js`, 生成物 `lib/src/kanban_ui_assets.dart`（`mise run web:embed`）
  - `test/{kanban_cli_runner_profile_test,kanban_workbench_ui_test}.dart`（`'conference'` 許可 ID・`id="group-protocol"` アセット検査追加）
- **ワークスペース・As-Built 文書**:
  - `pubspec.yaml`, `mise.toml`（12 パッケージ登録）
  - `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`（`[D-2714]`：As-Built 同期）

### 5.4 編集禁止（厳守）
- **`packages/agent_kernel/**`**（基準 `28162b6` から差分 **0 行**、`REQ-07`）

---

## 6. 主要な採用理由と見送り案

| 論点 | 採用案 | 見送り案と理由 |
| :--- | :--- | :--- |
| `delphi` Stage 1 の同調遮断とリアルタイム配信の両立 | ラウンド開始時の不変 `preRoundTranscript`（事前履歴＋当該ユーザー発話のみ）から各 Stage 1 参加者のプロンプト・未読画像を組み立てる一方、各発話完了ごとに `ChatTimelineStore('chat:group')` 追記と `_fm_agent_os/chat_event` 送出を行う。 | Stage 1 完了までタイムライン追記を遅延する案: 利用者合意 `B-4` 案 1 のリアルタイム可視化要件に反し議論中の進行が見えなくなるため見送り。逆に `liveTranscript` を渡す案は他者回答が混入し `REQ-03` AC3a に違反するため不可。 |
| `conference_convene` の参加セッション生成方式 | `PersonaConsultRunner` と同型のインメモリ短命 `KernelBootstrap`（`deriveIsolatedReadOnlyChildConfig`、`isGroupChatSession: true`、`isConsultSession: true`、`'svc:*'` 権限ゼロ、`finally` で全 `dispose()`）を採用。 | `ActorSessionManager.openOrRestoreSession` を使う案: `.agent_os/sessions/` に一時スナップショットが残留し、`AcpBootstrapWiring` 経由で親セッション外 `session/update` 通知や `GrowthCoordinator` の不要な軌跡蒸留を発火させるため見送り。 |
| 1:1 / Group 共有 RPC（`chat_history`, `chat_new_session`）の分離境界 | コア `ServiceHostExtensions` に 2 メソッドの狭小 `GroupChatRpcDelegate` を置き、`conference` 非マウント時は `mode: 'single'`（`isGroupActive: false`）を常時成立させ `mode: 'group'` を `-32602 CONFERENCE_SERVICE_NOT_MOUNTED` で拒否。 | `chat_history` 自体を `agent_conference` へ移す案: `--profile coding` / `--profile core` で 1:1 チャット履歴取得・セッションリセットまで不能になり `REQ-01` / `REQ-04` に反するため見送り。 |

---

## 7. 未解決事項

- 目的・範囲・期待結果・維持条件に関する未解決事項は **0 件（なし）**。
- `REQ-01`〜`REQ-09` はすべて決定論的モック LLM テスト・アーキテクチャ純粋性テスト・3 AOT `.exe` 再ビルド＆SDK 除外クリーン `PATH` 実観測・コード／文書突合（`E1` / `E2` / `E3`、`EX` 不要）で確認可能であり、次工程 `PT-03`（`fm-dev-taskplanner`）へ即座に進める状態である。
