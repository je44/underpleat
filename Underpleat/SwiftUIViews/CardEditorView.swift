import SwiftUI

/// Clean Grouped macOS Form Editor — top card owns fixed required core fields; bottom owns optional supplementary fields.
struct CardEditorView: View {
    @Bindable var model: CardEditorModel
    let allCards: [Card]
    var privacy: VaultPrivacy = .masked
    var isCompact: Bool = false
    let onSave: () -> Void
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var newTagText = ""
    @State private var selectedNewTagColor: TagColor = .red
    @State private var userPickedTagColor = false
    @State private var editingColorTag: String?
    @State private var customProviderText = ""
    @State private var expiryEnabled = false
    @State private var expiryDate = PhoneRenewalCycle.days(180).nextDate(from: .now)
    @State private var cycleKind: PhoneRenewalCycle.RuleKind = .none
    @State private var customDays = 180
    @State private var customDaysText = "180"
    @State private var customMonths = 1
    @State private var customYears = 1
    @State private var subscriptionCycle: SubscriptionCycle = .monthly
    @State private var subscriptionCurrencyCode: String = SubscriptionCurrency.defaultCode
    @State private var subscriptionAmountText = ""
    @State private var exitingSectionIDs: Set<UUID> = []
    @State private var exitingFieldIDs: Set<UUID> = []
    @State private var exitingTags: Set<String> = []
    @State private var exitingAttachmentIDs: Set<UUID> = []
    @State private var removalTasks: [AnyHashable: Task<Void, Never>] = [:]
    @State private var expandedLinkedPasswordFieldIDs: Set<UUID> = []
    @State private var autoFocusPasswordFieldID: UUID?

    private var activeCycle: PhoneRenewalCycle? {
        if model.draft.itemCategory == .subscription {
            return subscriptionCycle.renewalCycle
        }
        switch cycleKind {
        case .none: return nil
        case .days: return .days(max(1, customDays))
        case .months: return .months(max(1, customMonths))
        case .years: return .years(max(1, customYears))
        }
    }

    private var linkableIdentityCards: [Card] {
        allCards.filter { model.draft.canLink(to: $0) }
    }

    var body: some View {
        let issues = model.attemptedSave ? model.validationIssues : []
        let linkable = linkableIdentityCards

        VStack(spacing: 0) {
            stickyHeader

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    titleAndMetaCard(issues: issues)

                    supplementaryArea

                    if !linkable.isEmpty || model.draft.itemCategory == .phone {
                        linkedIdentityPickerCard(linkableCards: linkable)
                    }

                    CardAttachmentsEditorSection(
                        attachments: model.draft.backupAttachments,
                        exitingAttachmentIDs: exitingAttachmentIDs,
                        onAdd: { attachment in
                            withAnimation(reduceMotion ? nil : .timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.26)) {
                                model.addAttachment(attachment)
                            }
                        },
                        onRequestRemove: { id in
                            requestRemoveAttachment(id)
                        }
                    )

                    tagsEditorCard
                }
                .frame(maxWidth: 536, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, isCompact ? 24 : 32)
                .padding(.vertical, 20)
                .padding(.bottom, 32)
                .background(OverlayScrollerEnforcer())
            }
        }
        .onAppear {
            model.onBeforeSave = { flushPendingRemovals() }
            syncRenewalPlanState()
            if case .custom(let name) = model.draft.provider {
                customProviderText = name
            }
        }
        .onDisappear {
            model.onBeforeSave = nil
            autoFocusPasswordFieldID = nil
            for task in removalTasks.values { task.cancel() }
            removalTasks.removeAll()
        }
        .onChange(of: model.linkedEmailSourceID) { _, newID in
            if newID == nil {
                expandedLinkedPasswordFieldIDs.removeAll()
                autoFocusPasswordFieldID = nil
            }
        }
    }

    private func flushPendingRemovals() {
        for task in removalTasks.values { task.cancel() }
        removalTasks.removeAll()
        for fieldID in exitingFieldIDs {
            model.removeField(fieldID)
        }
        exitingFieldIDs.removeAll()
        for sectionID in exitingSectionIDs {
            model.removeSection(sectionID)
        }
        exitingSectionIDs.removeAll()
        for tag in exitingTags {
            model.removeTag(tag)
        }
        exitingTags.removeAll()
        for attachmentID in exitingAttachmentIDs {
            model.removeAttachment(attachmentID)
        }
        exitingAttachmentIDs.removeAll()
    }

    private func requestRemoveSection(_ sectionID: UUID) {
        guard !exitingSectionIDs.contains(sectionID) else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.15)) {
                model.removeSection(sectionID)
            }
            return
        }
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.18)) {
            _ = exitingSectionIDs.insert(sectionID)
        }
        removalTasks[sectionID]?.cancel()
        removalTasks[sectionID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(165))
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.40)) {
                model.removeSection(sectionID)
                exitingSectionIDs.remove(sectionID)
            }
            removalTasks.removeValue(forKey: sectionID)
        }
    }

    private func requestRemoveField(_ fieldID: UUID, in section: CardSection, activeRowCount: Int) {
        if activeRowCount <= 1 {
            requestRemoveSection(section.id)
            return
        }
        guard !exitingFieldIDs.contains(fieldID) else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.15)) {
                model.removeField(fieldID)
            }
            return
        }
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.18)) {
            _ = exitingFieldIDs.insert(fieldID)
        }
        removalTasks[fieldID]?.cancel()
        removalTasks[fieldID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(165))
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.40)) {
                model.removeField(fieldID)
                exitingFieldIDs.remove(fieldID)
            }
            removalTasks.removeValue(forKey: fieldID)
        }
    }

    private func requestRemoveTag(_ tag: String) {
        guard !exitingTags.contains(tag) else { return }
        if reduceMotion {
            model.removeTag(tag)
            return
        }
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.16)) {
            _ = exitingTags.insert(tag)
        }
        removalTasks[tag]?.cancel()
        removalTasks[tag] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.34)) {
                model.removeTag(tag)
                exitingTags.remove(tag)
            }
            removalTasks.removeValue(forKey: tag)
        }
    }

    private func requestRemoveAttachment(_ attachmentID: UUID) {
        guard !exitingAttachmentIDs.contains(attachmentID) else { return }
        if reduceMotion {
            model.removeAttachment(attachmentID)
            return
        }
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.16)) {
            _ = exitingAttachmentIDs.insert(attachmentID)
        }
        removalTasks[attachmentID]?.cancel()
        removalTasks[attachmentID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.30)) {
                model.removeAttachment(attachmentID)
                exitingAttachmentIDs.remove(attachmentID)
            }
            removalTasks.removeValue(forKey: attachmentID)
        }
    }

    private func syncRenewalPlanState() {
        let isSubscription = model.draft.itemCategory == .subscription
        if isSubscription {
            if let billing = model.draft.subscriptionBilling {
                subscriptionCycle = billing.cycle
                subscriptionCurrencyCode = billing.currencyCode
                subscriptionAmountText = SubscriptionBilling.editableAmountString(billing.amount)
            } else {
                subscriptionCycle = SubscriptionCycle(renewalCycle: model.draft.renewalExpiry?.cycle)
                subscriptionCurrencyCode = SubscriptionCurrency.defaultCode
                subscriptionAmountText = ""
            }
            if let exp = model.draft.renewalExpiry {
                expiryEnabled = true
                expiryDate = exp.date
            } else {
                expiryEnabled = false
                expiryDate = subscriptionCycle.renewalCycle.nextDate(from: .now)
            }
            return
        }

        if let exp = model.draft.renewalExpiry {
            expiryEnabled = true
            expiryDate = exp.date
            if let cycle = exp.cycle {
                cycleKind = cycle.ruleKind
                switch cycle {
                case .days(let n):
                    customDays = max(1, n)
                    customDaysText = "\(customDays)"
                case .months(let n):
                    customMonths = max(1, n)
                case .years(let n):
                    customYears = max(1, n)
                }
            } else {
                cycleKind = .none
            }
        } else {
            expiryEnabled = false
            cycleKind = .none
        }
    }

    private func syncSubscriptionDraft(recalculateDate: Bool) {
        if let amount = SubscriptionBilling.parseAmount(subscriptionAmountText) {
            model.setSubscriptionBilling(
                SubscriptionBilling(
                    cycle: subscriptionCycle,
                    currencyCode: subscriptionCurrencyCode,
                    amount: amount
                )
            )
        } else {
            model.setSubscriptionBilling(nil)
        }

        if expiryEnabled {
            if recalculateDate {
                expiryDate = subscriptionCycle.renewalCycle.nextDate(from: .now)
            }
            model.setRenewalExpiry(PhoneExpiry(expiryDate, cycle: subscriptionCycle.renewalCycle))
        } else {
            model.setRenewalExpiry(nil)
        }
    }

    private func applyCycleSelection(recalculateDate: Bool) {
        if let cycle = activeCycle {
            if !expiryEnabled { expiryEnabled = true }
            if recalculateDate {
                expiryDate = cycle.nextDate(from: .now)
            }
            model.setRenewalExpiry(PhoneExpiry(expiryDate, cycle: cycle))
        } else if expiryEnabled {
            model.setRenewalExpiry(PhoneExpiry(expiryDate, cycle: nil))
        } else {
            model.setRenewalExpiry(nil)
        }
    }

    // MARK: - Sticky Header

    private var stickyHeader: some View {
        HStack {
            Button(L10n.text("workspace.cancel")) {
                flushPendingRemovals()
                onCancel()
            }
            .buttonStyle(MacStandardButtonStyle())
            .keyboardShortcut(.cancelAction)

            Spacer()

            Text(model.isNew
                 ? L10n.format("editor.new", model.draft.itemCategory.title)
                 : L10n.text("editor.edit_item"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(VaultColor.swInk)

            Spacer()

            Button(L10n.text("editor.save")) {
                flushPendingRemovals()
                onSave()
            }
            .buttonStyle(MacPrimaryButtonStyle())
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, isCompact ? 24 : 32)
        .frame(height: 48)
        .background(VaultColor.swDetailBg)
        .overlay(alignment: .bottom) {
            Rectangle().fill(VaultColor.swDivider).frame(height: 0.5)
        }
    }

    // MARK: - Top Primary Card (Title + Category Metadata + Core Required Fields)

    private func titleAndMetaCard(issues: [CardEditorModel.ValidationIssue]) -> some View {
        let hasTitleError = issues.contains(.titleRequired)
        let hasPhoneRegionError = issues.contains(.phoneRegionRequired)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CardIconView(card: model.draft, size: 42, cornerRadius: 10)
                    .padding(.top, 16)

                VStack(alignment: .leading, spacing: 5) {
                    requiredLabel(L10n.text("editor.item_title"), required: true)

                    TextField(
                        model.draft.itemCategory.titlePlaceholder,
                        text: Binding(
                            get: { model.draft.title },
                            set: { model.setTitle($0) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: VaultFormMetrics.fieldHeight)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            .strokeBorder(hasTitleError ? VaultColor.swDangerInk : VaultColor.swCardBorder, lineWidth: hasTitleError ? 1 : 0.5)
                    )

                    if hasTitleError {
                        Text(L10n.text("editor.required_2"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaultColor.swDangerInk)
                    }
                }
            }

            if model.draft.itemCategory == .card {
                Divider().overlay(VaultColor.swHairline)
                BankCardOptionsView(model: model, isCompact: isCompact)
            }

            // Provider Picker (Email / Social / AI) — unified dropdown without search box
            if let providerKind = model.draft.itemCategory.providerKind {
                let items = providerDropdownItems(for: providerKind)
                Divider().overlay(VaultColor.swHairline)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.text("editor.service_provider"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(VaultColor.swInk)
                        Spacer(minLength: 12)
                        VaultDropdownPicker(
                            selection: Binding<String>(
                                get: {
                                    switch model.draft.provider {
                                    case .preset(let id): return id
                                    case .custom: return "__custom__"
                                    case nil: return ""
                                    }
                                },
                                set: { value in
                                    if value.isEmpty {
                                        model.setProvider(nil)
                                    } else if value == "__custom__" {
                                        model.setProvider(.custom(customProviderText))
                                    } else {
                                        model.setProvider(.preset(value))
                                    }
                                }
                            ),
                            items: items,
                            placeholder: L10n.text("editor.none"),
                            width: isCompact ? 184 : 224,
                            popoverWidth: 248
                        )
                    }

                    if case .custom = model.draft.provider {
                        TextField(
                            L10n.text("editor.enter_custom_provider_name"),
                            text: Binding(
                                get: { customProviderText },
                                set: { val in
                                    customProviderText = val
                                    model.setProvider(.custom(val))
                                }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .frame(height: VaultFormMetrics.fieldHeight)
                        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                        )
                    }
                }
            }

            // Phone Region (required before core Phone Number so user always selects a country code)
            if model.draft.itemCategory == .phone {
                Divider().overlay(VaultColor.swHairline)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        HStack(spacing: 3) {
                            Text(L10n.text("editor.region_country_code"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(VaultColor.swInk)
                            Text("*")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(VaultColor.swDangerInk)
                        }
                        Spacer(minLength: 12)
                        SearchableRegionPicker(
                            selection: Binding<String?>(
                                get: { model.draft.phoneRegionID },
                                set: { model.setPhoneRegionID($0) }
                            ),
                            hasError: hasPhoneRegionError
                        )
                    }

                    if hasPhoneRegionError {
                        Text(L10n.text("editor.select_a_region_country_code_2"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaultColor.swDangerInk)
                    }
                }
            }

            // Core Required Fields for ALL 11 categories (fixed type, non-removable)
            if !model.primaryFields.isEmpty {
                Divider().overlay(VaultColor.swHairline)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.primaryFields) { field in
                        primaryFieldInput(field, issues: issues)
                    }
                }
            }

            // Phone Balance & Renewal/Expiry, or Subscription Billing & Renewal Reminder
            if model.draft.itemCategory == .phone {
                Divider().overlay(VaultColor.swHairline)
                phoneBalanceRow

                Divider().overlay(VaultColor.swHairline)
                renewalAndExpirySection(kind: .phoneKeepAlive)
            } else if model.draft.itemCategory == .subscription {
                Divider().overlay(VaultColor.swHairline)
                subscriptionBillingAndRenewalSection
            }
        }
        .padding(16)
        .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
        )
    }

    private func requiredLabel(_ text: String, required: Bool, optional: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(VaultColor.swInkSecondary)
            if required {
                Text("*")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VaultColor.swDangerInk)
            } else if optional {
                Text(L10n.text("editor.optional"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(VaultColor.swInkTertiary)
            }
        }
    }

    @ViewBuilder
    private func primaryFieldInput(_ field: CardField, issues: [CardEditorModel.ValidationIssue]) -> some View {
        let isCardNumber = model.draft.bankCardNumberField?.id == field.id
        let isCardExpiry = model.draft.bankCardExpiryField?.id == field.id
        let invalidExpiry = isCardExpiry && issues.contains(.invalidCardExpiry)
        let required = model.isPrimaryFieldRequired(field.id)
        let isLinkedLocked = model.isFieldLockedByLinkedEmail(field.id)
        let linkedEmailCard = model.linkedEmailCard(in: allCards)
        let linkableEmails = field.kind == .email ? model.linkableEmailCards(in: allCards) : []
        let isFollowingLinkedPassword = model.isFieldFollowingLinkedEmailPassword(field.id)
        let hasPasswordText = !field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isCollapsedLinkedPassword = isFollowingLinkedPassword && !hasPasswordText && !expandedLinkedPasswordFieldIDs.contains(field.id)
        let matchedUnlinkedEmail = (!isLinkedLocked && field.kind == .email) ? model.matchingUnlinkedEmailCard(in: allCards) : nil
        let hasError = invalidExpiry || (!isLinkedLocked && issues.contains(.primaryFieldRequired(field.id)))
        let borderColor = hasError ? VaultColor.swDangerInk : VaultColor.swCardBorder
        let borderWidth: CGFloat = hasError ? 1 : 0.5

        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                requiredLabel(field.label, required: required && !isLinkedLocked, optional: !required && !isLinkedLocked)
                Spacer(minLength: 8)
                if field.kind == .email, !linkableEmails.isEmpty {
                    InlineEmailLinkPicker(
                        emailCards: linkableEmails,
                        selectedEmailID: model.linkedEmailSourceID,
                        privacy: privacy
                    ) { chosenID in
                        withAnimation(reduceMotion ? nil : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)) {
                            model.selectLinkedEmail(chosenID, allCards: allCards)
                        }
                    }
                } else if isFollowingLinkedPassword && !isCollapsedLinkedPassword {
                    InlineEditorActionPill(title: L10n.text("editor.use_linked_email_password"), accent: false) {
                        withAnimation(reduceMotion ? nil : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)) {
                            model.setFieldValue("", fieldID: field.id)
                            expandedLinkedPasswordFieldIDs.remove(field.id)
                            if autoFocusPasswordFieldID == field.id {
                                autoFocusPasswordFieldID = nil
                            }
                        }
                    }
                }
            }
            .frame(minHeight: model.draft.itemCategory == .subscription ? 20 : nil, alignment: .center)

            if isLinkedLocked {
                let displayEmail = field.value.isEmpty ? (linkedEmailCard?.primaryEmailAddress ?? "") : field.value
                HStack(spacing: 8) {
                    if let linkedEmailCard {
                        CardIconView(card: linkedEmailCard, size: 18, cornerRadius: 4.5)
                    }

                    Text(displayEmail)
                        .font(.system(size: 13.5))
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let linkedTitle = linkedEmailCard?.title,
                       !linkedTitle.isEmpty,
                       linkedTitle.caseInsensitiveCompare(displayEmail) != .orderedSame {
                        Text(linkedTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VaultColor.swInkSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(VaultColor.swPillBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    Image(kubai: .lock, size: 13.5)
                        .foregroundStyle(VaultColor.swIconInk)
                }
                .padding(.horizontal, 10)
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swLockedInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(VaultColor.swHairline, lineWidth: 0.5)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel(field.label)
                .accessibilityValue(displayEmail)
            } else if isCollapsedLinkedPassword {
                let linkedTitle: String = {
                    if let title = linkedEmailCard?.title, !title.isEmpty { return title }
                    if let email = linkedEmailCard?.primaryEmailAddress, !email.isEmpty { return email }
                    return L10n.text("card.email_2")
                }()

                HStack(spacing: 8) {
                    Image(kubai: .shieldCheck, size: 14)
                        .foregroundStyle(VaultColor.swAccentText)

                    Text(L10n.format("editor.follows_linked_email_password", linkedTitle))
                        .font(.system(size: 12.5))
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    InlineEditorActionPill(title: L10n.text("editor.set_separate_password"), accent: true) {
                        withAnimation(reduceMotion ? nil : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)) {
                            _ = expandedLinkedPasswordFieldIDs.insert(field.id)
                            autoFocusPasswordFieldID = field.id
                        }
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, 5)
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swLockedInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(VaultColor.swHairline, lineWidth: 0.5)
                )
            } else if field.kind == .note {
                TextEditor(text: Binding(
                    get: { field.value },
                    set: { model.setFieldValue($0, fieldID: field.id) }
                ))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 96, maxHeight: 180)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
            } else if field.kind == .phone, model.draft.itemCategory == .phone {
                HStack(spacing: 0) {
                    if let prefix = model.draft.phoneRegion?.prefix {
                        Text(prefix)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(VaultColor.swInkSecondary)
                            .padding(.horizontal, 10)
                            .frame(height: VaultFormMetrics.fieldHeight)
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(width: 0.5, height: 18)
                    }
                    TextField(
                        L10n.text("editor.enter_phone_number_without_country"),
                        text: Binding(
                            get: { field.value },
                            set: { model.setFieldValue($0, fieldID: field.id) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5).monospacedDigit())
                    .padding(.horizontal, 10)
                    .frame(height: VaultFormMetrics.fieldHeight)
                }
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
            } else if isCardNumber || privacy.hidesValueInEditor(for: field) {
                let placeholder: String = {
                    if isFollowingLinkedPassword {
                        return L10n.text("editor.enter_separate_password")
                    }
                    if field.kind == .password && model.draft.itemCategory == .subscription && !required {
                        return L10n.text("editor.subscription_password_placeholder")
                    }
                    return L10n.format("editor.enter", field.label)
                }()
                MaskedEditorField(
                    placeholder: placeholder,
                    text: Binding(
                        get: { field.value },
                        set: { model.setFieldValue($0, fieldID: field.id) }
                    ),
                    borderColor: borderColor,
                    borderWidth: borderWidth,
                    bankCardPrivacy: isCardNumber ? privacy : nil,
                    isNew: model.isNew,
                    autoFocus: autoFocusPasswordFieldID == field.id
                )
            } else if isCardExpiry {
                BankCardTextField(
                    format: .expiry,
                    placeholder: L10n.text("card.expiry_placeholder"),
                    text: Binding(
                        get: { field.value },
                        set: { model.setFieldValue($0, fieldID: field.id) }
                    )
                )
                .padding(.horizontal, 10)
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
            } else {
                let placeholder: String = {
                    if isFollowingLinkedPassword {
                        return L10n.text("editor.enter_separate_password")
                    }
                    if field.kind == .password && model.draft.itemCategory == .subscription && !required {
                        return L10n.text("editor.subscription_password_placeholder")
                    }
                    return L10n.format("editor.enter", field.label)
                }()
                TextField(
                    placeholder,
                    text: Binding(
                        get: { field.value },
                        set: { model.setFieldValue($0, fieldID: field.id) }
                    )
                )
                .textFieldStyle(.plain)
                .font(field.concealed ? .system(size: 13.5, design: .monospaced) : .system(size: 13.5))
                .padding(.horizontal, 10)
                .frame(height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
            }

            if let matchedUnlinkedEmail {
                MatchedEmailSuggestionBar(emailCard: matchedUnlinkedEmail) {
                    withAnimation(reduceMotion ? nil : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)) {
                        model.selectLinkedEmail(matchedUnlinkedEmail.id, allCards: allCards)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if hasError {
                Text(invalidExpiry ? CardEditorModel.ValidationIssue.invalidCardExpiry.message : L10n.format("editor.required", field.label))
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swDangerInk)
            }
        }
    }

    private var phoneBalanceRow: some View {
        let region = model.draft.phoneRegion
        let currencyPrefix = region?.currencyPrefix

        return HStack {
            Text(L10n.text("editor.current_balance"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(VaultColor.swInk)
            Spacer(minLength: 12)
            HStack(spacing: 0) {
                if let currencyPrefix {
                    Text(currencyPrefix)
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .padding(.horizontal, 9)
                        .frame(height: VaultFormMetrics.fieldHeight)
                    Rectangle()
                        .fill(VaultColor.swHairline)
                        .frame(width: 0.5, height: 18)
                }
                TextField(
                    currencyPrefix != nil ? "0.00" : L10n.text("editor.e_g_150"),
                    text: Binding(
                        get: {
                            let raw = model.draft.phoneBalance ?? ""
                            guard currencyPrefix != nil else { return raw }
                            return PhoneBalanceFormat.extractAmount(from: raw, knownPrefix: currencyPrefix)
                        },
                        set: { typed in
                            if region != nil {
                                let clean = PhoneBalanceFormat.extractAmount(from: typed, knownPrefix: currencyPrefix)
                                model.setPhoneBalance(PhoneBalanceFormat.formatted(amount: clean, region: region))
                            } else {
                                model.setPhoneBalance(typed)
                            }
                        }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 10)
                .frame(height: VaultFormMetrics.fieldHeight)
            }
            .frame(minWidth: 168, maxWidth: 224, minHeight: VaultFormMetrics.fieldHeight, maxHeight: VaultFormMetrics.fieldHeight)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
        }
    }

    private func providerDropdownItems(for kind: CardKind) -> [VaultDropdownItem<String>] {
        var result: [VaultDropdownItem<String>] = [
            VaultDropdownItem(id: "__none__", value: "", title: L10n.text("editor.none"))
        ]
        for group in ProviderCatalog.groups(for: kind) {
            for (index, opt) in group.options.enumerated() {
                result.append(
                    VaultDropdownItem(
                        id: opt.id,
                        value: opt.id,
                        title: opt.title,
                        sectionHeader: (index == 0 && !group.title.isEmpty) ? group.title : nil
                    )
                )
            }
        }
        result.append(
            VaultDropdownItem(
                id: "__custom__",
                value: "__custom__",
                title: L10n.text("editor.custom"),
                dividerAbove: true
            )
        )
        return result
    }

    private var subscriptionBillingAndRenewalSection: some View {
        let selectedCurrency = SubscriptionCurrency.resolve(subscriptionCurrencyCode)
        let controlWidth: CGFloat = isCompact ? 184 : 224
        let previewBilling: SubscriptionBilling? = SubscriptionBilling.parseAmount(subscriptionAmountText).map {
            SubscriptionBilling(cycle: subscriptionCycle, currencyCode: subscriptionCurrencyCode, amount: $0)
        }

        return VStack(alignment: .leading, spacing: 11) {
            Text(L10n.text("editor.subscription_plan_billing"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(VaultColor.swInk)

            // Unified Monthly / Quarterly / Yearly cycle selector
            HStack(spacing: 6) {
                ForEach(SubscriptionCycle.allCases) { cycle in
                    let selected = subscriptionCycle == cycle
                    Button {
                        subscriptionCycle = cycle
                        syncSubscriptionDraft(recalculateDate: expiryEnabled)
                    } label: {
                        Text(cycle.planTitle)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: VaultFormMetrics.fieldHeight)
                            .background(
                                selected ? VaultColor.swAccentSoft : VaultColor.swInputBg,
                                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                    .strokeBorder(selected ? VaultColor.swAccent.opacity(0.55) : VaultColor.swCardBorder, lineWidth: selected ? 0.75 : 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Global searchable currency picker (matches SearchableRegionPicker)
            HStack(spacing: 10) {
                Text(L10n.text("editor.billing_currency"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInkSecondary)

                Spacer(minLength: 8)

                SearchableCurrencyPicker(
                    selection: Binding<String>(
                        get: { subscriptionCurrencyCode },
                        set: { next in
                            subscriptionCurrencyCode = next
                            syncSubscriptionDraft(recalculateDate: false)
                        }
                    ),
                    width: controlWidth
                )
            }

            // Fee amount input (matches phoneBalanceRow with currency prefix + cycle suffix)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 10) {
                    Text(L10n.text("editor.subscription_fee"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)

                    Spacer(minLength: 8)

                    HStack(spacing: 0) {
                        Text(selectedCurrency.symbol)
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(VaultColor.swInkSecondary)
                            .padding(.horizontal, 9)
                            .frame(height: VaultFormMetrics.fieldHeight)
                            .fixedSize(horizontal: true, vertical: false)

                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(width: 0.5, height: 18)

                        TextField(
                            selectedCurrency.decimals == 0 ? "0" : "0.00",
                            text: Binding(
                                get: { subscriptionAmountText },
                                set: { raw in
                                    let sanitized = SubscriptionBilling.sanitizeAmountInput(raw)
                                    subscriptionAmountText = sanitized
                                    syncSubscriptionDraft(recalculateDate: false)
                                }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .padding(.horizontal, 8)
                        .frame(height: VaultFormMetrics.fieldHeight)

                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(width: 0.5, height: 18)

                        Text("/ \(subscriptionCycle.shortUnit)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(VaultColor.swInkTertiary)
                            .padding(.horizontal, 8)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(width: controlWidth, height: VaultFormMetrics.fieldHeight)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                }

                if let previewBilling {
                    let otherCycles = SubscriptionCycle.allCases.filter { $0 != subscriptionCycle }
                    let summary = otherCycles
                        .map { "\(previewBilling.formattedEquivalent(as: $0))/\($0.shortUnit)" }
                        .joined(separator: " · ")
                    Text(L10n.format("editor.subscription_equivalent_preview", summary))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(VaultColor.swInkTertiary)
                }
            }

            Divider().overlay(VaultColor.swHairline)

            // Optional Next Billing Date & 3-day Renewal Reminder
            HStack {
                Text(L10n.text("editor.subscription_renewal_reminder"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { expiryEnabled },
                    set: { on in
                        expiryEnabled = on
                        if on {
                            expiryDate = subscriptionCycle.renewalCycle.nextDate(from: .now)
                        }
                        syncSubscriptionDraft(recalculateDate: false)
                    }
                ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if expiryEnabled {
                HStack(spacing: 10) {
                    Text(L10n.text("editor.next_billing_date"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)
                    Spacer()
                    ExpiryDatePicker(
                        date: Binding(
                            get: { expiryDate },
                            set: { newDate in
                                expiryDate = newDate
                                syncSubscriptionDraft(recalculateDate: false)
                            }
                        ),
                        cycle: subscriptionCycle.renewalCycle,
                        kind: .subscription
                    )
                }
                .padding(.top, 2)
            }
        }
    }

    private func renewalAndExpirySection(kind: PhoneExpiry.Kind) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(L10n.text("editor.renewal_cycle_expiry_reminder"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { expiryEnabled },
                    set: { on in
                        expiryEnabled = on
                        if on {
                            if let cycle = activeCycle {
                                expiryDate = cycle.nextDate(from: .now)
                            }
                            model.setRenewalExpiry(PhoneExpiry(expiryDate, cycle: activeCycle))
                        } else {
                            model.setRenewalExpiry(nil)
                        }
                    }
                ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(PhoneRenewalCycle.RuleKind.allCases) { ruleKind in
                            let selected = cycleKind == ruleKind
                            Button {
                                cycleKind = ruleKind
                                applyCycleSelection(recalculateDate: ruleKind != .none)
                            } label: {
                                Text(ruleKind.title)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: VaultFormMetrics.fieldHeight)
                                    .background(
                                        selected ? VaultColor.swAccentSoft : VaultColor.swInputBg,
                                        in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                            .strokeBorder(selected ? VaultColor.swAccent.opacity(0.55) : VaultColor.swCardBorder, lineWidth: selected ? 0.75 : 0.5)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if cycleKind == .days {
                        HStack(spacing: 8) {
                            Text(L10n.text("editor.every"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkSecondary)

                            HStack(spacing: 0) {
                                stepperEdgeButton(symbol: .minus) {
                                    updateCustomDays(max(1, customDays - 1))
                                }
                                TextField("180", text: Binding(
                                    get: { customDaysText },
                                    set: { newValue in
                                        let digits = newValue.filter(\.isNumber)
                                        customDaysText = digits
                                        if let value = Int(digits), value >= 1 {
                                            let clamped = min(3650, value)
                                            if clamped != customDays {
                                                customDays = clamped
                                                applyCycleSelection(recalculateDate: true)
                                            }
                                        }
                                    }
                                ))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .multilineTextAlignment(.center)
                                    .frame(width: 52, height: VaultFormMetrics.fieldHeight)
                                stepperEdgeButton(symbol: .plus) {
                                    updateCustomDays(min(3650, customDays + 1))
                                }
                            }
                            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                            )

                            Text(L10n.text("editor.days"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkSecondary)

                            Spacer(minLength: 4)

                            if !isCompact {
                                ForEach([30, 90, 180, 365], id: \.self) { preset in
                                    cyclePresetChip(
                                        title: L10n.format("expiry.d", preset),
                                        selected: customDays == preset
                                    ) {
                                        updateCustomDays(preset)
                                    }
                                }
                            }
                        }
                    } else if cycleKind == .months {
                        HStack(spacing: 8) {
                            Text(L10n.text("editor.every"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkSecondary)

                            intervalStepper(value: customMonths, range: 1...60) { next in
                                customMonths = next
                                applyCycleSelection(recalculateDate: true)
                            }

                            Text((customMonths == 1 ? L10n.text("editor.calendar_month") : L10n.text("editor.calendar_months")))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkSecondary)

                            Spacer(minLength: 4)

                            if !isCompact {
                                ForEach([1, 3, 6], id: \.self) { preset in
                                    cyclePresetChip(
                                        title: L10n.format("editor.m", preset),
                                        selected: customMonths == preset
                                    ) {
                                        customMonths = preset
                                        applyCycleSelection(recalculateDate: true)
                                    }
                                }
                            }
                        }
                    } else if cycleKind == .years {
                        HStack(spacing: 8) {
                            Text(L10n.text("editor.every"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkSecondary)

                            intervalStepper(value: customYears, range: 1...20) { next in
                                customYears = next
                                applyCycleSelection(recalculateDate: true)
                            }

                            Text((customYears == 1 ? L10n.text("editor.calendar_year") : L10n.text("editor.calendar_years")))
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaultColor.swInkSecondary)

                            Spacer(minLength: 4)

                            if !isCompact {
                                ForEach([1, 2], id: \.self) { preset in
                                    cyclePresetChip(
                                        title: L10n.format("editor.y", preset),
                                        selected: customYears == preset
                                    ) {
                                        customYears = preset
                                        applyCycleSelection(recalculateDate: true)
                                    }
                                }
                            }
                        }
                    }
            }

            if expiryEnabled {
                HStack(spacing: 10) {
                    Text(L10n.text("editor.expiry_date"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)
                    Spacer()
                    ExpiryDatePicker(
                        date: Binding(
                            get: { expiryDate },
                            set: { newDate in
                                expiryDate = newDate
                                if expiryEnabled {
                                    model.setRenewalExpiry(PhoneExpiry(newDate, cycle: activeCycle))
                                }
                            }
                        ),
                        cycle: activeCycle,
                        kind: kind
                    )
                }
                .padding(.top, 2)
            }
        }
    }

    private func updateCustomDays(_ days: Int) {
        customDays = days
        customDaysText = "\(days)"
        applyCycleSelection(recalculateDate: true)
    }

    private func intervalStepper(value: Int, range: ClosedRange<Int>, onUpdate: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            stepperEdgeButton(symbol: .minus) {
                if value > range.lowerBound { onUpdate(value - 1) }
            }
            Text("\(value)")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(VaultColor.swInk)
                .frame(width: 34, height: VaultFormMetrics.fieldHeight)
            stepperEdgeButton(symbol: .plus) {
                if value < range.upperBound { onUpdate(value + 1) }
            }
        }
        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
        )
    }

    private func stepperEdgeButton(symbol: KubaiLineIcon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(kubai: symbol, size: 15)
                .foregroundStyle(VaultColor.swIconInk)
                .frame(width: 26, height: VaultFormMetrics.fieldHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text(symbol == .plus ? "action.increase" : "action.decrease"))
    }

    private func cyclePresetChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    selected ? VaultColor.swAccentSoft : VaultColor.swPillBg,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Optional Supplementary Sections (URL / Carrier Login / Security Q&A / Notes)

    @ViewBuilder
    private var supplementaryArea: some View {
        let sections = model.supplementarySections
        if sections.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.draft.itemCategory.supplementarySectionTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(VaultColor.swInkSecondary)
                    .padding(.horizontal, 6)

                HStack {
                    Button {
                        _ = model.addSupplementaryField()
                    } label: {
                        HStack(spacing: 5) {
                            Image(kubai: .plus, size: 14)
                            Text(L10n.text("editor.add_field"))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(VaultColor.swAccentText)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                )
            }
        } else {
            ForEach(sections) { section in
                sectionEditorCard(section)
            }

            Button {
                _ = model.addSection()
            } label: {
                HStack(spacing: 6) {
                    Image(kubai: .circlePlus, size: 15)
                    Text(L10n.text("editor.add_section"))
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(VaultColor.swAccentText)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
        }
    }

    private func sectionEditorCard(_ section: CardSection) -> some View {
        let isSectionExiting = exitingSectionIDs.contains(section.id)
        let rows = supplementaryRows(for: section.fields)
        let activeRowCount = rows.filter { !exitingFieldIDs.contains($0.id) }.count

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(
                    L10n.text("editor.section_title"),
                    text: Binding(
                        get: { section.title },
                        set: { model.setSectionTitle($0, sectionID: section.id) }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VaultColor.swInkSecondary)

                Spacer()

                Button {
                    requestRemoveSection(section.id)
                } label: {
                    Image(kubai: .trash, size: 14)
                        .foregroundStyle(VaultColor.swDangerInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("editor.remove_section"))
                .help(L10n.text("editor.remove_section"))
            }
            .padding(.horizontal, 6)

            VStack(spacing: 0) {
                ForEach(rows) { row in
                    let isRowExiting = exitingFieldIDs.contains(row.id)
                    VStack(spacing: 0) {
                        Group {
                            switch row {
                            case .single(let field):
                                supplementaryFieldRow(field: field, section: section, activeRowCount: activeRowCount)
                            case .securityPair(let question, let answer):
                                supplementarySecurityPairRow(question: question, answer: answer, section: section, activeRowCount: activeRowCount)
                            }
                        }
                        Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)
                    }
                    .opacity(isRowExiting ? 0 : 1)
                    .scaleEffect(isRowExiting ? 0.96 : 1, anchor: .center)
                    .offset(x: isRowExiting ? -10 : 0)
                    .allowsHitTesting(!isRowExiting)
                    .transition(.opacity)
                }

                HStack {
                    Button {
                        _ = model.addSupplementaryField(to: section.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(kubai: .plus, size: 14)
                            Text(L10n.text("editor.add_field"))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(VaultColor.swAccentText)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
        }
        .opacity(isSectionExiting ? 0 : 1)
        .scaleEffect(isSectionExiting ? 0.96 : 1, anchor: .center)
        .offset(x: isSectionExiting ? -10 : 0)
        .allowsHitTesting(!isSectionExiting)
        .transition(.opacity)
    }

    private enum SupplementaryRowItem: Identifiable {
        case single(CardField)
        case securityPair(question: CardField, answer: CardField)

        var id: UUID {
            switch self {
            case .single(let field): field.id
            case .securityPair(let question, _): question.id
            }
        }
    }

    private func supplementaryRows(for fields: [CardField]) -> [SupplementaryRowItem] {
        var rows: [SupplementaryRowItem] = []
        var index = 0
        while index < fields.count {
            let field = fields[index]
            if field.kind == .securityQuestion,
               index + 1 < fields.count,
               fields[index + 1].kind == .securityAnswer {
                rows.append(.securityPair(question: field, answer: fields[index + 1]))
                index += 2
            } else {
                rows.append(.single(field))
                index += 1
            }
        }
        return rows
    }

    private func supplementaryFieldRow(field: CardField, section: CardSection, activeRowCount: Int) -> some View {
        let allowedKinds = model.draft.itemCategory.allowedSupplementaryKinds
        let dropdownKinds = allowedKinds.contains(field.kind) ? allowedKinds : ([field.kind] + allowedKinds)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(
                    L10n.text("editor.field_label"),
                    text: Binding(
                        get: { field.customLabel },
                        set: { model.setFieldLabel($0, fieldID: field.id) }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(VaultColor.swInkSecondary)
                .frame(maxWidth: 160, alignment: .leading)

                Spacer()

                VaultDropdownPicker(
                    selection: Binding(
                        get: { field.kind },
                        set: { model.setFieldKind($0, fieldID: field.id) }
                    ),
                    items: dropdownKinds.map { VaultDropdownItem(value: $0, title: $0.pickerTitle) },
                    width: 128,
                    popoverWidth: 172
                )

                if !field.kind.isDefaultMasked {
                    VaultCheckbox(
                        title: L10n.text("editor.secret"),
                        isOn: Binding(
                            get: { field.isSecret },
                            set: { model.setFieldSecret($0, fieldID: field.id) }
                        )
                    )
                }

                removeFieldButton {
                    requestRemoveField(field.id, in: section, activeRowCount: activeRowCount)
                }
            }

            supplementaryValueInput(for: field)
        }
        .padding(14)
    }

    private func supplementarySecurityPairRow(question: CardField, answer: CardField, section: CardSection, activeRowCount: Int) -> some View {
        let allowedKinds = model.draft.itemCategory.allowedSupplementaryKinds
        let dropdownKinds = allowedKinds.contains(question.kind) ? allowedKinds : ([question.kind] + allowedKinds)

        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(
                        FieldKind.securityQuestion.title,
                        text: Binding(
                            get: { question.customLabel },
                            set: { model.setFieldLabel($0, fieldID: question.id) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInkSecondary)
                    .frame(maxWidth: 160, alignment: .leading)

                    Spacer()

                    VaultDropdownPicker(
                        selection: Binding(
                            get: { question.kind },
                            set: { model.setFieldKind($0, fieldID: question.id) }
                        ),
                        items: dropdownKinds.map { VaultDropdownItem(value: $0, title: $0.pickerTitle) },
                        width: 128,
                        popoverWidth: 172
                    )

                    removeFieldButton {
                        requestRemoveField(question.id, in: section, activeRowCount: activeRowCount)
                    }
                }

                supplementaryValueInput(for: question)
            }

            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    FieldKind.securityAnswer.title,
                    text: Binding(
                        get: { answer.customLabel },
                        set: { model.setFieldLabel($0, fieldID: answer.id) }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(VaultColor.swInkSecondary)
                .frame(maxWidth: 160, alignment: .leading)

                supplementaryValueInput(for: answer)
            }
        }
        .padding(14)
    }

    private func removeFieldButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(kubai: .trash, size: 15)
                .foregroundStyle(VaultColor.swDangerInk)
                .frame(width: VaultFormMetrics.fieldHeight, height: VaultFormMetrics.fieldHeight)
                .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                        .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("editor.remove_field"))
        .help(L10n.text("editor.remove_field"))
    }

    @ViewBuilder
    private func supplementaryValueInput(for field: CardField) -> some View {
        if field.kind == .note {
            TextEditor(text: Binding(
                get: { field.value },
                set: { model.setFieldValue($0, fieldID: field.id) }
            ))
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(minHeight: 84, maxHeight: 160)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
        } else if privacy.hidesValueInEditor(for: field) {
            MaskedEditorField(
                placeholder: L10n.format("editor.enter", field.label),
                text: Binding(
                    get: { field.value },
                    set: { model.setFieldValue($0, fieldID: field.id) }
                ),
                borderColor: VaultColor.swCardBorder,
                borderWidth: 0.5
            )
        } else {
            TextField(
                L10n.format("editor.enter", field.label),
                text: Binding(
                    get: { field.value },
                    set: { model.setFieldValue($0, fieldID: field.id) }
                )
            )
            .textFieldStyle(.plain)
            .font(field.concealed ? .system(size: 13.5, design: .monospaced) : .system(size: 13.5))
            .padding(.horizontal, 10)
            .frame(height: VaultFormMetrics.fieldHeight)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
        }
    }

    // MARK: - Linked Identities & Tags

    private func linkedIdentityPickerCard(linkableCards: [Card]) -> some View {
        let isPhone = model.draft.itemCategory == .phone
        return VStack(alignment: .leading, spacing: 6) {
            Text(isPhone
                 ? L10n.text("editor.linked_email")
                 : L10n.text("editor.linked_phone_email"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VaultColor.swInkSecondary)
                .padding(.horizontal, 6)

            Group {
                if linkableCards.isEmpty {
                    Text(L10n.text("editor.no_email_items_yet_add"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
                } else {
                    FlowTagsLayout(spacing: 8) {
                        ForEach(linkableCards) { card in
                            let active = model.draft.linkedIdentityIDs.contains(card.id)
                            Button {
                                model.toggleLinkedIdentity(card.id, allCards: allCards)
                            } label: {
                                HStack(spacing: 6) {
                                    CardIconView(card: card, size: 18, cornerRadius: 4.5)
                                    Text(card.title)
                                    if active {
                                        Image(kubai: .check, size: 14)
                                    }
                                }
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(active ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    active ? VaultColor.swAccentSoft : VaultColor.swPillBg,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(active ? VaultColor.swAccent : .clear, lineWidth: 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
        }
    }

    private var vaultTagPalette: [String: TagColor] {
        var palette = Card.tagColorPalette(from: allCards)
        if let draftColors = model.draft.tagColors {
            for (tag, color) in draftColors {
                palette[tag] = color
            }
        }
        return palette
    }

    private var existingQuickPickTags: [(name: String, color: TagColor)] {
        let applied = Set(model.draft.normalizedTags)
        let palette = vaultTagPalette
        var seen = Set<String>()
        var names: [String] = []
        for card in allCards {
            for tag in card.normalizedTags where !applied.contains(tag) && seen.insert(tag).inserted {
                names.append(tag)
            }
        }
        names.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return names.map { ($0, palette[$0] ?? .defaultColor) }
    }

    private var pendingNewTagName: String {
        let raw = newTagText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        return raw.isEmpty ? selectedNewTagColor.title : raw
    }

    private var canAddPendingTag: Bool {
        let name = pendingNewTagName
        return !name.isEmpty && !(model.draft.tags ?? []).contains(name)
    }

    private func commitNewTag() {
        let raw = newTagText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let name = raw.isEmpty ? selectedNewTagColor.title : raw
        guard !name.isEmpty else { return }
        let palette = vaultTagPalette
        let resolvedColor: TagColor
        if !raw.isEmpty, !userPickedTagColor, let existing = palette[name] {
            resolvedColor = existing
        } else {
            resolvedColor = selectedNewTagColor
        }
        model.addTag(name, color: resolvedColor, existingPalette: palette)
        newTagText = ""
        userPickedTagColor = false
    }

    private var tagsEditorCard: some View {
        let palette = vaultTagPalette
        let quickPicks = existingQuickPickTags
        let activeTags = model.draft.normalizedTags

        return VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("sidebar.tags"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VaultColor.swInkSecondary)
                .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 10) {
                if !activeTags.isEmpty {
                    FlowTagsLayout(spacing: 6) {
                        ForEach(activeTags, id: \.self) { tag in
                            let isTagExiting = exitingTags.contains(tag)
                            let tagColor = model.draft.tagColor(for: tag, fallback: palette)
                            EditorTagChipView(
                                tag: tag,
                                tagColor: tagColor,
                                isPopoverPresented: Binding(
                                    get: { editingColorTag == tag },
                                    set: { presented in
                                        editingColorTag = presented ? tag : (editingColorTag == tag ? nil : editingColorTag)
                                    }
                                ),
                                onSelectColor: { color in
                                    model.setTagColor(color, for: tag)
                                    editingColorTag = nil
                                },
                                onRemove: {
                                    if editingColorTag == tag { editingColorTag = nil }
                                    requestRemoveTag(tag)
                                }
                            )
                            .opacity(isTagExiting ? 0 : 1)
                            .scaleEffect(isTagExiting ? 0.92 : 1, anchor: .center)
                            .offset(x: isTagExiting ? -6 : 0)
                            .allowsHitTesting(!isTagExiting)
                            .transition(.opacity)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text(L10n.text("editor.tag_color"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkTertiary)

                    HStack(spacing: 3) {
                        ForEach(TagColor.allCases, id: \.self) { color in
                            TagColorSwatchButton(
                                tagColor: color,
                                isSelected: selectedNewTagColor == color,
                                onSelect: {
                                    selectedNewTagColor = color
                                    userPickedTagColor = true
                                }
                            )
                        }
                    }

                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    TextField(
                        L10n.format("editor.add_tag_placeholder", selectedNewTagColor.title),
                        text: $newTagText
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: VaultFormMetrics.fieldHeight)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                    .onChange(of: newTagText) { _, updated in
                        guard !userPickedTagColor else { return }
                        let trimmed = updated
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                        if !trimmed.isEmpty, let existing = palette[trimmed] {
                            selectedNewTagColor = existing
                        }
                    }
                    .onSubmit {
                        if canAddPendingTag {
                            commitNewTag()
                        }
                    }

                    Button {
                        commitNewTag()
                    } label: {
                        Text(L10n.text("editor.add"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(VaultColor.swInk)
                            .padding(.horizontal, 12)
                            .frame(height: VaultFormMetrics.fieldHeight)
                            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAddPendingTag)
                    .opacity(canAddPendingTag ? 1 : 0.45)
                }

                if !quickPicks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.text("editor.existing_tags"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VaultColor.swInkTertiary)

                        FlowTagsLayout(spacing: 6) {
                            ForEach(quickPicks, id: \.name) { item in
                                QuickPickTagPillButton(
                                    name: item.name,
                                    color: item.color,
                                    onAdd: {
                                        model.addTag(item.name, color: item.color, existingPalette: palette)
                                    }
                                )
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
        }
    }
}

private struct TagColorSwatchButton: View {
    let tagColor: TagColor
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private static let buttonSize: CGFloat = 22
    private static let ringOuterDiameter: CGFloat = 18
    private static let ringLineWidth: CGFloat = 1.5
    private static let dotDiameter: CGFloat = 12

    var body: some View {
        Button(action: onSelect) {
            // Draw outer hover halo, selection ring, and inner dot in one shared Canvas coordinate space
            // with matching even diameters so every concentric circle shares the exact same pixel center.
            Canvas { context, size in
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)

                if isHovered {
                    let hoverRect = CGRect(origin: .zero, size: size)
                    context.fill(Path(ellipseIn: hoverRect), with: .color(VaultColor.swHover))
                }

                if isSelected {
                    let strokeMidDiameter = Self.ringOuterDiameter - Self.ringLineWidth
                    let ringRect = CGRect(
                        x: center.x - strokeMidDiameter * 0.5,
                        y: center.y - strokeMidDiameter * 0.5,
                        width: strokeMidDiameter,
                        height: strokeMidDiameter
                    )
                    context.stroke(
                        Path(ellipseIn: ringRect),
                        with: .color(tagColor.color),
                        lineWidth: Self.ringLineWidth
                    )
                }

                let dotRect = CGRect(
                    x: center.x - Self.dotDiameter * 0.5,
                    y: center.y - Self.dotDiameter * 0.5,
                    width: Self.dotDiameter,
                    height: Self.dotDiameter
                )
                context.fill(Path(ellipseIn: dotRect), with: .color(tagColor.color))
                context.stroke(
                    Path(ellipseIn: dotRect.insetBy(dx: 0.25, dy: 0.25)),
                    with: .color(TagColor.dotStrokeColor),
                    lineWidth: 0.5
                )
            }
            .id(colorScheme)
            .frame(width: Self.buttonSize, height: Self.buttonSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tagColor.title)
        .accessibilityLabel(tagColor.title)
        .onHover { isHovered = $0 }
    }
}

private struct EditorTagChipView: View {
    let tag: String
    let tagColor: TagColor
    @Binding var isPopoverPresented: Bool
    let onSelectColor: (TagColor) -> Void
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDotHovered = false
    @State private var isRemoveHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Button {
                isPopoverPresented = true
            } label: {
                Canvas { context, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    if isDotHovered {
                        context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(VaultColor.swHover))
                    }
                    let dotDiameter: CGFloat = 8
                    let dotRect = CGRect(
                        x: center.x - dotDiameter * 0.5,
                        y: center.y - dotDiameter * 0.5,
                        width: dotDiameter,
                        height: dotDiameter
                    )
                    context.fill(Path(ellipseIn: dotRect), with: .color(tagColor.color))
                    context.stroke(
                        Path(ellipseIn: dotRect.insetBy(dx: 0.25, dy: 0.25)),
                        with: .color(TagColor.dotStrokeColor),
                        lineWidth: 0.5
                    )
                }
                .id(colorScheme)
                .frame(width: 16, height: 16)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.format("editor.change_tag_color", tag))
            .accessibilityLabel(L10n.format("editor.change_tag_color", tag))
            .onHover { isDotHovered = $0 }
            .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
                HStack(spacing: 4) {
                    ForEach(TagColor.allCases, id: \.self) { color in
                        TagColorSwatchButton(
                            tagColor: color,
                            isSelected: color == tagColor,
                            onSelect: { onSelectColor(color) }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }

            Text(tag)
                .font(.system(size: 12, weight: .medium))

            Button(action: onRemove) {
                Image(kubai: .close, size: 12.5)
                    .foregroundStyle(isRemoveHovered ? VaultColor.swInk : VaultColor.swInkSecondary)
                    .frame(width: 15, height: 15)
                    .contentShape(Circle())
                    .accessibilityLabel(L10n.format("editor.remove_tag", tag))
            }
            .buttonStyle(.plain)
            .onHover { isRemoveHovered = $0 }
        }
        .foregroundStyle(VaultColor.swInkSecondary)
        .padding(.leading, 6)
        .padding(.trailing, 7)
        .padding(.vertical, 3.5)
        .background(VaultColor.swPillBg, in: Capsule())
    }
}

private struct QuickPickTagPillButton: View {
    let name: String
    let color: TagColor
    let onAdd: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onAdd) {
            HStack(spacing: 5) {
                TagColorDot(tagColor: color, size: 8)
                Text(name)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(isHovered ? VaultColor.swInk : VaultColor.swInkSecondary)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .background(isHovered ? VaultColor.swHover : VaultColor.swInputBg, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct InlineEditorActionPill: View {
    let title: String
    let accent: Bool
    let action: () -> Void

    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accent ? VaultColor.swAccentText : (isHovered ? VaultColor.swInk : VaultColor.swInkSecondary))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(
                    accent
                        ? (isHovered ? VaultColor.swAccentSoft : VaultColor.swAccentSoft.opacity(0.55))
                        : (isHovered ? VaultColor.swHover : .clear),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = !isModalLocked && $0 }
        .onChange(of: isModalLocked) { _, locked in
            if locked { isHovered = false }
        }
    }
}

private struct MatchedEmailSuggestionBar: View {
    let emailCard: Card
    let onLink: () -> Void

    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isHovered = false

    var body: some View {
        let title = emailCard.title.isEmpty
            ? (emailCard.primaryEmailAddress ?? L10n.text("card.email_2"))
            : emailCard.title

        Button(action: onLink) {
            HStack(spacing: 7) {
                CardIconView(card: emailCard, size: 16, cornerRadius: 4)

                Text(L10n.format("editor.link_matched_email_prompt", title))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(VaultColor.swAccentText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(kubai: .right, size: 12)
                    .foregroundStyle(VaultColor.swAccentText)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                isHovered ? VaultColor.swAccentSoft : VaultColor.swAccentSoft.opacity(0.55),
                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(VaultColor.swAccent.opacity(isHovered ? 0.45 : 0.25), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = !isModalLocked && $0 }
        .onChange(of: isModalLocked) { _, locked in
            if locked { isHovered = false }
        }
    }
}
