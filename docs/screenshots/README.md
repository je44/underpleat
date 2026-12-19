# README screenshots

These PNGs are native macOS window captures of Underpleat using **17 fictional sample cards**. They are not AI-generated interface mockups. The account names, email addresses, phone numbers, passwords, document details and payment details are demonstration data. Email addresses use `example.com` / `example.org`; service URLs identify public services and are not contacted.

| Scene | What it shows |
| --- | --- |
| `overview-light.png` | Light appearance, all card categories, linked card stacks, offline brand icons, GitHub login and linked identities; passwords stay masked. |
| `overview-dark.png` | The same scene in dark appearance. |
| `phone-light.png` | One sample US number, its balance and renewal countdown, linked email and reverse links to dependent accounts. |
| `bankcard-light.png` | Unified Bank Card view with both credit and debit cards, offline bank issuers, auto-matched network icons, MM/YY expiry and linked identities. |
| `privacy-dark.png` | Enhanced masking with Gaussian blur fields, masked linked identities and hidden list summaries. |

`README.md` uses English screenshots by default. `en/`, `ja/`, `zh-Hant/` and `zh-Hans/` contain the four supported UI languages, all with the same single fictional US phone sample. The Japanese README uses the Japanese screenshots in `ja/`. README hero images follow the reader's light/dark color scheme; the phone and privacy scenes sit beside their corresponding feature descriptions. All image references are relative repository paths, so no external image host is required.

## Regenerate on macOS

From the repository root, with Xcode and permission to capture the screen:

```bash
python3 script/capture_readme_screenshots.py

# Optional: capture only one language or scene.
python3 script/capture_readme_screenshots.py --locale zh-Hant --scene phone-light
```

The script copies the current app source into the ignored `.build/ReadmeScreenshots/source/` directory, builds a disposable app with the separate bundle ID `local.underpleat.readme-screenshots`, and captures only that app's windows with macOS `screencapture`. The production app and its source files are not modified. The preview uses the actual `MainWindowController`, AppKit workspace, SwiftUI detail view, icon assets, localization and privacy rendering.

In the disposable copy only, the real app entry point is replaced, the vault initializer's authentication-state lookup is skipped, and an in-memory store receives [SampleCards.json](../../script/readme-screenshots/SampleCards.json). A small extension selects the scene. This avoids opening a vault, reading or writing Keychain entries, starting disk sessions, requesting notification access or registering the real app's system observers. The preview's privacy, language and capture settings use a separate defaults suite with volatile overrides. The production app's screenshot protection is unchanged.

Screenshots include the native window frame, exclude the cursor and window shadow, and retain the display's native pixel scale. Expiry dates are computed from the capture date so the renewal example remains relevant. Card modification dates are fixed sample metadata. [manifest.json](manifest.json) records the latest capture's base revision, whether source edits were uncommitted, selected languages and scenes, and fixture hash. Its image list records dimensions and file hashes for all checked-in screenshots, including images retained from earlier captures.

The generated app and build logs stay under `.build/`; only these PNGs, the manifest and the reusable capture sources belong in Git. Capturing screenshots does not push or upload anything.
