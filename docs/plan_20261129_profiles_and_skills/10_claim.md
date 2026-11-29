# 10_claim.md — 要望・背景・当初の課題と不確実性（マルチペルソナ Bot・自己進化スキル・常駐アクター基盤）

- **プラン**: `docs/plan_20261129_profiles_and_skills/`
- **プロセス区分**: `Full`（新規システムコール群・`CapRight.skillGrow`・`VfsNamespace` 多層 ACL・`ContextAssembler`・5 階層スキル探索・リポジトリ共有 `JjDriver` ロック・プロバイダ別優先度実行キュー・永続バックグラウンドジョブと事後内省・永続 Suspend/Resume・ACP `_fm_agent_os/*` 拡張を含むアーキテクチャ拡張）
- **作成日**: `2026-11-29`
- **基準ソース版**: Git / Jujutsu colocated `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`（製品コード `packages/*` 未コミット差分 `0` 件）
- **主根拠**:
  - マスター計画（直接基準）: [00_nextplan.md](./00_nextplan.md)
  - 構想原案: [fm_agent_kernel_next_action.md](./fm_agent_kernel_next_action.md)
  - 実現性レビュー: [fm_agent_kernel_next_action_review.md](./fm_agent_kernel_next_action_review.md)
- **関連文書**:
  - 利用場面・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求一覧・受け入れ条件（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗正本: [90_status.md](./90_status.md)

---

## 1. 背景と当初の要望

`fm-agent-kernel` は Stage 1〜3 および後続改善を通じて、保護リング（Ring 0 / Ring 2 / Ring 3）、Capability / Quota 会計、VFS（`/workspace`・`/skills`）、Jujutsu (`jj`) ネイティブの並列ワークスペース・多親マージ・Stacked Changes、Dirty Page Swap、7 LLM プロバイダ対応のプロンプトキャッシュ自動最適化、ならびに ACP v1 `stdio` デーモン・CLI・ローカル Web カンバンを備えたコーディングエージェント OS として稼働している。

次なる進化（Stage 4 構想：[fm_agent_kernel_next_action.md](./fm_agent_kernel_next_action.md)）として、従来の「クライアント主導の単発コーディングセッション実行器」という枠組みを維持したまま、**専用 `jj` リポジトリ（Bot ホーム）を拠点とするパートナー Bot／マルチペルソナ常駐稼働**、**作業経験を通じた `skills/` と記憶の自律的な自己進化（Retrospective）**、および **マルチアクター並行制御と永続 Suspend / Resume** へと拡張することが求められた。

事前レビュー（[fm_agent_kernel_next_action_review.md](./fm_agent_kernel_next_action_review.md)）および現行コードベースとのギャップ解消を経たマスター計画（[00_nextplan.md](./00_nextplan.md)）に基づき、利用者と以下の範囲・方針を合意している。

1. **今回の対象範囲（1 回の Full プランとして策定・実装・確認）**:
   - [00_nextplan.md](./00_nextplan.md) の **Phase 1（コンテキスト合成・段階的スキル読込・モデル解決・`context inspect`）**、**Phase 2（永続バックグラウンドジョブ・事後内省によるスキル自己進化・Bootstrap 誕生モード）**、および **Phase 3（共有 `JjDriver` ロック・マルチアクター常駐・優先度キュー・永続 Suspend/Resume）** の実装と確認。
2. **後続移管（今回対象外）**:
   - [00_nextplan.md](./00_nextplan.md) の **Phase 4**（`board/cards/<cardId>/card.md` カンバン永続化と `StackedTaskManager` 再起動復元、職務分掌ガード `SEGREGATION_OF_DUTIES_VIOLATION`、カード予算と代表 Bot 調整予算の二階層分離、`sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition`、および 3 ペイン統合 Web ワークベンチ UI）は次回の別プランへ移管する。
3. **維持条件と品質基準の規律**:
   - モード A（`--bot-home` 未指定の従来 CLI / ACP コーディングエージェント）の 100% 後方互換、既存 4 パッケージ全自動テスト（57 ファイル・383 件）、自動純粋性検査 `E3-1`〜`E3-5`、7 LLM プロバイダのプロンプトキャッシュ最適化、および全 3 本の単体 AOT `.exe` ビルドを維持する。
   - 利用者が求めていない勝手な数値目標（レイテンシ ms 目標やキャッシュヒット率 % の合否閾値等）は新設せず、プロンプトキャッシュに関しては Run 内の版の一貫性および Prefix 不変性を合否基準とする。

---

## 2. 対象者（ステークホルダー）

1. **CLI / ACP コーディングエージェント利用者（モード A）**:
   - 既存の起動方法・操作感を一切変えずに従来機能をそのまま使い続けたい。さらに開発対象リポジトリに `AGENTS.md` や `.agents/skills/` が置かれていれば自動的に規約・スキルとして認識され、LLM を呼ばずに `context inspect` で合成結果を確認したい。
2. **パートナー Bot ／ マルチペルソナ利用者（モード B / C）**:
   - 専用 `jj` リポジトリ（Bot ホーム）で固有の人格（`SOUL.md`）・役割（`AGENTS.md`）・記憶（`MEMORY.md`）・熟練スキル（`skills/`）を持つパートナー Bot（および `profiles/<id>/` の専門サブ Bot）を育てたい。
   - 空の Bot ホームからは対話だけで初期プロファイルを誕生（Bootstrap）させ、日々の作業や手戻り経験からベースプロンプトを肥大化させずに `skills/` として手順知を蓄積させ、`jj` 履歴から成長過程の確認や悪癖の巻き戻しを行いたい。
   - ローカル LLM（Ollama 等）で裏ジョブが動いていてもリアルタイム対話が詰まらず、Bot からの確認質問（`needs_input`）に対してはデーモン再起動後でも文脈を失わず回答して作業を再開させたい。
3. **カーネル・ランタイム開発者 / 保守者**:
   - 自然言語の禁止事項に頼らず、`VfsNamespace` 多層 ACL・`CapRight.skillGrow`・Kernel Validator・`JjRepositoryLockRegistry` によって権限境界と `jj op log` の整合性を機械的に強制し、4 パッケージの保護リング分離（`E3-1`〜`E3-5`）を厳格に維持したい。

---

## 3. 当初の構想と現行コードベースのギャップ・解決課題

[fm_agent_kernel_next_action.md](./fm_agent_kernel_next_action.md) の構想を現行実装へ適用するにあたり、[fm_agent_kernel_next_action_review.md](./fm_agent_kernel_next_action_review.md) と [00_nextplan.md](./00_nextplan.md) §1 で特定された主要な構造的課題は以下の 8 点である。

| # | 領域 | 現行の制約・構想原案とのギャップ | 本プラン（Phase 1〜3）で解決する要諦 |
| :---: | :--- | :--- | :--- |
| 1 | **パッケージ分離と純粋性 (`E3`)** | Ring 0 (`agent_kernel`) は `yaml` / `http` / `dart:ffi` / `stdout` 禁止（`E3-1`）、`JjDriver` は単一 `_mutex` 宣言（`E3-2`）、デーモン経路は直接 `stdout` 禁止（`E3-3`）が機械検査されている | 純粋契約（`ExecutionRoots`, `ContextAssembler`, `StopReason` 等）を `agent_kernel`、YAML/FS/永続ストアを `agent_drivers`、スケジューラ・内省ランナーを `agent_runtime`、ACP RPC・CLI を `agent_acp` に厳密配置する |
| 2 | **派生ワークスペースでの人格誤読** | Bot ホームから切った `.agent_os/ws/*` ワークスペースには代表 Bot 用の `AGENTS.md` や `./skills/` が別パスで現れるため、絶対パス一致だけではサブ Bot が対象プロジェクト規約として誤読する | パス文字列比較ではなく **`.jj/repo` 実体解決によるリポジトリ同一性判定（`isTargetDerivedFromAgentHome`）** を導入し、Bot ホーム派生ワークスペースでの代表 `AGENTS.md` / `./skills/` 誤読を遮断する |
| 3 | **3 セグメントメモリとキャッシュ維持** | `VirtualContextMemory` は Segment 0 全体を単一固定システム指示＋ツール定義としてキャッシュする。裏で内省が完了するたびに Segment 0 を書き換えると会話履歴全体の Prefix キャッシュが失効する | Segment 0 を変更頻度順に決定論的合成して Run 内完全固定とし、トランケート警告や成長通知は Segment 2 へ逃がす。長寿命セッションの世代更新は新規 Run・`/reload`・アイドル失効境界に限定する |
| 4 | **スキル参照と Run 内一貫性** | 既に `sys_skill_list` / `sys_skill_read` と CSpace 検査が存在するが、`sys_skill_read` は呼び出し時にホストファイルを都度読むため、Run 中の更新で Tier 1 カタログと本文の版がズレ得る | ツール新設を避け既存システムコールを活用しつつ、Tier 1 カタログにも CSpace フィルタを一貫適用し、`SkillManifest` にロード時スナップショット本文・`sha256` を保持させて同一 Run 内の版一致を保証する |
| 5 | **モデル解決の責務境界** | `LlmHook` は TCB 不変条件としてモデル変更を持たず、実効モデルは `ModelResolver` と `ModelPolicy`（`.agent_os/models.json`）が担っている | `LlmHook` は変更せず、`ModelResolver` を `personaPreferredModel` を含む 6 段階優先順へ拡張し、`ModelPolicy` 検証を必須化する |
| 6 | **`PARENT_TURN_ENDED` と事後内省** | `KernelBootstrap` は親 `LeadAgent` のターン終了時に全子プロセスを `PARENT_TURN_ENDED` で強制回収し、かつ `/skills` は Read-Only マウントである | 親ターンから独立生存する永続 `BackgroundJobQueue`（`.agent_os/jobs/`）を Phase 2 で導入し、隔離 `ws-retro-<jobId>` と専用 `CapRight.skillGrow`・Kernel Validator を持つ短命 `RetrospectiveRunner` で安全に自己更新させる |
| 7 | **共有 `jj` 競合と同一ペルソナ競合** | `JjDriver._mutex` がインスタンス単位、子ワークスペース名が `ws-<pid>` のため複数セッション共有時に衝突する。また同一ペルソナの複数内省は同じ `SKILL.md` / `MEMORY.md` で競合し得る | `.jj/repo` 実体単位の共有 `JjRepositoryLockRegistry` とセッション横断一意命名を導入し、さらに `personaId` 単位で内省ジョブを直列化＋統合時 First-Class Conflict 検出時は `conflict_pending` として安全保留する |
| 8 | **ローカル LLM 詰まりと再起動再開** | ローカル LLM（並列度 1）で裏ジョブが走ると対話応答が待たされる。また確認待ちでプロセスを張り付けると資源を浪費し、デーモン再起動で文脈が失われる | プロバイダ別セマフォ＋`sys_llm_chat` 1 ステップ境界での優先度割り込み（`ProviderExecutionQueue`）と、`StopReason`＋`.agent_os/sessions/` JSONL 永続化による再起動対応 Suspend / Resume を導入する |

---

## 4. 計画フェーズでの技術確認事項（区分 A）と利用者判断事項（区分 B）

### 4.1 調査・観測で確定する技術確認事項（区分 A）
以下の項目は推測で埋めず、`PT-02`（`fm-dev-cheatsheet`）および `PT-03`（`fm-dev-tester`）の事実確認を経て設計文書（`40_specification.md` / `42_spec_*.md`）へ反映する。

1. **`A-01`（Windows 上の `jj workspace` `.jj/repo` 実体形式）**: Windows 11 + `jj 0.46.0` の `jj workspace add --no-colocate` における `.jj/repo` ポインタファイルの内容形式・パス解決挙動の実測確認。
2. **`A-02`（セッション永続化と Resume 整合条件）**: `VirtualContextMemory`（Segment 1 各種 `CanonicalTurn`・`rawReasoningDetails`）、`PageTable`（Clean Page スタブ）、および Dirty Swap 参照を `.agent_os/sessions/` JSONL へ保存し、`agent_os_daemon` 再起動後に復元して `sys_mem_pagein` やツールコール ID 射影と整合させるためのシリアライズ境界確認。
3. **`A-03`（`E3-1`〜`E3-5` 自動純粋性検査の適合境界）**: `stage3_architecture_and_purity_test.dart` の正規表現・import グラフ検査（特に `JjDriver` の `_mutex` 宣言検査や `agent_kernel` 制約）と新規コンポーネント配線の整合確認。
4. **`A-04`（検証手順の実行可能性点検）**: [30_requirement.md](./30_requirement.md) の各受け入れ条件に対する `E1` / `E2` / `E3` 確認方法の実行可能性点検（`PT-03`）。

### 4.2 利用者判断が必要な未決事項（区分 B）の有無
- 利用者との事前合意（Phase 1〜3 を今回実装、Phase 4 を後続移管、外部作業先 `.jj` 必須、勝手な性能数値目標の新設なし）および [00_nextplan.md](./00_nextplan.md) の具体仕様により、目的・範囲・期待結果・維持条件を左右する未解決の矛盾・曖昧さ（区分 B）は **`0` 件** である。
