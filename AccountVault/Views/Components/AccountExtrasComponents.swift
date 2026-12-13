import SwiftUI
import UIKit

extension SubscribedApp {
    /// 每个 App 专属语义色，在 Apple ID 侧与邮箱侧保持一致
    var brandColor: Color {
        switch self {
        case .googleCalendar: return .teal
        case .notebookLM: return .purple
        case .googlePhotos: return .orange
        case .googleOne: return .cyan
        case .googleMaps: return .mint
        case .gmail: return .red
        case .google: return .blue
        case .gemini: return .indigo
        case .googleDrive: return .green
        }
    }
}

/// 统一渲染来自 Assets.xcassets 的真实 App 图标（若资源缺失则回退到 SF Symbol）
struct SubscribedAppIconView: View {
    let app: SubscribedApp
    var size: CGFloat = 24
    var cornerRadius: CGFloat? = nil
    var showSubtleBorder: Bool = true

    private var effectiveRadius: CGFloat {
        cornerRadius ?? (size * 0.27)
    }

    var body: some View {
        Group {
            if UIImage(named: app.assetName) != nil {
                Image(app.assetName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .background(Color.white)
            } else {
                Image(systemName: app.symbolName)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .frame(width: size, height: size)
                    .background(app.brandColor.opacity(0.14))
                    .foregroundStyle(app.brandColor)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous)
                .stroke(showSubtleBorder ? Color(.separator).opacity(0.32) : Color.clear, lineWidth: 0.5)
        )
    }
}

/// 展示 Apple ID 订阅的 App 纯图标方框（关联邮箱后高亮边框并在右下角显示圆点，传入 onTapApp 时支持点击关联）
struct SubscribedAppChipsView: View {
    let apps: [SubscribedApp]
    var appEmails: [String: String] = [:]
    var onTapApp: ((SubscribedApp) -> Void)? = nil

    var body: some View {
        let normalized = SubscribedApp.normalized(apps)
        if !normalized.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(normalized) { app in
                        let linkedEmail = appEmails[app.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if let onTapApp {
                            Button {
                                onTapApp(app)
                            } label: {
                                chipLabel(app: app, linkedEmail: linkedEmail)
                            }
                            .buttonStyle(.plain)
                        } else {
                            chipLabel(app: app, linkedEmail: linkedEmail)
                        }
                    }
                }
            }
        }
    }

    private func chipLabel(app: SubscribedApp, linkedEmail: String) -> some View {
        let tint = app.brandColor
        let isLinked = !linkedEmail.isEmpty

        return SubscribedAppIconView(app: app, size: 24, cornerRadius: 6.5, showSubtleBorder: !isLinked)
            .shadow(color: Color.black.opacity(0.08), radius: 1.5, x: 0, y: 0.5)
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .stroke(isLinked ? tint.opacity(0.8) : Color.clear, lineWidth: 1.3)
            )
            .overlay(alignment: .bottomTrailing) {
                if isLinked {
                    Circle()
                        .fill(tint)
                        .frame(width: 6.5, height: 6.5)
                        .overlay(
                            Circle()
                                .stroke(Color(.systemBackground), lineWidth: 1)
                        )
                        .offset(x: 1.5, y: 1.5)
                }
            }
            .padding(1.5)
            .accessibilityLabel(isLinked ? "\(app.rawValue)，已关联 \(linkedEmail)" : app.rawValue)
    }
}

/// 邮箱卡片上展示的「已订阅 App」真实图标方框（点击可定位来源 Apple ID）
struct EmailSubscribedAppsView: View {
    let subscriptions: [EmailAppSubscription]
    var onTapSubscription: ((EmailAppSubscription) -> Void)? = nil

    var body: some View {
        if !subscriptions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(subscriptions) { sub in
                        let content = SubscribedAppIconView(app: sub.app, size: 22, cornerRadius: 6)
                            .shadow(color: Color.black.opacity(0.08), radius: 1.2, x: 0, y: 0.5)

                        if let onTapSubscription {
                            Button {
                                onTapSubscription(sub)
                            } label: {
                                content
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(sub.app.rawValue)，来自 Apple ID \(sub.appleIDEmail)")
                        } else {
                            content
                                .accessibilityLabel("\(sub.app.rawValue)，来自 Apple ID \(sub.appleIDEmail)")
                        }
                    }
                }
            }
        }
    }
}

/// 家庭组树主号 / 子账号行上的极紧凑真实 App 图标条（不挤占邮箱宽度）
struct EmailAppIconStrip: View {
    let subscriptions: [EmailAppSubscription]
    var onTapSubscription: ((EmailAppSubscription) -> Void)? = nil

    var body: some View {
        if !subscriptions.isEmpty {
            HStack(spacing: 3) {
                ForEach(subscriptions) { sub in
                    let icon = SubscribedAppIconView(app: sub.app, size: 18, cornerRadius: 4.5)
                        .shadow(color: Color.black.opacity(0.06), radius: 1, x: 0, y: 0.5)

                    if let onTapSubscription {
                        Button {
                            onTapSubscription(sub)
                        } label: {
                            icon
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(sub.app.rawValue)（来自 \(sub.appleIDEmail)）")
                    } else {
                        icon
                    }
                }
            }
        }
    }
}

/// 家庭组内用于标识「唯一订阅会员号」的真实 App 图标（暖金高亮边框；若未选 App 则回退皇冠徽章）
struct FamilySubscriberIconView: View {
    let app: SubscribedApp?
    var size: CGFloat = 19

    var body: some View {
        if let app {
            SubscribedAppIconView(app: app, size: size, cornerRadius: size * 0.27, showSubtleBorder: false)
                .shadow(color: Color.black.opacity(0.08), radius: 1.2, x: 0, y: 0.5)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .stroke(Color.orange.opacity(0.75), lineWidth: 1.1)
                )
                .accessibilityLabel("订阅会员号 · \(app.rawValue)")
        } else {
            SubscriberMemberBadge(size: size)
        }
    }
}

/// 订阅 App 单选网格（3×3 九宫格，家庭组专用：有且仅选 1 个，再次点击可取消）
struct SingleSubscribedAppPicker: View {
    @Binding var selection: SubscribedApp?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(SubscribedApp.allCases) { app in
                let isSelected = selection == app
                let tint = app.brandColor
                Button {
                    selection = isSelected ? nil : app
                } label: {
                    HStack(spacing: 5) {
                        SubscribedAppIconView(app: app, size: 22, cornerRadius: 5.5)
                        Text(app.rawValue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(tint)
                        }
                    }
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? tint.opacity(0.14) : Color(.tertiarySystemGroupedBackground))
                    .foregroundStyle(isSelected ? tint : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(isSelected ? tint.opacity(0.55) : Color(.separator).opacity(0.25), lineWidth: isSelected ? 1 : 0.7)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// 订阅 App 多选网格（3×3 九宫格，编辑弹窗复用）
struct SubscribedAppPicker: View {
    @Binding var selection: [SubscribedApp]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(SubscribedApp.allCases) { app in
                let isSelected = selection.contains(app)
                let tint = app.brandColor
                Button {
                    var next = selection
                    if let idx = next.firstIndex(of: app) {
                        next.remove(at: idx)
                    } else {
                        next.append(app)
                    }
                    selection = SubscribedApp.normalized(next)
                } label: {
                    HStack(spacing: 5) {
                        SubscribedAppIconView(app: app, size: 22, cornerRadius: 5.5)
                        Text(app.rawValue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(tint)
                        }
                    }
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? tint.opacity(0.14) : Color(.tertiarySystemGroupedBackground))
                    .foregroundStyle(isSelected ? tint : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(isSelected ? tint.opacity(0.55) : Color(.separator).opacity(0.25), lineWidth: isSelected ? 1 : 0.7)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// 点击 Apple ID 上已订阅 App 弹出的「关联订阅邮箱」Sheet
struct AppEmailLinkSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    let appleIDEmail: String
    let app: SubscribedApp
    let currentLinkedEmail: String?
    let onSelectEmail: (String?) -> Void
    let onJumpToEmail: (String) -> Void

    @State private var searchText = ""
    @State private var manualEmail = ""

    private var cleanCurrent: String {
        currentLinkedEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var filteredCandidates: [(email: String, subtitle: String)] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = store.allLinkableEmailCandidates
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.email.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        SubscribedAppIconView(app: app, size: 38, cornerRadius: 9.5)
                            .shadow(color: Color.black.opacity(0.08), radius: 2, x: 0, y: 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.rawValue)
                                .font(.subheadline.weight(.bold))
                            Text(appleIDEmail.isEmpty ? "订阅 Apple ID" : "订阅自 \(appleIDEmail)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }

                if !cleanCurrent.isEmpty {
                    Section("当前已关联邮箱") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(cleanCurrent)
                                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                            HStack(spacing: 10) {
                                Button {
                                    let target = cleanCurrent
                                    dismiss()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                        onJumpToEmail(target)
                                    }
                                } label: {
                                    Label("定位此邮箱", systemImage: "arrow.up.forward.app")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                }
                                .buttonStyle(.borderedProminent)

                                Button(role: .destructive) {
                                    onSelectEmail(nil)
                                    dismiss()
                                } label: {
                                    Label("解除关联", systemImage: "link.badge.plus")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("手动输入邮箱") {
                    HStack(spacing: 8) {
                        TextField("输入要关联的邮箱地址...", text: $manualEmail)
                            .font(.system(.subheadline, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                        Button("关联") {
                            let clean = manualEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            onSelectEmail(clean)
                            dismiss()
                        }
                        .font(.subheadline.weight(.semibold))
                        .disabled(manualEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("从现有邮箱选择（\(filteredCandidates.count)）") {
                    if filteredCandidates.isEmpty {
                        Text(store.allLinkableEmailCandidates.isEmpty ? "暂无可选邮箱，请在上方手动输入" : "未找到匹配的邮箱")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredCandidates, id: \.email) { item in
                            let isCurrent = !cleanCurrent.isEmpty
                                && FamilyHierarchyIndex.normalizedEmailKey(item.email) == FamilyHierarchyIndex.normalizedEmailKey(cleanCurrent)
                            Button {
                                onSelectEmail(item.email)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.email)
                                            .font(.system(.subheadline, design: .monospaced).weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text(item.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(app.brandColor)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "筛选邮箱或所属家庭组...")
            .navigationTitle("关联订阅邮箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

/// Apple ID 剩余金额胶囊
struct BalancePill: View {
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "creditcard.fill")
                .imageScale(.small)
            Text("余额 \(text)")
        }
        .font(.caption2.monospacedDigit().weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.teal.opacity(0.14))
        .foregroundStyle(Color.teal)
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 剩余金额输入行（币种留空按地区推断）
struct BalanceEditorRow: View {
    @Binding var amount: String
    @Binding var currency: String
    let region: String

    var body: some View {
        let inferred = RegionHelper.currencySymbol(for: region)
        HStack(spacing: 8) {
            TextField(inferred.isEmpty ? "币种" : inferred, text: $currency)
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(width: 64)
            Divider()
            TextField("剩余金额（如 125.50）", text: $amount)
                .font(.system(.subheadline, design: .monospaced))
                .keyboardType(.decimalPad)
        }
    }
}

/// 邮箱销售状态、会员类型与订阅方式胶囊
struct EmailSalePills: View {
    let sale: EmailSaleStatus
    let method: EmailSubscriptionMethod
    var tier: EmailMembershipTier = .none
    /// 传入后「未售 / 已售」标签可点按切换
    var onToggleSale: (() -> Void)? = nil

    private var tierTint: Color {
        switch tier {
        case .none: return .secondary
        case .pro: return .orange
        case .ultra5x: return .blue
        case .ultra20x: return .indigo
        }
    }

    private var methodTint: Color {
        switch method {
        case .unset: return .secondary
        case .card: return .purple
        case .appleID: return .blue
        case .shared: return .teal
        }
    }

    var body: some View {
        let saleTint: Color = sale == .sold ? .pink : .secondary
        let salePill = HStack(spacing: 2) {
            Text(sale.rawValue)
            if onToggleSale != nil {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.7)
            }
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(saleTint.opacity(sale == .sold ? 0.14 : 0.10))
        .foregroundStyle(saleTint)
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)

        if let onToggleSale {
            Button(action: onToggleSale) {
                salePill
            }
            .buttonStyle(PressableStyle())
            .sensoryFeedback(.selection, trigger: sale)
            .accessibilityHint("点按切换未售 / 已售")
        } else {
            salePill
        }

        if tier != .none {
            Text(tier.rawValue)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tierTint.opacity(0.15))
                .foregroundStyle(tierTint)
                .clipShape(Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }

        if method != .unset {
            Text(method.rawValue)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(methodTint.opacity(0.14))
                .foregroundStyle(methodTint)
                .clipShape(Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// 账号库与家庭组里同一 Apple ID 填写不一致时，选择以哪个为准
struct AppleIDConflictCard: View {
    @EnvironmentObject private var store: VaultStore
    let conflicts: [AppleIDConflict]

    private func shown(_ option: AppleIDConflict.Option, _ field: AppleIDSyncField) -> String {
        let secret = field == .password || field == .securityQuestions
        return secret && store.hideSecrets ? "••••••••" : option.display
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("账号库与家庭组信息不一致", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text("选择正确的一个，会写入所有位置。之后任意一处修改都会自动同步。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            ForEach(conflicts) { conflict in
                Divider()
                HStack {
                    Text(conflict.field.rawValue)
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if store.hideSecrets && (conflict.field == .password || conflict.field == .securityQuestions) {
                        Button("显示内容") { store.hideSecrets = false }
                            .font(.caption2)
                    }
                }
                ForEach(conflict.options) { option in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shown(option, conflict.field))
                                .font(.system(.subheadline, design: .monospaced))
                            Text(option.sources.joined(separator: "、"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button("用这个") {
                            store.resolveAppleIDConflict(conflict.field, using: option)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// 邮箱订阅到期时间编辑器（支持手输、日历挑选与快捷延月）
struct SubscriptionExpiryEditor: View {
    @Binding var expiry: String
    var compact: Bool = false
    var placeholder = "订阅到期(如 2026/12/31 或 1231)"

    @State private var showCalendar = false

    private var cleanExpiry: String {
        expiry.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var calendarBinding: Binding<Date> {
        Binding(
            get: { ExpiryDateHelper.parse(cleanExpiry).date ?? Date() },
            set: { newDate in
                expiry = ExpiryDateHelper.formatPickerDate(newDate)
                withAnimation(.easeOut(duration: 0.18)) {
                    showCalendar = false
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            HStack(spacing: 8) {
                TextField(placeholder, text: $expiry)
                    .font(compact ? .system(.caption, design: .monospaced) : .system(.subheadline, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, compact ? 8 : 10)
                    .padding(.vertical, compact ? 6 : 8)
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(.separator).opacity(0.45), lineWidth: 0.7)
                    )

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showCalendar.toggle()
                    }
                } label: {
                    Image(systemName: showCalendar ? "calendar.badge.checkmark" : "calendar")
                        .font(.subheadline)
                        .padding(.horizontal, 9)
                        .padding(.vertical, compact ? 6 : 8)
                        .background(showCalendar ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill))
                        .foregroundStyle(showCalendar ? Color.accentColor : Color.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("通过日历选择订阅到期日")
            }

            HStack(spacing: 6) {
                quickExtendButton("+1月", months: 1)
                quickExtendButton("+3月", months: 3)
                quickExtendButton("+1年", months: 12)

                if !cleanExpiry.isEmpty {
                    Button("清除") {
                        expiry = ""
                    }
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.red.opacity(0.12))
                    .foregroundStyle(.red)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                if !cleanExpiry.isEmpty {
                    RenewableExpiryBadge(raw: cleanExpiry) {
                        expiry = ExpiryDateHelper.renewFromToday(cleanExpiry, addingMonths: 1)
                    }
                }
            }

            if showCalendar {
                DatePicker(
                    "选择到期日期",
                    selection: calendarBinding,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func quickExtendButton(_ title: String, months: Int) -> some View {
        Button(title) {
            expiry = ExpiryDateHelper.renewFromToday(cleanExpiry, addingMonths: months)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Color.accentColor.opacity(0.12))
        .foregroundStyle(Color.accentColor)
        .clipShape(Capsule())
        .buttonStyle(.plain)
    }
}

/// 谷歌邮箱「订阅优惠资格」标签，点按弹出菜单选择
struct OfferEligibilityPill: View {
    let offer: EmailOfferEligibility
    let onSelect: (EmailOfferEligibility) -> Void

    private var tint: Color {
        switch offer {
        case .unset, .ineligible: return .secondary
        case .oneMonth: return .teal
        case .threeMonths: return .green
        }
    }

    var body: some View {
        Menu {
            Picker("订阅优惠资格", selection: Binding(get: { offer }, set: onSelect)) {
                ForEach(EmailOfferEligibility.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: offer == .ineligible ? "nosign" : "gift.fill")
                    .font(.system(size: 9, weight: .semibold))
                Text(offer == .unset ? "优惠资格" : offer.rawValue)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(0.7)
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14))
            .foregroundStyle(tint)
            .clipShape(Capsule())
            .fixedSize(horizontal: true, vertical: false)
        }
        .macInlineMenu()
        .accessibilityLabel("订阅优惠资格：\(offer.rawValue)")
    }
}

/// 家庭组 / 关系树里的谷歌邮箱：一行显示优惠资格与养号状态，点「养号」就地展开完整操作
struct GoogleEmailQuickRow: View {
    @EnvironmentObject private var store: VaultStore
    let email: String

    @State private var isExpanded = false

    var body: some View {
        if let record = store.findGoogleEmail(byEmail: email) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    nurturePill(record)
                    OfferEligibilityPill(offer: record.offerEligibility) { offer in
                        store.setOfferEligibility(accountID: record.id, offer)
                    }
                    Spacer(minLength: 0)
                }
                if isExpanded {
                    NurtureSection(record: record, subscriptions: store.appSubscriptions(forEmail: record.email))
                }
            }
        }
    }

    private func nurturePill(_ record: AccountRecord) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let info = Cooldown72hHelper.evaluate(endAt: record.nurtureEndAt, now: context.date)
                let tint: Color = info.state == .counting ? .orange : (info.state == .ready ? .green : .accentColor)
                HStack(spacing: 3) {
                    Image(systemName: info.state == .ready ? "checkmark.circle.fill" : "timer")
                        .font(.system(size: 9, weight: .semibold))
                    Text(nurtureTitle(info, device: record.nurtureDevice))
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint.opacity(0.14))
                .foregroundStyle(tint)
                .clipShape(Capsule())
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(isExpanded ? "收起养号设置" : "展开养号设置")
    }

    private func nurtureTitle(_ info: Cooldown72hInfo, device: NurtureDevice?) -> String {
        let status: String
        switch info.state {
        case .idle: status = "72h 养号"
        case .counting: status = "养号 \(info.countdownText)"
        case .ready: status = "养号完成"
        }
        return device.map { "\(status) · \($0.rawValue)" } ?? status
    }
}

/// 谷歌邮箱养号区：72h 倒计时 + 设备单选 + 养号 App（默认跟随订阅 App）
struct NurtureSection: View {
    @EnvironmentObject private var store: VaultStore
    let record: AccountRecord
    let subscriptions: [EmailAppSubscription]

    private var apps: [SubscribedApp] {
        record.effectiveNurtureApps(subscriptions: subscriptions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "iphone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("养号设备")
                ForEach(NurtureDevice.allCases) { device in
                    deviceChip(device)
                }
                Spacer(minLength: 4)
                appMenu
            }

            AppleCooldown72hBar(
                endAt: record.nurtureEndAt,
                wording: .nurture,
                onStartOrReset: { store.startOrResetNurture72h(accountID: record.id) },
                onClear: { store.clearNurture72h(accountID: record.id) },
                onAdjust: { h in store.adjustNurture72h(accountID: record.id, byHours: h) }
            )
        }
    }

    private func deviceChip(_ device: NurtureDevice) -> some View {
        let isSelected = record.nurtureDevice == device
        return Button {
            store.setNurtureDevice(accountID: record.id, device: isSelected ? nil : device)
        } label: {
            Text(device.rawValue)
                .font(.caption2.weight(isSelected ? .bold : .medium))
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 20)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(isSelected ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemGroupedBackground))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("iPhone \(device.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var appMenu: some View {
        Menu {
            Button {
                store.setNurtureApps(accountID: record.id, apps: [])
            } label: {
                Label("跟随订阅 App", systemImage: record.nurtureApps.isEmpty ? "checkmark" : "arrow.triangle.2.circlepath")
            }
            Section("手动指定") {
                ForEach(SubscribedApp.allCases) { app in
                    Button {
                        toggle(app)
                    } label: {
                        Label(app.rawValue, systemImage: apps.contains(app) ? "checkmark" : app.symbolName)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                if apps.isEmpty {
                    Text("养号 App")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(apps.prefix(3)) { app in
                        SubscribedAppIconView(app: app, size: 20, cornerRadius: 5)
                    }
                    if apps.count > 3 {
                        Text("+\(apps.count - 3)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .macInlineMenu()
        .accessibilityLabel("养号 App：\(apps.isEmpty ? "未设置" : SubscribedApp.joined(apps))")
    }

    /// 从当前显示的 App（可能来自订阅）开始增减，之后改为手动指定
    private func toggle(_ app: SubscribedApp) {
        var next = apps
        if let idx = next.firstIndex(of: app) { next.remove(at: idx) } else { next.append(app) }
        store.setNurtureApps(accountID: record.id, apps: next)
    }
}
