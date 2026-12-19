import AppKit
import Observation
import SwiftUI

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private let vault: VaultStore
    private var lockHost: NSHostingController<LockScreenView>?
    private var workspace: WorkspaceViewController?
    private var settingsWindow: SettingsWindowController?
    private var quitAlert: NSAlert?

    init(vault: VaultStore) {
        self.vault = vault
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: VaultMetrics.windowDefaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text("app.name")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "vault.toolbar")
        toolbar.showsBaselineSeparator = false
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.backgroundColor = VaultColor.windowBg
        window.isMovableByWindowBackground = true
        VaultSecurity.applyScreenCaptureProtection(to: window)
        window.contentMinSize = VaultMetrics.windowMinSize
        window.setContentSize(VaultMetrics.windowDefaultSize)
        window.center()
        super.init(window: window)
        shouldCascadeWindows = false
        window.delegate = self

        observeVault()
        refresh()

        // Restore user-saved frame only after initial contentViewController is installed so autosave never captures a transient shrunken frame.
        if !window.setFrameUsingName("vault.window") {
            window.setContentSize(VaultMetrics.windowDefaultSize)
            window.center()
        }
        window.setFrameAutosaveName("vault.window")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func observeVault() {
        withObservationTracking {
            _ = vault.state
            _ = vault.cards
            _ = vault.needsSave
            _ = vault.unlockFailed
            _ = vault.clipboardStatus
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeVault()
                self.refresh()
            }
        }
    }

    func refresh() {
        guard let window else { return }
        if vault.isOpen {
            if workspace == nil {
                let fromLockScreen = lockHost != nil
                let preservedFrame = window.frame
                let ws = WorkspaceViewController(vault: vault, initialLoading: fromLockScreen)
                ws.onRequestLock = { [weak self] in self?.requestLock(nil) }
                ws.onRequestSettings = { [weak self] in self?.openSettings(nil) }
                self.workspace = ws
                ws.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
                if fromLockScreen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    ws.view.alphaValue = 0
                }
                window.contentViewController = ws
                window.setFrame(preservedFrame, display: true)
                window.makeFirstResponder(nil)
                lockHost = nil
                if fromLockScreen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.18
                        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                        ws.view.animator().alphaValue = 1
                    }
                }
            }
            workspace?.refresh()
        } else {
            let entering = lockHost == nil || window.contentViewController !== lockHost
            if entering {
                let preservedFrame = window.frame
                settingsWindow?.close()
                if let quitAlert {
                    NSApp.abortModal()
                    quitAlert.window.orderOut(nil)
                }
                workspace?.invalidateEditorOnLock()
                if let sheet = window.attachedSheet {
                    window.endSheet(sheet, returnCode: .abort)
                    sheet.orderOut(nil)
                }
                window.makeFirstResponder(nil)
                workspace = nil

                let lockView = LockScreenView(vault: vault)
                let host = NSHostingController(rootView: lockView)
                host.sizingOptions = []
                host.view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
                lockHost = host
                window.contentViewController = host
                window.setFrame(preservedFrame, display: true)
            }
        }
    }

    // MARK: - Actions

    @objc func lockVault(_ sender: Any?) {
        settingsWindow?.close()
        vault.lock()
        refresh()
    }

    @objc func requestLock(_ sender: Any?) {
        if workspace?.hasUnsavedEdits == true {
            workspace?.confirmDiscard { [weak self] in self?.lockVault(nil) }
        } else {
            lockVault(nil)
        }
    }

    private var isSettingsOpen: Bool { settingsWindow?.isPresented == true }

    @objc func newCard(_ sender: Any?) {
        guard !isSettingsOpen else { return }
        workspace?.performAddItemAction()
    }

    @objc func openSettings(_ sender: Any?) {
        guard vault.isOpen, window?.attachedSheet == nil else { return }
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                vault: vault,
                onPreferenceChange: { [weak self] in
                    self?.workspace?.refresh()
                },
                onVisibilityChange: { [weak self] isVisible in
                    self?.workspace?.setSettingsModalOpen(isVisible)
                }
            )
        }
        workspace?.setSettingsModalOpen(true)
        settingsWindow?.present(centeredIn: window)
    }

    @objc func focusSearch(_ sender: Any?) {
        guard !isSettingsOpen, window?.attachedSheet == nil else { return }
        workspace?.focusSearch()
    }

    @objc func saveItem(_ sender: Any?) {
        guard !isSettingsOpen else { return }
        workspace?.saveEditing()
    }

    @objc func cancelEditing(_ sender: Any?) {
        guard !isSettingsOpen else { return }
        workspace?.cancelEditing()
    }

    @objc func toggleSidebar(_ sender: Any?) {
        guard !isSettingsOpen else { return }
        workspace?.toggleSidebar()
    }

    func refreshLocalization() {
        window?.title = L10n.text("app.name")
        workspace?.refreshLocalization()
    }

    @objc func importUDPT(_ sender: Any?) {
        guard !isSettingsOpen, window?.attachedSheet == nil else { return }
        guard vault.isOpen || vault.canRestoreFromBackupOnSetup else { return }
        Task {
            guard let url = await BackupFilePanels.chooseUDPTFileForImport(parentWindow: window) else { return }
            guard let data = try? await UDPTArchive.readArchiveFile(at: url) else { return }
            let mode: UDPTImportSheet.Mode = vault.isOpen ? .mergeIntoUnlockedVault : .initialSetupRestore
            presentHostedSheet { dismiss in
                UDPTImportSheet(vault: self.vault, archiveURL: url, archiveData: data, mode: mode) { _ in
                    self.workspace?.refresh()
                }
                .environment(\.vaultSheetDismiss, dismiss)
            }
        }
    }

    @objc func exportUDPT(_ sender: Any?) {
        guard !isSettingsOpen, window?.attachedSheet == nil, vault.isOpen else { return }
        if vault.hasBackupMnemonic {
            presentHostedSheet { dismiss in
                UDPTExportSheet(vault: self.vault)
                    .environment(\.vaultSheetDismiss, dismiss)
            }
        } else {
            presentHostedSheet { dismiss in
                BackupMnemonicSetupSheet(vault: self.vault, isReset: false) {
                    self.presentHostedSheet { exportDismiss in
                        UDPTExportSheet(vault: self.vault)
                            .environment(\.vaultSheetDismiss, exportDismiss)
                    }
                }
                .environment(\.vaultSheetDismiss, dismiss)
            }
        }
    }

    private func presentHostedSheet<Content: View>(@ViewBuilder makeContent: (@escaping () -> Void) -> Content) {
        guard let hostWindow = window, hostWindow.attachedSheet == nil else { return }
        let sheetWindow = NSWindow(
            contentRect: .zero,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        VaultSecurity.applyScreenCaptureProtection(to: sheetWindow)
        let closeSheet = { [weak hostWindow, weak sheetWindow] in
            guard let sheetWindow else { return }
            hostWindow?.endSheet(sheetWindow)
        }
        let hosting = NSHostingController(rootView: makeContent(closeSheet))
        sheetWindow.contentViewController = hosting
        hostWindow.beginSheet(sheetWindow)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(importUDPT(_:)) {
            return !isSettingsOpen && window?.attachedSheet == nil && (vault.isOpen || vault.canRestoreFromBackupOnSetup)
        }
        if menuItem.action == #selector(exportUDPT(_:)) {
            return !isSettingsOpen && window?.attachedSheet == nil && vault.isOpen
        }
        if menuItem.action == #selector(requestLock(_:)) { return vault.isOpen }
        if menuItem.action == #selector(openSettings(_:)) { return vault.isOpen && window?.attachedSheet == nil }
        if isSettingsOpen { return false }
        if menuItem.action == #selector(saveItem(_:)) { return workspace?.canSave == true && window?.attachedSheet == nil }
        if menuItem.action == #selector(cancelEditing(_:)) { return workspace?.isEditing == true && window?.attachedSheet == nil }
        return vault.isOpen && workspace?.isEditing != true && window?.attachedSheet == nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isSettingsOpen {
            settingsWindow?.close(animated: true)
            return false
        }
        switch MainWindowClose.current {
        case .quit:
            NSApp.terminate(nil)
            return false
        case .minimize:
            let shouldLock = vault.autoLockDelay != .never
            let minimize = { [weak self, weak sender] in
                guard let self, let sender else { return }
                if shouldLock {
                    self.lockVault(nil)
                } else {
                    self.settingsWindow?.close()
                }
                sender.miniaturize(nil)
            }
            if shouldLock && workspace?.hasUnsavedEdits == true {
                workspace?.confirmDiscard(minimize)
            } else {
                minimize()
            }
            return false
        }
    }

    func confirmQuit() -> Bool {
        guard workspace?.hasUnsavedEdits == true || vault.needsSave else { return true }
        guard window?.attachedSheet == nil, quitAlert == nil else { return false }
        let alert = NSAlert()
        quitAlert = alert
        defer { quitAlert = nil }
        alert.messageText = L10n.text("window.quit_without_saving")
        alert.informativeText = L10n.text("window.your_unsaved_changes_will_be")
        alert.addButton(withTitle: L10n.text("window.keep_editing"))
        alert.addButton(withTitle: L10n.text("window.quit"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}
