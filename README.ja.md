<div align="center">

<img src="Underpleat/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" height="96" alt="Underpleat app icon" />

# Underpleat

プライバシーを、静かに折り畳む。

</div>

[English](README.md) · [繁體中文](README.zh-TW.md) · **日本語** · [简体中文](README.zh-CN.md)

クラウドには預けたくない情報がある。けれど、パスワードを確かめるたびに通知バッジやサブスクリプションの案内に急かされたくもない。

Underpleat は macOS のための完全オフライン・プライベートカード整理アプリ。パスワード、アカウント、電話番号、大切な書類を静かに収め、それぞれのつながりを保ったまま、必要な瞬間だけ自分の手でひらけます。

macOS 14.0+ · 100% オフライン · アカウント・課金不要 · ネイティブ macOS

[公式サイト](https://underpleat.engawadesk.com) · [使い方](#日々の使い方) · [カード](#記録ごとにふさわしい居場所を) · [安全性](#セキュリティと実装) · [入手とビルド](#入手とビルド)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/ja/overview-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/ja/overview-light.png" />
  <img src="docs/screenshots/ja/overview-light.png" width="1360" alt="Underpleat のワークスペース：カード分類、GitHub のログイン情報、関連する識別情報" />
</picture>

すべて架空のデータで、電話番号は同じ米国のサンプルを 1 件だけ使用しています。画面は日本語表示です。[ライト](docs/screenshots/ja/overview-light.png) · [ダーク](docs/screenshots/ja/overview-dark.png)。

## 日々の使い方

### 電話番号を手放す前に、つながりを確かめる

現代のアカウントは互いにつながっています。SIM を解約したり古いメールアドレスを手放すとき、いちばん不安なのは「ほかに何が紐づいたままなのか？」ということ。

Underpleat では、ログイン情報、サブスクリプション、SNS、クレジットカード、ソフトウェアライセンス、メモを、紐づく**電話番号**や**メール**カードへ結びつけておけます。カードを開けば**順方向・逆方向のつながり**が一覧で見えるので、解約前の確認に迷いません。

### SIM の更新日を覚えておく

複数の電話番号や海外の維持用 SIM を管理していると、一般的なパスワード管理アプリでは手が届きません。Underpleat には電話番号のための専用設計があります。

- **246 の国・地域番号**と高解像度な国旗を内蔵。番号を貼り付けると重複した国番号を自動で整えます。
- **残高メモ**は地域に合わせて紛れのない通貨記号（`NT$`、`CN¥`、`JP¥`、`US$`、`HK$`、`€`、`£` など）を自動表示。
- **有効期限と更新リマインダー**：単発の期限や繰り返し周期（カスタム日数・暦月・暦年）に対応し、リスト右上の残日数バッジに加え、期限 7 日前の午前 9 時に macOS のローカル通知で静かにお知らせします。

<img src="docs/screenshots/ja/phone-light.png" width="1360" alt="米国のサンプル電話番号 1 件、US$35.00 の残高、毎月の更新日と関連アカウント" />

ひとつの米国の電話番号と、その残高・更新日・紐づくアカウント。

### 必要な項目だけをひらく

プライバシーは「全部見せる」か「全部隠す」かの二択である必要はありません。

- **見たい項目だけ、その場でひらく**：パスワード、秘密の質問・回答、カード番号、書類番号、ライセンスキーは既定でマスクされたまま。必要な一欄だけクリックして確認できます。
- **外出先ではワンクリックで強化マスク**：ユーザー名、メール、電話番号、URL、リスト要約までまとめて隠せるので、人目のある場所でも安心です。
- **3 種類のマスク表現**：ネイティブ伏せ字・ガウスぼかし・ピクセルモザイクから選べ、マスク中の秘匿項目は検索にも引っかかりません。
- **ウィンドウとクリップボードの保護**：既定で macOS にウィンドウのキャプチャ保護を要求します。コピーした秘密の値は **30 秒後に自動消去**し、対応する履歴ツール向けにプライベート・一時データのマーカーを付けます。

<img src="docs/screenshots/ja/privacy-dark.png" width="1360" alt="ダーク表示の強化マスク：項目、関連する識別情報、リストの要約を非表示" />

ダーク表示の強化マスク。項目と関連情報、リストの要約もまとめて隠します。

### データは自分の Mac に

Underpleat にはアカウント登録もクラウドサーバーもなく、OS レベルで**ネットワーク権限を一切持ちません**。

- 普段はアプリ専用のロックパスワードで解除。一定時間の放置やスリープ、ユーザ切替時に自動ロックされ、`⇧⌘L` でいつでも即座に閉じられます。
- **新しい Mac への引っ越しも自分の手で**：保管庫全体を 1 つの暗号化ファイル（`.udpt`）に書き出し、**10 語の英単語**（印刷できる `.txt` リカバリーカードも作成可能）で守ります。復元時は中身をプレビューして必要なカードだけ選ぶことも、新しい Mac の初回起動から丸ごと復元することもできます。

## 記録ごとに、ふさわしい居場所を

暮らしの情報を **3 つのグループ・11 種類の専用カード**に整理できます。基本フィールドに加えて補足セクションや一体型の**秘密の質問と回答**を自由に足せるほか、お気に入り固定や自由な並び替えにも対応しています。

| グループ | 収められるもの |
| --- | --- |
| **アイデンティティ** | 電話番号 · メール · 本人確認書類（パスポート、身分証など） |
| **アカウント＆サービス** | ログイン · サブスクリプション · SNS · Wi-Fi |
| **資産＆メモ** | クレジットカード · ソフトウェアライセンス · セキュアメモ · パスワード |

- **完全オフラインのアイコン自動判別**：**209 種類の高解像度ブランドロゴ**と **246 種類の地域国旗**、専用カテゴリアイコンを同梱。URL、メールドメイン、タイトル、クレジットカード番号（Visa / Mastercard / American Express / UnionPay / JCB / Discover）から自動でアイコンを整え、外部へ Favicon を取りに行くことは一切ありません。
- **ネイティブ macOS の心地よさ**：AppKit + SwiftUI で設計され、ライト／ダーク／システム外観と折りたたみサイドバーに対応。アプリ内の表示は **日本語・English・繁體中文・简体中文** に対応し、システム設定にも合わせられます。「設定 → 一般」で言語を選び、アプリを開き直すと反映されます。

<details>
<summary>キーボードショートカット</summary>

| ショートカット | 操作 |
| --- | --- |
| `⌘N` | 新規カード |
| `⌘S` | 保存 |
| `⌘F` | 検索 |
| `⇧⌘L` | ロック |
| `⇧⌘E` | エクスポート |
| `⇧⌘I` | インポート |
| `⌃⌘S` | サイドバー切替 |
| `⌘,` | 設定 |

</details>

## 名前の由来

**Underpleat（アンダープリート）** は仕立ての言葉で、ひだの内側に静かに折り込まれた部分を指します。着想源は、日本の伝統的な男物**羽織の裏地（羽裏）**。外側は控えめで端正に保ち、内側にこそ細やかな美意識と秩序を宿し、見せる瞬間はいつでも着る人自身が選ぶという考え方です。

モノクロの**丸まる静かな狐**のアイコンも同じ佇まい。温かみのある白と深い墨色のなかで、尻尾を体の前にそっと折り重ね、声を荒げることなくあなたの秘密を見守ります。

## セキュリティと実装

暗号形式、鍵の扱い、OS の保護機能について、実装の詳細を記載しています。

<details>
<summary>暗号アーキテクチャ・メモリ保護・サンドボックス境界の詳細を見る</summary>

### ローカル保管庫（`PWCF v2`）

- 256-bit マスターキー
- 保存ごとに 32-byte ランダムソルト
- `HKDF-SHA256` ファイル鍵導出
- ヘッダ全体 AAD 付き `AES-256-GCM`
- 実サイズを隠す 4 KB ブロックパディング

### 鍵保管とロック解除

- `PBKDF2-HMAC-SHA256`（600,000 回）＋ `AES-256-GCM` でマスターキーをラップし、アプリ専用のローカルサンドボックスコンテナ内に暗号化エンベロープとして保存（`0o600` + `O_NOFOLLOW` + `fsync` アトミック書込）；4 回連続失敗後は永続的な指数バックオフ（`30s → 1m → 2m → 5m → 15m`）

### 持ち運べるバックアップ（`.udpt v1`）

- 10 語英語 BIP-39 フレーズ（104-bit エントロピー＋ 6-bit SHA-256 チェックサム、1 行ハイフン区切り、設定時のペースト禁止 3 語確認クイズ）· `PBKDF2-HMAC-SHA256`（600,000 回）KEK
- `AES-256-GCM-HKDF-SHA256` ペイロード
- 4 KB ブロックパディング

### メモリ・ディスク保護

- マスターキーを `mlock` で RAM 固定しロック／解放時に `memset_s` でゼロ消去
- `0o600` + `O_NOFOLLOW` + `fsync` によるアトミック書込
- `0o700` ディレクトリ内での `flock` 排他制御

### ウィンドウ・クリップボード・サンドボックス

- App Sandbox + Hardened Runtime
- 送受信ネットワーク権限ゼロ
- 既定で全ウィンドウに `NSWindow.sharingType = .none` を適用
- 機密コピー時に `org.nspasteboard.ConcealedType` と `org.nspasteboard.TransientType` を付与
- 編集フォーカス時はネイティブ `SecureField` へ切替

</details>

## これからの展望

「静かで控えめ、完全オフライン優先」という軸を守りながら、次の進化を予定しています。

- **パスワード＆パスフレーズ生成器** — 編集画面から高強度なパスワードや覚えやすいフレーズをワンクリック生成。
- **ライブ TOTP（2FA）認証コード** — 保存済みシークレットから 30 秒ごとの動的コードを表示しワンクリックコピー。
- **保管庫ヘルス＆期限サマリー** — 脆弱・重複パスワード、期限が近い SIM / 身分証 / カード、未紐付けアカウントを落ち着いた画面で把握。
- **オフライン移行・インポーター** — CSV、1Password、Bitwarden の書き出しデータをオフラインのままカードと関連付けへ整理。

## 入手とビルド

### ダウンロード

[GitHub Releases](https://github.com/je44/underpleat/releases) から最新の `Underpleat.dmg` をダウンロードし、ディスクイメージを開いて **Underpleat.app** を「**アプリケーション**」フォルダへドラッグします。

- **動作環境**：**macOS 14.0（Sonoma）** 以降（Apple Silicon / Intel ユニバーサルバイナリ）。
- **初回起動時の案内**：リリースのディスクイメージは Apple の公証を受けていないため、初回起動時に macOS でブロックされる場合があります。「**システム設定 → プライバシーとセキュリティ**」で「**このまま開く**」をクリックするか、ターミナルで `xattr -cr /Applications/Underpleat.app` を実行してください。

### ソースからビルド

**macOS 14.0（Sonoma）** 以降と macOS SDK 同梱の **Xcode** が必要です。

```bash
# Release ビルドを作成（dist/Underpleat.app）
./script/build_and_run.sh --build

# ビルドして Underpleat を起動
./script/build_and_run.sh

# ユニバーサル Release イメージを作成（dist/Underpleat.dmg）
./script/build_dmg.sh
```

<details>
<summary>プロジェクト構成・サードパーティライセンスを見る</summary>

```text
.
├── Underpleat/                  # macOS アプリ本体（AppKit + SwiftUI、暗号基盤、モデル、アセット）
│   ├── App/                     # アプリエントリおよびライフサイクル管理
│   ├── AppKit/                  # ウィンドウ、サイドバー、リスト、テーマ、メニュー
│   ├── SwiftUIViews/            # 詳細ビュー、エディタ、ロック画面、設定、バックアップ UI
│   ├── Models/                  # カードスキーマ、プライバシー制御、電話番号期限、アイコン解決
│   ├── Services/                # PWCF v2 暗号、UDPT バックアップ、BIP-39、暗号化鍵保管、ディスク I/O
│   ├── Stores/                  # Observable VaultStore 状態管理
│   └── Resources/               # BIP-39 英語単語リスト、PhoneRegions.json、Kubai ベクタデータ
├── Underpleat.xcodeproj/        # Xcode プロジェクト・スキーム
├── Underpleat.xcconfig          # ビルド設定およびサンドボックス／ゼロネットワーク定義
└── script/                      # ビルド・起動・DMG パッケージスクリプト
```

### サードパーティライセンス

- **BIP-39 English Wordlist** — [Underpleat/Resources/bip39-LICENSE.txt](Underpleat/Resources/bip39-LICENSE.txt)
- **libphonenumber Region Data** — [Underpleat/Resources/libphonenumber-LICENSE.txt](Underpleat/Resources/libphonenumber-LICENSE.txt)
- **Kubai Icons** — [Underpleat/Resources/kubai-icons-LICENSE.txt](Underpleat/Resources/kubai-icons-LICENSE.txt)

</details>

[組版の方針と出典](docs/README-typography.md) · [画面サンプルについて](docs/screenshots/README.md)
