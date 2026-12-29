import WidgetKit
import SwiftUI

struct TodayEntry: TimelineEntry {
    /// 共享数据状态：区分「真没课」与「共享失败/未同步」，失败时明确提示不空白。
    enum ShareState { case ok, noData, unavailable }
    let date: Date
    let courses: [Course]
    var shareState: ShareState = .ok
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: Date(), courses: [
            Course(id: "p", name: "高等数学", teacher: "", room: "一教 301",
                   weekday: 1, startPeriod: 1, endPeriod: 2, weeks: "", colorIndex: 0)
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let now = Date()
        let loaded = loadCourses(for: now)
        completion(TodayEntry(date: now, courses: loaded.courses, shareState: loaded.state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        // 今日一条 + 明日零点一条，跨零点自动切到明天的课，不再每小时空刷。
        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday),
              let startOfDayAfter = calendar.date(byAdding: .day, value: 2, to: startOfToday) else {
            let loaded = loadCourses(for: now)
            completion(Timeline(entries: [TodayEntry(date: now, courses: loaded.courses,
                                                     shareState: loaded.state)],
                                policy: .after(now.addingTimeInterval(3600))))
            return
        }
        let today = loadCourses(for: now)
        let tomorrow = loadCourses(for: startOfTomorrow)
        let entries = [
            TodayEntry(date: now, courses: today.courses, shareState: today.state),
            TodayEntry(date: startOfTomorrow, courses: tomorrow.courses, shareState: tomorrow.state),
        ]
        completion(Timeline(entries: entries, policy: .after(startOfDayAfter)))
    }

    /// 按 entry 的日期过滤，而不是永远用「当前日期」，
    /// 这样明日零点的 entry 显示的确实是明天的课。
    private func loadCourses(for date: Date) -> (courses: [Course], state: TodayEntry.ShareState) {
        // App Group 不可用（侧载签名未带 entitlement 等）与未同步要分开提示，
        // 不能都显示成空白/没课误导用户。
        guard let defaults = UserDefaults(suiteName: "group.com.zhike.app") else {
            return ([], .unavailable)
        }
        guard let data = defaults.data(forKey: "zk.courses") else {
            return ([], .noData)
        }
        guard let all = try? JSONDecoder().decode([Course].self, from: data) else {
            return ([], .unavailable)
        }
        // 与主 App 今日课程同一口径：星期 + 教学周次（单双周/未开课/已结课不显示），
        // 且按 entry 日期算周次，明日 entry 显示的是明日所在周的课。
        let list = all.filter { CourseSchedule.isActive($0, on: date) }
            .sorted { $0.startPeriod < $1.startPeriod }
        return (list, .ok)
    }
}

struct ZhikeWidgetView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    /// small / medium 高度相同、medium 更宽：small 显示 2 节，medium 显示 3 节，
    /// 超出的用「还有 N 节」提示，不硬塞截断。
    private var visibleLimit: Int {
        family == .systemSmall ? 2 : 3
    }

    private var title: String {
        if Calendar.current.isDateInToday(entry.date) { return "今日课程" }
        if Calendar.current.isDateInTomorrow(entry.date) { return "明日课程" }
        return entry.date.formatted(date: .abbreviated, time: .omitted)
    }

    private var emptyText: String {
        if Calendar.current.isDateInToday(entry.date) { return "今天没有课" }
        if Calendar.current.isDateInTomorrow(entry.date) { return "明天没有课" }
        return "这一天没有课"
    }

    private var accessibilityText: String {
        if entry.shareState == .unavailable { return "\(title)，共享数据不可用，请打开知课同步" }
        if entry.shareState == .noData { return "\(title)，尚未同步课程，请打开知课刷新" }
        if entry.courses.isEmpty { return "\(title)，\(emptyText)" }
        let list = entry.courses
            .map { "\($0.name)，第\($0.startPeriod)到\($0.endPeriod)节，\($0.room)" }
            .joined(separator: "；")
        return "\(title)，共\(entry.courses.count)节：\(list)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: "calendar").font(.headline)
                .lineLimit(2).minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            if entry.shareState == .unavailable {
                Label("共享数据不可用，请打开知课同步；若仍如此，可能是侧载签名未包含 App Group 权限",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            } else if entry.shareState == .noData {
                Label("尚未同步课程，请打开知课登录并刷新", systemImage: "arrow.clockwise")
                    .font(.caption).foregroundStyle(.secondary)
            } else if entry.courses.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            } else {
                ForEach(entry.courses.prefix(visibleLimit)) { (course: Course) in
                    VStack(alignment: .leading, spacing: 1) {
                        // 宁小勿切：课名/节次教室允许换行 + 缩小字号，不单行截断。
                        Text(course.name).font(.subheadline.bold())
                            .lineLimit(2).minimumScaleFactor(0.7)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("第\(course.startPeriod)-\(course.endPeriod)节 · \(course.room)")
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).minimumScaleFactor(0.7)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if entry.courses.count > visibleLimit {
                    Text("还有 \(entry.courses.count - visibleLimit) 节")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.background, for: .widget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

struct ZhikeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeTodayWidget", provider: Provider()) { entry in
            ZhikeWidgetView(entry: entry)
        }
        .configurationDisplayName("今日课程")
        .description("查看今天和明天的课程安排")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 课程 Live Activity（锁屏 + 灵动岛）

/// 倒计时/进度全部用系统自更新的 timer 视图驱动，不依赖主 App 频繁推送 update：
/// 即将上课时倒计时到开始时刻，正在上课时倒计时到下课时刻，
/// 进度条按 开始→结束 区间自动推进（开课前为 0）。
private enum CourseActivityFormat {
    /// 固定 24 小时制 HH:mm，避免跟随地区设置出现上午/下午前缀挤占灵动岛空间。
    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func timeRange(_ state: CourseActivityAttributes.ContentState) -> String {
        "\(timeFormatter.string(from: state.startDate))–\(timeFormatter.string(from: state.endDate))"
    }

    /// 「教室 · 教师」，任一为空时只显示另一项，都为空返回空串。
    static func placeAndTeacher(_ state: CourseActivityAttributes.ContentState) -> String {
        [state.room, state.teacher].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 倒计时目标：未开课倒计时到上课，已开课倒计时到下课。
    static func countdownTarget(_ state: CourseActivityAttributes.ContentState,
                                now: Date = Date()) -> Date {
        state.startDate > now ? state.startDate : state.endDate
    }

    /// 进度区间；防御 endDate <= startDate 的异常状态，保证 ClosedRange 合法。
    static func progressInterval(_ state: CourseActivityAttributes.ContentState) -> ClosedRange<Date> {
        state.startDate...max(state.endDate, state.startDate.addingTimeInterval(60))
    }

    static func accessibilityText(_ state: CourseActivityAttributes.ContentState) -> String {
        let place = placeAndTeacher(state)
        let parts = [state.statusText, state.courseName, place, timeRange(state)]
            .filter { !$0.isEmpty }
        return parts.joined(separator: "，")
    }
}

/// 锁屏横幅视图。
private struct CourseActivityLockScreenView: View {
    let state: CourseActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "graduationcap.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.courseName).font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(detailLine).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(CourseActivityFormat.countdownTarget(state), style: .timer)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                    Text(CourseActivityFormat.timeRange(state))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            ProgressView(timerInterval: CourseActivityFormat.progressInterval(state),
                         countsDown: false)
                .progressViewStyle(.linear)
                .tint(Color.accentColor)
        }
        .padding()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CourseActivityFormat.accessibilityText(state))
    }

    private var detailLine: String {
        let place = CourseActivityFormat.placeAndTeacher(state)
        return place.isEmpty ? state.statusText : "\(state.statusText) · \(place)"
    }
}

struct CourseLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CourseActivityAttributes.self) { context in
            CourseActivityLockScreenView(state: context.state)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(state.statusText, systemImage: "graduationcap.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(CourseActivityFormat.countdownTarget(state), style: .timer)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.courseName).font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bottomLine(state)).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        ProgressView(timerInterval: CourseActivityFormat.progressInterval(state),
                                     countsDown: false)
                            .progressViewStyle(.linear)
                            .tint(Color.accentColor)
                    }
                }
            } compactLeading: {
                Image(systemName: "graduationcap.fill")
                    .foregroundStyle(Color.accentColor)
            } compactTrailing: {
                Text(CourseActivityFormat.countdownTarget(state), style: .timer)
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "graduationcap.fill")
                    .foregroundStyle(Color.accentColor)
            }
            .keylineTint(Color.accentColor)
        }
    }

    private func bottomLine(_ state: CourseActivityAttributes.ContentState) -> String {
        let place = CourseActivityFormat.placeAndTeacher(state)
        let range = CourseActivityFormat.timeRange(state)
        return place.isEmpty ? range : "\(place) · \(range)"
    }
}

@main
struct ZhikeWidgetBundle: WidgetBundle {
    var body: some Widget {
        ZhikeWidget()
        CourseLiveActivity()
    }
}
