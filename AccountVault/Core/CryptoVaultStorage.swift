import Foundation
import CryptoKit
import Security

final class CryptoVaultStorage {
    private let keyService = "com.accountvault.ios.masterkey"
    private let keyAccount = "vault-aes256-key"

    private var appSupportDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("AccountVault", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var vaultFileURL: URL {
        appSupportDirectory.appendingPathComponent("vault.enc")
    }

    private var snapshotFileURL: URL {
        appSupportDirectory.appendingPathComponent("vault.snapshot.enc")
    }

    private var fallbackKeyURL: URL {
        appSupportDirectory.appendingPathComponent(".vault_local_key")
    }

    private func loadOrCreateMasterKey() -> SymmetricKey {
        // 1. Try hardware-backed iOS Keychain first
        if let existing = readKeyFromKeychain() {
            return SymmetricKey(data: existing)
        }

        // 2. Try protected local key fallback (for unsigned simulator test hosts where Keychain returns -34018)
        if let localData = try? Data(contentsOf: fallbackKeyURL), localData.count == 32 {
            return SymmetricKey(data: localData)
        }

        // 3. Create new 256-bit key
        let newKey = SymmetricKey(size: .bits256)
        let rawData = newKey.withUnsafeBytes { Data($0) }
        if !saveKeyToKeychain(rawData) {
            try? rawData.write(to: fallbackKeyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackKeyURL.path)
        }
        return newKey
    }

    private func readKeyFromKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return data
    }

    @discardableResult
    private func saveKeyToKeychain(_ data: Data) -> Bool {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    func loadDatabase() -> VaultDatabase {
        let key = loadOrCreateMasterKey()
        if let db = decryptFile(at: vaultFileURL, using: key) {
            return sanitize(db)
        }
        if let backup = decryptFile(at: snapshotFileURL, using: key) {
            return sanitize(backup)
        }
        return VaultDatabase()
    }

    func saveDatabase(_ database: VaultDatabase) {
        let cleanDB = sanitize(database)
        let key = loadOrCreateMasterKey()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let plaintext = try? encoder.encode(cleanDB),
              let sealed = try? AES.GCM.seal(plaintext, using: key),
              let combined = sealed.combined else {
            return
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: vaultFileURL.path) {
            try? fm.removeItem(at: snapshotFileURL)
            try? fm.copyItem(at: vaultFileURL, to: snapshotFileURL)
        }
        try? combined.write(to: vaultFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func decryptFile(at url: URL, using key: SymmetricKey) -> VaultDatabase? {
        guard let cipherData = try? Data(contentsOf: url),
              let box = try? AES.GCM.SealedBox(combined: cipherData),
              let plaintext = try? AES.GCM.open(box, using: key) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(VaultDatabase.self, from: plaintext)
    }

    private func sanitize(_ db: VaultDatabase) -> VaultDatabase {
        var copy = db
        copy.records = copy.records.map { $0.sanitized }
        return copy
    }
}
