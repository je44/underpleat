import Darwin
import Foundation

struct VaultDisk {
    let directory: URL
    var file: URL { directory.appending(path: "vault.pwcf") }

    /// O(1) existence check without reading the encrypted vault payload into memory.
    var exists: Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    func beginSession() throws -> VaultLease {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        _ = Darwin.chmod(file.path, 0o600)
        return try VaultLease(path: directory.appending(path: ".vault.lock").path)
    }

    func read() throws -> Data? {
        do {
            return try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func write(_ encrypted: Data) throws {
        // Create temp file directly with 0o600, fsync, then rename atomically so vault.pwcf is never world-readable.
        let temp = directory.appending(path: ".vault.pwcf.tmp.\(UUID().uuidString)")
        let fd = Darwin.open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var succeeded = false
        defer {
            Darwin.close(fd)
            if !succeeded { Darwin.unlink(temp.path) }
        }

        try encrypted.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                offset += written
            }
        }

        guard Darwin.fsync(fd) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard Darwin.rename(temp.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        succeeded = true
    }
}

final class VaultLease {
    private let descriptor: Int32

    init(path: String) throws {
        let fd = Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(fd)
            throw POSIXError(.EBUSY)
        }
        descriptor = fd
    }

    deinit { Darwin.close(descriptor) }
}
