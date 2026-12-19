# README typography

The four READMEs share one editorial structure. English is the default; the Japanese README uses English app screenshots while Japanese UI localization remains planned work.

This layout draws on specific Japanese typography and information-design references. It is an interpretation for Underpleat, rather than a claim that Japan has one visual style.

## References and decisions

| Reference | Principle in the source | Application here |
| --- | --- | --- |
| [Digital Agency of Japan — Spacing](https://design.digital.go.jp/dads/foundations/spacing/) | Consistent spacing clarifies relationships, hierarchy and reading order. | Use a single reading column, regular paragraph breaks and captions immediately after their images. Keep the phone and privacy scenes next to the features they explain. |
| [Morisawa — 組み方を考える](https://www.morisawa.co.jp/culture/japanese-typesetting/10/) | Heading, body and annotation sizes form a hierarchy. Line spacing guides the eye to the next line and needs to work with line length. | Use semantic heading levels, short paragraphs and a small set of text treatments. Center only the compact brand signature; align the reading text to one left edge. |
| [Digital Agency of Japan — Typography and accessibility](https://design.digital.go.jp/dads/foundations/typography/accessibility/) | Preserve text resizing, avoid replacing text with images, and use headings, summaries and navigation to aid reading. Japanese italics should be used sparingly. | Keep all prose as selectable text. Add a short section index, use ordinary text for Japanese captions, and keep technical detail in expandable sections. |
| [Digital Agency of Japan — Layout](https://design.digital.go.jp/dads/foundations/layout/) | A consistent layout supports understanding across devices and within the browser's constraints. | Reuse the same sequence and image treatment in all four languages. Put screenshots on their own lines so they can shrink with the page. |

Sources checked on 2026-12-05. The descriptions above are paraphrases; the particular README arrangement is this project's design decision.

## GitHub's boundaries

[GitHub's markup documentation](https://github.com/github/markup#github-markup) explains that rendered HTML is sanitized, including the removal of inline styles and custom classes. A repository README therefore cannot reliably set its own font family, letter spacing, line height or exact text measure.

The implementation uses GitHub's native Markdown typography and supported HTML: a compact centered identity, a left-aligned body, a light/dark `picture`, and `details` sections. The design does not claim to impose the Digital Agency's numerical CSS settings on GitHub.

- One H1 identifies the product; H2 groups subjects; H3 distinguishes related features and specifications.
- Feature labels use restrained bold text. Inline code is reserved for commands, shortcuts, filenames and implementation identifiers.
- The three-row card-type table and keyboard shortcut table compare parallel information. Long security specifications use flowing text and lists instead of wide table cells.
- Standard paragraph and heading spacing provides the rhythm. Repeated horizontal rules, forced character spacing and blank-line padding are unnecessary.
- The main image follows the reader's color scheme. Separate light and dark image links remain available, and each scene has descriptive alternative text.
- The screenshots show fictional records and one shared US phone sample. They remain native app captures, with no text banners or invented interface elements added.

## Validation

Before publication, all four READMEs were rendered with GitHub's Markdown API and checked in Ego Lite with GitHub's styles at 1280 px and 390 px. The page stayed within the viewport with technical sections both closed and expanded. Light/dark image selection, alternative text and local file references were also checked.

The production app build and disposable screenshot-preview build passed on the publication base. A native phone-scene capture also confirmed that the capture workflow works without the separate, unpublished app changes. All 12 committed PNGs were checked against their dimensions and manifest hashes.

## Files

- [English](../README.md)
- [繁體中文](../README.zh-TW.md)
- [简体中文](../README.zh-CN.md)
- [日本語](../README.ja.md)
- [Screenshot method and provenance](screenshots/README.md)
