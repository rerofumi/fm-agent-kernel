# 元要望・議論決定メモ（00_memo.md）— `plan_20261212_cli_multi_persona_mode`

## 1. 背景と問題意識

- 対象は `acp_cli_client`（`packages/agent_acp/lib/src/cli/`、ビルド成果物 `build/acp_cli_client.exe`）。
- きっかけとして共有テキストボード CLI 改良の検討議事録（外部参照: `e:\ao_bots\shared_boards\board_1796819202009.md`, 2026-12-09）が提示されたが、そもそも `acp_cli_client` はテスト用インタフェース／デモ CLI であり、現行実装を `agent_os_daemon`（48 RPC・7 非同期通知）と照合すると以下のギャップ・課題が存在する：
  1. **モード概念の不在と機能カバー不足**:
     - daemon 側は Mode A（単体エージェント）と Mode B/C（Bot Home を持つマルチペルソナ／代表 Bot 運用）に明確に分かれているにもかかわらず、CLI は旧世代の単一セッション＋`/stack` 前提のまま止まっている。
     - カンバンタスク操作（`board_*` 9 RPC）、共有テキストボード操作（`shared_board_*` 5 RPC）、グループチャット（`chat_history`, `group_chat_send`, `group_chat_cancel`）、ペルソナ管理（`persona_*`）、ワークスペース切替（`workspace_*`）が CLI から一切操作できない。
     - 非同期通知も `session/update`, `permission_cancelled`, `growth_event` の 3 種しか処理しておらず、`board_event`, `shared_board_event`, `chat_event`, `persona_event` 等が無言で破棄されるため、カンバンの自動ディスパッチやグループチャット進行を CLI で観測できない。
  2. **Bot Home 自動検出の欠落**:
     - `acp_kanban_app` 側には `PATCH-02`（`KanbanCliRunner.isBotHomeDirectory` / `resolveWorkspacePaths`）で `--bot-home` 未指定時の Bot Home 自動検出（`.jj` + `SOUL.md` / `profile.yaml`）が入ったが、`acp_cli_client` には未導入のため、Bot リポジトリ内で `--bot-home` を省略すると誤って Mode A で起動し、ペルソナの `preferredModel` 等が効かない事故が起きる。
  3. **テスト用 CLI としての実用上の落とし穴・既存バグ**:
     - 未知の `/` スラッシュコマンド（タイポや未実装コマンド）がエラーにならず、そのまま通常プロンプトとして LLM（`session/prompt`）へ誤送信される。
     - 任意の daemon RPC を直接検証・再現できる汎用コマンド（`/rpc` 等）が無い。
     - `/diff [revOrTaskId]` が常に `taskId` パラメータとして送信するため、リビジョン指定が `TASK_NOT_FOUND` で失敗する。
     - `/reflect` の引数仕様が `docs/ref_cli.md`（`/reflect [wait]`）と実コード（既定同期・`--no-wait` で非同期）で乖離している。
     - `--resume-session` 指定時に `configOptions` 等が初期化されず、`/answer` 再開ターン中に mid-turn 制御（`/cancel`, `/pause` 等）が効かない。
     - バッチ実行やパイプ連携においてバナー抑止や途中失敗即時停止等のテスト補助が弱い。

---

## 2. 利用者との議論で確定した方針・合意事項

1. **CLI の「モード」導入とコマンド体系の分離**:
   - **`--bot-home` が指定されている、または起動ディレクトリ／`--cwd` が Bot リポジトリである場合**、**マルチペルソナ（Bot）CLI モード（Mode B / Mode C）** として起動・動作する。
   - そうでない場合は通常の **シングルエージェントモード（Mode A）** として動作し、モードごとに使うコマンド・`/help` 表示・プロンプト表示を明確に分ける。
   - テスト・検証で意図的にモードを強制できるよう明示オプション（`--mode auto|single|bot` 等）も備える。
2. **Bot モード（Mode B / Mode C）における対話ターゲットと `/use` 切替**:
   - `--persona` 未指定のときは既定で **グループチャット**（`group_chat_send`）を送信先とする。
   - `--persona <id>` 指定時（または起動後に `/use <id>` 実行後）は **そのペルソナとの 1:1 対話**（`session/prompt`）を送信先とする。
   - 起動後に `/use <personaId|group>`（`@chato` のような `@` 付き表記も許容）でグループチャットと各ペルソナ 1:1 対話を動的に切り替えられる仕様とする。ペルソナごとのセッションを保持して往復時もコンテキストを維持する。
   - 既存の `--bot-home` バッチテスト（`/context`, `/reload`, `/skills`, `/growth` 等）との後方互換を維持する。
3. **カンバン（タスクリスト）の作成・実行の対象範囲**:
   - カンバンタスクの作成・状態遷移・実行・確認は Mode C だけでなく **Mode B（シングルペルソナ／代表 Bot）でも有効** であるため、**対象は Mode B / Mode C の両方（＝Bot モード全般）** とする。
4. **共有テキストボード議事録（`board_1796819202009`）の扱い**:
   - 議事録を受けて今回のモード拡張へ発展させているため、議事録の決定事項を逐語的にすべて取り込む必要はない。
   - ただし、デモアプリ／テスト用 CLI として有用な要素は取り込む：
     - **取り込む実用要素**: Bot モードでの共有ボード操作（`/board list | read | append | active` 等）、CLI 追記時の安全な既定値（`mode=append`, `setActive=false`）、新規作成時の `created: true` 明示、`append` 応答や `shared_board_event` 通知での本文非露出、`--fail-on-error` との終了コード連携、送信後 timeout 時の自動再試行なし、運用前提（「同一 Bot ホームに複数の `agent_os_daemon` を同時起動しない」等）の文書反映。
     - **今回スコープ外（見送り）**: 全般の JSON Lines バッチ出力プロトコル策定（元議事録 P1）、複数 daemon 間のファイルロック／単一 daemon 化、Web ワークベンチ UI との共有テキスト操作共通化、認証ベースの監査証明。
5. **プロセス区分と進め方の合意**:
   - プロセス区分: **`Full`**（`10_claim.md`〜`60_review_packet.md`, `41_work_packages.md`, `env_manifest.md`, `90_status.md`）。
   - 細部設計判断: **おまかせ合意済み**（コマンド引数・出力書式・エラー処理等の細部は合意範囲を損なわず段階的・整合的に設計し、採用解釈と理由・残る制約を `90_status.md` / `60_review_packet.md` に明記する）。
