import AppKit
import SwiftUI

/// Native in-app macOS Vault Lock Screen supporting both password unlock and initial in-app password setup.
struct LockScreenView: View {
    private enum Field: Hashable {
        case password
        case confirm
    }

    private struct RestoreArchiveSelection: Identifiable {
        let id = UUID()
        let url: URL
        let data: Data
    }

    private static let errorShakeDuration: Double = 0.40
    private static let loadingSlideDuration: Double = 0.20
    private static let spinnerRevolutionDuration: Double = 0.60
    private static let minimumSubmitLoadingDuration: Duration = .milliseconds(800)

    let vault: VaultStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var isRevealHovered = false
    @State private var hasAppeared = false
    @State private var didInteract = false
    @State private var isRestoreHovered = false
    @State private var isSubmittingPassword = false
    @State private var loadingStartedAt: Date?
    @State private var isErrorShaking = false
    @State private var errorShakeTrigger: CGFloat = 0
    @State private var isProgrammaticPasswordClear = false
    @State private var shakeResetTask: Task<Void, Never>?
    @State private var restoreArchive: RestoreArchiveSelection?
    @State private var restoreReadError: String?
    @FocusState private var focusedField: Field?

    private var isSetupMode: Bool {
        vault.lockMode == .setup
    }

    private var isBusy: Bool {
        vault.state == .unlocking || isSubmittingPassword
    }

    private var isPasswordLockedOut: Bool {
        !isSetupMode && vault.isUnlockRateLimited
    }

    private var motion: LockScreenMotion.Phase {
        guard !reduceMotion, !isSetupMode else { return .settled }
        guard hasAppeared else { return .initial }
        return didInteract ? .settled : .entrance
    }

    private var canEditPassword: Bool {
        !isBusy && !isPasswordLockedOut && !vault.isOpen
    }

    private var canSubmit: Bool {
        guard canEditPassword, !isErrorShaking else { return false }
        if isSetupMode {
            return !password.isEmpty && !confirmPassword.isEmpty
        }
        return !password.isEmpty
    }

    private var lockGradient: LinearGradient {
        if colorScheme == .dark {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.10, blue: 0.12), Color(red: 0.065, green: 0.065, blue: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            LinearGradient(
                colors: [Color(red: 0.96, green: 0.965, blue: 0.98), Color(red: 0.925, green: 0.933, blue: 0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var headline: String {
        isSetupMode
            ? L10n.text("lock.set_unlock_password")
            : L10n.text("lock.vault_locked")
    }

    private var subtitle: String {
        isSetupMode
            ? L10n.text("lock.create_an_in_app_password")
            : L10n.text("lock.enter_your_vault_password_to")
    }

    private var displayedError: String? {
        vault.unlockError?.message ?? restoreReadError
    }

    private var actionTitle: String {
        isSetupMode
            ? L10n.text("lock.set_password_unlock")
            : L10n.text("lock.unlock")
    }

    var body: some View {
        let _ = L10n.state.revision
        ZStack {
            lockGradient.ignoresSafeArea()

            KeyframeAnimator(initialValue: 0.0, trigger: motion) { progress in
                lockForm(LockScreenMotion(
                    phase: motion,
                    progress: progress
                ))
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: motion.duration)
            }
        }
        .sheet(item: $restoreArchive) { item in
            UDPTImportSheet(
                vault: vault,
                archiveURL: item.url,
                archiveData: item.data,
                mode: .initialSetupRestore
            )
        }
        .onAppear {
            hasAppeared = true
        }
        .onChange(of: vault.lockSessionID) { _, _ in
            guard !isSetupMode else { return }
            password = ""
            showPassword = false
            if canEditPassword {
                focusPasswordWhenReady()
            }
        }
        .onDisappear {
            shakeResetTask?.cancel()
            shakeResetTask = nil
        }
        .onChange(of: password) { _, newValue in
            if !newValue.isEmpty {
                didInteract = true
            } else if !isSetupMode {
                showPassword = false
            }
            restoreReadError = nil
            if isProgrammaticPasswordClear {
                isProgrammaticPasswordClear = false
                return
            }
            if !newValue.isEmpty, vault.unlockError != nil {
                vault.clearUnlockError()
            }
        }
        .onChange(of: confirmPassword) { _, newValue in
            restoreReadError = nil
            if !newValue.isEmpty, vault.unlockError != nil {
                vault.clearUnlockError()
            }
        }
        .onChange(of: vault.unlockError) { _, error in
            if error == .wrongPassword || {
                if case .rateLimited = error { return true }
                return false
            }() {
                if !password.isEmpty {
                    isProgrammaticPasswordClear = true
                    password = ""
                }
                showPassword = false
            }
        }
    }

    private func lockForm(_ frame: LockScreenMotion) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                UnderpleatAppIconTile(size: 68, elevated: true)
                    .scaleEffect(frame.iconScale)
                    .offset(y: frame.iconOffset)
                    .padding(.bottom, 18)
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    Text(headline)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(VaultColor.swInk)
                        .padding(.bottom, 6)

                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                        .padding(.bottom, 20)
                        .opacity(frame.subtitleOpacity)
                }
                .opacity(frame.titleOpacity)
                .offset(y: frame.titleOffset)
            }
            .frame(height: isSetupMode ? nil : 156, alignment: .top)

            VStack(spacing: 10) {
                primaryField(ringOpacity: frame.ringOpacity)
                    .opacity(frame.fieldOpacity)

                if isSetupMode {
                    PasswordStrengthHintView(password: password)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    passwordInput(
                        placeholder: L10n.text("lock.confirm_password"),
                        text: $confirmPassword,
                        field: .confirm,
                        showRevealToggle: false
                    ) {
                        submit()
                    }
                }

                primaryAction()
                    .opacity(frame.buttonOpacity)
                    .offset(y: frame.buttonOffset)
                    .allowsHitTesting(canSubmit && frame.buttonOpacity > 0)
                    .padding(.top, 4)

                if vault.canRestoreFromBackupOnSetup {
                    Button {
                        openRestoreBackupPicker()
                    } label: {
                        HStack(spacing: 6) {
                            Image(kubai: .fileDown, size: 14)
                            Text(L10n.text("lock.restore_from_udpt_backup"))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(isRestoreHovered ? VaultColor.swAccentText : VaultColor.swInkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            isRestoreHovered ? VaultColor.swHover : .clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isRestoreHovered = $0 }
                    .disabled(isBusy)
                    .padding(.top, 6)
                }
            }
            .frame(width: 284)

            Color.clear
                .frame(width: 320, height: 0)
                .overlay(alignment: .top) {
                    if let displayedError {
                        HStack(spacing: 6) {
                            Image(kubai: .circleAlert, size: 15)
                            Text(displayedError)
                                .multilineTextAlignment(.center)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(VaultColor.swDangerInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(VaultColor.swDangerBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -4)))
                    }
                }
                .offset(y: frame.buttonOffset)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: displayedError)
        }
        .offset(y: -12)
    }

    private func focusPasswordWhenReady() {
        // AppKit installs the field editor after insertion or re-enabling.
        DispatchQueue.main.async {
            guard canEditPassword else { return }
            focusedField = .password
        }
    }

    private func primaryField(ringOpacity: Double) -> some View {
        passwordInput(
            placeholder: isSetupMode
                ? L10n.format("lock.new_password_min_chars", VaultStore.minimumPasswordLength)
                : L10n.text("lock.enter_vault_password"),
            text: $password,
            field: .password,
            showRevealToggle: true,
            ringOpacity: ringOpacity
        ) {
            if isSetupMode {
                focusedField = .confirm
            } else {
                submit()
            }
        }
        .onChange(of: canEditPassword, initial: true) { _, enabled in
            if enabled { focusPasswordWhenReady() }
            else { focusedField = nil }
        }
        .onChange(of: showPassword) { _, _ in
            if !isSetupMode { focusPasswordWhenReady() }
        }
        .onExitCommand {
            guard !isSetupMode, canEditPassword else { return }
            password = ""
            showPassword = false
            focusedField = .password
        }
    }

    private func primaryAction() -> some View {
        Button {
            submit()
        } label: {
            ZStack {
                HStack(spacing: 8) {
                    Image(kubai: isSetupMode ? .shieldCheck : .lockOpen, size: 18)
                    Text(actionTitle)
                        .lineLimit(1)
                }
                .offset(y: isSubmittingPassword ? (reduceMotion ? 0 : -14) : 0)
                .opacity(isSubmittingPassword ? 0 : 1)

                LockButtonSpinner(
                    isAnimating: isSubmittingPassword,
                    startedAt: loadingStartedAt,
                    revolutionDuration: Self.spinnerRevolutionDuration
                )
                .offset(y: isSubmittingPassword ? 0 : (reduceMotion ? 0 : 14))
                .opacity(isSubmittingPassword ? 1 : 0)
                .scaleEffect(isSubmittingPassword ? 1 : 0.78)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(
                reduceMotion ? .easeInOut(duration: 0.14) : .easeInOut(duration: Self.loadingSlideDuration),
                value: isSubmittingPassword
            )
        }
        .buttonStyle(LockSubmitButtonStyle(
            isLoading: isBusy,
            isDisabledGray: !isSubmittingPassword && !canSubmit
        ))
        .accessibilityLabel(actionTitle)
        .accessibilityValue(isSubmittingPassword
            ? L10n.text(isSetupMode ? "lock.setting_up" : "lock.unlocking") : "")
        .disabled(!canSubmit)
    }

    private func passwordInput(
        placeholder: String,
        text: Binding<String>,
        field: Field,
        showRevealToggle: Bool,
        ringOpacity: Double = 1,
        onSubmit: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedField == field
        let revealLabel = L10n.text(showPassword ? "lock.hide_password" : "lock.show_password")
        let hasError = isErrorShaking || displayedError != nil
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let borderColor: Color = hasError ? VaultColor.swDangerInk : VaultColor.swCardBorder
        let borderWidth: CGFloat = hasError ? 1.25 : 0.75
        let glowColor: Color = hasError
            ? VaultColor.swDangerInk.opacity(
                isErrorShaking
                    ? (colorScheme == .dark ? 0.60 : 0.50)
                    : (colorScheme == .dark ? 0.45 : 0.35)
            )
            : (isFocused ? VaultColor.swAccent.opacity(ringOpacity * (colorScheme == .dark ? 0.55 : 0.45)) : .black.opacity(0.03))
        let glowRadius: CGFloat = isErrorShaking ? 6 : ((isFocused || hasError) ? 5 : 2)
        let glowYOffset: CGFloat = (isFocused || hasError) ? 0 : 1

        return HStack(spacing: 6) {
            Group {
                if showPassword {
                    TextField(placeholder, text: text)
                } else {
                    SecureField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .font(.system(size: 13.5))
            .focused($focusedField, equals: field)
            .onSubmit(onSubmit)
            .disabled(!canEditPassword)
            .accessibilityHint(field == .password ? (displayedError ?? subtitle) : "")

            if showRevealToggle {
                Button {
                    showPassword.toggle()
                } label: {
                    Image(kubai: showPassword ? .eyeOff : .eye, size: 17)
                        .foregroundStyle(VaultColor.swIconInk)
                        .frame(width: 24, height: 24)
                        .background(
                            isRevealHovered ? VaultColor.swIconHover : .clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canEditPassword || (!isSetupMode && text.wrappedValue.isEmpty))
                .onHover { isRevealHovered = $0 }
                .accessibilityLabel(revealLabel)
                .help(revealLabel)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, showRevealToggle ? 6 : 12)
        .frame(height: 36)
        .background(
            shape
                .fill(VaultColor.swCardBg)
                .shadow(color: glowColor, radius: glowRadius, x: 0, y: glowYOffset)
        )
        .overlay(
            shape
                .strokeBorder(borderColor, lineWidth: borderWidth)
                .allowsHitTesting(false)
        )
        .modifier(
            HorizontalShakeEffect(
                animatableData: errorShakeTrigger,
                travelDistance: reduceMotion ? 0 : 9,
                shakesPerUnit: 4
            )
        )
        .animation(.easeOut(duration: 0.16), value: isFocused)
        .animation(.easeOut(duration: 0.14), value: hasError)
        .animation(.easeOut(duration: 0.14), value: isErrorShaking)
    }

    private func triggerErrorShake() {
        shakeResetTask?.cancel()
        isErrorShaking = true

        if !reduceMotion {
            withAnimation(.linear(duration: Self.errorShakeDuration)) {
                errorShakeTrigger += 1
            }
        }

        shakeResetTask = Task {
            try? await Task.sleep(for: .seconds(Self.errorShakeDuration))
            guard !Task.isCancelled else { return }
            isErrorShaking = false
            shakeResetTask = nil
        }
    }

    private func openRestoreBackupPicker() {
        restoreReadError = nil
        Task {
            guard let url = await BackupFilePanels.chooseUDPTFileForImport() else { return }
            do {
                let data = try await UDPTArchive.readArchiveFile(at: url)
                restoreArchive = RestoreArchiveSelection(url: url, data: data)
            } catch {
                restoreReadError = L10n.format("lock.could_not_read_backup_file", error.localizedDescription)
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        let entered = password
        let confirmed = confirmPassword
        let minDuration: Duration = reduceMotion ? .milliseconds(150) : Self.minimumSubmitLoadingDuration
        loadingStartedAt = Date()
        isSubmittingPassword = true
        Task {
            if isSetupMode {
                await vault.setupAppPassword(entered, confirm: confirmed, minimumDuration: minDuration)
            } else {
                await vault.unlock(password: entered, minimumDuration: minDuration)
            }
            if vault.isOpen {
                password = ""
                confirmPassword = ""
            } else {
                isSubmittingPassword = false
                loadingStartedAt = nil
                if vault.unlockError != nil {
                    triggerErrorShake()
                }
            }
        }
    }
}

private struct HorizontalShakeEffect: GeometryEffect {
    var animatableData: CGFloat
    var travelDistance: CGFloat = 9
    var shakesPerUnit: CGFloat = 4

    func effectValue(size: CGSize) -> ProjectionTransform {
        let progress = animatableData.truncatingRemainder(dividingBy: 1)
        let damping = 1 - progress
        let translation = travelDistance * damping * sin(animatableData * .pi * 2 * shakesPerUnit)
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}

private struct LockButtonSpinner: View {
    let isAnimating: Bool
    let startedAt: Date?
    let revolutionDuration: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !isAnimating || reduceMotion)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startedAt ?? context.date))
            let angle = reduceMotion
                ? 0.0
                : (elapsed.truncatingRemainder(dividingBy: revolutionDuration) / revolutionDuration) * 360.0

            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.28), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(
                        Color.white,
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(angle - 90))
            }
            .frame(width: 15, height: 15)
        }
        .accessibilityHidden(true)
    }
}

private struct LockSubmitButtonStyle: ButtonStyle {
    let isLoading: Bool
    let isDisabledGray: Bool

    private static let disabledFill = Color(
        nsColor: dynColor(light: hexColor(0xC7C7CC), dark: hexColor(0x3A3A3C))
    )
    private static let disabledInk = Color(
        nsColor: dynColor(light: hexColor(0x53535A), dark: hexColor(0xB3B3B9))
    )

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let fillColor: Color = isDisabledGray ? Self.disabledFill : VaultColor.swAccent
        let foregroundColor: Color = isDisabledGray ? Self.disabledInk : .white
        let isInteractivePressed = configuration.isPressed && !isLoading && !isDisabledGray

        configuration.label
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background {
                shape.fill(fillColor)
                    .animation(.easeInOut(duration: 0.16), value: isDisabledGray)
            }
            .contentShape(shape)
            .shadow(
                color: isDisabledGray ? .clear : VaultColor.swAccent.opacity(0.25),
                radius: 3,
                y: 1
            )
            .opacity(isInteractivePressed ? 0.85 : 1)
            .scaleEffect(isInteractivePressed ? 0.98 : 1)
    }
}
