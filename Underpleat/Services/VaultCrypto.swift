import CommonCrypto
import CryptoKit
import Darwin
import Foundation

func zeroizeData(_ data: inout Data) {
    let count = data.count
    guard count > 0 else { return }
    data.withUnsafeMutableBytes { raw in
        guard let base = raw.baseAddress else { return }
        _ = memset_s(base, count, 0, count)
    }
}

final class VaultKey: Codable {
    enum CodingKeys: String, CodingKey {
        case id, bytes, createdAt
    }

    let id: UUID
    let createdAt: Date
    private var buffer: UnsafeMutableRawBufferPointer
    private var isLockedInRAM = false
    private(set) var isZeroized = false

    var byteCount: Int { isZeroized ? 0 : buffer.count }

    init() {
        id = UUID()
        createdAt = .now
        let allocated = UnsafeMutableRawBufferPointer.allocate(byteCount: 32, alignment: MemoryLayout<UInt8>.alignment)
        SymmetricKey(size: .bits256).withUnsafeBytes { raw in
            allocated.copyMemory(from: raw)
        }
        buffer = allocated
        lockInRAM()
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        var decoded = try container.decode(Data.self, forKey: .bytes)
        defer { zeroizeData(&decoded) }

        let allocated = UnsafeMutableRawBufferPointer.allocate(byteCount: decoded.count, alignment: MemoryLayout<UInt8>.alignment)
        decoded.withUnsafeBytes { raw in
            if !raw.isEmpty { allocated.copyMemory(from: raw) }
        }
        buffer = allocated
        lockInRAM()
    }

    func encode(to encoder: Encoder) throws {
        guard !isZeroized, let base = buffer.baseAddress else {
            throw VaultCrypto.Failure.wrongKey
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        var raw = Data(bytes: base, count: buffer.count)
        defer { zeroizeData(&raw) }
        try container.encode(raw, forKey: .bytes)
        try container.encode(createdAt, forKey: .createdAt)
    }

    func withSymmetricKey<T>(_ body: (SymmetricKey) throws -> T) throws -> T {
        guard !isZeroized, buffer.count == 32 else { throw VaultCrypto.Failure.wrongKey }
        return try body(SymmetricKey(data: UnsafeRawBufferPointer(buffer)))
    }

    func zeroize() {
        guard !isZeroized else { return }
        if let base = buffer.baseAddress, buffer.count > 0 {
            _ = memset_s(base, buffer.count, 0, buffer.count)
            if isLockedInRAM {
                _ = Darwin.munlock(base, buffer.count)
                isLockedInRAM = false
            }
        }
        isZeroized = true
    }

    private func lockInRAM() {
        guard let base = buffer.baseAddress, buffer.count > 0 else { return }
        isLockedInRAM = (Darwin.mlock(base, buffer.count) == 0)
    }

    deinit {
        zeroize()
        buffer.deallocate()
    }
}

enum VaultCrypto {
    enum Failure: Error {
        case invalidFile
        case unsupportedFormat
        case wrongKey
    }

    private struct HeaderV1: Codable {
        let schema: Int
        let cipher: String
        let keyId: UUID
        let createdAt: Date
        let nonce: Data
    }

    private struct PayloadV1: Codable {
        let schema: Int
        let cards: [Card]
    }

    private struct HeaderV2: Codable {
        let schema: Int
        let cipher: String
        let fileSalt: Data
        let nonce: Data
    }

    private struct PayloadV2: Codable {
        let schema: Int
        let keyId: UUID
        let sealedAt: Date
        let cards: [Card]
    }

    static let magicBytes = Data([0x50, 0x57, 0x43, 0x46]) // "PWCF"
    private static let prefixV1 = Data([0x50, 0x57, 0x43, 0x46, 1, 0])
    private static let prefixV2 = Data([0x50, 0x57, 0x43, 0x46, 2, 0])
    private static let cipherV1 = "AES-256-GCM"
    private static let cipherV2 = "AES-256-GCM-HKDF-SHA256"
    private static let v2PayloadContext = Data("PWCF-v2-payload".utf8)
    private static let maxHeader = 4096
    private static let tagLength = 16
    static let payloadBlockSize = 4096

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: - 4 KB Block Padding & HKDF Subkey Derivation

    static func padPayload(_ raw: Data, blockSize: Int = payloadBlockSize) -> Data {
        let framedCount = 4 + raw.count
        let aligned = max(blockSize, ((framedCount + blockSize - 1) / blockSize) * blockSize)
        var padded = Data(count: aligned)
        var lengthLE = UInt32(raw.count).littleEndian
        padded.replaceSubrange(0..<4, with: withUnsafeBytes(of: &lengthLE) { Data($0) })
        if !raw.isEmpty {
            padded.replaceSubrange(4..<framedCount, with: raw)
        }
        return padded
    }

    static func unpadPayload(_ padded: Data, blockSize: Int = payloadBlockSize) throws -> Data {
        guard padded.count >= blockSize, padded.count % blockSize == 0 else {
            throw Failure.invalidFile
        }
        let length = padded.prefix(4).enumerated().reduce(0) {
            $0 | (Int($1.element) << ($1.offset * 8))
        }
        guard length >= 0, length <= padded.count - 4 else {
            throw Failure.invalidFile
        }
        let payloadEnd = 4 + length
        guard padded.dropFirst(payloadEnd).allSatisfy({ $0 == 0 }) else {
            throw Failure.invalidFile
        }
        return Data(padded.dropFirst(4).prefix(length))
    }

    static func deriveSubkey(from masterKey: VaultKey, salt: Data, context: Data) throws -> SymmetricKey {
        guard salt.count == 32 else { throw Failure.invalidFile }
        return try masterKey.withSymmetricKey { symmetricKey in
            HKDF<SHA256>.deriveKey(
                inputKeyMaterial: symmetricKey,
                salt: salt,
                info: context,
                outputByteCount: 32
            )
        }
    }

    // MARK: - Local Vault Seal / Open (PWCF v2 write, v1 & v2 read)

    static func seal(_ cards: [Card], with key: VaultKey) throws -> Data {
        guard key.byteCount == 32 else { throw Failure.wrongKey }
        let fileSalt = randomSalt()
        let nonce = AES.GCM.Nonce()
        let header = HeaderV2(
            schema: 2,
            cipher: cipherV2,
            fileSalt: fileSalt,
            nonce: nonce.withUnsafeBytes { Data($0) }
        )
        let headerBytes = try encoder.encode(header)
        var length = UInt32(headerBytes.count).littleEndian
        let lengthBytes = withUnsafeBytes(of: &length) { Data($0) }
        let aad = prefixV2 + lengthBytes + headerBytes

        var rawPayload = try encoder.encode(PayloadV2(schema: 2, keyId: key.id, sealedAt: .now, cards: cards))
        defer { zeroizeData(&rawPayload) }
        var paddedPayload = padPayload(rawPayload)
        defer { zeroizeData(&paddedPayload) }

        let fileKey = try deriveSubkey(from: key, salt: fileSalt, context: v2PayloadContext)
        let sealed = try AES.GCM.seal(paddedPayload, using: fileKey, nonce: nonce, authenticating: aad)
        return aad + sealed.ciphertext + sealed.tag
    }

    static func open(_ data: Data, with key: VaultKey) throws -> [Card] {
        guard data.count >= 10 + tagLength, data.prefix(4) == magicBytes else {
            throw Failure.invalidFile
        }
        let headerLength = data.dropFirst(6).prefix(4).enumerated().reduce(0) {
            $0 | (Int($1.element) << ($1.offset * 8))
        }
        guard (1...maxHeader).contains(headerLength), data.count >= 10 + headerLength + tagLength else {
            throw Failure.invalidFile
        }

        let headerBytes = Data(data.dropFirst(10).prefix(headerLength))
        let ciphertext = data.dropFirst(10 + headerLength).dropLast(tagLength)
        let tag = data.suffix(tagLength)

        switch data.prefix(6) {
        case prefixV1:
            return try openV1(headerBytes: headerBytes, ciphertext: ciphertext, tag: tag, with: key)
        case prefixV2:
            let aad = Data(data.prefix(10 + headerLength))
            return try openV2(aad: aad, headerBytes: headerBytes, ciphertext: ciphertext, tag: tag, with: key)
        default:
            throw Failure.unsupportedFormat
        }
    }

    private static func openV1(
        headerBytes: Data,
        ciphertext: Data.SubSequence,
        tag: Data.SubSequence,
        with key: VaultKey
    ) throws -> [Card] {
        let header = try decoder.decode(HeaderV1.self, from: headerBytes)
        guard header.schema == 1, header.cipher == cipherV1 else { throw Failure.unsupportedFormat }
        guard key.byteCount == 32, key.id == header.keyId else { throw Failure.wrongKey }
        guard header.nonce.count == 12 else { throw Failure.invalidFile }

        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: header.nonce), ciphertext: ciphertext, tag: tag)
        var cleartext = try key.withSymmetricKey { symmetricKey in
            try AES.GCM.open(box, using: symmetricKey, authenticating: prefixV1 + headerBytes)
        }
        defer { zeroizeData(&cleartext) }
        let vault = try decoder.decode(PayloadV1.self, from: cleartext)
        guard vault.schema == 1 else { throw Failure.unsupportedFormat }
        return vault.cards
    }

    private static func openV2(
        aad: Data,
        headerBytes: Data,
        ciphertext: Data.SubSequence,
        tag: Data.SubSequence,
        with key: VaultKey
    ) throws -> [Card] {
        let header = try decoder.decode(HeaderV2.self, from: headerBytes)
        guard header.schema == 2, header.cipher == cipherV2 else { throw Failure.unsupportedFormat }
        guard header.fileSalt.count == 32, header.nonce.count == 12 else { throw Failure.invalidFile }
        guard key.byteCount == 32 else { throw Failure.wrongKey }

        let fileKey = try deriveSubkey(from: key, salt: header.fileSalt, context: v2PayloadContext)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: header.nonce), ciphertext: ciphertext, tag: tag)
        var paddedCleartext = try AES.GCM.open(box, using: fileKey, authenticating: aad)
        defer { zeroizeData(&paddedCleartext) }

        var cleartext = try unpadPayload(paddedCleartext)
        defer { zeroizeData(&cleartext) }
        let vault = try decoder.decode(PayloadV2.self, from: cleartext)
        guard vault.schema == 2 else { throw Failure.unsupportedFormat }
        guard vault.keyId == key.id else { throw Failure.wrongKey }
        return vault.cards
    }

    // MARK: - Key Wrapping (PBKDF2-HMAC-SHA256 + AES-256-GCM)

    struct WrappedVaultKey: Codable, Equatable, Sendable {
        let version: Int
        let rounds: UInt32
        let salt: Data
        let nonce: Data
        let ciphertext: Data
        let tag: Data
    }

    static let defaultPasscodeRounds: UInt32 = 600_000
    static let defaultWrapAADPrefix = Data("PWCK-v1".utf8)

    static func randomSalt() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func deriveKey(
        from password: String,
        salt: Data,
        rounds: UInt32,
        minimumRounds: UInt32 = 10_000
    ) throws -> SymmetricKey {
        var passwordBytes = Data(password.utf8)
        defer { zeroizeData(&passwordBytes) }
        return try deriveKey(fromUTF8Bytes: passwordBytes, salt: salt, rounds: rounds, minimumRounds: minimumRounds)
    }

    /// Derives a 256-bit key directly from raw UTF-8 secret bytes so callers can zeroize buffers without touching Swift String storage.
    static func deriveKey(
        fromUTF8Bytes secretBytes: Data,
        salt: Data,
        rounds: UInt32,
        minimumRounds: UInt32 = 10_000
    ) throws -> SymmetricKey {
        guard !secretBytes.isEmpty, salt.count == 32, rounds >= minimumRounds else {
            throw Failure.wrongKey
        }

        var derived = Data(count: 32)
        defer { zeroizeData(&derived) }

        let status: Int32 = secretBytes.withUnsafeBytes { passRaw in
            salt.withUnsafeBytes { saltRaw in
                derived.withUnsafeMutableBytes { outRaw in
                    guard let passPtr = passRaw.bindMemory(to: Int8.self).baseAddress,
                          let saltPtr = saltRaw.bindMemory(to: UInt8.self).baseAddress,
                          let outPtr = outRaw.bindMemory(to: UInt8.self).baseAddress else {
                        return Int32(kCCParamError)
                    }
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr,
                        secretBytes.count,
                        saltPtr,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        rounds,
                        outPtr,
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.wrongKey }
        return SymmetricKey(data: derived)
    }

    static func wrap(
        _ key: VaultKey,
        using derivedKey: SymmetricKey,
        salt: Data,
        rounds: UInt32,
        aadPrefix: Data = defaultWrapAADPrefix
    ) throws -> WrappedVaultKey {
        guard key.byteCount == 32, salt.count == 32 else { throw Failure.wrongKey }
        var raw = try JSONEncoder().encode(key)
        defer { zeroizeData(&raw) }

        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(raw, using: derivedKey, nonce: nonce, authenticating: aadPrefix + salt)
        return WrappedVaultKey(
            version: 1,
            rounds: rounds,
            salt: salt,
            nonce: nonce.withUnsafeBytes { Data($0) },
            ciphertext: sealed.ciphertext,
            tag: sealed.tag
        )
    }

    static func wrap(
        _ key: VaultKey,
        with password: String,
        rounds: UInt32 = defaultPasscodeRounds,
        aadPrefix: Data = defaultWrapAADPrefix
    ) throws -> WrappedVaultKey {
        let salt = randomSalt()
        let derivedKey = try deriveKey(from: password, salt: salt, rounds: rounds)
        return try wrap(key, using: derivedKey, salt: salt, rounds: rounds, aadPrefix: aadPrefix)
    }

    static func unwrap(
        _ wrapped: WrappedVaultKey,
        using derivedKey: SymmetricKey,
        minimumRounds: UInt32 = 10_000,
        aadPrefix: Data = defaultWrapAADPrefix
    ) throws -> VaultKey {
        guard wrapped.version == 1,
              wrapped.rounds >= minimumRounds,
              wrapped.salt.count == 32,
              wrapped.nonce.count == 12,
              wrapped.tag.count == 16 else {
            throw Failure.invalidFile
        }
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: wrapped.nonce),
                ciphertext: wrapped.ciphertext,
                tag: wrapped.tag
            )
            var cleartext = try AES.GCM.open(box, using: derivedKey, authenticating: aadPrefix + wrapped.salt)
            defer { zeroizeData(&cleartext) }
            return try JSONDecoder().decode(VaultKey.self, from: cleartext)
        } catch {
            throw Failure.wrongKey
        }
    }

    static func unwrap(
        _ wrapped: WrappedVaultKey,
        with password: String,
        minimumRounds: UInt32 = 10_000,
        aadPrefix: Data = defaultWrapAADPrefix
    ) throws -> VaultKey {
        let derivedKey = try deriveKey(from: password, salt: wrapped.salt, rounds: wrapped.rounds, minimumRounds: minimumRounds)
        return try unwrap(wrapped, using: derivedKey, minimumRounds: minimumRounds, aadPrefix: aadPrefix)
    }
}
