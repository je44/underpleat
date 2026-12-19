import AppKit
import Foundation
import SwiftUI

enum VaultSecurity {
    static let lockOnSystemSleepKey = "vaultLockOnSystemSleep"
    static let preventScreenCaptureKey = "vaultPreventScreenCapture"

    private static func bool(forKey key: String, default fallback: Bool, defaults: UserDefaults = VaultEnvironment.current.defaults) -> Bool {
        guard defaults.object(forKey: key) != nil else { return fallback }
        return defaults.bool(forKey: key)
    }

    /// Defaults to true: lock immediately on display sleep, system sleep, or fast user switching.
    static var lockOnSystemSleep: Bool {
        bool(forKey: lockOnSystemSleepKey, default: true)
    }

    static func saveLockOnSystemSleep(_ enabled: Bool) {
        VaultEnvironment.current.defaults.set(enabled, forKey: lockOnSystemSleepKey)
    }

    /// Defaults to true: set `NSWindow.sharingType = .none` to block screen capture and screen sharing.
    static var preventScreenCapture: Bool {
        bool(forKey: preventScreenCaptureKey, default: true)
    }

    static func savePreventScreenCapture(_ enabled: Bool) {
        VaultEnvironment.current.defaults.set(enabled, forKey: preventScreenCaptureKey)
    }

    @MainActor
    static func applyScreenCaptureProtection(to window: NSWindow) {
        window.sharingType = preventScreenCapture ? .none : .readOnly
    }

    @MainActor
    static func applyScreenCaptureProtectionToAllWindows() {
        let target: NSWindow.SharingType = preventScreenCapture ? .none : .readOnly
        for window in NSApp.windows {
            window.sharingType = target
        }
    }
}

enum VaultMaskStyle: String, CaseIterable, Identifiable {
    case native
    case gaussian
    case pixelated

    static let preferenceKey = "vaultMaskStyle"

    /// Defaults to `.native` on fresh install or unrecognized stored value.
    static var current: VaultMaskStyle {
        VaultEnvironment.current.defaults.string(forKey: preferenceKey)
            .flatMap(VaultMaskStyle.init) ?? .native
    }

    static func save(_ style: VaultMaskStyle) {
        VaultEnvironment.current.defaults.set(style.rawValue, forKey: preferenceKey)
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .native: L10n.text("privacy.native")
        case .gaussian: L10n.text("privacy.gaussian_blur")
        case .pixelated: L10n.text("privacy.pixelated")
        }
    }
}

enum VaultPrivacy: String, CaseIterable, Identifiable {
    case masked
    case visible

    static let preferenceKey = "vaultPrivacyMode"
    static let maskAllFieldsKey = "vaultMaskAllFields"

    /// Default false: only passwords, security questions/answers, OTPs, and explicitly secret fields are masked.
    /// When enabled in Settings ("Enhanced Masking"), accounts, phone numbers, URLs, etc. are masked as well.
    static var maskAllFields: Bool {
        VaultEnvironment.current.defaults.bool(forKey: maskAllFieldsKey)
    }

    static func saveMaskAllFields(_ enabled: Bool) {
        VaultEnvironment.current.defaults.set(enabled, forKey: maskAllFieldsKey)
    }

    var id: Self { self }

    func isMaskedByPolicy(_ field: CardField, maskAll: Bool = Self.maskAllFields) -> Bool {
        maskAll || field.isSensitiveMasked
    }

    func hidesValue(for field: CardField, revealed: Bool = false, maskAll: Bool = Self.maskAllFields) -> Bool {
        self == .masked && !revealed && isMaskedByPolicy(field, maskAll: maskAll)
    }

    func hidesValueInEditor(for field: CardField) -> Bool {
        self == .masked && field.concealed
    }
}

/// Persistent exponential backoff for failed lock-screen password attempts.
struct UnlockThrottle {
    static let failedAttemptsKey = "vaultUnlockFailedAttempts"
    static let lockoutUntilKey = "vaultUnlockLockoutUntil"
    static let freeAttempts = 4
    static let maxCooldownSeconds: TimeInterval = 900

    let defaults: UserDefaults

    var failedAttempts: Int {
        max(0, defaults.integer(forKey: Self.failedAttemptsKey))
    }

    var lockoutUntil: Date? {
        let ts = defaults.double(forKey: Self.lockoutUntilKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    static func cooldownDuration(forFailureCount attempts: Int) -> TimeInterval {
        switch attempts {
        case ...freeAttempts: return 0
        case 5: return 30
        case 6: return 60
        case 7: return 120
        case 8: return 300
        default: return maxCooldownSeconds
        }
    }

    /// Remaining whole seconds of active cooldown (clamped if system clock moved backward).
    func remainingSeconds(now: Date = .now) -> Int {
        guard let until = lockoutUntil else { return 0 }
        let rawRemaining = until.timeIntervalSince(now)
        guard rawRemaining > 0 else {
            defaults.removeObject(forKey: Self.lockoutUntilKey)
            return 0
        }
        // Clamp runaway lockouts if system clock jumped backwards.
        if rawRemaining > Self.maxCooldownSeconds {
            let clamped = now.addingTimeInterval(Self.maxCooldownSeconds)
            defaults.set(clamped.timeIntervalSince1970, forKey: Self.lockoutUntilKey)
            return Int(Self.maxCooldownSeconds)
        }
        return Int(ceil(rawRemaining))
    }

    /// Records a failed password attempt and returns the resulting cooldown in seconds (0 if still within free attempts).
    @discardableResult
    func recordFailure(now: Date = .now) -> Int {
        let nextAttempts = failedAttempts + 1
        defaults.set(nextAttempts, forKey: Self.failedAttemptsKey)
        let cooldown = Self.cooldownDuration(forFailureCount: nextAttempts)
        if cooldown > 0 {
            let until = now.addingTimeInterval(cooldown)
            defaults.set(until.timeIntervalSince1970, forKey: Self.lockoutUntilKey)
            return Int(cooldown)
        }
        return 0
    }

    func reset() {
        defaults.removeObject(forKey: Self.failedAttemptsKey)
        defaults.removeObject(forKey: Self.lockoutUntilKey)
    }

    static func formattedDuration(_ seconds: Int) -> String {
        let clamped = max(1, seconds)
        if clamped < 60 {
            return L10n.format("privacy.s", clamped)
        }
        let mins = clamped / 60
        let secs = clamped % 60
        if secs == 0 {
            return L10n.format("privacy.m", mins)
        }
        return L10n.format("privacy.m_s", mins, secs)
    }
}

/// Non-blocking strength guidance for in-app unlock passwords (preserves 4-character minimum).
enum PasswordStrength: Equatable {
    case tooShort
    case quick
    case good
    case strong

    static func evaluate(_ password: String) -> PasswordStrength {
        let length = password.count
        guard length >= VaultStore.minimumPasswordLength else { return .tooShort }

        let uniqueCount = Set(password).count
        var classes = 0
        if password.unicodeScalars.contains(where: { CharacterSet.lowercaseLetters.contains($0) }) { classes += 1 }
        if password.unicodeScalars.contains(where: { CharacterSet.uppercaseLetters.contains($0) }) { classes += 1 }
        if password.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) { classes += 1 }
        if password.unicodeScalars.contains(where: {
            !CharacterSet.alphanumerics.contains($0)
        }) { classes += 1 }

        // Repeated characters (e.g. "11111111" or "abababab") stay in the basic tier.
        guard uniqueCount >= 3 else { return .quick }

        if (length >= 12 && classes >= 2) || (length >= 10 && classes >= 3) {
            return .strong
        }
        if (length >= 8 && classes >= 2) || (length >= 12 && uniqueCount >= 5) {
            return .good
        }
        return .quick
    }

    var filledSegments: Int {
        switch self {
        case .tooShort: 0
        case .quick: 1
        case .good: 2
        case .strong: 3
        }
    }

    var tintColor: Color {
        switch self {
        case .tooShort: VaultColor.swInkTertiary
        case .quick: VaultColor.swWarnInk
        case .good: VaultColor.swAccentText
        case .strong: VaultColor.swSuccessInk
        }
    }

    var hint: String {
        switch self {
        case .tooShort:
            L10n.format("privacy.at_least_characters_required", VaultStore.minimumPasswordLength)
        case .quick:
            L10n.text("privacy.quick_unlock_fine_for_casual")
        case .good:
            L10n.text("privacy.good_strength_balanced_for_daily")
        case .strong:
            L10n.text("privacy.strong_password")
        }
    }
}

/// Compact, calm, non-blocking strength hint shown under new-password fields once the user types.
struct PasswordStrengthHintView: View {
    let password: String

    var body: some View {
        if !password.isEmpty {
            let strength = PasswordStrength.evaluate(password)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule(style: .continuous)
                            .fill(index < strength.filledSegments ? strength.tintColor : VaultColor.swHairline)
                            .frame(height: 3)
                    }
                }
                Text(strength.hint)
                    .font(.system(size: 11.5))
                    .lineSpacing(1.5)
                    .foregroundStyle(strength == .tooShort ? VaultColor.swInkTertiary : strength.tintColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
            .accessibilityElement(children: .combine)
        }
    }
}
