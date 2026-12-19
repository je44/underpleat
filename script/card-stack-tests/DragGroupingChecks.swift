// Appended to the real controller only in the isolated, synthetic-data test build.
@MainActor
func runDragGroupingChecks() -> [String: Any] {
    var failures: [String] = []
    var checks = 0
    func expect(_ condition: Bool, _ label: String) {
        checks += 1
        if !condition { failures.append(label) }
    }
    func card(_ category: ItemCategory, _ identity: String?) -> Card {
        var card = Card.blank(category: category)
        card.title = "Synthetic \(category.rawValue) \(identity ?? "missing")"
        if category == .phone { card.phoneRegionID = identity }
        else { card.provider = identity.map { .preset($0) } }
        return card
    }
    func websiteCard(_ category: ItemCategory, _ urls: [String]) -> Card {
        var result = card(category, nil)
        result.sections?[0].fields += urls.map { CardField(kind: .url, value: $0) }
        result.fields = result.allFields
        return result
    }
    typealias Rejection = CardDragGrouping.Rejection
    var custom = card(.email, nil)
    custom.provider = .custom("Gmail")
    var otherCustom = custom
    otherCustom.id = UUID()
    let cases: [(Card, Card, Rejection?)] = [
        (card(.phone, "TW"), card(.phone, "TW"), nil),
        (card(.phone, "TW"), card(.phone, "CN"), .differentPhoneRegion),
        (card(.phone, "US"), card(.phone, "CA"), .differentPhoneRegion),
        (card(.phone, nil), card(.phone, nil), .missingPhoneRegion),
        (card(.phone, "invalid"), card(.phone, "TW"), .missingPhoneRegion),
        (card(.email, "gmail"), card(.email, "gmail"), nil),
        (card(.email, "gmail"), card(.email, "outlook"), .differentProvider),
        (card(.email, "outlook"), card(.email, "hotmail"), .differentProvider),
        (card(.email, nil), card(.email, nil), .missingProvider),
        (custom, card(.email, "gmail"), .missingProvider),
        (custom, otherCustom, .missingProvider),
        (card(.email, "unknown"), card(.email, "unknown"), .missingProvider),
        (card(.subscription, "chatgpt"), card(.subscription, "chatgpt"), nil),
        (card(.subscription, "chatgpt"), card(.subscription, "claude"), .differentProvider),
        (card(.subscription, nil), card(.subscription, "chatgpt"), .missingProvider),
        (card(.email, "gmail"), card(.subscription, "chatgpt"), .differentCategory),
        (card(.note, nil), card(.note, nil), nil),
        (card(.social, "x"), card(.social, "instagram"), .differentProvider),
        (card(.social, "x"), card(.social, "x"), nil),
        (card(.social, nil), card(.social, nil), .missingProvider),
        (card(.social, "gmail"), card(.social, "gmail"), .missingProvider),
        (websiteCard(.login, ["https://accounts.example.test/a"]), websiteCard(.login, ["accounts.example.test/b"]), nil),
        (websiteCard(.login, ["https://first.example.test"]), websiteCard(.login, ["https://second.example.test"]), .differentServiceWebsite),
        (websiteCard(.login, []), websiteCard(.login, []), .missingServiceWebsite),
        (websiteCard(.login, ["https://example.test:443/a"]), websiteCard(.login, ["http://EXAMPLE.test.:80/b"]), nil),
        (websiteCard(.login, ["https://example.test:8443"]), websiteCard(.login, ["https://example.test"]), .differentServiceWebsite),
        (websiteCard(.login, ["https://example.test:8443/a"]), websiteCard(.login, ["https://example.test:8443/b"]), nil),
        (websiteCard(.login, ["https://www.example.test"]), websiteCard(.login, ["https://example.test"]), .differentServiceWebsite),
        (websiteCard(.login, ["https://example.test", "https://other.test"]), websiteCard(.login, ["https://example.test"]), .missingServiceWebsite),
        (websiteCard(.login, ["https://example.test/a", "https://example.test/b"]), websiteCard(.login, ["https://example.test"]), nil),
        (websiteCard(.login, ["mailto:user@example.test"]), websiteCard(.login, ["https://example.test"]), .missingServiceWebsite),
        (websiteCard(.login, ["https://user@example.test"]), websiteCard(.login, ["https://example.test"]), .missingServiceWebsite),
        (websiteCard(.login, ["not a website"]), websiteCard(.login, ["https://example.test"]), .missingServiceWebsite),
        (websiteCard(.login, ["https://example.test:70000"]), websiteCard(.login, ["https://example.test"]), .missingServiceWebsite),
        (websiteCard(.license, ["https://vendor.example.test/download"]), websiteCard(.license, ["https://vendor.example.test/licenses"]), nil),
        (websiteCard(.license, ["https://vendor-a.test"]), websiteCard(.license, ["https://vendor-b.test"]), .differentServiceWebsite),
        (websiteCard(.license, []), websiteCard(.license, []), .missingServiceWebsite),
        (card(.card, nil), card(.card, nil), .unsupportedCategory),
        (card(.identity, nil), card(.identity, nil), .unsupportedCategory),
        (card(.wifi, nil), card(.wifi, nil), nil),
        (card(.password, nil), card(.password, nil), nil)
    ]
    expect(Set(cases.flatMap { [$0.0.itemCategory, $0.1.itemCategory] }) == Set(ItemCategory.allCases), "all eleven card categories audited")
    let controller = CardListViewController()
    for (index, test) in cases.enumerated() {
        let (source, target, expected) = test
        expect(CardDragGrouping.rejection(for: source, target: target) == expected, "policy case \(index)")
        expect(CardDragGrouping.rejection(for: target, target: source) == expected, "symmetric policy case \(index)")
        expect(CardDragGrouping.isValidGroup([source, target]) == (expected == nil), "group validity case \(index)")
        // Exercise real dimming, magnetic acceptance, and drop dispatch for same-category peers.
        if source.itemCategory == target.itemCategory {
            let result = controller.checkDragGrouping(source: source, target: target, expected: expected)
            checks += result.checks
            failures += result.failures.map { "native case \(index): " + $0 }
        }
    }
    let stackCases = [cases[0], cases[1], cases[5], cases[6], cases[12], cases[13], cases[17], cases[18], cases[21], cases[22], cases[34], cases[35]]
    for (index, test) in stackCases.enumerated() {
        var peer = test.1
        peer.id = UUID()
        let result = controller.checkDragGrouping(source: test.0, target: test.1, targetPeer: peer, expected: test.2)
        checks += result.checks
        failures += result.failures.map { "stack target \(index): " + $0 }
    }

    var gmail = card(.email, "gmail")
    var outlook = card(.email, "outlook")
    gmail.manualGroupID = UUID()
    outlook.manualGroupID = gmail.manualGroupID
    let mixed = CardListPresentation.build(allCards: [gmail, outlook], category: .all, searchQuery: "", privacy: .masked)
    expect(mixed.stacks.isEmpty && mixed.singles.count == 2, "legacy mixed group remains fully visible as singles")
    let mixedSearch = CardListPresentation.build(allCards: [gmail, outlook], category: .all, searchQuery: "gmail", privacy: .masked)
    expect(mixedSearch.stacks.isEmpty && mixedSearch.singles.map(\.id) == [gmail.id], "search does not hide invalid group members")
    let peerGroup = CardStackGroup(anchor: gmail, children: [outlook], forceExpanded: false, kind: .manualPeer(groupID: gmail.manualGroupID!))
    expect(peerGroup.dragGroupingRejection(for: card(.email, "gmail")) == .differentProvider, "target validates every member, not just cover")
    var legacy = [gmail, outlook]
    let contents = legacy.map(\.allFields)
    VaultStore.normalizeManualGroups(in: &legacy)
    expect(legacy.allSatisfy { $0.manualGroupID == nil } && legacy.map(\.allFields) == contents, "legacy normalization preserves card contents")

    var phone = card(.phone, "TW")
    var ai = card(.subscription, "claude")
    var social = card(.social, "instagram")
    var login = websiteCard(.login, [])
    var license = websiteCard(.license, [])
    var bankCard = card(.card, nil)
    var identity = card(.identity, nil)
    phone.linkedIdentityIDs = [gmail.id]
    ai.linkedIdentityIDs = [gmail.id]
    social.linkedIdentityIDs = [gmail.id]
    login.linkedIdentityIDs = [gmail.id]
    license.linkedIdentityIDs = [gmail.id]
    bankCard.linkedIdentityIDs = [gmail.id]
    identity.linkedIdentityIDs = [gmail.id]
    let links = CardListPresentation.build(allCards: [gmail, phone, ai, social, login, license, bankCard, identity],
                                           category: .all, searchQuery: "", privacy: .masked)
    expect(links.stacks.count == 1 && links.stacks[0].kind == .autoLinked && links.stacks[0].children.count == 7,
           "all provider restrictions and unavailable drag types still allow editor links under email")
    if let linked = links.stacks.first {
        expect(linked.dragGroupingRejection(for: card(.email, "gmail")) == .linkedGroup, "editor-linked stack rejects drag grouping")
        let result = controller.checkEditorLinkedChildren(presentation: links, group: linked)
        checks += result.checks
        failures += result.failures
    }
    // Editing links must remain possible even when a card cannot be drag-grouped.
    for category in ItemCategory.allCases {
        let model = CardEditorModel(card: card(category, nil), isNew: false, allCards: [gmail])
        model.toggleLinkedIdentity(gmail.id, allCards: [gmail])
        expect(model.draft.linkedIdentityIDs == [gmail.id], "editor can link \(category.rawValue) independently of drag policy")
        model.toggleLinkedIdentity(gmail.id, allCards: [gmail])
        expect(model.draft.linkedIdentityIDs.isEmpty, "editor can unlink \(category.rawValue) independently of drag policy")
    }
    var chatA = card(.subscription, "chatgpt")
    var chatB = card(.subscription, "chatgpt")
    var claude = card(.subscription, "claude")
    let legacyGroupID = UUID()
    chatA.manualGroupID = legacyGroupID
    chatB.manualGroupID = legacyGroupID
    claude.manualGroupID = legacyGroupID
    claude.linkedIdentityIDs = [gmail.id]
    let partial = CardListPresentation.build(allCards: [gmail, chatA, chatB, claude], category: .all, searchQuery: "", privacy: .masked)
    expect(partial.stacks.allSatisfy { !$0.isManual } && Set(partial.singles.map(\.id)) == [chatA.id, chatB.id],
           "an incompatible member hidden by identity hierarchy cannot validate a partial drag group")
    chatA.manualGroupID = gmail.manualGroupID
    var gmailCopy = gmail
    gmailCopy.id = UUID()
    let categorySlice = CardListPresentation.build(allCards: [gmail, gmailCopy, chatA], category: .template(.email), searchQuery: "", privacy: .masked)
    expect(categorySlice.stacks.isEmpty && categorySlice.singles.count == 2,
           "category filtering cannot validate a mixed-category legacy group")
    for rejection in [Rejection.differentCategory, .missingPhoneRegion, .differentPhoneRegion, .missingProvider, .differentProvider,
                      .missingServiceWebsite, .differentServiceWebsite, .unsupportedCategory, .linkedGroup] {
        expect(L10n.text(rejection.messageKey) != rejection.messageKey, "localized rejection \(rejection)")
    }
    let pullOutResult = controller.checkDragPullOutSmoothness(
        source: card(.email, "gmail"),
        middle: card(.email, "gmail"),
        farTarget: card(.email, "gmail")
    )
    checks += pullOutResult.checks
    failures += pullOutResult.failures
    return ["passed": failures.isEmpty, "checks": checks, "failures": failures, "sampleDataOnly": true]
}

extension CardListViewController {
    fileprivate func checkDragGrouping(source: Card, target originalTarget: Card, targetPeer: Card? = nil,
                                      expected: CardDragGrouping.Rejection?) -> (checks: Int, failures: [String]) {
        _ = view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 540),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = self
        defer { cancelManualDragIfActive(silent: true); clearAllManualTransitions(); window.orderOut(nil) }
        var target = originalTarget
        var cards = [source]
        if var peer = targetPeer {
            target.manualGroupID = UUID()
            target.manualGroupIsCover = true
            peer.manualGroupID = target.manualGroupID
            cards.append(peer)
        }
        cards.append(target)
        let model = CardListPresentation.build(allCards: cards, category: .all, searchQuery: "", privacy: .masked)
        update(presentation: model, selectedID: source.id, category: .all, privacy: .masked, searchQuery: "", lockMode: .unlocked)
        view.layoutSubtreeIfNeeded()
        layoutDocumentSubviews()
        guard let sourceView = singleRowViewsByCardID[source.id],
              let targetView = stackViewsByAnchorID[target.id].map({ $0 as NSView }) ?? singleRowViewsByCardID[target.id] else {
            return (1, ["missing synthetic rows"])
        }
        let point = documentView.convert(NSPoint(x: sourceView.frame.midX, y: sourceView.frame.midY), to: nil)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        var merged = false
        onMergeCards = { sourceID, targetID in merged = sourceID == source.id && targetID == target.id }
        defer { onMergeCards = nil }
        beginManualPress(card: source, kind: .standalone, originX: sourceView.frame.minX,
                         originTop: sourceView.frame.minY, originHeight: sourceView.frame.height, event: event)
        dragSession.pressStartTime = CACurrentMediaTime() - CardManualDragMetrics.holdDuration * 0.8
        _ = stepManualDragAndTransitions(dt: 1.0 / 60)
        var failures: [String] = []
        let allowed = expected == nil
        if (targetView.alphaValue > 0.999) != allowed { failures.append("hold dimming disagrees with policy") }
        activateManualDrag()
        stopDisplayLink()
        if (targetView.alphaValue > 0.999) != allowed { failures.append("drag dimming disagrees with policy") }
        let targetY = targetView.frame.minY + CardStackMetrics.parentHeight * 0.5
        dragSession.lastWindowPoint = documentView.convert(NSPoint(x: targetView.frame.midX, y: targetY), to: nil)
        for _ in 0..<30 { _ = stepManualDragAndTransitions(dt: 1.0 / 60) }
        if dragSession.lockedTargetSlotID != target.id || dragSession.lockedTargetValid != allowed {
            failures.append("magnetic target acceptance disagrees with policy")
        }
        if dragGroupingRejection(for: source, targetID: target.id) != expected { failures.append("target rejection reason") }
        // Even a stale UI acceptance flag cannot bypass the final drop validation.
        if !allowed { dragSession.lockedTargetValid = true }
        finishManualDrag(cancelled: false, animated: false)
        if merged != allowed { failures.append("drop dispatched an incompatible merge, or blocked a valid one") }
        return (5, failures)
    }

    fileprivate func checkEditorLinkedChildren(presentation model: CardListPresentation, group: CardStackGroup) -> (checks: Int, failures: [String]) {
        _ = view
        cancelManualDragIfActive(silent: true)
        clearAllManualTransitions()
        update(presentation: model, selectedID: group.anchor.id, category: .all, privacy: .masked, searchQuery: "", lockMode: .unlocked)
        var callbacks = 0
        onDetachCard = { _ in callbacks += 1 }
        onPromoteCover = { _ in callbacks += 1 }
        defer { onDetachCard = nil; onPromoteCover = nil }
        for child in group.children {
            handleDirectDetachChild(childID: child.id)
            handleDirectPromoteCover(childID: child.id)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                          eventNumber: 1, clickCount: 1, pressure: 1)!
            handleChildPointerDown(anchorID: group.anchor.id, childID: child.id, event: event)
        }
        var failures: [String] = []
        if callbacks != 0 { failures.append("editor-linked children dispatched drag-group detach or cover promotion") }
        if dragSession.phase != .idle { failures.append("editor-linked child entered a drag-group press") }
        return (2, failures)
    }

    fileprivate func checkDragPullOutSmoothness(
        source: Card,
        middle: Card,
        farTarget: Card
    ) -> (checks: Int, failures: [String]) {
        _ = view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 540),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = self
        defer { cancelManualDragIfActive(silent: true); clearAllManualTransitions(); window.orderOut(nil) }

        let model = CardListPresentation.build(allCards: [source, middle, farTarget], category: .all, searchQuery: "", privacy: .masked)
        update(presentation: model, selectedID: source.id, category: .all, privacy: .masked, searchQuery: "", lockMode: .unlocked)
        view.layoutSubtreeIfNeeded()
        layoutDocumentSubviews()
        guard let sourceView = singleRowViewsByCardID[source.id],
              let middleView = singleRowViewsByCardID[middle.id],
              let farView = singleRowViewsByCardID[farTarget.id] else {
            return (1, ["missing pull-out synthetic rows"])
        }

        var failures: [String] = []
        let startPt = documentView.convert(NSPoint(x: sourceView.frame.midX, y: sourceView.frame.midY), to: nil)
        let downEvent = NSEvent.mouseEvent(with: .leftMouseDown, location: startPt, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        var merged = false
        onMergeCards = { _, _ in merged = true }
        defer { onMergeCards = nil }

        // 1) Lock onto middle target, then pull upward smoothly in 1pt frames and verify responsive, cliff-free release.
        beginManualPress(card: source, kind: .standalone, originX: sourceView.frame.minX,
                         originTop: sourceView.frame.minY, originHeight: sourceView.frame.height, event: downEvent)
        activateManualDrag()
        stopDisplayLink()
        dragSession.lastWindowPoint = documentView.convert(NSPoint(x: middleView.frame.midX, y: middleView.frame.midY), to: nil)
        for _ in 0..<30 { _ = stepManualDragAndTransitions(dt: 1.0 / 60) }
        if dragSession.lockedTargetSlotID != middle.id { failures.append("failed to lock middle target before pull-out") }

        let lockedY = dragSession.y
        var prevY = lockedY
        var maxFrameJump: CGFloat = 0
        var displacementAt20pt: CGFloat = 0
        let pullDir: CGFloat = middleView.frame.minY > 40 ? -1 : 1
        for step in 1...30 {
            let pullDy = CGFloat(step) * pullDir
            dragSession.lastWindowPoint = documentView.convert(
                NSPoint(x: middleView.frame.midX, y: middleView.frame.midY + pullDy), to: nil)
            _ = stepManualDragAndTransitions(dt: 1.0 / 60)
            let frameJump = abs(dragSession.y - prevY)
            if (dragSession.y - prevY) * pullDir < -0.01 {
                failures.append("pull-out reversed direction at step \(step)")
            }
            maxFrameJump = max(maxFrameJump, frameJump)
            if step == 20 {
                displacementAt20pt = (dragSession.y - lockedY) * pullDir
            }
            prevY = dragSession.y
        }
        if displacementAt20pt < 11 {
            failures.append("excessive pull-out resistance at 20pt (\(displacementAt20pt)pt)")
        }
        if maxFrameJump > 2.4 {
            failures.append("discontinuous snap jump during pull-out (\(maxFrameJump)pt)")
        }
        if dragSession.lockedTargetSlotID != nil {
            failures.append("target stayed locked past vertical exit radius")
        }

        // 2) Fast cross-card pull: jumping directly from locked farView into middleView in one frame must immediately unlatch farView.
        dragSession.lastWindowPoint = documentView.convert(NSPoint(x: farView.frame.midX, y: farView.frame.midY), to: nil)
        dragSession.pointerVy = 0
        for _ in 0..<30 { _ = stepManualDragAndTransitions(dt: 1.0 / 60) }
        if dragSession.lockedTargetSlotID != farTarget.id { failures.append("failed to lock far target") }

        dragSession.lastWindowPoint = documentView.convert(NSPoint(x: middleView.frame.midX, y: middleView.frame.midY), to: nil)
        dragSession.pointerVy = -600
        _ = stepManualDragAndTransitions(dt: 1.0 / 60)
        if dragSession.lockedTargetSlotID != nil {
            failures.append("stale target lock persisted when pulling rapidly across adjacent card")
        }

        // 3) Horizontal pull-out must also release target lock cleanly and cancel merge on drop.
        dragSession.lastWindowPoint = documentView.convert(NSPoint(x: middleView.frame.midX, y: middleView.frame.midY), to: nil)
        dragSession.pointerVx = 0
        dragSession.pointerVy = 0
        for _ in 0..<30 { _ = stepManualDragAndTransitions(dt: 1.0 / 60) }
        if dragSession.lockedTargetSlotID != middle.id { failures.append("failed to re-lock middle target for horizontal pull-out") }

        dragSession.lastWindowPoint = documentView.convert(
            NSPoint(x: middleView.frame.midX + CardManualDragMetrics.exitHorizontalRadius + 4, y: middleView.frame.midY), to: nil)
        _ = stepManualDragAndTransitions(dt: 1.0 / 60)
        if dragSession.lockedTargetSlotID != nil {
            failures.append("horizontal pull-out failed to unlock target")
        }
        finishManualDrag(cancelled: false, animated: false)
        if merged {
            failures.append("cancelled pull-out unexpectedly merged cards")
        }
        return (8, failures)
    }
}
