import SwiftUI

struct TOTPListView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var searchText = ""

    private func filteredItems() -> [(id: String, title: String, subtitle: String, secret: String)] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = store.totpSources
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    var body: some View {
        let items = filteredItems()

        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if items.isEmpty {
                        EmptyStateView(
                            systemImage: "lock.rotation",
                            title: store.totpSources.isEmpty ? "还没有 2FA 验证码" : "没有匹配的账号",
                            message: store.totpSources.isEmpty
                                ? "导入带 2FA 密钥或 2fa.live 链接的邮箱后，这里会离线实时生成 6 位验证码"
                                : "换个关键词试试"
                        )
                    } else {
                        ForEach(items, id: \.id) { item in
                            TOTPCodeCard(
                                title: item.title,
                                subtitle: item.subtitle,
                                secret: item.secret,
                                onCopyCode: { code in store.copy(code, label: "验证码 \(code)") },
                                onCopyLink: { store.copy(TOTPGenerator.build2faLiveURL(item.secret), label: "2fa.live 链接") },
                                onCopySecret: { store.copy(TOTPGenerator.formatGrouped(item.secret), label: "2FA 密钥") }
                            )
                        }

                        Text("点卡片复制当前验证码 · 长按复制链接或密钥")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, VaultTheme.pagePadding)
                .padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("验证码")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "筛选邮箱")
        }
    }
}

private struct TOTPCodeCard: View {
    let title: String
    let subtitle: String
    let secret: String
    let onCopyCode: (String) -> Void
    let onCopyLink: () -> Void
    let onCopySecret: () -> Void

    var body: some View {
        // Each card ticks on its own, so the list itself never re-renders every second.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let totp = TOTPGenerator.generate(secret: secret, at: context.date) {
                let next = TOTPGenerator.generate(secret: secret, at: context.date.addingTimeInterval(TimeInterval(totp.period)))
                let urgent = totp.remaining <= 5
                let provider = RegionHelper.emailProvider(for: title)

                Button {
                    onCopyCode(totp.code)
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            MonogramAvatar(text: String(provider.prefix(1)), tint: VaultTheme.tint(forProvider: provider), size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            CountdownRing(remaining: totp.remaining, period: totp.period, size: 30)
                        }

                        HStack(alignment: .lastTextBaseline) {
                            Text(totp.formatted)
                                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(urgent ? Color.red : Color.primary)
                                .contentTransition(.numericText())
                                .animation(.snappy, value: totp.code)

                            Spacer()

                            if urgent, let next {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text("下一个")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(next.formatted)
                                        .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .transition(.opacity)
                            } else {
                                Label("复制", systemImage: "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .vaultCard(padding: 14, radius: 20, highlighted: urgent)
                }
                .buttonStyle(PressableStyle())
                .contextMenu {
                    Button {
                        onCopyCode(totp.code)
                    } label: {
                        Label("复制当前验证码", systemImage: "doc.on.doc")
                    }
                    if let next {
                        Button {
                            onCopyCode(next.code)
                        } label: {
                            Label("复制下一个验证码（\(next.formatted)）", systemImage: "forward")
                        }
                    }
                    Button(action: onCopyLink) {
                        Label("复制 2fa.live 链接", systemImage: "link")
                    }
                    Button(action: onCopySecret) {
                        Label("复制密钥", systemImage: "key")
                    }
                }
            }
        }
    }
}
