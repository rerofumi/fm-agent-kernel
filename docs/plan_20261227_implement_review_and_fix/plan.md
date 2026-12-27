# Light 計画書 (`r1`): 機能実装クロスチェック指摘の修正（VFS ACL・ライブ診断・feature.md 同期）

- **進捗正本（90）**: [90_status.md](./90_status.md)
- **基準版**: `e6a3cfb7711e`（`main*`）
- **根拠レポート**:
  - [01_feature_implementation_report.md](./01_feature_implementation_report.md)
  - [02_cross_check_report_and_fix_list.md](./02_cross_check_report_and_fix_list.md)

---

## 1. 目的・代表操作と成功結果

### 目的
機能一覧（`docs/feature.md`）と本番ソースの独立クロスチェック（`01` / `02`）で検出された **コード実装漏れ 2 件（`FIX-CODE-01`, `FIX-CODE-02`）** および **ドキュメント記述差 8 件（`FIX-DOC-01`〜`FIX-DOC-08`）** を解消し、Mode C サブペルソナの記憶プライバシー境界・ライブセッション診断のオフライン診断整合性・`docs/feature.md` の実コード一致を確立する。

### 代表操作と成功結果
1. **Mode C サブペルソナの Bot Home 操作（Task Phase / Consult / GroupChat）**:
   - Mode C サブペルソナ（例: `architect`）が Bot Home 由来ワークスペース（`isTargetDerivedFromAgentHome == true`）上で代表ペルソナ記憶 `/workspace/MEMORY.md` または `/workspace/journal` へ読取・書込・直接パターン `glob`/`grep` を試みた際、`EACCES: PROTECTED_PERSONA_PATH` で拒否される。
   - 同時に、代表ペルソナ自身（Mode B）の自己記憶読取、Mode C の外部リポジトリ作業（`!isTargetDerivedFromAgentHome`）、Mode C 自身の `profiles/<self>/MEMORY.md` 読取、Mode C の `/workspace/skills` 読取、および Mode A の通常動作は従来どおり成功する。
2. **`--skills-dir` / `AGENT_OS_SKILLS_DIR` 付きライブセッションのコンテキスト診断**:
   - `KernelBootstrap.create` に `skillsDirs`（CLI `--skills-dir`）および `skillsDirEnv` を渡して構築したライブセッションに対し `ContextInspectionService.inspectBootstrap(bootstrap)` を実行すると、返却レポートの `skillSearchRoots` に CLI 指定ルートおよび環境変数ルートが First-Win 順で含まれ、同一条件のオフライン `ContextInspectionService.inspect(...)` と一致する。
3. **`docs/feature.md` の参照**:
   - スキル探索順・共通ハードガード・モデル一覧取得契機・職務分掌／SkillMutationValidator の実装層・`agent_observer` サービス別集計・推論強度パススルー例外・`SupervisedTaskRunner` 名称と既定再起動ポリシー・断定表現の 8 項目がすべて実コードの挙動と一致している。

### 範囲 / 対象外
- **範囲**:
  - `packages/agent_runtime` の VFS ACL 構築・ライブコンテキスト診断の最小修正およびユニット／統合回帰テスト追加。
  - `docs/feature.md` の該当 8 件の記述同期。
- **対象外**:
  - 新規パッケージ追加・外部依存変更・14 パッケージ DAG 変更・ACP Wire スキーマ変更。
  - `agent_workbench` Web UI アセット変更および 3 本の AOT `.exe` 再ビルド（本修正は `agent_runtime` と `docs/feature.md` に閉じ、Web UI 変更を伴わない）。
  - `docs/architect.md` / `docs/reference.md` など `docs/feature.md` 以外の現行ドキュメント改訂（今回のクロスチェック指摘外）。

---

## 2. 要求と受け入れ条件

| ID | 要求・根拠 | 対象設計ID | 状態 | 受け入れ条件 | 確認方法 / Evidence class |
| --- | --- | --- | --- | --- | --- |
| **REQ-01** | Mode C サブペルソナにおいて、Bot Home 由来ワークスペース上の代表ペルソナ記憶（`/workspace/MEMORY.md`・`/workspace/journal`）を Task Phase および Consult / GroupChat で VFS ACL（`deniedSubpaths`）により遮断する。<br>根拠: `02_cross_check_report_and_fix_list.md` `FIX-CODE-01`、`docs/plan_20261129_profiles_and_skills/42_spec_context_and_skills.md` `[D-804]` | `D-3101` | `今回実装` | 1. Mode C × `isTargetDerivedFromAgentHome == true` の Task Phase / Consult / GroupChat で `aclPolicy.deniedSubpaths` に `/workspace/MEMORY.md` と `/workspace/journal` が含まれ、実 `SyscallGate` 経由の読取・書込が `EACCES: PROTECTED_PERSONA_PATH` で拒否される。<br>2. Mode B（代表ペルソナ自身）・Mode A・Mode C 外部リポジトリ（`!isTargetDerivedFromAgentHome`）では `/workspace/MEMORY.md`・`/workspace/journal` が `deniedSubpaths` に追加されない。<br>3. Mode C の Task Phase / Consult / GroupChat で `/workspace/skills` は `deniedSubpaths` に含まれず読取可能であり、`retrospective` / `memoryConsolidate` の既存 ACL 挙動も維持される。 | `mise exec -- dart test` による回帰テスト実行＋実装照合 / `E1`, `E3` |
| **REQ-02** | ライブセッション診断 `ContextInspectionService.inspectBootstrap()` に `KernelBootstrap` が保持する `skillsDirs`（`cliSkillsDirs`）および `skillsDirEnv` を伝達し、オフライン診断 `inspect()` と `skillSearchRoots` を一致させる。<br>根拠: `02_cross_check_report_and_fix_list.md` `FIX-CODE-02` | `D-3102` | `今回実装` | 1. `skillsDirs`（および `skillsDirEnv`）を指定して生成した `KernelBootstrap` に対し `ContextInspectionService.inspectBootstrap(bootstrap)` を呼ぶと、`report.skillSearchRoots` が同一条件の `ContextInspectionService.inspect(request)` と一致し、CLI 指定ルートが先頭（Tier 1）に含まれる。<br>2. 既存の `inspectBootstrap(bootstrap)` 呼び出しシグネチャとの後方互換を維持し、HTTP 通信 0 件（ゼロ HTTP）および 14 パッケージ DAG 境界違反なし、`mise run analyze` エラー・警告 0 件を満たす。 | `mise exec -- dart test`＋`mise run analyze`＋実装照合 / `E1`, `E3` |
| **REQ-03** | `docs/feature.md` の実コードとの記述差 8 件（`FIX-DOC-01`〜`FIX-DOC-08`）を実コードの正確な挙動・表現へ同期する。<br>根拠: `02_cross_check_report_and_fix_list.md` `FIX-DOC-01`〜`FIX-DOC-08`、`01_feature_implementation_report.md` | `D-3103` | `今回実装` | `FIX-DOC-01`〜`FIX-DOC-08` の全 8 項目について、`docs/feature.md` の更新後記述が対応する実コードの実装挙動と矛盾なく一致し、過剰な断定表現（「絶対保証」「0 バイト」「SSRF 完全遮断」および未固定計測値「索引 71 tok」）が実態に即した表現へ改められている。 | `docs/feature.md` と対応実装箇所の 1 件ずつの静的照合 / `E3` |

---

## 3. 変更方法（設計詳細）

### 3.1 REQ-01 設計

D-3101: Mode C サブペルソナにおける代表ペルソナ記憶（`/workspace/MEMORY.md`・`/workspace/journal`）の VFS ACL 保護（[REQ-01]）

#### 現行構造と問題点
- `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart` の `VfsAclPolicyBuilder.build()` において、`retrospective` / `memoryConsolidate` 分岐のみ `if (roots.mode == ExecutionMode.modeC)` で `/workspace/MEMORY.md`・`/workspace/journal`・`/workspace/skills` を `deniedSubpaths` へ追加している。
- 一方、**Consult / GroupChat 分岐（`isConsultSession || isGroupChatSession`）** および **Task Phase の Bot Home 分岐（`roots.isTargetDerivedFromAgentHome == true`）** では `_discoverOtherPersonaIds(...)`（`<agentHomeDir>/profiles/*` のみ走査）しか対象にしておらず、Bot Home ルート直下に置かれる代表ペルソナ（`default`）の `/workspace/MEMORY.md` および `/workspace/journal` が `deniedSubpaths` から漏れていた。

#### 変更内容
1. `VfsAclPolicyBuilder`（`packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`）に共通ヘルパー `_collectCrossPersonaMemoryDeniedSubpaths` を切り出し、以下を一元生成する：
   - `_discoverOtherPersonaIds(agentHomeDir: agentHomeDir, currentPersonaId: currentPersonaId)` の各 `other` について `/workspace/profiles/$other/MEMORY.md` および `/workspace/profiles/$other/journal`。
   - さらに **`roots.mode == ExecutionMode.modeC`** の場合は、代表ペルソナ記憶として **`/workspace/MEMORY.md`** および **`/workspace/journal`** を追加する。
2. 以下の 2 分岐でこのヘルパーを使用する（いずれも `roots.isTargetDerivedFromAgentHome == true` のときのみ適用）：
   - **Consult / GroupChat 分岐**（`isConsultSession || isGroupChatSession`）
   - **Task Phase の Bot Home 分岐**（`roots.isTargetDerivedFromAgentHome == true`）
3. **既存挙動の維持条件・境界**:
   - **`/workspace/skills` を追加しない理由**: Task Phase / Consult / GroupChat では他サブペルソナの `/workspace/profiles/<other>/skills` や `SOUL.md` も `deniedSubpaths` ではなく `readOnlySubpaths`（読取可・書込不可）として扱う設計（`[D-804]`）である。代表ペルソナについても `/workspace/SOUL.md`・`/workspace/AGENTS.md`・`/workspace/skills`・`/workspace/shared/skills` は `readOnlySubpaths` のまま読取可とし、記憶・日誌（`MEMORY.md`・`journal`）のみを他ペルソナと対称に `deniedSubpaths` へ入れる。
   - **`retrospective` / `memoryConsolidate` 分岐との整合**: 当該分岐は従来どおり他ペルソナの `/workspace/profiles/<other>` 全域および Mode C 時の `/workspace/MEMORY.md`・`/workspace/journal`・`/workspace/skills` を `deniedSubpaths` とする既存コードを変更しない。
   - **評価優先順位（競合規則）**: `VfsNamespace.resolveVirtualPath`（`[D-804]`）は `deniedSubpaths`（`EACCES: PROTECTED_PERSONA_PATH`）を `readOnlySubpaths`（`EACCES: READ_ONLY_SUBPATH`）より先に評価するため、`botHomeTaskReadOnlySubpaths`（または Consult/GroupChat の `['/workspace']`）に `/workspace/MEMORY.md`・`/workspace/journal` が残っていても Mode C では確実に `EACCES: PROTECTED_PERSONA_PATH` で読取・書込・直接 `glob`/`grep` が拒否され、広域 `/workspace` 走査からは非露出スキップされる。
   - **他モードへの無影響**:
     - Mode B（`roots.mode == ExecutionMode.modeB`）: 代表ペルソナ自身の `/workspace/MEMORY.md`・`/workspace/journal` は `deniedSubpaths` に含まれず読取可能（書込は従来どおり `readOnlySubpaths` で保護）。
     - Mode C 外部リポジトリ（`!roots.isTargetDerivedFromAgentHome`）: 早期 return により `deniedSubpaths` は空のまま。外部リポジトリ内の同名ファイルに影響しない。
     - Mode A（`!roots.isBotMode`）: 早期 return により無影響。
   - **子プロセス・`boundTask`・`agent_decision` への自動波及**: `VfsNamespace.withWorkspaceHostRoot` / `deriveForChild` が `deniedSubpaths` を単調増加継承するため、Ring 3 子ワーカー・Stacked Task 切替・`agent_decision` の VFS 読取へ追加配線なしで波及する。

---

### 3.2 REQ-02 設計

D-3102: `KernelBootstrap` からの `skillsDirs` / `skillsDirEnv` 公開と `ContextInspectionService.inspectBootstrap()` への伝達（[REQ-02]）

#### 現行構造と問題点
- `KernelBootstrap`（`packages/agent_runtime/lib/src/kernel_bootstrap.dart`）は生成時に `config.skillsDirs` および `config.skillsDirEnv` を受け取り、すでに不変フィールド `_skillsDirs` / `_skillsDirEnv` として保持している（`reloadContext()` でも再利用済み）。
- しかし外部公開 getter がないため、`ContextInspectionService.inspectBootstrap()`（`packages/agent_runtime/lib/src/context_inspection_service.dart`）は `SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(executionRoots: bootstrap.executionRoots)` とだけ呼び出しており、`cliSkillsDirs` と `envSkillsDir` が欠落していた。
- なお、`packages/agent_acp/lib/src/server/context_inspect_rpc_handlers.dart`（`_fm_agent_os/context_inspect` RPC）は `ContextInspectionService.inspect(req)` 経路で既に `host.config.skillsDirs` / `host.config.skillsDirEnv` を渡しているため、`agent_acp` 側の変更は不要である。

#### 変更内容
1. `KernelBootstrap`（`packages/agent_runtime/lib/src/kernel_bootstrap.dart`）に読み取り専用 getter を 2 つ追加する：
   - `List<String> get skillsDirs => _skillsDirs;`（コンストラクタで既に `List<String>.unmodifiable(skillsDirs)` 済み）
   - `String? get skillsDirEnv => _skillsDirEnv;`
2. `ContextInspectionService.inspectBootstrap()`（`packages/agent_runtime/lib/src/context_inspection_service.dart`）を更新する：
   - 任意名前付き引数 `Map<String, String>? environment` を追加（既定 `null`、既存呼び出しと 100% 後方互換）。
   - `SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(...)` 呼び出しを以下へ変更する：
     ```dart
     final scopedRoots = SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(
       executionRoots: bootstrap.executionRoots,
       cliSkillsDirs: bootstrap.skillsDirs,
       envSkillsDir: bootstrap.skillsDirEnv,
       environment: environment,
     );
     ```
3. **互換性・失敗時・DAG 制約**:
   - 既存の `inspectBootstrap(bootstrap)` 呼び出し元は引数変更不要。
   - `skillsDirs` 未指定時（既定 `const <String>[]`）および `skillsDirEnv == null` 時は従来と同じ結果になる。
   - `reloadContext()` 後も `_skillsDirs` / `_skillsDirEnv` は `final` で保持されるため失効しない。
   - 変更は `packages/agent_runtime` 内に閉じており、14 パッケージ DAG（コア 5 パッケージが Ring 1 へ依存しないこと）を一切侵害しない。

---

### 3.3 REQ-03 設計

D-3103: `docs/feature.md` の記述差 8 件の実コード同期（[REQ-03]）

`docs/feature.md` の以下 8 箇所を実コードに即して更新する（文書の章構成や他項目の正確な数値は維持する）。

| ID | 対象章 | 現行記述の要点 | 変更後方針（実コード同期内容） | 照合根拠コード |
| --- | --- | --- | --- | --- |
| `FIX-DOC-01` | §5 | `ペルソナ固有 → 共有 → プロジェクト → --skills-dir → AGENT_OS_SKILLS_DIR` | **`--skills-dir` → `AGENT_OS_SKILLS_DIR` → ペルソナ固有 → 共有（`shared/skills`）→ プロジェクト（`.agents/skills` / `.agent_os/skills`、Mode A または Bot Home 外リポジトリ時のみ）** の 5 階層 First-Win 探索へ修正。 | `packages/agent_drivers/lib/src/skills/skill_directory_loader.dart:"resolveSearchRootsForExecutionRoots"` |
| `FIX-DOC-02` | §1 | 共通ハードガードおよび `AntiGitHabitGuardHook` により生 `git`/`jj`、シェル、ネットワークコマンド、メタ文字を無条件拒否 | **`AntiGitHabitGuardHook` による生 `git`/`jj` および Ring 3 でのハードガード該当コマンドは無条件拒否、Ring 2（`LeadAgent`）ではシェル・ネットワークコマンド・メタ文字等は許可リスト登録不可（`askUser` でユーザー承認必須）** と正確に書き分ける。 | `packages/agent_drivers/lib/src/exec/sys_exec_classifier.dart:"hardGuardDecision"`, `packages/agent_drivers/lib/src/hooks/anti_git_habit_guard_hook.dart:"ANTI_GIT_HABIT_GUARD"` |
| `FIX-DOC-03` | §4 | 起動時に有効プロバイダのチャット対応モデル一覧を並列取得 | デーモン起動時は通信を行わず、**初回 `session/new` 時に有効プロバイダのチャット対応モデル一覧を並列取得** する旨へ修正。 | `packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart:"session/new"` |
| `FIX-DOC-04` | §6・§7 | §6「Kernel Validator による権限昇格禁止…」<br>§7「カーネル強制の職務分掌ガード」 | §6 は **Ring 1 `agent_growth` の `SkillMutationValidator`**（および Ring 0 の `CapRight.skillGrow` 権限検査）、§7 は **Ring 1 `agent_kanban` 強制の職務分掌ガード**（および Ring 0 の `svc:*` 権限検査）へ層記述を揃える。 | `packages/agent_growth/lib/src/drivers/skill_mutation_validator.dart:"class SkillMutationValidator"`, `packages/agent_kanban/lib/src/domain/board_state_machine.dart:"SEGREGATION_OF_DUTIES_VIOLATION"` |
| `FIX-DOC-05` | §6 | セッション／ペルソナ／サービス別のトークン消費・KV キャッシュ・ページング・`INVALID_ARGS` 率…をリアルタイム集計 | **全体／セッション／ペルソナ別のトークン消費・KV キャッシュ・ページング**、および **サービス別（`byService`）の syscall 件数・`INVALID_ARGS` 率・拒否数・実行時間** へ集計単位を明示して書き分ける。 | `packages/agent_observer/lib/src/observer_aggregator.dart:"_recordSyscallAudited"` |
| `FIX-DOC-06` | §4 | モデル切替時は対象モデルが対応する最近傍段階へ送信時に自動シフト | 主要 5 プロバイダ（`openai` / `openrouter` / `gemini` / `local-ollama` / `ollama-cloud`）では最近傍段階へ自動シフトし、**`nous-portal` / `openai-compat` では抽象値をそのまま `reasoning_effort` としてパススルー送信する** 旨を補足。 | `packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart:"resolveOpenAiCompat"` |
| `FIX-DOC-07` | §3 | `ProcessSupervisor 自動回復` | 実体クラス名 **`SupervisedTaskRunner`**（例: `Supervisor（SupervisedTaskRunner）による自動回復`）へ改め、**再起動ポリシーの既定が `never` であり `on_failure` 指定時に自動再試行が有効になる** 旨を補足。 | `packages/agent_runtime/lib/src/worker/supervised_task_runner.dart:"class SupervisedTaskRunner"`, `packages/agent_kernel/lib/src/supervision.dart:"RestartPolicy.never"` |
| `FIX-DOC-08` | §1・§4・§9 | 「`llm_io.jsonl` 絶対保証」「全監査ログ・ACP 通知・タイムラインに base64 は 0 バイト」「索引 71 tok」「SSRF 完全遮断」 | 実装実態に合わせて穏当化：<br>- §1: `finally` 経路による `llm_io.jsonl` 監査記録<br>- §4: 主要な監査ログ・ACP 通知・タイムラインには base64 ではなくメタデータ／`[ImageRef]` 参照を記録<br>- §9 (MCP): 固定計測値「索引 71 tok」を外し、1 行索引による遅延展開と記述<br>- §9 (Web 調査): 「SSRF 完全遮断」を「公開 IP 検査による SSRF 防御」へ改める | `docs/plan_20261227_implement_review_and_fix/01_feature_implementation_report.md:"条件付き"` |

---

### 3.4 機械検索に基づく影響ファイル・テスト全数棚卸し

基準版 `e6a3cfb7711e` に対し `rg` で全パッケージ（`lib/`・`test/`）を機械検索した結果：

| 対象シンボル | `lib/` ヒット箇所 | `test/` ヒット箇所 | 今回の変更・追従要否 |
| --- | --- | --- | --- |
| `VfsAclPolicyBuilder` | `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart` (定義・呼び出し)<br>`packages/agent_growth/lib/src/runner/retrospective_runner.dart` (retrospective 呼び出し) | 直接参照 0 件（間接テスト: `context_generation_cache_test.dart`, `group_chat_and_rebind_test.dart`, `structured_stop_and_worker_isolation_test.dart`, `retrospective_runner_and_maturity_test.dart`） | `session_context_compiler.dart` 修正、`context_generation_cache_test.dart`・`group_chat_and_rebind_test.dart` に回帰テスト追加。`retrospective_runner.dart` は変更不要。 |
| `inspectBootstrap` | `packages/agent_runtime/lib/src/context_inspection_service.dart` (定義 1 件のみ) | `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart` (1 件) | `context_inspection_service.dart` 修正（後方互換のため既存テスト修正不要）、`model_resolver_six_stage_and_inspect_test.dart` に `inspectBootstrap` × `skillsDirs`/`skillsDirEnv` 回帰テスト追加。 |
| `_skillsDirs` / `_skillsDirEnv` | `packages/agent_runtime/lib/src/kernel_bootstrap.dart` (既存 private フィールド・`reloadContext` 利用) | 直接参照 0 件（`KernelBootstrapConfig.skillsDirs` は既存テストあり） | `kernel_bootstrap.dart` に public getter 2 件追加のみ。既存呼び出しへの破壊的影響なし。 |
| `docs/feature.md` | — | — | `docs/feature.md` のみ編集。 |

---

## 4. WP 分割と完了条件

`WP-A` と `WP-B` は編集対象ファイルが完全に分離しているため、並列実施可能。

| WP | 目的・対応REQ / 設計ID | 対象ファイル（排他所有） | 成果・完了条件 | 依存・確認 |
| --- | --- | --- | --- | --- |
| **WP-A** | Mode C VFS ACL 保護およびライブ診断 `cliSkillsDirs`/`skillsDirEnv` 伝達の実装＋回帰テスト<br>対応: `REQ-01`, `REQ-02` / `D-3101`, `D-3102` | `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`<br>`packages/agent_runtime/lib/src/kernel_bootstrap.dart`<br>`packages/agent_runtime/lib/src/context_inspection_service.dart`<br>`packages/agent_runtime/test/context_generation_cache_test.dart`<br>`packages/agent_runtime/test/group_chat_and_rebind_test.dart`<br>`packages/agent_runtime/test/model_resolver_six_stage_and_inspect_test.dart` | 1. `[D-3101]`・`[D-3102]` の実装が完了している。<br>2. 回帰テストが全件 pass し、`mise run analyze` がエラー・警告 0 件である。 | 独立開始可。完了後に `fm-dev-acceptance` による独立受け入れへ進む。 |
| **WP-B** | `docs/feature.md` の記述差 8 件の実コード同期<br>対応: `REQ-03` / `D-3103` | `docs/feature.md` | `FIX-DOC-01`〜`FIX-DOC-08` 全 8 件が `[D-3103]` の方針どおり更新され、対応実コードと矛盾がない。 | 独立開始可。完了後に `fm-dev-acceptance` による独立受け入れへ進む。 |

---

## 5. 確認手順

すべての Dart コマンドはリポジトリルートで `mise` 経由（`AGENTS.md` §1）で実行する。

1. **REQ-01 / REQ-02 回帰テスト（`E1`）**:
   ```powershell
   mise exec -- dart test packages/agent_runtime/test/context_generation_cache_test.dart packages/agent_runtime/test/group_chat_and_rebind_test.dart packages/agent_runtime/test/model_resolver_six_stage_and_inspect_test.dart packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart packages/agent_runtime/test/structured_stop_and_worker_isolation_test.dart packages/agent_growth/test/retrospective_runner_and_maturity_test.dart
   ```
   - 期待結果: 全テスト pass、skip なし。
   - 追加テストで確認すべき必須ケース:
     - `[D-3101]`: Mode C × Bot Home（Task Phase / Consult / GroupChat）で `/workspace/MEMORY.md`・`/workspace/journal` が `deniedSubpaths` に含まれ、実 `SyscallGate` の `sys_read_lines` / `sys_write_file` が `EACCES: PROTECTED_PERSONA_PATH` になること。Mode C の `/workspace/skills` および自己 `profiles/<self>/MEMORY.md` 読取が許可されること。Mode B（`default`）で `/workspace/MEMORY.md` 読取が許可されること。Mode C 外部リポジトリで `/workspace/MEMORY.md` が `deniedSubpaths` に入らないこと。
     - `[D-3102]`: `skillsDirs` および `skillsDirEnv` 指定の `KernelBootstrap` に対し `ContextInspectionService.inspectBootstrap(bootstrap)` の `skillSearchRoots` がオフライン `inspect()` と完全一致し、CLI 指定ルートが先頭に含まれること。
2. **静的解析（`E1`）**:
   ```powershell
   mise run analyze
   ```
   - 期待結果: エラー・警告 0 件（`strict-casts` / `strict-inference` / `strict-raw-types` 準拠）。
3. **REQ-03 静的照合（`E3`）**:
   - `docs/feature.md` の変更差分と `[D-3103]` の照合根拠コード 8 箇所を突き合わせ、記述差・過剰断定表現が残っていないことを確認する。

---

## 6. 所見・変更履歴（`notes`）

- **2026-12-27 (`r1` 初版設計)**:
  - `FIX-CODE-01` について、`docs/plan_20261129_profiles_and_skills/42_spec_context_and_skills.md`（`[D-804]`）および `VfsAclPolicyBuilder` を実読し、Task Phase・Consult・GroupChat では代表ペルソナの `MEMORY.md`・`journal` のみを `deniedSubpaths` に追加し、`/workspace/skills` 等は他サブペルソナと対称に `readOnlySubpaths` に留める設計とした。
  - `FIX-CODE-02` について、`KernelBootstrap` が既に `_skillsDirs` / `_skillsDirEnv` を不変フィールドで保持していること、および `agent_acp` の `_fm_agent_os/context_inspect` RPC はオフライン `inspect()` 経由で既に `host.config.skillsDirs` / `host.config.skillsDirEnv` を渡していることを確認し、`KernelBootstrap` への getter 追加と `ContextInspectionService.inspectBootstrap()` の最小修正で完結する設計とした。
  - `FIX-DOC-01`〜`FIX-DOC-08` について、`docs/feature.md` と各実装ファイルを直接照合し、具体的な書き換え方針を確定した。
- **2026-12-27 (`r1` 独立計画レビュー結果)**:
  - Lv.3 reviewer（`d7b719fb-c90c-4a3a-88b4-91e5ab49a75e`）により `Critical: 0 / Must-fix: 0 / Suggest: 1` で `ready` 承認。
  - `RV-001`（`Suggest` / 通常モード見送り記録）: §3.3 `FIX-DOC-07` の照合根拠アンカーは `"RestartPolicy.never"` ではなく実コード上 `"RestartStrategy.never"`（`packages/agent_kernel/lib/src/supervision.dart`）。`docs/feature.md` 本文には wire 値 `never` / `on_failure` を記載するため実装影響なし。
