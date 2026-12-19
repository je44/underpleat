import AppKit
import Foundation

struct CardIconDescriptor: Equatable {
    enum Style: Equatable {
        /// Official brand logo centered in a crisp bright tile (1Password style, legible in Light, Dark, and blue selection).
        case brandTile
        /// Edge-to-edge rounded artwork (245 HD region flags and 11 bespoke HD category icons).
        case fullBleed
    }

    let assetName: String
    let style: Style
}

enum CardIconResolver {
    static func resolve(for card: Card) -> CardIconDescriptor {
        // 1. Phone region HD flag
        if card.itemCategory == .phone, let regionID = card.phoneRegionID, !regionID.isEmpty {
            let asset = regionFlagAsset(for: regionID)
            if assetExists(asset) {
                return CardIconDescriptor(assetName: asset, style: .fullBleed)
            }
        }

        // Bank cards only use the primary number, never title, provider or supplementary fields.
        if card.itemCategory == .card {
            if let number = card.bankCardNumberField?.value, let network = BankCardNetwork.match(number) {
                let asset = "brand_card-\(network.rawValue)"
                if assetExists(asset) {
                    return CardIconDescriptor(assetName: asset, style: .brandTile)
                }
            }
            return CardIconDescriptor(assetName: categoryAsset(for: .card), style: .fullBleed)
        }

        // 3. Explicit preset provider from ProviderCatalog
        if case .preset(let presetID) = card.provider {
            if let asset = providerBrandAsset(id: presetID, category: card.itemCategory) {
                return CardIconDescriptor(assetName: asset, style: .brandTile)
            }
        }

        // 4. Smart brand matching from URL / Email domain / Custom provider / Title
        if card.itemCategory == .login || card.itemCategory == .email || card.itemCategory == .social || card.itemCategory == .subscription {
            if let brandID = matchSmartBrand(for: card) {
                let asset = "brand_\(brandID)"
                if assetExists(asset) {
                    return CardIconDescriptor(assetName: asset, style: .brandTile)
                }
            }
        }

        // 5. Category HD icon fallback (never drops back to bare monogram letters)
        return CardIconDescriptor(assetName: categoryAsset(for: card.itemCategory), style: .fullBleed)
    }

    static func regionFlagAsset(for regionID: String) -> String {
        "flag_\(regionID.lowercased())"
    }

    static func providerBrandAsset(id: String, category: ItemCategory) -> String? {
        let mappedID = (category == .email && id == "qq") ? "qqmail" : id
        let asset = "brand_\(mappedID)"
        return assetExists(asset) ? asset : nil
    }

    static func categoryAsset(for category: ItemCategory) -> String {
        "cat_\(category.rawValue)"
    }

    static func image(named assetName: String) -> NSImage? {
        let key = assetName as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        let isKnownMissing = missingLock.withLock { missingAssets.contains(assetName) }
        if isKnownMissing { return nil }

        if let img = NSImage(named: NSImage.Name(assetName)) {
            imageCache.setObject(img, forKey: key)
            return img
        }
        missingLock.withLock { _ = missingAssets.insert(assetName) }
        return nil
    }

    private static let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()
    private static let missingLock = NSLock()
    private nonisolated(unsafe) static var missingAssets: Set<String> = []

    private static func assetExists(_ name: String) -> Bool {
        image(named: name) != nil
    }

    // MARK: - Smart Domain & Title Brand Matching

    private static func matchSmartBrand(for card: Card) -> String? {
        let fields = card.allFields
        // A. URL field host match (most reliable for Login / AI / Social)
        for field in fields where field.kind == .url {
            if let host = normalizedHost(from: field.value), let hit = matchHost(host, category: card.itemCategory) {
                return hit
            }
        }

        // B. Email field domain match (great for Email cards without preset)
        if card.itemCategory == .email {
            for field in fields where field.kind == .email {
                let raw = field.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let at = raw.lastIndex(of: "@") {
                    let domain = String(raw[raw.index(after: at)...])
                    if let hit = matchHost(domain, category: .email) {
                        return hit
                    }
                }
            }
        }

        // C. Custom provider name
        if case .custom(let customName) = card.provider, !customName.isEmpty {
            if let hit = matchText(customName, category: card.itemCategory) {
                return hit
            }
        }

        // D. Card title keyword match
        if !card.title.isEmpty, let hit = matchText(card.title, category: card.itemCategory) {
            return hit
        }

        return nil
    }

    private static func normalizedHost(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var host = URLComponents(string: withScheme)?.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    private static func matchHost(_ host: String, category: ItemCategory) -> String? {
        if let exact = rules.hostToBrand[host] {
            return (category == .email && exact == "qq") ? "qqmail" : exact
        }
        // Check progressively shorter parent domains (e.g. console.anthropic.com -> anthropic.com)
        let parts = host.split(separator: ".")
        if parts.count >= 2 {
            for i in 1..<(parts.count - 1) {
                let sub = parts[i...].joined(separator: ".")
                if let hit = rules.hostToBrand[sub] {
                    return (category == .email && hit == "qq") ? "qqmail" : hit
                }
            }
        }
        return nil
    }

    private static func matchText(_ raw: String, category: ItemCategory) -> String? {
        let lower = raw.lowercased()
        // Check multi-char & CJK substring patterns (ordered specific-first)
        for pair in rules.keywordPatterns where pair.count == 2 {
            if lower.contains(pair[0]) {
                return (category == .email && pair[1] == "qq") ? "qqmail" : pair[1]
            }
        }
        // Check short ASCII tokens on word boundaries only (avoids false hits like "x" in "next")
        let tokens = tokenize(lower)
        for pair in rules.exactTokenPatterns where pair.count == 2 {
            if tokens.contains(pair[0]) {
                return (category == .email && pair[1] == "qq") ? "qqmail" : pair[1]
            }
        }
        return nil
    }

    private static func tokenize(_ haystack: String) -> Set<String> {
        var result: Set<String> = []
        var tokenStart: String.Index?
        for idx in haystack.indices {
            let ch = haystack[idx]
            if ch.isLetter || ch.isNumber {
                if tokenStart == nil { tokenStart = idx }
            } else if let start = tokenStart {
                result.insert(String(haystack[start..<idx]))
                tokenStart = nil
            }
        }
        if let start = tokenStart {
            result.insert(String(haystack[start...]))
        }
        return result
    }

    // MARK: - External Brand Matching Rules (Resources/BrandIconRules.json)

    private struct BrandIconRules: Decodable {
        let hostToBrand: [String: String]
        let keywordPatterns: [[String]]
        let exactTokenPatterns: [[String]]

        static let empty = BrandIconRules(hostToBrand: [:], keywordPatterns: [], exactTokenPatterns: [])
    }

    private static let rules: BrandIconRules = {
        guard let url = Bundle.main.url(forResource: "BrandIconRules", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(BrandIconRules.self, from: data) else {
            return .empty
        }
        return decoded
    }()
}
