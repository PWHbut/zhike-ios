import ActivityKit
import Foundation

/// 课程 Live Activity 的发起/更新/结束管理（仅主 App 使用，不进 Widget target）。
///
/// 调用时机（由主线集成）：课表同步/加载完成后、App 回到前台时调用
/// `startOrUpdate(courses:)`；退出登录、清空课表或用户关闭相关设置开关时调用 `endAll()`。
/// 注意 iOS 限制：本地发起 Live Activity 要求 App 处于前台，
/// 后台调用会抛错——本类一律静默吞掉，绝不崩溃、绝不弹窗打扰用户。
@MainActor
enum LiveActivityManager {
    /// 实时活动可用状态：区分系统已开启 / 用户在系统设置中关闭，
    /// 界面据此提示（灵动岛仅 iPhone 14 Pro 及以上，其余机型在锁屏显示）。
    static var isEnabledBySystem: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    static var statusText: String {
        isEnabledBySystem
            ? "已开启：灵动岛机型在灵动岛显示，其余机型在锁屏显示"
            : "系统设置中已关闭实时活动，请在「设置 → 知课 → 实时活动」中开启"
    }

    /// 下一节课提前多久开始展示 Live Activity（秒）。
    private static let leadTime: TimeInterval = 30 * 60

    /// 找到「正在上」或「30 分钟内即将开始」的课并展示/更新 Live Activity；
    /// 没有这样的课时结束现有 Activity（避免锁屏残留已结束课程）。
    /// 系统未开启 Live Activities（用户在设置中关闭）时直接返回。
    static func startOrUpdate(courses: [Course], now: Date = Date()) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        guard let target = targetCourse(courses: courses, now: now) else {
            await endAll()
            return
        }

        let state = CourseActivityAttributes.ContentState(
            courseName: target.course.name,
            room: target.course.room,
            teacher: target.course.teacher,
            startDate: target.start,
            endDate: target.end,
            statusText: target.start <= now ? "正在上课" : "即将上课"
        )
        // staleDate 取下课时刻：到点后系统自动将内容标为过期，不会无限期挂着旧课。
        let content = ActivityContent(state: state, staleDate: target.end)
        let activities = Activity<CourseActivityAttributes>.activities

        if let existing = activities.first(where: { $0.attributes.courseID == target.course.id }) {
            // 同一门课：更新状态即可；顺手结束可能残留的其他课程 Activity，保证只挂一个。
            for other in activities where other.id != existing.id {
                await other.end(nil, dismissalPolicy: .immediate)
            }
            await existing.update(content)
        } else {
            // 目标课程变了：先结束旧的再发起新的，避免锁屏同时挂两节课。
            await endAll()
            do {
                _ = try Activity.request(
                    attributes: CourseActivityAttributes(courseID: target.course.id),
                    content: content,
                    pushType: nil
                )
            } catch {
                // 静默失败：后台发起被拒、系统限额、用户关闭等都不打扰用户，
                // 下次回前台/同步时 startOrUpdate 会自然重试。
            }
        }
    }

    /// 结束全部课程 Live Activity 并立即从锁屏/灵动岛移除。
    static func endAll() async {
        for activity in Activity<CourseActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    // MARK: - 目标课程选择

    private struct Target {
        let course: Course
        let start: Date
        let end: Date
    }

    /// 优先正在上的课（多节重叠时取最近开始的，结束早的优先打破平局），
    /// 其次 30 分钟内最早开始的下一节课；都没有返回 nil。
    /// 只看今天：官方作息最早 08:20 开课，跨零点 30 分钟内不存在下一节课，
    /// 正在上的课也不会跨零点（最晚 20:05 下课），故无需查昨天/明天。
    private static func targetCourse(courses: [Course], now: Date) -> Target? {
        var ongoing: Target?
        var upcoming: Target?
        for course in courses {
            guard let start = CourseSchedule.startDate(for: course, onDayContaining: now),
                  let end = CourseSchedule.endDate(for: course, onDayContaining: now),
                  end > start else { continue }
            let candidate = Target(course: course, start: start, end: end)
            if start <= now && now < end {
                if let current = ongoing {
                    if candidate.start > current.start
                        || (candidate.start == current.start && candidate.end < current.end) {
                        ongoing = candidate
                    }
                } else {
                    ongoing = candidate
                }
            } else if start > now && start.timeIntervalSince(now) <= leadTime {
                if let current = upcoming {
                    if candidate.start < current.start
                        || (candidate.start == current.start && candidate.end < current.end) {
                        upcoming = candidate
                    }
                } else {
                    upcoming = candidate
                }
            }
        }
        return ongoing ?? upcoming
    }
}
