# 環境宣言（Environment Manifest — ao-dev-kanban / Light）

1. **実行環境（自己申告）**: `Windows 11 (64-bit) / FM Agent OS`、ツールチェーンは `mise` 管理（`mise.toml` 定義の Dart SDK `3.14.1`）。実ブラウザ `E2` 手段は Headless Edge CDP `1440x900`（`${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe`、エージェント自律観測）。

2. **対象ソース版・成果物（`jj` 正本 — 一次キーは不変の `changeId`）**:
   - **基準確定コミット**: `8fe00d8b6c15008f7867101f0b123bbc6ff6c816`（change `ymrlqunykzymsyllyqvuzlwqlsoyzmmz`、説明 `kanban app の GUI アップデート`）。既存 GUI 改修をやり直さず、テーマ差分のみを新規変更として積む。
   - **起票時点の `@`**: `nysqltootvrz`（空、`sys_jj_status` 実測）。本カード作業コピー `@`: `tzmzzzpouqpn`（空、`opId=f57bd5d9f0c38b4573b9e58bfb1a19aa89dcdeed57510c746d0e5f087b6063cf6aeb368ea178f40247dffc01b6e14862fc7da577e2334c9b98dbb6d35c5d8a7e`）。※ 最終確定 `commitId` は `90_status.md` の `## 本流統合状態`（`PlanStatusMainlineFinalizer` 記録）を正とする。
   - **対象範囲（変更対象）**:
     - Web UI ソース固定 10 ファイル: `packages/agent_workbench/web/index.html`, `styles.css`, `js/01_state_and_api.js`〜`js/08_ws_and_init.js`（JS 8 本、`tool/embed_web_assets.dart:7-17` の `expectedWebJsFiles` 実測）。新規 Web ファイルは作らない。
     - 生成物 1 ファイル: `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`mise run web:embed` でのみ再生成、手編集禁止、`dart format` 対象外）。
     - テスト: `packages/agent_workbench/test/` 既存契約テスト維持＋テーマ定義／トークン参照／切替・保存ロジックの確認を追加（必要な新規テストファイルは `plan.md` §4 の範囲内のみ）。
     - 現行文書 4 ファイル: `README.md`, `README.en.md`, `docs/ref_app.md`, `docs/feature.md`。
     - プラン文書: `docs/plan_20261231_kanban_theme_toggle/{plan.md,env_manifest.md,90_status.md}`, `docs/plan_index.md`, `progress/theme-wp1-20261231.md`。
   - **非編集保護範囲**: Dart サーバー・API・`agent_wire`・`tool/embed_web_assets.dart`・`pubspec.yaml`・`mise.toml`・他 13 パッケージの製品コード（差分 0 件を維持）。52 HTTP routes（`packages/agent_workbench/test/bridge_router_and_server_routes_test.dart:42,50` 実測 `10 GET + 42 POST`）と Pure-Wire 境界（`agent_workbench` は `agent_wire` のみ依存）を維持。
   - **重要ファイル SHA-256（基準時点）**: `packages/agent_workbench/web/styles.css`: `47f51fbff4f0e5934d9cd4523200ff68faebfe9c7812bf79cb2d338014d6e96e` / `index.html`: `224168ce8596158d5389bf2d15c0846a421fd3b589d9eabef5bf0526db9e2cf9` / `mise.toml`: `9cfe5beffbda0c8d39281da0c71cfa9504374f39112868f11ceb2a7d1c7a0e57`。

3. **テスト資産・fixture**:
   - 対象範囲・実測件数: `packages/agent_workbench/test/*.dart` **19 ファイル**（`sys_glob` 実測）。うち既存 UI／契約の中核は `kanban_gui_overhaul_ui_test.dart`（`:212-223` で `:root` ダークトークンの **9 文字列の存在確認のみ**［`:root` 内 22 件全体の固定テストではない］、`:200-207` で `linear-gradient` 等を禁止）、`kanban_workbench_ui_test.dart`, `kanban_improvement_ui_test.dart`, `kanban_mainline_integration_bridge_and_ui_test.dart`, `kanban_dispatch_and_chat_session_ui_test.dart`, `kanban_workbench_server_test.dart`, `bridge_router_and_server_routes_test.dart`（52 routes）。`:root` 内 22 宣言の不変は WP-1 の新規 E1 契約テスト＋E3 実ソース照合で担保する。
   - 期待件数・出所: `mise run check`（`analyze` + `web:check` + 全 14 パッケージ `test`）エラー・警告ゼロ、既存 UI テストと 52 routes 無退行、新規テーマ契約テスト追加。実装・受け入れ時に最終件数へ更新・独立照合する。
   - 特記事項: 外部ネットワーク通信ゼロ（`127.0.0.1` ループバック＋Headless Edge CDP のみ）。一時スクリプト・画面キャプチャ・代替ビルド出力は `/workspace/.planworks/` に隔離し、receipt へ結果記録後に cleanup（残存 0 件）。`build/` 成果物はコミットしない。

4. **実行・外部調査・自律検証ポリシーおよび人間確認ゲート（カード実行前提）**:
   - **`mise` 経由コマンド（必須・グローバル `dart` 直接呼び出し禁止）**:
     - テスト／解析: `mise run check`、`mise run analyze`、`mise run test`、`mise exec -- dart test <対象テストファイル>`、`mise exec -- dart analyze <変更Dartファイル>`（変更 Dart ファイル限定）。
     - アセット: `mise run web:embed`（`kanban_ui_assets.dart` 再生成の唯一の経路）、`mise run web:check`（`web/` ソースとの LF 一致検証）。
     - 標準ビルド導線: `mise run build:kanban`（`mise.toml:69-79`、`web:embed` 依存で `build/acp_kanban_app.exe` を生成）。全 3 本必要時は `mise run build`。
     - **format 方針**: `mise exec -- dart format --output=none --set-exit-if-changed <手編集したDartテストファイル>` のみ実行する。**生成物 `packages/agent_workbench/lib/src/kanban_ui_assets.dart` は `dart format` の対象から明示的に除外する**（`// GENERATED CODE - DO NOT MODIFY BY HAND.` ヘッダを持つ `web:embed` 生成物であり、手編集・再整形を禁止）。
   - **`sys_exec` 人間承認が必要な操作（条件付き）**: `mise` 系の自動許可は **実効 `.agent_os/exec_policy.json` の設定に依存する条件付き**であり、`docs/reference.md:165-198` の設定例（`mise` `allowedArgPrefixes: [["exec","--"],["run"]]`）だけでは自動許可を確定できない。実行時に自動許可されない場合は `sys_request_approval` で個別に承認を取得するか、実行不能なら未実施理由を receipt の `evidenceStatus` に記録する（コマンド承認と受け入れ時の人間確認ゲートは別扱い）。シェルラッパー（`cmd`/`powershell`/`pwsh` 等）・生 `git`/`jj` は使用しない（生 `git`/`jj` はカーネルポリシーで禁止、`sys_jj_*` / `sys_tx_*` を使用）。
   - **Web 調査**: 不要（ローカル実ソースと Headless Edge 実測のみで完結。外部一次資料が必要な場合のみ無菌 `web_researcher` を例外許可）。
   - **実機確認（E2）手段と隔離起動導線**: **エージェント自律確認**。**稼働中の既存 `build/acp_kanban_app.exe` は流用せず**、レビュー対象資産を含むビルド（標準 `mise run build:kanban` の `build/acp_kanban_app.exe`、またはロック時の `.planworks/acp_kanban_app_alt.exe`）を下記のとおり起動して Headless Edge CDP `1440x900` で観測する。
     - **CLI 根拠**: `packages/agent_workbench/lib/src/kanban_cli_runner.dart:195-235` が `--port`（既定 `8765`、`0` で空きポート自動割当）、`--no-open-browser`、`--bot-home`、`--cwd`、`--daemon`、`--permission-policy` を定義。`:475-538` で `KanbanAcpBridge.spawn` により **子 `agent_os_daemon` が必須**であり、`parsed.flag('no-open-browser')` が false のとき既定ブラウザを自動起動するため、**`--no-open-browser` を必ず付与**する。`SharedDaemonLauncher.resolve`（`packages/agent_wire/lib/src/shared_daemon_launcher.dart:20-105`）は `--daemon` 明示→Dart VM／AOT の自動探索を行い、不在時は終了コード `64`（`Could not locate agent_os_daemon executable. Pass --daemon <path>.`）。
     - **daemon の用意・選択**: 既存 `build/agent_os_daemon.exe` を流用せず、E2 用に `mise run build:daemon`（ロック時は `mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o .planworks/agent_os_daemon_alt.exe`）で用意するか、リポジトリ内 `mise exec -- dart run` 経由の dev script を自動探索させる。**明示 `--daemon <e2DaemonPath>` を推奨**し、E2 用プロセスと既存稼働 daemon を混在させない。
     - **隔離データ／fixture（ブラウザプロファイルだけでは隔離にならない）**: **別ブラウザプロファイル（`--user-data-dir=/workspace/.planworks/edge_profile_<cardId>`）は `localStorage` と CSP 観測のみを隔離し、既存 Bot Home／ワークスペースの操作は隔離しない**。したがって `.planworks/` 配下に専用の **隔離 Bot Home**（`/workspace/.planworks/e2_bot_home_<cardId>`、`SOUL.md` / `profile.yaml` を置いた `.jj` リポジトリ）と **隔離対象ワークスペース**（`/workspace/.planworks/e2_cwd_<cardId>`、`.jj` リポジトリ）を用意し、`--bot-home` / `--cwd` で明示指定する。実リポジトリ・実 Bot Home に対する読み書き・承認・カード実行は一切行わない。
     - **起動コマンド（標準／代替バイナリ共通）**: `<e2AppBinary> --port <e2Port> --no-open-browser --bot-home /workspace/.planworks/e2_bot_home_<cardId> --cwd /workspace/.planworks/e2_cwd_<cardId> --daemon <e2DaemonPath> --permission-policy interactive`。`<e2Port>` は既定 `8765` と異なる固定ループバックポートとし、**保存／再読み込みの E2 シナリオ全体で同一 origin を維持する**（シナリオ途中でポートを変えない）。CDP はこの `<e2Port>` へ接続し、Headless Edge を `--user-data-dir=/workspace/.planworks/edge_profile_<cardId>` で起動する。
     - **警告・承認の安全な観測**: 隔離 `--bot-home` / `--cwd` のみを対象に、`--permission-policy interactive` のもとで無害なローカル操作（例: 隔離 `.jj` リポジトリへの参照・設定ダイアログの `#runtime-limits-error` 等のバリデーション警告）から warnings／`#permission-banner`・`#global-permissions` の承認リクエストを観測する。**破壊的操作・外部通信を伴う承認は実行せず、観測後はキャンセル／却下のみ**行う。
     - **観測項目**: 両テーマの主要画面・`#settings-dialog`（`runtime` / `#spanel-runtime`）・警告／承認ダイアログ・トースト・Markdown コード／表・再読み込み・キーボード操作／選択状態／フォーカス・FOUC なし・コントラスト（[D-001] 5. の A: 通常文字および 12px ボタンラベル ≥ 4.5:1、B: 部品の境界・選択表示・フォーカスと隣接面 ≥ 3:1、色ペア別実測）。
     - **実行・承認・後始末の範囲**: 起動・停止は WP／acceptance 自身が起動した `<e2AppBinary>` と `<e2DaemonPath>` の E2 用プロセスのみ（既存稼働 exe／daemon は一切触らない）、承認操作は隔離プロファイル・隔離データ内のローカル UI のみ、後始末は E2 用プロセスの停止、隔離 Bot Home／隔離 cwd／隔離ブラウザプロファイル／一時 CDP スクリプト／キャプチャ／代替バイナリの `/workspace/.planworks/` 削除と結果の receipt 転記。**自動テスト結果（E1）と実ブラウザ結果（E2）を分けて** receipt／判定へ記録する。
   - **`localStorage` キーとスコープ（D-003 確定）**: キー名 **`tsuka_kanban_theme`**、有効値 **`dark` / `light`** の 2 値のみ。`<head>` 極小初期化（`index.html` の `<meta name="csrf-token">` 直後・`<style>` 前）と切替モジュール（`01_state_and_api.js` / `03_pane_left_and_header.js` / `08_ws_and_init.js`）で同一キー・同一有効値判定を共有する。CSP は `packages/agent_workbench/lib/src/kanban_csrf.dart:39-45` で `script-src 'self' 'unsafe-inline'` を許可済みのためインライン初期化が動作する。スコープは **同一 origin（`http://127.0.0.1:<port>`）** であり、同一 origin 内ではワークスペース（`cwd`）／プロファイル切替をまたいでテーマが共通。**ポート変更で origin が変わると引き継がれない**。サーバー側永続化は対象外。
   - **保存失敗の E2 再現手順（書き込みのみ失敗／読み取り不能を分離して実施）**:
     - **ケース① 書き込みだけ失敗（順序厳守）**:
       1. 事前に `light` を保存（`localStorage.setItem('tsuka_kanban_theme','light')`）し、再読み込みして `data-theme="light"` を確認する。
       2. CDP `Page.addScriptToEvaluateOnNewDocument` で `Storage.prototype.setItem` をラップし、キー `tsuka_kanban_theme` かつ値 `'dark'` の呼び出しのみ `DOMException('QuotaExceededError')` を投げるよう例外化する。**登録だけでは表示中ページには効かないため、必ず再読み込みする**。
       3. 再読み込み後、`data-theme="light"` と注入の有効性（ラップ済み `setItem` が存在すること）を確認する。
       4. UI で「外観」を `dark` へ切替 → **期待: その場は `data-theme="dark"`（メモリ上切替有効、書込例外は UI を壊さない）**。
       5. 注入を解除する（`Page.removeScriptToEvaluateOnNewDocument`、または現ページで `Runtime.evaluate` により元の `Storage.prototype.setItem` を復元）。
       6. 再読み込み → **期待: 以前の `light` が残っているため `data-theme="light"`**。すなわち「読み取れる有効な保存値を優先し、なければ `dark`」を満たす。
     - **ケース② 読み取り不能の独立再現（書込失敗の証拠に流用しない・順序厳守）**:
       - **共通の前段（偽陽性排除）**: ②-a／②-b のいずれも、注入前に**同一試験 origin（`http://127.0.0.1:<e2Port>`）へ `light` を保存**し、**無注入の再読み込みで `data-theme="light"` を確認**してから注入へ進む。これにより「元々未保存だった」「注入が現ページにしか効かず再読み込みで消えた」場合に既定 `dark` が出ても偽陽性とならないようにする。
       - **②-a `getItem` のみ例外化**: CDP `Page.addScriptToEvaluateOnNewDocument` で `Storage.prototype.getItem` のみ例外化 → **再読み込み** → **注入が当該メインフレームで発効したこと**（ラップ済み `getItem` が存在し例外を投げること）と **既定 `dark`（`data-theme="dark"`）** を確認 → **登録解除**（`Page.removeScriptToEvaluateOnNewDocument`）。`setItem` は例外化しないため、**このケースは読み取り不能のみの検証であり書き込み失敗の証拠とはしない**。
       - **②-b `localStorage` 自体を無効化**: 同様に事前 `light` 保存＋無注入再読込で `light` を確認した後、`Page.addScriptToEvaluateOnNewDocument` で `Object.defineProperty(window,'localStorage',{get(){throw new DOMException('SecurityError')}})` を注入 → **再読み込み** → **注入が当該メインフレームで発効したこと**と **既定 `dark`（`data-theme="dark"`）** を確認 → UI で `light` へ切替 → **期待: その場は `light`（読取・書込とも不能でもメモリ上切替有効）** → **登録解除**。
     - **補足試験（注入解除後に分けて実施）**: 上記 2 ケースの登録解除後、無注入の状態で不正値（`localStorage.setItem('tsuka_kanban_theme','sepia')`）および未保存（キー削除）をそれぞれ設定して再読み込みし、`dark` となることを確認する。
   - **稼働中 exe の無断停止禁止と代替ビルド手順**: 標準ビルドは `mise run build:kanban` だが、**稼働中 `build/acp_kanban_app.exe` を `sys_kill` 等で無断停止してはならない**。ファイルロック等で標準ビルドが失敗した場合は、プロセスを止めずに `mise exec -- dart compile exe packages/agent_workbench/bin/acp_kanban_app.dart -o .planworks/acp_kanban_app_alt.exe`（`.planworks/` 等の一時出力先）への代替ビルドでコンパイル成功を確認し、検証後に一時バイナリを削除する。代替ビルドも実行できない場合はプロセスを触らず、**未実施理由・残リスクを receipt の `evidenceStatus` に明記して reviewer `tillhi` / acceptance `kurumi` の判定に委ねる**（未実行を `pass` に偽装しない）。
   - **cleanup**: `.planworks/` 配下の一時 CDP スクリプト・キャプチャ・代替バイナリ、および一時マニフェストは receipt へ測定結果を記録した後に削除し、隔離 WS と本流 `@` の両方で残存 0 件を確認する。`build/` 成果物は VCS 除外のままコミットしない。
   - **受け入れ時の人間確認要否**: `不要（既定・自律完結。ユーザー明示指定がないため人間確認ゲートは新設しない）`。

5. **独立照合結果（`Kind: acceptance` のみ記入）**:
   - 照合実施者: `-`（`theme-acc-20261231` / `kurumi` 着手後に記入）
   - 対象 `commitId`: `-`
   - テスト資産・fixture: `-`
   - `sys_jj_conflicts`: `-`

6. **変更履歴（`ready` 以降）**:
   - `2026-12-31 / theme-plan-20261231 / 初版作成 / plan.md r1 確定に伴う環境宣言 / 基準 commit 8fe00d8b6c15008f7867101f0b123bbc6ff6c816・起票時 @ nysqltootvrz・テスト資産 19 ファイル・52 routes・§4 ポリシー実測照合`
   - `2026-12-31 / theme-plan-20261231 / ququi 独立レビュー RV-001〜006（4a4c7e06783c）反映 / §4 の mise 自動許可を条件付きへ、E2 隔離ポート・隔離ブラウザプロファイル導線と実行・承認・後始末範囲を明記、ケース①の注入登録→再読込→切替→解除→再読込順序とケース②の読取不能独立再現へ修正 / 再確認範囲: §4 全体・exe 無断停止禁止／代替ビルド／生成物 format 除外は維持`
   - `2026-12-31 / theme-plan-20261231 / ququi 再レビュー（2ea18fc7bc47）反映 / §3 既存パレットテストを「9文字列の存在確認のみ」へ同期、§4 にコントラスト A/B 分類（12px ラベル 4.5:1／境界・選択・フォーカス 3:1）、ケース②-a/b の事前 light 保存＋無注入再読込＋注入発効確認＋登録解除順序、CLI --port/--no-open-browser/--daemon と隔離 Bot Home・cwd・fixture／後始末を明記 / 再確認範囲: §3・§4 全体・D-003/WP/ACC 期待値と初期化は変更なし`
