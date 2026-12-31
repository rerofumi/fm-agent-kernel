# 詳細設計: `agent_tool_assist`（42_spec_tool_assist.md）

> 対象 REQ: `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`
> 全体構成: [40_specification.md](./40_specification.md)

## 1. サービス契約・状態管理・非偽装境界

D-4101: ToolAssistSystemService 契約・hidden（0 tok）・セッション状態共有・非偽装／非バイパス

### 1.1 マニフェストと依存関係

- **パッケージ**: `packages/agent_tool_assist`（依存: `agent_kernel`, `agent_runtime`, `path`。Ring 1 他パッケージへの依存 0 件）
- **クラス**: `ToolAssistSystemService implements SystemService`
- **`ServiceManifest`**:
  - `serviceId: 'tool_assist'`
  - `version: '1.0.0'`
  - `description: 'Execution self-healing and doom-loop protection hooks for tool calls.'`
  - `whenToUse: 'Automatically active via kernel hooks; no direct commands.'`
  - `commands: const <ServiceCommandSpec>[]`（完全 `hidden`、`sys_service_list` 非表示、Segment 0 増分 `0 tok`）
  - `rpcMethods: const <String>{}`, `rpcNotifications: const <String>{}`

### 1.2 セッション単位の状態共有と子セッション継承

- `contributeToSession(ServiceSessionCompilationContext ctx)` の挙動:
  - `ctx.isOfflineInspection == true` の場合は Hook を生成せず `ServiceSessionContribution.empty` を返す（`context inspect` での不要インスタンス化を防止）。
  - 実行時セッションごとに 1 つの `ToolAssistSessionState` インスタンスを生成し、同じ状態オブジェクトを共有する 2 つの Hook を `ServiceSessionContribution` へ返す:
    - `extraSyscallHooks: [ToolAssistSyscallHook(state: state, ...)]`
    - `extraLlmHooks: [ToolAssistLlmHook(state: state, ...)]`
  - `ServiceRegistry.applyContributionsToConfig` が両 Hook を自動的に `ServiceAttributedSyscallHook(serviceId: 'tool_assist', ...)` / `ServiceAttributedLlmHook(serviceId: 'tool_assist', ...)` でラップする。
  - `KernelBootstrapConfig.deriveChildSession` で子セッションへ継承された場合でも、`ToolAssistSessionState` は `Map<String, _ActorFailureTracker>` を **`(sessionId, pid)` キー** で分離管理するため、親 PID と子 PID・複数セッション間で失敗カウンタが混線しない。
  - メモリ上限保護: トラッカーエントリは最大 256 件（LRU 破棄）とし、セッション長期稼働時のメモリリークを防ぐ。

### 1.3 非偽装・非バイパス・非介入境界（`REQ-03`）

- `ToolAssistSyscallHook.transformAfterSyscall` は `HookAfterKeep` または `HookAfterEnrichError` のみを返し、**`HookAfterReplace` を一切返さない**（失敗の成功偽装が構造的に不可能）。
- Stage 2（Capability / VFS ACL）・Stage 4（Ring 2 承認）のエラー（`EPERM`, `EACCES`, `ECANCELLED`）に対しては柱 1・柱 2 ともに介入せず `HookAfterKeep` を返す。
- `--profile core` または `--disable-service tool_assist` の場合、`ToolAssistSystemService` はマウントされず Hook 寄与は 0 件となる。

---

## 2. 柱 1: `sys_edit_block` ファジー近傍アンカー提示

D-4102: 柱 1 sys_edit_block ファジー近傍アンカー提示（VFS 読取境界＋SecretRedactor）

### 2.1 発動条件

`ToolAssistSyscallHook.transformAfterSyscall(context, result)` において、以下をすべて満たす場合のみ発動する:

1. `!result.ok` かつ `result.error != null`
2. `context.syscallName == 'sys_edit_block'`
3. `result.error!.code == SyscallErrorCode.econflict && result.error!.reason == 'TARGET_BLOCK_NOT_FOUND'`（`sys_edit_block` の `oldBlock` 不一致エラーのみ対象。ファイル不在 `SyscallErrorCode.enoent` / `FILE_NOT_FOUND` や権限エラー `EPERM` / `EACCES` は対象外）
4. `context.namespace != null && context.namespace!.isWorkspaceMounted`
5. `context.args['path']` が非空文字列、`context.args['oldBlock']` が非空文字列

### 2.2 VFS 読取境界とセキュリティ保護（`REQ-04`）

1. **VFS 読取検証**: `context.namespace!.resolveVirtualPath(rawPath, allowRoot: false, checkProtected: true, checkSymlinks: true, forWrite: false)` を呼び出す。
   - 保護パス（`.jj`, `.git`, `.agent_os`, `.env*`）、`deniedSubpaths`、マウント外、シンボリックリンク脱出、`allowedWorkspaceSubpaths` 外であれば失敗が返るため、**一切ファイルを読まずに `HookAfterKeep` で素通し**する。
2. **サイズ・バイナリ上限**: 対象ファイルが `256 KiB` を超える場合、または NUL バイトを含むバイナリファイルの場合は走査せず `HookAfterKeep` を返す。
3. **近傍アンカー探索アルゴリズム（決定論的・純粋 Dart）**:
   - ファイルを行配列 `lines`（1-indexed）に分割し、検索対象 `oldBlock` を行配列 `needleLines`（上限 40 行）に分割する。
   - 各行を正規化（前後空白トリム＋連続空白を単一スペース化）した上で、ウィンドウ幅 `W = needleLines.length`（最小 1、最大 40）のスライディングウィンドウを走査する。
   - 各ウィンドウの類似度スコアを「行単位正規化一致率（0.0〜1.0）＋トークン Jaccard 類似度（重み 0.5 / 0.5）」で計算する。
   - 最高スコアが閾値 **`0.45` 以上** の最上位 1 候補を採用する（同点は先頭行番号が小さい方を採用）。閾値未満は「類似候補なし」として `HookAfterKeep` を返す。
   - 抜粋範囲は候補の前後 2 行を含む最大 20 行・最大 900 文字に丸める。
4. **秘密情報マスク**:
   - 抜粋テキストおよび `hint` 文字列に `SecretRedactor`（サービス保持の標準インスタンス＋Ring 0 Stage 8 の二重保護）を適用してから `HookAfterEnrichError` を返す。
5. **返却フォーマット**:
   - `hint`: `Closest match in <virtualPath> around lines <start>-<end> (score=<0.xx>). Re-check indentation/whitespace and retry sys_edit_block:\n<redactedExcerpt>`
   - `details`: `{'toolAssist': {'kind': 'edit_block_fuzzy_anchor', 'path': virtualPath, 'startLine': start, 'endLine': end, 'score': score}}`
   - Plane 3 イベント `tool_assist.hint_enriched`（`kind: 'edit_block_fuzzy_anchor'`）を publish する（生ファイル内容はイベントへ含めない）。

---

## 3. 柱 2: Stage 1 `EINVAL`・未知コマンド誤りのピンポイント訂正案

D-4103: 柱 2 Stage 1 EINVAL・未知サービス／コマンド訂正案

### 3.1 発動条件と Ring 0 連携

Ring 0 `SyscallPolicyPipeline` は Stage 1 `EINVAL` 等の早期失敗時に `eligibleForStage6OnEarlyFailure = true` を設定し、Stage 6 `transformAfterSyscall` を呼び出す。`ToolAssistSyscallHook.transformAfterSyscall` は以下を対象とする:

1. **`sys_service_call` の引数誤り・未知サービス／コマンド（`EINVAL` または `ENOENT`）**:
   - 読み取り専用の `ServiceManifestSnapshotProvider`（`AcpServer` 起動時に `ServiceRegistry.sortedServices` から静的に抽出した公開マニフェスト要約マップを `ToolAssistSystemService` へ注入。`hidden` コマンドは一切含めない）を参照する。
   - `service` が未知の場合: 編集距離（Levenshtein 距離 ≤ 3）で最寄りの公開サービス ID を最大 3 件提示し、`sys_service_list` の利用を案内する。
   - `service` は既知だが `command` が未知の場合: 当該サービスの公開コマンドから最寄り候補（距離 ≤ 4）と `sys_service_describe(service: ...)` を提示する。
   - `service`・`command` は既知だが `EINVAL`（必須引数不足・型誤り等）の場合: 当該コマンドの `ServiceCommandSpec.example` と必須プロパティ一覧（`inputSchema['required']`）を最小 JSON 例として `hint` に付加する。
2. **その他コア syscall の Stage 1 `EINVAL`**:
   - `SyscallCatalog.coreEntries` の該当エントリから `required` フィールド名と型ヒントを抽出し、欠落または型不正な引数に対する最小修正ヒントを `hint` へ付加する。
3. **不変条件（`REQ-05`）**:
   - `HookAfterEnrichError` のみを使用するため、`ok: false`, `code`, `reason`, `message`, `recoverable` は Ring 0 により不変が強制される。
   - Stage 2/3/4 権限・承認エラー（`EPERM`, `EACCES`, `ECANCELLED`）には一切介入しない。

---

## 4. 柱 3: Doom-Loop Breaker 2 段階遮断

D-4104: 柱 3 2 段階 Doom-Loop Breaker（LlmHookAppendTailNote → HookBlock・リセット条件）

### 4.1 失敗フィンガープリントと状態遷移

- **キー構造**: `(sessionId, pid)` ごとに以下を保持する:
  - `lastFingerprint: String?`（`'<syscallName>\u0000<canonicalArgsJson>'`、`ApprovalGate.canonicalJsonEncode` 互換のソート済み JSON。`sys_service_call` は `service` / `command` / `args` すべてを含む）
  - `consecutiveCount: int`（同一フィンガープリントでの連続失敗回数）
  - `softWarnedForFingerprint: bool`（現在フィンガープリントでソフト警告済みか）
- **設定閾値（既定値・コンストラクタ注入可）**:
  - `softWarnThreshold = 2`（連続失敗 2 回で第 1 段階ソフト警告）
  - `hardBlockThreshold = 4`（連続失敗 4 回到達後、5 回目の同一呼び出しを `beforeSyscall` で実行前遮断）
  - ※ 要求「連続失敗 2〜3 回でソフト警告 → 同一引数でのさらなる連続失敗で実行前ブロック」を満たし、テストでも決定論的に検証可能。

### 4.2 2 段階の振る舞いとリセット／失効条件（`REQ-06`）

1. **記録（`SyscallHook.afterSyscall`）**:
   - `result.ok == true` の場合: 当該 `(sessionId, pid)` の `consecutiveCount = 0`, `lastFingerprint = null`, `softWarnedForFingerprint = false` に**完全リセット**する。
   - `!result.ok` かつ `result.error?.reason != 'DOOM_LOOP_BLOCKED'` かつ `result.error?.code != SyscallErrorCode.ecancelled` の場合:
     - 今回の `fingerprint == lastFingerprint` なら `consecutiveCount += 1`。
     - 異なる `fingerprint`（別引数または別 syscall）なら `lastFingerprint = fingerprint`, `consecutiveCount = 1`, `softWarnedForFingerprint = false` に**リセットして新規カウント**する。
2. **第 1 段階（ソフト警告: `LlmHook.beforeLlmRequest`）**:
   - 当該 `(context.sessionId, context.pid)` の `consecutiveCount >= softWarnThreshold` かつ `!softWarnedForFingerprint` の場合:
     - `softWarnedForFingerprint = true` とし、`LlmHookAppendTailNote(...)` を返す。
     - 注入文面: `[Tool Assist — Doom-Loop Warning] The exact same tool call (<syscallName>) failed <N> consecutive times. Do NOT repeat the identical arguments. Change your approach, inspect the error hint, or call sys_report_blocked if blocked.`
     - `LlmHookAppendTailNote` は Ring 0 契約上 Segment 2 末尾にのみ一時追記するため、**Segment 0 / Segment 1 の KV Prefix キャッシュは 1 バイトも変更されない**。
     - Plane 3 イベント `tool_assist.doom_loop_warned` を publish する。
3. **第 2 段階（実行前遮断: `SyscallHook.beforeSyscall`）**:
   - `context.isApprovalPrecheck == false` かつ今回の `fingerprint == lastFingerprint` かつ `consecutiveCount >= hardBlockThreshold` の場合:
     - `HookBlock(reason: 'DOOM_LOOP_BLOCKED', message: 'Blocked repeated failing call to <syscallName> after <N> identical consecutive failures.', hint: 'Change arguments, use a different tool, or call sys_report_blocked.')` を返す。
     - Stage 4 承認・Stage 5 ドライバ実行前に即座に遮断される。
     - Plane 3 イベント `tool_assist.doom_loop_blocked` を publish する。
   - 別の引数または別の syscall が呼ばれた場合はブロックせず通す（成功すればカウンタリセット、別引数で失敗すれば新フィンガープリントで 1 から再カウント）。
4. **状態失効条件**:
   - セッション終了・daemon 再起動時はメモリ内状態が破棄され 0 から開始する（永続化不要）。
   - 例外発生時は Hook 内部で捕捉し、Fail-Open（`HookAllow` / `HookAfterKeep` / `LlmHookAllow`）として通常実行を妨げない。

---

## 5. 確認手順（`REQ-03`〜`REQ-06`）

| 対象 REQ | 確認テスト・手順 | 期待結果 | 証跡区分 |
| :--- | :--- | :--- | :---: |
| `REQ-03` | `packages/agent_tool_assist/test/tool_assist_service_test.dart`: マニフェスト検証、`commands.isEmpty`、Segment 0 増分 `0 tok`、`--profile core` / `--disable-service tool_assist` 時の Hook 0 件、非偽装（`HookAfterReplace` 0 回）・非バイパス確認 | 全アサーション合格 | E1・E3 |
| `REQ-04` | `packages/agent_tool_assist/test/edit_block_anchor_suggester_test.dart`: `oldBlock` 空白ズレ／1 行ズレ（`ECONFLICT: TARGET_BLOCK_NOT_FOUND`）で最類似行範囲と抜粋が `hint`/`details` に返ること、API キー等秘密値が `SecretRedactor` でマスクされること、`.env` / `deniedSubpaths` / マウント外 / 不在ファイル（`ENOENT: FILE_NOT_FOUND`） / 類似度未満で一切内容露出せず素通しすること | 全ケース合格・生秘密値 0 件 | E1 |
| `REQ-05` | `packages/agent_tool_assist/test/einval_hint_suggester_test.dart`: `SyscallGate` 統合テストで Stage 1 `EINVAL`・未知サービス／未知コマンド・`sys_service_call` 引数不足時に最小訂正ヒントが返り、`ok: false`/`code`/`reason`/`message`/`recoverable` が不変であること、Stage 2/4 `EPERM`/`EACCES` には非介入であること | 全ケース合格 | E1 |
| `REQ-06` | `packages/agent_tool_assist/test/doom_loop_breaker_test.dart`: 同一引数 2 回失敗後の `beforeLlmRequest` で `LlmHookAppendTailNote` が返り Segment 0/1 が不変であること、4 回失敗後の 5 回目で `beforeSyscall` が `HookBlock(DOOM_LOOP_BLOCKED)` を返しドライバ実行回数が増えないこと、別引数または成功後にカウンタがリセットされること、別 PID に波及しないこと | 全ケース合格 | E1 |
