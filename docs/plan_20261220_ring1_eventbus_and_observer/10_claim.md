# 10. 当初の要望・背景・課題（10_claim.md）

- **プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`
- **プロセス区分**: `Full`（新規ワークスペースパッケージ `packages/agent_observer` 追加、`SystemEventBus`［Plane 3］契約追加、`ServiceHostCore` 拡張、`_fm_agent_os/observer/*` RPC および CLI 診断追加を伴うため）
- **参照ロードマップ**: [04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §1, §4（Step 3）、[docs/service_architect.md](../service_architect.md)
- **基準ソース版**: Git `HEAD` `cfbaba5`（Step 2 完了時点・9 パッケージ・コア 45 syscall）

---

## 1. 背景と当初の要望

### 1.1 利用者の依頼内容

Step 1（`agent_kanban` 完全移行＋Ring 0 汎用 IPC）および Step 2（`agent_shared_board` 分離＋狭小ファサード＋マルチサービス CLI プロファイル＋`E3-6` 相互 import ゼロ）が完了し、コア固定 syscall 45 種・9 パッケージ構成が確立された。

本プラン（**Step 3**）では、以下を達成することを目的とする（[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4）：

1. **軽量インプロセス `SystemEventBus`（Plane 3）の導入**:
   - サービス間およびコア〜サービス間を疎結合に繋ぐインプロセス Pub/Sub 機構 `SystemEventBus` を `packages/agent_runtime` に実装する。
   - **Ring 0（`packages/agent_kernel/`）を 1 行も変更せず**、コア（ターン完了・syscall 監査結果・LLM I/O および KV キャッシュ／ページング統計）と既存 Ring 1（`kanban` / `shared_board`）の主要イベントを配信する。
2. **最初の実購読者 `Observer` Ring 1 サービス（`exposureTier: hidden`・LLM ツール 0 件）の実装**:
   - LLM 向けツールを **0 件** とし、`SystemEventBus` 購読のみでセッション／ペルソナ／サービス別のトークン消費・KV キャッシュヒット率・`INVALID_ARGS` 率・同一ツール反復呼び出し兆候をリアルタイム集計する。
   - `_fm_agent_os/observer/*` RPC および `_fm_agent_os/status` / CLI 診断から参照でき、`--disable-service observer` で既存サービスに一切影響なく着脱できることを実証する。
3. **実 LLM での露出方式計測手順・知見定着と既定 Tier の検証**:
   - `Observer` と既存の `llm_io.jsonl` / `syscalls.jsonl` を用い、`direct` と `discoverable` の成功率・ReAct ステップ数・Segment 0 トークン・KV キャッシュヒット率を比較計測し、知見を `docs/cheatsheet/` に定着させて既定 Tier 設定を微調整する（利用者の実行環境に依存するため、決定論的自動検証と実機計測の境界を明確化する）。

---

## 2. 対象者・利用場面

| 対象者 | 主な利用場面 |
| :--- | :--- |
| **FM Agent OS 開発者** | Step 4（`Growth` 分離）以降でサービス間連携を直接参照ではなく `SystemEventBus` 購読で実装する。また `Observer` の集計値と JSONL 解析から `direct` / `discoverable` の露出判断を行う。 |
| **CLI / デーモン運用者** | `_fm_agent_os/status`、`_fm_agent_os/observer/*` RPC、および `acp_cli_client` 診断コマンドでセッション・ペルソナ・サービス別のトークン消費・キャッシュヒット率・エラー率・反復呼び出し兆候を把握し、必要に応じて `--disable-service observer` で着脱する。 |
| **Ring 2 / Ring 3 エージェント** | `Observer` は `hidden`（LLM ツール 0 件）のため、エージェント側の Segment 0 ツール定義・プロンプト・KV キャッシュには一切影響しない。 |

---

## 3. 当初の課題と不確実性（現行コード調査で判明した事実）

### 3.1 現行コードで確認済みの事実（基準 `cfbaba5`）

1. **Ring 0（`packages/agent_kernel/`）無変更での syscall 監査・KV キャッシュ統計イベント配信が可能**:
   - `packages/agent_kernel/lib/src/audit_logger.dart` の `AuditLogger` は抽象 `AuditLogSink` を注入される設計であり、`packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`（L89-L95）で `sink: FileAuditLogSink(workspaceHostRoot: stateRootDir)` を渡して構築されている。
   - したがって、`agent_runtime` 側に既存の `AuditLogSink` をラップ（tee）するデコレータを配置することで、`syscalls.jsonl`（`serviceId`, `serviceCommand`, `invokedViaAlias`, `decision`, `ok`, `errorReason`, `durationMs` 等）と `llm_io.jsonl`（`promptTokens`, `completionTokens`, `totalTokens`, `cachedTokens`, `cacheHitRate`, `evictedPagesInStep`, `residentCleanPages`, `evictedCleanPages`, `stalePagesCount`, `swappedDirtyPagesInStep`, `cacheMissWarning` 等）を **Ring 0 差分 0 行・コア固定 45 syscall 維持** のまま `SystemEventBus` へ配信できる。
2. **ターン完了イベントの既存フック**:
   - `packages/agent_runtime/lib/src/process_runner.dart` には既に `onTurnCompleted` コールバック（L36, L81）が存在し、`kernel_bootstrap.dart`（L602）で配線されている。このフック経由でターン完了イベントを `SystemEventBus` へ発行できる。
3. **既存 Ring 1 サービスのイベント発生元**:
   - `packages/agent_kanban/lib/src/ledger/board_events.dart` に `BoardEvent` / `BoardEventKind`（17 種）が定義され、`kanban_system_service.dart`（L480 `_forwardBoardEvent`）で永続化完了＋`_cardMutex` 解放後に購読・転送されている。
   - `packages/agent_shared_board/lib/src/coordinator/shared_board_coordinator.dart` に `SharedBoardEvent` / `SharedBoardEventKind`（5 種: `boardCreated`, `boardUpdated`, `boardCleared`, `boardActivated`, `boardDeleted`）が定義され、`shared_board_system_service.dart`（L140 `_emitEvent`）で永続化完了＋`_boardMutex` 解放後に送出されている。
4. **`ServiceHostCore`・`ServiceProfileResolver`・`status` RPC・`stage3_architecture_and_purity_test.dart` の現状**:
   - `packages/agent_runtime/lib/src/services/system_service.dart` の `ServiceHostCore`（L157-L165）は現在 5 メンバー（`clock`, `isDisposed`, `activeWorkspaceCwd`, `activeAgentHomeDir`, `sendNotification`）であり、`eventBus` を持たない。
   - `packages/agent_acp/lib/src/server/service_profile_resolver.dart` の `ServiceProfile.full` は `<String>{'kanban', 'shared_board'}`、`kKnownBuiltinServiceIds` は `<String>{'kanban', 'shared_board'}` である。
   - `packages/agent_acp/lib/src/server/session_process_rpc_handlers.dart`（L32-L42, L99-L105）は `service.contributeStatus()` の戻り値を `_fm_agent_os/status` トップレベルへ展開する。サービス間キー衝突を防ぐため、`Observer` は `serviceStatus` 等の明確な名前空間で状態を寄与するのが安全である（`03_ring1_inprocess_design_and_operations.md` §6.5）。
   - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-1` は 9 パッケージ、`E3-6` は `agent_kanban` / `agent_shared_board` のコア非依存と相互 import 0 件、`E3-7` は `KanbanSystemService` / `SharedBoardSystemService` の Manifest 契約・JSON ラウンドトリップを検証している。
5. **パッケージ配置方針**:
   - `03_ring1_inprocess_design_and_operations.md` §5.4 および `docs/service_architect.md` §10 の標準プレイブックに従い、`Observer` は独立パッケージ **`packages/agent_observer`**（10 パッケージ構成）として配置する。

### 3.2 留意すべき制約・境界

- **Ring 0（`packages/agent_kernel/`）差分 0 行の厳守**: Step 2 に引き続き、コア 45 syscall を不変に保つ。
- **実 LLM 計測の環境依存性**: ローカル Ollama（12B〜27B）やクラウド LLM API の起動状態・認証有無は実行環境に依存するため、CI 必須の自動確認（`E1`）と、実機環境での比較計測（`E2` / 環境不在時は理由・代替確認・残リスクを明記した `EX`）を明確に区別する。実測データなしで既存の `kanban_*` / `shared_board_*` の Tier 既定値を根拠なく変更しない。
- **Out of Scope の維持**: Web Workbench の大規模ダッシュボード UI、ツール呼び出しへの自動介入（`ToolAssist`）、`Growth` / `BackgroundJobScheduler` 分離（Step 4）は本プランでは扱わない。

---

## 4. 未決事項・仮説

- 目的・範囲・期待結果・維持条件を変える矛盾や曖昧さ（**未決 B**）は**なし**。
- `SystemEventBus` の具体的なクラス構成・トピック一覧・`AuditLogSink` ラッパー配線・`Observer` の内部集計アルゴリズム・反復呼び出し兆候の検出基準・`_fm_agent_os/observer/*` RPC の正確なメソッド名／レスポンス形式・`acp_cli_client` 診断サブコマンド形式は、次工程の `fm-dev-architect`（`40_specification.md`）で設計確定する。
