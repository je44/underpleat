import Foundation

func previewArgument(_ name: String) -> String {
    guard let index = CommandLine.arguments.firstIndex(of: name),
          CommandLine.arguments.indices.contains(index + 1) else {
        fatalError("Missing preview argument: \(name)")
    }
    return CommandLine.arguments[index + 1]
}

struct SampleCards: Decodable {
    private let cards: [SampleCard]

    static func id(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
    }

    static func load() throws -> [Card] {
        let url = Bundle.main.url(forResource: "ReadmeSampleCards", withExtension: "json")!
        let fixture = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        return fixture.cards.enumerated().map { offset, sample in
            var card = Card.blank(category: sample.category)
            card.id = id(sample.id)
            card.title = sample.title.localized
            card.favorite = sample.favorite ?? false
            card.sortIndex = offset
            card.phoneRegionID = sample.region
            card.phoneBalance = sample.balance.flatMap {
                PhoneBalanceFormat.formatted(amount: $0, region: card.phoneRegion)
            }
            if let days = sample.expiresInDays {
                let date = Calendar.current.date(byAdding: .day, value: days, to: Date())!
                card.phoneExpiry = PhoneExpiry(date, cycle: .months(sample.cycleMonths ?? 1))
            }
            card.provider = sample.provider.map { .preset($0) }
            card.bankCardType = sample.bankCardType
            card.linkedIdentityIDs = (sample.links ?? []).map(id)
            card.tags = sample.tags?.map(\.localized)
            if let tags = card.tags, let colors = sample.tagColors, !colors.isEmpty {
                var mapped: [String: TagColor] = [:]
                for (tag, color) in zip(tags, colors) {
                    mapped[tag] = color
                }
                card.tagColors = mapped.isEmpty ? nil : mapped
            }
            card.sections = sample.sections.map { section in
                let title = section.title?.localized ?? card.itemCategory.primarySectionTitle
                let fields = section.fields.map { field in
                    CardField(kind: field.kind, customLabel: field.label?.localized ?? "",
                              value: field.value.localized, isSecret: field.secret)
                }
                return CardSection(title: title, fields: fields)
            }
            card.fields = card.allFields
            let date = ISO8601DateFormatter().date(from: "2026-12-01T17:30:00Z")!
            card.createdAt = date
            card.updatedAt = date
            return card
        }
    }
}

private struct SampleCard: Decodable {
    let id: Int
    let category: ItemCategory
    let title: SampleText
    let favorite: Bool?
    let region: String?
    let balance: String?
    let expiresInDays: Int?
    let cycleMonths: Int?
    let provider: String?
    let bankCardType: BankCardType?
    let links: [Int]?
    let tags: [SampleText]?
    let tagColors: [TagColor]?
    let sections: [SampleSection]
}

private struct SampleSection: Decodable {
    let title: SampleText?
    let fields: [SampleField]
}

private struct SampleField: Decodable {
    let kind: FieldKind
    let label: SampleText?
    let value: SampleText
    let secret: Bool?
}

private struct SampleText: Decodable {
    let values: [String: String]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            values = ["en": text]
        } else {
            values = try container.decode([String: String].self)
        }
    }

    var localized: String { values[L10n.language.rawValue] ?? values["en"]! }
}
