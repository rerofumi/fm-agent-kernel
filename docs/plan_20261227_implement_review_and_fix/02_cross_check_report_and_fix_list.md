# 機能一覧 独立クロスチェックレポート ＆ 優先修正リスト

作成日: 2026-12-27  
対象: [docs/feature.md](../feature.md)（全 9 章）および先行レポート [01_feature_implementation_report.md](01_feature_implementation_report.md) に対する独立した静的コード照合（テスト実行・ビルド・コード修正は未実施）。

---

## 1. 要約

- **主要機能の実装漏れ・配線漏れ・主要数値の誤りはゼロ**:
  - 14 パッケージ構成および DAG 境界、コア固定 43 syscall（うち Service IPC 3 種）、本番 Ring 1 サービス 7 種、フル構成 ACP リクエスト 65 ルート（コア 26 + Ring 1 39）、3 実行バイナリ、全 7 LLM プロバイダの画像送信対応を確認。
- **先行レポート（`01`）既出の差分 3 件・条件付き 6 件**:
  - 既出の差分 3 件（§5 スキル探索順・§4 モデル一覧取得契機・§7 職務分掌の実装層）および条件付き 6 件の指摘は、いずれも実コードと一致していることを再検証済み。
- **本クロスチェックでの新規検出（計 7 件）**:
  - **コード側の実装漏れ候補: 2 件**（§1 Mode C における代表ペルソナ記憶の VFS ACL 漏れ、§5 ライブ診断 `inspectBootstrap()` の `cliSkillsDirs` 未伝達）
  - **先行レポートで見落とされていた記述・挙動差: 5 件**（§1 共通ハードガードの Ring 2 挙動、§6 `Kernel Validator` の実装層ズレ、§6 `agent_observer` の `byService` 集計範囲、§4 統一推論強度シフトの例外 2 プロバイダ、§3 `ProcessSupervisor` クラス名不在）

---

## 2. まず修正したほうが良い項目リスト（優先度順）

### A. コード修正を優先すべき項目（2 件）

| 優先度 | ID | 対象・箇所 | 現状と問題点 | 推奨する修正方針 |
| --- | --- | --- | --- | --- |
| **P1（高）** | `FIX-CODE-01` | **§1 VFS ACL（Mode C 代表ペルソナ記憶の保護）**<br>[session_context_compiler.dart](../../packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart#L83-L145) | `retrospective` / `memoryConsolidate`（L107-L113）では Mode C サブペルソナに対し代表ペルソナの `/workspace/MEMORY.md`・`/workspace/journal`・`/workspace/skills` を `deniedSubpaths` に追加しているが、**Task Phase（L136-L143）および Consult / GroupChat（L83-L91）にはこの分岐が抜けている**。そのため、Mode C サブペルソナから他サブペルソナの記憶は遮断されるのに、代表ペルソナの `MEMORY.md`・`journal` は `readOnlySubpaths` 経由で読取可能になっている。 | Task Phase および Consult / GroupChat の `VfsAclPolicyBuilder.build()` で、`roots.mode == ExecutionMode.modeC`（かつ `roots.isTargetDerivedFromAgentHome`）のときに代表ペルソナの `/workspace/MEMORY.md`・`/workspace/journal` を `deniedSubpaths` に追加する（設計上サブペルソナに代表記憶を読ませる意図がある場合は、逆に `feature.md` と `retrospective` との整合を明文化する）。回帰テストを追加。 |
| **P2（中）** | `FIX-CODE-02` | **§5 ライブ診断のスキル探索ルート**<br>[context_inspection_service.dart](../../packages/agent_runtime/lib/src/context_inspection_service.dart#L445-L447) | オフライン診断 `inspect()` は 5 階層すべてを解決するが、ライブセッション向け `inspectBootstrap()` では `SkillDirectoryLoader.resolveSearchRootsForExecutionRoots()` に `cliSkillsDirs` を渡していない。`--skills-dir` 指定時にライブ診断（RPC / UI）の `skillSearchRoots` から CLI 指定ルートが欠落する。 | `BootstrapResult`（または `ExecutionRoots` / 起動設定）から `cliSkillsDirs` を保持・参照できるようにし、`inspectBootstrap()` でも `cliSkillsDirs` を渡してオフライン診断と一致させる。 |

### B. ドキュメント（[docs/feature.md](../feature.md)）の修正を優先すべき項目（8 件）

実装が設計意図通りであり、ドキュメント側の記述を実コードへ合わせるべき項目です（先行レポート既出 3 件 + 本クロスチェック新規 5 件）。

| 優先度 | ID | 対象章・項目 | 現在の記述（`docs/feature.md`） | 修正方針（実コードの正確な挙動） |
| --- | --- | --- | --- | --- |
| **P1（高）** | `FIX-DOC-01` | **§5 5 階層スキル探索順**（既出）<br>[skill_directory_loader.dart](../../packages/agent_drivers/lib/src/skills/skill_directory_loader.dart#L119-L195) | ペルソナ固有 → 共有 → プロジェクト → `--skills-dir` → `AGENT_OS_SKILLS_DIR` | 実際の First-Win 探索順である **`--skills-dir` → `AGENT_OS_SKILLS_DIR` → ペルソナ固有 → 共有（`shared/skills`）→ プロジェクト（`.agents/skills` / `.agent_os/skills`、Mode A または外部リポジトリ時のみ）** へ修正する。同名スキルの上書き優先順位が逆になるため最優先。 |
| **P1（高）** | `FIX-DOC-02` | **§1 共通ハードガードの「無条件拒否」**（新規）<br>[sys_exec_classifier.dart](../../packages/agent_drivers/lib/src/exec/sys_exec_classifier.dart#L66-L114)<br>[anti_git_habit_guard_hook.dart](../../packages/agent_drivers/lib/src/hooks/anti_git_habit_guard_hook.dart#L49-L78) | 共通ハードガードおよび `AntiGitHabitGuardHook` により、生 `git`/`jj`、シェル実行ファイル、ネットワークコマンド、メタ文字を無条件拒否 | セキュリティ境界の誤解を避けるため、**無条件ブロックは `AntiGitHabitGuardHook` による生 `git`/`jj` コマンドおよび Ring 3 でのハードガード該当コマンドであり、Ring 2（`LeadAgent`）ではシェル・ネットワークコマンド・メタ文字は許可リスト登録不可（`askUser` でユーザー承認必須）** である旨を正確に書き分ける。 |
| **P2（中）** | `FIX-DOC-03` | **§4 モデル一覧の取得契機**（既出）<br>[session_lifecycle_rpc_handlers.dart](../../packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart#L183-L185) | 起動時に有効プロバイダのチャット対応モデル一覧を並列取得 | デーモン起動時は通信せず（`TA-05`）、**初回 `session/new` 時に有効プロバイダのチャット対応モデル一覧を並列取得** する旨へ修正する。 |
| **P2（中）** | `FIX-DOC-04` | **§7 職務分掌・§6 `Kernel Validator` の実装層**（既出＋新規）<br>[board_state_machine.dart](../../packages/agent_kanban/lib/src/domain/board_state_machine.dart#L244-L267)<br>[skill_mutation_validator.dart](../../packages/agent_growth/lib/src/drivers/skill_mutation_validator.dart#L8-L50) | §7「カーネル強制の職務分掌ガード」<br>§6「Kernel Validator による権限昇格禁止…」 | いずれも実体の検証・拒否は **Ring 1 サービス（`agent_kanban` / `agent_growth`）** が担い、Ring 0 は `svc:*` / `CapRight.skillGrow` の権限検証を担う構成へ記述を揃える。 |
| **P2（中）** | `FIX-DOC-05` | **§6 `agent_observer` のサービス別集計項目**（新規）<br>[observer_aggregator.dart](../../packages/agent_observer/lib/src/observer_aggregator.dart#L249-L305) | セッション／ペルソナ／サービス別のトークン消費・KV キャッシュ・ページング・`INVALID_ARGS` 率…をリアルタイム集計 | **トークン消費・KV キャッシュ・ページングは全体／セッション／ペルソナ別**、**サービス別（`byService`）は syscall 件数・`INVALID_ARGS` 率・拒否数・実行時間** を集計する旨を明確化する。 |
| **P3（低）** | `FIX-DOC-06` | **§4 統一推論強度の最近傍シフト対象**（新規）<br>[reasoning_effort_mapper.dart](../../packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart#L462-L497) | モデル切替時は対象モデルが対応する最近傍段階へ送信時に自動シフト | 主要 5 プロバイダでは最近傍シフトを行い、**`nous-portal` / `openai-compat` は抽象値をそのまま `reasoning_effort` としてパススルー送信する** 旨を補足する。 |
| **P3（低）** | `FIX-DOC-07` | **§3 `ProcessSupervisor` クラス名**（新規）<br>[supervised_task_runner.dart](../../packages/agent_runtime/lib/src/worker/supervised_task_runner.dart#L189) | `ProcessSupervisor` 自動回復 | 実体クラス名（`SupervisedTaskRunner`）に合わせるか、概念名としてバッククォートを外す。併せて再起動ポリシーの既定が `never`（`on_failure` 指定時に自動再試行）である点を補足する。 |
| **P3（低）** | `FIX-DOC-08` | **先行レポート「条件付き」の断定表現の緩和**（既出）<br>[01_feature_implementation_report.md](01_feature_implementation_report.md) | 「絶対保証」「0 バイト」「SSRF 完全遮断」「索引 71 tok」等の断定・計測表現 | 実装実態に合わせ、過剰な絶対表現（「絶対保証」「完全遮断」等）を実態に即した表現へ整える（任意）。 |

---

## 3. 独立クロスチェック詳細ログ（章別サマリ）

### §1〜§3（保護リング・Jujutsu・マルチプロセス）

- **新規検出**:
  - `FIX-CODE-01`（Mode C サブペルソナでの代表ペルソナ記憶 `deniedSubpaths` 漏れ）
  - `FIX-DOC-02`（共通ハードガードの Ring 2 `askUser` vs Ring 3 `deny` の差異）
  - `FIX-DOC-07`（`ProcessSupervisor` クラス名不在）
- **確認済み**:
  - 14 パッケージ・DAG 境界、コア 43 syscall（Service IPC 3 種含む）、7 本番サービス、`--profile full|coding|core` と個別有効化・無効化。
  - Hook V2（`HookAfterEnrichError`、事前 Fail-Closed / 事後 Fail-Open、`ServiceAttributed*Hook`、`deriveChildSession` 継承マトリクス）。
  - Capability（`requestApproval` / `skillGrow` / `mcpCall` / `svc:<serviceId>`）、Quota（チャット既定 64 / カンバン既定 200、無再起動更新、`uncachedPromptTokens`）。
  - `exec_policy.json`、Ring 3 承認オプトイン（`workspace_worker` / `conflict_resolver` 限定）、`sys_request_approval`、FIFO・PID 限定 `allow_always`、`svc:<serviceId>:<command>:<sig>`。
  - `sys_tx_*`、`ws-<sessionShort>-p<pid>`、`JjRepositoryLockRegistry`、`sys_jj_merge`/`conflicts`/`integrate`、`ECONFLICT` ガード、`kanban_task_stack`（旧名 `sys_task_stack` 互換）。
  - `Isolate` 6 syscall、`SIGSTOP`/`SIGCONT`（制約注入）/`SIGKILL`、Heartbeat 監視定数（壁時計 10/60 分・ステップ 32/128・無進行 5/10 分）、停止・承認待ち中の一時停止、非破壊 `sys_wait`、`SupervisedTaskRunner` 回復経路。

### §4〜§6（LLM・コンテキスト・画像・ペルソナ・Growth・Observer）

- **新規検出**:
  - `FIX-CODE-02`（`ContextInspectionService.inspectBootstrap()` での `cliSkillsDirs` 未伝達）
  - `FIX-DOC-04`（§6 `Kernel Validator` の Ring 1 実装層ズレ）
  - `FIX-DOC-05`（`ObserverAggregator._recordLlmIo()` が `_byService` を更新しない点）
  - `FIX-DOC-06`（`nous-portal` / `openai-compat` の推論強度パススルー）
- **既出差分の再確認**:
  - `FIX-DOC-01`（5 階層スキル探索順）、`FIX-DOC-03`（モデル一覧の初回 `session/new` 遅延並列取得）
- **確認済み**:
  - 全 7 LLM プロバイダ登録および**全 7 プロバイダでの画像送信実装**（Ollama `images`、OpenAI Compat 3 種 `image_url`、OpenAI `input_image`、Gemini `inlineData`）。
  - 画像上限（5 MiB / 4 枚・12 MiB / 1..4096px / 16 MP / 20:1 / `uri` 拒否）、2 段 Vision 判定（送信前 `EINVAL: VISION_NOT_SUPPORTED`・送信後リトライ 0 回）、純 Dart EXIF 除去と `Orientation != 1` 注記、Blob 保存（100 MiB / 50 枚、VFS 遮断）、Segment 2 単一ステップ投影と `[ImageRef]`・`mediaId` 再投影。
  - 3 段階ツール露出、Dirty Page Swap（`.agent_os/swap/`、秘密マスク、`sys_mem_pagein`）、プロンプトキャッシュ（OpenRouter/Nous Portal ホワイトリスト対象への `cache_control`・Sticky Routing・`reasoning_details`、OpenAI `prompt_cache_key`、Gemini `v1beta/cachedContents`、`PromptCacheMissMonitor`）。
  - 3 運用モード、6 スロット合成、オフライン `context inspect` の全出力項目（`mountedServices`・Segment 0 推定トークン内訳含む）。
  - `agent_growth`（`hidden`、`BackgroundJobStore` v2、`--profile coding` 非マウント、Decision トリアージ強制バイパス 3 条件、`ws-retro-<jobId>`、`CapRight.skillGrow` 限定 7 操作、`[growth:<personaId>]`、`tentative -> verified`、`growth_revert`、`skill_promote_shared`、`conflict_pending`）。
  - `agent_observer`（`hidden`、`ServiceHostCore` のみ、RPC・`serviceStatus.observer`・CLI `/observer`）、Bootstrap モード、`SessionKey`・`ProviderExecutionQueue`・構造化停止・`.agent_os/sessions/` 再開。

### §7〜§9（カンバン・合議・共有ボード・Decisions・MCP Hub・3 バイナリ）

- **新規検出**: なし（先行レポートの判定と完全一致）。
- **既出差分の再確認**:
  - `FIX-DOC-04`（§7 職務分掌の Ring 1 実装層ズレ）
- **確認済み**:
  - カンバン 6 カラム・各種 UI/チャット操作・コマンド名と露出区分（`direct` 6 種［`task_stack` 含む］+ `discoverable` 1 種 `board_reorder`）・永続化（Mode B/C `card.md` / Mode A `.json`）・再起動復元（`in_progress -> paused`）・`BoardMainlineIntegrator`・競合隔離＆`board_retry_integrate`・`dependsOnCardIds` 3 色 DFS ＆自動昇格／追従・`PlanStatusMainlineFinalizer`・`board_plan_squash`・6 条件 AND 親連鎖 `ws-card-*` 回収。
  - `agent_conference`（`brainstorm`/`delphi`/`debate`、`conference_convene` 3 層再帰遮断・隔離・ミニ予算、グループチャット画像ゼロコピー共有＆Vision 非対応スキップ）。
  - `agent_shared_board`（`<botHome>/shared_boards/*.md` VFS Read-Only、`shared_board_{list,read,write}`、Web UI / CLI `/board`）。
  - `agent_decision`（6 プロバイダ、`openai-compat` 2 方言、`nous-portal` 0 HTTP 拒否、生 API キー直書き禁止、未設定時 0 tok & 0 HTTP、`evaluate`/`rank` 2 コマンド、`RuntimeDecisionEvaluationPort` 相互 import ゼロ＆Fail-Open）。
  - `agent_mcp_hub`（`stdio` + Streamable HTTP、4 層 SSRF、旧 `"sse"` 拒否、Lazy 接続・404 復旧・`tools/list_changed`、`discoverable` 4 コマンド、4 ソース設定統合、ペルソナ ACL・セッション種別遮断・承認署名・`<untrusted_mcp_output>` 検疫）。
  - 無菌室 `WebResearcher`（`sys_web_search` / `sys_web_fetch`、公開 IP・テキスト MIME 制限）。
  - 3 バイナリ: `agent_os_daemon.exe`（フル構成 **65 RPC ルート = コア 26 + Ring 1 39** を実数検算で一致確認）、`acp_cli_client.exe`（記載の全スラッシュコマンド登録確認）、`acp_kanban_app.exe`（Pure-Wire `agent_wire` のみ依存、外部 URL 0 件、3 ペイン・右 5 タブ・各設定ルート確認）。
