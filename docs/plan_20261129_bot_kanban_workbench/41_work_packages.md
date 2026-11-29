# 41_work_packages.md — 作業パッケージ（WP）分解・依存順序・並列編集境界・統合＆完了確認計画

- **プラン**: `docs/plan_20261129_bot_kanban_workbench/`
- **プロセス区分**: `Full`（`worklog: disabled`）
- **基準ソース版**: Git / Jujutsu colocated `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 受入完了済み作業ツリー（[`docs/plan_20261129_profiles_and_skills/env_manifest.md`](../plan_20261129_profiles_and_skills/env_manifest.md) 参照）
- **関連正本文書**:
  - 確定要求・受け入れ条件・検証範囲（正本）: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-08` 全 8 件 `今回実装`、§5.1 検証範囲、§6.4 `TA-P4-01`〜`TA-P4-06`）
  - 全体設計仕様・横断優先順位・ロック階層・状態失効契約（正本）: [40_specification.md](./40_specification.md)（`D-901`〜`D-920`、§4 横断契約、§5 共通エラーコード体系）
  - 分割詳細設計書（正本）:
    1. [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md)（`D-902`〜`D-908`）
    2. [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md)（`D-909`〜`D-914`）
    3. [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md)（`D-915`〜`D-920`）
  - 技術実測リファレンス: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md), [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md)
  - 進捗正本: [90_status.md](./90_status.md)

---

## 1. 全体構成・手戻りゼロ依存順序・並列編集境界・必須ビルド＆テストガード

### 1.1 分解方針と単一正本参照原則

1. **調査 WP なし（未決事項 `0` 件）**:
   - 利用者判断待ち（区分 B = `0` 件）および技術・環境確認（区分 A：`A-01`〜`A-04`、テスト容易性要件 `TA-P4-01`〜`TA-P4-06`）はすべて `PT-02`・`PT-03`・`PT-04` にて実測・仕様化済みであるため、調査 WP は設けず **7 作業パッケージ（実装 `WP-1`〜`WP-6` ＋ 最終独立総合検証 `WP-7`）** で構成する。
2. **4 パッケージ単方向 DAG に沿った手戻りゼロ順序と適切な粒度分割**:
   - エンジン層は下位パッケージから順に **`WP-1`（Ring 0 `agent_kernel`） → `WP-2`（`agent_drivers`） → `WP-3`（`agent_runtime` 前半：永続ボード・VFS 保護・職務分掌記録・`CardBudget` ランナー） → `WP-4`（`agent_runtime` 後半：ペルソナ連携 3 Syscall・相談ミニバケット・`BoardEventBus`・スキル成熟度結線）** と積み上げることで、仮スタブや暫定ロックの作り直しをゼロにする。
   - 一方、エンジン import が機械的に `0` 件である Pure-Wire 層 **`WP-5`（`packages/agent_acp/lib/src/kanban/*`：HTTP/WS サーバー・マルチセッションブリッジ・3 ペイン Web UI）** は確定済み JSON-RPC ワイヤ仕様（`[D-912]`〜`[D-918]`）のみを入力として独立実装でき、**統合担当 `WP-6`（`packages/agent_acp` デーモン RPC 拡張・実デーモン結合・`E3-4` スキャン拡張・単体 AOT 3 `.exe` 先行再ビルド）** でエンジン層と合流させる。
3. **判断規則の単一正本参照原則（重複定義の禁止）**:
   - 子デーモン解決順、`--cwd`/`--bot-home` 解決順、チャット宛先優先順、6 段階モデル優先順、二階層予算天井規則、ロック獲得階層（非ネスト規約）、状態遷移・職務分掌・差し戻しエスカレーション判定、および失敗・失効・再起動時の副作用許容境界は、[40_specification.md](./40_specification.md) §4〜§5 と各 `42_spec_*.md` の該当設計 ID（`[D-901]`〜`[D-920]`）を唯一の正本として参照する。実装時に独自の判断規則へ書き換えてはならない。

### 1.2 WP 一覧と実行依存グラフ（DAG）

```mermaid
flowchart TD
    Base["基準ソース版 commit 90e64b45... + Phase 1〜3 完了ツリー"] --> WP1["WP-1 (develop)<br/>packages/agent_kernel 純粋契約・基盤:<br/>BoardCard / BoardCardState / CardBudget / PendingInputPrompt /<br/>BoardStateMachine / VfsNamespace.readOnlyExceptionSubpaths /<br/>QuotaConsumption & QuotaLedger uncachedPromptTokens 保存則<br/>(D-901, D-902, D-904, D-906, D-907)"]

    WP1 --> WP2["WP-2 (develop)<br/>packages/agent_drivers 永続ストア・JJ・LLM・成長操作層:<br/>BoardCardMarkdownCodec & BoardCardStore (card.md / .json) /<br/>JjDriver.allocateCardWorkspace / LlmRouter uncachedPromptTokens /<br/>GrowthRevertDriver (jj revert --onto 2段階) / SharedSkillPromoter<br/>(D-901, D-903, D-905, D-907, D-913)"]

    WP2 --> WP3["WP-3 (develop)<br/>packages/agent_runtime [Part A] ボード管理・SoD・CardBudget基盤:<br/>BoardCoordinator & StackedTaskManager(保持・再起動突合) /<br/>VfsAclPolicyBuilder (/workspace/board ACL + artifacts例外) /<br/>CardImplementationTrackerHook / BoardExecutionRunner & EDQUOT保持<br/>(D-901, D-904, D-905, D-906, D-907, D-908)"]

    WP3 --> WP4["WP-4 (develop)<br/>packages/agent_runtime [Part B] 連携Syscall・EventBus・成熟度結線:<br/>sys_ask_persona (ミニバケット・再帰禁止) / sys_dispatch_card /<br/>sys_board_transition / BoardEventBus + waitForIdle(TA-P4-05) /<br/>@persona ルーティング / card:* 抑止 & done昇格・rework内省結線<br/>(D-901, D-906, D-908, D-909, D-910, D-911, D-913, D-914)"]

    Base --> WP5["WP-5 (develop: WP-1〜WP-4 と並列可)<br/>packages/agent_acp/lib/src/kanban Pure-Wire 統合サーバー & 3ペインUI:<br/>KanbanCliRunner (--bot-home / VM vs AOT解決順 TA-P4-01) /<br/>KanbanAcpBridge (マルチセッション非ブロック & stack_* フォールバック) /<br/>KanbanServer (既存9+新設11 API・CSRF・daemonPid) /<br/>3ペイン Web UI (XSS無害化・https?:// ゼロ E3-4)<br/>(D-901, D-915, D-916, D-917, D-918, D-919)"]

    WP4 --> WP6["WP-6 (develop: WP-4 & WP-5 統合担当)<br/>packages/agent_acp デーモンRPC拡張・結合テスト・AOT再ビルド:<br/>AcpServer (persona_* / board_* / growth_revert / skill_promote_shared) /<br/>AcpEventMapper (session/update._meta['fm_agent_os/actor']) /<br/>stage3_architecture_and_purity_test UI全スキャン拡張(TA-P4-06) /<br/>Pure-Wire × 実デーモン結合テスト + 全 3 .exe 先行再ビルド(TA-P4-01)<br/>(D-901, D-905, D-906, D-909, D-910, D-912〜D-914, D-919, D-920)"]
    WP5 --> WP6

    WP6 --> WP7["WP-7 (tester: 最終独立総合検証担当)<br/>Step 1 (先行必須 TA-P4-01): 全 3 .exe 再ビルド & SHA-256 記録 /<br/>Step 2: dart analyze 0件 + E3-1〜E3-5 & SDK除外単体起動 + 全4pkg直列回帰 /<br/>Step 3 (TA-P4-02): dart run & .exe 両対応 E2 全シナリオ観測<br/>(daemonPid1 != daemonPid2 再起動復元含む) + E3構造照合<br/>→ 55_verification_evidence.md 保存<br/>(REQ-01〜REQ-08 / D-901〜D-920)"]

    WP7 --> Acc["独立 fm-dev-acceptance 判定へ引き渡し"]
```

### 1.3 パッケージ・ファイル編集境界マトリクスと並列実行境界の厳密検証

計画は直列実行（並列数 1：`WP-1 → WP-2 → WP-3 → WP-4 → WP-5 → WP-6 → WP-7`）でも、共有作業ツリーでの 2 並列実行でも同一品質で完遂できる構成とする。

#### 並列実行可能な WP ペアとファイル集合の非交差証明（`∩ = ∅`）
- **並列可能範囲**: Pure-Wire 層 **`WP-5`** は、エンジン直列チェーン **`WP-1`, `WP-2`, `WP-3`, `WP-4` のいずれか 1 つ** と共有作業ツリー上で同時並列実行が可能である（`WP-1`〜`WP-4` 同士は依存順のため直列実行とする）。
- **編集対象ファイル集合の積集合検証**:
  - $\text{Files}(\text{WP-1}) \subseteq \text{packages/agent\_kernel/**}$（`pcb.dart` 含む）
  - $\text{Files}(\text{WP-2}) \subseteq \text{packages/agent\_drivers/**}$（`skill_telemetry_updater.dart` 含む）
  - $\text{Files}(\text{WP-3}) \cup \text{Files}(\text{WP-4}) \subseteq \text{packages/agent\_runtime/**}$（`process_syscalls.dart` 含む）
  - $\text{Files}(\text{WP-5}) = \{\text{packages/agent\_acp/lib/src/kanban/*}, \text{packages/agent\_acp/test/kanban\_workbench\_server\_test.dart}, \text{packages/agent\_acp/test/kanban\_workbench\_ui\_test.dart}\}$
  - 共通の純粋性テストファイル `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の更新（`[D-919]` `TA-P4-06`）は直列の統合担当 **`WP-6`** に専有させるため、`WP-5` は `packages/agent_acp/lib/src/kanban/` 外のファイルを 1 つも編集しない。
  - よって、**$(\text{Files}(\text{WP-1}) \cup \text{Files}(\text{WP-2}) \cup \text{Files}(\text{WP-3}) \cup \text{Files}(\text{WP-4})) \cap \text{Files}(\text{WP-5}) = \emptyset$** がパッケージ・ディレクトリレベルで厳密に成立する。
- **共有作業ツリーで並列実行する際の運用・統合ルール**:
  1. Lv.2 `implement` leader は並列起動前に `90_status.md` へ「共有作業ツリー並列」、基準版参照（commit / `jj log -r @`）、各 worker の編集許可範囲、および統合担当 `WP-6` を記録する。
  2. 各 worker は自身の編集許可ファイルのみを作成・更新し、並列実行中の自己確認では担当パッケージ対象の解析（例：`mise exec -- dart analyze packages/agent_runtime` / `mise exec -- dart analyze packages/agent_acp`）と担当テストを実行する。両 worker の回収完了時点および **統合担当 `WP-6`（`fm-dev-develop`）** の開始・完了時に、基準版からの実変更ファイル集合を `jj status` / `git status --short` で照合し、ワークスペース全体の `mise exec -- dart analyze` と結合テスト（`kanban_bot_workbench_e2e_test.dart` 等）を実行する。

| パッケージ | `WP-1`（先行直列） | `WP-2`（`WP-1` 後・直列） | `WP-3`（`WP-2` 後・直列） | `WP-4`（`WP-3` 後・直列） | `WP-5`（`WP-1`〜`WP-4` と並列可） | `WP-6`（`WP-4` & `WP-5` 統合・直列） | `WP-7`（`tester` 独立検証） |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`packages/agent_kernel`** | **専有（新規 1 + 既存 5 + テスト 3）**:<br>- `lib/agent_kernel.dart`<br>- `lib/src/board_card.dart`（新規）<br>- `lib/src/{pcb,quota,stacked_task,vfs_namespace}.dart`<br>- `test/{board_card_and_state_machine_test,vfs_board_acl_exception_test,quota_uncached_tokens_test}.dart`（新規） | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | 製品・テストコード編集禁止 |
| **`packages/agent_drivers`** | **編集禁止** | **専有（新規 4 + 既存 8 + テスト 2）**:<br>- `lib/{agent_drivers,fs_jj_drivers,skill_drivers}.dart`<br>- `lib/src/board/{board_card_markdown_codec,board_card_store}.dart`（新規）<br>- `lib/src/skills/{growth_revert_driver,shared_skill_promoter}.dart`（新規）<br>- `lib/src/skills/skill_telemetry_updater.dart`<br>- `lib/src/jj/{jj_driver,jj_workspace_ops}.dart`<br>- `lib/src/llm/llm_router.dart`<br>- `lib/src/exec/sys_exec_classifier.dart`<br>- `test/{board_card_store_test,growth_revert_and_promote_driver_test}.dart`（新規） | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | 製品・テストコード編集禁止 |
| **`packages/agent_runtime`** | **編集禁止** | **編集禁止** | **専有 Part A（新規 1 + 既存 4 + テスト 2）**:<br>- `lib/agent_runtime.dart`<br>- `lib/src/board_coordinator.dart`（新規）<br>- `lib/src/{kernel_bootstrap,stacked_task_manager,isolate_worker_host}.dart`<br>- `test/{board_persistence_and_restore_test,segregation_of_duties_test}.dart`（新規） | **専有 Part B（新規 1 + 既存 8 + テスト 2）**:<br>- `lib/agent_runtime.dart`<br>- `lib/src/persona_board_syscalls.dart`（新規）<br>- `lib/src/{board_coordinator,kernel_bootstrap,process_syscalls,actor_session_manager,background_job_scheduler,context_inspection_service}.dart`<br>- `lib/src/prompts/agent_prompts.dart`<br>- `test/{two_tier_quota_and_uncached_tokens_test,persona_syscalls_and_event_bus_test}.dart`（新規） | **編集禁止** | **編集禁止**（結合上やむを得ない微調整がある場合のみ直列専有で可） | 製品・テストコード編集禁止 |
| **`packages/agent_acp`** | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | **Pure-Wire `kanban` 専有（新規 0〜2 + 既存 4 + テスト 2）**:<br>- `lib/src/kanban/{kanban_cli_runner,kanban_acp_bridge,kanban_server,kanban_ui_assets}.dart`<br>- `lib/src/kanban/{kanban_ui_styles,kanban_ui_script}.dart`（分割時新規）<br>- `test/{kanban_workbench_server_test,kanban_workbench_ui_test}.dart`（新規）<br>※`acp_server.dart`, `stage3_*_test.dart` は編集禁止 | **デーモン＆統合専有（既存 3 + テスト 2 + 3 `.exe` 再ビルド）**:<br>- `lib/src/{acp_server,acp_event_mapper}.dart`<br>- `test/stage3_architecture_and_purity_test.dart`<br>- `test/{acp_workbench_rpc_test,kanban_bot_workbench_e2e_test}.dart`（新規）<br>（必要時のみ `lib/src/kanban/*` 結合微調整可） | 製品・テストコード編集禁止（`build/*.exe` 先行再ビルドと `docs/plan_20261129_bot_kanban_workbench/55_verification_evidence.md` 作成のみ；一時作業物は `.planworks/` 下のみ使用し完了前に削除） |

### 1.4 必須のビルド・純粋性・テスト容易性ガード（`TA-P4-01` 〜 `TA-P4-06`）

1. **全 3 本の単体 AOT `.exe` 先行再ビルドと SHA-256 記録の義務化（`TA-P4-01`）**:
   - `stage3_architecture_and_purity_test.dart` の後半テストグループおよび単体 AOT `E2` 検証は `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` を直接起動する。古い未更新 `.exe` の誤実行を 100% 排除するため、**`WP-6`（`packages/agent_acp` 統合 WP）の完了確認前** および **`WP-7`（`fm-dev-tester` 最終独立総合検証 WP）の Step 1（いかなるテスト・`E2` 観測よりも先行必須）** として、必ず以下のコマンドで 3 本すべてを再コンパイルし SHA-256 を記録する：
     ```powershell
     mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
     mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe
     mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe
     Get-FileHash build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -Algorithm SHA256
     ```
2. **各実装 WP（`WP-1` 〜 `WP-6`）ごとの内側確認ゲート（早期純粋性検査）**:
   - すべての実装 WP の完了時には毎回必ず以下を実行し、純粋性違反や静的解析警告をその場でゼロにしてから返却する：
     1. 静的解析：`mise exec -- dart analyze`（エラー・警告 `0` 件；共有ツリー並列中のみ担当パッケージ指定、回収・直列時に全体実行）
     2. 純粋性グループ検査（`E3-1`〜`E3-5`）：
        ```powershell
        mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"
        ```
     3. 対象パッケージの新規テストおよび既存テスト非回帰確認。
3. **環境・実装上の横断テスト容易性ルール（`TA-P4-02` 〜 `TA-P4-06`）**:
   - **`TA-P4-02`（単一コマンド自己完結 `E2` ＆ `daemonPid1 != daemonPid2`）**: ローカル HTTP/WS サーバーの `E2` 検証は別コマンド間のバックグラウンド常駐に頼らず、単一ハーネス実行内で起動（`--port 0 --no-open-browser`）→ `KANBAN_READY` → CSRF 取得 → REST/WS 操作 → `POST /api/shutdown`（`exitCode == 0`）→ 新規プロセス再起動（`daemonPid1 != daemonPid2` 確認）→ Resume 完走 → 終了まで完結させる。また `mise exec -- dart` 系コマンドはホスト権限セッションで実行し、隔離環境変数を組むサブプロセスには書き込み可能な `APPDATA` / `TEMP` / `TMP` を渡す。
   - **`TA-P4-03`（`jj 0.47.1` revset 表記）**: `[growth:*]` / `[genesis:*]` の検索には `glob:` を一切使わず、必ず `description(substring:"[growth:")` / `description(substring:"[genesis:")` を使用する。
   - **`TA-P4-04`（決定論的トークン注入）**: `REQ-03` の二階層予算・`uncachedPromptTokens` 検証は固定整数トークン応答による厳密算術等式でアサートする。
   - **`TA-P4-05`（非同期完了待機アンカー）**: `REQ-04` の `BoardEventBus` テストは固定 `Future.delayed` に頼らず、`Completer` ゲートと `BoardCoordinator.waitForIdle()` / `BackgroundJobScheduler.waitForIdle()` を使用する。
   - **`TA-P4-06`（全 UI アセット `https?://` ゼロ ＆ NTFS ジャンクション検証）**: 分割 UI ファイルを含む全 UI アセットおよび `GET /` 実配信 HTML に `https?://`（インライン SVG の `xmlns` を含む！）を 1 文字も含めず、`card.md` 保護テストには Windows 管理者権限不要の `cmd /c mklink /J` ジャンクション迂回拒否ケースを含める。

### 1.5 現時点で開始できる作業と開始条件一覧（leader 配賦判断用）

| WP ID | 担当専門役 | `implement` 開始時点の着手可否 | 開始条件（先行完了が必須の WP） |
| :---: | :---: | :--- | :--- |
| **`WP-1`** | `fm-dev-develop` | **即時開始可能** | なし（基準ソース版から直ちに着手可） |
| **`WP-2`** | `fm-dev-develop` | 開始不可（`WP-1` 待ち） | `WP-1` 完了・結果照合済み |
| **`WP-3`** | `fm-dev-develop` | 開始不可（`WP-2` 待ち） | `WP-2` 完了・結果照合済み |
| **`WP-4`** | `fm-dev-develop` | 開始不可（`WP-3` 待ち） | `WP-3` 完了・結果照合済み |
| **`WP-5`** | `fm-dev-develop` | **即時開始可能**（または `WP-4` 後に直列実行） | なし（Pure-Wire でエンジン import ゼロ・ワイヤ仕様確定済みのため、`WP-1`〜`WP-4` と並列実行または直列実行が可能） |
| **`WP-6`** | `fm-dev-develop`（統合担当） | 開始不可（`WP-4` & `WP-5` 待ち） | `WP-4` と `WP-5` の**両方**が完了・結果照合済み |
| **`WP-7`** | `fm-dev-tester` | 開始不可（`WP-6` 待ち） | `WP-6` 完了・3 `.exe` 再ビルド＆結果照合済み |

---

## 2. REQ・設計項目 ID・WP 網羅対応マトリクス（`90_status.md` 転記正本）

> **受け入れ判定に関する規律**: 各 WP の完了条件は専門作業の成果と統合・観測成立を確認するものであり、**WP の完了報告だけで REQ の `Acceptance: pass` にはならない**。最終合否は実装・試験から独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) §2 の受入条件・確認方法と対象版照合に基づいて判定する。

### 2.1 `REQ-01` 〜 `REQ-08` × 設計 ID × WP 対応マトリクス（全 8 要求漏れなし確認）

| REQ ID | 状態 | 対象設計 ID（`90_status.md` 転記値） | `90_status.md` `WP` 列転記値 | 証跡区分 | 実装 WP と最終独立検証 WP の役割分担 |
| :---: | :---: | :--- | :--- | :---: | :--- |
| **`REQ-01`** | `今回実装` | `D-901, D-902, D-903, D-904, D-905` | `WP-1, WP-2, WP-3, WP-6, WP-7` | `E1, E2, E3` | `WP-1`: `BoardCard`/`BoardCardState`（`todo`/`running` 互換）・`VfsNamespace.readOnlyExceptionSubpaths` 単体 `E1`<br>`WP-2`: `BoardCardStore`（`card.md` & `.json` 往復・本線 VCS 非汚染・破損隔離）・`JjDriver.allocateCardWorkspace` `E1`<br>`WP-3`: `BoardCoordinator`/`StackedTaskManager` 終了時 WS 保持・Stacked カスケード・`in_progress -> paused` 再起動突合・`card.md` ジャンクション `EACCES` `E1`<br>`WP-6`: デーモン／サーバー再起動統合確認 `E1`<br>`WP-7`: 全回帰 `E1` ＋ `daemonPid1 != daemonPid2` 再起動復元実観測 `E2` ＋ Ring 0 純粋契約照合 `E3` |
| **`REQ-02`** | `今回実装` | `D-901, D-902, D-904, D-906` | `WP-1, WP-3, WP-4, WP-6, WP-7` | `E1, E2, E3` | `WP-1`: `BoardStateMachine`（自己承認 `SEGREGATION_OF_DUTIES_VIOLATION`・`maxReworks`/`maxReplans` 境界・短絡/競合拒否）単体 `E1`<br>`WP-3`: `CardImplementationTrackerHook` 全経路 `implementedByPersonaIds` 自動記録・VFS `card.md` 改ざん拒否・`transitionCard` 統合 `E1`<br>`WP-4`: `sys_board_transition`（`actorType: bot` 強制）連携 `E1`<br>`WP-6`: ACP `board_transition` ＆ Pure-Wire 統合 `E1`<br>`WP-7`: 全回帰 `E1` ＋ 統合サーバーでの自己承認拒否＆承認/エスカレーション実観測 `E2` ＋ カーネル遷移ゲート構造照合 `E3` |
| **`REQ-03`** | `今回実装` | `D-901, D-902, D-907, D-908` | `WP-1, WP-2, WP-3, WP-4, WP-7` | `E1` | `WP-1`: `CardBudget`・`ProcessControlBlock.updateQuota`・`ResourceQuota`/`QuotaConsumption`/`QuotaLedger`（`QuotaDonation`）の `uncachedPromptTokens` 保存則＆JSONL 往復 `E1`<br>`WP-2`: `LlmRouter` の `uncachedPromptTokens` 計上（`0` クランプ）<br>`WP-3`: `BoardExecutionRunner` `CardBudget` 天井注入＆増分精算・最終テキスト応答を含むポスト Run 予算超過検査・`IsolateWorkerHost` 検査・`EDQUOT` 時 WS 保持 `needs_input` 遷移<br>`WP-4`: `sys_dispatch_card` 代表 Bot `0` 減算・`sys_ask_persona` ミニバケット分離・決定論的固定トークン等式テスト（`TA-P4-04`）`E1`<br>`WP-7`: 全パッケージ直列回帰 `E1` |
| **`REQ-04`** | `今回実装` | `D-901, D-909, D-910, D-911` | `WP-2, WP-4, WP-6, WP-7` | `E1` | `WP-2`: `SkillTelemetryUpdater._commitPromotionChange` パス限定コミット（未コミット `card.md` 非混入保証）`E1`<br>`WP-4`: `sys_ask_persona`（Read-Only・再帰/自己相談禁止）・`sys_dispatch_card`（非同期即時復帰）・`sys_board_transition`（`process_syscalls.dart` CSpace/Ring 3 除外含む）、`BoardEventBus` 全終端分岐＋`waitForIdle()`（`TA-P4-05`）、`@persona` ルーティング、`card:*` 中間抑止と `done` `tentative -> verified` 昇格／`rework` `[Suspect Tentative Skill]` 内省結線 `E1`<br>`WP-6`: 自動起動 `card:*` セッションへの ACP 結線・チャットルーティング・`_fm_agent_os/status` `board` アンカー連携 `E1`<br>`WP-7`: 全パッケージ直列回帰 `E1` |
| **`REQ-05`** | `今回実装` | `D-901, D-912, D-913, D-914` | `WP-2, WP-4, WP-6, WP-7` | `E1` | `WP-2`: `GrowthRevertDriver`（`jj revert --onto` 2段階無傷保護・競合時 `abandon`）・`SharedSkillPromoter`（`verified` 検査・パス限定コミット・提案更新・`[growth:shared]`）単体 `E1`<br>`WP-4`: `GrowthTimelineSnapshot`（`description(substring:"[growth:")` `TA-P4-03`）・`GrowthEvent` アクター属性拡張<br>`WP-6`: `AcpServer` 全新規ワークベンチ RPC・`stack_*` 双方向永続同期・モード A/B/C 再起動またぎ `board_answer_input`・並行 `ws-card-*` ＆ `card.md` 無傷 `growth_revert`・`session/update._meta['fm_agent_os/actor']` ルート純度 `E1`<br>`WP-7`: 全パッケージ直列回帰 `E1` |
| **`REQ-06`** | `今回実装` | `D-901, D-915, D-916, D-917, D-920` | `WP-5, WP-6, WP-7` | `E1, E2` | `WP-5`: `KanbanCliRunner`（`--bot-home`/`--default-model`・終了コード `64`・VM vs AOT 解決順 `TA-P4-01`）・`KanbanAcpBridge`（マルチセッション並行チャット非ブロック・`type: 'snapshot'` & `session` ネスト維持・`editCard` 維持・`-32601` `stack_*` フォールバック）・`KanbanServer`（既存 9＋新設 11 API・CSRF `403`・`WireSecretRedactor`・`daemonPid`）単体 `E1`<br>`WP-6`: 実デーモン結合 E2E `E1` ＋ 3 `.exe` 先行再ビルド<br>`WP-7`: 全回帰 `E1` ＋ `dart run` ＆ `.exe` ローカル HTTP/WS 起動・シャットダウン・再起動実観測 `E2`（`TA-P4-02`） |
| **`REQ-07`** | `今回実装` | `D-901, D-918, D-919` | `WP-5, WP-6, WP-7` | `E1, E2, E3` | `WP-5`: 3 ペイン自己完結 UI（① Chat & Team Room / ② Kanban Board / ③ Persona & Growth）・XSS エスケープ無害化・UI ソース＆配信 HTML `https?://` ゼロ `E1`<br>`WP-6`: `stage3_architecture_and_purity_test.dart` 全 UI アセット検査拡張（`TA-P4-06`）＆実サーバー統合 `E1`<br>`WP-7`: 全回帰 `E1` ＋ Bootstrap〜相談〜自動実行〜`needs_input` Resume〜承認〜昇格〜Revert 一気通貫実観測 `E2` ＋ UI アセット構造照合 `E3` |
| **`REQ-08`** | `今回実装` | `D-901, D-905, D-915, D-916, D-919, D-920` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `E1, E2, E3` | `WP-1`〜`WP-5`: 各層でのモード A 100% 互換・7 プロバイダキャッシュ Prefix 不変・`dart analyze` 0 件・`E3-1`〜`E3-5` 維持<br>`WP-6`: 全 3 `.exe` 先行再ビルド（`TA-P4-01`）・`stage3_architecture_and_purity_test.dart`（SDK 除外単体起動＆NDJSON 純度含む）通過<br>`WP-7`: Step 1 先行 3 `.exe` 再ビルド＆SHA-256 記録 → `dart analyze` 0 件 → 全 4 パッケージ直列 `dart test`（既存 76 ファイル 470 件＋新規全件）→ `E3-1`〜`E3-5` → `dart run` ＆ `.exe` モード A/B/C 実観測 `E1, E2, E3` |

### 2.2 設計項目 ID（`D-901` 〜 `D-920`）網羅カバー表（全 20 項目漏れなし確認）

| 設計 ID | 設計項目概要 | 主実装 WP | 統合 WP | 最終独立検証 WP |
| :---: | :--- | :---: | :---: | :---: |
| **`D-901`** | 4 パッケージ責務境界と `E3-1`〜`E3-5` 純粋性維持・横断ロック階層・共通エラーコード規約 | `WP-1`〜`WP-5` | `WP-6` | `WP-7` |
| **`D-902`** | Ring 0 純粋契約 `BoardCard` / `BoardCardState`（`todo`/`running` 互換）・`CardBudget`・`PendingInputPrompt` | `WP-1` | `WP-3`, `WP-6` | `WP-7` |
| **`D-903`** | `BoardCardStore`（モード B/C `card.md` 原子的保存 ＆ モード A `.json` VCS 非汚染保存・破損隔離） | `WP-2` | `WP-3`, `WP-6` | `WP-7` |
| **`D-904`** | `VfsNamespace` / `VfsAclPolicyBuilder` による `/workspace/board` 書込保護と `artifacts/` 例外許可（ジャンクション防止） | `WP-1`, `WP-2`, `WP-3` | `WP-6` | `WP-7` |
| **`D-905`** | デーモン共有ボード管理（`BoardCoordinator` / `StackedTaskManager`）・外部 `.jj` 配線・終了時 WS 保持・再起動突合 | `WP-2`, `WP-3` | `WP-6` | `WP-7` |
| **`D-906`** | 職務分掌ガード（`implementedByPersonaIds` 自動記録・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION`・上限エスカレーション） | `WP-1`, `WP-3`, `WP-4` | `WP-6` | `WP-7` |
| **`D-907`** | `uncachedPromptTokens` 計測・親子 `QuotaLedger` 保存則維持・`SessionSnapshotStore` 往復拡張 | `WP-1`, `WP-2`, `WP-3` | `WP-4` | `WP-7` |
| **`D-908`** | 二階層実行予算（代表 Bot 非減算・`CardBudget` 増分精算と `EDQUOT` 時 `needs_input` WS 保持・相談ミニバケット分離） | `WP-1`, `WP-3`, `WP-4` | `WP-6` | `WP-7` |
| **`D-909`** | ペルソナ間連携システムコール 3 種（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）契約 | `WP-4` | `WP-6` | `WP-7` |
| **`D-910`** | 内部 `BoardEventBus` 自律パイプライン・`@<personaId>` メンションルーティング・`waitForIdle` アンカー（`TA-P4-05`） | `WP-4` | `WP-6` | `WP-7` |
| **`D-911`** | カードセッション（`card:*`）の中間テレメトリ/3分内省抑止と `done` 昇格・`rework` 失敗回避内省への確定結線 | `WP-2`, `WP-4` | `WP-6` | `WP-7` |
| **`D-912`** | ACP `_fm_agent_os/{persona_list, persona_inspect, board_list, board_create, board_transition, board_answer_input}` | `WP-6` | `WP-6` | `WP-7` |
| **`D-913`** | ACP `_fm_agent_os/{growth_timeline, growth_revert, skill_promote_shared}`（`jj revert --onto` 2段階無傷保護） | `WP-2`, `WP-4`, `WP-6` | `WP-6` | `WP-7` |
| **`D-914`** | マルチペルソナ並列ストリーム通知識別規約（`session/update._meta["fm_agent_os/actor"]` ルート純度厳守） | `WP-4`, `WP-6` | `WP-6` | `WP-7` |
| **`D-915`** | `KanbanCliRunner` 更新（`--bot-home` / `--default-model`、`cwd` 解決、`TA-P4-01` VM vs AOT デーモン解決順） | `WP-5` | `WP-6` | `WP-7` |
| **`D-916`** | `KanbanAcpBridge` マルチセッション Pure-Wire 拡張（並行チャット非ブロック・モード A / `-32601` フォールバック） | `WP-5` | `WP-6` | `WP-7` |
| **`D-917`** | `KanbanServer` HTTP REST ＆ WebSocket `/ws` 拡張（`KANBAN_READY` 維持・新設 API・`daemonPid`・全ルート CSRF） | `WP-5` | `WP-6` | `WP-7` |
| **`D-918`** | 3 ペイン自己完結 Web ワークベンチ UI（① Chat & Team / ② Kanban Board / ③ Persona & Growth、XSS 防御、`https?://` ゼロ） | `WP-5` | `WP-6` | `WP-7` |
| **`D-919`** | `E3-1`〜`E3-5` 純粋性検査拡張（全 UI ファイル＆配信 HTML `https?://` ゼロ `TA-P4-06`）およびキャッシュ・モード A 非回帰 | `WP-1`〜`WP-5` | `WP-6` | `WP-7` |
| **`D-920`** | 単体 AOT 3 `.exe` 先行再ビルド手順（`TA-P4-01`）と SDK 除外単体起動 ＆ `dart run` 両対応 E2 プロトコル（`TA-P4-02`） | `WP-6` | `WP-6` | `WP-7` |

---

## 3. 作業パッケージ詳細（`WP-1` 〜 `WP-7`）

### WP-1: Ring 0 `packages/agent_kernel` 純粋契約・`BoardStateMachine`・VFS 例外 ACL・`uncachedPromptTokens` 保存則

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-1` / 担当役: `fm-dev-develop`
  - 目的: 最上流の Ring 0 純粋パッケージ `packages/agent_kernel` に、拡張カンバンカードモデル・職務分掌／差し戻し上限純粋状態機械・`/workspace/board/cards/*/artifacts` 書込例外 ACL・`ProcessControlBlock` のクオータ天井更新手段・および `uncachedPromptTokens` の親子 `QuotaLedger`（`QuotaDonation`）保存則とスナップショット往復 API を整備する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-08`
  - 対応設計 ID: `D-901`, `D-902`, `D-904`, `D-906`, `D-907`, `D-908`
- **必要な入力・参照版**:
  - 基準ソース版: Git `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 完了済み作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1 (`[D-901]`), §4.1, §4.3, §5
    - [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §1 (`[D-902]`), §3.1 (`[D-904]`), §5.2 (`[D-906]`), §6.1 (`[D-907]`), §7.1 (`[D-908]`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_kernel/` 配下のみに完全限定）:
    - 新規: `packages/agent_kernel/lib/src/board_card.dart`
    - 変更: `packages/agent_kernel/lib/agent_kernel.dart`, `packages/agent_kernel/lib/src/pcb.dart`, `packages/agent_kernel/lib/src/quota.dart`, `packages/agent_kernel/lib/src/stacked_task.dart`, `packages/agent_kernel/lib/src/vfs_namespace.dart`
    - 新規テスト: `packages/agent_kernel/test/board_card_and_state_machine_test.dart`, `packages/agent_kernel/test/vfs_board_acl_exception_test.dart`, `packages/agent_kernel/test/quota_uncached_tokens_test.dart`
  - 編集禁止境界: `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/` 配下すべて、および `packages/agent_kernel/pubspec.yaml` の外部依存追加。
  - 維持する振る舞い:
    - `E3-1` 厳守（`yaml`/`http`/`win32`/`html`/上位パッケージ依存ゼロ、コード・コメント・文字列内の裸の単語 `stdout` および `HttpClient`/`HttpServer` ゼロ）。
    - 既存クラス・メソッドへの追加引数はすべて後方互換の任意名前付き引数とし、上位 3 パッケージが無修正でコンパイル・テスト通過すること。
- **作る成果**:
  1. `board_card.dart` & `stacked_task.dart` (`[D-902]`, `[D-906]`):
     - `BoardCardState`（正規 10 状態＋`'todo'`/`'running'` 双方向互換エイリアス、`toStackedTaskState()`）、`CardBudget`（`validate()` での `<= 0` 上限 `EINVAL: INVALID_CARD_BUDGET` 拒否、残り予算ゲッター、`addUsage`）、`PendingInputPrompt`、`BoardDiscussionEntry`、`BoardActorType`、および `BoardCard`（`validTaskIdPattern` 検証 `EINVAL: INVALID_CARD_ID`、`recordImplementer`、互換キー付き `toJson`/`fromJson`）。
     - 純粋状態遷移判定器 `BoardStateMachine.evaluateTransition`（`[D-906]` §5.2 の状態短絡拒否 `ECONFLICT: INVALID_BOARD_TRANSITION`、`hasConflicts` 拒否 `ECONFLICT: CARD_HAS_CONFLICTS`、自己承認ブロック `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`、空コメント差し戻し拒否 `EINVAL: EMPTY_REWORK_COMMENT`、`maxReworks` / `maxReplans` 到達時の `needs_input` 自動エスカレーション）。
  2. `vfs_namespace.dart` (`[D-904]`):
     - `readOnlyExceptionSubpaths`（単一セグメント `'*'` パターン対応、例: `'/workspace/board/cards/*/artifacts'`）の追加。
     - `resolveVirtualPath` Stage 4 および `_verifyRealPathBoundary`（シンボリックリンク・Windows NTFS ディレクトリジャンクション解決後の実体パス）における `readOnlySubpaths && !readOnlyExceptionSubpaths` 一貫検査、ならびに `deriveForChild` / `withSkillsMount` / `withWorkspaceHostRoot` での保持保証。
  3. `pcb.dart` & `quota.dart` (`[D-907]`, `[D-908]`):
     - `ProcessControlBlock.updateQuota(ResourceQuota)` 等の実行中セッション `quota` 天井更新手段（`BoardExecutionRunner` が Run ごとに残り `CardBudget` 天井を注入するため）。
     - `ResourceQuota.maxUncachedPromptTokens`、`QuotaConsumption.{uncachedPromptTokensUsed, donatedUncachedPromptTokensOut, availableUncachedPromptTokens}`、`checkBeforeSyscall` の `EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` 判定、`recordUsage(uncachedPromptTokens: ...)`、`toJson`/`restoreFromJson` 往復、および `QuotaDonation`（`donatedUncachedPromptTokens` フィールド追加）・`QuotaLedger.{donateToChild, settleChildExit}` における親子保存則。
  4. 新規単体テスト 3 本（`todo`/`running` 互換・不正 `cardId`・`<= 0` 予算拒否・自己承認拒否・`maxReworks = 3` / `0` 境界・`/workspace/board/cards/card_01/artifacts` 許可 vs `card.md` 直接および `cmd /c mklink /J` ジャンクション経由書込 `EACCES` `TA-P4-06`・`ProcessControlBlock.updateQuota`・`QuotaDonation` / 親子 `QuotaLedger` 非キャッシュトークン保存則とスナップショット復元）。
- **開始条件・依存**: なし（即時開始可能；`WP-5` と並列実行可）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（エラー・警告 `0` 件；`WP-5` と共有ツリー並列中のみ `packages/agent_kernel` 指定、回収時全体実行）。
  - `mise exec -- dart test packages/agent_kernel/test`（新規 3 ファイル＋既存全ファイル `0 fail / 0 skip`）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（`E3-1`〜`E3-5` 全件通過）。
- **統合先・後続への引き渡し**:
  - `WP-2`（`fm-dev-develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-2: `packages/agent_drivers` 永続 `BoardCardStore`・`JjDriver` カードワークスペース配線・`uncachedPromptTokens` 計測・`GrowthRevertDriver`・`SharedSkillPromoter`

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-2` / 担当役: `fm-dev-develop`
  - 目的: `packages/agent_drivers` 内にモード B/C `card.md` ＆ モード A `.json` の原子的永続ストア（破損非クラッシュ隔離付き）、`JjDriver` カード隔離ワークスペース作成（メイン `@` 空前進防止・SDK 除外安全フォールバック）、`LlmRouter` の `uncachedPromptTokens` 計上（`0` クランプ）、および本線 `@` 上の未コミット `card.md` を巻き込まないパス限定コミット対応の昇格テレメトリ／共有昇格ドライバと `jj revert --onto` 2 段階無傷巻き戻しドライバを実装する。
  - 対応 REQ: `REQ-01`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-08`
  - 対応設計 ID: `D-901`, `D-903`, `D-905`, `D-907`, `D-911`, `D-913`
- **必要な入力・参照版**:
  - `WP-1` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1.1 (`[D-901]`), §4.2, §4.3, §5
    - [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §2 (`[D-903]`), §4.2 (`[D-905]`), §6.2 (`[D-907]`), §8.1
    - [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §3.2 (`[D-911]`), §5.2〜§5.3 (`[D-913]`)
  - 実測リファレンス: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md) §3（メイン `@` 前進防止）, §5（`jj 0.47.1` `revert --onto` 2 段階ステージング）
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_drivers/` 配下のみに完全限定）:
    - 新規: `lib/src/board/board_card_markdown_codec.dart`, `lib/src/board/board_card_store.dart`, `lib/src/skills/growth_revert_driver.dart`, `lib/src/skills/shared_skill_promoter.dart`
    - 変更: `lib/agent_drivers.dart`, `lib/fs_jj_drivers.dart`, `lib/skill_drivers.dart`, `lib/src/skills/skill_telemetry_updater.dart`, `lib/src/jj/jj_driver.dart`, `lib/src/jj/jj_workspace_ops.dart`, `lib/src/llm/llm_router.dart`, `lib/src/exec/sys_exec_classifier.dart`
    - 新規テスト: `test/board_card_store_test.dart`, `test/growth_revert_and_promote_driver_test.dart`
  - 編集禁止境界: `packages/agent_kernel/`, `packages/agent_runtime/`, `packages/agent_acp/` 配下すべて。
  - 維持する振る舞い:
    - **`E3-2` / `E3-3` 厳守**: `jj_driver.dart` の `final AsyncMutex _mutex` 宣言は厳密に **1 箇所のみ** を維持し、新規ドライバにも直接 `stdout` 参照を一切含めない。
    - **`TA-P4-03` 厳守**: `jj` の成長・誕生コミット検索には `glob:` を一切使わず、`description(substring:"[growth:")` / `description(substring:"[genesis:")` を使用する。
- **作る成果**:
  1. `board_card_markdown_codec.dart` & `board_card_store.dart` (`[D-903]`):
     - モード B/C `<agentHomeDir>/board/cards/<cardId>/card.md`（YAML Frontmatter ＋ `<!-- fm-section:... -->` 境界マーカー＆見出しフォールバックパーサ、`artifacts/` 同時準備）とモード A `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json`（`.agent_os/.gitignore` 保証による本線 VCS 非汚染）の可逆シリアライズ、`SecretRedactor` 適用、一時ファイル `rename` 原子的保存、および破損ファイル検出時の `BoardCardState.failed` (`CORRUPTED_CARD_FILE`) 非クラッシュ隔離。
  2. `jj_driver.dart`, `jj_workspace_ops.dart`, `sys_exec_classifier.dart` (`[D-904]`, `[D-905]`):
     - `allocateCardWorkspace`（非破壊の基準 `baseChangeId` 特定によるメイン `@` 空前進防止、`.agent_os/ws` 事前作成、`dart` 不在 `PATH` 環境での `dart pub get --offline` 警告スキップ継続）および `SysExecClassifier` と `readOnlyExceptionSubpaths` の整合確認。
  3. `llm_router.dart` (`[D-907]`):
     - `buildLlmChatSyscallDefinition` の全計上箇所における `uncachedPrompt = usage.promptTokens > safeCached ? usage.promptTokens - safeCached : 0`（`cachedTokens > promptTokens` 時の `0` 下限クランプ必須）の `pcb.quotaUsage.recordUsage` 記録。
  4. `skill_telemetry_updater.dart`, `growth_revert_driver.dart` & `shared_skill_promoter.dart` (`[D-911]`, `[D-913]`):
     - **パス限定コミットによる `card.md` 非混入保証**: `SkillTelemetryUpdater._commitPromotionChange`（`tentative -> verified` 自動昇格）および `SharedSkillPromoter` において、`jj --no-pager commit -m "[growth:...]" <対象スキルファイル/ディレクトリおよび該当 proposal JSON の相対パス群>` によるパス限定コミットを実行し、本線 `@` 上に未コミットで存在する `board/cards/*/card.md` 等の無関係な変更を `[growth:*]` コミットへ一切巻き込まないこと。
     - `GrowthRevertDriver`: `JjRepositoryLockRegistry` 排他下での `[growth:` コミット検証（非成長コミットは `EPERM: NOT_A_GROWTH_COMMIT`）、`jj revert -r <target> --onto <base>` 2 段階ステージング、競合検出時の即時 `jj abandon` 無傷拒否（`ECONFLICT: GROWTH_REVERT_CONFLICT`、本線 `@` と並行 `ws-card-*` 無傷保証）、および `conflict_pending` ジョブ破棄。
     - `SharedSkillPromoter`: `maturity == verified || core` 検査（`tentative` は `EPERM: SKILL_NOT_VERIFIED_FOR_SHARED`、未存在は `ENOENT: SKILL_NOT_FOUND`）、Kernel Validator 検査、`shared/skills/<skillName>/SKILL.md` と付随 `references/`・`templates/`・`scripts/` の原子的コピー、`board/proposals/shared_skill_<personaId>_<skillName>.json` の `status: 'promoted'` 更新、およびパス限定の `[growth:shared] promote_shared: ...` コミット確定。
  5. 新規テスト 2 本（`board_card_store_test.dart`: `card.md`/`.json` 全項目往復・モード A 本線 VCS 非汚染・不正 `cardId` 拒否・破損隔離；`growth_revert_and_promote_driver_test.dart`: 並行 `ws-card-*` 未コミット編集中での実 `jj 0.47.1` 無傷 Revert・**本線 `@` に未コミットの `board/cards/card_01/card.md` がある状態で `verified` 自動昇格および `skill_promote_shared` → `growth_revert` を実行しても `card.md` が 1 バイトも巻き戻されないこと**・競合時 `abandon`・非成長拒否・`verified` 昇格と `tentative` 拒否）。
- **開始条件・依存**: `WP-1` が完了・結果照合済みであること（`WP-5` と並列実行可）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（エラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_drivers/test`（新規 2 ファイル＋既存全ファイル `0 fail / 0 skip`）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（`E3-1`〜`E3-5` 全件通過）。
- **統合先・後続への引き渡し**:
  - `WP-3`（`fm-dev-develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-3: `packages/agent_runtime` [Part A] デーモン共有ボード管理・再起動非破壊突合・VFS ボード ACL・職務分掌記録・`CardBudget` 実行基盤

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-3` / 担当役: `fm-dev-develop`
  - 目的: `packages/agent_runtime` にセッション横断共有の `BoardCoordinator` / `BoardCoordinatorRegistry`、`StackedTaskManager` との双方向永続同期・終了時ワークスペース保持・Stacked カスケード、再起動時の `in_progress -> paused` 安全降格＆`jj workspace list` 非破壊突合、`VfsAclPolicyBuilder` の `/workspace/board` 保護配線、`CardImplementationTrackerHook` による `implementedByPersonaIds` 自動記録、および `BoardExecutionRunner` による `CardBudget` 天井注入・増分精算・ポスト Run 予算超過検査・`EDQUOT` 時ワークスペース保持 `needs_input` 停止を実装する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-08`
  - 対応設計 ID: `D-901`, `D-904`, `D-905`, `D-906`, `D-907`, `D-908`
- **必要な入力・参照版**:
  - `WP-2` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1.1 (`[D-901]`), §4.1〜§4.3, §5
    - [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §3.2 (`[D-904]`), §4 (`[D-905]`), §5 (`[D-906]`), §6.2 (`[D-907]`), §7.1 (`[D-908]`), §8.1〜§8.2
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_runtime/` 配下のみに完全限定）:
    - 新規: `lib/src/board_coordinator.dart`
    - 変更: `lib/agent_runtime.dart`, `lib/src/kernel_bootstrap.dart`, `lib/src/stacked_task_manager.dart`, `lib/src/isolate_worker_host.dart`
    - 新規テスト: `test/board_persistence_and_restore_test.dart`, `test/segregation_of_duties_test.dart`
  - 編集禁止境界: `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_acp/` 配下すべて、および `child_isolate_bootstrap.dart` / `sub_agent_worker.dart` への `JjDriver` 文字列混入（`E3-2`）。
  - 維持する振る舞い:
    - `StackedTaskManager` の既存インメモリ単体テスト互換を維持しつつ、`persistWorkspacesOnDispose: true` 時に `dispose()` で未完了カードの `jj workspace` を削除しないこと。
    - [40_specification.md](./40_specification.md) §4.2 のロック階層を厳守し、`BoardCoordinator` のカード台帳ロックを保持したまま `runPrompt`（LLM 実行）を待機しないこと。
- **作る成果**:
  1. `kernel_bootstrap.dart` (`[D-904]`):
     - `VfsAclPolicy` / `VfsAclPolicyBuilder` に `/workspace/board` の `botHomeTaskReadOnlySubpaths` 追加と、Task Phase（`isTargetDerivedFromAgentHome == true`）での `readOnlyExceptionSubpaths: ['/workspace/board/cards/*/artifacts']` 配線を実装する（`reloadContext()` 再生成時も含めて保持）。
  2. `stacked_task_manager.dart` & `board_coordinator.dart` (`[D-905]`):
     - `BoardCoordinatorRegistry` による同一 Bot ホーム／モード A リポジトリ内全セッションでのボード共有、および共有 `BoardCoordinator` と `StackedTaskManager` の **`BoardCardStore`（`.json` / `card.md`）双方向永続同期**（従来の `stack_create` / `stack_update` / `stack_edit` / `boundTask` 実行完了 / `tx_squash` 操作も永続カード台帳と一貫同期可能にする）。
     - Bot ホーム内カードと外部 `.jj` `targetWorkspaceDir` カードの `JjDriver` 配線（非 `.jj` は `EINVAL: NOT_A_JJ_REPO`、異リポジトリ親子は `EINVAL: CROSS_REPO_STACK_NOT_ALLOWED`）、`persistWorkspacesOnDispose` による終了時・アイドル退避時のワークスペース保持、親カード変更時のトポロジカル `update-stale` カスケード、子孫保持中の親削除拒否（`ECONFLICT: TASK_HAS_DESCENDANTS`）と葉削除時回収。
     - `restoreAndReconcile()` による再起動復元（`in_progress -> paused` 安全降格、`needs_input`/`pendingInput`/他状態の保持、`jj workspace list` ＆ `inspectConflictsNonDestructive` 突合、外部手動削除ワークスペースのチェンジ残存時自動再アタッチ／不在時 `WORKSPACE_MISSING_ON_RESTORE` 非クラッシュ隔離）。
  3. `CardImplementationTrackerHook` & `transitionCard` (`[D-906]`):
     - `sys_write_file`, `sys_edit_block`, `commitId` 変化を伴う `sys_exec`（読取専用 `sys_exec` は非記録）, `integrate_worker`, Bot 文脈 `stack_edit` からの `implementedByPersonaIds` 自動記録・原子的保存と、`BoardStateMachine` ゲートによる遷移強制。
  4. `BoardExecutionRunner` & `isolate_worker_host.dart` (`[D-907]`, `[D-908]`):
     - `IsolateWorkerHost` の `_checkPostUsageQuota`・`nonRetryableReasons` およびリトライ検査への `maxUncachedPromptTokens` / `'UNCACHED_TOKEN_QUOTA_EXCEEDED'` 追加。
     - カード Run 前後の残り `CardBudget` 天井注入（`pcb.updateQuota(...)`）と `try / finally` での `delta` 永続加算、ならびに **Run 完了直後のポスト Run 予算超過検査**（最終ステップが `canonicalCalls.isEmpty` のテキスト応答で `StopReason.endTurn` となった場合でも、更新後の `card.budget` / `pcb.quotaUsage.checkBeforeSyscall(pcb.quota)` で `maxUncachedPromptTokens` / `maxTotalTokens` / `maxCostMicroUsd` 上限以上に達していれば `review` へ進めず `EDQUOT`［`UNCACHED_TOKEN_QUOTA_EXCEEDED` 等］到達として扱い、ワークスペース変更を保持したまま `needs_input`［`escalationReason: 'QUOTA_EXCEEDED'`］へ安全遷移させること）。
  5. 新規テスト 2 本（`board_persistence_and_restore_test.dart`: [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §8.1 の全項目＋`StackedTaskManager` 双方向同期＋`cmd /c mklink /J` ジャンクション経由 `card.md` 書込拒否 `TA-P4-06`；`segregation_of_duties_test.dart`: 同 §8.2 の全 5 編集経路記録・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION` と `state == review` 非破壊維持・`maxReworks = 3` / `0` 境界・異常系）。
- **開始条件・依存**: `WP-2` が完了・結果照合済みであること（`WP-5` と並列実行可）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（エラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_runtime/test`（新規 2 ファイル＋既存全ファイル `0 fail / 0 skip`）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（`E3-1`〜`E3-5` 全件通過）。
- **統合先・後続への引き渡し**:
  - `WP-4`（`fm-dev-develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-4: `packages/agent_runtime` [Part B] ペルソナ連携 3 Syscall・相談ミニバケット・`BoardEventBus` 自律ディスパッチ・スキル成熟度結線

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-4` / 担当役: `fm-dev-develop`
  - 目的: `packages/agent_runtime` にモード B/C 専用システムコール 3 種（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）、相談ミニバケット＆代表 Bot 非減算の二階層予算統合、内部 `BoardEventBus` 自律パイプラインと `waitForIdle()` 観測アンカー（`TA-P4-05`）、`@<personaId>` メンションルーティング、および `card:*` セッションの中間テレメトリ/3分内省抑止と `done` 昇格・`rework` 失敗回避内省への確定結線を完成させる。
  - 対応 REQ: `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-08`
  - 対応設計 ID: `D-901`, `D-906`, `D-908`, `D-909`, `D-910`, `D-911`, `D-913`, `D-914`
- **必要な入力・参照版**:
  - `WP-3` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §3.1, §4.1〜§4.3, §5
    - [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §7 (`[D-908]`), §8.3 (`TA-P4-04`)
    - [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §1 (`[D-909]`), §2 (`[D-910]`, `TA-P4-05`), §3 (`[D-911]`), §5.1 (`[D-913]`, `TA-P4-03`), §6.2 (`[D-914]`), §7.1
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_runtime/` 配下のみに完全限定）:
    - 新規: `lib/src/persona_board_syscalls.dart`
    - 変更: `lib/agent_runtime.dart`, `lib/src/board_coordinator.dart`, `lib/src/kernel_bootstrap.dart`, `lib/src/process_syscalls.dart`, `lib/src/actor_session_manager.dart`, `lib/src/background_job_scheduler.dart`, `lib/src/context_inspection_service.dart`, `lib/src/prompts/agent_prompts.dart`
    - 新規テスト: `test/two_tier_quota_and_uncached_tokens_test.dart`, `test/persona_syscalls_and_event_bus_test.dart`
  - 編集禁止境界: `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_acp/` 配下すべて。
  - 維持する振る舞い:
    - **モード A 100% 不変維持（`[D-909]`, `[D-919]`）**: `agentHomeDir == null`（モード A）では新規 3 ツールをツールスキーマに一切含めず、既存 32 ツール構成と Segment 0 プロンプトキャッシュ Prefix 不変性を 1 バイトも変えないこと。`process_runner.dart` と `prompts/agent_prompts.dart` の `agent_drivers` 非依存も維持する。
    - 通常の非カードチャットセッション（`'chat:main'` 等）における既存の `onTurnCompleted` 即時テレメトリ更新と 3 分アイドル内省タイマー動作を維持すること。
- **作る成果**:
  1. `persona_board_syscalls.dart`, `process_syscalls.dart`, `kernel_bootstrap.dart`, `context_inspection_service.dart`, `agent_prompts.dart` (`[D-908]`, `[D-909]`):
     - `process_syscalls.dart`: `defaultSyscallRequiredRights` への新規 3 ツール登録（`sys_ask_persona: CapRight.llmInfer`, `sys_dispatch_card: CapRight.vcsTx`, `sys_board_transition: CapRight.vcsTx`）および `filterToolSchemasForPcb` における `ProtectionRing.ring3` 子ワーカー除外リスト・短命相談セッション（`isConsultSession`）除外条件への追加を行い、CSpace 権限不足セッション・相談セッション・Ring 3 子ワーカーへの 3 ツールスキーマ漏洩を機械的にゼロにする。
     - `sys_ask_persona`: 短命 Read-Only PCB（`{read, vcsRead, llmInfer, memManage}` のみ、`/workspace` Read-Only）、独立相談ミニバケット（既定 `maxStepsPerTurn: 6, maxSyscallCountPerTurn: 24, maxTotalTokens: 16384`）、`ExecutionPriority.high`、再帰呼び出し拒否 `EPERM: RECURSIVE_PERSONA_CONSULT_DENIED`、自己相談拒否 `EINVAL: SELF_CONSULT_NOT_ALLOWED`、モード A 拒否 `EPERM: BOT_MODE_REQUIRED`。
     - `sys_dispatch_card`: 担当者・レビュアー実在検査（同一指定は `EINVAL: REVIEWER_SAME_AS_ASSIGNEE`）、`autoStart: true` 時の `BoardEventBus` 非同期発行と即時 return。
     - `sys_board_transition`: `actorType: BoardActorType.bot` とセッション `personaId` の強制バインド。
  2. `board_coordinator.dart` & `actor_session_manager.dart` (`[D-910]`):
     - `ActorSessionManager` にデーモン既定のセッション構成・結線フック（`defaultCustomizeConfig` および `onSessionMaterialized` コールバック等）を設け、`BoardEventBus` / `BoardExecutionRunner` が裏で自動起動する `card:<cardId>` / `card:<cardId>:review` セッションにも上位デーモン（`AcpServer`）の Stage 2/3 マルチプロセス設定・URL 上書き・`ModelPolicy`・共有 `stackedTaskManager`・`CardImplementationTrackerHook` およびイベント通知／承認ハンドラが自動適用される構造にする。
     - `BoardEventBus` 非同期ディスパッチループ（`ready -> in_progress` 自動起動、全 6 終端分岐：`conflict` / `quotaExceeded`（ポスト Run 予算超過検査含む）`-> needs_input` / `needsInput` + `pendingInput` 永続化 / `blocked`・`maxReplans` / `cancelled -> paused` / `endTurn -> review` ＋ `reviewerPersonaId != null` 時の `card:<cardId>:review` 自動レビュー起動）。
     - テスト容易性アンカー（`TA-P4-05`）：`events` ストリーム、`activeCardRunCount`, `queuedCardEventCount`, `isIdle`, および `waitForIdle({Duration? timeout})`。
     - `resolveChatTargetPersona`（明示 `targetPersonaId` ＞ 実在ペルソナ先頭 `@<personaId>` ＞ `'default'`；未存在 `@override` 等は誤爆させず `'default'` へフォールスルー）と、モード A（`personaId: 'mode_a'`, `cwd: card.workspaceRoot`）およびモード B/C 双方に対応した再起動またぎ `board_answer_input` Resume・成長反映リロード補助メソッド。
  3. `actor_session_manager.dart`, `board_coordinator.dart`, `background_job_scheduler.dart` (`[D-911]`, `[D-913]`, `[D-914]`):
     - `isCardBoundSession`（`contextId.startsWith('card:')`）でのターン終了時テレメトリ・3 分タイマー抑止と軌跡バッファ蓄積。
     - `review -> done` 確定時の `SkillTelemetryUpdater.recordRunOutcome(succeeded: true)`（`>= 3` & `>= 75%` で `tentative -> verified` 自動昇格）＆事後内省ジョブ即時投入、および `review -> in_progress`（または上限 `needs_input`）差し戻し時の `rework_count` 加算＆`[Suspect Tentative Skill: <name>]` 付き失敗回避内省投入。
     - `GrowthTimelineSnapshot`（`description(substring:"[growth:") | description(substring:"[genesis:")` 検索 `TA-P4-03`、変更ファイル差分、`sharedSkillProposals`）および `GrowthEvent.toJson()` への `contextId` / `runPhase` 属性追加。
  4. 新規テスト 2 本（`two_tier_quota_and_uncached_tokens_test.dart`: [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §8.3 の決定論的固定トークン注入 `TA-P4-04` 全 4 検証；`persona_syscalls_and_event_bus_test.dart`: [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §7.1 の `Completer` ゲート＋`waitForIdle()` `TA-P4-05` 全 4 検証）。
- **開始条件・依存**: `WP-3` が完了・結果照合済みであること（`WP-5` と並列実行可）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（エラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_runtime/test`（新規 2 ファイル＋`WP-3` 2 ファイル＋既存全ファイル `0 fail / 0 skip`）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（`E3-1`〜`E3-5` 全件通過）。
- **統合先・後続への引き渡し**:
  - 統合担当 `WP-6`（`fm-dev-develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-5: `packages/agent_acp/lib/src/kanban` Pure-Wire 統合 HTTP/WebSocket サーバー・マルチセッションブリッジ・3 ペイン Web UI

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-5` / 担当役: `fm-dev-develop`
  - 目的: エンジン import ゼロ（`E3-4`）を厳守したまま、`acp_kanban_app` の CLI ランナー（`--bot-home` 対応・VM vs AOT デーモン解決順 `TA-P4-01`）、マルチセッション対応 `KanbanAcpBridge`（並行チャット非ブロック・モード A / `-32601` `stack_*` 透過フォールバック）、`KanbanServer`（既存 9＋新設 11 エンドポイント・CSRF/Redactor・`daemonPid` 露出）、および自己完結 3 ペイン Web ワークベンチ UI（XSS 無害化・`https?://` 完全ゼロ）を完成させる。
  - 対応 REQ: `REQ-06`, `REQ-07`, `REQ-08`
  - 対応設計 ID: `D-901`, `D-915`, `D-916`, `D-917`, `D-918`, `D-919`
- **必要な入力・参照版**:
  - 基準ソース版（エンジンパッケージへの import が `0` 件であるため、`WP-1`〜`WP-4` の完了を待たずに着手可能）
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1.1 (`[D-901]` `E3-4`/`E3-5`), §3.2〜§3.3, §4.1, §5
    - [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §4〜§6（JSON-RPC ワイヤペイロード契約）
    - [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §1 (`[D-915]`), §2 (`[D-916]`), §3 (`[D-917]`), §4 (`[D-918]`), §5 (`[D-919]`), §7.1〜§7.2
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_acp/lib/src/kanban/` および専用テスト 2 ファイルのみに完全限定；`WP-1`〜`WP-4` と `∩ = ∅`）:
    - 変更: `packages/agent_acp/lib/src/kanban/kanban_cli_runner.dart`, `packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart`, `packages/agent_acp/lib/src/kanban/kanban_server.dart`, `packages/agent_acp/lib/src/kanban/kanban_ui_assets.dart`
    - 新規（保守性のため分割する場合）: `packages/agent_acp/lib/src/kanban/kanban_ui_styles.dart`, `packages/agent_acp/lib/src/kanban/kanban_ui_script.dart`
    - 新規テスト: `packages/agent_acp/test/kanban_workbench_server_test.dart`, `packages/agent_acp/test/kanban_workbench_ui_test.dart`
  - 編集禁止境界: `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_runtime/` 配下すべて、ならびに `packages/agent_acp/` 内の `lib/src/acp_server.dart`, `lib/src/acp_event_mapper.dart`, `lib/src/wire/*`, `bin/*`, `test/stage3_architecture_and_purity_test.dart`（これらは統合担当 `WP-6` または既存不変領域）。
  - 維持する振る舞い:
    - **`E3-4` / `E3-5` 100% 厳守**:
      1. `bin/acp_kanban_app.dart` および `lib/src/kanban/**/*.dart` の推移的 import に `package:agent_kernel*` / `package:agent_drivers*` / `package:agent_runtime*` / `package:agent_acp/agent_acp.dart` を **1 件も含めない**。
      2. `kanban_ui_assets.dart` および分割した全 UI ファイル全文（コメント・プレースホルダ・インライン SVG の `xmlns` を含む！）に `RegExp(r'https?://', caseSensitive: false)` にマッチする文字列を **1 文字も含めない**（`<svg viewBox="...">` では `xmlns` を必ず省略する、`TA-P4-06`）。
      3. `kanban_server.dart` は `InternetAddress.loopbackIPv4` 限定バインドを維持し、`'anyIPv4'` / `'0.0.0.0'` を含めず、`KANBAN_READY url=http://127.0.0.1:<port>/` 出力を維持する。
      4. `kanban_cli_runner.dart` に禁止バックドアフラグ語彙を含めない。
    - 既存の `kanban_unit_and_security_test.dart`（`-32601` を返す `_mockDaemonSource` 含む）が無修正で 100% パスすること。
- **作る成果**:
  1. `kanban_cli_runner.dart` (`[D-915]`):
     - `--bot-home` / `--default-model` オプション追加、`botHome` と `cwd` の解決・`.jj` 実在検証・不正 `--port` の終了コード `64` 拒否、および `resolveDaemonLaunch` の VM 実行時 `devScript` 最優先 vs AOT `.exe` 実行時 `siblingExe` 最優先分岐（`TA-P4-01`）。
  2. `kanban_acp_bridge.dart` (`[D-916]`):
     - `botHome` / `defaultModel` 対応、`daemonPid` ゲッター公開（`TA-P4-02`）、`(personaId, contextId)` セッション辞書 `ensureActorSession`、`_queuedRuns` を経由しない非ブロック並行 `sendChatPrompt`、`session/update._meta['fm_agent_os/actor']` と `board_event`/`team_event`/`growth_event` の中継、およびモード A / `-32601 Method not found` 時の `stack_*` 透過フォールバック。
     - **既存契約の完全維持**: `getState()` / WS 初回配信の既存スナップショット構造（`type: 'snapshot'`, `session: {...}` ネスト構造、および `bridge.editCard(...)` メソッド名）を一切破壊せず、新規フィールド（`daemonPid`, `serverPid`, `mode`, `botHome`, `needsBootstrap`, `personas`, `growthSummary` 等）を上位互換追加する。
  3. `kanban_server.dart` (`[D-917]`):
     - 既存全 9 ルートの完全維持（`POST /api/cards/edit` → `bridge.editCard(...)` 維持、`GET /ws` 初回 `type: 'snapshot'` 維持）＋新設 11 ルート（`/api/chat/{send,cancel}`, `/api/personas`, `/api/personas/{inspect,reload}`, `/api/board/{create,transition,answer}`, `/api/growth/{timeline,revert}`, `/api/skills/promote`）、`GET /api/state` への `daemonPid` / `serverPid` / `mode` / `botHome` / `needsBootstrap` / `personas` 追加、全 `/api/*`（`GET` 含む）＆ `/ws` への CSRF ＋ `Origin` `403 Forbidden` 強制と `WireSecretRedactor` マスク、および終了時の永続カード・ワークスペース保持。
  4. `kanban_ui_assets.dart`（および分割 UI ファイル）(`[D-918]`):
     - ペイン ① Bot Chat & Team Room（`#pane-chat-team`: Bootstrap バナー、発言者バッジ付きストリーミング、Team Room タイムライン、宛先選択・`@persona` 入力・中断）、ペイン ② Kanban Task Board（`#pane-kanban-board`: 拡張状態レーン、予算付きカード作成、`implementedByPersonaIds`・`reworkCount`・`CardBudget` / `uncachedPromptTokens` メーター、`#needs-input-box` インライン回答 Resume、`Approve -> Done` / `Request Rework`、`jj diff`、`#permission-banner`）、ペイン ③ Persona & Growth Timeline（`#pane-persona-growth`: ペルソナ定義 4 ファイル閲覧、スキル成熟度・統計・`Promote to Shared`、Growth Timeline `Revert`）、`textContent` / 5 文字置換 `escapeHtml` による XSS 無害化、および外部 URL 完全ゼロ。
  5. 新規テスト 2 本（Pure-Wire インメモリ／モック RPC ピアを用いた `kanban_workbench_server_test.dart` と `kanban_workbench_ui_test.dart`：CLI 引数＆解決順、全 20 ルート＋`/ws` の CSRF `403`＆秘密値マスク、カード Run ゲート保持中の並行チャット先行完了、`-32601` フォールバック、3 ペイン全 DOM 要素、`<script>`/`<img onerror>` 悪性文字列 XSS 無害化、全 UI ファイル＆`GET /` 実配信 HTML の `https?://` マッチ `0` 件 `TA-P4-06`）。
- **開始条件・依存**: なし（基準ソース版から即時開始可能；`WP-1`〜`WP-4` と並列実行可）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze packages/agent_acp`（直列実行時は `mise exec -- dart analyze` 全体でエラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_acp/test/kanban_unit_and_security_test.dart packages/agent_acp/test/kanban_workbench_server_test.dart packages/agent_acp/test/kanban_workbench_ui_test.dart`（全件 `0 fail / 0 skip`）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（特に `E3-4`・`E3-5` 通過）。
- **統合先・後続への引き渡し**:
  - 統合担当 `WP-6`（`fm-dev-develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-6: `packages/agent_acp` ACP デーモン拡張・ストリーム識別属性・Pure-Wire×実デーモン結合・`E3-4` 拡張・単体 AOT 3 `.exe` 先行再ビルド（統合担当）

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-6` / 担当役: `fm-dev-develop`（**`WP-4` ＆ `WP-5` 統合担当**）
  - 目的: `AcpServer` と `AcpEventMapper` に全ワークベンチ RPC（`persona_*`, `board_*`, `board_answer_input`, `growth_timeline`, `growth_revert`, `skill_promote_shared`, `status` 拡張）とストリーム識別属性（`session/update._meta['fm_agent_os/actor']` ルート純度維持）を実装して `WP-4`（エンジン層）と `WP-5`（Pure-Wire 層）を統合し、`stage3_architecture_and_purity_test.dart` の全 UI ファイル `https?://` スキャン拡張（`TA-P4-06`）および **全 3 本の単体 AOT `.exe` 再ビルド＆SHA-256 記録（`TA-P4-01`）** まで完了させる。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`
  - 対応設計 ID: `D-901`, `D-905`, `D-906`, `D-909`, `D-910`, `D-912`, `D-913`, `D-914`, `D-919`, `D-920`
- **必要な入力・参照版**:
  - `WP-4` および `WP-5` の**両方**が完了・照合済みの作業ツリー（並列実行した場合は開始直前に基準版からの変更ファイル集合を突合し、`mise exec -- dart analyze` を確認してから着手する）
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §3.2, §4.2〜§4.3, §5
    - [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §1.1 (`AcpEventMapper`), §4 (`[D-912]`), §5 (`[D-913]`), §6 (`[D-914]`), §7.2
    - [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §5 (`[D-919]`), §6.1 (`[D-920]`, `TA-P4-01`), §7.1〜§7.3
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - 変更: `packages/agent_acp/lib/src/acp_server.dart`, `packages/agent_acp/lib/src/acp_event_mapper.dart`, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（および実デーモン結合上必要な場合のみ `packages/agent_acp/lib/src/kanban/*` または `packages/agent_runtime/` の軽微な配線調整）
    - 新規テスト: `packages/agent_acp/test/acp_workbench_rpc_test.dart`, `packages/agent_acp/test/kanban_bot_workbench_e2e_test.dart`
    - ビルド生成物更新（必須）: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`
  - 維持する振る舞い:
    - **ACP v1 ルート純度の絶対維持（`[D-914]`）**: `session/update` の `params['update']` 直下にはカスタムキーを 1 つも追加せず（既存 `acp_server_test.dart` の `allowedUpdateKeys` 検査維持）、必ず `update['_meta']['fm_agent_os/actor'] = {personaId, contextId, runPhase}` へ既存 `_meta` と共存マージすること。
    - 既存の `_fm_agent_os/stack_*`・CLI コマンド群・モード A `kanban_daemon_e2e_test.dart` を 100% 後方互換で維持すること。
- **作る成果**:
  1. `acp_event_mapper.dart` (`[D-909]`, `[D-914]`):
     - `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition` の `kind`・`title` マッピング、および全 `session/update` 通知への `_meta['fm_agent_os/actor']` 一元注入。
  2. `acp_server.dart` (`[D-905]`, `[D-910]`, `[D-912]`, `[D-913]`, `[D-914]`):
     - **自動起動 `card:*` セッションへの ACP 自動結線と共有台帳双方向同期**:
       - `ActorSessionManager` の `defaultCustomizeConfig` / `onSessionMaterialized` フックに `AcpServer._customizeBootstrapConfig`（Stage 2/3 マルチプロセス有効化・URL 上書き・`ModelPolicy`・共有 `stackedTaskManager` 注入・`CardImplementationTrackerHook` 装着）および `AcpEventMapper` / `AcpApprovalHandler` を結線し、`BoardEventBus` が裏で自動起動する `card:<id>` / `card:<id>:review` セッションでも `sys_spawn`・`session/update` 通知・`session/request_permission` 中継が完全に動作するようにする。
       - 既存の `_fm_agent_os/stack_*`・`_onSessionPrompt(boundTask)`・`tx_squash`・`jj_diff(taskId)` と共有 `BoardCoordinator` / `BoardCardStore`（`.json` / `card.md`）を双方向永続同期させる。
     - `_fm_agent_os/{persona_list, persona_inspect}`（HTTP 通信ゼロ、Bootstrap 判定、4 定義ファイル、スキル＆`board/proposals/shared_skill_*.json` 提案一覧）。
     - `_fm_agent_os/{board_list, board_create, board_transition, board_answer_input}`（再起動またぎ `.agent_os/sessions/` ＆ `ws-card-*` Resume 連動、**モード A［`agentHomeDir == null`］時の `personaId: 'mode_a'`, `cwd: card.workspaceRoot` Resume ターゲット解決**、`updatedBudget` 対応）。
     - `_fm_agent_os/{growth_timeline, growth_revert, skill_promote_shared}`（`GrowthRevertDriver` / `SharedSkillPromoter` 連携＋アクティブセッションのスキル／コンテキスト即時再読込）および `_fm_agent_os/status` への `daemonPid` ＆ `board` アイドル情報追加（`TA-P4-02`, `TA-P4-05`）。
     - `_fm_agent_os/{board_event, team_event, growth_event}` の `{personaId, contextId, runPhase}` 付き配信、および `session/prompt` での `@<personaId>` ルーティング結線。
  3. `stage3_architecture_and_purity_test.dart` (`[D-919]`, `TA-P4-06`):
     - `E3-4` 検査を拡張し、`lib/src/kanban/` 配下の**全 UI アセット `.dart` ファイルおよび合成後の `kanbanIndexHtml` 全文**に対して `RegExp(r'https?://', caseSensitive: false)` が `isEmpty` であることを強制アサートする。
  4. 新規統合・E2E テスト 2 本:
     - `acp_workbench_rpc_test.dart`: [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §7.2 の全 5 項目（モード B/C およびモード A の別 `AcpServer` 再起動後の `board_answer_input` Resume、`stack_*` 双方向永続同期、並行 `ws-card-*` および未コミット `card.md` 無傷での `growth_revert` と競合 `abandon`、`verified` 共有昇格と `tentative` 拒否、`session/update` ルート純度）。
     - `kanban_bot_workbench_e2e_test.dart`: 実 `agent_os_daemon` ＋ `KanbanAcpBridge` ＋ `KanbanServer` を接続し、Bootstrap 確定・カード自動実行（子ワーカー `sys_spawn` / ストリーム通知 / 権限要求中継含む）中の並行チャット非ブロック・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION` 拒否・人間承認 `done`・スキル共有昇格・Growth Revert・サーバー再起動（`daemonPid1 != daemonPid2`）後の状態復元と `needs_input` インライン回答 Resume（モード B/C およびモード A）を通す統合 E2E テスト。
  5. **全 3 本の単体 AOT `.exe` 再ビルドと SHA-256 記録（`[D-920]`, `TA-P4-01`）**:
     - `packages/agent_acp/test` 全体を実行する前に、`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` の全 3 本を最新ソースから `dart compile exe` で再ビルドし、SHA-256 を返却報告へ記録する。
- **開始条件・依存**: `WP-4` と `WP-5` の**両方**が完了・結果照合済みであること。
- **完了条件・確認方法（`E1`, `E3`）**:
  1. **先行 3 `.exe` 再ビルド（`TA-P4-01`）**: §1.4(1) の 3 本の `dart compile exe` と `Get-FileHash` が成功していること。
  2. `mise exec -- dart analyze`（全 4 パッケージでエラー・警告 `0` 件）。
  3. 全 4 パッケージ直列テスト（`agent_kernel`, `agent_drivers`, `agent_runtime`, `agent_acp`；`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` および SDK 除外 `PATH` 単体起動・NDJSON 純度テストを含む）が `0 fail / 0 skip` で全件パスすること。
- **統合先・後続への引き渡し**:
  - 最終独立総合検証 `WP-7`（`fm-dev-tester`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-7: 最終独立総合検証（先行 3 `.exe` 再ビルド・全パッケージ直列回帰・`dart run` ＆ `.exe` 両対応ローカルサーバー `E2` 実観測・`E3` 構造照合）

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-7` / 担当役: **`fm-dev-tester`**（実装者 `develop` から独立した検証専門役）
  - 目的: 製品・テストコードを一切書き換えず、**Step 1 として必ず全 3 本の単体 AOT `.exe` を再ビルドして SHA-256 を確定させた上で**、全 4 パッケージの静的解析・自動テスト・純粋性検査（`E1`/`E3`）、および `dart run` と単体 `.exe` の双方による単一コマンド自己完結のローカル HTTP/WS サーバー一気通貫・再起動復元シナリオ実観測（`E2`）を実施し、独立 `fm-dev-acceptance` が照合可能な永続証跡文書を作成する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`（全 8 要求）
  - 対応設計 ID: `D-901` 〜 `D-920`（全 20 設計項目）
- **必要な入力・参照版**:
  - `WP-6` 完了・照合済みの最終実装作業ツリー
  - 要求・仕様正本:
    - [30_requirement.md](./30_requirement.md) §2（全受入条件）, §5.1（検証範囲 `E1`/`E2`/`E3`）, §6.4（`TA-P4-01`〜`TA-P4-06`）
    - [40_specification.md](./40_specification.md) §7
    - [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §8, [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §7, [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §6〜§7
- **変更する範囲と維持する振る舞い**:
  - 編集・作成許可範囲:
    - ビルド出力の最新化: `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`
    - 永続検証証跡ファイル（新規作成）: `docs/plan_20261129_bot_kanban_workbench/55_verification_evidence.md`
    - 一時ハーネス・隔離検証用 `.jj` リポジトリ: `.planworks/` 配下のみ使用可とし、**証跡採取後に `.planworks/` 内の一時物をすべて削除・清掃してリポジトリをクリーンに保つこと**。
  - 編集禁止境界: `packages/**` の全製品コード・既存テストコード、`90_status.md`、および他の計画正本文書（不具合を発見した場合は自分で直さず、再現コマンドと期待値／観測値を添えて leader へ報告する）。
- **実施手順と作る成果（厳守順序 Step 1 → Step 2 → Step 3 → Step 4）**:
  1. **Step 1（先行必須 `TA-P4-01` / `[D-920]`）：全 3 本の単体 AOT `.exe` 再ビルドと SHA-256・サイズ・時刻の記録**:
     ```powershell
     mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
     mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe
     mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe
     Get-FileHash build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -Algorithm SHA256
     ```
  2. **Step 2（`E1` / `E3` 自動全件検証）**:
     - `mise exec -- dart analyze`（全 4 パッケージ `No issues found!`）
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` 純粋性検査 ＆ `dart`/`mise` 除外 `PATH` 環境での 3 `.exe` 単体起動・NDJSON 純度検査）
     - 全 4 パッケージ直列回帰テスト（既存 76 ファイル・470 件＋Phase 4 新規全テストが `0 fail / 0 skip` で完走すること、ファイル数と総テスト件数を記録）：
       ```powershell
       mise exec -- dart test packages/agent_kernel/test
       mise exec -- dart test packages/agent_drivers/test
       mise exec -- dart test packages/agent_runtime/test
       mise exec -- dart test packages/agent_acp/test
       ```
  3. **Step 3（`E2` 単一コマンド自己完結ローカル HTTP/WS サーバー実観測、`TA-P4-02` / `[D-920]`）**:
     - `.planworks/` 下の自己完結 Dart E2 観測ハーネス（実 `jj 0.47.1` リポジトリ＋決定論的ローカル LLM HTTP ハーネス）により、**形態 A（`mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart ...`）** と **形態 B（SDK 除外 `PATH` 下の `build/acp_kanban_app.exe ...`）** の双方で [30_requirement.md](./30_requirement.md) §5.1 の全 3 シナリオを実観測する：
       - **`E2-1`（起動両対応・Bootstrap・マルチペルソナ対話）**: `dart run` と `acp_kanban_app.exe` 双方での `--bot-home` HTTP サーバー起動（`KANBAN_READY`・`GET /` 3 ペイン HTML/CSP/`https?://` ゼロ確認）、未初期化リポジトリでの Bootstrap 誕生確定（`jj log -r 'description(substring:"[genesis:")'` 確認）、代表 Bot チャット＆`@persona` 相談の HTTP/WS ストリーミング往復と `(personaId, contextId, runPhase)` 識別確認。
       - **`E2-2`（自律カンバン・職務分掌・二階層予算・成熟度＆共有昇格・無傷 Revert）**: 代表 Bot `sys_ask_persona` ＆ `sys_dispatch_card(autoStart: true)` → サブ Bot 実装 → 自己承認試行の `SEGREGATION_OF_DUTIES_VIOLATION` 拒否と `state == review` 非破壊維持確認 → 独立レビュアー／人間 API 承認 `done` → 非同期ジョブ完了待機後のスキル `verified` 昇格・`CardBudget`（`uncachedPromptTokens` 含む）記録・代表 Bot 非減算確認 → `POST /api/skills/promote` 共有スキル昇格（`shared/skills/` 生成＆`[growth:shared]` 確認） → 並行カード作業ファイル無傷での `POST /api/growth/revert`（`description(substring:"[growth:")` 確認）。
       - **`E2-3`（`needs_input` 回答 Resume ＆ `daemonPid1 != daemonPid2` 完全再起動復元 ＆ モード A 互換）**: `needs_input` 停止カード・`in_progress` 相当カード・Stacked 親子編集状態を作成後、`POST /api/shutdown`（`exitCode == 0`）で完全終了し、新規プロセスで再起動して **`daemonPid1 != daemonPid2`** を確認した上で、`in_progress -> paused` 安全降格と全カード状態・親子関係・`jj diff`・`pendingInput` の完全復元、および `POST /api/board/answer` による同一 `workingChangeId` 上での Resume 完走を確認する。併せて `--bot-home` 未指定モード A での起動・`.agent_os/kanban/cards/*.json` 永続復元・本線 VCS 非汚染・Bot 専用ファイル非生成を確認する。
  4. **Step 4（`E3` 実装構造独立照合・`.planworks/` 清掃・証跡保存）**:
     - Ring 0 `BoardCard` 純粋性、職務分掌カーネルゲート強制箇所、Pure-Wire import グラフ、および `lib/src/kanban/` 全 UI ファイルの `https?://` / SVG `xmlns` 不在を read-only 照合する。
     - `.planworks/` 内の全一時スクリプト・検証データを削除して `git status` / `jj status` に一時ファイルが残っていないことを確認し、全コマンド・SHA-256・期待値と実測値を `docs/plan_20261129_bot_kanban_workbench/55_verification_evidence.md` に検索文字列アンカー付きで保存する。
- **開始条件・依存**: `WP-6` が完了・結果照合済みであること。
- **完了条件・確認方法**:
  - 上記 Step 1〜Step 4 の全確認項目が `0 fail / 0 skip` で事実観測され、`55_verification_evidence.md` に記録され、`.planworks/` が完全に清掃されていること（※ `Acceptance` 列の合否判定自体は行わず、後続の `fm-dev-acceptance` へ判断材料を引き渡す）。
- **統合先・後続への引き渡し**:
  - Lv.2 `implement` leader 経由で独立 `fm-dev-acceptance`（最終受け入れ判定）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。
