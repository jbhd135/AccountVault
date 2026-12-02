import Foundation

enum AccountType: String, Codable, CaseIterable, Identifiable {
    case email = "email"
    case appleID = "apple_id"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .email: return "普通邮箱"
        case .appleID: return "Apple ID"
        }
    }
}

enum AccountStatus: String, Codable, CaseIterable, Identifiable {
    case normal = "正常"
    case used = "已用"
    case backup = "备用"
    case locked = "锁定"
    case disabled = "停用"

    var id: String { rawValue }
}

struct SecurityQuestion: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var label: String
    var answer: String

    init(id: UUID = UUID(), label: String, answer: String) {
        self.id = id
        self.label = label
        self.answer = answer
    }
}

struct AccountRecord: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var type: AccountType
    var email: String
    var password: String
    var recoveryEmail: String = ""
    /// Only used when `type == .email`. Apple ID accounts never use TOTP 2FA.
    var totpSecret: String = ""
    var securityQuestions: [SecurityQuestion] = []
    var birthday: String = ""
    var region: String = ""
    /// Optional 72-hour purchase limit cooldown target timestamp (Apple ID only).
    var cooldownEndAt: Date? = nil
    var status: AccountStatus = .normal
    var tags: [String] = []
    var notes: String = ""
    var pinned: Bool = false
    var updatedAt: Date = Date()

    var effectiveTOTPSecret: String {
        type == .appleID ? "" : totpSecret
    }

    var effectiveRecoveryEmail: String {
        type == .appleID ? "" : recoveryEmail
    }

    var hasTOTP: Bool {
        !effectiveTOTPSecret.isEmpty
    }

    var sanitized: AccountRecord {
        var copy = self
        if copy.type == .appleID {
            copy.totpSecret = ""
            copy.recoveryEmail = ""
        } else {
            copy.totpSecret = TOTPGenerator.normalizeBase32(copy.totpSecret)
            copy.cooldownEndAt = nil
        }
        return copy
    }
}

struct FamilyAppleID: Codable, Hashable {
    var email: String = ""
    var password: String = ""
    var securityQuestions: [SecurityQuestion] = []
    var birthday: String = ""
    var region: String = ""
    /// Optional 72-hour purchase limit cooldown target timestamp.
    var cooldownEndAt: Date? = nil

    var oneLineFormatted: String {
        var parts: [String] = []
        if !email.isEmpty { parts.append(email) }
        if !password.isEmpty { parts.append("密码：\(password)") }
        for q in securityQuestions where !q.answer.isEmpty {
            parts.append("\(q.label.isEmpty ? "密保" : q.label)：\(q.answer)")
        }
        if !birthday.isEmpty { parts.append(birthday) }
        if !region.isEmpty { parts.append(region) }
        return parts.joined(separator: "----")
    }
}

struct FamilyMasterAccount: Codable, Hashable {
    var email: String = ""
    var password: String = ""
    var totpSecret: String = ""
    var recoveryEmail: String = ""
    var expiry: String = ""
}

struct FamilyMember: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var email: String
    var expiry: String = ""
    var password: String = ""
    var note: String = ""

    init(id: UUID = UUID(), email: String, expiry: String = "", password: String = "", note: String = "") {
        self.id = id
        self.email = email
        self.expiry = expiry
        self.password = password
        self.note = note
    }
}

struct FamilyGroup: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var renewalDate: String = ""
    var maxMembers: Int = 5
    var appleID: FamilyAppleID = FamilyAppleID()
    var masterAccount: FamilyMasterAccount = FamilyMasterAccount()
    var members: [FamilyMember] = []
    var notes: String = ""
    var pinned: Bool = false
    var updatedAt: Date = Date()

    var filledCount: Int {
        members.filter { !$0.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    var openSlots: Int {
        max(0, max(5, maxMembers) - filledCount)
    }

    var expiryStats: (expired: Int, soon: Int, urgent: Int) {
        var expired = 0
        var soon = 0
        let inspect: (String) -> Void = { raw in
            let info = ExpiryDateHelper.parse(raw)
            switch info.status {
            case .expired: expired += 1
            case .soon: soon += 1
            default: break
            }
        }
        if !masterAccount.expiry.isEmpty { inspect(masterAccount.expiry) }
        for m in members where !m.email.isEmpty { inspect(m.expiry) }
        return (expired, soon, expired + soon)
    }
}

enum SyncFileFormat: String, Codable, CaseIterable, Identifiable {
    case xlsx = "xlsx"
    case csv = "csv"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .xlsx: return "Excel 双工作表 (.xlsx)"
        case .csv: return "Excel CSV (UTF-8 BOM)"
        }
    }
}

struct VaultSettings: Codable, Equatable {
    var cloudDriveName: String = "iCloud Drive"
    var syncFormat: SyncFileFormat = .xlsx
    var autoSyncEnabled: Bool = true
    var lastSyncDescription: String = "尚未绑定网盘同步文件"
    var faceIDEnabled: Bool = false
    var blurInBackground: Bool = true
    var hideSecretsByDefault: Bool = true
    var clipboardClearSeconds: Int = 60
}

struct VaultDatabase: Codable {
    var version: Int = 1
    var records: [AccountRecord] = []
    var familyGroups: [FamilyGroup] = []
    var settings: VaultSettings = VaultSettings()
}
