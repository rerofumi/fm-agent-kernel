# 42_spec_verification_and_docs.md — 非露出・純度・ビルドの確認手順と現行文書の更新

- **親設計書**: [40_specification.md](./40_specification.md)（[D-017], [D-024]）
- **対象 REQ**: `REQ-07`, `REQ-08`, `REQ-09`
- **関連**: `42_spec_cli_attachments.md` §9、`42_spec_kanban_http_and_bridge.md` §8、`42_spec_kanban_web_ui.md` §7

---

## 1. `REQ-07`（base64・秘密情報の非露出とセキュリティ境界）の確認手順

| 受入条件 | 確認方法 | 証跡 |
| --- | --- | --- |
| 1. CLI 出力（`--verbose` 含む）に base64 がない | `42_spec_cli_attachments.md` §9.2 #15 の自動テストで、画像付き送信の stdout + stderr 全体を文字列検索し、送信した base64 が 1 文字も含まれないことを検証。`/attachments` 出力にバイト数以外のデータがないことも検証 | E1 |
| 2. HTTP 応答・WS 通知・エラー文字列に base64 がない | `42_spec_kanban_http_and_bridge.md` §8.1 #1（`/api/chat/send` 応答全体に base64 なし）と §8.2（履歴応答に base64 なし）。WS 通知は既存の「シークレット非露出」テスト（`kanban_workbench_server_test.dart` の `<REDACTED>` 検査）がそのまま pass することで確認 | E1 |
| 3. 新規経路は `SecretRedactor` 経路を通る | コード照合: `kanban_server.dart` の `_sendJson` が `_bridge.redactor.redactJson(body)` を通すことと、今回追加したルートが必ず `_sendJson` を返すことを目視確認。`_sendJson` の変更行が 0 行であることを差分で確認 | E3 |
| 4. 新規依存・外部通信・engine 系依存の追加なし | `REQ-08` の E3-4（`agent_workbench` の engine 依存 0、import グラフ検査）と `git diff --stat` による `pubspec.yaml` / `pubspec.lock` 無変更の確認 | E3 |
| 5. 配信エンドポイント・読み出し RPC・ローカルファイル読み取りの新経路なし | コード照合: `kanban_server.dart` の新規ルートが 0（既存 2 ルートの引数追加のみ）、`/api/chat/history` の応答形不変、`agent_workbench` で `.agent_os/media` / `stateRootDir` を参照していないこと | E3 |

補足: 本設計は**リクエスト側の画像 base64 を redactor に通さない**（通すと画像が壊れる）。非露出の対象は出力・応答側であり、これは `_sendJson` と `_emitEvent` の既存経路で担保される。

## 2. `REQ-08`（非回帰・純度・ビルド・アセット同期）の確認手順

### 2.1 実行コマンドと期待結果

| # | コマンド | 期待結果 |
| --- | --- | --- |
| 1 | `mise run web:embed` | `lib/src/kanban_ui_assets.dart` が再生成される（LF のみ、手編集なし） |
| 2 | `mise run analyze` | 7 パッケージ `0 issues` |
| 3 | `mise run web:check` | 成功（`web/**` と生成物が一致） |
| 4 | `mise run test` | 7 パッケージ全体で `0 fail / 0 skip` |
| 5 | `mise run build` | `build/agent_os_daemon.exe` / `build/acp_cli_client.exe` / `build/acp_kanban_app.exe` が再生成される |
| 6 | クリーン `PATH` での 3 `.exe` 起動 | `stage3_architecture_and_purity_test.dart` の「dart/mise を PATH から除外した起動」テストが pass（`--help` 応答等を確認する既存アサーション） |

### 2.2 E3-1〜E3-5 の確認（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`）

- このテストファイルは**無変更で pass** することが条件。本設計が壊し得るアサーションは次の 4 点なので、実装時はこれらを意識する:
  1. `agent_workbench` の `pubspec.yaml` に `agent_kernel:` / `agent_domain:` / `agent_drivers:` / `agent_runtime:` / `agent_acp:` を書かない（E3-4 (a)）。
  2. `web/**` の**全ファイル**（コメント含む）と `kanban_ui_assets.dart` に正規表現 `https?://` を書かない（E3-4 (d)）。コメントに参考 URL を書かないこと。
  3. `kanban_server.dart` に文字列 `anyIPv4` と `0.0.0.0` を書かない（E3-4 (d) 末尾の検査）。`InternetAddress.loopbackIPv4` は現行のまま。
  4. `lib/src/kanban_ui_*.dart` は `kanban_ui_assets.dart` 単体のまま（新規生成物を増やさない）。
- E3-3（daemon/engine 経路の stdout 直接参照 0 件）: CLI 側の追加は `out`（`StringSink`）への出力のみで、`print` / `stdout` を新規に使わない。
- E3-5（3 バイナリのバックドアフラグ 0 件）: フラグ名に `allow_private_ip` / `no_ssrf` / `crash_inject` 等のパターンを含めない。

### 2.3 非回帰の確認

- 添付なしの既存 CLI 操作と既存 kanban 操作の既存テスト全件が pass する（`mise run test` に含まれる）。
- 特に注視する既存アサーション: `expectedWebJsFiles` の 8 件リスト、`kanban_csrf.dart` の CSP 文字列（`default-src 'self'` / `connect-src 'self' ws://127.0.0.1:<port>`）、`/help` 出力の `contains`、`kanban_workbench_server_test.dart` の CSRF/Origin 403 検査、`kanban_renewal_server_api_test.dart` の 400/403/404/409 写像。
- `_readJsonBody` の限定により既存テストの本文が失敗し得ないことを、`mise run test` の全件実行で確認する。

## 3. `REQ-09`（現行文書の更新）— [D-024]

確認済み実装に合わせ、**実装確定後に**次の節を更新する（設計時点の予定であり、実装と食い違ったら実装に合わせる）。

### 3.1 `docs/ref_cli.md`

| 位置 | 追記・変更内容 |
| --- | --- |
| §3.1（モード別の利用可否） | 画像添付コマンド `/attach` / `/attachments` / `/detach` / `/send` は **モード専用ではなく両モードで利用可能**であり、未知 `/` コマンドの Fail-Closed 規則の例外ではない旨を 1 行追記（`_botOnlyCommands` に含めない） |
| **新設 §3.7「画像添付コマンド」** | 表で 4 コマンド（`/attach <path>` / `/attachments` / `/detach [index]` / `/send`）、引数解析規則（空白を分割しない・前後の引用符 1 対を剥がす・バックスラッシュはエスケープ解釈しない・相対パスはプロセス CWD 基準）、上限（1〜4 枚、5 MiB/枚、12 MiB/ターン — 正本は daemon の `InlineImageIngestor`）、画像のみターンは `/send` で空行の読み飛ばしは従来どおり、送信成功でクリア・失敗時は保持、事前検査のエラー一覧（`MISSING_PATH` / `FILE_NOT_FOUND` / `IMAGE_TOO_LARGE` / `TOO_MANY_IMAGES` / `INVALID_IMAGE_FORMAT` / `TURN_IMAGE_BYTES_EXCEEDED` / `EMPTY_FILE` / `NO_ATTACHMENTS` / `INVALID_INDEX` / `ATTACHMENT_CHANGED`）、サーバ拒否（`-32602` / `-32000`）は既存形式で表示、出力に base64 は含まれない |
| §2.2（バッチ・出力・承認制御オプション） | `--batch-file` / `--batch-commands` で `/attach` と `/send` を 1 行ずつ書ける例を 2 行程度追加 |
| §5（運用上の前提・注意事項） | 添付画像のバイトは CLI 出力（`--verbose` 含む）に一切出ないことを 1 行追記 |

### 3.2 `docs/ref_app.md`

| 位置 | 追記・変更内容 |
| --- | --- |
| §3 中央ペイン（シングル／グループチャット） | 画像添付の操作（ファイル選択ボタン + ドラッグ＆ドロップ）、4 枚上限・超過時の拒否理由表示、1 枚 5 MiB・合計 12 MiB 上限、送信前のサムネイルプレビュー（`data:` URL、CSP `img-src 'self' data:` の範囲内で CSP は不変更）、削除ボタン、ファイル名・サイズ表示、送信成功後のクリアと失敗時の保持、本文空でも画像があれば送信可能、履歴では `metadata.images` によるメタ（枚数・MIME・寸法・バイト数）のチップ表示のみで画像バイトは再表示しないこと |
| §4 主なエンドポイント表（ワークスペース・チャット (POST) 行） | `/api/chat/send` と `/api/chat/group/send` が任意の `images`（`{mimeType, data}` の Map 配列、`data` は `data:` 接頭辞なしの生 base64）を受理し、`message` は任意（両方空なら 400）、`images` が配列でない・要素が Map でない・`mimeType`/`data` が文字列でない場合は 400 を返して daemon へ送らないこと |
| §4 セキュリティ境界 | `/api/*` の変更系リクエスト本文に上限（18,874,368 バイト = 18 MiB、daemon の 1 ターン 12 MiB / base64 16,777,216 文字に JSON エンベロープ余裕 2 MiB を加えた値）を設け、超過は HTTP 413 で拒否することを追記 |
| §5（Web UI アセット） | 「全 10 ファイル」の記述は不変（JS ファイルを増やさないため）。`mise run web:embed` / `web:check` の手順も不変 |

- `docs/ref_kernel.md` と `docs/cheatsheet/acp_protocol.md` はサーバ側（daemon）契約の記述であり、本プランでは **daemon 側の変更が無い**ため更新対象にしない（`REQ-09` の対象は `ref_cli.md` / `ref_app.md`）。
- 更新は実装完了後（受け入れ前）に行い、E3 の「文書と実装の照合」で確認する。

## 4. 検証の実行順序（作業手順の目安）

1. CLI 実装 → `packages/agent_acp` のテスト実行（新規 E1 + 既存 CLI テスト全件）。
2. kanban HTTP / bridge 実装 → `packages/agent_workbench` のサーバ系テスト実行。
3. Web UI 実装 → `mise run web:embed` → `mise run web:check` → UI テスト実行。
4. `mise run analyze` → `mise run test`（全 7 パッケージ）→ `mise run build`。
5. E2: 実 daemon に対する画像付き 1 ターン観測（CLI `REQ-01`/`REQ-02`、kanban `REQ-04`）。
6. `docs/ref_cli.md` / `docs/ref_app.md` 更新 → E3 の文書照合（`REQ-09`）。
7. 独立 `fm-dev-acceptance` の判定へ。

## 5. 対象外と未確認（再掲）

- 実ブラウザ手動操作の確認は `B-5=5a` により合格必須に含めない（実施すれば記録）。
- E2E 全件の再実行、性能・スループット測定は対象外。
- 未確認事項: `data:` URL によるサムネイル表示の実ブラウザ目視（静的アサーション、HTTP 検証、および既存 `renderAvatarInto` と同じ方式を使うという根拠により、E1 で確認可能な範囲は閉じていると判断）。実ブラウザ確認が必要と判断された場合は `fm-dev-tester` に依頼する。
