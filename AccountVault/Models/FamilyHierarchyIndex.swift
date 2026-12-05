import Foundation

/// 家庭组中的角色层级：订阅 Apple ID → 会员主号 → 子账号
enum FamilyRoleKind: String, Hashable {
    case appleID = "订阅ID"
    case master = "主号"
    case member = "子账号"
}

/// 某个邮箱在某个家庭组中的归属位置
struct FamilyUsageMatch: Identifiable, Hashable {
    let groupID: UUID
    let groupName: String
    let planType: FamilyPlanType
    let role: FamilyRoleKind
    let slotIndex: Int?

    var id: String {
        "\(groupID.uuidString)_\(role.rawValue)_\(slotIndex.map(String.init) ?? "none")"
    }

    var displayLabel: String {
        let title = groupName.isEmpty ? "家庭组" : groupName
        return "\(planType.rawValue) · \(title)（\(role.rawValue)）"
    }

    var shortRoleLabel: String {
        if role == .member, let idx = slotIndex {
            return "子#\(idx + 1)"
        }
        return role.rawValue
    }
}

/// 纯逻辑的归属索引（不依赖 UI，便于单测与离线校验）
enum FamilyHierarchyIndex {
    static func normalizedEmailKey(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 一次遍历建立「邮箱 → 归属列表」索引，顺序与组顺序、组内 ID→主号→子账号顺序一致
    static func build(_ groups: [FamilyGroup]) -> [String: [FamilyUsageMatch]] {
        var index: [String: [FamilyUsageMatch]] = [:]

        func add(_ email: String, _ match: FamilyUsageMatch) {
            let key = normalizedEmailKey(email)
            guard !key.isEmpty else { return }
            index[key, default: []].append(match)
        }

        for g in groups {
            add(g.appleID.email, FamilyUsageMatch(
                groupID: g.id, groupName: g.name, planType: g.planType, role: .appleID, slotIndex: nil
            ))
            add(g.masterAccount.email, FamilyUsageMatch(
                groupID: g.id, groupName: g.name, planType: g.planType, role: .master, slotIndex: nil
            ))
            for (idx, m) in g.members.enumerated() {
                add(m.email, FamilyUsageMatch(
                    groupID: g.id, groupName: g.name, planType: g.planType, role: .member, slotIndex: idx
                ))
            }
        }
        return index
    }

    static func resolve(forEmail email: String, in groups: [FamilyGroup]) -> [FamilyUsageMatch] {
        let key = normalizedEmailKey(email)
        guard !key.isEmpty else { return [] }
        return build(groups)[key] ?? []
    }

    /// 一次遍历建立「被订阅邮箱 → 关联 App 列表（含来源 Apple ID）」反向索引
    static func buildEmailAppSubscriptions(records: [AccountRecord], groups: [FamilyGroup]) -> [String: [EmailAppSubscription]] {
        var bucket: [String: [String: EmailAppSubscription]] = [:]

        func merge(
            targetEmailRaw: String,
            app: SubscribedApp,
            appleEmailRaw: String,
            accountID: UUID?,
            groupID: UUID?
        ) {
            let targetKey = normalizedEmailKey(targetEmailRaw)
            let appleTrimmed = appleEmailRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let appleKey = normalizedEmailKey(appleTrimmed)
            guard !targetKey.isEmpty, !appleKey.isEmpty else { return }

            let dedupeKey = "\(app.rawValue)|\(appleKey)"
            var map = bucket[targetKey] ?? [:]
            if let existing = map[dedupeKey] {
                map[dedupeKey] = EmailAppSubscription(
                    app: app,
                    appleIDEmail: existing.appleIDEmail,
                    sourceAccountID: existing.sourceAccountID ?? accountID,
                    sourceGroupID: existing.sourceGroupID ?? groupID
                )
            } else {
                map[dedupeKey] = EmailAppSubscription(
                    app: app,
                    appleIDEmail: appleTrimmed,
                    sourceAccountID: accountID,
                    sourceGroupID: groupID
                )
            }
            bucket[targetKey] = map
        }

        for r in records where r.type == .appleID {
            for app in r.subscribedApps {
                if let email = r.subscribedAppEmails[app.rawValue] {
                    merge(targetEmailRaw: email, app: app, appleEmailRaw: r.email, accountID: r.id, groupID: nil)
                }
            }
        }

        for g in groups {
            if g.subscriptionSource == .appleID,
               let singleApp = g.resolvedSubscribedApp {
                let targetEmail = g.resolvedSubscriberEmail
                if !targetEmail.isEmpty {
                    merge(targetEmailRaw: targetEmail, app: singleApp, appleEmailRaw: g.appleID.email, accountID: nil, groupID: g.id)
                }
            }
            for app in g.appleID.subscribedApps {
                if let email = g.appleID.subscribedAppEmails[app.rawValue] {
                    merge(targetEmailRaw: email, app: app, appleEmailRaw: g.appleID.email, accountID: nil, groupID: g.id)
                }
            }
        }

        let orderIndex = Dictionary(uniqueKeysWithValues: SubscribedApp.allCases.enumerated().map { ($0.element, $0.offset) })
        var result: [String: [EmailAppSubscription]] = [:]
        for (emailKey, map) in bucket {
            result[emailKey] = map.values.sorted { a, b in
                let oa = orderIndex[a.app] ?? Int.max
                let ob = orderIndex[b.app] ?? Int.max
                if oa != ob { return oa < ob }
                return a.appleIDEmail.lowercased() < b.appleIDEmail.lowercased()
            }
        }
        return result
    }
}

/// 邮箱所关联的「Apple ID 已订阅 App」反向记录
struct EmailAppSubscription: Identifiable, Hashable {
    let app: SubscribedApp
    let appleIDEmail: String
    let sourceAccountID: UUID?
    let sourceGroupID: UUID?

    var id: String {
        "\(app.rawValue)_\(FamilyHierarchyIndex.normalizedEmailKey(appleIDEmail))"
    }
}

/// 展开状态的持久化编解码（存入 @SceneStorage 的字符串）
enum ExpandedIDCodec {
    static func decode(_ raw: String) -> Set<UUID> {
        Set(raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    static func encode(_ ids: Set<UUID>) -> String {
        ids.map(\.uuidString).sorted().joined(separator: ",")
    }
}
