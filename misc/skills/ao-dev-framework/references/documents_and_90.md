# ao-dev-framework — 文書体系と `90_status.md` 節目更新契約

すべてのパス指定は仮想パス `/workspace/...` を使用します。`.jj`, `.git`, `.agent_os`, `.env*` はカーネル保護領域のため読み書き禁止です。一時検証ファイルは `/workspace/.planworks/` 配下に置き、`/workspace/docs/` に一時ファイルを作らないでください。

## 1. プロセス 3 区分（Patch / Light / Full）と成果物

| 区分 | 適用基準 | 保存先・必須成果物 |
| --- | --- | --- |
| **Patch** | 新規依存・仕様変更を伴わない局所修正・調査 | プラン一式・`90_status.md` 不要。チャット返却＋`sys_tx_describe` に引き渡し記録（目的・対象 `commitId`/`opId`・維持条件・確認結果・残件）を残す |
| **Light** | 仕様変更はあるが、新規依存・外部API・構造変更なし | `/workspace/docs/plan_YYYYMMDD_<suffix>/` に `plan.md`, `env_manifest.md`, `90_status.md` |
| **Full** | 新規依存・外部API・アーキテクチャ変更・広い影響 | `/workspace/docs/plan_YYYYMMDD_<suffix>/` に `10`〜`50`, `60_review_packet.md`, `env_manifest.md`, `90_status.md`（必要時 `41`, `42_spec_*`） |

- 調査中に Patch 前提を超える変更が判明した場合は Light / Full へ再分類し利用者に確認する。
- `91_worklog.md` は既定 `worklog: disabled` とし、利用者希望または既存設定継承時のみ作成する（無効時はデバッグ 4 行証跡＋方針転換 1 行を `50_review_notes.md` または `plan.md` notes に残す）。
- `/workspace/docs/` 直下の現行文書は確認済み実装のみを反映する。`/workspace/docs/plan_index.md` がある場合は `plan | tier | summary | state | completed | notes` を `90_status.md` と同期する（`done` 時のみ `completed` に `YYYY-MM-DD`、他は `—`）。
- `/workspace/docs/cheatsheet/` は再利用知識の置き場所（`index.md`, `link.md`, 必要時 `domain_primer.md`, トピック別本文）。外部資料の事実（URL・版・確認日）、ローカル実測（コマンド・期待と実際・失敗条件）、判断/経験則、未確認を区別して書く。

## 2. Light / Full 文書の構成要素

- **Light `plan.md`**: (1) 目的・代表操作・成功結果、(2) 範囲・対象外、(3) 要求表（`ID | 要求・根拠 | 受け入れ条件 | 確認方法 | 証跡区分`）と検証範囲、(4) 設計（安定ID `D-001: ...`、構造、失敗時・状態失効後の振る舞い、確認手順）と WP（実行形態・`allowedSubpaths` 要否・必要 `sys_exec`）、(5) Notes / Review / Amend 履歴。
- **Full 文書群**:
  - `10_claim.md`: 当初の要望・背景・対象者・初期仮説・不確実性。
  - `20_app_requirement.md`: 利用場面・代表入力と操作・成功結果・対象環境・範囲と非目標。
  - `30_requirement.md`: 機能要求表（`REQ-xx`・根拠・受入条件・確認方法・証跡区分）、非機能/制約（なければ「追加要求なし」）、検証範囲・対象外・EX 条件。達成条件の正本。
  - `40_specification.md`（約15KB超で `42_spec_*.md` 分割可）: 実装方針・採用理由、構造・IF・状態遷移、優先順位と副作用境界（一箇所で定義）、失敗時・状態失効後の振る舞い、安定ID `D-001: <項目名>`（参照は `[D-001]`）、`30` に対応する具体的確認手順。
  - `41_work_packages.md`（複数 WP 時）: `WP | 目的・対応REQ | 入力・変更範囲 | 実行形態・依存 | 成果・完了条件 | 統合・確認`。設計規則は `[D-xxx]` を参照し重複再定義しない。
  - `50_review_notes.md`: `RV-xxx` 所見（`Critical / Must-fix / Suggest`）と採否理由、デバッグ 4 行証跡、`RP-xxx` 再計画要求・改訂差分。
  - `60_review_packet.md`: 利用者向け要約（何が変わるか、範囲/制約、推奨案と代案を含む判断事項、未確認と影響、正本リンク）。

## 3. `90_status.md` 節目バッチ更新契約（6 タイミング）

`agent_os` のステップ消費と Clean Page 陳腐化を抑えるため、子プロセス 1 起動ごとの細切れ更新は行わず、以下の **6 節目** で Ring 2 `LeadAgent` のみが更新します（**`workspace_worker` 稼働中に親 `@` の `90_status.md` を編集しないこと**）。

1. **セッション開始・再開時**: 既存 `90_status.md` と実成果・`sys_jj_status` の照合、または新規プラン時の初回作成（`state: planned`）。
2. **計画ゲート到達時（`ready` / `needs_input`）**: 計画文書一覧、`ao-dev-reviewer`（`pid`）所見参照、REQ 表初期化、累積反復上限、環境宣言パス、未決 B または「おまかせ」採用記録。
3. **WP バッチ完了・統合後**: 回収した `workspace_worker` 群の実行参照（`pid` / `logicalTaskId` / `finalCommitId`）、統合結果（`integratedChangeId` / `opId`）、`Implementer state`、自己確認証跡。
4. **独立受け入れ判定の回収後**: `ao-dev-acceptance`（`pid` / 対象 `commitId`）の判定表を `Acceptance` 列へ忠実転記、差し戻し時は累積反復カウント更新。
5. **フロー後退・`replan_required` 発生時**: `RP-xxx`、基準 `commitId`/`opId`、無効資産、`SIGKILL`/`sys_tx_rollback` 整理結果、累積 `RP` カウント。
6. **ターン終了（85% 予算チェックポイント / `needs_input` / `blocked`）または全体完了（`done`）時**: 再開手順・残件、または最終完了状態と `plan_index.md` 同期。

### `90_status.md` 標準フォーマット

```markdown
tier: Full
state: implementing
worklog: disabled
env_manifest: /workspace/docs/plan_YYYYMMDD_example/env_manifest.md
mode: normal

## 現在の進行
- 現在の工程 / 担当: implement / Ring 2 LeadAgent (ao-dev-implement)
- 工程の結果: implementing（進行中）
- 採用計画版: r1 (commit=<commitId>, op=<opId>) / 改訂案: なし / 再計画要求: なし
- おまかせ合意: なし（合意時は「選択肢 → 採用 → 理由 → 残る制約」を記載）
- 反復累積カウント: REQ差し戻し上限=3（REQ-01: 0/3）, ゴール全体RP上限=2（0/2）
- 現在の作業 / 次の作業: WP-1, WP-2 統合完了 / ao-dev-acceptance による独立受け入れ実行
- 保留理由 / 再開条件: なし

## 作業バッチ・子プロセス実行記録
| 作業 / WP | 担当プロファイル (Skill) | 実行参照 (sessionId / pid / task / commit) | 状況 | 成果・証跡参照 |
| --- | --- | --- | --- | --- |
| WP-1 | workspace_worker (ao-dev-worker) | sess_x / pid=3 / task_0002 / commit=abc1234 | integrated | ... |

## REQの実装・受け入れ
| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | ... | D-001 | 今回実装 | `dart test ...` | E1 | WP-1 | implemented | ... | unverified |

## 復元用履歴
- H-01: 対象=... / 実行参照=... / 対象版=commit=<...> / 結果・証跡=... / 引き渡し=...
```
