# Ring1 Service 制作ステップ計画（`fm-dev-plan` 1 回サイズ別ロードマップ）

[01_kanban_service_review.md](01_kanban_service_review.md)・[02_ring1_service_architect.md](02_ring1_service_architect.md)・[03_ring1_inprocess_design_and_operations.md](03_ring1_inprocess_design_and_operations.md) の検討結果に基づき、Ring1 Service アーキテクチャの設計・施工を **`fm-dev-plan` 1 回（1 プラン作成〜実装〜独立 Acceptance 完了）で無理なく確実に完走できる粒度** に区切った制作ステップを定義する。

---

## 1. 全体方針とプラン分割の原則

### 1.1 全ステップ共通の前提条件

- **1-exe（現行 3 バイナリ）構成の厳守**:
  - サービスごとの別 `.exe` 分割や外部デーモン化は行わない。`build/agent_os_daemon.exe`・`build/acp_cli_client.exe`・`build/acp_kanban_app.exe` の単体配布・起動形態を終始維持し、Dart Pub Workspaces のパッケージ DAG と Ring0 `SyscallGate` で内部境界を強制する。
- **1 プラン = 1 つの明確なアーキテクチャ到達点**:
  - 「通信・呼び出し機構の刷新」と「複数パッケージを跨ぐ既存機能の引っ越し」を同一プランに混ぜない（変更爆発半径を抑え、回帰時の切り分けを容易にする）。
  - 1 回の `Full` プランあたり **3〜4 Wave・6〜8 WP 前後** を上限目安とし、各ステップ完了時点で必ず `mise run build`（3 `.exe` 再ビルド）と `mise run check`（全パッケージ静的解析・全テスト）および As-Built ドキュメントが完全に閉じた状態にする。
- **Kanban 移行は第 1 回（Step 1）で正規名移行まで一気に完結させる（案 A 採用）**:
  - `agent_kanban` を 2 度触る手戻りを避けるため、Step 1 の中で内部 IPC 化だけでなく Segment 0 の正規ツール名（`kanban_*`）への切り替え、旧 `sys_*` 名の `legacyAliases` 透過互換、内蔵プロンプトおよび `ao-dev-kanban` スキルの更新まで完結させる。

### 1.2 全体ロードマップ俯瞰図

```mermaid
flowchart LR
    S1["Step 1 (今回 / Full)<br/>Ring1 汎用 IPC 基盤<br/>＋ Kanban 完全移行"]
    S2["Step 2 (第2回 / Full)<br/>SharedBoard Ring1 分離<br/>＋ CLI プロファイル運用"]
    S3["Step 3 (第3回 / Light〜Full)<br/>SystemEventBus 導入<br/>＋ Observer ＆ LLM 露出計測"]
    S4["Step 4 (第4回 / Full)<br/>Growth (自律成長) 分離<br/>＋ バックグラウンド Job 汎用化"]
    S5["Step 5+ (任意拡張 / 各1回)<br/>ToolAssist / Conference /<br/>Verification 等"]

    S1 --> S2 --> S3 --> S4 --> S5
```

| ステップ | 想定区分・規模目安 | 主な変更対象パッケージ | コア固定 syscall 数の推移 |
|---|---|---|---|
| **Step 1（今回）** | `Full`（3〜4 Wave / 6〜8 WP） | `agent_kernel`, `agent_runtime`, `agent_kanban`, `agent_acp`, `misc/skills` | 45 → **48**（`sys_service_*` 3 種追加・Kanban 寄与 0 化） |
| **Step 2（次回）** | `Full`（3〜4 Wave / 6〜8 WP） | 新規 `agent_shared_board` ＋ コア・ACP・Workbench 配線整理 | 48 → **45**（`sys_shared_board_*` 3 種が Ring1 へ移動し確定） |
| **Step 3（第 3 回）** | `Light`〜中規模 `Full`（2〜3 Wave / 4〜6 WP） | `agent_runtime`（EventBus）, 新規 `observer`（または builtin）, `agent_acp` | **45**（Ring0 無変更・LLM ツール追加 0 件） |
| **Step 4（第 4 回）** | `Full`（3〜4 Wave / 6〜8 WP） | 新規 `agent_growth`, `agent_runtime`, `agent_kanban`（学習イベント化）, `agent_acp` | **45**（Ring0 無変更） |
| **Step 5 以降** | テーマ別 1 回完結（`Light` / `Full`） | 各新規サービスパッケージ ＋ Composition Root 登録のみ | **45**（Ring0 無変更） |

---

## 2. Step 1（今回）：Ring1 Service 汎用 IPC 基盤と `agent_kanban` の完全移行

- **目的**: 「機能の分離」に続く **「呼び出し規約の分離（Plane 1: Service Call）」** を完成させ、`agent_kanban` の全 7 操作を単一 Manifest 契約＋正規ツール名（案 A）へ完全移行する。
- **プラン区分・想定ディレクトリ例**: `Full` / `docs/plan_20261220_ring1_service_ipc/`

### 2.1 やること（In Scope）

1. **Ring0（`agent_kernel`）の汎用 Service Call ゲート対応**
   - 個別サービス・LLM・ACP に一切依存しない最小解決インターフェース（`ServiceCommandResolver` / `ResolvedServiceCommand`）を `agent_kernel` に定義する。
   - 固定 3 syscall（`sys_service_list`, `sys_service_describe`, `sys_service_call`）を導入する。
   - [SyscallGate](../../packages/agent_kernel/lib/src/syscall_gate.dart) / [SyscallPolicyPipeline](../../packages/agent_kernel/lib/src/syscall_policy_pipeline.dart) で以下 5 つの Ring0 不変条件を強制する：
     1. **スコープ自動強制**: 解決されたコマンドの `requiredScope` を Ring0 側で機械的に `'svc:$serviceId'` へ固定する（アンビエント `/workspace` 権限や他サービスへの越権を構造的に防止）。
     2. **Stage 1 宛先確定と Stage 3 Hook Target Lock**: Stage 1 で `(service, command)` を確定し、Stage 3 の `HookModifyArgs` による `service` / `command` 書き換えを拒否する（書き換えは内側 `args` のみ許可し再検証する）。
     3. **`allow_always` 署名名前空間**: [ApprovalGate](../../packages/agent_kernel/lib/src/approval_gate.dart) の永続承認署名を `'svc:$serviceId:$command:...'` に正規化し、サービス間・コマンド間の承認流用を防ぐ。
     4. **`sys_request_approval` の共通宛先解決**: 事前承認チケット発行でも同一の宛先解決・別名正規化を通し、本実行と 1:1 で一致させる。
     5. **監査ログの構造化帰属**: [SyscallAuditRecord](../../packages/agent_kernel/lib/src/audit_logger.dart)（`syscalls.jsonl`）に `serviceId` / `serviceCommand`（および別名経由時の `invokedViaAlias`）を記録する。
2. **Service Manifest・Registry・LLM Tool 変換基盤（`agent_runtime` / `agent_acp`）**
   - `ServiceManifest` / `ServiceCommandSpec` を定義し、コマンドごとの説明・入力スキーマ・使用例・`effect`・`requiredRight`・`exposureTier`（`direct` / `discoverable` / `hidden`）・公開条件・`opensPassGateOnMutation`・`applyIoCap`・`legacyAliases`・ACP 表示記述子・ハンドラを **1 箇所の宣言** に集約する。
   - `ServiceRegistry` を実装し、0〜N 件のサービス登録、ID／コマンド／昇格ツール名／`legacyAliases`／排他プレフィックス衝突の **起動時 Fail-Fast 拒否**、`serviceId` 昇順での決定論的 Segment 0 合成を提供する。
   - [ProcessRunner](../../packages/agent_runtime/lib/src/process_runner.dart) の `SyscallGate.invoke` 直前に `ToolCallNormalizer` を置き、`direct` 昇格ツール（`<serviceId>_<command>`）および `legacyAliases` を 1 回だけ `sys_service_call` 要求へ変換する（Gate の二重通過・Quota 二重消費なし）。
   - `sys_service_list` / `sys_service_describe` は Segment 2（ツール結果）としてのみ返し、**実行中セッションの Segment 0 ツール定義を一切書き換えない**（Prefix KV キャッシュ保護）。
   - [LeadingPassStreamGate](../../packages/agent_runtime/lib/src/runner/leading_pass_stream_gate.dart) を `(toolName, args)` 述語へ拡張し、`sys_service_call` でも参照（`[PASS]` 抑制維持）と更新（抑制解除）をストリーム段階で正確に判別する。
   - [AcpEventMapper](../../packages/agent_acp/lib/src/acp_event_mapper.dart) を `(serviceId, command)` 対応に拡張し、汎用呼び出し・`direct` ツール・`legacyAliases` のいずれから呼ばれても同一のタイトル・結果表示を行う。
   - [AcpBootstrapWiring](../../packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart) のマーカー有無ヒューリスティック（`alreadyApplied`）を明示的な `appliedServiceIds` に置き換え、`resolveSessionPolicy` 等の暗黙先勝ちシャドーイングを競合検出へ改める。
3. **`agent_kanban` 全 7 操作の新契約移行・正規名切替（案 A 完結）**
   - [KanbanSystemService](../../packages/agent_kanban/lib/src/kanban_system_service.dart) の全 7 操作を `ServiceManifest(serviceId: 'kanban')` へ移行し、`_withKanbanScope()` および重複していたカタログ／スキーマ／表示配線を撤去する。
   - 正規の `direct` ツール名を `kanban_*`（`kanban_board_list`, `kanban_board_get`, `kanban_board_update`, `kanban_board_transition`, `kanban_dispatch_card`, `kanban_task_stack`；低頻度の `board_reorder` は `discoverable` 実証対象または `kanban_board_reorder` として計画時に既存テスト整合を確認して確定）へ切り替え、旧 `sys_board_*` / `sys_dispatch_card` / `sys_task_stack` はすべて `legacyAliases` として透過受理する（Segment 0 への新旧重複露出は行わない）。
   - `KanbanPrompts`・[misc/skills/ao-dev-kanban/](../../misc/skills/ao-dev-kanban/SKILL.md)（および `.agent_os/skills/ao-dev-kanban/` 同期箇所）を新正規名へ更新する。
   - `--no-kanban` 起動、`acp_cli_client context inspect`（マウント済みサービスと Tier 別コマンド数の表示追加）、`_fm_agent_os/status`、既存の CLI `/kanban`・Web Workbench RPC（`board_*` 15 種・`stack_*` 5 種・`board_event`）の 100% 互換を維持する。
4. **汎用性のテスト実証・純粋性ガード・AOT 検証・As-Built 文書同期**
   - 本番サービスは `kanban` 1 件のまま、**テスト専用の軽量モックサービス 2 種**（① `kanban` と同名コマンドを持つ別サービス、② コマンド 0 件の `hidden` 専用サービス）を用い、0 件／単体／複数同時マウント時の権限・承認・監査分離を実証する。
   - `stage3_architecture_and_purity_test.dart` に Manifest 契約検査（JSON ラウンドトリップ可能性、`read` 操作の属性整合等）を追加する。
   - `mise run build`（3 `.exe` AOT 再ビルド）＋ `mise run check` 全通過を確認し、`docs/{architect,ref_kernel,ref_cli,ref_app}.md` を As-Built 更新する。

### 2.2 やらないこと（Out of Scope）

- `SharedBoard`（`sys_shared_board_*`）のコアからの分離・新規パッケージ化（→ **Step 2**）
- `SystemEventBus`（Plane 3）の導入および `BoardLearningHooks` と `BackgroundJobScheduler` の疎結合化（→ **Step 3 / Step 4**）
- `SystemServiceHost` インターフェースの全面ファサード分割（→ **Step 2** で 2 本番サービスが揃った時点で実施）
- CLI の `--profile` / `--enable-service` / `--disable-service` フラグ追加（→ **Step 2**。Step 1 では `--no-kanban` と `AcpServerConfig.services` を維持）
- `Observer`・`Growth` 等の新規 Ring1 サービス実装（→ **Step 3 / Step 4**）

### 2.3 Step 1 の完了確認（Step 2 への引き継ぎ条件）

- Kanban に新しいコマンドを 1 つ足すとき、`packages/agent_kanban` 内の Manifest・ハンドラ・テスト以外のパッケージを 1 行も変更せずに発見・実行・権限検査・承認・表示・監査まで動くこと。
- `--no-kanban` の有無にかかわらず Ring0 コアシステムコール一覧が同一（48 種）であること。

---

## 3. Step 2（第 2 回）：`SharedBoard` の Ring1 分離とマルチサービス CLI 運用

- **目的**: Step 1 で構築した基盤に **2 つ目の本番サービス（`shared_board`）** を載せ、「Ring0 を一切変更せずに本番サービスを増やせること」を実証するとともに、複数サービス時代の 1-exe CLI 起動プロファイルを整える。
- **プラン区分・想定ディレクトリ例**: `Full` / `docs/plan_YYYYMMDD_ring1_shared_board/`

### 3.1 やること（In Scope）

1. **`packages/agent_shared_board` パッケージ新設とコアからの完全分離（9 パッケージ化）**
   - 現在コア側に残っている共有ボード実装（`SharedBoardDocument`, `SharedBoardStore`, `SharedBoardCoordinator`, `sys_shared_board_list/read/write`, `SharedBoardRpcHandlers`）を新規 Ring1 パッケージ `packages/agent_shared_board` の `ServiceManifest(serviceId: 'shared_board')` へ移設する。
   - `agent_runtime` のコア `SyscallCatalog` から `sys_shared_board_*` 3 種を撤去する（**コア固定 syscall 数が 48 → 45 に確定**し、以後サービスが増えても 45 のまま不変となる）。
   - 正規 `direct` 名を `shared_board_list` / `shared_board_read` / `shared_board_write` とし、旧 `sys_shared_board_*` を `legacyAliases` で透過受理する。
   - `<bot_home>/shared_boards/<boardId>.md` の永続互換、VFS Read-Only 保護宣言、CLI `/board`、Pure-Wire `agent_workbench` の共有ボード UI 互換を 100% 維持する。
2. **2 本番サービスの実態に基づく `SystemServiceHost` の狭小ファサード整理**
   - 重量級の `agent_kanban` と軽量級の `agent_shared_board` の 2 実例を見比べ、`SystemServiceHost` を役割別の狭小ファサード（`ServiceHostCore` / `ServiceHostWorkspace` / `ServiceHostRuntime` 等）へ分割し、軽量サービスへの過剰な内部参照露出をなくす。
3. **1-exe 起動プロファイル（`--profile` / `--enable-service` / `--disable-service`）の導入**
   - `agent_os_daemon` に `--profile <full|coding|core>` および `--enable-service <id>` / `--disable-service <id>` を追加する（`--no-kanban` は `--disable-service kanban` の互換エイリアスとして維持）。
   - 「両方なし（`core`）／Kanban のみ／SharedBoard のみ／両方あり（`full`）」の **4 構成マトリクス** を 1-exe で自動テストする。
   - `acp_cli_client context inspect` にサービス別の Segment 0 推定トークン消費量表示を追加する。
4. **Ring1 相互非依存の自動検査（`E3-6` 拡張）**
   - 「コア 5 パッケージ → 全 Ring1 パッケージ非依存」に加え、**「Ring1 パッケージ同士（`agent_kanban` ⇄ `agent_shared_board`）の相互 import ゼロ」** を `mise run check` で常時強制する。

### 3.2 やらないこと（Out of Scope）

- Ring0 `agent_kernel` への機能追加・syscall 追加（**Ring0 変更ゼロで完走すること自体が Step 2 の検証目標**）
- 共有ボード自体の機能拡張（外部 Wiki バックエンド差し替え等）
- `SystemEventBus`（Plane 3）や `Observer` / `Growth` の実装（→ **Step 3 / Step 4**）

### 3.3 Step 2 の完了確認（Step 3 への引き継ぎ条件）

- `packages/agent_kernel/` の差分が **0 行** のまま `agent_shared_board` の分離と 4 構成マトリクス動作が完了していること。
- 9 パッケージ構成で 3 `.exe` の AOT ビルドと全テストが通過していること。

---

## 4. Step 3（第 3 回）：`SystemEventBus`（Plane 3）導入と `Observer`・LLM 露出チューニング

- **目的**: サービス間を疎結合に繋ぐ **インプロセス `SystemEventBus`（Plane 3）** を導入し、最初の実購読者として **「LLM ツールを 1 つも公開しない監視専用 Ring1 サービス `Observer`」** を実装する。あわせて実モデル計測に基づき `direct` / `discoverable` の露出バランスを最適化する。
- **プラン区分・想定ディレクトリ例**: `Light` または中規模 `Full` / `docs/plan_YYYYMMDD_ring1_eventbus_and_observer/`

### 4.1 やること（In Scope）

1. **軽量インプロセス `SystemEventBus`（Plane 3）の実装**
   - `agent_runtime` に JSON 互換エンベロープ・トピック所有権強制（`<serviceId>.*` は当該サービスのみ、`kernel.*` はコアのみ発行可）・購読者ごとの例外隔離・`dispose()` 時自動解除を備えた `SystemEventBus` を実装する。
   - コア（ターン完了・syscall 監査結果・KV キャッシュ／ページング統計）および `kanban` / `shared_board` の主要イベントを `SystemEventBus` へ配信する。
2. **`Observer` Ring1 サービス（`exposureTier: hidden`）の実装**
   - LLM 向けツールを **0 件** とし、`SystemEventBus` 購読のみでセッション／ペルソナ／サービス別のトークン消費・キャッシュヒット率・`INVALID_ARGS` 率・同一ツール反復呼び出し兆候をリアルタイム集計する。
   - `_fm_agent_os/observer/*` RPC および `_fm_agent_os/status` / CLI 診断から参照でき、`--disable-service observer` で既存サービスに一切影響なく着脱できることを確認する。
3. **実 LLM（ローカル Ollama 12B〜27B ＆ クラウドモデル）での露出方式計測と既定値確定**
   - `Observer` と `llm_io.jsonl` / `syscalls.jsonl` を用い、`direct` と `discoverable` の成功率・ReAct ステップ数・Segment 0 トークン・KV キャッシュヒット率を比較計測し、知見を `docs/cheatsheet/` に定着させて既定 Tier 設定を微調整する。

### 4.2 やらないこと（Out of Scope）

- Web Workbench 上の大規模な新規ダッシュボード UI 構築（まずは RPC・CLI 診断・ステータス出力に絞り、Web UI 視覚化が必要なら別プランに切り出す）
- エージェントのツール呼び出しへの自動介入・書き換え（`ToolAssist` は観測が固まった Step 5 以降で扱う）
- `Growth` / `BackgroundJobScheduler` の分離（→ **Step 4**）

### 4.3 Step 3 の完了確認（Step 4 への引き継ぎ条件）

- `kanban` や `shared_board` が `observer` の存在を一切知らない（import ゼロ）状態で、`observer` のマウント有無だけを切り替えられること。

---

## 5. Step 4（第 4 回）：`Growth`（自律成長）の Ring1 分離とバックグラウンド Job 汎用化

- **目的**: 現在コアランタイムと密結合している **自律成長・事後内省（`RetrospectiveRunner` 等）** を Ring1 `growth` サービスへ分離し、同時に `BackgroundJobScheduler` の成長専用ハードコードを解消する。
- **プラン区分・想定ディレクトリ例**: `Full` / `docs/plan_YYYYMMDD_ring1_growth_and_jobs/`

### 5.1 やること（In Scope）

1. **`Growth` の Ring1 サービス化（`packages/agent_growth`）**
   - 作業軌跡蒸留（`TrajectoryDistiller`）、隔離 `ws-retro-*` 上の事後内省（`RetrospectiveRunner`）、スキル生成・成熟度評価・`growth_revert`・`_fm_agent_os/growth_*` RPC を Ring1 `growth` サービスへ移設する。
   - `Kanban` の `BoardLearningHooks` が `BackgroundJobScheduler` を直接呼んでいた結合を廃止し、Step 3 の `SystemEventBus`（カード完了・ターン完了イベント）購読による完全疎結合へ切り替える。
   - `--profile coding` や `--disable-service growth` により、**「バックグラウンド内省・裏側の LLM 推論を一切動かさない軽量エージェント構成」** を 1-exe のまま選択できるようにする。
2. **永続バックグラウンドジョブ実行ポートの汎用化**
   - 現行 `BackgroundJobKind`（3 種固定 enum）を汎用ジョブ記述子へ改め、永続キュー・起動時クラッシュ復旧・スコープ単位直列化・アイドル遅延トリガを任意の Ring1 サービスから利用できる共通基盤に整理する。

### 5.2 やらないこと（Out of Scope）

- 内省プロンプトやスキル学習アルゴリズム自体の刷新（既存の内省・`CapRight.skillGrow` 隔離・`conflict_pending` 安全保留・`growth_revert` 仕様を 100% 維持したまま分離することに専念する）
- 定期ニュース収集や外部 CI 連動などの新規スケジュールタスク実装（分離完了後に別プランで追加可能）

### 5.3 Step 4 の完了確認

- `core` / `coding` / `full` の各プロファイルで、1 本の `agent_os_daemon.exe` から「純粋コーディング」「協調ボード付き」「自律成長フル機能」をクリーンに切り替えられること。

---

## 6. Step 5 以降：任意の機能拡張トラック（順不同・各 `fm-dev-plan` 1 回完結）

Step 1〜4 の完了により、**コアの純粋化と既存大型機能の Ring1 整理はすべて完了**する。以降は必要になったタイミングで、興味や実運用課題に合わせて任意のテーマを **1 テーマ ＝ `fm-dev-plan` 1 回分** として独立に追加できる。

| 候補テーマ | 想定区分 | やること（1 プラン分） | やらないこと |
|---|---|---|---|
| **Option 5A: `ToolAssist`**（ローカル LLM 補助） | `Light`〜`Full` | `edit_block` 不一致や引数スキーマ失敗時の差分ヒント・修正候補提示サービス（モデルの弱さを OS サービスで補完）。権限・承認は通常 Gate を厳守。 | 権限・承認のバイパス、失敗の勝手な成功偽装 |
| **Option 5B: `Conference`**（グループチャット高度化） | `Full` | `GroupChatOrchestrator` を Ring1 サービス化し、Round Robin / Moderator / Design Review 等の議論進行プロトコルを交換可能にする。 | チャット UI 全面刷新（まずは進行エンジン分離とモード選択に集中） |
| **Option 5C: `Verification`**（独立自動検証） | `Light`〜`Full` | 実装完了イベントや要求を受け、作業者とは別の隔離 `jj workspace` でビルド・静的解析・テスト・別モデルレビューを実行して合否を返すサービス。 | 人間承認が必要な本流確定の勝手な自動承認 |

---

## 7. 次アクション（Step 1 の `fm-dev-plan` 開始にあたって）

今回の着手対象は **§2「Step 1：Ring1 Service 汎用 IPC 基盤と `agent_kanban` の完全移行（`Full` 区分・案 A）」** とする。

`fm-dev-plan` 実行時は、本ディレクトリの 4 文書（[01](01_kanban_service_review.md), [02](02_ring1_service_architect.md), [03](03_ring1_inprocess_design_and_operations.md), [04](04_ring1_development_steps.md)）を入力原案として参照し、§2.1（In Scope）と §2.2（Out of Scope）の境界を維持したまま `10_claim.md` 〜 `60_review_packet.md`・`90_status.md` の計画策定へ進む。
