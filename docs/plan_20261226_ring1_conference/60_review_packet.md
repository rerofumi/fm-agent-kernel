# 60. レビューパケット（60_review_packet.md）

- **対象プラン**: `docs/plan_20261226_ring1_conference/`（区分: `Full` / 初回計画版 `r1` / `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `28162b6`（`28162b62b8d2da8427771afdbbd087007f4511e6` — 11 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC）
- **参照ロードマップ**: [03_prioritization_and_roadmap_options.md](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) §3（Step 2-1）、[docs/service_architect.md](../service_architect.md)

---

## 1. 誰のどんな操作・結果が変わるか（エグゼクティブサマリ）

Generation 2 の第 1 弾（Step 2-1）として、1-exe（3 `.exe`）単体配布・**Ring 0（`packages/agent_kernel/`）差分 0 行・コア固定 45 syscall 不変・フル構成 60 RPC ルート維持**のまま、`agent_runtime` に残っていた最後の大型協調ドメイン実装 **`GroupChatOrchestrator`（1,058 行）** を 12 パッケージ目の独立 Ring 1 System Service **`packages/agent_conference`（`serviceId: 'conference'`）** へ分離し、3 種の議論プロトコル（既定 **`brainstorm`**・新規 **`delphi`**・新規 **`debate`**）およびエージェント起点の小会議招集コマンド **`conference_convene`（`discoverable` 1 件）** を導入します。

| 利用者・ロール | 変更される操作・振る舞い | 得られる結果 |
| :--- | :--- | :--- |
| **Bot Mode 利用者（Web Workbench / CLI / RPC）** | グループチャットで **3 種の議論プロトコル（`brainstorm` / `delphi` / `debate`）** を ACP RPC `protocol` 引数・CLI `/use group [brainstorm\|delphi\|debate]`・Web Workbench `#group-controls-bar` の `<select id="group-protocol">` の全経路から選択して送信可能 | ・未指定／`brainstorm` 時は従来の `U-01`（`@mention` 連鎖＋ラウンドロビン `[PASS]` 抑制・画像添付 `VISION_NOT_SUPPORTED` 未読保護）が **100% 後方互換**で動作。<br/>・`delphi` 時は Stage 1 で他ペルソナの当該ラウンド回答を一切見せない独立評価を実行後に Stage 2 で代表が統合し、同調バイアスを排除しつつ全発言をリアルタイム表示。<br/>・`debate` 時は推進（Proponent）・批判/リスク検証（Opponent）・裁定（Adjudicator）ロールを決定論的に割り当て、立論→反論→裁定をリアルタイム表示。 |
| **自律タスク実行中の Ring 2 `LeadAgent`（カンバン実装／1:1 Bot Mode）** | `discoverable` コマンド **`conference_convene`** を `sys_service_describe` → `sys_service_call` で呼び出し、設計トレードオフや原因仮説について複数専門ペルソナの短期合議を招集可能 | 人間向け `chat:group` タイムラインを一切汚さない**隔離 Read-Only コンテキスト（`conference:convene:*`）**・専用ミニ予算枠・3 層再帰遮断・単一スロット `ProviderExecutionQueue` 非デッドロック保証のもとで 3 プロトコルを実行し、構造化結論サマリを取得できる。Segment 0 フラットツール展開は **0 件**（1 行索引のみ）。 |
| **CLI / デーモン運用者** | `agent_os_daemon.exe`・`acp_cli_client.exe`・`acp_kanban_app.exe` で `--profile core / coding / full` と `--enable-service conference` / `--disable-service conference` を指定して起動 | `full`（既定）は全 5 サービス、`coding` は従来の 3 サービス（`kanban` + `shared_board` + `observer`、`conference` 非マウントでトークン増分 `0`）、`core` は 0 件。`conference` 非有効時は `group_chat_send/cancel` が `-32601` Fail-Closed となる一方、1:1 チャットと Workbench `/api/state` は 100% 正常動作し、CLI Bot Mode は自動で `@default` 1:1 ターゲットへ安全フォールバックする。 |
| **FM Agent OS 開発者** | コア 5 パッケージから `GroupChatOrchestrator`・グループ進行プロンプト・`WorkspaceRpcHandlers` 個別デタッチ分岐を完全撤去 | `agent_runtime` が単一アクター／プロセス実行ランタイムへ純化され、`E3-6` がコア 5＋Workbench の全 5 Ring 1 非依存および 5 Ring 1 パッケージ間の相互 import 0 件（全 20 順序対）を常時自動保証。 |

---

## 2. 今回の範囲・対象外・主要な制約

- **今回実装する範囲（`REQ-01`〜`REQ-09` 全 9 件）**:
  1. **コア純化・予約精緻化・共有 RPC 委譲境界（`REQ-01` / `D-2701`〜`D-2703`, `D-2709`）**: `agent_runtime/lib/src/chat/` と `AgentPrompts.buildGroup*` 撤去、`ServiceRegistry._reservedSessionKeyPrefixes` の `{'chat:direct:', 'chat:main', 'consult:', 'default'}` 精緻化、`SessionKey.isGroupChatContextId`（`'chat:group'` ＆ `'conference:'`）Read-Only 隔離＆`sys_ask_persona` 遮断、`GroupChatRpcDelegate` による `chat_history` / `chat_new_session` 疎結合化、`WorkspaceRpcHandlers` デタッチ保護の `hasActiveBotHomeJobs` 一本化、`deriveIsolatedReadOnlyChildConfig` 追加。
  2. **`packages/agent_conference` 新設と 3 プロトコル実装（`REQ-02`, `REQ-03` / `D-2704`〜`D-2707`）**: 12 パッケージ目新設、`ConferenceSystemService`（`ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`, `PersonaUsageGuard`, `conference.round.*` EventBus）、`brainstorm` 100% 互換、`delphi`（`preRoundTranscript` 不変スナップショットによる他者回答完全非混入＋`chat:group` リアルタイム出力両立・Stage 2 統合・境界縮退）、`debate`（1/2/3/4+ 名ロール割当・予算配分）、不正 `protocol` `-32602` ゼロ副作用 Fail-Closed。
  3. **エージェント起点 `conference_convene`（`REQ-06` / `D-2708`, `D-2709`）**: `discoverable` 1 件（`CapRight.read` / `'svc:conference'`）、3 層 Fail-Closed 再帰／権限外遮断、インメモリ短命 `KernelBootstrap` による `conference:convene:*` 隔離・`ConferenceConveneBudget`・単一スロット `ProviderExecutionQueue` 非デッドロック・Quota 単一消費。
  4. **RPC・CLI・Pure-Wire Workbench・プロファイル・純粋性検査・3 `.exe`・As-Built 文書（`REQ-04`, `REQ-05`, `REQ-07`〜`REQ-09` / `D-2710`〜`D-2714`）**: 60 RPC 維持、CLI `/use group [brainstorm|delphi|debate]` ＆ `@default` フォールバック、`KanbanCliRunner` `'conference'` 対応＆`#group-protocol` `<select>`＆`mise run web:embed`、`core`/`coding`/`full` マトリクス、`E3-1`〜`E3-7` 12 pkg 拡張、3 AOT `.exe` 再ビルド＆クリーン `PATH` 実観測、現行 5 文書同期。
- **対象外（厳守）**:
  - 4 つ目以降の議論プロトコル（`structured_review` 等）、会議終了時の `shared_board` 自動 ADR 書き出し等のイベント自動連携ルール、`agent_mcp_hub`（Step 2-2）、`Kernel & Runtime Hook V2`（Step 2-3）、別 `.exe` 分割、ホットマウント。
- **絶対不変制約**:
  - `packages/agent_kernel/` 差分 **0 行**、コア固定 **45 syscall**（`kAcpSyscallCatalog` 44）不変、フル構成 **60 RPC** 不変、Pure-Wire `agent_workbench`（`agent_wire` のみ依存）維持、3 単体 AOT `.exe` 配布維持。

---

## 3. 判断事項

### 解決済み判断（計画中に利用者合意済み・`10_claim.md` §4 記録済み）
1. **`B-1`（`--profile coding` 既定集合）**: **案 1 採用** — `full` のみに `'conference'` を含める（`coding = {'kanban', 'shared_board', 'observer'}` 維持）。
2. **`B-2`（`conference_convene` の有無）**: **案 2 採用** — `discoverable` コマンド `conference_convene`（1 件・ミニ予算＆再帰防止付き）を今回同時実装（`REQ-06` `今回実装`）。
3. **`B-3`（プロトコル選択導線）**: **案 1 採用** — ACP RPC ＋ CLI（`/use group [protocol]`）＋ Web Workbench UI（`#group-controls-bar` `<select id="group-protocol">`）の全経路で選択可能にする。
4. **`B-4`（`delphi` / `debate` 進行・出力方式）**: **案 1 採用** — 既存引数（`@mention` または全員）で決定論的に動作させ、`delphi` 独立意見・統合結論も `debate` 立論・反論・裁定もリアルタイムにタイムラインへ出力する。
5. **`B-5`（検証上限）**: **案 1 採用** — Step 4 先例準拠（決定論的モック LLM 3 プロトコル＆`conference_convene` 自動検証 ＋ 12 pkg `mise run check` ＋ 3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 実観測、`E1`/`E2`/`E3` で完結）。

### 新たな判断事項
- **新たな利用者判断事項はなし**（未決 `B` = 0 件）。

---

## 4. 未確認事項と影響・検証方針

- **未確認の技術的前提**: **なし**（新規外部依存・外部 API・新規 OS FFI は一切なく、基準コード `28162b6` の機械検索棚卸しと既存 cheatsheet 群で技術成立性を確認済みのため先行調査 WP は不要）。
- **検証区分**: 全 9 要件（`REQ-01`〜`REQ-09`）を **`E1` / `E2` / `E3` のみ（`EX` 不要）** で検証完結する。

---

## 5. 正本へのリンク一覧

| 文書 | 役割 |
| :--- | :--- |
| [10_claim.md](./10_claim.md) | 要望・背景・実コード `E3` 調査結果・解決済み判断 `B-1`〜`B-5` |
| [20_app_requirement.md](./20_app_requirement.md) | 利用場面 ①〜④・現行と変更後の対比・範囲と対象外 |
| [30_requirement.md](./30_requirement.md) | `REQ-01`〜`REQ-09` の受け入れ条件・確認方法・検証範囲（**受入条件の正本**） |
| [40_specification.md](./40_specification.md) | 全体構造・12 パッケージ DAG・`D-2701`〜`D-2714` マップ・一元規約・全変更ファイル一覧 |
| [42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) | 詳細設計 1: コア純化・予約精緻化・`'conference:'` Read-Only 隔離・`GroupChatRpcDelegate`・`ConferenceSystemService`・`brainstorm` 互換 |
| [42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) | 詳細設計 2: `delphi`（他者回答完全非混入＋リアルタイム出力）・`debate`（1/2/3/4+ 名ロール割当）・`conference_convene`（3 層遮断・隔離・非デッドロック） |
| [42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) | 詳細設計 3: ACP RPC・CLI `/use group`・Pure-Wire Workbench `#group-protocol`・3 段階プロファイル・`E3-1`〜`E3-7`・3 `.exe`・As-Built 同期 |
| [41_work_packages.md](./41_work_packages.md) | 4 Wave・8 WP 分解・ボトムアップ閉鎖順序・排他ファイル所有権・全ファイル割当照合 |
| [50_review_notes.md](./50_review_notes.md) | 独立計画レビュー所見・対応履歴（`PT-05`〜） |
| [env_manifest.md](./env_manifest.md) | 環境宣言（基準 `28162b6`・ツールチェーン・3 `.exe` ベースライン・221 テスト資産・照合方法） |
| [90_status.md](./90_status.md) | 進捗管理正本 |

---

## 6. 今回固有の確認ポイント（レビュー観点）

1. **`delphi` Stage 1 の同調遮断とリアルタイム配信の厳密両立（`D-2706`）**: `preRoundTranscript`（不変）と `liveTranscript`（リアルタイム追記）の分離、および `VISION_NOT_SUPPORTED` 時の `lastCommittedImageIndexByPersona` 非更新規則により、同一ラウンド内の他者回答非混入と次ラウンド以降の履歴・未読画像整合が破綻なく成立するか。
2. **`conference_convene` の無限再帰遮断・無汚染・非デッドロック（`D-2708`, `D-2709`）**: 3 層防御（CSpace 非付与・`exposurePolicy`・`SyscallAccessGuard`＋`sys_ask_persona` の `allowedInGroupChat: false`）と、インメモリ短命 `KernelBootstrap`（`deriveIsolatedReadOnlyChildConfig`）による `chat:group` タイムライン／`.agent_os/sessions/`／`GrowthCoordinator` 無汚染、および `maxConcurrent = 1` の `ProviderExecutionQueue` 下での非デッドロックが完全に保証されているか。
3. **4-Wave（8 WP）の段階的コンパイル閉鎖と排他所有権（`41_work_packages.md`）**: `WP-1A`（`agent_kanban/test` 追従含む 10/11 pkg 閉鎖）→ `WP-2A`/`WP-2B`（`agent_conference` 新設 11/12 pkg 閉鎖）→ `WP-3A`（`agent_acp` 統合 12/12 pkg 閉鎖）→ `WP-3B ∥ WP-3C`（`web:embed` 独占・交差 `∅`）→ `WP-4A → WP-4B` の各 Gate でコンパイル破壊やロック競合なく進行できるか。
4. **`E3-6`（5 Ring 1 相互 import 0 件＋コア・Workbench シンボル禁止）の網羅性と誤爆ゼロ（`D-2714`）**: `agent_wire` の正当な RPC 定数やコア汎用 Read-Only 隔離（`isGroupChatSession`）を誤爆せず、旧 `agent_runtime/lib/src/chat/` や `GroupChatOrchestrator` 残留を確実に検出できるか。
