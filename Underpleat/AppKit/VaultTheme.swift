import AppKit
import SwiftUI

enum VaultMetrics {
    static let sidebarExpandedWidth: CGFloat = 212
    static let sidebarCollapsedWidth: CGFloat = 56
    static let sidebarFooterHeight: CGFloat = 46
    static let sidebarMotionDuration: TimeInterval = 0.30
    static let toolbarHeight: CGFloat = 48
    static let listStandardWidth: CGFloat = 348
    static let listCompactWidth: CGFloat = 276
    static let compactBreakpoint: CGFloat = 940
    static let windowDefaultSize = NSSize(width: 1160, height: 720)
    static let windowMinSize = NSSize(width: 720, height: 500)
}

/// Unified form control geometry across the entire app (inputs, dropdowns, date triggers, checkboxes).
enum VaultFormMetrics {
    static let fieldHeight: CGFloat = 32
    static let cornerRadius: CGFloat = 6
    static let checkboxSize: CGFloat = 16
    static let dropdownRowHeight: CGFloat = 30
}

func dynColor(light: NSColor, dark: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    }
}

func hexColor(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255
    let g = CGFloat((hex >> 8) & 0xFF) / 255
    let b = CGFloat(hex & 0xFF) / 255
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

enum VaultColor {
    // Surfaces matching Route A macOS Sequoia prototype
    static let windowBg = dynColor(light: hexColor(0xFFFFFF), dark: hexColor(0x1C1C1E))
    static let sidebarBg = dynColor(light: hexColor(0xF5F6F8), dark: hexColor(0x161618))
    static let listBg = dynColor(light: hexColor(0xFFFFFF), dark: hexColor(0x1C1C1E))
    static let detailBg = dynColor(light: hexColor(0xFFFFFF), dark: hexColor(0x1C1C1E))
    static let cardBg = dynColor(light: hexColor(0xFFFFFF), dark: hexColor(0x222225))
    static let cardBorder = dynColor(light: hexColor(0x000000, alpha: 0.08), dark: hexColor(0xFFFFFF, alpha: 0.085))
    static let stackCard0 = dynColor(light: hexColor(0xFFFFFF), dark: hexColor(0x252529))
    static let stackCard1 = dynColor(light: hexColor(0xFAFAFC), dark: hexColor(0x212125))
    static let stackCard2 = dynColor(light: hexColor(0xF3F4F7), dark: hexColor(0x1D1D21))
    static let stackCard3 = dynColor(light: hexColor(0xECEDF2), dark: hexColor(0x1A1A1E))
    static let stackParentHover = dynColor(light: hexColor(0xFAFAFC), dark: hexColor(0x2B2B30))
    static let stackChildBg = dynColor(light: hexColor(0xF8F9FB), dark: hexColor(0x232327))
    static let stackChildHover = dynColor(light: hexColor(0xF0F2F6), dark: hexColor(0x2B2B30))
    static let stackBorder = dynColor(light: hexColor(0x000000, alpha: 0.095), dark: hexColor(0xFFFFFF, alpha: 0.10))
    static let stackBorderHover = dynColor(light: hexColor(0x000000, alpha: 0.14), dark: hexColor(0xFFFFFF, alpha: 0.16))
    static let stackToggleBg = dynColor(light: hexColor(0x000000, alpha: 0.045), dark: hexColor(0xFFFFFF, alpha: 0.075))
    static let stackToggleHover = dynColor(light: hexColor(0x000000, alpha: 0.09), dark: hexColor(0xFFFFFF, alpha: 0.135))
    static let stackToggleActive = dynColor(light: hexColor(0x000000, alpha: 0.14), dark: hexColor(0xFFFFFF, alpha: 0.20))
    static let stackRailLine = dynColor(light: hexColor(0x000000, alpha: 0.10), dark: hexColor(0xFFFFFF, alpha: 0.12))
    static let divider = dynColor(light: hexColor(0x000000, alpha: 0.085), dark: hexColor(0xFFFFFF, alpha: 0.09))
    static let hairline = dynColor(light: hexColor(0x000000, alpha: 0.055), dark: hexColor(0xFFFFFF, alpha: 0.065))

    // Typography
    static let ink = dynColor(light: hexColor(0x1D1D1F), dark: hexColor(0xF5F5F7))
    static let inkSecondary = dynColor(light: hexColor(0x6E6E73), dark: hexColor(0x98989D))
    static let inkTertiary = dynColor(light: hexColor(0x8E8E93), dark: hexColor(0x6E6E73))

    // Higher contrast than tertiary text for small monochrome controls.
    static let iconInk = dynColor(light: hexColor(0x51545C), dark: hexColor(0xC5C7CE))
    static let favoriteInk = dynColor(light: hexColor(0xA45B00), dark: hexColor(0xFFB340))

    // Interaction & selection
    static let sidebarSelection = dynColor(light: hexColor(0x000000, alpha: 0.075), dark: hexColor(0xFFFFFF, alpha: 0.115))
    static let sidebarRowSelection = dynColor(light: hexColor(0x000000, alpha: 0.062), dark: hexColor(0xFFFFFF, alpha: 0.088))
    static let sidebarRowHover = dynColor(light: hexColor(0x000000, alpha: 0.036), dark: hexColor(0xFFFFFF, alpha: 0.048))
    static let hoverFill = dynColor(light: hexColor(0x000000, alpha: 0.045), dark: hexColor(0xFFFFFF, alpha: 0.065))
    static let iconHoverFill = dynColor(light: hexColor(0x000000, alpha: 0.028), dark: hexColor(0xFFFFFF, alpha: 0.04))
    static let accent = dynColor(light: hexColor(0x007AFF), dark: hexColor(0x0A84FF))
    static let accentHover = dynColor(light: hexColor(0x0055C4), dark: hexColor(0x005EC4))
    static let accentPressed = dynColor(light: hexColor(0x003E94), dark: hexColor(0x004699))
    static let accentSoft = dynColor(light: hexColor(0x007AFF, alpha: 0.12), dark: hexColor(0x0A84FF, alpha: 0.22))
    static let accentText = dynColor(light: hexColor(0x0066CC), dark: hexColor(0x4DA3FF))
    static let inputBg = dynColor(light: hexColor(0x000000, alpha: 0.048), dark: hexColor(0xFFFFFF, alpha: 0.08))
    static let lockedInputBg = dynColor(light: hexColor(0x000000, alpha: 0.082), dark: hexColor(0xFFFFFF, alpha: 0.038))
    static let pillBg = dynColor(light: hexColor(0x000000, alpha: 0.055), dark: hexColor(0xFFFFFF, alpha: 0.09))
    static let listLockBannerBg = dynColor(light: hexColor(0xF3F4F6), dark: hexColor(0x242428))
    static let listLockScrim = dynColor(light: hexColor(0xF5F6F8, alpha: 0.46), dark: hexColor(0x0B0B0D, alpha: 0.42))
    static let skeletonBase = dynColor(light: hexColor(0x000000, alpha: 0.068), dark: hexColor(0xFFFFFF, alpha: 0.082))
    static let skeletonHighlight = dynColor(light: hexColor(0x000000, alpha: 0.135), dark: hexColor(0xFFFFFF, alpha: 0.165))

    // Semantic status
    static let warnBg = dynColor(light: hexColor(0xFF9500, alpha: 0.13), dark: hexColor(0xFF9F0A, alpha: 0.19))
    static let warnInk = dynColor(light: hexColor(0xB25000), dark: hexColor(0xFFB340))
    static let dangerBg = dynColor(light: hexColor(0xFF3B30, alpha: 0.12), dark: hexColor(0xFF453A, alpha: 0.20))
    static let dangerInk = dynColor(light: hexColor(0xD70015), dark: hexColor(0xFF6961))
    static let successBg = dynColor(light: hexColor(0x34C759, alpha: 0.14), dark: hexColor(0x30D158, alpha: 0.19))
    static let successInk = dynColor(light: hexColor(0x1E7E34), dark: hexColor(0x5CE07E))
    static let starGold = dynColor(light: hexColor(0xFF9500), dark: hexColor(0xFFB340))
    static let greenDot = hexColor(0x34C759)

    // SwiftUI bridges
    static var swDetailBg: Color { Color(nsColor: detailBg) }
    static var swCardBg: Color { Color(nsColor: cardBg) }
    static var swCardBorder: Color { Color(nsColor: cardBorder) }
    static var swDivider: Color { Color(nsColor: divider) }
    static var swHairline: Color { Color(nsColor: hairline) }
    static var swInk: Color { Color(nsColor: ink) }
    static var swInkSecondary: Color { Color(nsColor: inkSecondary) }
    static var swInkTertiary: Color { Color(nsColor: inkTertiary) }
    static var swAccent: Color { Color(nsColor: accent) }
    static var swAccentSoft: Color { Color(nsColor: accentSoft) }
    static var swAccentText: Color { Color(nsColor: accentText) }
    static var swInputBg: Color { Color(nsColor: inputBg) }
    static var swLockedInputBg: Color { Color(nsColor: lockedInputBg) }
    static var swPillBg: Color { Color(nsColor: pillBg) }
    static var swSkeletonBase: Color { Color(nsColor: skeletonBase) }
    static var swSkeletonHighlight: Color { Color(nsColor: skeletonHighlight) }
    static var swHover: Color { Color(nsColor: hoverFill) }
    static var swIconHover: Color { Color(nsColor: iconHoverFill) }
    static var swWarnBg: Color { Color(nsColor: warnBg) }
    static var swWarnInk: Color { Color(nsColor: warnInk) }
    static var swDangerBg: Color { Color(nsColor: dangerBg) }
    static var swDangerInk: Color { Color(nsColor: dangerInk) }
    static var swSuccessBg: Color { Color(nsColor: successBg) }
    static var swSuccessInk: Color { Color(nsColor: successInk) }
    static var swIconInk: Color { Color(nsColor: iconInk) }
    static var swFavoriteInk: Color { Color(nsColor: favoriteInk) }
}

extension ItemCategory {
    private static let semanticColorTable: [ItemCategory: NSColor] = [
        .phone: dynColor(light: hexColor(0x28A745), dark: hexColor(0x30D158)),
        .email: dynColor(light: hexColor(0xE03131), dark: hexColor(0xFF6961)),
        .identity: dynColor(light: hexColor(0x5856D6), dark: hexColor(0x7D7AFF)),
        .login: dynColor(light: hexColor(0x007AFF), dark: hexColor(0x0A84FF)),
        .subscription: dynColor(light: hexColor(0x0D9471), dark: hexColor(0x19C396)),
        .social: dynColor(light: hexColor(0x9C36B5), dark: hexColor(0xBF5AF2)),
        .wifi: dynColor(light: hexColor(0x0A84FF), dark: hexColor(0x409CFF)),
        .card: dynColor(light: hexColor(0x1C9EB8), dark: hexColor(0x40C8E0)),
        .license: dynColor(light: hexColor(0xD6336C), dark: hexColor(0xFF4D79)),
        .note: dynColor(light: hexColor(0xD97706), dark: hexColor(0xFFB340)),
        .password: dynColor(light: hexColor(0x565860), dark: hexColor(0xAEAEB6))
    ]

    private static let monogramBgColorTable: [ItemCategory: NSColor] = Dictionary(
        uniqueKeysWithValues: semanticColorTable.map { category, color in
            (category, dynColor(light: color.withAlphaComponent(0.14), dark: color.withAlphaComponent(0.22)))
        }
    )

    var semanticNSColor: NSColor { Self.semanticColorTable[self] ?? VaultColor.accent }
    var monogramBgNSColor: NSColor { Self.monogramBgColorTable[self] ?? VaultColor.accentSoft }

    var semanticColor: Color { Color(nsColor: semanticNSColor) }
    var monogramBgColor: Color { Color(nsColor: monogramBgNSColor) }
}

extension CardCategory {
    var iconNSColor: NSColor {
        switch self {
        case .all: VaultColor.accent
        case .favorites: VaultColor.starGold
        case .template(let category): category.semanticNSColor
        case .tag: VaultColor.inkTertiary
        }
    }
}

extension TagColor {
    /// Adaptive macOS Finder native tag colors backed by AppKit system semantic colors.
    var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .gray: .systemGray
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    static func dotStrokeNSColor(isDark: Bool) -> NSColor {
        isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.14)
    }

    static let dotStrokeColor = Color(nsColor: dynColor(
        light: NSColor.black.withAlphaComponent(0.14),
        dark: NSColor.white.withAlphaComponent(0.22)
    ))
}

/// Crisp macOS Finder-style single tag color circle for AppKit sidebar, popover, and list header.
final class TagColorDotView: NSView {
    private var tagColor: TagColor
    private let diameter: CGFloat

    init(color: TagColor, diameter: CGFloat = 10) {
        self.tagColor = color
        self.diameter = diameter
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = diameter / 2
        layer?.borderWidth = 0.5
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: diameter, height: diameter)
    }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setColor(_ color: TagColor) {
        guard tagColor != color else { return }
        tagColor = color
        needsDisplay = true
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = tagColor.nsColor.cgColor
            layer?.borderColor = TagColor.dotStrokeNSColor(isDark: isDark).cgColor
        }
    }
}

/// Finder-style overlapping tag color dots (1-3 circles) for card list rows and collapsed sidebar rail.
final class TagColorDotsClusterView: NSView {
    private var colors: [TagColor] = []
    private var ringColor: NSColor?
    private var selectedProgress: CGFloat = 0
    private let dotDiameter: CGFloat
    private let step: CGFloat
    private let ringWidth: CGFloat

    init(dotDiameter: CGFloat = 8, step: CGFloat = 5.5, ringWidth: CGFloat = 1.25) {
        self.dotDiameter = dotDiameter
        self.step = step
        self.ringWidth = ringWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var intrinsicContentSize: NSSize {
        guard !colors.isEmpty else { return NSSize(width: 0, height: dotDiameter + ringWidth * 2) }
        let width = dotDiameter + CGFloat(colors.count - 1) * step + ringWidth * 2
        return NSSize(width: ceil(width), height: ceil(dotDiameter + ringWidth * 2))
    }

    func configure(colors: [TagColor]) {
        guard self.colors != colors else { return }
        let countChanged = self.colors.count != colors.count
        self.colors = colors
        isHidden = colors.isEmpty
        if countChanged {
            invalidateIntrinsicContentSize()
        }
        needsDisplay = true
    }

    func updateAppearance(ringColor: NSColor?, selectedProgress: CGFloat = 0) {
        self.ringColor = ringColor
        self.selectedProgress = selectedProgress
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !colors.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let totalWidth = dotDiameter + CGFloat(colors.count - 1) * step
            let originX = (bounds.width - totalWidth) * 0.5
            let originY = (bounds.height - dotDiameter) * 0.5
            let t = min(1, max(0, selectedProgress))
            let strokeAlpha: CGFloat = (1 - t * 0.65)
            let innerStroke = TagColor.dotStrokeNSColor(isDark: isDark)
                .withAlphaComponent((isDark ? 0.22 : 0.14) * strokeAlpha)

            for (index, tagColor) in colors.enumerated() {
                let dotRect = NSRect(
                    x: originX + CGFloat(index) * step,
                    y: originY,
                    width: dotDiameter,
                    height: dotDiameter
                )

                if t > 0.001 {
                    let haloRect = dotRect.insetBy(dx: -ringWidth * 0.72, dy: -ringWidth * 0.72)
                    let baseRing = (ringColor ?? .clear).usingColorSpace(.sRGB) ?? NSColor.clear
                    let whiteRing = NSColor.white.withAlphaComponent(0.92).usingColorSpace(.sRGB)!
                    let blendedHalo = NSColor(
                        srgbRed: baseRing.redComponent * (1 - t) + whiteRing.redComponent * t,
                        green: baseRing.greenComponent * (1 - t) + whiteRing.greenComponent * t,
                        blue: baseRing.blueComponent * (1 - t) + whiteRing.blueComponent * t,
                        alpha: baseRing.alphaComponent * (1 - t) + whiteRing.alphaComponent * t
                    )
                    ctx.setFillColor(blendedHalo.cgColor)
                    ctx.fillEllipse(in: haloRect)
                } else if let ringColor, colors.count > 1 {
                    let cutoutRect = dotRect.insetBy(dx: -ringWidth, dy: -ringWidth)
                    ctx.setFillColor(ringColor.cgColor)
                    ctx.fillEllipse(in: cutoutRect)
                }

                ctx.setFillColor(tagColor.nsColor.cgColor)
                ctx.fillEllipse(in: dotRect)

                if strokeAlpha > 0.01 {
                    ctx.setStrokeColor(innerStroke.cgColor)
                    ctx.setLineWidth(0.65)
                    ctx.strokeEllipse(in: dotRect.insetBy(dx: 0.35, dy: 0.35))
                }
            }
        }
    }
}

/// Crisp macOS Finder-style color tag dot for SwiftUI detail pills and editor pickers.
struct TagColorDot: View {
    let tagColor: TagColor
    var size: CGFloat = 8

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            context.fill(Path(ellipseIn: rect), with: .color(tagColor.color))
            context.stroke(
                Path(ellipseIn: rect.insetBy(dx: 0.25, dy: 0.25)),
                with: .color(TagColor.dotStrokeColor),
                lineWidth: 0.5
            )
        }
        .id(colorScheme)
        .frame(width: size, height: size)
    }
}

/// Lightweight 0.5pt hairline divider view
final class HairlineView: NSView {
    private let color: NSColor

    init(color: NSColor = VaultColor.divider) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = color.cgColor
        }
    }
}

/// Flat hoverable rounded AppKit button without ugly focus rings or stale legacy bezel styling
final class FlatActionButton: NSControl {
    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private var tracking: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    override var toolTip: String? {
        didSet { setAccessibilityLabel(toolTip) }
    }

    var onClick: (() -> Void)?
    var fillColor: NSColor = .clear { didSet { needsDisplay = true } }
    var hoverColor: NSColor? { didSet { needsDisplay = true } }
    var pressedColor: NSColor? { didSet { needsDisplay = true } }
    var foregroundColor: NSColor = VaultColor.inkSecondary { didSet { applyColors() } }
    var cornerRadius: CGFloat = 6 { didSet { layer?.cornerRadius = cornerRadius } }
    var isHoverLocked = false {
        didSet {
            if isHoverLocked { clearHoverState() }
        }
    }

    override var isEnabled: Bool {
        didSet {
            if !isEnabled {
                isHovered = false
                isPressed = false
            }
            needsDisplay = true
        }
    }

    init(symbol: KubaiLineIcon? = nil, title: String? = nil, symbolSize: CGFloat = 16, font: NSFont = .systemFont(ofSize: 12.5, weight: .medium)) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        focusRingType = .none

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        if let symbol {
            iconView.image = symbol.image(size: symbolSize)
            iconView.imageScaling = .scaleProportionallyDown
            stack.addArrangedSubview(iconView)
        }

        if let title {
            titleField.stringValue = title
            titleField.font = font
            titleField.lineBreakMode = .byTruncatingTail
            stack.addArrangedSubview(titleField)
        }

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: title == nil ? 6 : 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: title == nil ? -6 : -9)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(symbol: KubaiLineIcon? = nil, symbolSize: CGFloat = 16, title: String? = nil) {
        if let symbol {
            iconView.image = symbol.image(size: symbolSize)
        }
        if let title {
            titleField.stringValue = title
            if toolTip == nil { setAccessibilityLabel(title) }
        }
        applyColors()
    }

    private func applyColors() {
        iconView.contentTintColor = foregroundColor == VaultColor.inkSecondary ? VaultColor.iconInk : foregroundColor
        titleField.textColor = foregroundColor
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
        guard isEnabled, !isHoverLocked else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if isEnabled, inside {
            onClick?()
            // Popup menus swallow mouseExited, so resync hover state once onClick returns.
            syncHoverWithPointer()
        }
    }

    private func syncHoverWithPointer() {
        guard let window else { return }
        let over = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        if isHovered != over {
            isHovered = over
            needsDisplay = true
        }
    }

    func clearHoverState() {
        if isHovered || isPressed {
            isHovered = false
            isPressed = false
            needsDisplay = true
        }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let activePressed = isEnabled && isPressed
        let activeHovered = isEnabled && isHovered
        let resolvedBg: NSColor
        if activePressed {
            resolvedBg = pressedColor ?? (fillColor == .clear ? VaultColor.hoverFill : fillColor)
        } else if activeHovered {
            resolvedBg = hoverColor ?? (fillColor == .clear ? VaultColor.iconHoverFill : fillColor)
        } else {
            resolvedBg = fillColor
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = resolvedBg.cgColor
        }
        if !isEnabled {
            layer?.opacity = 0.45
        } else {
            layer?.opacity = (activePressed && pressedColor == nil && fillColor != .clear) ? 0.72 : 1
        }
        applyColors()
    }
}

/// Full-window 26% dark scrim pinned to a host window's contentView behind Settings and modal prompt sheets.
@MainActor
final class ModalBackdropView: NSView {
    nonisolated static let standardAlpha: CGFloat = 0.26

    private let backdropAlpha: CGFloat
    private var isDismissing = false
    var onBackdropClick: (() -> Void)?

    init(alpha: CGFloat = ModalBackdropView.standardAlpha) {
        self.backdropAlpha = alpha
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func pin(_ scrim: NSView, in contentView: NSView) {
        contentView.addSubview(scrim, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            scrim.topAnchor.constraint(equalTo: contentView.topAnchor),
            scrim.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            scrim.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }

    @discardableResult
    static func attach(
        to contentView: NSView,
        alpha: CGFloat = standardAlpha,
        onClick: (() -> Void)? = nil
    ) -> ModalBackdropView {
        let scrim = ModalBackdropView(alpha: alpha)
        scrim.onBackdropClick = onClick
        pin(scrim, in: contentView)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            scrim.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                scrim.animator().alphaValue = 1
            }
        }
        return scrim
    }

    func dismiss(animated: Bool) {
        guard !isDismissing else { return }
        isDismissing = true
        onBackdropClick = nil
        if animated, superview != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                self.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.removeFromSuperview()
                }
            })
        } else {
            removeFromSuperview()
        }
    }

    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.black.withAlphaComponent(backdropAlpha).cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isDismissing else { return nil }
        return frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        onBackdropClick?()
    }

    override func mouseUp(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}

    override func rightMouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        onBackdropClick?()
    }

    override func rightMouseUp(with event: NSEvent) {}
    override func rightMouseDragged(with event: NSEvent) {}

    override func otherMouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        onBackdropClick?()
    }

    override func otherMouseUp(with event: NSEvent) {}
    override func otherMouseDragged(with event: NSEvent) {}

    override func scrollWheel(with event: NSEvent) {}
}

/// Light and dark renders of AppIcon.icon from script/render_in_app_icon.sh.
struct UnderpleatAppIconTile: View {
    let size: CGFloat
    var elevated: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(decorative: "UnderpleatAppIcon")
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(
                color: .black.opacity(elevated ? (colorScheme == .dark ? 0.42 : 0.10) : (colorScheme == .dark ? 0.28 : 0.06)),
                radius: elevated ? 16 : 8,
                y: elevated ? 8 : 3
            )
    }
}

enum UnderpleatBrandIcon {
    static func statusBarImage() -> NSImage? {
        guard let base = NSImage(named: "UnderpleatFox") else { return nil }
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            // Underpleat-Fox.svg occupies ~68% of its 1024x1024 artboard; expand to 23pt so the silhouette sits at ~15.7pt in the menu bar.
            base.draw(in: NSRect(x: -2.5, y: -2.15, width: 23, height: 23))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = L10n.text("app.name")
        return image
    }
}
