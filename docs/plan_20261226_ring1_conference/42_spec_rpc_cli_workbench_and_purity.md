# 42-3. 詳細設計書 — ACP RPC・CLI・Pure-Wire Web Workbench・プロファイル・純粋性検査・AOT 配布（42_spec_rpc_cli_workbench_and_purity.md）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-04`, `REQ-05`, `REQ-07`, `REQ-08`, `REQ-09`
- **定義する設計項目 ID**: `[D-2710]`〜`[D-2714]`
- **基準ソース版**: Git `HEAD` `28162b6`

---

## 1. ACP RPC 移設・`protocol` 契約と Composition Root 配線（`REQ-02`, `REQ-04`, `REQ-05`）

D-2710: ACP RPC（`_fm_agent_os/group_chat_send` `protocol` 引数＆応答・`group_chat_cancel`・非マウント時 `-32601` / `-32602 CONFERENCE_SERVICE_NOT_MOUNTED`）と `AcpServer` / `ContextInspectSubcommand` Composition Root 配線

### 1.1 `ConferenceRpcHandlers`（`packages/agent_conference/lib/src/rpc/conference_rpc_handlers.dart`）

`ConferenceSystemService.registerRpcRoutes(ServiceRpcRegistrar registrar)` から以下の 2 リクエストルートを登録する（`conference` 非マウント時はルート自体が未登録となるため、呼び出し時は自動的に JSON-RPC **`-32601 Method not found`** で Fail-Closed 拒否される）：

1. **`_fm_agent_os/group_chat_send` (`AcpMethods.groupChatSend`)**:
   - **入力パラメータ**:
     - 既存の全パラメータ（`agentHomeDir`, `sessionId`, `cwd`, `message`, `images`, `maxBotTurns`, `defaultResponderPersonaId`, `interrupt`, `modelOverride`, `reasoningEffortOverride`）を 100% 互換受理する。
     - 追加任意パラメータ `protocol`:
       - 省略または `null` → `ConferenceProtocol.brainstorm`。
       - 指定時は `ConferenceProtocol.parseOptional(params['protocol'])`（`[D-2706]`）で事前検証し、非文字列・空白・未知値は副作用ゼロで JSON-RPC **`-32602`**（`EINVAL: INVALID_CONFERENCE_PROTOCOL`, `data: {'code': 'EINVAL', 'reason': 'INVALID_CONFERENCE_PROTOCOL'}`）を送出する。
   - **通知送出（`_fm_agent_os/chat_event`）**:
     - 進行中の各 `GroupChatEvent`（`speaking_state`, `message_appended`, `system_notice`、すべて `'protocol'` 含有）を `core.sendNotification(AcpNotifications.chatEvent, event.toJson())` でリアルタイム配信する。
     - 完了時に `eventKind: 'group_round_finished'` 通知を送出する（既存ペイロードに `'protocol': result.protocol.wireValue` を追加）。
   - **応答スキーマ**:
     ```json
     {
       "ok": true,
       "groupRunId": "grp_...",
       "protocol": "brainstorm",
       "botTurnsExecuted": 3,
       "maxBotTurns": 6,
       "stopReason": "converged_all_pass",
       "passCount": 2,
       "speakers": ["default", "architect"],
       "appendedEntries": [ ... ]
     }
     ```
2. **`_fm_agent_os/group_chat_cancel` (`AcpMethods.groupChatCancel`)**:
   - `workspace.resolveOptionalAgentHomeDir(params)`（未解決時 `-32602 EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME`）に対し `orchestrator.cancelActiveDiscussion(homeDir)` を呼び、`{'ok': true, 'cancelled': cancelled}` を返す。

### 1.2 `AcpServer` ＆ `ContextInspectSubcommand` Composition Root 配線

- `packages/agent_acp/pubspec.yaml` の `dependencies` に `agent_conference:`（workspace）を追加する。
- `AcpServer`（`packages/agent_acp/lib/src/acp_server.dart`）：
  - `config.enabledServiceIds != null` 分岐の `if (ids.contains('conference'))`、および両方 `null`（デフォルトフルマウント）分岐に `ConferenceSystemService(clock: config.clock)` を追加する（フル構成時の総登録リクエストルート数はコア 33 ＋ `kanban` 20 ＋ `shared_board` 5 ＋ `observer` 2 ＋ `growth` 5 − 旧コア `group_chat_*` 2 ＋ `conference` 2 ＝ **60 ルート**不変）。
- `ContextInspectSubcommand`（`packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`）：
  - `if (resolvedServices.enabledServiceIds.contains('conference')) ConferenceSystemService()` を `ContextInspectionRequest.services` に追加する。

---

## 2. CLI プロトコル切替と非マウント時初期ターゲット安全性（`REQ-04`）

D-2711: `acp_cli_client` `/use group [brainstorm|delphi|debate]` プロトコル選択・状態保持・表示互換および `conference` 非有効構成での Bot Mode 初期ターゲット `@default` 安全フォールバック

### 2.1 `CliSessionState` と `/use group [brainstorm|delphi|debate]`（利用者合意 `B-3` 案 1）

1. **`CliSessionState`（`packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`）**:
   - `static const Set<String> allowedGroupProtocols = <String>{'brainstorm', 'delphi', 'debate'};`
   - `String groupProtocol = 'brainstorm';`（セッション中の選択プロトコル保持フィールド）
   - `bool conferenceEnabled;`（コンストラクタ引数 `this.conferenceEnabled = true`）
   - 既存の `targetSummary`（`CliTargetKind.group` 時 `'group (chat:group)'`）は既存テスト互換のためそのまま維持する。
   - `evictDeletedPersona(String personaId)` でアクティブ 1:1 ペルソナが削除された際、`conferenceEnabled == true` なら従来どおり `CliTargetKind.group` へ戻し、`conferenceEnabled == false` なら `baselineDefaultSession`（`@default`, `CliTargetKind.direct`）へフォールバックする。
2. **`CliBotPersonaWorkspaceCommands.handleUse`（`cli_bot_persona_workspace_commands.dart`）**:
   - 引数なし `/use`:
     - `out.writeln('[Target] current=${state.targetSummary} protocol=${state.groupProtocol} session=${state.sessionId ?? '(none)'}');` を出力する（先頭 `'[Target] current=group (chat:group)'` 部分文字列互換を維持しつつ現在の `protocol` を明示）。
   - `/use group`（第 2 引数省略）:
     - 既存の `state.groupProtocol` を維持したまま `state.activateGroupTarget()` を実行し、`out.writeln('[Target] Switched to group chat (chat:group). [protocol=${state.groupProtocol}]');` を出力する（既存テストの部分文字列 `'Switched to group chat (chat:group).'` と完全互換）。
   - `/use group <protocol>`（2 引数）:
     - `final candidateProto = args[1].trim().toLowerCase();`
     - `!CliSessionState.allowedGroupProtocols.contains(candidateProto)` の場合：**状態を一切変更せず** `out.writeln('[Use Error] Unknown group protocol "${args[1]}". Expected one of: brainstorm, delphi, debate.');` を出力し `CliLineAction(failed: true)` を返す。
     - 有効な場合：`baselineDefaultSession` 確保後に `state.groupProtocol = candidateProto; state.activateGroupTarget();` を実行し、`out.writeln('[Target] Switched to group chat (chat:group). [protocol=${state.groupProtocol}]');` を出力する。
   - それ以外の 2 引数以上（例: `/use alice bob`）は `out.writeln('[Use Error] Usage: /use [group [brainstorm|delphi|debate] | <personaId> | @<personaId>]');` で `CliLineAction(failed: true)` とする（`/help` の `/use` 説明文も同期更新）。
3. **`CliTurnExecutor.executeGroupChatTurn`（`cli_turn_executor.dart`）**:
   - `AcpMethods.groupChatSend` リクエストパラメータに `'protocol': state.groupProtocol` を付与する。
   - ラウンド完了サマリ行を `[Group Round] protocol=${map['protocol'] ?? state.groupProtocol} turns=${map['botTurnsExecuted'] ?? 0}/${map['maxBotTurns'] ?? 6} pass=${map['passCount'] ?? 0} stopReason=$stopReason speakers=[${speakers.join(', ')}]` とする。

### 2.2 Bot Mode 起動時の `conference` 非有効判定と `@default` フォールバック

`AcpCliRunner.run`（`packages/agent_acp/lib/src/cli/acp_cli_runner.dart`）において：
- L318 の `final resolvedProfile = ServiceProfileResolver.resolveFromArgs(args);` から `final isConferenceEnabled = resolvedProfile.enabledServiceIdSet.contains('conference');` を得る。
- `CliSessionState` 生成時（L603）：`conferenceEnabled: isConferenceEnabled` を渡し、`resolved.isBotMode && resolved.personaId == null` のとき、`isConferenceEnabled` が `true` なら `CliTargetKind.group`、`false`（例: `--profile coding`, `--profile core`, `--disable-service conference`）なら **`CliTargetKind.direct` / `activeDirectPersonaId: 'default'`** を初期設定する。
- Bot Mode 起動時の初期 `session/new` 完了箇所（L818）：
  ```dart
  if (resolved.personaId == null && isConferenceEnabled) {
    state.registerDirectSession(entry);
    state.activateGroupTarget();
  } else {
    state.activateDirectEntry(entry);
  }
  ```
  これにより、`--profile coding` 等で Bot Mode 起動した直後の通常発話は `@default` との 1:1 `session/prompt` としてそのまま正常動作し、`-32601` で破綻しない。

---

## 3. Pure-Wire Web Workbench 連携（`REQ-04`）

D-2712: Pure-Wire `agent_workbench`（`KanbanCliRunner._allowedServiceIds` `'conference'` 追加・`POST /api/chat/group/send` ＆ `BridgeChatWorkspaceRpcClient.sendGroupChat` `protocol` 転送・`#group-controls-bar` `<select id="group-protocol">`・`mise run web:embed` 再生成）

1. **`KanbanCliRunner`（`packages/agent_workbench/lib/src/kanban_cli_runner.dart`）**:
   - `_allowedServiceIds` に `'conference'` を追加し 5 種（`'kanban'`, `'shared_board'`, `'observer'`, `'growth'`, `'conference'`）とする（エンジン・Ring 1 パッケージへの import ゼロ、`E3-4` 厳守）。
   - `buildArgParser()` の `--profile` / `--enable-service` / `--disable-service` の `help` 文言を `ServiceProfileResolver` と一致するよう 5 サービス表記へ更新する。
2. **HTTP API ＆ Bridge RPC クライアント**:
   - `registerKanbanChatWorkspaceRoutes`（`kanban_chat_workspace_routes.dart` L98 `POST /api/chat/group/send`）:
     - `ctx.body.containsKey('protocol') && ctx.body.raw['protocol'] != null` のとき、値が `String` でない、または `trim().toLowerCase()` が `{'brainstorm', 'delphi', 'debate'}` に含まれない場合は RPC 送信前に `FormatException('Field "protocol" must be one of: brainstorm, delphi, debate.')`（HTTP 400）で拒否する。省略時は `'brainstorm'` とする。
   - `KanbanAcpBridge.sendGroupChat`（`kanban_acp_bridge.dart`）および `BridgeChatWorkspaceRpcClient.sendGroupChat`（`bridge_chat_workspace_rpc_client.dart`）に `String protocol = 'brainstorm'` を追加し、`_fm_agent_os/group_chat_send` ペイロードへ `'protocol': protocol` を転送する。
3. **Web UI（`#group-controls-bar`）と埋め込みアセット再生成**:
   - `packages/agent_workbench/web/index.html` の `#group-controls-bar` 内（`#group-max-turns` ラベルの前）に以下を配置する：
     ```html
     <label class="ctrl-label" for="group-protocol">議論方式:
       <select id="group-protocol">
         <option value="brainstorm" selected>Brainstorm (自由議論)</option>
         <option value="delphi">Delphi (独立評価→統合)</option>
         <option value="debate">Debate (賛否議論→裁定)</option>
       </select>
     </label>
     ```
   - `packages/agent_workbench/web/js/04_pane_center_chat.js` の `submitChatMessage()`（`activeChatMode === 'group'` 分岐）で `document.getElementById('group-protocol')?.value || 'brainstorm'` を読み取り、`POST /api/chat/group/send` の `payload.protocol` として送信する。また完了トーストに実行プロトコル（`res.protocol || protocol`）を表示する。
   - `mise run web:embed` を実行して `packages/agent_workbench/lib/src/kanban_ui_assets.dart` を単一生成物として同期し、`mise run web:check` 合格および外部 CDN URL ゼロ（`E3-4`）を維持する。

---

## 4. 3 段階起動プロファイル・構成マトリクス・`context inspect` 診断（`REQ-05`）

D-2713: 3 段階 `ServiceProfile`（`core = {}`, `coding = {'kanban', 'shared_board', 'observer'}`, `full = {'kanban', 'shared_board', 'observer', 'growth', 'conference'}`）・構成マトリクス・`context inspect` Segment 0 推定トークン診断

1. **`ServiceProfileResolver`（`packages/agent_acp/lib/src/server/service_profile_resolver.dart`）**:
   - `kKnownBuiltinServiceIds` を `{'kanban', 'shared_board', 'observer', 'growth', 'conference'}`（5 種）に拡張する。
   - 利用者合意 `B-1` 案 1 に従い、各プロファイル既定集合を以下とする：
     - `ServiceProfile.full`: `{'kanban', 'shared_board', 'observer', 'growth', 'conference'}`（昇順ソート時 `['conference', 'growth', 'kanban', 'observer', 'shared_board']`）
     - `ServiceProfile.coding`: `{'kanban', 'shared_board', 'observer'}`（不変・Segment 0 トークンベースライン維持）
     - `ServiceProfile.core`: `{}`（不変）
   - `--profile` help 文言を `'Built-in Ring 1 service profile: full (all 5) | coding (kanban+shared_board+observer, no growth/conference) | core (none).'` に更新する。
2. **オフライン `context inspect` と `_fm_agent_os/status` の `mountedServices` 診断**:
   - `--profile full`（Bot Mode Task Phase）では `mountedServices` に 5 サービスが出力され、`'conference'` エントリは `commandCounts: {direct: 0, discoverable: 1, hidden: 0}`、`directTools: []`、`discoverableCommands: ['conference_convene']`、`estimatedToolSchemaTokens: 0`、`estimatedServiceIndexTokens > 0`（1 行索引分のみ）、`estimatedSegment0Tokens == estimatedServiceIndexTokens`、`grantedScopes: ['svc:conference']`、`grantedRights: ['read']` となる。
   - `--profile coding` / `--profile core` / `--disable-service conference` では `'conference'` が `mountedServices` に含まれず、`conference` による Segment 0 トークン増分は厳密に **`0`** となる。
3. **影響を受ける既存プロファイルテストの追従先（機械検索全件）**:
   - `packages/agent_acp/test/service_profile_resolver_test.dart`（`full` 期待集合に `'conference'` 追加）
   - `packages/agent_acp/test/four_config_matrix_test.dart`（`full` / `--no-kanban` / `--disable-service conference` / `--profile coding --enable-service conference` / `--profile core --enable-service conference` マトリクスへ拡張）
   - `packages/agent_acp/test/context_inspect_tokens_test.dart`（`full` 5 サービス化、`'conference'` の `estimatedToolSchemaTokens == 0` ＆ `estimatedServiceIndexTokens > 0`、`fullSeg0Total == codingSeg0Total + conferenceIndexTokens` 検証）
   - `packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` L470（`enableKanban: false` の既定マウント順 `['shared_board', 'observer', 'growth', 'conference']` 追従）
   - `packages/agent_acp/test/observer_integration_test.dart` L364（`--disable-service observer` 時の `['conference', 'growth', 'kanban', 'shared_board']` 追従）
   - `packages/agent_acp/test/growth_service_integration_test.dart` L122（既定マウント 5 サービス＋60 RPC 追従）

---

## 5. 純粋性検査（`E3-1`〜`E3-7`）・12 パッケージビルド・As-Built 文書同期（`REQ-07`〜`REQ-09`）

D-2714: Ring 0 差分 0 行・コア 45 syscall 不変・`E3-1` / `E3-3` / `E3-4` / `E3-6` / `E3-7` の 12 パッケージ＆5 Ring 1 拡張・ルート `pubspec.yaml` / `mise.toml` / Windows 3 AOT `.exe` 再ビルド＆クリーン `PATH` 検証・As-Built 5 文書同期

### 5.1 Ring 0 差分 0 行・コア固定 45 syscall 不変
- `packages/agent_kernel/` 配下は 1 行も編集しない（`git diff 28162b6 -- packages/agent_kernel/` が空）。
- `SyscallCatalog.coreEntries.length == 45` および `kAcpSyscallCatalog.length == 44` をサービス 0 件・単体・全 5 サービス構成すべてで不変維持する。

### 5.2 `stage3_architecture_and_purity_test.dart` の具体的な更新仕様

1. **`E3-1`（12 パッケージ境界）**:
   - ルート `pubspec.yaml` の `workspace` に `packages/agent_conference` を含む全 12 パッケージが存在することを検証する。
   - `agent_wire`, `agent_kernel`, `agent_domain` の禁止依存リストおよび `commonForbiddenPatterns` に `agent_conference:` / `import 'package:agent_conference/` を追加する。
2. **`E3-3`（`stdout` 直接参照ゼロ）**:
   - `engineDirs` に `Directory(p.join(repoRoot, 'packages', 'agent_conference', 'lib'))` を追加する。
3. **`E3-4`（`agent_workbench` Pure-Wire 隔離）**:
   - `agent_workbench/pubspec.yaml` 禁止依存リストおよび推移的 import 検査の禁止プレフィックスに `agent_shared_board` と `agent_conference` を追加し、全 5 Ring 1 パッケージ非依存を強制する。
4. **`E3-6`（コア 5＋Workbench の全 5 Ring 1 非依存＆5 Ring 1 相互 import 0 件）**:
   - `ring1Packages` を `['agent_kanban', 'agent_shared_board', 'agent_observer', 'agent_growth', 'agent_conference']`（5 種）とする。
   - Check 1: コア 5 パッケージ＋`agent_workbench` の `pubspec.yaml` が全 5 Ring 1 に依存しないこと。
   - Check 2: `agent_domain`, `agent_drivers`, `agent_runtime` の `lib/src/` 配下に旧 `board`, `shared_board`, `growth`, **`chat`** サブディレクトリが存在しないこと。
   - Check 3: コア 5 パッケージ `lib/`（および `agent_workbench/lib` に対する conference 系パターン）に以下の禁止シンボル・ワイヤ文字列が 0 件であること：
     - `'import'`: `package:(agent_kanban|agent_shared_board|agent_observer|agent_growth|agent_conference)\b`
     - `'conference-domain/runtime'`: `\b(ConferenceSystemService|ConferenceCoordinator|ConferenceRpcHandlers|ConferencePrompts|ConferenceProtocol|ConferenceConvene\w*|GroupChatOrchestrator|GroupChatEvent|GroupChatResult|buildGroupMentionTurnPrompt|buildGroupRoundRobinIntentPrompt)\b`
     - `'conference-wire'`: `(['"]conference_convene['"]|svc:conference|cap_svc_conference)`
     - `agent_wire` 以外のコア 4 パッケージにおける `['"]_fm_agent_os/group_chat_(send|cancel)['"]` リテラル禁止。
   - Check 4: 全 5 Ring 1 パッケージ間の相互 `pubspec.yaml` 依存および `lib/` 配下 `package:` import が **0 件**（全 20 順序対）であること。
5. **`E3-7`（Manifest 契約＆JSON ラウンドトリップ検査）**:
   - `ConferenceSystemService()` を `verifyManifestContract` および `ServiceRegistry` に追加する。
   - `serviceId == 'conference'`、`ownedSessionKeyPrefixes == {'chat:group', 'conference:'}`、`rpcMethods == {'_fm_agent_os/group_chat_send', '_fm_agent_os/group_chat_cancel'}`、`rpcNotifications == {'_fm_agent_os/chat_event'}`、`direct == 0`、`discoverable == 1`（`conference_convene`）、`hidden == 0` を検証する。
   - `'svc:conference'`（`CapRight.read`）付与 PCB で `sys_service_list`・`sys_service_describe('conference')`・`sys_service_describe('conference', command: 'conference_convene')` および代表応答ペイロードが JSON ラウンドトリップ合格することを検証する。
6. **クリーン `PATH` AOT 実バイナリ検査（Stage 3 E1 group）**:
   - 3 `.exe` の `--help`（および `context inspect --help`）に `'conference'` が含まれること、`agent_os_daemon.exe --disable-service conference`（および `--profile coding`）で `_fm_agent_os/group_chat_send` / `group_chat_cancel` が `-32601` となり `stdout` が 100% 純粋 NDJSON であること、`acp_cli_client.exe context inspect --profile full --json` vs `--profile coding --json` で `'conference'` のマウント有無と推定トークンが正確に報告されることを追加検証する。

### 5.3 ワークスペース設定と As-Built 5 文書同期

- **ルート `pubspec.yaml`**: `workspace:` に `- packages/agent_conference` を追加（12 パッケージ）。
- **`mise.toml`**: `pub:get`, `analyze`, `test` の説明文を 12 パッケージへ更新し、`build:daemon` / `build:cli` の `sources` に `"packages/agent_conference/**/*.dart"`、`test` の実行対象に `packages/agent_conference/test` を追加する。
- **As-Built 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）**:
  - 実装完了後に 12 パッケージ構成・コア固定 45 syscall・Ring 0 差分 0 行・`packages/agent_conference`（`ConferenceSystemService`, 3 プロトコル `brainstorm`/`delphi`/`debate`, `discoverable` 1 件 `conference_convene`, 2 RPC, `chat_event`, `{'chat:group', 'conference:'}` 所有, `GroupChatRpcDelegate`, `hasActiveBotHomeJobs` 汎用化）・確定 3 段階プロファイル（`core`/`coding`/`full`）・CLI `/use group [brainstorm|delphi|debate]`・Web Workbench `#group-protocol` `<select>` を As-Built として反映し、未実装の Step 2-2 以降（`agent_mcp_hub`, `Hook V2` 等）と明確に区別する。

---

## 6. `REQ-04`・`REQ-05`・`REQ-07`・`REQ-08`・`REQ-09` の確認手順（Verification Mapping）

| 対象 REQ | 確認手段・コマンド・テストファイル | 確認すべき具体的期待結果（証跡区分） |
| :--- | :--- | :--- |
| **REQ-04** | `packages/agent_acp/test/conference_service_integration_test.dart`<br/>`packages/agent_workbench/test/{kanban_cli_runner_profile_test,kanban_workbench_ui_test,conference_protocol_and_unmounted_workbench_test}.dart`<br/>`mise run web:check` | 1. マウント時に 3 プロトコル RPC 往復が成功し、非マウント時に `group_chat_send/cancel` が `-32601`、`chat_history/chat_new_session(mode: 'group')` が `-32602 CONFERENCE_SERVICE_NOT_MOUNTED`、`mode: 'single'` が正常応答する（`E1`）。<br/>2. CLI `/use group [brainstorm\|delphi\|debate]` 切替・不正値状態不変拒否・`--profile coding` Bot Mode 起動時の `@default` フォールバックが動作する（`E1`, `E2`）。<br/>3. `KanbanCliRunner` `'conference'` フラグ転送、`/api/chat/group/send` `protocol` 転送＆不正値拒否、`#group-protocol` UI 埋め込み同期（`mise run web:check` 合格）、非マウント時 `/api/state` 成功が確認できる（`E1`, `E2`）。 |
| **REQ-05** | `packages/agent_acp/test/{service_profile_resolver_test,four_config_matrix_test,context_inspect_tokens_test,acp_cli_profile_forwarding_test}.dart`＋実 `.exe` 観測 | `core = {}`, `coding = {'kanban', 'shared_board', 'observer'}`, `full = {'kanban', 'shared_board', 'observer', 'growth', 'conference'}` と後勝ち増減・未知 ID `exitCode = 64`・`context inspect` での `'conference'` トークン診断（`full` は索引 1 行分のみ、`coding` は増分 `0`）が一致する（`E1`, `E2`）。 |
| **REQ-07** | `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`<br/>`git diff 28162b6 -- packages/agent_kernel/` | `packages/agent_kernel/` 差分 0 行、コア固定 45 syscall（`kAcpSyscallCatalog` 44）、および `E3-1` / `E3-3` / `E3-4` / `E3-6` / `E3-7` がすべて合格する（`E1`, `E3`）。 |
| **REQ-08** | `mise run build` / `mise run check`＋SDK 除外クリーン `PATH` での 3 `.exe` 実起動テスト | 3 AOT `.exe` 再ビルド成功、全 12 パッケージ `analyze` 警告・エラー 0 件＆全テスト通過、SDK 除外クリーン `PATH` での 3 `.exe` `--help`・NDJSON 純粋性・`--disable-service conference` `-32601`・`context inspect`・`KANBAN_READY` 往復が全件合格する（`E1`, `E2`）。 |
| **REQ-09** | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` 突合 | 5 文書が実装・CLI `--help`・テスト結果と矛盾なく同期し、未実装候補と明確に区別されている（`E3`）。 |
