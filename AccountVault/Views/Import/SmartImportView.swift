import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ImportTabMode: String, CaseIterable, Identifiable {
    case standard = "普通邮箱 / Apple ID"
    case family = "家庭组整组 (7行)"

    var id: String { rawValue }
}

struct SmartImportView: View {
    @EnvironmentObject private var store: VaultStore
    @Binding var importMode: ImportTabMode
    let onImportedAccounts: () -> Void
    let onImportedFamilies: () -> Void
    var onClose: (() -> Void)? = nil

    @State private var rawAccountText = ""
    @State private var parsedAccounts: [ParsedAccountCandidate] = []
    @State private var defaultStatus: AccountStatus = .normal
    @State private var duplicateStrategy: DuplicateImportStrategy = .skip
    @State private var batchTag = ""
    @State private var defaultMembershipTier: EmailMembershipTier = .none
    @State private var defaultSubscriptionMethod: EmailSubscriptionMethod = .unset
    @State private var defaultSaleStatus: EmailSaleStatus = .unsold
    @State private var defaultSubscriptionExpiry = ""

    @State private var rawFamilyText = ""
    @State private var parsedFamilies: [FamilyGroup] = []

    @State private var showingFileImporter = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("导入模式", selection: $importMode) {
                        ForEach(ImportTabMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    if importMode == .standard {
                        standardImportSection
                    } else {
                        familyImportSection
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("智能导入与排版")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭", action: onClose)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("读 Excel", systemImage: "doc.badge.plus")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.xlsxSpreadsheet, .commaSeparatedText, .plainText, .tabSeparatedText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        store.importOneOffFile(url: first)
                    }
                case .failure(let error):
                    store.showToast("选择文件失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Standard Account Import

    private var standardImportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                        rawAccountText = rawAccountText.isEmpty ? clip : "\(rawAccountText)\n\(clip)"
                        reparseAccounts()
                        store.showToast("已读取剪贴板并自动排版")
                    } else {
                        store.showToast("剪贴板为空")
                    }
                } label: {
                    Label("一键粘贴剪贴板", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 11))

                Button {
                    showingFileImporter = true
                } label: {
                    Label("导入 Excel/CSV", systemImage: "tablecells")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }

            VStack(alignment: .leading, spacing: 6) {
                TextEditor(text: $rawAccountText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 110, maxHeight: 180)
                    .scrollContentBackground(.hidden)
                    .onChange(of: rawAccountText) { _, _ in
                        reparseAccounts()
                    }
                    .overlay(alignment: .topLeading) {
                        if rawAccountText.isEmpty {
                            Text("粘贴邮箱、密码、2FA、2fa.live 链接或 Apple ID（支持 : | ---- — 空格、带空格的 4×8 密钥及 Excel 单元格直接粘贴）...")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }

                Divider()

                HStack {
                    Button("清空") {
                        rawAccountText = ""
                        parsedAccounts = []
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Text("实时自动识别分隔符与字段")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))

            // Batch Options
            HStack(spacing: 8) {
                Menu {
                    ForEach(AccountStatus.allCases) { st in
                        Button(st.rawValue) {
                            defaultStatus = st
                            reparseAccounts()
                        }
                    }
                } label: {
                    optionChip(title: "状态", value: defaultStatus.rawValue)
                }
                .macInlineMenu()

                Menu {
                    ForEach(DuplicateImportStrategy.allCases) { s in
                        Button(s.rawValue) { duplicateStrategy = s }
                    }
                } label: {
                    optionChip(title: "重复", value: duplicateStrategy.rawValue)
                }
                .macInlineMenu()

                TextField("批量标签", text: $batchTag)
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .onChange(of: batchTag) { _, _ in reparseAccounts() }
            }

            // 批量邮箱订阅设置（会员类型 / 订阅方式 / 销售状态 / 到期时间）
            VStack(alignment: .leading, spacing: 8) {
                Text("邮箱批量默认（粘贴后自动应用，下方单条可微调）")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Menu {
                        ForEach(EmailMembershipTier.allCases) { tier in
                            Button(tier.rawValue) {
                                defaultMembershipTier = tier
                                for idx in parsedAccounts.indices where parsedAccounts[idx].record.type == .email {
                                    parsedAccounts[idx].record.membershipTier = tier
                                }
                            }
                        }
                    } label: {
                        optionChip(title: "会员", value: defaultMembershipTier.rawValue)
                    }
                    .macInlineMenu()

                    Menu {
                        ForEach(EmailSubscriptionMethod.allCases) { m in
                            Button(m.rawValue) {
                                defaultSubscriptionMethod = m
                                for idx in parsedAccounts.indices where parsedAccounts[idx].record.type == .email {
                                    parsedAccounts[idx].record.subscriptionMethod = m
                                }
                            }
                        }
                    } label: {
                        optionChip(title: "订阅", value: defaultSubscriptionMethod.rawValue)
                    }
                    .macInlineMenu()

                    Menu {
                        ForEach(EmailSaleStatus.allCases) { st in
                            Button(st.rawValue) {
                                defaultSaleStatus = st
                                for idx in parsedAccounts.indices where parsedAccounts[idx].record.type == .email {
                                    parsedAccounts[idx].record.saleStatus = st
                                }
                            }
                        }
                    } label: {
                        optionChip(title: "销售", value: defaultSaleStatus.rawValue)
                    }
                    .macInlineMenu()

                    Spacer(minLength: 0)
                }

                SubscriptionExpiryEditor(expiry: $defaultSubscriptionExpiry, compact: true)
                    .onChange(of: defaultSubscriptionExpiry) { _, newVal in
                        let clean = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                        for idx in parsedAccounts.indices where parsedAccounts[idx].record.type == .email {
                            parsedAccounts[idx].record.subscriptionExpiry = clean
                        }
                    }
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            // Live Preview Cards
            if parsedAccounts.isEmpty {
                VStack(spacing: 6) {
                    Text("粘贴内容后，这里会立刻展示自动排版预览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("支持单行批量粘贴，也支持多行「邮箱 / 密码 / 谷歌身份验证码获取地址」格式")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(Color(.separator))
                )
            } else {
                let emailCnt = parsedAccounts.filter { $0.record.type == .email }.count
                let appleCnt = parsedAccounts.filter { $0.record.type == .appleID }.count
                let totpCnt = parsedAccounts.filter { $0.record.hasTOTP }.count

                Text("已识别 \(parsedAccounts.count) 条（邮箱 \(emailCnt) · Apple ID \(appleCnt) · 含 2FA \(totpCnt)）")
                    .font(.caption.weight(.semibold))

                ForEach($parsedAccounts) { $cand in
                    parsedAccountCard(candidate: $cand)
                }

                Button {
                    let res = store.importAccounts(parsedAccounts.map(\.record), strategy: duplicateStrategy)
                    rawAccountText = ""
                    parsedAccounts = []
                    let msg = [
                        res.added > 0 ? "新增 \(res.added)" : nil,
                        res.updated > 0 ? "覆盖 \(res.updated)" : nil,
                        res.skipped > 0 ? "跳过重复 \(res.skipped)" : nil
                    ].compactMap { $0 }.joined(separator: " · ")
                    store.showToast("导入完成：\(msg.isEmpty ? "无变更" : msg)")
                    onImportedAccounts()
                } label: {
                    Text("确认导入 \(parsedAccounts.count) 条到账号库")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
    }

    private func parsedAccountCard(candidate: Binding<ParsedAccountCandidate>) -> some View {
        let item = candidate.wrappedValue
        let r = item.record
        let exists = store.records.contains { $0.email.lowercased() == r.email.lowercased() && !r.email.isEmpty }
        let liveTotp = r.hasTOTP ? TOTPGenerator.generate(secret: r.effectiveTOTPSecret) : nil

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    candidate.wrappedValue.record.type = (r.type == .appleID) ? .email : .appleID
                    candidate.wrappedValue.record = candidate.wrappedValue.record.sanitized
                } label: {
                    Text(r.type == .appleID ? "\(RegionHelper.flag(for: r.region)) Apple ID ⇄" : "✉️ 邮箱 ⇄")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if !item.detectedDelimiters.isEmpty {
                    Text("分隔: \(item.detectedDelimiters.joined(separator: "+"))")
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill))
                        .foregroundStyle(.secondary)
                        .clipShape(Capsule())
                }

                Text(exists ? "库中已存在" : "新记录")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((exists ? Color.orange : Color.green).opacity(0.14))
                    .foregroundStyle(exists ? Color.orange : Color.green)
                    .clipShape(Capsule())

                Spacer()

                Button("移除") {
                    parsedAccounts.removeAll { $0.id == item.id }
                }
                .font(.caption2)
                .foregroundStyle(.red)
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Text("邮箱").font(.caption2).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                TextField("邮箱", text: candidate.record.email)
                    .font(.system(.caption, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            HStack(spacing: 8) {
                Text("密码").font(.caption2).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                TextField("密码", text: candidate.record.password)
                    .font(.system(.caption, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            if r.type == .email && !r.recoveryEmail.isEmpty {
                HStack(spacing: 8) {
                    Text("辅助").font(.caption2).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                    Text(r.recoveryEmail).font(.system(.caption, design: .monospaced)).lineLimit(1)
                }
            }

            if r.type == .email && r.hasTOTP {
                HStack(spacing: 8) {
                    Text("2FA").font(.caption2).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                    Text(TOTPGenerator.formatGrouped(r.effectiveTOTPSecret))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if let t = liveTotp {
                        Text(t.formatted)
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }

            if r.type == .appleID && (!r.securityQuestions.isEmpty || !r.birthday.isEmpty || !r.region.isEmpty) {
                HStack(spacing: 6) {
                    if !r.region.isEmpty {
                        Text("\(RegionHelper.flag(for: r.region)) \(r.region)")
                    }
                    if !r.birthday.isEmpty {
                        Text("🎂 \(r.birthday)")
                    }
                    if !r.securityQuestions.isEmpty {
                        Text("密保 \(r.securityQuestions.count) 组")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if r.type == .email {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Menu {
                            ForEach(EmailMembershipTier.allCases) { tier in
                                Button(tier.rawValue) {
                                    candidate.wrappedValue.record.membershipTier = tier
                                }
                            }
                        } label: {
                            inlineChip(title: "会员", value: r.membershipTier.rawValue, tint: r.membershipTier == .none ? .secondary : .orange)
                        }
                        .macInlineMenu()

                        Menu {
                            ForEach(EmailSubscriptionMethod.allCases) { m in
                                Button(m.rawValue) {
                                    candidate.wrappedValue.record.subscriptionMethod = m
                                }
                            }
                        } label: {
                            inlineChip(title: "订阅", value: r.subscriptionMethod.rawValue, tint: r.subscriptionMethod == .unset ? .secondary : .blue)
                        }
                        .macInlineMenu()

                        Menu {
                            ForEach(EmailSaleStatus.allCases) { st in
                                Button(st.rawValue) {
                                    candidate.wrappedValue.record.saleStatus = st
                                }
                            }
                        } label: {
                            inlineChip(title: "销售", value: r.saleStatus.rawValue, tint: r.saleStatus == .sold ? .pink : .secondary)
                        }
                        .macInlineMenu()

                        Spacer(minLength: 0)
                    }

                    SubscriptionExpiryEditor(expiry: candidate.record.subscriptionExpiry, compact: true)
                }
                .padding(.top, 2)
            }

            if !item.unrecognizedTokens.isEmpty {
                HStack {
                    Text("未归类：\(item.unrecognizedTokens.joined(separator: " / "))")
                        .font(.caption2)
                        .lineLimit(1)
                    Spacer()
                    Button("放入备注") {
                        let extra = item.unrecognizedTokens.joined(separator: " ")
                        let prev = candidate.wrappedValue.record.notes
                        candidate.wrappedValue.record.notes = prev.isEmpty ? extra : "\(prev)；\(extra)"
                        candidate.wrappedValue.unrecognizedTokens = []
                    }
                    .font(.caption2.weight(.semibold))
                }
                .padding(8)
                .background(Color.orange.opacity(0.14))
                .foregroundStyle(.orange)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - 7-Row Family Group Import

    private var familyImportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                        rawFamilyText = rawFamilyText.isEmpty ? clip : "\(rawFamilyText)\n\n\(clip)"
                        parsedFamilies = SmartParser.parseFamilyGroups(from: rawFamilyText)
                        store.showToast("已读取剪贴板，识别出 \(parsedFamilies.count) 个家庭组")
                    } else {
                        store.showToast("剪贴板为空")
                    }
                } label: {
                    Label("粘贴 Excel 7 行数据", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 11))

                Button("清空") {
                    rawFamilyText = ""
                    parsedFamilies = []
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }

            VStack(alignment: .leading, spacing: 6) {
                TextEditor(text: $rawFamilyText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 140, maxHeight: 210)
                    .scrollContentBackground(.hidden)
                    .onChange(of: rawFamilyText) { _, newValue in
                        parsedFamilies = SmartParser.parseFamilyGroups(from: newValue)
                    }
                    .overlay(alignment: .topLeading) {
                        if rawFamilyText.isEmpty {
                            Text("直接从 Excel 框选 7 行 2 列粘贴到这里：\n第 1 行：订阅 Apple ID + 右侧续费备注\n第 2 行：会员主号邮箱 密码 + 右侧到期日\n第 3~7 行：5 个子账号邮箱 + 右侧到期日（如 1207 / 20270313）")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }

                Divider()
                Text("支持一次粘贴多组家庭组（空行或新 Apple ID 行自动分组）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))

            if parsedFamilies.isEmpty {
                Text("粘贴 7 行家庭组数据后，这里会自动拆解出三层结构预览")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .foregroundStyle(Color(.separator))
                    )
            } else {
                Text("自动识别出 \(parsedFamilies.count) 个家庭组：")
                    .font(.caption.weight(.semibold))

                ForEach(Array(parsedFamilies.enumerated()), id: \.element.id) { idx, grp in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Menu {
                                ForEach(FamilyPlanType.allCases) { p in
                                    Button(p.displayName) {
                                        if parsedFamilies.indices.contains(idx) {
                                            parsedFamilies[idx].planType = p
                                        }
                                    }
                                }
                            } label: {
                                FamilyPlanBadge(plan: grp.planType)
                            }
                            .macInlineMenu()
                            Text("组 #\(idx + 1) · \(grp.name)")
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(grp.members.count)/\(grp.effectiveMaxSlots) 子账号")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                        Text("① Apple ID：\(grp.appleID.email) \(grp.appleID.region.isEmpty ? "" : "(\(grp.appleID.region))")")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.green)
                        Text("② 会员主号：\(grp.masterAccount.email) \(grp.masterAccount.expiry.isEmpty ? "" : "· 到期 \(grp.masterAccount.expiry)")")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.orange)
                        Divider()
                        ForEach(Array(grp.members.enumerated()), id: \.element.id) { mIdx, m in
                            HStack {
                                Text("\(mIdx + 1). \(m.email)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                ExpiryBadgeView(raw: m.expiry)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }

                Button {
                    let count = store.importFamilyGroups(parsedFamilies)
                    rawFamilyText = ""
                    parsedFamilies = []
                    store.showToast("已导入 \(count) 个家庭组")
                    onImportedFamilies()
                } label: {
                    Text("确认导入 \(parsedFamilies.count) 个家庭组")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
    }

    private func reparseAccounts() {
        var next = SmartParser.parseAccounts(
            from: rawAccountText,
            defaultStatus: defaultStatus,
            defaultTag: batchTag
        )
        let cleanExpiry = defaultSubscriptionExpiry.trimmingCharacters(in: .whitespacesAndNewlines)
        for idx in next.indices where next[idx].record.type == .email {
            next[idx].record.membershipTier = defaultMembershipTier
            next[idx].record.subscriptionMethod = defaultSubscriptionMethod
            next[idx].record.saleStatus = defaultSaleStatus
            next[idx].record.subscriptionExpiry = cleanExpiry
        }
        parsedAccounts = next
    }

    private func inlineChip(title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(tint)
        }
        .font(.caption2)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.systemBackground))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color(.separator).opacity(0.35), lineWidth: 0.6)
        )
    }

    private func optionChip(title: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).foregroundStyle(.primary)
        }
        .font(.caption2)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
