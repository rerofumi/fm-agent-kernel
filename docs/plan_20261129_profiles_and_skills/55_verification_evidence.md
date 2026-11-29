# 55_verification_evidence.md — WP-7 独立総合検証証跡（`plan_20261129_profiles_and_skills` / 採用計画版 `r1`）

- **プラン**: `docs/plan_20261129_profiles_and_skills/`（採用計画版 `r1`）
- **担当役 / WP**: `fm-dev-tester`（独立総合検証担当） / **`WP-7`**
- **検証実施日時**: `2026-11-29 19:20–19:36 +09:00`
- **実行環境（自己申告）**: Windows 11 (`windows_x64`) / PowerShell (`pwsh`) / Dart SDK `3.14.1 (stable)` (`mise exec -- dart`) / `jj 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`
- **検証対象版（ソース・作業ツリー）**:
  - ベース Git commit: `90e64b458d1318ff2e45654059387f6f2d6e9e1f`
  - 作業ツリー状態: `WP-1`〜`WP-6` 完了済み作業ツリー（`WP-7` による `packages/*`・`90_status.md`・`docs/plan_index.md` への変更は `0` 件）
  - テスト資産集合: `packages/{agent_kernel,agent_drivers,agent_runtime,agent_acp}/test/*_test.dart` 計 **76 ファイル / 470 件**（基準 57 ファイル・383 件 ＋ 本計画追加 19 ファイル・87 件）

---

## Step 1（必須先行 `TA-08`）：全 3 本の単体 AOT `.exe` 再ビルド証跡

`WP-7-STEP1-AOT-BUILD`

### 実行コマンド
```powershell
mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe
mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe
```

### 実観測結果
- 終了コード: `EXIT_CODES: daemon=0 cli=0 kanban=0`（全 3 本成功）

| バイナリ | サイズ (bytes) | 更新時刻 (`LastWriteTime`) | SHA-256 |
| :--- | ---: | :--- | :--- |
| `build/agent_os_daemon.exe` | `11,189,760` | `2026-11-29T19:20:53.1869421+09:00` | `93DFD1A7C2880D74A43200826FEC26C6494364BAD6E35BDAFD96A1FEEC8E17D4` |
| `build/acp_cli_client.exe` | `7,616,000` | `2026-11-29T19:20:56.2771840+09:00` | `F21CE77D6F3FC24259CA4D1602D75BDFF926765DDEC2A189F0E0EA42689144A3` |
| `build/acp_kanban_app.exe` | `7,176,192` | `2026-11-29T19:20:58.2409805+09:00` | `BFA08C57992178C12EBBAF58A813D2DCF6873C2E7829B8C2DDBFC24AA404CB41` |

---

## Step 2（`E1` & `E3`）：全体静的解析・全 4 パッケージ直列テスト・純粋性・構造境界照合

`WP-7-STEP2-REGRESSION-AND-E3`

### 2.1 ワークスペース静的解析（`dart analyze`）
- コマンド: `mise exec -- dart analyze`
- 期待結果: 全 4 パッケージでエラー・警告 `0` 件、`exitCode == 0`
- 実観測結果: `Analyzing fm-agent-kernel... No issues found!`（`ANALYZE_EXIT=0`）

### 2.2 全 4 パッケージ直列全件自動テスト（`dart test`）
| 実行順 | パッケージ | コマンド | ファイル数 | テスト件数 | 結果 (`fail / skip`) | 終了コード |
| :---: | :--- | :--- | ---: | ---: | :--- | :---: |
| 1 | `packages/agent_kernel` | `mise exec -- dart test packages/agent_kernel/test -r compact` | `16` | `119` | `All tests passed! (0 / 0)` | `0` |
| 2 | `packages/agent_drivers` | `mise exec -- dart test packages/agent_drivers/test -r compact` | `25` | `179` | `All tests passed! (0 / 0)` | `0` |
| 3 | `packages/agent_runtime` | `mise exec -- dart test packages/agent_runtime/test -r compact` | `21` | `105` | `All tests passed! (0 / 0)` | `0` |
| 4 | `packages/agent_acp` | `mise exec -- dart test packages/agent_acp/test -r compact` | `14` | `67` | `All tests passed! (0 / 0)` | `0` |
| **計** | **全 4 パッケージ直列全件** | — | **`76`** | **`470`** | **`470 passed, 0 failed, 0 skipped`** | **`0`** |

- **`REQ-02` NTFS ジャンクション迂回防止ケース通過確認**: `packages/agent_kernel/test/vfs_multilayer_acl_test.dart` の `directory junction (cmd /c mklink /J) cannot bypass deniedSubpaths or readOnlySubpaths (including non-existent child write)` および `packages/agent_drivers/test/vfs_persona_acl_driver_test.dart` が Windows 通常権限環境で skip なく通過したことを確認。

### 2.3 `stage3_architecture_and_purity_test.dart` 個別実行確認（`E3-1`〜`E3-5` ＋ AOT SDK 除外単体起動＆NDJSON 純度）
`WP-7-STEP2-STAGE3-PURITY`
- コマンド: `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart -r expanded`
- 実観測結果: **`+8: All tests passed!`**（`STAGE3_EXIT=0`）
  1. `E3-1 [D-301]`: `packages/agent_kernel has 0 forbidden deps and 0 stdout refs` — PASS
  2. `E3-2 [D-308]`: `child Isolate code does not replicate JjDriver; host owns single JjDriver._mutex` — PASS
  3. `E3-3 [D-324]`: `daemon/engine path has 0 direct stdout refs outside JsonRpcPeer/WireJsonRpcPeer` — PASS
  4. `E3-4 [D-322], [D-323]`: `kanban transitive import graph has 0 engine imports, 0 external CDN URLs, loopbackIPv4 only` — PASS
  5. `E3-5 [D-315], [D-324]`: `production 3 binary CLIs have 0 SSRF relaxation flags or crash-injection backdoors` — PASS
  6. `Stage 3 E1 AOT 3-Binary Standalone`: `all 3 built .exe binaries start standalone with dart/mise excluded from PATH` — PASS
  7. `Stage 3 E1 AOT NDJSON Purity`: `AOT agent_os_daemon.exe maintains 100% NDJSON stdout purity under parallel WorkspaceWorkers + stdio MCP subprocess + secret redaction` — PASS
  8. `Stage 3 E1 Child Isolate`: `Child Isolate intentional print() and uncaught exception redirect to stderr with 0 stdout bytes` — PASS

### 2.4 構造確認 `E3` の独立コード照合
`WP-7-STEP2-E3-STRUCTURAL`
1. **`REQ-03`（`ContextAssembler` / `PersonaManifest` の `agent_kernel` 純粋性）**:
   - `packages/agent_kernel/pubspec.yaml` の `dependencies` は `collection`, `crypto`, `meta`, `path` の 4 件のみ（`yaml` / `http` / `win32` / `html` 非依存）。
   - `packages/agent_kernel/lib/src/context_assembler.dart` および `persona_manifest.dart` は `dart:convert`, `package:crypto/crypto.dart`, 内部契約のみを import しており、YAML パースは `packages/agent_drivers` 側へ分離されていることを直接確認。
2. **`REQ-07`（通常 `LeadAgent`・Ring 3 全プロファイルへの `CapRight.skillGrow` 非付与）**:
   - `packages/agent_kernel/lib/src/capability.dart` にて `CapRight.skillGrow` が定義され、`CapabilityTable.stage1LeadAgent` / `stage2LeadAgent` / `stage3LeadAgent` のいずれにも含まれず、`stage2ForbiddenChildRights` および `stage3ForbiddenChildRights` の双方に明示登録されていることを確認。
   - `packages/agent_kernel/lib/src/process_profile.dart` の全 4 プロファイル（`explorer`, `webResearcher`, `workspaceWorker`, `conflictResolver`）の `defaultRights`, `optInRights`, `maxAllowedRights` のいずれにも `CapRight.skillGrow` が含まれないことを確認。
3. **`REQ-10`（`JjDriver` 単一 `_mutex` と `JjRepositoryLockRegistry` / `ProviderExecutionQueue` 共有配線）**:
   - `packages/agent_drivers/lib/src/jj/jj_driver.dart` 内の `final AsyncMutex _mutex;` 宣言は L81 の厳密に 1 箇所のみ。
   - `packages/agent_acp/lib/src/acp_server.dart`（L165–211, L271–275, L770–771）がデーモン単一の `repoLockRegistry`（`JjRepositoryLockRegistry`）および `providerQueue`（`ProviderExecutionQueue`）を生成し、`ActorSessionManager`（`actor_session_manager.dart` L99, L270, L826, L940）、`BackgroundJobScheduler`（`background_job_scheduler.dart` L101, L114, L536, L806）、`RetrospectiveRunner`（`retrospective_runner.dart` L77, L131）、`KernelBootstrap`（`kernel_bootstrap.dart` L253, L859）へ同一インスタンスを共有注入していることを確認。

---

## Step 3（`E2`）：ビルド済み実バイナリ `build/*.exe` ＋実 `jj 0.47.1` リポジトリによる全 5 シナリオ実観測

全 5 シナリオは `.planworks/wp7_e2/run_e2_all.dart`（ローカル `127.0.0.1` HTTP ハーネス＋ビルド済み `build/acp_cli_client.exe` / `build/agent_os_daemon.exe` ＋隔離実 `jj` リポジトリ群）により一括実行し、**`ALL E2 SCENARIOS (E2-1..E2-5) PASSED!` (`E2_ALL_EXIT=0`)** を確認した。

### `E2-1`（`REQ-01`, `REQ-05`, `TA-05` — 無通信 `context inspect` と誤読防止）
`WP-7-E2-1-CONTEXT-INSPECT`
- **操作・条件**: `127.0.0.1` ローカル HTTP リクエストカウンタへ全プロバイダ URL 環境変数（`OLLAMA_BASE_URL` 等）を向けた状態で、`build/acp_cli_client.exe context inspect` を以下 3 構成（`--json` および整形テキストの双方、計 6 回）で実行：
  1. モード A（外部 `jj` リポジトリ `--cwd <extRepo>`）
  2. 代表 Bot（モード B）＋ `jj workspace add --no-colocate` 派生 `.agent_os/ws/derived_01`
  3. サブ Bot（モード C、`--persona reviewer`）＋ 外部 `jj` リポジトリ（`AGENTS.md` & `.agents/skills/ext-helper` 保有）
- **期待結果**: 全 6 実行が `exitCode == 0` かつ HTTP 受信数 `== 0`。派生 WS では `isTargetDerivedFromAgentHome: true`・`project_rules.included: false`（代表 `AGENTS.md` 非混入）、外部リポジトリでは `isTargetDerivedFromAgentHome: false`・`project_rules.included: true`・`shared-lint` & `ext-helper` 合成・`selectedLayer: persona_preferred_model`。
- **実観測結果**:
  ```text
  E2-1 PASS: httpRequestsReceived=0, ModeA=mode_a, ModeB(derivedWs:isDerived=true,project_rules.included=false), ModeC(extRepo:isDerived=false,project_rules.included=true,skills=[shared-lint, ext-helper],selectedLayer=persona_preferred_model)
  ```

### `E2-2`（`REQ-09`, `TA-07` — Bootstrap 誕生モードと代表 Bot 遷移）
`WP-7-E2-2-BOOTSTRAP-GENESIS`
- **操作・条件**: `SOUL.md` 不在の新規 `jj git init --colocate` リポジトリに対し `build/acp_cli_client.exe --daemon build/agent_os_daemon.exe --bot-home <repo> --cwd <repo> --model local-ollama/gemma4:12b --ollama-url http://127.0.0.1:<port>/v1 --permission-policy allow_once --batch-commands ...` で 2 ターン実行（Turn 1: `sys_persona_bootstrap_commit` 実行、Turn 2: 通常応答）。
- **期待結果**: Turn 1 が Bootstrap モードで起動して `{SOUL, AGENTS, MEMORY}.md` を生成し、`jj log -r 'description(substring:"[genesis:")'` に `[genesis:default]` チェンジが確定。Turn 2 では Segment 0 に `<persona_identity>`（生成した `SOUL.md` 本文）が注入されて通常代表 Bot（Mode B）へ自動遷移する。
- **実観測結果**:
  ```text
  E2-2 PASS: files={SOUL,AGENTS,MEMORY}.md created, jjLog="otskyqmnvwqv [genesis:default] Initialize partner bot persona", sawBootstrap=true, sawModeBTransition=true, llmCalls=3
  ```

### `E2-3`（`REQ-08`, `TA-03` — 事後内省完走・`[growth:default]` 本線統合・CLI 成長確認）
`WP-7-E2-3-RETROSPECTIVE-GROWTH`
- **操作・条件**: 実 `build/agent_os_daemon.exe` ＋ `build/acp_cli_client.exe` 上で Bot ホームに対し、実質タスク（`sys_write_file /workspace/work_output.txt`）→ `/reflect`（`wait: true`）→ `/skills` → `/growth` を実行し、続いて次セッション `build/acp_cli_client.exe context inspect --bot-home <repo> --cwd <repo> --json` を実行。
- **期待結果**: `.agent_os/ws/retro_*` 残存ゼロ、`/skills` に新規 `e2-growth-checklist`（`tentative`）、`/growth` および `jj log -r 'description(substring:"[growth:")'` に `[growth:default]` コミット、次セッション `context inspect` の `<skill_catalog>` / `skills.accessible` に `e2-growth-checklist (tentative)` が反映。
- **実観測結果**:
  ```text
  E2-3 PASS: leftoverRetroWs=0, jjLog="purxzpsxvqxk [growth:default] create: e2-growth-checklist (origin: sess_1_a1ed, job: 20261129T103605Z_0001_f9b7)", nextInspectSkill=e2-growth-checklist(tentative)
  ```

### `E2-4`（`REQ-11`, `TA-01`, `TA-02` — 並列度 `1` での 1 ステップ境界優先割り込み）
`WP-7-E2-4-PRIORITY-PREEMPTION`
- **操作・条件**: 実 `build/agent_os_daemon.exe`（`local-ollama` 既定並列度 `1`、ローカル HTTP ハーネス接続）上で、`bg:low-job`（`priority: "low"`）のマルチステップ推論 Step 1 が `inFlightCount == 1` で走行中に、`chat:high-user`（`priority: "high"`）の `session/prompt` を送信。`_fm_agent_os/status` で `queuedByPriority.high >= 1`・`inFlightCount == 1` を観測後に Step 1 を解放し、ディスパッチ順・完了順・最大同時実行数を観測。
- **期待結果**: `maxObservedInFlight == 1`（HTTP ハーネス実測 `httpMaxInFlight == 1`）を厳守したまま、ディスパッチ順が `["low:step1", "high:step1", "low:step2"]`、完了順が `["high", "low"]` となること。
- **実観測結果**:
  ```text
  E2-4 PASS: dispatchOrder=[low:step1, high:step1, low:step2], completionOrder=[high, low], httpMaxInFlight=1, status.providerQueue[local-ollama]={maxConcurrent: 1, inFlightCount: 0, maxObservedInFlight: 1, completedStepsTotal: 3, queuedByPriority: {high: 0, normal: 0, low: 0}}
  ```

### `E2-5`（`REQ-12`, `TA-04` — 実 `agent_os_daemon.exe` プロセス終了・別 PID 再起動を挟む Resume 完走）
`WP-7-E2-5-DAEMON-RESTART-RESUME`
- **操作・条件**: 実 `build/agent_os_daemon.exe`（プロセス `pid1`）上で `sys_write_file /workspace/draft_new.txt`（`TxState.active` 遷移）後に `sys_request_input` で `stopReasonDetail: "needs_input"` サスペンドを観測。`pid1` を完全終了後、別プロセスとして `build/agent_os_daemon.exe`（`pid2 != pid1`）を再起動し、`_fm_agent_os/session_resume` で回答投入 → `sys_edit_block` → `sys_tx_squash` まで完走。
- **期待結果**: `pid2 != pid1`、Resume 後の LLM リクエストに再起動前履歴と回答が含まれ、編集時の `@` change ID が再起動前 `workingChangeId` と一致（余分な `jj new` なし）、`sys_tx_squash` 成功後に `txState == readOnly`・`draft_new.txt` 最終化・`jj log` にスカッシュコミット確定。
- **実観測結果**:
  ```text
  E2-5 PASS: pid1=46988(exit=0) -> pid2=26492 (pid1!=pid2), workingChangeIdBefore=wsszrlvswskq == changeIdDuringResumedEdit=wsszrlvswskq, txStateBefore=active -> txStateAfter=readOnly, squashedCommit="ouslqotlyxqp feat: finalize draft_new.txt in safe mode across restart", sawPriorHistory=true, sawAnswer=true
  E2-5 jj log(all):
  plyplqpykquv |
  ouslqotlyxqp | feat: finalize draft_new.txt in safe mode across restart
  ltysxrlswxvp | [genesis:default] Init E2-5 bot
  zzzzzzzzzzzz |
  ```

---

## `REQ-01` 〜 `REQ-13` 証跡アンカー対応表（`90_status.md` 転記用）

| REQ ID | 証跡区分 | 本証跡ファイル内の参照アンカー・主要根拠 |
| :---: | :---: | :--- |
| **`REQ-01`** | `E1, E2` | `WP-7-STEP2-REGRESSION-AND-E3` (`execution_roots_and_config_fallback_test.dart` 含む全 470 件通過), `WP-7-E2-1-CONTEXT-INSPECT` (`httpRequestsReceived=0`, `isDerived=true/false`) |
| **`REQ-02`** | `E1` | `WP-7-STEP2-REGRESSION-AND-E3` (`vfs_multilayer_acl_test.dart` NTFS `cmd /c mklink /J` 通過、`vfs_persona_acl_driver_test.dart`、`acp_profiles_skills_and_actor_server_test.dart` `boundTask` ACL 継承含む全 470 件通過) |
| **`REQ-03`** | `E1, E3` | `WP-7-STEP2-REGRESSION-AND-E3` (`context_assembler_test.dart`, `context_generation_cache_test.dart`), `WP-7-STEP2-E3-STRUCTURAL` (`agent_kernel` 純粋性), `WP-7-STEP2-STAGE3-PURITY` (`E3-1`) |
| **`REQ-04`** | `E1` | `WP-7-STEP2-REGRESSION-AND-E3` (`five_tier_skills_and_snapshot_test.dart` 含む全 470 件通過) |
| **`REQ-05`** | `E1, E2` | `WP-7-STEP2-REGRESSION-AND-E3` (`model_resolver_six_stage_and_inspect_test.dart`, `cli_context_inspect_and_bot_commands_test.dart`), `WP-7-E2-1-CONTEXT-INSPECT` (`httpRequestsReceived=0`, `selectedLayer=persona_preferred_model`) |
| **`REQ-06`** | `E1` | `WP-7-STEP2-REGRESSION-AND-E3` (`background_job_queue_and_distiller_test.dart`, `session_snapshot_and_job_store_test.dart` 含む全 470 件通過) |
| **`REQ-07`** | `E1, E3` | `WP-7-STEP2-REGRESSION-AND-E3` (`skill_mutation_validator_test.dart`, `phase1_to_3_kernel_contracts_test.dart`), `WP-7-STEP2-E3-STRUCTURAL` (`CapRight.skillGrow` 非付与境界確認) |
| **`REQ-08`** | `E1, E2` | `WP-7-STEP2-REGRESSION-AND-E3` (`retrospective_runner_and_maturity_test.dart`), `WP-7-E2-3-RETROSPECTIVE-GROWTH` (`leftoverRetroWs=0`, `[growth:default]`, `nextInspectSkill=e2-growth-checklist(tentative)`) |
| **`REQ-09`** | `E1, E2` | `WP-7-STEP2-REGRESSION-AND-E3` (`persona_bootstrap_genesis_test.dart`), `WP-7-E2-2-BOOTSTRAP-GENESIS` (`{SOUL,AGENTS,MEMORY}.md`, `[genesis:default]`, `sawModeBTransition=true`) |
| **`REQ-10`** | `E1, E3` | `WP-7-STEP2-REGRESSION-AND-E3` (`jj_lock_registry_and_workspace_naming_test.dart`, `structured_stop_and_worker_isolation_test.dart`), `WP-7-STEP2-STAGE3-PURITY` (`E3-2`), `WP-7-STEP2-E3-STRUCTURAL` (`JjDriver._mutex` 単一宣言・`JjRepositoryLockRegistry` 共有配線) |
| **`REQ-11`** | `E1, E2` | `WP-7-STEP2-REGRESSION-AND-E3` (`provider_execution_queue_test.dart`, `actor_session_and_resume_test.dart`), `WP-7-E2-4-PRIORITY-PREEMPTION` (`dispatchOrder=[low:step1, high:step1, low:step2]`, `maxObservedInFlight: 1`) |
| **`REQ-12`** | `E1, E2` | `WP-7-STEP2-REGRESSION-AND-E3` (`structured_stop_and_worker_isolation_test.dart`, `session_snapshot_and_job_store_test.dart`, `actor_session_and_resume_test.dart`), `WP-7-E2-5-DAEMON-RESTART-RESUME` (`pid1=46988 -> pid2=26492`, `workingChangeIdBefore=wsszrlvswskq == changeIdDuringResumedEdit=wsszrlvswskq`) |
| **`REQ-13`** | `E1, E3` | `WP-7-STEP1-AOT-BUILD` (3 `.exe` AOT ビルド SHA-256), `WP-7-STEP2-REGRESSION-AND-E3` (`dart analyze` 0 件, 76 ファイル・470 件全通過), `WP-7-STEP2-STAGE3-PURITY` (`E3-1`〜`E3-5`, SDK 除外 3 `.exe` 単体起動＆NDJSON 純度) |
