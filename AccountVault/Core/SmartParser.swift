import Foundation

struct ParsedAccountCandidate: Identifiable {
    let id = UUID()
    var record: AccountRecord
    var rawLine: String
    var detectedDelimiters: [String]
    var unrecognizedTokens: [String]
}

enum SmartParser {
    /// 邮箱里不允许连续的 `--`，否则 `a@x.com----Pa.ss` 会把密码吞进域名
    private static let emailBody = #"[A-Za-z0-9_](?:[A-Za-z0-9._%+]|-(?!-))*@(?:[A-Za-z0-9](?:[A-Za-z0-9]|-(?!-))*\.)+[A-Za-z]{2,}"#
    private static let emailStrictPattern = "^" + emailBody + "$"
    private static let emailExtractPattern = emailBody
    private static let datePattern = #"^\d{4}[\/\-\.年]\d{1,2}[\/\-\.月]\d{1,2}日?$"#
    private static let compactBirthdayPattern = #"^(?:19[4-9]\d|20[01]\d)(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])$"#
    private static let otpAuthPattern = #"otpauth://(?:(?!----)[^\s|])+"#
    private static let twofaLivePattern = #"(?:https?://)?2fa\.live/tok/([A-Za-z2-7]{4}(?:(?:%20|\+| )[A-Za-z2-7]{4})+(?![A-Za-z0-9])|[A-Za-z2-7]+)?"#
    private static let twofaOtherSitePattern = #"(?:https?://)?[A-Za-z0-9.\-]*(?:2fa|totp|otp)[A-Za-z0-9.\-]*\.[A-Za-z]{2,}/(?:[^\s|]*?[/=?#])?([A-Za-z2-7]{16,64})(?![A-Za-z0-9])"#
    private static let groupedBase32Pattern = #"(?<![A-Za-z0-9@._%+\-])([A-Za-z2-7]{4}(?:[ \-][A-Za-z2-7]{4}){3,15})(?![A-Za-z0-9@._%+\-])"#

    // MARK: - Regex Helpers

    /// 每次输入都会重新解析，正则编译一次后复用（NSCache 线程安全）
    private static let regexCache = NSCache<NSString, NSRegularExpression>()

    private static func makeRegex(_ pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression? {
        let key = "\(caseInsensitive ? "i" : "s")\(pattern)" as NSString
        if let hit = regexCache.object(forKey: key) { return hit }
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: opts) else { return nil }
        regexCache.setObject(regex, forKey: key)
        return regex
    }

    static func matches(_ text: String, pattern: String, caseInsensitive: Bool = true) -> Bool {
        guard let regex = makeRegex(pattern, caseInsensitive: caseInsensitive) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    static func firstMatch(_ text: String, pattern: String, group: Int = 0, caseInsensitive: Bool = true) -> String? {
        guard let regex = makeRegex(pattern, caseInsensitive: caseInsensitive) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              group < match.numberOfRanges,
              let swiftRange = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    private static func replacingMatches(
        in text: String,
        pattern: String,
        caseInsensitive: Bool = true,
        transform: (NSTextCheckingResult, String) -> String
    ) -> String {
        guard let regex = makeRegex(pattern, caseInsensitive: caseInsensitive) else { return text }
        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        guard !matches.isEmpty else { return text }

        var result = text
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result) else { continue }
            let replacement = transform(match, result)
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    // MARK: - Preprocessing

    static func unwrapLinkArtifacts(_ line: String) -> String {
        // 微信 / 网页复制常带不可见字符和全角 @
        var s = line
            .replacingOccurrences(of: "[\u{200B}-\u{200F}\u{2060}\u{FEFF}]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[\u{00A0}\u{3000}\u{2002}-\u{200A}]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "＠", with: "@")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 去掉「1. 」「2、」「(3)」编号
        s = s.replacingOccurrences(
            of: #"^(?:[(（]?\d{1,3}(?:[、)）]|[.．]\s)|[①-⑳])\s*(?=\S)"#, with: "", options: .regularExpression)

        // Unwrap markdown link: [display](mailto:...) or [display](https://...)
        if let inner = firstMatch(s, pattern: #"^\[([^\]]+)\]\((?:mailto:|https?://)[^)]+\)$"#, group: 1) {
            s = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Unwrap raw mailto:
        if s.lowercased().hasPrefix("mailto:") {
            let body = String(s.dropFirst(7))
            s = (body.removingPercentEncoding ?? body).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Strip Excel CSV outer quotes
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            s = String(s.dropFirst().dropLast())
                .replacingOccurrences(of: "\"\"", with: "\"")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    // MARK: - Field Labels

    private enum FieldKind: CaseIterable {
        case recovery, password, totp, email, birthday, region, notes, question
    }

    /// 标签写法（不含冒号）。匹配时忽略大小写，且必须整词匹配。
    private static let labelPatterns: [(kind: FieldKind, pattern: String)] = [
        (.recovery, #"(?:辅助|恢复|备用|安全|备份|救援)(?:邮箱|邮件)(?:地址)?|辅助|辅邮|recovery(?:\s*e?-?mail)?|backup(?:\s*e?-?mail)?"#),
        (.password, #"(?:登录|登陆|邮箱|账号|帐号|账户|谷歌|苹果|google|gmail|apple\s*id|苹果\s*id|id)?\s*(?:密码|口令)|password|passwd|pass|pwd|pw"#),
        (.totp, #"(?:谷歌)?身份验证(?:码|器)?(?:获取地址|密钥|秘钥)?|验证码获取地址|(?:2fa|totp|otp|mfa|谷歌|google|两步|二步|二次|双重)\s*(?:验证码|验证器|验证|认证|密钥|秘钥|码|secret|key|code)|2fa|totp|otp|mfa|二步|密钥|秘钥|验证码|验证|secret(?:\s*key)?|key"#),
        (.email, #"(?:(?:谷歌|google|gmail|苹果|apple|登录|登陆|主|会员)\s*)?(?:邮箱账号|邮箱地址|邮箱|账号|帐号|账户|帐户|用户名)|(?:apple|苹果|[美日港台国英土尼印加澳韩德法]区)\s*id(?:\s*(?:账号|帐号))?|id(?:\s*(?:账号|帐号))?|gmail|e-?mail|mail|account|username|user"#),
        (.birthday, #"出生日期|出生年月|出生|生日|dob|birthday|birth"#),
        (.region, #"国家\s*/\s*地区|国家地区|地区|国家|区|region|country"#),
        (.notes, #"备注|说明|notes?|remark"#),
        (.question, #"朋友|工作|父母|(?:密保|安全)?问题\d?|密保(?:答案)?\d?|q[1-3]|学校|宠物|城市|书籍|梦想|车|老师|人物"#)
    ]

    private static let anyLabel = "(?:" + labelPatterns.map { "(?:\($0.pattern))" }.joined(separator: "|") + ")"
    /// 不带冒号也能认的标签（后面必须有空白），只收不可能是密码的写法。
    private static let bareLabel = #"(?:谷歌邮箱|邮箱|账号|帐号|账户|辅助邮箱|恢复邮箱|备用邮箱|登录密码|邮箱密码|密码|2fa密钥|2fa|totp|密钥|秘钥|apple\s*id|苹果\s*id|生日|出生日期|地区|国家|备注)"#
    private static let labelBoundary = #"(^|[\s|｜;；,，、/—–【\[]|--)"#

    private static func labelKind(_ label: String) -> FieldKind? {
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return labelPatterns.first { matches(l, pattern: "^(?:\($0.pattern))$") }?.kind
    }

    private static let fieldMark = "\u{1F}" // 标签字段的起点
    private static let lineMark = "\u{1E}"  // 同一账号内的换行

    /// 把「密码: x」「【密码】x」「密码 x」统一成「␟密码：x」，后续只需处理一种写法。
    private static func normalizeLabels(_ line: String) -> String {
        var s = replacingMatches(in: line, pattern: #"[【\[]\s*("# + anyLabel + #")\s*[】\]]\s*[:：=]?\s*"#) { m, src in
            guard let r = Range(m.range(at: 1), in: src) else { return "" }
            return " \(fieldMark)\(src[r])："
        }
        s = replacingMatches(in: s, pattern: labelBoundary + "(" + anyLabel + #")(?:\s*[（(][^）)]*[）)])?\s*[:：=]\s*"#) { m, src in
            guard let whole = Range(m.range, in: src), let b = Range(m.range(at: 1), in: src), let r = Range(m.range(at: 2), in: src) else { return "" }
            // `id=9x`、`pw=1` 更可能是密码本身；英文短标签只认冒号
            if src[whole].contains("="), src[r].count < 4, !containsCJK(String(src[r])) { return String(src[whole]) }
            return "\(src[b])\(fieldMark)\(src[r])："
        }
        s = replacingMatches(in: s, pattern: labelBoundary + "(" + bareLabel + #")(?:\s+|$)"#) { m, src in
            guard let b = Range(m.range(at: 1), in: src), let r = Range(m.range(at: 2), in: src) else { return "" }
            return "\(src[b])\(fieldMark)\(src[r])："
        }
        return s
    }

    // MARK: - Token Classification

    static func isLikelyBase32Token(_ token: String, hasPasswordAlready: Bool) -> Bool {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        guard compact.count >= 16, compact.count <= 64 else { return false }
        guard matches(compact, pattern: #"^[A-Za-z2-7]+=*$"#, caseInsensitive: false) else { return false }
        let pure = compact.replacingOccurrences(of: "=", with: "")
        guard pure.count >= 16 else { return false }

        let isAllUpper = matches(pure, pattern: #"^[A-Z2-7]+$"#, caseInsensitive: false)
        let isAllLower = matches(pure, pattern: #"^[a-z2-7]+$"#, caseInsensitive: false)
        let isGrouped = matches(t, pattern: #"^[A-Za-z2-7]{4}(?:[ \-][A-Za-z2-7]{4}){3,15}$"#, caseInsensitive: false)

        if isGrouped { return true }
        if isAllUpper && pure.count >= 16 { return true }
        if isAllLower && (pure.count >= 24 || hasPasswordAlready) { return true }
        return false
    }

    private enum Delimiter {
        case dashes, pipe, tab, emDash, semicolon, colon, comma, slash, hyphen, space

        var label: String {
            switch self {
            case .dashes: return "----"
            case .pipe: return "|"
            case .tab: return "Tab"
            case .emDash: return "—"
            case .semicolon: return ";"
            case .colon: return ":"
            case .comma: return ","
            case .slash: return "/"
            case .hyphen: return "-"
            case .space: return "空格"
            }
        }

        var core: String {
            switch self {
            case .dashes: return "-{2,}"
            case .pipe: return "[|｜]"
            case .tab: return #"\t+"#
            case .emDash: return "[—–]+"
            case .semicolon: return "[;；]"
            case .colon: return "[:：]"
            case .comma: return "[,，、]"
            case .slash: return "/"
            case .hyphen: return #"\s-\s"#
            case .space: return #"\s+"#
            }
        }

        var splitPattern: String {
            switch self {
            case .tab, .space, .hyphen: return core
            default: return #"\s*(?:"# + core + #")\s*"#
            }
        }

        static let anchored: [Delimiter] = [.dashes, .pipe, .tab, .emDash, .semicolon, .colon, .comma, .slash, .hyphen, .space]
    }

    /// 以邮箱为锚点判断分隔符：紧跟在邮箱后面（或前面）的那个符号就是分隔符。
    /// 这样密码里的 `;` `|` `:` 不会被误当成分隔符。
    private static func detectDelimiter(in line: String, isMultiline: Bool) -> Delimiter {
        if line.contains("----") || line.contains("---") { return .dashes }
        let bare = line.replacingOccurrences(of: fieldMark, with: "")
        if let range = bare.range(of: emailExtractPattern, options: .regularExpression) {
            let after = String(bare[range.upperBound...])
            for d in Delimiter.anchored where !after.trimmingCharacters(in: .whitespaces).isEmpty {
                let lead = d == .space || d == .hyphen || d == .tab ? "^" : #"^\s*"#
                if matches(after, pattern: lead + "(?:" + d.core + ")") { return d }
            }
            let before = String(bare[..<range.lowerBound])
            for d in Delimiter.anchored where !line.contains(fieldMark) && !before.trimmingCharacters(in: .whitespaces).isEmpty {
                let tail = d == .space || d == .hyphen || d == .tab ? "$" : #"\s*$"#
                if matches(before, pattern: "(?:" + d.core + ")" + tail) { return d }
            }
            return .space
        }
        // 多行格式里，单独成行的密码可能含 `|` `;`，不能拆
        if line.contains(fieldMark) || isMultiline { return line.contains("\t") ? .tab : .space }
        for d in [Delimiter.pipe, .tab, .emDash, .semicolon] where matches(line, pattern: d.core) { return d }
        return .space
    }

    // MARK: - Single & Bulk Account Parsing

    static func parseSingleLine(
        _ rawLine: String,
        defaultStatus: AccountStatus = .normal,
        defaultTag: String = ""
    ) -> ParsedAccountCandidate? {
        parseBlock([rawLine], defaultStatus: defaultStatus, defaultTag: defaultTag)
    }

    /// 解析属于同一个账号的一行或多行文本。
    private static func parseBlock(
        _ rawLines: [String],
        defaultStatus: AccountStatus,
        defaultTag: String
    ) -> ParsedAccountCandidate? {
        let lines = rawLines.map(unwrapLinkArtifacts).filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        // 1. 先保护内容里带分隔符的整体：otpauth 链接、2FA 网址、带空格的密钥
        var placeholders: [String: String] = [:]
        func protect(_ secret: String) -> String {
            let key = "__SECRET_\(placeholders.count)__"
            placeholders[key] = TOTPGenerator.normalizeBase32(secret)
            return key
        }

        var uriEmail = ""
        var work = replacingMatches(in: lines.joined(separator: lineMark), pattern: otpAuthPattern) { match, src in
            guard let r = Range(match.range, in: src) else { return "" }
            let uri = String(src[r])
            let decoded = uri.removingPercentEncoding ?? uri
            uriEmail = firstMatch(decoded, pattern: emailExtractPattern) ?? uriEmail
            return protect(firstMatch(uri, pattern: #"[?&]secret=([A-Za-z2-7]+)"#, group: 1) ?? "")
        }
        work = replacingMatches(in: work, pattern: twofaLivePattern) { match, src in
            guard match.numberOfRanges > 1, let gr = Range(match.range(at: 1), in: src) else { return protect("") }
            let raw = String(src[gr])
            return protect(raw.removingPercentEncoding ?? raw)
        }
        work = replacingMatches(in: work, pattern: twofaOtherSitePattern) { match, src in
            guard let gr = Range(match.range(at: 1), in: src) else { return "" }
            return protect(String(src[gr]))
        }
        work = replacingMatches(in: work, pattern: groupedBase32Pattern) { match, src in
            guard let r = Range(match.range, in: src) else { return "" }
            let found = String(src[r])
            let groups = found.split(whereSeparator: { $0 == " " || $0 == "-" })
            // 标准密钥是 4 组或 8 组；多出一组说明前面那个 4 位词其实是密码
            if groups.count == 5 || groups.count == 9 {
                return "\(groups[0]) \(protect(groups.dropFirst().joined()))"
            }
            return protect(found)
        }

        // 2. 逐行切成字段
        enum Token {
            case labeled(FieldKind, label: String, value: String)
            case plain(String)
        }
        var tokens: [Token] = []
        var delimitersUsed: [String] = []
        func recordDelim(_ d: String) {
            if !delimitersUsed.contains(d) { delimitersUsed.append(d) }
        }

        /// 「Pass—密钥」「Pass 密钥」这类粘在一起的，右边确实是密钥或邮箱时才拆开
        func refine(_ tok: String) -> [String] {
            if tok.contains("—") || tok.contains("–") {
                recordDelim("—")
                return splitByRegex(tok, pattern: Delimiter.emDash.splitPattern).filter { !$0.isEmpty }
            }
            let pattern = #"^(.+?)\s*(?:-{2,}|[|｜:：;；,，/]|\s)\s*(\S+)$"#
            if !tok.lowercased().hasPrefix("http"),
               let left = firstMatch(tok, pattern: pattern, group: 1),
               let right = firstMatch(tok, pattern: pattern, group: 2),
               placeholders[right] != nil || isLikelyBase32Token(right, hasPasswordAlready: true) || matches(right, pattern: emailStrictPattern) {
                return refine(left) + [right]
            }
            return [tok]
        }

        for rawLine in work.components(separatedBy: lineMark) {
            let line = normalizeLabels(rawLine)
            let delimiter = detectDelimiter(in: line, isMultiline: lines.count > 1)
            for (i, segment) in line.components(separatedBy: fieldMark).enumerated() {
                var body = segment
                var label = ""
                var kind: FieldKind?
                if i > 0, let colon = segment.firstIndex(of: "：") {
                    label = String(segment[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                    kind = labelKind(label)
                    body = String(segment[segment.index(after: colon)...])
                }
                // 密保答案、备注、地区里允许有空格
                let keepsSpaces = kind == .question || kind == .notes || kind == .region
                var parts: [String]
                if keepsSpaces && delimiter == .space {
                    parts = [body]
                } else {
                    parts = splitByRegex(body, pattern: delimiter.splitPattern)
                }
                parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let kind {
                    let value = parts.isEmpty ? "" : parts.removeFirst()
                    if (kind == .password || kind == .email || kind == .totp), value.contains(where: { $0 == " " || $0 == "\t" }) {
                        let sub = splitByRegex(value, pattern: #"\s+"#).filter { !$0.isEmpty }
                        tokens.append(.labeled(kind, label: label, value: sub.first ?? ""))
                        parts = Array(sub.dropFirst()) + parts
                    } else {
                        tokens.append(.labeled(kind, label: label, value: value))
                    }
                }
                let filled = parts.filter { !$0.isEmpty }
                if filled.count + (kind == nil ? 0 : 1) > 1 || i > 0 { recordDelim(delimiter.label) }
                for p in filled {
                    tokens.append(contentsOf: refine(p).map { Token.plain($0) })
                }
            }
        }
        if delimitersUsed.isEmpty { recordDelim(lines.count > 1 ? "换行" : Delimiter.space.label) }

        // 3. 标签独占一行时（「密码」换行「xxx」），取下一个字段作为它的值
        var merged: [Token] = []
        var idx = 0
        while idx < tokens.count {
            if case let .labeled(kind, label, value) = tokens[idx], value.isEmpty,
               idx + 1 < tokens.count, case let .plain(next) = tokens[idx + 1] {
                merged.append(.labeled(kind, label: label, value: next))
                idx += 2
            } else {
                merged.append(tokens[idx])
                idx += 1
            }
        }

        // 4. 归类
        var email = ""
        var password = ""
        var recoveryEmail = ""
        var totpSecret = ""
        var securityQuestions: [SecurityQuestion] = []
        var birthday = ""
        var region = ""
        var notes = ""
        var unrecognized: [String] = []
        var plain: [String] = []
        var labeledAppleID = false
        var weakAppleHint = false

        for token in merged {
            switch token {
            case let .plain(tok):
                if let sec = placeholders[tok] {
                    if totpSecret.isEmpty { totpSecret = sec } else if !sec.isEmpty { unrecognized.append(sec) }
                } else if let mail = emailToken(tok) {
                    if email.isEmpty { email = mail }
                    else if mail.lowercased() == email.lowercased() { continue }
                    else if recoveryEmail.isEmpty { recoveryEmail = mail }
                    else { unrecognized.append(mail) }
                } else {
                    plain.append(tok)
                }
            case let .labeled(kind, label, value):
                let lowered = label.lowercased()
                if lowered.contains("apple") || lowered.contains("苹果") || lowered.contains("区") && lowered.contains("id") {
                    labeledAppleID = true
                } else if lowered.hasPrefix("id") {
                    weakAppleHint = true
                }
                guard !value.isEmpty else { continue }
                if let sec = placeholders[value] {
                    if !sec.isEmpty { totpSecret = sec }
                    continue
                }
                switch kind {
                case .email:
                    let v = emailToken(value) ?? value
                    if email.isEmpty { email = v }
                    else if recoveryEmail.isEmpty && v.lowercased() != email.lowercased() { recoveryEmail = v }
                case .recovery:
                    recoveryEmail = emailToken(value) ?? value
                case .password:
                    password = value
                case .totp:
                    let sec = TOTPGenerator.normalizeBase32(value)
                    // 6 位动态码、网址等不是密钥，别存进 2FA
                    if sec.count >= 16, !value.lowercased().hasPrefix("http") { totpSecret = sec }
                    else { unrecognized.append(value) }
                case .birthday:
                    birthday = value
                case .region:
                    region = RegionHelper.match(value)?.name ?? value
                case .notes:
                    notes = notes.isEmpty ? value : "\(notes)；\(value)"
                case .question:
                    securityQuestions.append(SecurityQuestion(label: label, answer: value))
                }
            }
        }
        if email.isEmpty { email = uriEmail }

        func isSecret(_ t: String, _ hasPassword: Bool) -> Bool {
            totpSecret.isEmpty && isLikelyBase32Token(t, hasPasswordAlready: hasPassword)
        }
        func isSpecial(_ t: String) -> Bool {
            matches(t, pattern: datePattern) || RegionHelper.match(t) != nil
                || t.lowercased().hasPrefix("http") || containsCJK(t)
                || !t.contains(where: { $0.isLetter || $0.isNumber })
        }

        // 没有邮箱但开头是手机号：手机号注册的 Apple ID
        if email.isEmpty, let first = plain.first, plain.count >= 2 || !password.isEmpty,
           matches(first, pattern: #"^\+?\d{10,15}$"#) {
            email = plain.removeFirst()
        }

        // 无标签时：第一个「不像密钥 / 日期 / 地区 / 中文说明」的字段是密码；
        // 若剩下的全像密钥，靠前的那个是密码。
        if password.isEmpty {
            let ordinary = plain.indices.filter { !isSpecial(plain[$0]) }
            if let i = ordinary.first(where: { !isSecret(plain[$0], false) }) {
                password = plain.remove(at: i)
            } else if ordinary.count >= 2 || (ordinary.count == 1 && !totpSecret.isEmpty) {
                password = plain.remove(at: ordinary[0])
            }
        }

        for tok in plain {
            if isSecret(tok, true) {
                totpSecret = TOTPGenerator.normalizeBase32(tok)
            } else if birthday.isEmpty, matches(tok, pattern: datePattern) || matches(tok, pattern: compactBirthdayPattern) {
                birthday = tok
            } else if region.isEmpty, let hit = RegionHelper.match(tok) {
                region = hit.name
            } else if tok.contains(where: { $0.isLetter || $0.isNumber }) {
                unrecognized.append(tok)
            }
        }

        // 5. 判断类型。2FA 是邮箱账号的特征，所以「Gmail + 2FA + 地区」仍是邮箱
        let appleDomain = matches(email, pattern: #"@(?:icloud|me|mac)\.com$"#)
        let isAppleID = labeledAppleID || !securityQuestions.isEmpty
            || (totpSecret.isEmpty && (weakAppleHint || appleDomain || !birthday.isEmpty || !region.isEmpty))
        let recordType: AccountType = isAppleID ? .appleID : .email

        if isAppleID {
            // 「ID----密码----答案1----答案2----答案3----生日」：三个无标签字段就是密保答案
            if securityQuestions.isEmpty, !birthday.isEmpty, unrecognized.count == 3 {
                securityQuestions = unrecognized.enumerated().map { SecurityQuestion(label: "密保\($0.offset + 1)", answer: $0.element) }
                unrecognized = []
            }
            // Apple ID 不保存这两项，但要让用户看到，不能悄悄丢掉
            if !recoveryEmail.isEmpty { unrecognized.append(recoveryEmail) }
            if !totpSecret.isEmpty { unrecognized.append(totpSecret) }
        }

        let cleanTag = defaultTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = AccountRecord(
            type: recordType,
            email: email,
            password: password,
            recoveryEmail: recordType == .appleID ? "" : recoveryEmail,
            totpSecret: recordType == .appleID ? "" : totpSecret,
            securityQuestions: securityQuestions,
            birthday: birthday,
            region: region,
            status: defaultStatus,
            tags: cleanTag.isEmpty ? [] : [cleanTag],
            notes: notes,
            pinned: false,
            updatedAt: Date()
        ).sanitized

        guard !record.email.isEmpty || !record.password.isEmpty || !record.totpSecret.isEmpty else {
            return nil
        }

        return ParsedAccountCandidate(
            record: record,
            rawLine: rawLines.joined(separator: "\n"),
            detectedDelimiters: delimitersUsed,
            unrecognizedTokens: unrecognized
        )
    }

    /// 整个字段就是一个邮箱（允许两端有标点，如 `<a@b.com>，`）
    private static func emailToken(_ tok: String) -> String? {
        guard let mail = firstMatch(tok, pattern: emailExtractPattern) else { return nil }
        let rest = tok.replacingOccurrences(of: mail, with: "")
        return rest.contains(where: { $0.isLetter || $0.isNumber }) ? nil : mail
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    static func parseAccounts(
        from text: String,
        defaultStatus: AccountStatus = .normal,
        defaultTag: String = ""
    ) -> [ParsedAccountCandidate] {
        struct Line {
            let text: String
            let afterBlank: Bool
        }
        var lines: [Line] = []
        var sawBlank = false
        for raw in text.components(separatedBy: .newlines) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { sawBlank = true; continue }
            // 「邮箱 密码 2FA」这种表头行没有数据
            let cells = splitByRegex(t, pattern: #"\s*(?:-{2,}|[|｜\t,，;；:：/、—–])\s*|\s+"#).filter { !$0.isEmpty }
            if cells.count >= 2, cells.allSatisfy({ labelKind($0) != nil }) { continue }
            lines.append(Line(text: t, afterBlank: sawBlank))
            sawBlank = false
        }
        guard !lines.isEmpty else { return [] }

        // 把属于同一账号的多行归到一组：遇到新的主邮箱才开始下一条
        let accountLabel = #"^(?:"# + labelPatterns.first { $0.kind == .email }!.pattern + #")(?:\s*[（(][^）)]*[）)])?\s*[:：]\s*\S"#
        let recoveryLabel = #"^(?:"# + labelPatterns.first { $0.kind == .recovery }!.pattern + #")\s*[:：=]?"#
        func hasEmail(_ s: String) -> Bool { matches(s, pattern: emailExtractPattern) }
        func isSecretLine(_ s: String) -> Bool {
            isLikelyBase32Token(s, hasPasswordAlready: true) || matches(s, pattern: #"^(?:otpauth://|(?:https?://)?2fa\.)"#)
        }

        var blocks: [[String]] = []
        var preface: [String] = []
        for (i, line) in lines.enumerated() {
            let t = unwrapLinkArtifacts(line.text)
            let isRecovery = matches(t, pattern: recoveryLabel)
            var startsAccount = !isRecovery && (hasEmail(t) || matches(t, pattern: accountLabel))

            if startsAccount, let current = blocks.last {
                if labelKind(current.last ?? "") == .recovery {
                    startsAccount = false // 「辅助邮箱」换行「xxx@…」
                } else if emailToken(t) != nil, current.count >= 2, !line.afterBlank {
                    // 单独一行的邮箱：后面紧跟密钥而本组还没有密钥，或已是最后一行 → 辅助邮箱
                    let next = i + 1 < lines.count ? lines[i + 1].text : nil
                    let hasSecret = current.contains(where: isSecretLine)
                    if next == nil || (!hasSecret && isSecretLine(next!)) { startsAccount = false }
                }
            }

            if startsAccount {
                blocks.append(preface + [line.text])
                preface = []
            } else if i + 1 < lines.count, labelKind(t) == .email {
                preface.append(line.text) // 「邮箱」换行「xxx@…」，归到下一条
            } else if blocks.isEmpty {
                preface.append(line.text)
            } else {
                blocks[blocks.count - 1].append(line.text)
            }
        }
        if !preface.isEmpty {
            if blocks.isEmpty { blocks = [preface] }
            else { blocks[blocks.count - 1].append(contentsOf: preface) }
        }

        return blocks.compactMap { parseBlock($0, defaultStatus: defaultStatus, defaultTag: defaultTag) }
    }

    // MARK: - 7-Row Family Group Smart Paste Parser

    static func splitRowAndRightColumn(_ rawLine: String) -> (left: String, right: String) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return ("", "") }

        if line.contains("\t") {
            let cols = line.components(separatedBy: "\t")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return (cols.first ?? "", cols.dropFirst().joined(separator: " "))
        }

        // Also support space-separated trailing expiry / renewal token
        let pattern = #"^(.+?)\s+((?:20\d{6})|(?:\d{4})|(?:\d{4}[\/\-\.]\d{1,2}[\/\-\.]\d{1,2})|(?:[^\s]*续费[^\s]*))$"#
        if let left = firstMatch(line, pattern: pattern, group: 1),
           let right = firstMatch(line, pattern: pattern, group: 2),
           matches(left, pattern: emailExtractPattern) {
            return (left.trimmingCharacters(in: .whitespacesAndNewlines), right.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        return (line, "")
    }

    static func parseFamilyGroups(from text: String) -> [FamilyGroup] {
        let rawLines = text.components(separatedBy: .newlines)
        var blocks: [[String]] = []
        var current: [String] = []

        for l in rawLines {
            let trimmed = l.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if !current.isEmpty {
                    blocks.append(current)
                    current = []
                }
                continue
            }
            let looksLikeAppleRow = trimmed.contains("----") || matches(trimmed, pattern: #"(?:朋友|工作|父母|密保)\s*[:：]"#)
            if looksLikeAppleRow && current.count >= 2 {
                blocks.append(current)
                current = [trimmed]
            } else {
                current.append(trimmed)
            }
        }
        if !current.isEmpty { blocks.append(current) }

        return blocks.compactMap { lines in
            guard !lines.isEmpty else { return nil }
            let row1 = splitRowAndRightColumn(lines[0])
            let parsedApple = parseSingleLine(row1.left)?.record
            let renewalDate = firstMatch(row1.right, pattern: #"(\d{8}|\d{4})"#, group: 1) ?? ""

            var master = FamilyMasterAccount()
            if lines.count >= 2 {
                let row2 = splitRowAndRightColumn(lines[1])
                let parsedMaster = parseSingleLine(row2.left)?.record
                master = FamilyMasterAccount(
                    email: parsedMaster?.email ?? "",
                    password: parsedMaster?.password ?? "",
                    totpSecret: parsedMaster?.effectiveTOTPSecret ?? "",
                    recoveryEmail: parsedMaster?.effectiveRecoveryEmail ?? "",
                    expiry: row2.right,
                    notes: parsedMaster?.notes ?? ""
                )
            }

            var members: [FamilyMember] = []
            if lines.count >= 3 {
                members = parseSubAccountLines(from: lines[2...].joined(separator: "\n"))
            }

            let apple = FamilyAppleID(
                email: parsedApple?.email ?? "",
                password: parsedApple?.password ?? "",
                securityQuestions: parsedApple?.securityQuestions ?? [],
                birthday: parsedApple?.birthday ?? "",
                region: parsedApple?.region ?? "",
                notes: parsedApple?.notes ?? ""
            )

            guard !apple.email.isEmpty || !master.email.isEmpty || !members.isEmpty else {
                return nil
            }

            let defaultName = !row1.right.isEmpty ? row1.right : (apple.region.isEmpty ? "新家庭组" : "\(apple.region)家庭组")
            return FamilyGroup(
                name: defaultName,
                planType: FamilyPlanType.infer(from: defaultName),
                renewalDate: renewalDate,
                maxMembers: max(5, members.count),
                appleID: apple,
                masterAccount: master,
                members: members,
                notes: "",
                pinned: false,
                updatedAt: Date()
            )
        }
    }

    static func parseAppleIDInput(_ text: String) -> (appleID: FamilyAppleID, groupNameHint: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lines = trimmed.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        // Multi-line unified format ("邮箱：...\n密码：...\n朋友：...")
        if lines.count > 1,
           lines.dropFirst().contains(where: { matches($0, pattern: #"^(?:密码|朋友|工作|父母|密保|出生|生日|国家|地区|备注)\s*[:：=]"#) }) {
            guard let rec = parseAccounts(from: trimmed).first?.record else { return nil }
            let apple = FamilyAppleID(
                email: rec.email,
                password: rec.password,
                securityQuestions: rec.securityQuestions,
                birthday: rec.birthday,
                region: rec.region,
                notes: rec.notes
            )
            return (apple, "")
        }

        let row = splitRowAndRightColumn(lines[0])
        guard let rec = parseSingleLine(row.left)?.record else { return nil }
        let apple = FamilyAppleID(
            email: rec.email,
            password: rec.password,
            securityQuestions: rec.securityQuestions,
            birthday: rec.birthday,
            region: rec.region,
            notes: rec.notes
        )
        return (apple, row.right)
    }

    static func parseMasterInput(_ text: String) -> FamilyMasterAccount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lines = trimmed.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        if lines.count > 1,
           lines.dropFirst().contains(where: { matches($0, pattern: #"^(?:密码|口令|2fa|totp|密钥|谷歌身份验证码|辅助邮箱|恢复邮箱|备注)\s*[:：=]"#) }) {
            guard let rec = parseAccounts(from: trimmed).first?.record else { return nil }
            return FamilyMasterAccount(
                email: rec.email,
                password: rec.password,
                totpSecret: rec.effectiveTOTPSecret,
                recoveryEmail: rec.effectiveRecoveryEmail,
                expiry: "",
                notes: rec.notes
            )
        }

        let row = splitRowAndRightColumn(lines[0])
        guard let rec = parseSingleLine(row.left)?.record else { return nil }
        return FamilyMasterAccount(
            email: rec.email,
            password: rec.password,
            totpSecret: rec.effectiveTOTPSecret,
            recoveryEmail: rec.effectiveRecoveryEmail,
            expiry: row.right,
            notes: rec.notes
        )
    }

    static func parseSubAccountLines(from text: String) -> [FamilyMember] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var members: [FamilyMember] = []
        for raw in lines {
            var left = raw
            var expiry = ""
            var extraNote = ""

            if raw.contains("\t") {
                let cols = raw.components(separatedBy: "\t")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                left = cols.first ?? ""
                if cols.count >= 2 {
                    let second = cols[1]
                    if ExpiryDateHelper.parse(second).valid || matches(second, pattern: #"^(?:20\d{6}|\d{4}|\d{4}[\/\-\.]\d{1,2}[\/\-\.]\d{1,2})$"#) {
                        expiry = second
                        if cols.count >= 3 {
                            extraNote = cols.dropFirst(2).joined(separator: " ")
                        }
                    } else {
                        extraNote = cols.dropFirst().joined(separator: " ")
                    }
                }
            } else {
                // Support "email 1207 客户备注" as well as "email 1207"
                let threePartPattern = #"^(.+?)\s+((?:20\d{6})|(?:\d{4})|(?:\d{4}[\/\-\.]\d{1,2}[\/\-\.]\d{1,2}))\s+(.+)$"#
                if let p1 = firstMatch(raw, pattern: threePartPattern, group: 1),
                   let p2 = firstMatch(raw, pattern: threePartPattern, group: 2),
                   let p3 = firstMatch(raw, pattern: threePartPattern, group: 3),
                   matches(p1, pattern: emailExtractPattern) {
                    left = p1.trimmingCharacters(in: .whitespacesAndNewlines)
                    expiry = p2.trimmingCharacters(in: .whitespacesAndNewlines)
                    extraNote = p3.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    let split = splitRowAndRightColumn(raw)
                    left = split.left
                    expiry = split.right
                }
            }

            let parsed = parseSingleLine(left)
            let pm = parsed?.record
            let email = (pm?.email.isEmpty == false ? pm?.email : nil)
                ?? firstMatch(left, pattern: emailExtractPattern)
                ?? ""

            var noteParts: [String] = []
            if let n = pm?.notes, !n.isEmpty { noteParts.append(n) }
            if !extraNote.isEmpty { noteParts.append(extraNote) }
            // "email 客户名"：中文说明不是密码，放进备注
            if let extra = parsed?.unrecognizedTokens, !extra.isEmpty { noteParts.append(extra.joined(separator: " ")) }

            let finalNote = noteParts.joined(separator: " · ")
            if !email.isEmpty || !expiry.isEmpty {
                members.append(FamilyMember(
                    email: email.isEmpty ? left : email,
                    expiry: expiry,
                    password: pm?.password ?? "",
                    note: finalNote
                ))
            }
        }
        return members
    }

    private static func splitByRegex(_ text: String, pattern: String) -> [String] {
        guard let regex = makeRegex(pattern) else { return [text] }
        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        guard !matches.isEmpty else { return [text] }

        var parts: [String] = []
        var cursor = text.startIndex
        for match in matches {
            guard let r = Range(match.range, in: text) else { continue }
            parts.append(String(text[cursor..<r.lowerBound]))
            cursor = r.upperBound
        }
        parts.append(String(text[cursor..<text.endIndex]))
        return parts
    }
}
