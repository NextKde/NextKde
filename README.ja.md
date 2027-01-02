<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/nextkde-logo-dark.svg">
    <img src="docs/images/nextkde-logo.svg" width="80" height="80" alt="NextKDE logo">
  </picture>
</p>

<h1 align="center">NextKDE</h1>

<p align="center"><strong>KDE Plasma のための Quickshell デスクトップ。</strong><br>
リキッドグラス、フローティングドック、そして自分好みに整えられるワークスペース。</p>

<p align="center">
  <a href="https://nextkde.github.io/.github/"><img src="docs/images/website-ja.svg" width="222" height="46" alt="公式サイトを見る"></a>
</p>

<p align="center">
  <a href="#はじめに">はじめに</a> ·
  <a href="#主な機能">見どころ</a> ·
  <a href="docs/Development.md">開発</a>
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <strong>日本語</strong> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.ar.md">العربية</a>
</p>

<p align="center"><code>Plasma 6 / Wayland</code> &nbsp; <code>Quickshell 0.3.x</code> &nbsp; <code>Qt 6</code></p>

![NextKDE デスクトップの比較。左は Liquid Glass のウィジェットとフローティング Dock、右は Material Design のウィジェットと画面幅いっぱいの Dock](docs/images/desktop.webp)

<p align="center"><sub>Liquid Glass（左）· Material Design（右）</sub></p>

NextKDE のデスクトップ体験は、充実しつつあるコンパニオンアプリにも広がっています。
カレンダー（タスク機能を含む）、天気、電卓はオプションアプリとして利用でき、
[KMusic](https://github.com/NextKde/NkMusic) が音楽体験を加えます。

![細いタブレットフレームに収められたカレンダー、KMusic、天気を並べた NextKDE アプリスイート](docs/images/apps-showcase.webp)

---

## 主な機能

### 空間壁紙とライブ壁紙

- **3D 空間壁紙**　オプションのローカル AI で写真に奥行きを加えます。ポインターを動かすと手前の枝が時計の前を横切ります。
- **ライブ壁紙**　蛍の森、水中の光、ブラックホール、星空、天気の 5 シーンから選べます。
- **写真のスライドショー**　フォルダーの写真を全画面で確認し、切り替え間隔と効果を選べます。
- **グラデーションと色の抽出**　画面から色を拾ってグラデーションを作れます。

### 外観とカスタマイズ

- **Liquid Glass**　壁紙の色がドックの縁で屈折します。ソフトライトやすりガラスにも切り替えられます。
- **Material Design**　Monet で壁紙に色を合わせたり、中国や日本の伝統色を選んだりできます。
- **テーマとアイコン**　KDE テーマを読み込み、カーソルやアイコンの色を変更したり、モノクロにしたりできます。
- **文字とアクセシビリティ**　デスクトップと設定の文字サイズを別々に調整し、動きを減らせます。
- **起動とロック画面**　起動画面を選び、オプションのロック画面にカレンダー、天気、歌詞を表示できます。

### ステージマネージャとウィンドウ

- **ステージマネージャ**　エディターとブラウザーをまとめ、サイドバーからワンクリックで両方を呼び戻せます。
- **ワークスペースの概要**　Meta+Tab で仮想デスクトップを一覧し、ウィンドウを切り替えたり閉じたりできます。
- **アニメーション**　魔法のランプのようにドックに収納したり、縮小やフェードを選んだりできます。
- **ウィンドウ装飾**　角の丸みや影を調整し、アプリごとにボタンのルールを保存できます。

### アプリと更新

- **NextKDE アプリ**　タスク付きカレンダー、ノート、NkMail、天気、電卓、KMusic、ListenFree を選んで追加できます。
- **更新とメンテナンス**　設定でダウンロードと更新を確認し、デスクトップの Stable または Canary を選べます。

### ドックとトップバー

- **フローティングドック**　下端か左右に配置し、ホバー時の拡大や自動非表示、アプリ別の非表示を設定できます。
- **ウィンドウプレビュー**　プレビューから選択し、中クリックで新規ウィンドウを開き、区切りでアプリを整理できます。
- **ドックウィジェット**　ホイールで時計、天気、音楽、システム情報を切り替え、ホバーで詳細を確認できます。
- **トップバーとグローバルメニュー**　トレイを整理し、対応アプリのメニューを表示したり、下部ドックに統合したりできます。

### ウィジェットと拡張機能

- **ウィジェットギャラリー**　付属の 12 パッケージに含まれる 44 種類のスタイルをサイズ別に確認できます。
- **デスクトップの配置**　同じウィジェットを複数置き、それぞれの位置、サイズ、設定を変更できます。
- **プラグイン開発**　QML でデスクトップやドックのウィジェットを作り、ライブ壁紙もパッケージで共有できます。

### ドックの仲間と利用時間

- **ドックの仲間**　猫、ロボット、メガネ、おばけから選び、吹き出しの台詞を自分で書けます。
- **休憩リマインダー**　集中と休憩の長さを決め、立ち上がったり遠くを見たりする時間を知らせます。
- **利用時間**　今日よく使ったアプリと過去 60 日間のヒートマップを確認できます。

### 音楽と暮らしの情報

- **音楽と歌詞**　ジャケットに色を合わせ、ドックで曲を切り替え、歌詞があれば表示できます。
- **天気予報**　小さなカードで現在の天気を、広いカードで数日間の予報を確認できます。
- **時計と予定**　時計でタイマーを設定し、月間カレンダー、予定、タスクを並べられます。

### 起動と入力

- **アプリランチャー**　4 種類の配置を選び、フォルダーに整理し、名前やアイコンを変更できます。
- **クイック検索**　Tab でウィンドウ、アプリ、クリップボードを切り替え、7 つのショートカットを変更できます。
- **クリップボード履歴**　Meta+V で文字や画像を呼び出せます。履歴を消してもピン留めした項目は残ります。
- **Fcitx5 入力**　候補の外観や並びを変え、右クリックで入力エンジンの操作を選べます。

### デスクトップファイルと複数画面

- **ファイル管理**　フォルダーを色や絵文字で区別し、スクリーンショットを Ctrl+V で PNG として保存できます。
- **分類と画面配置**　4 分類から名前で検索し、画面ごとにウィジェットの位置を保存できます。

### コントロールセンターと通知

- **コントロールセンター**　Meta+B で画面撮影、スリープ抑止、夜間色、ダークモード、通知の一時停止を操作できます。
- **ネットワークと Bluetooth**　Wi-Fi に接続し、通信速度を確認して Bluetooth 機器を切り替えられます。
- **音量と明るさ**　通話の音量を変えずにブラウザーの音を下げ、対応画面ごとに明るさを調整できます。
- **通知**　アプリ別に通知を確認し、権限、プレビュー、バナー、音、バッジを管理できます。

### システムとメンテナンス

- **システム監視と電源**　CPU 温度、メモリ使用量、バッテリーの状態を確認し、電源モードを変更できます。
- **バックグラウンド管理**　fg-schedd でメモリを圧縮し、ダウンロードなどの常駐アプリを制限から除外できます。
- **ウィジェットの復旧**　非対応のウィジェットを確認し、クラッシュ後に停止した項目を個別に再開できます。
- **インストールと復元**　依存関係を確認し、KWin 更新後にプラグインを再ビルドし、削除時に Plasma を復元できます。

<small>一部の機能はハードウェアやシステムサービスに依存します。クリップボード履歴には wl-clipboard と cliphist が必要です。利用できるアプリは環境によって異なります。</small>

## はじめに

**KDE Plasma 6 Wayland** セッションと **KWin 6.6+**、**Quickshell 0.3.x**、
**Qt 6.6+** を使用してください。インストールではプラットフォームサービス、
設定、KWin エフェクト、ウィンドウ装飾をビルドします。

内蔵のフォント設定は Plasma 6.6～6.8 に対応しています。[対応範囲と制限](docs/AppearanceArchitecture.md#font-backend-compatibility)。

### 1. 依存関係を準備する

ソースを選択する場合、**Git** と **Python 3.9+** も必要です。
インストールコマンドを実行する前に、お使いのディストリビューションのガイドに従ってください。

| ディストリビューション | インストールガイド |
| :--- | :--- |
| Arch Linux | [依存関係とセットアップ](docs/GettingStarted.md#1-install-requirements) |
| Debian 13 | [インストーラーと手動セットアップ](docs/GettingStarted.md#debian-13-trixie) |
| Ubuntu 26.04 | [パッケージとセットアップ](docs/GettingStarted.md#ubuntu-2604-resolute) |
| Fedora 44 | [パッケージとセットアップ](docs/GettingStarted.md#fedora-44-community-contributed) |
| Fedora 45 | [Quickshell の COPR、パッケージとセットアップ](docs/GettingStarted.md#fedora-45-community-contributed) |
| openSUSE Tumbleweed | [zypper パッケージとセットアップ](docs/GettingStarted.md#opensuse-tumbleweed-community-contributed) |
| NixOS | [Flake クイックスタート](docs/nixos-quickstart.md) |

### 2. リリースを選んでインストールする

NixOS では上記の Flake ガイドに従ってください。その他のディストリビューションでは、
依存関係を準備してください。リポジトリの履歴が大きいため、初回は最新のコミットだけを取得する浅いクローン（`--depth 1`）を推奨します。

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

`update` はソースを選択し、`doctor` は依存関係を確認し、`install` はデスクトップを
配置し、`start` はサービスを起動または再起動します。ソースの選択だけでは
インストールも再起動も行われません。

### バージョンの選択

既定では、`update` は[最新の正式リリース](https://github.com/NextKde/NextKde/releases/latest)
を選択し、存在しない場合は停止します。保守されるのは最新の正式リリースのみです。
詳しくは[リリースポリシー](docs/Releasing.md)を参照してください。

開発ブランチを試すには `./tools/kosctl update main` を使用します
（Debian インストーラーでは `--version main`）。`./tools/kosctl version` は
インストール済みファイルとソースのバージョンを別々に表示します。

デスクトップの置き換え、オプションのロック画面設定、初回ログイン時の注意、
更新、アンインストールについては[インストールガイド](docs/GettingStarted.md)を参照してください。

### オプションのアプリ

カレンダー（タスク機能を含む）、電卓、天気は
[オプションの単体アプリケーション](apps/README.md)として利用できます。
**設定 → アプリケーションとサービス → アプリ** で必要なアプリの「インストール」を選びます。
ダウンロード内容を確認し、「ダウンロードしてインストール」を押してください。
署名付きカタログで承認された Flatpak がユーザー単位でインストールされます。ListenFree は提供されている場合に個別に選べます。
詳しくは[アプリケーションのインストールガイド](docs/GettingStarted.md#optional-standalone-applications)を参照してください。


署名付きカタログ、サードパーティ製アプリの掲載、更新通知の設計は[カタログガイド](docs/app-store/SignedCatalog.md)を参照してください。アプリは GitHub Releases で配布し、SHA-256 を検証します。`publisher` が指定されている場合は開発者署名も必須です。[投稿と Qt runtime の手順](https://github.com/NextKde/appCatalog)も用意しています。利用には対応クライアントと公開済みアプリが必要です。

<details>
<summary><strong>日常的に使うコマンド</strong></summary>

更新して適用する:

```sh
./tools/kosctl update &&
./tools/kosctl install &&
./tools/kosctl start
```

サービスを確認する:

```sh
systemctl --user status kos-platform.service kos-data.service kos-shell.service
```

アンインストールする:

```sh
./tools/kosctl uninstall
```

更新された KWin エフェクトのバイナリは、次回のログアウト/ログインまたは再起動後に読み込まれます。
詳しくは[日常利用ガイド](docs/GettingStarted.md#daily-use)を参照してください。

</details>

正式なガイドと AI コントリビューター向けリファレンスは
[ドキュメント索引](docs/README.md)にまとまっています。

## 内部の仕組み

```text
Quickshell Shell ──► kos-platform ──────► KWin / network / audio / Bluetooth
                 └─► kos-data-service ─► metrics / desktop data / weather
```

| プロジェクトを知る | ガイド |
| :--- | :--- |
| 各要素の関係 | [プロジェクトアーキテクチャ](docs/ProjectArchitecture.md) |
| グラス、色、外観 | [外観アーキテクチャ](docs/AppearanceArchitecture.md) |
| ドックの動作と設定 | [ドックアーキテクチャ](docs/DockArchitecture.md) |
| デスクトップアイコンの配置 | [デスクトップアイコン](docs/DesktopIcons.md) |
| 空間的な壁紙 | [デプスエンジン](docs/DepthEngine.md) |
| ソースセッション、ビルド、デバッグ | [開発ガイド](docs/Development.md) |
| サードパーティ製ウィジェット | [Widget SDK (中国語)](docs/plugins/WidgetSDK.zh-CN.md) · [Dock Widget SDK (中国語)](docs/plugins/DockWidgetSDK.zh-CN.md) |
| 変更とプルリクエスト | [コントリビューション](CONTRIBUTING.md) |

今後の予定には、画面ごとのレイアウト、各ディスプレイで一貫したウィジェット、
設定とアプリケーションの拡充、キーボードナビゲーションとアクセシビリティの向上が含まれます。

### プラグインとアプリの共有

サードパーティ製のデスクトップ・ドック用プラグインと Flatpak アプリを歓迎します。

- **QML ウィジェット**　[入門ガイド（英語）](docs/plugins/GettingStarted.md)を参考に GitHub Releases で配布し、`widgets/<appId>.json` と `releases/` 内の元のマニフェストを [appCatalog](https://github.com/NextKde/appCatalog) にプルリクエストで送ります。
- **Flatpak アプリ**　パッケージと[リリースマニフェスト](https://github.com/NextKde/appCatalog/blob/main/RELEASE-CONTRACT.md)を GitHub Releases で公開し、[投稿手順](https://github.com/NextKde/appCatalog#submit-an-application)に沿ってバージョンごとに appCatalog にプルリクエストを送ります。[Qt ランタイムガイド](https://github.com/NextKde/appCatalog/blob/main/docs/QtRuntime.md)

---

## スクリーンショット

<p align="center"><a href="docs/images/material-design.webp"><img src="docs/images/material-design.webp" alt="Material Design" width="100%"></a><br><sub>Material Design</sub></p>

<p align="center"><a href="docs/images/spatial-wallpaper.webp"><img src="docs/images/spatial-wallpaper.webp" alt="3D 空間壁紙 · 写真の前景と重なるウィジェット" width="100%"></a><br><sub>3D 空間壁紙 · 写真の前景と重なるウィジェット</sub></p>

<p align="center"><a href="docs/images/stage-manager.webp"><img src="docs/images/stage-manager.webp" alt="ステージマネージャ" width="49%"></a> <a href="docs/images/control-center.webp"><img src="docs/images/control-center.webp" alt="コントロールセンター" width="49%"></a><br><sub>ステージマネージャ　 / 　コントロールセンター</sub></p>

<p align="center"><a href="docs/images/launcher-fullscreen.webp"><img src="docs/images/launcher-fullscreen.webp" alt="全画面ランチャー" width="49%"></a> <a href="docs/images/launcher-windowed.webp"><img src="docs/images/launcher-windowed.webp" alt="サイドランチャー" width="49%"></a><br><sub>全画面ランチャー　 / 　サイドランチャー</sub></p>

## ライセンス

プロジェクトのライセンスは [LICENSE](LICENSE) を参照してください。
