<div align="center">

<img src="Underpleat/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" height="96" alt="Underpleat app icon" />

# Underpleat

密碼藏在摺裡。

</div>

[English](README.md) · **繁體中文** · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

有些資料你不想交給雲端，也不想每次打開都被紅點、訂閱提示和複雜表單打擾。

Underpleat 是專為 macOS 打造的純離線私人卡片夾——把密碼、帳號、門號與重要證件安靜收好，理清它們彼此的關係，只在你需要的那一刻輕輕展開。

macOS 14.0+ · 100% 純離線 · 無需帳號與訂閱 · 原生 macOS 體驗

[官網](https://underpleat.engawadesk.com) · [日常使用](#日常使用) · [卡片類型](#每份資料各有其位) · [安全](#安全與實作) · [下載與編譯](#下載與編譯)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/zh-Hant/overview-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/zh-Hant/overview-light.png" />
  <img src="docs/screenshots/zh-Hant/overview-light.png" width="1360" alt="Underpleat 主畫面：卡片分類、GitHub 登入資料與關聯身份" />
</picture>

所有畫面均為虛構資料，門號統一使用同一組美國範例。[淺色外觀](docs/screenshots/zh-Hant/overview-light.png) · [深色外觀](docs/screenshots/zh-Hant/overview-dark.png)。

## 日常使用

### 停用門號前，先看清帳號關聯

現代人的帳號彼此牽連：換一支手機號或停用舊信箱，最怕的是「到底還有哪幾個服務綁在上面？」。

在 Underpleat 裡，登入帳號、訂閱服務、社群、信用卡、軟體授權與備註都能直接連回對應的**手機號**與**郵箱**。打開任何一張門號或信箱卡片，**正向與反向關聯**一目了然——動手註銷之前，心裡完全有底。

### 記住每張 SIM 卡的續期

如果你手上有好幾張 SIM 卡或海外保號門號，傳統密碼管理器幾乎幫不上忙。Underpleat 替門號留了專屬空間：

- 內建 **246 個國家與地區區碼**與高解析度國旗，貼上號碼會自動整理重複國碼。
- **餘額記錄**自動對應當地不易混淆的幣別（如 `NT$`、`CN¥`、`JP¥`、`US$`、`HK$`、`€`、`£`）。
- **保號到期提醒**：支援單次到期或循環週期（自訂天數、自然月、自然年），列表右上角有精簡倒數徽章，到期前 7 天上午 9 點還會用 macOS 本機通知輕聲提醒你。

<img src="docs/screenshots/zh-Hant/phone-light.png" width="1360" alt="單一美國範例門號、US$35.00 餘額、每月續期與關聯帳號" />

一組美國門號，連同餘額、續期日期，以及依賴它的帳號一起收好。

### 只展開眼前需要的資料

私密資料不該在「全看光」和「全鎖死」之間二選一。

- **需要哪一欄，才開哪一欄**：密碼、安全問答、卡號、證件號與授權碼預設靜靜收在遮罩裡，點開就看、收起就藏。
- **公共場合一鍵強化遮罩**：連帳號、郵箱、電話、網址與列表摘要都能一起藏起來，旁邊有人路過也安心。
- **三種遮罩質感**：可自由切換原生圓點、高斯模糊或像素馬賽克；搜尋時也不會比對或外洩已隱藏的欄位。
- **視窗與剪貼簿防護**：預設向 macOS 請求視窗擷取保護。複製的私密資料在 **30 秒後自動清除**，並附上私密與暫存標記，供支援這些標記的剪貼簿歷史工具辨識。

<img src="docs/screenshots/zh-Hant/privacy-dark.png" width="1360" alt="深色主畫面開啟強化遮罩，隱藏欄位、關聯身份與列表摘要" />

深色外觀下的強化遮罩：欄位、關聯身份與列表摘要一併隱藏。

### 把資料留在自己的 Mac

Underpleat 沒有帳號系統、沒有雲端伺服器，甚至在系統層級就**零對外、零對內網路權限**。

- 日常使用 App 內獨立密碼解鎖；閒置、螢幕休眠或切換使用者時自動上鎖，也能隨時按 `⇧⌘L` 立刻收好。
- **換新 Mac 也能自己帶走**：把整個卡片夾匯出成單一加密備份檔（`.udpt`），只靠 **10 個英文單字**（可選擇印出 `.txt` 救援卡）保護。還原時可以預覽並挑選單筆或全部卡片，自由決定要保留較新項目、覆蓋或另存新檔，也能在全新 Mac 首次啟動時直接重建。

## 每份資料，各有其位

所有資料依照真實生活分成 **3 大群組、11 種專屬卡片**，每種都有貼合用途的核心欄位，也能自由補充自訂區塊與成對的**安全問答**，並支援收藏置頂與自由排序：

| 群組 | 收納項目 |
| --- | --- |
| **身份憑證** | 手機號 · 郵箱 · 身分證件（護照、身分證等） |
| **帳號與服務** | 登入 · 訂閱服務 · 社交 · Wi-Fi |
| **資產與筆記** | 信用卡 · 軟體授權 · 安全備註 · 純密碼 |

- **全離線自動配圖**：內建 **209 款高解析度品牌圖示**、**246 面地區旗幟**與專屬分類圖示，會依據網址、信箱網域、標題與信用卡卡號自動辨識配對（支援 Visa、Mastercard、American Express、銀聯、JCB、Discover），全程不向外部發送任何請求。
- **原生 macOS 手感**：以 AppKit + SwiftUI 打造，支援淺色／深色／跟隨系統外觀與可收合側欄，介面內建**繁體中文、簡體中文、English、日本語** 與跟隨系統。可在「設定 → 一般」切換語言，重新開啟 App 後生效。

<details>
<summary>鍵盤快捷鍵</summary>

| 快捷鍵 | 動作 |
| --- | --- |
| `⌘N` | 新增卡片 |
| `⌘S` | 儲存 |
| `⌘F` | 搜尋 |
| `⇧⌘L` | 鎖定 |
| `⇧⌘E` | 匯出 |
| `⇧⌘I` | 匯入 |
| `⌃⌘S` | 切換側欄 |
| `⌘,` | 設定 |

</details>

## 名字的由來

**Underpleat**（讀作 UN-der-pleet）借用服裝剪裁裡的術語，指的是褶子向內折回、藏在表層底下的那一層結構。它的靈感來自日本傳統男式**羽織（Haori）的內襯**——外在安靜克制，內側卻細心收著講究的紋樣與秩序；什麼時候展開，永遠由你自己決定。

圖示裡那隻單色**蜷尾靜狐**也是同一種姿態：低頭蜷身，將尾巴輕輕覆在身前，暖白與深墨之間不喧嘩，卻始終清醒守著你的祕密。

## 安全與實作

以下記錄加密格式、金鑰處理方式與系統層級控制的實作。

<details>
<summary>查看完整加密架構、記憶體保護與沙盒邊界</summary>

### 本機密碼庫（`PWCF v2`）

- 256-bit 主金鑰
- 每次存檔獨立 32-byte 隨機鹽
- `HKDF-SHA256` 檔案子金鑰
- `AES-256-GCM` 含完整標頭 AAD 驗證
- 4 KB 區塊填充隱藏資料真實大小

### 金鑰與解鎖保護

- `PBKDF2-HMAC-SHA256`（600,000 次迭代）＋ `AES-256-GCM` 封裝主金鑰，以加密信封形式存於 App 本機沙盒容器內（`0o600` + `O_NOFOLLOW` + `fsync` 原子寫入）；連續輸錯 4 次後觸發持久化指數退避冷卻（`30s → 1m → 2m → 5m → 15m`）

### 可攜式備份（`.udpt v1`）

- 10 詞英文 BIP-39 助記詞（104-bit 熵值＋ 6-bit SHA-256 校驗碼，單行連字號格式，設定時內建防貼上 3 詞抽測）· `PBKDF2-HMAC-SHA256`（600,000 次）衍生 KEK
- `AES-256-GCM-HKDF-SHA256` 加密載荷
- 4 KB 區塊填充

### 記憶體與磁碟防護

- 主金鑰以 `mlock` 鎖定於記憶體，鎖定／釋放時以 `memset_s` 主動清零
- `0o600` + `O_NOFOLLOW` + `fsync` 原子寫入
- `0o700` 目錄內 `flock` 獨占鎖

### 視窗、剪貼簿與沙盒

- App Sandbox + Hardened Runtime
- 零對外與零對內網路權限
- 所有視窗預設 `NSWindow.sharingType = .none`
- 複製私密欄位自動附加 `org.nspasteboard.ConcealedType` 與 `org.nspasteboard.TransientType`
- 靜態遮罩於編輯焦點自動切回原生 `SecureField`

</details>

## 接下來的方向

Underpleat 會繼續守住「安靜、克制、離線優先」的底線，慢慢把這些想法補齊：

- **內建密碼與詞組產生器** — 編輯卡片時一鍵產生高強度隨機密碼或好記詞組。
- **即時 TOTP（兩步驟驗證）動態碼** — 讓存好的一次性密碼直接顯示 30 秒倒數驗證碼並一鍵複製。
- **密碼庫健康度與到期總覽** — 用沉靜直覺的視圖提醒弱密碼、重複密碼、快到期的門號／證件／信用卡，以及還沒建立關聯的孤立帳號。
- **全離線資料匯入** — 不連網就能從 CSV、1Password、Bitwarden 匯出檔整理成 Underpleat 的卡片與關聯網絡。

## 下載與編譯

> **從 v0.1.0 升級** · 新版更換了 Bundle ID，會使用獨立的密碼庫。請先用舊版匯出 `.udpt` 備份並妥善保管 10 個助記詞，首次開啟新版時選擇「從 .udpt 備份恢復資料…」。

### 下載安裝

前往 [GitHub Releases](https://github.com/je44/underpleat/releases) 下載最新版 `Underpleat.dmg`，開啟映像檔後將 **Underpleat.app** 拖入「**應用程式**」資料夾即可使用。

- **系統需求**：**macOS 14.0（Sonoma）** 或更新版本（Apple Silicon 與 Intel 通用版本）。
- **首次開啟說明**：由於發佈映像檔未經 Apple 公證，首次啟動時 macOS 可能會攔截。請前往「**系統設定 → 隱私權與安全性**」點擊「**仍要打開**」，或在終端機執行 `xattr -cr /Applications/Underpleat.app`。

### 自行編譯

需要 **macOS 14.0（Sonoma）** 或更新版本，以及含 macOS SDK 的 **Xcode**。

```bash
# 編譯 Release 版本至 dist/Underpleat.app
./script/build_and_run.sh --build

# 編譯並啟動 Underpleat
./script/build_and_run.sh

# 打包通用架構安裝映像檔至 dist/Underpleat.dmg
./script/build_dmg.sh
```

<details>
<summary>查看專案目錄結構與第三方授權</summary>

```text
.
├── Underpleat/                  # macOS 應用程式原始碼（AppKit + SwiftUI、加密引擎、模型與資源）
│   ├── App/                     # 應用入口與生命週期管理
│   ├── AppKit/                  # 主視窗、側欄、列表、視覺主題與選單
│   ├── SwiftUIViews/            # 詳情頁、編輯器、鎖定畫面、設定視窗與備份流程
│   ├── Models/                  # 卡片結構、隱私控制、保號到期與圖示解析器
│   ├── Services/                # PWCF v2 加密、UDPT 備份、BIP-39 助記詞、加密金鑰封裝與磁碟讀寫
│   ├── Stores/                  # Observable VaultStore 狀態機
│   └── Resources/               # BIP-39 英文詞庫、PhoneRegions.json 與 Kubai 側欄向量
├── Underpleat.xcodeproj/        # Xcode 專案與 Scheme
├── Underpleat.xcconfig          # 建置參數與沙盒／零網路設定
└── script/                      # 編譯、啟動與 DMG 打包腳本
```

### 第三方授權致謝

- **BIP-39 English Wordlist** — [Underpleat/Resources/bip39-LICENSE.txt](Underpleat/Resources/bip39-LICENSE.txt)
- **libphonenumber Region Data** — [Underpleat/Resources/libphonenumber-LICENSE.txt](Underpleat/Resources/libphonenumber-LICENSE.txt)
- **Kubai Icons** — [Underpleat/Resources/kubai-icons-LICENSE.txt](Underpleat/Resources/kubai-icons-LICENSE.txt)

</details>

[排版依據與來源](docs/README-typography.md) · [樣張說明](docs/screenshots/README.md)
