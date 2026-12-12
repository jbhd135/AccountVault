import SwiftUI

enum FamilyTreeStyle {
    /// 家庭组 Tab：完整操作（续期、备注、72h、移出车位等）
    case full
    /// 账号库关系树：只读为主，保留复制邮箱 / 密码 / 2FA 这类高频操作
    case compact
}

/// 「订阅 Apple ID → 会员主号 → 子账号」三级树。家庭组 Tab 与账号库关系树共用这一份实现。
struct FamilyTreeView: View {
    @EnvironmentObject private var store: VaultStore

    let group: FamilyGroup
    var style: FamilyTreeStyle = .full
    var highlightedEmail: String? = nil
    var highlightQuery: String = ""
    var onViewAppleDetail: () -> Void = {}
    var onEditAppleNote: () -> Void = {}
    var onEditMasterNote: () -> Void = {}
    var onEditMemberNote: (Int) -> Void = { _ in }
    var onTapEmptySlot: () -> Void = {}
    /// full：跳到账号库查看；compact：打开账号详情
    var onOpenAccount: (String) -> Void = { _ in }

    @State private var pendingRemovalIndex: Int?
    @State private var linkingApp: SubscribedApp?

    /// 连线拐点高度（从行顶部算起，含 rowGap），与各节点卡片第一行的垂直中心对齐
    private var masterNodeY: CGFloat { style == .full ? 26 : 21 }
    private var memberNodeY: CGFloat { style == .full ? 23 : 21 }

    var body: some View {
        let maxSlots = group.effectiveMaxSlots

        VStack(alignment: .leading, spacing: 0) {
            // Level 0：订阅 Apple ID（根）
            appleNode

            // Level 1：会员主号（Apple ID 唯一的子节点）
            VStack(alignment: .leading, spacing: 0) {
                masterNode
                    .padding(.top, TreeMetrics.rowGap)
                    .treeBranch(isLast: true, color: .green, nodeY: masterNodeY)

                // Level 2：子账号车位（主号的子节点，再缩进一级）
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<maxSlots, id: \.self) { idx in
                        memberSlot(at: idx)
                            .padding(.top, TreeMetrics.rowGap)
                            .treeBranch(isLast: idx == maxSlots - 1, color: .orange, nodeY: memberNodeY)
                    }
                }
                .padding(.leading, TreeMetrics.indent)
            }
        }
        .confirmationDialog(
            removalDialogTitle,
            isPresented: Binding(
                get: { pendingRemovalIndex != nil },
                set: { if !$0 { pendingRemovalIndex = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let idx = pendingRemovalIndex {
                Button("移出车位", role: .destructive) {
                    store.removeFamilyMember(groupID: group.id, memberIndex: idx)
                    pendingRemovalIndex = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingRemovalIndex = nil
            }
        }
        .sheet(item: $linkingApp) { app in
            AppEmailLinkSheet(
                appleIDEmail: group.appleID.email,
                app: app,
                currentLinkedEmail: group.appleID.subscribedAppEmails[app.rawValue],
                onSelectEmail: { email in
                    store.linkFamilySubscribedApp(groupID: group.id, app: app, toEmail: email)
                },
                onJumpToEmail: { targetEmail in
                    onOpenAccount(targetEmail)
                }
            )
        }
    }

    // MARK: - Helpers

    private var removalDialogTitle: String {
        guard let idx = pendingRemovalIndex, group.members.indices.contains(idx) else {
            return "移出子账号"
        }
        return "确认将 \(group.members[idx].email) 移出车位 #\(idx + 1)？"
    }

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return store.hideSecrets ? "••••••••" : s
    }

    private func isHit(_ email: String, note: String = "") -> Bool {
        let key = FamilyHierarchyIndex.normalizedEmailKey(email)
        guard !key.isEmpty else { return false }
        if let h = highlightedEmail, !h.isEmpty, key == FamilyHierarchyIndex.normalizedEmailKey(h) {
            return true
        }
        if !highlightQuery.isEmpty {
            return key.contains(highlightQuery) || note.lowercased().contains(highlightQuery)
        }
        return false
    }

    private func isFilled(_ idx: Int) -> Bool {
        idx < group.members.count
            && !group.members[idx].email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Node Dispatch

    @ViewBuilder
    private var appleNode: some View {
        if style == .full {
            if group.subscriptionSource == .card {
                fullCardNode
            } else {
                fullAppleNode
            }
        } else if group.subscriptionSource == .card {
            let renew = group.effectiveRenewalDate
            let renewText = renew.isEmpty ? nil : "续 \(ExpiryDateHelper.parse(renew).formatted)"
            compactRow(
                role: .appleID,
                customLabel: "卡订阅",
                email: group.cardNumber,
                emptyText: "未填写订阅卡号",
                password: "",
                expiry: nil,
                extraBadge: renewText,
                totpSecret: "",
                tint: .purple
            )
        } else {
            let renew = group.effectiveRenewalDate
            let renewText = renew.isEmpty ? nil : "续 \(ExpiryDateHelper.parse(renew).formatted)"
            compactRow(
                role: .appleID,
                email: group.appleID.email,
                emptyText: "未填写 Apple ID",
                password: group.appleID.password,
                expiry: nil,
                extraBadge: [renewText, group.appleID.balanceDisplay].compactMap { $0 }.joined(separator: " · "),
                singleApp: group.resolvedSubscribedApp,
                totpSecret: "",
                tint: .green
            )
        }
    }

    @ViewBuilder
    private var masterNode: some View {
        if style == .full {
            fullMasterNode
        } else {
            compactRow(
                role: .master,
                email: group.masterAccount.email,
                emptyText: "未填写会员主号",
                password: group.masterAccount.password,
                expiry: group.masterAccount.expiry,
                onRenewExpiry: group.masterAccount.email.isEmpty ? nil : { store.renewFamilyMaster(groupID: group.id, months: 1) },
                singleApp: group.resolvedSubscribedApp,
                isSubscriberRow: group.isMasterSubscriber,
                totpSecret: group.masterAccount.totpSecret,
                tint: .orange
            )
        }
    }

    @ViewBuilder
    private func memberSlot(at idx: Int) -> some View {
        if isFilled(idx) {
            if style == .full {
                fullMemberRow(at: idx)
            } else {
                let m = group.members[idx]
                compactRow(
                    role: .member,
                    customLabel: "子#\(idx + 1)",
                    email: m.email,
                    emptyText: "",
                    password: m.password,
                    expiry: m.expiry,
                    onRenewExpiry: { store.renewFamilyMember(groupID: group.id, memberIndex: idx, months: 1) },
                    singleApp: group.resolvedSubscribedApp,
                    isSubscriberRow: group.isMemberSubscriber(at: idx),
                    totpSecret: "",
                    tint: .blue
                )
            }
        } else {
            emptySlotRow(at: idx)
        }
    }

    // MARK: - Compact Row (账号库关系树)

    private func compactRow(
        role: FamilyRoleKind,
        customLabel: String? = nil,
        email: String,
        emptyText: String,
        password: String,
        expiry: String?,
        onRenewExpiry: (() -> Void)? = nil,
        extraBadge: String? = nil,
        singleApp: SubscribedApp? = nil,
        isSubscriberRow: Bool = false,
        totpSecret: String,
        tint: Color
    ) -> some View {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmpty = trimmed.isEmpty
        let record = isEmpty ? nil : store.findRecord(byEmail: trimmed)
        // 家庭组里没存密码 / 2FA 时，回退到账号库中同邮箱的记录
        let pwd = password.isEmpty ? (record?.password ?? "") : password
        let secret = totpSecret.isEmpty ? (record?.effectiveTOTPSecret ?? "") : totpSecret
        let hit = isHit(trimmed)
        let label = customLabel ?? role.rawValue

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                FamilyRoleBadge(role: role, customLabel: customLabel)

                Button {
                    if !isEmpty { store.copy(trimmed, label: label) }
                } label: {
                    Text(isEmpty ? emptyText : trimmed)
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .foregroundStyle(isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let expiry, let onRenewExpiry {
                    RenewableExpiryBadge(raw: expiry, onRenew: onRenewExpiry)
                } else if let expiry, !expiry.isEmpty {
                    ExpiryBadgeView(raw: expiry)
                }

                if let extraBadge, !extraBadge.isEmpty {
                    Text(extraBadge)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.teal)
                }

                if role == .appleID, let app = singleApp {
                    SubscribedAppIconView(app: app, size: 18, cornerRadius: 4.5)
                }

                if (role == .master || role == .member) && isSubscriberRow {
                    FamilySubscriberIconView(app: singleApp, size: 18)
                }

                if !pwd.isEmpty {
                    Button {
                        store.copy(pwd, label: "\(label)密码")
                    } label: {
                        Image(systemName: "key.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制密码")
                }

                if record != nil {
                    Button {
                        onOpenAccount(trimmed)
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看账号详情")
                }
            }

            if role != .appleID && !isEmpty {
                GoogleEmailQuickRow(email: trimmed)
            }

            if !secret.isEmpty {
                liveTOTPStrip(secret: secret)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(hit ? Color.accentColor.opacity(0.14) : tint.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(hit ? Color.accentColor : tint.opacity(0.2), lineWidth: hit ? 1.2 : 0.6)
        )
    }

    // MARK: - Full Nodes (家庭组 Tab)

    private var fullCardNode: some View {
        let cardText = group.cardNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let renew = group.effectiveRenewalDate
        let renewInfo = ExpiryDateHelper.parse(renew)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    Image(systemName: "creditcard.fill")
                        .imageScale(.small)
                    Text("卡订阅")
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2.5)
                .background(Color.purple.opacity(0.14))
                .foregroundStyle(Color.purple)
                .clipShape(Capsule())

                if !renew.isEmpty {
                    Text("续 \(renewInfo.formatted)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.12))
                        .foregroundStyle(Color.purple)
                        .clipShape(Capsule())
                }

                Spacer(minLength: 4)

                pillButton("复制卡号", tint: .purple) {
                    store.copy(cardText, label: "订阅卡号")
                }
            }

            Button {
                if !cardText.isEmpty {
                    store.copy(cardText, label: "订阅卡号")
                }
            } label: {
                HStack(spacing: 6) {
                    Text(cardText.isEmpty ? "未填写订阅卡号" : cardText)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(cardText.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .modifier(TreeNodeCardStyle(tint: .purple, isHit: isHit(cardText)))
    }

    private var fullAppleNode: some View {
        let apple = group.appleID
        let flag = RegionHelper.flag(for: apple.region)
        let hasRecord = store.findRecord(byEmail: apple.email) != nil
        let renew = group.effectiveRenewalDate

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                FamilyRoleBadge(role: .appleID)
                if !apple.region.isEmpty {
                    Text("\(flag) \(apple.region)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !renew.isEmpty {
                    Text("续 \(ExpiryDateHelper.parse(renew).formatted)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.14))
                        .foregroundStyle(Color.green)
                        .clipShape(Capsule())
                }
                Spacer(minLength: 4)
                pillButton("密码") {
                    store.copy(apple.password, label: "Apple ID 密码")
                }
                pillButton("密保", tint: .accentColor, action: onViewAppleDetail)
                Menu {
                    Button {
                        store.copy(apple.email, label: "Apple ID 账号")
                    } label: {
                        Label("复制 Apple ID", systemImage: "doc.on.doc")
                    }
                    Button {
                        store.startOrResetFamilyCooldown72h(groupID: group.id)
                    } label: {
                        Label(apple.cooldownEndAt == nil ? "开启 72h 限购计时" : "重置 72h 限购计时", systemImage: "timer")
                    }
                    Button(action: onEditAppleNote) {
                        Label(apple.notes.isEmpty ? "添加备注" : "编辑备注", systemImage: "note.text")
                    }
                    if hasRecord {
                        Button {
                            onOpenAccount(apple.email)
                        } label: {
                            Label("在账号库中查看", systemImage: "arrow.up.forward.app")
                        }
                    }
                } label: {
                    moreMenuLabel
                }
                .macInlineMenu()
            }

            Button {
                store.copy(apple.email, label: "Apple ID 账号")
            } label: {
                HStack(spacing: 6) {
                    Text(apple.email.isEmpty ? "未填写 Apple ID" : apple.email)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(apple.email.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(masked(apple.password))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !apple.notes.isEmpty {
                Button(action: onEditAppleNote) {
                    Text("备注：\(apple.notes)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            let resolvedApp = group.resolvedSubscribedApp
            if resolvedApp != nil || apple.balanceDisplay != nil {
                HStack(spacing: 6) {
                    if let bal = apple.balanceDisplay {
                        BalancePill(text: bal)
                    }
                    if let app = resolvedApp {
                        Menu {
                            ForEach(SubscribedApp.allCases) { candidate in
                                Button {
                                    store.setFamilySubscribedApp(groupID: group.id, app: candidate)
                                } label: {
                                    Label(
                                        candidate == app ? "✓ \(candidate.rawValue)" : candidate.rawValue,
                                        systemImage: candidate == app ? "checkmark" : candidate.symbolName
                                    )
                                }
                            }
                            Divider()
                            Button {
                                linkingApp = app
                            } label: {
                                Label("查看 / 修改关联邮箱", systemImage: "link")
                            }
                        } label: {
                            HStack(spacing: 5) {
                                SubscribedAppIconView(app: app, size: 20, cornerRadius: 5)
                                Text(app.rawValue)
                                    .font(.caption.weight(.semibold))
                                if !group.resolvedSubscriberEmail.isEmpty {
                                    Text("· \(group.resolvedSubscriberEmail)")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(app.brandColor.opacity(0.11))
                            .foregroundStyle(app.brandColor)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .macInlineMenu()
                    }
                }
            }

            AppleCooldown72hBar(
                endAt: apple.cooldownEndAt,
                hideWhenIdle: true,
                onStartOrReset: { store.startOrResetFamilyCooldown72h(groupID: group.id) },
                onClear: { store.clearFamilyCooldown72h(groupID: group.id) },
                onAdjust: { h in store.adjustFamilyCooldown72h(groupID: group.id, byHours: h) }
            )
        }
        .modifier(TreeNodeCardStyle(tint: .green, isHit: isHit(apple.email, note: apple.notes)))
    }

    private var fullMasterNode: some View {
        let master = group.masterAccount
        let expiry = ExpiryDateHelper.parse(master.expiry)
        let isUrgent = expiry.status == .expired || expiry.status == .soon
        let hasRecord = store.findRecord(byEmail: master.email) != nil

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                FamilyRoleBadge(role: .master)
                if group.isMasterSubscriber {
                    FamilySubscriberIconView(app: group.resolvedSubscribedApp, size: 19)
                }
                RenewableExpiryBadge(raw: master.expiry) {
                    store.renewFamilyMaster(groupID: group.id, months: 1)
                }
                Spacer(minLength: 4)
                if isUrgent {
                    pillButton("+1月", tint: .orange) {
                        store.renewFamilyMaster(groupID: group.id, months: 1)
                    }
                }
                pillButton("密码") {
                    store.copy(master.password, label: "会员主号密码")
                }
                Menu {
                    Button {
                        store.copy(master.email, label: "会员主号邮箱")
                    } label: {
                        Label("复制主号邮箱", systemImage: "doc.on.doc")
                    }
                    Button {
                        store.copy(ClipboardHelper.formatMasterCopyText(for: master), label: "主号统一格式")
                    } label: {
                        Label("复制统一排版格式", systemImage: "list.bullet.rectangle")
                    }
                    Button {
                        store.renewFamilyMaster(groupID: group.id, months: 1)
                    } label: {
                        Label("主号续期 +1 月", systemImage: "calendar.badge.plus")
                    }
                    if !group.isMasterSubscriber && !master.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            store.setFamilySubscriber(groupID: group.id, email: master.email)
                        } label: {
                            Label("设为订阅会员号", systemImage: "crown")
                        }
                    }
                    Button(action: onEditMasterNote) {
                        Label(master.notes.isEmpty ? "添加备注" : "编辑备注", systemImage: "note.text")
                    }
                    if hasRecord {
                        Button {
                            onOpenAccount(master.email)
                        } label: {
                            Label("在账号库中查看", systemImage: "arrow.up.forward.app")
                        }
                    }
                } label: {
                    moreMenuLabel
                }
                .macInlineMenu()
            }

            Button {
                store.copy(master.email, label: "会员主号邮箱")
            } label: {
                HStack(spacing: 6) {
                    Text(master.email.isEmpty ? "未填写会员主号" : master.email)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(master.email.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(masked(master.password))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !master.notes.isEmpty {
                Button(action: onEditMasterNote) {
                    Text("备注：\(master.notes)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            GoogleEmailQuickRow(email: master.email)

            if !master.totpSecret.isEmpty {
                liveTOTPStrip(secret: master.totpSecret, title: "主号 2FA")
            }
        }
        .modifier(TreeNodeCardStyle(tint: .orange, isHit: isHit(master.email, note: master.notes)))
    }

    private func fullMemberRow(at idx: Int) -> some View {
        let member = group.members[idx]
        let expInfo = ExpiryDateHelper.parse(member.expiry)
        let isUrgent = expInfo.status == .expired || expInfo.status == .soon
        let hit = isHit(member.email, note: member.note)
        let hasRecord = store.findRecord(byEmail: member.email) != nil

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    store.copy(member.email, label: "子账号 #\(idx + 1)")
                } label: {
                    HStack(spacing: 6) {
                        Text("\(idx + 1)")
                            .font(.caption2.monospaced().weight(.bold))
                            .frame(width: 20, height: 20)
                            .background(Color.blue.opacity(0.14))
                            .foregroundStyle(Color.blue)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Text(member.email)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if group.isMemberSubscriber(at: idx) {
                    FamilySubscriberIconView(app: group.resolvedSubscribedApp, size: 19)
                }

                RenewableExpiryBadge(raw: member.expiry) {
                    store.renewFamilyMember(groupID: group.id, memberIndex: idx, months: 1)
                }

                Menu {
                    Button {
                        store.copy(member.email, label: "子账号 #\(idx + 1)")
                    } label: {
                        Label("复制邮箱", systemImage: "doc.on.doc")
                    }
                    if !member.password.isEmpty {
                        Button {
                            store.copy(member.password, label: "子账号 #\(idx + 1) 密码")
                        } label: {
                            Label("复制密码", systemImage: "key")
                        }
                    }
                    Button {
                        store.renewFamilyMember(groupID: group.id, memberIndex: idx, months: 1)
                    } label: {
                        Label("续期 +1 月", systemImage: "calendar.badge.plus")
                    }
                    if !group.isMemberSubscriber(at: idx) {
                        Button {
                            store.setFamilySubscriber(groupID: group.id, email: member.email)
                        } label: {
                            Label("设为订阅会员号", systemImage: "crown")
                        }
                    }
                    Button {
                        onEditMemberNote(idx)
                    } label: {
                        Label(member.note.isEmpty ? "添加备注" : "编辑备注", systemImage: "note.text")
                    }
                    if hasRecord {
                        Button {
                            onOpenAccount(member.email)
                        } label: {
                            Label("在账号库中查看", systemImage: "arrow.up.forward.app")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        pendingRemovalIndex = idx
                    } label: {
                        Label("移出车位…", systemImage: "trash")
                    }
                } label: {
                    moreMenuLabel
                }
                .macInlineMenu()
            }

            if !member.note.isEmpty || isUrgent {
                HStack(spacing: 8) {
                    if !member.note.isEmpty {
                        Button {
                            onEditMemberNote(idx)
                        } label: {
                            Text("备注：\(member.note)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    if isUrgent {
                        Button("+1月续期") {
                            store.renewFamilyMember(groupID: group.id, memberIndex: idx, months: 1)
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14))
                        .foregroundStyle(Color.orange)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 26)
            }

            GoogleEmailQuickRow(email: member.email)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(hit ? Color.accentColor.opacity(0.14) : Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(hit ? Color.accentColor : Color(.separator).opacity(0.32), lineWidth: hit ? 1.3 : 0.6)
        )
    }

    @ViewBuilder
    private func emptySlotRow(at idx: Int) -> some View {
        if style == .full {
            Button(action: onTapEmptySlot) {
                HStack(spacing: 6) {
                    Text("\(idx + 1)")
                        .font(.caption2.monospaced().weight(.medium))
                        .frame(width: 20, height: 20)
                        .background(Color(.tertiarySystemFill))
                        .foregroundStyle(.tertiary)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text("空闲车位")
                    Spacer()
                    Label("上车", systemImage: "plus")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Color(.separator).opacity(0.65))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            HStack {
                Text("车位 #\(idx + 1) · 空闲")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                    .foregroundStyle(Color(.separator).opacity(0.5))
            )
        }
    }

    // MARK: - Shared Pieces

    private func liveTOTPStrip(secret: String, title: String = "2FA") -> some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
            if let totp = TOTPGenerator.generate(secret: secret, at: ctx.date) {
                Button {
                    store.copyLiveTOTP(secret: secret)
                } label: {
                    HStack {
                        Text(title)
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

    private var moreMenuLabel: some View {
        Image(systemName: "ellipsis")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("更多操作")
    }

    private func pillButton(_ title: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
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

/// Apple ID / 主号节点卡片的统一外观
private struct TreeNodeCardStyle: ViewModifier {
    let tint: Color
    let isHit: Bool

    func body(content: Content) -> some View {
        content
            .padding(10)
            .background(isHit ? Color.accentColor.opacity(0.12) : tint.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(isHit ? Color.accentColor : tint.opacity(0.26), lineWidth: isHit ? 1.3 : 0.7)
            )
    }
}

// MARK: - Xcode Preview（用真实渲染核对连线与间距）

private let previewDemoGroup = FamilyGroup(
    name: "5x长期续费1221（演示）",
    planType: .fiveX,
    renewalDate: "1221",
    maxMembers: 5,
    appleID: FamilyAppleID(email: "demo.tr.apple@example.com", password: "DemoApple#2026", region: "土耳其"),
    masterAccount: FamilyMasterAccount(
        email: "demo.master@example.com",
        password: "MasterPass#88",
        totpSecret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP",
        expiry: "1213"
    ),
    members: [
        FamilyMember(email: "demo.member1@example.com", expiry: "1207", note: "客户A·已续费"),
        FamilyMember(email: "demo.member2@example.com", expiry: "1225"),
        FamilyMember(email: "demo.member3@example.com", expiry: "20270313")
    ]
)

#Preview("家庭组三级树 · full / compact") {
    ScrollView {
        VStack(alignment: .leading, spacing: 24) {
            FamilyTreeView(group: previewDemoGroup, style: .full)
            FamilyTreeView(group: previewDemoGroup, style: .compact)
        }
        .padding()
    }
    .background(Color(.systemGroupedBackground))
    .environmentObject(VaultStore())
}
