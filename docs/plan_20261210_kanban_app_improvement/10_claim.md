# 10_claim.md — 要望・背景・現行コード調査で特定した課題と不確実性（`acp_kanban_app` 実用改善＆不具合解消）

- **プラン**: `docs/plan_20261210_kanban_app_improvement/`
- **プロセス区分**: `Full`（`00_memo.md` の 6 課題を実現・解消するため、`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` の複数パッケージ横断でモデル解決優先順・ループ上限分離設定・自動承認制御・リアルタイム活動イベント・カンバン実行／自動レビュー状態機械および 3 ペイン Web UI を変更・拡張する計画）
- **作成日**: `2026-12-10`
- **基準ソース版**: Git `HEAD` commit `0fd86710adcff3882b6bd03631b38d42cdc4d866`（7 パッケージ構成、製品コード未コミット変更 `0` 件）
- **主根拠**:
  - 利用者の元要望メモ: [00_memo.md](./00_memo.md)
  - 現行アーキテクチャ・境界仕様: [docs/architect.md](../architect.md), [docs/ref_app.md](../ref_app.md), [docs/feature.md](../feature.md), [docs/cheatsheet/bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md)
- **関連文書**:
  - 利用場面・代表操作・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求一覧・受け入れ条件・検証範囲（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 当初の要望と背景

### 1.1 利用者の元要望メモ（`00_memo.md` 原文）

> # 問題点
>
> acp_kanban_app　を使っていて気になったところ
>
> ## 自動承認スイッチが欲しい
>
> - GUI 上で自動承認を設定、解除したい
>
> ## 選択モデルがわかりにくい、意図せぬモデルが使用される
>
> - モデル指定に不具合があるようだ
>   - 特にカンバンタスクでモデル未指定の場合、未指定時のモデル ollama-local/gemma4:12b になってしまう
>
> ### モデル指定期待値、優先順
>
> - 1 on 1 chat
>   - GUI 上モデル設定　> profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b
> - Group Chat
>   - profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b
> - カンバンタスク: 実行者
> 　　- タスクアサイン者設定 (profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b)
> - カンバンタスク: レビュー者
> 　　- レビューアサイン者設定　(profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b)
>
> ## エージェントループ上限が　64　は少ない
>
> - 特にカンバンタスクとしては少ない
> - UI　の設定値として指定したい
> - チャットとカンバンタスクで分けて設定できるとより良い
>
> ## tool やサブプロセス実行中の作業アイコン
>
> - グループチャットで発言してからツールコールに入ると「発言中」が表示されるが、無言でツールコールに入るとbotに作業中マークがつかない、
> - 今誰のターンかがわからず不便
>
> ## カンバンタスクでループ上限に達すると　Blocked　扱いになる
>
> - ループ回数を増やしてその状態にならないのが理想
> - もしそういう状況になってもそれはそれで納得できるが「続けて」ボタンなどで確認後ワンアクションで再開させたい
>
> ## カンバンタスクで review 後タスクが移動しない
>
> - タスクレビュー後、タスクカードが移動せず review にとどまっている
> - レビュー結果が書かれた感じもない
> - タスクが止まっているように見える
> - 不具合として調査

（※注記: 原文中の `ollama-local/gemma4:12b` / `gemma4:12b` は、`fm-agent-kernel` における組み込み既定モデル識別子 `local-ollama/gemma4:12b`［`ModelResolver.stage1DefaultModelId`］を指す。また `preffered` は `PersonaManifest.preferredModel`［`profile.yaml` の `preferred_model`］を指す。）

### 1.2 背景

先行プラン（`plan_20261208_kanban_workbench_renewal`）により、`acp_kanban_app` は左ペイン（Bot/Profile 一覧）・中央ペイン（シングル／グループチャット）・右ペイン（カンバン・共有テキスト・プロファイル設定・自己改善・ログ／プロセスの 5 タブ）を備えた 3 ペイン統合ワークベンチへと刷新された。

しかし、実運用の中で以下の 6 点の操作上のボトルネックおよびランタイム／UI 連携の不具合が顕在化した：
1. ツール実行承認を起動後に GUI から一括で自動承認 ON/OFF できない。
2. モデル解決の優先順位が期待と逆転・分断しており、カンバンタスクや 1on1 チャットで意図せず `local-ollama/gemma4:12b` が使われ、現在どのモデルがなぜ選ばれているかも画面から判別しにくい。
3. 1 ターンあたりのエージェントループ上限が CLI 固定の `64` ステップしかなく、調査・実装・テスト反復を伴うカンバンタスクでは不足し、UI からチャット用／カンバン用に分けて変更できない。
4. グループチャット等で Bot がテキストを出さず無言でツールコールやサブプロセス実行に入ると作業中インジケーターが点灯せず、誰のターンで何をしているか分からない。
5. カンバンタスクがループ上限に達した際、`Blocked` レーンに落ちて即座にワンアクションで継続再開（「続けて」）できない。
6. カンバンタスクが `Review` に入った後、自動レビューが走ってもカードが遷移せず、レビュー結果も画面上のどこにも表示されず停止しているように見える。

---

## 2. 対象利用者（ステークホルダー）

1. **マルチプロファイル対話・自律カンバン開発利用者（主対象）**:
   - 1on1 チャット、全員参加グループチャット、および担当者・独立レビュアーを割り当てたカンバンタスクを併用し、各プロファイルに設定した最適な LLM モデルと十分なループ上限のもとで、実装から自動レビュー・承認／差し戻しまで滞りなく自律進行させたい利用者。
   - 承認確認が頻繁に発生する作業局面では GUI スイッチひとつで自動承認を ON にし、慎重に確認したい局面では即座に OFF（手動承認）へ戻したい利用者。
2. **長尺カンバンタスクの監視・介入利用者**:
   - グループ議論中やバックグラウンド作業中に「今どの Bot のターンで、ツールやサブプロセスを実行中か」を一目で把握したい利用者。
   - 万一カンバンタスクがループ上限に到達して一時停止した際も、差分や状況を確認した上で「続けて」ボタンのワンアクションで即座に作業を継続させたい利用者。
3. **単体リポジトリ（Mode A: `--bot-home` 未指定）および CLI / 既存 API 利用者**:
   - `--bot-home` 未指定起動や既存 CLI オプション（`--model`, `--default-model`, `--max-steps`, `--permission-policy` 等）、既存 REST / ACP RPC 互換、および 7 パッケージ Pure-Wire・セキュリティ制約が壊れないことを前提とする利用者。

---

## 3. 現行 7 パッケージ実装との照合で特定した根本原因（事実確認 A）

現行コードベースを精査した結果、`00_memo.md` の 6 課題にはそれぞれ明確な実装上の根本原因が存在することを確認した。

| # | 課題領域 | 現行コードで確認した事実と根本原因（ファイル・シンボル根拠） |
| :---: | :--- | :--- |
| **1** | **GUI 自動承認スイッチ不在** | - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（`final String permissionPolicy`, `_handleIncomingRequest`）において、`permissionPolicy` は CLI `--permission-policy`（既定 `'interactive'`）で起動時に固定される不変フィールドであり、動的に変更するメソッド・REST API・UI トグルが存在しない。<br>- また、手動承認モード中に溜まった保留中リクエスト（`_pendingPermissions`）を、自動承認 ON 切り替えと同時に一括自動応答する処理もない。<br>- **技術的注意点**: カーネルの `ApprovalGate` で `'allow_always'` を返すとセッション／PID 内に恒久許可グラントがキャッシュされるため、後から自動承認スイッチを **OFF（解除）** にしても同一セッション内の同種ツールが素通りしてしまう。したがって「設定と解除」を正確に機能させるには、自動承認 ON 中の各リクエストには `'allow_once'` で自動応答する設計が必須となる。 |
| **2** | **選択モデルがわかりにくい／意図せぬ `gemma4:12b` 使用（複合 5 原因）** | 現行コードには以下の **5 つの独立した原因** が重なっている：<br>**① `ModelResolver` の優先順逆転と `personaFallbackModel` 単独スキップ**: `packages/agent_runtime/lib/src/model_resolver.dart`（`ModelResolver.resolveDetailed`）の優先順が `turnOverride > sessionSelected > cliExplicitModel (--model) > personaPreferredModel > personaFallbackModel > startupFallbackModel (--default-model) > local-ollama/gemma4:12b` となっており、`docs/ref_app.md` の起動例のように `--model local-ollama/gemma4:12b` を付けて起動すると全プロファイルの `preferred_model` / `fallback_model` が `--model` に上書きされる。さらに `_personaPreferredModel == null` のとき `_personaFallbackModel` が一切評価されずスキップされる実装になっている。<br>**② GUI トップバー `#session-model` の接続先セッション不一致**: `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（`KanbanAcpBridge.setModel`）は `personaId` / `contextId` を受け取らず、起動時に開いた未使用のプライマリセッション `_sessionId`（`default::chat:main`）のみを変更する。一方、1on1 チャット送信（`04_pane_center_chat.js` `submitChatMessage` → `sendChatPrompt`）は `default` 選択時も含め `chat:direct:<personaId>` の別セッションを使うため、**GUI の `#session-model` を変更しても 1on1 チャットにもカンバンタスクにも一切反映されない**（また GUI 設定を解除してプロファイル既定へ戻す選択肢もない）。<br>**③ 隔離カードワークスペース `ws-card-<id>` での `.env` / `models.json` 未検出**: `BoardEventBusRunner._executeCardImplementation` / `_executeCardReview`（`packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`）は `cwd: card.workspaceRoot`（`<targetRepoRoot>/.agent_os/ws/card_<cardId>`）でセッションを開くが、`LlmEnvLoader`（`llm_env_loader.dart`）・`ModelsConfigLoader`（`models_config.dart`）・`AcpServer.resolvePolicyForConfig`（`acp_server.dart`）は `sessionCwd/.agent_os/{.env,models.json}` しか見ず、親リポジトリ `<targetRepoRoot>/.agent_os/{.env,models.json}` を探索しない。加えて `PersonaInspectionService.listPersonas`（`persona_inspection_service.dart`）および `ContextGrowthRpcHandlers.onPersonaList`（`context_growth_rpc_handlers.dart`）はアクティブ `cwd` を渡さず `cwd: homeDir` 固定で検査し、検査失敗時にエラーを握り潰して `effectiveModel` を `local-ollama/gemma4:12b` にフォールバックさせている。<br>**④ `KernelBootstrap` の `modelValidator` 配線漏れ**: `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`KernelBootstrap.create` `final modelResolver = ModelResolver(...)`）が `effectiveModelPolicy.validateModel` ではなく `config.modelPolicy?.validateModel` を渡しており、`config.modelPolicy == null` の経路でポリシー検証が欠落する。<br>**⑤ カンバンレビュー者への `card.assignedModel` 誤適用**: `BoardEventBusRunner._executeCardReview` が `modelOverride: card.assignedModel` を渡しており、カードに実行者用モデルが指定されているとレビュアーのプロファイル設定まで上書きされる。 |
| **3** | **ループ上限 `64` 固定（チャット／カンバン分離設定不可）** | - `AcpServerConfig.maxStepsPerTurn`（`packages/agent_acp/lib/src/server/acp_rpc_params.dart`）および `AcpServer.customizeBootstrapConfig`（`acp_server.dart`）が CLI `--max-steps`（既定 `64`）の単一固定値を全セッション（チャット・カンバン実装・カンバンレビュー）へ一律適用している。<br>- また 1 ターンあたりのシステムコール上限 `maxSyscallCountPerTurn` が `config.maxSyscallsPerTurn ?? max(256, config.maxStepsPerTurn * 8)` で起動時固定されているため、ステップ上限だけを引き上げると先に `EDQUOT: SYSCALL_QUOTA_EXCEEDED` に突き当たる構造になっている。 |
| **4** | **無言ツールコール／サブプロセス実行中の作業アイコン欠落** | 以下の **2 つの不具合** が直列に発生している：<br>**① `GroupChatEvent` と Web UI のフィールド名不一致バグ**: `GroupChatOrchestrator`（`packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart` `GroupChatEvent.toJson`）は `speaking_state` イベントで `activity`（`'speaking'` / `'checking_intent'` / `'idle'`）、`botTurnCount`、`streamContextId` を送信しているが、受信側 `04_pane_center_chat.js`（`handleChatEvent`）は存在しない `payload.state`、`payload.botTurnsExecuted`、`payload.contextId` を参照している。そのためターン開始時の `speaking_state` が常に `'idle'` と誤判定され、**テキストチャンク（`agent_message_chunk`）が来るまで誰のターンか一切点灯しない**。<br>**② `tool_call` / サブプロセス実行状態の UI 非反映**: `04_pane_center_chat.js`（`appendSessionChatChunk`）は `sessionUpdate === 'tool_call'` / `'tool_call_update'` をイベントログ配列へ積むだけで `return` しており、`activityByPersona`（ツール実行中・`sys_spawn` 等のサブプロセス稼働中・実行中ツール名）を一切更新しない。結果として、Bot が無言でツールコールに入ると左ペインにもグループ参加者バーにもチャット欄にも作業中マークが表示されない。 |
| **5** | **カンバンタスクのループ上限到達時の `Blocked` 停止とワンアクション再開不在** | - **Mode A 経路**: `TaskBoundTurnRunner.runTurn`（`packages/agent_runtime/lib/src/task_bound_turn_runner.dart`）は `LeadAgent` が `MAX_STEPS_EXCEEDED`（`turnResult.ok == false`）を返すと無条件に `BoardCardState.failed`（UI 上 `Blocked` カラムの終端 `FAILED` バッジ）へ遷移させ、さらに `ActorSessionManager.runPrompt` は `isBotMode == false && !turnResult.isSuspended` のためスナップショットも保存しない。<br>- **Mode B/C 経路**: `BoardExecutionRunner.executeCardRun`（`board_event_bus_runner.dart`）は `SyscallErrorCode.edquot` により `BoardCardState.needsInput`（UI 上同じく **`Blocked` カラム**、`escalationReason: 'QUOTA_EXCEEDED'`）へ遷移させるが、① トークン予算超過とステップ上限到達（`MAX_STEPS_EXCEEDED` / `SYSCALL_QUOTA_EXCEEDED`）が区別されておらず、② カンバンカード本体・詳細ダイアログ・チャット通知カードのいずれにもワンクリックの **「続けて」ボタン** が存在しない（ダイアログを開いてテキスト入力欄に文字を入れて送信する複数手順が必要）。またレビュー中に `needs_input` になったカードを Resume した際、`_executeResumeAfterAnswer` が常に実装用の `_finalizeImplementationOutcome` を呼んでしまう不整合もある。 |
| **6** | **カンバン `Review` 後の停滞・レビュー結果欠落（複合 4 原因）** | 現行実装には以下の **4 つの欠陥** がある：<br>**① `_executeCardReview` の戻り値完全破棄**: `BoardEventBusRunner._executeCardReview`（`board_event_bus_runner.dart`）は `await BoardExecutionRunner.runSessionPrompt(...)` の戻り値を変数にすら受けず破棄している。そのため、レビュアー LLM が `sys_board_transition` を呼ばずにテキストでレビュー所見を出力して `endTurn` した場合や、`sys_board_transition` がエラーになったままターン終了した場合、あるいはランタイム／モデル／クオータエラーが発生した場合に、**カードは `review` のまま一切動かず、レビュアーの最終出力テキストも `card.discussionLog` やチャット通知へ一切保存されない**。<br>**② レビュアーのテスト実行等による自己承認ブロック罠**: `_executeCardReview` も `_attachCardRuntimeToConfig` を通じてレビュアーセッションに `CardImplementationTrackerHook` と編集系ツールを付与している。レビュアーがファイルを触るか `sys_exec` で一時生成物を伴うテストを実行するとレビュアー自身が `implementedByPersonaIds` に記録され、直後の `sys_board_transition(toState: "done")` が `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否された後、①により無言で `review` に取り残される。<br>**③ Web UI に `discussionLog`（レビュー結果・差し戻し履歴）の表示欄が存在しない**: `packages/agent_workbench/web/js/05_pane_right_kanban.js`（`renderCardEditorGovernance`）および `index.html` には `card.discussionLog` を描画する DOM が一切存在せず、また `ChatNotificationBridge._formatNotificationText`（`chat_notification_bridge.dart`）も遷移時のコメント（レビュー承認コメント・差し戻し理由）を通知本文に含めていない。そのため、仮に記録があっても UI 上「レビュー結果が書かれた感じが一切ない」。<br>**④ 自動レビュー状態と人間レビュー待ちの識別不能**: `reviewerPersonaId` 未設定（人間レビュー待ち）、自動レビュー実行中、自動レビュー判定未決／失敗による人間判断待ちがカード上で区別できず、手動での自動レビュー起動／再実行導線もない。 |

---

## 4. 解決方針と不確実性の仕分け（区分 A / 区分 B）

### 4.1 利用者判断が必要な未決事項（区分 B）の有無

- **未解決の区分 B**: **`0` 件**。
- **判定理由**:
  - `00_memo.md` において、4 つの利用文脈すべてに対するモデル解決優先順、自動承認の設定・解除、チャット／カンバン別のループ上限 UI 設定、無言ツールコール時の作業中アイコン・ターン表示、ループ上限到達時のワンアクション「続けて」再開、および `Review` 後停滞・結果欠落不具合の解消期待値が具体的かつ矛盾なく明示されている。
  - カンバン実行者のカード個別 `assignedModel` についても、「カード編集ダイアログで明示指定された場合は当該カードの実行者オーバーライドとして機能し、未指定（既定）の場合はタスクアサイン者のプロファイル優先順チェーンに従う（かつレビュアーには `assignedModel` を引き継がない）」ことで、既存機能の後方互換と `00_memo.md` の期待値が 100% 矛盾なく両立する。

### 4.2 設計工程（`PT-02` `fm-dev-architect`）へ引き継ぐ技術境界条件（区分 A）

1. **`A-01`（自動承認解除の即時性）**: GUI 自動承認 ON 中の `session/request_permission` 応答は、カーネル `ApprovalGate` に恒久キャッシュを残す `'allow_always'` ではなく **`'allow_once'`** を用いること（OFF 解除直後の次ツールコールから確実に手動承認バナーへ戻すため）。
2. **`A-02`（隔離 WS `ws-card-*` の親リポジトリ設定解決）**: `sessionCwd` が `<targetRepoRoot>/.agent_os/ws/<wsName>` 配下にある場合、`LlmEnvLoader` および `ModelsConfigLoader` が `<targetRepoRoot>/.agent_os/{.env,models.json}` を `<agentHomeDir>/.agent_os/*` より優先するプロジェクト設定として解決できるようにすること。
3. **`A-03`（1on1 GUI モデル設定のスコープ隔離）**: 1on1 チャットの GUI モデル選択（`sessionSelected`）は対象プロファイルの 1on1 セッション（`chat:direct:<personaId>` / Mode A `chat:direct:mode_a`）にのみ適用・解除可能とし、`chat:group` セッションや `card:*` セッションへ漏洩させないこと。
4. **`A-04`（`session/update` ルートキー制約の遵守）**: `acp_server_test.dart` の `allowedUpdateKeys` 厳格検査を壊さないよう、ツール／サブプロセス稼働メタデータを `session/update` に載せる場合は必ず `update['_meta']` 配下に格納すること。
5. **`A-05`（Pure-Wire `E3-4` と `web:embed` 同期）**: `packages/agent_workbench` は引き続き `agent_wire` のみに依存し、`web/**` と `kanban_ui_assets.dart` に `https?://` リテラルを 1 件も含めず、`embed_web_assets.dart --check` の決定論的一致を維持すること。
