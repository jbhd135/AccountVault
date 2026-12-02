import XCTest
@testable import AccountVault

final class AccountVaultTests: XCTestCase {

    func testRFC6238TOTPVector() {
        // RFC 6238 SHA-1 test vector: secret "12345678901234567890" = GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ
        // At T = 59s (counter = 1), expected 6-digit TOTP is 287082
        let date = Date(timeIntervalSince1970: 59)
        let result = TOTPGenerator.generate(secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", at: date)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.code, "287082")
        XCTAssertEqual(result?.formatted, "287 082")
        XCTAssertEqual(TOTPGenerator.build2faLiveURL("jbsw y3dp ehpk 3pxp"), "https://2fa.live/tok/JBSWY3DPEHPK3PXP")
    }

    func testParseAllFourAccountFormats() {
        let bulk = """
        demo.apple@example.com----密码：Pass1122a----朋友：Aa95----工作：Bb65----父母：Cc38----1974/6/2----土耳其
        demo.colon@example.com:MyPass9988:JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP
        demo.dash@example.com DashPass88—abcd efgh ijkl mnop qrst uvwx 2345 67ab
        [demo.pipe@example.com|PipePass@@@|backup.box@example.com|mnbv cxza qwer tyui 2345 67ab cdef ghij](mailto:demo.pipe@example.com|PipePass@@@|backup.box@example.com|mnbv%20cxza%20qwer%20tyui%202345%2067ab%20cdef%20ghij)
        """

        let parsed = SmartParser.parseAccounts(from: bulk)
        XCTAssertEqual(parsed.count, 4)

        // 1. Apple ID (no 2FA!)
        let a = parsed[0].record
        XCTAssertEqual(a.type, .appleID)
        XCTAssertEqual(a.email, "demo.apple@example.com")
        XCTAssertEqual(a.password, "Pass1122a")
        XCTAssertEqual(a.securityQuestions.count, 3)
        XCTAssertEqual(a.birthday, "1974/6/2")
        XCTAssertEqual(a.region, "土耳其")
        XCTAssertEqual(a.effectiveTOTPSecret, "")

        // 2. Colon email + continuous 32-char Base32
        let b = parsed[1].record
        XCTAssertEqual(b.type, .email)
        XCTAssertEqual(b.email, "demo.colon@example.com")
        XCTAssertEqual(b.password, "MyPass9988")
        XCTAssertEqual(b.effectiveTOTPSecret, "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP")

        // 3. Space + em-dash + 8x4 lowercase Base32
        let c = parsed[2].record
        XCTAssertEqual(c.type, .email)
        XCTAssertEqual(c.email, "demo.dash@example.com")
        XCTAssertEqual(c.password, "DashPass88")
        XCTAssertEqual(c.effectiveTOTPSecret, "ABCDEFGHIJKLMNOPQRSTUVWX234567AB")

        // 4. Pipe + recovery email + grouped Base32 + markdown mailto wrapper
        let d = parsed[3].record
        XCTAssertEqual(d.type, .email)
        XCTAssertEqual(d.email, "demo.pipe@example.com")
        XCTAssertEqual(d.password, "PipePass@@@")
        XCTAssertEqual(d.recoveryEmail, "backup.box@example.com")
        XCTAssertEqual(d.effectiveTOTPSecret, "MNBVCXZAQWERTYUI234567ABCDEFGHIJ")
    }

    func testUnifiedCopyFormatAndRoundTrip() {
        let emailRec = AccountRecord(
            type: .email,
            email: "roundtrip@example.com",
            password: "Secret#2026",
            recoveryEmail: "helper@example.com",
            totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"
        )
        let formatted = ClipboardHelper.formatStandardCopyText(for: emailRec)
        XCTAssertTrue(formatted.contains("邮箱：roundtrip@example.com"))
        XCTAssertTrue(formatted.contains("密码：Secret#2026"))
        XCTAssertTrue(formatted.contains("谷歌身份验证码获取地址（浏览器回车可获得）：https://2fa.live/tok/JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"))
        XCTAssertTrue(formatted.contains("辅助邮箱：helper@example.com"))

        let reparsed = SmartParser.parseAccounts(from: formatted)
        XCTAssertEqual(reparsed.count, 1)
        XCTAssertEqual(reparsed[0].record.email, "roundtrip@example.com")
        XCTAssertEqual(reparsed[0].record.password, "Secret#2026")
        XCTAssertEqual(reparsed[0].record.recoveryEmail, "helper@example.com")
        XCTAssertEqual(reparsed[0].record.effectiveTOTPSecret, "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP")
    }

    func testSevenRowFamilyGroupParseAndExpiry() {
        let sevenRows = [
            "demo.apple@example.com----密码：Pass1122a----朋友：Aa95----工作：Bb65----父母：Cc38----1974/6/2----土耳其\t5x长期续费1221",
            "demo.master@example.com Pass1122\t1213",
            "member1@example.com\t1207",
            "member2@example.com\t1207",
            "member3@example.com\t1225",
            "member4@example.com\t20270313",
            "member5@example.com\t1214"
        ].joined(separator: "\n")

        let groups = SmartParser.parseFamilyGroups(from: sevenRows)
        XCTAssertEqual(groups.count, 1)
        let g = groups[0]
        XCTAssertEqual(g.name, "5x长期续费1221")
        XCTAssertEqual(g.renewalDate, "1221")
        XCTAssertEqual(g.appleID.email, "demo.apple@example.com")
        XCTAssertEqual(g.appleID.region, "土耳其")
        XCTAssertEqual(g.masterAccount.email, "demo.master@example.com")
        XCTAssertEqual(g.masterAccount.password, "Pass1122")
        XCTAssertEqual(g.masterAccount.expiry, "1213")
        XCTAssertEqual(g.members.count, 5)
        XCTAssertEqual(g.members[3].expiry, "20270313")

        // Verify expiry shorthand & +1 month renewal
        let ref = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let info = ExpiryDateHelper.parse("1207", referenceDate: ref)
        XCTAssertTrue(info.valid)
        XCTAssertEqual(info.daysLeft, 6)
        XCTAssertEqual(info.status, .soon)
        XCTAssertEqual(ExpiryDateHelper.renew("1207", addingMonths: 1, referenceDate: ref), "20270107")
    }

    func testTwoSheetXLSXRoundTrip() throws {
        let baseNow = Date(timeIntervalSince1970: 1_796_140_800) // fixed deterministic timestamp
        let cooldownTarget = Cooldown72hHelper.newTargetDate(from: baseNow)

        let rec = AccountRecord(
            type: .email,
            email: "xlsx.test@example.com",
            password: "Pwd!2026",
            recoveryEmail: "rec@example.com",
            totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"
        )
        let appleRec = AccountRecord(
            type: .appleID,
            email: "apple.timer@example.com",
            password: "AppleTimerPwd",
            region: "土耳其",
            cooldownEndAt: cooldownTarget
        )
        let group = FamilyGroup(
            name: "5x长期续费1221",
            renewalDate: "1221",
            appleID: FamilyAppleID(
                email: "apple.xlsx@example.com",
                password: "ApplePwd",
                region: "土耳其",
                cooldownEndAt: cooldownTarget
            ),
            masterAccount: FamilyMasterAccount(email: "master.xlsx@example.com", password: "MasterPwd", expiry: "1213"),
            members: [FamilyMember(email: "sub1@example.com", expiry: "1207")]
        )

        let xlsxData = ExcelCodec.exportXLSX(records: [rec, appleRec], familyGroups: [group])
        XCTAssertGreaterThan(xlsxData.count, 500)

        let imported = try ExcelCodec.importXLSX(data: xlsxData)
        XCTAssertEqual(imported.familyGroups.count, 1)
        XCTAssertEqual(imported.familyGroups[0].appleID.email, "apple.xlsx@example.com")
        XCTAssertEqual(imported.familyGroups[0].members.count, 1)
        XCTAssertEqual(imported.familyGroups[0].members[0].email, "sub1@example.com")
        XCTAssertNotNil(imported.familyGroups[0].appleID.cooldownEndAt)
        XCTAssertEqual(
            Int(imported.familyGroups[0].appleID.cooldownEndAt!.timeIntervalSince1970),
            Int(cooldownTarget.timeIntervalSince1970)
        )

        XCTAssertEqual(imported.records.count, 2)
        XCTAssertEqual(imported.records[0].email, "xlsx.test@example.com")
        XCTAssertEqual(imported.records[0].effectiveTOTPSecret, "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP")
        XCTAssertEqual(imported.records[1].email, "apple.timer@example.com")
        XCTAssertNotNil(imported.records[1].cooldownEndAt)
        XCTAssertEqual(
            Int(imported.records[1].cooldownEndAt!.timeIntervalSince1970),
            Int(cooldownTarget.timeIntervalSince1970)
        )
    }

    func testCooldown72hHelper() {
        let idle = Cooldown72hHelper.evaluate(endAt: nil)
        XCTAssertEqual(idle.state, .idle)

        let start = Date(timeIntervalSince1970: 1_796_140_800)
        let target = Cooldown72hHelper.newTargetDate(from: start)
        let full = Cooldown72hHelper.evaluate(endAt: target, now: start)
        XCTAssertEqual(full.state, .counting)
        XCTAssertEqual(full.remainingSeconds, 72 * 3600)
        XCTAssertEqual(full.countdownText, "72:00:00")

        let afterOneSec = Cooldown72hHelper.evaluate(endAt: target, now: start.addingTimeInterval(1))
        XCTAssertEqual(afterOneSec.state, .counting)
        XCTAssertEqual(afterOneSec.countdownText, "71:59:59")

        // Reset from a later moment restarts a fresh 72h window
        let later = start.addingTimeInterval(3600 * 10)
        let resetTarget = Cooldown72hHelper.newTargetDate(from: later)
        let resetInfo = Cooldown72hHelper.evaluate(endAt: resetTarget, now: later)
        XCTAssertEqual(resetInfo.state, .counting)
        XCTAssertEqual(resetInfo.countdownText, "72:00:00")

        // Once 72h elapsed, state transitions to .ready
        let ready = Cooldown72hHelper.evaluate(endAt: target, now: target.addingTimeInterval(5))
        XCTAssertEqual(ready.state, .ready)
        XCTAssertEqual(ready.remainingSeconds, 0)
        XCTAssertEqual(ready.countdownText, "00:00:00")

        // Storage date round-trip
        let encoded = Cooldown72hHelper.formatStorageDate(target)
        let decoded = Cooldown72hHelper.parseStorageDate(encoded)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(Int(decoded!.timeIntervalSince1970), Int(target.timeIntervalSince1970))
    }

    func testLegacyV1DatabaseBackwardCompatibility() throws {
        // Simulate a v1.0.1 VaultDatabase JSON lacking planType, appleID.notes, masterAccount.notes, deletedIDs, and Supabase settings
        let legacyJSON = """
        {
          "version": 1,
          "records": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "type": "apple_id",
              "email": "legacy.apple@example.com",
              "password": "OldPassword1",
              "region": "土耳其",
              "notes": "旧版备注"
            }
          ],
          "familyGroups": [
            {
              "id": "22222222-2222-2222-2222-222222222222",
              "name": "20x长期车队1225",
              "renewalDate": "1225",
              "maxMembers": 5,
              "appleID": {
                "email": "legacy.apple@example.com",
                "password": "OldPassword1",
                "region": "土耳其"
              },
              "masterAccount": {
                "email": "legacy.master@example.com",
                "password": "MasterOld",
                "expiry": "1225"
              },
              "members": [
                {
                  "id": "33333333-3333-3333-3333-333333333333",
                  "email": "legacy.sub@example.com",
                  "expiry": "1207"
                }
              ],
              "notes": "旧组备注"
            }
          ],
          "settings": {
            "cloudDriveName": "iCloud Drive",
            "syncFormat": "xlsx",
            "autoSyncEnabled": true,
            "faceIDEnabled": false
          }
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let db = try decoder.decode(VaultDatabase.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(db.records.count, 1)
        XCTAssertEqual(db.records[0].notes, "旧版备注")
        XCTAssertEqual(db.familyGroups.count, 1)
        XCTAssertEqual(db.familyGroups[0].planType, .twentyX)
        XCTAssertEqual(db.familyGroups[0].notes, "旧组备注")
        XCTAssertEqual(db.familyGroups[0].appleID.notes, "")
        XCTAssertEqual(db.familyGroups[0].masterAccount.notes, "")
        XCTAssertTrue(db.deletedRecordIDs.isEmpty)
        XCTAssertTrue(db.settings.supabaseURL.isEmpty)
    }

    func testFamilyPlanTypesAndAllNotesXLSXRoundTrip() throws {
        let group = FamilyGroup(
            name: "Pro大客户专车1230",
            planType: .pro,
            renewalDate: "1230",
            maxMembers: 6,
            appleID: FamilyAppleID(
                email: "pro.apple@example.com",
                password: "ProApplePwd",
                region: "美国",
                notes: "美区礼品卡余额充足"
            ),
            masterAccount: FamilyMasterAccount(
                email: "pro.master@example.com",
                password: "ProMasterPwd",
                expiry: "1230",
                notes: "管理员主号已绑定备邮"
            ),
            members: [
                FamilyMember(email: "vip1@example.com", expiry: "20270115", note: "微信张三已付年费"),
                FamilyMember(email: "vip2@example.com", expiry: "1220", note: "客户李四")
            ],
            notes: "Pro 专属车队备注"
        )

        let xlsx = ExcelCodec.exportXLSX(records: [], familyGroups: [group])
        let imported = try ExcelCodec.importXLSX(data: xlsx)
        XCTAssertEqual(imported.familyGroups.count, 1)
        let g = imported.familyGroups[0]
        XCTAssertEqual(g.planType, .pro)
        XCTAssertEqual(g.maxMembers, 6)
        XCTAssertEqual(g.notes, "Pro 专属车队备注")
        XCTAssertEqual(g.appleID.notes, "美区礼品卡余额充足")
        XCTAssertEqual(g.masterAccount.notes, "管理员主号已绑定备邮")
        XCTAssertEqual(g.members.count, 2)
        XCTAssertEqual(g.members[0].note, "微信张三已付年费")
        XCTAssertEqual(g.members[1].note, "客户李四")
    }

    func testFamilySectionPasteHelpers() {
        let appleText = "paste.apple@example.com----密码：Ap123----朋友：Tom----工作：Dev----父母：City----1992/3/4----日本\t20x日区续费1220"
        let appleParsed = SmartParser.parseAppleIDInput(appleText)
        XCTAssertNotNil(appleParsed)
        XCTAssertEqual(appleParsed?.appleID.email, "paste.apple@example.com")
        XCTAssertEqual(appleParsed?.appleID.password, "Ap123")
        XCTAssertEqual(appleParsed?.appleID.securityQuestions.count, 3)
        XCTAssertEqual(appleParsed?.appleID.region, "日本")
        XCTAssertEqual(appleParsed?.groupNameHint, "20x日区续费1220")
        XCTAssertEqual(FamilyPlanType.infer(from: appleParsed?.groupNameHint ?? ""), .twentyX)

        let masterText = "paste.master@example.com MasterPass99 JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP\t1218"
        let masterParsed = SmartParser.parseMasterInput(masterText)
        XCTAssertNotNil(masterParsed)
        XCTAssertEqual(masterParsed?.email, "paste.master@example.com")
        XCTAssertEqual(masterParsed?.password, "MasterPass99")
        XCTAssertEqual(masterParsed?.totpSecret, "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP")
        XCTAssertEqual(masterParsed?.expiry, "1218")

        let subLines = """
        sub1@example.com\t1207\t客户A
        sub2@example.com 20270201 客户B
        sub3@example.com
        """
        let subs = SmartParser.parseSubAccountLines(from: subLines)
        XCTAssertEqual(subs.count, 3)
        XCTAssertEqual(subs[0].email, "sub1@example.com")
        XCTAssertEqual(subs[0].expiry, "1207")
        XCTAssertEqual(subs[0].note, "客户A")
        XCTAssertEqual(subs[1].email, "sub2@example.com")
        XCTAssertEqual(subs[1].expiry, "20270201")
        XCTAssertEqual(subs[1].note, "客户B")
        XCTAssertEqual(subs[2].email, "sub3@example.com")
    }

    func testEncryptedBackupAndWrongPasswordRejection() throws {
        let db = VaultDatabase(
            records: [
                AccountRecord(type: .email, email: "e2ee@example.com", password: "TopSecret", notes: "重要备注")
            ],
            familyGroups: [
                FamilyGroup(name: "Pro测试组", planType: .pro, notes: "加密同步备注")
            ]
        )

        let encrypted = try VaultBackupCodec.exportBackup(database: db, password: "MyStrongPassword#2026")
        switch VaultBackupCodec.inspect(data: encrypted) {
        case .encrypted(let envelope):
            let restored = try VaultBackupCodec.decrypt(envelope: envelope, password: "MyStrongPassword#2026")
            XCTAssertEqual(restored.records.count, 1)
            XCTAssertEqual(restored.records[0].email, "e2ee@example.com")
            XCTAssertEqual(restored.records[0].notes, "重要备注")
            XCTAssertEqual(restored.familyGroups.count, 1)
            XCTAssertEqual(restored.familyGroups[0].planType, .pro)

            XCTAssertThrowsError(try VaultBackupCodec.decrypt(envelope: envelope, password: "WrongPassword"))
        default:
            XCTFail("Expected encrypted backup envelope")
        }

        let plain = try VaultBackupCodec.exportBackup(database: db, password: nil)
        switch VaultBackupCodec.inspect(data: plain) {
        case .plain(let restored):
            XCTAssertEqual(restored.records.count, 1)
            XCTAssertEqual(restored.familyGroups[0].planType, .pro)
        default:
            XCTFail("Expected plain backup")
        }
    }

    func testMultiDeviceMergeWithTombstones() {
        let t1 = Date(timeIntervalSince1970: 1_796_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)

        let sharedID = UUID()
        let deletedID = UUID()
        let phoneBOnlyID = UUID()

        let local = VaultDatabase(
            records: [
                AccountRecord(id: sharedID, type: .email, email: "shared@example.com", password: "Old", notes: "旧备注", updatedAt: t1),
                AccountRecord(id: deletedID, type: .email, email: "to.delete@example.com", password: "Pwd", updatedAt: t1)
            ],
            deletedRecordIDs: [:]
        )

        let remote = VaultDatabase(
            records: [
                AccountRecord(id: sharedID, type: .email, email: "shared@example.com", password: "New", notes: "新备注", updatedAt: t2),
                AccountRecord(id: phoneBOnlyID, type: .appleID, email: "phoneb@example.com", password: "Ap", region: "美区", updatedAt: t2)
            ],
            deletedRecordIDs: [deletedID.uuidString: t3]
        )

        let merged = VaultMergeEngine.merge(local: local, remote: remote, now: t3)
        XCTAssertEqual(merged.records.count, 2)
        XCTAssertNil(merged.records.first { $0.id == deletedID })
        XCTAssertEqual(merged.records.first { $0.id == sharedID }?.notes, "新备注")
        XCTAssertEqual(merged.records.first { $0.id == sharedID }?.password, "New")
        XCTAssertNotNil(merged.records.first { $0.id == phoneBOnlyID })
    }

    func testSupabaseConfigCodeRoundTrip() {
        let cfg = SupabaseConfig(url: "https://demo12345.supabase.co/", anonKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.test")
        XCTAssertTrue(cfg.isValid)
        let code = cfg.encodeConfigCode()
        XCTAssertTrue(code.hasPrefix("avcfg://"))
        let decoded = SupabaseConfig.decodeConfigCode(code)
        XCTAssertEqual(decoded?.url, "https://demo12345.supabase.co")
        XCTAssertEqual(decoded?.anonKey, "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.test")
        XCTAssertNil(SupabaseConfig.decodeConfigCode("invalid-string"))
    }
}
