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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.clear : Color(.separator).opacity(0.28), lineWidth: 0.7)
                )
        }
        .buttonStyle(.plain)
    }
}

struct FamilyPlanBadge: View {
    let plan: FamilyPlanType

    private var color: Color {
        switch plan {
        case .fiveX: return .blue
        case .twentyX: return .purple
        case .pro: return .orange
        }
    }

    var body: some View {
        Text(plan.displayName)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.16))
            .foregroundStyle(color)
            .clipShape(Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct StatusPill: View {
    let status: AccountStatus

    private var color: Color {
        switch status {
        case .normal: return .green
        case .used, .backup: return .blue
        case .locked, .disabled: return .red
        }
    }

    var body: some View {
        Text(status.rawValue)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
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

    var body: some View {
        Text(message)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.92))
            .foregroundStyle(Color(.systemBackground))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct LockScreenOverlayView: View {
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "faceid")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.accentColor)
                    .padding(18)
                    .background(Color.accentColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 22))

                VStack(spacing: 6) {
                    Text("账号保险箱已锁定")
                        .font(.headline)
                    Text("请验证 Face ID 或设备密码以查看账号与 2FA")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Button(action: onUnlock) {
                    Label("解锁账号保险箱", systemImage: "lock.open.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(24)
            .frame(maxWidth: 300)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .shadow(color: .black.opacity(0.15), radius: 20, y: 10)
        }
    }
}

struct AppleCooldown72hBar: View {
    let endAt: Date?
    var hideWhenIdle: Bool = false
    let onStartOrReset: () -> Void
    let onClear: () -> Void
    var onAdjust: ((Int) -> Void)? = nil

    @State private var showingAdjust = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let info = Cooldown72hHelper.evaluate(endAt: endAt, now: context.date)
            switch info.state {
            case .idle:
                if hideWhenIdle {
                    EmptyView()
                } else {
                    Button(action: onStartOrReset) {
                        HStack(spacing: 6) {
                            Image(systemName: "timer")
                                .font(.caption.weight(.semibold))
                            Text("开启 72h 限购倒计时")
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
                            Text("限购倒计时 \(info.countdownText)")
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundStyle(Color.orange)
                                .monospacedDigit()
                            Text("\(info.unlockTimeText) 开放购买")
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
                            Text("72h 已开放 · 可购买")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.green)
                            Text("已于 \(info.unlockTimeText) 解锁")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if onAdjust != nil {
                            adjustToggle(tint: .green)
                        }
                        Button("重置72h", action: onStartOrReset)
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
            ForEach([-12, -1, 1, 12], id: \.self) { hours in
                let title = hours > 0 ? "+\(hours)h" : "\(hours)h"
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
