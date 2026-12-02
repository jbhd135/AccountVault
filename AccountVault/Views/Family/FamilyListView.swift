import SwiftUI
import UIKit

enum FamilyFilterOption: String, CaseIterable, Identifiable {
    case all = "全部组"
    case expiring = "即将到期"
    case open = "有空位"

    var id: String { rawValue }
}

private enum FamilyNoteTarget: Identifiable {
    case group(FamilyGroup)
    case appleID(FamilyGroup)
    case master(FamilyGroup)
    case member(FamilyGroup, Int)

    var id: String {
        switch self {
        case .group(let g): return "grp_\(g.id)"
        case .appleID(let g): return "apple_\(g.id)"
        case .master(let g): return "master_\(g.id)"
        case .member(let g, let idx): return "mem_\(g.id)_\(idx)"
        }
    }
}

struct FamilyListView: View {
    @EnvironmentObject private var store: VaultStore
    let onJumpToFamilyImport: () -> Void

    @State private var searchText = ""
    @State private var planFilter: FamilyPlanType? = nil
    @State private var filter: FamilyFilterOption = .all
    @State private var editingGroup: FamilyGroup?
    @State private var viewingAppleGroup: FamilyGroup?
    @State private var showingCreateSheet = false
    @State private var noteTarget: FamilyNoteTarget?
    @State private var quickPickSubGroup: FamilyGroup?
    @State private var quickSlotActionGroup: FamilyGroup?

    private var expiringCount: Int {
        store.familyGroups.filter { $0.expiryStats.urgent > 0 }.count
    }

    private var openCount: Int {
        store.familyGroups.filter { $0.openSlots > 0 }.count
    }

    private func planCount(_ plan: FamilyPlanType) -> Int {
        store.familyGroups.filter { $0.planType == plan }.count
    }

    private var filteredGroups: [FamilyGroup] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.familyGroups.filter { g in
            if let pf = planFilter, g.planType != pf { return false }
            switch filter {
            case .all: break
            case .expiring: if g.expiryStats.urgent == 0 { return false }
            case .open: if g.openSlots == 0 { return false }
            }
            guard !q.isEmpty else { return true }
            let memberHay = g.members.map { "\($0.email) \($0.expiry) \($0.note)" }.joined(separator: " ")
            let sqHay = g.appleID.securityQuestions.map { "\($0.label) \($0.answer)" }.joined(separator: " ")
            let all = [
                g.name, g.planType.rawValue, g.renewalDate, g.notes,
                g.appleID.email, g.appleID.region, g.appleID.birthday, g.appleID.notes, sqHay,
                g.masterAccount.email, g.masterAccount.expiry, g.masterAccount.notes, memberHay
            ].joined(separator: " ").lowercased()
            return all.contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    // Plan Type Filter (全部 / 5x / 20x / Pro)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            FilterChipButton(title: "全套餐 \(store.familyGroups.count)", isSelected: planFilter == nil) {
                                planFilter = nil
                            }
                            ForEach(FamilyPlanType.allCases) { p in
                                FilterChipButton(title: "\(p.displayName) \(planCount(p))", isSelected: planFilter == p) {
                                    planFilter = p
                                }
                            }
                        }
                    }

                    // Status filter chips + 7-row paste shortcut
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                FilterChipButton(title: "全部组", isSelected: filter == .all) {
                                    filter = .all
                                }
                                FilterChipButton(title: "⚠️ 即将到期 \(expiringCount)", isSelected: filter == .expiring) {
                                    filter = .expiring
                                }
                                FilterChipButton(title: "🟢 有空位 \(openCount)", isSelected: filter == .open) {
                                    filter = .open
                                }
                            }
                        }

                        Button("粘贴7行", action: onJumpToFamilyImport)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }

                    if filteredGroups.isEmpty {
                        emptyStateCard
                    } else {
                        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        ForEach(filteredGroups) { group in
                            FamilyGroupCardView(
                                group: group,
                                highlightQuery: q,
                                hideSecrets: store.hideSecrets,
                                onEditGroup: { editingGroup = group },
                                onViewAppleDetail: { viewingAppleGroup = group },
                                onEditGroupNote: { noteTarget = .group(group) },
                                onEditAppleNote: { noteTarget = .appleID(group) },
                                onEditMasterNote: { noteTarget = .master(group) },
                                onEditMemberNote: { idx in noteTarget = .member(group, idx) },
                                onTapEmptySlot: { quickSlotActionGroup = group }
                            )
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("家庭组")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜 5x/20x/Pro、Apple ID、主号、子账号或备注...")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.hideSecrets.toggle()
                    } label: {
                        Image(systemName: store.hideSecrets ? "eye.slash" : "eye")
                    }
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
            .confirmationDialog(
                "添加子账号到「\(quickSlotActionGroup?.name ?? "")」",
                isPresented: Binding(
                    get: { quickSlotActionGroup != nil },
                    set: { if !$0 { quickSlotActionGroup = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let grp = quickSlotActionGroup {
                    Button("从账号库挑选邮箱") {
                        quickSlotActionGroup = nil
                        quickPickSubGroup = grp
                    }
                    Button("一键粘贴剪贴板子账号") {
                        quickSlotActionGroup = nil
                        quickPasteSubAccounts(into: grp)
                    }
                    Button("打开编辑整组") {
                        quickSlotActionGroup = nil
                        editingGroup = grp
                    }
                    Button("取消", role: .cancel) {
                        quickSlotActionGroup = nil
                    }
                }
            }
            .sheet(item: $editingGroup) { grp in
                FamilyEditSheet(existing: grp)
            }
            .sheet(item: $viewingAppleGroup) { grp in
                FamilyAppleDetailSheet(
                    group: grp,
                    onEditGroup: {
                        viewingAppleGroup = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            editingGroup = grp
                        }
                    }
                )
            }
            .sheet(isPresented: $showingCreateSheet) {
                FamilyEditSheet(existing: nil)
            }
            .sheet(item: $quickPickSubGroup) { grp in
                AccountPickerSheet(role: .subAccounts(multiSelect: true)) { picked in
                    let members = picked.map {
                        FamilyMember(email: $0.email, expiry: "", password: $0.password, note: $0.notes)
                    }
                    store.quickAddSubAccountsToFamily(groupID: grp.id, members: members)
                }
            }
            .sheet(item: $noteTarget) { target in
                switch target {
                case .group(let grp):
                    QuickNoteEditSheet(
                        title: "家庭组备注",
                        subtitle: "\(grp.planType.displayName) · \(grp.name)",
                        initialNote: grp.notes
                    ) { note in
                        store.updateFamilyGroupNote(groupID: grp.id, note: note)
                    }
                case .appleID(let grp):
                    QuickNoteEditSheet(
                        title: "订阅 Apple ID 备注",
                        subtitle: grp.appleID.email,
                        initialNote: grp.appleID.notes
                    ) { note in
                        store.updateFamilyAppleNote(groupID: grp.id, note: note)
                    }
                case .master(let grp):
                    QuickNoteEditSheet(
                        title: "会员主账号备注",
                        subtitle: grp.masterAccount.email,
                        initialNote: grp.masterAccount.notes
                    ) { note in
                        store.updateFamilyMasterNote(groupID: grp.id, note: note)
                    }
                case .member(let grp, let idx):
                    let m = grp.members.indices.contains(idx) ? grp.members[idx] : FamilyMember(email: "")
                    QuickNoteEditSheet(
                        title: "子账号 #\(idx + 1) 备注",
                        subtitle: m.email,
                        initialNote: m.note
                    ) { note in
                        store.updateFamilyMemberNote(groupID: grp.id, memberIndex: idx, note: note)
                    }
                }
            }
        }
    }

    private func quickPasteSubAccounts(into group: FamilyGroup) {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            store.showToast("剪贴板为空")
            return
        }
        let parsed = SmartParser.parseSubAccountLines(from: clip)
        guard !parsed.isEmpty else {
            store.showToast("未在剪贴板识别到子账号邮箱")
            return
        }
        store.quickAddSubAccountsToFamily(groupID: group.id, members: parsed)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.3")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(store.familyGroups.isEmpty ? "还没有家庭组记录" : "没有找到匹配的家庭组")
                .font(.headline)
            Text("支持 5x / 20x / Pro 分类管理，可直接粘贴 7 行导入，或从账号库自由挑选 ID 与邮箱快捷组建")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if store.familyGroups.isEmpty {
                HStack(spacing: 10) {
                    Button("粘贴 7 行导入", action: onJumpToFamilyImport)
                        .buttonStyle(.borderedProminent)
                    Button("新建家庭组") {
                        showingCreateSheet = true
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

private struct FamilyGroupCardView: View {
    @EnvironmentObject private var store: VaultStore
    let group: FamilyGroup
    let highlightQuery: String
    let hideSecrets: Bool
    let onEditGroup: () -> Void
    let onViewAppleDetail: () -> Void
    let onEditGroupNote: () -> Void
    let onEditAppleNote: () -> Void
    let onEditMasterNote: () -> Void
    let onEditMemberNote: (Int) -> Void
    let onTapEmptySlot: () -> Void

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return hideSecrets ? "••••••••" : s
    }

    var body: some View {
        let maxSlots = group.effectiveMaxSlots
        let stats = group.expiryStats
        let flag = RegionHelper.flag(for: group.appleID.region)

        VStack(alignment: .leading, spacing: 10) {
            // Group Header
            HStack(spacing: 6) {
                FamilyPlanBadge(plan: group.planType)

                Text(group.name.isEmpty ? "未命名家庭组" : group.name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)

                Text(group.openSlots > 0 ? "\(group.filledCount)/\(maxSlots)·剩\(group.openSlots)位" : "\(group.filledCount)/\(maxSlots)满位")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((group.openSlots > 0 ? Color.green : Color.secondary).opacity(0.14))
                    .foregroundStyle(group.openSlots > 0 ? Color.green : Color.secondary)
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)

                if stats.urgent > 0 {
                    Text("\(stats.urgent)预警")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((stats.expired > 0 ? Color.red : Color.orange).opacity(0.16))
                        .foregroundStyle(stats.expired > 0 ? Color.red : Color.orange)
                        .clipShape(Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 4)

                Button(action: onEditGroupNote) {
                    Image(systemName: group.notes.isEmpty ? "note.text.badge.plus" : "note.text")
                        .font(.caption)
                        .foregroundStyle(group.notes.isEmpty ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("家庭组备注")

                Button("复制") {
                    store.copy(ClipboardHelper.formatFamilyGroupExcelText(for: group), label: "家庭组 7 行格式")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)

                Button("管理", action: onEditGroup)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
            }

            if !group.notes.isEmpty {
                Button(action: onEditGroupNote) {
                    HStack(spacing: 5) {
                        Image(systemName: "note.text")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                        Text(group.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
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

            Divider()

            // Layer 1: Subscribing Apple ID (Green accent)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("① 订阅 Apple ID \(flag)\(group.appleID.region.isEmpty ? "" : " \(group.appleID.region)")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                    Spacer()
                    miniAction("复制ID") { store.copy(group.appleID.email, label: "Apple ID 账号") }
                    miniAction("密码") { store.copy(group.appleID.password, label: "Apple ID 密码") }
                    miniAction("密保", tint: .accentColor, action: onViewAppleDetail)
                    miniIconAction(icon: group.appleID.notes.isEmpty ? "note.text.badge.plus" : "note.text", tint: group.appleID.notes.isEmpty ? .secondary : .green, action: onEditAppleNote)
                }

                HStack {
                    Text(group.appleID.email.isEmpty ? "未填写 Apple ID" : group.appleID.email)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(masked(group.appleID.password))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if !group.appleID.notes.isEmpty {
                    Button(action: onEditAppleNote) {
                        Text("📝 \(group.appleID.notes)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }

                AppleCooldown72hBar(
                    endAt: group.appleID.cooldownEndAt,
                    onStartOrReset: { store.startOrResetFamilyCooldown72h(groupID: group.id) },
                    onClear: { store.clearFamilyCooldown72h(groupID: group.id) }
                )
            }
            .padding(10)
            .background(Color.green.opacity(0.07))
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.green)
                    .frame(width: 3.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11))

            // Layer 2: Subscription Master Email (Amber accent)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("② 会员主账号")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ExpiryBadgeView(raw: group.masterAccount.expiry)
                    Spacer()
                    miniAction("邮箱") { store.copy(group.masterAccount.email, label: "会员主号邮箱") }
                    miniAction("密码") { store.copy(group.masterAccount.password, label: "会员主号密码") }
                    miniAction("+1月") { store.renewFamilyMaster(groupID: group.id, months: 1) }
                    miniIconAction(icon: group.masterAccount.notes.isEmpty ? "note.text.badge.plus" : "note.text", tint: group.masterAccount.notes.isEmpty ? .secondary : .orange, action: onEditMasterNote)
                }

                HStack {
                    Text(group.masterAccount.email.isEmpty ? "未填写会员主号" : group.masterAccount.email)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(masked(group.masterAccount.password))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if !group.masterAccount.notes.isEmpty {
                    Button(action: onEditMasterNote) {
                        Text("📝 \(group.masterAccount.notes)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }

                if !group.masterAccount.totpSecret.isEmpty {
                    TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                        if let totp = TOTPGenerator.generate(secret: group.masterAccount.totpSecret, at: ctx.date) {
                            Button {
                                store.copyLiveTOTP(secret: group.masterAccount.totpSecret)
                            } label: {
                                HStack {
                                    Text("主号 2FA")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(totp.formatted)
                                        .font(.system(.caption, design: .monospaced).weight(.bold))
                                        .foregroundStyle(totp.remaining <= 5 ? Color.red : Color.accentColor)
                                        .monospacedDigit()
                                    Text("\(totp.remaining)s")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.orange.opacity(0.08))
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.orange)
                    .frame(width: 3.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11))

            // Layer 3: Sub-Account Slots (with Notes, Expiry, +1月, Delete, and Quick Fill)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("③ 家庭组子账号（点击邮箱复制）")
                    Spacer()
                    Text("到期 / 备注 / 续期 / 删")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                ForEach(0..<maxSlots, id: \.self) { idx in
                    if idx < group.members.count, !group.members[idx].email.isEmpty {
                        let member = group.members[idx]
                        let isMatched = !highlightQuery.isEmpty && (
                            member.email.lowercased().contains(highlightQuery)
                            || member.note.lowercased().contains(highlightQuery)
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Button {
                                    store.copy(member.email, label: "子账号 #\(idx + 1)")
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("\(idx + 1)")
                                            .font(.caption2.monospaced().weight(.semibold))
                                            .frame(width: 20, height: 20)
                                            .background(Color(.tertiarySystemFill))
                                            .foregroundStyle(.secondary)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                        Text(member.email)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)

                                ExpiryBadgeView(raw: member.expiry)

                                Button {
                                    onEditMemberNote(idx)
                                } label: {
                                    Image(systemName: member.note.isEmpty ? "note.text.badge.plus" : "note.text")
                                        .font(.caption2)
                                        .padding(5)
                                        .background(Color(.tertiarySystemGroupedBackground))
                                        .foregroundStyle(member.note.isEmpty ? Color.secondary : Color.accentColor)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("子账号备注")

                                Button("+1月") {
                                    store.renewFamilyMember(groupID: group.id, memberIndex: idx, months: 1)
                                }
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .foregroundStyle(.secondary)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .buttonStyle(.plain)

                                Button("删") {
                                    store.removeFamilyMember(groupID: group.id, memberIndex: idx)
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(Color.red.opacity(0.14))
                                .foregroundStyle(.red)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .buttonStyle(.plain)
                            }

                            if !member.note.isEmpty {
                                Button {
                                    onEditMemberNote(idx)
                                } label: {
                                    Text("📝 \(member.note)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.leading, 26)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(isMatched ? Color.accentColor.opacity(0.12) : Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isMatched ? Color.accentColor : Color(.separator).opacity(0.35), lineWidth: isMatched ? 1.2 : 0.6)
                        )
                    } else {
                        Button(action: onTapEmptySlot) {
                            HStack {
                                Text("车位 #\(idx + 1) · 空闲可上车")
                                Spacer()
                                Text("+ 选账号 / 粘贴")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                    .foregroundStyle(Color(.separator))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func miniAction(_ title: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color(.secondarySystemGroupedBackground))
            .foregroundStyle(tint)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .buttonStyle(.plain)
    }

    private func miniIconAction(icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color(.secondarySystemGroupedBackground))
                .foregroundStyle(tint)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}
