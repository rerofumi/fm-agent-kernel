# アプリケーション要求・利用場面（20_app_requirement.md）

> 基準ソース版: `commitId=225cc101566f`（`changeId=qwzoqxrstlto`）
> 要求定義の正本は [30_requirement.md](./30_requirement.md) を参照。

## 1. 対象環境と実行前提

- **OS**: Windows 11 (64-bit)（`Win32JobExecDriver` / `kernel32.dll` Win32 Job Object FFI 前提）
- **VCS**: Jujutsu (`jj`) ネイティブ（`.jj` リポジトリ必須）
- **ツールチェーン**: `mise`（Dart SDK `3.14.1`）経由での解析・テスト・AOT ビルド
- **ビルド成果物**: 単体動作する 3 本の AOT 実行ファイル（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）
- **検証環境**: 外部クラウド API への実課金通信を行わず、決定論的モック（`RuntimeDecisionEvaluationPort` モック・ローカル loopback HTTP スタブ）・実 `jj` 一時リポジトリ・AOT 3 `.exe`・必要時 Headless Edge により自律完結で検証する。

## 2. 代表的な利用場面と現行→変更後の振る舞い

### シナリオ A: `agent_tool_assist` によるツール失敗の自己修復とループ遮断

- **対象者・場面**: `--profile full` または `--profile coding` でセッションを実行中のエージェント（特にローカル／中規模 LLM）。
- **現行動作**:
  1. `sys_edit_block` の `oldText` が空白や 1 行ズレで一致しないと、単純なエラーのみが返り、エージェントは `sys_read_lines` でファイル全体を読み直すか、同じ誤った `oldText` で失敗を繰り返す。
  2. Stage 1 `EINVAL` や `sys_service_call` の未知コマンド指定でも、具体的な修正例が返らず再試行に失敗しやすい。
  3. 同一引数で何度も失敗しても止まらず、ステップ予算（`maxSteps`）を使い切るまでスラッシングを続ける。
- **変更後の成功結果**:
  1. **近傍アンカー提示**: `sys_edit_block` の `oldText` 不一致時、呼び出し元の VFS 読取権限内であれば最も類似する行範囲と抜粋（`SecretRedactor` 適用済み）がエラー `hint` / `details` に付加される（保護パス・読取権限外では内容を一切露出しない）。
  2. **ピンポイント訂正案**: Stage 1 `EINVAL` や未知サービスコマンドエラー時、`ServiceManifest.example` 等に基づく最小修正案が `HookAfterEnrichError` で付加される（`ok: false`・`code`・`reason` 等の TCB 保護フィールドは不変）。
  3. **2 段階 Doom-Loop Breaker**: 同一引数での連続失敗が第 1 閾値（2〜3 回）に達すると、次ターン推論直前に `LlmHookAppendTailNote` で Segment 0/1 の KV Prefix キャッシュを壊さずに方針転換／`sys_report_blocked` 誘導のソフト警告を注入する。それでも同一引数でさらに連続失敗した場合は、`SyscallHook.beforeSyscall` が `HookBlock` で実行前遮断する。別引数または成功時には連続失敗カウンタがリセットされる。
  4. **Segment 0 無汚染**: `tool_assist` は `hidden`（コマンド 0 件）であり、Segment 0 トークン増分は `0 tok` である。`--profile core` または `--disable-service tool_assist` では一切介入しない。

### シナリオ B: `agent_auto_approval` による Decision 補助承認と 3 択 UI / CLI 統合

- **対象者・場面**: `.agent_os/models.json` にトップレベル `"decision"` を設定した環境（または未設定環境）で、CLI（`acp_cli_client`）または Web ワークベンチ（`acp_kanban_app`）を操作する利用者。
- **現行動作**:
  - CLI `--permission-policy` / `/permission` は `interactive` / `allow_once` / `allow_always` / `reject_once` 等のみ。
  - Web UI 統合設定ダイアログ「実行・承認」（`#spanel-runtime`）は「手動承認 / 自動承認」の 2 値スイッチ（`#auto-approve-toggle`）のみ。
- **変更後の成功結果**:
  1. **設定の集約**: 判定モデルおよび承認補助の静的設定は `.agent_os/models.json` に集約され（既存の `"decision"` を活用・実行中 Bot のモデルは流用しない）、Ring 0（`agent_kernel`）には実行時 state を一切持たせない。
  2. **AI 判定（`decision`）モードの挙動**:
     - 要承認アクション（`session/request_permission` 相当）が到達した際、`agent_auto_approval` が `RuntimeDecisionEvaluationPort` 経由で「判定可能な範囲かつ高確信で安全か」を評価する。
     - 判定可能かつ高確信で安全と判断できた場合のみ自動許可（`allow_once` 相当・Ring 0 の `allow_always` キャッシュは汚染しない）し、判定結果・根拠をイベント／ログへ記録する。
     - 判定対象外（固定除外操作）、不確実（閾値未満）、`decision` 未設定、評価エラー・タイムアウト・キャンセル時は、**例外なく Fail-Closed で従来の人間承認プロンプト（CLI stdin または Web UI フローティング承認カード）へフォールバック**する。
  3. **Web UI 3 択統合**:
     - 統合設定ダイアログ「実行・承認」内の「ツール実行の承認方式」を **3 択（手動 / AI判定 / 全自動）** に統合する。
     - トップバーの既存サマリピル（`#btn-runtime-limits`）に現在の方式（手動承認 / AI判定承認 / 全自動承認）を反映し、トップバーのレイアウトシフトは 0 とする。
     - `.agent_os/models.json` に有効な `"decision"` が未設定または `auto_approval` 非マウント時は、「AI判定」を選択不可（disabled＋理由表示）とし、強制選択できないようにする。
  4. **CLI / Daemon 統合**:
     - `--permission-policy decision` および REPL `/permission decision` で AI 判定モードを選択できる（`interactive` / `allow_once` / `allow_always` / `reject_once` 等の既存指定は 100% 互換維持）。

### シナリオ C: `agent_verification` による無菌室決定論的検証ゲート

- **対象者・場面**: 対象リポジトリに `.agent_os/services/verification/suites.json` を配置（または未配置）して開発・カンバン運用を行う利用者およびエージェント。
- **現行動作**:
  - `sys_tx_squash` はコンパイルエラーや静的解析失敗があってもそのまま人間承認へ進む。
  - カンバンカードが `review` へ遷移しても自動ビルド／テスト検証は走らない。
  - エージェントが無菌室ワークスペースで定型検証スイートを実行する公式手段がない。
- **変更後の成功結果**:
  1. **宣言的スイートと保護**: `.agent_os/services/verification/suites.json` に `fast` / `standard` / `full` 等のスイート（コマンド配列・タイムアウト等）を宣言する。同ファイルは VFS Read-Only 保護されエージェントによる改ざんを拒否する。**未配置時は全モードで自動スキップ（0 実行・エラーなし）**となる。
  2. **無菌室・無承認実行と注入防止**: `suites.json` に宣言済みのコマンドのみを、対象スナップショットから作成した隔離 `ws-verify-*` ワークスペース上の Win32 Job Object 隔離下で承認プロンプトなしに実行する。エージェントからの任意引数注入・コマンド上書きは一切許可しない。検証終了後は `ws-verify-*` を確実に後始末する。
  3. **モード A（同期 Pre-Squash ゲート）**: エージェントが `sys_tx_squash` を呼ぶと、Stage 4 人間承認の前に `TxHook.onTxSquash` が `fast` スイートを実行する。失敗時は `HookBlock` で人間承認ポップアップを出さずに失敗詳細をエージェントへ突き返す。成功時（または `suites.json` / `fast` 未定義時）は通常どおり Stage 4 承認へ進む。
  4. **モード B（カンバン `review` 遷移連動非同期検証）**: カンバンカードが `review` へ遷移すると（`SystemEventBus` の `kanban.card_transitioned` 購読）、`BackgroundJobPort` で非同期に `ws-verify-*` 上の `standard` スイートを実行し、結果を保存・`verification.*` イベント配信する（`agent_kanban` への直接 import は 0 件）。
  5. **モード C（オンデマンド検証）**: エージェントは `discoverable` コマンド `verification_run`（指定スイート実行）および `verification_status`（状態・結果参照）を呼び出せる。また `_fm_agent_os/verification/status` および `serviceStatus.verification` から状態を参照できる。

### シナリオ D: 10 サービス起動プロファイルとオフライン診断

- **対象者・場面**: `agent_os_daemon` / `acp_cli_client` / `acp_kanban_app` の起動時および `acp_cli_client context inspect` 実行時。
- **変更後の成功結果**:
  - `--profile full`: 全 10 サービス（既存 7 ＋ `tool_assist`, `auto_approval`, `verification`）。
  - `--profile coding`: 8 サービス（`kanban`, `shared_board`, `observer`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification` — `growth` / `conference` のみ OFF）。
  - `--profile core`: 0 サービス（コア 43 syscall のみ）。
  - `--enable-service <id>` / `--disable-service <id>` が新規 3 ID を含む全 10 ID に対して左から右の後勝ちで動作し、未知 ID は終了コード `64` で拒否される。

## 3. 今回範囲と対象外・後続移管の切り分け

| 区分 | 内容 |
| :--- | :--- |
| **今回実装** | `packages/agent_tool_assist`（3 本柱すべて）、`packages/agent_auto_approval`（Decision 判定可能範囲自動許可・Fail-Closed・`.agent_os/models.json` 静的設定集約・CLI/Daemon `decision` 統合・Web UI 3 択承認統合）、`packages/agent_verification`（`suites.json` 宣言的決定論的検証・3 発動モード A/B/C・`ws-verify-*` 無菌室・Win32 Job Object 隔離）、10 サービスプロファイル・17 パッケージ構成同期・AOT 3 `.exe` ビルドと自律検証 |
| **後続移管** | `agent_verification` における Cross-Model LLM 独立コードレビュー（モード B 等での別モデルレビュー機能） |
| **対象外** | Ring 0（`packages/agent_kernel`）の変更、コア 43 syscall 数の増減、Web UI への `verification` 専用管理パネル新設、外部クラウド API への実課金ネットワークテスト |
