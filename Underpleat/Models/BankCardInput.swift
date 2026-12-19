import Foundation

/// Local hints for the six network logos shipped with the app. No issuer or funding-type lookup.
enum BankCardNetwork: String {
    case visa, mastercard, amex, jcb, discover, unionpay

    static func match(_ number: String) -> Self? {
        guard let digits = BankCardInput.number.digits(in: number) else { return nil }
        if digits.hasPrefix("4") { return .visa }
        if digits.hasPrefix("34") || digits.hasPrefix("37") { return .amex }
        if digits.hasPrefix("62") { return .unionpay }
        if digits.hasPrefix("65") { return .discover }
        if digits.count >= 2, let pair = Int(digits.prefix(2)), (51...55).contains(pair) { return .mastercard }
        if digits.count >= 3, let triple = Int(digits.prefix(3)), (644...649).contains(triple) { return .discover }
        guard digits.count >= 4, let prefix = Int(digits.prefix(4)) else { return nil }
        switch prefix {
        case 2221...2720: return .mastercard
        case 1800, 2131, 3528...3589: return .jcb
        case 6011: return .discover
        case 8100...8171: return .unionpay
        default: return nil
        }
    }
}

enum BankCardInput {
    case number, expiry

    /// Accept decimal digits (including full-width input) and common paste separators.
    /// Leave unrecognized legacy values intact instead of extracting unrelated numbers.
    func digits(in value: String) -> String? {
        var result = ""
        for character in value {
            if let digit = character.wholeNumberValue, character.unicodeScalars.first?.properties.numericType == .decimal {
                result.append(String(digit))
            } else if !character.isWhitespace && !"-‐‑–－".contains(character) && !(self == .expiry && character == "/") {
                return nil
            }
        }
        return result
    }

    func display(_ value: String) -> String {
        guard let digits = digits(in: value) else { return value }
        switch self {
        case .number:
            let amex = BankCardNetwork.match(digits) == .amex
            var result = ""
            for (index, digit) in digits.enumerated() {
                if amex ? (index == 4 || index == 10) : (index > 0 && index.isMultiple(of: 4)) {
                    result.append(" ")
                }
                result.append(digit)
            }
            return result
        case .expiry:
            // An old or pasted MM/YYYY becomes MM/YY. Leave unrelated date formats alone.
            guard digits.count <= 6 else { return value }
            if let separator = value.firstIndex(where: { $0 == "/" || $0 == "-" }),
               value[..<separator].filter(\.isNumber).count != 2 { return value }
            guard digits.count >= 2 else { return digits }
            let year = digits.count == 6 ? digits.suffix(2) : digits.dropFirst(2)
            return digits.prefix(2) + "/" + year
        }
    }

    static func isValidExpiry(_ value: String) -> Bool {
        guard !value.isEmpty else { return true }
        guard value.count == 5, value.dropFirst(2).first == "/",
              let digits = expiry.digits(in: value), digits.count == 4,
              let month = Int(digits.prefix(2)) else { return false }
        return (1...12).contains(month)
    }

    /// AppKit selections are UTF-16 offsets. Keep the insertion point next to the same
    /// digit when a paste, mid-string correction or network change moves separators.
    func caret(in formatted: String, after prefix: String) -> Int {
        let count = prefix.filter(\.isNumber).count
        if count == 0 { return 0 }
        var seen = 0
        for (offset, character) in formatted.enumerated() {
            if character.isNumber {
                if seen == count { return offset }
                seen += 1
            }
        }
        return formatted.utf16.count
    }
}
