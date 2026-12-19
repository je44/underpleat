import AppKit
import UserNotifications

@main
enum UnderpleatApp {
    static var delegate: AppDelegate?

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = MainActor.assumeIsolated { AppDelegate() }
        UnderpleatApp.delegate = delegate
        application.delegate = delegate
        application.run()
    }
}

/// AppKit application delegate. Owns the vault, the window, the status item and the menus.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private(set) var vault = VaultStore()
    private var mainWindow: MainWindowController?
    private var statusItem: NSStatusItem?
    private var observingSystemEvents = false

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let appearance = VaultEnvironment.current.defaults.string(forKey: VaultAppearance.key)
            .flatMap(VaultAppearance.init) ?? .system
        VaultAppearance.apply(appearance)

        installStatusItem()

        let controller = MainWindowController(vault: vault)
        mainWindow = controller
        NSApp.mainMenu = MainMenu.build(window: controller)
        controller.showWindow(nil)
        NSApp.activate()

        recordIdleActivity()
        observeSystemEvents()
        observeLanguageChanges()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        mainWindow?.confirmQuit() == false ? .terminateCancel : .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, let window = mainWindow?.window else { return true }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        vault.lock()
    }

    // MARK: - Status item

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = UnderpleatBrandIcon.statusBarImage()
            ?? KubaiLineIcon.key.image(size: 18)
        item.button?.toolTip = L10n.text("action.openVault")
        item.button?.target = self
        item.button?.action = #selector(openVault)
        statusItem = item
    }

    private func observeLanguageChanges() {
        NotificationCenter.default.addObserver(
            forName: L10n.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshLocalization()
            }
        }
    }

    private func refreshLocalization() {
        if let mainWindow {
            NSApp.mainMenu = MainMenu.build(window: mainWindow)
            mainWindow.refreshLocalization()
        }
        statusItem?.button?.image = UnderpleatBrandIcon.statusBarImage()
            ?? KubaiLineIcon.key.image(size: 18)
        statusItem?.button?.toolTip = L10n.text("action.openVault")
    }

    @objc private func openVault() {
        guard let window = mainWindow?.window else { return }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Idle & sleep

    private func recordIdleActivity() {
        NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .scrollWheel, .gesture, .magnify, .rotate, .swipe
        ]) { [weak self] event in
            MainActor.assumeIsolated { self?.vault.recordActivity() }
            return event
        }
    }

    func observeSystemEvents() {
        guard !observingSystemEvents else { return }
        observingSystemEvents = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleSystemSleepOrResign() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.vault.checkIdle() }
        }
        // Automatically enforce screen-capture protection on every sheet/panel (including SwiftUI .sheet windows).
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                               object: nil, queue: .main) { notification in
            MainActor.assumeIsolated {
                if let window = notification.object as? NSWindow {
                    VaultSecurity.applyScreenCaptureProtection(to: window)
                }
            }
        }
    }

    func handleSystemSleepOrResign() {
        guard VaultSecurity.lockOnSystemSleep || vault.autoLockDelay != .never else { return }
        mainWindow?.lockVault(nil)
    }

    // MARK: - Notifications

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier { await openVault() }
    }
}
