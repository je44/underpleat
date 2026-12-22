<div align="center">

<img src="Underpleat/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" height="96" alt="Underpleat app icon" />

# Underpleat

密码藏在褶里。

</div>

[English](README.md) · [繁體中文](README.zh-TW.md) · [日本語](README.ja.md) · **简体中文**

有些资料你不想交给云端，也不想每次打开都被红点、订阅提示和复杂表单打扰。

Underpleat 是专为 macOS 打造的纯离线私人卡片夹——把密码、账号、手机号与重要证件安静收好，理清它们彼此的关系，只在你需要的那一刻轻轻展开。

macOS 14.0+ · 100% 纯离线 · 无需账号与订阅 · 原生 macOS 体验

[官网](https://underpleat.engawadesk.com) · [日常使用](#日常使用) · [卡片类型](#每份资料各有其位) · [安全](#安全与实现) · [下载与编译](#下载与编译)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/zh-Hans/overview-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/zh-Hans/overview-light.png" />
  <img src="docs/screenshots/zh-Hans/overview-light.png" width="1360" alt="Underpleat 主界面：卡片分类、GitHub 登录资料与关联身份" />
</picture>

所有画面均为虚构数据，手机号统一使用同一组美国示例。[浅色外观](docs/screenshots/zh-Hans/overview-light.png) · [深色外观](docs/screenshots/zh-Hans/overview-dark.png)。

## 日常使用

### 停用手机号前，先看清账号关联

现代人的账号彼此牵连：换一个手机号或弃用旧邮箱，最怕的是「到底还有哪几个服务绑在上面？」。

在 Underpleat 里，登录账号、订阅服务、社交、信用卡、软件授权与备注都能直接连回对应的**手机号**与**邮箱**。打开任何一张号码或邮箱卡片，**正向与反向关联**一目了然——动手注销之前，心里完全有底。

### 记住每张 SIM 卡的续期

如果你手上有好几张 SIM 卡或海外保号卡，传统密码管理器几乎帮不上忙。Underpleat 给手机号留了专属空间：

- 内置 **246 个国家与地区区号**与高清国旗，粘贴号码会自动整理重复区号。
- **余额记录**自动对应当地不易混淆的币种（如 `NT$`、`CN¥`、`JP¥`、`US$`、`HK$`、`€`、`£`）。
- **保号到期提醒**：支持单次到期或循环周期（自定义天数、自然月、自然年），列表右上角有精简倒数徽章，到期前 7 天上午 9 点还会用 macOS 本地通知轻声提醒你。

<img src="docs/screenshots/zh-Hans/phone-light.png" width="1360" alt="单一美国示例手机号、US$35.00 余额、每月续期与关联账号" />

一组美国手机号，连同余额、续期日期，以及依赖它的账号一起收好。

### 只展开眼前需要的资料

私密资料不该在「全看光」和「全锁死」之间二选一。

- **需要哪一栏，才开哪一栏**：密码、安全问答、卡号、证件号与授权码默认静静收在遮罩里，点开就看、收起就藏。
- **公共场合一键强化遮罩**：连账号、邮箱、电话、网址与列表摘要都能一起藏起来，旁边有人路过也安心。
- **三种遮罩质感**：可自由切换原生圆点、高斯模糊或像素马赛克；搜索时也不会匹配或泄露已隐藏的字段。
- **窗口与剪贴板防护**：默认向 macOS 请求窗口捕获保护。复制的私密资料在 **30 秒后自动清除**，并附上私密与临时标记，供支持这些标记的剪贴板历史工具识别。

<img src="docs/screenshots/zh-Hans/privacy-dark.png" width="1360" alt="深色主界面开启强化遮罩，隐藏字段、关联身份与列表摘要" />

深色外观下的强化遮罩：字段、关联身份与列表摘要一并隐藏。

### 把资料留在自己的 Mac

Underpleat 没有账号系统、没有云服务器，甚至在系统层级就**零对外、零对内网络权限**。

- 日常使用 App 内独立密码解锁；闲置、屏幕休眠或切换用户时自动上锁，也能随时按 `⇧⌘L` 立刻收好。
- **换新 Mac 也能自己带走**：把整个卡片夹导出成单一加密备份文件（`.udpt`），只靠 **10 个英文单词**（可选择打印 `.txt` 救援卡）保护。还原时可以预览并挑选单条或全部卡片，自由决定要保留较新项目、覆盖或另存新项，也能在全新 Mac 首次启动时直接重建。

## 每份资料，各有其位

所有资料依照真实生活分成 **3 大分组、11 种专属卡片**，每种都有贴合用途的核心字段，也能自由补充自定义区块与成对的**安全问答**，并支持收藏置顶与自由排序：

| 分组 | 收纳项目 |
| --- | --- |
| **身份凭证** | 手机号 · 邮箱 · 身份证件（护照、身份证等） |
| **账号与服务** | 登录 · 订阅服务 · 社交 · Wi-Fi |
| **资产与笔记** | 信用卡 · 软件授权 · 安全备注 · 纯密码 |

- **全离线自动配图**：内置 **209 款高清品牌图标**、**246 面地区旗帜**与专属分类图标，会依据网址、邮箱域名、标题与信用卡卡号自动识别配对（支持 Visa、Mastercard、American Express、银联、JCB、Discover），全程不向外部发送任何请求。
- **原生 macOS 手感**：以 AppKit + SwiftUI 打造，支持浅色／深色／跟随系统外观与可收起侧栏，界面内置**简体中文、繁體中文、English、日本語** 与跟随系统。可在“设置 → 通用”切换语言，重新打开 App 后生效。

<details>
<summary>键盘快捷键</summary>

| 快捷键 | 操作 |
| --- | --- |
| `⌘N` | 新建卡片 |
| `⌘S` | 保存 |
| `⌘F` | 搜索 |
| `⇧⌘L` | 锁定 |
| `⇧⌘E` | 导出 |
| `⇧⌘I` | 导入 |
| `⌃⌘S` | 切换侧栏 |
| `⌘,` | 设置 |

</details>

## 名字的由来

**Underpleat**（读作 UN-der-pleet）借用服装剪裁里的术语，指的是褶子向内折回、藏在表层底下的那一层结构。它的灵感来自日本传统男式**羽织（Haori）的内衬**——外在安静克制，内侧却细心收着讲究的纹样与秩序；什么时候展开，永远由你自己决定。

图标里那只单色**蜷尾静狐**也是同一种姿态：低头蜷身，将尾巴轻轻覆在身前，暖白与深墨之间不喧哗，却始终清醒守着你的秘密。

## 安全与实现

以下记录加密格式、密钥处理方式与系统层级控制的实现。

<details>
<summary>查看完整加密架构、内存保护与沙盒边界</summary>

### 本地密码库（`PWCF v2`）

- 256-bit 主密钥
- 每次保存独立 32-byte 随机盐
- `HKDF-SHA256` 文件子密钥
- `AES-256-GCM` 含完整标头 AAD 认证
- 4 KB 分块填充隐藏真实体积

### 密钥与解锁保护

- `PBKDF2-HMAC-SHA256`（600,000 次迭代）＋ `AES-256-GCM` 封装主密钥，以加密信封形式存于 App 本地沙盒容器内（`0o600` + `O_NOFOLLOW` + `fsync` 原子写入）；连续输错 4 次后触发持久化指数退避冷却（`30s → 1m → 2m → 5m → 15m`）

### 可移植备份（`.udpt v1`）

- 10 词英文 BIP-39 助记词（104-bit 熵值＋ 6-bit SHA-256 校验位，单行连字符格式，设置时内置防粘贴 3 词抽测）· `PBKDF2-HMAC-SHA256`（600,000 次）派生 KEK
- `AES-256-GCM-HKDF-SHA256` 加密载荷
- 4 KB 分块填充

### 内存与磁盘防护

- 主密钥通过 `mlock` 锁定在内存中，锁定／释放时使用 `memset_s` 主动清零
- `0o600` + `O_NOFOLLOW` + `fsync` 原子写入
- `0o700` 目录内 `flock` 独占锁

### 窗口、剪贴板与沙盒

- App Sandbox + Hardened Runtime
- 零对外与零对内网络权限
- 所有窗口默认 `NSWindow.sharingType = .none`
- 复制私密字段自动附加 `org.nspasteboard.ConcealedType` 与 `org.nspasteboard.TransientType`
- 静态遮罩在编辑焦点自动切回原生 `SecureField`

</details>

## 接下来的方向

Underpleat 会继续守住「安静、克制、离线优先」的底线，慢慢把这些想法补齐：

- **内置密码与词组生成器** — 编辑卡片时一键生成高强度随机密码或好记词组。
- **实时 TOTP（两步验证）动态口令** — 让存好的一次性密码直接显示 30 秒倒计时验证码并一键复制。
- **密码库健康度与到期总览** — 用沉静直观的视图提醒弱密码、重复密码、快到期的手机号／证件／信用卡，以及还没建立关联的孤立账号。
- **全离线数据导入** — 不联网就能从 CSV、1Password、Bitwarden 导出文件整理成 Underpleat 的卡片与关联网络。

## 下载与编译

> **从 v0.1.0 升级** · 新版更换了 Bundle ID，会使用独立的密码库。请先用旧版导出 `.udpt` 备份并妥善保管 10 个助记词，首次打开新版时选择“从 .udpt 备份恢复数据…”。

### 下载安装

前往 [GitHub Releases](https://github.com/je44/underpleat/releases) 下载最新版 `Underpleat.dmg`，打开镜像文件后将 **Underpleat.app** 拖入「**应用程序**」文件夹即可使用。

- **系统要求**：**macOS 14.0（Sonoma）** 或更高版本（Apple Silicon 与 Intel 通用版本）。
- **首次打开说明**：由于发布镜像未经 Apple 公证，首次启动时 macOS 可能会拦截。请前往「**系统设置 → 隐私与安全性**」点击「**仍要打开**」，或在终端执行 `xattr -cr /Applications/Underpleat.app`。

### 自行编译

需要 **macOS 14.0（Sonoma）** 或更高版本，以及含 macOS SDK 的 **Xcode**。

```bash
# 编译 Release 版本到 dist/Underpleat.app
./script/build_and_run.sh --build

# 编译并启动 Underpleat
./script/build_and_run.sh

# 打包通用架构安装镜像到 dist/Underpleat.dmg
./script/build_dmg.sh
```

<details>
<summary>查看项目目录结构与第三方许可</summary>

```text
.
├── Underpleat/                  # macOS 应用源码（AppKit + SwiftUI、加密引擎、模型与资源）
│   ├── App/                     # 应用入口与生命周期管理
│   ├── AppKit/                  # 主窗口、侧栏、列表、视觉主题与菜单
│   ├── SwiftUIViews/            # 详情页、编辑器、锁定界面、设置窗口与备份流程
│   ├── Models/                  # 卡片模型、隐私控制、保号到期与图标解析器
│   ├── Services/                # PWCF v2 加密、UDPT 备份、BIP-39 助记词、加密密钥封装与磁盘读写
│   ├── Stores/                  # Observable VaultStore 状态机
│   └── Resources/               # BIP-39 英文词库、PhoneRegions.json 与 Kubai 侧栏矢量
├── Underpleat.xcodeproj/        # Xcode 工程与 Scheme
├── Underpleat.xcconfig          # 构建参数与沙盒／零网络配置
└── script/                      # 编译、启动与 DMG 打包脚本
```

### 第三方许可致谢

- **BIP-39 English Wordlist** — [Underpleat/Resources/bip39-LICENSE.txt](Underpleat/Resources/bip39-LICENSE.txt)
- **libphonenumber Region Data** — [Underpleat/Resources/libphonenumber-LICENSE.txt](Underpleat/Resources/libphonenumber-LICENSE.txt)
- **Kubai Icons** — [Underpleat/Resources/kubai-icons-LICENSE.txt](Underpleat/Resources/kubai-icons-LICENSE.txt)

</details>

[排版依据与来源](docs/README-typography.md) · [样张说明](docs/screenshots/README.md)
