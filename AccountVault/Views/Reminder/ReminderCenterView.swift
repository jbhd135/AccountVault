import SwiftUI
import UserNotifications

private enum ReminderFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case autoRenewal = "Apple ID 续费"
    case email = "邮箱会员"

    var id: String { rawValue }
}

/// 临期提醒中心：汇总家庭组续费日、母号/子号与邮箱会员到期
struct ReminderCenterView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.scenePhase) private var scenePhase

    let onOpenFamilyGroup: (UUID, String?) -> Void
    let onOpenVaultEmail: (String) -> Void

    @State private var filter: ReminderFilter = .all
    @State private var showLater = false
    @State private var showHidden = false
    @State private var showingSettings = false
    @State private var authStatus: UNAuthorizationStatus = .notDetermined

    private var filteredItems: [ExpiryReminderItem] {
        let all = store.reminderItems
        switch filter {
        case .all: return all
        case .autoRenewal: return all.filter { $0.kind.isAutoRenewal }
        case .email: return all.filter { !$0.kind.isAutoRenewal }
        }
    }

    var body: some View {
        NavigationStack {
            TopScrollView {
                let items = filteredItems
                let grouped = Dictionary(grouping: items, by: \.bucket)

                LazyVStack(alignment: .leading, spacing: 12) {
                    notificationCard
                    summaryRow(items: store.reminderItems)

                    Picker("筛选", selection: $filter) {
                        ForEach(ReminderFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)

                    if items.isEmpty {
                        emptyCard
                    } else {
                        ForEach([ExpiryReminderBucket.overdue, .today, .due, .within30], id: \.self) { bucket in
                            if let list = grouped[bucket], !list.isEmpty {
                                section(bucket: bucket, items: list)
                            }
                        }

                        if let later = grouped[.later], !later.isEmpty {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { showLater.toggle() }
                            } label: {
                                HStack {
                                    Text("更晚到期（\(later.count)）")
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Image(systemName: showLater ? "chevron.up" : "chevron.down")
                                        .font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                            }
                            .buttonStyle(.plain)

                            if showLater {
                                section(bucket: .later, items: later, showHeader: false)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                hiddenSection
                    .padding(.horizontal, 14)
                    .padding(.bottom, 20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("临期提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("提醒设置")
                }
            }
            .sheet(isPresented: $showingSettings) {
                ReminderSettingsSheet()
            }
            .task { await refreshAuthStatus() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await refreshAuthStatus() }
                }
            }
        }
    }

    // MARK: - 已移除

    @ViewBuilder
    private var hiddenSection: some View {
        let hidden = store.hiddenReminderItems
        if !hidden.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { showHidden.toggle() }
                } label: {
                    HStack {
                        Text("已移出列表（\(hidden.count)）")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Image(systemName: showHidden ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showHidden {
                    Text("不会再显示和推送通知。续费后到期日变了，会自动回到列表。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(hidden.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.email)
                                        .font(.system(.caption, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\(item.kind.label) · \(ExpiryDateHelper.formatPickerDate(item.date)) · \(item.statusText)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("恢复") { store.setReminderHidden(item, hidden: false) }
                                    .font(.caption2.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            if idx < hidden.count - 1 { Divider().padding(.leading, 12) }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    // MARK: - Header Cards

    private var notificationCard: some View {
        let s = store.settings
        let timeText = String(format: "%02d:%02d", s.reminderHour, s.reminderMinute)
        let granted = authStatus == .authorized || authStatus == .provisional || authStatus == .ephemeral

        return HStack(spacing: 10) {
            Image(systemName: granted && s.remindersEnabled ? "bell.badge.fill" : "bell.slash.fill")
                .font(.title3)
                .foregroundStyle(granted && s.remindersEnabled ? Color.orange : Color.secondary)
                .frame(width: 34, height: 34)
                .background((granted && s.remindersEnabled ? Color.orange : Color.secondary).opacity(0.13))
                .clipShape(RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 2) {
                if !granted {
                    Text("未开启系统通知")
                        .font(.subheadline.weight(.semibold))
                    Text("开启后关掉 App 也能按时收到续费提醒")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if !s.remindersEnabled {
                    Text("提醒已暂停")
                        .font(.subheadline.weight(.semibold))
                    Text("可在右上角设置中重新开启")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("每天 \(timeText) 推送提醒")
                        .font(.subheadline.weight(.semibold))
                    Text("Apple ID 续费提前 \(s.appleIDLeadDays) 天 · 邮箱会员提前 \(s.emailLeadDays) 天")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if !granted {
                Button(authStatus == .denied ? "去设置" : "开启") {
                    Task { await enableNotifications() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func summaryRow(items: [ExpiryReminderItem]) -> some View {
        let overdue = items.filter { $0.daysLeft < 0 }.count
        let today = items.filter { $0.daysLeft == 0 }.count
        let due = items.filter { $0.daysLeft > 0 && $0.needsAction }.count
        let soon = items.filter { $0.daysLeft > 0 && !$0.needsAction && $0.daysLeft <= 30 }.count

        return HStack(spacing: 8) {
            summaryTile(value: overdue, title: "已过期", tint: .red)
            summaryTile(value: today, title: "今天", tint: .orange)
            summaryTile(value: due, title: "待处理", tint: .yellow)
            summaryTile(value: soon, title: "30天内", tint: .blue)
        }
    }

    private func summaryTile(value: Int, title: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(value > 0 ? tint : Color.secondary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 34))
                .foregroundStyle(.green)
            Text("暂无需要关注的到期项")
                .font(.subheadline.weight(.semibold))
            Text("给 Apple ID 或家庭组设置续费日、给邮箱设置会员到期时间后，会自动汇总到这里")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Sections & Rows

    private func bucketTint(_ bucket: ExpiryReminderBucket) -> Color {
        switch bucket {
        case .overdue: return .red
        case .today: return .orange
        case .due: return .yellow
        case .within30: return .blue
        case .later: return .secondary
        }
    }

    private func section(bucket: ExpiryReminderBucket, items: [ExpiryReminderItem], showHeader: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHeader {
                HStack(spacing: 6) {
                    Circle()
                        .fill(bucketTint(bucket))
                        .frame(width: 7, height: 7)
                    Text("\(bucket.title)（\(items.count)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    reminderRow(item)
                    if idx < items.count - 1 {
                        Divider().padding(.leading, 52)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func kindIcon(_ kind: ExpiryReminderKind) -> (String, Color) {
        switch kind {
        case .appleIDRenewal: return ("apple.logo", .green)
        case .cardRenewal: return ("creditcard.fill", .purple)
        case .familyMaster: return ("person.badge.shield.checkmark.fill", .orange)
        case .familyMember: return ("person.fill", .blue)
        case .emailSubscription: return ("envelope.fill", .teal)
        }
    }

    private func statusTint(_ item: ExpiryReminderItem) -> Color {
        if item.daysLeft < 0 { return .red }
        if item.daysLeft == 0 { return .orange }
        if item.needsAction { return .orange }
        if item.daysLeft <= 30 { return .blue }
        return .secondary
    }

    private func reminderRow(_ item: ExpiryReminderItem) -> some View {
        let icon = kindIcon(item.kind)
        let tint = statusTint(item)
        let renewTitle = item.kind.isAutoRenewal ? "已续费" : "续期+1月"

        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon.0)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(icon.1)
                .frame(width: 32, height: 32)
                .background(icon.1.opacity(0.13))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.email)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 5) {
                    Text(item.kind.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(icon.1)
                    Text(item.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text("\(ExpiryDateHelper.formatPickerDate(item.date)) · \(item.statusText)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(tint)
                    if item.kind == .appleIDRenewal {
                        if let bal = item.balanceText {
                            Text("余额 \(bal)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.teal)
                        }
                        if item.needsAction && item.daysLeft >= 0 {
                            Text("请提前充值")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { jump(to: item) }

            VStack(alignment: .trailing, spacing: 6) {
                Button(renewTitle) {
                    store.renewReminderItem(item, months: 1)
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(item.needsAction ? .orange : .accentColor)
                .controlSize(.mini)

                HStack(spacing: 6) {
                Button {
                    store.setReminderHidden(item, hidden: true)
                } label: {
                    Image(systemName: "eye.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(Color(.tertiarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移出列表")
                .help("客户不再续费：移出列表，不再提醒")

                Menu {
                    Button {
                        store.renewReminderItem(item, months: 3)
                    } label: {
                        Label("续期 +3 月", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        store.renewReminderItem(item, months: 12)
                    } label: {
                        Label("续期 +1 年", systemImage: "calendar.badge.plus")
                    }
                    Divider()
                    Button(role: .destructive) {
                        store.setReminderHidden(item, hidden: true)
                    } label: {
                        Label("不再续费，移出列表", systemImage: "eye.slash")
                    }
                    Divider()
                    Button {
                        store.copy(item.email, label: item.kind.isAutoRenewal ? "Apple ID / 卡号" : "邮箱")
                    } label: {
                        Label("复制账号", systemImage: "doc.on.doc")
                    }
                    Button {
                        jump(to: item)
                    } label: {
                        Label(item.groupID != nil ? "查看所在家庭组" : "在账号库中查看", systemImage: "arrow.up.forward.app")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(.tertiarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .macInlineMenu()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private func jump(to item: ExpiryReminderItem) {
        if let gid = item.groupID {
            onOpenFamilyGroup(gid, item.kind.isAutoRenewal ? nil : item.email)
        } else {
            onOpenVaultEmail(item.email)
        }
    }

    // MARK: - Notification Authorization

    private func refreshAuthStatus() async {
        authStatus = await ReminderNotificationScheduler.authorizationStatus()
    }

    private func enableNotifications() async {
        if authStatus == .denied {
            #if targetEnvironment(macCatalyst)
            let settingsURL = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
            #else
            let settingsURL = UIApplication.openSettingsURLString
            #endif
            if let url = URL(string: settingsURL) {
                await UIApplication.shared.open(url)
            }
            return
        }
        let ok = await ReminderNotificationScheduler.requestAuthorization()
        await refreshAuthStatus()
        if ok {
            store.scheduleReminderRefresh(immediate: true)
            store.showToast("已开启续费提醒通知")
        } else {
            store.showToast("未获得通知权限，可在系统设置中开启")
        }
    }
}

/// 提醒设置
private struct ReminderSettingsSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    @State private var enabled = true
    @State private var time = Date()
    @State private var appleIDLead = 3
    @State private var emailLead = 1

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("开启系统通知提醒", isOn: $enabled)
                    DatePicker("每天推送时间", selection: $time, displayedComponents: .hourAndMinute)
                        .disabled(!enabled)
                }

                Section {
                    Stepper("Apple ID 续费提前 \(appleIDLead) 天", value: $appleIDLead, in: 0...15)
                    Stepper("邮箱会员到期提前 \(emailLead) 天", value: $emailLead, in: 0...15)
                } header: {
                    Text("提前提醒")
                } footer: {
                    Text("Apple ID 为自动续费，需要提前充值，建议提前 3 天；邮箱会员建议提前 1 天。到期当天还会再提醒一次，同一天的多个到期项会合并成一条通知。")
                }
            }
            .navigationTitle("提醒设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: time)
                        store.updateReminderSettings(
                            enabled: enabled,
                            hour: comps.hour ?? 9,
                            minute: comps.minute ?? 0,
                            appleIDLeadDays: appleIDLead,
                            emailLeadDays: emailLead
                        )
                        store.showToast("提醒设置已保存")
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                let s = store.settings
                enabled = s.remindersEnabled
                appleIDLead = s.appleIDLeadDays
                emailLead = s.emailLeadDays
                time = Calendar.current.date(from: DateComponents(hour: s.reminderHour, minute: s.reminderMinute)) ?? Date()
            }
        }
    }
}
