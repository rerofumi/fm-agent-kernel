# ao-dev-framework — Heartbeat 監視・help・フロー後退・再計画規約

本書は実装工程（`ao-dev-implement`）における Ring 3 ワーカー監視、help 処理、フロー後退（`SIGKILL` / `sys_tx_rollback`）、範囲限定再計画（`RP-xxx`）、および改訂取り込みの規約です。

## 1. 非破壊 `sys_wait`・Heartbeat 監視・`SIGSTOP`/`SIGCONT` 介入

- `sys_wait` はタイムアウト（既定 120 秒、最大 600 秒）しても子プロセスを終了させず、`timedOut: true` とともに `running` 配列へ `ChildHeartbeatSnapshot`（`currentStep`, `maxSteps`, `idleMs`, `activeSyscall`, `consecutiveErrors`, `lastErrorReason`）を返します。
- **進行中**: `currentStep` が進み `consecutiveErrors < 3` なら、再度 `sys_wait` を呼んで待機を継続する。
- **停滞・ループ検知 / help 発火時**:
  1. ワーカーが同一原因の修正に 2 回失敗して 4 行 help で終了（`exitCode: 1`）または `sys_send` した場合、あるいは `consecutiveErrors >= 3`・`idleMs` 増大を検知した場合、再試行だけを漫然と指示しない。
  2. 稼働中なら `sys_kill(pid: <pid>, signal: "SIGSTOP")` で一時停止し、症状・試行・外的要因の疑い（仕様・設計・モジュール・検証手段）を分析する（必要なら `explorer` で事実確認）。
  3. **現在の仕様・設計内で解ける方針修正**: `sys_kill(pid: <pid>, signal: "SIGCONT", constraintMessage: "<具体的な方針転換指示>")` で再開し、作業記録に `方針転換: <方針と理由>` の 1 行を残す。
  4. **検証手段の差し替え（ゴール・安全制約は不変）**: 対象・維持条件・理由・影響・合意者を 1 行記録し、`30_requirement.md`（Light は `plan.md`）と `90_status.md` の確認方法を更新して継続する（`EX` 化は利用者承認必須。`RP` 回数には数えない）。
  5. **仕様・設計・モジュールの変更が必要（フロー後退）**: 下節に従い稼働中プロセスを停止して `replan_required` へ移行する。

## 2. フロー後退と無効資産の整理（`SIGKILL` / `sys_tx_rollback`）

後退先（設計／仕様／モジュールの 3 択）への戻りが決まった時点で、ボールはワーカーから Ring 2 `LeadAgent` に移ります。

1. **稼働中子プロセスの完全停止**:
   - 影響範囲の稼働中ワーカー・受け入れプロセスが残っていれば `sys_kill(pid: <pid>, signal: "SIGKILL")` で停止・ワークスペース回収し、`sys_wait` で終了を確認する（未回収の子を残さない）。
2. **作業ツリーの安全な整理**:
   - 統合前の汚染チェンジは破棄済みまたは `sys_jj_integrate(sourceRev: "@", abandonChangeIds: [...])` で掃除する。
   - 親 `@` 自体を安全なセッション内チェックポイント `opId` まで戻す必要がある場合のみ、`sys_tx_rollback(targetOpId: "<session_opId>")` を使用する（その後に必要な `50_review_notes.md` / `90_status.md` の履歴記録を書き込むこと）。
3. **無効資産の明示**:
   - 仕様・設計変更で古くなる再現コマンド・テスト期待値・旧 `Acceptance` 判定は「無効資産」として明記し、古い緑を後続へ引き継がない（旧履歴自体は消さずに残す）。

## 3. 再計画要求（`RP-xxx`）の保存形式

累積 `RP` 上限（既定 2 回）を確認し、Full は `50_review_notes.md`、Light は `plan.md` の Notes 節へ以下を記録したうえで、`90_status.md` を更新します（`state: implementing`、再計画状態: `未処理 → 計画中 → 返却済み → 取り込み中 → 取り込み済み`）。

```text
RP-001: <見直す論点の短い題名>
依頼者 / 返却先: ao-dev-implement / ao-dev-framework (または利用者)
基準版: 採用計画 r1 (commit=<commitId>, op=<opId>) と現在の実装 commit=<commitId>
変更・調査対象: <対象 REQ / 設計 D-xxx / WP-x>
維持する条件: <変えない目的・期待結果・既存検証範囲>
理由: <期待と実際の観測結果・再現コマンド参照>
保存した成果と無効資産: <保持可能な実装 / 無効化した再現コマンド・旧判定 / 子プロセス整理結果>
planに求めるもの: <決め直す IF・振る舞い・確認方法>
再開条件: 改訂 ready 後に ao-dev-implement で差分照合・取り込みを行うこと
```

## 4. 改訂計画（`RP-xxx` 返却）の取り込み手順

`ao-dev-plan` が改訂を終えて `ready`（`返却済み・未取り込み`）を返した段階では、実装の採用版はまだ旧版です。`ao-dev-implement` は新規ワーカー起動前に以下で取り込みを完了させます。

1. `90_status.md` を `取り込み中` に更新し、基準版・改訂版・現在の `@` 実装差分を照合する。
2. 各 REQ / WP を **保持候補 / 差分修正 / 追加 / 取り下げ・置換 / 再確認** に仕分ける（取り下げた REQ/WP は理由と後継を残し、成功扱いにせず、ID を別意味で再利用しない）。
3. 変更の影響を受ける旧 `pass` は `unverified` に戻す（旧判定は履歴へ残す）。影響を受けない既存 `pass` の保持可否は、後の独立 `ao-dev-acceptance` で版・依存の有効性を確認させる。
4. `90_status.md` の採用計画版を新 `commitId`/`opId`（例 `r2`）へ進め、状態を `取り込み済み` に更新してから差分 WP の実行を再開する。
