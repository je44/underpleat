import AppKit
import SwiftUI

@main
@MainActor
final class SubscriptionBillingChecks: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = SubscriptionBillingChecks()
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

        // 1. Legacy "ai" Codable backward compatibility (both template="ai" and legacy kind="ai" without template)
        let legacyWithTemplateJSON = """
        {
          "id": "11111111-1111-4111-8111-111111111111",
          "kind": "ai",
          "title": "Legacy Claude",
          "symbolName": "sparkles",
          "fields": [],
          "linkedIdentityIDs": [],
          "note": "",
          "favorite": false,
          "createdAt": "2026-12-01T00:00:00Z",
          "updatedAt": "2026-12-01T00:00:00Z",
          "sortIndex": 0,
          "provider": { "preset": { "_0": "claude" } },
          "template": "ai"
        }
        """
        if let decoded = try? VaultCrypto.decoder.decode(Card.self, from: Data(legacyWithTemplateJSON.utf8)) {
            check(decoded.itemCategory == .subscription, "legacy template 'ai' decodes to .subscription")
            check(decoded.subscriptionBilling == nil, "legacy card has nil subscriptionBilling")
            check(decoded.expiryKind == .subscription, "legacy card maps expiryKind to .subscription")
            check(CardIconResolver.resolve(for: decoded).assetName == "brand_claude", "legacy claude brand icon preserved")
        } else {
            check(false, "decode legacy template 'ai' card")
        }

        let legacyKindOnlyJSON = """
        {
          "id": "22222222-2222-4222-8222-222222222222",
          "kind": "ai",
          "title": "Old AI",
          "symbolName": "sparkles",
          "fields": [],
          "linkedIdentityIDs": [],
          "note": "",
          "favorite": false,
          "createdAt": "2026-12-01T00:00:00Z",
          "updatedAt": "2026-12-01T00:00:00Z",
          "sortIndex": 1
        }
        """
        if let decoded = try? VaultCrypto.decoder.decode(Card.self, from: Data(legacyKindOnlyJSON.utf8)) {
            check(decoded.itemCategory == .subscription, "legacy kind-only 'ai' resolves to .subscription")
            let fallbackIcon = CardIconResolver.resolve(for: decoded)
            check(fallbackIcon.assetName == "cat_subscription", "fallback category icon is cat_subscription")
            check(CardIconResolver.image(named: fallbackIcon.assetName) != nil, "cat_subscription asset loads non-nil NSImage")
        } else {
            check(false, "decode legacy kind-only 'ai' card")
        }

        // 2. Round-trip encoding/decoding of SubscriptionBilling + exact Decimal precision
        let baseDate = PhoneExpiry.parseDateInput("2026-12-17")!
        var netflix = Card.blank(category: .subscription)
        netflix.title = "Netflix"
        netflix.provider = .preset("netflix")
        netflix.createdAt = baseDate
        netflix.updatedAt = baseDate
        netflix.subscriptionBilling = SubscriptionBilling(cycle: .monthly, currencyCode: "TWD", amount: Decimal(390))
        netflix.subscriptionExpiry = PhoneExpiry(
            PhoneRenewalCycle.months(3).nextDate(from: baseDate),
            cycle: .months(3)
        )
        if let encoded = try? VaultCrypto.encoder.encode(netflix),
           let decoded = try? VaultCrypto.decoder.decode(Card.self, from: encoded) {
            check(decoded == netflix, "SubscriptionBilling round-trips identically through VaultCrypto codec")
            check(decoded.subscriptionBilling == netflix.subscriptionBilling, "SubscriptionBilling struct preserved")
            check(decoded.subscriptionExpiry == netflix.subscriptionExpiry, "SubscriptionExpiry preserved")
            check(decoded.subscriptionBilling?.amount == Decimal(390), "Decimal amount preserved")
            check(CardIconResolver.resolve(for: decoded).assetName == "brand_netflix", "Netflix preset resolves brand_netflix")
        } else {
            check(false, "round-trip subscription card")
        }

        // 3. Exact Decimal cycle conversions & input sanitization
        check(SubscriptionCycle.monthly.equivalent(of: Decimal(20), as: .quarterly) == Decimal(60), "monthly -> quarterly")
        check(SubscriptionCycle.monthly.equivalent(of: Decimal(20), as: .yearly) == Decimal(240), "monthly -> yearly")
        check(SubscriptionCycle.quarterly.equivalent(of: Decimal(90), as: .monthly) == Decimal(30), "quarterly -> monthly")
        check(SubscriptionCycle.quarterly.equivalent(of: Decimal(90), as: .yearly) == Decimal(360), "quarterly -> yearly")
        check(SubscriptionCycle.yearly.equivalent(of: Decimal(120), as: .monthly) == Decimal(10), "yearly -> monthly")
        check(SubscriptionCycle.yearly.equivalent(of: Decimal(120), as: .quarterly) == Decimal(30), "yearly -> quarterly")

        check(SubscriptionBilling.sanitizeAmountInput("１９．９９") == "19.99", "full-width digits & dot sanitized")
        check(SubscriptionBilling.sanitizeAmountInput("12.3456") == "12.34", "clamps to 2 decimal places")
        check(SubscriptionBilling.parseAmount("１９．９９") == Decimal(string: "19.99"), "parses full-width decimal")
        check(SubscriptionBilling.parseAmount("0") == nil, "zero rejected")
        check(SubscriptionBilling.parseAmount("0.00") == nil, "zero decimals rejected")
        check(SubscriptionBilling.parseAmount("") == nil, "empty rejected")
        check(SubscriptionBilling.parseAmount("abc") == nil, "non-numeric rejected")

        check(SubscriptionCurrency.resolve("USD").format(Decimal(20)) == "US$20", "USD whole formatting")
        check(SubscriptionCurrency.resolve("USD").format(Decimal(string: "19.99")!) == "US$19.99", "USD fractional formatting")
        check(SubscriptionCurrency.resolve("JPY").format(Decimal(1500)) == "JP¥1,500", "JPY thousands separator formatting")
        check(SubscriptionCurrency.resolve("JPY").format(Decimal(10000) / Decimal(12)) == "JP¥833", "JPY zero-decimal equivalent formatting")
        check(SubscriptionCurrency.resolve("KRW").format(Decimal(14900)) == "₩14,900", "KRW zero-decimal formatting")
        check(SubscriptionCurrency.resolve("CHF").format(Decimal(string: "12.5")!) == "CHF 12.50", "CHF letter-prefix spacing")

        // 3b. Full global currency catalog, flag assets, and multilingual search ranking
        let allCurrencies = SubscriptionCurrency.supported
        check(allCurrencies.count >= 150, "global currency catalog loads 150+ ISO currencies (\(allCurrencies.count))")
        check(allCurrencies.first?.code == "USD", "USD ranked first in default global list")
        let missingFlagCurrencies = allCurrencies.filter { cur in
            guard let regionID = cur.regionID else { return false }
            return CardIconResolver.image(named: CardIconResolver.regionFlagAsset(for: regionID)) == nil
        }
        check(missingFlagCurrencies.isEmpty, "every currency regionID maps to a valid flag asset")
        check(CardIconResolver.image(named: "flag_eu") != nil, "flag_eu asset loads for EUR")

        let searchCases: [(String, String)] = [
            ("USD", "USD"),
            ("try", "TRY"),
            ("EUR", "EUR"),
            ("NGN", "NGN"),
            ("ARS", "ARS"),
            ("€", "EUR"),
            ("₺", "TRY"),
            ("NT$", "TWD"),
            ("₩", "KRW"),
            ("美金", "USD"),
            ("台幣", "TWD"),
            ("港幣", "HKD"),
            ("土耳其", "TRY"),
            ("日本", "JPY"),
            ("歐元", "EUR"),
            ("Argentina", "ARS"),
            ("Nigeria", "NGN"),
            ("巴西", "BRL")
        ]
        for (query, expectedCode) in searchCases {
            check(SubscriptionCurrency.search(query).first?.code == expectedCode, "currency search '\(query)' -> \(expectedCode)")
        }
        check(SubscriptionCurrency.search("zzzzzz-nonexistent").isEmpty, "nonsense currency search returns empty")

        // 4. Multi-currency bill aggregation + zero-drift 3 x $100/yr = exact $25/mo
        func makeSub(title: String, cycle: SubscriptionCycle, currency: String, amount: Decimal?, dueDays: Int?) -> Card {
            var card = Card.blank(category: .subscription)
            card.title = title
            if let amount {
                card.subscriptionBilling = SubscriptionBilling(cycle: cycle, currencyCode: currency, amount: amount)
            }
            if let dueDays {
                let dueDate = PhoneExpiry.calendar.date(byAdding: .day, value: dueDays, to: baseDate)!
                card.subscriptionExpiry = PhoneExpiry(dueDate, cycle: cycle.renewalCycle)
            }
            return card
        }

        let loginCard = Card.blank(category: .login)
        let subs: [Card] = [
            loginCard,
            makeSub(title: "Yearly A", cycle: .yearly, currency: "USD", amount: Decimal(100), dueDays: -2),
            makeSub(title: "Yearly B", cycle: .yearly, currency: "USD", amount: Decimal(100), dueDays: 0),
            makeSub(title: "Yearly C", cycle: .yearly, currency: "USD", amount: Decimal(100), dueDays: 2),
            makeSub(title: "Quarterly Q", cycle: .quarterly, currency: "TWD", amount: Decimal(900), dueDays: 18),
            makeSub(title: "Monthly M", cycle: .monthly, currency: "TWD", amount: Decimal(300), dueDays: nil),
            makeSub(title: "Free Tier", cycle: .monthly, currency: "USD", amount: nil, dueDays: 5)
        ]

        let summary = SubscriptionBillSummary.build(from: subs, at: baseDate)
        check(summary.totalSubscriptionCount == 6, "excludes non-subscription cards")
        check(summary.pricedCount == 5, "counts priced subscriptions")
        check(summary.unpricedCards.count == 1 && summary.unpricedCards[0].title == "Free Tier", "captures unpriced cards")
        check(summary.currencyGroups.count == 2, "separates USD and TWD without mixing")

        if let usdGroup = summary.currencyGroups.first(where: { $0.currencyCode == "USD" }) {
            check(usdGroup.yearlyTotal == Decimal(300), "USD yearly exact 300")
            check(usdGroup.total(for: .quarterly) == Decimal(75), "USD quarterly exact 75")
            check(usdGroup.total(for: .monthly) == Decimal(25), "USD monthly exact 25 (zero division drift)")
            let shareSum = usdGroup.items.reduce(0.0) { $0 + usdGroup.share(of: $1) }
            check(abs(shareSum - 1.0) < 0.0001, "USD shares sum to 1.0")
        } else {
            check(false, "USD group present")
        }

        if let twdGroup = summary.currencyGroups.first(where: { $0.currencyCode == "TWD" }) {
            // Quarterly 900 -> 3600/yr + Monthly 300 -> 3600/yr = 7200/yr -> 1800/qtr -> 600/mo
            check(twdGroup.yearlyTotal == Decimal(7200), "TWD mixed quarterly+monthly yearly 7200")
            check(twdGroup.total(for: .quarterly) == Decimal(1800), "TWD quarterly 1800")
            check(twdGroup.total(for: .monthly) == Decimal(600), "TWD monthly 600")
            check(twdGroup.cycleCounts[.quarterly] == 1 && twdGroup.cycleCounts[.monthly] == 1, "cycle counts tracked")
        } else {
            check(false, "TWD group present")
        }

        check(summary.upcomingRenewals.count == 5, "all scheduled renewals collected")
        check(summary.upcomingRenewals.map(\.card.title) == ["Yearly A", "Yearly B", "Yearly C", "Free Tier", "Quarterly Q"],
              "renewals sorted chronologically from overdue to furthest")
        check(summary.overdueOrSoonCount == 3, "overdue + today + 2d count == 3")

        // 5. Quarterly renewal cycle date calculation
        let nextQ = PhoneExpiry(PhoneRenewalCycle.months(3).nextDate(from: baseDate), cycle: .months(3))
        check(nextQ.isoString == "2027-03-17", "quarterly renewal advances 3 calendar months (2026-12-17 -> 2027-03-17)")
        check(PhoneRenewalCycle.months(3).shortTitle != "expiry.quarterly", "quarterly shortTitle localized")

        // 6. CardEditorModel allows fee-only subscription without required password + Kubai receipt icon loads
        let draftCard = Card.blank(category: .subscription)
        let editor = CardEditorModel(card: draftCard, isNew: true)
        editor.setTitle("Spotify")
        editor.setSubscriptionBilling(SubscriptionBilling(cycle: .quarterly, currencyCode: "USD", amount: Decimal(string: "32.97")!))
        check(editor.isDirty, "setting subscriptionBilling marks editor dirty")
        check(editor.canSave, "subscription card saves with title + fee even without password")
        let saved = editor.saveDraft()
        check(saved?.subscriptionBilling?.cycle == .quarterly, "saved draft keeps quarterly cycle")
        check(saved?.subscriptionBilling?.formattedCharge == "US$32.97", "saved draft keeps formatted charge")
        if let saved {
            let summaryVisible = saved.listSummary(privacy: .visible)
            check(summaryVisible?.contains("US$32.97") == true, "listSummary displays fee when visible")
        }
        check(KubaiLineIcon.receipt.image(size: 16).size == NSSize(width: 16, height: 16), "KubaiLineIcon.receipt renders")
        check(KubaiIconLibrary.shared.icon(named: "receipt") != nil, "KubaiSidebarIcons contains animated receipt duotone icon")

        // 6b. Linked email credential inheritance, inline selection, email auto-match nudge & detail source resolution
        var googleEmail = Card.blank(category: .email)
        googleEmail.title = "Google"
        googleEmail.provider = .preset("gmail")
        if var fields = googleEmail.sections?[0].fields, fields.count >= 2 {
            fields[0].value = "alex@gmail.com"
            fields[1].value = "google-master-secret"
            googleEmail.sections?[0].fields = fields
            googleEmail.fields = fields
        }

        var icloudEmail = Card.blank(category: .email)
        icloudEmail.title = "iCloud"
        icloudEmail.provider = .preset("icloud")
        if var fields = icloudEmail.sections?[0].fields, fields.count >= 2 {
            fields[0].value = "alex@icloud.com"
            fields[1].value = "icloud-secret"
            icloudEmail.sections?[0].fields = fields
            icloudEmail.fields = fields
        }

        let identityPool = [googleEmail, icloudEmail]
        let geminiDraft = Card.blank(category: .subscription)
        let geminiEditor = CardEditorModel(card: geminiDraft, isNew: true, allCards: identityPool)
        geminiEditor.setTitle("Gemini Advanced")
        let subEmailFieldID = geminiEditor.primaryFields[0].id
        let subPasswordFieldID = geminiEditor.primaryFields[1].id

        check(geminiEditor.linkableEmailCards(in: identityPool).count == 2, "lists both linkable email cards")
        check(!geminiEditor.isFieldFollowingLinkedEmailPassword(subPasswordFieldID), "unlinked password does not follow linked email")
        check(geminiEditor.matchingUnlinkedEmailCard(in: identityPool) == nil, "empty email produces no match suggestion")

        // Typing a matching email triggers the one-click link suggestion (case-insensitive)
        geminiEditor.setFieldValue("ALEX@GMAIL.COM", fieldID: subEmailFieldID)
        check(geminiEditor.matchingUnlinkedEmailCard(in: identityPool)?.id == googleEmail.id, "typed matching email suggests Google card")

        // Linking locks account email and enables linked-email password inheritance
        geminiEditor.selectLinkedEmail(googleEmail.id, allCards: identityPool)
        check(geminiEditor.isFieldLockedByLinkedEmail(subEmailFieldID), "linking email locks primary email field")
        check(geminiEditor.isFieldFollowingLinkedEmailPassword(subPasswordFieldID), "linking email activates inherited password state")
        check(geminiEditor.primaryFields[0].value == "alex@gmail.com", "linking email fills canonical email address")
        check(geminiEditor.matchingUnlinkedEmailCard(in: identityPool) == nil, "linked email suppresses match suggestion")
        check(geminiEditor.canSave, "linked subscription saves cleanly without separate password")

        // Switching linked email replaces previous email source cleanly
        geminiEditor.selectLinkedEmail(icloudEmail.id, allCards: identityPool)
        check(geminiEditor.linkedEmailSourceID == icloudEmail.id, "switching linked email updates source ID")
        check(geminiEditor.draft.linkedIdentityIDs == [icloudEmail.id], "switching inline replaces previous email link without duplicates")
        check(geminiEditor.primaryFields[0].value == "alex@icloud.com", "switching inline updates locked email address")

        // Unlinking restores manual email and exits inherited password state
        geminiEditor.selectLinkedEmail(nil, allCards: identityPool)
        check(geminiEditor.linkedEmailSourceID == nil, "unlinking clears linkedEmailSourceID")
        check(!geminiEditor.isFieldFollowingLinkedEmailPassword(subPasswordFieldID), "unlinking exits inherited password state")
        check(geminiEditor.primaryFields[0].value == "ALEX@GMAIL.COM", "unlinking restores manual email typed before link")

        // Re-link Google, save without separate password, and verify detail credential source resolution
        geminiEditor.selectLinkedEmail(googleEmail.id, allCards: identityPool)
        if let savedGemini = geminiEditor.saveDraft() {
            let lookup = Dictionary(uniqueKeysWithValues: [googleEmail, icloudEmail, savedGemini].map { ($0.id, $0) })
            check(savedGemini.primaryPasswordField == nil, "saved linked subscription stores no duplicate password")
            check(savedGemini.credentialSourceEmailCard(in: lookup)?.id == googleEmail.id, "detail view resolves Google as live password source")
            check(googleEmail.primaryPasswordField?.value == "google-master-secret", "source email exposes live password field")

            // Conflicting manual email must NOT inherit Google's password
            var mismatched = savedGemini
            mismatched.sections?[0].fields[0].value = "other@company.com"
            mismatched.fields = mismatched.sections?.flatMap(\.fields) ?? []
            check(mismatched.credentialSourceEmailCard(in: lookup) == nil, "conflicting manual email does not inherit linked email password")
        } else {
            check(false, "save linked Gemini subscription draft")
        }

        // 7. Offscreen SwiftUI rendering sanity check + optional preview capture (Dashboard, Detail, Editor)
        let window = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 640, height: 1120),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.alphaValue = 1
        window.ignoresMouseEvents = true

        let noopActions = WorkspaceRightActions(
            onEdit: { _ in },
            onToggleFavorite: { _ in },
            onDelete: { _ in },
            onCopyField: { _, _ in false },
            onToggleReveal: { _ in },
            onSelectTag: { _ in },
            onSaveEditor: {},
            onCancelEditor: {},
            onClearClipboard: {},
            onRetrySave: {},
            onSelectCard: { _ in },
            onDeselectCard: {},
            onCreateSubscription: {},
            onVerifyAppPassword: { _ in false }
        )

        func makePreviewCard(
            title: String,
            provider: String,
            email: String,
            cycle: SubscriptionCycle,
            currency: String,
            amount: Decimal?,
            dueDays: Int?
        ) -> Card {
            var card = Card.blank(category: .subscription)
            card.title = title
            card.provider = .preset(provider)
            if var fields = card.sections?[0].fields, !fields.isEmpty {
                fields[0].value = email
                card.sections?[0].fields = fields
                card.fields = fields
            }
            if let amount {
                card.subscriptionBilling = SubscriptionBilling(cycle: cycle, currencyCode: currency, amount: amount)
            }
            if let dueDays {
                let dueDate = PhoneExpiry.calendar.date(byAdding: .day, value: dueDays, to: .now)!
                card.subscriptionExpiry = PhoneExpiry(dueDate, cycle: cycle.renewalCycle)
            }
            return card
        }

        let previewCards: [Card] = [
            makePreviewCard(title: "Claude Pro", provider: "claude", email: "alex@example.com", cycle: .monthly, currency: "USD", amount: Decimal(20), dueDays: 2),
            makePreviewCard(title: "ChatGPT Plus", provider: "chatgpt", email: "alex@example.com", cycle: .monthly, currency: "USD", amount: Decimal(20), dueDays: 14),
            makePreviewCard(title: "Cursor Pro", provider: "cursor", email: "alex@example.com", cycle: .yearly, currency: "USD", amount: Decimal(192), dueDays: 45),
            makePreviewCard(title: "Raycast Pro", provider: "raycast", email: "alex@example.com", cycle: .quarterly, currency: "USD", amount: Decimal(24), dueDays: -1),
            makePreviewCard(title: "Netflix", provider: "netflix", email: "alex@example.com", cycle: .monthly, currency: "TWD", amount: Decimal(390), dueDays: 9),
            makePreviewCard(title: "Spotify", provider: "spotify", email: "alex@example.com", cycle: .monthly, currency: "TWD", amount: Decimal(149), dueDays: 21),
            makePreviewCard(title: "Perplexity", provider: "perplexity", email: "alex@example.com", cycle: .monthly, currency: "USD", amount: nil, dueDays: nil)
        ]

        let state = WorkspaceRightState()
        state.selectedCategory = .template(.subscription)
        state.allCards = previewCards
        state.cardsByID = Dictionary(uniqueKeysWithValues: previewCards.map { ($0.id, $0) })

        let previewDir = ProcessInfo.processInfo.environment["SUBSCRIPTION_PREVIEW_DIR"]
        func capture(_ filename: String, dark: Bool) async {
            guard let previewDir else { return }
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.appearance = appearance
            window.backgroundColor = dark ? hexColor(0x1C1C1E) : hexColor(0xFFFFFF)
            try? await Task.sleep(for: .milliseconds(160))
            window.contentView?.layoutSubtreeIfNeeded()
            guard let contentView = window.contentView else { return }
            let bounds = contentView.bounds
            guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            contentView.cacheDisplay(in: bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                let url = URL(fileURLWithPath: previewDir).appendingPathComponent(filename)
                try? FileManager.default.createDirectory(at: URL(fileURLWithPath: previewDir), withIntermediateDirectories: true)
                try? data.write(to: url)
            }
        }

        let host = NSHostingController(rootView: WorkspaceRightPaneView(state: state, actions: noopActions).background(VaultColor.swDetailBg))
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
        window.contentViewController = host
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(160))
        window.contentView?.layoutSubtreeIfNeeded()
        check(window.contentView!.bounds.width > 0, "Visual Bill dashboard rendered")
        await capture("bill-light.png", dark: false)
        await capture("bill-dark.png", dark: true)

        state.selectedCard = previewCards[0]
        try? await Task.sleep(for: .milliseconds(120))
        window.contentView?.layoutSubtreeIfNeeded()
        check(state.selectedCard?.itemCategory == .subscription, "Subscription detail view rendered")
        await capture("detail-light.png", dark: false)

        state.editorModel = CardEditorModel(card: previewCards[3], isNew: false, allCards: previewCards)
        try? await Task.sleep(for: .milliseconds(120))
        window.contentView?.layoutSubtreeIfNeeded()
        check(state.editorModel?.draft.subscriptionBilling?.cycle == .quarterly, "Subscription editor view rendered")
        await capture("editor-light.png", dark: false)

        // Render linked-email subscription editor & detail flows in Light and Dark mode
        var geminiPreview = Card.blank(category: .subscription)
        geminiPreview.title = "Gemini Advanced"
        geminiPreview.provider = .preset("gemini")
        geminiPreview.subscriptionBilling = SubscriptionBilling(cycle: .monthly, currencyCode: "USD", amount: Decimal(20))
        geminiPreview.linkedIdentityIDs = [googleEmail.id]
        if var fields = geminiPreview.sections?[0].fields, !fields.isEmpty {
            fields[0].value = "alex@gmail.com"
            geminiPreview.sections?[0].fields = fields
            geminiPreview.fields = fields
        }

        let linkedPreviewCards = [googleEmail, icloudEmail, geminiPreview]
        state.allCards = linkedPreviewCards
        state.cardsByID = Dictionary(uniqueKeysWithValues: linkedPreviewCards.map { ($0.id, $0) })

        // Unlinked editor with typed matching email nudge + optional password placeholder
        var unlinkedGemini = Card.blank(category: .subscription)
        unlinkedGemini.title = "Gemini Advanced"
        unlinkedGemini.provider = .preset("gemini")
        if var fields = unlinkedGemini.sections?[0].fields, !fields.isEmpty {
            fields[0].value = "alex@gmail.com"
            unlinkedGemini.sections?[0].fields = fields
            unlinkedGemini.fields = fields
        }
        state.selectedCard = nil
        state.editorModel = CardEditorModel(card: unlinkedGemini, isNew: true, allCards: linkedPreviewCards)
        try? await Task.sleep(for: .milliseconds(140))
        window.contentView?.layoutSubtreeIfNeeded()
        await capture("editor-unlinked-nudge-light.png", dark: false)
        await capture("editor-unlinked-nudge-dark.png", dark: true)

        // Linked editor with locked Google email + collapsed inherited password bar
        state.editorModel = CardEditorModel(card: geminiPreview, isNew: false, allCards: linkedPreviewCards)
        try? await Task.sleep(for: .milliseconds(140))
        window.contentView?.layoutSubtreeIfNeeded()
        await capture("editor-linked-light.png", dark: false)
        await capture("editor-linked-dark.png", dark: true)

        // Detail view with live inherited password row + clickable linked email card
        state.editorModel = nil
        state.selectedCard = geminiPreview
        try? await Task.sleep(for: .milliseconds(140))
        window.contentView?.layoutSubtreeIfNeeded()
        await capture("detail-linked-light.png", dark: false)
        await capture("detail-linked-dark.png", dark: true)

        // 7b. Exact geometry parity: CardDetailView with own password vs inherited password (short & long source titles)
        var ownPasswordGemini = geminiPreview
        ownPasswordGemini.id = UUID()
        if var fields = ownPasswordGemini.sections?[0].fields, fields.count >= 2 {
            fields[1].value = "standalone-secret-123"
            ownPasswordGemini.sections?[0].fields = fields
            ownPasswordGemini.fields = fields
        }

        var longTitleEmail = googleEmail
        longTitleEmail.id = UUID()
        longTitleEmail.title = "My Corporate Google Workspace Primary Enterprise Account"
        var longLinkedGemini = geminiPreview
        longLinkedGemini.id = UUID()
        longLinkedGemini.linkedIdentityIDs = [longTitleEmail.id]

        let ownCardLookup = Dictionary(uniqueKeysWithValues: [googleEmail, ownPasswordGemini].map { ($0.id, $0) })
        let inheritedCardLookup = Dictionary(uniqueKeysWithValues: [googleEmail, geminiPreview].map { ($0.id, $0) })
        let longCardLookup = Dictionary(uniqueKeysWithValues: [longTitleEmail, longLinkedGemini].map { ($0.id, $0) })

        func measureDetailDocumentSize(card: Card, lookup: [UUID: Card], privacy: VaultPrivacy) -> CGSize {
            let content = CardDetailView(
                card: card,
                allCards: Array(lookup.values),
                cardsByID: lookup,
                selectedCategory: .all,
                privacy: privacy,
                maskAllFields: false,
                maskStyle: .native,
                isCompact: false,
                hasAppPassword: false,
                revealedFieldID: nil,
                actions: noopActions
            )
            let h = NSHostingController(rootView: content)
            h.view.frame = NSRect(x: 0, y: 0, width: 640, height: 1120)
            h.view.layoutSubtreeIfNeeded()
            if let scroll = h.view.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
               let doc = scroll.documentView {
                return doc.fittingSize
            }
            return h.view.fittingSize
        }

        let ownSizeMasked = measureDetailDocumentSize(card: ownPasswordGemini, lookup: ownCardLookup, privacy: .masked)
        let inheritedSizeMasked = measureDetailDocumentSize(card: geminiPreview, lookup: inheritedCardLookup, privacy: .masked)
        let longInheritedSizeMasked = measureDetailDocumentSize(card: longLinkedGemini, lookup: longCardLookup, privacy: .masked)
        let ownSizeVisible = measureDetailDocumentSize(card: ownPasswordGemini, lookup: ownCardLookup, privacy: .visible)
        let inheritedSizeVisible = measureDetailDocumentSize(card: geminiPreview, lookup: inheritedCardLookup, privacy: .visible)

        check(
            abs(ownSizeMasked.height - inheritedSizeMasked.height) < 0.01,
            "Detail view height matches between own password (\(ownSizeMasked.height)) and inherited password (\(inheritedSizeMasked.height)) in masked mode"
        )
        check(
            abs(ownSizeMasked.height - longInheritedSizeMasked.height) < 0.01,
            "Detail view height matches even with long linked email title (\(longInheritedSizeMasked.height) vs \(ownSizeMasked.height))"
        )
        check(
            abs(ownSizeVisible.height - inheritedSizeVisible.height) < 0.01,
            "Detail view height matches between own password (\(ownSizeVisible.height)) and inherited password (\(inheritedSizeVisible.height)) in visible mode"
        )

        // Capture own-password detail view for direct visual A/B comparison with detail-linked-light.png
        state.allCards = [googleEmail, ownPasswordGemini]
        state.cardsByID = ownCardLookup
        state.selectedCard = ownPasswordGemini
        try? await Task.sleep(for: .milliseconds(140))
        window.contentView?.layoutSubtreeIfNeeded()
        await capture("detail-own-password-light.png", dark: false)

        // Render SearchableCurrencyMenuContent panel directly for Light & Dark visual inspection
        let popoverHost = NSHostingController(
            rootView: SearchableCurrencyMenuContent(
                selection: .constant("USD"),
                height: 321,
                onDismiss: {}
            )
            .frame(width: 304)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5))
            .padding(16)
            .background(VaultColor.swDetailBg)
        )
        popoverHost.sizingOptions = []
        window.setContentSize(NSSize(width: 336, height: 353))
        popoverHost.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
        window.contentViewController = popoverHost
        await capture("currency-popover-light.png", dark: false)
        await capture("currency-popover-dark.png", dark: true)

        print("SubscriptionBillingChecks: \(count) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
