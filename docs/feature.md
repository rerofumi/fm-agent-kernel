# 機能一覧 (Features)

エージェント基盤システム **『束石 (Tsuka-Ishi)』**（FM Agent OS / `fm-agent-kernel`）は、Windows 上で動作する **防波堤カーネル内蔵・Jujutsu (`jj`) ネイティブのマルチプロセス＆マルチワークスペース対応コーディングエージェント OS** です。
LLM エージェントに「自由な開発力」を与えつつ、OS カーネルの発想（保護リング・Capability・仮想ファイルシステム・トランザクション）で安全境界を強制します。

---

## 1. 保護リング・権限分離・隔離実行

- **3 階層保護リング**:
  - **Ring 0 (Kernel / TCB)**: システムコール検証・承認ゲート・VFS・Quota 会計・監査ログを担当。ホストへの直接書込や外部通信を行わない信頼計算基盤。
  - **Ring 2 (LeadAgent)**: ユーザー対話・タスク計画・子プロセス起動・`jj` 統合・MCP 呼び出しを行う司令塔。
  - **Ring 3 (SubAgent)**: `Explorer` / `WebResearcher` / `WorkspaceWorker` / `ConflictResolver` の 4 プロファイルで動作する隔離子プロセス。権限は親からの単調減少のみ許可。
- **Capability と Quota 会計**:
  - ファイル読取・編集・コマンド実行・承認要求（`CapRight.requestApproval`）・内省専用成長権（`CapRight.skillGrow`）を Capability 単位で厳密に分離。
  - ステップ数・システムコール数・トークン消費量（`uncachedPromptTokens` 監視含む）を `QuotaLedger` で会計し、超過時は安全停止。
- **VFS 多層 Path ACL & CAS 編集**:
  - 仮想パス `/workspace`・`/skills` を通じてホストへアクセス。`deniedSubpaths` / `readOnlySubpaths` により `.agent_os/` や他ペルソナの記憶・`/workspace/board`（`artifacts/` 例外）を保護。
  - シンボリックリンク・NTFS ジャンクションによる迂回を遮断し、SHA-256 CAS（Compare-And-Swap）付きで安全にファイル編集。
- **Win32 Job Object による外部コマンド隔離**:
  - `sys_exec` は Win32 Job Object 内で外部コマンドを実行し、タイムアウトやキャンセル時に子孫プロセスごと一括回収。
  - 共通ハードガードおよび `AntiGitHabitGuardHook` により、生 `git` / `jj` コマンド、シェル実行ファイル、ネットワークコマンド、メタ文字を無条件拒否。
- **セッション単位の実行ポリシーと承認ゲート**:
  - `.agent_os/exec_policy.json` で直接実行許可コマンドや Ring 3 サブプロセスのユーザー承認オプトインを設定可能（既定オフ、`workspace_worker` / `conflict_resolver` 限定）。
  - 明示的 `sys_request_approval`（事前検証＋ワンタイム承認チケット）と暗黙承認を両立。並列承認は FIFO 直列化され、`allow_always` は当該 PID 内限定。

---

## 2. Jujutsu (`jj`) ネイティブトランザクション・並列ワークスペース・Stacked Changes

- **Copy-on-Write トランザクションとワンタッチ巻き戻し**:
  - すべての編集を `jj` リビジョン上で管理し、`sys_tx_begin` / `sys_tx_describe` / `sys_tx_squash` / `sys_tx_rollback` により操作単位で安全に復元可能（監査ログは保持）。
- **独立 `jj workspace` による並列編集**:
  - `WorkspaceWorker` ごとに独立した一時ワークスペース（`ws-<sessionShort>-p<pid>` 等）を払い出し、終了時に自動クリーンアップ。
  - `.jj/repo` 実体単位の共有ロックと単一ミューテックス直列化により、並列作業時も `jj op log` の整合性を維持。
- **多親マージ・機械可読な競合解消**:
  - `sys_jj_merge` による多親マージ、`sys_jj_conflicts` による機械可読な競合検査、未解消時の誤 `squash` 防止（`ECONFLICT` ガード）。
  - 専任 `ConflictResolver` 子ワーカーによる非停止の競合解消と単一親平坦化（`sys_jj_integrate`）。
- **Stacked Changes（タスク積層）**:
  - `sys_task_stack` により `c_A -> c_B` のようにタスクを依存積層。親タスク修正時の自動リベースと `workspace update-stale` 自動追従に対応。

---

## 3. マルチプロセス制御・Heartbeat・Supervisor 自動回復

- **Dart `Isolate` による有界 IPC & シグナル制御**:
  - `sys_spawn` / `sys_wait` / `sys_exit` / `sys_send` / `sys_recv` / `sys_kill` によるマルチプロセス協調。
  - `SIGSTOP`（協調サスペンド）、`SIGCONT`（追加制約メッセージを注入して再開）、`SIGKILL`（プロセスツリーと一時ワークスペースの一括回収）をサポート。
- **ホスト側 Heartbeat 監視と非破壊 `sys_wait`**:
  - サブプロセスの上限（`maxWallTimeMs` 既定 10 分 / 最大 60 分、`maxSteps` 既定 32 / 最大 128）と無進行検知（`heartbeatTimeoutMs` 既定 5 分 / 最大 10 分）を監視。
  - `SIGSTOP` 中や承認待ち（`waitingApproval`）中は壁時計・Heartbeat タイマーを一時停止。
  - `sys_wait` タイムアウト時は子プロセスを殺さず進行中スナップショットを返し、継続監視や `sys_kill` が可能。
- **ProcessSupervisor 自動回復**:
  - 異常終了・タイムアウト・フォーマット崩壊時に汚染ワークスペースを破棄し、クリーン再試行や `fallbackModel` への切替をクオータ保存則を保ったまま実行。

---

## 4. コンテキスト管理・プロンプトキャッシュ最適化・統一推論強度制御

- **計 7 LLM プロバイダ対応**:
  - `local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat` を統一インターフェースで切り替え可能。
  - 起動時に有効プロバイダのチャット対応モデル一覧を並列取得し、`.agent_os/models.json` で有効化・許可リスト・同時実行数を制御。
- **コンテキストページング & Dirty Page Swap**:
  - プロンプト Prefix を壊さずに古いコンテキストを Clean Page 退避・Dirty Page Swap（`.agent_os/swap/` へ秘密マスク退避＋決定論的構造化 `SummaryPage` 圧縮）し、必要時に `sys_mem_pagein` で再展開。
- **マルチモーダル画像入力・単一ステップ仮想メモリ投影 & 純 Dart EXIF 除去**:
  - 全 7 LLM プロバイダで PNG / JPEG / WebP のインライン base64 画像入力（1 枚最大 `5 MiB`、1 ターン最大 `4 枚`・合計 `12 MiB`、`1..4096px`・`16 MP`・`20:1`、`uri` 非対応）に対応し、2 段構えの Vision Capability 判定（カタログ／Ollama `/api/show`／静的ファミリ表による送信前 `EINVAL: VISION_NOT_SUPPORTED` 拒否＋送信後 400/422/500 エラー正規化・リトライ 0 回）でサイレント画像破棄を防止。
  - ピクセル再エンコードなしの純 Dart チャンクストリッパで EXIF/XMP/テキストメタデータを無劣化除去（`Orientation != 1` はテキスト注記で伝達）し、`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`（コンテキストクオータ `100 MiB / 50 枚`、VFS 遮断）へアトミック保存。
  - 新規画像は当ターン Step 1 の Segment 2 にのみバイナリ投影し、完了直後に Segment 1 へ `[ImageRef]` テキストスタブとしてコミット＆Segment 2 クリアすることで KV Prefix Cache を保護。過去画像の再確認が必要なときはエージェントが `sys_mem_pagein({"mediaId": "..."})` で直後 1 ステップのみ Segment 2 へ再投影可能（全監査ログ・ACP 通知・タイムラインに base64 は 0 バイト）。
- **プロンプトキャッシュ自動最適化**:
  - OpenRouter / Nous Portal 向け `cache_control: {"type": "ephemeral"}` 自動付与・Sticky Routing（`x-session-id` / `session_id`）・推論モデル `reasoning_details` 正規化マージ。
  - OpenAI `prompt_cache_key` 自動付与。
  - Gemini `v1beta/cachedContents` による Segment 0 明示的 Context Caching（自動 TTL 延長・終了時 `DELETE`・透過フォールバック）。
  - 連続キャッシュミス検知（`PromptCacheMissMonitor`）による非中断警告通知。
- **統一推論強度制御（Reasoning Effort）**:
  - 共通 7 段階（`off` / `minimal` / `low` / `medium` / `high` / `xhigh` / `max`）＋未指定 `default` で推論強度を制御。
  - 未指定時はペイロード完全不変。モデル切替時は抽象値を保持したまま、対象モデルが対応する最近傍段階へ送信時に自動シフト。

---

## 5. マルチペルソナ・3 運用モード・5 階層スキル・オフライン診断

- **3 つの運用モード**:
  - **モード A（単体コーディングエージェント）**: `--bot-home` 未指定。既存リポジトリに対してそのまま動作。
  - **モード B（代表 Bot）**: `--bot-home <dir>` 指定。Bot ホームの人格・記憶・スキル・カンバンを統括。
  - **モード C（サブ Bot）**: `--bot-home <dir> --persona <id>` 指定。レビュアーや設計者など特化ペルソナとして稼働。
- **6 スロットコンテキスト合成 & 5 階層スキル探索**:
  - `PersonaManifest` 抽出と 6 スロット `ContextAssembler` により人格・記憶・ルール・作業コンテキストを合成。
  - ペルソナ固有 → 共有（`shared/skills`）→ プロジェクト（`.agents/skills` / `.agent_os/skills`）→ `--skills-dir` → `AGENT_OS_SKILLS_DIR` の 5 階層 First-Win 探索、CSpace 権限フィルタ、Run 内本文スナップショット固定を適用。
- **オフライン診断（`context inspect`）**:
  - LLM 通信を一切行わずに、6 スロット合成結果・`.jj/repo` 同一性判定・スキル解決結果・モデルおよび推論強度の解決結果を検査可能。

---

## 6. 自律成長（永続バックグラウンド内省）・Bootstrap 誕生モード

- **永続バックグラウンド内省**:
  - 親ターン終了から独立した永続ジョブキュー（`.agent_os/jobs/`）上で事後内省を実行。
  - `TrajectoryDistiller` が実行軌跡から摩擦・学びを抽出し、隔離ワークスペース（`ws-retro-<jobId>`）上の `RetrospectiveRunner` が `CapRight.skillGrow` 限定の 7 種システムコールでスキル・記憶を更新（`[growth:<personaId>]` 自動統合、`tentative -> verified` 自動昇格）。
  - Kernel Validator による権限昇格禁止・サイズ上限・類似スキル乱立ガードを備え、ユーザー手編集と競合時は `conflict_pending` として安全保留。
- **Bootstrap（誕生）モード**:
  - `SOUL.md` が存在しない未初期化 Bot ホームを自動検知し、対話を通じて人格・初期設定を確定（`sys_persona_bootstrap_commit` → `[genesis:default]`）した後、通常モードへ自動遷移。
- **常駐アクター・構造化停止・再起動またぎ永続 Resume**:
  - `SessionKey(personaId, contextId)` による並列アクター管理と、プロバイダ別並列度セマフォ（`ProviderExecutionQueue`）。
  - `sys_request_input` / `sys_report_blocked` による構造化停止と、デーモン再起動をまたぐ永続 Suspend / Resume（`.agent_os/sessions/`）。

---

## 7. 永続カンバンボード・職務分掌・二階層実行予算・ペルソナ間連携

- **永続カンバンボード・6 カラム構成・常時編集＆タスク分解**:
  - 横 1 列 6 カラム（`Backlog` / `Ready` / `In Progress` / `Blocked`［`needs_input`・`blocked`・`conflict`・`failed` を独立集約］ / `Review` / `Done`）で進行状況を可視化。
  - 登録済みカードの常時編集、UI・チャット双方からの順列（`sortOrder`）変更、要件分析によるサブタスク分解プレビュー一括起票に対応。
  - モード B/C は `<botHome>/board/cards/<cardId>/card.md`、モード A は `<cwd>/.agent_os/kanban/cards/<cardId>.json` へ永続化。
  - デーモン再起動時は未完了カードのワークスペースを保持したまま `in_progress -> paused` へ安全降格して復元（`workspaceArchived: true` カードは再アタッチ／`blocked` 降格をスキップし、`integrating` 中断時は本流到達有無に応じて収束または `needs_input` 停止）。
- **非同期自動本流マージ・コンフリクト隔離・実行依存ゲート・プラン完了確定／一括 Squash・WS 自動回収**:
  - **非同期自動本流マージ（`BoardMainlineIntegrator`）**: `done` 承認直後に `_cardMutex` 外の `.jj/repo` 単位優先度 FIFO キューで `jj new` ベースの本流マージ・中間 `empty` 自動掃除・3 重冪等統合を実行（空変更は `skipped_empty`）。
  - **コンフリクト隔離＆再統合**: 本流競合時は自動リトライせず本流 `@` を無傷（`hasConflicts: false`）に保ったまま `BoardActorType.system` 限定遷移で `done -> conflict`（パターン B-1 隔離 WS 保持）または `done -> needs_input`（人間 dirty `@` 単独衝突）へ分離し、解消後に `board_retry_integrate` で再統合可能。
  - **実行依存ゲート（`dependsOnCardIds`）と最新本流追従**: 作成／更新時の 3 色 DFS 循環検査、依存先の `done` ＋本流統合完了による自動 `backlog -> ready` 昇格、および未着手ルートカードの実行開始時における最新確定本流ベースへの自動 `rebase` 追従（Stacked 子孫へは `syncCardAndCascade` 伝播）。
  - **`Kind: acceptance` 自動クローズ（`PlanStatusMainlineFinalizer`）＆人間承認付きプラン一括 `squash`**: `Kind: acceptance` カード本流統合直後に決定論的検証（全対象 `changeId` 本流到達・全 `今回実装` REQ `pass`・`state: accepting`）を通過した場合のみ本流 `90_status.md`（`state: done`＋統合状態 6 項目）と `docs/plan_index.md`（`done`＋UTC 日付）をパス限定コミットで自動確定（異常時は 0 バイト無改変で `needs_input` 停止）。完了プランは `ApprovalGate`（`askUser`）承認付きの `board_plan_squash` で 1 確定コミットへ圧縮可能。
  - **6 条件 AND 自動・親連鎖 `ws-card-*` 回収**: 本流統合確認・非アクティブ・子孫なし等 6 条件を満たした時点で `abandonChange: false` により `ws-card-*` を自動アーカイブ回収し、葉完了時は親祖先もボトムアップ連鎖回収。
- **カーネル強制の職務分掌ガード**:
  - 実装に関与したペルソナ（`implementedByPersonaIds`）を自動記録し、実装者自身による `review -> done` 自己承認を `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否。
  - 差し戻し回数上限（`maxReworks`）や再計画上限到達時は `needs_input` へ自動エスカレーション。
- **二階層実行予算・ハイブリッドグループチャット・共有テキストボード**:
  - 代表 Bot の調整予算とカード予算（`CardBudget`）／相談ミニバケットを分離管理。
  - 同期 Read-Only 相談（`sys_ask_persona`）、非同期カード投入（`sys_dispatch_card`）、職務分掌付き状態遷移（`sys_board_transition`）、カード一覧／詳細取得／編集／順列変更（`sys_board_list` / `sys_board_get` / `sys_board_update` / `sys_board_reorder`）、共有テキストボード共同読み書き（`sys_shared_board_list` / `sys_shared_board_read` / `sys_shared_board_write`）によるチーム協調。
  - プロファイル別シングルチャット分離と、全プロファイル参加のハイブリッド進行グループチャット（`@mention` 連鎖＋会話停止時ラウンドロビン口挟み／無言 `PASS` 収束＋回数上限強制）に対応。グループチャットへの画像添付は `chat:group` スコープの Blob を複数ペルソナ間でゼロコピー共有し、未読画像を各ペルソナのターン Step 1 へ投影（Vision 非対応ペルソナ混在時もラウンドを破壊せず安全スキップ・継続）。

---

## 8. 外部連携・クライアント群

- **無菌室 Web 調査**:
  - `/workspace` 権限を持たない `WebResearcher` 子プロセス専用の `sys_web_search` / `sys_web_fetch`（SSRF 完全遮断・公開 IP テキスト MIME 限定）。
- **`stdio` MCP クライアント**:
  - 外部 MCP サーバーを Segment 0 固定スキーマで接続（Prefix キャッシュ保護・Ring 2 承認ゲート必須・秘密環境変数除去）。
- **3 つの公式実行バイナリ**:
  - `agent_os_daemon.exe`: ACP v1 `stdio` サーバー（Zed 等の外部 ACP クライアントからも接続可能）。
  - `acp_cli_client.exe`: 対話 REPL・バッチ実行・オフライン診断 CLI。
  - `acp_kanban_app.exe`: `127.0.0.1` 限定・CSRF 保護・外部 URL ゼロの 3 ペイン統合ローカル Web ワークベンチ（左: Bot/プロファイル一覧、中央: シングル／グループチャット、右: カンバン・共有テキスト・プロファイル設定・自己改善・ログ／プロセスの 5 タブ、無再起動 `cwd`/Bot ホーム切替対応）。
