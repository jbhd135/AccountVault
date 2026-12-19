import Foundation
import Compression
import CryptoKit

struct ExcelImportResult {
    var records: [AccountRecord] = []
    var familyGroups: [FamilyGroup] = []
    /// 从表格「记录ID / 组ID」列读到的 ID（电脑上新增的行没有）
    var fileIDs: Set<UUID> = []
    /// 每条导入记录 / 家庭组块的内容指纹，键为其 id
    var fingerprints: [UUID: String] = [:]
    /// 表格里是否包含本 App 的结构化账号表 / 家庭组表
    var hasAccountSheet = false
    var hasFamilySheet = false
    /// 账号表是否带养号 / 优惠资格列（旧版本 App 写出的表格没有）
    var hasGoogleColumns = false
    /// 账号表是否带 Apple ID 续费日期列（同上）
    var hasAppleRenewalColumn = false
}

enum ExcelCodec {
    static let recordIDHeader = "记录ID(勿改)"
    static let groupIDHeader = "组ID(勿改)"

    static let accountHeaders: [String] = [
        "类型", "账号邮箱", "密码", "2FA密钥", "辅助邮箱",
        "密保1(朋友)", "密保2(工作)", "密保3(父母)", "出生日期",
        "国家地区", "状态", "置顶", "标签", "备注", "72h开放时间",
        "订阅App", "剩余金额", "币种", "销售状态", "订阅方式", "会员类型", "订阅到期时间",
        nurtureEndHeader, nurtureDeviceHeader, nurtureAppsHeader, offerHeader, appleRenewalHeader, recordIDHeader
    ]

    static let nurtureEndHeader = "养号结束时间(7天)"
    /// 1.5–1.7 版写出的列名
    static let legacyNurtureEndHeader = "72h养号结束时间"
    static let nurtureDeviceHeader = "养号设备"
    static let nurtureAppsHeader = "养号App(空=跟随订阅)"
    static let offerHeader = "订阅优惠资格"
    static let appleRenewalHeader = "AppleID续费日期"
    /// 养号列之前的列数，见 `accountFingerprint(cells:)`
    private static let legacyAccountColumnCount = 22

    static let familyHeaders: [String] = [
        "角色", "账号信息", "到期/续费备注", "到期状态", "72h限购开放", "套餐类型", "账号备注", "家庭组备注",
        "订阅App", "剩余金额", "币种", groupIDHeader
    ]

    /// 家庭组表中会自己变化的列（带组号的角色列、实时到期状态、ID）不计入指纹
    private static let familyFingerprintColumns: [Int] = [1, 2, 4, 5, 6, 7, 8, 9, 10]
    private static let familyIDColumn = 11

    /// 一行账号数据（不含末尾的记录ID列），导出与指纹共用
    static func accountRowCells(_ r: AccountRecord) -> [String] {
        let clean = r.sanitized
        let q1 = clean.securityQuestions.indices.contains(0) ? "\(clean.securityQuestions[0].label)：\(clean.securityQuestions[0].answer)" : ""
        let q2 = clean.securityQuestions.indices.contains(1) ? "\(clean.securityQuestions[1].label)：\(clean.securityQuestions[1].answer)" : ""
        let q3 = clean.securityQuestions.indices.contains(2) ? "\(clean.securityQuestions[2].label)：\(clean.securityQuestions[2].answer)" : ""
        let isApple = clean.type == .appleID
        return [
            isApple ? "Apple ID" : "邮箱",
            clean.email,
            clean.password,
            clean.hasTOTP ? TOTPGenerator.formatGrouped(clean.effectiveTOTPSecret) : "",
            clean.effectiveRecoveryEmail,
            q1, q2, q3,
            clean.birthday,
            clean.region,
            clean.status.rawValue,
            clean.pinned ? "是" : "否",
            clean.tags.joined(separator: ","),
            clean.notes,
            isApple ? Cooldown72hHelper.formatStorageDate(clean.cooldownEndAt) : "",
            isApple ? SubscribedApp.formatWithEmails(clean.subscribedApps, emails: clean.subscribedAppEmails) : "",
            isApple ? clean.balanceAmount : "",
            isApple ? clean.balanceCurrency : "",
            isApple ? "" : clean.saleStatus.rawValue,
            isApple ? "" : clean.subscriptionMethod.rawValue,
            isApple ? "" : (clean.membershipTier == .none ? "" : clean.membershipTier.rawValue),
            isApple ? "" : clean.subscriptionExpiry,
            Cooldown72hHelper.formatStorageDate(clean.nurtureEndAt),
            clean.nurtureDevice?.rawValue ?? "",
            SubscribedApp.joined(clean.nurtureApps),
            clean.offerEligibility == .unset ? "" : clean.offerEligibility.rawValue,
            clean.appleRenewalDate
        ]
    }

    /// 一个家庭组在总表中的全部行（Apple ID 行、主号行、车位行），含末尾组ID列
    static func familyBlockRows(_ g: FamilyGroup, index gIdx: Int) -> [[String]] {
        var rows: [[String]] = []
        let maxSlots = g.effectiveMaxSlots
        let blank = Array(repeating: "", count: familyHeaders.count)
        rows.append([
            "组#\(gIdx + 1) 订阅Apple ID",
            g.appleID.oneLineFormatted,
            g.name.isEmpty ? g.renewalDate : g.name,
            "\(g.filledCount)/\(maxSlots)车位",
            Cooldown72hHelper.formatStorageDate(g.appleID.cooldownEndAt),
            g.planType.rawValue,
            g.appleID.notes,
            g.notes,
            SubscribedApp.formatWithEmails(g.appleID.subscribedApps, emails: g.appleID.subscribedAppEmails),
            g.appleID.balanceAmount,
            g.appleID.balanceCurrency,
            g.id.uuidString
        ])

        let masterExp = ExpiryDateHelper.parse(g.masterAccount.expiry)
        let masterInfo = [
            g.masterAccount.email,
            g.masterAccount.password,
            g.masterAccount.totpSecret.isEmpty ? "" : TOTPGenerator.formatGrouped(g.masterAccount.totpSecret)
        ].filter { !$0.isEmpty }.joined(separator: " ")
        var masterRow = blank
        masterRow[0] = "会员主账号"
        masterRow[1] = masterInfo
        masterRow[2] = g.masterAccount.expiry
        masterRow[3] = masterExp.badgeText
        masterRow[6] = g.masterAccount.notes
        rows.append(masterRow)

        for i in 0..<maxSlots {
            var row = blank
            row[0] = "子账号 #\(i + 1)"
            if i < g.members.count, !g.members[i].email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let m = g.members[i]
                row[1] = m.email
                row[2] = m.expiry
                row[3] = ExpiryDateHelper.parse(m.expiry).badgeText
                row[6] = m.note
            } else {
                row[1] = "（空车位）"
                row[3] = "可上车"
            }
            rows.append(row)
        }
        return rows
    }

    // MARK: - Fingerprints (two-way file sync)

    private static func hash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizedCell(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func accountFingerprint(cells: [String]) -> String {
        var normalized = cells.map(normalizedCell)
        // 后加的列为空时不计入，保证升级前保存的同步基线仍然有效
        while normalized.count > legacyAccountColumnCount, normalized.last == "" { normalized.removeLast() }
        return hash(normalized.joined(separator: "\u{1F}"))
    }

    static func accountFingerprint(_ record: AccountRecord) -> String {
        accountFingerprint(cells: accountRowCells(record))
    }

    static func familyFingerprint(blockRows: [[String]]) -> String {
        let joined = blockRows.map { row in
            familyFingerprintColumns.map { idx in
                row.indices.contains(idx) ? normalizedCell(row[idx]) : ""
            }.joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        return hash(joined)
    }

    static func familyFingerprint(_ group: FamilyGroup) -> String {
        familyFingerprint(blockRows: familyBlockRows(group, index: 0))
    }

    /// 同步写入表格后的基线（"a:<uuid>" / "g:<uuid>" → 指纹）
    static func syncBaseline(records: [AccountRecord], familyGroups: [FamilyGroup], format: SyncFileFormat) -> [String: String] {
        var map: [String: String] = [:]
        for r in records {
            map["a:\(r.id.uuidString)"] = accountFingerprint(r)
        }
        if format == .xlsx {
            for g in familyGroups {
                map["g:\(g.id.uuidString)"] = familyFingerprint(g)
            }
        }
        return map
    }

    // MARK: - Export UTF-8 BOM CSV (Excel-safe Chinese encoding)

    static func exportAccountsCSV(records: [AccountRecord]) -> Data {
        var rows: [[String]] = [accountHeaders]
        for r in records {
            rows.append(accountRowCells(r) + [r.id.uuidString])
        }
        let body = rows.map { $0.map(escapeCSVCell).joined(separator: ",") }.joined(separator: "\r\n")
        return Data(("\u{FEFF}" + body).utf8)
    }

    static func exportFormattedText(records: [AccountRecord], familyGroups: [FamilyGroup]) -> Data {
        var sections: [String] = []
        if !familyGroups.isEmpty {
            let fgBlocks = familyGroups.map { ClipboardHelper.formatFamilyGroupExcelText(for: $0) }
            sections.append(fgBlocks.joined(separator: "\n\n"))
        }
        if !records.isEmpty {
            let accBlocks = records.map { ClipboardHelper.formatStandardCopyText(for: $0) }
            sections.append(accBlocks.joined(separator: "\n\n"))
        }
        return Data(sections.joined(separator: "\n\n---\n\n").utf8)
    }

    // MARK: - Export Real 2-Sheet XLSX Workbook (Pure Swift Stored ZIP + OOXML)

    static func exportXLSX(records: [AccountRecord], familyGroups: [FamilyGroup]) -> Data {
        // Sheet 1: 家庭组总表 (Green Apple ID row, Amber Master Email row, clean Member rows)
        var familyRows: [[String]] = [familyHeaders]
        var familyStyles: [Int] = [1]

        for (gIdx, g) in familyGroups.enumerated() {
            let block = familyBlockRows(g, index: gIdx)
            for (bIdx, row) in block.enumerated() {
                familyRows.append(row)
                familyStyles.append(bIdx == 0 ? 2 : (bIdx == 1 ? 3 : 0)) // 绿 / 橙 / 普通
            }
            familyRows.append(Array(repeating: "", count: familyHeaders.count))
            familyStyles.append(0)
        }

        let familySheetXML = buildWorksheetXML(
            rows: familyRows,
            colWidths: [18, 66, 22, 18, 22, 10, 24, 26, 30, 12, 8, 38],
            styleForRow: { rIdx in rIdx < familyStyles.count ? familyStyles[rIdx] : 0 }
        )

        // Sheet 2: 账号与AppleID
        var accountRows: [[String]] = [accountHeaders]
        for r in records {
            accountRows.append(accountRowCells(r) + [r.id.uuidString])
        }

        let accountSheetXML = buildWorksheetXML(
            rows: accountRows,
            colWidths: [11, 30, 18, 38, 26, 16, 16, 16, 13, 11, 10, 8, 14, 22, 22, 30, 12, 8, 10, 10, 10, 14, 22, 10, 26, 14, 16, 38],
            styleForRow: { rIdx in rIdx == 0 ? 1 : 0 }
        )

        let entries: [(name: String, content: String)] = [
            (
                "[Content_Types].xml",
                #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>"#
            ),
            (
                "_rels/.rels",
                #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#
            ),
            (
                "xl/workbook.xml",
                #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="家庭组总表" sheetId="1" r:id="rId1"/><sheet name="账号与AppleID" sheetId="2" r:id="rId2"/></sheets></workbook>"#
            ),
            (
                "xl/_rels/workbook.xml.rels",
                #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>"#
            ),
            (
                "xl/styles.xml",
                #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="11"/><name val="Arial"/></font></fonts><fills count="5"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFE8F0FE"/></patternFill></fill><fill><patternFill patternType="solid"><fgColor rgb="FFD9F2E0"/></patternFill></fill><fill><patternFill patternType="solid"><fgColor rgb="FFFFF0C2"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="1" fillId="3" borderId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="1" fillId="4" borderId="0" applyFont="1" applyFill="1"/></cellXfs></styleSheet>"#
            ),
            ("xl/worksheets/sheet1.xml", familySheetXML),
            ("xl/worksheets/sheet2.xml", accountSheetXML)
        ]

        return buildStoredZip(entries)
    }

    // MARK: - Import XLSX / CSV / TXT

    static func importFile(data: Data, fileExtension: String) throws -> ExcelImportResult {
        let ext = fileExtension.lowercased()
        if ext == "xlsx" {
            return try importXLSX(data: data)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            return ExcelImportResult()
        }
        if ext == "csv" {
            let rows = parseCSVRows(text)
            return interpretSheetRows(rows)
        }
        // Plain text or TSV
        let familyCheck = text.contains("----") && text.contains("\t")
        if familyCheck {
            let groups = SmartParser.parseFamilyGroups(from: text)
            if !groups.isEmpty {
                return ExcelImportResult(records: [], familyGroups: groups)
            }
        }
        let parsed = SmartParser.parseAccounts(from: text).map(\.record)
        return ExcelImportResult(records: parsed, familyGroups: [])
    }

    static func importXLSX(data: Data) throws -> ExcelImportResult {
        let zipEntries = try readZipEntries(from: data)
        let sharedStrings: [String]
        if let ssData = zipEntries["xl/sharedStrings.xml"] {
            sharedStrings = SharedStringsXMLParser.parse(data: ssData)
        } else {
            sharedStrings = []
        }

        let sheetKeys = zipEntries.keys
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted()

        var combined = ExcelImportResult()
        for key in sheetKeys {
            guard let sheetData = zipEntries[key] else { continue }
            let rows = WorksheetXMLParser.parse(data: sheetData, sharedStrings: sharedStrings)
            let part = interpretSheetRows(rows)
            combined.records.append(contentsOf: part.records)
            combined.familyGroups.append(contentsOf: part.familyGroups)
            combined.fileIDs.formUnion(part.fileIDs)
            combined.fingerprints.merge(part.fingerprints) { _, new in new }
            combined.hasAccountSheet = combined.hasAccountSheet || part.hasAccountSheet
            combined.hasFamilySheet = combined.hasFamilySheet || part.hasFamilySheet
            combined.hasGoogleColumns = combined.hasGoogleColumns || part.hasGoogleColumns
            combined.hasAppleRenewalColumn = combined.hasAppleRenewalColumn || part.hasAppleRenewalColumn
        }
        return combined
    }

    static func interpretSheetRows(_ rows: [[String]]) -> ExcelImportResult {
        let nonEmpty = rows.filter { row in row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
        guard let headerRow = nonEmpty.first else { return ExcelImportResult() }
        let trimmedHeader = headerRow.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        // Case A: Our structured Sheet 1 ("家庭组总表")
        if trimmedHeader.contains("角色") && trimmedHeader.contains("账号信息") {
            var result = parseStructuredFamilyRows(Array(nonEmpty.dropFirst()))
            result.hasFamilySheet = true
            return result
        }

        // Case B: Our structured Sheet 2 ("账号与AppleID")
        if trimmedHeader.contains("账号邮箱") && trimmedHeader.contains("密码") {
            var result = parseStructuredAccountRows(header: trimmedHeader, dataRows: Array(nonEmpty.dropFirst()))
            result.hasAccountSheet = true
            result.hasGoogleColumns = trimmedHeader.contains(offerHeader)
            result.hasAppleRenewalColumn = trimmedHeader.contains(appleRenewalHeader)
            return result
        }

        // Case C: User's raw Excel layout — auto-detect 7-row Family Groups vs single-cell account rows
        let lines = nonEmpty.map { row -> String in
            let cells = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return cells.joined(separator: "\t")
        }

        let looksLikeFamilySheet = lines.count >= 3
            && (lines[0].contains("----") || SmartParser.matches(lines[0], pattern: #"(?:朋友|工作|父母|密保)\s*[:：]"#))
            && lines.dropFirst(2).contains { SmartParser.matches($0, pattern: #"\t\d{4,8}$"#) }

        if looksLikeFamilySheet {
            let groups = SmartParser.parseFamilyGroups(from: lines.joined(separator: "\n"))
            return ExcelImportResult(records: [], familyGroups: groups)
        }

        let accounts = SmartParser.parseAccounts(from: lines.joined(separator: "\n")).map(\.record)
        return ExcelImportResult(records: accounts, familyGroups: [])
    }

    private static func parseStructuredFamilyRows(_ rows: [[String]]) -> ExcelImportResult {
        var result = ExcelImportResult()
        var groups: [FamilyGroup] = []
        var current: FamilyGroup?
        var currentBlock: [[String]] = []

        func finishCurrent() {
            guard let g = current else { return }
            groups.append(g)
            result.fingerprints[g.id] = familyFingerprint(blockRows: currentBlock)
        }

        for row in rows {
            let role = row.indices.contains(0) ? row[0].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let info = row.indices.contains(1) ? row[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let right = row.indices.contains(2) ? row[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colStatus = row.indices.contains(3) ? row[3].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colCooldown = row.indices.contains(4) ? row[4].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colPlan = row.indices.contains(5) ? row[5].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colItemNote = row.indices.contains(6) ? row[6].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colGroupNote = row.indices.contains(7) ? row[7].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colApps = row.indices.contains(8) ? row[8].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colBalance = row.indices.contains(9) ? row[9].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colCurrency = row.indices.contains(10) ? row[10].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let colGroupID = row.indices.contains(familyIDColumn) ? row[familyIDColumn].trimmingCharacters(in: .whitespacesAndNewlines) : ""

            if role.contains("Apple ID") || role.contains("订阅") {
                finishCurrent()
                currentBlock = [row]
                let parsedApple = SmartParser.parseSingleLine(info)?.record
                let ren = SmartParser.firstMatch(right, pattern: #"(\d{8}|\d{4})"#, group: 1) ?? ""
                let groupName = right.isEmpty ? "家庭组" : right
                let parsedPlan = FamilyPlanType.allCases.first { $0.rawValue.caseInsensitiveCompare(colPlan) == .orderedSame }
                    ?? FamilyPlanType.infer(from: groupName)
                let parsedMaxSlots = SmartParser.firstMatch(colStatus, pattern: #"\d+/(\d+)"#, group: 1).flatMap(Int.init) ?? 5
                let appleNote = !colItemNote.isEmpty ? colItemNote : (parsedApple?.notes ?? "")

                let parsedAppsAndEmails = SubscribedApp.parseListWithEmails(colApps)

                current = FamilyGroup(
                    name: groupName,
                    planType: parsedPlan,
                    renewalDate: ren,
                    maxMembers: max(1, parsedMaxSlots),
                    appleID: FamilyAppleID(
                        email: parsedApple?.email ?? info,
                        password: parsedApple?.password ?? "",
                        securityQuestions: parsedApple?.securityQuestions ?? [],
                        birthday: parsedApple?.birthday ?? "",
                        region: parsedApple?.region ?? "",
                        cooldownEndAt: Cooldown72hHelper.parseStorageDate(colCooldown),
                        notes: appleNote,
                        subscribedApps: parsedAppsAndEmails.apps,
                        balanceAmount: RegionHelper.normalizeAmount(colBalance),
                        balanceCurrency: colCurrency,
                        subscribedAppEmails: parsedAppsAndEmails.emails
                    ),
                    masterAccount: FamilyMasterAccount(),
                    members: [],
                    notes: colGroupNote
                )
                if let fileID = UUID(uuidString: colGroupID) {
                    current?.id = fileID
                    result.fileIDs.insert(fileID)
                }
            } else if role.contains("主账号") || role.contains("主号") {
                if current != nil { currentBlock.append(row) }
                let parsedMaster = SmartParser.parseSingleLine(info)?.record
                let masterNote = !colItemNote.isEmpty ? colItemNote : (parsedMaster?.notes ?? "")
                current?.masterAccount = FamilyMasterAccount(
                    email: parsedMaster?.email ?? info,
                    password: parsedMaster?.password ?? "",
                    totpSecret: parsedMaster?.effectiveTOTPSecret ?? "",
                    recoveryEmail: parsedMaster?.effectiveRecoveryEmail ?? "",
                    expiry: right,
                    notes: masterNote
                )
            } else if role.contains("子账号") || role.contains("成员") {
                if current != nil { currentBlock.append(row) }
                if !info.isEmpty && !info.contains("空车位") {
                    current?.members.append(FamilyMember(email: info, expiry: right, note: colItemNote))
                }
            }
        }
        finishCurrent()
        result.familyGroups = groups
        return result
    }

    private static func parseStructuredAccountRows(header: [String], dataRows: [[String]]) -> ExcelImportResult {
        func col(_ row: [String], _ name: String) -> String {
            guard let idx = header.firstIndex(of: name), idx < row.count else { return "" }
            return row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func parseQA(_ raw: String, defaultLabel: String) -> SecurityQuestion? {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            if let k = SmartParser.firstMatch(t, pattern: #"^([^:：]+)[:：](.+)$"#, group: 1),
               let v = SmartParser.firstMatch(t, pattern: #"^([^:：]+)[:：](.+)$"#, group: 2) {
                return SecurityQuestion(label: k.trimmingCharacters(in: .whitespaces), answer: v.trimmingCharacters(in: .whitespaces))
            }
            return SecurityQuestion(label: defaultLabel, answer: t)
        }

        var result = ExcelImportResult()
        let exportedColumns = Array(accountHeaders.dropLast())

        for row in dataRows {
            let email = col(row, "账号邮箱")
            let password = col(row, "密码")
            guard !email.isEmpty || !password.isEmpty else { continue }

            let typeStr = col(row, "类型")
            let isApple = typeStr.lowercased().contains("apple")
            let qList = [
                parseQA(col(row, "密保1(朋友)"), defaultLabel: "朋友"),
                parseQA(col(row, "密保2(工作)"), defaultLabel: "工作"),
                parseQA(col(row, "密保3(父母)"), defaultLabel: "父母")
            ].compactMap { $0 }

            let status = AccountStatus(rawValue: col(row, "状态")) ?? .normal
            let tags = col(row, "标签")
                .components(separatedBy: CharacterSet(charactersIn: ",，"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let cooldownEndAt = isApple ? Cooldown72hHelper.parseStorageDate(col(row, "72h开放时间")) : nil
            let parsedAppsAndEmails = isApple ? SubscribedApp.parseListWithEmails(col(row, "订阅App")) : (apps: [], emails: [:])

            var record = AccountRecord(
                type: isApple ? .appleID : .email,
                email: email,
                password: password,
                recoveryEmail: isApple ? "" : col(row, "辅助邮箱"),
                totpSecret: isApple ? "" : TOTPGenerator.normalizeBase32(col(row, "2FA密钥")),
                securityQuestions: isApple ? qList : [],
                birthday: isApple ? col(row, "出生日期") : "",
                region: isApple ? col(row, "国家地区") : "",
                cooldownEndAt: cooldownEndAt,
                status: status,
                tags: tags,
                notes: col(row, "备注"),
                pinned: col(row, "置顶") == "是",
                updatedAt: Date(),
                subscribedApps: parsedAppsAndEmails.apps,
                balanceAmount: isApple ? RegionHelper.normalizeAmount(col(row, "剩余金额")) : "",
                balanceCurrency: isApple ? col(row, "币种") : "",
                saleStatus: EmailSaleStatus(rawValue: col(row, "销售状态")) ?? .unsold,
                subscriptionMethod: EmailSubscriptionMethod(rawValue: col(row, "订阅方式")) ?? .unset,
                membershipTier: isApple ? .none : EmailMembershipTier.fromString(col(row, "会员类型")),
                subscriptionExpiry: isApple ? "" : col(row, "订阅到期时间"),
                subscribedAppEmails: parsedAppsAndEmails.emails,
                nurtureEndAt: Cooldown72hHelper.parseStorageDate(col(row, nurtureEndHeader).isEmpty ? col(row, legacyNurtureEndHeader) : col(row, nurtureEndHeader)),
                nurtureDevice: NurtureDevice.fromString(col(row, nurtureDeviceHeader)),
                nurtureApps: SubscribedApp.parseList(col(row, nurtureAppsHeader)),
                offerEligibility: EmailOfferEligibility.fromString(col(row, offerHeader)),
                appleRenewalDate: col(row, appleRenewalHeader)
            ).sanitized

            if let fileID = UUID(uuidString: col(row, recordIDHeader)) {
                record.id = fileID
                result.fileIDs.insert(fileID)
            }
            result.fingerprints[record.id] = accountFingerprint(cells: exportedColumns.map { col(row, $0) })
            result.records.append(record)
        }
        return result
    }

    // MARK: - CSV Parser

    static func parseCSVRows(_ text: String) -> [[String]] {
        let s = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var rows: [[String]] = []
        var row: [String] = []
        var cur = ""
        var inQuotes = false
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"", i + 1 < chars.count, chars[i + 1] == "\"" {
                    cur.append("\"")
                    i += 2
                    continue
                } else if ch == "\"" {
                    inQuotes = false
                } else {
                    cur.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(cur.trimmingCharacters(in: .whitespaces))
                    cur = ""
                } else if ch == "\r" {
                    // ignore CR
                } else if ch == "\n" || ch == "\r\n" {
                    row.append(cur.trimmingCharacters(in: .whitespaces))
                    rows.append(row)
                    row = []
                    cur = ""
                } else {
                    cur.append(ch)
                }
            }
            i += 1
        }
        if !cur.isEmpty || !row.isEmpty {
            row.append(cur.trimmingCharacters(in: .whitespaces))
            rows.append(row)
        }
        return rows.filter { $0.contains { !$0.isEmpty } }
    }

    // MARK: - XML & Stored ZIP Helpers

    private static func escapeCSVCell(_ val: String) -> String {
        if val.contains(",") || val.contains("\"") || val.contains("\n") || val.contains("\r") {
            return "\"" + val.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return val
    }

    private static func xmlEscape(_ str: String) -> String {
        str.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func columnLetter(_ index: Int) -> String {
        var result = ""
        var num = index + 1
        while num > 0 {
            let rem = (num - 1) % 26
            result = String(UnicodeScalar(65 + rem)!) + result
            num = (num - 1) / 26
        }
        return result
    }

    private static func buildWorksheetXML(rows: [[String]], colWidths: [Int], styleForRow: (Int) -> Int) -> String {
        let colsXML = colWidths.enumerated().map { idx, w in
            #"<col min="\#(idx + 1)" max="\#(idx + 1)" width="\#(w)" customWidth="1"/>"#
        }.joined()

        let rowsXML = rows.enumerated().map { rIdx, row in
            let styleID = styleForRow(rIdx)
            let styleAttr = styleID > 0 ? #" s="\#(styleID)""# : ""
            let cells = row.enumerated().map { cIdx, val in
                let ref = "\(columnLetter(cIdx))\(rIdx + 1)"
                return #"<c r="\#(ref)" t="inlineStr"\#(styleAttr)><is><t>\#(xmlEscape(val))</t></is></c>"#
            }.joined()
            return #"<row r="\#(rIdx + 1)">\#(cells)</row>"#
        }.joined()

        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><cols>\#(colsXML)</cols><sheetData>\#(rowsXML)</sheetData></worksheet>"#
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func buildStoredZip(_ entries: [(name: String, content: String)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let payloadData = Data(entry.content.utf8)
            let crc = crc32(payloadData)
            let localOffset = UInt32(archive.count)

            var local = Data()
            local.appendLE(UInt32(0x0403_4B50))
            local.appendLE(UInt16(20))
            local.appendLE(UInt16(0x0800)) // UTF-8
            local.appendLE(UInt16(0))      // Stored
            local.appendLE(UInt16(0))      // time
            local.appendLE(UInt16(0))      // date
            local.appendLE(crc)
            local.appendLE(UInt32(payloadData.count))
            local.appendLE(UInt32(payloadData.count))
            local.appendLE(UInt16(nameData.count))
            local.appendLE(UInt16(0))      // extra len
            local.append(nameData)
            local.append(payloadData)
            archive.append(local)

            var cd = Data()
            cd.appendLE(UInt32(0x0201_4B50))
            cd.appendLE(UInt16(20))
            cd.appendLE(UInt16(20))
            cd.appendLE(UInt16(0x0800))
            cd.appendLE(UInt16(0))
            cd.appendLE(UInt16(0))
            cd.appendLE(UInt16(0))
            cd.appendLE(crc)
            cd.appendLE(UInt32(payloadData.count))
            cd.appendLE(UInt32(payloadData.count))
            cd.appendLE(UInt16(nameData.count))
            cd.appendLE(UInt16(0))
            cd.appendLE(UInt16(0))
            cd.appendLE(UInt16(0))
            cd.appendLE(UInt16(0))
            cd.appendLE(UInt32(0))
            cd.appendLE(localOffset)
            cd.append(nameData)
            centralDirectory.append(cd)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        var eocd = Data()
        eocd.appendLE(UInt32(0x0605_4B50))
        eocd.appendLE(UInt16(0))
        eocd.appendLE(UInt16(0))
        eocd.appendLE(UInt16(entries.count))
        eocd.appendLE(UInt16(entries.count))
        eocd.appendLE(cdSize)
        eocd.appendLE(cdOffset)
        eocd.appendLE(UInt16(0))
        archive.append(eocd)
        return archive
    }

    enum ZipError: Error {
        case invalidArchive
        case decompressionFailed
    }

    private static func readZipEntries(from data: Data) throws -> [String: Data] {
        let bytes = Array(data)
        guard bytes.count >= 22 else { throw ZipError.invalidArchive }

        var eocdOffset = -1
        let minOffset = max(0, bytes.count - 65_557)
        for i in stride(from: bytes.count - 22, through: minOffset, by: -1) {
            if bytes.readUInt32LE(at: i) == 0x0605_4B50 {
                eocdOffset = i
                break
            }
        }
        guard eocdOffset >= 0 else { throw ZipError.invalidArchive }

        let totalEntries = Int(bytes.readUInt16LE(at: eocdOffset + 10))
        var cdPtr = Int(bytes.readUInt32LE(at: eocdOffset + 16))
        var results: [String: Data] = [:]

        for _ in 0..<totalEntries {
            guard cdPtr + 46 <= bytes.count, bytes.readUInt32LE(at: cdPtr) == 0x0201_4B50 else { break }
            let method = bytes.readUInt16LE(at: cdPtr + 10)
            let compSize = Int(bytes.readUInt32LE(at: cdPtr + 20))
            let uncompSize = Int(bytes.readUInt32LE(at: cdPtr + 24))
            let nameLen = Int(bytes.readUInt16LE(at: cdPtr + 28))
            let extraLen = Int(bytes.readUInt16LE(at: cdPtr + 30))
            let commentLen = Int(bytes.readUInt16LE(at: cdPtr + 32))
            let localOffset = Int(bytes.readUInt32LE(at: cdPtr + 42))

            guard cdPtr + 46 + nameLen <= bytes.count else { break }
            let name = String(decoding: bytes[(cdPtr + 46)..<(cdPtr + 46 + nameLen)], as: UTF8.self)
            cdPtr += 46 + nameLen + extraLen + commentLen

            guard name == "xl/sharedStrings.xml" || (name.hasPrefix("xl/worksheets/sheet") && name.hasSuffix(".xml")) else {
                continue
            }

            guard localOffset + 30 <= bytes.count, bytes.readUInt32LE(at: localOffset) == 0x0403_4B50 else {
                continue
            }
            let lNameLen = Int(bytes.readUInt16LE(at: localOffset + 26))
            let lExtraLen = Int(bytes.readUInt16LE(at: localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= bytes.count else { continue }

            let slice = Data(bytes[dataStart..<(dataStart + compSize)])
            if method == 0 {
                results[name] = slice
            } else if method == 8 {
                results[name] = try inflateRawDeflate(slice, expectedSize: uncompSize)
            }
        }
        return results
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        if compressed.isEmpty { return Data() }
        var dstCapacity = max(expectedSize + 64, max(compressed.count * 6, 65_536))
        for _ in 0..<4 {
            var dst = [UInt8](repeating: 0, count: dstCapacity)
            let decodedSize = compressed.withUnsafeBytes { srcRaw -> Int in
                guard let srcPtr = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(
                    &dst,
                    dstCapacity,
                    srcPtr,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
            if decodedSize > 0 && decodedSize < dstCapacity {
                return Data(dst.prefix(decodedSize))
            }
            dstCapacity *= 4
        }
        throw ZipError.decompressionFailed
    }
}

// MARK: - Byte & XML Helpers

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

private extension Array where Element == UInt8 {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}

private final class SharedStringsXMLParser: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var inSI = false
    private var inT = false
    private var currentSI = ""

    static func parse(data: Data) -> [String] {
        let p = SharedStringsXMLParser()
        let xml = XMLParser(data: data)
        xml.delegate = p
        xml.parse()
        return p.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" {
            inSI = true
            currentSI = ""
        } else if elementName == "t" && inSI {
            inT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inT { currentSI += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" {
            inT = false
        } else if elementName == "si" {
            inSI = false
            strings.append(currentSI)
        }
    }
}

private final class WorksheetXMLParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private var rows: [[String]] = []
    private var currentRow: [Int: String] = [:]
    private var maxColIndex = -1
    private var currentCellType = ""
    private var currentColIndex = 0
    private var inValue = false
    private var inText = false
    private var buffer = ""

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    static func parse(data: Data, sharedStrings: [String]) -> [[String]] {
        let p = WorksheetXMLParser(sharedStrings: sharedStrings)
        let xml = XMLParser(data: data)
        xml.delegate = p
        xml.parse()
        return p.rows
    }

    private func colIndex(fromCellRef ref: String) -> Int {
        var idx = 0
        for ch in ref {
            if ch >= "A" && ch <= "Z" {
                idx = idx * 26 + Int(ch.asciiValue! - 64)
            } else if ch >= "a" && ch <= "z" {
                idx = idx * 26 + Int(ch.asciiValue! - 96)
            } else {
                break
            }
        }
        return max(0, idx - 1)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "row" {
            currentRow = [:]
            maxColIndex = -1
        } else if elementName == "c" {
            currentCellType = attributeDict["t"] ?? ""
            if let ref = attributeDict["r"] {
                currentColIndex = colIndex(fromCellRef: ref)
            } else {
                currentColIndex = maxColIndex + 1
            }
            buffer = ""
        } else if elementName == "v" {
            inValue = true
            buffer = ""
        } else if elementName == "t" {
            inText = true
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue || inText {
            buffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "v" {
            inValue = false
            let resolved: String
            if currentCellType == "s", let idx = Int(buffer.trimmingCharacters(in: .whitespacesAndNewlines)), idx < sharedStrings.count {
                resolved = sharedStrings[idx]
            } else {
                resolved = buffer
            }
            currentRow[currentColIndex] = resolved
            maxColIndex = max(maxColIndex, currentColIndex)
        } else if elementName == "t" {
            inText = false
            let prev = currentRow[currentColIndex] ?? ""
            currentRow[currentColIndex] = prev + buffer
            maxColIndex = max(maxColIndex, currentColIndex)
        } else if elementName == "row" {
            guard maxColIndex >= 0 else { return }
            var dense: [String] = []
            for i in 0...maxColIndex {
                dense.append(currentRow[i] ?? "")
            }
            rows.append(dense)
        }
    }
}
