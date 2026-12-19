import AppKit

enum VaultAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "vaultAppearance"
    var id: Self { self }

    /// Native appearance for the whole app, applied on the running NSApplication.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    static func apply(_ mode: VaultAppearance) {
        NSApp.appearance = mode.appearance
    }
}

enum MainWindowClose: String, CaseIterable, Identifiable {
    case minimize, quit

    static let key = "mainWindowClose"
    static var current: Self {
        VaultEnvironment.current.defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .minimize
    }

    var id: Self { self }
    var title: String { L10n.text("settings.close.\(rawValue)") }
}

enum SidebarPreference {
    static let collapsedKey = "sidebarCollapsed"

    static var isCollapsed: Bool {
        VaultEnvironment.current.defaults.bool(forKey: collapsedKey)
    }

    static func save(collapsed: Bool) {
        VaultEnvironment.current.defaults.set(collapsed, forKey: collapsedKey)
    }
}
