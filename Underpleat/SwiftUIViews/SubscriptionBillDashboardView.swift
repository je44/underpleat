import SwiftUI

/// Visual offline billing overview displayed in the right pane when viewing the Subscriptions category
/// with no individual card selected.
///
/// Information hierarchy follows three strict rules:
/// 1. Weakest sufficient separator (whitespace -> hairline -> tonal fill -> border ONLY for individually actionable controls).
/// 2. Consistent spatial coordinates (4-corner grammar across currency chips, spend overview, and every service row).
/// 3. Chunk related short facts into columns; let long visual bars and primary totals own full rows.
struct SubscriptionBillDashboardView: View {
    let cards: [Card]
    let privacy: VaultPrivacy
    let maskAllFields: Bool
    let maskStyle: VaultMaskStyle
    let isCompact: Bool
    let actions: WorkspaceRightActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var selectedPeriod: SubscriptionCycle = .monthly
    @State private var selectedCurrencyCode: String?
    @State private var hoveredItemID: UUID?
    @State private var hoveredRenewalID: UUID?
    @State private var hoveredUnpricedID: UUID?
    @State private var hoveredCurrencyCode: String?
    @State private var hoveredPeriod: SubscriptionCycle?
    @State private var hoveredMetricPeriod: SubscriptionCycle?

    private static let slicePalette: [Color] = [
        Color(nsColor: dynColor(light: hexColor(0x0D9471), dark: hexColor(0x19C396))),
        Color(nsColor: dynColor(light: hexColor(0x007AFF), dark: hexColor(0x3B9BFF))),
        Color(nsColor: dynColor(light: hexColor(0x5856D6), dark: hexColor(0x8380FF))),
        Color(nsColor: dynColor(light: hexColor(0xD97706), dark: hexColor(0xFFB340))),
        Color(nsColor: dynColor(light: hexColor(0xD6336C), dark: hexColor(0xFF5C8A))),
        Color(nsColor: dynColor(light: hexColor(0x1C9EB8), dark: hexColor(0x40C8E0))),
        Color(nsColor: dynColor(light: hexColor(0x9C36B5), dark: hexColor(0xC96BF8))),
        Color(nsColor: dynColor(light: hexColor(0x64748B), dark: hexColor(0x94A3B8)))
    ]

    private var isAmountMasked: Bool {
        privacy == .masked && maskAllFields
    }

    private var summary: SubscriptionBillSummary {
        SubscriptionBillSummary.build(from: cards, at: .now)
    }

    private func activeCurrencyGroup(in summary: SubscriptionBillSummary) -> SubscriptionBillSummary.CurrencyGroup? {
        if let code = selectedCurrencyCode,
           let match = summary.currencyGroups.first(where: { $0.currencyCode == code }) {
            return match
        }
        return summary.currencyGroups.first
    }

    private func sliceColor(at index: Int) -> Color {
        Self.slicePalette[index % Self.slicePalette.count]
    }

    var body: some View {
        let currentSummary = summary
        if currentSummary.totalSubscriptionCount == 0 {
            emptyBillView
        } else {
            ScrollView {
                // Rule 1: generous 28pt whitespace separates major zones without heavy outer boxes.
                VStack(alignment: .leading, spacing: 28) {
                    dashboardHeader(summary: currentSummary)

                    if !currentSummary.currencyGroups.isEmpty {
                        spendOverviewZone(summary: currentSummary)

                        if let group = activeCurrencyGroup(in: currentSummary) {
                            costBreakdownZone(group: group, showCurrencyCode: currentSummary.currencyGroups.count > 1)
                        }
                    }

                    if !currentSummary.upcomingRenewals.isEmpty {
                        upcomingRenewalsZone(renewals: currentSummary.upcomingRenewals)
                    }

                    if !currentSummary.unpricedCards.isEmpty {
                        unpricedSubscriptionsZone(cards: currentSummary.unpricedCards)
                    }
                }
                .frame(maxWidth: 568, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, isCompact ? 24 : 32)
                .padding(.top, isCompact ? 24 : 28)
                .padding(.bottom, 76)
                .background(OverlayScrollerEnforcer())
            }
            .onChange(of: isModalLocked) { _, locked in
                if locked {
                    hoveredItemID = nil
                    hoveredRenewalID = nil
                    hoveredUnpricedID = nil
                    hoveredCurrencyCode = nil
                    hoveredPeriod = nil
                    hoveredMetricPeriod = nil
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyBillView: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(ItemCategory.subscription.monogramBgColor)
                    .frame(width: 52, height: 52)
                Image(kubai: .receipt, size: 24)
                    .foregroundStyle(ItemCategory.subscription.semanticColor)
            }
            .padding(.bottom, 2)

            Text(L10n.text("bill.empty.title"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(VaultColor.swInk)

            Text(L10n.text("bill.empty.subtitle"))
                .font(.system(size: 12.5))
                .foregroundStyle(VaultColor.swInkSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 320)

            Button(L10n.text("bill.empty.add_button")) {
                actions.onCreateSubscription()
            }
            .buttonStyle(MacPrimaryButtonStyle())
            .padding(.top, 4)
        }
        .padding(.horizontal, isCompact ? 24 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Zone 0: Header (Whitespace & Typographic Contrast Only)

    private func dashboardHeader(summary: SubscriptionBillSummary) -> some View {
        let hasExpired = summary.upcomingRenewals.contains { $0.status == .expired }

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text("bill.title"))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(VaultColor.swInk)

                HStack(spacing: 5) {
                    Text(
                        L10n.format(
                            "bill.subtitle_summary",
                            summary.totalSubscriptionCount,
                            summary.pricedCount
                        )
                    )
                    .foregroundStyle(VaultColor.swInkSecondary)

                    if summary.overdueOrSoonCount > 0 {
                        Text("·")
                            .foregroundStyle(VaultColor.swInkTertiary)
                        Text(L10n.format("bill.due_soon_badge", summary.overdueOrSoonCount))
                            .fontWeight(.medium)
                            .foregroundStyle(hasExpired ? VaultColor.swDangerInk : VaultColor.swWarnInk)
                    }
                }
                .font(.system(size: 12.5))
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !summary.currencyGroups.isEmpty {
                periodSegmentedControl
            }
        }
    }

    private var periodSegmentedControl: some View {
        HStack(spacing: 2) {
            ForEach(SubscriptionCycle.allCases) { period in
                let isSelected = selectedPeriod == period
                let isHovered = hoveredPeriod == period
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        selectedPeriod = period
                    }
                } label: {
                    Text(period.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? VaultColor.swInk : VaultColor.swInkSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(VaultColor.swCardBg)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                                    )
                                    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(VaultColor.swHover)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { over in
                    hoveredPeriod = (!isModalLocked && over) ? period : (hoveredPeriod == period ? nil : hoveredPeriod)
                }
            }
        }
        .padding(2.5)
        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Zone 1: Spend Overview (Actionable Currency Chips + Borderless Tonal Summary Block)

    private func spendOverviewZone(summary: SubscriptionBillSummary) -> some View {
        let activeGroup = activeCurrencyGroup(in: summary) ?? summary.currencyGroups[0]
        let isMultiCurrency = summary.currencyGroups.count > 1

        return VStack(alignment: .leading, spacing: 10) {
            // Multi-currency chips sit OUTSIDE the summary block (no box-in-box);
            // each chip is individually clickable, so it carries a clean border.
            if isMultiCurrency {
                Group {
                    if summary.currencyGroups.count <= 3 {
                        HStack(spacing: 8) {
                            ForEach(summary.currencyGroups) { group in
                                currencySelectorChip(group: group, isSelected: group.currencyCode == activeGroup.currencyCode)
                            }
                        }
                    } else {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: isCompact ? 148 : 164), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(summary.currencyGroups) { group in
                                currencySelectorChip(group: group, isSelected: group.currencyCode == activeGroup.currencyCode)
                            }
                        }
                    }
                }
            }

            // Passive summary surface: soft tonal fill ONLY (no outer border, no shadow).
            VStack(alignment: .leading, spacing: 14) {
                // 4-Corner Header inside summary block:
                // Top-Left = metric scope + currency; Top-Right = grouped cycle mix block.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(periodSpendHeading(for: selectedPeriod))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(VaultColor.swInkSecondary)

                        Text("·")
                            .font(.system(size: 12))
                            .foregroundStyle(VaultColor.swInkTertiary)

                        CurrencyFlagView(currency: activeGroup.currency, size: 13, cornerRadius: 3)

                        Text(activeGroup.currencyCode)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(VaultColor.swInkSecondary)
                    }

                    Spacer(minLength: 8)

                    Text(cycleMixLine(for: activeGroup))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(VaultColor.swInkTertiary)
                        .lineLimit(1)
                }

                // Rule 3: primary spend figure owns a full uncluttered row.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    amountText(
                        activeGroup.currency.format(activeGroup.total(for: selectedPeriod)),
                        seed: activeGroup.currencyCode.hashValue ^ selectedPeriod.hashValue,
                        font: .system(size: 32, weight: .bold, design: .rounded).monospacedDigit(),
                        color: VaultColor.swInk
                    )

                    Text("/ \(selectedPeriod.shortUnit)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkTertiary)
                }

                Rectangle()
                    .fill(VaultColor.swHairline)
                    .frame(height: 0.5)

                // Rule 3: short related equivalents grouped side-by-side in 3 equal columns.
                HStack(spacing: 0) {
                    ForEach(Array(SubscriptionCycle.allCases.enumerated()), id: \.element.id) { idx, cycle in
                        if idx > 0 {
                            Rectangle()
                                .fill(VaultColor.swHairline)
                                .frame(width: 0.5, height: 26)
                        }
                        let highlighted = cycle == selectedPeriod
                        let hovered = hoveredMetricPeriod == cycle
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                selectedPeriod = cycle
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cycle.title)
                                    .font(.system(size: 11, weight: highlighted ? .semibold : .medium))
                                    .foregroundStyle(highlighted ? VaultColor.swAccentText : VaultColor.swInkTertiary)

                                amountText(
                                    activeGroup.currency.format(activeGroup.total(for: cycle)),
                                    seed: idx ^ activeGroup.currencyCode.hashValue,
                                    font: .system(size: 13.5, weight: highlighted ? .semibold : .medium).monospacedDigit(),
                                    color: highlighted ? VaultColor.swInk : VaultColor.swInkSecondary
                                )
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                hovered && !highlighted ? VaultColor.swHover : .clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, idx == 0 ? -8 : 4)
                        .padding(.trailing, idx == 2 ? -8 : 4)
                        .onHover { over in
                            hoveredMetricPeriod = (!isModalLocked && over) ? cycle : (hoveredMetricPeriod == cycle ? nil : hoveredMetricPeriod)
                        }
                    }
                }
            }
            .padding(16)
            .background(VaultColor.swInputBg.opacity(0.62), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func currencySelectorChip(group: SubscriptionBillSummary.CurrencyGroup, isSelected: Bool) -> some View {
        let isHovered = hoveredCurrencyCode == group.currencyCode
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                selectedCurrencyCode = group.currencyCode
                hoveredItemID = nil
            }
        } label: {
            // Fixed 4-corner layout: Top-Left currency, Top-Right count, Bottom-Left amount.
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    CurrencyFlagView(currency: group.currency, size: 14, cornerRadius: 3)
                    Text(group.currencyCode)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swInk)

                    Spacer(minLength: 4)

                    Text(L10n.format("bill.service_count_short", group.items.count))
                        .font(.system(size: 11))
                        .foregroundStyle(VaultColor.swInkTertiary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    amountText(
                        group.currency.format(group.total(for: selectedPeriod)),
                        seed: group.currencyCode.hashValue,
                        font: .system(size: 17, weight: .semibold, design: .rounded).monospacedDigit(),
                        color: VaultColor.swInk
                    )
                    Text("/\(selectedPeriod.shortUnit)")
                        .font(.system(size: 11))
                        .foregroundStyle(VaultColor.swInkTertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? VaultColor.swAccentSoft.opacity(0.42)
                    : (isHovered ? VaultColor.swHover : VaultColor.swCardBg),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected ? VaultColor.swAccent.opacity(0.6) : VaultColor.swCardBorder,
                        lineWidth: isSelected ? 1 : 0.5
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            hoveredCurrencyCode = (!isModalLocked && over) ? group.currencyCode : (hoveredCurrencyCode == group.currencyCode ? nil : hoveredCurrencyCode)
        }
    }

    private func cycleMixLine(for group: SubscriptionBillSummary.CurrencyGroup) -> String {
        var parts: [String] = []
        if let m = group.cycleCounts[.monthly], m > 0 {
            parts.append(L10n.format("bill.mix.monthly", m))
        }
        if let q = group.cycleCounts[.quarterly], q > 0 {
            parts.append(L10n.format("bill.mix.quarterly", q))
        }
        if let y = group.cycleCounts[.yearly], y > 0 {
            parts.append(L10n.format("bill.mix.yearly", y))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Zone 2: Cost Breakdown (Full-Width Proportion Bar + Hairline 4-Corner List, No Outer Card)

    private func costBreakdownZone(group: SubscriptionBillSummary.CurrencyGroup, showCurrencyCode: Bool) -> some View {
        let hoveredItem = hoveredItemID.flatMap { id in group.items.first(where: { $0.id == id }) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L10n.text("bill.section.breakdown"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VaultColor.swInkSecondary)

                if showCurrencyCode {
                    Text("·")
                        .font(.system(size: 12))
                        .foregroundStyle(VaultColor.swInkTertiary)
                    Text(group.currencyCode)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(VaultColor.swInkTertiary)
                }

                Spacer(minLength: 8)

                if let hoveredItem {
                    let pct = Int((group.share(of: hoveredItem) * 100).rounded())
                    Text("\(hoveredItem.card.title) · \(pct)%")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(1)
                } else {
                    Text(L10n.format("bill.normalized_label", selectedPeriod.title))
                        .font(.system(size: 11.5))
                        .foregroundStyle(VaultColor.swInkTertiary)
                }
            }

            // Rule 3: full-width stacked proportion bar (macOS Storage style) replaces duplicate donut legend.
            SubscriptionProportionBar(
                segments: group.items.enumerated().map { idx, item in
                    SubscriptionProportionBar.Segment(
                        id: item.id,
                        fraction: group.share(of: item),
                        color: sliceColor(at: idx)
                    )
                },
                hoveredID: hoveredItemID,
                onHover: { id in
                    guard !isModalLocked else { return }
                    hoveredItemID = id
                },
                onSelect: { id in
                    actions.onSelectCard(id)
                }
            )
            .padding(.bottom, 2)

            // Single unified 4-corner ledger separated strictly by hairlines (zero outer box).
            VStack(spacing: 0) {
                ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.leading, 38)
                    }
                    breakdownRow(
                        item: item,
                        share: group.share(of: item),
                        color: sliceColor(at: idx),
                        isHovered: hoveredItemID == item.id
                    )
                }
            }
        }
    }

    private func breakdownRow(
        item: SubscriptionBillSummary.BilledItem,
        share: Double,
        color: Color,
        isHovered: Bool
    ) -> some View {
        let pct = Int((share * 100).rounded())
        let cadenceSubtitle: String = {
            if item.billing.cycle == selectedPeriod || isAmountMasked {
                return item.billing.cycle.planTitle
            }
            return "\(item.billing.cycle.planTitle) · \(L10n.format("bill.billed_as", item.billing.formattedPerCycle))"
        }()

        return Button {
            actions.onSelectCard(item.card.id)
        } label: {
            // Fixed 4-corner layout (identical vertical icon/title rail across all sections):
            // Top-Left: Title | Bottom-Left: Cycle & original charge
            // Top-Right: Normalized amount | Bottom-Right: Color dot + Share %
            HStack(spacing: 10) {
                CardIconView(card: item.card, size: 28, cornerRadius: 7)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.card.title.isEmpty ? L10n.text("list.untitled") : item.card.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(1)

                    Text(cadenceSubtitle)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                VStack(alignment: .trailing, spacing: 2) {
                    amountText(
                        "\(item.billing.formattedEquivalent(as: selectedPeriod))/\(selectedPeriod.shortUnit)",
                        seed: item.id.hashValue,
                        font: .system(size: 13.5, weight: .semibold).monospacedDigit(),
                        color: VaultColor.swInk
                    )

                    HStack(spacing: 5) {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                        Text("\(pct)%")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(VaultColor.swInkSecondary)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .background(
                isHovered ? VaultColor.swHover : .clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .onHover { over in
            hoveredItemID = (!isModalLocked && over) ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
    }

    // MARK: - Zone 3: Upcoming Renewals (Same 4-Corner Coordinate Grammar, Hairline Separated)

    private func upcomingRenewalsZone(renewals: [SubscriptionBillSummary.UpcomingRenewal]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text("bill.section.upcoming"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VaultColor.swInkSecondary)
                Spacer()
                Text(L10n.format("bill.scheduled_count", renewals.count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(renewals.enumerated()), id: \.element.id) { idx, renewal in
                    if idx > 0 {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.leading, 38)
                    }
                    upcomingRenewalRow(
                        renewal,
                        isHovered: hoveredRenewalID == renewal.id
                    )
                }
            }
        }
    }

    private func upcomingRenewalRow(
        _ renewal: SubscriptionBillSummary.UpcomingRenewal,
        isHovered: Bool
    ) -> some View {
        let statusInk: Color = switch renewal.status {
        case .expired: VaultColor.swDangerInk
        case .soon: VaultColor.swWarnInk
        case .upcoming: VaultColor.swInkSecondary
        }
        let showStatusDot = renewal.status == .expired || renewal.status == .soon
        let dateSubtitle: String = {
            if let cycle = renewal.expiry.cycle {
                return "\(renewal.expiry.title) · \(SubscriptionCycle(renewalCycle: cycle).title)"
            }
            return renewal.expiry.title
        }()

        return HStack(spacing: 10) {
            Button {
                actions.onSelectCard(renewal.card.id)
            } label: {
                // Identical 4-corner layout:
                // Top-Left: Title | Bottom-Left: Date · Cycle
                // Top-Right: Due Charge | Bottom-Right: Countdown status
                HStack(spacing: 10) {
                    CardIconView(card: renewal.card, size: 28, cornerRadius: 7)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(renewal.card.title.isEmpty ? L10n.text("list.untitled") : renewal.card.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(VaultColor.swInk)
                            .lineLimit(1)

                        Text(dateSubtitle)
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(VaultColor.swInkSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 10)

                    VStack(alignment: .trailing, spacing: 2) {
                        if let billing = renewal.billing {
                            amountText(
                                billing.formattedCharge,
                                seed: renewal.id.hashValue ^ 0x22,
                                font: .system(size: 13.5, weight: .semibold).monospacedDigit(),
                                color: VaultColor.swInk
                            )
                        } else {
                            Text("—")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(VaultColor.swInkTertiary)
                        }

                        HStack(spacing: 4) {
                            if showStatusDot {
                                Circle()
                                    .fill(statusInk)
                                    .frame(width: 5, height: 5)
                            }
                            Text(renewal.expiry.relativeSummary())
                                .font(.system(size: 11.5, weight: showStatusDot ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(statusInk)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .background(
            isHovered ? VaultColor.swHover : .clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, -8)
        .onHover { over in
            hoveredRenewalID = (!isModalLocked && over) ? renewal.id : (hoveredRenewalID == renewal.id ? nil : hoveredRenewalID)
        }
    }

    // MARK: - Zone 4: Unpriced Subscriptions (Hairline Separated, Bordered Action Button Only)

    private func unpricedSubscriptionsZone(cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text("bill.section.unpriced"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VaultColor.swInkSecondary)
                Spacer()
                Text(L10n.format("bill.service_count_short", cards.count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { idx, card in
                    if idx > 0 {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.leading, 38)
                    }
                    let isHovered = hoveredUnpricedID == card.id
                    let subtitle: String = {
                        if let provider = card.providerName, !provider.isEmpty, provider != card.title {
                            return "\(provider) · \(L10n.text("bill.unpriced_hint"))"
                        }
                        return L10n.text("bill.unpriced_hint")
                    }()

                    HStack(spacing: 10) {
                        Button {
                            actions.onSelectCard(card.id)
                        } label: {
                            HStack(spacing: 10) {
                                CardIconView(card: card, size: 28, cornerRadius: 7)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(card.title.isEmpty ? L10n.text("list.untitled") : card.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(VaultColor.swInk)
                                        .lineLimit(1)

                                    Text(subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(VaultColor.swInkSecondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 8)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button(L10n.text("bill.set_fee")) {
                            actions.onEdit(card)
                        }
                        .buttonStyle(MacStandardButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .background(
                        isHovered ? VaultColor.swHover : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .padding(.horizontal, -8)
                    .onHover { over in
                        hoveredUnpricedID = (!isModalLocked && over) ? card.id : (hoveredUnpricedID == card.id ? nil : hoveredUnpricedID)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func periodSpendHeading(for period: SubscriptionCycle) -> String {
        switch period {
        case .monthly: L10n.text("bill.spend.monthly_heading")
        case .quarterly: L10n.text("bill.spend.quarterly_heading")
        case .yearly: L10n.text("bill.spend.yearly_heading")
        }
    }

    @ViewBuilder
    private func amountText(_ value: String, seed: Int, font: Font, color: Color) -> some View {
        if isAmountMasked {
            MaskedValueView(
                style: maskStyle,
                size: .compact,
                seed: abs(seed) % 256,
                characterCount: max(5, value.count)
            )
        } else {
            Text(value)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

// MARK: - Full-Width Stacked Proportion Bar (macOS Storage Style)

private struct SubscriptionProportionBar: View {
    struct Segment: Identifiable {
        let id: UUID
        let fraction: Double
        let color: Color
    }

    let segments: [Segment]
    let hoveredID: UUID?
    let onHover: (UUID?) -> Void
    let onSelect: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let activeSegments = segments.filter { $0.fraction > 0 }
        let gap: CGFloat = activeSegments.count > 1 ? 2 : 0

        GeometryReader { geo in
            let totalGap = gap * CGFloat(max(0, activeSegments.count - 1))
            let usableWidth = max(0, geo.size.width - totalGap)
            let widths = Self.resolvedWidths(for: activeSegments, usableWidth: usableWidth)

            HStack(spacing: gap) {
                ForEach(Array(activeSegments.enumerated()), id: \.element.id) { idx, segment in
                    let isHovered = hoveredID == segment.id
                    let isDimmed = hoveredID != nil && !isHovered

                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(segment.color)
                        .frame(width: widths[idx], height: 10)
                        .opacity(isDimmed ? 0.30 : 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredID)
                        .contentShape(Rectangle())
                        .onHover { over in
                            onHover(over ? segment.id : (hoveredID == segment.id ? nil : hoveredID))
                        }
                        .onTapGesture {
                            onSelect(segment.id)
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 10)
        .padding(2)
        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private static func resolvedWidths(for segments: [Segment], usableWidth: CGFloat) -> [CGFloat] {
        guard !segments.isEmpty, usableWidth > 0 else { return [] }
        let minWidth = min(4, usableWidth / CGFloat(segments.count))
        let raw = segments.map { max(minWidth, usableWidth * CGFloat($0.fraction)) }
        let total = raw.reduce(0, +)
        guard total > usableWidth, total > 0 else { return raw }
        let scale = usableWidth / total
        return raw.map { $0 * scale }
    }
}
