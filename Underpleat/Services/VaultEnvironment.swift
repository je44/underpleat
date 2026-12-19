import Foundation

/// Runtime storage and defaults paths for the local vault.
struct VaultEnvironment {
    let storageDirectory: URL
    let defaults: UserDefaults

    static let current: VaultEnvironment = {
        let bundleID = Bundle.main.bundleIdentifier ?? "io.github.je44.underpleat"
        return VaultEnvironment(
            storageDirectory: URL.applicationSupportDirectory.appending(path: bundleID, directoryHint: .isDirectory),
            defaults: .standard
        )
    }()
}
