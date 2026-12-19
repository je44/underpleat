import Foundation

enum PhoneRenewalCycle: Codable, Equatable {
    case days(Int)
    case months(Int)
    case years(Int)

    enum RuleKind: String, CaseIterable, Identifiable {
        case none
        case days
        case months
        case years

        var id: Self { self }

        var title: String {
            switch self {
            case .none: L10n.text("expiry.one_time")
            case .days: L10n.text("expiry.custom_days")
            case .months: L10n.text("expiry.calendar_month")
            case .years: L10n.text("expiry.calendar_year")
            }
        }
    }

    var ruleKind: RuleKind {
        switch self {
        case .days: .days
        case .months: .months
        case .years: .years
        }
    }

    var count: Int {
        switch self {
        case .days(let n), .months(let n), .years(let n): max(1, n)
        }
    }

    static func make(kind: RuleKind, count: Int) -> PhoneRenewalCycle? {
        let clamped = max(1, count)
        switch kind {
        case .none: return nil
        case .days: return .days(clamped)
        case .months: return .months(clamped)
        case .years: return .years(clamped)
        }
    }

    func nextDate(from anchor: Date) -> Date {
        let calendar = PhoneExpiry.calendar
        let start = calendar.startOfDay(for: anchor)
        switch self {
        case .days(let n):
            return calendar.date(byAdding: .day, value: max(1, n), to: start) ?? start
        case .months(let n):
            return calendar.date(byAdding: .month, value: max(1, n), to: start) ?? start
        case .years(let n):
            return calendar.date(byAdding: .year, value: max(1, n), to: start) ?? start
        }
    }

    var shortTitle: String {
        let n = count
        switch self {
        case .days:
            return L10n.format("expiry.every_d", n)
        case .months:
            if n == 1 { return L10n.text("expiry.monthly") }
            if n == 3 { return L10n.text("expiry.quarterly") }
            return L10n.format("expiry.every_mo", n)
        case .years:
            return n == 1
                ? L10n.text("expiry.yearly")
                : L10n.format("expiry.every_yr", n)
        }
    }
}

struct PhoneExpiry: Codable, Equatable {
    enum Kind: CaseIterable, Equatable {
        case phoneKeepAlive
        case subscription

        var leadDays: Int {
            switch self {
            case .phoneKeepAlive: 7
            case .subscription: 3
            }
        }

        var notificationPrefix: String {
            switch self {
            case .phoneKeepAlive: "phone-expiry."
            case .subscription: "ai-subscription-expiry."
            }
        }
    }

    private let day: DateComponents
    var cycle: PhoneRenewalCycle?

    init(_ date: Date, cycle: PhoneRenewalCycle? = nil) {
        day = Self.calendar.dateComponents([.year, .month, .day], from: date)
        self.cycle = cycle
    }

    static let calendar = Calendar(identifier: .gregorian)

    var date: Date { Self.calendar.date(from: day) ?? .distantPast }
    var identifier: String { "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)" }
    var isoString: String {
        String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
    var title: String { date.formatted(.dateTime.year().month().day().locale(L10n.locale)) }

    enum Status: Equatable {
        case upcoming, soon, expired
    }

    func daysRemaining(at now: Date = .now) -> Int {
        let calendar = Self.calendar
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day ?? 0
    }

    func status(at now: Date, leadDays: Int = Kind.phoneKeepAlive.leadDays) -> Status {
        let days = daysRemaining(at: now)
        if days < 0 { return .expired }
        return days <= leadDays ? .soon : .upcoming
    }

    func status(at now: Date, kind: Kind) -> Status {
        status(at: now, leadDays: kind.leadDays)
    }

    func shortBadgeText(at now: Date = .now) -> String {
        let days = daysRemaining(at: now)
        return L10n.format("expiry.d", days)
    }

    func relativeSummary(at now: Date = .now) -> String {
        let days = daysRemaining(at: now)
        if days < 0 {
            return L10n.format("expiry.d_overdue", -days)
        }
        if days == 0 {
            return L10n.text("expiry.today")
        }
        return L10n.format("expiry.in_d", days)
    }

    func detailHeadline(at now: Date = .now, kind: Kind = .phoneKeepAlive) -> String {
        let days = daysRemaining(at: now)
        switch kind {
        case .phoneKeepAlive:
            if days < 0 {
                return L10n.format("expiry.phone_plan_expired", title)
            }
            if days == 0 {
                return L10n.format("expiry.phone_plan_expires_today", title)
            }
            return L10n.format("expiry.phone_plan_expires_in_days", days, title)
        case .subscription:
            if days < 0 {
                return L10n.format("expiry.ai_subscription_expired", title)
            }
            if days == 0 {
                return L10n.format("expiry.ai_subscription_renews_today", title)
            }
            if days == 1 {
                return L10n.format("expiry.ai_subscription_renews_in_1_day", title)
            }
            return L10n.format("expiry.ai_subscription_renews_in_days", days, title)
        }
    }

    func detailReminderMessage(at now: Date = .now, kind: Kind) -> String? {
        guard kind == .subscription else { return nil }
        switch status(at: now, kind: kind) {
        case .soon:
            return L10n.text("expiry.ai_subscription_soon_hint")
        case .expired:
            return L10n.text("expiry.ai_subscription_expired_hint")
        case .upcoming:
            return L10n.format("expiry.ai_subscription_reminder_scheduled", reminderDateTitle(leadDays: kind.leadDays))
        }
    }

    func reminderDate(leadDays: Int = Kind.phoneKeepAlive.leadDays) -> Date {
        let firstDay = Self.calendar.date(byAdding: .day, value: -leadDays, to: date) ?? date
        return Self.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: firstDay) ?? firstDay
    }

    func reminderDateTitle(leadDays: Int = Kind.phoneKeepAlive.leadDays) -> String {
        reminderDate(leadDays: leadDays).formatted(.dateTime.year().month().day().locale(L10n.locale))
    }

    var reminderDate: Date { reminderDate(leadDays: Kind.phoneKeepAlive.leadDays) }

    var reminderDateTitle: String { reminderDateTitle(leadDays: Kind.phoneKeepAlive.leadDays) }

    /// Parses YYYY-MM-DD / YYYY/MM/DD / YYYY.MM.DD with strict calendar validation.
    static func parseDateInput(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." })
        guard parts.count == 3,
              let year = Int(parts[0]), (1970...2200).contains(year),
              let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day) else { return nil }
        let cal = Self.calendar
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        guard let date = cal.date(from: comps) else { return nil }
        let check = cal.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }
}
