import SwiftUI

struct FamilyAppleDetailSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let group: FamilyGroup
    let onEditGroup: () -> Void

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
                        onClear: { store.clearFamilyCooldown72h(groupID: currentGroup.id) }
                    )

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

    init(id: UUID = UUID(), email: String = "", expiry: String = "") {
        self.id = id
        self.email = email
        self.expiry = expiry
    }
}

struct FamilyEditSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let existing: FamilyGroup?

    @State private var groupName: String
    @State private var appleEmail: String
    @State private var applePassword: String
    @State private var appleBirthday: String
    @State private var appleRegion: String

    @State private var masterEmail: String
    @State private var masterPassword: String
    @State private var masterExpiry: String
    @State private var masterTOTP: String

    @State private var memberSlots: [EditableMemberSlot]

    init(existing: FamilyGroup?) {
        self.existing = existing
        let grp = existing ?? FamilyGroup(name: "")
        _groupName = State(initialValue: grp.name)
        _appleEmail = State(initialValue: grp.appleID.email)
        _applePassword = State(initialValue: grp.appleID.password)
        _appleBirthday = State(initialValue: grp.appleID.birthday)
        _appleRegion = State(initialValue: grp.appleID.region.isEmpty ? "土耳其" : grp.appleID.region)

        _masterEmail = State(initialValue: grp.masterAccount.email)
        _masterPassword = State(initialValue: grp.masterAccount.password)
        _masterExpiry = State(initialValue: grp.masterAccount.expiry)
        _masterTOTP = State(initialValue: grp.masterAccount.totpSecret.isEmpty ? "" : TOTPGenerator.formatGrouped(grp.masterAccount.totpSecret))

        let slotCount = max(5, grp.members.count)
        var slots: [EditableMemberSlot] = []
        for i in 0..<slotCount {
            if i < grp.members.count {
                slots.append(EditableMemberSlot(id: grp.members[i].id, email: grp.members[i].email, expiry: grp.members[i].expiry))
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
                    // Group name / renewal note
                    VStack(alignment: .leading, spacing: 6) {
                        Text("家庭组名称 / 续费备注（如 5x长期续费1221）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("5x长期续费1221", text: $groupName)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    // Layer 1: Clean Apple ID with Copy buttons next to Email & Password (NO security question clutter)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("① 订阅 Apple ID")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)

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
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.green).frame(width: 3.5)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Layer 2: Master Subscription Email with Copy buttons next to Email & Password
                    VStack(alignment: .leading, spacing: 10) {
                        Text("② 会员主账号（家庭组管理员）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)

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
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.orange).frame(width: 3.5)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Layer 3: 5 Sub-accounts with Delete button beside every row
                    VStack(alignment: .leading, spacing: 10) {
                        Text("③ 家庭组 5 个子账号（留空即为空车位）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)

                        ForEach(memberSlots.indices, id: \.self) { idx in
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
                                    .frame(width: 78)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 8)
                                    .background(Color(.systemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(.separator).opacity(0.5), lineWidth: 0.8))

                                Button("删除") {
                                    memberSlots[idx].email = ""
                                    memberSlots[idx].expiry = ""
                                    store.showToast("已清空车位 #\(idx + 1)，保存后生效")
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.14))
                                .foregroundStyle(.red)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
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
        }
    }

    private func saveGroup() {
        let filledMembers: [FamilyMember] = memberSlots.compactMap { slot in
            let em = slot.email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !em.isEmpty else { return nil }
            return FamilyMember(
                id: slot.id,
                email: em,
                expiry: slot.expiry.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        let cleanName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = appleRegion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "新家庭组"
            : "\(appleRegion.trimmingCharacters(in: .whitespacesAndNewlines))家庭组"
        let finalName = cleanName.isEmpty ? fallbackName : cleanName
        let ren = SmartParser.firstMatch(finalName, pattern: #"(\d{8}|\d{4})"#, group: 1) ?? ""

        let group = FamilyGroup(
            id: existing?.id ?? UUID(),
            name: finalName,
            renewalDate: ren,
            maxMembers: max(5, filledMembers.count),
            appleID: FamilyAppleID(
                email: appleEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                password: applePassword.trimmingCharacters(in: .whitespacesAndNewlines),
                securityQuestions: existing?.appleID.securityQuestions ?? [],
                birthday: appleBirthday.trimmingCharacters(in: .whitespacesAndNewlines),
                region: appleRegion.trimmingCharacters(in: .whitespacesAndNewlines),
                cooldownEndAt: existing?.appleID.cooldownEndAt
            ),
            masterAccount: FamilyMasterAccount(
                email: masterEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                password: masterPassword.trimmingCharacters(in: .whitespacesAndNewlines),
                totpSecret: TOTPGenerator.normalizeBase32(masterTOTP),
                recoveryEmail: existing?.masterAccount.recoveryEmail ?? "",
                expiry: masterExpiry.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            members: filledMembers,
            notes: existing?.notes ?? "",
            pinned: existing?.pinned ?? false,
            updatedAt: Date()
        )

        store.saveFamilyGroup(group)
        dismiss()
    }
}
