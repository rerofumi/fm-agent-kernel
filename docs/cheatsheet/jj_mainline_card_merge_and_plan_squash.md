# Jujutsu (`jj 0.48.0`) カンバンカード本流マージ・中間 `empty` 掃除・コンフリクト隔離解消・プラン一括 `squash` 実測

- **確認日**: `2026-12-16`
- **対象環境**: Windows 11 Pro 64-bit (`10.0.26300`) / Windows PowerShell 5.1 & `mise`
- **対象技術・版**:
  - Jujutsu CLI 実機導入版: **`jj 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412`**（旧確認版 `0.46.0` / `0.47.1` からの更新を含む実機動作照合）
  - Git CLI: `git version 2.56.1.windows.2`（`jj git init --colocate` 環境）
  - Dart SDK: `3.14.1 (stable)` (`windows_x64`, `Process.run('jj', args, runInShell: false)`)
- **確認方法**: `.planworks/pt01_jj_mainline_merge/` 配下の隔離 Colocated リポジトリ群上で、`JjCliRunner.run` と同一の非対話環境変数・引数配列渡しハーネスを用いて全シナリオを実機実行・観測（確認完了後に `.planworks/pt01_jj_mainline_merge/` は完全削除済み）および `jj 0.48.0` 組み込み CLI リファレンス照合

---

## 1. 外部一次資料および `jj 0.48.0` CLI 仕様の事実

- **出典**: Jujutsu 公式ドキュメント（`https://docs.jj-vcs.dev/latest/cli-reference/`, `https://docs.jj-vcs.dev/latest/working-copy/`, `https://docs.jj-vcs.dev/latest/conflicts/`, `https://docs.jj-vcs.dev/latest/git-compatibility/`）および実機 `jj 0.48.0 --help` 出力（確認日 `2026-12-16`）。
- **`jj new` の非編集作成フラグ `--no-edit` と挿入フラグ `-A` / `-B`**:
  - `jj new [REVSETS]... -m <MSG>` は既定で新規作成した空コミットへワーキングコピー `@` を移動するが、`--no-edit` を付与すると **現在の `@` を一切切り替えず（ディスクファイルも書き換えず）に裏で新規コミットまたは多親マージコミットを生成** できる。
  - `-A, --insert-after <REVSETS>` および `-B, --insert-before <REVSETS>` により既存コミット間へ新コミットを挿入し子孫を自動リベースできる。
- **`jj simplify-parents` の仕様**:
  - `jj simplify-parents -r <REVSETS>`（または子孫ごと対象の `-s <REVSETS>`）は、指定リビジョンの複数親のうち「他の親を通じて間接的な先祖にもなっている冗長な親エッジ」をすべて除去する。コミットのツリー内容やワーキングコピーの実ファイルには影響しない。冗長な親が存在しない場合は `exit=0` の no-op となる。
- **`jj squash` のフラグ排他規則と Experimental 境界**:
  - 安定フラグでは `--from <REVSETS>` と `--into <REVSET>` を組み合わせて複数コミット（多親マージを含む範囲）から単一宛先コミットへ変更を移動でき、移動後に空になった元コミット群は（`--keep-emptied` を付けない限り）自動的に `abandon` される。
  - **【CLI 引数の排他注意】**: `-r, --revision <REVSET>`（「指定リビジョンをその親へ squash する」短縮フラグ）と `--into <REVSET>` は **同時指定不可** であり、併用すると **`exit=2` (`error: the argument '--revision <REVSET>' cannot be used with '--into <REVSET>'`)** で失敗する。宛先 `--into` を指定する際は必ず `--from` を使うこと。
  - `-o/--onto`, `-A/--insert-after`, `-B/--insert-before` を伴う `jj squash` は `jj 0.48.0 --help` 上で `EXPERIMENTAL FEATURES` と明記されているため、製品ドライバ実装では安定フラグ（`jj new --no-edit` + `jj squash --from ... --into ... -u` または `jj restore --from ... --into ...`）で構成するのが安全である。
- **`change_id(<prefix>)` revset 関数と `root()` の仕様**:
  - `jj` の Change ID は逆 hex アルファベット（**`k`〜`z` の 16 文字**）で表現され、仮想ルートコミット `root()`（`commit_id = 0000000...`）の `change_id` は **`zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz`（オール `z`）** である。
- **Colocated Git 環境におけるローカル Bookmark 仕様**:
  - `jj` は Git と異なり、`jj new` / `jj commit` / `jj rebase` 実行時に `main` 等のローカル bookmark（Git ブランチ）を自動前進させない。Colocated 環境の `.git/HEAD` は detached HEAD として現在の `@-`（またはスナップショット状態に応じた対象コミット）を指す。

---

## 2. ローカルで確認した実行結果（問い1：`jj new` 本流マージ・中間 `empty` 掃除・Bookmark／`@` の扱い）

すべての検証は `jj git init --colocate` で初期化した隔離リポジトリ（初期コミット `C_0` に `main` bookmark を設定、`.agent_os/.gitignore` に `*`、ルート `.gitignore` に `.agent_os/`、カード隔離ワークスペースは `jj workspace add --no-colocate --name ws-card-<id> -r <base> -m "card(<id>): ..." <ws_path>`）で実施した。

### 2.1 ケース 1a：本流 `@` が `empty == true` かつ `<W_c>` の親が `@-` の Fast-Forward ケース

- **初期状態**: `C_0 = znmswusqptlx` (`commit_id = c36f2207dc03`)、本流 `@` (`E_0`) = `nuopvmkwlzml` (`empty: true`, `parents: [znmswusqptlx]`)。カード `<W_c>` = `plkkrpnomwsu` (`commit_id = 60f5a90a49b29ec9d94e3fec17875891ee1bd787`, `parents: [znmswusqptlx]`, `feature_a.txt` 追加済み, `empty: false`)。

| ステップ | 実行コマンド | 終了結果と `@` の `parents` / 観測事実 |
| --- | --- | --- |
| 1. マージ作成 | `jj new <E_0> <W_c>` | `exit=0`。新 `@` (`vvnwyrtqmxnk`) の親は `[nuopvmkwlzml (E_0), plkkrpnomwsu (W_c)]`（`empty: true`）。旧空コミット `E_0` が親に挟まる。 |
| 2. 旧空 `@` 破棄 | `jj abandon <E_0>` | `exit=0`。**【重要観測】`abandon` 直後の `@` の親は `[znmswusqptlx (C_0), plkkrpnomwsu (W_c)]` の 2 親になる**（破棄された `E_0` がその親 `C_0` に置き換わるため、`abandon` だけでは単一親に簡約されない）。 |
| 3. 冗長親の簡約 | `jj simplify-parents -r @` | `exit=0`。`C_0` は `<W_c>` の先祖であるため除去され、**`@` の親が `[plkkrpnomwsu (W_c)]` の単一親に簡約** された（`empty: true`, `conflict: false`, `description: ""`）。 |

- **確認された 3 条件（すべて成立）**:
  1. **途中の空コミット 0 件**: `(::@-) ~ root() & empty()` の件数は **`0` 件**（履歴は `C_0 -> W_c -> 新@(empty)` の直線）。
  2. **`<W_c>` の ID 完全不変**: `<W_c>` の `change_id` (`plkkrpnomwsu`) も 40 文字 `commit_id` (`60f5a90a49b29ec9d94e3fec17875891ee1bd787`) も統合前後で **1 ビットも変化せず** `::@-` にそのまま入った。
  3. **本流ディスク反映**: 本流直下に `feature_a.txt` (`"feature A content"`) が反映され、新 `@` は単一親・`empty: true` の待機ワーキングコピーとなった。

### 2.2 ケース 1b：本流 `@` が `empty == true` かつ本流 `@-` (`C_1`) と `<W_c>`（親 `C_0`）が分岐している非競合 Parallel ケース

- **初期状態**: `<W_c>` (`smrpokowqvwt`, `card.txt` 追加) は `C_0` (`kuqxqvnwxrxo`) から分岐。その後本流が `C_1` (`trtrlmktluus`, `main1.txt` 追加) へ前進し、本流 `@` は空コミット `E_1` (`trqklnsyxzzz`, `empty: true`)。
- `jj new <E_1> <W_c>` → `jj abandon <E_1>` → `jj simplify-parents -r @` を実行すると、`C_1` と `<W_c>` は互いに先祖でないため、`@` (`M = xnvqwyspmsvq`) は **`parents: [trtrlmktluus (C_1), smrpokowqvwt (W_c)]` の 2 親マージコミット（競合解消差分が無いため `empty: true, conflict: false`）** になる。

| 比較ケース | 操作と実際の観測結果 | 判定 |
| --- | --- | :---: |
| **放置ケース（`M` を `@` のまま維持）** | 1. **人間編集の混入**: 次に人間が本流で `human_next.txt` を作成・編集すると、**2 親マージコミット `M` 自体が `empty: false` に書き換わり、マージコミットの中に無関係な人間編集が混入** した。<br>2. **【重大な罠】後続カードのベース脱落**: `M` が `empty: true` の間に現行 `JjWorkspaceManager.resolveNonDestructiveBaseChangeIdLocked()`（`@` が `empty` なら `@- & ~root()` の `.first` を返す）が呼ばれると、2 親 `M` に対する `@- & ~root()` は **2 行 `["C_1", "W_c"]` を返し、`.first` により片親 `C_1` だけが選ばれてマージ済み `<W_c>` が後続カードから脱落する** ことを実測確認した。 | **不可（危険）** |
| **保護ケース（`describe -r <M>` + `jj new <M>`）** | `simplify-parents -r @` 後に `@` (`M`) の親数が **2 以上** であれば、<br>① `jj describe -r <M> -m "merge card(c1): add card.txt"`<br>② `jj new <M>`<br>を実行して `M` の上に単一親（`parents: [M]`）の新しい空 `@` (`pmvlxoplsvmr`, `empty: true`) を切る。<br>→ その後人間が `human_next.txt` を編集しても新 `@` のみが `empty: false` となり、**マージコミット `M` (`commit_id = e22d4c79adab`) は 1 ビットも変化せず保護された**。 | **採用推奨** |

- **`jj log` および Colocated `git log --graph` での見え方（実測出力）**:
  `M` は `empty: true` であっても 2 親を持つ正当なマージノードであるため、「途中に挟まった不要な単一親 empty コミット」とはならず、Git 側でも標準的な 2 親マージコミットとして記録される：
  ```text
  [jj log]
  @  pmvlxopl ea051443 empty=false parents=1
  ○    xnvqwysp e22d4c79 empty=true parents=2 merge card(c1): add card.txt
  ├─╮
  │ ○  smrpokow a78c1025 empty=false parents=1 card(c1): add card.txt
  ○ │  trtrlmkt f315cc5e empty=false parents=1 C_1: advance main
  ├─╯
  ○  kuqxqvnw 851d5ab6 empty=false parents=1 C_0: initial base

  [git log --graph --oneline --decorate e22d4c79]
  *   e22d4c7 (HEAD) merge card(c1): add card.txt
  |\
  | * a78c102 card(c1): add card.txt
  * | f315cc5 C_1: advance main
  |/
  * 851d5ab (main) C_0: initial base
  ```

### 2.3 ケース 1c：本流 `@` が `empty == false`（人間の未確定ローカル編集 `H` がある非競合ケース）

- **初期状態**: 本流は `C_1` (`mnuyozsvzvrv`) の上の `@` (`H = npwrkmrrmxvn`, `description: ""`, `empty: false`) で人間が未確定ファイル `human.txt` (`"human WIP line 1"`) を編集中。カード `<W_c>` (`wyonwymwpnxt`, `card.txt` 編集) が `done` に到達。
- 操作前に必ず `--ignore-working-copy` **なし** で `jj op log --no-graph --limit 1 -T "self.id()"` を 1 回実行し、人間の未スナップショット変更を `H` に確定スナップショットした直後の `preOpId` (`d98851d246b9`) を取得した上で 2 方式を比較した。

| 方式 | 実行コマンド列 | 実測された挙動・中間 `empty`・人間編集 `H` の扱い |
| --- | --- | --- |
| **方式 1c-①：単純 `jj new @ <W_c>`** | `jj new <H> <W_c> -m "merge..."` | 新 `@` (`kzkxtpusmupm`, `empty: true`) に切り替わり、**人間の未完成・無名チェンジ `H` (`description: ""`) が確定親コミットとして履歴途中に凍結** される。人間が `human.txt` の編集を続行すると `H` と新 `@` の 2 コミットに作業が分断される。 |
| **方式 1c-②（推奨）：確定ベース `@-` と `<W_c>` を裏で統合し、`H` を上へ乗せ直す** | **［Parallel 時（`@-` が `<W_c>` の先祖でない）］**:<br>1. `jj new --no-edit <C_1> <W_c> -m "merge card(c1): ..."`<br>2. `M` = `children(<C_1>) & children(<W_c>)` を取得<br>3. `jj rebase -s <H> -d <M>`<br><br>**［Fast-Forward 時（`@-` が `<W_c>` の先祖）］**:<br>1. マージコミット作成不要、直接 `jj rebase -s <H> -d <W_c>` | - **`@` は `H` (`npwrkmrrmxvn`) のまま維持** され（`change_id`・`description`・未確定変更すべて保持）、人間は意識せず `human.txt` の続きを同じ `@` で編集できる。<br>- 本流ディスクには `card.txt` と `human.txt` の両方が揃う。<br>- **単一親の中間 `empty` コミットは `0` 件**（Parallel 時は正当な 2 親マージ `M` の上に `H` が乗る `C_1 & W_c -> M -> H(@)`、FF 時は直線 `C_1 -> W_2 -> H(@)`）。 |

- **`H` と `<W_c>` が直接衝突した場合の保護と `jj op restore <preOpId>` ロールバック（実測確認）**:
  - `<W_3>` が `H` と同じ `human.txt` の同一行を編集していた場合、`jj rebase -s <H> -d <W_3>` 後の `H` は `conflict: true` になる。
  - これを `conflictsJsonTemplate` で即検知して **`jj op restore <preOpId>`** を実行したところ、`@` は元の `H` (`conflict: false`, `commit_id` 完全一致) に戻り、ディスク上の `human.txt` も `"human WIP line 1"`（コンフリクトマーカーゼロ）へ **100% 無傷でロールバック** されることを確認した。したがって、`H` に競合が生じた場合は `op restore <preOpId>` で本流を無傷に戻し、コンフリクト状態へ遷移させられる。

### 2.4 ケース 1d：冪等性判定 revset の境界条件と Colocated `main` ブックマーク挙動

| 検証項目 | 実行コマンド / revset | 終了コード・実測結果と注意点 |
| --- | --- | --- |
| **統合済み冪等性判定（推奨式）** | `jj log --no-graph -r "(::@- ~ root()) & change_id(<W_c>)" --ignore-working-copy -T "change_id.short(12) ++ \"\n\""` | **常に `exit=0`**。<br>- 未統合時: `stdout=""`（0 行）<br>- 統合後（1a FF / 1b 2親マージ / 1c `H` リベース後のいずれも）: `stdout="<W_c>\n"`（1 行）<br>- `<W_c>` が `abandon` 済みの場合: `exit=0, stdout=""`（0 行）<br>- 一度も存在しない有効逆 hex（例 `kkkkkkkkkkkk`）の場合: **`exit=0, stdout=""`（0 行）** |
| **【罠①】`~ root()` 省略時のオール `z` 誤一致** | `::@- & change_id(zzzzzzzzzzzz)` | `root()` の `change_id` がオール `z` であるため、**`exit=0, stdout="zzzzzzzzzzzz"`（1 行一致）** となる。必ず `(::@- ~ root())` で `root()` を除外すること。 |
| **【罠②】逆 hex (`k..z`) 以外の文字混入** | `::@- & change_id(abc12345)` | **`exit=1`** (`Error: Failed to parse revset: Invalid change ID prefix`)。クエリ発行前に Dart 側で `RegExp(r'^[k-z]{8,32}$')` を検証すること。 |
| **Colocated `main` bookmark の位置** | `jj bookmark list` / `git branch -v` | 本流統合後も **`main` は初期 `C_0` (`e8af8074`) に留まり自動移動しない**（Git 側は `* (no branch) a3931a2`）。明示的に動かす場合は `jj bookmark set main -r @-`（`exit=0` で `jj` / `git branch -v` 双方が `a3931a2` に同期することを実測確認）。 |

---

## 3. ローカルで確認した実行結果（問い2：First-Class Conflict 発生時の観測と解消ワークフロー比較）

`shared.dart` の同一行を本流 `C_1` (`int value() => 100;`) とカード `<W_c>` (`int value() => 200;`) が編集して衝突するケースで、パターン A とパターン B（B-1 / B-2）を実測比較した。

| 比較項目 | パターン A：本流側で `conflict: true` のマージ `M` を維持 | パターン B-1：本流を無傷維持し、`<W_c>` を `<mainBase>` へ `rebase` して `ws-card-<id>` 内で解消 | パターン B-2：本流を無傷維持し、`ws-card-<id>` 内で `jj -R <ws> new <mainBase> <W_c>` マージして解消 |
| --- | --- | --- | --- |
| **本流ディスクへの影響** | **本流の `shared.dart` に `<<<<<<<` マーカーが直接書き出され**、人間の IDE・ビルド・`dart analyze` が即破損する。 | **本流は 1 バイトも汚れない**（`shared.dart` は `100` のまま `conflict: false`）。マーカーは隔離 `ws-card-<id>` 内にのみ書き出される。 | **本流は 1 バイトも汚れない**。マーカーは隔離 `ws-card-<id>` 内にのみ書き出される。 |
| **後続新規カードへの影響** | `M` の上から新規カード `c2` を切ると、**無関係な後続カード `c2` まで最初から `conflict: true` を継承** する（実測確認）。 | 本流はクリーンなため、他カードの起票・並行実行に一切悪影響を与えない。 | 本流はクリーンなため、他カードの起票・並行実行に一切悪影響を与えない。 |
| **カード `workingChangeId` の扱い** | — | **`<W_c>` (`nypqoxrkzwlw`) のまま不変**（`card.workingChangeId` の更新不要）。 | 新マージチェンジ `<M_card>` (`kvqxtpqtxqnw`) に変わるため、`card.workingChangeId` の更新が必要。 |
| **解消後の本流再統合と中間 `empty`** | — | `ws-card-<id>` でマーカーを解消・スナップショットすると `<W_c>` は `conflict: false` かつ親が `C_1` になるため、再 `done` 時は **ケース 1a（Fast-Forward）にそのまま帰着** し、中間 `empty` コミット **0 件** の直線履歴（`C_0 -> C_base -> C_1 -> W_c -> @`）になる。 | 解消後の `<M_card>` は競合解消差分を持つため `empty: false, conflict: false` の正当な 2 親マージコミットとなり、再 `done` 時はケース 1a 相当で `<M_card>` へ FF 統合（不要な単一親 `empty` **0 件**）となる。 |

- **本流を一切汚さない非破壊競合プリフライト手順（実測確認）**:
  - 本流 `@` を直接動かす代わりに、`preOpId` を控えた上で **`jj new --no-edit <mainBase> <W_c> -m "probe"`** で裏に一時マージを作り、`JjWorkspaceOps.conflictsJsonTemplate` で `conflict` と `files` を検査する（または実マージ試行直後に `conflict == true` なら即 **`jj op restore <preOpId>`** を実行する）。
  - `conflict == true` の場合は一時マージを破棄（`op restore <preOpId>`）した上で、パターン B-1（`jj rebase -s <W_c> -d <mainBase>` ＋ `jj -R <ws_card> workspace update-stale`、Stacked 子孫があれば `cascadeUpdateStale`）を実行してカードを `conflict`（または `in_progress` 解消 Run）へ遷移させれば、本流のワーキングコピーは最初から最後まで無傷に保たれる。

---

## 4. ローカルで確認した実行結果（問い3：未着手 `backlog` ルートカードの着手時最新本流追従）

- **実験条件**: `C_0` (`qopnozoowlpy`) 時点で `ws-card-wp1` (`<W_1>`) と `ws-card-wp2` (`<W_2> = nqkymqnuluwl`, `empty: true`) を一括起票。その後、本流で計画仕様 `C_1` (`docs/plan/spec.md`) がコミットされ、さらに `WP-1` (`lib/wp1.dart`) が 2 親マージ `M_1` (`uuttuvstwkmy`) で本流統合された状態を作成。
- **追従前の観測**: `ws-card-wp2` の親は古い `C_0` のままであり、`ws-card-wp2` ディスク上に `docs/plan/spec.md` も `lib/wp1.dart` も存在しない（`false`）。
- **着手直前の追従コマンド列と観測結果**:
  1. `ws-card-wp2` をスナップショット付きで検査（`jj -R <ws_wp2> log -r @`）し、`empty == true` かつ `parentTaskId == null`（Stacked 子カードではないルートカード）であることを確認。
  2. `jj rebase -r <W_2> -d <M_1>`（子孫がぶら下がる可能性を考慮するなら `-s <W_2>` でも同様に `exit=0`）を実行。
  3. `jj -R <ws_wp2> workspace update-stale` を実行（`exit=0`）。
  - **結果**: `<W_2>` の `change_id` は **`nqkymqnuluwl` のまま不変**、`parents: ["uuttuvstwkmy"]`、`empty: true`、**`divergent: false`（リポジトリ全体の `jj log -r "divergent()"` も `0` 件）** となり、`ws-card-wp2` 上に `docs/plan/spec.md` (`true`) と `lib/wp1.dart` (`true`) が完全に出現した。
- **【判断・経験則：追従先 `<latestCommittedMainBase>` の選び方】**:
  - 本流 `@` が `empty == false`（人間の未確定編集中チェンジ `H`）のとき、着手カードの追従先に `H`（`@`）を選んでしまうと、① 人間の未完成コードをカードが取り込み、② 人間が本流でファイルを保存するたびに稼働中カードの `ws-card-*` が `stale` 化する。
  - したがって、未着手カードの追従先は常に **「本流の最新確定コミット」**（本流 `@` が 2 親以上かつ `conflict == false` なら `@`、それ以外で `@- & ~root()` が存在すれば **`@-`**、`root()` 直後で `@` のみ存在する場合に限り `@`）とすべきである。

---

## 5. ローカルで確認した実行結果（問い4：プラン完了時の複数 WP 一括 `squash` と無関係コミット混入ガード）

### 5.1 2 親マージ（および競合解消済み 2 親マージ）を含むプラン DAG の非対話 1 コミット圧縮

プラン開始基準 `C_base` の上に、`plan` → `wp1` ∥ `wp2` → **2 親マージ `M_wp12`（同一行競合を `calc() => 30` に解消した差分を持つケースも実施）** → `acceptance` (`planTip`) の計 5 コミットが積まれ、さらにその上の本流 `@` (`wc`) に人間の未コミット編集 `human_wip.txt` が存在する状態で以下の 2 方式を実測比較した。

| 方式 | 実行コマンド列（すべて `exit=0` 実測確認済み） | 実測挙動と重要な注意点 |
| --- | --- | --- |
| **方式 4-A：新規宛先への範囲 `squash`** | 1. `jj new --no-edit <C_base> -m "<final_msg>"`<br>2. `<C_target>` = `children(<C_base>) ~ ((<C_base>::<planTip>) ~ <C_base>)` を取得<br>3. `jj squash --from "(<C_base>::<planTip>) ~ <C_base>" --into <C_target> -u`<br>4. **【必須】`jj rebase -s <wcChangeId> -d <C_target>`** | - 競合解消済み 2 親マージを含む 5 コミット DAG でも **`exit=0, conflict: false`** で再競合なく `calc() => 30` へ 1 コミット圧縮された。<br>- **【重大な罠】手順 3 の直後、`<planTip>` の子だった本流 `@` (`wc`) は `<C_target>` ではなく `<C_base>` の直上へ自動リベースされ、本流ディスクからプラン成果物が一時消失する** ことを実測確認した。手順 4 の `jj rebase -s <wcChangeId> -d <C_target>` を実行することで、`@`（`human_wip.txt` 保持）が `<C_target>` の直上に正しく乗り直し、`C_base -> C_target -> @` の直線履歴が完成する。 |
| **方式 4-B：確定ツリー転写 `restore` + `rebase` + `abandon`** | 1. `jj new --no-edit <C_base> -m "<final_msg>"` → `<C_target>`<br>2. `jj restore --from <planTip> --into <C_target>`<br>3. `jj rebase -s <wcChangeId> -d <C_target>`<br>4. `jj abandon "(<C_base>::<planTip>) ~ <C_base>"` | - §5.2 のガードで範囲内に無関係コミットが `0` 件と確認済みであれば、`<planTip>` の確定ツリーをそのまま `<C_target>` へ転写するため、途中のマージ構造がいかに複雑でも **3-way パッチ再計算自体が発生せず 100% バイト一致（`diff(C_target, planTip) == ""`）・`conflict: false`** で直線履歴 `C_base -> C_target -> @` に圧縮される。 |

### 5.2 【重要エッジケース】プラン進行中に人間の無関係コミット `H_unrelated` が挟まった場合の検出ガードと代替手順

実際に `WP-1` と `M_wp2` の間に人間の無関係コミット `H_unrelated`（`hotfix.txt` 追加）が挟まった履歴を構築して検証した：

1. **単純範囲 Squash の巻き込み危険（実測証明）**:
   - `(<C_base>::<planTip>) ~ <C_base>` をそのまま `--from`（または `abandon`）に渡すと、`H_unrelated` コミットが消滅し、生成されたプラン 1 コミットの中に `A hotfix.txt` が無断で吸収されることを確認した。
2. **無関係コミット混在・外部分岐の機械検出ガード revset（`exit=0` 実測確認済み）**:
   - プラン台帳が記録している当該プラン所属 Change ID 集合（各カードの `workingChangeId` ＋ 本流統合時に生成した 2 親マージコミットの `changeId` ＋ Finalizer コミットの `changeId`）を $P = \{P_1, P_2, \dots, P_n\}$ とし、`knownUnion` を `change_id(P_1) | change_id(P_2) | ...`、`rangeExpr` を `(<C_base>::<planTip>) ~ <C_base>` とする。
   - **ガード①（範囲内のプラン外コミット混在検出）**:
     ```text
     ((<C_base>::<planTip>) ~ <C_base>) ~ (change_id(<P_1>) | change_id(<P_2>) | ...)
     ```
     → 実測で `H_unrelated` (`vrzzwopnsqwk`, `"H_unrelated: human hotfix during plan"`) **1 件のみを厳密に検出** した（混在なし時は `0` 件）。
   - **ガード②（中間コミットから外部へ分岐した別作業コミットの有無検出）**:
     ```text
     children(((<C_base>::<planTip>) ~ <C_base>) ~ change_id(<planTip>)) ~ (((<C_base>::<planTip>) ~ <C_base>) | @)
     ```
     → `0` 件であることを確認（もし別プランや人間ブランチが途中の `WP-1` から分岐していれば 1 件以上返るため、中間コミットの `abandon` による意図せぬリベース巻き込みを事前検知できる）。
3. **混在検出時の安全なガード動作と選択的 Squash 代替手順**:
   - **第一原則（Fail-Closed ガード）**: ガード①またはガード②が **1 件以上** を返した場合、単純範囲 Squash（方式 4-A の範囲指定および方式 4-B の範囲 `abandon`）を **絶対に行わずブロック** し、検出された `unrelatedCommits` 一覧を提示して「個別コミット履歴のまま保持する」を安全既定とする。
   - **代替手順（`H_unrelated` を保護した選択的 Squash：実測確認済み）**: 人間が明示承認した場合に限り、`unrelatedHeads = heads((rangeExpr) ~ (knownUnion))`（実測では `H_unrelated`）の上に `jj new --no-edit <unrelatedHeads> -m "<final_msg>"` で `<C_target>` を作り、範囲全体ではなく **プラン所属集合のみ** を指定して `jj squash --from "(<knownUnion>)" --into <C_target> -u` ＋ `jj rebase -s <wcChangeId> -d <C_target>` を実行する（万一 `<C_target>` や `H_unrelated` に `conflict == true` が発生した場合は `jj op restore <preSquashOp>` で即時ロールバック）。実測では `C_0 -> H_unrelated (A hotfix.txt のみ) -> C_squashed (プラン 4 ファイルのみ, conflict: false) -> @` へ完全に分離圧縮できることを確認した。

---

## 6. 判断・経験則と現行コードベースへの接続前提

1. **現行 `JjWorkspaceManager.resolveNonDestructiveBaseChangeIdLocked()` の多親 `@` 補強ポイント**:
   - `packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart`（`"resolveNonDestructiveBaseChangeIdLocked"`）は現在 `wc['empty'] == true` のとき無条件に `@- & ~root()` の `.first` を返す。§2.2 で実測した通り、万一本流 `@` が 2 親マージコミット（`empty: true`）の状態にあると片親だけが選ばれてしまうため、**`(wc['parents'] as List).length == 1` のときのみ `@- & ~root()` へ降り、親が 2 つ以上のときは `@` 自身を返す** 条件を加えるべきである。
2. **カード `done` 時の統一本流マージアルゴリズム（1a / 1b / 1c / 1d / 2B 統合フロー）**:
   - すべて対象リポジトリの `JjRepositoryLockRegistry`（Level 2 `_mutex`、ただし `WorkspaceTaskLedger` 経由時は Level 1 `_cardMutex` → Level 2 `_mutex` の順ロック厳守）内で実行する：
     1. **カード側スナップショット＆検証**: `ws-card-<id>` が存在すればスナップショットし、`<W_c>` の `conflict == false` を確認（既に競合中なら `conflict` 遷移）。`<W_c>` が `empty == true`（変更ゼロの調査のみカード等）なら本流履歴を汚さず `noop` 統合完了として `ws-card-<id>` 回収へ進む。
     2. **冪等性チェック（1d）**: `<W_c>` が `^[k-z]{8,32}$` を満たすことを確認し、`(::@- ~ root()) & change_id(<W_c>)`（および本流 `@` が 2 親マージ等の場合に備え `(::@ ~ root()) & change_id(<W_c>)`）が非空なら既に統合済みとして冪等成功を返す。
     3. **本流スナップショット＆`preOpId` 記録**: 本流 `@` を `--ignore-working-copy` **なし** でスナップショットし、`preOpId`、本流 `@` の `wcId`・`wcEmpty`・`wcParents`、および `@-` の情報を取り出す。
     4. **分岐統合**:
        - **本流 `@` が `empty == true` かつ `wcParents.length <= 1` の場合（1a / 1b）**:
          `jj new <wcId> <W_c>` → `jj abandon <wcId>` → `jj simplify-parents -r @`。
          新 `@` (`M`) を `conflictsJsonTemplate` で検査し：
          - `conflict == true` → **`jj op restore <preOpId>`** で本流を無傷復元し、**パターン B-1**（`jj rebase -s <W_c> -d <mainCommittedBase>` + `jj -R <ws_card> workspace update-stale`）を適用してカードをコンフリクト解消フローへ遷移させる。
          - `conflict == false` かつ `M.parents.length >= 2`（1b Parallel） → `jj describe -r <M> -m "merge card(<id>): <title>"` ＋ **`jj new <M>`** で単一親の空 `@` を切る（`M` の `change_id` もプラン所属マージ ID として記録）。
          - `conflict == false` かつ `M.parents.length == 1`（1a FF） → そのまま完了（`<W_c>` の上に単一親の空 `@` が待機）。
        - **本流 `@` が `empty == false`（人間の未確定編集 `H` あり、または `@` 自身が確定待ち多親マージ）の場合（1c）**:
          確定基準 `<mainBase>`（`wcEmpty == false` なら `@-`、ただし `@-` が `root()` のみなら `root()`）に対し、`<mainBase>` が `<W_c>` の先祖（FF）なら `<mergedTip> = <W_c>`、並列分岐なら `jj new --no-edit <mainBase> <W_c> -m "merge card(<id>): <title>"` で `<mergedTip> = <M>` を作成。
          `<mergedTip>` に `conflict == true` があれば即 `jj op restore <preOpId>` してパターン B-1 へ。`conflict == false` なら `jj rebase -s <H> -d <mergedTip>` を実行し、リベース後の `<H>` にも `conflict == true` が生じていれば即 `jj op restore <preOpId>`（人間 WIP `H` との衝突のため本流無傷維持・コンフリクト通知）とする。両方 `conflict == false` なら `@ == H` を保ったままクリーン統合完了となる。
     5. **ワークスペース回収**: 本流統合が `conflict == false` で確定した後に（子カードの未完了 Stacked 依存が無いことを確認して）`jj workspace forget ws-card-<id>` および `.agent_os/ws/card_<id>` ディレクトリ削除（`deleteDirectoryWithRetry`）を行う。`<W_c>` コミットは本流 `::@-` に完全残存する。
3. **既存 `RetrospectiveRunner`（L566-685）との違い**:
   - `RetrospectiveRunner` は Bot ホーム内の小規模スキル更新（`R_retro`）を常に線形 `jj rebase -r <R_retro> -d <targetParentRev>` で載せ替える設計だが、カンバン開発では複数 WP が同一ベースから並列実装されるため `jj new` 多親マージ（1a/1b/1c）＋プラン完了時の承認付き一括 `squash`（問い4）を組み合わせることで、途中経過の `card.workingChangeId` 不変追跡性と最終履歴のクリーンさを両立できる。
4. **`jj 0.48.0` で別ワークスペースを `working copy is stale` に遷移させる条件（テスト・再アタッチ検証時の注意）**:
   - 未着手ルートカードは `JjWorkspaceManager.resolveLatestCommittedMainlineBaseLocked()` により本流 `@` ではなく確定本流 `@-` から分岐するため、本流 `@` 上に他カード等を追加・スナップショットしただけでは別ワークスペース（`ws-card-<id>`）のチェンジは書き換わらない。
   - また `jj 0.48.0` では、別ワークスペースがチェックアウト中の `<changeId>` に対してツリー変化を伴わない `jj describe -r <changeId>` だけを実行しても、当該別ワークスペースは `working copy is stale` にならない。
   - テスト等で別ワークスペースの `working copy is stale` → `workspace update-stale` 回復経路を検証する場合は、本流の確定コミット（`@-`）を別ファイルコミット等で前進させたうえで **`jj rebase -r <changeId> -d @-`** 等によりツリー変化を起こす必要がある（`board_persistence_and_restore_test.dart` / `kanban_bot_workbench_e2e_test.dart` の `WP-2b` にて実測採用）。

---

## 7. 未確認事項と再確認条件

- **未確認事項**:
  - Colocated リポジトリで外部の Git クライアント／IDE バックグラウンド `git fetch` / `git gc` が本流マージと完全に同じミリ秒に走った際の `.git/index.lock` 一時競合リトライ挙動（`JjDriver` 単一ミューテックスにより `agent_os_daemon` 内の全 `jj` 操作は直列化済み）。
  - リモート追跡ブックマーク（`main@origin`）が存在し `immutable_heads()` に含まれるコミットを `C_base` より前にではなく **`(<C_base>::<planTip>) ~ <C_base>` の内部にユーザーが手動 push 済みだった場合**：`jj` の既定保護により `squash` / `abandon` が ` Commit ... is immutable`（`exit=1`）で安全に拒否される仕様であり、強制 `--ignore-immutable` は使わず拒否エラーとして扱うべきである。
- **再確認トリガー**:
  - Jujutsu (`jj`) が `0.49+` へ更新された場合（`jj simplify-parents`, `jj new --no-edit`, `jj squash --from --into -u`, `change_id(...)` revset の挙動変更有無）。
