# 60. レビューパケット（`60_review_packet.md`）— Ring 1 `agent_decision` ＆ マルチプロバイダ Decisions ドライバ導入

- **プラン**: `docs/plan_20261226_ring1_decision/`（tier: `Full`, 計画版 `r1`, `worklog: disabled`）
- **基準ソース版**: `git HEAD 41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21`）
- **新たな利用者判断事項**: **なし**（判断事項 `B-1`〜`B-5` はすべて利用者回答により確定済み、技術調査 `A-1`・`A-2` は [llm_decisions_api.md](../cheatsheet/llm_decisions_api.md) にて解消済み）

---

## 1. 誰のどんな操作・結果が変わるか（要約）

- **対象者**:
  1. Tsuka-Ishi 上で稼働するエージェント（Ring 2 `LeadAgent`、非 `WebResearcher` Ring 3 Worker［`Explorer`, `WorkspaceWorker`, `ConflictResolver`］、`chat:group`/`conference:*`、`consult:*`）
  2. `.agent_os/models.json` と起動プロファイルを設定する利用者・運用者
  3. OS 内部の Ring 1 サービス（`agent_conference` の `brainstorm` 会議オーケストレータ、および `agent_growth` の自動 `retrospective` 内省コーディネータ）
- **変更内容**:
  1. **コンテキスト無汚染の参照渡し高速採点・選別サービス（`packages/agent_decision`, `serviceId: 'decision'`）**:
     - `discoverable` ティア（初期ツールスキーマ `direct: 0`, `discoverable: 2`）で 2 コマンド `evaluate`（単一対象［`vfs_file` / `vfs_files` / 自セッション `io_spill` / `jj_diff` / `vfs_image` / 自セッション `media` / `inline`］× 画像なし最大 `128` 問・画像あり最大 `64` 問の Rubric 採点：質問型 `predicate` / `choice` / `score`）と `rank`（複数候補［`vfs_glob` / `vfs_files` / 自セッション `io_spill_chunks` / `images`（`vfs_image` または自セッション `mediaId`）］の最大 `64` 候補［`images` は最大 `16` 枚］一括選別：評価軸 `predicate` / `score`）を公開する（`[D-3007]`, `[D-3008]`）。
     - ファイル本文や画像をメイン LLM コンテキストに一切読み込まず、ドライバ側で直接読み取り評価し、自由記述テキスト **0 文字**の構造化スコア・ラベル・候補識別子のみを返す（意味的データダイオード）。
  2. **`.agent_os/models.json` `"decision"` 設定と未設定時 `0 tok`・空振りゼロ保証**:
     - トップレベル `"decision"` で短縮文字列（例: `"local-ollama/d3:4b"`）と詳細オブジェクト（`enable`?, `model`, `baseUrl`?, `apiKeyEnv`?, `wireFormat`?: `auto`|`systemone`|`openai_decisions`, `maxQuestionsPerCall`?, `maxConcurrency`?）の両形式を受理し、生 API キー直書きは拒否する（`[D-3001]`）。
     - **未設定・`enable: false`・必須資格情報／`baseUrl` 欠落・非対応 `nous-portal` 時は `DecisionSystemService.contributeToSession` が `ServiceSessionContribution.empty` を返し、`ServiceRegistry.buildMountedServicesReport` の CSpace 可視性同期（`[D-3011]`）と合わせてマニフェスト静的内訳 `commandCounts`（`{direct: 0, discoverable: 2, hidden: 0}`）を保ったまま `grantedScopes: []`・`estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 0`・`estimatedSegment0Tokens: 0`（Segment 0 トークン増分 `0 tok`・サービス索引非露出・空振りゼロ・悪影響ゼロ）を保証する**（`[D-3006]`）。
     - チャット非対応の Decision 専用モデルファミリ（`d3*`, `d1`/`d1.*`/`d1-*`, `clef*`, `jev*`, `nimble*`, `tev1*`, `gemini-decision-*`）をチャットカタログ一覧から除外する一方、`/v1/responses` 兼務の `gpt-6-luna` はチャット一覧に維持する（`[D-3002]`）。
  3. **新規プロバイダ ID 追加なしの既存 6 プロバイダ＋2 方言 `DecisionDriver`（`packages/agent_drivers`）**:
     - 既存の `LlmProviderId` 7 種のうち 6 種（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`）でテキスト＋静止画（PNG / JPEG / WebP）の Decisions API を統一抽象化し、`openai-compat` では `wireFormat` 切替と Decision 専用 `baseUrl` / `apiKeyEnv` オーバーライドによりチャット用 `openai-compat` と干渉せず TypeSafe Jev / Cloudflare Clef / vLLM / LiteLLM 等を吸収する（`nous-portal` は 0 HTTP `UNSUPPORTED_DECISION_PROVIDER`, `recoverable: false` で即時拒否）（`[D-3003]`〜`[D-3005]`）。
  4. **OS 内部 System 1 疎結合配線（`Conference` 発言者意図ゲート ＆ `Growth` 事後内省トリアージ）**:
     - Ring 1 サービス間相互 import 0 件（`E3-6`）を守るため、`ServiceHostRuntime.decisionEvaluationPort` を介して疎結合に結線する（`[D-3012]`）。
     - `agent_conference`: `brainstorm` ラウンドロビン巡回時のみ発言緊急度を事前採点し、閾値未満の参加者はメイン LLM を呼ばず軽量 `[PASS]` でスキップする（明示 `@mention` 指名時および `delphi`/`debate` モードでは一切介入しない）（`[D-3013]`）。
     - `agent_growth`: アイドル自動 `retrospective` 発火前に `DistilledTrajectory` の学習価値を採点し、平凡ターンの `ws-retro-*` 起動をスキップする（非 LLM テレメトリ集計・昇格判定は維持。**明示 `growth.reflect`／スキルロールバック・`suspectTentativeSkills`／カンバン `card_rework` の必須 3 系統はトリアージを強制バイパス**）（`[D-3014]`）。
     - いずれも Decision 未設定時（0 HTTP）およびタイムアウト／5xx／429 障害時は **100% 既存動作へ Fail-Open フォールバック**する。
  5. **プロファイル・診断・Plane 2 読み取り専用 RPC**:
     - `--profile full`（7 サービス）と `--profile coding`（5 サービス）に既定マウントし（`core` は 0 サービス維持）、3 バイナリ＋`context inspect` で `--enable/disable-service decision` に対応する。
     - `serviceStatus.decision`・`decision.*` EventBus・読み取り専用 `_fm_agent_os/decision/status` 1 RPC（フル構成 64 → **65 RPC ルート**、非マウント時 `-32601`）を公開する（`[D-3015]`）。

---

## 2. 現在の範囲・対象外・主要な制約（維持条件）

- **今回実装範囲**: [30_requirement.md](./30_requirement.md) の `REQ-01`〜`REQ-09` 全 9 件（すべて `今回実装` 確定）。
- **後続移管 / 対象外**:
  - 音声（Audio）入力対応（WAV 16-bit PCM / 30 秒制限 / `images` スロット排他制約のため**後続移管**、今回はテキスト＋静止画のみ）
  - DirtySwap 退避スコアリング・Hook V2 ミドルウェアへの追加内部連携（**後続移管**）
  - 新規 `LlmProviderId`（`typesafe` 等）の追加、CLI `/decision` スラッシュコマンド、Web Workbench の Decision 専用管理 UI パネル（**対象外**）
- **絶対維持条件**:
  - **Ring 0（`packages/agent_kernel/**`）変更 0 行**、コア固定 **43 syscall**（`kAcpSyscallCatalog` **42** 記述子）不変
  - 全 **7 本番 Ring 1 サービス（42 順序対）の相互 import 0 件**（`E3-6`）、コア層からの Ring 1 逆依存 0 件
  - Pure-Wire `packages/agent_workbench` の `agent_wire` 単独依存維持（`E3-4`）
  - 単体 AOT **3 `.exe`**（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）の SDK 除外クリーン `PATH` 動作（`E2`）
  - `DecisionDriver` のトークン消費は呼び出し元 `QuotaLedger` に加算するが、メイン会話履歴サイズではないため **`pcb.memory.recordActualPromptTokensAnchor` は絶対に更新しない**（`[D-3009]`）

---

## 3. 判断事項（新規判断不要・合意確定済み一覧）

利用者への新規質問・判断事項はありません。確定済みの選択（[10_claim.md](./10_claim.md) §4）は以下のとおりです：

| ID | 論点 | 確定した選択 |
| :---: | :--- | :--- |
| `B-1` | 実装段階範囲 | **案 2**: `DecisionDriver` ＋ エージェント向け `agent_decision` に加え、`Conference` 発言者ゲート＆`Growth` 内省トリアージの OS 内部疎結合配線も本プラン内で同時実装 |
| `B-2` | `models.json` 設定形式 | **案 1**: トップレベル `"decision"` で短縮文字列と詳細オブジェクトの両対応（生 API キー直書き禁止） |
| `B-3` | 公開コマンド・許可境界 | **案 1**: `discoverable` 2 コマンド（`evaluate`, `rank`）、Ring 2 ＋ 非 `WebResearcher` Ring 3 ＋ `chat:group`/`conference:*` ＋ `consult:*` で無承認 Read-Only 許可（`WebResearcher`, `Bootstrap`, `Retrospective`, `MemoryConsolidate` は遮断） |
| `B-4` | プロファイル・RPC 範囲 | **案 1**: `full`（7）と `coding`（5）に既定組込（`core` 0 維持）、3 バイナリ `--enable/disable-service decision`、`context inspect`＋`serviceStatus.decision`＋`decision.*`＋`_fm_agent_os/decision/status` 1 RPC（65 RPC）のみ |
| `B-5` | 必須検証範囲 | **案 1**: ローカル `HttpServer` モック全プロバイダ・画像・ACL・未設定 `0 tok`・OS 内部配線テスト ＋ 14 pkg `mise run check` ＋ Ring 0 diff 0 行＆42 順序対 `E3` ＋ 3 `.exe` クリーン `PATH` `E2`（`EX` = 0 件） |

---

## 4. 未確認事項・残るリスクと検証範囲

- **未解決の調査（`A`）・判断（`B`）**: **0 件**。
- **外部ライブ API に関する扱い**: サンドボックスおよび CI 非依存の決定論性を保つため、必須受入検証（`E1`/`E2`/`E3`）は公式一次仕様（[llm_decisions_api.md](../cheatsheet/llm_decisions_api.md) §2〜§3）に準拠したローカル `HttpServer` モックで完結させる。実クラウド API / 実機 Ollama モデルのライブ挙動差分リスクと再確認トリガーは [llm_decisions_api.md](../cheatsheet/llm_decisions_api.md) §4 に明記済みであり、実運用時に `wireFormat` オーバーライドやプロバイダ無効化（Fail-Open / ソフトフォールバック）で安全に吸収できる設計としている。

---

## 5. 今回固有の確認点（レビュー・実装・受入の重点観点）

1. **未設定時 `0 tok` の二層一致**: `DecisionSystemService` の `ServiceSessionContribution.empty` 返却と、`ServiceRegistry.buildMountedServicesReport` の CSpace `'svc:decision'` 可視性チェック（`[D-3011]`）の双方が揃い、実際のプロンプト注入量と `context inspect` 推定値が共に `0 tok` になること。
2. **SSRF 検査順序**: カスタム `decision.baseUrl` に対し、`0.0.0.0` / `[::]` → `127.0.0.1` 正規化の**前**に `IpAddressGuard` を通すこと（`[D-3005]`）。
3. **Ring 0 無変更での自セッション `io_spill` 隔離読取**: `VfsPathNormalizer.protectedSegments`（`.agent_os` 保護）を一切緩めず、`OwnSessionIoSpillReader` が `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<singleFile>.txt` のみを 4 階層非 symlink 検査付きで読み取ること（`[D-3008]`）。
4. **汎用減衰委譲と Hook V2 境界の非破壊両立**: `agent_runtime` に `'decision'` 固有ハードコードを入れず `SystemServiceManifest` メタデータ駆動で Ring 3 / `consult:*` / `conference:*` へ委譲しつつ、Hook V2 `[D-2910]`（`consult:*` / `retrospective` へのサービス Hook 非継承）を壊さないこと（`[D-3010]`）。
5. **`ServiceHostRuntime` 全 7 実装の同時追従**: `WP-2A`（Wave 2）で本番 2 クラス＋テストモック 5 クラスの計 7 クラスすべてを同時更新し、全 Wave Gate でルート `dart analyze` エラー 0 件を維持すること（[41_work_packages.md](./41_work_packages.md) §1.2）。
6. **`Growth` 必須 3 系統バイパスと完全 Fail-Open**: 自動 `retrospective` トリアージが明示 `reflect`・ロールバック/`suspectTentativeSkills`・`card_rework` を絶対にスキップせず、Decision 障害時も内省や `brainstorm` 会議を止めないこと（`[D-3013]`, `[D-3014]`）。

---

## 6. 正本へのリンク

- 技術調査 cheatsheet: [docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)
- 要望・背景・解決済み判断事項: [10_claim.md](./10_claim.md)
- 利用場面・代表操作・スコープ: [20_app_requirement.md](./20_app_requirement.md)
- 要求・受け入れ条件・検証範囲: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09`）
- 全体統合仕様・競合優先順位・影響ファイル台帳: [40_specification.md](./40_specification.md)（`D-3001`〜`D-3016`）
- 詳細仕様 1（`ModelsConfig.decision`・カタログ非汚染・`DecisionDriver`）: [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md)（`D-3001`〜`D-3005`）
- 詳細仕様 2（`packages/agent_decision`・未設定 `0 tok`・`evaluate`/`rank`・ACL・減衰委譲）: [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md)（`D-3006`〜`D-3011`）
- 詳細仕様 3（OS 内部疎結合ポート・`Conference`/`Growth`・プロファイル・65 RPC・`E3`・As-Built）: [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md)（`D-3012`〜`D-3016`）
- ワークパッケージ分解・排他所有権・Wave/Gate 計画: [41_work_packages.md](./41_work_packages.md)（5 Wave / 11 WP: `WP-1A`〜`WP-5B`）
- レビュー記録（`PT-05` にて作成）: `50_review_notes.md`
- 環境宣言: [env_manifest.md](./env_manifest.md)
- 進捗正本: [90_status.md](./90_status.md)
