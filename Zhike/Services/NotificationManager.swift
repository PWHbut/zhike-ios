import Foundation
import UserNotifications

enum NotificationManager {
    /// 上课提醒通知的 identifier 前缀，便于只取消这一类、不误伤其他通知。
    static let classReminderPrefix = "class-"

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .badge, .sound])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// 上课前本地通知（提前分钟数由设置决定，默认 15 分钟）。
    /// 触发时刻已过则不排。
    static func scheduleClassReminder(course: Course, start: Date, minutesBefore: Int = 15) {
        let fire = start.addingTimeInterval(TimeInterval(-max(0, minutesBefore) * 60))
        guard fire > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "即将上课：\(course.name)"
        content.body = [course.room, course.teacher]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        content.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(
            identifier: "\(classReminderPrefix)\(course.id)-\(Int(start.timeIntervalSince1970))",
            content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req)
    }

    /// 只取消上课提醒（关开关/重排前调用），不动其他通知。
    static func cancelClassReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map { $0.identifier }
            .filter { $0.hasPrefix(classReminderPrefix) }
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    static func cancelAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
