# 10. 要望・背景・課題と解決仮説（10_claim.md）

- **プラン**: `docs/plan_20261220_ring1_service_ipc/`
- **区分**: `Full`
- **基準ソース版**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（`packages/**` 未コミット変更 0 件）
- **入力検討資料**:
  - `docs/plan_20261220_ring1_service_architect/01_kanban_service_review.md`
  - `docs/plan_20261220_ring1_service_architect/02_ring1_service_architect.md`
  - `docs/plan_20261220_ring1_service_architect/03_ring1_inprocess_design_and_operations.md`
  - `docs/plan_20261220_ring1_service_architect/04_ring1_development_steps.md`（§2 Step 1）
  - `docs/service_architect.md`

---

## 1. 当初の要望と合意済み基本方針

### 1.1 問題提起の経緯
`docs/plan_20261217_ring1_kanban_service` において、カンバン＆積層タスク実装一式を独立パッケージ `packages/agent_kanban`（Ring 1 `KanbanSystemService`）へ分離し、「**第 1 段階：機能の分離**」（コア 5 パッケージからのカンバン依存ゼロ化・`--no-kanban` 着脱）を達成した。

しかし直後の `docs/plan_20261218_kanban_bugfix_and_chat_session` で参照用コマンド `sys_board_get` を 1 つ追加した際、以下の構造的課題が顕在化した（`01_kanban_service_review.md` §3〜§5）：

1. **システムコール概念とサービス API 概念の未分離**:
   - Ring 1 サービスが操作を 1 つ増やすたびに、カーネルの `SyscallGate` に個別名の `SyscallDefinition`（`sys_*` 接頭辞）を動的登録しており、コアシステムコールと Ring 1 サービスコマンドの境界が曖昧になっている。
2. **1 コマンド追加あたりの多重定義と名前文字列分岐**:
   - 1 操作の追加に対して `SyscallDefinition`、`SyscallToolSchema`、`SyscallCatalogEntry`、Capability 再スコープ処理（`_withKanbanScope()`）、`ServiceSyscallDisplayDescriptor`、プロンプト案内文の複数箇所を個別同期する必要がある。
3. **複数 Ring 1 サービス共存に向けたホスト配線の暫定仮定**:
   - 今後の `shared_board`・`observer`・`growth` 等の Ring 1 サービス展開を見据えると、現行の `SystemService` / `AcpBootstrapWiring` / `LeadingPassStreamGate` には「最初のサービスである Kanban 1 件」を前提としたヒューリスティックや先勝ち暗黙優先が残っている。

### 1.2 合意済み方針（1-exe 維持 × Step 1 汎用 Service Call 基盤 ＋ Kanban 移行完結［案 A］）
`04_ring1_development_steps.md` §1〜§2 および `docs/service_architect.md` に基づき、Ring 1 標準アーキテクチャ施工の第 1 段階（**Step 1**）として、以下の範囲を `Full` 区分で実施する：

- **単一バイナリ（現行 3 `.exe`）および 8 パッケージ構成の維持**:
  - サービスごとの別 `.exe` 分割や外部プロセス化は行わず、現行の `build/agent_os_daemon.exe`・`build/acp_cli_client.exe`・`build/acp_kanban_app.exe` と既存 8 パッケージ DAG の内部で「**第 2 段階：呼び出し規約の分離（Plane 1: Service Call）**」を完成させる。
- **Ring 0 汎用 Service Call（固定 3 syscall）と単一ソース `ServiceManifest`**:
  - Ring 0（`agent_kernel`）には個別サービス・LLM・ACP を一切知らない最小解決インターフェースと固定 3 syscall（`sys_service_list`, `sys_service_describe`, `sys_service_call`）のみを追加し（コア固定 syscall 数は 45 → **48**）、以後 Ring 1 のサービスやコマンドがどれだけ増減してもカーネルの syscall 体系が変化しない構造を確立する。
- **案 A（`agent_kanban` の新契約・正規名移行を Step 1 で一気通貫完結）**:
  - `agent_kanban` を 2 度改修する手戻りを防ぐため、全 7 操作の `ServiceManifest(serviceId: 'kanban')` 一本化に加え、Segment 0 の正規公開ツール名を `kanban_*` へ切り替え、旧 `sys_board_*` / `sys_dispatch_card` / `sys_task_stack` は `legacyAliases` で透過受理し、内蔵プロンプトおよび組み込みスキル（`ao-dev-kanban` 等）も正規名へ更新する。
- **変更爆発半径の制御（Step 2〜4 への明示分離）**:
  - 「呼び出し機構の刷新」と「他ドメイン機能のパッケージ引っ越し」を同一プランに混在させない原則に従い、`SharedBoard` の別パッケージ分離、Plane 3 `SystemEventBus` 導入、`SystemServiceHost` の全面ファサード分割、CLI `--profile` / `--enable-service` / `--disable-service` フラグ追加、`Observer` / `Growth` 実装は後続の Step 2〜4 へ明確に分離する。

---

## 2. 現行コード（`53b2e3ae`）の事実確認結果（分類 A）

計画策定にあたり、現行の `agent_kernel`・`agent_runtime`・`agent_kanban`・`agent_acp`・既存契約テスト・スキル群を実コード照合して確認した事実は以下のとおりである。

| 対象箇所 | 実コードで確認された現状と Step 1 で解消すべき技術的課題 |
| :--- | :--- |
| **`agent_kernel`**<br/>(`syscall_gate.dart`, `syscall_policy_pipeline.dart`, `capability.dart`, `approval_gate.dart`, `approval_ticket_syscalls.dart`, `audit_logger.dart`) | - `CapabilityTable` は既に `'svc:*'` 隔離パーティション（`isServiceScope` / `hasScopedRightForContext`）を備えており、`requiredScope == null` のアンビエント検査に `'svc:*'` 権限が漏れない基盤がある。<br/>- 一方、`SyscallPolicyPipeline.evaluateStages1To4` は `_definitions[syscallName]` の静的 1 段ルックアップのみであり、`sys_service_call(service, command, args)` の Stage 1 宛先解決や、Stage 3 `HookModifyArgs` における宛先（`service` / `command`）改ざん防止（Target Lock）が未実装である。<br/>- `ApprovalGate` の `allow_always` 署名および `ApprovalTicketSyscallHandler`（`sys_request_approval`）にサービス／コマンド名前空間の強制正規化がなく、`SyscallAuditRecord`（`syscalls.jsonl`）にも構造化された `serviceId` / `serviceCommand` / `invokedViaAlias` フィールドが存在しない。 |
| **`agent_runtime`**<br/>(`syscall_catalog.dart`, `process_runner.dart`, `leading_pass_stream_gate.dart`, `kernel_bootstrap.dart`, `context_inspection_service.dart`) | - `SyscallCatalog.coreEntries` は現在 **45 件**（うち `defaultSyscallRequiredRights` 対象 43 件、`kAcpSyscallCatalog` 登録 44 件［内部 `sys_llm_chat` 除外］）である。<br/>- `LeadAgent.runTurn`（`process_runner.dart`）および `SubAgentWorker` は LLM が返したツール名をそのまま `SyscallRequest(name: tc.name, args: tc.arguments)` として `SyscallGate.invoke` に渡しており、フラット昇格ツール名（`<serviceId>_<command>`）や旧互換名（`legacyAliases`）を `sys_service_call` へ単一正規化する `ToolCallNormalizer` 層がない。<br/>- `LeadingPassStreamGate` は `Set<String> _passGateOpeningTools`（ツール名集合）のみで `[PASS]` ストリーム抑制解除を判定しているため、汎用 `sys_service_call` 経由では参照系（`board_get`：抑制維持）と更新系（`board_update`：抑制解除）を区別できない。 |
| **`agent_kanban`**<br/>(`kanban_system_service.dart`, `board_syscall_descriptors.dart`, `kanban_prompts.dart`) | - 計 7 操作（`sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_get`, `sys_board_update`, `sys_board_reorder`, `sys_task_stack`）を公開しているが、定義が分散している。<br/>- 実際に `board_syscall_descriptors.dart` 側の元定義では `sys_board_list` / `sys_board_get` が `CapRight.llmInfer`、更新系 4 種が `CapRight.vcsTx` となっており（`sys_board_get_test.dart` L113 で観測）、`KanbanSystemService._withKanbanScope()` が後から名前文字列比較（`def.name == sysBoardListName \|\| def.name == sysBoardGetName`）で `CapRight.read` / `CapRight.writeCow` へ上書きしている。<br/>- `KanbanPrompts` および `KanbanSystemService` のプロンプトヒント定数（`kStage3TaskStackBullet`, `kPostWorkerHint`, `kGroupChatHint`）が旧 `sys_*` 名を直接埋め込んでいる。 |
| **`agent_acp`**<br/>(`acp_server.dart`, `acp_bootstrap_wiring.dart`, `acp_event_mapper.dart`, `context_inspect_rpc_handlers.dart`, `session_process_rpc_handlers.dart`) | - `AcpBootstrapWiring.customizeBootstrapConfig`（L326〜L350）は `hasContributionMarkers && hasAllCatalogEntries && hasAllCapabilityScopes` というマーカー有無ヒューリスティックで二重適用を防いでおり、コマンド 0 件・Capability 0 件の `hidden` サービスでは `alreadyApplied` が常に `false` となって破綻する。<br/>- `AcpBootstrapWiring` L256 に `base.jjWorkspaceName!.startsWith('ws-card-')` の文字列分岐が残っており、`AcpServer` L72〜L80 の `sessionPolicyResolver` も登録順の先勝ち（最初の非 `null` を採用）で複数サービス間の競合を検出しない。<br/>- `AcpEventMapper` は `toolName` キーのみで表示記述子を引くため、`sys_service_call` 経由の呼び出し時に `(serviceId, command)` ごとのタイトル・種別・結果整形が解決できない。<br/>- `context inspect` および `_fm_agent_os/status` に、マウント済みサービス一覧や Exposure Tier 別コマンド内訳の共通診断フィールドがまだない。 |
| **プロンプト・スキル・既存テストにおける `board_reorder` と `sys_*` 参照実態** | - 全リポジトリ横断調査の結果、`sys_board_reorder` は **内蔵プロンプト（`KanbanPrompts` / `AgentPrompts`）での参照 0 件**、**全スキル（`misc/skills/**`・`.agent_os/skills/**`）での参照 0 件**、**Web Workbench E2E での LLM ツール呼び出し 0 件**（UI 順列操作は Plane 2 RPC `_fm_agent_os/board_reorder` を使用）であり、単体ハンドラ・カタログ網羅テストでのみ参照されている。したがって `board_reorder` を `exposureTier: discoverable`（＋`legacyAliases: ['sys_board_reorder']`）とすることは既存ワークフローと一切矛盾せず、オンデマンド発見経路の実証対象として最適である。<br/>- Git 追跡下の `misc/skills/` とローカル配置 `.agent_os/skills/` を比較したところ、`ao-dev-kanban/SKILL.md` L138 に 1 行の同期差分（`sys_board_get(cardId)` 案内有無）が存在し、また `misc/skills/{README.md, ao-dev-plan/SKILL.md, ao-dev-implement/SKILL.md}` にも `sys_task_stack` 記述が存在することを確認した。 |

---

## 3. 対象者と求める成果

1. **FM Agent OS 基盤・サービス開発者**:
   - Ring 0 の `SyscallGate` 防波堤（`svc:*` 権限強制、Hook Target Lock、承認署名隔離、事前承認チケット一貫性、構造化監査）を一切弱めることなく、Ring 1 コマンドの追加・変更を **当該サービスパッケージ内の `ServiceManifest` 1 箇所の編集のみ** で完結させたい（コアパッケージの変更行数ゼロ）。
   - 0 件・単体・複数サービス同時マウント（同名コマンドを持つ別サービスや、LLM ツール 0 件の `hidden` サービスを含む）でも衝突・権限混線・二重適用が起きないことを機械的に保証したい。
2. **ローカル／クラウド LLM エージェント実行環境（KV キャッシュ＆ツール精度）**:
   - 高頻度操作は型付きフラットツール（`direct`: `kanban_*`）として Segment 0 に提示してローカル 12B〜27B モデルの引数精度を保ちつつ、低頻度操作（`discoverable`: `board_reorder` 等）は `sys_service_describe` → `sys_service_call` で Segment 2 にのみ仕様展開し、**実行中セッションの Segment 0 を一切書き換えず Prefix KV キャッシュを 100% 維持**したい。
3. **既存の CLI / Web Workbench / `ao-dev-kanban` 利用者**:
   - 単一 `agent_os_daemon.exe` を含む 3 `.exe` の配布形態、`--no-kanban`、CLI `/kanban`・`/stack`、`context inspect`、Web Workbench（`board_*` 15 種・`stack_*` 5 種・`board_event`）、および保存済みセッションや旧名ツール呼び出し（`legacyAliases`）の互換性を損なわずに移行を完了したい。

---

## 4. 解決仮説（Step 1 アーキテクチャ骨子）

1. **Ring 0 最小解決契約＋固定 3 システムコール＋5 不変条件（`agent_kernel`）**:
   - `ServiceCommandResolver` / `ResolvedServiceCommand` を `agent_kernel` に定義し、`sys_service_list`・`sys_service_describe`・`sys_service_call` を導入する。`SyscallPolicyPipeline` / `ApprovalGate` / `ApprovalTicketSyscallHandler` / `AuditLogger` で 5 つのセキュリティ不変条件を強制する。
2. **単一ソース `ServiceManifest`・`ServiceRegistry`・3 段階 Exposure Tier（`agent_runtime` / `agent_acp`）**:
   - コマンド仕様・権限・公開 Tier（`direct` / `discoverable` / `hidden`）・`opensPassGateOnMutation`・`legacyAliases`・表示記述子・ハンドラを `ServiceManifest` に統合し、`ServiceRegistry` で起動時 Fail-Fast 衝突検査と `serviceId` 昇順の決定論的 Segment 0 合成を行う。
   - `ProcessRunner`（および Ring 3 呼び出し経路・`sys_request_approval` 事前検査）の Gate 進入直前に `ToolCallNormalizer` を配置し、`direct` ツールと `legacyAliases` を 1 回だけ `sys_service_call` へ変換する。`LeadingPassStreamGate` の `(toolName, args)` 述語化、`AcpEventMapper` の `(serviceId, command)` 表示解決、`appliedServiceIds` 冪等ガードとポリシー競合検出を導入する。
3. **`agent_kanban` 全 7 操作の完全移行（案 A）と複数サービス共存テスト実証**:
   - `KanbanSystemService` を `ServiceManifest(serviceId: 'kanban')` に一本化し、高頻度 6 操作を `direct`（`kanban_*`）、低頻度 `board_reorder` を `discoverable`、旧 `sys_*` 7 名を `legacyAliases` とする。プロンプト・スキル・診断出力・純粋性／Manifest ラウンドトリップ検査・AOT 3 `.exe`・As-Built 文書を一括同期する。

---

## 5. 不確実性の仕分け結果（未決事項の有無）

- **調査・観測で解ける項目（分類 A）**: §2 の実コード・既存テスト・スキル横断調査によりすべて事実確認済み（未解消の分類 A なし）。
- **利用者の判断が必要な項目（分類 B）**: **未決事項 0 件**（1-exe 維持、案 A 採用、Step 1 と Step 2〜4 のスコープ境界、新規性能数値目標を置かない方針はいずれも合意済み。`board_reorder` の Tier 配置も実コード・スキル参照ゼロの事実に基づき `discoverable`＋`legacyAliases` 互換として根拠確定済み）。
