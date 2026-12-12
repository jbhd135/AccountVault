import Foundation
import UIKit
import UniformTypeIdentifiers

enum ClipboardHelper {
    static func copy(_ text: String, clearAfterSeconds: Int, localOnly: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var options: [UIPasteboard.OptionsKey: Any] = [:]
        if clearAfterSeconds > 0 {
            options[.expirationDate] = Date().addingTimeInterval(TimeInterval(clearAfterSeconds))
        }
        if localOnly {
            options[.localOnly] = true
        }
        #if targetEnvironment(macCatalyst)
        // nspasteboard.org 约定：让剪贴板历史类工具不要记录账号密码
        let item: [String: Any] = [UTType.utf8PlainText.identifier: trimmed, "org.nspasteboard.ConcealedType": Data()]
        UIPasteboard.general.setItems([item], options: options)
        if clearAfterSeconds > 0 {
            // macOS 不保证遵守过期时间，自己定时清空；期间复制过别的内容就不动
            let stamp = UIPasteboard.general.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(clearAfterSeconds)) {
                if UIPasteboard.general.changeCount == stamp { UIPasteboard.general.items = [] }
            }
        }
        #else
        UIPasteboard.general.setItems([[UTType.plainText.identifier: trimmed]], options: options)
        #endif

        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    /// Unified copy template requested by user:
    /// Email:
    /// 邮箱：...
    /// 密码：...
    /// 谷歌身份验证码获取地址（浏览器回车可获得）：https://2fa.live/tok/...
    /// (plus optional 辅助邮箱：...)
    /// Apple ID (no 2FA):
    /// 邮箱 / 密码 / 密保 / 出生日期 / 国家/地区
    static func formatStandardCopyText(for record: AccountRecord) -> String {
        var lines: [String] = [
            "邮箱：\(record.email)",
            "密码：\(record.password)"
        ]
        if record.type == .appleID {
            for q in record.securityQuestions where !q.answer.isEmpty {
                lines.append("\(q.label.isEmpty ? "密保" : q.label)：\(q.answer)")
            }
            if !record.birthday.isEmpty {
                lines.append("出生日期：\(record.birthday)")
            }
            if !record.region.isEmpty {
                lines.append("国家/地区：\(record.region)")
            }
        } else {
            lines.append("谷歌身份验证码获取地址（浏览器回车可获得）：\(TOTPGenerator.build2faLiveURL(record.effectiveTOTPSecret))")
            if !record.recoveryEmail.isEmpty {
                lines.append("辅助邮箱：\(record.recoveryEmail)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func formatMasterCopyText(for master: FamilyMasterAccount) -> String {
        let temp = AccountRecord(
            type: .email,
            email: master.email,
            password: master.password,
            recoveryEmail: master.recoveryEmail,
            totpSecret: master.totpSecret
        )
        return formatStandardCopyText(for: temp)
    }

    static func formatFamilyGroupExcelText(for group: FamilyGroup) -> String {
        var lines: [String] = []
        let row1 = [group.appleID.oneLineFormatted, group.name].filter { !$0.isEmpty }.joined(separator: "\t")
        if !row1.isEmpty { lines.append(row1) }

        let masterLeft = [group.masterAccount.email, group.masterAccount.password]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let row2 = [masterLeft, group.masterAccount.expiry].filter { !$0.isEmpty }.joined(separator: "\t")
        if !row2.isEmpty { lines.append(row2) }

        for member in group.members where !member.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let line = [member.email, member.expiry].filter { !$0.isEmpty }.joined(separator: "\t")
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
