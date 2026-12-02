import SwiftUI

enum VaultTypeFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case appleID = "Apple ID"
    case email = "邮箱"
    case pinned = "置顶"

    var id: String { rawValue }
}

private struct NewFamilyPrefill: Identifiable {
    let id = UUID()
    let appleRecord: AccountRecord?
    let masterRecord: AccountRecord?
}

struct VaultListView: View {
    @EnvironmentObject private var store: VaultStore
    let onJumpToImport: () -> Void

    @State private var searchText = ""
    @State private var typeFilter: VaultTypeFilter = .all
    @State private var subFilter = "all"
    @State private var selectedRecord: AccountRecord?
    @State private var editingRecord: AccountRecord?
    @State private var noteEditingRecord: AccountRecord?
    @State private var assigningRecord: AccountRecord?
    @State private var newFamilyPrefill: NewFamilyPrefill?
    @State private var showingCreateSheet = false

    private var availableSubFilters: [(key: String, label: String)] {
        var chips: [(String, String)] = [("all", "全部筛选")]
        var regions: [String] = []
        var providers: [String] = []

        for r in store.records {
            if r.type == .appleID, !r.region.isEmpty, !regions.contains(r.region) {
                regions.append(r.region)
            }
            if r.type == .email {
                let p = RegionHelper.emailProvider(for: r.email)
                if !providers.contains(p) { providers.append(p) }
            }
        }
        if typeFilter != .email {
            for reg in regions {
                chips.append(("region:\(reg)", "\(RegionHelper.flag(for: reg)) \(reg)"))
            }
        }
        if typeFilter != .appleID {
            for p in providers {
                chips.append(("provider:\(p)", p))
            }
        }
        for st in AccountStatus.allCases where store.records.contains(where: { $0.status == st }) {
            chips.append(("status:\(st.rawValue)", st.rawValue))
        }
        return chips
    }

    private var filteredRecords: [AccountRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.records
            .filter { r in
                switch typeFilter {
                case .all: break
                case .appleID: if r.type != .appleID { return false }
                case .email: if r.type != .email { return false }
                case .pinned: if !r.pinned { return false }
                }

                if subFilter != "all" {
                    let parts = subFilter.split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2 {
                        switch parts[0] {
                        case "region": if r.region != parts[1] { return false }
                        case "provider": if RegionHelper.emailProvider(for: r.email) != parts[1] { return false }
                        case "status": if r.status.rawValue != parts[1] { return false }
                        default: break
                        }
                    }
                }

                guard !q.isEmpty else { return true }
                let qaText = r.securityQuestions.map { "\($0.label) \($0.answer)" }.joined(separator: " ")
                let haystack = [
                    r.email, r.effectiveRecoveryEmail, r.region, r.birthday,
                    r.status.rawValue, r.notes, r.tags.joined(separator: " "),
                    qaText, RegionHelper.emailProvider(for: r.email)
                ].joined(separator: " ").lowercased()
                return haystack.contains(q)
            }
            .sorted { a, b in
                if a.pinned != b.pinned { return a.pinned && !b.pinned }
                return a.updatedAt > b.updatedAt
            }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    // Type segment
                    Picker("分类", selection: $typeFilter) {
                        ForEach(VaultTypeFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: typeFilter) { _, _ in
                        subFilter = "all"
                    }

                    // Horizontal secondary filters
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(availableSubFilters, id: \.key) { chip in
                                FilterChipButton(title: chip.label, isSelected: subFilter == chip.key) {
                                    subFilter = chip.key
                                }
                            }
                        }
                    }

                    if filteredRecords.isEmpty {
                        emptyStateCard
                    } else {
                        ForEach(filteredRecords) { record in
                            let usages = store.familyUsageLabels(forEmail: record.email)
                            AccountCardView(
                                record: record,
                                familyUsages: usages,
                                hideSecrets: store.hideSecrets,
                                onTapCard: { selectedRecord = record },
                                onTogglePin: { store.togglePin(accountID: record.id) },
                                onEditNote: { noteEditingRecord = record },
                                onQuickAssignFamily: { assigningRecord = record },
                                onCopy: { val, label in store.copy(val, label: label) },
                                onCopyLiveTOTP: { sec in store.copyLiveTOTP(secret: sec) },
                                onCopyFormatted: {
                                    store.copy(ClipboardHelper.formatStandardCopyText(for: record), label: "统一排版文本")
                                },
                                onStartResetCooldown72h: {
                                    store.startOrResetAccountCooldown72h(accountID: record.id)
                                },
                                onClearCooldown72h: {
                                    store.clearAccountCooldown72h(accountID: record.id)
                                }
                            )
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("账号库")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "秒搜邮箱、土耳其、密保、1974、备注...")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.hideSecrets.toggle()
                    } label: {
                        Image(systemName: store.hideSecrets ? "eye.slash" : "eye")
                    }
                    .accessibilityLabel(store.hideSecrets ? "显示密码" : "隐藏密码")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingCreateSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                }
            }
            .sheet(item: $selectedRecord) { rec in
                AccountDetailSheet(
                    recordID: rec.id,
                    onEdit: { latest in
                        selectedRecord = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            editingRecord = latest
                        }
                    },
                    onAssignToFamily: { latest in
                        selectedRecord = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            assigningRecord = latest
                        }
                    }
                )
            }
            .sheet(item: $editingRecord) { rec in
                AccountEditSheet(existing: rec)
            }
            .sheet(item: $noteEditingRecord) { rec in
                QuickNoteEditSheet(
                    title: rec.type == .appleID ? "Apple ID 备注" : "邮箱账号备注",
                    subtitle: rec.email,
                    initialNote: rec.notes
                ) { newNote in
                    store.updateAccountNote(accountID: rec.id, note: newNote)
                }
            }
            .sheet(item: $assigningRecord) { rec in
                QuickAssignToFamilySheet(record: rec) { picked in
                    if picked.type == .appleID {
                        newFamilyPrefill = NewFamilyPrefill(appleRecord: picked, masterRecord: nil)
                    } else {
                        newFamilyPrefill = NewFamilyPrefill(appleRecord: nil, masterRecord: picked)
                    }
                }
            }
            .sheet(item: $newFamilyPrefill) { prefill in
                FamilyEditSheet(
                    existing: nil,
                    prefillAppleRecord: prefill.appleRecord,
                    prefillMasterRecord: prefill.masterRecord
                )
            }
            .sheet(isPresented: $showingCreateSheet) {
                AccountEditSheet(existing: nil)
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(store.records.isEmpty ? "账号库还是空的" : "没有找到匹配的账号")
                .font(.headline)
            Text(store.records.isEmpty ? "支持粘贴邮箱/2FA/Apple ID 智能自动排版，或直接导入 Excel 文件" : "换个关键词试试")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if store.records.isEmpty {
                HStack(spacing: 10) {
                    Button("智能粘贴导入", action: onJumpToImport)
                        .buttonStyle(.borderedProminent)
                    Button("载入演示数据") {
                        store.loadSyntheticDemoData()
                    }
                    .buttonStyle(.bordered)
                }
                .font(.caption.weight(.medium))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct AccountCardView: View {
    let record: AccountRecord
    let familyUsages: [String]
    let hideSecrets: Bool
    let onTapCard: () -> Void
    let onTogglePin: () -> Void
    let onEditNote: () -> Void
    let onQuickAssignFamily: () -> Void
    let onCopy: (String, String) -> Void
    let onCopyLiveTOTP: (String) -> Void
    let onCopyFormatted: () -> Void
    let onStartResetCooldown72h: () -> Void
    let onClearCooldown72h: () -> Void

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return hideSecrets ? "••••••••" : s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Row: Type + Status + Quick Family / Note / Pin
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    if record.type == .appleID {
                        let flag = RegionHelper.flag(for: record.region)
                        Text("\(flag) \(record.region.isEmpty ? "Apple ID" : record.region)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    } else {
                        Text("✉️ \(RegionHelper.emailProvider(for: record.email))")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(.tertiarySystemFill))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }
                    StatusPill(status: record.status)
                }

                Spacer()

                Button(action: onQuickAssignFamily) {
                    HStack(spacing: 3) {
                        Image(systemName: "person.3.fill")
                            .font(.caption2)
                        Text("组家庭组")
                            .font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.14))
                    .foregroundStyle(.green)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onEditNote) {
                    Image(systemName: record.notes.isEmpty ? "note.text.badge.plus" : "note.text")
                        .font(.subheadline)
                        .foregroundStyle(record.notes.isEmpty ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("编辑备注")

                Button(action: onTogglePin) {
                    Image(systemName: record.pinned ? "star.fill" : "star")
                        .font(.subheadline)
                        .foregroundStyle(record.pinned ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)
            }

            // Email & Password
            VStack(alignment: .leading, spacing: 4) {
                Text(record.email)
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                HStack {
                    Text("密码：\(masked(record.password))")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if record.type == .appleID && !record.birthday.isEmpty {
                        Text("🎂 \(record.birthday)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                if record.type == .email && !record.effectiveRecoveryEmail.isEmpty {
                    Text("辅助：\(record.effectiveRecoveryEmail)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            // Family Usage Badge (if already assigned to any family group)
            if !familyUsages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(familyUsages, id: \.self) { label in
                            Text("👥 \(label)")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.13))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            // Note Strip (visible right on card, tap to quick-edit)
            if !record.notes.isEmpty {
                Button(action: onEditNote) {
                    HStack(spacing: 5) {
                        Image(systemName: "note.text")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                        Text(record.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            // Apple ID Security Questions quick copy strip
            if record.type == .appleID && !record.securityQuestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(record.securityQuestions) { q in
                            Button {
                                onCopy(q.answer, "密保(\(q.label))")
                            } label: {
                                HStack(spacing: 3) {
                                    Text("\(q.label):")
                                        .foregroundStyle(.secondary)
                                    Text(masked(q.answer))
                                        .foregroundStyle(.primary)
                                }
                                .font(.system(.caption2, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Apple ID 72h Purchase Limit Countdown
            if record.type == .appleID {
                AppleCooldown72hBar(
                    endAt: record.cooldownEndAt,
                    onStartOrReset: onStartResetCooldown72h,
                    onClear: onClearCooldown72h
                )
            }

            // Live 2FA Strip (Emails only — Apple ID never shows 2FA)
            if record.type == .email && record.hasTOTP {
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    if let totp = TOTPGenerator.generate(secret: record.effectiveTOTPSecret, at: context.date) {
                        Button {
                            onCopyLiveTOTP(record.effectiveTOTPSecret)
                        } label: {
                            HStack {
                                Text("2FA")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(totp.formatted)
                                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                                    .foregroundStyle(totp.remaining <= 5 ? Color.red : Color.accentColor)
                                    .monospacedDigit()
                                Spacer()
                                Text("\(totp.remaining)s")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text("点此复制")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // One-tap Copy Footer
            HStack(spacing: 8) {
                Button {
                    onCopy(record.email, "账号邮箱")
                } label: {
                    Text("复制邮箱")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .foregroundStyle(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)

                Button {
                    onCopy(record.password, "密码")
                } label: {
                    Text("复制密码")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .foregroundStyle(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)

                Button(action: onCopyFormatted) {
                    Text("统一格式复制")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture(perform: onTapCard)
    }
}
