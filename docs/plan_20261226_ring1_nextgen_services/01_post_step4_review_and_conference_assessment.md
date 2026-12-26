# Step 1〜4 完了後の現在地棚卸しと `GroupChatOrchestrator` Ring 1 化の評価

- **作成日**: `2026-12-26`
- **前提ベースライン**: [docs/service_architect.md](../service_architect.md)・[docs/architect.md](../architect.md)（Step 1〜4 実装完了・11 パッケージ構成・コア固定 **45 syscall**・Ring 0 差分 0 行実証済み）
- **位置づけ**: [docs/plan_20261220_ring1_service_architect/](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) の Step 1〜4 完走を踏まえ、次世代（Generation 2）の Ring 1 System Service 群を構想するための設計レビュー＆判断メモ。

---

## 1. Step 1〜4 完走によって「手に入った武器」の再確認

当初 `plan_20261220_ring1_service_architect` を策定した時点では、Step 5 以降の候補は「もし汎用 IPC やイベントバスができたら」という仮定の上で挙げられていました。Step 4 まで実装が完了した現在、`fm-agent-kernel`（束石）には以下の**実証済みの OS 基盤（Mechanism）**が揃っています。

| 基盤要素 | Step 1〜4 で確立された到達点 | 次世代サービス構想への示唆 |
| :--- | :--- | :--- |
| **Plane 1: 汎用 IPC と単一 Manifest** | `sys_service_{list,describe,call}` 固定 3 種＋Ring 0 の 5 不変条件（`'svc:<id>'` 自動強制・Target Lock・承認署名隔離・構造化監査） | Ring 0（`agent_kernel`）を **1 行も触らずに** 新しいドメイン機能・権限スコープを増設できる。 |
| **3 段階 Exposure Tier の実測知見** | `local-ollama/gemma4:12b` 実測（[ring1_tool_exposure_benchmarks.md](../cheatsheet/ring1_tool_exposure_benchmarks.md)）により、`hidden` は **Segment 0 増分 `0 tok`**、`discoverable` は低頻度操作の圧縮、`direct` は高頻度操作のステップ削減（`2.08x〜2.88x` 高速）に有効と判明 | **「LLM にツールを 1 つも見せずに裏側で価値を出す `hidden` サービス」** はコンテキスト窓も KV Prefix Cache も一切圧迫せず何個でも載せられる。 |
| **Plane 3: `SystemEventBus`** | `ScopedEventBus` による `<serviceId>.*` 所有権強制・JSON 互換ディープコピー・購読者例外隔離。`kernel.syscall.audited` / `kernel.llm.io` / `kernel.turn.completed` / `kernel.session.*` / `kanban.*` / `shared_board.*` が常時流通 | 他サービスやコアに import 依存を作らず、監査・推論・状態遷移に反応するリアクティブサービスを構築できる。 |
| **Plane 4: `BackgroundJobEngine` v2** | `ScopedBackgroundJobPort` によるサービス別永続ジョブキュー・起動時クラッシュ復旧フック・スコープ単位 FIFO 直列化・Clock DI アイドル遅延タイマー・`workspace_switch` 事前保護 | Step 4 で「ジョブ実行の機構」がコアランタイムに整ったため、**非同期処理・定期実行・バックグラウンド索引更新**を極めて低い実装コストで安全に載せられる。 |
| **4 狭小ファサード＋`E3-6` 自動検査** | `ServiceHost{Core,Workspace,Runtime,Extensions}` による最小権限注入と、Ring 1 パッケージ間の相互 import ゼロ自動検査 | サービスが増えても 1-exe 内部がスパゲッティ化せず、`--profile` / `--enable-service` / `--disable-service` でクリーンに着脱できる。 |

---

## 2. コア（`agent_runtime` / `agent_acp`）残存機能の棚卸し

「既存機能で Ring 1 化すべきものは他にないか？」を明確にするため、Step 4 完了後の `agent_runtime` / `agent_acp` に残っている主要コンポーネントを仕分けます。

| 現在のコア残存コンポーネント | 配置判定 | 理由 |
| :--- | :---: | :--- |
| `ProcessRunner` / `LeadAgent` / `SubAgentWorker` / `IsolateWorkerHost` | **コア維持** | Ring 2/3 プロセス実行・親子 IPC・Supervisor の基本機構そのもの。 |
| `MemoryTurnRecorder` / `SessionContextCompiler` / `SessionSnapshotMapper` | **コア維持** | 全エージェント共通の 3 セグメント仮想記憶・Clean/Dirty ページング配線。 |
| `ActorSessionManager` / `ProcessSignalDispatcher` | **コア維持** | マルチアクター常駐・プリエンプション・`SIGSTOP`/`SIGCONT` 制御の基本機構。 |
| `PersonaDirectoryRouter` / `PersonaManagementService` / `PersonaConsultRunner` (`sys_ask_persona`) | **コア維持** | Bot Mode における「プロセス実行主体（UID / User Account 相当）」の基底アイデンティティ管理であり、`kanban`・`growth`・グループチャットのすべてが前提とする共通土台。 |
| `TrajectoryCollectorHook` / `SkillUsageTrackerHook` | **コア維持** | 実行中はメモリ集計のみを行い `kernel.turn.completed` / `kernel.session.*` イベントへ事実を流す軽量センサー（ハードウェアパフォーマンスカウンタ相当）。 |
| **`GroupChatOrchestrator`**（1,058 行）＋ `group_chat_send/cancel` RPC | **Ring 1 化有力候補 (`agent_conference`)** | `U-01`（`@mention` 連鎖＋ラウンドロビン `[PASS]` 確認）という**特定の議論進行ポリシー**を実装しており、Mechanism ではなく明確に Policy / Service の領域。 |
| **`McpStdioClient` の直接露出**（`sys_mcp_list_tools` / `sys_mcp_call`） | **ドライバは維持＋上位ブローカの Ring 1 化候補 (`agent_mcp_hub`)** | 低レベル `stdio` 通信は `agent_drivers` の責務だが、多数の外部 MCP サーバーのライフサイクル管理・ツール検疫・Segment 0 肥大化防止（Progressive Disclosure）は Ring 1 ブローカサービスにすると劇的に使いやすくなる。 |

結論として、**「もともとコアに入っていた大型の業務・協調ドメイン機能」のうち、未分離で残っている最後の 1 ピースがまさに `GroupChatOrchestrator`** です。

---

## 3. `GroupChatOrchestrator` は Ring 1 化すべきか？（詳細評価）

ユーザーの「既存機能の Ring 1 化なのでやっておいた方が良さそうだなあと悩んでいる」という点について、現行コードを精査した上での結論は以下の通りです。

### 3.1 結論：**「単なるコード引っ越し」ではなく「議論プロトコル基盤（`agent_conference`）への昇華」として実施する価値が非常に高い**

もし目的が「`GroupChatOrchestrator` のファイルを別パッケージへ移動するだけ」であれば、優先度は中程度に留まります。理由は以下の 2 点です。
1. グループチャット自体は LLM 向け専用ツールを持たないため、アンマウントしても Segment 0 トークン削減効果は `0 tok` である。
2. 既存 UI（`agent_workbench`）および CLI（`acp_cli_client`）とのワイヤ互換を保つため、1:1 チャットと共有している RPC の境界整理が必要になる。

しかし、以下の **3 つの価値** を踏まえると、次世代 Ring 1 の有力テーマとして実施する意義は極めて大きいです。

1. **`agent_runtime` の完全純化（最後の Policy 撤去）**:
   - 現在、`workspace_rpc_handlers.dart` の Bot Home デタッチ検査では、全 Ring 1 サービスの `service.hasActiveBotHomeJobs(...)` ループの直後に **`host.groupChatOrchestrator.isDiscussionActive(previousHome)` だけが個別ハードコード**で残っています。
   - また、`agent_runtime` 内に 1,058 行の会議進行ステートマシンと日本語システム通知文言、`AgentPrompts.buildGroupMentionTurnPrompt` 等が残っています。これを分離すると、`agent_runtime` は完全に「単一アクター／プロセスの実行ランタイム」へと純化されます。
2. **議論プロトコル（会議の進め方）の交換可能化**:
   - 現行の `U-01`（`@mention` ＋ ラウンドロビン `[PASS]`）は雑談や自由議論には優れていますが、**「最初に発言したペルソナの意見に後続ペルソナが引きずられる（同調バイアス／アンカリング）」** というマルチエージェント特有の弱点があります。
   - Ring 1 `agent_conference` として切り出し、既定を `hybrid_u01`（100% 既存互換）としつつ、**`delphi`（他者の回答を見せずに並列独立回答→集約）** や **`structured_review`（設計→実装→QA の順序固定レビュー）**、**`debate`（賛成／反対／裁定）** を選べるようにすると、Bot チームの知能品質が一段上がります。
3. **エージェント自身からの「小会議招集」(`conference_convene`) への発展**:
   - 現在は人間が UI/CLI から `group_chat_send` を叩いたときしか複数ペルソナ議論が起きません。
   - Ring 1 サービス化すれば、`discoverable` コマンド `conference_convene(topic, participants, protocol: "delphi")` を公開でき、たとえばカンバンカード実装中の `LeadAgent` が設計分岐で迷った際、**1:1 の `sys_ask_persona` ではなく 2〜3 人の専門ペルソナによる短期合議（Read-Only・ミニ予算上限付き）を招集して結論を得る**といった Agent OS らしい協調が可能になります。

### 3.2 現行コードから判明した分離時の技術ポイント（3 箇所）

いざ `agent_conference` を計画する際、手戻りを防ぐために押さえておくべき現行コードの接合点は以下の 3 点です（いずれも Ring 0 `agent_kernel` の変更は **0 行** で解消可能）。

1. **`ChatRpcHandlers` の 1:1 と Group の責務境界**:
   - `_fm_agent_os/group_chat_send` と `_fm_agent_os/group_chat_cancel` は丸ごと `agent_conference` の `registerRpcRoutes` へ移設できる（非マウント時は自動的に `-32601` Fail-Closed）。
   - 一方、`_fm_agent_os/chat_history` と `_fm_agent_os/chat_new_session` は `mode: 'single' | 'group'` の単一 RPC メソッドであり、`mode: 'single'` の応答にも `isGroupActive` フィールドが含まれる。
   - **解決策**: `ChatTimelineStore` 自体は汎用ドライバ（`agent_drivers`）にあるため、1:1 履歴とタイムライン読取基盤はコアに残し、`ServiceHostExtensions`（`TaskBoundRpcDelegate` と同型）に軽量な `GroupChatRpcDelegate` を 1 つ設けることで、`conference` マウント時は 100% 現行互換、非マウント時は `isGroupActive: false`／`mode: 'group'` 要求のみ明確な未マウントエラーを返せる。
2. **`ServiceRegistry._reservedSessionKeyPrefixes` の粒度調整**:
   - 現在 `service_registry.dart` ではコア予約プレフィックスが `{'chat:', 'consult:', 'default'}` となっており、双方向前方一致検査があるため、サービス側が `'chat:group'` を宣言すると `'chat:'` と衝突する。
   - **解決策**: コア予約を `{'chat:direct:', 'consult:', 'default'}` に精緻化するだけで、`agent_conference` が `ownedSessionKeyPrefixes: {'chat:group', 'conference:'}` を正規に排他所有できる。
3. **`extraGroupChatActionHints` の自然な統合**:
   - `kanban` や `shared_board` が `ServiceSessionContribution.extraGroupChatActionHints` で寄与しているグループチャット向け行動ヒントを、`agent_conference` がセッション編成時に受け取る形へきれいに一本化できる。

---

## 4. 次世代ミドルウェア型サービスを支える「Kernel & Runtime Hook V2 基盤」の設計整理

次世代サービス（`tool_assist`, `verification`, `governor` 等）を構想するにあたり、現行コード（`packages/agent_kernel/lib/src/syscall_hook.dart`・`syscall_gate.dart`・`syscall_policy_pipeline.dart`・`packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`）を精査した結果、Hook 機構の現在地と必要な基盤改修が明確になりました。

### 4.1 Hook の現在地（「用意だけしてまだ本格活用していない」箇所の特定）

- `SyscallHook` はコア内部の観測・ガード（`AntiGitHabitGuardHook`, `SkillUsageTrackerHook`, `TrajectoryCollectorHook`, `AcpSyscallObserverHook`）で一部稼働している。
- 一方、**`TxHook`（Stage 3.5 `onTxSquash`）と `LlmHook`（`beforeLlmRequest` / `afterLlmResponse`）は実行パイプライン自体は実装済みだが、本番構成（`bootstrap_config.dart`）では空配列 `const []` が渡されており未活用** である。
- また、**Hook 機構の改善は個別の Ring 1 Service 側ではなく、Kernel（`agent_kernel`）＋ Core Runtime（`agent_runtime`）側の基盤改修として実施すべき領域** である。

### 4.2 Kernel ＋ Core Runtime の 2 層で行うべき Hook V2 整備項目

1. **Ring 0 Kernel 側（`packages/agent_kernel`）の整備**:
   - **失敗時の安全なヒント補強契約（`HookAfterEnrichError` 等）**: 現在 Stage 6 の `HookAfterReplace` は「失敗を成功に偽装させない」という TCB 不変条件により `result.ok == true` のときのみ適用される（`syscall_gate.dart`）。この不変条件を厳守したまま、失敗結果の `SyscallError.hint` / `details` にだけリカバリ補助情報（例: `sys_edit_block` の近傍行番号）を安全に追記できる型を導入し、あわせて Stage 1（`EINVAL` 引数不正）時のフック通知範囲を整理する。
   - **例外隔離と監査帰属の明確化**: サービス由来の `beforeSyscall` / `onTxSquash` / `LlmHook` が未捕捉例外を投げた際の安全動作（Fail-Open / Fail-Closed 規約）と、`syscalls.jsonl` 等で「どのサービスのどの Hook がブロック／介入したか」を追跡できる帰属記録を整える。
2. **Core Runtime 側（`packages/agent_runtime`）の配線整備**:
   - **`ServiceSessionContribution` への寄与口追加**: `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks` を追加し、`serviceId` 昇順で決定論的に合成する。
   - **`deriveChildSession` の継承マトリクス修正**: 現在 `bootstrap_config.dart` の `deriveChildSession` が `hooks` / `llmHooks` / `txHooks` をすべて空配列にリセットしているため、カンバン自律実行（`autonomousTaskExecution`）や復元セッション（`rehydratedActor`）ではサービス寄与 Hook を継承し、相談（`personaConsult`）や内省（`retrospective`）では隔離する規則を揃える。

```text
  [Ring 0: agent_kernel]  ※Step 2-3 (Hook V2 基盤) で 1 回だけ整備し、以後は再び変更 0 行に固定
   ├─ SyscallHook (before / transformAfter / HookAfterEnrichError / 例外隔離・監査帰属)
   ├─ TxHook      (Stage 3.5 sys_tx_squash 事前検証)
   └─ LlmHook     (LlmHookAppendTailNote [KVキャッシュ温存] / LlmHookBlock)
           ▲
  [Core Runtime: agent_runtime]
   └─ ServiceSessionContribution (extraSyscallHooks / extraTxHooks / extraLlmHooks + 子セッション継承)
           ▲
  [ミドルウェア型 Ring 1 Services（Segment 0 ツール追加 0 件 = 0 tok で動作可能！）]
   ├─ agent_tool_assist   (編集失敗時の近傍行ヒント・無限ループ検知ノート注入)
   ├─ agent_verification  (sys_tx_squash 前の自動テスト／静的解析ゲート)
   └─ agent_governor      (コスト上限サーキットブレーカ・予算逼迫時の軽量化ヒント)
```

> [!TIP]
> **実施タイミングの決定方針**:
> Hook 不要で現行基盤のまま（Ring 0 差分 0 行で）完走できる **`agent_conference`（第 1 弾）** と **`agent_mcp_hub`（第 2 弾）** を先に実施して既存コアの整理・見通し改善を完結させる。その直後に **`Kernel & Runtime Hook V2 基盤`（第 3 弾）** を 1 回の独立基盤プランとして実施することで、Ring 0 の二度触りを防ぎ、第 4 弾以降のミドルウェア型サービス群を再び「Ring 0 差分 0 行」で積み上げていく。

この基盤認識をもとに、次章 [02_nextgen_ring1_service_catalog.md](./02_nextgen_ring1_service_catalog.md) にて次世代 Ring 1 System Service の具体的な構想カタログを展開します。
