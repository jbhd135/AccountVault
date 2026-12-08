import SwiftUI

// MARK: - Design tokens

enum VaultTheme {
    static let cardRadius: CGFloat = 20
    static let innerRadius: CGFloat = 14
    static let chipRadius: CGFloat = 9
    static let pagePadding: CGFloat = 16

    /// Layer colours used by family groups (kept from the original green / amber scheme).
    static let appleLayer = Color.green
    static let masterLayer = Color.orange

    static let codeFont = Font.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit()

    /// Stable brand-ish tint per mailbox provider, so rows are recognisable at a glance.
    static func tint(forProvider provider: String) -> Color {
        switch provider {
        case "Gmail": return Color(red: 0.86, green: 0.27, blue: 0.22)
        case "Outlook": return Color(red: 0.0, green: 0.47, blue: 0.83)
        case "iCloud": return Color(red: 0.25, green: 0.55, blue: 0.95)
        case "QQ": return Color(red: 0.07, green: 0.62, blue: 0.86)
        case "网易": return Color(red: 0.82, green: 0.13, blue: 0.20)
        case "Proton": return Color(red: 0.43, green: 0.29, blue: 0.85)
        case "Yahoo": return Color(red: 0.38, green: 0.0, blue: 0.82)
        default:
            let palette: [Color] = [.teal, .indigo, .mint, .pink, .brown, .cyan]
            let sum = provider.unicodeScalars.reduce(0) { $0 + Int($1.value) }
            return palette[sum % palette.count]
        }
    }

    static func tint(for status: AccountStatus) -> Color {
        switch status {
        case .normal: return .green
        case .used: return .blue
        case .backup: return .teal
        case .locked: return .red
        case .disabled: return .gray
        }
    }

    static func tint(for plan: FamilyPlanType) -> Color {
        switch plan {
        case .fiveX: return .blue
        case .twentyX: return .purple
        case .pro: return .orange
        }
    }
}

// MARK: - Card surface

struct VaultCardModifier: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat
    var highlighted: Bool

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(highlighted ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.06), lineWidth: highlighted ? 1.2 : 0.5)
            )
            .shadow(color: Color.black.opacity(0.045), radius: 12, x: 0, y: 4)
    }
}

extension View {
    func vaultCard(padding: CGFloat = 14, radius: CGFloat = VaultTheme.cardRadius, highlighted: Bool = false) -> some View {
        modifier(VaultCardModifier(padding: padding, radius: radius, highlighted: highlighted))
    }

    /// Standard row treatment for cards placed inside a `List`.
    func vaultListRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        self
            .listRowInsets(EdgeInsets(top: top, leading: VaultTheme.pagePadding, bottom: bottom, trailing: VaultTheme.pagePadding))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Subtle press feedback for custom tappable surfaces.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

// MARK: - Building blocks

/// Rounded-square avatar with a letter / emoji on a soft tint.
struct MonogramAvatar: View {
    let text: String
    let tint: Color
    var size: CGFloat = 42

    var body: some View {
        Text(text)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.20), tint.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .strokeBorder(tint.opacity(0.18), lineWidth: 0.5)
            )
    }
}

/// Small capsule label.
struct TagPill: View {
    let text: String
    var tint: Color = .secondary
    var systemImage: String? = nil
    var filled: Bool = true

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(Capsule().fill(tint.opacity(filled ? 0.13 : 0)))
        .overlay(Capsule().strokeBorder(tint.opacity(filled ? 0 : 0.35), lineWidth: 0.7))
        .fixedSize()
    }
}

/// Circular countdown used by every 2FA code.
struct CountdownRing: View {
    let remaining: Int
    let period: Int
    var size: CGFloat = 28
    var lineWidth: CGFloat = 3
    var showsNumber: Bool = true

    var body: some View {
        let urgent = remaining <= 5
        let tint: Color = urgent ? .red : .accentColor
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(remaining) / CGFloat(max(period, 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.9), value: remaining)
            if showsNumber {
                Text("\(remaining)")
                    .font(.system(size: size * 0.36, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(urgent ? Color.red : Color.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Live 2FA code chip (ticks every second on its own, so lists don't re-render as a whole).
struct LiveTOTPChip: View {
    let secret: String
    var compact: Bool = true
    let onCopy: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let totp = TOTPGenerator.generate(secret: secret, at: context.date) {
                Button(action: onCopy) {
                    HStack(spacing: 6) {
                        Text(totp.formatted)
                            .font(.system(compact ? .subheadline : .title3, design: .rounded).weight(.semibold).monospacedDigit())
                            .foregroundStyle(totp.remaining <= 5 ? Color.red : Color.accentColor)
                        CountdownRing(remaining: totp.remaining, period: totp.period, size: compact ? 18 : 24, lineWidth: 2.2, showsNumber: false)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill((totp.remaining <= 5 ? Color.red : Color.accentColor).opacity(0.10))
                    )
                }
                .buttonStyle(.borderless) // keeps the tap scoped to the chip when used inside a List row
                .accessibilityLabel("2FA 验证码 \(totp.code)，点按复制")
            }
        }
    }
}

/// Section title used above groups of cards.
struct SectionCaption: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Compact "metric" tile for list headers.
struct StatTile: View {
    let value: String
    let label: String
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.opacity(0.13)))
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(.headline, design: .rounded).monospacedDigit())
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

/// Friendly empty state.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 68, height: 68)
                .background(Circle().fill(Color.accentColor.opacity(0.10)))
            VStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if primaryTitle != nil || secondaryTitle != nil {
                HStack(spacing: 10) {
                    if let primaryTitle, let primaryAction {
                        Button(primaryTitle, action: primaryAction)
                            .buttonStyle(.borderedProminent)
                    }
                    if let secondaryTitle, let secondaryAction {
                        Button(secondaryTitle, action: secondaryAction)
                            .buttonStyle(.bordered)
                    }
                }
                .font(.subheadline.weight(.medium))
                .controlSize(.regular)
                .buttonBorderShape(.capsule)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
        .vaultCard(padding: 0)
    }
}

/// Shown over the app while it's in the app switcher (instead of a plain blur).
struct PrivacyShieldView: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("账号保险箱")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
            }
        }
    }
}
