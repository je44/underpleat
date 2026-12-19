import AppKit
import SwiftUI

// MARK: - Shared Surface Colors for Icon Tiles

private enum CardIconChrome {
    /// Crisp opaque tile backing so authentic brand logos (including pure-black marks) stay legible in Light, Dark, and blue selection.
    static let brandTileBg = dynColor(light: hexColor(0xFFFFFF), dark: hexColor(0xF3F4F6))
    static let standardBorder = dynColor(light: hexColor(0x000000, alpha: 0.10), dark: hexColor(0xFFFFFF, alpha: 0.14))
    static let accentSelectionBorder = NSColor.white.withAlphaComponent(0.32)

    static var swBrandTileBg: Color { Color(nsColor: brandTileBg) }
    static var swStandardBorder: Color { Color(nsColor: standardBorder) }
}

// MARK: - Native AppKit Icon Badge (used in NSTableView rows)

@MainActor
final class CardIconBadgeView: NSView {
    /// 1pt transparent anti-aliasing skirt around the pre-composited `@4x` texture so all four edges and
    /// continuous squircle corners interpolate purely via `.trilinear` GPU texture filtering under dynamic scale/subpixel motion.
    private static let aaBleedPad: CGFloat = 1
    private static let renderScale: CGFloat = 4
    private static let badgeCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 512
        return cache
    }()

    private let badgeLayer = CALayer()
    private var accentBlendLayer: CALayer?
    private var descriptor: CardIconDescriptor?
    private var activeAccentProgress: CGFloat = 0
    private var badgeCornerRadius: CGFloat
    private var lastCacheKey: String?

    init(cornerRadius: CGFloat = 8) {
        self.badgeCornerRadius = cornerRadius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = false

        badgeLayer.masksToBounds = false
        badgeLayer.contentsGravity = .resize
        badgeLayer.minificationFilter = .trilinear
        badgeLayer.magnificationFilter = .linear
        badgeLayer.allowsEdgeAntialiasing = true
        badgeLayer.contentsScale = Self.renderScale
        badgeLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "contents": NSNull()
        ]
        layer?.addSublayer(badgeLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setCornerRadius(_ radius: CGFloat) {
        guard abs(badgeCornerRadius - radius) > 0.001 else { return }
        badgeCornerRadius = radius
        lastCacheKey = nil
        needsDisplay = true
        refreshBadgeContents()
    }

    func configure(for card: Card, isActiveAccent: Bool) {
        let resolved = CardIconResolver.resolve(for: card)
        let progress: CGFloat = isActiveAccent ? 1 : 0
        guard descriptor != resolved || activeAccentProgress != progress || lastCacheKey == nil else { return }
        self.descriptor = resolved
        activeAccentProgress = progress
        needsDisplay = true
        refreshBadgeContents()
    }

    func setActiveAccent(_ active: Bool) {
        setActiveAccentProgress(active ? 1 : 0)
    }

    func setActiveAccentProgress(_ progress: CGFloat) {
        let progress = min(1, max(0, progress))
        guard activeAccentProgress != progress else { return }
        activeAccentProgress = progress
        needsDisplay = true
        refreshBadgeContents()
    }

    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        let targetFrame = bounds.insetBy(dx: -Self.aaBleedPad, dy: -Self.aaBleedPad)
        if badgeLayer.frame != targetFrame {
            badgeLayer.frame = targetFrame
        }
        accentBlendLayer?.frame = targetFrame
        refreshBadgeContents()
    }

    override func updateLayer() {
        refreshBadgeContents()
    }

    private func refreshBadgeContents() {
        guard let descriptor, bounds.width > 1, bounds.height > 1 else { return }
        let wHalf = Int(round(bounds.width * 2))
        let hHalf = Int(round(bounds.height * 2))
        let rHalf = Int(round(badgeCornerRadius * 2))

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let isActiveAccent = activeAccentProgress == 1
            let key = "\(descriptor.assetName)|\(descriptor.style == .brandTile ? 1 : 0)|\(isActiveAccent ? 1 : 0)|\(isDark ? 1 : 0)|\(wHalf)x\(hHalf)|r\(rHalf)"

            // Blend the two cached textures; do not rasterize a new icon on every animation frame.
            if activeAccentProgress > 0 && activeAccentProgress < 1 {
                if accentBlendLayer == nil {
                    let overlay = CALayer()
                    overlay.contentsGravity = badgeLayer.contentsGravity
                    overlay.minificationFilter = badgeLayer.minificationFilter
                    overlay.magnificationFilter = badgeLayer.magnificationFilter
                    overlay.allowsEdgeAntialiasing = true
                    overlay.contentsScale = Self.renderScale
                    overlay.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "opacity": NSNull()]
                    layer?.addSublayer(overlay)
                    accentBlendLayer = overlay
                }
                accentBlendLayer?.frame = badgeLayer.frame
                let accentKey = "\(descriptor.assetName)|\(descriptor.style == .brandTile ? 1 : 0)|1|\(isDark ? 1 : 0)|\(wHalf)x\(hHalf)|r\(rHalf)" as NSString
                if let cached = Self.badgeCache.object(forKey: accentKey) {
                    accentBlendLayer?.contents = cached
                } else if let rendered = Self.renderCompositedBadge(descriptor: descriptor, size: bounds.size,
                                                                   cornerRadius: badgeCornerRadius, isActiveAccent: true) {
                    Self.badgeCache.setObject(rendered, forKey: accentKey)
                    accentBlendLayer?.contents = rendered
                }
                accentBlendLayer?.opacity = Float(activeAccentProgress)
            } else {
                accentBlendLayer?.opacity = 0
            }
            guard key != lastCacheKey else { return }
            lastCacheKey = key

            let nsKey = key as NSString
            if let cached = Self.badgeCache.object(forKey: nsKey) {
                badgeLayer.contents = cached
                return
            }
            if let rendered = Self.renderCompositedBadge(
                descriptor: descriptor,
                size: bounds.size,
                cornerRadius: badgeCornerRadius,
                isActiveAccent: isActiveAccent
            ) {
                Self.badgeCache.setObject(rendered, forKey: nsKey)
                badgeLayer.contents = rendered
            }
        }
    }

    private static func renderCompositedBadge(
        descriptor: CardIconDescriptor,
        size: CGSize,
        cornerRadius: CGFloat,
        isActiveAccent: Bool
    ) -> CGImage? {
        let pad = aaBleedPad
        let scale = renderScale
        let pxW = max(4, Int(round((size.width + pad * 2) * scale)))
        let pxH = max(4, Int(round((size.height + pad * 2) * scale)))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high

        let iconRect = CGRect(x: pad, y: pad, width: size.width, height: size.height)
        let outerPath = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: iconRect).cgPath

        ctx.saveGState()
        ctx.addPath(outerPath)
        ctx.clip()

        if descriptor.style == .brandTile {
            ctx.setFillColor(CardIconChrome.brandTileBg.cgColor)
            ctx.fill(iconRect)
        }

        if let nsImage = CardIconResolver.image(named: descriptor.assetName) {
            var proposed = CGRect(x: 0, y: 0, width: CGFloat(pxW), height: CGFloat(pxH))
            if let cgImage = nsImage.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
                ctx.draw(cgImage, in: iconRect)
            }
        }

        let borderColor = isActiveAccent ? CardIconChrome.accentSelectionBorder : CardIconChrome.standardBorder
        let borderRect = iconRect.insetBy(dx: 0.25, dy: 0.25)
        let borderPath = RoundedRectangle(cornerRadius: max(0, cornerRadius - 0.25), style: .continuous).path(in: borderRect).cgPath
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(0.5)
        ctx.addPath(borderPath)
        ctx.strokePath()

        ctx.restoreGState()
        return ctx.makeImage()
    }
}

// MARK: - SwiftUI Card Icon & Region Flag Views

struct CardIconView: View {
    let card: Card
    let size: CGFloat
    let cornerRadius: CGFloat

    private var descriptor: CardIconDescriptor {
        CardIconResolver.resolve(for: card)
    }

    var body: some View {
        let desc = descriptor
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            if desc.style == .brandTile {
                shape.fill(CardIconChrome.swBrandTileBg)
            }
            if let nsImage = CardIconResolver.image(named: desc.assetName) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(CardIconChrome.swStandardBorder, lineWidth: 0.5)
        )
    }
}

struct RegionFlagView: View {
    let regionID: String
    var size: CGFloat = 16
    var cornerRadius: CGFloat = 3.5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let asset = CardIconResolver.regionFlagAsset(for: regionID)

        Group {
            if let nsImage = CardIconResolver.image(named: asset) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(CardIconChrome.swStandardBorder, lineWidth: 0.5))
            } else if let region = PhoneRegion.find(regionID) {
                Text(region.flag)
                    .font(.system(size: size * 0.85))
            }
        }
    }
}
