# 機能一覧 (Features)

エージェント基盤システム **『束石 (Tsuka-Ishi)』**（FM Agent OS / `fm-agent-kernel`）は、Windows 上で動作する **防波堤カーネル内蔵・Jujutsu (`jj`) ネイティブのマルチプロセス＆マルチワークスペース対応コーディングエージェント OS** です。
LLM エージェントに「自由な開発力」を与えつつ、OS カーネルの発想（保護リング・Ring 1 System Service・Capability・仮想ファイルシステム・トランザクション）で安全境界を強制します。

---

## 1. 保護リング・Ring 1 System Service・権限分離・隔離実行

- **保護リングと着脱可能な Ring 1 System Service（14 パッケージ構成）**:
  - **Ring 0 (Kernel / TCB)**: 単一システムコール検問（`SyscallGate`）・`svc:*` スコープ分離 Capability・承認ゲート・VFS・Quota 会計・Hook V2 検問・構造化監査を担当。ホストへの直接書込や外部通信を行わない信頼計算基盤。
  - **Ring 1 (System Services)**: コア固定 **43 syscall**（うち汎用 Service IPC 3 種: `sys_service_list` / `sys_service_describe` / `sys_service_call`）を不変に保ったまま、`ServiceManifest` 契約と `SystemEventBus`（Plane 3）で着脱できる **7 本番サービス**（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`）を搭載。起動プロファイル（`--profile full|coding|core`）および `--enable-service` / `--disable-service` で構成を切り替え可能。
  - **Ring 2 (LeadAgent)**: ユーザー対話・タスク計画・子プロセス起動・`jj` 統合・サービス呼び出しを行う司令塔。
  - **Ring 3 (SubAgent)**: `Explorer` / `WebResearcher` / `WorkspaceWorker` / `ConflictResolver` の 4 プロファイルで動作する隔離子プロセス。権限は親からの単調減少のみ許可。
- **Kernel & Runtime Hook V2 基盤**:
  - Ring 1 サービスやセッション固有 Hook が Segment 0 トークン増分 `0` のままシステムコール・トランザクション・LLM 推論へ安全に介入できる共通基盤。
  - 失敗応答の非破壊エラー拡充（`HookAfterEnrichError`）、事前 Fail-Closed / 事後 Fail-Open のフェーズ別ハイブリッド例外隔離、`ServiceAttributed*Hook` による所有サービス帰属の強制、LLM 推論時のクオータ計上＆`finally` 経路による `llm_io.jsonl` 監査記録、`deriveChildSession` 継承マトリクスを備える。
- **Capability と Quota 会計**:
  - ファイル読取・編集・コマンド実行・承認要求（`CapRight.requestApproval`）・内省専用成長権（`CapRight.skillGrow`）・外部 MCP 呼出（`CapRight.mcpCall`）に加え、サービスごとの非アンビエント権限（`svc:<serviceId>`）を厳密に分離。
  - ステップ数（チャット既定 `64` / カンバン既定 `200` の分離上限、無再起動更新可）・システムコール数・トークン消費量（`uncachedPromptTokens` 監視含む）を `QuotaLedger` で会計し、超過時は安全停止。
- **VFS 多層 Path ACL & CAS 編集**:
  - 仮想パス `/workspace`・`/skills` を通じてホストへアクセス。`deniedSubpaths` / `readOnlySubpaths` により `.agent_os/` や他ペルソナの記憶・`/workspace/shared_boards`・`/workspace/services/mcp_hub`・`/workspace/board`（`artifacts/` 例外）を保護。
  - シンボリックリンク・NTFS ジャンクションによる迂回を遮断し、SHA-256 CAS（Compare-And-Swap）付きで安全にファイル編集。
- **Win32 Job Object による外部コマンド隔離**:
  - `sys_exec` は Win32 Job Object 内で外部コマンドを実行し、タイムアウトやキャンセル時に子孫プロセスごと一括回収。
  - `AntiGitHabitGuardHook` による生 `git` / `jj` コマンドおよび Ring 3 での共通ハードガード該当コマンド（シェル実行ファイル・ネットワークコマンド・メタ文字等）は無条件拒否。Ring 2（`LeadAgent`）では共通ハードガード該当コマンドは許可リスト登録不可とし、`askUser` によるユーザー承認を必須化。
- **セッション単位の実行ポリシーと承認ゲート**:
  - `.agent_os/exec_policy.json` で直接実行許可コマンドや Ring 3 サブプロセスのユーザー承認オプトインを設定可能（既定オフ、`workspace_worker` / `conflict_resolver` 限定）。
  - 明示的 `sys_request_approval`（事前検証＋ワンタイム承認チケット）と暗黙承認を両立。並列承認は FIFO 直列化され、`allow_always` は当該 PID 内限定かつサービス名前空間（`svc:<serviceId>:<command>:<sig>`）で隔離。

---

## 2. Jujutsu (`jj`) ネイティブトランザクション・並列ワークスペース・Stacked Changes

- **Copy-on-Write トランザクションとワンタッチ巻き戻し**:
  - すべての編集を `jj` リビジョン上で管理し、`sys_tx_begin` / `sys_tx_describe` / `sys_tx_squash` / `sys_tx_rollback` により操作単位で安全に復元可能（監査ログは保持）。
- **独立 `jj workspace` による並列編集**:
  - `WorkspaceWorker` ごとに独立した一時ワークスペース（`ws-<sessionShort>-p<pid>` 等）を払い出し、終了時に自動クリーンアップ。
  - `.jj/repo` 実体単位の共有ロック（`JjRepositoryLockRegistry`）と単一ミューテックス直列化により、並列作業時も `jj op log` の整合性を維持。
- **多親マージ・機械可読な競合解消**:
  - `sys_jj_merge` による多親マージ、`sys_jj_conflicts` による機械可読な競合検査、未解消時の誤 `squash` 防止（`ECONFLICT` ガード）。
  - 専任 `ConflictResolver` 子ワーカーによる非停止の競合解消と単一親平坦化（`sys_jj_integrate`）。
- **Stacked Changes（タスク積層）**:
  - `kanban_task_stack`（旧名 `sys_task_stack` 互換）により `c_A -> c_B` のようにタスクを依存積層。親タスク修正時の自動リベースと `workspace update-stale` 自動追従に対応。

---

## 3. マルチプロセス制御・Heartbeat・Supervisor 自動回復

- **Dart `Isolate` による有界 IPC & シグナル制御**:
  - `sys_spawn` / `sys_wait` / `sys_exit` / `sys_send` / `sys_recv` / `sys_kill` によるマルチプロセス協調。
  - `SIGSTOP`（協調サスペンド）、`SIGCONT`（追加制約メッセージを注入して再開）、`SIGKILL`（プロセスツリーと一時ワークスペースの一括回収）をサポート。
- **ホスト側 Heartbeat 監視と非破壊 `sys_wait`**:
  - サブプロセスの上限（`maxWallTimeMs` 既定 10 分 / 最大 60 分、`maxSteps` 既定 32 / 最大 128）と無進行検知（`heartbeatTimeoutMs` 既定 5 分 / 最大 10 分）を監視。
  - `SIGSTOP` 中や承認待ち（`waitingApproval`）中は壁時計・Heartbeat タイマーを一時停止。
  - `sys_wait` タイムアウト時は子プロセスを殺さず進行中スナップショットを返し、継続監視や `sys_kill` が可能。
- **Supervisor（`SupervisedTaskRunner`）による自動回復**:
  - 再起動ポリシーは既定 `never` で、`on_failure` 指定時に自動再試行を有効化。異常終了・タイムアウト・フォーマット崩壊時に汚染ワークスペースを破棄し、クリーン再試行や `fallbackModel` への切替をクオータ保存則を保ったまま実行。

---

## 4. コンテキスト管理・画像入力・プロンプトキャッシュ最適化・統一推論強度制御

- **計 8 LLM プロバイダ対応**:
  - `local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `opencode-go`, `openai-compat` を統一インターフェースで切り替え可能。
  - デーモン起動時は通信を行わず、初回 `session/new` 時に有効プロバイダのチャット対応モデル一覧を並列取得し、`.agent_os/models.json` で有効化・許可リスト・同時実行数（`ProviderExecutionQueue`）・システム共通 `"decision"` モデルを制御。
- **3 段階ツール露出（Exposure Tier）による KV キャッシュ保護**:
  - Ring 1 サービスのコマンドを `direct`（頻出操作のフラットスキーマ常設）／`discoverable`（1 行索引のみ配置し `sys_service_describe` → `sys_service_call` で遅延展開）／`hidden`（Segment 0 非公開）に分離し、不変 Segment 0 の肥大化と KV Prefix キャッシュ破壊を防止。
- **コンテキストページング & Dirty Page Swap**:
  - プロンプト Prefix を壊さずに古いコンテキストを Clean Page 退避・Dirty Page Swap（`.agent_os/swap/` へ秘密マスク退避＋決定論的構造化 `SummaryPage` 圧縮）し、必要時に `sys_mem_pagein` で再展開。
- **マルチモーダル画像入力・単一ステップ仮想メモリ投影 & 純 Dart EXIF 除去**:
  - 全 8 LLM プロバイダで PNG / JPEG / WebP のインライン base64 画像入力（1 枚最大 `5 MiB`、1 ターン最大 `4 枚`・合計 `12 MiB`、`1..4096px`・`16 MP`・`20:1`、`uri` 非対応）に対応し、2 段構えの Vision Capability 判定（カタログ／Ollama `/api/show`／静的ファミリ表による送信前 `EINVAL: VISION_NOT_SUPPORTED` 拒否＋送信後エラー正規化・リトライ 0 回）でサイレント画像破棄を防止。
  - ピクセル再エンコードなしの純 Dart チャンクストリッパで EXIF/XMP/テキストメタデータを無劣化除去（`Orientation != 1` はテキスト注記で伝達）し、`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`（コンテキストクオータ `100 MiB / 50 枚`、VFS 遮断）へアトミック保存。
  - 新規画像は当ターン Step 1 の Segment 2 にのみバイナリ投影し、完了直後に Segment 1 へ `[ImageRef]` テキストスタブとしてコミット＆Segment 2 クリアすることで KV Prefix Cache を保護。過去画像は `sys_mem_pagein({"mediaId": "..."})` で直後 1 ステップのみ Segment 2 へ再投影可能（主要な監査ログ・ACP 通知・タイムラインには base64 ではなくメタデータ／`[ImageRef]` 参照を記録）。
- **プロンプトキャッシュ自動最適化**:
  - OpenRouter / Nous Portal 向け `cache_control: {"type": "ephemeral"}` 自動付与・Sticky Routing（`x-session-id` / `session_id`）・推論モデル `reasoning_details` 正規化マージ。
  - OpenAI `prompt_cache_key` 自動付与。
  - Gemini `v1beta/cachedContents` による Segment 0 明示的 Context Caching（自動 TTL 延長・終了時 `DELETE`・透過フォールバック）。
  - 連続キャッシュミス検知（`PromptCacheMissMonitor`）による非中断警告通知。
- **統一推論強度制御（Reasoning Effort）**:
  - 共通 7 段階（`off` / `minimal` / `low` / `medium` / `high` / `xhigh` / `max`）＋未指定 `default` で推論強度を制御。
  - 未指定時はペイロード完全不変。モデル切替時は抽象値を保持したまま、主要 5 プロバイダ（`openai` / `openrouter` / `gemini` / `local-ollama` / `ollama-cloud`）では対象モデルが対応する最近傍段階へ送信時に自動シフトし、`nous-portal` / `opencode-go` / `openai-compat` では抽象値をそのまま `reasoning_effort` としてパススルー送信。

---

## 5. マルチペルソナ・3 運用モード・5 階層スキル・オフライン診断

- **3 つの運用モード**:
  - **モード A（単体コーディングエージェント）**: `--bot-home` 未指定。既存 `.jj` リポジトリに対してそのまま動作。
  - **モード B（代表 Bot）**: `--bot-home <dir>` 指定（または Bot Home 内での自動検出）。Bot ホームの人格・記憶・スキル・カンバンを統括。
  - **モード C（サブ Bot）**: `--bot-home <dir> --persona <id>` 指定。レビュアーや設計者など特化ペルソナとして稼働。
- **6 スロットコンテキスト合成 & 5 階層スキル探索**:
  - `PersonaManifest` 抽出と 6 スロット `ContextAssembler` により人格・記憶・ルール・作業コンテキストを合成。
  - `--skills-dir` → `AGENT_OS_SKILLS_DIR` → ペルソナ固有 → 共有（`shared/skills`）→ プロジェクト（`.agents/skills` / `.agent_os/skills`、Mode A または Bot Home 外リポジトリ時のみ）の 5 階層 First-Win 探索、CSpace 権限フィルタ、Run 内本文スナップショット固定を適用。
- **オフライン診断（`context inspect`）**:
  - LLM 通信を一切行わずに、6 スロット合成結果・`.jj/repo` 同一性判定・5 階層スキル解決結果・モデルおよび推論強度の解決結果・マウント済み Ring 1 サービス一覧と Segment 0 推定トークン内訳（`mountedServices`）を検査可能。

---

## 6. 自律成長（Ring 1 `growth`）・パッシブ観測（Ring 1 `observer`）・Bootstrap 誕生モード

- **永続バックグラウンド内省（Ring 1 `agent_growth`）**:
  - `hidden` サービス（LLM ツール 0 件・Segment 0 増分 `0`）として `SystemEventBus` と汎用永続ジョブ基盤（`BackgroundJobEngine` / `BackgroundJobStore` v2、`.agent_os/jobs/`）上で事後内省を実行。`--profile coding` 等で非マウントにすれば裏側 LLM 内省を完全停止可能。
  - `TrajectoryDistiller` が実行軌跡から摩擦・学びを抽出し、`RuntimeDecisionEvaluationPort` 経由の自動トリアージ（明示 `reflect`・ロールバック＆`suspectTentativeSkills`・`card_rework` は強制バイパス、完全 Fail-Open）を経て、隔離ワークスペース（`ws-retro-<jobId>`）上の `RetrospectiveRunner` が `CapRight.skillGrow` 限定の 7 種システムコールでスキル・記憶を更新（`[growth:<personaId>]` 自動統合、`tentative -> verified` 自動昇格、2 段階安全打ち消し `growth_revert`、共有スキル昇格 `skill_promote_shared` に対応）。
  - Ring 1 `agent_growth` の `SkillMutationValidator`（および Ring 0 の `CapRight.skillGrow` 権限検査）による権限昇格禁止・サイズ上限・類似スキル乱立ガードを備え、ユーザー手編集と競合時は `conflict_pending` として安全保留。
- **リアルタイム観測・診断集計（Ring 1 `agent_observer`）**:
  - `hidden` サービス（LLM ツール 0 件・Segment 0 増分 `0`・最小権限 `ServiceHostCore` のみ）として `SystemEventBus` を購読し、全体／セッション／ペルソナ別のトークン消費・KV キャッシュ・ページング、およびサービス別（`byService`）の syscall 件数・`INVALID_ARGS` 率・拒否数・実行時間に加え、反復呼び出し兆候・`kanban.*`/`shared_board.*` 件数をリアルタイム集計。`_fm_agent_os/observer/{summary,reset}`・`serviceStatus.observer`・CLI `/observer` から参照可能。
- **Bootstrap（誕生）モード**:
  - `SOUL.md` が存在しない未初期化 Bot ホームを自動検知し、対話を通じて人格・初期設定を確定（`sys_persona_bootstrap_commit` → `[genesis:default]`）した後、通常モードへ自動遷移。
- **常駐アクター・構造化停止・再起動またぎ永続 Resume**:
  - `SessionKey(personaId, contextId)` による並列アクター管理と、プロバイダ別並列度セマフォ（`ProviderExecutionQueue`）。
  - `sys_request_input` / `sys_report_blocked` による構造化停止と、デーモン再起動をまたぐ永続 Suspend / Resume（`.agent_os/sessions/`）。

---

## 7. 永続カンバンボード（Ring 1 `kanban`）・マルチペルソナ合議（Ring 1 `conference`）・共有テキストボード（Ring 1 `shared_board`）

- **永続カンバンボード・6 カラム構成・常時編集＆タスク分解（Ring 1 `agent_kanban`）**:
  - 横 1 列 6 カラム（`Backlog` / `Ready` / `In Progress` / `Blocked`［`needs_input`・`blocked`・`conflict`・`failed` を独立集約］ / `Review` / `Done`）で進行状況を可視化。
  - 登録済みカードの常時編集、UI・チャット双方からの順列（`sortOrder`）変更、要件分析によるサブタスク分解プレビュー一括起票、ループ上限一時停止（`STEP_LIMIT_REACHED`）からのワンクリック「続けて」再開、手動再レビューおよび `discussionLog` 履歴閲覧に対応。
  - モード B/C は `<botHome>/board/cards/<cardId>/card.md`、モード A は `<cwd>/.agent_os/kanban/cards/<cardId>.json` へ永続化。デーモン再起動時は未完了カードのワークスペースを保持したまま `in_progress -> paused` へ安全降格して復元。
- **非同期自動本流マージ・コンフリクト隔離・実行依存ゲート・プラン完了確定／一括 Squash・WS 自動回収**:
  - **非同期自動本流マージ（`BoardMainlineIntegrator`）**: `done` 承認直後に `.jj/repo` 単位優先度 FIFO キューで `jj new` ベースの本流マージ・中間 `empty` 自動掃除・3 重冪等統合を実行（空変更は `skipped_empty`）。
  - **コンフリクト隔離＆再統合**: 本流競合時は本流 `@` を無傷（`hasConflicts: false`）に保ったまま `done -> conflict` または `done -> needs_input` へ分離し、解消後に `board_retry_integrate` で再統合可能。
  - **実行依存ゲート（`dependsOnCardIds`）と最新本流追従**: 3 色 DFS 循環検査、依存先の `done` ＋本流統合完了による自動 `backlog -> ready` 昇格、ルートカード実行開始・再開時（非 `:review` 再開）の最新確定本流への自動 `rebase` 追従（作業済みカードでのコンフリクト時は First-Class Conflict 保持のまま実装セッションで解消継続、Stacked 子孫へ連鎖伝播）。
  - **`Kind: acceptance` 自動クローズ（`PlanStatusMainlineFinalizer`）＆人間承認付きプラン一括 `squash`**: 完了プランの本流 `90_status.md` と `docs/plan_index.md` を自動確定し、`ApprovalGate` 承認付きの `board_plan_squash` で 1 確定コミットへ圧縮可能。
  - **6 条件 AND 自動・親連鎖 `ws-card-*` 回収**: 本流統合確認等の 6 条件充足時に `abandonChange: false` で `ws-card-*` を自動アーカイブ回収し、葉完了時は親祖先もボトムアップ連鎖回収。
- **Ring 1 `agent_kanban` 強制の職務分掌ガード（Ring 0 `svc:*` 権限検査）と二階層実行予算**:
  - 実装に関与したペルソナ（`implementedByPersonaIds`）を自動記録し、実装者自身による `review -> done` 自己承認を `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否。差し戻し／再計画上限到達時は `needs_input` へ自動エスカレーション。
  - 代表 Bot の調整予算とカード予算（`CardBudget`）／相談ミニバケットを分離管理。同期 Read-Only 相談（`sys_ask_persona`）と、カンバン操作（`kanban_dispatch_card` / `kanban_board_{list,get,update,transition}`［`direct`］・`board_reorder`［`discoverable`］）によるチーム協調を提供。
- **マルチペルソナ合議・3 議論プロトコル＆隔離小会議（Ring 1 `agent_conference`）**:
  - グループチャット（`chat:group`）で **3 議論プロトコル** を選択可能:
    - **`brainstorm`**（既定）: `@mention` 連鎖＋ラウンドロビン発言・無言 `[PASS]` 自然収束（`RuntimeDecisionEvaluationPort` による発言者意図ゲート対応・完全 Fail-Open）。
    - **`delphi`**: Stage 1 で他者回答を非混入とした独立評価を行い、Stage 2 で代表ペルソナが統合。
    - **`debate`**: 参加人数に応じたロール割当による立論 → 反論 → 裁定。
  - **エージェント起点の隔離小会議（`conference_convene`、`discoverable` 1 件）**: Bot Mode Task Phase の Ring 2 が他ペルソナと Read-Only 合議を招集可能（3 層再帰遮断・隔離 `conference:convene:*`・人間向け `chat:group` 無汚染・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック）。
  - グループチャットへの画像添付は `chat:group` スコープの Blob を複数ペルソナ間でゼロコピー共有し、Vision 非対応ペルソナ混在時もラウンドを破壊せず安全スキップ・継続。
- **共有テキストボード（Ring 1 `agent_shared_board`）**:
  - `<botHome>/shared_boards/*.md`（VFS Read-Only 保護）に複数 Markdown ボードを保存し、ユーザーおよび全 Bot が `shared_board_{list,read,write}`（`direct`）および Web UI / CLI `/board` から直列化共同読み書き可能。

---

## 8. コンテキスト無汚染の Decisions 評価・選別（Ring 1 `decision`）

- **マルチプロバイダ `DecisionDriver` ＆ `.agent_os/models.json` `"decision"` 設定**:
  - 既存 **6 プロバイダ**（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`［`systemone` / `openai_decisions` 2 方言吸収］）に対応（`nous-portal` / `opencode-go` は 0 HTTP Fail-Fast 拒否、生 API キー直書き禁止）。
  - `.agent_os/models.json` のトップレベル `"decision"` 未設定または資格情報不足時は **`0 tok` ＆ 0 HTTP**（Segment 0 無汚染）、実行時到達不能時は `recoverable: true` でソフトフォールバック。
- **意味的データダイオード（`evaluate` / `rank`、`discoverable` 2 コマンド）**:
  - 参照渡し（VFS パス／`glob`・自セッション `io_spill`・`jj diff`・VFS 静止画［EXIF 除去］／自セッション `mediaId`・上限付きインライン入力）で多問 Rubric 採点（`evaluate`）またはバルク候補ランキング選別（`rank`）を実行。
  - 自由記述テキストを 0 文字に抑えた構造化スコア・順位のみを返すため、大量のファイルや候補をメイン会話コンテキストへ流入させずに選別・判定可能（`QuotaLedger` にのみ計上しメイン会話 `ContextPager` トークンアンカーは非更新）。
- **サービス間疎結合評価ポート（`RuntimeDecisionEvaluationPort`）**:
  - `Conference`（`brainstorm` ラウンドロビン発言者意図ゲート）および `Growth`（自動 `retrospective` トリアージ）から相互 import ゼロで利用され、未設定時は 0 HTTP・障害時は完全 Fail-Open で動作。

---

## 9. 外部連携（Ring 1 `mcp_hub`・無菌室 Web 調査）・3 つの公式クライアント群

- **オンデマンド外部 MCP ブローカ & 出力検疫（Ring 1 `agent_mcp_hub`）**:
  - **`stdio` ＋ `Streamable HTTP` 両対応**: 4 層 SSRF 防御（`McpHttpSsrfPolicy`）・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE` に対応（非推奨の旧 `"sse"` は拒否）。
  - **Lazy Spawn/Connect & ライフサイクル管理**: 必要時のみ接続し単一接続を共有。アイドル自動回収・クラッシュ/`404` 透過復旧・`tools/list_changed` 追従に対応。
  - **Progressive Disclosure（Segment 0 スキーマ 0 tok）**: 外部 MCP サーバーに何十ものツールがあっても Segment 0 には展開せず、`discoverable` 4 コマンド（`list_servers`, `search_tools`, `describe_tool`, `call_tool`）の 1 行索引による遅延展開で必要時に検索・詳細取得・実行。
  - **宣言的設定・ACL・出力検疫**: `.agent_os/services/mcp_hub/servers.json` / Bot Home `services/mcp_hub/servers.json`（VFS Read-Only）と `--mcp-server` / `session/new` を統合。ペルソナ別 ACL・セッション種別遮断・承認署名隔離（`svc:mcp_hub:call_tool:<server>:<tool>`）・出力検疫（秘密マスク・上限スピル・`<untrusted_mcp_output>` 境界タグ＆サニタイズ）を強制。
- **無菌室 Web 調査**:
  - `/workspace` 権限を持たない `WebResearcher` 子プロセス専用の `sys_web_search` / `sys_web_fetch`（公開 IP 検査による SSRF 防御・テキスト MIME 限定）。
- **3 つの公式実行バイナリ**:
  - **`agent_os_daemon.exe`**: ACP v1 `stdio` サーバー（フル構成 65 RPC ルート、Zed 等の外部 ACP クライアントからも接続可能、インライン画像入力および `mcpCapabilities` 対応）。
  - **`acp_cli_client.exe`**: Single / Multi-Persona Bot 2 モード対応の対話 REPL・バッチ実行・オフライン診断（`context inspect`）CLI（`/use group [brainstorm|delphi|debate]`, `/kanban`, `/board`, `/personas`, `/observer`, `/mcp`, `/attach` 画像添付等に対応）。
  - **`acp_kanban_app.exe`**: `127.0.0.1` 限定・CSRF 保護・外部 URL ゼロ・Pure-Wire（`agent_wire` のみ依存）の 3 ペイン統合ローカル Web ワークベンチ（無彩色ダーク既定／ライト切替対応＆ゼロ・レイアウトシフト設計。「設定 → 実行・承認 → 外観」で保存操作と独立して即時切替、`localStorage` キー `tsuka_kanban_theme` で同一 origin 共通・ポート変更非継承、OS 追従・トップバー常設ボタン・サーバー保存は対象外。左: プロファイル一覧［2 文字モノグラム／実画像アバター・稼働状態表示］、中央: 1対1／グループチャット［3 議論プロトコル切替・画像添付・新しいセッション・常設ステータスフッター］、右: カンバン・共有メモ・スキル／履歴・ログ／プロセスの実作業 4 タブ、左サイドナビ付き統合設定ダイアログ［ワークスペース／実行・承認／プロファイル管理／システム制御の 4 セクション：無再起動 `cwd`/Bot ホーム切替・1対1 モデル／推論強度・GUI 自動承認スイッチ・分離ループ上限・外観テーマ切替・プロファイル CRUD・全体シグナル制御］および右下フローティング承認カード対応）。
