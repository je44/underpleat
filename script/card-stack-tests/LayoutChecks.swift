
// Appended to the real controller file only in the disposable test build, so private views
// can be exercised without opening the vault, calling Keychain, or adding production hooks.
@MainActor
func runCardStackLayoutChecks() -> [String: Any] {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 700),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let document = FlippedListDocumentView(frame: NSRect(x: 0, y: 0, width: 400, height: 700))
    window.contentView = document
    window.orderFront(nil)
    var maxDrift: [String: CGFloat] = [:]
    var samples = 0
    var card = Card.blank(category: .note)
    card.title = "Synthetic card title with truncation"
    card.favorite = true

    func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
    for width: CGFloat in [256, 328] {
        for subtitle: String? in [nil, "Synthetic subtitle"] {
            for manual in [false, true] {
                let flat = CardFlatRowView(frame: NSRect(x: 10, y: 20, width: width, height: 56))
                flat.configure(card: card, subtitle: subtitle, badge: .source("Source"), tagColors: [],
                               isSelected: false, isFocused: true, isLocked: false, hideBottomHairline: false)
                let parent = CardStackParentView(frame: NSRect(x: 10, y: 20, width: width, height: 58))
                parent.configure(card: card, subtitle: subtitle, badge: .source("Source"), tagColors: [],
                                 childCount: 2, isManual: manual, isExpanded: true, hasSelectedChild: false,
                                 isSelected: false, isFocused: true, isLocked: false)
                let child = CardStackChildView(frame: NSRect(x: 10, y: 20, width: width, height: 54))
                child.configure(model: CardStackChildModel(card: card, subtitle: subtitle, badge: .source("Source"),
                                                          tagColors: [], categoryTitle: "Note", isSelected: false, isManual: manual),
                                depthIndex: 0, isExpanded: true, isAnimating: false, isFocused: true, isLocked: false)
                for (name, row) in [("flat", flat as NSView), ("parent", parent as NSView), ("child", child as NSView)] {
                    document.addSubview(row)
                    document.layoutSubtreeIfNeeded()
                    let elements = descendants(row).filter { $0 is NSTextField || $0 is CardIconBadgeView }
                    let reference = elements.map { row.convert($0.bounds, from: $0).minY }
                    for n in 1...100 {
                        row.setFrameOrigin(NSPoint(x: 10, y: 20 + CGFloat(n) * 0.137))
                        document.setFrameSize(NSSize(width: 400, height: 700 + CGFloat(n) * 0.271))
                        // Include deferred Auto Layout passes and the redraw that occurs at animation completion.
                        descendants(row).forEach { $0.needsLayout = true }
                        document.layoutSubtreeIfNeeded()
                        window.displayIfNeeded()
                        for (i, element) in elements.enumerated() {
                            let drift = abs(row.convert(element.bounds, from: element).minY - reference[i])
                            maxDrift[name] = max(maxDrift[name, default: 0], drift)
                        }
                        samples += 1
                    }
                    row.removeFromSuperview()
                }
            }
        }
    }
    window.orderOut(nil)
    let controllerChecks = CardListViewController().checkAnimatedLayout()
    let categoryChecks = CardListViewController().checkFoldedCategoryReturn()
    let dragReturnChecks = CardListViewController().checkSelectedDragReturn()
    let detachSlotChecks = CardListViewController().checkDetachSlotLayout()
    let chargeChecks = checkChargeBorderMotion()
    return ["passed": maxDrift.values.allSatisfy { $0 < 0.001 } && controllerChecks["passed"] as? Bool == true &&
                dragReturnChecks["passed"] as? Bool == true && detachSlotChecks["passed"] as? Bool == true &&
                chargeChecks["passed"] as? Bool == true && categoryChecks["passed"] as? Bool == true,
            "samples": samples, "maximumLocalVerticalDriftPoints": maxDrift,
            "controller": controllerChecks, "dragReturn": dragReturnChecks,
            "foldedCategoryReturn": categoryChecks,
            "detachSlot": detachSlotChecks,
            "chargeBorder": chargeChecks,
            "sampleDataOnly": true, "backingScale": window.backingScaleFactor]
}

@MainActor
private func checkChargeBorderMotion() -> [String: Any] {
    let border = CardChargeBorderLayer(cornerRadius: 8)
    let bounds = CGRect(x: 0, y: 0, width: 328, height: 56)
    let duration = CGFloat(CardManualDragMetrics.holdDuration - CardManualDragMetrics.holdSilentGrace)
    var failures: [String] = []
    func sample(_ progress: CGFloat) -> CGFloat {
        border.update(progress: progress, in: bounds, strokeColor: NSColor.systemBlue.cgColor)
        return border.strokeEnd
    }
    if border.lineWidth != 1 { failures.append("charge border is not 1 pt") }
    let epsilon: CGFloat = 1e-5
    for boundary: CGFloat in [0, 0.12, 0.88, 1] {
        let left = sample(boundary - epsilon)
        let center = sample(boundary)
        let right = sample(boundary + epsilon)
        if abs((right - center) / epsilon - (center - left) / epsilon) > 0.001 {
            failures.append("velocity discontinuity at \(boundary)")
        }
    }
    var previous: CGFloat = 0
    for frame in 0...1000 {
        let progress = sample(CGFloat(frame) / 1000)
        if progress < previous || progress < 0 || progress > 1 { failures.append("charge reversed or overshot") }
        previous = progress
    }
    if sample(0) != 0 || sample(1) != 1 { failures.append("inexact charge endpoint") }
    _ = sample(0.001)
    if border.opacity != 1 { failures.append("initial charge segment is hidden by a fade") }

    var dismissalCases = 0
    for hz in [60, 120] {
        for progress: CGFloat in [0.001, 0.06, 0.12, 0.5, 0.88, 0.96, 0.999, 1] {
            dismissalCases += 1
            let start = sample(progress)
            let speed = (sample(progress + epsilon) - sample(progress - epsilon)) / (2 * epsilon * duration)
            _ = sample(progress)
            border.dismiss(animated: true)
            if border.strokeEnd != start || border.opacity != 1 { failures.append("dismissal snapped at release") }
            _ = border.stepDismissal(dt: epsilon)
            if abs((border.strokeEnd - start) / epsilon - speed) > 0.002 {
                failures.append("dismissal lost incoming velocity at \(progress)")
            }
            var previousTip = border.strokeEnd
            var previousOpacity = border.opacity
            for _ in 0..<hz {
                let active = border.stepDismissal(dt: 1 / CGFloat(hz))
                if border.opacity > previousOpacity { failures.append("dismissal opacity reversed") }
                if active && (border.strokeEnd < previousTip || border.strokeEnd > 1) {
                    failures.append("dismissal tip reversed or overshot")
                }
                previousTip = border.strokeEnd
                previousOpacity = border.opacity
            }
            if border.opacity != 0 || border.strokeEnd != 0 { failures.append("dismissal never settled") }
        }
    }
    _ = sample(0.5)
    border.dismiss(animated: false)
    if border.opacity != 0 || border.stepDismissal(dt: 1 / 60) { failures.append("immediate reset kept animating") }
    return ["passed": failures.isEmpty, "dismissalCases": dismissalCases, "failures": failures]
}


extension CardListViewController {
    fileprivate func checkFoldedCategoryReturn() -> [String: Any] {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 540),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = self
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        // A linked stack with four children and a four-card manual group both show three peeks.
        let anchor = Card.blank(category: .email)
        let linked = (0..<4).map { _ in
            var card = Card.blank(category: .login)
            card.linkedIdentityIDs = [anchor.id]
            return card
        }
        let groupID = UUID()
        let peers = (0..<4).map { index in
            var card = Card.blank(category: .note)
            card.manualGroupID = groupID
            card.manualGroupIsCover = index == 0
            card.manualGroupOrder = index
            return card
        }
        let cards = [anchor, Card.blank(category: .wifi)] + linked + peers
        func show(_ category: CardCategory) {
            let presentation = CardListPresentation.build(allCards: cards, category: category,
                                                          searchQuery: "", privacy: .masked)
            update(presentation: presentation, selectedID: nil, category: category, privacy: .masked,
                   searchQuery: "", lockMode: .unlocked)
            view.layoutSubtreeIfNeeded()
            // The first display of a new AppKit backing layer can reset its transform.
            window.displayIfNeeded()
        }

        var failures: [String] = []
        var maxEdgeError: CGFloat = 0
        for width: CGFloat in [276, 348] {
            window.setContentSize(NSSize(width: width, height: 540))
            show(.all)
            show(.template(.wifi))
            if !orderedStackViews.isEmpty || orderedSingleRowViews.count != 1 {
                failures.append("Expected a single Wi-Fi row")
            }
            show(.all)
            if orderedStackViews.count != 2 { failures.append("Missing stacks after category change") }
            for stack in orderedStackViews {
                let visible = stack.subviews.compactMap { $0 as? CardStackChildView }
                    .filter { !$0.isHidden && $0.alphaValue > 0 }.sorted { $0.frame.minY < $1.frame.minY }
                if stack.isExpanded || visible.count != 3 { failures.append("Expected three folded layers") }
                for (child, inset) in zip(visible, CardStackMetrics.peekIndents) {
                    guard let layer = child.layer else { failures.append("Missing backing layer"); continue }
                    maxEdgeError = max(maxEdgeError, abs(layer.frame.minX - inset),
                                       abs(layer.frame.maxX - stack.bounds.width))
                }
            }
        }
        return ["passed": failures.isEmpty && maxEdgeError < 0.001,
                "maximumEdgeErrorPoints": maxEdgeError, "failures": failures]
    }

    fileprivate func checkSelectedDragReturn() -> [String: Any] {
        _ = view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 540),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = self
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        window.makeKeyAndOrderFront(nil)
        var anchor = Card.blank(category: .note)
        anchor.title = "Synthetic group"
        var child = Card.blank(category: .note)
        child.title = "Synthetic child"
        var single = Card.blank(category: .note)
        single.title = "Synthetic standalone"
        let presentation = CardListPresentation(
            stacks: [CardStackGroup(anchor: anchor, children: [child], forceExpanded: true,
                                   kind: .manualPeer(groupID: UUID()))],
            singles: [single], showSections: true, totalVisibleCount: 3,
            visibleCardIDs: [anchor.id, child.id, single.id], parentAnchorByChildID: [child.id: anchor.id])
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
        var cases = 0
        var pressCases = 0
        var failures: [String] = []
        var largestRemovalOpacity: CGFloat = 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            for hz in [60, 120] {
                for isChild in [false, true] {
                    for selected in [false, true] {
                        for moved in [false, true] {
                            for cancelled in [false, true] {
                                cases += 1
                                let card = isChild ? child : single
                                let label = "\(appearance.rawValue)/\(hz)Hz/child=\(isChild)/selected=\(selected)/moved=\(moved)/cancelled=\(cancelled)"
                                update(presentation: presentation, selectedID: selected ? card.id : nil,
                                       category: .all, privacy: .masked, searchQuery: "", lockMode: .unlocked)
                                view.layoutSubtreeIfNeeded()
                                let source: NSView = isChild
                                    ? descendants(stackViewsByAnchorID[anchor.id]!).first { $0 is CardStackChildView }!
                                    : singleRowViewsByCardID[single.id]!
                                let frame = isChild
                                    ? stackViewsByAnchorID[anchor.id]!.frameInSuperview(forChildID: child.id)!
                                    : source.frame
                                let point = documentView.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
                                let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                                func colors() -> [NSColor] {
                                    if let row = source as? CardFlatRowView { return row.pressCheckColors }
                                    return (source as! CardStackChildView).pressCheckColors
                                }
                                func distance(_ a: [NSColor], _ b: [NSColor]) -> CGFloat {
                                    zip(a, b).map { a, b in
                                        let a = a.usingColorSpace(.sRGB)!, b = b.usingColorSpace(.sRGB)!
                                        return max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent),
                                                   abs(a.blueComponent - b.blueComponent), abs(a.alphaComponent - b.alphaComponent))
                                    }.max() ?? 0
                                }
                                func capture(_ stage: String) {
                                    guard selected && !moved && !cancelled && hz == 60 else { return }
                                    window.displayIfNeeded()
                                    if let bitmap = source.bitmapImageRepForCachingDisplay(in: source.bounds) {
                                        source.cacheDisplay(in: source.bounds, to: bitmap)
                                        let name = "press-\(appearance == .aqua ? "light" : "dark")-\(isChild ? "child" : "flat")-\(stage).png"
                                        let url = URL(fileURLWithPath: previewArgument("--ready")).deletingLastPathComponent()
                                            .appendingPathComponent(name)
                                        try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
                                    }
                                }
                                func beginPress() {
                                    beginManualPress(card: card,
                                        kind: isChild ? .child(anchorID: anchor.id, childIndex: 0) : .standalone,
                                        originX: frame.minX, originTop: frame.minY, originHeight: frame.height, event: event)
                                    stopDisplayLink()
                                }
                                func hold(_ elapsed: TimeInterval) {
                                    dragSession.pressStartTime = CACurrentMediaTime() - elapsed
                                    advancePhysicsFrame(dt: 1 / Double(hz))
                                    stopDisplayLink()
                                }
                                let original = colors()
                                if selected && distance([original[1]], [.white]) > 0.001 {
                                    failures.append("selected card did not receive active focus: " + label)
                                }
                                capture("selected")
                                beginPress()
                                if selected && !moved {
                                    pressCases += 1
                                    hold(0.08)
                                    if distance(original, colors()) > 0.001 { failures.append("tap grace flashed: " + label) }
                                    hold(0.23)
                                    let partial = colors()
                                    capture("partial")
                                    if distance(original, partial) < 0.01 { failures.append("selection never yielded to hold indicator: " + label) }
                                    if cancelled {
                                        cancelManualDragIfActive(silent: false)
                                    } else {
                                        handleManualPointerUp(event: event)
                                    }
                                    stopDisplayLink()
                                    if !reduceMotion && distance(partial, colors()) > 0.001 {
                                        failures.append("partial release snapped: " + label)
                                    }
                                    var previousDistance = distance(original, colors())
                                    for tick in 0..<(hz / 3) {
                                        advancePhysicsFrame(dt: 1 / Double(hz))
                                        stopDisplayLink()
                                        let nextDistance = distance(original, colors())
                                        if nextDistance > previousDistance + 0.001 { failures.append("partial return reversed: " + label) }
                                        previousDistance = nextDistance
                                        if tick == 2 && cancelled {
                                            let interrupted = colors()
                                            beginPress()
                                            hold(0.08)
                                            if distance(interrupted, colors()) > 0.001 { failures.append("repeated press flashed: " + label) }
                                            cancelManualDragIfActive(silent: false)
                                            stopDisplayLink()
                                        }
                                    }
                                    if distance(original, colors()) > 0.001 { failures.append("partial return did not restore selection: " + label) }
                                    beginPress()
                                    hold(0.38)
                                    capture("neutral")
                                    let neutral = colors()
                                    if distance(partial, neutral) < 0.01 { failures.append("exit has no intermediate color: " + label) }
                                    if distance(original, neutral) < 0.1 { failures.append("selection fill still obscures indicator: " + label) }
                                    if effectiveSelectedID != card.id { failures.append("hold changed logical selection: " + label) }
                                }
                                activateManualDrag()
                                stopDisplayLink()
                                if source.alphaValue != 0 { failures.append("source was not hidden: " + label) }
                                dragSession.scale = 1.025
                                if moved {
                                    dragSession.x += 32
                                    dragSession.y += 64
                                    dragSession.pointerVx = 120
                                    dragSession.pointerVy = -200
                                }
                                finishManualDrag(cancelled: cancelled)
                                stopDisplayLink()
                                var previousOpacity: CGFloat = 1
                                var intermediateFrames = 0
                                for _ in 0..<(hz * 3) {
                                    _ = stepManualDragAndTransitions(dt: 1 / CGFloat(hz))
                                    if let floating = floatingCardView {
                                        let opacity = floating.alphaValue
                                        if opacity > 0.001 && opacity < 0.999 {
                                            intermediateFrames += 1
                                            if source.alphaValue != 1 || placeholderSlotView != nil {
                                                failures.append("missing selection beneath fade: " + label)
                                            }
                                        }
                                        if opacity > previousOpacity + 0.001 { failures.append("fade reversed: " + label) }
                                        previousOpacity = opacity
                                    } else {
                                        if selected && !reduceMotion {
                                            largestRemovalOpacity = max(largestRemovalOpacity, previousOpacity)
                                        }
                                        break
                                    }
                                }
                                if selected && !reduceMotion && intermediateFrames < 3 {
                                    failures.append("selection snapped back without a handoff: " + label)
                                }
                                if dragSession.phase != .idle || source.alphaValue != 1 ||
                                   floatingCardView != nil || placeholderSlotView != nil {
                                    failures.append("unfinished return: " + label)
                                }
                                completeReturnSettleImmediately()
                                stopDisplayLink()
                            }
                        }
                    }
                }
            }
        }
        window.orderOut(nil)
        return ["passed": failures.isEmpty && largestRemovalOpacity < 0.04,
                "cases": cases, "pressExitCases": pressCases, "failures": failures, "largestRemovalOpacity": largestRemovalOpacity,
                "reduceMotion": reduceMotion]
    }

    fileprivate func checkAnimatedLayout() -> [String: Any] {
        _ = view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 540),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = self
        window.orderFront(nil)
        var anchor = Card.blank(category: .email)
        anchor.title = "Synthetic identity"
        var peer = Card.blank(category: .note)
        peer.title = "Synthetic peer group"
        let children = (0..<5).map { index -> Card in
            var card = Card.blank(category: .note)
            card.title = "Synthetic child \(index)"
            card.favorite = index == 1
            return card
        }
        var single = Card.blank(category: .note)
        single.title = "Synthetic standalone"
        let stacks = [CardStackGroup(anchor: anchor, children: Array(children.prefix(2)), forceExpanded: false),
                      CardStackGroup(anchor: peer, children: Array(children.suffix(3)), forceExpanded: false,
                                     kind: .manualPeer(groupID: UUID()))]
        let allCards = [anchor, peer, single] + children
        let presentation = CardListPresentation(stacks: stacks, singles: [single], showSections: true,
                                               totalVisibleCount: allCards.count,
                                               visibleCardIDs: Set(allCards.map(\.id)), parentAnchorByChildID: [:])
        update(presentation: presentation, selectedID: children[1].id, category: .all, privacy: .masked,
               searchQuery: "", lockMode: .unlocked)
        view.layoutSubtreeIfNeeded()
        var fractionalFrames = 0
        var frames = 0
        var delayedMovement: CGFloat = 0
        var contentDrift: CGFloat = 0
        var unfinished = 0
        var scrollStalls = 0
        var stoppedWhileAnimating = 0
        let scale = window.backingScaleFactor
        // Start with a document shorter than the viewport. The scroll target lies in
        // content that will appear later in this expansion; it must survive the early ticks.
        window.setContentSize(NSSize(width: 348, height: 360))
        view.layoutSubtreeIfNeeded()
        layoutDocumentSubviews()
        toggleStack(anchorID: peer.id, forceExpanded: true, initialVelocity: 0, animated: true)
        stopDisplayLink()
        let expectedScroll = autoScrollTargetY ?? -1
        for _ in 0..<240 {
            advancePhysicsFrame(dt: 1.0 / 60)
            view.layoutSubtreeIfNeeded()
            if stackPhysics.values.allSatisfy(\.isSettled), autoScrollTargetY == nil { break }
        }
        let growingDocumentScrollError = abs(scrollView.contentView.bounds.origin.y - expectedScroll)
        toggleStack(anchorID: peer.id, forceExpanded: false, initialVelocity: 0, animated: false)
        scrollView.contentView.scroll(to: .zero)
        stopDisplayLink()
        let revealSingles = (0..<18).map { index -> Card in
            var card = Card.blank(category: .note)
            card.title = "Synthetic reveal \(index)"
            return card
        }
        window.setContentSize(NSSize(width: 348, height: 280))
        view.layoutSubtreeIfNeeded()
        let revealPresentation = CardListPresentation(stacks: stacks, singles: revealSingles, showSections: true,
            totalVisibleCount: children.count + stacks.count + revealSingles.count,
            visibleCardIDs: Set((children + [anchor, peer] + revealSingles).map(\.id)), parentAnchorByChildID: [:])
        update(presentation: revealPresentation, selectedID: nil, category: .all, privacy: .masked,
               searchQuery: "", lockMode: .unlocked)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 80))
        autoScrollTargetY = 400
        advancePhysicsFrame(dt: 1.0 / 60)
        scrollCardIntoView(revealSingles.last!.id)
        let revealedY = scrollView.contentView.bounds.origin.y
        advancePhysicsFrame(dt: 1.0 / 60)
        let revealScrollError = abs(scrollView.contentView.bounds.origin.y - revealedY)
        let revealCancelledAutoScroll = autoScrollTargetY == nil
        update(presentation: presentation, selectedID: children[1].id, category: .all, privacy: .masked,
               searchQuery: "", lockMode: .unlocked)
        autoScrollTargetY = nil
        scrollView.contentView.scroll(to: .zero)
        stopDisplayLink()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
        func cards() -> [NSView] {
            descendants(documentView).filter { $0 is CardFlatRowView || $0 is CardStackParentView || $0 is CardStackChildView }
        }
        for width: CGFloat in [276, 348] {
            window.setContentSize(NSSize(width: width, height: 280))
            view.layoutSubtreeIfNeeded()
            layoutDocumentSubviews()
            view.layoutSubtreeIfNeeded()
            let initialContent = Dictionary(uniqueKeysWithValues: cards().flatMap { row in
                descendants(row).filter { $0 is NSTextField || $0 is CardIconBadgeView }.map {
                    (ObjectIdentifier($0), row.convert($0.bounds, from: $0).minY)
                }
            })
            for expanded in [true, false, true, false] {
                for stack in stacks {
                    toggleStack(anchorID: stack.anchor.id, forceExpanded: expanded, initialVelocity: 0, animated: true)
                }
                stopDisplayLink() // Drive the same production tick deterministically at 60 Hz.
                for _ in 0..<240 {
                    advancePhysicsFrame(dt: 1.0 / 60)
                    view.layoutSubtreeIfNeeded()
                    frames += 1
                    let topLevel = documentView.subviews.filter { !$0.isHidden }
                    for item in topLevel {
                        if abs(item.frame.minY * scale - (item.frame.minY * scale).rounded()) > 0.001 ||
                           abs(item.frame.height * scale - (item.frame.height * scale).rounded()) > 0.001 {
                            fractionalFrames += 1
                        }
                    }
                    for row in cards() {
                        for item in descendants(row).filter({ $0 is NSTextField || $0 is CardIconBadgeView }) {
                            if let y = initialContent[ObjectIdentifier(item)] {
                                contentDrift = max(contentDrift, abs(row.convert(item.bounds, from: item).minY - y))
                            }
                        }
                    }
                    if stackPhysics.values.allSatisfy(\.isSettled), autoScrollTargetY == nil { break }
                }
                if stackPhysics.values.contains(where: { !$0.isSettled }) { unfinished += 1 }
                if autoScrollTargetY != nil { scrollStalls += 1 }
                if orderedStackViews.contains(where: \.isAnimating) { stoppedWhileAnimating += 1 }
                let finalFrames = documentView.subviews.map(\.frame)
                let finalScroll = scrollView.contentView.bounds.origin.y
                for _ in 0..<10 {
                    documentView.needsLayout = true
                    view.layoutSubtreeIfNeeded()
                    layoutDocumentSubviews()
                    window.displayIfNeeded()
                }
                for (item, reference) in zip(documentView.subviews, finalFrames) {
                    delayedMovement = max(delayedMovement, abs(item.frame.minY - reference.minY), abs(item.frame.height - reference.height))
                }
                delayedMovement = max(delayedMovement, abs(scrollView.contentView.bounds.origin.y - finalScroll))
                if width == 348, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    let url = URL(fileURLWithPath: previewArgument("--ready")).deletingLastPathComponent()
                        .appendingPathComponent(expanded ? "expanded.png" : "collapsed.png")
                    try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
                }
            }
        }
        window.orderOut(nil)
        return ["passed": fractionalFrames == 0 && delayedMovement < 0.001 && contentDrift < 0.001 &&
                    unfinished == 0 && scrollStalls == 0 && stoppedWhileAnimating == 0 && growingDocumentScrollError < 0.001 &&
                    revealScrollError < 0.001 && revealCancelledAutoScroll,
                "animationFrames": frames, "fractionalOuterFrames": fractionalFrames,
                "growingDocumentScrollErrorPoints": growingDocumentScrollError,
                "programmaticRevealScrollErrorPoints": revealScrollError,
                "revealCancelledAutoScroll": revealCancelledAutoScroll,
                "maximumContentDriftPoints": contentDrift, "delayedMovementPoints": delayedMovement,
                "unfinishedAnimations": unfinished, "stalledAutoScrolls": scrollStalls,
                "stoppedWhileAnimating": stoppedWhileAnimating]
    }
}

extension CardFlatRowView {
    fileprivate var pressCheckColors: [NSColor] {
        [NSColor(cgColor: container.layer!.backgroundColor!)!, titleLabel.textColor!]
    }
}

extension CardStackChildView {
    fileprivate var pressCheckColors: [NSColor] {
        let base = NSColor(cgColor: layer!.backgroundColor!)!
        let overlay = selectionOverlay.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) } ?? .clear
        let fill = NSColor(cgColor: blendedSRGBColor(base, overlay, t: selectionOverlay.isHidden ? 0 : selectionOverlay.alphaValue))!
        return [fill, titleLabel.textColor!]
    }
}
