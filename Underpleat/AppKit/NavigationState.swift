import AppKit

extension VaultPrivacy {
    static var current: VaultPrivacy {
        VaultPrivacy(rawValue: VaultEnvironment.current.defaults.string(forKey: preferenceKey) ?? "") ?? .masked
    }

    static func save(_ mode: VaultPrivacy) {
        VaultEnvironment.current.defaults.set(mode.rawValue, forKey: preferenceKey)
    }
}

enum CardCategory: Hashable {
    case all
    case favorites
    case template(ItemCategory)
    case tag(String)

    var title: String {
        switch self {
        case .all: L10n.text("nav.all_items")
        case .favorites: L10n.text("nav.favorites")
        case .template(let category): category.title
        case .tag(let tag): tag
        }
    }

    var displayTitle: String {
        switch self {
        case .tag(let tag): "#\(tag)"
        default: title
        }
    }

    /// Only main sidebar sections use animated duotone icons.
    var kubaiIconName: String? {
        switch self {
        case .all: "layout-dashboard"
        case .favorites: "star"
        case .template(let category):
            switch category {
            case .phone: "smartphone"
            case .email: "mail"
            case .identity: "id-card"
            case .login: "key"
            case .subscription: "receipt"
            case .social: "users"
            case .wifi: "wifi"
            case .card: "credit-card"
            case .license: "award"
            case .note: "file-text"
            case .password: "lock"
            }
        case .tag: nil
        }
    }

    var showsCategoryFallbackInList: Bool {
        switch self {
        case .all, .favorites, .tag: true
        case .template: false
        }
    }

    var directNewItemCategory: ItemCategory? {
        switch self {
        case .template(let category): category
        case .all, .favorites, .tag: nil
        }
    }

    func includes(_ card: Card) -> Bool {
        switch self {
        case .all: true
        case .favorites: card.favorite
        case .template(let category): card.itemCategory.visibleTemplateCategories.contains(category)
        case .tag(let tag): card.tags?.contains(tag) == true
        }
    }
}
