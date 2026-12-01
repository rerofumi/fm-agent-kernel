# 60_review_packet.md — 計画レビュー資料（利用者確認用）

- **プラン**: `plan_20261201_reasoning_effort`（区分: Full / 計画版 `r1` / 結果: **`ready`**）
- **対象基準ソース版**: `main` bookmark / Git commit `829905128290ecfa0130e11988d5291d60b60576`（change `nnsyklypqxuz`、直上空チェンジ `xrsnkvtk` `ffb80574`、作業チェンジ `ynquplrl`）
- **作成日**: `2026-12-01`

---

## 1. 誰の何が変わるか（変更の全体像）

Windows 上で `agent_os_daemon` / `acp_cli_client` / `acp_kanban_app`（または一般の ACP v1 クライアント）を利用する開発者の運用において、LLM モデル指定と同等の **全 4 パッケージ横断（`agent_kernel`・`agent_drivers`・`agent_runtime`・`agent_acp`）の推論強度制御 `ReasoningEffort`** を一貫導入します。

1. **共通 `ReasoningEffort` 7 段階契約と未指定時 100% 互換（`REQ-01`, `B-01`, `B-04`）**:
   - `packages/agent_kernel` に最小段階 `off` を含む 7 段階順序型 `off < minimal < low < medium < high < xhigh < max`（および未指定クリア予約語 `"default"`）を導入し、`LlmChatRequest`・`PersonaManifest`・`SpawnSpec`・`ChildRunningSnapshot`・`StackedTaskNode`・`BoardCard`・`LlmHookContext`・`LlmIoAuditRecord` へ後方互換に統合します。
   - **未指定（`null` / `"default"`）時は全 7 プロバイダでリクエスト JSON に reasoning/thinking 関連キーを一切追加せず、現行動作を 100% 維持します**（`B-01`）。
2. **全 7 プロバイダドライバ対応・最近傍自動シフト・Ollama サイレントオフ防止（`REQ-02`, `B-02`〜`B-04`）**:
   - `openai`（Responses `reasoning.effort`、非 reasoning モデル省略）、`openrouter`（`reasoning.effort`＋既知 `openai/*`・`google/gemini-3+*` サブファミリシフト）、`gemini`（Gemini 3+ のみ `generationConfig.thinkingConfig.thinkingLevel`、**Gemini 2.5 系 `thinkingBudget` は対象外・非生成 `B-03`**）、`local-ollama` / `ollama-cloud`（**`off` 時は `think: false` 送信 `B-04`**、`/api/show` `thinking.values` キャッシュ＋静的ファミリ表で boolean-only モデルへの文字列誤送出によるサイレント思考オフを回避）、`nous-portal` / `openai-compat`（明示指定時のみ `reasoning_effort`）へマッピングします。
   - モデル／プロバイダ切替でサポート段階に差があってもエラー拒否せず、ユーザー指定の抽象値を保持したまま送信時に最近傍対応段階（同距離は低側優先）へ自動シフトします（`B-02`）。
3. **6 段階優先順位解決・永続化・サブエージェント継承／上書き・Kanban / ACP / CLI フル統合（`REQ-03`〜`REQ-06`）**:
   - `turnOverride > sessionSelected > cliExplicit > personaPreferred > daemonDefault > unspecified(null)` の優先順位で解決し、Bot Mode / サスペンド時のみセッションスナップショットへ保存・復元します（Mode A 作業コピーは非汚染、再起動時に古い `--reasoning-effort` CLI 引数は復活させない）。
   - `sys_spawn` 省略時は親ターンの推論強度を自動継承し、明示指定（`"default"` での継承解除含む）時は子ごとに上書きし、Supervisor `fallbackModel` 再試行時も保持します。
   - ACP `configOptions`（`id: 'reasoning_effort'`, `category: 'thought_level'`、`currentValue` はセッション選択値を保持し `"default"` 選択時の UI 巻き戻りを防止）、`session/prompt` `_meta`、`agent_os_daemon --reasoning-effort`、`acp_cli_client`（`/effort`, `/status`, `/context` ゼロ HTTP 診断）、`acp_kanban_app`（トップバー／カード作成ドロップダウン、Mode A 実行ボタン・Bot Mode `needs_input` サスペンド再開を含むカード単位伝搬、純粋 Wire バリデータによる `E3-4` 維持）まで一貫対応します。

### 主要な制約と対象外
- **維持する純粋性・安全境界（`REQ-07`）**: `E3-1`〜`E3-5`（`agent_kernel` 純粋性、子 Isolate の `JjDriver` 非複製、ACP `stdout` NDJSON 純度、`acp_kanban_app` からの `agent_kernel` 等の推移 import 0・外部 CDN URL 0・`127.0.0.1` 固定・CSRF 保護、本番 3 バイナリのバックドア 0）および失敗時副作用 0（Fail-Closed）を維持します。
- **対象外**: Gemini 2.5 系 `thinkingBudget`（`B-03`）、数値トークン予算直接指定、リモートモデルカタログへの動的 effort プロービング追加、クラウド 5 プロバイダへの有償実機ライブ API 疎通ゲート（モック HTTP `E1`＋一次資料突合 `E3` で検証）、新規性能 SLO 設定。

---

## 2. 判断事項

- **新たな利用者判断: 不要**（`B-01`〜`B-04` は利用者合意済みであり、初回レビュー所見 `RV-001`〜`RV-009` も利用者指示に基づき全件計画文書へ反映済みです）。

| ID | 区分 | 確定内容（詳細は [30_requirement.md](./30_requirement.md) §3.2 / [90_status.md](./90_status.md) 参照） |
| :--- | :---: | :--- |
| `B-01` | 利用者合意 | 未指定（`null` / `default`）時は全 7 プロバイダで reasoning/thinking キーを一切追加せず現行動作を 100% 維持 |
| `B-02` | 利用者合意 | モデル／プロバイダ切替時の段階差はエラー拒否せず、抽象値を保持したまま送信時に最近傍対応段階（同距離低側）へ自動シフト |
| `B-03` | 利用者合意 | Gemini 2.5 系（`thinkingBudget` 整数指定）は非対象・非生成とし、Gemini 3+ 系の `thinkingLevel` のみを対象 |
| `B-04` | 利用者合意 | 最小段階 `off` を設け、Ollama（`local-ollama` / `ollama-cloud`）では `off` 指定時に `think: false` を送信 |

---

## 3. 未確認事項と残リスク（計画進行への阻害なし）

- **クラウド／互換サーバーの実機ライブ挙動**（[llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md) §5）:
  - Nous Portal（OpenAPI 上 `reasoning_effort` 未定義）や厳格なローカル `openai-compat` サーバーに対し明示指定で `reasoning_effort` を送った際の受理／無視／HTTP 400 の別、Gemini 3+ の明示キャッシュ `cachedContent` と `thinkingConfig` 併用時の実機挙動、Ollama Cloud の `/api/show` `thinking.values` 返却有無は実機未計測です。
  - `30_requirement.md` §2 により有償・外部ネットワーク依存のライブ疎通は合格必須ゲート対象外と合意されており、未指定時は一切キーを送出しない（`B-01`）ため通常運用への悪影響はありません。
- **実装工程での検証**: `WP-1`〜`WP-6` にて全 4 パッケージ `dart analyze` 0 件・全テスト（既存 89＋新規 5 ファイル）pass・Windows 3 `.exe` AOT ビルド先行生成＆SDK 除外 PATH 起動確認（`E1` / `E2` / `E3`）を実施します。

---

## 4. 独立計画レビュー結果と正本リンク

- **独立計画レビュー・差分再レビュー結果（[50_review_notes.md](./50_review_notes.md)）**:
  - 初回レビュー（`PT-05`）で検出された `Must-fix` 5 件（`RV-001`〜`RV-005`）および `Suggest` 4 件（`RV-006`〜`RV-009`）を `PT-06a`（`fm-dev-architect`）・`PT-06b`（`fm-dev-taskplanner`）・plan leader にて反映し、独立差分再レビュー（`PT-07` `fm-dev-reviewer`）にて **残存 `Critical: 0` 件・残存 `Must-fix: 0` 件・新規指摘 `0` 件** を確認済みです。
  - **次の作業**: **`implement` 工程へ進行可能（`WP-1 → WP-2 → WP-3 → (WP-4 // WP-5) → WP-6` → 独立 `acceptance`）**。

| 正本文書 | 内容 |
| :--- | :--- |
| [10_claim.md](./10_claim.md) | 要望・背景・現行実装の課題・対象利用者 |
| [20_app_requirement.md](./20_app_requirement.md) | 現行/変更後対比・代表シナリオ `S-01`〜`S-06`・範囲と対象外 |
| [30_requirement.md](./30_requirement.md) | 要求一覧（`REQ-01`〜`REQ-07`）・受け入れ条件・A/B 決定記録 |
| [40_specification.md](./40_specification.md) | 全体アーキテクチャ・安定設計 ID（`D-1001`〜`D-1012`）・横断優先順位と副作用/失効正本 |
| [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) | `agent_kernel`・`agent_drivers`（全 7 プロバイダ射影・Ollama `/api/show`・永続化コーデック）詳細仕様 |
| [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md) | `agent_runtime`・`agent_acp`（解決器・子ワーカー・Kanban・ACP・CLI・Wire 純粋ヘルパ）詳細仕様 |
| [41_work_packages.md](./41_work_packages.md) | `WP-1`〜`WP-6` 作業分解・並列所有権マトリクス・3 `.exe` 先行 AOT ビルド順序 |
| [50_review_notes.md](./50_review_notes.md) | 初回レビューおよび独立差分再レビュー（`PT-07`）所見・解消記録 |
| [env_manifest.md](./env_manifest.md) | 環境宣言（基準ソース版・計画成果物 SHA-256・テスト資産・照合方法） |
| [90_status.md](./90_status.md) | 進捗管理正本 |
