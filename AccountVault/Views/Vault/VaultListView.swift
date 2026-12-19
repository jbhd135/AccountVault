import SwiftUI

enum VaultDisplayMode: String, CaseIterable, Identifiable {
    case hierarchy = "关系树"
    case flat = "平铺"

    var id: String { rawValue }
}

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

private struct VaultAppLinkTarget: Identifiable {
    let accountID: UUID
    let appleEmail: String
    let app: SubscribedApp
    let currentLinkedEmail: String?

    var id: String {
        "\(accountID.uuidString)_\(app.rawValue)"
    }
}

struct VaultListView: View {
    @EnvironmentObject private var store: VaultStore
    @Binding var externalFocusEmail: String?
    let onOpenFamilyGroup: (UUID, String?) -> Void
    let onJumpToImport: () -> Void

    init(
        externalFocusEmail: Binding<String?> = .constant(nil),
        onOpenFamilyGroup: @escaping (UUID, String?) -> Void = { _, _ in },
        onJumpToImport: @escaping () -> Void
    ) {
        self._externalFocusEmail = externalFocusEmail
        self.onOpenFamilyGroup = onOpenFamilyGroup
        self.onJumpToImport = onJumpToImport
    }

    @State private var searchText = ""
    /// 默认「平铺」：高频的密码 / 2FA / 筛选都在平铺卡片上；关系树作为可选视图
    @AppStorage("vault.displayMode") private var displayMode: VaultDisplayMode = .flat
    @SceneStorage("vault.expandedTreeGroupIDs") private var expandedTreeGroupIDsRaw: String = ""
    @State private var typeFilter: VaultTypeFilter = .all
    @State private var subFilter = "all"

    @State private var selectedRecord: AccountRecord?
    @State private var editingRecord: AccountRecord?
    @State private var noteEditingRecord: AccountRecord?
    @State private var assigningRecord: AccountRecord?
    @State private var newFamilyPrefill: NewFamilyPrefill?
    @State private var showingCreateSheet = false
    @State private var linkingAppTarget: VaultAppLinkTarget?

    private var expandedTreeGroupIDs: Set<UUID> {
        get { ExpandedIDCodec.decode(expandedTreeGroupIDsRaw) }
        nonmutating set { expandedTreeGroupIDsRaw = ExpandedIDCodec.encode(newValue) }
    }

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
            for app in SubscribedApp.allCases where store.records.contains(where: { $0.type == .appleID && $0.subscribedApps.contains(app) }) {
                chips.append(("app:\(app.rawValue)", app.rawValue))
            }
        }
        if store.records.contains(where: {
            if typeFilter == .appleID && $0.type != .appleID { return false }
            if typeFilter == .email && $0.type != .email { return false }
            let st = ExpiryDateHelper.parse($0.dueDateText).status
            return st == .expired || st == .soon
        }) {
            chips.append(("expiring:all", "即将到期"))
        }
        let conflictCount = store.records.filter { r in
            if typeFilter == .appleID && r.type != .appleID { return false }
            if typeFilter == .email && r.type != .email { return false }
            return !store.accountConflicts(for: r).isEmpty
        }.count
        // 处理完最后一个时保留筛选项，避免列表停在空白页却找不到取消的按钮
        if conflictCount > 0 || subFilter == "conflict:all" {
            chips.append(("conflict:all", conflictCount > 0 ? "信息不一致 \(conflictCount)" : "信息不一致（已处理完）"))
        }
        if typeFilter != .appleID {
            for p in providers {
                chips.append(("provider:\(p)", p))
            }
            for sale in EmailSaleStatus.allCases where store.records.contains(where: { $0.type == .email && $0.saleStatus == sale }) {
                chips.append(("sale:\(sale.rawValue)", sale.rawValue))
            }
            for tier in EmailMembershipTier.allCases where tier != .none && store.records.contains(where: { $0.type == .email && $0.membershipTier == tier }) {
                chips.append(("tier:\(tier.rawValue)", tier.rawValue))
            }
            for method in EmailSubscriptionMethod.allCases where method != .unset && store.records.contains(where: { $0.type == .email && $0.subscriptionMethod == method }) {
                chips.append(("method:\(method.rawValue)", method.rawValue))
            }
            for offer in EmailOfferEligibility.allCases where offer != .unset && store.records.contains(where: { $0.isGoogleEmail && $0.offerEligibility == offer }) {
                chips.append(("offer:\(offer.rawValue)", offer.rawValue))
            }
            if typeFilter == .email {
                for app in SubscribedApp.allCases where store.records.contains(where: { $0.type == .email && store.appSubscriptions(forEmail: $0.email).contains(where: { $0.app == app }) }) {
                    chips.append(("app:\(app.rawValue)", app.rawValue))
                }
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
                        case "sale": if r.type != .email || r.saleStatus.rawValue != parts[1] { return false }
                        case "tier": if r.type != .email || r.membershipTier.rawValue != parts[1] { return false }
                        case "method": if r.type != .email || r.subscriptionMethod.rawValue != parts[1] { return false }
                        case "offer": if !r.isGoogleEmail || r.offerEligibility.rawValue != parts[1] { return false }
                        case "conflict":
                            if store.accountConflicts(for: r).isEmpty { return false }
                        case "expiring":
                            let st = ExpiryDateHelper.parse(r.dueDateText).status
                            if st != .expired && st != .soon { return false }
                        case "app":
                            if r.type == .appleID {
                                if !r.subscribedApps.contains(where: { $0.rawValue == parts[1] }) { return false }
                            } else {
                                if !store.appSubscriptions(forEmail: r.email).contains(where: { $0.app.rawValue == parts[1] }) { return false }
                            }
                        default: break
                        }
                    }
                }

                return matchesRecordSearch(r, query: q)
            }
            .sorted { a, b in
                if a.pinned != b.pinned { return a.pinned && !b.pinned }
                return AccountRecord.importOrder(a, b)
            }
    }

    private var filteredTreeGroups: [FamilyGroup] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.familyGroups }
        return store.familyGroups.filter { g in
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

    private var unassignedRecords: [AccountRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.records
            .filter { r in
                !store.isEmailInAnyFamily(r.email) && matchesRecordSearch(r, query: q)
            }
            .sorted { a, b in
                if a.pinned != b.pinned { return a.pinned && !b.pinned }
                if a.type != b.type { return a.type == .appleID }
                return AccountRecord.importOrder(a, b)
            }
    }

    private func matchesRecordSearch(_ r: AccountRecord, query q: String) -> Bool {
        guard !q.isEmpty else { return true }
        let qaText = r.securityQuestions.map { "\($0.label) \($0.answer)" }.joined(separator: " ")
        let extraText: String
        if r.type == .appleID {
            let linkedEmails = r.subscribedAppEmails.values.joined(separator: " ")
            extraText = "\(SubscribedApp.joined(r.subscribedApps)) \(r.balanceAmount) \(r.appleRenewalDate) \(linkedEmails)"
        } else {
            let subs = store.appSubscriptions(forEmail: r.email)
            let subAppsText = subs.map { "\($0.app.rawValue) \($0.app.shortName) \($0.appleIDEmail)" }.joined(separator: " ")
            let tierText = r.membershipTier == .none ? "" : r.membershipTier.rawValue
            extraText = "\(r.saleStatus.rawValue) \(tierText) \(r.subscriptionMethod.rawValue) \(r.subscriptionExpiry) \(subAppsText)"
        }
        let haystack = [
            r.email, r.effectiveRecoveryEmail, r.region, r.birthday,
            r.status.rawValue, r.notes, r.tags.joined(separator: " "),
            qaText, RegionHelper.emailProvider(for: r.email), extraText
        ].joined(separator: " ").lowercased()
        return haystack.contains(q)
    }

    var body: some View {
        NavigationStack {
            TopScrollView {
                LazyVStack(spacing: 12) {
                    modeToggleHeader

                    if displayMode == .hierarchy {
                        hierarchyContent
                    } else {
                        flatContent
                    }
                }
                .padding(.horizontal, VaultTheme.pagePadding)
                .padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("账号库")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "秒搜邮箱、土耳其、密保、1974、备注...")
            .onAppear {
                applyExternalFocusIfNeeded()
            }
            .onChange(of: externalFocusEmail) { _, _ in
                applyExternalFocusIfNeeded()
            }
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
                    Menu {
                        Button {
                            showingCreateSheet = true
                        } label: {
                            Label("手动新建账号", systemImage: "square.and.pencil")
                        }
                        Button(action: onJumpToImport) {
                            Label("智能粘贴 / Excel 导入", systemImage: "doc.on.clipboard")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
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
                .macLargeSheet()
            }
            .sheet(item: $editingRecord) { rec in
                AccountEditSheet(existing: rec)
                .macLargeSheet()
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
                .macLargeSheet()
            }
            .sheet(isPresented: $showingCreateSheet) {
                AccountEditSheet(existing: nil)
                .macLargeSheet()
            }
            .sheet(item: $linkingAppTarget) { target in
                AppEmailLinkSheet(
                    appleIDEmail: target.appleEmail,
                    app: target.app,
                    currentLinkedEmail: target.currentLinkedEmail,
                    onSelectEmail: { email in
                        store.linkAccountSubscribedApp(accountID: target.accountID, app: target.app, toEmail: email)
                    },
                    onJumpToEmail: { targetEmail in
                        focusEmailInFlatMode(targetEmail)
                    }
                )
            }
        }
    }

    // MARK: - Top Display Mode Switcher

    private var modeToggleHeader: some View {
        HStack(spacing: 10) {
            Picker("展示模式", selection: $displayMode) {
                ForEach(VaultDisplayMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 180)

            Spacer()

            Text("\(store.familyGroups.count) 组 · \(store.records.count) 账号")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Hierarchy Tree Mode

    @ViewBuilder
    private var hierarchyContent: some View {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let groups = filteredTreeGroups
        let freeRecords = unassignedRecords
        let expanded = expandedTreeGroupIDs

        if groups.isEmpty && freeRecords.isEmpty {
            emptyStateCard
        } else {
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("已归属家庭组关系树", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(groups.count) 组")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 2)

                    HierarchyTreeLegendStrip()

                    ForEach(groups) { group in
                        let isExpanded = !q.isEmpty || expanded.contains(group.id)
                        VaultFamilyTreeCard(
                            group: group,
                            isExpanded: isExpanded,
                            highlightQuery: q,
                            onToggleExpand: {
                                var ids = expandedTreeGroupIDs
                                if ids.contains(group.id) {
                                    ids.remove(group.id)
                                } else {
                                    ids.insert(group.id)
                                }
                                ids.formIntersection(Set(store.familyGroups.map(\.id)))
                                withAnimation(.snappy(duration: 0.24)) {
                                    expandedTreeGroupIDs = ids
                                }
                            },
                            onJumpToFamilyTab: { targetEmail in
                                onOpenFamilyGroup(group.id, targetEmail)
                            },
                            onOpenAccountDetail: { email in
                                if let rec = store.findRecord(byEmail: email) {
                                    selectedRecord = rec
                                } else {
                                    store.showToast("该邮箱仅存在于家庭组中，点右上角可跳转管理")
                                }
                            }
                        )
                    }
                }
            }

            if !freeRecords.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("未分配独立账号", systemImage: "tray")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(freeRecords.count) 条可组车")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 2)
                    .padding(.top, groups.isEmpty ? 0 : 6)

                    CardColumns {
                        ForEach(freeRecords) { record in
                            makeAccountCard(record: record, usages: [])
                        }
                    }
                }
            }
        }
    }

    // MARK: - Flat Mode

    @ViewBuilder
    private var flatContent: some View {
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

        let recs = filteredRecords
        if recs.isEmpty {
            emptyStateCard
        } else {
            CardColumns {
                ForEach(recs) { record in
                    let usages = store.familyUsages(forEmail: record.email)
                    makeAccountCard(record: record, usages: usages)
                }
            }
        }
    }

    private func makeAccountCard(record: AccountRecord, usages: [FamilyUsageMatch]) -> some View {
        let emailSubs = record.type == .email ? store.appSubscriptions(forEmail: record.email) : []
        return AccountCardView(
            record: record,
            familyUsages: usages,
            emailSubscriptions: emailSubs,
            hideSecrets: store.hideSecrets,
            hasInfoConflict: !store.accountConflicts(for: record).isEmpty,
            onTapCard: { selectedRecord = record },
            onTapUsage: { usage in
                onOpenFamilyGroup(usage.groupID, record.email)
            },
            onTapSubscribedApp: { app in
                linkingAppTarget = VaultAppLinkTarget(
                    accountID: record.id,
                    appleEmail: record.email,
                    app: app,
                    currentLinkedEmail: record.subscribedAppEmails[app.rawValue]
                )
            },
            onTapEmailSubscription: { sub in
                focusEmailInFlatMode(sub.appleIDEmail)
                store.showToast("\(sub.app.rawValue) 来自 \(sub.appleIDEmail)")
            },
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
            },
            onAdjustCooldown72h: { hours in
                store.adjustAccountCooldown72h(accountID: record.id, byHours: hours)
            },
            onRenew: {
                if record.type == .appleID {
                    store.renewAppleAccount(id: record.id, months: 1)
                } else {
                    store.renewEmailAccount(id: record.id, months: 1)
                }
            },
            onSelectOffer: { offer in
                store.setOfferEligibility(accountID: record.id, offer)
            },
            onToggleSale: {
                store.toggleSaleStatus(accountID: record.id)
            }
        )
        .contextMenu { accountContextMenu(for: record) }
    }

    /// 长按卡片的完整操作菜单（复制、置顶、备注、编组、删除——删除可在提示条中撤销）
    @ViewBuilder
    private func accountContextMenu(for record: AccountRecord) -> some View {
        Section {
            Button {
                store.copy(record.email, label: "账号邮箱")
            } label: {
                Label("复制邮箱", systemImage: "envelope")
            }
            Button {
                store.copy(record.password, label: "密码")
            } label: {
                Label("复制密码", systemImage: "key")
            }
            Button {
                store.copy(ClipboardHelper.formatStandardCopyText(for: record), label: "统一排版文本")
            } label: {
                Label("统一格式复制", systemImage: "doc.on.doc")
            }
            if record.hasTOTP {
                Button {
                    store.copyLiveTOTP(secret: record.effectiveTOTPSecret)
                } label: {
                    Label("复制 2FA 验证码", systemImage: "lock.rotation")
                }
            }
        }
        if record.type == .appleID {
            Section {
                ForEach(record.securityQuestions.filter { !$0.answer.isEmpty }) { q in
                    Button {
                        store.copy(q.answer, label: "密保(\(q.label))")
                    } label: {
                        Label("复制密保 · \(q.label)", systemImage: "questionmark.bubble")
                    }
                }
            }
        }
        Section {
            Button {
                store.togglePin(accountID: record.id)
            } label: {
                Label(record.pinned ? "取消置顶" : "置顶", systemImage: record.pinned ? "pin.slash" : "pin")
            }
            Button {
                noteEditingRecord = record
            } label: {
                Label(record.notes.isEmpty ? "添加备注" : "编辑备注", systemImage: "note.text")
            }
            Button {
                assigningRecord = record
            } label: {
                Label("编入家庭组", systemImage: "person.3")
            }
            Button {
                editingRecord = record
            } label: {
                Label("编辑", systemImage: "pencil")
            }
        }
        Button(role: .destructive) {
            store.deleteAccount(id: record.id)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private func focusEmailInFlatMode(_ target: String) {
        let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        displayMode = .flat
        typeFilter = .all
        subFilter = "all"
        searchText = clean
    }

    private func applyExternalFocusIfNeeded() {
        guard let target = externalFocusEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
              !target.isEmpty else { return }
        focusEmailInFlatMode(target)
        externalFocusEmail = nil
    }

    @ViewBuilder
    private var emptyStateCard: some View {
        if store.records.isEmpty && store.familyGroups.isEmpty {
            EmptyStateView(
                systemImage: "tray",
                title: "账号库还是空的",
                message: "粘贴邮箱 / 2FA / Apple ID 会自动识别排版，也可以直接导入 Excel",
                primaryTitle: "智能导入",
                primaryAction: onJumpToImport,
                secondaryTitle: "载入演示数据",
                secondaryAction: { store.loadSyntheticDemoData() }
            )
        } else {
            EmptyStateView(systemImage: "magnifyingglass", title: "没有找到匹配的账号", message: "换个关键词，或清除上方筛选")
        }
    }
}

// MARK: - Vault Hierarchy Tree Card (Compact Read-First Overview)

private struct VaultFamilyTreeCard: View {
    @EnvironmentObject private var store: VaultStore
    let group: FamilyGroup
    let isExpanded: Bool
    let highlightQuery: String
    let onToggleExpand: () -> Void
    let onJumpToFamilyTab: (String?) -> Void
    let onOpenAccountDetail: (String) -> Void

    var body: some View {
        let flag = RegionHelper.flag(for: group.appleID.region)
        let maxSlots = group.effectiveMaxSlots

        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 6) {
                Button(action: onToggleExpand) {
                    HStack(spacing: 6) {
                        FamilyPlanBadge(plan: group.planType)
                        Text(group.name.isEmpty ? "未命名家庭组" : group.name)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    onJumpToFamilyTab(nil)
                } label: {
                    HStack(spacing: 2) {
                        Text("去家庭组")
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.accentColor.opacity(0.12))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onToggleExpand) {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "收起" : "展开")
            }

            // 折叠时的「Apple ID → 主号」速览
            Button(action: onToggleExpand) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        if !flag.isEmpty {
                            Text(flag).font(.caption2)
                        }
                        Text(group.appleID.email.isEmpty ? "未设订阅 Apple ID" : group.appleID.email)
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                            .foregroundStyle(group.appleID.email.isEmpty ? .tertiary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if group.subscriptionSource == .appleID, let app = group.resolvedSubscribedApp {
                            SubscribedAppIconView(app: app, size: 17, cornerRadius: 4.5)
                        }
                        if let bal = group.appleID.balanceDisplay {
                            Text(bal)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Color.teal)
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 2)
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text(group.masterAccount.email.isEmpty ? "未设会员主号" : group.masterAccount.email)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(group.masterAccount.email.isEmpty ? .tertiary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if group.isMasterSubscriber {
                            FamilySubscriberIconView(app: group.resolvedSubscribedApp, size: 17)
                        }
                        SlotOccupancyDotsView(group: group)
                        Text("\(group.filledCount)/\(maxSlots)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().padding(.vertical, 10)

                FamilyTreeView(
                    group: group,
                    style: .compact,
                    highlightQuery: highlightQuery,
                    onOpenAccount: onOpenAccountDetail
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .vaultCard(padding: 13, radius: 18)
    }
}

// MARK: - Decluttered Account Card View

private struct AccountCardView: View {
    let record: AccountRecord
    let familyUsages: [FamilyUsageMatch]
    let emailSubscriptions: [EmailAppSubscription]
    let hideSecrets: Bool
    let hasInfoConflict: Bool
    let onTapCard: () -> Void
    let onTapUsage: (FamilyUsageMatch) -> Void
    let onTapSubscribedApp: (SubscribedApp) -> Void
    let onTapEmailSubscription: (EmailAppSubscription) -> Void
    let onTogglePin: () -> Void
    let onEditNote: () -> Void
    let onQuickAssignFamily: () -> Void
    let onCopy: (String, String) -> Void
    let onCopyLiveTOTP: (String) -> Void
    let onCopyFormatted: () -> Void
    let onStartResetCooldown72h: () -> Void
    let onClearCooldown72h: () -> Void
    let onAdjustCooldown72h: (Int) -> Void
    let onRenew: () -> Void
    let onSelectOffer: (EmailOfferEligibility) -> Void
    var onToggleSale: (() -> Void)? = nil

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return hideSecrets ? "••••••••" : s
    }

    static func importTimeText(_ date: Date) -> String {
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = cal.isDate(date, equalTo: Date(), toGranularity: .year) ? "MM/dd HH:mm" : "yyyy/MM/dd HH:mm"
        return df.string(from: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Decluttered Top Row: Type Pill + Non-Normal Status + Pin + More Menu
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        if record.type == .appleID {
                            let flag = RegionHelper.flag(for: record.region)
                            Text("\(flag) \(record.region.isEmpty ? "Apple ID" : record.region)")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.13))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                        } else {
                            Text(RegionHelper.emailProvider(for: record.email))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color(.tertiarySystemFill))
                                .foregroundStyle(.secondary)
                                .clipShape(Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        if record.status != .normal {
                            StatusPill(status: record.status)
                        }

                        if hasInfoConflict {
                            Button(action: onTapCard) {
                                Label("信息不一致", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.orange.opacity(0.15))
                                    .foregroundStyle(.orange)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if record.type == .email {
                            EmailSalePills(sale: record.saleStatus, method: record.subscriptionMethod, tier: record.membershipTier, onToggleSale: onToggleSale)
                        }

                        if record.isGoogleEmail {
                            OfferEligibilityPill(offer: record.offerEligibility) { onSelectOffer($0) }
                        }
                    }
                }

                Button(action: onTogglePin) {
                    Image(systemName: record.pinned ? "star.fill" : "star")
                        .font(.subheadline)
                        .foregroundStyle(record.pinned ? Color.orange : Color(.tertiaryLabel))
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        onTapCard()
                    } label: {
                        Label("查看 / 编辑详情", systemImage: "doc.text.magnifyingglass")
                    }
                    Button {
                        onQuickAssignFamily()
                    } label: {
                        Label("编入家庭组", systemImage: "person.3.fill")
                    }
                    Button {
                        onEditNote()
                    } label: {
                        Label(record.notes.isEmpty ? "添加备注" : "编辑备注", systemImage: "note.text")
                    }
                    if record.type == .appleID {
                        Button {
                            onStartResetCooldown72h()
                        } label: {
                            Label(record.cooldownEndAt == nil ? "开启 72h 限购倒计时" : "重置 72h 限购倒计时", systemImage: "timer")
                        }
                        Button {
                            onRenew()
                        } label: {
                            Label(record.appleRenewalDate.isEmpty ? "设续费日为 1 个月后" : "已续费，顺延 1 个月", systemImage: "calendar.badge.plus")
                        }
                    } else {
                        Button {
                            onRenew()
                        } label: {
                            Label("订阅续期 +1 月", systemImage: "calendar.badge.plus")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(2)
                }
                .macInlineMenu()
            }

            // Email & Password (tap body to open detail)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.email)
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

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
                    } else if record.type == .email && !record.subscriptionExpiry.isEmpty {
                        RenewableExpiryBadge(raw: record.subscriptionExpiry, onRenew: onRenew)
                    }
                }

                if record.type == .appleID && !record.appleRenewalDate.isEmpty {
                    HStack {
                        Label("续费日", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        RenewableExpiryBadge(raw: record.appleRenewalDate, onRenew: onRenew)
                    }
                }

                if let createdAt = record.createdAt {
                    Label("导入于 \(Self.importTimeText(createdAt))", systemImage: "square.and.arrow.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .labelStyle(.titleAndIcon)
                }

                if record.type == .email && !record.effectiveRecoveryEmail.isEmpty {
                    Text("辅助：\(record.effectiveRecoveryEmail)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTapCard)

            if record.type == .appleID && (!record.subscribedApps.isEmpty || record.balanceDisplay != nil) {
                HStack(spacing: 6) {
                    if let bal = record.balanceDisplay {
                        BalancePill(text: bal)
                    }
                    SubscribedAppChipsView(
                        apps: record.subscribedApps,
                        appEmails: record.subscribedAppEmails,
                        onTapApp: onTapSubscribedApp
                    )
                }
            }

            if record.type == .email && !emailSubscriptions.isEmpty {
                EmailSubscribedAppsView(
                    subscriptions: emailSubscriptions,
                    onTapSubscription: onTapEmailSubscription
                )
            }

            // Clickable Family Usage Chips (Jump to Family Tab)
            if !familyUsages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(familyUsages) { usage in
                            Button {
                                onTapUsage(usage)
                            } label: {
                                HStack(spacing: 5) {
                                    FamilyRoleBadge(role: usage.role, customLabel: usage.shortRoleLabel)
                                    Text("\(usage.planType.rawValue) · \(usage.groupName.isEmpty ? "家庭组" : usage.groupName)")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.bold))
                                        .imageScale(.small)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.trailing, 7)
                                .padding(.leading, 3)
                                .padding(.vertical, 3)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Note Strip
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
                    .padding(.vertical, 5)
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

            // Apple ID 72h Countdown (Only shown when active or ready, decluttered when idle)
            if record.type == .appleID {
                AppleCooldown72hBar(
                    endAt: record.cooldownEndAt,
                    hideWhenIdle: true,
                    onStartOrReset: onStartResetCooldown72h,
                    onClear: onClearCooldown72h,
                    onAdjust: onAdjustCooldown72h
                )
            }

            // 谷歌邮箱 72h 养号
            if record.isGoogleEmail {
                NurtureSection(record: record, subscriptions: emailSubscriptions)
            }

            // Live 2FA Strip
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
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Lightweight Copy Footer
            HStack(spacing: 7) {
                Button {
                    onCopy(record.email, "账号邮箱")
                } label: {
                    Text("复制邮箱")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .foregroundStyle(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button {
                    onCopy(record.password, "密码")
                } label: {
                    Text("复制密码")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .foregroundStyle(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button(action: onCopyFormatted) {
                    Text("统一格式")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.13))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .vaultCard(padding: 13, radius: 18)
    }
}
