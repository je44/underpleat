import AppKit
import SwiftUI

// This entry point replaces the real AppDelegate only in the disposable build.
// Views, layout, icons, localization and masking come from the application source.
@main
enum ReadmePreviewApp {
    static var delegate: ReadmePreviewDelegate?

    static func main() {
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = MainActor.assumeIsolated { ReadmePreviewDelegate() }
        self.delegate = delegate
        application.delegate = delegate
        application.run()
    }
}

@MainActor
final class ReadmePreviewDelegate: NSObject, NSApplicationDelegate {
    private var controller: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            // Keep hover highlights out of the captured window.
            CGWarpMouseCursorPosition(CGPoint(x: 5, y: 5))
            let scene = previewArgument("--scene")
            let cards = try SampleCards.load()
            let vault = VaultStore.readmePreview(cards: cards)
            VaultAppearance.apply(scene.hasSuffix("dark") ? .dark : .light)
            let controller = MainWindowController(vault: vault)
            self.controller = controller
            guard let window = controller.window,
                  let workspace = window.contentViewController as? WorkspaceViewController else {
                fatalError("Preview workspace was not created")
            }
            window.setFrameAutosaveName("")
            window.setContentSize(NSSize(width: 1360, height: 900))
            window.center()
            let (cardIndex, category): (Int, CardCategory) = switch scene {
            case "phone-light": (2, .template(.phone))
            case "bankcard-light": (16, .template(.card))
            default: (1, .all)
            }
            workspace.configureReadmePreview(
                cardID: cards.first { $0.id == SampleCards.id(cardIndex) }!.id,
                category: category
            )
            controller.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let ready: [String: Any] = [
                    "windowID": window.windowNumber,
                    "pid": ProcessInfo.processInfo.processIdentifier,
                    "language": L10n.language.rawValue,
                    "scene": scene,
                    "cardCount": cards.count,
                    "sampleDataOnly": true
                ]
                do {
                    try JSONSerialization.data(withJSONObject: ready, options: [.prettyPrinted, .sortedKeys])
                        .write(to: URL(fileURLWithPath: previewArgument("--ready")), options: .atomic)
                } catch { fatalError("Could not signal preview readiness: \(error)") }
            }
        } catch { fatalError("Could not load sample cards: \(error)") }
    }
}
