import AppKit
import Observation
import OSLog

@MainActor
@Observable
final class VaultStore {
    enum State { case locked, unlocking, unlocked, saving }

    enum LockMode: Equatable {
        case unlock
        case setup
    }

    enum UnlockError: Error, Equatable {
        case wrongPassword
        case rateLimited(seconds: Int)
        case passwordTooShort
        case passwordsDoNotMatch
        case generic

        var message: String {
            switch self {
            case .wrongPassword:
                L10n.text("vault.incorrect_password_please_try_again")
            case .rateLimited(let seconds):
                L10n.format("vault.too_many_failed_attempts_try", UnlockThrottle.formattedDuration(seconds))
            case .passwordTooShort:
                L10n.format("vault.password_must_be_at_least", VaultStore.minimumPasswordLength)
            case .passwordsDoNotMatch:
                L10n.text("vault.the_two_passwords_do_not")
            case .generic:
                L10n.text("vault.could_not_unlock_vault_please")
            }
        }
    }

    enum ImportConflictPolicy: String, CaseIterable, Identifiable {
        case keepNewer
        case overwriteExisting
        case keepBoth

        var id: Self { self }

        var title: String {
            switch self {
            case .keepNewer:
                L10n.text("vault.keep_newer")
            case .overwriteExisting:
                L10n.text("vault.overwrite_existing")
            case .keepBoth:
                L10n.text("vault.keep_both")
            }
        }
    }

    struct ImportSummary: Equatable {
        let added: Int
        let updated: Int
        let skipped: Int
    }

    nonisolated static let minimumPasswordLength = 4

    private(set) var state = State.locked
    private(set) var cards: [Card] = []
    private(set) var unlockError: UnlockError?
    private(set) var unlockCooldownRemaining: Int = 0
    private(set) var hasAppPassword = false
    private(set) var hasBackupMnemonic = false
    private(set) var lockMode = LockMode.unlock
    private(set) var lockSessionID: UInt64 = 0
    private(set) var needsSave = false
    private(set) var clipboardStatus: ClipboardStatus?

    var isOpen: Bool { state == .unlocked || state == .saving }
    var unlockFailed: Bool { unlockError != nil }
    var isUnlockRateLimited: Bool { unlockCooldownRemaining > 0 }
    var canRestoreFromBackupOnSetup: Bool {
        state == .locked && lockMode == .setup && !disk.exists
    }

    @ObservationIgnored let environment: VaultEnvironment
    @ObservationIgnored private var key: VaultKey?
    @ObservationIgnored private var lease: VaultLease?
    @ObservationIgnored private var pendingCards: [Card]?
    @ObservationIgnored private var unlockGeneration: UInt64 = 0
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var cooldownTask: Task<Void, Never>?
    @ObservationIgnored private let clock = ContinuousClock()
    @ObservationIgnored private var lastActivity = ContinuousClock.now
    @ObservationIgnored private(set) var autoLockDelay: AutoLockDelay
    @ObservationIgnored private let clipboard = ClipboardGuard()
    @ObservationIgnored private let expiryNotifications = ExpiryNotifications()
    @ObservationIgnored private let keyStore: KeyStore
    @ObservationIgnored private let disk: VaultDisk
    @ObservationIgnored private let throttle: UnlockThrottle

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Underpleat", category: "Vault")

    init(environment: VaultEnvironment = .current) {
        self.environment = environment
        self.keyStore = KeyStore(directory: environment.storageDirectory)
        self.disk = VaultDisk(directory: environment.storageDirectory)
        self.throttle = UnlockThrottle(defaults: environment.defaults)
        self.autoLockDelay = AutoLockDelay.current(defaults: environment.defaults)
        clipboard.onClear = { [weak self] in
            self?.clipboardStatus = nil
        }
        refreshAuthState()
    }

    func clearUnlockError() {
        if case .rateLimited = unlockError, unlockCooldownRemaining > 0 { return }
        unlockError = nil
    }

    private func refreshAuthState() {
        let wrappedExists = keyStore.hasWrappedKey()
        hasAppPassword = wrappedExists
        refreshBackupMnemonicState()
        lockMode = wrappedExists ? .unlock : .setup
        refreshUnlockCooldown()
    }

    private func refreshUnlockCooldown() {
        let remaining = throttle.remainingSeconds()
        unlockCooldownRemaining = remaining
        if remaining > 0 {
            if state == .locked {
                unlockError = .rateLimited(seconds: remaining)
            }
            startCooldownTimer()
        } else {
            stopCooldownTimer()
            if case .rateLimited = unlockError {
                unlockError = nil
            }
        }
    }

    private func resetUnlockThrottle() {
        throttle.reset()
        unlockCooldownRemaining = 0
        stopCooldownTimer()
    }

    private func startCooldownTimer() {
        guard cooldownTask == nil else { return }
        cooldownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                let remaining = self.throttle.remainingSeconds()
                self.unlockCooldownRemaining = remaining
                if remaining > 0 {
                    if self.state == .locked {
                        self.unlockError = .rateLimited(seconds: remaining)
                    }
                } else {
                    if case .rateLimited = self.unlockError {
                        self.unlockError = nil
                    }
                    self.cooldownTask = nil
                    return
                }
            }
        }
    }

    private func stopCooldownTimer() {
        cooldownTask?.cancel()
        cooldownTask = nil
    }

    private func refreshBackupMnemonicState() {
        if isOpen, let activeKey = key {
            hasBackupMnemonic = (try? keyStore.loadBackupEnvelope())?.vaultKeyId == activeKey.id
        } else {
            hasBackupMnemonic = keyStore.hasBackupEnvelope()
        }
    }

    /// Unlocks the vault purely in-app by deriving the key-encrypting key from the user's vault password.
    func unlock(password: String, minimumDuration: Duration = .zero) async {
        guard state == .locked else { return }
        let remaining = throttle.remainingSeconds()
        if remaining > 0 {
            unlockCooldownRemaining = remaining
            unlockError = .rateLimited(seconds: remaining)
            startCooldownTimer()
            return
        }
        guard !password.isEmpty else {
            unlockError = .wrongPassword
            return
        }

        unlockError = nil
        state = .unlocking
        unlockGeneration &+= 1
        let generation = unlockGeneration
        let startedAt = clock.now

        do {
            guard let wrapped = try keyStore.loadWrapped() else {
                refreshAuthState()
                lock()
                return
            }

            let derivedKey = try await Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: password, salt: wrapped.salt, rounds: wrapped.rounds)
            }.value

            guard generation == unlockGeneration, state == .unlocking else { return }

            let unlockedKey = try VaultCrypto.unwrap(wrapped, using: derivedKey)
            let (activeLease, unlockedCards) = try openOrInitializeVault(with: unlockedKey)

            await finishMinimumDuration(since: startedAt, minimum: minimumDuration)
            guard generation == unlockGeneration, state == .unlocking else {
                unlockedKey.zeroize()
                return
            }

            activateSession(key: unlockedKey, lease: activeLease, cards: unlockedCards, hasAppPassword: true)
        } catch {
            await finishMinimumDuration(since: startedAt, minimum: minimumDuration)
            guard generation == unlockGeneration else { return }
            let failureError: UnlockError
            if let cryptoError = error as? VaultCrypto.Failure, cryptoError == .wrongKey {
                let cooldown = throttle.recordFailure()
                failureError = cooldown > 0 ? .rateLimited(seconds: cooldown) : .wrongPassword
            } else {
                failureError = .generic
                if let failure = error as? KeyStore.Failure {
                    Self.logger.error("Key envelope read failed during unlock (errno \(failure.code.rawValue, privacy: .public))")
                }
            }
            resetLockedState()
            if unlockCooldownRemaining == 0 {
                unlockError = failureError
            }
        }
    }

    /// Sets up the initial in-app unlock password for a new local vault.
    func setupAppPassword(_ password: String, confirm: String, minimumDuration: Duration = .zero) async {
        guard state == .locked else { return }
        if let validationError = validateNewPassword(password, confirm: confirm) {
            unlockError = validationError
            return
        }

        unlockError = nil
        state = .unlocking
        unlockGeneration &+= 1
        let generation = unlockGeneration
        let startedAt = clock.now

        do {
            let salt = VaultCrypto.randomSalt()
            let rounds = VaultCrypto.defaultPasscodeRounds
            let derivedKey = try await Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: password, salt: salt, rounds: rounds)
            }.value

            guard generation == unlockGeneration, state == .unlocking else { return }

            let activeLease = try disk.beginSession()
            guard try disk.read() == nil else {
                throw VaultCrypto.Failure.wrongKey
            }

            let newKey = VaultKey()
            let emptyVault = try VaultCrypto.seal([], with: newKey)
            let wrapped = try VaultCrypto.wrap(newKey, using: derivedKey, salt: salt, rounds: rounds)
            try keyStore.saveWrapped(wrapped)
            do {
                try disk.write(emptyVault)
            } catch {
                keyStore.undoCreation()
                throw error
            }

            await finishMinimumDuration(since: startedAt, minimum: minimumDuration)
            guard generation == unlockGeneration, state == .unlocking else {
                newKey.zeroize()
                return
            }

            activateSession(key: newKey, lease: activeLease, cards: [], hasAppPassword: true)
        } catch {
            await finishMinimumDuration(since: startedAt, minimum: minimumDuration)
            guard generation == unlockGeneration else { return }
            lock()
            unlockError = .generic
            if let failure = error as? KeyStore.Failure {
                Self.logger.error("Key envelope write failed during setup (errno \(failure.code.rawValue, privacy: .public))")
            }
        }
    }

    private func finishMinimumDuration(since startedAt: ContinuousClock.Instant, minimum: Duration) async {
        guard minimum > .zero else { return }
        let elapsed = startedAt.duration(to: clock.now)
        if elapsed < minimum {
            try? await clock.sleep(for: minimum - elapsed)
        }
    }

    /// Configures an in-app unlock password while the vault is already unlocked (e.g. from Settings).
    func setAppPasswordWhileUnlocked(_ password: String, confirm: String) async -> UnlockError? {
        guard isOpen, let activeKey = key else { return .generic }
        if let validationError = validateNewPassword(password, confirm: confirm) {
            return validationError
        }

        do {
            let salt = VaultCrypto.randomSalt()
            let rounds = VaultCrypto.defaultPasscodeRounds
            let derivedKey = try await Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: password, salt: salt, rounds: rounds)
            }.value

            guard isOpen, let currentKey = key, currentKey === activeKey else { return .generic }
            let wrapped = try VaultCrypto.wrap(currentKey, using: derivedKey, salt: salt, rounds: rounds)
            try keyStore.saveWrapped(wrapped)
            hasAppPassword = true
            lockMode = .unlock
            return nil
        } catch {
            return .generic
        }
    }

    /// Verifies the current in-app password and re-wraps the vault master key with a new password.
    func changeAppPassword(current: String, next: String, confirm: String) async -> UnlockError? {
        guard isOpen, let activeKey = key else { return .generic }
        guard !current.isEmpty else { return .wrongPassword }
        if let validationError = validateNewPassword(next, confirm: confirm) {
            return validationError
        }

        do {
            guard let existingWrapped = try keyStore.loadWrapped() else { return .generic }
            let currentDerived = try await Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: current, salt: existingWrapped.salt, rounds: existingWrapped.rounds)
            }.value

            let verified = try VaultCrypto.unwrap(existingWrapped, using: currentDerived)
            verified.zeroize()

            let newSalt = VaultCrypto.randomSalt()
            let rounds = VaultCrypto.defaultPasscodeRounds
            let nextDerived = try await Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: next, salt: newSalt, rounds: rounds)
            }.value

            guard isOpen, let currentKey = key, currentKey === activeKey else { return .generic }
            let updatedWrapped = try VaultCrypto.wrap(currentKey, using: nextDerived, salt: newSalt, rounds: rounds)
            try keyStore.saveWrapped(updatedWrapped)
            hasAppPassword = true
            return nil
        } catch let failure as VaultCrypto.Failure where failure == .wrongKey {
            return .wrongPassword
        } catch {
            return .generic
        }
    }

    func lock() {
        resetLockedState()
        // A new lock (e.g. system sleep) may reuse the same hosting controller.
        // Retries within a session keep their identity.
        lockSessionID = unlockGeneration
    }

    private func resetLockedState() {
        unlockGeneration &+= 1
        idleTask?.cancel()
        idleTask = nil
        clipboard.clear()
        clipboardStatus = nil
        cards = []
        pendingCards = nil
        key?.zeroize()
        key = nil
        lease = nil
        needsSave = false
        unlockError = nil
        state = .locked
        refreshAuthState()
    }

    func setAutoLockDelay(_ delay: AutoLockDelay) {
        guard delay != autoLockDelay else { return }
        autoLockDelay = delay
        if isOpen { lastActivity = clock.now }
        restartIdleTimer()
    }

    func recordActivity() {
        guard isOpen else { return }
        checkIdle()
        if isOpen { lastActivity = clock.now }
    }

    func checkIdle() {
        if isOpen, let idleDeadline, clock.now >= idleDeadline { lock() }
    }

    @discardableResult
    func upsert(_ draft: Card) -> Bool {
        guard state == .unlocked, !needsSave else { return false }
        var card = draft
        card.title = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !card.title.isEmpty else { return false }

        let allowedIDs = Set(cards.filter { card.canLink(to: $0) }.map(\.id))
        var seen = Set<UUID>()
        card.linkedIdentityIDs = card.linkedIdentityIDs.filter { allowedIDs.contains($0) && seen.insert($0).inserted }
        let previousPalette = Card.tagColorPalette(from: cards)
        card.normalizeTagsAndColors(inheriting: previousPalette)
        var tagColorOverrides: [String: TagColor] = [:]
        if let explicitColors = card.tagColors {
            for (tag, color) in explicitColors where previousPalette[tag] != color {
                tagColorOverrides[tag] = color
            }
        }
        card.updatedAt = .now
        var next = cards
        if let index = next.firstIndex(where: { $0.id == card.id }) {
            // Changing a drag-group identity must not leave a mixed group behind.
            // Editor-selected identity links remain untouched.
            if CardDragGrouping.key(for: next[index]) != CardDragGrouping.key(for: card) {
                card.manualGroupID = nil
                card.manualGroupIsCover = nil
                card.manualGroupOrder = nil
            }
            next[index] = card
        } else {
            card.createdAt = card.updatedAt
            card.sortIndex = (cards.map(\.sortIndex).max() ?? -1) + 1
            next.append(card)
        }
        if !tagColorOverrides.isEmpty {
            next = Card.synchronizeTagColors(in: next, overrides: tagColorOverrides)
        }
        pendingCards = next
        return save()
    }

    func delete(_ id: UUID) {
        guard state == .unlocked, !needsSave else { return }
        var next = cards
        next.removeAll { $0.id == id }
        for index in next.indices where next[index].linkedIdentityIDs.contains(id) {
            next[index].linkedIdentityIDs.removeAll { $0 == id }
            next[index].updatedAt = .now
        }
        Self.normalizeManualGroups(in: &next)
        pendingCards = next
        save()
    }

    // MARK: - Long-Press Drag Grouping (Separate from Editor Identity Links)

    /// Groups compatible peers using the same policy as drag feedback and list presentation.
    /// Returns the cover card ID on success, or `nil` if rejected.
    @discardableResult
    func mergeIntoManualGroup(cardID: UUID, targetCardID: UUID) -> UUID? {
        guard state == .unlocked, !needsSave, cardID != targetCardID else { return nil }
        var next = cards
        Self.normalizeManualGroups(in: &next)
        guard let draggedIdx = next.firstIndex(where: { $0.id == cardID }),
              let targetIdx = next.firstIndex(where: { $0.id == targetCardID }) else { return nil }

        guard CardDragGrouping.rejection(for: next[draggedIdx], target: next[targetIdx]) == nil else { return nil }

        // Check the whole target group, including members hidden by search.
        let existingTargetGroupID: UUID? = {
            guard let gid = next[targetIdx].manualGroupID else { return nil }
            let members = next.filter { $0.manualGroupID == gid }
            return CardDragGrouping.isValidGroup(members) ? gid : nil
        }()

        let now = Date.now
        let groupID = existingTargetGroupID ?? UUID()

        if existingTargetGroupID == nil {
            next[targetIdx].manualGroupID = groupID
            next[targetIdx].manualGroupIsCover = true
            next[targetIdx].manualGroupOrder = 0
            next[targetIdx].updatedAt = now
        }

        let maxOrder = next
            .filter { $0.manualGroupID == groupID && $0.id != cardID }
            .compactMap(\.manualGroupOrder)
            .max() ?? 0

        next[draggedIdx].manualGroupID = groupID
        next[draggedIdx].manualGroupIsCover = false
        next[draggedIdx].manualGroupOrder = maxOrder + 1
        next[draggedIdx].updatedAt = now

        Self.normalizeManualGroups(in: &next)
        let coverID = next.first(where: { $0.manualGroupID == groupID && $0.manualGroupIsCover == true })?.id
            ?? next[targetIdx].id

        pendingCards = next
        return save() ? coverID : nil
    }

    /// Detaches a single card from its manual peer group. If only 1 card remains in the group,
    /// the group dissolves automatically so both cards return to standalone items.
    @discardableResult
    func detachFromManualGroup(cardID: UUID) -> (saved: Bool, dissolved: Bool, remainingCoverID: UUID?) {
        guard state == .unlocked, !needsSave else { return (false, false, nil) }
        var next = cards
        guard let idx = next.firstIndex(where: { $0.id == cardID }),
              let groupID = next[idx].manualGroupID else { return (false, false, nil) }

        let now = Date.now
        next[idx].manualGroupID = nil
        next[idx].manualGroupIsCover = nil
        next[idx].manualGroupOrder = nil
        next[idx].updatedAt = now

        Self.normalizeManualGroups(in: &next)
        let remainingMembers = next.filter { $0.manualGroupID == groupID }
        let dissolved = remainingMembers.isEmpty
        let remainingCoverID = remainingMembers.first(where: { $0.manualGroupIsCover == true })?.id

        pendingCards = next
        let ok = save()
        return (ok, dissolved, remainingCoverID)
    }

    /// Promotes a member card inside a manual peer group to become the displayed cover card.
    @discardableResult
    func promoteManualGroupCover(cardID: UUID) -> Bool {
        guard state == .unlocked, !needsSave else { return false }
        var next = cards
        guard let promotedIdx = next.firstIndex(where: { $0.id == cardID }),
              let groupID = next[promotedIdx].manualGroupID else { return false }

        let memberIndices = next.indices.filter { next[$0].manualGroupID == groupID }
        guard memberIndices.count >= 2 else { return false }

        let now = Date.now
        let previousCoverIdx = memberIndices.first(where: { next[$0].manualGroupIsCover == true && $0 != promotedIdx })
        let remainingNonPromoted = memberIndices
            .filter { $0 != promotedIdx && $0 != previousCoverIdx }
            .sorted { lhs, rhs in
                let lo = next[lhs].manualGroupOrder ?? Int.max
                let ro = next[rhs].manualGroupOrder ?? Int.max
                if lo != ro { return lo < ro }
                return Card.defaultSortOrder(next[lhs], next[rhs])
            }

        next[promotedIdx].manualGroupIsCover = true
        next[promotedIdx].manualGroupOrder = 0
        next[promotedIdx].updatedAt = now

        var order = 1
        if let prevIdx = previousCoverIdx {
            next[prevIdx].manualGroupIsCover = false
            next[prevIdx].manualGroupOrder = order
            next[prevIdx].updatedAt = now
            order += 1
        }
        for i in remainingNonPromoted {
            next[i].manualGroupIsCover = false
            next[i].manualGroupOrder = order
            next[i].updatedAt = now
            order += 1
        }

        pendingCards = next
        return save()
    }

    /// Enforces drag-group compatibility, >= 2 members, and exactly 1 cover.
    /// Invalid legacy drag groups become standalone cards; identity links are never modified.
    static func normalizeManualGroups(in cards: inout [Card]) {
        var indicesByGroup: [UUID: [Int]] = [:]
        for idx in cards.indices {
            if let gid = cards[idx].manualGroupID {
                indicesByGroup[gid, default: []].append(idx)
            }
        }

        for (_, indices) in indicesByGroup {
            guard CardDragGrouping.isValidGroup(indices.map { cards[$0] }) else {
                for idx in indices {
                    cards[idx].manualGroupID = nil
                    cards[idx].manualGroupIsCover = nil
                    cards[idx].manualGroupOrder = nil
                }
                continue
            }

            let ordered = indices.sorted { lhs, rhs in
                let lCover = cards[lhs].manualGroupIsCover == true
                let rCover = cards[rhs].manualGroupIsCover == true
                if lCover != rCover { return lCover }
                let lo = cards[lhs].manualGroupOrder ?? Int.max
                let ro = cards[rhs].manualGroupOrder ?? Int.max
                if lo != ro { return lo < ro }
                return Card.defaultSortOrder(cards[lhs], cards[rhs])
            }
            for (rank, idx) in ordered.enumerated() {
                cards[idx].manualGroupIsCover = (rank == 0)
                cards[idx].manualGroupOrder = rank
            }
        }
    }

    /// Publish a mutation only after the encrypted file was written successfully.
    @discardableResult
    func save() -> Bool {
        guard state == .unlocked, let key else { return false }
        var snapshot = pendingCards ?? cards
        Self.normalizeManualGroups(in: &snapshot)
        state = .saving
        defer { state = .unlocked }
        do {
            try disk.write(VaultCrypto.seal(snapshot, with: key))
            cards = snapshot
            pendingCards = nil
            needsSave = false
            expiryNotifications.sync(cards)
            return true
        } catch {
            needsSave = true
            return false
        }
    }

    func discardPendingChanges() {
        guard state == .unlocked else { return }
        pendingCards = nil
        needsSave = false
    }

    func copy(_ value: String, secret: Bool) -> Bool {
        guard state == .unlocked else { return false }
        guard clipboard.copy(value, secret: secret) else { return false }
        clipboardStatus = ClipboardStatus(expiresAt: .now.addingTimeInterval(30), isSecret: secret)
        return true
    }

    func clearClipboard() {
        clipboard.clear()
        clipboardStatus = nil
    }

    // MARK: - Backup Mnemonic & .udpt Export / Import

    func verifyCurrentAppPassword(_ password: String) async -> Bool {
        guard isOpen else { return false }
        if !hasAppPassword { return true }
        guard !password.isEmpty else { return false }
        do {
            guard let wrapped = try keyStore.loadWrapped() else { return false }
            let derived = try await Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: password, salt: wrapped.salt, rounds: wrapped.rounds)
            }.value
            let verified = try VaultCrypto.unwrap(wrapped, using: derived)
            verified.zeroize()
            return true
        } catch {
            return false
        }
    }

    func activateBackupMnemonic(words: [String], currentPassword: String? = nil) async throws {
        guard isOpen, let activeKey = key else {
            throw VaultCrypto.Failure.wrongKey
        }
        if hasAppPassword, hasBackupMnemonic {
            guard let currentPassword, await verifyCurrentAppPassword(currentPassword) else {
                throw UnlockError.wrongPassword
            }
        } else if let currentPassword, hasAppPassword {
            guard await verifyCurrentAppPassword(currentPassword) else {
                throw UnlockError.wrongPassword
            }
        }

        let canonical = try VaultMnemonic.validate(words)
        let salt = VaultCrypto.randomSalt()
        let rounds = VaultMnemonic.backupKDFRounds
        let derivedKey = try await Task.detached(priority: .userInitiated) {
            try VaultMnemonic.deriveBackupKey(words: canonical, salt: salt, rounds: rounds)
        }.value

        guard isOpen, let currentKey = key, currentKey === activeKey else {
            throw VaultCrypto.Failure.wrongKey
        }
        let wrapped = try VaultCrypto.wrap(
            currentKey,
            using: derivedKey,
            salt: salt,
            rounds: rounds,
            aadPrefix: VaultMnemonic.backupAADPrefix
        )
        let envelope = KeyStore.StoredBackupEnvelope(
            version: 1,
            vaultKeyId: currentKey.id,
            createdAt: .now,
            wrappedKey: wrapped
        )
        try keyStore.saveBackupEnvelope(envelope)
        hasBackupMnemonic = true
    }

    func exportUDPTData() throws -> Data {
        guard isOpen, let activeKey = key else {
            throw UDPTArchive.Failure.missingBackupEnvelope
        }
        guard let envelope = try keyStore.loadBackupEnvelope(), envelope.vaultKeyId == activeKey.id else {
            throw UDPTArchive.Failure.missingBackupEnvelope
        }
        return try UDPTArchive.seal(cards: cards, vaultKey: activeKey, envelope: envelope)
    }

    @discardableResult
    func importCards(_ selectedCards: [Card], conflictPolicy: ImportConflictPolicy) -> ImportSummary? {
        guard state == .unlocked, !needsSave else { return nil }
        let prepared = prepareCardsForMerge(selectedCards, against: cards, conflictPolicy: conflictPolicy)
        var merged = cards
        var indexByID: [UUID: Int] = Dictionary(
            merged.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { _, latest in latest }
        )
        var nextSortIndex = (merged.map(\.sortIndex).max() ?? -1) + 1
        var added = 0
        var updated = 0
        var skipped = 0

        for imported in prepared {
            if let existingIdx = indexByID[imported.id] {
                switch conflictPolicy {
                case .keepNewer:
                    // VaultCrypto serializes timestamps at ISO-8601 whole-second granularity.
                    if imported.updatedAt.timeIntervalSince(merged[existingIdx].updatedAt) >= 1.0 {
                        var replacement = imported
                        replacement.sortIndex = merged[existingIdx].sortIndex
                        merged[existingIdx] = replacement
                        updated += 1
                    } else {
                        skipped += 1
                    }
                case .overwriteExisting:
                    var replacement = imported
                    replacement.sortIndex = merged[existingIdx].sortIndex
                    merged[existingIdx] = replacement
                    updated += 1
                case .keepBoth:
                    var appended = imported
                    appended.sortIndex = nextSortIndex
                    nextSortIndex += 1
                    indexByID[appended.id] = merged.count
                    merged.append(appended)
                    added += 1
                }
            } else {
                var appended = imported
                appended.sortIndex = nextSortIndex
                nextSortIndex += 1
                indexByID[appended.id] = merged.count
                merged.append(appended)
                added += 1
            }
        }

        merged = sanitizeLinkedIdentities(in: merged)
        merged = Card.synchronizeTagColors(in: merged)
        pendingCards = merged
        guard save() else {
            pendingCards = nil
            return nil
        }
        return ImportSummary(added: added, updated: updated, skipped: skipped)
    }

    func setupVaultFromBackup(
        selectedCards: [Card],
        newPassword: String,
        confirm: String,
        mnemonicWords: [String]
    ) async -> UnlockError? {
        guard state == .locked, !disk.exists else { return .generic }
        if let validationError = validateNewPassword(newPassword, confirm: confirm) {
            unlockError = validationError
            return validationError
        }
        guard let canonicalWords = try? VaultMnemonic.validate(mnemonicWords) else {
            unlockError = .generic
            return .generic
        }

        unlockError = nil
        state = .unlocking
        unlockGeneration &+= 1
        let generation = unlockGeneration

        do {
            let passwordSalt = VaultCrypto.randomSalt()
            let passwordRounds = VaultCrypto.defaultPasscodeRounds
            let backupSalt = VaultCrypto.randomSalt()
            let backupRounds = VaultMnemonic.backupKDFRounds

            async let passwordTask = Task.detached(priority: .userInitiated) {
                try VaultCrypto.deriveKey(from: newPassword, salt: passwordSalt, rounds: passwordRounds)
            }.value
            async let backupTask = Task.detached(priority: .userInitiated) {
                try VaultMnemonic.deriveBackupKey(words: canonicalWords, salt: backupSalt, rounds: backupRounds)
            }.value
            let (passwordDerived, backupDerived) = try await (passwordTask, backupTask)

            guard generation == unlockGeneration, state == .unlocking else { return .generic }

            let activeLease = try disk.beginSession()
            let newKey = VaultKey()
            var restoredCards = sanitizeLinkedIdentities(in: selectedCards)
            Self.normalizeManualGroups(in: &restoredCards)
            for idx in restoredCards.indices {
                restoredCards[idx].sortIndex = idx
            }

            let sealedVault = try VaultCrypto.seal(restoredCards, with: newKey)
            let wrappedPass = try VaultCrypto.wrap(newKey, using: passwordDerived, salt: passwordSalt, rounds: passwordRounds)
            let wrappedBackup = try VaultCrypto.wrap(
                newKey,
                using: backupDerived,
                salt: backupSalt,
                rounds: backupRounds,
                aadPrefix: VaultMnemonic.backupAADPrefix
            )
            let envelope = KeyStore.StoredBackupEnvelope(
                version: 1,
                vaultKeyId: newKey.id,
                createdAt: .now,
                wrappedKey: wrappedBackup
            )

            try keyStore.saveWrapped(wrappedPass)
            try keyStore.saveBackupEnvelope(envelope)
            do {
                try disk.write(sealedVault)
            } catch {
                keyStore.purgeAll()
                throw error
            }
            activateSession(key: newKey, lease: activeLease, cards: restoredCards, hasAppPassword: true, hasBackupMnemonicOverride: true)
            return nil
        } catch {
            guard generation == unlockGeneration else { return .generic }
            lock()
            unlockError = .generic
            return .generic
        }
    }

    private func prepareCardsForMerge(
        _ importedCards: [Card],
        against existingCards: [Card],
        conflictPolicy: ImportConflictPolicy
    ) -> [Card] {
        guard conflictPolicy == .keepBoth else { return importedCards }
        let existingIDs = Set(existingCards.map(\.id))
        var remapped: [UUID: UUID] = [:]
        for card in importedCards where existingIDs.contains(card.id) {
            remapped[card.id] = UUID()
        }
        guard !remapped.isEmpty else { return importedCards }

        return importedCards.map { card in
            var copy = card
            if let freshID = remapped[card.id] {
                copy.id = freshID
            }
            if !copy.linkedIdentityIDs.isEmpty {
                copy.linkedIdentityIDs = copy.linkedIdentityIDs.map { remapped[$0] ?? $0 }
            }
            return copy
        }
    }

    private func sanitizeLinkedIdentities(in items: [Card]) -> [Card] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return items.map { card in
            var copy = card
            var seen = Set<UUID>()
            copy.linkedIdentityIDs = card.linkedIdentityIDs.filter { targetID in
                guard let target = byID[targetID], card.canLink(to: target) else { return false }
                return seen.insert(targetID).inserted
            }
            return copy
        }
    }

    private func openOrInitializeVault(with activeKey: VaultKey) throws -> (VaultLease, [Card]) {
        let activeLease = try disk.beginSession()
        if let data = try disk.read() {
            return (activeLease, try VaultCrypto.open(data, with: activeKey))
        }
        let emptyVault = try VaultCrypto.seal([], with: activeKey)
        try disk.write(emptyVault)
        return (activeLease, [])
    }

    /// Single source of truth for transitioning the vault into `.unlocked` so every auth path enforces the same invariants.
    private func activateSession(
        key unlockedKey: VaultKey,
        lease activeLease: VaultLease,
        cards unlockedCards: [Card],
        hasAppPassword: Bool,
        updateLockMode: Bool = true,
        hasBackupMnemonicOverride: Bool? = nil
    ) {
        key = unlockedKey
        lease = activeLease
        cards = unlockedCards
        self.hasAppPassword = hasAppPassword
        if updateLockMode { lockMode = .unlock }
        state = .unlocked
        resetUnlockThrottle()
        if let override = hasBackupMnemonicOverride {
            hasBackupMnemonic = override
        } else {
            refreshBackupMnemonicState()
        }
        lastActivity = clock.now
        restartIdleTimer()
        expiryNotifications.sync(unlockedCards)
    }

    private func validateNewPassword(_ password: String, confirm: String) -> UnlockError? {
        guard password.count >= Self.minimumPasswordLength else { return .passwordTooShort }
        guard password == confirm else { return .passwordsDoNotMatch }
        return nil
    }

    private var idleDeadline: ContinuousClock.Instant? {
        autoLockDelay.interval.map { lastActivity.advanced(by: $0) }
    }

    private func restartIdleTimer() {
        idleTask?.cancel()
        idleTask = nil
        guard isOpen, idleDeadline != nil else { return }
        checkIdle()
        guard isOpen else { return }

        let clock = self.clock
        idleTask = Task { [weak self] in
            while !Task.isCancelled, let deadline = self?.idleDeadline {
                do { try await clock.sleep(until: deadline) } catch { return }
                guard !Task.isCancelled else { return }
                // Input may have advanced the deadline while this task was asleep.
                self?.checkIdle()
            }
        }
    }
}

struct ClipboardStatus: Equatable {
    let expiresAt: Date
    let isSecret: Bool
}

enum AutoLockDelay: Int, CaseIterable, Identifiable {
    case halfMinute = 30
    case minute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case never = 0

    static let preferenceKey = "autoLockSeconds"
    static var current: Self {
        current(defaults: VaultEnvironment.current.defaults)
    }

    static func current(defaults: UserDefaults) -> Self {
        guard let seconds = defaults.object(forKey: preferenceKey) as? Int else {
            return .never
        }
        return Self(rawValue: seconds) ?? .never
    }

    var id: Self { self }
    var title: String { L10n.text("settings.autolock.\(rawValue)") }
    var interval: Duration? { self == .never ? nil : .seconds(rawValue) }
}
