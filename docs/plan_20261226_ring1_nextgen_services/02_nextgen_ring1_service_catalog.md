# 次世代 Ring 1 System Service 構想カタログ（Agent OS 機能体系）

[01_post_step4_review_and_conference_assessment.md](./01_post_step4_review_and_conference_assessment.md) の整理を踏まえ、Step 1〜4 完了後の **『束石 (Tsuka-Ishi)』（FM Agent OS）第 2 世代 Ring 1 System Service** の構想をまとめます。

当初の Step 5 候補（`tool_assist`, `conference`, `verification`, `replay`）を最新の実装基盤（`SystemEventBus`, `BackgroundJobPort`, `ServiceSessionContribution` Hook, `ExposureBenchmarkAnalyzer`）の上で再設計するとともに、**「AI エージェントを実行・統治・協調させる OS として何があると本当に便利か」** という視点から新規サービス案を追加しています。

---

## 1. Agent OS サブシステムとしての全体俯瞰マップ

従来の OS（UNIX / L4 / Fuchsia / `systemd` / ZFS / eBPF）におけるシステムデーモン群と対照させると、FM Agent OS の Ring 1 サービス層は以下の **5 つの機能ドメイン（現行 4 ＋ 次世代 9 候補）** として体系化できます。

```mermaid
graph TB
    subgraph Apps["Clients (Plane 2 RPC)"]
        CLI["acp_cli_client"]
        WB["acp_kanban_app (Workbench)"]
        IDE["Zed / ACP IDE"]
    end

    subgraph Agents["Ring 2 / Ring 3 Processes"]
        Lead["LeadAgent / Personas"]
        Workers["WorkspaceWorker / Explorer / WebResearcher"]
    end

    subgraph Ring1["Ring 1 System Services (1-exe Modular Daemons / 相互 import 0)"]
        subgraph D1["① タスク・協調・合議 (Coordination)"]
            Kanban["kanban ✅<br/>(カンバン・積層統合)"]
            SBoard["shared_board ✅<br/>(共有ボード)"]
            Conf["conference 🆕<br/>(合議プロトコル・小会議招集)"]
            Inbox["inbox 🆕<br/>(人間判断スプール・通知ハブ)"]
        end
        subgraph D2["② 実行品質・検証 (Resilience & QA)"]
            Assist["tool_assist 🆕<br/>(ローカルLLM補助・ループ遮断)"]
            Verify["verification 🆕<br/>(jj無菌室ビルド検証・Squashゲート)"]
        end
        subgraph D3["③ 知識・外部接続 (Knowledge & I/O Broker)"]
            Index["index 🆕<br/>(RepoMap・横断知識検索)"]
            McpHub["mcp_hub 🆕<br/>(遅延MCP起動・ツール検疫)"]
        end
        subgraph D4["④ 時間・資源統治 (Time & Resource Governance)"]
            Sched["scheduler 🆕<br/>(Cron・アイドル・イベント自動化)"]
            Gov["governor 🆕<br/>(コスト会計・予算ブレーカ・QoS)"]
        end
        subgraph D5["⑤ 観測・成長・実験 (Observability & Evolution)"]
            Obs["observer ✅<br/>(リアルタイム統計)"]
            Growth["growth ✅<br/>(事後内省・スキル進化)"]
            Replay["replay 🆕<br/>(jjタイムトラベル・A/Bベンチ)"]
        end
    end

    subgraph Core["Ring 0 Kernel & Core Runtime (45 Fixed Syscalls / TCB 不変)"]
        Gate["SyscallGate + Hooks + SystemEventBus + BackgroundJobEngine + JjDriver"]
    end

    Apps --> Ring1
    Agents --> Gate
    Gate --> Ring1
```

### 全候補サービスのアーキテクチャ特性一覧

> **重要原則**: 全候補とも **コア固定 45 syscall 不変・1-exe 単一バイナリ維持** を厳守します。また、`conference` や `mcp_hub` 等は現行基盤のまま **Ring 0（`packages/agent_kernel/`）変更 0 行** で実装でき、Hook 利用サービス群（`tool_assist`, `verification`, `governor`）も先行する **Hook V2 基盤プランで 1 回だけ Kernel/Runtime の Hook 契約を整えた後は、すべて Ring 0 変更 0 行** で増設できます。

| サービス ID | OS での対応概念 | 主な Exposure Tier | Segment 0 増分目安 | 必要 Host Facade | 主な連動プレーン |
| :--- | :--- | :---: | :---: | :--- | :--- |
| **`tool_assist`** | Fault Handler / Auto-correct | `hidden` | **`0 tok`** | `Core` (+ Hook 寄与) | Hook (`Syscall`/`Llm`) + EventBus |
| **`conference`** | Session / Consensus Bus | `discoverable` (1) または `hidden` | `0〜90 tok` | `Core` + `Workspace` + `Runtime` + `Extensions` | Plane 1/2 RPC + EventBus |
| **`verification`** | Clean-Room Verifier / Pre-commit Gate | `discoverable` (2) | `~90 tok` | `Core` + `Workspace` + `Runtime` (+ `TxHook`) | Plane 1/2 + `TxHook` + JobPort + EventBus |
| **`index`** | `locate` / `Spotlight` / Symbol DB | `direct` (1) + `discoverable` (2) | `~180 tok` | `Core` + `Workspace` + `Runtime` | Plane 1/2 + JobPort + EventBus |
| **`scheduler`** | `systemd.timer` / `cron` / `atd` | `discoverable` (3) または `hidden` | `0〜90 tok` | `Core` + `Workspace` + `Runtime` | Plane 2 RPC + JobPort + EventBus |
| **`governor`** | `cgroups` Accounting / Power Governor | `hidden` | **`0 tok`** | `Core` (+ `LlmHook` 寄与) | `LlmHook` + EventBus + Plane 2 RPC |
| **`mcp_hub`** | `udev` / Dynamic Capability Broker | `discoverable` (3) | `~90 tok`（外部 MCP 肥大を劇的削減） | `Core` + `Workspace` | Plane 1/2 + EventBus |
| **`replay`** | `rr` Time-Travel / Benchmark Harness | `hidden`（人間・実験駆動） | **`0 tok`** | `Core` + `Workspace` + `Runtime` | Plane 2 RPC + JobPort + EventBus |
| **`inbox`** | `maild` / Action Center Spool | `hidden`（または `discoverable` 1） | **`0 tok`** | `Core` + `Workspace` | EventBus + Plane 2 RPC |

---

## 2. 各サービスの構想詳細

---

### 2.1 `agent_tool_assist` — 実行自己修復・ローカル/Mid LLM 補助サービス

- **課題背景**:
  - `local-ollama/gemma4:12b` や `qwen3.8:27b` などのローカル／中規模 LLM は、思考力自体は十分でも **「`sys_edit_block` のインデント・1 行ズレ不一致」「複雑な引数の JSON 型ミス」「失敗した同じツール呼び出しの 3〜5 回連打（スラッシング）」** でステップ予算とコンテキストを浪費しやすい。
- **Step 4 完了後の新設計（Segment 0 増分 `0 tok` のミドルウェア方式）**:
  - LLM に専用ツールを公開するのではなく、`ServiceSessionContribution` から **`SyscallHook` と `LlmHook` を注入する `hidden` サービス** として実装する。
- **主な提供機能**:
  1. **`sys_edit_block` ファジー近傍アンカー提示**:
     - `oldText` 一致失敗時、呼び出し元の VFS 読取権限の範囲内で対象ファイルを走査し、空白正規化・行類似度から最も近い箇所（例: `L142-L156`）を特定。「指定された `oldText` は見つかりませんでしたが、`L142-L156` に 92% 類似するブロックがあります（実ファイル抜粋: ...）」を次の推論ステップ末尾（`LlmHookAppendTailNote`）またはエラーヒントとして提示する。これだけで無駄な `sys_read_lines` 往復を 1〜2 ターン削減できる。
  2. **引数スキーマ・サービスコマンド誤りのピンポイント訂正案**:
     - `EINVAL` や未知コマンド指定時に、`ServiceManifest.example` やスキーマ差分から最小限の修正例を生成して返す。
  3. **スラッシング／無限ループ遮断（Doom-Loop Breaker）**:
     - 「同一引数での連続失敗（2 回以上）」や「同一ファイルに対する A→B→A 往復編集」「進捗なき `grep`/`read` 連打」を検知した際、**Segment 0 / 1 の KV Prefix キャッシュを一切壊さない `LlmHookAppendTailNote`（Segment 2 末尾への単発警告注入）** により、方針転換または `sys_report_blocked` による構造化停止へ誘導する。
- **防波堤との整合**:
  - 失敗を勝手に成功へ書き換えることや、承認・権限チェックをバイパスすることは一切しない（再試行は必ず通常の `SyscallGate` Stage 1〜8 を通過する）。

---

### 2.2 `agent_conference` — マルチペルソナ合議・議論プロトコルサービス

- **課題背景**:
  - 既存の `GroupChatOrchestrator`（`U-01` 方式）を `agent_runtime` から Ring 1 へ分離してコアを純化するとともに、「複数ペルソナが順番に喋ると最初の意見に全員が賛成してしまう（同調バイアス）」という課題を解決し、真の集合知を引き出す。
- **主な提供機能**:
  1. **交換可能な議論プロトコル（`protocol` 指定・既定は `hybrid_u01` 100% 互換）**:
     - **`hybrid_u01`（既定）**: 現行の `@mention` 連鎖＋ラウンドロビン `[PASS]` 意図確認。
     - **`delphi`（独立並列評価→統合）**: 参加ペルソナ全員に**他者の回答を見せない状態**で同一課題を並列（または独立コンテキストで）評価させ、最後に司会（または代表ペルソナ）が一致点・対立点を統合する。設計判断やバグ原因推定で同調バイアスを完全に排除できる。
     - **`structured_review`（役割リレー）**: FM Dev Process のように `Architect → Implementer → QA/Reviewer` の固定順で観点を絞ってリレー評価し、合否と指摘一覧を構造化出力する。
     - **`debate`（賛否両論ディベート）**: 意図的に「推進派」「批判・リスク検証派」「裁定者」のロールを割り当て、トレードオフを深掘りする。
  2. **エージェントからの小会議招集（`discoverable`: `conference_convene`）**:
     - カンバン実装中や 1:1 タスク実行中の Ring 2 `LeadAgent` が、1 対 1 の `sys_ask_persona` では判断しきれない設計トレードオフに直面した際、`conference_convene(question, participants: ["architect", "security"], protocol: "delphi", maxRounds: 2)` を呼び出し、**Read-Only・専用ミニ予算枠内**で合議結果サマリを受け取れる。
  3. **議事録・決定事項の自動蒸留（EventBus 連携）**:
     - 会議収束時に `conference.round_concluded` イベントを `SystemEventBus` へ配信し、オプションで `shared_board` への ADR（Architecture Decision Record）追記やカンバンカード議論ログへの転記と連携できる。

---

### 2.3 `agent_verification` — `jj` CoW 無菌室検証・品質ゲートサービス

- **課題背景**:
  - エージェントが「修正完了しました」と自己申告しても、実際にはビルドエラー・静的解析警告・既存テスト破壊が残っていることがある。また、作業中のワークスペース内でエージェント自身がテストを走らせると、一時ファイル汚染や編集競合が起きやすい。
- **Step 4 完了後の新設計**:
  - `JjDriver` の名前付きワークスペース（`ownedWorkspacePrefixes: {'ws-verify-'}`）を使い、**対象コミットのスナップショットを隔離無菌室に展開して検証する**。さらに `TxHook`・`BackgroundJobPort`・`SystemEventBus` の 3 経路に対応する。
- **主な提供機能**:
  1. **宣言的検証スイート（`.agent_os/services/verification/suites.json`）**:
     - リポジトリごとに `fast`（例: `dart analyze`）、`standard`（例: `dart analyze` + 変更パッケージの `dart test`）、`full`（例: `mise run check`）のような定型コマンド列とタイムアウトを宣言（VFS Read-Only 保護により、エージェントが勝手にテストコマンドを `echo ok` に改ざんすることを防止）。
  2. **3 つの発動モード**:
     - **モード A：`TxHook.onTxSquash` 事前品質ゲート（同期）**: エージェントが `sys_tx_squash` を呼んだ際、人間への承認ポップアップを出す**前**に `fast` スイートを自動実行し、コンパイルエラーがあれば `HookBlock` で即座にエージェントへ突き返す（人間のレビュー負担を劇的軽減）。
     - **モード B：カンバン `review` 遷移連動（非同期 `BackgroundJobPort`）**: `kanban.card_transitioned`（`-> review`）イベントを購読し、裏側の `ws-verify-*` で `standard` スイート＋必要に応じた**別モデル（Cross-Model）独立コードレビュー**を実行して結果をイベント配信／レポート保存する。
     - **モード C：オンデマンド呼び出し（`discoverable`: `verification_run` / `verification_status`）**: エージェント自身が作業の節目で無菌室チェックを要求できる。

---

### 2.4 `agent_index` — コード構造 RepoMap・横断知識インデックスサービス

- **課題背景**:
  - 新規セッションや `Explorer` 子プロセスが起動するたび、毎回 `sys_glob` → `sys_grep` → `sys_read_lines` を 5〜12 ステップ繰り返してリポジトリ構造をゼロから把握している。これは特にローカル LLM でコンテキスト窓とターン数を大きく圧迫する。
  - また、過去のカンバンカード（`board/cards/*/card.md`）の議論や Dirty Page Swap 退避ログ、`docs/cheatsheet/` に蓄積された知見を横断検索する高速な手段がない。
- **1-exe 原則を守る純 Dart 設計**:
  - 外部 DB プロセスを別途立てるのではなく、**純 Dart の転置インデックス（BM25）＋構文アウトライン抽出器**（＋ローカル Ollama 稼働時は任意で `/api/embed` ベクトル検索をハイブリッド併用、未稼働時は決定論的 BM25 に自動フォールバック）として実装する。
- **主な提供機能**:
  1. **トークン予算指定付き RepoMap 生成（`direct` または `discoverable`: `index_repo_map`）**:
     - `index_repo_map(pathPrefix?, maxTokens: 1000)` 1 回の呼び出しで、パッケージ依存関係・主要クラス／関数シグネチャ・公開エントリポイントの骨格マップを返す。初動探索を 8 ステップ → **1 ステップ** に短縮しつつ、Segment 0 は汚さない（Segment 2 の Clean Page として扱える）。
  2. **横断ハイブリッド知識検索（`index_search`）**:
     - スコープ（`code` / `docs` / `cards` / `my_memory`）を指定して関連箇所をランク順取得。
     - **厳格なペルソナ隔離**: `my_memory` 検索時は呼び出し元 `ExecutionRoots.personaId` を検証し、他ペルソナの記憶・日誌（`deniedSubpaths`）はインデックス層でも物理分離して絶対に漏洩させない。
  3. **`jj` コミット ID 連動の差分バックグラウンド更新**:
     - `kernel.turn.completed` や `kanban.*` を購読し、`jj` の作業コピー Commit ID が変化したファイルだけを `BackgroundJobPort` のアイドル時に差分更新する（変更がなければコストゼロ）。

---

### 2.5 `agent_scheduler` — 宣言的ルーチン・Cron・イベント駆動オートメーション

- **課題背景**:
  - Step 4 で「永続ジョブを実行・復旧するエンジン（`BackgroundJobEngine`）」がコアランタイムに完成したが、「いつ・どのイベントをきっかけに・どのペルソナに定例作業をさせるか」というスケジューラ層はまだ存在しない。
  - OS における `cron` / `systemd.timer` があれば、コーディング支援だけでなく「常駐開発チーム／個人秘書 OS」としての自律性が一気に開花する。
- **主な提供機能**:
  1. **3 種類のトリガ方式**:
     - **時刻・周期トリガ（Wall-Clock / Interval + スリープ復帰ポリシー）**: Windows デスクトップ PC が夜間スリープ／シャットダウンしていた場合でも、次回デーモン起動時に `catchUpPolicy: skip | run_once` に従って安全に消化またはスキップする。
     - **アイドル遅延トリガ（Idle Trigger）**: 「ユーザーが 20 分間操作していないアイドル時に、未整理メモの要約や軽量リポジトリヘルスチェックを実行」。
     - **EventBus リアクティブトリガ（Event Rule）**: 例「`kanban.card_integrated` が 5 件溜まったら、`release-note` ペルソナが変更サマリを `shared_board` に追記する」といったサービス間連携を、Dart コード変更なしの宣言ルールで結線できる。
  2. **セキュリティ不変条件（勝手な常駐バックドア化の防止）**:
     - スケジュール定義（`<bot_home>/services/scheduler/routines.json`）は `botHomeReadOnlySubpaths` で VFS Read-Only 保護する。
     - ルーチンの登録・変更は人間向け RPC（Plane 2）または **`CapRight.admin` ＋ 人間の明示承認必須** とし、LLM が自発的に無承認の永続スケジュールを仕込むことを禁止する。
     - 自動起動されたセッションは隔離 `ws-sched-*` ワークスペースと厳格な専用クオータ上限内で動作し、`--profile coding` / `--profile core` では一切発火しない。

---

### 2.6 `agent_governor` — コスト会計・予算サーキットブレーカ・適応 QoS ガバナ

- **課題背景**:
  - Step 3 の `observer` は「メモリ上のリアルタイム観測（Read-Only）」に特化しており、再起動を跨いだコスト台帳や、予算超過時の強制ブレーキ・モデル切り替え誘導は持たない。
  - 有料クラウド API（OpenRouter / OpenAI / Gemini）と無料ローカル LLM（`local-ollama`）を併用し、カンバン自律実行や `growth` 裏側内省・`conference` グループ議論を回すようになると、**「誰が・どのカードで・いくら使ったか」「暴走して一晩で数十ドル溶かさないか」** の OS レベル統治（`cgroups` / Power Governor）が不可欠になる。
- **主な提供機能（`hidden`・Segment 0 増分 `0 tok`）**:
  1. **再起動跨ぎの多次元コスト・トークン台帳**:
     - `kernel.llm.io` イベントを購読し、日次・ペルソナ別・サービス文脈別（`chat` / `kanban:cardId` / `growth:retro` / `conference`）・モデル別の実消費トークン・キャッシュ削減額・推定 USD コストを `<bot_home>/.agent_os/services/governor/` に軽量追記保存する。
  2. **2 段階の予算ガバナンス（Soft Nudge & Hard Circuit Breaker）**:
     - **Hard Cap（強制遮断）**: 日次上限やカード別上限を超過した場合、`LlmHook.beforeLlmRequest` が `LlmHookBlock(reason: 'BUDGET_EXCEEDED')` を返して API 課金を確実に止める（カンバンカードは安全に `paused` / `needs_input` へ遷移）。
     - **Soft Cap（80% 到達時の省エネ誘導）**: 残予算が逼迫した際、`LlmHookAppendTailNote` で「残り予算 20% です。探索を絞り速やかに結論をまとめてください」と通知したり、補助セッションの推論強度／ローカルモデル優先ポリシーを提案する。
  3. **CLI `/budget` ＆ Workbench コスト可視化 RPC**:
     - `_fm_agent_os/governor/{summary,ledger,set_policy}` により、人間がいつでもコスト内訳と上限を管理できる。

---

### 2.7 `agent_mcp_hub` — オンデマンド MCP ブローカ・ツール検疫サービス

- **課題背景**:
  - 現行のコア MCP 連携は、起動時に指定した MCP サーバーの全ツール定義を Segment 0 に静的展開する。しかし実用的な MCP サーバー（GitHub, ブラウザ, DB, ドキュメント検索等）を 3〜4 個繋ぐだけでツール数が 50〜100 個に膨れ上がり、**Segment 0 が 15,000 トークン以上肥大化してローカル LLM のコンテキスト窓と精度を圧殺する**（業界全体の MCP 最大の課題）。
- **Ring 1 アーキテクチャによる鮮やかな解決**:
  - Step 1〜3 で内部サービスに対して確立した **Progressive Disclosure（段階的開示）＋ Prefix KV キャッシュ保護** を、そのまま外部 MCP エコシステムへ適用するブローカサービス！
- **主な提供機能**:
  1. **Segment 0 ゼロ膨張の MCP カタログ検索・呼び出し（`discoverable`）**:
     - 外部 MCP ツールスキーマを Segment 0 に一切展開せず、`mcp_hub` の `search_tools(query)` / `describe_tool(server, tool)` / `call_tool(server, tool, args)` 経由で Segment 2 に必要なツールのスキーマだけを取り出して実行する。
  2. **オンデマンド `stdio` プロセス起動とアイドル自動回収**:
     - セッション開始時に全 MCP 子プロセスを立ち上げるのではなく、実際に呼ばれた瞬間に遅延起動（Lazy Spawn）し、一定時間未使用ならクリーンに終了する。
  3. **ペルソナ別サーバー ACL と出力検疫**:
     - 「`researcher` ペルソナにはドキュメント MCP のみ許可、`devops` ペルソナには GitHub MCP を承認付きで許可」といったきめ細かい権限分離と、外部 MCP 由来の巨大応答／プロンプトインジェクション兆候に対する `IoPayloadCapper`・境界タグ付けを行う。

---

### 2.8 `agent_replay` — `jj` タイムトラベル分岐・A/B ハーネス評価サービス

- **課題背景**:
  - `01_idea.md` 以来のテーマである「モデルやプロンプト、ハーネス改善（例: `tool_assist` の有無、`gemma4:12b` vs `qwen3.8:27b`）によって、本当にエージェントの性能が上がったのか？」を再現性高く実験・比較したい。
- **FM Agent OS ならではの強み**:
  - 普通のエージェント基盤では過去のファイル状態の復元が困難だが、FM Agent OS は **Jujutsu (`jj`) ネイティブ** であり、監査ログに Commit ID / Operation ID と全入出力（`syscalls.jsonl`, `llm_io.jsonl`）が残っている上に、Step 3 で **`ExposureBenchmarkAnalyzer`** まで揃っている。
- **主な提供機能（`hidden`・Segment 0 増分 `0 tok`）**:
  1. **任意の過去時点からの無菌ブランチ再実行（Time-Travel Fork）**:
     - 指定した過去セッションのターン（または失敗したカンバンカードの開始コミット）から隔離 `ws-replay-<id>` ワークスペースを切り出し、本流を一切汚さずに「別モデル」「別 ReasoningEffort」「別サービス構成（例: `tool_assist` ON/OFF）」で再試行できる。
  2. **自動 A/B ベンチマークレポート生成**:
     - 同一タスクに対する複数条件の実行結果を `ExposureBenchmarkAnalyzer` ＋ `verification` 合否と統合し、「成功率・ReAct ステップ数・`INVALID_ARGS` 率・累計トークン・KV キャッシュヒット率・所要時間」の比較 Markdown レポートを自動出力する。

---

### 2.9 `agent_inbox` — 人間の判断待ちスプール＆非同期通知ハブ

- **課題背景**:
  - Bot Mode で複数ペルソナ・複数カンバンカード・裏側の `growth` 内省・将来の `scheduler` ルーチンが並行して動くようになると、**「人間がいま確認・判断すべき事項」** があちこちに分散する（`needs_input` で止まったカード、`review` 待ちカード、`growth` の `conflict_pending`、`governor` の予算警告など）。
- **主な提供機能（`hidden`・Segment 0 増分 `0 tok`）**:
  1. **横断 Action Center（判断待ちトリアージキュー）**:
     - `SystemEventBus` 上の全サービスイベントを購読し、「人間のアクションが必要な項目（ブロッカー・レビュー待ち・競合保留・予算警告・完了ダイジェスト）」を優先度付きで `<bot_home>/.agent_os/services/inbox/` に一元集約する。
  2. **CLI `/inbox` ＆ Workbench バッジ連携・ローカル通知アダプタ**:
     - 朝 PC を開いて `/inbox`（または Workbench の受信箱）を見るだけで、自律チームからの全報告と承認待ちを一覧・一括処理できる。任意設定で Windows ローカル通知や Webhook（Discord / Slack 等への片方向通知）へのブリッジもここに閉じ込められる（コアの無通信・ローカル純粋性を一切汚さない）。
