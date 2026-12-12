# 41_work_packages.md — ワークパッケージ計画・排他ファイル所有権・依存 DAG・完了確認手順（`acp_cli_client` マルチペルソナ Bot モード導入＆テスト CLI 実用拡張）

- **プラン**: `docs/plan_20261212_cli_multi_persona_mode/`（区分: `Full`、`worklog: disabled`）
- **基準ソース版**: Git `HEAD` `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`（未コミット製品変更 `0` 件、既存 `*_test.dart` `119` 件）
- **入力正本**:
  - 要求・受入条件・検証範囲: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-08`）
  - 全体構造・横断契約・変更影響マップ: [40_specification.md](./40_specification.md)
  - 詳細仕様①（`agent_wire` Bot Home 自動検出・`--mode` 解決・状態機械・`/use`・グループ対話＆アクター描画）: [42_spec_mode_and_session_routing.md](./42_spec_mode_and_session_routing.md)（`[D-1601]` 〜 `[D-1606]`）
  - 詳細仕様②（`/kanban`・`/board`［D-2/D-3］・`/personas`・`/history`・`/workspace`・全 9 種非同期通知）: [42_spec_bot_board_kanban_commands.md](./42_spec_bot_board_kanban_commands.md)（`[D-1607]` 〜 `[D-1611]`）
  - 詳細仕様③（未知 `/` fail-closed・汎用 `/rpc`・既存不具合修正 4 点・バッチ補助・現行文書＆Pure-Wire／AOT 維持）: [42_spec_cli_foundation_and_docs.md](./42_spec_cli_foundation_and_docs.md)（`[D-1612]` 〜 `[D-1616]`）
- **進捗管理正本**: [90_status.md](./90_status.md)

> [!IMPORTANT]
> - 優先順位・副作用許容境界（Fail-Closed）・セッションキャッシュ失効規則・各コマンドおよび通知のワイヤ／出力契約の正本は [40_specification.md](./40_specification.md) §2 および各 `42_spec_*.md` の該当設計 ID（`[D-1601]`〜`[D-1616]`）に置く。本計画書では判断規則を独自表現に書き直さず、正本仕様箇所への参照と各 WP の作業境界・実施手順・確認条件を定義する。
> - 各 WP（最終統合検証 `WP-6` を含む）の完了条件は要求に対する作業結果の確認であり、**それ自体で `REQ-01`〜`REQ-08` の `Acceptance: pass` を確定するものではない**。全 WP 完了後、Lv.2 `implement` leader は独立した `fm-dev-acceptance` 専門役へ成果版と証跡（`E1` / `E2` / `E3`）を引き渡して受け入れ判定を受けること。

---

## 1. WP 分割方針・コンパイル成立性・依存 DAG・排他ファイル所有権

### 1.1 分割方針と各段階の単独コンパイル成立性（全 6 WP 構成）

1. **先行基盤の確定と中間コンパイル衝突の完全排除（`WP-1`）**:
   - 後続の複数 CLI モジュールが共通参照する `WorkspaceModeResolver` / `SharedDaemonLauncher`（`packages/agent_wire`）、`KanbanCliRunner` 委譲整理（`packages/agent_workbench`）、コールド子デーモンでの `--resume-session` リロードを成立させるサーバー側最小補強（`acp_server.dart`, `session_rpc_handlers.dart`）、およびマルチセッション状態機械 `cli_mode_and_session_state.dart`（`CliTargetKind`, `CliPersonaSessionEntry`, `CliSessionState`, `CliLineAction`, `cliAsStringMap`）を最初に確定する。
   - **コンパイル成立性の設計**: 現行の `cli_session_renderer.dart`（旧 `CliSessionState` を定義）および `cli_slash_commands.dart`（旧 `CliLineAction` を定義し、`if (state.cwd != null)` や `state.personaId` を参照）は `acp_cli_runner.dart` と密結合している。`WP-1` では新設ファイル `cli_mode_and_session_state.dart` の追加のみを行い既存 CLI 3 ファイルには触れないため、名前衝突や null 比較 warning が `0` 件のまま `dart analyze` と `WP-1` 単体テストが単独グリーンになる。
2. **共有作業ツリーで完全並列実行可能な 2 本のドメインコマンドストリーム（`WP-2` || `WP-3`）**:
   - `WP-2`（`cli_bot_persona_workspace_commands.dart`：`/use`, `/personas`, `/history`, `/workspace`）と `WP-3`（`cli_kanban_and_board_commands.dart`：`/kanban` 全 9 サブコマンド & `/board` 全 4 サブコマンド［D-2/D-3］）は、いずれも **`WP-1` の `cli_mode_and_session_state.dart` と `package:agent_wire`（`JsonRpcPeer` 等）のみを read-only import する独立モジュール** として実装する。
   - これにより、`WP-2` と `WP-3` は共有作業ツリー上で同時並列に編集しても **同一ファイル編集が厳密に `0` 件** であり、それぞれ完了時点で `dart analyze`（`0 issues`）と各 WP 専用テスト（実 `AcpServer` インメモリ JSON-RPC 接続＋異常系／遅延モック peer 検証）が単独で 100% グリーンになる。
3. **CLI コア 3 ファイルの一括配線統合・足回り改善・CLI E2E 検証（`WP-4`）**:
   - `WP-2` と `WP-3` が揃った時点で、密結合している既存 CLI コア 3 ファイル（`cli_session_renderer.dart`, `cli_slash_commands.dart`, `acp_cli_runner.dart`）を同一 `WP-4` 内で一括更新し、新 `CliSessionState` への切替、`WP-2`/`WP-3` ハンドラへの委譲、モード別バナー／プロンプト／`/help`／モード外拒否、グループチャット送信＆キャンセル＆アクター重複排除描画、全 9 種非同期通知描画、未知 `/` fail-closed、汎用 `/rpc`、既存不具合修正 4 点（`/diff`, `/reflect`, `--resume-session`, `/answer` mid-turn）、およびバッチ補助オプション（`--quiet`, `--fail-fast`, `--batch-file`, `--kanban-max-steps`）を統合する。
4. **確定実装との 100% 突合を伴う現行ドキュメント・チートシート整備（`WP-5`）**:
   - `docs/` 直下の現行文書には確認済みの確定実装のみを反映する規律に従い、`WP-4` 完了後に `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/shared_board_cli_ops.md`, `docs/cheatsheet/index.md` を整備し、実コードの `AcpCliRunner.buildArgParser()` および各コマンドハンドラとの完全一致突合と「未再現＝安全」過剰断定表現 `0` 件検査を行う。
5. **独立テスト専門役による全 7 パッケージ回帰・単体 AOT 3 `.exe` 再ビルド・形態 A/B 実機観測（`WP-6`）**:
   - `fm-dev-tester` が全 7 パッケージ `dart analyze`、`embed_web_assets.dart --check`、`mise run build`（3 AOT `.exe` 再生成）、全 7 パッケージ `dart test`（既存 119 件＋新規 6 件＝計 125 件、`E3-1`〜`E3-5` 純度検査含む）、および形態 A（`dart run`）／形態 B（クリーン `PATH` 単体 `build/acp_cli_client.exe`）の実機観測（`E2`）を実施する。

### 1.2 実行依存 DAG（Mermaid フローチャート）

```mermaid
flowchart LR
  BASE["基準版 Git HEAD<br/>aa53cbd0..."]

  WP1["WP-1 (fm-dev-develop)<br/>agent_wire モード解決・KanbanCliRunner 委譲<br/>AcpServer resume 補強 & CliSessionState 基盤<br/>[D-1601..1603, D-1613§2.3]"]

  subgraph PARALLEL["共有作業ツリー完全並列可 (ファイル重複 0 件)"]
    WP2["WP-2 (fm-dev-develop)<br/>/use・/personas・/history・/workspace<br/>コマンドモジュール & RPC 統合テスト<br/>[D-1604, D-1609, D-1610]"]
    WP3["WP-3 (fm-dev-develop)<br/>/kanban (9種) & /board (4種・D-2/D-3)<br/>コマンドモジュール & RPC/timeout テスト<br/>[D-1607, D-1608]"]
  end

  WP4["WP-4 (fm-dev-develop)<br/>Runner・Renderer・SlashCommands 統合配線<br/>group対話・全9通知・/rpc・4修正・batch補助<br/>[D-1602..1606, D-1611..1614, D-1616]"]

  WP5["WP-5 (fm-dev-develop)<br/>README 日英・docs/ref_cli.md<br/>shared_board_cli_ops チートシート整備 & 実装突合<br/>[D-1615]"]

  WP6["WP-6 (fm-dev-tester)<br/>全7pkg analyze/web:check/test・AOT 3 .exe再ビルド<br/>形態A (dart run) & 形態B (clean PATH .exe) 実機観測<br/>[D-1601..1616 横断 / E1・E2・E3]"]

  ACC["独立受け入れ判定<br/>(fm-dev-acceptance)<br/>REQ-01..REQ-08 合否判定"]

  BASE --> WP1
  WP1 --> WP2
  WP1 --> WP3
  WP2 --> WP4
  WP3 --> WP4
  WP4 --> WP5
  WP5 --> WP6
  WP6 --> ACC
```

> [!NOTE]
> - 単一 worker で直列実行する場合は `WP-1 -> WP-2 -> WP-3 -> WP-4 -> WP-5 -> WP-6` の順でそのまま実行できる。
> - `WP-2` と `WP-3` を並列実行する場合、Lv.2 `implement` leader は共有作業ツリーか分離ワークスペースか、各 WP の排他編集範囲・基準版（`WP-1` 完了状態）・統合担当（`WP-4` 開始前に leader が差分照合）を `90_status.md` に記録してから起動すること。

### 1.3 排他ファイル所有権マトリクス（[40_specification.md](./40_specification.md) §3 完全網羅照合）

全変更対象ファイル（製品コード 12 件＋現行文書 5 件＋新規テスト 6 件＝計 23 ファイル）はいずれか単一の WP に 1 対 1 で排他割り当てされており、複数 WP 間の編集重複は **`0` 件** である。

| パッケージ / 領域 | 対象ファイルパス | 区分 | 所有 WP | 他 WP の編集 |
| :--- | :--- | :---: | :---: | :---: |
| `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime` | 全ファイル（`pubspec.yaml` 含む） | 変更なし | — | **全面禁止** |
| `agent_acp`（公開 API・固定 CLI 部品・既存テスト） | `packages/agent_acp/lib/agent_acp.dart`<br>`packages/agent_acp/lib/src/cli/cli_permission_and_stdin.dart`<br>`packages/agent_acp/lib/src/cli/context_inspect_formatter.dart`<br>全 7 パッケージの既存 `*_test.dart`（119 件）および全 `pubspec.yaml` | 変更なし | — | **全面禁止** |
| `agent_wire` | `packages/agent_wire/lib/src/workspace_mode_resolver.dart`<br>`packages/agent_wire/lib/src/shared_daemon_launcher.dart`<br>`packages/agent_wire/lib/agent_wire.dart`<br>`packages/agent_wire/test/workspace_mode_resolver_test.dart` | 新設<br>拡張<br>拡張<br>新規テスト | **WP-1** | 禁止 |
| `agent_workbench` | `packages/agent_workbench/lib/src/kanban_cli_runner.dart` | 整理（委譲） | **WP-1** | 禁止 |
| `agent_acp`（サーバー最小補強＆CLI 状態型基盤） | `packages/agent_acp/lib/src/acp_server.dart`<br>`packages/agent_acp/lib/src/server/session_rpc_handlers.dart`<br>`packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`<br>`packages/agent_acp/test/cli_state_and_server_resume_test.dart` | 最小補強<br>最小補強<br>新設<br>新規テスト | **WP-1** | 禁止 |
| `agent_acp`（Bot ペルソナ・履歴・WS コマンド） | `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`<br>`packages/agent_acp/test/cli_personas_history_workspace_test.dart` | 新設<br>新規テスト | **WP-2** | 禁止 |
| `agent_acp`（カンバン・共有ボードコマンド） | `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`<br>`packages/agent_acp/test/cli_kanban_and_shared_board_test.dart` | 新設<br>新規テスト | **WP-3** | 禁止 |
| `agent_acp`（CLI ランナー・レンダラ・スラッシュ統合） | `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`<br>`packages/agent_acp/lib/src/cli/cli_slash_commands.dart`<br>`packages/agent_acp/lib/src/cli/acp_cli_runner.dart`<br>`packages/agent_acp/test/cli_mode_and_routing_test.dart`<br>`packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart` | 拡張<br>拡張<br>拡張<br>新規テスト<br>新規テスト | **WP-4** | 禁止 |
| 現行ドキュメント＆チートシート | `README.md`<br>`README.en.md`<br>`docs/ref_cli.md`<br>`docs/cheatsheet/shared_board_cli_ops.md`<br>`docs/cheatsheet/index.md` | 更新<br>更新<br>更新<br>新設<br>更新 | **WP-5** | 禁止 |
| ビルド成果物＆一時検証領域 | `build/agent_os_daemon.exe`<br>`build/acp_cli_client.exe`<br>`build/acp_kanban_app.exe`<br>`.planworks/`（一時検証ファイルのみ・完了時清掃） | AOT 再生成<br>AOT 再生成<br>AOT 再生成<br>一時作業 | **WP-6** | `WP-1`〜`WP-5` 完了後 |

### 1.4 全実装 WP 共通アーキテクチャ・セキュリティガードレール（必守）

1. **`E3-1` / `E3-3` / `E3-4`（`agent_wire` および `agent_workbench` 純度）**:
   - `packages/agent_wire/lib/**` は Dart 標準ライブラリ（`dart:io` 等）と `package:path/path.dart` のみを使用し、エンジンパッケージ、`HttpClient` / `HttpServer`、および非コメント行での単語 `\bstdout\b`（`stage3_architecture_and_purity_test.dart` の `RegExp(r"(?<![.\w'])\bstdout\b(?![\w'])")` が文字列リテラル内にもマッチする点に注意）を一切含めないこと（`json_rpc_peer.dart` 以外での `stdout` 直接参照禁止）。
   - `packages/agent_workbench` は `agent_wire`, `args`, `path` のみに依存し、エンジン 5 パッケージ（`agent_acp` 含む）を一切 import しないこと。
2. **`E3-5`（CLI 分割必須 4 ファイル維持＆生テキスト全文バックドア語ゼロ）**:
   - `packages/agent_acp/lib/src/cli/` 配下の必須 4 ファイル（`acp_cli_runner.dart`, `cli_slash_commands.dart`, `cli_session_renderer.dart`, `cli_permission_and_stdin.dart`）を維持し、`packages/agent_acp/lib/agent_acp.dart` の公開 export を追加しないこと。
   - **重要**: `stage3_architecture_and_purity_test.dart` の `E3-5` はコメント除去を行わずファイル生テキスト全文を正規表現検査するため、`bin/*.dart`, `packages/agent_acp/lib/src/cli/*.dart`, `packages/agent_workbench/lib/src/*.dart` には **コメント内であっても** `allow[-_]?private[-_]?ip`, `disable[-_]?ssrf`, `no[-_]?ssrf`, `inject[-_]?crash`, `fault[-_]?inject`, `crash[-_]?inject` に一致する文字列を絶対に記述しないこと。
3. **D-3（共有ボード `contentMarkdown` 非露出）**:
   - `/board append`, `/board active`, `/board` エラー出力、および `_fm_agent_os/shared_board_event` 非同期通知描画では `contentMarkdown` を一切参照・出力しないこと（本文を出力するのは明示的な `/board read` のみ）。
4. **D-2（送信後 timeout 自動再試行禁止）**:
   - `/board append` および `/rpc` で `TimeoutException` が発生した際は `UNKNOWN_OUTCOME` エラー（`failed: true`）として返し、自動再試行を一切行わないこと（送信フレーム数は厳密に `1` 回）。

---

## 2. WP 一覧サマリ表

| WP | 目的・担当役・対応REQ・設計ID | 入力・排他編集対象 | 成果・単独完了条件 | 依存・統合・引き渡し |
| :---: | :--- | :--- | :--- | :--- |
| **WP-1** | **先行基盤：`agent_wire` Bot Home 自動検出＆ランチャ拡張、`KanbanCliRunner` 委譲、`AcpServer` resume 補強、`CliSessionState` 状態機械**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-01`, `REQ-02`, `REQ-06`, `REQ-08`<br>設計ID: `D-1601`, `D-1602`(§2.1), `D-1603`(§3.2), `D-1613`(§2.3), `D-1616` | [42_mode](./42_spec_mode_and_session_routing.md) §1, §2.1, §3.2、[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §2.3<br>`agent_wire` 3 件、`kanban_cli_runner.dart`、`acp_server.dart`、`session_rpc_handlers.dart`、`cli_mode_and_session_state.dart`＋新規テスト 2 件 | `WorkspaceModeResolver` 真理値表全分岐、`SharedDaemonLauncher` `kanbanMaxSteps`、`KanbanCliRunner` 委譲、コールド `requireOrReloadSession`＆`onStatus` `configOptions`、`CliSessionState` を実装し、`agent_wire` / `agent_workbench` / `agent_acp` の `dart analyze` `0 issues` かつ関連テスト全件 pass | **依存なし（即時開始可）**<br>完了後 `WP-2` および `WP-3`（並列可）へ引き渡し |
| **WP-2** | **Bot 対話ターゲット切替 `/use`・`/personas`・`/history`・`/workspace` コマンドモジュール実装**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-01`, `REQ-02`, `REQ-05`, `REQ-08`<br>設計ID: `D-1604`, `D-1609`, `D-1610`, `D-1616` | [42_mode](./42_spec_mode_and_session_routing.md) §4、[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §3, §4<br>`cli_bot_persona_workspace_commands.dart`＋`cli_personas_history_workspace_test.dart` | `/use`（遅延 `session/new`・キャッシュ往復・失敗時不変）、`/personas [list\|inspect]`（HTTP `0` 回）、`/history`（3 文脈・境界検証）、`/workspace [status\|browse\|switch]`（モード遷移・キャッシュ失効・失敗時副作用ゼロ）を実装し、`dart analyze` `0 issues` ＆ `cli_personas_history_workspace_test.dart` pass | **`WP-1` 完了後（`WP-3` と完全並列可）**<br>完了後 `WP-4` へ引き渡し |
| **WP-3** | **カンバン `/kanban`（9 種）＆共有ボード `/board`（4 種・D-2/D-3）コマンドモジュール実装**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-03`, `REQ-04`, `REQ-08`<br>設計ID: `D-1607`, `D-1608`, `D-1616` | [42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §1, §2<br>`cli_kanban_and_board_commands.dart`＋`cli_kanban_and_shared_board_test.dart` | Mode B/C 両対応 `/kanban` 9 サブコマンド（`discussionLog` 全文・職務分掌エラー連携）と `/board` 4 サブコマンド（厳格 UTF-8 `--file`・`mode=append`/`setActive=false`・`created`・D-3 本文非露出・D-2 timeout 再試行ゼロ）を実装し、`dart analyze` `0 issues` ＆ `cli_kanban_and_shared_board_test.dart` pass | **`WP-1` 完了後（`WP-2` と完全並列可）**<br>完了後 `WP-4` へ引き渡し |
| **WP-4** | **CLI ランナー・レンダラ・スラッシュコマンド統合、グループ対話＆全 9 種通知、`/rpc`・既存不具合修正 4 点・バッチ補助**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-01`〜`REQ-06`, `REQ-08`<br>設計ID: `D-1602`(§2.2), `D-1603`, `D-1605`, `D-1606`, `D-1611`, `D-1612`, `D-1613`, `D-1614`, `D-1616` | [42_mode](./42_spec_mode_and_session_routing.md) §2.2, §3, §5, §6、[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §5、[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §1〜§3<br>`cli_session_renderer.dart`, `cli_slash_commands.dart`, `acp_cli_runner.dart`＋新規テスト 2 件 | 2 モード起動＆`context inspect` 自動検出、基準 `default` セッション保持、`group` 対話＆`group_chat_cancel`＆アクター重複排除描画、バナー／プロンプト／`/help`／モード外拒否、全 9 種通知描画、未知 `/` fail-closed、`/rpc`、`/diff`・`/reflect`・`--resume-session`・`/answer` 修正、バッチ補助 4 オプションを統合し、`agent_acp` 全テスト（既存 CLI・`E3-1..5` 含む）pass | **`WP-2` かつ `WP-3` 完了後**<br>完了後 `WP-5` へ引き渡し |
| **WP-5** | **運用前提・監査／露出注意・CLI 正本リファレンス・共有ボード運用境界チートシート整備＆実装突合**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-07`<br>設計ID: `D-1615` | [30_requirement.md](./30_requirement.md) §2 `REQ-07`、[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §4、および `WP-4` 確定実装コード<br>`README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/{shared_board_cli_ops.md,index.md}` | `README.md`/`README.en.md` 運用前提 3 点＋CLI 2 モード同義記載、`docs/ref_cli.md` の確定実装との 100% 同期、`shared_board_cli_ops.md` 新設＋`index.md` 追記、および全対象文書での「未再現＝安全」断定表現 `0` 件を確認 | **`WP-4` 完了後**<br>完了後 `WP-6` 全体検証へ引き渡し |
| **WP-6** | **最終統合検証：全 7 パッケージ解析・テスト、単体 AOT 3 `.exe` 再ビルド、形態 A/B 実機観測（`E1`/`E2`/`E3`）**<br>担当役: `fm-dev-tester`<br>REQ: `REQ-01`〜`REQ-08` 全件<br>設計ID: `D-1601`〜`D-1616` 全件 | [30_requirement.md](./30_requirement.md) §2, §4、[40_specification.md](./40_specification.md) §2〜§4、各 `42_spec_*.md` 確認手順節<br>全 7 パッケージ、`build/*.exe`、`.planworks/` | `web:check` pass、全 7 pkg `dart analyze` `0 issues`、`mise run build` 3 `.exe` 最新生成、全 7 pkg `dart test`（全 125 ファイル）`0 fail / 0 skip`、形態 A（`dart run`）＆形態 B（クリーン `PATH` 単体 `acp_cli_client.exe`）での Single/Bot 両モード実機観測（`E2`）、`E3` 構造・文書照合、`.planworks/` 清掃完了 | **`WP-5` 完了後**<br>完了後、独立 `fm-dev-acceptance` へ証跡一式を引き渡し |

---

## 3. 各 WP の詳細実施手順

### WP-1: 先行基盤（`agent_wire` モード解決＆ランチャ拡張・`KanbanCliRunner` 委譲・`AcpServer` resume 補強・`CliSessionState` 状態機械）

```text
WP-ID / 目的 / 対応REQ:
  WP-1 / agent_wire での Bot Home 自動検出・--mode 解決共通化と SharedDaemonLauncher 拡張、KanbanCliRunner の委譲整理、コールド子デーモン --resume-session 復元のための AcpServer / SessionRpcHandlers 最小補強、および後続 CLI モジュールが共通参照する CliSessionState マルチセッション状態機械の確立 / REQ-01, REQ-02, REQ-06, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - 基準版: Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd
  - 仕様正本:
    - 40_specification.md §2（横断優先順位・副作用境界・キャッシュ失効規則）
    - 42_spec_mode_and_session_routing.md §1 [D-1601]（CliModeOption, ResolvedCliMode, ResolvedWorkspaceMode, WorkspaceModeResolver 全シグネチャ・§1.3 真理値表、SharedDaemonLauncher.resolve の kanbanMaxSteps 追加）
    - 42_spec_mode_and_session_routing.md §2.1 [D-1602]（KanbanCliRunner.isBotHomeDirectory / resolveWorkspacePaths / resolveDaemonLaunch の agent_wire への委譲）
    - 42_spec_mode_and_session_routing.md §3.2 [D-1603]、§4.1 [D-1604]、§6.2 [D-1606]、および 42_spec_bot_board_kanban_commands.md §4.1 [D-1610]・§5 [D-1611]（CliTargetKind, CliPersonaSessionEntry, CliSessionState, CliLineAction, cliAsStringMap）
    - 42_spec_cli_foundation_and_docs.md §2.3 [D-1613]（AcpServer.requireOrReloadSession の hintStateRootDir 解決＆モデルカタログ初期化、SessionRpcHandlers.onStatus の configOptions 追加）
変更する範囲と維持する振る舞い:
  - 排他編集ファイル:
    - packages/agent_wire/lib/src/workspace_mode_resolver.dart（新設）
    - packages/agent_wire/lib/src/shared_daemon_launcher.dart（拡張）
    - packages/agent_wire/lib/agent_wire.dart（export 追加）
    - packages/agent_workbench/lib/src/kanban_cli_runner.dart（整理）
    - packages/agent_acp/lib/src/acp_server.dart（最小補強）
    - packages/agent_acp/lib/src/server/session_rpc_handlers.dart（最小補強）
    - packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart（新設）
    - packages/agent_wire/test/workspace_mode_resolver_test.dart（新規テスト）
    - packages/agent_acp/test/cli_state_and_server_resume_test.dart（新規テスト）
  - 維持する振る舞い・ガードレール:
    - [E3-1 / E3-3 / E3-4] workspace_mode_resolver.dart は `dart:io` と `package:path/path.dart` のみを import し、エンジンパッケージ、`HttpClient` / `HttpServer`、および非コメント行での `\bstdout\b`（文字列リテラル内含む）を一切含めない。
    - [E3-5] cli_mode_and_session_state.dart を含む対象ファイルにはコメント内を含めバックドア禁止パターン語を 1 件も含めない。
    - KanbanCliRunner.isBotHomeDirectory / resolveWorkspacePaths / resolveDaemonLaunch の公開静的シグネチャを 100% 維持する。
    - SessionRpcHandlers.onStatus の既存返却キーをすべて維持したまま `'configOptions': session.buildConfigOptions()` を追加する（ACP 標準メソッドのルートキー集合は不変）。
    - 本 WP では既存の cli_session_renderer.dart / cli_slash_commands.dart / acp_cli_runner.dart を編集しない（WP-4 で一括切替）。
作る成果:
  1. [D-1601]: WorkspaceModeResolver（pathsEqual, isJjRepositoryDirectory, isBotHomeDirectory, normalizePersonaToken, resolveWorkspacePaths, resolve）および SharedDaemonLauncher.resolve(..., int? kanbanMaxSteps)。
  2. [D-1602] §2.1: KanbanCliRunner から WorkspaceModeResolver / SharedDaemonLauncher への 1 行委譲。
  3. [D-1613] §2.3（サーバー側）: AcpServer.requireOrReloadSession での `agentHomeDir` / `cwd` からの `hintStateRootDir` 解決＋リロード成功時のアクティブワークスペース記録＆`ensureAcpSession` 初期化、および SessionRpcHandlers.onStatus への `configOptions` 付与。
  4. [D-1603] §3.2: `cli_mode_and_session_state.dart` の実装（`CliTargetKind`, `CliPersonaSessionEntry`, `CliLineAction`, `cliAsStringMap`, および `CliSessionState`［`cliMode`, `cwd`, `agentHomeDir`, `quiet`, `targetKind`, `activeDirectPersonaId`, `explicitContextId`, `maxContextTokens`, `mcpServersWire`, `kernelModeWire`, `targetSummary`, `formatReplPrompt()`, `turnActive`, `groupTurnActive`, `suppressWorkspaceEventNotice`（`/workspace switch` 中の自己通知重複抑止用）, `baselineDefaultSession`, `directSessionsByLowerPersona`, 投影フィールドとキャッシュエントリの双方向同期メソッド, `activateGroupTarget()`, `activateDirectEntry()`, `evictDeletedPersona()`］）。
  5. 単体・統合テスト 2 ファイル（`workspace_mode_resolver_test.dart`, `cli_state_and_server_resume_test.dart`）。
開始条件・依存:
  - 依存 WP なし（基準版から即時開始可能）。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_wire packages/agent_workbench packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_wire/test` -> `workspace_mode_resolver_test.dart` を含め全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_workbench/test/kanban_workbench_server_test.dart` -> 全件 pass
     - `mise exec -- dart test packages/agent_acp/test/cli_state_and_server_resume_test.dart packages/agent_acp/test/acp_server_test.dart packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"` -> 全件 pass
  3. 検証必須ケース:
     - [D-1601] §1.3 真理値表の全 14 行（`SOUL.md` あり、`profile.yaml` あり、`AGENTS.md` 単独＝非 Bot、`--mode single` 自動検出抑止、`mode_b` vs `mode_c`、不正 `--mode`・矛盾指定・非 `.jj` パス・不正 `--persona` での `FormatException`）および `KanbanCliRunner.resolveWorkspacePaths` との完全一致。
     - `SharedDaemonLauncher.resolve` における `kanbanMaxSteps` 指定時の `'--kanban-max-steps', '<n>'` 付与と省略時の非付与。
     - 新規 `AcpServer` インスタンス（`session/new` 未実行のコールド状態）に対してディスク上の保存済みセッション ID と `cwd` / `agentHomeDir` を `_fm_agent_os/status` に渡した際、`SESSION_SNAPSHOT_NOT_FOUND` にならず 1 回でリロードされ、`configOptions`, `model`, `executionRoots`, `sessionKey` が返ること（不在 ID 時はエラー）。
     - `CliSessionState` の `group` ⇔ `direct:<id>` 切替時の投影同期と `evictDeletedPersona` によるキャッシュ削除・`group` フォールバック。
統合先・後続への引き渡し:
  - WP-2（CliBotPersonaWorkspaceCommands）および WP-3（CliKanbanAndBoardCommands）へ並列引き渡し、ならびに WP-4（CLI コア統合）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-2: Bot 対話ターゲット切替 `/use`・`/personas`・`/history`・`/workspace` コマンドモジュール実装（並列ストリーム A）

```text
WP-ID / 目的 / 対応REQ:
  WP-2 / Bot モードの動的対話ターゲット切替（/use）、ペルソナ一覧・詳細検査（/personas）、3 文脈対応チャット履歴（/history）、およびワークスペース確認・ディレクトリ参照・動的切替＆キャッシュ失効（/workspace）を担う独立 CLI コマンドモジュールの実装と検証 / REQ-01, REQ-02, REQ-05, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1 完了状態の作業ツリー
  - 仕様正本:
    - 40_specification.md §2.3（セッションキャッシュ失効規則：/use 失敗時不変、/workspace switch 成功時の非アクティブキャッシュ破棄・Bot Home 変更時の全破棄・失敗時副作用ゼロ）
    - 42_spec_mode_and_session_routing.md §4 [D-1604]（/use [group | <personaId> | @<personaId>] の構文、キャッシュヒット即時復元、キャッシュミス時の persona_inspect 事前確認＋chat:direct:<canonicalId> 遅延 session/new、失敗時のロールバック完全不変性）
    - 42_spec_bot_board_kanban_commands.md §3 [D-1609]（/personas [list | inspect <personaId>] HTTP 0 回、/history [group | single [<personaId>]] [--limit <n>] の Single / Bot 1:1 / Bot group 3 文脈解決と 1..1000 境界検査）
    - 42_spec_bot_board_kanban_commands.md §4 [D-1610]（/workspace [status | browse [path] | switch <cwd> [--bot-home <dir> | --detach-bot-home] [--init-jj]]、targetPersonaId:'default' 保護、成功時のモード遷移・キャッシュ破棄・_fm_agent_os/status 再同期、失敗時の状態完全不変）
変更する範囲と維持する振る舞い:
  - 排他編集ファイル:
    - packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart（新設）
    - packages/agent_acp/test/cli_personas_history_workspace_test.dart（新規テスト）
  - 維持する振る舞い・ガードレール:
    - import 先は Dart 標準ライブラリ、`package:path/path.dart`、`package:agent_kernel/agent_kernel.dart`、`package:agent_wire/agent_wire.dart`、および `cli_mode_and_session_state.dart` のみとし、WP-3 / WP-4 の編集対象ファイルには一切触れない。
    - [E3-5] コメント内を含めバックドア禁止パターン語を 1 件も含めない。
    - 引数不正・クォート未閉鎖・Single モードでの `/history group` 等は RPC 送信前に `CliLineAction(failed: true)` で fail-closed 拒否する。
    - `/workspace switch` 実行中は `state.suppressWorkspaceEventNotice = true` を `try / finally` で管理し、WP-4 の通知レンダラと連携して自己通知の二重表示を防止する。
作る成果:
  1. [D-1604], [D-1609], [D-1610]: `CliBotPersonaWorkspaceCommands` クラス（`handleUse`, `handlePersonas`, `handleHistory`, `handleWorkspace`）の完全実装。
  2. 実 `AcpServer`（インメモリ双方向 `JsonRpcPeer` 接続・HTTP 通信 `0` 回）および異常系モック `JsonRpcPeer` を用いた統合テスト `cli_personas_history_workspace_test.dart`。
開始条件・依存:
  - WP-1 が完了していること（WP-3 と共有作業ツリー上で完全並列実行可能）。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_acp/test/cli_personas_history_workspace_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "E3-5"` -> pass
  3. 検証必須ケース:
     - `/use`: 引数なし一覧表示、`/use @reviewer`（遅延 `session/new` で `chat:direct:reviewer` 作成）→ `/use default` → `/use group` → `/use reviewer` 往復時の同一 `sessionId`・選択モデル保持（キャッシュヒット時 RPC `0` 回）、不在ペルソナ `/use @unknown` での `PERSONA_NOT_FOUND`（`failed: true`）かつ直前ターゲット・`sessionId` 完全維持、`--persona reviewer` 初期起動からの初回 `/use group` における `baselineDefaultSession` 遅延確保。
     - `/personas` & `/personas inspect <id>`: HTTP リクエスト `0` 回で全ペルソナの実効モデル・解決層・スキル数・`[BOOTSTRAP_REQUIRED]`・選択マーカーおよび 4 定義ファイル詳細を表示し、不在 ID で `PERSONA_NOT_FOUND`（`failed: true`）になること。
     - `/history`: Single（`chat:direct:mode_a`）・Bot 1:1・Bot `group` の 3 文脈での履歴表示、`--limit 0` / `--limit 1001` / 非整数 / Single での `/history group`・`single <id>` の RPC 送信前エラー拒否。
     - `/workspace`: `status` 表示、`browse` の `[jj,bot]` タグ表示、`switch` による ① Single → Bot Home 自動アタッチ／`--bot-home` アタッチ（`mode_c`）、② 同一 Bot Home での対象 `cwd` 切替と非プライマリ 1:1 セッションキャッシュ破棄、③ `--detach-bot-home` による Single モード復帰、④ `--bot-home` と `--detach-bot-home` 同時指定エラー、⑤ 非 `.jj` パス（`NOT_A_JJ_REPO`）および稼働中ジョブ下のデタッチ拒否（`BOT_JOBS_ACTIVE`）時の `state` 完全不変。
統合先・後続への引き渡し:
  - WP-4（`CliSlashCommandHandler` からの `/use`, `/personas`, `/history`, `/workspace` 呼び出し配線）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-3: カンバン `/kanban`（9 種）＆共有ボード `/board`（4 種・D-2/D-3）コマンドモジュール実装（並列ストリーム B）

```text
WP-ID / 目的 / 対応REQ:
  WP-3 / Mode B / Mode C 両対応のカンバンタスク CLI 操作（/kanban 全 9 サブコマンド）と、安全既定値・本文完全非露出（D-3）・timeout 自動再試行ゼロ（D-2）を強制した共有テキストボード CLI 操作（/board 全 4 サブコマンド）を担う独立 CLI コマンドモジュールの実装と検証 / REQ-03, REQ-04, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1 完了状態の作業ツリー
  - 仕様正本:
    - 40_specification.md §1 #3, §2.2（D-3 本文非露出・D-2 timeout 非再試行・RPC 送信前 fail-closed）
    - 42_spec_bot_board_kanban_commands.md §1 [D-1607]（/kanban list, show, create, update, transition, next, answer, continue, review の全引数解析・BoardRpcHandlers JSON マッピング・discussionLog 全文表示・構造化エラー `[Kanban Error]` 整形）
    - 42_spec_bot_board_kanban_commands.md §2 [D-1608]（/board list, read [--raw], append --file, active の全仕様、Utf8Decoder(allowMalformed: false) 厳格読込、mode:'append' / setActive:false 強制、created 明示、append/active/エラーでの contentMarkdown 完全非露出、TimeoutException 時の UNKNOWN_OUTCOME と自動再試行禁止）
変更する範囲と維持する振る舞い:
  - 排他編集ファイル:
    - packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart（新設）
    - packages/agent_acp/test/cli_kanban_and_shared_board_test.dart（新規テスト）
  - 維持する振る舞い・ガードレール:
    - import 先は Dart 標準ライブラリ（`dart:async`, `dart:convert`, `dart:io`）、`package:path/path.dart`、`package:agent_wire/agent_wire.dart`、および `cli_mode_and_session_state.dart` のみとし、WP-2 / WP-4 の編集対象ファイルには一切触れない。
    - [E3-5] コメント内を含めバックドア禁止パターン語を 1 件も含めない。
    - [D-3 厳守] `/board append` 応答（`board['contentMarkdown']` を含む）、`/board active <id>` 応答（`board['contentMarkdown']` を含む）、および不正 UTF-8 を含むあらゆるエラー出力において、ボード本文・入力ファイル断片を 1 文字も出力しない（文字数は `board['charCount']` のみ使用）。また追記テキストに対して CLI 側で勝手な `trim()` 加工を行わない。
    - [D-2 厳守] `_fm_agent_os/shared_board_save` 呼び出しで `TimeoutException` が発生した際は一切リトライせず、送信 1 回のみで `TIMEOUT: UNKNOWN_OUTCOME`（`failed: true`）を返す。
作る成果:
  1. [D-1607], [D-1608]: `CliKanbanAndBoardCommands` クラス（`handleKanban`, `handleBoard`）の完全実装。
  2. 実 `AcpServer`（Mode B / Mode C 両構成＋決定論的フェイク LLM ドライバ）および遅延注入モック `JsonRpcPeer` を用いた統合テスト `cli_kanban_and_shared_board_test.dart`。
開始条件・依存:
  - WP-1 が完了していること（WP-2 と共有作業ツリー上で完全並列実行可能）。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_acp/test/cli_kanban_and_shared_board_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "E3-5"` -> pass
  3. 検証必須ケース:
     - `/kanban`（Mode B［`botHome == cwd`、`default` 代表 Bot］および Mode C［`botHome != cwd`、`implementer` / `reviewer` サブプロファイル］の双方）:
       `create` → `list`（`--state` フィルタ＆不正状態名 `INVALID_CARD_STATE` 事前拒否）→ `update`（モデル／担当者設定と `none`/`default` クリア）→ `transition <id> ready` / `next`（自律実行、`needs_input` への `answer --wait`、`STEP_LIMIT_REACHED` への `continue --wait`）→ `review <id> --wait` → `show <id>`（`discussionLog` 時系列コメント全文出力）。
     - `/kanban` 異常系: 不在 `cardId`（`ENOENT: CARD_NOT_FOUND`）、不在担当者（`PERSONA_NOT_FOUND`）、実装者自身による `review -> done` 自己承認（`EPERM: SEGREGATION_OF_DUTIES_VIOLATION`）、稼働中カードの重複 `continue`（`ECONFLICT`）がいずれも明示エラー出力＋`failed: true` になること。
     - `/board` ラウンドトリップ＆直列化: `list` → 不在 ID への `append memo_01 --file p1.md --title "議事メモ"`（`created=true`, アクティブ不変 `setActive=false`）→ `read memo_01 --raw` → `append memo_01 --file p2.md`（`created=false`, 自動改行規則一致）→ 空ファイル `append`（本文不変）→ 同一 daemon に対する複数連続 `append`（欠落ゼロ、日本語・複数行・前後空白完全一致）→ `active memo_01` → `read`（ID 省略アクティブ読取）。
     - `/board` D-3 本文非露出: ユニーク秘密マーカー `SECRET_BOARD_BODY_MARKER_9941` を含むファイルの `append` および `active` 実行時、出力文字列に当該マーカーが **`0` 回** しか現れず、`read` 実行時のみ現れること。
     - `/board` 異常系＆D-2 timeout: 非存在 ID の `read` / `active`（`ENOENT`）、不正 ID `../bad`（`EINVAL`）、`--file` 欠落、不在ファイル、不正 UTF-8 バイト列（`[0xFF, 0xFE, 0xC3, 0x28]`、断片非露出）がすべて `failed: true` となり、応答遅延モック peer に対する `/board append ... --timeout-ms 80` で `TIMEOUT: UNKNOWN_OUTCOME`（`failed: true`）かつ peer が送信した `shared_board_save` リクエスト数が **厳密に `1` 回** であること。
統合先・後続への引き渡し:
  - WP-4（`CliSlashCommandHandler` からの `/kanban`, `/board` 呼び出し配線および CLI バッチ `--fail-on-error` / 非同期通知描画結合）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-4: CLI ランナー・レンダラ・スラッシュコマンド統合、グループ対話＆全 9 種通知、`/rpc`・既存不具合修正 4 点・バッチ補助

```text
WP-ID / 目的 / 対応REQ:
  WP-4 / AcpCliRunner・CliSessionRenderer・CliSlashCommandHandler の 3 コアモジュールを一括更新し、WP-1〜WP-3 の全基盤・コマンドを統合するとともに、グループチャット送信＆協調キャンセル＆アクター重複排除描画、モード別バナー／プロンプト／/help／モード外拒否、全 9 種非同期通知描画（shared_board_event 本文非露出・persona_deleted 失効・--quiet 連動）、未知 / fail-closed、汎用 /rpc、既存不具合修正 4 点（/diff, /reflect, --resume-session, /answer）、バッチ補助 4 オプションを完成させる / REQ-01, REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1, WP-2, WP-3 すべてが完了した作業ツリー
  - 仕様正本:
    - 40_specification.md §2（優先順位・Fail-Closed 境界・キャッシュ失効規則）
    - 42_spec_mode_and_session_routing.md §2.2 [D-1602]（AcpCliRunner 通常起動＆context inspect の WorkspaceModeResolver 統合、exit 64、Bot モード起動時の自動 set_config_option 抑止）
    - 42_spec_mode_and_session_routing.md §3 [D-1603]（cli_session_renderer.dart からの cli_mode_and_session_state.dart export、Bot モード --persona 未指定起動時の基準 'default' セッション保持）
    - 42_spec_mode_and_session_routing.md §5 [D-1605]（group_chat_send ルーティング・最小モックフォールバック・収束サマリ、mid-turn / Ctrl+C / /cancel での group_chat_cancel、session/update アクタープレフィックスと chat_event の二重出力防止）
    - 42_spec_mode_and_session_routing.md §6 [D-1606]（モード別バナー、動的 REPL プロンプト、モード別 /help［'/effort [<level|default>]' 維持］、Single モードでの /use・/personas・/kanban・/board 即時拒否）
    - 42_spec_bot_board_kanban_commands.md §5 [D-1611]（全 9 種 Notification 配線、--quiet 抑止、shared_board_event の D-3 contentMarkdown 完全非露出、persona_deleted のキャッシュ失効）
    - 42_spec_cli_foundation_and_docs.md §1 [D-1612]（未知 / コマンド fail-closed LLM 送信 0 回、汎用 /rpc のメソッド補完・生 JSON 括弧バランス切り出し／--file・非オブジェクト拒否・timeout 非再試行）
    - 42_spec_cli_foundation_and_docs.md §2 [D-1613]（/diff ハイブリッド解決、/reflect 引数検証と --persona 時の sessionId 非送信、--resume-session のバナー前 _fm_agent_os/status 同期＆不在 ID exit 1、/answer 再開ターン中の mid-turn 制御共通化）
    - 42_spec_cli_foundation_and_docs.md §3 [D-1614]（--mode, --quiet/-q, --fail-fast, --batch-file, --kanban-max-steps と終了コード契約）
    - 42_spec_cli_foundation_and_docs.md §5 [D-1616]（既存 CLI テスト群との 100% 後方互換・秘密マスク維持）
変更する範囲と維持する振る舞い:
  - 排他編集ファイル:
    - packages/agent_acp/lib/src/cli/cli_session_renderer.dart（拡張）
    - packages/agent_acp/lib/src/cli/cli_slash_commands.dart（拡張）
    - packages/agent_acp/lib/src/cli/acp_cli_runner.dart（拡張）
    - packages/agent_acp/test/cli_mode_and_routing_test.dart（新規テスト）
    - packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart（新規テスト）
  - 維持する振る舞い・ガードレール:
    - [E3-5] 必須 4 ファイル構成を維持し、`packages/agent_acp/lib/agent_acp.dart` の export は変更しない。コメント内を含めバックドア禁止パターン語を 1 件も含めない。
    - [D-3] `CliSessionRenderer.handleSharedBoardEvent` で `board['contentMarkdown']` を絶対に参照・出力しない。
    - [D-2] `/rpc` の `TimeoutException` 発生時に自動再試行を一切行わない。
    - [既存テスト完全互換（D-1616 §5.2）] バナー先頭行 `'=== FM Agent OS — ACP CLI Client ==='`、両モード `/help` 内の `'/effort [<level|default>]'`、Single モードおよび Bot 1:1 直接ストリームでの既存 `[Thought] ` / `[Tool ->]` / `[WARN:CacheMiss]` 出力、`AcpCliRunner.resolveDaemonLaunch` / `writeProcessesSnapshot` / `writeTurnEndedSummary` シグネチャ、および `--bot-home` 単体での既存バッチ（`/context`, `/reload`, `/skills`, `/growth`）動作を 100% 維持する。
作る成果:
  1. `CliSessionRenderer` のモード別バナー、アクター付き `session/update` ＆ `chat_event` 重複排除、全 9 種通知ハンドラ。
  2. `CliSlashCommandHandler` のモード別 `/help`、モード外拒否、`CliBotPersonaWorkspaceCommands` / `CliKanbanAndBoardCommands` 委譲、`/rpc`、修正版 `/diff`・`/reflect`・`/answer` mid-turn 制御、未知 `/` fail-closed。
  3. `AcpCliRunner` の新 CLI フラグ 5 種、`WorkspaceModeResolver` 統合（通常起動＆`context inspect`）、基準 `default` セッション初期化、`--resume-session` 同期、動的プロンプト、`group_chat_send` / `group_chat_cancel` ルーティング。
  4. `AcpCliRunner` フルパスでの CLI 統合テスト 2 ファイル（`cli_mode_and_routing_test.dart`, `cli_foundation_fixes_and_rpc_test.dart`）。
開始条件・依存:
  - WP-1, WP-2, WP-3 すべてが完了していること。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1 — 新規全 CLI テスト＋既存全 CLI・純度テスト非回帰）:
     - `mise exec -- dart test packages/agent_acp/test/cli_mode_and_routing_test.dart packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart packages/agent_acp/test/cli_personas_history_workspace_test.dart packages/agent_acp/test/cli_kanban_and_shared_board_test.dart packages/agent_acp/test/cli_state_and_server_resume_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test/acp_cli_and_purity_test.dart packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart packages/agent_acp/test/acp_stage3_team_and_cli_test.dart packages/agent_acp/test/acp_subprocess_permission_unit_test.dart packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart` -> 既存 CLI 5 スイート無修正で全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"` -> `E3-1`〜`E3-5` 全件 pass
  3. 検証必須ケース:
     - [42_spec_mode_and_session_routing.md §7]: Bot Home 自動検出起動（通常起動＆`context inspect` HTTP `0` 回）、`--mode single` 自動検出抑止、全不正・矛盾起動オプションでのデーモン起動前 exit `64`、モード別バナー／REPL プロンプト／`/help`、Single モードでの `/use`・`/personas`・`/kanban`・`/board` 拒否（LLM `0` 回、`--fail-on-error` 時 exit `1`）、既定 `group` 対話のアクター描画＆二重出力ゼロ＆mid-turn `/cancel` `group_chat_cancel`、`/use` 往復 E2E。
     - [42_spec_bot_board_kanban_commands.md §6]: `AcpCliRunner` バッチ経由での `/kanban`・`/board` 実行と `--fail-on-error` 非ゼロ終了連携、`board_event` / `shared_board_event`（秘密マーカー `0` 回出現）/ `chat_event` / `persona_event`（`persona_deleted` 失効）/ `workspace_event` / `team_event` 描画および `--quiet` 時の抑止。
     - [42_spec_cli_foundation_and_docs.md §6]: 未知 `/` コマンド（`/borad` 等）での LLM リクエスト `0` 回＋exit `1`、`/rpc`（短縮名補完・クォートなし生 JSON・`--file`・非オブジェクトエラー・`-32601`・timeout 送信 1 回）、`/diff @-` ＆ `/diff <taskId>`、`/reflect`（既定・`wait`・`--no-wait`・`--persona`・未知引数エラー）、新規子デーモンに対する `--resume-session <id>` 状態・バナー復元と不在 ID exit `1`、`/answer` 再開ターン中の mid-turn `/pause`→`/resume` ＆ `/cancel`、`--quiet` / `--fail-fast`（失敗行の次行が実行されないこと） / `--batch-file`（`#` コメントスキップ・不在ファイル exit `64`） / `--kanban-max-steps`（`0`/`1001` で exit `64`、有効値のデーモン転送）。
統合先・後続への引き渡し:
  - WP-5（確定した CLI オプション・コマンド実装に基づく現行ドキュメント＆チートシート整備）および WP-6（AOT ビルド・全パッケージ回帰・実機観測）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-5: 運用前提・監査／露出注意・CLI 正本リファレンス・共有ボード運用境界チートシート整備＆実装突合

```text
WP-ID / 目的 / 対応REQ:
  WP-5 / WP-4 で確定した CLI 実装に基づき、README.md・README.en.md（運用上の注意 3 点日英同義＋CLI 2 モード反映）、docs/ref_cli.md（全オプション・全スラッシュコマンド・安全既定値・終了コードの 100% 同期）、および docs/cheatsheet/shared_board_cli_ops.md＋docs/cheatsheet/index.md を整備する / REQ-07（担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-4 完了状態の作業ツリー（実装確定済みの `AcpCliRunner.buildArgParser()`, `CliSlashCommandHandler`, `CliBotPersonaWorkspaceCommands`, `CliKanbanAndBoardCommands`, `SharedBoardCoordinator`, `SharedBoardStore` 実コードを参照）
  - 仕様正本:
    - 30_requirement.md §2 REQ-07 (1)〜(4)
    - 42_spec_cli_foundation_and_docs.md §4 [D-1615]（§4.1 各文書の必須記載項目 1〜4）
変更する範囲と維持する振る舞い:
  - 排他編集ファイル（すべて Markdown 文書、製品 .dart コード編集禁止）:
    - README.md（更新）
    - README.en.md（更新）
    - docs/ref_cli.md（全面同期更新）
    - docs/cheatsheet/shared_board_cli_ops.md（新設）
    - docs/cheatsheet/index.md（索引行追記）
  - 維持する振る舞い・ガードレール:
    - `README.md` / `README.en.md` の既存構成（3 `.exe` の役割・ビルド手順・ワークベンチ使い方等）を維持しつつ、`acp_cli_client` の 2 モード説明と運用上の注意 3 点を日英同義で組み込む。
    - `docs/plan_index.md` や本プラン内の `10〜42` / `90_status.md` には触れない。
    - **過剰断定表現の厳禁**: 全対象文書において、未実施の複数 daemon 同時書き込みに関して「未再現なので安全」「実害はない」「問題ない」等と読める断定表現を **`0` 件** とする。
作る成果:
  1. `README.md` & `README.en.md`: Single / Multi-Persona Bot 2 モード起動説明、および運用前提 3 点（① 同一 Bot ホームに対する複数 `agent_os_daemon` 同時起動禁止・サポート対象外、② `/board read` の本文標準出力と CI ログ等への露出注意、③ `actorType`/`actorId` が `human`/`human` 固定であり監査証明用途には使用不可）の日英同義記載。
  2. `docs/ref_cli.md`: 起動モード判定・`--mode auto|single|bot`、`buildArgParser()` の全 CLI オプション（`--quiet`/`-q`, `--fail-fast`, `--batch-file`, `--kanban-max-steps` 含む）と終了コード（`0` / `1` / `64`）、モード別スラッシュコマンド全体系（`/use`, `/personas`, `/history`, `/kanban` 9 種, `/board` 4 種［`mode=append`, `setActive=false` 既定、`created` 明示、`append`/エラー/通知での本文非露出、`read` 露出注意、timeout 非再試行］, `/workspace` 3 種, `/rpc`, 修正版 `/diff`・`/reflect`・`/answer`, 未知 `/` fail-closed）の実装 100% 同期リファレンス。
  3. `docs/cheatsheet/shared_board_cli_ops.md` & `docs/cheatsheet/index.md`: 確認日・対象版・実コード根拠・単一 daemon 内 `_boardMutex` 直列化と自動改行／LF 正規化仕様・別 daemon 間 last-write-wins 構造リスク（再現試験未実施・非サポート運用前提）・D-2/D-3 責務分離と `human/human` 監査限界・ローカル検証記録、および `index.md` へのリンク切れのない索引行追加。
開始条件・依存:
  - WP-4 が完了し、CLI オプションおよびスラッシュコマンドの実装が確定していること。
完了条件・確認方法:
  1. 実装との突合確認（E3）:
     - `AcpCliRunner.buildArgParser()` に定義された全オプション名・短縮名・既定値と `docs/ref_cli.md` §2 の記載を 1 項目ずつ突合し、過不足・不一致が `0` 件であること。
     - `CliSlashCommandHandler` / `CliBotPersonaWorkspaceCommands` / `CliKanbanAndBoardCommands` の全コマンド・サブコマンド・主要フラグ・モード可否と `docs/ref_cli.md` §3 の記載が 100% 一致していること。
  2. 日英同義・リンク・断定ゼロ照合（E3）:
     - `README.md` と `README.en.md` の双方に運用前提 3 点すべてと CLI 2 モード説明が同義で含まれること。
     - `docs/cheatsheet/index.md` から `shared_board_cli_ops.md` への相対リンクが実在ファイルを指していること。
     - 更新した 5 文書に対して過剰断定語（「未再現なので安全」「実害はない」等）を検索し、該当が `0` 件であること。
統合先・後続への引き渡し:
  - WP-6（`fm-dev-tester` による全体最終検証・AOT ビルド・実機観測・E3 独立照合）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-6: 最終統合検証（全 7 パッケージ解析・テスト、単体 AOT 3 `.exe` 再ビルド、形態 A/B 実機観測、`.planworks/` 清掃）

```text
WP-ID / 目的 / 対応REQ:
  WP-6 / WP-1〜WP-5 の全成果が統合された作業ツリーに対して、Web アセット同期チェック、全 7 パッケージ静的解析、単体 AOT 3 .exe 最新再ビルド、全 7 パッケージ自動テスト一括実行（E3-1〜E3-5 純度＆クリーン PATH AOT 純度含む）、形態 A（dart run）および形態 B（クリーン PATH 単体 build/acp_cli_client.exe）の双方での実機プロセス実行観測（E2）、ならびに E3 構造・文書最終照合を実施し、独立受け入れ判定に必要な全証跡を揃える / REQ-01, REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-07, REQ-08 全件（担当役: fm-dev-tester ※万一不具合が検出された場合は leader 判断で fm-dev-develop へ修正を差し戻し、修正後に fm-dev-tester が再検証する）
必要な入力・参照版:
  - WP-1, WP-2, WP-3, WP-4, WP-5 すべてが完了した作業ツリー
  - 仕様・検証範囲正本:
    - 30_requirement.md §2（REQ-01〜REQ-08 受入条件・確認方法 / 証跡区分）、§4（必須確認範囲 E1 / E2 / E3 と対象外 §4.2）
    - 40_specification.md §2〜§4
    - 42_spec_mode_and_session_routing.md §7、42_spec_bot_board_kanban_commands.md §6、42_spec_cli_foundation_and_docs.md §5〜§6
変更する範囲と維持する振る舞い:
  - 生成・作業対象（製品ソース・既存文書の書き換え禁止）:
    - build/agent_os_daemon.exe, build/acp_cli_client.exe, build/acp_kanban_app.exe（`mise run build` による最新 AOT 再生成）
    - 実機観測（E2）用の一時 `.jj` リポジトリ・Bot Home・バッチファイル・ローカルモック HTTP スクリプトを作成する場合は `.planworks/` 配下（または OS 一時ディレクトリ）のみを使用し、`docs/` 配下には一時ファイルを一切作成せず、観測完了後に `.planworks/` 内の不要な一時ファイルを清掃すること。
  - 維持する振る舞い:
    - 外部有償クラウド LLM API への実課金通信は行わず、実機観測（E2）の LLM 応答はローカル決定論的 HTTP モックエンドポイント（`--ollama-url http://127.0.0.1:<port>/v1`）を用いて観測する（30_requirement.md §4.2）。
    - 既存テストの skip・緩和・削除を一切行わない。
作る成果:
  1. 最新ソースから再ビルドされた単体 AOT 3 実行ファイル（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）。
  2. 全 7 パッケージの `E1`（`web:check`, `analyze`, `build`, 全 125 テストファイル `0 fail / 0 skip`）、`E2`（形態 A `dart run` ＆形態 B クリーン `PATH` `build/acp_cli_client.exe` での Single / Bot 両モード実機観測結果）、`E3`（7 パッケージ `pubspec.yaml` 新規外部依存ゼロ・`agent_acp.dart` export 不変・`REQ-07` 5 文書整合＆過剰断定 `0` 件照合）の検証報告と `90_status.md` 転記用 Evidence 参照。
開始条件・依存:
  - WP-1〜WP-5 がすべて完了していること。
完了条件・確認方法（以下の ①〜⑥ をこの順序ですべて成功させること）:
  1. ① Web 埋め込みアセット一致確認（E1）:
     `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check` -> `exitCode == 0`
  2. ② 全 7 パッケージ静的解析（E1）:
     `mise exec -- dart analyze` -> 全 7 パッケージで `No issues found!`（`0 issues`）
  3. ③ 単体 AOT 3 `.exe` の最新ソースからの再ビルド（E1 / D-1616）:
     `mise run build` -> `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の全 3 バイナリがエラーなく再生成されること
  4. ④ 全 7 パッケージ自動テスト一括実行（E1 / E3-1〜E3-5）:
     `mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
     -> 既存 119 ファイル＋新規 6 ファイル（計 125 ファイル、`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` およびクリーン `PATH` AOT 3 バイナリ単体起動・NDJSON `stdout` 純度テストを含む）が **`0 fail / 0 skip`** で 100% pass すること
  5. ⑤ 形態 A（`dart run` JIT）および形態 B（`dart` / `mise` 除外クリーン `PATH` 下の単体 `build/acp_cli_client.exe` AOT）での実機観測（E2）:
     - **形態 A**: `mise exec -- dart run packages/agent_acp/bin/acp_cli_client.dart ...`
     - **形態 B**: `PATH` から Dart SDK と `mise` を除外したクリーン環境（`where.exe dart != 0` かつ `where.exe mise != 0` を実行確認し、Windows `System32` と `jj` のみ保持）で `build\acp_cli_client.exe ...`（隣接 `build\agent_os_daemon.exe` 自動解決）を直接起動
     - 両形態で以下を実観測し、コマンド・終了コード・観測出力を記録する:
       (a) `REQ-01` & `REQ-06`: 通常 `.jj` リポジトリでの Single モード起動（バナー `Mode : single (mode_a)`、`/help` 分離、`/diff @-`、`/rpc runtime_settings_get`）、Bot Home 内での `--mode single` 強制起動、Single モードでの `/board` 拒否＋未知コマンド `/borad` 拒否（`--fail-on-error` で `exitCode == 1`）、および不正 `--mode` / 不在 `--batch-file` での `exitCode == 64`。
       (b) `REQ-01` & `REQ-02` & `REQ-05`: Bot Home ディレクトリでの `--bot-home` 省略自動検出起動（`mode_b`）および外部 `--cwd` 指定起動（`mode_c`）、`/personas` & `/personas inspect`、ローカル決定論的モック LLM 接続下での `group` 対話（`[@<personaId>]` 表示・収束サマリ）⇔ `/use @<personaId>` 1:1 往復セッション維持、`/history`、`/workspace [status | browse | switch]`。
       (c) `REQ-03`: 実デーモン接続下の Bot モードで `/kanban create` → `/kanban list` → `/kanban transition` → `/kanban show` を実行し、`[Kanban Event]` 出力と詳細・`discussionLog` を観測。
       (d) `REQ-04` & `REQ-06`: `--batch-file`（`#` コメント行含む）で `/board list` → `/board append --file`（`created=true`、秘密マーカー本文が `append` 応答・イベント通知に一切露出しないこと）→ `/board read`（本文一致）→ `/board active` を実行し `exitCode == 0` でクリーン終了すること、および `--quiet` + `--fail-fast` で非存在ボード `read` 時に後続行を実行せず `exitCode == 1` で即停止すること。
  6. ⑥ `E3` 最終構造・文書照合と一時領域清掃:
     - `git status` / `git diff` により、7 パッケージ `pubspec.yaml` への新規外部依存追加が `0` 件、`packages/agent_acp/lib/agent_acp.dart` が無変更、`REQ-07` 対象 5 文書が実装と一致し過剰断定表現が `0` 件であること、および `.planworks/` に不要な一時ファイルが残っていないことを確認する。
統合先・後続への引き渡し:
  - WP-6 完了報告と採取した `E1` / `E2` / `E3` 証跡一式を Lv.2 `implement` leader へ返却する。
  - **注意**: WP-6 完了時点では `90_status.md` の `Implementer state` が `implemented` となる段階であり、続いて leader が独立した `fm-dev-acceptance` を起動して `REQ-01`〜`REQ-08` の受け入れ判定を行う。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

## 4. 検証・トレーサビリティマトリクス（`REQ-01`〜`REQ-08` × `D-1601`〜`D-1616` × `WP` × テストファイル）

### 4.1 設計 ID（`D-1601` 〜 `D-1616`：全 16 件一意）× 担当 WP × 検証テスト対応表

| 設計 ID | 設計項目要約（定義正本） | 対応 REQ | 実装・文書 WP | 全体検証 WP | 主検証テストファイル / 確認手段 |
| :---: | :--- | :---: | :---: | :---: | :--- |
| **`D-1601`** | `agent_wire` `WorkspaceModeResolver`（Bot Home 自動検出・`--mode` 真理値表）＆ `SharedDaemonLauncher` 拡張（[42_mode](./42_spec_mode_and_session_routing.md) §1） | `REQ-01`, `REQ-06`, `REQ-08` | `WP-1` | `WP-6` | 新規: `packages/agent_wire/test/workspace_mode_resolver_test.dart`<br>既存: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` (`E3-1`,`E3-3`,`E3-4`) |
| **`D-1602`** | `AcpCliRunner`（通常起動・`context inspect`）＆ `KanbanCliRunner` 共通モード解決・exit `64` Fail-Closed（[42_mode](./42_spec_mode_and_session_routing.md) §2） | `REQ-01`, `REQ-08` | `WP-1`(§2.1), `WP-4`(§2.2) | `WP-6` | 新規: `packages/agent_acp/test/cli_mode_and_routing_test.dart`<br>既存: `packages/agent_workbench/test/kanban_workbench_server_test.dart`, `packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart` |
| **`D-1603`** | CLI モジュール分割（`E3-5` 準拠）と `CliSessionState` マルチセッション・基準 `default` 保持状態機械（[42_mode](./42_spec_mode_and_session_routing.md) §3） | `REQ-01`, `REQ-02`, `REQ-08` | `WP-1`(§3.2), `WP-4`(§3.1, 起動配線) | `WP-6` | 新規: `packages/agent_acp/test/cli_state_and_server_resume_test.dart`, `cli_mode_and_routing_test.dart`<br>既存: `cli_context_inspect_and_bot_commands_test.dart`, `stage3_architecture_and_purity_test.dart` (`E3-5`) |
| **`D-1604`** | `/use` 動的ターゲット切替・遅延 `session/new`（`chat:direct:<id>`）・失敗時ロールバック不変性（[42_mode](./42_spec_mode_and_session_routing.md) §4） | `REQ-02` | `WP-2`(本体), `WP-4`(配線) | `WP-6` | 新規: `packages/agent_acp/test/cli_personas_history_workspace_test.dart`, `cli_mode_and_routing_test.dart` |
| **`D-1605`** | グループチャット実行（`group_chat_send`）・協調停止（`group_chat_cancel`）・アクター識別＆重複排除描画（[42_mode](./42_spec_mode_and_session_routing.md) §5） | `REQ-02`, `REQ-05` | `WP-4` | `WP-6` | 新規: `packages/agent_acp/test/cli_mode_and_routing_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1606`** | モード別起動バナー・REPL プロンプト・`/help` 分離・Single モードでの Bot 専用コマンド拒否（[42_mode](./42_spec_mode_and_session_routing.md) §6） | `REQ-01`, `REQ-08` | `WP-4` | `WP-6` | 新規: `packages/agent_acp/test/cli_mode_and_routing_test.dart`<br>既存: `acp_reasoning_effort_and_cli_test.dart`, `acp_subprocess_permission_unit_test.dart` |
| **`D-1607`** | `/kanban` 全 9 サブコマンド仕様（Mode B/C 両対応・`discussionLog` 全文表示・職務分掌エラー連携）（[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §1） | `REQ-03` | `WP-3`(本体), `WP-4`(配線) | `WP-6` | 新規: `packages/agent_acp/test/cli_kanban_and_shared_board_test.dart`, `cli_mode_and_routing_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1608`** | `/board` 全 4 サブコマンド仕様（UTF-8 厳格 `--file`・`mode=append`/`setActive=false`・`created`・D-3 本文非露出・D-2 timeout 非再試行）（[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §2） | `REQ-04` | `WP-3`(本体), `WP-4`(配線) | `WP-6` | 新規: `packages/agent_acp/test/cli_kanban_and_shared_board_test.dart`, `cli_mode_and_routing_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1609`** | `/personas [list \| inspect]`（HTTP `0` 回）および `/history`（3 文脈対応・境界検証）仕様（[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §3） | `REQ-05` | `WP-2`(本体), `WP-4`(配線) | `WP-6` | 新規: `packages/agent_acp/test/cli_personas_history_workspace_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1610`** | `/workspace [status \| browse \| switch]` 動的切替・キャッシュ失効・モード連動遷移・失敗時副作用ゼロ（[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §4） | `REQ-01`, `REQ-05` | `WP-2`(本体), `WP-4`(配線) | `WP-6` | 新規: `packages/agent_acp/test/cli_personas_history_workspace_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1611`** | 全 9 種非同期通知ルーティング・`--quiet` 連動描画・`shared_board_event` D-3 本文非露出・`persona_deleted` 失効（[42_bot_cmd](./42_spec_bot_board_kanban_commands.md) §5） | `REQ-03`, `REQ-04`, `REQ-05` | `WP-4` | `WP-6` | 新規: `packages/agent_acp/test/cli_mode_and_routing_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1612`** | 未知 `/` コマンド Fail-Closed 拒否（LLM 送信 `0` 回）と汎用 `/rpc`（メソッド補完・生 JSON／`--file`・timeout 非再試行）（[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §1） | `REQ-06` | `WP-4` | `WP-6` | 新規: `packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1613`** | 既存不具合修正 4 点（`/diff` ハイブリッド解決、`/reflect` 整合、`--resume-session` 復元同期、`/answer` mid-turn 共通化）（[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §2） | `REQ-06` | `WP-1`(§2.3 server), `WP-4`(CLI 4点) | `WP-6` | 新規: `packages/agent_acp/test/cli_state_and_server_resume_test.dart`, `cli_foundation_fixes_and_rpc_test.dart` |
| **`D-1614`** | バッチ・パイプ補助オプション（`--quiet`, `--fail-fast`, `--batch-file`, `--kanban-max-steps`）と終了コード契約（[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §3） | `REQ-06` | `WP-4` | `WP-6` | 新規: `packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart`<br>実機: `WP-6` `E2` |
| **`D-1615`** | 現行 4 文書＋索引（`README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/*`）整備と過剰断定禁止（[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §4） | `REQ-07` | `WP-5` | `WP-6` | 構造・内容照合 (`E3`): `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/{shared_board_cli_ops.md,index.md}` |
| **`D-1616`** | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・`stdout` 純度・秘密マスク・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` 維持（[42_cli_docs](./42_spec_cli_foundation_and_docs.md) §5） | `REQ-08` | `WP-1`〜`WP-4` | `WP-6` | 既存: 全 7 パッケージ既存 119 テスト（特に `stage3_architecture_and_purity_test.dart`, `acp_cli_and_purity_test.dart`）＋`mise run build`＋`WP-6` `E2`/`E3` |

### 4.2 `REQ-01` 〜 `REQ-08` 逆引きトレーサビリティ表（`90_status.md` REQ 表 `WP` 列転記用）

| REQ ID | 要求要約 | 対象設計 ID（[40_specification.md](./40_specification.md) §4.2 一致） | 実装・文書 WP | 全体検証 WP | `90_status.md` `WP` 列転記値 | 証跡区分 | 主テスト・検証資産 |
| :---: | :--- | :--- | :--- | :---: | :--- | :---: | :--- |
| **`REQ-01`** | CLI 2 モード判定（Single［Mode A］／Bot［Mode B/C］）、`agent_wire` 共通 Bot Home 自動検出、`--mode`、バナー／プロンプト／`/help` 分離・モード外拒否 | `D-1601`, `D-1602`, `D-1603`, `D-1606`, `D-1610` | `WP-1`, `WP-2`, `WP-4` | `WP-6` | `WP-1, WP-2, WP-4, WP-6` | `E1`, `E2` | `workspace_mode_resolver_test.dart`, `cli_mode_and_routing_test.dart`, `cli_personas_history_workspace_test.dart`, `kanban_workbench_server_test.dart`, `WP-6` 実機 `E2` |
| **`REQ-02`** | Bot モード対話ターゲット制御（既定 `group`、`--persona` 1:1、`/use` 動的切替＆セッション保持、`group_chat_send`/`cancel`、既存バッチ互換） | `D-1603`, `D-1604`, `D-1605` | `WP-1`, `WP-2`, `WP-4` | `WP-6` | `WP-1, WP-2, WP-4, WP-6` | `E1`, `E2` | `cli_state_and_server_resume_test.dart`, `cli_personas_history_workspace_test.dart`, `cli_mode_and_routing_test.dart`, `cli_context_inspect_and_bot_commands_test.dart`, `WP-6` 実機 `E2` |
| **`REQ-03`** | カンバンタスク CLI 操作（Mode B / Mode C 両対応 `/kanban` 全 9 種、`discussionLog` 表示、職務分掌エラー）と `board_event` 可視化 | `D-1607`, `D-1611` | `WP-3`, `WP-4` | `WP-6` | `WP-3, WP-4, WP-6` | `E1`, `E2` | `cli_kanban_and_shared_board_test.dart`, `cli_mode_and_routing_test.dart`, `WP-6` 実機 `E2` |
| **`REQ-04`** | 共有テキストボード CLI 操作（`/board` 全 4 種、既定 `mode=append`/`setActive=false`、`created`、D-3 本文非露出、D-2 timeout 非再試行）と `shared_board_event` 可視化 | `D-1608`, `D-1611` | `WP-3`, `WP-4` | `WP-6` | `WP-3, WP-4, WP-6` | `E1`, `E2` | `cli_kanban_and_shared_board_test.dart`, `cli_mode_and_routing_test.dart`, `WP-6` 実機 `E2` |
| **`REQ-05`** | `/personas`・`/history`・`/workspace` CLI 操作と `chat_event` / `persona_event` / `workspace_event` / `team_event` 可視化 | `D-1605`, `D-1609`, `D-1610`, `D-1611` | `WP-2`, `WP-4` | `WP-6` | `WP-2, WP-4, WP-6` | `E1`, `E2` | `cli_personas_history_workspace_test.dart`, `cli_mode_and_routing_test.dart`, `WP-6` 実機 `E2` |
| **`REQ-06`** | 未知 `/` fail-closed、汎用 `/rpc`、`/diff`・`/reflect`・`--resume-session`・`/answer` 修正、バッチ補助 4 オプション | `D-1601`, `D-1612`, `D-1613`, `D-1614` | `WP-1`, `WP-4` | `WP-6` | `WP-1, WP-4, WP-6` | `E1`, `E2` | `workspace_mode_resolver_test.dart`, `cli_state_and_server_resume_test.dart`, `cli_foundation_fixes_and_rpc_test.dart`, `WP-6` 実機 `E2` |
| **`REQ-07`** | 運用前提 3 点（`README.md`/`README.en.md` 同義）、`docs/ref_cli.md` 全面同期、`docs/cheatsheet/` 記録＆索引、「未再現＝安全」断定ゼロ | `D-1615` | `WP-5` | `WP-6` | `WP-5, WP-6` | `E3` | `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/{shared_board_cli_ops.md,index.md}` 実装・リンク・表現照合 |
| **`REQ-08`** | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・`stdout` 純度・秘密マスク・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` 両対応維持 | `D-1601`, `D-1602`, `D-1603`, `D-1606`, `D-1616` | `WP-1`, `WP-2`, `WP-3`, `WP-4` | `WP-6` | `WP-1, WP-2, WP-3, WP-4, WP-6` | `E1`, `E2`, `E3` | `stage3_architecture_and_purity_test.dart`, 既存 119 テスト＋新規 6 テスト全件、`embed_web_assets --check`, `mise run build`, `WP-6` 形態 A/B 実機 `E2` & 依存境界 `E3` |

---

## 5. `implement` 工程開始時の割り当て可能状態サマリ

| 区分 | 対象 WP | 条件・備考 |
| :--- | :---: | :--- |
| **計画 `ready` 確定直後に即時開始できる作業** | **`WP-1`** | 基準版 `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` から前提依存なしで即時開始可能。 |
| **先行 WP 完了待ちの作業（並列実行可）** | **`WP-2`**, **`WP-3`** | `WP-1` 完了後、排他ファイル衝突 `0` 件で共有作業ツリー上での 2 並列実行（または `WP-2 -> WP-3` 直列実行）が可能。 |
| **複数ストリーム合流後の統合・文書・最終検証作業** | **`WP-4`** → **`WP-5`** → **`WP-6`** | `WP-2` かつ `WP-3` 完了後に `WP-4`（CLI コア統合）→ `WP-5`（現行文書＆チートシート反映・実装突合）→ `WP-6`（`fm-dev-tester` による全パッケージ回帰・AOT 再ビルド・形態 A/B 実機観測）の順で実行し、完了後に独立 `fm-dev-acceptance` へ引き渡す。 |
