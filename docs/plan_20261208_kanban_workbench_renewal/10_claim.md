# 10_claim.md — 要望・背景・当初の課題と不確実性（`acp_kanban_app` 統合ワークベンチ全面リニューアル）

- **プラン**: `docs/plan_20261208_kanban_workbench_renewal/`
- **プロセス区分**: `Full`（`packages/agent_workbench` の 3 ペイン UI 全面再設計に加え、プロジェクト `cwd` 動的切り替え、プロファイル別シングルチャット分離とハイブリッド進行グループチャット、カンバン常時チケット編集・順列編集・要件分析＆タスク分解プレビュー起票・完了チャット通知＆次アクション連携、共有テキストボード、プロファイル CRUD、自己改善デバッグ進行モニターを実現するための `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` 横断の機能・プロトコル拡張）
- **作成日**: `2026-12-08`
- **基準ソース版**: Git `HEAD` commit `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`（`packages/**` 未コミット変更 `0` 件、7 パッケージ構成）
- **主根拠**:
  - 利用者の初回要望全文（下記 §1.1）
  - 事前要求検討・利用者合意記録（`U-01`〜`U-05`）: [acp_kanban_app_renewal_requirements.md](./acp_kanban_app_renewal_requirements.md)
  - 現行アーキテクチャ・境界仕様: [docs/architect.md](../architect.md), [docs/ref_app.md](../ref_app.md), [docs/ref_kernel.md](../ref_kernel.md), [docs/cheatsheet/bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md)
- **関連文書**:
  - 利用場面・代表操作・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求一覧・受け入れ条件・検証範囲（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 当初の要望と背景

### 1.1 利用者の初回要望（原文）

> 現在の acp_kanban_app は kernel no確認&デバッグ用ですがそれにしても使いづらく機能面で不満があります。現在の acp_kanban_app の実装、機能を確認の上、以下の要求を加味しながらリニューアルに向けて要求検討を行ってください。
>
> やりたいこと
> - プロファイルを切り替えてのチャット&エージェント実行
> - 要件を分析して他のプロファイルへの作業依頼を行う
> - プロジェクトディレクトリの切り替え、カレントディレクトリの表示
> - すべてのプロファイルが参加しているルームでのチャット、bot同士が意見交換をしながら検討(回数上限の設定あり)
> - ユーザーによる手動でのタスク追加と、その要件分析&タスク分解の実施
> - チャットからカンバンボードのタスク作成、タスク順列編集
> - チャット内とカンバンボードのどちらからでもタスク実行開始
> - チャットから開始したカンバンボードのタスクが完了したらチャットへ通知が飛び、それに応じたアクションができる
> - グループチャットの参加者全員が議論しながら書いたり読んだり消したりできる共有テキストボードの設置、アイディア出しや議論、議事録用
> - プロファイルの確認、編集、新規追加
> - 自己改善スキルの確認、進行状況(デバッグ用)
>
> UI要求
> - 基本 3ペイン、左(細め)botリスト、真ん中 チャット、右 カンバン、共有テキストボード
> - 真ん中はシングルチャットとグループチャットをタブで切り替え可能、モードが明確にわかるように見た目を変えると良い
> - 右はカンバン、共有テキスト、プロファイル設定、ログ等がタブで切り替えられる、チャットしながら変化していく項目はここに置く
> - 左は bot/profile リスト、現在選択している bot と現在発言しているボットそれぞれが確認できるインジケーター
> - 看板はカラムに 1項目、マトリクスにしない
> - タスクチケットの編集はダイアローグポップアップ
> - 登録後のタスクチケットもいつでも編集できること
> - 共有テキストはユーザーも編集可能、プレビュー表示で markdown 装飾表示に切り替え可能
> - 共有テキストは bot フォルダに保存、過去のリスト、呼び出し閲覧も可能

### 1.2 背景

`fm-agent-kernel` は先行プラン（Phase 1〜4 および 7 パッケージ再編リファクタリング）を経て、マルチペルソナ（`default` ＋ `profiles/<id>/`）、6 スロットコンテキスト合成、5 階層スキル探索と事後内省（`BackgroundJobScheduler` / `RetrospectiveRunner`）、永続カンバンボードと職務分掌（`BoardCoordinator` / `WorkspaceTaskLedger` / `SEGREGATION_OF_DUTIES_VIOLATION`）、二階層予算（`CardBudget` / `uncachedPromptTokens`）、および Pure-Wire 分離された `packages/agent_workbench`（`acp_kanban_app`）を備えている。

しかし、現行の `acp_kanban_app` は Phase 4 時点のカーネル動作確認用「仮アプリ」として最小限の 3 カラム画面を載せたものに留まっており、実際に複数のプロファイルと対話・議論しながら対象プロジェクトを切り替え、要件を分解してカンバンで自律実装・レビュー・スキル成長確認まで回す日常的ワークベンチ兼デバッグ環境としては操作性・機能面の双方に大きな隔たりがある。本プランでは、現行の Pure-Wire・セキュリティ・カーネル保護境界を 100% 維持したまま、`acp_kanban_app` とそれを支える ACP / Runtime / Drivers / Domain 層を全面リニューアルする。

---

## 2. 対象利用者（ステークホルダー）

1. **マルチプロファイル開発・議論ワークベンチ利用者（主対象）**:
   - 左ペインでプロファイルを切り替えながら 1 対 1 の相談・作業依頼を行ったり、全員参加のグループチャットで複数 Bot に多角的な議論（アイディア出し・設計検討・議事録まとめ）をさせ、共有テキストボードやカンバンボードへシームレスに成果を展開したい利用者。
   - 作業対象の `.jj` プロジェクトディレクトリ（`cwd`）をアプリ再起動なしで切り替え、要件分析・タスク分解プレビューからカンバン起票・順列整理・実行開始・完了通知からの承認／差し戻しまでを一貫して操作したい利用者。
2. **プロファイル設計者・カーネル／自己改善スキルデバッグ開発者**:
   - UI 上から新規プロファイル（`profile.yaml`, `SOUL.md`, `AGENTS.md`, `MEMORY.md`, アイコン等）を追加・編集して即座に挙動を試したい開発者。
   - 事後内省パイプライン（未蒸留ターンバッファ・アイドルタイマー・`ws-retro-<jobId>` 稼働状態・`noopReason`・スキル昇格／巻き戻し）や Ring 2 / Ring 3 プロセス稼働状況をリアルタイムに観測・手動トリガーしてカーネル挙動を検証したいデバッグ担当者。
3. **単体リポジトリ（`--bot-home` 未指定）起動利用者および既存 API 利用者**:
   - `--bot-home` を指定せずに `--cwd <repo>` で起動した際も破綻のない統一 3 ペイン UI（単一 `default` 縮退表示＋必要に応じた UI からの Bot フォルダ接続導線）で利用でき、かつ既存の CLI オプションや REST API・`_fm_agent_os/stack_*` 互換が壊れないことを求める利用者。

---

## 3. 現行 `acp_kanban_app` の実コード上の課題とギャップ整理

現行コードベース（`packages/agent_workbench/web/**`, `kanban_server.dart`, `kanban_acp_bridge.dart`, `packages/agent_domain/lib/src/board_card.dart`, `packages/agent_runtime/lib/src/**`, `packages/agent_acp/lib/src/server/**`）を調査して特定した構造的課題は以下の 9 点である。

| # | 領域 | 現行実装の事実（コード根拠） | 利用者の不満・課題として現れている限界 |
| :---: | :--- | :--- | :--- |
| 1 | **ペイン構成とインジケーター欠如** | `web/index.html` が「左: Chat & Team / 中: Kanban / 右: Persona & Growth」の固定 3 等分。Bot 選択はチャット入力欄下の `<select>` と右ペインのピルに分散。 | **現在どの Bot を選択中か、どの Bot が発言中／タスク実行中／内省中かが一目で分からない**。対話しながら右側のカンバンや資料を見る視線動線も不自然。 |
| 2 | **シングルチャット混線と履歴揮発** | `web/js/05_ws_and_init.js` が全 `session_update` チャンクを単一配列 `chatMessages` に追記し、ブラウザメモリのみで保持。 | プロファイルごとの個別チャット画面に切り替わらず、**裏で動いているカンバンタスク（`card:*`）の出力までチャット欄に混入**し、リロードで会話履歴が消える。 |
| 3 | **グループチャット不在** | `Team Room` サブタブ（`02_pane_chat_team.js`）は `teamRoomEvents`（ツール呼出・状態遷移ログ）のリスト表示のみ。 | 名前は Team Room だが実態はイベントログであり、**全プロファイルが同じルームに参加して自律的に意見交換・検討するグループチャットが存在しない**。 |
| 4 | **プロジェクト `cwd` 固定** | `KanbanAcpBridge`（`kanban_acp_bridge.dart`）の `final String cwd;` / `final String? botHome;` がプロセス起動時に固定。 | 作業対象のプロジェクトディレクトリ（`.jj` リポジトリ）を UI から切り替えられず、別プロジェクトを扱うたびにサーバー再起動が必要。 |
| 5 | **カンバンのマトリクス配置とチケット編集・順列変更不可** | 1. `web/styles.css` が 3 列×2 段折り返しグリッド＋下部常設詳細パネル。<br>2. `BoardCard`（`board_card.dart`）に順列項目がなく、`BoardRpcHandlers`（`board_rpc_handlers.dart`）にカードメタデータ更新・順列変更 RPC がない（既存の `Edit` ダイアログは `stack_edit` によるファイル書き換え用）。 | カンバンがマトリクス状で一覧性が低く、`needs_input` 以外の停止タスク（`blocked`/`conflict`/`failed`）も `backlog` や `review` に紛れている。**登録後のチケット内容を編集できず、優先順列の並び替えもできない**。 |
| 6 | **要件分析・分解とチャット⇔カンバン双方向通知の不足** | Bot 側は `sys_dispatch_card` と `sys_board_transition` のみ（`persona_board_syscalls.dart`）。カード完了時は `board_event` が飛ぶのみでチャット文脈と連動しない。 | 手動追加タスクや相談からの**要件分析＆サブタスク分解プレビュー起票**ができず、チャットから順列編集もできない。**チャット起点タスクの完了時にチャットへ通知カードが届かず、承認・差分確認・次タスク開始などの即応アクションが取れない**。 |
| 7 | **共有テキストボード不在** | 共有 Markdown ボード用の永続ストア、ACP RPC、Bot 用システムコール、内蔵 Markdown プレビュー UI のいずれも未実装。 | グループ議論でのアイディア出し・仕様整理・議事録を人間と全参加 Bot が共同で読み書き・消去し、Bot フォルダに保存して過去分から呼び出す場がない。 |
| 8 | **プロファイルが Read-Only 閲覧のみ** | `PersonaInspectionService`（`persona_inspection_service.dart`）と `04_pane_persona_growth.js` は `persona_list` / `persona_inspect` による閲覧と `context_reload` のみ実装。 | UI 上から**既存プロファイル（`profile.yaml`, `SOUL.md`, `AGENTS.md`, `MEMORY.md`, アイコン）の編集や新規プロファイル追加が一切できない**。 |
| 9 | **自己改善スキルの進行状況がブラックボックス** | `BackgroundJobScheduler`（`background_job_scheduler.dart`）内部には `_pendingBuffers`・`_idleTimers`・`_inFlightJobs`・`noopReason` があるが、`growth_timeline` は確定コミットと `conflictPendingJobs` しか返さず、`_fm_agent_os/reflect` も UI 未接続。 | デバッグ時に**「今どのプロファイルに未蒸留軌跡が溜まっているか」「内省ジョブが待機中／実行中か」「なぜスキル化されず `noop` になったか」が画面から分からず、手動内省トリガーも押せない**。 |

---

## 4. 解決に向けた仮説・事前合意と不確実性の整理

### 4.1 事前要求検討で解消・確定した設計判断（`U-01`〜`U-05`）

要求検討段階において仕様の分岐となり得た 5 つの論点は、利用者との事前合意（[acp_kanban_app_renewal_requirements.md](./acp_kanban_app_renewal_requirements.md) §5 および [90_status.md](./90_status.md) 記録済み）により以下の通り確定している。

1. **`U-01`（グループチャットの発言進行方式）**:
   - 単純メンション式（指名忘れで会話が途切れる不確実性）と単純ラウンドロビン（指名と無関係な順番で不自然になる問題）の双方を解消するため、**「基本は `@mention` 指名連鎖で進め、メンション指名なしで会話が止まった際はラウンドロビンで他プロファイルに口を挟みたい要素があるかを確認し、あれば発言（さらにメンションがあれば連鎖復帰）、なければ無言 `PASS`（他全員 `PASS` で自然収束）」** というハイブリッド方式を採用し、常に発言回数上限（`maxBotTurns`）を強制する。
2. **`U-02`（要件分析＆タスク分解の起票方針）**:
   - チャット相談からの分解・手動追加タスクからの分解ともに、意図しない大量カード起票を防ぐため **分解サブタスク案をプレビュー提示し、ユーザーの確認・微調整を経てカンバンへ反映する方式** とする（単発の明確な即時作成指示での直接カード作成は維持）。
3. **`U-03`（カンバンカラム構成）**:
   - マトリクス配置を禁止し、入力待ちや問題停止タスクが一目で分かる独立カラム **`Blocked`**（`needs_input`, `blocked`, `conflict`, `failed` を集約）を設けた **横 1 列 6 カラム構成（`Backlog` / `Ready` / `In Progress` / `Blocked` / `Review` / `Done`）** とする。
4. **`U-04`（共有テキストボードの保存と履歴範囲）**:
   - Bot フォルダ内に **複数 Markdown ファイルとして保存し、過去リストからの呼び出し・閲覧・編集・Markdown 装飾プレビュー切替を可能** とする。ファイル内のリビジョン履歴比較管理は今回の対象外とする。
5. **`U-05`（`--bot-home` 未指定時の扱い）**:
   - マルチプロファイル前提の 3 ペイン UI に統一し、`--bot-home` 未指定起動時は単一 `default` プロファイルの縮退表示（＋UI からの Bot フォルダ選択・初期化導線）としつつ、既存 CLI / REST API 後方互換を維持する。

### 4.2 技術的不確実性と境界条件の確認状況（区分 A / 区分 B）

- **利用者判断待ち事項（区分 B）**: 上記 `U-01`〜`U-05` の確定および既存の検証・非機能規律により、未解決の区分 B は **`0` 件** である。
- **設計へ引き継ぐ技術境界条件（区分 A）**:
  1. `E3-4` の機械検査（`stage3_architecture_and_purity_test.dart`）における `packages/agent_workbench/web/**`・単一生成 `kanban_ui_assets.dart` の `https?://` 完全ゼロ制約と内蔵 Markdown レンダラ／アイコン Data URI の両立条件。
  2. `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` による `card.md`・`profiles/`・他ペルソナ記憶の直接改ざん防止を維持したまま、専用システムコール／ホスト管理 RPC で共有テキストボード共同編集とプロファイル CRUD を安全に提供する境界。
  3. 稼働中（`in_progress`）カードのダイアログ編集時における `WorkspaceTaskLedger` ミューテックス排他と職務分掌（`implementedByPersonaIds` 不変保護）の整合条件。
  - これらはいずれも現行 7 パッケージの実コード照合により事実関係を確認済みであり、詳細は [30_requirement.md](./30_requirement.md) §6 に整理して設計工程（`PT-02` `fm-dev-architect`）へ引き継ぐ。
