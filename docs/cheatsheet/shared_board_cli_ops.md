# 共有テキストボード CLI 運用境界・直列化・監査限界チートシート

- **確認日**: `2026-12-12`
- **対象版**: Git `HEAD` `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` + CLI マルチペルソナ Bot モード実装（`WP-1`〜`WP-4` 反映済み）
- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj 0.47.1`
- **実コード根拠**:
  - `packages/agent_runtime/lib/src/shared_board/shared_board_coordinator.dart`（`SharedBoardCoordinatorRegistry`, `SharedBoardCoordinator._boardMutex`, `_mutateBoard`）
  - `packages/agent_drivers/lib/src/shared_board/shared_board_store.dart`（`SharedBoardStore.encode`, `decode`, `save`, `load`, `_redactAndNormalize`）
  - `packages/agent_acp/lib/src/server/shared_board_rpc_handlers.dart`（`SharedBoardRpcHandlers`）
  - `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`（`CliKanbanAndBoardCommands.handleBoard`）
  - `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`（`CliSessionRenderer.handleSharedBoardEvent`）

---

## 1. 単一 daemon 内直列化と永続化・改行正規化仕様

### 1.1 Level 1 `AsyncMutex` 直列化（単一 `agent_os_daemon` プロセス内）

- `SharedBoardCoordinatorRegistry` は正規化された Bot Home パス（Windows では小文字化）ごとに単一の `SharedBoardCoordinator` インスタンスを保持する。
- `SharedBoardCoordinator` は `final AsyncMutex _boardMutex = AsyncMutex();` を持ち、`listBoards`, `getBoard`, `_mutateBoard`, `setActiveBoard`, `deleteBoard` の全ファイル読み書きを `_boardMutex.synchronized(...)` 内で直列化する（`WorkspaceTaskLedger._cardMutex` とは独立）。
- 永続化完了後に `_boardMutex` を解放してから `SharedBoardEvent`（`_fm_agent_os/shared_board_event`）を配信する（persistence-before-notification）。
- 単一 `agent_os_daemon` プロセスに対して複数の連続 `append` を実行した場合、読み出し → 連結 → 保存が `_boardMutex` で直列化されるため欠落しない。

### 1.2 ストレージ形式・自動改行・LF 正規化・秘密マスク

- 保存先: `<botHome>/shared_boards/<boardId>.md`（YAML Frontmatter + Markdown 本文）および `<botHome>/shared_boards/_active.json`。
- `SharedBoardStore.save` は `SecretRedactor` による秘密マスクと `YamlFrontmatterParser.stripBomAndNormalizeNewlines` による BOM 除去・LF 正規化を行った上で、`AtomicFileWriter.writeStringAtomic` で一時ファイル経由のアトミック置換を行う。
- `SharedBoardCoordinator._mutateBoard` の `mode: 'append'` における連結規則:
  - 既存本文が空 (`prevBody.isEmpty`) → `nextBody = addition`
  - 追記テキストが空 (`addition.isEmpty`) → `nextBody = prevBody`（本文不変）
  - 既存本文末尾が `\n` (`prevBody.endsWith('\n')`) → `nextBody = '$prevBody$addition'`
  - 既存本文末尾が `\n` 以外 → `nextBody = '$prevBody\n$addition'`（`\n` を 1 つ自動挿入）
- `boardId` 省略時の解決順: 現在のアクティブボード → アクティブボード不在時は `'default_notes'`（`SharedBoardCoordinator.defaultBoardId`）。
- CLI 側（`CliKanbanAndBoardCommands._handleBoardAppend`）は入力ファイルを `Utf8Decoder(allowMalformed: false)` で厳格読込し、追記テキストに対する勝手な `trim()` 加工は行わない。

---

## 2. 別プロセス daemon 間の構造リスクと運用前提（非サポート境界）

- **OS レベルのプロセス間ファイルロックは存在しない**: `SharedBoardCoordinator._boardMutex` は単一の `agent_os_daemon` プロセス内メモリでのみ有効である。`SharedBoardStore` はファイル単位の `AtomicFileWriter.writeStringAtomic` を行うが、別プロセスの `agent_os_daemon` 間で読み出し〜更新〜保存（read-modify-write）を排他する OS ファイルロックは実装していない。
- **last-write-wins の構造リスク**: 同一の Bot Home に対して複数の `agent_os_daemon`（例: 複数の `acp_cli_client`, `acp_kanban_app`, 外部 ACP クライアント）を同時に起動し同時書き込みを行った場合、後勝ち（last-write-wins）による追記ロストや `_active.json` の競合が発生し得る構造である。
- **複数 daemon 同時書き込みの再現試験は未実施**: 本リポジトリでは複数 daemon プロセス間での同時書き込み再現試験を実施しておらず、同一 Bot Home に対する複数 `agent_os_daemon` 同時起動は **整合性保証およびサポートの対象外** とする。
- **運用前提**: 同一 Bot Home に対して同時に稼働させる `agent_os_daemon` は常に 1 プロセスのみに限定すること。

---

## 3. CLI 側の安全設計境界（D-2 / D-3）と監査限界

### 3.1 安全既定値と `created` 明示

- サーバー RPC（`SharedBoardRpcHandlers.onSharedBoardSave`）自体の既定値は Web ワークベンチ互換のため `mode: 'overwrite'`, `setActive: true` であるが、CLI の `/board append` は常に **`mode: 'append'`, `setActive: false`**（`--set-active` 明示時のみ `true`）を明示送信する。
- 応答にはサーバーが返す `created`（新規作成時 `true`、既存ボード追記時 `false`）と解決済み `boardId` を明示出力する。

### 3.2 D-2: 送信後 timeout 時の自動再試行禁止

- `/board append ... --timeout-ms <ms>`（および汎用 `/rpc ... --timeout-ms <ms>`）で `TimeoutException` が発生した場合、サーバー側で追記が既に適用されている可能性があるため、CLI は **`TIMEOUT: UNKNOWN_OUTCOME`**（`failed: true`）を返して即終了し、**自動再試行を一切行わない**（送信フレーム数は厳密に `1` 回）。

### 3.3 D-3: 本文（`contentMarkdown`）非露出の責務分離と `/board read` 露出注意

- サーバーの RPC 応答（`shared_board_save`, `shared_board_set_active`）および通知（`_fm_agent_os/shared_board_event`）は Web ワークベンチとの互換維持のため `board` オブジェクト内に `contentMarkdown` を含む。
- **CLI 側の責務分離**:
  - `/board append` 正常応答・`/board active` 応答・あらゆるエラー出力（不正 UTF-8 含む）・`CliSessionRenderer.handleSharedBoardEvent` では `board['contentMarkdown']` を一切参照・出力せず、メタデータと `board['charCount']` のみを使用する。
  - **例外は明示的な `/board read [boardId] [--raw]` のみ** であり、`/board read` はボード本文をそのまま標準出力へ書き出す。秘匿したい本文を CI ログや共有端末ログに残したくない場合はリダイレクト先・ログ収集の取り扱いに注意すること。

### 3.4 `actorType` / `actorId` の `human/human` 固定による監査限界

- `SharedBoardRpcHandlers`（`onSharedBoardSave`, `onSharedBoardSetActive`, `onSharedBoardDelete`）は CLI や Web UI からの呼び出しに対し `actorType: 'human'`, `actorId: 'human'` を固定値で記録する。
- この値は実行ユーザー本人の認証・識別を証明するものではないため、**監査証跡や本人確認の用途には使用できない**。

---

## 4. ローカル検証コマンドと確認対象

単一 daemon 内での共有ボード CLI ラウンドトリップ・直列化・D-2/D-3 境界は以下の自動テストで検証対象としている（全体回帰・実機観測は `mise run check` および `WP-6` で実行）。

```powershell
# 共有ボード＆カンバン CLI 統合テスト（インメモリ AcpServer + 遅延モック JsonRpcPeer）
mise exec -- dart test packages/agent_acp/test/cli_kanban_and_shared_board_test.dart

# 共有ボード永続化・コーディネータ単体テスト
mise exec -- dart test packages/agent_runtime/test/kanban_ledger_shared_board_and_growth_status_test.dart
```

- **確認対象**:
  - `list -> append --file (created=true, setActive=false) -> read --raw -> append --file (created=false, 自動改行) -> 空ファイル append -> 同一 daemon 内連続 append` の欠落ゼロ・完全一致。
  - ユニーク秘密マーカー含有ファイルでの `/board append` / `/board active` / `shared_board_event` における本文出現 `0` 回（D-3）。
  - 非存在 ID（`ENOENT`）・不正 ID（`EINVAL`）・不在ファイル・不正 UTF-8 での `failed: true` と `--fail-on-error` / `--fail-fast` 終了コード `1` 連携。
  - 応答遅延モックに対する `/board append --timeout-ms` での `TIMEOUT: UNKNOWN_OUTCOME` かつ送信リクエスト数厳密 `1` 回（D-2）。

---

## 5. 未確認事項・再確認トリガー

- **未確認事項**:
  - 同一 Bot Home に対する複数 `agent_os_daemon` プロセスからの同時書き込み再現試験（非サポート運用前提のため未実施）。
  - 認証ベースの実行者識別・監査証明（スコープ外）。
- **再確認トリガー**:
  - `SharedBoardCoordinator` / `SharedBoardStore` にプロセス間ファイルロックや単一 daemon 化を導入した場合。
  - `SharedBoardRpcHandlers` の `actorType` / `actorId` 解決仕様や `shared_board_save` のスキーマを変更した場合。
  - `/board` サブコマンドに本文抑止オプションや新規書き込みモードを追加した場合。
