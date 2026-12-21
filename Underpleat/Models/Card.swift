import Foundation

struct PrimaryFieldSpec: Equatable {
    let kind: FieldKind
    let label: String
    let isSecret: Bool
    let required: Bool

    init(kind: FieldKind, label: String? = nil, isSecret: Bool = false, required: Bool = true) {
        self.kind = kind
        self.label = label ?? kind.title
        self.isSecret = isSecret || kind.isAlwaysSecret
        self.required = required
    }

    func makeField() -> CardField {
        CardField(kind: kind, customLabel: label, isSecret: isSecret)
    }
}

enum SidebarGroup: String, CaseIterable, Identifiable {
    case identities
    case services
    case vault

    var id: Self { self }

    var title: String {
        switch self {
        case .identities: L10n.text("workspace.identities")
        case .services: L10n.text("card.accounts_services")
        case .vault: L10n.text("card.assets_notes")
        }
    }

    var categories: [ItemCategory] {
        switch self {
        case .identities: [.phone, .email, .identity]
        case .services: [.login, .subscription, .social, .wifi]
        case .vault: [.card, .license, .note, .password]
        }
    }
}

enum ItemCategory: String, CaseIterable, Codable, Identifiable {
    case phone, email, identity
    case login, subscription, social, wifi
    case card, license, note, password

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "ai" {
            self = .subscription
            return
        }
        guard let decoded = ItemCategory(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown ItemCategory: \(raw)")
        }
        self = decoded
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .phone: L10n.text("card.phone_2")
        case .email: L10n.text("card.email_2")
        case .identity: L10n.text("card.identity")
        case .login: L10n.text("card.login")
        case .subscription: L10n.text("card.subscriptions")
        case .social: L10n.text("card.social")
        case .wifi: "Wi-Fi"
        case .card: L10n.text("card.bank_card")
        case .license: L10n.text("card.software_license")
        case .note: L10n.text("card.secure_note")
        case .password: L10n.text("card.password_3")
        }
    }

    var titlePlaceholder: String {
        switch self {
        case .phone: L10n.text("card.e_g_personal_phone_work")
        case .email: L10n.text("card.e_g_work_gmail_personal")
        case .identity: L10n.text("card.e_g_passport_national_id")
        case .login: L10n.text("card.e_g_github_apple_account")
        case .subscription: L10n.text("card.e_g_subscriptions")
        case .social: L10n.text("card.e_g_instagram_x_twitter")
        case .wifi: L10n.text("card.e_g_home_5ghz_office")
        case .card: L10n.text("card.bank_card_title_example")
        case .license: L10n.text("card.e_g_cleanshot_x_surge")
        case .note: L10n.text("card.e_g_recovery_codes_safe")
        case .password: L10n.text("card.e_g_router_admin_archive")
        }
    }

    var symbol: String {
        switch self {
        case .phone: "iphone"
        case .email: "envelope"
        case .identity: "person.text.rectangle"
        case .login: "key"
        case .subscription: "receipt"
        case .social: "person.2"
        case .wifi: "wifi"
        case .card: "creditcard"
        case .license: "rosette"
        case .note: "doc.text"
        case .password: "lock"
        }
    }

    var isIdentity: Bool { self == .phone || self == .email }

    /// Sidebar template categories that display this card (Email accounts also appear under Login).
    var visibleTemplateCategories: [ItemCategory] {
        self == .email ? [.email, .login] : [self]
    }

    var providerKind: CardKind? {
        switch self {
        case .email: .email
        case .social: .social
        case .subscription: .ai
        default: nil
        }
    }

    /// The legacy kind remains in the encrypted format for full backwards compatibility.
    var legacyKind: CardKind {
        switch self {
        case .phone: .phone
        case .email: .email
        case .social, .login: .social
        case .subscription: .ai
        case .wifi: .wifi
        case .identity, .card, .license, .note, .password: .other
        }
    }

    var primarySectionTitle: String {
        switch self {
        case .phone: L10n.text("card.phone_number")
        case .email: L10n.text("card.email_credentials")
        case .identity: L10n.text("card.identity_details")
        case .login: L10n.text("card.login_details")
        case .subscription: L10n.text("card.account_credentials")
        case .social: L10n.text("card.social_login")
        case .wifi: L10n.text("card.network_settings")
        case .card: L10n.text("card.card_details")
        case .license: L10n.text("card.license_details")
        case .note: L10n.text("card.secure_note")
        case .password: L10n.text("card.password_2")
        }
    }

    /// Core fields rendered in the top card with fixed type (cannot be mutated into unrelated kinds).
    var primaryFieldSpecs: [PrimaryFieldSpec] {
        switch self {
        case .phone:
            [PrimaryFieldSpec(kind: .phone, label: L10n.text("card.phone_number"))]
        case .email:
            [
                PrimaryFieldSpec(kind: .email),
                PrimaryFieldSpec(kind: .password)
            ]
        case .identity:
            [
                PrimaryFieldSpec(kind: .custom, label: L10n.text("card.full_name")),
                PrimaryFieldSpec(kind: .custom, label: L10n.text("card.document_number"), isSecret: true)
            ]
        case .login:
            [
                PrimaryFieldSpec(kind: .username),
                PrimaryFieldSpec(kind: .password)
            ]
        case .subscription:
            [
                PrimaryFieldSpec(kind: .email, label: L10n.text("card.account_email"), required: false),
                PrimaryFieldSpec(kind: .password, required: false)
            ]
        case .social:
            [
                PrimaryFieldSpec(kind: .username),
                PrimaryFieldSpec(kind: .password)
            ]
        case .wifi:
            [
                PrimaryFieldSpec(kind: .ssid),
                PrimaryFieldSpec(kind: .password, required: false)
            ]
        case .card:
            [
                PrimaryFieldSpec(kind: .custom, label: L10n.text("card.cardholder")),
                PrimaryFieldSpec(kind: .custom, label: L10n.text("card.card_number"), isSecret: true),
                PrimaryFieldSpec(kind: .date, label: L10n.text("card.expiry_date"), required: false),
                PrimaryFieldSpec(kind: .password, label: L10n.text("card.security_code"), required: false)
            ]
        case .license:
            [
                PrimaryFieldSpec(kind: .username, label: L10n.text("card.email_username_phone"), required: false),
                PrimaryFieldSpec(kind: .password, label: L10n.text("card.license_key")),
                PrimaryFieldSpec(kind: .custom, label: L10n.text("card.order_purchase_record"), required: false),
                PrimaryFieldSpec(kind: .url, label: L10n.text("card.download_portal_url"), required: false)
            ]
        case .note:
            [PrimaryFieldSpec(kind: .note)]
        case .password:
            [PrimaryFieldSpec(kind: .password)]
        }
    }

    var supplementarySectionTitle: String {
        switch self {
        case .phone: L10n.text("card.carrier_account_notes")
        default: L10n.text("card.additional_info")
        }
    }

    /// Allowed supplementary field kinds for the bottom section — prevents conflicting with the top primary card.
    var allowedSupplementaryKinds: [FieldKind] {
        switch self {
        case .phone:
            [.url, .username, .password, .securityQuestion, .oneTimePassword, .note, .custom]
        case .email:
            [.url, .username, .password, .phone, .oneTimePassword, .securityQuestion, .note, .custom]
        case .identity:
            [.email, .phone, .date, .url, .note, .custom]
        case .login, .subscription, .social:
            [.url, .email, .username, .phone, .oneTimePassword, .securityQuestion, .note, .custom]
        case .wifi:
            [.url, .username, .password, .note, .custom]
        case .card:
            [.url, .phone, .password, .securityQuestion, .note, .custom]
        case .license:
            [.email, .phone, .username, .date, .url, .password, .note, .custom]
        case .note:
            [.url, .date, .custom, .password]
        case .password:
            [.username, .email, .url, .oneTimePassword, .note, .custom]
        }
    }

    var defaultSupplementaryKind: FieldKind {
        allowedSupplementaryKinds.first ?? .note
    }

    func blankSections() -> [CardSection] {
        [CardSection(title: primarySectionTitle, fields: primaryFieldSpecs.map { $0.makeField() })]
    }
}

enum CardKind: String, CaseIterable, Codable, Identifiable {
    case phone, email, social, ai, wifi, other

    var id: Self { self }
    var isIdentity: Bool { self == .phone || self == .email }

    var symbol: String {
        switch self {
        case .phone: "iphone"
        case .email: "envelope"
        case .social: "person.2"
        case .ai: "sparkles"
        case .wifi: "wifi"
        case .other: "rectangle.on.rectangle"
        }
    }

    var initialFields: [FieldKind] {
        switch self {
        case .phone: [.phone]
        case .email: [.email, .password]
        case .social, .ai: [.username, .password, .url]
        case .wifi: [.ssid, .password]
        case .other: [.custom]
        }
    }
}

enum FieldKind: String, CaseIterable, Codable, Identifiable {
    case label, username, password, email, phone, url, ssid
    case securityQuestion, securityAnswer, note, custom
    case oneTimePassword, date

    var id: Self { self }
    var title: String {
        switch self {
        case .label: L10n.text("card.label")
        case .username: L10n.text("card.username")
        case .password: L10n.text("card.password")
        case .email: L10n.text("card.email")
        case .phone: L10n.text("card.phone")
        case .url: L10n.text("card.website")
        case .ssid: L10n.text("card.network_name")
        case .securityQuestion: L10n.text("card.security_question")
        case .securityAnswer: L10n.text("card.security_answer")
        case .note: L10n.text("card.notes")
        case .custom: L10n.text("card.text")
        case .oneTimePassword: L10n.text("card.one_time_password")
        case .date: L10n.text("card.date")
        }
    }

    var pickerTitle: String {
        switch self {
        case .securityQuestion: L10n.text("card.security_q_a")
        default: title
        }
    }

    var isAlwaysSecret: Bool { self == .password || self == .securityAnswer || self == .oneTimePassword }
    var isDefaultMasked: Bool { isAlwaysSecret || self == .securityQuestion }
    var isSearchable: Bool { !isDefaultMasked }
    var isMonospacedValue: Bool { self == .password || self == .oneTimePassword }
}

struct CardField: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: FieldKind
    var customLabel = ""
    var value = ""
    var isSecret: Bool

    init(kind: FieldKind, customLabel: String = "", value: String = "", isSecret: Bool? = nil) {
        self.kind = kind
        self.customLabel = customLabel
        self.value = value
        self.isSecret = kind.isAlwaysSecret || (isSecret ?? false)
    }

    var label: String {
        customLabel.isEmpty ? kind.title : customLabel
    }

    var concealed: Bool { isSecret || kind.isAlwaysSecret }
    var isSensitiveMasked: Bool { concealed || kind.isDefaultMasked }
}

struct CardSection: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var fields: [CardField]

    init(id: UUID = UUID(), title: String, fields: [CardField] = []) {
        self.id = id
        self.title = title
        self.fields = fields
    }
}

struct CardAttachment: Identifiable, Codable, Equatable {
    static let maxFileSizeBytes = 2 * 1024 * 1024 // 2 MB

    enum BadgeTone: Equatable {
        case text, pdf, image, generic
    }

    enum LoadError: Error, Equatable {
        case notRegularFile
        case fileTooLarge(filename: String, actualBytes: Int)
        case readFailed(filename: String)
    }

    var id = UUID()
    var filename: String
    var data: Data
    var addedAt = Date()

    var byteCount: Int { data.count }

    var fileExtension: String {
        URL(fileURLWithPath: filename).pathExtension.lowercased()
    }

    var badgeText: String {
        let ext = fileExtension.uppercased()
        if ext.isEmpty { return "FILE" }
        return String(ext.prefix(4))
    }

    var badgeTone: BadgeTone {
        switch fileExtension {
        case "txt", "md", "json", "conf", "ovpn", "asc", "pem", "lic", "plist", "csv", "xml", "yaml", "yml", "key", "pub":
            return .text
        case "pdf":
            return .pdf
        case "png", "jpg", "jpeg", "webp", "heic", "gif", "tiff":
            return .image
        default:
            return .generic
        }
    }

    var formattedSize: String {
        Self.formatBytes(byteCount)
    }

    /// Plain-text preview for recovery-code and config files; nil for binary files.
    var previewText: String? {
        guard data.count <= 512 * 1024 else { return nil }
        let knownText = badgeTone == .text
        if !knownText && !fileExtension.isEmpty { return nil }
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        }
        return String(format: "%.2f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    static func load(from url: URL) throws -> CardAttachment {
        let name = url.lastPathComponent.isEmpty ? "backup" : url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        if values?.isRegularFile == false {
            throw LoadError.notRegularFile
        }
        if let size = values?.fileSize, size > maxFileSizeBytes {
            throw LoadError.fileTooLarge(filename: name, actualBytes: size)
        }
        let payload: Data
        do {
            payload = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw LoadError.readFailed(filename: name)
        }
        if payload.count > maxFileSizeBytes {
            throw LoadError.fileTooLarge(filename: name, actualBytes: payload.count)
        }
        return CardAttachment(filename: name, data: payload, addedAt: Date())
    }
}

/// macOS Finder's seven standard adaptive color tag slots.
enum TagColor: String, Codable, CaseIterable, Hashable, Sendable {
    case red, orange, yellow, green, blue, purple, gray

    static let defaultColor: TagColor = .gray

    var title: String {
        L10n.text("tag.color.\(rawValue)")
    }
}

struct Card: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: CardKind
    var title = ""
    var symbolName: String
    var fields: [CardField]
    var linkedIdentityIDs: [UUID] = []
    var note = ""
    var favorite = false
    /// Sub-second Unix timestamp kept as TimeInterval because VaultCrypto uses whole-second ISO-8601 for Date.
    var favoritedAt: TimeInterval?
    var createdAt = Date()
    var updatedAt = Date()
    var sortIndex = 0
    var phoneRegionID: String?
    var phoneBalance: String?
    var phoneExpiry: PhoneExpiry?
    var subscriptionExpiry: PhoneExpiry?
    var subscriptionBilling: SubscriptionBilling?
    var provider: CardProvider?
    var bankCardType: BankCardType?
    var template: ItemCategory?
    var sections: [CardSection]?
    var tags: [String]?
    /// macOS Finder-style color tag assignments keyed by tag name; optional for backward compatibility with existing vaults.
    var tagColors: [String: TagColor]?
    /// Encrypted backup file copies stored inside the vault; optional for backward compatibility with existing vaults.
    var attachments: [CardAttachment]?
    /// Long-press drag grouping only; separate from editor-selected `linkedIdentityIDs`.
    /// Optional for backward compatibility with existing vaults.
    var manualGroupID: UUID?
    var manualGroupIsCover: Bool?
    var manualGroupOrder: Int?

    init(kind: CardKind) {
        self.kind = kind
        symbolName = kind.symbol
        fields = kind.initialFields.map { CardField(kind: $0) }
    }

    var itemCategory: ItemCategory {
        if let template { return template }
        switch kind {
        case .phone: return .phone
        case .email: return .email
        case .social: return .social
        case .ai: return .subscription
        case .wifi: return .wifi
        case .other: return .note
        }
    }

    var isIdentityCard: Bool { itemCategory.isIdentity || kind.isIdentity }
    var backupAttachments: [CardAttachment] { attachments ?? [] }

    var normalizedTags: [String] {
        guard let tags else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for raw in tags {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    func tagColor(for tag: String, fallback palette: [String: TagColor] = [:]) -> TagColor {
        tagColors?[tag] ?? palette[tag] ?? .defaultColor
    }

    /// Up to `limit` distinct tag colors in tag order, matching macOS Finder's list-row dot cluster.
    func resolvedTagColors(using palette: [String: TagColor] = [:], limit: Int = 3) -> [TagColor] {
        guard limit > 0 else { return [] }
        var seen = Set<TagColor>()
        var colors: [TagColor] = []
        for tag in normalizedTags {
            let color = tagColor(for: tag, fallback: palette)
            if seen.insert(color).inserted {
                colors.append(color)
                if colors.count == limit { break }
            }
        }
        return colors
    }

    /// Resolves canonical vault-wide color per tag; newest `updatedAt` wins on conflict (e.g. merged backup imports).
    static func tagColorPalette(from cards: [Card]) -> [String: TagColor] {
        var resolved: [String: (color: TagColor, updatedAt: Date, cardID: String)] = [:]
        for card in cards {
            guard let colors = card.tagColors, !colors.isEmpty else { continue }
            let activeTags = Set(card.normalizedTags)
            let cardID = card.id.uuidString
            for (tag, color) in colors where activeTags.contains(tag) {
                if let existing = resolved[tag] {
                    if card.updatedAt > existing.updatedAt ||
                        (card.updatedAt == existing.updatedAt && cardID > existing.cardID) {
                        resolved[tag] = (color, card.updatedAt, cardID)
                    }
                } else {
                    resolved[tag] = (color, card.updatedAt, cardID)
                }
            }
        }
        return resolved.mapValues(\.color)
    }

    /// Prunes stale color keys not present in `normalizedTags` and normalizes empty maps/arrays to `nil`.
    mutating func normalizeTagsAndColors(inheriting palette: [String: TagColor] = [:]) {
        let cleaned = normalizedTags
        tags = cleaned.isEmpty ? nil : cleaned
        guard !cleaned.isEmpty else {
            tagColors = nil
            return
        }
        var nextColors: [String: TagColor] = [:]
        for tag in cleaned {
            if let explicit = tagColors?[tag] {
                nextColors[tag] = explicit
            } else if let inherited = palette[tag] {
                nextColors[tag] = inherited
            }
        }
        tagColors = nextColors.isEmpty ? nil : nextColors
    }

    /// Synchronizes tag color assignments across cards. Explicit overrides (e.g. from a freshly saved card) take precedence.
    static func synchronizeTagColors(
        in cards: [Card],
        overrides: [String: TagColor] = [:]
    ) -> [Card] {
        var palette = tagColorPalette(from: cards)
        for (tag, color) in overrides {
            palette[tag] = color
        }
        guard !palette.isEmpty else { return cards }
        return cards.map { card in
            let activeTags = card.normalizedTags
            guard !activeTags.isEmpty else { return card }
            var updated = card
            var nextColors = card.tagColors ?? [:]
            var changed = false
            for tag in activeTags {
                if let canonical = palette[tag], nextColors[tag] != canonical {
                    nextColors[tag] = canonical
                    changed = true
                }
            }
            let activeSet = Set(activeTags)
            let filtered = nextColors.filter { activeSet.contains($0.key) }
            if filtered.count != nextColors.count {
                nextColors = filtered
                changed = true
            }
            if changed {
                updated.tagColors = nextColors.isEmpty ? nil : nextColors
            }
            return updated
        }
    }

    /// Identity categories this card is allowed to link to.
    var allowedLinkedIdentityCategories: Set<ItemCategory> {
        itemCategory == .phone ? [.email] : [.phone, .email]
    }

    func canLink(to target: Card) -> Bool {
        target.id != id && allowedLinkedIdentityCategories.contains(target.itemCategory)
    }

    /// Primary email address stored on an `.email` identity card.
    var primaryEmailAddress: String? {
        guard itemCategory == .email else { return nil }
        for field in allFields where field.kind == .email {
            let trimmed = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// First non-empty password field stored on this card.
    var primaryPasswordField: CardField? {
        allFields.first { field in
            field.kind == .password && !field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// First linked `.email` identity card carrying an address (matches editor auto-fill precedence).
    func linkedPrimaryEmailCard(in cardsByID: [UUID: Card]) -> Card? {
        guard itemCategory != .email else { return nil }
        for linkedID in linkedIdentityIDs {
            if let linked = cardsByID[linkedID], linked.primaryEmailAddress != nil {
                return linked
            }
        }
        return nil
    }

    /// Linked `.email` identity card that serves as the login credential source for a subscription
    /// when this card has no conflicting primary email address.
    func credentialSourceEmailCard(in cardsByID: [UUID: Card]) -> Card? {
        guard itemCategory == .subscription,
              let linked = linkedPrimaryEmailCard(in: cardsByID),
              let linkedEmail = linked.primaryEmailAddress else { return nil }
        let primaryEmail = allFields.first(where: { $0.kind == .email })?
            .value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if primaryEmail.isEmpty || primaryEmail.caseInsensitiveCompare(linkedEmail) == .orderedSame {
            return linked
        }
        return nil
    }

    /// Non-secret identifying fields shown read-only when this card appears as a linked item on another card's detail page.
    var linkedDisplayFields: [CardField] {
        let fields = allFields
        let primaryKinds: Set<FieldKind> = [.username, .email, .phone, .ssid, .url]
        var primaryMatches: [CardField] = []
        var customMatches: [CardField] = []
        for field in fields {
            guard !field.isSensitiveMasked,
                  !field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if primaryKinds.contains(field.kind) {
                primaryMatches.append(field)
            } else if field.kind == .custom {
                customMatches.append(field)
            }
        }
        return primaryMatches.isEmpty ? customMatches : primaryMatches
    }

    var monogramText: String {
        if itemCategory == .phone, let region = phoneRegion {
            return region.flag
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first {
            return String(first).uppercased()
        }
        return String(itemCategory.title.prefix(1)).uppercased()
    }

    static let removedPhoneFieldLabels: Set<String> = [
        "Carrier / Plan", "電信商 / 方案", "运营商 / 套餐",
        "SIM PIN", "SIM PIN 碼", "SIM PIN 码"
    ]

    /// Reading a legacy card never mutates it. Stable IDs keep opening the editor clean.
    var contentSections: [CardSection] {
        var result = sections ?? (fields.isEmpty ? [] : [
            CardSection(id: legacyID(0x31), title: itemCategory.primarySectionTitle, fields: fields)
        ])
        if itemCategory == .phone {
            result = result.compactMap { section in
                let kept = section.fields.filter { !Self.removedPhoneFieldLabels.contains($0.customLabel.trimmingCharacters(in: .whitespacesAndNewlines)) }
                guard !kept.isEmpty else { return nil }
                return CardSection(id: section.id, title: section.title, fields: kept)
            }
        }
        if !note.isEmpty, !result.flatMap(\.fields).contains(where: { $0.kind == .note && $0.value == note }) {
            var field = CardField(kind: .note, value: note)
            field.id = legacyID(0x33)
            result.append(CardSection(id: legacyID(0x32), title: FieldKind.note.title, fields: [field]))
        }
        return result
    }

    /// The bank card template fixes the number immediately after the cardholder.
    /// Use its position, since labels in saved vaults may be in another language.
    var bankCardNumberField: CardField? {
        guard itemCategory == .card else { return nil }
        let primary = sections?.first?.fields ?? fields
        guard primary.count >= 2, primary[0].kind == .custom, primary[1].kind == .custom else { return nil }
        return primary[1]
    }

    var bankCardExpiryField: CardField? {
        guard itemCategory == .card else { return nil }
        return (sections?.first?.fields ?? fields).first { $0.kind == .date }
    }

    var allFields: [CardField] {
        if itemCategory != .phone, note.isEmpty {
            if let sections {
                return sections.count == 1 ? sections[0].fields : sections.flatMap(\.fields)
            }
            return fields
        }
        return contentSections.flatMap(\.fields)
    }

    static func blank(category: ItemCategory) -> Card {
        var card = Card(kind: category.legacyKind)
        card.template = category
        card.symbolName = category.symbol
        card.sections = category.blankSections()
        card.fields = card.allFields
        return card
    }

    private func legacyID(_ discriminator: UInt8) -> UUID {
        var bytes = id.uuid
        bytes.15 ^= discriminator
        return UUID(uuid: bytes)
    }

    var phoneRegion: PhoneRegion? {
        guard itemCategory == .phone || kind == .phone, let phoneRegionID else { return nil }
        return PhoneRegion.find(phoneRegionID)
    }

    var expiryKind: PhoneExpiry.Kind? {
        switch itemCategory {
        case .phone: .phoneKeepAlive
        case .subscription: .subscription
        default: nil
        }
    }

    var renewalExpiry: PhoneExpiry? {
        get {
            switch itemCategory {
            case .phone: phoneExpiry
            case .subscription: subscriptionExpiry
            default: nil
            }
        }
        set {
            switch itemCategory {
            case .phone: phoneExpiry = newValue
            case .subscription: subscriptionExpiry = newValue
            default: break
            }
        }
    }

    var bankIssuer: BankIssuer? {
        guard itemCategory == .card, case .preset(let id) = provider else { return nil }
        return BankIssuer.find(id)
    }

    var providerName: String? {
        if let bankIssuer { return bankIssuer.displayName }
        guard let provider else { return nil }
        let catalogKind = itemCategory.providerKind ?? kind
        return provider.name(for: catalogKind)
    }

    func listSummary(privacy: VaultPrivacy, showCategoryFallback: Bool = false) -> String? {
        if privacy == .masked && VaultPrivacy.maskAllFields {
            if itemCategory == .card { return showCategoryFallback ? itemCategory.title : nil }
            if let providerName, !providerName.isEmpty, providerName != title {
                return providerName
            }
            return showCategoryFallback ? itemCategory.title : nil
        }

        if itemCategory == .card, let providerName, !providerName.isEmpty, providerName != title {
            return providerName
        }

        // Single-pass priority scan over fields (username > email > phone > ssid > url).
        var bestPriority = Int.max
        var bestField: CardField?
        var bestURLHost: String?
        for field in allFields where !field.isSensitiveMasked {
            let priority: Int
            switch field.kind {
            case .username: priority = 0
            case .email: priority = 1
            case .phone: priority = 2
            case .ssid: priority = 3
            case .url: priority = 4
            default: continue
            }
            guard priority < bestPriority else { continue }
            let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            if field.kind == .url {
                let url = URLComponents(string: value.contains("://") ? value : "https://" + value)
                guard let host = url?.host, !host.isEmpty else { continue }
                bestURLHost = host
            }
            bestPriority = priority
            bestField = field
            if priority == 0 { break }
        }
        if let bestField {
            let summaryValue: String?
            if bestField.kind == .phone && itemCategory == .phone {
                summaryValue = localPhoneNumber(for: bestField)
            } else if bestField.kind == .url {
                summaryValue = bestURLHost
            } else {
                summaryValue = displayValue(for: bestField)
            }
            if itemCategory == .subscription, let billing = subscriptionBilling {
                if let summaryValue, !summaryValue.isEmpty {
                    return "\(billing.formattedPerCycle) · \(summaryValue)"
                }
                return billing.formattedPerCycle
            }
            return summaryValue
        }
        if itemCategory == .subscription, let billing = subscriptionBilling {
            if let providerName, !providerName.isEmpty, providerName != title {
                return "\(billing.formattedPerCycle) · \(providerName)"
            }
            return billing.formattedPerCycle
        }
        if let providerName, !providerName.isEmpty, providerName != title {
            return providerName
        }
        return showCategoryFallback ? itemCategory.title : nil
    }

    /// Returns the phone number body without region name or country calling prefix.
    func localPhoneNumber(for field: CardField) -> String {
        let raw = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = phoneRegion?.prefix, !prefix.isEmpty else { return raw }
        let normalized = raw.hasPrefix("＋") ? "+" + raw.dropFirst() : raw
        if normalized.hasPrefix(prefix) {
            let stripped = normalized.dropFirst(prefix.count)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-")))
            if !stripped.isEmpty { return stripped }
        }
        return raw
    }

    func displayValue(for field: CardField) -> String {
        if bankCardExpiryField?.id == field.id { return BankCardInput.expiry.display(field.value) }
        guard field.kind == .phone, let phoneRegion else { return field.value }
        let number = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !number.isEmpty, !number.hasPrefix("+"), !number.hasPrefix("＋") else { return field.value }
        return "\(phoneRegion.prefix) \(number)"
    }

    func matches(_ query: String, privacy: VaultPrivacy) -> Bool {
        if query.isEmpty || title.localizedStandardContains(query)
            || phoneRegion?.subtitle.localizedStandardContains(query) == true {
            return true
        }
        if itemCategory == .card {
            if privacy == .masked && VaultPrivacy.maskAllFields { return false }
            if bankIssuer?.matches(query) == true || bankCardType?.title.localizedStandardContains(query) == true {
                return true
            }
        }
        if case .preset = provider, providerName?.localizedStandardContains(query) == true { return true }
        if privacy == .masked && VaultPrivacy.maskAllFields { return false }
        if itemCategory == .subscription, let billing = subscriptionBilling,
           billing.currencyCode.localizedStandardContains(query)
            || billing.formattedCharge.localizedStandardContains(query)
            || billing.cycle.title.localizedStandardContains(query) {
            return true
        }
        return providerName?.localizedStandardContains(query) == true || allFields.contains { field in
            field.kind.isSearchable && !field.isSensitiveMasked && (
                field.value.localizedStandardContains(query) || displayValue(for: field).localizedStandardContains(query)
            )
        }
    }

    static func defaultSortOrder(_ lhs: Card, _ rhs: Card) -> Bool {
        if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }

    static func allItemsSortOrder(_ lhs: Card, _ rhs: Card) -> Bool {
        if lhs.favorite != rhs.favorite { return lhs.favorite }
        if lhs.favorite {
            switch (lhs.favoritedAt, rhs.favoritedAt) {
            case let (l?, r?) where l != r:
                return l < r
            case (nil, _?):
                return true
            case (_?, nil):
                return false
            default:
                break
            }
        }
        return defaultSortOrder(lhs, rhs)
    }

    static func nextFavoritedAt(existing cards: [Card], now: TimeInterval = Date.now.timeIntervalSince1970) -> TimeInterval {
        let latest = cards.compactMap { $0.favorite ? $0.favoritedAt : nil }.max()
        return latest.map { max(now, $0 + 0.001) } ?? now
    }
}
