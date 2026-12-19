import AppKit
import CoreImage
import SwiftUI

/// Renders a concealed secret using the user-selected masking style across detail, linked, and settings views.
/// Reflects the value's character count (clamped to keep single-line rows bounded) while never rendering plaintext characters.
struct MaskedValueView: View {
    static let maxCharacterCount = 64

    enum Size: Equatable {
        case regular
        case compact
        case preview

        /// Matches the native macOS single-line Text height (16pt for 13–13.5pt fonts)
        /// so switching between masked styles and plaintext never shifts row height.
        var lineHeight: CGFloat { 16 }

        var defaultCharacterCount: Int {
            switch self {
            case .regular: 12
            case .compact: 10
            case .preview: 8
            }
        }
    }

    let style: VaultMaskStyle
    var size: Size = .regular
    var seed: Int = 0
    var characterCount: Int? = nil

    @Environment(\.colorScheme) private var colorScheme

    static func resolvedCharacterCount(_ characterCount: Int?, size: Size) -> Int {
        guard let characterCount else { return size.defaultCharacterCount }
        return min(max(characterCount, 1), maxCharacterCount)
    }

    private var effectiveCount: Int {
        Self.resolvedCharacterCount(characterCount, size: size)
    }

    var body: some View {
        Group {
            switch style {
            case .native:
                dotsMask
            case .gaussian:
                gaussianMask
            case .pixelated:
                pixelatedMask
            }
        }
        .frame(height: size.lineHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("masked.hidden_value"))
    }

    private var dotsMask: some View {
        let fontSize: CGFloat
        let tracking: CGFloat
        switch size {
        case .regular:
            fontSize = 13.5; tracking = 1.6
        case .compact:
            fontSize = 13; tracking = 1.4
        case .preview:
            fontSize = 13; tracking = 1.5
        }
        return Text(String(repeating: "•", count: effectiveCount))
            .font(.system(size: fontSize, weight: .regular))
            .tracking(tracking)
            .foregroundStyle(VaultColor.swInk)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    /// Core Image `CIGaussianBlur` over synthetic non-secret glyphs.
    private var gaussianMask: some View {
        let spec = Self.gaussianSpec(for: effectiveCount, size: size)
        let isDark = colorScheme == .dark
        let rendered = GaussianMaskCache.image(
            width: spec.width,
            height: spec.height,
            fontSize: spec.fontSize,
            sample: spec.sample,
            blurRadius: spec.blurRadius,
            isDark: isDark
        )

        return Color.clear
            .frame(idealWidth: spec.width, maxWidth: spec.width)
            .frame(height: spec.height)
            .overlay(alignment: .leading) {
                if let rendered {
                    Image(decorative: rendered, scale: 2.0)
                        .interpolation(.high)
                        .resizable()
                        .frame(width: spec.width, height: spec.height)
                } else {
                    Rectangle()
                        .fill(VaultColor.swPillBg)
                        .frame(width: spec.width, height: spec.height)
                }
            }
            .clipped()
    }

    private static let gaussianSamplePattern = Array("K9m•x4Q#p2LvR7nW3yT8cF5h")

    static func gaussianSample(count: Int) -> String {
        let n = max(1, count)
        let pattern = gaussianSamplePattern
        return String((0..<n).map { pattern[$0 % pattern.count] })
    }

    static func gaussianSpec(for count: Int, size: Size) -> (width: CGFloat, height: CGFloat, fontSize: CGFloat, sample: String, blurRadius: CGFloat) {
        let sample = gaussianSample(count: count)
        switch size {
        case .regular:
            let width = (CGFloat(count) * 8.35 + 22).rounded()
            return (width, size.lineHeight, 12.5, sample, 3.8)
        case .compact:
            let width = (CGFloat(count) * 8.05 + 11.5).rounded()
            return (width, size.lineHeight, 12.0, sample, 3.6)
        case .preview:
            let width = (CGFloat(count) * 8.05 + 18).rounded()
            return (width, size.lineHeight, 12.0, sample, 3.6)
        }
    }

    static func pixelatedColumns(for count: Int, size: Size) -> Int {
        let colsPerChar: Double = (size == .compact) ? 2.2 : 2.5
        return max(3, Int((Double(count) * colsPerChar).rounded()))
    }

    /// Pixelated mosaic with crisp nearest-neighbor block boundaries and zero antialiasing.
    private var pixelatedMask: some View {
        let rows = 4
        let blockSize = size.lineHeight / CGFloat(rows)
        let cols = Self.pixelatedColumns(for: effectiveCount, size: size)
        let width = CGFloat(cols) * blockSize
        let height = CGFloat(rows) * blockSize
        let isDark = colorScheme == .dark
        let baseRGB: (CGFloat, CGFloat, CGFloat) = isDark ? (0.145, 0.145, 0.16) : (0.955, 0.955, 0.965)
        let inkRGB: (CGFloat, CGFloat, CGFloat) = isDark ? (0.88, 0.89, 0.92) : (0.13, 0.13, 0.15)
        let patternSeed = seed

        return Canvas(opaque: false, rendersAsynchronously: false) { context, canvasSize in
            let visibleCols = min(cols, max(1, Int(floor((canvasSize.width + 0.01) / blockSize))))
            for row in 0..<rows {
                for col in 0..<visibleCols {
                    let intensity = Self.mosaicIntensity(col: col, row: row, seed: patternSeed)
                    let r = baseRGB.0 + (inkRGB.0 - baseRGB.0) * intensity
                    let g = baseRGB.1 + (inkRGB.1 - baseRGB.1) * intensity
                    let b = baseRGB.2 + (inkRGB.2 - baseRGB.2) * intensity
                    let rect = CGRect(
                        x: CGFloat(col) * blockSize,
                        y: CGFloat(row) * blockSize,
                        width: blockSize,
                        height: blockSize
                    )
                    context.fill(Path(rect), with: .color(Color(red: r, green: g, blue: b)))
                }
            }
        }
        .frame(idealWidth: width, maxWidth: width)
        .frame(height: height)
    }

    /// Deterministic luminance per mosaic cell mimicking downsampled text strokes across 4 rows.
    private static func mosaicIntensity(col: Int, row: Int, seed: Int) -> CGFloat {
        let hash = ((col &* 73_856_093) ^ (row &* 19_349_663) ^ (seed &* 83_492_791)) & 0x7FFF_FFFF
        let unit = CGFloat(hash % 1000) / 1000.0
        let gapHash = ((col &* 2_654_435_761) ^ (seed &* 40_503)) & 0x7FFF_FFFF
        let isCharGap = (gapHash % 7 == 0) && (row == 0 || row == 3 || unit < 0.45)
        if isCharGap {
            return 0.04 + unit * 0.10
        }
        // Middle two rows carry heavier x-height stroke density; outer rows carry sparse ascenders/descenders.
        if row == 1 || row == 2 {
            return 0.24 + unit * 0.56
        }
        return 0.06 + unit * 0.34
    }
}

/// Core Image `CIGaussianBlur` rasterizer & cache for synthetic masked text strips.
@MainActor
private enum GaussianMaskCache {
    private struct Key: Hashable {
        let width: Int
        let height: Int
        let fontSizeTenths: Int
        let sample: String
        let isDark: Bool
    }

    private static var cache: [Key: CGImage] = [:]

    static func image(
        width: CGFloat,
        height: CGFloat,
        fontSize: CGFloat,
        sample: String,
        blurRadius: CGFloat,
        isDark: Bool
    ) -> CGImage? {
        let key = Key(
            width: Int(width.rounded()),
            height: Int(height.rounded()),
            fontSizeTenths: Int((fontSize * 10).rounded()),
            sample: sample,
            isDark: isDark
        )
        if let cached = cache[key] { return cached }

        let scale: CGFloat = 2.0
        let padPts = ceil(blurRadius * 2.0)
        let canvasW = Int(ceil((width + padPts * 2) * scale))
        let canvasH = Int(ceil((height + padPts * 2) * scale))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: canvasW,
            pixelsHigh: canvasH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: width + padPts * 2, height: height + padPts * 2)

        NSGraphicsContext.saveGraphicsState()
        guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = nsCtx

        let bgColor = isDark
            ? NSColor(srgbRed: 0.165, green: 0.165, blue: 0.185, alpha: 1.0)
            : NSColor(srgbRed: 0.948, green: 0.950, blue: 0.960, alpha: 1.0)
        bgColor.setFill()
        NSRect(origin: .zero, size: rep.size).fill()

        let inkColor = isDark
            ? NSColor(srgbRed: 0.93, green: 0.94, blue: 0.97, alpha: 0.96)
            : NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 0.94)
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inkColor,
            .kern: 0.6
        ]
        let attrStr = NSAttributedString(string: sample, attributes: attrs)
        let textSize = attrStr.size()
        let drawOrigin = NSPoint(
            x: padPts + (width - textSize.width) / 2,
            y: padPts + (height - textSize.height) / 2
        )
        attrStr.draw(at: drawOrigin)
        NSGraphicsContext.restoreGraphicsState()

        guard let sourceCG = rep.cgImage,
              let filter = CIFilter(name: "CIGaussianBlur") else {
            return nil
        }

        // Security-first radius floor relative to strip height so masked glyphs remain unrecoverable.
        let radiusPx = max(blurRadius * scale, height * scale * 0.24)
        let ciInput = CIImage(cgImage: sourceCG).clampedToExtent()
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(radiusPx, forKey: kCIInputRadiusKey)

        let cropRect = CGRect(
            x: padPts * scale,
            y: padPts * scale,
            width: width * scale,
            height: height * scale
        )
        // Ephemeral software CIContext avoids pinning a ~15-30 MB Metal texture/intermediate cache for 6 tiny static strips.
        let ciContext = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
        guard let output = filter.outputImage?.cropped(to: cropRect),
              let blurred = ciContext.createCGImage(output, from: cropRect) else {
            return nil
        }

        if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
        cache[key] = blurred
        return blurred
    }
}

/// Editor secret field: always uses native `SecureField` (never blur/pixelated masks) with an inline trailing eye toggle.
struct MaskedEditorField: View {
    private enum ActiveField {
        case secure
        case plain
    }

    let placeholder: String
    @Binding var text: String
    let borderColor: Color
    let borderWidth: CGFloat

    let bankCardPrivacy: VaultPrivacy?
    let autoFocus: Bool

    init(placeholder: String, text: Binding<String>, borderColor: Color, borderWidth: CGFloat,
         bankCardPrivacy: VaultPrivacy? = nil, isNew: Bool = false, autoFocus: Bool = false) {
        self.placeholder = placeholder
        _text = text
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.bankCardPrivacy = bankCardPrivacy
        self.autoFocus = autoFocus
        _isRevealed = State(initialValue: bankCardPrivacy != nil && (isNew || bankCardPrivacy == .visible))
    }

    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isRevealed: Bool
    @State private var isRevealHovered = false
    @FocusState private var activeField: ActiveField?

    var body: some View {
        let toggleLabel = isRevealed
            ? L10n.text("masked.hide_value")
            : L10n.text("masked.show_value")

        HStack(spacing: 4) {
            Group {
                if isRevealed && bankCardPrivacy != nil {
                    BankCardTextField(format: .number, placeholder: placeholder, text: $text)
                        .focused($activeField, equals: .plain)
                } else if isRevealed {
                    TextField(placeholder, text: $text)
                        .focused($activeField, equals: .plain)
                } else {
                    SecureField(placeholder, text: $text)
                        .focused($activeField, equals: .secure)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13.5, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: VaultFormMetrics.fieldHeight)

            Button {
                toggleReveal()
            } label: {
                Image(kubai: isRevealed ? .eyeOff : .eye, size: 17)
                    .foregroundStyle(isRevealHovered ? VaultColor.swInk : VaultColor.swIconInk)
                    .frame(width: 24, height: 24)
                    .background(
                        isRevealHovered ? VaultColor.swHover : .clear,
                        in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isRevealHovered = !isModalLocked && $0 }
            .onChange(of: isModalLocked) { _, locked in
                if locked { isRevealHovered = false }
            }
            .help(toggleLabel)
            .accessibilityLabel(toggleLabel)
        }
        .onChange(of: bankCardPrivacy) { _, privacy in
            if let privacy { isRevealed = privacy == .visible }
        }
        .onAppear {
            if autoFocus {
                Task { @MainActor in
                    activeField = isRevealed ? .plain : .secure
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: VaultFormMetrics.fieldHeight)
        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        )
    }

    private func toggleReveal() {
        let wasFocused = activeField != nil
        isRevealed.toggle()
        guard wasFocused else { return }
        let target: ActiveField = isRevealed ? .plain : .secure
        activeField = target
        Task { @MainActor in
            if activeField == nil {
                activeField = target
            }
        }
    }
}
