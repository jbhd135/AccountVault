import Foundation
import CryptoKit
import CommonCrypto
import Security

enum VaultCryptoError: LocalizedError {
    case randomFailure
    case keyDerivationFailed
    case encryptionFailed
    case decryptionFailed
    case invalidBackupFormat

    var errorDescription: String? {
        switch self {
        case .randomFailure: return "生成随机盐值失败"
        case .keyDerivationFailed: return "密钥派生失败"
        case .encryptionFailed: return "数据加密失败"
        case .decryptionFailed: return "解密失败，请检查密码是否正确"
        case .invalidBackupFormat: return "无法识别的备份文件格式"
        }
    }
}

enum VaultKeyDerivation {
    static let defaultIterations = 120_000
    static let keyLength = 32
    static let saltLength = 16

    static func generateSalt(length: Int = saltLength) throws -> Data {
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes { buf -> OSStatus in
            guard let base = buf.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, length, base)
        }
        guard status == errSecSuccess else {
            throw VaultCryptoError.randomFailure
        }
        return data
    }

    static func deriveKey(password: String, salt: Data, iterations: Int = defaultIterations) throws -> SymmetricKey {
        guard !salt.isEmpty else { throw VaultCryptoError.keyDerivationFailed }
        var derived = Data(count: keyLength)
        let passwordByteCount = password.utf8.count

        let status: Int32 = derived.withUnsafeMutableBytes { derivedBuf in
            guard let derivedPtr = derivedBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return Int32(kCCParamError)
            }
            return salt.withUnsafeBytes { saltBuf in
                guard let saltPtr = saltBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return Int32(kCCParamError)
                }
                return password.withCString { pwdPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwdPtr,
                        passwordByteCount,
                        saltPtr,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(max(10_000, iterations)),
                        derivedPtr,
                        keyLength
                    )
                }
            }
        }

        guard status == Int32(kCCSuccess) else {
            throw VaultCryptoError.keyDerivationFailed
        }
        return SymmetricKey(data: derived)
    }

    static func encryptDatabase(_ database: VaultDatabase, using key: SymmetricKey) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(database)
        guard let sealed = try? AES.GCM.seal(plaintext, using: key),
              let combined = sealed.combined else {
            throw VaultCryptoError.encryptionFailed
        }
        return combined
    }

    static func decryptDatabase(from combinedCiphertext: Data, using key: SymmetricKey) throws -> VaultDatabase {
        guard let box = try? AES.GCM.SealedBox(combined: combinedCiphertext),
              let plaintext = try? AES.GCM.open(box, using: key) else {
            throw VaultCryptoError.decryptionFailed
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(VaultDatabase.self, from: plaintext)
    }
}

struct VaultCryptoEnvelope: Codable {
    var format: String = "accountvault-e2ee-v1"
    var iterations: Int = VaultKeyDerivation.defaultIterations
    var saltBase64: String
    var ciphertextBase64: String
    var exportedAt: Date = Date()
}

struct PlainVaultBackup: Codable {
    var format: String = "accountvault-plain-v1"
    var exportedAt: Date = Date()
    var database: VaultDatabase
}

enum BackupInspection {
    case encrypted(VaultCryptoEnvelope)
    case plain(VaultDatabase)
    case invalid
}

enum VaultBackupCodec {
    static func exportBackup(database: VaultDatabase, password: String?) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let cleanPassword = password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleanPassword.isEmpty {
            let wrapper = PlainVaultBackup(exportedAt: Date(), database: database)
            return try encoder.encode(wrapper)
        } else {
            let salt = try VaultKeyDerivation.generateSalt()
            let key = try VaultKeyDerivation.deriveKey(password: cleanPassword, salt: salt)
            let cipher = try VaultKeyDerivation.encryptDatabase(database, using: key)
            let envelope = VaultCryptoEnvelope(
                iterations: VaultKeyDerivation.defaultIterations,
                saltBase64: salt.base64EncodedString(),
                ciphertextBase64: cipher.base64EncodedString(),
                exportedAt: Date()
            )
            return try encoder.encode(envelope)
        }
    }

    static func inspect(data: Data) -> BackupInspection {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let env = try? decoder.decode(VaultCryptoEnvelope.self, from: data),
           env.format.hasPrefix("accountvault-e2ee") {
            return .encrypted(env)
        }
        if let plain = try? decoder.decode(PlainVaultBackup.self, from: data),
           plain.format.hasPrefix("accountvault-plain") {
            return .plain(plain.database)
        }
        if let rawDB = try? decoder.decode(VaultDatabase.self, from: data),
           (!rawDB.records.isEmpty || !rawDB.familyGroups.isEmpty || rawDB.version >= 1) {
            return .plain(rawDB)
        }
        return .invalid
    }

    static func decrypt(envelope: VaultCryptoEnvelope, password: String) throws -> VaultDatabase {
        guard let salt = Data(base64Encoded: envelope.saltBase64),
              let cipher = Data(base64Encoded: envelope.ciphertextBase64) else {
            throw VaultCryptoError.invalidBackupFormat
        }
        let key = try VaultKeyDerivation.deriveKey(password: password, salt: salt, iterations: envelope.iterations)
        return try VaultKeyDerivation.decryptDatabase(from: cipher, using: key)
    }
}

enum VaultMergeEngine {
    private static let tombstoneRetention: TimeInterval = 90 * 24 * 3600

    /// Deterministic multi-device merge using per-item `updatedAt` timestamps and deletion tombstones.
    /// Always preserves the local device's `settings` so local bookmarks and Face ID preferences stay intact.
    static func merge(local: VaultDatabase, remote: VaultDatabase, now: Date = Date()) -> VaultDatabase {
        let cutoff = now.addingTimeInterval(-tombstoneRetention)

        var mergedDeletedRecords: [String: Date] = [:]
        for (k, d) in local.deletedRecordIDs where d >= cutoff {
            mergedDeletedRecords[k] = d
        }
        for (k, d) in remote.deletedRecordIDs where d >= cutoff {
            if let existing = mergedDeletedRecords[k] {
                mergedDeletedRecords[k] = max(existing, d)
            } else {
                mergedDeletedRecords[k] = d
            }
        }

        var mergedDeletedGroups: [String: Date] = [:]
        for (k, d) in local.deletedFamilyGroupIDs where d >= cutoff {
            mergedDeletedGroups[k] = d
        }
        for (k, d) in remote.deletedFamilyGroupIDs where d >= cutoff {
            if let existing = mergedDeletedGroups[k] {
                mergedDeletedGroups[k] = max(existing, d)
            } else {
                mergedDeletedGroups[k] = d
            }
        }

        var recordMap: [UUID: AccountRecord] = [:]
        for r in remote.records {
            let clean = r.sanitized
            if let del = mergedDeletedRecords[clean.id.uuidString], del >= clean.updatedAt {
                continue
            }
            recordMap[clean.id] = clean
        }
        for r in local.records {
            let clean = r.sanitized
            if let del = mergedDeletedRecords[clean.id.uuidString], del >= clean.updatedAt {
                continue
            }
            if let existing = recordMap[clean.id] {
                recordMap[clean.id] = clean.updatedAt >= existing.updatedAt ? clean : existing
            } else {
                recordMap[clean.id] = clean
            }
        }

        var groupMap: [UUID: FamilyGroup] = [:]
        for g in remote.familyGroups {
            if let del = mergedDeletedGroups[g.id.uuidString], del >= g.updatedAt {
                continue
            }
            groupMap[g.id] = g
        }
        for g in local.familyGroups {
            if let del = mergedDeletedGroups[g.id.uuidString], del >= g.updatedAt {
                continue
            }
            if let existing = groupMap[g.id] {
                groupMap[g.id] = g.updatedAt >= existing.updatedAt ? g : existing
            } else {
                groupMap[g.id] = g
            }
        }

        let sortedRecords = recordMap.values.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned && !b.pinned }
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return a.id.uuidString < b.id.uuidString
        }

        let sortedGroups = groupMap.values.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned && !b.pinned }
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return a.id.uuidString < b.id.uuidString
        }

        var dismissals = local.reminderDismissals
        for (k, d) in remote.reminderDismissals where (dismissals[k]?.at ?? .distantPast) < d.at {
            dismissals[k] = d
        }
        // 一年前的操作对应的到期日早已过去，不再保留
        dismissals = dismissals.filter { $0.value.at >= now.addingTimeInterval(-365 * 24 * 3600) }

        return VaultDatabase(
            version: 2,
            records: sortedRecords,
            familyGroups: sortedGroups,
            settings: local.settings,
            deletedRecordIDs: mergedDeletedRecords,
            deletedFamilyGroupIDs: mergedDeletedGroups,
            reminderDismissals: dismissals,
            modifiedAt: max(local.modifiedAt, remote.modifiedAt)
        )
    }
}
