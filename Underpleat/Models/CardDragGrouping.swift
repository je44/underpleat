import Foundation

/// Eligibility for long-press drag grouping only. Editor-selected identity links
/// (`linkedIdentityIDs`) describe a separate relationship and never use this policy.
enum CardDragGrouping {
    enum Key: Equatable {
        case phoneRegion(String)
        case provider(ItemCategory, String)
        case serviceWebsite(ItemCategory, String)
        case category(ItemCategory)
    }

    enum Rejection: Equatable {
        case differentCategory
        case missingPhoneRegion
        case differentPhoneRegion
        case missingProvider
        case differentProvider
        case missingServiceWebsite
        case differentServiceWebsite
        case unsupportedCategory
        case linkedGroup

        var messageKey: String {
            switch self {
            case .differentCategory: "list.manual.same_category_only"
            case .missingPhoneRegion: "list.manual.phone_region_required"
            case .differentPhoneRegion: "list.manual.same_phone_region_only"
            case .missingProvider: "list.manual.provider_required"
            case .differentProvider: "list.manual.same_provider_only"
            case .missingServiceWebsite: "list.manual.service_website_required"
            case .differentServiceWebsite: "list.manual.same_service_website_only"
            case .unsupportedCategory: "list.manual.unsupported_category"
            case .linkedGroup: "list.manual.editor_links_only"
            }
        }
    }

    static func key(for card: Card) -> Key? {
        switch card.itemCategory {
        case .phone:
            guard let region = card.phoneRegion else { return nil }
            return .phoneRegion(region.id)
        case .email, .subscription, .social:
            guard case .preset(let id) = card.provider,
                  let kind = card.itemCategory.providerKind,
                  ProviderCatalog.option(id, for: kind) != nil else { return nil }
            return .provider(card.itemCategory, id)
        case .login, .license:
            guard let website = serviceWebsite(for: card) else { return nil }
            return .serviceWebsite(card.itemCategory, website)
        case .card, .identity:
            // A network logo, card title, or document number cannot identify an issuer.
            return nil
        case .wifi, .note, .password:
            return .category(card.itemCategory)
        }
    }

    static func rejection(for card: Card, target: Card) -> Rejection? {
        guard card.itemCategory == target.itemCategory else { return .differentCategory }
        let sourceKey = key(for: card)
        let targetKey = key(for: target)
        guard let sourceKey, let targetKey else {
            switch card.itemCategory {
            case .phone: return .missingPhoneRegion
            case .login, .license: return .missingServiceWebsite
            case .card, .identity: return .unsupportedCategory
            default: return .missingProvider
            }
        }
        guard sourceKey == targetKey else {
            switch card.itemCategory {
            case .phone: return .differentPhoneRegion
            case .login, .license: return .differentServiceWebsite
            default: return .differentProvider
            }
        }
        return nil
    }

    static func isValidGroup(_ members: [Card]) -> Bool {
        guard members.count >= 2, let first = members.first, let firstKey = key(for: first) else { return false }
        return members.dropFirst().allSatisfy { key(for: $0) == firstKey }
    }

    /// Compare explicit URL fields only. Conflicting hosts, invalid URLs, and
    /// absent URLs have no usable identity. Never guess from an account email,
    /// title, icon, parent domain, or another card linked through the editor.
    private static func serviceWebsite(for card: Card) -> String? {
        let urls = card.allFields.filter { $0.kind == .url }
            .map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !urls.isEmpty else { return nil }
        var websites: Set<String> = []
        for raw in urls {
            let input = raw.contains("://") ? raw : "https://" + raw
            guard !raw.contains("\\"),
                  let url = URLComponents(string: input),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  url.user == nil, url.password == nil, url.url != nil,
                  var host = url.host?.lowercased(), !host.isEmpty else { return nil }
            // A trailing DNS root dot does not change the host. Keep subdomains
            // and non-default ports distinct, including separate hosted services.
            if host.hasSuffix(".") { host.removeLast() }
            guard !host.isEmpty, !host.hasPrefix("."), !host.contains("..") else { return nil }
            let defaultPort = scheme == "http" ? 80 : 443
            if let port = url.port {
                guard (1...65535).contains(port) else { return nil }
                if port != defaultPort { host += ":\(port)" }
            }
            websites.insert(host)
        }
        return websites.count == 1 ? websites.first : nil
    }
}
