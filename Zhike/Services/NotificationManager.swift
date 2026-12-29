import Foundation
import UserNotifications

enum NotificationManager {
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .badge, .sound])) ?? false
    }

    /// 上课前本地通知（提前分钟数由设置决定，默认 15 分钟）。
    static func scheduleClassReminder(course: Course, start: Date, minutesBefore: Int = 15) {
        let content = UNMutableNotificationContent()
        content.title = "即将上课：\(course.name)"
        content.body = "\(course.room) · \(course.teacher)"
        content.sound = .default
        let fire = start.addingTimeInterval(TimeInterval(-minutesBefore * 60))
        guard fire > Date() else { return }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: "class-\(course.id)-\(Int(start.timeIntervalSince1970))",
                                        content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req)
    }

    static func cancelAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
