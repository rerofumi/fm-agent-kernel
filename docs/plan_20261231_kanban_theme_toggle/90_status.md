tier: Light
state: accepting
worklog: disabled
env_manifest: /workspace/docs/plan_20261231_kanban_theme_toggle/env_manifest.md
mode: normal

# 90_status.md — `acp_kanban_app` ダーク／ライトテーマ切替

- **plan**: `docs/plan_20261231_kanban_theme_toggle/plan.md`（計画版 `r1`）
- **env_manifest**: `docs/plan_20261231_kanban_theme_toggle/env_manifest.md`（`state: accepting` 提出時点スナップショット・最終確定値は `## 本流統合状態` を正とする）

## ライブ進捗ポインタ
- WP 進行中の一次生証跡（1 カード 1 ファイル）: `/workspace/docs/plan_20261231_kanban_theme_toggle/progress/theme-wp1-20261231.md`・`progress/theme-wp1-fix1-20261231.md`（両方とも保全・削除なし）
- ※ WP 実装カードは `90_status.md` 本体を編集せず、上記 `progress/` 配下に receipt を記録する。本体への集約は `Kind: acceptance`（および例外として `Kind: replan` の `RP-xxx` 反映）のみが行い、最終 `state: done` は本流マージ直後の `PlanStatusMainlineFinalizer` が自動確定する。

## 現在の進行
- 現在の工程 / 担当: acceptance / `kurumi`（review: `default`）— **修正カード `theme-wp1-fix1-20261231` 本流統合後の再受け入れ完了（Attempt 3/3・accepting 提出）**
- 担当カード / 作業 `changeId`: `theme-acc-20261231` / `mvrkxxpukssq`（`state: accepting` 提出時点スナップショット）
- 工程の結果: **accepting 提出**（WP-1 `done`＋本流統合済み、修正カード `theme-wp1-fix1-20261231` `done`＋本流統合済み（`vklpzqyrwvur` = `71cfb72e1eb57d0507c0efe3463b265de564e3d7`）、`REQ-01`〜`REQ-04` 全 4 件の独立受け入れ `pass`（REQ-04 は下記の個別 EX 記録付き）、`PlanStatusMainlineFinalizer` による最終確定待ち）
- 採用計画版: r1 (change=`tzmzzzpouqpn`, baseCommit=`8fe00d8b6c15008f7867101f0b123bbc6ff6c816`, op=`f57bd5d9f0c38b4573b9e58bfb1a19aa89dcdeed57510c746d0e5f087b6063cf6aeb368ea178f40247dffc01b6e14862fc7da577e2334c9b98dbb6d35c5d8a7e` ※提出時点スナップショット) / 改訂案: なし / 再計画要求: なし
- おまかせ合意: なし（グループチャットで確定済みの方針をそのまま反映）
- 受け入れ時の人間確認要否: `不要（既定・自律完結。ユーザー明示指定がある場合のみ「要」）`
- 反復累積カウント: REQ差し戻し上限=3（`REQ-01`: 1/3 ※二次修正 `theme-wp1-fix1-20261231` `Repeat: 1/3` を累積加算。acceptance 証跡補完の差し戻しは REQ 不合格ではない）, ゴール全体RP上限=2（0/2）
- 現在の作業 / 次の作業: 独立受け入れ（fix1 反映後の再検証・第 2 回コンパイル・`state: accepting`）完了 / `review`→`default` 承認 `done`→本流マージ→`PlanStatusMainlineFinalizer` 自動確定
- 保留理由 / 再開条件: なし（`fail` / `unverified` / `human-pending` 残件 0 件）

## 本流統合状態（6 項目必須・`state: accepting` → `state: done` の確定記録）
- **統合状態**: `待ち`
- **対象 `changeId`**: `tzmzzzpouqpn`（plan `theme-plan-20261231`）→ `kwvstznqxzpt`（WP-1 `theme-wp1-20261231`）→ `vklpzqyrwvur`（WP-1-fix1 `theme-wp1-fix1-20261231`）→ `mvrkxxpukssq`（acceptance 本カード `theme-acc-20261231`）
- **確定 `commitId`**: `-`（`PlanStatusMainlineFinalizer` が本流統合後に記録）
- **統合手段**: `-`
- **統合者**: `-`
- **統合後検証結果**: `-`（独立受け入れ検証は下記「独立受け入れ検証記録」参照）

## WP 実行順・統合記録（`Kind: acceptance` がカード `done` かつ 本流統合済み receipt からコンパイル）
| 実行順 | WP | Card ID | 依存元 (`dependsOnCardIds`) | 担当 / レビュー | Receipt `changeId` | `jj log` 確定 `commitId` | 状況 | Receipt 参照 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | plan | `theme-plan-20261231` | `[]` | `miyu` / `ququi` | `tzmzzzpouqpn` | `903cbf284ff83195c737e5ae9c9a670b2138d357` | done（本流統合済み・参照親） | - |
| 1 | WP-1 | `theme-wp1-20261231` | `["theme-plan-20261231"]` | `chato` / `tillhi` | `kwvstznqxzpt` | `cd0f571a6abcd54bca45e24f79be13474401adcd`（親 `903cbf284ff83195c737e5ae9c9a670b2138d357`） | done（`hasConflicts: false`・本流統合済み `integratedCommitId` 一致） | `progress/theme-wp1-20261231.md` |
| 1.5 | WP-1-fix1 | `theme-wp1-fix1-20261231` | `["theme-wp1-20261231"]` | `chato` / `tillhi` | `vklpzqyrwvur` | `71cfb72e1eb57d0507c0efe3463b265de564e3d7`（親 `cd0f571a6abcd54bca45e24f79be13474401adcd`） | done（`hasConflicts: false`・本流統合済み `integratedCommitId` 一致・`Repeat: 1/3`） | `progress/theme-wp1-fix1-20261231.md` |
| 2 | ACC | `theme-acc-20261231` | `["theme-wp1-20261231","theme-wp1-fix1-20261231"]` | `kurumi` / `default` | `mvrkxxpukssq` | `-`（本カード統合時に確定・Finalizer 記録） | accepting（review 提出） | - |

## REQの実装・受け入れ
| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | ダークトークン維持・ライト上書き・`color-scheme`・直書き色監査とコントラスト確保 | D-001 | 今回実装 | CSS 契約テスト＋Headless Edge 実ブラウザ計算スタイル／コントラスト実測＋実ソース・差分照合 | E1, E2, E3 | WP-1 / WP-1-fix1 | done | 独立 E1（fix1 反映後再実行）: `kanban_theme_toggle_ui_test.dart` `+10: All tests passed!`／`packages/agent_workbench/test` `+138: All tests passed!`; 独立 E2（fix1 反映後・Headless Edge CDP `1440x900`・両テーマ）: D-001(5) 全対象 **A 表 44 行＋B 表 51 行＝計 95 行**を再実測し **`failsDark=0` / `failsLight=0` / `skipped=0`**。前回 fail 8 行は解消（`button.warn-pill` 休止枠 vs 親 5.92/5.02・vs 自背景 4.85/4.32、`button.warn-pill:hover` 枠 vs 自背景 6.28/5.59、`button.danger-ghost:hover` 枠 vs 親 12.24/4.55・vs 自背景 3.34/3.34・hover 背景 vs 親 3.67/15.22、`button.primary:hover` 枠 vs 親 4.01/8.72、`button.danger:hover` 枠 vs 親 4.04/8.31）＋既存合格行・A 文字 4.5:1 以上も非退行。詳細表は §4.1／§4.2; 独立 E3: `styles.css:1-127` 実読（`:root` 22 宣言字面不変＋`color-scheme: dark`、`html[data-theme="light"]`、fix1 の semantic 枠/充填トークン反映） | pass（独立受け入れ `theme-acc-20261231` / `kurumi`、検証対象 WP-1 `cd0f571a6abcd54bca45e24f79be13474401adcd`＋fix1 `71cfb72e1eb57d0507c0efe3463b265de564e3d7`） |
| REQ-02 | 「実行・承認」パネル末尾の「外観」2値切替・即時反映・キーボード/フォーカス・FOUC防止 | D-002 | 今回実装 | DOM/イベント契約テスト＋Headless Edge キーボード・FOUC 観測＋実ソース照合 | E1, E2, E3 | WP-1 | done | 独立 E1（fix1 反映後）: 同 `+10/+138`（`<head>` 先行初期化・配置・4 タブ・44px/40px 不変）；独立 E2（fix1 反映後再実行）: 実クリック導線 `#btn-open-settings`→`#snav-runtime`→`#theme-radio-light` で即時 `light`／`/api/settings/runtime` POST `0` 件、ArrowLeft/ArrowRight で `theme-radio-dark`/`light` 選択＋`:focus-visible`、outline `solid 2px`（dark `rgb(96,165,250)`/optionBg `rgb(34,34,40)`=6.22、light `rgb(37,99,235)`/`rgb(228,228,231)`=4.07）、保存 `light` で FOUC 観測 `mutations=[light(14ms),light(19ms)]`（`dark` 遷移 0 回）`dcl/raf1/raf2=light`；独立 E3: `index.html:7-16` と `js/03`・`js/08` 実読一致 | pass（独立受け入れ `theme-acc-20261231` / `kurumi`、検証対象 WP-1 `cd0f571a6abcd54bca45e24f79be13474401adcd`＋fix1 `71cfb72e1eb57d0507c0efe3463b265de564e3d7`） |
| REQ-03 | `localStorage` 保護・有効値優先の再読み込み・書込失敗時その場有効・origin スコープ | D-003 | 今回実装 | 保存ロジック契約テスト＋CDP 保存失敗 2 ケース分離再現＋実ソース照合 | E1, E2, E3 | WP-1 | done | 独立 E1（fix1 反映後）: 同 `+10/+138`（`readStoredTheme`/`persistTheme` 個別 try/catch・`setTheme` DOM 先行）；独立 E2（fix1 反映後再実行）: 再読込保持 `light`、不正値 `sepia`→`dark`、未保存→`dark`、ケース①（書込のみ失敗）その場 `dark`（`darkChecked=true`・例外発生・保存値 `light`）／再読込 `light`、②-a（`getItem` 例外）`getItemThrew=true`・`dark`／解除後 `light`、②-b（`localStorage` 無効）`lsThrew=true`・`dark`／その場 UI 切替 `light`／解除後 `light`、`127.0.0.1` `light`→`localhost` `dark`→`127.0.0.1` `light`（origin 依存）。実装者ログは独立根拠へ不使用（自己セッションで再実行）。独立 E3: キー名 `tsuka_kanban_theme`・有効値 `dark`/`light` が `<head>` と `js/03` で一致、origin スコープ・対象外が 4 文書へ記載 | pass（独立受け入れ `theme-acc-20261231` / `kurumi`、検証対象 WP-1 `cd0f571a6abcd54bca45e24f79be13474401adcd`＋fix1 `71cfb72e1eb57d0507c0efe3463b265de564e3d7`） |
| REQ-04 | 10ファイル/JS8本固定・禁止契約維持・生成物方針・回帰・現行文書更新 | D-004 | 今回実装 | `mise run web:check` / `mise run check`・52 routes・Pure-Wire・文書照合＋差分範囲確認 | E1, E2, E3 | WP-1 / WP-1-fix1 | done | 独立 E1（fix1 反映後再実行・詳細は下記 §3）: `mise run web:check` exit 0（`642817 bytes, LF`）、`mise run analyze` 0 issues、`dart test packages/agent_workbench/test` **`+138: All tests passed!`**（テーマ契約 `+10`・52 routes 含む）、`dart format --output=none --set-exit-if-changed`（手編集テストのみ）0 changed、`build:kanban`/`build:daemon`/CLI コンパイル成功。`mise run check`（3 `.exe` ビルド後）exit 1 **`+1563 -4`**（`agent_conference` 2 件＋`agent_drivers/jj_workspace_merge_stacked_test.dart` timeout＋`agent_kanban/persona_syscalls_and_event_bus_test.dart` timeout、`analyze` 0 issues／`web:check` OK）。前回受入セッション実測: failures-only 全 14 パッケージ `+1557 -8`、個別再実行 `+14 pass`（`+5`/`+6`/`+3`）・conference 単体 `+30 -2`・ビルド後 AOT 2 ファイル `+13 pass`。fix1 receipt / reviewer 実測も同クラス（`+1562 -4` / `+1561 -5`）。独立 E3: `web/` 10 ファイル・JS 8 本、`test/*.dart` 20（既存 19＋WP-1 新規 1・fix1 は同ファイル拡張）、禁止契約 grep 0 件、`pubspec.yaml` は `agent_wire` のみ、生成物 `kanban_ui_assets.dart` は `web:check` バイト一致（642817 bytes）・生成ヘッダあり・`dart format` 未適用、4 文書同期、WP-1 変更 11 ファイル＋fix1 変更 4 ファイル以外の差分 0 件（fix1 4 ファイル: `web/styles.css`, `lib/src/kanban_ui_assets.dart`, `test/kanban_theme_toggle_ui_test.dart`, `progress/theme-wp1-fix1-20261231.md`）、本カード差分は docs 3 文書のみ | pass (EX承認: 理由=全 4 クラスの失敗はいずれもテーマ差分と無関係（当該パッケージ diff 0・既存環境依存/並列 timeout/AOT 未ビルド） / 代替=クラス別に個別再実行 +14 pass・conference 単体 +30 -2・ビルド後 AOT +13 pass・`worker` 対象 `+138/138` を実測（詳細は下記 §3 EX 表） / 残リスク=既存 conference 2 件・並列 timeout/flaky・cleanup 後の AOT 未ビルドは全体一括実行で再発し得るため別タスクでの恒久対策要 / 判定=`kurumi`) |

## 独立受け入れ検証記録（`theme-acc-20261231` / `kurumi` — 実装者ログ非流用・独立再実行）

### 1. 独立性・依存・本流統合・receipt 照合
- **独立性**: assignee `kurumi` は plan 著者 `miyu`・WP 実装者 `chato` のいずれとも別人、reviewer `default` も実装者と別人。実装系 hook 0・製品コード／テスト／現行文書の改変 0（本カード変更は `docs/plan_*/` と `docs/plan_index.md` のみ）。
- **実行依存**: `dependsOnCardIds: ["theme-wp1-20261231", "theme-wp1-fix1-20261231"]`。`theme-wp1-20261231` は `state: done`・`integrationStatus: integrated`・`integratedCommitId: cd0f571a6abcd54bca45e24f79be13474401adcd`・`hasConflicts: false`、`theme-wp1-fix1-20261231` は `state: done`・`integrationStatus: integrated`・`integratedCommitId: 71cfb72e1eb57d0507c0efe3463b265de564e3d7`・`hasConflicts: false`（`kanban_board_list` / `kanban_board_get` 実測）。両方の done＋本流統合を確認後に再受け入れを開始した。
- **receipt ⇄ `jj log` 照合**（`sys_jj_log` / `sys_jj_status` / `sys_jj_conflicts` 実測）:
  - `theme-wp1-20261231` receipt `changeId` = `kwvstznqxzpt`（不変一次キー／full `kwvstznqxzptkzqmsmlluqupnonoyruy`）→ 確定 `commitId` = `cd0f571a6abcd54bca45e24f79be13474401adcd`、親 = `903cbf284ff83195c737e5ae9c9a670b2138d357`（= `tzmzzzpouqpn` = `theme-plan-20261231`）。
  - `theme-wp1-fix1-20261231` receipt `changeId` = `vklpzqyrwvur`（full `vklpzqyrwvurqplmuvkqprtottwlykyy`、`Repeat: 1/3`）→ 確定 `commitId` = `71cfb72e1eb57d0507c0efe3463b265de564e3d7`、親 = `cd0f571a6abcd54bca45e24f79be13474401adcd`（WP-1）。実行順は plan（`tzmzzzpouqpn`→`903cbf28`）→ WP-1（`kwvstznqxzpt`→`cd0f571a`）→ WP-1-fix1（`vklpzqyrwvur`→`71cfb72e`）→ ACC（`mvrkxxpukssq`）で一致。fix1 receipt は `implementerState: done`・`changedFiles` 4 ファイル・E1/E2/E3・cleanup を記録。
  - `sys_jj_conflicts(@)` = `hasConflicts: false`、`sys_jj_conflicts(@-)` = `hasConflicts: false`。
- **WP-1 / fix1 receipt 9 項目**: 不変 `changeId`・依存元・`changedFiles`・E1/E2/E3・cleanup・残件（EX 承認 `req_0324` 明記）を確認。`progress/theme-wp1-20261231.md`・`progress/theme-wp1-fix1-20261231.md` は削除せず保全。
- **作業ビュー（レビュー用）**: カード追跡の `workingChangeId` は `mvrkxxpukssq`（本流統合対象・tree は最新本流 fix1 + 最終 docs）。本セッション開始時のカード workspace は WP-1 ベースだったため、`sys_jj_merge` で最新本流 fix1（`vklpzqyrwvur` / `71cfb72e`）を取り込んだレビュー用 merge 表示を `@` に置いた（`@` の親に自動併合された fix1 分は `sys_jj_diff @` の差分に出ず、docs 3 文書のみが差分表示される）。カード完了時は追跡チェンジ `mvrkxxpukssq`（tree に fix1 差分を内包）が本流 fix1 と併合され、本流差分は docs 3 文書のみとなる。

### 2. `env_manifest.md` 独立照合（§2 / §3 / §4）
| 項目 | 宣言 | 独立実測 | 判定 |
| --- | --- | --- | --- |
| §2 基準確定コミット | `8fe00d8b6c15008f7867101f0b123bbc6ff6c816`（`ymrlqunykzym`） | `sys_jj_log` に同 commitId/change・説明一致（WP-1 親の親） | 照合済み（一致） |
| §2 最終対象リビジョン（acceptance 追記） | WP-1 `kwvstznqxzpt` / `cd0f571a6abcd54bca45e24f79be13474401adcd`、fix1 `vklpzqyrwvur` / `71cfb72e1eb57d0507c0efe3463b265de564e3d7` | `sys_jj_log`・`sys_jj_status`・`sys_jj_conflicts`・board card 実測一致（親子関係 plan→WP-1→fix1） | 照合済み（一致） |
| §2 Web 10 ファイル／JS 8 本 | 固定 10（`index.html`, `styles.css`, `js/01`〜`08`） | `sys_glob web` = 2 + `sys_glob web/js/*.js` = 8（計 10）、`tool/embed_web_assets.dart:7-17` `expectedWebJsFiles` 8 本一致 | 照合済み（一致） |
| §2 生成物 1 ファイル | `kanban_ui_assets.dart` は `web:embed` のみ・format 対象外 | `mise run web:check` → `OK: kanban_ui_assets.dart matches web/ sources (642817 bytes, LF).`、生成ヘッダ `// GENERATED CODE - DO NOT MODIFY BY HAND.` を実読、`web:check` バイト一致により手編集・format 不在を確認（fix1 の `web:embed` 再生成とも一致） | 照合済み（一致） |
| §2 非編集保護範囲 | Dart サーバー・API・`agent_wire`・`tool/embed_web_assets.dart`・`pubspec.yaml`・`mise.toml`・他 13 パッケージ差分 0 | `sys_jj_diff @-` を対象パス群でフィルタ → すべて空 diff（fix1 変更 4 ファイル・WP-1 変更 11 ファイル以外は差分 0） | 照合済み（一致） |
| §2 52 HTTP routes | `10 GET + 42 POST` | `bridge_router_and_server_routes_test.dart:42,50` 実読＋`dart test packages/agent_workbench/test` 内で合格（`+138` に含む） | 照合済み（一致） |
| §2 重要ファイル SHA-256（基準時点） | `styles.css` `47f51f…` / `index.html` `224168…` / `mise.toml` `9cfe5b…` | `mise.toml` 現行 SHA-256 = `9cfe5beffbda0c8d39281da0c71cfa9504374f39112868f11ceb2a7d1c7a0e57`（一致）。`styles.css` は WP-1→fix1 の改修対象で現行値 `622d97fa1bbd93808dff7204360948e37863e898ac5e71cbf997a5f1151a1312`（fix1 receipt 記載値と一致）／`index.html` は `528e3c8c04b6647008af6c6326c932ea0659b38e4ca91be3f03a24c996516578` | 照合済み（`mise.toml` 一致／`styles.css`・`index.html` は意図した変更で差分を記録・§2 へ現行値追記） |
| §3 テスト資産件数（基準時点 19） | `packages/agent_workbench/test/*.dart` 19 ファイル | `sys_glob` 現行 20 ファイル（既存 19 ＋ WP-1 新規 `kanban_theme_toggle_ui_test.dart` 1。fix1 は同ファイルを拡張しファイル数不変）、実測件数を §3 へ更新 | 照合済み（基準 19 一致・現行 20 を反映） |
| §3 既存パレットテスト記述 | `kanban_gui_overhaul_ui_test.dart:212-223` は 9 文字列の存在確認のみ | 実ファイルは変更 0・WP-1 新規＋fix1 拡張の契約テストが `:root` 22 宣言を実読検証（独立 E1 `+10` 内で合格） | 照合済み（一致） |
| §4 実行ポリシー | `mise` 経由・生 `git`/`jj` 禁止・稼働中 exe 無断停止禁止・代替ビルド・隔離起動・cleanup | 実行はすべて `mise` 経由（生 `git`/`jj` CLI は不使用、隔離検証用の使い捨て `.jj` リポジトリ作成のみ Dart テスト補助と同型）、稼働中 exe は不接触、`.planworks/` 残留 0・一時ビルド exe 削除・receipt 保全 | 照合済み（一致） |
| §4 人間確認ゲート | 不要（自律完結） | ユーザー明示ゲートなし | 照合済み（一致） |

### 3. 独立 E1（自動テスト・`mise` タスク — 自身のセッションで再実行・E2 と分離）
| コマンド（`/workspace`・`mise` 経由） | 結果 |
| --- | --- |
| `mise run web:check`（fix1 反映後） | exit 0 — `OK: kanban_ui_assets.dart matches web/ sources (642817 bytes, LF).` |
| `mise run analyze`（fix1 反映後） | exit 0 — `No issues found!`（全 14 パッケージ） |
| `mise exec -- dart test -r failures-only packages/agent_workbench/test/kanban_theme_toggle_ui_test.dart`（fix1 反映後） | exit 0 — **`+10: All tests passed!`** |
| `mise exec -- dart test -r failures-only packages/agent_workbench/test`（fix1 反映後） | exit 0 — **`+138: All tests passed!`**（全 20 ファイル・52 routes 含む） |
| `mise exec -- dart format --output=none --set-exit-if-changed packages/agent_workbench/test/kanban_theme_toggle_ui_test.dart`（fix1 反映後） | exit 0 — `Formatted 1 file (0 changed)`（生成物 `kanban_ui_assets.dart` は対象外） |
| `mise run build:kanban` / `mise run build:daemon` / `mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe`（fix1 反映後） | 各 exit 0 — カード隔離 WS 内 `build/acp_kanban_app.exe`・`build/agent_os_daemon.exe`・`build/acp_cli_client.exe` 生成（検証後に削除。`web:embed` 再生成は fix1 とバイト一致で作業ツリー差分なし） |
| `mise run check`（3 `.exe` ビルド後・fix1 反映後） | exit 1 — `analyze` 0 issues・`web:check` OK・テスト **`+1563 -4`**。失敗 4 件: `agent_drivers/jj_workspace_merge_stacked_test.dart`（30s timeout）／`agent_kanban/persona_syscalls_and_event_bus_test.dart`（30s timeout）／`agent_conference` 2 件（`delphi_and_debate_protocols_test.dart` mixed vision・`conference_convene_and_service_test.dart` round-robin Decision intent gate）。`agent_runtime/actor_session_and_resume_test.dart`・AOT 3 件は本実行では発生せず。※ fix1 実装者 receipt 実測 `+1562 -4`、reviewer `tillhi` 実測 `+1561 -5`（追加 runtime 1 件は単独 `+5 pass`）と同一失敗クラス |
| `mise exec -- dart test -r failures-only <全 14 パッケージ>`（前回受入セッション・3 `.exe` 不在時） | exit 1 — **`+1557 -8`**。失敗 8 件: (1) `agent_runtime/test/actor_session_and_resume_test.dart`（`Expected: <1> Actual: <0>`） (2) `agent_drivers/test/jj_workspace_merge_stacked_test.dart`（30s timeout） (3) `agent_kanban/test/persona_syscalls_and_event_bus_test.dart`（30s timeout） (4-5) `agent_conference` 2 件 (6-8) AOT 3 件（`Missing build/agent_os_daemon.exe` 等） |
| `mise exec -- dart test -r failures-only packages/agent_runtime/test/actor_session_and_resume_test.dart`（前回受入セッション） | exit 0 — **`+5: All tests passed!`** |
| `mise exec -- dart test -r failures-only packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart`（前回受入セッション） | exit 0 — **`+6: All tests passed!`** |
| `mise exec -- dart test -r failures-only packages/agent_kanban/test/persona_syscalls_and_event_bus_test.dart`（前回受入セッション） | exit 0 — **`+3: All tests passed!`**（上記 3 ファイル計 **`+14 pass`**） |
| `mise exec -- dart test -r failures-only packages/agent_conference/test`（前回受入セッション） | exit 1 — **`+30 -2`**（同一 2 件のみ・他 30 件合格） |
| 3 `.exe` ビルド後 `mise exec -- dart test -r failures-only packages/agent_acp/test/multiprocess_stdout_purity_test.dart packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（前回受入セッション） | exit 0 — **`+13: All tests passed!`** |

#### 3.1 全体テスト失敗のクラス別切り分けと EX 記録（各失敗に理由・代替確認・残リスク・判定者）
| 失敗クラス（実測） | 原因（実測切り分け） | EX 理由（直接確認不能な理由） | 代替確認 | 残リスク | 判定者 |
| --- | --- | --- | --- | --- | --- |
| `agent_conference` 既存 2 件（`delphi_and_debate_protocols_test` mixed vision ／ `conference_convene_and_service_test` round-robin Decision intent gate、単体でも `+30 -2` で再現） | 隔離 WS に LLM API 認証情報が無い環境での既存モデル解決エラー（`Actual: error`）。`agent_conference` は WP-1/fix1 差分 0 件・本テーマと無関係 | 全 14 パッケージ一括を完全 green にできない既存環境依存（WP-1 receipt §9 のユーザー EX 承認 `req_0324`（2026-12-31 03:26:26、承認者 `user`）の対象範囲「`agent_conference` 既存 2 件＋並列 timeout 2 件は別タスク／EX 承認」に該当） | 単体再実行でも同一 2 件のみ `+30 -2`（他 30 件合格）・当該パッケージ `sys_jj_diff` 0 件・対象資産 `agent_workbench/test` は `+138/138` pass | 既存 2 テストの `envLoader` 注入等の恒久修正は別タスクで要 | `user`（`req_0324`）＋独立受け入れ `kurumi` が差分 0 と再現を確認 |
| 並列時 timeout 2 件（`agent_drivers/jj_workspace_merge_stacked_test`・`agent_kanban/persona_syscalls_and_event_bus_test`。30s timeout） | 全 14 パッケージ並列実行時の CPU/IO 競合による per-test 30s timeout（単体実行では再現せず合格） | 並列負荷時のタイムアウトは実行環境依存で、一括実行では直接 green を保証できない（`req_0324` の「並列 timeout 2 件」範囲に該当） | 個別再実行 `jj_workspace_merge_stacked_test.dart` `+6 pass`・`persona_syscalls_and_event_bus_test.dart` `+3 pass`（`agent_kanban/test` 全体も `+173 pass`）・当該パッケージ差分 0 件 | 並列高負荷時に再発し得る（テスト timeout 余裕・並列度調整は別タスク） | `user`（`req_0324` 範囲）＋独立受け入れ `kurumi` が個別 green と差分 0 を確認 |
| `agent_runtime/actor_session_and_resume_test.dart` 1 件（前回 failures-only `+1557 -8` 実行時のみ。今回 `mise run check`・reviewer 実測では未発生） | 並列実行時の `ProviderExecutionQueue` preemption テストのタイミング競合（`Expected: <1> Actual: <0>`、単体では再現せず） | `req_0324` の明示範囲外だが、ユーザー明示の人間確認ゲートは無いため `ao-dev-kanban` の自律 EX 条件で記録（一括実行のタイミング依存で当該 REQ の直接 green を保証できない） | 単体再実行 **`+5: All tests passed!`**・`agent_runtime` 差分 0 件・直近 `mise run check` 再実行では失敗せず | 並列負荷時に再発し得る（テストのタイミング余裕は別タスク） | `kurumi`（独立受け入れ・自律 EX 条件: 理由/代替/残リスク/判定者を本行に明記） |
| AOT 3 件（`stage3_architecture_and_purity_test.dart` ×2・`multiprocess_stdout_purity_test.dart` ×1） | カード隔離 WS に `build/*.exe` が存在しない（`build/` は VCS 除外・cleanup 済み）ため `Missing build/agent_os_daemon.exe` 等で失敗 | `build/` はコミット対象外かつ clean 状態維持が必要で、全 14 パッケージ一括実行の前提として `.exe` 常在を保証できない（`req_0324` の明示範囲外のため自律 EX 条件で記録） | 自セッションで `build:kanban`/`build:daemon`/CLI をコンパイル後、対象 2 ファイル再実行で **`+13: All tests passed!`**。同 `.exe` 常在時の `mise run check` では AOT 失敗 0 件 | cleanup 後の一括 `mise run check` では再発するが環境起因（`build/` 生成手順どおり） | `kurumi`（独立受け入れ・自律 EX 条件: 理由/代替/残リスク/判定者を本行に明記） |

### 4. 独立 E2（Headless Edge CDP `1440x900` — 自身のセッションで再現・自動テストと分離）
- **隔離導線**（`env_manifest.md` §4 準拠・稼働中の本流 exe/daemon には不接触）: カード隔離 WS でビルドした `build/acp_kanban_app.exe` ＋ `build/agent_os_daemon.exe` を `--port 18783 --no-open-browser --bot-home <隔離 .jj Bot Home> --cwd <隔離 .jj cwd> --daemon <隔離 daemon> --permission-policy interactive` で起動（隔離データは `Directory.systemTemp` 配下の使い捨て `.jj` リポジトリ 2 個＋専用 Edge プロファイル）。Edge: `C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe` `--headless=new --remote-debugging-port=19233 --user-data-dir=<隔離> --window-size=1440,900`。`DOM.enable`/`CSS.enable` で hover を `CSS.forcePseudoState` 強制（transition 完了後 400ms 実測）。終了後 `tempCleaned=true`・`.planworks/` 一時物削除・`build/*.exe` 削除。
- **主要画面・設定/警告/承認・トースト・Markdown・キーボード・FOUC（fix1 反映後再実行）**:
  - 初期状態: `data-theme="dark"`、`color-scheme: dark`、`topbarHeight=44`、`paneHeaderHeight=40`、設定ナビ 4 件、`themeRadios=2`、viewport `1440x900`。
  - 実クリック導線 `#btn-open-settings` → `#snav-runtime`: `dialogOpen=true`・`#spanel-runtime` 表示・`darkChecked=true`・「外観」は保存ボタンより後・外観内に `.primary` なし。
  - `#theme-radio-light` 実クリック: `theme=light`・`colorScheme=light`・`stored=light`・`lightChecked=true`・`/api/settings/runtime` POST **0 件**（即時適用・保存操作と独立）。
  - 再読み込み: `light` 保持（`theme/colorScheme/stored/lightChecked` すべて維持）。
  - キーボード: ダーク時 `theme-radio-light` フォーカス→ArrowLeft で `activeId=theme-radio-dark`／`theme=dark`／`:focus-visible=true`／outline `solid 2px rgb(96,165,250)`／選択ラベル背景 `rgb(34,34,40)` 比 **6.22**。ライト時 `theme-radio-dark`→ArrowRight で `activeId=theme-radio-light`／`theme=light`／`:focus-visible=true`／outline `solid 2px rgb(37,99,235)`／背景 `rgb(228,228,231)` 比 **4.07**（両テーマ ≥3:1）。
  - 警告ダイアログ: `#input-chat-max-steps='0'`＋保存実クリックで `#runtime-limits-error` 表示（「`1〜1,000 の整数を入力してください。`」）、両テーマ読了（6.08 / 5.37）。
  - Markdown コード/表: `renderSafeMarkdown` で `.md-code code`・`.md-table th/td` 描画確認（`codeText=const alpha = 42;` / `tableHeaderText=見出しA`）、両テーマ合格。`.msg-body`・`.md-body`・`.md-body code` も両テーマ合格。
  - 承認 UI（製品 `handleWsMessage({type:'permission_requested'})` → `refreshStateOnly`／`/api/state` 応答 fixture 1 件・隔離データのみ）: `bannerVisible=true`・`permBoxCount=1`・ボタン `[1回許可, 常に許可, 拒否]`・トップバー承認待ちボタン表示・設定ジャンプボタン表示。設定内ジャンプボタン実クリックでダイアログを閉じて承認カードへ展開後、`拒否` 実クリック→ `POST /api/permissions/respond` body `{"requestId":"e2-acc-perm-1","optionId":"reject_once"}` を捕捉、トースト `承認応答を送信しました: reject_once`（`toast-bar visible ok`）、`bannerVisibleAfter=false`・トップバー承認バッジ非表示・設定ジャンプ非表示。**未検証差分**: 実 LLM ツール実行から実 daemon が発火する承認要求の end-to-end は隔離 WS に LLM 認証情報がないため未実施（製品 JS 経路の描画・操作・送信・解消・トーストは独立再現済み）。
  - FOUC（保存 `light` で再読込・`MutationObserver`＋`DOMContentLoaded`＋`rAF`×2 注入）: `mutations=[{theme:"light",t:14},{theme:"light",t:19}]`（`dark` 遷移 **0 回**）・`dcl=light`・`raf1=light`・`raf2=light`（初回描画から保存テーマ適用）。
  - origin スコープ: 同一プロファイルで `http://127.0.0.1:18783/` は `light` → `http://localhost:18783/`（別 origin）は `dark` → `127.0.0.1` へ戻ると `light`（同一 origin 内共通・origin 跨ぎ非継承を実測。文書記載と一致）。
- **保存失敗分離再現（`env_manifest.md` §4 の順序厳守・各ケース独立・fix1 反映後再実行）**:
  - **① 書き込みのみ失敗**: 事前 `light` 保存→無注入再読込 `light` → `Storage.prototype.setItem` をキー `tsuka_kanban_theme`＋値 `dark` のみ例外化して注入→再読込でパッチ有効・`theme=light` 確認→UI で `dark` 切替 → **その場 `theme=dark`・`darkChecked=true`・例外発生あり・保存値は `light` のまま** → 注入解除・再読込で **`light`**（「有効な保存値があればその値、なければ `dark`」を満たす）。**pass**。
  - **②-a `getItem` のみ例外**: `getItemThrew=true`・`patched=true`・**既定 `dark`** → 解除後再読込 `light`。**pass**（書込失敗の証拠には不使用）。
  - **②-b `localStorage` 無効化**: `lsThrew=true`・`installError=null`・**既定 `dark`** → UI で `light` 切替 → **その場 `light`** → 解除後再読込 `light`。**pass**。
  - **補足（注入解除後・無注入）**: 不正値 `sepia` 再読込 **`dark`**、未保存（キー削除）再読込 **`dark`**。**pass**。

#### 4.1 コントラスト独立再測定（fix1 反映後・plan.md D-001(5) 全対象・両テーマ）
- **測定方法**: 実 UI または fixtures（`#__e2md`=renderSafeMarkdown、`#__e2msg`=.msg-body、`#__e2fx`=.md-body/.md-body code/generic button/button.danger）に `getComputedStyle` を適用。各対象につき **前景色**・**生背景**（指定 `backgroundColor` または枠色。rgba は未合成のまま併記）・**合成後実効背景**（祖先を遡りアルファ合成、最上位は白キャンバス）・**比率**（WCAG 2.x 相対輝度）・**閾値**（A=4.5、B=3.0）を両テーマで記録。rgba の枠色は実効背景へ合成した前景で判定。hover は CDP `CSS.forcePseudoState`（`hover`）を強制し transition 完了後（400ms）に測定。CSS トークン対は `html` の computed カスタムプロパティ値を用いた。
- **行数（実表と一致）**: **A 表 44 行**（テキスト/ラベル：基本 28 要素＋トークン 12＋トースト 1＋hover 文字 3）＋ **B 表 51 行**（非テキスト：基本 28＋outline 2＋semantic 境界 9＋hover 12）＝ **合計 95 行**。
- **結果（fix1 反映後・95 行再実測）**: **全 95 行が閾値以上 — `failsDark=0` / `failsLight=0` / `skipped=0`**（A 44/44 合格、B 51/51 合格）。前回 fail 8 行（B #43/#44/#46–#51）はすべて 3:1 以上へ解消し、既存合格行・A 文字 4.5:1 以上の退行なし。
- **NA 記録（表の行に数えない）**: `button.danger-ghost` 休止時枠・`button.ghost` 休止時枠は `transparent`（休止はラベル文字 A で識別）。`button.danger-ghost:hover` は fix1 で hover 専用トークン（背景・枠・文字）により 4 制約すべて合格（reviewer `tillhi` 許容確認済み）。

##### A. テキスト／12px ボタンラベル（閾値 ≥ 4.5:1・全 44 行合格）
| # | 対象 | 実 UI / fixture | Dark 前景 / 生背景 → 実効背景 | Dark 比 | Light 前景 / 生背景 → 実効背景 | Light 比 | 閾値 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `body` | 実 UI | rgb(250,250,250) / rgb(9,9,11) → rgb(9,9,11) | 19.06 | rgb(9,9,11) / rgb(244,244,245) → rgb(244,244,245) | 18.1 | ≥ 4.5 |
| 2 | `.muted-text` | 実 UI `#chat-attachment-hint` | rgb(161,161,170) / rgba(0,0,0,0) → rgb(17,17,20) | 7.35 | rgb(82,82,91) / rgba(0,0,0,0) → rgb(255,255,255) | 7.73 | ≥ 4.5 |
| 3 | `.pane-title` | 実 UI | rgb(250,250,250) / rgba(0,0,0,0) → rgb(17,17,20) | 18.06 | rgb(9,9,11) / rgba(0,0,0,0) → rgb(255,255,255) | 19.9 | ≥ 4.5 |
| 4 | `.msg-body` | fixture `#__e2msg`（実 `.msg.bot` 内） | rgb(250,250,250) / rgba(0,0,0,0) → rgb(17,17,20) | 18.06 | rgb(9,9,11) / rgba(0,0,0,0) → rgb(255,255,255) | 19.9 | ≥ 4.5 |
| 5 | `.md-body` | fixture `#__e2fx .md-body` | rgb(250,250,250) / rgba(0,0,0,0) → rgb(17,17,20) | 18.06 | rgb(9,9,11) / rgba(0,0,0,0) → rgb(255,255,255) | 19.9 | ≥ 4.5 |
| 6 | `.md-body code` | fixture 同上 | rgb(250,250,250) / rgb(34,34,40) → rgb(34,34,40) | 15.16 | rgb(9,9,11) / rgb(228,228,231) → rgb(228,228,231) | 15.68 | ≥ 4.5 |
| 7 | `.dialog-error` | 実 UI `#runtime-limits-error` 表示 | rgb(248,113,113) / rgba(220,38,38,0.16) → rgb(49,20,23) | 6.08 | rgb(185,28,28) / rgba(220,38,38,0.12) → rgb(251,229,229) | 5.37 | ≥ 4.5 |
| 8 | `.settings-nav-btn` 非選択 | 実 UI `#snav-workspace` | rgb(161,161,170) / rgba(0,0,0,0) → rgb(9,9,11) | 7.76 | rgb(82,82,91) / rgba(0,0,0,0) → rgb(244,244,245) | 7.03 | ≥ 4.5 |
| 9 | `.settings-nav-btn.active` | 実 UI `#snav-runtime` | rgb(250,250,250) / rgb(34,34,40) → rgb(34,34,40) | 15.16 | rgb(9,9,11) / rgb(228,228,231) → rgb(228,228,231) | 15.68 | ≥ 4.5 |
| 10 | `.meta-pill` | 実 UI `#cwd-display-pill` | rgb(212,212,216) / rgb(24,24,28) → rgb(24,24,28) | 11.98 | rgb(39,39,42) / rgb(248,248,250) → rgb(248,248,250) | 14.04 | ≥ 4.5 |
| 11 | `button`（generic） | fixture `#__e2bgeneric` | rgb(212,212,216) / rgb(24,24,28) → rgb(24,24,28) | 11.98 | rgb(39,39,42) / rgb(248,248,250) → rgb(248,248,250) | 14.04 | ≥ 4.5 |
| 12 | `button.primary` | 実 UI `#btn-save-runtime-limits` | rgb(255,255,255) / rgb(37,99,235) → rgb(37,99,235) | 5.17 | rgb(255,255,255) / rgb(37,99,235) → rgb(37,99,235) | 5.17 | ≥ 4.5 |
| 13 | `button.danger` | fixture `#__e2bdanger` | rgb(255,255,255) / rgb(220,38,38) → rgb(220,38,38) | 4.83 | rgb(255,255,255) / rgb(220,38,38) → rgb(220,38,38) | 4.83 | ≥ 4.5 |
| 14 | `button.warn-pill` | 実 UI `#btn-settings-jump-perm` | rgb(251,191,36) / rgba(217,119,6,0.16) → rgb(49,33,18) | 9.25 | rgb(146,64,14) / rgba(217,119,6,0.14) → rgb(250,236,220) | 6.1 | ≥ 4.5 |
| 15 | `input` 文字 | 実 UI `#input-chat-max-steps` | rgb(250,250,250) / rgb(24,24,28) → rgb(24,24,28) | 16.96 | rgb(9,9,11) / rgb(248,248,250) → rgb(248,248,250) | 18.76 | ≥ 4.5 |
| 16 | `select` 文字 | 実 UI `#session-model` | rgb(250,250,250) / rgb(24,24,28) → rgb(24,24,28) | 16.96 | rgb(9,9,11) / rgb(248,248,250) → rgb(248,248,250) | 18.76 | ≥ 4.5 |
| 17 | `textarea` 文字 | 実 UI `#chat-input` | rgb(250,250,250) / rgb(24,24,28) → rgb(24,24,28) | 16.96 | rgb(9,9,11) / rgb(248,248,250) → rgb(248,248,250) | 18.76 | ≥ 4.5 |
| 18 | `.theme-radio-option`（選択） | 実 UI（settings runtime） | rgb(250,250,250) / rgb(34,34,40) → rgb(34,34,40) | 15.16 | rgb(9,9,11) / rgb(228,228,231) → rgb(228,228,231) | 15.68 | ≥ 4.5 |
| 19 | `.pane-tabs button.active` | 実 UI | rgb(250,250,250) / rgb(34,34,40) → rgb(34,34,40) | 15.16 | rgb(9,9,11) / rgb(228,228,231) → rgb(228,228,231) | 15.68 | ≥ 4.5 |
| 20 | `.mode-tab.active` | 実 UI `#tab-chat-single` | rgb(250,250,250) / rgb(34,34,40) → rgb(34,34,40) | 15.16 | rgb(9,9,11) / rgb(228,228,231) → rgb(228,228,231) | 15.68 | ≥ 4.5 |
| 21 | `.rtab.active` | 実 UI `#rtab-kanban` | rgb(250,250,250) / rgb(34,34,40) → rgb(34,34,40) | 15.16 | rgb(9,9,11) / rgb(228,228,231) → rgb(228,228,231) | 15.68 | ≥ 4.5 |
| 22 | `.md-code code` | fixture `#__e2md` | rgb(250,250,250) / rgba(0,0,0,0) → rgb(9,9,11) | 19.06 | rgb(9,9,11) / rgba(0,0,0,0) → rgb(244,244,245) | 18.1 | ≥ 4.5 |
| 23 | `.md-table th` | fixture `#__e2md` | rgb(212,212,216) / rgb(24,24,28) → rgb(24,24,28) | 11.98 | rgb(39,39,42) / rgb(248,248,250) → rgb(248,248,250) | 14.04 | ≥ 4.5 |
| 24 | `.md-table td` | fixture `#__e2md` | rgb(250,250,250) / rgba(0,0,0,0) → rgb(17,17,20) | 18.06 | rgb(9,9,11) / rgba(0,0,0,0) → rgb(255,255,255) | 19.9 | ≥ 4.5 |
| 25 | `.perm-title` | 実 UI（承認 box） | rgb(251,191,36) / rgba(0,0,0,0) → rgb(24,24,28) | 10.6 | rgb(146,64,14) / rgba(0,0,0,0) → rgb(248,248,250) | 6.68 | ≥ 4.5 |
| 26 | `.perm-reason` | 実 UI | rgb(212,212,216) / rgba(0,0,0,0) → rgb(24,24,28) | 11.98 | rgb(39,39,42) / rgba(0,0,0,0) → rgb(248,248,250) | 14.04 | ≥ 4.5 |
| 27 | 承認 `1回許可` ボタン | 実 UI | rgb(212,212,216) / rgb(24,24,28) → rgb(24,24,28) | 11.98 | rgb(39,39,42) / rgb(248,248,250) → rgb(248,248,250) | 14.04 | ≥ 4.5 |
| 28 | 承認 `拒否` ボタン（`.danger-ghost` 休止時） | 実 UI | rgb(161,161,170) / rgba(0,0,0,0) → rgb(24,24,28) | 6.91 | rgb(82,82,91) / rgba(0,0,0,0) → rgb(248,248,250) | 7.29 | ≥ 4.5 |
| 29 | `--text` vs `--bg` | トークン（computed） | #fafafa / #09090b | 19.06 | #09090b / #f4f4f5 | 18.1 | ≥ 4.5 |
| 30 | `--text` vs `--surface` | トークン | #fafafa / #111114 | 18.06 | #09090b / #ffffff | 19.9 | ≥ 4.5 |
| 31 | `--text` vs `--surface-2` | トークン | #fafafa / #18181c | 16.96 | #09090b / #f8f8fa | 18.76 | ≥ 4.5 |
| 32 | `--text-sub` vs `--bg` | トークン | #d4d4d8 / #09090b | 13.46 | #27272a / #f4f4f5 | 13.55 | ≥ 4.5 |
| 33 | `--text-sub` vs `--surface` | トークン | #d4d4d8 / #111114 | 12.75 | #27272a / #ffffff | 14.89 | ≥ 4.5 |
| 34 | `--text-sub` vs `--surface-2` | トークン | #d4d4d8 / #18181c | 11.98 | #27272a / #f8f8fa | 14.04 | ≥ 4.5 |
| 35 | `--muted` vs `--bg` | トークン | #a1a1aa / #09090b | 7.76 | #52525b / #f4f4f5 | 7.03 | ≥ 4.5 |
| 36 | `--muted` vs `--surface` | トークン | #a1a1aa / #111114 | 7.35 | #52525b / #ffffff | 7.73 | ≥ 4.5 |
| 37 | `--muted` vs `--surface-2` | トークン | #a1a1aa / #18181c | 6.91 | #52525b / #f8f8fa | 7.29 | ≥ 4.5 |
| 38 | `--on-accent` vs `--accent` | トークン | #ffffff / #2563eb | 5.17 | #ffffff / #2563eb | 5.17 | ≥ 4.5 |
| 39 | `--on-danger` vs `--danger` | トークン | #ffffff / #dc2626 | 4.83 | #ffffff / #dc2626 | 4.83 | ≥ 4.5 |
| 40 | `--on-warn` vs `--warn` | トークン | #09090b / #d97706 | 6.24 | #09090b / #d97706 | 6.24 | ≥ 4.5 |
| 41 | `.toast-bar.ok`（実トースト） | 実 UI（承認応答トースト） | rgb(250,250,250) / rgb(24,24,28) → rgb(24,24,28) | 16.96 | rgb(9,9,11) / rgb(248,248,250) → rgb(248,248,250) | 18.76 | ≥ 4.5 |
| 42 | `button.primary:hover` 文字 | 実 UI・hover 強制 | rgb(255,255,255) / rgb(43,107,240) → rgb(43,107,240) | 4.7 | rgb(255,255,255) / rgb(30,64,175) → rgb(30,64,175) | 8.72 | ≥ 4.5 |
| 43 | `button.warn-pill:hover` 文字 | 実 UI `#btn-settings-jump-perm`・hover 強制 | rgb(251,191,36) / rgba(217,119,6,0.24) → rgb(65,41,17) | 8.08 | rgb(146,64,14) / rgba(217,119,6,0.22) → rgb(247,225,200) | 5.59 | ≥ 4.5 |
| 44 | `button.danger-ghost:hover` 文字 | 実 UI 承認 `拒否`・hover 強制 | rgb(255,255,255) / rgb(220,38,38) → rgb(220,38,38) | 4.83 | rgb(255,255,255) / rgb(69,10,10) → rgb(69,10,10) | 16.14 | ≥ 4.5 |

##### B. 非テキスト表示（部品境界・選択表示・フォーカス・active/hover・semantic 境界 — 閾値 ≥ 3.0:1・全 51 行合格）
| # | 対象 | 実 UI / fixture | Dark 前景(枠/影/選択) / 生背景 → 実効背景 | Dark 比 | Light 前景 / 生背景 → 実効背景 | Light 比 | 閾値 | 判定 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `input` 枠 vs 自背景 | 実 UI | rgb(113,113,122) / rgb(24,24,28) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgb(248,248,250) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 2 | `input` 枠 vs 親背景 | 実 UI | rgb(113,113,122) / rgba(0,0,0,0) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 3 | `select` 枠 vs 自背景 | 実 UI | rgb(113,113,122) / rgb(24,24,28) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgb(248,248,250) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 4 | `select` 枠 vs 親背景 | 実 UI | rgb(113,113,122) / rgba(0,0,0,0) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 5 | `textarea` 枠 vs 自背景 | 実 UI `#chat-input` | rgb(113,113,122) / rgb(24,24,28) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgb(248,248,250) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 6 | `textarea` 枠 vs 親背景 | 実 UI | rgb(113,113,122) / rgb(17,17,20) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgb(255,255,255) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 7 | `button.subtle#btn-open-settings` 枠 vs 親（トップバー） | 実 UI | rgb(113,113,122) / rgba(0,0,0,0) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 8 | `button.subtle#btn-open-settings` 枠 vs 自背景 | 実 UI | rgb(113,113,122) / rgb(24,24,28) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgb(248,248,250) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 9 | `button`（generic）枠 vs 自背景 | fixture | rgb(113,113,122) / rgb(24,24,28) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgb(248,248,250) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 10 | `button`（generic）枠 vs 親背景 | fixture | rgb(113,113,122) / rgb(17,17,20) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgb(255,255,255) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 11 | `button.danger` 枠（＝充填）vs 親背景（休止） | fixture | rgb(220,38,38) / rgb(17,17,20) → rgb(17,17,20) | 3.9 | rgb(220,38,38) / rgb(255,255,255) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 12 | `button.primary` 枠（＝充填）vs 親背景（休止） | 実 UI | rgb(37,99,235) / rgba(0,0,0,0) → rgb(17,17,20) | 3.65 | rgb(37,99,235) / rgba(0,0,0,0) → rgb(255,255,255) | 5.17 | ≥ 3.0 | pass |
| 13 | ラジオ選択ラベル枠 vs 自背景 | 実 UI | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 14 | ラジオ未選択ラベル枠 vs 自背景 | 実 UI | rgb(113,113,122) / rgb(17,17,20) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgb(255,255,255) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 15 | `accent-color` vs 選択ラベル背景 | 実 UI | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 16 | `.pane-tabs button.active` 枠 vs 自背景 | 実 UI | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 17 | `.mode-tab.active` 枠 vs 自背景 | 実 UI | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 18 | `.rtab.active` 枠 vs 自背景 | 実 UI | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 19 | `.settings-nav-btn.active` indicator（box-shadow）vs 自背景 | 実 UI `#snav-runtime` | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 20 | 承認 `1回許可` 枠 vs `.perm-box` | 実 UI | rgb(113,113,122) / rgba(0,0,0,0) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 21 | 承認 `常に許可` 枠 vs `.perm-box` | 実 UI | rgb(113,113,122) / rgba(0,0,0,0) → rgb(24,24,28) | 3.66 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(248,248,250) | 4.56 | ≥ 3.0 | pass |
| 22 | `.perm-box` 左 accent 枠（`--warn`）vs 自背景 | 実 UI | rgb(217,119,6) / rgb(24,24,28) → rgb(24,24,28) | 5.56 | rgb(217,119,6) / rgb(248,248,250) → rgb(248,248,250) | 3 | ≥ 3.0 | pass |
| 23 | `--control-border` vs `--surface-2` | トークン | #71717a / #18181c | 3.66 | #71717a / #f8f8fa | 4.56 | ≥ 3.0 | pass |
| 24 | `--control-border` vs `--bg` | トークン | #71717a / #09090b | 4.12 | #71717a / #f4f4f5 | 4.4 | ≥ 3.0 | pass |
| 25 | `--control-border-hover` vs `--surface-2` | トークン | #a1a1aa / #18181c | 6.91 | #52525b / #f8f8fa | 7.29 | ≥ 3.0 | pass |
| 26 | `--focus-ring` vs `--surface-2` | トークン | #60a5fa / #18181c | 6.96 | #2563eb / #f8f8fa | 4.87 | ≥ 3.0 | pass |
| 27 | `--focus-ring` vs `--bg` | トークン | #60a5fa / #09090b | 7.83 | #2563eb / #f4f4f5 | 4.7 | ≥ 3.0 | pass |
| 28 | `--focus-ring` vs `--surface-3` | トークン | #60a5fa / #222228 | 6.22 | #2563eb / #e4e4e7 | 4.07 | ≥ 3.0 | pass |
| 29 | `.pane-tabs button:not(.active):hover` 枠 vs `.pane-tabs` | 実 UI・hover 強制 | rgb(113,113,122) / rgb(9,9,11) → rgb(9,9,11) | 4.12 | rgb(113,113,122) / rgb(244,244,245) → rgb(244,244,245) | 4.4 | ≥ 3.0 | pass |
| 30 | `.pane-tabs button.active:hover` 枠 vs 自背景 | 実 UI・hover 強制 | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 31 | `.mode-tab.active:hover` 枠 vs 自背景 | 実 UI・hover 強制 | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 32 | `.mode-tab.active:hover` 枠 vs 親（ヘッダー） | 実 UI・hover 強制 | rgb(96,165,250) / rgba(0,0,0,0) → rgb(17,17,20) | 7.41 | rgb(37,99,235) / rgba(0,0,0,0) → rgb(255,255,255) | 5.17 | ≥ 3.0 | pass |
| 33 | `.mode-tab:not(.active):hover` 枠 vs 親 | 実 UI・hover 強制 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 34 | `.rtab.active:hover` 枠 vs 自背景 | 実 UI・hover 強制 | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 35 | `.rtab.active:hover` 枠 vs 親（ヘッダー） | 実 UI・hover 強制 | rgb(96,165,250) / rgba(0,0,0,0) → rgb(17,17,20) | 7.41 | rgb(37,99,235) / rgba(0,0,0,0) → rgb(255,255,255) | 5.17 | ≥ 3.0 | pass |
| 36 | `.rtab:not(.active):hover` 枠 vs 親 | 実 UI・hover 強制 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(17,17,20) | 3.9 | rgb(113,113,122) / rgba(0,0,0,0) → rgb(255,255,255) | 4.83 | ≥ 3.0 | pass |
| 37 | `button.subtle#btn-open-settings:hover` 枠 vs 親 | 実 UI・hover 強制 | rgb(161,161,170) / rgba(0,0,0,0) → rgb(17,17,20) | 7.35 | rgb(82,82,91) / rgba(0,0,0,0) → rgb(255,255,255) | 7.73 | ≥ 3.0 | pass |
| 38 | `button.subtle#btn-open-settings:hover` 枠 vs 自背景 | 実 UI・hover 強制 | rgb(161,161,170) / rgb(34,34,40) → rgb(34,34,40) | 6.17 | rgb(82,82,91) / rgb(228,228,231) → rgb(228,228,231) | 6.09 | ≥ 3.0 | pass |
| 39 | `button`（generic）`:hover` 枠 vs 親 | fixture・hover 強制 | rgb(161,161,170) / rgb(17,17,20) → rgb(17,17,20) | 7.35 | rgb(82,82,91) / rgb(255,255,255) → rgb(255,255,255) | 7.73 | ≥ 3.0 | pass |
| 40 | `button`（generic）`:hover` 枠 vs 自背景 | fixture・hover 強制 | rgb(161,161,170) / rgb(34,34,40) → rgb(34,34,40) | 6.17 | rgb(82,82,91) / rgb(228,228,231) → rgb(228,228,231) | 6.09 | ≥ 3.0 | pass |
| 41 | フォーカス outline vs 選択ラベル背景（dark、ArrowLeft） | 実 UI `:focus-visible` | rgb(96,165,250) / rgb(34,34,40) → rgb(34,34,40) | 6.22 | - | - | ≥ 3.0 | pass |
| 42 | フォーカス outline vs 選択ラベル背景（light、ArrowRight） | 実 UI `:focus-visible` | - | - | rgb(37,99,235) / rgb(228,228,231) → rgb(228,228,231) | 4.07 | ≥ 3.0 | pass |
| 43 | `button.warn-pill` 枠 `--warn-border` vs 親面（休止） | 実 UI `#btn-settings-jump-perm` | rgb(217,119,6) / rgba(0,0,0,0) → rgb(17,17,20) | 5.92 | rgb(180,83,9) / rgba(0,0,0,0) → rgb(255,255,255) | 5.02 | ≥ 3.0 | pass（旧 1.9/1.94） |
| 44 | `button.warn-pill` 枠 `--warn-border` vs 自背景（休止） | 実 UI | rgb(217,119,6) / rgba(217,119,6,0.16) → rgb(49,33,18) | 4.85 | rgb(180,83,9) / rgba(217,119,6,0.14) → rgb(250,236,220) | 4.32 | ≥ 3.0 | pass（旧 1.89/1.84） |
| 45 | `button.warn-pill:hover` 枠 `--warn-border-hover` vs 親面 | 実 UI・hover 強制 | rgb(245,158,11) / rgba(0,0,0,0) → rgb(17,17,20) | 8.78 | rgb(146,64,14) / rgba(0,0,0,0) → rgb(255,255,255) | 7.09 | ≥ 3.0 | pass（旧 5.92/3.19） |
| 46 | `button.warn-pill:hover` 枠 `--warn-border-hover` vs 自背景 | 実 UI・hover 強制 | rgb(245,158,11) / rgba(217,119,6,0.24) → rgb(65,41,17) | 6.28 | rgb(146,64,14) / rgba(217,119,6,0.22) → rgb(247,225,200) | 5.59 | ≥ 3.0 | pass（旧 4.23/2.51） |
| 47 | `button.danger-ghost:hover` 枠 `--danger-border` vs 親（`.perm-box`） | 実 UI 承認 `拒否`・hover 強制 | rgb(254,202,202) / rgba(0,0,0,0) → rgb(24,24,28) | 12.24 | rgb(220,38,38) / rgba(0,0,0,0) → rgb(248,248,250) | 4.55 | ≥ 3.0 | pass（旧 1.4/2.13） |
| 48 | `button.danger-ghost:hover` 枠 `--danger-border` vs 自背景 | 実 UI・hover 強制 | rgb(254,202,202) / rgb(220,38,38) → rgb(220,38,38) | 3.34 | rgb(220,38,38) / rgb(69,10,10) → rgb(69,10,10) | 3.34 | ≥ 3.0 | pass（旧 1.44/2.0） |
| 49 | `button.danger-ghost:hover` 背景 `--danger-ghost-hover-bg` vs 親（`.perm-box`） | 実 UI・hover 強制 | rgb(220,38,38) / rgba(0,0,0,0) → rgb(24,24,28) | 3.67 | rgb(69,10,10) / rgba(0,0,0,0) → rgb(248,248,250) | 15.22 | ≥ 3.0 | pass（旧 1.12/1.2） |
| 50 | `button.primary:hover` 枠（＝充填）`--accent-hover` vs 親面 | 実 UI・hover 強制 | rgb(43,107,240) / rgba(0,0,0,0) → rgb(17,17,20) | 4.01 | rgb(30,64,175) / rgba(0,0,0,0) → rgb(255,255,255) | 8.72 | ≥ 3.0 | pass（旧 2.81/8.72） |
| 51 | `button.danger:hover` 枠（＝充填）`--danger-hover` vs 親面 | fixture・hover 強制 | rgb(224,40,40) / rgb(17,17,20) → rgb(17,17,20) | 4.04 | rgb(153,27,27) / rgb(255,255,255) → rgb(255,255,255) | 8.31 | ≥ 3.0 | pass（旧 2.91/8.31） |

#### 4.2 REQ-01 fail 解消確認（WP-1-fix1 再受け入れ）
- **前回 fail 8 行（B #43/#44/#46–#51）の解消**: fix1 反映後の同一手順（隔離 `build/acp_kanban_app.exe`＋`build/agent_os_daemon.exe`・`--port 18783`・Headless Edge CDP `1440x900`・両テーマ・`CSS.forcePseudoState` hover 強制・alpha 合成後実効背景・WCAG 比）で全 8 行が 3:1 以上へ改善（上表 #43/#44/#46–#51 の旧→新値: 1.90→5.92、1.94→5.02、1.89→4.85、1.84→4.32、2.51→5.59、1.40→12.24、2.13→4.55、1.44→3.34、2.00→3.34、1.12→3.67、1.20→15.22、2.81→4.01、2.91→4.04）。A 文字 4.5:1 以上・既存合格行は非退行（`failsDark=0`/`failsLight=0`/`skipped=0`）。
- **fix1 の設計選択（receipt §7 / reviewer `tillhi` 許容確認済み）**: `--warn-border` 不透明化＋`--warn-border-hover` 追加、`--danger-border` 明色化＋`danger-ghost:hover` 専用の高コントラスト塗り（`--danger-ghost-hover-bg`/`--danger-ghost-hover-text`）、dark の `--accent-hover`/`--danger-hover` 微調整。`:root` 既存 22 ダーク宣言字面不変・`--control-border`/`--focus-ring` 等維持。再発防止テストは実 CSS セレクタ宣言の `background`/`border-color`/`color` 参照に結合され、内蔵負例 9 ケース＋実 CSS 負例（宣言差し替えで FAIL・復元後 PASS）を fix1 receipt が記録。
- **残余**: 本カード独立再測で fail 0 件。fix1 由来の未実施差分は実 daemon の LLM 発火承認 end-to-end のみ（隔離 WS に LLM 認証情報なし・WP-1 と同一限定、製品 JS 経路は独立再現済み）。

### 5. 独立 E3（実ソース・生成物・差分範囲・文書）
- **実読**: `packages/agent_workbench/web/index.html:1-60, 410-485`、`styles.css:1-130, 150-325, 596-640, 1836-1900, 2220-2265`（fix1 反映後の `--warn-border`/`--danger-border`/`--danger-ghost-hover-*`/`--accent-hover`/`--danger-hover` と `button.warn-pill`/`button.danger-ghost:hover` ルールを含む）、`js/01`〜`08` 関連箇所（`THEME_STORAGE_KEY`/`readStoredTheme`/`persistTheme`/`syncThemeRadios`/`applyTheme`/`setTheme`/`initTheme`/`openSettingsDialog`、`08` の change リスナ・`__fmWorkbenchHelpers`・`initTheme()` 起動）、`test/kanban_theme_toggle_ui_test.dart`（fix1 の宣言結合契約＋内蔵負例含む）、`lib/src/kanban_ui_assets.dart:1-10`、`lib/src/kanban_cli_runner.dart:180-300`、`tool/embed_web_assets.dart`、`pubspec.yaml`、`mise.toml`、`progress/theme-wp1-20261231.md`、`progress/theme-wp1-fix1-20261231.md`。
- **`:root` 22 宣言字面不変**: `styles.css:2-23` が plan/基準の 22 トークン（`--bg: #09090b;`〜`--danger-soft: rgba(220, 38, 38, 0.16);`）を保持し `color-scheme: dark;` を追加、直後に `html[data-theme="light"]`（`color-scheme: light`＋上書きトークン）を確認。fix1 は拡張トークン（`--accent-hover`/`--danger-hover`/`--warn-border`/`--warn-border-hover`/`--danger-border`/`--danger-ghost-hover-bg`/`--danger-ghost-hover-text`）のみ変更・追加し 22 宣言は不変。`:root` 外の直書き色 0 件（テスト＋grep 確認）。
- **`<head>` 初期化とモジュール一致**: `index.html:7-16` の極小インライン `<script>`（`<meta name="csrf-token">` 直後・`<style>` 前）は `localStorage.getItem('tsuka_kanban_theme')` が `'light'`/`'dark'` のときのみ採用しそれ以外・例外時は `'dark'`。`js/03_pane_left_and_header.js` は `THEME_STORAGE_KEY = 'tsuka_kanban_theme'`・`VALID_THEMES = ['dark','light']`・`normalizeTheme`（不一致は `null`）・`initTheme()` 既定 `'dark'` で一致。`js/08` がラジオ `change` で `setTheme` を呼び `initTheme()` を起動。
- **資産契約**: `web/` 10 ファイル・JS 8 本（新規なし）、禁止契約 grep（`innerHTML`/`outerHTML`/`insertAdjacentHTML`/`document.write`/`DOMParser`/インライン `on*=`/`xmlns=`/`linear-gradient`/`https?://`）0 件、装飾絵文字 0 件（テスト合格）。`pubspec.yaml` 依存は `agent_wire` のみ（他は utility の `args`/`path`）＝Pure-Wire 維持。52 routes テストコード（`10 GET + 42 POST`）実読＋合格。
- **生成物**: `mise run web:check` バイト一致（`642817 bytes, LF`）＝`web:embed` 生成物そのまま（`dart format` 等の手が入っていないことを差分ゼロで確認）。`build:kanban` 実行時の `web:embed` 再生成も fix1 と同一で作業ツリー差分なし。
- **現行文書**: `README.md`・`README.en.md`・`docs/ref_app.md:78`・`docs/feature.md:168` が「設定 → 実行・承認 → 外観」・既定 `dark`/即時切替・キー `tsuka_kanban_theme`・同一 origin 共通／ポート変更非継承・対象外（OS 追従・常設ボタン・サーバー保存）を同期（WP-1 で更新済み、fix1 は追加変更なし）。WP receipt §6.3 に `.md-body`/`textarea`/semantic 操作部品境界の行が無いことは独立測定（§4.1）で補完・検証済み（receipt は保全・変更しない）。
- **範囲外変更 0**: WP-1 変更は 11 ファイル、fix1 変更は 4 ファイル（`web/styles.css`, `lib/src/kanban_ui_assets.dart`, `test/kanban_theme_toggle_ui_test.dart`, `progress/theme-wp1-fix1-20261231.md`）、その他 13 パッケージ・コア 5・`mise.toml`・`pubspec.yaml`・`tool/embed_web_assets.dart`・`lib` 既存 Dart・既存テスト 19・他 docs/misc は差分 0。本カード（acceptance）の差分は `docs/plan_20261231_kanban_theme_toggle/90_status.md`・同 `env_manifest.md`・`docs/plan_index.md` の 3 ファイルのみ。
- **cleanup / 保全**: 受入セッションの一時 CDP スクリプト・TSV・一時ビルド exe 3 本を削除し `.planworks/` 残存 0（`sys_glob`）、E2 隔離 temp データ `tempCleaned=true`。`progress/theme-wp1-20261231.md`・`progress/theme-wp1-fix1-20261231.md` は保全。

## クローズ前チェックリスト（`Kind: acceptance` / 例外直遷移時に確認）
- [x] 未実行・未検証項目を `pass` にしていない（fix1 反映後 D-001(5) 全 95 行を再測定し全行合格・REQ-01 は前回 fail 8 行解消を確認。REQ-04 の失敗 4 クラスは個別 EX 4 項目を記録。実 daemon 発火承認は未検証差分として明記）
- [x] 自律クローズ原則に従っている（既定は人間確認不要）
- [x] `REQ-01`〜`REQ-04` 全 pass（REQ-04 は EX）のため `state: accepting`・`plan_index.md` `accepting` / `completed: —` で提出（`state: done`・完了日付は Finalizer に委譲）
- [x] 隔離 WS に加え、本流 `@` 上に一時生成物（`.planworks/`、一時バイナリ等）がないことを確認済み
- [x] ルート `README.md` 等の利用者向け現行文書の要否を確認済み（4 文書更新済み）
- [x] 踏んだ地雷・知見の還流完了（下記「知見」参照）
- [x] `blocked` / `paused` / 取り下げ・削除済みカードの状態遷移と処置結果を履歴へ記録済み（修正カード `theme-wp1-fix1-20261231` は `done`・本流統合済み）
- [x] ゴール変更の承認、および `reviewer` 省略での `done` 直遷移（該当なし）の記録済み

### 知見（踏んだ地雷の還流メモ）
- `mise run` に複数タスク名を同時指定すると 2 個目以降がタスク引数として解釈され `dart compile exe` が「Missing Dart entry point.」で失敗する（`build:daemon` 単独実行では成功）。ビルドは 1 タスクずつ実行する。
- 隔離 `.jj` リポジトリを `jj git init --colocate` で作る際、対象リポジトリ作業ツリー配下の `.planworks/` では index 書込に失敗する場合がある（`Directory.systemTemp` 配下では成功）。WP-1 と同じく temp 配下に隔離し `finally` で削除する。
- 埋め込み JS は `(() => { ... })()` で包まれるため、内部関数・`state` は `window.__fmWorkbenchHelpers` 経由でしか外部から触れない。承認 UI の E2 観測は製品 `handleWsMessage`＋`/api/state` fetch フィクスチャ経由が確実。
- `:hover` の計算スタイルは CDP `CSS.forcePseudoState`（要 `DOM.enable`/`CSS.enable`、`DOM.getDocument`→`DOM.querySelector` の nodeId）で強制し、transition 完了（`0.12s`）を待って測る。強制解除は `forcedPseudoClasses: []`。
- 全 14 パッケージ並列 `dart test` は環境負荷で 30s timeout（`agent_drivers`/`agent_kanban`）やスケジューリング競合（`agent_runtime`）が散発し、実行ごとに失敗集合が変わる。失敗クラスは必ず個別再実行と当該パッケージ差分 0 で切り分け、`build/*.exe` 有無も記録する。
- 半透明の semantic 枠（`rgba`）は**実効背景へ合成した前景**で比を取る必要があり、文字比（A）だけでは代替できない。`button.warn-pill` の休止枠（`--warn-border`）・`button.danger-ghost:hover` の枠（`--danger-border`）と背景・dark の hover 充填境界（`--accent-hover`/`--danger-hover`）は 3:1 未満になり得るため、B 表へ含めて実測する（fix1 で全解消済み）。
- ソリッド塗りボタン（`button.primary`/`.danger`）は休止時こそ枠＝充填が隣接面に対し 3:1 以上でも、**dark の hover 充填（`--accent-hover`/`--danger-hover`）は 3:1 未満**になり得る。休止・hover の両方を測る。
- 行数・対象数は表に行番号 `#` を振って数え、本文・要約・他文書の件数を実表と機械的に一致させる。
- 既存カードの再受け入れ時、カード workspace が旧本流ベースのままなら `sys_jj_merge` で最新本流（例: fix1）を取り込んだレビュー用 merge 表示を作り、`sys_jj_integrate` で追跡 `workingChangeId` に最新実装+最終 docs を反映してから、docs 差分だけが見える表示に戻す（`sys_jj_diff` が docs のみを示すことを確認）。

## 復元用履歴
- H-01: 対象=plan(r1) / カード=`theme-plan-20261231` / 対象版=change=`tzmzzzpouqpn`, baseCommit=`8fe00d8b6c15008f7867101f0b123bbc6ff6c816`, op=`f57bd5d9f0c38b4573b9e58bfb1a19aa89dcdeed57510c746d0e5f087b6063cf6aeb368ea178f40247dffc01b6e14862fc7da577e2334c9b98dbb6d35c5d8a7e` / 結果=初期化（`state: ready`） / 引き渡し=本流統合完了後に `theme-wp1-20261231` が自動 `ready` 昇格
- H-02: 対象=WP-1 / カード=`theme-wp1-20261231` / 対象版=change=`kwvstznqxzpt`, commitId=`cd0f571a6abcd54bca45e24f79be13474401adcd`（親 `903cbf284ff83195c737e5ae9c9a670b2138d357`） / 結果=`done`＋本流統合済み（`hasConflicts: false`） / receipt=`progress/theme-wp1-20261231.md`（EX 承認 `req_0324` 記録）
- H-03: 対象=プラン受け入れ Attempt 1 / カード=`theme-acc-20261231` / 対象版=change=`mvrkxxpukssq` / 結果=`REQ-01`〜`REQ-04` `pass` で `state: accepting` 提出 → reviewer `default` 差し戻し（Attempt 1/3）
- H-04: 対象=プラン受け入れ Rework Attempt 1/3 反映・再提出 / 結果=D-001(5) 全対象再測定（当時実表 A 41＋B 42＝計 83 行・semantic 境界 9 行未測定）・REQ-04 EX 内訳実測訂正 → reviewer `default` 差し戻し（Attempt 2/3）
- H-05: 対象=プラン受け入れ Rework Attempt 2/3 反映・再提出（REQ-01 fail） / 結果=D-001(5) B 追加実測で 8 行 fail（1.90/1.94 等）→ **REQ-01 fail**、行数を A 44・B 51・計 95 行へ訂正、`state: ready` へ戻し、修正カード `theme-wp1-fix1-20261231` 起票 → reviewer `default` エスカレーション（`MAX_REWORKS_EXCEEDED` 3/3・needs_input）→ human が fix1 実装を指示
- H-06: 対象=WP-1-fix1＋プラン再受け入れ / カード=`theme-wp1-fix1-20261231`（change=`vklpzqyrwvur`→commit `71cfb72e1eb57d0507c0efe3463b265de564e3d7`・親 `cd0f571a6abcd54bca45e24f79be13474401adcd`・`Repeat: 1/3`・`done`＋本流統合済み）＋`theme-acc-20261231`（`mvrkxxpukssq`） / 結果=fix1 receipt 9 項目照合・`hasConflicts: false`・E1 独立再実行（`web:check` 642817 / `analyze` 0 / テーマ `+10` / workbench `+138` / format 0 changed / 3 ビルド成功 / `mise run check` exit1 `+1563 -4` 既存 4 クラス個別 EX）・E2 独立再測（95 行 `failsDark=0`/`failsLight=0`/`skipped=0`・fail 8 行解消・保存系/FOUC/keyboard/承認/トースト全合格）・E3 範囲外変更 0 → **REQ-01〜04 全 pass**（REQ-04 は EX）・`state: accepting`・`plan_index.md` `accepting` — を再提出。`state: done`／完了日付は Finalizer に委譲
- H-07: 対象=レビュー用 `@` 表示注記 / 結果=最新本流 fix1（`71cfb72e`）と最終 docs の統合表示（`sys_jj_merge`）を `@` に置き、自動併合された fix1 分は差分に出さず docs 3 文書のみを差分表示。本流統合対象チェンジ `mvrkxxpukssq` は fix1＋最終 docs を保持し、本流マージ時に docs 3 文書差分として反映される