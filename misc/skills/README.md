# `ao-dev-framework` — FM Agent OS 専用開発プロセス Skills

`ao-dev-framework` は、**FM Agent OS (`fm-agent-kernel` / `agent_os`)** のカーネル機構（Ring 2 / Ring 3 固定プロファイル、Capability 単調減少、Jujutsu CoW 隔離ワークスペース、Workspace ⊕ Net 隔離、TTY 独占、`IoPayloadCapper` 200行/16KB 制限）にネイティブ適合させた開発プロセス Skills 一式です。

既存の汎用ハーネス向け `skills/fm-dev-*` とは別ディレクトリとして分離されており、`--skills-dir` に本ディレクトリを指定してマウントします。

## 収録スキル一覧（上流 7 スキル＋カンバン向けブリッジ 1 スキル）

| Skill | 対象プロセス | `required_capabilities` | 役割 |
| --- | --- | --- | --- |
| `ao-dev-framework` | Ring 2 `LeadAgent` | `[read, writeCow, vcsTx, procSpawn]` | 全体入口。Patch 高速フロー、Light/Full 工程切替、ターン予算管理、共通 `references/` 同梱元 |
| `ao-dev-plan` | Ring 2 `LeadAgent` | `[read, writeCow, vcsTx, procSpawn]` | 計画・範囲限定再計画（並列 `explorer`/`web_researcher`、`exec_policy` 確認、計画執筆、独立レビュー） |
| `ao-dev-implement` | Ring 2 `LeadAgent` | `[read, writeCow, vcsTx, procSpawn]` | 実装・統合・独立受け入れ・完了確定（`workspace_worker`、`kanban_task_stack`、`conflict_resolver`、`sys_tx_squash`） |
| `ao-dev-explorer` | Ring 3 `explorer` | `[read, vcsRead]` | 並列 Read-Only コード・仕様・既存 `cheatsheet`・`jj` 履歴調査（自己完結） |
| `ao-dev-reviewer` | Ring 3 `explorer` | `[read, vcsRead]` | 独立計画レビュー（Read-Only 強制、`Critical / Must-fix / Suggest` 判定、自己完結） |
| `ao-dev-worker` | Ring 3 `workspace_worker` | `[read, writeCow, exec, vcsRead]` | 隔離実装・テスト作成・API smoke（内側デバッグループ、4行証跡、早期 help、自己完結） |
| `ao-dev-acceptance` | Ring 3 減権 `verifier` / `explorer` | `[read, vcsRead]` | 独立受け入れ判定（`writeCow` 剥奪、`env_manifest` 照合、`E1` 独立再実行、REQ 判定表返却、自己完結） |
| `ao-dev-kanban` | カンバン `card:*`（Light / Full 専用ブリッジ） | `[read, vcsRead]` | カンバン前提の単一ブリッジスキル（`Kind: plan/wp/acceptance/replan`、`sys_spawn` 禁止、1カード1ファイル receipt＋2回コンパイルで上流書式と完全互換） |

## 使い方（FM Agent OS へのマウント）

### 1. CLI / Daemon / Kanban 起動時に `--skills-dir` で指定する（推奨）

```powershell
E:\programming\AI_generative\fm-agent-kernel\build\acp_cli_client.exe `
  --cwd <対象jjリポジトリ> `
  --max-steps 192 `
  --skills-dir E:\programming\AI_generative\fm-dev-process-skills\ao-dev-framework
```

※ `--skills-dir` は複数回指定可能です（プロジェクト固有スキルとの併用可）。環境変数 `AGENT_OS_SKILLS_DIR`、または対象リポジトリの `<repo>/.agent_os/skills/` へ `ao-dev-*` の 7 ディレクトリを配置する方法でも利用できます。

### 2. プロンプトでの依頼例

- **一気通貫（計画〜実装〜独立受け入れ〜確定）**:
  `ao-dev-framework スキルを読んで従い、<作りたい機能・修正内容> を Light tier（または Full / Patch）で進めてください。`
- **計画の作成と独立レビューまでで一旦止める**:
  `ao-dev-plan スキルを読んで従い、<要望> の計画を Full tier で作成して ready まで進めてください。`
- **`ready` 済み計画から実装を進める / 中断から再開する**:
  `ao-dev-framework（または ao-dev-implement）スキルを読んで従い、/workspace/docs/plan_YYYYMMDD_xxx を進めてください。`

## 設計ドキュメントと整合性検証

- 設計背景・ギャップ分析・詳細仕様: [`../docs/agent_os_develop/`](../docs/agent_os_develop/00_overview_and_gap_analysis.md)
- パッケージ検証コマンド（Python 標準ライブラリのみ）:
  ```powershell
  python scripts/check_ao_skills.py
  ```
