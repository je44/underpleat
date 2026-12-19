import AppKit
import Observation
import SwiftUI

// MARK: - In-Window Anchored Overlay Host (Proposal B1: Right-Aligned, Clamped, Auto-Flip)

private enum VaultFloatingOverlaySpace {
    static let name = "VaultFloatingOverlaySpace"
}

struct VaultFloatingPlacement: Equatable {
    enum Direction: Equatable {
        case down
        case up
    }

    let x: CGFloat
    let width: CGFloat
    let direction: Direction
    /// Distance from host top edge when `.down`, or from host bottom edge when `.up`.
    let edgeOffset: CGFloat
    let maxHeight: CGFloat
    let isHeightClamped: Bool

    static func compute(
        anchor: CGRect,
        hostSize: CGSize,
        preferredWidth: CGFloat,
        idealHeight: CGFloat,
        inset: CGFloat = 12,
        gap: CGFloat = 5
    ) -> VaultFloatingPlacement {
        let hostW = max(0, hostSize.width)
        let hostH = max(0, hostSize.height)
        let clampedInset = min(inset, hostW / 2, hostH / 2)

        let width = max(0, min(preferredWidth, hostW - clampedInset * 2))

        // B1: Right-align with trigger button (clean flush edge for trailing form controls), then clamp inside host.
        let preferredX = anchor.maxX - width
        let maxX = max(clampedInset, hostW - width - clampedInset)
        let x = min(max(preferredX, clampedInset), maxX)

        // Compute strict available space below and above while staying within [clampedInset, hostH - clampedInset].
        let topYWhenDown = min(max(anchor.maxY + gap, clampedInset), hostH - clampedInset)
        let availBelow = max(0, (hostH - clampedInset) - topYWhenDown)

        let bottomYWhenUp = min(max(anchor.minY - gap, clampedInset), hostH - clampedInset)
        let availAbove = max(0, bottomYWhenUp - clampedInset)

        let direction: Direction = (availBelow < idealHeight && availAbove > availBelow) ? .up : .down
        let available = direction == .down ? availBelow : availAbove
        let maxHeight = max(0, min(idealHeight, available))
        let edgeOffset = direction == .down ? topYWhenDown : (hostH - bottomYWhenUp)

        let placement = VaultFloatingPlacement(
            x: x,
            width: width,
            direction: direction,
            edgeOffset: edgeOffset,
            maxHeight: maxHeight,
            isHeightClamped: maxHeight < idealHeight - 0.5
        )
        assert(placement.x >= clampedInset - 0.001 && placement.x + placement.width <= hostW - clampedInset + 0.001)
        assert(placement.edgeOffset >= clampedInset - 0.001 && placement.edgeOffset + placement.maxHeight <= hostH - clampedInset + 0.001)
        return placement
    }
}

private final class VaultEventMonitorBag {
    var keyMonitor: Any?
    var mouseMonitor: Any?

    func removeAll() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        if let m = mouseMonitor {
            NSEvent.removeMonitor(m)
            mouseMonitor = nil
        }
    }

    deinit {
        removeAll()
    }
}

@Observable
@MainActor
final class VaultFloatingOverlayController {
    struct ActivePresentation {
        let id: UUID
        var anchor: CGRect
        let preferredWidth: CGFloat
        let idealHeight: CGFloat
        let content: (CGFloat) -> AnyView
    }

    private(set) var active: ActivePresentation?
    @ObservationIgnored weak var hostView: NSView?
    @ObservationIgnored private let monitors = VaultEventMonitorBag()

    func isPresented(id: UUID) -> Bool {
        active?.id == id
    }

    func present<Content: View>(
        id: UUID,
        anchor: CGRect,
        preferredWidth: CGFloat,
        idealHeight: CGFloat,
        @ViewBuilder content: @escaping (CGFloat) -> Content
    ) {
        active = ActivePresentation(
            id: id,
            anchor: anchor,
            preferredWidth: preferredWidth,
            idealHeight: idealHeight,
            content: { maxHeight in AnyView(content(maxHeight)) }
        )
        installMonitorsIfNeeded()
    }

    func dismiss(id: UUID? = nil) {
        guard let current = active else { return }
        if let id, current.id != id { return }
        active = nil
        monitors.removeAll()
    }

    private func installMonitorsIfNeeded() {
        if monitors.keyMonitor == nil {
            monitors.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.active != nil else { return event }
                // Intercept Escape before CardEditorView's .cancelAction cancels the entire editor.
                if event.keyCode == 53,
                   self.hostView?.window == nil || event.window === self.hostView?.window {
                    self.dismiss()
                    return nil
                }
                return event
            }
        }

        if monitors.mouseMonitor == nil {
            monitors.mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, self.active != nil, let hostView = self.hostView else { return event }
                // Dismiss if clicking outside the host pane (sidebar, item list, toolbar, or another window) and pass click through.
                if event.window !== hostView.window {
                    self.dismiss()
                } else {
                    let pt = hostView.convert(event.locationInWindow, from: nil)
                    if !hostView.bounds.contains(pt) {
                        self.dismiss()
                    }
                }
                return event
            }
        }
    }
}

private struct VaultOverlayHostViewProbe: NSViewRepresentable {
    let controller: VaultFloatingOverlayController

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            controller.hostView = view
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if controller.hostView !== nsView {
            DispatchQueue.main.async {
                controller.hostView = nsView
            }
        }
    }
}

private struct VaultFloatingOverlayHostModifier: ViewModifier {
    let controller: VaultFloatingOverlayController
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: VaultFloatingOverlaySpace.name)
            .background(VaultOverlayHostViewProbe(controller: controller))
            .environment(controller)
            .overlay {
                if let active = controller.active {
                    GeometryReader { geo in
                        let placement = VaultFloatingPlacement.compute(
                            anchor: active.anchor,
                            hostSize: geo.size,
                            preferredWidth: active.preferredWidth,
                            idealHeight: active.idealHeight
                        )
                        let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

                        ZStack(alignment: placement.direction == .down ? .topLeading : .bottomLeading) {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    controller.dismiss()
                                }

                            active.content(placement.maxHeight)
                                .frame(width: placement.width)
                                .background(VaultColor.swCardBg, in: cardShape)
                                .clipShape(cardShape)
                                .overlay(
                                    cardShape.strokeBorder(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.14)
                                            : Color.black.opacity(0.11),
                                        lineWidth: 0.5
                                    )
                                )
                                .shadow(
                                    color: .black.opacity(colorScheme == .dark ? 0.48 : 0.14),
                                    radius: 14,
                                    x: 0,
                                    y: placement.direction == .down ? 6 : -4
                                )
                                .shadow(
                                    color: .black.opacity(colorScheme == .dark ? 0.28 : 0.06),
                                    radius: 3,
                                    x: 0,
                                    y: 1
                                )
                                .padding(.leading, placement.x)
                                .padding(
                                    placement.direction == .down ? .top : .bottom,
                                    placement.edgeOffset
                                )
                                .transition(
                                    .opacity.combined(
                                        with: .scale(
                                            scale: 0.98,
                                            anchor: placement.direction == .down ? .topTrailing : .bottomTrailing
                                        )
                                    )
                                )
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .ignoresSafeArea(.keyboard)
                }
            }
            .animation(.easeOut(duration: 0.12), value: controller.active?.id)
            .onDisappear {
                controller.dismiss()
            }
    }
}

extension View {
    func vaultFloatingOverlayHost(controller: VaultFloatingOverlayController) -> some View {
        modifier(VaultFloatingOverlayHostModifier(controller: controller))
    }

    fileprivate func trackVaultAnchorFrame(
        id: UUID,
        overlay: VaultFloatingOverlayController?,
        anchorFrame: Binding<CGRect>
    ) -> some View {
        background(
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named(VaultFloatingOverlaySpace.name))
                Color.clear
                    .onAppear {
                        anchorFrame.wrappedValue = frame
                    }
                    .onChange(of: frame) { oldFrame, newFrame in
                        anchorFrame.wrappedValue = newFrame
                        // Auto-dismiss when parent ScrollView scrolls or layout moves while open.
                        if let overlay, overlay.isPresented(id: id),
                           abs(newFrame.minY - oldFrame.minY) > 2 || abs(newFrame.minX - oldFrame.minX) > 2 {
                            overlay.dismiss(id: id)
                        }
                    }
            }
        )
    }
}

// MARK: - Unified App Dropdown Picker (matches Region picker, NO search bar by default)

struct VaultDropdownItem<Value: Hashable>: Identifiable {
    let id: String
    let value: Value
    let title: String
    var detail: String? = nil
    var dividerAbove: Bool = false
    var sectionHeader: String? = nil

    init(
        id: String? = nil,
        value: Value,
        title: String,
        detail: String? = nil,
        dividerAbove: Bool = false,
        sectionHeader: String? = nil
    ) {
        self.id = id ?? "\(value)"
        self.value = value
        self.title = title
        self.detail = detail
        self.dividerAbove = dividerAbove
        self.sectionHeader = sectionHeader
    }
}

struct VaultDropdownSearch<Value: Hashable> {
    let placeholder: String
    let results: (String) -> [VaultDropdownItem<Value>]
    let customItem: (String) -> VaultDropdownItem<Value>
}

struct VaultDropdownPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [VaultDropdownItem<Value>]
    var placeholder: String = ""
    var width: CGFloat? = nil
    var popoverWidth: CGFloat? = nil
    var search: VaultDropdownSearch<Value>? = nil

    @Environment(VaultFloatingOverlayController.self) private var overlayController: VaultFloatingOverlayController?
    @State private var controlID = UUID()
    @State private var anchorFrame: CGRect = .zero
    @State private var fallbackPresented = false

    private var isPresented: Bool {
        if let overlayController {
            return overlayController.isPresented(id: controlID)
        }
        return fallbackPresented
    }

    private var selectedItem: VaultDropdownItem<Value>? {
        items.first { $0.value == selection }
    }

    private var resolvedPopoverWidth: CGFloat {
        popoverWidth ?? max(width ?? 180, 196)
    }

    private var estimatedListHeight: CGFloat {
        if search != nil { return 328 }
        var total: CGFloat = 12
        for item in items {
            if item.dividerAbove { total += 7 }
            if item.sectionHeader != nil { total += 24 }
            total += VaultFormMetrics.dropdownRowHeight + 2
        }
        return min(210, max(44, total))
    }

    var body: some View {
        Button {
            if let overlayController {
                if overlayController.isPresented(id: controlID) {
                    overlayController.dismiss(id: controlID)
                } else {
                    overlayController.present(
                        id: controlID,
                        anchor: anchorFrame,
                        preferredWidth: resolvedPopoverWidth,
                        idealHeight: estimatedListHeight
                    ) { maxHeight in
                        VaultDropdownMenuContent(
                            selection: $selection,
                            items: items,
                            search: search,
                            height: min(estimatedListHeight, maxHeight),
                            onDismiss: { overlayController.dismiss(id: controlID) }
                        )
                    }
                }
            } else {
                fallbackPresented.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                if let selectedItem {
                    Text(selectedItem.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(1)
                } else {
                    Text(placeholder)
                        .font(.system(size: 13))
                        .foregroundStyle(VaultColor.swInkTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(kubai: .upDown, size: 14)
                    .foregroundStyle(VaultColor.swIconInk)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: VaultFormMetrics.fieldHeight)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(isPresented ? VaultColor.swAccent : VaultColor.swCardBorder, lineWidth: isPresented ? 1 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trackVaultAnchorFrame(id: controlID, overlay: overlayController, anchorFrame: $anchorFrame)
        .popover(isPresented: $fallbackPresented) {
            VaultDropdownMenuContent(
                selection: $selection,
                items: items,
                search: search,
                height: estimatedListHeight,
                onDismiss: { fallbackPresented = false }
            )
            .frame(width: resolvedPopoverWidth)
        }
    }
}

private struct VaultDropdownMenuContent<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [VaultDropdownItem<Value>]
    let search: VaultDropdownSearch<Value>?
    let height: CGFloat
    let onDismiss: () -> Void

    @State private var hoveredID: String?

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = search?.results(term) ?? items
        VStack(spacing: 0) {
            if let search {
                HStack(spacing: 7) {
                    Image(kubai: .search, size: 15).foregroundStyle(VaultColor.swIconInk)
                    TextField(search.placeholder, text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($searchFocused)
                        .onSubmit {
                            guard !term.isEmpty else { return }
                            let item = results.first ?? search.customItem(term)
                            selection = item.value
                            onDismiss()
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(kubai: .clearSearch, size: 15).foregroundStyle(VaultColor.swIconInk)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.text("card.clear_search"))
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius))
                .padding(10)
                Divider().overlay(VaultColor.swHairline)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(results) { item in
                        if item.dividerAbove {
                            Rectangle()
                                .fill(VaultColor.swHairline)
                                .frame(height: 0.5)
                                .padding(.vertical, 3)
                                .padding(.horizontal, 8)
                        }
                        if let header = item.sectionHeader, !header.isEmpty {
                            Text(header)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(VaultColor.swInkTertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                        }
                        optionRow(item)
                    }
                }
                .padding(6)
            }
            .id(term)
            if let search, !term.isEmpty {
                Divider().overlay(VaultColor.swHairline)
                optionRow(search.customItem(term)).padding(6)
            }
        }
        .frame(height: height)
        .background(VaultColor.swCardBg)
        .onAppear {
            if search != nil { Task { @MainActor in searchFocused = true } }
        }
    }

    private func optionRow(_ item: VaultDropdownItem<Value>) -> some View {
        let isSelected = item.value == selection
        let hovered = hoveredID == item.id

        return Button {
            selection = item.value
            onDismiss()
        } label: {
            HStack(spacing: 8) {
                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInk)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let detail = item.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                }

                if isSelected {
                    Image(kubai: .check, size: 14)
                        .foregroundStyle(VaultColor.swAccentText)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: VaultFormMetrics.dropdownRowHeight)
            .background(
                isSelected ? VaultColor.swAccentSoft.opacity(0.65) : (hovered ? VaultColor.swHover : .clear),
                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveredID = isOver ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
    }
}

// MARK: - Inline Saved Email Quick-Link Picker

struct InlineEmailLinkPicker: View {
    let emailCards: [Card]
    let selectedEmailID: UUID?
    let privacy: VaultPrivacy
    let onSelect: (UUID?) -> Void

    @Environment(VaultFloatingOverlayController.self) private var overlayController: VaultFloatingOverlayController?
    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var controlID = UUID()
    @State private var anchorFrame: CGRect = .zero
    @State private var fallbackPresented = false
    @State private var isHovered = false

    private var isPresented: Bool {
        if let overlayController {
            return overlayController.isPresented(id: controlID)
        }
        return fallbackPresented
    }

    private var showsAddresses: Bool {
        !(privacy == .masked && VaultPrivacy.maskAllFields)
    }

    private var estimatedMenuHeight: CGFloat {
        let rowHeight: CGFloat = showsAddresses ? 42 : 34
        let listHeight = CGFloat(emailCards.count) * (rowHeight + 2)
        let unlinkHeight: CGFloat = selectedEmailID != nil ? 41 : 0
        return min(248, max(44, listHeight + unlinkHeight + 12))
    }

    var body: some View {
        let isLinked = selectedEmailID != nil
        let highlighted = isHovered || isPresented

        Button {
            if let overlayController {
                if overlayController.isPresented(id: controlID) {
                    overlayController.dismiss(id: controlID)
                } else {
                    overlayController.present(
                        id: controlID,
                        anchor: anchorFrame,
                        preferredWidth: 268,
                        idealHeight: estimatedMenuHeight
                    ) { maxHeight in
                        InlineEmailLinkMenuContent(
                            emailCards: emailCards,
                            selectedEmailID: selectedEmailID,
                            showsAddresses: showsAddresses,
                            height: min(estimatedMenuHeight, maxHeight),
                            onSelect: { chosenID in
                                onSelect(chosenID)
                                overlayController.dismiss(id: controlID)
                            }
                        )
                    }
                }
            } else {
                fallbackPresented.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                if !isLinked {
                    Image(kubai: .mail, size: 12)
                }
                Text(isLinked ? L10n.text("editor.change_linked_email") : L10n.text("editor.link_saved_email"))
                    .font(.system(size: 11.5, weight: .medium))
                Image(kubai: .down, size: 10.5)
            }
            .foregroundStyle(isLinked ? (highlighted ? VaultColor.swInk : VaultColor.swInkSecondary) : VaultColor.swAccentText)
            .padding(.horizontal, isLinked ? 6 : 7)
            .frame(height: 20)
            .background(
                isLinked
                    ? (highlighted ? VaultColor.swHover : .clear)
                    : (highlighted ? VaultColor.swAccentSoft : VaultColor.swAccentSoft.opacity(0.55)),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = !isModalLocked && $0 }
        .onChange(of: isModalLocked) { _, locked in
            if locked { isHovered = false }
        }
        .trackVaultAnchorFrame(id: controlID, overlay: overlayController, anchorFrame: $anchorFrame)
        .popover(isPresented: $fallbackPresented) {
            InlineEmailLinkMenuContent(
                emailCards: emailCards,
                selectedEmailID: selectedEmailID,
                showsAddresses: showsAddresses,
                height: estimatedMenuHeight,
                onSelect: { chosenID in
                    onSelect(chosenID)
                    fallbackPresented = false
                }
            )
            .frame(width: 268)
        }
    }
}

private struct InlineEmailLinkMenuContent: View {
    let emailCards: [Card]
    let selectedEmailID: UUID?
    let showsAddresses: Bool
    let height: CGFloat
    let onSelect: (UUID?) -> Void

    @State private var hoveredID: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(emailCards) { card in
                    let isSelected = card.id == selectedEmailID
                    let rowID = card.id.uuidString
                    let hovered = hoveredID == rowID
                    let displayTitle = card.title.isEmpty ? L10n.text("list.untitled") : card.title

                    Button {
                        onSelect(card.id)
                    } label: {
                        HStack(spacing: 8) {
                            CardIconView(card: card, size: 22, cornerRadius: 5.5)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(displayTitle)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInk)
                                    .lineLimit(1)

                                if showsAddresses, let address = card.primaryEmailAddress {
                                    Text(address)
                                        .font(.system(size: 11))
                                        .foregroundStyle(VaultColor.swInkSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }

                            Spacer(minLength: 6)

                            if isSelected {
                                Image(kubai: .check, size: 14)
                                    .foregroundStyle(VaultColor.swAccentText)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: showsAddresses ? 42 : 34)
                        .background(
                            isSelected ? VaultColor.swAccentSoft.opacity(0.65) : (hovered ? VaultColor.swHover : .clear),
                            in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isOver in
                        hoveredID = isOver ? rowID : (hoveredID == rowID ? nil : hoveredID)
                    }
                }

                if selectedEmailID != nil {
                    Rectangle()
                        .fill(VaultColor.swHairline)
                        .frame(height: 0.5)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)

                    let unlinkHovered = hoveredID == "__unlink__"
                    Button {
                        onSelect(nil)
                    } label: {
                        HStack(spacing: 7) {
                            Image(kubai: .lockOpen, size: 13.5)
                                .foregroundStyle(VaultColor.swIconInk)
                            Text(L10n.text("editor.unlink_enter_manually"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(VaultColor.swInkSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                        .background(
                            unlinkHovered ? VaultColor.swHover : .clear,
                            in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isOver in
                        hoveredID = isOver ? "__unlink__" : (hoveredID == "__unlink__" ? nil : hoveredID)
                    }
                }
            }
            .padding(6)
        }
        .frame(height: height)
        .background(VaultColor.swCardBg)
    }
}

// MARK: - Unified Crisp Checkbox

struct VaultCheckbox: View {
    let title: String
    @Binding var isOn: Bool

    @State private var isHovered = false

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(isOn ? VaultColor.swAccent : VaultColor.swInputBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .strokeBorder(
                                    isOn ? VaultColor.swAccent : (isHovered ? VaultColor.swAccent.opacity(0.6) : VaultColor.swCardBorder),
                                    lineWidth: isOn ? 0 : 1
                                )
                        )
                    if isOn {
                        Image(kubai: .check, size: 12)
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: VaultFormMetrics.checkboxSize, height: VaultFormMetrics.checkboxSize)

                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isOn ? VaultColor.swInk : VaultColor.swInkSecondary)
            }
            .padding(.horizontal, 8)
            .frame(height: VaultFormMetrics.fieldHeight)
            .background(
                isHovered ? VaultColor.swHover : .clear,
                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Searchable Country / Region Picker

struct SearchableRegionPicker: View {
    @Binding var selection: String?
    var hasError: Bool = false

    @Environment(VaultFloatingOverlayController.self) private var overlayController: VaultFloatingOverlayController?
    @State private var controlID = UUID()
    @State private var anchorFrame: CGRect = .zero
    @State private var fallbackPresented = false

    private static let panelWidth: CGFloat = 304
    private static let idealHeight: CGFloat = 321

    private var isPresented: Bool {
        if let overlayController {
            return overlayController.isPresented(id: controlID)
        }
        return fallbackPresented
    }

    private var selectedRegion: PhoneRegion? {
        selection.flatMap(PhoneRegion.find)
    }

    var body: some View {
        Button {
            if let overlayController {
                if overlayController.isPresented(id: controlID) {
                    overlayController.dismiss(id: controlID)
                } else {
                    overlayController.present(
                        id: controlID,
                        anchor: anchorFrame,
                        preferredWidth: Self.panelWidth,
                        idealHeight: Self.idealHeight
                    ) { maxHeight in
                        SearchableRegionMenuContent(
                            selection: $selection,
                            height: min(Self.idealHeight, maxHeight),
                            onDismiss: { overlayController.dismiss(id: controlID) }
                        )
                    }
                }
            } else {
                fallbackPresented.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                if let region = selectedRegion {
                    RegionFlagView(regionID: region.id, size: 17, cornerRadius: 4)
                    Text(region.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(region.prefix)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(VaultColor.swInkSecondary)
                } else {
                    Text(L10n.text("phone.select_region"))
                        .font(.system(size: 13))
                        .foregroundStyle(VaultColor.swInkTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                Image(kubai: .upDown, size: 14)
                    .foregroundStyle(VaultColor.swIconInk)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 168, maxWidth: 224, minHeight: VaultFormMetrics.fieldHeight, maxHeight: VaultFormMetrics.fieldHeight)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(
                        isPresented ? VaultColor.swAccent : (hasError ? VaultColor.swDangerInk : VaultColor.swCardBorder),
                        lineWidth: (isPresented || hasError) ? 1 : 0.5
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trackVaultAnchorFrame(id: controlID, overlay: overlayController, anchorFrame: $anchorFrame)
        .popover(isPresented: $fallbackPresented) {
            SearchableRegionMenuContent(
                selection: $selection,
                height: Self.idealHeight,
                onDismiss: { fallbackPresented = false }
            )
            .frame(width: Self.panelWidth)
        }
    }
}

private struct SearchableRegionMenuContent: View {
    @Binding var selection: String?
    let height: CGFloat
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var hoveredID: String?
    @FocusState private var searchFocused: Bool

    private var selectedRegion: PhoneRegion? {
        selection.flatMap(PhoneRegion.find)
    }

    private var filteredOptions: [CardOption] {
        PhoneRegion.search(query)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 7) {
                Image(kubai: .search, size: 15)
                    .foregroundStyle(VaultColor.swIconInk)

                TextField(
                    L10n.text("phone.search_country_code_or_886"),
                    text: $query
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onSubmit {
                    if let first = filteredOptions.first {
                        selection = first.id
                        onDismiss()
                    }
                }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(kubai: .clearSearch, size: 15)
                            .foregroundStyle(VaultColor.swIconInk)
                            .accessibilityLabel(L10n.text("card.clear_search"))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: VaultFormMetrics.fieldHeight)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .padding(10)

            Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)

            // Results list
            ScrollView {
                LazyVStack(spacing: 2) {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       let current = selectedRegion {
                        regionRow(
                            id: "selected-\(current.id)",
                            regionID: current.id,
                            name: current.name,
                            prefix: current.pickerBadgePrefix,
                            isSelected: true
                        ) {
                            onDismiss()
                        }

                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.vertical, 3)
                            .padding(.horizontal, 8)
                    }

                    if filteredOptions.isEmpty {
                        VStack(spacing: 5) {
                            Image(kubai: .globe, size: 20)
                                .foregroundStyle(VaultColor.swIconInk)
                            Text(L10n.text("phone.no_matching_region"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 34)
                    } else {
                        let emptyQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ForEach(filteredOptions) { option in
                            if emptyQuery && option.id == selection {
                                EmptyView()
                            } else if let region = PhoneRegion.find(option.id) {
                                regionRow(
                                    id: region.id,
                                    regionID: region.id,
                                    name: region.name,
                                    prefix: region.pickerBadgePrefix,
                                    isSelected: selection == region.id
                                ) {
                                    selection = region.id
                                    onDismiss()
                                }
                            }
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: height)
        .background(VaultColor.swCardBg)
        .onAppear {
            Task { @MainActor in
                searchFocused = true
            }
        }
    }

    private func regionRow(
        id: String,
        regionID: String?,
        name: String,
        prefix: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredID == id
        return Button(action: action) {
            HStack(spacing: 8) {
                if let regionID {
                    RegionFlagView(regionID: regionID, size: 18, cornerRadius: 4)
                        .frame(width: 22)
                } else {
                    Image(kubai: .circleMinus, size: 15)
                        .foregroundStyle(VaultColor.swIconInk)
                        .frame(width: 22)
                }

                Text(name)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInk)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let prefix {
                    Text(prefix)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            isSelected ? VaultColor.swAccentSoft : VaultColor.swPillBg,
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }

                if isSelected {
                    Image(kubai: .check, size: 14)
                        .foregroundStyle(VaultColor.swAccentText)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: VaultFormMetrics.dropdownRowHeight)
            .background(
                isSelected ? VaultColor.swAccentSoft.opacity(0.65) : (hovered ? VaultColor.swHover : .clear),
                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveredID = isOver ? id : (hoveredID == id ? nil : hoveredID)
        }
    }
}

// MARK: - Searchable Global Currency Picker (matches SearchableRegionPicker)

struct CurrencyFlagView: View {
    let currency: SubscriptionCurrency
    var size: CGFloat = 17
    var cornerRadius: CGFloat = 4

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if let regionID = currency.regionID,
           CardIconResolver.image(named: CardIconResolver.regionFlagAsset(for: regionID)) != nil {
            RegionFlagView(regionID: regionID, size: size, cornerRadius: cornerRadius)
        } else {
            ZStack {
                shape.fill(VaultColor.swPillBg)
                Image(kubai: .globe, size: max(10, size * 0.68))
                    .foregroundStyle(VaultColor.swIconInk)
            }
            .frame(width: size, height: size)
            .overlay(shape.strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5))
        }
    }
}

struct SearchableCurrencyPicker: View {
    @Binding var selection: String
    var width: CGFloat? = nil

    @Environment(VaultFloatingOverlayController.self) private var overlayController: VaultFloatingOverlayController?
    @State private var controlID = UUID()
    @State private var anchorFrame: CGRect = .zero
    @State private var fallbackPresented = false
    @State private var isHovered = false

    private static let panelWidth: CGFloat = 304
    private static let idealHeight: CGFloat = 321

    private var isPresented: Bool {
        if let overlayController {
            return overlayController.isPresented(id: controlID)
        }
        return fallbackPresented
    }

    private var selectedCurrency: SubscriptionCurrency {
        SubscriptionCurrency.resolve(selection)
    }

    var body: some View {
        Button {
            if let overlayController {
                if overlayController.isPresented(id: controlID) {
                    overlayController.dismiss(id: controlID)
                } else {
                    overlayController.present(
                        id: controlID,
                        anchor: anchorFrame,
                        preferredWidth: Self.panelWidth,
                        idealHeight: Self.idealHeight
                    ) { maxHeight in
                        SearchableCurrencyMenuContent(
                            selection: $selection,
                            height: min(Self.idealHeight, maxHeight),
                            onDismiss: { overlayController.dismiss(id: controlID) }
                        )
                    }
                }
            } else {
                fallbackPresented.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                CurrencyFlagView(currency: selectedCurrency, size: 17, cornerRadius: 4)

                Text(selectedCurrency.localizedName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(selectedCurrency.code)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(VaultColor.swInkSecondary)

                Image(kubai: .upDown, size: 14)
                    .foregroundStyle(VaultColor.swIconInk)
            }
            .padding(.horizontal, 10)
            .frame(
                minWidth: width ?? 168,
                maxWidth: width ?? 224,
                minHeight: VaultFormMetrics.fieldHeight,
                maxHeight: VaultFormMetrics.fieldHeight
            )
            .background(
                isHovered ? VaultColor.swHover : VaultColor.swInputBg,
                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(
                        isPresented ? VaultColor.swAccent : VaultColor.swCardBorder,
                        lineWidth: isPresented ? 1 : 0.5
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .trackVaultAnchorFrame(id: controlID, overlay: overlayController, anchorFrame: $anchorFrame)
        .popover(isPresented: $fallbackPresented) {
            SearchableCurrencyMenuContent(
                selection: $selection,
                height: Self.idealHeight,
                onDismiss: { fallbackPresented = false }
            )
            .frame(width: Self.panelWidth)
        }
    }
}

struct SearchableCurrencyMenuContent: View {
    @Binding var selection: String
    let height: CGFloat
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var hoveredID: String?
    @FocusState private var searchFocused: Bool

    private var selectedCurrency: SubscriptionCurrency {
        SubscriptionCurrency.resolve(selection)
    }

    private var filteredCurrencies: [SubscriptionCurrency] {
        SubscriptionCurrency.search(query)
    }

    var body: some View {
        let emptyQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(spacing: 0) {
            // Search bar (matches SearchableRegionMenuContent)
            HStack(spacing: 7) {
                Image(kubai: .search, size: 15)
                    .foregroundStyle(VaultColor.swIconInk)

                TextField(
                    L10n.text("currency.search_placeholder"),
                    text: $query
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onSubmit {
                    if let first = filteredCurrencies.first {
                        selection = first.code
                        onDismiss()
                    }
                }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(kubai: .clearSearch, size: 15)
                            .foregroundStyle(VaultColor.swIconInk)
                            .accessibilityLabel(L10n.text("card.clear_search"))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: VaultFormMetrics.fieldHeight)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .padding(10)

            Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)

            // Results list
            ScrollView {
                LazyVStack(spacing: 2) {
                    if emptyQuery {
                        currencyRow(
                            id: "selected-\(selectedCurrency.code)",
                            currency: selectedCurrency,
                            isSelected: true
                        ) {
                            onDismiss()
                        }

                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.vertical, 3)
                            .padding(.horizontal, 8)
                    }

                    if filteredCurrencies.isEmpty {
                        VStack(spacing: 5) {
                            Image(kubai: .globe, size: 20)
                                .foregroundStyle(VaultColor.swIconInk)
                            Text(L10n.text("currency.no_matching"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 34)
                    } else {
                        ForEach(filteredCurrencies) { currency in
                            if emptyQuery && currency.code == selectedCurrency.code {
                                EmptyView()
                            } else {
                                currencyRow(
                                    id: currency.code,
                                    currency: currency,
                                    isSelected: selection.uppercased() == currency.code
                                ) {
                                    selection = currency.code
                                    onDismiss()
                                }
                            }
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: height)
        .background(VaultColor.swCardBg)
        .onAppear {
            Task { @MainActor in
                searchFocused = true
            }
        }
    }

    private func currencyRow(
        id: String,
        currency: SubscriptionCurrency,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredID == id
        return Button(action: action) {
            HStack(spacing: 8) {
                CurrencyFlagView(currency: currency, size: 18, cornerRadius: 4)
                    .frame(width: 22)

                Text(currency.localizedName)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInk)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(currency.badgeText)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        isSelected ? VaultColor.swAccentSoft : VaultColor.swPillBg,
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )

                if isSelected {
                    Image(kubai: .check, size: 14)
                        .foregroundStyle(VaultColor.swAccentText)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: VaultFormMetrics.dropdownRowHeight)
            .background(
                isSelected ? VaultColor.swAccentSoft.opacity(0.65) : (hovered ? VaultColor.swHover : .clear),
                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveredID = isOver ? id : (hoveredID == id ? nil : hoveredID)
        }
    }
}

// MARK: - Custom Expiry Date Picker (uidesign.tips-inspired)

struct ExpiryDatePicker: View {
    @Binding var date: Date
    let cycle: PhoneRenewalCycle?
    var kind: PhoneExpiry.Kind = .phoneKeepAlive

    @Environment(VaultFloatingOverlayController.self) private var overlayController: VaultFloatingOverlayController?
    @State private var controlID = UUID()
    @State private var anchorFrame: CGRect = .zero
    @State private var fallbackPresented = false

    private static let panelWidth: CGFloat = 296
    private static let idealHeight: CGFloat = 408

    private var isPresented: Bool {
        if let overlayController {
            return overlayController.isPresented(id: controlID)
        }
        return fallbackPresented
    }

    private var previewExpiry: PhoneExpiry {
        PhoneExpiry(date, cycle: cycle)
    }

    private var statusColors: (bg: Color, ink: Color) {
        switch previewExpiry.status(at: .now, kind: kind) {
        case .expired: (VaultColor.swDangerBg, VaultColor.swDangerInk)
        case .soon: (VaultColor.swWarnBg, VaultColor.swWarnInk)
        case .upcoming: (VaultColor.swAccentSoft, VaultColor.swAccentText)
        }
    }

    var body: some View {
        Button {
            if let overlayController {
                if overlayController.isPresented(id: controlID) {
                    overlayController.dismiss(id: controlID)
                } else {
                    overlayController.present(
                        id: controlID,
                        anchor: anchorFrame,
                        preferredWidth: Self.panelWidth,
                        idealHeight: Self.idealHeight
                    ) { maxHeight in
                        ExpiryCalendarMenuContent(
                            date: $date,
                            cycle: cycle,
                            kind: kind,
                            maxHeight: maxHeight,
                            onDismiss: { overlayController.dismiss(id: controlID) }
                        )
                    }
                }
            } else {
                fallbackPresented.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(kubai: .calendar, size: 15)
                    .foregroundStyle(VaultColor.swAccentText)

                Text(previewExpiry.title)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(VaultColor.swInk)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 6)

                Text(previewExpiry.relativeSummary())
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusColors.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColors.bg, in: Capsule())

                Image(kubai: .down, size: 14)
                    .foregroundStyle(VaultColor.swIconInk)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 224, minHeight: VaultFormMetrics.fieldHeight, maxHeight: VaultFormMetrics.fieldHeight)
            .fixedSize(horizontal: true, vertical: false)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(isPresented ? VaultColor.swAccent : VaultColor.swCardBorder, lineWidth: isPresented ? 1 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trackVaultAnchorFrame(id: controlID, overlay: overlayController, anchorFrame: $anchorFrame)
        .popover(isPresented: $fallbackPresented) {
            ExpiryCalendarMenuContent(
                date: $date,
                cycle: cycle,
                kind: kind,
                maxHeight: Self.idealHeight,
                onDismiss: { fallbackPresented = false }
            )
            .frame(width: Self.panelWidth)
        }
    }
}

private struct ExpiryCalendarMenuContent: View {
    @Binding var date: Date
    let cycle: PhoneRenewalCycle?
    let kind: PhoneExpiry.Kind
    let maxHeight: CGFloat
    let onDismiss: () -> Void

    @State private var displayedMonth: Date
    @State private var showingMonthYearJump = false
    @State private var typedDateText: String
    @State private var invalidTypedDate = false
    @State private var hoveredDay: Date?

    init(date: Binding<Date>, cycle: PhoneRenewalCycle?, kind: PhoneExpiry.Kind, maxHeight: CGFloat, onDismiss: @escaping () -> Void) {
        _date = date
        self.cycle = cycle
        self.kind = kind
        self.maxHeight = maxHeight
        self.onDismiss = onDismiss
        let initial = date.wrappedValue
        let comps = PhoneExpiry.calendar.dateComponents([.year, .month], from: initial)
        _displayedMonth = State(initialValue: PhoneExpiry.calendar.date(from: comps) ?? initial)
        _typedDateText = State(initialValue: PhoneExpiry(initial).isoString)
    }

    private var calendar: Calendar {
        var cal = PhoneExpiry.calendar
        cal.locale = L10n.locale
        cal.firstWeekday = 2 // Monday-first for cleaner schedule scanning
        return cal
    }

    private var previewExpiry: PhoneExpiry {
        PhoneExpiry(date, cycle: cycle)
    }

    var body: some View {
        Group {
            if maxHeight < 408 {
                ScrollView(.vertical) {
                    calendarBody
                }
                .frame(height: maxHeight)
            } else {
                calendarBody
            }
        }
        .background(VaultColor.swCardBg)
        .onAppear {
            syncPopoverState()
        }
    }

    private var calendarBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Direct manual date input (uidesign.tips: Make Inputs Self-Explanatory)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(kubai: .keyboard, size: 14)
                        .foregroundStyle(VaultColor.swIconInk)

                    TextField("YYYY-MM-DD", text: Binding(
                        get: { typedDateText },
                        set: { newValue in
                            typedDateText = newValue
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                invalidTypedDate = false
                                return
                            }
                            if let parsed = PhoneExpiry.parseDateInput(trimmed) {
                                invalidTypedDate = false
                                applyDate(parsed, syncText: false)
                            } else {
                                invalidTypedDate = trimmed.count >= 8
                            }
                        }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onSubmit {
                        if let parsed = PhoneExpiry.parseDateInput(typedDateText) {
                            invalidTypedDate = false
                            applyDate(parsed, syncText: true)
                        } else {
                            invalidTypedDate = true
                        }
                    }

                    Button(L10n.text("phone.today")) {
                        applyDate(calendar.startOfDay(for: .now), syncText: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(VaultColor.swAccentText)
                }
                .padding(.horizontal, 10)
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(invalidTypedDate ? VaultColor.swDangerInk : VaultColor.swCardBorder, lineWidth: invalidTypedDate ? 1 : 0.5)
                )

                if invalidTypedDate {
                    Text(L10n.text("phone.use_yyyy_mm_dd_format"))
                        .font(.system(size: 11))
                        .foregroundStyle(VaultColor.swDangerInk)
                }
            }

            // 2. Quick jump chips (uidesign.tips: Pick The Correct Element)
            HStack(spacing: 5) {
                if let cycle {
                    quickChip(
                        title: L10n.text("phone.1_cycle"),
                        emphasized: true
                    ) {
                        let base = max(calendar.startOfDay(for: date), calendar.startOfDay(for: .now))
                        applyDate(cycle.nextDate(from: base), syncText: true)
                    }
                }
                if kind == .subscription {
                    quickChip(title: L10n.text("ai_expiry.1m")) {
                        applyDate(PhoneRenewalCycle.months(1).nextDate(from: .now), syncText: true)
                    }
                    quickChip(title: L10n.text("sub_expiry.3m")) {
                        applyDate(PhoneRenewalCycle.months(3).nextDate(from: .now), syncText: true)
                    }
                    quickChip(title: L10n.text("phone.1y")) {
                        applyDate(PhoneRenewalCycle.years(1).nextDate(from: .now), syncText: true)
                    }
                } else {
                    quickChip(title: L10n.text("phone.30d")) {
                        applyDate(PhoneRenewalCycle.days(30).nextDate(from: .now), syncText: true)
                    }
                    quickChip(title: L10n.text("phone.90d")) {
                        applyDate(PhoneRenewalCycle.days(90).nextDate(from: .now), syncText: true)
                    }
                    quickChip(title: L10n.text("phone.180d")) {
                        applyDate(PhoneRenewalCycle.days(180).nextDate(from: .now), syncText: true)
                    }
                    quickChip(title: L10n.text("phone.1y")) {
                        applyDate(PhoneRenewalCycle.years(1).nextDate(from: .now), syncText: true)
                    }
                }
            }

            Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)

            // 3. Month / Year navigation header
            HStack {
                navButton(symbol: .left) {
                    shiftDisplayed(by: showingMonthYearJump ? -12 : -1)
                }

                Spacer()

                Button {
                    showingMonthYearJump.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(showingMonthYearJump ? yearTitle : monthYearTitle)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(VaultColor.swInk)
                        Image(kubai: showingMonthYearJump ? .up : .down, size: 14)
                            .foregroundStyle(VaultColor.swIconInk)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(VaultColor.swPillBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)

                Spacer()

                navButton(symbol: .right) {
                    shiftDisplayed(by: showingMonthYearJump ? 12 : 1)
                }
            }

            // 4. Grid: either fast 12-month selector or fixed 6x7 day grid
            if showingMonthYearJump {
                monthJumpGrid
            } else {
                calendarDayGrid
            }

            Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)

            // 5. Reminder preview footer (uidesign.tips: Inform Users Beforehand)
            HStack(spacing: 6) {
                Image(kubai: .bell, size: 14)
                    .foregroundStyle(VaultColor.swIconInk)
                Text(reminderFooterText)
                    .font(.system(size: 11))
                    .foregroundStyle(VaultColor.swInkSecondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
    }

    private var reminderFooterText: String {
        if previewExpiry.status(at: .now, kind: kind) == .expired {
            return L10n.text("phone.date_is_in_the_past")
        }
        if previewExpiry.reminderDate(leadDays: kind.leadDays) <= .now {
            return kind == .subscription
                ? L10n.text("ai_expiry.within_3_day_alert_window")
                : L10n.text("phone.within_7_day_alert_window")
        }
        return L10n.format("phone.alert_on_at_09_00", previewExpiry.reminderDateTitle(leadDays: kind.leadDays))
    }

    private var calendarDayGrid: some View {
        let weekdays = orderedWeekdaySymbols
        let days = calendarCells(for: displayedMonth)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

        return VStack(spacing: 6) {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, label in
                    Text(label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(VaultColor.swInkTertiary)
                        .frame(height: 20)
                }
            }

            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(days, id: \.date) { cell in
                    dayCellButton(cell)
                }
            }
        }
    }

    private var monthJumpGrid: some View {
        let year = calendar.component(.year, from: displayedMonth)
        let currentMonth = calendar.component(.month, from: displayedMonth)
        let symbols = calendar.shortMonthSymbols
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(1...12, id: \.self) { month in
                let active = month == currentMonth
                Button {
                    if let target = calendar.date(from: DateComponents(year: year, month: month, day: 1)) {
                        displayedMonth = target
                    }
                    showingMonthYearJump = false
                } label: {
                    Text(symbols[month - 1])
                        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : VaultColor.swInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: VaultFormMetrics.fieldHeight)
                        .background(
                            active ? VaultColor.swAccent : VaultColor.swInputBg,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    private func dayCellButton(_ cell: CalendarDayCell) -> some View {
        let isSelected = calendar.isDate(cell.date, inSameDayAs: date)
        let isToday = calendar.isDateInToday(cell.date)
        let isHovered = hoveredDay.map { calendar.isDate($0, inSameDayAs: cell.date) } ?? false

        return Button {
            applyDate(cell.date, syncText: true)
            onDismiss()
        } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: cell.date))")
                    .font(.system(size: 12.5, weight: isSelected ? .bold : (isToday ? .semibold : .regular)).monospacedDigit())
                    .foregroundStyle(
                        isSelected ? .white : (
                            cell.inCurrentMonth
                            ? (isToday ? VaultColor.swAccentText : VaultColor.swInk)
                            : VaultColor.swInkTertiary.opacity(0.5)
                        )
                    )
                if isToday && !isSelected {
                    Circle()
                        .fill(VaultColor.swAccent)
                        .frame(width: 4, height: 4)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
                isSelected ? VaultColor.swAccent : (isHovered ? VaultColor.swHover : .clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isToday && !isSelected ? VaultColor.swAccent.opacity(0.45) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveredDay = isOver ? cell.date : (isHovered ? nil : hoveredDay)
        }
    }

    private func quickChip(title: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(emphasized ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(
                    emphasized ? VaultColor.swAccentSoft : VaultColor.swPillBg,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private func navButton(symbol: KubaiLineIcon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(kubai: symbol, size: 15)
                .foregroundStyle(VaultColor.swIconInk)
                .frame(width: 26, height: 26)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text(symbol == .left ? "action.previous" : "action.next"))
    }

    private var monthYearTitle: String {
        displayedMonth.formatted(.dateTime.year().month(.wide).locale(L10n.locale))
    }

    private var yearTitle: String {
        "\(calendar.component(.year, from: displayedMonth))"
    }

    private var orderedWeekdaySymbols: [String] {
        let raw = calendar.veryShortWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(raw[shift...] + raw[..<shift])
    }

    private func syncPopoverState() {
        displayedMonth = startOfMonth(for: date)
        typedDateText = PhoneExpiry(date).isoString
        invalidTypedDate = false
        showingMonthYearJump = false
    }

    private func applyDate(_ newDate: Date, syncText: Bool) {
        let normalized = calendar.startOfDay(for: newDate)
        date = normalized
        displayedMonth = startOfMonth(for: normalized)
        if syncText {
            typedDateText = PhoneExpiry(normalized).isoString
            invalidTypedDate = false
        }
    }

    private func shiftDisplayed(by months: Int) {
        if let shifted = calendar.date(byAdding: .month, value: months, to: displayedMonth) {
            displayedMonth = startOfMonth(for: shifted)
        }
    }

    private func startOfMonth(for value: Date) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: value)
        return calendar.date(from: comps) ?? value
    }

    private struct CalendarDayCell {
        let date: Date
        let inCurrentMonth: Bool
    }

    private func calendarCells(for monthDate: Date) -> [CalendarDayCell] {
        let firstOfMonth = startOfMonth(for: monthDate)
        let weekday = calendar.component(.weekday, from: firstOfMonth)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -leading, to: firstOfMonth) else { return [] }
        let targetMonth = calendar.component(.month, from: firstOfMonth)

        return (0..<42).compactMap { offset in
            guard let cellDate = calendar.date(byAdding: .day, value: offset, to: gridStart) else { return nil }
            let inMonth = calendar.component(.month, from: cellDate) == targetMonth
            return CalendarDayCell(date: cellDate, inCurrentMonth: inMonth)
        }
    }
}
