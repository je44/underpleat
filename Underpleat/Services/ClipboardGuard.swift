import AppKit

@MainActor
final class ClipboardGuard {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let board: NSPasteboard
    private var changeCount: Int?
    private var expiry: Task<Void, Never>?
    var onClear: (() -> Void)?

    init(pasteboard: NSPasteboard = .general) {
        self.board = pasteboard
    }

    func copy(_ value: String, secret: Bool = false) -> Bool {
        clear()
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        if secret {
            // Keep normal Cmd+V paste working while asking clipboard history managers to skip secrets.
            item.setData(Data(), forType: Self.concealedType)
            item.setData(Data(), forType: Self.transientType)
        }
        guard board.writeObjects([item]) else { return false }
        changeCount = board.changeCount
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
        return true
    }

    func clear() {
        let hadCopy = changeCount != nil
        expiry?.cancel()
        expiry = nil
        if let changeCount, board.changeCount == changeCount {
            board.clearContents()
        }
        changeCount = nil
        if hadCopy { onClear?() }
    }
}
