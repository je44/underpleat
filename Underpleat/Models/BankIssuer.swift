import Foundation

enum BankCardType: String, Codable, CaseIterable {
    case credit, debit

    var title: String {
        switch self {
        case .credit: L10n.text("card.type_credit")
        case .debit: L10n.text("card.type_debit")
        }
    }
}

/// Each ID starts with an ISO region code. Different markets of the same bank
/// remain distinct, even after a language switch or an offline archive restore.
struct BankIssuer: Identifiable {
    let id: String
    let name: String
    let region: String
    let regionCode: String
    private let keywords: String

    var displayName: String { L10n.format("card.issuer_region", name, region) }

    private init(_ option: CardOption) {
        id = option.id
        name = option.title
        let code = String(option.id.prefix(2)).uppercased()
        regionCode = code
        region = L10n.locale.localizedString(forRegionCode: code) ?? code
        let regions = ["en", "zh-Hant", "zh-Hans", "ja"].compactMap {
            Locale(identifier: $0).localizedString(forRegionCode: code)
        }
        keywords = ([name, option.defaultTitle, code] + option.searchTerms + regions).joined(separator: " ")
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { keywords.localizedStandardContains($0) }
    }

    private static let options: [CardOption] = {
        guard let url = Bundle.main.url(forResource: "BankIssuers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([CardOption].self, from: data) else { return [] }
        return decoded
    }()

    private struct Index {
        let language: LanguageMode
        let entries: [BankIssuer]
        let byID: [String: BankIssuer]

        init(language: LanguageMode) {
            self.language = language
            let local = Locale.current.region?.identifier
            entries = BankIssuer.options.map(BankIssuer.init).sorted { lhs, rhs in
                if lhs.regionCode != rhs.regionCode {
                    if lhs.regionCode == local { return true }
                    if rhs.regionCode == local { return false }
                    return lhs.region.localizedStandardCompare(rhs.region) == .orderedAscending
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cached: Index?

    private static var index: Index {
        let language = L10n.language
        return lock.withLock {
            if let cached, cached.language == language { return cached }
            let updated = Index(language: language)
            cached = updated
            return updated
        }
    }

    static func find(_ id: String) -> BankIssuer? { index.byID[id] }

    static func search(_ query: String) -> [BankIssuer] {
        let entries = index.entries
        return query.isEmpty ? entries : entries.filter { $0.matches(query) }
    }
}
