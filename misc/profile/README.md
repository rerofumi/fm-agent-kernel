# サンプルプロファイル：ネル & ソル (`misc/profile`)

FM Agent OS の公式マスコット **ネル（Nel）** と **ソル（Sol）** のサンプルペルソナ定義です。

## 収録構成

```text
misc/profile/
├── README.md
├── WORKSPACE.md          # 共通のチーム方針
└── profiles/
    ├── nel/              # ネル（黒×紫 / カーネル・制約・レビュー・監査寄り）
    │   ├── profile.yaml
    │   ├── SOUL.md
    │   ├── AGENTS.md
    │   ├── MEMORY.md
    │   ├── icon_nel_1.png
    │   └── nel_1.png
    └── sol/              # ソル（白×オレンジ / ユーザー窓口・発想・実装推進寄り）
        ├── profile.yaml
        ├── SOUL.md
        ├── AGENTS.md
        ├── MEMORY.md
        ├── icon_sol_1.png
        └── sol_1.png
```

## 使い方

### パターン 1: 新しい Bot ホームの雛形として使う

任意の作業ディレクトリへコピーして Jujutsu (`.jj`) で初期化します。
代表 Bot（モード B）として使う場合は、`profiles/sol/`（または `profiles/nel/`）の中身を Bot ホーム直下へコピーしてください。

```powershell
# 1. サンプルをコピーして jj リポジトリ化
Copy-Item -Recurse misc\profile C:\path\to\my_bot_home
Set-Location C:\path\to\my_bot_home
jj git init

# 2. 代表 Bot としてソルを配置する場合（任意）
Copy-Item profiles\sol\* .

# 3. 起動（モード C：サブペルソナとしてネル／ソルを指定）
build\acp_cli_client.exe --bot-home C:\path\to\my_bot_home --persona nel --cwd <対象jjリポジトリ>
build\acp_cli_client.exe --bot-home C:\path\to\my_bot_home --persona sol --cwd <対象jjリポジトリ>

# 4. 3 ペイン Web ワークベンチでチーム起動
build\acp_kanban_app.exe --bot-home C:\path\to\my_bot_home --cwd <対象jjリポジトリ> --port 8765
```

### パターン 2: 既存の Bot ホームへ追加する

既存の `<bot_home>/profiles/` 配下へ `misc/profile/profiles/nel` および `misc/profile/profiles/sol` をコピーするだけで、モード C（`--persona nel` / `--persona sol`）および Web ワークベンチのシングル／グループチャット（`@nel` / `@sol` メンション）・プロファイル設定タブから利用できます。
