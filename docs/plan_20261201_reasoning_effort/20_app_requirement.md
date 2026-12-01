# 20_app_requirement.md — 利用場面・代表操作・対象環境・範囲定義

関連文書:
- 背景・要望: [10_claim.md](./10_claim.md)
- 要求・受け入れ条件（正本）: [30_requirement.md](./30_requirement.md)
- LLM プロバイダ・ACP 技術知見: [llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md), [llm_providers_extended.md](../cheatsheet/llm_providers_extended.md), [acp_protocol.md](../cheatsheet/acp_protocol.md), [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)
- 進捗正本: [90_status.md](./90_status.md)

---

## 1. 利用者像と基本利用スタイル

開発者（利用者）は、Windows 上の Jujutsu（`.jj`）管理下リポジトリで `agent_os_daemon`（および `acp_cli_client` / `acp_kanban_app`、または外部 ACP v1 クライアント）を利用し、ローカル LLM（`local-ollama`, `openai-compat`）とクラウド LLM（`openai`, `openrouter`, `gemini`, `ollama-cloud`, `nous-portal`）を切り替えながらコーディング・設計・レビュー・自律 Kanban 開発を行う。

日常のデフォルト運用では reasoning effort を未指定（`default`）のままプロバイダ既定動作を維持しつつ、以下のような場面で意図的に reasoning effort を制御する：
- 起動時フラグ（`--reasoning-effort`）やセッション切替（ACP `configOptions` / CLI スラッシュコマンド / Kanban ヘッダードロップダウン）で、作業フェーズに応じた推論強度を設定する。
- ペルソナ定義（`profile.yaml` 等）に「設計レビュー役は高め、定型ドキュメント整理役は低め／`off`」といった既定推論強度を宣言する。
- `LeadAgent` が `sys_spawn` で Ring 3 子ワーカーを起動する際、既定では親の推論強度を継承させつつ、単純な読み取り探索（`explorer`）には `low`/`off`、難度の高い競合解消（`conflict_resolver`）には `high` 等を個別に上書きする。
- Kanban カードや StackedTask 単位で専用モデルと reasoning effort を紐づけ、自律実行や差し戻し再実行でも意図した推論強度で処理させる。
- 途中で別プロバイダ／別モデルへ切り替えても、設定エラーで作業が止まらず、対象モデルが対応する最も近い段階へ自動シフトされて継続できる。

---

## 2. 現行動作と変更後の比較・代表シナリオ

### 2.1 現行動作と変更後の対比

| 項目 | 現行動作（commit `8299051`） | 変更後の期待動作 |
| :--- | :--- | :--- |
| **カーネル共通契約** | `LlmChatRequest`・`PersonaManifest`・`SpawnSpec`・`ChildRunningSnapshot`・`StackedTaskNode`・`BoardCard`・`LlmHookContext`・`LlmIoAuditRecord` は `model` のみ保持。 | 共通 `ReasoningEffort`（最小段階 `off` を含む昇順段階、`null` = 未指定）を導入し、上記全契約・監査ログ・フックへ一貫して統合。 |
| **未指定（`null`/`default`）時のリクエスト** | 全 7 プロバイダで reasoning/thinking 関連フィールドを送信しない。 | **未指定時は全 7 プロバイダで reasoning/thinking 関連フィールドを一切追加せず、現行 JSON ペイロードを 100% 維持**（`B-01`）。 |
| **プロバイダ別マッピングと段階差対応** | 未対応。 | 全 7 プロバイダ（`openai` Responses API, `openrouter`, `gemini` 3+ `thinkingLevel`, `local-ollama`/`ollama-cloud` `think`, `nous-portal`, `openai-compat`）へマッピング。モデル／プロバイダ切替で段階差があってもエラー拒否せず、ユーザー指定値を保持したまま送信時に**最近傍値へ自動シフト**（`B-02`）。Gemini 2.5 系 `thinkingBudget` は対象外（`B-03`）、Ollama は `off` で `think: false` 送信（`B-04`）。 |
| **優先順位解決とセッション永続化** | 6 段階 `ModelResolver` と `SessionModelState`（`sessionSelectedModel`, `cliExplicitModel`）のみ。 | モデル解決と整合する優先順位（ターン上書き > セッション選択 > CLI 明示 > ペルソナ定義 > 既定未指定）で解決。`SessionModelState` へ後方互換に永続化（旧スナップショットは `null` 復元、再起動時に古い CLI 明示値を復活させない）。 |
| **サブエージェント継承と `sys_spawn` 上書き** | `IsolateWorkerHost` -> `ChildWorkerLaunchConfig` -> `SubAgentWorker` は `model` のみ伝搬。 | 未指定時は親ターンの有効 reasoning effort を自動継承、`sys_spawn` 明示指定時は子単位で上書き（`default` による未指定上書き含む）。Supervisor 再試行・`fallbackModel` 切替時も保持して送信時シフト。`ChildRunningSnapshot` で観測可能。 |
| **ACP・Daemon・CLI・Kanban UI** | `configOptions` は `model` のみ。`_onSetConfigOption` は `model` 以外を拒否。CLI・Kanban に reasoning effort の UI/コマンド/フラグなし。 | ACP `session/new`・`session/set_config_option` の `configOptions` に reasoning effort を追加し、`_meta` ターン上書き・`_fm_agent_os/status`/`context_inspect`/`stack_*`/`board_*`・`agent_os_daemon --reasoning-effort`・`acp_cli_client` フラグ／スラッシュコマンド／表示・`acp_kanban_app`（CLI・Bridge・Server・Web UI ドロップダウン・カード作成/実行）まで一貫対応。 |

### 2.2 代表的な利用場面と成功時の結果

| シナリオ | 代表的な入力・操作 | 操作前の状態 | 成功時の結果と操作後の状態 |
| :--- | :--- | :--- | :--- |
| **S-01: 未指定（`default`）時の現行完全互換** | 利用者が `--reasoning-effort` もスラッシュコマンドもペルソナ設定も指定せずに、任意の 7 プロバイダ（例: `openai/gpt-5`, `gemini/gemini-3-flash-preview`, `local-ollama/gemma4:12b`）でプロンプトを実行する。 | - セッション・CLI・ペルソナ・カードの reasoning effort がすべて未指定（`null`）。 | - 解決結果が `null`（未指定）となり、全 7 プロバイダの `buildRequestBody()` に reasoning/thinking 関連キーが一切付与されない（`B-01`）。<br>- 既存の旧形式セッションスナップショットやカード Markdown もエラーなく読み込まれ、現行と同一動作で完走する。 |
| **S-02: CLI / ACP でのセッション切替とモデル切替時の自動最近傍シフト** | 1. `acp_cli_client` または ACP クライアントから `session/set_config_option`（または CLI スラッシュコマンド）で reasoning effort を設定（例: `off` や `high` 等）して OpenAI Responses や Ollama でプロンプト実行。<br>2. そのまま同じセッションで `/model` により別プロバイダ（例: Gemini 3+ や `local-ollama`）へ切り替えてプロンプト実行する。 | - セッション稼働中。 | - 1 では対象プロバイダの適切なフィールド（例: Ollama `off` なら `think: false`）が送信され、`llm_io.jsonl` に指定値と送信実効値が記録される。<br>- 2 ではモデル切替がエラーで拒否されず、セッションのユーザー指定値は維持されたまま、切替先モデルがサポートする最も近い段階へ自動シフトされて送信される（`B-02`）。<br>- `default` へ戻すと再び未指定（ペイロード無付与）に戻る。 |
| **S-03: 優先順位解決・ターン一時上書き・セッション再起動復元** | ペルソナ `profile.yaml` に `preferredReasoningEffort` が設定された Bot セッションで、(a) 通常ターン実行、(b) `session/prompt` の `_meta` で 1 ターンだけ別段階を一時上書き、(c) `session/set_config_option` でセッション値を変更後、デーモン再起動して `session_resume` で復元する。 | - Bot Mode ペルソナに `profile.yaml` あり。 | - (a) ペルソナ設定値が解決され `/context`（ゼロ HTTP）で解決値と採用レイヤを確認できる。<br>- (b) 当該 1 ターンのみ `_meta` 上書き値が適用され、次ターンでは元の優先解決値に戻る。<br>- (c) 再起動後の復元ではセッション選択値が復元され、一方、前回起動時の一時的な `--reasoning-effort` CLI 引数は復活せず現行起動引数／ペルソナ設定が正しく優先される。 |
| **S-04: サブエージェント継承と `sys_spawn` での個別上書き** | セッションの有効 reasoning effort が `high` の状態で、`LeadAgent` が (a) `reasoningEffort` 未指定の `workspace_worker` と、(b) `reasoningEffort: "low"`（または `"off"`）を明示指定した `explorer` を `sys_spawn` で起動する。 | - 親 `LeadAgent`（`pid == 1`）が `high` でターン実行中。 | - (a) の子は親から `high` を自動継承して `sys_llm_chat` を呼び出す。<br>- (b) の子は明示指定された `low`（または `off`）で `sys_llm_chat` を呼び出す。<br>- `sys_wait` / `_fm_agent_os/processes` の `ChildRunningSnapshot` 上で各子の `reasoningEffort` が観測でき、Supervisor の `fallbackModel` 再試行時にも意図した effort 指定が保持・自動シフトされる。 |
| **S-05: Kanban Workbench UI でのセッション選択およびカード単位指定・自律実行** | `acp_kanban_app` の Web UI 上で、(a) トップバーの reasoning effort ドロップダウンを切り替えてチャット送信し、(b) `+ New Card` モーダルでカード専用のモデルと reasoning effort を選んでカード作成・自律実行する。 | - `acp_kanban_app` が `agent_os_daemon` に接続し 3-Pane Workbench を表示中。 | - (a) `KanbanServer` -> `KanbanAcpBridge` -> ACP `session/set_config_option` 経由でセッションの reasoning effort が更新され、再描画や別クライアント同期でも状態が一致する。<br>- (b) カードの YAML Frontmatter に指定された reasoning effort が永続化され、`BoardCoordinator` による実装・レビュー実行時にカード単位オーバーライドとして確実に渡される。 |
| **S-06: Gemini 2.5 系非対象および不正入力の Fail-Closed 検証** | (a) `gemini/gemini-2.5-flash` 等の 2.5 系モデルに対して reasoning effort を指定した状態で推論を実行する。<br>(b) CLI フラグ・`sys_llm_chat`・`sys_spawn`・ACP `set_config_option`・`_meta` に未知の effort 文字列（例: `"ultra"`）を渡す。 | - セッション起動前または稼働中。 | - (a) Gemini 2.5 系の `thinkingBudget`（整数指定）は送信対象外（`B-03`）であり、`thinkingBudget` を生成しない（Gemini 3+ 系の `thinkingLevel` のみを対象とする）。<br>- (b) 不正な effort 値は CLI 起動時は終了コード `64`、syscall 境界では `EINVAL`、ACP 境界では JSON-RPC `InvalidParams`（`-32602`）で確実に拒否される。 |

---

## 3. 対象環境

| 項目 | 対象仕様・前提 |
| :--- | :--- |
| **ホスト OS** | Windows 11（および開発・CI 環境の Dart SDK） |
| **言語・パッケージ構成** | Dart SDK Pub Workspace（4 パッケージ: `agent_kernel`, `agent_drivers`, `agent_runtime`, `agent_acp`、既存テスト 89 ファイル） |
| **最終ビルド形態** | Windows ネイティブ AOT 実行ファイル 3 種（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`） |
| **対象 LLM プロバイダ（全 7 種）** | `openai`（Responses API `/v1/responses`）、`openrouter`（`/api/v1/chat/completions`）、`gemini`（`v1beta` REST、Gemini 3+ 系のみ対象）、`local-ollama` / `ollama-cloud`（`/api/chat`）、`nous-portal`（`/v1/chat/completions`）、`openai-compat`（`/v1/chat/completions`） |
| **上位プロトコル・UI** | ACP v1（`stdio` JSON-RPC 2.0、Extensibility `_meta` / `configOptions` 規約準拠）、`acp_cli_client`（REPL・バッチ）、`acp_kanban_app`（ローカル `127.0.0.1` 自己完結 HTTP/WS Web UI） |

---

## 4. 今回の範囲と対象外

### 4.1 範囲内（フル適用：全 4 パッケージ横断）
- **`packages/agent_kernel`**: 共通 `ReasoningEffort` 契約（最小段階 `off` 含む）、`LlmChatRequest`、`PersonaManifest`、`SpawnSpec`、`ChildRunningSnapshot`、`StackedTaskNode`、`BoardCard`、`LlmHookContext`、`LlmIoAuditRecord` への統合。
- **`packages/agent_drivers`**: `sys_llm_chat` 引数検証・受け渡し、全 7 プロバイダドライバの `buildRequestBody()` マッピングおよび最近傍自動シフト、`SessionModelState` スナップショット永続化（後方互換）、`PersonaContextLoader` 読込、`BoardCardMarkdownCodec` Frontmatter 永続化（後方互換）。
- **`packages/agent_runtime`**: 6 段階モデル解決と整合する優先順位付き reasoning effort 解決、`LeadAgent` / `ProcessRunner` / `KernelBootstrap` / `ActorSessionManager` / `ContextInspectionService` / `RetrospectiveRunner` 統合、サブエージェント継承・`sys_spawn` 上書き（`IsolateWorkerHost` -> `ChildWorkerLaunchConfig` -> `SubAgentWorker`）、`StackedTaskManager` / `BoardCoordinator` / `persona_board_syscalls` 統合。
- **`packages/agent_acp`**: ACP `configOptions`（`session/new`, `session/set_config_option`）、ターン上書き `_meta`、`_fm_agent_os/status` / `context_inspect` / `stack_*` / `board_*`、`agent_os_daemon` `--reasoning-effort`、`acp_cli_client`（フラグ・スラッシュコマンド・表示）、`acp_kanban_app`（CLI・Bridge・Server・Web UI ドロップダウン・カード作成/実行）。
- **品質・回帰・純粋性維持**: 未指定時ペイロード完全不変、ACP `stdout` 純度、4 パッケージ純粋性（`E3-1`〜`E3-5`）、`dart analyze` 0 件、全テスト pass、Windows 3 `.exe` AOT ビルド。

### 4.2 対象外（今回行わないこと）
- **Gemini 2.5 系（`thinkingBudget` 整数トークン予算指定）への対応**: 合意事項 `B-03` により古い世代のため非対応・対象外とする（Gemini 3+ 系の `thinkingLevel` のみを対象）。
- **数値トークン予算（`max_tokens` ベースの思考予算直接指定）や Anthropic ネイティブドライバの新規追加**: 現行 7 プロバイダドライバの effort / level / `think` 抽象指定のみを対象とする。
- **モデルごとの対応 effort 一覧をリモート API へ追加問い合わせする動的プロービング機能の拡張**: モデルカタログ取得（`ModelCatalogService`）や `/context`（ゼロ HTTP 制約）に新たな外部ネットワーク呼び出しを追加しない。
- **`.agent_os/models.json` への複雑なモデル別カスタム effort マッピング DSL の新設**: 利用者要望に含まれておらず、組み込みのプロバイダ／モデルファミリ解決＋最近傍シフトで完結させる（必要性が将来生じた場合は別計画とする）。
- **新規のレイテンシ数値目標やトークン削減率 SLO の設定**: 利用者からの性能数値要求はないため新設しない。
