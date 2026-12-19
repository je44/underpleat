import AppKit
import SwiftUI

/// Static controls use Kubai's 24-unit Line geometry. The animated sidebar
/// continues to use its separate 16-unit library and palette.
enum KubaiLineIcon: String, CaseIterable {
    case settings, sliders, contrast, info, droplet, hash, sidebar, eye, plus, minus, lock
    case star, timer, trash, clock, copy, check, globe, calendar, keyboard, bell, fingerprint
    case checkbox, square, smartphone, mail, contact, key, sparkles, users, wifi, award, receipt
    case close = "x"
    case shieldLock = "shield-lock"
    case more = "more-horizontal"
    case grid = "grid-3x3"
    case eyeOff = "eye-off"
    case right = "chevron-right"
    case left = "chevron-left"
    case down = "chevron-down"
    case up = "chevron-up"
    case upDown = "chevrons-up-down"
    case circleAlert = "circle-alert"
    case circleCheck = "circle-check"
    case triangleAlert = "triangle-alert"
    case starOff = "star-off"
    case bellDot = "bell-dot"
    case creditCard = "credit-card"
    case sidebarExpanded = "sidebar-line-duo"
    case search = "search-line-duo"
    case clearSearch = "circle-x-line-duo"
    case circleMinus = "circle-minus"
    case circlePlus = "circle-plus"
    case fileDown = "file-down"
    case shieldCheck = "shield-check"
    case lockOpen = "lock-open"
    case fileText = "file-text"
    case rotateCW = "rotate-cw"

    private struct Key: Hashable {
        let icon: KubaiLineIcon
        let size: CGFloat
    }

    @MainActor private static var cache: [Key: NSImage] = [:]

    /// Only alpha is cached. The control supplies its live tint, including
    /// selected menu rows, appearance changes and destructive actions.
    @MainActor func image(size: CGFloat) -> NSImage {
        let key = Key(icon: self, size: size)
        if let image = Self.cache[key] { return image }
        guard let layers = LineLayer.library[rawValue] else {
            assertionFailure("Missing Kubai line icon: \(rawValue)")
            return NSImage()
        }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: rect.width / 24, y: rect.height / 24)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            for layer in layers {
                layer.draw(in: ctx)
            }
            return true
        }
        image.isTemplate = true
        Self.cache[key] = image
        return image
    }
}

extension Image {
    @MainActor init(kubai icon: KubaiLineIcon, size: CGFloat) {
        self = Image(nsImage: icon.image(size: size)).renderingMode(.template)
    }
}

extension ItemCategory {
    var lineIcon: KubaiLineIcon {
        switch self {
        case .phone: .smartphone
        case .email: .mail
        case .identity: .contact
        case .login: .key
        case .subscription: .receipt
        case .social: .users
        case .wifi: .wifi
        case .card: .creditCard
        case .license: .award
        case .note: .fileText
        case .password: .lock
        }
    }
}

// Kubai087/kubai-icons@1ccdd28 (MIT), lineMarkup with variants "fill" and "line-duo" at s = 1.75.
// The bundled paths include the export's cutouts and their clearance widths.
private struct LineLayer: Decodable {
    private struct Shape: Decodable {
        enum Paint: String, Decodable { case fill, stroke, fillStroke }
        enum CodingKeys: CodingKey { case d, paint, width }

        let path: CGPath
        let mode: CGPathDrawingMode
        let width: CGFloat

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            path = SVGPathParser.parse(try fields.decode(String.self, forKey: .d))
            width = try fields.decodeIfPresent(CGFloat.self, forKey: .width) ?? 1.75
            switch try fields.decode(Paint.self, forKey: .paint) {
            case .fill: mode = .fill
            case .stroke: mode = .stroke
            case .fillStroke: mode = .fillStroke
            }
        }

        func draw(in ctx: CGContext) {
            ctx.setLineWidth(width)
            ctx.addPath(path)
            ctx.drawPath(using: mode)
        }
    }

    private let ink: Shape
    private let cuts: [Shape]
    private let light: Bool

    private enum CodingKeys: CodingKey { case cuts, light }

    init(from decoder: Decoder) throws {
        ink = try Shape(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        cuts = try fields.decodeIfPresent([Shape].self, forKey: .cuts) ?? []
        light = try fields.decodeIfPresent(Bool.self, forKey: .light) ?? false
    }

    static let library: [String: [LineLayer]] = {
        guard let url = Bundle.main.url(forResource: "KubaiLineIcons", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let icons = try? JSONDecoder().decode([String: [LineLayer]].self, from: data) else { return [:] }
        return icons
    }()

    func draw(in ctx: CGContext) {
        guard light || !cuts.isEmpty else { return ink.draw(in: ctx) }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Keep the secondary stroke in the control's tint on both appearances.
        if light { ctx.setAlpha(0.80) }
        guard !cuts.isEmpty else { return ink.draw(in: ctx) }
        // Isolate each mask so holes reveal lower layers and the actual button background.
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ink.draw(in: ctx)
        ctx.setBlendMode(.clear)
        for cut in cuts { cut.draw(in: ctx) }
        ctx.endTransparencyLayer()
    }
}
