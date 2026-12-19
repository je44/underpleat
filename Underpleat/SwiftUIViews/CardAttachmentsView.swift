import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared Extension Badge

struct AttachmentBadgeView: View {
    let attachment: CardAttachment

    private var background: Color {
        switch attachment.badgeTone {
        case .text: VaultColor.swAccentSoft
        case .pdf: VaultColor.swDangerBg
        case .image: VaultColor.swSuccessBg
        case .generic: VaultColor.swPillBg
        }
    }

    private var foreground: Color {
        switch attachment.badgeTone {
        case .text: VaultColor.swAccentText
        case .pdf: VaultColor.swDangerInk
        case .image: VaultColor.swSuccessInk
        case .generic: VaultColor.swInkSecondary
        }
    }

    var body: some View {
        Text(attachment.badgeText)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(foreground)
            .frame(width: 34, height: 26)
            .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private func attachmentMetaText(for attachments: [CardAttachment]) -> String {
    guard !attachments.isEmpty else {
        return L10n.text("attachment.meta_empty")
    }
    let totalBytes = attachments.reduce(0) { $0 + $1.byteCount }
    let formattedTotal = CardAttachment.formatBytes(totalBytes)
    if attachments.count == 1 {
        return L10n.format("attachment.meta_summary_one", formattedTotal)
    }
    return L10n.format("attachment.meta_summary", attachments.count, formattedTotal)
}

// MARK: - Editor Section (Common Region: Flat rows inside card, ghost 28x28 trash)

struct CardAttachmentsEditorSection: View {
    let attachments: [CardAttachment]
    let exitingAttachmentIDs: Set<UUID>
    let onAdd: (CardAttachment) -> Void
    let onRequestRemove: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false
    @State private var isHoveringDropZone = false
    @State private var isHoveringAddButton = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L10n.text("attachment.section_title"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(VaultColor.swInkSecondary)
                Spacer(minLength: 8)
                Text(attachmentMetaText(for: attachments))
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
            }
            .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 0) {
                if let errorMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(VaultColor.swDangerInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                self.errorMessage = nil
                            }
                        } label: {
                            Image(kubai: .close, size: 13)
                                .accessibilityLabel(L10n.text("workspace.close"))
                                .foregroundStyle(VaultColor.swDangerInk)
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(VaultColor.swDangerBg)
                    .transition(.opacity)

                    Rectangle()
                        .fill(VaultColor.swHairline)
                        .frame(height: 0.5)
                }

                if attachments.isEmpty {
                    emptyDropZone
                        .padding(14)
                } else {
                    ForEach(Array(attachments.enumerated()), id: \.element.id) { idx, item in
                        let isExiting = exitingAttachmentIDs.contains(item.id)
                        if idx > 0 {
                            Rectangle()
                                .fill(VaultColor.swHairline)
                                .frame(height: 0.5)
                                .padding(.horizontal, 14)
                        }
                        EditorAttachmentRow(item: item) {
                            onRequestRemove(item.id)
                        }
                        .opacity(isExiting ? 0 : 1)
                        .offset(y: isExiting ? -4 : 0)
                        .allowsHitTesting(!isExiting)
                    }

                    Rectangle()
                        .fill(VaultColor.swHairline)
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)

                    HStack(spacing: 10) {
                        Button {
                            presentFilePicker()
                        } label: {
                            HStack(spacing: 5) {
                                Image(kubai: .plus, size: 14)
                                Text(L10n.text("attachment.add_button"))
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(isHoveringAddButton ? VaultColor.swInk : VaultColor.swInkSecondary)
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(
                                isHoveringAddButton ? VaultColor.swIconHover : .clear,
                                in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { isHoveringAddButton = $0 }

                        Spacer(minLength: 6)

                        Text(L10n.text("attachment.add_footer_hint"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaultColor.swInkTertiary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isDropTargeted ? VaultColor.swAccentSoft.opacity(0.55) : VaultColor.swCardBg,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? VaultColor.swAccent : VaultColor.swCardBorder,
                        lineWidth: isDropTargeted ? 1.2 : 0.5
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
        }
    }

    private var emptyDropZone: some View {
        Button {
            presentFilePicker()
        } label: {
            VStack(spacing: 4) {
                Text(L10n.text("attachment.drop_title"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)
                Text(L10n.text("attachment.drop_hint"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 15)
            .background(
                isHoveringDropZone ? VaultColor.swHover : VaultColor.swInputBg.opacity(0.55),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHoveringDropZone || isDropTargeted ? VaultColor.swAccent.opacity(0.65) : VaultColor.swCardBorder,
                        style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHoveringDropZone = $0 }
    }

    private func presentFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        if panel.runModal() == .OK {
            importURLs(panel.urls)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let url = item as? URL {
                    resolvedURL = url
                } else if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    resolvedURL = nil
                }
                guard let url = resolvedURL else { return }
                Task { @MainActor in
                    importURLs([url])
                }
            }
        }
        return true
    }

    private func importURLs(_ urls: [URL]) {
        var lastError: String?
        for url in urls {
            do {
                let attachment = try CardAttachment.load(from: url)
                onAdd(attachment)
            } catch let err as CardAttachment.LoadError {
                switch err {
                case .notRegularFile:
                    lastError = L10n.text("attachment.error_not_file")
                case let .fileTooLarge(filename, actualBytes):
                    lastError = L10n.format("attachment.error_too_large", filename, CardAttachment.formatBytes(actualBytes))
                case let .readFailed(filename):
                    lastError = L10n.format("attachment.error_read_failed", filename)
                }
            } catch {
                lastError = L10n.format("attachment.error_read_failed", url.lastPathComponent)
            }
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            errorMessage = lastError
        }
    }
}

private struct EditorAttachmentRow: View {
    let item: CardAttachment
    let onRemove: () -> Void

    @State private var isRowHovered = false
    @State private var isTrashHovered = false

    var body: some View {
        HStack(spacing: 10) {
            AttachmentBadgeView(attachment: item)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.filename)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(item.formattedSize) · \(L10n.text("attachment.encrypted_copy"))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Matches DetailFieldRow's 28x28 ghost icon button weight; turns danger on hover.
            Button(action: onRemove) {
                Image(kubai: .trash, size: 15)
                    .foregroundStyle(isTrashHovered ? VaultColor.swDangerInk : VaultColor.swIconInk)
                    .frame(width: 28, height: 28)
                    .background(
                        isTrashHovered ? VaultColor.swDangerBg : (isRowHovered ? VaultColor.swIconHover : .clear),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isTrashHovered = $0 }
            .accessibilityLabel(L10n.text("attachment.remove_help"))
            .help(L10n.text("attachment.remove_help"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isRowHovered ? VaultColor.swHover.opacity(0.5) : .clear)
        .onHover { isRowHovered = $0 }
    }
}

// MARK: - Detail Section (Gestalt Similarity with DetailFieldRow + MacPrimary/Standard Unlock)

struct CardAttachmentsDetailSection: View {
    let attachments: [CardAttachment]
    let hasAppPassword: Bool
    let onVerifyPassword: (String) async -> Bool
    let onCopySecret: (String) -> Bool

    private enum PendingKind {
        case preview, export
    }

    private struct PendingRequest: Equatable {
        let fileID: UUID
        let kind: PendingKind
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isVaultModalLocked) private var isModalLocked
    @State private var isUnlocked = false
    @State private var pending: PendingRequest?
    @State private var passwordText = ""
    @State private var passwordError: String?
    @State private var isVerifying = false
    @State private var expandedIDs: Set<UUID> = []
    @State private var copiedID: UUID?
    @State private var exportError: String?
    @State private var hoveredRowID: UUID?
    @FocusState private var focusedUnlockRowID: UUID?

    private var actionButtonWidth: CGFloat {
        let lang = L10n.locale.identifier
        if lang.hasPrefix("ja") { return 104 }
        if lang.hasPrefix("en") { return 84 }
        return 68
    }

    private var morphAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.24)
    }

    private var foldAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.25, 0.82, 0.22, 1.0, duration: 0.28)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L10n.text("attachment.section_title"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(VaultColor.swInkSecondary)
                Spacer(minLength: 8)
                Text(attachmentMetaText(for: attachments))
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swInkTertiary)
            }
            .padding(.horizontal, 6)

            VStack(spacing: 0) {
                if let exportError {
                    HStack(spacing: 8) {
                        Text(exportError)
                            .font(.system(size: 12))
                            .foregroundStyle(VaultColor.swDangerInk)
                        Spacer()
                        Button {
                            withAnimation(foldAnimation) { self.exportError = nil }
                        } label: {
                            Image(kubai: .close, size: 13)
                                .accessibilityLabel(L10n.text("workspace.close"))
                                .foregroundStyle(VaultColor.swDangerInk)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(VaultColor.swDangerBg)

                    Rectangle()
                        .fill(VaultColor.swHairline)
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)
                }

                ForEach(Array(attachments.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Rectangle()
                            .fill(VaultColor.swHairline)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                    detailRow(item)
                }
            }
            .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.03), radius: 2, y: 1)
        }
        .onChange(of: isModalLocked) { _, locked in
            if locked { hoveredRowID = nil }
        }
        .onDisappear {
            lockAndFoldImmediately()
        }
    }

    private func detailRow(_ item: CardAttachment) -> some View {
        let previewText = item.previewText
        let isUnlockingThis = !isUnlocked && pending?.fileID == item.id
        let isExpanded = (isUnlocked || !hasAppPassword) && expandedIDs.contains(item.id)
        let isRowHovered = hoveredRowID == item.id && !isUnlockingThis

        return VStack(alignment: .leading, spacing: 0) {
            // Fixed-height horizontal morph stage: consistent right-to-left enter, left-to-right exit.
            ZStack {
                // Layer 1: Normal file row (matches DetailFieldRow's quiet ghost action grammar)
                HStack(spacing: 10) {
                    AttachmentBadgeView(attachment: item)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.filename)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(VaultColor.swInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(item.formattedSize) · \(L10n.text("attachment.encrypted_copy"))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaultColor.swInkTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 4) {
                        if previewText != nil {
                            AttachmentGhostActionButton(
                                title: isExpanded ? L10n.text("attachment.lock") : L10n.text("attachment.preview"),
                                width: actionButtonWidth,
                                isRowHovered: isRowHovered,
                                isAccentActive: isExpanded
                            ) {
                                handleAction(.preview, for: item)
                            }
                        }

                        AttachmentGhostActionButton(
                            title: L10n.text("attachment.export_copy"),
                            width: actionButtonWidth,
                            isRowHovered: isRowHovered,
                            isAccentActive: false
                        ) {
                            handleAction(.export, for: item)
                        }
                    }
                }
                .opacity(isUnlockingThis ? 0 : 1)
                .offset(x: isUnlockingThis ? -10 : 0)
                .allowsHitTesting(!isUnlockingThis)

                // Layer 2: In-place inline password row (uses Underpleat's native MacPrimary / MacStandard grammar)
                if isUnlockingThis {
                    HStack(spacing: 8) {
                        SecureField(
                            pending?.kind == .export
                                ? L10n.text("attachment.unlock_placeholder_export")
                                : L10n.text("attachment.unlock_placeholder_preview"),
                            text: $passwordText
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                                .strokeBorder(passwordError != nil ? VaultColor.swDangerInk : VaultColor.swCardBorder, lineWidth: passwordError != nil ? 1 : 0.5)
                        )
                        .focused($focusedUnlockRowID, equals: item.id)
                        .disabled(isVerifying)
                        .onSubmit { submitUnlock(for: item) }
                        .onExitCommand { cancelUnlock() }

                        HStack(spacing: 4) {
                            AttachmentInlineConfirmButton(
                                title: L10n.text("attachment.unlock"),
                                width: actionButtonWidth,
                                isPrimary: true,
                                isDisabled: isVerifying || passwordText.isEmpty
                            ) {
                                submitUnlock(for: item)
                            }

                            AttachmentInlineConfirmButton(
                                title: L10n.text("workspace.cancel"),
                                width: actionButtonWidth,
                                isPrimary: false,
                                isDisabled: isVerifying
                            ) {
                                cancelUnlock()
                            }
                        }
                    }
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .opacity.combined(with: .offset(x: 10)),
                                removal: .opacity.combined(with: .offset(x: 10))
                            )
                    )
                }
            }
            .frame(minHeight: 34)
            .animation(morphAnimation, value: isUnlockingThis)

            // Inline password error (same vertical fold axis)
            if isUnlockingThis, let passwordError {
                Text(passwordError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaultColor.swDangerInk)
                    .padding(.top, 5)
                    .padding(.horizontal, 2)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .offset(y: -4))
                    )
            }

            // Plain-text preview drawer (consistent top-down expand, bottom-up fold on Lock)
            if isExpanded, let previewText {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(L10n.text("attachment.preview_hint"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaultColor.swInkTertiary)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        AttachmentCopyButton(
                            isCopied: copiedID == item.id
                        ) {
                            if onCopySecret(previewText) {
                                copiedID = item.id
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.8))
                                    if copiedID == item.id { copiedID = nil }
                                }
                            }
                        }
                    }

                    ScrollView(.vertical) {
                        Text(previewText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(VaultColor.swInk)
                            .textSelection(.disabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                    .padding(10)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                }
                .padding(.top, 10)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .offset(y: -4))
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isRowHovered ? VaultColor.swHover.opacity(0.65) : .clear)
        .onHover { hovering in
            if hovering && !isModalLocked {
                hoveredRowID = item.id
            } else if hoveredRowID == item.id {
                hoveredRowID = nil
            }
        }
        .animation(foldAnimation, value: isExpanded)
        .animation(foldAnimation, value: passwordError != nil)
    }

    private func handleAction(_ kind: PendingKind, for item: CardAttachment) {
        exportError = nil

        // Clicking "Lock" on an expanded preview folds it up and re-locks in one step.
        if kind == .preview && expandedIDs.contains(item.id) {
            withAnimation(foldAnimation) {
                expandedIDs.removeAll()
                isUnlocked = false
                pending = nil
                passwordText = ""
                passwordError = nil
            }
            return
        }

        if hasAppPassword && !isUnlocked {
            passwordText = ""
            passwordError = nil
            withAnimation(morphAnimation) {
                pending = PendingRequest(fileID: item.id, kind: kind)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                focusedUnlockRowID = item.id
            }
            return
        }

        execute(kind, for: item)
    }

    private func submitUnlock(for item: CardAttachment) {
        guard !isVerifying, !passwordText.isEmpty, let activePending = pending else { return }
        let candidate = passwordText
        isVerifying = true
        passwordError = nil

        Task { @MainActor in
            let ok = await onVerifyPassword(candidate)
            isVerifying = false
            guard pending == activePending else { return }

            if !ok {
                withAnimation(foldAnimation) {
                    passwordError = L10n.text("attachment.wrong_password")
                }
                focusedUnlockRowID = item.id
                return
            }

            passwordText = ""
            passwordError = nil
            withAnimation(morphAnimation) {
                isUnlocked = true
                pending = nil
            }

            if activePending.kind == .preview {
                if !reduceMotion {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                withAnimation(foldAnimation) {
                    _ = expandedIDs.insert(item.id)
                }
            } else {
                execute(.export, for: item)
            }
        }
    }

    private func cancelUnlock() {
        focusedUnlockRowID = nil
        passwordText = ""
        passwordError = nil
        withAnimation(morphAnimation) {
            pending = nil
        }
    }

    private func execute(_ kind: PendingKind, for item: CardAttachment) {
        switch kind {
        case .preview:
            withAnimation(foldAnimation) {
                _ = expandedIDs.insert(item.id)
            }
        case .export:
            exportCopy(item)
            if expandedIDs.isEmpty {
                isUnlocked = false
            }
        }
    }

    private func exportCopy(_ item: CardAttachment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.filename
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        do {
            try item.data.write(to: destination, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            withAnimation(foldAnimation) { exportError = nil }
        } catch {
            withAnimation(foldAnimation) {
                exportError = L10n.text("attachment.export_failed")
            }
        }
    }

    private func lockAndFoldImmediately() {
        isUnlocked = false
        pending = nil
        passwordText = ""
        passwordError = nil
        expandedIDs.removeAll()
        focusedUnlockRowID = nil
    }
}

/// Quiet ghost action button matching `DetailFieldRow`'s Copy/Reveal controls (no heavy resting border).
private struct AttachmentGhostActionButton: View {
    let title: String
    let width: CGFloat
    let isRowHovered: Bool
    let isAccentActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var foreground: Color {
        if isAccentActive { return VaultColor.swAccentText }
        return isHovered ? VaultColor.swInk : VaultColor.swInkSecondary
    }

    private var background: Color {
        if isAccentActive { return isHovered ? VaultColor.swAccentSoft.opacity(1.25) : VaultColor.swAccentSoft }
        if isHovered { return VaultColor.swIconHover }
        return isRowHovered ? VaultColor.swIconHover.opacity(0.55) : .clear
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .frame(width: width, height: 28)
                .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Native macOS Unlock / Cancel button matching `MacPrimaryButtonStyle` & `MacStandardButtonStyle` elevation.
private struct AttachmentInlineConfirmButton: View {
    let title: String
    let width: CGFloat
    let isPrimary: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isPrimary ? Color.white : (isHovered ? VaultColor.swInk : VaultColor.swInkSecondary))
                .lineLimit(1)
                .frame(width: width, height: 28)
                .background(
                    isPrimary
                        ? (isHovered ? VaultColor.swAccent.opacity(0.9) : VaultColor.swAccent)
                        : (isHovered ? VaultColor.swHover : VaultColor.swCardBg),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isPrimary ? .clear : VaultColor.swCardBorder, lineWidth: 0.5)
                )
                .shadow(
                    color: isPrimary ? VaultColor.swAccent.opacity(0.22) : .black.opacity(0.05),
                    radius: isPrimary ? 2.5 : 1,
                    y: isPrimary ? 1 : 0.5
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .onHover { isHovered = $0 }
    }
}

private struct AttachmentCopyButton: View {
    let isCopied: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(isCopied ? L10n.text("attachment.copied") : L10n.text("attachment.copy_all"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isCopied ? VaultColor.swSuccessInk : (isHovering ? VaultColor.swInk : VaultColor.swInkSecondary))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    isCopied ? VaultColor.swSuccessBg : (isHovering ? VaultColor.swIconHover : .clear),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
