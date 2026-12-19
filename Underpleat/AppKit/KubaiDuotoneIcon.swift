import AppKit
import QuartzCore

// MARK: - Kubai Duotone Data Model (from local kubai-icons / kubai-icons-react/duotone)

struct KubaiDuotoneIconSpec: Decodable {
    let name: String
    let key: String
    let layers: [LayerSpec]
    let moves: [String: MoveSpec]
    let ms: Double?

    struct LayerSpec: Decodable {
        let id: String
        let d: String
        let tone: String?
        let sw: CGFloat?
        let gap: CGFloat?
        let part: String?
        let clip: String?

        private enum CodingKeys: String, CodingKey {
            case id = "n", d, tone, sw, gap, part, clip
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let str = try? c.decode(String.self, forKey: .id) {
                id = str
            } else if let num = try? c.decode(Int.self, forKey: .id) {
                id = String(num)
            } else {
                id = ""
            }
            d = try c.decode(String.self, forKey: .d)
            tone = try c.decodeIfPresent(String.self, forKey: .tone)
            sw = try c.decodeIfPresent(CGFloat.self, forKey: .sw)
            gap = try c.decodeIfPresent(CGFloat.self, forKey: .gap)
            part = try c.decodeIfPresent(String.self, forKey: .part)
            clip = try c.decodeIfPresent(String.self, forKey: .clip)
        }
    }

    struct MoveSpec: Decodable {
        let x: [CGFloat]?
        let y: [CGFloat]?
        let r: [CGFloat]?
        let s: [CGFloat]?
        let sx: [CGFloat]?
        let sy: [CGFloat]?
        let a: [CGFloat]?
        let o: [CGFloat]?
        let rest: RestPose?

        struct RestPose: Decodable {
            let x: CGFloat?
            let y: CGFloat?
            let r: CGFloat?
            let s: CGFloat?
            let sx: CGFloat?
            let sy: CGFloat?
            let a: CGFloat?
        }

        private enum CodingKeys: String, CodingKey {
            case x, y, r, s, sx, sy, a, o, rest
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            x = Self.decodeTrack(c, .x)
            y = Self.decodeTrack(c, .y)
            r = Self.decodeTrack(c, .r)
            s = Self.decodeTrack(c, .s)
            sx = Self.decodeTrack(c, .sx)
            sy = Self.decodeTrack(c, .sy)
            a = Self.decodeTrack(c, .a)
            o = try c.decodeIfPresent([CGFloat].self, forKey: .o)
            rest = try c.decodeIfPresent(RestPose.self, forKey: .rest)
        }

        private static func decodeTrack(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [CGFloat]? {
            if let arr = try? c.decode([CGFloat].self, forKey: key) { return arr }
            if let single = try? c.decode(CGFloat.self, forKey: key) { return [single] }
            return nil
        }

        var keyframeCount: Int {
            [x, y, r, s, sx, sy, a].compactMap { $0?.count }.max() ?? 1
        }

        var origin: CGPoint {
            guard let o, o.count >= 2 else { return CGPoint(x: 8, y: 8) }
            return CGPoint(x: o[0], y: o[1])
        }

        var restState: KubaiPose {
            KubaiPose(
                x: rest?.x ?? 0,
                y: rest?.y ?? 0,
                r: rest?.r ?? 0,
                s: rest?.s ?? 1,
                sx: rest?.sx ?? 1,
                sy: rest?.sy ?? 1,
                a: rest?.a ?? 1
            )
        }

        private init(
            x: [CGFloat]?, y: [CGFloat]?, r: [CGFloat]?,
            s: [CGFloat]?, sx: [CGFloat]?, sy: [CGFloat]?,
            a: [CGFloat]?, o: [CGFloat]?, rest: RestPose?
        ) {
            self.x = x; self.y = y; self.r = r
            self.s = s; self.sx = sx; self.sy = sy
            self.a = a; self.o = o; self.rest = rest
        }

        var hasFlatTrailingKeyframe: Bool {
            let tracks = [x, y, r, s, sx, sy, a].compactMap { $0 }
            guard !tracks.isEmpty else { return false }
            return tracks.allSatisfy { arr in
                arr.count >= 2 && abs(arr[arr.count - 1] - arr[arr.count - 2]) < 1e-4
            }
        }

        func droppingLastKeyframe() -> MoveSpec {
            func trim(_ arr: [CGFloat]?) -> [CGFloat]? {
                guard let arr, arr.count >= 2 else { return arr }
                return Array(arr.dropLast())
            }
            return MoveSpec(
                x: trim(x), y: trim(y), r: trim(r),
                s: trim(s), sx: trim(sx), sy: trim(sy),
                a: trim(a), o: o, rest: rest
            )
        }
    }
}

struct KubaiPose: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var r: CGFloat = 0
    var s: CGFloat = 1
    var sx: CGFloat = 1
    var sy: CGFloat = 1
    var a: CGFloat = 1

    func affineTransform(origin: CGPoint) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        t = t.translatedBy(x: x + origin.x, y: y + origin.y)
        if r != 0 {
            t = t.rotated(by: r * .pi / 180)
        }
        let scaleX = s * sx
        let scaleY = s * sy
        if scaleX != 1 || scaleY != 1 {
            t = t.scaledBy(x: scaleX, y: scaleY)
        }
        t = t.translatedBy(x: -origin.x, y: -origin.y)
        return t
    }
}

// MARK: - Compiled Icon & Motion Math (1:1 with kubai-icons packages/core/src/duotone.js)

final class KubaiCompiledIcon {
    struct CompiledLayer {
        let id: String
        let part: String
        let path: CGPath
        let clipPath: CGPath?
        let isLightTone: Bool
        let strokeWidth: CGFloat?
        let gap: CGFloat?
        let knockoutIndices: [Int]
    }

    let name: String
    let fitScale: CGFloat
    let layers: [CompiledLayer]
    let moves: [String: KubaiDuotoneIconSpec.MoveSpec]
    let forwardDuration: Double
    /// True when the icon's final forward keyframe ends away from its upright rest pose and therefore
    /// must smoothly animate back to rest immediately upon peaking (avoids stuck frames and pause lag).
    let needsReturnToRest: Bool

    static let backDuration: Double = 0.280

    init(spec: KubaiDuotoneIconSpec) {
        self.name = spec.name
        self.fitScale = spec.key == "square" ? (13.0 / 12.0) : 1.0

        // Trim redundant trailing hold keyframes (e.g. mail [1.5, 1.5], lock [10, 10]) when every
        // animated track in the icon is already flat on the final segment, eliminating dead pause lag.
        var trimmedMoves = spec.moves
        let allFlatTail = !trimmedMoves.isEmpty && trimmedMoves.values.allSatisfy { $0.hasFlatTrailingKeyframe }
        if allFlatTail {
            for (k, move) in trimmedMoves {
                trimmedMoves[k] = move.droppingLastKeyframe()
            }
        }
        self.moves = trimmedMoves

        let maxCount = trimmedMoves.values.map(\.keyframeCount).max() ?? 1
        let baseMs = maxCount == 1 ? 380.0 : 440.0
        let durationMs = spec.ms ?? (baseMs + 100.0 * Double(max(1, maxCount) - 1))
        self.forwardDuration = durationMs / 1000.0
        self.needsReturnToRest = trimmedMoves.values.contains { move in
            let rest = move.restState
            let end = KubaiMotion.evaluate(move: move, from: rest, forward: true, q: 1.0)
            let linearDiff = abs(end.x - rest.x) > 0.01
                || abs(end.y - rest.y) > 0.01
                || abs(end.s - rest.s) > 0.01
                || abs(end.sx - rest.sx) > 0.01
                || abs(end.sy - rest.sy) > 0.01
                || abs(end.a - rest.a) > 0.01
            let rotDelta = abs(end.r - rest.r)
            // 90°-symmetric 4-point sparkle finishes visually upright at r=90°; don't reverse-spin it.
            let visualRotDiff = rotDelta > 0.5 && !(spec.name == "sparkles" && abs(rotDelta.truncatingRemainder(dividingBy: 90)) < 0.5)
            return linearDiff || visualRotDiff
        }

        var built: [CompiledLayer] = []
        let count = spec.layers.count
        let parts = spec.layers.enumerated().map { idx, l in l.part ?? "#\(idx)" }

        for (idx, l) in spec.layers.enumerated() {
            let myPart = parts[idx]
            var knockouts: [Int] = []
            for j in (idx + 1)..<count {
                if let g = spec.layers[j].gap, g > 0, parts[j] != myPart {
                    knockouts.append(j)
                }
            }
            built.append(CompiledLayer(
                id: l.id.isEmpty ? "\(idx)" : l.id,
                part: myPart,
                path: SVGPathParser.parse(l.d),
                clipPath: l.clip.map { SVGPathParser.parse($0) },
                isLightTone: l.tone == "b",
                strokeWidth: l.sw,
                gap: l.gap,
                knockoutIndices: knockouts
            ))
        }
        self.layers = built
    }
}

enum KubaiMotion {
    static let easeForward = CubicBezier(x1: 0.34, y1: 1.56, x2: 0.64, y2: 1.0)
    static let easeBackward = CubicBezier(x1: 0.4, y1: 0.0, x2: 0.2, y2: 1.0)

    struct CubicBezier {
        private let ax: Double, bx: Double, cx: Double
        private let ay: Double, by: Double, cy: Double

        init(x1: Double, y1: Double, x2: Double, y2: Double) {
            cx = 3 * x1
            bx = 3 * (x2 - x1) - cx
            ax = 1 - cx - bx
            cy = 3 * y1
            by = 3 * (y2 - y1) - cy
            ay = 1 - cy - by
        }

        func evaluate(_ x: Double) -> Double {
            if x <= 0 { return 0 }
            if x >= 1 { return 1 }
            var t = x
            for _ in 0..<8 {
                let sx = ((ax * t + bx) * t + cx) * t
                let err = sx - x
                if abs(err) < 1e-5 { break }
                let dx = (3 * ax * t + 2 * bx) * t + cx
                if abs(dx) < 1e-6 { break }
                t -= err / dx
            }
            return ((ay * t + by) * t + cy) * t
        }
    }

    static func inOut(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    static func track(from: CGFloat, target: [CGFloat], q: Double, ease: CubicBezier) -> CGFloat {
        let m = target.count
        if m == 1 {
            return from + (target[0] - from) * CGFloat(ease.evaluate(q))
        }
        let kq = min(Double(m) - 1e-9, max(0, q * Double(m)))
        let seg = Int(floor(kq))
        let localT = kq - Double(seg)
        let p0 = seg == 0 ? from : target[seg - 1]
        let p1 = target[seg]
        let eased = seg == m - 1 ? ease.evaluate(localT) : inOut(localT)
        return p0 + (p1 - p0) * CGFloat(eased)
    }

    static func evaluate(move: KubaiDuotoneIconSpec.MoveSpec, from: KubaiPose, forward: Bool, q: Double) -> KubaiPose {
        let rest = move.restState
        let ease = forward ? easeForward : easeBackward
        var out = rest
        out.x = move.x != nil || move.rest?.x != nil
            ? track(from: from.x, target: forward ? (move.x ?? [rest.x]) : [rest.x], q: q, ease: ease)
            : rest.x
        out.y = move.y != nil || move.rest?.y != nil
            ? track(from: from.y, target: forward ? (move.y ?? [rest.y]) : [rest.y], q: q, ease: ease)
            : rest.y
        out.r = move.r != nil || move.rest?.r != nil
            ? track(from: from.r, target: forward ? (move.r ?? [rest.r]) : [rest.r], q: q, ease: ease)
            : rest.r
        out.s = move.s != nil || move.rest?.s != nil
            ? track(from: from.s, target: forward ? (move.s ?? [rest.s]) : [rest.s], q: q, ease: ease)
            : rest.s
        out.sx = move.sx != nil || move.rest?.sx != nil
            ? track(from: from.sx, target: forward ? (move.sx ?? [rest.sx]) : [rest.sx], q: q, ease: ease)
            : rest.sx
        out.sy = move.sy != nil || move.rest?.sy != nil
            ? track(from: from.sy, target: forward ? (move.sy ?? [rest.sy]) : [rest.sy], q: q, ease: ease)
            : rest.sy
        out.a = move.a != nil || move.rest?.a != nil
            ? track(from: from.a, target: forward ? (move.a ?? [rest.a]) : [rest.a], q: q, ease: ease)
            : rest.a
        return out
    }
}

final class KubaiIconLibrary {
    static let shared = KubaiIconLibrary()
    private let icons: [String: KubaiCompiledIcon]

    private init() {
        guard let url = Bundle.main.url(forResource: "KubaiSidebarIcons", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: KubaiDuotoneIconSpec].self, from: data) else {
            icons = [:]
            return
        }
        var compiled: [String: KubaiCompiledIcon] = [:]
        for (name, spec) in decoded {
            compiled[name] = KubaiCompiledIcon(spec: spec)
        }
        icons = compiled
    }

    func icon(named name: String) -> KubaiCompiledIcon? {
        icons[name]
    }
}

// MARK: - Native AppKit Animated Duotone Icon View

@MainActor
final class KubaiDuotoneIconView: NSView {
    /// Unified 19pt visual glyph size across expanded and icon-rail modes inside a padded canvas so overshoot motion never clips.
    static let glyphSize: CGFloat = 19.0
    static let canvasPadding: CGFloat = 3.0
    static let viewSize: CGFloat = glyphSize + canvasPadding * 2

    private enum Phase {
        case idle
        case forward
        case returning
    }

    private let icon: KubaiCompiledIcon
    private let accentColor: NSColor

    private var isSelectedState = false
    private var phase: Phase = .idle
    private var currentPoses: [String: KubaiPose] = [:]
    private var startPoses: [String: KubaiPose] = [:]
    private var phaseStart: CFTimeInterval = 0
    private var phaseDuration: Double = 0
    private var displayLink: CADisplayLink?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init?(iconName: String, accentColor: NSColor, initialSelected: Bool = false) {
        guard let icon = KubaiIconLibrary.shared.icon(named: iconName) else { return nil }
        self.icon = icon
        self.accentColor = accentColor
        self.isSelectedState = initialSelected
        super.init(frame: NSRect(x: 0, y: 0, width: Self.viewSize, height: Self.viewSize))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = false
        layerContentsRedrawPolicy = .onSetNeedsDisplay

        resetPosesToRest()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        displayLink?.invalidate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDisplayLink()
            resetPosesToRest()
            needsDisplay = true
        } else if phase != .idle {
            ensureDisplayLink()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Updates selection state. Newly selected items play a full Kubai one-shot motion and always
    /// settle cleanly back to upright rest; deselected items smoothly return to rest if mid-motion.
    func setSelected(_ selected: Bool, animated: Bool) {
        let wasSelected = isSelectedState
        isSelectedState = selected

        if selected && !wasSelected {
            if animated {
                playOneShot(fromRest: true)
            } else {
                stopDisplayLink()
                resetPosesToRest()
                needsDisplay = true
            }
            return
        }

        if !selected && wasSelected && phase != .idle {
            beginReturnToRest(animated: animated)
        }
    }

    /// Plays the Kubai motion forward and immediately glides back to upright rest with zero stall.
    func replayForward() {
        playOneShot(fromRest: true)
    }

    private func playOneShot(fromRest: Bool) {
        guard !icon.moves.isEmpty else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopDisplayLink()
            resetPosesToRest()
            needsDisplay = true
            return
        }
        if fromRest {
            resetPosesToRest()
        }
        startPoses = currentPoses
        phase = .forward
        phaseDuration = icon.forwardDuration
        phaseStart = CACurrentMediaTime()
        needsDisplay = true
        ensureDisplayLink()
    }

    private func beginReturnToRest(animated: Bool) {
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopDisplayLink()
            resetPosesToRest()
            needsDisplay = true
            return
        }
        startPoses = currentPoses
        phase = .returning
        phaseDuration = KubaiCompiledIcon.backDuration
        phaseStart = CACurrentMediaTime()
        ensureDisplayLink()
    }

    private func resetPosesToRest() {
        var poses: [String: KubaiPose] = [:]
        for (key, move) in icon.moves {
            poses[key] = move.restState
        }
        currentPoses = poses
    }

    private func ensureDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let link = displayLink(target: self, selector: #selector(handleTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        phase = .idle
        phaseDuration = 0
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        switch phase {
        case .idle:
            stopDisplayLink()

        case .forward:
            let elapsed = now - phaseStart
            let q = phaseDuration > 0 ? min(1.0, max(0.0, elapsed / phaseDuration)) : 1.0
            for (key, move) in icon.moves {
                let from = startPoses[key] ?? move.restState
                currentPoses[key] = KubaiMotion.evaluate(move: move, from: from, forward: true, q: q)
            }
            if q >= 1.0 {
                if icon.needsReturnToRest {
                    // Transition immediately on the same tick with excess time carried over (zero hold stall).
                    let excess = max(0, elapsed - phaseDuration)
                    startPoses = currentPoses
                    phase = .returning
                    phaseStart = now - excess
                    phaseDuration = KubaiCompiledIcon.backDuration
                    let rq = min(1.0, excess / phaseDuration)
                    for (key, move) in icon.moves {
                        let from = startPoses[key] ?? move.restState
                        currentPoses[key] = KubaiMotion.evaluate(move: move, from: from, forward: false, q: rq)
                    }
                    needsDisplay = true
                } else {
                    resetPosesToRest()
                    stopDisplayLink()
                    needsDisplay = true
                }
            } else {
                needsDisplay = true
            }

        case .returning:
            let q = phaseDuration > 0 ? min(1.0, max(0.0, (now - phaseStart) / phaseDuration)) : 1.0
            for (key, move) in icon.moves {
                let from = startPoses[key] ?? move.restState
                currentPoses[key] = KubaiMotion.evaluate(move: move, from: from, forward: false, q: q)
            }
            needsDisplay = true
            if q >= 1.0 {
                resetPosesToRest()
                stopDisplayLink()
                needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let (toneA, toneB) = resolvedToneColors()

        // Map SVG 16×16 viewBox into centered glyphSize inside the padded canvas.
        let scale = Self.glyphSize / 16.0
        let ox = (bounds.width - Self.glyphSize) / 2.0
        let oy = (bounds.height - Self.glyphSize) / 2.0
        ctx.translateBy(x: ox, y: oy)
        ctx.scaleBy(x: scale, y: scale)

        // Apply Kubai FIT scaling for square icons (13/12 about center 8,8).
        if icon.fitScale != 1.0 {
            ctx.translateBy(x: 8, y: 8)
            ctx.scaleBy(x: icon.fitScale, y: icon.fitScale)
            ctx.translateBy(x: -8, y: -8)
        }

        // Apply icon-wide "all" motion if present.
        if let allMove = icon.moves["all"], let allPose = currentPoses["all"] {
            ctx.concatenate(allPose.affineTransform(origin: allMove.origin))
            let alpha = min(1, max(0, allPose.a))
            if alpha < 0.999 { ctx.setAlpha(alpha) }
        }

        for layer in icon.layers {
            drawLayer(layer, in: ctx, toneA: toneA, toneB: toneB)
        }

        ctx.restoreGState()
    }

    private func drawLayer(_ layer: KubaiCompiledIcon.CompiledLayer, in ctx: CGContext, toneA: CGColor, toneB: CGColor) {
        let needsKnockout = !layer.knockoutIndices.isEmpty
        if needsKnockout {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        ctx.saveGState()
        applyMove(for: layer.id, in: ctx)

        if let clipPath = layer.clipPath {
            ctx.addPath(clipPath)
            ctx.clip()
        }

        let color = layer.isLightTone ? toneB : toneA
        if let sw = layer.strokeWidth {
            ctx.addPath(layer.path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(sw / icon.fitScale)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        } else {
            ctx.addPath(layer.path)
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        ctx.restoreGState()

        if needsKnockout {
            for maskIdx in layer.knockoutIndices {
                let maskLayer = icon.layers[maskIdx]
                guard let gap = maskLayer.gap else { continue }
                ctx.saveGState()
                ctx.setBlendMode(.destinationOut)
                applyMove(for: maskLayer.id, in: ctx)
                let extra = gap * 2.0
                if let sw = maskLayer.strokeWidth {
                    ctx.addPath(maskLayer.path)
                    ctx.setStrokeColor(CGColor.black)
                    ctx.setLineWidth((sw + extra) / icon.fitScale)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.strokePath()
                } else {
                    ctx.addPath(maskLayer.path)
                    ctx.setFillColor(CGColor.black)
                    ctx.setStrokeColor(CGColor.black)
                    ctx.setLineWidth(extra / icon.fitScale)
                    ctx.setLineJoin(.round)
                    ctx.drawPath(using: .fillStroke)
                }
                ctx.restoreGState()
            }
            ctx.endTransparencyLayer()
        }
    }

    private func applyMove(for key: String, in ctx: CGContext) {
        guard let move = icon.moves[key], let pose = currentPoses[key] else { return }
        ctx.concatenate(pose.affineTransform(origin: move.origin))
        let alpha = min(1, max(0, pose.a))
        if alpha < 0.999 {
            ctx.setAlpha(alpha)
        }
    }

    private func resolvedToneColors() -> (CGColor, CGColor) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var resolvedAccent = accentColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolvedAccent = accentColor.usingColorSpace(.sRGB) ?? accentColor
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        resolvedAccent.getRed(&r, green: &g, blue: &b, alpha: &a)

        // Calibrated against clean Light (#F5F6F8) and Dark (#161618) sidebar surfaces + selection pills
        // so both primary accents and secondary bodies stay crisp in both appearances.
        let (baseR, baseG, baseB, weight): (CGFloat, CGFloat, CGFloat, CGFloat) = isDark
            ? (0.173, 0.173, 0.196, 0.50)
            : (1.0, 1.0, 1.0, 0.46)

        let toneB = NSColor(
            srgbRed: r * weight + baseR * (1 - weight),
            green: g * weight + baseG * (1 - weight),
            blue: b * weight + baseB * (1 - weight),
            alpha: a
        )
        return (resolvedAccent.cgColor, toneB.cgColor)
    }
}

// MARK: - Compact SVG Path Parser (supports M/L/H/V/C/A/Z, absolute & relative)

enum SVGPathParser {
    static func parse(_ d: String) -> CGPath {
        let path = CGMutablePath()
        let bytes = Array(d.utf8)
        let n = bytes.count
        var i = 0
        var cmd: UInt8 = 0
        var cur = CGPoint.zero
        var start = CGPoint.zero

        func skipSep() {
            while i < n {
                let c = bytes[i]
                if c == 32 || c == 9 || c == 10 || c == 13 || c == 44 { i += 1 } else { break }
            }
        }

        func isCommand(_ c: UInt8) -> Bool {
            (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
        }

        func nextNumber() -> CGFloat? {
            skipSep()
            guard i < n else { return nil }
            let startIdx = i
            if bytes[i] == 43 || bytes[i] == 45 { i += 1 } // + or -
            var hasDigit = false
            while i < n && bytes[i] >= 48 && bytes[i] <= 57 { i += 1; hasDigit = true }
            if i < n && bytes[i] == 46 { // .
                i += 1
                while i < n && bytes[i] >= 48 && bytes[i] <= 57 { i += 1; hasDigit = true }
            }
            guard hasDigit else { i = startIdx; return nil }
            if i < n && (bytes[i] == 101 || bytes[i] == 69) { // e/E
                let expMark = i
                i += 1
                if i < n && (bytes[i] == 43 || bytes[i] == 45) { i += 1 }
                var expDigit = false
                while i < n && bytes[i] >= 48 && bytes[i] <= 57 { i += 1; expDigit = true }
                if !expDigit { i = expMark }
            }
            guard let str = String(bytes: bytes[startIdx..<i], encoding: .ascii),
                  let val = Double(str) else { return nil }
            return CGFloat(val)
        }

        func nextFlag() -> Bool? {
            skipSep()
            guard i < n else { return nil }
            if bytes[i] == 48 { i += 1; return false }
            if bytes[i] == 49 { i += 1; return true }
            return nil
        }

        outer: while true {
            skipSep()
            guard i < n else { break outer }
            if isCommand(bytes[i]) {
                cmd = bytes[i]
                i += 1
            } else if cmd == 0 {
                break outer
            }

            switch cmd {
            case UInt8(ascii: "M"), UInt8(ascii: "m"):
                guard let x = nextNumber(), let y = nextNumber() else { break outer }
                let rel = cmd == UInt8(ascii: "m")
                cur = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                start = cur
                path.move(to: cur)
                cmd = rel ? UInt8(ascii: "l") : UInt8(ascii: "L")

            case UInt8(ascii: "L"), UInt8(ascii: "l"):
                guard let x = nextNumber(), let y = nextNumber() else { break outer }
                let rel = cmd == UInt8(ascii: "l")
                cur = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: cur)

            case UInt8(ascii: "H"), UInt8(ascii: "h"):
                guard let x = nextNumber() else { break outer }
                cur.x = cmd == UInt8(ascii: "h") ? cur.x + x : x
                path.addLine(to: cur)

            case UInt8(ascii: "V"), UInt8(ascii: "v"):
                guard let y = nextNumber() else { break outer }
                cur.y = cmd == UInt8(ascii: "v") ? cur.y + y : y
                path.addLine(to: cur)

            case UInt8(ascii: "C"), UInt8(ascii: "c"):
                guard let x1 = nextNumber(), let y1 = nextNumber(),
                      let x2 = nextNumber(), let y2 = nextNumber(),
                      let x = nextNumber(), let y = nextNumber() else { break outer }
                let rel = cmd == UInt8(ascii: "c")
                let c1 = rel ? CGPoint(x: cur.x + x1, y: cur.y + y1) : CGPoint(x: x1, y: y1)
                let c2 = rel ? CGPoint(x: cur.x + x2, y: cur.y + y2) : CGPoint(x: x2, y: y2)
                let end = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: end, control1: c1, control2: c2)
                cur = end

            case UInt8(ascii: "A"), UInt8(ascii: "a"):
                guard let rx = nextNumber(), let ry = nextNumber(),
                      let rot = nextNumber(),
                      let largeArc = nextFlag(), let sweep = nextFlag(),
                      let x = nextNumber(), let y = nextNumber() else { break outer }
                let rel = cmd == UInt8(ascii: "a")
                let end = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                addSVGArc(to: path, from: cur, to: end, rx: rx, ry: ry, rotationDeg: rot, largeArc: largeArc, sweep: sweep)
                cur = end

            case UInt8(ascii: "Z"), UInt8(ascii: "z"):
                path.closeSubpath()
                cur = start
                cmd = 0

            default:
                i += 1
            }
        }
        return path
    }

    /// W3C SVG 1.1 Implementation Notes F.6.5–F.6.6 endpoint-to-center elliptical arc conversion.
    private static func addSVGArc(
        to path: CGMutablePath,
        from p1: CGPoint,
        to p2: CGPoint,
        rx rxIn: CGFloat,
        ry ryIn: CGFloat,
        rotationDeg: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        if p1 == p2 { return }
        var rx = abs(rxIn)
        var ry = abs(ryIn)
        if rx < 1e-6 || ry < 1e-6 {
            path.addLine(to: p2)
            return
        }

        let phi = Double(rotationDeg) * .pi / 180.0
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx2 = Double(p1.x - p2.x) / 2.0
        let dy2 = Double(p1.y - p2.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        var rxD = Double(rx), ryD = Double(ry)
        let lambda = (x1p * x1p) / (rxD * rxD) + (y1p * y1p) / (ryD * ryD)
        if lambda > 1.0 {
            let s = sqrt(lambda)
            rxD *= s
            ryD *= s
            rx = CGFloat(rxD)
            ry = CGFloat(ryD)
        }

        let rxSq = rxD * rxD, rySq = ryD * ryD
        let x1pSq = x1p * x1p, y1pSq = y1p * y1p
        let num = max(0.0, rxSq * rySq - rxSq * y1pSq - rySq * x1pSq)
        let den = rxSq * y1pSq + rySq * x1pSq
        let coef = (largeArc == sweep ? -1.0 : 1.0) * sqrt(den > 0 ? num / den : 0.0)
        let cxp = coef * (rxD * y1p) / ryD
        let cyp = coef * -(ryD * x1p) / rxD

        let cx = cosPhi * cxp - sinPhi * cyp + Double(p1.x + p2.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + Double(p1.y + p2.y) / 2.0

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let mag = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            let ratio = max(-1.0, min(1.0, mag > 0 ? dot / mag : 1.0))
            let sign = (ux * vy - uy * vx) < 0 ? -1.0 : 1.0
            return sign * acos(ratio)
        }

        let ux = (x1p - cxp) / rxD, uy = (y1p - cyp) / ryD
        let vx = (-x1p - cxp) / rxD, vy = (-y1p - cyp) / ryD
        let theta1 = angle(1, 0, ux, uy)
        var dTheta = angle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / Double(segments)
        let alpha = (4.0 / 3.0) * tan(delta / 4.0)

        for seg in 0..<segments {
            let a1 = theta1 + Double(seg) * delta
            let a2 = a1 + delta
            let c1 = cos(a1), s1 = sin(a1)
            let c2 = cos(a2), s2 = sin(a2)

            let e1x = c1 - alpha * s1, e1y = s1 + alpha * c1
            let e2x = c2 + alpha * s2, e2y = s2 - alpha * c2

            func map(_ ex: Double, _ ey: Double) -> CGPoint {
                CGPoint(
                    x: cosPhi * rxD * ex - sinPhi * ryD * ey + cx,
                    y: sinPhi * rxD * ex + cosPhi * ryD * ey + cy
                )
            }
            path.addCurve(to: map(c2, s2), control1: map(e1x, e1y), control2: map(e2x, e2y))
        }
    }
}
