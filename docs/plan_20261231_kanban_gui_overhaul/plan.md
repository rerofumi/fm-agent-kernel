# plan.md — `acp_kanban_app` GUI 一新（10のUI原則・ゼロレイアウトシフト・統合設定ダイアログ）

- **ステータス正本**: [90_status.md](90_status.md)
- **環境宣言**: `docs/plan_20261231_kanban_gui_overhaul/env_manifest.md`（`ready` 確定時に作成）
- **プロセス区分**: `Light`（新規依存・外部 HTTP/RPC API 追加・パッケージ境界変更を伴わない Web UI 仕様・レイアウト・設定導線の一新、`worklog: disabled`）
- **計画版**: `r2`（`r1` 独立計画レビュー `RV-001`〜`RV-006` 反映済み）
- **基準親コミット**: `0d1651b0`（change `kpvnrwko`）
- **対象リポジトリ**: `E:\programming\AI_generative\fm-agent-kernel`

---

## 1. 目的・代表操作と成功結果・範囲／対象外

### 目的
1. **「UIを直す10の原則」の全面適用**: `acp_kanban_app`（`packages/agent_workbench/web/` 全 10 ファイル）から装飾絵文字・`preset:spark`・AI 風の宣伝表現／英語混在ラベル・青紫ティール多色グラデーション・常時赤ベタ塗り削除ボタン・多重枠線（箱の中の箱）を一掃し、無彩色チャコール／スレート基調＋4 意味用途限定の有彩色、単一フォーマット＆`tabular-nums`、トップバー `44px`・3 ペインヘッダー `40px` 完全水平整列のプロ仕様デスクトップツール UI へ刷新する。
2. **ゼロ・レイアウトシフトの達成**: トースト通知・ツール実行承認リクエスト・チャット進行インジケータ・カンバン一括整理／エラー通知による縦方向の押し下げや折り返しを解消し、すべての動的イベント前後で 3 ペイン作業領域（`main#workbench-layout`、`#chat-stream`、`#chat-form`、`#kanban-lanes`）の座標・寸法シフトを厳密に `0px` に保つ。
3. **統合設定ダイアログへの一元集約と右ペイン実作業 4 タブ化**: トップバー・個別モーダル・右ペイン旧「プロファイル設定」タブに分散していた設定群を、左サイドナビ付き統合設定ダイアログ（`#settings-dialog`：`ワークスペース` / `実行・承認` / `プロファイル管理` / `システム制御`）へ 100% 移設・集約し、右ペインを日常の実作業 4 タブ（`カンバン` / `共有メモ` / `スキル・履歴` / `ログ・プロセス`）へ純化する。

### 代表操作と成功結果
| 操作シナリオ | 代表操作 | 成功結果 |
| --- | --- | --- |
| **1. 3ペイン整列・無彩色トーン・一覧走査** | `acp_kanban_app` を起動してブラウザで `http://127.0.0.1:<port>/` を開き、左ペイン・中央チャット・右ペイン 4 タブを切り替える | 無彩色ダーク基調でフルブリード `1px` 分割され、左・中央・右 3 ペインの `.pane-header` がすべて高さ `40px`・同一 Y 座標で一直線に揃う。装飾絵文字・`preset:spark` は 0 件で、既存 `preset:spark` データも 2 文字モノグラムへ安全にフォールバックする。各ビュー内の塗りつぶし主ボタン（`.primary`）は最大 1 個（トップバーは 0 個）、全一覧行・テーブル行にホバーハイライトが効き、数値は `tabular-nums`・数値列右揃えで整列する |
| **2. ゼロ・レイアウトシフト下での承認・対話・整理** | トースト発火、ツール実行承認リクエスト発生／応答、チャット中の無言 `tool_call`／サブプロセス実行、カンバン「一括整理」切替やエラー表示を行う | `#toast-bar` と承認リクエスト（`#permission-banner` / `#global-permissions`）は右下 `position: fixed` フローティングで表示され（トップバー `#btn-topbar-permissions` に件数バッジ表示）、`#chat-activity-bar` は常設高さ固定（`28px`）フッターとして待機／進行と現在モデルを表示する。全操作前後で作業ペインの押し下げ・折り返しシフトが `0px` である |
| **3. 5導線からの統合設定ダイアログ操作** | ①トップバー「設定」、②ワークスペース表示ピル、③チャットモデル表示、④左ペイン `+ 追加`／各 Bot 行「編集」、⑤Mode A 未接続案内ボタンをクリックする | いずれも左サイドナビ付き `#settings-dialog` の該当セクション（`workspace` / `runtime` / `profiles` / `system`）が直接開き、`cwd`/Bot Home 切替、1on1 モデル／推論強度／自動承認／ループ上限変更、プロファイル CRUD・`SOUL.md` 等編集、全体一時停止／再開／終了が既存 API 無退行で完結する |

### 範囲 / 対象外
- **範囲**: `REQ-01`〜`REQ-08`（`packages/agent_workbench/web/` 全 10 ファイル改修、`kanban_ui_assets.dart` 再埋め込み、既存 UI テスト 3 ファイル同期＋新規契約テスト追加＋既存 5 テスト互換維持、Headless Edge CDP 実ブラウザ `E2` 計測、`docs/ref_app.md`・`docs/feature.md` 同期、`mise run check` & `mise run build` 合格）。
- **対象外**:
  - バックエンド RPC / HTTP エンドポイントの新設・スキーマ変更（既存の `/api/*` および WebSocket イベント契約をそのまま使用する）。
  - 14 パッケージ構成や `pubspec.yaml` 依存関係の変更（Pure-Wire 境界を完全維持）。
  - Web UI 上の MCP 専用管理パネル・Decision 専用管理パネルの新設（既存 `docs/ref_app.md` 記載どおり対象外／後続移管を維持）。
  - ライトテーマ（白背景）切替機能の新設（利用者合意の無彩色ダーク基調に集中）。

---

## 2. 要求と受け入れ条件（REQ 一覧表）

| ID | 要求・根拠 | 対象設計ID | 状態 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- | --- | --- |
| REQ-01 | アバター純化（2文字モノグラム `LD/AR/CD/RV/TS/SC/DC` または実画像 `data:image/...`）と `preset:spark`・装飾絵文字の全面排除。根拠: 利用者合意④（原則①②） | [D-3301], [D-3309] | 今回実装 | 1. `ICON_PRESETS` が 7 種モノグラム（`LD, AR, CD, RV, TS, SC, DC`）のみとなり、`preset:spark` が存在しない。<br>2. 既存プロファイルに `preset:spark` や未知 `preset:*` が残っている場合、表示名または ID 先頭 2 文字の大文字モノグラムへ安全にフォールバックする。<br>3. `packages/agent_workbench/web/` 全 10 ファイルおよび `kanban_ui_assets.dart` に装飾絵文字・Dingbat コードポイントが **0 件** であり、ステータス表示は CSS ドットまたは `xmlns` なし単色線画 `<svg>`＋テキストで表現される。 | 自動契約テスト（`preset:spark`・絵文字正規表現 0 件＋フォールバック検証）＋Headless Edge 実ブラウザ DOM 確認 / E1, E2 |
| REQ-02 | 日時・数値・バイト単位・比率の単一フォーマット統一と `tabular-nums`・数値列右揃え。根拠: 利用者合意④（原則③⑩） | [D-3302], [D-3309] | 今回実装 | 1. 共通フォーマッタ `formatDateTime`（ローカル `YYYY-MM-DD HH:mm`）、`formatTime`（ローカル `HH:mm:ss`）、`formatNumber`（3桁カンマ整数）、`formatBytes`（`B` / `KB` / `MB` 統一、旧 `MiB`/`KiB`/`bytes` 混在解消）、`formatRatio`（`A / B` 統一）が定義され全画面へ適用される。<br>2. 全数値・時刻・カウンタ・PID・予算・バッジ件数に `font-variant-numeric: tabular-nums` が適用される。<br>3. 学習ジョブ表（`.growth-table`）の数値・残り時間列（未蒸留ターン・摩擦・残り時間）が `text-align: right` で右揃えされる。 | フォーマッタ契約テスト＋Headless Edge `getComputedStyle`（`tabular-nums`・`textAlign === 'right'`）実測 / E1, E2 |
| REQ-03 | 無彩色チャコール／スレート基調カラーパレットと 4 意味用途限定の有彩色・常時赤ベタ塗り削除ボタン廃止。根拠: 利用者合意③④（原則④） | [D-3303], [D-3309] | 今回実装 | 1. `:root` が青みを抜いた無彩色ダーク（チャコール／ジンク系）となり、`--purple*` / `--teal*` トークンおよびグループチャットの派手なグラデーション・発光枠線が廃止される。<br>2. 有彩色は 4 意味用途（青＝選択／主操作、緑＝正常／完了、黄・琥珀＝待機／一時停止／承認待ち、赤＝失敗／競合／削除最終確定）のみに限定される。<br>3. カンバンカードの個別「削除」（`.card-quick-delete`）や Done レーン「一斉削除」（`#btn-lane-clear-done`）等の常時赤ベタ塗りが廃止（無彩色ゴースト化）され、赤ベタ塗りは `#card-delete-dialog` の最終確定 `#btn-delete-confirm` のみに限定される。 | CSS トークン／グラデーション不在テスト＋Headless Edge 実ブラウザ計算スタイル検証 / E1, E2 |
| REQ-04 | プライマリボタン単一化（トップバー 0 個・各領域／各モーダル最大 1 個）・全一覧行ホバーハイライト・AI words／英語混在ラベル排除。根拠: 利用者合意④（原則⑤⑥⑦） | [D-3304], [D-3309] | 今回実装 | 1. `header.topbar` 内の塗りつぶしボタンが **0 個**、各ペインの表示中ビューあたり `.primary` が **最大 1 個**（中央チャット=`#chat-send-btn`、カンバン=`#btn-new-card`、共有メモ=`#btn-sb-save`、スキル・履歴=`#btn-reflect-now`、ログ・プロセス=0 個）、各 `<dialog>` あたり主塗りつぶしボタンが最大 1 個である。<br>2. 全一覧行・カード・テーブル行・フォルダブラウザ行・設定ナビ項目に統一 `:hover` ハイライトが定義される。<br>3. 合意済みの AI words／英語混在ラベル（`Integrated 3-Pane Workbench`, `要件を分析してタスク分解`, `内省パイプライン進行モニター`, `ガバナンス記録`, `統合イベントログ`, `保存して即時反映`, `Approve -> Done`, `Promote to Shared`, `Revert Growth`, `Reload Context`, `Pause All` 等）が簡潔な日本語ラベルへ統一される。 | UI ラベル・`:hover` 契約テスト＋Headless Edge 各ビュー／ダイアログ可視 `.primary` 個数実測 / E1, E2 |
| REQ-05 | フルブリード `1px` 分割・多重枠線削減・横幅スケール統一・3 ペインヘッダー高さ `40px` 完全一致。根拠: 利用者合意④（原則⑧⑨⑩） | [D-3305], [D-3309] | 今回実装 | 1. `main#workbench-layout` の外周 padding/gap と `.pane` 外枠角丸が廃止され、`1px` 境界線のみでフルブリード分割される。<br>2. `.lane` 外枠線（`Blocked` 二重枠含む）・`.badge` 枠線・「箱の中の箱」リスト枠が廃止され、背景明度差と `1px border-bottom` フラット行へ整理される。<br>3. フォーム／一覧タブ・設定本文の最大幅制約とダイアログ定型 2 段階幅（標準 `520px` / ワイド `840px`）が統一される。<br>4. トップバー高さ `44px` 固定、左・中央・右 3 ペインすべての `.pane-header` 高さが **`40px` 完全一致**（Y 座標差 `0px`）、さらに中央 `#single-chat-header` と右 `.kanban-toolbar` も高さ **`40px` 1 行固定**（下線 Y 座標 `124px` 一致）、コントロール高さ `28px` / `32px` と `4px`/`8px` グリッドに揃う。 | CSS レイアウト契約テスト＋Headless Edge `getBoundingClientRect()` による 3 ペインヘッダー＆サブバー `height === 40`・Y 座標一致・`1440x900` 非クリップ実測 / E1, E2 |
| REQ-06 | ゼロ・レイアウトシフト（右下固定最前面トースト・右下フローティング承認カード＋モーダル中デッドロック防止・1行固定バー・常設チャットステータス行・消去可能な非遮蔽バナー）。根拠: 利用者合意②・ゼロシフト要件 | [D-3306], [D-3309] | 今回実装 | 1. `#toast-bar`（`popover="manual"` によりモーダル `<dialog>` 開示中も `#top-layer` 最前面で視認可能）と承認リクエスト（`#permission-banner` / `#global-permissions`）が右下 `position: fixed` でフローティング配置され、トップバー `#btn-topbar-permissions` に保留件数バッジが表示される。`plan_squash` 実行時の事前モーダルクローズおよびモーダル開示中の「閉じて承認確認」導線により `showModal()` `inert` デッドロックが発生しない。<br>2. `header.topbar`、`.pane-header`、`#single-chat-header`、`.kanban-toolbar` が高さ固定＋`flex-wrap: nowrap`（ボタン `flex-shrink: 0`・可変テキスト `ellipsis`）となり折り返さない。<br>3. `#chat-activity-bar` が常設高さ固定（`28px`）ステータスフッターとなり、待機時も消滅せず現在モデルと待機状態を表示し、実行中は進捗を表示する。<br>4. `#kanban-error-banner` と `#shared-board-external-banner`（ツールバー非遮蔽の右下配置）が閉じるボタン付きオーバーレイとなり、トースト・承認追加／解消・チャット `tool_call` 発火／完了・長尺モデル名ペルソナ切替・カンバン一括整理切替・バナー表示前後で、`main#workbench-layout`・`#chat-stream`・`#chat-form`・`#kanban-lanes` の座標・寸法シフトが厳密に **`0px`** である。 | CSS `position: fixed` / `popover` / `nowrap` 契約テスト＋Headless Edge 全シナリオ前後 `getBoundingClientRect()` 差分 `0px`＆モーダル承認導線実測 / E1, E2 |
| REQ-07 | 左サイドナビ付き統合設定ダイアログ（4セクション）への集約・右ペイン実作業 4 タブ化・5 導線からの直接起動。根拠: 利用者合意① | [D-3307], [D-3309] | 今回実装 | 1. `#settings-dialog` が左サイドナビ 4 セクション（`workspace`, `runtime`, `profiles`, `system`）を持ち、既存のワークスペース切替・モデル／推論強度／自動承認／ループ上限・プロファイル CRUD／Markdown 編集・全体シグナル／終了機能が 100% 動作する。<br>2. 右ペインから旧 `#rtab-profiles` / `#rtab-panel-profiles` が除去され、実作業 **4 タブ**（`カンバン`, `共有メモ`, `スキル・履歴`, `ログ・プロセス`）のみとなる。<br>3. `openSettingsDialog(tabKey, options)` により 5 導線（トップバー設定ボタン、ワークスペース表示、チャットモデル表示、左ペイン `+ 追加`／各 Bot 編集ボタン、Mode A 未接続案内ボタン）から該当設定タブが直接開く。 | DOM/JS 契約テスト＋Headless Edge 全 5 導線クリック開閉・タブ切替・設定 API 呼び出し実測 / E1, E2 |
| REQ-08 | Pure-Wire・10 ファイル決定論バンドル・XSS/CSP 純粋性・既存機能無退行・UI テスト同期・`mise run check` & `build` 合格・current docs 同期。根拠: リポジトリ不変契約（`AGENTS.md`・`E3-4`・`E3-6`） | [D-3308] | 今回実装 | 1. `packages/agent_workbench` が `agent_wire` のみ依存を維持し、`web/` 全 10 ファイル構成（`index.html`, `styles.css`, `js/01..08` 同名）と `kanban_ui_assets.dart` が `mise run web:check` で完全一致する。<br>2. `https?://`, `xmlns=`, `innerHTML`, `outerHTML`, `insertAdjacentHTML`, `DOMParser`, インライン `on*=`, `URL.createObjectURL` が **0 件**。<br>3. 既存 WS イベントスコープ更新・キャッシュ短絡・`window.__fmWorkbenchHelpers`・全既存操作が無退行で動作し、UI テスト（既存 3 更新＋新規 1 追加＋既存 5 互換維持）を含む `mise run check` と `mise run build` がエラー・警告ゼロで完走する。<br>4. `docs/ref_app.md` と `docs/feature.md` が新 UI 構成（4 タブ＋統合設定ダイアログ・ゼロシフト・新ラベル）に同期している。 | `mise run web:embed`・`mise run check`・`mise run build` 実行＋`docs/ref_app.md`・`docs/feature.md` 差分照合 / E1, E3 |

---

## 3. 設計・変更方法

### 全体構造・優先順位規則・副作用と状態失効の境界（一元定義）

1. **変更箇所と維持箇所の境界**:
   - Dart サーバー／ブリッジ実装（`packages/agent_workbench/lib/src/server/*`, `bridge/*`, `kanban_server.dart`, `kanban_csrf.dart`, `kanban_cli_runner.dart`）および埋め込みツール（`tool/embed_web_assets.dart`）、他 13 パッケージの製品コードは **1 行も変更しない**。
   - 変更は `packages/agent_workbench/web/` 全 10 ファイル、再生成される `packages/agent_workbench/lib/src/kanban_ui_assets.dart`、UI テストファイル、および現行ドキュメント 2 ファイル（`docs/ref_app.md`, `docs/feature.md`）に閉じる。
2. **設定・モデル解決の勝敗規則（優先順位）**:
   - モデル解決優先順位はデーモン側の正本契約（カード `turn_override` > 1on1 `session_selected` > `persona_preferred_model` > `persona_fallback_model` > `cli_explicit_model` > `startup_fallback_model` > `default_model`）を単一の正とし、UI（`#spanel-runtime`・`#chat-activity-bar`・カード編集プレビュー）はサーバーから返却された解決結果と `resolvePredictedCardModels` を表示する（クライアント独自の別優先順位を導入しない）。
3. **副作用の許容境界**:
   - `#settings-dialog` の開閉・左ナビ切替・フォルダブラウザ移動（`GET /api/workspace/browse`）・プロファイル選択閲覧（`GET /api/personas/inspect`）・タスク分解プレビュー取得（`POST /api/board/decompose`）までは永続状態を変更しない。
   - 永続・実行状態の変更は、明示的な確定ボタン（`切り替えて接続`、`保存`、`カンバンへ一括反映`、`カードを削除` 等）または即時スイッチ（`#session-model` / `#session-reasoning-effort` の `change`、`#auto-approve-toggle` の `click`、全体シグナルボタン）操作時のみ発火する。API エラー時はダイアログを閉じずにインラインエラーまたはトーストを表示し、クライアント `state` を楽観破壊しない。
4. **キャッシュ・保持状態の失効と再取得規則**:
   - `personaInspectorStale` / `growthStatusStale` / `growthTimelineStale` / `sharedBoardsStale` の 4 フラグ短絡契約を維持する。
   - `#settings-dialog` を閉じて再度 `openSettingsDialog(tabKey, options)` で開く際、エラー表示（`#ws-dialog-error`, `#runtime-limits-error`）は毎回クリアし、`workspace` / `runtime` フォーム入力値は最新の確定 `state` から再同期する。`profiles` セクションは `personaInspectorStale === true` または対象ペルソナ変更時のみ `GET /api/personas/inspect` を再取得し、`profileEditorIsNew === true` で新規作成入力中の場合はバックグラウンド更新でフォームが上書きされない既存ガードを維持する。
   - 承認リクエスト（`state.pendingPermissions`）が自動承認 ON 切替（`permission_policy_updated`）・個別応答・ターン終了により `0` 件になった場合、`renderPermissions()` は即座に `#global-permissions` を空にしてフローティング `#permission-banner` とトップバー `#btn-topbar-permissions` を非表示化し、失効済みリクエストを残留させない。

---

### 3.1 アバター純化・装飾絵文字排除・SVG アイコン体系（`REQ-01`）

D-3301: アバター純化（7種2文字モノグラム／実画像）と `preset:spark`・装飾絵文字の全面排除

- **対応 REQ**: `REQ-01`
- **対象ファイル**: `packages/agent_workbench/web/js/01_state_and_api.js`, `03_pane_left_and_header.js`, `04_pane_center_chat.js`, `05_pane_right_kanban.js`, `06_pane_right_boards_profiles.js`, `index.html`, `styles.css`
- **設計詳細**:
  1. **`ICON_PRESETS` 純化と未知プリセット安全フォールバック**:
     - `01_state_and_api.js` の `ICON_PRESETS` から `preset:spark` を削除し、7 種（`preset:lead`→`LD`, `preset:architect`→`AR`, `preset:coder`→`CD`, `preset:reviewer`→`RV`, `preset:tester`→`TS`, `preset:security`→`SC`, `preset:docs`→`DC`）のみとする（`web/` 全ファイルから `'preset:spark'` リテラルを完全除去）。
     - `renderAvatarInto(containerEl, persona)`:
       - `^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$`（大小文字不問）に一致する実画像のみ `<img>` 描画。
       - `ICON_PRESETS` 一致時は 2 文字 `glyph` を描画。
       - ASCII 英数字 1〜4 文字の明示モノグラム（`/^[A-Za-z0-9]{1,4}$/`）は `.toUpperCase()` で描画し、旧 `preset:spark` を含む未知の `preset:*`・旧絵文字アイコン文字列・空文字・その他文字列は、`String((persona && (persona.displayName || persona.personaId)) || 'AG').replace(/^@+/, '').trim()` の先頭 2 文字 `.slice(0, 2).toUpperCase()`（1 文字なら大文字 1 文字、空なら `'AG'`）へ決定論的にフォールバックする（旧絵文字が `profile.yaml` に残っていても画面上に絵文字が出力されないことを保証、`RV-005`）。
     - `06_pane_right_boards_profiles.js` の `populateProfileFormFromInspected(data)`:
       - 読み込んだ `rawIcon` が有効な `data:image/(png|jpeg|webp|gif);base64,...`、`ICON_PRESETS` 内の 7 種プリセット、または `/^[A-Za-z0-9]{1,4}$/` のいずれにも一致しない場合（旧 `preset:spark` や旧絵文字アイコンを含む）は、すべて `profileEditorIcon = ''`（自動モノグラム）へ安全に正規化する（`RV-005`）。
     - `.avatar-chip`（`styles.css`）は `border-radius: 6px; background: var(--surface-3); border: 1px solid var(--border); font-size: 11px; font-weight: 600; letter-spacing: 0.03em; color: var(--text-sub);` の無彩色モノグラムチップへ統一する。
  2. **装飾絵文字・Dingbat コードポイント 0 件化（全 32 箇所の完全置換）**:
     - 禁止コードポイント正規表現 `[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2300}-\u{23FF}\u{2B00}-\u{2BFF}\u{25A0}-\u{25FF}\u{FE0F}]`（Unicode モード）に一致する文字を `web/` 全 10 ファイルで **0 件** とする（標準句読点・記号 `—`, `→`, `·`, `×`, `…` は非該当）。
     - 置換仕様:
       - `formatIntegrationBadgeInfo(card)`（`01_state_and_api.js`）: `'本流統合中'`, `'Squash済 (' + shortCommitId(...) + ')'`, `'本流統合済'`（または `'本流統合済 (' + shortId + ')'`）, `'変更なし統合完'`, `'本流競合 (' + formatNumber(cnt) + '件)'`, `'統合失敗'`。
       - `formatLayerLabel('policy_blocked')` & ヘッダー警告（`01`, `03`）: `'ポリシー制限'`。
       - 左ペイン稼働ピル（`03`）およびカード稼働ツール行（`05`）: CSS `.pulse-dot` / `.status-dot` 要素＋テキスト `'サブプロセス: ...'`, `'ツール: ...'`, `'応答中'`, `'発言確認中'`。
       - チャット画像チップ（`04`）: `'画像 ' + formatNumber(images.length) + ' 枚'`。
       - 継続再開ボタン（`index.html`, `04`, `05`）: `'続けて'`（詳細モーダル内は `'続けて再開'`）。
       - カンバン Blocked / 依存 / WS 回収 / Review 3 カテゴリバッジ（`05`）: `'ループ上限一時停止（継続可能）'`, `'依存待機 (' + formatNumber(unmetDeps.length) + ')'`, `'WS回収済'`, `'自動レビュー実行中 (@...)'`, `'人間レビュー待ち'`, `'自動レビュー要確認'`, `'自動レビュー所見あり・人間確認待ち'`, `'自動レビュー待機中 (@...)'`。
  3. **インライン SVG の純粋性制約**:
     - `index.html` 内の `<svg>`（ブランドロゴ・設定ボタン・承認インジケータ等の単色線画アイコン）は必ず **`xmlns` 属性を省略** する（`E3-4` の `isNot(contains('xmlns='))` 契約）。
     - JS 内で `createElementNS('http://www.w3.org/2000/svg', ...)` を書くと `https?://` 禁止検査に抵触するため、**JS での動的 SVG 名前空間 URL 生成は禁止** し、動的アイコン表現はすべて CSS `.status-dot` / `.pulse-dot` クラスで行う。

---

### 3.2 単一データフォーマッタ・`tabular-nums`・数値列右揃え（`REQ-02`）

D-3302: 日時・数値・バイト単位・比率の共通フォーマッタと `tabular-nums`・数値列右揃え

- **対応 REQ**: `REQ-02`
- **対象ファイル**: `packages/agent_workbench/web/js/01_state_and_api.js`, `03_pane_left_and_header.js`, `04_pane_center_chat.js`, `05_pane_right_kanban.js`, `06_pane_right_boards_profiles.js`, `07_pane_right_growth_logs.js`, `08_ws_and_init.js`, `index.html`, `styles.css`
- **設計詳細**:
  1. **共通フォーマッタ 5 関数（`01_state_and_api.js` に定義し `window.__fmWorkbenchHelpers` へ公開）**:
     - `formatDateTime(isoOrDate)`: `Date` または ISO 文字列をローカルタイムゾーンの `'YYYY-MM-DD HH:mm'`（ゼロ埋め固定）へ変換。空・不正値は `'-'`。
     - `formatTime(isoOrDate)`: ローカルタイムゾーンの `'HH:mm:ss'`（ゼロ埋め固定）へ変換。空・不正値は `'-'`。
     - `formatNumber(value)`: 有限数値をロケール非依存の 3 桁カンマ整数（例: `-12345` → `'-12,345'`, `0` → `'0'`）へ整形。`null`/`undefined`/`NaN`/`''` は `'-'`。
     - `formatBytes(bytes)`: 0 以上の有限数値を **`B` / `KB` / `MB`** に単一整形（`< 1024` → `formatNumber(b) + ' B'`、`< 1048576` → `(b / 1024).toFixed(1).replace(/\.0$/, '') + ' KB'`、`>= 1048576` → `(b / 1048576).toFixed(1).replace(/\.0$/, '') + ' MB'`）。不正値・負数は `'-'`。`index.html` と JS 内の旧 `'MiB'` / `'KiB'` / `'bytes'` 表記をすべて `'MB'` / `'KB'` / `formatBytes(...)` へ統一する。
     - `formatRatio(current, max)`: `formatNumber(current ?? 0) + ' / ' + (max == null || max === '-' || max === '' ? '-' : formatNumber(max))`（スペースあり `'A / B'` 統一）。
  2. **全画面への適用**:
     - `formatDateTime`: 共有メモ `#shared-board-meta` 最終更新日時、カード詳細 `#ce-discussion-list` エントリ日時、`#growth-timeline-list` コミット日時。
     - `formatTime`: チャットメッセージ発話時刻（旧 UTC `slice(11, 19)` を廃止）、`pushUnifiedLog` イベントログ時刻（旧 `toLocaleTimeString()` を廃止）。
     - `formatBytes`: チャット添付プレビュー、チャット履歴 `metadata.images` チップ、添付上限ヒント（`'最大 4 枚 / 1 枚 5 MB / 合計 12 MB'`）、アイコン上限メッセージ（`'64 KB 以下'`）。
     - `formatRatio`: グループチャット `#group-turn-counter` および `#chat-activity-bar` 内の発言数（`'発言 ' + formatRatio(groupTurnCurrent, maxVal)`）、カード詳細 `reworkCount`、カード予算 `Tokens` / `consumedUncachedPromptTokens`（技術キー文字列自体は既存テスト互換のため維持）。
     - `formatNumber`: レーン件数 `.lane-count`、トップバー承認バッジ件数、選択削除／一括削除件数、Bot 作業中件数、学習ジョブ表の未蒸留ターン・摩擦・残り秒数（`formatNumber(sec) + 's'`）、スキル統計（`act` / `ok` / `rw`）、プロセス `PID` / `step`。
  3. **`tabular-nums` とテーブル数値列右揃え**:
     - `styles.css` で `.tabular-nums`, `.lane-count`, `.badge`, `.meta-pill`, `.perm-count-badge`, `#group-turn-counter`, `#chat-activity-bar`, `.growth-table td`, `.md-table td`, `.detail-grid`, `.budget-meter`, `.msg-head span`, `input[type="number"]` に `font-variant-numeric: tabular-nums;` を指定する。
     - `07_pane_right_growth_logs.js` の `.growth-table` で、数値・時間列（第 3 列 `未蒸留ターン`・第 4 列 `摩擦`・第 5 列 `残り時間`）の `<th>` と `<td>` に `class="col-num"`（`text-align: right; font-variant-numeric: tabular-nums;`）を付与する。

---

### 3.3 無彩色ダーク基調カラーシステムと常時赤ボタン廃止（`REQ-03`）

D-3303: 無彩色チャコール／スレート基調カラーパレット・4意味用途限定有彩色・常時赤ベタ塗り廃止

- **対応 REQ**: `REQ-03`
- **対象ファイル**: `packages/agent_workbench/web/styles.css`, `index.html`, `js/03_pane_left_and_header.js`, `js/05_pane_right_kanban.js`, `js/07_pane_right_growth_logs.js`
- **設計詳細**:
  1. **無彩色 `:root` パレットと 4 意味色限定**:
     - ベース無彩色（Zinc 系）: `--bg: #09090b;`, `--surface: #111114;`, `--surface-2: #18181c;`, `--surface-3: #222228;`, `--surface-hover: rgba(255, 255, 255, 0.045);`, `--border: #27272a;`, `--border-strong: #3f3f46;`, `--text: #fafafa;`, `--text-sub: #d4d4d8;`, `--muted: #a1a1aa;`。
     - 4 意味色のみ定義:
       - 青（選択・主操作・進行中）: `--accent: #2563eb;`, `--accent-text: #60a5fa;`, `--accent-soft: rgba(37, 99, 235, 0.16);`
       - 緑（正常・完了・統合済）: `--ok: #16a34a;`, `--ok-text: #4ade80;`, `--ok-soft: rgba(22, 163, 74, 0.16);`
       - 黄／琥珀（待機・一時停止・承認待ち）: `--warn: #d97706;`, `--warn-text: #fbbf24;`, `--warn-soft: rgba(217, 119, 6, 0.16);`
       - 赤（失敗・競合・削除最終確定）: `--danger: #dc2626;`, `--danger-text: #f87171;`, `--danger-soft: rgba(220, 38, 38, 0.16);`
     - 旧 `--purple`, `--purple-soft`, `--teal`, `--teal-soft`, `--chat-room-tint`、およびすべての `linear-gradient(...)` とグループチャットの発光 `box-shadow`・ティール枠線を `styles.css` から完全廃止する。
     - 既存テストが参照するバッジクラス名（`.badge.integ-running`, `.badge.integ-ok`, `.badge.integ-squashed`, `.badge.integ-empty`, `.badge.integ-conflict`, `.badge.integ-failed`, `.badge.dep-wait`, `.badge.ws-archived`）はセレクタ名を維持したまま、無彩色または上記 4 意味色のティント（`integ-squashed`→緑、`ws-archived`→無彩色、`purple`→無彩色）へマッピングする。
  2. **常時赤ベタ塗り削除ボタンの廃止**:
     - `.card-quick-delete`（カード個別「削除」）、`#btn-lane-clear-done`（Done「一斉削除」）、`#btn-kanban-delete-selected`（ツールバー「選択削除」）、`#btn-sb-delete`（共有メモ「ボード削除」）、`#btn-ce-delete-card`（カード詳細「カード削除」）、`#btn-profile-delete`（「アーカイブ削除」）、`#btn-shutdown`（「ワークベンチを終了」）、スキル履歴「変更を取り消す」／「競合ジョブを破棄」、プロセス `SIGKILL`、承認 `拒否` ボタンから常時赤ベタ塗り（`.danger`）を外し、無彩色ゴースト／アウトライン（`.ghost` または `.danger-ghost`：通常時は無彩色 `background: transparent; color: var(--muted);`、`:hover:not(:disabled)` 時のみ控えめな赤文字・薄赤背景）へ変更する。
     - 赤ベタ塗り `button.danger`（`background: var(--danger); color: #fff;`）は削除確認ダイアログ `#card-delete-dialog` の最終確定ボタン **`#btn-delete-confirm`** のみに限定する。

---

### 3.4 ボタン階層単一化・全一覧ホバーハイライト・AI words／英語混在排除（`REQ-04`）

D-3304: ボタン階層単一化（トップバー0・各領域/各モーダル最大1）・全一覧ホバーハイライト・AI words／英語混在ラベル排除

- **対応 REQ**: `REQ-04`
- **対象ファイル**: `packages/agent_workbench/web/index.html`, `styles.css`, `js/03_pane_left_and_header.js`, `js/04_pane_center_chat.js`, `js/05_pane_right_kanban.js`, `js/06_pane_right_boards_profiles.js`, `js/07_pane_right_growth_logs.js`
- **設計詳細**:
  1. **ボタン階層と領域別 `.primary` 上限強制**:
     - 旧 `button.ok`（緑ベタ塗り）・`button.warn`（橙ベタ塗り）のベタ塗り背景を廃止し、無彩色セカンダリ外観（`background: var(--surface-2); border: 1px solid var(--border); color: var(--text-sub);`）へ統一する。これにより画面上で色付き塗りつぶしを持つボタンは主アクション `button.primary`（青）と削除最終確定 `#btn-delete-confirm`（赤）のみとなる。
     - 各領域の `.primary` ボタン配置（最大 1 個厳守）:
       - `header.topbar`: **0 個**（旧 `#btn-open-workspace-dialog` の `.primary` を解除しフラットピルボタン化）。
       - `#pane-left-bots`: **0 個**。
       - `#pane-center-chat`: **`#chat-send-btn`（「送信」）の 1 個のみ**（`#btn-chat-connect-bothome`、チャット内通知カードの「続けて」／「次の Ready タスクを開始」はセカンダリ `subtle` 化）。
       - `#rtab-panel-kanban`: **`#btn-new-card`（「+ タスク追加」）の 1 個のみ**（カード内の「続けて」／「自動レビューを実行」はセカンダリ `subtle` 化）。
       - `#rtab-panel-shared-board`: **`#btn-sb-save`（「保存」）の 1 個のみ**（`#btn-sb-connect-bothome`, `#btn-sb-reload-latest` は `subtle` 化）。
       - `#rtab-panel-growth`: **`#btn-reflect-now`（「今すぐ学習を実行」）の 1 個のみ**（`#btn-growth-connect-bothome` は `subtle` 化）。
       - `#rtab-panel-logs`: **0 個**。
       - 各 `<dialog>` あたり最大 1 個: `#settings-dialog` はアクティブな設定セクション内で最大 1 個（`workspace`: `#btn-ws-switch-submit`, `runtime`: `#btn-save-runtime-limits`, `profiles`: `#btn-profile-save`, `system`: 0 個）、`#card-editor-dialog` は `#btn-ce-submit` 1 個のみ（モーダル本文内の `#btn-ce-continue-run`, `#btn-ce-run-review`, `#btn-ce-retry-integrate` は `subtle` 化）、`#decompose-preview-dialog` は `#btn-dec-commit` 1 個、`#diff-viewer-dialog` は 0 個（`#btn-diff-close` をセカンダリ化）、`#edit-dialog` は `#edit-save` 1 個、`#plan-squash-dialog` は `#btn-squash-submit` 1 個、`#card-delete-dialog` は `.primary` 0 個（`#btn-delete-confirm.danger` 1 個）。
  2. **全一覧・テーブル行の統一 `:hover` ハイライト**:
     - `.bot-list-item`, `.kanban-card`, `.msg-item`, `.dir-entry`, `.growth-table tbody tr`, `.md-table tbody tr`, `.discussion-entry`, `.dec-item-card`, `.dep-checkbox-item`, `.delete-target-list li`, `.settings-nav-btn` のすべてに `:hover` 背景ハイライト（`background: var(--surface-hover);`、カードは `border-color: var(--border-strong);` 併用）を定義する。
  3. **AI words・宣伝文句・英語混在ラベルの日本語統一**:
     - `<title>`: `束石 (Tsuka-Ishi) — ワークベンチ`、`.brand` テキスト: `束石 (Tsuka-Ishi)`
     - `#btn-copy-cwd`: `コピー`、`#pane-tabs`: `3ペイン` / `Bot` / `チャット` / `ボード`、左ペイン見出し: `プロファイル`
     - 中央ペインモードタブ（`#tab-chat-single` / `#tab-chat-group`）: `1対1` / `グループ`（`1440px` 幅で `#btn-chat-new-session`「新しいセッション」と横並びしても溢れない簡潔表記とし、重複表示だった `#chat-stream-badge` は `.hidden` で非表示化、`RV-002`）
     - チャット発話者: `あなた` / `システム`、`#btn-chat-decompose`・`#btn-board-decompose`・`#btn-ce-decompose`: `タスクに分解`、`#decompose-preview-dialog` 見出し: `タスク分解プレビュー`
     - 右ペイン 4 タブ名: `カンバン` / `共有メモ` / `スキル・履歴` / `ログ・プロセス`
     - カンバンカード順列ボタン: `先頭` / `上へ` / `下へ`
     - カード詳細: `#btn-ce-submit`=`保存`（編集時）／`作成`（新規時）、セクション見出し=`実行状況`、`#btn-ce-answer-resume`=`回答して再開`、`#btn-ce-request-rework`=`差し戻し`、承認ボタン=`承認して完了`（チャット通知内も `承認して完了`）
     - スキル・履歴タブ: セクション見出し `学習ジョブ` / `ジョブ履歴` / `スキル一覧` / `変更履歴`、`#btn-reflect-now`=`今すぐ学習を実行`、昇格ボタン=`共有スキルへ昇格`、取り消しボタン=`変更を取り消す` / `競合ジョブを破棄`
     - ログ・プロセスタブ: セクション見出し `実行中プロセス` / `イベントログ`
     - 設定ダイアログ: `#btn-persona-reload`=`再読み込み`、`#btn-profile-save` & `#btn-save-runtime-limits`=`保存`、`#btn-global-stop`=`全プロセス一時停止`、`#btn-global-cont`=`全プロセス再開`、`#btn-shutdown`=`ワークベンチを終了`
     - **既存契約互換のため維持する技術識別子**: `#group-protocol` の 3 `<option>` 文字列（`Brainstorm (自由議論)`, `Delphi (独立評価→統合)`, `Debate (賛否議論→裁定)`、`kanban_workbench_ui_test.dart:1125` 契約）、`Subprocess PID `（`kanban_workbench_server_test.dart:1794` 契約）、`担当プロファイル (Assignee) を選択してください`（`kanban_dispatch_and_chat_session_ui_test.dart:64` 契約）、および `implementedByPersonaIds` / `reworkCount` / `consumedUncachedPromptTokens` / `jj diff` / `SIGSTOP` 等のデータモデル・OS 識別子。

---

### 3.5 フルブリード `1px` 分割・多重枠線削減・横幅スケール・`40px` ヘッダー整列（`REQ-05`）

D-3305: フルブリード `1px` 分割・多重枠線削減・横幅2段階スケール・トップバー `44px`＆3ペインヘッダー `40px` 完全水平整列

- **対応 REQ**: `REQ-05`
- **対象ファイル**: `packages/agent_workbench/web/styles.css`, `index.html`
- **設計詳細**:
  1. **フルブリード `1px` 分割**:
     - `main#workbench-layout.workbench`: `padding: 0; gap: 0; grid-template-columns: 240px minmax(360px, 1.05fr) minmax(480px, 1.45fr);`。
     - `.pane`: `border: none; border-radius: 0; border-right: 1px solid var(--border);`（`#pane-right-workspace` および `.single-pane .pane` は `border-right: none;`）。
  2. **多重枠線（Nested Borders）削減**:
     - `.lane`: 外枠 `border: none; box-shadow: none; background: var(--surface-2); border-radius: 8px;`。`.lane.lane-blocked` の二重枠・外枠警告線を廃止し、`.lane.lane-blocked .lane-header` の控えめな琥珀テキスト・背景ティントのみで識別する。
     - `.badge`, `.selected-badge`, `.activity-pill`, `.lane-count`, `.meta-pill`: `border: none;`（背景明度差／ティントのみで表現）。
     - `.section-box`, `.bot-list-item`, `.msg-item`, `.discussion-entry`: 角丸外枠ボックス（箱の中の箱）を廃止し、`border: none; border-bottom: 1px solid var(--border); border-radius: 0; background: transparent;` のフラット行構成へ統一する（`.bot-list-item.is-selected` は `background: var(--surface-2); box-shadow: inset 2px 0 0 var(--accent);`）。物理ドラッグ対象である `.kanban-card` のみ `1px solid var(--border)` のカード枠を保持する。
  3. **コンテンツ横幅とダイアログ 2 段階定型幅**:
     - 一覧・フォーム系パネル（`.growth-wrap`, `.logs-wrap`, `.settings-panel-inner`）に `max-width: 960px; width: 100%;` を適用する（6 レーン横スクロールのカンバンと左右分割エディタの共有メモはフル幅活用）。
     - `dialog.wb-dialog` は標準幅 `width: min(520px, 92vw);`、`dialog.wb-dialog.wide-dialog` はワイド幅 `width: min(840px, 94vw);` の 2 段階のみに統一する。
  4. **トップバー `44px`・3 ペインヘッダー `40px`・サブバー `40px` 完全一致・`4px`/`8px` グリッド（`RV-002`）**:
     - `header.topbar`: `height: 44px; min-height: 44px; max-height: 44px; padding: 0 12px; flex-wrap: nowrap; box-sizing: border-box;`。
     - `.pane-header`（左・中央・右すべて共通、`.right-tab-header` の個別 padding 上書きを廃止）: `height: 40px; min-height: 40px; max-height: 40px; padding: 0 12px; display: flex; align-items: center; flex-wrap: nowrap; box-sizing: border-box;`。`.right-tabs` と `.chat-mode-tabs` も `flex-wrap: nowrap;` とし、3 ペインの `.pane-header` がすべて `height === 40`・`top === 44`・`bottom === 84` で水平一直線に揃うことを保証する。
     - 第 2 段サブバーの水平ライン整列（`top === 84`・`bottom === 124`）: `.left-body` / `.chat-body` / `.right-body` の外周 `padding` を `0`（内部スクロール領域 `#kanban-lanes` / `#chat-stream` / `.growth-wrap` 等で適切な内部余白を確保）とし、中央ペインの `#single-chat-header`（`height: 40px; min-height: 40px; max-height: 40px; padding: 0 12px; border-bottom: 1px solid var(--border);`）と右ペインの `.kanban-toolbar`（`height: 40px; min-height: 40px; max-height: 40px; padding: 0 12px; border-bottom: 1px solid var(--border);`）の下線 Y 座標も `124px` で一直線に揃える。
     - コントロール高さはコンパクト系（`button.small`, `.mode-tab`, `.rtab`, `#pane-tabs button`, ツールバー `<select>`）を `28px`、標準フォーム入力・標準ボタンを `32px` に統一し、余白を `4px` / `8px` / `12px` / `16px` / `24px` グリッドへ揃える。

---

### 3.6 ゼロ・レイアウトシフト構造（`REQ-06`）

D-3306: ゼロ・レイアウトシフト構造（右下固定トースト・右下フローティング承認カード＋トップバー件数バッジ・1行固定バー・常設チャットステータスフッター・非押し下げ通知）

- **対応 REQ**: `REQ-06`
- **対象ファイル**: `packages/agent_workbench/web/index.html`, `styles.css`, `js/01_state_and_api.js`, `js/03_pane_left_and_header.js`, `js/04_pane_center_chat.js`, `js/05_pane_right_kanban.js`, `js/06_pane_right_boards_profiles.js`, `js/08_ws_and_init.js`
- **設計詳細**:
  1. **`#toast-bar` の右下 `position: fixed` ＋ `popover="manual"` Top Layer 最前面化（`RV-001`）**:
     - `index.html`: `<div id="toast-bar" class="toast-bar" popover="manual" role="status" aria-live="polite"></div>` を定義する（標準 HTML 属性のため純粋性契約に完全適合）。
     - `styles.css`: `.toast-bar` および `.toast-bar:popover-open` で UA デフォルトの popover スタイル（`inset: 0; margin: auto; border`）を上書きリセットし、`position: fixed; inset: auto 16px 16px auto; right: 16px; bottom: 16px; z-index: 900; margin: 0; max-width: min(420px, calc(100vw - 32px));` を強制する。
     - `showToast(message, kind)`（`01_state_and_api.js`）: `.visible` クラス制御に加え、`typeof el.showPopover === 'function'` の場合は `hidePopover()` → `showPopover()` を呼び出すことで、`#settings-dialog` 等の `<dialog>.showModal()` 開示中も常に `::backdrop` より手前の `#top-layer` 最前面にトーストを表示する（消去タイマー満了時に `hidePopover()` も呼ぶ）。
  2. **承認リクエストの右下フローティングカード化・開閉配線・モーダル `inert` デッドロック完全防止（`RV-001`, `RV-004`）**:
     - `index.html`:
       - トップバー右側に `<button id="btn-topbar-permissions" type="button" class="ghost small perm-indicator-btn hidden" title="保留中の承認リクエスト"><span>承認待ち</span><span id="topbar-perm-count" class="perm-count-badge tabular-nums">0</span></button>` を新設する。
       - フローティング承認コンテナを `<section id="permission-banner" class="perm-banner" aria-label="ツール実行承認リクエスト"><div class="perm-floating-head"><strong id="perm-floating-title">承認リクエスト</strong><button id="btn-perm-collapse" type="button" class="ghost small">最小化</button></div><div id="global-permissions" class="perm-floating-body"></div></section>` とする（`id="permission-banner"` と `id="global-permissions"` の双方を保持し既存サーバー／UI テスト互換を維持）。
     - `styles.css`: `.perm-banner` を `position: fixed; right: 16px; bottom: 60px; z-index: 850; width: min(400px, calc(100vw - 32px)); max-height: min(55vh, 440px); padding: 0;`（`.perm-floating-body` が `overflow-y: auto`、`.is-collapsed .perm-floating-body` は `display: none`）とし、通常フロー占有高さを常時 `0px` にする。
     - **最小化／展開イベント配線（`RV-004`）**: `let permDrawerCollapsed = false;` と前回件数 `lastPendingPermCount = 0` を保持し、`08_ws_and_init.js` で `#btn-perm-collapse` の `click` に `permDrawerCollapsed = !permDrawerCollapsed; renderPermissions();`（ボタンラベルも `最小化` / `展開` に切替）、`#btn-topbar-permissions` の `click` に `permDrawerCollapsed = false; renderPermissions();`（展開＋先頭ボタンフォーカス）を配線する。`renderPermissions()`（`03_pane_left_and_header.js`）は新規リクエスト到着時（`perms.length > lastPendingPermCount`）に自動で `permDrawerCollapsed = false` に展開する。
     - **`<dialog>.showModal()` 中の承認デッドロック防止（`RV-001`）**:
       1. **`plan_squash` 事前モーダルクローズ**: `submitPlanSquashDialog()`（`05_pane_right_kanban.js`）では、`planSquashApi(...)` 呼び出し中にデーモンから WebSocket `permission_requested` が届いて人間承認待ちとなるため、入力値を取り出した直後・**`await planSquashApi(...)` を呼ぶ前**に `#plan-squash-dialog` と `#card-editor-dialog` を `.close()` してモーダル `inert` を解除し、`showToast('一括 Squash を要求しました。承認リクエストを確認してください', 'ok')` を出したうえで API 応答を待つ（失敗時はエラートーストを表示）。
       2. **任意モーダル開示中のワンクリック承認ジャンプ導線**: `#settings-dialog` ヘッダー内に `<button id="btn-settings-jump-perm" type="button" class="warn-pill small hidden"></button>` を設け、さらに開いている任意の `dialog.wb-dialog[open]` に対しても `renderPermissions()` がモーダル内上部の承認通知バー（`.dialog-perm-jump`：「承認待ち N 件 — 閉じて確認」）を同期表示する。クリックすると開いている全 `dialog.wb-dialog[open]` を `.close()` し、`permDrawerCollapsed = false; renderPermissions();` で右下 `#permission-banner` を即座に操作可能な状態で展開・フォーカスする。
  3. **全固定高さバー（トップバー・ペインヘッダー・`#single-chat-header`・カンバンツールバー）の 1 行固定と `1440px` 横溢れ防止（`RV-002`）**:
     - `header.topbar`（`44px`）、3 つの `.pane-header`（`40px`）、`#single-chat-header`（`40px`）、`.kanban-toolbar`（`40px`）をすべて `flex-wrap: nowrap; box-sizing: border-box;` に固定する。
     - `#single-chat-header`（`.chat-subbar`）: 旧 2 段組み（`flex-direction: column`）を廃し、`.single-target-info` を `display: flex; flex-direction: row; align-items: center; gap: 8px; flex: 1; min-width: 0; overflow: hidden;` の横 1 行並びに変更する。`#single-chat-target-name` は `flex-shrink: 0; white-space: nowrap;`、`#single-chat-target-meta` は `flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;`（クリックで `openSettingsDialog('runtime')` 起動）とすることで、長尺モデル名やペルソナ切替でも高さ `40px` 不変・`#chat-stream` シフト `0px` を保証する。
     - `1440x900` 標準幅（中央ペイン約 `504px`・右ペイン約 `696px`）での横溢れ・縦潰れ防止:
       - 全固定バー内の `button`・バッジに `white-space: nowrap; flex-shrink: 0;` を指定。
       - 可変テキスト要素（`#cwd-display-pill`, `#bothome-pill`, `#single-chat-target-meta`, `#chat-activity-status`）に `min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;` を指定。
       - `.kanban-toolbar` 内の `<select>`（`#board-workspace-filter`, `#board-exception-filter`）に `max-width: 140px; text-overflow: ellipsis;` を設定し、バー自体にも `overflow-x: auto; scrollbar-width: none;` を設定する。一括整理切替で `#btn-kanban-delete-selected` が表示／非表示になっても `.kanban-toolbar` 高さは `40px` 不変とする。
  4. **`#chat-activity-bar` の常設高さ固定ステータスフッター化**:
     - `index.html` の `#chat-activity-bar` から初期 `.hidden` を撤廃し、`height: 28px; min-height: 28px; max-height: 28px; display: flex; align-items: center; justify-content: space-between; gap: 8px; padding: 0 12px; border-top: 1px solid var(--border); flex-shrink: 0; overflow: hidden;` の常設ステータス行とする。
     - `renderChatStreamIndicator()`（`04_pane_center_chat.js`）は `#chat-activity-bar` を決して `display: none` にせず、左側の `#chat-activity-status`（`flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;`）に稼働中進捗（ツール／サブプロセス／思考応答＋`formatRatio` ターン数）またはアイドル時 `'待機中'` を描画し、右側の `#btn-chat-model-shortcut`（`flex-shrink: 0` フラットボタン）に現在の実効モデル・解決階層を表示（クリックで `openSettingsDialog('runtime')` 起動）する。
  5. **エラー／外部更新通知バナーの消去導線付き・非遮蔽オーバーレイ化（`RV-003`）**:
     - `#kanban-error-banner`: `#rtab-panel-kanban`（`position: relative;`）内の `position: absolute; top: 48px; left: 12px; right: 12px; z-index: 30; display: flex; align-items: center; justify-content: space-between; gap: 8px;` オーバーレイとし、内部にメッセージ `<span id="kanban-error-msg">` と閉じるボタン `<button id="btn-kanban-error-close" type="button" class="ghost small" aria-label="閉じる">×</button>` を配置する。`showKanbanErrorBanner(msg)` は `#kanban-error-msg` を更新して表示し、`#btn-kanban-error-close` クリックで `clearKanbanErrorBanner()` を呼んで即座に消去できるようにする。
     - `#shared-board-external-banner`: `.sb-toolbar`（`#btn-sb-save` 等の操作ボタン群）を一切遮蔽しないよう、`#rtab-panel-shared-board`（`position: relative;`）の上部ではなく**右下**（`position: absolute; right: 16px; bottom: 16px; top: auto; z-index: 30; max-width: min(460px, calc(100% - 32px));`）にフローティング配置し、`#btn-sb-reload-latest`（「最新を読み込む」）の横に一時非表示ボタン `<button id="btn-sb-external-dismiss" type="button" class="ghost small" aria-label="閉じる">×</button>`（クリックで `pendingExternalBoardUpdate = null; renderSharedBoardTab();`）を追加する。これにより表示／消去時の `#kanban-lanes`・`#shared-board-workspace` のシフト `0px` と操作性（非遮蔽・手動消去）を両立する。

---

### 3.7 統合設定ダイアログ（`#settings-dialog`）と右ペイン 4 タブ化・5 導線（`REQ-07`）

D-3307: 左サイドナビ付き統合設定ダイアログ（`#settings-dialog` 4セクション）集約・右ペイン実作業 4 タブ化・5導線 `openSettingsDialog`

- **対応 REQ**: `REQ-07`
- **対象ファイル**: `packages/agent_workbench/web/index.html`, `styles.css`, `js/01_state_and_api.js`, `js/03_pane_left_and_header.js`, `js/04_pane_center_chat.js`, `js/06_pane_right_boards_profiles.js`, `js/08_ws_and_init.js`
- **設計詳細**:
  1. **右ペインの実作業 4 タブ化**:
     - `index.html` の右ペインから旧 `#rtab-profiles` タブボタンと `#rtab-panel-profiles` パネルを除去し、`kanban`（`カンバン`）、`shared-board`（`共有メモ`）、`growth`（`スキル・履歴`）、`logs`（`ログ・プロセス`）の **4 タブ** とする。
     - `selectRightTab(tabKey)`（`01_state_and_api.js`）で `'profiles'` が渡された場合は右ペインタブを変更せず `openSettingsDialog('profiles')` へ転送する。
  2. **左サイドナビ付き `#settings-dialog` の DOM 構造と全既存設定の 100% 移設**:
     - 旧 `#workspace-switch-dialog` と旧 `#runtime-limits-dialog` を廃止し、`<dialog id="settings-dialog" class="wb-dialog wide-dialog settings-dialog">` に統合する。
     - 構成: 上部固定ヘッダー（タイトル `設定`＋保留承認存在時のみ表示するジャンプボタン `#btn-settings-jump-perm`＋閉じるボタン `#btn-settings-close`）＋ 2 カラムボディ（左サイドナビ `180px`：`.settings-nav-btn` 4 ボタン `#snav-workspace` / `#snav-runtime` / `#snav-profiles` / `#snav-system` ＋ 右パネル `.settings-panels`：`.settings-panel` 4 セクション `#spanel-workspace` / `#spanel-runtime` / `#spanel-profiles` / `#spanel-system`）。
     - **各セクションの移設内容と保存後モーダル開閉ポリシー（既存フォーム／コントロール ID を完全維持、`RV-005`）**:
       - `workspace`（`#spanel-workspace`）: `#ws-cwd-input`, `#btn-ws-browse-cwd`, `#ws-bothome-input`, `#btn-ws-browse-bothome`, `#ws-recent-list`, `#ws-browser-target-label`, `#ws-browser-path`, `#btn-ws-browse-up`, `#btn-ws-browse-roots`, `#ws-dir-browser`, `#ws-init-jj`, `#ws-dialog-error`, `#btn-ws-switch-submit`（主ボタン `切り替えて接続`）。`submitWorkspaceSwitch()` 成功時はプロジェクト全体の切替完了として `#settings-dialog` を `.close()` し最前面トーストを通知する（失敗時は閉じずに `#ws-dialog-error` 表示）。
       - `runtime`（`#spanel-runtime`）: 1on1 モデル選択 `#session-model`＋解決階層 `#session-model-reason-badge`、推論強度 `#session-reasoning-effort`、自動承認スイッチ `#auto-approve-toggle`＋`#auto-approve-badge`、ループ上限 `#input-chat-max-steps`・`#input-kanban-max-steps`・`#runtime-limits-error`・`#btn-save-runtime-limits`（主ボタン `保存`）。`saveRuntimeLimitsDialog()` 成功時は続けて他の実行設定を確認・調整できるよう `#settings-dialog` を**閉じずに開いたまま**、最前面 `popover` トースト（`[D-3306].1`）で保存完了を通知する。
       - `profiles`（`#spanel-profiles`）: Mode A 未接続案内 `#profiles-mode-a-notice`（`#btn-pf-connect-bothome` は同ダイアログ内 `workspace` タブ `botHome` へ即切替）、編集対象ペルソナ切替 `<select id="pf-target-selector">`、`#profile-editor-mode-label`、`#btn-profile-new-mode`（`+ 新規作成`）、`#btn-persona-reload`（`再読み込み`）、`#btn-profile-delete`（`アーカイブ削除`）、および `#profile-editor-form` 内の全 `#pf-*` 入力・7種プリセットピッカー・画像アップロード・`SOUL.md`/`AGENTS.md`/`MEMORY.md`/`WORKSPACE.md` エディタ＆Markdown プレビュー・`#btn-profile-save`（主ボタン `保存`）。`renderProfilesTab()` 内で `#pf-target-selector` の `<option>` 一覧を `state.personas` から同期（新規作成モード時は未選択プレースホルダ、編集時は `selectedPersonaId` を選択）し、`08_ws_and_init.js` の `change` イベントで `profileEditorIsNew = false; await selectPersona(ev.target.value);` を呼び出して編集対象プロファイルを切り替える。`submitProfileForm()` 成功時も `#settings-dialog` は開いたまま最前面トーストで通知する。
       - `system`（`#spanel-system`）: 接続状態サマリ、`#btn-global-stop`（`全プロセス一時停止`）、`#btn-global-cont`（`全プロセス再開`）、`#btn-shutdown`（`ワークベンチを終了`、`window.confirm` 確認付き）。主塗りつぶしボタン 0 個。
  3. **スリム化された `header.topbar` と 5 導線 `openSettingsDialog(tabKey, options)`**:
     - トップバー構成（すべてフラット／ピル要素、`.primary` 0 個）:
       - 左: `.brand` ＋ `#mode-badge` ＋ ワークスペーストリガー群（`#btn-open-workspace-dialog`［フラットボタン］、`#cwd-display-pill`、`#btn-copy-cwd`、`#change-pill`、`#bothome-pill`）
       - `.spacer`
       - 右: `#btn-topbar-permissions`（承認件数バッジ） ＋ `#btn-runtime-limits`（現在の自動承認状態＆ループ上限サマリ表示ピルボタン） ＋ `#pane-tabs` ＋ `#btn-open-settings`（歯車線画 `<svg>`＋`設定`）
     - `async function openSettingsDialog(tabKey = 'workspace', options = {})`（`03_pane_left_and_header.js` に定義し `window.__fmWorkbenchHelpers` へ公開）:
       - `activeSettingsTab` を切り替え、4 つの `#snav-*`（`.active`, `aria-selected`）と `#spanel-*`（`.hidden`）を同期し、未開なら `dlg.showModal()` で開く。
       - `tabKey === 'workspace'`: `cwd` / `botHome` 入力値と最近使ったプロジェクト一覧を同期し、`setWsBrowserTarget(options.target || 'cwd')` → `browseWorkspacePath(...)` を実行。
       - `tabKey === 'runtime'`: `renderHeader()` および `#input-chat-max-steps` / `#input-kanban-max-steps` を最新 `state` で同期し、`#runtime-limits-error` をクリア。
       - `tabKey === 'profiles'`: `options.personaId` 指定時は `await selectPersona(options.personaId)`、`options.newProfile === true` 時は `enterProfileNewMode()`、それ以外は `await inspectSelectedPersona({ force: false })` → `renderProfilesTab()` を実行。
     - **5 導線の配線**:
       1. トップバー `#btn-open-settings` → `openSettingsDialog(activeSettingsTab || 'workspace')`
       2. トップバー `#btn-open-workspace-dialog` / `#cwd-display-pill` → `openSettingsDialog('workspace', { target: 'cwd' })`、`#bothome-pill` / 左ペイン `#btn-connect-bothome` → `openSettingsDialog('workspace', { target: 'botHome' })`
       3. チャットフッター `#btn-chat-model-shortcut` / シングルチャット `#single-chat-target-meta` / トップバー `#btn-runtime-limits` → `openSettingsDialog('runtime')`
       4. 左ペイン `#btn-left-new-persona`（`+ 追加`）→ `openSettingsDialog('profiles', { newProfile: true })`、左ペイン各 Bot 行 `.bot-list-item` 内の編集ボタン `.bot-item-edit-btn`（`ev.stopPropagation()`）→ `openSettingsDialog('profiles', { personaId: pid })`
       5. Mode A 未接続案内ボタン（`#btn-chat-connect-bothome`, `#btn-sb-connect-bothome`, `#btn-pf-connect-bothome`, `#btn-growth-connect-bothome`）および未接続時のグループ送信／分解フォールバック → `openSettingsDialog('workspace', { target: 'botHome' })`
     - 旧 `openWorkspaceSwitchDialog(target)` と `openRuntimeLimitsDialog()` は `openSettingsDialog` への薄いラッパーとして残し、内部呼び出し互換を保つ。
     - `selectPersona(personaId)`（`03_pane_left_and_header.js`）内の自動 `inspectSelectedPersona` 発火条件は、「`state.botMode` かつ（`#settings-dialog` が開いており `activeSettingsTab === 'profiles'`、または `activeRightTab === 'growth'`）」に更新し、通常カンバン閲覧時の不要 HTTP 短絡契約を維持する。

---

### 3.8 Pure-Wire・10 ファイルバンドル・テストアンカー互換・current docs 同期（`REQ-08`）

D-3308: Pure-Wire・10ファイル決定論バンドル・XSS/CSP純粋性・WSスコープ更新＆`_extractJsBlock`互換・UIテスト同期（3更新＋1新設＋5互換維持）・current docs同期

- **対応 REQ**: `REQ-08`
- **対象ファイル**: `packages/agent_workbench/web/**`（全 10 ファイル）, `packages/agent_workbench/lib/src/kanban_ui_assets.dart`, `packages/agent_workbench/test/{kanban_workbench_ui_test,kanban_improvement_ui_test,kanban_mainline_integration_bridge_and_ui_test,kanban_gui_overhaul_ui_test}.dart`, `docs/ref_app.md`, `docs/feature.md`
- **設計詳細**:
  1. **機械検索に基づく変更・削除・移設シンボルと既存テスト全数棚卸し**:
     - `packages/` 全 `.dart` ファイルを機械検索し、`kanbanIndexHtml` / `kanbanUiScript` / `kanbanUiStyles` / `web/` / DOM ID を参照する全ファイルを特定済み（`lib/` 側は `agent_workbench.dart`, `kanban_server.dart`, `kanban_ui_assets.dart` のみで変更不要）。
     - **保持必須の JS 構造アンカー（`kanban_workbench_ui_test.dart` の `_extractJsBlock` 契約）**:
       - `01_state_and_api.js`: `'async function refreshStateOnly()'` の直後関数が `'function scheduleStateOnlyRefresh()'` であること、`'function canonicalLaneForCard(card, pendingPerms)'` の直後関数が `'function compareCardsByPriority'` であること。
       - `08_ws_and_init.js`: `'function handleWsMessage(msg)'` の直後関数が `'function connectWs()'` であり、`handleWsMessage` 内の `if (msg.type === ...)` 分岐順序（`snapshot` → `session_update` → `chat_event` → `team_event` → `board_event` → `shared_board_event` → `persona_event` → `growth_event` → `workspace_event`）を不変維持すること。
       - `06_pane_right_boards_profiles.js`: `if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null)` の 1 行短絡条件式を完全一致で維持すること。
       - `07_pane_right_growth_logs.js`: `if (!force && !growthTimelineStale)` と `if (!force && !growthStatusStale)` を完全一致で維持すること。
     - **無変更で pass させる互換維持テスト 5 件（機械照合済み）**:
       1. `packages/agent_workbench/test/kanban_dispatch_and_chat_session_ui_test.dart`: `#btn-chat-new-session`, `startOrResumeCard`, `BOARD_ACTION_REASON_MESSAGES`, `ce-autostart`, `'担当プロファイル (Assignee) を選択してください'`, `startNewChatSession` をすべて維持。
       2. `packages/agent_workbench/test/kanban_workbench_server_test.dart`: `id="global-permissions"`, `function buildPermissionBox(perm)`, `'Subprocess PID '`, `"optionId: 'allow_always'"`, `'/api/permissions/respond'` をすべて維持。
       3. `packages/agent_workbench/test/kanban_unit_and_security_test.dart`: `0` `https?://`, `KANBAN_READY`, CSRF `<meta>`, CSP 維持。
       4. `packages/agent_workbench/test/kanban_bot_workbench_e2e_test.dart`: `#pane-left-bots`, `#pane-center-chat`, `#pane-right-workspace`, CSRF 維持。
       5. `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（および `kanban_daemon_e2e_test.dart`, `kanban_improvement_daemon_e2e_test.dart`）: Pure-Wire 境界・単一 `kanban_ui_assets.dart`・`web/` 0 `https?://` 維持（なお `acp_renewal_rpc_test.dart:817` の `'preset:spark'` はデーモン RPC の任意文字列保存テストであり無影響で pass する）。
     - **新契約へ同期更新する既存 UI テスト 3 件**:
       1. `packages/agent_workbench/test/kanban_workbench_ui_test.dart`: Group 2（L655〜695）の旧 `'id="rtab-profiles"'`, `'id="rtab-panel-profiles"'`, `'id="workspace-switch-dialog"'` を `#settings-dialog` 4 セクション ID 検査＋旧 ID 不在検査へ更新し、旧 `'Approve -> Done'`, `'Promote to Shared'`, `'Revert Growth'` を `'承認して完了'`, `'共有スキルへ昇格'`, `'変更を取り消す'` へ更新する。
       2. `packages/agent_workbench/test/kanban_improvement_ui_test.dart`: Group 2（L71〜86）の旧 `'id="runtime-limits-dialog"'`, `'id="btn-cancel-runtime-limits"'` を `'id="settings-dialog"'`, `'id="spanel-runtime"'`, `'id="btn-settings-close"'` へ更新し、Group 4（L170〜181）の旧絵文字付き文字列 4 件（`'▶ 続けて'`, `'🔄 自動レビュー実行中'`, `'👤 人間レビュー待ち'`, `'📋 自動レビュー所見あり・人間確認待ち'`）を絵文字なし文字列へ更新する。
       3. `packages/agent_workbench/test/kanban_mainline_integration_bridge_and_ui_test.dart`: Group 4（L1077〜1091）の旧絵文字付きバッジ文字列 8 件（`'🔄 本流統合中'`, `'📦 Squash済 ('`, `'✅ 本流統合済'`, `'⚪ 変更なし統合完'`, `'⚠️ 本流競合 ('`, `'❌ 統合失敗'`, `'⏳ 依存待機 ('`, `'🗄 WS回収済'`）を絵文字なし文字列へ更新する。
     - **新設する契約テスト 1 件**:
       - `packages/agent_workbench/test/kanban_gui_overhaul_ui_test.dart`: `REQ-01`〜`REQ-08` の全自動検査（`preset:spark` 0 件、装飾絵文字正規表現 0 件、フォーマッタ 5 関数公開、`tabular-nums` & `.col-num` 右揃え、`--purple`/`--teal`/`linear-gradient` 0 件、カード常時 `.danger` 廃止と `#btn-delete-confirm` 限定、トップバー `.primary` 0 個、AI words 不在、`44px`/`40px` 高さ固定・フルブリード `padding: 0; gap: 0;`、`position: fixed` フローティング承認／トースト・常設 `#chat-activity-bar`、`#settings-dialog` 4 セクション＆右ペイン 4 タブ＆`openSettingsDialog` 5 導線）を網羅検証する。
  2. **current docs の同期**:
     - `docs/ref_app.md`（冒頭および §3）と `docs/feature.md`（§9 `acp_kanban_app.exe`）を、右ペイン実作業 4 タブ（カンバン／共有メモ／スキル・履歴／ログ・プロセス）・左サイドナビ付き統合設定ダイアログ（4 セクション）・ゼロレイアウトシフト（右下フローティング承認カード＆常設チャットステータスフッター）・絵文字なしバッジ表記の As-Built 仕様へ更新する。

---

### 3.9 Headless Edge CDP 実ブラウザ `E2` 計測設計（`REQ-01`〜`REQ-07`）

D-3309: Headless Edge CDP 実ブラウザ `E2` 決定論的レイアウト・ゼロシフト・導線計測手順

- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`
- **実行場所**: `.planworks/e2_headless_edge_verify.dart`（一時検証スクリプトとして作成、`mise exec -- dart run .planworks/e2_headless_edge_verify.dart` で実行し、検証完了後に削除して `.planworks/` 残留 0 件とする）
- **ブラウザ前提**: Windows 11 標準 `${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe`（実在確認済み）
- **計測アーキテクチャ**:
  1. スクリプト内でインメモリモックデーモン `WireJsonRpcPeer`（`botMode: true`、旧 `icon: 'preset:spark'` を含む複数ペルソナ、全 6 レーン状態のカード、共有メモ、学習ジョブ数値データ、ワークスペース一覧を応答）＋ `KanbanAcpBridge.fromPeer` ＋ `KanbanServer.start(port: 0)` を `127.0.0.1` 上に起動する。
  2. 空きデバッグポートと一時 `--user-data-dir` を確保し、`msedge.exe --headless=new --disable-gpu --no-first-run --no-default-browser-check --window-size=1440,900 --remote-debugging-port=<debugPort> --user-data-dir=<tempProfile> http://127.0.0.1:<serverPort>/` を起動する。
  3. `http://127.0.0.1:<debugPort>/json/list` からページの `webSocketDebuggerUrl` を取得して CDP WebSocket に接続し、`Runtime.evaluate`（`awaitPromise: true, returnByValue: true`）で実 Chromium レンダリング結果を計測・アサートする:
     - **`REQ-05` 実測**: `header.topbar` の `height === 44`、左・中央・右 3 つの `.pane-header` の `getBoundingClientRect()` がすべて `height === 40` かつ `top === 44`・`bottom === 84`（3 ペイン間の Y 座標差 `0px`）、中央 `#single-chat-header` と右 `.kanban-toolbar` の `getBoundingClientRect()` もともに `height === 40` かつ `top === 84`・`bottom === 124` で一致し、`1440x900` 幅において全固定バー内の主要操作ボタンが親バー右端でクリップされず可視領域内に収まっていること、`#workbench-layout` の `padding === '0px'`・`gap === '0px'`、`.pane` の `borderRadius === '0px'`、`.lane` と `.badge` の `borderTopWidth === '0px'`。
     - **`REQ-06` 実測**: `main#workbench-layout`, `#chat-stream`, `#chat-form`, `#kanban-lanes` の基準 `getBoundingClientRect()`（`top, left, width, height`）を取得後、①トースト表示（`#settings-dialog.open` 中も `:popover-open` で最前面表示されることを確認）、②承認リクエスト追加（`#permission-banner.visible`＆`#topbar-perm-count` 更新、最小化／展開トグル、およびモーダル開示中の `#btn-settings-jump-perm` クリックによるモーダルクローズ＆承認展開）→解消、③チャット `session_update` (`tool_call`) 開始→完了、④長尺モデル名を持つ別ペルソナへの切替（`#single-chat-target-meta` の `ellipsis` 維持）、⑤カンバン `toggleKanbanBulkMode(true)`→`false`、⑥`#kanban-error-banner` 表示→`#btn-kanban-error-close` 消去（および共有メモタブでの `#shared-board-external-banner` 右下非遮蔽表示→`#btn-sb-external-dismiss` 消去）を順に発火し、全ステップで対象作業領域の座標・寸法差分が厳密に **`0` px** であること。
     - **`REQ-01` & `REQ-02` 実測**: `preset:spark` ペルソナの `.avatar-chip` が 2 文字大文字モノグラムを描画し `document.body.textContent` に装飾絵文字が 0 件であること、`__fmWorkbenchHelpers` の 5 フォーマッタ出力が仕様どおりで `.growth-table .col-num` の `getComputedStyle` が `textAlign === 'right'` かつ `fontVariantNumeric` に `'tabular-nums'` を含むこと。
     - **`REQ-03` & `REQ-04` 実測**: `header.topbar` 内の `.primary` ボタンが `0` 個、中央ペインおよび右ペイン各タブ切替時の可視 `.primary` ボタンが `<= 1` 個（`logs` は `0` 個）、`.card-quick-delete` と `#btn-lane-clear-done` が非赤背景であり `#card-delete-dialog` を開いた `#btn-delete-confirm` のみが赤背景であること。
     - **`REQ-07` 実測**: 右ペイン `.rtab` が厳密に 4 個（`kanban, shared-board, growth, logs`）であり、5 導線それぞれのクリックで `#settings-dialog.open === true` かつ期待する設定セクション（`workspace / runtime / profiles / system`）がアクティブになり、各セクション内の可視 `.primary` ボタンが `<= 1` 個であること。
  4. `finally` で `msedge.exe` プロセス終了・`KanbanServer` 停止・一時プロファイル削除を行い、全チェック合格時に `E2_HEADLESS_EDGE_ALL_PASSED` と計測 JSON サマリを標準出力して終了コード `0` を返す。

---

## 4. 作業パッケージ（WP 分割・依存計画）

`packages/agent_workbench/web/` の 10 ファイルは単一 IIFE に結合され DOM ID・ヘルパー関数を共有するため、ファイル競合ゼロの排他所有で 4 Wave 直列パイプラインとし、各 WP の責務とサイズを適正化する。

| WP | 目的・対応REQ・設計ID | 排他編集ファイル範囲 | 成果・完了条件 | 依存・確認コマンド |
| --- | --- | --- | --- | --- |
| **WP-1** | HTML 骨格・無彩色 CSS デザインシステム・共通フォーマッタ＆状態基盤 / `REQ-01`〜`REQ-08`（[D-3301]〜[D-3308]） | `packages/agent_workbench/web/index.html`, `packages/agent_workbench/web/styles.css`, `packages/agent_workbench/web/js/01_state_and_api.js`, `packages/agent_workbench/web/js/02_markdown_renderer.js` | スリム `44px` トップバー・`40px` 3ペインヘッダー・常設 `#chat-activity-bar`・フローティング `#permission-banner`（内包 `#global-permissions`）・右ペイン4タブ・`#settings-dialog`（4セクション）HTML、無彩色 `:root`・フルブリード `1px`・ボタン階層・`:hover`・`tabular-nums` CSS、7種 `ICON_PRESETS`・共通フォーマッタ5関数・絵文字なしバッジヘルパー・`_extractJsBlock` 互換維持が揃い、4ファイルに禁止パターン・装飾絵文字 0 件 | Wave 1（先行）。禁止 URL / `xmlns=` / インライン `on*=` / 絵文字正規表現の機械検査 |
| **WP-2** | トップバー・フローティング承認・常設チャットフッター・右ペイン4タブ・統合設定ダイアログ JS 刷新＆`web:embed` / `REQ-01`〜`REQ-08`（[D-3301]〜[D-3308]） | `packages/agent_workbench/web/js/03_pane_left_and_header.js`, `04_pane_center_chat.js`, `05_pane_right_kanban.js`, `06_pane_right_boards_profiles.js`, `07_pane_right_growth_logs.js`, `08_ws_and_init.js`, `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`mise run web:embed` 生成） | `openSettingsDialog` と 5 導線、フローティング承認描画、常設 `#chat-activity-bar`、全画面フォーマッタ＆右揃え `.col-num`、常時赤ボタン廃止、プライマリ単一化、日本語ラベル統一、`__fmWorkbenchHelpers` 公開、`mise run web:embed` & `mise run web:check` 合格、互換維持 5 テストファイル全件 pass | Wave 2（依存: WP-1）。`mise run web:embed && mise run web:check` + 互換維持 5 テスト実行 |
| **WP-3** | 既存 UI テスト 3 ファイル同期・新規 GUI 一新契約テスト追加・current docs 同期 / `REQ-01`〜`REQ-08`（[D-3301]〜[D-3308]） | `packages/agent_workbench/test/kanban_workbench_ui_test.dart`, `packages/agent_workbench/test/kanban_improvement_ui_test.dart`, `packages/agent_workbench/test/kanban_mainline_integration_bridge_and_ui_test.dart`, `packages/agent_workbench/test/kanban_gui_overhaul_ui_test.dart`（新設）, `docs/ref_app.md`, `docs/feature.md` | 更新 3 テスト＋新設 `kanban_gui_overhaul_ui_test.dart`＋既存全テストを含む `packages/agent_workbench/test` 全件 pass、`docs/ref_app.md` と `docs/feature.md` が As-Built 仕様と一致 | Wave 3（依存: WP-2）。`mise exec -- dart test packages/agent_workbench/test` + `mise run analyze` |
| **WP-4** | 独立検証（3 `.exe` AOT `mise run build`・全体 `mise run check`・Headless Edge CDP 実ブラウザ `E2` 計測＆清掃） / `REQ-01`〜`REQ-08`（[D-3309]） | 製品コード編集なし（`.planworks/e2_headless_edge_verify.dart` を一時作成・実行・完了後削除、`build/*.exe` ビルド更新） | 稼働中プロセス非ロック確認の上 `mise run build` 成功 → 最新 `.exe` に対する `mise run check` エラー・警告ゼロ、Headless Edge CDP `E2` で `40px` ヘッダー／サブバー Y 座標一致・全シナリオ前後シフト `0px`・モーダル承認非デッドロック・設定ダイアログ全導線が実測合格、`.planworks/` 残留 0 件 | Wave 4 Gate（依存: WP-3）。`mise run build` → `mise run check` → Headless Edge `E2` |

---

## 5. 確認手順（受入条件との対応）

1. **Web アセット埋め込み同期・純粋性・契約テスト（`E1`：`REQ-01`〜`REQ-08`）**:
   ```powershell
   mise run web:embed
   mise run web:check
   mise exec -- dart test packages/agent_workbench/test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
   ```
   - `web/` 全 10 ファイルと `kanban_ui_assets.dart` が LF 完全一致し、`https?://` / `xmlns=` / `innerHTML` 等 / インライン `on*=` / `URL.createObjectURL` / `'preset:spark'` / 装飾絵文字コードポイントがすべて **0 件** であること。
   - 更新 3 テスト・新設 `kanban_gui_overhaul_ui_test.dart`・互換維持 5 テストがすべて pass すること。
2. **単体 AOT ビルド・全体厳格静的解析・全 14 パッケージ回帰テスト（`E1`：`REQ-08`、`RV-006`）**:
   ```powershell
   mise run build
   mise run check
   ```
   - リビルド前に稼働中の `agent_os_daemon.exe` / `acp_cli_client.exe` / `acp_kanban_app.exe` がないことを確認したうえで、先に `mise run build` で最新の `build/*.exe` 3 本を生成し、その最新バイナリに対して `mise run check`（`analyze` + `web:check` + `stage3_architecture_and_purity_test.dart` を含む全 14 パッケージ `test`）を実行してエラー・警告 0 件・全テスト pass を確認する。
3. **Headless Edge CDP 実ブラウザレンダリング・ゼロシフト計測（`E2`：`REQ-01`〜`REQ-07`）**:
   ```powershell
   mise exec -- dart run .planworks/e2_headless_edge_verify.dart
   ```
   - `[D-3309]` に従い実 Chromium（Microsoft Edge Headless）上で `getBoundingClientRect()` と `getComputedStyle()` を計測し、3 ペイン `.pane-header` の `height === 40` & `top`/`bottom` Y 座標差 `0px`、5 シナリオすべての前後レイアウトシフト `0px`、各領域の `.primary` 個数上限、常時赤ボタン不在＆削除確定モーダル赤限定、`tabular-nums`＆数値列右揃え、`preset:spark` 2 文字モノグラムフォールバック、右ペイン 4 タブ＆`#settings-dialog` 5 導線開閉がすべて合格することを確認する。
   - 検証完了後、`.planworks/e2_headless_edge_verify.dart` を削除し `.planworks/` 配下に一時ファイルが残っていないことを確認する。
4. **current docs 同期・非対象保護確認（`E3`：`REQ-08`）**:
   - `jj status` / `jj diff` で `packages/agent_workbench` 以外の 13 パッケージおよび `packages/agent_workbench/lib/src/{server,bridge}` に意図しない変更がないこと、`docs/ref_app.md` と `docs/feature.md` が右ペイン 4 タブ＋統合設定ダイアログ構成に正しく同期していることを確認する。

---

## 6. 所見・変更履歴（notes）

- `worklog: disabled` のため、判断経緯・レビュー所見対応・実装時のデバッグ 4 行証跡（`症状 → 仮説 → 修正 → 確認`）は本節へ記録する。
- **採用判断と検討した代案**:
  - **設定 UI の配置**: 右ペイン 5 タブ維持案や別ページ遷移案に対し、シングルページ 3 ペインの作業コンテキストを失わずトップバーの過密も同時に解消できる「左サイドナビ付き `<dialog id="settings-dialog">`（4 セクション）集約＋右ペイン実作業 4 タブ化」（利用者合意①）を採用。
  - **承認リクエスト表示**: ヘッダー直下インライン展開案は発生／解消のたびに 3 ペイン全体を上下に押し揺らすため却下し、「右下 `position: fixed` フローティングカード（`#permission-banner` 内 `#global-permissions`）＋トップバー件数バッジ `#btn-topbar-permissions`」（利用者合意②）を採用。既存 `kanban_workbench_server_test.dart` の `#global-permissions` / `buildPermissionBox(perm)` 契約とも完全両立させた。
  - **動的 SVG 生成の不採用**: JS 内で `document.createElementNS('http://www.w3.org/2000/svg', ...)` を用いる案は `E3-4` の `https?://` リテラル 0 件契約に違反するため不採用とし、HTML テンプレート内の `xmlns` なし静的単色 `<svg>` と CSS `.status-dot` / `.pulse-dot` の組み合わせを採用。
- **独立計画レビュー所見と対応（`r1` → `r2`）**:

| ID | レベル | 対象 | 所見概要 | 採否・対応内容（`r2`） |
| --- | --- | --- | --- | --- |
| **RV-001** | `Must-fix` | `[D-3306]`, `[D-3307]`, `05_pane_right_kanban.js` | `<dialog>.showModal()` の `#top-layer` / `inert` により、モーダル開示中に `#toast-bar` が暗幕背面に隠れ、`plan_squash` 等での `#permission-banner` がクリック不能（デッドロック）になる | **採用・反映済み**: ①`#toast-bar` に `popover="manual"`（UA スタイルリセット＋`hidePopover()`/`showPopover()`）を導入して `showModal()` 開示中も `#top-layer` 最前面で視認可能にし、②`submitPlanSquashDialog()` で `await planSquashApi(...)` 呼び出し直前に `#plan-squash-dialog` / `#card-editor-dialog` を `.close()` して `inert` を解除、③任意モーダル開示中に保留承認がある場合はモーダル内ヘッダー（`#btn-settings-jump-perm` / `.dialog-perm-jump`）からワンクリックでモーダルを閉じて `#permission-banner` を展開・フォーカスする仕様を `[D-3306].1`・`[D-3306].2`・`[D-3307].2` へ明記 |
| **RV-002** | `Must-fix` | `[D-3304]`, `[D-3305]`, `[D-3306]`, `[D-3309]` | `#single-chat-header` の高さ固定／1行化と、`1440px` 幅での固定 `nowrap` バー横溢れ防止規定が未明記 | **採用・反映済み**: `#single-chat-header` を `height: 40px; flex-wrap: nowrap;`（`.single-target-info` 横 1 行＋`#single-chat-target-meta` `ellipsis`）に固定し、`.right-body` 外周 padding `0` により `.kanban-toolbar`（`40px`）と下線 Y 座標 `124px` を一致させる仕様を `[D-3305].4`・`[D-3306].3` に追記。中央モードタブ名を `1対1` / `グループ` に簡潔化し（`#chat-stream-badge` 非表示）、全固定バーの `button` `flex-shrink: 0`・可変テキスト `ellipsis`・`.kanban-toolbar select` `max-width: 140px`、および `[D-3309]` の `1440x900` 非クリップ＆長尺モデル名ペルソナ切替 `0px` シフト実測を追加 |
| **RV-003** | `Must-fix` | `[D-3306].5`, `[D-3309]` | オーバーレイ化した `#kanban-error-banner` の手動消去導線と、`#shared-board-external-banner` の `.sb-toolbar` 遮蔽回避が未明記 | **採用・反映済み**: `#kanban-error-banner` に閉じるボタン `#btn-kanban-error-close`（`×` → `clearKanbanErrorBanner()`）を追加し、`#shared-board-external-banner` は `.sb-toolbar` に一切被らない `#rtab-panel-shared-board` 右下（`bottom: 16px; right: 16px; top: auto;`）へ配置のうえ一時非表示ボタン `#btn-sb-external-dismiss` を追加する仕様を `[D-3306].5`・`[D-3309]` に明記 |
| **RV-004** | `Suggest` | `[D-3306].2` | `#btn-perm-collapse` と `#btn-topbar-permissions` のクリック配線明記 | **採用・反映済み**: `permDrawerCollapsed` トグル（`#btn-perm-collapse`）と最小化解除・展開フォーカス（`#btn-topbar-permissions`）および新規到着時の自動展開を `[D-3306].2` に明記 |
| **RV-005** | `Suggest` | `[D-3301].1`, `[D-3307].2` | `#pf-target-selector` の同期・配線、設定保存時のモーダル開閉挙動、旧絵文字アイコンの正規化明記 | **採用・反映済み**: `[D-3301].1` で旧絵文字アイコンを含む非許可アイコン文字列の自動モノグラムフォールバックと `profileEditorIcon = ''` 正規化を明記し、`[D-3307].2` で `#pf-target-selector` の選択肢同期＆`change` → `selectPersona` 配線、および `submitWorkspaceSwitch()`（成功時クローズ）と `saveRuntimeLimitsDialog()`／`submitProfileForm()`（連続設定のため閉じずに最前面 `popover` トースト通知）の開閉ポリシーを明記 |
| **RV-006** | `Suggest` | `WP-4`, `§5.2` | 最新 `build/*.exe` に対して `stage3_architecture_and_purity_test.dart` を走らせるためのコマンド順序 | **採用・反映済み**: `WP-4` と `§5.2` の実行順序を「稼働中 `.exe` 非ロック確認 → `mise run build` → `mise run check`」に更新 |

- **変更履歴**:
  - `r1`（2026-12-31、基準親コミット `0d1651b0` / `kpvnrwko`）: 初版作成（Lv.3 `architect`）。`packages/agent_workbench/web/` 全 10 ファイルおよび既存テスト全ファイルの機械検索・実コード照合に基づき `[D-3301]`〜`[D-3309]` と `WP-1`〜`WP-4` を策定。
  - `r2`（2026-12-31、基準親コミット `0d1651b0` / `kpvnrwko`）: Lv.3 `reviewer`（`5e2ed9e1-7de0-4652-ad59-80f9a490a57c`）所見 `RV-001`〜`RV-006`（`Must-fix` 3 件・`Suggest` 3 件すべて採用）を反映。
