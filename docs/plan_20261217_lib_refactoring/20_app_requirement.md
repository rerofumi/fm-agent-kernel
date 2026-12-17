# 20_app_requirement — 利用場面・対象環境・今回の範囲と対象外

## 1. 利用場面と代表的な保守・稼働シナリオ

本プランは外部ユーザー向けの新機能追加ではなく、全 7 パッケージの内部アーキテクチャ整理（振る舞い不変のリファクタリング）である。そのため、「保守開発者／AI エージェントがコードを読解・拡張する開発場面（シナリオ ①〜④）」と「既存バイナリ・クライアント・テストが稼働する実行場面（シナリオ ⑤）」の双方で現行（Before）と整理後（After）の期待結果を定義する。

### シナリオ ①：カンバン台帳・カード状態遷移・本流統合ロジックの読解と改修
- **場面・入力**: 開発者がカンバンカードの CRUD、職務分掌（SoD）検証、依存 DAG 循環検出、起動時 3-way 整合、自動アーカイブ、または `done` 時本流統合・Plan Squash のいずれか 1 機能を確認・修正する、あるいは `BoardCard` に新規メタデータフィールドを追加する。
- **現行（Before）**:
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart` 1 ファイル（7,160 行・63 メソッド）に全操作が集中し、30 箇所以上で `store.save` → メモリ更新 → `_cardMutex` 解放 → イベント配信の手書きボイラープレートが重複している。
  - ペルソナ探索・`@mention` 解決が Syscall 定義ファイル `persona_board_syscalls.dart`（2,206 行）内に置かれて逆方向依存を生み、`BoardCard`（`board_card.dart` 2,296 行）と `board_card_markdown_codec.dart` の YAML フロントマター出力も手書きで二重管理されている。
- **整理後（After）の成功結果**:
  - `WorkspaceTaskLedger` は全公開シグネチャを維持する薄い Facade となり、内部は `LedgerTransaction`（Unit of Work）を共有する責務別サービス群（StateStore / DAG 検査 / CRUD / 起動時復元整合 / 積層カスケード / ガバナンス遷移・予算 / 削除・自動アーカイブ / 本流統合・Plan Squash）および共通検証器 `CardMutationValidator` へ分離されている。
  - `BoardCard` 周辺は `agent_domain/lib/src/board/` 配下の責務別ファイル（Enum・ヘッダ・予算・議論/入力プロンプト・カードモデル・状態遷移機械）へ分割され、JSON と Markdown YAML フロントマターのフィールド同期漏れが構造的に防止される。
  - `BoardCoordinator.transitionCard` 後の副作用（学習フック・本流統合・自動ディスパッチ・チャット通知）が疎結合な遷移サブスクライバパイプラインで追跡でき、対象責務のファイルのみを読んで安全に改修できる。

### シナリオ ②：新規 LLM プロバイダまたは新規モデルファミリーの対応追加
- **場面・入力**: 開発者が新しい LLM プロバイダ設定、または既存プロバイダ内の新モデル系統（推論 Effort 対応段階・Vision 可否・最小明示キャッシュトークン・既定コンテキスト長）を追加・調整する。
- **現行（Before）**:
  - `ProviderEndpointRegistry`、`ModelsConfig`、`ModelCatalogService`、`ContextWindowResolver`、`ReasoningEffortMapper`、`VisionCapabilityResolver`、`GatewayExplicitCachePolicy`、`GeminiDriver`、`LlmRouter` 等、最大 9 ファイルに分散した 7 プロバイダ分岐 `switch` やモデル名プレフィックス表を横断修正する必要がある。
  - `LlmChatSyscallExecutor`（1,475 行）、`GeminiDriver`（1,158 行）、`OpenAiDriver`（1,073 行）も単一ファイルにキャッシュ管理・Wire 変換・SSE 解析・リトライ・6 箇所の監査ログ記録を混在させている。
- **整理後（After）の成功結果**:
  - プロバイダ別の接続・カタログ・コンテキスト長解決戦略（`LlmProviderStrategy`）とモデル系統別の宣言的スペック表（`ModelFamilySpec`）に集約され、モデル系統やプロバイダ特性の追加が宣言的テーブル／Strategy の局所登録で完結する（既存コンストラクタのフラット名前付き引数は互換維持）。
  - `LlmChatSyscallExecutor`・`GeminiDriver`・`OpenAiDriver` がコンテキスト準備／メディア解決／リトライ／明示キャッシュ／Wire Codec／Stream Parser へ分離され、監査ログ出力も単一パイプライン終端に統合される。

### シナリオ ③：新規 Syscall（エージェント用ツール）の追加と権限・露出制御
- **場面・入力**: 開発者が新しい `sys_*` システムコール（スキーマ、引数検証、必要な `CapRight`、Ring 3／Consult／GroupChat での露出可否、ACP ツール表示タイトル／種別）を追加する。
- **現行（Before）**:
  - 個別定義ファイルに加え、`process_syscalls.dart`（権限マップ・GroupChat 拒否セット・Ring 3/Consult 除外セット・`filterToolSchemasForPcb`）、`SessionContextCompiler.buildAllToolSchemas`、`KernelBootstrap.create`、`LeadAgent.passGateMutatingBoardTools`、`AcpEventMapper`（3 つの `switch`）の計 6〜7 ファイルを同時修正しなければならず、片方のフィルタへの追記漏れリスクがある。
  - 子／内省／相談セッションを起動する箇所でも `KernelBootstrapConfig` の約 35 フィールドを手動転記している。
- **整理後（After）の成功結果**:
  - スキーマ・ハンドラ生成・必要権限・露出ポリシーフラグを一体化した `SyscallCatalogEntry`（および宣言的ガード `SyscallAccessGuard`）を単一カタログに登録するだけで、`KernelBootstrap`・`SessionContextCompiler`・PCB スキーマフィルタ・`LeadAgent` が同一のカタログ定義を参照する。
  - ACP イベント表示側も `AcpSyscallDescriptor` カタログで一元管理され、派生セッション設定も `KernelBootstrapConfig.deriveChildSession` により設定追加時の転記漏れがなくなる。

### シナリオ ④：新規 ACP RPC・CLI スラッシュコマンド・Workbench HTTP API の追加
- **場面・入力**: 開発者が `_fm_agent_os/*` 拡張 RPC、対応する `acp_cli_client` のスラッシュコマンド、および `acp_kanban_app` のローカル HTTP API／Bridge メソッドを追加する。
- **現行（Before）**:
  - `AcpServer._handleRequest` の 55 分岐 `switch` と 39 メンバ級 `AcpServerHost`、`CliSlashCommandHandler.tryHandle` の長大な `if` 連鎖と各コマンドの手書き `for` 引数解析、`KanbanAcpBridge`（`part` 合算 3,336 行）、`KanbanServer._handleMutatingApi`（726 行級 `switch`）をそれぞれ横断編集する必要がある。
  - RPC メソッド名文字列や JSON パラメータ抽出、`configOptions` 解析が Server / CLI / Workbench に重複実装されている。
- **整理後（After）の成功結果**:
  - `agent_wire` に共通の `AcpMethods` 定数・`WireJsonParamsReader`・`WireConfigOptionsSnapshot` が整備され、3 層で共有される。
  - `AcpServer` は DI／ワークスペース状態／Bootstrap 結線／通知配信が分離され、各ハンドラモジュールが `AcpRpcRouter` へ自己登録する。
  - CLI は `CliSlashRegistry`（Bot モード制約・実行中可否・`/help` 自動導出）・`CliArgsCursor`・`CliTurnExecutor` により宣言的にサブコマンドを追加でき、Workbench も `part` を廃止した 6 コンポーネント構成の `KanbanAcpBridge` と `KanbanServer` の宣言的ルートテーブルへ整理される。

### シナリオ ⑤：既存クライアント・自動テスト・単体 AOT 3 バイナリの無変更継続稼働
- **場面・入力**: 既存の全 151 テストファイルの実行（`mise run check`）、および `mise run build` で生成された 3 本の Windows 単体実行ファイル（`build/agent_os_daemon.exe`、`build/acp_cli_client.exe`、`build/acp_kanban_app.exe`）を `dart` / `mise` を含まないクリーン `PATH` 環境で起動・通信させる。
- **現行（Before）と整理後（After）の共通期待結果（100% 維持）**:
  - ACP v1 `stdio` NDJSON プロトコル、全 `_fm_agent_os/*` 拡張 RPC、全システムコール名・引数・エラーコード、CLI 引数・スラッシュコマンド出力仕様、Kanban Web UI の HTML/CSS/JS 配信・REST/WebSocket 応答、および `.agent_os/**`・`<botHome>/board/**` 等の永続データ読み書き結果がリファクタリング前と完全に一致する。
  - 全 7 パッケージの公開バレルと既存テストが直接 import している 17 本の `lib/src/` パス（11 テストファイル・25 import 文）が維持され、既存テストを壊さずに全件 pass する。

---

## 2. 対象環境

- **OS / シェル**: Windows 11 64-bit / PowerShell (`pwsh`)
- **ツールチェイン**: `mise` タスクランナー + Dart SDK `3.14.1`（ルート `pubspec.yaml` SDK 制約 `^3.10.0`、Pub Workspaces 構成）
- **VCS**: Git および Jujutsu (`jj`) colocated リポジトリ
- **対象ワークスペースパッケージ（全 7 パッケージ）**:
  1. `packages/agent_wire`（エンジン非依存 Pure-Dart Wire プロトコル・共通ユーティリティ層）
  2. `packages/agent_kernel`（Ring 0 TCB カーネル層）
  3. `packages/agent_domain`（純粋ドメインモデル・状態遷移層）
  4. `packages/agent_drivers`（LLM・`jj`・HostFS・Win32 Job Object・MCP・Web・永続ストア等の具体ドライバ層）
  5. `packages/agent_runtime`（カンバン台帳・マルチアクターセッション・プロセス実行・Bootstrap ランタイム層）
  6. `packages/agent_acp`（ACP v1 `stdio` デーモンサーバー & マルチペルソナ対応 CLI クライアント層）
  7. `packages/agent_workbench`（`agent_wire` のみに依存する Pure-Wire ローカル Web カンバンワークベンチ層）
- **ビルド成果物**:
  - `build/agent_os_daemon.exe`
  - `build/acp_cli_client.exe`
  - `build/acp_kanban_app.exe`

---

## 3. 今回の範囲（In-Scope）と省くもの（Out-of-Scope）

### 3.1 今回の範囲（In-Scope）
1. **Wave 1〜5 にわたる全 7 パッケージの手書き `lib/` 内部構造整理**:
   - **Wave 1（基盤・純粋モデル層）**: `agent_wire`（共通プロトコル定数・パラメータリーダ・`configOptions` スナップショット追加）、`agent_kernel`（`Quota` 3 軸演算集約、`page_types.dart` 分割、`VfsNamespace` 純粋 ACL/パス正規化分離、`SyscallGate` パイプライン整理）、`agent_domain`（`board_card.dart` 6 分割・`JsonMapReader` 活用・`copyWith` 整理）。
   - **Wave 2（ドライバ層）**: `agent_drivers` の LLM カタログ集約（`LlmProviderStrategy` & `ModelFamilySpec`）、`LlmChatSyscallExecutor` / `GeminiDriver` / `OpenAiDriver` 分解、共通 JSON/Gateway ヘルパ統合、`JjMainlineMergeOps` 2 分割と `jj` 共通操作ヘルパ化、`SysExecClassifier` 分離、`WorkspacePageFreshnessChecker` Clean Page 再取得 Strategy 化、`BoardCardMarkdownCodec` フィールド同期化。
   - **Wave 3（カンバン台帳層）**: `agent_runtime/lib/src/board/` の `WorkspaceTaskLedger`（7,160 行）への `LedgerTransaction`（Unit of Work）導入と責務別サービス群への解体、`CardMutationValidator` 共通化、`PersonaBoardSyscalls`（2,206 行）からのペルソナ探索・メンションルータ分離による依存逆転解消、`BoardEventBusRunner` / `BoardCoordinator` 整理。
   - **Wave 4（ランタイム実行系・Bootstrap 層）**: `agent_runtime` の `SyscallCatalog` / `SyscallDescriptor` & `SyscallAccessGuard` 導入、`KernelBootstrapConfig.deriveChildSession` 導入、`WorkspaceScopedRegistry<T>` / `DrainableAsyncQueue` 共通化、`KernelBootstrap` / `ActorSessionManager` / `IsolateWorkerHost` / `BackgroundJobScheduler` / `ProcessRunner`（`LeadAgent`） / `GroupChatOrchestrator` / `RetrospectiveRunner` の責務分解。
   - **Wave 5（ACP Server / CLI / Workbench 層）**: `agent_acp` の `AcpServer` 分離と自己登録型 `AcpRpcRouter` 化、各種 RPC ハンドラ分割、`AcpEventMapper` カタログ化、CLI の `CliSlashRegistry` / `CliArgsCursor` / `CliTurnExecutor` 導入とコマンド分割、および `agent_workbench` の `KanbanAcpBridge` `part` 廃止＋6 コンポーネント分解、`KanbanServer` 宣言的ルートテーブル化。
2. **抽出された新規内部コンポーネント・カタログ・Unit of Work に対する単体テスト補強および全既存テスト・純粋性検査・AOT 3 バイナリ単体起動確認**。
3. **リファクタリング後の内部モジュール構成に合わせた現行設計ドキュメント（`docs/architect.md` 等、必要な範囲）の完了時同期**。

### 3.2 省くもの・対象外（Out-of-Scope）
1. **外部仕様・ワイヤプロトコル・永続化スキーマの変更**:
   - ACP v1 / `_fm_agent_os/*` RPC のメソッド名・引数・戻り値・通知ペイロードの変更、システムコールの仕様変更、CLI コマンド名・フラグ仕様の変更、`.agent_os/**` や `card.md` 等の永続データ形式変更は一切行わない。
2. **自動生成ファイルの手書き編集および Web フロントエンド資産の再構成**:
   - `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（16,045 行、`mise run web:embed` による自動生成物）の手書きリファクタリング、および `packages/agent_workbench/web/` 配下の全 10 ファイル（`index.html`, `styles.css`, `js/01_*.js`〜`08_*.js`）の分割構成変更や UI 変更は対象外とする（`mise run web:check` による完全一致を維持する）。
3. **7 パッケージ構成自体の再編・新規外部 Pub パッケージ依存の追加**:
   - 現行の 7 パッケージ境界および外部依存セットは変更しない。
4. **合意のない新規数値ゲートや性能ベンチマーク目標の設定**:
   - レイテンシ・メモリ使用量等の新規性能目標や、「全ファイルを機械的に N 行以下にしなければ不合格」といった恣意的な行数上限ゲートは設けない（300〜600 行は設計上の分割目安とする）。
5. **外部クラウド／実稼働 LLM へのライブ API 課金通信および実ブラウザ GUI 手動操作（`E2`）**:
   - 外部 LLM との実通信推論や実ブラウザ起動による画面操作観測は検証対象外とし、決定論的モック HTTP / `stdio` / 実 `jj` 隔離リポジトリ自動テスト・純粋性テスト・AOT 単体起動テスト（`E1` + `E3`）で検証する。
