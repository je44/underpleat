import SwiftUI

struct BankCardOptionsView: View {
    let model: CardEditorModel
    let isCompact: Bool

    private typealias BankItem = VaultDropdownItem<CardProvider?>

    private var selectedBank: BankItem {
        BankItem(id: "current", value: model.draft.provider,
                 title: model.draft.providerName ?? L10n.text("editor.none"))
    }

    private var bankSearch: VaultDropdownSearch<CardProvider?> {
        let current = selectedBank
        return VaultDropdownSearch(placeholder: L10n.text("card.issuer_search")) { term in
            var items: [BankItem] = []
            if term.isEmpty {
                if current.value != nil { items.append(current) }
                items.append(BankItem(id: "none", value: nil, title: L10n.text("editor.none")))
            }
            for bank in BankIssuer.search(term) {
                let provider = CardProvider.preset(bank.id)
                if term.isEmpty && current.value == provider { continue }
                items.append(BankItem(id: bank.id, value: provider, title: bank.name, detail: bank.region))
            }
            return items
        } customItem: { term in
            BankItem(id: "custom", value: .custom(term), title: L10n.format("card.issuer_custom", term))
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text(L10n.text("card.issuer"))
                Spacer(minLength: 0)
                VaultDropdownPicker(
                    selection: Binding(get: { model.draft.provider }, set: { model.setProvider($0) }),
                    items: [selectedBank], width: isCompact ? 184 : 256, popoverWidth: 354,
                    search: bankSearch
                )
                .accessibilityLabel(L10n.text("card.issuer"))
                .help(selectedBank.title)
            }

            HStack(spacing: 12) {
                Text(L10n.text("card.bank_card_type"))
                Spacer(minLength: 0)
                VaultDropdownPicker(
                    selection: Binding(get: { model.draft.bankCardType }, set: { model.setBankCardType($0) }),
                    items: [VaultDropdownItem<BankCardType?>(value: nil, title: L10n.text("editor.none"))]
                        + BankCardType.allCases.map { VaultDropdownItem(value: $0, title: $0.title) },
                    width: isCompact ? 184 : 256
                )
                .accessibilityLabel(L10n.text("card.bank_card_type"))
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(VaultColor.swInk)
    }
}
