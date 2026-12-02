import SwiftUI

struct TOTPListView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var searchText = ""

    private var filteredItems: [(id: String, title: String, subtitle: String, secret: String)] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = store.totpSources
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if filteredItems.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "checkmark.shield")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.secondary)
                                Text("暂无 2FA 动态验证码")
                                    .font(.headline)
                                Text("在「导入」粘贴带 2FA 密钥或 2fa.live 链接的邮箱账号后，这里会自动离线计算 6 位实时验证码")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                            .padding(.horizontal, 20)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        } else {
                            ForEach(filteredItems, id: \.id) { item in
                                if let totp = TOTPGenerator.generate(secret: item.secret, at: context.date) {
                                    totpCard(item: item, totp: totp)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("2FA 动态验证码")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "筛选 2FA 邮箱...")
        }
    }

    private func totpCard(item: (id: String, title: String, subtitle: String, secret: String), totp: TOTPResult) -> some View {
        let urgent = totp.remaining <= 5
        let progress = CGFloat(totp.remaining) / CGFloat(totp.period)
        let accent: Color = urgent ? Color.red : Color.accentColor

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                ZStack {
                    Circle()
                        .stroke(Color(.tertiarySystemFill), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.3), value: totp.remaining)
                    Text("\(totp.remaining)")
                        .font(.caption2.monospacedDigit().weight(urgent ? .bold : .medium))
                        .foregroundStyle(urgent ? Color.red : Color.secondary)
                }
                .frame(width: 34, height: 34)
            }

            HStack(alignment: .bottom) {
                Text(totp.formatted)
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                    .monospacedDigit()

                Spacer()

                HStack(spacing: 6) {
                    Button("复制2fa链接") {
                        store.copy(TOTPGenerator.build2faLiveURL(item.secret), label: "2fa.live链接")
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("复制密钥") {
                        store.copy(TOTPGenerator.formatGrouped(item.secret), label: "2FA密钥")
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {
            store.copy(totp.code, label: "2FA 验证码 \(totp.code)")
        }
    }
}
