tier: Light
state: ready
worklog: disabled
env_manifest: /workspace/docs/plan_20261231_kanban_theme_toggle/env_manifest.md
mode: normal

# 90_status.md — `acp_kanban_app` ダーク／ライトテーマ切替

- **plan**: `docs/plan_20261231_kanban_theme_toggle/plan.md`（計画版 `r1`）
- **env_manifest**: `docs/plan_20261231_kanban_theme_toggle/env_manifest.md`（`ready` 初版）

## ライブ進捗ポインタ
- WP 進行中の一次生証跡（1 カード 1 ファイル）: `/workspace/docs/plan_20261231_kanban_theme_toggle/progress/<cardId>.md`
- ※ WP 実装カードは `90_status.md` 本体を編集せず、上記 `progress/` 配下に receipt を記録する。本体への集約は `Kind: acceptance`（および例外として `Kind: replan` の `RP-xxx` 反映）のみが行い、最終 `state: done` は本流マージ直後の `PlanStatusMainlineFinalizer` が自動確定する。

## 現在の進行
- 現在の工程 / 担当: plan / `miyu`（review: `ququi`）
- 工程の結果: ready（`Kind: plan` 本流統合完了後、依存する WP カードが `dependsOnCardIds` により自動 `ready` 昇格）
- 採用計画版: r1 (change=`tzmzzzpouqpn`, baseCommit=`8fe00d8b6c15008f7867101f0b123bbc6ff6c816`, op=`f57bd5d9f0c38b4573b9e58bfb1a19aa89dcdeed57510c746d0e5f087b6063cf6aeb368ea178f40247dffc01b6e14862fc7da577e2334c9b98dbb6d35c5d8a7e` ※提出時点スナップショット) / 改訂案: なし / 再計画要求: なし
- おまかせ合意: なし（グループチャットで確定済みの方針をそのまま反映）
- 受け入れ時の人間確認要否: `不要（既定・自律完結。ユーザー明示指定がある場合のみ「要」）`
- 反復累積カウント: REQ差し戻し上限=3（全REQ: 0/3 ※二次修正 Repeat を累積加算）, ゴール全体RP上限=2（0/2）
- 現在の作業 / 次の作業: 計画策定完了 / 本流統合完了後、依存する WP カードへ自動引き渡し
- 保留理由 / 再開条件: なし

## 本流統合状態（6 項目必須・`state: accepting` → `state: done` の確定記録）
- **統合状態**: `未統合`
- **対象 `changeId`**: `-`
- **確定 `commitId`**: `-`
- **統合手段**: `-`
- **統合者**: `-`
- **統合後検証結果**: `-`

## WP 実行順・統合記録（`Kind: acceptance` がカード `done` かつ 本流統合済み receipt からコンパイル）
| 実行順 | WP | Card ID | 依存元 (`dependsOnCardIds`) | 担当 / レビュー | Receipt `changeId` | `jj log` 確定 `commitId` | 状況 | Receipt 参照 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | WP-1 | `theme-wp1-20261231` | `["theme-plan-20261231"]` | `chato` / `tillhi` | - | - | todo | `progress/theme-wp1-20261231.md` |
| 2 | ACC | `theme-acc-20261231` | `["theme-wp1-20261231"]` | `kurumi` / `default` | - | - | todo | - |

## REQの実装・受け入れ
| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | ダークトークン維持・ライト上書き・`color-scheme`・直書き色監査とコントラスト確保 | D-001 | 今回実装 | CSS 契約テスト＋Headless Edge 実ブラウザ計算スタイル／コントラスト実測 | E1, E2, E3 | WP-1 | todo | - | unverified |
| REQ-02 | 「実行・承認」パネル末尾の「外観」2値切替・即時反映・キーボード/フォーカス・FOUC防止 | D-002 | 今回実装 | DOM/イベント契約テスト＋Headless Edge キーボード・FOUC 観測 | E1, E2, E3 | WP-1 | todo | - | unverified |
| REQ-03 | `localStorage` 保護・有効値優先の再読み込み・書込失敗時その場有効・origin スコープ | D-003 | 今回実装 | 保存ロジック契約テスト＋CDP 保存失敗 2 ケース分離再現 | E1, E2, E3 | WP-1 | todo | - | unverified |
| REQ-04 | 10ファイル/JS8本固定・禁止契約維持・生成物方針・回帰・現行文書更新 | D-004 | 今回実装 | `mise run web:check` / `mise run check`・52 routes・Pure-Wire・文書照合 | E1, E2, E3 | WP-1 | todo | - | unverified |

## クローズ前チェックリスト（`Kind: acceptance` / 例外直遷移時に確認）
- [ ] 未実行・未検証項目を `pass` にしていない
- [ ] 自律クローズ原則に従っている（既定は人間確認不要）
- [ ] 隔離 WS に加え、本流 `@` 上に一時生成物（`.planworks/`、一時バイナリ等）がないことを確認済み
- [ ] ルート `README.md` 等の利用者向け現行文書の要否を確認済み
- [ ] 踏んだ地雷・知見の還流完了
- [ ] `blocked` / `paused` / 取り下げ・削除済みカードの状態遷移と処置結果を履歴へ記録済み
- [ ] ゴール変更の承認、および `reviewer` 省略での `done` 直遷移（該当する場合）の記録済み

## 復元用履歴
- H-01: 対象=plan(r1) / カード=`theme-plan-20261231` / 対象版=change=`tzmzzzpouqpn`, baseCommit=`8fe00d8b6c15008f7867101f0b123bbc6ff6c816`, op=`f57bd5d9f0c38b4573b9e58bfb1a19aa89dcdeed57510c746d0e5f087b6063cf6aeb368ea178f40247dffc01b6e14862fc7da577e2334c9b98dbb6d35c5d8a7e` / 結果=初期化（`state: ready`） / 引き渡し=本流統合完了後に `theme-wp1-20261231` が自動 `ready` 昇格
