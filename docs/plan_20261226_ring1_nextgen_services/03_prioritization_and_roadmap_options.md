# サービス組み合わせ像（OS ディストリビューション）・評価軸・推奨ロードマップ

[01](./01_post_step4_review_and_conference_assessment.md)・[02](./02_nextgen_ring1_service_catalog.md) で挙げた次世代 Ring 1 System Service 候補（全 9 種）について、**① 1-exe プロファイルによる Agent OS ディストリビューション像**、**② 多面評価マトリクス**、**③ `fm-dev-plan` 1 回サイズに区切った推奨着手順序**、および **④ 今後の検討・議論ポイント** を整理します。

---

## 1. 1-exe から生まれる「Agent OS ディストリビューション」像

単一の `build/agent_os_daemon.exe` のまま、マウントする Ring 1 サービスの組み合わせ（`--profile` ＋ `--enable/disable-service`）によって、これだけ性格の異なるエージェント環境を切り替えることができます。

| Ring 1 サービス | Segment 0 増分 | `core`<br/>(最小カーネル) | `coding`<br/>(軽量開発・ローカルLLM最適) | `full` / `team`<br/>(自律 AI 開発チーム) | `assistant`<br/>(常駐マルチペルソナ秘書) | `lab`<br/>(ハーネス研究開発・計測) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`kanban`** ✅ | `~781 tok` | | ● | ● | ● | |
| **`shared_board`** ✅ | `~293 tok` | | ● | ● | ● | |
| **`observer`** ✅ | **`0 tok`** | | ● | ● | ● | ● |
| **`growth`** ✅ | **`0 tok`** | | | ● | ● | ● |
| **`tool_assist`** 🆕 | **`0 tok`** | | ● | ● | ● | ● (ON/OFF比較) |
| **`verification`** 🆕 | `~90 tok` | | ● | ● | | ● |
| **`index`** 🆕 | `~180 tok` | | ● | ● | ● | ● |
| **`conference`** 🆕 | `0〜90 tok` | | | ● | ● | |
| **`governor`** 🆕 | **`0 tok`** | | | ● | ● | ● |
| **`scheduler`** 🆕 | `0〜90 tok` | | | ● | ● | |
| **`mcp_hub`** 🆕 | `~90 tok` | | 任意 | 任意 | ● | |
| **`inbox`** 🆕 | **`0 tok`** | | | ● | ● | |
| **`replay`** 🆕 | **`0 tok`** | | | | | ● |

> [!IMPORTANT]
> **Segment 0 トークン予算への配慮**:
> 新規 9 候補のうち **過半数（`tool_assist`, `governor`, `replay`, `inbox`, および設定次第で `conference`/`scheduler`）が Segment 0 増分 `0 tok`** で動作します。残りのサービスも `discoverable` を基本とすることで、全サービスをフルマウントしても追加トークンは数百トークン規模に収まり、`local-ollama/gemma4:12b` 等のローカルモデルでも軽快に動作し続けます。

---

## 2. 候補 9 サービスの比較評価マトリクス

どのサービスから具体化・実装していくかを検討するための比較表です。

| 候補サービス | 日常開発での実利 | ローカル/Mid LLM 恩恵 | Agent OS らしさ・独自性 | 実装規模目安 (`fm-dev-plan`) | 前提・必要な基盤（個別サービス追加時はすべて **Ring 0 変更 0 行**） |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **1. `conference`** | ★★☆ | ★★☆ | ★★★ | `Full` | **現行基盤のみで即着手可**（`GroupChatOrchestrator` 移設＋`'chat:direct:'` 予約精緻化＋`GroupChatRpcDelegate`） |
| **2. `mcp_hub`** | ★★☆（外部MCP利用時 ★★★） | **★★★（肥大防止）** | ★★★ | `Full` | **現行基盤のみで即着手可**（既存 `McpStdioClient` 再利用＋コア静的 MCP 配線のスリム化） |
| **3. `tool_assist`** | ★★★ | **★★★（最大）** | ★★★ | `Light`〜中規模 `Full` | **Hook V2 基盤**（`HookAfterEnrichError`＋`ServiceSessionContribution` Hook 寄与＋継承整理） |
| **4. `verification`** | **★★★（最大）** | ★★★ | ★★★ | `Full` | **Hook V2 基盤**（`TxHook`）＋ 既存の `JjDriver` / `BackgroundJobPort` / `EventBus` |
| **5. `governor`** | ★★★（クラウド併用時） | ★★☆ | ★★★ | `Light`〜中規模 `Full` | **Hook V2 基盤**（`LlmHook`）＋ 既存の `kernel.llm.io` EventBus 購読 |
| **6. `index`** | ★★★ | **★★★（初動短縮）** | ★★☆ | `Full` | 既存の `BackgroundJobPort` / `EventBus` のみで完結（純 Dart BM25＋RepoMap） |
| **7. `scheduler`** | ★★☆（常駐運用時 ★★★） | ★☆☆ | ★★★ | 中規模 `Full` | Step 4 で完成済みの `BackgroundJobPort` ＋ `EventBus` のみで完結 |
| **8. `replay`** | ★★☆（ハーネス改善時 ★★★） | ★★★（比較実験） | **★★★（`jj` 特有）** | 中規模 `Full` | 既存の `JjDriver` ＋ `ExposureBenchmarkAnalyzer` |
| **9. `inbox`** | ★★☆（自律チーム運用時 ★★★） | ★☆☆ | ★★☆ | `Light` | 既存の `SystemEventBus` 購読のみで完結 |

---

## 3. 採用ロードマップ（各ステップ `fm-dev-plan` 1 回完結）

「基盤の刷新と既存機能の引っ越しを同一プランに混ぜない」「Ring 0 の二度触りを防ぐ」という Step 1〜4 の成功原則を踏まえ、以下の順序を Generation 2 の基本ロードマップとして採用します。

```mermaid
flowchart LR
    S21["Step 2-1 (Full / Ring0差分0)<br/>agent_conference<br/>GroupChat分離＋合議プロトコル進化"]
    S22["Step 2-2 (Full / Ring0差分0)<br/>agent_mcp_hub<br/>遅延MCPブローカ＋Segment 0スリム化"]
    S23["Step 2-3 (Light〜Full / コア基盤)<br/>Kernel & Runtime Hook V2<br/>失敗ヒント補強・継承・サービス寄与"]
    S24["Step 2-4+ (各1回 / 再びRing0差分0)<br/>tool_assist / verification /<br/>governor / index / scheduler 等"]

    S21 --> S22 --> S23 --> S24
```

### Phase A：現行基盤でのコア純化完結＆見通し改善（Ring 0 変更 0 行）

1. **Step 2-1：`agent_conference`（`GroupChatOrchestrator` の Ring 1 分離＋合議プロトコル進化）**
   - `agent_runtime` に残っていた最後の大型ドメインポリシー（1,058 行の `GroupChatOrchestrator` および `workspace_rpc_handlers` の個別分岐）を `packages/agent_conference` へ分離し、コアランタイムの純化を完了させる。
   - 既定の `hybrid_u01` 互換を 100% 維持しつつ、同調バイアスを排除する `delphi`（独立評価→統合）や `structured_review` 等のプロトコル切り替え、および必要に応じたエージェントからの小会議招集（`conference_convene`）を導入する。
2. **Step 2-2：`agent_mcp_hub`（オンデマンド MCP ブローカ化＋Segment 0 肥大化解消）**
   - 外部 MCP サーバー群のライフサイクル管理（遅延 `stdio` 起動・アイドル回収）、ペルソナ別アクセス制御、および `discoverable` 検索／呼び出しによる Progressive Disclosure を `packages/agent_mcp_hub` として確立し、外部 MCP 接続時の見通しとローカル LLM 耐性を劇的に改善する。

### Phase B：Hook V2 基盤の単発確立（ここで 1 回だけ Kernel ＋ Runtime の Hook を完成させる）

3. **Step 2-3：`Kernel & Runtime Hook V2 基盤`（`agent_kernel` ＋ `agent_runtime`）**
   - 後続の `tool_assist`（`SyscallHook` + `LlmHook`）・`verification`（`TxHook`）・`governor`（`LlmHook`）の 3 要件をまとめて満たす形で、**この 1 回のプランだけで** コアの Hook 基盤を完成させる：
     - **Ring 0 (`agent_kernel`)**: TCB 不変条件（失敗の成功偽装禁止）を守った失敗ヒント補強（`HookAfterEnrichError` 等）、Stage 1 引数不正時の通知整理、サービス Hook の例外隔離、および監査ログ上の Hook 介入帰属。
     - **Core Runtime (`agent_runtime`)**: `ServiceSessionContribution` への `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks` 追加と、`deriveChildSession` の継承マトリクス修正。
     - **検証**: 本番サービスは増やさず、テスト用モックサービスで 3 種すべての Hook 介入・例外隔離・監査記録を実証する。

### Phase C：ミドルウェア型＆自律拡張サービスの順次搭載（再び Ring 0 変更 0 行）

4. **Step 2-4 以降（順不同・優先課題に合わせて 1 テーマ 1 プランで追加）**
   - **実行品質・検証トラック**: `agent_tool_assist`（ローカル LLM 編集補助・ループ遮断） → `agent_verification`（`jj` 無菌室検証・Pre-Squash ゲート）
   - **知識・初動高速化トラック**: `agent_index`（RepoMap ＋ 横断 BM25／ハイブリッド知識検索）
   - **常駐運用・統治・実験トラック**: `agent_governor`（コスト台帳・予算ブレーカ）、`agent_scheduler` ＋ `agent_inbox`（定期・イベント自動化と人間判断スプール）、`agent_replay`（`jj` タイムトラベル A/B 計測）

---

## 4. 次アクション（Step 2-1 `agent_conference` の詳細検討に向けて）

ロードマップの大枠が **「Step 2-1: `agent_conference` → Step 2-2: `agent_mcp_hub` → Step 2-3: `Hook V2 基盤` → Step 2-4+: 各拡張サービス」** に定まりました。

最初の着手対象となる **`agent_conference`**（および続く **`agent_mcp_hub`**）について、さらに膨らませたいポイント：

1. **`agent_conference` に初期搭載したい合議プロトコルと機能範囲**:
   - 現行互換の `hybrid_u01` に加え、第 1 弾で一緒に入れたいプロトコル（例: 同調バイアス排除の `delphi`、役割順の `structured_review` 等）はどれか？
   - 人間起点のグループチャット（RPC / CLI / Workbench）だけでなく、エージェント自身がタスク中に他ペルソナ複数名と小会議を開ける `conference_convene`（`discoverable`）も Step 2-1 に入れるか？
2. **`agent_mcp_hub` と既存コア `sys_mcp_list_tools` / `sys_mcp_call` の関係**:
   - 既存の静的 MCP（`--mcp-server` 等）を `agent_mcp_hub` に完全移行してコア 45 syscall からさらに 2 個減らす（43 syscall 化）か、コアの低レベルプリミティブは残しつつ `mcp_hub` 経由のオンデマンド構成を標準にするか？
