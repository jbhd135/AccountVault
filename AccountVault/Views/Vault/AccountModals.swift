import SwiftUI
import UIKit

struct AccountDetailSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let recordID: UUID
    let onEdit: (AccountRecord) -> Void
    let onAssignToFamily: (AccountRecord) -> Void

    @State private var showingNoteEditor = false
    @State private var linkingApp: SubscribedApp?

    private var record: AccountRecord? {
        store.records.first { $0.id == recordID }
    }

    private func masked(_ s: String) -> String {
        guard !s.isEmpty else { return "—" }
        return store.hideSecrets ? "••••••••" : s
    }

    var body: some View {
        NavigationStack {
            if let r = record {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if r.type == .appleID {
                            let conflicts = store.appleIDConflicts(forEmail: r.email)
                            if !conflicts.isEmpty { AppleIDConflictCard(conflicts: conflicts) }
                        }

                        detailRow(title: "账号 / 邮箱", display: r.email, copyValue: r.email, copyLabel: "账号邮箱")
                        detailRow(title: "登录密码", display: masked(r.password), copyValue: r.password, copyLabel: "密码")

                        if r.type == .email && !r.effectiveRecoveryEmail.isEmpty {
                            detailRow(title: "辅助 / 恢复邮箱", display: r.effectiveRecoveryEmail, copyValue: r.effectiveRecoveryEmail, copyLabel: "辅助邮箱")
                        }

                        // Live 2FA Card (Email accounts only — Apple ID never has 2FA)
                        if r.type == .email && r.hasTOTP {
                            TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                                if let totp = TOTPGenerator.generate(secret: r.effectiveTOTPSecret, at: ctx.date) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("实时 2FA 动态验证码")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                                    Text(totp.formatted)
                                                        .font(.system(.title2, design: .monospaced).weight(.bold))
                                                        .foregroundStyle(totp.remaining <= 5 ? Color.red : Color.accentColor)
                                                        .monospacedDigit()
                                                    Text("\(totp.remaining)s")
                                                        .font(.caption.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                }
                                                Text(TOTPGenerator.formatGrouped(r.effectiveTOTPSecret))
                                                    .font(.system(.caption2, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            VStack(spacing: 6) {
                                                Button("复制6位码") {
                                                    store.copyLiveTOTP(secret: r.effectiveTOTPSecret)
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .controlSize(.small)

                                                Button("复制2fa链接") {
                                                    store.copy(TOTPGenerator.build2faLiveURL(r.effectiveTOTPSecret), label: "2fa.live链接")
                                                }
                                                .buttonStyle(.bordered)
                                                .controlSize(.small)
                                            }
                                        }
                                    }
                                    .padding(12)
                                    .background(Color(.secondarySystemGroupedBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                            }
                        }

                        // Apple ID 72h Purchase Limit Countdown
                        if r.type == .appleID {
                            AppleCooldown72hBar(
                                endAt: r.cooldownEndAt,
                                onStartOrReset: { store.startOrResetAccountCooldown72h(accountID: r.id) },
                                onClear: { store.clearAccountCooldown72h(accountID: r.id) },
                                onAdjust: { h in store.adjustAccountCooldown72h(accountID: r.id, byHours: h) }
                            )
                        }

                        // 谷歌邮箱 72h 养号
                        if r.isGoogleEmail {
                            NurtureSection(record: r, subscriptions: store.appSubscriptions(forEmail: r.email))
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        // Apple ID Security Questions
                        if r.type == .appleID && !r.securityQuestions.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Apple ID 密保问题（点击单行复制）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach(r.securityQuestions) { q in
                                    detailRow(title: q.label, display: masked(q.answer), copyValue: q.answer, copyLabel: "密保(\(q.label))")
                                }
                            }
                        }

                        if r.type == .appleID && (!r.birthday.isEmpty || !r.region.isEmpty) {
                            HStack(spacing: 10) {
                                if !r.birthday.isEmpty {
                                    detailRow(title: "出生日期", display: r.birthday, copyValue: r.birthday, copyLabel: "出生日期")
                                }
                                if !r.region.isEmpty {
                                    detailRow(
                                        title: "国家 / 地区",
                                        display: "\(RegionHelper.flag(for: r.region)) \(r.region)",
                                        copyValue: r.region,
                                        copyLabel: "地区"
                                    )
                                }
                            }
                        }

                        if r.type == .appleID {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Text("下次续费日期")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    RenewableExpiryBadge(raw: r.appleRenewalDate) {
                                        store.renewAppleAccount(id: r.id, months: 1)
                                    }
                                }

                                Divider()

                                HStack {
                                    Text("订阅的 App（点击可关联邮箱）")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if let bal = r.balanceDisplay {
                                        BalancePill(text: bal)
                                    }
                                }
                                if r.subscribedApps.isEmpty {
                                    Text("未设置，点右上角「编辑」添加")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                } else {
                                    SubscribedAppChipsView(
                                        apps: r.subscribedApps,
                                        appEmails: r.subscribedAppEmails,
                                        onTapApp: { app in
                                            linkingApp = app
                                        }
                                    )
                                }
                            }
                            .padding(12)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("销售与订阅")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    EmailSalePills(sale: r.saleStatus, method: r.subscriptionMethod, tier: r.membershipTier) {
                                        store.toggleSaleStatus(accountID: r.id)
                                    }
                                }

                                Divider()

                                HStack(spacing: 8) {
                                    Text("订阅到期时间")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    RenewableExpiryBadge(raw: r.subscriptionExpiry) {
                                        store.renewEmailAccount(id: r.id, months: 1)
                                    }
                                }

                                if r.isGoogleEmail {
                                    Divider()
                                    HStack(spacing: 8) {
                                        Text("订阅优惠资格")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        OfferEligibilityPill(offer: r.offerEligibility) { offer in
                                            store.setOfferEligibility(accountID: r.id, offer)
                                        }
                                    }
                                }

                                let subs = store.appSubscriptions(forEmail: r.email)
                                if !subs.isEmpty {
                                    Divider()
                                    Text("已订阅的 App（来自 Apple ID）")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    ForEach(subs) { sub in
                                        HStack(spacing: 8) {
                                            SubscribedAppIconView(app: sub.app, size: 24, cornerRadius: 6.5)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(sub.app.rawValue)
                                                    .font(.caption.weight(.semibold))
                                                Text(sub.appleIDEmail)
                                                    .font(.system(.caption2, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                            Spacer()
                                            Button("复制 ID") {
                                                store.copy(sub.appleIDEmail, label: "来源 Apple ID")
                                            }
                                            .font(.caption2.weight(.medium))
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                    }
                                }
                            }
                            .padding(12)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        // Always-visible Note card with quick edit & copy
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("备注")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(r.notes.isEmpty ? "暂无备注，点右侧可快速添加" : r.notes)
                                    .font(.subheadline)
                                    .foregroundStyle(r.notes.isEmpty ? .tertiary : .primary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                if !r.notes.isEmpty {
                                    Button("复制") {
                                        store.copy(r.notes, label: "备注")
                                    }
                                    .font(.caption.weight(.medium))
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Button(r.notes.isEmpty ? "添加" : "修改") {
                                    showingNoteEditor = true
                                }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Quick Family Assembly Action
                        Button {
                            onAssignToFamily(r)
                        } label: {
                            Label("快捷组建 / 加入家庭组", systemImage: "person.3.sequence.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Unified Copy Template Preview
                        VStack(alignment: .leading, spacing: 6) {
                            Text("统一复制模板预览")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(ClipboardHelper.formatStandardCopyText(for: r))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        HStack(spacing: 10) {
                            Button {
                                store.copy(ClipboardHelper.formatStandardCopyText(for: r), label: "统一排版文本")
                            } label: {
                                Text("复制原始排版文本")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                            Button(role: .destructive) {
                                store.deleteAccount(id: r.id)
                                dismiss()
                            } label: {
                                Text("删除")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 16)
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
                .navigationTitle(r.type == .appleID ? "\(RegionHelper.flag(for: r.region)) Apple ID" : RegionHelper.emailProvider(for: r.email))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑") { onEdit(r) }
                    }
                }
                .sheet(isPresented: $showingNoteEditor) {
                    QuickNoteEditSheet(
                        title: r.type == .appleID ? "Apple ID 备注" : "邮箱账号备注",
                        subtitle: r.email,
                        initialNote: r.notes
                    ) { newNote in
                        store.updateAccountNote(accountID: r.id, note: newNote)
                    }
                }
                .sheet(item: $linkingApp) { app in
                    AppEmailLinkSheet(
                        appleIDEmail: r.email,
                        app: app,
                        currentLinkedEmail: r.subscribedAppEmails[app.rawValue],
                        onSelectEmail: { email in
                            store.linkAccountSubscribedApp(accountID: r.id, app: app, toEmail: email)
                        },
                        onJumpToEmail: { targetEmail in
                            store.copy(targetEmail, label: "已关联邮箱")
                        }
                    )
                }
            } else {
                Text("记录已不存在")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func detailRow(title: String, display: String, copyValue: String, copyLabel: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(display.isEmpty ? "—" : display)
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
                    .foregroundStyle(.primary)
            }
            Spacer()
            Button("复制") {
                store.copy(copyValue, label: copyLabel)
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

struct AccountEditSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let existing: AccountRecord?

    @State private var type: AccountType
    @State private var status: AccountStatus
    @State private var email: String
    @State private var password: String
    @State private var recoveryEmail: String
    @State private var totpSecret: String
    @State private var birthday: String
    @State private var region: String
    @State private var qLabel1: String
    @State private var qAns1: String
    @State private var qLabel2: String
    @State private var qAns2: String
    @State private var qLabel3: String
    @State private var qAns3: String
    @State private var notes: String
    @State private var pinned: Bool
    @State private var subscribedApps: [SubscribedApp]
    @State private var balanceAmount: String
    @State private var balanceCurrency: String
    @State private var saleStatus: EmailSaleStatus
    @State private var subscriptionMethod: EmailSubscriptionMethod
    @State private var membershipTier: EmailMembershipTier
    @State private var subscriptionExpiry: String
    @State private var appleRenewalDate: String
    @State private var offerEligibility: EmailOfferEligibility

    init(existing: AccountRecord?) {
        self.existing = existing
        let rec = existing ?? AccountRecord(type: .email, email: "", password: "")
        _type = State(initialValue: rec.type)
        _status = State(initialValue: rec.status)
        _email = State(initialValue: rec.email)
        _password = State(initialValue: rec.password)
        _recoveryEmail = State(initialValue: rec.effectiveRecoveryEmail)
        _totpSecret = State(initialValue: rec.hasTOTP ? TOTPGenerator.formatGrouped(rec.effectiveTOTPSecret) : "")
        _birthday = State(initialValue: rec.birthday)
        _region = State(initialValue: rec.region)
        let q1 = rec.securityQuestions.indices.contains(0) ? rec.securityQuestions[0] : SecurityQuestion(label: "朋友", answer: "")
        let q2 = rec.securityQuestions.indices.contains(1) ? rec.securityQuestions[1] : SecurityQuestion(label: "工作", answer: "")
        let q3 = rec.securityQuestions.indices.contains(2) ? rec.securityQuestions[2] : SecurityQuestion(label: "父母", answer: "")
        _qLabel1 = State(initialValue: q1.label)
        _qAns1 = State(initialValue: q1.answer)
        _qLabel2 = State(initialValue: q2.label)
        _qAns2 = State(initialValue: q2.answer)
        _qLabel3 = State(initialValue: q3.label)
        _qAns3 = State(initialValue: q3.answer)
        _notes = State(initialValue: rec.notes)
        _pinned = State(initialValue: rec.pinned)
        _subscribedApps = State(initialValue: rec.subscribedApps)
        _balanceAmount = State(initialValue: rec.balanceAmount)
        _balanceCurrency = State(initialValue: rec.balanceCurrency)
        _saleStatus = State(initialValue: rec.saleStatus)
        _subscriptionMethod = State(initialValue: rec.subscriptionMethod)
        _membershipTier = State(initialValue: rec.membershipTier)
        _subscriptionExpiry = State(initialValue: rec.subscriptionExpiry)
        _appleRenewalDate = State(initialValue: rec.appleRenewalDate)
        _offerEligibility = State(initialValue: rec.offerEligibility)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        pasteAccountFromClipboard()
                    } label: {
                        Label("一键粘贴剪贴板自动识别填充", systemImage: "doc.on.clipboard.fill")
                            .fontWeight(.semibold)
                    }
                }

                Section("基本属性") {
                    Picker("账号类型", selection: $type) {
                        ForEach(AccountType.allCases) { t in
                            Text(t.displayName).tag(t)
                        }
                    }
                    Picker("状态", selection: $status) {
                        ForEach(AccountStatus.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                }

                Section("账号与密码") {
                    CopyableTextFieldRow(placeholder: "账号邮箱 *", text: $email, copyLabel: "账号邮箱") { v, l in
                        store.copy(v, label: l)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                    CopyableTextFieldRow(placeholder: "登录密码", text: $password, copyLabel: "密码") { v, l in
                        store.copy(v, label: l)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }

                if type == .email {
                    Section("邮箱安全信息（支持 2FA）") {
                        TextField("辅助 / 恢复邮箱（可选）", text: $recoveryEmail)
                            .font(.system(.subheadline, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("2FA 密钥（支持带空格或连续 Base32）", text: $totpSecret)
                            .font(.system(.subheadline, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    Section("销售与订阅") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("销售状态")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("销售状态", selection: $saleStatus) {
                                ForEach(EmailSaleStatus.allCases) { st in
                                    Text(st.rawValue).tag(st)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("订阅会员类型")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("订阅会员类型", selection: $membershipTier) {
                                ForEach(EmailMembershipTier.allCases) { tier in
                                    Text(tier.rawValue).tag(tier)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("订阅方式")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("订阅方式", selection: $subscriptionMethod) {
                                ForEach(EmailSubscriptionMethod.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("订阅到期时间")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            SubscriptionExpiryEditor(expiry: $subscriptionExpiry)
                        }

                        if RegionHelper.emailProvider(for: email) == "Gmail" {
                            Picker("订阅优惠资格", selection: $offerEligibility) {
                                ForEach(EmailOfferEligibility.allCases) { offer in
                                    Text(offer.rawValue).tag(offer)
                                }
                            }
                        }
                    }
                } else {
                    Section("Apple ID 地区与生日") {
                        TextField("出生日期（如 1974/6/2）", text: $birthday)
                            .font(.system(.subheadline, design: .monospaced))
                        TextField("国家 / 地区（如 土耳其）", text: $region)
                    }

                    Section {
                        SubscribedAppPicker(selection: $subscribedApps)
                            .padding(.vertical, 4)
                    } header: {
                        Text("订阅的 App（可多选）")
                    }

                    Section {
                        SubscriptionExpiryEditor(expiry: $appleRenewalDate, placeholder: "续费日期(如 2026/12/31 或 1231)")
                            .padding(.vertical, 4)
                    } header: {
                        Text("下次续费日期")
                    } footer: {
                        Text("到期前 \(store.settings.appleIDLeadDays) 天和当天会提醒续费。已编入家庭组的，会与该组的订阅续费日同步。")
                    }

                    Section {
                        BalanceEditorRow(amount: $balanceAmount, currency: $balanceCurrency, region: region)
                    } header: {
                        Text("剩余金额")
                    } footer: {
                        Text("币种留空时按地区自动显示（如土耳其 → ₺）")
                    }

                    Section("密保问答（可选）") {
                        qaRow(label: $qLabel1, answer: $qAns1)
                        qaRow(label: $qLabel2, answer: $qAns2)
                        qaRow(label: $qLabel3, answer: $qAns3)
                    }
                }

                Section("备注与置顶") {
                    TextField("备注（如用途、来源、客户信息等）", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                    Toggle("置顶显示", isOn: $pinned)
                }
            }
            .navigationTitle(existing == nil ? "新建账号" : "编辑账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        saveRecord()
                    }
                    .fontWeight(.semibold)
                    .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func pasteAccountFromClipboard() {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            store.showToast("剪贴板为空")
            return
        }
        guard let first = SmartParser.parseAccounts(from: clip).first?.record else {
            store.showToast("未在剪贴板识别到账号信息")
            return
        }
        type = first.type
        if !first.email.isEmpty { email = first.email }
        if !first.password.isEmpty { password = first.password }
        if !first.effectiveRecoveryEmail.isEmpty { recoveryEmail = first.effectiveRecoveryEmail }
        if first.hasTOTP { totpSecret = TOTPGenerator.formatGrouped(first.effectiveTOTPSecret) }
        if !first.birthday.isEmpty { birthday = first.birthday }
        if !first.region.isEmpty { region = first.region }
        if first.securityQuestions.indices.contains(0) {
            qLabel1 = first.securityQuestions[0].label
            qAns1 = first.securityQuestions[0].answer
        }
        if first.securityQuestions.indices.contains(1) {
            qLabel2 = first.securityQuestions[1].label
            qAns2 = first.securityQuestions[1].answer
        }
        if first.securityQuestions.indices.contains(2) {
            qLabel3 = first.securityQuestions[2].label
            qAns3 = first.securityQuestions[2].answer
        }
        if !first.notes.isEmpty { notes = first.notes }
        store.showToast("已一键粘贴识别为 \(first.type.displayName)")
    }

    private func qaRow(label: Binding<String>, answer: Binding<String>) -> some View {
        HStack(spacing: 8) {
            TextField("问题", text: label)
                .frame(width: 72)
            Divider()
            TextField("密保答案", text: answer)
                .font(.system(.subheadline, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private func saveRecord() {
        var sqs: [SecurityQuestion] = []
        for (lbl, ans) in [(qLabel1, qAns1), (qLabel2, qAns2), (qLabel3, qAns3)] {
            let trimmedAns = ans.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAns.isEmpty {
                sqs.append(SecurityQuestion(label: lbl.trimmingCharacters(in: .whitespacesAndNewlines), answer: trimmedAns))
            }
        }

        let record = AccountRecord(
            id: existing?.id ?? UUID(),
            type: type,
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password.trimmingCharacters(in: .whitespacesAndNewlines),
            recoveryEmail: type == .appleID ? "" : recoveryEmail.trimmingCharacters(in: .whitespacesAndNewlines),
            totpSecret: type == .appleID ? "" : TOTPGenerator.normalizeBase32(totpSecret),
            securityQuestions: type == .appleID ? sqs : [],
            birthday: type == .appleID ? birthday.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            region: type == .appleID ? region.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            cooldownEndAt: type == .appleID ? existing?.cooldownEndAt : nil,
            status: status,
            tags: existing?.tags ?? [],
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            pinned: pinned,
            updatedAt: Date(),
            subscribedApps: type == .appleID ? subscribedApps : [],
            balanceAmount: type == .appleID ? RegionHelper.normalizeAmount(balanceAmount) : "",
            balanceCurrency: type == .appleID ? balanceCurrency.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            saleStatus: type == .email ? saleStatus : .unsold,
            subscriptionMethod: type == .email ? subscriptionMethod : .unset,
            membershipTier: type == .email ? membershipTier : .none,
            subscriptionExpiry: type == .email ? subscriptionExpiry : "",
            subscribedAppEmails: type == .appleID ? (existing?.subscribedAppEmails ?? [:]) : [:],
            nurtureEndAt: existing?.nurtureEndAt,
            nurtureDevice: existing?.nurtureDevice,
            nurtureApps: existing?.nurtureApps ?? [],
            offerEligibility: offerEligibility,
            appleRenewalDate: type == .appleID ? appleRenewalDate : ""
        ).sanitized

        store.saveAccount(record)
        dismiss()
    }
}
