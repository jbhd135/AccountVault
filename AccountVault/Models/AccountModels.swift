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

enum FamilyPlanType: String, Codable, CaseIterable, Identifiable {
    case fiveX = "5x"
    case twentyX = "20x"
    case pro = "Pro"

    var id: String { rawValue }

    var displayName: String { rawValue }

    static func infer(from text: String) -> FamilyPlanType {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("20x") { return .twentyX }
        if lower.contains("pro") { return .pro }
        return .fiveX
    }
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

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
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

    init(
        id: UUID = UUID(),
        type: AccountType,
        email: String,
        password: String,
        recoveryEmail: String = "",
        totpSecret: String = "",
        securityQuestions: [SecurityQuestion] = [],
        birthday: String = "",
        region: String = "",
        cooldownEndAt: Date? = nil,
        status: AccountStatus = .normal,
        tags: [String] = [],
        notes: String = "",
        pinned: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.email = email
        self.password = password
        self.recoveryEmail = recoveryEmail
        self.totpSecret = totpSecret
        self.securityQuestions = securityQuestions
        self.birthday = birthday
        self.region = region
        self.cooldownEndAt = cooldownEndAt
        self.status = status
        self.tags = tags
        self.notes = notes
        self.pinned = pinned
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.type = try c.decodeIfPresent(AccountType.self, forKey: .type) ?? .email
        self.email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.recoveryEmail = try c.decodeIfPresent(String.self, forKey: .recoveryEmail) ?? ""
        self.totpSecret = try c.decodeIfPresent(String.self, forKey: .totpSecret) ?? ""
        self.securityQuestions = try c.decodeIfPresent([SecurityQuestion].self, forKey: .securityQuestions) ?? []
        self.birthday = try c.decodeIfPresent(String.self, forKey: .birthday) ?? ""
        self.region = try c.decodeIfPresent(String.self, forKey: .region) ?? ""
        self.cooldownEndAt = try c.decodeIfPresent(Date.self, forKey: .cooldownEndAt)
        self.status = try c.decodeIfPresent(AccountStatus.self, forKey: .status) ?? .normal
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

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
    var notes: String = ""

    init(
        email: String = "",
        password: String = "",
        securityQuestions: [SecurityQuestion] = [],
        birthday: String = "",
        region: String = "",
        cooldownEndAt: Date? = nil,
        notes: String = ""
    ) {
        self.email = email
        self.password = password
        self.securityQuestions = securityQuestions
        self.birthday = birthday
        self.region = region
        self.cooldownEndAt = cooldownEndAt
        self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.securityQuestions = try c.decodeIfPresent([SecurityQuestion].self, forKey: .securityQuestions) ?? []
        self.birthday = try c.decodeIfPresent(String.self, forKey: .birthday) ?? ""
        self.region = try c.decodeIfPresent(String.self, forKey: .region) ?? ""
        self.cooldownEndAt = try c.decodeIfPresent(Date.self, forKey: .cooldownEndAt)
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }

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
    var notes: String = ""

    init(
        email: String = "",
        password: String = "",
        totpSecret: String = "",
        recoveryEmail: String = "",
        expiry: String = "",
        notes: String = ""
    ) {
        self.email = email
        self.password = password
        self.totpSecret = totpSecret
        self.recoveryEmail = recoveryEmail
        self.expiry = expiry
        self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.totpSecret = try c.decodeIfPresent(String.self, forKey: .totpSecret) ?? ""
        self.recoveryEmail = try c.decodeIfPresent(String.self, forKey: .recoveryEmail) ?? ""
        self.expiry = try c.decodeIfPresent(String.self, forKey: .expiry) ?? ""
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }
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

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        self.expiry = try c.decodeIfPresent(String.self, forKey: .expiry) ?? ""
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

struct FamilyGroup: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var planType: FamilyPlanType = .fiveX
    var renewalDate: String = ""
    var maxMembers: Int = 5
    var appleID: FamilyAppleID = FamilyAppleID()
    var masterAccount: FamilyMasterAccount = FamilyMasterAccount()
    var members: [FamilyMember] = []
    var notes: String = ""
    var pinned: Bool = false
    var updatedAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String,
        planType: FamilyPlanType? = nil,
        renewalDate: String = "",
        maxMembers: Int = 5,
        appleID: FamilyAppleID = FamilyAppleID(),
        masterAccount: FamilyMasterAccount = FamilyMasterAccount(),
        members: [FamilyMember] = [],
        notes: String = "",
        pinned: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.planType = planType ?? FamilyPlanType.infer(from: name)
        self.renewalDate = renewalDate
        self.maxMembers = max(1, maxMembers)
        self.appleID = appleID
        self.masterAccount = masterAccount
        self.members = members
        self.notes = notes
        self.pinned = pinned
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let decodedName = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.name = decodedName
        self.planType = try c.decodeIfPresent(FamilyPlanType.self, forKey: .planType) ?? FamilyPlanType.infer(from: decodedName)
        self.renewalDate = try c.decodeIfPresent(String.self, forKey: .renewalDate) ?? ""
        self.maxMembers = max(1, try c.decodeIfPresent(Int.self, forKey: .maxMembers) ?? 5)
        self.appleID = try c.decodeIfPresent(FamilyAppleID.self, forKey: .appleID) ?? FamilyAppleID()
        self.masterAccount = try c.decodeIfPresent(FamilyMasterAccount.self, forKey: .masterAccount) ?? FamilyMasterAccount()
        self.members = try c.decodeIfPresent([FamilyMember].self, forKey: .members) ?? []
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    var effectiveMaxSlots: Int {
        max(1, max(maxMembers, members.count))
    }

    var filledCount: Int {
        members.filter { !$0.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    var openSlots: Int {
        max(0, effectiveMaxSlots - filledCount)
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
    var supabaseURL: String = ""
    var supabaseAnonKey: String = ""
    var cloudSyncAutoEnabled: Bool = true
    var lastCloudSyncDescription: String = "尚未登录云端账号"

    init(
        cloudDriveName: String = "iCloud Drive",
        syncFormat: SyncFileFormat = .xlsx,
        autoSyncEnabled: Bool = true,
        lastSyncDescription: String = "尚未绑定网盘同步文件",
        faceIDEnabled: Bool = false,
        blurInBackground: Bool = true,
        hideSecretsByDefault: Bool = true,
        clipboardClearSeconds: Int = 60,
        supabaseURL: String = "",
        supabaseAnonKey: String = "",
        cloudSyncAutoEnabled: Bool = true,
        lastCloudSyncDescription: String = "尚未登录云端账号"
    ) {
        self.cloudDriveName = cloudDriveName
        self.syncFormat = syncFormat
        self.autoSyncEnabled = autoSyncEnabled
        self.lastSyncDescription = lastSyncDescription
        self.faceIDEnabled = faceIDEnabled
        self.blurInBackground = blurInBackground
        self.hideSecretsByDefault = hideSecretsByDefault
        self.clipboardClearSeconds = clipboardClearSeconds
        self.supabaseURL = supabaseURL
        self.supabaseAnonKey = supabaseAnonKey
        self.cloudSyncAutoEnabled = cloudSyncAutoEnabled
        self.lastCloudSyncDescription = lastCloudSyncDescription
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.cloudDriveName = try c.decodeIfPresent(String.self, forKey: .cloudDriveName) ?? "iCloud Drive"
        self.syncFormat = try c.decodeIfPresent(SyncFileFormat.self, forKey: .syncFormat) ?? .xlsx
        self.autoSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoSyncEnabled) ?? true
        self.lastSyncDescription = try c.decodeIfPresent(String.self, forKey: .lastSyncDescription) ?? "尚未绑定网盘同步文件"
        self.faceIDEnabled = try c.decodeIfPresent(Bool.self, forKey: .faceIDEnabled) ?? false
        self.blurInBackground = try c.decodeIfPresent(Bool.self, forKey: .blurInBackground) ?? true
        self.hideSecretsByDefault = try c.decodeIfPresent(Bool.self, forKey: .hideSecretsByDefault) ?? true
        self.clipboardClearSeconds = try c.decodeIfPresent(Int.self, forKey: .clipboardClearSeconds) ?? 60
        self.supabaseURL = try c.decodeIfPresent(String.self, forKey: .supabaseURL) ?? ""
        self.supabaseAnonKey = try c.decodeIfPresent(String.self, forKey: .supabaseAnonKey) ?? ""
        self.cloudSyncAutoEnabled = try c.decodeIfPresent(Bool.self, forKey: .cloudSyncAutoEnabled) ?? true
        self.lastCloudSyncDescription = try c.decodeIfPresent(String.self, forKey: .lastCloudSyncDescription) ?? "尚未登录云端账号"
    }
}

struct VaultDatabase: Codable {
    var version: Int = 2
    var records: [AccountRecord] = []
    var familyGroups: [FamilyGroup] = []
    var settings: VaultSettings = VaultSettings()
    /// Tombstones keyed by record UUID string for clean multi-device deletion sync.
    var deletedRecordIDs: [String: Date] = [:]
    /// Tombstones keyed by family group UUID string for clean multi-device deletion sync.
    var deletedFamilyGroupIDs: [String: Date] = [:]
    var modifiedAt: Date = Date()

    init(
        version: Int = 2,
        records: [AccountRecord] = [],
        familyGroups: [FamilyGroup] = [],
        settings: VaultSettings = VaultSettings(),
        deletedRecordIDs: [String: Date] = [:],
        deletedFamilyGroupIDs: [String: Date] = [:],
        modifiedAt: Date = Date()
    ) {
        self.version = version
        self.records = records
        self.familyGroups = familyGroups
        self.settings = settings
        self.deletedRecordIDs = deletedRecordIDs
        self.deletedFamilyGroupIDs = deletedFamilyGroupIDs
        self.modifiedAt = modifiedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.records = try c.decodeIfPresent([AccountRecord].self, forKey: .records) ?? []
        self.familyGroups = try c.decodeIfPresent([FamilyGroup].self, forKey: .familyGroups) ?? []
        self.settings = try c.decodeIfPresent(VaultSettings.self, forKey: .settings) ?? VaultSettings()
        self.deletedRecordIDs = try c.decodeIfPresent([String: Date].self, forKey: .deletedRecordIDs) ?? [:]
        self.deletedFamilyGroupIDs = try c.decodeIfPresent([String: Date].self, forKey: .deletedFamilyGroupIDs) ?? [:]
        self.modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Date()
    }
}
