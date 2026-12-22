<div align="center">

<img src="Underpleat/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" height="96" alt="Underpleat app icon" />

# Underpleat

Privacy, neatly tucked away.

</div>

**English** · [繁體中文](README.zh-TW.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

Some things don't belong in the cloud — and checking a password shouldn't feel like opening a cluttered spreadsheet or dodging subscription prompts.

Underpleat is a quiet, completely offline personal card organizer for macOS that keeps your passwords, accounts, phone numbers, and vital records in order, unfolding only when you reach for them.

macOS 14.0+ · 100% Offline · No Accounts or Subscriptions · Native macOS

[Website](https://underpleat.engawadesk.com) · [Everyday use](#everyday-use) · [Card types](#a-place-for-every-record) · [Security](#security-and-implementation) · [Download & build](#download-and-build)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/overview-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/overview-light.png" />
  <img src="docs/screenshots/en/overview-light.png" width="1360" alt="Underpleat workspace with card categories, a GitHub login and linked identities" />
</picture>

All screenshots use fictional data and the same single US phone sample. [Light appearance](docs/screenshots/en/overview-light.png) · [Dark appearance](docs/screenshots/en/overview-dark.png).

## Everyday use

### See which accounts depend on a number

Modern accounts are tangled together. Before you cancel an old SIM card or retire an email address, the scariest question is always: *"What else is still linked to this?"*

In Underpleat, you can link logins, subscriptions, social accounts, credit cards, software licenses, and notes back to the **Phone** or **Email** cards they depend on. Open any phone or email card to see both **forward and reverse links** at a glance — no guesswork, no accidental lockouts.

### Keep track of SIM renewals

If you juggle multiple phone numbers or overseas keep-alive SIM cards, ordinary password managers leave you on your own. Underpleat gives phone numbers a dedicated home:

- **246 worldwide regions & calling codes** with crisp bundled flags, multilingual search, and automatic cleanup of duplicate prefixes when you paste.
- **Balance tracking** with unmistakable region-aware currency prefixes (`NT$`, `CN¥`, `JP¥`, `US$`, `HK$`, `€`, `£`, and more).
- **Renewal & expiry reminders**: track one-time dates or recurring cycles (*Custom Days*, *Calendar Month*, *Calendar Year*), spot compact countdown badges in the list, and receive a quiet local macOS notification 7 days before expiry at 09:00.

<img src="docs/screenshots/en/phone-light.png" width="1360" alt="A single sample US phone number with a US$35.00 balance, monthly renewal and linked accounts" />

One US number, its balance and renewal date, with the accounts that depend on it.

### Reveal only what you need

Privacy shouldn't be an all-or-nothing toggle.

- **Unfold one field at a time**: passwords, security Q&A, card numbers, IDs, and license keys stay tucked behind masks by default until you tap the exact field you need.
- **Enhanced Masking for public spaces**: hide usernames, emails, phone numbers, URLs, and list summaries too with a single switch.
- **Three masking styles**: pick between native dots, Gaussian blur, or pixelated mosaic — and search freely knowing hidden fields are never matched or leaked while masked.
- **Screen and clipboard protection**: requests macOS capture protection by default. Copied secrets clear after **30 seconds** and carry private and transient clipboard markers for compatible history tools.

<img src="docs/screenshots/en/privacy-dark.png" width="1360" alt="Dark workspace with Enhanced Masking hiding fields, linked identities and list summaries" />

Enhanced Masking in dark appearance. Fields, linked identities and list summaries stay hidden.

### Keep your vault on your Mac

Underpleat has no account system, no remote servers, and **zero network permissions** at the operating system level.

- Unlock with your in-app vault password; lock automatically on idle, display/system sleep, or fast user switching — or lock instantly anytime with `⇧⌘L`.
- **Move to a new Mac on your own terms**: export everything into a single encrypted **`.udpt`** archive protected by **10 English recovery words** (with an optional printable `.txt` recovery card). When restoring, preview and cherry-pick individual cards or bring back the whole vault, choose how conflicts are handled, or rebuild straight from the first-launch screen on a fresh Mac.

## A place for every record

Organize your records across **3 clear groups and 11 tailored card types**, each with dedicated core fields, extensible notes, paired **Security Question & Answer** fields, favorites, and custom ordering:

| Group | What fits inside |
| --- | --- |
| **Identities** | Phone · Email · Identity (Passport, National ID, etc.) |
| **Accounts & Services** | Login · Subscriptions · Social · Wi-Fi |
| **Assets & Notes** | Credit Card · Software License · Secure Note · Password |

- **Offline visual recognition**: bundled with **209 crisp brand logos**, **246 region flags**, and bespoke category icons. Underpleat automatically matches icons from URLs, email domains, titles, and credit card networks (Visa, Mastercard, American Express, UnionPay, JCB, Discover) — completely offline, with zero external favicon requests.
- **Native macOS**: built with AppKit + SwiftUI for macOS 14.0+, with Light / Dark / System appearances, a collapsible sidebar, and built-in **English, Japanese, Traditional Chinese, and Simplified Chinese** UI languages. Choose a language in Settings → General; the change takes effect when you reopen the app.

<details>
<summary>Keyboard shortcuts</summary>

| Shortcut | Action |
| --- | --- |
| `⌘N` | New card |
| `⌘S` | Save |
| `⌘F` | Search |
| `⇧⌘L` | Lock |
| `⇧⌘E` | Export |
| `⇧⌘I` | Import |
| `⌃⌘S` | Toggle sidebar |
| `⌘,` | Settings |

</details>

## The name

**Underpleat** (UN-der-pleet) comes from tailoring — the inward fold of fabric tucked beneath an outer pleat. Its inspiration is the lining of a traditional Japanese *haori* (羽織): calm and understated on the outside, thoughtfully crafted on the inside, shown only when the wearer chooses.

The monochrome **curled-tail fox** icon shares that same posture — quiet, composed, tail folded neatly across itself in warm white and deep ink, keeping watch without ever raising its voice.

## Security and implementation

The encryption formats, key handling and platform controls are documented below.

<details>
<summary>View full cryptographic architecture, memory hygiene & sandbox boundaries</summary>

### Local Vault (`PWCF v2`)

- 256-bit master key
- per-save 32-byte random salt
- `HKDF-SHA256` file subkey
- `AES-256-GCM` with full header AAD
- 4 KB block padding to obscure payload size

### Key & Unlock Protection

- `PBKDF2-HMAC-SHA256` (600,000 rounds) + `AES-256-GCM` wrapped master key stored as an encrypted local envelope inside the app's sandbox container (`0o600` + `O_NOFOLLOW` + `fsync` atomic writes); persistent exponential backoff after 4 failed attempts (`30s → 1m → 2m → 5m → 15m`)

### Portable Backups (`.udpt v1`)

- 10-word English BIP-39 mnemonic (104-bit entropy + 6-bit SHA-256 checksum, single-line hyphenated format, anti-paste 3-word setup quiz)
- `PBKDF2-HMAC-SHA256` (600,000 rounds) KEK
- `AES-256-GCM-HKDF-SHA256` payload
- 4 KB block padding

### Memory & Disk Hygiene

- Master key pinned via `mlock` and zeroed via `memset_s` on lock/deinit
- atomic `0o600` `O_NOFOLLOW` + `fsync` writes
- `flock` exclusive lease inside `0o700` directory

### Window, Clipboard & Sandbox

- App Sandbox + Hardened Runtime
- zero outgoing & zero incoming network entitlements
- `NSWindow.sharingType = .none` enabled by default
- secret copies tagged with `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`
- static masks switch cleanly to native `SecureField` during editing

</details>

## Roadmap

Underpleat grows carefully without compromising its quiet, offline-first core:

- **Built-in Password & Passphrase Generator** — Generate high-entropy passwords or memorable passphrases right inside the card editor.
- **Live TOTP (2FA) Authenticator** — Turn stored one-time secrets into live 30-second countdown codes with one-click copy.
- **Vault Health & Expiry Overview** — A calm view surfacing weak or reused passwords, upcoming SIM/ID/card expirations, and unlinked orphan accounts.
- **Offline Migration & Importers** — Import CSV, 1Password, and Bitwarden exports into Underpleat's structured cards and links without touching the network.

## Download and build

> **Upgrading from v0.1.0** · The new bundle ID gives this build a separate vault. Before replacing the app, export a `.udpt` backup and keep your 10 recovery words safe. On first launch, choose **Restore from .udpt Backup…**.

### Download

Download the latest `Underpleat.dmg` from [GitHub Releases](https://github.com/je44/underpleat/releases), open the disk image, and drag **Underpleat.app** into **Applications**.

- **Requirements:** **macOS 14.0 (Sonoma)** or later (Universal binary for Apple Silicon and Intel).
- **First launch note:** Because the release disk image is not notarized by Apple, macOS may block it on first launch. Open **System Settings → Privacy & Security** and click **Open Anyway**, or run `xattr -cr /Applications/Underpleat.app` in Terminal.

### Build from source

Requires **macOS 14.0 (Sonoma)** or later and **Xcode** with the macOS SDK.

```bash
# Build Release binary into dist/Underpleat.app
./script/build_and_run.sh --build

# Build and launch Underpleat
./script/build_and_run.sh

# Build a Universal Release disk image into dist/Underpleat.dmg
./script/build_dmg.sh
```

<details>
<summary>View repository structure & third-party credits</summary>

```text
.
├── Underpleat/                  # macOS application source (AppKit + SwiftUI, Crypto, Models, Assets)
│   ├── App/                     # Application entry point & lifecycle
│   ├── AppKit/                  # Window, sidebar, card list, theme & menus
│   ├── SwiftUIViews/            # Detail pane, editor, lock screen, settings & backup sheets
│   ├── Models/                  # Card schema, privacy controls, phone expiry & icon resolver
│   ├── Services/                # PWCF v2 crypto, UDPT archives, BIP-39 mnemonic, encrypted key storage & disk I/O
│   ├── Stores/                  # Observable VaultStore state machine
│   └── Resources/               # BIP-39 English wordlist, PhoneRegions.json & Kubai sidebar vectors
├── Underpleat.xcodeproj/        # Xcode project & scheme
├── Underpleat.xcconfig          # Build configuration & sandbox/network flags
└── script/                      # Build, launch & DMG packaging scripts
```

### Third-Party Credits

- **BIP-39 English Wordlist** — [Underpleat/Resources/bip39-LICENSE.txt](Underpleat/Resources/bip39-LICENSE.txt)
- **libphonenumber Region Data** — [Underpleat/Resources/libphonenumber-LICENSE.txt](Underpleat/Resources/libphonenumber-LICENSE.txt)
- **Kubai Icons** — [Underpleat/Resources/kubai-icons-LICENSE.txt](Underpleat/Resources/kubai-icons-LICENSE.txt)

</details>

[Typography and sources](docs/README-typography.md) · [Screenshot notes](docs/screenshots/README.md)
