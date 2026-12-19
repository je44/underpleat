// Appended to VaultStore only in the disposable build, whose initializer skips
// auth/Keychain setup. All writes use a temporary directory and a fresh in-memory key.
extension VaultStore {
    static func checkDragGroupingPersistence() -> [String: Any] {
        var checks = 0
        var failures: [String] = []
        func expect(_ condition: Bool, _ label: String) {
            checks += 1
            if !condition { failures.append(label) }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("underpleat-drag-grouping-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let environment = VaultEnvironment(storageDirectory: directory,
                                               defaults: VaultEnvironment.current.defaults)
            let store = VaultStore(environment: environment)
            store.key = VaultKey()
            store.lease = try store.disk.beginSession()
            store.state = .unlocked
            func email(_ provider: String) -> Card {
                var card = Card.blank(category: .email)
                card.title = "Synthetic \(provider)"
                card.provider = .preset(provider)
                return card
            }
            var first = email("gmail")
            let second = email("gmail")
            let third = email("gmail")
            let other = email("outlook")
            var phone = Card.blank(category: .phone)
            phone.title = "Synthetic linked phone"
            phone.phoneRegionID = "TW"
            first.linkedIdentityIDs = [phone.id]
            store.cards = [first, second, third, other, phone]
            expect(store.mergeIntoManualGroup(cardID: first.id, targetCardID: other.id) == nil, "storage rejects different providers")
            expect(!store.disk.exists, "rejected merge does not write a file")
            expect(store.mergeIntoManualGroup(cardID: second.id, targetCardID: first.id) == first.id, "storage accepts same provider")
            expect(store.mergeIntoManualGroup(cardID: third.id, targetCardID: first.id) == first.id, "storage accepts third matching member")
            let saved = try store.disk.read()!
            expect(store.mergeIntoManualGroup(cardID: other.id, targetCardID: first.id) == nil, "storage rejects incompatible group addition")
            expect(try store.disk.read() == saved, "rejected addition preserves encrypted file")
            var edited = store.cards.first { $0.id == first.id }!
            edited.provider = .preset("outlook")
            expect(store.upsert(edited), "editing grouped provider saves")
            expect(store.cards.first { $0.id == first.id }?.manualGroupID == nil, "edited cover leaves drag group")
            let remaining = store.cards.filter { $0.manualGroupID != nil }
            expect(remaining.count == 2 && CardDragGrouping.isValidGroup(remaining), "remaining matching peers keep their group")
            expect(remaining.filter { $0.manualGroupIsCover == true }.count == 1, "remaining group has one cover")
            expect(store.cards.first { $0.id == first.id }?.linkedIdentityIDs == [phone.id], "editing drag group preserves editor links")
            let reopened = try VaultCrypto.open(store.disk.read()!, with: store.key!)
            expect(reopened.map(\.id) == store.cards.map(\.id), "encrypted round trip preserves every card")
            expect(zip(reopened, store.cards).allSatisfy { saved, card in
                saved.provider == card.provider && saved.manualGroupID == card.manualGroupID &&
                saved.manualGroupIsCover == card.manualGroupIsCover && saved.manualGroupOrder == card.manualGroupOrder &&
                saved.linkedIdentityIDs == card.linkedIdentityIDs && saved.allFields == card.allFields
            }, "encrypted round trip preserves groups, editor links, and field contents")
            expect(store.detachFromManualGroup(cardID: remaining[0].id).saved, "matching group can still detach")
            expect(store.cards.allSatisfy { $0.manualGroupID == nil }, "last two peers dissolve to standalone")
            expect(store.cards.first { $0.id == first.id }?.linkedIdentityIDs == [phone.id], "drag detach preserves editor links")

            for category in [ItemCategory.social, .login, .license] {
                func serviceCard(_ service: String) -> Card {
                    var card = Card.blank(category: category)
                    card.title = "Synthetic \(category.rawValue) \(service)"
                    if category == .social { card.provider = .preset(service) }
                    else {
                        card.sections?[0].fields.append(CardField(kind: .url, value: "https://\(service).example.test"))
                        card.fields = card.allFields
                    }
                    card.linkedIdentityIDs = [phone.id]
                    return card
                }
                let service = category == .social ? "x" : "first"
                let otherService = category == .social ? "instagram" : "other"
                let a = serviceCard(service)
                let b = serviceCard(service)
                let c = serviceCard(otherService)
                store.cards = [a, b, c, phone]
                let before = try store.disk.read()
                expect(store.mergeIntoManualGroup(cardID: a.id, targetCardID: c.id) == nil,
                       "\(category.rawValue) storage rejects different services")
                expect(try store.disk.read() == before, "\(category.rawValue) rejected merge does not write")
                expect(store.mergeIntoManualGroup(cardID: b.id, targetCardID: a.id) == a.id,
                       "\(category.rawValue) storage accepts same service")
                let persisted = try VaultCrypto.open(store.disk.read()!, with: store.key!)
                expect(persisted.filter { $0.manualGroupID != nil }.count == 2 &&
                       persisted.first { $0.id == a.id }?.linkedIdentityIDs == [phone.id],
                       "\(category.rawValue) encrypted round trip preserves drag group and editor links")
                var edited = store.cards.first { $0.id == a.id }!
                if category == .social { edited.provider = .preset(otherService) }
                else {
                    for sectionIndex in edited.sections!.indices {
                        for fieldIndex in edited.sections![sectionIndex].fields.indices
                        where edited.sections![sectionIndex].fields[fieldIndex].kind == .url {
                            edited.sections![sectionIndex].fields[fieldIndex].value = "https://\(otherService).example.test"
                        }
                    }
                    edited.fields = edited.allFields
                }
                expect(store.upsert(edited), "\(category.rawValue) can save a changed service")
                expect(store.cards.allSatisfy { $0.manualGroupID == nil }, "\(category.rawValue) changed service dissolves the two-card drag group")
                expect(store.cards.first { $0.id == a.id }?.linkedIdentityIDs == [phone.id],
                       "\(category.rawValue) service edit does not cancel editor links")
            }

            for category in [ItemCategory.card, .identity] {
                var a = Card.blank(category: category)
                a.title = "Synthetic issuer-less card"
                a.linkedIdentityIDs = [phone.id]
                var b = a
                b.id = UUID()
                store.cards = [a, b, phone]
                expect(store.mergeIntoManualGroup(cardID: b.id, targetCardID: a.id) == nil,
                       "\(category.rawValue) storage blocks unsupported drag grouping")
                expect(store.upsert(a) && store.cards.first { $0.id == a.id }?.linkedIdentityIDs == [phone.id],
                       "\(category.rawValue) still saves editor links")
            }
        } catch { failures.append("temporary store: \(error)") }
        return ["passed": failures.isEmpty, "checks": checks, "failures": failures, "sampleDataOnly": true]
    }
}
