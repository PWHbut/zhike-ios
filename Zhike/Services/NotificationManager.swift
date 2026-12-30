import Foundation
import UIKit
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

    /// 可实际送达提醒的权限状态（授权/静默授权/临时授权）。
    static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    /// 上课前本地通知（提前分钟数由设置决定，默认 15 分钟）。
    /// 触发时刻已过则不排。
    static func scheduleClassReminder(course: Course, start: Date, minutesBefore: Int = 15) async {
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
        try? await UNUserNotificationCenter.current().add(req)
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

    static func statusText(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "已授权"
        case .provisional: return "已授权（静默送达）"
        case .ephemeral: return "已临时授权"
        case .denied: return "未授权（系统设置中已关闭）"
        case .notDetermined: return "尚未决定"
        @unknown default: return "未知"
        }
    }

    /// 一键跳转系统设置中知课的通知设置页。
    @MainActor
    static func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    static func cancelAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
