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
    @Binding var focusedGroupID: UUID?
    @Binding var focusedEmail: String?
    let onOpenVaultEmail: (String) -> Void
    let onJumpToFamilyImport: () -> Void

    init(
        focusedGroupID: Binding<UUID?> = .constant(nil),
        focusedEmail: Binding<String?> = .constant(nil),
        onOpenVaultEmail: @escaping (String) -> Void = { _ in },
        onJumpToFamilyImport: @escaping () -> Void
    ) {
        self._focusedGroupID = focusedGroupID
        self._focusedEmail = focusedEmail
        self.onOpenVaultEmail = onOpenVaultEmail
        self.onJumpToFamilyImport = onJumpToFamilyImport
    }

    @State private var searchText = ""
    @State private var planFilter: FamilyPlanType? = nil
    @State private var filter: FamilyFilterOption = .all
    /// 展开状态按场景持久化，切后台 / 重启后保持
    @SceneStorage("family.expandedGroupIDs") private var expandedGroupIDsRaw: String = ""
    @State private var highlightedGroupID: UUID?
    @State private var highlightedEmail: String?
    @State private var highlightClearTask: Task<Void, Never>?

    @State private var editingGroup: FamilyGroup?
    @State private var viewingAppleGroup: FamilyGroup?
    @State private var showingCreateSheet = false
    @State private var noteTarget: FamilyNoteTarget?
    @State private var quickPickSubGroup: FamilyGroup?
    @State private var quickSlotActionGroup: FamilyGroup?

    private var expandedGroupIDs: Set<UUID> {
        get { ExpandedIDCodec.decode(expandedGroupIDsRaw) }
        nonmutating set { expandedGroupIDsRaw = ExpandedIDCodec.encode(newValue) }
    }

    private var normalizedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var expiringCount: Int {
        store.familyGroups.filter { $0.expiryStats.urgent > 0 }.count
    }

    private var totalOpenSlotsCount: Int {
        store.familyGroups.reduce(0) { $0 + $1.openSlots }
    }

    private func planCount(_ plan: FamilyPlanType) -> Int {
        store.familyGroups.filter { $0.planType == plan }.count
    }

    private var filteredGroups: [FamilyGroup] {
        let q = normalizedQuery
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
                g.name, g.planType.rawValue, g.renewalDate, g.subscriptionSource.rawValue, g.cardNumber, g.subscriberEmail, g.notes,
                g.appleID.email, g.appleID.region, g.appleID.birthday, g.appleID.notes,
                SubscribedApp.joined(g.appleID.subscribedApps), g.appleID.balanceAmount, sqHay,
                g.masterAccount.email, g.masterAccount.expiry, g.masterAccount.notes, memberHay
            ].joined(separator: " ").lowercased()
            return all.contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                // 每次渲染只计算一次，避免在多个子视图里重复过滤
                let groups = filteredGroups
                let q = normalizedQuery
                let expanded = expandedGroupIDs

                ScrollView {
                    LazyVStack(spacing: 12) {
                        summaryBar

                        filterSection(groups: groups, expanded: expanded)

                        if !store.familyGroups.isEmpty {
                            HierarchyTreeLegendStrip()
                        }

                        if groups.isEmpty {
                            emptyStateCard
                        } else {
                            ForEach(groups) { group in
                                FamilyGroupCardView(
                                    group: group,
                                    isExpanded: !q.isEmpty || expanded.contains(group.id),
                                    isGroupHighlighted: highlightedGroupID == group.id,
                                    highlightedEmail: highlightedGroupID == group.id ? highlightedEmail : nil,
                                    highlightQuery: q,
                                    onToggleExpand: { toggleExpand(group.id) },
                                    onEditGroup: { editingGroup = group },
                                    onViewAppleDetail: { viewingAppleGroup = group },
                                    onEditGroupNote: { noteTarget = .group(group) },
                                    onEditAppleNote: { noteTarget = .appleID(group) },
                                    onEditMasterNote: { noteTarget = .master(group) },
                                    onEditMemberNote: { idx in noteTarget = .member(group, idx) },
                                    onTapEmptySlot: { quickSlotActionGroup = group },
                                    onOpenInVault: onOpenVaultEmail
                                )
                                .id(group.id)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .onAppear {
                    handleExternalFocusIfNeeded(proxy: proxy)
                }
                .onChange(of: focusedGroupID) { _, _ in
                    handleExternalFocusIfNeeded(proxy: proxy)
                }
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
                    .accessibilityLabel(store.hideSecrets ? "显示密码" : "隐藏密码")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingCreateSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .accessibilityLabel("新建家庭组")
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

    // MARK: - Expand State

    private func toggleExpand(_ id: UUID) {
        var ids = expandedGroupIDs
        if ids.contains(id) {
            ids.remove(id)
        } else {
            ids.insert(id)
        }
        // 顺带清理已删除家庭组的残留 ID
        let alive = Set(store.familyGroups.map(\.id))
        ids.formIntersection(alive)
        withAnimation(.snappy(duration: 0.24)) {
            expandedGroupIDs = ids
        }
    }

    private func setExpanded(_ shouldExpand: Bool, for groups: [FamilyGroup]) {
        var ids = expandedGroupIDs
        for g in groups {
            if shouldExpand {
                ids.insert(g.id)
            } else {
                ids.remove(g.id)
            }
        }
        withAnimation(.snappy(duration: 0.24)) {
            expandedGroupIDs = ids
        }
    }

    // MARK: - Overview & Filters

    private var summaryBar: some View {
        HStack(spacing: 8) {
            summaryStatButton(
                title: "家庭组",
                value: "\(store.familyGroups.count)",
                tint: .accentColor,
                isActive: filter == .all && planFilter == nil
            ) {
                planFilter = nil
                filter = .all
            }

            summaryStatButton(
                title: "空车位",
                value: "\(totalOpenSlotsCount)",
                tint: .green,
                isActive: filter == .open
            ) {
                filter = (filter == .open) ? .all : .open
            }

            summaryStatButton(
                title: "到期预警",
                value: "\(expiringCount)",
                tint: expiringCount > 0 ? .orange : .secondary,
                isActive: filter == .expiring
            ) {
                filter = (filter == .expiring) ? .all : .expiring
            }
        }
    }

    private func summaryStatButton(title: String, value: String, tint: Color, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(value)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isActive ? tint.opacity(0.6) : Color(.separator).opacity(0.22), lineWidth: isActive ? 1.2 : 0.6)
            )
        }
        .buttonStyle(.plain)
    }

    private func filterSection(groups: [FamilyGroup], expanded: Set<UUID>) -> some View {
        let allExpanded = !groups.isEmpty && groups.allSatisfy { expanded.contains($0.id) }

        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    FilterChipButton(title: "全套餐", isSelected: planFilter == nil) {
                        planFilter = nil
                    }
                    ForEach(FamilyPlanType.allCases) { p in
                        FilterChipButton(title: "\(p.displayName) \(planCount(p))", isSelected: planFilter == p) {
                            planFilter = (planFilter == p) ? nil : p
                        }
                    }
                }
            }

            if !groups.isEmpty {
                Button {
                    setExpanded(!allExpanded, for: groups)
                } label: {
                    Label(
                        allExpanded ? "收起" : "展开",
                        systemImage: allExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                    )
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.secondarySystemGroupedBackground))
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Button("粘贴7行", action: onJumpToFamilyImport)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
        }
    }

    private func handleExternalFocusIfNeeded(proxy: ScrollViewProxy) {
        guard let targetID = focusedGroupID else { return }
        let targetEmail = focusedEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        planFilter = nil
        filter = .all
        searchText = ""

        var ids = expandedGroupIDs
        ids.insert(targetID)
        withAnimation(.snappy(duration: 0.24)) {
            expandedGroupIDs = ids
            highlightedGroupID = targetID
            highlightedEmail = (targetEmail?.isEmpty == false) ? targetEmail : nil
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo(targetID, anchor: .center)
            }
        }

        focusedGroupID = nil
        focusedEmail = nil

        highlightClearTask?.cancel()
        highlightClearTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                highlightedGroupID = nil
                highlightedEmail = nil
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

// MARK: - Family Group Card (未展开 8 行总览 + 展开三级树)

private struct FamilyGroupCardView: View {
    @EnvironmentObject private var store: VaultStore
    let group: FamilyGroup
    let isExpanded: Bool
    let isGroupHighlighted: Bool
    let highlightedEmail: String?
    let highlightQuery: String
    let onToggleExpand: () -> Void
    let onEditGroup: () -> Void
    let onViewAppleDetail: () -> Void
    let onEditGroupNote: () -> Void
    let onEditAppleNote: () -> Void
    let onEditMasterNote: () -> Void
    let onEditMemberNote: (Int) -> Void
    let onTapEmptySlot: () -> Void
    let onOpenInVault: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isExpanded {
                collapsedRowsCard
            } else {
                expandedHeaderRow

                Divider()
                    .padding(.vertical, 10)

                expandedTree
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isGroupHighlighted ? Color.accentColor : Color(.separator).opacity(0.28),
                    lineWidth: isGroupHighlighted ? 1.6 : 0.6
                )
        )
    }

    // MARK: Collapsed · 未展开模式（满车 8 行，未满车隐藏空位）

    private var collapsedRowsCard: some View {
        let filledMembers = group.filledMemberEntries

        return VStack(alignment: .leading, spacing: 5) {
            // 第 1 行：订阅来源（苹果ID+订阅App+续费日期 或 卡订阅+卡号+续费日期）
            subscriptionSourceRow

            // 第 2 行：母号行（暖橙色系区分）
            masterCollapsedRow

            // 第 3~7 行：已有子号行（清爽蓝色系区分，空位不显示）
            ForEach(Array(filledMembers.enumerated()), id: \.element.member.id) { displayPos, entry in
                memberCollapsedRow(displayIndex: displayPos + 1, entry: entry)
            }

            // 最后一行（满车为第 8 行）：车队情况（满车 / 空余车位数 + 操作）
            fleetFooterRow
        }
    }

    private var subscriptionSourceRow: some View {
        let renewalRaw = group.effectiveRenewalDate
        let subscribedApp = group.resolvedSubscribedApp
        let accent: Color = group.subscriptionSource == .card ? .purple : .green

        return HStack(spacing: 6) {
            if group.subscriptionSource == .card {
                let cardText = group.cardNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                Button {
                    if !cardText.isEmpty {
                        store.copy(cardText, label: "订阅卡号")
                    } else {
                        onToggleExpand()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "creditcard.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.purple)
                        Text("卡订阅")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.purple.opacity(0.16))
                            .foregroundStyle(Color.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 4.5))
                        Text(cardText.isEmpty ? "未填卡号" : cardText)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(cardText.isEmpty ? .tertiary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                let appleEmail = group.appleID.email.trimmingCharacters(in: .whitespacesAndNewlines)
                Button {
                    if !appleEmail.isEmpty {
                        store.copy(appleEmail, label: "订阅 Apple ID")
                    } else {
                        onToggleExpand()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "apple.logo")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.green)
                        Text(appleEmail.isEmpty ? "未绑定 Apple ID" : appleEmail)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(appleEmail.isEmpty ? .tertiary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let app = subscribedApp {
                    SubscribedAppIconView(app: app, size: 19, cornerRadius: 5)
                }
            }

            if group.subscriptionSource == .card {
                Spacer(minLength: 4)
            }

            sourceRenewalPill(raw: renewalRaw, tint: accent)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(accent.opacity(0.08))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(accent)
                .frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func sourceRenewalPill(raw: String, tint: Color) -> some View {
        let info = ExpiryDateHelper.parse(raw)
        let text: String = {
            if raw.isEmpty { return "待设续费" }
            return info.formatted.isEmpty ? raw : "续 \(info.formatted)"
        }()
        let fg: Color = {
            switch info.status {
            case .expired: return .red
            case .soon: return .orange
            case .ok, .none: return raw.isEmpty ? Color(.tertiaryLabel) : tint
            }
        }()
        let bg: Color = {
            switch info.status {
            case .expired: return .red.opacity(0.14)
            case .soon: return .orange.opacity(0.14)
            case .ok, .none: return raw.isEmpty ? Color(.tertiarySystemFill) : tint.opacity(0.14)
            }
        }()

        return Text(text)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(bg)
            .foregroundStyle(fg)
            .clipShape(Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }

    private var masterCollapsedRow: some View {
        let master = group.masterAccount
        let cleanEmail = master.email.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 6) {
            Button {
                if !cleanEmail.isEmpty {
                    store.copy(cleanEmail, label: "母号邮箱")
                } else {
                    onToggleExpand()
                }
            } label: {
                HStack(spacing: 5) {
                    Text("母")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.orange.opacity(0.22))
                        .foregroundStyle(Color.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5))
                        .fixedSize(horizontal: true, vertical: false)

                    Text(cleanEmail.isEmpty ? "未绑定母号邮箱" : cleanEmail)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(cleanEmail.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            compactRenewalText(raw: master.expiry)

            if group.isMasterSubscriber {
                FamilySubscriberIconView(app: group.resolvedSubscribedApp, size: 19)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 5.5)
        .background(Color.orange.opacity(0.11))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.orange)
                .frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func memberCollapsedRow(displayIndex: Int, entry: (index: Int, member: FamilyMember)) -> some View {
        let member = entry.member
        let cleanEmail = member.email.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 6) {
            Button {
                store.copy(cleanEmail, label: "子号 #\(displayIndex)")
            } label: {
                HStack(spacing: 5) {
                    Text("子\(displayIndex)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.blue.opacity(0.16))
                        .foregroundStyle(Color.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5))
                        .fixedSize(horizontal: true, vertical: false)

                    Text(cleanEmail)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            compactRenewalText(raw: member.expiry)

            if group.isMemberSubscriber(at: entry.index) {
                FamilySubscriberIconView(app: group.resolvedSubscribedApp, size: 19)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .background(Color.blue.opacity(0.07))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.blue.opacity(0.85))
                .frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func compactRenewalText(raw: String) -> some View {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let info = ExpiryDateHelper.parse(clean)
        let fg: Color = {
            switch info.status {
            case .expired: return .red
            case .soon: return .orange
            case .ok, .none: return clean.isEmpty ? Color(.tertiaryLabel) : .secondary
            }
        }()

        return Text(clean.isEmpty ? "—" : info.formatted)
            .font(.caption2.monospacedDigit().weight(info.status == .ok || info.status == .none ? .regular : .semibold))
            .foregroundStyle(fg)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var fleetFooterRow: some View {
        let maxSlots = group.effectiveMaxSlots
        let open = group.openSlots
        let stats = group.expiryStats
        let cooldownState = Cooldown72hHelper.evaluate(endAt: group.appleID.cooldownEndAt).state

        return HStack(spacing: 6) {
            if open > 0 {
                Button(action: onTapEmptySlot) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.badge.plus")
                            .font(.caption2.weight(.semibold))
                        Text("空余 \(open) 个车位")
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.green.opacity(0.15))
                    .foregroundStyle(Color.green)
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onToggleExpand) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.3.fill")
                            .font(.caption2)
                        Text("满车 · \(group.filledCount)/\(maxSlots)")
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color(.tertiarySystemFill))
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
            }

            FamilyPlanBadge(plan: group.planType)

            if stats.urgent > 0 {
                Text("\(stats.urgent)预警")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background((stats.expired > 0 ? Color.red : Color.orange).opacity(0.15))
                    .foregroundStyle(stats.expired > 0 ? Color.red : Color.orange)
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }

            if cooldownState == .counting {
                Image(systemName: "hourglass")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.orange)
                    .accessibilityLabel("72h 限购倒计时中")
            } else if cooldownState == .ready {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.green)
                    .accessibilityLabel("72h 已开放购买")
            }

            Spacer(minLength: 4)

            groupActionMenu

            Button(action: onToggleExpand) {
                HStack(spacing: 3) {
                    Text("展开")
                    Image(systemName: "chevron.down")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开家庭组")
        }
        .padding(.top, 2)
    }

    // MARK: Expanded · 展开后顶栏 + 三级树

    private var expandedHeaderRow: some View {
        let stats = group.expiryStats
        let cooldownState = Cooldown72hHelper.evaluate(endAt: group.appleID.cooldownEndAt).state

        return HStack(spacing: 6) {
            Button(action: onToggleExpand) {
                HStack(spacing: 6) {
                    FamilyPlanBadge(plan: group.planType)

                    Text(group.name.isEmpty ? "未命名家庭组" : group.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if stats.urgent > 0 {
                        Text("\(stats.urgent)预警")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background((stats.expired > 0 ? Color.red : Color.orange).opacity(0.15))
                            .foregroundStyle(stats.expired > 0 ? Color.red : Color.orange)
                            .clipShape(Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if cooldownState == .counting {
                        Image(systemName: "hourglass")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.orange)
                    } else if cooldownState == .ready {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.green)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            groupActionMenu

            Button(action: onToggleExpand) {
                HStack(spacing: 3) {
                    Text("收起")
                    Image(systemName: "chevron.up")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起家庭组")
        }
    }

    private var groupActionMenu: some View {
        Menu {
            Button(action: onEditGroup) {
                Label("管理 / 编辑整组", systemImage: "slider.horizontal.3")
            }
            Button {
                store.copy(ClipboardHelper.formatFamilyGroupExcelText(for: group), label: "家庭组 7 行格式")
            } label: {
                Label("复制 7 行格式", systemImage: "doc.on.doc")
            }
            Button(action: onEditGroupNote) {
                Label(group.notes.isEmpty ? "添加家庭组备注" : "编辑家庭组备注", systemImage: "note.text")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(3)
        }
        .accessibilityLabel("家庭组操作")
    }

    // MARK: Expanded · 三级树

    private var expandedTree: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !group.notes.isEmpty {
                Button(action: onEditGroupNote) {
                    HStack(spacing: 6) {
                        Image(systemName: "note.text")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                        Text(group.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            FamilyTreeView(
                group: group,
                style: .full,
                highlightedEmail: highlightedEmail,
                highlightQuery: highlightQuery,
                onViewAppleDetail: onViewAppleDetail,
                onEditAppleNote: onEditAppleNote,
                onEditMasterNote: onEditMasterNote,
                onEditMemberNote: onEditMemberNote,
                onTapEmptySlot: onTapEmptySlot,
                onOpenAccount: onOpenInVault
            )
        }
    }
}
