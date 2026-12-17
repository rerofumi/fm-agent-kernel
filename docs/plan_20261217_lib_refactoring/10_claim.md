# 10_claim — 要望・背景・対象者・当初の課題と仮説

## 1. 利用者の要望

### 1.1 当初の依頼（リファクタリング 4 目標）
ワークスペース全 7 パッケージ（`packages/*/lib`）を対象に、以下の **4 つの目標** を満たすリファクタリングおよびコード整理を行う。

1. **GodClass の解体とメンテナンス可能サイズへの分解・整理**
   - 1,000〜7,100 行規模へ肥大化した巨大クラス／ファイルを自然な責務境界（Seam）に沿って単一責務のクラス・モジュールへ分解し、見通しよく保守できるサイズ（設計目安 300〜600 行程度）へ整理する。
2. **デザインパターンの適用による重複構造・機能の集約**
   - コードベース全体で繰り返し出現しているトランザクション保存＋イベント配信、入力検証、3 次元クォータ演算、Syscall 定義と権限ガード、LLM 応答デコード／キャッシュヘッダ制御、`jj` 操作・ロールバック、セッション設定継承、ワークスペース単位レジストリ等の構造的重複を適切なデザインパターンで統合する。
3. **追加・変更が多いホットスポットの保守性向上（Open-Closed 整理）**
   - 新規機能追加のたびに 5〜10 ファイルの巨大 `switch` / `if` 連鎖や設定リストを横断修正している箇所（Shotgun Surgery）を、宣言的カタログ・自己登録型レジストリ・共通フィールド記述子へ整理し、1〜2 箇所の局所追加で完結できる構造にする。
4. **外部挙動の完全維持と全テスト合格**
   - 外部仕様・ワイヤプロトコル・永続化フォーマット・CLI オプション・HTTP/WebSocket API 等の挙動は一切変えず、既存の全自動テストおよびアーキテクチャ純粋性検査・単体 AOT ビルド検証がすべてパスすること。

### 1.2 事前調査結果の確認と計画化合意（2026-12-17）
基準ソース版（Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`）に対する全 7 パッケージの事前コード調査と下位レイヤー順の Wave 1〜5 段階実施方針について、利用者より以下の合意・指示を受けている。

> 「リファクタリング調査を確認しました、方向性としてよさそうです。これを実装する手順 wave も妥当ですが、ここまでの調査内容と実際の作業計画を fm-dev-plan skill を使ってプランドキュメントにしてください。Tier は full です」

---

## 2. 背景と現状の定量診断

### 2.1 前回リファクタリング（`plan_20261202_refactoring`）以降の経緯
前回の全体リファクタリング計画（`docs/plan_20261202_refactoring/`）により、ワークスペースは単方向依存の **7 パッケージ構成**（`agent_wire` ← `agent_kernel` ← `agent_domain` ← `agent_drivers` ← `agent_runtime` ← `agent_acp`、および `agent_wire` のみに依存する純粋クライアント層 `agent_workbench`）へ綺麗に分離された。

しかし、その後に実施された一連の大型機能拡張：
- カンバン統合ワークベンチ 3 ペイン刷新・共有テキストボード・プロファイル管理（`plan_20261208_kanban_workbench_renewal`）
- GUI 自動承認・ループ上限動的制御・Review フロー改善（`plan_20261210_kanban_app_improvement`）
- `acp_cli_client` マルチペルソナ（Bot）モード・グループチャット・全通知可視化（`plan_20261212_cli_multi_persona_mode`）
- カーネル仮想コンテキスト画像入力・全 7 LLM プロバイダ Vision 対応・CLI/Kanban 画像添付（`plan_20261215_image_input`, `plan_20261215_cli_kanban_image_input`）
- `ao-dev-kanban` 完成化・`done` 時 `jj` 自動本流統合・競合隔離・依存自動昇格・Plan Squash・タスク削除（`plan_20261216_ao_dev_kanban_and_mainline_integration` ほか）

の積み重ねにより、**パッケージ間境界は健全なまま、パッケージ内部の特定クラスへの責務再集中（GodClass 化）と機能追加時の複数ファイル横断修正**が顕著になっている。

### 2.2 基準版（`503ba4c1cba242646ae194ce47cbd29fc98279f6`）のパッケージ別メトリクス
基準版における全 7 パッケージの手書き `lib/`（自動生成ファイル `packages/agent_workbench/lib/src/kanban_ui_assets.dart` 16,045 行を除く計 206 ファイル・実質約 10.7 万非空行）および既存テスト（151 ファイル）の現状は以下の通りである。

| パッケージ | `lib/` ファイル数 | 手書き実質非空行数 | 1 ファイル平均行数 | テストファイル数 | テストからの `src/` 直接 import | 現状診断 |
| :--- | ---: | ---: | ---: | ---: | ---: | :--- |
| `agent_runtime` | 40 | 34,080 | 852 | 39 | 1 テストファイル（1 パス） | 最大の肥大化領域。単一 7,160 行の `WorkspaceTaskLedger` を筆頭に 1,000〜2,200 行級ファイルが 11 本集中 |
| `agent_drivers` | 89 | 37,415 | 420 | 44 | 3 テストファイル（9 パス） | LLM 7 プロバイダ横断 `switch` と 1,000〜1,475 行級の実行器・ドライバ・`jj` 本流統合クラスが残存 |
| `agent_acp` | 21 | 14,041 | 669 | 26 | 7 テストファイル（7 パス、すべて `src/cli/`） | `AcpServer`（55 メソッド RPC 分岐）・各種 RPC ハンドラ・CLI スラッシュコマンド群が肥大化し変更頻度も最多 |
| `agent_workbench` | 7（手書き 6） | 4,855（※生成物除く） | 809 | 12 | 0 | `KanbanAcpBridge`（`part` 合算 3,336 行）と `KanbanServer`（1,336 行）の 2 クラスに大半が集約 |
| `agent_kernel` | 30 | 11,321 | 377 | 22 | 0 | Ring 0 TCB 境界は堅牢だが、`VfsNamespace`（1,430 行）・`page_types.dart`（1,180 行・20 型）・`SyscallGate`（1,078 行）・`Quota` 重複演算に整理余地 |
| `agent_domain` | 11 | 3,865 | 351 | 5 | 0 | パッケージ全体の過半が `board_card.dart` 1 ファイル（2,296 行・11 型）に集中 |
| `agent_wire` | 9 | 1,596 | 177 | 3 | 0 | 小粒・高凝集。上位層（Server / CLI / Workbench）の共通パラメータリーダやプロトコル定数の受け皿として活用可能 |

---

## 3. 対象者

1. **FM Agent OS の保守開発者および AI エージェントワーカー（主対象）**
   - カンバン状態遷移・本流統合、新規 LLM プロバイダ／モデル系統、新規 Syscall／ツール、新規 ACP RPC／CLI スラッシュコマンド／Workbench HTTP API を読解・改修・機能追加する開発主体。1 ファイル数千行の読込コンテキスト圧迫や複数ファイルへの追記漏れリスクを解消することで、変更容易性と安全性を直接享受する。
2. **既存バイナリ・ACP クライアント・テストスイートの利用者（維持対象）**
   - `agent_os_daemon.exe`、`acp_cli_client.exe`、`acp_kanban_app.exe` および既存ワークスペース永続データ（`.agent_os/**`、`<botHome>/board/**` 等）を利用するユーザー。リファクタリング前後で一切の非互換や挙動変化を受けずに継続利用できることを成功条件とする。

---

## 4. 当初の課題・仮説・不確実性

### 4.1 解決すべき主要課題
1. **巨大 GodClass と双方向・逆転依存の蓄積**:
   - `WorkspaceTaskLedger`（7,160 行 / 11 型・63 メソッド）が単一ロック `_cardMutex` と永続化→メモリ更新→ロック解放後イベント配信の不変条件を守るためにあらゆるカンバン操作を抱え込み、さらに `persona_board_syscalls.dart`（2,206 行、単一関数 `buildPersonaBoardSyscallDefinitions` 1,537 行）や `actor_session_manager.dart`（1,998 行）との密結合・依存逆転を生んでいる。
   - `KanbanAcpBridge`（`kanban_acp_bridge.dart` 2,510 行 + `part` ファイル `kanban_acp_bridge_renewal.dart` 826 行 = 合算 3,336 行）が 20 個以上の private フィールドを共有したままプロセス管理・セッションプール・実行キュー・承認ブローカー・通知ルータ・スナップショット集約・約 40 本の RPC クライアントを同居させている。
   - `board_card.dart`（2,296 行・11 型）、`CliKanbanAndBoardCommands`（1,720 行）、`BoardEventBusRunner`（1,674 行）、`IsolateWorkerHost`（1,628 行）、`BackgroundJobScheduler`（1,625 行）、`CliSlashCommandHandler`（1,553 行）、`BoardCoordinator`（1,477 行）、`LlmChatSyscallExecutor`（1,475 行）、`JjMainlineMergeOps`（1,465 行）、`VfsNamespace`（1,430 行）、`SessionRpcHandlers`（1,387 行）、`AcpServer`（1,375 行）、`process_runner.dart`（1,361 行）、`KanbanServer`（1,336 行）、`AcpCliRunner`（1,329 行）、`process_syscalls.dart`（1,265 行）、`sys_exec_classifier.dart`（1,231 行）、`KernelBootstrap`（1,208 行）、`page_types.dart`（1,180 行）、`GeminiDriver`（1,158 行）、`BoardRpcHandlers`（1,157 行）、`SyscallGate`（1,078 行）、`OpenAiDriver`（1,073 行）、`GroupChatOrchestrator`（1,059 行）、`bootstrap_config.dart`（1,033 行）など、1,000 行超のファイルが全 6 手書き主力パッケージに広がっている。
2. **ボイラープレートと制御パターンの重複**:
   - `WorkspaceTaskLedger` 内で 30 箇所以上繰り返される `store.save` → `_cards` 更新 → `_cardMutex` 解放 → イベント発火・コールバック通知の手書き制御。
   - カード入力値・モデルポリシー・職務分掌（SoD）・3 色 DFS 依存循環検証の複数箇所重複、3 次元クォータ演算の 4 重記述、`sys_mem_pagein` Clean Page 再取得 278 行 `switch`、子／内省／相談セッション構築時の `KernelBootstrapConfig` 約 35 フィールド手動転記、グループチャットのメンションターン／ラウンドロビンターンの重複実装。
3. **4 大拡張ホットスポットでの横断修正（Shotgun Surgery）**:
   - ① 新 LLM プロバイダ／モデル系統追加（最大 9 ファイル横断の 7 プロバイダ `switch` とプレフィックス表）、② 新 Syscall／ツール追加（定義・権限マップ・露出フィルタ・スキーマ合成・Bootstrap・`LeadAgent`・`AcpEventMapper` の 6〜7 ファイル横断）、③ 新 ACP RPC／CLI スラッシュコマンド／Workbench HTTP API 追加（巨大 `switch` / `if` 連鎖）、④ `BoardCard` 新フィールド／遷移後副作用追加（JSON と Markdown YAML フロントマターの手書き二重管理）。

### 4.2 解決仮説（安全性と段階実施の見通し）
- **公開境界の安定性に関する事実**:
  1. パッケージ間の `lib/src/` 直接参照は **0 件** であり、すべて各パッケージの公開バレル（`lib/*.dart`）経由で結合している。
  2. 全 151 テストファイルのうち、`lib/src/` を直接 import しているのは **11 テストファイル（計 25 import 文、対象 17 パス）のみ** であり、残り 140 テストファイルは公開バレルのみを参照している。
- **仮説**:
  - 既存の公開バレルと上記 17 本の `lib/src/` パスを維持し、既存の主要クラス（`WorkspaceTaskLedger`、`KanbanAcpBridge`、`AcpServer` 等）を公開 API シグネチャ不変の薄い Facade（または `export` バレル）として残しながら内部実装をコンポジション委譲・パターン集約すれば、**外部契約と既存テストの期待値を一切変えずに内部構造を安全に刷新できる**。
  - 下位レイヤーから順（Wave 1: `agent_wire`/`agent_kernel`/`agent_domain` → Wave 2: `agent_drivers` → Wave 3: `agent_runtime/board` → Wave 4: `agent_runtime` 実行系・Bootstrap → Wave 5: `agent_acp`/`agent_workbench`）に段階実施し、各 Wave 完了ごとに `mise run check` をグリーンに保つことで、大規模変更のデグレ混入リスクを局所化できる。

### 4.3 注意すべき技術制約・不確実性の解消状況
- 既存テストスイートには、単なる API 呼び出しテストだけでなく、**ファイルパス・ファイル個数・ソース文字列を直接静的検査する純粋性テスト**（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5`、`packages/agent_workbench/test/kanban_workbench_ui_test.dart`、`packages/agent_workbench/test/kanban_unit_and_security_test.dart`）が存在する。
- 事前調査により、`vfs_namespace.dart` 以外の `agent_kernel` `dart:io` 禁止、`child_isolate_bootstrap.dart` / `sub_agent_worker.dart` の `JjDriver` 文字列禁止、`jj_driver.dart` の単一 `final AsyncMutex _mutex` 宣言、非 CLI `stdout` 禁止、`kanban_ui_*` ファイル名制約、`kanban_server.dart` の `InternetAddress.loopbackIPv4` 保持、`reasoning_effort_wire.dart` の `package:` import ゼロ、CLI 必須 4 ファイルと禁止バックドア語不在など、すべての静的検査条件が特定済みであり、これらを `30_requirement.md` の適用制約・受入条件に組み込むことで手戻りを防止できる。
