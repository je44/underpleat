import Darwin
import Foundation

/// Persists encrypted master-key envelopes inside the app's local sandbox container (`0o700` directory, `0o600` files).
struct KeyStore {
    struct Failure: Error {
        let code: POSIXErrorCode
    }

    struct StoredBackupEnvelope: Codable, Equatable, Sendable {
        let version: Int
        let vaultKeyId: UUID
        let createdAt: Date
        let wrappedKey: VaultCrypto.WrappedVaultKey
    }

    let directory: URL

    private static let wrappedFilename = "vault-key.envelope"
    private static let backupFilename = "vault-backup.envelope"
    private static let maxEnvelopeBytes = 1024 * 1024

    private var wrappedURL: URL { directory.appending(path: Self.wrappedFilename) }
    private var backupURL: URL { directory.appending(path: Self.backupFilename) }

    // MARK: - In-App Password-Wrapped Vault Key

    func hasWrappedKey() -> Bool {
        regularFileExists(at: wrappedURL)
    }

    func loadWrapped() throws -> VaultCrypto.WrappedVaultKey? {
        guard let raw = try readFile(at: wrappedURL) else { return nil }
        return try JSONDecoder().decode(VaultCrypto.WrappedVaultKey.self, from: raw)
    }

    func saveWrapped(_ wrapped: VaultCrypto.WrappedVaultKey) throws {
        let encoded = try JSONEncoder().encode(wrapped)
        try writeAtomic(encoded, to: wrappedURL)
    }

    func undoCreation() {
        removeFile(at: wrappedURL)
    }

    // MARK: - Backup Mnemonic Key Envelope (Never Stores Plaintext Mnemonic)

    func hasBackupEnvelope() -> Bool {
        regularFileExists(at: backupURL)
    }

    func loadBackupEnvelope() throws -> StoredBackupEnvelope? {
        guard let raw = try readFile(at: backupURL) else { return nil }
        return try JSONDecoder().decode(StoredBackupEnvelope.self, from: raw)
    }

    func saveBackupEnvelope(_ envelope: StoredBackupEnvelope) throws {
        let encoded = try JSONEncoder().encode(envelope)
        try writeAtomic(encoded, to: backupURL)
    }

    func deleteBackupEnvelope() {
        removeFile(at: backupURL)
    }

    func purgeAll() {
        undoCreation()
        deleteBackupEnvelope()
    }

    // MARK: - Atomic Sandbox File I/O

    private func regularFileExists(at url: URL) -> Bool {
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    private func readFile(at url: URL) throws -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw Failure(code: POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= Self.maxEnvelopeBytes else {
            throw Failure(code: .EIO)
        }

        let expected = Int(st.st_size)
        guard expected > 0 else { return Data() }
        var data = Data(count: expected)
        var offset = 0
        try data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            while offset < expected {
                let n = Darwin.read(fd, base.advanced(by: offset), expected - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw Failure(code: POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                if n == 0 { break }
                offset += n
            }
        }
        if offset < expected {
            data.removeSubrange(offset..<expected)
        }
        return data
    }

    private func writeAtomic(_ data: Data, to target: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let temp = directory.appending(path: ".\(target.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = Darwin.open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure(code: POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var succeeded = false
        defer {
            Darwin.close(fd)
            if !succeeded { Darwin.unlink(temp.path) }
        }

        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw Failure(code: POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                offset += written
            }
        }

        guard Darwin.fsync(fd) == 0 else { throw Failure(code: POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard Darwin.rename(temp.path, target.path) == 0 else {
            throw Failure(code: POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        succeeded = true
    }

    private func removeFile(at url: URL) {
        _ = Darwin.unlink(url.path)
    }
}
