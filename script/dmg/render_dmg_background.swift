#!/usr/bin/env swift

import AppKit
import CoreGraphics
import CoreText
import Foundation

// Renders Underpleat.dmg background artwork matching prototypes/dmg-installer/index.html:
// Warm paper gradient, subtle pleat sheen & origami shards,
// 4-locale drag column + ink arrow, and offline privacy footer.
// Canvas: 660 x 420 pt (outputs background.png @1x and background@2x.png @2x).

let canvasWidth: CGFloat = 660
let canvasHeight: CGFloat = 420

func srgb(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func polygonPath(_ points: [(CGFloat, CGFloat)]) -> CGPath {
    let path = CGMutablePath()
    guard let first = points.first else { return path }
    path.move(to: CGPoint(x: first.0, y: first.1))
    for pt in points.dropFirst() {
        path.addLine(to: CGPoint(x: pt.0, y: pt.1))
    }
    path.closeSubpath()
    return path
}

func namedOrSystemFont(postScriptName: String, size: CGFloat, weight: NSFont.Weight) -> NSFont {
    if let font = NSFont(name: postScriptName, size: size) {
        return font
    }
    return NSFont.systemFont(ofSize: size, weight: weight)
}

func attributed(_ text: String, font: NSFont, color: NSColor, kern: CGFloat = 0) -> NSAttributedString {
    var attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    if kern != 0 {
        attrs[.kern] = kern
    }
    return NSAttributedString(string: text, attributes: attrs)
}

// Draws an attributed string in top-down flipped coordinates at (origin.x, origin.y) where origin is top-left of its bounding box.
func drawText(_ attrString: NSAttributedString, centeredAtX centerX: CGFloat, lineTopY: CGFloat, lineHeight: CGFloat) {
    let size = attrString.size()
    let drawX = centerX - size.width / 2.0
    let drawY = lineTopY + (lineHeight - size.height) / 2.0
    attrString.draw(at: NSPoint(x: drawX, y: drawY))
}

final class FlippedCanvasView: NSView {
    override var isFlipped: Bool { true }
}

struct Shard {
    let opacity: CGFloat
    let tx: CGFloat
    let ty: CGFloat
    let degrees: CGFloat
    let basePoints: [(CGFloat, CGFloat)]
    let baseHex: UInt32
    let foldPoints: [(CGFloat, CGFloat)]
    let foldHex: UInt32
    let foldAlpha: CGFloat
}

let shards: [Shard] = [
    Shard(
        opacity: 0.56, tx: 36, ty: 40, degrees: -9,
        basePoints: [(10, 0), (28, 28), (0, 32)], baseHex: 0xE8C5B0,
        foldPoints: [(10, 0), (28, 28), (15, 24)], foldHex: 0xD9AD94, foldAlpha: 0.72
    ),
    Shard(
        opacity: 0.50, tx: 104, ty: 18, degrees: 12,
        basePoints: [(5, 0), (13, 18), (0, 16)], baseHex: 0xC9D3C7,
        foldPoints: [(5, 0), (13, 18), (6, 13)], foldHex: 0xB2C0B0, foldAlpha: 0.75
    ),
    Shard(
        opacity: 0.50, tx: 534, ty: 24, degrees: -6,
        basePoints: [(6, 0), (17, 22), (0, 20)], baseHex: 0xCDD4E2,
        foldPoints: [(6, 0), (17, 22), (8, 17)], foldHex: 0xB4BFD3, foldAlpha: 0.75
    ),
    Shard(
        opacity: 0.54, tx: 588, ty: 44, degrees: 8,
        basePoints: [(14, 0), (28, 32), (0, 30)], baseHex: 0xDFD2B8,
        foldPoints: [(14, 0), (28, 32), (13, 25)], foldHex: 0xCEBC9B, foldAlpha: 0.68
    ),
    Shard(
        opacity: 0.46, tx: 30, ty: 312, degrees: 7,
        basePoints: [(8, 0), (18, 22), (0, 21)], baseHex: 0xD7D2C8,
        foldPoints: [(8, 0), (18, 22), (8, 17)], foldHex: 0xC4BEB2, foldAlpha: 0.72
    ),
    Shard(
        opacity: 0.50, tx: 604, ty: 304, degrees: -8,
        basePoints: [(9, 0), (20, 25), (0, 24)], baseHex: 0xEBD2AD,
        foldPoints: [(9, 0), (20, 25), (9, 19)], foldHex: 0xDCBC8E, foldAlpha: 0.72
    ),
]

func drawArtwork(scale: CGFloat) -> Data {
    let pixelWidth = Int(canvasWidth * scale)
    let pixelHeight = Int(canvasHeight * scale)
    let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )?.retagging(with: NSColorSpace.sRGB) else {
        fatalError("Unable to allocate sRGB bitmap")
    }

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Unable to create NSGraphicsContext")
    }

    NSGraphicsContext.saveGraphicsState()
    // Make NSGraphicsContext flipped (top-left origin (0,0) -> (660,420)) to match HTML/SVG coordinates 1:1.
    let flippedCtx = NSGraphicsContext(cgContext: nsCtx.cgContext, flipped: true)
    NSGraphicsContext.current = flippedCtx
    let cg = flippedCtx.cgContext

    cg.saveGState()
    // Flip CG space: (0,0) top-left, +Y downward, in logical points (660x420).
    cg.translateBy(x: 0, y: CGFloat(pixelHeight))
    cg.scaleBy(x: scale, y: -scale)
    cg.interpolationQuality = .high
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    // 1. Warm paper base gradient: linear-gradient(180deg, #EAE5DC 0%, #F2EFE7 42%, #F9F7F2 78%, #FCFBF8 100%)
    let paperGrad = CGGradient(
        colorsSpace: srgbSpace,
        colors: [
            srgb(0xEAE5DC).cgColor,
            srgb(0xF2EFE7).cgColor,
            srgb(0xF9F7F2).cgColor,
            srgb(0xFCFBF8).cgColor,
        ] as CFArray,
        locations: [0.0, 0.42, 0.78, 1.0]
    )!
    cg.drawLinearGradient(
        paperGrad,
        start: CGPoint(x: 330, y: 0),
        end: CGPoint(x: 330, y: 420),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // 2. Diagonal pleat sheen polygon
    cg.saveGState()
    cg.addPath(polygonPath([(0, 0), (410, 0), (240, 420), (0, 420)]))
    cg.clip()
    let pleatGrad = CGGradient(
        colorsSpace: srgbSpace,
        colors: [
            srgb(0xFFFFFF, alpha: 0.28 * 0.55).cgColor,
            srgb(0xFFFFFF, alpha: 0.0).cgColor,
            srgb(0xFFFFFF, alpha: 0.16 * 0.55).cgColor,
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    cg.drawLinearGradient(
        pleatGrad,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: 660, y: 420),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    cg.restoreGState()

    // 3. Soft horizon wave at bottom (lifted slightly so footer stays unclipped even when Finder Path Bar is enabled)
    cg.saveGState()
    let horizonPath = CGMutablePath()
    horizonPath.move(to: CGPoint(x: -20, y: 338))
    horizonPath.addQuadCurve(to: CGPoint(x: 680, y: 338), control: CGPoint(x: 330, y: 318))
    horizonPath.addLine(to: CGPoint(x: 680, y: 420))
    horizonPath.addLine(to: CGPoint(x: -20, y: 420))
    horizonPath.closeSubpath()
    cg.addPath(horizonPath)
    cg.clip()
    let horizonGrad = CGGradient(
        colorsSpace: srgbSpace,
        colors: [
            srgb(0xFFFFFF, alpha: 0.74).cgColor,
            srgb(0xFFFFFF, alpha: 0.94).cgColor,
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    cg.drawLinearGradient(
        horizonGrad,
        start: CGPoint(x: 330, y: 322),
        end: CGPoint(x: 330, y: 420),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    cg.restoreGState()

    // 4. Origami paper shards
    for shard in shards {
        cg.saveGState()
        cg.setAlpha(shard.opacity)
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        cg.translateBy(x: shard.tx, y: shard.ty)
        cg.rotate(by: shard.degrees * .pi / 180.0)

        cg.addPath(polygonPath(shard.basePoints))
        cg.setFillColor(srgb(shard.baseHex).cgColor)
        cg.fillPath()

        cg.addPath(polygonPath(shard.foldPoints))
        cg.setFillColor(srgb(shard.foldHex, alpha: shard.foldAlpha).cgColor)
        cg.fillPath()

        cg.endTransparencyLayer()
        cg.restoreGState()
    }

    // 5. Center 4-locale drag column (x centered at 330, vertically aligned to icon center y=162 -> y: 106..218)
    // CSS metrics:
    //   top stack: 15pt ("ドラッグ") + 3pt + 16.875pt ("Drag") = 34.875pt
    //   arrow wrap: 7pt top margin + 18pt SVG + 8pt bottom margin = 33pt
    //   bottom stack: 16.875pt ("拖過去") + 3pt + 15pt ("拖过去") = 34.875pt
    //   total = 102.75pt inside 112pt column -> starts at y = 106 + (112 - 102.75)/2 = 110.625pt
    let colStartY: CGFloat = 106.0 + (112.0 - 102.75) / 2.0
    let promptInkPrimary = srgb(0x242320, alpha: 0.96)
    let promptInkSecondary = srgb(0x242320, alpha: 0.52)

    let jaFont = namedOrSystemFont(postScriptName: "HiraginoSans-W5", size: 12.0, weight: .medium)
    let enFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    let tcFont = namedOrSystemFont(postScriptName: "PingFangTC-Semibold", size: 13.5, weight: .semibold)
    let scFont = namedOrSystemFont(postScriptName: "PingFangSC-Medium", size: 12.0, weight: .medium)

    let jaStr = attributed("ドラッグ", font: jaFont, color: promptInkSecondary, kern: -0.005 * 12.0)
    let enStr = attributed("Drag", font: enFont, color: promptInkPrimary, kern: -0.005 * 13.5)
    let tcStr = attributed("拖過去", font: tcFont, color: promptInkPrimary, kern: -0.005 * 13.5)
    let scStr = attributed("拖过去", font: scFont, color: promptInkSecondary, kern: -0.005 * 12.0)

    var cursorY = colStartY
    drawText(jaStr, centeredAtX: 330, lineTopY: cursorY, lineHeight: 15.0)
    cursorY += 15.0 + 3.0
    drawText(enStr, centeredAtX: 330, lineTopY: cursorY, lineHeight: 16.875)
    cursorY += 16.875 + 7.0

    // Ink arrow (84 x 18 viewBox, centered at x=330)
    let arrowLeftX: CGFloat = 330.0 - 84.0 / 2.0
    let arrowTopY: CGFloat = cursorY
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -1.5 * scale),
        blur: 4.0 * scale,
        color: srgb(0x1C1D20, alpha: 0.14).cgColor
    )
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    cg.translateBy(x: arrowLeftX, y: arrowTopY)
    let arrowPath = CGMutablePath()
    arrowPath.move(to: CGPoint(x: 2, y: 9))
    arrowPath.addLine(to: CGPoint(x: 79, y: 9))
    arrowPath.move(to: CGPoint(x: 71.5, y: 2.5))
    arrowPath.addLine(to: CGPoint(x: 80, y: 9))
    arrowPath.addLine(to: CGPoint(x: 71.5, y: 15.5))
    cg.addPath(arrowPath)
    cg.setStrokeColor(srgb(0x1C1D20).cgColor)
    cg.setLineWidth(2.5)
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()
    cg.endTransparencyLayer()
    cg.restoreGState()

    cursorY += 18.0 + 8.0
    drawText(tcStr, centeredAtX: 330, lineTopY: cursorY, lineHeight: 16.875)
    cursorY += 16.875 + 3.0
    drawText(scStr, centeredAtX: 330, lineTopY: cursorY, lineHeight: 15.0)

    // 7. Bottom footer (bottom: 42pt so it remains unclipped whether Finder Path Bar is hidden or visible)
    let footerFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    let footerColor = srgb(0x6B6760, alpha: 0.85)
    let leftFooter = attributed("Privacy, neatly tucked away", font: footerFont, color: footerColor)
    let rightFooter = attributed("100% Offline for macOS", font: footerFont, color: footerColor)
    let leftSize = leftFooter.size()
    let rightSize = rightFooter.size()
    let footerGap: CGFloat = 8.0
    let markBox: CGFloat = 5.5
    let footerHeight = max(leftSize.height, rightSize.height)
    let footerTopY = canvasHeight - 42.0 - footerHeight
    let footerTotalWidth = leftSize.width + footerGap + markBox + footerGap + rightSize.width
    let footerStartX = (canvasWidth - footerTotalWidth) / 2.0

    leftFooter.draw(at: NSPoint(x: footerStartX, y: footerTopY + (footerHeight - leftSize.height) / 2.0))

    // Diamond mark (5.5 x 5.5 rounded rect rx=1.2 rotated 45deg)
    let markCenterX = footerStartX + leftSize.width + footerGap + markBox / 2.0
    let markCenterY = footerTopY + footerHeight / 2.0
    cg.saveGState()
    cg.translateBy(x: markCenterX, y: markCenterY)
    cg.rotate(by: .pi / 4.0)
    let markRect = CGRect(x: -markBox / 2.0, y: -markBox / 2.0, width: markBox, height: markBox)
    let markPath = CGPath(roundedRect: markRect, cornerWidth: 1.2, cornerHeight: 1.2, transform: nil)
    cg.addPath(markPath)
    cg.setFillColor(srgb(0x1C1D20, alpha: 0.85 * 0.55).cgColor)
    cg.fillPath()
    cg.restoreGState()

    let rightFooterX = footerStartX + leftSize.width + footerGap + markBox + footerGap
    rightFooter.draw(at: NSPoint(x: rightFooterX, y: footerTopY + (footerHeight - rightSize.height) / 2.0))

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    // Set logical size in points after drawing so PNG metadata encodes 72 DPI (@1x) / 144 DPI (@2x).
    rep.size = NSSize(width: canvasWidth, height: canvasHeight)

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Unable to encode PNG")
    }
    return pngData
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: \(args[0]) <output-dir>\n", stderr)
    exit(2)
}

let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let png1x = drawArtwork(scale: 1.0)
let png2x = drawArtwork(scale: 2.0)

try png1x.write(to: outDir.appendingPathComponent("background.png"), options: .atomic)
try png2x.write(to: outDir.appendingPathComponent("background@2x.png"), options: .atomic)
