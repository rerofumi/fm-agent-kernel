# 40_specification.md — 全体アーキテクチャ・横断契約・設計 ID マップ（`acp_kanban_app` 実用改善＆不具合解消）

- **プラン**: `docs/plan_20261210_kanban_app_improvement/`
- **入力要求定義**: [30_requirement.md](./30_requirement.md)（[10_claim.md](./10_claim.md), [20_app_requirement.md](./20_app_requirement.md)） / **進捗管理正本**: [90_status.md](./90_status.md)
- **分割詳細仕様書マップ**:
  1. [42_spec_model_and_runtime_limits.md](./42_spec_model_and_runtime_limits.md) — モデル優先順・隔離 WS 親探索・分離ループ上限（`[D-1501]`〜`[D-1505]`）
  2. [42_spec_board_review_and_resume.md](./42_spec_board_review_and_resume.md) — ループ上限一時停止・「続けて」再開・自動レビュー＆履歴（`[D-1506]`〜`[D-1512]`）
  3. [42_spec_acp_workbench_and_ui.md](./42_spec_acp_workbench_and_ui.md) — ACP RPC・Bridge・REST/WS・3 ペイン UI・Pure-Wire（`[D-1513]`〜`[D-1519]`）

---

## 1. アーキテクチャ方針と技術決定の全体像

既存の 7 パッケージマイクロカーネル DAG と `agent_workbench` Pure-Wire 境界（[docs/architect.md](../architect.md)）を一切崩さず、`REQ-01`〜`REQ-08`（およびコード確認済み制約 `A-01`〜`A-05`）を以下の構造で解決する。

```mermaid
flowchart LR
  subgraph WB["packages/agent_workbench (Pure-Wire GUI / HTTP+WS)"]
    UI["3-Pane Vanilla JS UI<br/>[D-1516][D-1517][D-1518]"]
    SRV["KanbanServer (CSRF + Redactor)<br/>[D-1515]"]
    BRG["KanbanAcpBridge (Auto-Approve allow_once)<br/>[D-1514]"]
    UI <-->|"HTTP /api/* + WS /ws"| SRV <--> BRG
  end

  subgraph ACP["packages/agent_acp (NDJSON over stdio)"]
    RPC["Session / Context / Board RPC & Mapper<br/>[D-1513]"]
  end

  subgraph RT["packages/agent_runtime & domain & drivers"]
    MR["ModelResolver 7-Layer & PersonaInspect<br/>[D-1501][D-1503][D-1504]"]
    LIM["Split Chat/Kanban MaxSteps & Syscall Sync<br/>[D-1505]"]
    BRD["StepLimit Pause / Resume & Auto-Review<br/>[D-1506]..[D-1512]"]
    ENV["HostPathUtils Parent Repo .env/models.json<br/>[D-1502]"]
  end

  BRG <-->|"ACP JSON-RPC 2.0"| RPC --> MR & LIM & BRD
  MR & BRD --> ENV
```

- **自動承認（`A-01`, `[D-1514]`）**: Ring 0 `ApprovalGate` の `_allowAlwaysByPid` 恒久キャッシュ非汚染のため、自動承認 ON 時は必ず **`allow_once`** を返し、OFF → ON 切替時に保留中 `_pendingPermissions` 全件を即座に `allow_once` で解消する。
- **4 文脈モデル解決（`A-02`, `A-03`, `[D-1501]`〜`[D-1504]`, `[D-1514]`）**: Persona 層（`preferred > fallback`）を `--model` より上位化し、`HostPathUtils.inferMainRepositoryRoot` で隔離 WS から親 `<targetRepoRoot>/.agent_os/{.env,models.json}` を探索し、レビュアーへの `card.assignedModel` 引き継ぎを廃止し、1on1 GUI モデル選択を `chat:direct:<personaId>`（`'default'` 解除可）へ限定する。
- **分離ループ上限（`[D-1505]`）**: `chatMaxStepsPerTurn`（既定 `64`）と `kanbanMaxStepsPerTurn`（既定 `200`）を分離し、常駐セッションにも次回ターン開始時に `max(explicitOr256, effectiveMaxSteps * 8)` を即時反映する。
- **無言ツール稼働表示（`A-04`, `[D-1513]`, `[D-1517]`）**: `GroupChatEvent` キー整合と `session/update._meta['fm_agent_os/tool']`（ルート許可キー厳守）により、WS ハンドラ内 0 HTTP 呼び出しで 4 箇所の UI を即時更新・確実クリアする。
- **一時停止再開＆自動レビュー（`[D-1506]`〜`[D-1512]`, `[D-1518]`）**: Mode B/C・Mode A 双方でループ上限到達時に `needs_input`（`STEP_LIMIT_REACHED`）＋スナップショット保存を行い 3 箇所の「続けて」で再開する。`:review` では誤 `implementedByPersonaIds` 汚染を防ぎつつ真の職務分掌を維持し、未遷移時は 1 回リマインド後に所見全文を `discussionLog` とチャット通知へ保存する。

---

## 2. パッケージ境界・排他ロック・状態失効／再起動復元契約

### 2.1 7 パッケージ変更責務と純粋性ルール（新規外部 Pub 依存 `0` 件）

| パッケージ | 変更責務 | 厳守境界（`REQ-08`, `[D-1519]`） |
| :--- | :--- | :--- |
| `agent_kernel` / `agent_wire` | **変更なし**（Ring 0 `ApprovalGate` / `ResourceQuota` 等をそのまま利用） | `dart:io` 非依存・Ring 0 不変（`E3-1`） |
| `agent_domain` | `PendingInputPrompt.reasonStepLimitReached`・`BoardDiscussionEntry` 標準語彙（`[D-1506]`） | `dart:io` 非依存・既存永続化互換（`E3-1`） |
| `agent_drivers` | `HostPathUtils.inferMainRepositoryRoot`・`.env`/`models.json` 親探索（`[D-1502]`） | 単一 `JjDriver._mutex` 直列化（`E3-2`） |
| `agent_runtime` | 新モデル優先順・`cwd` 連動診断・分離上限・一時停止／再開・自動レビュー保護（`[D-1501]`, `[D-1503]`〜`[D-1512]`） | LLM 推論中に `_cardMutex` 非保持 |
| `agent_acp` | モデル解除・`runtime_settings_*`・`persona_list`・`board_run_review`・`_meta`（`[D-1513]`） | `stdout` NDJSON 純度（`E3-3`）・`allowedUpdateKeys` 維持 |
| `agent_workbench` | 動的自動承認・1on1 `setModel`・REST API・3 ペイン UI・アセット再生成（`[D-1514]`〜`[D-1519]`） | **エンジン 5 パッケージ非依存**・`https?://` `0` 件・全 `/api/*` CSRF（`E3-4`） |

### 2.2 ロック階層・状態失効・再起動復元

1. **一方向ロック順序**: カード実行排他（`isCardActive` / `activeReviewCardIds`）→ セッション排他（`isPromptActive`）→ 台帳 `_cardMutex`（`runTurn` 中は非保持）→ `JjRepositoryLockRegistry` / `SessionSnapshotStore`。
2. **複数タブ・キャッシュ同期**: 設定・承認・ボード更新は専用 WS イベント（`permission_policy_updated`, `runtime_settings_updated`, `model_changed`, `board_event`）と `GET /api/state` の双方で即時同期する。
3. **再起動復元**: 1on1 モデル選択／解除および Mode B/C・Mode A の `STEP_LIMIT_REACHED` 会話履歴は `SessionSnapshotStore` に、カード状態・`pendingInput`・`discussionLog` は `BoardCardStore` に保存され、再起動後も「続けて」再開と履歴閲覧が機能する。

---

## 3. 横断優先順・ワイヤ契約一覧

### 3.1 4 利用文脈のモデル解決・ループ上限マトリクス

| 利用文脈 | セッションキー | 実効モデル解決チェーン（`[D-1501]`, `[D-1503]`） | ループ上限（`[D-1505]`） |
| :--- | :--- | :--- | :--- |
| **① 1on1 Chat** | `<id>::chat:direct:<id>` / `mode_a::chat:direct:mode_a` | `1on1 GUI 選択 (sessionSelected) > profile.preferred > profile.fallback > --model > --default-model > local-ollama/gemma4:12b` | `chatMaxStepsPerTurn`（既定 `64`） |
| **② Group Chat** | `<id>::chat:group` | `profile.preferred > profile.fallback > --model > --default-model > local-ollama/gemma4:12b`（1on1 設定非混入） | `chatMaxStepsPerTurn`（既定 `64`） |
| **③ カンバン実行者** | `<assignee>::card:<cardId>` / `mode_a::card:<cardId>` | `[カード assignedModel 明示時のみ最優先] > assignee.preferred > assignee.fallback > --model > --default-model > local-ollama/gemma4:12b` | `kanbanMaxStepsPerTurn`（既定 `200`） |
| **④ カンバンレビュー者** | `<reviewer>::card:<cardId>:review` | `reviewer.preferred > reviewer.fallback > --model > --default-model > local-ollama/gemma4:12b`（**`assignedModel` 非継承**） | `kanbanMaxStepsPerTurn`（既定 `200`） |

### 3.2 新設・拡張ワイヤ契約サマリ（詳細スキーマは [42_spec_acp_workbench_and_ui.md](./42_spec_acp_workbench_and_ui.md) §1〜§3）

| 層 | メソッド / ルート | 区分 | 契約概要 |
| :--- | :--- | :---: | :--- |
| ACP | `session/set_config_option` (`model`: `'default'`) | 拡張 | `sessionSelectedModel` を `null`（「自動」）へ解除（`[D-1513]`） |
| ACP | `_fm_agent_os/runtime_settings_get` / `_set` | 新設 | `chatMaxStepsPerTurn` / `kanbanMaxStepsPerTurn` 取得・動的更新（許容 `1..1000`）（`[D-1513]`） |
| ACP | `_fm_agent_os/persona_list` (`cwd` 対応) | 拡張 | アクティブ `cwd` 設定と 1on1 選択状態を加味したモデル・理由階層診断（`[D-1504]`, `[D-1513]`） |
| ACP | `_fm_agent_os/board_answer_input` (`continueRun`) | 拡張 | テキスト省略可能なワンアクション継続再開と `409 ECONFLICT` 排他（`[D-1508]`, `[D-1513]`） |
| ACP | `_fm_agent_os/board_run_review` | 新設 | `Review` カードの手動自動レビュー実行／再実行（`[D-1511]`, `[D-1513]`） |
| REST | `POST /api/permissions/policy` | 新設 | 自動承認 ON/OFF 切替＋保留中 `pendingPermissions` 即時 `'allow_once'` 解消（`[D-1514]`, `[D-1515]`） |
| REST | `POST /api/model` (`personaId`, `resetToAuto`) | 拡張 | 選択プロファイル 1on1 セッション／カードのモデル変更・自動リセット（`[D-1514]`, `[D-1515]`） |
| REST | `GET` / `POST /api/settings/runtime` | 新設 | チャット／カンバン分離ループ上限の取得・動的更新（`[D-1515]`） |
| REST | `POST /api/board/answer` (`continueRun`) | 拡張 | ワンクリック「続けて」継続再開（`[D-1515]`） |
| REST | `POST /api/board/review` | 新設 | 手動 `[自動レビューを実行 / 再実行]`（`[D-1515]`） |

---

## 4. 設計 ID 一覧（`D-1501` 〜 `D-1519`）と `REQ-01` 〜 `REQ-08` トレーサビリティ

### 4.1 設計 ID 定義正本一覧

| 設計 ID | 設計項目要約 | 対応 REQ | 正本仕様書 |
| :---: | :--- | :---: | :--- |
| `[D-1501]` | `ModelResolver` 7 階層優先順・`personaFallback` 単独解決・`clearSessionModel()` | `REQ-02`, `REQ-03` | [42_model](./42_spec_model_and_runtime_limits.md) §1 |
| `[D-1502]` | `HostPathUtils.inferMainRepositoryRoot`・隔離 WS 親 `.env`/`models.json` 探索 | `REQ-02`, `REQ-03` | [42_model](./42_spec_model_and_runtime_limits.md) §2 |
| `[D-1503]` | `KernelBootstrap` ポリシー配線修正・4 文脈モデル分離（レビュアー `assignedModel` 非継承） | `REQ-02` | [42_model](./42_spec_model_and_runtime_limits.md) §3 |
| `[D-1504]` | アクティブ `cwd` 連動 `PersonaInspectionService.listPersonas` 解決階層・非 `null` マニフェスト | `REQ-02`, `REQ-03` | [42_model](./42_spec_model_and_runtime_limits.md) §4 |
| `[D-1505]` | `chatMaxStepsPerTurn`(`64`) / `kanbanMaxStepsPerTurn`(`200`) 分離・`maxSyscall` 自動連動 | `REQ-04` | [42_model](./42_spec_model_and_runtime_limits.md) §5 |
| `[D-1506]` | `reasonStepLimitReached`・自動レビュー／一時停止 `BoardDiscussionEntry` 語彙・互換維持 | `REQ-06`〜`REQ-08` | [42_board](./42_spec_board_review_and_resume.md) §1 |
| `[D-1507]` | ループ上限到達時の非破壊 `needs_input` 一時停止・Mode B/C & Mode A スナップショット保存 | `REQ-06` | [42_board](./42_spec_board_review_and_resume.md) §2 |
| `[D-1508]` | テキスト省略可能な継続再開・`409 ECONFLICT` 排他・`resolveCardResumeTarget` & `:review` 修正 | `REQ-06`, `REQ-07` | [42_board](./42_spec_board_review_and_resume.md) §3 |
| `[D-1509]` | `card:<id>:review` 誤実装者登録防止・非 `artifacts/` 編集ガード・真の職務分掌維持 | `REQ-07`, `REQ-08` | [42_board](./42_spec_board_review_and_resume.md) §4 |
| `[D-1510]` | `_executeCardReview` 結果検査・未遷移 1 回リマインド・`discussionLog` 確実保存フォールバック | `REQ-07` | [42_board](./42_spec_board_review_and_resume.md) §4 |
| `[D-1511]` | `BoardCoordinator.triggerCardReview` 手動再レビュー実行・`activeReviewCardIds` 公開 | `REQ-07` | [42_board](./42_spec_board_review_and_resume.md) §5 |
| `[D-1512]` | `ChatNotificationBridge` 最新レビュー／差し戻しコメント含有・判定保留フォールバック通知 | `REQ-07` | [42_board](./42_spec_board_review_and_resume.md) §5 |
| `[D-1513]` | ACP RPC 拡張（モデル解除・`runtime_settings_*`・`persona_list`・`board_run_review`・`_meta`） | `REQ-02`〜`REQ-08` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §1 |
| `[D-1514]` | `KanbanAcpBridge` 自動承認 `'allow_once'` 一括解消・自動承認ログ・1on1 `setModel`／解除 | `REQ-01`〜`REQ-03`, `REQ-08` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §2 |
| `[D-1515]` | `KanbanServer` 新設・拡張 REST ルート群・全 `/api/*` `KanbanCsrfGuard` & `SecretRedactor` | `REQ-01`〜`REQ-04`, `REQ-06`〜`REQ-08` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §3 |
| `[D-1516]` | トップバー UI（自動承認スイッチ・1on1 モデルリセット＆グループ切替・分離ループ上限 UI） | `REQ-01`, `REQ-03`, `REQ-04` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §4 |
| `[D-1517]` | `GroupChatEvent` キー整合・無言ツール／サブプロセス稼働アイコン・現在ターン表示＆クリア | `REQ-05`, `REQ-08` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §4 |
| `[D-1518]` | カンバン UI（実効モデル表示・3 箇所「続けて」・`Review` 3 区分・再レビュー・`discussionLog`） | `REQ-03`, `REQ-06`〜`REQ-08` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §4 |
| `[D-1519]` | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・`https?://` ゼロ・アセット同期・既存テスト整合・AOT | `REQ-08` | [42_ui_acp](./42_spec_acp_workbench_and_ui.md) §5 |

### 4.2 `REQ-01` 〜 `REQ-08` 逆引きトレーサビリティ表（`90_status.md` 転記用）

| REQ ID | 対応設計 ID |
| :---: | :--- |
| `REQ-01` | `D-1514`, `D-1515`, `D-1516` |
| `REQ-02` | `D-1501`, `D-1502`, `D-1503`, `D-1504`, `D-1513`, `D-1514`, `D-1515` |
| `REQ-03` | `D-1501`, `D-1502`, `D-1504`, `D-1513`, `D-1514`, `D-1515`, `D-1516`, `D-1518` |
| `REQ-04` | `D-1505`, `D-1513`, `D-1515`, `D-1516` |
| `REQ-05` | `D-1513`, `D-1517` |
| `REQ-06` | `D-1506`, `D-1507`, `D-1508`, `D-1513`, `D-1515`, `D-1518` |
| `REQ-07` | `D-1506`, `D-1508`, `D-1509`, `D-1510`, `D-1511`, `D-1512`, `D-1513`, `D-1515`, `D-1518` |
| `REQ-08` | `D-1506`, `D-1509`, `D-1513`, `D-1514`, `D-1515`, `D-1517`, `D-1518`, `D-1519` |

---

## 5. 検証手順サマリ（[30_requirement.md](./30_requirement.md) §4 対応）

- **自動確認 (`E1`)**: ① `embed_web_assets.dart --check`、② 全 7 パッケージ `dart analyze`（`0 issues`）、③ 全 7 パッケージ `dart test`（`stage3_architecture_and_purity_test.dart`、新設全 `/api/*` CSRF `403`、`[D-1519]` §5.2 の既存 2 テスト新優先順更新、`REQ-01`〜`REQ-07` 新規テストが `0 fail / 0 skip`）、④ `mise run build` による全 3 AOT `.exe` 再生成。
- **実機観測 (`E2`)**: `dart run`（JIT）および `dart`/`mise` を除外したクリーン `PATH` 下の単体 `build/acp_kanban_app.exe`（AOT）の双方で、HTTP/WS 実通信ラウンドトリップと `exitCode == 0` 終了を観測。
- **構造確認 (`E3`)**: `pubspec.yaml` DAG、`web/**`・`kanban_ui_assets.dart` の `https?://` `0` 件・`.innerHTML` `0` 件、`session/update` ルート許可キー、`ApprovalGate` `'allow_once'` 非汚染を照合。
