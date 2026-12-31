# 束石 (Tsuka-Ishi) — FM Agent OS

[日本語](./README.md) | [English](./README.en.md)

エージェント基盤システム **『束石 (Tsuka-Ishi)』**（`fm-agent-kernel` / FM Agent OS）は、Windows 上で動作する、**防波堤カーネル内蔵・Jujutsu (`jj`) ネイティブのマルチプロセス＆マルチワークスペース対応コーディングエージェント OS** です。

- **束石（Tsuka-Ishi / ツカイシ）**: 本プロジェクト名・このカーネルおよびシステム全体を指す愛称
- **`fm-agent-kernel`**: リポジトリ名（自作エージェント基盤）
- **Agent OS（FM Agent OS）**: `agent_kernel`・`agent_os_daemon` の上で動くシステム、設定ファイル（`.agent_os/` 等）の総称、CLI や App が動作する環境

---

## このプロジェクトって何？（ネル＆ソルの掛け合い解説）

<table>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="ソル" /><br />
      <strong>ソル</strong>
    </td>
    <td valign="middle">
      ねえねえ、ネル〜。この『束石（ツカイシ）』（<code>fm-agent-kernel</code>）があれば、AI たちがみんなで自由にコード書いたり、新しいアイデアをどんどん形にしたりできるんだよね〜？わくわくするな〜。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="ネル" /><br />
      <strong>ネル</strong>
    </td>
    <td valign="middle">
      ……できる。ただし、<strong>Ring 0 の防波堤</strong><sup>※</sup>の内側だけ。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="ソル" /><br />
      <strong>ソル</strong>
    </td>
    <td valign="middle">
      えへへ、また硬いこと言ってる〜。でもプロンプトで「変なことしないでね」ってお願いしておくだけじゃダメなの〜？
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="ネル" /><br />
      <strong>ネル</strong>
    </td>
    <td valign="middle">
      ……甘い。LLM が勘違いすればプロンプトは破られる。だから全操作をシステムコールで検問する。ファイルは仮想ファイルシステム（VFS）で境界固定、外部コマンドは Windows の <strong>Win32 Job Object</strong> で隔離、危険操作は人間の承認ゲート必須。Web 調査の子プロセスにはローカルを見せない。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="ソル" /><br />
      <strong>ソル</strong>
    </td>
    <td valign="middle">
      わぁ……それなら私が思いっきり実験して、うっかり変なコマンド打っちゃっても平気なんだね！じゃあ試しに、いくつものタスクを同時に進めてもいいかな〜？あ、もし失敗したら、ネルが綺麗に戻してほしいな〜。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="ネル" /><br />
      <strong>ネル</strong>
    </td>
    <td valign="middle">
      ……仕方ない。<strong>Jujutsu (<code>jj</code>)</strong> のトランザクション上で動かしてある。失敗しても一発で巻き戻せるし、子ワーカーごとに独立した <code>jj workspace</code> を切り出して並列作業もタスク積層（Stacked Changes）もできる。……困ったら、いつでも呼んでいい。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="ソル" /><br />
      <strong>ソル</strong>
    </td>
    <td valign="middle">
      やったー！やっぱりネルにお願いすれば何でもできちゃうね〜！じゃあカンバンボードにタスク並べて、私がコード書いて、終わったら自分で「完了！」って押しちゃおうかな〜。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="ネル" /><br />
      <strong>ネル</strong>
    </td>
    <td valign="middle">
      ……却下。<code>EPERM</code>。職務分掌ガードで、実装した本人の自己承認は禁止。……レビューは私がやるから、終わったら私に回して。
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="ソル" /><br />
      <strong>ソル</strong>
    </td>
    <td valign="middle">
      ふふ、ネルにレビューしてもらえるなら安心だね〜。しかもタスクが終わった裏側で、私たちが勝手に振り返り（内省）してスキルや記憶を育てていけるんでしょ？ローカルの <strong>Ollama</strong> でもクラウドの LLM でも <strong>計 8 プロバイダ（＋<code>openai-compat</code> 動的プラグイン）</strong> 使えるし、CLI・<strong>3 ペイン Web カンバン</strong>・Zed みたいな <strong>ACP v1 クライアント</strong> からも遊べるんだね〜。ねえネル、さっそくビルドして動かしてみようよ〜！
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="ネル" /><br />
      <strong>ネル</strong>
    </td>
    <td valign="middle">
      ……了解。手順は下。任せて。
    </td>
  </tr>
</table>

> [!NOTE]
> **※「Ring 0」の表記について**: 本プロジェクトにおける「Ring 0（および保護リング）」は、**FM Agent OS 内部のソフトウェアアーキテクチャ上の権限レイヤー（設計上の比喩）** を指しています。Windows のカーネルモード（CPU の Ring 0）やカーネルドライバとして実行されるものではありません。すべてのプロセスは通常の Windows ユーザーモードアプリケーションとして動作し、外部コマンドの隔離もユーザーモード API（Win32 Job Object 等）で実現しています（管理者権限やドライバのインストールは不要です）。

---

## ビルドの仕方

### 前提ツール

- **OS**: Windows 11 (64-bit)
- **`mise`** + **Dart SDK**（[mise.toml](./mise.toml) で `dart = "3.14.1"` を指定）
- **Jujutsu (`jj`)**（`0.47.1` / `0.46.0` 互換）

### ビルド・検証コマンド

リポジトリルートで `mise` 経由で実行します。

```powershell
# 1. 依存パッケージの解決（初回・変更時）
mise run pub:get

# 2. ネイティブ実行ファイル（.exe 全 3 本）を一括ビルド
mise run build
```

個別にビルド・検証したい場合は以下のタスクを使います。

```powershell
# 個別ビルド
mise run build:daemon   # agent_os_daemon.exe のみ
mise run build:cli      # acp_cli_client.exe のみ
mise run build:kanban   # acp_kanban_app.exe のみ（Web UI アセットの自動埋め込み込み）

# 静的解析・Web アセット同期確認・全 17 パッケージ自動テストを一括実行
mise run check
```

> ビルドされた `build/*.exe` は、`dart` や `mise` が `PATH` にない Windows 環境でも単体で動作します（リポジトリ操作のため `jj` のみ必要です）。

---

## できるファイルの説明

`mise run build` を実行すると、`build/` ディレクトリに以下の **3 つの実行ファイル** が生成されます。

| 生成ファイル | 役割 |
| :--- | :--- |
| **`build/agent_os_daemon.exe`** | FM Agent OS のカーネル本体（ACP v1 `stdio` デーモン）。全 10 種の Ring 1 サービス（`kanban` / `shared_board` / `observer` / `growth` / `conference` / `mcp_hub` / `decision` / `tool_assist` / `auto_approval` / `verification`）をプロファイル（`--profile full\|coding\|core`、既定 `full`: 10 種 / `coding`: 8 種 / `core`: 0 種）や `--enable-service` / `--disable-service`（`--no-kanban` 互換）で着脱可能（`--profile core` 時はコア 43 syscall のみ公開）。チャット（既定 `64`）／カンバン（既定 `200`、`--kanban-max-steps` 指定可）の分離ループ上限と動的設定、4 利用文脈別のモデル解決優先順（`preferredModel > fallbackModel > --model > --default-model`）、隔離ワークスペースからの親 `.agent_os/{.env,models.json}` 解決、ACP v1 マルチモーダル画像入力（PNG/JPEG/WebP インライン base64・純 Dart 無劣化 EXIF 除去・コンテキスト単位仮想メモリ＆`sys_mem_pagein` 再投影）を備え、CLI・Web アプリ・Zed 等の外部 ACP クライアントから利用できます。 |
| **`build/acp_cli_client.exe`** | ターミナル向けの対話 REPL・バッチ実行・オフライン診断（`context inspect`）用 CLI クライアント。通常リポジトリ向けの **Single Agent モード（モード A）** と、Bot ホーム自動検出／`--bot-home` による **Multi-Persona Bot モード（モード B/C：`--mode` 切替、`/use` グループ／1:1 切替、`/kanban`・`/board`・`/personas`・`/history`・`/workspace`・汎用 `/rpc`）** の 2 モードに対応しています。 |
| **`build/acp_kanban_app.exe`** | ローカル限定（`127.0.0.1`）の **3 ペイン統合 Web ワークベンチ**。ブラウザから Bot 1対1／グループチャット（1on1 モデル選択・自動リセット、無言ツール／サブプロセス実行中ドット・現在ターン表示、常設ステータスフッター）・右ペイン実作業 4 タブ（横 1 列 6 カラムカンバン［ステップ上限一時停止＆3 箇所ワンアクション「続けて」再開、自動レビュー確実遷移・未遷移時フォールバック保存・手動再レビュー・`discussionLog` 履歴表示］・共有メモ・スキル／履歴・ログ／プロセス）・左サイドナビ付き統合設定ダイアログ（無再起動ワークスペース切替・GUI 3 択承認スイッチ（手動 / AI判定 / 全自動）・分離ループ上限設定・外観テーマ切替［「設定 → 実行・承認 → 外観」でダーク／ライト即時切替、既定ダーク、`localStorage` キー `tsuka_kanban_theme` で同一 origin 共通・ポート変更非継承。OS 追従・トップバー常設ボタン・サーバー保存は対象外］・プロファイル CRUD・システム制御）および右下フローティング承認カードをゼロ・レイアウトシフトで操作できます。 |

---

## 簡単な使い方

対象となる Jujutsu（`.jj`）リポジトリを指定して起動します。ローカル Ollama 以外のプロバイダを使う場合は `.agent_os/.env` に API キーを設定してください（詳細は [docs/reference.md](./docs/reference.md) を参照）。

```powershell
# 1. CLI で単体コーディングエージェントとして起動（Single Agent モード：モード A）
build\acp_cli_client.exe --cwd <対象jjリポジトリ> --model local-ollama/gemma4:12b

# 2. CLI で Multi-Persona Bot モードを起動（モード B/C：Bot ホーム内では自動検出、--bot-home 明示も可）
build\acp_cli_client.exe --bot-home <bot_home_jjリポジトリ> --cwd <対象jjリポジトリ> --default-model local-ollama/gemma4:12b
#    起動後は既定でグループチャット（/use @<id> で 1:1 切替、/kanban・/board・/personas・/rpc を利用可能）
#    Bot ホーム内で単体モードを強制したい場合は --mode single を指定

# 3. Web カンバン＆Bot ワークベンチを起動（モード B/C：Bot ホーム指定）
build\acp_kanban_app.exe --bot-home <bot_home_jjリポジトリ> --cwd <対象jjリポジトリ> --port 8765 --default-model local-ollama/gemma4:12b

# 4. 起動前にコンテキスト・スキル・モデル設定をオフライン診断（LLM 通信ゼロ・Bot ホーム自動検出対応）
build\acp_cli_client.exe context inspect --bot-home <bot_home_jjリポジトリ> --cwd <対象jjリポジトリ>
```

### 運用上の注意

- **同一 Bot ホームへの複数 `agent_os_daemon` 同時起動禁止**: 共有テキストボード等の書き込み直列化は単一の `agent_os_daemon` プロセス内のミューテックスでのみ行われます。同一の Bot ホームに対して複数の `agent_os_daemon`（複数の `acp_cli_client`、`acp_kanban_app`、または外部 ACP クライアント）を同時に起動しないでください。複数 daemon で同一 Bot ホームを共有する構成は整合性保証およびサポートの対象外です。
- **`/board read` の本文出力とログ露出への注意**: 共有テキストボードの `/board read` はボード本文をそのまま標準出力へ書き出します。秘匿したい本文を CI ログや共有端末ログに残したくない場合は、リダイレクト先やログ収集の取り扱いに注意してください（なお `/board append` の応答・エラー出力・イベント通知には本文は出力されません）。
- **書き込みアクター記録（`human/human`）の非監査性**: CLI から実行する共有ボード・カンバン操作の `actorType` / `actorId` は現状 `human` / `human` 固定であり、実行ユーザー本人を認証・証明するものではありません。監査証跡や本人確認の用途には使用しないでください。

### Zed から ACP エージェントとして利用する

`build/agent_os_daemon.exe` は標準の **ACP v1 (`stdio`) サーバー** として動作するため、Zed の設定ファイル（Windows では `%APPDATA%\Zed\settings.json`、Zed 内でコマンドパレットから `zed: open settings file` でも開けます）の `agent_servers` に登録するだけで利用できます。

```json
{
  "agent_servers": {
    "FM Agent OS": {
      "type": "custom",
      "command": "C:\\path\\to\\fm-agent-kernel\\build\\agent_os_daemon.exe",
      "args": [
        "--default-model",
        "local-ollama/gemma4:12b"
      ],
      "env": {}
    }
  }
}
```

- **設定の反映**: `settings.json` を保存すると再起動なしで Zed の Agent Panel（`Ctrl+?`）から `FM Agent OS` を選択できるようになります。作業ディレクトリ（`cwd`）は Zed で開いているプロジェクトのパスが自動で渡されます。
- **前提条件**: Zed で開く対象プロジェクトは Jujutsu（`.jj`）リポジトリである必要があり、`jj` コマンドが `PATH` に通っている必要があります。
- **API キー・オプション指定**: クラウド LLM の API キーは上記の `env` に直接記述するか、対象リポジトリ内の `.agent_os/.env`（または OS 環境変数）に設定してください。マルチペルソナ（モード B）で使う場合は `args` に `"--bot-home", "C:\\path\\to\\bot_home"` を追加します。その他の CLI オプションは [docs/ref_kernel.md](./docs/ref_kernel.md) を参照してください。
- **画像入力（ACP v1）**: `agent_os_daemon.exe` は `promptCapabilities.image: true` を宣言しており、Zed 等の ACP v1 クライアントからのインライン base64 画像入力（PNG/JPEG/WebP、純 Dart 無劣化 EXIF 除去、コンテキスト単位 Blob 管理および `sys_mem_pagein` による過去画像再投影）に対応しています（`acp_cli_client.exe` の `/attach` コマンドおよび `acp_kanban_app.exe` の画像添付 UI にも対応）。

---

## 詳細ドキュメント

- [機能一覧 (`docs/feature.md`)](./docs/feature.md) — 保護リング・`jj` 並列ワークスペース・マルチペルソナ・自律成長・カンバン等の機能解説
- [アーキテクチャ設計 (`docs/architect.md`)](./docs/architect.md) — 17 パッケージ依存構成（コア 5＋Ring 1 サービス 10＋ACP＋Workbench）・コア 43 種システムコール＋Ring 1 `ServiceManifest`（68 RPC）・コンテキスト設計・制約事項
- [リファレンス・共通設定 (`docs/reference.md`)](./docs/reference.md) — 3 ツールの使い分け、`.env` / `models.json` / `exec_policy.json` / スキル設定、監査ログ一覧
- [`agent_os_daemon` 詳細 (`docs/ref_kernel.md`)](./docs/ref_kernel.md) — デーモンの CLI オプション、ACP v1 ＆ `_fm_agent_os/*` RPC 一覧、通知仕様
- [`acp_cli_client` 詳細 (`docs/ref_cli.md`)](./docs/ref_cli.md) — CLI オプション、REPL スラッシュコマンド一覧、承認ポリシー、`context inspect`
- [`acp_kanban_app` 詳細 (`docs/ref_app.md`)](./docs/ref_app.md) — Web ワークベンチの起動方法、3 ペイン UI（右ペイン 4 タブ＋統合設定ダイアログ）、動的プロジェクト切替、ローカル API、アセット埋め込み手順
- [サンプルプロファイル (`misc/profile/README.md`)](./misc/profile/README.md) — ネル＆ソルの Bot ペルソナ定義サンプル

---

## ライセンス

[MIT License](./LICENSE)

## 作者

rerofumi
