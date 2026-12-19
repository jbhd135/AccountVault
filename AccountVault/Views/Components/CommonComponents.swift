import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static var xlsxSpreadsheet: UTType {
        UTType(filenameExtension: "xlsx") ?? .data
    }
}

struct ExportBinaryDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.xlsxSpreadsheet, .commaSeparatedText, .plainText, .json, .data]
    }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct FilterChipButton: View {
    let title: String
    let isSelected: Bool
    var count: Int? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if let count {
                    Text("\(count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(isSelected ? Color.white.opacity(0.25) : Color.primary.opacity(0.07)))
                }
            }
            .font(.footnote.weight(isSelected ? .semibold : .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
            )
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.75))
            .overlay(
                Capsule().strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.6)
            )
            .animation(.easeOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(PressableStyle())
    }
}

struct FamilyPlanBadge: View {
    let plan: FamilyPlanType

    var body: some View {
        let color = VaultTheme.tint(for: plan)
        Text(plan.displayName)
            .font(.system(.caption2, design: .rounded).weight(.heavy))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(
                    LinearGradient(colors: [color.opacity(0.22), color.opacity(0.12)], startPoint: .leading, endPoint: .trailing)
                )
            )
            .foregroundStyle(color)
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct StatusPill: View {
    let status: AccountStatus

    var body: some View {
        TagPill(text: status.rawValue, tint: VaultTheme.tint(for: status))
    }
}

struct ExpiryBadgeView: View {
    let raw: String

    var body: some View {
        let info = ExpiryDateHelper.parse(raw)
        let color: Color = {
            switch info.status {
            case .expired: return .red
            case .soon: return .orange
            case .ok, .none: return .secondary
            }
        }()
        let isMutedEmpty = (info.status == .none && raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        Text(info.badgeText)
            .font(.caption2.monospaced().weight(info.status == .ok || info.status == .none ? .regular : .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(isMutedEmpty ? 0.08 : (info.status == .ok || info.status == .none ? 0.12 : 0.16)))
            .foregroundStyle(isMutedEmpty ? Color(.tertiaryLabel) : color)
            .clipShape(Capsule())
            .lineLimit(1)
    }
}

/// 可点按的到期日期标签：每点一下顺延 1 个月（未设 / 已过期则从今天起算），可在提示条中撤销
struct RenewableExpiryBadge: View {
    let raw: String
    let onRenew: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            onRenew()
        } label: {
            HStack(spacing: 3) {
                ExpiryBadgeView(raw: raw)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor.opacity(0.75))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.increase, trigger: taps)
        .accessibilityHint("点按续期 1 个月")
    }
}

struct CopyableTextFieldRow: View {
    let placeholder: String
    @Binding var text: String
    let copyLabel: String
    let onCopy: (String, String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
                .font(.system(.subheadline, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(.separator).opacity(0.5), lineWidth: 0.8)
                )

            Button("复制") {
                onCopy(text, copyLabel)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
            .foregroundStyle(Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(.separator).opacity(0.5), lineWidth: 0.8)
            )
            .buttonStyle(.plain)
        }
    }
}

struct ToastBannerView: View {
    let message: String
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let actionTitle, let onAction {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, actionTitle == nil ? 18 : 8)
        .padding(.vertical, 11)
        .foregroundStyle(Color.white)
        .background(
            Capsule().fill(Color(white: 0.12).opacity(0.94))
        )
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        .padding(.horizontal, 20)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct LockScreenOverlayView: View {
    var errorMessage: String? = nil
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer()
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: 104, height: 104)
                    .background(Circle().fill(Color.accentColor.opacity(0.12)))

                VStack(spacing: 6) {
                    Text("账号保险箱已锁定")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text("使用 Face ID 或设备密码解锁")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let errorMessage, !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                }
                Spacer()

                Button(action: onUnlock) {
                    Label("解锁", systemImage: "faceid")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
            }
            .frame(maxWidth: 420)
        }
    }
}

/// 72h 倒计时条的文案，限购与养号共用同一个控件
struct Cooldown72hWording {
    let idleTitle: String
    let countingPrefix: String
    let countingSuffix: String
    let readyTitle: String
    let readySuffix: String
    var resetTitle = "重置72h"
    /// 倒计时显示天数（养号 7 天）
    var showDays = false
    var adjustSteps = [-12, -1, 1, 12]

    static let purchase = Cooldown72hWording(
        idleTitle: "开启 72h 限购倒计时", countingPrefix: "限购倒计时", countingSuffix: "开放购买",
        readyTitle: "72h 已开放 · 可购买", readySuffix: "解锁"
    )
    static let nurture = Cooldown72hWording(
        idleTitle: "开启 7 天养号倒计时", countingPrefix: "养号", countingSuffix: "养号完成",
        readyTitle: "7 天养号已完成", readySuffix: "完成",
        resetTitle: "重新养号", showDays: true, adjustSteps: [-24, -1, 1, 24]
    )
}

struct AppleCooldown72hBar: View {
    let endAt: Date?
    var wording: Cooldown72hWording = .purchase
    var hideWhenIdle: Bool = false
    let onStartOrReset: () -> Void
    let onClear: () -> Void
    var onAdjust: ((Int) -> Void)? = nil

    @State private var showingAdjust = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let info = Cooldown72hHelper.evaluate(endAt: endAt, now: context.date, showDays: wording.showDays)
            switch info.state {
            case .idle:
                if hideWhenIdle {
                    EmptyView()
                } else {
                    Button(action: onStartOrReset) {
                        HStack(spacing: 6) {
                            Image(systemName: "timer")
                                .font(.caption.weight(.semibold))
                            Text(wording.idleTitle)
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("点击计时")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.accentColor.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

            case .counting:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "hourglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(wording.countingPrefix) \(info.countdownText)")
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundStyle(Color.orange)
                                .monospacedDigit()
                            Text("\(info.unlockTimeText) \(wording.countingSuffix)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if onAdjust != nil {
                            adjustToggle(tint: .orange)
                        }
                        Button("重置", action: onStartOrReset)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.16))
                            .foregroundStyle(Color.orange)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .buttonStyle(.plain)

                        clearButton
                    }

                    if showingAdjust, let onAdjust {
                        adjustRow(tint: .orange, onAdjust: onAdjust)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))

            case .ready:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(wording.readyTitle)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.green)
                            Text("已于 \(info.unlockTimeText) \(wording.readySuffix)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if onAdjust != nil {
                            adjustToggle(tint: .green)
                        }
                        Button(wording.resetTitle, action: onStartOrReset)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.16))
                            .foregroundStyle(Color.green)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .buttonStyle(.plain)

                        clearButton
                    }

                    if showingAdjust, let onAdjust {
                        adjustRow(tint: .green, onAdjust: onAdjust)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.green.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var clearButton: some View {
        Button(action: onClear) {
            Image(systemName: "xmark")
                .font(.caption2.weight(.semibold))
                .padding(5)
                .background(Color(.tertiarySystemFill))
                .foregroundStyle(.secondary)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("清除倒计时")
    }

    private func adjustToggle(tint: Color) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) {
                showingAdjust.toggle()
            }
        } label: {
            Image(systemName: "plusminus")
                .font(.caption2.weight(.semibold))
                .padding(5)
                .background(showingAdjust ? tint : tint.opacity(0.16))
                .foregroundStyle(showingAdjust ? Color.white : tint)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("微调倒计时")
    }

    private func adjustRow(tint: Color, onAdjust: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(wording.adjustSteps, id: \.self) { hours in
                let step = abs(hours) % 24 == 0 ? "\(abs(hours) / 24)天" : "\(abs(hours))h"
                let title = (hours > 0 ? "+" : "-") + step
                Button(title) {
                    onAdjust(hours)
                }
                .font(.caption2.monospacedDigit().weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Color(.secondarySystemGroupedBackground))
                .foregroundStyle(tint)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .buttonStyle(.plain)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

// MARK: - 回到顶部

private struct ScrollToTopSignalKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// 再点一次当前底部标签时加 1，所在页面的 `TopScrollView` 会滚回顶部
    var scrollToTopSignal: Int {
        get { self[ScrollToTopSignalKey.self] }
        set { self[ScrollToTopSignalKey.self] = newValue }
    }
}

private struct TopOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 可回到顶部的纵向滚动区：再点底部标签，或点下滑后出现的「↑」按钮
struct TopScrollView<Content: View>: View {
    @Environment(\.scrollToTopSignal) private var signal
    @ViewBuilder let content: () -> Content
    @State private var showButton = false
    private let topID = "__scroll_top__"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id(topID)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: TopOffsetKey.self, value: g.frame(in: .named(topID)).minY)
                        })
                    content()
                }
            }
            .coordinateSpace(name: topID)
            .onPreferenceChange(TopOffsetKey.self) { offset in
                let show = offset < -600
                if show != showButton {
                    withAnimation(.easeInOut(duration: 0.2)) { showButton = show }
                }
            }
            .onChange(of: signal) { _, _ in
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(topID, anchor: .top) }
            }
            .overlay(alignment: .bottomTrailing) {
                if showButton {
                    Button {
                        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(topID, anchor: .top) }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.headline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().stroke(Color(.separator).opacity(0.4), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 16)
                    .padding(.bottom, 16)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("回到顶部")
                }
            }
        }
    }
}

/// 卡片列表：iPhone 保持单列；Mac 窗口变宽时自动分成多列
struct CardColumns<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if targetEnvironment(macCatalyst)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 370), spacing: 12, alignment: .top)], spacing: 12, content: content)
        #else
        content()
        #endif
    }
}

extension View {
    /// Mac 上默认弹窗很小，录入 / 详情类弹窗改用整页尺寸；iPhone 不受影响
    @ViewBuilder
    func macLargeSheet() -> some View {
        #if targetEnvironment(macCatalyst)
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Mac 默认用系统按钮画菜单，会丢掉自定义标签样式并把图标放大；改为按标签原样显示
    @ViewBuilder
    func macInlineMenu() -> some View {
        #if targetEnvironment(macCatalyst)
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #else
        self
        #endif
    }
}
