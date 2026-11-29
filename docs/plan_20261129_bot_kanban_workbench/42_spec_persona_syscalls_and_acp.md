# 42_spec_persona_syscalls_and_acp.md — ペルソナ間連携・内部 `BoardEventBus`・スキル成熟度結線・ACP `_fm_agent_os/*` 拡張 詳細設計書（`REQ-04`, `REQ-05`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-04`, `REQ-05`
- **実測技術根拠**: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md) Q2, Q5 / [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) Q1, Q2
- **本設計書で正式定義する設計項目 ID**: `D-909`, `D-910`, `D-911`, `D-912`, `D-913`, `D-914`

---

## 1. ペルソナ間連携システムコール 3 種（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）

D-909: ペルソナ間連携システムコール 3 種（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）スキーマ・CSpace・再帰禁止契約（[REQ-04]）

`packages/agent_runtime/lib/src/persona_board_syscalls.dart` を新設し、モード B / C の Task Phase セッションにのみ公開する 3 種のシステムコールを実装する。

### 1.1 フェーズ別・モード別公開条件（キャッシュ Prefix 保護）

| 実行条件 | `sys_ask_persona` | `sys_dispatch_card` | `sys_board_transition` |
| :--- | :---: | :---: | :---: |
| **モード A（`agentHomeDir == null`）** | 非公開（呼出時 `EPERM: BOT_MODE_REQUIRED`） | 非公開（同左） | 非公開（同左） |
| **Bootstrap / Retrospective / MemoryConsolidate Phase** | 非公開（`EPERM`） | 非公開（`EPERM`） | 非公開（`EPERM`） |
| **モード B / C 通常 Task Phase（代表・実装・レビュー）** | 公開（`CapRight.llmInfer`） | 公開（`CapRight.vcsTx`） | 公開（`CapRight.vcsTx`） |
| **`sys_ask_persona` 内の短命相談セッション** | **非公開 ＆ 呼出時 `EPERM: RECURSIVE_PERSONA_CONSULT_DENIED`** | **非公開（`vcsTx` なし）** | **非公開（`vcsTx` なし）** |
| **Ring 3 子ワーカー（`explorer`, `workspace_worker` 等）** | 非公開 | 非公開 | 非公開 |

- **`process_syscalls.dart`（CSpace 権限フィルタ・Ring 3 除外）および `KernelBootstrap` / `ContextInspectionService` 登録**:
  - `packages/agent_runtime/lib/src/process_syscalls.dart` の `defaultSyscallRequiredRights` に `'sys_ask_persona': CapRight.llmInfer`, `'sys_dispatch_card': CapRight.vcsTx`, `'sys_board_transition': CapRight.vcsTx` を必ず登録する（これにより `CapRight.vcsTx` を持たない Read-Only 相談セッションや `Explorer` から `sys_dispatch_card` / `sys_board_transition` が機械的に除外される）。
  - 同ファイルの `filterToolSchemasForPcb` における `pcb.ring == ProtectionRing.ring3` 除外リストに **`'sys_ask_persona'`, `'sys_dispatch_card'`, `'sys_board_transition'`** の全 3 種を追加し、Ring 3 子ワーカーへの漏洩を 100% 遮断する。また短命相談セッション構築時には `allSchemas` から `'sys_ask_persona'`（およびカード操作 2 種）を除外して `filterToolSchemasForPcb` に渡す。
  - `KernelBootstrap._buildAllToolSchemasForPhase` および `ContextInspectionService._buildSchemasForInspection` に同一条件（`roots.isBotMode && phase == SessionRunPhase.task` のみ追加；モード A では非追加）で登録する。
- `AcpEventMapper`（`packages/agent_acp/lib/src/acp_event_mapper.dart`）の `mapToolKind` / `formatToolTitle` に以下を追加する：
  - `sys_ask_persona` → `kind: 'think'`, `title: 'Consult @<personaId>'`
  - `sys_dispatch_card` → `kind: 'edit'`, `title: 'Dispatch card: <title>'`
  - `sys_board_transition` → `kind: 'edit'`, `title: 'Board <cardId> -> <toState>'`

### 1.2 各システムコールの厳密な引数・戻り値・バリデーション契約

#### 1. `sys_ask_persona`（同期・Read-Only 専門相談）
- **入力 JSON スキーマ**:
  - `personaId` (`string`, required): 相談先ペルソナ ID（`'default'` または `<agentHomeDir>/profiles/<personaId>` 実在ディレクトリ）。
  - `question` (`string`, required): 非空の質問・相談内容（前後空白除去後 `isEmpty` は `EINVAL: INVALID_ARGS`）。
  - `targetWorkspaceDir` (`string`, optional): 相談時に Read-Only マウントする対象 `.jj` リポジトリパス（省略時は呼び出し元の `workspaceHostRoot`）。
- **バリデーションと最小権限分離**:
  1. モード A での呼び出しは `EPERM: BOT_MODE_REQUIRED`、相談セッション内（`isConsultSession == true`）からの再帰呼び出しは **`EPERM: RECURSIVE_PERSONA_CONSULT_DENIED`**（`recoverable: false`）で拒否する。
  2. `personaId` が不正形式なら `EINVAL: INVALID_PERSONA_ID`、**呼び出し元自身の `personaId` と同一（大文字小文字無視）なら `EINVAL: SELF_CONSULT_NOT_ALLOWED`**、存在しないプロファイルなら `ENOENT: PERSONA_NOT_FOUND` で拒否する。
  3. `targetWorkspaceDir` 明示時は `JjRepositoryIdentity.resolve` で実在 `.jj` リポジトリであることを検証する（失敗時は `EINVAL: NOT_A_JJ_REPO` / `ENOENT`）。
  4. **短命 Read-Only PCB と独立ミニバケット構築**:
     - `ExecutionRootsResolver.resolve(cwd: effectiveTargetDir, agentHomeDir: agentHomeDir, personaId: targetPersonaId)` で対象ペルソナの `{WORKSPACE, SOUL, AGENTS, MEMORY}.md` と 5 階層スキルカタログを合成する。
     - `leadCspace`: **`{CapRight.read, CapRight.vcsRead, CapRight.llmInfer, CapRight.memManage}` のみ**（`writeCow`, `vcsTx`, `exec`, `procSpawn`, `netFetch`, `skillGrow` を一切含めない）。VFS 全体も `readOnlySubpaths: ['/workspace']`（＋他ペルソナ `MEMORY.md`/`journal` の `deniedSubpaths`）で構築する。
     - `quota`: `[D-908]` の相談専用ミニバケット（既定 `maxStepsPerTurn: 6, maxSyscallCountPerTurn: 24, maxTotalTokens: 16384`）を持つ独立 `QuotaConsumption` を割り当てる。
     - `executionPriority`: **`ExecutionPriority.high`**（`ProviderExecutionQueue` 上でバックグラウンド作業にブロックされない）。
     - 相談セッションでは事後内省・テレメトリジョブを発火させず、完了後に一時リソースを即座に `dispose()` する。
- **成功戻り値**:
  ```json
  {
    "personaId": "architect",
    "status": "completed",
    "answer": "<専門ペルソナの最終応答テキスト>",
    "effectiveModel": "openrouter/anthropic/claude-sonnet-4",
    "usage": {
      "stepsExecuted": 2,
      "totalTokensUsed": 3420,
      "uncachedPromptTokensUsed": 910
    }
  }
  ```
  - 実行開始・完了時には `BoardEventBus` / ACP `_fm_agent_os/team_event`（`kind: 'persona_consult_started' | 'persona_consult_completed'`）を発行し、UI の Team Room タイムラインに可視化する。

#### 2. `sys_dispatch_card`（非同期カード起票と即時復帰）
- **入力 JSON スキーマ**:
  - `title` (`string`, required): 非空のカードタイトル。
  - `description` (`string`, required): 作業背景・詳細仕様。
  - `acceptanceCriteria` (`string`, required): 非空の完了受入条件。
  - `assigneePersonaId` (`string`, required): 実装担当ペルソナ ID（実在検査必須、不在時は `ENOENT: PERSONA_NOT_FOUND`）。
  - `reviewerPersonaId` (`string`, optional): 独立レビュアーペルソナ ID（指定時は実在検査必須、かつ `reviewerPersonaId == assigneePersonaId` の同一指定は職務分掌と矛盾するため `EINVAL: REVIEWER_SAME_AS_ASSIGNEE` で早期拒否する）。
  - `cardId` (`string`, optional): 省略時は `card_<連番またはタイムスタンプ短縮ID>` を自動採番。指定時は `validTaskIdPattern` と重複（`EEXIST: CARD_ALREADY_EXISTS`）を検査。
  - `targetWorkspaceDir` (`string`, optional): 省略時は `agentHomeDir`（または呼び出し元リポジトリルート）。指定時は実在 `.jj` リポジトリを検証（非 `.jj` は `EINVAL: NOT_A_JJ_REPO`）。
  - `parentTaskId` (`string`, optional): Stacked 親カード ID（未存在は `ENOENT: CARD_NOT_FOUND`）。
  - `assignedModel` (`string`, optional): `ModelPolicy.validateModel` 検証付きのカード専用モデル指定。
  - `autoStart` (`boolean`, optional, default `true`): `true` なら初期状態を `BoardCardState.ready` とし、`BoardEventBus` へ非同期実行イベントを投入して**カードの LLM 実行完了を待たずに即座にシステムコールを return** する。`false` なら `BoardCardState.backlog` で保存のみ行う。
  - `maxReworks` (`integer`, optional, default `3`), `maxReplans` (`integer`, optional, default `2`)。
  - `budget` (`object`, optional): `{maxTotalTokens?, maxUncachedPromptTokens?, maxCostMicroUsd?}`（`[D-902]` `CardBudget.validate()` で `<= 0` を `EINVAL: INVALID_CARD_BUDGET` 拒否）。
- **成功戻り値**:
  `{"card": <BoardCard.toJson()>, "autoStarted": true}`（呼び出し元ターンはそのままユーザーへの応答生成へ進める）。

#### 3. `sys_board_transition`（職務分掌検査付きボード状態遷移）
- **入力 JSON スキーマ**:
  - `cardId` (`string`, required)
  - `toState` (`string`, required): `BoardCardState.tryParse` で解析（不正値は `EINVAL: INVALID_CARD_STATE`）。
  - `comment` (`string`, optional; `toState == 'in_progress'` 差し戻し時は非空必須 `EINVAL: EMPTY_REWORK_COMMENT`）。
- **強制主体バインド**:
  - 呼び出し元の `actorType` はカーネルが強制的に **`BoardActorType.bot`**、`actorPersonaId` は当該セッションの **`roots.personaId ?? 'default'`** に固定する（LLM 引数から `'human'` や他ペルソナ ID を注入する経路は設けない）。
  - `[D-906]` の `BoardStateMachine` と `BoardCoordinator.transitionCard` を通し、自己承認時は `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` を返す。

---

## 2. 内部 `BoardEventBus` 自律パイプライン・`@persona` ルーティング・観測アンカー

D-910: 内部 `BoardEventBus` 自律パイプライン・`@<personaId>` メンションルーティング・アイドル待機観測アンカー（`TA-P4-05`）（[REQ-04]）

### 2.1 `BoardEventBus` と `BoardExecutionRunner` の自律ディスパッチ遷移表

`BoardCoordinator` 内の非同期ディスパッチャは、`ready`（および差し戻し後の `in_progress`）到着イベントを購読し、以下の決定論的パイプラインを実行する：

1. **着手フェーズ（`ready -> in_progress`）とデーモン ACP 自動結線**:
   - `ActorSessionManager` にデーモン既定のセッション構成・結線フック **`defaultCustomizeConfig`**（`KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?`：`customizeConfig` 省略時または合成ベースとして常時適用）および **`onSessionMaterialized`**（`void Function(ManagedActorSession session, {required bool restored})?`：新規生成・スナップショット復元の双方で発火）を設ける。
   - `AcpServer` は初期化時にこれら 2 フックを `actorManager` へ登録する。これにより、ACP RPC（`session/new`）を介さず `BoardEventBus` / `BoardExecutionRunner` が裏で自動起動する **`card:<cardId>` および `card:<cardId>:review` セッション** に対しても、`AcpServer._customizeBootstrapConfig`（Stage 2/3 子ワーカー `enableStage2Multiprocess: true`・`maxChildProcesses`・`--ollama-url` 等のプロバイダ Base URL・`ModelPolicy`・共有 `stackedTaskManager`・`CardImplementationTrackerHook`）ならびに `AcpEventMapper`（`session/update._meta['fm_agent_os/actor']` ストリーム配信）と `AcpApprovalHandler`（`session/request_permission` 双方向承認中継）が 100% 自動結線される。
   - `card.state == ready && card.assigneePersonaId != null` のとき、カードを `in_progress` に更新保存して `_fm_agent_os/board_event` を発行し、`SessionKey(card.assigneePersonaId!, 'card:${card.cardId}')` セッションを `cwd: card.workspaceRoot`, `agentHomeDir: agentHomeDir`, `ExecutionPriority.normal` で起動する（`card.assignedModel` 指定時は `modelOverride` として渡す）。
   - 初回または再実行プロンプトには、カードタイトル・`description`・`acceptanceCriteria`・成果物出力先 `/workspace/board/cards/${card.cardId}/artifacts/`（外部リポジトリ時は対象リポジトリ作業指示）・および直近の差し戻しコメント（存在する場合）を構造化注入する。
2. **実装 Run 終了時の自動状態分岐**:
   Run 完了直後に `[D-908]` §7.1 の `CardBudget` 増分精算＆ポスト Run 予算超過検査、および `jjDriver.inspectConflictsNonDestructive` によるワークスペースの競合有無・最新 `workingChangeId` 取得を実行し、以下の優先順で遷移させる：
   - **分岐 ①（マージ競合あり `hasConflicts == true`）**: `BoardCardState.conflict` へ遷移・保存し停止する。
   - **分岐 ②（クオータ上限到達：`turnResult.stopReason == StopReason.quotaExceeded`、`error?.code == edquot`、または最終テキスト応答ステップ `canonicalCalls.isEmpty` 完了後のポスト Run 検査で `card.budget` / `pcb.quotaUsage.checkBeforeSyscall(pcb.quota)` が `maxUncachedPromptTokens` / `maxTotalTokens` / `maxCostMicroUsd` 以上に達した場合）**: `[D-908]` に従い `review` へは進めず、ワークスペース変更を保持したまま `BoardCardState.needsInput`（`escalationReason: 'QUOTA_EXCEEDED'`）へ遷移・保存する。
   - **分岐 ③（質問停止 `turnResult.stopReason == StopReason.needsInput`）**: `BoardCardState.needsInput` へ遷移し、`SessionSuspendState.pendingInput` の質問・選択肢・要約と `sessionKey` を `card.pendingInput` に転記して `card.md` へ永続保存する。
   - **分岐 ④（ブロック・再計画要求 `StopReason.blocked` / `StopReason.replanRequired`）**: `[D-906]` §5.2 に従い、`replanRequired` で `replanCount + 1 >= maxReplans` なら `needs_input`、それ以外は `blocked` へ遷移・保存する。
   - **分岐 ⑤（キャンセル `StopReason.cancelled`）**: `BoardCardState.paused` へ遷移・保存する。
   - **分岐 ⑥（通常完了 `StopReason.endTurn` かつ無競合）**:
     - カードを **`BoardCardState.review`** へ遷移・保存する（親カードの場合は Stacked 子孫へのトポロジカル `update-stale` カスケードもここで実行する）。
     - **`card.reviewerPersonaId != null` の場合**: 独立レビューセッション **`SessionKey(card.reviewerPersonaId!, 'card:${card.cardId}:review')`** を `cwd: card.workspaceRoot`, `ExecutionPriority.normal` で自動起動する！レビュープロンプトにはカードの `acceptanceCriteria`、`implementedByPersonaIds`、および `jj diff` 要約を渡し、`sys_board_transition(cardId, toState: 'done' | 'in_progress', comment)` の呼び出しを指示する。
     - **`card.reviewerPersonaId == null` の場合**: 自動レビューは起動せず、`review` レーンで人間（または代表 Bot）の承認を待機する。

### 2.2 チャット入力の `@<personaId>` メンションルーティング規則

`AcpServer`（および `KanbanAcpBridge` からのチャット送信）における宛先ペルソナ解決関数 `resolveChatTargetPersona` を以下のように定義する：

1. **優先 1（明示宛先指定）**: リクエストに非空の `targetPersonaId` が指定されている場合、そのペルソナの実在を検証する（未存在なら `ENOENT: PERSONA_NOT_FOUND` で明示エラー返却）。
2. **優先 2（先頭 `@<personaId>` メンション解析）**: `targetPersonaId` 未指定時、入力テキスト先頭が `RegExp(r'^@([a-zA-Z0-9_-]{1,48})(?:\s+|$)(.*)$', dotAll: true)` にマッチし、かつ第 1 キャプチャが Bot ホーム内に**実在するペルソナ（`'default'` または `profiles/<id>`）**と一致する場合、そのペルソナを宛先として採用する（コード断片の `@override` 等の未存在識別子は誤爆させず優先 3 へフォールスルーする）。
3. **優先 3（既定代表 Bot）**: 上記以外は `'default'` を宛先とする。
- ルーティング先は常に **`SessionKey(resolvedPersonaId, contextId ?? 'chat:main')`** とし、**`ExecutionPriority.high`** で実行する。

### 2.3 テスト容易性・Flaky 防止のための観測アンカー（`TA-P4-05`）

固定 `Future.delayed` に一切頼らず非同期パイプラインを決定論的にテストできるよう、以下の公開 API と RPC フィールドを提供する：

1. **`BoardCoordinator` 公開メソッド・プロパティ**:
   - `Stream<BoardEvent> get events`（`card_created`, `card_transitioned`, `card_run_started`, `card_run_finished`, `card_review_started`, `card_review_finished` を順序保証配信）
   - `int get activeCardRunCount`（現在実行中のカード実装／レビュー Run 数）
   - `int get queuedCardEventCount`（ディスパッチ待機中のイベント数）
   - `bool get isIdle => activeCardRunCount == 0 && queuedCardEventCount == 0;`
   - **`Future<void> waitForIdle({Duration? timeout})`**: 進行中の全カード Run・連鎖起動される自動レビュー Run・およびそれに伴う状態遷移が完了して `isIdle == true` になるまで決定論的に待機する（同様に `BackgroundJobScheduler.waitForIdle()` と組み合わせて内省・テレメトリ完了まで待機可能）。
2. **`_fm_agent_os/status` への露出**:
   - デーモン全体ステータス応答に `'daemonPid': pid`（`TA-P4-02`）および `'board': {'activeCardRuns': ..., 'queuedCardEvents': ..., 'isIdle': ...}` を含める。

---

## 3. カードバインドセッション（`card:*`）のテレメトリ・内省抑止と確定イベント結線

D-911: カードセッション（`card:*`）のターン終了時テレメトリ/3分内省抑止と `done` 昇格・`rework` 失敗回避内省への確定イベント結線（[REQ-04]）

[`bot_kanban_workbench_boundaries.md`](../cheatsheet/bot_kanban_workbench_boundaries.md) §2.2 で特定された「実装ターンが終わった（レビュー前の）時点で `success_count` が `+1` され 3 分タイマーで内省が走ってしまうギャップ」を以下の構造で完全に解消する。

### 3.1 中間ターン終了時の即時更新・アイドル内省の抑止

1. **カードバインド判定**:
   `ManagedActorSession` において `bool get isCardBoundSession => sessionKey.contextId.startsWith('card:');`（`'card:<cardId>'` および `'card:<cardId>:review'` を含む）を定義する。
2. **`ActorSessionManager.runPrompt` / `resumeSession` の分岐**:
   - `session.isCardBoundSession == false`（通常の代表チャット `'chat:main'` 等）の場合：Phase 2〜3 の既存動作（`jobScheduler.onTurnCompleted` による即時 `recordRunOutcome` ＋ 実質ターンの 3 分アイドル内省タイマー）を 100% 維持する。
   - **`session.isCardBoundSession == true` の場合**:
     - `jobScheduler.onTurnCompleted` を**呼ばない**（3 分アイドルタイマーも起動しない）。
     - 代わりに、当ターンで収集された `activatedSkills`（`SkillUsageTrackerHook` 由来）、`frictionEvents`、`editedFiles`、`jjDiffStat`、および最終応答要約を `BoardCoordinator.recordCardTurnTrajectory(...)` へ引き渡し、カードごとの累積軌跡バッファ（実装ペルソナ別に保持）に蓄積する。

### 3.2 `review -> done` および `review -> in_progress` 確定時の正確な発火

`BoardCoordinator.transitionCard` において、状態遷移が `[D-906]` の全ガードを通過して永続確定した直後に以下を実行する（モード B/C のみ；モード A では一切実行しない）：

1. **`review -> done` 確定時（成功確定・自動昇格）**:
   - 当該カードの実装ペルソナ（`card.assigneePersonaId` および `card.implementedByPersonaIds`）が発動した全スキル集合（重複排除）に対し、`BackgroundJobScheduler.recordCardOutcome` → **`SkillTelemetryUpdater.recordRunOutcome(..., succeeded: true)`** を呼び出す。
   - これにより `activated_count + 1`, `success_count + 1` が `<personaDir>/skills/<name>/SKILL.md` に原子的記録され、**`success_count >= 3` かつ成功率 `>= 75%`** に達した `tentative` スキルは自動的に `maturity: verified` へ昇格して `[growth:<personaId>] promote: <name> tentative -> verified (origin: ...)` コミットが確定し、`_fm_agent_os/growth_event`（`kind: 'skill_promoted'`）が配信される。
   - **【重要：本線未コミット `board/cards/*` 巻き込み防止のパス限定コミット規約】**: モード B/C では本線ワーキングコピー `@` 上に `BoardCardStore` が書き出した未コミットの `board/cards/<cardId>/card.md` 等が常時存在する。`SkillTelemetryUpdater._commitPromotionChange`（`packages/agent_drivers/lib/src/skills/skill_telemetry_updater.dart`）では、従来のパス指定なし `jj describe` → `jj new` を廃止し、必ず **`jj --no-pager commit -m "[growth:<personaId>] promote: ..." <昇格した各 SKILL.md の agentHomeDir 相対パス群>`** による **パス限定コミット** を実行する（確定した親チェンジ `@-` の `change_id` を `promotionChangeId` として取得し、`board/cards/*` 等の無関係な未コミット変更は `@` にそのまま無傷で残す）。これにより、後から当該 `[growth:*]` 昇格コミットを `growth_revert` しても `card.md` が削除・巻き戻されたり `GROWTH_REVERT_CONFLICT` を起こしたりすることが構造的に発生しない。
   - 続けて、蓄積されたカード作業軌跡（目標＝カード `title` + `acceptanceCriteria`、`outcome: 'succeeded'`、発動スキル、摩擦履歴、最終 `jj diff --stat`）を `TrajectoryDistiller` で蒸留し、`BackgroundJobScheduler.enqueueCardRetrospective` で即座に永続ジョブキュー（`ExecutionPriority.low`、3 分待ち不要！）へ投入する。
2. **`review -> in_progress`（または差し戻し上限到達による `review -> needs_input`）確定時（差し戻し失敗回避学習）**:
   - 実装ペルソナの発動スキルに対し **`SkillTelemetryUpdater.recordRunOutcome(..., succeeded: false)`** を呼び出し、`activated_count + 1`, `rework_count + 1` を記録する。
   - 発動スキルの中に `maturity == SkillMaturity.tentative` のものが含まれていた場合、蒸留入力の摩擦イベント先頭に **`[Suspect Tentative Skill: <skillName>]`** マーカーとレビュアーの差し戻し `comment` 全文を注入し、`outcome: 'rework_requested'` の失敗回避内省ジョブを `BackgroundJobScheduler` へ即時投入する。

---

## 4. ACP `_fm_agent_os/{persona_*, board_*}` ワークベンチ RPC と再起動 Resume 連動

D-912: ACP `_fm_agent_os/{persona_list, persona_inspect, board_list, board_create, board_transition, board_answer_input}` と再起動 Resume 連動（[REQ-05]）

`packages/agent_acp/lib/src/acp_server.dart` に以下の 6 メソッドを追加する。既存の `_fm_agent_os/stack_{list,create,update,edit,sync}`, `jj_diff`, `tx_squash` および `_onSessionPrompt(boundTask)` は完全後方互換で維持しつつ、`[D-905]` §4.1 の共有 `BoardCoordinator`（`StackedTaskManager` ＆ `BoardCardStore`）へ双方向接続する（`stack_create` / `stack_update` / `stack_edit` / `_onSessionPrompt(boundTask)` 完了時の `review`/`conflict`/`failed` / `tx_squash` の `done` を即座に `BoardCardStore` へ同期保存し、`jj_diff(taskId)` でも `BoardCard` をそのまま解決する）。

### 4.1 ペルソナ一覧・詳細 RPC

1. **`_fm_agent_os/persona_list`**:
   - **引数**: `{ "agentHomeDir"?: string, "sessionId"?: string }`（省略時は `config.defaultAgentHomeDir` または指定セッションの `agentHomeDir`。モード A で `agentHomeDir` が解決できない場合は `{ "botMode": false, "needsBootstrap": false, "personas": [] }` を返す）。
   - **処理・戻り値**:
     - `needsBootstrap = !File(p.join(agentHomeDir, 'SOUL.md')).existsSync()`。
     - `'default'`（ルート）および `<agentHomeDir>/profiles/*`（有効 `personaId` ディレクトリを昇順走査）のそれぞれについて、`PersonaContextLoader`・`SkillDirectoryLoader`・`ModelResolver`（HTTP 通信ゼロ！）を通して以下を返す：
       ```json
       {
         "botMode": true,
         "agentHomeDir": "E:/bot_home",
         "needsBootstrap": false,
         "personas": [
           {
             "personaId": "default",
             "displayName": "Partner Lead",
             "roleDescription": "Root coordinator bot",
             "effectiveModel": "local-ollama/gemma4:12b",
             "manifest": { ... },
             "personalSkillCount": 2,
             "verifiedSkillCount": 1,
             "sharedSkillCount": 1,
             "pendingProposalCount": 0,
             "activeSessions": ["chat:main"]
           }
         ]
       }
       ```

2. **`_fm_agent_os/persona_inspect`**:
   - **引数**: `{ "agentHomeDir"?: string, "personaId": string, "cwd"?: string }`（未存在 `personaId` は JSON-RPC `-32602` / `ENOENT: PERSONA_NOT_FOUND`）。
   - **戻り値**:
     - `personaId`, `manifest` (`PersonaManifest.toJson()`), `effectiveModel`, `modelResolutionReason`
     - `files`: `WORKSPACE.md`（ルート共有）, `SOUL.md`, `AGENTS.md`, `MEMORY.md` のそれぞれについて `{ "exists": bool, "path": string, "charCount": int, "sha256": string?, "content": string }`（`SecretRedactor` マスク済み）
     - `personalSkills`: 各個人スキルの `{ "name", "description", "maturity", "version", "requiredCapabilities", "stats", "bodyMarkdown", "resourceFiles" }`
     - `sharedSkills`: `<agentHomeDir>/shared/skills/*` の同情報一覧
     - `proposals`: `<agentHomeDir>/board/proposals/shared_skill_<personaId>_*.json` を読み取った提案オブジェクト配列

### 4.2 カンバンボード操作・`board_answer_input`（再起動またぎ Resume 連動）RPC

1. **`_fm_agent_os/board_list`**:
   - **引数**: `{ "agentHomeDir"?: string, "cwd"?: string, "sessionId"?: string }`
   - **戻り値**: `{ "mode": "mode_b" | "mode_c" | "mode_a", "cards": [<BoardCard.toJson()>, ...], "isIdle": bool, "activeCardRuns": int }`（初回呼び出し時に未復元であれば `[D-905]` `restoreAndReconcile()` を自動実行する）。
2. **`_fm_agent_os/board_create`**:
   - **引数**: `sys_dispatch_card`（`[D-909]`）と同一フィールド（ただしモード A でも `assigneePersonaId` 省略可で `.agent_os/kanban/cards/<cardId>.json` ＋ `ws-card-<cardId>` を作成可能）。
   - **戻り値**: `{ "card": <BoardCard.toJson()>, "autoStarted": bool }`。
3. **`_fm_agent_os/board_transition`**:
   - **引数**: `{ "agentHomeDir"?: string, "cwd"?: string, "cardId": string, "toState": string, "comment"?: string, "actorType"?: "human" | "bot", "actorPersonaId"?: string }`
   - **処理**: 省略時の `actorType` は `'human'`（Web UI / CLI からの人間操作）とする。`actorType == 'bot'` 指定時は `[D-906]` により `actorPersonaId` が `card.implementedByPersonaIds` に含まれていれば **`EPERM: SEGREGATION_OF_DUTIES_VIOLATION`** エラーを返す。`paused -> in_progress` または `backlog -> ready` 遷移時は `BoardEventBus` が自動実行を開始する。
4. **`_fm_agent_os/board_answer_input`**:
   - **引数**:
     - `cardId` (`string`, required)
     - `answerText` (`string`, required; `selectedOption` も空で両方空の場合は `EINVAL: EMPTY_ANSWER` で拒否)
     - `selectedOption` (`string`, optional)
     - `updatedBudget` (`object`, optional: 予算超過 `QUOTA_EXCEEDED` エスカレーション時に人間が上限を引き上げて再開するための `{maxTotalTokens?, maxUncachedPromptTokens?, maxCostMicroUsd?}`)
     - `wait` (`boolean`, optional, default `false`: Web UI からは `false` で非同期再開して即座に HTTP 応答を返し、テスト等で完了まで待ちたい場合は `wait: true` または `waitForIdle()` を選択可能)
   - **処理フロー（デーモン再起動またぎ Resume 完全保証）**:
     1. 対象カードを検証し、`card.state != BoardCardState.needsInput` なら **`ECONFLICT: CARD_NOT_AWAITING_INPUT`** で拒否する。
     2. `updatedBudget != null` なら `CardBudget.validate()` を通して `card.budget` の上限フィールドを更新する。
     3. 保存されていた `pending = card.pendingInput` を取得し、`card.pendingInput = null`, `card.state = BoardCardState.inProgress` に更新、`discussionLog` に人間の回答を記録して `BoardCardStore.save(card)` する。
     4. **対象セッションの復元と再開（モード B/C とモード A の双方対応）**:
        - モード B/C（`agentHomeDir != null`）では `personaId = card.assigneePersonaId ?? 'default'`, `cwd = card.workspaceRoot`, `agentHomeDir = agentHomeDir`（スナップショット探索先 `stateRootDir = agentHomeDir`）とする。一方 **モード A（`agentHomeDir == null`）では `ActorSessionManager` の保存規約に合わせ `personaId = 'mode_a'`, `cwd = card.workspaceRoot`, `agentHomeDir = null`（スナップショット探索先 `stateRootDir = card.workspaceRoot`）** とし、`contextId` は `pending?.sessionKey` から抽出した `contextId`（省略時 `'card:${card.cardId}'`）を用いる。
        - `ActorSessionManager` 上にインメモリで存在しなくても、**`agent_os_daemon` 再起動後でも `<stateRootDir>/.agent_os/sessions/` の JSONL スナップショットと保持済み隔離ワークスペース `card.workspaceRoot`（同一 `workingChangeId`）から `ActorSessionManager.resumeSession`（または差し戻し/予算上限経由で非 `suspended` 状態だった場合は `openOrRestoreSession` + `runPrompt`）で過去履歴を完全に引き継いで再開実行** し、完了後は `[D-910]` の `BoardEventBus` 終了分岐（`review` 等への遷移）へそのまま合流させる。

---

## 5. ACP `_fm_agent_os/{growth_timeline, growth_revert, skill_promote_shared}`

D-913: ACP `_fm_agent_os/{growth_timeline, growth_revert, skill_promote_shared}`（`jj revert --onto` 2段階無傷保護・提案 JSON 連携）（[REQ-05]）

### 5.1 `_fm_agent_os/growth_timeline` の拡張（`TA-P4-03` 準拠）

- **検索 revset 規則**: `jj 0.47.1` 実機で角括弧 `[` が文字クラス誤認を起こす `glob:` は一切使わず、必ず **`description(substring:"[growth:") | description(substring:"[genesis:")`** を使用する（`TA-P4-03`）。
- **返却ペイロード拡張**:
  - `commits`: 各エントリに `{ "changeId", "commitId", "description", "personaId" (説明文から抽出), "timestamp", "changedFiles": [<jj diff --summary から抽出した変更パス一覧>], "diffStat": string }` を含める。
  - `conflictPendingJobs`: `BackgroundJobStore` 上の `status == conflictPending` ジョブ一覧。
  - `sharedSkillProposals`: `<agentHomeDir>/board/proposals/shared_skill_*.json` の一覧（`status == 'proposed'` 優先）。

### 5.2 `_fm_agent_os/growth_revert`（`GrowthRevertDriver`：並行 `ws-card-*` 無傷の 2 段階ステージング）

`packages/agent_drivers/lib/src/skills/growth_revert_driver.dart` を新設し、`repoLockRegistry.acquire(agentHomeDir)` 排他ロック下で以下の決定論的手順（[`bot_kanban_workbench_boundaries.md`](../cheatsheet/bot_kanban_workbench_boundaries.md) §5 実測済み）を実行する：

- **入力引数**: `{ "agentHomeDir"?: string, "changeId"?: string, "jobId"?: string, "reason"?: string }`（`changeId` か `jobId` のいずれか必須）。
- **ケース A（`jobId` 指定：`conflict_pending` 未統合ジョブの破棄）**:
  1. `BackgroundJobStore` から `jobId` を読み込み、`status == conflictPending` を確認する（それ以外は `ECONFLICT: JOB_NOT_CONFLICT_PENDING`）。
  2. `conflictedChangeId` が存在すれば `jj --no-pager abandon <conflictedChangeId>` を実行し、ジョブ状態を `cancelled` に更新保存する。
- **ケース B（`changeId` 指定：本線統合済み `[growth:*]` チェンジの非破壊逆差分打ち消し）**:
  1. **対象チェンジ検証**: `jj --no-pager log --no-graph -r <targetChangeId> --ignore-working-copy -T commitJsonTemplate` で実在を確認（不在は `ENOENT: CHANGE_NOT_FOUND`）し、`description` に **`[growth:`** が含まれることを検証する。`[growth:` を含まない通常コミットや `[genesis:` コミットが指定された場合は **`EPERM: NOT_A_GROWTH_COMMIT`** で即時拒否し、リポジトリに一切手を触れない。
  2. **本線スナップショットと基準リビジョン特定**:
     - `jj --no-pager log --no-graph -r @ -T commitJsonTemplate`（ワーキングコピー自動スナップショット込み）で本線 `@` の `wcChangeId` を取得し、さらに `@-` の `baseChangeId`（`@-` が存在する場合；`@` が直接親を持つ先端なら `@-`、もし直近の成長コミット自体が `@-` なら `@-` がそのまま先端統合済みコミット）と、実行前の `children(<baseChangeId>)` の `change_id` 集合 `beforeChildren` を取得する。
     - ※ 万一の異常時復旧用に現在の `opId` は控えるが、正常系・競合系ともに **`jj op restore` は使わない**（他カードの `ws-card-*` ワークスペース登録を絶対に巻き戻さないため！）。
  3. **Stage 1（別枝ステージング `jj revert --onto`）**:
     - **`jj --no-pager revert -r <targetChangeId> --onto <baseChangeId>`** を実行する（`jj 0.47.1` 実測確認済み：`backout` は使わない）。
     - 実行後の `children(<baseChangeId>)` から `beforeChildren` と `wcChangeId` を除いた新規生成チェンジ `revChangeId` を特定する。
  4. **Stage 2（First-Class Conflict 非破壊検査と分岐）**:
     - `jj --no-pager log --no-graph -r <revChangeId> --ignore-working-copy -T conflictsJsonTemplate` で `conflict` フラグを検査する。
     - **`conflict == true` の場合（無傷破棄）**:
       - 即座に **`jj --no-pager abandon <revChangeId>`** を実行してステージングコミットを消去する。
       - 本線 `@` も並行稼働中の全カンバンカード `ws-card-*` も **1 バイトも変化しない無傷状態** を保ったまま、構造化エラー **`ECONFLICT: GROWTH_REVERT_CONFLICT`**（`conflictedFiles` と「後続の成長パッチを先に Revert してください」という `hint` 付き）を返す。
     - **`conflict == false` の場合（本線反映）**:
       - 元の `description` から対象 `<personaId>` を抽出し（例: `implementer` または `shared`）、`jj --no-pager describe -r <revChangeId> -m "[growth:<personaId>] revert: <元要約> (reverted: <targetChangeId>)"` を実行する。
       - 本線ワーキングコピー `@`（`wcChangeId`）を `<revChangeId>` の上へ `jj --no-pager rebase -s <wcChangeId> -d <revChangeId>` する。もし本線 `@` 側の未コミット変更と競合した場合も、`<wcChangeId>` を元の `<baseChangeId>` へ `jj rebase -s <wcChangeId> -d <baseChangeId>` ＆ `jj abandon <revChangeId>` で即座に戻して `ECONFLICT: GROWTH_REVERT_CONFLICT` を返す。
       - 無競合を確認後、本線上で `jj --no-pager workspace update-stale` を実行する（他カードの隔離 `ws-card-*` ディレクトリや作業中コミットには一切干渉しない）。
  5. **アクティブセッションへの即時反映と通知**:
     - `ActorSessionManager` 上の該当 `(agentHomeDir, personaId)`（`shared` の場合は全ペルソナ）のアクティブセッションに対してコンテキスト／スキルレジストリの再読込（`reloadSessionContext` / `markPendingContextUpdates`）を行い、打ち消された悪癖スキルが次ターン以降参照されないようにする。
     - `_fm_agent_os/growth_event`（`kind: 'growth_reverted'`, `jjChangeId: revChangeId`）を発行し、`{ "revertedChangeId": targetChangeId, "revertCommitChangeId": revChangeId, "personaId": personaId }` を返す。

### 5.3 `_fm_agent_os/skill_promote_shared`（`SharedSkillPromoter`：Phase 2 提案 JSON 連携・`verified` 検査）

`packages/agent_drivers/lib/src/skills/shared_skill_promoter.dart` を新設し、以下の手順で個人スキルを `<agentHomeDir>/shared/skills/<skillName>/` へ昇格確定させる：

1. **入力引数**: `{ "agentHomeDir"?: string, "personaId": string, "skillName": string }`。
2. **検証（Fail-Closed）**:
   - `personaId` と `SkillRegistry.isValidSkillName(skillName)` を検証（違反は `EINVAL`）。
   - 昇格元 `<personaDir>/skills/<skillName>/SKILL.md`（`personaId == 'default'` なら `<agentHomeDir>/skills/<skillName>/SKILL.md`、それ以外は `<agentHomeDir>/profiles/<personaId>/skills/<skillName>/SKILL.md`）の実在を確認する（不在は **`ENOENT: SKILL_NOT_FOUND`**）。
   - `SkillFrontmatterCodec.parse` で解析し、**`doc.maturity == SkillMaturity.verified || doc.maturity == SkillMaturity.core`** であることを検証する。`maturity == tentative` の場合は提案有無にかかわらず **`EPERM: SKILL_NOT_VERIFIED_FOR_SHARED`** で機械的に拒否する。
   - Kernel Validator 検査（`description` 1〜200 文字改行なし、本文 300 行以内、付随ファイルが `references/`・`templates/`・`scripts/` 配下の安全なテキストファイルのみであること）を通す。
3. **`repoLockRegistry` 排他下での原子的昇格と `[growth:shared]` スナップショット確定**:
   - `<agentHomeDir>/shared/skills/<skillName>/SKILL.md` へ原子的書込を行い、昇格元に `references/`, `templates/`, `scripts/` サブディレクトリが存在する場合は再帰的に `<agentHomeDir>/shared/skills/<skillName>/` 配下へ全ファイルを原子的コピーする。
   - Phase 2 の `SkillMutationDriver.skillProposeShared` が出力した提案ファイル `<agentHomeDir>/board/proposals/shared_skill_<personaId>_<skillName>.json` が存在する場合は、`status: 'promoted'`, `promotedAtUtc: nowUtc` を追記して原子的更新する（提案ファイルを介さず UI から直接 `verified` スキルを昇格させた場合も正常動作させる）。
   - **パス限定コミットによる `[growth:shared]` スナップショット確定（`board/cards/*` 巻き込み防止）**: `[D-911]` §3.2 と同じく、本線 `@` 上にある未コミットの `board/cards/*/card.md` 等を決して巻き込まないよう、パス指定なしの `jj describe` は使わず、必ず **`jj --no-pager commit -m "[growth:shared] promote_shared: <skillName> (from: <personaId>)" shared/skills/<skillName> [board/proposals/shared_skill_<personaId>_<skillName>.json]`** による **パス限定コミット** を実行し、確定した親チェンジ `@-` の `change_id` を取得する（※ [30_requirement.md](./30_requirement.md) `REQ-05` 受入条件 3 の `[growth:shared]` と `description(substring:"[growth:")` 検索および `promote_shared:` 識別のすべてを同時に満たし、かつ直後に当該コミットを `growth_revert` しても `board/cards/*` が 1 バイトも巻き戻されない）。
   - Bot ホーム内の全アクティブセッションの `SkillRegistry` に共有スキルを即時反映し、`_fm_agent_os/growth_event`（`kind: 'skill_promoted_shared'`, `personaId: 'shared'`, `skills: [skillName]`, `jjChangeId`）を通知して結果 JSON を返す。

---

## 6. ストリーム通知のアクター識別メタデータ規約（ACP v1 ルート純度厳守）

D-914: マルチペルソナ並列ストリーム通知の識別属性規約（`session/update._meta["fm_agent_os/actor"]` ルート純度厳守 ＆ イベント通知統一）（[REQ-05]）

### 6.1 `session/update` における `allowedUpdateKeys` 不変条件の厳守

既存テスト `packages/agent_acp/test/acp_server_test.dart`（`"Verify ACP Extensibility: no custom keys at root of any update object"`）との 100% 互換および ACP v1 標準準拠のため、`AcpEventMapper` が送信する**すべての `session/update` 通知**は以下の構造を厳守する：

- **`params['update']` マップのルート直下には、`personaId` / `contextId` / `runPhase` 等のカスタムキーを絶対に置かない**（ルート直下は既存の `sessionUpdate`, `content`, `toolCallId`, `title`, `kind`, `status`, `locations`, `used`, `size`, `cost`, `configOptions`, `entries`, `_meta` のみ）。
- 代わりに、`AcpEventMapper` にアクター属性 `AcpActorDescriptor({required String personaId, required String contextId, required String runPhase})`（モード A 時は `personaId: 'mode_a'`, `contextId: 'session:<id>'`, `runPhase: 'task'`）を保持させ、`_sendUpdate(Map<String, dynamic> update)` の出口で一元的に `update['_meta']` へマージ注入する：
  ```json
  {
    "jsonrpc": "2.0",
    "method": "session/update",
    "params": {
      "sessionId": "sess_0002",
      "update": {
        "sessionUpdate": "agent_message_chunk",
        "content": { "type": "text", "text": "..." },
        "_meta": {
          "fm_agent_os/actor": {
            "personaId": "architect",
            "contextId": "chat:main",
            "runPhase": "task"
          }
        }
      }
    }
  }
  ```
  （既に `update['_meta']` に `fm_agent_os/teamEvent` 等が入っている場合は上書き消去せず同じ `_meta` マップに `'fm_agent_os/actor'` キーを共存マージする）。

### 6.2 拡張イベント通知 3 種の統一アクター属性

`AcpServer` が送信する以下の全 `_fm_agent_os/*` 通知にも、トップレベル（および `actor` オブジェクト）に必ず `personaId`, `contextId`, `runPhase` を含める：
1. **`_fm_agent_os/board_event`**: `{ "eventKind": "created" | "transitioned" | "run_started" | "run_finished" | "needs_input" | "answered", "card": <BoardCard.toJson()>, "personaId": string, "contextId": string, "runPhase": "task" }`
2. **`_fm_agent_os/team_event`**: `{ "eventKind": "persona_consult_started" | "persona_consult_completed" | "card_dispatched" | "mention_routed", "personaId": string, "targetPersonaId"?: string, "contextId": string, "runPhase": "task", "summary": string }`
3. **`_fm_agent_os/growth_event`**（既存 `GrowthEvent.toJson()` 拡張）: 既存フィールド（`agentHomeDir`, `personaId`, `jobId`, `kind`, `skills`, `jjChangeId`, `conflictedFiles?`）に加え、**`'contextId': 'retro:$jobId'`（昇格/Revert 時は `'growth:governance'`）および `'runPhase': 'retrospective'`** を必ず含める。

---

## 7. `30_requirement.md` 受入条件の具体的確認手順（`REQ-04`, `REQ-05`）

### 7.1 `REQ-04` の確認手順（`E1`・イベント完了待機アンカー `TA-P4-05`）

- **テストファイル**: `packages/agent_runtime/test/persona_syscalls_and_event_bus_test.dart`
- **具体的な検証ケースと手順（固定 `sleep` 不使用）**:
  1. **`sys_ask_persona` 正常系・最小権限・異常系**:
     - 代表 Bot（`default`）から `sys_ask_persona(personaId: 'architect', question: '...')` を呼び、`ExecutionPriority.high` で `architect` の `SOUL.md` とスキルカタログを反映した構造化見解が返ることを確認する。
     - 相談中の `architect` に `sys_write_file` / `sys_exec` / `sys_spawn` / `sys_dispatch_card` / **再帰 `sys_ask_persona`** を試行させるモック応答を注入し、ツールスキーマに非公開であること、および直接ゲート実行時にも `EPERM`（再帰時は `RECURSIVE_PERSONA_CONSULT_DENIED`）で 100% ブロックされることを確認する。
     - 自己相談（`default -> default` → `EINVAL: SELF_CONSULT_NOT_ALLOWED`）、未存在 `personaId`（`ENOENT: PERSONA_NOT_FOUND`）、空 `question`（`EINVAL`）、モード A での呼び出し（`EPERM: BOT_MODE_REQUIRED`）を検証する。
  2. **`sys_dispatch_card(autoStart: true)` の非同期即時復帰証明**:
     - `implementer` の LLM Step 1 を `Completer` ゲートでブロック保持した状態で、代表 Bot が `sys_dispatch_card(..., autoStart: true)` を実行する。ゲートを解放する前に代表 Bot のシステムコールと `runTurn` が先に完了復帰し、`activeCardRunCount == 1` であることを確認した上でゲートを解放し、`await boardCoordinator.waitForIdle()` で完走を確認する。未存在ペルソナや非 `.jj` `targetWorkspaceDir` の拒否も併せて検証する。
  3. **`BoardEventBus` 全終端分岐と `@persona` ルーティング**:
     - ① 正常完了＆`reviewerPersonaId: 'reviewer'` 時に自動で `review` → `card:<id>:review` セッション起動 → `done` まで進むこと（`reviewerPersonaId: null` 時は `review` で待機すること）、② `sys_request_input` 時に `needs_input` ＋ `card.md` の `pendingInput` が永続化されること、③ `sys_report_blocked`（および `maxReplans` 到達時）に `blocked` / `needs_input` へ遷移すること、④ 競合発生時に `conflict` へ遷移することを検証する。
     - チャット入力 `'@architect 設計を見て'` が `SessionKey('architect', 'chat:main')` へ、通常文や未知 `'@override とは'` が `SessionKey('default', 'chat:main')` へルーティングされることを検証する。
  4. **スキル成熟度 `tentative -> verified` 昇格と `rework` 内省結線**:
     - `implementer` に `tentative` スキル `my-fix`（初期 `success_count: 2, activated_count: 2`）を持たせ、カード実装で `sys_skill_read('my-fix')` を実行させる。
     - **中間抑止検証**: 実装ターン完了直後（`state == review`、承認前）の時点で `SKILL.md` の `success_count` がまだ `2` のままであり、`hasPendingIdleTimer == false` であることをアサートする。
     - **`done` 昇格検証**: `reviewer` が `review -> done` を確定した後、`await jobScheduler.waitForIdle()` で待機し、`SKILL.md` の `success_count == 3` かつ **`maturity: verified`** に自動昇格し、`jj log -r 'description(substring:"[growth:")'` に昇格コミットと事後内省コミットが記録されていることを確認する。
     - **差し戻し検証**: 別カードで `tentative` スキル発動後に `review -> in_progress` 差し戻しを行い、`rework_count` 加算と内省ジョブ入力への `[Suspect Tentative Skill: ...]` ＆ 差し戻しコメント注入を確認する。
- **実行コマンド**: `mise exec -- dart test packages/agent_runtime/test/persona_syscalls_and_event_bus_test.dart`

### 7.2 `REQ-05` の確認手順（`E1`）

- **テストファイル**: `packages/agent_acp/test/acp_workbench_rpc_test.dart`
- **具体的な検証ケースと手順**:
  1. **`persona_list` / `persona_inspect`**: 未初期化 Bot ホームで `needsBootstrap: true` が返ること、初期化＋サブ Bot＋スキル＋`board/proposals/shared_skill_*.json` 配置後に各ファイル内容・文字数・スキル統計・提案一覧が正確に返ること、未存在 `personaId` がエラー拒否されることを確認する。
  2. **`board_*` ＆ 既存 `stack_*` 互換・再起動またぎ `board_answer_input`**:
     - `board_create` → `board_list` → `board_transition` の正常系・異常系、および既存 `stack_list` / `stack_create` との共存を確認する。
     - サブ Bot が `sys_request_input` で `needs_input` 停止した後、1 つ目の `AcpServer` を `dispose()` して**全く新しい別 `AcpServer` インスタンスを起動**し、`_fm_agent_os/board_answer_input` を呼ぶだけで `.agent_os/sessions/` から履歴復元・同一 `workingChangeId` 上で Resume 完走すること（非 `needs_input` カードへの `ECONFLICT`、空回答の `EINVAL` も含む）を検証する。
  3. **`growth_timeline` / `growth_revert`（並行カード無傷検証）**:
     - `description(substring:"[growth:")` により成長履歴・変更差分・`conflictPendingJobs`・提案一覧が取得できることを確認する（`TA-P4-03`）。
     - **並行カード・本線 `card.md` 無傷テスト**: Bot ホーム本線 `@` に未コミットの `board/cards/card_active/card.md` が存在し、かつ隔離ワークスペース `ws-card-card_active` で作業中ファイルを未コミット編集した状態のまま、`verified` 自動昇格／`skill_promote_shared` 確定および悪癖成長コミット `G1` に対する `_fm_agent_os/growth_revert(changeId: G1)` を実行する。対象成長のスキル変更のみが `[growth:... ] revert:` チェンジで打ち消され、後続の無関係な成長 `G2`・**本線 `@` の `board/cards/card_active/card.md`・および `ws-card-card_active` の作業ファイルと `jj workspace list` が 1 バイトも損なわれず無傷である**ことを検証する。
     - 非 `[growth:*]` コミット指定時の `EPERM: NOT_A_GROWTH_COMMIT`、および後続パッチと競合する `G1` 指定時に `jj abandon` で本線を無傷維持して `ECONFLICT: GROWTH_REVERT_CONFLICT` を返すことを検証する。
  4. **`skill_promote_shared`**:
     - `tentative` スキル指定が `EPERM: SKILL_NOT_VERIFIED_FOR_SHARED`、未存在スキルが `ENOENT` で拒否されることを確認する。
     - `verified` スキル（`references/guide.md` 付き）＋ `board/proposals/shared_skill_implementer_<name>.json` に対して `skill_promote_shared` を呼び、`shared/skills/<name>/SKILL.md` と `shared/skills/<name>/references/guide.md` の生成、提案 JSON の `status == 'promoted'` 更新、および `[growth:shared]` コミット確定を検証する。
  5. **ストリーム通知のアクター識別属性とルートスキーマ純度**:
     - 複数ペルソナ並行実行中に受信した全 `session/update` 通知について、`params['update']` 直下のキーが `allowedUpdateKeys` のみであり、かつ `update['_meta']['fm_agent_os/actor']` に正確な `{personaId, contextId, runPhase}` が入っていること、および `board_event` / `team_event` / `growth_event` にも同 3 属性が含まれることを全件アサートする。
- **実行コマンド**: `mise exec -- dart test packages/agent_acp/test/acp_workbench_rpc_test.dart packages/agent_acp/test/acp_server_test.dart`
