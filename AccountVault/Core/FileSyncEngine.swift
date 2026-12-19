import Foundation

/// Result of reconciling the phone's data with the bound Excel / CSV file.
struct FileSyncOutcome {
    var records: [AccountRecord]
    var familyGroups: [FamilyGroup]
    var deletedRecordIDs: [UUID] = []
    var deletedGroupIDs: [UUID] = []
    var addedFromFile = 0
    var updatedFromFile = 0
    var conflicts = 0
    /// Set when the file looks like it lost many rows at once; deletions were NOT applied as a safety measure.
    var skippedSuspiciousDeletions = false

    var changedLocalData: Bool {
        addedFromFile > 0 || updatedFromFile > 0 || !deletedRecordIDs.isEmpty || !deletedGroupIDs.isEmpty
    }

    var summary: String {
        var parts: [String] = []
        if addedFromFile > 0 { parts.append("新增 \(addedFromFile)") }
        if updatedFromFile > 0 { parts.append("更新 \(updatedFromFile)") }
        let deleted = deletedRecordIDs.count + deletedGroupIDs.count
        if deleted > 0 { parts.append("删除 \(deleted)") }
        if conflicts > 0 { parts.append("冲突 \(conflicts)（按修改时间取较新）") }
        return parts.isEmpty ? "表格与手机一致" : "从表格" + parts.joined(separator: " · ")
    }
}

/// Three-way merge between: the phone (local), the file (possibly edited on a computer),
/// and the baseline (fingerprints of what the phone last wrote into the file).
///
/// - file row unchanged since last write  → phone version wins (it may have newer edits)
/// - file row changed, phone unchanged     → computer edit wins
/// - both changed                          → newer one wins (file modification date vs item updatedAt)
/// - row in baseline but gone from file    → deleted on computer (only if unchanged on phone)
/// - row without ID                        → new row typed on computer (matched by email to avoid duplicates)
enum FileSyncEngine {
    static func reconcile(
        localRecords: [AccountRecord],
        localGroups: [FamilyGroup],
        deletedRecordTombstones: Set<String>,
        deletedGroupTombstones: Set<String>,
        file: ExcelImportResult,
        baseline: [String: String],
        fileModifiedAt: Date?,
        now: Date = Date()
    ) -> FileSyncOutcome {
        var outcome = FileSyncOutcome(records: localRecords, familyGroups: localGroups)
        let fileTime = fileModifiedAt ?? .distantPast

        // MARK: Accounts
        var recordIndex: [UUID: Int] = [:]
        for (i, r) in outcome.records.enumerated() { recordIndex[r.id] = i }

        func emailKey(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        func applyFileRecord(_ incoming: AccountRecord, at idx: Int) {
            var merged = incoming.sanitized
            let local = outcome.records[idx]
            merged.id = local.id
            merged.createdAt = local.createdAt
            if !file.hasGoogleColumns, merged.type == .email {
                // 旧版本写出的表格没有养号 / 优惠资格列，不能当成「被清空」
                merged.nurtureEndAt = local.nurtureEndAt
                merged.nurtureDevice = local.nurtureDevice
                merged.nurtureApps = local.nurtureApps
                merged.offerEligibility = local.offerEligibility
            }
            if !file.hasAppleRenewalColumn, merged.type == .appleID {
                merged.appleRenewalDate = local.appleRenewalDate
            }
            merged.updatedAt = now
            outcome.records[idx] = merged
            outcome.updatedFromFile += 1
        }

        func resolveRecord(_ incoming: AccountRecord, at idx: Int, fileFP: String?) {
            let local = outcome.records[idx]
            let localFP = ExcelCodec.accountFingerprint(local)
            guard let fileFP, fileFP != localFP else { return }          // identical content
            let base = baseline["a:\(local.id.uuidString)"]
            if fileFP == base { return }                                  // computer did not touch it
            if let base, base == localFP {                                // only computer changed it
                applyFileRecord(incoming, at: idx)
            } else {                                                      // both changed / unknown history
                if base != nil { outcome.conflicts += 1 }
                if fileTime > local.updatedAt {
                    applyFileRecord(incoming, at: idx)
                }
            }
        }

        var seenRecordIDs = Set<UUID>()
        for incoming in file.records {
            let fp = file.fingerprints[incoming.id]
            let hasFileID = file.fileIDs.contains(incoming.id)

            if hasFileID, let idx = recordIndex[incoming.id] {
                seenRecordIDs.insert(incoming.id)
                resolveRecord(incoming, at: idx, fileFP: fp)
                continue
            }
            if hasFileID {
                seenRecordIDs.insert(incoming.id)
                // Deleted on the phone after the last write → the deletion wins.
                if deletedRecordTombstones.contains(incoming.id.uuidString) { continue }
            }

            let key = emailKey(incoming.email)
            if !key.isEmpty, let idx = outcome.records.firstIndex(where: { emailKey($0.email) == key }) {
                seenRecordIDs.insert(outcome.records[idx].id)
                resolveRecord(incoming, at: idx, fileFP: fp)
            } else {
                var fresh = incoming.sanitized
                if !hasFileID { fresh.id = UUID() }
                fresh.updatedAt = now
                fresh.createdAt = now
                outcome.records.insert(fresh, at: 0)
                recordIndex = [:]
                for (i, r) in outcome.records.enumerated() { recordIndex[r.id] = i }
                seenRecordIDs.insert(fresh.id)
                outcome.addedFromFile += 1
            }
        }

        // MARK: Family groups
        func groupMatchKey(_ g: FamilyGroup) -> String {
            let apple = emailKey(g.appleID.email)
            let master = emailKey(g.masterAccount.email)
            if !apple.isEmpty { return "apple:\(apple)|\(master)" }
            return "name:\(g.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(master)"
        }

        func applyFileGroup(_ incoming: FamilyGroup, at idx: Int) {
            // Start from the phone's copy and overlay only what the sheet actually carries,
            // so fields the sheet doesn't have (订阅来源、卡号、订阅会员号、订阅 App、置顶…) are kept.
            let local = outcome.familyGroups[idx]
            var merged = local
            merged.name = incoming.name
            merged.planType = incoming.planType
            if !incoming.renewalDate.isEmpty { merged.renewalDate = incoming.renewalDate }
            merged.maxMembers = incoming.maxMembers
            merged.notes = incoming.notes

            merged.appleID.email = incoming.appleID.email
            merged.appleID.password = incoming.appleID.password
            merged.appleID.securityQuestions = incoming.appleID.securityQuestions
            merged.appleID.birthday = incoming.appleID.birthday
            merged.appleID.region = incoming.appleID.region
            merged.appleID.cooldownEndAt = incoming.appleID.cooldownEndAt
            merged.appleID.notes = incoming.appleID.notes
            merged.appleID.subscribedApps = incoming.appleID.subscribedApps
            merged.appleID.subscribedAppEmails = incoming.appleID.subscribedAppEmails
            merged.appleID.balanceAmount = incoming.appleID.balanceAmount
            merged.appleID.balanceCurrency = incoming.appleID.balanceCurrency

            let sameMaster = emailKey(incoming.masterAccount.email) == emailKey(local.masterAccount.email)
            merged.masterAccount.email = incoming.masterAccount.email
            merged.masterAccount.password = incoming.masterAccount.password
            merged.masterAccount.expiry = incoming.masterAccount.expiry
            merged.masterAccount.notes = incoming.masterAccount.notes
            if !incoming.masterAccount.totpSecret.isEmpty || !sameMaster {
                merged.masterAccount.totpSecret = incoming.masterAccount.totpSecret
            }
            if !sameMaster {
                merged.masterAccount.recoveryEmail = incoming.masterAccount.recoveryEmail
            }

            merged.members = incoming.members.map { m in
                var copy = m
                if let old = local.members.first(where: { emailKey($0.email) == emailKey(m.email) }) {
                    copy.id = old.id
                    if copy.password.isEmpty { copy.password = old.password }
                }
                return copy
            }
            merged.updatedAt = now
            outcome.familyGroups[idx] = merged
            outcome.updatedFromFile += 1
        }

        func resolveGroup(_ incoming: FamilyGroup, at idx: Int, fileFP: String?) {
            let local = outcome.familyGroups[idx]
            let localFP = ExcelCodec.familyFingerprint(local)
            guard let fileFP, fileFP != localFP else { return }
            let base = baseline["g:\(local.id.uuidString)"]
            if fileFP == base { return }
            if let base, base == localFP {
                applyFileGroup(incoming, at: idx)
            } else {
                if base != nil { outcome.conflicts += 1 }
                if fileTime > local.updatedAt {
                    applyFileGroup(incoming, at: idx)
                }
            }
        }

        var seenGroupIDs = Set<UUID>()
        for incoming in file.familyGroups {
            let fp = file.fingerprints[incoming.id]
            let hasFileID = file.fileIDs.contains(incoming.id)

            if hasFileID, let idx = outcome.familyGroups.firstIndex(where: { $0.id == incoming.id }) {
                seenGroupIDs.insert(incoming.id)
                resolveGroup(incoming, at: idx, fileFP: fp)
                continue
            }
            if hasFileID {
                seenGroupIDs.insert(incoming.id)
                if deletedGroupTombstones.contains(incoming.id.uuidString) { continue }
            }

            let key = groupMatchKey(incoming)
            if let idx = outcome.familyGroups.firstIndex(where: { groupMatchKey($0) == key }) {
                seenGroupIDs.insert(outcome.familyGroups[idx].id)
                resolveGroup(incoming, at: idx, fileFP: fp)
            } else {
                var fresh = incoming
                if !hasFileID { fresh.id = UUID() }
                fresh.updatedAt = now
                outcome.familyGroups.insert(fresh, at: 0)
                seenGroupIDs.insert(fresh.id)
                outcome.addedFromFile += 1
            }
        }

        // MARK: Deletions made on the computer
        // Only trust deletions when the file is in the new format (has IDs) and actually contains that sheet.
        var recordDeletions: [UUID] = []
        if file.hasAccountSheet && !file.fileIDs.isEmpty {
            for r in outcome.records where !seenRecordIDs.contains(r.id) {
                guard let base = baseline["a:\(r.id.uuidString)"] else { continue } // created on phone after last write
                if ExcelCodec.accountFingerprint(r) == base {
                    recordDeletions.append(r.id)
                }
            }
        }
        var groupDeletions: [UUID] = []
        if file.hasFamilySheet && !file.fileIDs.isEmpty {
            for g in outcome.familyGroups where !seenGroupIDs.contains(g.id) {
                guard let base = baseline["g:\(g.id.uuidString)"] else { continue }
                if ExcelCodec.familyFingerprint(g) == base {
                    groupDeletions.append(g.id)
                }
            }
        }

        let baselineCount = baseline.count
        let totalDeletions = recordDeletions.count + groupDeletions.count
        if totalDeletions > max(5, baselineCount / 2) {
            outcome.skippedSuspiciousDeletions = true
        } else {
            let rSet = Set(recordDeletions)
            let gSet = Set(groupDeletions)
            outcome.records.removeAll { rSet.contains($0.id) }
            outcome.familyGroups.removeAll { gSet.contains($0.id) }
            outcome.deletedRecordIDs = recordDeletions
            outcome.deletedGroupIDs = groupDeletions
        }

        return outcome
    }
}

/// Coordinated, off-main-thread file access for iCloud Drive / OneDrive files picked via the Files app.
enum BoundFileIO {
    struct ReadResult {
        var data: Data?
        var modifiedAt: Date?
    }

    static func read(url: URL) throws -> ReadResult {
        var coordinationError: NSError?
        var output: Result<ReadResult, Error> = .success(ReadResult())
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            do {
                guard FileManager.default.fileExists(atPath: readURL.path) else {
                    output = .success(ReadResult())
                    return
                }
                let data = try Data(contentsOf: readURL)
                let values = try? readURL.resourceValues(forKeys: [.contentModificationDateKey])
                output = .success(ReadResult(data: data, modifiedAt: values?.contentModificationDate))
            } catch {
                output = .failure(error)
            }
        }
        if let coordinationError { throw coordinationError }
        return try output.get()
    }

    static func write(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writeURL in
            do {
                try data.write(to: writeURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
    }
}
