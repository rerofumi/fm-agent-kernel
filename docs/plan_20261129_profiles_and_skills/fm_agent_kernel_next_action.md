# fm-agent-kernel 次期アーキテクチャ設計書
**〜 マルチペルソナ Bot ＆ カンバン型タスクボード・自己進化スキル基盤への拡張 〜**

- **対象リポジトリ**: `https://github.com/rerofumi/fm-agent-kernel`
- **作成日**: 2026-11-29
- **概要**: CLI / ACP 経由のコードエージェント基盤である `fm-agent-kernel` を拡張し、専用 `jj`（Jujutsu）リポジトリをホームとする「複数ペルソナ常駐 Bot アプリ」および「カンバン型タスクボードアプリ」、ならびに「作業経験を通じた `skills` の自己更新（記憶と成長）」を実現するための全体アーキテクチャ定義。

---

## 1. エグゼクティブサマリと進化の方向性

### 1.1 パラダイムシフト
次期ステップへの展開は、単なるフロントエンド UI の追加ではなく、`fm-agent-kernel` が**「クライアント主導の単発セッション実行器」から「イベント駆動・マルチテナントの常駐アクター OS」へと進化すること**を意味する。

### 1.2 単一基盤で透過的に支える3つの運用モード
マイクロカーネルの純粋性を維持しつつ、以下の3形態すべてを単一のコンテキスト合成・実行パイプラインで扱う。

1. **CLI / ACP コードエージェントモード**: 通常の開発リポジトリ上で起動。`SOUL.md` や `MEMORY.md` は不要であり、対象リポジトリ内の `AGENTS.md` や `.agents/skills/` が存在すれば開発規約・スキルとして自動適用する。
2. **シングル Bot（ルート代表）モード**: 専用 `jj` リポジトリのルート直下に置かれた `{AGENTS, SOUL, MEMORY}.md` と `skills/` を読み込み、1人のパートナー Bot として対話・作業・自己成長を行う。
3. **マルチペルソナ ＆ カンバンモード**: ルート代表ペルソナに加え、`profiles/{id}/` 配下の各サブ Bot が固有の `{AGENTS, SOUL, MEMORY}.md` と `skills/` を持って並行稼働し、必要に応じて外部のソフトウェア開発リポジトリを作業対象としてマウントする。

### 1.3 現行構成と次期構成の構造的差分

| 設計軸 | 現行（CLI / ACP コードエージェント） | 次期構成（Multi-Persona Bot ＆ カンバンボード） |
| :--- | :--- | :--- |
| **起動トリガー** | 人間の入力待ち（1リクエスト＝1ターン実行） | チャット発言・メンション・カード状態遷移・タイマーの複合イベント駆動 |
| **実行単位** | 単一アクティブセッション（1プロセス＝1対話） | `(persona_id, thread_or_card_id)` をキーとする複数アクターの並行稼働 |
| **プロンプト構成** | カレントワークスペース中心の静的構成 | ルート代表／サブ Bot／対象リポジトリの階層解決とキャッシュ最適化合成 |
| **記憶と成長** | セッション終了で揮発（外部ファイル手書き） | 作業完了ごとの内省（Retrospective）による `skills/` と `MEMORY.md` の自律進化 |
| **ファイル操作境界** | カレントディレクトリ全体への自由な読み書き | 自身の記憶領域・共有領域・他 Bot 領域・対象コードベースの厳格な Path ACL |
| **待機・終了状態** | 応答完了でターン終了、確認は同期ストリーム | `complete` / `needs_input` / `blocked` 等の構造化停止とステートフル再開 |
| **VCS（`jj`）の役割** | 開発対象コードの変更管理 | Bot 自身の記憶・人格・スキル成長・タスク状態のイミュータブル永続化基盤 |

---

## 2. 認知アーキテクチャと専用 `jj` リポジトリ構造

### 2.1 ペルソナを構成する4要素の責務分離
長期運用において「経験豊富になるほどベースコンテキストが肥大化し、推論精度と速度が劣化する」というジレンマを解消するため、再現可能なノウハウ（How-to）の蓄積先を段階的開示（Progressive Disclosure）可能な `skills/` に集約する。

| 要素 | 認知モデル上の役割 | 記録する内容 | コンテキスト展開方式 | 更新頻度・タイミング |
| :--- | :--- | :--- | :--- | :--- |
| **`SOUL.md`** | **自己同一性（Identity）** | 価値観・美意識・口調・思考の癖・譲れない判断軸 | 常駐（キャッシュ最上位） | 極低（人格の転機・明示指示のみ） |
| **`AGENTS.md`** | **憲法・職能定義（Role）** | 担当責務・権限境界・他 Bot やボードとの連携規約 | 常駐（キャッシュ上位） | 低（チーム編成・役割変更時） |
| **`MEMORY.md`** | **エピソード・状況記憶（Index）** | ユーザーの好み・関係性・進行中の文脈・案件固有の事実（Who / What） | 常駐（サイズ上限維持） | 中（事実の変化・定期圧縮時） |
| **`skills/`** | **手続き的記憶・熟練（Growth）** | 作業から得た実践手順・判断ヒューリスティクス・失敗回避策・定型スクリプト（How-to） | **カタログのみ常駐＋必要時オンデマンド展開** | **高（作業完了ごとの内省フェーズ）** |

### 2.2 専用 `jj` リポジトリ（Bot ホーム）のディレクトリ構造
ルートの `AGENTS.md` に「リポジトリ全体の共通規約」と「代表キャラクター固有の振る舞い」を混在させると、サブ Bot 起動時に人格混線または共通規約欠落が起きる。そのため、全 Bot 共通の `WORKSPACE.md` と、代表ペルソナ用の `{AGENTS, SOUL, MEMORY}.md` を明確に分離する。

```text
bot-home-repo/                       # 専用 jj リポジトリ（agentHomeDir）
├── .jj/
├── .workspaces/                     # 並列ジョブ実行時に自動生成・破棄される jj workspace 群
├── WORKSPACE.md                     # [任意・全Bot共通] リポジトリ構造・ボード規約・共通システムルール
├── AGENTS.md                        # [代表Bot] 役割定義・判断権限・オーケストレーション規約
├── SOUL.md                          # [代表Bot] 人格・価値観・口調・ユーザーとの距離感
├── MEMORY.md                        # [代表Bot] エピソード記憶・ユーザー理解・長期コンテキスト
├── skills/                          # [代表Bot固有の成長領域] 要件整理・進行管理・対話スキル等
│   └── requirement-breakdown/
│       ├── SKILL.md
│       └── templates/
├── shared/                          # 全ペルソナ共通の知識・共有スキル領域
│   ├── glossary.md
│   └── skills/                      # 個人スキルから昇格されたチーム共通スキル
│       └── jj-safe-workflow/
│           └── SKILL.md
├── profiles/                        # 追加ペルソナ格納ディレクトリ
│   ├── architect/
│   │   ├── profile.yaml             # 任意メタデータ（Frontmatter でも代替可能）
│   │   ├── AGENTS.md                # 専門職能・担当フェーズ・完了基準
│   │   ├── SOUL.md                  # 人格・思考スタイル・掛け合いトーン
│   │   ├── MEMORY.md                # 専門領域での状況記憶インデックス
│   │   ├── journal/                 # 日次の軽量気づきログ（睡眠フェーズでの蒸留元）
│   │   └── skills/                  # [architect固有の成長領域] 設計・構造化スキル群
│   ├── implementer/
│   │   ├── AGENTS.md
│   │   ├── SOUL.md
│   │   ├── MEMORY.md
│   │   └── skills/                  # [implementer固有の成長領域] 実装・デバッグ勘所
│   └── reviewer/
│       └── ...
└── board/                           # カンバンタスクボードの状態・カード別データ
    └── cards/
        └── t_01j9x8k2/
            ├── card.md              # 要求・状態・アサイン・予算/試行回数メタデータ＋議論ログ
            └── artifacts/           # タスク成果物・検証証跡
```

- **代表ペルソナのフォールバック解決**: `profiles/` が空のとき、または宛先未指定の対話では、ルート直下の `{AGENTS, SOUL, MEMORY}.md` と `./skills/` を `default`（代表）プロフィールとしてロードする。
- **スキル継承境界**: ルート直下の `./skills/` は代表ペルソナ個人の熟練スキルであり、サブ Bot には自動継承させない。全 Bot で共有すべきスキルは `shared/skills/` に配置する。

### 2.3 二層マウント分離（Bot ホームと開発対象リポジトリの分離）
カンバンから「PC 内の別ディレクトリにある既存ソフトウェアプロジェクトの改修」を実行できるよう、Engine の実行コンテキストでは以下の3つの論理パスを分離保持する。

- **`agentHomeDir`**（任意）: 専用 `jj` リポジトリのルートパス。CLI 単体利用時は `null`。
- **`personaDir`**（任意）: 稼働ペルソナのルート。代表 Bot なら `agentHomeDir`、サブ Bot なら `agentHomeDir/profiles/{id}`。CLI 単体利用時は `null`。
- **`targetWorkspaceDir`**（必須）: ファイル編集・シェル実行・LSP/ACP ツールが操作対象とする作業ディレクトリ。Bot ホーム内作業時はカード専用ワークスペース、外部開発時は対象プロジェクトのローカルパスを指す。

---

## 3. コンテキスト読込・合成パイプライン（`ContextAssembler`）

### 3.1 マイクロカーネルにおける責務分離
Kernel のコアループ自体には特定のファイル名（`SOUL.md` 等）をハードコードせず、優先度・キャッシュ階層・サイズ上限を持つ `PromptSegment` を集約する **`ContextAssembler`** をコアに定義する。その上に標準の `ContextProvider`（`PersonaContextLoader`, `SkillResolver`, `ProjectRulesLoader`）をプラグインとして接続する。

### 3.2 3モード統合の論理スロット解決マトリクス
「ペルソナ自身の職能としての `AGENTS.md`」と「開発対象リポジトリの規約としての `AGENTS.md`」を上書きせず両立させるため、以下の6スロットで解決する。

| 論理スロット | 役割と意味論 | CLI / ACP 単体モード | ルート代表 Bot モード | サブ Bot（外部リポジトリ作業時） | 欠損時の挙動 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Workspace Common** | Bot ホーム全体の共通憲法 | 読まない | `agentHomeDir/WORKSPACE.md` | `agentHomeDir/WORKSPACE.md` | セグメント省略 |
| **Persona Identity** | 人格・口調・価値観の核 | 読まない | `agentHomeDir/SOUL.md` | `personaDir/SOUL.md` | セグメント省略 |
| **Persona Role** | 担当職能・判断権限・行動原則 | 読まない | `agentHomeDir/AGENTS.md` | `personaDir/AGENTS.md` | セグメント省略 |
| **Project Rules** | 作業対象コードベース固有の規約 | `targetWorkspaceDir/AGENTS.md` | `targetWorkspaceDir/AGENTS.md`（※重複除外） | `targetWorkspaceDir/AGENTS.md` | セグメント省略 |
| **Skill Catalog** | 利用可能なスキルの目次（Tier 1） | `targetWorkspaceDir/.agents/skills/` | `shared/skills/` ＋ `agentHomeDir/skills/` | `shared/skills/` ＋ `personaDir/skills/` ＋ 対象リポジトリスキル | カタログ空として処理 |
| **Episodic Memory** | 長期記憶・関係性インデックス | 読まない | `agentHomeDir/MEMORY.md` | `personaDir/MEMORY.md` | セグメント省略 |

- **同一パスの重複排除（Canonical Path Deduplication）**: `personaDir` と `targetWorkspaceDir` が同一の場合、正規化絶対パスを比較し、`Persona Role` で読み込み済みの `AGENTS.md` を `Project Rules` 側で自動スキップする。

### 3.3 ローダー前処理の5原則

1. **YAML Frontmatter の抽出と本文からの除去**:
   `profile.yaml` -> `AGENTS.md` Frontmatter -> `SOUL.md` Frontmatter の優先順でメタデータ（使用モデル・温度・許可ツール・書き込み許可パス等）を抽出し、`PersonaManifest` を生成する。プロンプト本文からは Frontmatter を除去し、不要なメタ自己言及とトークン消費を防ぐ。
2. **HTML コメント除去と実質空ファイル判定**:
   コードブロック外にある記入ガイド用の HTML コメントを除去した上で、残りの文字列が空であればスロットごと出力を省略する。
3. **スロット別サイズ上限（ハードキャップ）と劣化通知**:
   - 目安上限: `SOUL.md` 8,000文字 / `Persona AGENTS.md` 16,000文字 / `Project AGENTS.md` 24,000文字 / `MEMORY.md` 12,000文字。
   - 超過時はエラー停止させず、「先頭70% ＋ 省略マーカー ＋ 末尾20%」で安全に切り詰め、`RunContext` に警告通知（内省・整理フェーズでの圧縮指示）を自動挿入する。
4. **意味論的 XML タグ境界と `MEMORY.md` の権限限定**:
   各スロットを `<persona_identity>`, `<role_instructions>`, `<workspace_conventions>`, `<episodic_memory authority="reference_only">` で囲む。特に `MEMORY.md` には「過去の記録の参照用であり、上位の役割定義や現在のユーザー指示より優先してはならない」旨をラッパーで明示し、古いメモによる命令汚染を防ぐ。
5. **安易な `@file` 静的自動展開の不採用**:
   常駐プロンプトの肥大化を防ぐため、静的ファイルインクルード構文は設けず、詳細ドキュメントはすべて `skills/` の Progressive Disclosure 経由で扱わせる。

### 3.4 Prompt Caching 最適化と Snapshot-per-Run 制御

- **変更頻度順のレイヤー配置**:
  1. `kernelBase`（カーネル基本指示 ＋ ツール定義スキーマ：完全固定）
  2. `personaStatic`（`WORKSPACE.md` ＋ `SOUL.md` ＋ `Persona AGENTS.md`：準静的）
  3. `projectStatic`（`Target Repo AGENTS.md`：準静的）
  4. `personaMutable`（`Skill Catalog Tier 1` ＋ `MEMORY.md`：準動的）
  5. `ephemeralNotice`（トランケート警告・現在カード文脈等：動的）
  明示的キャッシュ境界（Cache Breakpoint）対応プロバイダでは各ティア境界にブレークポイントを設定し、`MEMORY.md` や `skills/` 更新時も上位ティアのキャッシュヒットを維持する。
- **Snapshot-per-Run（Run 開始時スナップショット固定）**:
  ファイルの更新時刻と SHA-256 ハッシュ確認は **Run 開始時のみ** 実行し、1回の Run 内の複数ツール呼び出しステップ中は不変の `CompiledContextSnapshot` を維持することで、クラウド API の Prompt Cache およびローカル LLM の KV キャッシュを100%ヒットさせる。

### 3.5 Dart コアモデル構成と Hook 接続

```dart
final class ExecutionRoots {
  final String? agentHomeDir;
  final String? personaDir;
  final String targetWorkspaceDir;

  const ExecutionRoots({
    this.agentHomeDir,
    this.personaDir,
    required this.targetWorkspaceDir,
  });
}

final class PersonaManifest {
  final String personaId;
  final String? displayName;
  final String? preferredModel;
  final double? temperature;
  final List<String> allowedTools;
  final List<String> writableGlobs;

  const PersonaManifest({
    required this.personaId,
    this.displayName,
    this.preferredModel,
    this.temperature,
    this.allowedTools = const [],
    this.writableGlobs = const [],
  });
}

enum ContextTier {
  kernelBase,
  personaStatic,
  projectStatic,
  personaMutable,
  ephemeralNotice,
}

final class PromptSegment {
  final String id;
  final ContextTier tier;
  final String sourcePath;
  final String contentHash;
  final String renderedContent;
  final bool wasTruncated;

  const PromptSegment({
    required this.id,
    required this.tier,
    required this.sourcePath,
    required this.contentHash,
    required this.renderedContent,
    this.wasTruncated = false,
  });
}
```

- **モデル切り替え Hook 連携**: `PersonaManifest.preferredModel` を参照し、ペルソナごとの最適モデルへ自動ルーティングする。
- **Path Guard（Permission Hook）連携**:
  - **通常作業中（`RunPhase.task`）**: 自身の `SOUL.md` / `AGENTS.md` および他 Bot の `profiles/{other}/` への書き込みをブロック（他 Bot の `MEMORY.md` は読み取りも原則不可視化して視点の独立性を保護）。
  - **事後内省中（`RunPhase.retrospective`）**: `targetWorkspaceDir` のプロダクトコード変更を禁止し、自身の `personaDir/skills/` と `personaDir/MEMORY.md` のみ更新を許可する。

### 3.6 初期導入と運用を支える2つの周辺機能
1. **Bootstrap（誕生 / Genesis）モード**: Bot モード起動時にルートの `SOUL.md` が未作成である場合、Kernel 内蔵の Bootstrap Seed プロンプトを注入し、ユーザーとの最初の対話を通じて初期の `{SOUL, AGENTS, MEMORY}.md` を自己生成・初回コミットする体験を提供する。
2. **コンテキスト診断（`context inspect`）**: LLM を呼ばずに `ContextAssembler` の合成結果（読込ファイル一覧・各セグメントの文字数/推定トークン数・適用モデル・トランケート警告有無）を出力する CLI サブコマンドおよび UI 向け API を提供する。

---

## 4. 「Skills ＝ 記憶と成長」自己進化アーキテクチャ

### 4.1 自己進化メタデータ付き `SKILL.md` 仕様
Bot 自身が育成するスキルには、鮮度・成熟度・出自・実績を追跡するメタデータを持たせ、`stats` は Kernel 側のテレメトリ機構が自動更新する。

```yaml
---
name: dart-isolate-cancellation
description: DartのIsolate間で長時間タスクを安全に中断・リソース解放する実装と検証手順。非同期ワーカー設計やタイムアウト処理時に使用する。
version: 4
maturity: verified              # tentative（仮説段階） | verified（複数回実証済） | core（中核スキル）
origin_contexts:
  - card:t_01j9x8k2
  - card:t_01ja2m9p
stats:                          # Kernel が自動記録（LLM による直接編集不可）
  activated_count: 7
  success_count: 6
  rework_count: 1
  last_used_at: "2026-11-28T23:30:00+09:00"
  last_updated_at: "2026-11-28T23:35:00+09:00"
---
```

### 4.2 `SkillResolver` と 3段階 Progressive Disclosure
- **Tier 1（常駐カタログ）**: `name`, `description`, `maturity` のみを抽出した軽量リスト（1スキル約40〜60トークン）を常駐プロンプトへ注入する。数百スキルに成長しても初期状態と変わらない軽快さを維持する。
- **Tier 2（オンデマンド本文展開）**: ツール `activate_skill(name)` 呼び出し時に `SKILL.md` 本文を展開し、`RunContext` に使用履歴を記録する。
- **Tier 3（付随リソース参照）**: `references/`, `templates/`, `scripts/` 配下の詳細資料は `read_skill_resource(name, relative_path)` で必要時のみ読み込む。

### 4.3 「本作業」と「事後内省」の二段階ライフサイクル分離
本作業ループの末尾で「ついでにスキル更新」を行わせると、応答遅延・コンテキスト疲労による低品質な記述・書き込み権限境界の崩壊を招く。そのため、Engine レベルで2つのフェーズを非同期分離する。

```text
[1. Task Phase (本作業実行)]
  - 書き込み許可: targetWorkspaceDir（カード作業領域 / 対象コードベース）
  - skills/ は Read-Only（Tier 1 カタログ参照 ＋ activate_skill 展開のみ）
  - 完了と同時にユーザー応答 / カンバン状態遷移を即時確定
        |
        v (内部 Event Bus が実行トレースを低優先度キューへ投入)
[2. Retrospective Phase (事後内省・スキル進化ジョブ)]
  - 書き込み許可: 自身の skills/ および MEMORY.md のみ
  - 入力: TrajectoryDistiller が抽出した構造化軌跡サマリ ＋ 自身の SOUL.md / AGENTS.md ＋ 既存スキル一覧
  - 専用システムコールでスキル作成・パッチ・統合・または更新なし（No-op）を実行
  - Kernel Validator 検証通過後、jj で [growth:{persona_id}] コミットを自動確定
```

### 4.4 内省トリガーの粒度制御と `TrajectoryDistiller`
- **カンバンカード実行時**:
  - `Review` から `Done` への到達時（成功パターンの定着）。
  - `Review` から `In Progress` への差し戻し時、または `Needs Input` / `Blocked` からの解決時（摩擦・手戻りからの高価値な学習）。
- **ルート代表ペルソナの対話時**:
  - 雑談の1往復ごとには発火させず、「カード起票・複合ツール実行・サブ Bot 連携」を伴う実質タスクの区切り（アイドルタイマー発火時や話題転換時）、または「ユーザーからの修正指摘」を受けた直後に発火させる。
- **`TrajectoryDistiller`**: 生ログ全文ではなく、「ゴールと受入条件」「使用した既存スキル」「摩擦イベント（エラー・テスト失敗・リトライ・質問・レビュー指摘）」「突破口となったアクション」を抽出して内省フェーズへ渡す。

### 4.5 スキル編集専用システムコールと Kernel Validator Hook
- `skill_noop(reason)`: 新規の汎用知見がない場合に「更新しない」ことを明示選択させる必須コール（無理な追記による品質劣化を防止）。
- `skill_create(name, description, content, resources)`: 新規スキル作成（初期状態は自動的に `maturity: tentative`）。
- `skill_patch(name, summary_of_learning, updated_description, patch_operations)`: 既存スキルの手順洗練・Pitfalls 追記。
- `skill_consolidate(source_skills, merged_skill)`: 類似スキルの統合整理。
- `skill_propose_shared(name, reason)`: 他ペルソナにも有用な個人スキルを `shared/skills/` への昇格候補として提案。
- **Validator Hook**: YAML スキーマ整合性、`description` 文字数上限（200文字以内）、`SKILL.md` 本文行数上限（300行以内、超過時は `references/` への分割を要求）を機械的に検査する。

### 4.6 自律スキル進化の4つの病理と対策アーキテクチャ

1. **一発経験への過学習と「迷信」の定着防止**:
   - 内省プロンプトで「今回固有の偶発要因」と「再利用可能な一般構造」を対比分離させる。
   - 新規・大幅改訂スキルは `tentative` とし、別タスクで実際に `activate_skill` されて差し戻しなく `Done` に至った回数が閾値（例：3回）を超えた時点で Engine が `verified` へ自動昇格させる。逆に差し戻しが発生した場合は次回内省で修正・破棄を促す。
2. **スキル乱立（Skill Sprawl）の防止**:
   - `skill_create` 実行時に既存スキルの `name` / `description` との類似度検査を行い、類似スキルが存在する場合は `skill_patch` へ誘導する。
   - 定期アイドル時（睡眠フェーズ）に **Skill Defragmentation ジョブ** を実行し、長期未使用スキルのアーカイブ化と重複スキルの統合を行う。
3. **ペルソナ均質化（キャラ溶け）の防止**:
   - 内省フェーズの最上位にその Bot 自身の `SOUL.md` と `AGENTS.md` を注入し、「自身の価値観と職能のレンズを通して何を技として持ち帰るか」を抽出させることで、同一カードの経験からでも代表・設計・実装・レビューがそれぞれ異なる専門スキルを獲得するようにする。
   - `MEMORY.md` も日中は `journal/YYYY-MM-DD.md` への軽量追記にとどめ、睡眠（Consolidation）サイクルで `SOUL.md` の視点から固定サイズ内へ蒸留する。
4. **`jj` 履歴を活用した Growth Timeline UI とワンクリック巻き戻し**:
   - `[growth:{persona_id}]` プレフィックス付きの `jj` チェンジ履歴を UI 上の「成長タイムライン」として可視化する。
   - 誤った学習（悪癖）を見つけた際は該当チェンジを `jj backout` / 復元するだけで安全に忘却させ、優れた個人スキルは UI からワンクリックで `shared/skills/` へ昇格可能にする。

---

## 5. Agent Engine コアに追加すべき5つのランタイム機構

### 5.1 マルチセッション・アクター管理と優先度付き実行キュー
- 実行単位を `SessionKey(personaId, contextId)` で識別される独立アクターとして管理する。
- LLM プロバイダ別の並列度セマフォ付き **Execution Queue** を設け、以下の優先度順でスケジューリングする（ローカル LLM 利用時の詰まり防止に不可欠）。
  1. **Priority High**: ユーザーとのリアルタイムチャット応答・同期相談（`ask_persona`）
  2. **Priority Normal**: カンバンカードのバックグラウンド本作業（`RunPhase.task`）
  3. **Priority Low**: 事後内省（`RunPhase.retrospective`）・睡眠デフラグジョブ

### 5.2 内部イベントバスとトリガーディスパッチャ
- **Chat Mention Router**: `@persona_id` 指定時は該当 Bot へ、未指定時はルート代表ペルソナへディスパッチする。
- **Board State Trigger**: カンバンカードが `Ready` レーン等に遷移したイベントを購読し、担当ペルソナの実行ジョブを起動する。
- **Periodic / Idle Trigger**: アイドル時間経過や日次スケジュールで内省・記憶蒸留・滞留カード確認を発火させる。

### 5.3 構造化された停止理由（First-Class Stop Reasons）と Suspend / Resume
自律稼働中の Bot が仕様の曖昧さや前提未達に遭遇した際、推測で暴走せずワーカー資源も占有しないよう、`RunResult` に構造化終了状態を持たせる。
- `complete`: 受入条件を満たして完了（成果物パス・要約を返却）。
- `needs_input`: 人間または代表 Bot への確認が必要。質問・選択肢・再開条件を構造化出力し、セッションをシリアライズ保存してワーカーを即時解放する。回答追記イベントで Resume する。
- `blocked` / `replan_required`: 依存タスク未完了や計画破綻によるエスカレーション停止。
- `budget_exceeded`: 実行予算上限到達による強制サスペンド。

### 5.4 階層型実行予算とループ収束ガバナンス
- **計測メトリクス**: ウォールタイム、非キャッシュ入力トークン（キャッシュヒット分を除いた純粋な新規コンテキスト消費）、出力トークン、ツール呼び出し回数を Run ごとに監視する。
- **親子予算の分離計上**: オーケストレーター（代表 Bot 等）がサブ Bot を呼び出す際、親の調整予算と子の作業予算を別バケットで計上する（合算すると、適切にタスク委譲するほど親が予算切れを起こす逆転現象が生じるため）。
- **カード単位の永続カウンタ**: Run を跨いで「差し戻し累積回数」「再計画累積回数」を `card.md` メタデータで管理し、上限超過時は自動的に `needs_input` へ遷移させて無限ループを遮断する。

### 5.5 マルチクライアント対応の Daemon Gateway
既存の CLI / ACP アダプタを維持したまま、Web UI やデスクトップアプリ（Wails 等）が接続可能な双方向イベントストリーム（WebSocket または JSON-RPC over HTTP + SSE）を追加する。全ストリームイベントに `persona_id`, `context_id`, `run_phase` を付与する。

---

## 6. カンバンタスクボードと専用 `jj` ワークスペース制御

### 6.1 `BoardStateMachine` と「職務分掌」のカーネル強制
- 標準レーン遷移: `Backlog` -> `Ready` -> `In Progress` -> `Review` -> `Done`（例外系: `Needs Input`, `Blocked`）。
- **Segregation of Duties（職務分掌ガード）**: カードメタデータに `implemented_by: {persona_id}` を記録し、`Review` から `Done` への遷移システムコール（`board_transition`）は、実装担当以外のペルソナ（独立した `reviewer`、ルート代表ペルソナ、または人間）からのみ受理するよう Kernel Hook で機械的に強制する。

### 6.2 ペルソナ間連携の2系統プリミティブ
1. **`ask_persona(persona_id, question)`（同期相談 RPC）**: 代表 Bot が対話中にサブ Bot の専門視点（`SOUL.md` + `MEMORY.md` + `skills`）を借りて短時間で意見を得る読み取り専用コール。
2. **`dispatch_card(title, goal, acceptance_criteria, assignee_id, target_workspace)`（非同期カード起票）**: 実作業をカンバンカードとして切り出して `Ready` に積み、代表 Bot はユーザーへ即座に応答を返してターンを完了させる非同期連携コール。

### 6.3 `JjWorkspaceManager` による並行稼働の整合性保証
複数ペルソナが単一のワーキングコピー（`@`）を同時に書き換えて競合する事故を防ぐため、Kernel 内に VCS 統合レイヤーを設ける。

- **`jj workspace` によるジョブ隔離**: ルートのワーキングコピーは代表ペルソナの対話およびメインビュー用に保ち、バックグラウンドのカード実行や内省ジョブは `.workspaces/{run_id}/` に `jj workspace add` で軽量ワークスペースを切り出して実行する。各 Bot の書き込みパス（`profiles/{id}/` および担当 `board/cards/{card_id}/`）は互いに素であるため、完了時のリベース統合がクリーンに自動完了する。
- **Kernel 自動スナップショットと来歴記録**: LLM に手動でコミットコマンドを叩かせず、Run 完了・状態遷移・スキル更新時に Post-Run Hook が `[bot:implementer] [card:t_01j9x] ...` や `[growth:implementer] ...` といった均一なチェンジ説明文でスナップショットを確定させる。
- **コンテキスト爆発を防ぐ専用ラッパー**: エージェントに公開する履歴参照ツール（`jj_log`, `jj_diff`）では `--no-pager`, `--color=never`, および厳格な件数・文字数上限を強制する。

### 6.4 コア設計哲学：自然言語の禁止事項からシステムコール制約へ
運用上の不変条件（ファイル境界、予算上限、差し戻し回数上限、作成者とレビュアーの分離、`jj` 履歴整合性）は `AGENTS.md` に自然言語の禁止ルールとして書き足すのではなく、すべて Dart の Kernel / Hook 層で機械的に強制する。これにより、`SOUL.md` と `AGENTS.md` を「どんな価値観で、どんなゴールを目指して腕を振るうか」という肯定形の指針だけに保つことができ、小型のローカル LLM から大型クラウドモデルまで安定した推論性能を引き出せる。

---

## 7. 段階的実装ロードマップ

現在の `fm-agent-kernel` コードベースから最小の手戻りで段階的に機能を積み上げる推奨順序は以下の通りである。

### Phase 1: コンテキスト合成と段階的スキル読込基盤（CLI / ACP でも即時活用可能）
- `ExecutionRoots`, `PersonaManifest`, `ContextAssembler` の実装
- `{WORKSPACE, SOUL, AGENTS, MEMORY}.md` を読み込む `PersonaContextLoader` / `ProjectRulesLoader`（Frontmatter 抽出・サイズ上限・XML タグ境界）
- `SkillResolver`（Tier 1 カタログ注入 ＋ `activate_skill` / `read_skill_resource` ツール）
- Frontmatter 連動のモデル選択 Hook・基本 Path Guard Hook・`context inspect` 診断コマンド

### Phase 2: 自己進化（Retrospective）ループとシングルパートナー Bot 成立
- `RunPhase.retrospective` ランナーと `TrajectoryDistiller` の実装
- スキル編集専用システムコール（`skill_noop`, `skill_create`, `skill_patch`, `skill_consolidate`）と Validator Hook
- 未初期化リポジトリ向けの Bootstrap（誕生）モード実装

### Phase 3: 専用 `jj` 並列ワークスペース管理とマルチアクター常駐化
- `JjWorkspaceManager`（`jj workspace` 分離・自動来歴スナップショット・安全な履歴参照ツール）
- `SessionKey` ベースの Actor Multiplexer とプロバイダ別優先度付き Execution Queue
- 構造化停止理由（`needs_input` 等）による Suspend / Resume 機構

### Phase 4: カンバンタスクボード統合とマルチクライアント UI 連携
- `BoardStateMachine`、職務分掌ガード、親子分離型の実行予算 Watchdog
- `ask_persona` / `dispatch_card` 連携システムコールと内部 Event Bus
- カンバン結果（`Done` / `Rejected`）と連動したスキルの `tentative` -> `verified` 自動昇格ループ
- WebSocket / SSE 対応の Daemon Gateway と、Bot チャット ＆ カンバン ＆ Growth Timeline アプリケーション UI の接続