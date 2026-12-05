import SwiftUI

/// 家庭组角色语义颜色与徽章
struct FamilyRoleBadge: View {
    let role: FamilyRoleKind
    var customLabel: String? = nil

    static func tint(for role: FamilyRoleKind) -> Color {
        switch role {
        case .appleID: return .green
        case .master: return .orange
        case .member: return .blue
        }
    }

    private var iconName: String {
        switch role {
        case .appleID: return "apple.logo"
        case .master: return "person.badge.shield.checkmark.fill"
        case .member: return "person.fill"
        }
    }

    var body: some View {
        let tint = Self.tint(for: role)
        HStack(spacing: 3) {
            Image(systemName: iconName)
                .imageScale(.small)
            Text(customLabel ?? role.rawValue)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.14))
        .foregroundStyle(tint)
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 唯一「订阅会员号」皇冠徽章（第 2~7 行中有且仅有一个，母号或子号均可担任）
struct SubscriberMemberBadge: View {
    var size: CGFloat = 19

    var body: some View {
        Image(systemName: "crown.fill")
            .font(.system(size: size * 0.52, weight: .bold))
            .frame(width: size, height: size)
            .background(Color.yellow.opacity(0.24))
            .foregroundStyle(Color(red: 0.80, green: 0.48, blue: 0.0))
            .clipShape(RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                    .stroke(Color.orange.opacity(0.55), lineWidth: 0.7)
            )
            .accessibilityLabel("订阅会员号")
    }
}

/// 车位占用与到期健康度圆点指示器
struct SlotOccupancyDotsView: View {
    let group: FamilyGroup

    var body: some View {
        let total = group.effectiveMaxSlots
        HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { idx in
                if idx < group.members.count,
                   !group.members[idx].email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let status = ExpiryDateHelper.parse(group.members[idx].expiry).status
                    let dotColor: Color = {
                        switch status {
                        case .expired: return .red
                        case .soon: return .orange
                        case .ok, .none: return .blue
                        }
                    }()
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7.5, height: 7.5)
                } else {
                    Circle()
                        .strokeBorder(Color(.tertiaryLabel), lineWidth: 1.2)
                        .frame(width: 7.5, height: 7.5)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("已占 \(group.filledCount) / \(group.effectiveMaxSlots) 个车位")
    }
}

// MARK: - Tree Connectors

/// 树形布局尺寸常量
enum TreeMetrics {
    /// 每一级缩进宽度（连线所在的槽宽）
    static let indent: CGFloat = 18
    /// 竖线相对于槽左侧的 x 位置
    static let stemX: CGFloat = 8
    /// 兄弟节点之间的间距（放进行内 padding，保证竖线连续）
    static let rowGap: CGFloat = 6
}

/// 树枝连线：从行顶部竖直下行，在 nodeY 处圆角转向右侧节点；非末节点继续下行到行底部
struct TreeBranchShape: Shape {
    var isLast: Bool
    var stemX: CGFloat
    var nodeY: CGFloat
    var endX: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r: CGFloat = 6
        let y = min(nodeY, rect.height)
        let bendStart = max(0, y - r)

        p.move(to: CGPoint(x: stemX, y: 0))
        p.addLine(to: CGPoint(x: stemX, y: bendStart))
        p.addQuadCurve(to: CGPoint(x: stemX + r, y: y), control: CGPoint(x: stemX, y: y))
        p.addLine(to: CGPoint(x: endX, y: y))

        if !isLast {
            p.move(to: CGPoint(x: stemX, y: bendStart))
            p.addLine(to: CGPoint(x: stemX, y: rect.height))
        }
        return p
    }
}

extension View {
    /// 给一行树节点挂上左侧连线。
    /// 连线画在 background 中，尺寸永远等于该行内容尺寸，不依赖外层（ScrollView/LazyVStack）给出的高度。
    /// - Parameters:
    ///   - isLast: 是否为最后一个兄弟节点（是则竖线止于本节点，不再向下延伸）
    ///   - nodeY: 连线拐向节点的纵向位置（从本行顶部算起，含 rowGap）
    func treeBranch(isLast: Bool, color: Color, nodeY: CGFloat) -> some View {
        self
            .padding(.leading, TreeMetrics.indent)
            .background(alignment: .topLeading) {
                TreeBranchShape(
                    isLast: isLast,
                    stemX: TreeMetrics.stemX,
                    nodeY: nodeY,
                    endX: TreeMetrics.indent - 2
                )
                .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
            }
    }
}

/// 轻量层级图例条（可关闭，关闭后不再显示）
struct HierarchyTreeLegendStrip: View {
    @AppStorage("ui.hierarchyLegendDismissed") private var dismissed = false

    var body: some View {
        if !dismissed {
            HStack(spacing: 6) {
                FamilyRoleBadge(role: .appleID)
                Image(systemName: "arrow.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                FamilyRoleBadge(role: .master)
                Image(systemName: "arrow.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                FamilyRoleBadge(role: .member)
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    SubscriberMemberBadge(size: 16)
                    Text("同图标=订阅号")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        dismissed = true
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("不再显示图例")
            }
            .padding(.horizontal, 4)
        }
    }
}
