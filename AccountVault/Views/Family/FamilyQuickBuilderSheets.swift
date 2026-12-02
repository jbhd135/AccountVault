import SwiftUI

// MARK: - Lightweight One-Tap Note Editor

struct QuickNoteEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let subtitle: String
    let placeholder: String
    let onSave: (String) -> Void

    @State private var noteText: String

    init(title: String, subtitle: String = "", initialNote: String, placeholder: String = "输入备注（如客户微信、续费渠道、用途说明等）...", onSave: @escaping (String) -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.placeholder = placeholder
        self.onSave = onSave
        _noteText = State(initialValue: initialNote)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $noteText)
                        .font(.subheadline)
                        .frame(minHeight: 140)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                    if noteText.isEmpty {
                        Text(placeholder)
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 16)
                            .padding(.leading, 13)
                            .allowsHitTesting(false)
                    }
                }

                if !noteText.isEmpty {
                    Button(role: .destructive) {
                        noteText = ""
                    } label: {
                        Label("清空备注", systemImage: "trash")
                            .font(.caption)
                    }
                }

                Spacer()
            }
            .padding(16)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(noteText.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Pick Imported Accounts from Vault to Build Family Groups

enum AccountPickerRole: Identifiable {
    case appleID
    case masterEmail
    case subAccounts(multiSelect: Bool)

    var id: String {
        switch self {
        case .appleID: return "appleID"
        case .masterEmail: return "masterEmail"
        case .subAccounts(let multi): return "sub_\(multi)"
        }
    }

    var title: String {
        switch self {
        case .appleID: return "选择订阅 Apple ID"
        case .masterEmail: return "选择会员主账号"
        case .subAccounts(true): return "从账号库挑选子账号（可多选）"
        case .subAccounts(false): return "从账号库挑选子账号"
        }
    }

    var preferredType: AccountType {
        switch self {
        case .appleID: return .appleID
        case .masterEmail, .subAccounts: return .email
        }
    }

    var allowsMultiSelect: Bool {
        if case .subAccounts(true) = self { return true }
        return false
    }
}

struct AccountPickerSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let role: AccountPickerRole
    let onSelect: ([AccountRecord]) -> Void

    @State private var searchText = ""
    @State private var filterPreferredOnly = true
    @State private var onlyUnused = false
    @State private var selectedIDs: Set<UUID> = []

    private var candidates: [AccountRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.records.filter { r in
            if filterPreferredOnly && r.type != role.preferredType {
                return false
            }
            if onlyUnused && !store.familyUsageLabels(forEmail: r.email).isEmpty {
                return false
            }
            guard !q.isEmpty else { return true }
            let hay = [r.email, r.region, r.notes, r.status.rawValue, RegionHelper.emailProvider(for: r.email)]
                .joined(separator: " ")
                .lowercased()
            return hay.contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    FilterChipButton(
                        title: role.preferredType == .appleID ? "仅看 Apple ID" : "仅看普通邮箱",
                        isSelected: filterPreferredOnly
                    ) {
                        filterPreferredOnly.toggle()
                    }
                    FilterChipButton(title: "仅看未组车", isSelected: onlyUnused) {
                        onlyUnused.toggle()
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))

                if candidates.isEmpty {
                    ContentUnavailableView(
                        "账号库中没有匹配记录",
                        systemImage: "tray",
                        description: Text("可以先在「导入」页批量导入账号，或关闭上方筛选条件查看全部账号")
                    )
                } else {
                    List(candidates) { rec in
                        let usage = store.familyUsageLabels(forEmail: rec.email)
                        let isSelected = selectedIDs.contains(rec.id)
                        Button {
                            if role.allowsMultiSelect {
                                if isSelected {
                                    selectedIDs.remove(rec.id)
                                } else {
                                    selectedIDs.insert(rec.id)
                                }
                            } else {
                                onSelect([rec])
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 10) {
                                if role.allowsMultiSelect {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        if rec.type == .appleID {
                                            Text("\(RegionHelper.flag(for: rec.region)) \(rec.region.isEmpty ? "Apple ID" : rec.region)")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.14))
                                                .foregroundStyle(Color.accentColor)
                                                .clipShape(Capsule())
                                        } else {
                                            Text(RegionHelper.emailProvider(for: rec.email))
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color(.tertiarySystemFill))
                                                .foregroundStyle(.secondary)
                                                .clipShape(Capsule())
                                        }

                                        if usage.isEmpty {
                                            Text("空闲")
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.green.opacity(0.14))
                                                .foregroundStyle(.green)
                                                .clipShape(Capsule())
                                        } else {
                                            Text("已组车")
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.14))
                                                .foregroundStyle(.orange)
                                                .clipShape(Capsule())
                                        }
                                    }

                                    Text(rec.email)
                                        .font(.system(.subheadline, design: .monospaced).weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    if !rec.notes.isEmpty {
                                        Text("备注：\(rec.notes)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }

                                    if let firstUsage = usage.first {
                                        Text("已在：\(firstUsage)")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(role.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索邮箱、地区、备注...")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                if role.allowsMultiSelect {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("填入 (\(selectedIDs.count))") {
                            let picked = store.records.filter { selectedIDs.contains($0.id) }
                            onSelect(picked)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .disabled(selectedIDs.isEmpty)
                    }
                }
            }
        }
    }
}

// MARK: - Quick Assign an Account from Vault to New or Existing Family Group

private enum EmailAssignRole: String, CaseIterable, Identifiable {
    case subAccount = "加入子账号车位"
    case master = "设为会员主账号"

    var id: String { rawValue }
}

struct QuickAssignToFamilySheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let record: AccountRecord
    let onCreateNewGroupWithRecord: (AccountRecord) -> Void

    @State private var emailRole: EmailAssignRole = .subAccount
    @State private var expiryInput = ""
    @State private var noteInput = ""
    @State private var planFilter: FamilyPlanType? = nil

    private var filteredGroups: [FamilyGroup] {
        store.familyGroups.filter { g in
            if let pf = planFilter, g.planType != pf { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Current Account Banner
                Section("当前账号") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(record.type.displayName)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                            if record.type == .appleID && !record.region.isEmpty {
                                Text("\(RegionHelper.flag(for: record.region)) \(record.region)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(record.email)
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        if !record.notes.isEmpty {
                            Text("备注：\(record.notes)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Option 1: Create brand new family group prefilled with this account
                Section("方式一：以此账号新建家庭组") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onCreateNewGroupWithRecord(record)
                        }
                    } label: {
                        Label(
                            record.type == .appleID
                                ? "以此 Apple ID 组建新家庭组"
                                : "以此邮箱作为主账号组建新家庭组",
                            systemImage: "person.3.sequence.fill"
                        )
                        .fontWeight(.semibold)
                    }
                }

                // Option 2: Assign into an existing family group
                Section {
                    if record.type == .email {
                        Picker("加入身份", selection: $emailRole) {
                            ForEach(EmailAssignRole.allCases) { r in
                                Text(r.rawValue).tag(r)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            TextField("到期（可选，如 1207）", text: $expiryInput)
                                .font(.system(.subheadline, design: .monospaced))
                            Divider()
                            TextField("备注（默认沿用账号备注）", text: $noteInput)
                                .font(.subheadline)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            FilterChipButton(title: "全部", isSelected: planFilter == nil) { planFilter = nil }
                            ForEach(FamilyPlanType.allCases) { p in
                                FilterChipButton(title: p.displayName, isSelected: planFilter == p) { planFilter = p }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                    if filteredGroups.isEmpty {
                        Text("暂无已有家庭组，可直接点上方「组建新家庭组」")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredGroups) { grp in
                            Button {
                                assign(to: grp)
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            FamilyPlanBadge(plan: grp.planType)
                                            Text(grp.name.isEmpty ? "未命名家庭组" : grp.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                        }
                                        Text(
                                            record.type == .appleID
                                                ? "当前 Apple ID：\(grp.appleID.email.isEmpty ? "未设置" : grp.appleID.email)"
                                                : (emailRole == .master
                                                    ? "当前主号：\(grp.masterAccount.email.isEmpty ? "未设置" : grp.masterAccount.email)"
                                                    : "车位 \(grp.filledCount)/\(grp.effectiveMaxSlots) · \(grp.openSlots > 0 ? "剩 \(grp.openSlots) 空位" : "满位将自动扩容")")
                                        )
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("填入")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor.opacity(0.14))
                                        .foregroundStyle(Color.accentColor)
                                        .clipShape(Capsule())
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("方式二：快捷加入已有家庭组")
                }
            }
            .navigationTitle("快捷组建家庭组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func assign(to group: FamilyGroup) {
        if record.type == .appleID {
            store.assignAccountAsFamilyAppleID(record, toGroupID: group.id)
        } else {
            switch emailRole {
            case .subAccount:
                store.assignAccountAsFamilyMember(record, toGroupID: group.id, expiry: expiryInput, note: noteInput)
            case .master:
                store.assignAccountAsFamilyMaster(record, toGroupID: group.id, expiry: expiryInput)
            }
        }
        dismiss()
    }
}
