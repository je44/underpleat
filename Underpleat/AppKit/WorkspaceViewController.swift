import AppKit
import SwiftUI

/// Bridges AppKit workspace state cleanly to the embedded SwiftUI Detail / Editor views.
@MainActor
@Observable
final class WorkspaceRightState {
    var selectedCategory: CardCategory = .all
    var selectedCard: Card?
    var allCards: [Card] = []
    var cardsByID: [UUID: Card] = [:]
    var privacy: VaultPrivacy = .current
    var maskAllFields: Bool = VaultPrivacy.maskAllFields
    var maskStyle: VaultMaskStyle = VaultMaskStyle.current
    var revealedFieldID: UUID?
    var editorModel: CardEditorModel?
    var clipboardStatus: ClipboardStatus?
    var needsSave: Bool = false
    var isCompact: Bool = false
    var isModalLocked: Bool = false
    var isInitialLoading: Bool = false
    var hasAppPassword: Bool = false
}

struct WorkspaceRightActions {
    var onEdit: (Card) -> Void
    var onToggleFavorite: (Card) -> Void
    var onDelete: (Card) -> Void
    var onCopyField: (String, Bool) -> Bool
    var onToggleReveal: (UUID) -> Void
    var onSelectTag: (String) -> Void
    var onSaveEditor: () -> Void
    var onCancelEditor: () -> Void
    var onClearClipboard: () -> Void
    var onRetrySave: () -> Void
    var onSelectCard: (UUID) -> Void
    var onDeselectCard: () -> Void
    var onCreateSubscription: () -> Void
    var onVerifyAppPassword: (String) async -> Bool
}

/// Primary AppKit Workspace Controller:
/// Dual-mode Sidebar (212pt expanded ↔ 56pt icon rail) paired with the Main Pane (Toolbar + List + Detail/Editor),
/// with a fixed Sidebar toggle button anchored beside the macOS traffic lights.
@MainActor
final class WorkspaceViewController: NSViewController, NSSearchFieldDelegate {
    private let vault: VaultStore
    var onRequestLock: (() -> Void)?
    var onRequestSettings: (() -> Void)?

    private let sidebar = SidebarViewController()
    private let list = CardListViewController()
    private let rightState = WorkspaceRightState()
    private var rightHost: NSHostingController<WorkspaceRightPaneView>!

    // Unified full-window progressive backdrop, main pane container, dividers & layout constraints
    private let backdropView = ProgressiveWorkspaceBackdropView()
    private let mainArea: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()
    private let mainAreaLeadingDivider = HairlineView()
    private let titlebarVerticalDivider = HairlineView()
    private let toolbarDivider = HairlineView()
    private let sidebarToolbarDivider = HairlineView()
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var sidebarToggleLeadingConstraint: NSLayoutConstraint!
    private var sidebarToggleCenterYConstraint: NSLayoutConstraint!
    private var toolbarHeightConstraint: NSLayoutConstraint!
    private var searchLeadingConstraint: NSLayoutConstraint!
    private var searchCenterYConstraint: NSLayoutConstraint!
    private var rightStackCenterYConstraint: NSLayoutConstraint!
    private var listWidthConstraint: NSLayoutConstraint!

    // Fixed sidebar toggle (anchored next to traffic lights above both sidebar and mainArea)
    private let sidebarToggleBtn = FlatActionButton(symbol: .sidebarExpanded)

    // Toolbar controls (transparent container so mainArea's progressive surface shows cleanly behind controls)
    private let toolbarView: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()
    private let searchGlowView = SearchFocusGlowView()
    private let searchField = GlowingSearchField()
    private let privacyBtn = FlatActionButton(symbol: .eyeOff, title: "", font: .systemFont(ofSize: 12, weight: .medium))
    private let addBtn = FlatActionButton(symbol: .plus, title: L10n.text("workspace.new"), font: .systemFont(ofSize: 12.5, weight: .medium))
    private let lockBtn = FlatActionButton(symbol: .lock)

    // State
    private var selectedCategory: CardCategory = .all
    private var selectedCardID: UUID?
    private var searchQuery = ""
    private var privacy: VaultPrivacy = .current
    private var userWantsCollapsed = SidebarPreference.isCollapsed
    private var isAutoCollapsed = false
    private var lastWasCompact = false
    private var lastLayoutSize: NSSize = .zero
    private var alertBackdropView: ModalBackdropView?
    private var isSettingsModalOpen = false
    private var isInitialLoading = false
    private var initialLoadingTask: Task<Void, Never>?
    private var appResignObserver: NSObjectProtocol?
    private var cachedSourceCards: [Card] = []
    private var cachedSortedCards: [Card] = []
    private var cachedCardsByID: [UUID: Card] = [:]
    private let sidebarAnimator: SidebarSpringAnimator
    private var isSidebarCollapsed: Bool { userWantsCollapsed || isAutoCollapsed }
    private var isWorkspaceModalLocked: Bool { isSettingsModalOpen || alertBackdropView != nil || isInitialLoading }

    private static let sidebarToggleSize: CGFloat = 28
    private static let sidebarToggleSpacing: CGFloat = 10
    private static let searchExpandedLeading: CGFloat = 14
    private var searchCollapsedLeading: CGFloat {
        max(
            Self.searchExpandedLeading,
            sidebarToggleLeadingConstraint.constant + Self.sidebarToggleSize + Self.sidebarToggleSpacing - VaultMetrics.sidebarCollapsedWidth
        )
    }

    var isEditing: Bool { rightState.editorModel != nil }
    var hasUnsavedEdits: Bool { rightState.editorModel?.isDirty == true }
    var canSave: Bool { rightState.editorModel?.canSave == true }

    init(vault: VaultStore, initialLoading: Bool = false) {
        self.vault = vault
        self.isInitialLoading = initialLoading
        self.sidebarAnimator = SidebarSpringAnimator(initialProgress: SidebarPreference.isCollapsed ? 1 : 0)
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        initialLoadingTask?.cancel()
        if let appResignObserver {
            NotificationCenter.default.removeObserver(appResignObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let root = SurfaceView(color: VaultColor.windowBg)
        root.frame = NSRect(origin: .zero, size: VaultMetrics.windowDefaultSize)
        root.autoresizingMask = [.width, .height]
        view = root

        addChild(sidebar)
        addChild(list)

        let actions = WorkspaceRightActions(
            onEdit: { [weak self] card in self?.beginEditing(card: card, isNew: false) },
            onToggleFavorite: { [weak self] card in self?.toggleFavorite(card) },
            onDelete: { [weak self] card in self?.confirmDelete(card) },
            onCopyField: { [weak self] value, isSecret in
                guard let self else { return false }
                let effectiveSecret = isSecret || (self.privacy == .masked && VaultPrivacy.maskAllFields)
                return self.vault.copy(value, secret: effectiveSecret)
            },
            onToggleReveal: { [weak self] fieldID in
                guard let self else { return }
                self.rightState.revealedFieldID = (self.rightState.revealedFieldID == fieldID) ? nil : fieldID
            },
            onSelectTag: { [weak self] tag in self?.selectCategory(.tag(tag)) },
            onSaveEditor: { [weak self] in self?.saveEditing() },
            onCancelEditor: { [weak self] in self?.cancelEditing() },
            onClearClipboard: { [weak self] in self?.vault.clearClipboard() },
            onRetrySave: { [weak self] in _ = self?.vault.save() },
            onSelectCard: { [weak self] cardID in
                guard let self, !self.isEditing, !self.isWorkspaceModalLocked else { return }
                if let target = self.cachedCardsByID[cardID] {
                    if !self.selectedCategory.includes(target) {
                        self.selectedCategory = .all
                    }
                    if !self.searchQuery.isEmpty && !target.matches(self.searchQuery, privacy: self.privacy) {
                        self.searchQuery = ""
                        self.searchField.stringValue = ""
                    }
                }
                self.selectedCardID = cardID
                self.rightState.revealedFieldID = nil
                self.refresh()
                self.list.revealCardIfFolded(cardID, animated: true)
            },
            onDeselectCard: { [weak self] in
                guard let self, !self.isEditing, !self.isWorkspaceModalLocked else { return }
                self.selectedCardID = nil
                self.rightState.revealedFieldID = nil
                self.refresh()
            },
            onCreateSubscription: { [weak self] in
                guard let self, !self.isEditing, !self.isWorkspaceModalLocked else { return }
                self.beginNewItem(category: .subscription)
            },
            onVerifyAppPassword: { [weak self] password in
                await self?.vault.verifyCurrentAppPassword(password) ?? false
            }
        )

        rightHost = NSHostingController(rootView: WorkspaceRightPaneView(state: rightState, actions: actions))
        rightHost.sizingOptions = []
        addChild(rightHost)
        rightHost.view.translatesAutoresizingMaskIntoConstraints = false
        rightHost.view.wantsLayer = true
        rightHost.view.layer?.backgroundColor = NSColor.clear.cgColor

        // Layer 0: Unified window-space progressive backdrop (zero seam cut between sidebar and right pane)
        root.addSubview(backdropView)

        // Layer 1: Dual-mode sidebar (212pt expanded ↔ 56pt icon rail)
        sidebar.popoverHostView = root
        root.addSubview(sidebar.view)

        // Layer 2: Transparent main pane container (Toolbar + Split Content) over unified backdrop
        mainArea.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(mainArea)

        configureToolbar()
        mainArea.addSubview(toolbarView)

        let contentSplit = NSView()
        contentSplit.translatesAutoresizingMaskIntoConstraints = false
        mainArea.addSubview(contentSplit)

        contentSplit.addSubview(list.view)
        contentSplit.addSubview(rightHost.view)
        mainArea.addSubview(mainAreaLeadingDivider)
        mainArea.addSubview(titlebarVerticalDivider)

        // Persistent right-pane toolbar divider + transitioning sidebar-top toolbar divider meet cleanly at the moving seam.
        root.addSubview(toolbarDivider)
        root.addSubview(sidebarToolbarDivider)

        // Layer 2 (top): Stationary sidebar toggle anchored beside the macOS traffic lights
        sidebarToggleBtn.onClick = { [weak self] in self?.toggleSidebar() }
        root.addSubview(sidebarToggleBtn)

        let initialSidebarWidth = isSidebarCollapsed ? VaultMetrics.sidebarCollapsedWidth : VaultMetrics.sidebarExpandedWidth
        sidebarWidthConstraint = sidebar.view.widthAnchor.constraint(equalToConstant: initialSidebarWidth)
        sidebarToggleLeadingConstraint = sidebarToggleBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 82)
        sidebarToggleCenterYConstraint = sidebarToggleBtn.centerYAnchor.constraint(equalTo: root.topAnchor, constant: VaultMetrics.toolbarHeight / 2)
        toolbarHeightConstraint = toolbarView.heightAnchor.constraint(equalToConstant: VaultMetrics.toolbarHeight)
        listWidthConstraint = list.view.widthAnchor.constraint(equalToConstant: VaultMetrics.listStandardWidth)

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: root.topAnchor),
            backdropView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            backdropView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            sidebar.view.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebarWidthConstraint,

            mainArea.topAnchor.constraint(equalTo: root.topAnchor),
            mainArea.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            mainArea.leadingAnchor.constraint(equalTo: sidebar.view.trailingAnchor),
            mainArea.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            mainAreaLeadingDivider.topAnchor.constraint(equalTo: toolbarDivider.bottomAnchor),
            mainAreaLeadingDivider.bottomAnchor.constraint(equalTo: mainArea.bottomAnchor),
            mainAreaLeadingDivider.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            mainAreaLeadingDivider.widthAnchor.constraint(equalToConstant: 0.5),

            titlebarVerticalDivider.topAnchor.constraint(equalTo: mainArea.topAnchor),
            titlebarVerticalDivider.bottomAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            titlebarVerticalDivider.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            titlebarVerticalDivider.widthAnchor.constraint(equalToConstant: 0.5),

            sidebarToggleLeadingConstraint,
            sidebarToggleCenterYConstraint,
            sidebarToggleBtn.widthAnchor.constraint(equalToConstant: Self.sidebarToggleSize),
            sidebarToggleBtn.heightAnchor.constraint(equalToConstant: Self.sidebarToggleSize),

            toolbarView.topAnchor.constraint(equalTo: mainArea.topAnchor),
            toolbarView.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: mainArea.trailingAnchor),
            toolbarHeightConstraint,

            toolbarDivider.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            toolbarDivider.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            toolbarDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            toolbarDivider.heightAnchor.constraint(equalToConstant: 0.5),

            sidebarToolbarDivider.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            sidebarToolbarDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebarToolbarDivider.trailingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            sidebarToolbarDivider.heightAnchor.constraint(equalToConstant: 0.5),

            contentSplit.topAnchor.constraint(equalTo: toolbarView.bottomAnchor, constant: 0.5),
            contentSplit.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            contentSplit.trailingAnchor.constraint(equalTo: mainArea.trailingAnchor),
            contentSplit.bottomAnchor.constraint(equalTo: mainArea.bottomAnchor),

            list.view.topAnchor.constraint(equalTo: contentSplit.topAnchor),
            list.view.bottomAnchor.constraint(equalTo: contentSplit.bottomAnchor),
            list.view.leadingAnchor.constraint(equalTo: contentSplit.leadingAnchor),
            listWidthConstraint,

            rightHost.view.topAnchor.constraint(equalTo: contentSplit.topAnchor),
            rightHost.view.bottomAnchor.constraint(equalTo: contentSplit.bottomAnchor),
            rightHost.view.leadingAnchor.constraint(equalTo: list.view.trailingAnchor),
            rightHost.view.trailingAnchor.constraint(equalTo: contentSplit.trailingAnchor)
        ])

        wireCallbacks()
        observeAppFocus()
        applySidebarLayout(animated: false)
        if isInitialLoading {
            rightState.isInitialLoading = true
        }
        refresh()
        if isInitialLoading {
            startInitialLoadingTransition()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        syncTrafficLightAlignment()
        view.window?.makeFirstResponder(nil)
    }

    private func startInitialLoadingTransition() {
        initialLoadingTask?.cancel()
        rightState.isInitialLoading = true
        list.setInitialLoading(true, rowCount: currentPresentation.totalVisibleCount, animated: false)
        syncModalLockState()
        let holdMs = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 200 : 420
        initialLoadingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(holdMs))
            guard !Task.isCancelled else { return }
            self?.finishInitialLoading(animated: true)
        }
    }

    private func finishInitialLoading(animated: Bool) {
        guard isInitialLoading else { return }
        initialLoadingTask?.cancel()
        initialLoadingTask = nil
        isInitialLoading = false
        rightState.isInitialLoading = false
        list.setInitialLoading(false, rowCount: currentPresentation.totalVisibleCount, animated: animated)
        syncModalLockState()
        refresh()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if view.bounds.size != lastLayoutSize {
            lastLayoutSize = view.bounds.size
            sidebar.dismissTagPopover()
        }
        syncTrafficLightAlignment()
        let compact = view.bounds.width < VaultMetrics.compactBreakpoint
        if compact != lastWasCompact {
            lastWasCompact = compact
            isAutoCollapsed = compact
            applySidebarLayout(animated: false)
        }
        let desiredListWidth = compact ? VaultMetrics.listCompactWidth : VaultMetrics.listStandardWidth
        if listWidthConstraint.constant != desiredListWidth {
            listWidthConstraint.constant = desiredListWidth
        }
        rightState.isCompact = compact
    }

    private func syncTrafficLightAlignment() {
        guard let window = view.window,
              let zoom = window.standardWindowButton(.zoomButton) else { return }
        let zoomInRoot = view.convert(zoom.frame, from: zoom.superview)
        let midYFromTop = view.bounds.height - zoomInRoot.midY
        if midYFromTop > 8, midYFromTop < 64 {
            // Keep traffic lights, sidebar toggle, search field, and right toolbar controls on one shared horizontal centerline.
            if abs(sidebarToggleCenterYConstraint.constant - midYFromTop) > 0.25 {
                sidebarToggleCenterYConstraint.constant = midYFromTop
            }
            if abs(searchCenterYConstraint.constant - midYFromTop) > 0.25 {
                searchCenterYConstraint.constant = midYFromTop
            }
            if abs(rightStackCenterYConstraint.constant - midYFromTop) > 0.25 {
                rightStackCenterYConstraint.constant = midYFromTop
            }
            let desiredToolbarHeight = max(VaultMetrics.toolbarHeight, ceil(midYFromTop * 2))
            if abs(toolbarHeightConstraint.constant - desiredToolbarHeight) > 0.25 {
                toolbarHeightConstraint.constant = desiredToolbarHeight
                sidebar.setTopHeaderHeight(desiredToolbarHeight)
            }
        }
        let desiredLeading = ceil(zoomInRoot.maxX) + Self.sidebarToggleSpacing
        if desiredLeading > 40, abs(sidebarToggleLeadingConstraint.constant - desiredLeading) > 0.25 {
            sidebarToggleLeadingConstraint.constant = desiredLeading
            searchLeadingConstraint.constant = SidebarProgressiveMath.lerp(
                Self.searchExpandedLeading,
                searchCollapsedLeading,
                sidebarAnimator.progress
            )
        }
    }

    private func configureToolbar() {
        toolbarView.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = L10n.text("workspace.search_titles_regions_services")
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.controlSize = .regular
        searchField.focusRingType = .none
        if let cell = searchField.cell as? NSSearchFieldCell {
            cell.searchButtonCell?.image = KubaiLineIcon.search.image(size: 16)
            cell.cancelButtonCell?.image = KubaiLineIcon.clearSearch.image(size: 16)
        }
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.onFocusChange = { [weak self] focused in
            self?.searchGlowView.setActive(focused)
        }

        privacyBtn.toolTip = L10n.text("workspace.toggle_global_privacy_mask")
        privacyBtn.onClick = { [weak self] in self?.togglePrivacy() }

        let sep = HairlineView()

        addBtn.fillColor = VaultColor.accent
        addBtn.hoverColor = VaultColor.accentHover
        addBtn.pressedColor = VaultColor.accentPressed
        addBtn.foregroundColor = .white
        addBtn.toolTip = L10n.text("workspace.new_item_n")
        addBtn.onClick = { [weak self] in self?.performAddItemAction() }

        lockBtn.toolTip = L10n.text("workspace.lock_vault_l")
        lockBtn.onClick = { [weak self] in self?.onRequestLock?() }

        let rightStack = NSStackView(views: [privacyBtn, sep, addBtn, lockBtn])
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 8
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        toolbarView.addSubview(searchGlowView)
        toolbarView.addSubview(searchField)
        toolbarView.addSubview(rightStack)

        searchLeadingConstraint = searchField.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor, constant: Self.searchExpandedLeading)
        searchCenterYConstraint = searchField.centerYAnchor.constraint(equalTo: toolbarView.topAnchor, constant: VaultMetrics.toolbarHeight / 2)
        rightStackCenterYConstraint = rightStack.centerYAnchor.constraint(equalTo: toolbarView.topAnchor, constant: VaultMetrics.toolbarHeight / 2)

        NSLayoutConstraint.activate([
            searchGlowView.leadingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: -SearchFocusGlowView.padding),
            searchGlowView.trailingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: SearchFocusGlowView.padding),
            searchGlowView.topAnchor.constraint(equalTo: searchField.topAnchor, constant: -SearchFocusGlowView.padding),
            searchGlowView.bottomAnchor.constraint(equalTo: searchField.bottomAnchor, constant: SearchFocusGlowView.padding),

            searchLeadingConstraint,
            searchCenterYConstraint,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 256),
            searchField.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -12),

            privacyBtn.heightAnchor.constraint(equalToConstant: 28),
            sep.widthAnchor.constraint(equalToConstant: 0.5),
            sep.heightAnchor.constraint(equalToConstant: 16),
            addBtn.heightAnchor.constraint(equalToConstant: 28),
            lockBtn.widthAnchor.constraint(equalToConstant: 28),
            lockBtn.heightAnchor.constraint(equalToConstant: 28),

            rightStack.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor, constant: -14),
            rightStackCenterYConstraint
        ])
    }

    private func wireCallbacks() {
        sidebar.onSelectCategory = { [weak self] cat in self?.selectCategory(cat) }
        sidebar.onOpenSettings = { [weak self] in self?.onRequestSettings?() }

        list.onSelectCard = { [weak self] id in
            guard let self, !self.isEditing else { return }
            self.selectedCardID = id
            self.rightState.revealedFieldID = nil
            self.syncRightState()
        }
        list.onClearSearch = { [weak self] in
            guard let self else { return }
            self.searchQuery = ""
            self.searchField.stringValue = ""
            self.refresh()
        }
        list.onMergeCards = { [weak self] draggedID, targetID in
            guard let self, !self.isEditing, !self.isWorkspaceModalLocked else { return }
            if let coverID = self.vault.mergeIntoManualGroup(cardID: draggedID, targetCardID: targetID) {
                self.selectedCardID = coverID
                self.rightState.revealedFieldID = nil
                self.refresh()
            }
        }
        list.onDetachCard = { [weak self] cardID in
            guard let self, !self.isEditing, !self.isWorkspaceModalLocked else { return }
            let result = self.vault.detachFromManualGroup(cardID: cardID)
            if result.saved {
                self.selectedCardID = cardID
                self.rightState.revealedFieldID = nil
                self.refresh()
            }
        }
        list.onPromoteCover = { [weak self] cardID in
            guard let self, !self.isEditing, !self.isWorkspaceModalLocked else { return }
            if self.vault.promoteManualGroupCover(cardID: cardID) {
                self.selectedCardID = cardID
                self.rightState.revealedFieldID = nil
                self.refresh()
            }
        }
    }

    private func observeAppFocus() {
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rightState.revealedFieldID = nil
            }
        }
    }

    // MARK: - Sidebar Toggle

    func toggleSidebar() {
        guard !isWorkspaceModalLocked else { return }
        if isAutoCollapsed {
            isAutoCollapsed = false
            userWantsCollapsed = false
        } else {
            userWantsCollapsed.toggle()
        }
        SidebarPreference.save(collapsed: userWantsCollapsed)
        applySidebarLayout(animated: true)
    }

    private func applySidebarLayout(animated: Bool) {
        let collapsed = isSidebarCollapsed
        let targetProgress: CGFloat = collapsed ? 1 : 0

        sidebarToggleBtn.update(symbol: collapsed ? .sidebar : .sidebarExpanded)
        sidebarToggleBtn.toolTip = collapsed
            ? L10n.text("workspace.show_sidebar_s")
            : L10n.text("workspace.hide_sidebar_s")
        sidebar.dismissTagPopover()
        sidebar.setTargetCollapsed(collapsed)

        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate {
            sidebarAnimator.animate(to: targetProgress, in: view) { [weak self] progress in
                self?.applySidebarProgress(progress)
            }
        } else {
            sidebarAnimator.snap(to: targetProgress) { [weak self] progress in
                self?.applySidebarProgress(progress)
            }
        }
    }

    private func applySidebarProgress(_ progress: CGFloat) {
        let p = SidebarProgressiveMath.clamp01(progress)
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let rawSidebarWidth = SidebarProgressiveMath.lerp(
            VaultMetrics.sidebarExpandedWidth,
            VaultMetrics.sidebarCollapsedWidth,
            p
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sidebarWidthConstraint.constant = (rawSidebarWidth * scale).rounded() / scale
        searchLeadingConstraint.constant = SidebarProgressiveMath.lerp(
            Self.searchExpandedLeading,
            searchCollapsedLeading,
            p
        )
        backdropView.setProgress(p)
        mainAreaLeadingDivider.alphaValue = SidebarProgressiveMath.seamDividerAlpha(for: p)
        titlebarVerticalDivider.alphaValue = SidebarProgressiveMath.titlebarVerticalDividerAlpha(for: p)
        sidebarToolbarDivider.alphaValue = SidebarProgressiveMath.sidebarToolbarDividerAlpha(for: p)
        sidebar.applyTransitionProgress(p)
        view.layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    // MARK: - Refresh & Filtering

    private func ensureSortedCardCache() {
        let source = vault.cards
        guard source != cachedSourceCards else { return }
        cachedSourceCards = source
        cachedSortedCards = source.sorted(by: Card.defaultSortOrder)
        cachedCardsByID = Dictionary(
            cachedSortedCards.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
    }

    private var sortedCards: [Card] {
        ensureSortedCardCache()
        return cachedSortedCards
    }

    private func buildPresentation(from all: [Card]) -> CardListPresentation {
        CardListPresentation.build(
            allCards: all,
            category: selectedCategory,
            searchQuery: searchQuery,
            privacy: privacy
        )
    }

    private var currentPresentation: CardListPresentation {
        buildPresentation(from: sortedCards)
    }

    func refresh() {
        let currentPrivacy = VaultPrivacy.current
        if privacy != currentPrivacy {
            privacy = currentPrivacy
            rightState.revealedFieldID = nil
        }

        let all = sortedCards
        let presentation = buildPresentation(from: all)

        // Never auto-select the first card: clear selection if the previously selected card is no longer visible.
        if let id = selectedCardID, !presentation.visibleCardIDs.contains(id) {
            selectedCardID = nil
        }

        updateToolbarControls()
        sidebar.update(cards: isInitialLoading ? [] : all, selectedCategory: selectedCategory)
        let listLockMode: CardListLockMode
        if let editorModel = rightState.editorModel {
            listLockMode = editorModel.isNew ? .adding : .editing
        } else {
            listLockMode = .unlocked
        }
        list.update(
            presentation: presentation,
            selectedID: selectedCardID,
            category: selectedCategory,
            privacy: privacy,
            searchQuery: searchQuery,
            lockMode: listLockMode,
            tagColorPalette: Card.tagColorPalette(from: all)
        )
        syncRightState()
    }

    private func syncRightState() {
        ensureSortedCardCache()
        if rightState.allCards != cachedSortedCards {
            rightState.allCards = cachedSortedCards
            rightState.cardsByID = cachedCardsByID
        }
        if rightState.selectedCategory != selectedCategory { rightState.selectedCategory = selectedCategory }
        if rightState.privacy != privacy { rightState.privacy = privacy }
        let maskAll = VaultPrivacy.maskAllFields
        if rightState.maskAllFields != maskAll { rightState.maskAllFields = maskAll }
        let style = VaultMaskStyle.current
        if rightState.maskStyle != style { rightState.maskStyle = style }
        if rightState.clipboardStatus != vault.clipboardStatus { rightState.clipboardStatus = vault.clipboardStatus }
        if rightState.needsSave != vault.needsSave { rightState.needsSave = vault.needsSave }
        if rightState.hasAppPassword != vault.hasAppPassword { rightState.hasAppPassword = vault.hasAppPassword }
        let resolvedSelected = selectedCardID.flatMap { cachedCardsByID[$0] }
        if rightState.selectedCard != resolvedSelected { rightState.selectedCard = resolvedSelected }
    }

    private func updateToolbarControls() {
        if privacy == .masked {
            privacyBtn.update(symbol: .eyeOff, title: L10n.text("workspace.masked"))
            privacyBtn.fillColor = .clear
            privacyBtn.foregroundColor = VaultColor.inkSecondary
            searchField.placeholderString = L10n.text("workspace.search_titles_regions_services")
        } else {
            privacyBtn.update(symbol: .eye, title: L10n.text("workspace.visible"))
            privacyBtn.fillColor = VaultColor.warnBg
            privacyBtn.foregroundColor = VaultColor.warnInk
            searchField.placeholderString = L10n.text("workspace.search_items_and_fields")
        }
        addBtn.isEnabled = !isEditing
        if let directCategory = selectedCategory.directNewItemCategory {
            addBtn.toolTip = L10n.format("workspace.new_n", directCategory.title)
        } else {
            addBtn.toolTip = L10n.text("workspace.new_item_n")
        }
    }

    func refreshLocalization() {
        addBtn.update(title: L10n.text("workspace.new"))
        privacyBtn.toolTip = L10n.text("workspace.toggle_global_privacy_mask")
        lockBtn.toolTip = L10n.text("workspace.lock_vault_l")
        sidebarToggleBtn.toolTip = isSidebarCollapsed
            ? L10n.text("workspace.show_sidebar_s")
            : L10n.text("workspace.hide_sidebar_s")
        sidebar.refreshLocalization()
        list.refreshLocalization()
        refresh()
    }

    // MARK: - Actions

    func selectCategory(_ category: CardCategory) {
        guard !isWorkspaceModalLocked else { return }
        let perform = { [weak self] in
            guard let self else { return }
            if self.rightState.editorModel != nil {
                self.vault.discardPendingChanges()
                self.rightState.editorModel = nil
            }
            if self.selectedCategory != category {
                self.selectedCategory = category
            } else if category == .template(.subscription), self.selectedCardID != nil {
                self.selectedCardID = nil
            }
            self.rightState.revealedFieldID = nil
            self.refresh()
        }
        if let editorModel = rightState.editorModel {
            confirmCloseEditor(isNew: editorModel.isNew, proceed: perform)
        } else {
            perform()
        }
    }

    func togglePrivacy() {
        guard !isWorkspaceModalLocked else { return }
        privacy = (privacy == .masked) ? .visible : .masked
        VaultPrivacy.save(privacy)
        rightState.revealedFieldID = nil
        refresh()
    }

    func focusSearch() {
        view.window?.makeFirstResponder(searchField)
    }

    func performAddItemAction() {
        guard !isEditing, !isWorkspaceModalLocked else { return }
        if let category = selectedCategory.directNewItemCategory {
            beginNewItem(category: category)
        } else {
            showAddItemMenu()
        }
    }

    func showAddItemMenu() {
        guard !isEditing else { return }
        let menu = NSMenu(title: L10n.text("list.new_item"))

        let addSectionHeader: (String) -> Void = { title in
            let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        }

        let addCategoryItem: (ItemCategory) -> Void = { category in
            let item = NSMenuItem(title: category.title, action: #selector(self.createFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = category
            item.image = category.lineIcon.image(size: 17)
            menu.addItem(item)
        }

        addSectionHeader(L10n.text("workspace.identities"))
        for cat in SidebarGroup.identities.categories { addCategoryItem(cat) }

        menu.addItem(.separator())

        addSectionHeader(L10n.text("workspace.accounts_assets"))
        for cat in (SidebarGroup.services.categories + SidebarGroup.vault.categories) { addCategoryItem(cat) }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: addBtn.bounds.minY - 6), in: addBtn)
    }

    @objc private func createFromMenu(_ sender: NSMenuItem) {
        guard let category = sender.representedObject as? ItemCategory else { return }
        beginNewItem(category: category)
    }

    func beginNewItem(category: ItemCategory) {
        guard !isEditing else { return }
        let card = Card.blank(category: category)
        beginEditing(card: card, isNew: true)
    }

    func beginEditing(card: Card, isNew: Bool) {
        rightState.revealedFieldID = nil
        rightState.editorModel = CardEditorModel(card: card, isNew: isNew, allCards: sortedCards)
        refresh()
    }

    func saveEditing() {
        guard let model = rightState.editorModel else { return }
        guard let saved = model.saveDraft() else { return }
        let ok = vault.upsert(saved)
        if ok {
            model.acceptSavedCard(saved)
            rightState.editorModel = nil
            selectedCardID = saved.id
            if !selectedCategory.includes(saved) {
                selectedCategory = .all
            }
            if !saved.matches(searchQuery, privacy: privacy) {
                searchQuery = ""
                searchField.stringValue = ""
            }
            refresh()
            list.revealCardIfFolded(saved.id, animated: true)
        } else {
            refresh()
        }
    }

    func cancelEditing() {
        guard let model = rightState.editorModel else { return }
        let discard = { [weak self] in
            guard let self else { return }
            self.vault.discardPendingChanges()
            self.rightState.editorModel = nil
            self.refresh()
        }
        if model.isDirty {
            confirmDiscard(discard)
        } else {
            discard()
        }
    }

    func toggleFavorite(_ card: Card) {
        let leavesFavoritesView = selectedCategory == .favorites && card.favorite
        var updated = card
        updated.favorite.toggle()
        updated.favoritedAt = updated.favorite ? Card.nextFavoritedAt(existing: vault.cards) : nil
        _ = vault.upsert(updated)
        if leavesFavoritesView {
            withAnimation(.easeOut(duration: 0.22)) {
                refresh()
            }
        } else {
            refresh()
        }
    }

    func confirmDelete(_ card: Card) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.format("workspace.delete_2", card.title)
        alert.informativeText = L10n.text("workspace.this_item_will_be_permanently")
        alert.addButton(withTitle: L10n.text("workspace.cancel"))
        let delBtn = alert.addButton(withTitle: L10n.text("workspace.delete"))
        delBtn.hasDestructiveAction = true
        presentAlertSheet(alert) { [weak self] response in
            guard response == .alertSecondButtonReturn else { return }
            self?.performDelete(card.id)
        }
    }

    func performDelete(_ cardID: UUID) {
        vault.delete(cardID)
        withAnimation(.easeOut(duration: 0.22)) {
            refresh()
        }
    }

    func confirmCloseEditor(isNew: Bool, proceed: @escaping () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = isNew
            ? L10n.text("workspace.currently_adding_an_item_close")
            : L10n.text("workspace.currently_editing_an_item_close")
        alert.informativeText = isNew
            ? L10n.text("workspace.closing_now_will_discard_any_2")
            : L10n.text("workspace.closing_now_will_discard_any")
        alert.addButton(
            withTitle: isNew
                ? L10n.text("workspace.keep_adding")
                : L10n.text("window.keep_editing")
        )
        let closeBtn = alert.addButton(withTitle: L10n.text("workspace.close"))
        closeBtn.hasDestructiveAction = true
        presentAlertSheet(alert) { response in
            if response == .alertSecondButtonReturn {
                proceed()
            }
        }
    }

    func confirmDiscard(_ proceed: @escaping () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("workspace.discard_unsaved_changes")
        alert.informativeText = L10n.text("workspace.your_edits_have_not_been")
        alert.addButton(withTitle: L10n.text("window.keep_editing"))
        let discardBtn = alert.addButton(withTitle: L10n.text("workspace.discard"))
        discardBtn.hasDestructiveAction = true
        presentAlertSheet(alert, fallbackWithoutWindow: proceed) { response in
            if response == .alertSecondButtonReturn {
                proceed()
            }
        }
    }

    private func presentAlertSheet(
        _ alert: NSAlert,
        fallbackWithoutWindow: (() -> Void)? = nil,
        handler: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        guard let window = view.window else {
            fallbackWithoutWindow?()
            return
        }
        guard window.attachedSheet == nil, alertBackdropView == nil else { return }

        if let contentView = window.contentView {
            alertBackdropView = ModalBackdropView.attach(to: contentView)
        }
        syncModalLockState()
        VaultSecurity.applyScreenCaptureProtection(to: alert.window)
        alert.beginSheetModal(for: window) { [weak self] response in
            Task { @MainActor [weak self] in
                self?.removeAlertBackdrop(animated: true)
                handler(response)
            }
        }
    }

    private func removeAlertBackdrop(animated: Bool) {
        guard let scrim = alertBackdropView else { return }
        alertBackdropView = nil
        scrim.dismiss(animated: animated)
        syncModalLockState()
    }

    func setSettingsModalOpen(_ isOpen: Bool) {
        guard isSettingsModalOpen != isOpen else { return }
        isSettingsModalOpen = isOpen
        syncModalLockState()
    }

    private func syncModalLockState() {
        let locked = isWorkspaceModalLocked
        rightState.isModalLocked = locked
        sidebar.setInteractionLocked(locked)
        list.setModalLocked(locked)
        sidebarToggleBtn.isHoverLocked = locked
        privacyBtn.isHoverLocked = locked
        addBtn.isHoverLocked = locked
        lockBtn.isHoverLocked = locked
        if locked {
            NSCursor.arrow.set()
        }
    }

    func invalidateEditorOnLock() {
        sidebarAnimator.stop()
        initialLoadingTask?.cancel()
        initialLoadingTask = nil
        isInitialLoading = false
        rightState.isInitialLoading = false
        isSettingsModalOpen = false
        sidebar.dismissTagPopover()
        removeAlertBackdrop(animated: false)
        syncModalLockState()
        rightState.editorModel?.invalidate()
        rightState.editorModel = nil
        rightState.revealedFieldID = nil
    }

    // MARK: - Escape to Deselect

    override func cancelOperation(_ sender: Any?) {
        guard !isEditing, !isWorkspaceModalLocked, selectedCardID != nil else { return }
        selectedCardID = nil
        rightState.revealedFieldID = nil
        refresh()
    }

    // MARK: - NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSSearchField) === searchField else { return }
        searchQuery = searchField.stringValue
        refresh()
    }
}

private final class GlowingSearchField: NSSearchField {
    var onFocusChange: ((Bool) -> Void)?
    private var windowObservers: [NSObjectProtocol] = []
    private var firstResponderObservation: NSKeyValueObservation?
    private var lastReportedFocus = false

    private var isFocusedForGlow: Bool {
        guard let window, window.isKeyWindow else { return false }
        if let editor = currentEditor(), window.firstResponder === editor { return true }
        if let tv = window.firstResponder as? NSTextView, tv.delegate as AnyObject? === self { return true }
        return window.firstResponder === self
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        syncFocus()
        return ok
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        syncFocus()
    }

    override func textDidBeginEditing(_ notification: Notification) {
        super.textDidBeginEditing(notification)
        syncFocus()
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        syncFocus()
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        syncFocus()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        teardownObservers()
        guard let window else {
            notifyFocus(false)
            return
        }
        // Observe firstResponder directly: mouse clicks on NSSearchField install the window's field editor
        // as firstResponder without always invoking NSSearchField.becomeFirstResponder().
        firstResponderObservation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.syncFocus()
                // Re-check on the next runloop turn in case AppKit attaches currentEditor() right after KVO fires.
                DispatchQueue.main.async { [weak self] in
                    self?.syncFocus()
                }
            }
        }
        let becomeKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncFocus() }
        }
        let resignKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.notifyFocus(false) }
        }
        let appActive = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncFocus() }
        }
        let appResign = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.notifyFocus(false) }
        }
        windowObservers = [becomeKey, resignKey, appActive, appResign]
        syncFocus()
    }

    private func teardownObservers() {
        firstResponderObservation?.invalidate()
        firstResponderObservation = nil
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
    }

    private func syncFocus() {
        notifyFocus(isFocusedForGlow)
    }

    private func notifyFocus(_ active: Bool) {
        guard active != lastReportedFocus else { return }
        lastReportedFocus = active
        onFocusChange?(active)
    }

    deinit {
        firstResponderObservation?.invalidate()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
    }
}

/// Outer-only diffused focus glow (~6pt spread, ~45% edge opacity) around the capsule search field.
private final class SearchFocusGlowView: NSView {
    static let padding: CGFloat = 12

    private var isActive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let fieldRect = bounds.insetBy(dx: Self.padding, dy: Self.padding)
        guard fieldRect.width > 0, fieldRect.height > 0 else { return }
        let r = fieldRect.height / 2

        var accent = VaultColor.accent
        effectiveAppearance.performAsCurrentDrawingAppearance {
            accent = VaultColor.accent.usingColorSpace(.sRGB) ?? VaultColor.accent
        }

        ctx.saveGState()
        // Clip strictly outside the capsule interior so the glow never tints dark-mode translucent fields.
        let clipPath = CGMutablePath()
        clipPath.addRect(bounds)
        clipPath.addRoundedRect(in: fieldRect, cornerWidth: r, cornerHeight: r)
        ctx.addPath(clipPath)
        ctx.clip(using: .evenOdd)

        let expanded = fieldRect.insetBy(dx: -1, dy: -1)
        // Cast pure Gaussian outer shadow without drawing a hard solid 1pt ring (matches shadowRadius: 3, opacity: 0.72).
        let shadowShift: CGFloat = 2000
        let shifted = expanded.offsetBy(dx: shadowShift, dy: 0)
        let shiftedPath = CGPath(roundedRect: shifted, cornerWidth: r + 1, cornerHeight: r + 1, transform: nil)
        ctx.setShadow(offset: CGSize(width: -shadowShift, height: 0), blur: 6, color: accent.withAlphaComponent(0.72).cgColor)
        ctx.setFillColor(accent.cgColor)
        ctx.addPath(shiftedPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if active {
            needsDisplay = true
        }
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
        if duration == 0 {
            alphaValue = active ? 1 : 0
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = active ? 1 : 0
            }
        }
    }
}
