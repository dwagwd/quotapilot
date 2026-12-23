# Coderation

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · **日本語** · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation：上限に達する前に、Codex と Claude Code の残り枠を把握。カードには各 agent の残り枠とリセットまでのカウントダウンが表示されます。"></p>

> **0.11.0 より前のバージョン（QuotaPilot）をお使いですか？** 今すぐ更新してください。2026年12月23日にこのリポジトリの名前が変わったため、古いバージョンには更新が表示されません。アプリに更新が表示されない場合は、[最新バージョンをダウンロード](https://github.com/dwagwd/coderation/releases/latest)してください。macOS では `brew update && brew upgrade dwagwd/quotapilot/quotapilot` を実行してください。その後、アプリを終了して開き直してください。ソースからビルドした場合は、新しいソースを取得してビルドし直してください。

[![最新バージョン](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![ライセンス：MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) ![無料・オープンソース](https://img.shields.io/badge/free-open%20source-brightgreen) ![macOS · Windows · Linux](https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux-lightgrey) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**Codex と Claude Code の残り枠、リセットの時刻、次に使うべき agent がひと目でわかります。** 無料のオープンソース：ネイティブの macOS メニューバーカード、Windows のタスクトレイ App、そして macOS・Linux・Windows で使える `quotapilot` コマンド。アカウント不要、テレメトリなし。

- **すべての上限をひと目で。** Codex と Claude Code の 5 時間枠と週間枠を、残りの割合とリセットまでのカウントダウン付きで表示。Antigravity、Cursor Teams、Gemini CLI、Grok CLI も追加できます。
- **ペース予測と通知。** 1 時間あたりの消費ペース、リセット時点の残り、使い切る前の通知、そして枠がリセットされた瞬間の通知。
- **モデル別の予算。** 共有の Codex 枠を各モデルがどれだけ使ったか、あと何ターンほど使えるかを表示します（[0.10.0 の新機能](CHANGELOG.md)）。
- **枠が残っている agent に切り替え。** ルーターが枠の残っている agent を示します。あなたにもスクリプトにも使えます（`quotapilot route review`）。
- **小さな相棒 Pilot。** 枠に合わせて気分が変わる紙飛行機。枠がリセットされるとシェアカードも作ってくれます。
- **プライバシー重視が標準。** 使用量はローカルで読み取り、ログイン情報は読み取りも送信もしません。任意の匿名共有では送信内容を先に確認でき、そのうえで速度やプランをコミュニティと比較できます。

<img src="assets/screenshot-card.png" width="380" alt="Coderation カード：Claude と Codex の枠、token 速度、リセットまでのカウントダウン">

## クイックスタート

macOS と Linux：

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows（PowerShell、管理者権限は不要）：

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

続けて `quotapilot status` を実行します。macOS では `quotapilot open --link` でメニューバー App が起動します。Windows ではセットアップ後にタスクトレイ App が起動します。Homebrew を使いたい場合や、スクリプトの動作を先に知りたい場合は[インストールの詳細](#インストールの詳細)をご覧ください。

<!-- sponsor:start --><!-- sponsor:end -->

**[AI Quota Watch](https://aiquotawatch.pages.dev/ja/)** はこのプロジェクトのサイトです。ChatGPT、Claude、Gemini、Grok のプランの枠、リセットの記録、コミュニティによる実測速度を、すべての数字に出典付きで掲載しています（[サイトのソースコード](site/)）。

[機能一覧](docs/features.md) · [プライバシー](PRIVACY.md) · [コントリビュート](CONTRIBUTING.md) · [MIT ライセンス](LICENSE)

非公式のコミュニティプロジェクトであり、OpenAI、Anthropic、Google、Cursor とは提携しておらず、承認も受けていません。製品名はそれぞれの所有者に帰属します。

## ほかのツールとの比較

AI コーディングの使用量を見守る良いツールはほかにもあります。各プロジェクトの README（2026-12-15 時点）をもとに、どれが合うかを短く中立的にまとめました。内容が古くなっていたら issue でお知らせください。

| ツール | 概要 | 対応環境 | 向いている人 |
|---|---|---|---|
| **Coderation** | Codex と Claude Code のプラン上限をリアルタイムで読み取るメニューバーカード、タスクトレイ App、CLI | macOS、Windows、Linux | Codex と Claude Code を行き来していて、上限・予測・「次はどれ」の提案を一か所で見たい |
| [CodexBar](https://github.com/steipete/CodexBar) | 非常に多くの AI コーディングサービスの上限を表示するメニューバー App | macOS、Linux デスクトップ | できるだけ多くのサービスを一つのメニューバーで見たい |
| [ccusage](https://github.com/ccusage/ccusage) | Claude Code、Codex などの agent CLI のローカルログからレポートを作るコマンドラインツール | Node.js が動く環境 | 日・月・セッション別の token とコストのレポートをターミナルで見たい |
| [Claude Code Usage Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor) | 予測付きの Claude Code token 使用量のリアルタイムターミナルダッシュボード | Python が動く環境 | Claude Code だけを使い、全画面のターミナル表示が好き |

## よくある質問

**無料ですか？** はい。MIT ライセンスで、有料プランもアカウントもありません。

**Claude や ChatGPT のログインが必要ですか？** いいえ。Codex の枠はあなた自身の Codex CLI から、Claude の枠は Claude Code のステータスラインから取得します。Coderation はサブスクリプションのログイン情報を一切読み取らず、送信もしません。

**枠を消費しますか？** いいえ。使用量を読み取るだけです。モデルのターンを開始するのは、自動再開をオンにした場合だけです。

**データがパソコンの外に出ますか？** 匿名共有をオンにしない限り出ません。共有は初期状態でオフで、送信内容を先に表示します。[プライバシー](PRIVACY.md)

**対応言語は？** App は英語、中国語、日本語、韓国語、スペイン語、フランス語、ドイツ語を含む 10 言語に対応しています。

**削除するには？** どのプラットフォームにも完全なアンインストール方法があります。[アンインストール](#アンインストール)をご覧ください。

## インストールの詳細

どちらのスクリプトも、最新バージョンの番号を `api.github.com` で調べます（レート制限されている場合は `github.com/dwagwd/quotapilot/releases/latest` のリダイレクトを使います）。Windows と Linux では、`github.com/dwagwd/quotapilot/releases/download/` からのみファイルをダウンロードし、同じリリースの `SHA256SUMS.txt` で SHA-256 を確認します。一致しない場合は何もインストールしません。Windows では現在のユーザー向けに `QuotaPilot-Setup-x64.exe` を実行します（管理者権限は不要）。Linux では `quotapilot` コマンドを `~/.local/bin` に置きます（通常のファイル以外を含むアーカイブは拒否します）。macOS ではスクリプトは Homebrew を実行するだけです。インストールは Homebrew 経由で行われ、Homebrew が確認するのは formula に記載されたボトル自身の SHA-256 で、`SHA256SUMS.txt` ではありません（Homebrew がない場合は、実行すべき `brew` コマンドを 1 行表示して終了します）。実行前にスクリプトの中身を確認したい場合は、[install.sh](install.sh)、[install.ps1](install.ps1) をご覧ください。Coderation を再び削除するには、`curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh -s -- --uninstall`（macOS、Linux）または `& ([scriptblock]::Create((irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1))) -Uninstall`（Windows）を実行します。

**macOS で Homebrew を使う**（macOS のワンライナーが実際に実行するのはこの内容です）：

```sh
brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation
brew install dwagwd/quotapilot/quotapilot
quotapilot open --link
```

**改名前にインストール済みの場合**は、`brew tap` の行を省略してください。Homebrew は同じ tap を新しいアドレスで追加し直すことを拒否しますが、既存の tap はそのまま使えます。更新は `brew update && brew upgrade dwagwd/quotapilot/quotapilot` で行います。

**改名前にインストール済みの場合**は、`brew tap` の行を省略してください。Homebrew は同じ tap を新しいアドレスで追加し直すことを拒否しますが、既存の tap はそのまま使えます。更新は `brew update && brew upgrade dwagwd/quotapilot/quotapilot` で行います。

macOS 15 以降の Apple Silicon Mac では、Homebrew がビルド済みのパッケージを直接インストールするので、数秒で完了します。それ以外の Mac ではソースからビルドします（約 2 分、Xcode Command Line Tools が必要）。`quotapilot open --link` はメニューバー App を起動し、`~/Applications` にリンクを作成して、App をそのフォルダに表示させます（Finder にはファイル名の QuotaPilot と表示されます）。以後の更新は `brew upgrade quotapilot` で行うほか、App の「設定 → 一般 → アップデート」や `quotapilot update check` コマンドで確認できます（`quotapilot config update-channel latest` を設定すると、プレリリース版も対象になります）。Windows のインストーラー版のトレイは「今すぐ更新」で自分自身を更新できます。Linux と Windows：[コマンドラインツールを入手する](#cli)。

## Coderation を使う理由

- **ネイティブで軽量。** AppKit と Swift で作られ、ブラウザのランタイムはありません。ローカルでの 1 分間の計測では、メモリ約 27 MiB、CPU は 1 コアの 0.05% を使用しました（[計測方法](docs/validation.md#resource-measurement)）。
- **先に聞いてから動く。** 初回起動時に確認してから、ほかの agent の設定ファイルを変更します。Codex の枠にはどちらも必要なく、Coderation が Claude のログインや token を読み取ったり送信したりすることは一切ありません（ほかのサブスクリプションのログイン token にも触れません）。
- **あなたの同意なしに、データが Mac の外へ出ることはありません。** テレメトリーはありません。匿名共有は初期状態でオフで、送信前に内容がすべて表示され、あとから削除もできます。[プライバシーについて](PRIVACY.md)
- **枠を消費しません。** 使用量を読むだけで、自動再開をオンにしない限りモデルとの会話を自分で始めることはなく、リセットの引き換えも行いません。

### 自分でツールを作らない理由

いまは AI アシスタントに数行頼むだけで、枠のウィジェットが作れます。Coderation は、メンテナンスされ続けるオープンソースの選択肢です。

- **macOS ネイティブ。** AppKit と Swift によるネイティブ開発で、Web ラッパーではありません。さらに macOS・Linux・Windows で使える `quotapilot` コマンドもあります。
- **別のアカウント登録は不要。** Coderation のアカウントも API キーも不要で、Codex の枠を見るのに Claude アカウントも要りません。Codex の枠はあなた自身の Codex CLI から、Claude の枠は Claude Code 自身のステータスラインから取得します。Coderation が Claude のログインや token を読み取ったり送信したりすることは一切ありません（ほかのサブスクリプションのログイン token にも触れません）。
- **オープンソース、MIT ライセンス。** ログイン情報に触れるコードはすべて確認でき、リリースごとに SHA-256 のチェックサムが付きます。
- **継続して動作。** コードを変更するたびに、macOS、Linux x64、Linux ARM64、Windows x64 で CI テストを実行します。
- **agent の切り替えを前提に設計。** Codex と Claude Code を並べて表示し、ルーターがどちらに枠が残っているかを教えます。任意で Antigravity の枠、Gemini CLI／Grok CLI／Cursor Teams の token や費用の集計、macOS と Linux のローカルモデルにも対応します（[対応サービス](docs/providers.md)）。

## 各 provider のデータの出どころ

Coderation が Claude のログインや token を読み取ったり送信したりすることは一切ありません（ほかのサブスクリプションのログイン token にも触れません）。下の表の各項目は、ローカルに留まるか、provider の公式 API とあなたが自分で用意したキーを使うかのどちらかです。

| Provider | 出どころ | あなたのコンピュータの外へ出るもの |
|---|---|---|
| Codex | 公式の Codex app-server（あなた自身の Codex で `codex app-server` を実行）と、ローカルの session ログ | Coderation は何も送信しません。OpenAI に接続するのはあなた自身の Codex だけです |
| Claude | Claude Code のステータスライン（`rate_limits`）と、token 推定用のローカルログ | なし |
| Claude（デスクトップ版、推定） | Claude デスクトップ版自身の `plan-usage-history.json`（タイムスタンプと 2 つのプランのパーセントだけを読み取り）と、ローカルの Claude Code ログ。「≈ 推定」と表示され、ルーティングや通知には使いません | なし |
| Antigravity | そのステータスライン（任意のブリッジ経由） | なし |
| Gemini CLI、Grok CLI | ローカルのログのみ（token 数） | なし |
| Cursor | 公式の Team Admin API。あなたの管理者キーとメンバーのメールアドレスを使用（`scripts/cursor-collector.py`、任意） | キーは `api.cursor.com` にだけ送られます |
| DeepSeek | 公式の残高 API。あなたのキーを使用（Keychain、または同意のうえ Claude Code の設定にあるキー） | キーは `api.deepseek.com` にだけ送られます |
| OpenAI と Anthropic の API 使用量 | 公式の管理用使用量 API。別の管理者キーを使用（初期状態ではオフ） | キーはその provider 自身のホストにだけ送られます |
| ローカルモデル | あなた自身のローカルサーバー（Ollama、LM Studio、llama.cpp、oMLX） | なし |

## 機能

**枠を見る**
- Codex と Claude Code の 5 時間枠・週次枠それぞれについて、プランの枠、残りのパーセント、リセットまでのカウントダウンを表示します。
- 任意：Antigravity、Cursor Teams の枠と DeepSeek の残高、Gemini CLI と Grok CLI の token 使用量。[対応サービス](docs/providers.md)
- ドラッグで動かせるカード。小さなカプセルに折りたたむことができ、詳細・コンパクト・プログレスバーの 3 つのスタイルがあり、最大 5 つの枠を同時に表示できます。

**使い切る前に知る**
- 1 時間あたり何ポイント消費しているか、そして今のペースでリセットまでにどこまで使うか。
- 任意の通知：90% に達したとき、または今のペースだとリセット前に使い切りそうなときに知らせます。枠がリセットされたときにも 1 回通知します（初期状態でオン。`quotapilot config reset-notify off` でオフにできます）。追加のリクエストは一切送らず、Coderation がもともと読み取っている値を比較するだけです。
- 任意の自動再開：枠のリセット後に、中断された Codex の作業を再開します。
- Codex のモデル別予算：共有の 5 時間枠と週間枠を各モデルがどれだけ使ったか、残りはどれだけか、あと何ターンほどかを表示します（`quotapilot budget`、統計ウィンドウ、トレイウィンドウ）。これらは推定値です。詳しくは[対応サービス](docs/providers.md)をご覧ください。

**残りのある agent を使う**
- 枠ルーターが、Web 検索、レビュー、計画、実装ごとに Codex か Claude を選び、片方が残りわずかなときは自動でもう一方に切り替えます。
- レビューとオーケストレーションの skill により、一方の agent が計画と確認を、もう一方が実装を担当できます。
- `quotapilot route review` は使うべき agent を出力するので、自分のスクリプトに組み込めます。

**振り返る**
- 24 時間、7 日間、30 日間の使用統計。agent とモデルごとの token 合計を表示します。
- ローカルの作業台帳と、エクスポート可能なアカウントイベントの記録。

**共有と比較（すべて任意）**
- Pilot：枠に合わせて気分が変わる紙飛行機の相棒。枠がリセットされると 1200 x 630 のシェアカードを作ります（`quotapilot companion --share card.png`）。
- `quotapilot compare` はあなたの速度とプランの枠をコミュニティの中央値と並べて表示し、何も送信しません。`quotapilot share` は匿名の数値を送信前にプレビューします。

インターフェースは 10 言語に対応しています。全体の一覧は [docs/features.md](docs/features.md) をご覧ください。

<a id="cli"></a>

## Windows と Linux：`quotapilot` コマンドラインツール

メニューバー App は macOS 専用です。**Windows では `QuotaPilot-Setup-x64.exe` でインストールするか（またはリリースのファイルを展開して `QuotaPilot.exe` をダブルクリックして）、トレイアイコンと枠カードを使えます**（[docs/desktop-tray.md](docs/desktop-tray.md) を参照）。`cli\quotapilot.exe` はコマンドラインツールです。**macOS、Linux、Windows** のどれでも、`quotapilot` コマンドが同じデータとルーティングを表示します：

```sh
quotapilot status            # 各 agent の枠、token（24 時間）、作業の種類ごとのルーティング
quotapilot watch             # ターミナルで 60 秒ごとに更新
quotapilot route review      # codex、claude、またはルールで指定した agent を出力（両方ほぼ使い切りのときは終了コード 3）
quotapilot stats --hours 168 # 7 日間の agent・用途別 token
quotapilot history --since 24h --by task   # 枠の消費、予測、使用量の帰属（ローカルに記録。docs/usage-history.md を参照）
quotapilot budget            # Codex の枠をモデル別に換算：モデルごとの使用量、残り、あと何ターンか（推定。docs/providers.md を参照）
quotapilot config rule web codex           # 検出された任意の agent も指定可能：antigravity、gemini……
quotapilot config mode prefer:antigravity  # 「特定の agent を優先」（枠の数値がある agent が必要）。auto、preferCodex、preferClaude も使えます
quotapilot status --json     # スクリプトや skill 向け
quotapilot share             # 任意：匿名の速度／枠の数値をプレビューしてから AI Quota Watch に共有
quotapilot compare           # 自分の速度とプランの枠をコミュニティの中央値と並べて比較（何も送信しません）
quotapilot uninstall         # Coderation が作成したものをすべて一覧表示してから削除（設定、ログイン時の起動、他ツールへの変更）
```

macOS では、Homebrew の formula が `quotapilot` を `PATH` に置きます（ツール本体は App 内の `QuotaPilot.app/Contents/Helpers/quotapilot` にあります）。Linux と Windows では、[最新リリース](https://github.com/dwagwd/coderation/releases/latest)からお使いのプラットフォーム用のアーカイブ（Linux x64 または ARM64、Windows x64）をダウンロードし、同梱の `.sha256` ファイルで検証してください。Windows では、`QuotaPilot-Setup-x64.exe`（自分のユーザーのみにインストール、管理者権限は不要）を実行するか、`quotapilot-windows-x64.zip` を構造を保ったまま 1 つのフォルダに展開します。最上位に `QuotaPilot.exe`（トレイ App）とライセンスファイルがあり、`quotapilot.exe` と同梱の DLL は `cli\` の中にあります。ソースからビルドするには、Swift 6.2 以降で `swift build -c release --product quotapilot` を実行します（実行ファイルは `.build/release/` にできます）。

[コード署名ポリシー](docs/code-signing-policy.md)

Codex の枠を取得するには、`PATH` 上に Codex CLI が必要です。Claude の枠は Claude Code のステータスラインから取得します（ログインや token は一切読み取りません。`quotapilot config claude-plan` は廃止されており、何の効果もありません）。コマンドラインツールは macOS では App に保存された収集の選択を引き継ぎ、`quotapilot config agent-logs off` でローカルログのスキャンを無効にできます。設定は `~/.local/state/quotapilot/cli-config.json`（Linux）または `%LOCALAPPDATA%\QuotaPilot\cli-config.json`（Windows）に保存され、macOS では App の設定が使われます。

プッシュのたびに、Linux x64、Linux ARM64、Windows x64 で受け入れチェック（動作、アップロード、プライバシー、CPU とメモリ）が実行されます。状況と計画は [docs/linux-windows.md](docs/linux-windows.md) を参照してください。

## ビルドとインストール

必要なもの：macOS 13 以降、Swift 5.9 以降／Xcode Command Line Tools、テストとパッケージング用の Python 3、そして ChatGPT アカウントでサインイン済みの Codex デスクトップ版または CLI。中核となる Codex App はネイティブで、Python は不要です。任意の provider ブリッジには Python 3 が必要です。

**クイックインストール：** 上の Homebrew コマンドを使います。macOS 15 以降の Apple Silicon ではビルド済みのパッケージがインストールされ、それ以外の Mac では Coderation をソースからビルドします。

**ソースから：** リポジトリをクローンします：

```sh
git clone https://github.com/dwagwd/coderation.git quotapilot
cd quotapilot
```

続いてビルドして起動します：

```sh
./scripts/check.sh
./scripts/build-install.sh
./scripts/launch.sh
```

App は `~/Applications/QuotaPilot.app` にインストールされます。もう一度開いても、既存のインスタンスが表示されるだけです。「設定」で「ログイン時に開く」をオンにすると、macOS の起動時に一緒に起動します。メニューバーアイコンから、表示／非表示、更新、固定、終了ができます。

**歯車**を押すと、言語、観測ウィンドウ、速度の単位、追加の枠、RGB カラー、省エネ、provider のインポートを設定でき、「適用」で反映されます。カードのタイトルを押すと枠のウィンドウを選べます。空いている場所をドラッグするとカードを動かせます。各速度の上にマウスポインタを置くと、その出どころと実際に観測した時間の長さが表示されます。

メニューバーアイコンから「ソース診断…」を開いたり、Codex の作業台帳を開始／終了したり、作業／イベントの履歴を見たり、どちらかの台帳をエクスポートしたりできます。アカウント単位の枠と token の観測は、作業ごとの消費とは別に扱われます。[プロトタイプの説明](docs/task-ledger.md)を参照してください。

プロジェクトには Codex プラグインのマニフェストと起動用の skill が同梱されています。[Codex プラグインの設定](docs/plugin.md)を参照してください。

## 数字が表すもの

| 指標 | 出どころ | 計算方法と範囲 |
|---|---|---|
| プランの枠 | `account/rateLimits/read` | 選択した枠のウィンドウ内で観測されたパーセントポイントの増加分。表示されるプラン名はバックエンドが報告したものです。 |
| アカウントの token | `account/usage/read` → `summary.lifetimeTokens` | アカウント単位で報告される累計 token カウンターの、観測された増加分。モデルごとの計測値ではありません。 |
| リセットまでのカウントダウン | `resetsAt` | バックエンドが示すリセット時刻までの残り時間。ゼロになってもリセットが起きたとは見なしません。 |

**token は固定の換算率で枠に換算されません。** モデルやプランによって枠の消費のされ方は異なる場合があります。共有の枠のバケットはモデルごとの帰属を提供しないため、カードは実際の枠のバケットの変化だけを報告し、特定のモデルの使用量とは表示しません。独立した Spark の枠のバケットは、主要な共有 Codex の枠のバケットとは別です。

速度は推定値です。差分を経過した観測時間（アイドル時間を含む）で割り、選択した表示単位に換算します。「1 日あたり」は観測した速度を拡大したもので、将来の消費を約束するものではありません。フッターには要求した観測ウィンドウが、ツールチップには各指標で実際に観測した長さが表示されます。

初期設定は直近 1 時間で、1 時間あたりで表示されます。ウォームアップには、5 分または要求したウィンドウのうち短いほうの時間が必要です。要求したウィンドウより短い観測は推定値として表示されます。ウィンドウを延ばしても、履歴のサンプルを作り出すことはありません。カウンターの更新が遅れることがあり、token 速度がゼロなのは報告された増加がないことを示すだけで、モデルがまったく動いていない証明にはなりません。

枠のリセット、減少、プランの変更、アカウントの切り替え、時計の巻き戻り、または 5 分を超える間隔があると、影響を受ける観測区間はやり直しになります。token カウンターの補正やアカウントの切り替えでも、token の観測がやり直しになります。サンプルは収集中に最大 31 日間保持されます。停止中やオフラインのインストールは、収集が再開されるかファイルが削除されるまで最後のファイルを保持します。そのため、途切れた複数日にわたる session から、日をまたぐ連続した速度が作られることはありません。

token データがない、または未対応の場合は `—` と表示されますが、枠は引き続き動作します。API キーのみのアカウントでは、これらの ChatGPT 使用量エンドポイントを利用できない場合があります。Codex の認証は Codex 自身が処理します。カードが認証ファイルを読み取ったり複製したりすることは決してなく、モデルとの会話を始めることもありません。

## 開発とパッケージング

```sh
./scripts/check.sh     # Swift テスト + ソースエクスポートの確認
./scripts/build.sh     # ローカルでビルド／署名（インストールはしない）
./scripts/package.sh   # アーキテクチャ別の App ZIP + ポータブルなソース ZIP
```

ビルドは既定で `~/Library/Caches/QuotaPilot/` を使います。必要に応じて `QUOTAPILOT_BUILD_CACHE`、`QUOTAPILOT_TEST_CACHE`、`QUOTAPILOT_DIST_DIR` を上書きできます。ネイティブ実行ファイルを直接起動するときは、`CODEX_USAGE_CODEX_PATH` でカスタムの Codex 実行ファイルを指定できます。

ビルド結果は、ビルドしたマシンで ad-hoc 署名されます（`QUOTAPILOT_SIGN_IDENTITY` を設定すると、自分の Developer ID の署名に切り替えられます）。署名済みの App は現在配布していません。ビルド済みの macOS パッケージは、GitHub runner でビルドした Homebrew の bottle だけで、`./scripts/build.sh` はローカルでビルドします。手動実行の GitHub Actions のパッケージングは、テスト用の ad-hoc 成果物だけを作ります。[リリースチェックリスト](docs/releasing.md)

## ローカルのデータと削除

サンプルと診断スナップショットは `~/Library/Application Support/QuotaPilot/` に保存されます（Linux：`~/.local/state/quotapilot/`、Windows：`%LOCALAPPDATA%\QuotaPilot\`）。macOS では、環境設定に `io.github.dwagwd.quotapilot` の defaults domain を使います。これらのファイルや、マスクしていないスクリーンショットを公開の issue にアップロードするのは避けてください。常駐プログラムはインストールされず、ログイン項目は「ログイン時に開く」をオンにしたときだけ作られます。

## アンインストール

どのシステムでも、プログラム本体、その設定と履歴、ログイン時の起動項目、そして Coderation が他のツールに加えた変更をまとめて削除できます（Claude Code と Antigravity のステータスラインは元の設定に戻され、Coderation が生成した skill と Codex の `config.toml` にある `claude-tools` の項目が削除されます。編集するファイルは必ず先にバックアップされ、Coderation 自身の項目にしか手を加えません）。

- **macOS：** メニューバーアイコン > **Coderation をアンインストール…**。削除される項目を一覧表示してから削除し、App をゴミ箱に移して終了します。Homebrew でインストールした場合も、同じメニュー項目が設定と接続を削除し、最後の手順として `brew uninstall dwagwd/quotapilot/quotapilot` を案内します。
- **Windows：** 設定 > アプリ > インストールされているアプリ > Coderation > アンインストール（インストーラー版）、またはトレイメニューの **Coderation をアンインストール…**。zip 版の場合は、トレイメニューか `quotapilot uninstall` を使い、そのあとフォルダを削除してください。
- **Linux（およびすべてのシステム）：** `quotapilot uninstall`（先に一覧を表示して確認します。`--yes` で確認を省略、`--dry-run` で一覧表示のみ、`--keep-data` で設定と履歴を残す、`--json` はスクリプト向け）。そのあと `quotapilot` 実行ファイルとトレイのフォルダ（ある場合）を削除してください。終了コード：0 は完了または何もすることがない、1 はいずれかの手順が失敗、2 は未確認、3 は macOS App が実行中（先に終了してください）、4 は拒否。Coderation 自身が書き込んだものではないもの（ブリッジのように見えるだけのステータスライン、別の形の Codex `claude-tools` 項目、シンボリックリンクの skill）には手を触れず、報告するだけです。シンボリックリンクの設定ファイルは、実際にある場所で編集されます。

## 状況

現在のバージョンは一番上のバッジを確認してください。変更履歴は [CHANGELOG.md](CHANGELOG.md) にあります。メンテナーは毎日 Codex と Claude Code を使っています。Antigravity と Cursor のブリッジは実験的で、テストデータでしか検証していません。CI は macOS 15、Linux x64 と ARM64、Windows x64 でビルドとテストを行います。macOS 13 と 14、Intel Mac、Windows on ARM も動作するはずですが、CI ではテストしていません。[検証の範囲](docs/validation.md)を参照してください。

Coderation が役に立ったら、スターを付けていただけると、より多くの人に見つけてもらえます。問題を見つけたら、[issue を作成](https://github.com/dwagwd/coderation/issues/new/choose)してください（App の中にも同じリンクがあります：メニュー → Coderation について → 問題を報告…）。アイデア、質問、フィードバックは[アイデア／フィードバック用の issue](https://github.com/dwagwd/coderation/issues/new?template=feature_request.yml) からどうぞ。
