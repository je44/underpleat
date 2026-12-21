import SwiftUI

private struct VaultModalLockKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isVaultModalLocked: Bool {
        get { self[VaultModalLockKey.self] }
        set { self[VaultModalLockKey.self] = newValue }
    }
}

struct WorkspaceRightPaneView: View {
    let state: WorkspaceRightState
    let actions: WorkspaceRightActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overlayController = VaultFloatingOverlayController()

    var body: some View {
        let languageRevision = L10n.state.revision
        ZStack(alignment: .bottom) {
            Color.clear.ignoresSafeArea()

            VStack(spacing: 0) {
                if state.needsSave {
                    saveFailureBanner
                }

                ZStack(alignment: .top) {
                    if state.isInitialLoading {
                        CardDetailSkeletonView(isCompact: state.isCompact)
                            .transition(.opacity)
                    } else if let editorModel = state.editorModel {
                        CardEditorView(
                            model: editorModel,
                            allCards: state.allCards,
                            privacy: state.privacy,
                            isCompact: state.isCompact,
                            onSave: actions.onSaveEditor,
                            onCancel: actions.onCancelEditor
                        )
                        .id(editorModel.draft.id)
                    } else if let card = state.selectedCard {
                        CardDetailView(
                            card: card,
                            allCards: state.allCards,
                            cardsByID: state.cardsByID,
                            selectedCategory: state.selectedCategory,
                            privacy: state.privacy,
                            maskAllFields: state.maskAllFields,
                            maskStyle: state.maskStyle,
                            isCompact: state.isCompact,
                            hasAppPassword: state.hasAppPassword,
                            revealedFieldID: state.revealedFieldID,
                            actions: actions
                        )
                        .id(card.id)
                        .transition(.opacity)
                    } else if state.selectedCategory == .template(.subscription) {
                        SubscriptionBillDashboardView(
                            cards: state.allCards,
                            privacy: state.privacy,
                            maskAllFields: state.maskAllFields,
                            maskStyle: state.maskStyle,
                            isCompact: state.isCompact,
                            actions: actions
                        )
                        .transition(.opacity)
                    } else {
                        emptySelectionView
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: state.isInitialLoading)
            }
            .id(languageRevision)

            if let clip = state.clipboardStatus {
                ClipboardBannerView(status: clip, onClear: actions.onClearClipboard)
                    .id(languageRevision)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: state.clipboardStatus != nil)
        .vaultFloatingOverlayHost(controller: overlayController)
        .environment(\.locale, L10n.locale)
        .environment(\.isVaultModalLocked, state.isModalLocked)
        .allowsHitTesting(!state.isModalLocked)
        .onChange(of: state.isModalLocked) { _, locked in
            if locked {
                overlayController.dismiss()
            }
        }
        .onChange(of: state.editorModel?.draft.id) { _, _ in
            overlayController.dismiss()
        }
        .onChange(of: state.selectedCard?.id) { _, _ in
            overlayController.dismiss()
        }
    }

    private var saveFailureBanner: some View {
        HStack(spacing: 10) {
            Image(kubai: .triangleAlert, size: 15)
                .foregroundStyle(VaultColor.swDangerInk)
            Text(L10n.text("detail.could_not_save_changes_to"))
            .font(.system(size: 12.5))
            .foregroundStyle(VaultColor.swDangerInk)
            Spacer()
            Button(L10n.text("detail.retry_save")) {
                actions.onRetrySave()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(VaultColor.swDangerBg)
        .overlay(alignment: .bottom) {
            Rectangle().fill(VaultColor.swDangerInk.opacity(0.2)).frame(height: 0.5)
        }
    }

    private var emptySelectionView: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(VaultColor.swPillBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                    .frame(width: 52, height: 52)
                Image("UnderpleatFox")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 36, height: 36)
                    .foregroundStyle(VaultColor.swInkTertiary)
            }
            .padding(.bottom, 2)

            Text(L10n.text("detail.select_an_item_to_view"))
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(VaultColor.swInk)

            Text(L10n.text("detail.select_an_item_hint"))
                .font(.system(size: 12.5))
                .foregroundStyle(VaultColor.swInkSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 280)
        }
        .padding(.horizontal, state.isCompact ? 24 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DetailTagPillButton: View {
    let tag: String
    let color: TagColor
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 5.5) {
                TagColorDot(tagColor: color, size: 8)
                Text(tag)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isHovered ? VaultColor.swInk : VaultColor.swInkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(isHovered ? VaultColor.swHover : VaultColor.swPillBg, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Detail View

struct CardDetailView: View {
    let card: Card
    let allCards: [Card]
    let cardsByID: [UUID: Card]
    let selectedCategory: CardCategory
    let privacy: VaultPrivacy
    let maskAllFields: Bool
    let maskStyle: VaultMaskStyle
    let isCompact: Bool
    let hasAppPassword: Bool
    let revealedFieldID: UUID?
    let actions: WorkspaceRightActions

    @State private var copiedFieldID: UUID?
    @State private var isBackToBillHovered = false

    private var linkedIdentityCards: [Card] {
        card.linkedIdentityIDs.compactMap { cardsByID[$0] }
    }

    private var reverseLinkedCards: [Card] {
        guard card.isIdentityCard else { return [] }
        let directIDs = Set(card.linkedIdentityIDs)
        return allCards.filter {
            $0.id != card.id && !directIDs.contains($0.id) && $0.linkedIdentityIDs.contains(card.id)
        }
    }

    private var inheritedPasswordEmailCard: Card? {
        guard card.primaryPasswordField == nil else { return nil }
        return card.credentialSourceEmailCard(in: cardsByID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if selectedCategory == .template(.subscription) {
                    Button {
                        actions.onDeselectCard()
                    } label: {
                        HStack(spacing: 5) {
                            Image(kubai: .left, size: 13)
                            Text(L10n.text("bill.back_to_overview"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            isBackToBillHovered ? VaultColor.swHover : VaultColor.swPillBg.opacity(0.75),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isBackToBillHovered = $0 }
                }

                heroHeader

                // Embedded Phone Expiry & Balance Callout / Subscription Billing & Renewal Callout (never in sidebar)
                if card.itemCategory == .phone {
                    if let expiry = card.phoneExpiry {
                        phoneExpiryCallout(expiry)
                    } else if let balance = card.phoneBalance, !balance.isEmpty {
                        phoneBalanceOnlyCallout(balance)
                    }
                } else if card.itemCategory == .subscription,
                          (card.subscriptionBilling != nil || card.subscriptionExpiry != nil) {
                    subscriptionBillingCallout(billing: card.subscriptionBilling, expiry: card.subscriptionExpiry)
                }

                // Grouped Inset Field Sections
                ForEach(Array(card.contentSections.enumerated()), id: \.element.id) { sectionIndex, section in
                    let nonEmptyFields = section.fields.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    let inheritedEmail = sectionIndex == 0 ? inheritedPasswordEmailCard : nil
                    if !nonEmptyFields.isEmpty || inheritedEmail != nil {
                        sectionCard(title: section.title, fields: nonEmptyFields, inheritedPasswordFrom: inheritedEmail)
                    }
                }

                // Bidirectional Linked Items (read-only reference display)
                if !linkedIdentityCards.isEmpty {
                    let linkedTitle: String = switch card.itemCategory {
                    case .phone: L10n.text("editor.linked_email")
                    case .email: L10n.text("editor.linked_phone_email")
                    default: L10n.text("detail.linked_identities_phone_email")
                    }
                    linkedCardsSection(
                        title: linkedTitle,
                        cards: linkedIdentityCards
                    )
                }
                if !reverseLinkedCards.isEmpty {
                    linkedCardsSection(
                        title: L10n.format("detail.linked_items", reverseLinkedCards.count),
                        cards: reverseLinkedCards
                    )
                }

                // Encrypted Backup File Copies (below Linked Items, above Tags)
                if !card.backupAttachments.isEmpty {
                    CardAttachmentsDetailSection(
                        attachments: card.backupAttachments,
                        hasAppPassword: hasAppPassword,
                        onVerifyPassword: actions.onVerifyAppPassword,
                        onCopySecret: { actions.onCopyField($0, true) }
                    )
                }

                // Compact Horizontal macOS Color Tag Pills
                let activeTags = card.normalizedTags
                if !activeTags.isEmpty {
                    let tagPalette = Card.tagColorPalette(from: allCards)
                    FlowTagsLayout(spacing: 6) {
                        ForEach(activeTags, id: \.self) { tag in
                            DetailTagPillButton(
                                tag: tag,
                                color: card.tagColor(for: tag, fallback: tagPalette),
                                onSelect: { actions.onSelectTag(tag) }
                            )
                        }
                    }
                    .padding(.top, 2)
                }

                // Quiet Metadata Footer
                HStack {
                    Text(L10n.format("detail.updated", card.updatedAt.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale))))
                    Spacer()
                }
                .font(.system(size: 11.5))
                .foregroundStyle(VaultColor.swInkTertiary)
                .padding(.top, 10)
                .overlay(alignment: .top) {
                    Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)
                }
            }
            .frame(maxWidth: 536, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, isCompact ? 24 : 32)
            .padding(.top, isCompact ? 24 : 28)
            .padding(.bottom, 76)
            .background(OverlayScrollerEnforcer())
        }
    }

    private var heroHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            CardIconView(card: card, size: 48, cornerRadius: 12)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(card.title.isEmpty ? L10n.text("list.untitled") : card.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(2)

                    Button {
                        actions.onToggleFavorite(card)
                    } label: {
                        Image(kubai: .star, size: 18)
                            .foregroundStyle(card.favorite ? VaultColor.swFavoriteInk : VaultColor.swIconInk)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(card.favorite ? L10n.text("detail.remove_from_favorites") : L10n.text("detail.add_to_favorites"))
                    .help(card.favorite ? L10n.text("detail.remove_from_favorites") : L10n.text("detail.add_to_favorites"))
                }

                HStack(spacing: 6) {
                    if card.itemCategory == .card {
                        let hideBank = privacy == .masked && maskAllFields
                        Text(hideBank ? card.itemCategory.title : (card.bankCardType?.title ?? card.itemCategory.title))
                        if !hideBank, let bank = card.providerName, !bank.isEmpty {
                            Text("·")
                            Text(bank).lineLimit(2).truncationMode(.tail).help(bank)
                        }
                    } else {
                        Text(card.itemCategory.title)
                        if let provider = card.providerName, !provider.isEmpty, privacy == .visible || card.provider != nil {
                            if case .preset = card.provider {
                                Text("·")
                                Text(provider)
                            } else if privacy == .visible {
                                Text("·")
                                Text(provider)
                            }
                        }
                    }
                    if let region = card.phoneRegion {
                        Text("·")
                        HStack(spacing: 5) {
                            RegionFlagView(regionID: region.id, size: 14, cornerRadius: 3)
                            Text("\(region.name) \(region.prefix)")
                        }
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(VaultColor.swInkSecondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                Button(L10n.text("menu.edit")) {
                    actions.onEdit(card)
                }
                .buttonStyle(MacStandardButtonStyle())
                .keyboardShortcut("e", modifiers: .command)

                Menu {
                    Button {
                        actions.onToggleFavorite(card)
                    } label: {
                        Label {
                            Text(card.favorite ? L10n.text("detail.remove_from_favorites") : L10n.text("detail.add_to_favorites"))
                        } icon: {
                            Image(kubai: card.favorite ? .starOff : .star, size: 15)
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        actions.onDelete(card)
                    } label: {
                        Label {
                            Text(L10n.text("detail.delete_item"))
                        } icon: {
                            Image(kubai: .trash, size: 15)
                        }
                    }
                } label: {
                    Image(kubai: .more, size: 18)
                        .foregroundStyle(VaultColor.swIconInk)
                        .frame(width: 28, height: 28)
                        .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.text("detail.more"))
                .help(L10n.text("detail.more"))
            }
        }
    }

    private func phoneExpiryCallout(_ expiry: PhoneExpiry) -> some View {
        let status = expiry.status(at: .now)
        let isDanger = status == .expired
        let bg = isDanger ? VaultColor.swDangerBg : VaultColor.swWarnBg
        let ink = isDanger ? VaultColor.swDangerInk : VaultColor.swWarnInk
        let balance = card.phoneBalance?.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 12) {
            Image(kubai: isDanger ? .triangleAlert : .clock, size: 18)
                .foregroundStyle(ink)

            VStack(alignment: .leading, spacing: 4) {
                Text(expiry.detailHeadline())
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ink)

                HStack(spacing: 6) {
                    if let balance, !balance.isEmpty {
                        Text(L10n.format("detail.balance", balance))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(VaultColor.swInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(VaultColor.swCardBg.opacity(0.85), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    if let cycle = expiry.cycle {
                        Text(cycle.shortTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ink.opacity(0.22), lineWidth: 0.5)
        )
    }

    private func subscriptionBillingCallout(billing: SubscriptionBilling?, expiry: PhoneExpiry?) -> some View {
        let status = expiry?.status(at: .now, kind: .subscription) ?? .upcoming
        let isMaskedAmount = privacy == .masked && maskAllFields
        let bg: Color
        let ink: Color
        let borderColor: Color
        let iconName: KubaiLineIcon
        switch status {
        case .expired:
            bg = VaultColor.swDangerBg
            ink = VaultColor.swDangerInk
            borderColor = ink.opacity(0.22)
            iconName = .triangleAlert
        case .soon:
            bg = VaultColor.swWarnBg
            ink = VaultColor.swWarnInk
            borderColor = ink.opacity(0.22)
            iconName = .bellDot
        case .upcoming:
            bg = VaultColor.swCardBg
            ink = VaultColor.swInk
            borderColor = VaultColor.swCardBorder
            iconName = .clock
        }
        let hintColor = status == .upcoming ? VaultColor.swInkSecondary : ink.opacity(0.9)
        let cycleBg = status == .upcoming ? VaultColor.swPillBg : ink.opacity(0.12)
        let cycleInk = status == .upcoming ? VaultColor.swInkSecondary : ink

        return VStack(alignment: .leading, spacing: 10) {
            if let billing {
                HStack(alignment: .center, spacing: 10) {
                    Image(kubai: .receipt, size: 18)
                        .foregroundStyle(status == .upcoming ? ItemCategory.subscription.semanticColor : ink)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if isMaskedAmount {
                                MaskedValueView(
                                    style: maskStyle,
                                    size: .compact,
                                    seed: Int(card.id.uuid.1),
                                    characterCount: max(5, billing.formattedCharge.count)
                                )
                            } else {
                                Text(billing.formattedCharge)
                                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(status == .upcoming ? VaultColor.swInk : ink)
                            }
                            Text("/ \(billing.cycle.shortUnit)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(hintColor)

                            Text(billing.cycle.planTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(cycleInk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(cycleBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }

                        if !isMaskedAmount {
                            let otherCycles = SubscriptionCycle.allCases.filter { $0 != billing.cycle }
                            let equivalentText = otherCycles
                                .map { "\(billing.formattedEquivalent(as: $0))/\($0.shortUnit)" }
                                .joined(separator: " · ")
                            Text(L10n.format("editor.subscription_equivalent_preview", equivalentText))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(hintColor)
                        }
                    }

                    Spacer(minLength: 8)
                }
            }

            if billing != nil && expiry != nil {
                Rectangle()
                    .fill(status == .upcoming ? VaultColor.swHairline : ink.opacity(0.16))
                    .frame(height: 0.5)
            }

            if let expiry {
                HStack(spacing: 12) {
                    Image(kubai: iconName, size: 18)
                        .foregroundStyle(status == .upcoming ? VaultColor.swAccentText : ink)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(expiry.detailHeadline(kind: .subscription))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ink)

                        if let message = expiry.detailReminderMessage(kind: .subscription) {
                            Text(message)
                                .font(.system(size: 11.5))
                                .foregroundStyle(hintColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if billing == nil, let cycle = expiry.cycle {
                            Text(SubscriptionCycle(renewalCycle: cycle).planTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(cycleInk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(cycleBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }

                    Spacer(minLength: 8)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.5)
        )
    }

    private func phoneBalanceOnlyCallout(_ balance: String) -> some View {
        HStack(spacing: 10) {
            Image(kubai: .creditCard, size: 18)
                .foregroundStyle(VaultColor.swAccentText)

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.text("editor.current_balance"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInkSecondary)
                Text(balance)
                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(VaultColor.swInk)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
        )
    }

    private func sectionCard(title: String, fields: [CardField], inheritedPasswordFrom sourceEmail: Card? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VaultColor.swInkSecondary)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                    if index > 0 {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                    DetailFieldRow(
                        field: field,
                        displayValue: card.displayValue(for: field),
                        privacy: privacy,
                        maskAllFields: maskAllFields,
                        maskStyle: maskStyle,
                        isRevealed: revealedFieldID == field.id,
                        isCopied: copiedFieldID == field.id,
                        onToggleReveal: { actions.onToggleReveal(field.id) },
                        onCopy: {
                            let value = card.displayValue(for: field)
                            if actions.onCopyField(value, field.isSensitiveMasked) {
                                copiedFieldID = field.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    if copiedFieldID == field.id { copiedFieldID = nil }
                                }
                            }
                        }
                    )
                }

                if let sourceEmail {
                    if !fields.isEmpty {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                    let passwordField = sourceEmail.primaryPasswordField
                    InheritedPasswordDetailRow(
                        sourceEmail: sourceEmail,
                        passwordField: passwordField,
                        privacy: privacy,
                        maskAllFields: maskAllFields,
                        maskStyle: maskStyle,
                        isRevealed: passwordField.map { revealedFieldID == $0.id } ?? false,
                        isCopied: passwordField.map { copiedFieldID == $0.id } ?? false,
                        onOpenSourceEmail: { actions.onSelectCard(sourceEmail.id) },
                        onToggleReveal: {
                            if let passwordField { actions.onToggleReveal(passwordField.id) }
                        },
                        onCopy: {
                            guard let passwordField else { return }
                            if actions.onCopyField(passwordField.value, true) {
                                copiedFieldID = passwordField.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    if copiedFieldID == passwordField.id { copiedFieldID = nil }
                                }
                            }
                        }
                    )
                }
            }
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.03), radius: 2, y: 1)
        }
    }

    private func linkedCardsSection(title: String, cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VaultColor.swInkSecondary)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, linked in
                    if index > 0 {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                    LinkedCardDetailRow(
                        linked: linked,
                        privacy: privacy,
                        maskAllFields: maskAllFields,
                        maskStyle: maskStyle,
                        onSelect: { actions.onSelectCard(linked.id) }
                    )
                }
            }
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.03), radius: 2, y: 1)
        }
    }
}

private enum DetailRowMetrics {
    /// Fixed single-line label height shared by `DetailFieldRow` and `InheritedPasswordDetailRow`
    /// so adding the linked-email source badge never shifts row height or Y coordinates across cards.
    static let labelHeight: CGFloat = 17
}

private struct InheritedPasswordDetailRow: View {
    let sourceEmail: Card
    let passwordField: CardField?
    let privacy: VaultPrivacy
    let maskAllFields: Bool
    let maskStyle: VaultMaskStyle
    let isRevealed: Bool
    let isCopied: Bool
    let onOpenSourceEmail: () -> Void
    let onToggleReveal: () -> Void
    let onCopy: () -> Void

    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isRowHovered = false
    @State private var isSourceHovered = false

    private var sourceTitle: String {
        sourceEmail.title.isEmpty ? L10n.text("list.untitled") : sourceEmail.title
    }

    private var canMask: Bool {
        guard let passwordField else { return false }
        return privacy == .masked && privacy.isMaskedByPolicy(passwordField, maskAll: maskAllFields)
    }

    private var isMasked: Bool {
        guard let passwordField else { return false }
        return privacy.hidesValue(for: passwordField, revealed: isRevealed, maskAll: maskAllFields)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(L10n.text("card.password"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .fixedSize(horizontal: true, vertical: false)

                    Button(action: onOpenSourceEmail) {
                        HStack(spacing: 3.5) {
                            CardIconView(card: sourceEmail, size: 11, cornerRadius: 3)
                            Text(L10n.format("detail.from_linked_email", sourceTitle))
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Image(kubai: .right, size: 9.5)
                        }
                        .foregroundStyle(isSourceHovered ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                        .padding(.horizontal, 5.5)
                        .frame(height: DetailRowMetrics.labelHeight)
                        .background(
                            isSourceHovered ? VaultColor.swAccentSoft : VaultColor.swPillBg,
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { isSourceHovered = !isModalLocked && $0 }
                    .onChange(of: isModalLocked) { _, locked in
                        if locked { isSourceHovered = false }
                    }
                    .help(L10n.format("detail.open_linked_item", sourceTitle))
                    .accessibilityLabel(L10n.format("detail.open_linked_item", sourceTitle))
                }
                .frame(height: DetailRowMetrics.labelHeight, alignment: .leading)

                if let passwordField {
                    if isMasked {
                        MaskedValueView(
                            style: maskStyle,
                            size: .regular,
                            seed: Int(passwordField.id.uuid.0),
                            characterCount: passwordField.value.count
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(passwordField.value)
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(VaultColor.swInk)
                            .textSelection(.disabled)
                            .frame(maxWidth: .infinity, minHeight: MaskedValueView.Size.regular.lineHeight, alignment: .leading)
                    }
                } else {
                    Text(L10n.format("detail.follows_linked_email_login", sourceTitle))
                        .font(.system(size: 13))
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .frame(maxWidth: .infinity, minHeight: MaskedValueView.Size.regular.lineHeight, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if passwordField != nil {
                HStack(spacing: 4) {
                    if canMask {
                        Button(action: onToggleReveal) {
                            Image(kubai: isRevealed ? .eyeOff : .eye, size: 17)
                                .foregroundStyle(VaultColor.swIconInk)
                                .frame(width: 28, height: 28)
                                .background(isRowHovered ? VaultColor.swIconHover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isRevealed ? L10n.text("masked.hide_value") : L10n.text("detail.reveal_temporarily"))
                        .help(isRevealed ? L10n.text("masked.hide_value") : L10n.text("detail.reveal_temporarily"))
                    }

                    Button(action: onCopy) {
                        ZStack {
                            HStack(spacing: 4) {
                                Image(kubai: .check, size: 16)
                                Text(L10n.text("detail.copied"))
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .hidden()

                            HStack(spacing: 4) {
                                Image(kubai: isCopied ? .check : .copy, size: 16)
                                    .foregroundStyle(isCopied ? VaultColor.swSuccessInk : VaultColor.swIconInk)
                                Text(isCopied ? L10n.text("detail.copied") : L10n.text("menu.copy"))
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .foregroundStyle(isCopied ? VaultColor.swSuccessInk : VaultColor.swInkSecondary)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(
                            isCopied ? VaultColor.swSuccessBg : (isRowHovered ? VaultColor.swIconHover : .clear),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.text("detail.copy_auto_clears_in_30s"))
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isRowHovered ? VaultColor.swHover.opacity(0.65) : .clear)
        .onHover { isRowHovered = !isModalLocked && $0 }
        .onChange(of: isModalLocked) { _, locked in
            if locked { isRowHovered = false }
        }
    }
}

private struct LinkedCardDetailRow: View {
    let linked: Card
    let privacy: VaultPrivacy
    let maskAllFields: Bool
    let maskStyle: VaultMaskStyle
    let onSelect: () -> Void

    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isHovered = false

    var body: some View {
        let fields = linked.linkedDisplayFields
        let linkedTitle = linked.title.isEmpty ? L10n.text("list.untitled") : linked.title

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        CardIconView(card: linked, size: 26, cornerRadius: 6.5)

                        Text(linkedTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(VaultColor.swInk)
                            .lineLimit(1)

                        Text(linked.itemCategory.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VaultColor.swInkTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(VaultColor.swPillBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                        Spacer(minLength: 0)
                    }

                    if !fields.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(fields) { field in
                                let masked = privacy.hidesValue(for: field, revealed: false, maskAll: maskAllFields)
                                let displayValue = linked.displayValue(for: field)
                                HStack(alignment: .top, spacing: 10) {
                                    Text(field.label)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(VaultColor.swInkSecondary)
                                        .frame(minWidth: 76, minHeight: MaskedValueView.Size.compact.lineHeight, alignment: .leading)

                                    if masked {
                                        MaskedValueView(
                                            style: maskStyle,
                                            size: .compact,
                                            seed: Int(field.id.uuid.0),
                                            characterCount: displayValue.count
                                        )
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    } else {
                                        Text(displayValue)
                                            .font(.system(size: 13))
                                            .foregroundStyle(field.kind == .url ? VaultColor.swAccentText : VaultColor.swInk)
                                            .textSelection(.disabled)
                                            .frame(maxWidth: .infinity, minHeight: MaskedValueView.Size.compact.lineHeight, alignment: .leading)
                                    }
                                }
                            }
                        }
                        .padding(.leading, 36)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(kubai: .right, size: 14)
                    .foregroundStyle(isHovered ? VaultColor.swIconInk : VaultColor.swInkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? VaultColor.swHover.opacity(0.65) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = !isModalLocked && $0 }
        .onChange(of: isModalLocked) { _, locked in
            if locked { isHovered = false }
        }
        .help(L10n.format("detail.open_linked_item", linkedTitle))
        .accessibilityLabel(L10n.format("detail.open_linked_item", linkedTitle))
    }
}

private struct DetailFieldRow: View {
    let field: CardField
    let displayValue: String
    let privacy: VaultPrivacy
    let maskAllFields: Bool
    let maskStyle: VaultMaskStyle
    let isRevealed: Bool
    let isCopied: Bool
    let onToggleReveal: () -> Void
    let onCopy: () -> Void

    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isHovered = false

    private var canMask: Bool {
        privacy == .masked && privacy.isMaskedByPolicy(field, maskAll: maskAllFields)
    }

    private var isMasked: Bool {
        privacy.hidesValue(for: field, revealed: isRevealed, maskAll: maskAllFields)
    }

    var body: some View {
        HStack(alignment: field.kind == .note ? .top : .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(field.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInkSecondary)
                    .frame(minHeight: DetailRowMetrics.labelHeight, alignment: .leading)

                if isMasked {
                    MaskedValueView(
                        style: maskStyle,
                        size: .regular,
                        seed: Int(field.id.uuid.0),
                        characterCount: displayValue.count
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(displayValue)
                        .font(field.kind.isMonospacedValue
                              ? .system(size: 13.5, design: .monospaced)
                              : .system(size: 13.5))
                        .foregroundStyle(field.kind == .url ? VaultColor.swAccentText : VaultColor.swInk)
                        .textSelection(.disabled)
                        .lineSpacing(field.kind == .note ? 4 : 0)
                        .frame(maxWidth: .infinity, minHeight: MaskedValueView.Size.regular.lineHeight, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if canMask {
                    Button {
                        onToggleReveal()
                    } label: {
                        Image(kubai: isRevealed ? .eyeOff : .eye, size: 17)
                            .foregroundStyle(VaultColor.swIconInk)
                            .frame(width: 28, height: 28)
                            .background(isHovered ? VaultColor.swIconHover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRevealed ? L10n.text("masked.hide_value") : L10n.text("detail.reveal_temporarily"))
                    .help(isRevealed ? L10n.text("masked.hide_value") : L10n.text("detail.reveal_temporarily"))
                }

                Button {
                    onCopy()
                } label: {
                    ZStack {
                        HStack(spacing: 4) {
                            Image(kubai: .check, size: 16)
                            Text(L10n.text("detail.copied"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .hidden()

                        HStack(spacing: 4) {
                            Image(kubai: isCopied ? .check : .copy, size: 16)
                                .foregroundStyle(isCopied ? VaultColor.swSuccessInk : VaultColor.swIconInk)
                            Text(isCopied ? L10n.text("detail.copied") : L10n.text("menu.copy"))
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .foregroundStyle(isCopied ? VaultColor.swSuccessInk : VaultColor.swInkSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        isCopied ? VaultColor.swSuccessBg : (isHovered ? VaultColor.swIconHover : .clear),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .help(L10n.text("detail.copy_auto_clears_in_30s"))
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isHovered ? VaultColor.swHover.opacity(0.65) : .clear)
        .onHover { isHovered = !isModalLocked && $0 }
        .onChange(of: isModalLocked) { _, locked in
            if locked { isHovered = false }
        }
    }
}

// MARK: - Floating Global Clipboard Countdown Pill

struct ClipboardBannerView: View {
    let status: ClipboardStatus
    let onClear: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(ceil(status.expiresAt.timeIntervalSince(context.date))))
            if remaining > 0 {
                HStack(spacing: 10) {
                    Circle()
                        .fill(status.isSecret ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)

                    Text(
                        status.isSecret
                        ? L10n.format("detail.secret_copied_clears_in_s", remaining)
                        : L10n.format("detail.copied_clears_in_s", remaining)
                    )
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(VaultColor.swInk)

                    Button(L10n.text("settings.clear_now")) {
                        onClear()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VaultColor.swAccentText)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
            }
        }
    }
}

// MARK: - Shared SwiftUI Button Styles & Flow Layout

struct MacStandardButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(VaultColor.swInk)
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: compact ? 25 : 28)
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.05), radius: 1, y: 0.5)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct MacPrimaryButtonStyle: ButtonStyle {
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 13.5 : 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, large ? 22 : 13)
            .frame(height: large ? 36 : 28)
            .background(VaultColor.swAccent, in: RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous))
            .shadow(color: VaultColor.swAccent.opacity(0.25), radius: 3, y: 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct FlowTagsLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 600
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Detail Pane Initial Loading Skeleton

private struct CardDetailSkeletonView: View {
    let isCompact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmerPhase: CGFloat = -0.8

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Hero header matching CardDetailView (48x48 avatar + name + subtitle + action buttons)
                HStack(alignment: .top, spacing: 14) {
                    skeletonBox(cornerRadius: 12)
                        .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 7) {
                        skeletonBox(cornerRadius: 5)
                            .frame(width: 176, height: 18)
                        skeletonBox(cornerRadius: 4)
                            .frame(width: 122, height: 11)
                    }
                    .padding(.top, 3)

                    Spacer(minLength: 12)

                    HStack(spacing: 6) {
                        skeletonBox(cornerRadius: 6)
                            .frame(width: 52, height: 28)
                        skeletonBox(cornerRadius: 6)
                            .frame(width: 28, height: 28)
                    }
                }

                // Primary fields card matching sectionCard geometry (two structured body rows)
                VStack(alignment: .leading, spacing: 6) {
                    skeletonBox(cornerRadius: 3.5)
                        .frame(width: 72, height: 10)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        skeletonFieldRow(labelWidth: 74, valueTrailingInset: 96)
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                        skeletonFieldRow(labelWidth: 92, valueTrailingInset: 168)
                    }
                    .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.03), radius: 2, y: 1)
                }

                // Secondary card with two clean lines of body text
                VStack(alignment: .leading, spacing: 6) {
                    skeletonBox(cornerRadius: 3.5)
                        .frame(width: 58, height: 10)
                        .padding(.horizontal, 6)

                    VStack(alignment: .leading, spacing: 9) {
                        skeletonBox(cornerRadius: 4)
                            .frame(height: 12.5)
                            .padding(.trailing, 54)
                        skeletonBox(cornerRadius: 4)
                            .frame(height: 12.5)
                            .padding(.trailing, 156)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.03), radius: 2, y: 1)
                }

                // Quiet metadata footer matching CardDetailView
                HStack {
                    skeletonBox(cornerRadius: 3.5)
                        .frame(width: 136, height: 10)
                    Spacer()
                }
                .padding(.top, 10)
                .overlay(alignment: .top) {
                    Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)
                }
            }
            .frame(maxWidth: 536, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, isCompact ? 24 : 32)
            .padding(.top, isCompact ? 24 : 28)
            .padding(.bottom, 76)
            .background(OverlayScrollerEnforcer())
        }
        .onAppear {
            guard !reduceMotion else { return }
            shimmerPhase = -0.8
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.8
            }
        }
    }

    private func skeletonFieldRow(labelWidth: CGFloat, valueTrailingInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            skeletonBox(cornerRadius: 3.5)
                .frame(width: labelWidth, height: 10)
            skeletonBox(cornerRadius: 4)
                .frame(height: 14)
                .padding(.trailing, valueTrailingInset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func skeletonBox(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return shape
            .fill(VaultColor.swSkeletonBase)
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        let width = max(proxy.size.width, 1)
                        LinearGradient(
                            colors: [
                                VaultColor.swSkeletonHighlight.opacity(0),
                                VaultColor.swSkeletonHighlight,
                                VaultColor.swSkeletonHighlight.opacity(0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: width * 0.65)
                        .offset(x: shimmerPhase * width)
                    }
                }
            }
            .clipShape(shape)
    }
}

/// Forces the enclosing SwiftUI ScrollView's underlying NSScrollView to use `.overlay` scrollers
/// so a legacy 15pt right-hand scrollbar gutter never breaks left/right symmetric whitespace.
struct OverlayScrollerEnforcer: NSViewRepresentable {
    func makeNSView(context: Context) -> OverlayScrollerAnchorView {
        OverlayScrollerAnchorView()
    }

    func updateNSView(_ nsView: OverlayScrollerAnchorView, context: Context) {
        nsView.enforceOverlayScroller()
    }
}

final class OverlayScrollerAnchorView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        enforceOverlayScroller()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        enforceOverlayScroller()
    }

    override func layout() {
        super.layout()
        enforceOverlayScroller()
    }

    func enforceOverlayScroller() {
        guard let scrollView = enclosingScrollView else { return }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        scrollView.autohidesScrollers = true
    }
}
