import Foundation

struct CardOption: Identifiable, Decodable {
    let id: String
    let defaultTitle: String
    private let titleKey: String?
    var searchTerms: [String] = []

    var title: String { titleKey.map { L10n.text($0) } ?? defaultTitle }

    private enum CodingKeys: String, CodingKey {
        case id, titleKey, searchTerms
        case defaultTitle = "title"
    }

    init(id: String, title: String, searchTerms: [String] = []) {
        self.id = id
        self.defaultTitle = title
        self.titleKey = nil
        self.searchTerms = searchTerms
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty
            || title.localizedStandardContains(query)
            || defaultTitle.localizedStandardContains(query)
            || id.localizedStandardContains(query)
            || searchTerms.contains(where: { $0.localizedStandardContains(query) })
            || searchTerms.joined(separator: " ").localizedStandardContains(query)
    }
}

struct CardOptionGroup: Identifiable, Decodable {
    let id: String
    let options: [CardOption]

    var title: String { id.isEmpty ? "" : L10n.text(id) }
}

struct PhoneRegion: Identifiable {
    let id: String
    let callingCode: Int

    var flag: String {
        String(String.UnicodeScalarView(id.unicodeScalars.compactMap {
            UnicodeScalar(0x1F1E6 + $0.value - 65)
        }))
    }

    var name: String { L10n.locale.localizedString(forRegionCode: id) ?? id }
    var prefix: String { "+\(callingCode)" }
    /// Displays the dedicated NANP area code (e.g. `+1-868` for Trinidad & Tobago) in the region picker badge so shared `+1` territories stay visually distinct.
    var pickerBadgePrefix: String {
        if callingCode == 1, let areaCodes = Self.nanpAreaCodes[id], areaCodes.count == 1 {
            return "+1-\(areaCodes[0])"
        }
        return prefix
    }
    var subtitle: String { "\(name) · \(prefix)" }
    var optionTitle: String { "\(flag) \(subtitle)" }

    var currencyCode: String? {
        Locale(identifier: "en_\(id)").currency?.identifier
    }

    /// Unambiguous currency prefix derived from the selected region (e.g. TW -> NT$, CN -> CN¥, JP -> JP¥, US -> US$).
    var currencyPrefix: String? {
        guard let code = currencyCode else { return nil }
        switch code {
        case "TWD": return "NT$"
        case "CNY": return "CN¥"
        case "JPY": return "JP¥"
        case "HKD": return "HK$"
        case "MOP": return "MOP$"
        case "USD": return "US$"
        case "SGD": return "S$"
        case "CAD": return "CA$"
        case "AUD": return "A$"
        case "NZD": return "NZ$"
        case "MXN": return "MX$"
        case "EUR": return "€"
        case "GBP": return "£"
        case "KRW": return "₩"
        case "THB": return "฿"
        case "RUB": return "₽"
        default:
            let sym = Locale(identifier: "en_\(id)").currencySymbol ?? code
            return sym == "$" ? "\(code)" : sym
        }
    }

    private static let regions: [String: PhoneRegion] = {
        guard let url = Bundle.main.url(forResource: "PhoneRegions", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let codes = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }

        return codes.reduce(into: [:]) { result, entry in
            result[entry.key] = PhoneRegion(id: entry.key, callingCode: entry.value)
        }
    }()

    /// Canonical primary region priority for ITU-T E.164 shared calling codes (matches libphonenumber mainCountryForCode).
    private static let sharedCodePrimaryRank: [String: Int] = [
        // +1 (NANP): US first, Canada second
        "US": 0, "CA": 1,
        // Other shared calling codes
        "RU": 0, "KZ": 1, // +7
        "IT": 0,          // +39
        "GB": 0,          // +44
        "NO": 0,          // +47
        "AU": 0,          // +61
        "MA": 0,          // +212
        "RE": 0,          // +262
        "SH": 0,          // +290
        "FI": 0,          // +358
        "GP": 0,          // +590
        "CW": 0           // +599
    ]

    /// NANP single/dedicated NPA area codes for non-US/CA `+1` territories (searchable as e.g. `+1-868` or `868`).
    private static let nanpAreaCodes: [String: [String]] = [
        "AG": ["268"], "AI": ["264"], "AS": ["684"], "BB": ["246"], "BM": ["441"],
        "BS": ["242"], "DM": ["767"], "DO": ["809", "829", "849"], "GD": ["473"],
        "GU": ["671"], "JM": ["876", "658"], "KN": ["869"], "KY": ["345"],
        "LC": ["758"], "MP": ["670"], "MS": ["664"], "PR": ["787", "939"],
        "SX": ["721"], "TC": ["649"], "TT": ["868"], "VC": ["784"],
        "VG": ["284"], "VI": ["340"]
    ]

    private static let optionsLock = NSLock()
    private nonisolated(unsafe) static var cachedOptions: (language: LanguageMode, group: CardOptionGroup)?

    static var options: CardOptionGroup {
        let lang = L10n.language
        return optionsLock.withLock {
            if let cached = cachedOptions, cached.language == lang {
                return cached.group
            }
            let locale = L10n.locale
            let enLocale = Locale(identifier: "en")
            let hantLocale = Locale(identifier: "zh-Hant")
            let hansLocale = Locale(identifier: "zh-Hans")
            let jaLocale = Locale(identifier: "ja")
            let group = CardOptionGroup(id: "", options: regions.values.sorted {
                $0.name.compare($1.name, options: .caseInsensitive, locale: locale) == .orderedAscending
            }.map { region in
                let enName = enLocale.localizedString(forRegionCode: region.id) ?? ""
                let hantName = hantLocale.localizedString(forRegionCode: region.id) ?? ""
                let hansName = hansLocale.localizedString(forRegionCode: region.id) ?? ""
                let jaName = jaLocale.localizedString(forRegionCode: region.id) ?? ""
                var terms = ["+\(region.callingCode)", "\(region.callingCode)", enName, hantName, hansName, jaName]
                if let areaCodes = nanpAreaCodes[region.id] {
                    for npa in areaCodes {
                        terms.append("+1-\(npa)")
                        terms.append("+1\(npa)")
                        terms.append("1-\(npa)")
                        terms.append(npa)
                    }
                }
                return CardOption(
                    id: region.id,
                    title: region.optionTitle,
                    searchTerms: terms.filter { !$0.isEmpty }
                )
            })
            cachedOptions = (lang, group)
            return group
        }
    }

    /// Searches regions with relevance ranking so typing `+1` or `1` puts US / Canada ahead of other NANP territories,
    /// and typing `+44` / `+7` / `+61` puts UK / Russia / Australia first instead of alphabetical/stroke order.
    static func search(_ rawQuery: String) -> [CardOption] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = options.options
        guard !trimmed.isEmpty else { return all }

        let normalizedCode = trimmed
            .replacingOccurrences(of: "＋", with: "+")
            .replacingOccurrences(of: " ", with: "")
        let isNumericQuery = normalizedCode.allSatisfy { $0.isNumber || $0 == "+" || $0 == "-" }
        let digitsOnly = normalizedCode.filter(\.isNumber)
        let upperQuery = trimmed.uppercased()

        var scored: [(rank: Int, subRank: Int, order: Int, option: CardOption)] = []
        scored.reserveCapacity(32)

        for (index, option) in all.enumerated() {
            guard option.matches(trimmed) || (normalizedCode != trimmed && option.matches(normalizedCode)) else {
                continue
            }
            let region = regions[option.id]
            let codeStr = region.map { "\($0.callingCode)" } ?? ""
            let primaryRank = sharedCodePrimaryRank[option.id] ?? 100

            let rank: Int
            if isNumericQuery, !digitsOnly.isEmpty {
                if let areaCodes = nanpAreaCodes[option.id],
                   areaCodes.contains(where: { digitsOnly == "1\($0)" || digitsOnly == $0 }) {
                    rank = 0
                } else if codeStr == digitsOnly {
                    rank = 1
                } else if codeStr.hasPrefix(digitsOnly) {
                    rank = 2
                } else {
                    rank = 3
                }
            } else if option.id == upperQuery {
                rank = 0
            } else if let name = region?.name, name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame {
                rank = 1
            } else if let name = region?.name, name.lowercased().hasPrefix(trimmed.lowercased()) {
                rank = 2
            } else {
                rank = 3
            }

            scored.append((rank, primaryRank, index, option))
        }

        scored.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.subRank != rhs.subRank { return lhs.subRank < rhs.subRank }
            return lhs.order < rhs.order
        }
        return scored.map(\.option)
    }

    static func find(_ id: String) -> PhoneRegion? { regions[id] }
}

enum PhoneBalanceFormat {
    private static let knownPrefixes = [
        "MOP$", "NT$", "CN¥", "JP¥", "HK$", "US$", "CA$", "NZ$", "MX$", "S$", "A$", "R$",
        "CHF", "THB", "RUB", "RM", "Rp", "¥", "$", "€", "£", "₩", "฿", "₽", "₫", "₱", "₹"
    ]

    /// Extracts the numeric amount portion by stripping a known or leading currency prefix.
    static func extractAmount(from raw: String, knownPrefix: String? = nil) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let knownPrefix, !knownPrefix.isEmpty, trimmed.hasPrefix(knownPrefix) {
            return String(trimmed.dropFirst(knownPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for prefix in knownPrefixes where trimmed.hasPrefix(prefix) {
            let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.first.map({ $0.isNumber || $0 == "." || $0 == "-" }) == true {
                return rest
            }
        }
        // Handle generic ISO currency prefix such as "AED 50" or "SEK 120"
        let parts = trimmed.split(separator: " ", maxSplits: 1)
        if parts.count == 2, parts[0].count == 3, parts[0].allSatisfy(\.isUppercase),
           parts[1].first.map({ $0.isNumber || $0 == "." || $0 == "-" }) == true {
            return String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Formats an entered amount with the region's currency prefix.
    static func formatted(amount: String, region: PhoneRegion?) -> String? {
        let trimmed = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let prefix = region?.currencyPrefix, !prefix.isEmpty else { return trimmed }
        if prefix.last?.isLetter == true {
            return "\(prefix) \(trimmed)"
        }
        return "\(prefix)\(trimmed)"
    }
}

enum CardProvider: Codable, Hashable {
    case preset(String)
    case custom(String)

    func name(for kind: CardKind) -> String {
        switch self {
        case .preset(let id): ProviderCatalog.option(id, for: kind)?.title ?? id
        case .custom(let name): name
        }
    }
}

enum ProviderCatalog {
    private struct CatalogData: Decodable {
        let email: [CardOptionGroup]
        let social: [CardOptionGroup]
        let ai: [CardOptionGroup]

        static let empty = CatalogData(email: [], social: [], ai: [])
    }

    private static let catalog: CatalogData = {
        guard let url = Bundle.main.url(forResource: "ProviderCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CatalogData.self, from: data) else {
            return .empty
        }
        return decoded
    }()

    private static let optionIndex: [CardKind: [String: CardOption]] = {
        func index(_ groups: [CardOptionGroup]) -> [String: CardOption] {
            var map: [String: CardOption] = [:]
            for group in groups {
                for option in group.options where map[option.id] == nil {
                    map[option.id] = option
                }
            }
            return map
        }
        return [
            .email: index(catalog.email),
            .social: index(catalog.social),
            .ai: index(catalog.ai)
        ]
    }()

    static func groups(for kind: CardKind) -> [CardOptionGroup] {
        switch kind {
        case .email: catalog.email
        case .social: catalog.social
        case .ai: catalog.ai
        default: []
        }
    }

    static func option(_ id: String, for kind: CardKind) -> CardOption? {
        optionIndex[kind]?[id]
    }
}
