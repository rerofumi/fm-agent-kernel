# 20_app_requirement.md — 利用場面・代表操作・成功結果・スコープ定義（マルチペルソナ Bot・自己進化スキル・常駐アクター基盤）

- **プラン**: `docs/plan_20261129_profiles_and_skills/`
- **当初要望・背景**: [10_claim.md](./10_claim.md)
- **詳細要求・受け入れ条件（正本）**: [30_requirement.md](./30_requirement.md)
- **マスター計画参照**: [00_nextplan.md](./00_nextplan.md)
- **進捗正本**: [90_status.md](./90_status.md)

---

## 1. 対象環境・前提条件

- **実行 OS**: Windows 11 (64-bit) — `sys_exec` の Win32 Job Object FFI（`kernel32.dll`）および NTFS パス正規化・シンボリックリンク検査を含む。
- **ツールチェイン**:
  - `mise` + Dart SDK `3.14.1`（Pub Workspaces 4 パッケージ構成: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`）
  - Jujutsu (`jj`) `0.46.0`（colocated リポジトリ、`workspace add --no-colocate`、`--ignore-working-copy` / `--at-op`、First-Class Conflicts 対応）
- **対象バイナリ（単体 AOT `.exe` 3 本）**:
  - `build/agent_os_daemon.exe`（ACP v1 `stdio` JSON-RPC 2.0 サーバー）
  - `build/acp_cli_client.exe`（対話 REPL・バッチ実行・`context inspect` 診断クライアント）
  - `build/acp_kanban_app.exe`（Pure-Wire ローカル Web カンバンクライアント：今回は既存機能と純粋性 `E3-4` の非回帰を維持し、3 ペイン統合 UI 拡張は Phase 4 後続移管）
- **LLM プロバイダ環境**:
  - 計 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`）の既存ドライバとプロンプトキャッシュ最適化を維持する。
- **リポジトリ前提**:
  - 作業対象ディレクトリ（`targetWorkspaceDir`）および Bot ホーム（`agentHomeDir` 指定時）の双方に `.jj` リポジトリが存在することを必須前提とする（非 `jj` ディレクトリへのフォールバックによる安全保証の緩和は行わない）。

---

## 2. 運用モードと代表利用シナリオ（現行動作 vs 変更後の成功結果）

### シナリオ S1: モード A（通常 CLI / ACP コーディングエージェント）での規約・スキル自動適用と完全後方互換（`REQ-01`, `REQ-03`, `REQ-04`, `REQ-13`）
- **利用者・場面**: 開発者が `--bot-home` を指定せず、通常の開発対象 `jj` リポジトリに対して `acp_cli_client.exe --cwd <targetRepo>` または ACP `session/new(cwd: <targetRepo>)` を起動する。
- **代表入力・操作**:
  1. `AGENTS.md` も `.agents/skills/` も持たない既存リポジトリでセッションを起動し、通常のファイル編集・テスト・子プロセス委譲を実行する。
  2. `<targetRepo>/AGENTS.md`（HTML コメントや Frontmatter を含む）と `<targetRepo>/.agents/skills/<skill>/SKILL.md` を配置したリポジトリでセッションを起動する。
- **現行動作**:
  - `AGENTS.md` や `.agents/skills/` は自動探索されず、`<cwd>/.agent_os/skills`（または `--skills-dir` / `AGENT_OS_SKILLS_DIR`）のみがマウントされる。Tier 1 スキルカタログもシステムプロンプトへ自動注入されない。
- **変更後の成功結果**:
  1. `AGENTS.md` / `.agents/skills/` が存在しないリポジトリでは空スロットがタグごと省略され、既存の 32 システムコール・全テストが 100% 後方互換で動作し、事後内省ジョブも一切発火しない。
  2. 存在する場合は `SOUL.md` や `MEMORY.md` を探索しないまま、`<targetRepo>/AGENTS.md` が前処理を経て `<project_rules>` スロットに、`.agents/skills/` と `.agent_os/skills/` の権限適合スキルが `<skill_catalog>`（Tier 1）および `/skills` マウントに自動反映される。

### シナリオ S2: モード B / C での Bot ホーム隔離ワークスペース vs 外部開発リポジトリのマウントと誤読防止（`REQ-01`, `REQ-03`, `REQ-04`）
- **利用者・場面**: 利用者が専用 `jj` リポジトリ（`botRepo`）を `--bot-home <botRepo>` として指定し、ルート代表 Bot（`default`）または専門サブ Bot（`--persona implementer` 等、`botRepo/profiles/implementer/`）を起動する。
- **代表入力・操作**:
  1. **ケース 2a（Bot ホーム派生ワークスペース作業）**: `botRepo/.agent_os/ws/ws-card-01`（`botRepo` から切り出した `jj workspace`）を `cwd`（`targetWorkspaceDir`）としてサブ Bot `implementer` を起動する。ワークスペース内には代表 Bot 用のルート `AGENTS.md` と `skills/` が存在する。
  2. **ケース 2b（外部開発リポジトリ作業）**: `.agent_os/.env` を持たない別ディレクトリの開発リポジトリ `extRepo` を `--cwd <extRepo> --bot-home <botRepo> --persona implementer` で指定して起動する（API キーや `models.json` は `botRepo/.agent_os/` にのみ配置）。
- **現行動作**:
  - `--bot-home` / `--persona` の概念がなく、別リポジトリを `--cwd` に指定すると `<extRepo>/.agent_os/.env` に API キーをコピーするか親プロセス環境変数へ設定し直す必要がある。また単純なパス比較で実装すると、ケース 2a でサブ Bot が代表 Bot の `AGENTS.md` や `./skills/` を対象プロジェクトのものと誤認して人格・役割混線を起こす。
- **変更後の成功結果**:
  1. **ケース 2a**: `.jj/repo` 実体解決により `isTargetDerivedFromAgentHome == true` と判定され、サブ Bot `implementer` は `botRepo/WORKSPACE.md` ＋ `profiles/implementer/{SOUL,AGENTS,MEMORY}.md` ＋ `profiles/implementer/skills` ＋ `botRepo/shared/skills` のみを読み込み、ワークスペース内の代表 Bot 用 `AGENTS.md`（`project_rules`）およびルート `./skills/` を一切誤読しない。
  2. **ケース 2b**: `isTargetDerivedFromAgentHome == false` と判定され、サブ Bot の人格・役割・個人スキル・共有スキルに加えて `extRepo/AGENTS.md`（`<project_rules>`）と `extRepo/.agents/skills/` が合成される。さらに `.env` と `models.json` は `extRepo/.agent_os/` 不在時に `botRepo/.agent_os/` へ透過フォールバックする一方、`exec_policy.json` はセキュリティ境界維持のため `botRepo` から `extRepo` へ無条件には持ち込まれず、監査ログは `botRepo/.agent_os/logs/<sessionId>/` に `personaId` 付きで一元記録される。

### シナリオ S3: `context inspect` による LLM 不要の合成・モデル解決・トランケート診断（`REQ-03`, `REQ-05`）
- **利用者・場面**: 利用者または開発者が、LLM トークンを一切消費せずに各モード・各ペルソナのコンテキスト合成結果、スキル優先解決、実効モデルを確認したい場面。
- **代表入力・操作**:
  - CLI `acp_cli_client.exe context inspect --bot-home <botRepo> --persona architect --cwd <extRepo> --json`、対話 REPL 内の `/context`、または ACP `_fm_agent_os/context_inspect` を実行する（一部スロットに文字数上限超過ファイルや重複スキルを含める）。
- **現行動作**: コンテキスト合成の事前診断手段がなく、実際に LLM ターンを実行して `llm_io.jsonl` 等から推測するしかない。また `ModelResolver` にペルソナ推奨モデルの優先度層がない。
- **変更後の成功結果**:
  - LLM 呼び出しゼロで本番と完全に同一のローダー・`ContextAssembler`・`SkillDirectoryLoader`・`ModelResolver` が走り、`ExecutionRoots`（`isTargetDerivedFromAgentHome` 含む）、6 スロットの採用元パス・SHA-256・文字数・推定トークン数・トランケート有無、可視スキル一覧とスキップ理由（`DUPLICATE_SHADOWED` 等）、6 段階優先順（`turnOverride > sessionSelected > cliExplicitModel > personaPreferredModel > startupFallbackModel > defaultModelId`）による実効モデルと採用理由、プロバイダ最小キャッシュ閾値に対する Segment 0 充足判定が出力される。
  - 上限超過スロットがあってもエラー停止せず「先頭 70% ＋ 省略マーカー ＋ 末尾 20%」で安全に切り詰められ、実 Run 初回ターンでは Segment 0 を汚さず Segment 2 に `[Context Truncation Notice]` が注入される。

### シナリオ S4: ペルソナ境界保護（`VfsNamespace` 多層 ACL）と CSpace スキル一貫性・Snapshot-per-Run（`REQ-02`, `REQ-04`）
- **利用者・場面**: Bot ホーム内で稼働するペルソナや権限限定プロセスがファイル操作・スキル参照を行う場面、および Run 実行中にバックグラウンドでホスト上の `SKILL.md` が更新される場面。
- **代表入力・操作**:
  1. 通常 Task Phase 中の `architect` セッションが、自身の `SOUL.md` / `skills/` の直接書き換え、または別ペルソナ `profiles/reviewer/MEMORY.md` / `journal/` の読み取り・`sys_glob` / `sys_grep` 走査を試みる。
  2. `CapRight.netRead` を持たないプロセスで `required_capabilities: [netRead]` のスキルが存在する状態からカタログ確認・`sys_skill_list`・`sys_skill_read` を実行する。
  3. Run 開始後にホスト上の `SKILL.md` を別内容に書き換え、同一 Run 内で `sys_skill_read` を呼び、続いて新規 Run（または `/reload` 後）に再度 `sys_skill_read` を呼ぶ。
- **現行動作**:
  - `VfsNamespace` には `allowedWorkspaceSubpaths` と固定保護ディレクトリ（`.jj`, `.git`, `.agent_os`, `.env*`）しかなく、Bot ホーム内の特定サブパス不可視化（`deniedSubpaths`）や読み取り専用化（`readOnlySubpaths`）がない。また `sys_skill_read` は毎回ホストファイルを直接読むため Run 途中の更新でカタログと本文が食い違う。
- **変更後の成功結果**:
  1. 他ペルソナの記憶・日誌へのアクセスは `EACCES: PROTECTED_PERSONA_PATH` で拒否（親ディレクトリの `sys_glob` / `sys_grep` でも自動スキップされて不可視）され、通常作業中の `SOUL.md` / `AGENTS.md` / `MEMORY.md` / `skills/` 等への書き込みは `EACCES: READ_ONLY_SUBPATH` で機械的に阻止される（子プロセス派生でも緩和不可）。
  2. 権限不足スキルは Tier 1 `<skill_catalog>`・`sys_skill_list`・`sys_skill_read`・`/skills` 参照のすべてから一貫して除外される。
  3. 同一 Run 内の `sys_skill_read` は Run 開始時点のスナップショット本文と `snapshotSha256` を一貫して返し、`SkillUsageTrackerHook` がメモリ内に利用実績を記録する。新規 Run（または `/reload`）開始時に初めて更新版のカタログと本文へ同時に切り替わる。

### シナリオ S5: 未初期化 Bot ホームからの Bootstrap（誕生 / Genesis）対話と初回確定（`REQ-09`）
- **利用者・場面**: 利用者が新しく `jj git init --colocate` した空の Bot ホーム（`SOUL.md` 未作成）を指定して `--bot-home <newBotRepo>` で対話を開始する。
- **代表入力・操作**:
  - 起動した Bot と「落ち着いた口調の設計・実装パートナーにしたい」等の希望を対話し、Bot が `sys_persona_bootstrap_commit` を実行する。
- **現行動作**: 初期ファイル生成用の Bootstrap フローがなく、人間が手動で Markdown ファイル群を作成する必要がある。
- **変更後の成功結果**:
  - `SOUL.md` 不在を検知して自動的に Bootstrap モード（`AgentPrompts.bootstrapGenesisInstruction`）で起動し、`sys_persona_bootstrap_commit` 実行によりバリデーション済みの `SOUL.md`, `AGENTS.md`, `MEMORY.md`（および任意 `WORKSPACE.md`）がルート直下に生成され、`[genesis:default] Initialize partner bot persona` として `jj` スナップショットが確定し、以降は通常の代表 Bot モード（モード B）として稼働する（初期化済み後は同システムコールによる上書きは拒否される）。

### シナリオ S6: 親ターンから独立した事後内省（Retrospective）・Kernel Validator・`[growth:<personaId>]` 統合（`REQ-03`, `REQ-06`, `REQ-07`, `REQ-08`）
- **利用者・場面**: モード B / C の Bot セッションで、ファイル編集・テスト実行・エラー克服（摩擦イベント）を伴う実質タスクが完了（または `/reflect` 明示実行、あるいは `/rollback` 修正指摘が発生）する場面。
- **代表入力・操作**:
  1. 本作業ターンが完了し、ユーザーへ即座に応答が返る（親ターンの Ring 3 子ワーカー群は通常通り回収される）。
  2. バックグラウンドで内省ジョブが起動し、`sys_skill_create` / `sys_skill_patch` / `sys_skill_noop` / `sys_memory_journal_append` 等を呼び出す（テストとして 200 文字超の `description`、300 行超の `SKILL.md`、CSpace 上限外の `CapRight` 要求、既存スキルと酷似した名前・説明での新規作成も試みる）。
  3. 同一対話セッションをアイドルタイムアウト前にそのまま次ターン継続する場合と、`/reload` または新規セッションを開始する場合を比較する。
- **現行動作**:
  - 親ターン終了時に `PARENT_TURN_ENDED` で全子プロセスが回収されるため非同期事後内省を走らせられず、`/skills` も書き込み不可のため自律的なスキル蓄積ができない。
- **変更後の成功結果**:
  1. 本作業ターンの応答返却とは完全に独立して `.agent_os/jobs/` にジョブが永続化され、`TrajectoryDistiller` が抽出したコンパクトな構造化軌跡（目標・使用スキル・摩擦イベント・`jj diff --stat`）を入力として、隔離ワークスペース `ws-retro-<jobId>` 上で `CapRight.skillGrow` を持つ短命 `RetrospectiveRunner` が完走する（この内省セッションからは通常コードへの `sys_write_file` や `sys_exec` は実行不可）。
  2. Kernel Validator により、CSpace 昇格（`EPERM: SKILL_CAPABILITY_ESCALATION_DENIED`）、サイズ超過（`EINVAL`）、類似スキル重複作成（`EEXIST: SIMILAR_SKILL_EXISTS` → `sys_skill_patch` 誘導）、`stats` / `maturity` 偽装がすべて機械的に防止され、新規スキルは必ず `maturity: tentative`, `version: 1` で生成される。
  3. 検証通過後、`[growth:<personaId>] ...` の均一なチェンジ説明文で Bot ホーム本線へ統合され、`ws-retro-<jobId>` は自動回収される。進行中の対話セッションでは直後ターンの Segment 0 を壊さず Segment 2 に `[Growth Notice]` が軽量通知され、新規セッション・`/reload`・アイドル失効後のターンから新しい Tier 1 カタログへ世代更新される。CLI の `/skills` や `/growth` で成長状態を確認できる。

### シナリオ S7: スキル成熟度（`tentative -> verified`）の自動昇格と手戻り時の見直し誘導（`REQ-04`, `REQ-06`, `REQ-08`）
- **利用者・場面**: 内省で獲得した `tentative` スキルを、後続の複数タスクで実際に活用していく場面。
- **代表入力・操作**:
  1. `tentative` スキルを別々の Run で `sys_skill_read` して活用し、ロールバック／手戻りなしで累積 3 回以上（かつ成功率 75% 以上）タスクを完了させる。
  2. 別の `tentative` スキルを `sys_skill_read` したターンで問題が起き、利用者が `/rollback`（または手戻り記録）を実行する。
- **変更後の成功結果**:
  1. Kernel 側のテレメトリ更新器が `activated_count` / `success_count` を自動集計し、`success_count >= 3` かつ成功率 `>= 75%` 到達時点で当該スキルを自動的に `maturity: verified` へ昇格させる（`verified` になった個人スキルのみ `sys_skill_propose_shared` で共有昇格候補として提案可能になる）。
  2. 手戻りが発生した場合は `rework_count` が加算され、直後の内省ジョブ入力に `[Suspect Tentative Skill: <name>]` が明示注入されて修正パッチまたは統合整理が促される。

### シナリオ S8: マルチセッション共有 `jj` ロック・ペルソナ内省直列化・競合時の `conflict_pending` 安全保留（`REQ-10`, `REQ-11`）
- **利用者・場面**: 同一の Bot ホーム（`botRepo`）上で、代表 Bot チャットセッション、別ペルソナの作業セッション（各セッションが Ring 3 `WorkspaceWorker` を `sys_spawn`）、およびバックグラウンド内省ジョブが同時に稼働する場面。
- **代表入力・操作**:
  1. 複数 ACP セッションから並行してプロンプトと `WorkspaceWorker`（双方でローカル `pid=2` 等が発生）および内省ジョブを同時実行し、完了後に `jj op log` を検査する。
  2. 同一ペルソナ `implementer` に対して連続して 2 件の内省ジョブをキュー投入する。また、内省ジョブ実行中に人間がホスト上の同じ `SKILL.md` を直接書き換えて意図的に競合を発生させる。
- **現行動作**:
  - `JjDriver._mutex` がインスタンス単位、子ワークスペース名が `ws-<pid>` のため、複数セッションで同一リポジトリを触るとワークスペース衝突や `jj op log` の Concurrent Operation Heads 分岐が発生し得る。
- **変更後の成功結果**:
  1. `.jj/repo` 実体パス単位の `JjRepositoryLockRegistry` とセッション横断一意命名（`ws-<sessionShortId>-p<pid>`, `ws-retro-<jobId>` 等）により、ワークスペース衝突はゼロ、`jj op log` も分岐ゼロの一本道に保たれる。
  2. 同一 `personaId` の内省ジョブはスケジューラで直列実行されるため自己競合せず、人間の手編集と衝突した場合は First-Class Conflict を検知して本線への統合を中止し、`conflict_pending` として安全保留して本線ワーキングコピーを汚染しない。

### シナリオ S9: ローカル LLM（並列度 1）でのステップ境界優先割り込み（`REQ-11`）
- **利用者・場面**: 開発機ローカルの `local-ollama`（GPU 1 基・並列度上限 1）を使い、バックグラウンドで複数ステップを要するタスクや内省ジョブが走っている最中に、利用者がチャットで代表 Bot に話しかける場面。
- **代表入力・操作**:
  - `ExecutionPriority.low`（事後内省）または `ExecutionPriority.normal`（バックグラウンド作業、計 5 ステップ以上）の実行途中に、`ExecutionPriority.high` の対話チャット `session/prompt` を送信する。
- **現行動作**: LLM ルーターにプロバイダ別並列度制限や優先度キューがなく、同時リクエストでローカル Ollama が詰まるか、先行ターンが終わるまで待たされる。
- **変更後の成功結果**:
  - `ProviderExecutionQueue` が `local-ollama` の同時実行数を `1` に制御しつつ、セマフォ獲得を `sys_llm_chat` の **1 ステップ単位** で調停するため、現在進行中の 1 ステップが完了した直後に `Priority.high` のチャット推論が先行スケジュールされて即座に応答が返り、その後バックグラウンド側の残りステップが継続する。

### シナリオ S10: 構造化停止（`needs_input` / `blocked`）と `agent_os_daemon` 再起動をまたぐ永続 Suspend / Resume（`REQ-12`）
- **利用者・場面**: 作業中の Bot が仕様の判断事項や環境ブロッカーに直面し、当て推量で進めず人間に確認を求める場面（回答までに時間が空き、その間に PC や `agent_os_daemon` が再起動されるケースを含む）。
- **代表入力・操作**:
  1. Bot が調査途中で `sys_request_input(question, options, contextSummary)`（または `sys_report_blocked`）を呼び出す。
  2. セッションが `StopReason.needsInput` で停止し `.agent_os/sessions/` にスナップショット保存された後、`agent_os_daemon.exe` プロセスを完全に終了させ、新しく `agent_os_daemon.exe` を再起動する。
  3. 再起動後のデーモンへ ACP Resume 操作で質問への回答テキストを投入する。
- **現行動作**: 構造化停止システムコールも `.agent_os/sessions/` への `VirtualContextMemory` 永続化もなく、デーモン終了でセッション履歴は完全に揮発する。
- **変更後の成功結果**:
  - `sys_request_input` 呼び出しと同時にターンが `StopReason.needsInput` で正常停止し、Segment 1 履歴（Clean Page / Dirty Swap 参照含む）・`SessionKey`・作業ワークスペース参照・保留質問が `.agent_os/sessions/` に JSONL 保存されて実行スロットとメモリが即時解放される。
  - `agent_os_daemon.exe` 再起動後に回答を投入すると、保存済み履歴と作業ワークスペースが正確に復元され、質問前の調査文脈を保持したまま残りの作業を完走できる。

---

## 3. 今回の範囲と省くもの（後続移管・対象外）

### 3.1 今回の実装・確認範囲（In Scope：Phase 1・Phase 2・Phase 3 ＋ 非回帰維持）
- [30_requirement.md](./30_requirement.md) に `状態: 今回実装` として定義する **`REQ-01` 〜 `REQ-13`** の全項目：
  - Phase 1 相当（`REQ-01`〜`REQ-05`）：`ExecutionRoots` と `.jj/repo` 同一性判定・設定フォールバック、`VfsNamespace` 多層 ACL、`PersonaManifest` と 6 スロット `ContextAssembler`・プロンプトキャッシュ世代維持、5 階層スキル探索・CSpace 一貫フィルタ・Run 内本文スナップショット、`ModelResolver` 6 段階優先順と `context inspect`。
  - Phase 2 相当（`REQ-06`〜`REQ-09`）：永続 `BackgroundJobQueue` と決定論的 `TrajectoryDistiller`、`CapRight.skillGrow` と専用システムコール 7 種＋Kernel Validator、隔離 `RetrospectiveRunner` と `[growth:<personaId>]` 統合・`tentative -> verified` 自動昇格・CLI 成長確認、Bootstrap（誕生）モード。
  - Phase 3 相当（`REQ-10`〜`REQ-12`）：`JjRepositoryLockRegistry`・セッション横断ワークスペース命名・同一ペルソナ内省直列化＆競合安全保留、`SessionKey` `ActorSessionManager` と `ProviderExecutionQueue`（ステップ境界優先割り込み）、構造化停止理由とデーモン再起動をまたぐ永続 Suspend / Resume。
  - 横断維持条件（`REQ-13`）：既存全テスト（57 ファイル・383 件）非回帰、モード A 100% 互換、7 プロバイダキャッシュ最適化維持、`E3-1`〜`E3-5` 自動純粋性、全 3 本の単体 AOT `.exe` ビルド完結。

### 3.2 後続移管（Deferred to Next Plan：Phase 4）
以下は利用者合意に基づき、今回は実装せず次回の Phase 4 プランへ移管する（[30_requirement.md](./30_requirement.md) §3 の `REQ-14`〜`REQ-17` として記録）：
1. カンバンカードのディスク永続化（`board/cards/<cardId>/card.md` および `.agent_os/kanban/cards/`）と `StackedTaskManager` の終了時ワークスペース保持・再起動復元（現行のオンメモリ `StackedTaskManager` / `stack_*` は後方互換維持）。
2. カンバン職務分掌ガード（`implementedByPersonaIds` 自動記録と `review -> done` 遷移時の `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` 強制、差し戻し上限自動エスカレーション）。
3. カード予算（`CardBudget` / `uncachedPromptTokens` 上限監視）と代表 Bot 調整予算の二階層分離会計（現行のプロセス親子 `QuotaLedger` はそのまま維持）。
4. ペルソナ間連携システムコール（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition` / `BoardEventBus`）および `acp_kanban_app.exe` の 3 ペイン統合 Web ワークベンチ UI（Chat & Team Room / Kanban Board / Persona & Growth Timeline）化。

### 3.3 対象外（Out of Scope）
- `.jj` を持たない非 Jujutsu ディレクトリを `targetWorkspaceDir` / `agentHomeDir` として直接マウントするフォールバック機構（`jj git init --colocate` 前提を維持）。
- `@file` 等の常駐システムプロンプト内への静的ファイル自動インクルード構文（プロンプト肥大化防止のため不採用とし、詳細資料はすべて `skills/` の段階的開示で扱う）。
- リモート HTTP / SSE トランスポート MCP、および `acp_kanban_app.exe` の外部ネットワーク（`0.0.0.0`）公開・マルチユーザー認証。
- 利用者が要求していない新規の性能数値 SLA（特定ミリ秒以下の応答保証や、プロバイダ側分散に依存する特定キャッシュヒット率 % 閾値の絶対保証）。
