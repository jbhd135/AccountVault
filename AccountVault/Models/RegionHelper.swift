import Foundation

struct RegionEntry {
    let keys: [String]
    let name: String
    let flag: String
}

enum RegionHelper {
    static let allRegions: [RegionEntry] = [
        RegionEntry(keys: ["土耳其", "土区", "turkey", "tr"], name: "土耳其", flag: "🇹🇷"),
        RegionEntry(keys: ["美国", "美区", "usa", "us", "united states"], name: "美国", flag: "🇺🇸"),
        RegionEntry(keys: ["日本", "日区", "japan", "jp"], name: "日本", flag: "🇯🇵"),
        RegionEntry(keys: ["香港", "港区", "hong kong", "hk"], name: "香港", flag: "🇭🇰"),
        RegionEntry(keys: ["台湾", "台区", "taiwan", "tw"], name: "台湾", flag: "🇹🇼"),
        RegionEntry(keys: ["中国", "国区", "大陆", "china", "cn"], name: "中国", flag: "🇨🇳"),
        RegionEntry(keys: ["英国", "英区", "uk", "gb", "united kingdom"], name: "英国", flag: "🇬🇧"),
        RegionEntry(keys: ["新加坡", "新区", "singapore", "sg"], name: "新加坡", flag: "🇸🇬"),
        RegionEntry(keys: ["尼日利亚", "尼区", "nigeria", "ng"], name: "尼日利亚", flag: "🇳🇬"),
        RegionEntry(keys: ["印度", "印区", "india", "in"], name: "印度", flag: "🇮🇳"),
        RegionEntry(keys: ["加拿大", "加区", "canada", "ca"], name: "加拿大", flag: "🇨🇦"),
        RegionEntry(keys: ["澳大利亚", "澳洲", "澳区", "australia", "au"], name: "澳大利亚", flag: "🇦🇺"),
        RegionEntry(keys: ["韩国", "韩区", "korea", "kr"], name: "韩国", flag: "🇰🇷"),
        RegionEntry(keys: ["德国", "德区", "germany", "de"], name: "德国", flag: "🇩🇪"),
        RegionEntry(keys: ["法国", "法区", "france", "fr"], name: "法国", flag: "🇫🇷"),
        RegionEntry(keys: ["马来西亚", "马区", "malaysia", "my"], name: "马来西亚", flag: "🇲🇾"),
        RegionEntry(keys: ["巴西", "巴区", "brazil", "br"], name: "巴西", flag: "🇧🇷"),
        RegionEntry(keys: ["阿根廷", "阿区", "argentina", "ar"], name: "阿根廷", flag: "🇦🇷"),
        RegionEntry(keys: ["越南", "越区", "vietnam", "vn"], name: "越南", flag: "🇻🇳"),
        RegionEntry(keys: ["菲律宾", "菲区", "philippines", "ph"], name: "菲律宾", flag: "🇵🇭"),
        RegionEntry(keys: ["泰国", "泰区", "thailand", "th"], name: "泰国", flag: "🇹🇭"),
        RegionEntry(keys: ["印尼", "印度尼西亚", "indonesia", "id"], name: "印度尼西亚", flag: "🇮🇩")
    ]

    static func match(_ raw: String) -> (name: String, flag: String)? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        for entry in allRegions where entry.keys.contains(lower) {
            return (entry.name, entry.flag)
        }
        return nil
    }

    static func flag(for region: String) -> String {
        if let hit = match(region) {
            return hit.flag
        }
        return region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "🌐"
    }

    static let currencyByRegionName: [String: String] = [
        "土耳其": "₺", "美国": "$", "日本": "¥", "香港": "HK$", "台湾": "NT$",
        "中国": "¥", "英国": "£", "新加坡": "S$", "尼日利亚": "₦", "印度": "₹",
        "加拿大": "C$", "澳大利亚": "A$", "韩国": "₩", "德国": "€", "法国": "€",
        "马来西亚": "RM", "巴西": "R$", "阿根廷": "ARS$", "越南": "₫", "菲律宾": "₱",
        "泰国": "฿", "印度尼西亚": "Rp"
    ]

    static func currencySymbol(for region: String) -> String {
        guard let hit = match(region) else { return "" }
        return currencyByRegionName[hit.name] ?? ""
    }

    /// 去空格/全角；只有逗号时视为小数点；同时有逗号和点时逗号视为千分位；只保留数字 . -
    static func normalizeAmount(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "。", with: ".")
        if s.contains(",") && s.contains(".") {
            s = s.replacingOccurrences(of: ",", with: "")
        } else {
            s = s.replacingOccurrences(of: ",", with: ".")
        }
        return String(s.filter { $0.isNumber || $0 == "." || $0 == "-" })
    }

    /// "₺125.50"；金额为空返回 nil；币种为空按地区推断
    static func formatBalance(_ amount: String, currency: String, region: String) -> String? {
        let a = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return nil }
        let manual = currency.trimmingCharacters(in: .whitespacesAndNewlines)
        return (manual.isEmpty ? currencySymbol(for: region) : manual) + a
    }

    static func emailProvider(for email: String) -> String {
        let parts = email.split(separator: "@")
        guard parts.count == 2 else { return "邮箱" }
        let domain = parts[1].lowercased()
        if domain.contains("gmail") { return "Gmail" }
        if domain.contains("outlook") || domain.contains("hotmail") || domain.contains("live.com") { return "Outlook" }
        if domain.contains("icloud") || domain.contains("me.com") { return "iCloud" }
        if domain.contains("qq.com") { return "QQ" }
        if domain.contains("163.com") || domain.contains("126.com") { return "网易" }
        if domain.contains("proton") { return "Proton" }
        if domain.contains("yahoo") { return "Yahoo" }
        return String(domain.split(separator: ".").first ?? "邮箱").uppercased()
    }
}

enum ExpiryStatus {
    case expired
    case soon
    case ok
    case none
}

struct ExpiryInfo {
    let valid: Bool
    let raw: String
    let formatted: String
    let daysLeft: Int?
    let status: ExpiryStatus
    let badgeText: String
    let date: Date?
}

enum ExpiryDateHelper {
    static func parse(_ raw: String, referenceDate: Date = Date()) -> ExpiryInfo {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else {
            return ExpiryInfo(valid: false, raw: "", formatted: "", daysLeft: nil, status: .none, badgeText: "未设日期", date: nil)
        }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: referenceDate)
        let currentYear = calendar.component(.year, from: today)

        var y: Int?
        var m: Int?
        var d: Int?

        if s.count == 8, s.allSatisfy({ $0.isNumber }) {
            y = Int(s.prefix(4))
            m = Int(s.dropFirst(4).prefix(2))
            d = Int(s.suffix(2))
        } else if s.count == 4, s.allSatisfy({ $0.isNumber }) {
            m = Int(s.prefix(2))
            d = Int(s.suffix(2))
        } else {
            let separators = CharacterSet(charactersIn: "/-.年月日")
            let comps = s.components(separatedBy: separators).filter { !$0.isEmpty }
            if comps.count == 3, let yy = Int(comps[0]), let mm = Int(comps[1]), let dd = Int(comps[2]), yy > 1900 {
                y = yy; m = mm; d = dd
            } else if comps.count == 2, let mm = Int(comps[0]), let dd = Int(comps[1]) {
                m = mm; d = dd
            }
        }

        guard let month = m, let day = d, (1...12).contains(month), (1...31).contains(day) else {
            return ExpiryInfo(valid: false, raw: s, formatted: s, daysLeft: nil, status: .none, badgeText: s, date: nil)
        }

        var year = y ?? currentYear
        if y == nil {
            // 无年份的简写（如 1207）取离今天最近的那一年，避免过期很久的日期被误判成明年
            var bestYear = currentYear
            var bestDistance = Int.max
            for candYear in [currentYear - 1, currentYear, currentYear + 1] {
                guard let cand = calendar.date(from: DateComponents(year: candYear, month: month, day: day)) else { continue }
                let diff = calendar.dateComponents([.day], from: today, to: cand).day ?? 0
                let distance = abs(diff)
                if distance < bestDistance || (distance == bestDistance && diff > 0) {
                    bestDistance = distance
                    bestYear = candYear
                }
            }
            year = bestYear
        }

        guard let target = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return ExpiryInfo(valid: false, raw: s, formatted: s, daysLeft: nil, status: .none, badgeText: s, date: nil)
        }

        let daysLeft = calendar.dateComponents([.day], from: today, to: target).day ?? 0
        let mmStr = String(format: "%02d", month)
        let ddStr = String(format: "%02d", day)
        let formatted = (year == currentYear) ? "\(mmStr)/\(ddStr)" : "\(year)/\(mmStr)/\(ddStr)"

        let status: ExpiryStatus
        let badgeText: String
        if daysLeft < 0 {
            status = .expired
            badgeText = "\(formatted) · 过期\(-daysLeft)天"
        } else if daysLeft == 0 {
            status = .expired
            badgeText = "\(formatted) · 今天到期"
        } else if daysLeft <= 7 {
            status = .soon
            badgeText = "\(formatted) · 剩\(daysLeft)天"
        } else {
            status = .ok
            badgeText = "\(formatted) · 剩\(daysLeft)天"
        }

        return ExpiryInfo(valid: true, raw: s, formatted: formatted, daysLeft: daysLeft, status: status, badgeText: badgeText, date: target)
    }

    static func renew(_ raw: String, addingMonths months: Int, referenceDate: Date = Date()) -> String {
        let info = parse(raw, referenceDate: referenceDate)
        let calendar = Calendar.current
        let baseDate = info.date ?? calendar.startOfDay(for: referenceDate)
        let nextDate = calendar.date(byAdding: .month, value: months, to: baseDate) ?? baseDate
        let y = calendar.component(.year, from: nextDate)
        let m = calendar.component(.month, from: nextDate)
        let d = calendar.component(.day, from: nextDate)
        let curYear = calendar.component(.year, from: referenceDate)
        if y == curYear {
            return String(format: "%02d%02d", m, d)
        } else {
            return String(format: "%04d%02d%02d", y, m, d)
        }
    }

    /// 续期：未过期从原到期日顺延；已过期则从今天起算。输出完整 `YYYY/MM/DD`
    static func renewFromToday(_ raw: String, addingMonths months: Int, referenceDate: Date = Date()) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: referenceDate)
        let info = parse(raw, referenceDate: referenceDate)
        var base = today
        if let d = info.date, d > today {
            base = d
        }
        let next = calendar.date(byAdding: .month, value: months, to: base) ?? base
        return formatPickerDate(next)
    }

    /// 能识别的日期统一补全为 `YYYY/MM/DD`，识别不了的原样返回
    static func normalizedFull(_ raw: String, referenceDate: Date = Date()) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let info = parse(clean, referenceDate: referenceDate)
        guard info.valid, let d = info.date else { return clean }
        return formatPickerDate(d)
    }

    /// 将日历选择器的日期格式化为 `YYYY/MM/DD`
    static func formatPickerDate(_ date: Date) -> String {
        let cal = Calendar.current
        let y = cal.component(.year, from: date)
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        return String(format: "%04d/%02d/%02d", y, m, d)
    }
}

enum Cooldown72hState: Equatable {
    case idle
    case counting
    case ready
}

struct Cooldown72hInfo {
    let state: Cooldown72hState
    let remainingSeconds: Int
    let countdownText: String
    let unlockTimeText: String
}

/// 谷歌邮箱养号：7 天
enum NurtureHelper {
    static let durationSeconds: TimeInterval = 7 * 24 * 3600
    /// 旧版本按 72 小时养号
    static let legacyDurationSeconds: TimeInterval = 72 * 3600

    static func newTargetDate(from now: Date = Date()) -> Date {
        now.addingTimeInterval(durationSeconds)
    }

    static func adjusted(endAt: Date?, byHours hours: Int, now: Date = Date()) -> Date {
        Cooldown72hHelper.adjusted(endAt: endAt, byHours: hours, now: now, maxDuration: durationSeconds)
    }

    /// 旧版本开始、还没结束的 72 小时养号顺延为 7 天。开始时会同时写 updatedAt，
    /// 所以「结束时间 - 修改时间 ≈ 72 小时」就是没动过的旧养号；顺延后不再满足，重复执行也不会再加
    static func upgradedLegacyEnd(endAt: Date?, updatedAt: Date, now: Date = Date()) -> Date? {
        guard let endAt, endAt > now,
              abs(endAt.timeIntervalSince(updatedAt) - legacyDurationSeconds) < 120 else { return nil }
        return endAt.addingTimeInterval(durationSeconds - legacyDurationSeconds)
    }
}

enum Cooldown72hHelper {
    static let durationSeconds: TimeInterval = 72 * 3600

    static func newTargetDate(from now: Date = Date()) -> Date {
        now.addingTimeInterval(durationSeconds)
    }

    /// 计时中以解锁时间为基准，已开放/未开启以现在为基准；结果最多距现在 maxDuration（默认 72h）
    static func adjusted(endAt: Date?, byHours hours: Int, now: Date = Date(), maxDuration: TimeInterval = durationSeconds) -> Date {
        let base = max(endAt ?? now, now)
        let target = base.addingTimeInterval(TimeInterval(hours) * 3600)
        return min(target, now.addingTimeInterval(maxDuration))
    }

    /// showDays：超过 24 小时显示为「6天 23:59:59」（养号用），否则显示总小时数
    static func evaluate(endAt: Date?, now: Date = Date(), showDays: Bool = false) -> Cooldown72hInfo {
        guard let endAt else {
            return Cooldown72hInfo(state: .idle, remainingSeconds: 0, countdownText: "", unlockTimeText: "")
        }

        let comps = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: endAt)
        let unlockText = String(
            format: "%02d/%02d %02d:%02d",
            comps.month ?? 1,
            comps.day ?? 1,
            comps.hour ?? 0,
            comps.minute ?? 0
        )

        let diff = Int(endAt.timeIntervalSince(now))
        if diff <= 0 {
            return Cooldown72hInfo(
                state: .ready,
                remainingSeconds: 0,
                countdownText: "00:00:00",
                unlockTimeText: unlockText
            )
        }

        let hours = diff / 3600
        let mins = (diff % 3600) / 60
        let secs = diff % 60
        let formatted = showDays && hours >= 24
            ? String(format: "%d天 %02d:%02d:%02d", hours / 24, hours % 24, mins, secs)
            : String(format: "%02d:%02d:%02d", hours, mins, secs)
        return Cooldown72hInfo(
            state: .counting,
            remainingSeconds: diff,
            countdownText: formatted,
            unlockTimeText: unlockText
        )
    }

    static func formatStorageDate(_ date: Date?) -> String {
        guard let date else { return "" }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.string(from: date)
    }

    static func parseStorageDate(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm"] {
            df.dateFormat = fmt
            if let d = df.date(from: s) {
                return d
            }
        }
        return nil
    }
}

