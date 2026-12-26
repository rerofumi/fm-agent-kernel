# 20. 利用場面・アプリケーション要求（20_app_requirement.md）

- **プラン**: `docs/plan_20261226_ring1_decision/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md) / [docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)
- **基準ソース版**: Git `HEAD` `41491cc`
- **ステータス注記**: `PT-01a` の技術調査（`A-1`〜`A-2`）および [10_claim.md](./10_claim.md) §4 の利用者判断事項 `B-1`〜`B-5` は全件確定済み（残存未決事項 0 件）であり、本書の全利用場面・範囲は確定仕様である。

---

## 1. 利用場面と代表シナリオ

### 利用場面 ①：VFS ファイル群・自セッション `io_spill` 退避出力・`jj diff` のコンテキスト無汚染バルク選別と多問 Rubric 採点

- **誰が**: 大規模リポジトリの調査・修正・合議・専門相談を行う Ring 2 `LeadAgent`、非 `WebResearcher` Ring 3 サブエージェント（`Explorer` / `WorkspaceWorker` / `ConflictResolver`）、および `chat:group` / `conference:*` / `consult:*` セッションのエージェント。
- **事前状態**: `.agent_os/models.json` にシステム共通の有効な Decision モデル（例: `"local-ollama/d3:4b"` や `"openai/gpt-6-luna"`）が設定されており、`decision` サービスがマウントされて呼び出し元プロセスに `'svc:decision'`（`CapRight.read`）が付与されている。ワークスペースには多数のソースファイル、直前のコマンド実行で `IoPayloadCapper` が退避した自セッションの `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<seq>_sys_exec.txt`、および未確定の変更差分（`jj diff`）が存在する。
- **代表入力・操作**:
  1. エージェントが Segment 0 の `[Available System Services]` 索引（1 行）から `decision` を認識し、初回のみ `sys_service_describe(service: "decision")` で `discoverable` 2 コマンド（`evaluate`, `rank`）の仕様を確認する。
  2. **バルク選別（`rank`）**: `sys_service_call(service: "decision", command: "rank", args: {"target": {"kind": "vfs_glob", "pattern": "packages/**/*.dart"}, "question": "Does this file implement LLM catalog filtering or model family exclusion?", "topK": 5})`（または自セッション `io_spill` 長大ログのチャンク分割ランキング）を無承認（`RingDecision.allow`）で呼び出す。
  3. **多問 Rubric 採点（`evaluate`）**: 上位ファイルまたは現在の `jj diff` を参照指定し、二値判定（`noul` / `predicate`）・多肢選択（`choice`）・順序尺度（`score`）の複数質問を一括渡して採点を要求する。
- **成功時の結果**:
  - 対象ファイル群・退避ログ全文・巨大な `jj diff` 生テキストはエージェント自身のコンテキスト窓（Segment 1/2）に一切載らず、`DecisionSystemService`／`DecisionDriver` がホスト側で直接読み取ってプロバイダへ評価リクエストを送出する。
  - エージェントへ返却されるのは、**構造化された候補パス（または行／チャンク範囲）と較正済み確率・選択キー・確率加重 Rubric スコア・確信度・消費トークン統計のみ**であり、対象本文の抜粋やモデル生成の自由記述テキストは **0 文字**（意味的データダイオード検疫：評価対象にプロンプトインジェクション文字列が含まれていても自由文としてコンテキストへ逆流しない）。
  - 呼び出し元 PCB の `QuotaConsumption.recordUsage`（Ring 3 子プロセス実行分は終了時の `QuotaLedger.settleChildExit` 親精算）に入力トークン・コストが正確に計上される一方、**メイン会話の `pcb.memory.recordActualPromptTokensAnchor` は更新されない**ため `ContextPager` のトークン推定アンカーは一切破壊されない。また `ProviderExecutionQueue` により 1 HTTP リクエスト単位で同一プロバイダのチャット推論と安全に調停される。

### 利用場面 ②：VFS 画像ファイルおよび自セッション添付画像（`mediaId`）に対するマルチモーダル Decisions 採点

- **誰が**: UI 実装確認・スクリーンショット比較・図表検査を行うエージェント。
- **事前状態**: `.agent_os/models.json` に画像入力対応の Decision モデル（例: `local-ollama/d3:4b`, `local-ollama/d1-omni`, `openai/gpt-6-luna`, `gemini/gemini-decision-2` 等）が設定されており、ワークスペース上の画像ファイル（`/workspace/artifacts/ui.png` 等）または自セッション履歴に登録済みの画像（`mediaId: "img_..."`）が存在する。
- **代表入力・操作**:
  1. エージェントが画像参照（VFS 画像パスまたは自セッション `mediaId`）と視覚検査用の質問リスト（例: 「赤色のエラーバナーが表示されているか」「どの画面種別か」「崩れの深刻度」）を指定して `evaluate` を呼び出す。
  2. 比較ケースとして、非対応フォーマット（GIF / APNG / アニメ WebP / 音声ファイル等）、他セッションの `mediaId`、またはテキスト専用 Decision モデル（例: `nimble`, `tev1`）に対して画像参照を渡す。
- **成功時の結果**:
  - PNG / JPEG / WebP 画像は、VFS 画像ならオンメモリで `PureDartImageSanitizer.validateAndStrip`（マジックバイト判定・寸法 `1..4096` px / `<= 16 MP`・ロスレス EXIF/XMP/テキスト除去）、`mediaId` なら自セッション履歴／スワップ内の `ImageAttachmentRef` 所属確認後に `MediaBlobStore.readBlob` で安全に読み出され、プロバイダ別画像 Wire（Ollama/SystemOne 生 Base64 `images`、Gemini `inline_data`、OpenAI `input_image` Data URI + `"detail": "high"`、OpenRouter `image_url` Data URI）へ変換されて採点結果のみが返る。
  - 音声ファイルや非対応画像形式、破損画像、他セッション `mediaId`、および Vision 非対応モデルへの画像入力（`VISION_NOT_SUPPORTED`, `recoverable: false`）は構造化エラーとフォールバック `hint` で安全に拒否される（音声入力は今回対象外）。

### 利用場面 ③：`.agent_os/models.json` によるシステム共通設定・`openai-compat` 専用接続先（Jev / Clef / vLLM）共存・チャット一覧非汚染

- **誰が**: 複数ペルソナ（`profile.yaml`）やローカル／クラウド複数プロバイダを併用する運用者。
- **事前状態**: リポジトリまたは Bot Home に `.agent_os/models.json` と `.env` を配置している。チャット用には `providers.openai` やローカル `providers.openai-compat`（例: `http://127.0.0.1:8080/v1` の `llama-server`）を使用している。
- **代表入力・操作**:
  1. **短縮文字列設定**: `.agent_os/models.json` に `"decision": "local-ollama/d3:4b"` の 1 行を記述する（`"providers"` セクション自体が省略された `models.json` でも可）。
  2. **詳細オブジェクト設定（`openai-compat` 専用接続先・方言指定）**: チャット用 `providers.openai-compat` は `llama-server` のまま、`"decision": {"model": "openai-compat/jev-latest", "baseUrl": "https://api.typesafe.ai/v1", "apiKeyEnv": "TYPESAFE_API_KEY", "wireFormat": "systemone"}`（または LiteLLM `/v1/decisions` 向けに `"wireFormat": "openai_decisions"`）を指定する。
  3. CLI / Web Workbench 等からチャット用モデル一覧（`ModelCatalogService.resolveOptions`）を取得する。このとき `openai-compat` 等の一覧応答に `d3`, `d1-omni`, `clef`, `jev`, `nimble`, `tev1`, `gemini-decision-2` 等のチャット非対応 Decision 専用モデルと、対話兼務モデルである OpenAI `gpt-6-luna` が含まれている。
- **成功時の結果**:
  - 既存の 4 段階パス優先順（`<sessionCwd>` ＞ `<inferredMainRepoRoot>` ＞ `<agentHomeDir>` ＞ `<Directory.current>`）に従ってシステム共通の Decision 設定が解決され、各ペルソナの `profile.yaml` を個別編集する必要がない。
  - チャット用 `providers.openai-compat` と Decision 用 `openai-compat` の接続先・API キー環境変数が衝突せず同時稼働し、`models.json` への生 API キー直書きは拒否・警告され、環境変数から解決されたキーは `SecretRedactor` で完全マスクされ、`baseUrl` には SSRF 防御（`http`/`https` 限定・`userInfo` 拒否・リンクローカル／メタデータ IP 遮断）が強制される（LLM ツール引数には `baseUrl`/`apiKeyEnv` を一切公開しない）。
  - `"decision"` 設定のモデルが `providers.<id>.models` 手動リストへ混入することはなく（`providers.<id>.autoFetch: false` でも Decision 側は阻害されない）、チャット非対応の Decision 専用モデルファミリはチャット一覧から除外される一方、`/v1/responses` 対話兼務モデルである `gpt-6-luna` はチャット用としても正常に利用可能に保たれる。非対応の `"nous-portal/..."` 指定時は HTTP `0` 回で Fail-Fast 構造化エラー（`recoverable: false`）となる。

### 利用場面 ④：Decision 未設定時の「悪影響ゼロ（`0 tok`・通信ゼロ）」と実行時到達不能時のソフトフォールバック

- **誰が**: Decision モデルを導入していない一般利用者、またはローカル Ollama / 外部 Decision サーバーが一時停止している環境の利用者。
- **事前状態**:
  - ケース A: `.agent_os/models.json` が未作成、`"decision"` 未指定、`"enable": false`、必要 API キー／`baseUrl` 未設定、または非対応プロバイダ指定。
  - ケース B: `.agent_os/models.json` に有効な設定があるが、実行時にサーバー停止・タイムアウト・HTTP 5xx 等が発生。
- **代表入力・操作**:
  1. ケース A で既定の `--profile full` または `--profile coding` のまま `acp_cli_client context inspect --json` および通常セッションを実行する。
  2. ケース B でエージェントが `sys_service_call(service: "decision", command: "rank", ...)` を呼び出す。
- **成功時の結果**:
  - **ケース A（未設定時・悪影響ゼロ保証）**: `contributeToSession` が HTTP `0` 回で `ServiceSessionContribution.empty` を返すため、**Segment 0 のツールスキーマ増分 `0 tok`・サービス索引増分 `0 tok`（`decision` 行非出力）・起動／ターン実行時の Decision HTTP 通信 `0 回`・LLM の空振り呼び出し `0 回`** となる。
  - **ケース B（実行時到達不能・ソフトフォールバック）**: デーモンやターンは異常終了せず、`recoverable: true` の構造化エラーと「`sys_grep` / `sys_glob` / `sys_read_lines` 等の標準探索ツールへフォールバックせよ」という `hint` が返り、エージェントは標準ツールで作業を完遂できる。

### 利用場面 ⑤：VFS Path ACL（`deniedSubpaths`・保護パス）の強制とプロファイル／Plane 2 運用診断

- **誰が**: マルチペルソナ Bot Mode 運用者および CLI / ACP クライアント運用者。
- **事前状態**: Bot Mode で他ペルソナの記憶領域（`/workspace/profiles/other/MEMORY.md` 等）が `deniedSubpaths` に設定され、ワークスペースに `.env`・`.jj`・`.agent_os/models.json`・他セッションの `io_spill`／`mediaId` が存在する。
- **代表入力・操作**:
  1. エージェントが `.env`、`/workspace/.agent_os/models.json`、他ペルソナ `deniedSubpaths`、シンボリックリンク脱出パス、または他セッションの `io_spill`／`mediaId` を `evaluate` / `rank` に渡す（または `**/*` の `glob` 選別を実行する）。また隔離 `WebResearcher` や `Bootstrap` / `Retrospective` フェーズから呼び出しを試みる。
  2. 運用者が `acp_cli_client context inspect`、`_fm_agent_os/status`（`serviceStatus.decision`）、`_fm_agent_os/decision/status` RPC を確認し、`--profile core` や `--disable-service decision` でも起動する。
- **成功時の結果**:
  - 保護パス・`deniedSubpaths`・範囲外サブパス・シンボリックリンク脱出・他セッション資源・非許可プロセス／フェーズからのアクセスは Decision モデルへ **1 バイトも送信される前に** Fail-Closed（`EACCES` / `EPERM` / 未公開）で遮断され、`glob` 走査でも自動スキップされる。
  - `--profile full`（7 サービス）と `--profile coding`（5 サービス）で既定マウントされ、`_fm_agent_os/decision/status` および `serviceStatus.decision`（秘密値マスク済み）で設定・統計が確認でき、`--profile core` / `--disable-service decision` 非マウント時は `_fm_agent_os/decision/status` が `-32601 Method not found` で Fail-Closed となる。

### 利用場面 ⑥：`Conference` ラウンドロビン発言者意図ゲートと `Growth` 事後内省トリアージ（OS 内部疎結合配線と完全 Fail-Open）

- **誰が**: Bot Mode（`--bot-home`）で複数ペルソナのグループ議論（`_fm_agent_os/group_chat_send`）と自律成長（`growth` バックグラウンド内省）を日常運用する利用者。
- **事前状態**: `--profile full` で `conference`, `growth`, `decision` がマウントされており、`ServiceHostRuntime` のオプショナルな内部 Decision 評価ポートが利用可能な状態（比較として Decision 未設定／`--disable-service decision` 状態、および実行時 Decision エンドポイント障害状態も含む）。
- **代表入力・操作**:
  1. **`Conference` 議論**: 5 ペルソナ構成の Bot Home で `protocol: "brainstorm"` のグループ議論を実行し、明示 `@mention` 消化後のラウンドロビン意図確認フェーズへ入る（比較として明示 `@mention` 指名ターン、および `protocol: "delphi"` / `"debate"` も実行する）。
  2. **`Growth` 自律内省**: 平凡な軽微タスクターン完了後にアイドルタイマーが満了して自動 `retrospective` 判定が走る（比較として ① 明示 `_fm_agent_os/reflect` / `/reflect` 要求、② `sys_tx_rollback`／`suspectTentativeSkills` 非空ターン、③ `kanban.learning_confirmed` の `card_rework` も発生させる）。
  3. **未設定・障害時**: Decision 未設定状態、および Decision モックサーバーが HTTP 500／タイムアウトを返す状態で上記 1・2 を実行する。
- **成功時の結果**:
  - **パッケージ疎結合（`E3-6` 厳守）**: `agent_conference` も `agent_growth` も `agent_decision` を一切 import せず、`agent_runtime` の内部ポート経由で動作する。
  - **`Conference` ゲート動作**: `brainstorm` のラウンドロビン意図確認でのみ候補ペルソナの発言要否確率が事前評価され、閾値未満のペルソナは重い生成 LLM セッションを起動せず軽量 `[PASS]` 扱いとなる（未読画像の既読ポインタ非破壊等の既存 `[PASS]` 不変条件を維持）。明示 `@mention` 指名時および `delphi` / `debate` は従来どおり生成ターンを実行する。
  - **`Growth` トリアージ動作**: 自動 `retrospective` では `DistilledTrajectory` に再利用可能な学びが無いと判定された平凡なターンのみ `ws-retro-*` 作成・生成 LLM 内省をスキップする（非 LLM スキルテレメトリ更新・自動昇格は維持）。一方、**明示 `reflect`・ロールバック／`suspectTentativeSkills` 非空・`card_rework` はトリアージで絶対にスキップせず必ず内省を実行**する。
  - **完全 Fail-Open 保証**: Decision 未設定・資格情報不足・`decision` 非マウント時は追加 HTTP `0` 回で既存標準動作と 100% 同一に動き、実行時に Decision 側がタイムアウト・接続失敗しても例外を隔離して標準の生成 `[PASS]` 確認／標準の内省実行へ透過フォールバックし、議論や成長を決して止めない。

---

## 2. 現行動作と変更後の対比

| 観点 | 現行（基準版 `HEAD 41491cc`） | 変更後（本プラン完了時点） |
| :--- | :--- | :--- |
| ワークスペースパッケージ数 | 13 パッケージ（本番 Ring 1: 6 サービス、30 順序対） | **14 パッケージ**（`packages/agent_decision` 新設、本番 Ring 1: **7 サービス**、**42 順序対** 相互 import 0 件） |
| Ring 0 (`packages/agent_kernel/`) | 変更なし | **差分 0 行（一切変更なし）** |
| コア固定 syscall 数 | 43（`kAcpSyscallCatalog`: 42） | **43（`kAcpSyscallCatalog`: 42）不変** |
| Decisions API ドライバ | なし（自己回帰 `LlmDriver` 7 種のみ） | **`packages/agent_drivers` に 6 プロバイダ対応 `DecisionDriver` 群（`openai-compat` 2 方言吸収・`nous-portal` 0 HTTP Fail-Fast 拒否）を追加** |
| バルク選別・Rubric 採点 | `sys_read_lines` / `sys_mem_pagein` でコンテキスト窓へ直接読込 | **`discoverable` 2 コマンド（`evaluate`, `rank`）：VFS パス／`glob`・自セッション `io_spill`・`jj diff`・画像（VFS / `mediaId`）参照渡し・自由記述 0 文字、Ring 2 + 非 `WebResearcher` Ring 3 + `chat:group`/`conference:*` + `consult:*` 無承認 Read-Only 許可** |
| `.agent_os/models.json` とチャットカタログ | `providers.<id>` のみ。`openai-compat` 一覧から Decision 専用モデルが混入しうる | **トップレベル `"decision"`（短縮文字列＋詳細オブジェクト両対応）新設。チャット非対応 Decision 専用ファミリを一覧除外（対話兼務 `gpt-6-luna` は維持）** |
| Decision 未設定時のオーバーヘッド | （機能なし） | **Segment 0 スキーマ `0 tok`・サービス索引 `0 tok`・HTTP `0 回`・空振り `0 回`（悪影響ゼロ）** |
| `Conference` / `Growth` 内部判定 | ラウンドロビン確認も平凡ターンの自動内省も毎回生成 LLM を起動 | **`ServiceHostRuntime` 疎結合ポート経由で `brainstorm` ラウンドロビン発言ゲート＆自動内省トリアージを実行（必須内省は強制バイパス、未設定・障害時は完全 Fail-Open）** |
| 起動プロファイル・RPC ルート数 | `full` 6 / `coding` 4 / `core` 0、フル 64 RPC | **`full` 7 / `coding` 5 / `core` 0、`--enable/disable-service decision`、読取専用 `_fm_agent_os/decision/status` 追加でフル 65 RPC** |

---

## 3. 対象環境・範囲・省くもの

- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj` / 3 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）。
- **今回の範囲（In Scope）**:
  - `packages/agent_drivers`: `DecisionDriver` 抽象と対応 6 プロバイダ実装（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`［`systemone` / `openai_decisions`］、および `nous-portal` Fail-Fast 拒否）、テキスト＋静止画（PNG / JPEG / WebP）対応、1 HTTP チャンク単位 `ProviderExecutionQueue` 調停、`SecretRedactor`・SSRF 防御・`PureDartImageSanitizer` 統合。
  - `.agent_os/models.json`: トップレベル `"decision"`（短縮文字列＋詳細オブジェクト両対応、4 段階パス解決継承、`"providers"` 省略対応、生 API キー直書き拒否、`openai-compat` 独立 `baseUrl`/`apiKeyEnv`）と、チャット非対応 Decision 専用モデルファミリのチャットカタログ除外（兼務 `gpt-6-luna` 維持、`gemini-decision-*` 静的 Vision `true`）。
  - `packages/agent_decision`: 14 パッケージ目（`DecisionSystemService`, `serviceId: 'decision'`）、未設定・資格情報欠落時の `ServiceSessionContribution.empty`（`0 tok`・0 HTTP）と実行時到達不能時の `recoverable: true` ソフトフォールバック、`discoverable` 2 コマンド `evaluate` / `rank`、意味的データダイオード応答、VFS Path ACL・自セッション `io_spill` 専用リーダー・自セッション `mediaId` 所属確認、Ring 2 + 非 `WebResearcher` Ring 3（`Explorer` / `WorkspaceWorker` / `ConflictResolver`）+ `chat:group`/`conference:*` + `consult:*` への無承認 Read-Only 公開、`QuotaConsumption.recordUsage` 計上（`recordActualPromptTokensAnchor` 非更新）。
  - OS 内部疎結合配線: `ServiceHostRuntime` オプショナル内部 Decision 評価ポート、`GroupChatOrchestrator`（`brainstorm` ラウンドロビン意図確認）発言者ゲート、`GrowthCoordinator` 自動 `retrospective` トリアージ（明示 `reflect`・ロールバック／`suspectTentativeSkills`・`card_rework` 強制バイパス）、未設定／非マウント／障害時の完全 Fail-Open フォールバック。
  - プロファイル・診断・品質保証: `--profile full`（7）/ `coding`（5）/ `core`（0）、3 バイナリ＋`context inspect` の `--enable/disable-service decision`（`KanbanCliRunner._allowedServiceIds` 7 種化）、`context inspect`・`serviceStatus.decision`・`decision.*` EventBus・`_fm_agent_os/decision/status` 1 RPC（フル 65 RPC）、14 パッケージ `E3-1`〜`E3-7`（42 順序対）・Ring 0 差分 0 行・3 AOT `.exe` クリーン `PATH` 検証・As-Built 5 文書同期。
- **省くもの（Out of Scope / 後続移管）**:
  - **音声（Audio）マルチモーダル Decisions 入力**（WAV 30 秒制限・画像排他制約のため `後続移管`）。
  - **`DirtySwap` 重要度ヒント・`Hook V2` 自動ツール引数ゲート等の追加内部連携**（今回は `Conference` 発言者ゲートと `Growth` 事後内省トリアージの 2 箇所を対象とし、それ以外は `後続移管`）。
  - **新規 `LlmProviderId` 追加、Ring 0 (`packages/agent_kernel/`) 変更、コア 43 syscall 増減、CLI `/decision` スラッシュコマンド、Web Workbench 専用管理 UI パネル、別 `.exe` 分割・ホットマウント**（`対象外`）。
  - **外部有料クラウド API キー／実機モデル重みに依存する実通信試験、採点精度の主観評価、非 Windows OS 検証**（`対象外`）。
