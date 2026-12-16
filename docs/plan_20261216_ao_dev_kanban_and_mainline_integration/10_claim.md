# 10_claim.md — 要望・背景・サブエージェント比較と現行実装の構造課題（`ao-dev-kanban` 完成化＆カンバン自動本流マージ統合）

- **プラン**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- **プロセス区分**: `Full`（利用者確認済み `A1`：`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` の 5 パッケージ横断で、カンバンカード `done` 時の `jj new` 自動本流マージ＆中間 `empty` 掃除・コンフリクト対応ワークフロー、実行依存ゲート `dependsOnCardIds` と未着手カードの最新本流追従、`Kind: acceptance` の決定論的 `90_status.md` / `plan_index.md` クローズ、人間承認付きプラン複数 WP 一括 `squash` オプション、`ws-card-*` 自動アーカイブ回収および RPC/CLI/UI 露出を実装し、併せて `misc/skills/ao-dev-kanban/` を暫定版から完成版へ仕上げる計画）
- **作成日**: `2026-12-16`
- **基準ソース版**:
  - Git `HEAD` / `jj @-`: `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`, `main*`）
  - `jj @`: `947faf17`（`changeId=tqlovyyp`, `empty=true`）、`opId=f08c38392b9c`、未コミット変更 `0` 件、既存テスト `138` ファイル
- **主根拠**:
  - 利用者依頼およびヒアリング確定回答 `A1`〜`A4`（[90_status.md](./90_status.md) 基本情報に記録）
  - 事前検討共有ボード控え: [board_1797345971217.md](./board_1797345971217.md)
  - 現行カンバンスキル（暫定版）: [misc/skills/ao-dev-kanban/SKILL.md](../../misc/skills/ao-dev-kanban/SKILL.md), [templates_plan.md](../../misc/skills/ao-dev-kanban/references/templates_plan.md), [templates_receipt_90.md](../../misc/skills/ao-dev-kanban/references/templates_receipt_90.md)
  - 上流プロセススキル群（参照正本・無改変維持）: [misc/skills/ao-dev-framework/SKILL.md](../../misc/skills/ao-dev-framework/SKILL.md), [ao-dev-plan/SKILL.md](../../misc/skills/ao-dev-plan/SKILL.md), [ao-dev-implement/SKILL.md](../../misc/skills/ao-dev-implement/SKILL.md)
- **関連文書**:
  - 利用場面・代表シナリオ・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求定義・受け入れ条件・検証範囲（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 利用者の要望と背景

### 1.1 利用者が解決・実現したいこと

1. **`ao-dev-kanban` によるカンバンネイティブ開発フローの完成化**:
   - 上流 `misc/skills/ao-dev-*` シリーズ（`ao-dev-framework`, `ao-dev-plan`, `ao-dev-implement`, `ao-dev-explorer`, `ao-dev-reviewer`, `ao-dev-worker`, `ao-dev-acceptance` の 7 本）は単一の Ring 2 `LeadAgent` セッションが `sys_spawn` で Ring 3 子プロセスを統括するモデルで書かれている。
   - これを `acp_kanban_app.exe` の 3 ペイン統合ワークベンチ（グループチャット＋共有テキストボード＋カンバンボード）で活かすため、「グループチャット等で要件・方針が固まった後に `ao-dev-kanban` でタスク（カンバンカード）を一括起票し、各担当ペルソナと独立レビュアー／独立 `acceptance` ペルソナで自律完走するフロー」を、現在のたたき台・暫定版から実用完成版へ仕上げたい。
2. **カンバンカード `done` 時の本流未マージ・隔離ワークスペース残留問題の根本解決**:
   - 現行の `acp_kanban_app.exe` / `agent_os_daemon.exe` では、カンバンカードが独立レビューを通過して `done` カラムへ到達しても、実装されたコードや計画文書（`docs/plan_*/`、`progress/<cardId>.md`、`90_status.md`、`docs/plan_index.md`）が隔離ワークスペース `.agent_os/ws/card_<cardId>`（`ws-card-<cardId>`）上の隔離チェンジに留まったままで本流（メインワークスペースの `@`）へ一切マージされず、`ws-card-*` ディレクトリも残り続ける問題をシステム側で根本解決したい。
3. **サブエージェントとの構造差の解明**:
   - 「サブエージェントプロセス（`sys_spawn` の `workspace_worker`）も同じく Jujutsu の隔離 workspace を使って作業しているのに、なぜサブエージェントの成果は本流へ戻り、カンバンタスクの成果だけが本流へ戻らないのか」という構造上の理由を実コードに基づいて明確にしたい。

### 1.2 事前検討（`board_1797345971217.md`）の到達点と残課題

事前検討ボード（[board_1797345971217.md](./board_1797345971217.md)）において、フェーズ①として `misc/skills/ao-dev-kanban/` の初版作成および改訂 1（`e97dfab6`）が完了している。しかし、ランタイム側に自動本流統合機構が存在しないため、現行の `ao-dev-kanban/SKILL.md` 冒頭には**「`BoardCoordinator` によるカード `done` 時の自動本流統合フック実装までの暫定措置（未実装・機能拡張待ち）」**と明記されており、実運用で自律完走できない状態にあった。

さらに今回、現行 7 パッケージの実コードを横断精査した結果、単に `done` 時の自動マージフックを足すだけでは「グループチャットで複数カードを一括起票して依存順に自動進行させる」シナリオが成立しない **2 つの追加構造課題**（§3 詳述）が特定された。

---

## 2. 利用者の疑問への実コード根拠に基づく回答：なぜサブエージェントは本流へ戻り、カンバンカードは戻らないのか

結論から述べると、**サブエージェント（Ring 3）の隔離ワークスペース終了処理自体が自動で本流マージを行っているわけではなく、サブエージェントの外側には「`sys_wait` で完了を待ち受け、自身のアクティブトランザクションへ `sys_jj_integrate` → `sys_tx_squash` を実行する親 Ring 2 `LeadAgent`」が存在するのに対し、カンバンカードにはその親 `LeadAgent` が構造上存在せず、`BoardCoordinator.transitionCard` の `done` 遷移処理も競合検査・学習・通知で終了しているため**である。

実コードの各層を照合した厳密な構造比較を下表に示す。

| 比較軸 | サブエージェント（Ring 3 `sys_spawn` `workspace_worker`） | カンバンカード（`BoardCoordinator` / `card:<cardId>`） |
| :--- | :--- | :--- |
| **1. 隔離 WS の割当と基準チェンジ** | [`IsolateWorkerHost`](../../packages/agent_runtime/lib/src/worker/isolate_worker_host.dart)（L245-274）→ [`JjDriver.allocateWorkerWorkspace`](../../packages/agent_drivers/lib/src/jj/jj_driver.dart)（L382-397）→ [`JjWorkspaceManager.allocateWorkerWorkspaceLocked`](../../packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart)（L185-236）。<br>親 Ring 2 セッションの `JjTxContext` を `ensureActiveTransactionLocked` で `TxState.active` にしたうえで、親の作業チェンジ `W_lead`（`txContext.workingChangeId`）を親（`baseChangeId`）として `ws-<sessionShortId>-p<pid>` を作成する。 | [`WorkspaceTaskLedger.createCard`](../../packages/agent_runtime/lib/src/board/workspace_task_ledger.dart)（L892-955）→ [`JjDriver.allocateCardWorkspace`](../../packages/agent_drivers/lib/src/jj/jj_driver.dart)（L453-495）→ [`JjWorkspaceManager.allocateCardWorkspaceLocked`](../../packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart)（L285-320）。<br>本流 `@` を進めない非破壊解決 `resolveNonDestructiveBaseChangeIdLocked`（L31-74：本流 `@` が空なら `@-`、非空なら `@`）を `baseChangeId` として `ws-card-<cardId>` を作成する。本流側に `TxState.active` は作られない。 |
| **2. 作業完了時の WS 後片付け処理** | [`IsolateWorkerHost._cleanupChildWorkspaceAndComplete`](../../packages/agent_runtime/lib/src/worker/isolate_worker_host.dart)（L1549-1586）が子終了時に自動で `jjDriver.cleanupWorkerWorkspace(..., abandonChange: !ok)` を呼ぶ。<br>ただし [`cleanupWorkerWorkspaceLocked`](../../packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart)（L375-419）が行うのは、正常終了（`ok == true`）時のスナップショット取得・**`jj workspace forget`・ホストディレクトリ削除のみ**（異常終了時のみ `jj abandon`）であり、**この時点では子の `finalChangeId` はリポジトリ内の孤立ブランチに残っているだけで本流へは統合されていない**。 | [`WorkspaceTaskLedger.transitionCard`](../../packages/agent_runtime/lib/src/board/workspace_task_ledger.dart)（L3397-3511）および [`BoardCoordinator.transitionCard`](../../packages/agent_runtime/lib/src/board/board_coordinator.dart)（L621-666）が `toState == BoardCardState.done` を確定するが、**`archiveCard`（`ws-card-*` の `forget`・ディレクトリ削除）は一切呼ばれない**。[`BoardCoordinator.archiveCard`](../../packages/agent_runtime/lib/src/board/board_coordinator.dart)（L903-907）はメソッド定義が存在するだけで、自動呼び出しも ACP RPC 露出も存在しない。 |
| **3. 誰が本流へマージしているか（決定的差異）** | **外側に同期待機している親 Ring 2 `LeadAgent` が統合する**。<br>親 `LeadAgent`（[`ao-dev-framework/SKILL.md`](../../misc/skills/ao-dev-framework/SKILL.md) §3 Step 3 / [`ao-dev-implement/SKILL.md`](../../misc/skills/ao-dev-implement/SKILL.md) §4 Step I-3 & §6 Step I-7）は、同一ターン内で `sys_wait` により子の `workingChangeId` を受け取り、続けて **`sys_jj_integrate`**（[`JjStackedMergeOps.integrateIntoWorkingChangeLocked`](../../packages/agent_drivers/lib/src/jj/jj_stacked_merge_ops.dart) L235-372：`jj restore --from <workerChangeId> --into <anchorId>` → `jj edit <anchorId>` → worker チェンジを `jj abandon`）を実行して親 `W_lead` へ取り込み、最後に **`sys_tx_squash`**（人間承認ゲート `askUser`）で本流確定コミットへ圧縮する。 | **待機・統合する親 `LeadAgent` が構造上どこにも存在しない**。<br>1) カードは親プロセスの子ではなく、[`BoardEventBusRunner`](../../packages/agent_runtime/lib/src/board/board_event_bus_runner.dart) が駆動する独立常駐セッション `card:<cardId>`（および `:review`）である。<br>2) 起票元のグループチャット（`contextId == 'chat:group'`）は [`groupChatDeniedSyscalls`](../../packages/agent_runtime/lib/src/process_syscalls.dart)（L58-82, `[D-1407]`）により `sys_wait`・`sys_jj_merge`・`sys_jj_integrate`・`sys_tx_begin`・`sys_tx_squash` がすべて厳格に禁止されている。<br>3) さらに本流の `JjDriver` は通常 `TxState.readOnly`（非アクティブ）であるため、`integrateIntoWorkingChangeLocked`（L241 `if (txContext.state != TxState.active) return failure(NO_ACTIVE_TRANSACTION)`）をそのまま転用することもできない。 |
| **4. `done` 確定後のランタイム動作** | 親の `W_lead` → `sys_tx_squash` によってメインワークスペース（本流 `@` / `@-`）のファイルツリーと履歴に即時反映され、一時 WS も消滅する。 | `BoardCoordinator.transitionCard`（L642-664）は、① `done` 前の競合再検査、② `store.save` 永続化、③ `cardTransitioned` イベント＆チャット通知、④ `learningHooks.handleConfirmedTransitionLearning` で終了する。結果として、**カードは UI 上 `Done` でも、成果物は永久に隔離 `ws-card-<cardId>` と隔離 `workingChangeId` に閉じ込められたまま残る**。 |

この構造差により、カンバンフローでは人間や LLM の手作業に頼るのではなく、**デーモン（`agent_runtime` / `agent_drivers`）自身が `done` 確定後のシステム責務として本流 `@` への安全な自動マージ・プラン最終記録確定・`ws-card-*` 回収を担うアーキテクチャ** が不可欠となる。

---

## 3. 実コード精査で判明した 2 つの追加構造課題

`done` 時の自動本流マージに加えて、`acp_kanban_app.exe` で「グループチャットで計画〜WP〜受け入れカードを一括起票し、依存順に自律完走させる」ために解決すべき 2 つの構造課題が実コードから判明した。

### 3.1 追加課題 1：一括起票した `backlog` カードが古い `baseChangeId` に固定される問題

- **実コードの挙動**:
  1. [`WorkspaceTaskLedger.createCard`](../../packages/agent_runtime/lib/src/board/workspace_task_ledger.dart)（L900-908, L950）は、`autoStart: false`（`initialState: BoardCardState.backlog`）でカードを作成した時点でも、即座に `jjDriver.allocateCardWorkspace` を呼び出して**起票時点の本流 `baseChangeId` で `ws-card-<cardId>` を割り当て・固定**する。
  2. その後、先行カードが完了して当該カードが `ready -> in_progress` で実行開始される際、[`BoardEventBusRunner._executeCardImplementation`](../../packages/agent_runtime/lib/src/board/board_event_bus_runner.dart)（L354 → L1186-1196 `_ensureCardWorkspaceUpToDate`）は `jjDriver.updateStaleWorkspace(repositoryPath: wsRoot)`（`jj workspace update-stale`）を呼ぶだけであり、**最新の本流に対する `jj rebase` を行わない**。
- **発生する不具合**:
  - グループチャットで `Kind: plan`、`WP-1`、`WP-2`、`Kind: acceptance` を一括起票すると、全カードの `baseChangeId` が「計画策定前の古い本流リビジョン」に固定される。
  - その結果、`Kind: plan` が `done` になって本流へ計画文書一式（`30_requirement.md`, `40_specification.md`, `90_status.md`）をマージしても、次に走り出す `WP-1`（`parentTaskId == null` の独立ルートカード）の `/workspace` には計画文書が一切存在せず、`Kind: acceptance` からも各 `WP` が本流へ統合したコードや `progress/<cardId>.md` が見えない。
- **必要な解決**:
  - まだ作業を開始していない未着手ルートカード（`parentTaskId == null` かつ `workingChangeId` が `empty == true`）については、実行開始（ディスパッチ）時点で最新の本流ベースへ非破壊 `rebase` + `workspace update-stale` し、`card.baseChangeId` / `commitId` / `lastSyncedOpId` を最新本流に追従させる必要がある（一方、既に編集が入った非 `empty` の進行中独立カードは LLM 編集の SHA-256 CAS を壊さないよう勝手に rebase せず、`done` マージ時に統合する）。

### 3.2 追加課題 2：実行依存ゲート `dependsOnCardIds` の不在（手動 `ready` 昇格問題）

- **実コードの挙動**:
  - 現行 [`BoardCard`](../../packages/agent_domain/lib/src/board_card.dart) には、Stacked Changes（VCS ブランチ親子積層）を表す単一親フィールド `parentTaskId`（`String?`）しか存在せず、複数カードの完了・本流統合を待ち合わせる**実行順序依存フィールド `dependsOnCardIds`（`List<String>`）が存在しない**。
- **発生する不具合**:
  - `parentTaskId` は単一親しか持てないうえ、親がまだ `in_progress` でも子の作成・遷移自体はブロックしない系譜情報である。特に「並列実行した `WP-1` と `WP-2` の**両方**が `done` かつ本流統合済みになってから `WP-3` や `Kind: acceptance` を開始する」という N 対 1 待ち合わせを表現できない。
  - そのため現行 `ao-dev-kanban`（暫定版）では、後続カードをすべて `backlog` に留め、先行カードが終わるたびに人間またはチャット Bot が手動で `sys_jj_log` を確認して 1 枚ずつ `ready` に昇格させる必要があった。
- **必要な解決**:
  - `parentTaskId`（VCS Stacked Changes 系譜）とは明確に責務分離された実行依存ゲート **`dependsOnCardIds`** を導入し、① 循環依存の拒否、② 全依存カードが「`state == done` かつ本流統合済み」になるまでの `ready` / `in_progress` 遷移ブロック、③ 全依存カードが本流統合完了した瞬間の **`backlog -> ready` 自動昇格（および assignee 設定済み時の自動ディスパッチ）** をカーネル／ランタイムでネイティブ提供する。

---

## 4. 利用者ヒアリング確定回答（A1〜A4）と解決方針の全体像

計画策定にあたり、スコープおよび `board_1797345971217.md` §3.3(7) の全判断事項について利用者に確認を行い、以下の `A1`〜`A4` が確定済みである（[90_status.md](./90_status.md) 記録済み、未解決の区分 B = `0` 件）。

| 項目 | 確定した利用者判断（採用方針） | 採用理由と設計・要件への反映境界 |
| :--- | :--- | :--- |
| **A1: 区分・スコープ** | **`Full` 一括計画を採用**。<br>① カード `done` 時の自動本流マージ＋Finalizer＋`ws-card-*` 自動回収、② `dependsOnCardIds` 自動 `ready` 昇格＋未着手カードの最新本流追従、③ 承認付きプラン一括 `squash` オプション＋RPC/CLI/UI 拡張、④ `misc/skills/ao-dev-kanban/` 完成版改訂を一括で実装する。 | 一括起票カードの古い `baseChangeId` 問題と手動 `ready` 昇格の手間を同時に解消し、`acp_kanban_app.exe` でグループチャット検討後の一括起票から受け入れクローズまで自律完走させるため。既存の単一親 `parentTaskId` との責務分離・後方互換を維持する。 |
| **A2: 本流 `@` マージ方式・中間 `empty` 掃除・コンフリクト対応** | **本流 `@` とカード workspace を `jj new @ <workspace>` 相当でマージし、マージの結果途中に挟まった `empty` コミットは自動掃除（`abandon` / `simplify-parents` 等で除去）し、コンフリクトが起きた場合は適切なコンフリクト解消アクションへ遷移させる**。 | `jj` の First-Class Conflicts と多親マージの強みを活かし、本流 `@` に人間の編集中変更があっても破棄・阻害せずに統合しつつ、空コミットが履歴に挟まる汚染を防ぐため。コンフリクト時は自動リトライ暴走や本流作業ツリーのマーカー放置を防ぎ、明確なコンフリクト解消導線へ遷移させる。 |
| **A3: 各カード統合粒度とプラン完了一括 `squash` オプション** | **各カード `done` 時は自動マージ（Mode B/C・Workbench 既定 ON、独立レビュー通過で即統合、`Kind: acceptance` ヘッダで決定論的 Finalizer 発火）** としつつ、**プラン完了時に複数 WP のコミット群を 1 確定コミットへまとめる人間承認ゲート（`askUser`）付き `squash` オプションも今回実装する**。 | 開発進行中の各カード `changeId` ⇄ `commitId` の追跡性・可逆性と、プラン完了後に本流履歴を 1 コミットへクリーンにまとめたいニーズを両立するため。一括 `squash` は Ring 2 `sys_tx_squash` と同等の `askUser` 承認契約を維持し、無関係な人間コミットを巻き込まないガードを設ける。 |
| **A4: スキルディレクトリ常時マウント設定** | **今回の製品改修対象外（Out of Scope）**。<br>`--skills-dir misc/skills` 等の指定はユーザー側の起動・環境設定で運用解決する。 | 製品スコープを本流統合・依存実行エンジンと `ao-dev-kanban` スキル完成化に集中させるため（`ao-dev-kanban` 内の `/workspace/misc/skills/...` 直接読み取りフォールバック案内は維持する）。 |

### 設計工程（`PT-03` `fm-dev-architect`）へ引き継ぐ技術確認境界（区分 A）

1. **`jj 0.47.1` 実機挙動の裏取り連携（`PT-01` `fm-dev-cheatsheet`）**: 本流 `@` が `empty` の場合／非 `empty`（人間編集あり）の場合／fast-forward 可能な場合／競合発生時のそれぞれにおける `jj new` マージ、途中に挟まる中間 `empty` コミットの安全な除去手順（ブックマーク `main` や親子グラフを壊さない `abandon` / `simplify-parents` / 親付け替え手順）、コンフリクト発生時の安全な状態遷移・解消手順、および多親マージを含むプランコミット群の一括 `squash` 手順は、並列実施中の `PT-01` 実測チートシート（`docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md`）の結果を正として `40_specification.md` に落とし込むこと。
2. **ロック階層とトランザクション分離の厳守**: 承認（`done` 確定）と非同期本流マージを分離し、ロック取得順序は常に `Level 1 (_cardMutex) → Level 2 (JjDriver._mutex / JjRepositoryLockRegistry) → Level 3 (JjCliRunner)` を守り、`_cardMutex` 保持中に長時間処理や承認待ちを行わないこと。
