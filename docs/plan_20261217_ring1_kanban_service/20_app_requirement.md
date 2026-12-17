# 20. 利用場面・代表操作・適用範囲（20_app_requirement.md）

- **プラン**: `docs/plan_20261217_ring1_kanban_service/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md) / [90_status.md](./90_status.md)

---

## 1. 利用場面と代表入力・期待結果

### 利用場面 ①：カンバンサービスマウント時の既存 CLI / Web ワークベンチ / `ao-dev-kanban` 完全互換運用（既定起動）
- **利用者・主体**: 既存の `acp_kanban_app.exe`（3 ペイン Web ワークベンチ）、`acp_cli_client.exe`（REPL / バッチ CLI）、および `ao-dev-kanban` スキルでプラン駆動開発を行う人間ユーザーとマルチペルソナ Bot チーム。
- **前提状態**: `agent_os_daemon.exe`（または `acp_kanban_app.exe` / `acp_cli_client.exe` からの自動子起動）を無効化フラグなしの既定構成で起動する。このとき Composition Root が Ring 1 `KanbanSystemService`（`packages/agent_kanban`）をマウントする。
- **代表操作と変更前後の結果**:
  - **変更前・変更後ともに維持される結果（100% 互換）**:
    1. **Web ワークベンチ運用**: `acp_kanban_app.exe --bot-home <bot_home> --cwd <repo>` を起動すると `KANBAN_READY url=http://127.0.0.1:<port>/` が出力され、6 カラムカンバン操作（カード作成・常時編集・順列変更・要件分析プレビュー `board_decompose_preview` ＆一括起票 `board_batch_create`・`dependsOnCardIds` 先行依存ゲート・職務分掌ガード付き遷移・ループ上限 `STEP_LIMIT_REACHED` 一時停止とワンアクション再開・自動レビュー・`BoardMainlineIntegrator` による本流自動マージと `ws-card-*` 回収・`PlanStatusMainlineFinalizer` による `90_status.md` / `plan_index.md` 自動確定・`ApprovalGate` 承認付き `board_plan_squash`・チャット通知カード連携）が従来と同一のワイヤ形式で完了する。
    2. **CLI カンバン／積層タスク運用**: `acp_cli_client.exe`（Bot モード）から `/kanban` 全 14 サブコマンド（`list`, `show`, `create`, `update`, `transition`, `next`, `answer`, `continue`, `review`, `integrate`, `archive`, `delete`, `prune`, `plan-squash`）および（Single / Bot 両モードの）`/stack` 全 4 サブコマンド（`list`, `create`, `edit`, `sync`）・`/diff <taskId>` が従来どおり動作する。
    3. **エージェントからの syscall と永続資産**: Bot セッション（`'svc:kanban'` スコープ Capability 保持）から `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`、および通常タスクセッションから `sys_task_stack` が呼び出せ、既存の `<botHome>/board/cards/<cardId>/card.md`（＋`artifacts/` 書込例外）や Mode A の `<repo>/.agent_os/kanban/cards/<cardId>.json` がそのまま読み書き・復元される。
  - **変更後に改善される内部安全性**:
    - グループチャット（`chat:group`）セッションは `/workspace` に対する `CapRight.vcsTx` を一切保持せず、`'svc:kanban'` および `'svc:shared_board'` スコープの Capability のみでカンバン／共有ボード操作を行う（権限間借りの解消）。

### 利用場面 ②：カンバンサービス非マウント時の純粋マイクロカーネル・コーディングエージェント運用（明示無効化起動）
- **利用者・主体**: Zed 等の外部 ACP v1 クライアントや `acp_cli_client.exe` から、カンバン機能を一切含まない純粋なシングル／マルチプロセス／マルチペルソナコーディングエージェントとして `agent_os_daemon.exe` を利用するユーザー。
- **前提状態**: `agent_os_daemon.exe --no-kanban`（または `acp_cli_client.exe --no-kanban`、あるいはコード上の `AcpServerConfig` で `KanbanSystemService` 非マウント指定）により起動する。
- **代表操作と成功時の結果**:
  1. **純粋エージェント動作**:
     - Mode A（単一リポジトリ）および Mode B/C（Bot Home マルチペルソナ）において、ファイル探索・CAS 編集（`sys_read_lines`, `sys_edit_block`, `sys_write_file`）、`jj` CoW トランザクション（`sys_tx_begin`, `sys_tx_squash`, `sys_tx_rollback`）、Win32 Job Object 隔離実行（`sys_exec`）、Ring 3 子ワーカー並列実行と多親マージ（`sys_spawn`, `sys_wait`, `sys_jj_merge`, `sys_jj_conflicts`, `sys_jj_integrate`）、無菌 Web 調査（`web_researcher`）、外部 MCP、コンテキストページング／画像入力、ペルソナ相談（`sys_ask_persona`）、共有テキストボード（`sys_shared_board_*` / CLI `/board`）、グループチャット（`group_chat_send`）、事後内省（`RetrospectiveRunner` / `growth_*`）がすべて正常に動作する。
  2. **Segment 0 クリーン化**:
     - `acp_cli_client context inspect`（非マウント指定時）や実行中セッションの Segment 0 ツールスキーマ一覧およびシステムプロンプト（グループチャット案内文を含む）に、`sys_dispatch_card`, `sys_board_*`, `sys_task_stack` が 1 件も含まれない。
  3. **Fail-Closed 拒否挙動**:
     - 非マウント状態の `SyscallGate` に対して `sys_dispatch_card` / `sys_board_*` / `sys_task_stack` を直接呼び出した場合、`EINVAL: UNKNOWN_SYSCALL` で拒否・監査記録される。
     - 非マウント状態の `AcpServer` に対して `_fm_agent_os/board_*` または `_fm_agent_os/stack_*` JSON-RPC を送信した場合、JSON-RPC 標準の `-32601`（`Method not found`）が返却され、CLI から `/kanban` や `/stack` を叩いた場合もデーモンや CLI がクラッシュせず RPC エラーを表示して安全に失敗（`failed: true`）する。

### 利用場面 ③：Ring 1 `SystemService` 境界と `resourceScope` Capability を用いた保守・拡張シナリオ
- **利用者・主体**: FM Agent OS のコア／サービス開発者および自動アーキテクチャ検査（CI / `dart test`）。
- **代表操作と成功時の結果**:
  1. **コア単体検証**: `packages/agent_wire`, `packages/agent_kernel`, `packages/agent_domain`, `packages/agent_drivers`, `packages/agent_runtime` の各パッケージは `packages/agent_kanban` への依存ゼロで `dart analyze` と自身の `test/` が完走する。
  2. **Capability スコープ境界強制**: カンバンサービスがマウントされている状態でも、`'svc:kanban'` スコープ Capability を付与されていないプロセス（Ring 3 子プロセス `explorer` / `workspace_worker`、`sys_ask_persona` 相談セッション、または明示的に `'svc:kanban'` を除いたテストセッション）がカンバン syscall を呼ぶと、`SyscallPolicyPipeline` Stage 2 で `EPERM: CAPABILITY_DENIED` により確実に拒否される。
  3. **新規 Ring 1 サービスの拡張性確認**: テスト用の最小カスタム `SystemService`（例: `'svc:echo_test'` スコープを持つカスタム syscall と拡張 RPC を持つモックサービス）をコアコード無改変でマウント・実行・アンマウントできる。

---

## 2. 実コード調査に基づく機能境界の整理

### 2.1 `StackedTaskManager`（`sys_task_stack` / `_fm_agent_os/stack_*` / `taskId` 連携）の扱い
- **実コードの事実**:
  - `StackedTaskManager`（現 `packages/agent_runtime/lib/src/stacked_task_manager.dart`）は単体で完結した VCS ユーティリティではなく、内部で `WorkspaceTaskLedger`（`BoardCard` を唯一の正本とする DAG 台帳）を保持し、`BoardCardState` ⇄ `StackedTaskState` 変換・`InMemoryBoardCardStore` / `BoardCardStore` 永続化・子孫カスケード `update-stale` を行う台帳ファサードである。
  - また `TaskBoundTurnRunner`（`session/prompt` の `_meta["fm_agent_os/taskId"]` 実行）や `ProcessSignalDispatcher`（`taskId` 指定シグナル）も `WorkspaceTaskLedger` と `BoardCardState`（`STEP_LIMIT_REACHED` 一時停止・`card:<taskId>` スナップショット保存・`BoardCoordinator.transitionCard`）に直結している。
- **整理した境界**:
  - 二重台帳への逆行を防ぎコア層から台帳・カード概念を完全排除するため、`StackedTaskNode` / `StackedTaskState` / `StackedTaskRegistry` / `StackedTaskManager` / `TaskBoundTurnRunner` / `sys_task_stack` / `_fm_agent_os/stack_*`（5 種）および `jj_diff`・`tx_squash`・`signal`・`session/prompt` の `taskId` 解決ハンドラは、すべて **`packages/agent_kanban` 側へ一体移設** する。
  - コア層（`JjDriver` / `IsolateWorkerHost`）には、マルチプロセス並列実装のための純粋機構（`sys_spawn(profile: "workspace_worker")`, `sys_jj_merge`, `sys_jj_conflicts`, `sys_jj_integrate`, `sys_tx_*`）がそのまま残る。
  - 既定起動（カンバンサービスマウント時）では Mode A を含む全モードで `sys_task_stack` と `/stack` が従来どおり 100% 動作し、`--no-kanban` 非マウント起動時はカンバンとともに無効化される。

### 2.2 隣接するマルチペルソナ・チャット機能との境界

| コンポーネント / 機能 | 帰属先 | 境界整理の根拠と接続方式 |
| :--- | :---: | :--- |
| **`SharedBoard`**（`SharedBoardDocument`, `SharedBoardStore`, `SharedBoardCoordinator`, `sys_shared_board_*`, `_fm_agent_os/shared_board_*`, CLI `/board`） | **コア残留**（`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp`） | `<botHome>/shared_boards/*.md` を扱う汎用マルチペルソナ共有ノート機能であり、`BoardCard` や `WorkspaceTaskLedger` への依存が一切ないため（旧 `src/board/` ディレクトリから `src/shared_board/` 等へ分離配置し、`resourceScope` Capability に対応する）。 |
| **`sys_ask_persona` / ペルソナ解決・管理**（`PersonaConsultRunner`, `persona_directory_router.dart`, `PersonaInspectionService`, `PersonaManagementService`, `TeamEvent`） | **コア残留**（`agent_runtime` / `agent_acp`） | マルチペルソナ対話・相談の基本機能。`PersonaManagementService.deletePersona` にあった「未完了カード割当中の削除拒否（`ECONFLICT: PERSONA_IN_USE`）」は、コア側に汎用の **ペルソナ使用中検査フック（`PersonaUsageGuard`）** を設け、`agent_kanban` マウント時に未完了カード検査を登録する。 |
| **`GroupChatOrchestrator` / `ChatTimelineStore`** | **コア残留**（`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp`） | グループチャット進行とチャット履歴自体はカンバン非依存。グループチャットプロンプト内の利用可能ツール案内は、マウント済みサービス／公開ツールに応じて組み立て、非マウント時に `sys_board_*` を案内しないようにする。 |
| **`ChatNotificationBridge`** | **`packages/agent_kanban` へ移設** | `BoardCard` 状態遷移を購読して `ChatTimelineStore` に `task_notification` エントリを追記する純粋なカンバン側ブリッジであるため、`agent_kanban` 側で `ChatTimelineStore` を利用して実装する。 |
| **`VfsAclPolicyBuilder` の `/workspace/board` 保護** | **コア汎用化 ＋ `packages/agent_kanban` から寄与** | Bot Home の基本保護パス（`SOUL.md`, `MEMORY.md`, `profiles`, `shared_boards` 等）はコアに残し、`'/workspace/board'`（Read-Only）および `'/workspace/board/cards/*/artifacts'`（書込例外）はマウントされた `KanbanSystemService` から VFS ACL ポリシーへ寄与させる。 |

### 2.3 3 実行バイナリ・`acp_cli_client`・`agent_workbench`・`agent_wire` との関係
- **`packages/agent_wire`**:
  - エンジン非依存 Pure-Wire 層として、コア ACP 標準メソッドおよびコア拡張メソッドのみを保持し、カンバン／積層タスク固有の RPC 定数（`board_*`, `stack_*`, `board_event`）や `SharedDaemonLauncher` の `kanbanMaxSteps` 専用パラメータをコア `agent_wire` から除去する（`SharedDaemonLauncher` は汎用追加デーモン引数を渡せる形へ一般化する）。
- **`packages/agent_workbench`（`build/acp_kanban_app.exe`）**:
  - 既存の Pure-Wire 境界（`E3-4`：`agent_wire` のみ依存、エンジン層 `agent_kernel`〜`agent_acp` および `agent_kanban` への依存ゼロ、外部 URL ゼロ、`127.0.0.1` 限定）を厳格に維持する。カンバン固有の JSON-RPC メソッド文字列は Pure-Wire 定数として保持し、`agent_kanban` 側の RPC ルート定義と自動テストで 1:1 一致を保証する。
- **`packages/agent_acp`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`）**:
  - 単一 `agent_os_daemon.exe` 構成（案 A）の Composition Root として `packages/agent_kanban` を参照し、既定起動時は `KanbanSystemService` をマウント、`--no-kanban` 指定時はマウントせずに `AcpServer` を起動する。`agent_acp/lib/src/server/` 内のカンバン専用 RPC ハンドラ群（`board_*_rpc_handlers.dart` 等）は `packages/agent_kanban` へ移設する。
  - `acp_cli_client.exe` は Pure-Wire JSON-RPC クライアントとして既存の `/kanban`・`/stack` コマンドおよび `--kanban-max-steps` に加え、`--no-kanban` の子デーモン転送に対応する。

---

## 3. 対象環境・技術前提

- **OS**: Windows 11 (64-bit) / PowerShell（`sys_exec` で Win32 Job Object FFI `kernel32.dll` を使用）
- **言語・ツールチェイン**: Dart SDK `^3.10.0`（`mise.toml` 指定 `3.14.1`）、Pub Workspaces（ルート `pubspec.yaml`）
- **VCS 基盤**: Jujutsu (`jj 0.46.0+` / 動作確認環境 `0.47.1`)
- **ビルド成果物**: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（`dart` / `mise` を `PATH` から除外した環境で単体起動可能であること）

---

## 4. 今回のスコープ（In-Scope）と省くもの（Out-of-Scope）

### 4.1 今回のスコープ（In-Scope）
1. 新規パッケージ `packages/agent_kanban` の創設と、ルート `pubspec.yaml` / `mise.toml` の 8 パッケージ対応。
2. コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）からのカンバン／積層タスク依存および固有概念の完全除去。
3. Ring 0 / Runtime への 4 つの純粋 OS プリミティブ（① `resourceScope` 付き Capability 照合、② Ring 1 `SystemService` 動的マウント＆`--no-kanban` 着脱境界、③ 汎用 Supervisor / Session Lifecycle フック境界、④ `JjDriver` の純粋 VCS 機構化）の実装。
4. カンバン＆積層タスク全機能（モデル・ストア・台帳・`StackedTaskManager`・本流統合・Finalizer・Plan Squash・タスク分解・チャット通知ブリッジ・6 syscall・19 RPC）の `packages/agent_kanban` への移設と、マウント時 100% 互換維持。
5. 純粋性自動検査（`E3-1`〜`E3-5` 更新＋コア層カンバン非依存検査 `E3-6` 追加）、パッケージ別テスト資産の再配置、3 AOT `.exe` ビルド＆クリーン `PATH` 検証、および現行ドキュメント（`docs/architect.md`, `docs/ref_*.md` 等）の更新。

### 4.2 今回省くもの（Out-of-Scope）
1. **別 `.exe` バイナリ分割・OS プロセス間 IPC デーモン化**（案 B は不採用。単一 `agent_os_daemon.exe` インプロセス Framekernel 分離とする）。
2. **カンバン機能自体の新規 UX・新規ワークフロー追加**（6 カラム仕様・職務分掌規則・`ao-dev-kanban` スキル運用フロー・Web UI 画面仕様の変更は行わない）。
3. **実行中のホットプラグ／ホットアンマウント**（カンバンサービスのマウント有無はデーモン／サーバー起動時に確定する方式とし、稼働中デーモンでの動的ロード／アンロードは対象外）。
4. **カンバン以外の既存コア機能の別パッケージ切り出し**（`SharedBoard` や `RetrospectiveRunner` 等のさらなる別パッケージ分離は今回の対象外とし、コア層内でクリーンに整理する）。
5. **非機能の追加数値目標（実行速度・メモリ消費量・バイナリサイズ等の新規ベンチマーク目標）の新設**、および外部商用 LLM API への実課金通信テスト。
