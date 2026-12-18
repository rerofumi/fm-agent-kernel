# 00. 共有ボード報告（計画入力）— `board_1797599074349`

- **入力元（利用者指定）**: `E:\ao_bots\shared_boards\board_1797599074349.md`
- **ボード ID**: `board_1797599074349`
- **タイトル**: 「ユーザーが作ったタスクカードが実行できない / Notes 2026-12-18」
- **確認日**: `2026-12-18`
- **利用者追加要求**: 「kanban app の 1on1/group chat における新しいセッションを開始する手段の追加」

> 本ファイルは、`/workspace` 外の共有ボード原文を計画入力として要約・転記したものである。原文の実装調査・仕様整理・QA 見解の要点を保持し、計画の根拠として参照する。

---

## 1. 報告された現象と不具合（実コード調査済み）

1. **課題 1（P0-2 / 主因・UI と状態遷移の仕様ギャップ）**: `ready` 状態のカードを UI の「開始／実行開始」から起動できない。
   - `packages/agent_workbench/web/js/05_pane_right_kanban.js` の `startOrResumeCard` は Bot モード時に現在状態に関わらず `POST /api/board/transition` へ `toState: 'ready'` を送る。
   - `packages/agent_kanban/lib/src/domain/board_state_machine.dart` は `card.state == toState` の自己遷移を `ECONFLICT: INVALID_BOARD_TRANSITION`（`Card "<id>" is already in state "ready".`）で拒否する。
   - `packages/agent_kanban/lib/src/ledger/board_transition_pipeline.dart` の `AutoDispatchTransitionSubscriber` は `ready` への遷移時（または rework / `paused -> in_progress`）のみ自動ディスパッチを発火する。
   - 結果として、`ready` のまま未実行で滞留したカードには UI から `backlog` へ戻す導線も既存 RPC の `dispatchNextReady: true` を呼ぶ導線もなく、UI 上から二度と実行開始できない。

2. **課題 2（P0-1 / UI エラー表示バグ）**: HTTP 409 をすべて「依存未充足」と誤表示する。
   - `05_pane_right_kanban.js` に `err.reason === 'UNMET_CARD_DEPENDENCIES' || err.status === 409` で「依存未充足により開始できません」と表示する分岐がある。
   - `INVALID_BOARD_TRANSITION` 等の 409 すべてに誤った見出しが付き、原因誤認を招く。

3. **課題 3（P1-1 / 上流要因・要追試）**: 新規作成カードが自動ディスパッチされず `ready` のまま滞留する経路がある。
   - `board_create` / `CardCrudService.createCard` は `autoStart: true` かつ `assigneePersonaId != null` のときのみ `enqueueAutoDispatch` を呼ぶ。Bot モードで `autoStart: true` かつ担当未設定のまま `ready` 作成されると誰も実行しない。
   - `updateCard` で後から `assigneePersonaId` を設定しても `enqueueAutoDispatch` は発火しない。
   - daemon 再起動等でインメモリの実行キュー（`BoardEventBusRunner._queuedCardEvents`）が消失し、`ready` カードが取り残される経路がある（起動時復元での再 enqueue がない）。

4. **課題 4（P1-2 / Bot 可視性の欠落）**: ペルソナからカードの `description` / `acceptanceCriteria` / `discussionLog` を読めない。
   - `packages/agent_kanban/lib/src/syscalls/board_syscall_descriptors.dart` の `sys_board_list` 返却サマリに `description`・`acceptanceCriteria`・`discussionLog` が含まれない。
   - `packages/agent_kanban/lib/src/syscalls/persona_board_syscalls.dart` のペルソナ向けボード syscall に単一カード詳細を取得する `sys_board_get` / `sys_board_show` が存在しない。
   - そのため UI で説明・受入条件を記入していても Bot から本文が参照できず「空に見える」誤診が起きた。

---

## 2. 報告された修正方針・QA 不変条件

### 2.1 本質的な不変条件

**「`state == ready` かつ `assigneePersonaId != null` かつ依存充足のカードは、UI/API から必ず実行開始できる」** を回帰テストで固定する。今回の不具合はこの不変条件が破れていたことが根因である。

### 2.2 課題 1（`ready` カードの開始）

- 自己遷移禁止（`INVALID_BOARD_TRANSITION`）は状態機械の正しい防御なので緩めず、**明示ディスパッチ経路**を新設して解く（`board_dispatch` RPC / `sys_board_dispatch` 相当）。
- 必須確認ケース:
  1. `ready` → dispatch → `in_progress`（＋ `enqueueAutoDispatch` 発火）
  2. 実行中（`in_progress` 等）の再 dispatch → no-op（二重 enqueue しない。`isCardActive` / キュー済みを確認）
  3. `done` / `blocked` / `conflict` 等の非 ready への dispatch → `EINVAL` / `ECONFLICT` で副作用ゼロ
  4. `dependsOnCardIds` 未充足 → `ECONFLICT: UNMET_CARD_DEPENDENCIES`
  5. Bot モードで `assigneePersonaId == null` → 明示エラー（`MISSING_ASSIGNEE_PERSONA` 等）
- `paused` の UI 分岐は `toState: 'in_progress'` とする。`board_state_machine.dart` で `paused -> inProgress` は許可遷移済みであり、`AutoDispatchTransitionSubscriber` も同契約で発火する。
- チャットペインの完了通知カード内「次の Ready タスクを開始」ボタン（`04_pane_center_chat.js`）も同じ `toState: 'ready'` 送信を行っているため、UI 修正範囲に含める。

### 2.3 課題 2（409 の誤表示）

- 分岐は HTTP status ではなく **`err.reason` を主キー** にすること。
- 既知 reason を列挙して個別文言にし、未知 reason は `reason + message` の汎用表示へフォールバックする。
  - 既知例: `UNMET_CARD_DEPENDENCIES`（依存未充足） / `INVALID_BOARD_TRANSITION`（状態遷移不正・自己遷移含む） / `CARD_NOT_READY` / `CARD_HAS_CONFLICTS`（競合） / `CARD_ACTIVE`（実行中相当） / `MISSING_ASSIGNEE_PERSONA` / `SEGREGATION_OF_DUTIES_VIOLATION` / `CARD_NOT_FOUND` 等（実コードの返却 reason を一次確認して一覧化）。
- 「誤った原因を表示しない」こと自体を回帰テストに含める。

### 2.4 課題 3（`ready` 滞留の根絶）

- `autoStart: true` かつ `assigneePersonaId == null`（Bot モード）の作成は、サイレントに `ready` を残さない。
  - 方針: **API バリデーションで `EINVAL: MISSING_ASSIGNEE_PERSONA` を返し副作用ゼロ**に一本化する。UI 側も作成ダイアログで `autoStart` ON かつ担当未選択を事前検証する。
- daemon 再起動時は `restoreAndReconcile` 後に `ready`＋担当あり＋依存充足＋未実行（active/queued でない）のカードを再 enqueue する。再起動シミュレーション（coordinator 再生成 → `ready` カード）を E1 に含める。
- `paused`（`in_progress` からの復元降格を含む）や `needs_input` は既存どおり自動再開しない（ユーザー操作で再開する）。

### 2.5 課題 4（Bot から本文が見えない）

- Read-Only・`[read]` 権限の `sys_board_get(cardId)` を新設する。`sys_board_list` は一覧サマリのまま維持する。
- `discussionLog` は既定で直近 N 件（既定 20、1..100）に制限し、`discussionTotalCount` / `discussionTruncated` を返す。
- 秘密情報が混入し得るため `SecretRedactor` を通す（既存 syscall と同様）。
- `description` / `acceptanceCriteria` / `discussionLog` が Kernel I/O Cap を超える場合は省略を明示する。
- 「本文は `sys_board_get` で読める」ことをスキル／ペルソナ向けドキュメントへ明記する。

### 2.6 優先度・検証方針（報告時点）

- **P0**: 課題 1（起動不能）＋課題 2（誤誘導表示）。ユーザー操作を直接ブロックするため最優先。
- **P1**: 課題 3（サイレント滞留の防止）、課題 4（可視性）。
- 根因は「UI ボタン → `/api/board/transition` → 状態機械 → dispatch」の結合（E2）テストが無かったこと。修正時は RPC レベル以上の結合テストを追加し、UI 文言も回帰対象にする。
- Web UI 変更時は `mise run web:embed`（または `embed_web_assets.dart`）で `kanban_ui_assets.dart` を再生成し、`mise run web:check` で一致確認する。
- `api()` エラー整形（`01_state_and_api.js`）は既に `err.reason`・`err.code`・`err.data.unmetDependencyCardIds` をパース済みなので、`err.reason` をそのまま主キーに使える。

---

## 3. 利用者追加要求（セッション開始手段）

- 対象: `acp_kanban_app`（`packages/agent_workbench`）の 1on1 チャット（シングルチャット）およびグループチャット。
- 要求: 現在の会話とは独立した新しいセッションを開始する手段（UI 操作・サーバー API・daemon 側のセッション文脈リセット）を追加する。
- 期待する利用者体験: 実行中でないときに操作すると、現在の表示履歴がクリアされ、LLM の文脈（セッションスナップショット）も初期化された状態で次のメッセージを送れる。誤操作防止の確認と、実行中の拒否（先にキャンセル）を備える。
- 詳細設計は `42_spec_chat_new_session.md` を参照。
