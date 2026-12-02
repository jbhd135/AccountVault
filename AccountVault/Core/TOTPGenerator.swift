import Foundation
import CryptoKit

struct TOTPResult {
    let code: String
    let formatted: String
    let remaining: Int
    let period: Int
}

enum TOTPGenerator {
    private static let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func normalizeBase32(_ raw: String) -> String {
        let upper = raw.uppercased()
        return String(upper.filter { ch in
            (ch >= "A" && ch <= "Z") || (ch >= "2" && ch <= "7")
        })
    }

    static func formatGrouped(_ raw: String) -> String {
        let clean = normalizeBase32(raw).lowercased()
        guard !clean.isEmpty else { return "" }
        var groups: [String] = []
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 4, limitedBy: clean.endIndex) ?? clean.endIndex
            groups.append(String(clean[idx..<next]))
            idx = next
        }
        return groups.joined(separator: " ")
    }

    static func build2faLiveURL(_ secret: String) -> String {
        let clean = normalizeBase32(secret)
        return clean.isEmpty ? "https://2fa.live/tok/" : "https://2fa.live/tok/\(clean)"
    }

    static func decodeBase32(_ secret: String) -> Data? {
        let clean = normalizeBase32(secret)
        guard clean.count >= 8 else { return nil }

        var lookup: [Character: UInt32] = [:]
        for (i, ch) in base32Alphabet.enumerated() {
            lookup[ch] = UInt32(i)
        }

        var buffer: UInt32 = 0
        var bitsLeft: Int = 0
        var bytes: [UInt8] = []
        bytes.reserveCapacity((clean.count * 5) / 8)

        for ch in clean {
            guard let val = lookup[ch] else { continue }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                let byte = UInt8((buffer >> UInt32(bitsLeft - 8)) & 0xFF)
                bytes.append(byte)
                bitsLeft -= 8
            }
        }
        return bytes.isEmpty ? nil : Data(bytes)
    }

    /// Generates an RFC 6238 6-digit HMAC-SHA1 TOTP code.
    static func generate(secret: String, at date: Date = Date(), period: Int = 30) -> TOTPResult? {
        guard period > 0, let keyData = decodeBase32(secret) else { return nil }

        let epochSeconds = Int64(date.timeIntervalSince1970)
        let counter = UInt64(max(0, epochSeconds / Int64(period)))
        let remaining = period - Int(epochSeconds % Int64(period))

        var bigEndianCounter = counter.bigEndian
        let counterData = Data(bytes: &bigEndianCounter, count: MemoryLayout<UInt64>.size)

        let mac = HMAC<Insecure.SHA1>.authenticationCode(
            for: counterData,
            using: SymmetricKey(data: keyData)
        )
        let hashBytes = Array(mac)
        guard hashBytes.count == 20 else { return nil }

        let offset = Int(hashBytes[19] & 0x0F)
        let binary: UInt32 =
            (UInt32(hashBytes[offset] & 0x7F) << 24) |
            (UInt32(hashBytes[offset + 1]) << 16) |
            (UInt32(hashBytes[offset + 2]) << 8) |
            UInt32(hashBytes[offset + 3])

        let otp = binary % 1_000_000
        let code = String(format: "%06u", otp)
        let formatted = "\(code.prefix(3)) \(code.suffix(3))"
        return TOTPResult(code: code, formatted: formatted, remaining: remaining, period: period)
    }
}
