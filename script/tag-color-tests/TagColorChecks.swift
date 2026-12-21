import AppKit
import SwiftUI

@main
@MainActor
final class TagColorChecks: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TagColorChecks()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in await run() }
    }

    private func run() async {
        var count = 0
        var failures = 0
        func check(_ condition: Bool, _ name: String) {
            count += 1
            if !condition {
                failures += 1
                print("FAIL:", name)
            }
        }

        // 1. All 7 macOS Finder colors and localization
        check(TagColor.allCases == [.red, .orange, .yellow, .green, .blue, .purple, .gray], "Finder 7-color order")
        check(TagColor.red.nsColor == .systemRed, "native systemRed")
        check(TagColor.blue.nsColor == .systemBlue, "native systemBlue")
        check(TagColor.gray.nsColor == .systemGray, "native systemGray")
        for color in TagColor.allCases {
            check(!color.title.isEmpty && !color.title.hasPrefix("tag.color."), "localized title for \(color.rawValue)")
        }

        // 2. Zero `#` prefix in navigation displayTitle
        check(CardCategory.tag("Work").displayTitle == "Work", "displayTitle omits #")
        check(CardCategory.tag("工作").title == "工作", "title preserves tag name")

        // 3. Backward-compatible decoding of legacy Card JSON without `tagColors`
        var legacySource = Card.blank(category: .login)
        legacySource.title = "Legacy GitHub"
        legacySource.tags = ["Work", "Personal"]
        legacySource.tagColors = nil
        let encodedLegacy = try! VaultCrypto.encoder.encode(legacySource)
        let legacyJSONString = String(data: encodedLegacy, encoding: .utf8)!
        check(!legacyJSONString.contains("tagColors"), "nil tagColors omitted from legacy encoding")
        let decodedLegacy = try! VaultCrypto.decoder.decode(Card.self, from: encodedLegacy)
        check(decodedLegacy.tags == ["Work", "Personal"], "legacy tags preserved")
        check(decodedLegacy.tagColors == nil, "legacy tagColors decodes as nil")
        check(decodedLegacy.tagColor(for: "Work") == .gray, "legacy tag falls back to gray")

        // 4. Deduplication and 3-dot cap in resolvedTagColors
        var multiTagCard = Card.blank(category: .login)
        multiTagCard.title = "Multi Tag"
        multiTagCard.tags = ["A", "B", "C", "D", "E"]
        multiTagCard.tagColors = ["A": .red, "B": .red, "C": .blue, "D": .green, "E": .purple]
        check(multiTagCard.resolvedTagColors(limit: 3) == [.red, .blue, .green], "deduplicates repeated colors and caps at 3")

        // 5. Vault-wide palette conflict resolution (newest updatedAt wins) & stale key pruning
        let olderDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newerDate = Date(timeIntervalSince1970: 1_700_000_500)
        var cardOld = Card.blank(category: .login)
        cardOld.title = "Old"
        cardOld.tags = ["Work"]
        cardOld.tagColors = ["Work": .blue, "Orphan": .red]
        cardOld.updatedAt = olderDate

        var cardNew = Card.blank(category: .login)
        cardNew.title = "New"
        cardNew.tags = ["Work", "Travel"]
        cardNew.tagColors = ["Work": .purple, "Travel": .orange]
        cardNew.updatedAt = newerDate

        let palette = Card.tagColorPalette(from: [cardOld, cardNew])
        check(palette["Work"] == .purple, "newest updatedAt wins tag color conflict")
        check(palette["Travel"] == .orange, "preserves non-conflicting tag color")
        check(palette["Orphan"] == nil, "ignores stale orphan color keys")

        // 6. Synchronize tag colors across cards on override
        let synced = Card.synchronizeTagColors(in: [cardOld, cardNew], overrides: ["Work": .green])
        check(synced[0].tagColors?["Work"] == .green, "propagates recolor to other cards")
        check(synced[0].tagColors?["Orphan"] == nil, "prunes orphan keys during sync")
        check(synced[1].tagColors?["Work"] == .green && synced[1].tagColors?["Travel"] == .orange, "keeps untouched tags intact")

        // 7. Encrypted vault round-trip preserves tagColors
        let vaultKey = VaultKey()
        let sealed = try! VaultCrypto.seal([cardNew], with: vaultKey)
        let opened = try! VaultCrypto.open(sealed, with: vaultKey)
        check(opened.first?.tagColors == ["Work": .purple, "Travel": .orange], "VaultCrypto round-trip preserves tagColors")
        vaultKey.zeroize()

        // 8. CardEditorModel add / strip # / recolor / remove / isDirty behavior
        let editorModel = CardEditorModel(card: cardOld, isNew: false, allCards: [cardOld, cardNew])
        check(!editorModel.isDirty, "editor starts clean when inheriting palette")
        editorModel.setTagColor(.yellow, for: "Work")
        check(editorModel.isDirty, "recoloring tag marks editor dirty")
        check(editorModel.draft.tagColors?["Work"] == .yellow, "recolor updates draft")
        editorModel.addTag("#Urgent", color: .red)
        check(editorModel.draft.tags == ["Work", "Urgent"], "addTag strips leading #")
        check(editorModel.draft.tagColors?["Urgent"] == .red, "addTag stores chosen color")
        editorModel.removeTag("Urgent")
        check(editorModel.draft.tagColors?["Urgent"] == nil, "removeTag prunes color key")
        editorModel.setTagColor(.blue, for: "Work")
        check(!editorModel.isDirty, "reverting tag changes restores clean state")

        // 9. VaultStore upsert propagates tag recolor to sibling cards
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("underpleat-tag-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let suiteName = "local.underpleat.tag-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let env = VaultEnvironment(
            storageDirectory: tempDir,
            defaults: defaults
        )
        let store = VaultStore(environment: env)
        await store.setupAppPassword("fixture-only", confirm: "fixture-only")
        check(store.isOpen, "store opened cleanly")

        var c1 = Card.blank(category: .login)
        c1.title = "GitHub"
        c1.tags = ["Work"]
        c1.tagColors = ["Work": .blue]
        var c2 = Card.blank(category: .login)
        c2.title = "Figma"
        c2.tags = ["Work", "Design"]
        c2.tagColors = ["Work": .blue, "Design": .purple]

        check(store.upsert(c1), "upsert card 1")
        check(store.upsert(c2), "upsert card 2")
        var editedC1 = store.cards.first(where: { $0.id == c1.id })!
        editedC1.tagColors?["Work"] = .green
        check(store.upsert(editedC1), "upsert recolored card 1")
        let updatedC2 = store.cards.first(where: { $0.id == c2.id })!
        check(updatedC2.tagColors?["Work"] == .green, "VaultStore propagates Work recolor to sibling card")
        check(updatedC2.tagColors?["Design"] == .purple, "VaultStore preserves sibling other tag color")

        // 10. Offscreen UI smoke test (Sidebar, CardList, Detail, Editor)
        let window = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 960, height: 680),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.alphaValue = 0
        window.ignoresMouseEvents = true

        let sidebar = SidebarViewController()
        let list = CardListViewController()
        let split = NSView(frame: window.contentLayoutRect)
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 212, height: 680)
        list.view.frame = NSRect(x: 212, y: 0, width: 320, height: 680)
        split.addSubview(sidebar.view)
        split.addSubview(list.view)
        window.contentView = split

        let demoCards = store.cards
        let demoPalette = Card.tagColorPalette(from: demoCards)
        sidebar.update(cards: demoCards, selectedCategory: .tag("Work"))
        sidebar.setTargetCollapsed(true)
        sidebar.applyTransitionProgress(1)
        sidebar.setTargetCollapsed(false)
        sidebar.applyTransitionProgress(0)

        let pres = CardListPresentation.build(allCards: demoCards, category: .all, searchQuery: "", privacy: .visible)
        list.update(
            presentation: pres,
            selectedID: demoCards.first?.id,
            category: .tag("Work"),
            privacy: .visible,
            searchQuery: "",
            lockMode: .unlocked,
            tagColorPalette: demoPalette
        )
        split.layoutSubtreeIfNeeded()

        let editorHost = NSHostingController(rootView: CardEditorView(
            model: CardEditorModel(card: updatedC2, isNew: false, allCards: demoCards),
            allCards: demoCards,
            privacy: .visible,
            onSave: {},
            onCancel: {}
        ))
        editorHost.view.frame = NSRect(x: 0, y: 0, width: 560, height: 680)
        window.contentViewController = editorHost
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(80))
        window.contentView?.layoutSubtreeIfNeeded()
        check(editorHost.view.bounds.width > 0, "editor view renders cleanly with color tag UI")

        if failures == 0 {
            print("PASS \(count) tag color checks")
            exit(0)
        } else {
            print("FAIL \(failures) of \(count) tag color checks")
            exit(1)
        }
    }
}
