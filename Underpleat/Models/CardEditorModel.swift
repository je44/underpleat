import Foundation
import Observation

/// An isolated draft for creating or editing a card.
/// Section 0 holds the category's fixed core fields; sections 1... hold optional supplementary fields.
@MainActor
@Observable
final class CardEditorModel {
    enum ValidationIssue: Equatable {
        case titleRequired
        case phoneRegionRequired
        case primaryFieldRequired(UUID)
        case invalidCardExpiry
        case sectionTitleRequired(UUID)
        case fieldLabelRequired(UUID)
        case locked

        var message: String {
            switch self {
            case .titleRequired: L10n.text("editor.enter_an_item_title")
            case .phoneRegionRequired: L10n.text("editor.select_a_region_country_code")
            case .primaryFieldRequired: L10n.text("editor.fill_in_required_fields")
            case .invalidCardExpiry: L10n.text("card.invalid_expiry")
            case .sectionTitleRequired: L10n.text("editor.name_every_section")
            case .fieldLabelRequired: L10n.text("editor.name_every_field")
            case .locked: L10n.text("editor.the_vault_is_locked")
            }
        }
    }

    private(set) var draft: Card
    private var baseline: Card
    let isNew: Bool
    private(set) var isInvalidated = false
    private(set) var linkedEmailSourceID: UUID?
    private var manualEmailBeforeLink: String?
    var attemptedSave = false
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onBeforeSave: (() -> Void)?

    init(card: Card, isNew: Bool, allCards: [Card] = []) {
        let palette = Card.tagColorPalette(from: allCards)
        let normalized = Self.normalized(card, tagPalette: palette)
        draft = normalized
        baseline = normalized
        self.isNew = isNew
        syncInitialLinkedEmailState(from: allCards)
    }

    var isDirty: Bool { !isInvalidated && draft != baseline }
    var canSave: Bool { !isInvalidated && validationIssues.isEmpty }

    var primaryFields: [CardField] {
        draft.sections?.first?.fields ?? []
    }

    private var linkedPrimaryEmailFieldID: UUID? {
        guard draft.itemCategory != .email else { return nil }
        return primaryFields.first(where: { $0.kind == .email })?.id
    }

    private var primaryPasswordFieldID: UUID? {
        primaryFields.first(where: { $0.kind == .password })?.id
    }

    func isFieldLockedByLinkedEmail(_ fieldID: UUID) -> Bool {
        linkedEmailSourceID != nil && fieldID == linkedPrimaryEmailFieldID
    }

    func isFieldFollowingLinkedEmailPassword(_ fieldID: UUID) -> Bool {
        guard draft.itemCategory != .email,
              linkedEmailSourceID != nil,
              fieldID == primaryPasswordFieldID,
              !isPrimaryFieldRequired(fieldID) else { return false }
        return true
    }

    func linkedEmailCard(in allCards: [Card]) -> Card? {
        guard let linkedEmailSourceID else { return nil }
        return allCards.first { $0.id == linkedEmailSourceID }
    }

    func linkableEmailCards(in allCards: [Card]) -> [Card] {
        guard linkedPrimaryEmailFieldID != nil else { return [] }
        return allCards.filter { draft.canLink(to: $0) && $0.primaryEmailAddress != nil }
    }

    func matchingUnlinkedEmailCard(in allCards: [Card]) -> Card? {
        guard linkedEmailSourceID == nil,
              let fieldID = linkedPrimaryEmailFieldID,
              let current = primaryFields.first(where: { $0.id == fieldID })?
                .value.trimmingCharacters(in: .whitespacesAndNewlines),
              !current.isEmpty else { return nil }
        return linkableEmailCards(in: allCards).first { card in
            guard let email = card.primaryEmailAddress else { return false }
            return email.caseInsensitiveCompare(current) == .orderedSame
        }
    }

    var supplementarySections: [CardSection] {
        guard let sections = draft.sections, sections.count > 1 else { return [] }
        return Array(sections.dropFirst())
    }

    func isPrimaryFieldRequired(_ fieldID: UUID) -> Bool {
        let specs = draft.itemCategory.primaryFieldSpecs
        guard let idx = primaryFields.firstIndex(where: { $0.id == fieldID }),
              specs.indices.contains(idx) else { return false }
        return specs[idx].required
    }

    var validationIssues: [ValidationIssue] {
        guard !isInvalidated else { return [.locked] }
        var issues: [ValidationIssue] = []
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.titleRequired)
        }
        if draft.itemCategory == .phone, draft.phoneRegion == nil {
            issues.append(.phoneRegionRequired)
        }
        let specs = draft.itemCategory.primaryFieldSpecs
        for (idx, field) in primaryFields.enumerated() where specs.indices.contains(idx) && specs[idx].required {
            if field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(.primaryFieldRequired(field.id))
            }
        }
        if let expiry = draft.bankCardExpiryField,
           (isNew || expiry.value != baseline.bankCardExpiryField?.value),
           !BankCardInput.isValidExpiry(expiry.value) {
            issues.append(.invalidCardExpiry)
        }
        for section in supplementarySections {
            if section.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(.sectionTitleRequired(section.id))
            }
            for field in section.fields where field.customLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(.fieldLabelRequired(field.id))
            }
        }
        return issues
    }

    func setTitle(_ title: String) {
        guard !isInvalidated, draft.title != title else { return }
        draft.title = title
        onChange?()
    }

    func setPhoneRegionID(_ regionID: String?) {
        guard !isInvalidated, draft.phoneRegionID != regionID else { return }
        let oldPrefix = draft.phoneRegionID.flatMap(PhoneRegion.find)?.currencyPrefix
        draft.phoneRegionID = regionID
        if let existing = draft.phoneBalance, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let amount = PhoneBalanceFormat.extractAmount(from: existing, knownPrefix: oldPrefix)
            let newRegion = regionID.flatMap(PhoneRegion.find)
            draft.phoneBalance = PhoneBalanceFormat.formatted(amount: amount, region: newRegion)
        }
        onChange?()
    }

    func setPhoneBalance(_ balance: String?) {
        let normalized = balance?.isEmpty == true ? nil : balance
        guard !isInvalidated, draft.phoneBalance != normalized else { return }
        draft.phoneBalance = normalized
        onChange?()
    }

    func setRenewalExpiry(_ expiry: PhoneExpiry?) {
        guard !isInvalidated, draft.renewalExpiry != expiry else { return }
        draft.renewalExpiry = expiry
        onChange?()
    }

    func setSubscriptionBilling(_ billing: SubscriptionBilling?) {
        guard !isInvalidated, draft.itemCategory == .subscription, draft.subscriptionBilling != billing else { return }
        draft.subscriptionBilling = billing
        onChange?()
    }

    func setBankCardType(_ type: BankCardType?) {
        guard !isInvalidated, draft.itemCategory == .card, draft.bankCardType != type else { return }
        draft.bankCardType = type
        onChange?()
    }

    func setProvider(_ provider: CardProvider?) {
        guard !isInvalidated, draft.provider != provider else { return }
        draft.provider = provider
        onChange?()
    }

    func toggleLinkedIdentity(_ identityID: UUID, allCards: [Card] = []) {
        guard !isInvalidated, !draft.allowedLinkedIdentityCategories.isEmpty, identityID != draft.id else { return }
        if let idx = draft.linkedIdentityIDs.firstIndex(of: identityID) {
            draft.linkedIdentityIDs.remove(at: idx)
        } else {
            draft.linkedIdentityIDs.append(identityID)
        }
        applyLinkedEmailBinding(from: allCards)
        onChange?()
    }

    func selectLinkedEmail(_ emailCardID: UUID?, allCards: [Card]) {
        guard !isInvalidated, linkedPrimaryEmailFieldID != nil else { return }
        if let emailCardID {
            guard emailCardID != draft.id,
                  let target = allCards.first(where: {
                      $0.id == emailCardID && draft.canLink(to: $0) && $0.primaryEmailAddress != nil
                  }) else { return }
            if let oldID = linkedEmailSourceID, oldID != target.id {
                draft.linkedIdentityIDs.removeAll { $0 == oldID }
            }
            draft.linkedIdentityIDs.removeAll { $0 == target.id }
            let cardsByID = Dictionary(allCards.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            if let firstEmailIdx = draft.linkedIdentityIDs.firstIndex(where: { cardsByID[$0]?.primaryEmailAddress != nil }) {
                draft.linkedIdentityIDs.insert(target.id, at: firstEmailIdx)
            } else {
                draft.linkedIdentityIDs.append(target.id)
            }
        } else if let oldID = linkedEmailSourceID {
            draft.linkedIdentityIDs.removeAll { $0 == oldID }
        } else {
            return
        }
        applyLinkedEmailBinding(from: allCards)
        onChange?()
    }

    func setTags(_ tags: [String]) {
        guard !isInvalidated else { return }
        var unique: [String] = []
        for tag in tags {
            let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !unique.contains(name) { unique.append(name) }
        }
        let nextTags: [String]? = unique.isEmpty ? nil : unique
        let activeSet = Set(unique)
        let prunedColors = (draft.tagColors ?? [:]).filter { activeSet.contains($0.key) }
        let nextColors: [String: TagColor]? = prunedColors.isEmpty ? nil : prunedColors
        guard draft.tags != nextTags || draft.tagColors != nextColors else { return }
        draft.tags = nextTags
        draft.tagColors = nextColors
        onChange?()
    }

    func addTag(_ raw: String, color: TagColor? = nil, existingPalette: [String: TagColor] = [:]) {
        guard !isInvalidated else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !trimmed.isEmpty else { return }
        var list = draft.tags ?? []
        let resolvedColor = color ?? draft.tagColors?[trimmed] ?? existingPalette[trimmed] ?? .defaultColor
        if list.contains(trimmed) {
            if draft.tagColors?[trimmed] != resolvedColor {
                setTagColor(resolvedColor, for: trimmed)
            }
            return
        }
        list.append(trimmed)
        var colors = draft.tagColors ?? [:]
        colors[trimmed] = resolvedColor
        draft.tags = list
        draft.tagColors = colors
        onChange?()
    }

    func setTagColor(_ color: TagColor, for tag: String) {
        guard !isInvalidated, draft.tags?.contains(tag) == true else { return }
        guard draft.tagColors?[tag] != color else { return }
        var colors = draft.tagColors ?? [:]
        colors[tag] = color
        draft.tagColors = colors
        onChange?()
    }

    func removeTag(_ tag: String) {
        var list = draft.tags ?? []
        list.removeAll { $0 == tag }
        setTags(list)
    }

    func addAttachment(_ attachment: CardAttachment) {
        guard !isInvalidated else { return }
        var list = draft.attachments ?? []
        list.append(attachment)
        draft.attachments = list
        onChange?()
    }

    func removeAttachment(_ attachmentID: UUID) {
        guard !isInvalidated, var list = draft.attachments else { return }
        let beforeCount = list.count
        list.removeAll { $0.id == attachmentID }
        guard list.count != beforeCount else { return }
        draft.attachments = list.isEmpty ? nil : list
        onChange?()
    }

    func setSectionTitle(_ title: String, sectionID: UUID) {
        guard !isInvalidated, let index = draft.sections?.firstIndex(where: { $0.id == sectionID }),
              index > 0, draft.sections?[index].title != title else { return }
        draft.sections?[index].title = title
        onChange?()
    }

    func setFieldLabel(_ label: String, fieldID: UUID) {
        updateField(fieldID) { $0.customLabel = label }
    }

    func setFieldValue(_ value: String, fieldID: UUID) {
        guard !isFieldLockedByLinkedEmail(fieldID) else { return }
        let stored: String
        if draft.bankCardNumberField?.id == fieldID {
            stored = BankCardInput.number.digits(in: value) ?? value
        } else if draft.bankCardExpiryField?.id == fieldID {
            stored = BankCardInput.expiry.display(value)
        } else {
            stored = value
        }
        updateField(fieldID) { $0.value = stored }
    }

    func setFieldKind(_ kind: FieldKind, fieldID: UUID) {
        guard !isInvalidated, let sections = draft.sections else { return }
        for sectionIndex in sections.indices {
            guard let fieldIndex = sections[sectionIndex].fields.firstIndex(where: { $0.id == fieldID }) else { continue }
            let before = sections[sectionIndex].fields[fieldIndex]
            guard before.kind != kind else { return }

            var updated = before
            if updated.customLabel == updated.kind.title { updated.customLabel = kind.title }
            updated.kind = kind
            updated.isSecret = kind.isAlwaysSecret || (!before.kind.isAlwaysSecret && kind != .securityQuestion && updated.isSecret)
            draft.sections?[sectionIndex].fields[fieldIndex] = updated

            let nextIndex = fieldIndex + 1
            if kind == .securityQuestion {
                let hasPairedAnswer = nextIndex < (draft.sections?[sectionIndex].fields.count ?? 0)
                    && draft.sections?[sectionIndex].fields[nextIndex].kind == .securityAnswer
                if !hasPairedAnswer {
                    let answer = CardField(kind: .securityAnswer, customLabel: FieldKind.securityAnswer.title)
                    draft.sections?[sectionIndex].fields.insert(answer, at: nextIndex)
                }
            } else if before.kind == .securityQuestion {
                if nextIndex < (draft.sections?[sectionIndex].fields.count ?? 0),
                   let nextField = draft.sections?[sectionIndex].fields[nextIndex],
                   nextField.kind == .securityAnswer,
                   nextField.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    draft.sections?[sectionIndex].fields.remove(at: nextIndex)
                }
            }

            synchronizeFields()
            onChange?()
            return
        }
    }

    func setFieldSecret(_ secret: Bool, fieldID: UUID) {
        updateField(fieldID) { $0.isSecret = secret || $0.kind.isAlwaysSecret }
    }

    @discardableResult
    func addSupplementaryField(to sectionID: UUID? = nil, kind: FieldKind? = nil) -> UUID? {
        guard !isInvalidated else { return nil }
        let chosenKind = kind ?? draft.itemCategory.defaultSupplementaryKind
        var newFields = [CardField(kind: chosenKind, customLabel: chosenKind.title)]
        if chosenKind == .securityQuestion {
            newFields.append(CardField(kind: .securityAnswer, customLabel: FieldKind.securityAnswer.title))
        }
        if let sectionID, let index = draft.sections?.firstIndex(where: { $0.id == sectionID }), index > 0 {
            draft.sections?[index].fields.append(contentsOf: newFields)
        } else if (draft.sections?.count ?? 0) > 1 {
            draft.sections?[1].fields.append(contentsOf: newFields)
        } else {
            let section = CardSection(title: draft.itemCategory.supplementarySectionTitle, fields: newFields)
            if draft.sections == nil { draft.sections = [] }
            draft.sections?.append(section)
        }
        synchronizeFields()
        onChange?()
        return newFields[0].id
    }

    func removeField(_ fieldID: UUID) {
        guard !isInvalidated, let sectionIndex = draft.sections?.firstIndex(where: { section in
            section.fields.contains { $0.id == fieldID }
        }), sectionIndex > 0,
        let fieldIndex = draft.sections?[sectionIndex].fields.firstIndex(where: { $0.id == fieldID }) else { return }

        if let fields = draft.sections?[sectionIndex].fields,
           fields[fieldIndex].kind == .securityQuestion,
           fieldIndex + 1 < fields.count,
           fields[fieldIndex + 1].kind == .securityAnswer {
            draft.sections?[sectionIndex].fields.removeSubrange(fieldIndex...(fieldIndex + 1))
        } else {
            draft.sections?[sectionIndex].fields.remove(at: fieldIndex)
        }
        if draft.sections?[sectionIndex].fields.isEmpty == true {
            draft.sections?.remove(at: sectionIndex)
        }
        synchronizeFields()
        onChange?()
    }

    @discardableResult
    func addSection() -> UUID? {
        guard !isInvalidated else { return nil }
        let kind = draft.itemCategory.defaultSupplementaryKind
        let section = CardSection(title: L10n.text("editor.new_section"), fields: [
            CardField(kind: kind, customLabel: kind.title)
        ])
        draft.sections?.append(section)
        synchronizeFields()
        onChange?()
        return section.id
    }

    func removeSection(_ sectionID: UUID) {
        guard !isInvalidated, let index = draft.sections?.firstIndex(where: { $0.id == sectionID }), index > 0 else { return }
        draft.sections?.remove(at: index)
        synchronizeFields()
        onChange?()
    }

    func saveDraft() -> Card? {
        onBeforeSave?()
        attemptedSave = true
        guard canSave else { return nil }
        var saved = draft
        saved.title = saved.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let balance = saved.phoneBalance?.trimmingCharacters(in: .whitespacesAndNewlines) {
            saved.phoneBalance = balance.isEmpty ? nil : balance
        }
        var cleanedSections: [CardSection] = []
        for (idx, section) in (saved.sections ?? []).enumerated() {
            var sec = section
            sec.title = sec.title.trimmingCharacters(in: .whitespacesAndNewlines)
            sec.fields = sec.fields.compactMap { rawField in
                var field = rawField
                field.customLabel = field.customLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                field.isSecret = field.isSecret || field.kind.isAlwaysSecret
                if idx == 0 && saved.itemCategory == .phone && field.kind == .phone {
                    field.value = saved.localPhoneNumber(for: field)
                }
                // Drop blank supplementary rows so saved items stay tidy.
                if idx > 0 && field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return nil
                }
                return field
            }
            if idx == 0 || !sec.fields.isEmpty {
                cleanedSections.append(sec)
            }
        }
        if saved.itemCategory != .subscription {
            saved.subscriptionBilling = nil
        } else if let billing = saved.subscriptionBilling {
            SubscriptionCurrency.rememberLastUsed(billing.currencyCode)
        }
        saved.sections = cleanedSections
        saved.fields = cleanedSections.flatMap(\.fields)
        saved.note = ""
        saved.normalizeTagsAndColors()
        return saved
    }

    func acceptSavedCard(_ card: Card) {
        guard !isInvalidated, card.id == draft.id else { return }
        baseline = Self.normalized(card)
        draft = baseline
        manualEmailBeforeLink = nil
        attemptedSave = false
        onChange?()
    }

    func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        linkedEmailSourceID = nil
        manualEmailBeforeLink = nil
        let empty = Card.blank(category: .note)
        baseline = empty
        draft = empty
        onChange?()
    }

    private func firstLinkedEmail(from allCards: [Card]) -> (id: UUID, email: String)? {
        let cardsByID = Dictionary(allCards.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for linkedID in draft.linkedIdentityIDs {
            if let email = cardsByID[linkedID]?.primaryEmailAddress {
                return (linkedID, email)
            }
        }
        return nil
    }

    private func syncInitialLinkedEmailState(from allCards: [Card]) {
        guard let fieldID = linkedPrimaryEmailFieldID,
              let field = primaryFields.first(where: { $0.id == fieldID }),
              let linked = firstLinkedEmail(from: allCards) else {
            linkedEmailSourceID = nil
            return
        }
        let current = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isEmpty || current.caseInsensitiveCompare(linked.email) == .orderedSame {
            linkedEmailSourceID = linked.id
        }
    }

    private func applyLinkedEmailBinding(from allCards: [Card]) {
        guard let fieldID = linkedPrimaryEmailFieldID,
              let fieldIndex = draft.sections?.first?.fields.firstIndex(where: { $0.id == fieldID }) else { return }

        if let linked = firstLinkedEmail(from: allCards) {
            if linkedEmailSourceID == nil {
                manualEmailBeforeLink = draft.sections?[0].fields[fieldIndex].value
            }
            linkedEmailSourceID = linked.id
            if draft.sections?[0].fields[fieldIndex].value != linked.email {
                draft.sections?[0].fields[fieldIndex].value = linked.email
                synchronizeFields()
            }
        } else if linkedEmailSourceID != nil {
            linkedEmailSourceID = nil
            if let restored = manualEmailBeforeLink {
                draft.sections?[0].fields[fieldIndex].value = restored
                synchronizeFields()
                manualEmailBeforeLink = nil
            }
        }
    }

    private func updateField(_ id: UUID, _ update: (inout CardField) -> Void) {
        guard !isInvalidated, let sections = draft.sections else { return }
        for sectionIndex in sections.indices {
            guard let fieldIndex = sections[sectionIndex].fields.firstIndex(where: { $0.id == id }) else { continue }
            let before = sections[sectionIndex].fields[fieldIndex]
            var field = before
            update(&field)
            guard field != before else { return }
            draft.sections?[sectionIndex].fields[fieldIndex] = field
            synchronizeFields()
            onChange?()
            return
        }
    }

    private func synchronizeFields() {
        draft.fields = draft.sections?.flatMap(\.fields) ?? []
        draft.note = ""
    }

    /// Splits a card's fields cleanly into section 0 (category core fields) + sections 1... (optional supplementary).
    private static func normalized(_ card: Card, tagPalette: [String: TagColor] = [:]) -> Card {
        var card = card
        card.normalizeTagsAndColors(inheriting: tagPalette)
        let category = card.itemCategory
        card.template = category

        let existingSections = card.contentSections
        let pool = existingSections.flatMap(\.fields)
        var consumedIDs = Set<UUID>()
        var primaryFields: [CardField] = []

        for spec in category.primaryFieldSpecs {
            let matchIndex = pool.firstIndex { field in
                guard !consumedIDs.contains(field.id) else { return false }
                if spec.kind == .custom {
                    return field.kind == .custom && (field.customLabel == spec.label || field.customLabel.isEmpty)
                }
                return field.kind == spec.kind
            } ?? pool.firstIndex { field in
                !consumedIDs.contains(field.id) && field.kind == spec.kind
            }

            if let idx = matchIndex {
                var matched = pool[idx]
                consumedIDs.insert(matched.id)
                if matched.customLabel.isEmpty { matched.customLabel = spec.label }
                matched.isSecret = matched.isSecret || spec.isSecret
                primaryFields.append(matched)
            } else {
                primaryFields.append(spec.makeField())
            }
        }

        let primarySectionID = existingSections.first?.id ?? UUID()
        let primarySection = CardSection(id: primarySectionID, title: category.primarySectionTitle, fields: primaryFields)

        var supplementary: [CardSection] = []
        for (idx, sec) in existingSections.enumerated() {
            let remaining = sec.fields.compactMap { raw -> CardField? in
                guard !consumedIDs.contains(raw.id) else { return nil }
                var f = raw
                if f.customLabel.isEmpty { f.customLabel = f.label }
                f.isSecret = f.isSecret || f.kind.isAlwaysSecret
                return f
            }
            guard !remaining.isEmpty else { continue }
            let paired = Self.normalizeSecurityPairs(remaining)
            let title = (idx == 0) ? category.supplementarySectionTitle : sec.title
            let id = (idx == 0) ? UUID() : sec.id
            supplementary.append(CardSection(id: id, title: title, fields: paired))
        }

        card.sections = [primarySection] + supplementary
        card.fields = card.sections?.flatMap(\.fields) ?? []
        card.note = ""
        return card
    }

    /// Ensures every security question/answer in an edited supplementary section appears as a paired unit.
    private static func normalizeSecurityPairs(_ fields: [CardField]) -> [CardField] {
        var result: [CardField] = []
        var index = 0
        while index < fields.count {
            let field = fields[index]
            if field.kind == .securityQuestion {
                result.append(field)
                if index + 1 < fields.count, fields[index + 1].kind == .securityAnswer {
                    result.append(fields[index + 1])
                    index += 2
                } else {
                    result.append(CardField(kind: .securityAnswer, customLabel: FieldKind.securityAnswer.title))
                    index += 1
                }
            } else if field.kind == .securityAnswer {
                result.append(CardField(kind: .securityQuestion, customLabel: FieldKind.securityQuestion.title))
                result.append(field)
                index += 1
            } else {
                result.append(field)
                index += 1
            }
        }
        return result
    }
}
