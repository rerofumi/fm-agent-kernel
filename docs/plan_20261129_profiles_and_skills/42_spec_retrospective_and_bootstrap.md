# 42_spec_retrospective_and_bootstrap.md — 永続ジョブ・`TrajectoryDistiller`・`CapRight.skillGrow`・隔離内省・Bootstrap 詳細仕様（`REQ-06`〜`REQ-09`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対応要求**: [30_requirement.md](./30_requirement.md) `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`（および §7.3 注記 3）
- **対象設計 ID**: `[D-808]`, `[D-809]`, `[D-810]`, `[D-811]`, `[D-812]`

---

## 1. 親ターン独立の永続 `BackgroundJobQueue`・発火粒度・再起動回復

D-808: 親ターン独立の永続 `BackgroundJobQueue`（`.agent_os/jobs/`）・発火粒度制御（Clock DI）・再起動回復と `dispose()` 安全停止（`TA-03`）（[REQ-06], [REQ-08], [REQ-10]）

### 1.1 親ターン強制回収（`PARENT_TURN_ENDED`）からの完全独立構造

`LeadAgent.runTurn` の `finally` ブロックにおける `workerHost.terminateActiveChildrenForParent(pcb.pid)` は当該セッションの `KernelProcessTable` 内の Ring 3 子ワーカーのみを回収する。バックグラウンドジョブ基盤はセッションの `KernelBootstrap` 外部（デーモン常駐層の `BackgroundJobScheduler` + `BackgroundJobStore`）に配置し、内省実行時は独立した短命ランタイム `RetrospectiveRunner` を起動するため、親ターンの完了・応答返却・セッション退避に一切巻き込まれず完走する。

### 1.2 永続ジョブ JSON スキーマ（`<agentHomeDir>/.agent_os/jobs/job_<jobId>.json`）

`BackgroundJobStore`（`packages/agent_drivers/lib/src/jobs/background_job_store.dart`）は、一時ファイル書き込み＋`rename` による原子的更新を行い、クラッシュや `dispose()` 時にも破損 JSON を残さない。

```json
{
  "schemaVersion": 1,
  "jobId": "20261129T070512Z_0001_a4c8",
  "kind": "retrospective",
  "status": "pending",
  "agentHomeDir": "E:\\bot_home",
  "personaId": "implementer",
  "originSessionId": "sess_01_9f2b",
  "originTurnRange": [1, 3],
  "triggerReason": "idle_after_task",
  "createdAtUtc": "2026-11-29T07:05:12.104Z",
  "updatedAtUtc": "2026-11-29T07:05:12.104Z",
  "recoveryAttempts": 0,
  "trajectory": { "...": "DistilledTrajectory (SecretRedactor 適用済み)" },
  "result": {
    "action": null,
    "mutatedSkills": [],
    "journalAppended": false,
    "integratedChangeId": null,
    "conflictedChangeId": null,
    "conflictedFiles": [],
    "noopReason": null,
    "errorMessage": null
  }
}
```

- `kind`: `"retrospective" | "memory_consolidate" | "telemetry_only"`
- `status`: `"pending" | "running" | "completed" | "noop" | "conflict_pending" | "failed" | "cancelled"`

### 1.3 発火条件の粒度制御と Clock DI（`REQ-06.2`, `TA-03`）

`BackgroundJobScheduler` は注入可能な時計 `final DateTime Function() clock;`（既定 `DateTime.now`）および設定可能な `final Duration retrospectiveIdleDelay;`（既定 `Duration(minutes: 3)`、`E1` テストでは `Duration(milliseconds: 20)` 等を指定可能）を持つ。

1. **モード A（`agentHomeDir == null`）**: いかなる場合もバックグラウンドジョブを生成しない。
2. **モード B / C の軽量雑談ターン（不発火境界）**:
   - 条件: `toolCallsExecuted <= 1` かつ変更・実行・委譲系システムコール（`sys_write_file`, `sys_edit_block`, `sys_exec`, `sys_spawn`, `sys_tx_squash`, `sys_jj_merge`, `sys_jj_integrate`）実行数 `== 0`、かつ摩擦イベント（`!ok` エラーコール）`== 0`、かつ `/rollback` や明示 `/reflect` でない場合。
   - 動作: **LLM 内省ジョブは生成しない**。ただし当該ターンで `activatedSkills` が 1 件以上あれば、LLM を一切呼ばない `SkillTelemetryUpdater` により `activated_count` / `success_count` / `last_used_at`（および `tentative -> verified` 判定）のみを更新する。
3. **モード B / C の実質タスク完了（アイドル発火）**:
   - 条件: 上記の雑談条件を超える実質作業ターンが完了したとき。
   - 動作: セッションに未蒸留のターン範囲を記録し、`retrospectiveIdleDelay` の間に次の `session/prompt` が到着しなければ `TrajectoryDistiller` で軌跡を抽出して `job_<id>.json`（`status: "pending"`）を保存・起動する（次のプロンプトが到着した場合はタイマーを延長し、一連のタスク区切りで 1 ジョブにまとめて蒸留する。セッション終了・退避時は未蒸留分を即時キュー保存する）。
4. **`/rollback`・手戻りシグナル・明示 `/reflect`（即時発火）**:
   - `_fm_agent_os/tx_rollback` 実行時：直前ターンで発動していた `tentative` スキルがあれば即座に `rework_count` を `+1` し、`suspectTentativeSkills` に格納した上で待機時間ゼロで `retrospective` ジョブをキュー投入する。
   - `_fm_agent_os/reflect`（CLI `/reflect`）実行時：待機中の未蒸留軌跡（または直近タスク軌跡）から即座に `retrospective` ジョブをキュー投入する。

### 1.4 デーモン再起動時の回復と `server.dispose()` 安全停止（`REQ-06.4`, `TA-03`）

1. **起動時回復（`recoverJobsForAgentHome`）**:
   - デーモン起動時（`--bot-home` 指定時）および任意の `agentHomeDir` が初めて `ActorSessionManager` に登録された時点で、`<agentHomeDir>/.agent_os/jobs/job_*.json` を時刻順に走査する。
   - `status == "running"` で中断していたジョブについて：
     - **二重統合防止検査**: `result.integratedChangeId != null`、または Bot ホームの `jj log --ignore-working-copy -r 'description(substring:"job: <jobId>")'` が既存コミットを返した場合は、統合直後のクラッシュと判定して `ws-retro-<jobId>` 残骸のみ掃除し `status: "completed"` に確定する。
     - **未統合ジョブの再スケジュール**: 残存する `ws-retro-<jobId>`（`.agent_os/ws/retro_<jobId>`）があれば `jj workspace forget`＋未統合チェンジ `abandon`＋ディレクトリ削除を実行し、`recoveryAttempts < 2` なら `recoveryAttempts += 1`, `status: "pending"` に原子的更新して再実行キューへ積む（`>= 2` なら無限クラッシュ防止のため `status: "failed"` とする）。
   - `status == "pending"` のジョブはそのまま FIFO キューへ復元する。
2. **`server.dispose()` 時のクリーン中断（`TA-03`）**:
   - `BackgroundJobScheduler.dispose()` は実行中ジョブの `CancellationToken` をキャンセルし、進行中の `RetrospectiveRunner` が `ws-retro-<jobId>` のクリーンアップを終えるのを await した上で、未完了だったジョブを原子的書き込みで `status: "pending"` に戻してから終了する。これにより `job_<id>.json` の破損と孤立ワークスペース残留をゼロにする。

---

## 2. 決定論的 `TrajectoryDistiller` と秘密マスク

D-809: 決定論的 `TrajectoryDistiller`（目標・発動スキル・摩擦イベント・`jj diff --stat` 抽出と `SecretRedactor` マスク）（[REQ-06]）

`TrajectoryDistiller`（`packages/agent_runtime/lib/src/trajectory_distiller.dart`）は LLM 推論を一切使わず、以下の情報を最大 **`maxDistilledTokens = 3200`**（`TokenEstimator` 換算・約 9.6 KB 以内）の構造化データ `DistilledTrajectory` へ決定論的に圧縮し、全文字列に `SecretRedactor` を適用する：

1. **タスク目標と最終結果**: 対象ターン群の初回ユーザー指示（最大 600 文字）、最終応答要約（最大 600 文字）、結果区分（`succeeded | rolled_back | failed`）。
2. **発動スキルと疑義スキル**:
   - `activatedSkills`: `SkillUsageTrackerHook` が記録した `{name, version, sha256, maturity}` 一覧。
   - `suspectTentativeSkills`: ロールバック／手戻りが発生したターンで発動していた `tentative` スキル名リスト。非空の場合、プロンプトレンダリング時に **`[Suspect Tentative Skill: <name>]`** セクションを先頭へ強調出力する（`REQ-08.3`）。
3. **摩擦イベント（`frictionEvents`、最大 16 件・各 400 文字上限）**:
   - `!ok` で失敗したシステムコール（`syscallName`, `errorCode`, `errorReason`, `argsSummary`, エラー詳細）
   - `sys_exec` で `exitCode != 0` となったコマンドと末尾エラー抜粋
   - `AuditDecision.deniedByUser`（ユーザー拒否）
   - `ChildExitStatus.attempts` に記録された Supervisor リトライ失敗履歴
4. **成果差分サマリ**: 変更された `/workspace/...` ファイルパス一覧と `jj diff --stat`（`--ignore-working-copy`）出力（最大 1,200 文字）。

---

## 3. `CapRight.skillGrow` と専用システムコール 7 種および Kernel Validator

D-810: `CapRight.skillGrow` 最小権限分離とスキル・記憶専用システムコール 7 種および Kernel Validator（`SkillMutationDriver`）（[REQ-07]）

### 3.1 `CapRight.skillGrow` の最小権限強制（`capability.dart`, `process_profile.dart`）

1. `enum CapRight` に `skillGrow` を追加する。
2. `CapabilityTable.stage2ForbiddenChildRights` および `stage3ForbiddenChildRights` の双方に `CapRight.skillGrow` を追加し、`stage1LeadAgent` / `stage2LeadAgent` / `stage3LeadAgent` および全 `ProcessProfileId`（`explorer`, `webResearcher`, `workspaceWorker`, `conflictResolver`）の `defaultRights` / `optInRights` / `maxAllowedRights` には一切含めない。
3. `CapRight.skillGrow` は `RetrospectiveRunner`（および睡眠蒸留ランナー）の Ring 2 専属 PCB にのみ付与される。通常セッションや子プロセスが下記 7 システムコールを呼んだ場合、`SyscallGate` Stage 2 が `EPERM: CAPABILITY_DENIED` で即座に遮断する。

### 3.2 スキル・記憶専用システムコール 7 種の引数・戻り値仕様

すべて `SkillMutationDriver`（`packages/agent_drivers/lib/src/skills/skill_mutation_driver.dart`）で実装し、`requiredRight: CapRight.skillGrow` とする。内省ワークスペース `ws-retro-<jobId>` 内の対象ペルソナディレクトリ（モード B は `<wsRoot>`、モード C は `<wsRoot>/profiles/<personaId>`）に対してのみ操作を行う。

| # | システムコール名 | 必須・任意引数 | 正常系戻り値・動作契約 |
| :---: | :--- | :--- | :--- |
| 1 | `sys_skill_noop` | `reason: String`（非空） | `{status: "noop", reason}`。ファイル変更なし。 |
| 2 | `sys_skill_create` | `name: String`, `description: String`, `bodyMarkdown: String`, `requiredCapabilities?: List<String>`, `references?: Map<String, String>` | `<personaRel>/skills/<name>/SKILL.md`（＋付随ファイル）を作成。初期 Frontmatter は強制的に `maturity: tentative`, `version: 1`, `stats: {0,0,0}`。戻り値 `{name, version: 1, maturity: "tentative", virtualPath, sha256}`。 |
| 3 | `sys_skill_patch` | `name: String`, `summaryOfLearning: String`, `updatedDescription?: String`, `oldBlock: String`, `newBlock: String`, `resetToTentative?: bool`, `referenceFiles?: Map<String, String>` | 既存の個人スキル `<personaRel>/skills/<name>/SKILL.md` 本文に対して一意ブロック置換を実行（既存の `stats` は完全保持、`version` を `+1`、`resetToTentative == true` 時は `maturity: tentative` へ戻す）。共有スキルや対象リポジトリスキルへの直接パッチは `EPERM` 拒否。 |
| 4 | `sys_skill_consolidate` | `sourceSkillNames: List<String>`（2 件以上）, `targetName: String`, `updatedDescription: String`, `mergedBodyMarkdown: String`, `requiredCapabilities?: List<String>` | 複数の個人スキルを `targetName`（`maturity: tentative`, `version: 1` または既存 `targetName` の `version + 1`）へ統合し、`targetName` 以外の統合元スキルディレクトリを削除する。 |
| 5 | `sys_skill_propose_shared` | `name: String`, `reason: String` | 個人スキル `<personaRel>/skills/<name>/SKILL.md` の `maturity` が **`verified` または `core`** であることを検証（`tentative` の場合は `EPERM: SKILL_NOT_VERIFIED_FOR_SHARED` で拒否）。`shared/skills/` 実体は一切書き換えず、`<wsRoot>/board/proposals/shared_skill_<personaId>_<name>.json`（または `<personaRel>/proposals/`）に提案レコードのみを作成する。 |
| 6 | `sys_memory_journal_append` | `entryMarkdown: String`（非空、最大 4,000 文字）, `tags?: List<String>` | `<personaRel>/journal/<YYYY-MM-DD>.md`（UTC 日付）末尾へタイムスタンプ見出し付きで追記する（`MEMORY.md` 本体は書き換えない）。 |
| 7 | `sys_memory_consolidate` | `updatedMemoryMarkdown: String` | 睡眠・整理ジョブ許可時（`allowMemoryConsolidate == true`）のみ `<personaRel>/MEMORY.md` を 12,000 文字以内で原子的置換する（日中の通常内省ジョブでは `EPERM: CONSOLIDATE_REQUIRES_SLEEP_JOB`）。 |

### 3.3 Kernel Validator（`SkillMutationDriver`）の機械検証アルゴリズム

検証失敗時はディスクを 1 バイトも変更せず、`recoverable: true` の `SyscallError`（具体的な修正 `hint` 付き）を返却する：

1. **識別子・パス・バイナリ検査**:
   - `!SkillRegistry.isValidSkillName(name)` → `EINVAL: INVALID_SKILL_NAME`。
   - 引数内の NUL バイト混入または不正 UTF-8 → `EINVAL: INVALID_UTF8_OR_NUL`。
   - `references` / `referenceFiles` のキー（相対パス）は、正規化後に `references/<file>`, `templates/<file>`, `scripts/<file>` のいずれかで始まり、`..`・先頭 `/`・`\`・保護セグメント（`.jj`, `.git`, `.agent_os`, `.env*`）を含まず、1 ファイルあたり 64 KiB 以下であること。違反時は `EINVAL: INVALID_SKILL_RESOURCE_PATH`。
2. **CSpace 昇格禁止検査（Ceiling Check）**:
   - `personaAllowedCapabilitiesCeiling`（対象ペルソナの通常 Task Phase CSpace 権限集合から `CapRight.skillGrow` と `CapRight.admin` を除いた集合）を保持する。
   - `requiredCapabilities` の各要素を `SkillRegistry.parseCapabilityName` で解決（未知文字列は `EINVAL: UNKNOWN_CAPABILITY`）し、`personaAllowedCapabilitiesCeiling` に含まれない権限（`skillGrow`, `admin`, または当該ペルソナ非保持の `netRead` / `exec` 等）が 1 つでもあれば **`EPERM: SKILL_CAPABILITY_ESCALATION_DENIED`** で拒否する。
3. **文字数・行数の厳密境界検査**:
   - `description`: 前後空白トリム後に **`1 <= length <= 200`**（`200` 文字は許可、`0` 文字または `201` 文字以上は拒否）かつ改行（`\r`, `\n`）を含まないこと。違反時は `EINVAL: INVALID_SKILL_DESCRIPTION`。
   - `SKILL.md` 本文（偽装 Frontmatter ストリップ後の本文）: `LineSplitter.split(cleanBody).length` が **`1 <= lines <= 300`**（`300` 行ちょうどは許可、`301` 行以上は `EINVAL: SKILL_BODY_TOO_LONG`、詳細を `references/*.md` へ分割するよう `hint` 付与）。
   - `sys_memory_consolidate` の `updatedMemoryMarkdown`（Frontmatter ストリップ後）: **`1 <= length <= 12,000`**（`12,000` 文字ちょうどは許可、`12,001` 文字以上は `EINVAL: MEMORY_CONSOLIDATION_TOO_LARGE`）。
4. **類似スキル乱立防止ガード（英語＋日本語 CJK 対応 Jaccard 類似度）**:
   - `sys_skill_create` 時、`<personaDir>/skills/*` および `<agentHomeDir>/shared/skills/*` の既存スキル全件と照合する。
   - 小文字 `name` 完全一致に加え、以下の決定論的トークン集合で類似度を計算する：
     - `wordTokens(s)`: 小文字化し `[._\-\s/]+` で分割した長さ 2 以上の ASCII/単語トークン集合。
     - `mixedTokens(s)`: `wordTokens(s)` に加え、空白を含まない日本語・CJK 文字列（Unicode `>= 0x3000`）の連続 2 文字（Character Bigram）を加えた集合。
     - `nameSim = jaccard(wordTokens(newName), wordTokens(existing.name))`
     - `descSim = jaccard(mixedTokens('$newName $newDesc'), mixedTokens('${existing.name} ${existing.description}'))`
   - `existing.name.toLowerCase() == newName.toLowerCase() || nameSim >= 0.60 || descSim >= 0.55 || (nameSim >= 0.40 && descSim >= 0.40)` のいずれかを満たす既存スキルが存在する場合、**`EEXIST: SIMILAR_SKILL_EXISTS`**（`details: {'similarSkills': [...]}`、`hint: 'Use sys_skill_patch on the existing skill instead of creating a duplicate.'`）を返す。
5. **Frontmatter 偽装ストリップと Kernel 専用統計シリアライズ**:
   - LLM が `bodyMarkdown` / `newBlock` / `mergedBodyMarkdown` の先頭に `---\nmaturity: verified\nstats: ...\n---` を含めて渡しても、`SkillFrontmatterCodec.stripLeadingFrontmatter` が無条件に除去する。
   - ディスクへ書き出す `SKILL.md` の YAML Frontmatter は `SkillFrontmatterCodec.encode` のみが生成し、`maturity`, `version`, `stats`（`activated_count`, `success_count`, `rework_count`, `last_used_at`, `last_updated_at`）の整合性を 100% カーネル側で保護する。

---

## 4. 隔離 `RetrospectiveRunner`・`[growth:<personaId>]` 本線統合・成熟度自動昇格・CLI 成長確認

D-811: 隔離 `RetrospectiveRunner`（`ws-retro-<jobId>`）・`[growth:<personaId>]` 本線統合・`tentative -> verified` 自動昇格・ACP 通知＆CLI 成長コマンド（`TA-03`）（[REQ-08], [REQ-10]）

### 4.1 `RetrospectiveRunner` の隔離ワークスペース実行と確実な回収

1. **起動構成**:
   - `JjRepositoryLockRegistry` 共有ロックを持つ `JjDriver` を通じて、Bot ホームの現在確定ヘッド（本線 `@` が `empty == true` なら `@-`、`empty == false` なら `@`）から `--no-colocate` 隔離ワークスペース **`ws-retro-<jobId>`**（`<agentHomeDir>/.agent_os/ws/retro_<jobId>`）を切り出す。
   - PCB 構成: `ProtectionRing.ring2`、CSpace `{read, vcsRead, llmInfer, memManage, skillGrow}`、`VfsNamespace` は `[D-804]` の Retrospective ACL（他ペルソナ領域 `deniedSubpaths`、一般ファイル書込不可）、`ExecutionPriority.low`（`[D-816]`）、最大ステップ上限 `maxStepsPerTurn = 12`。
   - Segment 0 / 初回入力: 対象ペルソナの `SOUL.md` / `AGENTS.md` ＋ `AgentPrompts.retrospectiveInstruction` ＋ `DistilledTrajectory`（`[Suspect Tentative Skill: <name>]` 含む）＋ 既存の個人・共有スキル目次を注入する。
   - **終了契約**: 最低 1 回の `sys_skill_*`（または `sys_memory_*`）呼び出しを求める（未呼び出しで応答終了しようとした場合は 1 回だけリマインダを返し、それでも変更がなければ `noop` 扱いとする）。
2. **`finally` での 100% 回収保証**:
   - 正常統合・`sys_skill_noop`・LLM エラー・キャンセル（`dispose()` 含む）の**すべての経路**で、`finally` ブロックにて `jj workspace forget ws-retro-<jobId>` と `.agent_os/ws/retro_<jobId>` ディレクトリ削除（未統合かつ非競合時は一時チェンジ `abandon` も含む）を確実に実行する。

### 4.2 `[growth:<personaId>]` コミット規約と無汚染本線統合手順

1. **`noop` / 無変更時**: `SkillMutationDriver` による変更が 0 件（または `ws-retro-<jobId>` の `@` が `empty == true`）の場合、本線へは一切コミットを作らず `ws-retro-<jobId>` を破棄して `status: "noop"` で完了する（`REQ-08.2`）。
2. **変更あり時の本線統合（`JjRepositoryLockRegistry` クリティカルセクション内）**:
   - コミット説明文を均一フォーマット：
     `[growth:<personaId>] <action>: <targetSummary> (origin: <originSessionId>, job: <jobId>)`
     （例: `[growth:default] create: jj-pointer-check (origin: sess_01_9f2b, job: 20261129T070512Z_0001_a4c8)`）で `ws-retro-<jobId>` のチェンジ `R_retro` に `jj describe` する。これは `jj log -r 'description(glob:"[growth:*")'` に確実にマッチする。
   - 本線 `@`（`M_now`）をスナップショットし、内省実行中に本線が動いていた場合は**先に `ws-retro-<jobId>` 側で `R_retro` を本線基準リビジョンへ `jj rebase` して `inspectConflictsNonDestructive(rev: R_retro)` を実行**する（`[D-814]` で詳述）。
   - `hasConflicts == false` であることを確認した上で、本線空 `@` を `R_retro` の上へ `jj rebase -s <M_now> -d <R_retro>`（本線 `@` が非空だった場合は `jj new <R_retro>`）し、本線のワーキングコピーを更新して `ws-retro-<jobId>` を忘却・削除する。
   - 統合完了後、同一 `personaId` のアクティブ対話セッションが存在すれば、Segment 0 は変えずに `SkillRegistry.withLiveLearnedSkill` でオーバーレイ登録＋次ターン用 `[Growth Notice]` をキューイングし、ACP 通知 `_fm_agent_os/growth_event` を送出する。

### 4.3 `tentative -> verified` 成熟度自動昇格（`SkillMaturityEvaluator` & `SkillTelemetryUpdater`）

[30_requirement.md](./30_requirement.md) §7.3 注記 3 に従い、Phase 4 の `BoardStateMachine` に依存せずセッションのターン完了／ロールバックイベント単体で完結動作する（Phase 4 ではカンバン遷移からも同じメソッドを呼ぶだけで統合できる）。

1. **純粋昇格判定式（`SkillMaturityEvaluator.evaluate` in `agent_kernel`）**:
   ```dart
   static bool shouldPromoteTentativeToVerified({
     required SkillMaturity currentMaturity,
     required SkillTelemetryStats stats,
   }) {
     if (currentMaturity != SkillMaturity.tentative) return false;
     if (stats.successCount < 3) return false;
     final total = math.max(
       stats.activatedCount,
       stats.successCount + stats.reworkCount,
     );
     if (total <= 0) return false;
     final successRate = stats.successCount / total;
     return successRate >= 0.75;
   }
   ```
   - 境界値確認:
     - `(activated: 2, success: 2, rework: 0)` → `successCount == 2 < 3` → **`tentative` 維持**
     - `(activated: 3, success: 3, rework: 0)` → `3 >= 3 && 1.0 >= 0.75` → **`verified` 昇格**
     - `(activated: 4, success: 3, rework: 1)` → `3 >= 3 && 0.75 >= 0.75`（**75.0%**） → **`verified` 昇格**
     - `(activated: 6, success: 4, rework: 2)` または `(activated: 3, success: 2, rework: 1)` → **66.7% < 75.0%** → **`tentative` 維持**
2. **テレメトリ更新と昇格コミット（`SkillTelemetryUpdater` in `agent_drivers`）**:
   - セッションの 1 Run（ターン）がエラー・ロールバックなしで完了した際、当該 Run で発動した個人スキルごとに `activated_count += 1`, `success_count += 1`, `last_used_at = nowUtc` を更新する（直後に `/rollback` が実行された場合は当該ターン分の `success_count` を `-1` 補正して `rework_count += 1` とする）。
   - `shouldPromoteTentativeToVerified` が `true` となった場合、`SKILL.md` Frontmatter の `maturity` を `verified` に更新し、Bot ホームに `[growth:<personaId>] promote: <skillName> tentative -> verified (origin: <sessionId>)` チェンジを記録して `_fm_agent_os/growth_event`（`kind: "skill_promoted"`）を通知する。

### 4.4 ACP 成長確認メソッド・通知および CLI コマンド（`TA-03` 対応）

1. **`_fm_agent_os/reflect`（および CLI `/reflect`）**:
   - 引数: `{sessionId: String, wait?: bool}`（**既定 `wait: true`**）。
   - `wait: true`（CLI `/reflect` の既定動作）のとき、対象内省ジョブの実行・本線統合・**`ws-retro-<jobId>` ディレクトリ削除完了まで待機**してから `{jobId, status, action, mutatedSkills, integratedChangeId, workspaceCleanedUp: true}` を返却する（`TA-03`：CLI バッチ実行や `E2` テストで `sleep` ポーリング不要で直後に `/skills`・`/growth`・`jj log` を検証可能）。
2. **`_fm_agent_os/skills_list`（CLI `/skills`）**: 可視スキル一覧（`name`, `maturity`, `scope`, `version`, `stats`, `description`）を返却・整形表示する。
3. **`_fm_agent_os/growth_timeline`（CLI `/growth`）**: `jj log --no-graph --ignore-working-copy -r 'description(glob:"[growth:*") | description(glob:"[genesis:*")'` のコミット一覧と `BackgroundJobStore` 内の `conflict_pending` ジョブ一覧を返却・整形表示する。
4. **`_fm_agent_os/context_reload`（CLI `/reload`）**: セッションの `CompiledContextSnapshot` と `SkillRegistry` を最新ディスク状態から再構築し、新しい `snapshotGeneration` と可視スキル数を返却する。
5. **ACP 通知 `_fm_agent_os/growth_event`**: `{agentHomeDir, personaId, jobId, kind: "skill_created" | "skill_patched" | "skill_consolidated" | "skill_promoted" | "journal_appended" | "noop" | "conflict_pending", skills: [...], jjChangeId}` を `JsonRpcPeer.sendNotification` で配信する。

---

## 5. 未初期化 Bot ホームの Bootstrap（誕生）モード

D-812: 未初期化 Bot ホームの Bootstrap（誕生）モード・`sys_persona_bootstrap_commit` 再入防止と次ターン自動遷移（`TA-07`）（[REQ-09]）

### 5.1 未初期化検知と Bootstrap 起動構成

1. **自動発火条件**: `ExecutionRoots.mode == ExecutionMode.modeB`（`agentHomeDir != null && personaId == 'default'`）かつ `!File(p.join(agentHomeDir, 'SOUL.md')).existsSync()` の場合、セッションは自動的に `SessionRunPhase.bootstrap` で起動する。
2. **Segment 0 と公開ツール**:
   - Segment 0 には `AgentPrompts.bootstrapGenesisInstruction`（ユーザーと対話して Bot の名前・性格・口調・役割方針・初期記憶をまとめ、`sys_persona_bootstrap_commit` で確定させる案内）を注入する。
   - ツールには `sys_persona_bootstrap_commit`（＋読み取り系確認ツール・`sys_request_input`）を公開し、通常の `sys_write_file` / `sys_edit_block` / `sys_exec` は非公開（かつ `VfsNamespace` `readOnlySubpaths: ['/workspace']` で保護）とする。

### 5.2 `sys_persona_bootstrap_commit` の検証・再入防止・次ターン遷移（`TA-07` 必須要件）

`BootstrapCommitDriver`（`packages/agent_drivers/lib/src/skills/bootstrap_commit_driver.dart`）は以下の順序で動作する：

1. **初期化済み・サブ Bot 再入拒否ガード（最優先検査、`TA-07`）**:
   - `personaId != 'default'` の場合 → `EPERM: BOOTSTRAP_ONLY_FOR_DEFAULT_PERSONA`（`recoverable: false`）。
   - ドライバ内部の `_committed == true` **または** `File(p.join(agentHomeDir, 'SOUL.md')).existsSync() == true` の場合 → **`EPERM: BOOTSTRAP_ALREADY_COMPLETED`**（`recoverable: false`）で即座に拒否する。これにより、既に初期化済みの Bot ホームだけでなく、**Bootstrap 成功と同一ターン内の Step `s+1` で LLM が誤って 2 回目の `sys_persona_bootstrap_commit` を呼んだ場合も確実に `EPERM` で拒否**される。
2. **引数バリデーション**:
   - `soulMarkdown`（上限 `8,000` 文字）、`agentsMarkdown`（上限 `16,000` 文字）、`memoryMarkdown`（上限 `12,000` 文字）がいずれも `trim()` 後非空の有効な UTF-8 文字列（NUL バイトなし）であること。任意の `workspaceMarkdown` 指定時は `12,000` 文字以内であること。違反時はファイルを 1 つも書かずに `EINVAL: INVALID_BOOTSTRAP_CONTENT`（`recoverable: true`）を返す。
3. **原子的書き出しと `[genesis:default]` コミット確定**:
   - `JjRepositoryLockRegistry` 共有ミューテックス内で `<agentHomeDir>` 直下に `SOUL.md`, `AGENTS.md`, `MEMORY.md`（および非空時は `WORKSPACE.md`）を原子的書き出しする。
   - `jj describe -m "[genesis:default] Initialize partner bot persona"` でスナップショットを確定させ、続けて `jj new -m "agent-os: working change"`（または空 `@` 作成）を実行して `[genesis:default]` を不変の親チェンジ `@-` として確定させる。
   - `_committed = true` を記録し、セッションの `pendingBootstrapTransition = true` フラグを立てる。
4. **ターン内キャッシュ維持と次ターン開始境界での Mode B 自動遷移（`TA-07`）**:
   - コミットが成功した当該ターンの残りステップでは Segment 0 を変更せずそのまま応答を完了させる。
   - **次の `session/prompt` 開始境界**（または `/reload` 実行時）で、セッションは `pendingBootstrapTransition == true` を検知し、生成された `{WORKSPACE, SOUL, AGENTS, MEMORY}.md` を読み込んで通常の **Mode B (`SessionRunPhase.task`)** 用の `CompiledContextSnapshot`（`generation: 2`）・Mode B `VfsNamespace`（`SOUL.md` 等が `readOnlySubpaths` 保護された状態）・通常 Mode B ツール群（`sys_persona_bootstrap_commit` 除外）へ自動遷移する。
   - コミット完了前にセッションやデーモンが終了した場合は `SOUL.md` が存在しないため、次回起動時も安全に Bootstrap モードから再開できる。

---

## 6. 異常系・失効境界と受入条件の具体的確認手順（`REQ-06`〜`REQ-09`）

達成条件の正本は [30_requirement.md](./30_requirement.md) §2 に置く。各 REQ の具体的な確認手順は以下の通りである。

| REQ ID | 確認区分 | 具体的な確認対象・テストケース・実行コマンドと期待結果 |
| :--- | :---: | :--- |
| **`REQ-06`** | `E1` | `packages/agent_runtime/test/background_job_queue_and_distiller_test.dart`（新規）：<br>1. `LeadAgent.runTurn` 完了＋`PARENT_TURN_ENDED` 子ワーカー強制回収後も、キュー投入された内省ジョブが独立して `completed` まで完走すること。<br>2. モード A 不発火、モード B/C 単発雑談（ツール 0〜1 回）での LLM ジョブ不発火（非 LLM カウンタ更新のみ）、Clock DI（ミリ秒設定）による実質タスク完了後アイドル発火、`/rollback` 即時発火の境界検証。<br>3. `TrajectoryDistiller` による目標・`activatedSkills`・摩擦イベント・`jj diff --stat` のトークン上限内抽出と `SecretRedactor` による `<REDACTED>` マスク検証。<br>4. `status: "running"` のまま中断した `job_*.json`（未統合ケースと統合直後ケースの双方）に対する起動時回復・`ws-retro-*` 清掃・二重統合ゼロ検証、および `dispose()` 時の JSON 非破損確認（`TA-03`）。 |
| **`REQ-07`** | `E1, E3` | `packages/agent_drivers/test/skill_mutation_validator_test.dart`（新規）：<br>1. 7 システムコール全種の正常系動作検証。<br>2. 通常 `LeadAgent` / Ring 3 子 PCB（`CapRight.skillGrow` 非保持）からの呼び出しがすべて `EPERM: CAPABILITY_DENIED` で拒否されること。<br>3. 境界値・異常系：`description` `200` 文字成功 / `201` 文字・空・改行入り `EINVAL`、`SKILL.md` 本文 `300` 行成功 / `301` 行 `EINVAL: SKILL_BODY_TOO_LONG`、`sys_memory_consolidate` `12,000` 文字成功 / `12,001` 文字 `EINVAL`、CSpace 上限外要求（`skillGrow`, `admin`, 非保持権限）の `EPERM: SKILL_CAPABILITY_ESCALATION_DENIED`、英語＆日本語類似スキルの `EEXIST: SIMILAR_SKILL_EXISTS`、`tentative` スキルの `propose_shared` `EPERM` 拒否、LLM 本文内の偽装 `maturity: verified` / `stats` Frontmatter 強制ストリップ、不正リソースパス `EINVAL`。<br>4. `E3`: `stage1/2/3LeadAgent` および全 `ProcessProfileId.maxAllowedRights` に `CapRight.skillGrow` が含まれず、`stage2/3ForbiddenChildRights` に含まれることをコード・テストで確認。 |
| **`REQ-08`** | `E1, E2` | `packages/agent_runtime/test/retrospective_runner_and_maturity_test.dart`（新規）：<br>1. `RetrospectiveRunner` による `ws-retro-<jobId>` 切り出し → `sys_skill_create` → `[growth:<personaId>]` 本線統合 → `ws-retro-<jobId>` 消滅 → 次 Run Tier 1 `<skill_catalog>` 反映（＋同一セッションでの `[Growth Notice]` & 即時 `sys_skill_read` 成功 `TA-06`）。<br>2. `sys_skill_noop` 時の空コミット非生成＆`ws` 回収、異常失敗時の本線無傷＆`ws` 回収。<br>3. `tentative -> verified` 昇格境界：`success_count` `2 -> 3` および成功率 `66.7%`（維持）vs `75.0%`（昇格）の検証、ならびに `/rollback` 時の `rework_count` 加算と `[Suspect Tentative Skill: <name>]` 注入検証。<br>4. **`E2`**: ビルド済み `agent_os_daemon.exe` + `acp_cli_client.exe`（ローカル HTTP ハーネス `--ollama-url`）で `--bot-home` 実質タスク実行 → `/reflect`（`wait: true` 待機完了） → `.agent_os/ws/retro_*` が残存ゼロであること、`/skills`・`/growth`・`jj log -r 'description(glob:"[growth:*")'` に `[growth:default]` が現れ、次セッションの `context inspect` で `<skill_catalog>` に反映されることを実観測する。 |
| **`REQ-09`** | `E1, E2` | `packages/agent_runtime/test/persona_bootstrap_genesis_test.dart`（新規）：<br>1. `SOUL.md` 不在の `jj` リポジトリでの Bootstrap 自動起動、`sys_persona_bootstrap_commit` 成功による `{SOUL, AGENTS, MEMORY}.md` 生成と `[genesis:default]` コミット確定。<br>2. **`TA-07` 検証**: 同一ターン内の 2 回目呼び出しおよび初期化済みリポジトリ／サブ Bot での呼び出しが `EPERM` 拒否され、当該ターン中は Segment 0 不変のまま、次ターン開始境界で自動的に Mode B（`readOnlySubpaths` 保護有効）へ遷移すること。空文字・文字数超過時の `EINVAL` と未コミット終了時の再起動やり直し可能性の確認。<br>3. **`E2`**: 新規 `jj git init --colocate` 空リポジトリに `acp_cli_client.exe --bot-home <newBotRepo>` で接続し、Bootstrap コミット後に `[genesis:default]` チェンジが確定し次ターンから代表 Bot として応答することを実観測する。 |
