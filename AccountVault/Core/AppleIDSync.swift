import Foundation

/// 账号库 Apple ID 与家庭组订阅 Apple ID 共有的字段
protocol AppleIDCopy {
    var email: String { get }
    var password: String { get set }
    var securityQuestions: [SecurityQuestion] { get set }
    var birthday: String { get set }
    var region: String { get set }
    var cooldownEndAt: Date? { get set }
    var notes: String { get set }
    var balanceAmount: String { get set }
    var balanceCurrency: String { get set }
}

extension AccountRecord: AppleIDCopy {}
extension FamilyAppleID: AppleIDCopy {}

/// 需要在各处保持一致、不一致时由用户选择的字段
enum AppleIDSyncField: String, CaseIterable, Identifiable {
    case password = "密码"
    case birthday = "出生日期"
    case region = "国家 / 地区"
    case securityQuestions = "密保问答"
    case balance = "剩余金额"

    var id: String { rawValue }

    /// 用于比较的内容：忽略空白、日期补零等写法差异；空字符串表示未填写
    func comparisonKey(_ c: any AppleIDCopy) -> String {
        switch self {
        case .password: return Self.trim(c.password)
        case .birthday:
            let parts = c.birthday.split { !$0.isNumber }.map { Int($0).map(String.init) ?? String($0) }
            return parts.isEmpty ? Self.trim(c.birthday) : parts.joined(separator: "/")
        case .region: return Self.trim(c.region)
        case .securityQuestions:
            return c.securityQuestions
                .filter { !Self.trim($0.answer).isEmpty }
                .map { "\(Self.trim($0.label))：\(Self.trim($0.answer))" }
                .joined(separator: " · ")
        case .balance: return Self.trim(c.balanceAmount)
        }
    }

    func displayText(_ c: any AppleIDCopy) -> String {
        switch self {
        case .password: return c.password
        case .birthday: return c.birthday
        case .region: return c.region
        case .securityQuestions: return comparisonKey(c)
        case .balance: return RegionHelper.formatBalance(c.balanceAmount, currency: c.balanceCurrency, region: c.region) ?? ""
        }
    }

    /// 比较键相同但内容可能仍有差别的补充（币种单独改动也算修改）
    fileprivate func changeKey(_ c: any AppleIDCopy) -> String {
        self == .balance ? "\(comparisonKey(c))|\(Self.trim(c.balanceCurrency))" : comparisonKey(c)
    }

    fileprivate func copyValue<T: AppleIDCopy>(from source: any AppleIDCopy, to target: inout T) {
        switch self {
        case .password: target.password = source.password
        case .birthday: target.birthday = source.birthday
        case .region: target.region = source.region
        case .securityQuestions: target.securityQuestions = source.securityQuestions
        case .balance:
            target.balanceAmount = source.balanceAmount
            target.balanceCurrency = source.balanceCurrency
        }
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// 同一字段在不同位置的取值
struct AppleIDConflict: Identifiable, Equatable {
    struct Option: Identifiable, Equatable {
        let id: UUID // 记录或家庭组的 id
        let sources: [String]
        let display: String
    }

    let field: AppleIDSyncField
    let options: [Option]
    var id: String { field.rawValue }
}

/// 同一个 Apple ID 在账号库和各家庭组里各存一份；改动任意一份的某个字段后，把该字段带到其余各份
enum AppleIDSync {
    private enum Slot {
        case record(Int)
        case group(Int)
    }

    struct Result: Equatable {
        var changedRecordIDs: Set<UUID> = []
        var changedGroupIDs: Set<UUID> = []
        var isEmpty: Bool { changedRecordIDs.isEmpty && changedGroupIDs.isEmpty }
    }

    private static func key(_ email: String) -> String { FamilyHierarchyIndex.normalizedEmailKey(email) }

    private static func slots(records: [AccountRecord], groups: [FamilyGroup]) -> [String: [Slot]] {
        var out: [String: [Slot]] = [:]
        for (i, r) in records.enumerated() where r.type == .appleID {
            let k = key(r.email)
            if !k.isEmpty { out[k, default: []].append(.record(i)) }
        }
        for (i, g) in groups.enumerated() where g.subscriptionSource == .appleID {
            let k = key(g.appleID.email)
            if !k.isEmpty { out[k, default: []].append(.group(i)) }
        }
        return out.filter { $0.value.count > 1 }
    }

    /// - previous：上次同步后的数据。只传播相对它有改动的字段；原本就不一致的保持不动，留给用户选择。
    @discardableResult
    static func propagate(
        records: inout [AccountRecord],
        groups: inout [FamilyGroup],
        previousRecords: [AccountRecord],
        previousGroups: [FamilyGroup],
        now: Date = Date()
    ) -> Result {
        let peers = slots(records: records, groups: groups)
        guard !peers.isEmpty else { return Result() }
        let oldRecords = Dictionary(previousRecords.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldGroups = Dictionary(previousGroups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result = Result()

        for (emailKey, slots) in peers {
            let current: [any AppleIDCopy] = slots.map { slot in
                switch slot {
                case .record(let i): return records[i]
                case .group(let i): return groups[i].appleID
                }
            }
            let modified: [Date] = slots.map { slot in
                switch slot {
                case .record(let i): return records[i].updatedAt
                case .group(let i): return groups[i].updatedAt
                }
            }
            // 新加入的、或刚换成这个 Apple ID 的没有旧值，不拿它覆盖别处
            let old: [(any AppleIDCopy)?] = slots.map { slot in
                switch slot {
                case .record(let i):
                    guard let o = oldRecords[records[i].id], o.type == .appleID, key(o.email) == emailKey else { return nil }
                    return o
                case .group(let i):
                    guard let o = oldGroups[groups[i].id], o.subscriptionSource == .appleID, key(o.appleID.email) == emailKey else { return nil }
                    return o.appleID
                }
            }
            /// 有改动的副本里最新的一份
            func newestChanged(_ changed: (any AppleIDCopy, any AppleIDCopy) -> Bool) -> Int? {
                slots.indices
                    .filter { i in old[i].map { changed($0, current[i]) } ?? false }
                    .max { modified[$0] < modified[$1] }
            }
            func update(_ i: Int, _ change: (inout AccountRecord) -> Void, _ changeGroup: (inout FamilyAppleID) -> Void) {
                switch slots[i] {
                case .record(let r):
                    let before = records[r]
                    change(&records[r])
                    if records[r] != before {
                        records[r].updatedAt = now
                        result.changedRecordIDs.insert(before.id)
                    }
                case .group(let g):
                    let before = groups[g].appleID
                    changeGroup(&groups[g].appleID)
                    if groups[g].appleID != before {
                        groups[g].updatedAt = now
                        result.changedGroupIDs.insert(groups[g].id)
                    }
                }
            }

            for field in AppleIDSyncField.allCases {
                if let src = newestChanged({ field.changeKey($0) != field.changeKey($1) }) {
                    for i in slots.indices where field.changeKey(current[i]) != field.changeKey(current[src]) {
                        update(i, { field.copyValue(from: current[src], to: &$0) }, { field.copyValue(from: current[src], to: &$0) })
                    }
                } else if let src = slots.indices.first(where: { !field.comparisonKey(current[$0]).isEmpty }) {
                    for i in slots.indices where field.comparisonKey(current[i]).isEmpty {
                        update(i, { field.copyValue(from: current[src], to: &$0) }, { field.copyValue(from: current[src], to: &$0) })
                    }
                }
            }

            // 72h 倒计时：改动（含清除）同步；原本不一致时取仍在倒计时的最晚一个
            let cooldown: Date??
            if let src = newestChanged({ $0.cooldownEndAt != $1.cooldownEndAt }) {
                cooldown = .some(current[src].cooldownEndAt)
            } else {
                cooldown = current.compactMap(\.cooldownEndAt).filter { $0 > now }.max().map { .some($0) }
            }
            if let target = cooldown {
                for i in slots.indices where !sameMoment(current[i].cooldownEndAt, target) {
                    update(i, { $0.cooldownEndAt = target }, { $0.cooldownEndAt = target })
                }
            }

            // 备注：各处可能各写各的，只更新原来与它相同、空白或自动生成的
            if let src = newestChanged({ $0.notes != $1.notes }), let oldNotes = old[src]?.notes {
                let newNotes = current[src].notes
                for i in slots.indices where i != src {
                    let n = current[i].notes
                    if n == oldNotes || n.isEmpty || n.hasPrefix("来自家庭组「") {
                        update(i, { $0.notes = newNotes }, { $0.notes = newNotes })
                    }
                }
            }
        }
        return result
    }

    /// Excel 里的时间只精确到分钟，一分钟内视为相同
    private static func sameMoment(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a.timeIntervalSince(b)) < 60
        default: return false
        }
    }

    // MARK: - 已有的不一致

    /// 返回「邮箱 → 不一致的字段」
    static func conflicts(records: [AccountRecord], groups: [FamilyGroup]) -> [String: [AppleIDConflict]] {
        slots(records: records, groups: groups).compactMapValues { slots in
            let found = AppleIDSyncField.allCases.compactMap { field -> AppleIDConflict? in
                var order: [String] = []
                var byValue: [String: (id: UUID, sources: [String], display: String)] = [:]
                for slot in slots {
                    let id: UUID, source: String, copy: any AppleIDCopy
                    switch slot {
                    case .record(let i):
                        (id, source, copy) = (records[i].id, "账号库", records[i])
                    case .group(let i):
                        let g = groups[i]
                        (id, source, copy) = (g.id, g.name.isEmpty ? "家庭组" : g.name, g.appleID)
                    }
                    let value = field.comparisonKey(copy)
                    guard !value.isEmpty else { continue }
                    if byValue[value] == nil {
                        order.append(value)
                        byValue[value] = (id, [], field.displayText(copy))
                    }
                    byValue[value]?.sources.append(source)
                }
                guard order.count > 1 else { return nil }
                return AppleIDConflict(field: field, options: order.compactMap { v in
                    byValue[v].map { AppleIDConflict.Option(id: $0.id, sources: $0.sources, display: $0.display) }
                })
            }
            return found.isEmpty ? nil : found
        }
    }

    /// 以 sourceID（记录或家庭组）里的值为准，写入同一 Apple ID 的所有位置
    static func resolve(
        field: AppleIDSyncField,
        sourceID: UUID,
        records: inout [AccountRecord],
        groups: inout [FamilyGroup],
        now: Date = Date()
    ) {
        let source: any AppleIDCopy
        if let r = records.first(where: { $0.id == sourceID }) {
            source = r
        } else if let g = groups.first(where: { $0.id == sourceID }) {
            source = g.appleID
        } else {
            return
        }
        let value = field.changeKey(source)
        for slot in slots(records: records, groups: groups)[key(source.email)] ?? [] {
            switch slot {
            case .record(let i) where field.changeKey(records[i]) != value:
                field.copyValue(from: source, to: &records[i])
                records[i].updatedAt = now
            case .group(let i) where field.changeKey(groups[i].appleID) != value:
                field.copyValue(from: source, to: &groups[i].appleID)
                groups[i].updatedAt = now
            default: break
            }
        }
    }
}
