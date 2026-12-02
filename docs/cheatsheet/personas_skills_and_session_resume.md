# Jujutsu `.jj/repo` 同一性解決・セッション JSONL 永続 Resume・`E3` 純粋性境界リファレンス

- **確認日**: `2026-11-29`
- **基準ソース版**: Git/Jujutsu colocated `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`
- **対象環境**: Windows 11 (`Microsoft Windows NT 10.0.26300.0`) / PowerShell (`pwsh`)
- **対象技術・版**:
  - Dart SDK `3.14.1 (stable)` (`windows_x64`) / Pub Workspaces（4 パッケージ構成）
  - Jujutsu CLI 実機導入版: **`jj 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`**（※前回 `2026-11-20` 時点の `jj 0.46.0` から WinGet リンク先バイナリが更新されていることを実測確認）
- **確認方法**: `.planworks/pt02_probe/` 配下の隔離リポジトリ群（メイン colocated / non-colocated・同階層 sibling・ネスト `.agent_os/ws/*`・孫階層・ワークスペースからの再派生・異常系ポインタ）および純粋 Dart SDK 検証スクリプトでの実測（確認完了後に `.planworks/pt02_probe/` は完全削除済み）、ならびに現行 4 パッケージ実装の精査

---

## 1. 問い Q1：`.jj/repo` ポインタ実体形式と `JjRepositoryIdentity` / `JjRepositoryLockRegistry` キー解決

### 1.1 ローカルで確認した実行結果（`jj 0.47.1` 実測・`0.46.0` 互換境界）

隔離ディレクトリ `.planworks/pt02_probe/` 上で `jj git init --colocate` / `--no-colocate` および `jj workspace add --no-colocate` を各種パス形式で実行し、`<root>/.jj/repo` のファイルシステム実体と生バイト列を観測した結果は以下の通りである。

| 対象レイアウト | 作成コマンド（抜粋） | `<root>/.jj` 実体 | `<root>/.jj/repo` 実体 | 生バイト長 / 改行有無 | UTF-8 文字列内容（実測値） |
| :--- | :--- | :---: | :---: | :---: | :--- |
| メインリポジトリ（colocated） | `jj git init --colocate` | `Directory` | **`Directory`**（子: `index`, `op_heads`, `op_store`, `store`, `submodule_store`, `workspace_store`） | — | — |
| メインリポジトリ（non-colocated） | `jj git init --no-colocate` | `Directory` | **`Directory`**（同上） | — | — |
| 同階層ワークスペース（絶対パス指定） | `jj workspace add --no-colocate E:\...\abs_sibling_ws --name ws-abs-sibling` | `Directory`（子: `working_copy`, `repo`） | **`File`**（通常ファイル、Symlink ではない） | `24` bytes / **`CR=false, LF=false`** | `../../main_repo/.jj/repo` |
| 同階層ワークスペース（相対パス指定） | `jj workspace add --no-colocate ..\rel_sibling_ws --name ws-rel-sibling` | `Directory`（同上） | **`File`** | `24` bytes / **`CR=false, LF=false`** | `../../main_repo/.jj/repo` |
| ネスト階層（`.agent_os/ws/card_01`） | `jj workspace add --no-colocate E:\...\main_repo\.agent_os\ws\card_01 --name ws-card-01` | `Directory`（同上） | **`File`** | `20` bytes / **`CR=false, LF=false`** | `../../../../.jj/repo` |
| 深層ネスト（`.agent_os/ws/deep/retro_99`） | `jj workspace add --no-colocate E:\...\main_repo\.agent_os\ws\deep\retro_99 --name ws-retro-99` | `Directory`（同上） | **`File`** | `23` bytes / **`CR=false, LF=false`** | `../../../../../.jj/repo` |
| サブワークスペースを `-R` 指定した再派生 | `jj -R <card_01> workspace add --no-colocate E:\...\worker_from_card --name ws-worker` | `Directory`（同上） | **`File`** | `20` bytes / **`CR=false, LF=false`** | `../../../../.jj/repo`（`card_01` 経由ではなく親 `main_repo/.jj/repo` を直接指す） |

#### 実測で判明した重要な環境・CLI 挙動（3 点）
1. **相対パスの基準ディレクトリは `<ws>` ではなく `<ws>/.jj` である（最重要）**:
   - Windows 上で `jj workspace add` に**絶対パス**を渡した場合でも、同一ドライブ上であれば `jj` は **POSIX スラッシュ（`/`）区切り・末尾改行なし（`HasCR=false, HasLF=false`）の相対パス** を `<ws>/.jj/repo` ファイルに書き込む（例: `abs_sibling_ws/.jj/repo` の hex: `2e 2e 2f 2e 2e 2f 6d 61 69 6e 5f 72 65 70 6f 2f 2e 6a 6a 2f 72 65 70 6f`）。
   - この相対パス `../../main_repo/.jj/repo` は **`<ws>/.jj` ディレクトリ（＝ `p.dirname(repoEntryPath)`）を起点とする相対パス**である。誤って `<ws>` ルート（`p.join(wsRoot, pointerText)`）を起点に解決すると 1 階層上へズレて `Exists=False`（`ENOENT`）となることを実測確認した。
2. **`jj workspace add <dest>` 実行前の親ディレクトリ存在条件**:
   - `<main_repo>/.agent_os/ws` が未作成の状態で `jj workspace add --no-colocate <main_repo>\.agent_os\ws\card_01` を実行すると、`Error: Cannot access ...\card_01 / Caused by: 指定されたパスが見つかりません。 (os error 3)` で非ゼロ終了する。`<dest>` の親ディレクトリ（`.agent_os/ws` 等）は事前に `Directory(p.dirname(dest)).createSync(recursive: true)` で作成しておく必要がある。
3. **`jj 0.47.1` の Per-Repo Secure Config（`%APPDATA%\jj\repos\`）とサンドボックス制約**:
   - `jj 0.47.1` ではリポジトリごとのメタデータ（`%APPDATA%\jj\repos\<hash>\metadata.binpb`）を参照する仕様が導入されている。環境変数 `JJ_CONFIG` だけではこの参照先は切り替わらず、`%APPDATA%` へのアクセスが遮断されたサンドボックス環境では `Internal error: Failed to determine the secure config for a repo (os error 5)`（`exit=255`）となる。隔離サンドボックス内で `jj` を直接呼ぶ場合は `APPDATA` を書き込み可能な一時ディレクトリへ向ける必要がある（通常のユーザー権限プロセスおよび `stage3_architecture_and_purity_test.dart` の `_buildSdkExcludedEnv` のように親 `APPDATA` を継承する通常実行では問題ない）。
4. **`jj 0.47.1` の revset `description(glob:...)` における `[` パースエラーと `substring:` 回避（実装・検証実測）**:
   - `jj 0.47.1` で `jj log -r 'description(glob:"[growth:*")'` や `description(glob:"[genesis:*")` のように角括弧 `[` を含むパターンを `glob:` 述語へ渡すと、`[` が文字クラス開始として解釈され閉じ括弧不在により revset パースエラーとなる。
   - `[growth:<personaId>]` や `[genesis:<personaId>]` などのリテラル接頭辞検索には、**`description(substring:"[growth:")`** / **`description(substring:"[genesis:")`** を使用すること（`2026-11-29` に実 `jj 0.47.1` リポジトリ上の `E2-2`・`E2-3` 検証および `growth_timeline` 取得で正常動作を実測確認済み）。
5. **Windows 通常権限環境での `cmd /c mklink /J` NTFS ディレクトリジャンクション検証手法（実装・検証実測）**:
   - Windows 11 の一般ユーザー権限（管理者権限および開発者モード無効）では、`Link.createSync` による NTFS シンボリックリンク作成が特権エラーで失敗・テスト skip になりやすい。
   - 一方、**`cmd /c mklink /J <linkPath> <targetDir>`** による NTFS ディレクトリジャンクション作成は通常権限で決定論的に成功し、`Directory.resolveSymbolicLinksSync()` でも実体パスへ解決される。`VfsNamespace` 多層 ACL（`deniedSubpaths` / `readOnlySubpaths`）のリンク迂回防止検証（`packages/agent_kernel/test/vfs_multilayer_acl_test.dart` 等）で skip ゼロの自動回帰テスト手法として実測確認済み（クリーンアップ時はリンク先実体を消さないよう、再帰削除ではなくジャンクション自体の削除または隔離一時ディレクトリの安全な破棄を行うこと）。

### 1.2 判断・経験則：Dart での決定論的 `.jj/repo` 実体解決ロジックと失敗条件

`ExecutionRoots.isTargetDerivedFromAgentHome` の判定および `JjRepositoryLockRegistry` の共有 `AsyncMutex` キー導出では、両方とも同一の純粋ヘルパ `JjRepositoryIdentity`（`packages/agent_drivers` 配置）を通して以下の手順で正規化キーを算出する。

#### 解決アルゴリズム（Dart 3.14.1 / Windows 実測検証済み）
1. **起点検証**: `wsRoot = p.normalize(p.absolute(workspacePath))` が実在ディレクトリであり、`Directory(p.join(wsRoot, '.jj')).existsSync()` が `true` であることを確認する（セカンダリワークスペースでも `.jj` 自体は常に `Directory` である）。
2. **有界ループ（`maxPointerDepth = 4` + 訪問済みセット `visited`）による `.jj/repo` 追跡**:
   - `currentEntry = p.join(wsRoot, '.jj', 'repo')` から開始し、`FileSystemEntity.typeSync(currentEntry, followLinks: true)` で分岐する。
   - **`FileSystemEntityType.directory` の場合（終端）**:
     - `Directory(p.join(currentEntry, 'store')).existsSync()` を確認する（空ディレクトリ誤認防止）。
     - `Directory(currentEntry).resolveSymbolicLinksSync()` を呼び出し、シンボリックリンク・Windows ジャンクション・ドライブ文字ケース（実測で Dart 3.14.1 は `e:\...` を `E:\...` かつ実 NTFS ケースへ正規化する）を解決する。
     - 万一 Windows 拡張パス接頭辞（`\\?\UNC\...` または `\\?\...`）が付与されていた場合は除去した上で `p.normalize(...)` を適用する。
     - **正規化比較・ロック辞書キー (`canonicalKey`)**: Windows（`Platform.isWindows`）では大文字小文字非区別ファイルシステムに合わせて `normalizedRealPath.toLowerCase()`、POSIX では `normalizedRealPath` とする。
   - **`FileSystemEntityType.file` の場合（ワークスペースポインタ）**:
     - `File(currentEntry).readAsBytesSync()` で読み込み、`bytes.isEmpty || bytes.length > 4096 || bytes.contains(0)` を拒否する。
     - `utf8.decode(bytes, allowMalformed: false)` で厳密デコードし、末尾の `\r` / `\n` のみを `replaceFirst(RegExp(r'[\r\n]+$'), '')` で除去する（手編集や外部ツールによる CRLF 混入への耐性）。
     - 文字列先頭に `\\?\` 接頭辞がある場合は先に除去する（**注意**: `p.normalize(r'\\?\E:\...')` を先に呼ぶと `package:path` が UNC 共有と誤認するため、必ず `p.isAbsolute` / `p.normalize` の前に剥がす。別ドライブ間の `jj workspace add` では `jj` が絶対パスを書き込む可能性がある）。
     - Windows では `/` を `\` に置換し、`p.isAbsolute(adapted)` が真ならそのまま、偽（標準の相対ポインタ）なら **`p.join(p.dirname(currentEntry), adapted)`（＝ `<ws>/.jj` 基準）** を `p.normalize` して次の `currentEntry` とする。

#### 失敗条件（Fail-Closed エラー分類）
| 異常条件 | 判定理由コード例 | 扱い |
| :--- | :--- | :--- |
| 対象ディレクトリ未存在、または `.jj` ディレクトリ不在 | `NOT_A_JJ_REPO` (`EINVAL`) | セッション生成／`context inspect` を構造化エラーで拒否（暗黙の非 `jj` フォールバック禁止） |
| `.jj/repo` またはポインタ参照先が存在しない（親リポジトリ移動・削除後など） | `JJ_REPO_STORE_NOT_FOUND` (`ENOENT`) | 壊れたワークスペースとして Fail-Closed 拒否 |
| `.jj/repo` ファイルが空・4,096 バイト超・NUL バイト混入・不正 UTF-8 | `CORRUPTED_JJ_REPO_POINTER` (`EINVAL`) | 破損ポインタとして拒否 |
| ポインタの自己参照・循環、または深さ `> 4` | `JJ_REPO_POINTER_CYCLE` / `JJ_REPO_POINTER_DEPTH_EXCEEDED` (`EIO`) | 無限ループを防ぎ即時エラー返却 |
| 解決先ディレクトリ直下に `store/` が存在しない | `INVALID_JJ_REPO_STORE` (`EINVAL`) | 不完全な `.jj/repo` ディレクトリとして拒否 |

---

## 2. 問い Q2：`VirtualContextMemory` / `PageTable` / `DirtySwap` / `LeadAgent` の JSONL 永続化と再起動 Resume 整合条件

### 2.1 現行コード精査とローカル検証で確認した状態結合関係

`context_memory.dart`, `context_pager.dart`, `dirty_swap.dart`, `jsonl_dirty_swap_store.dart`, `workspace_page_freshness_checker.dart`, `process_runner.dart`, `kernel_bootstrap.dart`, `audit_logger.dart`, `io_payload_capper.dart`, および全 7 プロバイダの `LlmDriver` を精査・実測し、**別プロセスの `agent_os_daemon` 再起動後**にセッションを復元して次ターンを継続するための必須不変条件を特定した。

#### 1. セッション識別子と単調増加カウンタの結合関係（欠落時の破綻モード）

| 状態フィールド（現行保持箇所） | 結合している下流機構 | 保存・復元しなかった場合に起きる具体的な破綻 |
| :--- | :--- | :--- |
| **`sessionId`**<br>(`VirtualContextMemory.sessionId`) | ① `CanonicalIrProjector.normalizeToolCallId(sessionId, canonicalCallId)`（`SHA-256("$sessionId:$canonicalCallId")` → 9 文字 Base62）<br>② `JsonlDirtySwapStore.swapFilePath`（`<swapRoot>/.agent_os/swap/<safeSessionId>/pid_<pid>/pages.jsonl`）<br>③ `AuditLogger`（`.agent_os/logs/<safeSessionId>/`）・`IoPayloadCapper`（`.agent_os/io_spill/<safeSession>/`） | ① Segment 1 内の全過去ターンの射影 `tool_call_id` が一斉に別文字列へ変化し、全プロバイダの Segment 1 Prefix キャッシュが 100% 失効する。<br>② **致命的破綻**: 再起動前に Dirty Swap された `CanonicalSummaryTurn` や個別ページに対して `sys_mem_pagein` を呼ぶと、別フォルダを探しに行き **`ENOENT: SWAP_RECORD_NOT_FOUND`** で復元不能になる（`pid == 1` と `swapRoot` も同一である必要がある）。 |
| **`sessionUuid`**<br>(`LeadAgent.sessionUuid`) | ① `OpenRouterDriver` / `NousPortalDriver` の `x-session-id` ヘッダ & `session_id` ボディ（60 分 Sticky Routing）<br>② `OpenAiDriver` の `prompt_cache_key` | API エラーにはならないが、再起動・アイドル退避復帰時に新規 UUID v4 が採番されてバックエンド固定ルーティングが外れ、キャッシュヒット率が低下する。`KernelBootstrapConfig.sessionUuid` に復元値を渡すことで維持できる。 |
| **`LeadAgent._canonicalCallSeq`**<br>(`process_runner.dart` L301: 現行 private) | `sc_${(++_canonicalCallSeq).padLeft(4, '0')}` 採番 → `CanonicalIrProjector.normalizeToolCallId` & `DirtyPageSummarizer` の `callsById` マップ | **致命的破綻（HTTP 400）**: 再起動後に `0` から振り直すと新ターンのツール呼び出しが再び `sc_0001` となり、`sessionId` が同一であるため過去ターンと**完全に同一の 9 文字 `tool_call_id`** が再生成される。Anthropic Messages API（OpenRouter `anthropic/*` 含む）は会話全体での `tool_use.id` 一意性を強制するため **`400 Bad Request` (`tool_use ids must be unique`)** で失敗する。また `DirtyPageSummarizer` でも `callsById['sc_0001']` が上書き衝突する。 |
| **`LeadAgent._turnCounter`**<br>(`process_runner.dart` L300: 現行 private) | `AgentLoopEvent.turnIndex`, `LlmIoAuditRecord.turnIndex` | `turnIndex` が `1` に巻き戻り、`llm_io.jsonl` や ACP イベントのターン番号が重複する。 |
| **`VirtualContextMemory._currentTurnNumber`**<br>(`context_memory.dart` L245: 現行 private) | `ContextPage.createdAtTurn` / `lastReferencedTurn` → `PageTable.sortedEvictableCleanPages` | `0` に戻ると再開後に作られた新しい Clean Page の `createdAtTurn` が再起動前の古いページより小さくなり、**最新ページが最優先で Evict される LRU 逆転**が起きる。 |
| **`PageTable._nextHistorySeq`**<br>(`context_pager.dart` L182: 現行 private) | `allocateNextPageId()` / `registerHistoryPage()`（`pg_0001`〜） | **致命的破綻**: Dirty Swap 実行後は複数ターンが 1 つの `CanonicalSummaryTurn` に畳み込まれるため、`historySegment.turns.length` は過去に発行された最大ページ番号より小さくなる。`turns.length` 基準や `1` から再採番すると、既存の `SummaryPage` や `.agent_os/swap/.../pages.jsonl` 内の退避済み `pg_XXXX` と ID が衝突し、`PageTable._byId` 上書き破壊が起きる。 |
| **`PageTable._nextSwapSeq` & `_swappedDirtyPagesTotal`**<br>(`context_pager.dart` L183-184: 現行 private) | `allocateNextSwapBatchId()`（`swap_0001`〜）→ `JsonlDirtySwapStore` 追記 | **致命的破綻**: `_nextSwapSeq` が `1` に戻ると、再開後の Dirty Swap が再び `swap_0001` を採番して同一の `pages.jsonl` に追記する。結果、`readSwappedPages(swapBatchId: 'swap_0001')` が再起動前後の無関係な 2 バッチを混在返却する。 |
| **`SyscallGate._seqCounter`**（および `llmSeqCounter`） | `SyscallAuditRecord.seq` および `IoPayloadCapper` の `.agent_os/io_spill/<safeSession>/<seq>_<syscall>.txt` | `0` に戻ると `syscalls.jsonl` の `seq` が重複するだけでなく、再起動前に退避された `1_sys_read_lines.txt` 等のスピルファイルを再開後のシステムコールが**上書き消失**させる。 |

#### 2. 構造化停止（`sys_request_input` / `sys_report_blocked`）時の孤立 `tool_call_id` 防止不変条件

`LeadAgent.runTurn`（`process_runner.dart` L646-794）では、LLM が `toolCalls: [tc_0, tc_1, ...]` を返した際、先に `CanonicalAssistantTurn(toolCalls: canonicalCalls)` を Segment 1 へ append した上でループ内で各ツールを実行し、`CanonicalToolResultTurn` を 1 件ずつ append している。

- **必須プロトコル不変条件**: `sys_request_input` または `sys_report_blocked` が呼ばれてターンを早期停止（`StopReason.needsInput` / `blocked` / `replanRequired`）する際、**絶対に `CanonicalAssistantTurn` だけを残して抜けてはならない**。
  1. 当該 `sys_request_input` / `sys_report_blocked` 自身の成功結果（例: `{"status":"awaiting_input","question":...}`）を通常の `CanonicalToolResultTurn` として Segment 1 に記録する。
  2. 同一ステップ内で LLM が後続の未実行ツール呼び出し `canonicalCalls.sublist(i + 1)` を同時出力していた場合は、既存の `_appendAbortedToolResults` と同様に、後続すべての `canonicalCallId` に対してスキップ／中断を示す合成 `CanonicalToolResultTurn(isError: true)` を append してからサスペンドする。
- これにより Segment 1 末尾の `assistant(tool_calls)` と `tool` 群の **1 対 1 ペアリングがサスペンド時点で完全に閉じている**ため、デーモン再起動後の Resume で人間の回答テキストを通常の次ターン `userInput`（`Segment 2` → `CanonicalUserTurn`）として投入しても、OpenAI / Anthropic / Gemini / Ollama いずれのプロバイダでも孤立 `tool_call_id` による `400 Bad Request` は一切発生しない。

#### 3. `CanonicalTurn` 4 派生クラス・`rawReasoningDetails`・`SecretRedactor`・`PageTable` のシリアライズ条件

1. **`CanonicalAssistantTurn.rawReasoningDetails` の JSON エンコード可否（全ドライバ確認済み）**:
   - `OpenRouterDriver` / `OpenAiCompatDriver`: `List<dynamic>`（要素は `Map<String, dynamic>`: `reasoning.text` + `signature`, `reasoning.encrypted` + `data`, `reasoning.summary`）または JSON プリミティブ。
   - `GeminiDriver`: `List<Map<String, dynamic>>`（`candidate.content.parts` の複製マップ列：`{'thought': true, 'text': ...}`, `{'functionCall': ..., 'thoughtSignature': '<base64>'}`）。
   - `NousPortalDriver`: `Map<String, dynamic>`（`{'reasoning_content': String, 'reasoning_details': List<dynamic>}`）。
   - `OllamaDriver` / `OpenAiDriver`: `null`（思考テキストは `thoughtText` に分離格納）。
   - **結論**: 全 7 プロバイダにおいてカスタム Dart クラスインスタンスは一切含まれず、**100% 標準 `jsonEncode` / `jsonDecode` で完全可逆（Lossless）に JSONL 化できる**ことを実測確認した。
2. **【実測で発見した重大な罠】`SecretRedactor.redactJson` による暗号化思考署名の破損**:
   - `SecretRedactor`（`audit_logger.dart` L26）は `_genericSkKeyPattern = RegExp(r'sk-[A-Za-z0-9_-]{16,}')` をすべての文字列値に適用する。
   - Anthropic の `signature`、OpenAI/OpenRouter の `reasoning.encrypted.data`、Gemini 2.5/3 の `thoughtSignature` は長大な不透明 Base64 / Base64url 文字列であり、その途中に偶然 `sk-` + 英数字 16 文字以上が含まれると `SecretRedactor.redactJson` が `<REDACTED>` に書き換えてしまうことを Dart 実機コードで実証した。署名が 1 バイトでも変わると、再開後に同一モデルへエコーバックした際にプロバイダ側で署名検証エラー（`HTTP 400 Invalid signature`）が発生する。
   - **回避規則**: `SessionSnapshotStore` で `SecretRedactor` を適用する際は、`CanonicalUserTurn.text`、`CanonicalAssistantTurn.content` / `thoughtText` / `toolCalls[].arguments`、`CanonicalToolResultTurn.content`、`CanonicalSummaryTurn.text`、`CleanPageSourceMeta.replayArgs` 等のテキスト・引数フィールドを対象とし、**プロバイダ由来の不透明署名フィールド（`thoughtSignature`, `signature`, `reasoning.encrypted` の `data`）には文字列パターン置換をかけない**こと（またはモデル再開時に `rawReasoningDetails` 破損時は署名なしへフォールバックさせること）。
3. **`PageTable` の完全シリアライズ必要性（`turns` からの再構築が不可である理由）**:
   - **理由 A（Evicted Clean Page Stub）**: Clean Page がすでに `[PageOut pg_0002: /workspace/README.md ...]` の 1 行スタブ文字列へ置換された後は、`CanonicalToolResultTurn.content` から元の JSON ペイロード（`sha256`, `commitId` 等）は失われているため、`LeadAgent.buildCleanPageSourceMeta` で再構築できない。`ContextPage` の `cleanSource`（`CleanPageSourceMeta` 全フィールド）・`resident: false`・`originalTokens`・`freshness` を JSONL に保存・復元しないと、再開後の `[Context Page Directory]` 表示と `sys_mem_pagein` が機能しない。
   - **理由 B（Swapped Dirty Page Entry）**: Dirty Swap 実行時、`PageTable.applyDirtySwapSummary`（`context_pager.dart` L352-366）は退避された各ページの `ContextPage` を削除せず `resident = false, historyTurnIndex = null, swapMeta = DirtySwapMeta(...)` として `PageTable._pages` / `_byId` に残している。これにより LLM が `SummaryPage`（例: `pg_0009`）だけでなく個別ページ（例: `pg_0003`）を `sys_mem_pagein` で指定しても復元できる。したがって Segment 1 の全 `ContextPage`（`historyTurnIndex == null` の退避済みエントリを含む）を JSONL に保存・復元する必要がある（Segment 0 の `pg_0000` のみ再開時の `PinnedSystemInstruction` から再計算する）。
4. **【現行コードの境界ギャップ発見】`sys_skill_read` Clean Page に対する `sys_mem_pagein` 対応**:
   - 現行 `LeadAgent.buildCleanPageSourceMeta`（`process_runner.dart` L895）は `sys_skill_read` の結果を `CleanSourceKind.skillFile`（`syscallName: 'sys_skill_read'`）の Clean Page として登録するため、コンテキスト逼迫時には `[PageOut pg_XXXX: ... Call sys_mem_pagein(...)]` へ Evict される。
   - しかし `buildMemPageinSyscallDefinition`（`workspace_page_freshness_checker.dart` L394-614）の `switch (meta.syscallName)` には現在 `case 'sys_skill_read':` の分岐がなく、実測で **`EINVAL: UNSUPPORTED_PAGEIN_SOURCE`** が返ることを確認した。スキル活用が増える本計画（`REQ-04`, `REQ-12`）では、`buildMemPageinSyscallDefinition` に `case 'sys_skill_read':`（`SkillSyscallDriver` / `manifest.snapshotContent` からの再取得）を追加しておくことが強く推奨される。
5. **併せて保存・復元すべき周辺セッション状態**:
   - `ModelResolver.sessionSelectedModel`（対話中の `/model` 選択状態の維持）
   - `ExecutionRoots` と隔離ワークスペース／トランザクション文脈（`jjWorkspaceName`, `jjWorkspaceRoot`, および `JjTxContext` の `state`, `baseOpId`, `parentChangeId`, `workingChangeId`, `currentOpId`, `anchorWorkingChangeId`, `pendingWorkerChangeIds`, `allowedCheckpointOpIds` — 再開後の `sys_tx_squash` / `sys_tx_rollback` 継続に必須）
   - `QuotaConsumption` の累積値（`totalSyscallsExecuted`, `totalTokensUsed`, `costMicroUsdUsed`）
   - Bot モード時の `JsonlDirtySwapStore` ルート一貫性（外部リポジトリ作業セッションでも Suspend 時と Resume 時で同一の `.agent_os/swap/<safeSessionId>/` ルートを参照すること）

---

## 3. 問い Q3：自動純粋性検査 `E3-1`〜`E3-5` およびパッケージ依存境界との適合条件

`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` および全 4 パッケージの `pubspec.yaml` を精査し、Phase 1〜3 の追加実装が違反を起こさないための機械的条件を以下に確定する。

### 3.1 4 パッケージの依存 DAG と責務配置境界

```text
agent_kernel  (依存: collection, crypto, meta, path のみ — yaml / http / ffi / 上位パッケージ一切禁止)
     ▲
agent_drivers (依存: agent_kernel + crypto, ffi, glob, html, http, path, yaml)
     ▲
agent_runtime (依存: agent_kernel, agent_drivers + args, path — ただし LeadAgent 自体は agent_drivers 非依存を維持)
     ▲
agent_acp     (依存: agent_kernel, agent_drivers, agent_runtime + args, path — ただし bin/acp_kanban_app.dart と lib/src/kanban/* はエンジン import ゼロ)
```

- **YAML 解析の配置鉄則**: `package:yaml` は `agent_drivers` にしか存在しない（`agent_kernel` への追加は `E3-1` で即座に失敗、`agent_runtime` / `agent_acp` にも直接依存なし）。したがって `profile.yaml`、`AGENTS.md` / `SOUL.md` / `SKILL.md` の YAML Frontmatter 解析・シリアライズはすべて **`packages/agent_drivers` 側**（`PersonaContextLoader`, `SkillDirectoryLoader`, `SkillMutationDriver` 等）に実装し、`agent_kernel` には純粋データ構造（`PersonaManifest`, `ExecutionRoots`, `PromptSegment`, `CompiledContextSnapshot`, `ContextAssembler`, `CapRight.skillGrow`, `StopReason`, `SessionKey`, `ExecutionPriority`）のみを置く。

### 3.2 `E3-1`〜`E3-5` の正確な検査ロジックと実装上の落とし穴

> **共通の注意点（`_stripLineComments` の仕様）**:
> `E3-1` と `E3-3` で使われる `_stripLineComments`（`stage3_architecture_and_purity_test.dart` L35-45）は、**行頭（`trimLeft()` 後）が `//` または `///` で始まる行だけを除外する**。以下の 3 つは**除外されず正規表現検査の対象に残る**：
> 1. `/* ... */` ブロックコメント
> 2. コード行末尾のインラインコメント（例: `final x = 1; // writes to stdout`）
> 3. 文字列リテラル（`'...'` / `"..."` / `'''...'''`）

| 検査 ID | 検査対象ファイル | 強制される正確な正規表現・条件 | Phase 1〜3 実装での具体的な遵守ルール・罠の回避法 |
| :---: | :--- | :--- | :--- |
| **`E3-1`** | `packages/agent_kernel/pubspec.yaml` および `packages/agent_kernel/lib/**/*.dart` | 1. `pubspec.yaml` に `http:`, `win32:`, `yaml:`, `html:`, `agent_drivers:`, `agent_runtime:`, `agent_acp:` の部分文字列がないこと。<br>2. コード（行頭コメント除去後）に `import 'dart:ffi'`, `import 'dart:mirrors'`, 上記パッケージ import, `\bHttpClient\b\|\bHttpServer\b`, および **`(?<![.\w'])\bstdout\b(?![\w'])`** が 1 件もマッチしないこと。 | - **文字列リテラル内の `stdout` 罠**: `(?<![.\w'])\bstdout\b(?![\w'])` はシングルクォート直結の `'stdout'` は除外するが、**ダブルクォート `"stdout"` やスペース区切りの英文文字列 `'redirect stdout to stderr'` にはマッチしてテスト失敗になる**。`agent_kernel/lib` 内のエラー文・説明文・インラインコメントでは裸の単語 `stdout` や `HttpClient` / `HttpServer` を使わないこと（プロンプト定数は `agent_runtime/lib/src/prompts/` に置く）。 |
| **`E3-2`** | ① `agent_runtime/lib/src/child_isolate_bootstrap.dart`<br>② `agent_runtime/lib/src/sub_agent_worker.dart`<br>③ `agent_drivers/lib/src/jj/jj_driver.dart` | ①・②（コメント含む生文字列）に `'JjDriver'` および `'jj_driver'` が含まれないこと。<br>③（コメント含む生文字列）に対する **`RegExp(r'final\s+AsyncMutex\s+_mutex\b').allMatches(jjDriver)` の件数が厳密に `1` 件（`hasLength(1)`）** であること。 | - ①・②には doc コメントであっても `JjDriver` / `jj_driver` という文字列を書かないこと。<br>- **`JjDriver` への共有ロック注入パターン（`REQ-10`）**:<br>  フィールド宣言は `final AsyncMutex _mutex;` の **1 箇所のみ** とし、コンストラクタ初期化リストで `JjDriver({ ..., AsyncMutex? sharedMutex }) : ..., _mutex = sharedMutex ?? AsyncMutex();` と書く。これにより `final\s+AsyncMutex\s+_mutex\b` マッチ数 `== 1` を完全に維持したまま `JjRepositoryLockRegistry` からリポジトリ単位の共有 `AsyncMutex` を注入できる（`JjRepositoryLockRegistry` 側ではフィールド名を `_locks` 等にし、`final AsyncMutex _mutex` と書かないこと）。 |
| **`E3-3`** | ① `agent_kernel/lib/**`, `agent_drivers/lib/**`, `agent_runtime/lib/**`<br>② `agent_acp/lib/**` のうち **パスに `/cli/` または `/kanban/` を含まない全ファイル**（ただし `json_rpc_peer.dart` と `wire/wire_json_rpc_peer.dart` のみ除外）<br>③ `agent_acp/bin/agent_os_daemon.dart` | 行頭コメント除去後のコードに **`\bstdout\s*\.\s*(write\|writeln\|add\|addStream\|flush\|close)\b\|:\s*stdout\b`** がマッチしないこと（`agent_os_daemon.dart` のみ `output: stdout` と `stdout.flush()` の 2 行だけ許可）。 | - **`acp_cli_client context inspect`（`REQ-05`）および `/skills`, `/growth` 等の配置場所**: CLI 向けの標準出力フォーマッタやサブコマンドランナー（`out ?? stdout` や `stdout.writeln` を含むコード）は、必ず **`packages/agent_acp/lib/src/cli/` 配下**（または `bin/acp_cli_client.dart`）に配置すること。`packages/agent_acp/lib/src/` 直下に置くと `E3-3` スキャン対象に入り即違反となる。また名前付き引数デフォルト等で `: stdout` と書くと `:\s*stdout\b` にマッチするため、`cli/` 外では一切使わないこと。<br>- デーモン・ドライバ・ランタイム側の診断警告はすべて `stderr.writeln(...)` へ出力すること。 |
| **`E3-4`** | `agent_acp/bin/acp_kanban_app.dart` および `agent_acp/lib/src/kanban/**/*.dart` から辿れる**全推移的 import 先ファイル** | 1. 推移的 import に `package:agent_kernel*`, `package:agent_drivers*`, `package:agent_runtime*`, `package:agent_acp/agent_acp.dart` が **0 件** であること（訪問ファイル数 `>= 8`）。<br>2. `kanban_ui_assets.dart` に `https?://` が **0 件**（SVG `xmlns` やコメント含む）。<br>3. `kanban_server.dart` が `InternetAddress.loopbackIPv4` を含み `anyIPv4` / `0.0.0.0` を含まないこと。 | - Phase 1〜3 で `packages/agent_acp/lib/src/wire/*` に共通ヘルパを追加する場合、そこから `agent_kernel` / `agent_drivers` / `agent_runtime` や `agent_acp.dart` を絶対に import しないこと（1 本でも繋がると `acp_kanban_app` の推移的グラフに混入して `E3-4` が失敗する）。 |
| **`E3-5`** & **AOT 単体起動** | `bin/{agent_os_daemon,acp_cli_client,acp_kanban_app}.dart`, `lib/src/cli/acp_cli_runner.dart`, `lib/src/kanban/kanban_cli_runner.dart` ＋ ビルド済み 3 `.exe` | 1. 生ファイル全文（`--help` 文言・コメント含む）に `allow[-_]?private[-_]?ip`, `disable[-_]?ssrf`, `no[-_]?ssrf`, `inject[-_]?crash`, `fault[-_]?inject`, `crash[-_]?inject` が **0 件**。<br>2. `PATH` から `dart` と `mise` を完全除外した環境で 3 `.exe` の `--help`、`agent_os_daemon.exe` の引数なし `initialize` 往復、`acp_kanban_app.exe` の `KANBAN_READY` 起動がすべて成功すること。 | - CLI のヘルプ文字列やコメント内にも禁止語（例: `"no-ssrf"` 等）を含めないこと。<br>- `acp_cli_client.exe context inspect` は `dart` が `PATH` に無い単体 AOT 環境でも動作するよう、`acp_cli_client` プロセス内での直接実行または隣接 `agent_os_daemon.exe` の `_fm_agent_os/context_inspect` RPC 呼び出しで完結させ、`dart run` に依存させないこと。<br>- `agent_os_daemon.exe` は `--bot-home` 未指定（引数なし）でも従来どおり起動・`initialize` 応答できる状態を維持すること。 |

### 3.3 7 パッケージ再編後の依存グラフと `E3-1`〜`E3-5` 現行対象範囲（`2026-12-03` 更新）

`2026-12-03` の 7 パッケージ再編後（`agent_wire <- agent_kernel <- agent_domain <- agent_drivers <- agent_runtime <- agent_acp` および `agent_workbench -> agent_wire`、`stage3_architecture_and_purity_test.dart` 8/8 pass 確認済み）、純度検査の対象境界は以下の通り拡張されている。

- **`E3-1`（純粋基盤 3 層）**:
  - `packages/agent_wire`（`path` 依存のみ）、`packages/agent_kernel`（Ring 0 TCB：`agent_domain` 依存 0 件、`lib/` 内 `dart:io` import は `vfs_namespace.dart` の読取専用シンボリックリンク／NTFS ジャンクション実体解決のみ唯一例外）、`packages/agent_domain`（8 上位ドメイン要素分離先：`dart:io` import 0 件、`stdout` 0 件）の 3 パッケージに純度制約を適用する。
  - なお `ExecutionPriority` は `pcb.dart` / `syscall_gate.dart` が直接参照するため `agent_kernel` に残留し、`AuditLogger` / `IoPayloadCapper` の具体ファイル書込実装（`FileAuditLogSink` / `FilePayloadSpillBackend`）は `agent_drivers` へ分離された。
- **`E3-2`（`JjDriver` 単一ミューテックス）**: 生 `jj` 実行は `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart` に単一集約され、ホスト側の単一 `JjDriver._mutex` 直列化と子 Isolate 非複製を維持する。
- **`E3-3`（`stdout` 単一境界）**: デーモン／エンジン経路で `stdout` 出力を許可する単一 JSON-RPC ピア実装は `packages/agent_wire/lib/src/json_rpc_peer.dart`（および `agent_acp/bin/agent_os_daemon.dart` の初期化渡し）へ一本化された。
- **`E3-4`（`agent_workbench` Pure-Wire 二段強制）**: `packages/agent_workbench/pubspec.yaml` のエンジン 5 パッケージ非依存＋推移的 import 0 件、`packages/agent_acp` に `acp_kanban_app` 転送シムなし、`packages/agent_workbench/web/**` および生成済み `kanban_ui_assets.dart` 内の外部 `https?://` 0 件、`kanban_server.dart` の `loopbackIPv4` 限定を検査する。
- **`E3-5`（CLI バックドア語ゼロ）**: `packages/agent_acp/bin/{agent_os_daemon,acp_cli_client}.dart`、`packages/agent_acp/lib/src/cli/**/*.dart`（4 分割後全モジュール）、`packages/agent_workbench/bin/acp_kanban_app.dart`、`packages/agent_workbench/lib/src/kanban_cli_runner.dart` を対象とする。

---

## 4. 未確認事項と再確認条件

- **未確認事項**:
  - Windows 上で物理的に異なるドライブレター間（例: `C:\` の Bot ホームから `E:\` 上のパスを指定）で `jj workspace add` を実行した際に `jj 0.47.1` が出力する `.jj/repo` 文字列の実機生成確認は未実施である（ただし `E:\...`・`E:/...`・`\\?\E:\...` の 3 種類の絶対パスポインタを模擬生成し、§1.2 の解決ロジックですべて同一正規化キーへ解決できることは実測確認済み）。
  - （※当初未確認だったビルド済み `agent_os_daemon.exe` プロセスの実終了・別 PID 再起動を挟んだ `needs_input` Resume E2 一連動作は、`2026-11-29` に実バイナリ `build/agent_os_daemon.exe` の `pid1 != pid2` 再起動＋`sys_tx_squash` 完走として実測確認済み。）
- **再確認トリガー**:
  - Jujutsu (`jj`) のマイナーバージョン更新時（`0.47.x` → `0.48+` での `.jj/repo` ポインタ仕様や `%APPDATA%\jj\repos` メタデータ仕様変更有無）。
  - `stage3_architecture_and_purity_test.dart` の検査ルール拡張時、または新規 LLM プロバイダ追加時の `rawReasoningDetails` 型構造確認。
