import Foundation
import CryptoKit
import Security

struct SupabaseConfig: Codable, Equatable {
    var url: String
    var anonKey: String

    var normalizedURL: String {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    var normalizedAnonKey: String {
        anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isValid: Bool {
        let u = normalizedURL
        let k = normalizedAnonKey
        guard !u.isEmpty, !k.isEmpty else { return false }
        guard let parsed = URL(string: u),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              parsed.host != nil else {
            return false
        }
        return true
    }

    static var bundledDefault: SupabaseConfig? {
        let u = (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let k = (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cfg = SupabaseConfig(url: u, anonKey: k)
        return cfg.isValid ? cfg : nil
    }

    func encodeConfigCode() -> String {
        let clean = SupabaseConfig(url: normalizedURL, anonKey: normalizedAnonKey)
        guard let data = try? JSONEncoder().encode(clean) else { return "" }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "avcfg://\(b64)"
    }

    static func decodeConfigCode(_ raw: String) -> SupabaseConfig? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("avcfg://") else { return nil }
        var body = String(trimmed.dropFirst("avcfg://".count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = body.count % 4
        if rem > 0 {
            body += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: body),
              let decoded = try? JSONDecoder().decode(SupabaseConfig.self, from: data),
              decoded.isValid else {
            return nil
        }
        return SupabaseConfig(url: decoded.normalizedURL, anonKey: decoded.normalizedAnonKey)
    }
}

struct SupabaseSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var userID: String
    var email: String
    var expiresAt: Date

    var isExpiringSoon: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

struct RemoteVaultRow: Codable {
    let userID: String
    let salt: String
    let ciphertext: String
    let updatedAt: String?
    let schemaVersion: Int?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case salt
        case ciphertext
        case updatedAt = "updated_at"
        case schemaVersion = "schema_version"
    }
}

enum SupabaseAuthResult {
    case authenticated(SupabaseSession)
    case emailConfirmationRequired(String)
}

enum SupabaseError: LocalizedError {
    case invalidConfig
    case invalidResponse
    case authFailed(String)
    case sessionExpired
    case tableMissing
    case serverError(Int, String)
    case vaultPasswordMismatch

    var errorDescription: String? {
        switch self {
        case .invalidConfig:
            return "请先配置有效的 Supabase Project URL 和 Anon Key"
        case .invalidResponse:
            return "云端返回数据格式异常"
        case .authFailed(let msg):
            return msg
        case .sessionExpired:
            return "登录已过期，请重新登录"
        case .tableMissing:
            return "云端尚未创建 user_vaults 数据表，请先在 Supabase SQL Editor 运行 supabase/schema.sql"
        case .serverError(let code, let msg):
            return "云端请求失败（HTTP \(code)）：\(msg)"
        case .vaultPasswordMismatch:
            return "云端保险箱解密失败：当前登录密码与当初加密云端数据时不一致"
        }
    }
}

private struct AuthTokenResponse: Decodable {
    let access_token: String?
    let refresh_token: String?
    let expires_in: Int?
    let user: AuthUserPayload?
    let msg: String?
    let error_description: String?
    let message: String?
}

private struct AuthUserPayload: Decodable {
    let id: String
    let email: String?
}

private struct SupabaseErrorBody: Decodable {
    let message: String?
    let msg: String?
    let error_description: String?
    let code: String?
    let hint: String?
}

private struct StoredCloudCredentials: Codable {
    var session: SupabaseSession
    var vaultKeyBase64: String
    var saltBase64: String
}

final class SupabaseCloudService {
    private let keychainService = "com.accountvault.ios.cloud"
    private let credentialsAccount = "supabase-session-and-key"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Local Credential Storage (Keychain + Protected Fallback)

    private var fallbackCredentialsURL: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("AccountVault", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(".cloud_session.bin")
    }

    func loadStoredCredentials() -> (session: SupabaseSession, vaultKey: SymmetricKey, saltBase64: String)? {
        let raw: Data? = readFromKeychain() ?? (try? Data(contentsOf: fallbackCredentialsURL))
        guard let data = raw,
              let creds = try? JSONDecoder().decode(StoredCloudCredentials.self, from: data),
              let keyData = Data(base64Encoded: creds.vaultKeyBase64),
              keyData.count == 32 else {
            return nil
        }
        return (creds.session, SymmetricKey(data: keyData), creds.saltBase64)
    }

    func saveStoredCredentials(session: SupabaseSession, vaultKey: SymmetricKey, saltBase64: String) {
        let keyData = vaultKey.withUnsafeBytes { Data($0) }
        let creds = StoredCloudCredentials(
            session: session,
            vaultKeyBase64: keyData.base64EncodedString(),
            saltBase64: saltBase64
        )
        guard let encoded = try? JSONEncoder().encode(creds) else { return }
        if !writeToKeychain(encoded) {
            try? encoded.write(to: fallbackCredentialsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackCredentialsURL.path)
        } else {
            try? FileManager.default.removeItem(at: fallbackCredentialsURL)
        }
    }

    func clearStoredCredentials() {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: credentialsAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackCredentialsURL)
    }

    private func readFromKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: credentialsAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return data
    }

    private func writeToKeychain(_ data: Data) -> Bool {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: credentialsAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: credentialsAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    // MARK: - Supabase Auth

    func signUp(config: SupabaseConfig, email: String, password: String) async throws -> SupabaseAuthResult {
        guard config.isValid, let url = URL(string: "\(config.normalizedURL)/auth/v1/signup") else {
            throw SupabaseError.invalidConfig
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue(config.normalizedAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ])

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SupabaseError.invalidResponse }

        if !(200...299).contains(http.statusCode) {
            throw mapAuthError(statusCode: http.statusCode, data: data)
        }

        let decoded = try JSONDecoder().decode(AuthTokenResponse.self, from: data)
        if let access = decoded.access_token, !access.isEmpty,
           let refresh = decoded.refresh_token,
           let user = decoded.user {
            let expiresIn = TimeInterval(decoded.expires_in ?? 3600)
            let s = SupabaseSession(
                accessToken: access,
                refreshToken: refresh,
                userID: user.id,
                email: user.email ?? email,
                expiresAt: Date().addingTimeInterval(expiresIn)
            )
            return .authenticated(s)
        }

        return .emailConfirmationRequired(email)
    }

    func signIn(config: SupabaseConfig, email: String, password: String) async throws -> SupabaseSession {
        guard config.isValid, let url = URL(string: "\(config.normalizedURL)/auth/v1/token?grant_type=password") else {
            throw SupabaseError.invalidConfig
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue(config.normalizedAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ])

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SupabaseError.invalidResponse }

        if !(200...299).contains(http.statusCode) {
            throw mapAuthError(statusCode: http.statusCode, data: data)
        }

        let decoded = try JSONDecoder().decode(AuthTokenResponse.self, from: data)
        guard let access = decoded.access_token,
              let refresh = decoded.refresh_token,
              let user = decoded.user else {
            throw SupabaseError.invalidResponse
        }
        let expiresIn = TimeInterval(decoded.expires_in ?? 3600)
        return SupabaseSession(
            accessToken: access,
            refreshToken: refresh,
            userID: user.id,
            email: user.email ?? email,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
    }

    func refreshSession(config: SupabaseConfig, refreshToken: String) async throws -> SupabaseSession {
        guard config.isValid, let url = URL(string: "\(config.normalizedURL)/auth/v1/token?grant_type=refresh_token") else {
            throw SupabaseError.invalidConfig
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue(config.normalizedAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SupabaseError.invalidResponse }

        if http.statusCode == 400 || http.statusCode == 401 {
            throw SupabaseError.sessionExpired
        }
        if !(200...299).contains(http.statusCode) {
            throw mapAuthError(statusCode: http.statusCode, data: data)
        }

        let decoded = try JSONDecoder().decode(AuthTokenResponse.self, from: data)
        guard let access = decoded.access_token,
              let refresh = decoded.refresh_token,
              let user = decoded.user else {
            throw SupabaseError.sessionExpired
        }
        let expiresIn = TimeInterval(decoded.expires_in ?? 3600)
        return SupabaseSession(
            accessToken: access,
            refreshToken: refresh,
            userID: user.id,
            email: user.email ?? "",
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
    }

    func signOut(config: SupabaseConfig, accessToken: String) async {
        guard config.isValid, let url = URL(string: "\(config.normalizedURL)/auth/v1/logout") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue(config.normalizedAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }

    // MARK: - PostgREST Encrypted Vault Sync

    func fetchRemoteVault(config: SupabaseConfig, session authSession: SupabaseSession) async throws -> RemoteVaultRow? {
        guard config.isValid else { throw SupabaseError.invalidConfig }
        var components = URLComponents(string: "\(config.normalizedURL)/rest/v1/user_vaults")
        components?.queryItems = [
            URLQueryItem(name: "user_id", value: "eq.\(authSession.userID)"),
            URLQueryItem(name: "select", value: "user_id,salt,ciphertext,updated_at,schema_version")
        ]
        guard let url = components?.url else { throw SupabaseError.invalidConfig }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue(config.normalizedAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(authSession.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SupabaseError.invalidResponse }

        if http.statusCode == 401 {
            throw SupabaseError.sessionExpired
        }
        if !(200...299).contains(http.statusCode) {
            throw mapPostgRESTError(statusCode: http.statusCode, data: data)
        }

        let rows = try JSONDecoder().decode([RemoteVaultRow].self, from: data)
        return rows.first
    }

    func upsertRemoteVault(
        config: SupabaseConfig,
        session authSession: SupabaseSession,
        saltBase64: String,
        ciphertextBase64: String,
        updatedAt: Date = Date()
    ) async throws {
        guard config.isValid,
              let url = URL(string: "\(config.normalizedURL)/rest/v1/user_vaults?on_conflict=user_id") else {
            throw SupabaseError.invalidConfig
        }

        let iso = ISO8601DateFormatter()
        let payload: [String: Any] = [
            "user_id": authSession.userID,
            "salt": saltBase64,
            "ciphertext": ciphertextBase64,
            "updated_at": iso.string(from: updatedAt),
            "schema_version": 2
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue(config.normalizedAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(authSession.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SupabaseError.invalidResponse }

        if http.statusCode == 401 {
            throw SupabaseError.sessionExpired
        }
        if !(200...299).contains(http.statusCode) {
            throw mapPostgRESTError(statusCode: http.statusCode, data: data)
        }
    }

    // MARK: - Error Mapping

    private func mapAuthError(statusCode: Int, data: Data) -> SupabaseError {
        let body = try? JSONDecoder().decode(SupabaseErrorBody.self, from: data)
        let raw = body?.error_description ?? body?.msg ?? body?.message ?? String(data: data, encoding: .utf8) ?? ""
        let lower = raw.lowercased()

        if lower.contains("invalid login credentials") {
            return .authFailed("邮箱或密码错误")
        }
        if lower.contains("email not confirmed") {
            return .authFailed("邮箱尚未验证，请先去收件箱点确认链接（或在 Supabase 后台关闭 Confirm email）")
        }
        if lower.contains("user already registered") || lower.contains("already been registered") {
            return .authFailed("该邮箱已注册，请直接切换到登录")
        }
        if lower.contains("password should be at least") {
            return .authFailed("密码长度至少需要 6 位")
        }
        if lower.contains("invalid api key") {
            return .authFailed("Supabase Anon Key 无效，请检查服务器配置")
        }
        return .serverError(statusCode, raw.isEmpty ? "认证失败" : raw)
    }

    private func mapPostgRESTError(statusCode: Int, data: Data) -> SupabaseError {
        let body = try? JSONDecoder().decode(SupabaseErrorBody.self, from: data)
        let raw = body?.message ?? body?.msg ?? String(data: data, encoding: .utf8) ?? ""
        let code = body?.code ?? ""
        if code == "42P01" || code == "PGRST205" || raw.lowercased().contains("user_vaults") && raw.lowercased().contains("exist") {
            return .tableMissing
        }
        return .serverError(statusCode, raw.isEmpty ? "同步失败" : raw)
    }
}
