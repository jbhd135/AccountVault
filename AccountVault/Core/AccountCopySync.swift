import Foundation

/// 账号库与家庭组之间需要保持一致、不一致时由用户选择的字段
enum AccountSyncField: String, CaseIterable, Identifiable {
    case password = "密码"
    case totp = "2FA 密钥"
    case recoveryEmail = "辅助邮箱"
    case birthday = "出生日期"
    case region = "国家 / 地区"
    case securityQuestions = "密保问答"
    case balance = "剩余金额"

    var id: String { rawValue }
    var isSecret: Bool { self == .password || self == .totp || self == .securityQuestions }
}

/// 同一字段在不同位置的取值
struct AccountConflict: Identifiable, Equatable {
    struct Option: Identifiable, Equatable {
        /// 取值来源中的一个位置，见 `AccountCopySync.Slot.token`
        let id: String
        let sources: [String]
        let display: String
    }

    let field: AccountSyncField
    let options: [Option]
    var id: String { field.rawValue }
}

/// 同一个账号在账号库和家庭组里各存一份：Apple ID（账号库 / 各组的订阅 Apple ID），
/// 邮箱（账号库 / 各组的母号 / 各组的子号）。改动任意一份的某个字段后，把该字段带到其余各份。
struct AccountCopySync {
    enum Slot: Equatable {
        case record(Int)
        case apple(Int)
        case master(Int)
        case member(Int, Int)
    }

    struct Result: Equatable {
        var changedRecordIDs: Set<UUID> = []
        var changedGroupIDs: Set<UUID> = []
        var isEmpty: Bool { changedRecordIDs.isEmpty && changedGroupIDs.isEmpty }
    }

    var records: [AccountRecord]
    var groups: [FamilyGroup]

    // MARK: - 位置

    private static func emailKey(_ s: String) -> String { FamilyHierarchyIndex.normalizedEmailKey(s) }
    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 「apple:邮箱」或「email:邮箱」→ 出现的位置（只返回出现两处及以上的）
    func peerSlots() -> [String: [Slot]] {
        var out: [String: [Slot]] = [:]
        func add(_ prefix: String, _ email: String, _ slot: Slot) {
            let k = Self.emailKey(email)
            if !k.isEmpty { out["\(prefix):\(k)", default: []].append(slot) }
        }
        for (i, r) in records.enumerated() {
            add(r.type == .appleID ? "apple" : "email", r.email, .record(i))
        }
        for (gi, g) in groups.enumerated() {
            if g.subscriptionSource == .appleID { add("apple", g.appleID.email, .apple(gi)) }
            add("email", g.masterAccount.email, .master(gi))
            for mi in g.members.indices { add("email", g.members[mi].email, .member(gi, mi)) }
        }
        return out.filter { $0.value.count > 1 }
    }

    static func conflictKey(for record: AccountRecord) -> String {
        "\(record.type == .appleID ? "apple" : "email"):\(emailKey(record.email))"
    }

    func token(_ slot: Slot) -> String {
        switch slot {
        case .record(let i): return "r:\(records[i].id.uuidString)"
        case .apple(let g): return "a:\(groups[g].id.uuidString)"
        case .master(let g): return "m:\(groups[g].id.uuidString)"
        case .member(let g, let m): return "s:\(groups[g].members[m].id.uuidString)"
        }
    }

    func slot(forToken token: String) -> Slot? {
        if let i = records.indices.first(where: { "r:\(records[$0].id.uuidString)" == token }) { return .record(i) }
        for gi in groups.indices {
            let gid = groups[gi].id.uuidString
            if token == "a:\(gid)" { return .apple(gi) }
            if token == "m:\(gid)" { return .master(gi) }
            if let mi = groups[gi].members.indices.first(where: { "s:\(groups[gi].members[$0].id.uuidString)" == token }) {
                return .member(gi, mi)
            }
        }
        return nil
    }

    private func sourceName(_ slot: Slot) -> String {
        func name(_ g: Int) -> String { groups[g].name.isEmpty ? "家庭组" : groups[g].name }
        switch slot {
        case .record: return "账号库"
        case .apple(let g): return name(g)
        case .master(let g): return "\(name(g)) · 母号"
        case .member(let g, let m): return "\(name(g)) · 子\(m + 1)"
        }
    }

    private func email(_ slot: Slot) -> String {
        switch slot {
        case .record(let i): return records[i].email
        case .apple(let g): return groups[g].appleID.email
        case .master(let g): return groups[g].masterAccount.email
        case .member(let g, let m): return groups[g].members[m].email
        }
    }

    private func modifiedAt(_ slot: Slot) -> Date {
        switch slot {
        case .record(let i): return records[i].updatedAt
        case .apple(let g), .master(let g), .member(let g, _): return groups[g].updatedAt
        }
    }

    /// 在旧数据里找同一位置（同一记录 / 组 / 子号，且仍是同一个账号）
    private func oldSlot(of slot: Slot, in old: AccountCopySync, key: String) -> Slot? {
        func sameKey(_ s: Slot) -> Bool { "\(key.hasPrefix("apple") ? "apple" : "email"):\(Self.emailKey(old.email(s)))" == key }
        switch slot {
        case .record(let i):
            guard let oi = old.records.firstIndex(where: { $0.id == records[i].id }), old.records[oi].type == records[i].type else { return nil }
            return sameKey(.record(oi)) ? .record(oi) : nil
        case .apple(let g), .master(let g):
            guard let og = old.groups.firstIndex(where: { $0.id == groups[g].id }) else { return nil }
            if case .apple = slot {
                return old.groups[og].subscriptionSource == .appleID && sameKey(.apple(og)) ? .apple(og) : nil
            }
            return sameKey(.master(og)) ? .master(og) : nil
        case .member(let g, let m):
            guard let og = old.groups.firstIndex(where: { $0.id == groups[g].id }),
                  let om = old.groups[og].members.firstIndex(where: { $0.id == groups[g].members[m].id }) else { return nil }
            return sameKey(.member(og, om)) ? .member(og, om) : nil
        }
    }

    // MARK: - 字段读写

    /// 用于比较的内容（忽略空白、日期补零、2FA 分组等写法差异）；该位置没有此字段时为 nil
    func value(_ field: AccountSyncField, _ slot: Slot) -> String? {
        switch field {
        case .password:
            switch slot {
            case .record(let i): return Self.trim(records[i].password)
            case .apple(let g): return Self.trim(groups[g].appleID.password)
            case .master(let g): return Self.trim(groups[g].masterAccount.password)
            case .member(let g, let m): return Self.trim(groups[g].members[m].password)
            }
        case .totp:
            switch slot {
            case .record(let i) where records[i].type == .email: return TOTPGenerator.normalizeBase32(records[i].totpSecret)
            case .master(let g): return TOTPGenerator.normalizeBase32(groups[g].masterAccount.totpSecret)
            default: return nil
            }
        case .recoveryEmail:
            switch slot {
            case .record(let i) where records[i].type == .email: return Self.emailKey(records[i].recoveryEmail)
            case .master(let g): return Self.emailKey(groups[g].masterAccount.recoveryEmail)
            default: return nil
            }
        case .birthday, .region, .securityQuestions, .balance:
            guard let apple = appleCopy(slot) else { return nil }
            switch field {
            case .birthday:
                let parts = apple.birthday.split { !$0.isNumber }.map { Int($0).map(String.init) ?? String($0) }
                return parts.isEmpty ? Self.trim(apple.birthday) : parts.joined(separator: "/")
            case .region: return Self.trim(apple.region)
            case .securityQuestions:
                return apple.securityQuestions
                    .filter { !Self.trim($0.answer).isEmpty }
                    .map { "\(Self.trim($0.label))：\(Self.trim($0.answer))" }
                    .joined(separator: " · ")
            default: return Self.trim(apple.balanceAmount)
            }
        }
    }

    /// 判断「改过没有」用：余额连同币种一起比较
    private func changeValue(_ field: AccountSyncField, _ slot: Slot) -> String? {
        guard let v = value(field, slot) else { return nil }
        if field == .balance, let apple = appleCopy(slot) { return "\(v)|\(Self.trim(apple.balanceCurrency))" }
        return v
    }

    func display(_ field: AccountSyncField, _ slot: Slot) -> String {
        switch field {
        case .password, .recoveryEmail:
            switch slot {
            case .record(let i): return field == .password ? records[i].password : records[i].recoveryEmail
            case .apple(let g): return groups[g].appleID.password
            case .master(let g): return field == .password ? groups[g].masterAccount.password : groups[g].masterAccount.recoveryEmail
            case .member(let g, let m): return groups[g].members[m].password
            }
        case .totp: return TOTPGenerator.formatGrouped(value(.totp, slot) ?? "")
        case .birthday: return appleCopy(slot)?.birthday ?? ""
        case .region: return appleCopy(slot)?.region ?? ""
        case .securityQuestions: return value(.securityQuestions, slot) ?? ""
        case .balance:
            guard let a = appleCopy(slot) else { return "" }
            return RegionHelper.formatBalance(a.balanceAmount, currency: a.balanceCurrency, region: a.region) ?? ""
        }
    }

    private struct AppleFields {
        var birthday, region, balanceAmount, balanceCurrency: String
        var securityQuestions: [SecurityQuestion]
    }

    private func appleCopy(_ slot: Slot) -> AppleFields? {
        switch slot {
        case .record(let i) where records[i].type == .appleID:
            let r = records[i]
            return AppleFields(birthday: r.birthday, region: r.region, balanceAmount: r.balanceAmount, balanceCurrency: r.balanceCurrency, securityQuestions: r.securityQuestions)
        case .apple(let g):
            let a = groups[g].appleID
            return AppleFields(birthday: a.birthday, region: a.region, balanceAmount: a.balanceAmount, balanceCurrency: a.balanceCurrency, securityQuestions: a.securityQuestions)
        default: return nil
        }
    }

    /// 把 source 位置的该字段写入 target 位置，返回是否有变化
    @discardableResult
    mutating func copy(_ field: AccountSyncField, from source: Slot, to target: Slot, now: Date, result: inout Result) -> Bool {
        guard changeValue(field, target) != nil, changeValue(field, source) != changeValue(field, target) else { return false }
        let srcApple = appleCopy(source)
        let raw = display(field, source)
        let rawTOTP: String = {
            switch source {
            case .record(let i): return records[i].totpSecret
            case .master(let g): return groups[g].masterAccount.totpSecret
            default: return ""
            }
        }()
        switch target {
        case .record(let i):
            switch field {
            case .password: records[i].password = raw
            case .totp: records[i].totpSecret = rawTOTP
            case .recoveryEmail: records[i].recoveryEmail = raw
            case .birthday: records[i].birthday = srcApple?.birthday ?? ""
            case .region: records[i].region = srcApple?.region ?? ""
            case .securityQuestions: records[i].securityQuestions = srcApple?.securityQuestions ?? []
            case .balance:
                records[i].balanceAmount = srcApple?.balanceAmount ?? ""
                records[i].balanceCurrency = srcApple?.balanceCurrency ?? ""
            }
            records[i].updatedAt = now
            result.changedRecordIDs.insert(records[i].id)
        case .apple(let g):
            switch field {
            case .password: groups[g].appleID.password = raw
            case .birthday: groups[g].appleID.birthday = srcApple?.birthday ?? ""
            case .region: groups[g].appleID.region = srcApple?.region ?? ""
            case .securityQuestions: groups[g].appleID.securityQuestions = srcApple?.securityQuestions ?? []
            case .balance:
                groups[g].appleID.balanceAmount = srcApple?.balanceAmount ?? ""
                groups[g].appleID.balanceCurrency = srcApple?.balanceCurrency ?? ""
            case .totp, .recoveryEmail: return false
            }
            groups[g].updatedAt = now
            result.changedGroupIDs.insert(groups[g].id)
        case .master(let g):
            switch field {
            case .password: groups[g].masterAccount.password = raw
            case .totp: groups[g].masterAccount.totpSecret = rawTOTP
            case .recoveryEmail: groups[g].masterAccount.recoveryEmail = raw
            default: return false
            }
            groups[g].updatedAt = now
            result.changedGroupIDs.insert(groups[g].id)
        case .member(let g, let m):
            guard field == .password else { return false }
            groups[g].members[m].password = raw
            groups[g].updatedAt = now
            result.changedGroupIDs.insert(groups[g].id)
        }
        return true
    }

    // MARK: - 传播

    /// 只传播相对 previous 有改动的字段，并互补空白；原本就不一致的保持不动，留给用户选择
    @discardableResult
    static func propagate(
        records: inout [AccountRecord],
        groups: inout [FamilyGroup],
        previousRecords: [AccountRecord],
        previousGroups: [FamilyGroup],
        now: Date = Date()
    ) -> Result {
        var sync = AccountCopySync(records: records, groups: groups)
        let old = AccountCopySync(records: previousRecords, groups: previousGroups)
        var result = Result()
        for (key, slots) in sync.peerSlots() {
            let olds = slots.map { sync.oldSlot(of: $0, in: old, key: key) }
            let snapshot = sync
            func newestChanged(_ changed: (Slot, Slot) -> Bool) -> Int? {
                slots.indices
                    .filter { i in olds[i].map { changed($0, slots[i]) } ?? false }
                    .max { snapshot.modifiedAt(slots[$0]) < snapshot.modifiedAt(slots[$1]) }
            }
            for field in AccountSyncField.allCases {
                if let src = newestChanged({ old.changeValue(field, $0) != snapshot.changeValue(field, $1) }) {
                    for i in slots.indices where i != src {
                        sync.copy(field, from: slots[src], to: slots[i], now: now, result: &result)
                    }
                } else if let src = slots.firstIndex(where: { !(snapshot.value(field, $0) ?? "").isEmpty }) {
                    for i in slots.indices where snapshot.value(field, slots[i]) == "" {
                        sync.copy(field, from: slots[src], to: slots[i], now: now, result: &result)
                    }
                }
            }
            if key.hasPrefix("apple") {
                sync.syncAppleExtras(slots: slots, olds: olds, old: old, snapshot: snapshot, newestChanged: newestChanged, now: now, result: &result)
            }
        }
        records = sync.records
        groups = sync.groups
        return result
    }

    private mutating func setApple(_ slot: Slot, now: Date, result: inout Result, _ change: (inout AccountRecord) -> Void, _ changeGroup: (inout FamilyAppleID) -> Void) {
        switch slot {
        case .record(let i):
            let before = records[i]
            change(&records[i])
            if records[i] != before {
                records[i].updatedAt = now
                result.changedRecordIDs.insert(before.id)
            }
        case .apple(let g):
            let before = groups[g].appleID
            changeGroup(&groups[g].appleID)
            if groups[g].appleID != before {
                groups[g].updatedAt = now
                result.changedGroupIDs.insert(groups[g].id)
            }
        default: break
        }
    }

    private func cooldown(_ s: Slot) -> Date? {
        switch s {
        case .record(let i): return records[i].cooldownEndAt
        case .apple(let g): return groups[g].appleID.cooldownEndAt
        default: return nil
        }
    }

    private func notes(_ s: Slot) -> String {
        switch s {
        case .record(let i): return records[i].notes
        case .apple(let g): return groups[g].appleID.notes
        default: return ""
        }
    }

    /// Apple ID 的 72h 倒计时与备注
    private mutating func syncAppleExtras(
        slots: [Slot], olds: [Slot?], old: AccountCopySync, snapshot: AccountCopySync,
        newestChanged: ((Slot, Slot) -> Bool) -> Int?, now: Date, result: inout Result
    ) {
        // 倒计时：改动（含清除）同步；原本不一致时取仍在倒计时的最晚一个
        let target: Date??
        if let src = newestChanged({ old.cooldown($0) != snapshot.cooldown($1) }) {
            target = .some(snapshot.cooldown(slots[src]))
        } else {
            target = slots.compactMap { snapshot.cooldown($0) }.filter { $0 > now }.max().map { .some($0) }
        }
        if let target {
            for s in slots where !Self.sameMoment(snapshot.cooldown(s), target) {
                setApple(s, now: now, result: &result, { $0.cooldownEndAt = target }, { $0.cooldownEndAt = target })
            }
        }
        // 备注：各处可能各写各的，只更新原来与它相同、空白或自动生成的
        if let src = newestChanged({ old.notes($0) != snapshot.notes($1) }), let o = olds[src] {
            let oldNotes = old.notes(o)
            let newNotes = snapshot.notes(slots[src])
            for (i, s) in slots.enumerated() where i != src {
                let n = snapshot.notes(s)
                if n == oldNotes || n.isEmpty || n.hasPrefix("来自家庭组「") {
                    setApple(s, now: now, result: &result, { $0.notes = newNotes }, { $0.notes = newNotes })
                }
            }
        }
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

    /// 返回「conflictKey → 不一致的字段」
    static func conflicts(records: [AccountRecord], groups: [FamilyGroup]) -> [String: [AccountConflict]] {
        let sync = AccountCopySync(records: records, groups: groups)
        return sync.peerSlots().compactMapValues { slots in
            let found = AccountSyncField.allCases.compactMap { field -> AccountConflict? in
                var order: [String] = []
                var byValue: [String: (token: String, sources: [String], display: String)] = [:]
                for slot in slots {
                    guard let v = sync.value(field, slot), !v.isEmpty else { continue }
                    if byValue[v] == nil {
                        order.append(v)
                        byValue[v] = (sync.token(slot), [], sync.display(field, slot))
                    }
                    byValue[v]?.sources.append(sync.sourceName(slot))
                }
                guard order.count > 1 else { return nil }
                return AccountConflict(field: field, options: order.compactMap { v in
                    byValue[v].map { AccountConflict.Option(id: $0.token, sources: $0.sources, display: $0.display) }
                })
            }
            return found.isEmpty ? nil : found
        }
    }

    /// 以 token 所指位置的值为准，写入同一账号的所有位置
    static func resolve(field: AccountSyncField, sourceToken: String, records: inout [AccountRecord], groups: inout [FamilyGroup], now: Date = Date()) {
        var sync = AccountCopySync(records: records, groups: groups)
        guard let source = sync.slot(forToken: sourceToken) else { return }
        var result = Result()
        for (_, slots) in sync.peerSlots() where slots.contains(source) {
            for s in slots where s != source {
                sync.copy(field, from: source, to: s, now: now, result: &result)
            }
        }
        records = sync.records
        groups = sync.groups
    }
}
