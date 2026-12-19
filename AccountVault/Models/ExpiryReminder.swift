import Foundation

/// 临期提醒的来源类型
enum ExpiryReminderKind: String, Hashable {
    /// Apple ID 自动续费（家庭组订阅或账号库里单独的 Apple ID，需要提前充值）
    case appleIDRenewal
    /// 家庭组订阅续费（卡订阅自动扣款）
    case cardRenewal
    /// 家庭组母号会员到期
    case familyMaster
    /// 家庭组子号会员到期
    case familyMember
    /// 账号库邮箱订阅会员到期
    case emailSubscription

    /// 是否属于「Apple ID / 卡自动续费」类（提前较多天提醒充值）
    var isAutoRenewal: Bool {
        self == .appleIDRenewal || self == .cardRenewal
    }

    var label: String {
        switch self {
        case .appleIDRenewal: return "Apple ID 续费"
        case .cardRenewal: return "卡订阅续费"
        case .familyMaster: return "母号会员"
        case .familyMember: return "子号会员"
        case .emailSubscription: return "邮箱会员"
        }
    }
}

/// 临期提醒的分组桶
enum ExpiryReminderBucket: Int, CaseIterable, Identifiable {
    case overdue = 0
    case today
    case due
    case within30
    case later

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .overdue: return "已过期"
        case .today: return "今天到期"
        case .due: return "需要处理"
        case .within30: return "30 天内"
        case .later: return "更晚"
        }
    }
}

/// 统一的临期提醒条目
struct ExpiryReminderItem: Identifiable, Hashable {
    let id: String
    let kind: ExpiryReminderKind
    /// 主显示：邮箱 / Apple ID
    let email: String
    /// 次级说明：家庭组名称 / 角色 / 会员类型等
    let subtitle: String
    let rawDate: String
    let date: Date
    let daysLeft: Int
    let leadDays: Int
    let groupID: UUID?
    let memberIndex: Int?
    let recordID: UUID?
    /// Apple ID 余额（仅 Apple ID 续费）
    let balanceText: String?

    /// 移除记录的键：同一条目 + 同一到期日。续费后日期变了会重新出现
    var dismissKey: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%@|%04d-%02d-%02d", id, c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 首次推送提醒的日期（到期日往前推 leadDays 天）
    var notifyDate: Date {
        Calendar.current.date(byAdding: .day, value: -leadDays, to: date) ?? date
    }

    var bucket: ExpiryReminderBucket {
        if daysLeft < 0 { return .overdue }
        if daysLeft == 0 { return .today }
        if daysLeft <= leadDays { return .due }
        if daysLeft <= 30 { return .within30 }
        return .later
    }

    /// 需要立即处理（已过期 / 今天 / 已进入提醒期）
    var needsAction: Bool {
        daysLeft <= leadDays
    }

    var statusText: String {
        if daysLeft < 0 { return "过期\(-daysLeft)天" }
        if daysLeft == 0 { return "今天到期" }
        if daysLeft == 1 { return "明天到期" }
        return "剩\(daysLeft)天"
    }
}

enum ExpiryReminderEngine {
    /// 从账号库与家庭组汇总所有带到期日的条目（同一邮箱以家庭组内信息为准，避免重复）
    static func buildItems(
        records: [AccountRecord],
        groups: [FamilyGroup],
        appleIDLeadDays: Int,
        emailLeadDays: Int,
        now: Date = Date()
    ) -> [ExpiryReminderItem] {
        var items: [ExpiryReminderItem] = []
        var coveredEmailKeys = Set<String>()
        // 同一 Apple ID 可能在多个家庭组里有不同续费日，所以按「邮箱 + 日期」去重
        var coveredAppleRenewals = Set<String>()
        func appleRenewalKey(_ email: String, _ date: Date) -> String {
            "\(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(Calendar.current.startOfDay(for: date).timeIntervalSince1970)"
        }

        func makeItem(
            id: String,
            kind: ExpiryReminderKind,
            email: String,
            subtitle: String,
            raw: String,
            groupID: UUID? = nil,
            memberIndex: Int? = nil,
            recordID: UUID? = nil,
            balanceText: String? = nil
        ) -> ExpiryReminderItem? {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let info = ExpiryDateHelper.parse(clean, referenceDate: now)
            guard info.valid, let date = info.date, let days = info.daysLeft else { return nil }
            return ExpiryReminderItem(
                id: id,
                kind: kind,
                email: email,
                subtitle: subtitle,
                rawDate: clean,
                date: date,
                daysLeft: days,
                leadDays: kind.isAutoRenewal ? appleIDLeadDays : emailLeadDays,
                groupID: groupID,
                memberIndex: memberIndex,
                recordID: recordID,
                balanceText: balanceText
            )
        }

        for g in groups {
            let groupTitle = g.name.isEmpty ? "\(g.planType.displayName) 家庭组" : g.name

            // 1. 家庭组订阅续费日（Apple ID / 卡）
            let renewRaw = g.renewalDate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !renewRaw.isEmpty {
                let isCard = g.subscriptionSource == .card
                let display = isCard
                    ? (g.cardNumber.isEmpty ? "卡订阅" : g.cardNumber)
                    : (g.appleID.email.isEmpty ? "未填写 Apple ID" : g.appleID.email)
                var sub = "\(g.planType.displayName) · \(groupTitle)"
                if let app = g.resolvedSubscribedApp { sub += " · \(app.rawValue)" }
                if let item = makeItem(
                    id: "renew_\(g.id.uuidString)",
                    kind: isCard ? .cardRenewal : .appleIDRenewal,
                    email: display,
                    subtitle: sub,
                    raw: renewRaw,
                    groupID: g.id,
                    balanceText: isCard ? nil : g.appleID.balanceDisplay
                ) {
                    items.append(item)
                    if !isCard { coveredAppleRenewals.insert(appleRenewalKey(g.appleID.email, item.date)) }
                }
            }

            // 2. 母号
            let masterEmail = g.masterAccount.email.trimmingCharacters(in: .whitespacesAndNewlines)
            if !masterEmail.isEmpty,
               let item = makeItem(
                   id: "master_\(g.id.uuidString)",
                   kind: .familyMaster,
                   email: masterEmail,
                   subtitle: "母号 · \(groupTitle)",
                   raw: g.masterAccount.expiry,
                   groupID: g.id
               ) {
                items.append(item)
                coveredEmailKeys.insert(masterEmail.lowercased())
            }

            // 3. 子号
            for entry in g.filledMemberEntries {
                let em = entry.member.email.trimmingCharacters(in: .whitespacesAndNewlines)
                if let item = makeItem(
                    id: "member_\(g.id.uuidString)_\(entry.member.id.uuidString)",
                    kind: .familyMember,
                    email: em,
                    subtitle: "子号 #\(entry.index + 1) · \(groupTitle)",
                    raw: entry.member.expiry,
                    groupID: g.id,
                    memberIndex: entry.index
                ) {
                    items.append(item)
                    coveredEmailKeys.insert(em.lowercased())
                }
            }
        }

        // 4. 账号库邮箱（已在家庭组里出现过的跳过）
        for r in records where r.type == .email {
            let key = r.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !coveredEmailKeys.contains(key) else { continue }
            var parts: [String] = []
            if r.membershipTier != .none { parts.append(r.membershipTier.rawValue) }
            if r.subscriptionMethod != .unset { parts.append(r.subscriptionMethod.rawValue) }
            parts.append(r.saleStatus.rawValue)
            if let item = makeItem(
                id: "email_\(r.id.uuidString)",
                kind: .emailSubscription,
                email: r.email,
                subtitle: parts.joined(separator: " · "),
                raw: r.subscriptionExpiry,
                recordID: r.id
            ) {
                items.append(item)
                coveredEmailKeys.insert(key)
            }
        }

        // 5. 账号库 Apple ID 续费日（家庭组里已有同一天的跳过）
        for r in records where r.type == .appleID && !r.email.isEmpty {
            var parts: [String] = []
            if !r.region.isEmpty { parts.append(r.region) }
            parts.append(r.subscribedApps.isEmpty ? "账号库" : SubscribedApp.joined(r.subscribedApps))
            if let item = makeItem(
                id: "apple_\(r.id.uuidString)",
                kind: .appleIDRenewal,
                email: r.email,
                subtitle: parts.joined(separator: " · "),
                raw: r.appleRenewalDate,
                recordID: r.id,
                balanceText: r.balanceDisplay
            ), coveredAppleRenewals.insert(appleRenewalKey(r.email, item.date)).inserted {
                items.append(item)
            }
        }

        return items.sorted { a, b in
            if a.date != b.date { return a.date < b.date }
            return a.email.lowercased() < b.email.lowercased()
        }
    }

    /// 按推送日聚合成每日摘要（每天最多一条通知，避免超出 iOS 64 条上限）
    static func dailyDigests(
        items: [ExpiryReminderItem],
        now: Date = Date(),
        horizonDays: Int = 60
    ) -> [(day: Date, autoRenewal: [ExpiryReminderItem], email: [ExpiryReminderItem])] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let horizon = calendar.date(byAdding: .day, value: horizonDays, to: today) else { return [] }

        var buckets: [Date: [ExpiryReminderItem]] = [:]
        for item in items {
            // 推送日：提醒期开始那天 + 到期当天（两者相同时只推一次）
            var days: [Date] = [calendar.startOfDay(for: item.notifyDate)]
            let dueDay = calendar.startOfDay(for: item.date)
            if !days.contains(dueDay) { days.append(dueDay) }
            for d in days where d >= today && d <= horizon {
                buckets[d, default: []].append(item)
            }
        }

        return buckets.keys.sorted().map { day in
            let list = buckets[day] ?? []
            return (day, list.filter { $0.kind.isAutoRenewal }, list.filter { !$0.kind.isAutoRenewal })
        }
    }

    /// 生成每日摘要通知文案
    static func digestText(
        day: Date,
        autoRenewal: [ExpiryReminderItem],
        email: [ExpiryReminderItem]
    ) -> (title: String, body: String) {
        let calendar = Calendar.current
        func whenText(_ item: ExpiryReminderItem) -> String {
            let d = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: item.date)).day ?? 0
            if d <= 0 { return "今天" }
            if d == 1 { return "明天" }
            return "\(d)天后"
        }
        var lines: [String] = []
        for item in autoRenewal.prefix(3) {
            let bal = item.balanceText.map { "（余额 \($0)）" } ?? ""
            lines.append("\(whenText(item))续费：\(item.email)\(bal)")
        }
        for item in email.prefix(4) {
            lines.append("\(whenText(item))到期：\(item.email)")
        }
        let total = autoRenewal.count + email.count
        if total > lines.count {
            lines.append("…另有 \(total - lines.count) 项")
        }

        let title: String
        let renewToday = !autoRenewal.isEmpty && autoRenewal.allSatisfy { whenText($0) == "今天" }
        if !autoRenewal.isEmpty && email.isEmpty {
            title = renewToday
                ? "Apple ID 今天自动续费，请确认余额充足（\(autoRenewal.count) 个）"
                : "Apple ID 续费提醒：请提前充值（\(autoRenewal.count) 个）"
        } else if autoRenewal.isEmpty {
            title = "会员到期提醒（\(email.count) 个）"
        } else {
            title = "续费提醒：\(autoRenewal.count) 个需充值 · \(email.count) 个会员到期"
        }
        return (title, lines.joined(separator: "\n"))
    }
}
