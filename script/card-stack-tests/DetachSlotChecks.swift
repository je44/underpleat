
// Appended only to the isolated sample app, alongside the production controller.
extension CardListViewController {
    fileprivate func checkDetachSlotLayout() -> [String: Any] {
        _ = view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = self
        window.makeKeyAndOrderFront(nil)
        var cases = 0
        var checkedFrames = 0
        var failures: [String] = []
        var maximumHandoffJump: CGFloat = 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
        func positions() -> [UUID: CGFloat] {
            Dictionary(uniqueKeysWithValues: orderedSingleRowViews.map {
                ($0.cardID, $0.frame.minY + ($0.layer?.transform.m42 ?? 0))
            })
        }
        func handoffJump(from old: [UUID: CGFloat]) {
            for (id, y) in positions() {
                if let before = old[id] { maximumHandoffJump = max(maximumHandoffJump, abs(y - before)) }
            }
        }
        func tick(_ hz: Int) {
            advancePhysicsFrame(dt: 1 / Double(hz))
            stopDisplayLink()
            checkedFrames += 1
        }
        for hz in [60, 120] {
            for childCount in [1, 3] {
                for singleCount in [0, 8, 48] {
                    for category in [CardCategory.all, .template(.note)] {
                        for outcome in ["instantCancel", "cancel", "detach", "rejected"] {
                            cases += 1
                            let label = "\(hz)Hz/children=\(childCount)/singles=\(singleCount)/\(category)/\(outcome)"
                            let cancels = outcome == "cancel" || outcome == "instantCancel"
                            cancelManualDragIfActive(silent: true)
                            clearAllManualTransitions()
                            onDetachCard = nil
                            window.setContentSize(NSSize(width: 348, height: 720))
                            var anchor = Card.blank(category: .note)
                            anchor.title = "Synthetic group"
                            let children = (0..<childCount).map { index -> Card in
                                var card = Card.blank(category: .note)
                                card.title = "Synthetic child \(index)"
                                return card
                            }
                            let singles = (0..<singleCount).map { index -> Card in
                                var card = Card.blank(category: .note)
                                card.title = "Existing standalone \(index)"
                                return card
                            }
                            let child = children[0]
                            func present(stacks: [CardStackGroup], singles: [Card]) {
                                let cards = stacks.flatMap { [$0.anchor] + $0.children } + singles
                                let parents = Dictionary(uniqueKeysWithValues: stacks.flatMap { group in
                                    group.children.map { ($0.id, group.anchor.id) }
                                })
                                update(presentation: CardListPresentation(stacks: stacks, singles: singles,
                                    showSections: !stacks.isEmpty && !singles.isEmpty && category == .all,
                                    totalVisibleCount: cards.count, visibleCardIDs: Set(cards.map(\.id)),
                                    parentAnchorByChildID: parents), selectedID: child.id, category: category,
                                    privacy: .masked, searchQuery: "", lockMode: .unlocked)
                                view.layoutSubtreeIfNeeded()
                            }
                            present(stacks: [CardStackGroup(anchor: anchor, children: children, forceExpanded: true,
                                                          kind: .manualPeer(groupID: UUID()))], singles: singles)
                            stopDisplayLink()
                            layoutDocumentSubviews()
                            let initialHeight = documentView.frame.height
                            let originalPositions = positions()
                            let originalViews = singleRowViewsByCardID.mapValues { ObjectIdentifier($0) }
                            let stack = stackViewsByAnchorID[anchor.id]!
                            let source = descendants(stack).compactMap { $0 as? CardStackChildView }
                                .first { $0.cardID == child.id }!
                            let frame = stack.frameInSuperview(forChildID: child.id)!
                            let point = documentView.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
                            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                eventNumber: 1, clickCount: 1, pressure: 1)!
                            beginManualPress(card: child, kind: .child(anchorID: anchor.id, childIndex: 0),
                                             originX: frame.minX, originTop: frame.minY, originHeight: frame.height, event: event)
                            activateManualDrag()
                            stopDisplayLink()
                            handoffJump(from: originalPositions)
                            guard let zone = detachDropZoneView else {
                                failures.append("missing target: " + label)
                                continue
                            }
                            if let first = orderedSingleRowViews.first,
                               first.frame.minY < zone.frame.maxY + 7.5 {
                                failures.append("target has no reserved row: " + label)
                            }
                            func checkOpenFrame() {
                                if zone.alphaValue > 0.001, let first = orderedSingleRowViews.first,
                                   (positions()[first.cardID] ?? 0) < zone.frame.maxY + 1.5 {
                                    failures.append("visible prompt overlaps an existing card: " + label)
                                }
                                if dragSession.phase == .dragging && source.alphaValue != 0 {
                                    failures.append("layout revealed the dragged source: " + label)
                                }
                                if documentView.frame.height < zone.frame.maxY + CardStackMetrics.bottomInset - 0.5 {
                                    failures.append("target outside document: " + label)
                                }
                                if abs(zone.frame.minY - dragSession.detachZoneTop) > 0.001 {
                                    failures.append("drop hit region drifted: " + label)
                                }
                            }
                            checkOpenFrame()
                            let openingFrames = outcome == "instantCancel" ? 0 : (cancels ? max(2, hz / 8) : hz)
                            for frameIndex in 0..<openingFrames {
                                if frameIndex == 2 {
                                    window.setContentSize(NSSize(width: 316, height: 720))
                                    view.layoutSubtreeIfNeeded()
                                    layoutDocumentSubviews()
                                    if singleCount == 48 {
                                        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 40))
                                    }
                                }
                                tick(hz)
                                checkOpenFrame()
                            }
                            let capture = hz == 60 && childCount == 3 && singleCount == 8 && category == .all && outcome == "detach"
                            func captureFrame(_ stage: String) {
                                guard capture else { return }
                                window.displayIfNeeded()
                                if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                                    view.cacheDisplay(in: view.bounds, to: bitmap)
                                    let url = URL(fileURLWithPath: previewArgument("--ready")).deletingLastPathComponent()
                                        .appendingPathComponent("detach-slot-\(stage).png")
                                    try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
                                }
                            }
                            captureFrame("open")
                            if !cancels {
                                if zone.alphaValue < 0.999 { failures.append("opened target never became visible: " + label) }
                                let dropPoint = documentView.convert(NSPoint(x: zone.frame.midX, y: zone.frame.midY), to: nil)
                                dragSession.lastWindowPoint = dropPoint
                                for _ in 0..<(hz / 2) { tick(hz); checkOpenFrame() }
                                if !dragSession.detachArmed { failures.append("reserved slot did not accept the drop: " + label) }
                            }
                            if outcome == "detach" {
                                onDetachCard = { id in
                                    var nextSingles = singles
                                    nextSingles.insert(child, at: min(2, nextSingles.count))
                                    var nextStacks: [CardStackGroup] = []
                                    if childCount == 1 {
                                        nextSingles.append(anchor)
                                    } else {
                                        nextStacks = [CardStackGroup(anchor: anchor, children: Array(children.dropFirst()),
                                            forceExpanded: true, kind: .manualPeer(groupID: UUID()))]
                                    }
                                    if id != child.id { failures.append("detached wrong card: " + label) }
                                    // Exercise the same synchronous presentation refresh as the real save callback.
                                    present(stacks: nextStacks, singles: nextSingles)
                                }
                            }
                            let beforeFinish = positions()
                            finishManualDrag(cancelled: cancels)
                            stopDisplayLink()
                            if !reduceMotion { handoffJump(from: beforeFinish) }
                            if detachDropZoneView != nil { failures.append("target survived release: " + label) }
                            for _ in 0..<(hz * 3) {
                                tick(hz)
                                if dragSession.phase == .idle && flipSprings.isEmpty && childFlipSprings.isEmpty &&
                                   sectionFlipSprings.isEmpty { break }
                            }
                            if dragSession.phase != .idle || !flipSprings.isEmpty || !childFlipSprings.isEmpty ||
                               !sectionFlipSprings.isEmpty || floatingCardView != nil || placeholderSlotView != nil ||
                               pendingSharedSnapshot != nil {
                                failures.append("unfinished detach transition: " + label)
                            }
                            for (id, identity) in originalViews {
                                if let row = singleRowViewsByCardID[id], ObjectIdentifier(row) != identity {
                                    failures.append("replaced an existing card view: " + label)
                                }
                            }
                            if outcome == "detach" {
                                if singleRowViewsByCardID[child.id] == nil { failures.append("detached card missing: " + label) }
                            } else {
                                if source.alphaValue != 1 { failures.append("returned child stayed hidden: " + label) }
                                if abs(documentView.frame.height - initialHeight) > 0.5 {
                                    failures.append("temporary row was not reclaimed: " + label)
                                }
                                for (id, before) in originalPositions {
                                    if let after = positions()[id], abs(after - before) > 0.001 {
                                        failures.append("standalone did not return home: " + label)
                                    }
                                }
                            }
                            captureFrame("finished")
                            onDetachCard = nil
                            cancelManualDragIfActive(silent: true)
                            clearAllManualTransitions()
                            stopDisplayLink()
                        }
                    }
                }
            }
        }
        window.orderOut(nil)
        return ["passed": failures.isEmpty && (reduceMotion || maximumHandoffJump < 0.001),
                "cases": cases, "checkedFrames": checkedFrames, "failures": failures,
                "maximumHandoffJumpPoints": maximumHandoffJump, "reduceMotion": reduceMotion]
    }
}
