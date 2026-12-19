import Foundation

enum SubscriptionCycle: String, CaseIterable, Codable, Identifiable, Hashable {
    case monthly
    case quarterly
    case yearly

    var id: Self { self }

    var renewalCycle: PhoneRenewalCycle {
        switch self {
        case .monthly: .months(1)
        case .quarterly: .months(3)
        case .yearly: .years(1)
        }
    }

    var monthsPerPeriod: Int {
        switch self {
        case .monthly: 1
        case .quarterly: 3
        case .yearly: 12
        }
    }

    var periodsPerYear: Decimal {
        switch self {
        case .monthly: 12
        case .quarterly: 4
        case .yearly: 1
        }
    }

    init(renewalCycle: PhoneRenewalCycle?) {
        switch renewalCycle {
        case .years:
            self = .yearly
        case .months(let count) where count == 3:
            self = .quarterly
        default:
            self = .monthly
        }
    }

    var title: String {
        switch self {
        case .monthly: L10n.text("sub.cycle.monthly")
        case .quarterly: L10n.text("sub.cycle.quarterly")
        case .yearly: L10n.text("sub.cycle.yearly")
        }
    }

    var planTitle: String {
        switch self {
        case .monthly: L10n.text("editor.ai_cycle_monthly")
        case .quarterly: L10n.text("editor.sub_cycle_quarterly")
        case .yearly: L10n.text("editor.ai_cycle_yearly")
        }
    }

    var shortUnit: String {
        switch self {
        case .monthly: L10n.text("sub.unit.month")
        case .quarterly: L10n.text("sub.unit.quarter")
        case .yearly: L10n.text("sub.unit.year")
        }
    }

    /// Exact conversion without double-rounding through an intermediate period.
    func equivalent(of amount: Decimal, as target: SubscriptionCycle) -> Decimal {
        switch (self, target) {
        case (.monthly, .monthly), (.quarterly, .quarterly), (.yearly, .yearly):
            return amount
        case (.monthly, .quarterly):
            return amount * 3
        case (.monthly, .yearly):
            return amount * 12
        case (.quarterly, .monthly):
            return amount / 3
        case (.quarterly, .yearly):
            return amount * 4
        case (.yearly, .monthly):
            return amount / 12
        case (.yearly, .quarterly):
            return amount / 4
        }
    }
}

struct SubscriptionCurrency: Identifiable, Hashable {
    let code: String
    let symbol: String
    let regionID: String?
    let decimals: Int
    let rank: Int?
    let aliases: [String]

    var id: String { code }

    var localizedName: String {
        L10n.locale.localizedString(forCurrencyCode: code) ?? code
    }

    var badgeText: String {
        symbol == code ? code : "\(code) · \(symbol)"
    }

    private struct CatalogEntry: Decodable {
        let code: String
        let symbol: String
        let region: String?
        let decimals: Int?
        let rank: Int?
        let aliases: [String]?
    }

    private struct SearchEntry {
        let currency: SubscriptionCurrency
        let localizedNameLower: String
        let symbolLower: String
        let terms: [String]
    }

    private static let rawEntries: [SubscriptionCurrency] = {
        guard let url = Bundle.main.url(forResource: "Currencies", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([CatalogEntry].self, from: data),
              !decoded.isEmpty else {
            return fallbackEntries
        }
        return decoded.map {
            SubscriptionCurrency(
                code: $0.code.uppercased(),
                symbol: $0.symbol,
                regionID: $0.region?.uppercased(),
                decimals: $0.decimals ?? 2,
                rank: $0.rank,
                aliases: $0.aliases ?? []
            )
        }
    }()

    private static let fallbackEntries: [SubscriptionCurrency] = [
        SubscriptionCurrency(code: "USD", symbol: "US$", regionID: "US", decimals: 2, rank: 1, aliases: ["美金", "美元"]),
        SubscriptionCurrency(code: "TWD", symbol: "NT$", regionID: "TW", decimals: 2, rank: 2, aliases: ["台幣", "新台幣"]),
        SubscriptionCurrency(code: "CNY", symbol: "CN¥", regionID: "CN", decimals: 2, rank: 3, aliases: ["人民幣", "人民币"]),
        SubscriptionCurrency(code: "JPY", symbol: "JP¥", regionID: "JP", decimals: 0, rank: 4, aliases: ["日圓", "日元"]),
        SubscriptionCurrency(code: "HKD", symbol: "HK$", regionID: "HK", decimals: 2, rank: 5, aliases: ["港幣", "港币"]),
        SubscriptionCurrency(code: "EUR", symbol: "€", regionID: "EU", decimals: 2, rank: 6, aliases: ["歐元", "欧元"]),
        SubscriptionCurrency(code: "GBP", symbol: "£", regionID: "GB", decimals: 2, rank: 7, aliases: ["英鎊", "英镑"]),
        SubscriptionCurrency(code: "SGD", symbol: "S$", regionID: "SG", decimals: 2, rank: 8, aliases: ["新幣", "新币"]),
        SubscriptionCurrency(code: "KRW", symbol: "₩", regionID: "KR", decimals: 0, rank: 9, aliases: ["韓元", "韩元"]),
        SubscriptionCurrency(code: "AUD", symbol: "A$", regionID: "AU", decimals: 2, rank: 10, aliases: ["澳幣", "澳币"]),
        SubscriptionCurrency(code: "CAD", symbol: "CA$", regionID: "CA", decimals: 2, rank: 11, aliases: ["加幣", "加币"]),
        SubscriptionCurrency(code: "CHF", symbol: "CHF", regionID: "CH", decimals: 2, rank: 12, aliases: ["瑞郎"])
    ]

    private static let byCode: [String: SubscriptionCurrency] = Dictionary(
        uniqueKeysWithValues: rawEntries.map { ($0.code, $0) }
    )

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var cachedSearchIndex: (language: LanguageMode, entries: [SearchEntry])?

    private static func searchIndex() -> [SearchEntry] {
        let lang = L10n.language
        return cacheLock.withLock {
            if let cached = cachedSearchIndex, cached.language == lang {
                return cached.entries
            }
            let locale = L10n.locale
            let enLocale = Locale(identifier: "en")
            let hantLocale = Locale(identifier: "zh-Hant")
            let hansLocale = Locale(identifier: "zh-Hans")
            let jaLocale = Locale(identifier: "ja")

            let sorted = rawEntries.sorted { lhs, rhs in
                let lRank = lhs.rank ?? Int.max
                let rRank = rhs.rank ?? Int.max
                if lRank != rRank { return lRank < rRank }
                let lName = locale.localizedString(forCurrencyCode: lhs.code) ?? lhs.code
                let rName = locale.localizedString(forCurrencyCode: rhs.code) ?? rhs.code
                return lName.compare(rName, options: .caseInsensitive, locale: locale) == .orderedAscending
            }

            let entries = sorted.map { currency -> SearchEntry in
                let localName = locale.localizedString(forCurrencyCode: currency.code) ?? currency.code
                var terms: [String] = [
                    currency.code,
                    currency.symbol,
                    localName,
                    enLocale.localizedString(forCurrencyCode: currency.code) ?? "",
                    hantLocale.localizedString(forCurrencyCode: currency.code) ?? "",
                    hansLocale.localizedString(forCurrencyCode: currency.code) ?? "",
                    jaLocale.localizedString(forCurrencyCode: currency.code) ?? ""
                ]
                terms.append(contentsOf: currency.aliases)
                if let regionID = currency.regionID, regionID != "EU" {
                    terms.append(regionID)
                    terms.append(enLocale.localizedString(forRegionCode: regionID) ?? "")
                    terms.append(hantLocale.localizedString(forRegionCode: regionID) ?? "")
                    terms.append(hansLocale.localizedString(forRegionCode: regionID) ?? "")
                    terms.append(jaLocale.localizedString(forRegionCode: regionID) ?? "")
                }
                let uniqueTerms = terms.filter { !$0.isEmpty }
                return SearchEntry(
                    currency: currency,
                    localizedNameLower: localName.lowercased(),
                    symbolLower: currency.symbol.lowercased(),
                    terms: uniqueTerms
                )
            }
            cachedSearchIndex = (lang, entries)
            return entries
        }
    }

    static var supported: [SubscriptionCurrency] {
        searchIndex().map(\.currency)
    }

    static func find(_ code: String) -> SubscriptionCurrency? {
        byCode[code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()]
    }

    /// Searches all global ISO 4217 currencies by code, symbol, multilingual name, colloquial alias, or country name.
    static func search(_ rawQuery: String) -> [SubscriptionCurrency] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = searchIndex()
        guard !trimmed.isEmpty else { return entries.map(\.currency) }

        let upper = trimmed.uppercased()
        let lower = trimmed.lowercased()
        var scored: [(matchRank: Int, popularityRank: Int, order: Int, currency: SubscriptionCurrency)] = []
        scored.reserveCapacity(32)

        for (index, entry) in entries.enumerated() {
            let cur = entry.currency
            let matched = entry.terms.contains { $0.localizedStandardContains(trimmed) }
            guard matched else { continue }

            let matchRank: Int
            if cur.code == upper || entry.symbolLower == lower {
                matchRank = 0
            } else if cur.code.hasPrefix(upper)
                || entry.localizedNameLower == lower
                || cur.aliases.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                matchRank = 1
            } else if entry.localizedNameLower.hasPrefix(lower)
                || cur.aliases.contains(where: { $0.lowercased().hasPrefix(lower) })
                || entry.symbolLower.contains(lower) {
                matchRank = 2
            } else {
                matchRank = 3
            }

            scored.append((matchRank, cur.rank ?? 1000, index, cur))
        }

        scored.sort { lhs, rhs in
            if lhs.matchRank != rhs.matchRank { return lhs.matchRank < rhs.matchRank }
            if lhs.popularityRank != rhs.popularityRank { return lhs.popularityRank < rhs.popularityRank }
            return lhs.order < rhs.order
        }
        return scored.map(\.currency)
    }

    static let lastUsedKey = "lastSubscriptionCurrency"

    static var defaultCode: String {
        if let saved = VaultEnvironment.current.defaults.string(forKey: lastUsedKey),
           byCode[saved] != nil {
            return saved
        }
        switch L10n.language {
        case .traditional: return "TWD"
        case .simplified: return "CNY"
        case .japanese: return "JPY"
        case .english, .system: return "USD"
        }
    }

    static func rememberLastUsed(_ code: String) {
        let normalized = code.uppercased()
        guard byCode[normalized] != nil else { return }
        VaultEnvironment.current.defaults.set(normalized, forKey: lastUsedKey)
    }

    static func resolve(_ code: String) -> SubscriptionCurrency {
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let known = byCode[upper] {
            return known
        }
        let fallback = upper.isEmpty ? "USD" : upper
        return SubscriptionCurrency(
            code: fallback,
            symbol: fallback == "USD" ? "US$" : fallback,
            regionID: fallback == "USD" ? "US" : nil,
            decimals: 2,
            rank: nil,
            aliases: []
        )
    }

    func format(_ amount: Decimal) -> String {
        let maxScale = (decimals == 0) ? 0 : 2
        var source = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, maxScale, .plain)

        var truncated = Decimal()
        NSDecimalRound(&truncated, &rounded, 0, .plain)
        let isWhole = (maxScale == 0) || (rounded == truncated)

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = isWhole ? 0 : maxScale
        formatter.maximumFractionDigits = isWhole ? 0 : maxScale

        let numeric = formatter.string(from: rounded as NSDecimalNumber) ?? "\(rounded)"
        if symbol.last?.isLetter == true {
            return "\(symbol) \(numeric)"
        }
        return "\(symbol)\(numeric)"
    }
}

struct SubscriptionBilling: Codable, Equatable {
    static let maxAmount: Decimal = 99_999_999

    var cycle: SubscriptionCycle
    var currencyCode: String
    var amount: Decimal

    init(cycle: SubscriptionCycle, currencyCode: String, amount: Decimal) {
        self.cycle = cycle
        self.currencyCode = SubscriptionCurrency.resolve(currencyCode).code
        var source = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 2, .plain)
        self.amount = rounded
    }

    var currency: SubscriptionCurrency {
        SubscriptionCurrency.resolve(currencyCode)
    }

    var formattedCharge: String {
        currency.format(amount)
    }

    var formattedPerCycle: String {
        "\(formattedCharge)/\(cycle.shortUnit)"
    }

    func equivalent(as target: SubscriptionCycle) -> Decimal {
        cycle.equivalent(of: amount, as: target)
    }

    func formattedEquivalent(as target: SubscriptionCycle) -> String {
        currency.format(equivalent(as: target))
    }

    /// Cleans typed fee input (full-width digits/dots -> ASCII, digits + at most one dot + up to 2 decimals).
    static func sanitizeAmountInput(_ raw: String) -> String {
        var result = ""
        var hasDot = false
        var decimals = 0
        var integerDigits = 0

        for scalar in raw.unicodeScalars {
            let ch: Character?
            if scalar.value >= 0xFF10 && scalar.value <= 0xFF19 {
                ch = Character(UnicodeScalar(scalar.value - 0xFF10 + 0x30)!)
            } else if scalar == "．" || scalar == "。" || scalar == "." {
                ch = "."
            } else if scalar.value >= 0x30 && scalar.value <= 0x39 {
                ch = Character(scalar)
            } else {
                ch = nil
            }
            guard let ch else { continue }
            if ch == "." {
                guard !hasDot else { continue }
                if result.isEmpty { result = "0" }
                result.append(".")
                hasDot = true
            } else {
                if hasDot {
                    guard decimals < 2 else { continue }
                    decimals += 1
                    result.append(ch)
                } else {
                    guard integerDigits < 8 else { continue }
                    integerDigits += 1
                    result.append(ch)
                }
            }
        }
        return result
    }

    static func parseAmount(_ raw: String) -> Decimal? {
        let clean = sanitizeAmountInput(raw)
        guard !clean.isEmpty, clean != "." else { return nil }
        guard let value = Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN,
              value > 0,
              value <= maxAmount else {
            return nil
        }
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 2, .plain)
        return rounded > 0 ? rounded : nil
    }

    static func editableAmountString(_ amount: Decimal) -> String {
        var source = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 2, .plain)
        var truncated = Decimal()
        NSDecimalRound(&truncated, &rounded, 0, .plain)
        let isWhole = (rounded == truncated)

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = isWhole ? 0 : 2
        formatter.maximumFractionDigits = isWhole ? 0 : 2
        return formatter.string(from: rounded as NSDecimalNumber) ?? ""
    }
}

struct SubscriptionBillSummary: Equatable {
    struct BilledItem: Identifiable, Equatable {
        let card: Card
        let billing: SubscriptionBilling
        let expiry: PhoneExpiry?
        let yearlyEquivalent: Decimal

        var id: UUID { card.id }

        func equivalent(for period: SubscriptionCycle) -> Decimal {
            billing.equivalent(as: period)
        }
    }

    struct CurrencyGroup: Identifiable, Equatable {
        let currencyCode: String
        let items: [BilledItem]
        /// Exact yearly sum computed purely from integer-scaled annual amounts (zero intermediate division drift).
        let yearlyTotal: Decimal
        let cycleCounts: [SubscriptionCycle: Int]

        var id: String { currencyCode }
        var currency: SubscriptionCurrency { SubscriptionCurrency.resolve(currencyCode) }

        func total(for period: SubscriptionCycle) -> Decimal {
            switch period {
            case .yearly: yearlyTotal
            case .quarterly: yearlyTotal / 4
            case .monthly: yearlyTotal / 12
            }
        }

        func share(of item: BilledItem) -> Double {
            let totalDouble = NSDecimalNumber(decimal: yearlyTotal).doubleValue
            guard totalDouble > 0 else { return 0 }
            let itemDouble = NSDecimalNumber(decimal: item.yearlyEquivalent).doubleValue
            return max(0, min(1, itemDouble / totalDouble))
        }
    }

    struct UpcomingRenewal: Identifiable, Equatable {
        let card: Card
        let expiry: PhoneExpiry
        let billing: SubscriptionBilling?
        let daysRemaining: Int
        let status: PhoneExpiry.Status

        var id: UUID { card.id }
    }

    let totalSubscriptionCount: Int
    let pricedCount: Int
    let currencyGroups: [CurrencyGroup]
    let upcomingRenewals: [UpcomingRenewal]
    let unpricedCards: [Card]

    var overdueOrSoonCount: Int {
        upcomingRenewals.filter { $0.status == .expired || $0.status == .soon }.count
    }

    static func build(from cards: [Card], at now: Date = .now) -> SubscriptionBillSummary {
        let subscriptions = cards
            .filter { $0.itemCategory == .subscription }
            .sorted(by: Card.defaultSortOrder)

        var groupedItems: [String: [BilledItem]] = [:]
        var unpriced: [Card] = []
        var renewals: [UpcomingRenewal] = []

        for card in subscriptions {
            if let billing = card.subscriptionBilling, billing.amount > 0 {
                let annual = billing.equivalent(as: .yearly)
                let item = BilledItem(
                    card: card,
                    billing: billing,
                    expiry: card.subscriptionExpiry,
                    yearlyEquivalent: annual
                )
                groupedItems[billing.currencyCode, default: []].append(item)
            } else {
                unpriced.append(card)
            }

            if let expiry = card.subscriptionExpiry {
                renewals.append(
                    UpcomingRenewal(
                        card: card,
                        expiry: expiry,
                        billing: card.subscriptionBilling,
                        daysRemaining: expiry.daysRemaining(at: now),
                        status: expiry.status(at: now, kind: .subscription)
                    )
                )
            }
        }

        let currencyGroups: [CurrencyGroup] = groupedItems.map { code, rawItems in
            let sortedItems = rawItems.sorted { lhs, rhs in
                if lhs.yearlyEquivalent != rhs.yearlyEquivalent {
                    return lhs.yearlyEquivalent > rhs.yearlyEquivalent
                }
                return lhs.card.title.localizedCaseInsensitiveCompare(rhs.card.title) == .orderedAscending
            }
            let yearlyTotal = sortedItems.reduce(Decimal.zero) { $0 + $1.yearlyEquivalent }
            var counts: [SubscriptionCycle: Int] = [:]
            for item in sortedItems {
                counts[item.billing.cycle, default: 0] += 1
            }
            return CurrencyGroup(
                currencyCode: code,
                items: sortedItems,
                yearlyTotal: yearlyTotal,
                cycleCounts: counts
            )
        }.sorted { lhs, rhs in
            if lhs.items.count != rhs.items.count {
                return lhs.items.count > rhs.items.count
            }
            if lhs.currencyCode == "USD" { return true }
            if rhs.currencyCode == "USD" { return false }
            return lhs.currencyCode < rhs.currencyCode
        }

        let sortedRenewals = renewals.sorted { lhs, rhs in
            if lhs.daysRemaining != rhs.daysRemaining {
                return lhs.daysRemaining < rhs.daysRemaining
            }
            return lhs.card.title.localizedCaseInsensitiveCompare(rhs.card.title) == .orderedAscending
        }

        return SubscriptionBillSummary(
            totalSubscriptionCount: subscriptions.count,
            pricedCount: subscriptions.count - unpriced.count,
            currencyGroups: currencyGroups,
            upcomingRenewals: sortedRenewals,
            unpricedCards: unpriced
        )
    }
}
