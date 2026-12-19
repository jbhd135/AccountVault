import Foundation
import SwiftUI
import CryptoKit
import LocalAuthentication

enum DuplicateImportStrategy: String, CaseIterable, Identifiable {
    case skip = "跳过重复"
    case overwrite = "覆盖更新"
    case keepBoth = "保留副本"

    var id: String { rawValue }
}


/// 提示条里的可选按钮（例如删除后的「撤销」）
struct ToastAction {
    let title: String
    let handler: () -> Void
}

@MainActor
final class VaultStore: ObservableObject {
    @Published var records: [AccountRecord] = [] {
        didSet {
            recordEmailIndexCache = nil
            emailAppSubIndexCache = nil
            accountConflictCache = nil
        }
    }
    @Published var familyGroups: [FamilyGroup] = [] {
        didSet {
            familyUsageIndexCache = nil
            emailAppSubIndexCache = nil
            accountConflictCache = nil
        }
    }
    @Published var settings: VaultSettings = VaultSettings()
    /// 临期提醒里被移除的条目（随云端同步）
    @Published var reminderDismissals: [String: ReminderDismissal] = [:]
    @Published var hideSecrets: Bool = true
    @Published var isLocked: Bool = false
    @Published var lockErrorMessage: String?
    @Published var toastMessage: String?
    @Published var toastAction: ToastAction?
    @Published var boundSyncFileName: String?
    @Published var isFileSyncing: Bool = false

    // Cloud Account & Sync State
    @Published var cloudSession: SupabaseSession?
    @Published var isOfflineMode: Bool = false
    @Published var isCloudSyncing: Bool = false
    @Published var cloudSyncError: String?

    private let storage = CryptoVaultStorage()
    private let cloudService = SupabaseCloudService()
    private let bookmarkKey = "com.accountvault.ios.syncfile.bookmark"
    private let offlineModeKey = "com.accountvault.ios.auth.offline_mode"

    private var deletedRecordIDs: [String: Date] = [:]
    private var deletedFamilyGroupIDs: [String: Date] = [:]
    private var cloudVaultKey: SymmetricKey?
    private var cloudSaltBase64: String?
    private var toastTask: Task<Void, Never>?
    private var autoCloudSyncTask: Task<Void, Never>?
    private var reminderRefreshTask: Task<Void, Never>?
    private var didRunStartupMaintenance = false
    private var fileSyncTask: Task<Void, Never>?
    private var fileSyncRunning = false
    private var fileSyncPendingRerun = false
    private var backgroundedAt: Date?
    private var isAuthenticating = false
    /// 连点续期时记住第一次点之前的日期，撤销可一次退回
    private var renewBurst: (key: String, original: String, at: Date)?

    // 邮箱索引缓存：数据变化时自动失效，避免列表渲染时反复线性扫描
    private var recordEmailIndexCache: [String: AccountRecord]?
    private var familyUsageIndexCache: [String: [FamilyUsageMatch]]?
    private var emailAppSubIndexCache: [String: [EmailAppSubscription]]?
    private var accountConflictCache: [String: [AccountConflict]]?
    /// 上次同步 Apple ID 信息后的数据，用来判断这次改了哪些字段
    private var copySyncBaseline: (records: [AccountRecord], groups: [FamilyGroup]) = ([], [])
    #if targetEnvironment(macCatalyst)
    private var macIsAway = false
    #endif

    init() {
        let db = storage.loadDatabase()
        self.records = db.records.map { $0.sanitized }
        self.familyGroups = db.familyGroups
        self.settings = db.settings
        self.deletedRecordIDs = db.deletedRecordIDs
        self.deletedFamilyGroupIDs = db.deletedFamilyGroupIDs
        self.reminderDismissals = db.reminderDismissals
        self.hideSecrets = db.settings.hideSecretsByDefault
        self.isLocked = db.settings.faceIDEnabled
        self.boundSyncFileName = resolveBoundFileDisplayName()
        self.copySyncBaseline = (records, familyGroups)

        if let stored = cloudService.loadStoredCredentials() {
            self.cloudSession = stored.session
            self.cloudVaultKey = stored.vaultKey
            self.cloudSaltBase64 = stored.saltBase64
            self.isOfflineMode = false
        } else {
            self.isOfflineMode = UserDefaults.standard.bool(forKey: offlineModeKey)
        }
    }

    // MARK: - Auth Gate & Cloud Config

    var requiresAuthGate: Bool {
        cloudSession == nil && !isOfflineMode
    }

    var activeSupabaseConfig: SupabaseConfig? {
        let userCfg = SupabaseConfig(url: settings.supabaseURL, anonKey: settings.supabaseAnonKey)
        if userCfg.isValid {
            return userCfg
        }
        return SupabaseConfig.bundledDefault
    }

    var hasSupabaseConfig: Bool {
        activeSupabaseConfig != nil
    }

    @discardableResult
    func saveSupabaseConfig(url: String, anonKey: String) -> Bool {
        let cfg = SupabaseConfig(url: url, anonKey: anonKey)
        guard cfg.isValid else {
            showToast("请填写有效的 Supabase Project URL 和 Anon Key")
            return false
        }
        settings.supabaseURL = cfg.normalizedURL
        settings.supabaseAnonKey = cfg.normalizedAnonKey
        persist(triggerCloudSync: false)
        showToast("已保存云端服务器配置")
        return true
    }

    @discardableResult
    func applySupabaseConfigCode(_ raw: String) -> Bool {
        guard let cfg = SupabaseConfig.decodeConfigCode(raw) else {
            showToast("配置口令无效，请确认完整复制了 avcfg:// 开头的内容")
            return false
        }
        return saveSupabaseConfig(url: cfg.url, anonKey: cfg.anonKey)
    }

    func copySupabaseConfigCode() {
        guard let cfg = activeSupabaseConfig else {
            showToast("尚未配置 Supabase 服务器")
            return
        }
        let code = cfg.encodeConfigCode()
        ClipboardHelper.copy(code, clearAfterSeconds: 0)
        showToast("已复制服务器配置口令（可发给另一台手机一键导入）")
    }

    func enterOfflineMode() {
        isOfflineMode = true
        UserDefaults.standard.set(true, forKey: offlineModeKey)
        showToast("已进入本地离线模式，随时可在「云端」登录同步")
    }

    func openCloudLoginGate() {
        isOfflineMode = false
        UserDefaults.standard.set(false, forKey: offlineModeKey)
    }

    func signUpCloud(email: String, password: String) async -> (ok: Bool, message: String) {
        guard let config = activeSupabaseConfig else {
            return (false, SupabaseError.invalidConfig.localizedDescription)
        }
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, cleanEmail.contains("@") else {
            return (false, "请输入有效的邮箱地址")
        }
        guard password.count >= 6 else {
            return (false, "密码至少需要 6 位")
        }

        isCloudSyncing = true
        cloudSyncError = nil
        defer { isCloudSyncing = false }

        do {
            let result = try await cloudService.signUp(config: config, email: cleanEmail, password: password)
            switch result {
            case .authenticated(let session):
                try await completeAuthenticatedLogin(config: config, session: session, password: password)
                return (true, "注册并登录成功，数据已加密同步至云端")
            case .emailConfirmationRequired(let targetEmail):
                return (true, "注册成功！请先前往 \(targetEmail) 收件箱点击确认链接后再登录（或在 Supabase 后台关闭 Confirm email）")
            }
        } catch {
            let msg = error.localizedDescription
            cloudSyncError = msg
            return (false, msg)
        }
    }

    func signInCloud(email: String, password: String) async -> (ok: Bool, message: String) {
        guard let config = activeSupabaseConfig else {
            return (false, SupabaseError.invalidConfig.localizedDescription)
        }
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, !password.isEmpty else {
            return (false, "请输入邮箱和密码")
        }

        isCloudSyncing = true
        cloudSyncError = nil
        defer { isCloudSyncing = false }

        do {
            let session = try await cloudService.signIn(config: config, email: cleanEmail, password: password)
            try await completeAuthenticatedLogin(config: config, session: session, password: password)
            return (true, "登录成功，已从云端同步最新数据")
        } catch {
            let msg = error.localizedDescription
            cloudSyncError = msg
            return (false, msg)
        }
    }

    private func completeAuthenticatedLogin(config: SupabaseConfig, session: SupabaseSession, password: String) async throws {
        let remoteRow = try await cloudService.fetchRemoteVault(config: config, session: session)
        let localDB = currentDatabaseSnapshot()

        if let row = remoteRow,
           let saltData = Data(base64Encoded: row.salt),
           let cipherData = Data(base64Encoded: row.ciphertext) {
            let derivedKey = try VaultKeyDerivation.deriveKey(password: password, salt: saltData)
            let remoteDB: VaultDatabase
            do {
                remoteDB = try VaultKeyDerivation.decryptDatabase(from: cipherData, using: derivedKey)
            } catch {
                throw SupabaseError.vaultPasswordMismatch
            }

            let merged = VaultMergeEngine.merge(local: localDB, remote: remoteDB)
            applyDatabaseState(merged)
            self.cloudSession = session
            self.cloudVaultKey = derivedKey
            self.cloudSaltBase64 = row.salt
            self.isOfflineMode = false
            UserDefaults.standard.set(false, forKey: offlineModeKey)
            cloudService.saveStoredCredentials(session: session, vaultKey: derivedKey, saltBase64: row.salt)

            if !databasesContentEqual(merged, remoteDB) {
                let encrypted = try VaultKeyDerivation.encryptDatabase(merged, using: derivedKey)
                try await cloudService.upsertRemoteVault(
                    config: config,
                    session: session,
                    saltBase64: row.salt,
                    ciphertextBase64: encrypted.base64EncodedString(),
                    updatedAt: Date()
                )
            }
            updateCloudSyncTimestamp(note: "云端同步成功")
            persist(triggerCloudSync: false)
            showToast("登录成功（共 \(familyGroups.count) 组家庭组 · \(records.count) 条账号）")
        } else {
            // First time uploading this account's encrypted vault
            let saltData = try VaultKeyDerivation.generateSalt()
            let saltB64 = saltData.base64EncodedString()
            let derivedKey = try VaultKeyDerivation.deriveKey(password: password, salt: saltData)
            let encrypted = try VaultKeyDerivation.encryptDatabase(localDB, using: derivedKey)

            try await cloudService.upsertRemoteVault(
                config: config,
                session: session,
                saltBase64: saltB64,
                ciphertextBase64: encrypted.base64EncodedString(),
                updatedAt: Date()
            )

            self.cloudSession = session
            self.cloudVaultKey = derivedKey
            self.cloudSaltBase64 = saltB64
            self.isOfflineMode = false
            UserDefaults.standard.set(false, forKey: offlineModeKey)
            cloudService.saveStoredCredentials(session: session, vaultKey: derivedKey, saltBase64: saltB64)
            updateCloudSyncTimestamp(note: "已初始化并加密上传云端")
            persist(triggerCloudSync: false)
            showToast("云端加密库已建立并同步")
        }
    }

    func syncCloudNow(silent: Bool = false, allowSessionRefresh: Bool = true) async {
        guard let config = activeSupabaseConfig,
              var session = cloudSession,
              let vaultKey = cloudVaultKey,
              let saltB64 = cloudSaltBase64 else {
            if !silent {
                showToast("请先登录云端账号")
            }
            return
        }
        guard !isCloudSyncing else { return }

        isCloudSyncing = true
        cloudSyncError = nil
        defer { isCloudSyncing = false }

        do {
            if session.isExpiringSoon {
                session = try await cloudService.refreshSession(config: config, refreshToken: session.refreshToken)
                self.cloudSession = session
                cloudService.saveStoredCredentials(session: session, vaultKey: vaultKey, saltBase64: saltB64)
            }

            let remoteRow = try await cloudService.fetchRemoteVault(config: config, session: session)
            // 下载完成后再取本机快照：到应用合并结果之间没有 await，下载期间的编辑不会被覆盖
            let localDB = syncNormalized(currentDatabaseSnapshot())

            if let row = remoteRow,
               let cipherData = Data(base64Encoded: row.ciphertext) {
                guard row.salt == saltB64 else {
                    throw SupabaseError.vaultPasswordMismatch
                }
                let remoteDB: VaultDatabase
                do {
                    remoteDB = try VaultKeyDerivation.decryptDatabase(from: cipherData, using: vaultKey)
                } catch {
                    throw SupabaseError.vaultPasswordMismatch
                }

                let merged = VaultMergeEngine.merge(local: localDB, remote: remoteDB)
                let localChanged = !databasesContentEqual(localDB, merged)
                let remoteNeedsUpdate = !databasesContentEqual(remoteDB, merged)

                if localChanged {
                    applyDatabaseState(merged)
                }
                if remoteNeedsUpdate {
                    let encrypted = try VaultKeyDerivation.encryptDatabase(merged, using: vaultKey)
                    try await cloudService.upsertRemoteVault(
                        config: config,
                        session: session,
                        saltBase64: saltB64,
                        ciphertextBase64: encrypted.base64EncodedString(),
                        updatedAt: Date()
                    )
                }
                updateCloudSyncTimestamp(note: remoteNeedsUpdate ? "已上传并合并最新数据" : "已是云端最新")
                if localChanged || remoteNeedsUpdate {
                    persist(triggerCloudSync: false)
                }
                if !silent {
                    showToast("云端同步完成（\(familyGroups.count) 组家庭组 · \(records.count) 条账号）")
                }
            } else {
                let encrypted = try VaultKeyDerivation.encryptDatabase(localDB, using: vaultKey)
                try await cloudService.upsertRemoteVault(
                    config: config,
                    session: session,
                    saltBase64: saltB64,
                    ciphertextBase64: encrypted.base64EncodedString(),
                    updatedAt: Date()
                )
                updateCloudSyncTimestamp(note: "已上传至云端")
                persist(triggerCloudSync: false)
                if !silent {
                    showToast("已上传加密数据至云端")
                }
            }
        } catch let err as SupabaseError {
            if case .sessionExpired = err {
                // 1st: try to silently refresh the token and run the sync once more.
                if allowSessionRefresh, let current = cloudSession {
                    do {
                        let refreshed = try await cloudService.refreshSession(config: config, refreshToken: current.refreshToken)
                        self.cloudSession = refreshed
                        cloudService.saveStoredCredentials(session: refreshed, vaultKey: vaultKey, saltBase64: saltB64)
                        isCloudSyncing = false
                        await syncCloudNow(silent: silent, allowSessionRefresh: false)
                        return
                    } catch {
                        // fall through to soft sign-out below
                    }
                }
                // 2nd: refresh failed → keep all local data, drop to offline mode instead of kicking to the login screen.
                cloudService.clearStoredCredentials()
                cloudSession = nil
                cloudVaultKey = nil
                cloudSaltBase64 = nil
                isOfflineMode = true
                UserDefaults.standard.set(true, forKey: offlineModeKey)
                settings.lastCloudSyncDescription = "登录已过期"
                cloudSyncError = "云端登录已过期，本机数据已保留。请到「设置」重新登录。"
                showToast("云端登录已过期，请到「设置」重新登录（本机数据不受影响）")
                return
            }
            cloudSyncError = err.localizedDescription
            if !silent {
                showToast(err.localizedDescription)
            }
        } catch {
            cloudSyncError = error.localizedDescription
            if !silent {
                showToast("云同步失败：\(error.localizedDescription)")
            }
        }
    }

    func signOutCloud(clearLocalData: Bool) {
        let tokenToRevoke = cloudSession?.accessToken
        let cfg = activeSupabaseConfig
        if let token = tokenToRevoke, let cfg {
            Task {
                await cloudService.signOut(config: cfg, accessToken: token)
            }
        }

        autoCloudSyncTask?.cancel()
        cloudService.clearStoredCredentials()
        cloudSession = nil
        cloudVaultKey = nil
        cloudSaltBase64 = nil
        cloudSyncError = nil
        isOfflineMode = false
        UserDefaults.standard.set(false, forKey: offlineModeKey)
        settings.lastCloudSyncDescription = "已退出云端账号"

        if clearLocalData {
            records = []
            familyGroups = []
            deletedRecordIDs = [:]
            deletedFamilyGroupIDs = [:]
            reminderDismissals = [:]
        }
        persist(triggerCloudSync: false)
        showToast(clearLocalData ? "已退出账号并清空本机缓存" : "已退出云端账号")
    }

    private func scheduleAutoCloudSync() {
        guard cloudSession != nil, settings.cloudSyncAutoEnabled else { return }
        autoCloudSyncTask?.cancel()
        autoCloudSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncCloudNow(silent: true)
        }
    }

    private func updateCloudSyncTimestamp(note: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        settings.lastCloudSyncDescription = "\(df.string(from: Date())) · \(note)"
    }

    /// 云端 JSON 的时间只精确到秒；先按同样精度处理本机数据，避免内容没变却每次都判定为需要上传
    private func syncNormalized(_ db: VaultDatabase) -> VaultDatabase {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? encoder.encode(db),
              let copy = try? decoder.decode(VaultDatabase.self, from: data) else { return db }
        return copy
    }

    private func databasesContentEqual(_ a: VaultDatabase, _ b: VaultDatabase) -> Bool {
        a.records == b.records
            && a.familyGroups == b.familyGroups
            && a.deletedRecordIDs == b.deletedRecordIDs
            && a.deletedFamilyGroupIDs == b.deletedFamilyGroupIDs
            && a.reminderDismissals == b.reminderDismissals
    }

    private func applyDatabaseState(_ db: VaultDatabase) {
        self.records = db.records.map { $0.sanitized }
        self.familyGroups = db.familyGroups
        self.deletedRecordIDs = db.deletedRecordIDs
        self.deletedFamilyGroupIDs = db.deletedFamilyGroupIDs
        self.reminderDismissals = db.reminderDismissals
        // 云端合并来的改动在原设备上已同步过，不当作本机修改再传播
        self.copySyncBaseline = (records, familyGroups)
    }

    func currentDatabaseSnapshot() -> VaultDatabase {
        VaultDatabase(
            version: 2,
            records: records.map { $0.sanitized },
            familyGroups: familyGroups,
            settings: settings,
            deletedRecordIDs: deletedRecordIDs,
            deletedFamilyGroupIDs: deletedFamilyGroupIDs,
            reminderDismissals: reminderDismissals,
            modifiedAt: Date()
        )
    }

    // MARK: - Computed Badges & Cross-Reference Helpers

    var urgentFamilyGroupCount: Int {
        familyGroups.filter { $0.expiryStats.urgent > 0 }.count
    }

    // MARK: - 临期提醒

    /// 汇总家庭组续费日、母号/子号到期、邮箱会员到期的全部临期条目
    var reminderItems: [ExpiryReminderItem] {
        allReminderItems.filter { reminderDismissals[$0.dismissKey]?.hidden != true }
    }

    /// 在临期提醒里移除了的条目（客户不再续费）；到期日改变后会重新出现
    var hiddenReminderItems: [ExpiryReminderItem] {
        allReminderItems.filter { reminderDismissals[$0.dismissKey]?.hidden == true }
    }

    private var allReminderItems: [ExpiryReminderItem] {
        ExpiryReminderEngine.buildItems(
            records: records,
            groups: familyGroups,
            appleIDLeadDays: settings.appleIDLeadDays,
            emailLeadDays: settings.emailLeadDays
        )
    }

    func setReminderHidden(_ item: ExpiryReminderItem, hidden: Bool) {
        reminderDismissals[item.dismissKey] = ReminderDismissal(hidden: hidden, at: Date())
        persist()
        if hidden {
            showToast("已移除 \(item.email)，不再提醒", action: ToastAction(title: "撤销") { [weak self] in
                self?.setReminderHidden(item, hidden: false)
            })
        } else {
            showToast("已恢复提醒 \(item.email)")
        }
    }

    /// 已进入提醒期或已过期、需要处理的数量（用于 Tab 角标）
    var reminderActionCount: Int {
        reminderItems.filter(\.needsAction).count
    }

    /// 重新排程系统通知（短时间内多次修改只执行一次）
    func scheduleReminderRefresh(immediate: Bool = false) {
        reminderRefreshTask?.cancel()
        reminderRefreshTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            let nurtures = self.records.compactMap { r -> NurtureNotice? in
                guard r.isGoogleEmail, let end = r.nurtureEndAt, end > now else { return nil }
                return NurtureNotice(recordID: r.id, email: r.email, device: r.nurtureDevice?.rawValue, endAt: end)
            }
            await ReminderNotificationScheduler.reschedule(items: self.reminderItems, nurtures: nurtures, settings: self.settings)
        }
    }

    func updateReminderSettings(enabled: Bool, hour: Int, minute: Int, appleIDLeadDays: Int, emailLeadDays: Int) {
        settings.remindersEnabled = enabled
        settings.reminderHour = min(23, max(0, hour))
        settings.reminderMinute = min(59, max(0, minute))
        settings.appleIDLeadDays = min(30, max(0, appleIDLeadDays))
        settings.emailLeadDays = min(30, max(0, emailLeadDays))
        persist(triggerCloudSync: false)
        scheduleReminderRefresh(immediate: true)
    }

    /// 在临期提醒页对单条续期（已过期从今天起算）
    func renewReminderItem(_ item: ExpiryReminderItem, months: Int) {
        switch item.kind {
        case .appleIDRenewal, .cardRenewal:
            if let gid = item.groupID {
                renewFamilyGroupSubscription(groupID: gid, months: months)
            } else if let rid = item.recordID {
                renewAppleAccount(id: rid, months: months)
            }
        case .familyMaster:
            if let gid = item.groupID { renewFamilyMaster(groupID: gid, months: months) }
        case .familyMember:
            if let gid = item.groupID, let idx = item.memberIndex {
                renewFamilyMember(groupID: gid, memberIndex: idx, months: months)
            }
        case .emailSubscription:
            if let rid = item.recordID { renewEmailAccount(id: rid, months: months) }
        }
    }

    /// 启动后执行一次：补全短日期年份、把家庭组账号同步进账号库、刷新通知
    func performStartupMaintenance() {
        guard !didRunStartupMaintenance else {
            scheduleReminderRefresh(immediate: true)
            return
        }
        didRunStartupMaintenance = true
        let beforeRecords = records
        let beforeGroups = familyGroups
        let now = Date()

        for i in familyGroups.indices {
            familyGroups[i] = normalizedFamilyDates(familyGroups[i], now: now)
        }
        for i in records.indices {
            if records[i].type == .email {
                let n = ExpiryDateHelper.normalizedFull(records[i].subscriptionExpiry, referenceDate: now)
                if n != records[i].subscriptionExpiry { records[i].subscriptionExpiry = n }
            } else {
                let n = ExpiryDateHelper.normalizedFull(records[i].appleRenewalDate, referenceDate: now)
                if n != records[i].appleRenewalDate { records[i].appleRenewalDate = n }
            }
        }
        for i in records.indices where records[i].isGoogleEmail {
            if let end = NurtureHelper.upgradedLegacyEnd(endAt: records[i].nurtureEndAt, updatedAt: records[i].updatedAt, now: now) {
                records[i].nurtureEndAt = end
                records[i].updatedAt = now
            }
        }
        for g in familyGroups {
            syncFamilyAccountsIntoVault(g, now: now)
        }
        syncAccountCopies()

        if records != beforeRecords || familyGroups != beforeGroups {
            persist()
        }
        scheduleReminderRefresh(immediate: true)
    }

    /// 将家庭组内的短日期补全为 YYYY/MM/DD；续费日为空时从组名中提取
    private func normalizedFamilyDates(_ group: FamilyGroup, now: Date) -> FamilyGroup {
        var g = group
        var renew = g.renewalDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if renew.isEmpty {
            renew = SmartParser.firstMatch(g.name, pattern: #"(\d{8}|\d{4})"#, group: 1) ?? ""
        }
        g.renewalDate = ExpiryDateHelper.normalizedFull(renew, referenceDate: now)
        g.masterAccount.expiry = ExpiryDateHelper.normalizedFull(g.masterAccount.expiry, referenceDate: now)
        for i in g.members.indices {
            g.members[i].expiry = ExpiryDateHelper.normalizedFull(g.members[i].expiry, referenceDate: now)
        }
        return g
    }

    // MARK: - 家庭组账号 → 账号库 自动同步

    private static func membershipTier(for plan: FamilyPlanType) -> EmailMembershipTier {
        switch plan {
        case .fiveX: return .ultra5x
        case .twentyX: return .ultra20x
        case .pro: return .pro
        }
    }

    /// 新增或补全账号库记录（只填空白字段，不覆盖已有内容），返回是否新增
    @discardableResult
    private func upsertVaultRecord(
        email rawEmail: String,
        type: AccountType,
        now: Date,
        build: () -> AccountRecord,
        merge: (inout AccountRecord) -> Void
    ) -> Bool {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = email.lowercased()
        guard !key.isEmpty else { return false }
        if let idx = records.firstIndex(where: { $0.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }) {
            guard records[idx].type == type else { return false }
            var r = records[idx]
            merge(&r)
            r = r.sanitized
            if r != records[idx] {
                r.updatedAt = now
                records[idx] = r
            }
            return false
        }
        var created = build()
        created.email = email
        created.createdAt = now
        created = created.sanitized
        created.updatedAt = now
        records.insert(created, at: 0)
        return true
    }

    /// 把家庭组里的 Apple ID、母号、子号自动加入账号库，并同步会员到期日，返回新增数量
    @discardableResult
    private func syncFamilyAccountsIntoVault(_ g: FamilyGroup, now: Date = Date()) -> Int {
        var added = 0
        let groupTitle = g.name.isEmpty ? "\(g.planType.displayName) 家庭组" : g.name
        let sourceNote = "来自家庭组「\(groupTitle)」"
        let tier = Self.membershipTier(for: g.planType)
        let subscriberMethod: EmailSubscriptionMethod = g.subscriptionSource == .card ? .card : .appleID

        // Apple ID
        let apple = g.appleID
        let appleRenewal = soleGroupIndex(forAppleID: apple.email).map { familyGroups[$0].id } == g.id ? g.renewalDate : ""
        if g.subscriptionSource == .appleID, !apple.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if upsertVaultRecord(
                email: apple.email,
                type: .appleID,
                now: now,
                build: {
                    AccountRecord(
                        type: .appleID,
                        email: apple.email,
                        password: apple.password,
                        securityQuestions: apple.securityQuestions,
                        birthday: apple.birthday,
                        region: apple.region,
                        cooldownEndAt: apple.cooldownEndAt,
                        notes: apple.notes.isEmpty ? sourceNote : apple.notes,
                        subscribedApps: apple.subscribedApps,
                        balanceAmount: apple.balanceAmount,
                        balanceCurrency: apple.balanceCurrency,
                        subscribedAppEmails: apple.subscribedAppEmails,
                        appleRenewalDate: appleRenewal
                    )
                },
                merge: { r in
                    if r.password.isEmpty { r.password = apple.password }
                    if r.region.isEmpty { r.region = apple.region }
                    if r.birthday.isEmpty { r.birthday = apple.birthday }
                    if r.securityQuestions.isEmpty { r.securityQuestions = apple.securityQuestions }
                    if r.balanceAmount.isEmpty {
                        r.balanceAmount = apple.balanceAmount
                        r.balanceCurrency = apple.balanceCurrency
                    }
                    if !appleRenewal.isEmpty { r.appleRenewalDate = appleRenewal }
                    r.subscribedApps = SubscribedApp.normalized(r.subscribedApps + apple.subscribedApps)
                    for (k, v) in apple.subscribedAppEmails where r.subscribedAppEmails[k] == nil {
                        r.subscribedAppEmails[k] = v
                    }
                }
            ) { added += 1 }
        }

        // 母号
        let master = g.masterAccount
        if !master.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let method: EmailSubscriptionMethod = g.isMasterSubscriber ? subscriberMethod : .shared
            let masterExpiry = master.expiry.trimmingCharacters(in: .whitespacesAndNewlines)
            if upsertVaultRecord(
                email: master.email,
                type: .email,
                now: now,
                build: {
                    AccountRecord(
                        type: .email,
                        email: master.email,
                        password: master.password,
                        recoveryEmail: master.recoveryEmail,
                        totpSecret: master.totpSecret,
                        notes: master.notes.isEmpty ? "\(sourceNote) · 母号" : master.notes,
                        subscriptionMethod: method,
                        membershipTier: tier,
                        subscriptionExpiry: masterExpiry
                    )
                },
                merge: { r in
                    if r.password.isEmpty { r.password = master.password }
                    if r.totpSecret.isEmpty { r.totpSecret = master.totpSecret }
                    if r.recoveryEmail.isEmpty { r.recoveryEmail = master.recoveryEmail }
                    if r.membershipTier == .none { r.membershipTier = tier }
                    if r.subscriptionMethod == .unset { r.subscriptionMethod = method }
                    if !masterExpiry.isEmpty { r.subscriptionExpiry = masterExpiry }
                }
            ) { added += 1 }
        }

        // 子号
        for entry in g.filledMemberEntries {
            let m = entry.member
            let method: EmailSubscriptionMethod = g.isMemberSubscriber(at: entry.index) ? subscriberMethod : .shared
            let memberExpiry = m.expiry.trimmingCharacters(in: .whitespacesAndNewlines)
            if upsertVaultRecord(
                email: m.email,
                type: .email,
                now: now,
                build: {
                    AccountRecord(
                        type: .email,
                        email: m.email,
                        password: m.password,
                        notes: m.note.isEmpty ? "\(sourceNote) · 子号" : m.note,
                        subscriptionMethod: method,
                        membershipTier: tier,
                        subscriptionExpiry: memberExpiry
                    )
                },
                merge: { r in
                    if r.password.isEmpty { r.password = m.password }
                    if r.membershipTier == .none { r.membershipTier = tier }
                    if r.subscriptionMethod == .unset { r.subscriptionMethod = method }
                    if !memberExpiry.isEmpty { r.subscriptionExpiry = memberExpiry }
                }
            ) { added += 1 }
        }
        return added
    }

    /// 邮箱到期日在账号库修改后，同步到家庭组里的同邮箱母号/子号
    private func propagateEmailExpiryToFamilies(email rawEmail: String, expiry: String, now: Date) {
        let key = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanExpiry = expiry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !cleanExpiry.isEmpty else { return }
        for gi in familyGroups.indices {
            var changed = false
            if familyGroups[gi].masterAccount.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key,
               familyGroups[gi].masterAccount.expiry != cleanExpiry {
                familyGroups[gi].masterAccount.expiry = cleanExpiry
                changed = true
            }
            for mi in familyGroups[gi].members.indices
            where familyGroups[gi].members[mi].email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
                && familyGroups[gi].members[mi].expiry != cleanExpiry {
                familyGroups[gi].members[mi].expiry = cleanExpiry
                changed = true
            }
            if changed { familyGroups[gi].updatedAt = now }
        }
    }

    /// 用这个 Apple ID 订阅的唯一家庭组；同时用于多个组时各组续费日可能不同，返回 nil 表示不互相同步
    private func soleGroupIndex(forAppleID rawEmail: String) -> Int? {
        let key = FamilyHierarchyIndex.normalizedEmailKey(rawEmail)
        guard !key.isEmpty else { return nil }
        let matches = familyGroups.indices.filter {
            familyGroups[$0].subscriptionSource == .appleID
                && FamilyHierarchyIndex.normalizedEmailKey(familyGroups[$0].appleID.email) == key
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Apple ID 续费日在账号库修改后，同步到它所在的家庭组
    private func propagateAppleRenewalToFamily(email: String, date: String, now: Date) {
        guard let gi = soleGroupIndex(forAppleID: email), familyGroups[gi].renewalDate != date else { return }
        familyGroups[gi].renewalDate = date
        familyGroups[gi].updatedAt = now
    }

    /// 家庭组续费日修改后，同步到账号库里的 Apple ID
    private func syncGroupRenewalToVault(groupIndex gi: Int, now: Date) {
        let group = familyGroups[gi]
        guard soleGroupIndex(forAppleID: group.appleID.email) == gi else { return }
        let key = FamilyHierarchyIndex.normalizedEmailKey(group.appleID.email)
        for i in records.indices where records[i].type == .appleID
            && FamilyHierarchyIndex.normalizedEmailKey(records[i].email) == key
            && records[i].appleRenewalDate != group.renewalDate {
            records[i].appleRenewalDate = group.renewalDate
            records[i].updatedAt = now
        }
    }

    /// 家庭组里续期后，同步到账号库同邮箱记录
    private func setVaultEmailExpiry(email rawEmail: String, expiry: String, now: Date) {
        let key = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        for i in records.indices where records[i].type == .email
            && records[i].email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
            && records[i].subscriptionExpiry != expiry {
            records[i].subscriptionExpiry = expiry
            records[i].updatedAt = now
        }
    }

    /// 跨组解析指定邮箱在家庭组中的父子角色与槽位索引（纯逻辑，供单测使用）
    nonisolated static func resolveFamilyUsages(forEmail email: String, in groups: [FamilyGroup]) -> [FamilyUsageMatch] {
        FamilyHierarchyIndex.resolve(forEmail: email, in: groups)
    }

    func familyUsages(forEmail email: String) -> [FamilyUsageMatch] {
        let key = FamilyHierarchyIndex.normalizedEmailKey(email)
        guard !key.isEmpty else { return [] }
        if familyUsageIndexCache == nil {
            familyUsageIndexCache = FamilyHierarchyIndex.build(familyGroups)
        }
        return familyUsageIndexCache?[key] ?? []
    }

    func familyUsageLabels(forEmail email: String) -> [String] {
        familyUsages(forEmail: email).map(\.displayLabel)
    }

    func isEmailInAnyFamily(_ email: String) -> Bool {
        !familyUsages(forEmail: email).isEmpty
    }

    func findRecord(byEmail email: String) -> AccountRecord? {
        let key = FamilyHierarchyIndex.normalizedEmailKey(email)
        guard !key.isEmpty else { return nil }
        if recordEmailIndexCache == nil {
            var index: [String: AccountRecord] = [:]
            for r in records {
                let k = FamilyHierarchyIndex.normalizedEmailKey(r.email)
                if !k.isEmpty && index[k] == nil {
                    index[k] = r
                }
            }
            recordEmailIndexCache = index
        }
        return recordEmailIndexCache?[key]
    }

    /// 同一邮箱可能同时存为 Apple ID 和邮箱账号，这里只取谷歌邮箱那条
    func findGoogleEmail(byEmail email: String) -> AccountRecord? {
        guard let found = findRecord(byEmail: email) else { return nil }
        if found.isGoogleEmail { return found }
        let key = FamilyHierarchyIndex.normalizedEmailKey(email)
        return records.first { $0.isGoogleEmail && FamilyHierarchyIndex.normalizedEmailKey($0.email) == key }
    }

    func appSubscriptions(forEmail email: String) -> [EmailAppSubscription] {
        let key = FamilyHierarchyIndex.normalizedEmailKey(email)
        guard !key.isEmpty else { return [] }
        if emailAppSubIndexCache == nil {
            emailAppSubIndexCache = FamilyHierarchyIndex.buildEmailAppSubscriptions(records: records, groups: familyGroups)
        }
        return emailAppSubIndexCache?[key] ?? []
    }

    /// 供「关联订阅邮箱」弹窗挑选的候选邮箱（涵盖账号库邮箱与家庭组主号，不铺开子账号，按小写去重）
    var allLinkableEmailCandidates: [(email: String, subtitle: String)] {
        var seen: [String: (email: String, subtitle: String)] = [:]
        for r in records where r.type == .email {
            let trimmed = r.email.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = FamilyHierarchyIndex.normalizedEmailKey(trimmed)
            guard !key.isEmpty, seen[key] == nil else { continue }
            let usages = familyUsages(forEmail: trimmed)
            let roleDesc = usages.first.map { "\($0.planType.rawValue)·\($0.shortRoleLabel)" } ?? RegionHelper.emailProvider(for: trimmed)
            seen[key] = (trimmed, roleDesc)
        }
        for g in familyGroups {
            let groupTitle = g.name.isEmpty ? g.planType.rawValue : g.name
            let masterTrimmed = g.masterAccount.email.trimmingCharacters(in: .whitespacesAndNewlines)
            let masterKey = FamilyHierarchyIndex.normalizedEmailKey(masterTrimmed)
            if !masterKey.isEmpty, seen[masterKey] == nil {
                seen[masterKey] = (masterTrimmed, "\(groupTitle) · 主号")
            }
        }
        return seen.values.sorted { $0.email.lowercased() < $1.email.lowercased() }
    }

    var totpSources: [(id: String, title: String, subtitle: String, secret: String)] {
        var items: [(String, String, String, String)] = []
        for r in records where r.type != .appleID && !r.effectiveTOTPSecret.isEmpty {
            items.append((
                "acc_\(r.id.uuidString)",
                r.email,
                RegionHelper.emailProvider(for: r.email) + (r.recoveryEmail.isEmpty ? "" : " · 含辅助邮箱"),
                r.effectiveTOTPSecret
            ))
        }
        for g in familyGroups where !g.masterAccount.totpSecret.isEmpty {
            let sec = TOTPGenerator.normalizeBase32(g.masterAccount.totpSecret)
            if !sec.isEmpty {
                items.append((
                    "fg_\(g.id.uuidString)",
                    g.masterAccount.email,
                    "家庭组主号（\(g.planType.rawValue)） · \(g.name)",
                    sec
                ))
            }
        }
        return items
    }

    // MARK: - Persistence & Auto Sync

    /// 同一账号在账号库和各家庭组里各有一份（Apple ID、母号、子号），把这次改动的字段带到其余各份
    @discardableResult
    private func syncAccountCopies() -> AccountCopySync.Result {
        var r = records
        var g = familyGroups
        let result = AccountCopySync.propagate(
            records: &r, groups: &g,
            previousRecords: copySyncBaseline.records, previousGroups: copySyncBaseline.groups
        )
        if !result.changedRecordIDs.isEmpty { records = r }
        if !result.changedGroupIDs.isEmpty { familyGroups = g }
        copySyncBaseline = (records, familyGroups)
        return result
    }

    /// 账号库与家庭组里填写不一致的字段
    func accountConflicts(for record: AccountRecord) -> [AccountConflict] {
        if accountConflictCache == nil {
            accountConflictCache = AccountCopySync.conflicts(records: records, groups: familyGroups)
        }
        return accountConflictCache?[AccountCopySync.conflictKey(for: record)] ?? []
    }

    func resolveAccountConflict(_ field: AccountSyncField, using option: AccountConflict.Option) {
        let before = (records, familyGroups)
        var r = records
        var g = familyGroups
        AccountCopySync.resolve(field: field, sourceToken: option.id, records: &r, groups: &g)
        records = r
        familyGroups = g
        copySyncBaseline = (records, familyGroups)
        persist()
        let touched = (Set(r.map(\.id)).filter { id in before.0.first { $0.id == id } != r.first { $0.id == id } },
                       Set(g.map(\.id)).filter { id in before.1.first { $0.id == id } != g.first { $0.id == id } })
        showToast("\(field.rawValue)已统一", action: ToastAction(title: "撤销") { [weak self] in
            guard let self else { return }
            let now = Date()
            for old in before.0 where touched.0.contains(old.id) {
                guard let i = self.records.firstIndex(where: { $0.id == old.id }) else { continue }
                self.records[i] = old
                self.records[i].updatedAt = now
            }
            for old in before.1 where touched.1.contains(old.id) {
                guard let i = self.familyGroups.firstIndex(where: { $0.id == old.id }) else { continue }
                self.familyGroups[i] = old
                self.familyGroups[i].updatedAt = now
            }
            self.copySyncBaseline = (self.records, self.familyGroups)
            self.persist()
            self.showToast("已撤销")
        })
    }

    func persist(triggerCloudSync: Bool = true) {
        syncAccountCopies()
        let db = currentDatabaseSnapshot()
        storage.saveDatabase(db)
        if triggerCloudSync {
            scheduleFileSync()
            scheduleAutoCloudSync()
        }
        scheduleReminderRefresh()
    }

    // MARK: - Toast & Clipboard

    func showToast(_ message: String, action: ToastAction? = nil) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            toastMessage = message
            toastAction = action
        }
        let seconds: UInt64 = action == nil ? 2_200_000_000 : 5_000_000_000
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                self?.toastMessage = nil
                self?.toastAction = nil
            }
        }
    }

    func performToastAction() {
        guard let action = toastAction else { return }
        toastTask?.cancel()
        withAnimation(.easeIn(duration: 0.15)) {
            toastMessage = nil
            toastAction = nil
        }
        action.handler()
    }

    func copy(_ text: String, label: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("暂无可复制的\(label)")
            return
        }
        ClipboardHelper.copy(trimmed, clearAfterSeconds: settings.clipboardClearSeconds, localOnly: settings.clipboardLocalOnly)
        if settings.clipboardClearSeconds > 0 {
            showToast("已复制\(label)（\(settings.clipboardClearSeconds)秒后自动清空）")
        } else {
            showToast("已复制\(label)")
        }
    }

    func copyLiveTOTP(secret: String) {
        guard let result = TOTPGenerator.generate(secret: secret) else {
            showToast("无效的 2FA 密钥")
            return
        }
        copy(result.code, label: "2FA 验证码 \(result.code)")
    }

    // MARK: - Accounts CRUD

    func saveAccount(_ record: AccountRecord) {
        var clean = record.sanitized
        clean.updatedAt = Date()
        if clean.type == .email {
            clean.subscriptionExpiry = ExpiryDateHelper.normalizedFull(clean.subscriptionExpiry)
            propagateEmailExpiryToFamilies(email: clean.email, expiry: clean.subscriptionExpiry, now: clean.updatedAt)
        } else {
            clean.appleRenewalDate = ExpiryDateHelper.normalizedFull(clean.appleRenewalDate)
            let previous = records.first { $0.id == clean.id }?.appleRenewalDate ?? ""
            if clean.appleRenewalDate != previous {
                propagateAppleRenewalToFamily(email: clean.email, date: clean.appleRenewalDate, now: clean.updatedAt)
            }
        }
        deletedRecordIDs.removeValue(forKey: clean.id.uuidString)
        if let idx = records.firstIndex(where: { $0.id == clean.id }) {
            clean.createdAt = records[idx].createdAt ?? clean.createdAt
            records[idx] = clean
            let synced = syncAccountCopies().changedGroupIDs.count
            showToast(synced > 0 ? "已保存，并同步到 \(synced) 个家庭组" : "已保存修改")
        } else {
            clean.createdAt = clean.createdAt ?? clean.updatedAt
            records.insert(clean, at: 0)
            showToast("已新建账号")
        }
        persist()
    }

    func updateAccountNote(accountID: UUID, note: String) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }) else { return }
        records[idx].notes = note.trimmingCharacters(in: .whitespacesAndNewlines)
        records[idx].updatedAt = Date()
        persist()
        showToast("已更新账号备注")
    }

    func deleteAccount(id: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        let removed = records.remove(at: idx)
        deletedRecordIDs[id.uuidString] = Date()
        persist()
        showToast("已删除 \(removed.email)", action: ToastAction(title: "撤销") { [weak self] in
            self?.restoreDeletedAccount(removed, at: idx)
        })
    }

    private func restoreDeletedAccount(_ record: AccountRecord, at index: Int) {
        guard !records.contains(where: { $0.id == record.id }) else { return }
        var restored = record
        restored.updatedAt = Date() // newer than the tombstone, so it also survives cloud merge
        deletedRecordIDs.removeValue(forKey: restored.id.uuidString)
        records.insert(restored, at: min(index, records.count))
        persist()
        showToast("已恢复 \(record.email)")
    }

    func togglePin(accountID: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }) else { return }
        records[idx].pinned.toggle()
        records[idx].updatedAt = Date()
        let pinned = records[idx].pinned
        persist()
        showToast(pinned ? "已置顶账号" : "已取消置顶")
    }

    func renewEmailAccount(id: UUID, months: Int = 1) {
        guard let idx = records.firstIndex(where: { $0.id == id }), records[idx].type == .email else { return }
        let now = Date()
        let original = burstOriginal(key: "email:\(id.uuidString)", current: records[idx].subscriptionExpiry)
        let next = ExpiryDateHelper.renewFromToday(records[idx].subscriptionExpiry, addingMonths: months, referenceDate: now)
        records[idx].subscriptionExpiry = next
        records[idx].updatedAt = now
        propagateEmailExpiryToFamilies(email: records[idx].email, expiry: next, now: now)
        persist()
        showToast("到期 \(next)", action: ToastAction(title: "撤销") { [weak self] in
            guard let self, let i = self.records.firstIndex(where: { $0.id == id }) else { return }
            let t = Date()
            self.records[i].subscriptionExpiry = original
            self.records[i].updatedAt = t
            self.propagateEmailExpiryToFamilies(email: self.records[i].email, expiry: original, now: t)
            self.renewBurst = nil
            self.persist()
            self.showToast(original.isEmpty ? "已撤销，恢复为未设日期" : "已撤销，恢复为 \(original)")
        })
    }

    /// Apple ID 已续费：续费日顺延，并同步到所在家庭组
    func renewAppleAccount(id: UUID, months: Int = 1) {
        guard let idx = records.firstIndex(where: { $0.id == id }), records[idx].type == .appleID else { return }
        let now = Date()
        let original = burstOriginal(key: "apple:\(id.uuidString)", current: records[idx].appleRenewalDate)
        let next = ExpiryDateHelper.renewFromToday(records[idx].appleRenewalDate, addingMonths: months, referenceDate: now)
        records[idx].appleRenewalDate = next
        records[idx].updatedAt = now
        propagateAppleRenewalToFamily(email: records[idx].email, date: next, now: now)
        persist()
        showToast("下次续费日：\(next)", action: ToastAction(title: "撤销") { [weak self] in
            guard let self, let i = self.records.firstIndex(where: { $0.id == id }) else { return }
            let t = Date()
            self.records[i].appleRenewalDate = original
            self.records[i].updatedAt = t
            self.propagateAppleRenewalToFamily(email: self.records[i].email, date: original, now: t)
            self.renewBurst = nil
            self.persist()
            self.showToast(original.isEmpty ? "已撤销，恢复为未设日期" : "已撤销，恢复为 \(original)")
        })
    }

    /// 点一下「未售 / 已售」标签即切换
    func toggleSaleStatus(accountID: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }), records[idx].type == .email else { return }
        let old = records[idx].saleStatus
        let new: EmailSaleStatus = old == .sold ? .unsold : .sold
        records[idx].saleStatus = new
        records[idx].updatedAt = Date()
        persist()
        showToast("已标记为「\(new.rawValue)」", action: ToastAction(title: "撤销") { [weak self] in
            guard let self, let i = self.records.firstIndex(where: { $0.id == accountID }) else { return }
            self.records[i].saleStatus = old
            self.records[i].updatedAt = Date()
            self.persist()
            self.showToast("已恢复为「\(old.rawValue)」")
        })
    }

    /// 同一个日期 5 秒内连续点按视为一次连续续期：撤销时回到第一次点之前
    private func burstOriginal(key: String, current: String) -> String {
        let now = Date()
        if let b = renewBurst, b.key == key, now.timeIntervalSince(b.at) < 5 {
            renewBurst = (key, b.original, now)
            return b.original
        }
        renewBurst = (key, current, now)
        return current
    }

    func importAccounts(_ incoming: [AccountRecord], strategy: DuplicateImportStrategy) -> (added: Int, updated: Int, skipped: Int) {
        var added = 0
        var updated = 0
        var skipped = 0

        for item in incoming {
            var clean = item.sanitized
            clean.updatedAt = Date()
            if clean.type == .email {
                clean.subscriptionExpiry = ExpiryDateHelper.normalizedFull(clean.subscriptionExpiry)
            } else {
                clean.appleRenewalDate = ExpiryDateHelper.normalizedFull(clean.appleRenewalDate)
            }
            guard !clean.email.isEmpty || !clean.password.isEmpty else {
                skipped += 1
                continue
            }

            if let existingIdx = records.firstIndex(where: { $0.email.lowercased() == clean.email.lowercased() && !clean.email.isEmpty }) {
                switch strategy {
                case .skip:
                    skipped += 1
                case .overwrite:
                    clean.id = records[existingIdx].id
                    clean.createdAt = records[existingIdx].createdAt ?? clean.updatedAt
                    clean.pinned = records[existingIdx].pinned
                    if clean.notes.isEmpty {
                        clean.notes = records[existingIdx].notes
                    }
                    if clean.type == .email {
                        if clean.nurtureEndAt == nil { clean.nurtureEndAt = records[existingIdx].nurtureEndAt }
                        if clean.nurtureDevice == nil { clean.nurtureDevice = records[existingIdx].nurtureDevice }
                        if clean.nurtureApps.isEmpty { clean.nurtureApps = records[existingIdx].nurtureApps }
                        if clean.offerEligibility == .unset { clean.offerEligibility = records[existingIdx].offerEligibility }
                    }
                    if clean.type == .appleID {
                        // 导入内容里没写的字段保留原值，否则空白会被当成清除并同步到家庭组
                        if clean.password.isEmpty { clean.password = records[existingIdx].password }
                        if clean.birthday.isEmpty { clean.birthday = records[existingIdx].birthday }
                        if clean.region.isEmpty { clean.region = records[existingIdx].region }
                        if clean.securityQuestions.allSatisfy({ $0.answer.isEmpty }) {
                            clean.securityQuestions = records[existingIdx].securityQuestions
                        }
                        if clean.appleRenewalDate.isEmpty {
                            clean.appleRenewalDate = records[existingIdx].appleRenewalDate
                        }
                        if clean.cooldownEndAt == nil {
                            clean.cooldownEndAt = records[existingIdx].cooldownEndAt
                        }
                        if clean.subscribedApps.isEmpty {
                            clean.subscribedApps = records[existingIdx].subscribedApps
                        }
                        if clean.balanceAmount.isEmpty {
                            clean.balanceAmount = records[existingIdx].balanceAmount
                            clean.balanceCurrency = records[existingIdx].balanceCurrency
                        }
                        if clean.subscribedAppEmails.isEmpty {
                            clean.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(
                                records[existingIdx].subscribedAppEmails,
                                allowedApps: clean.subscribedApps
                            )
                        }
                    }
                    deletedRecordIDs.removeValue(forKey: clean.id.uuidString)
                    records[existingIdx] = clean
                    if clean.type == .appleID, !clean.appleRenewalDate.isEmpty {
                        propagateAppleRenewalToFamily(email: clean.email, date: clean.appleRenewalDate, now: clean.updatedAt)
                    }
                    updated += 1
                case .keepBoth:
                    clean.id = UUID()
                    clean.createdAt = clean.updatedAt
                    records.insert(clean, at: 0)
                    added += 1
                }
            } else {
                if records.contains(where: { $0.id == clean.id }) {
                    clean.id = UUID()
                }
                deletedRecordIDs.removeValue(forKey: clean.id.uuidString)
                clean.createdAt = clean.createdAt ?? clean.updatedAt
                records.insert(clean, at: 0)
                added += 1
            }
        }
        persist()
        return (added, updated, skipped)
    }

    // MARK: - Family Groups CRUD & Quick Assembly

    func saveFamilyGroup(_ group: FamilyGroup) {
        var clean = normalizedFamilyDates(group, now: Date())
        clean.updatedAt = Date()
        clean.masterAccount.totpSecret = TOTPGenerator.normalizeBase32(clean.masterAccount.totpSecret)
        if clean.subscriptionSource == .appleID, let app = clean.resolvedSubscribedApp {
            clean.appleID.subscribedApps = SubscribedApp.normalized(clean.appleID.subscribedApps + [app])
            let subEmail = clean.resolvedSubscriberEmail
            if !subEmail.isEmpty {
                clean.appleID.subscribedAppEmails[app.rawValue] = subEmail
            }
            mergeGroupAppIntoVaultAppleID(appleEmail: clean.appleID.email, app: app, subscriberEmail: subEmail, now: clean.updatedAt)
        }
        deletedFamilyGroupIDs.removeValue(forKey: clean.id.uuidString)
        let addedToVault: Int
        if let idx = familyGroups.firstIndex(where: { $0.id == clean.id }) {
            let previousRenewal = familyGroups[idx].renewalDate
            familyGroups[idx] = clean
            addedToVault = syncFamilyAccountsIntoVault(clean, now: clean.updatedAt)
            if clean.renewalDate != previousRenewal { syncGroupRenewalToVault(groupIndex: idx, now: clean.updatedAt) }
            let synced = syncAccountCopies()
            if addedToVault > 0 {
                showToast("已更新家庭组，并加入账号库 \(addedToVault) 个")
            } else {
                showToast(synced.isEmpty ? "已更新家庭组" : "已更新家庭组，账号库已同步")
            }
        } else {
            familyGroups.insert(clean, at: 0)
            addedToVault = syncFamilyAccountsIntoVault(clean, now: clean.updatedAt)
            showToast(addedToVault > 0 ? "已创建家庭组，并加入账号库 \(addedToVault) 个" : "已创建家庭组")
        }
        persist()
    }

    private func mergeGroupAppIntoVaultAppleID(appleEmail: String, app: SubscribedApp, subscriberEmail: String, now: Date) {
        let appleKey = appleEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !appleKey.isEmpty else { return }
        for i in records.indices where records[i].type == .appleID
            && records[i].email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == appleKey {
            records[i].subscribedApps = SubscribedApp.normalized(records[i].subscribedApps + [app])
            if !subscriberEmail.isEmpty {
                records[i].subscribedAppEmails[app.rawValue] = subscriberEmail
            }
            records[i].updatedAt = now
        }
    }

    func deleteFamilyGroup(id: UUID) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == id }) else { return }
        let removed = familyGroups.remove(at: idx)
        deletedFamilyGroupIDs[id.uuidString] = Date()
        persist()
        let title = removed.name.isEmpty ? "家庭组" : removed.name
        showToast("已删除「\(title)」", action: ToastAction(title: "撤销") { [weak self] in
            self?.restoreDeletedFamilyGroup(removed, at: idx)
        })
    }

    private func restoreDeletedFamilyGroup(_ group: FamilyGroup, at index: Int) {
        guard !familyGroups.contains(where: { $0.id == group.id }) else { return }
        var restored = group
        restored.updatedAt = Date()
        deletedFamilyGroupIDs.removeValue(forKey: restored.id.uuidString)
        familyGroups.insert(restored, at: min(index, familyGroups.count))
        persist()
        showToast("已恢复「\(group.name.isEmpty ? "家庭组" : group.name)」")
    }

    func toggleFamilyPin(groupID: UUID) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].pinned.toggle()
        familyGroups[idx].updatedAt = Date()
        let pinned = familyGroups[idx].pinned
        persist()
        showToast(pinned ? "已置顶家庭组" : "已取消置顶")
    }

    func updateFamilyGroupNote(groupID: UUID, note: String) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].notes = note.trimmingCharacters(in: .whitespacesAndNewlines)
        familyGroups[idx].updatedAt = Date()
        persist()
        showToast("已更新家庭组备注")
    }

    func updateFamilyAppleNote(groupID: UUID, note: String) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].appleID.notes = note.trimmingCharacters(in: .whitespacesAndNewlines)
        familyGroups[idx].updatedAt = Date()
        persist()
        showToast("已更新 Apple ID 备注")
    }

    func updateFamilyMasterNote(groupID: UUID, note: String) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].masterAccount.notes = note.trimmingCharacters(in: .whitespacesAndNewlines)
        familyGroups[idx].updatedAt = Date()
        persist()
        showToast("已更新主账号备注")
    }

    func updateFamilyMemberNote(groupID: UUID, memberIndex: Int, note: String) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }),
              familyGroups[gIdx].members.indices.contains(memberIndex) else { return }
        familyGroups[gIdx].members[memberIndex].note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        familyGroups[gIdx].updatedAt = Date()
        persist()
        showToast("已更新子账号备注")
    }

    func setFamilySubscriber(groupID: UUID, email: String) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        familyGroups[idx].subscriberEmail = cleanEmail
        if familyGroups[idx].subscriptionSource == .appleID,
           let app = familyGroups[idx].resolvedSubscribedApp,
           !cleanEmail.isEmpty {
            familyGroups[idx].appleID.subscribedAppEmails[app.rawValue] = cleanEmail
            mergeGroupAppIntoVaultAppleID(
                appleEmail: familyGroups[idx].appleID.email,
                app: app,
                subscriberEmail: cleanEmail,
                now: Date()
            )
        }
        familyGroups[idx].updatedAt = Date()
        persist()
        showToast("已设为订阅会员号")
    }

    func setFamilySubscribedApp(groupID: UUID, app: SubscribedApp?) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].subscribedApp = app
        if familyGroups[idx].subscriptionSource == .appleID, let app {
            familyGroups[idx].appleID.subscribedApps = SubscribedApp.normalized(familyGroups[idx].appleID.subscribedApps + [app])
            let subEmail = familyGroups[idx].resolvedSubscriberEmail
            if !subEmail.isEmpty {
                familyGroups[idx].appleID.subscribedAppEmails[app.rawValue] = subEmail
            }
            mergeGroupAppIntoVaultAppleID(
                appleEmail: familyGroups[idx].appleID.email,
                app: app,
                subscriberEmail: subEmail,
                now: Date()
            )
        }
        familyGroups[idx].updatedAt = Date()
        persist()
        if let app {
            showToast("本家庭组订阅 App 已设为 \(app.rawValue)")
        } else {
            showToast("已清除本家庭组订阅 App")
        }
    }

    func assignAccountAsFamilyAppleID(_ record: AccountRecord, toGroupID groupID: UUID) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].appleID = FamilyAppleID(
            email: record.email,
            password: record.password,
            securityQuestions: record.securityQuestions,
            birthday: record.birthday,
            region: record.region,
            cooldownEndAt: record.cooldownEndAt ?? familyGroups[idx].appleID.cooldownEndAt,
            notes: record.notes,
            subscribedApps: record.subscribedApps,
            balanceAmount: record.balanceAmount,
            balanceCurrency: record.balanceCurrency,
            subscribedAppEmails: record.subscribedAppEmails
        )
        if familyGroups[idx].renewalDate.isEmpty { familyGroups[idx].renewalDate = record.appleRenewalDate }
        familyGroups[idx].updatedAt = Date()
        syncGroupRenewalToVault(groupIndex: idx, now: familyGroups[idx].updatedAt)
        persist()
        showToast("已设为「\(familyGroups[idx].name)」的订阅 Apple ID")
    }

    func assignAccountAsFamilyMaster(_ record: AccountRecord, toGroupID groupID: UUID, expiry: String = "") {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let finalExpiry = expiry.trimmingCharacters(in: .whitespacesAndNewlines)
        familyGroups[idx].masterAccount = FamilyMasterAccount(
            email: record.email,
            password: record.password,
            totpSecret: record.effectiveTOTPSecret,
            recoveryEmail: record.effectiveRecoveryEmail,
            expiry: finalExpiry.isEmpty ? familyGroups[idx].masterAccount.expiry : finalExpiry,
            notes: record.notes
        )
        familyGroups[idx].updatedAt = Date()
        persist()
        showToast("已设为「\(familyGroups[idx].name)」的会员主账号")
    }

    func assignAccountAsFamilyMember(_ record: AccountRecord, toGroupID groupID: UUID, expiry: String = "", note: String = "") {
        guard familyGroups.contains(where: { $0.id == groupID }) else { return }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanExpiry = expiry.trimmingCharacters(in: .whitespacesAndNewlines)
        let member = FamilyMember(
            email: record.email,
            expiry: cleanExpiry.isEmpty ? record.subscriptionExpiry : cleanExpiry,
            password: record.password,
            note: cleanNote.isEmpty ? record.notes : cleanNote
        )
        quickAddSubAccountsToFamily(groupID: groupID, members: [member])
    }

    func quickAddSubAccountsToFamily(groupID: UUID, members incoming: [FamilyMember]) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }), !incoming.isEmpty else { return }
        var addedCount = 0
        for m in incoming {
            let em = m.email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !em.isEmpty else { continue }
            if let emptySlotIdx = familyGroups[idx].members.firstIndex(where: { $0.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                familyGroups[idx].members[emptySlotIdx] = m
            } else {
                familyGroups[idx].members.append(m)
            }
            addedCount += 1
        }
        if familyGroups[idx].members.count > familyGroups[idx].maxMembers {
            familyGroups[idx].maxMembers = familyGroups[idx].members.count
        }
        familyGroups[idx] = normalizedFamilyDates(familyGroups[idx], now: Date())
        familyGroups[idx].updatedAt = Date()
        syncFamilyAccountsIntoVault(familyGroups[idx], now: familyGroups[idx].updatedAt)
        persist()
        showToast("已加入 \(addedCount) 个子账号到「\(familyGroups[idx].name)」")
    }

    func removeFamilyMember(groupID: UUID, memberIndex: Int) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }),
              familyGroups[gIdx].members.indices.contains(memberIndex) else { return }
        let groupID = familyGroups[gIdx].id
        let removed = familyGroups[gIdx].members.remove(at: memberIndex)
        familyGroups[gIdx].updatedAt = Date()
        persist()
        showToast("已移除子账号 \(removed.email)", action: ToastAction(title: "撤销") { [weak self] in
            guard let self,
                  let g = self.familyGroups.firstIndex(where: { $0.id == groupID }),
                  !self.familyGroups[g].members.contains(where: { $0.id == removed.id }) else { return }
            let pos = min(memberIndex, self.familyGroups[g].members.count)
            self.familyGroups[g].members.insert(removed, at: pos)
            self.familyGroups[g].updatedAt = Date()
            self.persist()
            self.showToast("已恢复子账号 \(removed.email)")
        })
    }

    func renewFamilyMember(groupID: UUID, memberIndex: Int, months: Int = 1) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }),
              familyGroups[gIdx].members.indices.contains(memberIndex) else { return }
        let now = Date()
        let memberID = familyGroups[gIdx].members[memberIndex].id
        let original = burstOriginal(key: "member:\(memberID.uuidString)", current: familyGroups[gIdx].members[memberIndex].expiry)
        let next = ExpiryDateHelper.renewFromToday(familyGroups[gIdx].members[memberIndex].expiry, addingMonths: months, referenceDate: now)
        familyGroups[gIdx].members[memberIndex].expiry = next
        familyGroups[gIdx].updatedAt = now
        setVaultEmailExpiry(email: familyGroups[gIdx].members[memberIndex].email, expiry: next, now: now)
        persist()
        showToast("子账号 #\(memberIndex + 1) 到期 \(next)", action: ToastAction(title: "撤销") { [weak self] in
            guard let self,
                  let g = self.familyGroups.firstIndex(where: { $0.id == groupID }),
                  let m = self.familyGroups[g].members.firstIndex(where: { $0.id == memberID }) else { return }
            let t = Date()
            self.familyGroups[g].members[m].expiry = original
            self.familyGroups[g].updatedAt = t
            self.setVaultEmailExpiry(email: self.familyGroups[g].members[m].email, expiry: original, now: t)
            self.renewBurst = nil
            self.persist()
            self.showToast(original.isEmpty ? "已撤销，恢复为未设日期" : "已撤销，恢复为 \(original)")
        })
    }

    func renewFamilyMaster(groupID: UUID, months: Int = 1) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let now = Date()
        let original = burstOriginal(key: "master:\(groupID.uuidString)", current: familyGroups[gIdx].masterAccount.expiry)
        let next = ExpiryDateHelper.renewFromToday(familyGroups[gIdx].masterAccount.expiry, addingMonths: months, referenceDate: now)
        familyGroups[gIdx].masterAccount.expiry = next
        familyGroups[gIdx].updatedAt = now
        setVaultEmailExpiry(email: familyGroups[gIdx].masterAccount.email, expiry: next, now: now)
        persist()
        showToast("母号到期 \(next)", action: ToastAction(title: "撤销") { [weak self] in
            guard let self, let g = self.familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
            let t = Date()
            self.familyGroups[g].masterAccount.expiry = original
            self.familyGroups[g].updatedAt = t
            self.setVaultEmailExpiry(email: self.familyGroups[g].masterAccount.email, expiry: original, now: t)
            self.renewBurst = nil
            self.persist()
            self.showToast(original.isEmpty ? "已撤销，恢复为未设日期" : "已撤销，恢复为 \(original)")
        })
    }

    /// 家庭组订阅续费日顺延（Apple ID / 卡自动续费后确认）
    func renewFamilyGroupSubscription(groupID: UUID, months: Int = 1) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let now = Date()
        let original = burstOriginal(key: "renewal:\(groupID.uuidString)", current: familyGroups[gIdx].renewalDate)
        let next = ExpiryDateHelper.renewFromToday(familyGroups[gIdx].renewalDate, addingMonths: months, referenceDate: now)
        familyGroups[gIdx].renewalDate = next
        familyGroups[gIdx].updatedAt = now
        syncGroupRenewalToVault(groupIndex: gIdx, now: now)
        persist()
        showToast("下次订阅续费日：\(next)", action: ToastAction(title: "撤销") { [weak self] in
            guard let self, let g = self.familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
            self.familyGroups[g].renewalDate = original
            self.familyGroups[g].updatedAt = Date()
            self.syncGroupRenewalToVault(groupIndex: g, now: self.familyGroups[g].updatedAt)
            self.renewBurst = nil
            self.persist()
            self.showToast(original.isEmpty ? "已撤销" : "已撤销，恢复为 \(original)")
        })
    }

    // MARK: - Apple ID 72h Purchase Cooldown Timer

    func startOrResetAccountCooldown72h(accountID: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }),
              records[idx].type == .appleID else { return }
        let wasActive = records[idx].cooldownEndAt != nil
        let target = Cooldown72hHelper.newTargetDate()
        records[idx].cooldownEndAt = target
        records[idx].updatedAt = Date()
        persist()
        let info = Cooldown72hHelper.evaluate(endAt: target)
        showToast(wasActive ? "已重置 72h 倒计时（\(info.unlockTimeText) 开放）" : "已开始 72h 限购倒计时（\(info.unlockTimeText) 开放）")
    }

    func clearAccountCooldown72h(accountID: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }) else { return }
        records[idx].cooldownEndAt = nil
        records[idx].updatedAt = Date()
        persist()
        showToast("已清除 72h 倒计时")
    }

    func adjustAccountCooldown72h(accountID: UUID, byHours hours: Int) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }),
              records[idx].type == .appleID else { return }
        let now = Date()
        let maxDate = now.addingTimeInterval(Cooldown72hHelper.durationSeconds)
        let target = Cooldown72hHelper.adjusted(endAt: records[idx].cooldownEndAt, byHours: hours, now: now)
        records[idx].cooldownEndAt = target
        records[idx].updatedAt = now
        persist()
        let info = Cooldown72hHelper.evaluate(endAt: target, now: now)
        if hours > 0 && target >= maxDate.addingTimeInterval(-1) {
            showToast("已到 72h 上限（\(info.unlockTimeText) 开放）")
        } else {
            let sign = hours > 0 ? "+" : ""
            showToast("倒计时已调整 \(sign)\(hours)h · \(info.unlockTimeText) 开放")
        }
    }

    // MARK: - 谷歌邮箱 72h 养号与订阅优惠资格

    private func updateGoogleEmail(accountID: UUID, toast: String, _ change: (inout AccountRecord) -> Void) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }),
              records[idx].isGoogleEmail else { return }
        change(&records[idx])
        records[idx].updatedAt = Date()
        persist()
        showToast(toast)
    }

    func startOrResetNurture72h(accountID: UUID) {
        let wasActive = records.first { $0.id == accountID }?.nurtureEndAt != nil
        let target = NurtureHelper.newTargetDate()
        let info = Cooldown72hHelper.evaluate(endAt: target)
        updateGoogleEmail(accountID: accountID, toast: "\(wasActive ? "已重新开始" : "已开始") 7 天养号（\(info.unlockTimeText) 完成）") {
            $0.nurtureEndAt = target
        }
    }

    func clearNurture72h(accountID: UUID) {
        updateGoogleEmail(accountID: accountID, toast: "已清除养号倒计时") { $0.nurtureEndAt = nil }
    }

    func adjustNurture72h(accountID: UUID, byHours hours: Int) {
        guard let current = records.first(where: { $0.id == accountID }) else { return }
        let target = NurtureHelper.adjusted(endAt: current.nurtureEndAt, byHours: hours)
        let info = Cooldown72hHelper.evaluate(endAt: target)
        let step = abs(hours) % 24 == 0 ? "\(abs(hours) / 24)天" : "\(abs(hours))h"
        updateGoogleEmail(accountID: accountID, toast: "养号已调整 \(hours > 0 ? "+" : "-")\(step) · \(info.unlockTimeText) 完成") {
            $0.nurtureEndAt = target
        }
    }

    func setNurtureDevice(accountID: UUID, device: NurtureDevice?) {
        updateGoogleEmail(accountID: accountID, toast: device.map { "养号设备：\($0.rawValue)" } ?? "已取消养号设备") {
            $0.nurtureDevice = device
        }
    }

    func setOfferEligibility(accountID: UUID, _ offer: EmailOfferEligibility) {
        updateGoogleEmail(accountID: accountID, toast: "订阅资格：\(offer.rawValue)") { $0.offerEligibility = offer }
    }

    /// 传空数组恢复为自动跟随订阅 App
    func setNurtureApps(accountID: UUID, apps: [SubscribedApp]) {
        let clean = SubscribedApp.normalized(apps)
        updateGoogleEmail(accountID: accountID, toast: clean.isEmpty ? "养号 App 已跟随订阅" : "养号 App：\(SubscribedApp.joined(clean))") {
            $0.nurtureApps = clean
        }
    }

    func startOrResetFamilyCooldown72h(groupID: UUID) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let wasActive = familyGroups[idx].appleID.cooldownEndAt != nil
        let target = Cooldown72hHelper.newTargetDate()
        familyGroups[idx].appleID.cooldownEndAt = target
        familyGroups[idx].updatedAt = Date()
        persist()
        let info = Cooldown72hHelper.evaluate(endAt: target)
        showToast(wasActive ? "已重置 72h 倒计时（\(info.unlockTimeText) 开放）" : "已开始 72h 限购倒计时（\(info.unlockTimeText) 开放）")
    }

    func clearFamilyCooldown72h(groupID: UUID) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        familyGroups[idx].appleID.cooldownEndAt = nil
        familyGroups[idx].updatedAt = Date()
        persist()
        showToast("已清除 72h 倒计时")
    }

    func adjustFamilyCooldown72h(groupID: UUID, byHours hours: Int) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let now = Date()
        let maxDate = now.addingTimeInterval(Cooldown72hHelper.durationSeconds)
        let target = Cooldown72hHelper.adjusted(endAt: familyGroups[idx].appleID.cooldownEndAt, byHours: hours, now: now)
        familyGroups[idx].appleID.cooldownEndAt = target
        familyGroups[idx].updatedAt = now
        persist()
        let info = Cooldown72hHelper.evaluate(endAt: target, now: now)
        if hours > 0 && target >= maxDate.addingTimeInterval(-1) {
            showToast("已到 72h 上限（\(info.unlockTimeText) 开放）")
        } else {
            let sign = hours > 0 ? "+" : ""
            showToast("倒计时已调整 \(sign)\(hours)h · \(info.unlockTimeText) 开放")
        }
    }

    // MARK: - Apple ID Subscribed App ↔ Email Linking

    func linkAccountSubscribedApp(accountID: UUID, app: SubscribedApp, toEmail rawEmail: String?) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }),
              records[idx].type == .appleID else { return }
        let appleEmailKey = FamilyHierarchyIndex.normalizedEmailKey(records[idx].email)
        let cleanEmail = rawEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let now = Date()

        if cleanEmail.isEmpty {
            records[idx].subscribedAppEmails.removeValue(forKey: app.rawValue)
            records[idx].updatedAt = now
            syncAppLinkToPeerAppleIDs(appleEmailKey: appleEmailKey, app: app, linkedEmail: nil, now: now)
            persist()
            showToast("已解除 \(app.rawValue) 的邮箱关联")
        } else {
            if !records[idx].subscribedApps.contains(app) {
                records[idx].subscribedApps = SubscribedApp.normalized(records[idx].subscribedApps + [app])
            }
            records[idx].subscribedAppEmails[app.rawValue] = cleanEmail
            records[idx].updatedAt = now
            syncAppLinkToPeerAppleIDs(appleEmailKey: appleEmailKey, app: app, linkedEmail: cleanEmail, now: now)
            markEmailSubscriptionMethodIfUnset(cleanEmail, now: now)
            persist()
            showToast("已将 \(app.rawValue) 关联至 \(cleanEmail)")
        }
    }

    func linkFamilySubscribedApp(groupID: UUID, app: SubscribedApp, toEmail rawEmail: String?) {
        guard let idx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let appleEmailKey = FamilyHierarchyIndex.normalizedEmailKey(familyGroups[idx].appleID.email)
        let cleanEmail = rawEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let now = Date()

        if cleanEmail.isEmpty {
            familyGroups[idx].appleID.subscribedAppEmails.removeValue(forKey: app.rawValue)
            familyGroups[idx].updatedAt = now
            syncAppLinkToPeerAppleIDs(appleEmailKey: appleEmailKey, app: app, linkedEmail: nil, now: now)
            persist()
            showToast("已解除 \(app.rawValue) 的邮箱关联")
        } else {
            if !familyGroups[idx].appleID.subscribedApps.contains(app) {
                familyGroups[idx].appleID.subscribedApps = SubscribedApp.normalized(familyGroups[idx].appleID.subscribedApps + [app])
            }
            familyGroups[idx].appleID.subscribedAppEmails[app.rawValue] = cleanEmail
            familyGroups[idx].updatedAt = now
            syncAppLinkToPeerAppleIDs(appleEmailKey: appleEmailKey, app: app, linkedEmail: cleanEmail, now: now)
            markEmailSubscriptionMethodIfUnset(cleanEmail, now: now)
            persist()
            showToast("已将 \(app.rawValue) 关联至 \(cleanEmail)")
        }
    }

    /// 若同邮箱的 Apple ID 同时存在于账号库与家庭组，同步关联映射
    private func syncAppLinkToPeerAppleIDs(appleEmailKey: String, app: SubscribedApp, linkedEmail: String?, now: Date) {
        guard !appleEmailKey.isEmpty else { return }
        for i in records.indices where records[i].type == .appleID
            && FamilyHierarchyIndex.normalizedEmailKey(records[i].email) == appleEmailKey {
            if let linkedEmail {
                if !records[i].subscribedApps.contains(app) {
                    records[i].subscribedApps = SubscribedApp.normalized(records[i].subscribedApps + [app])
                }
                records[i].subscribedAppEmails[app.rawValue] = linkedEmail
            } else {
                records[i].subscribedAppEmails.removeValue(forKey: app.rawValue)
            }
            records[i].updatedAt = now
        }
        for i in familyGroups.indices
            where FamilyHierarchyIndex.normalizedEmailKey(familyGroups[i].appleID.email) == appleEmailKey {
            if let linkedEmail {
                if !familyGroups[i].appleID.subscribedApps.contains(app) {
                    familyGroups[i].appleID.subscribedApps = SubscribedApp.normalized(familyGroups[i].appleID.subscribedApps + [app])
                }
                familyGroups[i].appleID.subscribedAppEmails[app.rawValue] = linkedEmail
            } else {
                familyGroups[i].appleID.subscribedAppEmails.removeValue(forKey: app.rawValue)
            }
            familyGroups[i].updatedAt = now
        }
    }

    private func markEmailSubscriptionMethodIfUnset(_ email: String, now: Date) {
        let key = FamilyHierarchyIndex.normalizedEmailKey(email)
        guard !key.isEmpty else { return }
        for i in records.indices where records[i].type == .email
            && FamilyHierarchyIndex.normalizedEmailKey(records[i].email) == key
            && records[i].subscriptionMethod == .unset {
            records[i].subscriptionMethod = .appleID
            records[i].updatedAt = now
        }
    }

    func importFamilyGroups(_ incoming: [FamilyGroup]) -> Int {
        var added = 0
        let now = Date()
        for var g in incoming {
            g = normalizedFamilyDates(g, now: now)
            g.updatedAt = now
            if let existingIdx = familyGroups.firstIndex(where: {
                !$0.appleID.email.isEmpty
                && $0.appleID.email.lowercased() == g.appleID.email.lowercased()
                && $0.masterAccount.email.lowercased() == g.masterAccount.email.lowercased()
            }) {
                g.id = familyGroups[existingIdx].id
                let oldApple = familyGroups[existingIdx].appleID
                if g.appleID.password.isEmpty { g.appleID.password = oldApple.password }
                if g.appleID.birthday.isEmpty { g.appleID.birthday = oldApple.birthday }
                if g.appleID.region.isEmpty { g.appleID.region = oldApple.region }
                if g.appleID.securityQuestions.allSatisfy({ $0.answer.isEmpty }) {
                    g.appleID.securityQuestions = oldApple.securityQuestions
                }
                if g.appleID.cooldownEndAt == nil {
                    g.appleID.cooldownEndAt = familyGroups[existingIdx].appleID.cooldownEndAt
                }
                if g.appleID.subscribedApps.isEmpty {
                    g.appleID.subscribedApps = familyGroups[existingIdx].appleID.subscribedApps
                }
                if g.appleID.balanceAmount.isEmpty {
                    g.appleID.balanceAmount = familyGroups[existingIdx].appleID.balanceAmount
                    g.appleID.balanceCurrency = familyGroups[existingIdx].appleID.balanceCurrency
                }
                if g.appleID.subscribedAppEmails.isEmpty {
                    g.appleID.subscribedAppEmails = SubscribedApp.sanitizeEmailMap(
                        familyGroups[existingIdx].appleID.subscribedAppEmails,
                        allowedApps: g.appleID.subscribedApps
                    )
                }
                if g.notes.isEmpty {
                    g.notes = familyGroups[existingIdx].notes
                }
                deletedFamilyGroupIDs.removeValue(forKey: g.id.uuidString)
                familyGroups[existingIdx] = g
            } else {
                if familyGroups.contains(where: { $0.id == g.id }) {
                    g.id = UUID()
                }
                deletedFamilyGroupIDs.removeValue(forKey: g.id.uuidString)
                familyGroups.insert(g, at: 0)
            }
            syncFamilyAccountsIntoVault(g, now: now)
            added += 1
        }
        persist()
        return added
    }

    // MARK: - Full Backup Export / Restore (Upgrade & Device Migration)

    func exportFullBackupData(password: String?) throws -> Data {
        try VaultBackupCodec.exportBackup(database: currentDatabaseSnapshot(), password: password)
    }

    func restoreFromBackupDatabase(_ incoming: VaultDatabase, replaceExisting: Bool) {
        if replaceExisting {
            self.records = incoming.records.map { $0.sanitized }
            self.familyGroups = incoming.familyGroups
            self.deletedRecordIDs = incoming.deletedRecordIDs
            self.deletedFamilyGroupIDs = incoming.deletedFamilyGroupIDs
            self.reminderDismissals = incoming.reminderDismissals
            self.copySyncBaseline = (records, familyGroups)
            persist()
            showToast("已覆盖恢复：家庭组 \(familyGroups.count) 组 · 账号 \(records.count) 条")
        } else {
            let accRes = incoming.records.isEmpty ? (0, 0, 0) : importAccounts(incoming.records, strategy: .overwrite)
            let fgCount = incoming.familyGroups.isEmpty ? 0 : importFamilyGroups(incoming.familyGroups)
            showToast("已合并恢复：家庭组 \(fgCount) 组 · 账号新增 \(accRes.0) / 更新 \(accRes.1) 条")
        }
    }

    // MARK: - Files App Cloud Drive Sync (Zero Special Entitlements)

    // Mac 沙盒只认带安全作用域的书签；iPhone 上用普通书签即可
    #if targetEnvironment(macCatalyst)
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = .withSecurityScope
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = .withSecurityScope
    #else
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = .minimalBookmark
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = []
    #endif

    func bindSyncFile(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let bookmarkData = try url.bookmarkData(options: Self.bookmarkCreationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey)
            boundSyncFileName = url.lastPathComponent
            settings.syncFormat = url.pathExtension.lowercased() == "csv" ? .csv : .xlsx
            // New file → no shared history yet. The first sync only adds rows the phone doesn't have.
            settings.fileSyncBaseline = [:]
            persist(triggerCloudSync: false)
            Task { await performFileSync(userInitiated: true) }
        } catch {
            showToast("绑定网盘文件失败：\(error.localizedDescription)")
        }
    }

    func syncWithBoundFile() {
        guard boundSyncFileName != nil else {
            showToast("请先绑定 iCloud Drive / OneDrive 里的 Excel 文件")
            return
        }
        Task { await performFileSync(userInitiated: true) }
    }

    /// Called whenever the sync format changes: old fingerprints no longer describe the file.
    func syncFormatDidChange() {
        settings.fileSyncBaseline = [:]
        persist(triggerCloudSync: false)
        if boundSyncFileName != nil && settings.autoSyncEnabled {
            scheduleFileSync(delaySeconds: 0.3)
        }
    }

    /// Debounced background sync with the bound file (read → 3-way merge → write).
    func scheduleFileSync(delaySeconds: Double = 1.5) {
        guard settings.autoSyncEnabled, boundSyncFileName != nil else { return }
        fileSyncTask?.cancel()
        fileSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.performFileSync(userInitiated: false)
        }
    }

    func performFileSync(userInitiated: Bool) async {
        guard let url = resolveBoundURL() else {
            if userInitiated { showToast("请先绑定 iCloud Drive / OneDrive 里的 Excel 文件") }
            return
        }
        if fileSyncRunning {
            fileSyncPendingRerun = true
            return
        }
        fileSyncRunning = true
        isFileSyncing = true
        defer {
            fileSyncRunning = false
            isFileSyncing = false
            if fileSyncPendingRerun {
                fileSyncPendingRerun = false
                scheduleFileSync(delaySeconds: 0.5)
            }
        }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension
        do {
            // 1. Read + parse off the main thread.
            let parsed: (ExcelImportResult?, Date?, Data?) = try await Task.detached(priority: .utility) { () async throws -> (ExcelImportResult?, Date?, Data?) in
                let read = try BoundFileIO.read(url: url)
                guard let data = read.data, !data.isEmpty else { return (nil, read.modifiedAt, nil) }
                let imported = try ExcelCodec.importFile(data: data, fileExtension: ext)
                return (imported, read.modifiedAt, data)
            }.value

            // 2. Three-way merge on the main actor (fast, no awaits → no interleaving edits).
            var outcomeText = "表格与手机一致"
            if let fileResult = parsed.0 {
                let outcome = FileSyncEngine.reconcile(
                    localRecords: records,
                    localGroups: familyGroups,
                    deletedRecordTombstones: Set(deletedRecordIDs.keys),
                    deletedGroupTombstones: Set(deletedFamilyGroupIDs.keys),
                    file: fileResult,
                    baseline: settings.fileSyncBaseline,
                    fileModifiedAt: parsed.1
                )
                if outcome.changedLocalData {
                    let oldRenewals = Dictionary(records.map { ($0.id, $0.appleRenewalDate) }, uniquingKeysWith: { a, _ in a })
                    records = outcome.records.map { $0.sanitized }
                    familyGroups = outcome.familyGroups
                    // 在表格里改了 Apple ID 续费日的，同步到家庭组，否则下次启动会被家庭组的旧日期覆盖
                    for r in records where r.type == .appleID && oldRenewals[r.id].map({ $0 != r.appleRenewalDate }) == true {
                        propagateAppleRenewalToFamily(email: r.email, date: ExpiryDateHelper.normalizedFull(r.appleRenewalDate), now: Date())
                    }
                    syncAccountCopies()
                    let now = Date()
                    for id in outcome.deletedRecordIDs { deletedRecordIDs[id.uuidString] = now }
                    for id in outcome.deletedGroupIDs { deletedFamilyGroupIDs[id.uuidString] = now }
                }
                outcomeText = outcome.summary
                if outcome.skippedSuspiciousDeletions {
                    showToast("表格里一次少了很多行，为安全起见未同步删除，请检查表格")
                }
                if outcome.changedLocalData {
                    storage.saveDatabase(currentDatabaseSnapshot()) // keep the merge even if the write below fails
                    scheduleAutoCloudSync()
                }
            }

            // 3. Export + coordinated write off the main thread.
            let snapshotRecords = records
            let snapshotGroups = familyGroups
            let format = settings.syncFormat
            try await Task.detached(priority: .utility) { () async throws -> Void in
                let data: Data
                switch format {
                case .xlsx: data = ExcelCodec.exportXLSX(records: snapshotRecords, familyGroups: snapshotGroups)
                case .csv: data = ExcelCodec.exportAccountsCSV(records: snapshotRecords)
                }
                // 内容没变就不重写，避免和正在电脑上打开的 Excel 冲突
                if data != parsed.2 {
                    try BoundFileIO.write(data, to: url)
                }
            }.value

            settings.fileSyncBaseline = ExcelCodec.syncBaseline(records: snapshotRecords, familyGroups: snapshotGroups, format: format)
            updateSyncTimestamp(note: outcomeText)
            storage.saveDatabase(currentDatabaseSnapshot())
            if userInitiated {
                showToast("网盘表格已同步 · \(outcomeText)")
            }
        } catch {
            updateSyncTimestamp(note: "同步失败")
            if userInitiated {
                showToast("网盘同步失败：\(error.localizedDescription)")
            }
        }
    }

    func unbindSyncFile() {
        fileSyncTask?.cancel()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        boundSyncFileName = nil
        settings.fileSyncBaseline = [:]
        settings.lastSyncDescription = "已解除网盘文件绑定"
        persist(triggerCloudSync: false)
        showToast("已解除绑定")
    }

    func importOneOffFile(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            let result = try ExcelCodec.importFile(data: data, fileExtension: url.pathExtension)
            let accRes = result.records.isEmpty ? (0, 0, 0) : importAccounts(result.records, strategy: .skip)
            let fgCount = result.familyGroups.isEmpty ? 0 : importFamilyGroups(result.familyGroups)
            if accRes.0 == 0 && fgCount == 0 {
                showToast("未在文件中识别到新记录")
            } else {
                showToast("导入成功：家庭组 \(fgCount) 组 · 账号新增 \(accRes.0) 条")
            }
        } catch {
            showToast("导入文件失败：\(error.localizedDescription)")
        }
    }

    private func resolveBoundURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: Self.bookmarkResolutionOptions, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let refreshed = try? url.bookmarkData(options: Self.bookmarkCreationOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
            }
        }
        return url
    }

    private func resolveBoundFileDisplayName() -> String? {
        resolveBoundURL()?.lastPathComponent
    }

    private func updateSyncTimestamp(note: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        settings.lastSyncDescription = "\(df.string(from: Date())) · \(note)"
    }

    // MARK: - Face ID Authentication

    func authenticateWithBiometrics() {
        guard isLocked, !isAuthenticating else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "使用设备密码"
        var error: NSError?

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if error?.code == LAError.Code.passcodeNotSet.rawValue {
                // No passcode on this device → the lock can never be satisfied; turn it off instead of locking the user out.
                settings.faceIDEnabled = false
                isLocked = false
                persist(triggerCloudSync: false)
                showToast("设备未设置锁屏密码，已自动关闭 Face ID 锁")
            } else {
                // Fail closed: stay locked and let the user retry.
                lockErrorMessage = error?.localizedDescription ?? "暂时无法验证身份，请稍后重试"
            }
            return
        }

        isAuthenticating = true
        lockErrorMessage = nil
        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "验证身份以解锁账号保险箱"
        ) { [weak self] success, evalError in
            Task { @MainActor in
                guard let self else { return }
                self.isAuthenticating = false
                if success {
                    withAnimation(.easeOut(duration: 0.2)) {
                        self.isLocked = false
                    }
                    self.lockErrorMessage = nil
                } else if let laError = evalError as? LAError,
                          laError.code == .userCancel || laError.code == .appCancel || laError.code == .systemCancel {
                    self.lockErrorMessage = nil
                } else {
                    self.lockErrorMessage = evalError?.localizedDescription
                }
            }
        }
    }

    /// Turning the lock ON requires a successful authentication first, so users can't lock themselves out.
    func setFaceIDEnabled(_ enabled: Bool) {
        guard enabled else {
            settings.faceIDEnabled = false
            isLocked = false
            persist(triggerCloudSync: false)
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            showToast("无法开启：\(error?.localizedDescription ?? "设备未设置锁屏密码")")
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "验证身份以开启 Face ID 锁") { [weak self] success, _ in
            Task { @MainActor in
                guard let self else { return }
                if success {
                    self.settings.faceIDEnabled = true
                    self.persist(triggerCloudSync: false)
                    self.showToast("已开启 Face ID 锁")
                }
            }
        }
    }

    /// Central scene-phase handling: privacy blur is done by the view; locking honours the grace period.
    func handleScenePhase(_ phase: ScenePhase) {
        guard !requiresAuthGate else { return }
        switch phase {
        case .background:
            if backgroundedAt == nil {
                backgroundedAt = Date()
            }
        case .active:
            scheduleReminderRefresh(immediate: true)
            if settings.faceIDEnabled, let since = backgroundedAt,
               Date().timeIntervalSince(since) >= Double(settings.lockGraceSeconds) {
                isLocked = true
            }
            backgroundedAt = nil
            if isLocked {
                authenticateWithBiometrics()
            }
            if cloudSession != nil && settings.cloudSyncAutoEnabled {
                Task { await syncCloudNow(silent: true) }
            }
            // Pick up edits made in Excel on the computer while the app was away.
            scheduleFileSync(delaySeconds: 0.6)
        default:
            break
        }
    }

    // MARK: - Mac 窗口激活 / 离开

    #if targetEnvironment(macCatalyst)
    /// Mac 上切到别的 App 时 scenePhase 不变，改由 App 激活状态驱动同步与锁定。
    /// Touch ID 弹窗本身也会让 App 失去激活，验证期间的切换要忽略，否则取消后会反复弹窗。
    func macAppDidResignActive() {
        guard !isAuthenticating else { return }
        macIsAway = true
        handleScenePhase(.background)
    }

    func macAppDidBecomeActive() {
        guard macIsAway else { return }
        macIsAway = false
        handleScenePhase(.active)
    }

    /// 窗口一直开着时定期拉取，手机上的修改不用切换窗口也能看到
    func macPeriodicCloudSync() async {
        guard !requiresAuthGate, cloudSession != nil, settings.cloudSyncAutoEnabled else { return }
        await syncCloudNow(silent: true)
    }
    #endif

    // MARK: - Synthetic Demo Data (Safe for Public Repo)

    func loadSyntheticDemoData() {
        let sampleAccounts: [AccountRecord] = [
            AccountRecord(
                type: .appleID,
                email: "demo.tr.apple@example.com",
                password: "DemoApple#2026",
                securityQuestions: [
                    SecurityQuestion(label: "朋友", answer: "Alex01"),
                    SecurityQuestion(label: "工作", answer: "Studio"),
                    SecurityQuestion(label: "父母", answer: "Ankara")
                ],
                birthday: "1990/6/2",
                region: "土耳其",
                status: .normal,
                notes: "示例土区 Apple ID（无 2FA）",
                pinned: true,
                subscribedApps: [.gemini, .googleOne, .googleDrive],
                balanceAmount: "125.50",
                subscribedAppEmails: [
                    SubscribedApp.gemini.rawValue: "demo.master@example.com",
                    SubscribedApp.googleOne.rawValue: "demo.mail.one@example.com"
                ]
            ),
            AccountRecord(
                type: .email,
                email: "demo.mail.one@example.com",
                password: "DemoMail#1234",
                recoveryEmail: "demo.backup@example.com",
                totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP",
                status: .normal,
                notes: "示例邮箱（带辅助邮箱与 2FA）",
                pinned: true,
                saleStatus: .sold,
                subscriptionMethod: .card,
                membershipTier: .pro,
                subscriptionExpiry: "2026/12/31"
            )
        ]

        let sampleGroup = FamilyGroup(
            name: "5x长期续费1221（演示）",
            planType: .fiveX,
            renewalDate: "1221",
            subscriptionSource: .appleID,
            subscriberEmail: "demo.master@example.com",
            subscribedApp: .gemini,
            maxMembers: 5,
            appleID: FamilyAppleID(
                email: "demo.tr.apple@example.com",
                password: "DemoApple#2026",
                securityQuestions: [
                    SecurityQuestion(label: "朋友", answer: "Alex01"),
                    SecurityQuestion(label: "工作", answer: "Studio"),
                    SecurityQuestion(label: "父母", answer: "Ankara")
                ],
                birthday: "1990/6/2",
                region: "土耳其",
                notes: "土区礼品卡自动续费",
                subscribedApps: [.gemini, .googleOne, .googleDrive],
                balanceAmount: "125.50",
                subscribedAppEmails: [
                    SubscribedApp.gemini.rawValue: "demo.master@example.com",
                    SubscribedApp.googleOne.rawValue: "demo.mail.one@example.com"
                ]
            ),
            masterAccount: FamilyMasterAccount(
                email: "demo.master@example.com",
                password: "MasterPass#88",
                totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP",
                recoveryEmail: "",
                expiry: "1213",
                notes: "家庭组管理员主号"
            ),
            members: [
                FamilyMember(email: "demo.member1@example.com", expiry: "1207", note: "客户A·已续费"),
                FamilyMember(email: "demo.member2@example.com", expiry: "1207"),
                FamilyMember(email: "demo.member3@example.com", expiry: "1225"),
                FamilyMember(email: "demo.member4@example.com", expiry: "20270313")
            ],
            notes: "演示剩 1 空车位，每月 21 号统一对账",
            pinned: true
        )

        _ = importAccounts(sampleAccounts, strategy: .skip)
        _ = importFamilyGroups([sampleGroup])
        showToast("已载入演示数据（可随时删除）")
    }
}
