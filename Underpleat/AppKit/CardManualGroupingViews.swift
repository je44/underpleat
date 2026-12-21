import AppKit
import QuartzCore

// MARK: - Centered CALayer Transform Helper (Zero Layout-Frame Mutation)

/// Produces a symmetric scale + translation around `bounds`'s center without changing `layer.anchorPoint`,
/// guaranteeing that vertical slot geometry and sibling spacing never shift (`Δspacing == 0.0pt`).
func centeredLayerTransform(
    bounds: CGRect,
    scale: CGFloat = 1,
    translateX: CGFloat = 0,
    translateY: CGFloat = 0
) -> CATransform3D {
    let cx = bounds.midX
    let cy = bounds.midY
    var t = CATransform3DIdentity
    t = CATransform3DTranslate(t, translateX + cx, translateY + cy, 0)
    if abs(scale - 1) > 0.0001 {
        t = CATransform3DScale(t, scale, scale, 1)
    }
    t = CATransform3DTranslate(t, -cx, -cy, 0)
    return t
}

enum CardDragHighlightState: Equatable {
    case normal
    case targetLocked
    case targetRejected
    case dissolvePreview
    case flipElevated
}

/// The selected appearance yields to the hold indicator, then reverses from its current value on release.
struct CardPressSelectionTransition {
    private(set) var exitProgress: CGFloat = 0
    private var exitStart: CGFloat = 0
    private var returnStart: CGFloat?
    private var returnElapsed: CGFloat = 0
    var isReturning: Bool { returnStart != nil }

    mutating func begin() {
        exitStart = exitProgress
        returnStart = nil
    }

    mutating func update(progress: CGFloat) {
        exitProgress = exitStart + (1 - exitStart) * CardStackMath.smoothstep(CardStackMath.clamp(progress, 0, 1))
    }

    mutating func restore(animated: Bool) {
        if animated && exitProgress > 0 {
            returnStart = exitProgress
            returnElapsed = 0
        } else {
            self = Self()
        }
    }

    mutating func step(dt: CGFloat) -> Bool {
        guard let returnStart else { return false }
        returnElapsed += dt
        let progress = min(1, returnElapsed / CardManualDragMetrics.returnFocusDuration)
        exitProgress = returnStart * (1 - CardStackMath.smoothstep(progress))
        if progress >= 1 { self = Self() }
        return isReturning
    }
}

func blendedCardColor(_ a: NSColor, _ b: NSColor, t: CGFloat) -> NSColor {
    let t = min(1, max(0, t))
    guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return t < 0.5 ? a : b }
    return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                   green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                   blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t,
                   alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * t)
}

// MARK: - Manual Drag & Shared-Element FLIP Physics State Types

struct FlipTranslationSpring {
    var x: CGFloat
    var vx: CGFloat
    var y: CGFloat
    var vy: CGFloat
    var elevate: Bool
}

struct ChildFlipSpring {
    var x: CGFloat
    var vx: CGFloat
    var y: CGFloat
    var vy: CGFloat
    var scale: CGFloat
    var vScale: CGFloat
    let anchorID: UUID
    let elevate: Bool
}

struct SectionFlipSpring {
    var y: CGFloat
    var vy: CGFloat
}

struct TargetScaleSpring {
    var scale: CGFloat = 1
    var vScale: CGFloat = 0
    var shakeX: CGFloat = 0
    var vShakeX: CGFloat = 0
}

struct SharedCardSnapshot {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat
    let vx: CGFloat
    let vy: CGFloat
    let wasStack: Bool
}

struct SharedSectionGhost {
    let frame: NSRect
    let title: String?
    let countText: String?
    let isDivider: Bool
}

struct SharedTransitionSnapshot {
    let cards: [UUID: SharedCardSnapshot]
    let hadSections: Bool
    let sectionGhosts: [SharedSectionGhost]
    let mergedChildID: UUID?
    let mergedFromX: CGFloat
    let mergedFromY: CGFloat
    let mergedFromScale: CGFloat
    let mergedVx: CGFloat
    let mergedVy: CGFloat
    let dockCushionAnchorID: UUID?
    let elevateCardIDs: Set<UUID>
}

enum ManualDragPhase: Equatable {
    case idle
    case pressing
    case dragging
    case settling
}

enum ManualDragKind: Equatable {
    case standalone
    case child(anchorID: UUID, childIndex: Int)
}

struct ManualDragSession {
    var phase: ManualDragPhase = .idle
    var kind: ManualDragKind = .standalone
    var card: Card?
    var downWindowPoint: NSPoint = .zero
    var lastWindowPoint: NSPoint = .zero
    var grabOffsetY: CGFloat = 28
    var pressStartTime: CFTimeInterval = 0
    var holdProgress: CGFloat = 0
    var originX: CGFloat = 0
    var originTop: CGFloat = 0
    var originHeight: CGFloat = CardStackMetrics.singleRowHeight

    // Floating card springs (independent X, Y, Scale for velocity continuity)
    var x: CGFloat = 0
    var vx: CGFloat = 0
    var y: CGFloat = 0
    var vy: CGFloat = 0
    var scale: CGFloat = 1
    var vScale: CGFloat = 0

    // Rolling 90ms velocity history in document coordinates (positive Y = downward)
    var samples: [(x: CGFloat, y: CGFloat, t: CFTimeInterval)] = []
    var pointerVx: CGFloat = 0
    var pointerVy: CGFloat = 0

    // Hover intent & magnetic snap state
    var candidateSlotID: UUID?
    var hoverDwellSec: CFTimeInterval = 0
    var lockedTargetSlotID: UUID?
    var lockedTargetValid: Bool = false
    var lockedTargetTaper: CGFloat = 0

    // Child detach state
    var detachArmed: Bool = false
    var detachDwellSec: CFTimeInterval = 0
    var detachZoneTop: CGFloat = 0

    // Cancel / return-home settle target
    var settleTargetX: CGFloat = 0
    var settleTargetY: CGFloat = 0
    var settleTargetScale: CGFloat = 1
    var returnFocusProgress: CGFloat = 0
}

// MARK: - Reusable Perimeter Charge Border Layer

@MainActor
final class CardChargeBorderLayer: CAShapeLayer {
    private var lastBounds: CGRect = .zero
    private var cornerRadiusValue: CGFloat
    private var progressVelocity: CGFloat = 0
    private var dismissalStart: (progress: CGFloat, velocity: CGFloat, opacity: Float)?
    private var dismissalElapsed: CGFloat = 0
    private static let dismissalDuration: CGFloat = 0.12

    init(cornerRadius: CGFloat) {
        self.cornerRadiusValue = cornerRadius
        super.init()
        fillColor = nil
        lineWidth = 1
        lineCap = .round
        strokeStart = 0
        strokeEnd = 0
        opacity = 0
        zPosition = 20
    }

    override init(layer: Any) {
        self.cornerRadiusValue = 8.5
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Integrate a smooth velocity ramp at each end, with constant speed in the middle.
    /// Position, velocity and acceleration meet continuously; there is no spring or overshoot.
    private static func chargeMotion(at progress: CGFloat) -> (progress: CGFloat, velocity: CGFloat) {
        let t = CardStackMath.clamp(progress, 0, 1)
        let ramp: CGFloat = 0.12
        let cruiseVelocity = 1 / (1 - ramp)
        if t < ramp || t > 1 - ramp {
            let u = min(t, 1 - t) / ramp
            let distance = ramp * cruiseVelocity * (u * u * u - 0.5 * u * u * u * u)
            return (t < ramp ? distance : 1 - distance, cruiseVelocity * CardStackMath.smoothstep(u))
        }
        return ((t - ramp / 2) * cruiseVelocity, cruiseVelocity)
    }

    func update(progress: CGFloat, in bounds: CGRect, strokeColor color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if bounds != lastBounds, bounds.width > 4, bounds.height > 4 {
            lastBounds = bounds
            frame = bounds
            path = CGPath(
                roundedRect: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
                cornerWidth: cornerRadiusValue,
                cornerHeight: cornerRadiusValue,
                transform: nil
            )
        }
        strokeColor = color
        dismissalStart = nil
        let motion = Self.chargeMotion(at: progress)
        progressVelocity = motion.velocity / CGFloat(CardManualDragMetrics.holdDuration - CardManualDragMetrics.holdSilentGrace)
        strokeEnd = motion.progress
        // Keep even the first short segment legible; fading with progress hid the start of the charge.
        opacity = progress > 0 ? 1 : 0
        CATransaction.commit()
    }

    func dismiss(animated: Bool) {
        guard animated, opacity > 0 else {
            reset()
            return
        }
        guard dismissalStart == nil else { return }
        dismissalStart = (strokeEnd, progressVelocity, opacity)
        dismissalElapsed = 0
    }

    func stepDismissal(dt: CGFloat) -> Bool {
        guard let start = dismissalStart else { return false }
        dismissalElapsed += dt
        guard dismissalElapsed < Self.dismissalDuration else {
            reset()
            return false
        }
        // Continue at the current velocity, then brake to rest while fading. Shorten the
        // braking interval near completion so the tip never runs past the end of the path.
        let brakeDuration = start.velocity > 0
            ? min(Self.dismissalDuration, 2 * (1 - start.progress) / start.velocity) : 0
        let travelTime = min(dismissalElapsed, brakeDuration)
        let travel = brakeDuration > 0
            ? start.velocity * travelTime * (1 - travelTime / (2 * brakeDuration)) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strokeEnd = min(1, start.progress + travel)
        opacity = start.opacity * Float(1 - CardStackMath.smoothstep(dismissalElapsed / Self.dismissalDuration))
        CATransaction.commit()
        return true
    }

    func reset() {
        dismissalStart = nil
        progressVelocity = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strokeEnd = 0
        opacity = 0
        CATransaction.commit()
    }
}

// MARK: - Dashed Recessed Placeholder Slot (Preserves Exact Vertical Spacing)

@MainActor
final class ManualPlaceholderSlotView: NSView {
    private let borderLayer = CAShapeLayer()
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.zPosition = 1

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1
        borderLayer.lineDashPattern = [4, 3]
        layer?.addSublayer(borderLayer)

        label.font = .systemFont(ofSize: 11, weight: .regular)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(text: String) {
        label.stringValue = text
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.frame = bounds
        borderLayer.path = CGPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: 9,
            cornerHeight: 9,
            transform: nil
        )
        CATransaction.commit()
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.03 : 0.025).cgColor
            borderLayer.strokeColor = NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.16 : 0.12).cgColor
            label.textColor = VaultColor.inkTertiary
        }
    }
}

// MARK: - Floating Dragged Card View

@MainActor
final class ManualFloatingCardView: NSView {
    private static let standaloneStarImage = KubaiLineIcon.star.image(size: 13)
    private static let childStarImage = KubaiLineIcon.star.image(size: 12)

    private let iconBadge = CardIconBadgeView(cornerRadius: 8.5)
    private let titleLabel = NSTextField(labelWithString: "")
    private let starView = NSImageView()
    private let tagDotsView = TagColorDotsClusterView(dotDiameter: 7.5, step: 5, ringWidth: 1.15)
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let statusPill = NSView()
    private let statusLabel = NSTextField(labelWithString: "")

    private var iconLeadingConstraint: NSLayoutConstraint!
    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    private var textTrailingToEdgeConstraint: NSLayoutConstraint!
    private var textTrailingToStatusConstraint: NSLayoutConstraint!
    private var currentStatusText: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = false
        layer?.zPosition = 60

        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        starView.image = Self.standaloneStarImage
        starView.translatesAutoresizingMaskIntoConstraints = false
        starView.setContentHuggingPriority(.required, for: .horizontal)
        starView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = NSStackView(views: [titleLabel, starView, tagDotsView])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 4
        titleRow.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [titleRow, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        statusPill.wantsLayer = true
        statusPill.layer?.cornerRadius = 5.5
        statusPill.layer?.cornerCurve = .continuous
        statusPill.translatesAutoresizingMaskIntoConstraints = false
        statusPill.setContentHuggingPriority(.required, for: .horizontal)
        statusPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusPill.isHidden = true
        statusLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        statusLabel.textColor = .white
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusPill.addSubview(statusLabel)

        addSubview(iconBadge)
        addSubview(textStack)
        addSubview(statusPill)

        iconLeadingConstraint = iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        iconWidthConstraint = iconBadge.widthAnchor.constraint(equalToConstant: 34)
        iconHeightConstraint = iconBadge.heightAnchor.constraint(equalToConstant: 34)
        textTrailingToEdgeConstraint = textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        textTrailingToStatusConstraint = textStack.trailingAnchor.constraint(lessThanOrEqualTo: statusPill.leadingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            iconLeadingConstraint,
            iconBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,

            textStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 10),
            textTrailingToEdgeConstraint,
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            statusPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            statusPill.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.topAnchor.constraint(equalTo: statusPill.topAnchor, constant: 2.5),
            statusLabel.bottomAnchor.constraint(equalTo: statusPill.bottomAnchor, constant: -2.5),
            statusLabel.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 7),
            statusLabel.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -7)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(card: Card, subtitle: String?, isChild: Bool, tagColors: [TagColor] = []) {
        let iconSize: CGFloat = isChild ? 30 : 34
        iconLeadingConstraint.constant = isChild ? 11 : 12
        iconWidthConstraint.constant = iconSize
        iconHeightConstraint.constant = iconSize
        iconBadge.setCornerRadius(isChild ? 7.5 : 8.5)
        iconBadge.configure(for: card, isActiveAccent: false)

        titleLabel.stringValue = card.title.isEmpty ? L10n.text("list.untitled") : card.title
        starView.image = isChild ? Self.childStarImage : Self.standaloneStarImage
        starView.isHidden = !card.favorite
        tagDotsView.configure(colors: tagColors)

        let sub = subtitle ?? ""
        subtitleLabel.stringValue = sub
        subtitleLabel.isHidden = sub.isEmpty
        setStatusBadge(nil)
        applyColors()
        needsDisplay = true
    }

    func setStatusBadge(_ text: String?) {
        let normalized = (text?.isEmpty == false) ? text : nil
        guard currentStatusText != normalized else { return }
        currentStatusText = normalized
        if let normalized {
            statusLabel.stringValue = normalized
            statusPill.isHidden = false
            textTrailingToEdgeConstraint.isActive = false
            textTrailingToStatusConstraint.isActive = true
        } else {
            statusPill.isHidden = true
            textTrailingToStatusConstraint.isActive = false
            textTrailingToEdgeConstraint.isActive = true
        }
        layoutSubtreeIfNeeded()
    }

    override func updateLayer() {
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = VaultColor.stackCard0.cgColor
            layer?.borderColor = VaultColor.accent.cgColor
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = isDark ? 0.56 : 0.18
            layer?.shadowRadius = isDark ? 16 : 12
            layer?.shadowOffset = CGSize(width: 0, height: -6)

            titleLabel.textColor = VaultColor.ink
            subtitleLabel.textColor = VaultColor.inkSecondary
            starView.contentTintColor = VaultColor.favoriteInk
            tagDotsView.updateAppearance(ringColor: VaultColor.stackCard0, selectedProgress: 0)
            statusPill.layer?.backgroundColor = VaultColor.accent.cgColor
        }
    }
}

// MARK: - Child Detach Drop Zone Overlay

@MainActor
final class ManualDetachDropZoneView: NSView {
    private let borderLayer = CAShapeLayer()
    private let label = NSTextField(labelWithString: "")
    private var isArmed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.zPosition = 18

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.5
        borderLayer.lineDashPattern = [5, 4]
        layer?.addSublayer(borderLayer)

        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(text: String, armed: Bool) {
        label.stringValue = text
        setArmed(armed)
    }

    func setArmed(_ armed: Bool) {
        guard isArmed != armed else { return }
        isArmed = armed
        borderLayer.lineDashPattern = armed ? nil : [5, 4]
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.frame = bounds
        borderLayer.path = CGPath(
            roundedRect: bounds.insetBy(dx: 1, dy: 1),
            cornerWidth: 10,
            cornerHeight: 10,
            transform: nil
        )
        CATransaction.commit()
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bgAlpha: CGFloat = isArmed ? (isDark ? 0.28 : 0.18) : (isDark ? 0.16 : 0.11)
            layer?.backgroundColor = VaultColor.accent.withAlphaComponent(bgAlpha).cgColor
            borderLayer.strokeColor = VaultColor.accent.withAlphaComponent(isArmed ? 1.0 : 0.45).cgColor
            label.textColor = VaultColor.accentText
        }
    }
}

// MARK: - Floating Bottom Drag Hint Toast (Zero Layout Shift)

@MainActor
final class ManualDragToastView: NSView {
    private let messageLabel = NSTextField(labelWithString: "")
    private var isDangerTone = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8.5
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        messageLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        messageLabel.textColor = .white
        messageLabel.alignment = .center
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(messageLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            messageLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 11),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -11)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(message: String, danger: Bool = false) {
        messageLabel.stringValue = message
        isDangerTone = danger
        needsDisplay = true
        isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            animator().alphaValue = 1
        }
    }

    func hide() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                if self?.alphaValue ?? 0 <= 0.01 {
                    self?.isHidden = true
                }
            }
        })
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (isDangerTone ? VaultColor.dangerInk : VaultColor.accent).cgColor
        }
    }
}

// MARK: - Inline Mini Pill Button for Expanded Manual Stack Children

@MainActor
final class MiniCardPillButton: NSControl {
    var onClick: (() -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var tracking: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var parentBlueProgress: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 4.5
        layer?.cornerCurve = .continuous
        focusRingType = .none
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5.5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5.5)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, activeBlue: Bool, selectionProgress: CGFloat = 1) {
        let titleChanged = label.stringValue != title
        if titleChanged {
            label.stringValue = title
        }
        let progress = activeBlue ? selectionProgress : 0
        guard titleChanged || parentBlueProgress != progress else { return }
        parentBlueProgress = progress
        needsDisplay = true
        updateAppearance()
    }

    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateLayer() {
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha: CGFloat = isPressed ? 0.36 : (isHovered ? 0.28 : 0.20)
            let bg: NSColor = isPressed ? VaultColor.stackToggleActive
                : (isHovered ? VaultColor.stackToggleHover : VaultColor.pillBg)
            layer?.backgroundColor = blendedCardColor(bg, NSColor.white.withAlphaComponent(alpha), t: parentBlueProgress).cgColor
            label.textColor = blendedCardColor(isHovered ? VaultColor.ink : VaultColor.inkSecondary, .white, t: parentBlueProgress)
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
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if inside {
            onClick?()
        }
    }
}
