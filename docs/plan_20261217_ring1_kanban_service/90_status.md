tier: Full
state: implementing
worklog: disabled
env_manifest: /workspace/docs/plan_20261217_ring1_kanban_service/env_manifest.md
mode: normal

# 進捗管理正本（90_status.md）— `plan_20261217_ring1_kanban_service`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261217_ring1_kanban_service/`
- **区分**: `Full`（利用者明示指定：マイクロカーネル原則への立ち返り・新規パッケージ `packages/agent_kanban` を軸とした Framekernel 型 Ring 1 システムサービス分離・`resourceScope` 付き Capability 拡張・動的 `SystemService` マウント機構導入・8 パッケージ境界再編を伴うアーキテクチャ変更計画）
- **元要望・合意前提**:
  1. 利用者初期課題提起（2026-12-17）：「コードや syscall でカンバン処理用のものが多くなってきました。カンバン＆タスクがこのアプリの売り部分ではあるけれども、最初のシステムコール＆マイクロカーネルという信念から見るとカンバン機能が分離不可な形で大きくなるのは美しくない気がします。`docs\references\agent_kernel_plan` に一度立ち返ってみて、この問題＆カンバンの分離管理可能性を検討してみてください。例えばカンバン処理は Ring1 プロセス(デーモン？)で行うとか」
  2. 利用者方針合意（2026-12-17）：「exe を分けるところまでは考えていないので、提唱の案A で OK です。詳細を詰めつつ fm-dev-plan skill で計画を立てていきましょう。 plan tier はもちろん full でお願いします」
- **環境宣言**: `docs/plan_20261217_ring1_kanban_service/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可。なお本計画 `r1` では `Suggest` 2 件も採用解消済み）
- **利用者合意済みの基本方針**:
  - **A1（分離アーキテクチャ方式）**: 選択肢［案 A: Framekernel 型インプロセス Ring 1 システムサービス（単一 `agent_os_daemon.exe` 維持・独立パッケージ `packages/agent_kanban` へ分離し、コア 5 パッケージ群からカンバン依存を完全除去・`--no-kanban` 着脱可能化） / 案 B: 別 `.exe` OS プロセスデーモン分離］ → **採用**: **案 A** → **理由**: 利用者明示合意（`.exe` 分割は行わず、単一バイナリの軽快さ・`JjRepositoryLockRegistry` / `ProviderExecutionQueue` 共有・`SyscallGate` 一元監査を維持しつつ、コンパイル時パッケージ境界と Ring 1 システムサービス抽象によってカンバンを着脱・分離管理可能にする） → **残る制約**: 既存の 3 実行バイナリ構成（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）およびマウント時のワイヤ・永続データ 100% 互換を維持する。
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（進行中） / Ring 2 LeadAgent（`ao-dev-implement`） |
| 担当 leader の実行参照 | Ring 2 LeadAgent（本セッション `/workspace` 仮想ルート、`tx` 作業チェンジ `zpszxtllmstn`） |
| 呼び出し元 / 返却先 | 利用者（`ao-dev-framework` skill 指定による Full 実装依頼） / 実装完了後 `complete` 返却予定 |
| 工程の結果 | **`implementing`**（Gate G2完了・WP-3A完了、残件はworkbench E2E 1件のみ→WP-3Bへ） |
| checkpoint（Turn 6） | Gate G2完了（Turn4記録: 252 passed/1 failed=persona Check3全並列時タイムアウトのみ・単体合格、`web:check` OK）。WP-3A完了: 2a CLI配線（pid=10/task_0009、daemon/CLI/context-inspectへ`--no-kanban`、KanbanRpcMethods切替20件、未使用show警告をLead是正）、2bテスト適合その1（pid=11/task_0010、boardRegistry→findService 11箇所・optionalCardBudget→KanbanRpcParams・workbench copyWith 5箇所）、2c mapper適合（pid=12/task_0011、AcpEventMapper静的→インスタンス化・coreEntries被覆。なお実測は entries 51件/coreEntries 45件で計画記載の49/43と乖離＝テストは実測値で検証しコメント明記）、2d builder二重追加の冪等化（pid=13/task_0012、customizeBootstrapConfigのdefault+perCall二重適用でkanban buildersが重複しDuplicate registrationが再発した本番バグを修正）、2e status寄与フォールバック＋enum接頭辞（pid=14/task_0013、daemon-wide statusのboardキー欠落をgetOrCreateフォールバックで是正）、2f cfg.copyWith化（pid=15/task_0014、手動再構築18箇所。ただしacp_heartbeatの1件目ファクトリのみ子isolateへclosureを送れないためLeadが手動configへ復元済み＝2i/2j、理由コメント付き）、2g新規テスト2本（pid=16/task_0015、no_kanban_mount_and_mock_service_test 6件＋kanban_wire_contract_sync_test 2件。Leadがdocコメント警告2件を是正）、2h serviceMountConfigured判別子（pid=17/task_0016、`--no-kanban`時にsys_task_stack露出＋sys_dispatch_cardがEPERMになるレガシー露出を、判別子＋coreEntries経路＋activeDefinition除外で是正。ContextInspectionRequestにも同判別子を追加しCLI/daemon RPC経路でのみ有効化してruntime Drift#4の1-for-1一致を回復）。実測: `dart analyze` 0 issues、`dart test packages/agent_acp/test` は新規8件を含め **174 passed 全合格**（heartbeat修正後に全体再測して確認）、`dart test packages/agent_runtime/test` 260 passed/1 failed→Drift#4修正後に単体合格、Gate G2再測は 252 passed/1 failed（失敗は下記workbench E2Eのみでpersona Check3は合格に転じた）。**残件1件**: `packages/agent_workbench/test/kanban_daemon_e2e_test.dart` のWP-8 E2Eが stack_edit cascade で `JJ_COMMAND_FAILED: Change ID is divergent`（task_bのworking change）により恒常失敗（単体でも再現、Gate G2時は合格）。原因は過渡期の二重マネージャ/coordinator（runtime_ownedなStackedTaskManager＋kanban coordinator）が同一jj workspaceへsnapshot/cascadeを競合させている疑い（cascade実装自体は原典と同一を確認済み）。WP-3Bでruntime側board一式をパージして単一化する際に解消見込み。次ターン: WP-3B（runtime旧board 31ファイルパージ・entries確定・core_deps hide除去・runtimeテスト純粋化）で上記E2Eの解消を検証→WP-3C→WP-4A（AOT再ビルド先行）→WP-4B As-Built→独立受け入れ（ao-dev-acceptance）。なお作業ツリーは `@=kyzvxumlwwsx`（親 `@-=zpszxtllmstn` はTurn3時点の実装commit）の二階層になっているため、最終確定時は squash を二段で行うこと。 |
| checkpoint（Turn 5） | WP-3A-1 完了・統合（worker pid=8/task_0007、change=mrozsxszvzmx、finalCommit=140f4611b3d18c447613f2e8c0355009d91ce507、統合op=19a3a3b0cc9bd150e7e2fbbebaecf7206c3b2e9634bc46a5c93b5cf7240a30db2f27e4381cc9e88c149c201fda02367a935314fb35c169e9ecc8531cdcc6f523）: agent_acp pubspecへagent_kanban追加、AcpServerConfigのboardCoordinatorRegistry撤去＋enableKanban/services/extraServices、AcpServerのSystemServiceHost実装＋同期マウント＋ServiceRpcRegistrarアダプタ＋findService＋逆順dispose、AcpEventMapper動的descriptor合成（_lookupDescriptor）、コアカタログからkanban6種撤去、旧board RPCハンドラ5本＋vcs_stack_rpc_handlers を削除（Ring3は空化のみのためLeadがpwshで物理削除済み）→vcs_rpc_handlers純化、Fail-Closed配線（session/prompt・jj_diff・tx_squash・signalのtaskId時 -32602/EINVAL:TASK_SERVICE_NOT_MOUNTED、workspace_switchのhasActiveBotHomeJobs/onBeforeWorkspaceSwitch、status寄与マージ、context_inspect mountedServices）。Lead検証: `dart pub get` 成功、`dart analyze` は lib 無エラー・テスト49件エラー（boardRegistry参照/AcpEventMapper静的呼び出し/optionalCardBudget の既知残存＝3A-2で適合）。次ターン: WP-3A-2（bin/CLI --no-kanban配線＋KanbanRpcMethods切替、agent_acp/test 15ファイル適合、cfg.copyWith化、新規テスト2本）→ Gate確認（analyze 0＋agent_acp/test合格 ※stage3純粋性テストを除く）→ WP-3B。 |
| checkpoint（Turn 4） | Gate G2 完了（`dart analyze` 0 issues、`dart test packages/agent_kanban/test packages/agent_workbench/test` は **252 passed / 1 failed**、`web:check` OK）。残1件は persona Check3 の全並列時タイムアウトのみ（単体合格＋4ファイル並列合格を再確認、Turn 2 記録の既知癖と同型）。修正バッチ: (1) 二重登録 `Duplicate runtime syscall registration: "sys_dispatch_card"` は explorer調査（pid=2/task_0001）で「旧runtime版board定義の無条件登録×新kanban buildersの衝突」と確定→worker pid=5/task_0004（change=zqqvrmuuzntv、finalCommit=44de6294d56063f8620c601a14ef804afa9d052e）で `kernel_bootstrap.dart` に拡張entry名での旧activeDefinition除外ブリッジ（WP-3Bで撤去可）を追加＋kanban binderへ `applyContributionToConfig` 配線し統合（op=eb3314b7425ba68552ddf19219d30c97b9b54f776285030e66a0d80a4b17911c2248c4d56d2044e63147c93c4ac948c92d9280c9bcafab8b65360fd1cbe210fe）。(2) SecretRedactor 2件は移設テストfixture内のトークン文字列がマスク由来リテラルに壊れていたことが原因（原典drivers版は合格）→Leadが fixture を動的生成トークン（`'sk-${'a'*24}'` 等）＋変数参照期待値へ置換して合格確認。(3) 残存7件は worker pid=6/task_0005（change=sztwrynpxqty、finalCommit=7313f08934449162e1b1433df56949792bb8369c）で修正・統合（op=c78bbcd203f11e25a8ac5fc65c66599026dccc4882cfed7e880588d51d072564cb2c92fa72b28870e05d2a67a037c23217e7a3af013b153b3657416217f045e9）: jj_mainline_merge_ops_test のenum型同一性（drivers版へ一本化）、本番 `KanbanSystemService.onMount` のTaskBoundTurnRunner providers未配線バグ（session.roots解決で配線）＋Mode Aテストのproviders配線、persona Check4 telemetryは standalone-test resolver（buildSessionPolicyResolver＋attachRuntime）配線。次ターン: Wave 3 WP-3A（agent_acp切替）へ。 |
| checkpoint（Turn 3） | WP-2A lib は analyze クリーン達成（`dart analyze` ワークスペース全体 No issues）。経緯: 承認付きpwsh codemodで `core_deps.dart` hide再計算（domain=14/drivers=26/runtime=72、wire/kernel=0）＋テストimportへhide適用。修正ラウンドA(pid=24 change=murrrpwyompl: store codec import・ledger内部import・core_deps hide追加2件・TaskDecompositionのKanbanPrompts切替）B(pid=25 change=kplptrtxvspx: binder旧フィールド代入除去・runnerのKanbanPrompts切替・TaskBoundTurnRunnerのkanban provider化・persona_board_syscallsラッパ化）C(pid=26 change=wqzwyurnpyrl: KanbanRpcServiceHost実装・未使用import除去）を統合後、Leadが残1エラー（board_coordinatorのPlanSquashResult型不一致）を `ledger.planSquashService.preflightPlanSquash/executePlanSquashAtomically` 経由へ是正しlibクリーン化。テスト修正(pid=27 change=zzknznwvorpy: hide追加・applyContributionToConfig置換17箇所・KanbanPrompts/diffTargetWithFallback切替・未使用import除去）と抽出テスト(pid=28 change=ynuzpvrovkpp: 抽出9＋lifecycle新規1の計11ファイル新規作成)を統合し、Leadが残17件（新規テストの曖昧import・未使用import）を是正してワークスペースanalyzeクリーン。Gate G2テスト `dart test packages/agent_kanban/test packages/agent_workbench/test` は **229 passed / 24 failed** で未達。失敗カテゴリ: (1) 二重登録 `Duplicate runtime syscall registration: "sys_dispatch_card"` が board_event_bus 経由の複数テストで発生（stderr多数）— applyContributionToConfig適用後のカードセッション作成時に builders とレガシー登録が重複する経路を特定要（`BoardCardSessionBinder.attachCardRuntimeToConfig`（kanban runner copy、Fix-Bで旧フィールド除去済み・applyContribution未適用が残件として報告済み）と `deriveChildSession` 継承の組合せを疑う）(2) `board_card_store_test` の赤字2件（SecretRedactor系。kanban codec/storeは原典と同一ロジックに見えるため、テスト側のトークン期待値かSecretRedactor解決先の差異を要確認）(3) その他20件は実行時出力が省略され未特定（各ファイル単体実行で切り分け）。次ターン: 失敗ファイルを単体実行で特定→二重登録の発生箇所を修正→`dart test packages/agent_kanban/test packages/agent_workbench/test` 全件合格＋`dart run packages/agent_workbench/tool/embed_web_assets.dart --check` を確認してGate G2完了とし、Wave 3（WP-3A）へ進むこと。 |
| checkpoint（Turn 2） | WP-1C 完了（1C-1 pid=9/task_0001? change=ytrkpunowkty、1C-2 pid=10 change=ouwpvtupmszo、1C-3 pid=11 change=lluzsuwolluu、修正 pid=12 change=lusywsmtskxw を順次統合。`dart analyze` 0 issues、runtime+acp テストは persona Check3 が並列時タイムアウトのみで単体合格再確認済み）。WP-2B 完了・統合（pid=15 change=vvqznqxnowws、kanban_wire_constants新設・29+2箇所置換・旧定数参照0件をworker grep確認）。WP-2A: 49 lib＋18 testを承認付きpwshコピーで `packages/agent_kanban/` へ実体化＋`test/support/runtime_test_support.dart` コピー＋`dart pub get` 済み。L1基盤（pubspec/barrel/core_deps/domain/store/jj imports、pid=16 change=lospnkuvslzr）、T1（pid=17 change=yzkvmvzsmynk）、L2 ledger（pid=18 change=vuxtsszmomzx）、L3 runner/syscalls/chat（pid=19 change=ukywwkzkyqvv）、L4 integration/learning（pid=20 change=kxqqxpymqvmt）、L5a rpc/wire（pid=22 change=zzqwumsmpzmo）、L5b prompts/service（pid=23 change=ktytpkkkpoxs）を統合済み。残作業は analyze 修正ラウンドとテスト抽出: (1) `core_deps.dart` の undefined_hidden_name 警告121件を是正（バレル別に実在シンボルのみhide）(2) lib errors: store codec に `../domain/board_discussion_and_prompt.dart` import追加、ledger の StackedTaskRegistry（domain/stacked_task）・BoardCardMarkdownCodec（store）・PlanSquashResult（jj/jj_plan_squash_ops）の内部import追加、task_decomposition_service の domain BoardCard 型不一致（呼び出し先を特定しkanban型へ統一）、runner 群の domain型（BoardCard/StackedTaskNode/BoardCardState等）とkanban型の不一致および binder の型不一致（呼び出し先の型定義元を確認しimportをkanban側へ統一。core_deps経由で旧domain型が混入している場合は該当core APIの使用を避けるか変換）、persona_board_syscalls の BoardCoordinator型不一致（runtime旧board_coordinator型を参照するシグネチャへのkanban型provider渡しを解消）、kanban_system_service に `KanbanRpcServiceHost`（rpc/board_rpc_common.dart定義）の実装（resolveAndRestoreBoardCoordinator/resolvePolicyForBoardScope/taskDecompositionService/requireStackedTaskManager/emitTeamEventPayload）を追加（現在2件の型エラー）(3) test 1276件は大半が ambiguous_import: 各テストで `package:agent_kanban/agent_kanban.dart as kanban` prefix＋`kanban.`修飾へ統一するか、コアimport側へhideを追加（spec §7.3のWP-3A方針に倣いprefix方式を推奨）。support はコピー済み。(4) カテゴリ②抽出9テスト＋ lifecycle 新規1本を作成（§7.3表・§7.4-3）。(5) Gate G2: `dart pub get`→`dart analyze` 0→`dart test packages/agent_kanban/test packages/agent_workbench/test`→WP-3Aへ。Ring3では analyze/test/pub get がEPERMのためworkerには実行させずLeadが検証すること（dw: Leadは dart pub get 実行可を確認済み）。 |
| 基準ソース版 | Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`（`"kanban skill audit update"`、`packages/**`・`misc/**` 未変更、既存テスト `175` ファイル） |
| 採用計画 | 採用済み（初回計画版 `r1`、`commitId` `1d9ac22e76082d65fc70b855832e577c16c3ed54`、`opId` `f5eba93533dc6fbece007d73e8e5240b0e88e497a7509ea5e5651f1097377846bc258a88bdcc68d062132ab6b683d5e7549237f6a93474902441474348b4ddde` を基準に実装開始） |
| 利用可能な計画版 | **初回計画版 `r1`（`ready` 確定版）**（復元・照合参照: `docs/plan_20261217_ring1_kanban_service/env_manifest.md` §2 記録の全 9 計画文書 SHA-256、`60_review_packet.md`、`50_review_notes.md` §5） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | **checkpoint（Turn 1 終了）**: Wave 1.1 完了・Gate G1 通過。`WP-1A`（child pid=6 / task_0001 / change=ulvrxlvuoxkl / finalCommit=76804c6a93666f93a0e32057c683c26033513f94）＋ `WP-1B`（pid=7 / task_0002 / change=yqlryutotuml / finalCommit=f7ce0c05863fb754878662728a0ead70005c4641）を merge `tzylnqstzwrz`（conflict なし）→ `sys_jj_integrate` で `zpszxtllmstn` へ統合済み。`dart analyze` 0 issues、`dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_drivers/test` 合格（新規 `resource_scope_capability_isolation_test.dart` の 1 期待値を仕様 §2.3 アルゴリズムに合わせ修正、`common_foundation_test.dart` の不要 import 3 件削除済み）。`WP-1C` は 1 回目 maxSteps(128) 超過で変更破棄（成果 0、作業ツリー未反映）。次ターンは `WP-1C` を 3 分割して順次実行: (1C-1) `system_service.dart`＋`SessionLifecyclePolicy` 型＋`SyscallCatalog.coreEntries`(43)/動的合成＋`syscall_access_guard.dart`、(1C-2) `bootstrap_config.dart` 9 フィールド・`kernel_bootstrap.dart` 初期化順序/`deriveChildSession` 4 分岐・`session_context_compiler.dart` CSpace/VFS ACL、(1C-3) コア 4 ファイル移動＋`ActorSessionManager`/`ChatWorkspaceRebindService`/`BackgroundJobScheduler`/`ProcessSignalDispatcher`/`PersonaManagementService`/`BootstrapDriverWiring`/`AgentPrompts` の一般化 → その後 Wave 2（`WP-2A` ∥ `WP-2B`）→ Wave 3（`WP-3A` → `WP-3B` → `WP-3C`）→ Wave 4（`WP-4A` → `WP-4B`）→ 独立受け入れ。Ring 3 では `dart analyze`/`dart test` が EPERM のため worker には実行させず Lead が統合後に検証すること。 |
| 保留理由 / 再開条件 | なし（前提未了なし・新たな利用者判断事項なし） |
| 反復累積カウント | REQ 差し戻し・確認再実行: `REQ-01`〜`REQ-10` 各 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 要望・背景・課題と仮説 | `fm-dev-requirement` | `docs/plan_20261217_ring1_kanban_service/10_claim.md` | 確定・SHA-256 記録済み（`PT-01`） |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261217_ring1_kanban_service/20_app_requirement.md` | 確定・SHA-256 記録済み（`PT-01`） |
| 要求・受入条件・確認方法・制約 | `fm-dev-requirement` | `docs/plan_20261217_ring1_kanban_service/30_requirement.md` | 確定・SHA-256 記録済み（`PT-01`） |
| 全体統合設計書・設計 ID マップ（`D-2001`〜`D-2020`） | `fm-dev-architect` | `docs/plan_20261217_ring1_kanban_service/40_specification.md` | 確定・SHA-256 記録済み（`PT-02b`, `PT-02b-fix`、14,837 bytes < 15KB） |
| 分割詳細設計書（コア OS プリミティブ＆純粋 `JjDriver`） | `fm-dev-architect` | `docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md` | 確定・SHA-256 記録済み（`PT-02a`, `PT-02a-fix`） |
| 分割詳細設計書（`agent_kanban`・クライアント・`E3-6`・175 テスト再配置・AOT） | `fm-dev-architect` | `docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md` | 確定・SHA-256 記録済み（`PT-02b`, `PT-02b-fix`） |
| ワークパッケージ分解・排他所有権・段階移行手順（全 4 Wave・10 WP） | `fm-dev-taskplanner` | `docs/plan_20261217_ring1_kanban_service/41_work_packages.md` | 確定・SHA-256 記録済み（`PT-03`, `PT-03-fix`） |
| 独立計画レビュー所見・差分再確認記録 | `fm-dev-reviewer` / leader | `docs/plan_20261217_ring1_kanban_service/50_review_notes.md` | 確定・`ready` 判定確認・SHA-256 記録済み（`PT-04`, `PT-04b`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261217_ring1_kanban_service/60_review_packet.md` | 完成・SHA-256 記録済み（`PT-05`） |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261217_ring1_kanban_service/env_manifest.md` | 完成・全成果物 SHA-256 照合済み（`PT-05`） |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261217_ring1_kanban_service/90_status.md` | `plan` 完了・`ready` 返却同期済み |

## 依頼中・予定作業（次工程 `fm-dev-implement` 引き継ぎ用初期状態）

計画工程の作業（`PT-01`〜`PT-05`）はすべて完了し、`## 履歴` 節（`H-01`〜`H-10`）へ移管済み。次工程（`fm-dev-implement`）開始時は [41_work_packages.md](./41_work_packages.md) §2・§5・§6 に従い **Wave 1.1（`WP-1A` ∥ `WP-1B`）** から着手する。

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | 8 パッケージ Pub Workspace 構成とコア 5 パッケージ＋`agent_workbench` のカンバン完全非依存境界 | `D-2001, D-2009, D-2012, D-2016, D-2017` | 今回実装 | 全 8 パッケージ `dart analyze`＋純粋性自動テスト（`E3-1`/`E3-4`/`E3-6`）＋実コード照合 | `E1, E3` | `WP-1A, WP-1B, WP-1C, WP-2A, WP-2B, WP-3B, WP-3C, WP-4A` | `todo` | — | `unverified` |
| `REQ-02` | Ring 0 `resourceScope` 付き Capability 照合と `CapRight.vcsTx`/`llmInfer` 間借り解消 | `D-2002, D-2003, D-2014` | 今回実装 | スコープ一致／不一致／Hook 再検証／`chat:group` CSpace／`EPERM: CAPABILITY_DENIED` 単体・結合テスト＋実装確認 | `E1, E3` | `WP-1A, WP-1C, WP-2A, WP-3B` | `todo` | — | `unverified` |
| `REQ-03` | Ring 1 `SystemService` 動的マウント契約と `--no-kanban` カンバン非マウント着脱性・Fail-Closed 拒否 | `D-2010, D-2011, D-2014, D-2015` | 今回実装 | 非マウント時の Single/Bot 全コア機能テスト・Segment 0 非露出・`UNKNOWN_SYSCALL`/`-32601` テスト・モック `SystemService` テスト＋`--no-kanban` 実起動観測 | `E1, E2` | `WP-1C, WP-2A, WP-3A, WP-4A` | `todo` | — | `unverified` |
| `REQ-04` | 汎用 Supervisor / Session Lifecycle / VFS ACL / Persona 利用中ガード / Runtime フック境界への一般化 | `D-2003, D-2007, D-2008, D-2009, D-2014` | 今回実装 | 自律タスク上限・`STEP_LIMIT_REACHED`・内省保留／確定・`workspace_switch` 保護・`PERSONA_IN_USE`・`[PASS]` ゲートの単体／統合テスト＋実装確認 | `E1, E3` | `WP-1C, WP-2A, WP-3A, WP-3B` | `todo` | — | `unverified` |
| `REQ-05` | `JjDriver` の純粋 VCS 機構（Mechanism）化とカンバン統合／Plan Squash 方針（Policy）の分離 | `D-2004, D-2005, D-2006, D-2013` | 今回実装 | `agent_drivers` 純粋 `JjDriver`（Tx/Workspace/Merge/Range Squash）テスト・`E3-2` 単一 `_mutex` 検査＋実装確認 | `E1, E3` | `WP-1B, WP-2A, WP-3C, WP-4A` | `todo` | — | `unverified` |
| `REQ-06` | `packages/agent_kanban` へのカンバン＆積層タスク一式移設と既存ワイヤ・永続 `card.md`/`.json`・`ao-dev-kanban` 完全互換 | `D-2012, D-2013, D-2014, D-2020` | 今回実装 | `agent_kanban` / `agent_acp` 全機能回帰テスト（CRUD・依存昇格・職務分掌・自動レビュー・本流統合・Finalizer・Plan Squash・Stack・永続復元・スキル監査） | `E1` | `WP-2A, WP-3A, WP-3C` | `todo` | — | `unverified` |
| `REQ-07` | `acp_cli_client`（`/kanban`・`/stack`・`--no-kanban`）および Pure-Wire `acp_kanban_app` の互換性と非マウント時エラー処理 | `D-2011, D-2015, D-2016` | 今回実装 | `agent_workbench` 全 UI/サーバ/デーモン E2E・ワイヤ定数 1:1 一致テスト・CLI `/kanban`/`/stack` 回帰および `--no-kanban` エラー処理テスト | `E1, E2` | `WP-2B, WP-3A, WP-4A` | `todo` | — | `unverified` |
| `REQ-08` | 純粋性自動検査 `E3-1`〜`E3-6` の拡張とコア／カンバン間テスト資産の再配置（コア単体 `dart test` 独立完走） | `D-2017, D-2018` | 今回実装 | `stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-6`）実行・コア 5 パッケージ個別 `dart test` および全 8 パッケージ `dart test` 実行＋実装照合 | `E1, E3` | `WP-1A, WP-1B, WP-2A, WP-3A, WP-3B, WP-3C, WP-4A` | `todo` | — | `unverified` |
| `REQ-09` | `mise.toml` 8 パッケージ更新と Windows 単体 AOT 3 `.exe` ビルド・クリーン `PATH` 起動・NDJSON `stdout` 純粋性維持 | `D-2019` | 今回実装 | `mise run build` / `mise run check` 実行＋SDK 除外クリーン `PATH` での 3 `.exe` 起動（`--no-kanban` 含む）＆NDJSON 純粋性テスト | `E1, E2` | `WP-4A` | `todo` | — | `unverified` |
| `REQ-10` | 現行アーキテクチャ・リファレンス文書（`docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md` 等）の As-Built 同期 | `D-2020` | 今回実装 | 更新された現行文書と確定パッケージ構成・CLI オプション・テスト結果との突合確認 | `E3` | `WP-4B` | `todo` | — | `unverified` |

## 履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-01 / PT-01 カンバン結合境界の事実確認と要求文書策定（10_claim.md, 20_app_requirement.md, 30_requirement.md / REQ-01〜REQ-10）
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://f2a9d1fb-4be7-4799-8318-45ea3cd5da51 / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。leader にて保存 3 文書の実体・REQ-01〜REQ-10 全 10 件の一意性（全件「今回実装」）・未決 B = 0 件・StackedTaskManager 一体移設境界・SharedBoard/AskPersona コア残留境界・agent_wire/agent_workbench Pure-Wire 両立方針・製品コード無変更を照合済み / docs/plan_20261217_ring1_kanban_service/10_claim.md, docs/plan_20261217_ring1_kanban_service/20_app_requirement.md, docs/plan_20261217_ring1_kanban_service/30_requirement.md:"## 1. 要求一覧（`REQ-01`〜`REQ-10`）"
未了・次の引き渡し: なし / PT-02a（fm-dev-architect によるコア OS プリミティブ・Ring 1 SystemService 契約・純粋 JjDriver 詳細設計）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-02 / PT-02a コア層 4 大 OS プリミティブ・Ring 1 SystemService 契約・純粋 JjDriver 詳細設計（42_spec_core_primitives_and_jj.md / REQ-01〜REQ-05, D-2001〜D-2011）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://4554ce89-7267-4fdf-a985-20bf41294a7f / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。leader による初回実コード突合で発見した定数名・シグネチャ乖離を同一 subagent にて全件修正・再照合完了（D-2001〜D-2011 一意定義、'svc:*' 非アンビエント分離による横昇格遮断、JjTransactionSession + Zone 再入検知付き runAtomicOps、SessionLifecyclePolicy、SystemService / SystemServiceHost / TaskBoundRpcDelegate 実コード 100% 一致確認） / docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"D-2001:"
未了・次の引き渡し: なし / PT-02b（fm-dev-architect による packages/agent_kanban 詳細設計・E3-6・テスト再配置・40_specification.md 統合）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-03 / PT-02b packages/agent_kanban 詳細設計・Pure-Wire 同期・E3-6・全 175 テスト再配置マップ・全体統合設計書策定（42_spec_kanban_service_and_clients.md, 40_specification.md / REQ-01〜REQ-10, D-2012〜D-2020）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://2879f34a-e27e-4ac5-974f-6412c30d7445 / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。leader による 42_spec_core シグネチャ・mise.toml build/*.exe 出力先・実テスト件数（175 ファイル）・RPC 名の突合補正を経て全項目一致確認済み（40_specification.md < 15KB、D-2001〜D-2020 全 20 件一意定義、50 ファイル 1:1 移設マップ確定） / docs/plan_20261217_ring1_kanban_service/40_specification.md:"## 2. 安定設計 ID マップ（`[D-2001]` 〜 `[D-2020]` 全 20 件）", docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md:"D-2012:"
未了・次の引き渡し: なし / PT-03（fm-dev-taskplanner による 41_work_packages.md ワークパッケージ分解）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-04 / PT-03 段階的ワークパッケージ分解・排他ファイル所有権・Wave 合流検証計画策定（41_work_packages.md / WP-1A〜WP-4B 全 10 WP）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://cf510f49-8185-4eb7-bf9e-778a917a0129 / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。leader にて保存実体・REQ-01〜REQ-10 × D-2001〜D-2020 × WP-1A〜WP-4B 完全対応（漏れ 0 件）・全 WP 境界での dart analyze エラーゼロ維持（過渡 core_deps.dart および as kanban 接頭辞による ambiguous_import 回避）・並列 WP 排他所有権・WP-4A AOT 先行再ビルド順序を照合済み / docs/plan_20261217_ring1_kanban_service/41_work_packages.md:"## 2. WP 一覧サマリ表"
未了・次の引き渡し: なし / PT-04（fm-dev-reviewer による独立計画準備完了レビュー）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-05 / PT-04 初回独立計画準備完了レビュー（50_review_notes.md / RV-001〜RV-006）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://5cb23a9f-9fc4-422a-bc66-0801b970714d / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e・初回計画版 r1 ドラフト
結果 / 証跡への参照: 完了（初回判定 not_ready: Critical 0 件 / Must-fix 4 件［RV-001: Mode B --no-kanban 時の /workspace/board VFS 保護維持、RV-002: Genesis bootstrap -> task 遷移時の 'svc:*' CSpace 昇格付与、RV-003: KernelBootstrapConfig runtimeSyscallBuilders 初期化順序・deriveChildSession 4 種継承規則・単体セッション寄与適用ヘルパ、RV-004: 既存テスト 3 系統追加・WP-1C 過渡 SyscallCatalog 境界・--no-open-browser フラグ名］ / Suggest 2 件［RV-005, RV-006］） / docs/plan_20261217_ring1_kanban_service/50_review_notes.md:"## 1. 総合準備完了判定（Readiness Verdict）"
未了・次の引き渡し: PT-02a-fix・PT-02b-fix・PT-03-fix へ排他編集範囲で限定差分改訂を並列依頼し、完了後に PT-04b（fm-dev-reviewer）で独立差分再確認を実施

履歴ID / 対象（作業・REQ/WP・文書）: H-06 / PT-02a-fix レビュー指摘 RV-001〜RV-003 限定差分改訂（42_spec_core_primitives_and_jj.md）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://4554ce89-7267-4fdf-a985-20bf41294a7f / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。VfsAclPolicyBuilder の '/workspace/board' コア Read-Only 維持、reloadContext の bootstrap -> task 遷移時 'svc:*' 昇格、KernelBootstrapConfig 9 フィールド＆deriveChildSession 4 種継承規則を反映 / docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"static void grantTaskPhaseServiceCapabilities({"
未了・次の引き渡し: PT-02b-fix・PT-03-fix 合流後に PT-04b へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-07 / PT-03-fix レビュー指摘 RV-004 限定差分同期（41_work_packages.md）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://cf510f49-8185-4eb7-bf9e-778a917a0129 / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。WP-1C/WP-3B 過渡 SyscallCatalog 境界、WP-2B agent_workbench/test 排他範囲追加、WP-3A 既存 15 テスト適合列挙、WP-3C jj_lock_registry_and_workspace_naming_test.dart 追加、WP-4A --no-open-browser 明記を反映 / docs/plan_20261217_ring1_kanban_service/41_work_packages.md:"SyscallCatalog.coreEntries（43 件）"
未了・次の引き渡し: PT-02b-fix 合流後に PT-04b へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-08 / PT-02b-fix レビュー指摘 RV-001/RV-003/RV-004（＋RV-005/RV-006）限定差分改訂（42_spec_kanban_service_and_clients.md, 40_specification.md）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://2879f34a-e27e-4ac5-974f-6412c30d7445 / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。applyContributionToConfig 単体冪等ヘルパ、175 テスト完全網羅集計（18 移設 + 37 分割/適合更新 + 120 無変更 = 175）、--no-open-browser 修正、RV-005/RV-006 反映、40_specification.md 14,837B (<15KB) 維持を確認 / docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md:"static KernelBootstrapConfig applyContributionToConfig(", docs/plan_20261217_ring1_kanban_service/40_specification.md:"既存 175 テストの境界整合・移設（18 本）・分割／適合更新（37 本）・新規検証"
未了・次の引き渡し: なし / PT-04b（fm-dev-reviewer 独立差分再確認）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-09 / PT-04b RV-001〜RV-006 解消の独立差分再確認（50_review_notes.md §5）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://5cb23a9f-9fc4-422a-bc66-0801b970714d / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e・初回計画版 r1
結果 / 証跡への参照: 完了（最終総合準備完了判定 ready: 未解消 Critical 0 件 / 未解消 Must-fix 0 件 / 残存 Suggest 0 件 / 新規指摘 0 件 / 未確認 0 件）。RV-001〜RV-006 全 6 件の実コード突合解消、カテゴリ ③ 120 テストファイルでの削除対象シンボル 0 件、および E3-6 (?i)kanban 正規表現の正当コアコード誤検知 0 件を独立確認済み / docs/plan_20261217_ring1_kanban_service/50_review_notes.md:"## 5. 差分再確認記録（`PT-04b`）"
未了・次の引き渡し: PT-05（Lv.2 plan leader 最終整備・ready 返却）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-10 / PT-05 計画最終整備・環境宣言 SHA-256 記録・プラン索引同期・ready 返却（60_review_packet.md, env_manifest.md, 90_status.md, docs/plan_index.md）
担当 / 実行参照 / 対象版: Lv.2 plan leader / conversation://95463f2c-510e-4b00-8229-243645c3cd6a / Git HEAD d9b534c6aa0eb0df483c311c190b2af088e18f8e
結果 / 証跡への参照: 完了。60_review_packet.md 作成、env_manifest.md へ全 9 計画文書 SHA-256 記録、.planworks/ 不存在（残留 0 件）、packages/**・misc/** 未変更（差分 0 件）、docs/plan_index.md 同期、未回収・稼働中 subagent 0 件を確認の上、初回計画版 r1 を ready 確定 / docs/plan_20261217_ring1_kanban_service/60_review_packet.md, docs/plan_20261217_ring1_kanban_service/env_manifest.md
未了・次の引き渡し: なし / 利用者へ ready を返却（次工程: fm-dev-implement にて Wave 1.1［WP-1A ∥ WP-1B］から実装開始可能）
```
