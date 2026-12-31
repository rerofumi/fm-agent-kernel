# plan.md — `acp_kanban_app` ダーク／ライトテーマ切替（Light）

- **ステータス正本**: [90_status.md](90_status.md)
- **環境宣言**: `docs/plan_20261231_kanban_theme_toggle/env_manifest.md`
- **プロセス区分**: `Light`（新規依存・外部 API・HTTP/RPC 追加・アーキテクチャ変更なし、Web UI 仕様変更あり、`worklog: disabled`）
- **計画版**: `r1`
- **基準確定コミット**: `8fe00d8b6c15008f7867101f0b123bbc6ff6c816`（change `ymrlqunykzymsyllyqvuzlwqlsoyzmmz`、`kanban app の GUI アップデート`）
- **起票時点の `@`**: `nysqltootvrz`（空）
- **対象リポジトリ**: `/workspace`

---

## 1. 目的・代表操作と成功結果・範囲／対象外

### 目的
`acp_kanban_app`（Pure-Wire Web UI）の外観を、既定の無彩色ダークを維持したままライトへ切り替えられるようにする。既存 GUI 更新コミット `8fe00d8b6c15008f7867101f0b123bbc6ff6c816` を確定資産としてやり直さず、**テーマ差分のみ**を新規変更として積む。設定は既存 4 タブ／トップバー `44px` 構成を増やさず「実行・承認」パネル末尾へ収め、保存操作とは無関係に即時反映する。

### 代表操作と成功結果
| 操作シナリオ | 代表操作 | 成功結果 |
| --- | --- | --- |
| **1. 既定ダークとライト切替** | `acp_kanban_app` を起動し `http://127.0.0.1:<port>/` を開く → トップバー「設定」→「実行・承認」→ 末尾「外観」で `ライト` を選ぶ | 初回描画から `data-theme="dark"`（FOUC なし）。ラジオ切替で `<html data-theme="light">` が即時適用され、`:root` ダークトークンを維持したままライト上書きトークンと `color-scheme: light` が効く。既存「保存」ボタン（`#btn-save-runtime-limits`）を押さなくても反映され、設定ダイアログ・トースト・警告／承認ダイアログ・Markdown コード／表まで両テーマで可読（通常文字 4.5:1 以上、操作部品／フォーカス 3:1 以上）。 |
| **2. 再読み込みと保存失敗** | ページを再読み込み、あるいは `localStorage` の書込／読取を失敗させた状態で切替・再読み込みする | 再読み込み時は **読み取れる有効な保存値（`dark` / `light`）を優先し、未保存・不正値・読取不可なら `dark`**。`localStorage` 書込失敗でもその場のメモリ上切替は有効。以前の `light` が残ったまま `dark` への書込だけ失敗した場合は **その場 `dark`／再読み込み後 `light`**。 |
| **3. キーボード・スコープ** | Tab／矢印キーで「外観」を操作し、同一 origin 内でワークスペース（`cwd`）やプロファイルを切り替える | 選択状態（`:checked`）・フォーカス（`:focus-visible`）が視認でき、キーボードのみで `dark` / `light` を切替可能。同一 `http://127.0.0.1:<port>` 内ではワークスペース／プロファイルをまたいでテーマが共通。ポート変更で origin が変わると引き継がれない。 |

### 範囲 / 対象外
- **範囲**: `REQ-01`〜`REQ-04`（`[D-001]`〜`[D-004]`）、`packages/agent_workbench/web/` 既存 10 ファイルのみの改修、`mise run web:embed` による `kanban_ui_assets.dart` 再生成、既存 UI テスト維持＋テーマ契約テスト追加、Headless Edge CDP `E2` 自律観測、`README.md` / `README.en.md` / `docs/ref_app.md` / `docs/feature.md` 更新、`mise run web:check` / `mise run check` 合格。
- **対象外（後続移管／明示除外）**: OS テーマ追従（`prefers-color-scheme`）、トップバー常設テーマボタン、サーバー側テーマ永続化／API 追加、新規 Web ファイル追加、既存 GUI 更新のやり直し、Dart サーバー・`agent_wire`・52 HTTP routes・14 パッケージ依存境界の変更。

---

## 2. REQ 一覧表と検証範囲

| ID | 要求・根拠 | 対象設計ID | 状態 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- | --- | --- |
| REQ-01 | **テーマトークンと視認性**: 現行 `:root` のダークトークン文字列を維持し、`html[data-theme="light"]` の上書きを追加。両テーマに `color-scheme` を宣言。`:root` 外の直書き色（起票時点で 23 affected lines）を監査し、影・`::backdrop`・warn/danger 枠・hover 色などテーマ依存分をトークン化。通常文字 4.5:1 以上、操作部品・フォーカス表示 3:1 以上を両テーマで確保し、対象と測定値を残す。根拠: ユーザー依頼／確定方針 REQ-01 | [D-001] | 今回実装 | 1. `styles.css:1-23` の `:root` ダーク 22 トークン文字列が不変で、`color-scheme: dark;` が追加されている。<br>2. `html[data-theme="light"]` に `color-scheme: light;` とライト用トークン上書きが定義され、`:root` 外の直書き色 23 行（§3 `[D-001]` 実測一覧）が監査・トークン化されている。<br>3. 両テーマで **通常文字および 12px ボタンラベル 4.5:1 以上**、**部品の境界・選択表示・フォーカスと隣接面 3:1 以上**の対象・色ペア・実測値が receipt に記録されている（[D-001] 5. の A/B 分類に従う）。 | CSS 契約テスト＋`sys_read_lines` 実ソース照合＋Headless Edge `getComputedStyle`／コントラスト実測 / E1, E2, E3 |
| REQ-02 | **切替 UI と即時適用**: `dark` / `light` の 2 値、既定 `dark`。既存 `#settings-dialog` の「実行・承認」（`runtime` / `#spanel-runtime`）パネル末尾に「外観」切替を置き、既存 4 設定タブとトップバー `44px` 構成を増やさない。既存「保存」操作とは無関係に即時反映し、利用者向けには「設定 → 実行・承認 → 外観」と案内。キーボード操作・選択状態・フォーカスが分かる。絵文字と `xmlns=` は使わない。`<head>` の極小インライン初期化で FOUC を防ぐ（CSP は `'unsafe-inline'` を許可）。根拠: 確定方針 REQ-02 | [D-002] | 今回実装 | 1. `#spanel-runtime` 末尾（`#btn-save-runtime-limits` の後）に「外観」2 値切替があり、`VALID_SETTINGS_TABS` 4 タブ・トップバー `44px`・3 ペインヘッダー `40px` は不変。<br>2. 切替は `#btn-save-runtime-limits` の API 呼び出しを伴わず即時 `<html data-theme>` を更新し、利用者向け文書は「設定 → 実行・承認 → 外観」と案内する。<br>3. キーボード（Tab／矢印）操作・`:checked` 選択状態・`:focus-visible` が確認でき、絵文字・`xmlns=` が 0 件。`<head>` 初期化により初回描画から保存テーマが適用され FOUC がない。 | DOM／イベント契約テスト＋Headless Edge キーボード・フォーカス・FOUC 観測＋`sys_jj_diff` / E1, E2, E3 |
| REQ-03 | **保存と失敗時振る舞い**: `localStorage` の読み取り・書き込みをそれぞれ `try/catch` で保護する。**書き込みに失敗しても、その場のメモリ上切替は有効**。再読み込み時は「読み取れる有効な保存値（`dark` / `light`）があればその値、未保存・不正値・読取不可なら `dark`」を適用する。したがって、以前の `light` が残ったまま `dark` への書き込みだけが失敗した場合は、**その場は `dark`、再読み込み後は以前の `light`** となる。plan でキー名を確定し、同一 origin ではワークスペース／プロファイル切替をまたいでテーマが共通であること、ポート変更で origin が変わると引き継がれないことを文書化。サーバー側永続化は対象外。根拠: 確定方針 REQ-03 | [D-003] | 今回実装 | 1. キー `tsuka_kanban_theme`・有効値 `dark` / `light` が `<head>` 初期化と切替モジュールで一致し、読取／書込が各 `try/catch` で保護されている。<br>2. 有効値の再読み込み保持、未保存・不正値・読取不可時の既定 `dark`、書込失敗時その場有効が成立する。<br>3. 既存 `light` 保存＋`dark` 書込のみ失敗の CDP 再現で **その場 `dark`／再読み込み後 `light`**、読取不可再現で既定 `dark` を確認。<br>4. 同一 origin 共通・ポート変更非継承・サーバー保存対象外が文書化されている。 | 保存ロジック契約テスト＋`env_manifest.md` §4 の CDP 2 ケース分離再現＋実ソース照合 / E1, E2, E3 |
| REQ-04 | **資産契約・回帰・文書**: `web/` 10 ファイル・JS 8 本固定を維持し、新規 Web ファイルは作らず既存 `03_pane_left_and_header.js`・`08_ws_and_init.js`（状態が必要なら `01_state_and_api.js`）へ収める。`innerHTML` 系・インライン `on*=`・`https?://`・`xmlns=`・装飾絵文字・`linear-gradient` 等の既存禁止契約を維持。`kanban_ui_assets.dart` は `mise run web:embed` でのみ再生成し、`dart format` の対象から除外する（format は手編集した Dart テストファイル限定）。既存 UI テストと 52 HTTP routes を維持し、`mise run web:check` / `mise run check` を実施。標準ビルドは `mise run build:kanban` だが稼働中 `build/acp_kanban_app.exe` を無断停止せず、ロック時は代替ビルドまたは未実施理由を `evidenceStatus` に記録。4 文書を更新。OS 追従・トップバー常設ボタン・サーバー保存は後続対象外。根拠: 確定方針 REQ-04 | [D-004] | 今回実装 | 1. `web/` 10 ファイル・JS 8 本固定、禁止文字列／装飾絵文字 0 件、52 routes・Pure-Wire 境界・既存 UI テスト無退行。<br>2. `kanban_ui_assets.dart` が `mise run web:embed` 生成物として `web/` と一致し、`dart format` 未適用（手編集 Dart テストのみ format 対象）。<br>3. `mise run web:check` / `mise run check` pass。ビルドは標準 `mise run build:kanban` または §4 許可の代替出力先で確認し、稼働中 exe を無断停止しない（不能時は未実施理由を `evidenceStatus` に記録）。<br>4. `README.md`, `README.en.md`, `docs/ref_app.md`, `docs/feature.md` が新機能と制約へ同期。 | `mise run web:check` / `mise run check`・52 routes テスト・`sys_jj_diff`・文書照合 / E1, E2, E3 |

**検証範囲の分離**: `E1`＝自動テスト／`mise` タスク、`E2`＝Headless Edge CDP `1440x900` 実ブラウザ自律観測、`E3`＝実ソース・生成物・差分範囲の独立確認。`E1` と `E2` の結果は receipt／受け入れ判定で必ず分けて記載する。未実行・未検証は伏せず `evidenceStatus` に理由を明記する。

---

## 3. 設計（安定 ID `D-001`〜`D-004`）

### [VERIFIED: 基準コミット `8fe00d8b6c15008f7867101f0b123bbc6ff6c816` 実ソース]
- `packages/agent_workbench/web/styles.css:1-23`: `:root` に 22 行のダークトークン（`--bg: #09090b;` 〜 `--danger-soft: rgba(220, 38, 38, 0.16);`）。既存 `kanban_gui_overhaul_ui_test.dart:212-223` は **9 文字列の存在確認のみ**であり、`:root` 内 22 件全体の固定テストではないため、WP-1 が E1（新規契約テストで 22 件全体の字面を検証）＋E3（`sys_read_lines` で `:root` 22 行の不変を照合）で担保する。
- `packages/agent_workbench/web/styles.css:91-100`: フォーム枠 `border: 1px solid var(--border);`（`#27272a`）と面 `background: var(--surface-2);`（`#18181c`）のコントラストは約 `1.2:1` であり、ダーク側でも操作部品の視覚境界／フォーカス表示の検証が必要（[D-001] 4. の用途別トークン方針を参照）。
- `packages/agent_workbench/web/styles.css` の `:root` 外直書き色 **23 行**（実測行番号）: `176, 181, 182, 183, 211, 219, 224, 225, 226, 231, 236, 370, 383, 440, 480, 1349, 1398, 1505, 1704, 1708, 2079, 2088, 2342`。内訳は `button.primary` / `button.danger` の白文字・hover 色（`#ffffff`, `#1d4ed8`, `#b91c1c`）、danger/warn 枠・hover（`rgba(220, 38, 38, 0.35)`, `rgba(217, 119, 6, 0.4/0.24/0.25/0.45)`）、`#perm-count-badge` 白文字、影（`rgba(0, 0, 0, 0.45/0.55/0.6)`）、`dialog.wb-dialog::backdrop`（`:2088` `rgba(0, 0, 0, 0.65)`）。
- `packages/agent_workbench/web/index.html:1-11`: `<head>` に `<meta name="csrf-token" content="__CSRF_TOKEN__" />` と `<style>/*__INLINE_CSS__*/</style>`。`:345` `#settings-dialog`、`:354-358` 4 設定タブ、`:408-443` `#spanel-runtime`（`:441` `#btn-save-runtime-limits` が末尾の既存「保存」操作）。
- `packages/agent_workbench/lib/src/kanban_csrf.dart:39-45`: `Content-Security-Policy` は `script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline';` を許可済み（`<head>` 極小インライン初期化が CSP 適合）。
- `packages/agent_workbench/web/js/03_pane_left_and_header.js:4` `VALID_SETTINGS_TABS = ['workspace','runtime','profiles','system']`、`:260-325` `openSettingsDialog`、`:330-370` `saveRuntimeLimitsDialog`（`/api/settings/runtime` のみ）。
- `packages/agent_workbench/web/js/08_ws_and_init.js:299` `bindWorkbenchEvents`、`:314-390` 設定ダイアログ導線、`:873-875` `bindWorkbenchEvents(); connectWs(); refresh();`。`01_state_and_api.js:1-35` に `state` と `activeSettingsTab`。
- `packages/agent_workbench/tool/embed_web_assets.dart:7-17` `expectedWebJsFiles` 8 本固定、`:60-80` `/*__INLINE_CSS__*/` / `/*__INLINE_JS__*/` 各 1 個検証、生成ファイル先頭は `// GENERATED CODE - DO NOT MODIFY BY HAND.`。`mise.toml:20-31` `web:embed` / `web:check`、`:69-79` `build:kanban`、`:90-94` `check`。
- `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart:42,50`: `52 routes (10 GET + 42 POST)`。`kanban_gui_overhaul_ui_test.dart:200-207`: `linear-gradient` 等禁止。

### [UNVERIFIED: 契約標本（`theme-wp1-20261231` 実装・テスト時に実測検証）]
- ライト用トークン値、コントラスト実測値、CDP 保存失敗 2 ケースの実測出力、代替ビルド要否は実装・検証時に確定し receipt へ記録する（計画時点の設計意図を「実測済み」と扱わない）。

---

### D-001: テーマトークンと視認性（REQ-01）
- **対象**: `packages/agent_workbench/web/styles.css`
- **設計**:
  1. `:root` の 22 ダークトークン文字列を **1 文字も変更せず維持**し、`:root` 内に `color-scheme: dark;` を追加する（既存 `kanban_gui_overhaul_ui_test.dart` のトークン厳密検証を維持）。
  2. 直後に `html[data-theme="light"] { color-scheme: light; ... }` を追加し、無彩色ライト用に `--bg`, `--surface`, `--surface-2`, `--surface-3`, `--surface-hover`, `--border`, `--border-strong`, `--text`, `--text-sub`, `--muted` と 4 意味用途の `--accent*`, `--ok*`, `--warn*`, `--danger*` を上書きする。ライトでは `--surface-hover` を暗い半透明（`rgba(0, 0, 0, 0.045)` 等）へ反転し、`--text` / `--text-sub` / `--muted` は白背景に対して十分なコントラストを確保する。
  3. `:root` 外の直書き色 23 行を監査し、テーマ依存分を新規トークンへ置換する: `--on-accent` / `--on-danger` / `--on-warn`（ソリッドボタン・バッジ文字）、`--accent-hover`, `--danger-hover`, `--danger-border`, `--warn-border`, `--warn-hover`, `--shadow-sm` / `--shadow-md` / `--shadow-lg`（影）、`--backdrop`（`dialog.wb-dialog::backdrop`）。テーマ非依存の純黒影を残す場合も対象行・理由を監査表に明記する。
  4. **ダーク側の視覚境界／フォーカスと用途別トークン**: `styles.css:91-100` のフォーム枠 `#27272a` と面 `#18181c` は約 `1.2:1` で、`:root` の既存 22 宣言を変えずに閾値を満たす必要がある。`:root` へ用途別トークン（例: `--control-border`, `--focus-ring`）を**追加**し、`html[data-theme="light"]` にもライト用値を定義して、フォーム枠（`select`, `input`, `textarea`, `button`）と `:focus-visible` 枠へ適用する。これにより既存 `:root` ダーク字面を保持したまま、操作部品の境界／フォーカス表示を両テーマで ≥ 3:1 に確保する。
  5. **コントラスト判定の切り分け（両テーマで判定）**: `styles.css:91-100` の共通フォントは **`12px`（通常サイズ）** であり、通常サイズのボタンラベルと背景は **4.5:1 以上**を要する。以下の 2 類を厳密に分けて Headless Edge `getComputedStyle` で実測し、**色ペアごとの実測値と適用閾値**を receipt に記録する。
     - **A. テキスト／ラベル → 4.5:1 以上**: 通常文字（`--text` / `--text-sub` / `--muted` vs `--bg` / `--surface` / `--surface-2`、対象 `body`, `.muted-text`, `.pane-title`, `.msg-body`, `.md-body`, `.dialog-error`, `.settings-nav-btn`, `.meta-pill`）に加え、**通常サイズ 12px の操作部品ラベル**（`button.primary`, `button.danger`, `button.warn-pill`, `button`, `input`, `select` の文字色 vs 背景色＝`--on-accent` / `--on-danger` / `--on-warn` / `--text` vs 各背景）。ボタンラベルを「操作部品 3:1」側に分類して合格させない。
     - **B. 部品の識別に必要な非テキスト表示 → 3:1 以上**: 操作部品の境界・選択表示・フォーカスと隣接面（`--control-border` vs `--surface-2` / `--bg`、`input` / `select` / `textarea` / `button` の枠色 vs 面、`:checked` ラジオの選択表示 vs 未選択面、`--focus-ring` vs `--surface-2` / `--bg`、`accent-color`）。
- **失敗時（保証可能な条件と検証方法）**: CSS カスタムプロパティは算出時無効（invalid at computed-value time）になると `var()` 利用側が `unset` 相当へフォールバックするため、**「ライト用トークンが不正でも `:root` ダークが自動で有効」とは保証しない**。保証するのは次の 2 点とする: ①`<head>` 初期化と `readStoredTheme()` の有効値ゲート（`'dark'` / `'light'` のみ受理）により、`data-theme` は常に `dark` または `light` のいずれかへ設定され、不正保存値は `dark` を選ぶため不正値がライト上書きを起動しない、②`:root` の 22 ダーク宣言は不変で `data-theme="dark"` の描画は検証済みダークパレットに固定される。ライト用トークン自体の妥当性は E1（CSS 契約テストで全宣言の構文・必須トークン定義を検証）＋E2（両テーマの主要要素 `getComputedStyle` が `initial` / `unset` や意図しない透明・同色になっていないことを実測）で担保する。

### D-002: 切替 UI と即時適用・FOUC 防止（REQ-02）
- **対象**: `packages/agent_workbench/web/index.html`, `styles.css`, `js/03_pane_left_and_header.js`, `js/08_ws_and_init.js`（必要なら `01_state_and_api.js`）
- **値と既定**: `dark` / `light` の 2 値、既定 `dark`。`VALID_SETTINGS_TABS` は 4 タブ固定、トップバー `44px`・3 ペインヘッダー `40px` 不変。
- **UI 配置**: `index.html` の `#spanel-runtime` 末尾（`:441` `#btn-save-runtime-limits` を含む `.card-actions.dialog-footer` の後）に、見出し「外観」と 2 値のネイティブ `<input type="radio" name="theme-choice" value="dark"|"light">`（ラベル「ダーク」「ライト」）を追加する。`.primary` を増やさず、既存「保存」操作（`#btn-save-runtime-limits` → `/api/settings/runtime`）とは完全に独立したイベントで即時 `<html data-theme>` を更新する。利用者向け案内は **「設定 → 実行・承認 → 外観」** に統一する。
- **アクセシビリティ**: ネイティブ radio により Tab／矢印キー操作・`:checked` 選択状態・`:focus-visible` フォーカス表示を確保し、`aria` ラベルを付与。絵文字・`xmlns=`・インライン `on*=` は使用しない。
- **FOUC 防止**: `index.html` `<head>` の `<meta name="csrf-token">` 直後・`<style>` 前に極小インライン `<script>` を置き、`try { const t = localStorage.getItem('tsuka_kanban_theme'); document.documentElement.setAttribute('data-theme', t === 'light' ? 'light' : 'dark'); } catch (_) { document.documentElement.setAttribute('data-theme', 'dark'); }` 相当の処理で描画前に適用する。`kanban_csrf.dart:39-45` の `'unsafe-inline'` 許可を前提とし、CSP ヘッダ変更は行わない。切替モジュール初期化時にも同一キー・同一有効値判定で `<html data-theme>` と radio の `:checked` を同期する。

### D-003: 保存と失敗時振る舞い（REQ-03）
- **キー／スコープ**: `localStorage` キー **`tsuka_kanban_theme`**、有効値 **`dark` / `light`** のみ。`<head>` 初期化と切替モジュールで同一定数・同一判定を共有する（acceptance が両者の一致を E3 で確認）。同一 origin（`http://127.0.0.1:<port>`）ではワークスペース（`cwd`）／プロファイル切替をまたいでテーマが共通。ポート変更で origin が変わると引き継がれない。サーバー側永続化は対象外。
- **読取**: `readStoredTheme()` は `try/catch` で `localStorage.getItem('tsuka_kanban_theme')` を読み、`'dark'` または `'light'` のときのみその値を返す。未保存・不正値・例外時は `null`（呼び出し側は `dark` を適用）。
- **書込**: `persistTheme(theme)` は `try/catch` で `localStorage.setItem('tsuka_kanban_theme', theme)` を試み、失敗を握りつぶして UI へ例外を伝播させない。**`setTheme(theme)` は保存成否に依存せず、まずメモリ上／DOM 上で `data-theme` と radio 選択状態を即時更新してから保存を試みる**。
- **再読み込み時の優先順位（D-003 と WP／acceptance 文面を統一）**: **「読み取れる有効な保存値（`dark` / `light`）があればその値、未保存・不正値・読取不可なら `dark`」**。したがって、以前の `light` が残ったまま `dark` への書き込みだけが失敗した場合は、**その場は `dark`、再読み込み後は以前の `light`** となる。読み取り自体ができない場合は既定 `dark`。この 2 ケースを `env_manifest.md` §4 の別々の CDP 手順で再現する。

### D-004: 資産契約・回帰・文書（REQ-04）
- **ファイル固定**: `web/` 10 ファイル（`index.html`, `styles.css`, `js/01`〜`08`）・JS 8 本を維持し、新規 Web ファイルは作らない。実装は既存 `03_pane_left_and_header.js`・`08_ws_and_init.js`（状態が必要なら `01_state_and_api.js`）へ収める。
- **禁止契約維持**: `innerHTML` 系（`innerHTML`, `outerHTML`, `insertAdjacentHTML`, `document.write`, **`DOMParser`** — 既存 `kanban_workbench_ui_test.dart:116,120,1025` / `kanban_improvement_ui_test.dart:47` / `kanban_mainline_integration_bridge_and_ui_test.dart:223` の検証対象）、インライン `on*=`、`https?://`、`xmlns=`、装飾絵文字、`linear-gradient` を 0 件維持。Dart サーバー・API・52 routes・`agent_wire`・Pure-Wire 境界・`pubspec.yaml`・`mise.toml` は無変更。
- **生成物と format**: `packages/agent_workbench/lib/src/kanban_ui_assets.dart` は `mise run web:embed` でのみ再生成し手編集しない。**`dart format` の対象から除外し、format は手編集した Dart テストファイル限定**とする（`mise exec -- dart format --output=none --set-exit-if-changed <手編集テスト>`）。`mise run web:check` で `web/` ソースとの一致を検証。
- **ビルドと cleanup**: 標準ビルドは `mise run build:kanban`。**稼働中 `build/acp_kanban_app.exe` を無断停止しない**。ロック時は `env_manifest.md` §4 の `.planworks/` 等一時出力先への代替ビルドで確認し、代替も不能なら未実施理由と残リスクを `evidenceStatus` に記録して reviewer／acceptance 判定へ委ねる。一時スクリプト・キャプチャ・代替バイナリは `.planworks/` に隔離し、receipt 記録後に cleanup（残存 0 件）。`build/` 成果物はコミットしない。
- **現行文書**: `README.md`, `README.en.md`, `docs/ref_app.md`（`:78` 「実行・承認」節に「外観」と導線・origin スコープを追記）, `docs/feature.md`（`:168` 3 ペイン統合設定ダイアログ記述へテーマ切替を追記）を更新。OS 追従・トップバー常設ボタン・サーバー保存は明記して対象外とする。

---

## 4. WP 表（`dependsOnCardIds` 実行ゲート・自己確認・証跡・cleanup）

> **実行ゲート**: `parentTaskId` は VCS 系譜であり実行ゲートではない。依存順は **`dependsOnCardIds`** で制御し、先行カードが「`done` かつ本流統合済み（`acceptance` は `PlanStatusMainlineFinalizer` 完了まで）」になった瞬間にランタイムが後続 `backlog` を自動 `ready` 昇格＋最新本流 `rebase` 追従で起動する。3 枚とも `autoStart: false` で起票済み、全員の内容・依存確認後に `plan` のみ `ready` へ遷移する。

| 実行順 | WP / Kind | 対応 REQ / 設計 ID | Card ID / `dependsOnCardIds` | 担当 / レビュー | 変更対象パス | 自己確認コマンド（`mise` 経由） | 完了条件・証跡 / 文書 / ビルド・cleanup |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | plan | REQ-01〜04 / [D-001]〜[D-004] | `theme-plan-20261231` / `[]` | `miyu` / `ququi` | `docs/plan_20261231_kanban_theme_toggle/{plan.md,env_manifest.md,90_status.md}`, `docs/plan_index.md` | `sys_read_lines`・`sys_jj_status`・`sys_jj_diff`（製品コード編集 0） | `state: ready`・未決 0・`RV-xxx` 記録→`review`→`ququi` 承認 `done`→自動本流統合 |
| 1 | WP-1 | REQ-01〜04 / [D-001]〜[D-004] | `theme-wp1-20261231` / `["theme-plan-20261231"]` | `chato` / `tillhi` | `packages/agent_workbench/web/` 既存 10 ファイル、`packages/agent_workbench/test/`（既存維持＋テーマ契約テスト）、`kanban_ui_assets.dart`（`web:embed` のみ）、`README.md`, `README.en.md`, `docs/ref_app.md`, `docs/feature.md`、`progress/theme-wp1-20261231.md` | **先頭 WP 必須の E3 実読**: ブラウザ DOM/CSS/`localStorage` のライフサイクル・更新規約を実ソース（`index.html`, `styles.css`, `kanban_csrf.dart`, `03`/`08` JS, `embed_web_assets.dart`）で実読し、標準ビルド導線 `mise run build:kanban` と生成物の VCS 除外／cleanup 方針を receipt へ記録。<br>**E1**: `mise exec -- dart test <対象テスト>`、`mise run web:embed` → `mise run web:check` → `mise run check`、`mise exec -- dart analyze <変更Dartファイル>`、`mise exec -- dart format --output=none --set-exit-if-changed <手編集Dartテストのみ>`（生成物 `kanban_ui_assets.dart` は format 除外）。**`:root` 内 22 ダーク宣言すべての字面不変を新規契約テストで検証**（既存 `kanban_gui_overhaul_ui_test.dart:212-223` は 9 文字列の存在確認のみ）。<br>**E2**: **`env_manifest.md` §4 の隔離起動導線に従う**——稼働中 exe を流用せず、レビュー対象資産を含む標準／代替バイナリを `--port <e2Port> --no-open-browser --bot-home <隔離BotHome> --cwd <隔離cwd> --daemon <E2用daemon> --permission-policy interactive` で起動（別ループバックポート＋隔離ブラウザプロファイル＋隔離データ／fixture、ブラウザプロファイルのみで Bot Home／ワークスペースを隔離しない）、Headless Edge CDP `1440x900` で両テーマ主要画面・設定／警告／承認ダイアログ・トースト・Markdown コード／表・再読み込み・キーボード／フォーカス／選択状態・FOUC・コントラスト（[D-001] 5. の A: ラベル ≥ 4.5:1／B: 境界・選択・フォーカス ≥ 3:1）実測＋§4 の保存失敗 2 ケース分離再現を実施（自動テスト結果と実ブラウザ結果を分けて記録）。**実行・承認・後始末の範囲**: 起動・停止は WP 自身が起動した E2 用アプリ／daemon のみ（既存稼働 exe／daemon は一切触らない）、承認は隔離データ内の無害なローカル操作のみ（破壊・外部通信は却下）、後始末は隔離 Bot Home／cwd／ブラウザプロファイル・一時 CDP スクリプト／キャプチャ／代替バイナリの `.planworks/` 削除と結果の receipt 転記。<br>**E3**: `sys_read_lines` で実装・生成物一致・10 ファイル／JS 8 本・禁止契約（`DOMParser` 含む）・52 routes・`:root` 22 行不変・`<head>` 初期化と切替モジュールのキー／有効値判定一致を確認し、`sys_jj_diff` が非 empty かつ範囲外変更 0 件を確認。 | receipt 9 項目（不変 `changeId` 一次キー、E1/E2/E3 と未実行理由、changedFiles、依存元 `theme-plan-20261231`、cleanup、残件）を `progress/theme-wp1-20261231.md` へ保存→`review`→`tillhi` 承認 `done`→自動本流統合。**共有計画文書（`plan.md` / `env_manifest.md` / `90_status.md` / `plan_index.md`）編集禁止**。ビルドは標準 `mise run build:kanban`、稼働中 exe 無断停止禁止、ロック時は §4 代替ビルドまたは未実施理由を `evidenceStatus` に記録。`.planworks/` 一時物は結果転記後 cleanup、`build/` はコミットしない。 |
| 2 | ACC | 全 REQ / 全設計 | `theme-acc-20261231` / `["theme-wp1-20261231"]` | `kurumi` / `default` | `90_status.md`, `env_manifest.md`（§2・§3・§5・§6）, `docs/plan_index.md`（`state: accepting` まで） | 独立 `E1`／`E2`／`E3` 再検証（実装者ログ流用禁止、自動テストと実ブラウザ結果分離） | `changeId`⇄確定 `commitId` 照合、全 REQ `pass`（または承認済み `EX`）→`90_status.md` を `state: accepting`（統合状態=`待ち`・対象 `changeId` リスト）・`plan_index.md` を `state: accepting` / `completed: —` で `review`→`default` 承認 `done`→`PlanStatusMainlineFinalizer` が本流で `state: done` 自動確定。**カード内で `state: done`／完了日付を手動確定しない**。 |

---

## 5. Notes / Review（`RV-xxx` 所見と対応／見送り理由・Amend 履歴）

### 確定方針の出典と未決ゼロ確認
- ユーザー依頼・グループチャット確定方針（Light／基準 commit `8fe00d8b6c15008f7867101f0b123bbc6ff6c816`／3 カード一括 `autoStart: false` 起票）を `REQ-01`〜`REQ-04`・`D-001`〜`D-004` へ 1 対 1 反映。**未決 B・`未確定` REQ は 0 件**。
- 受け入れ時の人間確認ゲートは **新設しない**（既定・自律完結）。コマンド承認（`sys_request_approval`）とは別扱い。

### ququi の独立所見（本カードのレビューコメントを転記）と対応／見送り理由
> 出典: `theme-plan-20261231` 独立計画レビュー（Attempt 1/3、`r1` / `4a4c7e06783c`、reviewer `ququi`）。以下 6 観点の所見を転記し、各々の対応／見送り理由を記録する。

| ID | 判定 | ququi の独立所見（転記） | 対応／見送り理由（反映先） |
| --- | --- | --- | --- |
| RV-001 | **要修正・AC2** | REQ/D 4 組の対応、配置・保存からの独立・`<head>` の位置は確認。D-001 の「不正値でも `:root` ダークが有効」は CSS カスタムプロパティの算出時無効で保証されないので、保証可能な条件と検証方法へ修正。既存ダーク字面を保持する一方、`styles.css:91-100` のフォーム枠 `#27272a` と面 `#18181c` は約 1.2:1。ダークでも必要な視覚境界／フォーカスを検証し、既存宣言を変えずに用途別トークン等で閾値を満たす方針と測定の色ペアを追記。 | **全件反映**: D-001「失敗時」を「有効値ゲート（`<head>`＋`readStoredTheme`）で `data-theme` は `dark`/`light` のみ＋`:root` 22 宣言不変＋E1 構文／E2 `getComputedStyle` でライトトークン妥当性を担保」へ訂正（CSS 算出時無効による自動フォールバックの誤記を削除）。D-001 4.・5. へ `styles.css:91-100` の 1.2:1 実測、用途別トークン（`--control-border`, `--focus-ring`）追加で既存 `:root` 宣言を変えずに ≥ 3:1 を満たす方針、および測定色ペア一覧を追記。§2 REQ-01 の確認方法にも E2 色ペア実測を連動。 |
| RV-002 | **期待値適合** | D-003、実 WP、acceptance の有効値優先・既定 `dark`、書込のみ失敗時のその場 `dark`／再読込 `light` は一致。期待値は変更不要。CDP 手順は RV-005 を修正。 | **期待値変更なし・見送り**: D-003／REQ-03／WP／acceptance の文面は確定どおり維持。CDP 手順の修正は RV-005 対応へ集約。 |
| RV-003 | **根拠修正・AC2/4** | Web 10・JS 8、直書き色 23 行、CSP 許可と生成契約をソースで確認。既存パレットテスト（`kanban_gui_overhaul_ui_test.dart:212-223`）は 9 文字列の存在確認で、`:root` 内 22 件全体の固定テストではない。Notes の説明を訂正し、WP で 22 件の `:root` 内不変を E1/E3 で検証することを明記。禁止契約には既存テスト対象の `DOMParser` も明示。 | **全件反映**: `[VERIFIED]` 枠の記述を「9 文字列の存在確認のみ」へ訂正し、WP-1 の E1（新規契約テストで 22 件全体の字面検証）＋E3（`sys_read_lines` で 22 行不変照合）を明記。D-004 禁止契約へ `DOMParser`（`kanban_workbench_ui_test.dart:116,120,1025` 等）を明示追加。 |
| RV-004 | **依存適合／E2 導線補足・AC4/5** | 実ボードで plan→WP→ACC、担当/レビュー、同一対象、`parentTaskId=null`、後続 2 枚 backlog を確認。先頭 WP の E3/標準ビルド/format 除外/receipt/cleanup は記載済み。E2 は稼働中の既存 exe を流用せず、レビュー対象資産を含むビルド（代替を含む）を別のループバックポートと隔離ブラウザプロファイルで起動・照合する導線を §4 に具体化し、実行・承認・後始末の範囲を明記。`plan.md` のホスト絶対パスは `/workspace` に置換。 | **全件反映**: §4 WP-1 の E2 へ「稼働中 exe 流用禁止／レビュー対象資産を含むビルドを別ループバックポート＋隔離ブラウザプロファイル（`--user-data-dir=.planworks/edge_profile_<cardId>`）で起動」「実行・承認・後始末の範囲（自起動プロセスのみ停止、既存 exe 不接触、`.planworks/` cleanup）」を追記。先頭の対象リポジトリ表記を `/workspace` へ置換。依存ゲート・先頭 WP 記載は適合のため変更なし。 |
| RV-005 | **要修正・AC5** | `env_manifest.md` §4 ケース①で `Page.addScriptToEvaluateOnNewDocument` を選ぶ場合、登録だけでは表示中のページに効かない。登録→再読込して `light` と注入の有効性を確認→`dark` 選択→注入解除→再読込 `light` の順（または現ページで `Runtime.evaluate` して解除）を明記。ケース②は読み取り不能の独立再現とし、`getItem` のみを例外化する場合は書込失敗の証拠としない。`mise` 自動許可は `docs/reference.md` の設定例だけでは確認できないので条件付きとし、実行不可なら承認または未実施を記録。exe 無断停止禁止・代替ビルド/未実施記録・生成物 format 除外は保持。 | **全件反映**: `env_manifest.md` §4 ケース①を「登録→再読込で `light` と注入有効性を確認→`dark` 選択→注入解除（または `Runtime.evaluate`）→再読込で `light`」の順序へ修正。ケース②を「読み取り不能の独立再現」として `getItem` 例外化（書込失敗の証拠に流用しない）と `localStorage` 無効化（読取＋書込とも不能）を分離。`mise` 自動許可を「`.agent_os/exec_policy.json` 実効設定に依存する条件付き」へ修正し、実行不可時は `sys_request_approval` または未実施記録へ。exe 無断停止禁止・代替ビルド／未実施記録・生成物 format 除外は維持。 |
| RV-006 | **適合** | `jj` で親 `8fe00d8b6c15008f7867101f0b123bbc6ff6c816` と起票時 `@` `nysqltootvrz` の空を確認。計画文書のみ 4 ファイル、`.planworks/` なし。`90_status` の `ready`・全 REQ `todo`/`unverified`・REQ 上限 3/RP 上限 2・進捗ポインタ・統合 6 欄と索引 `ready`/`—` を確認、初期化の変更不要。レビューでファイル編集・製品テストやビルドは行っていない。 | **見送り（変更不要）**: 初期化・索引・差分範囲は適合確認済みのため現状維持。本再提出でも差分は計画文書 4 ファイルのみ、`.planworks/` 残存 0 件を維持する。 |

### ququi 再レビュー所見（Attempt 2/3、`r1` / `2ea18fc7bc47`）と対応／見送り理由
> 出典: `theme-plan-20261231` 独立計画再レビュー（Attempt 2/3、reviewer `ququi`）。前回 6 観点の転記・CSS 自動フォールバック誤記修正・ダーク側用途別トークン・22 宣言の E1/E3・ケース①順序・承認条件付き化は反映確認済み。以下 3 残件へ対応した。

| ID | 判定 | ququi の再レビュー所見（転記） | 対応／見送り理由（反映先） |
| --- | --- | --- | --- |
| RV-001 続 | **要修正・AC2** | D-001 5. が `primary`/`danger`/`warn-pill` の「文字色 vs 背景色」を「操作部品」側の測定に分類しており、通常サイズのボタンラベルが 3:1 で合格し得る。通常サイズのラベルと背景は 4.5:1、部品の識別に必要な境界・選択表示・フォーカスと隣接面は 3:1 と切り分け、両テーマで判定するよう明記。`styles.css:91-100` の共通フォントは 12px。あわせて `env_manifest.md` §3 に残った既存パレットテストの記述を「9 文字列の存在確認のみ」に同期。 | **全件反映**: D-001 5. を A（通常文字＋**12px ボタンラベル ≥ 4.5:1**、`--on-accent`/`--on-danger`/`--on-warn`/`--text` vs 各背景）と B（**部品の境界・選択表示・フォーカスと隣接面 ≥ 3:1**、`--control-border`/`:checked`/`--focus-ring`/`accent-color` vs 隣接面）へ厳密に分離し、`styles.css:91-100` の `12px` を明記。§2 REQ-01 AC 3 と `env_manifest.md` §4 のコントラスト記述も A/B 分類へ同期。`env_manifest.md` §3 の `kanban_gui_overhaul_ui_test.dart:212-223` を「**9 文字列の存在確認のみ**」へ訂正。 |
| RV-005 続 | **要修正・AC5** | `env_manifest.md` §4 ケース②-a/b も、注入前に同一試験 origin へ `light` を保存し、無注入の再読込で `light` を確認してから、次文書に注入→再読込→注入が当該メインフレームで発効したことと既定 `dark` を確認→登録解除、の順序を明記。現状は未保存時や現ページだけに注入して再読込で消えた場合にも `dark` が出て偽陽性になり得る。不正値・未保存の補足試験は注入解除後に分け、②-a は書込失敗の証拠にしない方針を維持。 | **全件反映**: ケース②-a/b の共通前段へ「同一試験 origin へ `light` 保存→無注入再読込で `light` 確認」を追加し、各々「`Page.addScriptToEvaluateOnNewDocument` 注入→再読込→**メインフレームでの注入発効**と既定 `dark` 確認→登録解除」の順序へ修正。不正値・未保存の補足試験は登録解除後に分離。②-a を書込失敗の証拠にしない方針は維持。 |
| RV-004 続 | **要修正・AC4/5** | 別ポートとブラウザプロファイルの記載までは確認済みだが、CLI は既定で通常ブラウザを開き、アプリ起動には daemon が要る（`kanban_cli_runner.dart:475-538`）。標準／代替バイナリ向けに `--port` と `--no-open-browser` を用いた起動導線、daemon の用意・選択（必要時 `--daemon`）、警告・承認を安全に観測する隔離検証用のデータ／fixture と後始末を §4 に明記。別ブラウザプロファイルだけで既存 Bot Home／ワークスペースの操作が隔離されるとは扱わない。 | **全件反映**: `env_manifest.md` §4 へ `kanban_cli_runner.dart:195-235` / `:475-538` と `SharedDaemonLauncher.resolve` を根拠に、`<e2AppBinary> --port <e2Port> --no-open-browser --bot-home <隔離BotHome> --cwd <隔離cwd> --daemon <E2用daemon> --permission-policy interactive` の起動導線を明記。daemon は E2 用に `mise run build:daemon` または `.planworks/` 代替で用意し明示 `--daemon` を推奨。**ブラウザプロファイルは `localStorage`／CSP のみ隔離し既存 Bot Home／ワークスペースは隔離しない**と明記し、`.planworks/` 配下の専用 Bot Home・cwd・fixture を必須化。警告／承認は隔離データ内の無害なローカル操作のみで観測し破壊・外部通信は却下、後始末は E2 用アプリ／daemon 停止と `.planworks/` 全削除まで具体化。`plan.md` §4 WP-1 の E2 も §4 導線へ参照統一。 |

### Amend 履歴
- `r1`（`2026-12-31`）: 初版作成（`theme-plan-20261231`）。
- `r1` 再提出（Attempt 1/3、`ququi` 独立レビュー `4a4c7e06783c` 反映）: `RV-001`・`RV-003`・`RV-004`・`RV-005` の要修正／補足を `plan.md` と `env_manifest.md` §4 へ反映し、`RV-002`・`RV-006` は期待値／初期化適合のため変更なし。`RP-xxx` 改訂なし（ゴール不変の計画文書修正）。
- `r1` 再提出（Attempt 2/3、`ququi` 再レビュー `2ea18fc7bc47` 反映）: コントラスト A/B 分類（12px ラベル 4.5:1／境界・選択・フォーカス 3:1）、`env_manifest.md` §3 の 9 文字列記述同期、ケース②-a/b の偽陽性排除順序、CLI `--port`／`--no-open-browser`／daemon／隔離データ fixture 導線を反映。基準親・起票時空 `@`・Web 10（JS 8）・テスト 19 ファイル・ボード依存・初期化・D-003/WP/ACC 期待値は変更なし。`RP-xxx` 改訂なし。
