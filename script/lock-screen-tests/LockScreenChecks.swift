import AppKit
import Darwin
import SwiftUI

@main
enum LockScreenChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        let checks = Checks()
        app.setActivationPolicy(.accessory)
        app.delegate = checks
        withExtendedLifetime(checks) { app.run() }
    }
}

@MainActor
private final class Checks: NSObject, NSApplicationDelegate {
    private let window = NSWindow(
        contentRect: NSRect(x: -5000, y: -5000, width: 760, height: 560),
        styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
    )
    private var failures = 0
    private var count = 0
    private var editor: NSTextView? { window.firstResponder as? NSTextView }
    private var fields: [NSTextField] {
        func find(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap(find)
        }
        return window.contentView.map(find) ?? []
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        Task { @MainActor in
            await run()
            window.close()
            print("Checked \(count), failed \(failures)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private func check(_ passed: Bool, _ label: String) {
        count += 1
        if !passed { failures += 1 }
        print(passed ? "PASS" : "FAIL", label)
        fflush(stdout)
    }

    private func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private func wait(_ ms: Int = 1200, until ready: () -> Bool) async {
        let limit = ContinuousClock.now + .milliseconds(ms)
        while !ready(), ContinuousClock.now < limit { await pause(5) }
    }

    private func show(_ store: VaultStore) {
        window.makeFirstResponder(nil)
        let host = NSHostingController(rootView: LockScreenView(vault: store))
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
        window.contentViewController = host
        window.makeKeyAndOrderFront(nil)
    }

    // Dispatch only inside this window, never through the system event queue.
    private func key(_ value: String = "x", code: UInt16 = 7) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value,
            isARepeat: false, keyCode: code
        )!
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }

    private func pressReturn() { key("\r", code: 36) }

    private func checkMotion() {
        let frames = (0...100).map { LockScreenMotion(phase: .entrance, progress: Double($0) / 100) }
        let settled = LockScreenMotion(phase: .settled, progress: 0)
        check(frames.first?.iconOffset == 90 && frames.last?.iconOffset == 0, "entrance settles icon cleanly")
        check(settled.fieldOpacity == 1 && settled.buttonOpacity == 1 && settled.iconOffset == 0 && settled.buttonOffset == 0,
              "settled layout needs no timeline for reduced motion")
    }

    private func posixMode(of url: URL) -> mode_t? {
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0 else { return nil }
        return st.st_mode & 0o777
    }

    private func run() async {
        checkMotion()
        let baseDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let vaultDir = baseDir.appendingPathComponent("primary-vault", isDirectory: true)
        let suite = "local.underpleat.lock-tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = VaultEnvironment(storageDirectory: vaultDir, defaults: defaults)
        let setupStore = VaultStore(environment: environment)
        show(setupStore)
        await wait { editor != nil }
        check(setupStore.lockMode == .setup && fields.count == 2 && setupStore.canRestoreFromBackupOnSetup,
              "fresh launch enters setup mode with restore available")

        // Create vault via real KeyStore encrypted envelope + VaultDisk
        await setupStore.setupAppPassword("open-sesame", confirm: "open-sesame")
        check(setupStore.isOpen && setupStore.hasAppPassword, "setupAppPassword opens vault and stores wrapped key")
        let keyEnvelopeURL = vaultDir.appendingPathComponent("vault-key.envelope")
        check(posixMode(of: keyEnvelopeURL) == 0o600, "vault-key.envelope uses strict 0o600 permissions")

        // Add a card, activate backup mnemonic, export .udpt
        var card = Card.blank(category: .login)
        card.title = "GitHub Fixture"
        check(setupStore.upsert(card), "card saves cleanly to encrypted vault")
        do {
            let words = try VaultMnemonic.generateWords()
            try await setupStore.activateBackupMnemonic(words: words, currentPassword: "open-sesame")
            check(setupStore.hasBackupMnemonic, "backup mnemonic envelope saves cleanly")
            let backupEnvelopeURL = vaultDir.appendingPathComponent("vault-backup.envelope")
            check(posixMode(of: backupEnvelopeURL) == 0o600, "vault-backup.envelope uses strict 0o600 permissions")
            let archive = try setupStore.exportUDPTData()
            check(!archive.isEmpty, ".udpt archive exports cleanly without Keychain")

            // Restore archive into a brand-new sandbox directory
            let restoredDir = baseDir.appendingPathComponent("restored-vault", isDirectory: true)
            let restoredStore = VaultStore(environment: VaultEnvironment(storageDirectory: restoredDir, defaults: defaults))
            let preview = try UDPTArchive.open(archive, mnemonicWords: words)
            check(preview.cards.count == 1 && preview.cards.first?.title == "GitHub Fixture",
                  ".udpt archive decrypts with 10-word mnemonic")
            let restoreErr = await restoredStore.setupVaultFromBackup(
                selectedCards: preview.cards,
                newPassword: "restored-pass",
                confirm: "restored-pass",
                mnemonicWords: words
            )
            check(restoreErr == nil && restoredStore.isOpen && restoredStore.cards.count == 1,
                  "setupVaultFromBackup rebuilds vault from .udpt without Keychain")
            restoredStore.lock()
        } catch {
            check(false, "backup/restore round-trip failed: \(error)")
        }

        // Change password while unlocked, lock, and test UI lock screen flows
        let changeErr = await setupStore.changeAppPassword(current: "open-sesame", next: "new-pass-123", confirm: "new-pass-123")
        check(changeErr == nil, "changeAppPassword re-wraps sandbox key envelope")
        setupStore.lock()

        let store = VaultStore(environment: environment)
        show(store)
        await wait { editor != nil }
        check(store.lockMode == .unlock && fields.count == 1 && fields.first is NSSecureTextField,
              "locked vault shows single secure password field")

        key()
        await pause(60)
        check(editor?.string == "x", "typing enters secure password field")
        key("\u{1b}", code: 53)
        await pause(70)
        check(editor?.string.isEmpty == true && fields.count == 1, "Escape clears password input")

        // Explicit relock clears partial input
        key()
        await pause(60)
        store.lock()
        await pause(110)
        check(editor?.string.isEmpty == true && fields.first is NSSecureTextField,
              "explicit relock discards partial input")

        // Wrong password clears and refocuses
        key()
        await pause(50)
        pressReturn()
        await wait(2500) { store.unlockError == .wrongPassword && editor != nil }
        check(store.unlockError == .wrongPassword && editor?.string.isEmpty == true && fields.count == 1,
              "wrong password clears and refocuses")

        // Old password fails after password change (before entering rate-limit test)
        await store.unlock(password: "open-sesame")
        check(!store.isOpen && store.unlockError == .wrongPassword, "old password rejected after password change")

        // Exponential backoff cooldown
        defaults.set(UnlockThrottle.freeAttempts, forKey: UnlockThrottle.failedAttemptsKey)
        await store.unlock(password: "wrong")
        await pause(120)
        key()
        pressReturn()
        await pause(60)
        check(UnlockThrottle(defaults: defaults).failedAttempts == UnlockThrottle.freeAttempts + 1,
              "Return during cooldown does not count as a new failure")
        check(store.isUnlockRateLimited && editor == nil && fields.count == 1, "cooldown prevents editing")
        defaults.set(Date.now.addingTimeInterval(-1).timeIntervalSince1970, forKey: UnlockThrottle.lockoutUntilKey)
        await wait(2200) { !store.isUnlockRateLimited && editor != nil }
        key()
        await pause(60)
        check(editor?.string == "x" && store.unlockError == nil, "cooldown ends with focus and first key intact")

        // New password succeeds, loads persisted card, and resets throttle
        await store.unlock(password: "new-pass-123")
        check(store.isOpen && store.cards.count == 1 && store.cards.first?.title == "GitHub Fixture"
              && UnlockThrottle(defaults: defaults).failedAttempts == 0,
              "valid password unlocks persisted card and resets throttle")
        store.lock()

        // Symlink rejection check on KeyStore (O_NOFOLLOW)
        let symDir = baseDir.appendingPathComponent("symlink-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: symDir, withIntermediateDirectories: true)
        let symTarget = baseDir.appendingPathComponent("decoy.txt")
        try? Data("decoy".utf8).write(to: symTarget)
        let symEnvelope = symDir.appendingPathComponent("vault-key.envelope")
        try? FileManager.default.createSymbolicLink(at: symEnvelope, withDestinationURL: symTarget)
        let symKeyStore = KeyStore(directory: symDir)
        check(!symKeyStore.hasWrappedKey(), "hasWrappedKey rejects symlinks")
        var symlinkFailed = false
        do { _ = try symKeyStore.loadWrapped() } catch { symlinkFailed = true }
        check(symlinkFailed, "loadWrapped refuses symlinks via O_NOFOLLOW")
    }
}
