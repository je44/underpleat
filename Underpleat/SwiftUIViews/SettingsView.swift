import SwiftUI

/// Authentic macOS Floating Settings Window Content (4 tabs: General / Security / Appearance / About).
struct SettingsRootView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, security, appearance, about
        var id: Self { self }

        var title: String {
            switch self {
            case .general: L10n.text("settings.general")
            case .security: L10n.text("settings.security")
            case .appearance: L10n.text("settings.appearance")
            case .about: L10n.text("settings.about")
            }
        }

        var symbol: KubaiLineIcon {
            switch self {
            case .general: .sliders
            case .security: .shieldLock
            case .appearance: .contrast
            case .about: .info
            }
        }
    }

    let vault: VaultStore
    let onPreferenceChange: () -> Void
    var onClose: (() -> Void)? = nil

    private enum PasswordSheetMode: Identifiable {
        case setPassword
        case changePassword

        var id: String {
            switch self {
            case .setPassword: "set"
            case .changePassword: "change"
            }
        }
    }

    private enum BackupSheetMode: Identifiable {
        case setupMnemonic(thenExport: Bool)
        case resetMnemonic
        case exportUDPT
        case importUDPT(url: URL, data: Data)

        var id: String {
            switch self {
            case .setupMnemonic(let thenExport): "setup-mnemonic-\(thenExport)"
            case .resetMnemonic: "reset-mnemonic"
            case .exportUDPT: "export-udpt"
            case .importUDPT(let url, _): "import-udpt-\(url.path)"
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: Tab
    @State private var hoveredTab: Tab?
    @State private var hoveredMaskStyle: VaultMaskStyle?
    @State private var hoveredAppearance: VaultAppearance?
    @State private var overlayController: VaultFloatingOverlayController
    @State private var passwordSheet: PasswordSheetMode?
    @State private var backupSheet: BackupSheetMode?
    @State private var backupNotice: String?
    @State private var backupNoticeIsError = false
    @State private var language: LanguageMode = {
        VaultEnvironment.current.defaults.string(forKey: LanguageMode.preferenceKey).flatMap(LanguageMode.init) ?? .system
    }()
    @State private var closeAction: MainWindowClose = .current
    @State private var lockOnSystemSleep: Bool = VaultSecurity.lockOnSystemSleep
    @State private var autoLock: AutoLockDelay = .current
    @State private var preventScreenCapture: Bool = VaultSecurity.preventScreenCapture
    @State private var maskAllFields: Bool = VaultPrivacy.maskAllFields
    @State private var maskStyle: VaultMaskStyle = VaultMaskStyle.current
    @State private var appearance: VaultAppearance = {
        VaultEnvironment.current.defaults.string(forKey: VaultAppearance.key).flatMap(VaultAppearance.init) ?? .system
    }()

    @MainActor
    init(
        vault: VaultStore,
        initialTab: Tab = .general,
        overlayController: VaultFloatingOverlayController? = nil,
        onPreferenceChange: @escaping () -> Void,
        onClose: (() -> Void)? = nil
    ) {
        self.vault = vault
        self.onPreferenceChange = onPreferenceChange
        self.onClose = onClose
        _selectedTab = State(initialValue: initialTab)
        _overlayController = State(initialValue: overlayController ?? VaultFloatingOverlayController())
    }

    var body: some View {
        let languageRevision = L10n.state.revision
        HStack(spacing: 0) {
            // Left vertical navigation sidebar (icon on left, label on right, generous breathing room)
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.text("action.settings"))
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(VaultColor.swInkTertiary)
                    .padding(.horizontal, 22)
                    .padding(.top, 21)
                    .padding(.bottom, 14)

                VStack(spacing: 6) {
                    ForEach(Tab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        let isHovered = hoveredTab == tab
                        Button {
                            selectedTab = tab
                        } label: {
                            HStack(spacing: 12) {
                                Image(kubai: tab.symbol, size: 20)
                                    .foregroundStyle(isSelected ? VaultColor.swAccentText : VaultColor.swIconInk)
                                    .frame(width: 22, alignment: .center)

                                Text(tab.title)
                                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? VaultColor.swInk : VaultColor.swInkSecondary)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(
                                isSelected
                                    ? Color(nsColor: VaultColor.sidebarSelection)
                                    : (isHovered ? VaultColor.swHover : .clear),
                                in: RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { over in
                            hoveredTab = over ? tab : (hoveredTab == tab ? nil : hoveredTab)
                        }
                    }
                }
                .padding(.horizontal, 12)

                Spacer()
            }
            .frame(width: 212)
            .frame(maxHeight: .infinity)
            .background(Color(nsColor: VaultColor.sidebarBg))

            Rectangle()
                .fill(VaultColor.swDivider)
                .frame(width: 0.5)

            // Right content pane for the selected settings category
            VStack(spacing: 0) {
                HStack {
                    Text(selectedTab.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(VaultColor.swInk)
                    Spacer()
                    if let onClose {
                        SettingsCloseButton(action: onClose)
                    }
                }
                .padding(.leading, 28)
                .padding(.trailing, onClose == nil ? 28 : 16)
                .frame(height: 56)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(VaultColor.swHairline).frame(height: 0.5)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch selectedTab {
                        case .general: generalTab
                        case .security: securityTab
                        case .appearance: appearanceTab
                        case .about: aboutTab
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VaultColor.swDetailBg)
        }
        .id(languageRevision)
        .frame(
            minWidth: 640,
            idealWidth: SettingsWindowController.defaultContentSize.width,
            maxWidth: .infinity,
            minHeight: 440,
            idealHeight: SettingsWindowController.defaultContentSize.height,
            maxHeight: .infinity
        )
        .vaultFloatingOverlayHost(controller: overlayController)
        .environment(\.locale, L10n.locale)
        .sheet(item: $passwordSheet) { mode in
            VaultPasswordSheet(vault: vault, mode: mode) {}
        }
        .sheet(item: $backupSheet) { mode in
            switch mode {
            case .setupMnemonic(let thenExport):
                BackupMnemonicSetupSheet(vault: vault, isReset: false) {
                    if thenExport {
                        backupSheet = .exportUDPT
                    } else {
                        backupNoticeIsError = false
                        backupNotice = L10n.format("settings.word_backup_key_enabled", VaultMnemonic.wordCount)
                    }
                }
            case .resetMnemonic:
                BackupMnemonicSetupSheet(vault: vault, isReset: true) {
                    backupNoticeIsError = false
                    backupNotice = L10n.text("settings.backup_recovery_words_updated_please")
                }
            case .exportUDPT:
                UDPTExportSheet(vault: vault) { url in
                    backupNoticeIsError = false
                    backupNotice = L10n.format("settings.exported_encrypted_backup_to", url.lastPathComponent)
                }
            case .importUDPT(let url, let data):
                UDPTImportSheet(
                    vault: vault,
                    archiveURL: url,
                    archiveData: data,
                    mode: .mergeIntoUnlockedVault
                ) { message in
                    backupNoticeIsError = false
                    backupNotice = message
                    onPreferenceChange()
                }
            }
        }
        .onChange(of: selectedTab) { _, _ in
            overlayController.dismiss()
        }
        .onChange(of: languageRevision) { _, _ in
            overlayController.dismiss()
            language = VaultEnvironment.current.defaults.string(forKey: LanguageMode.preferenceKey).flatMap(LanguageMode.init) ?? .system
        }
        .onAppear {
            lockOnSystemSleep = VaultSecurity.lockOnSystemSleep
            preventScreenCapture = VaultSecurity.preventScreenCapture
            maskAllFields = VaultPrivacy.maskAllFields
            maskStyle = VaultMaskStyle.current
        }
    }

    private var generalTab: some View {
        settingsCard {
            settingsRow(title: L10n.text("settings.language")) {
                VaultDropdownPicker(
                    selection: Binding(
                        get: { language },
                        set: { val in
                            language = val
                            val.apply()
                            onPreferenceChange()
                        }
                    ),
                    items: LanguageMode.allCases.map { VaultDropdownItem(value: $0, title: $0.title) },
                    width: 192
                )
            }

            rowDivider

            settingsRow(title: L10n.text("settings.when_closing_main_window")) {
                VaultDropdownPicker(
                    selection: Binding(
                        get: { closeAction },
                        set: { val in
                            closeAction = val
                            VaultEnvironment.current.defaults.set(val.rawValue, forKey: MainWindowClose.key)
                        }
                    ),
                    items: MainWindowClose.allCases.map { VaultDropdownItem(value: $0, title: $0.title) },
                    width: 192
                )
            }
        }
    }

    private var securityTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsCard {
                settingsRow(
                    title: L10n.text("settings.unlock_password"),
                    subtitle: vault.hasAppPassword
                        ? L10n.text("settings.unlock_underpleat_in_app_without")
                        : L10n.text("settings.no_in_app_unlock_password")
                ) {
                    Button(
                        vault.hasAppPassword
                            ? L10n.text("settings.change")
                            : L10n.text("settings.set_password")
                    ) {
                        passwordSheet = vault.hasAppPassword
                            ? .changePassword
                            : .setPassword
                    }
                    .buttonStyle(MacStandardButtonStyle())
                }

                rowDivider

                settingsRow(title: L10n.text("settings.lock_on_sleep_or_screen")) {
                    Toggle("", isOn: Binding(
                        get: { lockOnSystemSleep },
                        set: { enabled in
                            lockOnSystemSleep = enabled
                            VaultSecurity.saveLockOnSystemSleep(enabled)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                rowDivider

                settingsRow(title: L10n.text("settings.auto_lock_when_idle")) {
                    VaultDropdownPicker(
                        selection: Binding(
                            get: { autoLock },
                            set: { val in
                                autoLock = val
                                VaultEnvironment.current.defaults.set(val.rawValue, forKey: AutoLockDelay.preferenceKey)
                                vault.setAutoLockDelay(val)
                            }
                        ),
                        items: AutoLockDelay.allCases.map { VaultDropdownItem(value: $0, title: $0.title) },
                        width: 192
                    )
                }
            }

            settingsCard {
                settingsRow(
                    title: L10n.text("settings.prevent_screen_capture"),
                    subtitle: L10n.text("settings.hide_app_windows_from_screenshots")
                ) {
                    Toggle("", isOn: Binding(
                        get: { preventScreenCapture },
                        set: { enabled in
                            preventScreenCapture = enabled
                            VaultSecurity.savePreventScreenCapture(enabled)
                            VaultSecurity.applyScreenCaptureProtectionToAllWindows()
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                rowDivider

                settingsRow(title: L10n.text("settings.enhanced_masking_all_fields")) {
                    Toggle("", isOn: Binding(
                        get: { maskAllFields },
                        set: { enabled in
                            maskAllFields = enabled
                            VaultPrivacy.saveMaskAllFields(enabled)
                            onPreferenceChange()
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                rowDivider

                settingsRow(
                    title: L10n.text("settings.clipboard_protection"),
                    subtitle: L10n.text("settings.normal_copy_paste_stays_active")
                ) {
                    Button(L10n.text("settings.clear_now")) {
                        vault.clearClipboard()
                    }
                    .buttonStyle(MacStandardButtonStyle())
                }
            }

            settingsCard {
                settingsRow(
                    title: L10n.text("settings.encrypted_backup_udpt"),
                    subtitle: vault.hasBackupMnemonic
                        ? L10n.format("settings.protected_by_your_word_english", VaultMnemonic.wordCount)
                        : L10n.format("settings.import_is_always_open_set", VaultMnemonic.wordCount)
                ) {
                    HStack(spacing: 10) {
                        Button(L10n.text("settings.import_udpt")) {
                            openImportUDPTPicker()
                        }
                        .buttonStyle(MacStandardButtonStyle())

                        Button(
                            vault.hasBackupMnemonic
                                ? L10n.text("settings.export_udpt")
                                : L10n.text("settings.enable_export")
                        ) {
                            if vault.hasBackupMnemonic {
                                backupSheet = .exportUDPT
                            } else {
                                backupSheet = .setupMnemonic(thenExport: true)
                            }
                        }
                        .buttonStyle(MacStandardButtonStyle())
                    }
                }

                if vault.hasBackupMnemonic {
                    rowDivider

                    settingsRow(
                        title: L10n.format("settings.backup_recovery_phrase", VaultMnemonic.wordCount),
                        subtitle: L10n.format("settings.generate_a_new_word_english", VaultMnemonic.wordCount)
                    ) {
                        Button(L10n.text("settings.reset_words")) {
                            backupSheet = .resetMnemonic
                        }
                        .buttonStyle(MacStandardButtonStyle())
                    }
                }
            }

            if let backupNotice {
                HStack(spacing: 10) {
                    Image(kubai: backupNoticeIsError ? .circleAlert : .circleCheck, size: 16)
                    Text(backupNotice)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 13))
                .foregroundStyle(backupNoticeIsError ? VaultColor.swDangerInk : VaultColor.swSuccessInk)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    backupNoticeIsError ? VaultColor.swDangerBg : VaultColor.swSuccessBg,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            settingsCard {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L10n.text("settings.masking_style"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(VaultColor.swInk)

                    HStack(spacing: 16) {
                        ForEach(VaultMaskStyle.allCases) { style in
                            maskStyleChoice(style)
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    private func openImportUDPTPicker() {
        backupNotice = nil
        Task {
            guard let url = await BackupFilePanels.chooseUDPTFileForImport() else { return }
            do {
                let data = try await UDPTArchive.readArchiveFile(at: url)
                backupSheet = .importUDPT(url: url, data: data)
            } catch {
                backupNoticeIsError = true
                backupNotice = L10n.format("settings.could_not_read_selected_udpt", error.localizedDescription)
            }
        }
    }

    private func maskStyleChoice(_ style: VaultMaskStyle) -> some View {
        let selected = maskStyle == style
        let hovered = hoveredMaskStyle == style
        let previewFill = colorScheme == .dark
            ? (hovered ? Color(red: 0.175, green: 0.175, blue: 0.195) : Color(red: 0.145, green: 0.145, blue: 0.16))
            : (hovered ? Color(red: 0.945, green: 0.948, blue: 0.96) : Color(red: 0.968, green: 0.97, blue: 0.978))

        return Button {
            maskStyle = style
            VaultMaskStyle.save(style)
            onPreferenceChange()
        } label: {
            VStack(spacing: 10) {
                VStack(spacing: 7) {
                    Text(L10n.text("card.password"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(VaultColor.swInkSecondary)
                    MaskedValueView(style: style, size: .preview, seed: 7)
                        .frame(height: 24)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 70)
                .background(previewFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.75)
                )
                .padding(3)
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(selected ? VaultColor.swAccent : .clear, lineWidth: 2)
                )

                HStack(spacing: 7) {
                    Image(kubai: style.symbol, size: 16)
                        .foregroundStyle(selected ? VaultColor.swInk : VaultColor.swIconInk)
                    Text(style.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                }
                .foregroundStyle(selected ? VaultColor.swInk : VaultColor.swInkSecondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            hoveredMaskStyle = over ? style : (hoveredMaskStyle == style ? nil : hoveredMaskStyle)
        }
    }

    private var appearanceTab: some View {
        settingsCard {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.text("settings.appearance_mode"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)

                HStack(spacing: 20) {
                    appearanceChoice(.system, title: L10n.text("settings.system"))
                    appearanceChoice(.light, title: L10n.text("settings.light"))
                    appearanceChoice(.dark, title: L10n.text("settings.dark"))
                }
            }
            .padding(20)
        }
    }

    private func appearanceChoice(_ mode: VaultAppearance, title: String) -> some View {
        let selected = appearance == mode
        let hovered = hoveredAppearance == mode
        return Button {
            appearance = mode
            VaultEnvironment.current.defaults.set(mode.rawValue, forKey: VaultAppearance.key)
            VaultAppearance.apply(mode)
        } label: {
            VStack(spacing: 11) {
                appearanceThumbnail(for: mode)
                    .frame(height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                hovered && !selected ? VaultColor.swAccent.opacity(0.42) : VaultColor.swCardBorder,
                                lineWidth: hovered && !selected ? 1 : 0.75
                            )
                    )
                    .padding(3.5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15.5, style: .continuous)
                            .strokeBorder(selected ? VaultColor.swAccent : .clear, lineWidth: 2.5)
                    )

                Text(title)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected || hovered ? VaultColor.swInk : VaultColor.swInkSecondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            hoveredAppearance = over ? mode : (hoveredAppearance == mode ? nil : hoveredAppearance)
        }
    }

    @ViewBuilder
    private func appearanceThumbnail(for mode: VaultAppearance) -> some View {
        switch mode {
        case .light:
            windowPreview(dark: false)
        case .dark:
            windowPreview(dark: true)
        case .system:
            HStack(spacing: 0) {
                systemLightHalf
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                systemDarkHalf
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            .background(Color(red: 0.11, green: 0.11, blue: 0.12))
            .overlay {
                Rectangle()
                    .fill(Color(red: 0.22, green: 0.22, blue: 0.24))
                    .frame(width: 0.75)
            }
        }
    }

    private func windowPreview(dark: Bool) -> some View {
        let titlebar = dark ? Color(red: 0.19, green: 0.19, blue: 0.20) : Color(red: 0.94, green: 0.94, blue: 0.95)
        let sidebar = dark ? Color(red: 0.15, green: 0.15, blue: 0.16) : Color(red: 0.96, green: 0.96, blue: 0.97)
        let content = dark ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color.white
        let sideBarPill = dark ? Color(red: 0.29, green: 0.29, blue: 0.31) : Color(red: 0.85, green: 0.85, blue: 0.87)
        let mainPill1 = dark ? Color(red: 0.24, green: 0.24, blue: 0.26) : Color(red: 0.90, green: 0.90, blue: 0.92)
        let mainPill2 = dark ? Color(red: 0.19, green: 0.19, blue: 0.21) : Color(red: 0.94, green: 0.94, blue: 0.95)
        // Opaque separators prevent the Settings card background from bleeding through in the opposite appearance.
        let sep = dark ? Color(red: 0.24, green: 0.24, blue: 0.26) : Color(red: 0.88, green: 0.88, blue: 0.90)

        return VStack(spacing: 0) {
            HStack(spacing: 5) {
                trafficDot(Color(red: 1.0, green: 0.37, blue: 0.34))
                trafficDot(Color(red: 1.0, green: 0.74, blue: 0.18))
                trafficDot(Color(red: 0.16, green: 0.78, blue: 0.25))
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 23)
            .background(titlebar)

            Rectangle().fill(sep).frame(height: 0.5)

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6.5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(sideBarPill).frame(height: 6)
                    RoundedRectangle(cornerRadius: 2.5).fill(sideBarPill).frame(height: 6)
                    RoundedRectangle(cornerRadius: 2.5).fill(sideBarPill).frame(height: 6)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.top, 11)
                .frame(width: 40)
                .background(sidebar)

                Rectangle().fill(sep).frame(width: 0.5)

                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 3).fill(mainPill1).frame(height: 10)
                    RoundedRectangle(cornerRadius: 2.5).fill(mainPill2).frame(width: 56, height: 6.5)
                    Spacer()
                }
                .padding(.horizontal, 11)
                .padding(.top, 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(content)
            }
        }
        .background(content)
    }

    private var systemLightHalf: some View {
        let titlebar = Color(red: 0.94, green: 0.94, blue: 0.95)
        let sidebar = Color(red: 0.96, green: 0.96, blue: 0.97)
        let pill = Color(red: 0.85, green: 0.85, blue: 0.87)
        let faint = Color(red: 0.90, green: 0.90, blue: 0.92)
        let sep = Color(red: 0.88, green: 0.88, blue: 0.90)
        return VStack(spacing: 0) {
            HStack(spacing: 5) {
                trafficDot(Color(red: 1.0, green: 0.74, blue: 0.18))
                trafficDot(Color(red: 0.16, green: 0.78, blue: 0.25))
                Spacer()
            }
            .padding(.leading, 7)
            .frame(height: 23)
            .background(titlebar)

            Rectangle().fill(sep).frame(height: 0.5)

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6.5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(pill).frame(height: 6)
                    RoundedRectangle(cornerRadius: 2.5).fill(pill).frame(height: 6)
                    RoundedRectangle(cornerRadius: 2.5).fill(pill).frame(height: 6)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .padding(.top, 11)
                .frame(width: 30)
                .background(sidebar)

                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 2).fill(faint).frame(width: 5, height: 10)
                    RoundedRectangle(cornerRadius: 2).fill(faint).frame(width: 5, height: 6.5)
                    Spacer()
                }
                .padding(.leading, 9)
                .padding(.top, 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white)
            }
        }
        .background(Color.white)
    }

    private var systemDarkHalf: some View {
        let titlebar = Color(red: 0.19, green: 0.19, blue: 0.20)
        let sidebar = Color(red: 0.15, green: 0.15, blue: 0.16)
        let content = Color(red: 0.11, green: 0.11, blue: 0.12)
        let pill = Color(red: 0.29, green: 0.29, blue: 0.31)
        let sep = Color(red: 0.24, green: 0.24, blue: 0.26)
        return VStack(spacing: 0) {
            HStack(spacing: 5) {
                trafficDot(Color(red: 1.0, green: 0.37, blue: 0.34))
                trafficDot(Color(red: 1.0, green: 0.74, blue: 0.18))
                trafficDot(Color(red: 0.16, green: 0.78, blue: 0.25))
                Spacer()
            }
            .padding(.leading, 9)
            .frame(height: 23)
            .background(titlebar)

            Rectangle().fill(sep).frame(height: 0.5)

            HStack(spacing: 0) {
                Rectangle().fill(content).frame(width: 9)
                VStack(alignment: .leading, spacing: 6.5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(pill).frame(height: 6)
                    RoundedRectangle(cornerRadius: 2.5).fill(pill).frame(height: 6)
                    RoundedRectangle(cornerRadius: 2.5).fill(pill).frame(height: 6)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.top, 11)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(sidebar)
            }
        }
        .background(content)
    }

    private func trafficDot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
    }

    private var aboutTab: some View {
        settingsCard {
            VStack(spacing: 16) {
                UnderpleatAppIconTile(size: 58)

                VStack(spacing: 6) {
                    Text(L10n.text("app.name"))
                        .font(.system(size: 17.5, weight: .semibold))
                        .foregroundStyle(VaultColor.swInk)

                    Text(L10n.text("settings.privacy_neatly_tucked_away"))
                        .font(.system(size: 13.5))
                        .foregroundStyle(VaultColor.swInkSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            .padding(.vertical, 38)
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(VaultColor.swCardBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
        )
    }

    private func settingsRow<Control: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VaultColor.swInk)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 28)
            control()
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, subtitle == nil ? 13 : 15)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(VaultColor.swHairline)
            .frame(height: 0.5)
            .padding(.horizontal, 20)
    }

    private struct SettingsCloseButton: View {
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                Image(kubai: .close, size: 16)
                    .foregroundStyle(isHovered ? VaultColor.swInk : VaultColor.swIconInk)
                    .frame(width: 28, height: 28)
                    .background(
                        isHovered ? VaultColor.swHover : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(L10n.text("settings.close_esc"))
            .accessibilityLabel(L10n.text("settings.close_settings"))
        }
    }

    private struct VaultPasswordSheet: View {
        let vault: VaultStore
        let mode: PasswordSheetMode
        let onCompleted: () -> Void

        @Environment(\.dismiss) private var dismiss
        @State private var currentPassword = ""
        @State private var newPassword = ""
        @State private var confirmPassword = ""
        @State private var error: VaultStore.UnlockError?
        @State private var isSubmitting = false

        private var title: String {
            switch mode {
            case .setPassword:
                L10n.text("lock.set_unlock_password")
            case .changePassword:
                L10n.text("settings.change_unlock_password")
            }
        }

        private var subtitle: String {
            switch mode {
            case .setPassword:
                L10n.text("settings.create_an_in_app_password")
            case .changePassword:
                L10n.text("settings.verify_your_current_password_before")
            }
        }

        private var actionTitle: String {
            switch mode {
            case .setPassword:
                L10n.text("settings.save_password")
            case .changePassword:
                L10n.text("settings.update_password")
            }
        }

        private var canSubmit: Bool {
            guard !isSubmitting else { return false }
            switch mode {
            case .setPassword:
                return !newPassword.isEmpty && !confirmPassword.isEmpty
            case .changePassword:
                return !currentPassword.isEmpty && !newPassword.isEmpty && !confirmPassword.isEmpty
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(VaultColor.swInk)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .lineSpacing(2.5)
                        .foregroundStyle(VaultColor.swInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 13) {
                    if case .changePassword = mode {
                        sheetField(
                            label: L10n.text("settings.current_password"),
                            placeholder: L10n.text("backup.enter_current_password"),
                            text: $currentPassword
                        )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        sheetField(
                            label: L10n.text("settings.new_password"),
                            placeholder: L10n.format("settings.at_least_characters", VaultStore.minimumPasswordLength),
                            text: $newPassword
                        )
                        PasswordStrengthHintView(password: newPassword)
                    }
                    sheetField(
                        label: L10n.text("settings.confirm_password"),
                        placeholder: L10n.text("settings.re_enter_new_password"),
                        text: $confirmPassword
                    )
                }

                if let error {
                    HStack(spacing: 8) {
                        Image(kubai: .circleAlert, size: 15)
                        Text(error.message)
                    }
                    .font(.system(size: 12.5))
                    .foregroundStyle(VaultColor.swDangerInk)
                }

                HStack(spacing: 10) {
                    Spacer()
                    Button(L10n.text("workspace.cancel")) {
                        dismiss()
                    }
                    .buttonStyle(MacStandardButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSubmitting)

                    Button(action: submit) {
                        HStack(spacing: 6) {
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(actionTitle)
                        }
                    }
                    .buttonStyle(MacPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.55)
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(width: 416)
            .background(VaultColor.swDetailBg)
            .onChange(of: currentPassword) { _, _ in error = nil }
            .onChange(of: newPassword) { _, _ in error = nil }
            .onChange(of: confirmPassword) { _, _ in error = nil }
        }

        private func sheetField(label: String, placeholder: String, text: Binding<String>) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(VaultColor.swInkSecondary)
                SecureField(placeholder, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .padding(.horizontal, 11)
                    .frame(height: VaultFormMetrics.fieldHeight)
                    .background(VaultColor.swInputBg, in: RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: VaultFormMetrics.cornerRadius, style: .continuous)
                            .strokeBorder(VaultColor.swCardBorder, lineWidth: 0.5)
                    )
                    .disabled(isSubmitting)
                    .onSubmit(submit)
            }
        }

        private func submit() {
            guard canSubmit else { return }
            isSubmitting = true
            error = nil
            let cur = currentPassword
            let next = newPassword
            let confirm = confirmPassword
            Task {
                let result: VaultStore.UnlockError?
                switch mode {
                case .setPassword:
                    result = await vault.setAppPasswordWhileUnlocked(next, confirm: confirm)
                case .changePassword:
                    result = await vault.changeAppPassword(current: cur, next: next, confirm: confirm)
                }
                isSubmitting = false
                if let result {
                    error = result
                } else {
                    onCompleted()
                    dismiss()
                }
            }
        }
    }
}

private extension VaultMaskStyle {
    var symbol: KubaiLineIcon {
        switch self {
        case .native: .more
        case .gaussian: .droplet
        case .pixelated: .grid
        }
    }
}
