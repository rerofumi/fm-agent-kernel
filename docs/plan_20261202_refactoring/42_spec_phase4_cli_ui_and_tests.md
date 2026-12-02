# 42_spec_phase4_cli_ui_and_tests — Phase 4 詳細設計（CLI / Web UI モジュール化・テスト共通基盤・全体統合）

- 親仕様書: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md)
- 対象要求: `REQ-09` 〜 `REQ-10`（確定合意 `B-04` 含む）
- 定義する設計ID: `[D-1324]` 〜 `[D-1328]`

---

## 1. `REQ-09`: CLI クライアント分割・Web UI 実アセット化・差分更新化

D-1324: `AcpCliRunner` 4 ファイル分割と `E3-5` 出力純度スキャン対象拡張
- **対応 REQ**: `REQ-09`
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/cli/`:
    1. `acp_cli_runner.dart`（`AcpCliRunner` オーケストレータ、`buildArgParser`、`resolveDaemonLaunch`、デーモンプロセス起動・シャットダウン、`context inspect` サブコマンド分岐；既存の公開メソッド `run`, `writeProcessesSnapshot`, `writeTurnEndedSummary` 署名は維持）
    2. `cli_slash_commands.dart`（`/model`, `/effort`, `/status`, `/rollback`, `/cancel`, `/ps`, `/pause`, `/resume`, `/kill`, `/stack`, `/diff`, `/context`, `/reload`, `/skills`, `/growth`, `/reflect`, `/answer` の解析と JSON-RPC 呼び出し）
    3. `cli_session_renderer.dart`（`session/update` ストリーム表示、ANSI カラー制御、`[WARN:CacheMiss]`、サスペンド要約、ターン終了サマリの整形出力）
    4. `cli_permission_and_stdin.dart`（`CliPermissionPolicy`、対話 `1/2/3` 承認プロンプト、ターン実行中の `/cancel`・`/ps`・`/pause` 割り込み `StdinLineRouter`）
  - **`E3-5` スキャン対象更新**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の CLI 純度検査対象を `packages/agent_acp/lib/src/cli/` 配下の全 `.dart` ファイル（および `packages/agent_workbench/lib/src/`）へ拡張し、SSRF 緩和フラグやクラッシュ注入バックドアが分割後ファイルにも一切混入しないことを保証する。

D-1325: Kanban Web UI 実アセット（`.html`/`.css`/`.js`）分割と決定論的 `embed_web_assets.dart`
- **対応 REQ**: `REQ-09`
- **実アセット配置構成（`packages/agent_workbench/`）**:
  - `web/index.html`（HTML テンプレート骨格；`<style>/*__INLINE_CSS__*/</style>` と `<script>/*__INLINE_JS__*/</script>` プレースホルダおよび `<meta name="csrf-token" content="__CSRF_TOKEN__" />` を保持）
  - `web/styles.css`（3 ペイン・ダイアログ・バッジ・レスポンシブ CSS）
  - `web/js/`（機能別 Vanilla ES2022 JS ファイル群；ビルド時に固定順序で単一 IIFE スコープ内へ連結されるためブラウザ ES Module ネットワークフェッチを必要とせず単一 HTML 応答で完結する）:
    1. `01_state_and_api.js`（CSRF トークン取得、共通 `api()` ラッパ、`escapeHtml`、クライアント状態・キャッシュ管理）
    2. `02_pane_chat_team.js`（Pane 1: Bootstrap バナー、チャット送受信、`session_update` ストリーム描画、Team Room ログ）
    3. `03_pane_kanban_board.js`（Pane 2: 6 レーン描画、カード詳細・ガバナンス・予算メータ、`needs_input` 回答、Rework、`jj diff` 表示、カード作成・編集モーダル）
    4. `04_pane_persona_growth.js`（Pane 3: ペルソナ定義インスペクタ、スキル成熟度・共有昇格、Growth Timeline・`growth_revert`）
    5. `05_ws_and_init.js`（WebSocket 接続・再接続、イベント種別ディスパッチ `[D-1326]`、DOM イベントリスナ結線、`window.__fmWorkbenchHelpers` 公開）
- **決定論的バンドル生成スクリプト `packages/agent_workbench/tool/embed_web_assets.dart`**:
  - **外部パッケージ依存ゼロ**: `dart:io` と `dart:convert` のみで動作する（Node.js / npm 等不要）。
  - **OS 非依存のバイト完全一致規則**:
    1. 入力ファイルの読込時に `\r\n` および単独 `\r` をすべて `\n`（LF）へ正規化する。
    2. `web/js/*.js` はファイル名 ASCII 昇順（明示固定リストと一致検証）で `\n` 連結する。
    3. Dart の raw トリプルクォート文字列（`r'''...'''`）エスケープまたは UTF-8 文字列リテラルとして `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（単一生成ファイル；旧 `kanban_ui_script.dart` / `kanban_ui_styles.dart` は統合廃止）を LF 改行で書き出す。これにより `build/acp_kanban_app.exe` は実行時に `web/` ディレクトリを一切参照せず単体動作を維持する。
  - **同期検証モード（`--check`）と自動テスト**:
    - `dart run packages/agent_workbench/tool/embed_web_assets.dart --check` はメモリ上で生成した文字列とディスク上の `lib/src/kanban_ui_assets.dart`（LF 正規化比較）が 1 バイトでも異なれば終了コード `1` を返す。
    - `packages/agent_workbench/test/kanban_workbench_ui_test.dart` 内でも同じビルダー関数を呼び出して `kanbanIndexHtml` との完全一致をアサートし、実アセット編集後の再生成忘れを `dart test` で確実に検出する。
  - **セキュリティ不変条件（`E3-4` 維持）**: `web/**` および生成済み `kanban_ui_assets.dart` の双方で外部 `https?://` URL 0 件、インライン `on*=` イベントハンドラ 0 件、`escapeHtml` による XSS 防御、CSP ヘッダ互換を維持する。

D-1326: Kanban Web UI の WebSocket イベント種別限定リフレッシュと状態キャッシュ失効規則
- **対応 REQ**: `REQ-09`
- **課題**: 現行 `kanban_ui_script.dart` L1164-1188 の `handleWsMessage` は、`board_event` や未知イベントのたびに全体 `refresh()` を呼び、`GET /api/state` に加えて毎回 `inspectSelectedPersona()`（`GET /api/personas/inspect`）と `refreshGrowthTimeline()`（`GET /api/growth/timeline`）を無条件に連発している。
- **イベント種別ごとの対象限定更新設計**:
  - クライアント状態に `loadedPersonaInspectorId`（現在キャッシュ済みのペルソナ ID）と `personaInspectorStale` / `growthTimelineStale` フラグを導入する。
  - WebSocket メッセージ種別ごとの更新範囲を以下に限定する:
    1. **`snapshot`（初回接続・WS 再接続直後）**: `state = msg` を反映して全ペイン描画し、`personaInspectorStale = true` / `growthTimelineStale = true` として Mode B/C 時のみ `inspectSelectedPersona()` と `refreshGrowthTimeline()` を 1 回取得する。
    2. **`session_update` / `team_event`**: チャットストリーム・Team Room 配列への差分追記と `renderPane1Chat()` のみ実行し、**HTTP API 再取得を 0 回**とする。
    3. **`board_event`**:
       - ペイロード内の `msg.card` が完全なカードオブジェクトを持つ場合はローカル `state.cards` 内の該当カードをインプレース更新（または新規追加）し、ヘッダ・権限バナー確認が必要な場合のみ軽量 `refreshStateOnly()`（`GET /api/state` のみ）をデバウンス（例: 同一イベントループ内の多重到着合流）実行する。
       - **`inspectSelectedPersona()` および `refreshGrowthTimeline()` は一切呼ばない**（カード状態遷移だけではペルソナ定義ファイルや成長履歴は不変のため）。
    4. **`growth_event`（`skill_created`, `skill_patched`, `persona_bootstrapped`, `growth_reverted`, `skill_promoted` 等）**:
       - 成長履歴が変化したため `refreshGrowthTimeline()` を実行する。
       - イベントの `msg.personaId` が現在選択中の `selectedPersonaId` と一致する場合、または `'shared'` の場合、または `persona_bootstrapped` の場合は `personaInspectorStale = true` とし、`inspectSelectedPersona()`（および `persona_bootstrapped` 時は `refreshStateOnly()` で `needsBootstrap` 解除反映）を実行する。無関係な他ペルソナの個人スキル更新時は選択中ペルソナ定義の再取得を行わない。
    5. **`permission_request` / `permission_cancelled` / その他制御通知**: `refreshStateOnly()`（`GET /api/state` のみ）を実行し、Pane 3 の重い 2 API は呼ばない。
- **キャッシュ失効と明示再取得トリガ**:
  - 以下の操作時は必ずキャッシュを失効させて即時再取得する: (a) ユーザーが別ペルソナピルを選択した時（`selectedPersonaId !== loadedPersonaInspectorId`）、(b) `Reload Context` ボタン押下時、(c) スキル共有昇格（`Promote to Shared`）または `Revert Growth` 実行成功時、(d) WebSocket 再接続時の `snapshot` 受信時。

---

## 2. `REQ-10`: 共通テストハーネス整備・`safeDeleteDir` 統一・全体検証統合（`B-04`）

D-1327: 共通テストハーネス（`test/support/`）整備と Windows リトライ付き `safeDeleteDir` 統一
- **対応 REQ**: `REQ-10`
- **パッケージ別 `test/support/` 配置（公開 `lib/` には含めず製品バイナリを汚染しない）**:
  1. `packages/agent_wire/test/support/wire_test_support.dart`:
     - `InMemoryByteStreamPair`（双方向 `StreamController<List<int>>` ペア生成・クリーンアップ）
     - `safeDeleteDir(Directory dir, {int maxAttempts = 6})`（Windows ファイルハンドル解放遅延 `PathAccessException` / `FileSystemException` に対する指数バックオフリトライ削除）
  2. `packages/agent_drivers/test/support/driver_test_support.dart`:
     - `safeDeleteDir` / `createTempTestDir(String prefix)`（`addTearDown` 自動登録付き）
     - `initTempJjRepo({String prefix, Map<String, String> initialFiles})`（`jj git init --colocate`、テスト用 `user.name`/`user.email` 設定、初期ファイル書込を実行する共通フィクスチャ）
     - `FakeLlmDriver`（決定論的応答キュー・リクエスト記録・エラー注入対応）および `FixedContextWindowSource`
  3. `packages/agent_runtime/test/support/runtime_test_support.dart`:
     - 上記同等の `safeDeleteDir`、`initTempJjRepo`、`initTempBotHome({List<String> personas, bool initialized = true})`、`ScriptedFakeLlmDriver`、`FixedContextWindowSource` を集約し、`agent_runtime/test/*` 内の重複定義を統合する。
  4. `packages/agent_acp/test/support/acp_test_support.dart` & `packages/agent_workbench/test/support/workbench_test_support.dart`:
     - インメモリ ACP ペアハーネス、ループバック HTTP JSON クライアントヘルパ、`resolveRepoRoot()`、`safeDeleteDir` を集約する。
- **生 `deleteSync(recursive: true)` の置換対象（Windows 並列テスト Flaky 防止）**:
  - `packages/agent_drivers/test/` 配下で一時ディレクトリに対して生の `.deleteSync(recursive: true)` を呼んでいる **全 17 ファイル** を `await safeDeleteDir(dir)`（`createTempTestDir` の自動 `addTearDown`）へ置換する:
    1. `anti_git_habit_hook_test.dart`
    2. `board_card_store_test.dart`
    3. `exec_policy_and_classifier_test.dart`
    4. `execution_roots_and_config_fallback_test.dart`
    5. `five_tier_skills_and_snapshot_test.dart`
    6. `fs_cas_test.dart`
    7. `fs_read_test.dart`
    8. `gemini_explicit_cache_test.dart`
    9. `growth_revert_and_promote_driver_test.dart`
    10. `jj_lock_registry_and_workspace_naming_test.dart`
    11. `jj_read_test.dart`
    12. `jj_tx_test.dart`
    13. `llm_drivers_test.dart`
    14. `llm_router_reasoning_effort_test.dart`
    15. `models_config_and_catalog_test.dart`
    16. `new_providers_driver_test.dart`
    17. `provider_execution_queue_test.dart`, `session_snapshot_and_job_store_test.dart`, `skill_mutation_validator_test.dart`, `skills_and_hooks_test.dart`, `vfs_persona_acl_driver_test.dart`, `win32_job_exec_test.dart`（計 22 ファイルすべてのディレクトリ再帰削除を一括置換；テストケース内の単一通常ファイル削除 `File(...).deleteSync()` やジャンクションリンク単体削除は対象外としてそのまま維持）。
  - あわせて `agent_kernel/test`, `agent_domain/test`, `agent_runtime/test`, `agent_acp/test`, `agent_workbench/test` に残る一時ディレクトリ `deleteSync(recursive: true)` もすべて `safeDeleteDir` に統一する。

D-1328: 最終 7 パッケージ構成・`mise.toml`・`README.md`・純度テスト・AOT 3 バイナリ検証統合（`B-04`）
- **対応 REQ**: `REQ-10`（確定合意 `B-04`）
- **ワークスペース・ビルド・ドキュメント更新箇所**:
  1. **ルート `pubspec.yaml`**: `workspace:` に `packages/agent_wire`, `packages/agent_kernel`, `packages/agent_domain`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`, `packages/agent_workbench` の全 7 パッケージを登録する。
  2. **`mise.toml`**:
     - `build:daemon`: `dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe`
     - `build:cli`: `dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe`
     - `build:kanban`: `dart compile exe packages/agent_workbench/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe`
     - `[tasks.test]`（任意追加または標準コマンド）で全 7 パッケージのテストスイートを一括指定可能にする。
  3. **`README.md`**: 「1. パッケージ構成」表を 4 パッケージから最終 7 パッケージ構成（責務・主要コンポーネント）へ更新し、全 7 パッケージ対応の `dart test` コマンド例および `dart run packages/agent_workbench/bin/acp_kanban_app.dart` 開発起動例へ更新する。
  4. **`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の最終化**:
     - `E3-1`: `agent_wire` のエンジン依存ゼロ、`agent_kernel` の禁止依存（`agent_domain`・`dart:ffi` 含む）ゼロ・`vfs_namespace.dart`（読取専用パス・シンボリックリンク実体解決 `[D-008]`）以外の全ファイルで `dart:io` import ゼロ・`agent_kernel/lib/` 全体でホストファイル書込／`Process`／`HttpClient`／`HttpServer`／`Socket`／`stdout` 参照ゼロ、`agent_domain` のドライバ/ランタイム/I/O 依存ゼロを検証。
     - `E3-2`: 子 Isolate の `JjDriver` 非複製と `packages/agent_drivers/lib/src/jj/jj_driver.dart` 内の `final AsyncMutex _mutex` 宣言 1 件を検証。
     - `E3-3`: 全エンジンパッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, および `agent_acp` デーモン経路）の直接 `stdout` 参照ゼロを検証。
     - `E3-4`: `packages/agent_workbench` のエンジン非依存・外部 `https?://` URL ゼロ・`loopbackIPv4` 限定バインド（`[D-1319]`）を検証。
     - `E3-5`: 3 本の本番バイナリと分割後の `cli/*`・`workbench` 全ソースに SSRF 緩和フラグ／クラッシュ注入バックドアが 0 件であることを検証。

---

## 3. Phase 4 および最終全体受入確認手順（`30_requirement.md`・`B-04` 対応）

※`B-04` 合意に基づき、ライブ外部 LLM 通信および実ブラウザ手動操作（`E2`）は対象外とし、設計上の必須条件として復活させない。

1. **`REQ-09` 確認（`E1 + E3`）**:
   - `dart run packages/agent_workbench/tool/embed_web_assets.dart --check` が終了コード `0` で成功し、CRLF 入力を与えても LF 正規化された同一出力になる単体テストが pass することを確認する。
   - `packages/agent_workbench/test/kanban_workbench_ui_test.dart` で、(a) `kanbanIndexHtml` に外部 URL・インラインハンドラが 0 件であること、(b) `board_event` 処理時に `/api/personas/inspect`・`/api/growth/timeline` が呼ばれず、`growth_event` やペルソナ切替・再接続 `snapshot` 時には正しく再取得されることを検証する。
   - 分割後の `AcpCliRunner` 関連テスト（スラッシュコマンド・承認・バッチ実行・`context inspect`）および `E3-5` が全件 pass することを確認する。
2. **`REQ-10` および全体完了確認（`E1 + E3`、`B-04` 上限）**:
   - ルートで `mise exec -- dart pub get` および `mise exec -- dart analyze` を実行し、全 7 パッケージでエラー・警告 **0 件** であることを確認する。
   - 全 7 パッケージの自動テストを一括実行し、全件 pass することを確認する:
     `mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
   - Windows AOT 3 バイナリを `mise run build` で再ビルドし、`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` が生成されること、および `dart` / `mise` を `PATH` から除外したクリーン環境で起動・`--help`・NDJSON `stdio` 純度テスト（`stage3_architecture_and_purity_test.dart` の単体実行グループ）が全件 pass することを確認する。
