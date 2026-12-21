import AppKit

/// Full-height dual-mode macOS Sidebar (212pt expanded ↔ 56pt icon rail) with synchronized
/// surface crossfade, right-to-left text clip fade, native macOS color tag dots, and floating tag popover.
@MainActor
final class SidebarViewController: NSViewController {
    weak var popoverHostView: NSView?
    var onSelectCategory: ((CardCategory) -> Void)?
    var onOpenSettings: (() -> Void)?

    private struct SidebarTally {
        var total = 0
        var favorites = 0
        var byCategory: [ItemCategory: Int] = [:]
        var byTag: [String: Int] = [:]
        var tagColors: [String: TagColor] = [:]
        var sortedTags: [String] = []

        func count(for category: CardCategory) -> Int {
            switch category {
            case .all: total
            case .favorites: favorites
            case .template(let cat): byCategory[cat] ?? 0
            case .tag(let tag): byTag[tag] ?? 0
            }
        }

        static func compute(from cards: [Card]) -> SidebarTally {
            var tally = SidebarTally()
            tally.total = cards.count
            for card in cards {
                if card.favorite { tally.favorites += 1 }
                for cat in card.itemCategory.visibleTemplateCategories {
                    tally.byCategory[cat, default: 0] += 1
                }
                if let tags = card.tags {
                    for tag in tags where !tag.isEmpty {
                        tally.byTag[tag, default: 0] += 1
                    }
                }
            }
            tally.tagColors = Card.tagColorPalette(from: cards)
            tally.sortedTags = tally.byTag.keys.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            return tally
        }

        func tagColor(for name: String) -> TagColor {
            tagColors[name] ?? .defaultColor
        }
    }

    private var isCollapsed = false
    private var collapseProgress: CGFloat = 0
    private var selectedCategory: CardCategory = .all
    private var cards: [Card] = []
    private var tally = SidebarTally()
    private var collapsedGroups: Set<SidebarGroup> = []
    private var isInteractionLocked = false

    private var rowViews: [CardCategory: SidebarItemRowView] = [:]
    private var groupHeaders: [SidebarGroupHeaderView] = []
    private var groupRows: [SidebarGroup: [SidebarItemRowView]] = [:]
    private var tagHeaderView: SidebarGroupHeaderView?
    private var tagSectionView: SidebarTagSectionView?
    private var tagPopoverOverlay: SidebarTagPopoverOverlay?
    private var renderedTags: [String] = []
    private var hasRenderedOnce = false
    private var scrollBoundsObserver: NSObjectProtocol?

    private let topHeader = NSView()
    private var topHeaderHeightConstraint: NSLayoutConstraint?
    private let expandedScroll = NSScrollView()
    private let expandedStack = NSStackView()
    private let expandedFooter = NSView()
    private let statusClipView = SoftFadeClipView(
        expandedWidth: 0,
        leadingFadeAtRest: 8,
        leadingFadeInMotion: 20,
        trailingFadeInMotion: 18
    )
    private let statusRowView = NSView()
    private let statusLabel = NSTextField(labelWithString: L10n.text("sidebar.local_vault"))
    private var statusLeadingConstraint: NSLayoutConstraint!
    private static let statusClipLeading: CGFloat = 6
    private static let statusExpandedOffset: CGFloat = 8
    private static let statusCollapsedOffset: CGFloat = -4
    private let settingsBtn = SidebarSettingsButton(title: L10n.text("action.settings"))
    private var settingsLeadingConstraint: NSLayoutConstraint!
    private var settingsWidthConstraint: NSLayoutConstraint!

    deinit {
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
        }
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        topHeader.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topHeader)

        configureScrollAndFooter(in: root)

        let topHeight = topHeader.heightAnchor.constraint(equalToConstant: VaultMetrics.toolbarHeight)
        topHeaderHeightConstraint = topHeight

        NSLayoutConstraint.activate([
            topHeader.topAnchor.constraint(equalTo: root.topAnchor),
            topHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topHeight
        ])
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        dismissTagPopover()
    }

    func setTopHeaderHeight(_ height: CGFloat) {
        if let topHeaderHeightConstraint, abs(topHeaderHeightConstraint.constant - height) > 0.25 {
            topHeaderHeightConstraint.constant = height
        }
    }

    private func configureScrollAndFooter(in root: NSView) {
        expandedScroll.drawsBackground = false
        expandedScroll.hasVerticalScroller = true
        expandedScroll.autohidesScrollers = true
        expandedScroll.scrollerStyle = .overlay
        expandedScroll.translatesAutoresizingMaskIntoConstraints = false
        expandedScroll.contentView.postsBoundsChangedNotifications = true
        scrollBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: expandedScroll.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismissTagPopover()
            }
        }

        let docView = FlippedDocumentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        expandedScroll.documentView = docView

        expandedStack.orientation = .vertical
        expandedStack.alignment = .leading
        expandedStack.spacing = 2
        expandedStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(expandedStack)

        root.addSubview(expandedScroll)

        expandedFooter.translatesAutoresizingMaskIntoConstraints = false
        expandedFooter.wantsLayer = true
        expandedFooter.layer?.masksToBounds = true
        root.addSubview(expandedFooter)

        let footerDivider = HairlineView(color: VaultColor.hairline)
        expandedFooter.addSubview(footerDivider)

        statusClipView.expandedWidth = expandedStatusClipWidth
        expandedFooter.addSubview(statusClipView)

        statusRowView.translatesAutoresizingMaskIntoConstraints = false
        statusRowView.wantsLayer = true
        statusClipView.addSubview(statusRowView)

        let statusDot = NSView()
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.layer?.backgroundColor = VaultColor.greenDot.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        statusLabel.textColor = VaultColor.inkTertiary
        statusLabel.lineBreakMode = .byClipping
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        statusRowView.addSubview(statusDot)
        statusRowView.addSubview(statusLabel)

        settingsBtn.toolTip = L10n.text("sidebar.settings")
        settingsBtn.onClick = { [weak self] in
            self?.dismissTagPopover()
            self?.onOpenSettings?()
        }
        expandedFooter.addSubview(settingsBtn)

        statusLeadingConstraint = statusRowView.leadingAnchor.constraint(
            equalTo: statusClipView.leadingAnchor,
            constant: Self.statusExpandedOffset
        )
        settingsLeadingConstraint = settingsBtn.leadingAnchor.constraint(
            equalTo: expandedFooter.leadingAnchor,
            constant: expandedSettingsLeading
        )
        settingsWidthConstraint = settingsBtn.widthAnchor.constraint(equalToConstant: settingsBtn.expandedWidth)

        let statusClipTrailing = statusClipView.trailingAnchor.constraint(equalTo: settingsBtn.leadingAnchor, constant: -4)
        statusClipTrailing.priority = .defaultHigh

        NSLayoutConstraint.activate([
            expandedScroll.topAnchor.constraint(equalTo: topHeader.bottomAnchor),
            expandedScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            expandedScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            expandedScroll.bottomAnchor.constraint(equalTo: expandedFooter.topAnchor),

            docView.topAnchor.constraint(equalTo: expandedScroll.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: expandedScroll.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: expandedScroll.contentView.trailingAnchor),

            expandedStack.topAnchor.constraint(equalTo: docView.topAnchor, constant: 8),
            expandedStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -12),
            expandedStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 10),
            expandedStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -10),

            expandedFooter.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            expandedFooter.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            expandedFooter.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            expandedFooter.heightAnchor.constraint(equalToConstant: VaultMetrics.sidebarFooterHeight),

            footerDivider.topAnchor.constraint(equalTo: expandedFooter.topAnchor),
            footerDivider.leadingAnchor.constraint(equalTo: expandedFooter.leadingAnchor, constant: 14),
            footerDivider.trailingAnchor.constraint(equalTo: expandedFooter.trailingAnchor, constant: -14),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            statusClipView.leadingAnchor.constraint(equalTo: expandedFooter.leadingAnchor, constant: Self.statusClipLeading),
            statusClipTrailing,
            statusClipView.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            statusClipView.topAnchor.constraint(equalTo: expandedFooter.topAnchor),
            statusClipView.bottomAnchor.constraint(equalTo: expandedFooter.bottomAnchor),

            statusLeadingConstraint,
            statusRowView.topAnchor.constraint(equalTo: statusClipView.topAnchor),
            statusRowView.bottomAnchor.constraint(equalTo: statusClipView.bottomAnchor),

            statusDot.leadingAnchor.constraint(equalTo: statusRowView.leadingAnchor),
            statusDot.centerYAnchor.constraint(equalTo: statusRowView.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 6),
            statusLabel.trailingAnchor.constraint(equalTo: statusRowView.trailingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: statusRowView.centerYAnchor),

            settingsLeadingConstraint,
            settingsWidthConstraint,
            settingsBtn.centerYAnchor.constraint(equalTo: expandedFooter.centerYAnchor),
            settingsBtn.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    private var expandedSettingsLeading: CGFloat {
        VaultMetrics.sidebarExpandedWidth - 8 - settingsBtn.expandedWidth
    }

    private var expandedStatusClipWidth: CGFloat {
        max(0, expandedSettingsLeading - 4 - Self.statusClipLeading)
    }

    // MARK: - Collapse / Expand Transition

    /// Updates semantic collapsed state (tooltips, hit-testing, group row visibility) immediately on toggle or interrupt.
    func setTargetCollapsed(_ collapsed: Bool) {
        let changed = (isCollapsed != collapsed)
        isCollapsed = collapsed
        if !collapsed {
            dismissTagPopover()
        }

        for header in groupHeaders {
            header.setTargetCollapsed(collapsed)
        }
        tagHeaderView?.setTargetCollapsed(collapsed)

        for row in rowViews.values {
            row.setTargetCollapsed(collapsed)
        }
        tagSectionView?.setTargetCollapsed(collapsed)

        if changed {
            syncGroupRowVisibility()
        }
    }

    /// Applies continuous transition progress (`0` = fully expanded, `1` = fully collapsed) in lockstep with the spring.
    func applyTransitionProgress(_ progress: CGFloat) {
        let p = SidebarProgressiveMath.clamp01(progress)
        collapseProgress = p

        statusLeadingConstraint.constant = SidebarProgressiveMath.lerp(Self.statusExpandedOffset, Self.statusCollapsedOffset, p)
        settingsLeadingConstraint.constant = SidebarProgressiveMath.lerp(expandedSettingsLeading, 10, p)
        settingsWidthConstraint.constant = SidebarProgressiveMath.lerp(settingsBtn.expandedWidth, 36, p)
        statusRowView.alphaValue = SidebarProgressiveMath.textAlpha(for: p)

        settingsBtn.applyTransitionProgress(p)

        for header in groupHeaders {
            header.applyTransitionProgress(p)
        }
        tagHeaderView?.applyTransitionProgress(p)

        for row in rowViews.values {
            row.applyTransitionProgress(p)
        }
        tagSectionView?.applyTransitionProgress(p)
    }

    private func syncGroupRowVisibility() {
        for (group, rows) in groupRows {
            // Collapsed icon rail always exposes every category icon while preserving the expanded group state.
            let shouldHide = !isCollapsed && collapsedGroups.contains(group)
            for row in rows where row.isHidden != shouldHide {
                row.isHidden = shouldHide
            }
        }
    }

    // MARK: - Data Updates

    func update(cards: [Card], selectedCategory: CardCategory) {
        let cardsChanged = (cards != self.cards)
        let selectionChanged = (selectedCategory != self.selectedCategory)
        if hasRenderedOnce && !cardsChanged && !selectionChanged {
            return
        }

        if cardsChanged {
            self.cards = cards
            self.tally = SidebarTally.compute(from: cards)
        }
        self.selectedCategory = selectedCategory
        let tags = tally.sortedTags
        let animateSelection = hasRenderedOnce

        if hasRenderedOnce && tags == renderedTags {
            for (category, row) in rowViews {
                row.update(count: tally.count(for: category), isSelected: selectedCategory == category, animated: animateSelection)
                if case .tag(let tag) = category {
                    row.updateTagColor(tally.tagColor(for: tag))
                }
            }
            tagSectionView?.updateSelection(
                selectedCategory: selectedCategory,
                counts: tally.byTag,
                tags: tags,
                tagColors: tally.tagColors
            )
            if let tagPopoverOverlay {
                tagPopoverOverlay.update(
                    tags: tags.map { ($0, tally.tagColor(for: $0), tally.byTag[$0] ?? 0) },
                    selectedCategory: selectedCategory
                )
            }
            return
        }

        dismissTagPopover()
        rebuildExpanded(tags: tags, animateSelection: animateSelection)
    }

    func setInteractionLocked(_ locked: Bool) {
        isInteractionLocked = locked
        if locked {
            dismissTagPopover()
        }
        settingsBtn.isHoverLocked = locked
        for header in groupHeaders {
            header.isInteractionLocked = locked
        }
        tagHeaderView?.isInteractionLocked = locked
        for row in rowViews.values {
            row.isInteractionLocked = locked
        }
        tagSectionView?.setInteractionLocked(locked)
        if locked {
            clearHoverStates()
        }
    }

    func clearHoverStates() {
        settingsBtn.clearHoverState()
        for row in rowViews.values {
            row.clearHover()
        }
        tagSectionView?.clearHover()
    }

    func dismissTagPopover() {
        guard let overlay = tagPopoverOverlay else { return }
        tagPopoverOverlay = nil
        overlay.dismiss()
        tagSectionView?.setPopoverOpen(false)
    }

    func refreshLocalization() {
        dismissTagPopover()
        let savedScrollOrigin = expandedScroll.contentView.bounds.origin
        statusLabel.stringValue = L10n.text("sidebar.local_vault")
        settingsBtn.updateTitle(L10n.text("action.settings"))
        settingsBtn.toolTip = L10n.text("sidebar.settings")
        statusClipView.expandedWidth = expandedStatusClipWidth
        rowViews.removeAll()
        rebuildExpanded(tags: tally.sortedTags, animateSelection: false)
        applyTransitionProgress(collapseProgress)
        expandedScroll.contentView.scroll(to: savedScrollOrigin)
        expandedScroll.reflectScrolledClipView(expandedScroll.contentView)
    }

    private func rebuildExpanded(tags: [String], animateSelection: Bool) {
        groupHeaders.removeAll()
        groupRows.removeAll()
        tagHeaderView = nil
        tagSectionView = nil

        expandedStack.arrangedSubviews.forEach {
            expandedStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        var activeCategories = Set<CardCategory>()

        // Top Smart Views: All Items & Favorites
        addExpandedRow(.all, animated: animateSelection, tracking: &activeCategories)
        addExpandedRow(.favorites, animated: animateSelection, tracking: &activeCategories)

        // Collapsible Combined Groups (keep rows mounted so toggling icon rail never changes scroll height)
        for group in SidebarGroup.allCases {
            addSpacer(8, to: expandedStack)
            let isGroupCollapsed = collapsedGroups.contains(group)
            let header = SidebarGroupHeaderView(title: group.title, collapsed: isGroupCollapsed)
            header.isInteractionLocked = isInteractionLocked
            header.setTargetCollapsed(isCollapsed)
            header.applyTransitionProgress(collapseProgress)
            header.onToggle = { [weak self, weak header] in
                guard let self, !self.isInteractionLocked, !self.isCollapsed else { return }
                let nowCollapsed: Bool
                if self.collapsedGroups.contains(group) {
                    self.collapsedGroups.remove(group)
                    nowCollapsed = false
                } else {
                    self.collapsedGroups.insert(group)
                    nowCollapsed = true
                }
                header?.setGroupCollapsed(nowCollapsed)
                self.syncGroupRowVisibility()
            }
            expandedStack.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: expandedStack.widthAnchor).isActive = true
            groupHeaders.append(header)

            var rowsForGroup: [SidebarItemRowView] = []
            for item in group.categories {
                let row = addExpandedRow(.template(item), animated: animateSelection, tracking: &activeCategories)
                row.isHidden = !isCollapsed && isGroupCollapsed
                rowsForGroup.append(row)
            }
            groupRows[group] = rowsForGroup
        }

        // Tags section with macOS Finder color dots and collapsed multi-dot popover trigger
        if !tags.isEmpty {
            addSpacer(8, to: expandedStack)
            let tagHeader = SidebarGroupHeaderView(title: L10n.text("sidebar.tags"), collapsed: false, collapsible: false)
            tagHeader.isInteractionLocked = isInteractionLocked
            tagHeader.setTargetCollapsed(isCollapsed)
            tagHeader.applyTransitionProgress(collapseProgress)
            expandedStack.addArrangedSubview(tagHeader)
            tagHeader.widthAnchor.constraint(equalTo: expandedStack.widthAnchor).isActive = true
            tagHeaderView = tagHeader

            var tagRows: [SidebarItemRowView] = []
            for tag in tags {
                let category = CardCategory.tag(tag)
                activeCategories.insert(category)
                let row = makeOrUpdateRow(category, showsIcon: true, animated: animateSelection)
                tagRows.append(row)
            }

            let section = SidebarTagSectionView(
                tagRows: tagRows,
                selectedCategory: selectedCategory,
                counts: tally.byTag,
                tags: tags,
                tagColors: tally.tagColors
            )
            section.setInteractionLocked(isInteractionLocked)
            section.setTargetCollapsed(isCollapsed)
            section.applyTransitionProgress(collapseProgress)
            section.onToggleTagPopover = { [weak self, weak section] anchorView in
                guard let self, let section else { return }
                self.toggleTagPopover(from: anchorView, section: section)
            }
            expandedStack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: expandedStack.widthAnchor).isActive = true
            tagSectionView = section
        }

        // Prune removed tag rows while keeping main category rows alive.
        for key in Array(rowViews.keys) {
            if case .tag = key, !activeCategories.contains(key) {
                rowViews.removeValue(forKey: key)
            }
        }

        renderedTags = tags
        hasRenderedOnce = true
    }

    @discardableResult
    private func addExpandedRow(_ category: CardCategory, animated: Bool, tracking active: inout Set<CardCategory>) -> SidebarItemRowView {
        active.insert(category)
        let row = makeOrUpdateRow(category, showsIcon: true, animated: animated)
        expandedStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: expandedStack.widthAnchor).isActive = true
        return row
    }

    private func makeOrUpdateRow(_ category: CardCategory, showsIcon: Bool, animated: Bool) -> SidebarItemRowView {
        let itemCount = tally.count(for: category)
        let resolvedTagColor: TagColor? = if case .tag(let name) = category {
            tally.tagColor(for: name)
        } else {
            nil
        }
        if let existing = rowViews[category], existing.showsIcon == showsIcon {
            existing.isInteractionLocked = isInteractionLocked
            existing.setTargetCollapsed(isCollapsed)
            existing.applyTransitionProgress(collapseProgress)
            existing.update(count: itemCount, isSelected: selectedCategory == category, animated: animated)
            if let resolvedTagColor {
                existing.updateTagColor(resolvedTagColor)
            }
            return existing
        }
        let row = SidebarItemRowView(
            category: category,
            count: itemCount,
            isSelected: selectedCategory == category,
            showsIcon: showsIcon,
            tagColor: resolvedTagColor
        )
        row.isInteractionLocked = isInteractionLocked
        row.setTargetCollapsed(isCollapsed)
        row.applyTransitionProgress(collapseProgress)
        row.onSelect = { [weak self] in
            self?.dismissTagPopover()
            self?.onSelectCategory?(category)
        }
        rowViews[category] = row
        return row
    }

    private func toggleTagPopover(from anchorView: NSView, section: SidebarTagSectionView) {
        guard !isInteractionLocked, isCollapsed else { return }
        if tagPopoverOverlay != nil {
            dismissTagPopover()
            return
        }
        guard let host = popoverHostView ?? view.window?.contentView else { return }
        let tags = tally.sortedTags
        guard !tags.isEmpty else { return }

        let anchorRectInHost = host.convert(anchorView.bounds, from: anchorView)
        let items = tags.map { ($0, tally.tagColor(for: $0), tally.byTag[$0] ?? 0) }
        let overlay = SidebarTagPopoverOverlay(
            tags: items,
            selectedCategory: selectedCategory,
            anchorRectInHost: anchorRectInHost
        )
        overlay.onSelectTag = { [weak self] tag in
            self?.dismissTagPopover()
            self?.onSelectCategory?(.tag(tag))
        }
        overlay.onDismiss = { [weak self] in
            self?.dismissTagPopover()
        }
        overlay.present(in: host)
        tagPopoverOverlay = overlay
        section.setPopoverOpen(true)
    }

    private func addSpacer(_ height: CGFloat, to stack: NSStackView) {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.heightAnchor.constraint(equalToConstant: height).isActive = true
        stack.addArrangedSubview(spacer)
    }
}

// MARK: - Supporting Sidebar Views

final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Clips horizontally sliding sidebar labels with soft feathered alpha edges during collapse/expand,
/// disengaging the mask at full expanded width so resting text renders natively with zero dimming.
private final class SoftFadeClipView: NSView {
    var expandedWidth: CGFloat {
        didSet {
            if abs(oldValue - expandedWidth) > 0.25 {
                needsLayout = true
            }
        }
    }
    private let leadingFadeAtRest: CGFloat
    private let leadingFadeInMotion: CGFloat
    private let trailingFadeInMotion: CGFloat

    private let maskLayer: CAGradientLayer = {
        let layer = CAGradientLayer()
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "colors": NSNull(),
            "locations": NSNull()
        ]
        return layer
    }()

    init(
        expandedWidth: CGFloat,
        leadingFadeAtRest: CGFloat,
        leadingFadeInMotion: CGFloat,
        trailingFadeInMotion: CGFloat
    ) {
        self.expandedWidth = expandedWidth
        self.leadingFadeAtRest = leadingFadeAtRest
        self.leadingFadeInMotion = leadingFadeInMotion
        self.trailingFadeInMotion = trailingFadeInMotion
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        maskLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    override func layout() {
        super.layout()
        updateFadeMask()
    }

    private func updateFadeMask() {
        guard let hostLayer = layer else { return }
        let width = bounds.width
        let shrink = max(0, expandedWidth - width)

        if shrink < 0.5 {
            if hostLayer.mask != nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                hostLayer.mask = nil
                CATransaction.commit()
            }
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if hostLayer.mask !== maskLayer {
            maskLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            hostLayer.mask = maskLayer
        }
        maskLayer.frame = bounds

        if width <= 0.5 {
            maskLayer.colors = [Self.alphaColor(0), Self.alphaColor(0)]
            maskLayer.locations = [0, 1]
            CATransaction.commit()
            return
        }

        let rampDistance = min(24, max(8, expandedWidth * 0.35))
        let rawT = min(1, shrink / rampDistance)
        let smoothT = rawT * rawT * (3 - 2 * rawT)

        let leadingFade = leadingFadeAtRest + (leadingFadeInMotion - leadingFadeAtRest) * smoothT
        let trailingFade = trailingFadeInMotion * smoothT
        let totalFade = leadingFade + trailingFade

        if totalFade >= width {
            let midFraction = totalFade > 0 ? (leadingFade / totalFade) : 0.5
            let peak = min(1, width / max(1, totalFade))
            maskLayer.colors = [
                Self.alphaColor(0),
                Self.alphaColor(peak * 0.22),
                Self.alphaColor(peak),
                Self.alphaColor(peak * 0.22),
                Self.alphaColor(0)
            ]
            maskLayer.locations = [
                0,
                NSNumber(value: Double(midFraction * 0.45)),
                NSNumber(value: Double(midFraction)),
                NSNumber(value: Double(midFraction + (1 - midFraction) * 0.55)),
                1
            ]
        } else {
            let lEnd = leadingFade / width
            let rStart = (width - trailingFade) / width
            let rSpan = 1 - rStart

            var colors: [CGColor] = [
                Self.alphaColor(0),
                Self.alphaColor(0.14),
                Self.alphaColor(0.66),
                Self.alphaColor(1)
            ]
            var locations: [NSNumber] = [
                0,
                NSNumber(value: Double(lEnd * 0.28)),
                NSNumber(value: Double(lEnd * 0.62)),
                NSNumber(value: Double(lEnd))
            ]

            if trailingFade > 0.5 {
                colors.append(contentsOf: [
                    Self.alphaColor(1),
                    Self.alphaColor(0.66),
                    Self.alphaColor(0.14),
                    Self.alphaColor(0)
                ])
                locations.append(contentsOf: [
                    NSNumber(value: Double(rStart)),
                    NSNumber(value: Double(rStart + rSpan * 0.38)),
                    NSNumber(value: Double(rStart + rSpan * 0.72)),
                    1
                ])
            } else {
                colors.append(Self.alphaColor(1))
                locations.append(1)
            }

            maskLayer.colors = colors
            maskLayer.locations = locations
        }
        CATransaction.commit()
    }

    private static func alphaColor(_ alpha: CGFloat) -> CGColor {
        CGColor(gray: 0, alpha: max(0, min(1, alpha)))
    }
}

private final class SidebarGroupHeaderView: NSView {
    var onToggle: (() -> Void)?
    var isInteractionLocked = false
    private let collapsible: Bool
    private var isCollapsedMode = false

    private let contentClipView = SoftFadeClipView(
        expandedWidth: VaultMetrics.sidebarExpandedWidth - 20,
        leadingFadeAtRest: 8,
        leadingFadeInMotion: 22,
        trailingFadeInMotion: 18
    )
    private let contentSlideView = NSView()
    private var contentLeadingConstraint: NSLayoutConstraint!
    private let dividerLine = HairlineView(color: VaultColor.hairline)
    private var chevronView: NSImageView?

    init(title: String, collapsed: Bool, collapsible: Bool = true) {
        self.collapsible = collapsible
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        dividerLine.alphaValue = 0
        addSubview(dividerLine)

        addSubview(contentClipView)

        contentSlideView.translatesAutoresizingMaskIntoConstraints = false
        contentSlideView.wantsLayer = true
        contentClipView.addSubview(contentSlideView)

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = VaultColor.inkTertiary
        label.lineBreakMode = .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        contentSlideView.addSubview(label)

        contentLeadingConstraint = contentSlideView.leadingAnchor.constraint(equalTo: contentClipView.leadingAnchor)

        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: 20),

            dividerLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            dividerLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            dividerLine.centerYAnchor.constraint(equalTo: centerYAnchor),
            dividerLine.heightAnchor.constraint(equalToConstant: 1),

            contentClipView.topAnchor.constraint(equalTo: topAnchor),
            contentClipView.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentClipView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentClipView.trailingAnchor.constraint(equalTo: trailingAnchor),

            contentLeadingConstraint,
            contentSlideView.topAnchor.constraint(equalTo: contentClipView.topAnchor),
            contentSlideView.bottomAnchor.constraint(equalTo: contentClipView.bottomAnchor),
            contentSlideView.widthAnchor.constraint(equalToConstant: VaultMetrics.sidebarExpandedWidth - 20),

            label.leadingAnchor.constraint(equalTo: contentSlideView.leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: contentSlideView.centerYAnchor)
        ]

        if collapsible {
            let chevron = NSImageView()
            chevron.contentTintColor = VaultColor.iconInk
            chevron.translatesAutoresizingMaskIntoConstraints = false
            contentSlideView.addSubview(chevron)
            chevronView = chevron
            updateChevronImage(collapsed: collapsed)

            constraints.append(contentsOf: [
                chevron.leadingAnchor.constraint(equalTo: contentSlideView.leadingAnchor, constant: 173),
                chevron.centerYAnchor.constraint(equalTo: contentSlideView.centerYAnchor),
                chevron.widthAnchor.constraint(equalToConstant: 11),
                chevron.heightAnchor.constraint(equalToConstant: 11)
            ])
        }

        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setGroupCollapsed(_ collapsed: Bool) {
        updateChevronImage(collapsed: collapsed)
    }

    private func updateChevronImage(collapsed: Bool) {
        chevronView?.image = (collapsed ? KubaiLineIcon.right : .down).image(size: 11)
    }

    func setTargetCollapsed(_ collapsed: Bool) {
        isCollapsedMode = collapsed
    }

    func applyTransitionProgress(_ progress: CGFloat) {
        contentLeadingConstraint.constant = SidebarProgressiveMath.lerp(0, -10, progress)
        dividerLine.alphaValue = SidebarProgressiveMath.dividerAlpha(for: progress)
        contentSlideView.alphaValue = SidebarProgressiveMath.textAlpha(for: progress)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard !isInteractionLocked, !isCollapsedMode else { return }
        if collapsible, bounds.contains(convert(event.locationInWindow, from: nil)) {
            onToggle?()
        }
    }
}

private final class SidebarItemRowView: NSView {
    let showsIcon: Bool
    var onSelect: (() -> Void)?
    var isInteractionLocked = false {
        didSet {
            if isInteractionLocked { clearHover() }
        }
    }

    private let category: CardCategory
    private var currentCount: Int
    private var isSelectedRow: Bool
    private var isCollapsedMode = false
    private var isHovered = false
    private var tracking: NSTrackingArea?

    private static let textClipLeading: CGFloat = 27
    private static let textExpandedOffset: CGFloat = 9
    private static let textCollapsedOffset: CGFloat = -4

    private let kubaiIconView: KubaiDuotoneIconView?
    private let tagDotView: TagColorDotView?
    private let textClipContainer = SoftFadeClipView(
        expandedWidth: VaultMetrics.sidebarExpandedWidth - 20 - SidebarItemRowView.textClipLeading,
        leadingFadeAtRest: SidebarItemRowView.textExpandedOffset,
        leadingFadeInMotion: 24,
        trailingFadeInMotion: 20
    )
    private let textSlideView = NSView()
    private var textLeadingConstraint: NSLayoutConstraint!
    private let titleLabel: NSTextField
    private let countLabel: NSTextField

    init(category: CardCategory, count: Int, isSelected: Bool, showsIcon: Bool = true, tagColor: TagColor? = nil) {
        self.category = category
        self.currentCount = count
        self.isSelectedRow = isSelected
        self.showsIcon = showsIcon
        self.kubaiIconView = showsIcon ? category.kubaiIconName.flatMap {
            KubaiDuotoneIconView(iconName: $0, accentColor: category.iconNSColor, initialSelected: isSelected)
        } : nil
        if showsIcon, case .tag = category {
            self.tagDotView = TagColorDotView(color: tagColor ?? .defaultColor, diameter: 10)
        } else {
            self.tagDotView = nil
        }
        self.titleLabel = NSTextField(labelWithString: category.title)
        self.countLabel = NSTextField(labelWithString: count > 0 ? "\(count)" : "")

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = false

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(category.displayTitle)

        addSubview(textClipContainer)

        textSlideView.translatesAutoresizingMaskIntoConstraints = false
        textSlideView.wantsLayer = true
        textClipContainer.addSubview(textSlideView)

        titleLabel.font = .systemFont(ofSize: 13, weight: isSelected ? .medium : .regular)
        titleLabel.textColor = VaultColor.ink
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        countLabel.textColor = VaultColor.inkTertiary
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        textSlideView.addSubview(titleLabel)
        textSlideView.addSubview(countLabel)

        textLeadingConstraint = textSlideView.leadingAnchor.constraint(
            equalTo: textClipContainer.leadingAnchor,
            constant: Self.textExpandedOffset
        )

        let clipLeading = textClipContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textClipLeading)
        clipLeading.priority = .init(999)
        let clipTrailing = textClipContainer.trailingAnchor.constraint(equalTo: trailingAnchor)
        clipTrailing.priority = .defaultHigh

        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: 28),

            clipLeading,
            clipTrailing,
            textClipContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            textClipContainer.topAnchor.constraint(equalTo: topAnchor),
            textClipContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            textLeadingConstraint,
            textSlideView.topAnchor.constraint(equalTo: textClipContainer.topAnchor),
            textSlideView.bottomAnchor.constraint(equalTo: textClipContainer.bottomAnchor),
            textSlideView.widthAnchor.constraint(equalToConstant: VaultMetrics.sidebarExpandedWidth - 20 - 36),

            titleLabel.leadingAnchor.constraint(equalTo: textSlideView.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: textSlideView.centerYAnchor),

            countLabel.trailingAnchor.constraint(equalTo: textSlideView.trailingAnchor, constant: -8),
            countLabel.centerYAnchor.constraint(equalTo: textSlideView.centerYAnchor)
        ]

        if showsIcon {
            if let kubaiIconView {
                addSubview(kubaiIconView)
                // Center inside both the 36pt collapsed pill (x=18) and the 56pt rail (10+18=28).
                constraints.append(contentsOf: [
                    kubaiIconView.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 18),
                    kubaiIconView.centerYAnchor.constraint(equalTo: centerYAnchor),
                    kubaiIconView.widthAnchor.constraint(equalToConstant: KubaiDuotoneIconView.viewSize),
                    kubaiIconView.heightAnchor.constraint(equalToConstant: KubaiDuotoneIconView.viewSize)
                ])
            } else if let tagDotView {
                addSubview(tagDotView)
                constraints.append(contentsOf: [
                    tagDotView.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 18),
                    tagDotView.centerYAnchor.constraint(equalTo: centerYAnchor),
                    tagDotView.widthAnchor.constraint(equalToConstant: 10),
                    tagDotView.heightAnchor.constraint(equalToConstant: 10)
                ])
            }
        }

        NSLayoutConstraint.activate(constraints)
        syncToolTip()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setTargetCollapsed(_ collapsed: Bool) {
        isCollapsedMode = collapsed
        syncToolTip()
    }

    func applyTransitionProgress(_ progress: CGFloat) {
        textLeadingConstraint.constant = SidebarProgressiveMath.lerp(Self.textExpandedOffset, Self.textCollapsedOffset, progress)
        textSlideView.alphaValue = SidebarProgressiveMath.textAlpha(for: progress)
    }

    func updateTagColor(_ color: TagColor) {
        tagDotView?.setColor(color)
    }

    func update(count: Int, isSelected: Bool, animated: Bool) {
        currentCount = count
        countLabel.stringValue = count > 0 ? "\(count)" : ""
        if isSelected != isSelectedRow {
            isSelectedRow = isSelected
            titleLabel.font = .systemFont(ofSize: 13, weight: isSelected ? .medium : .regular)
            needsDisplay = true
        }
        kubaiIconView?.setSelected(isSelected, animated: animated)
        syncToolTip()
    }

    private func syncToolTip() {
        let countText = currentCount > 0 ? L10n.format("list.items", currentCount) : nil
        setAccessibilityValue(countText)
        guard isCollapsedMode else {
            toolTip = nil
            return
        }
        if let countText {
            toolTip = "\(category.displayTitle) · \(countText)"
        } else {
            toolTip = category.displayTitle
        }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelectedRow {
                layer?.backgroundColor = VaultColor.sidebarRowSelection.cgColor
            } else if isHovered {
                layer?.backgroundColor = VaultColor.sidebarRowHover.cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isInteractionLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    func clearHover() {
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard !isInteractionLocked else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onSelect?()
            if let window, (!window.isKeyWindow || window.attachedSheet != nil) {
                isHovered = false
                needsDisplay = true
            } else if isSelectedRow {
                kubaiIconView?.replayForward()
            }
        }
    }
}

/// Hosts expanded color-tag rows and the collapsed Finder-dot popover trigger.
private final class SidebarTagSectionView: NSView {
    var onToggleTagPopover: ((NSView) -> Void)?

    private let expandedContainer = HitTestToggleView()
    private let compactButton = SidebarCompactTagsButton()

    init(
        tagRows: [SidebarItemRowView],
        selectedCategory: CardCategory,
        counts: [String: Int],
        tags: [String],
        tagColors: [String: TagColor]
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        expandedContainer.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.wantsLayer = true
        addSubview(expandedContainer)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.addSubview(stack)

        for row in tagRows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        compactButton.alphaValue = 0
        compactButton.isInteractive = false
        compactButton.onClick = { [weak self] in
            guard let self else { return }
            self.onToggleTagPopover?(self.compactButton)
        }
        addSubview(compactButton)

        NSLayoutConstraint.activate([
            expandedContainer.topAnchor.constraint(equalTo: topAnchor),
            expandedContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            expandedContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            expandedContainer.trailingAnchor.constraint(equalTo: trailingAnchor),

            stack.topAnchor.constraint(equalTo: expandedContainer.topAnchor),
            stack.bottomAnchor.constraint(equalTo: expandedContainer.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),

            compactButton.topAnchor.constraint(equalTo: topAnchor),
            compactButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            compactButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            compactButton.heightAnchor.constraint(equalToConstant: 28)
        ])

        updateSelection(selectedCategory: selectedCategory, counts: counts, tags: tags, tagColors: tagColors)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setTargetCollapsed(_ collapsed: Bool) {
        expandedContainer.isInteractive = !collapsed
        compactButton.isInteractive = collapsed
        if !collapsed {
            compactButton.clearHover()
        }
    }

    func applyTransitionProgress(_ progress: CGFloat) {
        expandedContainer.alphaValue = SidebarProgressiveMath.textAlpha(for: progress)
        compactButton.alphaValue = SidebarProgressiveMath.compactButtonAlpha(for: progress)
    }

    func updateSelection(
        selectedCategory: CardCategory,
        counts: [String: Int],
        tags: [String],
        tagColors: [String: TagColor]
    ) {
        if case .tag(let tag) = selectedCategory {
            compactButton.isSelectedTag = true
            compactButton.setTagColors([tagColors[tag] ?? .defaultColor])
            let itemCount = counts[tag] ?? 0
            compactButton.toolTip = itemCount > 0
                ? "\(tag) · \(L10n.format("list.items", itemCount))"
                : tag
        } else {
            compactButton.isSelectedTag = false
            var preview: [TagColor] = []
            for tag in tags {
                let color = tagColors[tag] ?? .defaultColor
                if !preview.contains(color) {
                    preview.append(color)
                    if preview.count == 3 { break }
                }
            }
            compactButton.setTagColors(preview.isEmpty ? [.defaultColor] : preview)
            compactButton.toolTip = L10n.text("sidebar.tags")
        }
    }

    func setPopoverOpen(_ open: Bool) {
        compactButton.isPopoverOpen = open
    }

    func setInteractionLocked(_ locked: Bool) {
        compactButton.isInteractionLocked = locked
    }

    func clearHover() {
        compactButton.clearHover()
    }
}

private final class HitTestToggleView: NSView {
    var isInteractive = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        isInteractive ? super.hitTest(point) : nil
    }
}

private final class SidebarCompactTagsButton: NSView {
    var onClick: (() -> Void)?
    var isInteractive = false
    var isInteractionLocked = false {
        didSet {
            if isInteractionLocked { clearHover() }
        }
    }
    var isSelectedTag = false { didSet { needsDisplay = true } }
    var isPopoverOpen = false { didSet { needsDisplay = true } }

    private let dotsCluster = TagColorDotsClusterView(dotDiameter: 8.5, step: 4.5, ringWidth: 1.2)
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.text("sidebar.tags"))

        addSubview(dotsCluster)
        NSLayoutConstraint.activate([
            dotsCluster.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            dotsCluster.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func setTagColors(_ colors: [TagColor]) {
        dotsCluster.configure(colors: colors)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isInteractive ? super.hitTest(point) : nil
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelectedTag || isPopoverOpen {
                layer?.backgroundColor = VaultColor.sidebarRowSelection.cgColor
            } else if isHovered {
                layer?.backgroundColor = VaultColor.sidebarRowHover.cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
            dotsCluster.updateAppearance(ringColor: VaultColor.sidebarBg)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isInteractive, !isInteractionLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    func clearHover() {
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard isInteractive, !isInteractionLocked else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }
}

/// Settings button that keeps a fixed 18pt gear icon and smoothly slides/clips its label during rail collapse.
private final class SidebarSettingsButton: NSControl {
    var onClick: (() -> Void)?
    var isHoverLocked = false {
        didSet {
            if isHoverLocked { clearHoverState() }
        }
    }
    private(set) var expandedWidth: CGFloat

    private static let labelClipLeading: CGFloat = 27
    private static let labelExpandedOffset: CGFloat = 5
    private static let labelCollapsedOffset: CGFloat = -5

    private let iconView = NSImageView()
    private let labelClipView = SoftFadeClipView(
        expandedWidth: 0,
        leadingFadeAtRest: SidebarSettingsButton.labelExpandedOffset,
        leadingFadeInMotion: 16,
        trailingFadeInMotion: 12
    )
    private let titleLabel: NSTextField
    private var labelLeadingConstraint: NSLayoutConstraint!
    private var tracking: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(title: String) {
        titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = VaultColor.inkSecondary
        titleLabel.lineBreakMode = .byClipping
        titleLabel.wantsLayer = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let textWidth = ceil(titleLabel.intrinsicContentSize.width)
        self.expandedWidth = max(64, 33 + textWidth + 9)

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        focusRingType = .none

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)

        iconView.image = KubaiLineIcon.settings.image(size: 18)
        iconView.contentTintColor = VaultColor.iconInk
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        labelClipView.expandedWidth = max(0, expandedWidth - Self.labelClipLeading - 4)
        addSubview(labelClipView)
        labelClipView.addSubview(titleLabel)

        labelLeadingConstraint = titleLabel.leadingAnchor.constraint(
            equalTo: labelClipView.leadingAnchor,
            constant: Self.labelExpandedOffset
        )
        let clipLeading = labelClipView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.labelClipLeading)
        clipLeading.priority = .init(999)
        let clipTrailing = labelClipView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        clipTrailing.priority = .defaultHigh

        NSLayoutConstraint.activate([
            // Center gear at x=18 so it aligns exactly with all category icons in the 36pt collapsed button.
            iconView.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 19),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            clipLeading,
            clipTrailing,
            labelClipView.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            labelClipView.topAnchor.constraint(equalTo: topAnchor),
            labelClipView.bottomAnchor.constraint(equalTo: bottomAnchor),

            labelLeadingConstraint,
            titleLabel.centerYAnchor.constraint(equalTo: labelClipView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func updateTitle(_ title: String) {
        titleLabel.stringValue = title
        setAccessibilityLabel(title)
        let textWidth = ceil(titleLabel.intrinsicContentSize.width)
        expandedWidth = max(64, 33 + textWidth + 9)
        labelClipView.expandedWidth = max(0, expandedWidth - Self.labelClipLeading - 4)
    }

    func applyTransitionProgress(_ progress: CGFloat) {
        labelLeadingConstraint.constant = SidebarProgressiveMath.lerp(Self.labelExpandedOffset, Self.labelCollapsedOffset, progress)
        titleLabel.alphaValue = SidebarProgressiveMath.textAlpha(for: progress)
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconView.contentTintColor = VaultColor.iconInk
            titleLabel.textColor = VaultColor.inkSecondary
            if isPressed {
                layer?.backgroundColor = VaultColor.hoverFill.cgColor
            } else if isHovered {
                layer?.backgroundColor = VaultColor.sidebarRowHover.cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    // The image and label are decorative. Route their clicks to the button.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHoverLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHoverLocked else { return }
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if !isHoverLocked, inside {
            onClick?()
        }
    }

    func clearHoverState() {
        if isHovered || isPressed {
            isHovered = false
            isPressed = false
            needsDisplay = true
        }
    }
}

// MARK: - Prototype-Style Collapsed Tag Popover Overlay

/// In-window floating tag picker matching the prototype card geometry (`left: 64pt`, `width: 204pt`),
/// staying inside the screen-capture-protected main window with full keyboard and click-outside dismissal.
@MainActor
private final class SidebarTagPopoverOverlay: NSView {
    var onSelectTag: ((String) -> Void)?
    var onDismiss: (() -> Void)?

    private var tags: [(name: String, color: TagColor, count: Int)]
    private var selectedCategory: CardCategory
    private let anchorRectInHost: NSRect
    private weak var previousFirstResponder: NSResponder?

    private let cardView = TagPopoverCardView()
    private let titleLabel = NSTextField(labelWithString: L10n.text("sidebar.tags"))
    private let scrollView = NSScrollView()
    private let listStack = NSStackView()
    private var optionRows: [SidebarTagPopoverRowView] = []
    private var highlightedIndex: Int?
    private var cardTopConstraint: NSLayoutConstraint!
    private var listHeightConstraint: NSLayoutConstraint!

    private static let cardWidth: CGFloat = 204
    private static let rowHeight: CGFloat = 30
    private static let maxListHeight: CGFloat = 280

    override var acceptsFirstResponder: Bool { true }

    init(tags: [(name: String, color: TagColor, count: Int)], selectedCategory: CardCategory, anchorRectInHost: NSRect) {
        self.tags = tags
        self.selectedCategory = selectedCategory
        self.anchorRectInHost = anchorRectInHost
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        configureCard()
        rebuildRows()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configureCard() {
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = VaultColor.inkTertiary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(titleLabel)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedDocumentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = docView

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 2
        listStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(listStack)
        cardView.addSubview(scrollView)

        listHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: desiredListHeight)
        cardTopConstraint = cardView.topAnchor.constraint(equalTo: topAnchor, constant: 12)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: VaultMetrics.sidebarCollapsedWidth + 8),
            cardView.widthAnchor.constraint(equalToConstant: Self.cardWidth),
            cardTopConstraint,

            titleLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 11),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 15),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -15),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -6),
            listHeightConstraint,

            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),

            listStack.topAnchor.constraint(equalTo: docView.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            listStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor)
        ])
    }

    private var desiredListHeight: CGFloat {
        let count = max(1, tags.count)
        let natural = CGFloat(count) * Self.rowHeight + CGFloat(max(0, count - 1)) * 2
        return min(Self.maxListHeight, natural)
    }

    private func rebuildRows() {
        optionRows.removeAll()
        listStack.arrangedSubviews.forEach {
            listStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for (index, item) in tags.enumerated() {
            let isSelected = (selectedCategory == .tag(item.name))
            let row = SidebarTagPopoverRowView(name: item.name, color: item.color, count: item.count, isSelected: isSelected)
            row.onSelect = { [weak self] in
                self?.onSelectTag?(item.name)
            }
            row.onHover = { [weak self] hovering in
                guard let self else { return }
                if hovering {
                    self.setHighlightedIndex(index)
                } else if self.highlightedIndex == index {
                    self.setHighlightedIndex(nil)
                }
            }
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            optionRows.append(row)
        }
        listHeightConstraint.constant = desiredListHeight
    }

    func update(tags: [(name: String, color: TagColor, count: Int)], selectedCategory: CardCategory) {
        self.tags = tags
        self.selectedCategory = selectedCategory
        rebuildRows()
        if let superview {
            updateCardPosition(in: superview)
        }
    }

    func present(in host: NSView) {
        previousFirstResponder = host.window?.firstResponder
        host.addSubview(self, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: host.topAnchor),
            bottomAnchor.constraint(equalTo: host.bottomAnchor),
            leadingAnchor.constraint(equalTo: host.leadingAnchor),
            trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        updateCardPosition(in: host)
        host.window?.makeFirstResponder(self)

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            cardView.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                cardView.animator().alphaValue = 1
            }
        }
    }

    func dismiss() {
        let win = window
        let wasFirstResponder = (win?.firstResponder === self)
        let prev = previousFirstResponder
        removeFromSuperview()
        if wasFirstResponder, let win {
            win.makeFirstResponder(prev)
        }
    }

    private func updateCardPosition(in host: NSView) {
        // Estimate full card height (header + padding + scrollable list) and clamp inside window bounds.
        let estimatedCardHeight = 36 + desiredListHeight + 6
        let anchorTopFromHostTop = host.isFlipped
            ? anchorRectInHost.minY
            : (host.bounds.height - anchorRectInHost.maxY)
        let maxTop = max(8, host.bounds.height - estimatedCardHeight - 12)
        cardTopConstraint.constant = min(max(8, anchorTopFromHostTop), maxTop)
    }

    private func setHighlightedIndex(_ index: Int?) {
        highlightedIndex = index
        for (idx, row) in optionRows.enumerated() {
            row.isHighlighted = (idx == index)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(pt) {
            onDismiss?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(pt) {
            onDismiss?()
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Escape
            onDismiss?()
        case 125: // Down arrow
            guard !tags.isEmpty else { return }
            let next = highlightedIndex.map { ($0 + 1) % tags.count } ?? 0
            setHighlightedIndex(next)
            optionRows[next].scrollToVisible(optionRows[next].bounds)
        case 126: // Up arrow
            guard !tags.isEmpty else { return }
            let next = highlightedIndex.map { ($0 - 1 + tags.count) % tags.count } ?? (tags.count - 1)
            setHighlightedIndex(next)
            optionRows[next].scrollToVisible(optionRows[next].bounds)
        case 36, 49, 76: // Return, Space, Enter
            if let idx = highlightedIndex, tags.indices.contains(idx) {
                onSelectTag?(tags[idx].name)
            }
        default:
            super.keyDown(with: event)
        }
    }
}

private final class TagPopoverCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        layer?.masksToBounds = false
        shadow = NSShadow()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = VaultColor.cardBg.cgColor
            layer?.borderColor = VaultColor.cardBorder.cgColor
            layer?.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.42 : 0.16).cgColor
        }
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -6)
    }
}

private final class SidebarTagPopoverRowView: NSView {
    var onSelect: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var isHighlighted = false { didSet { needsDisplay = true } }

    private let isSelectedRow: Bool
    private var tracking: NSTrackingArea?

    init(name: String, color: TagColor, count: Int, isSelected: Bool) {
        self.isSelectedRow = isSelected
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5

        let colorDot = TagColorDotView(color: color, diameter: 9.5)
        let titleLabel = NSTextField(labelWithString: name)
        titleLabel.font = .systemFont(ofSize: 12, weight: isSelected ? .medium : .regular)
        titleLabel.textColor = VaultColor.ink
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let countLabel = NSTextField(labelWithString: count > 0 ? "\(count)" : "")
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        countLabel.textColor = VaultColor.inkTertiary
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(colorDot)
        addSubview(titleLabel)
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),

            colorDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            colorDot.centerYAnchor.constraint(equalTo: centerYAnchor),
            colorDot.widthAnchor.constraint(equalToConstant: 9.5),
            colorDot.heightAnchor.constraint(equalToConstant: 9.5),

            titleLabel.leadingAnchor.constraint(equalTo: colorDot.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelectedRow {
                layer?.backgroundColor = VaultColor.sidebarRowSelection.cgColor
            } else if isHighlighted {
                layer?.backgroundColor = VaultColor.sidebarRowHover.cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onSelect?()
        }
    }
}
