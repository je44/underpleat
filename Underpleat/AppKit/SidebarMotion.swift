import AppKit
import QuartzCore

/// Exact analytical critically-damped spring (`zeta = 1.0`) for interruptible 1D transitions.
/// Re-targeting mid-flight preserves both current position and live velocity with zero discontinuity.
struct SidebarSpringState: Equatable {
    var value: CGFloat
    var velocity: CGFloat = 0
    var target: CGFloat
    var response: TimeInterval

    private static let positionEpsilon: CGFloat = 0.001
    private static let velocityEpsilon: CGFloat = 0.01

    init(initial: CGFloat, response: TimeInterval = SidebarProgressiveMath.springResponse) {
        let clamped = Self.clamp01(initial)
        self.value = clamped
        self.target = clamped
        self.response = max(0.05, response)
    }

    var isSettled: Bool {
        abs(value - target) <= Self.positionEpsilon && abs(velocity) <= Self.velocityEpsilon
    }

    mutating func retarget(_ newTarget: CGFloat) {
        target = Self.clamp01(newTarget)
    }

    mutating func snap(to newTarget: CGFloat) {
        let clamped = Self.clamp01(newTarget)
        value = clamped
        target = clamped
        velocity = 0
    }

    /// Advances the spring by `dt` seconds using the closed-form critically-damped solution.
    @discardableResult
    mutating func step(dt: TimeInterval) -> Bool {
        guard dt > 0 else { return !isSettled }
        let omega = CGFloat(2.0 * Double.pi / max(0.05, response))
        let t = CGFloat(dt)
        let displacement = value - target
        let decay = exp(-omega * t)
        let c2 = velocity + omega * displacement

        var nextValue = target + (displacement + c2 * t) * decay
        var nextVelocity = (velocity - omega * c2 * t) * decay

        // Keep layout progress strictly within [0, 1] if interrupted near a boundary with residual velocity.
        if nextValue < 0 {
            nextValue = 0
            if nextVelocity < 0 { nextVelocity = 0 }
        } else if nextValue > 1 {
            nextValue = 1
            if nextVelocity > 0 { nextVelocity = 0 }
        }

        value = nextValue
        velocity = nextVelocity

        if isSettled {
            value = target
            velocity = 0
            return false
        }
        return true
    }

    private static func clamp01(_ x: CGFloat) -> CGFloat {
        min(1, max(0, x))
    }
}

/// Pure, frame-deterministic curves for unified window-space progressive rendering and sidebar motion.
enum SidebarProgressiveMath {
    /// Critically-damped response in Apple's fluid range: instant launch, silky progressive tail, easy to interrupt.
    static let springResponse: TimeInterval = 0.42
    static let restThreshold: CGFloat = 0.0005
    static let maxFeatherRadius: CGFloat = 160
    static let bandSampleCount = 17

    struct BackdropStop: Equatable {
        /// Normalized horizontal position in `[0, 1]` across the full window width.
        let location: CGFloat
        /// Weight of `sidebarBg` (`1` = pure `sidebarBg`, `0` = pure `listBg`).
        let sidebarWeight: CGFloat
    }

    static func clamp01(_ x: CGFloat) -> CGFloat {
        min(1, max(0, x))
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    static func smoothstep(_ x: CGFloat) -> CGFloat {
        let t = clamp01(x)
        return t * t * (3 - 2 * t)
    }

    /// C²-continuous quintic smootherstep (zero 1st and 2nd derivatives at endpoints -> eliminates Mach bands).
    static func smootherstep(_ x: CGFloat) -> CGFloat {
        let t = clamp01(x)
        return t * t * t * (t * (6 * t - 15) + 10)
    }

    /// Sidebar text dissolves ahead of the collapsing edge (0 -> 0.68) and blooms back smoothly on expand.
    static func textAlpha(for progress: CGFloat) -> CGFloat {
        1 - smootherstep(progress / 0.68)
    }

    /// Group divider emerges only after group header labels have mostly dissolved.
    static func dividerAlpha(for progress: CGFloat) -> CGFloat {
        smootherstep((progress - 0.35) / 0.65)
    }

    /// Compact color-tag pill fades in smoothly as the icon rail forms.
    static func compactButtonAlpha(for progress: CGFloat) -> CGFloat {
        smootherstep((progress - 0.30) / 0.70)
    }

    /// Softens the lower vertical seam hairline gently while the progressive color wave crosses it, with zero endpoint derivative.
    static func seamDividerAlpha(for progress: CGFloat) -> CGFloat {
        let p = clamp01(progress)
        guard p > restThreshold, p < 1 - restThreshold else { return 1 }
        let s = sin(Double(p) * Double.pi)
        return 1 - 0.32 * CGFloat(s * s)
    }

    /// Titlebar vertical seam (`y: 0..toolbarHeight`) dissolves smoothly on collapse (`0 -> 0.85`) and blooms back on expand.
    static func titlebarVerticalDividerAlpha(for progress: CGFloat) -> CGFloat {
        1 - smootherstep(clamp01(progress) / 0.85)
    }

    /// Sidebar horizontal toolbar seam (`x: 0..sidebarWidth`) emerges smoothly on collapse (`0.15 -> 1.0`) and dissolves on expand.
    static func sidebarToolbarDividerAlpha(for progress: CGFloat) -> CGFloat {
        smootherstep((clamp01(progress) - 0.15) / 0.85)
    }

    /// Active feathered wave band `[left, right]` in window points for collapse progress `p ∈ [0, 1]`.
    /// Expanding (`1 -> 0`) flows `sidebarBg` smoothly left-to-right and focuses gently onto `expandedWidth`.
    /// Collapsing (`0 -> 1`) softens the boundary into a wide feather and sweeps `sidebarBg` smoothly off the left edge.
    static func waveBand(
        progress: CGFloat,
        expandedWidth: CGFloat = VaultMetrics.sidebarExpandedWidth,
        collapsedWidth: CGFloat = VaultMetrics.sidebarCollapsedWidth
    ) -> (left: CGFloat, right: CGFloat) {
        let p = clamp01(progress)
        let edgeX = lerp(expandedWidth, collapsedWidth, p)
        // Ease-out feather bloom so the resting boundary melts immediately on motion start instead of dragging a hard edge.
        let softness = CGFloat(sin(Double(clamp01(p / 0.22)) * (Double.pi / 2)))
        let feather = maxFeatherRadius * softness
        let exitLag = (collapsedWidth + maxFeatherRadius + 4) * CGFloat(pow(Double(p), 1.35))
        let frontX = edgeX - exitLag
        return (frontX - feather, frontX + feather)
    }

    /// Continuous `sidebarBg` blend weight (`1` = `sidebarBg`, `0` = `listBg`) at window coordinate `x`.
    static func sidebarWeight(
        at x: CGFloat,
        progress: CGFloat,
        expandedWidth: CGFloat = VaultMetrics.sidebarExpandedWidth,
        collapsedWidth: CGFloat = VaultMetrics.sidebarCollapsedWidth
    ) -> CGFloat {
        let p = clamp01(progress)
        if p <= restThreshold {
            return x <= expandedWidth ? 1 : 0
        }
        if p >= 1 - restThreshold {
            return 0
        }
        let band = waveBand(progress: p, expandedWidth: expandedWidth, collapsedWidth: collapsedWidth)
        let span = band.right - band.left
        if span <= 0.001 {
            return x <= band.left ? 1 : 0
        }
        let t = (x - band.left) / span
        return 1 - smootherstep(t)
    }

    /// High-resolution window-space gradient stops packed directly across the active feathered wave band.
    /// Guarantees zero seam discontinuity between left sidebar and right workspace pane at every frame.
    static func backdropStops(
        progress: CGFloat,
        totalWidth: CGFloat,
        expandedWidth: CGFloat = VaultMetrics.sidebarExpandedWidth,
        collapsedWidth: CGFloat = VaultMetrics.sidebarCollapsedWidth
    ) -> [BackdropStop] {
        guard totalWidth > 1 else { return [] }
        let p = clamp01(progress)
        guard p > restThreshold, p < 1 - restThreshold else { return [] }

        let band = waveBand(progress: p, expandedWidth: expandedWidth, collapsedWidth: collapsedWidth)
        let clampedLeft = max(0, min(totalWidth, band.left))
        let clampedRight = max(0, min(totalWidth, band.right))

        if clampedRight <= 0.001 {
            return [BackdropStop(location: 0, sidebarWeight: 0), BackdropStop(location: 1, sidebarWeight: 0)]
        }
        if clampedLeft >= totalWidth - 0.001 {
            return [BackdropStop(location: 0, sidebarWeight: 1), BackdropStop(location: 1, sidebarWeight: 1)]
        }

        var stops: [BackdropStop] = []
        stops.reserveCapacity(bandSampleCount + 2)

        if clampedLeft > 0.5 {
            stops.append(BackdropStop(location: 0, sidebarWeight: 1))
        }

        let sampleSpan = clampedRight - clampedLeft
        if sampleSpan <= 0.5 {
            let loc = clamp01(clampedLeft / totalWidth)
            stops.append(BackdropStop(location: loc, sidebarWeight: 1))
            stops.append(BackdropStop(location: loc, sidebarWeight: 0))
        } else {
            for i in 0..<bandSampleCount {
                let frac = CGFloat(i) / CGFloat(bandSampleCount - 1)
                let x = clampedLeft + sampleSpan * frac
                let weight = sidebarWeight(
                    at: x,
                    progress: p,
                    expandedWidth: expandedWidth,
                    collapsedWidth: collapsedWidth
                )
                stops.append(BackdropStop(location: clamp01(x / totalWidth), sidebarWeight: weight))
            }
        }

        if clampedRight < totalWidth - 0.5 {
            stops.append(BackdropStop(location: 1, sidebarWeight: 0))
        }

        return stops
    }
}

/// Display-linked (60/120Hz ProMotion) interruptible spring driver for sidebar collapse/expand transitions.
@MainActor
final class SidebarSpringAnimator {
    private var state: SidebarSpringState
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var lastTargetTimestamp: CFTimeInterval?
    private var onUpdate: ((CGFloat) -> Void)?
    private var onSettle: (() -> Void)?

    var progress: CGFloat { state.value }
    var targetProgress: CGFloat { state.target }
    var isAnimating: Bool { displayLink != nil }

    init(initialProgress: CGFloat, response: TimeInterval = SidebarProgressiveMath.springResponse) {
        self.state = SidebarSpringState(initial: initialProgress, response: response)
    }

    deinit {
        displayLink?.invalidate()
    }

    func snap(to target: CGFloat, onUpdate: (CGFloat) -> Void) {
        stop()
        state.snap(to: target)
        onUpdate(state.value)
    }

    func animate(
        to target: CGFloat,
        in view: NSView,
        onUpdate: @escaping (CGFloat) -> Void,
        onSettle: (() -> Void)? = nil
    ) {
        let clampedTarget = SidebarProgressiveMath.clamp01(target)

        state.retarget(clampedTarget)
        self.onUpdate = onUpdate
        self.onSettle = onSettle

        guard !state.isSettled else {
            stop()
            state.snap(to: clampedTarget)
            onUpdate(state.value)
            onSettle?()
            return
        }

        guard view.window != nil else {
            stop()
            state.snap(to: clampedTarget)
            onUpdate(state.value)
            onSettle?()
            return
        }

        if displayLink == nil {
            lastTargetTimestamp = nil
            let proxy = DisplayLinkTarget { [weak self] link in
                MainActor.assumeIsolated {
                    guard let self else {
                        link.invalidate()
                        return
                    }
                    self.handleTick(link)
                }
            }
            let link = view.displayLink(target: proxy, selector: #selector(DisplayLinkTarget.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTargetTimestamp = nil
        onUpdate = nil
        onSettle = nil
    }

    private func handleTick(_ link: CADisplayLink) {
        let targetTime = link.targetTimestamp
        let nominalInterval = max(link.targetTimestamp - link.timestamp, 1.0 / 120.0)
        let rawDt: TimeInterval
        if let prev = lastTargetTimestamp {
            rawDt = targetTime - prev
        } else {
            // First vsync tick uses exact display frame interval instead of erratic click-to-vsync latency.
            rawDt = nominalInterval
        }
        lastTargetTimestamp = targetTime

        // Cap per-tick step so a single layout hiccup never teleports the divider transition.
        let dt = min(max(rawDt, 1.0 / 240.0), 1.0 / 45.0)

        let stillRunning = state.step(dt: dt)
        onUpdate?(state.value)

        if !stillRunning {
            let settle = onSettle
            stop()
            settle?()
        }
    }
}

private final class DisplayLinkTarget: NSObject {
    private let handler: (CADisplayLink) -> Void

    init(handler: @escaping (CADisplayLink) -> Void) {
        self.handler = handler
    }

    @objc func tick(_ link: CADisplayLink) {
        handler(link)
    }
}

/// Single unified full-window backdrop behind both the left sidebar and right workspace pane.
/// Renders a C²-smooth progressive horizontal color field in window coordinates so there is never a hard seam cut.
final class ProgressiveWorkspaceBackdropView: NSView {
    private var progress: CGFloat = 0

    private let expandedRestLayer: CALayer = {
        let layer = CALayer()
        layer.isOpaque = true
        layer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "backgroundColor": NSNull(),
            "hidden": NSNull()
        ]
        return layer
    }()

    private let gradientLayer: CAGradientLayer = {
        let layer = CAGradientLayer()
        layer.isOpaque = true
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "colors": NSNull(),
            "locations": NSNull(),
            "hidden": NSNull()
        ]
        return layer
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }

    func setProgress(_ newProgress: CGFloat) {
        let clamped = SidebarProgressiveMath.clamp01(newProgress)
        guard abs(clamped - progress) > 0.0001 || gradientLayer.superlayer == nil else { return }
        progress = clamped
        renderSurface()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        expandedRestLayer.contentsScale = scale
        gradientLayer.contentsScale = scale
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        renderSurface()
    }

    override func updateLayer() {
        renderSurface()
    }

    private func renderSurface() {
        guard let hostLayer = layer else { return }

        var sidebarRGBA: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.96, 0.965, 0.973)
        var listRGBA: (r: CGFloat, g: CGFloat, b: CGFloat) = (1, 1, 1)
        var resolvedSidebar = VaultColor.sidebarBg
        var resolvedList = VaultColor.listBg
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolvedSidebar = VaultColor.sidebarBg.usingColorSpace(.sRGB) ?? VaultColor.sidebarBg
            resolvedList = VaultColor.listBg.usingColorSpace(.sRGB) ?? VaultColor.listBg
            sidebarRGBA = (resolvedSidebar.redComponent, resolvedSidebar.greenComponent, resolvedSidebar.blueComponent)
            listRGBA = (resolvedList.redComponent, resolvedList.greenComponent, resolvedList.blueComponent)
        }

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if expandedRestLayer.superlayer !== hostLayer {
            expandedRestLayer.contentsScale = scale
            hostLayer.insertSublayer(expandedRestLayer, at: 0)
        }
        if gradientLayer.superlayer !== hostLayer {
            gradientLayer.contentsScale = scale
            hostLayer.insertSublayer(gradientLayer, above: expandedRestLayer)
        }

        hostLayer.backgroundColor = resolvedList.cgColor

        if progress <= SidebarProgressiveMath.restThreshold {
            expandedRestLayer.isHidden = false
            expandedRestLayer.backgroundColor = resolvedSidebar.cgColor
            expandedRestLayer.frame = CGRect(
                x: 0,
                y: 0,
                width: min(bounds.width, VaultMetrics.sidebarExpandedWidth),
                height: bounds.height
            )
            gradientLayer.isHidden = true
        } else if progress >= 1 - SidebarProgressiveMath.restThreshold {
            expandedRestLayer.isHidden = true
            gradientLayer.isHidden = true
        } else {
            expandedRestLayer.isHidden = true
            let stops = SidebarProgressiveMath.backdropStops(
                progress: progress,
                totalWidth: bounds.width
            )
            if stops.isEmpty {
                gradientLayer.isHidden = true
            } else {
                gradientLayer.isHidden = false
                gradientLayer.frame = bounds
                gradientLayer.locations = stops.map { NSNumber(value: Double($0.location)) }
                gradientLayer.colors = stops.map { stop in
                    let w = stop.sidebarWeight
                    let r = listRGBA.r + (sidebarRGBA.r - listRGBA.r) * w
                    let g = listRGBA.g + (sidebarRGBA.g - listRGBA.g) * w
                    let b = listRGBA.b + (sidebarRGBA.b - listRGBA.b) * w
                    return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
                }
            }
        }

        CATransaction.commit()
    }
}
