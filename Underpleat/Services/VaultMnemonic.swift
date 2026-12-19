import CryptoKit
import Foundation
import Security

/// 10-word BIP-39 English mnemonic generator, validator, and key wrapper (zero Chinese characters).
enum VaultMnemonic {
    enum Error: Swift.Error, Equatable {
        case wordlistUnavailable
        case entropyFailure
        case containsNonASCII
        case wrongWordCount(Int)
        case unknownWord(position: Int, word: String)
        case checksumMismatch

        var message: String {
            switch self {
            case .wordlistUnavailable, .entropyFailure:
                return L10n.text("mnemonic.unable_to_initialize_recovery_word")
            case .containsNonASCII:
                return L10n.text("mnemonic.only_english_bip_39_words")
            case .wrongWordCount(let actual):
                return L10n.format("mnemonic.expected_english_words_got", VaultMnemonic.wordCount, actual)
            case .unknownWord(let position, let word):
                return L10n.format("mnemonic.word_is_not_a_valid", position, word)
            case .checksumMismatch:
                return L10n.text("mnemonic.mnemonic_checksum_failed_check_spelling")
            }
        }
    }

    static let wordCount = 10
    static let entropyByteCount = 13 // 104-bit entropy + 6-bit SHA-256 checksum = 110 bits = 10 * 11-bit words
    private static let checksumMask: UInt8 = 0xFC
    static let displaySeparator = "-"
    static let backupKDFRounds: UInt32 = 600_000
    static let backupAADPrefix = Data("UDPT-KEK-v1".utf8)

    private static let dictionary: (words: [String], indexByWord: [String: Int]) = {
        guard let url = Bundle.main.url(forResource: "BIP39English", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ([], [:])
        }
        let loaded = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard loaded.count == 2048,
              loaded.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.lowercaseLetters.contains($0) } }) else {
            return ([], [:])
        }
        var lookup: [String: Int] = [:]
        lookup.reserveCapacity(2048)
        for (idx, word) in loaded.enumerated() {
            lookup[word] = idx
        }
        guard lookup.count == 2048 else { return ([], [:]) }
        return (loaded, lookup)
    }()

    static var wordlist: [String] { dictionary.words }

    static func generateWords() throws -> [String] {
        let words = dictionary.words
        guard words.count == 2048 else { throw Error.wordlistUnavailable }

        var entropy = Data(count: entropyByteCount)
        defer { zeroizeData(&entropy) }
        let status = entropy.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, entropyByteCount, base)
        }
        guard status == errSecSuccess else { throw Error.entropyFailure }

        var digestBytes = Data(SHA256.hash(data: entropy))
        defer { zeroizeData(&digestBytes) }
        guard let digestFirst = digestBytes.first else { throw Error.entropyFailure }
        let checksumByte = digestFirst & checksumMask

        var combined = Data()
        combined.reserveCapacity(entropyByteCount + 1)
        combined.append(entropy)
        combined.append(checksumByte)
        defer { zeroizeData(&combined) }

        var result: [String] = []
        result.reserveCapacity(wordCount)
        for wordIdx in 0..<wordCount {
            let indexValue = read11BitIndex(from: combined, atWordPosition: wordIdx)
            result.append(words[indexValue])
        }
        return result
    }

    static func formattedPhrase(_ words: [String]) -> String {
        words.joined(separator: displaySeparator)
    }

    static func parseTokens(_ raw: String) throws -> [String] {
        guard raw.unicodeScalars.allSatisfy(\.isASCII) else {
            throw Error.containsNonASCII
        }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;-"))
        return raw
            .components(separatedBy: separators)
            .compactMap { token -> String? in
                let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                // Strip optional leading list prefixes like "01." or "1)" when pasting from a recovery card.
                let stripped = stripLeadingListPrefix(trimmed).lowercased()
                return stripped.isEmpty ? nil : stripped
            }
    }

    private static func stripLeadingListPrefix(_ token: String) -> String {
        let bytes = Array(token.utf8)
        var digits = 0
        while digits < bytes.count, digits < 2, bytes[digits] >= 48, bytes[digits] <= 57 {
            digits += 1
        }
        if digits > 0, digits < bytes.count {
            let punct = bytes[digits]
            if punct == 46 || punct == 41 || punct == 58 { // '.', ')', ':'
                let tail = bytes[(digits + 1)...]
                return String(bytes: tail, encoding: .ascii) ?? token
            }
        }
        return token
    }

    @discardableResult
    static func validate(_ rawWords: [String]) throws -> [String] {
        guard dictionary.words.count == 2048 else { throw Error.wordlistUnavailable }
        var canonical: [String] = []
        canonical.reserveCapacity(rawWords.count)

        for entry in rawWords {
            guard entry.unicodeScalars.allSatisfy(\.isASCII) else {
                throw Error.containsNonASCII
            }
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmed.isEmpty {
                canonical.append(trimmed)
            }
        }

        guard canonical.count == wordCount else {
            throw Error.wrongWordCount(canonical.count)
        }

        var indices: [Int] = []
        indices.reserveCapacity(wordCount)
        for (idx, word) in canonical.enumerated() {
            guard let dictIndex = dictionary.indexByWord[word] else {
                throw Error.unknownWord(position: idx + 1, word: word)
            }
            indices.append(dictIndex)
        }

        var reconstructed = Data(count: entropyByteCount + 1)
        defer { zeroizeData(&reconstructed) }
        for (wordPos, dictIndex) in indices.enumerated() {
            write11BitIndex(dictIndex, into: &reconstructed, atWordPosition: wordPos)
        }

        var expectedDigest = Data(SHA256.hash(data: reconstructed.prefix(entropyByteCount)))
        defer { zeroizeData(&expectedDigest) }
        let expectedChecksum = expectedDigest.first.map { $0 & checksumMask }
        guard let actualChecksum = reconstructed.last, (actualChecksum & checksumMask) == expectedChecksum else {
            throw Error.checksumMismatch
        }
        return canonical
    }

    static func deriveBackupKey(
        words: [String],
        salt: Data,
        rounds: UInt32 = backupKDFRounds
    ) throws -> SymmetricKey {
        let canonical = try validate(words)
        let totalBytes = canonical.reduce(0) { $0 + $1.utf8.count } + max(0, canonical.count - 1)
        var phraseBytes = Data()
        phraseBytes.reserveCapacity(totalBytes)
        for (idx, word) in canonical.enumerated() {
            if idx > 0 { phraseBytes.append(0x20) }
            phraseBytes.append(contentsOf: word.utf8)
        }
        defer { zeroizeData(&phraseBytes) }
        return try VaultCrypto.deriveKey(
            fromUTF8Bytes: phraseBytes,
            salt: salt,
            rounds: rounds,
            minimumRounds: backupKDFRounds
        )
    }

    static func wrapVaultKey(_ key: VaultKey, words: [String]) throws -> VaultCrypto.WrappedVaultKey {
        let salt = VaultCrypto.randomSalt()
        let derivedKey = try deriveBackupKey(words: words, salt: salt, rounds: backupKDFRounds)
        return try VaultCrypto.wrap(
            key,
            using: derivedKey,
            salt: salt,
            rounds: backupKDFRounds,
            aadPrefix: backupAADPrefix
        )
    }

    static func unwrapVaultKey(_ wrapped: VaultCrypto.WrappedVaultKey, words: [String]) throws -> VaultKey {
        guard wrapped.version == 1,
              wrapped.rounds >= backupKDFRounds,
              wrapped.salt.count == 32,
              wrapped.nonce.count == 12,
              wrapped.tag.count == 16 else {
            throw VaultCrypto.Failure.invalidFile
        }
        let derivedKey = try deriveBackupKey(words: words, salt: wrapped.salt, rounds: wrapped.rounds)
        return try VaultCrypto.unwrap(
            wrapped,
            using: derivedKey,
            minimumRounds: backupKDFRounds,
            aadPrefix: backupAADPrefix
        )
    }

    static func pickQuizIndices(count: Int = 3) -> [Int] {
        var pool = Array(0..<wordCount)
        var chosen: [Int] = []
        chosen.reserveCapacity(min(count, wordCount))
        for _ in 0..<min(count, wordCount) {
            let pick = Int.random(in: 0..<pool.count)
            chosen.append(pool.remove(at: pick))
        }
        return chosen.sorted()
    }

    static func formatRecoveryCard(words: [String], createdAt: Date = .now) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        let lines: [String] = [
            L10n.format("mnemonic.recovery_card.header", wordCount),
            L10n.format("mnemonic.recovery_card.created", formatter.string(from: createdAt)),
            "------------------------------------------------------------",
            L10n.format("mnemonic.recovery_card.warning", wordCount),
            "------------------------------------------------------------",
            "",
            formattedPhrase(words),
            ""
        ]
        return lines.joined(separator: "\n")
    }

    // MARK: - 11-bit Packing Helpers

    private static func read11BitIndex(from data: Data, atWordPosition pos: Int) -> Int {
        let startBit = pos * 11
        var value = 0
        for bitOffset in 0..<11 {
            let bitIndex = startBit + bitOffset
            let byteIndex = bitIndex >> 3
            let shift = 7 - (bitIndex & 7)
            let bit = Int((data[byteIndex] >> shift) & 1)
            value = (value << 1) | bit
        }
        return value
    }

    private static func write11BitIndex(_ indexValue: Int, into data: inout Data, atWordPosition pos: Int) {
        let startBit = pos * 11
        for bitOffset in 0..<11 {
            let bitIndex = startBit + bitOffset
            let byteIndex = bitIndex >> 3
            let shift = 7 - (bitIndex & 7)
            let bit = UInt8((indexValue >> (10 - bitOffset)) & 1)
            if bit == 1 {
                data[byteIndex] |= (1 << shift)
            }
        }
    }
}
