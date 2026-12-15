# 50_review_notes.md — 独立計画レビュー所見（CLI / kanban-app 画像入力対応）

- **プラン**: `docs/plan_20261215_cli_kanban_image_input/`（区分 Full、worklog: disabled）
- **依頼ID / レビュー種別**: `PT-04` / 初回独立計画レビュー（`fm-dev-reviewer`）
- **次の作業**: `implement`（実装）へ進めるかの判定
- **進捗正本**: [90_status.md](./90_status.md)（本ファイルは 90 を編集しない。採否・進行の決定は Lv.2 plan leader が行う）

## 1. レビュー対象版と参照文書

| 区分 | 版 / パス |
| --- | --- |
| 基準ソース版（製品コード） | `73670d2d0c00c628ab368db604a152d11e1ba15c`（＋空チェンジ `318a68a742a18e039b0deb3b398ed9f4fe7facc4`） |
| 計画文書版 | 作業チェンジ `zusnnrpkoqwz`（2026-12-15 保存） |
| レビュー対象文書 | `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `41_work_packages.md`, `42_spec_cli_attachments.md`, `42_spec_kanban_http_and_bridge.md`, `42_spec_kanban_web_ui.md`, `42_spec_verification_and_docs.md` |
| サーバ側正本（無変更前提） | `docs/plan_20261215_image_input/30_requirement.md`（`REQ-01`〜`REQ-09`）、同 `42_spec_drivers_vision_and_acp_chat.md` §3・§4 |
| 参照した現行文書 | `docs/ref_cli.md`（§3.1, §2.2, §5）, `docs/ref_app.md`（§3, §4, §5）, `mise.toml` |
| 実コード確認（要点） | `cli_slash_commands.dart`, `acp_cli_runner.dart`, `kanban_server.dart`, `kanban_acp_bridge.dart`, `kanban_acp_bridge_renewal.dart`, `kanban_csrf.dart`, `kanban_workbench_ui_test.dart`, `tool/embed_web_assets.dart`, `stage3_architecture_and_purity_test.dart`, `agent_drivers.dart`, `inline_image_ingestor.dart`, `agent_acp/pubspec.yaml`, `session_rpc_handlers.dart`, `group_chat_orchestrator.dart`, `web/js/01_state_and_api.js` |

## 2. 総合判定

- **進行可能範囲**: **`ready` へ進めてよい（進行可能）**。
- **進行を妨げる所見**: **`Critical` 0 件 / `Must-fix` 0 件**。`REQ-01`〜`REQ-09` の要求・受け入れ条件・検証範囲と、`D-001`〜`D-024`・各 `42_spec_*` の設計前提・`WP-1`〜`WP-6` の分解が、実コードおよび利用者回答（B-1=1a〜B-5=5a）と一致しており、実装着手を妨げる未定義分岐・検証不能な受け入れ条件・所有権衝突は確認されなかった。
- **残る所見**: すべて `Suggest`（任意改善）5 件（`RV-001`〜`RV-005`）。いずれも現行条件に反せず、実施しなくても `implement` は開始できる。
- **未確認**: 実 daemon での E2 観測、実ブラウザでの `data:` URL 描画、`mise run` 群の実行結果は本レビューでは未実施（計画の文書と現行コードの照合に限った）。いずれも次工程の開始を妨げない（理由は §5）。

## 3. 所見一覧

| ID | レベル | 対象文書・箇所 | 要約 |
| --- | --- | --- | --- |
| RV-001 | Suggest | `41_work_packages.md` §7 / `42_spec_cli_attachments.md` §9.3 / `42_spec_kanban_http_and_bridge.md` §8.2 | E2 観測用の一時 workspace・PNG・実 daemon 起動の一時物の置き場（`.planworks/`）が手順に明記されていない |
| RV-002 | Suggest | `30_requirement.md` §3 根拠マップ、`90_status.md`、`60_review_packet.md`（予定） | 本プランの `REQ-01`〜`REQ-09` が直前プランの同 ID と衝突するため、引用時にプラン名を付ける運用を 1 行明記すると誤読を防げる |
| RV-003 | Suggest | `30_requirement.md` §2（`REQ-05` / `REQ-06` の確認方法欄）と §4.1 | §4.1 は合格必須を E1+E2+E3 とするが、`REQ-05` / `REQ-06` の確認方法欄は E1 のみ。E2 との対応は `41` §2・§7 側にしかない |
| RV-004 | Suggest | `42_spec_cli_attachments.md` §2.2 #3 と #8 | 読み取り不可の検査が 2 行（`EIO: FILE_UNREADABLE` と `EACCES: FILE_UNREADABLE`）に分かれ、実装者にどちらを使うか読み分けが要る |
| RV-005 | Suggest | `41_work_packages.md` §9（`40` §10.2 の残課題 4 点） | 残課題 2・4 を「受容」とした根拠が 1 行も添えられていない（判断自体は妥当） |

### RV-001 — E2 観測の一時物の置き場が未指定（Suggest）

- **対象版 / 対象箇所**: 計画文書作業チェンジ `zusnnrpkoqwz`、`41_work_packages.md` §7「E2 の実施ポイント」、`42_spec_cli_attachments.md` §9.3、`42_spec_kanban_http_and_bridge.md` §8.2。
- **Evidence class / Evidence**: 制約（`document-roles.md`「検証や作業のために作る一時スクリプト・中間ファイルは `.planworks/` 以下に作成し、`docs/` 以下に一時ファイルを作らない」）、計画文書（`41` §7 は「一時 workspace と PNG を用意し」とだけ記載）。
- **未実施・未解決**: E2 は一時 workspace・テスト用 PNG・daemon の `--state-root-dir` を必要とするが、その置き場と後始末の担当が `41` §7 / 各 §9.3・§8.2 に書かれていない。`docs/` 配下に置かれると文書規律に反する。
- **次の作業への影響**: 実装・検証の成否には影響しない（`WP-4` 担当 `fm-dev-tester` が判断できる）。
- **対応候補 / 解消を確認する方法**: `41` §7 に「一時物は `.planworks/` 配下に置き、`WP-4` 完了後に削除する（残す価値があるものは `docs/cheatsheet/` へ取り込む）」の 1 行を追加する。追加後の `41` §7 を通読して確認。

### RV-002 — 同一 REQ ID が直前プランと衝突（Suggest）

- **対象版 / 対象箇所**: `30_requirement.md` §3 根拠マップ行 6「直前プラン `REQ-09` の純度・ビルド・アセット同期制約」、`90_status.md` の REQ 表、将来の `60_review_packet.md`。
- **Evidence class / Evidence**: 文書（`docs/plan_20261215_image_input/30_requirement.md` も `REQ-01`〜`REQ-09` を持つ。本プランの `REQ-08` = 非回帰・純度、`REQ-09` = 現行文書更新であり、直前プランの `REQ-08` / `REQ-09` とは別内容）。
- **未実施・未解決**: 本文の引用は「直前プラン `REQ-09`」のようにプラン名が付いており誤りはないが、`90_status.md` や受け入れ引き渡し（`WP-6`）で ID だけを書くと対象が曖昧になる。
- **次の作業への影響**: なし（誤りの指摘ではなく表記上の予防）。
- **対応候補 / 解消を確認する方法**: `41` §10（90 への反映事項）に「REQ ID は本プランの `30_requirement.md` を指す。直前プランの REQ を引くときは `plan_20261215_image_input/30_requirement.md` と併記する」を 1 行加える。`WP-6` の対応一覧で ID が一意に読めることを確認。

### RV-003 — `REQ-05` / `REQ-06` と E2 の対応が 30 単体では読めない（Suggest）

- **対象版 / 対象箇所**: `30_requirement.md` §2 `REQ-05` / `REQ-06` 行の「確認方法 / 証跡区分」欄と、同 §4.1「合格に必須とする確認（B-5=5a）」の記述。
- **Evidence class / Evidence**: 合意（B-5=5a＝E1 + 実 daemon E2 + E3）、文書（`41` §2 REQ→WP 対応表と §7 は E2 を `REQ-01` / `REQ-02` / `REQ-04` の 2 観測に限定して明記）。
- **未実施・未解決**: 矛盾ではない（`REQ-05` / `REQ-06` は UI と履歴表示が対象で、E2 は CLI 1 ターンと kanban HTTP 1 リクエストのみ）。ただし 30 だけを読むと「`REQ-05` に E2 が無いのに E2 が合格必須」と読める。
- **次の作業への影響**: なし。
- **対応候補 / 解消を確認する方法**: `30` §4.1 に「E2 の対象は `REQ-01` / `REQ-02` / `REQ-04`（`41` §7 の 2 観測）。`REQ-05` / `REQ-06` は E1 で確認する」を 1 行追記する。追記後、`30` §2 と §4.1 を並べて整合を確認。

### RV-004 — 読み取り不可の検査が 2 行に分かれている（Suggest）

- **対象版 / 対象箇所**: `42_spec_cli_attachments.md` §2.2 事前検査表の #3（`lengthSync()` が `FileSystemException` → `EIO: FILE_UNREADABLE`）と #8（`openSync()` が `FileSystemException` → `EACCES: FILE_UNREADABLE`）。
- **Evidence class / Evidence**: 設計文書の記載のみ（実コード確認ではない。`FileSystemEntity.typeSync` / `lengthSync` / `openSync` は現行 `cli_slash_commands.dart` で未使用の新規呼び出し）。
- **未実施・未解決**: 同じ「読めないファイル」に対して 2 つのコード（`EIO` / `EACCES`）が定義されており、実装者が片方だけ実装する／取り違える余地がある。順序上 #8 は #2〜#7 を通過した後にしか到達せず、通常は TOCTOU のときだけ発火する。
- **次の作業への影響**: なし（`REQ-03` 条件 1 は「RPC を送らずエラー表示し添付状態を変えない」であり、コード名までは受け入れ条件に含まない＝`REQ-03` と矛盾しない）。
- **対応候補 / 解消を確認する方法**: §2.2 の表に「#3 は `lengthSync()` 段階、#8 は `openSync()` 段階の同一理由の重複検査であり、どちらも `FILE_UNREADABLE` で `REQ-03` 条件 1 を満たす」と 1 行注記するか、#3/#8 を 1 行へ統合する。`WP-1` の §9.2 ケース表で「読めないパス」のケースが 1 件でも pass すれば足りることを確認。

### RV-005 — 「受容」とした残課題の根拠が薄い（Suggest）

- **対象版 / 対象箇所**: `41_work_packages.md` §9「`40` §10.2 の残課題 4 点の扱い」の 2（大量添付時のブラウザメモリ）と 4（`/api/chat/send` の 18 MiB 上限導入による既存利用への影響）。
- **Evidence class / Evidence**: 制約（利用者からの改善要求が無いため新規の性能数値目標を新設しない＝`30` §0）、実コード（`kanban_server.dart` L979-990 の `_readJsonBody` は上限なし、上限は `POST`/`PUT`/`DELETE` の全 `/api/*` に一律適用される＝`42_spec_kanban_http_and_bridge.md` §4.2）。
- **未実施・未解決**: 「受容」の判断は妥当（新規の数値目標ではなくサーバ上限 16,777,216 文字＋JSON エンベロープ 2 MiB からの逆算であり、`30` §0 の規律に反しない）。ただし受容の根拠が 1 行も書かれておらず、受け入れ時に「なぜ測らなくてよいか」を再説明する必要がある。
- **次の作業への影響**: なし。
- **対応候補 / 解消を確認する方法**: 2 には「既存の UI は `FileReader` で 4 枚まで `dataUrl` を保持するのみで、新しい数値目標を設けない（`30` §0）」、4 には「上限は 18 MiB で既存テスト本文は数 KiB、`mise run test` で非回帰を確認（`42_spec_verification_and_docs.md` §2.3）」を添える。

## 4. 確認した根拠・整合確認（実読した箇所と一致した内容）

### 4.1 要求の十分性・一貫性（観点 1）

| 確認したこと | 根拠 |
| --- | --- |
| 元要望（カーネルの画像入力を CLI と kanban-app から使えるようにする）が `REQ-01`・`REQ-02`・`REQ-04`・`REQ-05` に割り当てられ、`10_claim.md` §1／§2 と `30` §3 根拠マップに一致 | `30_requirement.md` §3 行 1、`10_claim.md` §1 |
| 区分 B は全件解消済み（B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a）で、`30` §6.2 の採用案と `90_status.md` の未決事項表が一致。未決 0 件の主張は 20/30/40/41 の記載と矛盾しない | `30` §0・§6.2、`90_status.md` |
| `REQ-01` 条件 1〜4・`REQ-02` 条件 1〜4 は受け入れ条件が数値・キー名・キー集合レベルで検証可能（`prompt` 配列の image ブロック形、`uri`/`data:` 接頭辞を含まない、添付なし時のキー集合一致） | `30` §2、`42_spec_cli_attachments.md` §5・§6 |
| `REQ-03` の 4 条件は事前検査の拒否理由表と 1 対 1 で対応（#1〜#8）し、`REQ-03` 条件 2 の上限値は `InlineImageIngestor` 定数と一致 | `42_spec_cli_attachments.md` §2.2、実コード |
| `REQ-04` の 6 条件（`images` 受理、`message` 任意化、型検証 400、CSRF/loopback/_sendJson 維持、非回帰）は `42_spec_kanban_http_and_bridge.md` §1〜§3・§7 で実装可能な形に確定 | 同 §1〜§3、実コード |
| `REQ-05` の 6 条件（ファイル選択＋D&D、プレビュー、削除、送信成功後クリア、失敗時保持、`web:check`、`http(s)://` 禁止）は `42_spec_kanban_web_ui.md` §1〜§4 に実装手順が具体的に存在 | 同 §1〜§4 |
| `REQ-06`（履歴の `metadata.images` 表示）は B-3=3a（メタのみ・再表示しない）と整合し、`REQ-07`（非露出）・`REQ-08`（純度・ビルド・アセット同期）・`REQ-09`（現行文書）も各 42_spec の確認手順へ接続している | `30` §2、`42_spec_verification_and_docs.md` §1〜§3 |
| 対象外の列挙（`20` §4.2 の 10 項目 + §5）と `30` §5 の対象外列挙が同一（B-4=4a のカード・ボード除外、B-3=3a のバイト再表示除外を含む） | `20_app_requirement.md` §4.2、`30` §5 |
| 非機能の規律（新しい性能数値目標を新設しない）が `30` §0 に明記され、設計で導入する数値（18,874,368 バイト等）はすべてサーバ契約からの導出と明記されている | `30` §0、`40` §1.3、`42_spec_kanban_http_and_bridge.md` §4.1 |

### 4.2 設計の実現性・コード整合（観点 2）— 実コード確認 8 論点

| # | 計画の前提 | 実コードで確認した事実 | 判定 |
| --- | --- | --- | --- |
| (a) | `tryHandle` は `/` 行を先に処理し、`_botOnlyCommands` に 4 コマンドを追加しない | `cli_slash_commands.dart` L47-52 `_botOnlyCommands = {'/use','/personas','/kanban','/board'}`、L125-130 で非 Bot モード時の早期拒否。未知 `/` は fail-closed。新 4 コマンドは集合外なので両モードで到達可能 | 一致 |
| (b) | `_dispatchLine` → group なら `_dispatchGroupChatTurn`、それ以外 `session/prompt`。空行の読み飛ばしは REPL とバッチで維持 | `acp_cli_runner.dart` L937-1002（`_dispatchLine`、`tryHandle` 先行、`prompt: [{'type':'text','text': trimmed}]`）、L1004-1065（`_dispatchGroupChatTurn`、`sessionId?`/`agentHomeDir?`/`cwd`/`message`）、L831-835（REPL の `trimmed.isEmpty → continue`）、L909-934（`_loadBatchInputs`） | 一致（`/send` が必要な理由も裏付けられた） |
| (c) | `/api/chat/send`・`/api/chat/group/send` は現行 `message` 必須、`_readJsonBody` は上限なし、`_sendJson` は redactor 経由 | `kanban_server.dart` L521-536（`message.isEmpty` → `FormatException`）、L743-768（同）、L979-990（`utf8.decoder.bind().join()` + `jsonDecode`、上限なし）、L999-1010（`_sendJson` が `_bridge.redactor.redactJson(body)`）、L218-235（`FormatException` → 400、その他 → 500）、L882-928（`_sendRpcError` の既定は 400） | 一致。**413 は `FormatException` の前で捕まえる必要がある**ことも 42_spec §4.2 が正しく指定している |
| (d) | `sendChatPrompt` / `sendGroupChat` は空メッセージを `invalidParams` で拒否 | `kanban_acp_bridge.dart` L511-524（`sendChatPrompt({required String message, String? targetPersonaId, String contextId = 'chat:main', String? modelOverride, String? reasoningEffortOverride})`、空で `WireJsonRpcException(invalidParams)`）、`kanban_acp_bridge_renewal.dart` L134-147（`sendGroupChat({required String message, int maxBotTurns = 6, …})`、空で同） | 一致（`images` 引数の既定値追加で既存呼び出しは無変更） |
| (e) | CSP は `img-src 'self' data:` で不変更、`data:` URL プレビューが成立 | `kanban_csrf.dart` L44 `"img-src 'self' data:;"` | 一致。`blob:` を使わない判断も妥当 |
| (f) | `expectedWebJsFiles` は 8 ファイル固定、既存 8 ファイルへ収める | `tool/embed_web_assets.dart` L5-14（`01_state_and_api.js`…`08_ws_and_init.js` の 8 件）。`kanban_workbench_ui_test.dart` L53 に「全 10 実アセット」の記述（index.html + styles.css + 8 JS） | 一致 |
| (g) | E3-4 は engine 系 5 依存禁止、web/lib の `http(s)://` 0 件、`loopbackIPv4` 限定 | `stage3_architecture_and_purity_test.dart` L361-470: (a) `agent_workbench/pubspec.yaml` に `agent_kernel:`/`agent_domain:`/`agent_drivers:`/`agent_runtime:`/`agent_acp:` 禁止、(c) import/export グラフの追跡で同 5 パッケージ禁止、(d) `kanban_ui_*.dart` は `kanban_ui_assets.dart` 単体、`web/**` 全ファイルに `https?://` 0 件、`kanban_server.dart` に `loopbackIPv4` 有・`anyIPv4`/`0.0.0.0` 無 | 一致（`agent_workbench` に定数を import できないのでローカル定数とする 40 §4.2 の判断も必然） |
| (h) | CLI は `InlineImageIngestor.*` を直接参照でき、定数名は `maxImagesPerTurn` / `maxDecodedBytesPerImage` / `maxTotalDecodedBytesPerTurn` | `agent_drivers/lib/agent_drivers.dart` L21 `export 'src/media/inline_image_ingestor.dart';`。`inline_image_ingestor.dart` L62-67: `maxImagesPerTurn = 4` / `maxRawBase64CharsPerImage = 7340032` / `maxCleanBase64CharsPerImage = 6990508` / `maxTotalCleanBase64CharsPerTurn = 16777216` / `maxDecodedBytesPerImage = 5242880` / `maxTotalDecodedBytesPerTurn = 12582912`。`agent_acp/pubspec.yaml` は `agent_drivers` / `agent_kernel` に依存済み（新規依存なし） | 一致（`40` §4.2 の表と全数値が完全一致） |

### 4.3 追加で確認した重要ポイント

| 確認したこと | 根拠 |
| --- | --- |
| `REQ-02` 条件 2（group の画像のみターン）が成立する：`message: ''` + `images` は受理される | `group_chat_orchestrator.dart` L263-268 `if (cleanUserText.isEmpty && rawImages.isEmpty) → EINVAL/EMPTY_MESSAGE`。`42_spec_cli_attachments.md` §6 の主張と一致 |
| daemon 側のサーバ受入判定（テキストも画像も 0 件で `-32602`） | `session_rpc_handlers.dart` L399-401 `if (userInput.isEmpty && rawImageBlocks.isEmpty)` |
| E2（API キー未設定でも成立）の根拠：`ingestBatch`（Blob 保存）と履歴追記が LLM 呼出より前に完了する | `session_rpc_handlers.dart` L656-663（`ingestBatch`）→ L710-727（タイムライン追記 → `runTurn`）。`41` §7 の根拠は妥当 |
| Web UI の `data:` URL プレビューが既存流儀と一致（新規仕組みを導入しない） | `web/js/01_state_and_api.js` L451-455 `renderAvatarInto()` が `^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$/i` を検証して `img.src` に代入。`42_spec_kanban_web_ui.md` §3 の引用と一致 |
| HTML のインラインイベント禁止・`innerHTML` 禁止の制約を設計が満たしている | `kanban_workbench_ui_test.dart` L116 の禁止パターン（`innerHTML`/`outerHTML`/`insertAdjacentHTML`/`DOMParser`）と L53（`https?://`・`xmlns=`・`on*=` 0 件）。`42_spec_kanban_web_ui.md` §1.2 は `addEventListener` のみ、§3 は `createElement`/`textContent` のみ |
| `mise.toml` に `analyze` / `web:embed` / `web:check` / `test` / `build` が存在し、`42_spec_verification_and_docs.md` §2.1 の 6 項目と一致（`build` は 3 `.exe` を生成、`test` は 7 パッケージ） | `mise.toml` L13-16 / L18 / L27 / L82-90 |
| `docs/ref_cli.md` の更新先（§3.1、新設 §3.7、§2.2、§5）と `docs/ref_app.md` の更新先（§3、§4 エンドポイント表、§4 セキュリティ境界、§5）が実在する（リンク切れなし） | `docs/ref_cli.md` の見出し（§1〜§5、§3.6 まで既存なので §3.7 は新設）、`docs/ref_app.md` の見出し（§3・§4 主なエンドポイント・§5） |
| `_readJsonBody` の 18 MiB 上限は全変更系 `/api/*` に一律適用されるが、既存テスト本文は数 KiB で非回帰。`413` は `FormatException` の前で捕まえ、`persistentConnection = false` を設定する手順まで `42` §4.2 に明記 | `kanban_server.dart` L198-202（`POST`/`PUT`/`DELETE` で共通）、`42_spec_kanban_http_and_bridge.md` §4.2 |

### 4.4 WP 分解・依存・統合（観点 3）

- `REQ-01`〜`REQ-09` すべてが少なくとも 1 つの WP でカバーされ、対応の無い REQ は 0 件（`41` §2）。
- `WP-1`（CLI）・`WP-2`（HTTP/bridge）・`WP-3`（Web UI）の編集ファイルは `41` §4 の所有権表で重複 0 件、`WP-3` の §7.2 HTTP 検証のみ `WP-2` 完了後に実施する分岐が明示され、依存 DAG（§3・§6）と一致する。
- 共有 IF（画像要素の Wire 形＝`40` §4.1、上限定数の参照方法＝`40` §4.2）は WP-1〜WP-3 の共通 IF として設計で確定済みで、かつ実コードの定数値と一致することを本レビューで確認した（§4.2 (h)）。
- 各 WP の完了条件は `30` の確認方法（E1/E2/E3）と 42_spec のケース番号（§9.1 9 件・§9.2 15 件、§8.1 13 件、§7.1 9 件・§7.2 3 点）へ対応している。
- `WP-6` が Acceptance 判定を行わず `fm-dev-acceptance` へ引き渡す構造になっており、`90` の更新権限（Lv.2 leader）とも矛盾しない。

### 4.5 検証範囲・制約・純度（観点 4・5）

- `30` §4.1 の合格必須（E1 + 実 daemon E2 + E3）と §4.2 の対象外（実ブラウザ手動・画像内容の正確さ・課金ライブ通信・E2E 全件再実行・性能測定）、E4 不使用、EX へ読み換えない扱いが、`40` §9 以降・各 42_spec の確認手順・`41` §7 と一致する。
- 実ブラウザ手動を「合格必須外（実施すれば記録、未実施でも合格条件にしない）」とする扱いが `30` / `20` §5 / `42_spec_verification_and_docs.md` §5 / `41` §7 の 4 箇所で同一。
- 制約の遵守：daemon/kernel/drivers/runtime・`agent_acp/lib/src/server/**` 無変更（`30` §5、`41` §8.2）、新規依存なし（`41` §8.1、`agent_workbench` の pubspec 無変更は E3-4 (a) と整合）、`kanban_csrf.dart` の CSP 不変更（`41` §8.3、`kanban_csrf.dart` L44 と一致）、web 資産の `http(s)://` 禁止（E3-4 (d) の実検査と一致）、`loopbackIPv4` 限定（E3-4 (d) 末尾の検査と一致）、新規性能数値目標なし（`30` §0、`40` §1.3、`41` §8.7）。
- 文書の役割遵守（観点 6）：`10` は当初の要望・課題・仮説のみ（§1〜§7 の見出しを確認）、`20` は現在の利用場面・範囲・対象外、`30` は REQ・受入条件・検証範囲・適用制約、`40` は全体設計と D-ID の定義・42_spec へのマップ、`41` は WP と依存・所有権・手順、`50` は本レビュー所見。要求・設計の重複転載は「正本参照」で抑えられている。

## 5. 未確認・残る不確実性（実装時に確認すべきこと）

| # | 未確認の事実 | 次の作業への影響 | 確認方法 / 扱い |
| --- | --- | --- | --- |
| U-1 | 実 daemon での E2 観測（Blob 生成、`.agent_os/media/<encodedContextId>/<sha256>.<ext>`、`_fm_agent_os/chat_history` の `metadata.images`、履歴応答の base64 非搭載）は本レビューでは未実施 | 実装の完了判定に必要 | `WP-4`（`fm-dev-tester`）の §7 の 2 観測で確認。計画上の根拠（`ingestBatch` → 履歴追記 → `runTurn` の順序）は本レビューで実コード確認済み（§4.3） |
| U-2 | 実ブラウザでの `FileReader.readAsDataURL` と `<img src="data:...">` 描画、D&D の実挙動 | なし（B-5=5a で合格必須外） | 実施すれば記録。未確認のままでも合格条件にしない（EX 扱いにもしない） |
| U-3 | `mise run analyze` / `web:embed` / `web:check` / `test` / `build` の実行結果 | 実装完了判定に必要 | `mise.toml` L13-94 にタスク実在を確認済み。実行結果は `WP-3` / `WP-4` で取得する |
| U-4 | `_dispatchLine` を `_dispatchTurn` へ分離したリファクタが既存 CLI テスト全件を pass させること（既存テストが CLI の内部構造に依存していないか） | `WP-1` の完了条件 | `WP-1` の完了条件が「`packages/agent_acp/test` 全件 0 fail / 0 skip」であるため、そこで検出できる。設計も `42_spec_cli_attachments.md` §4.2 で「シグネチャ・描画・`turnActive`・mid-turn ハンドラ・戻り値の意味は現行のまま」と明記 |
| U-5 | 既存 UI テストのその他の固定アサーション（CSS 文字列・`id` 参照）が添付バー追加で壊れないこと | `WP-3` の完了条件 | 42_spec §1.2・§3 が既知のアサーション（`grid-template-columns: repeat(3` の否定、`flex-wrap: nowrap`、既存 id 不変更）を列挙済み。残りは `WP-3` の UI テスト実行で検出 |
| U-6 | `18,874,368` バイト上限導入後の `/api/*` 全体（カード・ボード経路を含む）の非回帰 | `REQ-04` 条件 6 / `REQ-08` | 41 §9-4 で「受容、非回帰は `mise run test` で確認」と記録済み（RV-005 の根拠補強を推奨） |
| U-7 | 実装ファイル数・行数の見積りと `mise run build` の 3 `.exe` 再生成 | なし | `WP-4` の §2.1 6 コマンドで確認 |

## 6. leader への返却サマリ

```text
対象版 / REQ・WP:
  計画文書作業チェンジ zusnnrpkoqwz（基準ソース版 73670d2d0c00c628ab368db604a152d11e1ba15c）
  REQ-01〜REQ-09 / WP-1〜WP-6 / D-001〜D-024 / 42_spec 4 文書
成果・変更:
  50_review_notes.md（本レビュー所見）を IPC doc_chunk 3 件で返却（explorer のため leader が保存）
Evidence class / Evidence:
  E3（文書・コード照合）: 上記 §4 の実コード参照（cli_slash_commands.dart L47-52/L125-130、
    acp_cli_runner.dart L937-1065/L831-835/L909-934、kanban_server.dart L521-536/L743-768/L979-990/L999-1010/L882-928、
    kanban_acp_bridge.dart L511-524、kanban_acp_bridge_renewal.dart L134-147、kanban_csrf.dart L44、
    embed_web_assets.dart L5-14、stage3_architecture_and_purity_test.dart L361-506、
    agent_drivers.dart L21、inline_image_ingestor.dart L62-67、agent_acp/pubspec.yaml、
    session_rpc_handlers.dart L399-401/L656-727、group_chat_orchestrator.dart L263-268、
    01_state_and_api.js L451-455、kanban_workbench_ui_test.dart L53/L116、mise.toml L13-94）
指摘レベル:
  Critical 0 / Must-fix 0 / Suggest 5（RV-001〜RV-005）
未実施・未解決事項:
  E2 実 daemon 観測、実ブラウザ確認（合格必須外）、mise run 群の実行は本レビューでは未実施（§5 U-1〜U-7）
Acceptance:  # 本レビューでは判定しない（fm-dev-acceptance の担当）
  該当なし
再計画案: 該当なし
```

- **進行可能範囲**: `ready` へ進めてよい。`Critical` / `Must-fix` は 0 件で、解消を待つ項目はない。
- **解消すべき点**: なし（進行条件を満たしている）。
- **任意改善（`Suggest`、見送り可）**: RV-001（E2 一時物の `.planworks/` 置き場の明記）、RV-002（直前プランと衝突する REQ ID の引用運用）、RV-003（E2 対象 REQ を `30` §4.1 へ 1 行）、RV-004（§2.2 #3/#8 の `FILE_UNREADABLE` 重複の注記）、RV-005（「受容」の根拠 1 行）。
- **未確認**: §5 U-1〜U-7。いずれも `WP-4` / `WP-1` / `WP-3` の完了条件で検出されるもので、`implement` 開始を妨げない。
- **参考（良い点）**: `42_spec_kanban_http_and_bridge.md` §4.2 が「413 の例外を `FormatException` の前で捕まえる」という既存 400 ハンドラ（`kanban_server.dart` L218-235）との干渉を先回りして解消していること、および `40` §4.2 の上限定数表が実コードの値と全数一致していることは、実装者が追加の確認をせずに着手できる状態を示している。

## 7. 履歴

| 日付 | 種別 | 内容 |
| --- | --- | --- |
| 2026-12-15 | 初回レビュー（PT-04） | `fm-dev-reviewer` による独立計画レビュー。総合判定: 進行可能（`ready` へ進めてよい）。`Critical` 0 / `Must-fix` 0 / `Suggest` 5（RV-001〜RV-005）。実コード確認 8 論点（CLI スラッシュコマンド、`acp_cli_runner` の分岐と空行読み飛ばし、`kanban_server` の 2 ルートと `_readJsonBody`/`_sendJson`、bridge 2 メソッドの署名、CSP、`expectedWebJsFiles` 8 件、E3-4 の検査内容、`agent_drivers` の export と `InlineImageIngestor` 定数値）を実施し、すべて計画の前提と一致した |
| 2026-12-15 | 履歴注記（プロセス） | 前回の `PT-04` 試行は読み込み過多により `MAX_STEPS_EXCEEDED` で成果未返却となった。本ファイルは、スキル・共通参照・30/40/41 の全文確認と、42_spec 4 文書・実コードの要点確認へ範囲を絞った再試行の成果である（計画文書の品質評価とは別のプロセス記録） |

## 8. leader 対応記録（Lv.2 plan leader）

| 所見 | レベル | leader 対応 | 反映先 / 根拠 |
| --- | --- | --- | --- |
| RV-001 | Suggest | **採用**（E2 一時物の置き場を `.planworks/` と明記する 1 行を追加） | `41_work_packages.md` §7、`42_spec_cli_attachments.md` §9.3、`42_spec_kanban_http_and_bridge.md` §8.2（意味変更なしの明確化） |
| RV-002 | Suggest | **採用**（REQ ID 引用時にプラン名を併記する運用を 1 行追加） | `41_work_packages.md` §10（意味変更なしの明確化） |
| RV-003 | Suggest | **採用**（E2 対象 REQ を `30` §4.1 へ 1 行追記） | `30_requirement.md` §4.1（`41` §2・§7 と同義の明文化） |
| RV-004 | Suggest | **採用**（`FILE_UNREADABLE` の重複検査である旨を 1 行注記） | `42_spec_cli_attachments.md` §2.2（実装判断を単純化） |
| RV-005 | Suggest | **採用**（「受容」2 件の根拠を 1 行ずつ補記） | `41_work_packages.md` §9（`30` §0 と `42_spec_verification_and_docs.md` §2.3 を参照） |

- `Critical` / `Must-fix` は 0 件のため、専門役への差し戻し・再レビューは行わない（上記 5 件はいずれも意味変更を伴わない明確化であり、要求・範囲・検証範囲は不変）。
- 判定は `ready`（`90_status.md` の工程結果へ記録）。

---

- **本ファイルは所見記録であり、要求・設計・計画本文を書き換えない**。採否・対応担当・進行の決定は Lv.2 plan leader が行い、結果は `90_status.md` へ記録する。
- `Acceptance` 判定およびその転記は本レビューの範囲外（判定は `fm-dev-acceptance`、転記は Lv.2 implement leader）。
