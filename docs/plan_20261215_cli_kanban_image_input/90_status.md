tier: Full
state: planned
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261215_cli_kanban_image_input`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261215_cli_kanban_image_input/`
- **区分**: `Full`（利用者指定。`acp_cli_client` と `acp_kanban_app` の 2 アプリ横断で、カーネルの画像入力機能を利用可能にする UI / I/O / プロトコル / 検証を計画するため）
- **元要望**: カーネルへ追加済みの画像入力機能を利用できるよう、CLI（`acp_cli_client`）と kanban-app（`acp_kanban_app`）を更新する
- **直前プラン**: `docs/plan_20261215_image_input/`（カーネル・ドライバ・ACP・グループチャット画像入力。CLI / kanban-app の画像添付 UI は対象外として明示）
- **環境宣言**: `docs/plan_20261215_cli_kanban_image_input/env_manifest.md`（作成予定）
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **おまかせ合意**: 未指定（目的・範囲・期待結果・維持条件を変える矛盾や曖昧さが残る場合は `needs_input` で利用者に確認する）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `plan` / Lv.2 plan leader（トップ agent） |
| 呼び出し元 / 返却先 | 利用者 / 利用者 |
| 工程の結果 | 計画中 |
| 基準ソース版 | `318a68a742a18e039b0deb3b398ed9f4fe7facc4`（`@`、空。親 `@-` = `73670d2d0c00c628ab368db604a152d11e1ba15c`「image reading implement」） |
| 採用計画 | 未確定（初回計画版 `r1` を作成中） |
| 現在の作業 / 次の作業 | 要求整理・現行コード事実確認 → 設計 → WP 分解 → 独立レビュー → `ready` 返却 |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ 差し戻し・確認再実行: 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261215_cli_kanban_image_input/10_claim.md` | 未作成 |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261215_cli_kanban_image_input/20_app_requirement.md` | 未作成 |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261215_cli_kanban_image_input/30_requirement.md` | 未作成 |
| 全体設計・詳細仕様 | `fm-dev-architect` | `docs/plan_20261215_cli_kanban_image_input/40_specification.md` および必要に応じ `42_spec_*.md` | 未作成 |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261215_cli_kanban_image_input/41_work_packages.md` | 未作成 |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261215_cli_kanban_image_input/50_review_notes.md` | 未作成 |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261215_cli_kanban_image_input/60_review_packet.md` | 未作成 |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261215_cli_kanban_image_input/env_manifest.md` | 未作成 |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261215_cli_kanban_image_input/90_status.md` | 作成済み |

## 依頼中・予定作業

| 作業ID | 作業 / 対象文書・問い | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| `PT-01` | 要求整理（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`） | `fm-dev-requirement`（起動予定） | 90 作成済み | 依頼予定 | 未着手 |
| `PT-02` | 現行 CLI / kanban-app 画像導線と ACP / Web 境界の設計（`40_specification.md`, `42_spec_*.md`） | `fm-dev-architect`（起動予定） | `PT-01` の結果確認後 | 待機 | 未着手 |
| `PT-03` | WP・依存・確認手順（`41_work_packages.md`） | `fm-dev-taskplanner`（起動予定） | `PT-02` の結果確認後 | 待機 | 未着手 |
| `PT-04` | 独立計画レビュー（`50_review_notes.md`） | `fm-dev-reviewer`（起動予定） | `PT-01`〜`PT-03` 完了後 | 待機 | 未着手 |

## REQ の実装・受け入れ

（初回計画のため未確定。実装・受け入れは未実施。製品 REQ の `pass` は実装後の独立 `fm-dev-acceptance` 判定に基づく）
