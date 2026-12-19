import Foundation
import Observation

enum LanguageMode: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case japanese = "ja"
    case traditional = "zh-Hant"
    case simplified = "zh-Hans"

    static let preferenceKey = "languageMode"
    var id: Self { self }

    var title: String {
        switch self {
        case .system: L10n.text("settings.language.system")
        case .english: L10n.text("settings.language.english")
        case .japanese: L10n.text("settings.language.japanese")
        case .traditional: L10n.text("settings.language.traditional")
        case .simplified: L10n.text("settings.language.simplified")
        }
    }

    @MainActor
    func apply(defaults: UserDefaults = VaultEnvironment.current.defaults) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
        L10n.reload(defaults: defaults)
    }

    static func resolve(_ preferences: [String]) -> Self {
        for preference in preferences {
            let parts = preference.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
            if parts.first == "en" { return .english }
            if parts.first == "ja" { return .japanese }
            guard parts.first == "zh" else { continue }
            if parts.contains("hant") { return .traditional }
            if parts.contains("hans") { return .simplified }
            if parts.contains(where: { ["tw", "hk", "mo"].contains($0) }) { return .traditional }
            if parts.contains(where: { ["cn", "sg"].contains($0) }) { return .simplified }
            return .english
        }
        return .english
    }
}

@MainActor
@Observable
final class LocalizationState {
    static let shared = LocalizationState()
    var revision: Int = 0
}

enum L10n {
    static let didChangeNotification = Notification.Name("UnderpleatLanguageDidChange")

    private struct Snapshot: @unchecked Sendable {
        let language: LanguageMode
        let locale: Locale
        let bundle: Bundle
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var current: Snapshot = makeSnapshot(defaults: VaultEnvironment.current.defaults)

    @MainActor
    static var state: LocalizationState { LocalizationState.shared }

    static var language: LanguageMode {
        lock.withLock { current.language }
    }

    static var locale: Locale {
        lock.withLock { current.locale }
    }

    private static var strings: Bundle {
        lock.withLock { current.bundle }
    }

    private static func makeSnapshot(defaults: UserDefaults) -> Snapshot {
        let resolved: LanguageMode = {
            let override = defaults.string(forKey: LanguageMode.preferenceKey).flatMap(LanguageMode.init)
            if let override, override != .system { return override }
            return LanguageMode.resolve(defaults.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages)
        }()
        let bundle: Bundle = {
            guard let path = Bundle.main.path(forResource: resolved.rawValue, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { return .main }
            return bundle
        }()
        return Snapshot(language: resolved, locale: Locale(identifier: resolved.rawValue), bundle: bundle)
    }

    @MainActor
    static func reload(defaults: UserDefaults = VaultEnvironment.current.defaults) {
        let next = makeSnapshot(defaults: defaults)
        let changed = lock.withLock {
            let diff = current.language != next.language
            current = next
            return diff
        }
        guard changed else { return }
        LocalizationState.shared.revision &+= 1
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    static func text(_ key: String) -> String {
        strings.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ args: Any...) -> String {
        let stringArgs: [CVarArg] = args.map { String(describing: $0) }
        return String(format: text(key), locale: locale, arguments: stringArgs)
    }
}
