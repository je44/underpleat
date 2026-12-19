import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// Portable, self-contained encrypted `.udpt` archive format for Underpleat disaster recovery & selective restore.
enum UDPTArchive {
    enum Failure: Error {
        case invalidArchive
        case unsupportedFormat
        case wrongMnemonic
        case missingBackupEnvelope
        case archiveTooLarge
    }

    /// Explicit upper bound for imported `.udpt` files to prevent unbounded RAM allocation from malformed/accidental files.
    static let maxArchiveSize = 64 * 1024 * 1024 // 64 MB

    struct DecryptedArchive {
        let exportedAt: Date
        let cards: [Card]
    }

    private struct Header: Codable {
        let schema: Int
        let cipher: String
        let kdf: String
        let wrappedKey: VaultCrypto.WrappedVaultKey
        let fileSalt: Data
        let nonce: Data
    }

    private struct Payload: Codable {
        let schema: Int
        let exportedAt: Date
        let cards: [Card]
    }

    static let fileExtension = "udpt"
    static var contentType: UTType {
        UTType(filenameExtension: fileExtension, conformingTo: .data) ?? .data
    }

    static let magicBytes = Data([0x55, 0x44, 0x50, 0x54]) // "UDPT"
    private static let prefix = Data([0x55, 0x44, 0x50, 0x54, 1, 0]) // UDPT v1 LE
    private static let cipherName = "AES-256-GCM-HKDF-SHA256"
    private static let kdfName = "PBKDF2-HMAC-SHA256"
    private static let payloadContext = Data("UDPT-v1-payload".utf8)
    private static let maxHeader = 4096
    private static let tagLength = 16

    static func seal(
        cards: [Card],
        vaultKey: VaultKey,
        envelope: KeyStore.StoredBackupEnvelope,
        exportedAt: Date = .now
    ) throws -> Data {
        guard vaultKey.byteCount == 32,
              envelope.vaultKeyId == vaultKey.id,
              envelope.wrappedKey.rounds >= VaultMnemonic.backupKDFRounds else {
            throw Failure.missingBackupEnvelope
        }

        let fileSalt = VaultCrypto.randomSalt()
        let nonce = AES.GCM.Nonce()
        let header = Header(
            schema: 1,
            cipher: cipherName,
            kdf: kdfName,
            wrappedKey: envelope.wrappedKey,
            fileSalt: fileSalt,
            nonce: nonce.withUnsafeBytes { Data($0) }
        )
        let headerBytes = try VaultCrypto.encoder.encode(header)
        var lengthLE = UInt32(headerBytes.count).littleEndian
        let lengthBytes = withUnsafeBytes(of: &lengthLE) { Data($0) }
        let aad = prefix + lengthBytes + headerBytes

        var rawPayload = try VaultCrypto.encoder.encode(Payload(schema: 1, exportedAt: exportedAt, cards: cards))
        defer { zeroizeData(&rawPayload) }
        var paddedPayload = VaultCrypto.padPayload(rawPayload)
        defer { zeroizeData(&paddedPayload) }

        let fileKey = try VaultCrypto.deriveSubkey(from: vaultKey, salt: fileSalt, context: payloadContext)
        let sealed = try AES.GCM.seal(paddedPayload, using: fileKey, nonce: nonce, authenticating: aad)
        return aad + sealed.ciphertext + sealed.tag
    }

    static func open(_ data: Data, mnemonicWords: [String]) throws -> DecryptedArchive {
        let parsed = try parseEnvelope(from: data)
        let derivedKey: SymmetricKey
        do {
            derivedKey = try VaultMnemonic.deriveBackupKey(
                words: mnemonicWords,
                salt: parsed.header.wrappedKey.salt,
                rounds: parsed.header.wrappedKey.rounds
            )
        } catch let mnemonicError as VaultMnemonic.Error {
            throw mnemonicError
        } catch {
            throw Failure.invalidArchive
        }
        return try decryptParsed(parsed, derivedKey: derivedKey)
    }

    static func openAsync(_ data: Data, mnemonicWords: [String]) async throws -> DecryptedArchive {
        let parsed = try parseEnvelope(from: data)
        let canonicalWords = try VaultMnemonic.validate(mnemonicWords)
        let salt = parsed.header.wrappedKey.salt
        let rounds = parsed.header.wrappedKey.rounds
        let derivedKey = try await Task.detached(priority: .userInitiated) {
            try VaultMnemonic.deriveBackupKey(words: canonicalWords, salt: salt, rounds: rounds)
        }.value
        return try decryptParsed(parsed, derivedKey: derivedKey)
    }

    private struct ParsedEnvelope {
        let aad: Data
        let header: Header
        let ciphertext: Data
        let tag: Data
    }

    private static func parseEnvelope(from data: Data) throws -> ParsedEnvelope {
        guard data.count >= 10 + tagLength, data.prefix(4) == magicBytes else {
            throw Failure.invalidArchive
        }
        guard data.prefix(6) == prefix else {
            throw Failure.unsupportedFormat
        }
        let headerLength = data.dropFirst(6).prefix(4).enumerated().reduce(0) {
            $0 | (Int($1.element) << ($1.offset * 8))
        }
        guard (1...maxHeader).contains(headerLength), data.count >= 10 + headerLength + tagLength else {
            throw Failure.invalidArchive
        }

        let aad = Data(data.prefix(10 + headerLength))
        let headerBytes = Data(data.dropFirst(10).prefix(headerLength))
        let header = try VaultCrypto.decoder.decode(Header.self, from: headerBytes)
        guard header.schema == 1,
              header.cipher == cipherName,
              header.kdf == kdfName else {
            throw Failure.unsupportedFormat
        }
        guard header.wrappedKey.rounds >= VaultMnemonic.backupKDFRounds,
              header.fileSalt.count == 32,
              header.nonce.count == 12 else {
            throw Failure.invalidArchive
        }
        return ParsedEnvelope(
            aad: aad,
            header: header,
            ciphertext: Data(data.dropFirst(10 + headerLength).dropLast(tagLength)),
            tag: Data(data.suffix(tagLength))
        )
    }

    private static func decryptParsed(_ parsed: ParsedEnvelope, derivedKey: SymmetricKey) throws -> DecryptedArchive {
        let unlockedVaultKey: VaultKey
        do {
            unlockedVaultKey = try VaultCrypto.unwrap(
                parsed.header.wrappedKey,
                using: derivedKey,
                minimumRounds: VaultMnemonic.backupKDFRounds,
                aadPrefix: VaultMnemonic.backupAADPrefix
            )
        } catch let cryptoError as VaultCrypto.Failure where cryptoError == .wrongKey {
            throw Failure.wrongMnemonic
        } catch {
            throw Failure.invalidArchive
        }
        defer { unlockedVaultKey.zeroize() }

        let fileKey = try VaultCrypto.deriveSubkey(
            from: unlockedVaultKey,
            salt: parsed.header.fileSalt,
            context: payloadContext
        )
        let box = try AES.GCM.SealedBox(
            nonce: AES.GCM.Nonce(data: parsed.header.nonce),
            ciphertext: parsed.ciphertext,
            tag: parsed.tag
        )

        var paddedCleartext: Data
        do {
            paddedCleartext = try AES.GCM.open(box, using: fileKey, authenticating: parsed.aad)
        } catch {
            throw Failure.invalidArchive
        }
        defer { zeroizeData(&paddedCleartext) }

        var cleartext = try VaultCrypto.unpadPayload(paddedCleartext)
        defer { zeroizeData(&cleartext) }
        let payload = try VaultCrypto.decoder.decode(Payload.self, from: cleartext)
        guard payload.schema == 1 else { throw Failure.unsupportedFormat }
        return DecryptedArchive(exportedAt: payload.exportedAt, cards: payload.cards)
    }

    /// Reads a user-selected `.udpt` archive off the main thread with an explicit size ceiling (`maxArchiveSize`).
    static func readArchiveFile(at url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize, size > maxArchiveSize {
                throw Failure.archiveTooLarge
            }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= maxArchiveSize else {
                throw Failure.archiveTooLarge
            }
            return Data(data)
        }.value
    }

    /// Writes sensitive exported bytes with `0o600` permissions and `fsync`.
    /// Note: macOS App Sandbox grants access only to the user-selected `NSSavePanel` URL (not sibling temp files),
    /// so this overwrites the target descriptor directly rather than staging a sibling file + rename.
    static func writeAtomically(_ data: Data, to destinationURL: URL) throws {
        let fd = Darwin.open(destinationURL.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { Darwin.close(fd) }
        _ = Darwin.fchmod(fd, 0o600)

        try data.withUnsafeBytes { raw in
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
        guard Darwin.fsync(fd) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func defaultFilename(for date: Date = .now) -> String {
        let comps = PhoneExpiry.calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "Underpleat-Backup-%04d-%02d-%02d.%@",
            comps.year ?? 1970,
            comps.month ?? 1,
            comps.day ?? 1,
            fileExtension
        )
    }
}
