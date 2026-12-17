# 30_requirement — 要求定義・受け入れ条件・確認方法・適用制約

## 1. 適用される既存制約・維持条件（回帰禁止）

本計画の全要求（`REQ-01`〜`REQ-10`）に共通して、以下の既存仕様・互換性境界・アーキテクチャ純粋性制約を適用する。

### 1.1 外部契約・ワイヤプロトコル・永続データの完全後方互換
1. **ACP / 拡張 RPC プロトコル不変**: ACP v1 `stdio` プロトコル（`initialize`, `session/*`, `session/request_permission`, `session/set_config_option`）および全 `_fm_agent_os/*` 拡張 RPC のメソッド名、リクエスト／レスポンス／通知 JSON スキーマ、エラーコードを一切変更しないこと。
2. **システムコール契約不変**: 実装済み全システムコールの名称、引数 JSON スキーマ、正常応答ペイロード、エラーコード（`SyscallErrorCode`）および権限・承認ゲート動作を一切変更しないこと。
3. **CLI・Workbench HTTP/WS・AOT 成果物不変**:
   - 3 本の単体 AOT 実行ファイル出力先（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）および各バイナリの CLI オプション・スラッシュコマンド仕様・出力契約を維持すること。
   - `KanbanServer` の全 HTTP GET/POST エンドポイント、WebSocket メッセージ形式、CSRF トークン検証、CSP ヘッダ、および `mise run web:check` による `packages/agent_workbench/web/`（全 10 ファイル）と `packages/agent_workbench/lib/src/kanban_ui_assets.dart` の byte-for-byte 一致を維持すること。
4. **永続データ読み書き互換**: `.agent_os/sessions/*.jsonl`, `.agent_os/jobs/*.json`, `<botHome>/board/cards/*/card.md`, `<botHome>/shared_boards/**`, `.agent_os/kanban/cards/*.json`, `.agent_os/models.json`, `.agent_os/exec_policy.json`, `.agent_os/logs/*`, `.agent_os/swap/*`, `.agent_os/media/*` 等の既存永続フォーマットとの読み書き互換を 100% 維持すること。
5. **秘密情報マスク不変**: JSON-RPC・HTTP・WebSocket・監査ログ・Dirty Swap の全外部出力境界で秘密情報が `<REDACTED>` へマスクされ、暗号署名フィールド保護（`[D-817] §5.3`）が維持されること。

### 1.2 公開バレルおよびテスト直接 `src/` import パスの完全互換
1. **公開バレル維持**: 全 7 パッケージの公開バレル（`packages/agent_wire/lib/agent_wire.dart`, `packages/agent_kernel/lib/agent_kernel.dart`, `packages/agent_domain/lib/agent_domain.dart`, `packages/agent_drivers/lib/{agent_drivers,fs_jj_drivers,llm_drivers,mcp_drivers,skill_drivers,web_drivers}.dart`, `packages/agent_runtime/lib/agent_runtime.dart`, `packages/agent_acp/lib/agent_acp.dart`, `packages/agent_workbench/lib/agent_workbench.dart`）から公開されている既存型・関数・定数のシグネチャと再エクスポート互換を維持すること。
2. **テスト直接参照 `lib/src/` パス（11 テストファイル・25 import 文・17 パス）の互換維持**:
   既存テストスイート 151 ファイルのうち `lib/src/` を直接 import している以下 **17 本のパス** を維持し（分割時は当該ファイルを Facade または `export` バレルとして残す）、既存テストの import を破壊しないこと。
   - `agent_runtime`（1 テストファイル・1 パス）:
     - `package:agent_runtime/src/process_runner.dart`
   - `agent_drivers`（3 テストファイル・9 パス）:
     - `package:agent_drivers/src/common/atomic_file_writer.dart`
     - `package:agent_drivers/src/common/ip_address_guard.dart`
     - `package:agent_drivers/src/common/shell_tokenizer.dart`
     - `package:agent_drivers/src/common/utf8_text_guard.dart`
     - `package:agent_drivers/src/common/yaml_frontmatter_parser.dart`
     - `package:agent_drivers/src/llm/llm_env_loader.dart`
     - `package:agent_drivers/src/llm/model_catalog_service.dart`
     - `package:agent_drivers/src/llm/models_config.dart`
     - `package:agent_drivers/src/llm/open_ai_compat_driver.dart`
   - `agent_acp`（7 テストファイル・7 パス）:
     - `package:agent_acp/src/cli/context_inspect_formatter.dart`
     - `package:agent_acp/src/cli/cli_permission_and_stdin.dart`
     - `package:agent_acp/src/cli/cli_session_renderer.dart`
     - `package:agent_acp/src/cli/cli_slash_commands.dart`
     - `package:agent_acp/src/cli/cli_kanban_and_board_commands.dart`
     - `package:agent_acp/src/cli/cli_mode_and_session_state.dart`
     - `package:agent_acp/src/cli/cli_bot_persona_workspace_commands.dart`

### 1.3 Stage 3 アーキテクチャ純粋性・セキュリティ静的検査ガード（`E3-1`〜`E3-5` ＆ UI/Security 制約）
1. **`E3-1`（基盤 3 パッケージの純粋性と `vfs_namespace.dart` 単一 `dart:io` 境界）**:
   - `agent_wire`・`agent_kernel`・`agent_domain` は上位パッケージ依存および禁止外部パッケージ（`http`, `win32`, `ffi`, `yaml`, `html`）、`dart:ffi`, `dart:mirrors`, `HttpClient`, `HttpServer`, `stdout` 識別子参照が 0 件であること。
   - `packages/agent_kernel/lib/` 配下で `import 'dart:io'` が許されるのは **厳密に `packages/agent_kernel/lib/src/vfs_namespace.dart` 1 ファイルのみ** とし、さらに `agent_kernel/lib/` 全体でホスト書込 API（`writeAsString*`, `writeAsBytes*`, `openWrite`, `create*`, `delete*`, `rename*`, `copy*`）、`Process.(run|runSync|start)`、ソケット API が 0 件であること。
   - `packages/agent_domain/lib/` 配下は `import 'dart:io'` が 0 件であること。
2. **`E3-2`（子 Isolate 境界と `JjDriver._mutex` 単一宣言）**:
   - `packages/agent_runtime/lib/src/worker/child_isolate_bootstrap.dart` と `packages/agent_runtime/lib/src/sub_agent_worker.dart` は同パスを維持し、コメントを含め `JjDriver` および `jj_driver` の文字列を一切含めないこと。
   - `packages/agent_drivers/lib/src/jj/jj_driver.dart` は同パスを維持し、`final AsyncMutex _mutex` 宣言を厳密に 1 箇所のみ保持すること。
3. **`E3-3`（デーモン／エンジン経路の `stdout` 純粋性）**:
   - `packages/agent_acp/lib/src/cli/**`、`packages/agent_wire/lib/src/json_rpc_peer.dart`、および `packages/agent_acp/bin/agent_os_daemon.dart` の初期化渡し（`output: stdout` / `stdout.flush()`）以外の全 `lib/` ファイルで直接の `stdout.*` / `: stdout` シンク参照が 0 件であること（CLI 分割モジュールは必ず `packages/agent_acp/lib/src/cli/` 配下に配置すること）。
4. **`E3-4` および Workbench / Wire 個別ファイル制約**:
   - `packages/agent_workbench` はエンジン／ACP パッケージ（`agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`）への依存・import が 0 件であり、`agent_acp` も `agent_workbench` に依存しないこと。
   - `packages/agent_workbench/lib/**` 内で `kanban_ui_` で始まる `.dart` ファイル名は **`kanban_ui_assets.dart` 1 本のみ** とし、新規分割ファイルに `kanban_ui_*.dart` の名前を付けないこと。
   - `packages/agent_workbench/lib/src/kanban_server.dart` は同パスを維持し、`InternetAddress.loopbackIPv4` を保持し、コメントを含め `anyIPv4` および `0.0.0.0` の文字列を含めないこと。
   - `packages/agent_wire/lib/src/reasoning_effort_wire.dart` は同パスを維持し、`package:` import が 0 件かつ `stdout` シンク参照が 0 件であること。
5. **`E3-5`（CLI 必須ファイルと禁止バックドア文字列不在）**:
   - `packages/agent_acp/lib/src/cli/` 配下に `acp_cli_runner.dart`, `cli_slash_commands.dart`, `cli_session_renderer.dart`, `cli_permission_and_stdin.dart` の 4 ファイルが必ず存在すること。
   - 本番 3 バイナリ（`packages/agent_acp/bin/agent_os_daemon.dart`, `packages/agent_acp/bin/acp_cli_client.dart`, `packages/agent_workbench/bin/acp_kanban_app.dart`）、`packages/agent_acp/lib/src/cli/**`、および `packages/agent_workbench/lib/src/**` の全ファイル（コメント含む）に、`allow_private_ip`, `disable_ssrf`, `no_ssrf`, `inject_crash`, `fault_inject`, `crash_inject`（ハイフン・アンダースコア違い・連結表記・大小文字問わず）を含めないこと。

### 1.4 非機能要件・数値目標に関する規律
- 利用者から新規の性能目標（応答時間・スループット等）や機械的なファイル行数上限ゲートの指定はないため、合意のない数値合否閾値（例：「全ファイルを必ず 600 行以下にしなければ不合格」等）は新設しない。
- 「1 ファイル 300〜600 行程度」はモジュール分解時の設計目安として扱い、受け入れ合否は各 REQ に定義する**責務分離・重複構造の共通パターン集約・拡張ホットスポットのカタログ／レジストリ化・公開 Facade／バレル互換維持・全自動テスト合格**で判定する。

---

## 2. 要求一覧（`REQ-01` 〜 `REQ-10`）

全 10 件の状態を **`今回実装`** として確定する。

### Wave 1：基盤・純粋モデル層整理（`agent_wire` / `agent_kernel` / `agent_domain`）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-01` | **`agent_wire` に ACP／拡張 RPC プロトコル定数および共通 JSON パラメータ／`configOptions` 読取ユーティリティを集約する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 2・3・4。`agent_acp`（Server / CLI）と `agent_workbench`（Server / Bridge）の間で RPC メソッド名文字列リテラル、JSON パラメータ型検証・抽出、`configOptions` スナップショット解析が重複実装されている現行コード事実。 | 1. `packages/agent_wire` にエンジン非依存・純 Dart のプロトコルメソッド／通知名定数（`AcpMethods` 等）、型付き JSON パラメータ読取ヘルパ（`WireJsonParamsReader` 等）、および ACP `configOptions` 解析ヘルパ（`WireConfigOptionsSnapshot` 等）が追加され、`package:agent_wire/agent_wire.dart` から公開されること。<br>2. 上記の共通ユーティリティが `agent_acp`（Server / CLI）および `agent_workbench`（Server / Bridge）から利用され、重複していた同種の手書きパラメータ抽出・`configOptions` 解析ロジックが整理されること。<br>3. `agent_wire` の純粋性制約（`E3-1`, `E3-3`, `E3-4`、および `reasoning_effort_wire.dart` の `package:` import ゼロ・`stdout` ゼロ）が完全に維持されること。 | 1. `packages/agent_wire/test/` 単体テスト、および利用側パッケージ（`agent_acp`, `agent_workbench`）のテスト・`E3-1`/`E3-3`/`E3-4` 自動テスト合格 / **E1**<br>2. `agent_wire` の新規公開ユーティリティと上位層からの共有利用・純粋性維持をコード照合 / **E3** |
| `REQ-02` | **`agent_kernel` の 3 次元クォータ重複演算を集約し、`VfsNamespace`・`page_types.dart`・`SyscallGate` を単一責務モジュールへ整理する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・4。`quota.dart`（696 行）での 3 軸クォータ演算重複、`page_types.dart`（1,180 行・20 型同居）、`vfs_namespace.dart`（1,430 行）、`syscall_gate.dart`（1,078 行）の現行コード事実および `E3-1` 制約。 | 1. `quota.dart` 内の 3 次元クォータ（総トークン・非キャッシュ入力トークン・コスト）に関する検証・消費・寄付・精算の重複記述が、軸記述子／共通演算ヘルパにより集約され、既存のエラーコード・境界値挙動が維持されること。<br>2. `memory/page_types.dart`（20 型）が責務別の複数モジュール（ページ識別・メタデータ／ページフレーム・エントリ／スワップ・ページング結果等）へ分割され、`page_types.dart` および `agent_kernel.dart` からの再エクスポート互換が維持されること。<br>3. `VfsNamespace` から純粋な仮想パス正規化・ACL／マウント権限判定ロジックが独立モジュールへ分離され、実ファイルシステムの symlink 境界解決（`dart:io` 利用部）のみが `packages/agent_kernel/lib/src/vfs_namespace.dart` に残ることで `E3-1`（`agent_kernel` 内の `dart:io` import は `vfs_namespace.dart` 1 ファイルのみ）を満たすこと。<br>4. `SyscallGate` の実行前検証・承認チケット連携・フック再検証パイプラインが責務ごとに整理され、`agent_kernel.dart` の公開 API が維持されること。 | 1. `packages/agent_kernel/test/` 全単体テスト（Quota・VFS symlink 脱出防止・ContextPager・SyscallGate テスト）および `E3-1` 自動テスト合格 / **E1**<br>2. `Quota` 集約、`page_types.dart` / `VfsNamespace` / `SyscallGate` の分割構造、および `vfs_namespace.dart` 以外の `agent_kernel` `dart:io` import 0 件をコード照合 / **E3** |
| `REQ-03` | **`agent_domain` の `board_card.dart`（2,296 行・11 型）を責務別モジュールへ分解し、JSON 変換・`copyWith` ボイラープレートを整理する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・4。`packages/agent_domain/lib/src/board_card.dart` 1 ファイルに Enum 4 種・`AoDevCardHeader`・`CardBudget`・`PendingInputPrompt`・`BoardDiscussionEntry`・43 フィールドの `BoardCard`・553 行の `BoardStateMachine` が同居している現行コード事実。 | 1. `board_card.dart` に同居している 11 型が `packages/agent_domain/lib/src/board/` 配下の責務別ファイル（Enum 群、`AoDevCardHeader`、`CardBudget`、議論ログ＆入力待ちプロンプト、`BoardCard` モデル、`BoardStateMachine` 状態遷移ルール）へ分割され、`board_card.dart` および `agent_domain.dart` からの `export` により全既存公開シンボル互換が保たれること。<br>2. `BoardCard` の全フィールド不変性（`final`＋不変コレクションビュー）を維持したまま、`JsonMapReader` 等の型付き読取ヘルパと共通 `copyWith` 解決ヘルパを用いて手書き JSON パースおよび `copyWith` の重複ボイラープレートが整理されること。<br>3. `agent_domain` の純粋性制約（`E3-1`：`dart:io` を含む禁止 import 0 件）が維持されること。 | 1. `packages/agent_domain/test/` および上位パッケージのカンバン状態遷移・シリアライズ回帰テスト、`E3-1` 自動テスト合格 / **E1**<br>2. `agent_domain/lib/src/board/` 配下への責務分割と `board_card.dart` 再エクスポート互換・不変構造をコード照合 / **E3** |

### Wave 2：ドライバ層整理・拡張カタログ化（`agent_drivers`）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-04` | **LLM プロバイダ／モデル系統スペックを宣言的カタログへ集約し、`LlmChatSyscallExecutor`・`GeminiDriver`・`OpenAiDriver` および共通 Wire/Gateway 処理を分解・統合する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・3・4。新規プロバイダ／モデル系統追加時に最大 9 ファイルの `switch`・プレフィックス表修正を要する課題、および `llm_chat_syscall_executor.dart`（1,475 行）・`gemini_driver.dart`（1,158 行）・`openai_driver.dart`（1,073 行）と OpenAI 互換 Gateway ドライバ間の重複実装事実。 | 1. プロバイダ別の接続既定値・カタログ取得・コンテキスト窓解決を担う戦略（`LlmProviderStrategy` 等）と、モデルファミリー別の推論 Effort 対応段階・Vision 可否・最小明示キャッシュトークン・既定コンテキスト長を表す宣言的スペック表（`ModelFamilySpec` 等）が導入され、複数ファイルに分散していたプロバイダ／モデル名分岐が集約されること（既存クラスの公開コンストラクタ・メソッド互換は維持）。<br>2. 非ストリーミング JSON 応答／ツール引数デコードおよび Gateway 系 OpenAI 互換ドライバ（`OpenRouterDriver` / `NousPortalDriver` 等）の Sticky Session ヘッダ・明示キャッシュ制御注入ロジックが共通基底／ヘルパへ統合されること。<br>3. `LlmChatSyscallExecutor` がコンテキストフレーム準備（ContextPager・ガード処理）、メディア入力解決、キュー付きリトライ呼び出しへ責務分離され、複数箇所に分散していた `LlmIoAuditRecord` 監査ログ出力が単一の終端経路に統合されること。<br>4. `GeminiDriver` から明示キャッシュ管理（`cachedContents`）と Wire Codec が分離され、`OpenAiDriver` から Responses API Wire Codec と SSE Stream Parser が分離されること。 | 1. `packages/agent_drivers/test/` の全 LLM ドライバ・カタログ・コンテキスト窓・ReasoningEffort・プロンプトキャッシュ・画像 Vision 単体テスト合格 / **E1**<br>2. プロバイダ／モデルスペック集約、Gateway/JSON 共通化、および `LlmChatSyscallExecutor`・`GeminiDriver`・`OpenAiDriver` の責務分割と公開バレル／テスト直接 `src/llm/*` import 互換をコード照合 / **E3** |
| `REQ-05` | **`jj` 本流統合／Plan Squash・コマンド分類器・Clean Page 再取得・カード Markdown 永続化の責務分割と Strategy / Template パターン集約を行う**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・3・4。`jj_mainline_merge_ops.dart`（1,465 行）、`sys_exec_classifier.dart`（1,231 行）、`workspace_page_freshness_checker.dart`（972 行、278 行の再取得 `switch`）、`board_card_markdown_codec.dart`（615 行）および `jj` 競合検査・新規子 `change_id` 特定・`op restore` ロールバックの重複事実。 | 1. `JjMainlineMergeOps` が「カード `done` 時本流統合・競合隔離・未着手ルート追従」と「Plan Squash 事前検証・一括実行」の責務別クラスへ分割され、`jj` の競合ファイル読取・`children(base)` 差分による新規 `change_id` 特定・`op restore` ロールバックが共通ヘルパへ統合されること（`E3-2` の `jj_driver.dart` 単一 `final AsyncMutex _mutex` 契約を維持）。<br>2. `SysExecClassifier`（`sys_exec_classifier.dart`）がコマンド解析・分類ルールデータと判定エンジンへ責務分離されること。<br>3. `WorkspacePageFreshnessChecker` の `sys_mem_pagein` Clean Page 再取得 `switch` が、読み取り Syscall 名ごとの Strategy レジストリ（`Map<String, ...>`）と共通リフレッシュ完了テンプレートへ整理されること。<br>4. `BoardCard.toJson()` / `fromJson()` と `BoardCardMarkdownCodec` の YAML フロントマター読み書きが共通フィールド定義／マッピング規約で同期され、カード項目追加時の片側書き出し漏れを防止できる構造になること。 | 1. `packages/agent_drivers/test/` の `jj` 並列ワークスペース・本流統合・Plan Squash・`sys_exec` 分類・Page Freshness・BoardCard Markdown 永続化テストおよび `E3-2` 自動テスト合格 / **E1**<br>2. `JjMainlineMergeOps` 分割、`jj` 共通ヘルパ、`SysExecClassifier` 分離、Clean Page Strategy レジストリ、`BoardCardMarkdownCodec` 同期構造をコード照合 / **E3** |

### Wave 3：カンバン台帳 GodClass 解体（`agent_runtime` `board/`）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-06` | **`WorkspaceTaskLedger`（7,160 行）に Unit of Work（`LedgerTransaction`）を導入して責務別サービス群へ解体し、`PersonaBoardSyscalls`（2,206 行）の依存逆転を解消する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・3・4。ワークスペース全体最大の GodClass である `workspace_task_ledger.dart`（7,160 行・63 メソッド・30 箇所以上の保存＋ロック解放後イベント配信ボイラープレート）、`persona_board_syscalls.dart`（2,206 行・1,537 行単一関数とペルソナ探索同居による依存逆転）、`board_event_bus_runner.dart`（1,674 行）、`board_coordinator.dart`（1,477 行）の現行コード事実。 | 1. `LedgerTransaction`（Unit of Work）を導入し、「`store.save` 成功後にインメモリ状態を更新し、`_cardMutex` 解放後に蓄積された `BoardEvent`・コールバックを順序保証付きで発火する」不変条件を単一のトランザクション実行基盤へ一本化すること。<br>2. `WorkspaceTaskLedger` の内部実装を責務別モジュール（①イベント／DTO／InMemoryStore、②StateStore＆トランザクション基盤、③3 色 DFS 循環検出・依存解決等の DAG 検査器、④CRUD／順列／一括作成、⑤起動時 3-way 整合 `restoreAndReconcile`、⑥積層タスク・カスケード同期、⑦ガバナンス遷移・入力再開・ステップ上限一時停止・予算精算、⑧単体／一括削除＆ボトムアップ自動アーカイブ、⑨本流統合・競合隔離・Plan Squash 連携）へ分解し、`WorkspaceTaskLedger` 本体は既存公開 API を 100% 維持する Facade とすること。<br>3. 台帳・Syscall・RPC ハンドラに分散していたカード入力値・モデルポリシー・職務分掌（SoD）・依存循環の検証ロジックを共通検証器（`CardMutationValidator` 等）へ集約すること。<br>4. `persona_board_syscalls.dart` から Bot Home ペルソナ探索・`@mention` ルーティング・`TeamEvent` 定義を独立モジュールへ分離して台帳・ランタイムからの逆方向依存を解消し、残る `sys_ask_persona` 相談実行器と `sys_board_*` ハンドラ群も責務分割すること。<br>5. `BoardCoordinator` の状態遷移後副作用（学習フック・本流自動統合・自動ディスパッチ・チャット通知等）および `BoardEventBusRunner` のディスパッチ処理が疎結合に整理されること。 | 1. `packages/agent_runtime/test/` および `packages/agent_acp/test/` の全カンバン・DAG・クラッシュ復元・職務分掌・本流統合・Plan Squash・自動アーカイブ・タスク削除テスト合格 / **E1**<br>2. `LedgerTransaction` 一本化、`WorkspaceTaskLedger` の責務別サービス分離と Facade 維持、`CardMutationValidator` 共有、`persona_board_syscalls.dart` からのペルソナ探索分離（逆方向依存解消）をコード照合 / **E3** |

### Wave 4：ランタイム実行系 & Syscall カタログ化（`agent_runtime` 実行系・Bootstrap）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-07` | **`SyscallCatalog` と `KernelBootstrapConfig.deriveChildSession` を導入し、`agent_runtime` のセッション管理・Worker・スケジューラ・グループチャット・Bootstrap クラス群を分解・共通化する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・3・4。新規 Syscall 追加時の 6〜7 ファイル横断修正、子／内省／相談セッション構築時の約 35 フィールド手動コピー、ワークスペース正規化レジストリ／Idle 待機キュー重複、および `actor_session_manager.dart`（1,998 行）・`isolate_worker_host.dart`（1,628 行）・`background_job_scheduler.dart`（1,625 行）・`process_runner.dart`（1,361 行）・`process_syscalls.dart`（1,265 行）・`kernel_bootstrap.dart`（1,208 行）・`group_chat_orchestrator.dart`（1,059 行）・`bootstrap_config.dart`（1,033 行）・`retrospective_runner.dart`（985 行）の肥大化事実。 | 1. 各 Syscall のスキーマ・ハンドラ生成・必要 `CapRight`・露出ポリシー（Ring 3／Consult／GroupChat／PassGate 変更系ボードツール判定等）および宣言的アクセスガード（`SyscallAccessGuard` 等）を保持する単一カタログ（`SyscallCatalog` 等）を導入し、`KernelBootstrap`・`SessionContextCompiler`・PCB 用ツールスキーマフィルタ・`LeadAgent` が単一カタログを参照する構造にすること。<br>2. `KernelBootstrapConfig` に派生セッション（子プロセス・事後内省・ペルソナ相談・セッション再構成）用の設定継承ビルダー（`deriveChildSession` 等）を導入し、複数箇所の手動全フィールド転記を解消すること。<br>3. ワークスペースパス正規化付き Singleton Registry（`WorkspaceScopedRegistry<T>` 等）および Idle 待機付き非同期キュー（`DrainableAsyncQueue` 等）の共通プリミティブを抽出し、レジストリ群・スケジューラ／ランナー群の重複制御を統合すること。<br>4. 以下の実行系 GodClass を責務分解すること（公開バレルおよび `package:agent_runtime/src/process_runner.dart` 直接 import、`E3-2` 子 Isolate 制約を維持）：<br>   - `ActorSessionManager`: チャットワークスペース Rebind サービスとセッションスナップショット保存／復元マッパの分離<br>   - `GroupChatOrchestrator`: メンション消化ターンとラウンドロビン発言ターンの共通ターン実行テンプレート（`_executeParticipantTurn` 等）への統合<br>   - `KernelBootstrap` / `IsolateWorkerHost` / `BackgroundJobScheduler` / `ProcessRunner`（`LeadAgent`） / `RetrospectiveRunner`: 結線・IPC／ライフサイクル・ジョブ実行と成長ステータス照会・ターン制御の責務分離 | 1. `packages/agent_runtime/test/` 全テスト（マルチプロセス・Supervisor・Heartbeat・承認ゲート・マルチアクター Suspend/Resume・グループチャット Vision・事後内省ジョブ・ツール露出制限テスト）および `E3-2` 自動テスト合格 / **E1**<br>2. `SyscallCatalog` 一元参照、`deriveChildSession` 利用、共通 Registry/Queue プリミティブ、および各実行系クラスの責務分割と `src/process_runner.dart` パス互換をコード照合 / **E3** |

### Wave 5：ACP Server / CLI / Workbench 層整理（`agent_acp` / `agent_workbench`）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-08` | **`AcpServer` と RPC ハンドラ群・`AcpEventMapper` を自己登録ルータおよびカタログ構造へ整理し、CLI スラッシュコマンド群をレジストリ化する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・3・4。`acp_server.dart`（1,375 行・55 分岐 `switch`・巨大 `AcpServerHost`）、`session_rpc_handlers.dart`（1,387 行）、`board_rpc_handlers.dart`（1,157 行）、`context_growth_rpc_handlers.dart`（795 行）、`acp_event_mapper.dart`（742 行）、および CLI の `cli_kanban_and_board_commands.dart`（1,720 行）・`cli_slash_commands.dart`（1,553 行）・`acp_cli_runner.dart`（1,329 行）の現行コード事実。 | 1. `AcpServer` からランタイム DI コンテナ管理・ワークスペーススコープ状態・Bootstrap 結線・イベント通知ブロードキャスタを責務分離し、55 分岐の `_handleRequest` `switch` を各ハンドラモジュールが `AcpRpcRouter` へ自己登録する構造へ置き換え、`AcpServerHost` も用途別の狭いインターフェース群へ整理すること（公開 `AcpServer` シグネチャ維持）。<br>2. 肥大化した `SessionRpcHandlers`（ライフサイクル／Prompt／プロセス・設定制御）、`BoardRpcHandlers`（CRUD／ワークフロー遷移・レビュー／分解・統合・Squash）、`ContextGrowthRpcHandlers`（コンテキスト検査／成長・スキル／ペルソナ管理）を機能別サブハンドラへ分割すること。<br>3. `AcpEventMapper` の Syscall 別タイトル・種別・メタデータ変換 `switch` を `AcpSyscallDescriptor` カタログへ集約すること。<br>4. CLI 層（`packages/agent_acp/lib/src/cli/` 配下）に宣言的 `CliSlashRegistry`（コマンド名・エイリアス・Bot モード専用制約・ターン中実行可否・ヘルプ文の自動導出）、共通フラグ解析カーソル（`CliArgsCursor` 等）、および共通ターン実行器（`CliTurnExecutor` 等）を導入して `AcpCliRunner`・`CliSlashCommandHandler`・`CliKanbanAndBoardCommands` を機能別クラスへ分割しつつ、§1.2 のテスト直接参照 7 パスおよび `E3-3`・`E3-5`（必須 4 ファイル存在・禁止バックドア文字列 0 件）を完全に維持すること。 | 1. `packages/agent_acp/test/` 全 26 テストファイル（全 RPC・マルチペルソナ CLI・カンバン／共有ボード CLI・画像添付・`E3-3`・`E3-5`）合格 / **E1**<br>2. `AcpRpcRouter` 自己登録、`AcpServer` / 各 RPC ハンドラ分割、`AcpSyscallDescriptor` カタログ、`CliSlashRegistry` / `CliArgsCursor` / `CliTurnExecutor` 導入、および `src/cli/*` 互換パス維持をコード照合 / **E3** |
| `REQ-09` | **`agent_workbench` の `KanbanAcpBridge`（`part` 合算 3,336 行）を `part` 廃止＋コンポジション 6 コンポーネントへ分解し、`KanbanServer`（1,336 行）を宣言的ルートテーブル化する**（状態: `今回実装`）。<br>根拠: リファクタリング目標 1・2・3・4。`kanban_acp_bridge.dart`（2,510 行）と `kanban_acp_bridge_renewal.dart`（826 行）が `part` / `part of` で 20 個以上の private フィールドを共有して 7 責務・63 メソッドを抱え、`kanban_server.dart`（1,336 行）が長大な HTTP API `switch` を持つ現行コード事実。 | 1. `kanban_acp_bridge.dart` と `kanban_acp_bridge_renewal.dart` の `part` / `part of` 結合を廃止し、共有トランスポート状態（`BridgeTransportState` 等）をコンポジションで受け渡す責務別コンポーネント（①マルチアクター Session プール、②Mode A FIFO 実行キュー、③承認ブローカー、④デーモン通知ルータ、⑤`getState()` スナップショット集約ビルダ、⑥ドメイン別 RPC Sub-Clients）へ分解した上で、`KanbanAcpBridge` 本体は全既存公開メソッドを委譲維持する Facade とすること。<br>2. `KanbanServer` の HTTP API ディスパッチ（`_handleMutatingApi` の長大な `switch` 等）をドメイン別の宣言的ルートテーブルおよび共通エラー→HTTP ステータス変換ロジックへ整理すること。<br>3. §1.3 `E3-4`・`E3-5` および Workbench UI/Security テスト制約（エンジン／ACP 依存 0 件、`kanban_ui_*` ファイル名が自動生成 `kanban_ui_assets.dart` 1 本のみ、`kanban_server.dart` のパス維持と `InternetAddress.loopbackIPv4` 保持・`anyIPv4`/`0.0.0.0` 不在、禁止バックドア文字列不在、`web/` 10 ファイルと `kanban_ui_assets.dart` の無変更同期）を完全に維持すること。 | 1. `packages/agent_workbench/test/` 全 12 テストファイル（`kanban_workbench_ui_test.dart`, `kanban_unit_and_security_test.dart` 含む）および `mise run web:check`、`E3-4`・`E3-5` 自動テスト合格 / **E1**<br>2. `part` / `part of` 廃止、`KanbanAcpBridge` 6 コンポーネント分離と Facade 維持、`KanbanServer` ルートテーブル化、および `kanban_ui_*` 命名／`loopbackIPv4` 制約遵守をコード照合 / **E3** |

### 横断要件：外部挙動不変・段階的品質ゲート・単体 AOT 3 バイナリ保証（Wave 1〜5 共通）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-10` | **全 Wave を通じて外部契約・公開バレル・テスト直接 `src/` import・アーキテクチャ純粋性（`E3-1`〜`E3-5`）を維持し、全 7 パッケージ自動テストおよび Windows 単体 AOT 3 バイナリ稼働をパスさせる**（状態: `今回実装`）。<br>根拠: リファクタリング目標 4（「挙動は一切変えず、テストもすべてパスすること」）、利用者合意 `C1`・`C2`、`mise.toml` および `stage3_architecture_and_purity_test.dart` の現行検証基盤。 | 1. §1.1〜§1.3 に定めた外部プロトコル互換、永続データ互換、全 7 パッケージ公開バレル互換、既存テスト直接参照 17 `lib/src/` パス（11 テストファイル・25 import 文）互換、および `Stage 3 E3-1`〜`E3-5` 純粋性・セキュリティ不変条件がすべて満たされること。<br>2. 抽出・新規作成された主要内部コンポーネント（`agent_wire` 共通リーダ、`LedgerTransaction`、`CardMutationValidator`、LLM/Syscall カタログ、`AcpRpcRouter`、`CliSlashRegistry` 等）に対する単体テストが追加・整備され、既存 151 テストファイルを破壊・緩和することなく全 7 パッケージで `mise run check`（`dart analyze` エラー・警告 0 件 + `mise run web:check` 一致 + 全 7 パッケージ `dart test`）が全件 pass すること。<br>3. `mise run build` により 3 本の Windows AOT 実行ファイル（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）が最新リファクタリング後ソースからエラーなく生成され、`dart` および `mise` を除外したクリーン `PATH` 環境での単体起動（`--help`, `initialize` 往復, `KANBAN_READY` 起動）および並列 `WorkspaceWorker` + `stdio` MCP 下の `stdout` 100% NDJSON 純度＆秘密マスク検証テストが全件 pass すること。 | 1. `mise run check`（`analyze` + `web:check` + 全 7 パッケージ `test`）、`mise run build`（AOT 3 `.exe` 生成）、および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` ＆ AOT 3-Binary Standalone & NDJSON Purity グループ）全件実行合格 / **E1**<br>2. 公開バレル全 12 ファイル（7 パッケージメインバレル＋`agent_drivers` 5 サブバレル）とテスト直接参照 17 `lib/src/` パスの互換維持およびテスト緩和がないことをコード・差分照合 / **E3** |

---

## 3. 検証範囲（必須確認の上限と対象外）および Evidence class

### 3.1 受け入れ合格に必須とする確認の上限（In-Scope Verification）
1. **静的解析・Web アセット同期チェック（`E1`）**:
   - `mise run analyze`（全 7 パッケージ `dart analyze` でエラー・警告 0 件）および `mise run web:check`（`kanban_ui_assets.dart` と `web/` 全 10 ファイルの完全一致）が成功すること。
2. **全 7 パッケージ自動テストスイート（`E1`）**:
   - `mise run test`（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench` の既存全 151 テストファイル＋新規抽出コンポーネント単体テスト）が全件 pass すること。各 Wave 完了節目でも静的解析と対象影響パッケージ群（および最終統合での `mise run check` 全件）のグリーンを確認する。
3. **アーキテクチャ純粋性・セキュリティ検査 `E3-1`〜`E3-5` および UI 純粋性検査（`E1` + `E3`）**:
   - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`、`packages/agent_workbench/test/kanban_workbench_ui_test.dart`、`packages/agent_workbench/test/kanban_unit_and_security_test.dart` の全静的・動的純粋性アサーションが一切の条件緩和なしで pass すること。
4. **Windows AOT 3 バイナリ再ビルド＆クリーン `PATH` 単体起動・NDJSON 純度検証（`E1`）**:
   - `mise run build` により `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` を再生成した上で、`stage3_architecture_and_purity_test.dart` の `Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324]` テストグループ（`dart`/`mise` 除外 `PATH` での単体起動・`initialize`・`KANBAN_READY`・並列 Worker + `stdio` MCP 下の NDJSON 純度＆秘密非漏洩）が全件 pass すること。
5. **実装構造・責務分離・互換境界のコード照合（`E3`）**:
   - `REQ-01`〜`REQ-10` に定めた GodClass 分解、デザインパターン集約、単一カタログ／レジストリ化、Facade／再エクスポート互換、およびハード制約遵守を実コードと差分で独立照合すること。

### 3.2 検証の対象外（Out-of-Scope Verification）
- **外部クラウド／実稼働ローカル LLM サーバーへのライブ推論通信（`E2`）**: 外部 LLM API 課金や実機モデル推論は行わず、既存の決定論的モック HTTP / `stdio` サーバーによる `E1` 自動テストでプロトコル互換を検証する。
- **実ブラウザ（GUI / Headless）を用いた画面操作観測（`E2`）**: `packages/agent_workbench/web/` の UI コード自体は今回変更対象外であり、`web:check` と `KanbanServer` / `KanbanAcpBridge` の HTTP・WebSocket 統合テスト（`E1`）で完全に担保できるため対象外とする。
- **性能ベンチマーク評価（`E4`）および `EX` 代替承認**: 新規の性能数値目標は設けないため `E4` は使用せず、上記項目は未実施の代替（`EX`）ではなく合意済みの「対象外」として区分する。

---

## 4. 未決事項（A / B）と確定済み合意事項

### 4.1 未決事項の分類結果
- **A（調査・観測で解ける技術的未確認事項）**: **0 件**
  - 基準ソース版（`503ba4c1cba242646ae194ce47cbd29fc98279f6`）における全 7 パッケージのファイル構成・行数・依存方向、テストからの直接 `lib/src/` import 全 17 パス（11 テストファイル・25 import 文）、および `E3-1`〜`E3-5`・Workbench 純粋性テストの全アサーション条件を実コードで裏取り済みである。内部サブクラスの具体的なファイル名・メソッド分割粒度は次工程 `PT-02`（`fm-dev-architect`）の通常設計範囲で確定できる。
- **B（利用者の判断が必要な矛盾・曖昧さ）**: **0 件**
  - リファクタリング 4 目標、Wave 1〜5 の段階構成、`Full` 区分での計画策定、および「外部挙動は一切変えず全テストをパスさせる」維持方針がいずれも利用者より明示合意済みであり、要求確定を阻害する矛盾や仕様分岐は存在しない。

### 4.2 反映済みの利用者合意・前提（トレーサビリティ）

| 合意ID | 対象範囲 | 確定内容 | 反映先 |
| --- | --- | --- | --- |
| `C1` | プロセス区分・段階構成 | `Full` 区分とし、下位レイヤー順の 5 段階（Wave 1: `agent_wire`/`agent_kernel`/`agent_domain` → Wave 2: `agent_drivers` → Wave 3: `agent_runtime/board` → Wave 4: `agent_runtime` 実行系・Bootstrap → Wave 5: `agent_acp`/`agent_workbench`）で各段階のテストグリーンを保ちながら進める。 | `20_app_requirement.md` §3.1、`30_requirement.md` `REQ-01`〜`REQ-10` |
| `C2` | 外部挙動・互換性・純粋性維持 | 外部挙動・ワイヤプロトコル・永続スキーマ・公開バレル・テスト直接参照 `lib/src/` パス・`E3-1`〜`E3-5` 純粋性検査・単体 AOT 3 `.exe` 稼働を 100% 維持し、主要 GodClass は公開シグネチャ不変の薄い Facade または `export` バレルとして残す。 | `30_requirement.md` §1.1〜§1.4、`REQ-01`〜`REQ-10` |
