tier: Full
state: planned
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261216_ao_dev_kanban_and_mainline_integration`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- **区分**: `Full`（利用者確認済み：`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` の複数パッケージ横断で、カンバンカード `done` 時の `jj new` 本流マージ＆中間 `empty` 掃除・コンフリクト対応ワークフロー、依存カード実行ゲート `dependsOnCardIds` と着手時最新本流追従、プラン完了時の `90_status.md` / `plan_index.md` 決定論的クローズおよび承認付き複数 WP 一括 `squash` オプション、`ws-card-*` 自動回収と RPC/CLI/UI 露出を実装し、併せて `misc/skills/ao-dev-kanban/` を暫定版から完成版へ仕上げる広い影響の計画）
- **元要望・事前検討ログ**: 利用者依頼、`docs/plan_20261216_ao_dev_kanban_and_mainline_integration/board_1797345971217.md`（元ファイル `C:\Users\rero2\ao_bots\shared_boards\board_1797345971217.md` のスナップショット）、および利用者ヒアリング回答 `A1`〜`A4`
- **環境宣言**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **利用者合意・おまかせ記録（A1〜A4）**:
  - **A1（区分・スコープ）**: 選択肢［Full: 自動本流統合＋`dependsOnCardIds` 自動昇格＆着手時最新本流追従＋`ao-dev-kanban` 完成版一括 / Full: `dependsOnCardIds` 無し / Light: スキルのみ］ → **採用**: Full 一括計画 → **理由**: 一括起票した `backlog` カードが古い本流 `baseChangeId` のまま始まる構造的欠陥と、手動 `ready` 昇格の手間を同時に解消し、`acp_kanban_app.exe` で `ao-dev-kanban` を自律完走させるため → **残る制約**: 既存 `parentTaskId`（Stacked Changes 系譜）との責務分離・後方互換を維持する。
  - **A2（本流 `@` とカード workspace のマージ・中間 `empty` 掃除・コンフリクト対応）**: 選択肢［本流 `@` 非 empty 時は無条件停止 / `@-` 差し込み rebase / `jj new @ <workspace>` マージ］ → **採用**: **本流 `@` とカード workspace を `jj new @ <workspace>` 相当でマージし、マージの結果途中に挟まった `empty` コミットは掃除（abandon / simplify-parents 等で除去）し、コンフリクトが起きた場合は適切なコンフリクト解消アクションへ遷移させる** → **理由**: `jj` の First-Class Conflicts と多親マージを活かし、人間の本流 `@` 編集を破棄・阻害せずに統合し、かつ空コミット汚染を防ぐため → **残る制約**: 実機 `jj 0.47.1` で空 `@`／非空 `@`／fast-forward／競合時の正確なコミットグラフ・ブックマーク挙動・コンフリクト解消導線を `PT-01` で実測裏取りして設計へ反映する。
  - **A3（プラン完了時の複数 WP 一括 `squash` オプションとボード未決事項の技術細部）**: 選択肢［1 カード=1 コミット固定 / プラン完了時の承認付き複数 WP 一括 `squash` オプションも今回実装 / 毎回テストゲート必須］ → **採用**: **各カード `done` 時は自動マージ（Mode B/C・Workbench 既定 ON、独立レビュー通過で即統合、`Kind: acceptance` ヘッダで Finalizer 発火）としつつ、プラン完了時に複数 WP コミット群を 1 コミットへまとめる人間承認付き（`askUser`）`squash` オプションも今回スコープに含める**（その他の技術細部は合意範囲内でおまかせ） → **理由**: 途中経過の `changeId` 追跡性と、最終的な本流コミット履歴のクリーン化の両立 → **残る制約**: 多親マージを含むプラン履歴に対する `jj squash` 手順を `PT-01` で実測確認し、Ring 2 `askUser` 承認境界を維持する。
  - **A4（スキルディレクトリ可視性・常時マウント）**: **採用**: **今回対象外**（`--skills-dir misc/skills` 等の設定はユーザー環境設定で解決する運用とし、本プランの製品改修対象に含めない）。
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `plan`（計画中） / Lv.2 plan leader（トップ agent `conversation://f3add3ce-a563-4e4e-ba35-ce2006000f00`） |
| 担当 leader の実行参照 | `conversation://f3add3ce-a563-4e4e-ba35-ce2006000f00` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-plan` 形式依頼） / 利用者 |
| 工程の結果 | **`ready`**（初回計画版 `r1`：`REQ-01`〜`REQ-09`、`D-1801`〜`D-1822`、`WP-1`〜`WP-6` 策定完了。独立計画レビュー `PT-05` の `Must-fix` 全 7 件 `RV-001`〜`RV-007` 解消・独立差分再確認 `PT-05b` にて `ready` 判定確認済み、未解消 `Critical` / `Must-fix` / 区分 B すべて `0` 件） |
| 基準ソース版 | Git HEAD / `jj @-` `e97dfab651c5261ec5485c395b8645cfd62336c4`（`changeId=tvqskoyq`, `main*`）、計画開始時 `jj @` `947faf17`（`changeId=tqlovyyp`）、`opId=f08c38392b9c`、製品・スキルコード変更 `0` 件、既存テスト `138` ファイル |
| 採用計画 | 未採用（`implement` 開始時に初回計画版 `r1` を採用） |
| 利用可能な計画版 | **初回計画版 `r1`（`ready` 確定版）**（復元・照合参照: 基準コミット `e97dfab651c5261ec5485c395b8645cfd62336c4`、`docs/plan_20261216_ao_dev_kanban_and_mainline_integration/env_manifest.md`、`docs/plan_20261216_ao_dev_kanban_and_mainline_integration/60_review_packet.md`、`docs/plan_20261216_ao_dev_kanban_and_mainline_integration/50_review_notes.md` §5） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 計画工程の全作業完了（`PT-01`〜`PT-05b` すべて回収・履歴節 `H-01`〜`H-08` へ移記済み、稼働中子 agent `0` 件） / 利用者へ `ready` を返却（次工程 `fm-dev-implement` では Wave 1 として `WP-1`, `WP-4`, `WP-5` から並列実装開始可能） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ 差し戻し・確認再実行: 全 REQ 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 事前検討ボード控え | 利用者提示（事前検討資料） | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/board_1797345971217.md` | 保存済み |
| `jj 0.48.0` 本流マージ・空掃除・範囲 Squash 実測チートシート | `fm-dev-cheatsheet` | `docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md`（および `docs/cheatsheet/index.md` 更新） | 完成・照合済み（`PT-01`） |
| 要望・背景・サブエージェント比較・仮説 | `fm-dev-requirement` | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/10_claim.md` | 完成・照合済み（`PT-02`） |
| 利用場面・カンバン運用フロー・範囲／対象外 | `fm-dev-requirement` | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/20_app_requirement.md` | 完成・照合済み（`PT-02`） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/30_requirement.md` | 完成・照合済み（`PT-02`） |
| 全体設計・分割詳細仕様 | `fm-dev-architect` | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/{40_specification.md,42_spec_domain_and_jj_mainline_ops.md,42_spec_runtime_integrator_deps_and_finalizer.md,42_spec_syscalls_acp_workbench_and_skill.md}` | 完成・`RV-001`〜`RV-007` 改訂済み（`PT-03`, `PT-03b`） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/41_work_packages.md` | 完成・`RV-001`〜`RV-006` 同期済み（`PT-04`, `PT-04b`） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/50_review_notes.md` | 完成・`ready` 確認済み（`PT-05`, `PT-05b`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/60_review_packet.md` | 完成・保存済み |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/env_manifest.md` | 完成・保存済み |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/90_status.md` | `plan` 完了・`ready` 同期済み |

## 依頼中・予定作業（共有作業ツリー・編集範囲排他分離）

| 作業ID | 作業 / 対象文書・問い | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （計画工程の未了作業なし） | `PT-01`〜`PT-05b` 全作業完了・履歴節 `H-01`〜`H-08` へ移記済み | — | 初回計画版 `r1` `ready` 確定済み | 完了 | 次工程 `fm-dev-implement` にて Wave 1（`WP-1`, `WP-4`, `WP-5`）から実装開始可能 |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | カード `done` 時の非同期自動本流マージ（`jj new` マージ・中間 `empty` 掃除・FIFO 直列化・3 重冪等ガード） | `D-1801, D-1803, D-1804, D-1805, D-1809, D-1816` | 今回実装 | `dart test`（空/非空 `@` マージ・空掃除・FIFO・冪等・再起動収束）＋実デーモン `done` 観測＋ロック境界照合（詳細は `30_requirement.md` §2 REQ-01） | `E1`, `E2`, `E3` | `WP-1, WP-2, WP-6` | `todo` | - | `unverified` |
| `REQ-02` | 本流マージ時のコンフリクト検出・本流保護とコンフリクト解消アクション遷移・再統合（A2） | `D-1802, D-1806, D-1810` | 今回実装 | `dart test`（競合時本流無傷・自動リトライ禁止・`system` 限定遷移・解消後再統合）＋実機競合再統合観測＋状態機械照合（詳細は `30_requirement.md` §2 REQ-02） | `E1`, `E2`, `E3` | `WP-1, WP-2, WP-3, WP-4, WP-6` | `todo` | - | `unverified` |
| `REQ-03` | 実行依存ゲート `dependsOnCardIds`（未達ブロック・自動 `ready` 昇格）と未着手ルートカード最新本流追従・子 `syncCardAndCascade` | `D-1801, D-1803, D-1804, D-1807, D-1811, D-1812, D-1813` | 今回実装 | `dart test`（循環検証・依存ブロック・一括起票自動昇格＆最新本流 rebase 追従・親子 cascade）＋実機連鎖昇格観測（詳細は `30_requirement.md` §2 REQ-03） | `E1`, `E2` | `WP-1, WP-2, WP-6` | `todo` | - | `unverified` |
| `REQ-04` | `Kind: acceptance` 2 段階確定と決定論的 `PlanStatusMainlineFinalizer` による本流 `90_status.md` / `plan_index.md` 自動クローズ | `D-1801, D-1802, D-1814` | 今回実装 | `dart test`（`accepting -> done` 6項目＆`plan_index.md` 更新・異常時無書き換え `needs_input` 停止）＋実機クローズ観測（詳細は `30_requirement.md` §2 REQ-04） | `E1`, `E2` | `WP-1, WP-2, WP-6` | `todo` | - | `unverified` |
| `REQ-05` | プラン完了時の人間承認ゲート（`askUser`）付き複数 WP 一括 `squash` オプション（A3） | `D-1801, D-1803, D-1808, D-1815, D-1818` | 今回実装 | `dart test`（多親プラン一括 `squash`・無関係コミット混入拒否・`askUser` 承認/拒否/`allow_once` 連動）＋実機 API 観測（詳細は `30_requirement.md` §2 REQ-05） | `E1`, `E2` | `WP-1, WP-2, WP-3, WP-4, WP-6` | `todo` | - | `unverified` |
| `REQ-06` | 隔離ワークスペース `ws-card-*` の AND 条件付き自動アーカイブ回収と `workspaceArchived` 再起動保護 | `D-1801, D-1803, D-1816` | 今回実装 | `dart test`（`abandonChange: false` 自動回収・失敗/子残存保持・親連鎖回収・再起動 `restoreAndReconcile` 非劣化）＋実機 WS 回収観測（詳細は `30_requirement.md` §2 REQ-06） | `E1`, `E2` | `WP-1, WP-2, WP-6` | `todo` | - | `unverified` |
| `REQ-07` | Bot システムコール・ACP `_fm_agent_os/*` RPC・CLI・`acp_kanban_app` UI 拡張（依存・統合バッジ・再統合・アーカイブ・削除・プラン一括 `squash`） | `D-1810, D-1817, D-1818, D-1819, D-1820` | 今回実装 | `dart test`（syscall/RPC/CLI/REST/CSRF/UI アセット）＋実起動 HTTP/WS ラウンドトリップ観測＋UI 構造照合（詳細は `30_requirement.md` §2 REQ-07） | `E1`, `E2`, `E3` | `WP-2, WP-3, WP-4, WP-6` | `todo` | - | `unverified` |
| `REQ-08` | `misc/skills/ao-dev-kanban/`（3 ファイル）の完成版改訂（暫定記述解消・新フロー完全整合）と上流 `ao-dev-*` 7 本無改変維持 | `D-1821` | 今回実装 | スキルロード `dart test`＋`ao-dev-kanban` 3 ファイル精読照合＋上流 7 スキル `jj diff` ゼロ確認（詳細は `30_requirement.md` §2 REQ-08） | `E1`, `E3` | `WP-5, WP-6` | `todo` | - | `unverified` |
| `REQ-09` | 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・セキュリティ＆ロック階層境界・後方互換・全テスト＆単体 AOT 3 `.exe` 再ビルド＆実機 `E2` | `D-1801〜D-1805, D-1809, D-1813, D-1815, D-1816, D-1818, D-1820, D-1822` | 今回実装 | `embed_web_assets.dart --check`・全 7 パッケージ `dart analyze` & `dart test`・AOT 3 `.exe` 再ビルド・クリーン `PATH` 実機 `E2`・依存/ロック照合（詳細は `30_requirement.md` §2 REQ-09） | `E1`, `E2`, `E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6` | `todo` | - | `unverified` |

## 履歴

```text
H-01 / PT-02（要求整理・サブエージェント vs カンバン実コード比較・A/B 判定・REQ-01〜REQ-09 定義 / 10_claim.md, 20_app_requirement.md, 30_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://61e18c0c-9635-48db-a57b-e797249e8b70 / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4 (opId=f08c38392b9c)
結果 / 証跡への参照: 完了。docs/plan_20261216_ao_dev_kanban_and_mainline_integration/{10_claim.md,20_app_requirement.md,30_requirement.md} を保存・全量実体照合済み。REQ-01〜REQ-09（全 9 件一意、すべて「今回実装」）を確定し、利用者判断待ち（区分 B）= 0 件、設計引き継ぎ技術境界 A-01〜A-07 を特定。
未了・次の引き渡し: PT-01（fm-dev-cheatsheet）完了後に PT-03（fm-dev-architect による 40_specification.md / 42_spec_*.md 設計策定）へ引き渡し。

H-02 / PT-01（jj 0.48.0 本流マージ・中間 empty 掃除・コンフリクト隔離解消・未着手カード追従・プラン一括 squash 実機検証 / docs/cheatsheet/{jj_mainline_card_merge_and_plan_squash.md,index.md}）:
担当 / 実行参照 / 対象版: fm-dev-cheatsheet / conversation://0801d9a2-da39-4a11-acc9-d3333be8ea5d / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4 (jj 0.48.0, opId=f08c38392b9c 不変)
結果 / 証跡への参照: 完了。docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md 新規作成・index.md 更新・.planworks/pt01_jj_mainline_merge 完全削除済み。①空 @ FF 時の abandon+simplify-parents、②空 @ Parallel 時の 2親マージ M に対する describe+new と resolveNonDestructiveBaseChangeIdLocked 2親防御の必要性、③dirty @ (H) での --no-edit 裏マージ+rebase -s <H> による人間作業非分断＆op restore 完全復元、④(~root()) 必須の冪等判定 revset、⑤競合時のパターン B-1（ws-card-* 隔離 rebase 解消）＋人間 dirty H 単独衝突時の needs_input 分離、⑥一括 squash 直後の @ 落下に対する rebase -s <wc> -d <C_target> 必須手順と H_unrelated 混入/外部分岐検出 revset を実測確立。
未了・次の引き渡し: PT-03（fm-dev-architect による全体・詳細仕様設計）へ引き渡し。

H-03 / PT-03（全体設計・分割詳細仕様・D-1801〜D-1822 策定 / 40_specification.md, 42_spec_domain_and_jj_mainline_ops.md, 42_spec_runtime_integrator_deps_and_finalizer.md, 42_spec_syscalls_acp_workbench_and_skill.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://8dfde4ee-478e-403d-b8bc-611771692b8f / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4 (jj 0.48.0, opId=f08c38392b9c)
結果 / 証跡への参照: 完了。40_specification.md（14,744 bytes < 15 KB）および 3 本の 42_spec_*.md を保存・実体照合済み。D-1801〜D-1822（全 22 件一意、重複 0 件）と REQ-01〜REQ-09 の 100% 対応、PT-01 実測準拠の jj new 本流マージ＆中間 empty 掃除・2経路競合隔離（パターン B-1 vs 人間 dirty @ 単独競合分離）・dependsOnCardIds DFS 循環検査＆自動 ready 昇格＆未着手ルートカード最新本流追従・PlanStatusMainlineFinalizer・ApprovalGate 連動プラン一括 squash（SHA-1 自己参照矛盾回避・@ 落下防止 rebase 含む）・hasUnarchivedDescendantsLocked 分離による親祖先連鎖アーカイブ・RPC/CLI/Pure-Wire UI・ao-dev-kanban 完成版仕様を確定。
未了・次の引き渡し: PT-04（fm-dev-taskplanner による 41_work_packages.md ワークパッケージ分解）へ引き渡し。

H-04 / PT-04（ワークパッケージ分解・全 47 ファイル完全排他所有権・依存 DAG・確認手順策定 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://9c0fc03b-3c04-4b1a-bbfa-cf169055235f / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4 (opId=f08c38392b9c)
結果 / 証跡への参照: 完了。docs/plan_20261216_ao_dev_kanban_and_mainline_integration/41_work_packages.md を保存・実体照合済み。REQ-01〜REQ-09 および D-1801〜D-1822 を WP-1〜WP-6（Wave 1 並列: WP-1, WP-4, WP-5；直列: WP-1 -> WP-2 -> WP-3；最終統合: WP-6 -> 独立 Acceptance）へ分解し、全 47 ファイルの WP 間重複 0 件、hasUnarchivedDescendantsLocked 分離、embed_web_assets.dart 同期、mise.toml 準拠の AOT 3 .exe 再ビルド＆クリーン PATH E2 手順を確定。併せて Lv.2 plan leader が env_manifest.md を作成・保存済み。
未了・次の引き渡し: PT-05（fm-dev-reviewer による独立計画準備完了レビューと 50_review_notes.md 作成）へ引き渡し。

H-05 / PT-05（初回独立計画準備完了レビュー / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://7f7f3e75-ae80-411c-bd18-992ea2e44a67 / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4・初回計画版 r1 候補
結果 / 証跡への参照: 完了（初回判定 not_ready: Critical 0 件 / Must-fix 7 件 [RV-001〜RV-007] / Suggest 2 件 [RV-008, RV-009]）。docs/plan_20261216_ao_dev_kanban_and_mainline_integration/50_review_notes.md を保存・実体照合済み。通常モード規律（workflow-contract.md「Must-fix と Suggest が混在する場合は Must-fix だけを修正し、残った Suggest は見送りとして記録して終了」）に従い、Must-fix 全 7 件（RV-001: dirty @ 起票時の循環防止と Case 1c rebase -r 化、RV-002: 統合エスカレーション済みカード限定の conflict/needsInput/blocked -> done 復帰許可・SoD 保護・blocked ボタン条件・pendingInput 実名整合、RV-003: Finalizer と templates_receipt_90.md の state:/ID列/本流統合状態6項目書式統一、RV-004: waitForIdle({Duration? timeout})/isCardActive/TASK_HAS_DESCENDANTS 実識別子整合、RV-005: ApprovalRequest 実型・AuditLogger? 引数・permission_auto_approved の autoApproved:true 明記、RV-006: workspaceArchived/一括 squash 後の diffForTask & focusTask フォールバック、RV-007: allowedUpdateKeys/X-CSRF-Token/上流7スキル実名/AOT 3 .exe 実名/GET /api/state 修正）を修正対象として採用し、RV-008・RV-009 は Suggest 見送り記録保持（ゲート外）とする。
未了・次の引き渡し: PT-03b（fm-dev-architect: 42_spec_*.md 3本）および PT-04b（fm-dev-taskplanner: 41_work_packages.md）へ限定差分改訂を並列委譲し、完了後に PT-05b（fm-dev-reviewer）で差分再確認を実施する。

H-06 / PT-04b（RV-001〜RV-006 Must-fix に対するワークパッケージ計画の限定差分同期 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://9c0fc03b-3c04-4b1a-bbfa-cf169055235f / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4
結果 / 証跡への参照: 完了。docs/plan_20261216_ao_dev_kanban_and_mainline_integration/41_work_packages.md の WP-1〜WP-5 に RV-001〜RV-006（resolveLatestCommittedMainlineBaseLocked 統一・ケース 1c rebase -r・統合エスカレーション限定 done 復帰・pendingInput 実名・Finalizer 90_status 書式一致・waitForIdle({Duration? timeout})/isCardActive/TASK_HAS_DESCENDANTS 実識別子・ApprovalRequest 実型＆AuditLogger?＆autoApproved:true・アーカイブ/squash 後 diffForTask & focusTask フォールバック）を同期・実体照合済み（全 47 ファイル排他所有権不変）。
未了・次の引き渡し: PT-03b（fm-dev-architect）完了後に PT-05b（fm-dev-reviewer 差分再確認）へ引き渡し。

H-07 / PT-03b（RV-001〜RV-007 Must-fix 全 7 件に対する詳細仕様書 3 本の限定差分改訂 / 42_spec_domain_and_jj_mainline_ops.md, 42_spec_runtime_integrator_deps_and_finalizer.md, 42_spec_syscalls_acp_workbench_and_skill.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://8dfde4ee-478e-403d-b8bc-611771692b8f / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4
結果 / 証跡への参照: 完了。42_spec_*.md 3 本を限定改訂し実体照合済み（D-1801〜D-1822 全 22 件一意維持、旧誤記パターン 13 種残存 0 件確認済み）。RV-001（allocateCardWorkspaceLocked 基準統一＋ケース 1c rebase -r 化）、RV-002（isPostApprovalIntegrationEscalation による統合エスカレーション限定 done 復帰・SoD 維持・blocked 再統合ボタン・pendingInput 実名統一）、RV-003（Finalizer と templates_receipt_90.md の state:/ID列/本流統合状態 6項目正規書式 1文字一致）、RV-004（waitForIdle({Duration? timeout})/isCardActive/TASK_HAS_DESCENDANTS 実識別子統一）、RV-005（ApprovalRequest 実コンストラクタ型・AuditLogger? 引数・permission_auto_approved autoApproved:true 明記）、RV-006（diffForTask メインリポジトリフォールバック・focusTask workspaceArchived スキップ）、RV-007（allowedUpdateKeys/X-CSRF-Token/上流7スキル実名/AOT 3 .exe 実名/GET /api/state 修正）を全件解消。
未了・次の引き渡し: PT-05b（fm-dev-reviewer による独立差分再確認）へ引き渡し。

H-08 / PT-05b（RV-001〜RV-007 解消の独立差分再確認 / 50_review_notes.md §5）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://7f7f3e75-ae80-411c-bd18-992ea2e44a67 / Git HEAD e97dfab651c5261ec5485c395b8645cfd62336c4・初回計画版 r1
結果 / 証跡への参照: 完了（総合ゲート判定 ready: 未解消 Critical 0 件 / 未解消 Must-fix 0 件［RV-001〜RV-007 全 7 件解消確認済み］ / Suggest 2 件［RV-008, RV-009 通常モード見送り記録保持］）。改訂 4 文書（42_spec_*.md 3 本, 41_work_packages.md）を現行実コード・既存テスト・mise.toml・jj 0.48.0 仕様と独立再突合し、旧誤記トークン 13 種残存 0 件・新規退行 0 件・全 47 ファイル排他所有権不変・無変更文書の適合保持を確認。詳細は docs/plan_20261216_ao_dev_kanban_and_mainline_integration/50_review_notes.md §5 を参照。
未了・次の引き渡し: Lv.2 plan leader が 60_review_packet.md・env_manifest.md・90_status.md・docs/plan_index.md を整備し、利用者へ ready を返却。次工程 fm-dev-implement にて Wave 1（WP-1, WP-4, WP-5）から実装開始可能。
```
