import SwiftUI
import UIKit

struct FamilyAppleDetailSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let group: FamilyGroup
    let onEditGroup: () -> Void

    @State private var showingAppleNoteEditor = false
    @State private var linkingApp: SubscribedApp?

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return store.hideSecrets ? "••••••••" : s
    }

    var body: some View {
        let currentGroup = store.familyGroups.first(where: { $0.id == group.id }) ?? group
        let apple = currentGroup.appleID
        let flag = RegionHelper.flag(for: apple.region)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    rowCard(title: "订阅 Apple ID", display: apple.email, copyVal: apple.email, copyLabel: "Apple ID 账号")
                    rowCard(title: "登录密码", display: masked(apple.password), copyVal: apple.password, copyLabel: "Apple ID 密码")

                    AppleCooldown72hBar(
                        endAt: apple.cooldownEndAt,
                        onStartOrReset: { store.startOrResetFamilyCooldown72h(groupID: currentGroup.id) },
                        onClear: { store.clearFamilyCooldown72h(groupID: currentGroup.id) },
                        onAdjust: { h in store.adjustFamilyCooldown72h(groupID: currentGroup.id, byHours: h) }
                    )

                    // 订阅的 App 与剩余金额
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("订阅的 App（点击可关联邮箱）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let bal = apple.balanceDisplay {
                                BalancePill(text: bal)
                            }
                        }
                        if apple.subscribedApps.isEmpty {
                            Text("未设置，点下方「编辑整组」添加")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            SubscribedAppChipsView(
                                apps: apple.subscribedApps,
                                appEmails: apple.subscribedAppEmails,
                                onTapApp: { app in
                                    linkingApp = app
                                }
                            )
                        }
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    // Apple ID Note Card
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Apple ID 备注")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(apple.notes.isEmpty ? "暂无备注，点右侧可快速添加" : apple.notes)
                                .font(.subheadline)
                                .foregroundStyle(apple.notes.isEmpty ? .tertiary : .primary)
                        }
                        Spacer()
                        Button(apple.notes.isEmpty ? "添加" : "修改") {
                            showingAppleNoteEditor = true
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    if !apple.securityQuestions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("密保问题（点击单行复制）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(apple.securityQuestions) { q in
                                rowCard(title: q.label, display: masked(q.answer), copyVal: q.answer, copyLabel: "密保(\(q.label))")
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        rowCard(title: "出生日期", display: apple.birthday, copyVal: apple.birthday, copyLabel: "出生日期")
                        rowCard(title: "国家 / 地区", display: "\(flag) \(apple.region)", copyVal: apple.region, copyLabel: "国家/地区")
                    }

                    HStack(spacing: 10) {
                        Button {
                            store.copy(apple.oneLineFormatted, label: "完整 Apple ID")
                        } label: {
                            Text("复制完整 Apple ID")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        Button("编辑整组", action: onEditGroup)
                            .buttonStyle(.bordered)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("\(flag) Apple ID 密保")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showingAppleNoteEditor) {
                QuickNoteEditSheet(
                    title: "编辑订阅 Apple ID 备注",
                    subtitle: apple.email,
                    initialNote: apple.notes
                ) { newNote in
                    store.updateFamilyAppleNote(groupID: currentGroup.id, note: newNote)
                }
            }
            .sheet(item: $linkingApp) { app in
                AppEmailLinkSheet(
                    appleIDEmail: apple.email,
                    app: app,
                    currentLinkedEmail: apple.subscribedAppEmails[app.rawValue],
                    onSelectEmail: { email in
                        store.linkFamilySubscribedApp(groupID: currentGroup.id, app: app, toEmail: email)
                    },
                    onJumpToEmail: { targetEmail in
                        store.copy(targetEmail, label: "已关联邮箱")
                    }
                )
            }
        }
    }

    private func rowCard(title: String, display: String, copyVal: String, copyLabel: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(display.isEmpty ? "—" : display)
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
            }
            Spacer()
            Button("复制") {
                store.copy(copyVal, label: copyLabel)
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct EditableMemberSlot: Identifiable {
    let id: UUID
    var email: String
    var expiry: String
    var password: String
    var note: String

    init(id: UUID = UUID(), email: String = "", expiry: String = "", password: String = "", note: String = "") {
        self.id = id
        self.email = email
        self.expiry = expiry
        self.password = password
        self.note = note
    }
}

private enum FamilyPickerTarget: Identifiable {
    case appleID
    case masterEmail
    case subAccountsMulti
    case singleSlot(Int)

    var id: String {
        switch self {
        case .appleID: return "appleID"
        case .masterEmail: return "masterEmail"
        case .subAccountsMulti: return "subAccountsMulti"
        case .singleSlot(let idx): return "slot_\(idx)"
        }
    }

    var role: AccountPickerRole {
        switch self {
        case .appleID: return .appleID
        case .masterEmail: return .masterEmail
        case .subAccountsMulti: return .subAccounts(multiSelect: true)
        case .singleSlot: return .subAccounts(multiSelect: false)
        }
    }
}

struct FamilyEditSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let existing: FamilyGroup?

    @State private var planType: FamilyPlanType
    @State private var groupName: String
    @State private var groupNotes: String
    @State private var subscriptionSource: FamilySubscriptionSource
    @State private var cardNumber: String
    @State private var renewalDate: String
    @State private var subscriberEmail: String
    @State private var groupSubscribedApp: SubscribedApp?

    @State private var appleEmail: String
    @State private var applePassword: String
    @State private var appleBirthday: String
    @State private var appleRegion: String
    @State private var appleNotes: String
    @State private var appleSecurityQuestions: [SecurityQuestion]
    @State private var appleCooldownEndAt: Date?
    @State private var appleSubscribedApps: [SubscribedApp]
    @State private var appleBalanceAmount: String
    @State private var appleBalanceCurrency: String
    @State private var appleSubscribedAppEmails: [String: String]

    @State private var masterEmail: String
    @State private var masterPassword: String
    @State private var masterExpiry: String
    @State private var masterTOTP: String
    @State private var masterRecoveryEmail: String
    @State private var masterNotes: String

    @State private var memberSlots: [EditableMemberSlot]
    @State private var activePicker: FamilyPickerTarget?

    init(existing: FamilyGroup?, prefillAppleRecord: AccountRecord? = nil, prefillMasterRecord: AccountRecord? = nil) {
        self.existing = existing
        var grp = existing ?? FamilyGroup(name: "")

        if existing == nil {
            if let a = prefillAppleRecord {
                grp.appleID = FamilyAppleID(
                    email: a.email,
                    password: a.password,
                    securityQuestions: a.securityQuestions,
                    birthday: a.birthday,
                    region: a.region,
                    cooldownEndAt: a.cooldownEndAt,
                    notes: a.notes,
                    subscribedApps: a.subscribedApps,
                    balanceAmount: a.balanceAmount,
                    balanceCurrency: a.balanceCurrency,
                    subscribedAppEmails: a.subscribedAppEmails
                )
                grp.renewalDate = a.appleRenewalDate
            }
            if let m = prefillMasterRecord {
                grp.masterAccount = FamilyMasterAccount(
                    email: m.email,
                    password: m.password,
                    totpSecret: m.effectiveTOTPSecret,
                    recoveryEmail: m.effectiveRecoveryEmail,
                    expiry: "",
                    notes: m.notes
                )
            }
        }

        _planType = State(initialValue: grp.planType)
        _groupName = State(initialValue: grp.name)
        _groupNotes = State(initialValue: grp.notes)
        _subscriptionSource = State(initialValue: grp.subscriptionSource)
        _cardNumber = State(initialValue: grp.cardNumber)
        _renewalDate = State(initialValue: grp.renewalDate)
        let initialSubscriber: String = {
            switch grp.resolvedSubscriberTarget {
            case .master: return grp.masterAccount.email
            case .member(let idx) where grp.members.indices.contains(idx): return grp.members[idx].email
            default: return grp.subscriberEmail
            }
        }()
        _subscriberEmail = State(initialValue: initialSubscriber)
        _groupSubscribedApp = State(initialValue: grp.resolvedSubscribedApp)

        _appleEmail = State(initialValue: grp.appleID.email)
        _applePassword = State(initialValue: grp.appleID.password)
        _appleBirthday = State(initialValue: grp.appleID.birthday)
        _appleRegion = State(initialValue: grp.appleID.region.isEmpty ? "土耳其" : grp.appleID.region)
        _appleNotes = State(initialValue: grp.appleID.notes)
        _appleSecurityQuestions = State(initialValue: grp.appleID.securityQuestions)
        _appleCooldownEndAt = State(initialValue: grp.appleID.cooldownEndAt)
        _appleSubscribedApps = State(initialValue: grp.appleID.subscribedApps)
        _appleBalanceAmount = State(initialValue: grp.appleID.balanceAmount)
        _appleBalanceCurrency = State(initialValue: grp.appleID.balanceCurrency)
        _appleSubscribedAppEmails = State(initialValue: grp.appleID.subscribedAppEmails)

        _masterEmail = State(initialValue: grp.masterAccount.email)
        _masterPassword = State(initialValue: grp.masterAccount.password)
        _masterExpiry = State(initialValue: grp.masterAccount.expiry)
        _masterTOTP = State(initialValue: grp.masterAccount.totpSecret.isEmpty ? "" : TOTPGenerator.formatGrouped(grp.masterAccount.totpSecret))
        _masterRecoveryEmail = State(initialValue: grp.masterAccount.recoveryEmail)
        _masterNotes = State(initialValue: grp.masterAccount.notes)

        let slotCount = max(1, grp.effectiveMaxSlots)
        var slots: [EditableMemberSlot] = []
        for i in 0..<slotCount {
            if i < grp.members.count {
                let m = grp.members[i]
                slots.append(EditableMemberSlot(id: m.id, email: m.email, expiry: m.expiry, password: m.password, note: m.note))
            } else {
                slots.append(EditableMemberSlot())
            }
        }
        _memberSlots = State(initialValue: slots)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Top Quick Paste Bar (Whole Family Group)
                    Button {
                        pasteWholeFamilyGroupFromClipboard()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.on.clipboard.fill")
                                .font(.subheadline)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("一键粘贴整组导入")
                                    .font(.subheadline.weight(.semibold))
                                Text("自动识别剪贴板中的 Apple ID + 主号 + 多行子账号并填入下方")
                                    .font(.caption2)
                                    .opacity(0.85)
                            }
                            Spacer()
                            Image(systemName: "sparkles")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                    .buttonStyle(.plain)

                    // Plan Type + Group Name + Group Notes
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("套餐类型")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            FamilyPlanBadge(plan: planType)
                        }

                        Picker("套餐类型", selection: $planType) {
                            ForEach(FamilyPlanType.allCases) { p in
                                Text(p.displayName).tag(p)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            Picker("订阅方式", selection: $subscriptionSource) {
                                ForEach(FamilySubscriptionSource.allCases) { src in
                                    Text(src.rawValue).tag(src)
                                }
                            }
                            .pickerStyle(.segmented)

                            TextField("订阅续费(如1221)", text: $renewalDate)
                                .font(.system(.subheadline, design: .monospaced))
                                .frame(width: 128)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color(.systemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))
                        }

                        TextField("家庭组名称 / 续费日期（如 5x长期续费1221）", text: $groupName)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color(.systemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                        TextField("家庭组备注（可选，如车队说明、付款渠道、续费提醒...）", text: $groupNotes, axis: .vertical)
                            .font(.subheadline)
                            .lineLimit(2...4)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color(.systemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Layer 1: Subscription Source (Apple ID or Card)
                    if subscriptionSource == .card {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Text("① 卡订阅信息")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.purple)
                                Spacer()
                            }

                            CopyableTextFieldRow(placeholder: "卡号（如 Visa •••• 8842 或完整卡号）", text: $cardNumber, copyLabel: "订阅卡号") { v, l in
                                store.copy(v, label: l)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("订阅 App 图标（单选，显示在订阅邮箱行）")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                SingleSubscribedAppPicker(selection: $groupSubscribedApp)
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color.purple).frame(width: 3.5)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Text("① 订阅 Apple ID")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                                Spacer()
                                sectionQuickButton("粘贴导入", icon: "doc.on.clipboard", tint: .green) {
                                    pasteAppleIDFromClipboard()
                                }
                                sectionQuickButton("账号库选", icon: "tray.and.arrow.down", tint: .accentColor) {
                                    activePicker = .appleID
                                }
                            }

                            CopyableTextFieldRow(placeholder: "Apple ID 邮箱", text: $appleEmail, copyLabel: "Apple ID 账号") { v, l in
                                store.copy(v, label: l)
                            }

                            CopyableTextFieldRow(placeholder: "Apple ID 密码", text: $applePassword, copyLabel: "Apple ID 密码") { v, l in
                                store.copy(v, label: l)
                            }

                            HStack(spacing: 8) {
                                TextField("生日 (如 1974/6/2)", text: $appleBirthday)
                                    .font(.system(.subheadline, design: .monospaced))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(Color(.systemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                                TextField("国家/地区 (如 土耳其)", text: $appleRegion)
                                    .font(.subheadline)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(Color(.systemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))
                            }

                            TextField("Apple ID 备注（可选）", text: $appleNotes)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color(.systemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                            VStack(alignment: .leading, spacing: 6) {
                                Text("本家庭组订阅 App（单选，家庭组仅显示 1 个）")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                SingleSubscribedAppPicker(selection: $groupSubscribedApp)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("剩余金额（币种留空按地区显示）")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                BalanceEditorRow(amount: $appleBalanceAmount, currency: $appleBalanceCurrency, region: appleRegion)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(Color(.systemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))
                            }

                            if !appleSecurityQuestions.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.shield.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                    Text("已关联 \(appleSecurityQuestions.count) 条密保问答（保存时自动保留）")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color.green).frame(width: 3.5)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    // Layer 2: Master Subscription Email (with One-Tap Paste & Pick from Vault)
                    VStack(alignment: .leading, spacing: 10) {
                        let masterTrim = masterEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        let isMasterSub = !masterTrim.isEmpty && subscriberEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == masterTrim.lowercased()
                        HStack(spacing: 6) {
                            Text("② 会员主账号（母号）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Spacer()
                            Button {
                                if !masterTrim.isEmpty {
                                    subscriberEmail = masterTrim
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "crown.fill")
                                        .font(.caption2)
                                    Text(isMasterSub ? "订阅号" : "设为订阅")
                                        .font(.caption2.weight(.semibold))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(isMasterSub ? Color.yellow.opacity(0.26) : Color(.tertiarySystemFill))
                                .foregroundStyle(isMasterSub ? Color(red: 0.80, green: 0.48, blue: 0.0) : .secondary)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(masterTrim.isEmpty)

                            sectionQuickButton("粘贴导入", icon: "doc.on.clipboard", tint: .orange) {
                                pasteMasterFromClipboard()
                            }
                            sectionQuickButton("账号库选", icon: "tray.and.arrow.down", tint: .accentColor) {
                                activePicker = .masterEmail
                            }
                        }

                        CopyableTextFieldRow(placeholder: "会员主号邮箱", text: $masterEmail, copyLabel: "会员主号邮箱") { v, l in
                            store.copy(v, label: l)
                        }

                        CopyableTextFieldRow(placeholder: "会员主号密码", text: $masterPassword, copyLabel: "会员主号密码") { v, l in
                            store.copy(v, label: l)
                        }

                        HStack(spacing: 8) {
                            TextField("到期(如1213)", text: $masterExpiry)
                                .font(.system(.subheadline, design: .monospaced))
                                .frame(width: 110)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color(.systemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                            TextField("主号 2FA 密钥（可选）", text: $masterTOTP)
                                .font(.system(.subheadline, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color(.systemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))
                        }

                        TextField("主账号备注（可选）", text: $masterNotes)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color(.systemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.orange).frame(width: 3.5)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Layer 3: Sub-account Slots (default 5, resizable, paste multi-line, pick from vault, note per slot)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("③ 子账号（\(memberSlots.count) 车位）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            sectionQuickButton("粘贴导入", icon: "doc.on.clipboard", tint: .primary) {
                                pasteSubAccountsFromClipboard()
                            }
                            sectionQuickButton("账号库选", icon: "tray.and.arrow.down", tint: .accentColor) {
                                activePicker = .subAccountsMulti
                            }
                        }

                        ForEach(memberSlots.indices, id: \.self) { idx in
                            VStack(spacing: 6) {
                                HStack(spacing: 6) {
                                    Text("#\(idx + 1)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24)

                                    TextField("子账号邮箱", text: $memberSlots[idx].email)
                                        .font(.system(.caption, design: .monospaced))
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 8)
                                        .background(Color(.systemBackground))
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                                    TextField("1207", text: $memberSlots[idx].expiry)
                                        .font(.system(.caption, design: .monospaced))
                                        .multilineTextAlignment(.center)
                                        .frame(width: 72)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 8)
                                        .background(Color(.systemBackground))
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                                    Button {
                                        let em = memberSlots[idx].email.trimmingCharacters(in: .whitespacesAndNewlines)
                                        if !em.isEmpty { subscriberEmail = em }
                                    } label: {
                                        let em = memberSlots[idx].email.trimmingCharacters(in: .whitespacesAndNewlines)
                                        let isSub = !em.isEmpty && subscriberEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == em.lowercased()
                                        Image(systemName: "crown.fill")
                                            .font(.caption2)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 8)
                                            .background(isSub ? Color.yellow.opacity(0.26) : Color(.tertiarySystemFill))
                                            .foregroundStyle(isSub ? Color(red: 0.80, green: 0.48, blue: 0.0) : .secondary)
                                            .clipShape(RoundedRectangle(cornerRadius: 9))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(memberSlots[idx].email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    .accessibilityLabel("设为订阅会员号")

                                    Button {
                                        activePicker = .singleSlot(idx)
                                    } label: {
                                        Image(systemName: "person.crop.circle.badge.plus")
                                            .font(.caption)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 8)
                                            .background(Color.accentColor.opacity(0.12))
                                            .foregroundStyle(Color.accentColor)
                                            .clipShape(RoundedRectangle(cornerRadius: 9))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("从账号库选择子账号")

                                    Button("清") {
                                        memberSlots[idx].email = ""
                                        memberSlots[idx].expiry = ""
                                        memberSlots[idx].password = ""
                                        memberSlots[idx].note = ""
                                        store.showToast("已清空车位 #\(idx + 1)，保存后生效")
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 8)
                                    .background(Color.red.opacity(0.14))
                                    .foregroundStyle(.red)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                    .buttonStyle(.plain)
                                }

                                HStack(spacing: 6) {
                                    Color.clear.frame(width: 24, height: 1)
                                    TextField("车位 #\(idx + 1) 备注（可选，如客户昵称/微信/已收款）", text: $memberSlots[idx].note)
                                        .font(.caption2)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(Color(.systemBackground).opacity(0.85))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(.separator).opacity(0.35), lineWidth: 0.7))
                                }
                            }
                        }

                        // Resize slots controls
                        HStack(spacing: 10) {
                            Button {
                                memberSlots.append(EditableMemberSlot())
                            } label: {
                                Label("增加 1 个车位", systemImage: "plus.circle")
                                    .font(.caption.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Color(.systemBackground))
                                    .foregroundStyle(Color.accentColor)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)

                            if memberSlots.count > 1,
                               let last = memberSlots.last,
                               last.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button {
                                    memberSlots.removeLast()
                                } label: {
                                    Label("减少末尾空位", systemImage: "minus.circle")
                                        .font(.caption.weight(.medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.systemBackground))
                                        .foregroundStyle(.secondary)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    if let ex = existing {
                        Button(role: .destructive) {
                            store.deleteFamilyGroup(id: ex.id)
                            dismiss()
                        } label: {
                            Text("删除整个家庭组")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(existing == nil ? "新建家庭组" : "编辑家庭组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        saveGroup()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(item: $activePicker) { target in
                AccountPickerSheet(role: target.role) { picked in
                    applyPickedAccounts(picked, for: target)
                }
            }
        }
    }

    private func sectionQuickButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.caption2)
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.12))
            .foregroundStyle(tint)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - One-Tap Clipboard Paste Handlers

    private func pasteWholeFamilyGroupFromClipboard() {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            store.showToast("剪贴板为空")
            return
        }

        let groups = SmartParser.parseFamilyGroups(from: clip)
        if let first = groups.first {
            if !first.name.isEmpty {
                groupName = first.name
                planType = first.planType
            }
            if !first.appleID.email.isEmpty {
                appleEmail = first.appleID.email
                if !first.appleID.password.isEmpty { applePassword = first.appleID.password }
                if !first.appleID.birthday.isEmpty { appleBirthday = first.appleID.birthday }
                if !first.appleID.region.isEmpty { appleRegion = first.appleID.region }
                if !first.appleID.securityQuestions.isEmpty { appleSecurityQuestions = first.appleID.securityQuestions }
                if !first.appleID.notes.isEmpty { appleNotes = first.appleID.notes }
            }
            if !first.masterAccount.email.isEmpty {
                masterEmail = first.masterAccount.email
                if !first.masterAccount.password.isEmpty { masterPassword = first.masterAccount.password }
                if !first.masterAccount.expiry.isEmpty { masterExpiry = first.masterAccount.expiry }
                if !first.masterAccount.totpSecret.isEmpty {
                    masterTOTP = TOTPGenerator.formatGrouped(first.masterAccount.totpSecret)
                }
                if !first.masterAccount.recoveryEmail.isEmpty { masterRecoveryEmail = first.masterAccount.recoveryEmail }
                if !first.masterAccount.notes.isEmpty { masterNotes = first.masterAccount.notes }
            }
            if !first.members.isEmpty {
                fillMemberSlots(with: first.members, replaceExisting: true)
            }
            store.showToast("已一键粘贴解析整组（含 \(first.members.count) 个子账号）")
        } else {
            store.showToast("未能识别剪贴板内容，请检查格式或点击各区块单独粘贴")
        }
    }

    private func pasteAppleIDFromClipboard() {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            store.showToast("剪贴板为空")
            return
        }
        guard let parsed = SmartParser.parseAppleIDInput(clip) else {
            store.showToast("未在剪贴板识别到 Apple ID 信息")
            return
        }
        let a = parsed.appleID
        if !a.email.isEmpty { appleEmail = a.email }
        if !a.password.isEmpty { applePassword = a.password }
        if !a.birthday.isEmpty { appleBirthday = a.birthday }
        if !a.region.isEmpty { appleRegion = a.region }
        if !a.securityQuestions.isEmpty { appleSecurityQuestions = a.securityQuestions }
        if !a.notes.isEmpty { appleNotes = a.notes }
        if !parsed.groupNameHint.isEmpty && groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            groupName = parsed.groupNameHint
            planType = FamilyPlanType.infer(from: parsed.groupNameHint)
        }
        let sqNote = a.securityQuestions.isEmpty ? "" : "（含 \(a.securityQuestions.count) 条密保）"
        store.showToast("已粘贴填入 Apple ID\(sqNote)")
    }

    private func pasteMasterFromClipboard() {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            store.showToast("剪贴板为空")
            return
        }
        guard let m = SmartParser.parseMasterInput(clip) else {
            store.showToast("未在剪贴板识别到主账号信息")
            return
        }
        if !m.email.isEmpty { masterEmail = m.email }
        if !m.password.isEmpty { masterPassword = m.password }
        if !m.expiry.isEmpty { masterExpiry = m.expiry }
        if !m.totpSecret.isEmpty { masterTOTP = TOTPGenerator.formatGrouped(m.totpSecret) }
        if !m.recoveryEmail.isEmpty { masterRecoveryEmail = m.recoveryEmail }
        if !m.notes.isEmpty { masterNotes = m.notes }
        store.showToast("已粘贴填入会员主账号")
    }

    private func pasteSubAccountsFromClipboard() {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            store.showToast("剪贴板为空")
            return
        }
        let parsed = SmartParser.parseSubAccountLines(from: clip)
        guard !parsed.isEmpty else {
            store.showToast("未在剪贴板识别到子账号邮箱")
            return
        }
        fillMemberSlots(with: parsed, replaceExisting: false)
        store.showToast("已粘贴填入 \(parsed.count) 个子账号")
    }

    private func applyPickedAccounts(_ picked: [AccountRecord], for target: FamilyPickerTarget) {
        guard !picked.isEmpty else { return }
        switch target {
        case .appleID:
            let a = picked[0]
            appleEmail = a.email
            applePassword = a.password
            appleBirthday = a.birthday
            if !a.region.isEmpty { appleRegion = a.region }
            appleSecurityQuestions = a.securityQuestions
            appleNotes = a.notes
            appleCooldownEndAt = a.cooldownEndAt
            appleSubscribedApps = a.subscribedApps
            appleBalanceAmount = a.balanceAmount
            appleBalanceCurrency = a.balanceCurrency
            appleSubscribedAppEmails = a.subscribedAppEmails
            if groupSubscribedApp == nil {
                groupSubscribedApp = a.subscribedApps.first
            }
            store.showToast("已填入 Apple ID：\(a.email)")

        case .masterEmail:
            let m = picked[0]
            masterEmail = m.email
            masterPassword = m.password
            masterTOTP = m.hasTOTP ? TOTPGenerator.formatGrouped(m.effectiveTOTPSecret) : ""
            masterRecoveryEmail = m.effectiveRecoveryEmail
            masterNotes = m.notes
            store.showToast("已填入主账号：\(m.email)")

        case .subAccountsMulti:
            let members = picked.map {
                FamilyMember(email: $0.email, expiry: "", password: $0.password, note: $0.notes)
            }
            fillMemberSlots(with: members, replaceExisting: false)
            store.showToast("已填入 \(members.count) 个子账号")

        case .singleSlot(let idx):
            guard memberSlots.indices.contains(idx) else { return }
            let m = picked[0]
            memberSlots[idx].email = m.email
            memberSlots[idx].password = m.password
            if memberSlots[idx].note.isEmpty {
                memberSlots[idx].note = m.notes
            }
            store.showToast("已填入车位 #\(idx + 1)")
        }
    }

    private func fillMemberSlots(with members: [FamilyMember], replaceExisting: Bool) {
        if replaceExisting {
            let count = max(max(5, memberSlots.count), members.count)
            var next: [EditableMemberSlot] = []
            for i in 0..<count {
                if i < members.count {
                    let m = members[i]
                    next.append(EditableMemberSlot(id: m.id, email: m.email, expiry: m.expiry, password: m.password, note: m.note))
                } else {
                    next.append(EditableMemberSlot())
                }
            }
            memberSlots = next
            return
        }

        for m in members {
            if let emptyIdx = memberSlots.firstIndex(where: { $0.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                memberSlots[emptyIdx].email = m.email
                if !m.expiry.isEmpty { memberSlots[emptyIdx].expiry = m.expiry }
                if !m.password.isEmpty { memberSlots[emptyIdx].password = m.password }
                if !m.note.isEmpty { memberSlots[emptyIdx].note = m.note }
            } else {
                memberSlots.append(EditableMemberSlot(id: m.id, email: m.email, expiry: m.expiry, password: m.password, note: m.note))
            }
        }
    }

    private func saveGroup() {
        let filledMembers: [FamilyMember] = memberSlots.compactMap { slot in
            let em = slot.email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !em.isEmpty else { return nil }
            return FamilyMember(
                id: slot.id,
                email: em,
                expiry: slot.expiry.trimmingCharacters(in: .whitespacesAndNewlines),
                password: slot.password,
                note: slot.note.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        let cleanName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRegion = appleRegion.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = cleanRegion.isEmpty ? "\(planType.displayName)家庭组" : "\(planType.displayName) \(cleanRegion)家庭组"
        let finalName = cleanName.isEmpty ? fallbackName : cleanName
        let cleanRenewal = renewalDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let ren = cleanRenewal.isEmpty ? (SmartParser.firstMatch(finalName, pattern: #"(\d{8}|\d{4})"#, group: 1) ?? "") : cleanRenewal

        let group = FamilyGroup(
            id: existing?.id ?? UUID(),
            name: finalName,
            planType: planType,
            renewalDate: ren,
            subscriptionSource: subscriptionSource,
            cardNumber: cardNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            subscriberEmail: subscriberEmail.trimmingCharacters(in: .whitespacesAndNewlines),
            subscribedApp: groupSubscribedApp,
            maxMembers: max(1, max(memberSlots.count, filledMembers.count)),
            appleID: FamilyAppleID(
                email: appleEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                password: applePassword.trimmingCharacters(in: .whitespacesAndNewlines),
                securityQuestions: appleSecurityQuestions,
                birthday: appleBirthday.trimmingCharacters(in: .whitespacesAndNewlines),
                region: cleanRegion,
                cooldownEndAt: appleCooldownEndAt,
                notes: appleNotes.trimmingCharacters(in: .whitespacesAndNewlines),
                subscribedApps: appleSubscribedApps,
                balanceAmount: RegionHelper.normalizeAmount(appleBalanceAmount),
                balanceCurrency: appleBalanceCurrency.trimmingCharacters(in: .whitespacesAndNewlines),
                subscribedAppEmails: SubscribedApp.sanitizeEmailMap(appleSubscribedAppEmails, allowedApps: appleSubscribedApps)
            ),
            masterAccount: FamilyMasterAccount(
                email: masterEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                password: masterPassword.trimmingCharacters(in: .whitespacesAndNewlines),
                totpSecret: TOTPGenerator.normalizeBase32(masterTOTP),
                recoveryEmail: masterRecoveryEmail,
                expiry: masterExpiry.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: masterNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            members: filledMembers,
            notes: groupNotes.trimmingCharacters(in: .whitespacesAndNewlines),
            pinned: existing?.pinned ?? false,
            updatedAt: Date()
        )

        store.saveFamilyGroup(group)
        dismiss()
    }
}
