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

/// Apple ID 可订阅 Gemini 会员的 App（可多选，按截图 3x3 顺序）
enum SubscribedApp: String, Codable, CaseIterable, Identifiable {
    case googleCalendar = "Google 日历"
    case notebookLM = "Notebook"
    case googlePhotos = "Google 相册"
    case googleOne = "Google One"
    case googleMaps = "Google Maps"
    case gmail = "Gmail"
    case google = "Google"
    case gemini = "Gemini"
    case googleDrive = "云端硬盘"

    var id: String { rawValue }

    /// 卡片上用的短名
    var shortName: String {
        switch self {
        case .googleCalendar: return "日历"
        case .notebookLM: return "Notebook"
        case .googlePhotos: return "相册"
        case .googleOne: return "One"
        case .googleMaps: return "Maps"
        case .gmail: return "Gmail"
        case .google: return "Google"
        case .gemini: return "Gemini"
        case .googleDrive: return "云盘"
        }
    }

    var symbolName: String {
        switch self {
        case .googleCalendar: return "calendar"
        case .notebookLM: return "book.closed.fill"
        case .googlePhotos: return "photo.on.rectangle"
        case .googleOne: return "1.circle.fill"
        case .googleMaps: return "map.fill"
        case .gmail: return "envelope.fill"
        case .google: return "magnifyingglass"
        case .gemini: return "sparkles"
        case .googleDrive: return "externaldrive.fill"
        }
    }

    /// Assets.xcassets 中对应的真实 App 图标资源名
    var assetName: String {
        switch self {
        case .googleCalendar: return "SubApp_Calendar"
        case .notebookLM: return "SubApp_Notebook"
        case .googlePhotos: return "SubApp_Photos"
        case .googleOne: return "SubApp_GoogleOne"
        case .googleMaps: return "SubApp_Maps"
        case .gmail: return "SubApp_Gmail"
        case .google: return "SubApp_Google"
        case .gemini: return "SubApp_Gemini"
        case .googleDrive: return "SubApp_Drive"
        }
    }

    private var aliases: [String] {
        switch self {
        case .googleCalendar: return ["google 日历", "google calendar", "googlecalendar", "calendar", "谷歌日历", "日历"]
        case .notebookLM: return ["notebook", "notebooklm", "notebook lm"]
        case .googlePhotos: return ["google 相册", "谷歌相册", "google photos", "googlephotos", "photos", "相册"]
        case .googleOne: return ["google one", "googleone", "one"]
        case .googleMaps: return ["google maps", "googlemaps", "maps", "谷歌地图", "地图"]
        case .gmail: return ["gmail", "谷歌邮箱"]
        case .google: return ["google", "谷歌"]
        case .gemini: return ["gemini", "gemini advanced", "gemini pro"]
        case .googleDrive: return ["云端硬盘", "谷歌云盘", "google drive", "googledrive", "drive", "云盘", "谷歌网盘"]
        }
    }

    /// 大小写不敏感匹配（兼容旧名称与英文别名）
    static func fromString(_ raw: String) -> SubscribedApp? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return allCases.first { $0.rawValue.lowercased() == key || $0.aliases.contains(key) }
    }

    /// 按固定顺序去重排序，保证存储与展示稳定
    static func normalized(_ apps: [SubscribedApp]) -> [SubscribedApp] {
        allCases.filter { apps.contains($0) }
    }

    /// 清洗 App→邮箱 映射，自动将旧名称迁移为规范 rawValue，并只保留在 allowedApps 内且非空的邮箱
    static func sanitizeEmailMap(_ raw: [String: String]?, allowedApps: [SubscribedApp]) -> [String: String] {
        guard let raw else { return [:] }
        let allowedSet = Set(allowedApps)
        var clean: [String: String] = [:]
        for (k, v) in raw {
            guard let app = fromString(k), allowedSet.contains(app) else { continue }
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                clean[app.rawValue] = trimmed
            }
        }
        return clean
    }

    /// 导出格式：已关联邮箱的写为 "Gemini=a@b.com"，未关联写为 "Google One"
    static func formatWithEmails(_ apps: [SubscribedApp], emails: [String: String]) -> String {
        normalized(apps).map { app in
            if let email = emails[app.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                return "\(app.rawValue)=\(email)"
            }
            return app.rawValue
        }.joined(separator: "、")
    }

    /// 解析带或不带 "=邮箱" 的订阅 App 列表（向后兼容旧格式）
    static func parseListWithEmails(_ raw: String) -> (apps: [SubscribedApp], emails: [String: String]) {
        let separators = CharacterSet(charactersIn: ",，、/|;；\n")
        let tokens = raw.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var hits: [SubscribedApp] = []
        var emails: [String: String] = [:]
        for token in tokens {
            let appPart: String
            let emailPart: String?
            if let eqIdx = token.firstIndex(of: "=") {
                appPart = String(token[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(token[token.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                emailPart = right.isEmpty ? nil : right
            } else {
                appPart = token
                emailPart = nil
            }
            if let app = fromString(appPart) {
                hits.append(app)
                if let emailPart {
                    emails[app.rawValue] = emailPart
                }
            }
        }
        let ordered = normalized(hits)
        return (ordered, sanitizeEmailMap(emails, allowedApps: ordered))
    }

    /// 从 "Gemini、Google One / 相册" 这类文本解析（Excel 导入用）
    static func parseList(_ raw: String) -> [SubscribedApp] {
        parseListWithEmails(raw).apps
    }

    static func joined(_ apps: [SubscribedApp]) -> String {
        normalized(apps).map(\.rawValue).joined(separator: "、")
    }

    /// 宽松解码：兼容旧名称，未知值直接忽略，不影响整条记录
    static func decodeLenient(_ raw: [String]?) -> [SubscribedApp] {
        normalized((raw ?? []).compactMap(SubscribedApp.fromString))
    }
}

/// 邮箱销售状态
enum EmailSaleStatus: String, Codable, CaseIterable, Identifiable {
    case unsold = "未售"
    case sold = "已售"

    var id: String { rawValue }
}

/// 邮箱订阅方式
enum EmailSubscriptionMethod: String, Codable, CaseIterable, Identifiable {
    case unset = "无"
    case card = "卡订阅"
    case appleID = "ID订阅"
    case shared = "共享订阅"

    var id: String { rawValue }
}

/// 邮箱订阅会员类型
enum EmailMembershipTier: String, Codable, CaseIterable, Identifiable {
    case none = "无"
    case pro = "Pro"
    case ultra5x = "Ultra5x"
    case ultra20x = "Ultra20x"

    var id: String { rawValue }

    static func fromString(_ raw: String) -> EmailMembershipTier {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = Self(rawValue: trimmed) { return exact }
        let normalized = trimmed.lowercased().replacingOccurrences(of: " ", with: "")
        switch normalized {
        case "pro": return .pro
        case "ultra5x", "5x": return .ultra5x
        case "ultra20x", "20x": return .ultra20x
        default: return .none
        }
    }
}

/// 谷歌邮箱的订阅优惠资格
enum EmailOfferEligibility: String, Codable, CaseIterable, Identifiable {
    case unset = "未设置"
    case oneMonth = "1个月优惠"
    case threeMonths = "3个月优惠"
    case ineligible = "无优惠资格"

    var id: String { rawValue }

    /// 宽松匹配表格里手填的写法（"1个月"、"3 个月优惠"、"无资格"）
    static func fromString(_ raw: String) -> EmailOfferEligibility {
        let key = raw.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = Self(rawValue: key) { return exact }
        if key.hasPrefix("1个月") || key.hasPrefix("一个月") { return .oneMonth }
        if key.hasPrefix("3个月") || key.hasPrefix("三个月") { return .threeMonths }
        if key.hasPrefix("无") || key.hasPrefix("没有") { return .ineligible }
        return .unset
    }
}

/// 谷歌邮箱养号所用的设备
enum NurtureDevice: String, Codable, CaseIterable, Identifiable {
    case iPhone13Pro = "13 Pro"
    case iPhone17Pro = "17 Pro"
    case iPhone8 = "8"

    var id: String { rawValue }

    /// 宽松匹配表格里手填的写法（"iPhone 13pro"、"17PRO"、"8.0"）
    static func fromString(_ raw: String) -> NurtureDevice? {
        let key = raw.lowercased()
            .replacingOccurrences(of: "iphone", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case "13pro": return .iPhone13Pro
        case "17pro": return .iPhone17Pro
        case "8", "8.0": return .iPhone8
        default: return nil
        }
    }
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
    /// Apple ID：订阅的 App（多选）
    var subscribedApps: [SubscribedApp] = []
    /// Apple ID：剩余金额（按输入原样保存，如 "125.50"）
    var balanceAmount: String = ""
    /// Apple ID：币种符号；为空时按地区自动推断
    var balanceCurrency: String = ""
    /// 邮箱：销售状态
    var saleStatus: EmailSaleStatus = .unsold
    /// 邮箱：订阅方式
    var subscriptionMethod: EmailSubscriptionMethod = .unset
    /// 邮箱：订阅会员类型（Pro / Ultra5x / Ultra20x）
    var membershipTier: EmailMembershipTier = .none
    /// 邮箱：订阅到期时间（格式如 "1231" / "2026/12/31"）
    var subscriptionExpiry: String = ""
    /// Apple ID：已订阅 App 关联的邮箱映射（Key 为 SubscribedApp.rawValue）
    var subscribedAppEmails: [String: String] = [:]
    /// 谷歌邮箱：养号结束时间（养号 7 天）
    var nurtureEndAt: Date? = nil
    /// 谷歌邮箱：养号设备
    var nurtureDevice: NurtureDevice? = nil
    /// 谷歌邮箱：手动指定的养号 App；为空表示自动跟随该邮箱已关联的订阅 App
    var nurtureApps: [SubscribedApp] = []
    /// 谷歌邮箱：订阅优惠资格
    var offerEligibility: EmailOfferEligibility = .unset
    /// Apple ID：下次自动续费日期（格式同 subscriptionExpiry）。只属于一个家庭组时与该组的续费日互相同步
    var appleRenewalDate: String = ""
    /// 加入账号库（导入 / 新建）的时间；旧版本的数据没有
    var createdAt: Date? = nil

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
        updatedAt: Date = Date(),
        subscribedApps: [SubscribedApp] = [],
        balanceAmount: String = "",
        balanceCurrency: String = "",
        saleStatus: EmailSaleStatus = .unsold,
        subscriptionMethod: EmailSubscriptionMethod = .unset,
        membershipTier: EmailMembershipTier = .none,
        subscriptionExpiry: String = "",
        subscribedAppEmails: [String: String] = [:],
        nurtureEndAt: Date? = nil,
        nurtureDevice: NurtureDevice? = nil,
        nurtureApps: [SubscribedApp] = [],
        offerEligibility: EmailOfferEligibility = .unset,
        appleRenewalDate: String = "",
        createdAt: Date? = nil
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
        let orderedApps = SubscribedApp.normalized(subscribedApps)
        self.subscribedApps = orderedApps
        self.balanceAmount = balanceAmount
        self.balanceCurrency = balanceCurrency
        self.saleStatus = saleStatus
        self.subscriptionMethod = subscriptionMethod
        self.membershipTier = membershipTier
        self.subscriptionExpiry = subscriptionExpiry
        self.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(subscribedAppEmails, allowedApps: orderedApps)
        self.nurtureEndAt = nurtureEndAt
        self.nurtureDevice = nurtureDevice
        self.nurtureApps = SubscribedApp.normalized(nurtureApps)
        self.offerEligibility = offerEligibility
        self.appleRenewalDate = appleRenewalDate
        self.createdAt = createdAt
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
        // 以下为新增字段：旧数据没有这些键，或值无法识别时取默认值
        self.subscribedApps = SubscribedApp.decodeLenient(try? c.decodeIfPresent([String].self, forKey: .subscribedApps))
        self.balanceAmount = (try? c.decodeIfPresent(String.self, forKey: .balanceAmount)) ?? ""
        self.balanceCurrency = (try? c.decodeIfPresent(String.self, forKey: .balanceCurrency)) ?? ""
        self.saleStatus = (try? c.decodeIfPresent(String.self, forKey: .saleStatus)).flatMap(EmailSaleStatus.init(rawValue:)) ?? .unsold
        self.subscriptionMethod = (try? c.decodeIfPresent(String.self, forKey: .subscriptionMethod)).flatMap(EmailSubscriptionMethod.init(rawValue:)) ?? .unset
        self.membershipTier = (try? c.decodeIfPresent(String.self, forKey: .membershipTier)).map(EmailMembershipTier.fromString) ?? .none
        self.subscriptionExpiry = (try? c.decodeIfPresent(String.self, forKey: .subscriptionExpiry)) ?? ""
        self.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(
            try? c.decodeIfPresent([String: String].self, forKey: .subscribedAppEmails),
            allowedApps: self.subscribedApps
        )
        self.nurtureEndAt = (try? c.decodeIfPresent(Date.self, forKey: .nurtureEndAt)) ?? nil
        self.nurtureDevice = (try? c.decodeIfPresent(String.self, forKey: .nurtureDevice)).flatMap { $0 }.flatMap(NurtureDevice.fromString)
        self.nurtureApps = SubscribedApp.decodeLenient(try? c.decodeIfPresent([String].self, forKey: .nurtureApps))
        self.offerEligibility = (try? c.decodeIfPresent(String.self, forKey: .offerEligibility)).flatMap { $0 }.map(EmailOfferEligibility.fromString) ?? .unset
        self.appleRenewalDate = (try? c.decodeIfPresent(String.self, forKey: .appleRenewalDate)) ?? ""
        self.createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
    }

    /// 列表排序：导入时间新的在前；旧数据没有导入时间，排在后面并按修改时间
    static func importOrder(_ a: AccountRecord, _ b: AccountRecord) -> Bool {
        switch (a.createdAt, b.createdAt) {
        case let (x?, y?) where x != y: return x > y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.updatedAt > b.updatedAt
        }
    }

    /// 谷歌邮箱才有养号与订阅优惠资格
    var isGoogleEmail: Bool {
        type == .email && RegionHelper.emailProvider(for: email) == "Gmail"
    }

    /// 实际显示的养号 App：手动指定优先，否则跟随订阅 App
    func effectiveNurtureApps(subscriptions: [EmailAppSubscription]) -> [SubscribedApp] {
        nurtureApps.isEmpty ? SubscribedApp.normalized(subscriptions.map(\.app)) : nurtureApps
    }

    /// Apple ID 剩余金额展示文本（如 "₺125.50"），未填写返回 nil
    var balanceDisplay: String? {
        guard type == .appleID else { return nil }
        return RegionHelper.formatBalance(balanceAmount, currency: balanceCurrency, region: region)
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

    /// 卡片与筛选用的到期日：邮箱为会员到期，Apple ID 为下次续费日
    var dueDateText: String {
        type == .appleID ? appleRenewalDate : subscriptionExpiry
    }

    var sanitized: AccountRecord {
        var copy = self
        if copy.type == .appleID {
            copy.totpSecret = ""
            copy.recoveryEmail = ""
            copy.subscribedApps = SubscribedApp.normalized(copy.subscribedApps)
            copy.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(copy.subscribedAppEmails, allowedApps: copy.subscribedApps)
            copy.saleStatus = .unsold
            copy.subscriptionMethod = .unset
            copy.membershipTier = .none
            copy.subscriptionExpiry = ""
            copy.nurtureEndAt = nil
            copy.nurtureDevice = nil
            copy.nurtureApps = []
            copy.offerEligibility = .unset
            copy.appleRenewalDate = copy.appleRenewalDate.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            copy.appleRenewalDate = ""
            copy.totpSecret = TOTPGenerator.normalizeBase32(copy.totpSecret)
            copy.cooldownEndAt = nil
            copy.subscribedApps = []
            copy.subscribedAppEmails = [:]
            copy.balanceAmount = ""
            copy.balanceCurrency = ""
            copy.subscriptionExpiry = copy.subscriptionExpiry.trimmingCharacters(in: .whitespacesAndNewlines)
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
    /// 订阅的 App（多选）
    var subscribedApps: [SubscribedApp] = []
    /// 剩余金额（按输入原样保存）
    var balanceAmount: String = ""
    /// 币种符号；为空时按地区自动推断
    var balanceCurrency: String = ""
    /// 已订阅 App 关联的邮箱映射（Key 为 SubscribedApp.rawValue）
    var subscribedAppEmails: [String: String] = [:]

    init(
        email: String = "",
        password: String = "",
        securityQuestions: [SecurityQuestion] = [],
        birthday: String = "",
        region: String = "",
        cooldownEndAt: Date? = nil,
        notes: String = "",
        subscribedApps: [SubscribedApp] = [],
        balanceAmount: String = "",
        balanceCurrency: String = "",
        subscribedAppEmails: [String: String] = [:]
    ) {
        self.email = email
        self.password = password
        self.securityQuestions = securityQuestions
        self.birthday = birthday
        self.region = region
        self.cooldownEndAt = cooldownEndAt
        self.notes = notes
        let orderedApps = SubscribedApp.normalized(subscribedApps)
        self.subscribedApps = orderedApps
        self.balanceAmount = balanceAmount
        self.balanceCurrency = balanceCurrency
        self.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(subscribedAppEmails, allowedApps: orderedApps)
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
        self.subscribedApps = SubscribedApp.decodeLenient(try? c.decodeIfPresent([String].self, forKey: .subscribedApps))
        self.balanceAmount = (try? c.decodeIfPresent(String.self, forKey: .balanceAmount)) ?? ""
        self.balanceCurrency = (try? c.decodeIfPresent(String.self, forKey: .balanceCurrency)) ?? ""
        self.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(
            try? c.decodeIfPresent([String: String].self, forKey: .subscribedAppEmails),
            allowedApps: self.subscribedApps
        )
    }

    /// 剩余金额展示文本（如 "₺125.50"），未填写返回 nil
    var balanceDisplay: String? {
        RegionHelper.formatBalance(balanceAmount, currency: balanceCurrency, region: region)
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

enum FamilySubscriptionSource: String, Codable, CaseIterable, Identifiable {
    case appleID = "ID订阅"
    case card = "卡订阅"

    var id: String { rawValue }
}

enum FamilySubscriberTarget: Equatable {
    case master
    case member(Int)
    case none
}

struct FamilyGroup: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var planType: FamilyPlanType = .fiveX
    var renewalDate: String = ""
    var subscriptionSource: FamilySubscriptionSource = .appleID
    var cardNumber: String = ""
    var subscriberEmail: String = ""
    var subscribedApp: SubscribedApp? = nil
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
        subscriptionSource: FamilySubscriptionSource = .appleID,
        cardNumber: String = "",
        subscriberEmail: String = "",
        subscribedApp: SubscribedApp? = nil,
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
        self.subscriptionSource = subscriptionSource
        self.cardNumber = cardNumber
        self.subscriberEmail = subscriberEmail
        self.subscribedApp = subscribedApp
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
        self.subscriptionSource = try c.decodeIfPresent(FamilySubscriptionSource.self, forKey: .subscriptionSource) ?? .appleID
        self.cardNumber = try c.decodeIfPresent(String.self, forKey: .cardNumber) ?? ""
        self.subscriberEmail = try c.decodeIfPresent(String.self, forKey: .subscriberEmail) ?? ""
        let rawSubApp = try? c.decodeIfPresent(String.self, forKey: .subscribedApp)
        self.subscribedApp = rawSubApp.flatMap(SubscribedApp.fromString)
        self.maxMembers = max(1, try c.decodeIfPresent(Int.self, forKey: .maxMembers) ?? 5)
        self.appleID = try c.decodeIfPresent(FamilyAppleID.self, forKey: .appleID) ?? FamilyAppleID()
        self.masterAccount = try c.decodeIfPresent(FamilyMasterAccount.self, forKey: .masterAccount) ?? FamilyMasterAccount()
        self.members = try c.decodeIfPresent([FamilyMember].self, forKey: .members) ?? []
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    /// 有效的订阅续费日期：优先使用 renewalDate，其次从组名提取 4/8 位日期，最后回退主号到期日
    var effectiveRenewalDate: String {
        let clean = renewalDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { return clean }
        if let regex = try? NSRegularExpression(pattern: #"(\d{8}|\d{4})"#) {
            let ns = name as NSString
            if let match = regex.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1 {
                return ns.substring(with: match.range(at: 1))
            }
        }
        return masterAccount.expiry.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 已有邮箱的子账号列表（保留其在 members 中的原始索引，用于隐藏空车位）
    var filledMemberEntries: [(index: Int, member: FamilyMember)] {
        members.enumerated().compactMap { idx, member in
            member.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : (idx, member)
        }
    }

    /// 解析当前车队唯一的「订阅会员号」（支持母号或任意已有子号，确保第 2~7 行有且仅有一个）
    var resolvedSubscriberTarget: FamilySubscriberTarget {
        let masterKey = masterAccount.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filled = filledMemberEntries
        let explicitKey = subscriberEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if !explicitKey.isEmpty {
            if !masterKey.isEmpty && explicitKey == masterKey {
                return .master
            }
            if let hit = filled.first(where: {
                $0.member.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == explicitKey
            }) {
                return .member(hit.index)
            }
        }

        // 兼容旧数据：根据 Apple ID 已关联邮箱推断
        let linkedKeys = Set(
            appleID.subscribedAppEmails.values.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        )
        if !linkedKeys.isEmpty {
            if !masterKey.isEmpty && linkedKeys.contains(masterKey) {
                return .master
            }
            if let hit = filled.first(where: {
                linkedKeys.contains($0.member.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }) {
                return .member(hit.index)
            }
        }

        if !masterKey.isEmpty { return .master }
        if let firstMember = filled.first { return .member(firstMember.index) }
        return .none
    }

    var isMasterSubscriber: Bool {
        resolvedSubscriberTarget == .master
    }

    func isMemberSubscriber(at index: Int) -> Bool {
        resolvedSubscriberTarget == .member(index)
    }

    /// 当前车队唯一订阅会员号对应的邮箱
    var resolvedSubscriberEmail: String {
        switch resolvedSubscriberTarget {
        case .master:
            return masterAccount.email.trimmingCharacters(in: .whitespacesAndNewlines)
        case .member(let idx):
            guard members.indices.contains(idx) else { return "" }
            return members[idx].email.trimmingCharacters(in: .whitespacesAndNewlines)
        case .none:
            return ""
        }
    }

    /// 家庭组内唯一订阅的 App（有且仅有一个；未显式指定时从组内关联或 Apple ID 首项推断）
    var resolvedSubscribedApp: SubscribedApp? {
        if let subscribedApp { return subscribedApp }
        let targetKey = resolvedSubscriberEmail.lowercased()
        if !targetKey.isEmpty {
            for app in SubscribedApp.allCases {
                if let em = appleID.subscribedAppEmails[app.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   em == targetKey {
                    return app
                }
            }
        }
        var groupKeys = Set([masterAccount.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()])
        for entry in filledMemberEntries {
            groupKeys.insert(entry.member.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        for app in SubscribedApp.allCases {
            if let em = appleID.subscribedAppEmails[app.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !em.isEmpty, groupKeys.contains(em) {
                return app
            }
        }
        return SubscribedApp.normalized(appleID.subscribedApps).first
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
    /// 临期提醒：是否开启系统通知
    var remindersEnabled: Bool = true
    /// 临期提醒：每天推送时间（小时 / 分钟）
    var reminderHour: Int = 9
    var reminderMinute: Int = 0
    /// 临期提醒：Apple ID 自动续费提前天数（需提前充值）
    var appleIDLeadDays: Int = 3
    /// 临期提醒：邮箱会员到期提前天数
    var emailLeadDays: Int = 1
    /// Face ID：离开 App 多少秒内回来无需重新验证（0 = 立即）
    var lockGraceSeconds: Int = 60
    /// 复制内容仅留在本机（不经通用剪贴板同步到 Mac）
    var clipboardLocalOnly: Bool = true
    /// 网盘表格同步基线：上次写入表格的每行指纹，键为 "a:<uuid>" / "g:<uuid>"
    var fileSyncBaseline: [String: String] = [:]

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
        self.remindersEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .remindersEnabled)) ?? true
        self.reminderHour = min(23, max(0, (try? c.decodeIfPresent(Int.self, forKey: .reminderHour)) ?? 9))
        self.reminderMinute = min(59, max(0, (try? c.decodeIfPresent(Int.self, forKey: .reminderMinute)) ?? 0))
        self.appleIDLeadDays = max(0, (try? c.decodeIfPresent(Int.self, forKey: .appleIDLeadDays)) ?? 3)
        self.emailLeadDays = max(0, (try? c.decodeIfPresent(Int.self, forKey: .emailLeadDays)) ?? 1)
        self.lockGraceSeconds = max(0, (try? c.decodeIfPresent(Int.self, forKey: .lockGraceSeconds)) ?? 60)
        self.clipboardLocalOnly = (try? c.decodeIfPresent(Bool.self, forKey: .clipboardLocalOnly)) ?? true
        self.fileSyncBaseline = (try? c.decodeIfPresent([String: String].self, forKey: .fileSyncBaseline)) ?? [:]
    }
}

/// 临期提醒的移除记录；恢复时保留记录并标记 hidden = false，多设备合并时取较新的一次操作
struct ReminderDismissal: Codable, Equatable {
    var hidden: Bool
    var at: Date

    init(hidden: Bool, at: Date) {
        self.hidden = hidden
        self.at = at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? true
        self.at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? Date(timeIntervalSince1970: 0)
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
    /// 临期提醒里被移除的条目，键见 `ExpiryReminderItem.dismissKey`
    var reminderDismissals: [String: ReminderDismissal] = [:]
    var modifiedAt: Date = Date()

    init(
        version: Int = 2,
        records: [AccountRecord] = [],
        familyGroups: [FamilyGroup] = [],
        settings: VaultSettings = VaultSettings(),
        deletedRecordIDs: [String: Date] = [:],
        deletedFamilyGroupIDs: [String: Date] = [:],
        reminderDismissals: [String: ReminderDismissal] = [:],
        modifiedAt: Date = Date()
    ) {
        self.version = version
        self.records = records
        self.familyGroups = familyGroups
        self.settings = settings
        self.deletedRecordIDs = deletedRecordIDs
        self.deletedFamilyGroupIDs = deletedFamilyGroupIDs
        self.reminderDismissals = reminderDismissals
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
        self.reminderDismissals = (try? c.decodeIfPresent([String: ReminderDismissal].self, forKey: .reminderDismissals)) ?? [:]
        self.modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Date()
    }
}
