import Foundation

struct ParsedAccountCandidate: Identifiable {
    let id = UUID()
    var record: AccountRecord
    var rawLine: String
    var detectedDelimiters: [String]
    var unrecognizedTokens: [String]
}

enum SmartParser {
    private static let emailStrictPattern = #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$"#
    private static let emailExtractPattern = #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
    private static let datePattern = #"^\d{4}[\/\-\.年]\d{1,2}[\/\-\.月]\d{1,2}日?$"#
    private static let otpAuthPattern = #"otpauth://[^\s|]+"#
    private static let twofaLivePattern = #"(?:https?://)?2fa\.live/tok/([A-Za-z2-7]+(?:(?:%20| )[A-Za-z2-7]+)*)?"#
    private static let groupedBase32Pattern = #"(?<![A-Za-z0-9@._%+\-])([A-Za-z2-7]{4}(?:[ \-][A-Za-z2-7]{4}){3,15})(?![A-Za-z0-9@._%+\-])"#

    // MARK: - Regex Helpers

    private static func makeRegex(_ pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression? {
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        return try? NSRegularExpression(pattern: pattern, options: opts)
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
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)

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

    // MARK: - Single & Bulk Account Parsing

    static func parseSingleLine(
        _ rawLine: String,
        defaultStatus: AccountStatus = .normal,
        defaultTag: String = ""
    ) -> ParsedAccountCandidate? {
        let cleaned = unwrapLinkArtifacts(rawLine)
        guard !cleaned.isEmpty else { return nil }

        var placeholders: [String: String] = [:]
        var pIdx = 0

        // 1. Protect otpauth:// URIs
        var work = replacingMatches(in: cleaned, pattern: otpAuthPattern) { match, src in
            guard let r = Range(match.range, in: src) else { return "" }
            let key = "__OTPURI_\(pIdx)__"
            pIdx += 1
            placeholders[key] = String(src[r])
            return " \(key) "
        }

        // 2. Protect https://2fa.live/tok/<SECRET>
        work = replacingMatches(in: work, pattern: twofaLivePattern) { match, src in
            let key = "__TWOFALIVE_\(pIdx)__"
            pIdx += 1
            var extracted = ""
            if match.numberOfRanges > 1, let gr = Range(match.range(at: 1), in: src) {
                let rawSec = String(src[gr])
                extracted = TOTPGenerator.normalizeBase32(rawSec.removingPercentEncoding ?? rawSec)
            }
            placeholders[key] = extracted
            return key
        }

        // 3. Protect 4-char space-grouped Base32 secrets (e.g. "abcd efgh ijkl mnop ...")
        work = replacingMatches(in: work, pattern: groupedBase32Pattern) { match, src in
            guard let r = Range(match.range, in: src) else { return "" }
            let found = String(src[r])
            let compact = found.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
            if compact.count >= 16 {
                let key = "__TOTPGRP_\(pIdx)__"
                pIdx += 1
                placeholders[key] = found
                return key
            }
            return found
        }

        // 4. Primary delimiter tokenization
        var delimitersUsed: [String] = []
        func recordDelim(_ d: String) {
            if !delimitersUsed.contains(d) { delimitersUsed.append(d) }
        }

        let initialTokens: [String]
        if work.contains("----") {
            recordDelim("----")
            initialTokens = splitByRegex(work, pattern: #"\s*----+\s*"#)
        } else if work.contains("---") {
            recordDelim("---")
            initialTokens = splitByRegex(work, pattern: #"\s*---+\s*"#)
        } else if work.contains("|") || work.contains("｜") {
            recordDelim("|")
            initialTokens = splitByRegex(work, pattern: #"\s*[|｜]\s*"#)
        } else if work.contains("\t") {
            recordDelim("Tab")
            initialTokens = splitByRegex(work, pattern: #"\t+"#)
        } else if work.contains("—") || work.contains("–") {
            recordDelim("—")
            initialTokens = splitByRegex(work, pattern: #"\s*[—–]+\s*"#)
        } else if work.contains(";") || work.contains("；") {
            recordDelim(";")
            initialTokens = splitByRegex(work, pattern: #"\s*[;；]\s*"#)
        } else if work.contains(":") && !matches(work, pattern: #"^(?:邮箱|账号|密码|朋友|工作|父母|2fa|生日|地区|谷歌身份验证码)"#) {
            recordDelim(":")
            initialTokens = splitByRegex(work, pattern: #"\s*:\s*"#)
        } else {
            recordDelim("空格")
            initialTokens = splitByRegex(work, pattern: #"\s+"#)
        }

        // 5. Secondary split for mixed delimiters (e.g. "email pass—2fa")
        var expandedTokens: [String] = []
        for rawTok in initialTokens {
            let tok = rawTok.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tok.isEmpty else { continue }

            if (tok.contains("—") || tok.contains("–")) && !delimitersUsed.contains("—") {
                recordDelim("—")
                expandedTokens.append(contentsOf: splitByRegex(tok, pattern: #"\s*[—–]+\s*"#).filter { !$0.isEmpty })
                continue
            }

            if !matches(tok, pattern: #"^(?:邮箱|账号|辅助|恢复)"#),
               let emailPart = firstMatch(tok, pattern: #"^([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})\s+(.+)$"#, group: 1),
               let restPart = firstMatch(tok, pattern: #"^([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})\s+(.+)$"#, group: 2) {
                recordDelim("空格")
                expandedTokens.append(emailPart.trimmingCharacters(in: .whitespacesAndNewlines))
                expandedTokens.append(contentsOf: splitByRegex(restPart, pattern: #"\s+"#).filter { !$0.isEmpty })
                continue
            }

            if matches(tok, pattern: #"__TOTPGRP_\d+__|__OTPURI_\d+__|__TWOFALIVE_\d+__"#)
                && tok.contains(" ")
                && !matches(tok, pattern: #"[:：=]"#) {
                recordDelim("空格")
                expandedTokens.append(contentsOf: splitByRegex(tok, pattern: #"\s+"#).filter { !$0.isEmpty })
                continue
            }

            expandedTokens.append(tok)
        }

        // 6. Classify tokens into structured fields
        var email = ""
        var password = ""
        var recoveryEmail = ""
        var totpSecret = ""
        var securityQuestions: [SecurityQuestion] = []
        var birthday = ""
        var region = ""
        var notes = ""
        var unrecognized: [String] = []
        var unlabeledCandidates: [String] = []

        for tok in expandedTokens where !tok.isEmpty {
            if tok.hasPrefix("__OTPURI_"), let uri = placeholders[tok] {
                if let sec = firstMatch(uri, pattern: #"[?&]secret=([A-Za-z2-7]+)"#, group: 1) {
                    totpSecret = TOTPGenerator.normalizeBase32(sec)
                }
                continue
            }
            if tok.hasPrefix("__TWOFALIVE_"), let sec = placeholders[tok] {
                if !sec.isEmpty { totpSecret = sec }
                continue
            }
            if tok.hasPrefix("__TOTPGRP_"), let rawSec = placeholders[tok] {
                totpSecret = TOTPGenerator.normalizeBase32(rawSec)
                continue
            }

            // Labeled key:value
            if !matches(tok, pattern: emailStrictPattern),
               !tok.lowercased().hasPrefix("http://"),
               !tok.lowercased().hasPrefix("https://"),
               let key = firstMatch(tok, pattern: #"^([^:：=]{1,36})\s*[:：=]\s*(.*)$"#, group: 1),
               let rawVal = firstMatch(tok, pattern: #"^([^:：=]{1,36})\s*[:：=]\s*(.*)$"#, group: 2) {
                let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
                let kl = k.lowercased()
                var v = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
                if let resolved = placeholders[v] { v = resolved }

                if matches(kl, pattern: #"^(邮箱|账号|帐号|apple\s*id|appleid|id|email|mail|user|username)$"#) {
                    if email.isEmpty { email = v }
                    else if recoveryEmail.isEmpty { recoveryEmail = v }
                    continue
                }
                if matches(kl, pattern: #"^(辅助邮箱|恢复邮箱|备用邮箱|recovery|backup)$"#) {
                    if !v.isEmpty { recoveryEmail = v }
                    continue
                }
                if matches(kl, pattern: #"^(密码|口令|pass|pwd|password)$"#) {
                    if !v.isEmpty { password = v }
                    continue
                }
                if matches(kl, pattern: #"^(2fa|totp|密钥|秘钥|验证|验证码|二步|secret|otp|key)$"#)
                    || matches(kl, pattern: #"谷歌身份验证码|验证码获取地址|2fa"#) {
                    if !v.isEmpty { totpSecret = TOTPGenerator.normalizeBase32(v) }
                    continue
                }
                if matches(kl, pattern: #"^(生日|出生|出生日期|dob|birthday|birth)$"#) {
                    if !v.isEmpty { birthday = v }
                    continue
                }
                if matches(kl, pattern: #"^(地区|国家|国家/地区|国家地区|区|region|country)$"#) {
                    if !v.isEmpty {
                        region = RegionHelper.match(v)?.name ?? v
                    }
                    continue
                }
                if matches(kl, pattern: #"^(备注|说明|note|notes|remark)$"#) {
                    if !v.isEmpty {
                        notes = notes.isEmpty ? v : "\(notes)；\(v)"
                    }
                    continue
                }
                if matches(kl, pattern: #"^(朋友|工作|父母|密保|问题|问题1|问题2|问题3|密保1|密保2|密保3|q1|q2|q3|学校|宠物|城市|书籍|梦想|车|老师|人物)$"#) {
                    if !v.isEmpty {
                        securityQuestions.append(SecurityQuestion(label: k, answer: v))
                    }
                    continue
                }
            }

            // Unlabeled token checks
            if matches(tok, pattern: emailStrictPattern) {
                if email.isEmpty { email = tok }
                else if recoveryEmail.isEmpty && tok.lowercased() != email.lowercased() { recoveryEmail = tok }
                else { unrecognized.append(tok) }
                continue
            }

            if matches(tok, pattern: datePattern), birthday.isEmpty {
                birthday = tok
                continue
            }

            if let rHit = RegionHelper.match(tok), region.isEmpty {
                region = rHit.name
                continue
            }

            if totpSecret.isEmpty && isLikelyBase32Token(tok, hasPasswordAlready: !password.isEmpty) {
                totpSecret = TOTPGenerator.normalizeBase32(tok)
                continue
            }

            unlabeledCandidates.append(tok)
        }

        for cand in unlabeledCandidates {
            if password.isEmpty {
                password = cand
            } else if totpSecret.isEmpty && isLikelyBase32Token(cand, hasPasswordAlready: true) {
                totpSecret = TOTPGenerator.normalizeBase32(cand)
            } else {
                unrecognized.append(cand)
            }
        }

        let isAppleID = !securityQuestions.isEmpty || !birthday.isEmpty || !region.isEmpty
        let recordType: AccountType = isAppleID ? .appleID : .email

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
            rawLine: rawLine,
            detectedDelimiters: delimitersUsed,
            unrecognizedTokens: unrecognized
        )
    }

    static func parseAccounts(
        from text: String,
        defaultStatus: AccountStatus = .normal,
        defaultTag: String = ""
    ) -> [ParsedAccountCandidate] {
        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !rawLines.isEmpty else { return [] }

        // Group multi-line key-value records (including unified copy format!)
        var blocks: [String] = []
        for line in rawLines {
            let isPrimaryEmailLine = matches(line, pattern: #"^(?:邮箱|账号|帐号|apple\s*id|email)\s*[:：=]"#)
            let hasEmail = matches(line, pattern: emailExtractPattern)
            let isRecoveryLine = matches(line, pattern: #"^(?:辅助邮箱|恢复邮箱|备用邮箱|recovery)\s*[:：=]"#)
            let looksLikeKV = matches(line, pattern: #"^(?:密码|口令|pass|pwd|2fa|totp|密钥|谷歌身份验证码|验证码获取地址|朋友|工作|父母|密保|问题\d?|生日|出生|出生日期|地区|国家|国家/地区|国家地区|辅助邮箱|恢复邮箱|备注)"#)

            if !isPrimaryEmailLine && (isRecoveryLine || (!hasEmail && looksLikeKV)) && !blocks.isEmpty {
                blocks[blocks.count - 1] += "----" + line
            } else {
                blocks.append(line)
            }
        }

        return blocks.compactMap { parseSingleLine($0, defaultStatus: defaultStatus, defaultTag: defaultTag) }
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
            // Preserve leftover non-password comment tokens when line was "email 客户名"
            if let rec = pm, !rec.email.isEmpty, expiry.isEmpty, noteParts.isEmpty, !rec.password.isEmpty {
                // Only treat trailing token as password if line explicitly had delimiter or looked password-like;
                // keep it in password field regardless.
            }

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
