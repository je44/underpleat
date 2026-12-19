import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct VaultSheetDismissKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var vaultSheetDismiss: (() -> Void)? {
        get { self[VaultSheetDismissKey.self] }
        set { self[VaultSheetDismissKey.self] = newValue }
    }
}

// MARK: - Sandbox-Safe File Panels

@MainActor
enum BackupFilePanels {
    static func chooseUDPTFileForImport(parentWindow: NSWindow? = nil) async -> URL? {
        let panel = NSOpenPanel()
        panel.title = L10n.text("backup.select_underpleat_backup_udpt")
        panel.allowedContentTypes = [UDPTArchive.contentType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        let response = await present(panel, on: parentWindow ?? activeSheetHostWindow)
        return response == .OK ? panel.url : nil
    }

    static func chooseUDPTDestinationForExport(
        defaultFilename: String = UDPTArchive.defaultFilename(),
        parentWindow: NSWindow? = nil
    ) async -> URL? {
        let panel = NSSavePanel()
        panel.title = L10n.text("backup.export_encrypted_vault_udpt")
        panel.allowedContentTypes = [UDPTArchive.contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = defaultFilename
        let response = await present(panel, on: parentWindow ?? activeSheetHostWindow)
        return response == .OK ? panel.url : nil
    }

    static func chooseRecoveryCardDestination(
        parentWindow: NSWindow? = nil
    ) async -> URL? {
        let panel = NSSavePanel()
        panel.title = L10n.text("backup.save_recovery_card_txt_2")
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Underpleat-Recovery-Words.txt"
        let response = await present(panel, on: parentWindow ?? activeSheetHostWindow)
        return response == .OK ? panel.url : nil
    }

    static var activeSheetHostWindow: NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow
    }

    private static func present(_ panel: NSSavePanel, on window: NSWindow?) async -> NSApplication.ModalResponse {
        if let window {
            return await panel.beginSheetModal(for: window)
        }
        return panel.runModal()
    }
}

// MARK: - No-Paste ASCII Word Field (Setup Quiz Anti-Paste Control)

struct NoPasteASCIIWordField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var onBlockedPaste: () -> Void
    var onRejectedNonASCII: () -> Void
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NoPasteQuizContainerView {
        let view = NoPasteQuizContainerView(
            placeholder: placeholder,
            coordinator: context.coordinator
        )
        context.coordinator.container = view
        return view
    }

    func updateNSView(_ nsView: NoPasteQuizContainerView, context: Context) {
        context.coordinator.parent = self
        nsView.update(text: text, placeholder: placeholder)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoPasteASCIIWordField
        weak var container: NoPasteQuizContainerView?
        private var isUpdatingProgrammatically = false

        init(parent: NoPasteASCIIWordField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically, let textView = container?.textView else { return }
            let raw = textView.string
            let filtered = raw.lowercased().trimmingCharacters(in: .newlines)
            if filtered != raw {
                isUpdatingProgrammatically = true
                textView.string = filtered
                isUpdatingProgrammatically = false
            }
            if parent.text != filtered {
                parent.text = filtered
            }
            container?.refreshPlaceholderVisibility()
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            guard let replacement = replacementString, !replacement.isEmpty else {
                return true
            }
            if !replacement.unicodeScalars.allSatisfy(\.isASCII) {
                parent.onRejectedNonASCII()
                return false
            }
            if replacement.count > 1 {
                // Block multi-character programmatic/IME bulk insertion in the spot-check quiz.
                parent.onBlockedPaste()
                return false
            }
            if replacement == "\n" || replacement == "\r" {
                parent.onSubmit()
                return false
            }
            if replacement == "\t" {
                textView.window?.selectNextKeyView(textView)
                return false
            }
            if replacement == " " {
                return false
            }
            return true
        }
    }
}

@MainActor
final class NoPasteQuizContainerView: NSView {
    let textView: NoPasteQuizTextView
    private let placeholderLabel = NSTextField(labelWithString: "")

    init(placeholder: String, coordinator: NoPasteASCIIWordField.Coordinator) {
        self.textView = NoPasteQuizTextView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = VaultFormMetrics.cornerRadius
        layer?.borderWidth = 0.5
        layer?.borderColor = VaultColor.cardBorder.cgColor
        layer?.backgroundColor = VaultColor.inputBg.cgColor

        textView.delegate = coordinator
        textView.onBlockedPaste = { [weak coordinator] in coordinator?.parent.onBlockedPaste() }
        textView.onRejectedNonASCII = { [weak coordinator] in coordinator?.parent.onRejectedNonASCII() }
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        textView.textColor = VaultColor.ink
        textView.insertionPointColor = VaultColor.accent
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.unregisterDraggedTypes()

        placeholderLabel.stringValue = placeholder
        placeholderLabel.font = .systemFont(ofSize: 12.5)
        placeholderLabel.textColor = VaultColor.inkTertiary
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.isSelectable = false

        addSubview(placeholderLabel)
        addSubview(textView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: VaultFormMetrics.fieldHeight),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            placeholderLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),

            textView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            textView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(text: String, placeholder: String) {
        placeholderLabel.stringValue = placeholder
        if textView.string != text {
            textView.string = text
        }
        refreshPlaceholderVisibility()
    }

    func refreshPlaceholderVisibility() {
        placeholderLabel.isHidden = !textView.string.isEmpty
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = VaultColor.cardBorder.cgColor
            layer?.backgroundColor = VaultColor.inputBg.cgColor
        }
    }
}

final class NoPasteQuizTextView: NSTextView {
    var onBlockedPaste: (() -> Void)?
    var onRejectedNonASCII: (() -> Void)?

    override func paste(_ sender: Any?) {
        onBlockedPaste?()
    }

    override func pasteAsPlainText(_ sender: Any?) {
        onBlockedPaste?()
    }

    override func pasteAsRichText(_ sender: Any?) {
        onBlockedPaste?()
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        onBlockedPaste?()
        return false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" {
            onBlockedPaste?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(paste(_:))
            || menuItem.action == #selector(pasteAsPlainText(_:))
            || menuItem.action == #selector(pasteAsRichText(_:)) {
            return false
        }
        return super.validateMenuItem(menuItem)
    }
}

// MARK: - Backup Mnemonic Setup / Reset Sheet

struct BackupMnemonicSetupSheet: View {
    enum Step {
        case verifyPassword
        case displayWords
        case verifyQuiz
    }

    let vault: VaultStore
    let isReset: Bool
    var initialStepOverride: Step? = nil
    var onActivated: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.vaultSheetDismiss) private var vaultSheetDismiss
    @State private var step: Step = .displayWords
    @State private var words: [String] = []
    @State private var quizIndices: [Int] = []
    @State private var quizInputs: [String] = ["", "", ""]
    @State private var currentPassword = ""
    @State private var verifiedPassword: String?
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var statusIsWarning = false
    @State private var isBusy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerView

            switch step {
            case .verifyPassword:
                verifyPasswordBody
            case .displayWords:
                displayWordsBody
            case .verifyQuiz:
                verifyQuizBody
            }

            if let errorMessage {
                statusBanner(text: errorMessage, isDanger: true)
            } else if let statusMessage {
                statusBanner(text: statusMessage, isDanger: statusIsWarning)
            }

            footerButtons
        }
        .padding(20)
        .frame(width: 640)
        .background(VaultColor.swDetailBg)
        .onAppear {
            if let override = initialStepOverride {
                step = override
            } else if isReset, vault.hasAppPassword {
                step = .verifyPassword
            } else {
                step = .displayWords
            }
            if words.isEmpty {
                regenerateWords()
            }
        }
        .onDisappear {
            clearSensitiveState()
        }
    }

    private var headerView: some View {
        let count = VaultMnemonic.wordCount
        return VStack(alignment: .leading, spacing: 4) {
            Text(
                isReset
                    ? L10n.format("backup.reset_word_backup_key", count)
                    : L10n.format("backup.create_word_backup_key", count)
            )
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(VaultColor.swInk)

            Text(stepSubtitle)
                .font(.system(size: 12))
                .foregroundStyle(VaultColor.swInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stepSubtitle: String {
        let count = VaultMnemonic.wordCount
        switch step {
        case .verifyPassword:
            return L10n.format("backup.verify_your_current_app_unlock", count)
        case .displayWords:
            return L10n.format("backup.write_down_these_english_words", count)
        case .verifyQuiz:
            return L10n.text("backup.type_the_requested_words_manually")
        }
    }

    private var verifyPasswordBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("backup.current_unlock_password"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(VaultColor.swInkSecondary)

            SecureField(
                L10n.text("backup.enter_current_password"),
                text: $currentPassword
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: VaultFormMetrics.fieldHeight)
            .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
            .disabled(isBusy)
            .onSubmit { verifyCurrentPasswordAndContinue() }
        }
        .onChange(of: currentPassword) { _, _ in errorMessage = nil }
    }

    private var displayWordsBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            mnemonicLineText
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                )

            HStack(spacing: 8) {
                Button {
                    saveRecoveryCard()
                } label: {
                    Label {
                        Text(L10n.text("backup.save_recovery_card_txt"))
                    } icon: {
                        Image(kubai: .fileText, size: 15)
                    }
                }
                .buttonStyle(MacStandardButtonStyle(compact: true))
                .disabled(words.count != VaultMnemonic.wordCount)

                Button {
                    regenerateWords()
                } label: {
                    Label {
                        Text(L10n.text("backup.regenerate"))
                    } icon: {
                        Image(kubai: .rotateCW, size: 15)
                    }
                }
                .buttonStyle(MacStandardButtonStyle(compact: true))

                Spacer()
            }
        }
    }

    private var mnemonicLineText: Text {
        var attributed = AttributedString()
        for (idx, word) in words.enumerated() {
            if idx > 0 {
                var sep = AttributedString(VaultMnemonic.displaySeparator)
                sep.foregroundColor = VaultColor.swInkTertiary
                attributed.append(sep)
            }
            var part = AttributedString(word)
            part.foregroundColor = VaultColor.swInk
            attributed.append(part)
        }
        return Text(attributed)
    }

    private var verifyQuizBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(quizIndices.enumerated()), id: \.offset) { pos, wordIndex in
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        L10n.format("backup.word", String(format: "%02d", wordIndex + 1))
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VaultColor.swInkSecondary)

                    NoPasteASCIIWordField(
                        placeholder: L10n.text("backup.type_english_word"),
                        text: Binding(
                            get: { quizInputs.indices.contains(pos) ? quizInputs[pos] : "" },
                            set: { newVal in
                                if quizInputs.indices.contains(pos) {
                                    quizInputs[pos] = newVal
                                    errorMessage = nil
                                }
                            }
                        ),
                        onBlockedPaste: {
                            errorMessage = L10n.text("backup.pasting_is_disabled_here_please")
                        },
                        onRejectedNonASCII: {
                            errorMessage = L10n.text("backup.only_ascii_english_letters_are")
                        },
                        onSubmit: { submitQuiz() }
                    )
                }
            }
        }
    }

    private var footerButtons: some View {
        HStack {
            if step == .verifyQuiz {
                Button(L10n.text("backup.back_2")) {
                    errorMessage = nil
                    step = .displayWords
                }
                .buttonStyle(MacStandardButtonStyle())
                .disabled(isBusy)
            }

            Spacer()

            Button(L10n.text("workspace.cancel")) {
                closeModal()
            }
            .buttonStyle(MacStandardButtonStyle())
            .keyboardShortcut(.cancelAction)
            .disabled(isBusy)

            switch step {
            case .verifyPassword:
                Button(action: verifyCurrentPasswordAndContinue) {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small).tint(.white) }
                        Text(L10n.text("backup.continue"))
                    }
                }
                .buttonStyle(MacPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(currentPassword.isEmpty || isBusy)
                .opacity((currentPassword.isEmpty || isBusy) ? 0.55 : 1)

            case .displayWords:
                Button(L10n.text("backup.i_wrote_them_down")) {
                    errorMessage = nil
                    statusMessage = nil
                    quizIndices = VaultMnemonic.pickQuizIndices(count: 3)
                    quizInputs = ["", "", ""]
                    step = .verifyQuiz
                }
                .buttonStyle(MacPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(words.count != VaultMnemonic.wordCount)

            case .verifyQuiz:
                let allFilled = quizInputs.count == quizIndices.count && quizInputs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                Button(action: submitQuiz) {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small).tint(.white) }
                        Text(L10n.text("backup.verify_enable"))
                    }
                }
                .buttonStyle(MacPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!allFilled || isBusy)
                .opacity((!allFilled || isBusy) ? 0.55 : 1)
            }
        }
        .padding(.top, 4)
    }

    private func regenerateWords() {
        errorMessage = nil
        statusMessage = nil
        do {
            words = try VaultMnemonic.generateWords()
            quizIndices = VaultMnemonic.pickQuizIndices(count: 3)
            quizInputs = ["", "", ""]
        } catch let mnemonicError as VaultMnemonic.Error {
            errorMessage = mnemonicError.message
        } catch {
            errorMessage = VaultMnemonic.Error.wordlistUnavailable.message
        }
    }

    private func verifyCurrentPasswordAndContinue() {
        guard !currentPassword.isEmpty, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        let entered = currentPassword
        Task {
            let valid = await vault.verifyCurrentAppPassword(entered)
            isBusy = false
            if valid {
                verifiedPassword = entered
                currentPassword = ""
                regenerateWords()
                step = .displayWords
            } else {
                errorMessage = VaultStore.UnlockError.wrongPassword.message
            }
        }
    }

    private func saveRecoveryCard() {
        guard words.count == VaultMnemonic.wordCount else { return }
        let snapshot = words
        Task {
            guard let url = await BackupFilePanels.chooseRecoveryCardDestination() else { return }
            var content = Data(VaultMnemonic.formatRecoveryCard(words: snapshot).utf8)
            defer { zeroizeData(&content) }
            do {
                try UDPTArchive.writeAtomically(content, to: url)
                let parent = url.deletingLastPathComponent()
                let siblings = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
                let hasUDPTInSameFolder = siblings.contains { $0.pathExtension.lowercased() == UDPTArchive.fileExtension }
                if hasUDPTInSameFolder {
                    statusIsWarning = true
                    statusMessage = L10n.text("backup.saved_but_this_folder_already")
                } else {
                    statusIsWarning = false
                    statusMessage = L10n.text("backup.recovery_card_saved_0600_permissions")
                }
            } catch {
                errorMessage = L10n.format("backup.could_not_write_recovery_card", error.localizedDescription)
            }
        }
    }

    private func submitQuiz() {
        guard !isBusy, quizIndices.count == 3, quizInputs.count == 3 else { return }
        for (pos, wordIdx) in quizIndices.enumerated() {
            let expected = words[wordIdx]
            let actual = quizInputs[pos].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if actual != expected {
                errorMessage = L10n.format("backup.word_does_not_match_please", String(format: "%02d", wordIdx + 1))
                return
            }
        }

        isBusy = true
        errorMessage = nil
        let confirmedWords = words
        let pass = verifiedPassword
        Task {
            do {
                try await vault.activateBackupMnemonic(words: confirmedWords, currentPassword: pass)
                isBusy = false
                clearSensitiveState()
                let callback = onActivated
                closeModal()
                callback?()
            } catch let unlockErr as VaultStore.UnlockError {
                isBusy = false
                errorMessage = unlockErr.message
            } catch let mnemonicErr as VaultMnemonic.Error {
                isBusy = false
                errorMessage = mnemonicErr.message
            } catch {
                isBusy = false
                errorMessage = L10n.text("backup.failed_to_save_backup_encryption")
            }
        }
    }

    private func clearSensitiveState() {
        words = []
        quizInputs = ["", "", ""]
        currentPassword = ""
        verifiedPassword = nil
    }

    private func closeModal() {
        if let vaultSheetDismiss {
            vaultSheetDismiss()
        } else {
            dismiss()
        }
    }
}

// MARK: - .udpt Export Sheet

struct UDPTExportSheet: View {
    let vault: VaultStore
    var onExported: ((URL) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.vaultSheetDismiss) private var vaultSheetDismiss
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isExporting = false

    private var canSubmit: Bool {
        guard !isExporting else { return false }
        return !vault.hasAppPassword || !password.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text("backup.export_encrypted_backup_udpt"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(VaultColor.swInk)
                Text(
                    L10n.format("backup.exports_items_using_aes_256", vault.cards.count, VaultMnemonic.wordCount)
                )
                .font(.system(size: 12))
                .foregroundStyle(VaultColor.swInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if vault.hasAppPassword {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text("backup.confirm_app_unlock_password"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)
                    SecureField(
                        L10n.text("backup.enter_current_unlock_password"),
                        text: $password
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: VaultFormMetrics.fieldHeight)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                    .disabled(isExporting)
                    .onSubmit { startExport() }
                }
                .onChange(of: password) { _, _ in errorMessage = nil }
            }

            if let errorMessage {
                statusBanner(text: errorMessage, isDanger: true)
            }

            HStack {
                Spacer()
                Button(L10n.text("workspace.cancel")) {
                    closeModal()
                }
                .buttonStyle(MacStandardButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isExporting)

                Button(action: startExport) {
                    HStack(spacing: 6) {
                        if isExporting { ProgressView().controlSize(.small).tint(.white) }
                        Text(L10n.text("backup.export_udpt"))
                    }
                }
                .buttonStyle(MacPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
                .opacity(canSubmit ? 1 : 0.55)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 400)
        .background(VaultColor.swDetailBg)
        .onDisappear { password = "" }
    }

    private func startExport() {
        guard canSubmit else { return }
        isExporting = true
        errorMessage = nil
        let entered = password
        Task {
            if vault.hasAppPassword {
                let verified = await vault.verifyCurrentAppPassword(entered)
                guard verified else {
                    isExporting = false
                    errorMessage = VaultStore.UnlockError.wrongPassword.message
                    return
                }
            }

            let sealedData: Data
            do {
                sealedData = try vault.exportUDPTData()
            } catch {
                isExporting = false
                errorMessage = L10n.text("backup.backup_key_is_not_configured")
                return
            }

            guard let destination = await BackupFilePanels.chooseUDPTDestinationForExport() else {
                isExporting = false
                return
            }

            do {
                try UDPTArchive.writeAtomically(sealedData, to: destination)
                password = ""
                isExporting = false
                let callback = onExported
                closeModal()
                callback?(destination)
            } catch {
                isExporting = false
                errorMessage = L10n.format("backup.failed_to_save_udpt_file", error.localizedDescription)
            }
        }
    }
    private func closeModal() {
        if let vaultSheetDismiss {
            vaultSheetDismiss()
        } else {
            dismiss()
        }
    }
}

// MARK: - .udpt Import & Selective Restore Sheet

struct UDPTImportSheet: View {
    enum Mode {
        case mergeIntoUnlockedVault
        case initialSetupRestore
    }

    enum Step {
        case enterMnemonic
        case previewCards
    }

    let vault: VaultStore
    let archiveURL: URL
    let archiveData: Data
    let mode: Mode
    var initialPreviewArchive: UDPTArchive.DecryptedArchive? = nil
    var onCompleted: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.vaultSheetDismiss) private var vaultSheetDismiss
    @State private var overlayController = VaultFloatingOverlayController()
    @State private var step: Step = .enterMnemonic
    @State private var wordInputs: [String] = Array(repeating: "", count: VaultMnemonic.wordCount)
    @State private var decryptedArchive: UDPTArchive.DecryptedArchive?
    @State private var selectedCardIDs: Set<UUID> = []
    @State private var conflictPolicy: VaultStore.ImportConflictPolicy = .keepNewer
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var isBusy = false
    @FocusState private var focusedWordIndex: Int?

    private var existingIDs: Set<UUID> {
        Set(vault.cards.map(\.id))
    }

    private var hasCollisionsInSelection: Bool {
        guard mode == .mergeIntoUnlockedVault, let archive = decryptedArchive else { return false }
        return archive.cards.contains { selectedCardIDs.contains($0.id) && existingIDs.contains($0.id) }
    }

    private var canDecrypt: Bool {
        !isBusy && wordInputs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var canFinalizeImport: Bool {
        guard !isBusy, !selectedCardIDs.isEmpty else { return false }
        if mode == .initialSetupRestore {
            return !newPassword.isEmpty && !confirmPassword.isEmpty
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    mode == .initialSetupRestore
                        ? L10n.text("backup.restore_from_udpt_backup")
                        : L10n.text("backup.import_encrypted_backup_udpt")
                )
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(VaultColor.swInk)

                Text(archiveURL.lastPathComponent)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(VaultColor.swInkSecondary)
                    .lineLimit(1)
            }

            switch step {
            case .enterMnemonic:
                enterMnemonicBody
            case .previewCards:
                previewCardsBody
            }

            if let errorMessage {
                statusBanner(text: errorMessage, isDanger: true)
            }

            footerButtons
        }
        .padding(20)
        .frame(width: 600)
        .background(VaultColor.swDetailBg)
        .vaultFloatingOverlayHost(controller: overlayController)
        .onAppear {
            if let preview = initialPreviewArchive {
                decryptedArchive = preview
                selectedCardIDs = Set(preview.cards.map(\.id))
                step = .previewCards
            } else {
                focusedWordIndex = 0
            }
        }
        .onDisappear {
            clearSensitiveState()
        }
    }

    private var enterMnemonicBody: some View {
        let count = VaultMnemonic.wordCount
        return VStack(alignment: .leading, spacing: 10) {
            Text(
                L10n.format("backup.enter_or_paste_the_english", count)
            )
            .font(.system(size: 12))
            .foregroundStyle(VaultColor.swInkSecondary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(0..<VaultMnemonic.wordCount, id: \.self) { idx in
                    HStack(spacing: 5) {
                        Text(String(format: "%02d", idx + 1))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(VaultColor.swInkTertiary)

                        TextField(
                            "word",
                            text: Binding(
                                get: { wordInputs[idx] },
                                set: { handleWordEdit(at: idx, newValue: $0) }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(VaultColor.swInk)
                        .focused($focusedWordIndex, equals: idx)
                        .disabled(isBusy)
                        .onSubmit {
                            if idx + 1 < VaultMnemonic.wordCount {
                                focusedWordIndex = idx + 1
                            } else {
                                decryptArchive()
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                focusedWordIndex == idx ? VaultColor.swAccent : VaultColor.swCardBorder,
                                lineWidth: focusedWordIndex == idx ? 1 : 0.5
                            )
                    )
                }
            }
        }
    }

    private var previewCardsBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            let cards = decryptedArchive?.cards ?? []

            HStack(spacing: 8) {
                if let exportedAt = decryptedArchive?.exportedAt {
                    Text(
                        L10n.format("backup.exported_selected", exportedAt.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale)), selectedCardIDs.count, cards.count)
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkSecondary)
                }

                Spacer()

                Button(L10n.text("menu.selectAll")) {
                    selectedCardIDs = Set(cards.map(\.id))
                }
                .buttonStyle(MacStandardButtonStyle(compact: true))

                Button(L10n.text("backup.clear")) {
                    selectedCardIDs.removeAll()
                }
                .buttonStyle(MacStandardButtonStyle(compact: true))
            }

            let existing = mode == .mergeIntoUnlockedVault ? existingIDs : []

            ScrollView {
                LazyVStack(spacing: 0) {
                    if cards.isEmpty {
                        Text(L10n.text("backup.this_backup_contains_0_items"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(VaultColor.swInkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else {
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                            previewRow(card: card, isExisting: existing.contains(card.id))
                            if index < cards.count - 1 {
                                Rectangle()
                                    .fill(VaultColor.swHairline)
                                    .frame(height: 0.5)
                                    .padding(.horizontal, 10)
                            }
                        }
                    }
                }
            }
            .frame(height: mode == .initialSetupRestore ? 190 : 240)
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )

            if hasCollisionsInSelection {
                HStack(spacing: 12) {
                    Text(L10n.text("backup.if_item_already_exists"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)
                    Spacer()
                    VaultDropdownPicker(
                        selection: $conflictPolicy,
                        items: VaultStore.ImportConflictPolicy.allCases.map {
                            VaultDropdownItem(value: $0, title: $0.title)
                        },
                        width: 180
                    )
                }
            }

            if mode == .initialSetupRestore {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("backup.set_unlock_password_for_this"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)

                    HStack(spacing: 10) {
                        SecureField(
                            L10n.format("backup.new_password_min_chars", VaultStore.minimumPasswordLength),
                            text: $newPassword
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .frame(height: VaultFormMetrics.fieldHeight)
                        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                        )

                        SecureField(
                            L10n.text("backup.confirm_password"),
                            text: $confirmPassword
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .frame(height: VaultFormMetrics.fieldHeight)
                        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                        )
                    }

                    PasswordStrengthHintView(password: newPassword)
                }
                .onChange(of: newPassword) { _, _ in errorMessage = nil }
                .onChange(of: confirmPassword) { _, _ in errorMessage = nil }
            }
        }
    }

    private func previewRow(card: Card, isExisting: Bool) -> some View {
        let isSelected = selectedCardIDs.contains(card.id)

        return Button {
            if isSelected {
                selectedCardIDs.remove(card.id)
            } else {
                selectedCardIDs.insert(card.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(kubai: isSelected ? .checkbox : .square, size: 18)
                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swIconInk)

                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(card.itemCategory.monogramBgColor)
                    Image(kubai: card.itemCategory.lineIcon, size: 14)
                        .foregroundStyle(VaultColor.swIconInk)
                }
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInk)
                        .lineLimit(1)
                    Text(L10n.format("backup.item_summary", card.itemCategory.title, card.updatedAt.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale))))
                        .font(.system(size: 10.5))
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if mode == .mergeIntoUnlockedVault {
                    Text(
                        isExisting
                            ? L10n.text("backup.existing")
                            : L10n.text("backup.new")
                    )
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isExisting ? VaultColor.swWarnInk : VaultColor.swSuccessInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        isExisting ? VaultColor.swWarnBg : VaultColor.swSuccessBg,
                        in: Capsule()
                    )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footerButtons: some View {
        HStack {
            if step == .previewCards, initialPreviewArchive == nil {
                Button(L10n.text("backup.back")) {
                    errorMessage = nil
                    step = .enterMnemonic
                }
                .buttonStyle(MacStandardButtonStyle())
                .disabled(isBusy)
            }

            Spacer()

            Button(L10n.text("workspace.cancel")) {
                closeModal()
            }
            .buttonStyle(MacStandardButtonStyle())
            .keyboardShortcut(.cancelAction)
            .disabled(isBusy)

            if step == .enterMnemonic {
                Button(action: decryptArchive) {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small).tint(.white) }
                        Text(L10n.text("backup.decrypt_preview"))
                    }
                }
                .buttonStyle(MacPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canDecrypt)
                .opacity(canDecrypt ? 1 : 0.55)
            } else {
                Button(action: finalizeImport) {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small).tint(.white) }
                        Text(
                            mode == .initialSetupRestore
                                ? L10n.format("backup.restore_items", selectedCardIDs.count)
                                : L10n.format("backup.import_items", selectedCardIDs.count)
                        )
                    }
                }
                .buttonStyle(MacPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canFinalizeImport)
                .opacity(canFinalizeImport ? 1 : 0.55)
            }
        }
        .padding(.top, 4)
    }

    private func handleWordEdit(at idx: Int, newValue: String) {
        errorMessage = nil
        if !newValue.unicodeScalars.allSatisfy(\.isASCII) {
            errorMessage = VaultMnemonic.Error.containsNonASCII.message
            return
        }

        let hasDelimiters = newValue.contains(where: { $0.isWhitespace || $0 == "," || $0 == ";" || $0 == "-" })
        if hasDelimiters {
            do {
                let tokens = try VaultMnemonic.parseTokens(newValue)
                if tokens.count > 1 {
                    for (offset, token) in tokens.enumerated() {
                        let targetIdx = idx + offset
                        if targetIdx < VaultMnemonic.wordCount {
                            wordInputs[targetIdx] = token
                        }
                    }
                    let nextFocus = min(idx + tokens.count, VaultMnemonic.wordCount - 1)
                    focusedWordIndex = nextFocus
                    return
                } else if tokens.count == 1 {
                    wordInputs[idx] = tokens[0]
                    if let last = newValue.last, last.isWhitespace || last == "-", idx + 1 < VaultMnemonic.wordCount {
                        focusedWordIndex = idx + 1
                    }
                    return
                } else {
                    wordInputs[idx] = ""
                    return
                }
            } catch let mnemonicError as VaultMnemonic.Error {
                errorMessage = mnemonicError.message
                return
            } catch {
                return
            }
        }

        wordInputs[idx] = newValue.lowercased()
    }

    private func decryptArchive() {
        guard canDecrypt else { return }
        isBusy = true
        errorMessage = nil
        let enteredWords = wordInputs
        let data = archiveData
        Task {
            do {
                let decrypted = try await UDPTArchive.openAsync(data, mnemonicWords: enteredWords)
                decryptedArchive = decrypted
                selectedCardIDs = Set(decrypted.cards.map(\.id))
                isBusy = false
                step = .previewCards
            } catch let mnemonicError as VaultMnemonic.Error {
                isBusy = false
                errorMessage = mnemonicError.message
            } catch let archiveError as UDPTArchive.Failure {
                isBusy = false
                switch archiveError {
                case .wrongMnemonic:
                    errorMessage = L10n.text("backup.incorrect_recovery_words_for_this")
                case .unsupportedFormat:
                    errorMessage = L10n.text("backup.unsupported_udpt_archive_version")
                case .invalidArchive, .missingBackupEnvelope, .archiveTooLarge:
                    errorMessage = L10n.text("backup.archive_is_corrupted_or_modified")
                }
            } catch {
                isBusy = false
                errorMessage = L10n.text("backup.could_not_open_backup_archive")
            }
        }
    }

    private func finalizeImport() {
        guard canFinalizeImport, let archive = decryptedArchive else { return }
        let selectedCards = archive.cards.filter { selectedCardIDs.contains($0.id) }
        guard !selectedCards.isEmpty else { return }

        if mode == .mergeIntoUnlockedVault {
            guard let summary = vault.importCards(selectedCards, conflictPolicy: conflictPolicy) else {
                errorMessage = L10n.text("backup.could_not_save_imported_items")
                return
            }
            let message = L10n.format("backup.imported_new_updated_skipped", summary.added, summary.updated, summary.skipped)
            clearSensitiveState()
            let callback = onCompleted
            closeModal()
            callback?(message)
            return
        }

        isBusy = true
        errorMessage = nil
        let pass = newPassword
        let confirm = confirmPassword
        let words = wordInputs
        Task {
            let err = await vault.setupVaultFromBackup(
                selectedCards: selectedCards,
                newPassword: pass,
                confirm: confirm,
                mnemonicWords: words
            )
            isBusy = false
            if let err {
                errorMessage = err.message
            } else {
                clearSensitiveState()
                closeModal()
            }
        }
    }

    private func clearSensitiveState() {
        wordInputs = Array(repeating: "", count: VaultMnemonic.wordCount)
        decryptedArchive = nil
        selectedCardIDs.removeAll()
        newPassword = ""
        confirmPassword = ""
    }

    private func closeModal() {
        if let vaultSheetDismiss {
            vaultSheetDismiss()
        } else {
            dismiss()
        }
    }
}

// MARK: - Shared Status Banner

@MainActor
private func statusBanner(text: String, isDanger: Bool) -> some View {
    HStack(spacing: 6) {
        Image(kubai: isDanger ? .circleAlert : .circleCheck, size: 15)
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
    }
    .font(.system(size: 12))
    .foregroundStyle(isDanger ? VaultColor.swDangerInk : VaultColor.swSuccessInk)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
        isDanger ? VaultColor.swDangerBg : VaultColor.swSuccessBg,
        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
    )
}
