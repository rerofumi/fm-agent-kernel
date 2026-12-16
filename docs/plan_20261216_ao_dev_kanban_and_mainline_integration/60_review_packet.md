# 60_review_packet.md — 利用者向けレビュー案内（`ao-dev-kanban` 完成化＆カンバン自動本流マージ統合計画）

- **プラン**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- **計画版 / 工程結果**: 初回計画版 `r1` / **`ready`**（独立計画レビュー `PT-05` 所見 `RV-001`〜`RV-007` 全件解消・独立差分再確認 `PT-05b` 完了、残存阻害事項 `0` 件）
- **進捗管理正本**: [90_status.md](./90_status.md)

---

## 1. 誰のどんな操作・結果が変わるか（変更概要）

1. **グループチャット検討から一括起票〜自律完走が可能になる（`ao-dev-kanban` 完成化）**:
   - `acp_kanban_app.exe` のグループチャット＋共有テキストボードで要件が固まった後、`dependsOnCardIds`（実行依存ゲート）付きで `Kind: plan` → `Kind: wp`（直列・並列） → `Kind: acceptance` カードを **一括起票** するだけで、先行カードの「`done` 承認 かつ 本流マージ完了」をトリガーに後続カードが **自動で最新本流へ追従（`rebase` + `update-stale`）して `backlog -> ready` へ自動昇格・実行** されるようになります（1 枚ずつの手動 `ready` 昇格や、古い `baseChangeId` に取り残される問題が解消されます）。
2. **カード `done` 時に自動で本流へ `jj new` マージされ、中間 `empty` 掃除と `ws-card-*` 回収まで完結する**:
   - **サブエージェントとの構造差の補完**: サブエージェント（Ring 3 `sys_spawn`）は外側に同期待機する親 Ring 2 `LeadAgent` が `sys_wait` → `sys_jj_integrate` → `sys_tx_squash` で本流統合していたのに対し、カンバンカードは独立常駐セッションであり親 `LeadAgent` が存在しませんでした（詳細は [10_claim.md](./10_claim.md) §2）。
   - 新設するデーモン常駐 **`BoardMainlineIntegrator`** が、カード `done` 確定後に非同期 FIFO で **`jj new` による本流 `@` とカード workspace のマージ＋途中に挟まる `empty` コミットの自動掃除**（人間の未確定編集 `@` がある場合は作業を分断せず共存統合）を行い、統合完了後に隔離ワークスペース `ws-card-*` を `archiveCard(abandonChange: false)` で自動回収します（再起動時も `workspaceArchived: true` により誤って `blocked` 化しません）。
3. **コンフリクト発生時は本流を無傷保護し、明確なコンフリクト解消アクションへ遷移する**:
   - マージ競合時は `jj op restore` で本流 `@` を無傷（`hasConflicts: false`）に保ったまま、確定ベース競合は隔離 `ws-card-*` 内に閉じ込めて `done -> conflict`（パターン B-1）、人間の未確定編集 `@` との単独競合は `done -> needs_input` へ遷移させ、解消後の再承認または `[本流へ再統合]`（`board_retry_integrate`）でクリーンに統合完走します。
4. **`Kind: acceptance` の決定論的クローズと、承認ゲート付きプラン一括 `squash` オプション**:
   - `Kind: acceptance` カードの本流マージ直後に純粋 Dart の **`PlanStatusMainlineFinalizer`** が走り、`90_status.md`（`state: done`＋本流統合状態 6 項目）と `docs/plan_index.md`（`state: done`, `completed` 日付）を自動クローズします。
   - さらにプラン完了後、カンバン UI の `[プラン一括 Squash]` または CLI `/kanban plan-squash` から、無関係な人間コミットの巻き込みがないことを機械検査したうえで **`ApprovalGate`（`askUser`）の人間承認を経て複数 WP コミット群を 1 つの確定コミットへ一括 `squash`** できます。

---

## 2. 現在の範囲・対象外・主要な制約

- **対象範囲（`REQ-01`〜`REQ-09`、全 9 件 `今回実装`）**:
  - `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` の 5 パッケージ実装・テスト（新規 12 テストスイート含む）
  - `misc/skills/ao-dev-kanban/` 3 ファイルの暫定記述全面撤去・完成版改訂
  - 現行リファレンス文書（`docs/{ref_app,ref_cli,ref_kernel,feature}.md`）の as-built 更新、単体 AOT 3 バイナリ（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）再ビルド、クリーン `PATH` 実機 `E2` 確認
- **対象外（合意確定）**:
  - スキルディレクトリ可視性・常時自動マウント機構の改修（`A4`：`--skills-dir misc/skills` 等はユーザー環境設定で運用、`/workspace/misc/skills/...` 直接読取フォールバックは維持）
  - 上流汎用スキル `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/` 7 本の変更（0 バイト変更厳守）
  - Patch 単発カードへの `ao-dev-kanban` 必須化（自動本流マージ・WS 自動回収の恩恵自体は通常カードも享受）
  - `agent_wire` / `agent_kernel` の変更および新規外部依存パッケージ・外部 URL（`https?://`）の追加
- **主要な設計制約**:
  - ロック階層 `Level 1 (_cardMutex) → Level 2 (JjDriver._mutex) → Level 3 (JjCliRunner)` の単方向厳守と、`ApprovalGate` 承認待機中・LLM ターン中のロック非保持
  - Pure-Wire 境界（`E3-1`〜`E3-5`）、全 `/api/*` の `X-CSRF-Token` 検証、職務分掌（SoD：未承認 `conflict`/`blocked` カードの `retryIntegrateCard` による `done` 迂回拒否）の厳守

---

## 3. 利用者の判断事項

- **新たな判断は不要です**。
  - 計画開始時のヒアリング回答 **`A1`（Full 一括スコープ）**、**`A2`（`jj new` マージ＋中間 `empty` 掃除＋コンフリクト対応）**、**`A3`（各カード `done` 時自動マージ＋Finalizer＋承認付きプラン一括 `squash` オプション実装）**、**`A4`（スキル常時マウント設定は対象外）** がすべて要件・設計・WP へ反映済みであり、未解決の区分 B は `0` 件です。
  - このまま次工程（`fm-dev-implement`、または本計画自体を現行環境で実装した後の `ao-dev-kanban` 運用）として Wave 1（`WP-1`, `WP-4`, `WP-5` の並列着手）から実装を開始できます。

---

## 4. 未確認事項と影響

- **実装開始を妨げる未確認技術は `0` 件です**。
  - `jj 0.48.0` における `jj new` マージ・`abandon` + `simplify-parents`・2 親マージ後の `describe + new`・dirty `@` での `--no-edit` + `rebase -r`・コンフリクト B-1 隔離・一括 `squash` 直後の `@` 再 `rebase`・無関係コミット混入検出 revset はすべて `PT-01` の隔離 Colocated リポジトリ実測（[jj_mainline_card_merge_and_plan_squash.md](../cheatsheet/jj_mainline_card_merge_and_plan_squash.md)）で確認済みです。
  - 実 `agent_os_daemon.exe` × `acp_kanban_app.exe` のクリーン `PATH` AOT プロセス結合挙動は `WP-6` および独立 `Acceptance` の `E2` 確認で実測検証します。

---

## 5. 計画正本への案内と今回固有の確認ポイント

| 文書 | 役割・参照先 |
| --- | --- |
| 要望・サブエージェント構造比較 | [10_claim.md](./10_claim.md)（§2 に Ring 3 サブエージェント vs カンバンカードの実コード比較表） |
| 利用場面・シナリオ・対象外 | [20_app_requirement.md](./20_app_requirement.md) |
| 要求・受入条件（達成条件の正本） | [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09`） |
| 全体アーキテクチャ・設計項目一覧 | [40_specification.md](./40_specification.md)（`D-1801`〜`D-1822`） |
| 分割詳細仕様書（3 本） | [42_spec_domain_and_jj_mainline_ops.md](./42_spec_domain_and_jj_mainline_ops.md) / [42_spec_runtime_integrator_deps_and_finalizer.md](./42_spec_runtime_integrator_deps_and_finalizer.md) / [42_spec_syscalls_acp_workbench_and_skill.md](./42_spec_syscalls_acp_workbench_and_skill.md) |
| ワークパッケージ・47 ファイル排他所有権 | [41_work_packages.md](./41_work_packages.md)（`WP-1`〜`WP-6`） |
| 独立レビュー・差分再確認記録 | [50_review_notes.md](./50_review_notes.md)（`RV-001`〜`RV-007` 解消済み、`Suggest` `RV-008`・`RV-009` 記録保持） |
| 環境宣言・進捗正本 | [env_manifest.md](./env_manifest.md) / [90_status.md](./90_status.md) |

### 今回固有の主要確認ポイント（実装・受入時）
1. 本流 `@` が空のとき・人間の未確定編集 `H` があるときの双方で、中間 `empty` コミットが残らず人間編集も失われないこと（`REQ-01`）。
2. コンフリクト発生時に本流 `@` が `hasConflicts: false` のまま無傷で保たれ、解消後の `retry_integrate` または再承認で完走すること（`REQ-02`）。
3. 自動アーカイブで `.agent_os/ws/card_*` が削除された完了カードや一括 `squash` 済みカードに対しても、デーモン再起動で `blocked` 降格せず、UI の `[jj diff]` が正常に差分を返却すること（`REQ-05`, `REQ-06`, `RV-006`）。
