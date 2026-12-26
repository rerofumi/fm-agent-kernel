# 42. 詳細設計 — `packages/agent_decision`・未設定 `0 tok`・参照渡し `evaluate`/`rank`・ACL・減衰委譲（`42_spec_decision_service_and_security.md`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象 REQ**: `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` (AC2)
- **定義する設計項目**: `[D-3006]`〜`[D-3011]`
- **対象パッケージ**: `packages/agent_decision`（新規 14 パッケージ目）, `packages/agent_runtime`（Ring 0 `packages/agent_kernel/` 変更 **0 行**）

---

## 1. `packages/agent_decision` 新設・未設定 `0 tok` 保証・ソフトフォールバック（`REQ-03`）

D-3006: 新規 Ring 1 パッケージ `packages/agent_decision`（14 パッケージ目）新設・最小権限マウント・未設定時 `0 tok` 保証・実行時ソフトフォールバック

- **対応 REQ**: `REQ-03` (AC1, AC2, AC3, AC4)
- **対象ファイル**:
  - `packages/agent_decision/pubspec.yaml`（新規）
  - `packages/agent_decision/lib/agent_decision.dart`（新規）
  - `packages/agent_decision/lib/src/decision_system_service.dart`（新規）
  - `packages/agent_decision/lib/src/decision_availability_resolver.dart`（新規）

### 1.1 パッケージ境界と最小権限マウント

1. **依存 DAG（`E3-6` 厳守）**:
   - `packages/agent_decision/pubspec.yaml` の依存は `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `crypto`, `glob`, `http`, `path` のみとし、他の全 6 Ring 1 パッケージ（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`, `agent_conference`, `agent_mcp_hub`）への依存は **`0` 件** とする。
2. **最小権限マウントと冪等 `dispose()`**:
   - `DecisionSystemService implements SystemService`:
     - `mountWith({required ServiceHostCore core, required ServiceHostWorkspace workspace, required ServiceHostRuntime runtime})` を公開し、`onMount(SystemServiceHost host)` から委譲する。**`ServiceHostExtensions` は一切参照・保持しない**。
     - コンストラクタはテスト用 DI として `DateTime Function()? clock`, `http.Client? httpClient`, `DnsLookupCallback? dnsLookup`, `Map<String, String>? processEnvironment` を受け取る。
     - `dispose()` は `_disposed` フラグで冪等とし、所有 `http.Client` のクローズと `ServiceHostRuntime` 側の内部評価ポート登録解除（`[D-3012]`）を行う。

### 1.2 未設定・資格情報欠落時の「悪影響ゼロ（`0 tok`・0 HTTP）」ローカル判定

`DecisionAvailabilityResolver.inspectOffline({required String cwd, String? agentHomeDir, ModelsConfig? preloadedConfig, LlmEnvLoader? preloadedEnvLoader, Map<String, String>? processEnvironment})` は **HTTP 通信 `0` 回**（ローカルファイル／環境変数参照のみ）で可用性を判定する。以下のいずれかに該当する場合は `available: false` とし、`DecisionSystemService.contributeToSession` は **`ServiceSessionContribution.empty`** を返す：

1. セッションフェーズが `SessionRunPhase.bootstrap` / `retrospective` / `memoryConsolidate` の場合（`[D-3010]`）。
2. `modelsConfig.decision == null`（`"decision"` 未指定、または構文／型エラー／生 `"apiKey"` 直書きにより `[D-3001]` で Fail-Safe 無効化済み）。
3. `modelsConfig.decision!.enable == false`。
4. `decision.model.provider == LlmProviderId.nousPortal`（Decisions API 非対応プロバイダ）。
5. `modelsConfig.forProvider(decision.model.provider).enable == false`（対象プロバイダ自体が無効化されている場合）。
6. 必要な API キー環境変数が未設定の場合：
   - `decision.apiKeyEnv != null` のとき: 当該環境変数名が `envLoader`（または指定 `processEnvironment`）で非空値を持たない。
   - `decision.apiKeyEnv == null` のとき: `ProviderEndpointRegistry.specFor(provider).requiresApiKey == true`（`ollama-cloud`, `openrouter`, `openai`, `gemini`）であり、標準 `apiKeyEnvVars(provider)` のいずれも非空値を持たない。
7. 実効 `baseUrl` が未設定（例: `openai-compat` で `decision.baseUrl`・`providers.openai-compat.baseUrl`・`OPENAI_COMPAT_BASE_URL` すべて未設定）、または静的 URL 検査（非 `http`/`https`、`userInfo` 含有、リテラル未指定 IP `0.0.0.0/8`/`::`・リンクローカル `169.254.0.0/16`/`fe80::/10`・マルチキャスト `>=224.0.0.0`/`ff00::/8`）で拒否される場合。

`ServiceSessionContribution.empty` により、`'svc:decision'` Capability が付与されないため：
- Segment 0 ツールスキーマ増分 **`0 tok`**・`[Available System Services]` 索引増分 **`0 tok`**（`decision` 行非出力、`[D-3011]` で `context inspect` も `0` 報告）。
- `sys_service_list` に `decision` が現れず（LLM の空振り呼び出し `0` 回）、直接 `sys_service_call(service: 'decision', ...)` を呼んでも Ring 0 Stage 2 が `EPERM: CAPABILITY_DENIED` で遮断する。
- セッション生成・プロンプト実行・終了の全過程で Decision 向け HTTP 通信が **`0` 回** となる。

### 1.3 実行時到達不能・一時障害時のソフトフォールバック契約

設定有効セッションにおいて実行時に以下の到達不能・一時障害が発生した場合、デーモンやターンを決してクラッシュさせず、**`recoverable: true`** と標準探索ツールへの具体的なフォールバック `hint` を付与した `SyscallError` を返す：

- 対象エラー: 接続失敗（`PROVIDER_UNREACHABLE`）、タイムアウト（`PROVIDER_TIMEOUT`）、DNS 解決失敗（`DNS_LOOKUP_FAILED`）、HTTP `429`（`RATE_LIMITED`）、HTTP `5xx`（`PROVIDER_ERROR`）、およびモデル未 pull／未検出（HTTP `404` 応答本文に `not found` / `pull` 等を含む `MODEL_NOT_FOUND`）。
- 付与する共通 `hint`:
  `'Decision model evaluation is temporarily unavailable. Fall back to standard read-only tools (sys_grep, sys_glob, sys_read_lines, sys_jj_diff) to continue your task without retrying decision repeatedly.'`
- なお、設定不備や不正入力に起因する恒久エラー（`nous-portal` 指定 `UNSUPPORTED_DECISION_PROVIDER`、Vision 非対応モデルへの画像送信 `VISION_NOT_SUPPORTED`、SSRF 拒否 `SSRF_BLOCKED_*`、ACL 拒否 `EACCES`/`EPERM`、質問 `refusal`）は `recoverable: false`（同じく標準ツール案内 `hint` 付き）を維持し、無駄な再試行を抑止する。

---

## 2. `discoverable` 2 コマンド（`evaluate` / `rank`）と意味的データダイオード応答（`REQ-03`, `REQ-04`）

D-3007: `discoverable` 2 コマンド（`evaluate` / `rank`, `direct: 0`）の JSON Schema・`example`・意味的データダイオード応答・決定論的スコアリング

- **対応 REQ**: `REQ-03` (AC3), `REQ-04` (AC1, AC2, AC3)
- **対象ファイル**:
  - `packages/agent_decision/lib/src/syscalls/decision_command_specs.dart`（新規）
  - `packages/agent_decision/lib/src/evaluation/decision_rank_batcher.dart`（新規）

### 2.1 `ServiceManifest` と共通コマンド属性

- `serviceId`: `'decision'`、`version`: `'1.0.0'`
- `description`: `'Context-free multi-question rubric scoring and bulk candidate ranking over VFS files/globs, own-session io_spill logs, jj diff, and PNG/JPEG/WebP images via calibrated Decisions / System One models.'`
- `whenToUse`: `'Filtering many candidate files/logs/diffs or scoring structured rubrics and screenshots without loading raw contents into your context window (evaluate, rank).'`
- `commands`: `[evaluateCommandSpec, rankCommandSpec]`
  - 両コマンド共通:
    - `exposureTier: ServiceExposureTier.discoverable`（`direct: 0`, `discoverable: 2`, `hidden: 0`、Segment 0 の動的書き換え一切なし）
    - `effect: ServiceCommandEffect.read`, `requiredRight: CapRight.read`, `opensPassGateOnMutation: false`
    - `evaluatePolicy: (_, _, _) async => RingDecision.allow`（無承認 Read-Only 実行）
    - `exposurePolicy`: `SyscallExposurePolicy(minStage: 1, allowedInBootstrapPhase: false, allowedInRing2: true, allowedInRing3: true, allowedInWebResearcher: false, allowedInConsultSession: true, allowedInGroupChat: true, opensPassGateOnMutation: false)`
    - JSON ラウンドトリップ可能な厳密 `inputSchema`（`type: 'object'`, **`additionalProperties: false`** — **`baseUrl`, `apiKey`, `apiKeyEnv`, `model` 等の接続・認証引数は一切公開しない**）および非 `null` の `example` を持つ。

### 2.2 `evaluate`（単一対象への多問一括評価・Rubric 採点）

1. **`inputSchema` 構造**:
   - `target` (`object`, 必須, `additionalProperties: false`): `kind` で識別する評価対象参照：
     - `vfs_file`: `{kind: 'vfs_file', path: string, startLine?: int (>=1), endLine?: int (>=startLine)}`（1 ファイル最大 `128 KiB` UTF-8）
     - `vfs_files`: `{kind: 'vfs_files', paths: string[1..16]}`（各ファイル `<= 128 KiB`、合計 `<= 256 KiB` UTF-8）
     - `io_spill`: `{kind: 'io_spill', path: string, startLine?: int, endLine?: int}`（自セッション `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt` 限定、最大 `256 KiB` UTF-8）
     - `jj_diff`: `{kind: 'jj_diff', paths?: string[1..32]}`（作業コピー `@` の差分、最大 `256 KiB` UTF-8）
     - `vfs_image`: `{kind: 'vfs_image', path: string}`（PNG/JPEG/WebP）
     - `media`: `{kind: 'media', mediaId: string}`（自セッション所属 `img_...`）
     - `inline`: `{kind: 'inline', text?: string, data?: object}`（どちらか一方必須、UTF-8 シリアライズ後 `<= 64 KiB`）
   - `images` (`array<object>`, 任意, `0..4` 件): テキスト `target` と併用できる追加画像参照（各要素 `{kind: 'vfs_image', path: string}` または `{kind: 'media', mediaId: string}`。`target` 自体が画像の場合と合算して合計最大 **`4` 枚**・単一画像一般 **`<= 5 MiB`**［`ollama-cloud` 時 **`<= 4 MiB`**］・合計 **`<= 12 MiB`**）。
   - `questions` (`array<object>`, 必須):
     - 総質問数上限: 画像なし時 **`1..128` 問**、画像あり時 **`1..64` 問**（画像再送コスト爆発防止。超過時は `EINVAL: TOO_MANY_QUESTIONS` + 絞り込み `hint`）。
     - 各要素（`id` 一意必須、`instructions` 非空必須）:
       - `type == 'predicate'`: 任意 `trueDescription`, `falseDescription`
       - `type == 'choice'`: 必須 `options`（`Map<String, String?>`, `2..255` 個）
       - `type == 'score'`: 必須 `levels`（`Array<String | {label: string, description?: string}>`, `2..255` 段階）
   - `example`: `{'target': {'kind': 'vfs_file', 'path': '/workspace/README.md'}, 'questions': [{'id': 'mentions_architecture', 'type': 'predicate', 'instructions': 'Does this file describe the system architecture?'}]}`
2. **成功応答 JSON（意味的データダイオード：自由記述テキスト `0` 文字）**:
   ```json
   {
     "model": "local-ollama/d3:4b",
     "target": {
       "kind": "vfs_file",
       "path": "/workspace/packages/agent_drivers/lib/src/llm/models_config.dart",
       "startLine": 1,
       "endLine": 120,
       "byteLength": 4120
     },
     "imageCount": 0,
     "questionCount": 2,
     "answers": {
       "has_decision_schema": {
         "type": "predicate",
         "probability": 0.98
       },
       "code_clarity": {
         "type": "score",
         "score": 2.75,
         "normalizedScore": 0.916667,
         "scaleMax": 3,
         "probabilities": {"0": 0.0, "1": 0.05, "2": 0.15, "3": 0.8},
         "confidence": 0.84
       }
     },
     "usage": {
       "promptTokens": 1180,
       "completionTokens": 0,
       "totalTokens": 1180,
       "cachedTokens": 0,
       "uncachedPromptTokens": 1180,
       "costMicroUsd": 0,
       "httpRequests": 1
     }
   }
   ```
   - **検疫不変条件**: 応答 JSON には対象ファイルの生テキスト抜粋・diff 行・エラーメッセージ断片・`score` のラベル自由文・モデル生成自由文を **1 文字も含めない**。

### 2.3 `rank`（複数候補の一括ランキング選別）

1. **`inputSchema` 構造**:
   - `candidates` (`object`, 必須, `additionalProperties: false`):
     - `vfs_glob`: `{kind: 'vfs_glob', pattern: string, subpath?: string, maxCandidates?: int (1..64, default 32)}`
     - `vfs_files`: `{kind: 'vfs_files', paths: string[1..64]}`
     - `io_spill_chunks`: `{kind: 'io_spill_chunks', path: string, linesPerChunk?: int (20..1000, default 200)}`（自セッション `io_spill` ファイルを最大 `64` チャンク、`<= 2 MiB` まで分割）
     - `images`: `{kind: 'images', items: Array<{kind: 'vfs_image', path} | {kind: 'media', mediaId}> (1..16)}`（合計画像サイズ `<= 12 MiB`）
   - `criterion` (`object`, 必須, `additionalProperties: false`):
     - `type`: `'predicate'`（既定）または `'score'`
     - `instructions`: 非空文字列
     - `trueDescription` / `falseDescription`（`predicate` 用任意）または `levels`（`score` 用必須、`2..10` 段階）
   - `topK`: 任意整数（既定 `10`, 範囲 `1..64`）
   - `minScore`: 任意数値（既定 `0.0`, 範囲 `0.0..1.0`）
   - `example`: `{'candidates': {'kind': 'vfs_glob', 'pattern': 'packages/**/*.dart', 'maxCandidates': 20}, 'criterion': {'type': 'predicate', 'instructions': 'Does this file implement model catalog filtering?'}, 'topK': 5}`
2. **バッチパッキング・上限防御・決定論的ソート**:
   - `vfs_glob` の候補ファイル数が `maxCandidates`（最大 `64`）を超えた場合、または `io_spill_chunks` のチャンク数が `64` を超えた場合は、暗黙切り捨てによる見落としを防ぐため `EINVAL: TOO_MANY_CANDIDATES`（`recoverable: true`、`subpath` / `pattern` / `linesPerChunk` の調整 `hint` 付き）を返す。
   - `vfs_glob` 走査中に遭遇したバイナリ／非 UTF-8 ファイルおよび `128 KiB` 超過ファイルは失敗にせず `skippedCount`（`skippedReasons: {binaryOrNonUtf8, oversized}`）に計上して安全にスキップする（明示 `vfs_files` 指定時の不正／超過は Fail-Closed エラー）。評価可能な候補が `0` 件の場合は `0` HTTP で `evaluatedCount: 0, results: []` を正常返却する。
   - **バッチパッキング**: テキスト候補群は 1 HTTP リクエストあたり「最大 `16` 候補 かつ 合計テキスト `<= 48 KiB` かつ `<= effectiveMaxQuestionsPerCall`」の単位で `state: {"candidates": {"c0": {"id": "c0", "content": ...}, ...}}` にまとめ、各候補に対する独立質問 `c0`, `c1`, ... を単一フォワードパスで並列評価する（単独で `> 48 KiB`〜`<= 128 KiB` の候補は 1 候補 1 リクエスト；`images` 候補は画像混線防止のため 1 画像 1 リクエスト）。いずれかのバッチが失敗した場合は部分結果を返さず Fail-Closed エラーとする。
   - **スコア正規化と決定論的タイブレーク**:
     - 各候補の `score` ∈ `[0.0, 1.0]` は、`predicate` 時は `probability`、`score` 時は `normalizedScore`（併せて `rawScore` を数値で添付）。
     - `score >= minScore` でフィルタ後、① `score` 降順、② 同値（`|a - b| < 1e-12`）時は候補の正規化キー（`path ?? mediaId` の辞書昇順 → `startLine ?? 0` 昇順 → 入力順インデックス昇順）で決定論的にソートし、先頭 `topK` 件を `rank: 1..K` として返す（生本文・抜粋は **0 文字**）。

---

## 3. VFS Path ACL・自セッション `io_spill`・`jj diff`・画像／`mediaId` セキュリティ境界（`REQ-04`, `REQ-05`）

D-3008: VFS Path ACL 完全強制・自セッション専用 `io_spill` リーダー・`jj diff` ロック＆ACL 整合・VFS 画像 EXIF 除去＆自セッション `mediaId` 所属検証

- **対応 REQ**: `REQ-04` (AC1), `REQ-05` (AC1, AC2)
- **対象ファイル**:
  - `packages/agent_decision/lib/src/resolvers/decision_target_resolver.dart`（新規）
  - `packages/agent_decision/lib/src/resolvers/own_session_io_spill_reader.dart`（新規）

### 3.1 入力種別ごとの Fail-Closed 検問規則（ドライバ送信前 100% 完結）

1. **一般 VFS ファイル・画像・`glob`（`checkProtected: true, checkSymlinks: true` 一切不変）**:
   - すべての `vfs_file`, `vfs_files`, `vfs_image` パスは `execContext.pcb.namespace.resolveVirtualPath(rawPath, allowRoot: false, checkProtected: true, checkSymlinks: true)` で解決し、`resolved.isSkillsMount` 時は `FsSearchOps.checkSkillsReadAccess(resolved: resolved, effectiveNamespace: execContext.pcb.namespace, cspace: execContext.pcb.cspace)` を強制する。
   - これにより `.env*`, `.jj`, `.git`, `.agent_os`（一般経路）, Bot Mode 他ペルソナの `deniedSubpaths`（`/workspace/profiles/<other>/MEMORY.md`・`journal` 等）, Ring 3 子プロセスの `allowedWorkspaceSubpaths` 外, ワークスペース外, シンボリックリンク／ジャンクション脱出は **1 バイトも読み取らず `EACCES` / `EPERM`（`recoverable: false`）** で遮断される。
   - `vfs_glob` は `FsGlobMatcher.validatePatternSafety` → `resolveVirtualPath(effectiveSubpath, allowRoot: true, checkProtected: true, checkSymlinks: true)` → `FsGlobMatcher.collectWorkspaceFiles(baseRes, namespace: execContext.pcb.namespace)` を使用し、保護パス・`deniedSubpaths`・範囲外サブパス・symlink を自動除外（ドライバ送信 0 件）する。テキスト読取はすべて `Utf8TextGuard`（NUL バイトおよび不正 UTF-8 検査）を通す。
2. **自セッション専用 `io_spill` リーダー（`OwnSessionIoSpillReader`）**:
   - Ring 0 `VfsPathNormalizer.protectedSegments`（`'.agent_os'`）は **1 行も緩めない**。`target.kind == 'io_spill'` または `candidates.kind == 'io_spill_chunks'` のときのみ本リーダーを使用する。
   - `callerSafeSessionId = sanitizeSinglePathSegment(execContext.context.sessionId, fallback: '_')` を算出し、空または `'_'` の場合は `EPERM: IO_SPILL_SESSION_UNAVAILABLE` で拒否する。
   - 入力仮想パス（`\` → `/` 正規化後、`..` セグメントおよび NUL 文字を含む場合は即拒否）が `^/workspace/\.agent_os/io_spill/([^/]+)/([A-Za-z0-9._-]+\.txt)$` に厳密一致することを検証する。
   - 第 1 キャプチャ群 `<dirSession>` が **`callerSafeSessionId` と一致しない場合**（他セッションの `io_spill`）、または `.agent_os/models.json`・`.agent_os/.env`・`.agent_os/audit/*` 等を指す場合は、無条件で **`EACCES` / `EPERM: IO_SPILL_ACCESS_DENIED`（`recoverable: false`）** を返す。
   - スピル保存先ルート `<root>` および `PayloadSpillBackend` 解決は `BootstrapDriverWiring.wire`（`[D-803]`）の実配線と厳密に一致させる。現行実装では `IoPayloadCapper` と `FilePayloadSpillBackend` の保存先は `sessionContext.bootstrap.workspaceHostRoot`（Mode C では外部リポジトリ `<externalRepo>`）ではなく `stateRootDir`（Mode B / Mode C では `<botHome>`、Mode A では `<targetWorkspaceDir>`）であり、実ファイル `<stateRootDir>/.agent_os/io_spill/<safeSessionId>/<file>.txt` に対して仮想パス `/workspace/.agent_os/io_spill/<safeSessionId>/<file>.txt` が返される。したがって `final ioCapper = sessionContext.bootstrap.ioCapper; final spillBackend = ioCapper.spillBackend;` から以下の順で解決する：
     - `spillBackend is InMemoryPayloadSpillBackend`（単体テスト注入時）: 上記の仮想パス正規表現一致および `<dirSession> == callerSafeSessionId` 検問を通過した後、`spillBackend.spilledFiles[normalizedVirtualPath]` からオンメモリで取得する（未存在時は `ENOENT: IO_SPILL_NOT_FOUND`、`recoverable: false`；サイズ上限はホスト読取と同一の `evaluate` 単一 `<= 256 KiB` / `rank` `io_spill_chunks` 合計 `<= 2 MiB` を適用）。
     - `spillBackend is NoopPayloadSpillBackend`（スピル無効構成）: ホストディレクトリを探索せず Fail-Closed で `ENOENT: IO_SPILL_NOT_AVAILABLE`（`recoverable: false`）を返す。
     - `spillBackend is FilePayloadSpillBackend`（本番 Mode A / B / C 既定）またはその他のホストファイル系バックエンド: 実スピル基底 `<root>` を **`(spillBackend is FilePayloadSpillBackend ? spillBackend.workspaceHostRoot : null) ?? ioCapper.workspaceHostRoot ?? sessionContext.bootstrap.executionRoots.stateRootDir`** の優先順で解決する（`trim()` 後に空文字の場合は `EPERM: IO_SPILL_ROOT_UNAVAILABLE`、`recoverable: false` で拒否；Mode C で `<externalRepo>` を指す `sessionContext.bootstrap.workspaceHostRoot` はスピル基底に使用しない）。
   - ホストファイル読取時は上記 `<root>` 配下の `<root>/.agent_os`、`<root>/.agent_os/io_spill`、`<root>/.agent_os/io_spill/<callerSafeSessionId>`、および対象 `.txt` ファイルの **全 4 階層について `FileSystemEntity.isLinkSync(p) == false`** かつ `FileSystemEntity.typeSync(p, followLinks: false)` が適切なディレクトリ／通常ファイル種別であること（未存在時は `ENOENT: IO_SPILL_NOT_FOUND`、symlink または想定外種別時は `EPERM: IO_SPILL_ACCESS_DENIED`、いずれも `recoverable: false`）と `p.isWithin(sessionSpillDir, fileHostPath)` を確認してから、サイズ上限および `Utf8TextGuard` 検査を通して UTF-8 として読み取る。
3. **`jj diff` 参照のワークスペース解決・ロック整合・`deniedSubpaths` ハンク除去**:
   - `!execContext.pcb.namespace.isWorkspaceMounted`（`WebResearcher` 等）は `EPERM` で拒否する。
   - `targetRepoPath = execContext.pcb.jjWorkspaceRoot ?? sessionContext.bootstrap.workspaceHostRoot`（隔離 `WorkspaceWorker` / `ConflictResolver` 子プロセスならその子自身の `ws-<pid>` の差分、通常ならセッションワークスペースの差分）。
   - 明示 `paths` フィルタ指定時は全要素を `execContext.pcb.namespace.resolveVirtualPath(..., checkProtected: true, checkSymlinks: true)` で事前検問し、非許可パスが含まれれば `EACCES` / `EPERM` で即拒否する。
   - `sessionContext.bootstrap.jjDriver.diff(rev: '@', paths: validatedPaths, namespaceOverride: execContext.pcb.namespace, repositoryPath: targetRepoPath, forceIgnoreWorkingCopy: execContext.pcb.ring == ProtectionRing.ring3 && !execContext.pcb.hasIsolatedJjWorkspace)` を呼び出して共有 `JjRepositoryLockRegistry` ミューテックス下で安全に取得する。さらに `paths` 省略時でも unified diff のファイル単位セクションを走査し、`execContext.pcb.namespace` で許可されない仮想パス（`deniedSubpaths`・`allowedWorkspaceSubpaths` 外・保護パス）の diff セクションを完全除外してから評価へ渡す。
4. **VFS 画像のオンメモリ EXIF 除去と自セッション `mediaId` 所属検証**:
   - **`vfs_image`**: 上記 VFS Path ACL 通過後、`FileStat.size` が上限（`ollama-cloud` 時 `4 MiB`、その他 `5 MiB`、リクエスト合計 `12 MiB`）以内であることを確認してから読み込み、`PureDartImageSanitizer.detectMimeType(bytes)` で実マジックバイト（`image/png` / `image/jpeg` / `image/webp`）を判定して **`PureDartImageSanitizer.validateAndStrip`** をオンメモリ実行する（GIF / APNG / アニメ WebP / 音声 / 破損 / 寸法超過 `> 4096px`・`> 16 MP` は `EINVAL` `recoverable: false` で拒否、EXIF/XMP/tEXt/COM 完全除去済み `strippedBytes` のみを使用、`FileMediaBlobStore` への永続化なし）。
   - **`media` (`mediaId`)**:
     - `execContext.pcb.profile == ProcessProfileId.webResearcher` は `EPERM: MEDIA_ACCESS_DENIED`（`recoverable: false`）で即拒否。
     - **`MediaBlobStore.readBlob` を呼ぶ前に必ず自セッション所属を検証する**: `execContext.pcb.memory.historySegment.turns`、同一 `KernelBootstrap` 内の親ルート `sessionContext.bootstrap.pcb.memory.historySegment.turns`、および `sessionContext.bootstrap.dirtySwapBackend`（`sessionId: execContext.context.sessionId` の全 PID スワップページ）から `img.mediaId == mediaId` となる `ImageAttachmentRef` を探す。
     - 見つからない場合（他セッションの `mediaId` や未知 ID）は `MediaBlobStore` に一切アクセスせず **`EPERM` / `ENOENT: MEDIA_NOT_IN_CONTEXT_HISTORY`（`recoverable: false`）** で拒否する。一致した場合のみ当該セッションの `contextId`（`sessionContext.sessionKey?.contextId ?? 'session:${sessionContext.bootstrap.sessionId}'`）で `mediaBlobStore.readBlob` を呼び出しサイズ上限を確認する。

---

## 4. `QuotaLedger` 会計・メイン会話トークンアンカー保護・監査帰属（`REQ-05`）

D-3009: `QuotaLedger` 会計・メイン会話トークンアンカー絶対非更新・単一 `SyscallGate` 通過と構造化監査帰属

- **対応 REQ**: `REQ-05` (AC4)
- **対象ファイル**:
  - `packages/agent_decision/lib/src/syscalls/decision_command_specs.dart`

### 4.1 会計・アンカー保護・監査の不変条件

1. **事前残量検査と `finally` 累積計上**:
   - ハンドラ開始時および複数 HTTP チャンク間の `beforeChunkQuotaCheck` において、`execContext.pcb.quotaUsage.checkBeforeSyscall(execContext.pcb.quota)`（および累積 `accumulatedUsage` 加算後のトークン／コスト上限超過検査）を行い、超過時は追加 HTTP を止めて `EDQUOT` を返す。
   - HTTP 実行ブロックの `finally` において、完了済みチャンクの `accumulatedUsage` が非ゼロであれば（途中チャンク失敗やキャンセル時も含め）必ず 1 回だけ **`execContext.pcb.quotaUsage.recordUsage(tokens: accumulatedUsage.totalTokens, uncachedPromptTokens: accumulatedUsage.uncachedPromptTokens, costMicroUsd: accumulatedUsage.costMicroUsd)`** を呼び出す。
   - Ring 3 子プロセス（`Explorer`, `WorkspaceWorker`, `ConflictResolver`）での消費分は子 PCB の `quotaUsage` に記録され、子終了時に既存の `QuotaLedger.settleChildExit(parent: parent, child: childPcb)` で親 PCB へ自動精算される。
2. **`pcb.memory.recordActualPromptTokensAnchor` の絶対非呼び出し**:
   - Decisions API の入力はメイン会話コンテキスト（Segment 0/1/2）とは無関係な外部ファイル・画像ペイロードであるため、**`pcb.memory.recordActualPromptTokensAnchor` は絶対に呼び出さない**（`packages/agent_decision` 全体で同メソッドへの参照 `0` 件）。これによりメイン会話 `ContextPager` のトークン推定アンカー破壊を構造的に根絶する。
3. **単一 `SyscallGate` クオータ消費と `syscalls.jsonl` 帰属**:
   - エージェント呼び出しは `sys_service_call(service: 'decision', command: 'evaluate' | 'rank', args: ...)` として Ring 0 `SyscallGate` を 1 回だけ通過するため、1 コマンド呼び出しあたりの syscall 回数消費は厳密に `1` 回となり、構造化監査ログ `syscalls.jsonl`（および `kernel.syscall.audited`）に `serviceId: 'decision'`, `serviceCommand: 'evaluate' | 'rank'` が自動記録される。

---

## 5. 許可 Ring／セッション範囲への汎用減衰委譲と非許可領域遮断（`REQ-05`）

D-3010: Ring 2・非 `WebResearcher` Ring 3・`chat:group` / `conference:*`・`consult:*` への汎用 Read-Only 減衰委譲と `WebResearcher` / `Bootstrap` / `Retrospective` / `MemoryConsolidate` 完全遮断

- **対応 REQ**: `REQ-05` (AC3)
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/services/system_service.dart`（`ServiceSessionCompilationContext` オプション環境フィールド追加）
  - `packages/agent_runtime/lib/src/services/service_registry.dart`（Ring 3 減衰 CSpace 派生＆隔離 Read-Only セッション寄与ヘルパ追加）
  - `packages/agent_runtime/lib/src/worker/isolate_worker_host.dart`
  - `packages/agent_runtime/lib/src/worker/child_attempt_launcher.dart`
  - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`
  - `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`

### 5.1 Ring 0 差分 0 行・`E3-6` 準拠（`'decision'` ハードコード 0 件）の汎用委譲機構

`packages/agent_runtime` に特定サービス名 `'decision'` を一切ハードコードせず、`ServiceManifest` / `ServiceCommandSpec.exposurePolicy` と Ring 0 既存の `CapabilityTable.deriveForChild`（`isServiceScope(resourceScope)` 対応済み）を組み合わせて以下の許可／遮断マトリクスを実現する。

| 実行主体 / セッション種別 | `'svc:decision'` (`CapRight.read`) 付与・公開 | 既存 6 サービス（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`）への影響 |
| :--- | :---: | :--- |
| **Ring 2 `LeadAgent`（通常 Task Phase / Mode A・B・C / カード・タスクセッション）** | **許可**（有効設定時） | 変更なし（100% 既存どおり） |
| **Ring 3 `Explorer` / `WorkspaceWorker` / `ConflictResolver`** | **許可**（親 CSpace が `'svc:decision'` を保持している場合のみ `CapRight.read` を減衰派生＋子の Segment 0 に `[Available System Services]` 索引付与） | **一切露出しない**（既存 6 サービスは全コマンドが `allowedInRing3: false` であることを機械検索で確認済み） |
| **Ring 3 `WebResearcher`（隔離ネット調査）** | **完全遮断**（`allowedInWebResearcher: false` により CSpace 非付与・`sys_service_*` スキーマ非公開・IPC 直接呼出も Fail-Closed 拒否） | 変更なし（完全隔離維持） |
| **`chat:group`（人間起点グループ議論）** | **許可**（有効設定時、`allowedInGroupChat: true`） | 変更なし（`kanban` / `shared_board` の既存グループ公開、および `conference_convene` / `mcp_hub` の非公開を 100% 維持） |
| **`conference:*`（`conference_convene` 隔離小会議）** | **許可**（有効設定時、`applyReadOnlyIsolatedSessionContributions` により `CapRight.read` のみ付与） | **一切露出しない**（`conference_convene` の 3 層再帰遮断および他サービスの `isConsultSession` 遮断・Hook 非継承 `[D-2910]` を 100% 維持） |
| **`consult:*`（`sys_ask_persona` 専門相談）** | **許可**（有効設定時、`applyReadOnlyIsolatedSessionContributions` により `CapRight.read` のみ付与＋`personaConsultInstruction` へサービス索引連結） | **一切露出しない**（既存 6 サービスは `isConsultSession: true` で capability 0 件かつ `allowedInConsultSession: false` / `writeCow` のため非公開、Hook V2 `[D-2910]` 隔離も 100% 維持） |
| **`Bootstrap` / `Retrospective` / `MemoryConsolidate` フェーズ** | **完全遮断**（`runPhase != task` で Capability 非付与・スキーマ／索引非表示・ハンドラ先頭でも `EPERM: PHASE_SYSCALL_DENIED`） | 変更なし（完全遮断維持） |

### 5.2 `agent_runtime` の具体的な配線箇所

1. **`ServiceSessionCompilationContext` 拡張**:
   - オプショナル `this.environment` (`Map<String, String>?`), `this.envLoader` (`LlmEnvLoader?`), `this.modelsConfig` (`ModelsConfig?`), `this.runPhaseOverride` (`SessionRunPhase?`) を追加する（既定 `null`）。`ContextInspectionService.inspect` および `AcpBootstrapWiring.customizeBootstrapConfig` から解決済み `envLoader` / `modelsConfig` / `environment` を渡すことで、テスト隔離環境でもホスト環境変数漏れなしに HTTP `0` 回で正確に判定する。
2. **Ring 3 減衰派生（`ServiceRegistry` → `IsolateWorkerHost` → `ChildAttemptLauncher`）**:
   - `ServiceRegistry.deriveAttenuatedChildServiceCapabilities({required ProcessControlBlock parent, required ProcessProfileId profile})`:
     各サービス `sid` について、`cmd.exposureTier != hidden && cmd.exposurePolicy.allowedInRing3 && (profile != ProcessProfileId.webResearcher || cmd.exposurePolicy.allowedInWebResearcher) && !CapabilityTable.stage2ForbiddenChildRights.contains(cmd.requiredRight) && parent.cspace.allowsScopedRight(cmd.requiredRight, requiredScope: 'svc:$sid')` を満たす `cmd.requiredRight` を収集し、非空なら `parent.cspace.deriveForChild(requestedRights: rights, childHandle: CapHandle('cap_child_svc_$sid'), resourceScope: 'svc:$sid', enforceStage2ReadOnlyChildLock: true)` で派生した `CapabilityEntry` を返す。
   - `ChildAttemptLauncher.deriveChildCspaceForSpec` で上記エントリを `childCspace.grant(...)` し、`ChildAttemptLauncher.launchAttempt` で `childServiceIndexProvider?.call(childPcb)` が非空のときのみ子 `PinnedSystemInstruction.instruction` 末尾へ `\n\n$serviceIndexBlock\n` を追加する（未設定時は空文字のため既存プロンプトと 1 バイトも変わらない）。
3. **`consult:*` / `conference:*` 隔離 Read-Only 寄与（`ServiceRegistry.applyReadOnlyIsolatedSessionContributions`）**:
   - `KernelBootstrapConfig.deriveChildSession` 本体の `[D-2910]` 契約（`personaConsult` / `retrospective` で `serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` を `const []` にリセット）は **1 行も崩さない**。
   - `ServiceRegistry.applyReadOnlyIsolatedSessionContributions(KernelBootstrapConfig base, ServiceSessionCompilationContext ctx)`:
     `ctx.isConsultSession == true` で各サービスの `contributeToSession(ctx)` を評価し、当該サービスが `ctx` 下で実行可能な `effect == ServiceCommandEffect.read && requiredRight == CapRight.read && exposurePolicy.allowedInConsultSession && (!ctx.isGroupChatSession || exposurePolicy.allowedInGroupChat)` の非 `hidden` コマンドを 1 件以上持つ場合に限り、`CapRight.read` のみに減衰した `'svc:$sid'` `CapabilityEntry` を抽出し、`base.leadCspace`（存在時）へ `grant` した上で `base.copyWith(serviceRegistry: this, extraServiceCapabilities: readOnlyCaps, appliedServiceIds: ...)` を返す（Hook 3 種や writable 例外は一切付与しない）。
   - `KernelBootstrap.create` 内の `PersonaConsultRunner.consultConfigCustomizer` および `isolatedReadOnlyChildConfigFactory` から本メソッドを呼び出す。
   - 併せて `SessionContextCompiler.buildLeadCSpace`（`customCspace == null && isConsultSession && runPhase == SessionRunPhase.task` 時に `CapRight.read` 減衰サービス権限のみ付与）と `SessionContextCompiler.assembleContextSnapshot`（`(customSystemInstruction == null || isConsultSession)` のとき `serviceIndexBlock` 非空なら末尾連結）を同期する。

---

## 6. `context inspect` サービス索引トークン診断の CSpace 可視性同期（`REQ-03`, `REQ-06`）

D-3011: `ServiceRegistry.buildMountedServicesReport` の CSpace / Schema 可視性同期（未設定時 `context inspect` `0 tok` の厳密一致）

- **対応 REQ**: `REQ-03` (AC2a), `REQ-06` (AC2)
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/services/service_registry.dart`
  - `packages/agent_runtime/lib/src/context_inspection_service.dart`

### 6.1 現行の乖離と修正仕様

- **E3 で確認した現行の挙動**: `ServiceRegistry.buildServiceIndexBlock` は `cspace.allowsScopedRight(cmd.requiredRight, requiredScope: 'svc:$sid')` かつ `isCommandVisibleInSchemaContext(cmd, schemaContext)` を満たすコマンドが 1 件以上あるサービスのみ Segment 0 の `[Available System Services]` に出力する一方、現行 `ServiceRegistry.buildMountedServicesReport`（`service_registry.dart`）は `cspace` が渡されていても `discoverableCount > 0` だけで無条件に `estimatedServiceIndexTokens > 0` を算出していた。
- **修正契約**:
  - `buildMountedServicesReport` に任意引数 `SyscallSchemaBuildContext? schemaContext` を追加する。
  - `cspace == null && schemaContext == null`（デーモン全体 `_fm_agent_os/status` の静的マニフェスト一覧や既存単体テスト）では従来どおり `discoverableCount > 0` で静的見積もりを返す（100% 後方互換）。
  - `cspace != null || schemaContext != null`（`ContextInspectionService.inspect`, `ContextInspectionService.inspectBootstrap`, セッション指定 `_fm_agent_os/status`）では、`buildServiceIndexBlock` と同一条件（非 `hidden`、`schemaContext == null || isCommandVisibleInSchemaContext(cmd, schemaContext)`、`cspace == null || cspace.allowsScopedRight(cmd.requiredRight, requiredScope: 'svc:$sid')`）を満たす `discoverable`（または公開非 `hidden`）コマンドが存在し実際に `[Available System Services]` 索引行が出力されるときのみ `estimatedServiceIndexTokens` を計上し、そうでない場合（Decision 未設定・無効・キー欠落時の `'svc:decision'` 非付与状態）は **`estimatedServiceIndexTokens = 0`（したがって `estimatedSegment0Tokens = 0`）** を返す。

---

## 7. 確認手順（`REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` AC2 対応）

1. **未設定 `0 tok`・ソフトフォールバック・コマンド往復テスト（`packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart`、`E1`）**:
   - 未設定／`"enable": false`／API キー欠落／`nous-portal` 指定時に `contributeToSession` が 0 HTTP で `ServiceSessionContribution.empty` を返し、`ContextInspectionService.inspect` で `estimatedToolSchemaTokens == 0` かつ `estimatedServiceIndexTokens == 0`、`sys_service_list` 非表示、直接 `sys_service_call` が `EPERM: CAPABILITY_DENIED` となることを検証する。
   - 有効設定下でローカル `HttpServer` モックに対し `evaluate` / `rank` の全参照種別（VFS 単一／行範囲／複数／`glob`、Mode A および Mode C［`agentHomeDir != targetWorkspaceDir`］双方での自セッション `io_spill` 単一／`io_spill_chunks`、`jj diff`、VFS PNG/JPEG/WebP EXIF 除去、自セッション `mediaId`、インラインテキスト／JSON）を実行し、プロンプトインジェクション文字列を含むファイルを評価しても応答に自由記述・生本文抜粋が **0 文字**であること、`rank` の `topK`/`minScore`/同点決定論タイブレーク、質問チャンク分割＆途中失敗 Fail-Closed、モック停止／500／タイムアウト時の `recoverable: true` ＋フォールバック `hint` を検証する。
2. **ACL・自セッション隔離・Ring／セッション境界・Quota／アンカー保護テスト（`packages/agent_decision/test/decision_security_acl_and_quota_test.dart` および `packages/agent_runtime/test/`、`E1`）**:
   - `.env`、`.jj`、`.agent_os/models.json`、他ペルソナ `deniedSubpaths`、子プロセス `allowedSubpaths` 外、symlink 脱出、他セッション `io_spill`、他セッション `mediaId` がすべてドライバ送信 0 バイトで `EACCES`/`EPERM`/`ENOENT` 拒否され、`glob` 走査および `jj diff` でも自動除外されることを検証する。
   - **Mode C（`agentHomeDir != targetWorkspaceDir`、すなわち `--bot-home <botHome>` ＋ 外部リポジトリ `targetWorkspaceDir`）** において、`<botHome>/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt` に退避された自セッション `io_spill` が仮想パス `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt` 指定の `evaluate` / `rank`（`io_spill_chunks`）で正常に読み取れること、外部リポジトリ `<targetWorkspaceDir>/.agent_os/io_spill/` 側を参照しないこと、および `<botHome>/.agent_os/io_spill/<otherSessionId>/<file>.txt`（他セッション `io_spill`）が `EACCES` / `EPERM: IO_SPILL_ACCESS_DENIED`（ドライバ送信 0 バイト）で拒否されることを検証する。
   - Ring 2、`Explorer`、`WorkspaceWorker`、`ConflictResolver`、`chat:group`、`conference_convene`（`conference:*`）、`sys_ask_persona`（`consult:*`）での実行成功と、既存 6 サービスが Ring 3／`consult:*` へ一切漏洩しないこと、および `WebResearcher`・`Bootstrap`・`Retrospective`・`MemoryConsolidate` での完全遮断を検証する。
   - `QuotaConsumption.recordUsage` 計上（途中チャンク失敗時 `finally` 計上・`EDQUOT` 事前拒否・Ring 3 子終了時 `QuotaLedger.settleChildExit` 親精算）、**`pcb.memory.recordActualPromptTokensAnchor` 非変更アサーション**、および `syscalls.jsonl` の `serviceId: 'decision'`, `serviceCommand: 'evaluate'|'rank'` 記録を検証する。
3. **実装照合（`E3`）**:
   - `DecisionSystemService`、`OwnSessionIoSpillReader`、`DecisionTargetResolver`、および `agent_runtime` の減衰派生箇所（Ring 0 差分 0 行・`'decision'` 文字列ハードコード 0 件）をコード照合する。
