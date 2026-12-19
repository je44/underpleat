import AppKit
import SwiftUI

@main
@MainActor
final class BankCardChecks: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = BankCardChecks()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in await run() }
    }

    private func run() async {
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 630, height: 810),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        var count = 0
        var failures = 0
        func check(_ condition: Bool, _ name: String) {
            count += 1
            if !condition { failures += 1; print("FAIL", name) }
        }
        func pause() async { try? await Task.sleep(for: .milliseconds(80)) }
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap(fields)
        }
        func show(_ model: CardEditorModel, privacy: VaultPrivacy = .masked) async {
            window.makeFirstResponder(nil)
            let view = CardEditorView(model: model, allCards: [], privacy: privacy, onSave: {}, onCancel: {})
            let host = NSHostingController(rootView: view)
            host.sizingOptions = []
            host.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
            window.contentViewController = host
            window.makeKeyAndOrderFront(nil)
            await pause()
            window.contentView?.layoutSubtreeIfNeeded()
        }
        let model = CardEditorModel(card: .blank(category: .card), isNew: true)
        model.setTitle("Visa")
        let primary = model.primaryFields
        model.setFieldValue("4111", fieldID: primary[0].id)
        if let id = model.addSupplementaryField(kind: .custom) {
            model.setFieldValue("5111", fieldID: id)
        }
        func icon() -> String { CardIconResolver.resolve(for: model.draft).assetName }
        check(icon() == "cat_card", "ignore title, holder and supplementary digits")
        model.setProvider(.preset("google"))
        for (prefix, network) in [("4", "visa"), ("51", "mastercard"), ("55", "mastercard"),
                                  ("2221", "mastercard"), ("2720", "mastercard"), ("62", "unionpay"),
                                  ("8100", "unionpay"), ("34", "amex"), ("37", "amex"), ("3528", "jcb"),
                                  ("3589", "jcb"), ("6011", "discover"), ("644", "discover"), ("65", "discover")] {
            model.setFieldValue(prefix, fieldID: primary[1].id)
            check(icon() == "brand_card-" + network, "resolve prefix " + prefix)
        }
        for prefix in ["2220", "2721", "3527", "3590", "601", "99", ""] {
            model.setFieldValue(prefix, fieldID: primary[1].id)
            check(icon() == "cat_card", "fallback for " + prefix)
        }
        model.setProvider(nil)
        await show(model)
        let controls = fields(window.contentView!)
        let inputs = controls.filter { $0.delegate is BankCardTextField.Coordinator }
        check(inputs.count == 2, "plain number and expiry controls")
        check(controls.filter { $0 is NSSecureTextField }.count == 1, "only security code concealed when adding")
        guard let number = inputs.first(where: { $0.placeholderString != "MM/YY" }),
              let expiry = inputs.first(where: { $0.placeholderString == "MM/YY" }),
              window.makeFirstResponder(number), let editor = number.currentEditor() as? NSTextView else {
            print("FAIL missing editor", controls.map { String(describing: type(of: $0)) })
            print(window.contentView!.frame, window.contentView!.subviews.count)
            exit(1)
        }
        func insert(_ text: String, into editor: NSTextView) {
            editor.insertText(text, replacementRange: editor.selectedRange())
        }
        for digit in "5123456789012345" { insert(String(digit), into: editor) }
        await pause()
        check(editor.string == "5123 4567 8901 2345", "groups while typing")
        check(model.primaryFields[1].value == "5123456789012345", "digits only in model")
        check(icon() == "brand_card-mastercard", "live icon overrides Visa title")
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.doCommand(by: #selector(NSText.deleteBackward(_:)))
        await pause()
        check(editor.string == "5124 5678 9012 345" && editor.selectedRange().location == 3, "backspace across space")
        editor.selectAll(nil)
        insert("３７８２-８２２４６３-１０００５", into: editor)
        await pause()
        check(editor.string == "3782 822463 10005" && icon() == "brand_card-amex", "pasted Amex")
        editor.selectAll(nil)
        insert("6200000000000000001", into: editor)
        await pause()
        check(editor.string == "6200 0000 0000 0000 001", "19 digits retained")
        let eyePoint = number.convert(NSPoint(x: number.bounds.maxX + 16, y: number.bounds.midY), to: nil)
        func toggleEye() async {
            // Only send events to this offscreen test window.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: eyePoint, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                window.sendEvent(event)
            }
            await pause()
        }
        await toggleEye()
        check(fields(window.contentView!).filter { $0 is NSSecureTextField }.count == 2, "manually hide new number")
        await toggleEye()
        check(fields(window.contentView!).contains { $0.stringValue == "6200 0000 0000 0000 001" }, "reveal preserves number")
        guard window.makeFirstResponder(expiry), let date = expiry.currentEditor() as? NSTextView else { exit(1) }
        insert("0", into: date)
        insert("9", into: date)
        check(date.string == "09/", "automatic slash")
        date.doCommand(by: #selector(NSText.deleteBackward(_:)))
        check(date.string == "0", "backspace across slash")
        insert("827", into: date)
        await pause()
        check(date.string == "08/27" && model.primaryFields[2].value == "08/27", "formatted expiry")
        date.setSelectedRange(NSRange(location: 3, length: 0))
        date.doCommand(by: #selector(NSText.deleteBackward(_:)))
        insert("9", into: date)
        check(date.string == "09/27", "correct month without moving year digits")
        date.selectAll(nil)
        insert("12/2030", into: date)
        check(date.string == "12/30" && model.primaryFields[2].value == "12/30", "shorten pasted year")
        date.selectAll(nil)
        for digit in "012030" { insert(String(digit), into: date) }
        check(date.string == "01/30", "shorten typed year")
        for invalid in ["13/30", "00/26", "12/", "12/4", "12/301"] {
            model.setFieldValue(invalid, fieldID: primary[2].id)
            check(!model.canSave, "invalid expiry " + invalid)
        }
        model.setFieldValue("", fieldID: primary[2].id)
        check(model.canSave, "expiry remains optional")
        model.setFieldValue("0130", fieldID: primary[2].id)
        guard let saved = model.saveDraft() else { print("FAIL save"); exit(1) }
        check(saved.bankCardNumberField?.concealed == true, "number remains a secret")
        check(saved.bankCardNumberField?.value == "6200000000000000001", "no spaces saved")
        check(saved.bankCardExpiryField?.value == "01/30", "short expiry stored")
        var legacy = saved
        legacy.sections?[0].fields[2].value = "01/2030"
        legacy.fields = legacy.allFields
        check(legacy.displayValue(for: legacy.bankCardExpiryField!) == "01/30", "short expiry in details")
        let reopened = CardEditorModel(card: legacy, isNew: false)
        await show(reopened)
        check(!reopened.isDirty, "edit starts clean")
        check(fields(window.contentView!).contains { $0.stringValue == "01/30" }, "short expiry in editor")
        check(reopened.saveDraft()?.bankCardExpiryField?.value == "01/2030", "unmodified legacy data intact")
        check(fields(window.contentView!).filter { $0 is NSSecureTextField }.count == 2, "number and code concealed on edit")
        await show(reopened, privacy: .visible)
        check(fields(window.contentView!).contains { $0.stringValue == "6200 0000 0000 0000 001" }, "visible privacy setting")
        let banks = BankIssuer.search("")
        check(banks.count >= 190 && Set(banks.map(\.id)).count == banks.count, "distinct bank presets")
        check(Set(banks.map(\.regionCode)).count >= 35, "regional coverage")
        for query in ["匯豐", "滙豐", "汇丰", "hsbc hk", "HSBC 香港"] {
            check(BankIssuer.search(query).contains { $0.id == "hk-hsbc" }, "bank alias " + query)
        }
        check(BankIssuer.search("BOCHK").first?.id == "hk-boc", "acronym")
        check(BankIssuer.search("みずほ").first?.id == "jp-mizuho", "Japanese bank")
        check(BankIssuer.search("hsbc").count > 1, "different regions per bank")
        check(reopened.draft.bankCardType == nil && reopened.draft.provider == nil, "old cards stay unclassified")
        let overlay = VaultFloatingOverlayController()
        let form = BankCardOptionsView(model: reopened, isCompact: false)
            .frame(width: 510).padding(.top, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .vaultFloatingOverlayHost(controller: overlay)
        let host = NSHostingController(rootView: form)
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
        window.contentViewController = host
        await pause()
        func click(_ top: CGFloat) async {
            let point = NSPoint(x: host.view.bounds.midX + 100, y: host.view.isFlipped ? top : host.view.bounds.height - top)
            let location = host.view.convert(point, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            await pause()
            await pause()
        }
        func search(_ term: String) async {
            await click(36)
            guard let search = fields(host.view).first, window.makeFirstResponder(search),
                  let text = search.currentEditor() as? NSTextView else {
                check(false, "search opens")
                return
            }
            insert(term, into: text)
            await pause()
        }
        await search("BOCHK")
        await click(130)
        check(reopened.draft.provider == .preset("hk-boc"), "choose issuer in filtered menu")
        await click(78)
        await click(184)
        check(reopened.draft.bankCardType == .debit, "choose debit")
        check(reopened.draft.matches("BOCHK", privacy: .visible), "search saved bank by abbreviation")
        check(reopened.draft.listSummary(privacy: .visible) == BankIssuer.find("hk-boc")?.displayName, "list summary")
        if let edited = reopened.saveDraft(), let data = try? JSONEncoder().encode(edited),
           let restored = try? JSONDecoder().decode(Card.self, from: data) {
            check(restored.provider == .preset("hk-boc") && restored.bankCardType == .debit, "archive round trip")
            check(CardIconResolver.resolve(for: restored).assetName == "brand_card-unionpay", "issuer and type never change network")
        } else {
            check(false, "save edited card")
        }
        await search("Fixture Community Bank")
        await click(364)
        check(reopened.draft.provider == .custom("Fixture Community Bank"), "custom issuer")
        await click(36)
        await click(162)
        check(reopened.draft.provider == nil && reopened.draft.bankCardType == .debit, "clear issuer independently")
        await click(78)
        await click(152)
        check(reopened.draft.bankCardType == .credit, "change debit to credit")
        await click(78)
        await click(120)
        check(reopened.draft.bankCardType == nil, "clear card type")
        print("Bank cards: \(count) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
