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

    func testFamilyUsageHierarchyResolution() {
        let groupA = FamilyGroup(
            name: "5x主力1221",
            planType: .fiveX,
            appleID: FamilyAppleID(email: "Apple.Root@Example.com", region: "土耳其"),
            masterAccount: FamilyMasterAccount(email: "Master.Host@Example.com", expiry: "1213"),
            members: [
                FamilyMember(email: "Sub.One@Example.com", expiry: "1207"),
                FamilyMember(email: "Sub.Two@Example.com", expiry: "1225")
            ]
        )
        let groupB = FamilyGroup(
            name: "Pro备胎组",
            planType: .pro,
            appleID: FamilyAppleID(email: "Apple.Root@Example.com", region: "美区"),
            masterAccount: FamilyMasterAccount(email: "Sub.Two@Example.com", expiry: "0115"),
            members: []
        )
        let groups = [groupA, groupB]

        let rootHits = VaultStore.resolveFamilyUsages(forEmail: "  apple.root@example.com ", in: groups)
        XCTAssertEqual(rootHits.count, 2)
        XCTAssertEqual(rootHits[0].groupID, groupA.id)
        XCTAssertEqual(rootHits[0].role, .appleID)
        XCTAssertNil(rootHits[0].slotIndex)
        XCTAssertEqual(rootHits[1].groupID, groupB.id)
        XCTAssertEqual(rootHits[1].role, .appleID)

        let masterHits = VaultStore.resolveFamilyUsages(forEmail: "master.host@example.com", in: groups)
        XCTAssertEqual(masterHits.count, 1)
        XCTAssertEqual(masterHits[0].role, .master)
        XCTAssertNil(masterHits[0].slotIndex)

        let subTwoHits = VaultStore.resolveFamilyUsages(forEmail: "sub.two@example.com", in: groups)
        XCTAssertEqual(subTwoHits.count, 2)
        XCTAssertEqual(subTwoHits[0].role, .member)
        XCTAssertEqual(subTwoHits[0].slotIndex, 1)
        XCTAssertEqual(subTwoHits[0].shortRoleLabel, "子#2")
        XCTAssertEqual(subTwoHits[1].role, .master)
        XCTAssertNil(subTwoHits[1].slotIndex)

        let unusedHits = VaultStore.resolveFamilyUsages(forEmail: "free.account@example.com", in: groups)
        XCTAssertTrue(unusedHits.isEmpty)
    }

    func testFamilyHierarchyIndexIgnoresEmptyEmails() {
        let group = FamilyGroup(
            name: "空槽测试",
            appleID: FamilyAppleID(email: ""),
            masterAccount: FamilyMasterAccount(email: "  "),
            members: [FamilyMember(email: ""), FamilyMember(email: "real@example.com")]
        )
        let index = FamilyHierarchyIndex.build([group])
        XCTAssertEqual(index.count, 1)
        XCTAssertEqual(index["real@example.com"]?.first?.slotIndex, 1)
        XCTAssertTrue(FamilyHierarchyIndex.resolve(forEmail: "   ", in: [group]).isEmpty)
    }

    func testExpandedIDCodecRoundTrip() {
        let ids: Set<UUID> = [UUID(), UUID(), UUID()]
        let raw = ExpandedIDCodec.encode(ids)
        XCTAssertEqual(ExpandedIDCodec.decode(raw), ids)
        XCTAssertTrue(ExpandedIDCodec.decode("").isEmpty)
        XCTAssertTrue(ExpandedIDCodec.decode("not-a-uuid,,").isEmpty)
    }

    func testSubscribedAppParsing() {
        let parsed = SubscribedApp.parseList("gemini、Google One / 相册, notebook, maps, unknown")
        XCTAssertEqual(parsed, [.notebookLM, .googlePhotos, .googleOne, .googleMaps, .gemini])
        XCTAssertEqual(SubscribedApp.parseList("google"), [.google])
        XCTAssertEqual(SubscribedApp.joined([.googleCalendar, .gemini]), "Google 日历、Gemini")

        // 旧名称向后兼容迁移
        let legacyDecoded = SubscribedApp.decodeLenient(["谷歌云盘", "NotebookLM", "谷歌相册", "Google Calendar", "Google Maps"])
        XCTAssertEqual(legacyDecoded, [.googleCalendar, .notebookLM, .googlePhotos, .googleMaps, .googleDrive])
        let legacyMap = SubscribedApp.sanitizeEmailMap(
            ["谷歌云盘": "host@example.com"],
            allowedApps: [.googleDrive]
        )
        XCTAssertEqual(legacyMap, [SubscribedApp.googleDrive.rawValue: "host@example.com"])
    }

    func testBalanceFormatting() {
        XCTAssertEqual(RegionHelper.formatBalance("125.50", currency: "", region: "土耳其"), "₺125.50")
        XCTAssertEqual(RegionHelper.formatBalance("125.50", currency: "$", region: "土耳其"), "$125.50")
        XCTAssertNil(RegionHelper.formatBalance("  ", currency: "", region: "美国"))
        XCTAssertEqual(RegionHelper.normalizeAmount("1,250.50"), "1250.50")
        XCTAssertEqual(RegionHelper.normalizeAmount("12,5"), "12.5")
    }

    func testCooldownAdjust() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let end10 = now.addingTimeInterval(10 * 3600)
        XCTAssertEqual(Cooldown72hHelper.adjusted(endAt: end10, byHours: 1, now: now), now.addingTimeInterval(11 * 3600))
        XCTAssertEqual(Cooldown72hHelper.adjusted(endAt: end10, byHours: -12, now: now), now.addingTimeInterval(-2 * 3600))
        XCTAssertEqual(Cooldown72hHelper.adjusted(endAt: nil, byHours: 12, now: now), now.addingTimeInterval(12 * 3600))

        let end71 = now.addingTimeInterval(71 * 3600)
        XCTAssertEqual(Cooldown72hHelper.adjusted(endAt: end71, byHours: 12, now: now), now.addingTimeInterval(72 * 3600))

        let expired5 = now.addingTimeInterval(-5 * 3600)
        XCTAssertEqual(Cooldown72hHelper.adjusted(endAt: expired5, byHours: 1, now: now), now.addingTimeInterval(3600))
    }

    func testLegacyAndUnknownFieldDecoding() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let legacyJSON = #"{"type":"apple_id","email":"a@b.com","password":"x"}"#.data(using: .utf8)!
        let legacy = try decoder.decode(AccountRecord.self, from: legacyJSON)
        XCTAssertTrue(legacy.subscribedApps.isEmpty)
        XCTAssertEqual(legacy.saleStatus, .unsold)
        XCTAssertEqual(legacy.subscriptionMethod, .unset)

        let futureJSON = #"{"type":"apple_id","email":"a@b.com","password":"x","subscribedApps":["Gemini","FutureApp"]}"#.data(using: .utf8)!
        let future = try decoder.decode(AccountRecord.self, from: futureJSON)
        XCTAssertEqual(future.subscribedApps, [.gemini])

        let full = AccountRecord(
            type: .email,
            email: "sold@example.com",
            password: "pwd",
            saleStatus: .sold,
            subscriptionMethod: .card
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let round = try decoder.decode(AccountRecord.self, from: encoder.encode(full))
        XCTAssertEqual(round.saleStatus, .sold)
        XCTAssertEqual(round.subscriptionMethod, .card)
    }

    func testSanitizedClearsCrossTypeFields() {
        let mail = AccountRecord(
            type: .email,
            email: "m@example.com",
            password: "p",
            subscribedApps: [.gemini],
            balanceAmount: "10",
            balanceCurrency: "$",
            saleStatus: .sold,
            subscriptionMethod: .appleID
        ).sanitized
        XCTAssertTrue(mail.subscribedApps.isEmpty)
        XCTAssertEqual(mail.balanceAmount, "")
        XCTAssertEqual(mail.balanceCurrency, "")
        XCTAssertEqual(mail.saleStatus, .sold)
        XCTAssertEqual(mail.subscriptionMethod, .appleID)

        let apple = AccountRecord(
            type: .appleID,
            email: "a@example.com",
            password: "p",
            subscribedApps: [.googleOne, .gemini],
            balanceAmount: "99",
            saleStatus: .sold,
            subscriptionMethod: .card
        ).sanitized
        XCTAssertEqual(apple.saleStatus, .unsold)
        XCTAssertEqual(apple.subscriptionMethod, .unset)
        XCTAssertEqual(apple.subscribedApps, [.googleOne, .gemini])
    }

    func testXLSXRoundTripNewFields() throws {
        let apple = AccountRecord(
            type: .appleID,
            email: "new.apple@example.com",
            password: "Pwd",
            region: "土耳其",
            subscribedApps: [.gemini, .gmail],
            balanceAmount: "88.8",
            subscribedAppEmails: [SubscribedApp.gemini.rawValue: "host@example.com"]
        )
        let mail = AccountRecord(
            type: .email,
            email: "new.mail@example.com",
            password: "Pwd",
            saleStatus: .sold,
            subscriptionMethod: .card
        )
        let group = FamilyGroup(
            name: "5x新字段1221",
            appleID: FamilyAppleID(
                email: "fg.apple@example.com",
                password: "Pwd",
                region: "日本",
                subscribedApps: [.googleOne],
                balanceAmount: "300",
                subscribedAppEmails: [SubscribedApp.googleOne.rawValue: "member@example.com"]
            ),
            masterAccount: FamilyMasterAccount(email: "fg.master@example.com", expiry: "1213")
        )

        let data = ExcelCodec.exportXLSX(records: [apple, mail], familyGroups: [group])
        let imported = try ExcelCodec.importXLSX(data: data)

        let gotApple = imported.records.first { $0.email == "new.apple@example.com" }
        XCTAssertEqual(gotApple?.subscribedApps, [.gmail, .gemini])
        XCTAssertEqual(gotApple?.balanceAmount, "88.8")
        XCTAssertEqual(gotApple?.balanceDisplay, "₺88.8")
        XCTAssertEqual(gotApple?.subscribedAppEmails[SubscribedApp.gemini.rawValue], "host@example.com")

        let gotMail = imported.records.first { $0.email == "new.mail@example.com" }
        XCTAssertEqual(gotMail?.saleStatus, .sold)
        XCTAssertEqual(gotMail?.subscriptionMethod, .card)

        let gotGroup = imported.familyGroups.first { $0.appleID.email == "fg.apple@example.com" }
        XCTAssertEqual(gotGroup?.appleID.subscribedApps, [.googleOne])
        XCTAssertEqual(gotGroup?.appleID.balanceAmount, "300")
        XCTAssertEqual(gotGroup?.appleID.balanceDisplay, "¥300")
        XCTAssertEqual(gotGroup?.appleID.subscribedAppEmails[SubscribedApp.googleOne.rawValue], "member@example.com")
    }

    func testSubscribedAppEmailParsingAndFormatting() {
        let formatted = SubscribedApp.formatWithEmails(
            [.googleOne, .gemini],
            emails: [SubscribedApp.gemini.rawValue: "a@b.com"]
        )
        XCTAssertEqual(formatted, "Google One、Gemini=a@b.com")

        let parsed = SubscribedApp.parseListWithEmails("gemini=a@b.com、Google One、unknown=x@y.com")
        XCTAssertEqual(parsed.apps, [.googleOne, .gemini])
        XCTAssertEqual(parsed.emails, [SubscribedApp.gemini.rawValue: "a@b.com"])
    }

    func testEmailAppSubscriptionReverseIndex() {
        let apple1 = AccountRecord(
            type: .appleID,
            email: "Apple.Root@Example.com",
            password: "Pwd",
            subscribedApps: [.gemini, .googleOne],
            subscribedAppEmails: [
                SubscribedApp.gemini.rawValue: "Host@Example.com",
                SubscribedApp.googleOne.rawValue: "Sub@Example.com"
            ]
        )
        let group1 = FamilyGroup(
            name: "测试组",
            appleID: FamilyAppleID(
                email: "apple.root@example.com",
                subscribedApps: [.gemini, .googleDrive],
                subscribedAppEmails: [
                    SubscribedApp.gemini.rawValue: "host@example.com",
                    SubscribedApp.googleDrive.rawValue: "host@example.com"
                ]
            ),
            masterAccount: FamilyMasterAccount(email: "host@example.com")
        )
        let index = FamilyHierarchyIndex.buildEmailAppSubscriptions(records: [apple1], groups: [group1])
        let hostSubs = index["host@example.com"] ?? []
        XCTAssertEqual(hostSubs.map(\.app), [.gemini, .googleDrive])
        XCTAssertEqual(hostSubs.first { $0.app == .gemini }?.sourceAccountID, apple1.id)
        XCTAssertEqual(hostSubs.first { $0.app == .gemini }?.sourceGroupID, group1.id)

        let subSubs = index["sub@example.com"] ?? []
        XCTAssertEqual(subSubs.map(\.app), [.googleOne])
    }

    func testFamilyGroupCardAndSingleAppResolution() throws {
        // 1. 旧版 JSON 向后兼容解码 + 自动提取续费日期与隐藏空白车位
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "5x长期续费1221",
          "planType": "5x",
          "renewalDate": "",
          "maxMembers": 5,
          "appleID": {
            "email": "apple@icloud.com",
            "subscribedApps": ["Google One", "Gemini", "云端硬盘"],
            "subscribedAppEmails": { "Gemini": "sub2@gmail.com", "Google One": "other@outlook.com" }
          },
          "masterAccount": { "email": "master@gmail.com", "expiry": "1213" },
          "members": [
            { "email": "sub1@gmail.com", "expiry": "1207" },
            { "email": "   ", "expiry": "" },
            { "email": "sub2@gmail.com", "expiry": "1225" }
          ]
        }
        """
        let legacyGroup = try JSONDecoder().decode(FamilyGroup.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyGroup.subscriptionSource, .appleID)
        XCTAssertEqual(legacyGroup.cardNumber, "")
        XCTAssertEqual(legacyGroup.effectiveRenewalDate, "1221")
        XCTAssertEqual(legacyGroup.filledMemberEntries.count, 2)
        XCTAssertEqual(legacyGroup.filledMemberEntries.map(\.index), [0, 2])
        XCTAssertEqual(legacyGroup.resolvedSubscriberTarget, .member(2))
        XCTAssertEqual(legacyGroup.resolvedSubscriberEmail, "sub2@gmail.com")
        XCTAssertEqual(legacyGroup.resolvedSubscribedApp, .gemini)
        XCTAssertFalse(legacyGroup.isMasterSubscriber)
        XCTAssertTrue(legacyGroup.isMemberSubscriber(at: 2))

        // 2. 显式指定唯一订阅 App 与母号订阅
        var singleGroup = legacyGroup
        singleGroup.subscribedApp = .googleDrive
        singleGroup.subscriberEmail = "MASTER@GMAIL.COM"
        XCTAssertEqual(singleGroup.resolvedSubscriberTarget, .master)
        XCTAssertTrue(singleGroup.isMasterSubscriber)
        XCTAssertFalse(singleGroup.isMemberSubscriber(at: 2))
        XCTAssertEqual(singleGroup.resolvedSubscribedApp, .googleDrive)

        // 3. 卡订阅编解码往返 + 反向索引唯一 App 映射
        let cardGroup = FamilyGroup(
            name: "Pro卡车队",
            planType: .pro,
            renewalDate: "0218",
            subscriptionSource: .card,
            cardNumber: "Visa 8842",
            subscriberEmail: "master@gmail.com",
            subscribedApp: .gemini,
            maxMembers: 5,
            masterAccount: FamilyMasterAccount(email: "master@gmail.com", expiry: "0218")
        )
        let encoded = try JSONEncoder().encode(cardGroup)
        let decodedCard = try JSONDecoder().decode(FamilyGroup.self, from: encoded)
        XCTAssertEqual(decodedCard.subscriptionSource, .card)
        XCTAssertEqual(decodedCard.cardNumber, "Visa 8842")
        XCTAssertEqual(decodedCard.effectiveRenewalDate, "0218")
        XCTAssertEqual(decodedCard.resolvedSubscribedApp, .gemini)

        let idIndex = FamilyHierarchyIndex.buildEmailAppSubscriptions(records: [], groups: [singleGroup])
        XCTAssertEqual(idIndex["master@gmail.com"]?.map(\.app), [.googleDrive])
    }

    func testEmailMembershipTierSharedMethodAndExpiry() throws {
        XCTAssertEqual(EmailMembershipTier.fromString("pro"), .pro)
        XCTAssertEqual(EmailMembershipTier.fromString("ultra 5x"), .ultra5x)
        XCTAssertEqual(EmailMembershipTier.fromString("20x"), .ultra20x)
        XCTAssertEqual(EmailMembershipTier.fromString("unknown"), .none)

        // 旧版 JSON 兼容解码
        let legacyMailJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "type": "email",
          "email": "legacy@gmail.com",
          "password": "pwd"
        }
        """
        let decodedLegacy = try JSONDecoder().decode(AccountRecord.self, from: Data(legacyMailJSON.utf8))
        XCTAssertEqual(decodedLegacy.membershipTier, .none)
        XCTAssertEqual(decodedLegacy.subscriptionExpiry, "")
        XCTAssertEqual(decodedLegacy.subscriptionMethod, .unset)

        // Apple ID sanitized 自动清理邮箱专属订阅字段
        let dirtyApple = AccountRecord(
            type: .appleID,
            email: "a@icloud.com",
            password: "pwd",
            subscriptionMethod: .shared,
            membershipTier: .ultra20x,
            subscriptionExpiry: "2026/12/31"
        ).sanitized
        XCTAssertEqual(dirtyApple.subscriptionMethod, .unset)
        XCTAssertEqual(dirtyApple.membershipTier, .none)
        XCTAssertEqual(dirtyApple.subscriptionExpiry, "")

        // XLSX 导出与导入往返验证
        let sharedMail = AccountRecord(
            type: .email,
            email: "shared.ultra@gmail.com",
            password: "Pwd",
            saleStatus: .sold,
            subscriptionMethod: .shared,
            membershipTier: .ultra5x,
            subscriptionExpiry: "2026/12/31"
        )
        let data = ExcelCodec.exportXLSX(records: [sharedMail], familyGroups: [])
        let imported = try ExcelCodec.importXLSX(data: data)
        let got = imported.records.first { $0.email == "shared.ultra@gmail.com" }
        XCTAssertEqual(got?.saleStatus, .sold)
        XCTAssertEqual(got?.subscriptionMethod, .shared)
        XCTAssertEqual(got?.membershipTier, .ultra5x)
        XCTAssertEqual(got?.subscriptionExpiry, "2026/12/31")
    }

    func testExpiryYearInferenceAndRenewFromToday() {
        let ref = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        // 过期 100 多天的短日期不再被误判为明年
        let old = ExpiryDateHelper.parse("0820", referenceDate: ref)
        XCTAssertEqual(old.status, .expired)
        XCTAssertEqual(ExpiryDateHelper.normalizedFull("0820", referenceDate: ref), "2026/08/20")
        // 跨年的近期日期取明年
        XCTAssertEqual(ExpiryDateHelper.normalizedFull("0105", referenceDate: ref), "2027/01/05")
        XCTAssertEqual(ExpiryDateHelper.normalizedFull("abc", referenceDate: ref), "abc")

        // 已过期：从今天起算；未过期：从原到期日顺延
        XCTAssertEqual(ExpiryDateHelper.renewFromToday("2026/08/20", addingMonths: 1, referenceDate: ref), "2027/01/07")
        XCTAssertEqual(ExpiryDateHelper.renewFromToday("2026/12/20", addingMonths: 1, referenceDate: ref), "2027/01/20")
        XCTAssertEqual(ExpiryDateHelper.renewFromToday("", addingMonths: 1, referenceDate: ref), "2027/01/07")
    }

    func testExpiryReminderEngineLeadDaysAndDedupe() {
        let ref = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        let group = FamilyGroup(
            name: "5x测试",
            planType: .fiveX,
            renewalDate: "2026/12/10",
            subscriptionSource: .appleID,
            appleID: FamilyAppleID(email: "apple@icloud.com"),
            masterAccount: FamilyMasterAccount(email: "master@gmail.com", expiry: "2026/12/08"),
            members: [FamilyMember(email: "sub@gmail.com", expiry: "2026/12/05")]
        )
        let dupRecord = AccountRecord(type: .email, email: "SUB@gmail.com", password: "", subscriptionExpiry: "2027/03/01")
        let soloRecord = AccountRecord(type: .email, email: "solo@gmail.com", password: "", subscriptionExpiry: "2026/12/09")

        let items = ExpiryReminderEngine.buildItems(
            records: [dupRecord, soloRecord],
            groups: [group],
            appleIDLeadDays: 3,
            emailLeadDays: 1,
            now: ref
        )
        XCTAssertEqual(items.count, 4) // 家庭组里已有的 sub 邮箱不重复
        let renew = items.first { $0.kind == .appleIDRenewal }
        XCTAssertEqual(renew?.daysLeft, 3)
        XCTAssertEqual(renew?.needsAction, true) // Apple ID 提前 3 天
        let solo = items.first { $0.email == "solo@gmail.com" }
        XCTAssertEqual(solo?.daysLeft, 2)
        XCTAssertEqual(solo?.needsAction, false) // 邮箱提前 1 天
        XCTAssertEqual(items.first { $0.kind == .familyMember }?.bucket, .overdue)
        XCTAssertEqual(items.first { $0.kind == .familyMaster }?.bucket, .due)

        let digests = ExpiryReminderEngine.dailyDigests(items: items, now: ref)
        XCTAssertTrue(digests.allSatisfy { $0.day >= Calendar.current.startOfDay(for: ref) })
        XCTAssertFalse(digests.isEmpty)
    }

    // MARK: - Two-way Excel / CSV file sync

    private func csvText(_ records: [AccountRecord]) -> String {
        String(decoding: ExcelCodec.exportAccountsCSV(records: records), as: UTF8.self)
    }

    private func importCSV(_ text: String) throws -> ExcelImportResult {
        try ExcelCodec.importFile(data: Data(text.utf8), fileExtension: "csv")
    }

    func testFileSyncPullsComputerEditAndKeepsPhoneEdit() throws {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let a = AccountRecord(type: .email, email: "a@example.com", password: "PwdAAA", updatedAt: past)
        var b = AccountRecord(type: .email, email: "b@example.com", password: "PwdBBB", updatedAt: past)
        let baseline = ExcelCodec.syncBaseline(records: [a, b], familyGroups: [], format: .csv)

        // Computer edits A's password in the file.
        let fileText = csvText([a, b]).replacingOccurrences(of: "PwdAAA", with: "PwdAAA-PC")
        // Phone edits B's note meanwhile.
        b.notes = "phone note"
        b.updatedAt = Date()

        let outcome = FileSyncEngine.reconcile(
            localRecords: [a, b], localGroups: [],
            deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: try importCSV(fileText), baseline: baseline,
            fileModifiedAt: past.addingTimeInterval(60)
        )
        XCTAssertEqual(outcome.records.first { $0.id == a.id }?.password, "PwdAAA-PC")
        XCTAssertEqual(outcome.records.first { $0.id == b.id }?.notes, "phone note")
        XCTAssertEqual(outcome.updatedFromFile, 1)
        XCTAssertEqual(outcome.records.count, 2)
    }

    func testFileSyncAppliesComputerDeletionAndNewRow() throws {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let a = AccountRecord(type: .email, email: "keep@example.com", password: "P1", updatedAt: past)
        let b = AccountRecord(type: .email, email: "gone@example.com", password: "P2", updatedAt: past)
        let baseline = ExcelCodec.syncBaseline(records: [a, b], familyGroups: [], format: .csv)

        var lines = csvText([a, b]).components(separatedBy: "\r\n")
        lines.removeAll { $0.contains("gone@example.com") }
        lines.append("邮箱,typed.on.pc@example.com,NewPwd")
        let outcome = FileSyncEngine.reconcile(
            localRecords: [a, b], localGroups: [],
            deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: try importCSV(lines.joined(separator: "\r\n")), baseline: baseline,
            fileModifiedAt: past.addingTimeInterval(60)
        )
        XCTAssertNil(outcome.records.first { $0.email == "gone@example.com" })
        XCTAssertEqual(outcome.deletedRecordIDs, [b.id])
        XCTAssertNotNil(outcome.records.first { $0.email == "typed.on.pc@example.com" })
        XCTAssertEqual(outcome.addedFromFile, 1)
    }

    func testFileSyncOldFormatFileNeverMassDeletes() throws {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let recs = (0..<4).map { AccountRecord(type: .email, email: "u\($0)@example.com", password: "p\($0)", updatedAt: past) }
        let baseline = ExcelCodec.syncBaseline(records: recs, familyGroups: [], format: .csv)
        // A file written by the old app version: no ID column and only one row left.
        let oldFile = "类型,账号邮箱,密码\r\n邮箱,u0@example.com,p0"
        let outcome = FileSyncEngine.reconcile(
            localRecords: recs, localGroups: [],
            deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: try importCSV(oldFile), baseline: baseline,
            fileModifiedAt: past
        )
        XCTAssertEqual(outcome.records.count, 4)
        XCTAssertTrue(outcome.deletedRecordIDs.isEmpty)
    }

    func testFileSyncFamilyEditKeepsPhoneOnlyFields() {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let member = FamilyMember(email: "kid@example.com", expiry: "1207", password: "kidPwd")
        let group = FamilyGroup(
            name: "5x测试",
            subscriberEmail: "kid@example.com",
            appleID: FamilyAppleID(email: "apple@example.com", password: "ap"),
            masterAccount: FamilyMasterAccount(email: "master@example.com", password: "mp", recoveryEmail: "rescue@example.com", expiry: "1213"),
            members: [member],
            pinned: true,
            updatedAt: past
        )
        let baseline = ExcelCodec.syncBaseline(records: [], familyGroups: [group], format: .xlsx)

        var rows = [ExcelCodec.familyHeaders] + ExcelCodec.familyBlockRows(group, index: 0)
        rows[3][2] = "0115" // computer renews member #1
        let file = ExcelCodec.interpretSheetRows(rows)
        XCTAssertTrue(file.hasFamilySheet)
        XCTAssertTrue(file.fileIDs.contains(group.id))

        let outcome = FileSyncEngine.reconcile(
            localRecords: [], localGroups: [group],
            deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: file, baseline: baseline,
            fileModifiedAt: past.addingTimeInterval(60)
        )
        let merged = outcome.familyGroups.first { $0.id == group.id }
        XCTAssertEqual(merged?.members.first?.expiry, "0115")
        XCTAssertEqual(merged?.members.first?.id, member.id)
        XCTAssertEqual(merged?.members.first?.password, "kidPwd")
        XCTAssertEqual(merged?.masterAccount.recoveryEmail, "rescue@example.com")
        XCTAssertEqual(merged?.pinned, true)
        XCTAssertEqual(merged?.subscriberEmail, "kid@example.com")
        XCTAssertEqual(outcome.familyGroups.count, 1)
    }

    func testUnchangedFileIsANoOp() throws {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let a = AccountRecord(type: .appleID, email: "id@example.com", password: "x", securityQuestions: [SecurityQuestion(label: "朋友", answer: "Al")], birthday: "1990/6/2", region: "土耳其", updatedAt: past)
        let group = FamilyGroup(name: "Pro组", appleID: FamilyAppleID(email: "a2@example.com"), masterAccount: FamilyMasterAccount(email: "m2@example.com", expiry: "1213"), updatedAt: past)
        let data = ExcelCodec.exportXLSX(records: [a], familyGroups: [group])
        let file = try ExcelCodec.importXLSX(data: data)
        let baseline = ExcelCodec.syncBaseline(records: [a], familyGroups: [group], format: .xlsx)
        let outcome = FileSyncEngine.reconcile(
            localRecords: [a], localGroups: [group],
            deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: file, baseline: baseline, fileModifiedAt: Date()
        )
        XCTAssertFalse(outcome.changedLocalData)
        XCTAssertEqual(outcome.conflicts, 0)
    }

    func testTapToRenewStacksMonths() {
        let ref = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-30
        let once = ExpiryDateHelper.renewFromToday("2027/03/09", addingMonths: 1, referenceDate: ref)
        let twice = ExpiryDateHelper.renewFromToday(once, addingMonths: 1, referenceDate: ref)
        XCTAssertEqual(once, "2027/04/09")
        XCTAssertEqual(twice, "2027/05/09")
        // 未设日期：从今天起算
        let fromEmpty = ExpiryDateHelper.renewFromToday("", addingMonths: 1, referenceDate: ref)
        XCTAssertFalse(fromEmpty.isEmpty)
    }

    // MARK: - 粘贴识别准确率

    private let secret32 = "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"

    /// 「邮箱 / 密码 / 2FA」的各种写法都应识别成同一条记录
    func testEmailPasswordTOTPVariants() {
        let variants = [
            "a1@gmail.com\nPa1234ss\n\(secret32)",
            "a1@gmail.com\n\nPa1234ss\n\n\(secret32)",
            "a1@gmail.com\r\nPa1234ss\r\njbsw y3dp ehpk 3pxp jbsw y3dp ehpk 3pxp",
            "邮箱\na1@gmail.com\n密码\nPa1234ss\n2FA\n\(secret32)",
            "谷歌邮箱：a1@gmail.com\n登录密码：Pa1234ss\n2FA密钥：\(secret32)",
            "【邮箱】a1@gmail.com【密码】Pa1234ss【2FA】\(secret32)",
            "账号: a1@gmail.com 密码: Pa1234ss 2fa: \(secret32)",
            "邮箱 a1@gmail.com 密码 Pa1234ss 密钥 \(secret32)",
            "a1@gmail.com 密码:Pa1234ss 2FA:\(secret32)",
            "邮箱：a1@gmail.com|密码：Pa1234ss|2fa：\(secret32)",
            "a1@gmail.com：Pa1234ss：\(secret32)",
            "a1@gmail.com:Pa1234ss:\(secret32)",
            "a1@gmail.com,Pa1234ss,\(secret32)",
            "a1@gmail.com / Pa1234ss / \(secret32)",
            "a1@gmail.com--Pa1234ss--\(secret32)",
            "a1@gmail.com - Pa1234ss - \(secret32)",
            "a1@gmail.com\tPa1234ss\t\(secret32)",
            "a1@gmail.com----Pa1234ss \(secret32)",
            "a1@gmail.com----\(secret32)----Pa1234ss",
            "1. a1@gmail.com Pa1234ss \(secret32)",
            "a1@gmail.com\u{00A0}Pa1234ss\u{200B}\u{00A0}\(secret32)",
            "邮箱 密码 2FA\na1@gmail.com Pa1234ss \(secret32)",
            "a1@gmail.com Pa1234ss https://2fa.live/tok/\(secret32)",
            "a1@gmail.com https://2fa.live/tok/\(secret32) Pa1234ss",
            "a1@gmail.com----Pa1234ss----otpauth://totp/Google:a1%40gmail.com?secret=\(secret32)&issuer=Google"
        ]
        for text in variants {
            let parsed = SmartParser.parseAccounts(from: text)
            XCTAssertEqual(parsed.count, 1, text)
            guard let item = parsed.first else { continue }
            XCTAssertEqual(item.record.type, .email, text)
            XCTAssertEqual(item.record.email, "a1@gmail.com", text)
            XCTAssertEqual(item.record.password, "Pa1234ss", text)
            XCTAssertEqual(item.record.totpSecret, secret32, text)
            XCTAssertEqual(item.unrecognizedTokens, [], text)
        }
    }

    /// 密码里的符号不能被当成分隔符
    func testPasswordPunctuationSurvives() {
        for pw in ["Pa;ss1", "Pa|ss1", "Pa:ss1", "Pa,ss1", "Pa/ss1", "Pa-ss1", "Pa.ss.word1", "Pa=ss1", "Pa@ss1!", "#Pa$s1", "id=9x", "QWERTYUIOPASDFGH"] {
            for text in ["a1@gmail.com \(pw) \(secret32)", "a1@gmail.com----\(pw)----\(secret32)", "a1@gmail.com\n\(pw)\n\(secret32)", "邮箱：a1@gmail.com\n密码：\(pw)\n2FA：\(secret32)"] {
                let parsed = SmartParser.parseAccounts(from: text)
                XCTAssertEqual(parsed.count, 1, text)
                XCTAssertEqual(parsed.first?.record.email, "a1@gmail.com", text)
                XCTAssertEqual(parsed.first?.record.password, pw, text)
                XCTAssertEqual(parsed.first?.record.totpSecret, secret32, text)
            }
        }
    }

    func testAppleIDPasswordVariants() {
        for text in [
            "Apple ID：a1@gmail.com\n密码：Pa1234ss",
            "苹果ID：a1@gmail.com 密码：Pa1234ss",
            "ID:a1@gmail.com\n密码:Pa1234ss",
            "ID a1@gmail.com 密码 Pa1234ss 地区 美国".replacingOccurrences(of: "ID a1", with: "Apple ID a1"),
            "美区ID：a1@gmail.com\nID密码：Pa1234ss"
        ] {
            let parsed = SmartParser.parseAccounts(from: text)
            XCTAssertEqual(parsed.count, 1, text)
            XCTAssertEqual(parsed.first?.record.type, .appleID, text)
            XCTAssertEqual(parsed.first?.record.email, "a1@gmail.com", text)
            XCTAssertEqual(parsed.first?.record.password, "Pa1234ss", text)
        }
        XCTAssertEqual(SmartParser.parseAccounts(from: "a1@icloud.com\nPa1234ss").first?.record.type, .appleID)

        // Gmail 带地区仍是邮箱，2FA 不能丢
        let gmail = SmartParser.parseAccounts(from: "a1@gmail.com----Pa1234ss----\(secret32)----美国").first?.record
        XCTAssertEqual(gmail?.type, .email)
        XCTAssertEqual(gmail?.totpSecret, secret32)

        // 无标签密保
        let qa = SmartParser.parseAccounts(from: "a1@gmail.com----Pa1234ss----Aa11----Bb22----Cc33----1990/1/2----美国").first?.record
        XCTAssertEqual(qa?.password, "Pa1234ss")
        XCTAssertEqual(qa?.securityQuestions.map(\.answer), ["Aa11", "Bb22", "Cc33"])
    }

    func testMultiAccountGroupingAndRecovery() {
        let text = "a1@gmail.com\nPa1\n\(secret32)\na2@gmail.com\nPa2\nhelp@qq.com\n\(secret32)\n\na3@gmail.com\nPa3"
        let recs = SmartParser.parseAccounts(from: text).map(\.record)
        XCTAssertEqual(recs.map(\.email), ["a1@gmail.com", "a2@gmail.com", "a3@gmail.com"])
        XCTAssertEqual(recs.map(\.password), ["Pa1", "Pa2", "Pa3"])
        XCTAssertEqual(recs.map(\.recoveryEmail), ["", "help@qq.com", ""])
        XCTAssertEqual(recs.map(\.totpSecret), [secret32, secret32, ""])

        let list = SmartParser.parseAccounts(from: "a1@gmail.com\na2@gmail.com\na3@gmail.com")
        XCTAssertEqual(list.count, 3)
        let lines = SmartParser.parseAccounts(from: "a1@gmail.com Pa1\na2@gmail.com Pa2\na3@gmail.com Pa3").map(\.record.password)
        XCTAssertEqual(lines, ["Pa1", "Pa2", "Pa3"])

        let phone = SmartParser.parseAccounts(from: "+8613800000000----Pa1234ss----Aa1----Bb2----Cc3----19900102").first?.record
        XCTAssertEqual(phone?.email, "+8613800000000")
        XCTAssertEqual(phone?.password, "Pa1234ss")
        XCTAssertEqual(phone?.securityQuestions.count, 3)

        // 6 位动态码不是密钥
        let code = SmartParser.parseAccounts(from: "a1@gmail.com\n密码：Pa1234ss\n辅助：help@qq.com\n2FA：123456")
        XCTAssertEqual(code.count, 1)
        XCTAssertEqual(code.first?.record.recoveryEmail, "help@qq.com")
        XCTAssertEqual(code.first?.record.totpSecret, "")
        XCTAssertEqual(code.first?.unrecognizedTokens, ["123456"])

        // 说明文字不当密码，但要显示给用户
        let note = SmartParser.parseAccounts(from: "a1@gmail.com 客户小王 Pa1234ss").first
        XCTAssertEqual(note?.record.password, "Pa1234ss")
        XCTAssertEqual(note?.unrecognizedTokens, ["客户小王"])
    }

    // MARK: - 谷歌邮箱养号

    func testNurtureFieldsPersistAndFollowSubscriptions() throws {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let rec = AccountRecord(
            type: .email, email: "n@gmail.com", password: "p",
            nurtureEndAt: end, nurtureDevice: .iPhone17Pro
        )
        let back = try JSONDecoder().decode(AccountRecord.self, from: JSONEncoder().encode(rec))
        XCTAssertEqual(back.nurtureEndAt, end)
        XCTAssertEqual(back.nurtureDevice, .iPhone17Pro)

        // 旧数据没有这些字段、或设备值无法识别时不影响解码
        let legacy = try JSONDecoder().decode(
            AccountRecord.self,
            from: Data(#"{"type":"email","email":"o@gmail.com","password":"p","nurtureDevice":"未知"}"#.utf8)
        )
        XCTAssertNil(legacy.nurtureEndAt)
        XCTAssertNil(legacy.nurtureDevice)
        XCTAssertEqual(legacy.nurtureApps, [])

        // 只有谷歌邮箱支持；转成 Apple ID 会清空
        XCTAssertTrue(rec.isGoogleEmail)
        XCTAssertFalse(AccountRecord(type: .email, email: "n@qq.com", password: "").isGoogleEmail)
        var apple = rec
        apple.type = .appleID
        XCTAssertNil(apple.sanitized.nurtureEndAt)
        XCTAssertNil(apple.sanitized.nurtureDevice)

        // App 默认跟随订阅，手动指定后以手动为准
        let source = AccountRecord(
            type: .appleID, email: "id@example.com", password: "",
            subscribedApps: [.gemini, .googleOne], subscribedAppEmails: ["Gemini": "N@gmail.com"]
        )
        let subs = FamilyHierarchyIndex.buildEmailAppSubscriptions(records: [source], groups: [])["n@gmail.com"] ?? []
        XCTAssertEqual(rec.effectiveNurtureApps(subscriptions: subs), [.gemini])
        var manual = rec
        manual.nurtureApps = [.googleMaps]
        XCTAssertEqual(manual.effectiveNurtureApps(subscriptions: subs), [.googleMaps])
    }

    func testAppleRenewalDateStorageAndSheetSync() throws {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let rec = AccountRecord(type: .appleID, email: "a@example.com", password: "PwdA", updatedAt: past, appleRenewalDate: "2026/12/20")
        XCTAssertEqual(try JSONDecoder().decode(AccountRecord.self, from: JSONEncoder().encode(rec)).appleRenewalDate, "2026/12/20")
        let legacy = try JSONDecoder().decode(AccountRecord.self, from: Data(#"{"type":"apple_id","email":"a@example.com","password":"p"}"#.utf8))
        XCTAssertEqual(legacy.appleRenewalDate, "")
        var email = rec
        email.type = .email
        XCTAssertEqual(email.sanitized.appleRenewalDate, "")

        let xlsx = try ExcelCodec.importXLSX(data: ExcelCodec.exportXLSX(records: [rec], familyGroups: []))
        XCTAssertEqual(xlsx.records.first?.appleRenewalDate, "2026/12/20")
        XCTAssertEqual(xlsx.fileIDs, [rec.id])
        XCTAssertEqual(xlsx.fingerprints[rec.id], ExcelCodec.accountFingerprint(rec))

        // 1.6 版写的表（有优惠资格列、没有续费日期列）：改密码要同步，续费日要保留；新表里清空则要清空
        func sync(_ sheet: String) throws -> AccountRecord? {
            FileSyncEngine.reconcile(
                localRecords: [rec], localGroups: [],
                deletedRecordTombstones: [], deletedGroupTombstones: [],
                file: try importCSV(sheet),
                baseline: ExcelCodec.syncBaseline(records: [rec], familyGroups: [], format: .csv),
                fileModifiedAt: past.addingTimeInterval(60)
            ).records.first
        }
        let old = try sync("类型,账号邮箱,密码,订阅优惠资格,记录ID(勿改)\r\nApple ID,a@example.com,NewPwd,,\(rec.id.uuidString)\r\n")
        XCTAssertEqual(old?.password, "NewPwd")
        XCTAssertEqual(old?.appleRenewalDate, "2026/12/20")
        let edited = try sync(csvText([rec]).replacingOccurrences(of: "2026/12/20", with: "2027/01/20"))
        XCTAssertEqual(edited?.appleRenewalDate, "2027/01/20")
        let cleared = try sync(csvText([rec]).replacingOccurrences(of: "2026/12/20", with: ""))
        XCTAssertEqual(cleared?.appleRenewalDate, "")
    }

    private func appleGroup(_ name: String, _ apple: FamilyAppleID) -> FamilyGroup {
        FamilyGroup(name: name, subscriptionSource: .appleID, appleID: apple)
    }

    func testAppleIDEditsPropagateBetweenVaultAndFamilies() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rec = AccountRecord(type: .appleID, email: "A@example.com", password: "p1", birthday: "1990/1/1", region: "土耳其", notes: "来自家庭组「一」")
        let apple = FamilyAppleID(email: "a@example.com", password: "p1", birthday: "1990/01/01", region: "土耳其")
        let base = ([rec], [appleGroup("一", apple), appleGroup("二", apple), appleGroup("别的", FamilyAppleID(email: "b@example.com", password: "x"))])

        // 账号库改 → 所有同一 Apple ID 的家庭组跟着改，别的组不动
        var records = base.0, groups = base.1
        records[0].password = "p2"
        records[0].birthday = ""
        records[0].cooldownEndAt = now.addingTimeInterval(3600)
        var result = AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: base.0, previousGroups: base.1, now: now)
        XCTAssertEqual(result.changedGroupIDs, [groups[0].id, groups[1].id])
        XCTAssertEqual(groups[0].appleID.password, "p2")
        XCTAssertEqual(groups[1].appleID.password, "p2")
        XCTAssertEqual(groups[1].appleID.birthday, "") // 主动清空也同步
        XCTAssertEqual(groups[1].appleID.cooldownEndAt, records[0].cooldownEndAt)
        XCTAssertEqual(groups[1].updatedAt, now)
        XCTAssertEqual(groups[2], base.1[2])

        // 家庭组改 → 账号库和另一组跟着改
        let before = (records, groups)
        groups[1].appleID.region = "印度"
        groups[1].appleID.notes = "新备注"
        groups[1].appleID.balanceAmount = "50"
        groups[1].appleID.cooldownEndAt = nil
        AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: before.0, previousGroups: before.1, now: now)
        XCTAssertEqual(records[0].region, "印度")
        XCTAssertEqual(records[0].notes, "新备注")
        XCTAssertEqual(records[0].balanceAmount, "50")
        XCTAssertNil(records[0].cooldownEndAt)
        XCTAssertEqual(groups[0].appleID.region, "印度")

        // 没有改动时不再产生修改
        let settled = (records, groups)
        result = AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: records, previousGroups: groups, now: now)
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(records, settled.0)
        XCTAssertEqual(groups, settled.1)
    }

    func testAppleIDExistingConflictsAreKeptUntilResolved() {
        var records = [AccountRecord(type: .appleID, email: "a@example.com", password: "p", birthday: "1970/10/29")]
        var groups = [
            appleGroup("一", FamilyAppleID(email: "a@example.com", password: "p", birthday: "1993/03/03", region: "土耳其")),
            appleGroup("二", FamilyAppleID(email: "a@example.com", birthday: "1993/3/3"))
        ]
        // 空白互补，不一致的不擅自覆盖；改别的字段也不影响它
        let before = (records, groups)
        records[0].password = "p2"
        AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: before.0, previousGroups: before.1)
        XCTAssertEqual(records[0].region, "土耳其")
        XCTAssertEqual(groups[1].appleID.password, "p2")
        XCTAssertEqual(records[0].birthday, "1970/10/29")
        XCTAssertEqual(groups[0].appleID.birthday, "1993/03/03")

        let conflicts = AccountCopySync.conflicts(records: records, groups: groups)["apple:a@example.com"] ?? []
        XCTAssertEqual(conflicts.map(\.field), [.birthday])
        XCTAssertEqual(conflicts.first?.options.map(\.sources), [["账号库"], ["一", "二"]])

        AccountCopySync.resolve(field: .birthday, sourceToken: "a:\(groups[0].id.uuidString)", records: &records, groups: &groups)
        XCTAssertEqual(records[0].birthday, "1993/03/03")
        XCTAssertTrue(AccountCopySync.conflicts(records: records, groups: groups).isEmpty)

        // 新建的家庭组内容不同时，不覆盖账号库
        let previous = (records, groups)
        groups.append(appleGroup("新", FamilyAppleID(email: "a@example.com", password: "other")))
        AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: previous.0, previousGroups: previous.1)
        XCTAssertEqual(records[0].password, "p2")
        XCTAssertEqual(groups[2].appleID.password, "other")
        XCTAssertEqual(groups[2].appleID.birthday, "1993/03/03")
    }

    func testEmailCopiesSyncBetweenVaultMastersAndMembers() {
        let rec = AccountRecord(type: .email, email: "m@example.com", password: "p1", recoveryEmail: "r@example.com", totpSecret: "JBSWY3DPEHPK3PXP")
        let master = FamilyMasterAccount(email: "M@example.com", password: "p1", totpSecret: "jbsw y3dp ehpk 3pxp", recoveryEmail: "R@example.com")
        let base = (
            [rec],
            [FamilyGroup(name: "一", masterAccount: master),
             FamilyGroup(name: "二", members: [FamilyMember(email: "m@example.com", password: "p1"), FamilyMember(email: "x@example.com", password: "x")])]
        )
        // 写法不同（大小写、2FA 分组）不算不一致
        XCTAssertTrue(AccountCopySync.conflicts(records: base.0, groups: base.1).isEmpty)

        // 母号改密码和 2FA → 账号库、另一组的子号一起改
        var records = base.0, groups = base.1
        groups[0].masterAccount.password = "p2"
        groups[0].masterAccount.totpSecret = "GEZDGNBVGY3TQOJQ"
        let result = AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: base.0, previousGroups: base.1)
        XCTAssertEqual(records[0].password, "p2")
        XCTAssertEqual(records[0].totpSecret, "GEZDGNBVGY3TQOJQ")
        XCTAssertEqual(groups[1].members[0].password, "p2")
        XCTAssertEqual(groups[1].members[1].password, "x")
        XCTAssertEqual(result.changedGroupIDs, [groups[1].id])

        // 账号库改辅助邮箱 → 母号跟着改；子号没有此字段
        let before = (records, groups)
        records[0].recoveryEmail = "new@example.com"
        AccountCopySync.propagate(records: &records, groups: &groups, previousRecords: before.0, previousGroups: before.1)
        XCTAssertEqual(groups[0].masterAccount.recoveryEmail, "new@example.com")

        // 已有的不一致：列出来源，选定后统一
        groups[1].members[0].password = "old"
        let pre = (records, groups)
        let conflicts = AccountCopySync.conflicts(records: records, groups: groups)["email:m@example.com"] ?? []
        XCTAssertEqual(conflicts.map(\.field), [.password])
        XCTAssertEqual(conflicts.first?.options.map(\.sources), [["账号库", "一 · 母号"], ["二 · 子1"]])
        AccountCopySync.resolve(field: .password, sourceToken: conflicts[0].options[1].id, records: &records, groups: &groups)
        XCTAssertEqual(records[0].password, "old")
        XCTAssertEqual(groups[0].masterAccount.password, "old")
        XCTAssertNotEqual(groups[0], pre.1[0])
        XCTAssertTrue(AccountCopySync.conflicts(records: records, groups: groups).isEmpty)
    }

    func testImportTimeOrderAndPersistence() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let legacy = try JSONDecoder().decode(AccountRecord.self, from: Data(#"{"type":"email","email":"old@example.com","password":"p"}"#.utf8))
        XCTAssertNil(legacy.createdAt)
        let older = AccountRecord(type: .email, email: "a@example.com", password: "", updatedAt: t0.addingTimeInterval(500), createdAt: t0)
        let newer = AccountRecord(type: .email, email: "b@example.com", password: "", updatedAt: t0, createdAt: t0.addingTimeInterval(60))
        let encoder = JSONEncoder()
        XCTAssertEqual(try JSONDecoder().decode(AccountRecord.self, from: encoder.encode(newer)).createdAt, newer.createdAt)
        // 导入时间新的在前，与修改时间无关；没有导入时间的旧数据排最后
        XCTAssertEqual([legacy, older, newer].sorted(by: AccountRecord.importOrder).map(\.email), ["b@example.com", "a@example.com", "old@example.com"])

        // 表格同步改了内容也保留导入时间
        let baseline = ExcelCodec.syncBaseline(records: [older], familyGroups: [], format: .csv)
        let edited = csvText([older]).replacingOccurrences(of: "a@example.com,", with: "a@example.com,NewPwd")
        let outcome = FileSyncEngine.reconcile(
            localRecords: [older], localGroups: [], deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: try importCSV(edited), baseline: baseline, fileModifiedAt: t0.addingTimeInterval(9_999)
        )
        XCTAssertEqual(outcome.records.first?.password, "NewPwd")
        XCTAssertEqual(outcome.records.first?.createdAt, t0)
    }

    func testNurtureLastsSevenDaysAndUpgradesLegacyOnce() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(NurtureHelper.newTargetDate(from: now), now.addingTimeInterval(7 * 86_400))
        XCTAssertEqual(NurtureHelper.adjusted(endAt: now.addingTimeInterval(6 * 86_400), byHours: 48, now: now), now.addingTimeInterval(7 * 86_400))
        XCTAssertEqual(Cooldown72hHelper.evaluate(endAt: now.addingTimeInterval(6 * 86_400 + 3_661), now: now, showDays: true).countdownText, "6天 01:01:01")
        XCTAssertEqual(Cooldown72hHelper.evaluate(endAt: now.addingTimeInterval(50 * 3_600), now: now).countdownText, "50:00:00")

        // 旧版开始的 72h 养号：还没结束的顺延到 7 天，只顺延一次
        let started = now.addingTimeInterval(-86_400)
        let oldEnd = started.addingTimeInterval(72 * 3_600)
        let upgraded = NurtureHelper.upgradedLegacyEnd(endAt: oldEnd, updatedAt: started, now: now)
        XCTAssertEqual(upgraded, started.addingTimeInterval(7 * 86_400))
        XCTAssertNil(NurtureHelper.upgradedLegacyEnd(endAt: upgraded, updatedAt: now, now: now))
        XCTAssertNil(NurtureHelper.upgradedLegacyEnd(endAt: now.addingTimeInterval(-60), updatedAt: now.addingTimeInterval(-72 * 3_600 - 60), now: now))
        // 7 天养号刚开始不受影响
        XCTAssertNil(NurtureHelper.upgradedLegacyEnd(endAt: NurtureHelper.newTargetDate(from: now), updatedAt: now, now: now))

        // 旧表格的「72h养号结束时间」列仍能读取
        let sheet = "类型,账号邮箱,密码,72h养号结束时间,订阅优惠资格\r\n邮箱,n@gmail.com,p,2027-01-02 03:04:05,\r\n"
        XCTAssertEqual(try importCSV(sheet).records.first?.nurtureEndAt, Cooldown72hHelper.parseStorageDate("2027-01-02 03:04:05"))
    }

    func testReminderDismissalKeyAndMerge() {
        let ref = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        let rec = AccountRecord(type: .email, email: "x@example.com", password: "", subscriptionExpiry: "2026/12/08")
        func item(_ r: AccountRecord) -> ExpiryReminderItem? {
            ExpiryReminderEngine.buildItems(records: [r], groups: [], appleIDLeadDays: 3, emailLeadDays: 1, now: ref).first
        }
        guard let first = item(rec) else { return XCTFail("no item") }
        var renewed = rec
        renewed.subscriptionExpiry = "2027/01/08"
        XCTAssertNotEqual(item(renewed)?.dismissKey, first.dismissKey) // 续费后重新出现

        // 多设备：取较新的一次操作（移除后又恢复）
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let local = VaultDatabase(reminderDismissals: [first.dismissKey: ReminderDismissal(hidden: true, at: t)])
        let remote = VaultDatabase(reminderDismissals: [first.dismissKey: ReminderDismissal(hidden: false, at: t.addingTimeInterval(60))])
        XCTAssertEqual(VaultMergeEngine.merge(local: local, remote: remote, now: t).reminderDismissals[first.dismissKey]?.hidden, false)
        XCTAssertEqual(VaultMergeEngine.merge(local: remote, remote: local, now: t).reminderDismissals[first.dismissKey]?.hidden, false)
        // 旧版数据没有这个字段
        let legacy = try? JSONDecoder().decode(VaultDatabase.self, from: Data(#"{"version":2,"records":[]}"#.utf8))
        XCTAssertEqual(legacy?.reminderDismissals.count, 0)
    }

    func testVaultAppleIDRenewalReminder() {
        let ref = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        let solo = AccountRecord(type: .appleID, email: "solo@example.com", password: "", balanceAmount: "50", balanceCurrency: "₺", appleRenewalDate: "2026/12/10")
        let grouped = AccountRecord(type: .appleID, email: "Apple@example.com", password: "", appleRenewalDate: "2026/12/12")
        let unset = AccountRecord(type: .appleID, email: "unset@example.com", password: "")
        let group = FamilyGroup(name: "组", renewalDate: "2026/12/12", subscriptionSource: .appleID, appleID: FamilyAppleID(email: "apple@example.com"))
        func build(_ records: [AccountRecord]) -> [ExpiryReminderItem] {
            ExpiryReminderEngine.buildItems(records: records, groups: [group], appleIDLeadDays: 3, emailLeadDays: 1, now: ref)
        }
        let items = build([solo, grouped, unset])
        XCTAssertEqual(items.count, 2) // 与家庭组同一天的不重复，未设日期的不提醒
        let item = items.first { $0.email == "solo@example.com" }
        XCTAssertEqual(item?.kind, .appleIDRenewal)
        XCTAssertEqual(item?.recordID, solo.id)
        XCTAssertNil(item?.groupID)
        XCTAssertEqual(item?.needsAction, true)
        XCTAssertEqual(item?.balanceText, solo.balanceDisplay)

        // 提前日和当天都有通知
        let days = ExpiryReminderEngine.dailyDigests(items: items.filter { $0.recordID == solo.id }, now: ref).map(\.day)
        let start = Calendar.current.startOfDay(for: ref)
        XCTAssertTrue(days.contains(start))
        XCTAssertTrue(days.contains(Calendar.current.date(byAdding: .day, value: 3, to: start)!))

        // 日期和家庭组不同的单独提醒
        var other = grouped
        other.appleRenewalDate = "2026/12/25"
        XCTAssertEqual(build([other]).count, 2)
    }

    func testNurtureFileSyncRoundTripAndOldSheetKeepsValues() throws {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let rec = AccountRecord(
            type: .email, email: "n@gmail.com", password: "PwdN", updatedAt: past,
            nurtureEndAt: end, nurtureDevice: .iPhone8, nurtureApps: [.gemini, .googleMaps],
            offerEligibility: .threeMonths
        )
        let csv = try importCSV(csvText([rec]))
        XCTAssertEqual(csv.records.first?.nurtureEndAt, end)
        XCTAssertEqual(csv.records.first?.nurtureDevice, .iPhone8)
        XCTAssertEqual(csv.records.first?.nurtureApps, [.googleMaps, .gemini])
        XCTAssertEqual(csv.fingerprints[rec.id], ExcelCodec.accountFingerprint(rec))
        let xlsx = try ExcelCodec.importXLSX(data: ExcelCodec.exportXLSX(records: [rec], familyGroups: []))
        XCTAssertEqual(xlsx.records.first?.nurtureDevice, .iPhone8)
        XCTAssertEqual(xlsx.records.first?.offerEligibility, .threeMonths)
        XCTAssertTrue(xlsx.hasGoogleColumns)

        // 未养号的记录指纹与旧版（22 列）一致，升级后不会误报冲突
        let plain = AccountRecord(type: .email, email: "p@gmail.com", password: "x")
        let cells = ExcelCodec.accountRowCells(plain)
        XCTAssertEqual(ExcelCodec.accountFingerprint(plain), ExcelCodec.accountFingerprint(cells: Array(cells.prefix(22))))

        // 旧版 App 写的表没有养号列：改密码要同步过来，养号信息要保留
        let oldSheet = "类型,账号邮箱,密码,记录ID(勿改)\r\n邮箱,n@gmail.com,NewPwd,\(rec.id.uuidString)\r\n"
        let outcome = FileSyncEngine.reconcile(
            localRecords: [rec], localGroups: [],
            deletedRecordTombstones: [], deletedGroupTombstones: [],
            file: try importCSV(oldSheet),
            baseline: ExcelCodec.syncBaseline(records: [rec], familyGroups: [], format: .csv),
            fileModifiedAt: past.addingTimeInterval(60)
        )
        XCTAssertEqual(outcome.records.first?.password, "NewPwd")
        XCTAssertEqual(outcome.records.first?.nurtureEndAt, end)
        XCTAssertEqual(outcome.records.first?.nurtureDevice, .iPhone8)
        XCTAssertEqual(outcome.records.first?.offerEligibility, .threeMonths)
    }

    func testOfferEligibilityParsingAndCompatibility() throws {
        XCTAssertEqual(EmailOfferEligibility.fromString("1个月优惠"), .oneMonth)
        XCTAssertEqual(EmailOfferEligibility.fromString("3 个月"), .threeMonths)
        XCTAssertEqual(EmailOfferEligibility.fromString("无资格"), .ineligible)
        XCTAssertEqual(EmailOfferEligibility.fromString(""), .unset)

        let rec = AccountRecord(type: .email, email: "n@gmail.com", password: "p", offerEligibility: .ineligible)
        let back = try JSONDecoder().decode(AccountRecord.self, from: JSONEncoder().encode(rec))
        XCTAssertEqual(back.offerEligibility, .ineligible)
        let legacy = try JSONDecoder().decode(AccountRecord.self, from: Data(#"{"type":"email","email":"o@gmail.com"}"#.utf8))
        XCTAssertEqual(legacy.offerEligibility, .unset)

        var apple = rec
        apple.type = .appleID
        XCTAssertEqual(apple.sanitized.offerEligibility, .unset)
    }
}
