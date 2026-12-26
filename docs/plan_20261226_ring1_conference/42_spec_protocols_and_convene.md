# 42-2. 詳細設計書 — `delphi` / `debate` 議論プロトコルとエージェント起点 `conference_convene`（42_spec_protocols_and_convene.md）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-03`, `REQ-06`
- **定義する設計項目 ID**: `[D-2706]`〜`[D-2709]`
- **基準ソース版**: Git `HEAD` `28162b6`

---

## 1. 3 プロトコル共通基盤と `delphi` プロトコル詳細設計（`REQ-03`）

D-2706: 3 プロトコル共通基盤（`ConferenceProtocol` enum・不正値 `-32602 EINVAL: INVALID_CONFERENCE_PROTOCOL` ゼロ副作用 Fail-Closed・決定論的参加者／代表ペルソナ解決）と `delphi` プロトコル（Stage 1 `preRoundTranscript` スナップショットによる他者回答完全非混入 ＋ `chat:group` リアルタイム出力両立・Stage 2 統合・インデックス整合・境界動作）

### 1.1 `ConferenceProtocol` とゼロ副作用 Fail-Closed 検証

`packages/agent_conference/lib/src/conference_protocol.dart` に以下を定義する：

```dart
enum ConferenceProtocol {
  brainstorm('brainstorm'),
  delphi('delphi'),
  debate('debate');

  const ConferenceProtocol(this.wireValue);
  final String wireValue;

  /// [raw] が `null` の場合は [defaultProtocol] を返す。
  /// 非文字列・空白文字・未知の識別子は `SyscallError(EINVAL: INVALID_CONFERENCE_PROTOCOL)` を返す。
  static SyscallResult<ConferenceProtocol> parseOptional(
    Object? raw, {
    ConferenceProtocol defaultProtocol = ConferenceProtocol.brainstorm,
  }) {
    if (raw == null) {
      return SyscallResult<ConferenceProtocol>.success(defaultProtocol);
    }
    if (raw is! String || raw.trim().isEmpty) {
      return SyscallResult<ConferenceProtocol>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CONFERENCE_PROTOCOL',
          message:
              'Invalid protocol "$raw". Expected one of: brainstorm, delphi, debate.',
          recoverable: true,
        ),
      );
    }
    final normalized = raw.trim().toLowerCase();
    for (final p in values) {
      if (p.wireValue == normalized) {
        return SyscallResult<ConferenceProtocol>.success(p);
      }
    }
    return SyscallResult<ConferenceProtocol>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CONFERENCE_PROTOCOL',
        message:
            'Unsupported conference protocol "$raw". Expected one of: brainstorm, delphi, debate.',
        recoverable: true,
      ),
    );
  }
}
```

- **検証順序**: `sendGroupMessage`・`ConferenceRpcHandlers.onGroupChatSend`・`conference_convene` のいずれにおいても、`protocol` の検証は **アクティブ議論の中断（`interrupt: true`）・画像インジェスト・タイムライン書込・イベント送出・セッション起動より前** に実行する。失敗時は副作用ゼロで `EINVAL: INVALID_CONFERENCE_PROTOCOL`（ACP RPC では JSON-RPC `-32602`）を返す。
- **`GroupChatResult` / `GroupChatEvent` の拡張**:
  - `GroupChatResult` に `final ConferenceProtocol protocol;` を追加し、`toJson()` に `'protocol': protocol.wireValue` を含める。
  - `GroupChatEvent` に `final String protocol;`（既定 `'brainstorm'`）を追加し、`toJson()` に `'protocol': protocol` を含める。

### 1.2 決定論的参加者・代表役（Synthesizer / Adjudicator）解決規則（利用者合意 `B-4` 案 1）

Bot Home 全有効ペルソナリストを `allPersonas = listPersonaIdsInBotHome(normHome)`（常に `['default', ...昇順ソート済みサブペルソナ]`）とする。

1. **参加対象リスト `participants` の解決**:
   - `conference_convene` で `explicitParticipants` が指定されている場合：Bot Home 内の正規名へ解決し出現順で重複除去したリスト。
   - 上記以外で、ユーザー発話（または `topic`）から `extractValidMentions(text: cleanUserText, participants: allPersonas)` が 1 件以上抽出された場合：そのメンション出現順・重複除去済みリスト。
   - いずれも未指定の場合：`allPersonas` 全体。
2. **統合／裁定の代表ペルソナ `representativePersonaId` の解決**:
   - 第 1 優先：`defaultResponderPersonaId` が非空かつ `allPersonas` 内に大文字小文字無視で一致する実在ペルソナがあればその正規 ID。
   - 第 2 優先：`participants` 内に `'default'` が含まれていれば `'default'`。
   - 第 3 優先：`participants.first`。

### 1.3 `delphi` プロトコル：同調遮断とリアルタイムタイムライン出力の両立アルゴリズム

`delphi` では、最初の発言者に後続ペルソナが引きずられるアンカリング／同調バイアスを構造的に排除しつつ、人間向け `chat:group` では各発言をリアルタイムに表示する必要がある。これを以下の 2 トランスクリプト分離アルゴリズムで厳密に両立させる。

```text
ラウンド開始時点:
  priorEntries = ChatTimelineStore.loadRecent('chat:group', limit: 30)
  userEntry    = ChatTimelineStore.append(userMessage) -> emit chat_event(message_appended)

  preRoundTranscript = List.unmodifiable([...priorEntries, userEntry])  // ★ 不変スナップショット
  liveTranscript     = [...preRoundTranscript]                          // ★ リアルタイム追記用

Stage 1 (各 panelist ∈ stage1Panelists):
  - panelist の ManagedActorSession('chat:group') はペルソナ単位で独立（他ペルソナの記憶を持たない）
  - プロンプト入力履歴は必ず preRoundTranscript の末尾スライスのみから生成（liveTranscript は絶対に使わない！）
  - 未読画像収集も preRoundTranscript を対象に _collectUnreadImagesForPersona を実行
  - Ring 0 VFS ACL は .agent_os/（chat_timelines/*.jsonl）へのファイル読取を無条件拒否
  - 推論完了直後に ChatTimelineStore.append(botEntry) & liveTranscript.add(botEntry) & emit chat_event(message_appended)
  - stage1Opinions.add((personaId: panelist, displayName: ..., text: replyText))

Stage 2 (representativePersonaId = Synthesizer):
  - preRoundTranscript の議題コンテキスト ＋ stage1Opinions 全件を構造化した統合プロンプトを入力
  - 一致点・対立点／リスク・最終推奨結論を統合出力
  - 推論完了直後に ChatTimelineStore.append(synthEntry) & liveTranscript.add(synthEntry) & emit chat_event(message_appended)
```

- **`lastSeenIndexByPersona` / `lastCommittedImageIndexByPersona` の更新規則（次回ラウンド整合・RV-002 保護）**:
  1. Stage 1 で `panelist` のターンが**成功**したとき：
     - `lastSeenIndexByPersona[panelist] = preRoundTranscript.length;`
     - `lastCommittedImageIndexByPersona[panelist] = liveTranscript.length;`（かつ `panelist` 自身の `pcb.memory.historySegment` に当該 `ImageAttachmentRef.mediaId` がコミット済みとなるため、同一 `panelist` が直後の Stage 2 で統合役を務める場合も `_collectUnreadImagesForPersona` の `committedMediaIds` 検査により画像の二重送信は起きない）。
  2. Stage 1 で `panelist` が **`VISION_NOT_SUPPORTED`** でスキップされたとき：
     - `botTurnCount` は消費しない。
     - `lastSeenIndexByPersona[panelist] = preRoundTranscript.length;` とする一方、**`lastCommittedImageIndexByPersona[panelist]` は一切更新しない**（未読画像をコミット済みにしない）。
     - 他に未試行の `panelist` または既に成功済みの `stage1Opinions` が存在する場合は、日本語スキップ `system_notice` を `chat:group` タイムラインと `chat_event` に出力して次の参加者へ継続する。
  3. Stage 2 で `synthesizer` のターンが**成功**したとき：
     - `lastSeenIndexByPersona[synthesizer] = liveTranscript.length;`
     - `lastCommittedImageIndexByPersona[synthesizer] = liveTranscript.length;`
  4. 次回ラウンド（次回の `sendGroupMessage` 呼び出し）開始時：
     - `ChatTimelineStore.loadRecent('chat:group', limit: 30)` により前ラウンドの Stage 1 各意見と Stage 2 統合結論を含む最新タイムラインが読み込まれ、各ペルソナの既コミット画像は `pcb.memory`（Segment 1 + DirtySwap）の `committedMediaIds` で正確に重複排除されるため、ラウンドを跨いでも履歴・画像の整合は一切崩れない。

### 1.4 `delphi` の境界条件と `stopReason` 規約

参加者数を `N = participants.length`、上限を `M = maxBotTurns`（`chat:group` は `1..30`、`conference_convene` は `1..12`）とする：

| 条件 | 実行されるターン配分 | 終端 `stopReason` | `chat:group` `system_notice` |
| :--- | :--- | :--- | :--- |
| **`N == 1` かつ `representative == participants[0]`**（1 名のみ） | 単一ペルソナが多角的独立評価＋結論を **1 ターン** で完結（無駄な自己再統合ターンを行わない） | `'single_participant_completed'` | なし（正常完了） |
| **`M >= N + 1`**（通常ケース：全員独立評価＋統合が可能） | Stage 1 で全 `N` 名が独立評価（最大 `N` ターン）→ Stage 2 で `representative` が全意見を統合（`1` ターン） | `'delphi_synthesized'` | なし（正常完了） |
| **`M >= 3` かつ `M <= N`**（例: 6 ペルソナで既定 `M = 6`、または 3 ペルソナで `M = 3`） | 最終 1 ターンを Stage 2 統合用に予約し、Stage 1 で先頭 `M - 1` 名（`>= 2` 名）が独立評価 → Stage 2 で `representative` が収集済み `>= 2` 件の独立意見を統合（計 `M` ターン以内で統合結論まで完遂） | `'delphi_synthesized'` | なし（予算内で統合完了） |
| **`M == 2` かつ `N >= 2`**（2 ターンのみ許可） | 1 名だけの意見を「統合」する無意味な 2 ターン目を避け、Stage 1 の先頭 2 名の独立評価を実行して上限到達停止 | `'max_bot_turns_reached'` | あり（上限到達通知） |
| **`M == 1` かつ（`N >= 2` または `representative != participants[0]`）** | Stage 1 の先頭 1 名が独立評価を実行（`1` ターン）して上限到達停止 | `'max_bot_turns_reached'` | あり（上限到達通知） |
| **Stage 1 全員が `VISION_NOT_SUPPORTED`**（`stage1Opinions.isEmpty`） | 有効な意見が 0 件のため最後の `VISION_NOT_SUPPORTED` エラーを保持して安全停止 | `'error'` | あり（エラー停止通知） |
| **Stage 1 で 1 名以上成功後、予定 `representative` が未読画像で `VISION_NOT_SUPPORTED`** | Stage 1 で既に成功（画像コミット済み）した `stage1Opinions.first.personaId` へ統合役を自動フォールバックして Stage 2 統合を完遂（もし `stage1Opinions.length == 1` で同一ペルソナのみ成功していた場合は追加ターン不要で `'single_participant_completed'`） | `'delphi_synthesized'`（または 1 名のみ成功時 `'single_participant_completed'`） | スキップ通知のみ |
| **途中キャンセル（`group_chat_cancel` / `interrupt` / 親 `cancelToken`）** | 即座にループを中断 | `'cancelled'` | あり（停止通知） |

---

## 2. `debate` プロトコル詳細設計（`REQ-03`）

D-2707: `debate` プロトコル（1 / 2 / 3 / 4+ 名の決定論的 Proponent / Opponent / Adjudicator ロール割当・`maxBotTurns` 予算内ターン配分・縮退境界・`VISION_NOT_SUPPORTED` フォールバック）

### 2.1 参加者数別の決定論的ロール割当規則

`participants` および `representative` は `[D-2706]` §1.2 と同一規則で解決する。ロール種別を `enum DebateRole { soloBalanced, proponent, opponent, adjudicator }` とする。

1. **参加者 1 名（`participants == [p0]`）**:
   - `p0` に `DebateRole.soloBalanced`（推進論点と批判・リスク論点の双方を対比検討したうえで最終結論を下す 1 ターン完結ロール）を割り当てる（`representative != p0` が明示指定され `maxBotTurns >= 2` の場合のみ、Turn 1 `p0` 立論＋リスク検討 → Turn 2 `representative` `adjudicator` 裁定）。
2. **参加者 2 名（`participants == [p0, p1]`）**:
   - `proponents = [p0]`（推進・提案立論役 `DebateRole.proponent`）
   - `opponents = [p1]`（批判・リスク・反証検証役 `DebateRole.opponent`）
   - `adjudicator = representative`（`representative` が `p0` または `p1` の場合は最終ターンで自身の立場を離れて中立総括を行うプロンプトを付与し、`participants` 外の第 3 ペルソナが `defaultResponderPersonaId` 指定された場合はその第 3 ペルソナが裁定する）。
   - 討論順リスト `debaters = [p0, p1]`。
3. **参加者 3 名以上（4 名以上を含む一般形：`participants.length >= 3`）**:
   - まず裁定役を `adjudicator = representative` に確定する。
   - `adjudicator` を除いた討論者リスト `debaters = participants.where((id) => id.toLowerCase() != adjudicator.toLowerCase()).toList()`（必ず `debaters.length >= 2`）を作る。
   - `debaters` の偶数インデックス（`0, 2, 4, ...`）を **`DebateRole.proponent`**、奇数インデックス（`1, 3, 5, ...`）を **`DebateRole.opponent`** に決定論的に配分する：
     - **3 名例**（`['default', 'architect', 'reviewer']`, `adjudicator = 'default'`）：`architect` = Proponent、`reviewer` = Opponent、`default` = Adjudicator。
     - **4 名例**（`['default', 'architect', 'implementer', 'reviewer']`, `adjudicator = 'default'`）：`architect` = Proponent #1、`implementer` = Opponent #1、`reviewer` = Proponent #2、`default` = Adjudicator（追加参加者は自身の専門領域から推進側／批判側を補強・深掘りする）。

### 2.2 `maxBotTurns` 予算内のターン配分と縮退境界

| 条件（`N = participants.length`, `M = maxBotTurns`） | 実行される進行スケジュール | 終端 `stopReason` |
| :--- | :--- | :--- |
| **`N == 1`（単一参加者）** | Turn 1: `p0`（`soloBalanced`：賛否両面検討→結論）を実行して完結 | `'single_participant_completed'` |
| **`N >= 2` かつ `M == 1`** | Turn 1: `debaters[0]`（Proponent 立論）を実行し上限到達 | `'max_bot_turns_reached'` |
| **`N >= 2` かつ `M == 2`** | Turn 1: `debaters[0]`（Proponent 立論）→ Turn 2: `debaters[1]`（Opponent 反論・リスク指摘）を実行し上限到達（一方しか発言していない状態で拙速に裁定せず賛否両論の記録を優先） | `'max_bot_turns_reached'` |
| **`N >= 2` かつ `M >= 3`**（標準進行） | 最終 **1 ターン** を `adjudicator`（最終裁定／総括）に確保し、討論枠 `debateBudget = M - 1`（`>= 2`）内で以下の計画キューを先頭から最大 `debateBudget` 件実行した後、`adjudicator` が最終裁定を下す：<br/>① **Opening ラウンド**: `debaters` 全員が順に立論／批判（`phase: 'opening'`）<br/>② **Rebuttal ラウンド**（`debateBudget > debaters.length` のとき）: `debaters` が順に反論・再反論（`phase: 'rebuttal'`、最大 `debateBudget - debaters.length` 件）<br/>③ **Adjudication ターン**: `adjudicator` が双方の論点・採否理由・合意結論を裁定出力 | `'debate_adjudicated'` |

- **リアルタイム出力と `VISION_NOT_SUPPORTED` 保護**:
  - `debate` の各ターンではそれまでの `liveTranscript`（直前の立論・反論を含む）を参照して応答し、`chat:group` では発話完了ごとに `ChatTimelineStore.append` と `_fm_agent_os/chat_event`（`speaking_state`, `message_appended`）をリアルタイム送出する。
  - 討論者が `VISION_NOT_SUPPORTED` となった場合は `botTurnCount` 非消費・`lastCommittedImageIndexByPersona` 非更新でスキップし、`adjudicator` が未読画像で `VISION_NOT_SUPPORTED` となった場合は既に発言成功した先頭討論者へ裁定役をフォールバックする（全員失敗時のみ `stopReason = 'error'`）。

---

## 3. エージェント起点 `conference_convene` の Manifest・スキーマ・3 層再帰遮断（`REQ-06`）

D-2708: エージェント起点 `discoverable` コマンド `conference_convene` の Manifest・JSON Schema・`example`・3 層 Fail-Closed 再帰／権限外遮断（`contributeToSession` ＋ `exposurePolicy` ＋ `SyscallAccessGuard`）

### 3.1 `ServiceCommandSpec(name: 'conference_convene')` 仕様

`packages/agent_conference/lib/src/syscalls/conference_command_specs.dart` に唯一の公開コマンドとして定義する：

- **基本属性**:
  - `name`: `'conference_convene'`
  - `exposureTier`: `ServiceExposureTier.discoverable`（Segment 0 フラットツール展開 **0 件**、`[Available System Services]` 索引 **1 行のみ**）
  - `effect`: `ServiceCommandEffect.read`
  - `requiredRight`: `CapRight.read`（Ring 0 `SyscallGate` が `'svc:conference'` スコープを強制）
  - `opensPassGateOnMutation`: `false`
  - `legacyAliases`: `const <String>[]`
  - `applyIoCap`: `true`
  - `cappedTextFields`: `const <String>['conclusion']`
  - `displayKind`: `'think'`
  - `formatDisplayTitle`: `(args) => 'Convene conference (${args['protocol'] ?? 'delphi'})'`
- **`inputSchema`（`type: 'object'`・JSON ラウンドトリップ保証）**:
  ```dart
  const Map<String, dynamic> kConferenceConveneInputSchema = <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'topic': <String, dynamic>{
        'type': 'string',
        'description':
            'Non-empty question, design trade-off, or hypothesis for the multi-persona conference to deliberate.',
      },
      'protocol': <String, dynamic>{
        'type': 'string',
        'enum': <String>['brainstorm', 'delphi', 'debate'],
        'description':
            'Discussion protocol: "delphi" (default; independent anti-anchoring evaluations then synthesis), "debate" (proponent vs opponent then adjudication), or "brainstorm" (@mention + round-robin [PASS]).',
      },
      'participants': <String, dynamic>{
        'type': 'array',
        'items': <String, dynamic>{'type': 'string'},
        'description':
            'Optional list of existing Bot Home persona IDs to include (defaults to @mentions in topic or all Bot Home personas).',
      },
      'maxBotTurns': <String, dynamic>{
        'type': 'integer',
        'minimum': 1,
        'maximum': 12,
        'description':
            'Maximum total participant turns for this mini-conference (1..12, default 6).',
      },
      'defaultResponderPersonaId': <String, dynamic>{
        'type': 'string',
        'description':
            'Optional existing Bot Home persona ID acting as synthesizer (delphi), adjudicator (debate), or initial speaker (brainstorm).',
      },
      'targetWorkspaceDir': <String, dynamic>{
        'type': 'string',
        'description':
            'Optional Jujutsu (.jj) repository path mounted read-only at /workspace for participants (defaults to caller workspace).',
      },
    },
    'required': <String>['topic'],
  };
  ```
- **`example`（非 `null`・JSON ラウンドトリップ保証）**:
  ```dart
  const Map<String, dynamic> kConferenceConveneExample = <String, dynamic>{
    'topic':
        'Compare append-only JSONL vs SQLite WAL for local event persistence and recommend one.',
    'protocol': 'delphi',
    'participants': <String>['architect', 'reviewer'],
    'maxBotTurns': 4,
  };
  ```
- **引数バリデーションとエラーコード（副作用ゼロ事前検証）**:
  - `topic` 欠落・非文字列・空白のみ → `EINVAL: EMPTY_CONFERENCE_TOPIC`
  - `protocol` 非文字列・空白・未知値 → `EINVAL: INVALID_CONFERENCE_PROTOCOL`（省略時は `'delphi'`）
  - `participants` 非リスト・空リスト・非文字列／空要素・不正 ID 形式 → `EINVAL: INVALID_PARTICIPANTS`、Bot Home 未存在 ID → `ENOENT: PERSONA_NOT_FOUND`
  - `maxBotTurns` 非整数または `< 1` / `> 12` → `EINVAL: INVALID_MAX_BOT_TURNS`（省略時は `6`）
  - `defaultResponderPersonaId` 空文字／不正 ID 形式 → `EINVAL: INVALID_PERSONA_ID`、Bot Home 未存在 ID → `ENOENT: PERSONA_NOT_FOUND`
  - `targetWorkspaceDir` ディレクトリ未存在 → `ENOENT: WORKSPACE_NOT_FOUND`、非 `.jj` リポジトリ → `EINVAL: NOT_A_JJ_REPO`

### 3.2 公開範囲と無限再帰招集の 3 層 Fail-Closed 防御

`chat:group`・`conference:*`（`conference:convene:*` 含む）・`consult:*`・Mode A・非 Task Phase・Ring 3 子プロセスからの呼び出しと露出を以下の **3 層** で完全に遮断する：

1. **第 1 層（CSpace 権限非付与：`ConferenceSystemService.contributeToSession` ＋ `SessionContextCompiler`）**:
   - `ConferenceSystemService.contributeToSession(ctx)` は、`ctx.roots.isBotMode && ctx.roots.agentHomeDir != null && !ctx.isGroupChatSession && !ctx.isConsultSession && !(ctx.sessionKey?.isGroupChatContext ?? false)` を**すべて満たす場合のみ** `CapabilityEntry(handle: CapHandle('cap_svc_conference'), resourceScope: 'svc:conference', rights: {CapRight.read})` を返す。
   - さらに `SessionContextCompiler.grantTaskPhaseServiceCapabilities` は `runPhase == SessionRunPhase.task` 以外（`bootstrap`, `retrospective`, `memoryConsolidate`）ではサービス Capability を付与しない。
   - したがって不許可セッションでは `'svc:conference'` 権限が存在せず、`[Available System Services]` 索引・`sys_service_list`・`sys_service_describe` のすべてで非表示となり、直接 `sys_service_call` を叩いても Ring 0 Stage 2 で `EPERM: CAPABILITY_DENIED` となる。
2. **第 2 層（宣言的露出ポリシー：`exposurePolicy` ＋ `_BoundServiceCommandResolver`）**:
   - `SyscallExposurePolicy(allowedInRing2: true, allowedInRing3: false, allowedInConsultSession: false, allowedInGroupChat: false, allowedInBootstrapPhase: false, requiresBotModeTaskPhase: true, opensPassGateOnMutation: false)` を設定し、Ring 3 子プロセスやグループ／相談セッションからの解決を Stage 1 で `null`（未公開）拒否する。
3. **第 3 層（実行前ガード：`checkPreconditions` ＆ `handler` 内の `SyscallAccessGuard`）**:
   - `SyscallAccessGuard.compose([denyRing3, denyConsultSession, denyGroupChat, requireBotMode, requireTaskPhase])` に加え、`sessionContext.sessionKey?.isGroupChatContext == true` 検査を実行し、万一カスタム CSpace を持つテストハーネスから直接呼ばれてもハンドラ本体到達前に `EPERM` で確実に拒否する。

---

## 4. 隔離実行ランナー `ConferenceConveneRunner` と非デッドロック設計（`REQ-01`, `REQ-06`）

D-2709: `KernelBootstrap.deriveIsolatedReadOnlyChildConfig` と `ConferenceConveneRunner`（隔離コンテキスト `conference:convene:<id>`・`chat:group` 無汚染・`ConferenceConveneBudget` ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック・Quota 単一消費・JSON 応答スキーマ）

### 4.1 `KernelBootstrap.deriveIsolatedReadOnlyChildConfig`（コア汎用機構）

`PersonaConsultRunner`（`packages/agent_runtime/lib/src/kernel_bootstrap.dart` L757-777）と同じく、親セッションの `llmRouter`（単体テスト注入のモック `llmDrivers` 含む）・`providerExecutionQueue`・`repoLockRegistry`・`modelPolicy`・`envLoader`・`redactor`・`skillsDirs`・`clock` を引き継ぎつつ、完全に隔離された Read-Only 参加セッション用 `KernelBootstrapConfig` を導出する汎用メソッドを `KernelBootstrap` に追加する（`agent_conference` 固有語彙ゼロ）：

```dart
KernelBootstrapConfig deriveIsolatedReadOnlyChildConfig({
  required ExecutionRoots childRoots,
  required String childSessionId,
  required String childContextId,
  required ResourceQuota quota,
  required int maxStepsPerTurn,
  String? systemInstruction,
  bool isGroupChatSession = true,
})
```

- 導出される設定の強制不変条件：
  - `deriveChildSession(kind: DerivedSessionKind.personaConsult, ...)` をベースに `clearStartupReasoningEffort: true`（各参加ペルソナ自身の `profile.yaml` `preferredModel` / `preferredReasoningEffort` を優先）、`enableStage2Multiprocess: false`、`enableStage3Team: false`、`enableStructuredStopSyscalls: false`、`serviceRegistry: null`、`extraServiceCapabilities: const []`。
  - `leadCspace`: `/workspace` に対する `{CapRight.read, CapRight.vcsRead, CapRight.llmInfer, CapRight.memManage}` **のみ**（`'svc:*'` 権限ゼロ、`writeCow` / `vcsTx` / `exec` / `procSpawn` / `mcpCall` ゼロ）。
  - `isGroupChatSession: true` かつ `isConsultSession: true`：`/workspace` 完全 Read-Only・他ペルソナ `MEMORY.md`/`journal` 遮断・`groupChatDeniedNames`（`sys_ask_persona` 含む）完全除外が二重に強制される。

### 4.2 `ConferenceConveneBudget` と隔離実行ライフサイクル

1. **ミニ予算 `ConferenceConveneBudget`**:
   - 小会議全体のターン数：`defaultMaxBotTurns = 6`, `minMaxBotTurns = 1`, `maxAllowedBotTurns = 12`。
   - 1 参加者ターンあたりの独立ミニ予算（ホスト固定・LLM 引数からの拡張不可）：
     - `maxStepsPerTurn = 6`
     - `maxSyscallsPerTurn = 24`
     - `maxTotalTokens = 16384`
     - `maxWallTimeMs = 120000`
     - `maxChildProcesses = 0`
   - 参加者の 1 ターンが自身のミニ予算上限（`StopReason.quotaExceeded` / `EDQUOT` / `MAX_STEPS_EXCEEDED`）に到達した場合も、`PersonaConsultRunner` と同様に `turn.status = 'quota_reached'` として部分回答テキストを安全に回収し、小会議全体をクラッシュさせない。
2. **完全インメモリ隔離と確実な `dispose()`**:
   - 各招集ごとに一意な `conveneId = 'conv_${ms}_${seq}_$rand'` と `contextId = 'conference:convene:$conveneId'` を採番する。
   - **人間向け `chat:group` との完全分離**: `ChatTimelineStore` への書込 **0 件**、`_fm_agent_os/chat_event` 送出 **0 件**、`GroupChatOrchestrator._activeRoundsByHome` ロック非使用（人間が Web UI で `chat:group` 議論中でも並行して招集可能）。
   - **スナップショット・蒸留ゴミゼロ**: `ActorSessionManager` を介さず、1 回の `conference_convene` 実行スコープ内のローカル `Map<String, KernelBootstrap> participantBootstraps` で参加ペルソナの短命 `KernelBootstrap` を保持し（同一小会議内の 2 回目発言は自身のメモリ履歴を継続）、`try { ... } finally { ... }` で全インスタンスを確実に `await bootstrap.dispose()` する。`.agent_os/sessions/` へのファイル残留は **0 件** である。
3. **単一スロット `ProviderExecutionQueue` 非デッドロックと親キャンセル伝播**:
   - 親 `LeadAgent` が `SyscallGate` で `sys_service_call` ハンドラを実行している時点では、直前の `sys_llm_chat` ステップで取得した `ProviderExecutionQueue` リースは既に解放済みである。
   - `ConferenceConveneRunner` は各参加ペルソナの `leadAgent.runTurn(executionPriority: ExecutionPriority.high, cancelToken: conveneCancelToken)` を **1 人ずつ直列（`await`）** に実行し、`JjRepositoryLockRegistry` を保持したまま待機しない。よって `maxConcurrent == 1` のプロバイダ設定下でもデッドロックは構造的に発生しない。
   - 親の `execContext.context.cancelToken` を `conveneCancelSource` に連動させ、親ターン中断時は実行中の参加ターンも即座に協調キャンセルする。

### 4.3 Quota 単一消費・監査帰属・JSON 互換応答スキーマ

- 呼び出し元 `LeadAgent` の `SyscallGate` クオータ消費は `sys_service_call` の **1 回のみ** であり、`syscalls.jsonl` には `serviceId: 'conference'`, `serviceCommand: 'conference_convene'` が記録される。
- 応答マップ（`jsonDecode(jsonEncode(res))` と完全一致）：
  - `conveneId` (`String`), `contextId` (`String`: `'conference:convene:<id>'`), `topic` (`String`), `protocol` (`'brainstorm' | 'delphi' | 'debate'`), `participants` (`List<String>`), `representativePersonaId` (`String`), `speakers` (`List<String>`), `turns` (`List<Map<String, dynamic>>`: `{turnIndex, personaId, stage, role, status, effectiveModel, text}`), `conclusion` (`String`: `delphi` 統合発言・`debate` 裁定発言・または最終有効発言), `botTurnsExecuted` (`int`), `maxBotTurns` (`int`), `passCount` (`int`), `stopReason` (`String`), `usage` (`{stepsExecuted, totalTokensUsed, uncachedPromptTokensUsed, costMicroUsdUsed}` 全参加ターン合算)。

---

## 5. `REQ-03`・`REQ-06` の確認手順（Verification Mapping）

| 対象 REQ | 確認手段・テストファイル | 確認すべき具体的期待結果（証跡区分） |
| :--- | :--- | :--- |
| **REQ-03** | `packages/agent_conference/test/delphi_and_debate_protocols_test.dart` | 1. 未知／空／非文字列 `protocol` 指定時にタイムライン追記 0・メディア保存 0・LLM 呼出 0 で `EINVAL: INVALID_CONFERENCE_PROTOCOL` となる（`E1`）。<br/>2. `delphi` 実行時、モック LLM が受信した各 Stage 1 参加者の全 `LlmChatRequest.prompt.messages` に**当該ラウンドの他参加者の回答文字列が 0 件**であることを厳密アサートし、Stage 2 統合プロンプトには全 Stage 1 回答が含まれ、かつ `chat:group` タイムラインと `chat_event` には発話順でリアルタイム記録される（`E1`）。<br/>3. `delphi` の 1 名境界・`maxBotTurns == 1` / `2` / `3` 境界・画像添付＋`VISION_NOT_SUPPORTED` 混在＆次ラウンド整合が破綻なく動作する（`E1`）。<br/>4. `debate` の 1 名（`soloBalanced`）・2 名（Proponent/Opponent→総括）・3 名・4 名（偶数 Proponent / 奇数 Opponent / Adjudicator）ロール割当と立論→反論→裁定フロー、`maxBotTurns == 1` / `2` 縮退境界が正確に動作する（`E1`, `E3`）。 |
| **REQ-06** | `packages/agent_conference/test/conference_convene_and_service_test.dart`<br/>`packages/agent_acp/test/conference_service_integration_test.dart` | 1. Bot Mode Task Phase の Ring 2 セッションから `sys_service_list` → `sys_service_describe(service: 'conference', command: 'conference_convene')` → `sys_service_call` で 3 プロトコルすべてを実行でき、応答が JSON ラウンドトリップ可能である（`E1`）。<br/>2. `conference_convene` 実行前後で `chat:group` タイムライン書込が **0 件**、`.agent_os/sessions/` への一時ファイル残留が **0 件** であり、人間のアクティブ `chat:group` 議論とも衝突しない（`E1`）。<br/>3. `maxConcurrent = 1` の単一スロット `ProviderExecutionQueue` 下で親 `LeadAgent` → `conference_convene` → 親最終回答がデッドロックせず完走し、親の syscall Quota 消費が **1 回のみ** で監査ログに帰属が記録される（`E1`）。<br/>4. `chat:group`・`conference:*`・`consult:*`・Mode A・Bootstrap Phase・Ring 3 子プロセスからは露出せず、直接 `sys_service_call` を呼んでも Fail-Closed 拒否され、`conference:convene:*` 内から `conference_convene` も `sys_ask_persona` も呼び出せない（`E1`, `E3`）。 |
