import SwiftUI

enum FamilyFilterOption: String, CaseIterable, Identifiable {
    case all = "全部组"
    case expiring = "即将到期"
    case open = "有空位"

    var id: String { rawValue }
}

struct FamilyListView: View {
    @EnvironmentObject private var store: VaultStore
    let onJumpToFamilyImport: () -> Void

    @State private var searchText = ""
    @State private var filter: FamilyFilterOption = .all
    @State private var editingGroup: FamilyGroup?
    @State private var viewingAppleGroup: FamilyGroup?
    @State private var showingCreateSheet = false

    private var expiringCount: Int {
        store.familyGroups.filter { $0.expiryStats.urgent > 0 }.count
    }

    private var openCount: Int {
        store.familyGroups.filter { $0.openSlots > 0 }.count
    }

    private var filteredGroups: [FamilyGroup] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.familyGroups.filter { g in
            switch filter {
            case .all: break
            case .expiring: if g.expiryStats.urgent == 0 { return false }
            case .open: if g.openSlots == 0 { return false }
            }
            guard !q.isEmpty else { return true }
            let memberHay = g.members.map { "\($0.email) \($0.expiry) \($0.note)" }.joined(separator: " ")
            let sqHay = g.appleID.securityQuestions.map { "\($0.label) \($0.answer)" }.joined(separator: " ")
            let all = [
                g.name, g.renewalDate, g.notes,
                g.appleID.email, g.appleID.region, g.appleID.birthday, sqHay,
                g.masterAccount.email, g.masterAccount.expiry, memberHay
            ].joined(separator: " ").lowercased()
            return all.contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    // Filter chips + 7-row paste shortcut
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                FilterChipButton(title: "全部组 \(store.familyGroups.count)", isSelected: filter == .all) {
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
                                onViewAppleDetail: { viewingAppleGroup = group }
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
            .searchable(text: $searchText, prompt: "搜 Apple ID、主号、任意子账号或日期...")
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
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.3")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(store.familyGroups.isEmpty ? "还没有家庭组记录" : "没有找到匹配的家庭组")
                .font(.headline)
            Text("支持直接从 Excel 框选 7 行（Apple ID + 会员主号 + 5 个子账号）整组粘贴导入")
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

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return hideSecrets ? "••••••••" : s
    }

    var body: some View {
        let maxSlots = max(5, group.maxMembers)
        let stats = group.expiryStats
        let flag = RegionHelper.flag(for: group.appleID.region)

        VStack(alignment: .leading, spacing: 10) {
            // Group Header
            HStack(spacing: 6) {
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

                if stats.urgent > 0 {
                    Text("\(stats.urgent)项预警")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((stats.expired > 0 ? Color.red : Color.orange).opacity(0.16))
                        .foregroundStyle(stats.expired > 0 ? Color.red : Color.orange)
                        .clipShape(Capsule())
                }

                Spacer()

                Button("复制整组") {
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

            Divider()

            // Layer 1: Subscribing Apple ID (Green accent, clean without extra bottom clutter)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("① 订阅 Apple ID \(flag)\(group.appleID.region.isEmpty ? "" : " \(group.appleID.region)")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                    Spacer()
                    miniAction("复制ID") { store.copy(group.appleID.email, label: "Apple ID 账号") }
                    miniAction("密码") { store.copy(group.appleID.password, label: "Apple ID 密码") }
                    miniAction("密保", tint: .accentColor, action: onViewAppleDetail)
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

            // Layer 3: 5 Sub-Account Slots (with Expiry, +1月, and Delete button)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("③ 家庭组子账号（点击邮箱复制）")
                    Spacer()
                    Text("到期 / 续期 / 删除")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                ForEach(0..<maxSlots, id: \.self) { idx in
                    if idx < group.members.count, !group.members[idx].email.isEmpty {
                        let member = group.members[idx]
                        let isMatched = !highlightQuery.isEmpty && member.email.lowercased().contains(highlightQuery)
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
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(isMatched ? Color.accentColor.opacity(0.12) : Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isMatched ? Color.accentColor : Color(.separator).opacity(0.35), lineWidth: isMatched ? 1.2 : 0.6)
                        )
                    } else {
                        Button(action: onEditGroup) {
                            HStack {
                                Text("车位 #\(idx + 1) · 空闲可上车")
                                Spacer()
                                Text("+ 添加子账号")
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
}
