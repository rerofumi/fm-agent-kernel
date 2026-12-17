# 10. 要望・背景・課題と解決仮説（10_claim.md）

- **プラン**: `docs/plan_20261217_ring1_kanban_service/`
- **区分**: `Full`
- **基準ソース版**: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`

---

## 1. 当初の要望と合意済み基本方針

### 1.1 利用者の初期問題提起
> 「コードや syscall でカンバン処理用のものが多くなってきました。カンバン＆タスクがこのアプリの売り部分ではあるけれども、最初のシステムコール＆マイクロカーネルという信念から見るとカンバン機能が分離不可な形で大きくなるのは美しくない気がします。`docs\references\agent_kernel_plan` に一度立ち返ってみて、この問題＆カンバンの分離管理可能性を検討してみてください。例えばカンバン処理は Ring1 プロセス(デーモン？)で行うとか」

### 1.2 利用者との合意方針（案 A 採用）
> 「exe を分けるところまでは考えていないので、提唱の案A で OK です。詳細を詰めつつ fm-dev-plan skill で計画を立てていきましょう。 plan tier はもちろん full でお願いします」

- **採用方針（案 A：Framekernel 型インプロセス Ring 1 システムサービス分離）**:
  - 実行バイナリの分割（別 `.exe` OS プロセス化）は行わず、現行の 3 バイナリ構成（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）を維持する。
  - 原点設計 `docs/references/agent_kernel_plan` が掲げる「Framekernel（Asterinas）× L4 最小性原則 × Object-Capability × Ring 1 System Services」に立ち返り、現在複数パッケージへ横断癒着しているカンバン＆積層タスク処理一式を、新規独立パッケージ `packages/agent_kanban`（Ring 1 システムサービス `kanband` 相当）へ分離する。
  - コア層（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）から `agent_kanban` への依存およびカンバン固有概念を **完全ゼロ** にし、デーモン起動時にカンバンサービスを着脱（非マウント起動）可能にする。

---

## 2. 背景：原点マイクロカーネル信念 vs 現行コードの縦断癒着（事実確認結果）

### 2.1 原点設計（`docs/01_idea.md` / `docs/references/agent_kernel_plan/`）の信念
1. **L4 最小性原則と機構／方針の分離**（`01_kernel_and_process_architecture.md` §1.1）:
   - Ring 0 カーネル（TCB）および基盤ドライバ層には「安全境界と資源調停に不可欠な機構（Mechanism）」のみを置き、「タスク分解ロジック・カンバン進行ルール」などのワークフロー方針（Policy）はユーザー空間／プラグイン側へ押し出す。
2. **Framekernel × 保護リング階層**（`00_index.md` §2, `01_kernel_and_process_architecture.md` §1.4）:
   - ハードウェア MMU の代わりに **Dart の型システム・パッケージ境界・Isolate 境界** を用いて TCB と非特権層を分離し、**Ring 1** を信頼済みシステムサービス（`System Services`）の層として位置づける。
3. **Object-Capability による最小権限**（`01_kernel_and_process_architecture.md` §1.5）:
   - グローバルな暗黙権限や無関係な権限の間借りを排し、`CapHandle` とスコープ／権限ビットによって操作対象ごとの権限を決定論的に制御する。
4. **プラグイン着脱性**（`03_vfs_drivers_and_modularity.md` §3.4）:
   - コア層には抽象インターフェースとレジストリのみを置き、具象サービス・ツール群は起動時構成（Manifest / DI）でアタッチする。

### 2.2 現行コード（`d9b534c6`）におけるカンバン横断癒着の具体的事実
機能拡張を重ねた結果、Ring 0 TCB（`agent_kernel`）こそホスト書込ゼロを保っているものの、それ以外の全層にわたってカンバン＆積層タスク概念が分離不能な形で結合していることが実コード調査で確認された。

| 層 / パッケージ | 実コードで確認された結合・構造的歪み |
| :--- | :--- |
| **`agent_wire`** | `acp_protocol_constants.dart` に `_fm_agent_os/board_*`（14 種）・`stack_*`（5 種）・`board_event` が定義され、`SharedDaemonLauncher.resolve` が `kanbanMaxSteps`（`--kanban-max-steps`）を直接引数として保持している。 |
| **`agent_domain`** | `board_card.dart`、`src/board/{ao_dev_card_header,board_card_model,board_discussion_and_prompt,board_enums,board_state_machine,card_budget}.dart`、`stacked_task.dart` がコア共通ドメイン（`ExecutionRoots`, `ContextAssembler`, `PersonaManifest` 等）と同一パッケージに同居している。 |
| **`agent_drivers`** | ① `src/board/{board_card_frontmatter_schema,board_card_markdown_codec,board_card_store}.dart` がドライバ層に直置きされている。<br/>② 純粋 VCS ドライバであるべき `JjDriver`（`src/jj/jj_driver.dart` 等）が `BoardCard.validateCardId` や `StackedTaskNode` に直接依存し、`jj_mainline_card_integrator.dart`（`'merge card($cardId): ...'` コミット生成・カード競合隔離）、`jj_plan_squash_ops.dart`（プラン圧縮範囲ガード・`90_status.md` 書き換え折り込み）、`allocateCardWorkspace`（`ws-card-*` 命名＋オフライン `dart pub get` 失敗時ロールバック）等のカンバン固有ポリシーを抱え込んでいる。 |
| **`agent_runtime`** | ① **権限の間借りとブラックリスト肥大**: `SyscallDefinition` に `resourceScope` 照合がないため、`sys_dispatch_card` / `sys_board_transition` / `sys_board_update` / `sys_board_reorder` / `sys_task_stack` が `CapRight.vcsTx` を、`sys_board_list` が `CapRight.llmInfer` を間借りしている（`SyscallCatalog`）。その結果、グループチャット（`chat:group`）で `/workspace` 変更と `sys_tx_*` を禁じつつカード操作を許可するために、CSpace に `CapRight.vcsTx` を残したまま `allowedInGroupChat: false` ブラックリストで個別遮断する歪みが生じている（`SessionContextCompiler.buildLeadCSpace`）。<br/>② **ランタイム中枢への直結**: `KernelBootstrap` / `KernelBootstrapConfig` が `BoardCoordinator?`・`StackedTaskManager?` を直接保持し、`LeadAgent` が `defaultKanbanMaxStepsPerTurn = 200` と `passGateMutatingBoardTools` を持ち、`ActorSessionManager` / `ManagedActorSession` が `'card:'`・`'task:'` プレフィックスで優先度・スナップショット保存・事後内省保留（`CardTurnTrajectoryRecord`）を分岐している。<br/>③ **周辺サービスへの浸食**: `VfsAclPolicyBuilder`（`'/workspace/board'` / `'/workspace/board/cards/*/artifacts'` ハードコード）、`ChatWorkspaceRebindService`（`isCardBoundSession`）、`PersonaManagementService.deletePersona`（未完了カード担当チェック）、`ProcessSignalDispatcher` / `TaskBoundTurnRunner`（`WorkspaceTaskLedger`・`BoardCardState` 直接更新）、`AgentPrompts`（カード実装／レビュー／タスク分解プロンプトおよびグループチャット文面内の `sys_board_*` 言及）にカンバン知識が散在している。 |
| **`agent_acp`** | `AcpRuntimeContainer` が常時 `BoardCoordinatorRegistry`・`TaskDecompositionService`・`TaskBoundTurnRunner` を生成し、`AcpServer` が `BoardRpcHandlers` と `VcsStackRpcHandlers` を固定登録し、`kAcpSyscallCatalog` がカンバン系 6 syscall の表示定義をハードコードしている。カンバンサービスをアンマウントして純粋な ACP コーディングエージェントとして起動する手段がない。 |

---

## 3. 対象者と求める成果

1. **FM Agent OS 基盤開発者・保守者**:
   - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）からカンバン知識を完全に排除し、マイクロカーネルとしての見通し・単体検証性・変更局所性を回復したい。
   - 将来、別の Ring 1 システムサービス（スケジューラ・外部連携・別ワークフロー等）を追加する際、コア層を書き換えずに `SystemService` 契約と `resourceScope` Capability だけで安全にマウントできるようにしたい。
2. **既存のカンバン／AI チーム利用者（CLI・Web ワークベンチ・`ao-dev-kanban` スキル利用者）**:
   - 単一 `agent_os_daemon.exe` を含む 3 `.exe` の使い勝手、6 カラムカンバン、職務分掌、自動レビュー、本流自動統合、`PlanStatusMainlineFinalizer`、承認付きプラン一括 `squash`、永続 `card.md` / `.json` 資産を 100% そのまま維持したい。
3. **純粋コーディングエージェント利用者（外部 ACP クライアント / CLI 利用者）**:
   - カンバンサービスを非マウントにした状態の `agent_os_daemon` を、余分なカンバン用ツールスキーマ（Segment 0 トークン消費）や拡張 RPC を一切持たない純粋なシングル／マルチプロセス／マルチペルソナ ACP コーディングエージェントとして起動・運用できるようにしたい。

---

## 4. 解決仮説（案 A と 4 つの純粋 OS プリミティブ）

現行の 3 バイナリ構成とインプロセス共有資源（`JjRepositoryLockRegistry`・`ProviderExecutionQueue`・`SyscallGate` 一元監査）の利点を維持したまま、Pub Workspace に新規独立パッケージ **`packages/agent_kanban`** を創設してカンバン＆積層タスク機能一式を移設する。

その際、コア層にカンバン専用の抜け道を作るのではなく、以下の **4 つの純粋 OS プリミティブ** を Ring 0 / Drivers / Runtime / ACP サーバー基盤に整備することで分離を成立させる：

1. **`resourceScope` 付き Capability 照合（Ring 0 / Runtime）**:
   - `SyscallDefinition` に要求スコープ（例: `'svc:kanban'`, `'svc:shared_board'` 等。未指定時は従来互換）を持たせ、`SyscallPolicyPipeline` とツールスキーマフィルタが `(requiredRight, requiredScope)` を一貫照合する。これにより `CapRight.vcsTx` / `CapRight.llmInfer` の間借りとセッション種別ブラックリスト肥大を根絶する。
2. **Ring 1 `SystemService` 動的マウント境界（Runtime / ACP Host）**:
   - 動的 syscall / Tool Schema / ACP 表示記述子登録、拡張 ACP RPC / 通知モジュール登録、VFS ACL 寄与、ライフサイクル管理（起動・逆順破棄）を束ねた `SystemService` 契約を導入し、デーモン起動時のマウント／非マウント（`--no-kanban` 等）を可能にする。
3. **汎用 Supervisor / Session Lifecycle フック境界（Runtime）**:
   - セッション種別ごとのステップ上限区分（対話 vs 自律バックグラウンドジョブ）、PassGate 開放を伴う副作用フラグ、ターン完了時の事後軌道フック（内省保留／確定連携）、ワークスペース切替時の退避免除セッション属性、ペルソナ削除時の外部参照ガード等をすべてカンバン非依存の汎用契約へ一般化する。
4. **`JjDriver` の機構（Mechanism）と方針（Policy）の分離（Drivers → Kanban）**:
   - `JjDriver` を純粋な VCS 操作プリミティブ（トランザクション、名前付き `jj workspace` 管理、非破壊ベース解決、リベース、多親マージ、競合検査、指定リビジョン範囲 `squash`、履歴 `diff` 等）に純化し、カードストア・本流カード統合ポリシー・プラン一括 `squash` 範囲検査＆`90_status.md` 折り込み・`PlanStatusMainlineFinalizer` を `packages/agent_kanban` へ引き上げる。

---

## 5. 計画策定に向けた技術的確認事項（事実確認 A で解消済みの論点）

実コード調査（分類 A）により、当初の不確実性は以下のとおり事実確認済みであり、現在の要求整理（`20_app_requirement.md` / `30_requirement.md`）へ反映している：

1. **`StackedTaskManager`（`sys_task_stack` / `_fm_agent_os/stack_*`）の帰属**:
   - `StackedTaskManager` は独立した VCS ドライバではなく `WorkspaceTaskLedger`（`BoardCard` 台帳）の投影ファサードとして直結しているため、二重台帳化を避け `packages/agent_kanban` へ一体移設する。
2. **隣接するマルチペルソナ協調機能との境界**:
   - `SharedBoard`（共有 Markdown ボード）および `sys_ask_persona` / `PersonaManagementService` / `GroupChatOrchestrator` は `BoardCard` 本体に依存しない汎用マルチペルソナ機能であるためコア層に残し、`PersonaManagementService` の未完了カード削除保護と `ChatNotificationBridge` のみを汎用フック経由で `packages/agent_kanban` から接続する。
3. **`agent_wire` 純粋化と `agent_workbench`（Pure-Wire `E3-4`）の両立**:
   - `agent_workbench` は `agent_wire` のみに依存する Pure-Wire クライアント（エンジンパッケージである `agent_kanban` への依存は不可）であるため、`SharedDaemonLauncher` の拡張引数一般化とワイヤ定数の整理により、`agent_wire` からカンバン固有概念を完全除去しつつ `E3-4` と全ワイヤ互換を両立させる。
4. **Prefix KV キャッシュ安定性と既存テスト資産（175 ファイル）の移行**:
   - 動的マウントされた syscall の Tool Schema も既存の辞書順ソート規則に合流させることで Segment 0 の決定論的順序と Prefix キャッシュ効率を維持する。また `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` 内のカンバン系テストは `packages/agent_kanban/test/` 等へ再配置し、コア単体テストがカンバン非依存で完結することを検証する。
