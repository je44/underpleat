import AppKit
import QuartzCore

/// Visual and interactive lock state for the middle item list while the right-side editor is active.
enum CardListLockMode: Equatable {
    case unlocked
    case adding
    case editing

    var isLocked: Bool { self != .unlocked }
}

/// Native AppKit middle item list implementing Scheme B:
/// - In "All Items": explicit "Linked Groups" (auto-folded physical card stacks with right-side expand button
///   & inertial/rubber-band spring physics) + inset divider + "Standalone Items" (borderless 56pt flat rows
///   with stationary 0.5pt text-aligned hairlines that hide only on selection).
/// - In specific categories/tags/favorites: flat borderless rows with the same crisp hairline rhythm.
/// - Never intercepts `scrollWheel` — vertical scrolling stays 100% native `NSScrollView`.
@MainActor
final class CardListViewController: NSViewController {
    private static let lockBannerHeight: CGFloat = 30
    private static let lockedHeaderAlpha: CGFloat = 0.55
    private static let lockedContentAlpha: CGFloat = 0.46

    var onSelectCard: ((UUID?) -> Void)?
    var onClearSearch: (() -> Void)?
    var onMergeCards: ((UUID, UUID) -> Void)?
    var onDetachCard: ((UUID) -> Void)?
    var onPromoteCover: ((UUID) -> Void)?

    private var presentation = CardListPresentation(
        stacks: [],
        singles: [],
        showSections: false,
        totalVisibleCount: 0,
        visibleCardIDs: [],
        parentAnchorByChildID: [:]
    )
    private var selectedCardID: UUID?
    private var category: CardCategory = .all
    private var privacy: VaultPrivacy = .masked
    private var searchQuery = ""
    private var lockMode: CardListLockMode = .unlocked
    private var tagColorPalette: [String: TagColor] = [:]
    private var isModalLocked = false
    private var isEditing: Bool { lockMode.isLocked }
    private var isRowHoverLocked: Bool { isEditing || isModalLocked }
    private var effectiveSelectedID: UUID? { lockMode == .adding ? nil : selectedCardID }
    private var lockAnimationToken: UInt64 = 0
    private var hasLoadedOnce = false
    private var isInitialLoading = false
    private var initialLoadingToken: UInt64 = 0

    // Persistent expand state & per-stack spring physics (keyed by anchor card ID)
    private var expandedAnchorIDs: Set<UUID> = []
    private var stackPhysics: [UUID: CardStackPhysicsState] = [:]
    private var autoScrollTargetY: CGFloat? {
        didSet { autoScrollPositionY = nil }
    }
    // Keep the integrator continuous while presenting scroll positions on the backing pixel grid.
    private var autoScrollPositionY: CGFloat?
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var lastPhysicsTimestamp: CFTimeInterval = 0

    // Scheme B manual peer-group drag, hover-intent, magnetic snap & local-frame FLIP state
    private var dragSession = ManualDragSession()
    private var flipSprings: [UUID: FlipTranslationSpring] = [:]
    private var childFlipSprings: [UUID: ChildFlipSpring] = [:]
    private var sectionFlipSprings: [Int: SectionFlipSpring] = [:]
    private var targetSprings: [UUID: TargetScaleSpring] = [:]
    private var pendingSharedSnapshot: SharedTransitionSnapshot?
    private var placeholderSlotView: ManualPlaceholderSlotView?
    private var floatingCardView: ManualFloatingCardView?
    private var detachDropZoneView: ManualDetachDropZoneView?
    private let dragToastView = ManualDragToastView()

    private var canStartManualDrag: Bool {
        guard !isRowHoverLocked, searchQuery.isEmpty else { return false }
        switch category {
        case .all, .template: return true
        case .favorites, .tag: return false
        }
    }

    // Live subviews inside flipped document view
    private var linkedSectionHeader: ListSectionHeaderView?
    private var sectionDividerView: ListSectionDividerView?
    private var standaloneSectionHeader: ListSectionHeaderView?
    private var stackViewsByAnchorID: [UUID: CardStackGroupView] = [:]
    private var orderedStackViews: [CardStackGroupView] = []
    private var singleRowViewsByCardID: [UUID: CardFlatRowView] = [:]
    private var orderedSingleRowViews: [CardFlatRowView] = []
    private var lastLayoutWidth: CGFloat = 0

    private let headerView = NSView()
    private let headerTitleStack = NSStackView()
    private let headerTagDot = TagColorDotView(color: .defaultColor, diameter: 10)
    private let titleField = NSTextField(labelWithString: "")
    private let countField = NSTextField(labelWithString: "")
    private let countSkeletonPill = SkeletonBlockView(cornerRadius: 4)
    private let lockBannerView = ListLockBannerView()
    private var lockBannerHeightConstraint: NSLayoutConstraint!
    private let scrollView = NSScrollView()
    private let documentView = FlippedListDocumentView()
    private let emptyView = NSStackView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyActionBtn = FlatActionButton(title: "")
    private let skeletonListView = CardListSkeletonListView()
    private let lockScrimView = ListLockScrimView()
    private let rightDivider = HairlineView()

    deinit {
        displayLink?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        headerView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerView)

        titleField.font = .systemFont(ofSize: 14.5, weight: .semibold)
        titleField.textColor = VaultColor.ink
        titleField.lineBreakMode = .byTruncatingTail
        titleField.translatesAutoresizingMaskIntoConstraints = false

        countField.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        countField.textColor = VaultColor.inkTertiary
        countField.alignment = .right
        countField.setContentHuggingPriority(.required, for: .horizontal)
        countField.setContentCompressionResistancePriority(.required, for: .horizontal)
        countField.translatesAutoresizingMaskIntoConstraints = false

        countSkeletonPill.isHidden = true
        countSkeletonPill.alphaValue = 0

        headerTagDot.isHidden = true

        headerTitleStack.orientation = .horizontal
        headerTitleStack.alignment = .centerY
        headerTitleStack.spacing = 7
        headerTitleStack.translatesAutoresizingMaskIntoConstraints = false
        headerTitleStack.addArrangedSubview(headerTagDot)
        headerTitleStack.addArrangedSubview(titleField)

        headerView.addSubview(headerTitleStack)
        headerView.addSubview(countField)
        headerView.addSubview(countSkeletonPill)

        lockBannerView.translatesAutoresizingMaskIntoConstraints = false
        lockBannerView.isHidden = true
        lockBannerView.alphaValue = 0
        root.addSubview(lockBannerView)

        documentView.wantsLayer = true
        documentView.onBackgroundClick = { [weak self] in
            self?.handleEmptyBackgroundClick()
        }

        scrollView.documentView = documentView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.postsBoundsChangedNotifications = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        configureEmptyState(in: root)

        skeletonListView.translatesAutoresizingMaskIntoConstraints = false
        skeletonListView.isHidden = true
        skeletonListView.alphaValue = 0
        root.addSubview(skeletonListView)

        lockScrimView.translatesAutoresizingMaskIntoConstraints = false
        lockScrimView.isHidden = true
        lockScrimView.alphaValue = 0
        lockScrimView.onBlockedClick = { [weak self] in
            self?.lockBannerView.pulseNotice()
        }
        root.addSubview(lockScrimView)

        dragToastView.isHidden = true
        dragToastView.alphaValue = 0
        root.addSubview(dragToastView)

        root.addSubview(rightDivider)

        lockBannerHeightConstraint = lockBannerView.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: root.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -0.5),
            headerView.heightAnchor.constraint(equalToConstant: 40),

            headerTitleStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
            headerTitleStack.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -8),
            headerTitleStack.trailingAnchor.constraint(lessThanOrEqualTo: countField.leadingAnchor, constant: -8),

            countField.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -14),
            countField.lastBaselineAnchor.constraint(equalTo: titleField.lastBaselineAnchor),

            countSkeletonPill.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -14),
            countSkeletonPill.centerYAnchor.constraint(equalTo: titleField.centerYAnchor),
            countSkeletonPill.widthAnchor.constraint(equalToConstant: 44),
            countSkeletonPill.heightAnchor.constraint(equalToConstant: 11),

            lockBannerView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            lockBannerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lockBannerView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -0.5),
            lockBannerHeightConstraint,

            scrollView.topAnchor.constraint(equalTo: lockBannerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -0.5),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            skeletonListView.topAnchor.constraint(equalTo: lockBannerView.bottomAnchor),
            skeletonListView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            skeletonListView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -0.5),
            skeletonListView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            lockScrimView.topAnchor.constraint(equalTo: lockBannerView.bottomAnchor),
            lockScrimView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lockScrimView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -0.5),
            lockScrimView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            dragToastView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            dragToastView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10.5),
            dragToastView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),

            rightDivider.topAnchor.constraint(equalTo: root.topAnchor),
            rightDivider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            rightDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rightDivider.widthAnchor.constraint(equalToConstant: 0.5)
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowFocusChanged),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowFocusChanged),
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userStartedLiveScroll),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scrollView
        )
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let viewportWidth = scrollView.contentView.bounds.width
        if viewportWidth > 1, abs(viewportWidth - lastLayoutWidth) > 0.25 {
            lastLayoutWidth = viewportWidth
            layoutDocumentSubviews()
        }
    }

    private func configureEmptyState(in root: NSView) {
        let iconWrap = NSView()
        iconWrap.wantsLayer = true
        iconWrap.layer?.cornerRadius = 10
        iconWrap.layer?.backgroundColor = VaultColor.pillBg.cgColor
        iconWrap.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = KubaiLineIcon.search.image(size: 21)
        icon.contentTintColor = VaultColor.iconInk
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.addSubview(icon)

        emptyTitle.font = .systemFont(ofSize: 13.5, weight: .medium)
        emptyTitle.textColor = VaultColor.ink
        emptyTitle.alignment = .center

        emptyActionBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        emptyActionBtn.cornerRadius = 6

        emptyView.orientation = .vertical
        emptyView.alignment = .centerX
        emptyView.spacing = 8
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.addArrangedSubview(iconWrap)
        emptyView.addArrangedSubview(emptyTitle)
        emptyView.addArrangedSubview(emptyActionBtn)
        emptyView.setCustomSpacing(12, after: emptyTitle)
        emptyView.isHidden = true
        root.addSubview(emptyView)

        NSLayoutConstraint.activate([
            iconWrap.widthAnchor.constraint(equalToConstant: 40),
            iconWrap.heightAnchor.constraint(equalToConstant: 40),
            icon.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),

            emptyView.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -10),
            emptyView.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 20),
            emptyView.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20)
        ])
    }

    // MARK: - Public Update API

    func update(
        presentation newPresentation: CardListPresentation,
        selectedID: UUID?,
        category: CardCategory,
        privacy: VaultPrivacy,
        searchQuery: String,
        lockMode: CardListLockMode,
        tagColorPalette: [String: TagColor] = [:]
    ) {
        let normalizedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousCategory = self.category
        let previousLockMode = self.lockMode
        let shouldAnimateLock = hasLoadedOnce && previousLockMode != lockMode

        self.presentation = newPresentation
        self.selectedCardID = selectedID
        self.category = category
        self.privacy = privacy
        self.searchQuery = normalizedQuery
        self.lockMode = lockMode
        self.tagColorPalette = tagColorPalette
        self.hasLoadedOnce = true

        updateHeaderTitle()
        countField.stringValue = formattedItemCount(newPresentation.totalVisibleCount)
        updateEmptyStateContent(hasSearchQuery: !normalizedQuery.isEmpty)
        applyLockPresentation(animated: shouldAnimateLock)

        let isEmpty = newPresentation.isEmpty
        scrollView.isHidden = isEmpty
        emptyView.isHidden = !isEmpty
        if isInitialLoading {
            scrollView.alphaValue = 0
            emptyView.alphaValue = 0
        } else {
            emptyView.alphaValue = isEditing ? Self.lockedContentAlpha : 1
        }

        if previousCategory != category || lockMode.isLocked {
            cancelManualDragIfActive(silent: true)
            clearAllManualTransitions()
        }

        if previousCategory != category {
            autoScrollTargetY = nil
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        rebuildOrSyncViews()
        layoutDocumentSubviews()

        if let snapshot = pendingSharedSnapshot {
            pendingSharedSnapshot = nil
            applySharedElementTransitions(from: snapshot)
        }
    }

    /// Expands the parent stack containing `cardID` (if folded) and scrolls it into view.
    func revealCardIfFolded(_ cardID: UUID, animated: Bool) {
        if let anchorID = presentation.parentAnchorByChildID[cardID], !expandedAnchorIDs.contains(anchorID) {
            toggleStack(anchorID: anchorID, forceExpanded: true, initialVelocity: 0, animated: animated)
            if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                scrollCardIntoView(cardID)
            }
            return
        }
        scrollCardIntoView(cardID)
    }

    func setInitialLoading(_ loading: Bool, rowCount: Int, animated: Bool) {
        initialLoadingToken &+= 1
        let token = initialLoadingToken
        isInitialLoading = loading

        if loading {
            let targetRows = rowCount > 0 ? min(rowCount, 10) : 4
            skeletonListView.configure(rowCount: targetRows)
            skeletonListView.isHidden = false
            skeletonListView.alphaValue = 1
            skeletonListView.startAnimating()

            countSkeletonPill.isHidden = false
            countSkeletonPill.alphaValue = 1
            countSkeletonPill.startAnimating()
            countField.alphaValue = 0

            scrollView.alphaValue = 0
            emptyView.alphaValue = 0
            return
        }

        let targetContentAlpha: CGFloat = isEditing ? Self.lockedContentAlpha : 1
        let isEmpty = presentation.isEmpty
        scrollView.isHidden = isEmpty
        emptyView.isHidden = !isEmpty

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                skeletonListView.animator().alphaValue = 0
                countSkeletonPill.animator().alphaValue = 0
                countField.animator().alphaValue = 1
                scrollView.animator().alphaValue = targetContentAlpha
                emptyView.animator().alphaValue = targetContentAlpha
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.initialLoadingToken == token, !self.isInitialLoading else { return }
                    self.skeletonListView.stopAnimating()
                    self.skeletonListView.isHidden = true
                    self.countSkeletonPill.stopAnimating()
                    self.countSkeletonPill.isHidden = true
                }
            })
        } else {
            skeletonListView.stopAnimating()
            skeletonListView.alphaValue = 0
            skeletonListView.isHidden = true
            countSkeletonPill.stopAnimating()
            countSkeletonPill.alphaValue = 0
            countSkeletonPill.isHidden = true
            countField.alphaValue = 1
            scrollView.alphaValue = targetContentAlpha
            emptyView.alphaValue = targetContentAlpha
        }
    }

    func setModalLocked(_ locked: Bool) {
        guard isModalLocked != locked else { return }
        isModalLocked = locked
        emptyActionBtn.isHoverLocked = locked
        refreshVisibleSelectionStyles()
    }

    func refreshLocalization() {
        lockScrimView.refreshLocalization()
        if lockMode.isLocked {
            lockBannerView.configure(for: lockMode)
        }
        updateHeaderTitle()
        countField.stringValue = formattedItemCount(presentation.totalVisibleCount)
        updateEmptyStateContent(hasSearchQuery: !searchQuery.isEmpty)
        rebuildOrSyncViews()
        layoutDocumentSubviews()
    }

    private func updateHeaderTitle() {
        titleField.stringValue = category.displayTitle
        if case .tag(let tag) = category {
            headerTagDot.setColor(tagColorPalette[tag] ?? .defaultColor)
            headerTagDot.isHidden = false
        } else {
            headerTagDot.isHidden = true
        }
    }

    // MARK: - View Construction & Synchronization

    private func formattedItemCount(_ count: Int) -> String {
        count == 1 ? L10n.format("list.1_item", count) : L10n.format("list.items", count)
    }

    private func formattedGroupCount(_ count: Int) -> String {
        count == 1 ? L10n.format("list.section.1_group", count) : L10n.format("list.section.groups", count)
    }

    private func rowBadge(for card: Card, at now: Date) -> CardRowBadge {
        if let kind = card.expiryKind, let expiry = card.renewalExpiry {
            let badge = expiry.shortBadgeText(at: now)
            if !badge.isEmpty {
                let status = expiry.status(at: now, kind: kind)
                let tone: ExpiryBadgeTone = switch (kind, status) {
                case (_, .expired): .danger
                case (.phoneKeepAlive, _), (.subscription, .soon): .warning
                case (.subscription, .upcoming): .neutral
                }
                return .expiry(text: badge, tone: tone)
            }
        }
        if category == .template(.login) && card.itemCategory == .email {
            return .source(card.itemCategory.title)
        }
        return .none
    }

    private func rebuildOrSyncViews() {
        let now = Date.now
        let windowIsKey = view.window?.isKeyWindow ?? true
        let isFocused = !isEditing && windowIsKey
        let targetSelectedID = effectiveSelectedID

        // Prune physics state for anchors that no longer exist as stacks
        let activeAnchorIDs = Set(presentation.stacks.map(\.anchor.id))
        stackPhysics = stackPhysics.filter { activeAnchorIDs.contains($0.key) }

        // Section headers & divider (Scheme B)
        if presentation.showSections {
            let linkedHeader = linkedSectionHeader ?? {
                let h = ListSectionHeaderView()
                documentView.addSubview(h)
                linkedSectionHeader = h
                return h
            }()
            linkedHeader.isHidden = false
            let sectionTitle: String
            if presentation.stacks.contains(where: \.isManual) {
                sectionTitle = L10n.text("list.section.grouped_cards")
            } else {
                sectionTitle = L10n.text("list.section.linked_groups")
            }
            linkedHeader.configure(
                title: sectionTitle,
                countText: formattedGroupCount(presentation.stacks.count)
            )

            let divider = sectionDividerView ?? {
                let d = ListSectionDividerView()
                documentView.addSubview(d)
                sectionDividerView = d
                return d
            }()
            divider.isHidden = false

            let standaloneHeader = standaloneSectionHeader ?? {
                let h = ListSectionHeaderView()
                documentView.addSubview(h)
                standaloneSectionHeader = h
                return h
            }()
            standaloneHeader.isHidden = false
            standaloneHeader.configure(
                title: L10n.text("list.section.standalone_items"),
                countText: formattedItemCount(presentation.singles.count)
            )
        } else {
            linkedSectionHeader?.isHidden = true
            sectionDividerView?.isHidden = true
            standaloneSectionHeader?.isHidden = true
        }

        // Sync stack views
        var nextStackMap: [UUID: CardStackGroupView] = [:]
        var nextOrderedStacks: [CardStackGroupView] = []
        nextOrderedStacks.reserveCapacity(presentation.stacks.count)

        for group in presentation.stacks {
            let anchorID = group.anchor.id
            let isExpanded = group.forceExpanded || expandedAnchorIDs.contains(anchorID)
            let desiredTarget: CGFloat = isExpanded ? 1 : 0

            var phys = stackPhysics[anchorID] ?? CardStackPhysicsState(
                childCount: group.children.count,
                expanded: isExpanded
            )
            phys.syncChildCount(group.children.count)
            if !phys.isDragging && abs(phys.target - desiredTarget) > 0.01 {
                phys.snap(expanded: isExpanded)
            }
            stackPhysics[anchorID] = phys

            let stackView: CardStackGroupView
            if let existing = stackViewsByAnchorID[anchorID] {
                stackView = existing
            } else {
                stackView = CardStackGroupView()
                stackView.onSelectCard = { [weak self] cardID in
                    self?.handleSelectCard(cardID)
                }
                stackView.onToggleExpand = { [weak self] in
                    self?.toggleStack(anchorID: anchorID, forceExpanded: nil, initialVelocity: 0, animated: true)
                }
                stackView.onPeekExpand = { [weak self] in
                    self?.toggleStack(anchorID: anchorID, forceExpanded: true, initialVelocity: 0, animated: true)
                }
                stackView.onDragStart = { [weak self] in
                    self?.handleStackDragStart(anchorID: anchorID) ?? 0
                }
                stackView.onDragMove = { [weak self] startProg, dy in
                    self?.handleStackDragMove(anchorID: anchorID, startProgress: startProg, deltaY: dy)
                }
                stackView.onDragEnd = { [weak self] velocityPx in
                    self?.handleStackDragEnd(anchorID: anchorID, velocityPxPerSec: velocityPx)
                }
                stackView.onDetachChild = { [weak self] childID in
                    self?.handleDirectDetachChild(childID: childID)
                }
                stackView.onPromoteChild = { [weak self] childID in
                    self?.handleDirectPromoteCover(childID: childID)
                }
                stackView.onChildPointerDown = { [weak self] childID, event in
                    self?.handleChildPointerDown(anchorID: anchorID, childID: childID, event: event)
                }
                stackView.onChildPointerDragged = { [weak self] event in
                    self?.handleManualPointerDragged(event: event)
                }
                stackView.onChildPointerUp = { [weak self] event in
                    self?.handleManualPointerUp(event: event)
                }
                documentView.addSubview(stackView)
            }

            let anchorSubtitle = group.anchor.listSummary(
                privacy: privacy,
                showCategoryFallback: category.showsCategoryFallbackInList
            )
            let anchorBadge = rowBadge(for: group.anchor, at: now)
            let anchorTagColors = group.anchor.resolvedTagColors(using: tagColorPalette, limit: 3)
            let childModels = group.children.map { child in
                CardStackChildModel(
                    card: child,
                    subtitle: child.listSummary(privacy: privacy, showCategoryFallback: false),
                    badge: rowBadge(for: child, at: now),
                    tagColors: child.resolvedTagColors(using: tagColorPalette, limit: 3),
                    categoryTitle: child.itemCategory.title,
                    isSelected: child.id == targetSelectedID,
                    isManual: group.isManual
                )
            }

            stackView.configure(
                anchor: group.anchor,
                anchorSubtitle: anchorSubtitle,
                anchorBadge: anchorBadge,
                anchorTagColors: anchorTagColors,
                children: childModels,
                isManual: group.isManual,
                isExpanded: isExpanded,
                isAnimating: !phys.isSettled || phys.isDragging,
                isAnchorSelected: group.anchor.id == targetSelectedID,
                isFocused: isFocused,
                isLocked: isRowHoverLocked
            )

            nextStackMap[anchorID] = stackView
            nextOrderedStacks.append(stackView)
        }

        for (oldID, oldView) in stackViewsByAnchorID where nextStackMap[oldID] == nil {
            oldView.removeFromSuperview()
        }
        stackViewsByAnchorID = nextStackMap
        orderedStackViews = nextOrderedStacks

        // Sync standalone single row views (Scheme B: 0pt gap + stationary 0.5pt inset hairlines)
        var nextSingleMap: [UUID: CardFlatRowView] = [:]
        var nextOrderedSingles: [CardFlatRowView] = []
        nextOrderedSingles.reserveCapacity(presentation.singles.count)

        let totalSingles = presentation.singles.count
        for (idx, card) in presentation.singles.enumerated() {
            let rowView: CardFlatRowView
            if let existing = singleRowViewsByCardID[card.id] {
                rowView = existing
            } else {
                rowView = CardFlatRowView()
                rowView.onSelect = { [weak self] chosenID in
                    self?.handleSelectCard(chosenID)
                }
                rowView.onPointerDown = { [weak self] cardID, event in
                    self?.handleStandalonePointerDown(cardID: cardID, event: event)
                }
                rowView.onPointerDragged = { [weak self] event in
                    self?.handleManualPointerDragged(event: event)
                }
                rowView.onPointerUp = { [weak self] event in
                    self?.handleManualPointerUp(event: event)
                }
                documentView.addSubview(rowView)
            }

            let isSelected = card.id == targetSelectedID
            let isLast = idx == totalSingles - 1
            let isNextSelected = !isLast && presentation.singles[idx + 1].id == targetSelectedID
            let subtitle = card.listSummary(
                privacy: privacy,
                showCategoryFallback: category.showsCategoryFallbackInList
            )

            rowView.configure(
                card: card,
                subtitle: subtitle,
                badge: rowBadge(for: card, at: now),
                tagColors: card.resolvedTagColors(using: tagColorPalette, limit: 3),
                isSelected: isSelected,
                isFocused: isFocused,
                isLocked: isRowHoverLocked,
                hideBottomHairline: isLast || isSelected || isNextSelected
            )

            nextSingleMap[card.id] = rowView
            nextOrderedSingles.append(rowView)
        }

        for (oldID, oldView) in singleRowViewsByCardID where nextSingleMap[oldID] == nil {
            oldView.removeFromSuperview()
        }
        singleRowViewsByCardID = nextSingleMap
        orderedSingleRowViews = nextOrderedSingles
    }

    private func layoutDocumentSubviews() {
        let viewportWidth = max(scrollView.contentView.bounds.width, view.bounds.width - 0.5, 180)
        let contentWidth = max(120, viewportWidth - CardStackMetrics.horizontalInset * 2)
        let insetX = CardStackMetrics.horizontalInset
        let grid = CardListPixelGrid(view: view)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        var y = CardStackMetrics.topInset

        if presentation.showSections, let linkedHeader = linkedSectionHeader {
            grid.setFrame(of: linkedHeader, to: NSRect(x: insetX, y: y, width: contentWidth, height: CardStackMetrics.sectionHeadingHeight))
            y += CardStackMetrics.sectionHeadingHeight + CardStackMetrics.stackSpacing
        }

        for (idx, stackView) in orderedStackViews.enumerated() {
            let anchorID = stackView.anchorID
            let geom = stackPhysics[anchorID]?.geometry()
                ?? CardStackPhysicsState(childCount: stackView.childCount, expanded: stackView.isExpanded).geometry()
            grid.setFrame(of: stackView, to: NSRect(x: insetX, y: y, width: contentWidth, height: geom.totalHeight))
            stackView.applyGeometry(geom, width: stackView.bounds.width)
            y += geom.totalHeight
            if idx < orderedStackViews.count - 1 {
                y += CardStackMetrics.stackSpacing
            }
        }

        if presentation.showSections {
            y += CardStackMetrics.stackSpacing
            if let divider = sectionDividerView {
                grid.setFrame(of: divider, to: NSRect(x: insetX, y: y, width: contentWidth, height: CardStackMetrics.sectionDividerHeight))
                y += CardStackMetrics.sectionDividerHeight + CardStackMetrics.stackSpacing
            }
            if let standaloneHeader = standaloneSectionHeader {
                grid.setFrame(of: standaloneHeader, to: NSRect(x: insetX, y: y, width: contentWidth, height: CardStackMetrics.sectionHeadingHeight))
                y += CardStackMetrics.sectionHeadingHeight + CardStackMetrics.stackSpacing
            }
        } else if !orderedStackViews.isEmpty && !orderedSingleRowViews.isEmpty {
            y += CardStackMetrics.stackSpacing
        }

        // The detach target owns a real list slot; existing singles glide out of its way via FLIP.
        if let zone = detachDropZoneView {
            if orderedSingleRowViews.isEmpty { y += CardStackMetrics.stackSpacing }
            grid.setFrame(of: zone, to: NSRect(x: insetX, y: y, width: contentWidth, height: CardStackMetrics.childHeight))
            dragSession.detachZoneTop = zone.frame.minY
            y += CardStackMetrics.childHeight + CardStackMetrics.stackSpacing
        }

        // Scheme B standalone rows: strictly 0pt gap, locked 56pt height across rest/hover/selected
        for rowView in orderedSingleRowViews {
            grid.setFrame(of: rowView, to: NSRect(x: insetX, y: y, width: contentWidth, height: CardStackMetrics.singleRowHeight))
            y += CardStackMetrics.singleRowHeight
        }

        y += CardStackMetrics.bottomInset

        let minHeight = scrollView.contentView.bounds.height
        let targetDocSize = NSSize(width: viewportWidth, height: max(minHeight, y))
        grid.setFrame(of: documentView, to: NSRect(origin: .zero, size: targetDocSize))

        // Applying stack geometry must not reveal the source underneath its floating drag copy.
        if dragSession.phase == .dragging || dragSession.phase == .settling,
           case .child(let anchorID, _) = dragSession.kind, let card = dragSession.card {
            stackViewsByAnchorID[anchorID]?.setChildHiddenForDrag(
                cardID: card.id, hidden: dragSession.returnFocusProgress == 0)
        }
        updateDetachDropZoneVisibility()

        CATransaction.commit()
    }

    // MARK: - Selection, Stack Toggle & Drag Interactions

    private func handleSelectCard(_ cardID: UUID) {
        guard !isRowHoverLocked else { return }
        selectedCardID = cardID
        refreshVisibleSelectionStyles()
        onSelectCard?(cardID)
    }

    private func handleEmptyBackgroundClick() {
        guard !isRowHoverLocked, selectedCardID != nil else { return }
        selectedCardID = nil
        refreshVisibleSelectionStyles()
        onSelectCard?(nil)
    }

    private func toggleStack(
        anchorID: UUID,
        forceExpanded: Bool?,
        initialVelocity: CGFloat,
        animated: Bool
    ) {
        guard !isRowHoverLocked else { return }
        guard let stackView = stackViewsByAnchorID[anchorID] else { return }

        let currentlyExpanded = stackView.isExpanded
        let willExpand = forceExpanded ?? !currentlyExpanded
        if willExpand {
            expandedAnchorIDs.insert(anchorID)
        } else {
            expandedAnchorIDs.remove(anchorID)
        }

        var phys = stackPhysics[anchorID] ?? CardStackPhysicsState(
            childCount: stackView.childCount,
            expanded: currentlyExpanded
        )
        phys.syncChildCount(stackView.childCount)
        let reduceMotion = !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        phys.launch(expanded: willExpand, initialVelocity: initialVelocity, reduceMotion: reduceMotion)
        stackPhysics[anchorID] = phys

        stackView.setExpandedState(
            willExpand,
            isAnimating: !reduceMotion && !phys.isSettled,
            selectedCardID: effectiveSelectedID,
            isFocused: !isEditing && (view.window?.isKeyWindow ?? true),
            isLocked: isRowHoverLocked
        )

        if reduceMotion {
            layoutDocumentSubviews()
            return
        }

        ensureDisplayLinkRunning()

        // Gently inertial-scroll newly revealed cards into view if expanding near viewport bottom
        if willExpand {
            let finalHeight = CardStackMath.expandedStackHeight(childCount: stackView.childCount)
            let stackTop = stackView.frame.minY
            let desiredBottom = stackTop + finalHeight + 16
            let clipBounds = scrollView.contentView.bounds
            let viewBottom = clipBounds.maxY
            if desiredBottom > viewBottom {
                let extraHeight = max(0, finalHeight - stackView.frame.height)
                let projectedDocH = max(documentView.frame.height + extraHeight, clipBounds.height)
                let maxScrollY = max(0, projectedDocH - clipBounds.height)
                autoScrollTargetY = min(maxScrollY, desiredBottom - clipBounds.height)
                ensureDisplayLinkRunning()
            }
        }
    }

    private func handleStackDragStart(anchorID: UUID) -> CGFloat {
        guard !isRowHoverLocked, let stackView = stackViewsByAnchorID[anchorID] else { return 0 }
        autoScrollTargetY = nil
        var phys = stackPhysics[anchorID] ?? CardStackPhysicsState(
            childCount: stackView.childCount,
            expanded: stackView.isExpanded
        )
        phys.syncChildCount(stackView.childCount)
        phys.isDragging = true
        stackPhysics[anchorID] = phys
        stackView.setAnimating(true)
        ensureDisplayLinkRunning()
        return phys.progress
    }

    private func handleStackDragMove(anchorID: UUID, startProgress: CGFloat, deltaY: CGFloat) {
        guard !isRowHoverLocked, var phys = stackPhysics[anchorID] else { return }
        phys.applyDrag(startProgress: startProgress, deltaY: deltaY)
        stackPhysics[anchorID] = phys
        ensureDisplayLinkRunning()
    }

    private func handleStackDragEnd(anchorID: UUID, velocityPxPerSec: CGFloat) {
        guard var phys = stackPhysics[anchorID] else { return }
        phys.isDragging = false
        let decision = phys.dragReleaseDecision(velocityPxPerSec: velocityPxPerSec)
        stackPhysics[anchorID] = phys
        toggleStack(
            anchorID: anchorID,
            forceExpanded: decision.shouldExpand,
            initialVelocity: decision.launchVelocity,
            animated: true
        )
    }

    // MARK: - CADisplayLink Physics Loop (Active Only While Animating / Dragging)

    private func ensureDisplayLinkRunning() {
        guard displayLink == nil, view.window != nil else { return }
        lastPhysicsTimestamp = CACurrentMediaTime()
        let proxy = ListDisplayLinkTarget { [weak self] link in
            MainActor.assumeIsolated {
                guard let self else {
                    link.invalidate()
                    return
                }
                self.stepPhysicsFrame(link)
            }
        }
        let link = view.displayLink(target: proxy, selector: #selector(ListDisplayLinkTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func stepPhysicsFrame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let rawDt = now - lastPhysicsTimestamp
        lastPhysicsTimestamp = now
        let dt = min(max(rawDt, 1.0 / 240.0), 1.0 / 30.0)
        advancePhysicsFrame(dt: dt)
    }

    private func advancePhysicsFrame(dt: TimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var anyActive = false
        var layoutDirty = false
        var settledStacks: [CardStackGroupView] = []

        for stackView in orderedStackViews {
            let anchorID = stackView.anchorID
            guard var phys = stackPhysics[anchorID], !phys.isSettled else { continue }
            let stillActive = phys.step(dt: dt)
            stackPhysics[anchorID] = phys
            layoutDirty = true
            if stillActive {
                anyActive = true
            } else {
                settledStacks.append(stackView)
            }
        }

        if layoutDirty {
            layoutDocumentSubviews()
        }
        // Restore hover/tracking only after exact terminal geometry is in place, in this transaction.
        settledStacks.forEach { $0.setAnimating(false) }

        if stepManualDragAndTransitions(dt: dt) {
            anyActive = true
        }

        if stepAutoScroll(dt: dt) {
            anyActive = true
        }

        if !anyActive {
            stopDisplayLink()
        }
    }

    private func stepAutoScroll(dt: TimeInterval) -> Bool {
        guard let targetY = autoScrollTargetY else { return false }
        let clipView = scrollView.contentView
        let grid = CardListPixelGrid(view: view)
        let maxScrollY = max(0, documentView.frame.height - clipView.bounds.height)
        let requestedTarget = max(0, grid.align(targetY))
        let clampedTarget = min(requestedTarget, maxScrollY)
        let currentY = min(max(0, autoScrollPositionY ?? clipView.bounds.origin.y), maxScrollY)
        let diff = clampedTarget - currentY
        // The first expansion ticks may still fit inside the viewport. Keep the
        // requested destination until the expanding document can actually reach it.
        let awaitingExpansion = requestedTarget > maxScrollY && stackPhysics.values.contains {
            $0.target > 0.5 && !$0.isSettled
        }
        let active = abs(diff) > 0.25 / grid.scale || awaitingExpansion
        let nextY = active ? currentY + diff * (1 - CGFloat(exp(-11.0 * dt))) : clampedTarget
        autoScrollPositionY = nextY
        let presentedY = min(maxScrollY, max(0, grid.align(nextY)))
        if clipView.bounds.origin.y != presentedY {
            clipView.scroll(to: NSPoint(x: 0, y: presentedY))
            scrollView.reflectScrolledClipView(clipView)
        }
        if !active { autoScrollTargetY = nil }
        return active
    }

    @objc private func userStartedLiveScroll() {
        autoScrollTargetY = nil
    }

    private func scrollCardIntoView(_ cardID: UUID) {
        // An explicit reveal supersedes the expansion's animated scroll destination.
        autoScrollTargetY = nil
        layoutDocumentSubviews()
        if let row = singleRowViewsByCardID[cardID] {
            documentView.scrollToVisible(row.frame.insetBy(dx: 0, dy: -8))
            return
        }
        if let stack = stackViewsByAnchorID[cardID] {
            documentView.scrollToVisible(stack.frame.insetBy(dx: 0, dy: -8))
            return
        }
        if let anchorID = presentation.parentAnchorByChildID[cardID],
           let stack = stackViewsByAnchorID[anchorID],
           let childFrame = stack.frameInSuperview(forChildID: cardID) {
            documentView.scrollToVisible(childFrame.insetBy(dx: 0, dy: -8))
        }
    }

    // MARK: - Selection, Lock & Focus Styling

    @objc private func windowFocusChanged() {
        refreshVisibleSelectionStyles()
    }

    private func refreshVisibleSelectionStyles() {
        let windowIsKey = view.window?.isKeyWindow ?? true
        let isFocused = !isEditing && windowIsKey
        let targetSelectedID = effectiveSelectedID

        for stackView in orderedStackViews {
            stackView.applySelection(
                selectedCardID: targetSelectedID,
                isFocused: isFocused,
                isLocked: isRowHoverLocked
            )
        }

        let totalSingles = orderedSingleRowViews.count
        for (idx, rowView) in orderedSingleRowViews.enumerated() {
            let isSelected = rowView.cardID == targetSelectedID
            let isLast = idx == totalSingles - 1
            let isNextSelected = !isLast && orderedSingleRowViews[idx + 1].cardID == targetSelectedID
            rowView.applySelection(
                isSelected: isSelected,
                isFocused: isFocused,
                isLocked: isRowHoverLocked,
                hideBottomHairline: isLast || isSelected || isNextSelected
            )
        }
    }

    private func applyLockPresentation(animated: Bool) {
        let locked = lockMode.isLocked
        emptyActionBtn.isEnabled = !locked

        if locked {
            lockBannerView.configure(for: lockMode)
            lockBannerView.isHidden = false
            lockScrimView.isHidden = false
        }

        let targetBannerHeight: CGFloat = locked ? Self.lockBannerHeight : 0
        let targetBannerAlpha: CGFloat = locked ? 1 : 0
        let targetScrimAlpha: CGFloat = locked ? 1 : 0
        let targetHeaderAlpha: CGFloat = locked ? Self.lockedHeaderAlpha : 1
        let targetContentAlpha: CGFloat = locked ? Self.lockedContentAlpha : 1

        lockAnimationToken &+= 1
        let token = lockAnimationToken

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            view.layoutSubtreeIfNeeded()
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.0, 0.0, 1.0)
                ctx.allowsImplicitAnimation = true
                lockBannerHeightConstraint.animator().constant = targetBannerHeight
                lockBannerView.animator().alphaValue = targetBannerAlpha
                lockScrimView.animator().alphaValue = targetScrimAlpha
                headerView.animator().alphaValue = targetHeaderAlpha
                scrollView.animator().alphaValue = targetContentAlpha
                emptyView.animator().alphaValue = targetContentAlpha
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.lockAnimationToken == token, !self.lockMode.isLocked else { return }
                    self.lockBannerView.isHidden = true
                    self.lockScrimView.isHidden = true
                }
            })
        } else {
            lockBannerHeightConstraint.constant = targetBannerHeight
            lockBannerView.alphaValue = targetBannerAlpha
            lockScrimView.alphaValue = targetScrimAlpha
            headerView.alphaValue = targetHeaderAlpha
            if !isInitialLoading {
                scrollView.alphaValue = targetContentAlpha
                emptyView.alphaValue = targetContentAlpha
            }
            lockBannerView.isHidden = !locked
            lockScrimView.isHidden = !locked
        }
    }

    private func updateEmptyStateContent(hasSearchQuery: Bool) {
        emptyTitle.stringValue = L10n.text("list.no_matching_items")
        emptyActionBtn.isHidden = !hasSearchQuery
        guard hasSearchQuery else {
            emptyActionBtn.onClick = nil
            return
        }
        emptyActionBtn.update(title: L10n.text("list.clear_search"))
        emptyActionBtn.fillColor = VaultColor.pillBg
        emptyActionBtn.hoverColor = nil
        emptyActionBtn.pressedColor = nil
        emptyActionBtn.foregroundColor = VaultColor.ink
        emptyActionBtn.onClick = { [weak self] in self?.onClearSearch?() }
    }

    // MARK: - Scheme B Manual Peer Grouping Drag, Magnetic Snap & Local-Frame FLIP Engine

    private func handleDirectDetachChild(childID: UUID) {
        guard !isRowHoverLocked,
              presentation.stacks.contains(where: { $0.isManual && $0.children.contains(where: { $0.id == childID }) }) else { return }
        pendingSharedSnapshot = captureSharedSnapshot(
            mergedChild: nil,
            dockCushionAnchorID: nil,
            elevateCardIDs: [childID]
        )
        // If this is the sole remaining child of its stack, also elevate the anchor as both return standalone.
        if let anchorID = presentation.parentAnchorByChildID[childID],
           let group = presentation.stacks.first(where: { $0.anchor.id == anchorID }),
           group.children.count == 1 {
            pendingSharedSnapshot = captureSharedSnapshot(
                mergedChild: nil,
                dockCushionAnchorID: nil,
                elevateCardIDs: [childID, anchorID]
            )
            expandedAnchorIDs.remove(anchorID)
        }
        onDetachCard?(childID)
    }

    private func handleDirectPromoteCover(childID: UUID) {
        guard !isRowHoverLocked,
              presentation.stacks.contains(where: { $0.isManual && $0.children.contains(where: { $0.id == childID }) }) else { return }
        // Preserve expanded state under the newly promoted cover anchor ID!
        if let oldAnchorID = presentation.parentAnchorByChildID[childID],
           expandedAnchorIDs.contains(oldAnchorID) {
            expandedAnchorIDs.remove(oldAnchorID)
            expandedAnchorIDs.insert(childID)
        }
        pendingSharedSnapshot = captureSharedSnapshot(
            mergedChild: nil,
            dockCushionAnchorID: nil,
            elevateCardIDs: [childID]
        )
        onPromoteCover?(childID)
    }

    private func handleStandalonePointerDown(cardID: UUID, event: NSEvent) {
        guard !isRowHoverLocked else { return }
        guard canStartManualDrag,
              let card = presentation.singles.first(where: { $0.id == cardID }),
              let rowView = singleRowViewsByCardID[cardID] else {
            handleSelectCard(cardID)
            return
        }
        beginManualPress(
            card: card,
            kind: .standalone,
            originX: rowView.frame.minX,
            originTop: rowView.frame.minY,
            originHeight: rowView.frame.height,
            event: event
        )
    }

    private func handleChildPointerDown(anchorID: UUID, childID: UUID, event: NSEvent) {
        guard !isRowHoverLocked else { return }
        guard canStartManualDrag,
              let group = presentation.stacks.first(where: { $0.anchor.id == anchorID && $0.isManual }),
              let childIdx = group.children.firstIndex(where: { $0.id == childID }),
              let stackView = stackViewsByAnchorID[anchorID],
              let childFrameInDoc = stackView.frameInSuperview(forChildID: childID) else {
            handleSelectCard(childID)
            return
        }
        let childCard = group.children[childIdx]
        beginManualPress(
            card: childCard,
            kind: .child(anchorID: anchorID, childIndex: childIdx),
            originX: childFrameInDoc.minX,
            originTop: childFrameInDoc.minY,
            originHeight: childFrameInDoc.height,
            event: event
        )
    }

    private func beginManualPress(
        card: Card,
        kind: ManualDragKind,
        originX: CGFloat,
        originTop: CGFloat,
        originHeight: CGFloat,
        event: NSEvent
    ) {
        if dragSession.phase != .idle {
            cancelManualDragIfActive(silent: true)
        }
        let docPt = documentView.convert(event.locationInWindow, from: nil)
        let now = CACurrentMediaTime()

        dragSession = ManualDragSession(
            phase: .pressing,
            kind: kind,
            card: card,
            downWindowPoint: event.locationInWindow,
            lastWindowPoint: event.locationInWindow,
            grabOffsetY: CardStackMath.clamp(docPt.y - originTop, 8, max(8, originHeight - 8)),
            pressStartTime: now,
            holdProgress: 0,
            originX: originX,
            originTop: originTop,
            originHeight: originHeight,
            samples: [(x: docPt.x, y: docPt.y, t: now)]
        )
        switch kind {
        case .standalone:
            singleRowViewsByCardID[card.id]?.beginPressSelection()
        case .child(let anchorID, _):
            stackViewsByAnchorID[anchorID]?.beginChildPressSelection(cardID: card.id)
        }
        ensureDisplayLinkRunning()
    }

    private func handleManualPointerDragged(event: NSEvent) {
        guard dragSession.phase == .pressing || dragSession.phase == .dragging else { return }
        dragSession.lastWindowPoint = event.locationInWindow

        if dragSession.phase == .pressing {
            let dx = event.locationInWindow.x - dragSession.downWindowPoint.x
            let dy = event.locationInWindow.y - dragSession.downWindowPoint.y
            if hypot(dx, dy) > CardManualDragMetrics.touchSlopRadius {
                cancelManualDragIfActive(silent: false)
            }
            return
        }

        let docPt = documentView.convert(event.locationInWindow, from: nil)
        let now = CACurrentMediaTime()
        dragSession.samples.append((x: docPt.x, y: docPt.y, t: now))
        while dragSession.samples.count > 2, now - dragSession.samples[0].t > 0.09 {
            dragSession.samples.removeFirst()
        }
        if dragSession.samples.count >= 2, let first = dragSession.samples.first, let last = dragSession.samples.last {
            let dtSec = max(0.012, CGFloat(last.t - first.t))
            let rawVx = (last.x - first.x) / dtSec
            let rawVy = (last.y - first.y) / dtSec
            dragSession.pointerVx = dragSession.pointerVx * 0.45 + rawVx * 0.55
            dragSession.pointerVy = dragSession.pointerVy * 0.45 + rawVy * 0.55
        }
    }

    private func handleManualPointerUp(event: NSEvent) {
        switch dragSession.phase {
        case .pressing:
            let elapsed = CACurrentMediaTime() - dragSession.pressStartTime
            let tappedID = dragSession.card?.id
            clearPressVisuals()
            resetDragDimmingAndHighlights()
            dragSession = ManualDragSession()
            if elapsed < 0.38, let tappedID {
                handleSelectCard(tappedID)
            }
        case .dragging:
            finishManualDrag(cancelled: false)
        case .idle, .settling:
            break
        }
    }

    private func cancelManualDragIfActive(silent: Bool) {
        switch dragSession.phase {
        case .idle:
            return
        case .pressing:
            clearPressVisuals(animated: !silent)
            resetDragDimmingAndHighlights()
            dragSession = ManualDragSession()
        case .dragging:
            finishManualDrag(cancelled: true, animated: !silent)
            if silent {
                completeReturnSettleImmediately()
            }
        case .settling:
            if silent {
                completeReturnSettleImmediately()
            }
        }
    }

    private func clearPressVisuals(restoringSelection: Bool = true, animated: Bool = true) {
        if let card = dragSession.card {
            switch dragSession.kind {
            case .standalone:
                if let row = singleRowViewsByCardID[card.id] {
                    row.dismissChargeProgress(animated: animated)
                    row.applyCenteredTransform(scale: 1, translateX: 0)
                    if restoringSelection { row.restorePressSelection(animated: animated) }
                }
            case .child(let anchorID, _):
                if let stackView = stackViewsByAnchorID[anchorID] {
                    stackView.dismissChildChargeProgress(cardID: card.id, animated: animated)
                    stackView.applyChildPressScale(cardID: card.id, scale: 1)
                    if restoringSelection { stackView.restoreChildPressSelection(cardID: card.id, animated: animated) }
                }
            }
        }
        if restoringSelection && animated { ensureDisplayLinkRunning() }
    }

    private func activateManualDrag() {
        guard let card = dragSession.card else { return }
        clearPressVisuals(restoringSelection: false, animated: false)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)

        let docPt = documentView.convert(dragSession.lastWindowPoint, from: nil)
        let now = CACurrentMediaTime()
        dragSession.phase = .dragging
        dragSession.x = dragSession.originX
        dragSession.vx = 0
        dragSession.y = dragSession.originTop
        dragSession.vy = 0
        dragSession.scale = 0.985
        dragSession.vScale = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 2.4
        dragSession.samples = [(x: docPt.x, y: docPt.y, t: now)]
        dragSession.pointerVx = 0
        dragSession.pointerVy = 0

        let insetX = CardStackMetrics.horizontalInset
        let contentWidth = max(120, documentView.bounds.width - insetX * 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch dragSession.kind {
        case .standalone:
            if let row = singleRowViewsByCardID[card.id] {
                row.alphaValue = 0 // Keep AppKit mouseDragged/mouseUp event stream alive!
                row.restorePressSelection(animated: false)
            }
            let ph = ManualPlaceholderSlotView(
                frame: NSRect(x: insetX, y: dragSession.originTop, width: contentWidth, height: CardStackMetrics.singleRowHeight)
            )
            ph.configure(text: L10n.text("list.manual.placeholder"))
            documentView.addSubview(ph)
            placeholderSlotView = ph

            let fl = ManualFloatingCardView(
                frame: NSRect(x: dragSession.originX, y: dragSession.originTop, width: contentWidth, height: CardStackMetrics.singleRowHeight)
            )
            fl.configure(
                card: card,
                subtitle: card.listSummary(privacy: privacy, showCategoryFallback: category.showsCategoryFallbackInList),
                isChild: false,
                tagColors: card.resolvedTagColors(using: tagColorPalette, limit: 3)
            )
            documentView.addSubview(fl)
            fl.layoutSubtreeIfNeeded()
            floatingCardView = fl

            applySchemeBNonMatchingDimming(for: card)
            CATransaction.commit()
            dragToastView.show(message: L10n.text("list.manual.drag_hint"))

        case .child(let anchorID, _):
            let snapshot = captureSharedSnapshot(mergedChild: nil, dockCushionAnchorID: nil, elevateCardIDs: [])
            if let stackView = stackViewsByAnchorID[anchorID] {
                stackView.setChildHiddenForDrag(cardID: card.id, hidden: true)
                stackView.restoreChildPressSelection(cardID: card.id, animated: false)
            }
            let childWidth = max(80, contentWidth - CardStackMetrics.childIndent)
            let ph = ManualPlaceholderSlotView(
                frame: NSRect(x: dragSession.originX, y: dragSession.originTop, width: childWidth, height: CardStackMetrics.childHeight)
            )
            ph.configure(text: L10n.text("list.manual.child_placeholder"))
            documentView.addSubview(ph)
            placeholderSlotView = ph

            let isSoleChild = presentation.stacks.first(where: { $0.anchor.id == anchorID })?.children.count == 1
            let dz = ManualDetachDropZoneView(
                frame: NSRect(x: insetX, y: 0, width: contentWidth, height: CardStackMetrics.childHeight)
            )
            dz.configure(
                text: L10n.text(isSoleChild ? "list.manual.dissolve_zone" : "list.manual.detach_zone"),
                armed: false
            )
            documentView.addSubview(dz)
            detachDropZoneView = dz
            layoutDocumentSubviews()
            applySharedElementTransitions(from: snapshot)
            updateDetachDropZoneVisibility()

            let fl = ManualFloatingCardView(
                frame: NSRect(x: dragSession.originX, y: dragSession.originTop, width: childWidth, height: CardStackMetrics.childHeight)
            )
            fl.configure(
                card: card,
                subtitle: card.listSummary(privacy: privacy, showCategoryFallback: false),
                isChild: true,
                tagColors: card.resolvedTagColors(using: tagColorPalette, limit: 3)
            )
            documentView.addSubview(fl)
            fl.layoutSubtreeIfNeeded()
            floatingCardView = fl

            CATransaction.commit()
            dragToastView.show(message: L10n.text(isSoleChild ? "list.manual.dissolve_hint" : "list.manual.detach_hint"))
        }
    }

    private func applySchemeBNonMatchingDimming(for draggedCard: Card) {
        // Stationary compatible cards stay 100% clean & native (no noisy dashed borders).
        // Only incompatible cards or editor-linked groups softly dim.
        for stackView in orderedStackViews {
            guard let group = presentation.stacks.first(where: { $0.anchor.id == stackView.anchorID }) else { continue }
            let compatible = group.dragGroupingRejection(for: draggedCard) == nil
            stackView.alphaValue = compatible ? 1 : CardManualDragMetrics.nonMatchingDimAlpha
        }
        for rowView in orderedSingleRowViews where rowView.cardID != draggedCard.id {
            guard let card = presentation.singles.first(where: { $0.id == rowView.cardID }) else { continue }
            let compatible = CardDragGrouping.rejection(for: draggedCard, target: card) == nil
            rowView.alphaValue = compatible ? 1 : CardManualDragMetrics.nonMatchingDimAlpha
        }
    }

    private func dragGroupingRejection(for card: Card, targetID: UUID) -> CardDragGrouping.Rejection? {
        if let group = presentation.stacks.first(where: { $0.anchor.id == targetID }) {
            return group.dragGroupingRejection(for: card)
        }
        guard let target = presentation.singles.first(where: { $0.id == targetID }) else { return .differentCategory }
        return CardDragGrouping.rejection(for: card, target: target)
    }

    private func resetDragDimmingAndHighlights() {
        for stackView in orderedStackViews {
            stackView.alphaValue = 1
            stackView.layer?.zPosition = 0
            stackView.setParentDragHighlight(.normal)
        }
        for rowView in orderedSingleRowViews {
            if case .standalone = dragSession.kind,
               (dragSession.phase == .dragging || dragSession.phase == .settling),
               rowView.cardID == dragSession.card?.id {
                continue
            }
            rowView.alphaValue = 1
            rowView.layer?.zPosition = 0
            rowView.setDragHighlight(.normal)
        }
    }

    private func updateDetachDropZoneVisibility() {
        guard let zone = detachDropZoneView else { return }
        guard let first = orderedSingleRowViews.first else {
            zone.alphaValue = 1
            return
        }
        let firstVisualTop = first.frame.minY + (flipSprings[first.cardID]?.y ?? 0)
        // Show the prompt only once the moving cards have cleared its entire surface.
        let clearance = firstVisualTop - zone.frame.maxY - 2
        zone.alphaValue = CardStackMath.smoothstep(clearance / max(1, CardStackMetrics.stackSpacing - 2))
    }

    private func dismissDetachDropZone(animated: Bool) {
        guard let zone = detachDropZoneView else { return }
        let snapshot = animated
            ? captureSharedSnapshot(mergedChild: nil, dockCushionAnchorID: nil, elevateCardIDs: []) : nil
        zone.removeFromSuperview()
        detachDropZoneView = nil
        layoutDocumentSubviews()
        if let snapshot {
            applySharedElementTransitions(from: snapshot)
        } else {
            for row in orderedSingleRowViews {
                flipSprings.removeValue(forKey: row.cardID)
                row.layer?.transform = CATransform3DIdentity
            }
        }
    }

    private func finishManualDrag(cancelled: Bool, animated: Bool = true) {
        dragToastView.hide()

        guard let draggedCard = dragSession.card else {
            completeReturnSettleImmediately()
            return
        }

        // Case A: Child dragged out into standalone drop zone -> immediate local-frame FLIP detach!
        if case .child(let anchorID, _) = dragSession.kind {
            if !cancelled && dragSession.detachArmed {
                let isSole = presentation.stacks.first(where: { $0.anchor.id == anchorID })?.children.count == 1
                var elevateIDs: Set<UUID> = [draggedCard.id]
                if isSole {
                    elevateIDs.insert(anchorID)
                    expandedAnchorIDs.remove(anchorID)
                }
                let releaseVx = CardStackMath.clamp(dragSession.pointerVx * 0.25, -400, 400)
                let releaseVy = CardStackMath.clamp(dragSession.pointerVy * 0.65, -1000, 1000)
                pendingSharedSnapshot = captureSharedSnapshot(
                    cardOverrides: [
                        draggedCard.id: SharedCardSnapshot(
                            x: dragSession.x,
                            y: dragSession.y,
                            scale: dragSession.scale,
                            vx: releaseVx,
                            vy: releaseVy,
                            wasStack: false
                        )
                    ],
                    mergedChild: nil,
                    dockCushionAnchorID: nil,
                    elevateCardIDs: elevateIDs
                )
                detachDropZoneView?.removeFromSuperview()
                detachDropZoneView = nil
                revealReturningCard()
                floatingCardView?.removeFromSuperview()
                floatingCardView = nil
                placeholderSlotView?.removeFromSuperview()
                placeholderSlotView = nil
                dragSession = ManualDragSession()
                resetDragDimmingAndHighlights()
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                onDetachCard?(draggedCard.id)
                // A rejected save may leave the presentation unchanged; still close the temporary slot.
                if let snapshot = pendingSharedSnapshot {
                    pendingSharedSnapshot = nil
                    layoutDocumentSubviews()
                    applySharedElementTransitions(from: snapshot)
                }
                return
            }

            // Released inside stack -> spring smoothly back to child slot.
            dragSession.phase = .settling
            dragSession.vx = CardStackMath.clamp(dragSession.pointerVx * 0.2, -300, 300)
            dragSession.vy = CardStackMath.clamp(dragSession.pointerVy * 0.45, -700, 700)
            dragSession.settleTargetX = dragSession.originX
            dragSession.settleTargetY = dragSession.originTop
            dragSession.settleTargetScale = 1
            dragSession.detachArmed = false
            dismissDetachDropZone(animated: animated)
            resetDragDimmingAndHighlights()
            ensureDisplayLinkRunning()
            return
        }

        // Case B: Standalone card released onto a compatible drag target -> immediate local-frame FLIP merge!
        if !cancelled,
           let targetID = dragSession.lockedTargetSlotID,
           dragSession.lockedTargetValid,
           dragGroupingRejection(for: draggedCard, targetID: targetID) == nil {
            let releaseVx = CardStackMath.clamp(dragSession.pointerVx * 0.25, -400, 400)
            let releaseVy = CardStackMath.clamp(dragSession.pointerVy * 0.75, -1100, 1100)
            pendingSharedSnapshot = captureSharedSnapshot(
                cardOverrides: [:],
                mergedChild: (
                    id: draggedCard.id,
                    fromX: dragSession.x,
                    fromY: dragSession.y,
                    fromScale: dragSession.scale,
                    vx: releaseVx,
                    vy: releaseVy
                ),
                dockCushionAnchorID: targetID,
                elevateCardIDs: [targetID]
            )
            targetSprings.removeValue(forKey: targetID)
            floatingCardView?.removeFromSuperview()
            floatingCardView = nil
            placeholderSlotView?.removeFromSuperview()
            placeholderSlotView = nil
            dragSession = ManualDragSession()
            resetDragDimmingAndHighlights()
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
            onMergeCards?(draggedCard.id, targetID)
            return
        }

        // Case C: Released outside any merge target -> velocity-handed spring return home.
        dragSession.phase = .settling
        dragSession.vx = CardStackMath.clamp(dragSession.pointerVx * 0.2, -300, 300)
        dragSession.vy = CardStackMath.clamp(dragSession.pointerVy * 0.45, -700, 700)
        dragSession.settleTargetX = dragSession.originX
        dragSession.settleTargetY = dragSession.originTop
        dragSession.settleTargetScale = 1
        dragSession.lockedTargetSlotID = nil
        dragSession.lockedTargetValid = false
        dragSession.lockedTargetTaper = 0
        dragSession.candidateSlotID = nil
        resetDragDimmingAndHighlights()
        ensureDisplayLinkRunning()
    }

    private func revealReturningCard() {
        if let card = dragSession.card {
            switch dragSession.kind {
            case .standalone:
                singleRowViewsByCardID[card.id]?.alphaValue = 1
            case .child(let anchorID, _):
                stackViewsByAnchorID[anchorID]?.setChildHiddenForDrag(cardID: card.id, hidden: false)
            }
        }
    }

    private func completeReturnSettleImmediately() {
        dismissDetachDropZone(animated: false)
        revealReturningCard()
        floatingCardView?.removeFromSuperview()
        floatingCardView = nil
        placeholderSlotView?.removeFromSuperview()
        placeholderSlotView = nil
        dragToastView.hide()
        dragSession = ManualDragSession()
        resetDragDimmingAndHighlights()
    }

    private func clearAllManualTransitions() {
        flipSprings.removeAll()
        childFlipSprings.removeAll()
        sectionFlipSprings.removeAll()
        targetSprings.removeAll()
        pendingSharedSnapshot = nil
        for stackView in orderedStackViews {
            stackView.layer?.transform = CATransform3DIdentity
            stackView.layer?.zPosition = 0
            stackView.applyParentCenteredTransform(scale: 1, translateX: 0)
            stackView.setParentDragHighlight(.normal)
        }
        for rowView in orderedSingleRowViews {
            rowView.layer?.transform = CATransform3DIdentity
            rowView.layer?.zPosition = 0
            rowView.applyCenteredTransform(scale: 1, translateX: 0)
            rowView.setDragHighlight(.normal)
        }
        linkedSectionHeader?.layer?.transform = CATransform3DIdentity
        sectionDividerView?.layer?.transform = CATransform3DIdentity
        standaloneSectionHeader?.layer?.transform = CATransform3DIdentity
    }

    // MARK: - Shared-Element FLIP Snapshot & Playback

    private func captureSharedSnapshot(
        cardOverrides: [UUID: SharedCardSnapshot] = [:],
        mergedChild: (id: UUID, fromX: CGFloat, fromY: CGFloat, fromScale: CGFloat, vx: CGFloat, vy: CGFloat)?,
        dockCushionAnchorID: UUID?,
        elevateCardIDs: Set<UUID>
    ) -> SharedTransitionSnapshot {
        var cards: [UUID: SharedCardSnapshot] = [:]

        for stackView in orderedStackViews {
            let anchorID = stackView.anchorID
            let fs = flipSprings[anchorID]
            let ts = targetSprings[anchorID]
            let liveX = stackView.frame.minX + (fs?.x ?? 0)
            let liveY = stackView.frame.minY + (fs?.y ?? 0)
            cards[anchorID] = SharedCardSnapshot(
                x: liveX,
                y: liveY,
                scale: ts?.scale ?? 1,
                vx: fs?.vx ?? 0,
                vy: fs?.vy ?? 0,
                wasStack: true
            )
            if let group = presentation.stacks.first(where: { $0.anchor.id == anchorID }) {
                for child in group.children {
                    if let childFrame = stackView.frameInSuperview(forChildID: child.id) {
                        let cf = childFlipSprings[child.id]
                        cards[child.id] = SharedCardSnapshot(
                            x: childFrame.minX + (fs?.x ?? 0) + (cf?.x ?? 0),
                            y: childFrame.minY + (fs?.y ?? 0) + (cf?.y ?? 0),
                            scale: cf?.scale ?? 1,
                            vx: cf?.vx ?? 0,
                            vy: cf?.vy ?? 0,
                            wasStack: false
                        )
                    }
                }
            }
        }

        for rowView in orderedSingleRowViews {
            let id = rowView.cardID
            let fs = flipSprings[id]
            let ts = targetSprings[id]
            cards[id] = SharedCardSnapshot(
                x: rowView.frame.minX + (fs?.x ?? 0),
                y: rowView.frame.minY + (fs?.y ?? 0),
                scale: ts?.scale ?? 1,
                vx: fs?.vx ?? 0,
                vy: fs?.vy ?? 0,
                wasStack: false
            )
        }

        for (id, ov) in cardOverrides {
            cards[id] = ov
        }

        var ghosts: [SharedSectionGhost] = []
        if presentation.showSections {
            if let h1 = linkedSectionHeader, !h1.isHidden {
                let dy = sectionFlipSprings[0]?.y ?? 0
                ghosts.append(SharedSectionGhost(frame: h1.frame.offsetBy(dx: 0, dy: dy), title: h1.currentTitle, countText: h1.currentCount, isDivider: false))
            }
            if let d = sectionDividerView, !d.isHidden {
                let dy = sectionFlipSprings[1]?.y ?? 0
                ghosts.append(SharedSectionGhost(frame: d.frame.offsetBy(dx: 0, dy: dy), title: nil, countText: nil, isDivider: true))
            }
            if let h2 = standaloneSectionHeader, !h2.isHidden {
                let dy = sectionFlipSprings[2]?.y ?? 0
                ghosts.append(SharedSectionGhost(frame: h2.frame.offsetBy(dx: 0, dy: dy), title: h2.currentTitle, countText: h2.currentCount, isDivider: false))
            }
        }

        return SharedTransitionSnapshot(
            cards: cards,
            hadSections: presentation.showSections,
            sectionGhosts: ghosts,
            mergedChildID: mergedChild?.id,
            mergedFromX: mergedChild?.fromX ?? 0,
            mergedFromY: mergedChild?.fromY ?? 0,
            mergedFromScale: mergedChild?.fromScale ?? 1,
            mergedVx: mergedChild?.vx ?? 0,
            mergedVy: mergedChild?.vy ?? 0,
            dockCushionAnchorID: dockCushionAnchorID,
            elevateCardIDs: elevateCardIDs
        )
    }

    private func applySharedElementTransitions(from snap: SharedTransitionSnapshot) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        flipSprings.removeAll()
        childFlipSprings.removeAll()
        sectionFlipSprings.removeAll()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // 1) Top-level slot translation-only FLIP springs (never scales stack wrappers!)
        for stackView in orderedStackViews {
            let anchorID = stackView.anchorID
            stackView.layer?.transform = CATransform3DIdentity
            if let prev = snap.cards[anchorID] {
                let dx = prev.x - stackView.frame.minX
                let dy = prev.y - stackView.frame.minY
                let elevate = snap.elevateCardIDs.contains(anchorID) || !prev.wasStack
                if abs(dx) > 0.5 || abs(dy) > 0.5 {
                    flipSprings[anchorID] = FlipTranslationSpring(x: dx, vx: prev.vx, y: dy, vy: prev.vy, elevate: elevate)
                    stackView.layer?.transform = CATransform3DMakeTranslation(dx, dy, 0)
                    if elevate { stackView.layer?.zPosition = 32 }
                }
                if snap.dockCushionAnchorID == anchorID {
                    var ts = targetSprings[anchorID] ?? TargetScaleSpring()
                    ts.scale = max(1.01, prev.scale)
                    ts.vScale = -1.35
                    targetSprings[anchorID] = ts
                    stackView.applyParentCenteredTransform(scale: ts.scale, translateX: 0)
                }
            }
        }

        for rowView in orderedSingleRowViews {
            let id = rowView.cardID
            rowView.layer?.transform = CATransform3DIdentity
            if let prev = snap.cards[id] {
                let dx = prev.x - rowView.frame.minX
                let dy = prev.y - rowView.frame.minY
                let elevate = snap.elevateCardIDs.contains(id) || prev.wasStack
                if abs(dx) > 0.5 || abs(dy) > 0.5 {
                    flipSprings[id] = FlipTranslationSpring(x: dx, vx: prev.vx, y: dy, vy: prev.vy, elevate: elevate)
                    rowView.layer?.transform = CATransform3DMakeTranslation(dx, dy, 0)
                    if elevate {
                        rowView.layer?.zPosition = 32
                        rowView.setDragHighlight(.flipElevated)
                    }
                }
            }
        }

        // 2) Local-frame Child FLIP springs inside stacks (ZERO trailing lag on bottom-to-top merge!)
        for stackView in orderedStackViews {
            let anchorID = stackView.anchorID
            guard let group = presentation.stacks.first(where: { $0.anchor.id == anchorID }) else { continue }
            let parentFlip = flipSprings[anchorID]
            let parentVisualX = stackView.frame.minX + (parentFlip?.x ?? 0)
            let parentVisualY = stackView.frame.minY + (parentFlip?.y ?? 0)
            let isExpanded = stackView.isExpanded

            for child in group.children {
                guard let childFrameInStack = stackView.localFrame(forChildID: child.id) else { continue }

                if snap.mergedChildID == child.id {
                    if isExpanded {
                        let dx = snap.mergedFromX - (parentVisualX + childFrameInStack.minX)
                        let dy = snap.mergedFromY - (parentVisualY + childFrameInStack.minY)
                        childFlipSprings[child.id] = ChildFlipSpring(
                            x: dx,
                            vx: snap.mergedVx,
                            y: dy,
                            vy: snap.mergedVy,
                            scale: snap.mergedFromScale,
                            vScale: 0,
                            anchorID: anchorID,
                            elevate: true
                        )
                        stackView.applyChildFlip(cardID: child.id, dx: dx, dy: dy, scale: snap.mergedFromScale, elevate: true)
                    } else {
                        // Collapsed newly merged child rides inside stackView's local frame right behind parentView!
                        let relX = CardStackMath.clamp(snap.mergedFromX - parentVisualX, -20, 20)
                        let relY = CardStackMath.clamp(snap.mergedFromY - parentVisualY - childFrameInStack.minY, -10, 6)
                        let relScale = CardStackMath.clamp(snap.mergedFromScale, 0.80, 1.04)
                        childFlipSprings[child.id] = ChildFlipSpring(
                            x: relX,
                            vx: 0,
                            y: relY,
                            vy: 0,
                            scale: relScale,
                            vScale: 0,
                            anchorID: anchorID,
                            elevate: false
                        )
                        stackView.applyChildFlip(cardID: child.id, dx: relX, dy: relY, scale: relScale, elevate: false)
                    }
                    continue
                }

                if isExpanded, let prev = snap.cards[child.id] {
                    let dx = prev.x - (parentVisualX + childFrameInStack.minX)
                    let dy = prev.y - (parentVisualY + childFrameInStack.minY)
                    if abs(dx) > 0.5 || abs(dy) > 0.5 {
                        childFlipSprings[child.id] = ChildFlipSpring(
                            x: dx,
                            vx: prev.vx,
                            y: dy,
                            vy: prev.vy,
                            scale: 1,
                            vScale: 0,
                            anchorID: anchorID,
                            elevate: false
                        )
                        stackView.applyChildFlip(cardID: child.id, dx: dx, dy: dy, scale: 1, elevate: false)
                    }
                }
            }
        }

        // 3) Section chrome shared transitions (0->1 fade-in, 1->0 ghost fade-out, N->N FLIP glide!)
        let currentSectionViews: [NSView?] = [linkedSectionHeader, sectionDividerView, standaloneSectionHeader]
        currentSectionViews.forEach { $0?.layer?.transform = CATransform3DIdentity }
        if !snap.hadSections && presentation.showSections {
            for case let v? in currentSectionViews where !v.isHidden {
                v.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.24
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    v.animator().alphaValue = 1
                }
            }
        } else if snap.hadSections && !presentation.showSections {
            for ghost in snap.sectionGhosts {
                let ghostView: NSView
                if ghost.isDivider {
                    ghostView = ListSectionDividerView(frame: ghost.frame)
                } else {
                    let hdr = ListSectionHeaderView(frame: ghost.frame)
                    hdr.configure(title: ghost.title ?? "", countText: ghost.countText ?? "")
                    ghostView = hdr
                }
                documentView.addSubview(ghostView)
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    ghostView.animator().alphaValue = 0
                }, completionHandler: {
                    Task { @MainActor in
                        ghostView.removeFromSuperview()
                    }
                })
            }
        } else if snap.hadSections && presentation.showSections {
            for (idx, maybeView) in currentSectionViews.enumerated() {
                guard let v = maybeView, !v.isHidden, snap.sectionGhosts.indices.contains(idx) else { continue }
                let dy = snap.sectionGhosts[idx].frame.minY - v.frame.minY
                if abs(dy) > 0.5 {
                    sectionFlipSprings[idx] = SectionFlipSpring(y: dy, vy: 0)
                    v.layer?.transform = CATransform3DMakeTranslation(0, dy, 0)
                }
            }
        }

        CATransaction.commit()
        ensureDisplayLinkRunning()
    }

    // MARK: - Per-Frame Physics Step for Manual Drag & Shared-Element FLIP

    private func stepManualDragAndTransitions(dt: CGFloat) -> Bool {
        var active = false
        let now = CACurrentMediaTime()
        for row in orderedSingleRowViews {
            if row.stepPressSelectionReturn(dt: dt) { active = true }
        }
        for stack in orderedStackViews {
            if stack.stepChildPressSelectionReturns(dt: dt) { active = true }
        }

        // 1) Pressing phase (0.65s perimeter charge + early non-matching fade)
        if dragSession.phase == .pressing, let card = dragSession.card {
            active = true
            let elapsed = now - dragSession.pressStartTime
            let rawP = CGFloat(CardStackMath.clamp(elapsed / CardManualDragMetrics.holdDuration, 0, 1))
            dragSession.holdProgress = rawP
            let visualP: CGFloat = elapsed <= CardManualDragMetrics.holdSilentGrace
                ? 0
                : CGFloat(CardStackMath.clamp((elapsed - CardManualDragMetrics.holdSilentGrace) / max(0.1, CardManualDragMetrics.holdDuration - CardManualDragMetrics.holdSilentGrace), 0, 1))
            let selectionExit = CGFloat(CardStackMath.clamp(
                (elapsed - CardManualDragMetrics.holdSilentGrace) / CardManualDragMetrics.pressSelectionExitDuration, 0, 1))

            if visualP > 0 {
                let pressScale = 1 - 0.015 * CardStackMath.smoothstep(visualP)

                switch dragSession.kind {
                case .standalone:
                    if let row = singleRowViewsByCardID[card.id] {
                        row.applyCenteredTransform(scale: pressScale, translateX: 0)
                        row.setChargeProgress(visualP)
                        row.updatePressSelection(progress: selectionExit)
                    }
                    if visualP > 0.35 {
                        let fadeT = CardStackMath.clamp((visualP - 0.35) / 0.65, 0, 1)
                        let dimAlpha = 1 - (1 - CardManualDragMetrics.nonMatchingDimAlpha) * fadeT
                        for stackView in orderedStackViews {
                            guard let group = presentation.stacks.first(where: { $0.anchor.id == stackView.anchorID }) else { continue }
                            if group.dragGroupingRejection(for: card) != nil {
                                stackView.alphaValue = dimAlpha
                            }
                        }
                        for rowView in orderedSingleRowViews where rowView.cardID != card.id {
                            guard let other = presentation.singles.first(where: { $0.id == rowView.cardID }) else { continue }
                            if CardDragGrouping.rejection(for: card, target: other) != nil {
                                rowView.alphaValue = dimAlpha
                            }
                        }
                    }

                case .child(let anchorID, _):
                    if let stackView = stackViewsByAnchorID[anchorID] {
                        stackView.setChildChargeProgress(cardID: card.id, progress: visualP)
                        stackView.applyChildPressScale(cardID: card.id, scale: pressScale)
                        stackView.updateChildPressSelection(cardID: card.id, progress: selectionExit)
                    }
                }
            }

            if rawP >= 1 {
                activateManualDrag()
            }
        }

        // 2) Dragging phase (standalone merge OR child detach)
        if dragSession.phase == .dragging, let draggedCard = dragSession.card {
            active = true
            let docPt = documentView.convert(dragSession.lastWindowPoint, from: nil)
            let startDocPt = documentView.convert(dragSession.downWindowPoint, from: nil)
            let maxY = max(0, documentView.bounds.height - dragSession.originHeight - 6)
            let rawY = CardStackMath.clamp(docPt.y - dragSession.grabOffsetY, -6, maxY)
            let pointerDx = docPt.x - startDocPt.x
            let rawDx = CardStackMath.rubberband(overshoot: pointerDx, dimension: 84, constant: 0.45)
            let rawX = dragSession.originX + rawDx
            let speedY = abs(dragSession.pointerVy)

            switch dragSession.kind {
            case .standalone:
                let dragCenterY = rawY + CardStackMetrics.singleRowHeight * 0.5

                // Find nearest target card with elliptical enter/exit magnetic hysteresis.
                var nearestID: UUID?
                var nearestDy: CGFloat = 0
                var nearestCenterY: CGFloat = 0
                var minNormDist = CGFloat.greatestFiniteMagnitude

                for stackView in orderedStackViews {
                    let id = stackView.anchorID
                    let centerY = stackView.frame.minY + CardStackMetrics.parentHeight * 0.5
                    let dy = dragCenterY - centerY
                    let isActive = (id == dragSession.candidateSlotID || id == dragSession.lockedTargetSlotID)
                    let normDist = CardManualDragMetrics.magneticNormalizedDistance(
                        dy: dy,
                        dx: pointerDx,
                        verticalRadius: isActive ? CardManualDragMetrics.exitMagneticRadius : CardManualDragMetrics.enterMagneticRadius,
                        horizontalRadius: isActive ? CardManualDragMetrics.exitHorizontalRadius : CardManualDragMetrics.enterHorizontalRadius
                    )
                    if normDist <= 1 && normDist < minNormDist {
                        minNormDist = normDist
                        nearestID = id
                        nearestDy = dy
                        nearestCenterY = centerY
                    }
                }
                for rowView in orderedSingleRowViews where rowView.cardID != draggedCard.id {
                    let id = rowView.cardID
                    let centerY = rowView.frame.midY
                    let dy = dragCenterY - centerY
                    let isActive = (id == dragSession.candidateSlotID || id == dragSession.lockedTargetSlotID)
                    let normDist = CardManualDragMetrics.magneticNormalizedDistance(
                        dy: dy,
                        dx: pointerDx,
                        verticalRadius: isActive ? CardManualDragMetrics.exitMagneticRadius : CardManualDragMetrics.enterMagneticRadius,
                        horizontalRadius: isActive ? CardManualDragMetrics.exitHorizontalRadius : CardManualDragMetrics.enterHorizontalRadius
                    )
                    if normDist <= 1 && normDist < minNormDist {
                        minNormDist = normDist
                        nearestID = id
                        nearestDy = dy
                        nearestCenterY = centerY
                    }
                }

                // Never remain latched to an old target once the pointer leaves its exit boundary,
                // even if a fast pull jumps straight into a neighboring card's radius in one frame.
                if let prevLocked = dragSession.lockedTargetSlotID, prevLocked != nearestID {
                    dragSession.lockedTargetSlotID = nil
                    dragSession.lockedTargetValid = false
                    dragSession.lockedTargetTaper = 0
                    dragToastView.show(message: L10n.text("list.manual.drag_hint"), danger: false)
                }

                // Velocity-gated Hover Intent
                if let nearestID {
                    let rejection = dragGroupingRejection(for: draggedCard, targetID: nearestID)
                    let nearestValid = rejection == nil
                    if dragSession.candidateSlotID != nearestID {
                        dragSession.candidateSlotID = nearestID
                        dragSession.hoverDwellSec = 0
                    }
                    let pullingAway = (nearestDy * dragSession.pointerVy > 400) || (pointerDx * dragSession.pointerVx > 600)
                    if speedY <= CardManualDragMetrics.hoverIntentSpeedLimit && !pullingAway {
                        dragSession.hoverDwellSec = min(CardManualDragMetrics.hoverIntentDwell + 0.06, dragSession.hoverDwellSec + TimeInterval(dt))
                    } else {
                        dragSession.hoverDwellSec = max(0, dragSession.hoverDwellSec - TimeInterval(dt) * 1.4)
                    }
                    if dragSession.hoverDwellSec >= CardManualDragMetrics.hoverIntentDwell {
                        if dragSession.lockedTargetSlotID != nearestID || dragSession.lockedTargetValid != nearestValid {
                            dragSession.lockedTargetSlotID = nearestID
                            dragSession.lockedTargetValid = nearestValid
                            if nearestValid {
                                // Velocity-continuous shrink impulse coupled to approach speed!
                                let impulse = CardStackMath.clamp(speedY / 380, 0.18, 0.92)
                                dragSession.vScale -= impulse * 1.45
                                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                                dragToastView.show(message: L10n.text("list.manual.drag_hint"), danger: false)
                            } else if let rejection {
                                var ts = targetSprings[nearestID] ?? TargetScaleSpring()
                                ts.vShakeX = 280
                                targetSprings[nearestID] = ts
                                dragToastView.show(message: L10n.text(rejection.messageKey), danger: true)
                            }
                        }
                    }
                } else {
                    dragSession.candidateSlotID = nil
                    dragSession.hoverDwellSec = 0
                    dragSession.lockedTargetTaper = 0
                }

                // Smooth radial magnetic pocket: tapers cleanly to 0 at exit boundary so pulling out never fights or jumps.
                var desiredX = rawX
                var desiredY = rawY
                var desiredScale = CardManualDragMetrics.dragFloatScale
                if dragSession.lockedTargetSlotID != nil, dragSession.lockedTargetValid {
                    let exitNorm = CardManualDragMetrics.magneticNormalizedDistance(
                        dy: nearestDy,
                        dx: pointerDx,
                        verticalRadius: CardManualDragMetrics.exitMagneticRadius,
                        horizontalRadius: CardManualDragMetrics.exitHorizontalRadius
                    )
                    let taper = CardManualDragMetrics.magneticTaper(normalizedExitDistance: exitNorm)
                    dragSession.lockedTargetTaper = taper
                    let targetAlignedTop = nearestCenterY - CardStackMetrics.singleRowHeight * 0.5
                    let pull = CardManualDragMetrics.magneticPull * taper
                    desiredX = rawX * (1 - pull) + CardStackMetrics.horizontalInset * pull
                    desiredY = rawY * (1 - pull) + targetAlignedTop * pull
                    desiredScale = CardManualDragMetrics.dragFloatScale
                        + (CardManualDragMetrics.dragShrinkScale - CardManualDragMetrics.dragFloatScale) * taper
                } else {
                    dragSession.lockedTargetTaper = 0
                }

                let kPos: CGFloat = 620, cPos: CGFloat = 50
                dragSession.vx = (dragSession.vx - kPos * (dragSession.x - desiredX) * dt) / (1 + cPos * dt)
                dragSession.x += dragSession.vx * dt
                dragSession.vy = (dragSession.vy - kPos * (dragSession.y - desiredY) * dt) / (1 + cPos * dt)
                dragSession.y += dragSession.vy * dt

                let kSc: CGFloat = 320, cSc: CGFloat = 28
                dragSession.vScale = (dragSession.vScale - kSc * (dragSession.scale - desiredScale) * dt) / (1 + cSc * dt)
                dragSession.scale += dragSession.vScale * dt

                if let fl = floatingCardView {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    fl.setStatusBadge(dragSession.lockedTargetValid ? L10n.text("list.manual.merge_ready") : nil)
                    fl.layer?.transform = centeredLayerTransform(
                        bounds: fl.bounds,
                        scale: dragSession.scale,
                        translateX: dragSession.x - dragSession.originX,
                        translateY: dragSession.y - dragSession.originTop
                    )
                    CATransaction.commit()
                }

                // Highlight locked target card cleanly (pure border + transform, zero layout shift!)
                for stackView in orderedStackViews {
                    let id = stackView.anchorID
                    let isLocked = id == dragSession.lockedTargetSlotID
                    stackView.layer?.zPosition = isLocked ? 25 : 0
                    if isLocked {
                        stackView.setParentDragHighlight(dragSession.lockedTargetValid ? .targetLocked : .targetRejected)
                    } else {
                        stackView.setParentDragHighlight(.normal)
                    }
                }
                for rowView in orderedSingleRowViews where rowView.cardID != draggedCard.id {
                    let id = rowView.cardID
                    let isLocked = id == dragSession.lockedTargetSlotID
                    rowView.layer?.zPosition = isLocked ? 25 : 0
                    if isLocked {
                        rowView.setDragHighlight(dragSession.lockedTargetValid ? .targetLocked : .targetRejected)
                    } else {
                        rowView.setDragHighlight(.normal)
                    }
                }

            case .child(let anchorID, _):
                let dragCenterY = rawY + CardStackMetrics.childHeight * 0.5
                let parentBottom = stackViewsByAnchorID[anchorID]?.frame.maxY ?? dragSession.detachZoneTop
                let enterY = min(parentBottom - 8, dragSession.detachZoneTop - 8)
                let exitY = enterY - 22

                let inDetachRegion = dragCenterY >= (dragSession.detachArmed ? exitY : enterY)
                if inDetachRegion {
                    if speedY <= CardManualDragMetrics.hoverIntentSpeedLimit || dragCenterY >= dragSession.detachZoneTop + 20 {
                        dragSession.detachDwellSec = min(0.18, dragSession.detachDwellSec + TimeInterval(dt))
                    } else {
                        dragSession.detachDwellSec = max(0, dragSession.detachDwellSec - TimeInterval(dt) * 0.9)
                    }
                    if dragSession.detachDwellSec >= CardManualDragMetrics.detachIntentDwell && !dragSession.detachArmed {
                        dragSession.detachArmed = true
                        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                    }
                } else {
                    dragSession.detachArmed = false
                    dragSession.detachDwellSec = 0
                }

                let desiredX = dragSession.detachArmed
                    ? (CardStackMetrics.horizontalInset + CardStackMath.rubberband(overshoot: pointerDx, dimension: 44, constant: 0.25))
                    : rawX
                var desiredY = rawY
                if dragSession.detachArmed {
                    let detachTaper = 1 - CardStackMath.smoothstep(abs(rawY - dragSession.detachZoneTop) / 34)
                    let pull = 0.28 * detachTaper
                    desiredY = rawY * (1 - pull) + dragSession.detachZoneTop * pull
                }
                let desiredScale: CGFloat = dragSession.detachArmed ? 1.012 : CardManualDragMetrics.dragFloatScale

                let kPos: CGFloat = 620, cPos: CGFloat = 50
                dragSession.vx = (dragSession.vx - kPos * (dragSession.x - desiredX) * dt) / (1 + cPos * dt)
                dragSession.x += dragSession.vx * dt
                dragSession.vy = (dragSession.vy - kPos * (dragSession.y - desiredY) * dt) / (1 + cPos * dt)
                dragSession.y += dragSession.vy * dt

                let kSc: CGFloat = 320, cSc: CGFloat = 28
                dragSession.vScale = (dragSession.vScale - kSc * (dragSession.scale - desiredScale) * dt) / (1 + cSc * dt)
                dragSession.scale += dragSession.vScale * dt

                let isSoleChild = presentation.stacks.first(where: { $0.anchor.id == anchorID })?.children.count == 1
                if let fl = floatingCardView {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    fl.setStatusBadge(dragSession.detachArmed ? L10n.text(isSoleChild ? "list.manual.dissolve_ready" : "list.manual.detach_ready") : nil)
                    fl.layer?.transform = centeredLayerTransform(
                        bounds: fl.bounds,
                        scale: dragSession.scale,
                        translateX: dragSession.x - dragSession.originX,
                        translateY: dragSession.y - dragSession.originTop
                    )
                    CATransaction.commit()
                }
                detachDropZoneView?.setArmed(dragSession.detachArmed)
                if isSoleChild, let parentStack = stackViewsByAnchorID[anchorID] {
                    parentStack.setParentDragHighlight(dragSession.detachArmed ? .dissolvePreview : .normal)
                }
            }

            let decay = CGFloat(exp(-14.0 * Double(dt)))
            dragSession.pointerVx *= decay
            dragSession.pointerVy *= decay
        }

        // 3) Settling phase (velocity-handed spring back to original slot on cancel/miss)
        if dragSession.phase == .settling {
            active = true
            let k: CGFloat = 260, c: CGFloat = 26
            dragSession.vx += (-k * (dragSession.x - dragSession.settleTargetX) - c * dragSession.vx) * dt
            dragSession.x += dragSession.vx * dt
            dragSession.vy += (-k * (dragSession.y - dragSession.settleTargetY) - c * dragSession.vy) * dt
            dragSession.y += dragSession.vy * dt
            dragSession.vScale += (-260 * (dragSession.scale - dragSession.settleTargetScale) - 24 * dragSession.vScale) * dt
            dragSession.scale += dragSession.vScale * dt

            if let fl = floatingCardView {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                fl.setStatusBadge(nil)
                fl.layer?.transform = centeredLayerTransform(
                    bounds: fl.bounds,
                    scale: dragSession.scale,
                    translateX: dragSession.x - dragSession.originX,
                    translateY: dragSession.y - dragSession.originTop
                )
                CATransaction.commit()
            }

            let settled = abs(dragSession.y - dragSession.settleTargetY) < 0.2
                && abs(dragSession.x - dragSession.settleTargetX) < 0.2
                && abs(dragSession.vx) < 4
                && abs(dragSession.vy) < 4
                && abs(dragSession.scale - dragSession.settleTargetScale) < 0.001
            let returnsSelection = dragSession.card?.id == effectiveSelectedID
                && floatingCardView != nil
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if returnsSelection && (settled || dragSession.returnFocusProgress > 0) {
                // Keep the outlined floating surface above the real selection while it fades,
                // so fill, text, icon and shadow return together without a final-frame swap.
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if dragSession.returnFocusProgress == 0 {
                    revealReturningCard()
                    placeholderSlotView?.removeFromSuperview()
                    placeholderSlotView = nil
                }
                dragSession.returnFocusProgress = min(1, dragSession.returnFocusProgress + dt / CardManualDragMetrics.returnFocusDuration)
                floatingCardView?.alphaValue = 1 - CardStackMath.smoothstep(dragSession.returnFocusProgress)
                CATransaction.commit()
            }
            if settled && (!returnsSelection || dragSession.returnFocusProgress >= 1) {
                completeReturnSettleImmediately()
            }
        }

        // 4) Step Top-Level FLIP Translation Springs
        if !flipSprings.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let keys = Array(flipSprings.keys)
            for id in keys {
                guard var fs = flipSprings[id] else { continue }
                let kF: CGFloat = 240, cF: CGFloat = 27.5
                fs.vx += (-kF * fs.x - cF * fs.vx) * dt
                fs.x += fs.vx * dt
                fs.vy += (-kF * fs.y - cF * fs.vy) * dt
                fs.y += fs.vy * dt

                let moving = abs(fs.x) > 0.35 || abs(fs.y) > 0.35 || abs(fs.vx) > 6 || abs(fs.vy) > 6
                if moving {
                    active = true
                    flipSprings[id] = fs
                    let t = CATransform3DMakeTranslation(fs.x, fs.y, 0)
                    if let stackView = stackViewsByAnchorID[id] {
                        stackView.layer?.transform = t
                    } else if let rowView = singleRowViewsByCardID[id] {
                        rowView.layer?.transform = t
                    }
                } else {
                    flipSprings.removeValue(forKey: id)
                    if let stackView = stackViewsByAnchorID[id] {
                        stackView.layer?.transform = CATransform3DIdentity
                        if fs.elevate { stackView.layer?.zPosition = 0 }
                    } else if let rowView = singleRowViewsByCardID[id] {
                        rowView.layer?.transform = CATransform3DIdentity
                        if fs.elevate { rowView.layer?.zPosition = 0 }
                        rowView.setDragHighlight(.normal)
                    }
                }
            }
            CATransaction.commit()
        }

        // 5) Step Local-Frame Child FLIP Springs inside stacks
        if !childFlipSprings.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            var touchedExpandedAnchors: Set<UUID> = []
            let childIDs = Array(childFlipSprings.keys)
            for childID in childIDs {
                guard var cf = childFlipSprings[childID] else { continue }
                let kC: CGFloat = 250, cC: CGFloat = 28.5
                cf.vx += (-kC * cf.x - cC * cf.vx) * dt
                cf.x += cf.vx * dt
                cf.vy += (-kC * cf.y - cC * cf.vy) * dt
                cf.y += cf.vy * dt
                cf.vScale += (-280 * (cf.scale - 1) - 27 * cf.vScale) * dt
                cf.scale += cf.vScale * dt

                if let stackView = stackViewsByAnchorID[cf.anchorID] {
                    if stackView.isExpanded { touchedExpandedAnchors.insert(cf.anchorID) }
                    let moving = abs(cf.x) > 0.35 || abs(cf.y) > 0.35 || abs(cf.vx) > 6 || abs(cf.vy) > 6 || abs(cf.scale - 1) > 0.003
                    if moving {
                        active = true
                        childFlipSprings[childID] = cf
                        stackView.applyChildFlip(cardID: childID, dx: cf.x, dy: cf.y, scale: cf.scale, elevate: cf.elevate)
                    } else {
                        childFlipSprings.removeValue(forKey: childID)
                        stackView.clearChildFlip(cardID: childID)
                        if !stackView.isExpanded {
                            let contentWidth = max(120, documentView.bounds.width - CardStackMetrics.horizontalInset * 2)
                            let geom = stackPhysics[cf.anchorID]?.geometry()
                                ?? CardStackPhysicsState(childCount: stackView.childCount, expanded: false).geometry()
                            stackView.applyGeometry(geom, width: contentWidth)
                        }
                    }
                } else {
                    childFlipSprings.removeValue(forKey: childID)
                }
            }
            for anchorID in touchedExpandedAnchors {
                if let stackView = stackViewsByAnchorID[anchorID] {
                    let offsets = childFlipSprings.reduce(into: [UUID: CGFloat]()) { acc, entry in
                        if entry.value.anchorID == anchorID { acc[entry.key] = entry.value.y }
                    }
                    stackView.syncExpandedRailHeight(childYOffsets: offsets)
                }
            }
            CATransaction.commit()
        }

        // 6) Step Section Chrome FLIP Springs
        if !sectionFlipSprings.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let sectionViews: [NSView?] = [linkedSectionHeader, sectionDividerView, standaloneSectionHeader]
            let indices = Array(sectionFlipSprings.keys)
            for idx in indices {
                guard var sf = sectionFlipSprings[idx] else { continue }
                let kSec: CGFloat = 240, cSec: CGFloat = 27.5
                sf.vy += (-kSec * sf.y - cSec * sf.vy) * dt
                sf.y += sf.vy * dt
                let moving = abs(sf.y) > 0.35 || abs(sf.vy) > 6
                if moving, sectionViews.indices.contains(idx), let v = sectionViews[idx] {
                    active = true
                    sectionFlipSprings[idx] = sf
                    v.layer?.transform = CATransform3DMakeTranslation(0, sf.y, 0)
                } else {
                    sectionFlipSprings.removeValue(forKey: idx)
                    if sectionViews.indices.contains(idx) {
                        sectionViews[idx]?.layer?.transform = CATransform3DIdentity
                    }
                }
            }
            CATransaction.commit()
        }

        // 7) Step Target Card Centered Scale-Up & Rejection Shake Springs (ZERO layout spacing change!)
        let lockedID = (dragSession.phase == .dragging && dragSession.lockedTargetValid) ? dragSession.lockedTargetSlotID : nil
        var allSpringIDs = Set(targetSprings.keys)
        if let lockedID { allSpringIDs.insert(lockedID) }

        if !allSpringIDs.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for id in allSpringIDs {
                let wantScale: CGFloat = (id == lockedID)
                    ? (1 + (CardManualDragMetrics.targetGrowScale - 1) * dragSession.lockedTargetTaper)
                    : 1
                var s = targetSprings[id] ?? TargetScaleSpring()
                let kS: CGFloat = 310, cS: CGFloat = 24
                s.vScale += (-kS * (s.scale - wantScale) - cS * s.vScale) * dt
                s.scale += s.vScale * dt

                let kX: CGFloat = 520, cX: CGFloat = 22
                s.vShakeX += (-kX * s.shakeX - cX * s.vShakeX) * dt
                s.shakeX += s.vShakeX * dt

                let moving = abs(s.scale - wantScale) > 0.0005 || abs(s.vScale) > 0.002
                    || abs(s.shakeX) > 0.08 || abs(s.vShakeX) > 1
                if moving {
                    active = true
                    targetSprings[id] = s
                    if let stackView = stackViewsByAnchorID[id] {
                        stackView.applyParentCenteredTransform(scale: s.scale, translateX: s.shakeX)
                    } else if let rowView = singleRowViewsByCardID[id], dragSession.card?.id != id {
                        rowView.applyCenteredTransform(scale: s.scale, translateX: s.shakeX)
                    }
                } else {
                    if wantScale == 1 {
                        targetSprings.removeValue(forKey: id)
                    } else {
                        s.scale = wantScale
                        s.vScale = 0
                        s.shakeX = 0
                        s.vShakeX = 0
                        targetSprings[id] = s
                    }
                    if let stackView = stackViewsByAnchorID[id] {
                        stackView.applyParentCenteredTransform(scale: wantScale, translateX: 0)
                    } else if let rowView = singleRowViewsByCardID[id], dragSession.card?.id != id {
                        rowView.applyCenteredTransform(scale: wantScale, translateX: 0)
                    }
                }
            }
            CATransaction.commit()
        }

        updateDetachDropZoneVisibility()
        return active
    }
}

// MARK: - DisplayLink Target

private final class ListDisplayLinkTarget: NSObject {
    private let handler: (CADisplayLink) -> Void

    init(handler: @escaping (CADisplayLink) -> Void) {
        self.handler = handler
    }

    @objc func tick(_ link: CADisplayLink) {
        handler(link)
    }
}

// MARK: - Flipped Document View

private final class FlippedListDocumentView: NSView {
    var onBackgroundClick: (() -> Void)?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if hitTest(pt) === self {
            onBackgroundClick?()
        }
    }
}

// MARK: - Shared Helper Views & Badge Types

final class SurfaceView: NSView {
    private let bgColor: NSColor

    init(color: NSColor) {
        self.bgColor = color
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = bgColor.cgColor
        }
    }
}

private enum ExpiryBadgeTone: Equatable {
    case neutral
    case warning
    case danger
}

private enum CardRowBadge: Equatable {
    case none
    case expiry(text: String, tone: ExpiryBadgeTone)
    case source(String)
}

private struct CardStackChildModel {
    let card: Card
    let subtitle: String?
    let badge: CardRowBadge
    let tagColors: [TagColor]
    let categoryTitle: String
    let isSelected: Bool
    let isManual: Bool
}

// MARK: - Scheme B Section Header & Divider

private final class ListSectionHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    var currentTitle: String { titleLabel.stringValue }
    var currentCount: String { countLabel.stringValue }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = VaultColor.inkTertiary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = VaultColor.inkTertiary
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -8),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            countLabel.lastBaselineAnchor.constraint(equalTo: titleLabel.lastBaselineAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, countText: String) {
        titleLabel.stringValue = title
        countLabel.stringValue = countText
    }
}

private final class ListSectionDividerView: NSView {
    private let line = HairlineView(color: VaultColor.divider)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            line.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            line.heightAnchor.constraint(equalToConstant: 0.5)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// Align presentation geometry without quantizing the spring integrators. Aligned outer frames keep
// text and icons on the same backing pixel phase throughout motion and the final AppKit layout pass.
@MainActor
private struct CardListPixelGrid {
    let scale: CGFloat

    init(view: NSView) {
        scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    func align(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

    func setFrame(of view: NSView, to rect: NSRect) {
        let aligned = NSRect(x: align(rect.minX), y: align(rect.minY),
                             width: align(rect.maxX) - align(rect.minX),
                             height: align(rect.maxY) - align(rect.minY))
        if view.frame != aligned { view.frame = aligned }
    }
}

// MARK: - Scheme B Standalone Single Card Row (Fixed 56pt, Stationary Inset Hairline on Hover)

private final class CardFlatRowView: NSView {
    private static let starSymbolImage = KubaiLineIcon.star.image(size: 13)
    private static let timerSymbolImage = KubaiLineIcon.timer.image(size: 12)

    var onSelect: ((UUID) -> Void)?
    var onPointerDown: ((UUID, NSEvent) -> Void)?
    var onPointerDragged: ((NSEvent) -> Void)?
    var onPointerUp: ((NSEvent) -> Void)?
    private(set) var cardID: UUID = UUID()

    private let container = NSView()
    private let chargeBorderLayer = CardChargeBorderLayer(cornerRadius: 8)
    private let iconBadge = CardIconBadgeView(cornerRadius: 8.5)
    private let titleLabel = NSTextField(labelWithString: "")
    private let starView = NSImageView()
    private let titleSpacer = NSView()
    private let tagDotsView = TagColorDotsClusterView(dotDiameter: 7.5, step: 5, ringWidth: 1.15)
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let expiryPill = NSView()
    private let expiryIcon = NSImageView()
    private let expiryLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let bottomHairline = HairlineView(color: VaultColor.divider)

    private var pressSelection = CardPressSelectionTransition()
    private var isSelected = false
    private var isFocused = true
    private var badge: CardRowBadge = .none
    private var isLocked = false
    private var isHovered = false
    private var dragHighlight: CardDragHighlightState = .normal
    private var baseHideBottomHairline = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func setup() {
        wantsLayer = true

        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = false
        container.layer?.addSublayer(chargeBorderLayer)
        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        starView.image = Self.starSymbolImage
        starView.translatesAutoresizingMaskIntoConstraints = false
        starView.setContentHuggingPriority(.required, for: .horizontal)
        starView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleSpacer.translatesAutoresizingMaskIntoConstraints = false
        titleSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        titleSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        expiryPill.wantsLayer = true
        expiryPill.layer?.cornerRadius = 4.5
        expiryPill.layer?.cornerCurve = .continuous
        expiryPill.translatesAutoresizingMaskIntoConstraints = false
        expiryPill.setContentHuggingPriority(.required, for: .horizontal)
        expiryPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        expiryIcon.image = Self.timerSymbolImage
        expiryIcon.translatesAutoresizingMaskIntoConstraints = false
        expiryLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        expiryLabel.translatesAutoresizingMaskIntoConstraints = false
        expiryLabel.setContentHuggingPriority(.required, for: .horizontal)
        expiryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let pillStack = NSStackView(views: [expiryIcon, expiryLabel])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 2.5
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        expiryPill.addSubview(pillStack)

        let titleLine = NSStackView(views: [titleLabel, starView, titleSpacer, tagDotsView, expiryPill])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = 5
        titleLine.setCustomSpacing(4, after: titleLabel)

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(titleLine)
        textStack.addArrangedSubview(subtitleLabel)

        container.addSubview(iconBadge)
        container.addSubview(textStack)
        addSubview(bottomHairline)

        // Icon starts at 12pt (10pt track + 12pt = 22pt), aligning 0.00pt with stack parent icons.
        // Bottom hairline starts at 56pt (12pt + 34pt icon + 10pt gap) and stays stationary on hover.
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),

            iconBadge.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            iconBadge.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 34),
            iconBadge.heightAnchor.constraint(equalToConstant: 34),

            textStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            textStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            titleLine.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualTo: textStack.widthAnchor),

            pillStack.topAnchor.constraint(equalTo: expiryPill.topAnchor, constant: 1.5),
            pillStack.bottomAnchor.constraint(equalTo: expiryPill.bottomAnchor, constant: -1.5),
            pillStack.leadingAnchor.constraint(equalTo: expiryPill.leadingAnchor, constant: 5.5),
            pillStack.trailingAnchor.constraint(equalTo: expiryPill.trailingAnchor, constant: -5.5),

            bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 56),
            bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomHairline.heightAnchor.constraint(equalToConstant: 0.5)
        ])
    }

    func configure(
        card: Card,
        subtitle: String?,
        badge: CardRowBadge,
        tagColors: [TagColor],
        isSelected: Bool,
        isFocused: Bool,
        isLocked: Bool,
        hideBottomHairline: Bool
    ) {
        self.cardID = card.id
        self.badge = badge
        iconBadge.configure(for: card, isActiveAccent: isSelected && isFocused)
        titleLabel.stringValue = card.title.isEmpty ? L10n.text("list.untitled") : card.title
        starView.isHidden = !card.favorite
        tagDotsView.configure(colors: tagColors)

        let hasSub = !(subtitle ?? "").isEmpty
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = !hasSub

        configureRowBadge(badge, label: expiryLabel, icon: expiryIcon, pill: expiryPill, spacer: titleSpacer)
        applySelection(isSelected: isSelected, isFocused: isFocused, isLocked: isLocked, hideBottomHairline: hideBottomHairline)
    }

    func applySelection(isSelected: Bool, isFocused: Bool, isLocked: Bool, hideBottomHairline: Bool) {
        let wasLocked = self.isLocked
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isLocked = isLocked
        if isLocked {
            isHovered = false
        } else if wasLocked {
            syncHoverWithPointer()
        }
        self.baseHideBottomHairline = hideBottomHairline
        bottomHairline.isHidden = hideBottomHairline || dragHighlight == .targetLocked || dragHighlight == .flipElevated
        needsDisplay = true
        updateAppearance()
    }

    func beginPressSelection() { pressSelection.begin() }

    func updatePressSelection(progress: CGFloat) {
        pressSelection.update(progress: progress)
        updateAppearance()
    }

    func restorePressSelection(animated: Bool) {
        pressSelection.restore(animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        updateAppearance()
    }

    func stepPressSelectionReturn(dt: CGFloat) -> Bool {
        let chargeActive = chargeBorderLayer.stepDismissal(dt: dt)
        guard pressSelection.isReturning else { return chargeActive }
        let active = pressSelection.step(dt: dt)
        updateAppearance()
        return active || chargeActive
    }

    func dismissChargeProgress(animated: Bool) {
        chargeBorderLayer.dismiss(animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func setChargeProgress(_ progress: CGFloat) {
        if progress <= 0 {
            chargeBorderLayer.reset()
        } else {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                chargeBorderLayer.update(progress: progress, in: container.bounds, strokeColor: VaultColor.accent.cgColor)
            }
        }
    }

    func setDragHighlight(_ state: CardDragHighlightState) {
        guard dragHighlight != state else { return }
        dragHighlight = state
        bottomHairline.isHidden = baseHideBottomHairline || state == .targetLocked || state == .flipElevated
        needsDisplay = true
        updateAppearance()
    }

    func applyCenteredTransform(scale: CGFloat, translateX: CGFloat) {
        if abs(scale - 1) < 0.0002 && abs(translateX) < 0.05 {
            container.layer?.transform = CATransform3DIdentity
        } else {
            container.layer?.transform = centeredLayerTransform(
                bounds: container.bounds,
                scale: scale,
                translateX: translateX
            )
        }
    }

    private func syncHoverWithPointer() {
        guard let window, window.isKeyWindow else {
            isHovered = false
            return
        }
        isHovered = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func updateLayer() {
        updateAppearance()
    }

    private func updateAppearance() {
        let activeBlue = isSelected && isFocused && dragHighlight != .targetLocked && dragHighlight != .targetRejected
        let selectedProgress = activeBlue ? 1 - pressSelection.exitProgress : 0
        iconBadge.setActiveAccentProgress(selectedProgress)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            switch dragHighlight {
            case .targetLocked:
                container.layer?.backgroundColor = VaultColor.stackCard0.cgColor
                container.layer?.borderWidth = 1.5
                container.layer?.borderColor = VaultColor.accent.cgColor
                container.layer?.shadowColor = VaultColor.accent.cgColor
                container.layer?.shadowOpacity = isDark ? 0.34 : 0.20
                container.layer?.shadowRadius = 9
                container.layer?.shadowOffset = CGSize(width: 0, height: -2)
                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                tagDotsView.updateAppearance(ringColor: VaultColor.stackCard0, selectedProgress: 0)
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
                return

            case .targetRejected:
                container.layer?.backgroundColor = VaultColor.dangerBg.cgColor
                container.layer?.borderWidth = 1.5
                container.layer?.borderColor = VaultColor.dangerInk.cgColor
                container.layer?.shadowOpacity = 0
                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                tagDotsView.updateAppearance(ringColor: NSColor(cgColor: compositedSRGBColor(VaultColor.dangerBg, over: VaultColor.listBg)), selectedProgress: 0)
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
                return

            case .flipElevated where !activeBlue:
                container.layer?.backgroundColor = VaultColor.stackCard0.cgColor
                container.layer?.borderWidth = 1
                container.layer?.borderColor = VaultColor.stackBorder.cgColor
                container.layer?.shadowColor = NSColor.black.cgColor
                container.layer?.shadowOpacity = isDark ? 0.34 : 0.08
                container.layer?.shadowRadius = 4
                container.layer?.shadowOffset = CGSize(width: 0, height: -1.5)
                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                tagDotsView.updateAppearance(ringColor: VaultColor.stackCard0, selectedProgress: 0)
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
                return

            default:
                container.layer?.borderWidth = 0
                container.layer?.borderColor = nil
                container.layer?.shadowOpacity = 0
            }

            let neutralBg: NSColor = isSelected && pressSelection.exitProgress > 0
                ? VaultColor.stackCard0 : (!isLocked && isHovered ? VaultColor.hoverFill : .clear)
            container.layer?.backgroundColor = isSelected
                ? blendedCardColor(activeBlue ? VaultColor.accent : VaultColor.sidebarSelection,
                                   neutralBg, t: pressSelection.exitProgress).cgColor : neutralBg.cgColor
            titleLabel.textColor = blendedCardColor(VaultColor.ink, .white, t: selectedProgress)
            subtitleLabel.textColor = blendedCardColor(VaultColor.inkSecondary, NSColor.white.withAlphaComponent(0.84), t: selectedProgress)
            starView.contentTintColor = blendedCardColor(VaultColor.favoriteInk, .white, t: selectedProgress)
            let opaqueNeutralRing: NSColor = isSelected && !activeBlue
                ? (NSColor(cgColor: compositedSRGBColor(VaultColor.sidebarSelection, over: VaultColor.listBg)) ?? VaultColor.listBg)
                : (!isLocked && isHovered
                    ? (NSColor(cgColor: compositedSRGBColor(VaultColor.hoverFill, over: VaultColor.listBg)) ?? VaultColor.listBg)
                    : VaultColor.listBg)
            tagDotsView.updateAppearance(ringColor: opaqueNeutralRing, selectedProgress: selectedProgress)
            applyBadgeColors(badge, activeBlue: activeBlue, pill: expiryPill, icon: expiryIcon, label: expiryLabel,
                             selectionProgress: selectedProgress)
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
        guard !isLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard !isLocked else { return }
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLocked else { return }
        if let onPointerDown {
            onPointerDown(cardID, event)
        } else {
            onSelect?(cardID)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isLocked else { return }
        onPointerDragged?(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard !isLocked else { return }
        onPointerUp?(event)
    }
}

// MARK: - Right-Side Expand / Collapse Button on Stacked Parent Card

private final class StackToggleButton: NSControl {
    private static let chevronImage = KubaiLineIcon.down.image(size: 12)

    var onToggle: (() -> Void)?

    private let contentStack = NSStackView()
    private let countLabel = NSTextField(labelWithString: "")
    private let chevronContainer = NSView()
    private let chevronImageView = NSImageView()
    private let selectedInsideDot = NSView()
    private var tracking: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var isParentSelectedBlue = false
    private var isLocked = false
    private var chevronDegrees: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 7.5
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        layer?.masksToBounds = false
        focusRingType = .none
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevronContainer.wantsLayer = true
        chevronContainer.translatesAutoresizingMaskIntoConstraints = false

        chevronImageView.image = Self.chevronImage
        chevronImageView.imageScaling = .scaleProportionallyDown
        chevronImageView.translatesAutoresizingMaskIntoConstraints = false
        chevronContainer.addSubview(chevronImageView)

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 4
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.setContentHuggingPriority(.required, for: .horizontal)
        contentStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentStack.addArrangedSubview(countLabel)
        contentStack.addArrangedSubview(chevronContainer)
        addSubview(contentStack)

        selectedInsideDot.wantsLayer = true
        selectedInsideDot.layer?.cornerRadius = 3.25
        selectedInsideDot.layer?.borderWidth = 1.5
        selectedInsideDot.translatesAutoresizingMaskIntoConstraints = false
        selectedInsideDot.isHidden = true
        addSubview(selectedInsideDot)

        let preferredWidth = widthAnchor.constraint(equalToConstant: 46)
        preferredWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 46),
            preferredWidth,

            chevronContainer.widthAnchor.constraint(equalToConstant: 12),
            chevronContainer.heightAnchor.constraint(equalToConstant: 12),
            chevronImageView.centerXAnchor.constraint(equalTo: chevronContainer.centerXAnchor),
            chevronImageView.centerYAnchor.constraint(equalTo: chevronContainer.centerYAnchor),

            contentStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 9),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),

            selectedInsideDot.widthAnchor.constraint(equalToConstant: 6.5),
            selectedInsideDot.heightAnchor.constraint(equalToConstant: 6.5),
            selectedInsideDot.topAnchor.constraint(equalTo: topAnchor, constant: -2),
            selectedInsideDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(
        count: Int,
        isExpanded: Bool,
        hasSelectedChild: Bool,
        isParentSelectedBlue: Bool,
        isLocked: Bool
    ) {
        countLabel.stringValue = "\(count)"
        self.isParentSelectedBlue = isParentSelectedBlue
        self.isLocked = isLocked
        if isLocked {
            isHovered = false
            isPressed = false
        }
        selectedInsideDot.isHidden = isExpanded || !hasSelectedChild
        let a11y = isExpanded
            ? L10n.format("list.stack.collapse_linked", count)
            : L10n.format("list.stack.expand_linked", count)
        setAccessibilityLabel(a11y)
        toolTip = a11y
        needsDisplay = true
        updateAppearance()
    }

    func setChevronDegrees(_ degrees: CGFloat) {
        chevronDegrees = degrees
        applyChevronTransform()
    }

    override func layout() {
        super.layout()
        applyChevronTransform()
    }

    private func applyChevronTransform() {
        guard let layer = chevronContainer.layer else { return }
        let b = chevronContainer.bounds
        guard b.width > 0, b.height > 0 else { return }
        let cx = b.midX
        let cy = b.midY
        let radians = -chevronDegrees * .pi / 180.0
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DRotate(t, radians, 0, 0, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        layer.transform = t
    }

    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateLayer() {
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isParentSelectedBlue {
                // Keep the fine white chevron legible on the blue selection.
                let bg = NSColor.black.withAlphaComponent(isPressed ? 0.26 : (isHovered ? 0.20 : 0.14))
                layer?.backgroundColor = bg.cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
                countLabel.textColor = .white
                chevronImageView.contentTintColor = .white
                selectedInsideDot.layer?.backgroundColor = NSColor.white.cgColor
                selectedInsideDot.layer?.borderColor = VaultColor.accent.cgColor
            } else {
                let bg: NSColor = isPressed
                    ? VaultColor.stackToggleActive
                    : (isHovered ? VaultColor.stackToggleHover : VaultColor.stackToggleBg)
                layer?.backgroundColor = bg.cgColor
                layer?.borderColor = VaultColor.cardBorder.cgColor
                let fg: NSColor = isHovered ? VaultColor.ink : VaultColor.inkSecondary
                countLabel.textColor = fg
                chevronImageView.contentTintColor = isHovered ? VaultColor.ink : VaultColor.iconInk
                selectedInsideDot.layer?.backgroundColor = VaultColor.accent.cgColor
                selectedInsideDot.layer?.borderColor = VaultColor.stackCard0.cgColor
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
        guard !isLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLocked else { return }
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if !isLocked, inside {
            onToggle?()
        }
    }
}

// MARK: - Stacked Parent Card View (Top of Stack with Direct Pull-Down / Flick Support)

private final class CardStackParentView: NSView {
    private static let starSymbolImage = KubaiLineIcon.star.image(size: 13)
    private static let timerSymbolImage = KubaiLineIcon.timer.image(size: 12)

    var onSelect: (() -> Void)?
    var onToggleExpand: (() -> Void)?
    var onDragStart: (() -> CGFloat)?
    var onDragMove: ((CGFloat, CGFloat) -> Void)?
    var onDragEnd: ((CGFloat) -> Void)?

    private let iconBadge = CardIconBadgeView(cornerRadius: 8.5)
    private let titleLabel = NSTextField(labelWithString: "")
    private let starView = NSImageView()
    private let titleSpacer = NSView()
    private let tagDotsView = TagColorDotsClusterView(dotDiameter: 7.5, step: 5, ringWidth: 1.15)
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let expiryPill = NSView()
    private let expiryIcon = NSImageView()
    private let expiryLabel = NSTextField(labelWithString: "")
    private let manualPeerPill = NSView()
    private let manualPeerLabel = NSTextField(labelWithString: "")
    private let dissolvePill = NSView()
    private let dissolveLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    let toggleButton = StackToggleButton()

    private var hasTagColors = false

    private var isManual = false
    private var isSelected = false
    private var isFocused = true
    private var isLocked = false
    private var isHovered = false
    private var dragHighlight: CardDragHighlightState = .normal
    private var badge: CardRowBadge = .none
    private var tracking: NSTrackingArea?

    // Drag gesture state
    private var dragStartWindowY: CGFloat = 0
    private var dragStartProgress: CGFloat = 0
    private var isActiveDrag = false
    private var dragSamples: [(y: CGFloat, t: CFTimeInterval)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = false

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        starView.image = Self.starSymbolImage
        starView.translatesAutoresizingMaskIntoConstraints = false
        starView.setContentHuggingPriority(.required, for: .horizontal)
        starView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleSpacer.translatesAutoresizingMaskIntoConstraints = false
        titleSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        titleSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        expiryPill.wantsLayer = true
        expiryPill.layer?.cornerRadius = 4.5
        expiryPill.layer?.cornerCurve = .continuous
        expiryPill.translatesAutoresizingMaskIntoConstraints = false
        expiryPill.setContentHuggingPriority(.required, for: .horizontal)
        expiryPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        expiryIcon.image = Self.timerSymbolImage
        expiryIcon.translatesAutoresizingMaskIntoConstraints = false
        expiryLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        expiryLabel.translatesAutoresizingMaskIntoConstraints = false
        expiryLabel.setContentHuggingPriority(.required, for: .horizontal)
        expiryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let pillStack = NSStackView(views: [expiryIcon, expiryLabel])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 2.5
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        expiryPill.addSubview(pillStack)

        manualPeerPill.wantsLayer = true
        manualPeerPill.layer?.cornerRadius = 4.5
        manualPeerPill.layer?.cornerCurve = .continuous
        manualPeerPill.translatesAutoresizingMaskIntoConstraints = false
        manualPeerPill.setContentHuggingPriority(.required, for: .horizontal)
        manualPeerPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        manualPeerPill.isHidden = true
        manualPeerLabel.font = .systemFont(ofSize: 10, weight: .medium)
        manualPeerLabel.stringValue = L10n.text("list.manual.peer_badge")
        manualPeerLabel.translatesAutoresizingMaskIntoConstraints = false
        manualPeerLabel.setContentHuggingPriority(.required, for: .horizontal)
        manualPeerLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        manualPeerPill.addSubview(manualPeerLabel)

        dissolvePill.wantsLayer = true
        dissolvePill.layer?.cornerRadius = 5
        dissolvePill.layer?.cornerCurve = .continuous
        dissolvePill.translatesAutoresizingMaskIntoConstraints = false
        dissolvePill.setContentHuggingPriority(.required, for: .horizontal)
        dissolvePill.setContentCompressionResistancePriority(.required, for: .horizontal)
        dissolvePill.isHidden = true
        dissolveLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        dissolveLabel.textColor = .white
        dissolveLabel.stringValue = L10n.text("list.manual.will_dissolve")
        dissolveLabel.translatesAutoresizingMaskIntoConstraints = false
        dissolvePill.addSubview(dissolveLabel)

        let titleLine = NSStackView(views: [titleLabel, starView, manualPeerPill, expiryPill, titleSpacer, tagDotsView])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = 5
        titleLine.setCustomSpacing(4, after: titleLabel)

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(titleLine)
        textStack.addArrangedSubview(subtitleLabel)

        toggleButton.onToggle = { [weak self] in
            self?.onToggleExpand?()
        }

        addSubview(iconBadge)
        addSubview(textStack)
        addSubview(dissolvePill)
        addSubview(toggleButton)

        // Icon starts at 12pt from outer left edge -> 0.00pt aligned with standalone rows.
        NSLayoutConstraint.activate([
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 34),
            iconBadge.heightAnchor.constraint(equalToConstant: 34),

            textStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: toggleButton.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            titleLine.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualTo: textStack.widthAnchor),

            dissolvePill.trailingAnchor.constraint(equalTo: toggleButton.leadingAnchor, constant: -6),
            dissolvePill.centerYAnchor.constraint(equalTo: centerYAnchor),
            dissolveLabel.topAnchor.constraint(equalTo: dissolvePill.topAnchor, constant: 2),
            dissolveLabel.bottomAnchor.constraint(equalTo: dissolvePill.bottomAnchor, constant: -2),
            dissolveLabel.leadingAnchor.constraint(equalTo: dissolvePill.leadingAnchor, constant: 6),
            dissolveLabel.trailingAnchor.constraint(equalTo: dissolvePill.trailingAnchor, constant: -6),

            toggleButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            toggleButton.centerYAnchor.constraint(equalTo: centerYAnchor),

            manualPeerLabel.topAnchor.constraint(equalTo: manualPeerPill.topAnchor, constant: 1.5),
            manualPeerLabel.bottomAnchor.constraint(equalTo: manualPeerPill.bottomAnchor, constant: -1.5),
            manualPeerLabel.leadingAnchor.constraint(equalTo: manualPeerPill.leadingAnchor, constant: 5),
            manualPeerLabel.trailingAnchor.constraint(equalTo: manualPeerPill.trailingAnchor, constant: -5),

            pillStack.topAnchor.constraint(equalTo: expiryPill.topAnchor, constant: 1.5),
            pillStack.bottomAnchor.constraint(equalTo: expiryPill.bottomAnchor, constant: -1.5),
            pillStack.leadingAnchor.constraint(equalTo: expiryPill.leadingAnchor, constant: 5.5),
            pillStack.trailingAnchor.constraint(equalTo: expiryPill.trailingAnchor, constant: -5.5)
        ])
    }

    func configure(
        card: Card,
        subtitle: String?,
        badge: CardRowBadge,
        tagColors: [TagColor],
        childCount: Int,
        isManual: Bool,
        isExpanded: Bool,
        hasSelectedChild: Bool,
        isSelected: Bool,
        isFocused: Bool,
        isLocked: Bool
    ) {
        self.badge = badge
        self.isManual = isManual
        self.hasTagColors = !tagColors.isEmpty
        manualPeerPill.isHidden = !isManual
        manualPeerLabel.stringValue = L10n.text("list.manual.peer_badge")
        dissolveLabel.stringValue = L10n.text("list.manual.will_dissolve")
        iconBadge.configure(for: card, isActiveAccent: isSelected && isFocused)
        titleLabel.stringValue = card.title.isEmpty ? L10n.text("list.untitled") : card.title
        starView.isHidden = !card.favorite
        tagDotsView.configure(colors: tagColors)
        tagDotsView.isHidden = tagColors.isEmpty || dragHighlight == .dissolvePreview

        let hasSub = !(subtitle ?? "").isEmpty
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = !hasSub

        configureRowBadge(badge, label: expiryLabel, icon: expiryIcon, pill: expiryPill, spacer: titleSpacer)
        applySelection(
            childCount: childCount,
            isExpanded: isExpanded,
            hasSelectedChild: hasSelectedChild,
            isSelected: isSelected,
            isFocused: isFocused,
            isLocked: isLocked
        )
    }

    func setDragHighlight(_ state: CardDragHighlightState) {
        guard dragHighlight != state else { return }
        dragHighlight = state
        dissolvePill.isHidden = state != .dissolvePreview
        tagDotsView.isHidden = !hasTagColors || state == .dissolvePreview
        needsDisplay = true
        updateAppearance()
    }

    func applyCenteredTransform(scale: CGFloat, translateX: CGFloat) {
        if abs(scale - 1) < 0.0002 && abs(translateX) < 0.05 {
            layer?.transform = CATransform3DIdentity
        } else {
            layer?.transform = centeredLayerTransform(bounds: bounds, scale: scale, translateX: translateX)
        }
    }

    func applySelection(
        childCount: Int,
        isExpanded: Bool,
        hasSelectedChild: Bool,
        isSelected: Bool,
        isFocused: Bool,
        isLocked: Bool
    ) {
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isLocked = isLocked
        if isLocked {
            isHovered = false
        }
        toggleButton.configure(
            count: isManual ? (childCount + 1) : childCount,
            isExpanded: isExpanded,
            hasSelectedChild: hasSelectedChild,
            isParentSelectedBlue: isSelected && isFocused && dragHighlight != .targetLocked && dragHighlight != .targetRejected && dragHighlight != .dissolvePreview,
            isLocked: isLocked
        )
        needsDisplay = true
        updateAppearance()
    }

    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit.isDescendant(of: toggleButton) { return hit }
        return self
    }

    override func updateLayer() {
        updateAppearance()
    }

    private func updateAppearance() {
        let activeBlue = isSelected && isFocused && dragHighlight != .targetLocked && dragHighlight != .targetRejected && dragHighlight != .dissolvePreview
        iconBadge.setActiveAccent(activeBlue)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            dissolvePill.layer?.backgroundColor = VaultColor.accent.cgColor
            switch dragHighlight {
            case .targetLocked:
                layer?.backgroundColor = VaultColor.stackCard0.cgColor
                layer?.borderWidth = 1.5
                layer?.borderColor = VaultColor.accent.cgColor
                layer?.shadowColor = VaultColor.accent.cgColor
                layer?.shadowOpacity = isDark ? 0.34 : 0.22
                layer?.shadowRadius = 9
                layer?.shadowOffset = CGSize(width: 0, height: -2)
                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                tagDotsView.updateAppearance(ringColor: VaultColor.stackCard0, selectedProgress: 0)
                manualPeerPill.layer?.backgroundColor = VaultColor.accentSoft.cgColor
                manualPeerLabel.textColor = VaultColor.accentText
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
                return

            case .targetRejected:
                let rejectedBg = compositedSRGBColor(VaultColor.dangerBg, over: VaultColor.stackCard0)
                layer?.backgroundColor = rejectedBg
                layer?.borderWidth = 1.5
                layer?.borderColor = VaultColor.dangerInk.cgColor
                layer?.shadowOpacity = 0
                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                tagDotsView.updateAppearance(ringColor: NSColor(cgColor: rejectedBg) ?? VaultColor.stackCard0, selectedProgress: 0)
                manualPeerPill.layer?.backgroundColor = VaultColor.pillBg.cgColor
                manualPeerLabel.textColor = VaultColor.inkSecondary
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
                return

            case .dissolvePreview:
                layer?.backgroundColor = compositedSRGBColor(VaultColor.accentSoft, over: VaultColor.stackCard0)
                layer?.borderWidth = 1.5
                layer?.borderColor = VaultColor.accent.cgColor
                layer?.shadowOpacity = 0
                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                manualPeerPill.layer?.backgroundColor = VaultColor.accentSoft.cgColor
                manualPeerLabel.textColor = VaultColor.accentText
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
                return

            default:
                layer?.borderWidth = 1
            }

            if activeBlue {
                layer?.backgroundColor = VaultColor.accent.cgColor
                layer?.borderColor = NSColor.clear.cgColor
                layer?.shadowColor = VaultColor.accent.cgColor
                layer?.shadowOpacity = isDark ? 0.34 : 0.24
                layer?.shadowRadius = 4
                layer?.shadowOffset = CGSize(width: 0, height: -2)

                titleLabel.textColor = .white
                subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.84)
                starView.contentTintColor = .white
                tagDotsView.updateAppearance(ringColor: VaultColor.accent, selectedProgress: 1)
                manualPeerPill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
                manualPeerLabel.textColor = .white
                applyBadgeColors(badge, activeBlue: true, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
            } else {
                let rowRingColor: NSColor
                if isSelected {
                    // Composite over opaque stackCard0 so folded child cards underneath never bleed through.
                    let selectedBg = compositedSRGBColor(VaultColor.sidebarSelection, over: VaultColor.stackCard0)
                    layer?.backgroundColor = selectedBg
                    layer?.borderColor = VaultColor.stackBorder.cgColor
                    rowRingColor = NSColor(cgColor: selectedBg) ?? VaultColor.stackCard0
                } else if !isLocked && isHovered {
                    layer?.backgroundColor = VaultColor.stackParentHover.cgColor
                    layer?.borderColor = VaultColor.stackBorderHover.cgColor
                    rowRingColor = VaultColor.stackParentHover
                } else {
                    layer?.backgroundColor = VaultColor.stackCard0.cgColor
                    layer?.borderColor = VaultColor.stackBorder.cgColor
                    rowRingColor = VaultColor.stackCard0
                }
                layer?.shadowColor = NSColor.black.cgColor
                layer?.shadowOpacity = isDark ? 0.36 : 0.065
                layer?.shadowRadius = isDark ? 3.5 : 2
                layer?.shadowOffset = CGSize(width: 0, height: isDark ? -1.5 : -1)

                titleLabel.textColor = VaultColor.ink
                subtitleLabel.textColor = VaultColor.inkSecondary
                starView.contentTintColor = VaultColor.favoriteInk
                tagDotsView.updateAppearance(ringColor: rowRingColor, selectedProgress: 0)
                manualPeerPill.layer?.backgroundColor = VaultColor.accentSoft.cgColor
                manualPeerLabel.textColor = VaultColor.accentText
                applyBadgeColors(badge, activeBlue: false, pill: expiryPill, icon: expiryIcon, label: expiryLabel)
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
        guard !isLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLocked else { return }
        let localPt = convert(event.locationInWindow, from: nil)
        if toggleButton.frame.contains(localPt) {
            return
        }
        dragStartWindowY = event.locationInWindow.y
        isActiveDrag = false
        let now = CACurrentMediaTime()
        dragSamples = [(y: event.locationInWindow.y, t: now)]
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isLocked else { return }
        // AppKit window Y increases upward, so pulling downward gives positive dy = startY - currentY.
        let dy = dragStartWindowY - event.locationInWindow.y
        if !isActiveDrag, abs(dy) > 7 {
            isActiveDrag = true
            dragStartProgress = onDragStart?() ?? 0
        }
        guard isActiveDrag else { return }

        let now = CACurrentMediaTime()
        dragSamples.append((y: event.locationInWindow.y, t: now))
        while dragSamples.count > 6, now - dragSamples[0].t > 0.09 {
            dragSamples.removeFirst()
        }
        onDragMove?(dragStartProgress, dy)
    }

    override func mouseUp(with event: NSEvent) {
        guard !isLocked else { return }
        if isActiveDrag {
            isActiveDrag = false
            let first = dragSamples.first ?? (y: dragStartWindowY, t: CACurrentMediaTime())
            let last = dragSamples.last ?? first
            let dt = max(0.016, last.t - first.t)
            // Positive downward velocity in points/sec
            let vPx = (first.y - last.y) / CGFloat(dt)
            onDragEnd?(vPx)
            return
        }
        let localPt = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPt), !toggleButton.frame.contains(localPt) {
            onSelect?()
        }
    }
}

// MARK: - Stacked Child Card View

private final class CardStackChildView: NSView {
    private static let starSymbolImage = KubaiLineIcon.star.image(size: 12)
    private static let timerSymbolImage = KubaiLineIcon.timer.image(size: 12)

    var onSelect: ((UUID) -> Void)?
    var onPeekExpand: (() -> Void)?
    var onDetach: ((UUID) -> Void)?
    var onPromoteCover: ((UUID) -> Void)?
    var onPointerDown: ((UUID, NSEvent) -> Void)?
    var onPointerDragged: ((NSEvent) -> Void)?
    var onPointerUp: ((NSEvent) -> Void)?
    private(set) var cardID: UUID = UUID()

    private let chargeBorderLayer = CardChargeBorderLayer(cornerRadius: 10)
    private let selectionOverlay = NSView()
    private let innerView = NSView()
    private let iconBadge = CardIconBadgeView(cornerRadius: 7.5)
    private let titleLabel = NSTextField(labelWithString: "")
    private let starView = NSImageView()
    private let titleSpacer = NSView()
    private let expiryPill = NSView()
    private let expiryIcon = NSImageView()
    private let expiryLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let trailingAccessoryStack = NSStackView()
    private let categoryPill = NSView()
    private let categoryLabel = NSTextField(labelWithString: "")
    private let promoteButton = MiniCardPillButton()
    private let detachButton = MiniCardPillButton()

    private var pressSelection = CardPressSelectionTransition()
    private var depthIndex = 0
    private var isManual = false
    private var isExpanded = false
    private var isAnimating = false
    private var visualProgress: CGFloat = 0
    private var isSelected = false
    private var isFocused = true
    private var isLocked = false
    private var isHovered = false
    private var isCardInteractive = false
    private var isPeekInteractive = false
    private var badge: CardRowBadge = .none
    private let tagDotsView = TagColorDotsClusterView(dotDiameter: 7, step: 4.5, ringWidth: 1.1)
    private var tracking: NSTrackingArea?

    private var canHover: Bool {
        !isLocked && isExpanded && !isAnimating && isCardInteractive
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = false
        layer?.addSublayer(chargeBorderLayer)

        selectionOverlay.wantsLayer = true
        selectionOverlay.layer?.cornerRadius = 10
        selectionOverlay.layer?.cornerCurve = .continuous
        selectionOverlay.translatesAutoresizingMaskIntoConstraints = false
        selectionOverlay.isHidden = true
        addSubview(selectionOverlay)

        innerView.wantsLayer = true
        innerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(innerView)

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        starView.image = Self.starSymbolImage
        starView.translatesAutoresizingMaskIntoConstraints = false
        starView.setContentHuggingPriority(.required, for: .horizontal)
        starView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleSpacer.translatesAutoresizingMaskIntoConstraints = false
        titleSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        titleSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        expiryPill.wantsLayer = true
        expiryPill.layer?.cornerRadius = 4.5
        expiryPill.layer?.cornerCurve = .continuous
        expiryPill.translatesAutoresizingMaskIntoConstraints = false
        expiryPill.setContentHuggingPriority(.required, for: .horizontal)
        expiryPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        expiryIcon.image = Self.timerSymbolImage
        expiryIcon.translatesAutoresizingMaskIntoConstraints = false
        expiryLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        expiryLabel.translatesAutoresizingMaskIntoConstraints = false
        expiryLabel.setContentHuggingPriority(.required, for: .horizontal)
        expiryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let pillStack = NSStackView(views: [expiryIcon, expiryLabel])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 2
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        expiryPill.addSubview(pillStack)

        let titleLine = NSStackView(views: [titleLabel, starView, expiryPill, titleSpacer, tagDotsView])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = 4

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(titleLine)
        textStack.addArrangedSubview(subtitleLabel)

        categoryPill.wantsLayer = true
        categoryPill.layer?.cornerRadius = 4.5
        categoryPill.layer?.cornerCurve = .continuous
        categoryPill.translatesAutoresizingMaskIntoConstraints = false
        categoryPill.setContentHuggingPriority(.required, for: .horizontal)
        categoryPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        categoryLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        categoryLabel.translatesAutoresizingMaskIntoConstraints = false
        categoryLabel.setContentHuggingPriority(.required, for: .horizontal)
        categoryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        categoryPill.addSubview(categoryLabel)

        promoteButton.onClick = { [weak self] in
            guard let self else { return }
            self.onPromoteCover?(self.cardID)
        }
        detachButton.onClick = { [weak self] in
            guard let self else { return }
            self.onDetach?(self.cardID)
        }

        trailingAccessoryStack.orientation = .horizontal
        trailingAccessoryStack.alignment = .centerY
        trailingAccessoryStack.spacing = 4
        trailingAccessoryStack.translatesAutoresizingMaskIntoConstraints = false
        trailingAccessoryStack.setHuggingPriority(.required, for: .horizontal)
        trailingAccessoryStack.setClippingResistancePriority(.required, for: .horizontal)
        trailingAccessoryStack.addArrangedSubview(categoryPill)
        trailingAccessoryStack.addArrangedSubview(promoteButton)
        trailingAccessoryStack.addArrangedSubview(detachButton)

        innerView.addSubview(iconBadge)
        innerView.addSubview(textStack)
        innerView.addSubview(trailingAccessoryStack)

        NSLayoutConstraint.activate([
            selectionOverlay.topAnchor.constraint(equalTo: topAnchor),
            selectionOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            selectionOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectionOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),

            innerView.topAnchor.constraint(equalTo: topAnchor),
            innerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            innerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            innerView.trailingAnchor.constraint(equalTo: trailingAnchor),

            iconBadge.leadingAnchor.constraint(equalTo: innerView.leadingAnchor, constant: 11),
            iconBadge.centerYAnchor.constraint(equalTo: innerView.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 30),
            iconBadge.heightAnchor.constraint(equalToConstant: 30),

            textStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: trailingAccessoryStack.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: innerView.centerYAnchor),

            titleLine.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualTo: textStack.widthAnchor),

            trailingAccessoryStack.trailingAnchor.constraint(equalTo: innerView.trailingAnchor, constant: -11),
            trailingAccessoryStack.centerYAnchor.constraint(equalTo: innerView.centerYAnchor),

            categoryLabel.topAnchor.constraint(equalTo: categoryPill.topAnchor, constant: 2),
            categoryLabel.bottomAnchor.constraint(equalTo: categoryPill.bottomAnchor, constant: -2),
            categoryLabel.leadingAnchor.constraint(equalTo: categoryPill.leadingAnchor, constant: 6),
            categoryLabel.trailingAnchor.constraint(equalTo: categoryPill.trailingAnchor, constant: -6),

            pillStack.topAnchor.constraint(equalTo: expiryPill.topAnchor, constant: 1.5),
            pillStack.bottomAnchor.constraint(equalTo: expiryPill.bottomAnchor, constant: -1.5),
            pillStack.leadingAnchor.constraint(equalTo: expiryPill.leadingAnchor, constant: 5),
            pillStack.trailingAnchor.constraint(equalTo: expiryPill.trailingAnchor, constant: -5)
        ])
    }

    func configure(
        model: CardStackChildModel,
        depthIndex: Int,
        isExpanded: Bool,
        isAnimating: Bool,
        isFocused: Bool,
        isLocked: Bool
    ) {
        self.cardID = model.card.id
        self.depthIndex = depthIndex
        self.badge = model.badge
        self.isManual = model.isManual
        categoryPill.isHidden = model.isManual
        promoteButton.isHidden = !model.isManual
        detachButton.isHidden = !model.isManual
        if !isAnimating {
            self.visualProgress = isExpanded ? 1 : 0
        }
        iconBadge.configure(for: model.card, isActiveAccent: model.isSelected && isFocused && visualProgress > 0.12)
        titleLabel.stringValue = model.card.title.isEmpty ? L10n.text("list.untitled") : model.card.title
        starView.isHidden = !model.card.favorite
        tagDotsView.configure(colors: model.tagColors)

        let hasSub = !(model.subtitle ?? "").isEmpty
        subtitleLabel.stringValue = model.subtitle ?? ""
        subtitleLabel.isHidden = !hasSub
        categoryLabel.stringValue = model.categoryTitle

        configureRowBadge(model.badge, label: expiryLabel, icon: expiryIcon, pill: expiryPill, spacer: titleSpacer)
        applySelection(isExpanded: isExpanded, isAnimating: isAnimating, isSelected: model.isSelected, isFocused: isFocused, isLocked: isLocked)
    }

    func applySelection(isExpanded: Bool, isAnimating: Bool, isSelected: Bool, isFocused: Bool, isLocked: Bool) {
        let prevCanHover = canHover
        self.isExpanded = isExpanded
        self.isAnimating = isAnimating
        if !isAnimating {
            self.visualProgress = isExpanded ? 1 : 0
        }
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isLocked = isLocked
        if !canHover {
            isHovered = false
        }
        if prevCanHover != canHover {
            syncTrackingArea()
        }
        needsDisplay = true
        updateAppearance()
    }

    func setAnimating(_ animating: Bool) {
        guard isAnimating != animating else { return }
        let prevCanHover = canHover
        isAnimating = animating
        if !isAnimating {
            visualProgress = isExpanded ? 1 : 0
        }
        if !canHover && isHovered {
            isHovered = false
        }
        if prevCanHover != canHover {
            syncTrackingArea()
        }
        needsDisplay = true
        updateAppearance()
    }

    func setVisualProgress(_ progress: CGFloat) {
        let clamped = CardStackMath.clamp(progress, 0, 1)
        guard abs(clamped - visualProgress) > 0.0005 else { return }
        visualProgress = clamped
        updateAppearance()
    }

    func setContentOpacity(_ opacity: CGFloat) {
        innerView.alphaValue = opacity
    }

    func setInteraction(cardInteractive: Bool, peekInteractive: Bool) {
        let prevCanHover = canHover
        self.isCardInteractive = cardInteractive
        self.isPeekInteractive = peekInteractive
        if !canHover && isHovered {
            isHovered = false
            needsDisplay = true
        }
        if prevCanHover != canHover {
            syncTrackingArea()
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isCardInteractive || isPeekInteractive else { return nil }
        guard let hit = super.hitTest(point) else { return nil }
        if !promoteButton.isHidden, hit.isDescendant(of: promoteButton) { return hit }
        if !detachButton.isHidden, hit.isDescendant(of: detachButton) { return hit }
        return self
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        updateAppearance()
    }

    private func updateAppearance() {
        let expandBlend = CardStackMath.smoothstep(CardStackMath.clamp(visualProgress, 0, 1))
        // Smoothly fades the selected blue fill & shadow out while sliding upward into collapse (and back in on expand).
        let selectionAlpha: CGFloat = isSelected
            ? CardStackMath.smoothstep(CardStackMath.clamp((visualProgress - 0.12) / 0.68, 0, 1)) * (1 - pressSelection.exitProgress)
            : 0
        let activeBlue = isSelected && isFocused && selectionAlpha > 0.01
        let selectedProgress = activeBlue ? 1 - pressSelection.exitProgress : 0
        iconBadge.setActiveAccentProgress(selectedProgress)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

            let collapsedBg: NSColor
            switch depthIndex {
            case 0: collapsedBg = VaultColor.stackCard1
            case 1: collapsedBg = VaultColor.stackCard2
            default: collapsedBg = VaultColor.stackCard3
            }
            let expandedBg: NSColor = (canHover && isHovered && !isSelected)
                ? VaultColor.stackChildHover
                : VaultColor.stackChildBg
            layer?.backgroundColor = blendedSRGBColor(collapsedBg, expandedBg, t: expandBlend)

            if selectionAlpha > 0.001 {
                selectionOverlay.isHidden = false
                selectionOverlay.alphaValue = selectionAlpha
                selectionOverlay.layer?.backgroundColor = (isFocused ? VaultColor.accent : VaultColor.sidebarSelection).cgColor
            } else {
                selectionOverlay.isHidden = true
                selectionOverlay.alphaValue = 0
            }

            if activeBlue {
                layer?.borderColor = blendedSRGBColor(VaultColor.stackBorder, NSColor.clear, t: selectionAlpha)
                let baseShadowOpacity: Float = isDark ? 0.28 : 0.04
                let blueShadowOpacity: Float = isDark ? 0.34 : 0.24
                layer?.shadowColor = blendedSRGBColor(NSColor.black, VaultColor.accent, t: selectionAlpha)
                layer?.shadowOpacity = baseShadowOpacity + (blueShadowOpacity - baseShadowOpacity) * Float(selectionAlpha)
                layer?.shadowRadius = (isDark ? 2.5 : 1.5) + (4 - (isDark ? 2.5 : 1.5)) * selectionAlpha
                layer?.shadowOffset = CGSize(width: 0, height: -1 - selectionAlpha)

            } else {
                layer?.borderColor = VaultColor.stackBorder.cgColor
                layer?.shadowColor = NSColor.black.cgColor
                layer?.shadowOpacity = isDark ? 0.28 : 0.04
                layer?.shadowRadius = isDark ? 2.5 : 1.5
                layer?.shadowOffset = CGSize(width: 0, height: -1)

            }
            titleLabel.textColor = blendedCardColor(VaultColor.ink, .white, t: selectedProgress)
            subtitleLabel.textColor = blendedCardColor(VaultColor.inkSecondary, NSColor.white.withAlphaComponent(0.86), t: selectedProgress)
            starView.contentTintColor = blendedCardColor(VaultColor.favoriteInk, .white, t: selectedProgress)
            let childRingColor: NSColor = isSelected && !activeBlue
                ? (NSColor(cgColor: compositedSRGBColor(VaultColor.sidebarSelection, over: expandedBg)) ?? expandedBg)
                : expandedBg
            tagDotsView.updateAppearance(ringColor: childRingColor, selectedProgress: selectedProgress)
            categoryPill.layer?.backgroundColor = blendedCardColor(VaultColor.pillBg, NSColor.white.withAlphaComponent(0.20), t: selectedProgress).cgColor
            categoryLabel.textColor = blendedCardColor(VaultColor.inkTertiary, NSColor.white.withAlphaComponent(0.94), t: selectedProgress)
            if isManual {
                promoteButton.configure(title: L10n.text("list.manual.set_cover"), activeBlue: activeBlue, selectionProgress: selectedProgress)
                detachButton.configure(title: L10n.text("list.manual.detach"), activeBlue: activeBlue, selectionProgress: selectedProgress)
            }
            applyBadgeColors(badge, activeBlue: activeBlue, pill: expiryPill, icon: expiryIcon, label: expiryLabel,
                             selectionProgress: selectedProgress)
        }
    }

    private func syncTrackingArea() {
        if let tracking {
            removeTrackingArea(tracking)
            self.tracking = nil
        }
        guard canHover, !bounds.isEmpty else { return }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        syncTrackingArea()
    }

    override func mouseEntered(with event: NSEvent) {
        guard canHover else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    func beginPressSelection() { pressSelection.begin() }

    func updatePressSelection(progress: CGFloat) {
        pressSelection.update(progress: progress)
        updateAppearance()
    }

    func restorePressSelection(animated: Bool) {
        pressSelection.restore(animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        updateAppearance()
    }

    func stepPressSelectionReturn(dt: CGFloat) -> Bool {
        let chargeActive = chargeBorderLayer.stepDismissal(dt: dt)
        guard pressSelection.isReturning else { return chargeActive }
        let active = pressSelection.step(dt: dt)
        updateAppearance()
        return active || chargeActive
    }

    func dismissChargeProgress(animated: Bool) {
        chargeBorderLayer.dismiss(animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func setChargeProgress(_ progress: CGFloat) {
        if progress <= 0 {
            chargeBorderLayer.reset()
        } else {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                chargeBorderLayer.update(progress: progress, in: bounds, strokeColor: VaultColor.accent.cgColor)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLocked else { return }
        if isCardInteractive {
            if isManual, let onPointerDown {
                onPointerDown(cardID, event)
            } else {
                onSelect?(cardID)
            }
        } else if isPeekInteractive {
            onPeekExpand?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isLocked, isManual, isCardInteractive else { return }
        onPointerDragged?(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard !isLocked, isManual, isCardInteractive else { return }
        onPointerUp?(event)
    }
}

// MARK: - Complete Linked Card Stack Group View

private final class CardStackGroupView: NSView {
    var onSelectCard: ((UUID) -> Void)?
    var onToggleExpand: (() -> Void)?
    var onPeekExpand: (() -> Void)?
    var onDragStart: (() -> CGFloat)?
    var onDragMove: ((CGFloat, CGFloat) -> Void)?
    var onDragEnd: ((CGFloat) -> Void)?
    var onDetachChild: ((UUID) -> Void)?
    var onPromoteChild: ((UUID) -> Void)?
    var onChildPointerDown: ((UUID, NSEvent) -> Void)?
    var onChildPointerDragged: ((NSEvent) -> Void)?
    var onChildPointerUp: ((NSEvent) -> Void)?

    private(set) var anchorID: UUID = UUID()
    private(set) var isManual: Bool = false
    private(set) var isExpanded: Bool = false
    private(set) var isAnimating: Bool = false
    var childCount: Int { childViews.count }

    private let railView = NSView()
    private let parentView = CardStackParentView()
    private var childViews: [CardStackChildView] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        railView.wantsLayer = true
        railView.layer?.cornerRadius = 0.75
        addSubview(railView)

        parentView.onSelect = { [weak self] in
            guard let self else { return }
            self.onSelectCard?(self.anchorID)
        }
        parentView.onToggleExpand = { [weak self] in
            self?.onToggleExpand?()
        }
        parentView.onDragStart = { [weak self] in
            self?.onDragStart?() ?? 0
        }
        parentView.onDragMove = { [weak self] startProg, dy in
            self?.onDragMove?(startProg, dy)
        }
        parentView.onDragEnd = { [weak self] velocityPx in
            self?.onDragEnd?(velocityPx)
        }
        addSubview(parentView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            railView.layer?.backgroundColor = VaultColor.stackRailLine.cgColor
        }
    }

    func configure(
        anchor: Card,
        anchorSubtitle: String?,
        anchorBadge: CardRowBadge,
        anchorTagColors: [TagColor],
        children: [CardStackChildModel],
        isManual: Bool,
        isExpanded: Bool,
        isAnimating: Bool,
        isAnchorSelected: Bool,
        isFocused: Bool,
        isLocked: Bool
    ) {
        self.anchorID = anchor.id
        self.isManual = isManual
        self.isExpanded = isExpanded
        self.isAnimating = isAnimating

        // Ensure child view count matches and keep strict back-to-front z-order beneath parentView
        if childViews.count != children.count {
            childViews.forEach { $0.removeFromSuperview() }
            childViews = children.map { _ in
                let v = CardStackChildView()
                v.onSelect = { [weak self] id in self?.onSelectCard?(id) }
                v.onPeekExpand = { [weak self] in self?.onPeekExpand?() }
                v.onDetach = { [weak self] id in self?.onDetachChild?(id) }
                v.onPromoteCover = { [weak self] id in self?.onPromoteChild?(id) }
                v.onPointerDown = { [weak self] id, ev in self?.onChildPointerDown?(id, ev) }
                v.onPointerDragged = { [weak self] ev in self?.onChildPointerDragged?(ev) }
                v.onPointerUp = { [weak self] ev in self?.onChildPointerUp?(ev) }
                return v
            }
            for childView in childViews.reversed() {
                addSubview(childView, positioned: .below, relativeTo: parentView)
            }
        }

        let hasSelectedChild = children.contains(where: \.isSelected)
        parentView.configure(
            card: anchor,
            subtitle: anchorSubtitle,
            badge: anchorBadge,
            tagColors: anchorTagColors,
            childCount: children.count,
            isManual: isManual,
            isExpanded: isExpanded,
            hasSelectedChild: hasSelectedChild,
            isSelected: isAnchorSelected,
            isFocused: isFocused,
            isLocked: isLocked
        )

        for (idx, model) in children.enumerated() {
            childViews[idx].configure(
                model: model,
                depthIndex: min(idx, CardStackMetrics.maxVisiblePeekLayers - 1),
                isExpanded: isExpanded,
                isAnimating: isAnimating,
                isFocused: isFocused,
                isLocked: isLocked
            )
        }
        needsDisplay = true
    }

    func setExpandedState(_ expanded: Bool, isAnimating: Bool, selectedCardID: UUID?, isFocused: Bool, isLocked: Bool) {
        self.isExpanded = expanded
        self.isAnimating = isAnimating
        applySelection(selectedCardID: selectedCardID, isFocused: isFocused, isLocked: isLocked)
    }

    func setAnimating(_ animating: Bool) {
        guard isAnimating != animating else { return }
        isAnimating = animating
        for childView in childViews {
            childView.setAnimating(animating)
        }
    }

    func applySelection(selectedCardID: UUID?, isFocused: Bool, isLocked: Bool) {
        let hasSelectedChild = childViews.contains { $0.cardID == selectedCardID }
        parentView.applySelection(
            childCount: childViews.count,
            isExpanded: isExpanded,
            hasSelectedChild: hasSelectedChild,
            isSelected: anchorID == selectedCardID,
            isFocused: isFocused,
            isLocked: isLocked
        )
        for childView in childViews {
            childView.applySelection(
                isExpanded: isExpanded,
                isAnimating: isAnimating,
                isSelected: childView.cardID == selectedCardID,
                isFocused: isFocused,
                isLocked: isLocked
            )
        }
    }

    func applyGeometry(_ geom: CardStackPhysicsState.Geometry, width: CGFloat) {
        let grid = CardListPixelGrid(view: self)
        grid.setFrame(of: parentView, to: NSRect(x: 0, y: 0, width: width, height: CardStackMetrics.parentHeight))
        parentView.toggleButton.setChevronDegrees(geom.chevronDegrees)

        grid.setFrame(of: railView, to: NSRect(x: 17, y: CardStackMetrics.parentHeight, width: 1.5, height: geom.railHeight))
        railView.alphaValue = geom.railOpacity

        let count = min(childViews.count, geom.children.count)
        let expandedWidth = grid.align(max(40, width - CardStackMetrics.childIndent))
        for i in 0..<count {
            let cg = geom.children[i]
            let unscaledW = max(40, width - cg.indentX)
            let desiredVisualW = unscaledW * cg.scaleX
            let desiredCenterX = cg.indentX + unscaledW * 0.5
            // Keep childView frame size constant at `expandedWidth` so Auto Layout never re-runs mid-expand,
            // preventing subview vertical jitter; horizontal peek scaling is handled purely on the layer.
            let frameX = grid.align(desiredCenterX - expandedWidth * 0.5)
            let frameY = grid.align(cg.y)
            let childView = childViews[i]
            let nextFrame = NSRect(x: frameX, y: frameY, width: expandedWidth, height: cg.height)
            if childView.frame != nextFrame {
                childView.frame = nextFrame
            }
            let ratioX = desiredVisualW / expandedWidth
            if abs(ratioX - 1) > 0.001 {
                let cx = childView.bounds.midX
                let cy = childView.bounds.midY
                var t = CATransform3DIdentity
                t = CATransform3DTranslate(t, cx, cy, 0)
                t = CATransform3DScale(t, ratioX, 1, 1)
                t = CATransform3DTranslate(t, -cx, -cy, 0)
                childView.layer?.transform = t
            } else {
                childView.layer?.transform = CATransform3DIdentity
            }
            childView.alphaValue = cg.wrapOpacity
            childView.setVisualProgress(cg.progress)
            childView.setContentOpacity(cg.contentOpacity)
            childView.setInteraction(cardInteractive: cg.isCardInteractive, peekInteractive: cg.isPeekInteractive)
        }
    }

    func frameInSuperview(forChildID cardID: UUID) -> NSRect? {
        guard let childView = childViews.first(where: { $0.cardID == cardID }) else { return nil }
        return childView.frame.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    func localFrame(forChildID cardID: UUID) -> NSRect? {
        childViews.first(where: { $0.cardID == cardID })?.frame
    }

    func setParentDragHighlight(_ state: CardDragHighlightState) {
        parentView.setDragHighlight(state)
    }

    func applyParentCenteredTransform(scale: CGFloat, translateX: CGFloat) {
        parentView.applyCenteredTransform(scale: scale, translateX: translateX)
    }

    func setChildChargeProgress(cardID: UUID, progress: CGFloat) {
        childViews.first(where: { $0.cardID == cardID })?.setChargeProgress(progress)
    }

    func dismissChildChargeProgress(cardID: UUID, animated: Bool) {
        childViews.first(where: { $0.cardID == cardID })?.dismissChargeProgress(animated: animated)
    }

    func beginChildPressSelection(cardID: UUID) {
        childViews.first(where: { $0.cardID == cardID })?.beginPressSelection()
    }

    func updateChildPressSelection(cardID: UUID, progress: CGFloat) {
        childViews.first(where: { $0.cardID == cardID })?.updatePressSelection(progress: progress)
    }

    func restoreChildPressSelection(cardID: UUID, animated: Bool) {
        childViews.first(where: { $0.cardID == cardID })?.restorePressSelection(animated: animated)
    }

    func stepChildPressSelectionReturns(dt: CGFloat) -> Bool {
        var active = false
        for child in childViews {
            if child.stepPressSelectionReturn(dt: dt) { active = true }
        }
        return active
    }

    func applyChildPressScale(cardID: UUID, scale: CGFloat) {
        guard let childView = childViews.first(where: { $0.cardID == cardID }) else { return }
        if abs(scale - 1) < 0.0002 {
            childView.layer?.transform = CATransform3DIdentity
        } else {
            childView.layer?.transform = centeredLayerTransform(bounds: childView.bounds, scale: scale)
        }
    }

    func setChildHiddenForDrag(cardID: UUID, hidden: Bool) {
        guard let childView = childViews.first(where: { $0.cardID == cardID }) else { return }
        childView.alphaValue = hidden ? 0 : 1
    }

    func applyChildFlip(cardID: UUID, dx: CGFloat, dy: CGFloat, scale: CGFloat, elevate: Bool) {
        guard let childView = childViews.first(where: { $0.cardID == cardID }) else { return }
        childView.layer?.zPosition = elevate ? 34 : 0
        childView.layer?.transform = centeredLayerTransform(
            bounds: childView.bounds,
            scale: scale,
            translateX: dx,
            translateY: dy
        )
    }

    func clearChildFlip(cardID: UUID) {
        guard let childView = childViews.first(where: { $0.cardID == cardID }) else { return }
        childView.layer?.zPosition = 0
        childView.layer?.transform = CATransform3DIdentity
    }

    func syncExpandedRailHeight(childYOffsets: [UUID: CGFloat]) {
        guard isExpanded else { return }
        var maxChildBottom = CardStackMetrics.parentHeight
        for childView in childViews {
            let offsetY = childYOffsets[childView.cardID] ?? 0
            maxChildBottom = max(maxChildBottom, childView.frame.minY + offsetY + childView.frame.height)
        }
        let liveRail = max(0, maxChildBottom - CardStackMetrics.parentHeight - CardStackMetrics.childHeight * 0.5)
        railView.frame.size.height = liveRail
    }
}

// MARK: - Shared Row Badge & Color Interpolation Helpers

private func blendedSRGBColor(_ a: NSColor, _ b: NSColor, t: CGFloat) -> CGColor {
    let clamped = min(1, max(0, t))
    guard let ca = a.usingColorSpace(.sRGB), let cb = b.usingColorSpace(.sRGB) else {
        return (clamped < 0.5 ? a : b).cgColor
    }
    let r = ca.redComponent + (cb.redComponent - ca.redComponent) * clamped
    let g = ca.greenComponent + (cb.greenComponent - ca.greenComponent) * clamped
    let bl = ca.blueComponent + (cb.blueComponent - ca.blueComponent) * clamped
    let al = ca.alphaComponent + (cb.alphaComponent - ca.alphaComponent) * clamped
    return CGColor(srgbRed: r, green: g, blue: bl, alpha: al)
}

private func compositedSRGBColor(_ overlay: NSColor, over base: NSColor) -> CGColor {
    guard let ov = overlay.usingColorSpace(.sRGB), let bg = base.usingColorSpace(.sRGB) else {
        return base.cgColor
    }
    let a = min(1, max(0, ov.alphaComponent))
    return CGColor(
        srgbRed: bg.redComponent * (1 - a) + ov.redComponent * a,
        green: bg.greenComponent * (1 - a) + ov.greenComponent * a,
        blue: bg.blueComponent * (1 - a) + ov.blueComponent * a,
        alpha: 1
    )
}

@MainActor
private func configureRowBadge(
    _ badge: CardRowBadge,
    label: NSTextField,
    icon: NSImageView,
    pill: NSView,
    spacer: NSView
) {
    // Keep spacer visible so title + star stay snugly left-aligned even when no badge is shown.
    spacer.isHidden = false
    switch badge {
    case .none:
        label.stringValue = ""
        icon.isHidden = true
        pill.isHidden = true
    case .expiry(let text, _):
        label.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        label.stringValue = text
        icon.isHidden = false
        pill.isHidden = false
    case .source(let text):
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.stringValue = text
        icon.isHidden = true
        pill.isHidden = false
    }
}

@MainActor
private func applyBadgeColors(
    _ badge: CardRowBadge,
    activeBlue: Bool,
    pill: NSView,
    icon: NSImageView,
    label: NSTextField,
    selectionProgress: CGFloat = 1
) {
    let selectedFill = icon.isHidden ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.14)
    if activeBlue && selectionProgress >= 1 {
        pill.layer?.backgroundColor = selectedFill.cgColor
        icon.contentTintColor = .white
        label.textColor = .white
        return
    }
    switch badge {
    case .expiry(_, let tone):
        switch tone {
        case .danger:
            pill.layer?.backgroundColor = VaultColor.dangerBg.cgColor
            icon.contentTintColor = VaultColor.dangerInk
            label.textColor = VaultColor.dangerInk
        case .warning:
            pill.layer?.backgroundColor = VaultColor.warnBg.cgColor
            icon.contentTintColor = VaultColor.warnInk
            label.textColor = VaultColor.warnInk
        case .neutral:
            pill.layer?.backgroundColor = VaultColor.pillBg.cgColor
            icon.contentTintColor = VaultColor.iconInk
            label.textColor = VaultColor.inkSecondary
        }
    case .source:
        pill.layer?.backgroundColor = VaultColor.pillBg.cgColor
        label.textColor = VaultColor.inkTertiary
    case .none:
        break
    }
    if activeBlue && selectionProgress > 0 {
        let background = pill.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) } ?? .clear
        pill.layer?.backgroundColor = blendedCardColor(background, selectedFill, t: selectionProgress).cgColor
        icon.contentTintColor = blendedCardColor(icon.contentTintColor ?? VaultColor.iconInk, .white, t: selectionProgress)
        label.textColor = blendedCardColor(label.textColor ?? VaultColor.inkSecondary, .white, t: selectionProgress)
    }
}

// MARK: - List Lock Banner & Scrim Views

/// Slim status bar shown beneath the list header while adding/editing to signal that the list is locked.
@MainActor
private final class ListLockBannerView: NSView {
    private let topDivider = HairlineView(color: VaultColor.hairline)
    private let bottomDivider = HairlineView(color: VaultColor.hairline)
    private let iconView = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var isPulsing = false
    private var pulseTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true

        iconView.image = KubaiLineIcon.lock.image(size: 14)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, statusLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(topDivider)
        addSubview(bottomDivider)
        addSubview(stack)

        NSLayoutConstraint.activate([
            topDivider.topAnchor.constraint(equalTo: topAnchor),
            topDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 0.5),

            bottomDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomDivider.heightAnchor.constraint(equalToConstant: 0.5),

            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(for mode: CardListLockMode) {
        pulseTask?.cancel()
        pulseTask = nil
        isPulsing = false
        switch mode {
        case .adding:
            statusLabel.stringValue = L10n.text("list.adding_list_locked")
        case .editing:
            statusLabel.stringValue = L10n.text("list.editing_list_locked")
        case .unlocked:
            break
        }
        setAccessibilityLabel(statusLabel.stringValue)
        applyColors()
    }

    func pulseNotice() {
        pulseTask?.cancel()
        isPulsing = true
        needsDisplay = true
        applyColors()

        pulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled, let self else { return }
            self.isPulsing = false
            self.needsDisplay = true
            self.applyColors()
        }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (isPulsing ? VaultColor.accentSoft : VaultColor.listLockBannerBg).cgColor
            let tint = isPulsing ? VaultColor.accentText : VaultColor.inkSecondary
            iconView.contentTintColor = tint
            statusLabel.textColor = tint
        }
    }
}

/// Translucent scrim laid over the middle list while editing to visually recede rows and absorb pointer clicks.
@MainActor
private final class ListLockScrimView: NSView {
    var onBlockedClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        toolTip = L10n.text("list.save_or_cancel_editing_to")
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.text("list.item_list_locked_while_editing"))
    }

    func refreshLocalization() {
        toolTip = L10n.text("list.save_or_cancel_editing_to")
        setAccessibilityLabel(L10n.text("list.item_list_locked_while_editing"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = VaultColor.listLockScrim.cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        onBlockedClick?()
    }

    override func mouseUp(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {
        onBlockedClick?()
    }
    override func otherMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

// MARK: - Initial Loading Skeleton Views

@MainActor
private final class SkeletonBlockView: NSView {
    private let cornerRadius: CGFloat
    private let shimmerLayer = CAGradientLayer()
    private var isShimmering = false
    private var phaseOffset: CFTimeInterval = 0

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true

        shimmerLayer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmerLayer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmerLayer.locations = [-0.8, -0.4, 0.0]
        shimmerLayer.isHidden = true
        layer?.addSublayer(shimmerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shimmerLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = VaultColor.skeletonBase.cgColor
            let highlight = VaultColor.skeletonHighlight.cgColor
            let clear = VaultColor.skeletonHighlight.withAlphaComponent(0).cgColor
            shimmerLayer.colors = [clear, highlight, clear]
        }
    }

    func startAnimating(phaseOffset: CFTimeInterval = 0) {
        self.phaseOffset = phaseOffset
        needsDisplay = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            stopAnimating()
            return
        }
        guard !isShimmering else { return }
        isShimmering = true
        shimmerLayer.isHidden = false

        let anim = CABasicAnimation(keyPath: "locations")
        anim.fromValue = [-0.8, -0.4, 0.0]
        anim.toValue = [1.0, 1.4, 1.8]
        anim.duration = 1.15
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.beginTime = CACurrentMediaTime() + phaseOffset
        anim.isRemovedOnCompletion = false
        shimmerLayer.add(anim, forKey: "skeletonShimmer")
    }

    func stopAnimating() {
        isShimmering = false
        shimmerLayer.removeAnimation(forKey: "skeletonShimmer")
        shimmerLayer.isHidden = true
    }
}

@MainActor
private final class CardListSkeletonRowView: NSView {
    private let container = NSView()
    private let avatarBlock = SkeletonBlockView(cornerRadius: 8.5)
    private let titleBlock = SkeletonBlockView(cornerRadius: 4)
    private let subtitleBlock = SkeletonBlockView(cornerRadius: 3.5)
    private let textArea = NSView()

    init(titleRatio: CGFloat, subtitleRatio: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)

        textArea.translatesAutoresizingMaskIntoConstraints = false
        textArea.addSubview(titleBlock)
        textArea.addSubview(subtitleBlock)

        container.addSubview(avatarBlock)
        container.addSubview(textArea)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 56),

            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            container.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            avatarBlock.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            avatarBlock.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            avatarBlock.widthAnchor.constraint(equalToConstant: 34),
            avatarBlock.heightAnchor.constraint(equalToConstant: 34),

            textArea.leadingAnchor.constraint(equalTo: avatarBlock.trailingAnchor, constant: 10),
            textArea.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            textArea.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            titleBlock.topAnchor.constraint(equalTo: textArea.topAnchor),
            titleBlock.leadingAnchor.constraint(equalTo: textArea.leadingAnchor),
            titleBlock.heightAnchor.constraint(equalToConstant: 11.5),
            titleBlock.widthAnchor.constraint(equalTo: textArea.widthAnchor, multiplier: titleRatio),

            subtitleBlock.topAnchor.constraint(equalTo: titleBlock.bottomAnchor, constant: 7),
            subtitleBlock.leadingAnchor.constraint(equalTo: textArea.leadingAnchor),
            subtitleBlock.bottomAnchor.constraint(equalTo: textArea.bottomAnchor),
            subtitleBlock.heightAnchor.constraint(equalToConstant: 9.5),
            subtitleBlock.widthAnchor.constraint(equalTo: textArea.widthAnchor, multiplier: subtitleRatio)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func startAnimating(phaseOffset: CFTimeInterval) {
        avatarBlock.startAnimating(phaseOffset: phaseOffset)
        titleBlock.startAnimating(phaseOffset: phaseOffset + 0.04)
        subtitleBlock.startAnimating(phaseOffset: phaseOffset + 0.08)
    }

    func stopAnimating() {
        avatarBlock.stopAnimating()
        titleBlock.stopAnimating()
        subtitleBlock.stopAnimating()
    }
}

@MainActor
private final class CardListSkeletonListView: NSView {
    private static let titleRatios: [CGFloat] = [0.68, 0.54, 0.74, 0.58, 0.70, 0.52, 0.64, 0.56, 0.72, 0.60]
    private static let subtitleRatios: [CGFloat] = [0.46, 0.62, 0.42, 0.52, 0.48, 0.58, 0.44, 0.56, 0.40, 0.50]

    private let stack = NSStackView()
    private var rows: [CardListSkeletonRowView] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(rowCount: Int) {
        let clamped = max(1, min(rowCount, Self.titleRatios.count))
        guard rows.count != clamped else { return }
        rows.forEach { row in
            row.stopAnimating()
            stack.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        rows.removeAll()
        for idx in 0..<clamped {
            let row = CardListSkeletonRowView(
                titleRatio: Self.titleRatios[idx % Self.titleRatios.count],
                subtitleRatio: Self.subtitleRatios[idx % Self.subtitleRatios.count]
            )
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            rows.append(row)
        }
    }

    func startAnimating() {
        for (idx, row) in rows.enumerated() {
            row.startAnimating(phaseOffset: Double(idx) * 0.045)
        }
    }

    func stopAnimating() {
        rows.forEach { $0.stopAnimating() }
    }
}
