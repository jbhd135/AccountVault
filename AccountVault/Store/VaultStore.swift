import Foundation
import SwiftUI
import LocalAuthentication

enum DuplicateImportStrategy: String, CaseIterable, Identifiable {
    case skip = "跳过重复"
    case overwrite = "覆盖更新"
    case keepBoth = "保留副本"

    var id: String { rawValue }
}

@MainActor
final class VaultStore: ObservableObject {
    @Published var records: [AccountRecord] = []
    @Published var familyGroups: [FamilyGroup] = []
    @Published var settings: VaultSettings = VaultSettings()
    @Published var hideSecrets: Bool = true
    @Published var isLocked: Bool = false
    @Published var toastMessage: String?
    @Published var boundSyncFileName: String?

    private let storage = CryptoVaultStorage()
    private let bookmarkKey = "com.accountvault.ios.syncfile.bookmark"
    private var toastTask: Task<Void, Never>?

    init() {
        let db = storage.loadDatabase()
        self.records = db.records.map { $0.sanitized }
        self.familyGroups = db.familyGroups
        self.settings = db.settings
        self.hideSecrets = db.settings.hideSecretsByDefault
        self.isLocked = db.settings.faceIDEnabled
        self.boundSyncFileName = resolveBoundFileDisplayName()
    }

    // MARK: - Computed Badges

    var urgentFamilyGroupCount: Int {
        familyGroups.filter { $0.expiryStats.urgent > 0 }.count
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
                    "家庭组主号 · \(g.name)",
                    sec
                ))
            }
        }
        return items
    }

    // MARK: - Persistence & Auto Sync

    func persist(triggerCloudSync: Bool = true) {
        let db = VaultDatabase(
            version: 1,
            records: records.map { $0.sanitized },
            familyGroups: familyGroups,
            settings: settings
        )
        storage.saveDatabase(db)
        if triggerCloudSync && settings.autoSyncEnabled && boundSyncFileName != nil {
            writeToBoundSyncFile(silent: true)
        }
    }

    // MARK: - Toast & Clipboard

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            toastMessage = message
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                self?.toastMessage = nil
            }
        }
    }

    func copy(_ text: String, label: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("暂无可复制的\(label)")
            return
        }
        ClipboardHelper.copy(trimmed, clearAfterSeconds: settings.clipboardClearSeconds)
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
        if let idx = records.firstIndex(where: { $0.id == clean.id }) {
            records[idx] = clean
            showToast("已保存修改")
        } else {
            records.insert(clean, at: 0)
            showToast("已新建账号")
        }
        persist()
    }

    func deleteAccount(id: UUID) {
        records.removeAll { $0.id == id }
        persist()
        showToast("已删除记录")
    }

    func togglePin(accountID: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == accountID }) else { return }
        records[idx].pinned.toggle()
        records[idx].updatedAt = Date()
        let pinned = records[idx].pinned
        persist()
        showToast(pinned ? "已置顶账号" : "已取消置顶")
    }

    func importAccounts(_ incoming: [AccountRecord], strategy: DuplicateImportStrategy) -> (added: Int, updated: Int, skipped: Int) {
        var added = 0
        var updated = 0
        var skipped = 0

        for item in incoming {
            var clean = item.sanitized
            clean.updatedAt = Date()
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
                    clean.pinned = records[existingIdx].pinned
                    if clean.type == .appleID && clean.cooldownEndAt == nil {
                        clean.cooldownEndAt = records[existingIdx].cooldownEndAt
                    }
                    records[existingIdx] = clean
                    updated += 1
                case .keepBoth:
                    clean.id = UUID()
                    records.insert(clean, at: 0)
                    added += 1
                }
            } else {
                records.insert(clean, at: 0)
                added += 1
            }
        }
        persist()
        return (added, updated, skipped)
    }

    // MARK: - Family Groups CRUD

    func saveFamilyGroup(_ group: FamilyGroup) {
        var clean = group
        clean.updatedAt = Date()
        clean.masterAccount.totpSecret = TOTPGenerator.normalizeBase32(clean.masterAccount.totpSecret)
        if let idx = familyGroups.firstIndex(where: { $0.id == clean.id }) {
            familyGroups[idx] = clean
            showToast("已更新家庭组")
        } else {
            familyGroups.insert(clean, at: 0)
            showToast("已创建家庭组")
        }
        persist()
    }

    func deleteFamilyGroup(id: UUID) {
        familyGroups.removeAll { $0.id == id }
        persist()
        showToast("已删除家庭组")
    }

    func removeFamilyMember(groupID: UUID, memberIndex: Int) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }),
              familyGroups[gIdx].members.indices.contains(memberIndex) else { return }
        let removedEmail = familyGroups[gIdx].members[memberIndex].email
        familyGroups[gIdx].members.remove(at: memberIndex)
        familyGroups[gIdx].updatedAt = Date()
        persist()
        showToast("已删除子账号 \(removedEmail)")
    }

    func renewFamilyMember(groupID: UUID, memberIndex: Int, months: Int = 1) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }),
              familyGroups[gIdx].members.indices.contains(memberIndex) else { return }
        let next = ExpiryDateHelper.renew(familyGroups[gIdx].members[memberIndex].expiry, addingMonths: months)
        familyGroups[gIdx].members[memberIndex].expiry = next
        familyGroups[gIdx].updatedAt = Date()
        persist()
        showToast("子账号 #\(memberIndex + 1) 已续期至 \(next)")
    }

    func renewFamilyMaster(groupID: UUID, months: Int = 1) {
        guard let gIdx = familyGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let next = ExpiryDateHelper.renew(familyGroups[gIdx].masterAccount.expiry, addingMonths: months)
        familyGroups[gIdx].masterAccount.expiry = next
        familyGroups[gIdx].updatedAt = Date()
        persist()
        showToast("会员主账号已续期至 \(next)")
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

    func importFamilyGroups(_ incoming: [FamilyGroup]) -> Int {
        var added = 0
        for var g in incoming {
            g.updatedAt = Date()
            if let existingIdx = familyGroups.firstIndex(where: {
                !$0.appleID.email.isEmpty
                && $0.appleID.email.lowercased() == g.appleID.email.lowercased()
                && $0.masterAccount.email.lowercased() == g.masterAccount.email.lowercased()
            }) {
                g.id = familyGroups[existingIdx].id
                if g.appleID.cooldownEndAt == nil {
                    g.appleID.cooldownEndAt = familyGroups[existingIdx].appleID.cooldownEndAt
                }
                familyGroups[existingIdx] = g
            } else {
                familyGroups.insert(g, at: 0)
            }
            added += 1
        }
        persist()
        return added
    }

    // MARK: - Files App Cloud Drive Sync (Zero Special Entitlements)

    func bindSyncFile(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let bookmarkData = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey)
            boundSyncFileName = url.lastPathComponent
            if url.pathExtension.lowercased() == "csv" {
                settings.syncFormat = .csv
            } else {
                settings.syncFormat = .xlsx
            }

            // Pull & merge existing content if non-empty
            if let existingData = try? Data(contentsOf: url), !existingData.isEmpty {
                if let imported = try? ExcelCodec.importFile(data: existingData, fileExtension: url.pathExtension) {
                    if !imported.records.isEmpty {
                        _ = importAccounts(imported.records, strategy: .skip)
                    }
                    if !imported.familyGroups.isEmpty {
                        _ = importFamilyGroups(imported.familyGroups)
                    }
                }
            }

            // Write back merged latest workbook
            let outData = buildCurrentSyncData()
            try outData.write(to: url, options: .atomic)
            updateSyncTimestamp(note: "已绑定并双向同步")
            persist(triggerCloudSync: false)
            showToast("已绑定网盘文件：\(url.lastPathComponent)")
        } catch {
            showToast("绑定网盘文件失败：\(error.localizedDescription)")
        }
    }

    func syncWithBoundFile() {
        guard let url = resolveBoundURL() else {
            showToast("请先绑定 iCloud Drive / OneDrive 里的 Excel 文件")
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            var pulledRecords = 0
            var pulledGroups = 0
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                let imported = try ExcelCodec.importFile(data: data, fileExtension: url.pathExtension)
                if !imported.records.isEmpty {
                    let res = importAccounts(imported.records, strategy: .skip)
                    pulledRecords = res.added
                }
                if !imported.familyGroups.isEmpty {
                    pulledGroups = importFamilyGroups(imported.familyGroups)
                }
            }

            let outData = buildCurrentSyncData()
            try outData.write(to: url, options: .atomic)
            updateSyncTimestamp(note: "双向同步完成")
            persist(triggerCloudSync: false)
            showToast("同步完成（合并 \(pulledGroups) 组家庭组 / 新增 \(pulledRecords) 条账号）")
        } catch {
            showToast("同步失败：\(error.localizedDescription)")
        }
    }

    func writeToBoundSyncFile(silent: Bool = false) {
        guard let url = resolveBoundURL() else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let outData = buildCurrentSyncData()
            try outData.write(to: url, options: .atomic)
            updateSyncTimestamp(note: "已自动写回网盘")
            if !silent {
                showToast("已同步到网盘文件")
            }
        } catch {
            if !silent {
                showToast("写回网盘失败：\(error.localizedDescription)")
            }
        }
    }

    func unbindSyncFile() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        boundSyncFileName = nil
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

    private func buildCurrentSyncData() -> Data {
        switch settings.syncFormat {
        case .xlsx:
            return ExcelCodec.exportXLSX(records: records, familyGroups: familyGroups)
        case .csv:
            return ExcelCodec.exportAccountsCSV(records: records)
        }
    }

    private func resolveBoundURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let refreshed = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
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
        let context = LAContext()
        context.localizedFallbackTitle = "使用设备密码"
        var error: NSError?

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isLocked = false
            return
        }

        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "验证身份以解锁账号保险箱"
        ) { [weak self] success, _ in
            Task { @MainActor in
                if success {
                    self?.isLocked = false
                }
            }
        }
    }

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
                pinned: true
            ),
            AccountRecord(
                type: .email,
                email: "demo.mail.one@example.com",
                password: "DemoMail#1234",
                recoveryEmail: "demo.backup@example.com",
                totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP",
                status: .normal,
                notes: "示例邮箱（带辅助邮箱与 2FA）",
                pinned: true
            )
        ]

        let sampleGroup = FamilyGroup(
            name: "5x长期续费1221（演示）",
            renewalDate: "1221",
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
                region: "土耳其"
            ),
            masterAccount: FamilyMasterAccount(
                email: "demo.master@example.com",
                password: "MasterPass#88",
                totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP",
                recoveryEmail: "",
                expiry: "1213"
            ),
            members: [
                FamilyMember(email: "demo.member1@example.com", expiry: "1207"),
                FamilyMember(email: "demo.member2@example.com", expiry: "1207"),
                FamilyMember(email: "demo.member3@example.com", expiry: "1225"),
                FamilyMember(email: "demo.member4@example.com", expiry: "20270313")
            ],
            notes: "演示剩 1 空车位",
            pinned: true
        )

        _ = importAccounts(sampleAccounts, strategy: .skip)
        _ = importFamilyGroups([sampleGroup])
        showToast("已载入演示数据（可随时删除）")
    }
}
