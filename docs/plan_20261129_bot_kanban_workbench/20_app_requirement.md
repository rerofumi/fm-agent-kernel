# 20_app_requirement.md — 利用場面・代表操作・成功結果・スコープ定義（マルチペルソナ仮 Bot ＆ カンバン統合ワークベンチ）

- **プラン**: `docs/plan_20261129_bot_kanban_workbench/`
- **当初要望・背景**: [10_claim.md](./10_claim.md)
- **詳細要求・受け入れ条件（正本）**: [30_requirement.md](./30_requirement.md)
- **マスター計画参照**: [`docs/plan_20261129_profiles_and_skills/00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md)
- **進捗正本**: [90_status.md](./90_status.md)

---

## 1. 対象環境・起動形態・前提条件

- **実行 OS**: Windows 11 (64-bit) — `sys_exec` の Win32 Job Object FFI（`kernel32.dll`）および NTFS パス正規化・シンボリックリンク検査を含む。
- **ツールチェイン**:
  - `mise` + Dart SDK `3.14.1`（Pub Workspaces 4 パッケージ構成: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`）
  - Jujutsu (`jj`) `0.46.0`（colocated リポジトリ、`workspace add --no-colocate`、`--ignore-working-copy` / `--at-op`、First-Class Conflicts 対応）
- **対象エントリーポイント・バイナリ（`dart run` と単体 AOT `.exe` の両対応）**:
  1. **開発・即時確認用の `dart run` 起動（利用者要望の主形態）**:
     - `mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo> [--cwd <targetRepo>] [--port 8765] [--no-open-browser] [--model <provider>/<model>] [--default-model <provider>/<model>]`
     - `--bot-home` 省略時は既存の単体リポジトリカンバン（モード A）として起動。
  2. **単体 AOT `.exe` 3 本（SDK 除外環境での単体配布・実行対応維持）**:
     - `build/agent_os_daemon.exe`（ACP v1 `stdio` JSON-RPC 2.0 サーバー）
     - `build/acp_cli_client.exe`（対話 REPL・バッチ実行・`context inspect` クライアント）
     - `build/acp_kanban_app.exe`（`dart run` と同一ソース・同一オプションで起動する Pure-Wire 仮 Bot ＆ カンバン統合 HTTP/WebSocket サーバー）
- **ネットワーク・UI 実行環境**:
  - サーバーは `InternetAddress.loopbackIPv4`（`127.0.0.1`）にのみバインドし、起動完了時に `KANBAN_READY url=http://127.0.0.1:<port>/` を標準出力へ出力する。
  - クライアントはローカル PC 上のモダン Web ブラウザ（Edge / Chrome / Firefox 等、または自動試験の HTTP + WebSocket クライアント）とし、外部 CDN やインターネット接続なし（完全オフライン）で全 UI が描画・操作できる。
- **LLM プロバイダ・リポジトリ前提**:
  - 計 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`）の既存ドライバとプロンプトキャッシュ最適化を維持する。
  - Bot ホーム（`agentHomeDir`）および作業対象ディレクトリ（`targetWorkspaceDir`）の双方に `.jj` リポジトリが存在することを必須とする。

---

## 2. 代表利用シナリオ（現行動作 vs 変更後の成功結果）

### シナリオ S1: `dart run` / `.exe` による仮 Bot アプリ HTTP サーバー起動・Bootstrap 誕生対話・代表 Bot チャット ＆ `@persona` メンション相談（`REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`）
- **利用者・場面**: 利用者が Phase 1〜3 で実装したマルチプロファイル・Bot モードを手元のブラウザで動かすため、コマンドラインから仮 Bot ＆カンバン統合サーバーを起動する。
- **代表入力・操作**:
  1. 空の `jj` リポジトリ `newBotRepo`（`SOUL.md` 未作成）に対し、`mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <newBotRepo> --port 8765` を実行して `http://127.0.0.1:8765/` を開く。チャット欄で希望するパートナー像を伝え、初期プロファイルを確定させる。
  2. 専門サブ Bot（`profiles/architect/`, `profiles/implementer/`, `profiles/reviewer/`）を備えた `botRepo` でサーバーを起動し、ペイン ①（Bot Chat & Team Room）から代表 Bot（`default`）へ通常メッセージを送り、続けて `@architect このモジュールの責務分割をどう思う？` のように `@<personaId>` メンション付きメッセージを送信する。
- **現行動作**:
  - `acp_kanban_app` に `--bot-home` オプションがなく、チャットペインもペルソナ選択・メンション機構も存在しないため、CLI 単発セッション以外でマルチプロファイル対話や Bootstrap を画面確認できない。
- **変更後の成功結果**:
  1. `dart run` と `acp_kanban_app.exe` のどちらでも同じオプションで `127.0.0.1` HTTP/WebSocket サーバーが立ち上がり、`SOUL.md` 不在時はペイン ① に Bootstrap（誕生）モード案内が表示され、対話から `sys_persona_bootstrap_commit` が実行されると `{SOUL, AGENTS, MEMORY}.md` と `[genesis:default]` が確定してそのまま通常代表 Bot チャットへ移行する。
  2. 通常チャットは `SessionKey('default', 'chat:main')` へ、`@architect ...` メンション（または UI 上の宛先ペルソナ選択）は `SessionKey('architect', 'chat:main')` へルーティングされ、1 本の WebSocket ストリーム上で各発言に `personaId` / `runPhase` バッジが付与されて混線なくリアルタイム表示される。

### シナリオ S2: 代表 Bot からの `sys_ask_persona` 同期相談・`sys_dispatch_card` カード起票と `BoardEventBus` 自動実行（`REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`）
- **利用者・場面**: 利用者がペイン ① で代表 Bot に「認証トークン検証バグを調査して修正カードを切り、実装を進めておいて」と依頼する。
- **代表入力・操作**:
  1. 代表 Bot がまず `sys_ask_persona(personaId: "architect", question: "...")` を呼び出して設計方針を同期確認する。
  2. 続いて代表 Bot が `sys_dispatch_card(title: "...", description: "...", acceptanceCriteria: "...", assigneePersonaId: "implementer", reviewerPersonaId: "reviewer", targetWorkspaceDir: "<repo>", autoStart: true)` を呼び出し、利用者へ「カードを起票して `implementer` に着手させました」と即時応答を返す。
  3. 裏で `implementer` が作業している最中に、利用者がペイン ① で代表 Bot に追加の質問チャットを送る（`local-ollama` 並列度 `1` 環境を含む）。
- **現行動作**:
  - `sys_ask_persona` も `sys_dispatch_card` も `BoardEventBus` も存在せず、また `KanbanAcpBridge` は単一セッション FIFO のため、カード実行中は別セッションの対話を並行処理できない。
- **変更後の成功結果**:
  1. `sys_ask_persona` は `architect` の人格・スキルカタログを持つ短命 Read-Only セッション（書き込み・コマンド実行・再帰 `sys_ask_persona` 禁止）を `ExecutionPriority.high` で実行して見解を代表 Bot へ返し、Team Room タイムラインにも相談ログが可視化される。
  2. `sys_dispatch_card` により `<botRepo>/board/cards/<cardId>/card.md` と隔離 `jj workspace`（`ws-card-<cardId>`）が即座に作成され、`BoardEventBus` が `implementer` のカードセッション `SessionKey('implementer', 'card:<cardId>')` を `ExecutionPriority.normal` で自動起動してペイン ②（Kanban Board）上でカードが `ready -> in_progress` へリアルタイム移動する。
  3. カード実行中でも利用者のチャット（`ExecutionPriority.high`）はブロックされず、並列度 `1` のローカル LLM でも現在の 1 ステップ完了直後に優先割り込みで即座に返答される。

### シナリオ S3: サブ Bot 実装 → 独立レビュー → 職務分掌ガードによる自己承認ブロック ＆ 差し戻し上限エスカレーション（`REQ-02`, `REQ-04`, `REQ-05`, `REQ-07`）
- **利用者・場面**: `implementer` がカード実装を終えて `review` レーンへ進み、独立した `reviewer` ペルソナまたは人間がレビュー・承認・差し戻しを行う場面。
- **代表入力・操作**:
  1. `implementer` がカードのワークスペース内でファイルを編集（または `WorkspaceWorker` の変更を `integrate_worker` 統合）してターンを完了する。
  2. **不正操作テスト**: 実装に関与した `implementer` 自身が `sys_board_transition(cardId, toState: "done", ...)` を呼び出して自己承認を試みる。
  3. **差し戻し境界テスト**: 独立レビュアー `reviewer` が不備を見つけて `review -> in_progress` 差し戻しを実行する。上限（`maxReworks: 3`）に達するまで差し戻しが繰り返された場合の挙動を確認する。
  4. **正当な承認**: 修正完了後、実装に関与していない `reviewer` ペルソナ（またはペイン ② で `jj diff` を確認した人間 `actorType: human`）が `review -> done` を実行する。
- **現行動作**:
  - `implementedByPersonaIds` の自動追跡も遷移主体チェックもなく、どの主体からでも状態を `done` に変更できる。差し戻し回数カウントや自動エスカレーションもない。
- **変更後の成功結果**:
  1. カードワークスペースへ変更を加えた時点でカーネルが `card.implementedByPersonaIds` に `implementer` を自動記録する（Bot による `card.md` 直接書き換えでの改ざんも不可）。
  2. `implementer` 自身による `review -> done` 遷移は **`EPERM: SEGREGATION_OF_DUTIES_VIOLATION`** で機械的にブロックされ、カードは `review` に留まる。
  3. 1〜2 回目の差し戻し（`reworkCount < maxReworks`）では `reworkCount` が加算されて `in_progress` 再作業が走るが、**3 回目の差し戻し（`reworkCount == maxReworks == 3`）到達時** には無限ループを防ぐため `in_progress` ではなく自動的に **`needs_input`** へ遷移し、人間へエスカレーションされる。
  4. 実装に関与していない `reviewer` ペルソナまたは Web UI 上の人間承認操作では `review -> done` が成功し、成果が確定する。

### シナリオ S4: `needs_input` 質問への Web UI からのインライン回答と作業 Resume（`REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`）
- **利用者・場面**: カードを実行中のサブ Bot が仕様の選択肢に遭遇し、`sys_request_input(question, options, contextSummary)` を呼んで判断を仰ぐ場面。
- **代表入力・操作**:
  1. `implementer` が `sys_request_input(question: "タイムアウト時の既定動作はどちらにしますか？", options: ["即時エラー返却", "1回リトライ"], contextSummary: "...")` を実行する。
  2. ペイン ② の該当カードに `needs_input` バッジと質問・選択肢ボタン・調査要約が表示される。利用者が選択肢をクリック（または補足テキストを入力）して「回答して再開（Resume）」を押す。
- **現行動作**:
  - Phase 3 で CLI / ACP レベルの `_fm_agent_os/session_resume` は実装されたが、カンバンカード状態（`card.md` の `pendingInput`）との連動および Web UI 上での質問表示・回答送信フォームが存在しない。
- **変更後の成功結果**:
  - `sys_request_input` 実行によりカード状態が自動的に `needs_input` となり、`card.md` の `pendingInput` に質問・選択肢・対象 `SessionKey` が永続記録されて実行スロットが解放される。
  - Web UI から回答を送信すると `_fm_agent_os/board_answer_input` 経由で保存済みセッション履歴と同一カードワークスペースが復元され、カードが `in_progress` に戻って質問前の文脈を完全に保ったまま作業が完走する。

### シナリオ S5: カンバン永続化（`board/cards/<cardId>/card.md` ＆ モード A `.json`）とサーバー／デーモン再起動復元（`REQ-01`, `REQ-06`）
- **利用者・場面**: 複数カード（`backlog`, `in_progress`, `needs_input`, `review`, `done` および親子 `parentTaskId` を持つ Stacked Changes カード群）が存在する状態で、PC 作業中断や設定変更のために仮 Bot HTTP サーバー（および子 `agent_os_daemon`）を停止・再起動する場面。
- **代表入力・操作**:
  1. カードを作成・編集・一部 `needs_input` 停止させた状態で、`acp_kanban_app` を `Ctrl+C` または `POST /api/shutdown` で終了させる（または `in_progress` 途中のクラッシュ後を模擬する）。
  2. 再度 `dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo>`（またはモード A `--cwd <targetRepo>`）を起動してブラウザを開く。
- **現行動作**:
  - シャットダウン時の `StackedTaskManager.dispose()` が全カードの `jj workspace` を削除してしまい、メモリ上の `StackedTaskRegistry` も消滅するため、再起動するとボードが空に戻る。
- **変更後の成功結果**:
  - モード B/C では `<botRepo>/board/cards/<cardId>/card.md`、モード A では `<targetRepo>/.agent_os/kanban/cards/<cardId>.json` に全カード状態が保存されており、終了時も未完了カードの `jj workspace` は削除されず保持される。
  - 再起動時に永続ファイルと `jj workspace list` が自動突合され、全カード・親子依存関係・`jj diff`・保留質問（`pendingInput`）が欠損なく復元される。前回終了時に `in_progress` だったカードは安全に `paused` 状態で復元され、UI からそのまま再開できる（モード A でも対象リポジトリのコミット履歴を一切汚さず復元される）。

### シナリオ S6: 二階層実行予算（`CardBudget` / `uncachedPromptTokens` と代表 Bot 調整予算の分離）（`REQ-03`, `REQ-07`）
- **利用者・場面**: 代表 Bot が多数のカードを起票・進行管理しつつ、各カード内ではサブ Bot が Ring 3 子ワーカー（`Explorer` / `WorkspaceWorker`）を使って実装を進め、暴走カードのコスト・非キャッシュ入力トークンはカード単位で確実に止めたい場面。
- **代表入力・操作**:
  1. 代表 Bot セッションから複数枚のカードを `sys_dispatch_card` で起票し、`sys_ask_persona` で相談も行う。
  2. あるカードに `CardBudget(maxTotalTokens: 50000, maxUncachedPromptTokens: 15000)` を設定して実行させ、カード内で `WorkspaceWorker` 子プロセスも `sys_spawn` させる。さらに `maxUncachedPromptTokens` を超過する入力を発生させる。
- **現行動作**:
  - `CardBudget` や `uncachedPromptTokens` の概念がなく、代表 Bot セッションの単一 `QuotaConsumption` で全処理を賄うと代表 Bot 自身がクオータ枯渇で対話不能になり得る。
- **変更後の成功結果**:
  1. カード実行トークン（カード内の親 `LeadAgent` ＋ `QuotaLedger` で精算された全 Ring 3 子ワーカーの実消費合計）は当該カードの `CardBudget` にのみ計上され、代表 Bot セッション自身の `QuotaConsumption` は減算されない。`sys_ask_persona` も独立した相談用ミニバケット（既定 `maxSteps: 6`, `maxTotalTokens: 16384`）で計上される。
  2. プロンプトキャッシュヒット分を除いた実質新規入力 `uncachedPromptTokens`（`max(0, promptTokens - cachedTokens)` の累積）がカードおよび UI 上で可視化され、上限到達時は `EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` で安全停止してカードが `needs_input` へ遷移し、途中までのワークスペース変更は失われない。

### シナリオ S7: Persona & Growth Timeline ペインでの `SOUL / AGENTS / MEMORY / Skills` 閲覧・`[growth:*]` 巻き戻し・共有スキル昇格確定（`REQ-04`, `REQ-05`, `REQ-07`）
- **利用者・場面**: カードの完了（`review -> done`）や差し戻しを経て各ペルソナが学習・成長した結果を、利用者がペイン ③（Persona & Growth Timeline）で点検・ガバナンス操作する場面。
- **代表入力・操作**:
  1. ペイン ③ を開き、ペルソナ一覧（`default`, `architect`, `implementer`, `reviewer`）から各ペルソナを選択して `SOUL.md`, `AGENTS.md`, `MEMORY.md`, `WORKSPACE.md` および所持スキル一覧（`tentative` / `verified` / `shared`、発動・成功・手戻り回数、本文）を閲覧する。
  2. カード完了の積み重ねで `verified` に自動昇格した個人スキル（または `board/proposals/` に昇格提案されたスキル）に対し、「共有スキルへ昇格（Promote to Shared）」ボタンを押す。
  3. `[growth:*]` 成長タイムラインから不適切な学習チェンジを選び、「この成長を巻き戻す（Revert）」ボタンを押す。
- **現行動作**:
  - CLI の `/skills` と `/growth` でテキスト一覧を見ることはできるが、Web UI でのペルソナ定義閲覧、共有スキル昇格の承認確定（`_fm_agent_os/skill_promote_shared`）、および特定の成長チェンジを他カードの並行作業を壊さずに打ち消す機能（`_fm_agent_os/growth_revert`）が未実装である。
- **変更後の成功結果**:
  1. カードの `done` 確定・差し戻しイベントが事後内省とテレメトリ更新器に自動連携し、ペイン ③ で全ペルソナの人格・記憶・スキル統計と `[growth:*]` 履歴（および `conflict_pending` 警告）が一目で確認できる。
  2. 共有昇格ボタンを押すと当該 `verified` スキルが `<botRepo>/shared/skills/<name>/SKILL.md` へ検証付きで昇格コミットされ、全ペルソナから参照可能になる。
  3. Revert ボタンを押すと対象 `[growth:*]` チェンジの変更が `JjRepositoryLockRegistry` 排他下で安全に打ち消され（並行稼働中のカンバンカードワークスペースを破壊しない）、スキル状態が元の健全な版へ戻る。

### シナリオ S8: `--bot-home` 未指定時のモード A 既存カンバン 100% 後方互換（`REQ-01`, `REQ-06`, `REQ-08`）
- **利用者・場面**: 開発者が Bot ホームを使わず、通常のソフトウェア開発リポジトリ `targetRepo` に対して従来通り `dart run packages/agent_acp/bin/acp_kanban_app.dart --cwd <targetRepo>` または `build/acp_kanban_app.exe --cwd <targetRepo>` を起動する。
- **代表入力・操作**:
  - 既存のカンバン操作（カード作成 `POST /api/cards`、実行 `POST /api/cards/run`、ファイル編集 `POST /api/cards/edit` と子孫 `update-stale` カスケード、モデル変更 `POST /api/model`、シグナル `POST /api/signal`、`jj diff` 確認 `POST /api/diff`、権限承認 `POST /api/permissions/respond`、`POST /api/squash`）を実行する。
- **変更後の成功結果**:
  - `SOUL.md` や事後内省ジョブは一切動作せず、既存の全 REST API・WebSocket スナップショット・UI カンバン操作・自動 E2E テスト（`kanban_daemon_e2e_test.dart` 等）が 100% 非回帰で動作する上、カード情報は `<targetRepo>/.agent_os/kanban/cards/` に保存されて再起動復元も可能になる。

---

## 3. 代表入出力まとめ

| 境界 | 代表入力 | 代表出力・状態変化 |
| :--- | :--- | :--- |
| **CLI / 起動引数** | `dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo> [--cwd <extRepo>] [--port 8765] [--no-open-browser]`（または `acp_kanban_app.exe` 同引数） | `127.0.0.1:<port>` で HTTP/WS サーバー起動、標準出力に `KANBAN_READY url=http://127.0.0.1:<port>/` を出力。不正パス時は終了コード `64` とエラー診断を `stderr` 出力 |
| **Bot 連携システムコール** | `sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition` | Read-Only 専門見解の構造化 JSON、`card.md` ＋ `ws-card-<cardId>` 生成と `BoardEventBus` 自動実行発火、職務分掌検査付き状態遷移結果（違反時は `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`） |
| **ACP `_fm_agent_os/*` 境界** | `persona_list`, `persona_inspect`, `board_list`, `board_create`, `board_transition`, `board_answer_input`, `growth_timeline`, `growth_revert`, `skill_promote_shared` | ペルソナ定義・スキル統計、永続カード一覧と状態更新、`needs_input` セッション Resume、成長履歴・巻き戻し確定コミット、共有スキル昇格確定コミット、および `personaId` / `contextId` / `runPhase` 付き通知ストリーム |
| **永続ディスク成果物** | カード作成・実行・質問停止・共有昇格操作 | モード B/C: `<botRepo>/board/cards/<cardId>/card.md`（および `artifacts/`, `shared/skills/<name>/SKILL.md`）<br>モード A: `<targetRepo>/.agent_os/kanban/cards/<cardId>.json` |
| **Web UI（3 ペイン）** | ブラウザからのチャット送信、`@persona` メンション、カード作成・承認・差し戻し、`needs_input` 回答、Revert / Promote クリック（全 API に `X-CSRF-Token` 必須） | ストリーミング応答表示、レーン自動遷移、`jj diff`・予算消費バー（`uncachedPromptTokens` 含む）描画、ペルソナ＆成長タイムラインの即時更新 |

---

## 4. 今回の範囲と対象外（In Scope / Out of Scope）

### 4.1 今回の実装・確認範囲（In Scope）
[30_requirement.md](./30_requirement.md) に `状態: 今回実装` として定義する **`REQ-01` 〜 `REQ-08`** の全項目（先行プランから移管された `REQ-14`〜`REQ-17` の全範囲 ＋ 利用者指定の `dart run` / AOT HTTP サーバー仮 Bot アプリ化 ＋ 既存全資産の非回帰維持）。後続プランへの積み残し（`後続移管`）は設けない。

### 4.2 対象外（Out of Scope）
1. **外部フロントエンドビルドチェーン・外部 CDN の導入**: React / Vite / npm 等の Node.js ビルド依存や外部 CDN 読み込みは導入せず、既存の Pure-Wire 単一パッケージ組み込み HTML/CSS/Vanilla JS 構成（`E3-4` 準拠）を維持する。
2. **外部ネットワーク公開・マルチテナント認証**: `0.0.0.0` バインド、リモート公開、OAuth / 複数人間ユーザーアカウント管理は対象外とし、ローカル開発機 `127.0.0.1` ループバック＋同一オリジン CSRF 保護に限定する。
3. **非 Jujutsu（`.jj` 不在）ディレクトリの直接マウント**: Phase 1〜3 と同様、Bot ホームおよび対象作業リポジトリには `.jj`（`jj git init --colocate` 含む）を必須とする。
4. **外部チャットサービス連携アダプタ**: Slack / Discord / Telegram 等の外部 Webhook Bot 接続は対象外とし、ローカル HTTP/WebSocket 統合ワークベンチアプリとして完結させる。
5. **合意にない新規性能数値目標**: 特定ミリ秒以下の応答レイテンシ保証や特定キャッシュヒット率 % 閾値などの勝手な数値 SLA は新設しない。
