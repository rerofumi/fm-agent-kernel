# 41_work_packages.md — ワークパッケージ・依存・統合・確認手順（`acp_cli_client` / `acp_kanban_app` 画像入力対応）

- **プラン**: `docs/plan_20261215_cli_kanban_image_input/`（区分 `Full`、`worklog: disabled`）
- **入力正本**: 要求 [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09` すべて `今回実装`）／利用場面 [20_app_requirement.md](./20_app_requirement.md)／全体設計 [40_specification.md](./40_specification.md)（`D-001`〜`D-024`）／詳細設計 [42_spec_cli_attachments.md](./42_spec_cli_attachments.md)・[42_spec_kanban_http_and_bridge.md](./42_spec_kanban_http_and_bridge.md)・[42_spec_kanban_web_ui.md](./42_spec_kanban_web_ui.md)・[42_spec_verification_and_docs.md](./42_spec_verification_and_docs.md)
- **進捗管理正本**: [90_status.md](./90_status.md)（本計画書は状態を持たない。実装状態・証跡・Acceptance は 90 に記録される）
- **基準ソース版**: 製品コード `73670d2d0c00c628ab368db604a152d11e1ba15c`（＋空チェンジ `318a68a742a18e039b0deb3b398ed9f4fe7facc4`）
- **確定済みの前提**: 区分 B は利用者回答（2026-12-15）**B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a** で解消済み、区分 A の `A-01`〜`A-08` は `40_specification.md` §10.1 で解消、`A-09` は `B-4=4a` により不要。**未決は 0 件**。

> [!IMPORTANT]
> - 本 WP は**作業計画**であり、WP の完了報告だけで `REQ` の `Acceptance: pass` にはならない。全 WP 完了後、Lv.2 `implement` leader が独立した `fm-dev-acceptance` へ成果版と証跡を引き渡して判定を受ける（`WP-6`）。
> - 優先順位・副作用許容境界（非汚染）・失敗／失効時の振る舞い・上限値の正本などの判断規則は、**`40_specification.md` と各 `42_spec_*.md` の該当 `D-ID`／節を正本**とする。本計画書では判断規則を独自表現に書き直さず、WP の作業範囲・手順・確認条件だけを定める。
> - この計画工程では実装・テスト実行・受け入れを行わない。

## 1. WP 一覧（Full 区分・6 WP）

| WP | 目的・対応REQ | 入力・対象箇所 | 成果・完了条件 | 依存・統合・確認 |
| --- | --- | --- | --- | --- |
| **WP-1** | CLI の添付コマンドと画像付き送信（1:1 / group）・事前検査・エラー提示 / `REQ-01`, `REQ-02`, `REQ-03`（＋`REQ-07` の CLI 出力部分） | `packages/agent_acp/lib/src/cli/{cli_mode_and_session_state.dart, cli_slash_commands.dart, acp_cli_runner.dart}`、`packages/agent_acp/test/cli_image_attachment_test.dart`（新規）または既存 `cli_*_test.dart` への追加。`D-001`〜`D-010`、`42_spec_cli_attachments.md` §1〜§8・§9・§10、`40` §4.1・§4.2・§4.4・§4.5・§5・§11 | `/attach`・`/attachments`・`/detach`・`/send`、`session/prompt` の image ブロック、`group_chat_send` の `images`、事前検査と非汚染（RPC 0 回）、E1 テスト（§9.1 の 9 ケース・§9.2 の 15 ケース）。完了: `mise run analyze` 0 issues、`packages/agent_acp/test` 全 pass（0 fail / 0 skip） | 依存なし（即開始可）。`WP-2`・`WP-3` と編集ファイル重複 0 で並列可。確認: **E1** |
| **WP-2** | kanban HTTP API / bridge が `images` を受理し `message` を任意化 / `REQ-04`（＋`REQ-06` の非搭載維持、`REQ-07` の HTTP 応答部分） | `packages/agent_workbench/lib/src/{kanban_server.dart, kanban_acp_bridge.dart, kanban_acp_bridge_renewal.dart}`、`packages/agent_workbench/test/kanban_workbench_server_test.dart` または新規 `kanban_chat_image_server_test.dart`。`D-011`〜`D-017`、`42_spec_kanban_http_and_bridge.md` §1〜§9 | 両ルートの `images` 受理・`message` 任意化・`images` 型検証 400・`_readJsonBody` の上限 413、bridge の `prompt`／`images` 変換、非露出維持。E1 テスト（§8.1 の 13 ケース）＋既存サーバ系 3 ファイル非回帰。完了: `mise run analyze` 0 issues、`packages/agent_workbench/test` の該当ファイル全 pass | 依存なし（即開始可）。`WP-1`・`WP-3` と編集ファイル重複 0 で並列可。`WP-3` の HTTP レベル検証は `WP-2` 完了後。確認: **E1** |
| **WP-3** | kanban Web UI の添付 UI（ファイル選択＋D&D＋サムネイルプレビュー）と履歴 `metadata.images` のメタ表示 / `REQ-05`, `REQ-06`（＋`REQ-08` の `web:check` 部分、`REQ-07` の MIME 決定部分） | `packages/agent_workbench/web/{index.html, styles.css, js/01_state_and_api.js, js/04_pane_center_chat.js, js/08_ws_and_init.js}`、`packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`mise run web:embed` による再生成のみ）、`packages/agent_workbench/test/kanban_workbench_ui_test.dart`。`D-018`〜`D-023`、`42_spec_kanban_web_ui.md` §1〜§8 | 添付バー DOM、添付定数・MIME 決定、プレビュー・削除・送信・履歴チップ、**`mise run web:embed` → `mise run web:check` 成功**。E1 テスト（§7.1 の 9 ケース・§7.2 の 3 点）。完了: `web:check` pass、UI テスト pass、`mise run analyze` 0 issues | 編集は即開始可（`WP-1`・`WP-2` と重複 0）。§7.2 の HTTP 検証は `WP-2` 完了後。確認: **E1** |
| **WP-4** | 統合検証（analyze / web:embed / web:check / test / build / 3 `.exe` クリーン `PATH` / E3-1〜E3-5 / E2 実 daemon 観測） / `REQ-08`（＋`REQ-01`・`REQ-02`・`REQ-04` の E2） | `WP-1`〜`WP-3` の成果、`mise.toml`、`42_spec_verification_and_docs.md` §2・§4、`42_spec_cli_attachments.md` §9.3、`42_spec_kanban_http_and_bridge.md` §8.2、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（無変更で pass が条件） | 6 コマンドの実行結果、E3-1〜E3-5 の pass、E2 実 daemon 観測 2 件（CLI 1 ターン／kanban HTTP 1 リクエスト）。製品・テスト・文書ファイルは無変更。完了: §2.1 の 6 項目が期待結果どおり（0 issues / 0 fail・0 skip / 3 `.exe` 再生成 / クリーン `PATH` 起動 pass） | `WP-1`〜`WP-3` 完了後に開始。担当役: `fm-dev-tester`。確認: **E1 + E2 + E3** |
| **WP-5** | 非露出・純度の E3 コード照合と現行文書の更新 / `REQ-07`, `REQ-09` | `docs/ref_cli.md`・`docs/ref_app.md`、`42_spec_verification_and_docs.md` §1・§3、`40` §4.3・§5、`D-024` | §1 の条件 3〜5 のコード照合結果、§3.1／§3.2 の表に沿った 2 文書の更新、文書と実装の照合結果。完了: 両文書の該当節が実装と一致し齟齬 0 件 | `WP-1`〜`WP-3` の実装確定後に着手し、`WP-4` の E2 結果を参照して確定。`docs/ref_kernel.md`／`docs/cheatsheet/acp_protocol.md` は対象外。確認: **E3** |
| **WP-6** | 独立受け入れ（`fm-dev-acceptance`）への引き渡し準備 / `REQ-01`〜`REQ-09` 全体 | `WP-1`〜`WP-5` の成果・証跡、`90_status.md`、`docs/plan_20261215_cli_kanban_image_input/env_manifest.md` | REQ ごとの「実装箇所・確認コマンド／手順・実行結果・証跡区分（E1/E2/E3）」の対応一覧、対象外・未確認の明示、対象版の参照。完了: 9 REQ すべてに根拠が対応づき、Lv.2 leader が acceptance を起動できる状態 | `WP-1`〜`WP-5` 完了後。**Acceptance の判定は行わない**（判定は `fm-dev-acceptance`、90 への転記は Lv.2 leader）。確認: なし（証跡整理） |

## 2. REQ → WP 対応表

| REQ | 実装 WP | 検証 WP | 主な確認（証跡区分） |
| --- | --- | --- | --- |
| `REQ-01` | `WP-1` | `WP-1`（E1）, `WP-4`（E2） | mock daemon 受領検証（`42_spec_cli_attachments.md` §9.1）／実 daemon 1 ターン観測（同 §9.3） |
| `REQ-02` | `WP-1` | `WP-1`（E1）, `WP-4`（E2） | `group_chat_send` の `images` 検証（§9.1 #4・#5）／画像付きグループ送信の観測（§9.3 の 5） |
| `REQ-03` | `WP-1` | `WP-1`（E1） | 異常系・境界値 15 ケース（§9.2。RPC 0 回と `/attachments` 不変） |
| `REQ-04` | `WP-2` | `WP-2`（E1）, `WP-4`（E2） | HTTP テスト 13 ケース（`42_spec_kanban_http_and_bridge.md` §8.1）／実 daemon 1 リクエスト観測（§8.2） |
| `REQ-05` | `WP-3`（前提: `WP-2` の HTTP 受理） | `WP-3`（E1） | UI 静的アサーション（`42_spec_kanban_web_ui.md` §7.1）＋ HTTP レベル検証（§7.2）＋ `web:check` |
| `REQ-06` | `WP-3`（`WP-2` の非搭載維持が前提） | `WP-3`（E1） | 静的アサーション（§7.1 #4・#5）＋ `/api/chat/history` の `metadata.images` 検証（§7.2 の 2） |
| `REQ-07` | `WP-1`, `WP-2`, `WP-3` | `WP-1`（E1: 出力検査）, `WP-2`（E1: 応答検査）, `WP-5`（E3: コード照合） | §9.2 #15、§8.1 #1・§8.2、`42_spec_verification_and_docs.md` §1 の 3〜5 |
| `REQ-08` | `WP-1`〜`WP-3`（非回帰・アセット同期）, `WP-5`（文書） | `WP-3`（`web:check`）, `WP-4`（E1/E2/E3 の全体） | `42_spec_verification_and_docs.md` §2.1 の 6 コマンド、§2.2 の E3-1〜E3-5、§2.3 の非回帰 |
| `REQ-09` | `WP-5` | `WP-5`（E3） | `42_spec_verification_and_docs.md` §3 の節ごとの照合 |

- `REQ-01`〜`REQ-09` のすべてが少なくとも 1 つの WP でカバーされている（対応の無い REQ は 0 件）。
- 実装 WP（`WP-1`, `WP-2`, `WP-3`, `WP-5`）と検証 WP（`WP-1`〜`WP-4` の確認手順および `WP-4`）の関係は上の表のとおり。**どの WP も完了報告だけで REQ を `pass` にしない**。

## 3. 依存 DAG・並列可否・統合点

```text
（基準ソース版 73670d2d… / 既存テスト資産は基準版で pass 済み）
        │
        ├────────── 並列可（編集ファイル重複 0） ──────────┐
        │                                                       │
   WP-1 (CLI)                 WP-2 (HTTP / bridge)         WP-3 (Web UI 編集)
   agent_acp/lib/src/cli/*    kanban_server.dart /          agent_workbench/web/**
   + agent_acp/test/cli_*     kanban_acp_bridge*.dart      + kanban_ui_assets.dart（生成）
        │                           │  ← WP-3 の §7.2 HTTP 検証は WP-2 完了後
        └───────┬───────────────┘──────────────────────────┘
                    ▼
              WP-4 統合検証（fm-dev-tester）  E1 + E2 + E3
                    │  （E2: CLI 1 ターン / kanban HTTP 1 リクエスト）
                    ▼
              WP-5 非露出 E3 コード照合 + 文書更新（docs/ref_cli.md, docs/ref_app.md）
                    │
                    ▼
              WP-6 独立受け入れ（fm-dev-acceptance）への引き渡し
```

- **先に確定すべき境界**: (1) 画像要素の Wire 形（`40` §4.1）と上限値の正本参照方法（`40` §4.2、`D-010`）は `WP-1`〜`WP-3` の共通 IF であり、設計で確定済みのため実装前に合意を取り直さない。(2) `WP-3` の送信ペイロード（`D-021`）は `WP-2` の HTTP 入力契約（`D-011`〜`D-013`）に依存するため、`WP-3` の HTTP レベル検証（`42_spec_kanban_web_ui.md` §7.2）は `WP-2` 完了後に実施する。
- **同時進行の可否**: `WP-1`／`WP-2`／`WP-3` は編集ファイルが重複しないため並列実行できる（§4）。ただし `mise run web:embed` は `WP-3` のみが実行し、他 WP は `web/**` と `kanban_ui_assets.dart` を触らない。
- **統合点**: `WP-4` が 3 実装 WP の合流点。全体 `mise run test`・`mise run build`・3 `.exe` クリーン `PATH` 起動・E2 実 daemon 観測はここで初めて実行する。
- **差し戻し**: `WP-4`／`WP-5` で見つかった不備は、本計画内で修正せず該当 WP の担当へ返す。反復上限は `90_status.md`（REQ ごと累積 3 回 / RP 累積 2 回）に従い Lv.2 leader が扱う。

## 4. 編集ファイルの所有権（WP 間で重複させない）

| WP | 所有（編集してよい）ファイル | 触らないファイル |
| --- | --- | --- |
| `WP-1` | `packages/agent_acp/lib/src/cli/{cli_mode_and_session_state.dart, cli_slash_commands.dart, acp_cli_runner.dart}`、`packages/agent_acp/test/cli_image_attachment_test.dart`（新規）または既存 `cli_*_test.dart` への追加 | `packages/agent_acp/lib/src/server/**`、`packages/agent_kernel`・`agent_domain`・`agent_drivers`・`agent_runtime`、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` |
| `WP-2` | `packages/agent_workbench/lib/src/{kanban_server.dart, kanban_acp_bridge.dart, kanban_acp_bridge_renewal.dart}`、`packages/agent_workbench/test/kanban_workbench_server_test.dart` または新規 `kanban_chat_image_server_test.dart` | `kanban_csrf.dart`、`tool/embed_web_assets.dart`、`web/**`、`kanban_ui_assets.dart`、カード・ボード経路のハンドラ |
| `WP-3` | `packages/agent_workbench/web/{index.html, styles.css, js/01_state_and_api.js, js/04_pane_center_chat.js, js/08_ws_and_init.js}`、`packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`web:embed` のみ）、`packages/agent_workbench/test/kanban_workbench_ui_test.dart` | `kanban_csrf.dart`（CSP 不変更）、`tool/embed_web_assets.dart`（8 ファイル固定）、新規 JS/CSS ファイル、`kanban_server.dart` |
| `WP-4` | なし（テスト実行・観測のみ） | すべての製品・テスト・文書ファイル |
| `WP-5` | `docs/ref_cli.md`、`docs/ref_app.md` | `docs/ref_kernel.md`、`docs/cheatsheet/acp_protocol.md`、製品コード・テスト |
| `WP-6` | なし（証跡整理・報告） | すべて（90 の更新は Lv.2 leader が行う） |

## 5. WP 詳細

### WP-1 — CLI の添付コマンドと画像付き送信

```text
WP-ID / 目的 / 対応REQ:
  WP-1 / CLI に画像添付コマンドと画像付きターン送信を実装し、事前検査とエラー提示を成立させる / REQ-01, REQ-02, REQ-03（REQ-07 の CLI 出力部分を含む）
必要な入力・参照版:
  30_requirement.md §0・§1・§2（REQ-01〜REQ-03）・§4・§5 / 40_specification.md §4.1・§4.2・§4.4・§4.5・§5・§11・§12 / 42_spec_cli_attachments.md §1〜§10 / D-001〜D-010 / 基準ソース版 73670d2d… / 利用者回答 B-1=1a（90_status.md 未決事項）
変更する範囲と維持する振る舞い:
  変更: cli_mode_and_session_state.dart（CliAttachment、CliSessionState.attachments、CliLineAction.sendAttachmentsOnly [D-001][D-005]）、cli_slash_commands.dart（/attach の引数解析 [D-002]、事前検査 [D-003]、/attachments と /detach [D-004]、/send [D-005]、エラー表示 [D-009]、ヘルプ行）、acp_cli_runner.dart（_dispatchLine を _dispatchTurn に分離 [D-006]、image ブロック生成、group_chat_send の images [D-007]、成功時クリアと失効時の再検査 [D-008]）。
  維持: _botOnlyCommands に 4 コマンドを追加しない（全モードで利用可） / _dispatchLine の分離は振る舞いを変えないリファクタ（renderer.resetTurnDisplay()・state.turnActive・attachMidTurnHandler(stdinRouter)・finally の解除・[Prompt Error ...] / [Group Chat Error ...] の文言） / REPL とバッチの空行・# 行の読み飛ばし / /rpc 経路 / /history の CLI 表示 / --fail-on-error・--fail-fast の既存終了コード / /help の既存 contains アサーション / 添付なし送信ペイロードの現行同一性 / print・stdout を新規に使わない（既存の out への出力のみ。E3-3） / 上限値は package:agent_drivers/agent_drivers.dart の InlineImageIngestor.* と package:agent_kernel/agent_kernel.dart の ImageAttachmentRef.allowedMimeTypes を直接参照し、再定義・export 追加をしない [D-010]。
作る成果:
  1. 上記 3 ファイルの実装（新規ファイルは作らない）。
  2. E1 テスト（42_spec_cli_attachments.md §9.1 の 9 ケース・§9.2 の 15 ケース）。mock daemon は既存 cli_*_test.dart（例 cli_mode_and_routing_test.dart）と同じく受領 params をファイルへ記録する方式。画像はテスト内で既知の最小バイト列を生成し、巨大ファイルはスパース作成（RandomAccessFile.truncate）してリポジトリに大きい fixture を置かない。
  3. 実装と確認の実行参照・結果の報告（90 への記録は Lv.2 leader が行う）。
開始条件・依存:
  依存 WP なし（基準ソース版から即開始可）。WP-2・WP-3 と編集ファイル重複 0 のため並列実行可。
完了条件・確認方法（E1。WP 完了は REQ の pass ではない）:
  1. mise run analyze -> 7 パッケージ 0 issues。
  2. mise exec -- dart test packages/agent_acp/test -> 0 fail / 0 skip（新規＋既存 cli_*_test.dart 全件）。部分実行は同コマンドの対象パスを絞って行う。
  3. §9.1 の 9 ケースと §9.2 の 15 ケースが pass（すべての異常系で「RPC 0 回」かつ「/attachments の内容が変わらない」を併せて確認。§9.2 #15 で成功した画像付き送信の stdout + stderr に送信 base64 が 1 文字も含まれないこと）。
統合先・後続への引き渡し:
  WP-4（統合検証。REQ-01・REQ-02 の E2 実 daemon 観測を含む）、WP-5（docs/ref_cli.md の更新）、WP-6。
未実施・未解決: なし（実行前に決める事項なし）。
```

### WP-2 — kanban HTTP API / bridge の `images` 受理

```text
WP-ID / 目的 / 対応REQ:
  WP-2 / kanban の HTTP 入力境界と bridge 変換で images を受理し message を任意化する / REQ-04（REQ-06 の非搭載維持、REQ-07 の HTTP 応答部分を含む）
必要な入力・参照版:
  30_requirement.md §1・§2（REQ-04・REQ-06・REQ-07）・§4・§5 / 40_specification.md §4.1・§4.3・§4.4・§5・§12 / 42_spec_kanban_http_and_bridge.md §1〜§9 / D-011〜D-017 / 40 §10.1（A-02・A-03・A-04 の解消結果）
変更する範囲と維持する振る舞い:
  変更: kanban_server.dart（/api/chat/send の images 受理と message 任意化 [D-011]、/api/chat/group/send の同 [D-012]、images の型検証と 400・許可キーのみ転送 [D-013]、_readJsonBody の本文上限 18,874,368 バイト（18 MiB）と 413 [D-014]）、kanban_acp_bridge.dart の sendChatPrompt（images 引数の追加と prompt 組み立て [D-015]）、kanban_acp_bridge_renewal.dart の sendGroupChat（images 引数と message 空許容 [D-016]）。
  維持: 既存の CSRF / Origin 検査と 403 挙動 / InternetAddress.loopbackIPv4 限定（anyIPv4・0.0.0.0 を書かない） / _sendJson の redactor 経路（変更行 0。[D-017]） / 既存の 400/403/404/409 写像 / GET / の HTML・CSP・セキュリティヘッダと /ws ハンドシェイク検査 / WS 通知への新規フィールド追加なし / turnSummary の形 / カード・ボード経路（/api/cards, /api/cards/run, /api/cards/edit, /api/board/*）不触（B-4=4a） / 画像バイトの読み出し経路を新設しない（.agent_os/media と stateRootDir を参照しない） / 413 の例外を FormatException のサブクラスにしない / リクエスト側の images は redactor を通さない。
作る成果:
  1. 上記 3 ファイルの実装（新規ルート・新規製品ファイルなし）。
  2. E1 テスト（42_spec_kanban_http_and_bridge.md §8.1 の 13 ケース）。置き場所は kanban_workbench_server_test.dart への追加または新規 kanban_chat_image_server_test.dart。既存ハーネス（mock daemon + KanbanServer.start + loopbackHttpJsonRequest + X-CSRF-Token）を使い、新規の記録機構を製品コードへ入れない。
  3. 既存サーバ系テスト（kanban_workbench_server_test.dart, kanban_renewal_server_api_test.dart, kanban_improvement_bridge_and_server_test.dart）の非回帰確認結果。
開始条件・依存:
  依存 WP なし（即開始可）。WP-1・WP-3 と編集ファイル重複 0 で並列可。WP-3 の HTTP レベル検証（42_spec_kanban_web_ui.md §7.2）は本 WP の完了後に実施する。
完了条件・確認方法（E1）:
  1. mise run analyze -> 0 issues。
  2. mise exec -- dart test packages/agent_workbench/test/kanban_workbench_server_test.dart packages/agent_workbench/test/kanban_renewal_server_api_test.dart packages/agent_workbench/test/kanban_improvement_bridge_and_server_test.dart（＋新規テストファイル） -> 0 fail / 0 skip。
  3. §8.1 の 13 ケースが pass（両方空 400・images 非配列 400・要素非 Map 400・data 欠落 400・413 と上限値の整数・413 後の正常 200・uri キーが転送されないこと・応答全体に base64 が含まれないこと・応答に ok/sessionId/personaId/contextId/turnSummary が存在・既存 CSRF テストの維持）。
統合先・後続への引き渡し:
  WP-3（§7.2 の HTTP 検証の前提）、WP-4（REQ-04 の E2 実 daemon 観測）、WP-5（docs/ref_app.md のエンドポイント表・セキュリティ境界）、WP-6。
未実施・未解決: なし（18 MiB 上限の既存利用への影響は 40 §10.2 の 4 として受容。非回帰は WP-4 の mise run test で確認する）。
```

### WP-3 — kanban Web UI の添付 UI と履歴表示

```text
WP-ID / 目的 / 対応REQ:
  WP-3 / kanban Web UI で画像を添付して送信でき、送信済み画像が履歴で識別できるようにする / REQ-05, REQ-06（REQ-08 の web:check 部分、REQ-07 の MIME 決定部分を含む）
必要な入力・参照版:
  30_requirement.md §2（REQ-05・REQ-06）・§4・§5 / 40_specification.md §4.4・§4.5・§5・§11 / 42_spec_kanban_web_ui.md §1〜§8 / D-018〜D-023 / 40 §10.1（A-05・A-06・A-07 の解消結果） / 利用者回答 B-2=2a・B-3=3a
変更する範囲と維持する振る舞い:
  変更: web/index.html（§1.2 の 6 個の id を持つ添付バー。インラインイベント属性なし）、web/styles.css（添付バー・プレビュー・履歴チップの flex スタイル）、web/js/01_state_and_api.js（CHAT_ATTACHMENT_MAX_COUNT=4・CHAT_ATTACHMENT_MAX_BYTES=5242880・CHAT_ATTACHMENT_MAX_TOTAL_BYTES=12582912・CHAT_ATTACHMENT_MIME_BY_EXT・pendingChatAttachments・pendingChatAttachmentReadCount・pendingChatAttachmentReadBytes・resolveChatAttachmentMimeType [D-010][D-019]）、web/js/04_pane_center_chat.js（addChatAttachmentFiles・renderChatAttachmentPreview・clearChatAttachments・submitChatMessage の変更 [D-020][D-021]、renderCenterChat の履歴チップ [D-022]）、web/js/08_ws_and_init.js（ボタン・file input・dragover/dragleave/drop の addEventListener 登録）、lib/src/kanban_ui_assets.dart（mise run web:embed による再生成のみ。手編集禁止 [D-023]）。
  維持: tool/embed_web_assets.dart と expectedWebJsFiles（8 ファイル固定）を変更しない・新規 JS/CSS ファイルを作らない / kanban_csrf.dart の CSP（img-src 'self' data:）不変更・URL.createObjectURL と blob: を使わない / web/** と kanban_ui_assets.dart に http(s):// と xmlns= を書かない（コメントも含む） / innerHTML・outerHTML・insertAdjacentHTML・DOMParser を使わない / window.__fmWorkbenchHelpers の既存 7 件を変えない・新しい状態を window.* に露出させない / kanbanUiStyles に grid-template-columns: repeat(3 を入れない・既存 flex-wrap: nowrap を消さない / 既存 showToast をエラー表示に使う（新規通知部品を作らない） / groupChatRunning とボタン無効化の現行ロジック不変 / 添付なし送信の payload に images キーを含めない / 成功時のみ input.value と添付をクリアし、失敗時は本文と添付を保持する（§4 の 5・6） / 履歴チップはすべて textContent で設定し img 要素を作らない。
作る成果:
  1. 上記 web/** の編集と kanban_ui_assets.dart の再生成。
  2. 必須手順: mise run web:embed -> mise run web:check 成功（8 ファイル構成不変）。
  3. E1 テスト（42_spec_kanban_web_ui.md §7.1 の 9 ケース、§7.2 の 3 点）。kanban_workbench_ui_test.dart（web/js/*.js を読んで contains / isNot(contains)）と同形式。
開始条件・依存:
  編集は即開始可（WP-1・WP-2 とファイル重複 0）。§7.2 の HTTP レベル検証は WP-2 完了後。
完了条件・確認方法（E1）:
  1. mise run web:embed 実行後に mise run web:check が成功。
  2. mise exec -- dart test packages/agent_workbench/test/kanban_workbench_ui_test.dart -> 0 fail / 0 skip（既存アサーション維持＋追加分）。
  3. mise run analyze -> 0 issues。
  4. §7.1 の 9 ケース（HTML の 6 個の id と type/accept/multiple、http(s):// と xmlns= が 0 件、JS 定数と関数名、禁止パターン 0 件、expectedWebJsFiles 8 件固定の維持、bundle 一致）と §7.2 の 3 点（GET / のアンカー、履歴応答の metadata.images、images 付き POST の受理）が pass。
統合先・後続への引き渡し:
  WP-4（統合検証。REQ-08 の web:check と build:kanban 経由の再生成）、WP-5（docs/ref_app.md の §3・§5 の記述）、WP-6。
未実施・未解決:
  実ブラウザでの手動操作（ファイル選択ダイアログ・D&D・サムネイル目視）は B-5=5a により合格必須外（実施すれば記録）。40 §10.2 の 1（data: URL の実ブラウザ動作）は未確認のままで、E1 の範囲では追加観測不要と判断済み。
```

### WP-4 — 統合検証（統合・非回帰・E2 実 daemon 観測）

```text
WP-ID / 目的 / 対応REQ:
  WP-4 / 3 実装 WP を統合し、非回帰・純度・ビルド・アセット同期と実 daemon 観測で REQ-08 を確認する / REQ-08（＋REQ-01・REQ-02・REQ-04 の E2、REQ-05・REQ-06 のアセット同期）
必要な入力・参照版:
  WP-1〜WP-3 の成果 / 42_spec_verification_and_docs.md §2.1〜§2.3・§4 / 42_spec_cli_attachments.md §9.3 / 42_spec_kanban_http_and_bridge.md §8.2 / mise.toml / packages/agent_acp/test/stage3_architecture_and_purity_test.dart（無変更で pass が条件） / 30_requirement.md §4
変更する範囲と維持する振る舞い:
  製品・テスト・文書ファイルを編集しない（実行と観測のみ）。不備が見つかった場合は該当 WP の担当へ差し戻す（本 WP では修正しない）。
作る成果:
  1. 6 コマンドの実行結果（42_spec_verification_and_docs.md §2.1 の 1〜6）: mise run web:embed / mise run analyze（7 パッケージ 0 issues）/ mise run web:check / mise run test（7 パッケージ 0 fail・0 skip）/ mise run build（build/agent_os_daemon.exe・build/acp_cli_client.exe・build/acp_kanban_app.exe）/ クリーン PATH での 3 .exe 起動。
  2. E3-1〜E3-5 の pass 結果（同 §2.2: expectedWebJsFiles 8 件・kanban_csrf.dart の CSP・pubspec の engine 依存 0・web/** と kanban_ui_assets.dart の http(s):// 0 件・anyIPv4/0.0.0.0 不在・kanban_ui_* 単体構成・stdout 直接参照 0 件・バックドアフラグ 0 件）。
  3. E2 実 daemon 観測 2 件:
     (1) CLI 1 ターン（42_spec_cli_attachments.md §9.3）: 一時 workspace と PNG を用意し、実 daemon を dart run packages/agent_acp/bin/agent_os_daemon.dart で起動して --batch-commands "/attach <png>\nこの画像の内容は？\n/quit" を実行。<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.png の生成と _fm_agent_os/chat_history の metadata.images（mimeType/width/height/byteLength、base64 なし）を観測。グループ版は --bot-home で /use group -> /attach -> /send を実行し chat:group の Blob と履歴を観測（発言完了は要求しない）。
     (2) kanban HTTP 1 リクエスト（42_spec_kanban_http_and_bridge.md §8.2）: kanban_improvement_daemon_e2e_test.dart の方式（実 daemon + KanbanServer）で、小さい PNG 1 枚を images に載せて POST /api/chat/send を 1 回。200 応答、GET /api/chat/history?mode=single の最新エントリの metadata.images、Blob 生成、履歴応答 JSON に base64 が含まれないことを観測。
  4. 実行コマンド・観測結果・生じた差異の報告（証跡区分 E1/E2/E3 別）。新しい検証報告文書は作らない（90 への記録は Lv.2 leader が行う）。
開始条件・依存:
  WP-1〜WP-3 の完了（web:embed が済んでいること）。担当役: fm-dev-tester。
完了条件・確認方法（E1 + E2 + E3）:
  §2.1 の 6 項目すべてが期待結果どおり、§2.2 の E3-1〜E3-5 が pass、E2 の 2 観測が成立し、mise run test が 0 fail / 0 skip であること。失敗時は該当 WP へ差し戻し、本 WP の完了にしない。（現実行環境の sanitized PATH には dart がないため、個別実行は mise exec -- dart ... が必要な場合がある。計画上の正は mise run ...。）
統合先・後続への引き渡し:
  WP-5（確定した実装挙動の参照）、WP-6（E1/E2/E3 の証跡一覧）。
未実施・未解決:
  E2E 全件再実行・性能測定は対象外（30_requirement.md §4.2）。実ブラウザ手動は B-5=5a で合格必須外（実施すれば記録）。E4 は使用しない。
```

### WP-5 — 非露出・純度の E3 コード照合と現行文書の更新

```text
WP-ID / 目的 / 対応REQ:
  WP-5 / 非露出・純度の E3 コード照合を行い、現行文書を確定実装に合わせて更新する / REQ-07, REQ-09
必要な入力・参照版:
  WP-1〜WP-4 の成果と結果 / 42_spec_verification_and_docs.md §1・§3 / 40_specification.md §4.3・§5 / D-024 / docs/ref_cli.md と docs/ref_app.md の現行版
変更する範囲と維持する振る舞い:
  変更: docs/ref_cli.md（§3.1 へ 1 行、新設 §3.7「画像添付コマンド」、§2.2 へバッチ例、§5 へ 1 行）、docs/ref_app.md（§3 中央ペイン、§4 のエンドポイント表 2 行、§4 セキュリティ境界。§5 は不変）。
  維持: docs/ref_kernel.md と docs/cheatsheet/acp_protocol.md は更新しない（daemon 側の変更がないため） / 設計に無い新規の性能数値目標を書かない / 実装と食い違った場合は実装に合わせる（設計時点の予定を優先しない）。
作る成果:
  1. 42_spec_verification_and_docs.md §1 の条件 3〜5 のコード照合結果（_sendJson の redactor 経路と変更行 0、新規ルート 0、/api/chat/history の応答形不変、.agent_os/media・stateRootDir の非参照、pubspec.yaml / pubspec.lock 無変更）。
  2. §3.1・§3.2 の表に従った 2 文書の更新（D-024）。
  3. 文書と実装の照合結果（不一致 0 件、または不一致の指摘）。
開始条件・依存:
  WP-1〜WP-3 の実装確定後（42_spec_verification_and_docs.md §3 のとおり実装完了後に書く）。§4 の実行順序に従い WP-4 の E2 結果を参照して確定する。下書きは WP-4 と並列に進めてよいが、確定は WP-4 後。
完了条件・確認方法（E3）:
  1. 2 文書の該当節が §3.1／§3.2 の記載内容と一致し、実装と齟齬がない（節の位置・コマンド名・上限値・エラー一覧・HTTP ステータス）。
  2. §1 の条件 3〜5 がコード照合で満たされている（条件 1・2 は WP-1 の §9.2 #15 と WP-2 の §8.1 #1／§8.2 の結果を参照）。
  3. docs/ref_app.md の「全 10 ファイル」記述と web:embed / web:check 手順の記述が不変であること。
統合先・後続への引き渡し: WP-6。
未実施・未解決: なし。
```

### WP-6 — 独立受け入れへの引き渡し準備

```text
WP-ID / 目的 / 対応REQ:
  WP-6 / 独立した fm-dev-acceptance が REQ-01〜REQ-09 を判定できる状態に証跡と対象版を整理する / REQ-01〜REQ-09 全体
必要な入力・参照版:
  WP-1〜WP-5 の成果・実行結果 / 90_status.md の REQ 表 / docs/plan_20261215_cli_kanban_image_input/env_manifest.md
変更する範囲と維持する振る舞い:
  製品・テスト・設計文書を編集しない。Acceptance の判定を書かない（判定は fm-dev-acceptance、90 への転記は Lv.2 implement leader）。
作る成果:
  1. REQ-01〜REQ-09 ごとの「実装箇所・確認コマンド／手順・実行結果・証跡区分（E1/E2/E3）」の対応一覧。
  2. 対象版（commit または作業チェンジ参照）と、対象外（実ブラウザ手動・E2E 全件再実行・性能測定・E4 不使用）の明示。
  3. 未確認事項（40 §10.2 の 1〜4）とそれぞれの扱い（受容／E1 で確認済み／B-5=5a により合格必須外）の明示。
  4. 引き渡し先（fm-dev-acceptance）と残件の有無の報告。
開始条件・依存:
  WP-1〜WP-5 の完了。
完了条件・確認方法:
  9 REQ すべてに根拠（実装箇所・確認結果・証跡区分）が対応づき、未対応・未確認が区別されていること。Lv.2 leader が受け入れを起動できる状態であること。本 WP は合否を判定しない。
統合先・後続への引き渡し: fm-dev-acceptance による独立判定 -> Lv.2 leader の 90 転記 -> 完了処理。
未実施・未解決: なし。
```

## 6. 統合手順（実施順序）

42_spec_verification_and_docs.md §4 の実行順序に合わせる。

1. `WP-1`・`WP-2`・`WP-3` に並列に着手する（編集ファイル重複 0。§4）。各 WP は自分の E1 テストと `mise run analyze`・当該パッケージのテストを回して完了報告する。
2. `WP-2` の完了後に `WP-3` の §7.2 HTTP レベル検証を実施し、`WP-3` の完了条件を満たす。
3. `WP-4`（`fm-dev-tester`）が統合検証: `mise run web:embed` -> `mise run analyze` -> `mise run web:check` -> `mise run test` -> `mise run build` -> 3 `.exe` のクリーン `PATH` 起動 -> E3-1〜E3-5 -> E2（CLI 1 ターン、kanban HTTP 1 リクエスト）。
4. `WP-5` が `42_spec_verification_and_docs.md` §1 のコード照合と `docs/ref_cli.md` / `docs/ref_app.md` の更新を行い、E3 の文書照合を確認する。
5. `WP-6` が証跡と対象版を整理し、Lv.2 `implement` leader が独立した `fm-dev-acceptance` へ引き渡す。
6. 不備の差し戻しは 90 の反復上限（REQ ごと累積 3 回 / ゴール全体 RP 累積 2 回）に従い Lv.2 leader が扱う。範囲拡大（daemon 側の変更が必要になった場合等）は `replan_required` で plan へ返す。

## 7. E2（実 daemon 観測）の実施ポイントと対象外

- **実施 WP**: `WP-4`（`fm-dev-tester`）。2 件のみ。
  1. **CLI 1 ターン**（`42_spec_cli_attachments.md` §9.3）: 実 daemon を起動し `--batch-commands "/attach <png>\nこの画像の内容は？\n/quit"` を 1 ターン実行し、`.agent_os/media/<encodedContextId>/<sha256>.png` の生成と `_fm_agent_os/chat_history` の `metadata.images` を観測する。グループ版（`/use group` -> `/attach` -> `/send`）は `chat:group` の Blob と履歴を観測する（発言完了は要求しない）。
  2. **kanban HTTP 1 リクエスト**（`42_spec_kanban_http_and_bridge.md` §8.2）: 小さい PNG 1 枚を `images` に載せた `POST /api/chat/send` を 1 回送り、`200`、`GET /api/chat/history?mode=single` の `metadata.images`、Blob 生成、履歴応答に base64 が含まれないことを観測する。
- 一時 workspace・PNG・state-root 等の一時物は `.planworks/` 配下に置き、`WP-4` 完了後に削除する（残す価値があるものは `docs/cheatsheet/` へ取り込む）。
- タイムライン追記と Blob 保存は LLM 呼出より前に完了するサーバ側順序（直前プラン §3.2）のため、クラウド API キー未設定でも上記成果物は観測できる。LLM 応答の `stopReason` は合否判定に使わない。
- **実ブラウザでの手動操作確認は対象外（B-5=5a）**。合格必須に含めない。実施すれば記録し、未実施でも合格条件にしない（未実施を EX と呼び換えない）。
- **E4 は使用しない**（合意した新しい評価基準がないため。`30_requirement.md` §4.1）。
- E2E 全件再実行・性能・スループット測定は対象外（`30_requirement.md` §4.2）。

## 8. 作業時の共通制約（各 WP に適用）

1. **新規依存を追加しない**（画像処理ライブラリを含む）。`pubspec.yaml` / `pubspec.lock` は無変更とする（E3-4）。
2. **daemon / kernel / drivers / runtime / `agent_acp/lib/src/server/**` を変更しない**。必要になった場合は範囲拡大として `replan_required` で plan へ返す（`30_requirement.md` §5）。
3. **`kanban_csrf.dart` の CSP・セキュリティヘッダを変更しない**（`img-src 'self' data:` 不変。`blob:` を追加しない）。
4. **web 資産と `kanban_ui_assets.dart` に `http(s)://` と `xmlns=` を書かない**（コメントも含む）。`kanban_server.dart` は `InternetAddress.loopbackIPv4` 限定を維持し、`anyIPv4` / `0.0.0.0` を書かない。
5. **`tool/embed_web_assets.dart` と `expectedWebJsFiles`（8 ファイル固定）を変更しない**。新規 JS/CSS ファイルを作らない。
6. **アセット再生成は `WP-3` の必須手順**: `mise run web:embed` で `kanban_ui_assets.dart` を再生成（手編集禁止）し、`mise run web:check` を通す。
7. **新しい性能数値目標・品質水準を新設しない**。入力境界の値は `40` §4.2 の正本参照に従う（CLI は `InlineImageIngestor.*` / `ImageAttachmentRef.allowedMimeTypes` を直接参照、`agent_workbench` 側は正本をコメントで示したローカル定数のみ）。
8. **画像添付はチャット入力に限定（B-4=4a）**: カード・ボード・共有ボード経路（`/api/cards`, `/api/cards/run`, `/api/cards/edit`, `/api/board/*`, CLI `/kanban` `/board`）に触れない。
9. **画像バイトの再表示・配信エンドポイント・読み出し RPC を追加しない（B-3=3a）**。WS 通知に画像関連の新規フィールドを追加しない。
10. **新規ファイルを作らない**（`40` §5。テストファイルの扱いは §4 の所有権表に従う）。
11. 実行環境の注意: sanitized `PATH` に `dart` がないため、個別実行は `mise exec -- dart ...` が必要な場合がある。計画上の正は `mise run analyze` / `web:embed` / `web:check` / `test` / `build`。

## 9. 調査 WP・未確認・対象外

- **調査 WP は置かない**: `A-01`〜`A-08` は `40` §10.1 で解消、`A-09` は `B-4=4a` により不要、区分 B は利用者回答（B-1=1a〜B-5=5a）で解消済みで未決は 0 件。したがって「観測結果次第で後続の開始条件が変わる調査 WP」は存在せず、全 WP が確定した設計を入力に開始できる。
- **`40` §10.2 の残課題 4 点の扱い**:
  1. 実ブラウザでの `FileReader.readAsDataURL` と `<img src="data:...">` の動作 — **未確認**。`B-5=5a` により合格必須外。E1（UI 静的アサーションと HTTP 検証）が pass していれば追加観測は不要（判断条件は `40` §10.2 の 1）。必要と判断された場合は `fm-dev-tester` または `cheatsheet` による小規模観測とする。
  2. 大量添付時のブラウザメモリ（合計 12 MiB 上限・最大約 16 MiB base64） — 受容（既存の UI は `FileReader` で 4 枚・合計 12 MiB まで `dataUrl` を保持するのみで、新しい数値目標を設けない＝`30` §0）。
  3. 既存 `--verbose` 出力との関係 — `WP-1` の §9.2 #15（出力全文に base64 が含まれない検査）で確認する。
  4. `/api/chat/send` の 18 MiB 上限導入による既存利用への影響 — 受容（上限は 18 MiB で既存テスト本文は数 KiB、非回帰は `WP-4` の `mise run test` で確認＝`42_spec_verification_and_docs.md` §2.3）。
- **対象外**: `30_requirement.md` §4.2（実ブラウザ手動、画像内容に対するモデル応答の正確さ、実クラウド LLM API の課金ライブ通信、E2E 回帰の全件再実行、性能・スループット測定）。

## 10. 90_status.md への反映事項（Lv.2 leader 向けの提案・本計画書は 90 を編集しない）

1. REQ 表の WP 列を §2 の対応で埋める: `REQ-01` -> `WP-1`（+`WP-4`）、`REQ-02` -> `WP-1`（+`WP-4`）、`REQ-03` -> `WP-1`、`REQ-04` -> `WP-2`（+`WP-4`）、`REQ-05` -> `WP-3`、`REQ-06` -> `WP-3`、`REQ-07` -> `WP-1`/`WP-2`/`WP-3`/`WP-5`、`REQ-08` -> `WP-3`/`WP-4`、`REQ-09` -> `WP-5`。
2. 依頼中・予定作業の `PT-03` を完了とし、`PT-04`（独立計画レビュー、`50_review_notes.md`）へ本 `41_work_packages.md` を引き渡す。
3. `ready` 時に `env_manifest.md` を作成し、`implement` では `WP-1`〜`WP-6` を「作業 / 参照 REQ・WP / 担当役・実行参照 / 状況 / 成果・次の条件」の表へ展開する。
4. 未実施・未解決欄に、`40` §10.2 の 4 点（1 は未確認・合格必須外、2〜4 は受容または確認予定）と、実ブラウザ手動が合格必須外であることを引き継ぐ。
5. `implement` の担当役の目安: `WP-1`〜`WP-3`・`WP-5` は `fm-dev-develop`、`WP-4` は `fm-dev-tester`、`WP-6` は Lv.2 `implement` leader（証跡整理）と `fm-dev-acceptance`（独立判定）。
6. 本計画書は状態を持たない。実装状態・`Evidence`・`Acceptance` の正本は `90_status.md`、`Acceptance` の判定者は `fm-dev-acceptance` である。
7. REQ ID は本プランの `30_requirement.md` を指す。直前プランの REQ を引くときは `plan_20261215_image_input/30_requirement.md` と併記する（同一 ID の衝突回避）。
