import Foundation
import UserNotifications

/// 正在养号的谷歌邮箱，结束时发通知
struct NurtureNotice: Equatable {
    let recordID: UUID
    let email: String
    let device: String?
    let endAt: Date
}

/// 临期提醒的本地系统通知调度（纯本地，不依赖服务器）
enum ReminderNotificationScheduler {
    static let identifierPrefix = "av.renewal.digest."
    static let nurturePrefix = "av.nurture.done."

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    /// 重新排程全部每日摘要通知，并刷新 App 图标角标
    static func reschedule(items: [ExpiryReminderItem], nurtures: [NurtureNotice] = [], settings: VaultSettings, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()

        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) || $0.hasPrefix(nurturePrefix) }
        if !ours.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ours)
        }

        let status = await center.notificationSettings().authorizationStatus
        let authorized = status == .authorized || status == .provisional || status == .ephemeral
        let actionCount = items.filter(\.needsAction).count

        guard authorized else { return }
        try? await center.setBadgeCount(settings.remindersEnabled ? actionCount : 0)
        guard settings.remindersEnabled else { return }

        for n in nurtures where n.endAt > now {
            let content = UNMutableNotificationContent()
            content.title = "养号完成"
            content.body = "\(n.email) 已养满 7 天" + (n.device.map { "（\($0)）" } ?? "") + "，可以开始使用了"
            content.sound = .default
            content.threadIdentifier = "nurture"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, n.endAt.timeIntervalSince(now)), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: nurturePrefix + n.recordID.uuidString, content: content, trigger: trigger))
        }

        let calendar = Calendar.current
        let digests = ExpiryReminderEngine.dailyDigests(items: items, now: now)
        for digest in digests {
            var comps = calendar.dateComponents([.year, .month, .day], from: digest.day)
            comps.hour = settings.reminderHour
            comps.minute = settings.reminderMinute
            guard let fireDate = calendar.date(from: comps), fireDate > now else { continue }

            let text = ExpiryReminderEngine.digestText(day: digest.day, autoRenewal: digest.autoRenewal, email: digest.email)
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.sound = .default
            // 角标：当天需要处理的数量（已进入提醒期或已过期）
            let badgeCount = items.filter { calendar.startOfDay(for: $0.notifyDate) <= digest.day }.count
            content.badge = NSNumber(value: badgeCount)
            content.threadIdentifier = "renewal"

            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let dayKey = String(format: "%04d%02d%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
            let request = UNNotificationRequest(identifier: identifierPrefix + dayKey, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }
}
