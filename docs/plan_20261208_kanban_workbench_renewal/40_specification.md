# 40_specification.md — 全体アーキテクチャ・横断契約・分割設計マップ（`acp_kanban_app` 統合ワークベンチ全面リニューアル）

- **プラン**: `docs/plan_20261208_kanban_workbench_renewal/`（プロセス区分: `Full`）
- **基準ソース版**: Git `HEAD` commit `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
- **要求定義（達成条件の正本）**: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-10`、事前確定合意 `U-01` 〜 `U-05`、技術境界 `A-01` 〜 `A-06`）
- **関連文書**: [10_claim.md](./10_claim.md), [20_app_requirement.md](./20_app_requirement.md), [90_status.md](./90_status.md)
- **詳細仕様分割先**:
  1. ドメイン・ドライバ・ランタイム層（`[D-1401]` 〜 `[D-1410]`）: [42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md)
  2. ACP サーバー・Pure-Wire ブリッジ・ローカル HTTP/WS サーバー層（`[D-1411]` 〜 `[D-1417]`）: [42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md)
  3. 3 ペイン統合 Web UI・内蔵セーフ Markdown レンダラ・アセット埋め込み層（`[D-1418]` 〜 `[D-1424]`）: [42_spec_web_ui_and_markdown.md](./42_spec_web_ui_and_markdown.md)

---

## 1. 全体アーキテクチャと 7 パッケージ責務境界

本リニューアルでは、先行プラン（`[D-1316]` 〜 `[D-1328]`）で確立された **7 パッケージ有向非巡回グラフ（DAG）** と **外部 Pub パッケージ依存追加ゼロ** を 100% 維持したまま、Pure-Wire ワークベンチ（`agent_workbench`）とバックエンドデーモン（`agent_acp` / `agent_runtime` / `agent_drivers` / `agent_domain`）の双方を拡張する（`REQ-10`, `[D-1424]`）。

```mermaid
flowchart TB
    subgraph Browser["ローカル Web UI (packages/agent_workbench/web/** -> kanban_ui_assets.dart)"]
        UI_Top["トップバー: cwd / jj Change ID / botHome 表示 & プロジェクト切替ダイアログ [D-1418]"]
        UI_Left["左ペイン: 細め Bot リスト & 2系統インジケーター (Selected / Activity) [D-1418]"]
        UI_Center["中央ペイン: シングル/グループ別テーマチャット & maxBotTurns & タスク完了通知カード [D-1419]"]
        UI_Right["右ペイン 5タブ: 横1列6カラム Blocked カンバン [D-1420] / 共有テキスト & 内蔵 Markdown [D-1421] / プロファイル CRUD [D-1422] / 自己改善進行モニター & ログ・プロセス [D-1423]"]
    end

    subgraph WorkbenchPkg["packages/agent_workbench (Pure-Wire: agent_wire, args, path のみ依存)"]
        KS["KanbanServer (127.0.0.1 限定・全 /api/* CSRF & Origin 検証・既存 20 ルート互換) [D-1417]"]
        KB["KanbanAcpBridge (可変 cwd/botHome・プロファイル別セッション解決・イベント単一マスク中継) [D-1416]"]
    end

    subgraph AcpPkg["packages/agent_acp (JSON-RPC 2.0 over stdio / ACP v1 ルート純度維持)"]
        AS["AcpServer & ドメイン別 RPC ハンドラ群 [D-1411]..[D-1415]<br/>workspace_* / board_* / shared_board_* / persona_* / chat_* / group_chat_* / growth_status"]
    end

    subgraph RuntimeDriversDomain["packages/agent_runtime -> agent_drivers -> agent_domain -> agent_kernel -> agent_wire"]
        GCO["GroupChatOrchestrator (U-01 ハイブリッド進行・PASS 収束・maxBotTurns・Read-Only+Board 権限) [D-1407]"]
        TDS["TaskDecompositionService (U-02 Read-Only 要件調査 & プレビュー JSON -> batchCreateCards) [D-1408]"]
        WTL["WorkspaceTaskLedger & BoardCoordinator (BoardCard.sortOrder・常時更新・順列変更・完了チャット通知) [D-1401]..[D-1403]"]
        SBS["SharedBoardStore & sys_shared_board_* (VFS Read-Only 保護 + agentHomeDir 直結共同編集) [D-1404]"]
        PMS["PersonaManagementService (プロファイル CRUD・アイコン検証・自動 context_reload) [D-1405]"]
        CTS["ChatTimelineStore (プロファイル別/グループ履歴永続化 & タスク通知レコード) [D-1406]"]
        BJS["BackgroundJobScheduler.inspectGrowthStatus (非破壊リアルタイム内省進行スナップショット) [D-1410]"]
    end

    Browser <-->|"HTTP /api/* + WS /ws (CSRF Guard)"| KS
    KS <--> KB
    KB <-->|"NDJSON stdio (JsonRpcPeer)"| AS
    AS --> GCO & TDS & WTL & SBS & PMS & CTS & BJS
```

### 1.1 パッケージ別の変更有無と厳格な境界制約

| パッケージ | 本プランでの変更 | 厳守すべき層境界・純粋性不変条件（`E3-1` 〜 `E3-5`） |
| :--- | :--- | :--- |
| `packages/agent_wire` | **変更なし**（既存共通基盤をそのまま利用） | エンジン非依存、`path` のみ依存、`JsonRpcPeer` 単一 `stdout` 境界維持。 |
| `packages/agent_kernel` | **変更なし**（Ring 0 TCB 保護境界を維持） | `agent_domain` 逆依存ゼロ、`vfs_namespace.dart` 以外の `dart:io` ゼロ、ホスト書込・プロセス起動・ソケットゼロ。 |
| `packages/agent_domain` | `BoardCard`（`sortOrder`・チャット起点メタ・6 カラム分類）、`PersonaManifest`（`icon`）、共有ボード／チャットタイムライン値オブジェクト追加（`[D-1401]`, `[D-1404]`, `[D-1405]`, `[D-1406]`） | `dart:io` / `package:yaml` / ドライバ / ランタイム依存ゼロ、全モデル完全イミュータブル維持（`E3-1`）。 |
| `packages/agent_drivers` | `BoardCardMarkdownCodec` / `BoardCardStore` 拡張、`SharedBoardStore`、`PersonaProfileWriter`、`ChatTimelineStore`、`WorkspaceDirectoryBrowser` 追加（`[D-1401]`, `[D-1404]`, `[D-1405]`, `[D-1406]`, `[D-1409]`） | 全 `jj` 実行は `JjCliRunner` 経由・単一 `JjDriver._mutex` 直列化（`E3-2`）、全永続書込は `AtomicFileWriter` ＋ `SecretRedactor` 適用。 |
| `packages/agent_runtime` | `WorkspaceTaskLedger` 常時更新／順列／一括作成、`sys_board_*`、`sys_shared_board_*`、`PersonaManagementService`、`GroupChatOrchestrator`、`TaskDecompositionService`、動的 `cwd`/`botHome` 再バインド、`BackgroundJobScheduler.inspectGrowthStatus` 追加（`[D-1402]` 〜 `[D-1410]`） | VFS ACL 保護維持、職務分掌 `SEGREGATION_OF_DUTIES_VIOLATION` 維持、二階層 `CardBudget` 維持、直接 `stdout` 参照ゼロ（`E3-3`）。 |
| `packages/agent_acp` | `AcpServer` 可変スコープ管理および `workspace_*`, `board_*`, `shared_board_*`, `persona_*`, `chat_history`, `group_chat_*`, `growth_status` RPC ＆ 通知拡張（`[D-1411]` 〜 `[D-1415]`） | `session/update` の `params.update` 直下に未知キーを置かず `_meta` 配下に格納（ACP v1 Extensibility 規約）、`agent_workbench` 依存ゼロ。 |
| `packages/agent_workbench` | `KanbanAcpBridge` 可変スコープ・新 RPC 中継、`KanbanServer` 新 REST API、3 ペイン Web UI（`web/**`）全面刷新、`embed_web_assets.dart` 更新（`[D-1416]` 〜 `[D-1424]`） | 依存は `agent_wire`, `args`, `path` のみ。`web/**` および単一生成 `kanban_ui_assets.dart` 内の **`https?://` マッチ `0` 件**、`InternetAddress.loopbackIPv4` 限定（`E3-4`, `E3-5`）。 |

---

## 2. 安定設計 ID マップ（`[D-1401]` 〜 `[D-1424]`）

機械照合における定義一意性を保証するため、行頭 `D-14xx: <項目名>` の定義は担当する各 `42_spec_*.md` 内の **厳密に 1 箇所のみ** に置き、本書（`40_specification.md`）および他節からの言及はすべて角括弧付きの `[D-14xx]` 参照形式で記述する（先行プランの `[D-1328]` 以前と重複しない）。

| 設計ID | 対応REQ | 定義先文書 | 対象層 | 設計項目の要約 |
| :---: | :--- | :--- | :--- | :--- |
| `[D-1401]` | `REQ-05`, `REQ-06`, `REQ-10` | `42_spec_domain_drivers_and_runtime.md` | `agent_domain`<br>`agent_drivers` | `BoardCard` への `sortOrder`・チャット起点フィールド・6 カラム分類追加と旧 `card.md`/`.json` 後方互換コーデック |
| `[D-1402]` | `REQ-05`, `REQ-06`, `REQ-10` | `42_spec_domain_drivers_and_runtime.md` | `agent_runtime` | `WorkspaceTaskLedger`・`BoardCoordinator` による登録後カードの常時更新（`updateCard`）・順列変更（`reorderCards`）・職務分掌保護 |
| `[D-1403]` | `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` | `42_spec_domain_drivers_and_runtime.md` | `agent_runtime`<br>`agent_acp` | Bot 用カンバン操作システムコール（`sys_board_list`, `sys_board_update`, `sys_board_reorder`）とチャット起点コンテキスト自動記録 |
| `[D-1404]` | `REQ-07`, `REQ-10` | `42_spec_domain_drivers_and_runtime.md` | `agent_domain`<br>`agent_drivers`<br>`agent_runtime` | 共有テキストボード永続ストア（`<botHome>/shared_boards/*.md`）、VFS Read-Only 保護、専用 `sys_shared_board_list/read/write` |
| `[D-1405]` | `REQ-08`, `REQ-10` | `42_spec_domain_drivers_and_runtime.md` | `agent_domain`<br>`agent_drivers`<br>`agent_runtime` | プロファイル CRUD サービス（`PersonaManagementService`）、アイコン検証（プリセット / Data URI）、自動 `context_reload` 連動 |
| `[D-1406]` | `REQ-03`, `REQ-04`, `REQ-06` | `42_spec_domain_drivers_and_runtime.md` | `agent_domain`<br>`agent_drivers`<br>`agent_runtime` | チャットタイムライン永続ストア（`ChatTimelineStore`）によるプロファイル別／グループ履歴分離とカード遷移時の自動通知カード挿入 |
| `[D-1407]` | `REQ-01`, `REQ-04`, `REQ-07` | `42_spec_domain_drivers_and_runtime.md` | `agent_runtime` | `GroupChatOrchestrator`（`U-01`：`@mention` 連鎖＋停止時ラウンドロビン意思判定／無言 `PASS` 自然収束＋`maxBotTurns` 上限＋権限分離） |
| `[D-1408]` | `REQ-03`, `REQ-05`, `REQ-06` | `42_spec_domain_drivers_and_runtime.md` | `agent_runtime` | `TaskDecompositionService`（`U-02`：Read-Only コード調査に基づく構造化サブタスク分解プレビュー生成と事前検証付き一括起票 `batchCreateCards`） |
| `[D-1409]` | `REQ-01`, `REQ-02`, `REQ-10` | `42_spec_domain_drivers_and_runtime.md` | `agent_drivers`<br>`agent_runtime` | プロジェクト `cwd` および `botHome` の無再起動動的切替、会話履歴引き継ぎ付きクリーン再ブートストラップ、稼働中 `card:*` 非破壊保護、ディレクトリブラウズ検証 |
| `[D-1410]` | `REQ-01`, `REQ-09` | `42_spec_domain_drivers_and_runtime.md` | `agent_runtime` | `BackgroundJobScheduler.inspectGrowthStatus` 非破壊リアルタイム進行スナップショット公開とジョブ開始／失敗／`noopReason` イベント拡張 |
| `[D-1411]` | `REQ-01`, `REQ-02`, `REQ-10` | `42_spec_acp_and_workbench_server.md` | `agent_acp` | ACP ワークスペース動的切替・ローカルディレクトリ一覧ブラウズ RPC（`_fm_agent_os/workspace_switch`, `workspace_browse`, `workspace_event`） |
| `[D-1412]` | `REQ-05`, `REQ-06`, `REQ-10` | `42_spec_acp_and_workbench_server.md` | `agent_acp` | ACP カンバン拡張 RPC（`board_update`, `board_reorder`, `board_decompose_preview`, `board_batch_create`）と既存 `stack_*` 後方互換 |
| `[D-1413]` | `REQ-07`, `REQ-10` | `42_spec_acp_and_workbench_server.md` | `agent_acp` | ACP 共有テキストボード管理 RPC（`shared_board_list/get/save/set_active/delete`）と `_fm_agent_os/shared_board_event` 通知 |
| `[D-1414]` | `REQ-08`, `REQ-10` | `42_spec_acp_and_workbench_server.md` | `agent_acp` | ACP プロファイル CRUD RPC（`persona_create`, `persona_update`, `persona_delete`）と `_fm_agent_os/persona_event` 通知 |
| `[D-1415]` | `REQ-03`, `REQ-04`, `REQ-06`, `REQ-09` | `42_spec_acp_and_workbench_server.md` | `agent_acp` | ACP チャット履歴・グループ議論・内省進行診断 RPC（`chat_history`, `group_chat_send/cancel`, `growth_status`, オフライン `personaId` 対応 `reflect`） |
| `[D-1416]` | `REQ-01` 〜 `REQ-10` | `42_spec_acp_and_workbench_server.md` | `agent_workbench` | `KanbanAcpBridge` の可変 `cwd`/`botHome` 管理、プロファイル別シングルチャットセッション解決、新通知ストリーム単一マスク中継 |
| `[D-1417]` | `REQ-02` 〜 `REQ-10` | `42_spec_acp_and_workbench_server.md` | `agent_workbench` | `KanbanServer` の新設 REST API ルート群、全 `/api/*`（`GET` 含む）CSRF & `Origin` 保護、既存 20 ルート 100% 後方互換 |
| `[D-1418]` | `REQ-01`, `REQ-02`, `REQ-10` | `42_spec_web_ui_and_markdown.md` | `agent_workbench/web` | 新 3 ペイン統合レイアウト、トップバー `cwd` 切替ダイアログ、左ペイン 2 系統インジケーター（Selected / Activity）、Mode A 縮退統一（`U-05`） |
| `[D-1419]` | `REQ-01`, `REQ-03`, `REQ-04`, `REQ-06` | `42_spec_web_ui_and_markdown.md` | `agent_workbench/web` | 中央ペイン：シングル／グループ別テーマ UI、`maxBotTurns`・停止制御、ストリーム混線排除、インラインタスク完了通知＆次アクション |
| `[D-1420]` | `REQ-05`, `REQ-06` | `42_spec_web_ui_and_markdown.md` | `agent_workbench/web` | 右ペイン［カンバン］：マトリクス廃止・横 1 列 6 カラム（独立 `Blocked` `U-03`）、常時編集 `<dialog>`、分解プレビュー一括起票 `<dialog>`（`U-02`） |
| `[D-1421]` | `REQ-07`, `REQ-08`, `REQ-10` | `42_spec_web_ui_and_markdown.md` | `agent_workbench/web` | 右ペイン［共有テキスト］（`U-04`）と、`https?://` ゼロ・`.innerHTML` ゼロ・XSS 完全無害化の内蔵セーフ Markdown DOM レンダラ |
| `[D-1422]` | `REQ-01`, `REQ-08` | `42_spec_web_ui_and_markdown.md` | `agent_workbench/web` | 右ペイン［プロファイル設定］CRUD UI（アイコン設定・`profile.yaml`・定義 Markdown エディタ＆プレビュー・アーカイブ削除） |
| `[D-1423]` | `REQ-01`, `REQ-09` | `42_spec_web_ui_and_markdown.md` | `agent_workbench/web` | 右ペイン［自己改善・スキル］リアルタイム内省進行モニター＆`Reflect Now`／昇格／Revert と、［ログ / プロセス］監視タブ独立分離 |
| `[D-1424]` | `REQ-01`, `REQ-07`, `REQ-09`, `REQ-10` | `42_spec_web_ui_and_markdown.md` | `agent_workbench` | `web/js/` 8 モジュール構成（`expectedWebJsFiles` 更新）、WebSocket イベント限定リフレッシュ拡張、AOT 3 `.exe` ＆ `E3-4` 純粋性統合 |

---

## 3. 横断的な優先順位規則（勝敗規則の唯一の正本）

設定・明示指定・スコープ・ルーティングが競合する場合の勝敗規則を以下に一元定義する。個別モジュールが独自の優先順を持つことを禁じる。

1. **モデル解決・推論強度解決・環境設定解決（既存 6 段階規則の不変維持）**:
   - モデル解決（`ModelResolver`）: `1. turnOverride`（リクエスト指定・`BoardCard.assignedModel`） > `2. sessionSelected` > `3. cliExplicit`（`--model`） > `4. personaPreferred`（`profile.yaml` の `preferred_model`） > `5. startupFallback`（`--default-model`） > `6. stage1Default`（`local-ollama/gemma4:12b`）。いずれの層でも `ModelPolicy` 違反は暗黙フォールバックせず `EINVAL` 拒否。
   - 推論強度解決（`ReasoningEffortResolver`）: `1. turnOverride`（リクエスト指定・`BoardCard.assignedReasoningEffort`） > `2. sessionSelected` > `3. cliExplicit` > `4. personaPreferred`（`preferred_reasoning_effort`） > `5. daemonDefault` > `6. none`。
   - プロファイル設定抽出（`PersonaContextLoader`、`[D-1405]`）: `1. <personaDir>/profile.yaml` > `2. AGENTS.md Frontmatter` > `3. SOUL.md Frontmatter`。UI のプロファイル保存時は正本である `profile.yaml` へ正規化して書き出す。
2. **作業対象 `cwd` および `botHome` のスコープ解決順（`[D-1409]`, `[D-1411]`, `[D-1416]`）**:
   - `cwd` 解決: `1. RPC / カードの明示 targetWorkspaceDir` > `2. 親カード parentCard.targetWorkspaceDir` > `3. 動的切替後のアクティブ workspaceCwd` > `4. 起動時 CLI --cwd` > `5. 動的/起動時 botHome`。
   - `botHome` 解決: `1. RPC 明示 agentHomeDir` > `2. セッションバインド済み agentHomeDir` > `3. 動的アタッチ後のアクティブ agentHomeDir` > `4. 起動時 CLI --bot-home`（いずれも無ければ Mode A）。
3. **チャット送信先ルーティングとグループチャット発言権（`U-01`、`[D-1406]`, `[D-1407]`）**:
   - **シングルチャット**: 左ペインで選択中の `selectedPersonaId`（または API 明示 `targetPersonaId`）の専用ストリーム `chat:direct:<personaId>` へ確定ルーティングする。本文中に他プロファイルへの `@mention` が含まれていても、シングルチャットでは別プロファイルのストリームへ勝手に切り替えず、対話中の窓口プロファイルが `sys_ask_persona`（相談）や `sys_dispatch_card`（作業依頼）を用いて連携する。
   - **グループチャット（`U-01` ハイブリッド進行）**: `1. 手動キャンセル／割り込み停止` > `2. maxBotTurns ハード上限到達停止` > `3. 直前発言（初回はユーザー発言）内の実在他プロファイル @<personaId> メンション出現順キュー` > `4. 初回メンション不在時の defaultResponderPersonaId（選択中プロファイル、未指定時は default）` > `5. 会話停止時の未確認プロファイルに対するラウンドロビン発言意思チェック（実質発言時は実発言 +1 ＆ メンションがあれば 3 へ復帰、追加要素なしはチャット非表示・カウント非消費の PASS、一巡全員 PASS で自然収束）`。
4. **カンバンカードのカラム分類（`U-03`）と順列タイブレーク（`[D-1401]`, `[D-1402]`, `[D-1420]`）**:
   - **6 カラム分類**: `done -> Done`、`review`（未解決競合なし）`-> Review`、`{needs_input, blocked, conflict, failed}`（または `hasConflicts == true`）`-> Blocked`、`in_progress`（旧 `running`・実行キュー待機含む）`-> In Progress`、`ready`（旧 `todo`）`-> Ready`、`{backlog, paused} -> Backlog`。
   - **カラム内表示順および「次 `Ready` 最優先カード」選択順**: `1. sortOrder 昇順` > `2. createdAtUtc 昇順` > `3. cardId 辞書昇順`。これにより `sortOrder` を持たない旧カードデータも作成順で決定論的に整列する。
5. **LLM 実行キュー優先度（`ProviderExecutionQueue`）**:
   - `ExecutionPriority.high`（シングルチャット・グループチャット議論・要件分析分解プレビュー・`sys_ask_persona`） > `ExecutionPriority.normal`（バックグラウンド `card:*` 実装・自動レビュー） > `ExecutionPriority.low`（事後内省 `RetrospectiveRunner`）。裏で複数カードや内省が稼働中でも人間の対話・議論は決してブロックされない。

---

## 4. 副作用の許容境界・ロック階層・状態失効／再起動復元契約

### 4.1 事前検証（Zero-Side-Effect Rejection）と永続化・イベント送出順序

1. **全入力の事前検証**:
   - `workspace_switch`（`.jj` 不在）、`persona_create`/`persona_update`（不正 ID・重複・モデルポリシー違反・範囲外 `temperature`・不正アイコン）、`board_update`/`board_batch_create`（`implementedByPersonaIds` 改ざん指定・`assignee == reviewer`・親子サイクル・`0` 件確定）、`shared_board_save`（トラバーサル `boardId`）、`group_chat_send`（範囲外 `maxBotTurns`）のいずれにおいても、**バリデーション失敗時はメモリ変更・ファイル書込・`jj` 操作・イベント発火のすべてをゼロ** とし、直前の有効状態を無傷で保持する。
2. **永続化先行・ロック解放後イベント送出**:
   - 台帳・共有ボード・プロファイル・チャット履歴の更新は、必ず `AtomicFileWriter` によるディスク永続化が成功した後にインメモリ参照を更新し、ミューテックス解放後に ACP 通知（`board_event`, `shared_board_event`, `persona_event`, `chat_event`, `workspace_event`, `growth_event`）を送出する。`batchCreateCards` 途中で I/O 失敗が発生した場合は、当該バッチで新規割当した `ws-card-*` を補償削除してロールバックする（`[D-1408]`）。

### 4.2 単方向ロック階層とデッドロック防止規則

```text
[LLM 推論ターン / GroupChatOrchestrator ステップ間 / TaskDecomposition 推論 (ロック保持厳禁)]
   │ (ターン開始前・終了後の短時間メタデータ確定時のみ取得)
   v
Level 1: ドメイン台帳ロック（互いにネスト禁止・独立）
   ├─ WorkspaceTaskLedger._cardMutex        (カンバンカード・DAG・sortOrder)
   ├─ SharedBoardCoordinator._boardMutex    (Bot ホーム別 共有テキストボード)
   ├─ ChatTimelineStore._timelineMutex      (ストリーム別 チャット履歴・通知追記)
   └─ BackgroundJobScheduler._personaLocks  (ペルソナ別 事後内省ジョブ FIFO 直列化)
   │
   v
Level 2: JjDriver._mutex (JjRepositoryLockRegistry が .jj/repo 実体単位で共有する単一 AsyncMutex)
   │      ※ PersonaManagementService の原子的プロファイル書込も Bot ホームの Level 2 mutex で保護
   v
Level 3: JjCliRunner / AtomicFileWriter (ロック非所有の純粋実行層)
```

- **絶対禁止事項**: Level 2 保持中から Level 1 を逆引きすること、同一非再入 `AsyncMutex` を再帰取得すること、および `ActorSessionManager.runPrompt`（LLM 通信）待機中に Level 1 / Level 2 ロックを保持し続けることを厳禁とする。また `BackgroundJobScheduler.inspectGrowthStatus`（`[D-1410]`）は `_personaLocks` を取得せずインメモリ状態と永続ジョブファイルを Read-Only 参照するため、内省実行中でも `0` ブロックで即時応答する。

### 4.3 状態失効条件とリロード・スコープ切替・デーモン再起動後の振る舞い

| 保持状態 / キャッシュ | 失効トリガー | 失効後の再取得・再構成・安全停止の振る舞い |
| :--- | :--- | :--- |
| **アクティブ `cwd` / `botHome` とチャットセッション** | `_fm_agent_os/workspace_switch` 成功時 | チャット系セッション（`chat:direct:*`, `chat:group`, Mode A）が進行中なら安全にキャンセル（または `409` 拒否）した上で、会話履歴（`CanonicalTurn`、ただし旧リポジトリ固有の `VfsCleanPage` は退避／パージ）と選択モデル・推論強度を引き継ぎ、新 `ExecutionRoots`（新 `JjDriver`・`VfsNamespace`・Slot 4 プロジェクトルール）による `KernelBootstrap` および `AcpSessionEntry` / `AcpEventMapper` をクリーン再生成・差し替えする（アイドル中の他チャットセッションは退避して次回遅延再オープン）。稼働中の `card:*` セッションは各自の隔離 `card.workspaceRoot` を保持したまま非破壊で継続する（`[D-1409]`, `[D-1411]`）。 |
| **プロファイル Segment 0・スキルカタログ** | `persona_create / update / delete`、`context_reload`、`skill_promote_shared`、`growth_revert` | ホスト管理サービスが対象プロファイル（`WORKSPACE.md` または共有スキル変更時は全プロファイル）のアクティブセッションへ自動 `reloadContext()` を適用し `snapshotGeneration` を `+1` 進める。ブラウザ側は `persona_event` / `growth_event` で `personaInspectorStale = true` とし再取得する（`[D-1405]`, `[D-1424]`）。 |
| **ブラウザ UI 状態（チャット・ボード・タブ）** | ブラウザリロード / WebSocket 再接続 | `/ws` 接続直後の `snapshot` に加え、選択中チャット履歴（`GET /api/chat/history`）、共有ボード一覧（`GET /api/shared_boards`）、プロファイル詳細、自己改善進行状況（`GET /api/growth/status`）を再取得して欠損なく再構築する。未確定の分解プレビューダイアログ下書きのみクライアント一時状態として破棄される（`[D-1419]`, `[D-1424]`）。 |
| **デーモンプロセス再起動（`daemonPid` 変化）** | `acp_kanban_app` / `agent_os_daemon` の終了・再起動 | ① `in_progress` だったカードは暴走防止のため `paused` へ安全降格し `ws-card-*` と実体突合する（既存契約維持）とともに `sortOrder` を完全保持する。② 実行中だった内省ジョブは `recoverJobsForAgentHome` で二重統合防止突合・再キューイングされる。③ 進行中だったグループチャット連鎖は終了状態で静止し、確定済み会話履歴・タスク通知カード・共有テキストボード・プロファイルはディスクから完全復元される。 |

---

## 5. セキュリティ・純粋性・後方互換の横断契約

1. **`A-01`（`E3-4` `https?://` 完全ゼロ ＆ `.innerHTML` ゼロ XSS 物理遮断）**:
   - `packages/agent_workbench/web/**` 全ファイルおよび生成物 `lib/src/kanban_ui_assets.dart`、ならびに `GET /` 配信 HTML 全文において、`RegExp(r'https?://', caseSensitive: false)` のマッチを **`0` 件** とする（SVG の `xmlns` 属性、JS コメント、正規表現リテラル内の URL 例も一切禁止）。
   - 内蔵 Markdown レンダラ（`[D-1421]`）は `.innerHTML` を一切使用せず `document.createElement` と `textContent` のみで DOM ノードを構築し、リンク URL のスキーム検証も `new URL(href, window.location.origin).protocol` が `'http:'` / `'https:'` / `'mailto:'` であるかのプロトコル名比較（`://` 文字列リテラル不使用）で行う。これにより `E3-4` と既存 `kanban_workbench_ui_test.dart` の `.innerHTML` ゼロ検査・XSS 完全無害化を同時に満たす。
2. **ローカルループバック・全 `/api/*` CSRF・CSP・秘密マスク**:
   - `KanbanServer` は `InternetAddress.loopbackIPv4`（`127.0.0.1`）のみにバインドし、起動時に `KANBAN_READY url=http://127.0.0.1:<port>/` を 1 行出力する（CSRF トークン非露出）。
   - 新設する全 `GET` / `POST` `/api/*` ルートおよび `/ws` に `KanbanCsrfGuard`（定数時間トークン比較＋`Origin` 一致検査、違反時 `403`）を適用し、CSP（`img-src 'self' data:;` 含む）を維持する。アイコン Data URI は `data:image/(png|jpeg|webp|gif);base64,...`（上限 `64 KiB`、SVG Data URI 禁止）のみを許可する（`[D-1405]`）。
   - すべての永続ファイルと ACP / HTTP / WS 出力は `SecretRedactor` を通過させる（WebSocket イベントは `KanbanAcpBridge._emitEvent` の単一境界で 1 回のみマスク、`[D-1202]` 維持）。
3. **VFS 多層 ACL と職務分掌の不変保護（`A-03`, `A-04`）**:
   - Task Phase の一般ファイル操作（`sys_write_file`, `sys_edit_block`）に対して `/workspace/profiles`、`/workspace/board`（`artifacts/` 除く）、`/workspace/shared_boards`、`SOUL.md`、`AGENTS.md`、他ペルソナ `MEMORY.md`/`journal` の保護を維持する。
   - `BoardCard.implementedByPersonaIds` はカーネルの `CardImplementationTrackerHook` のみが追記でき、いかなる編集 RPC・システムコールからも消去・上書きできない（`[D-1402]`）。実装関与 Bot の `review -> done` 自己承認は引き続き `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否する。
4. **既存 API / ACP / AOT 3 `.exe` 後方互換**:
   - `KanbanServer` の既存全 20 ルート、`/api/state` の既存トップレベルキー（`type: 'snapshot'`, `session`, `cards`, `processes`, `pendingPermissions`, `personas`, `botMode` 等）、`KanbanAcpBridge` の既存公開コンストラクタ／メソッド、および `_fm_agent_os/stack_*`（`-32601` フォールバック含む）を 100% 維持する。
   - `mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart` と、SDK 除外クリーン `PATH` 下の単体 `build/acp_kanban_app.exe`（隣接 `build/agent_os_daemon.exe` 自動解決）の双方で同一動作を保証する。

---

## 6. 主要な採用理由と見送った代案

1. **内蔵 Markdown 描画に「HTML 文字列変換＋`innerHTML`」ではなく「純粋 DOM ツリー構築（`createElement` + `textContent`）」を採用する理由（`[D-1421]`）**:
   - *見送った代案*: 正規表現置換で HTML 文字列を生成して `element.innerHTML` に流し込む簡易レンダラ案、または外部 `marked` / `DOMPurify` バンドル案。
   - *採用理由*: 外部ライブラリ同梱はライセンス URL コメント等で `E3-4`（`https?://` ゼロ）に抵触し、自作 HTML 文字列＋`innerHTML` はエスケープ漏れによる XSS リスクがある上、既存セキュリティテストの `.innerHTML` ゼロ規約に違反する。ブロック／インライントークンから許可タグ要素のみを `createElement` して文字列をすべて `textContent` に入れる方式なら、生 `<script>` や `<img onerror=...>` が物理的に DOM 要素化されず XSS が構造上 0% になる。
2. **`U-01` グループ議論オーケストレータとチャット履歴をブラウザではなくデーモン層（`agent_runtime` / `agent_drivers`）に置く理由（`[D-1406]`, `[D-1407]`）**:
   - *見送った代案*: ブラウザ JS 側や `KanbanAcpBridge` のインメモリ配列で `@mention` 連鎖・ラウンドロビンと履歴を管理する案。
   - *採用理由*: ブラウザ管理では議論途中のタブ切替やリロードで連鎖が壊れ履歴も揮発する。デーモン側に `GroupChatOrchestrator` と `ChatTimelineStore` を置くことで、リロード・再起動をまたぐ履歴・完了通知カード復元、`[PASS]` 応答のサーバー側確実フィルタリング、およびグループ議論専用の Ring 0 Read-Only＋ボード操作ツール権限境界が一貫して強制できる。
3. **チャット表示履歴（`ChatTimelineStore`）を LLM コンテキストスナップショット（`SessionSnapshotStore`）と分離する理由（`[D-1406]`）**:
   - *見送った代案*: `SessionSnapshotStore` の `CanonicalTurn` をそのまま UI へ返してチャット欄に描画する案。
   - *採用理由*: `SessionSnapshotStore` は Dirty Page Swap 圧縮やシステム注入プロンプト・グループ議論での他者発言差分注入を含む LLM 内部メモリであり、そのまま描画するとプロンプトラッパーが露出し、かつ非 LLM イベントである「カンバン完了構造化通知カード（`task_notification`）」を時系列に保持できないため。
4. **共有テキストボードを VFS Read-Only 保護＋`agentHomeDir` 直結システムコール（`sys_shared_board_*`）とする理由（`[D-1404]`）**:
   - *見送った代案*: Bot に通常の `sys_write_file('/workspace/shared_boards/...')` で直接編集させる案。
   - *採用理由*: 外部開発リポジトリを `cwd` にマウントしている場合（Mode C 外部開発）、`/workspace` は外部リポジトリを指しており Bot ホームの `shared_boards/` が VFS 上に存在しない。また一般 `sys_write_file` を許すと YAML Frontmatter 破壊や排他漏れが起きる。専用 `sys_shared_board_*` が `executionRoots.agentHomeDir` を直接参照してミューテックス排他・Frontmatter 更新・WebSocket 通知を行うことで、どのプロジェクトを作業中でも全プロファイルが安全に共同編集できる。
5. **動的 `cwd` 切替でチャットセッションのみ再バインドし `card:*` セッションを分離維持する理由（`[D-1409]`）**:
   - *見送った代案*: `cwd` 切替時に `AcpServer` や全セッションを破棄・再起動する案。
   - *採用理由*: 全破棄すると旧リポジトリで自律実装中のカンバンカード（隔離 `ws-card-<id>` 上で稼働中）まで強制中断されてしまう。`BoardCoordinator` は元々カード単位で `targetWorkspaceDir` と `JjDriver` を解決できる構造（`[D-1323]`）を持つため、アクティブデフォルト `cwd` と `chat:*` セッションの `/workspace` のみを再バインドすることで、稼働中カードを一切壊さず無再起動プロジェクト切替が成立する。

---

## 7. `REQ-01` 〜 `REQ-10` と設計 ID（`[D-1401]` 〜 `[D-1424]`）の対応集計表

`90_status.md` の「REQ の実装・受け入れ」表における「対象設計ID」列への転記正本は以下の通りである。

| REQ ID | 対象設計 ID（`90_status.md` 転記用） | 主な詳細設計書 |
| :---: | :--- | :--- |
| **`REQ-01`** | `D-1407, D-1409, D-1410, D-1411, D-1416, D-1418, D-1419, D-1422, D-1423, D-1424` | `42_spec_web_ui_and_markdown.md`<br>`42_spec_acp_and_workbench_server.md` |
| **`REQ-02`** | `D-1409, D-1411, D-1416, D-1417, D-1418` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-03`** | `D-1403, D-1406, D-1408, D-1415, D-1416, D-1417, D-1419` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-04`** | `D-1403, D-1406, D-1407, D-1415, D-1416, D-1417, D-1419` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-05`** | `D-1401, D-1402, D-1403, D-1408, D-1412, D-1416, D-1417, D-1420` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-06`** | `D-1401, D-1402, D-1403, D-1406, D-1408, D-1412, D-1415, D-1416, D-1417, D-1419, D-1420` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-07`** | `D-1404, D-1407, D-1413, D-1416, D-1417, D-1421, D-1424` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-08`** | `D-1405, D-1414, D-1416, D-1417, D-1421, D-1422` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-09`** | `D-1410, D-1415, D-1416, D-1417, D-1423, D-1424` | `42_spec_domain_drivers_and_runtime.md`<br>`42_spec_acp_and_workbench_server.md`<br>`42_spec_web_ui_and_markdown.md` |
| **`REQ-10`** | `D-1401, D-1402, D-1404, D-1405, D-1409, D-1411, D-1412, D-1413, D-1414, D-1416, D-1417, D-1418, D-1421, D-1424` | 全 3 分割仕様書横断 |
