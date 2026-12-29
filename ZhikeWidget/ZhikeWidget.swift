import WidgetKit
import SwiftUI

struct TodayEntry: TimelineEntry {
    let date: Date
    let courses: [Course]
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
        completion(TodayEntry(date: now, courses: loadCourses(for: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        // 今日一条 + 明日零点一条，跨零点自动切到明天的课，不再每小时空刷。
        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday),
              let startOfDayAfter = calendar.date(byAdding: .day, value: 2, to: startOfToday) else {
            completion(Timeline(entries: [TodayEntry(date: now, courses: loadCourses(for: now))],
                                policy: .after(now.addingTimeInterval(3600))))
            return
        }
        let entries = [
            TodayEntry(date: now, courses: loadCourses(for: now)),
            TodayEntry(date: startOfTomorrow, courses: loadCourses(for: startOfTomorrow)),
        ]
        completion(Timeline(entries: entries, policy: .after(startOfDayAfter)))
    }

    /// 按 entry 的日期过滤，而不是永远用「当前日期」，
    /// 这样明日零点的 entry 显示的确实是明天的课。
    private func loadCourses(for date: Date) -> [Course] {
        guard let defaults = UserDefaults(suiteName: "group.com.zhike.app"),
              let data = defaults.data(forKey: "zk.courses"),
              let all = try? JSONDecoder().decode([Course].self, from: data) else { return [] }
        let mine = CourseSchedule.appWeekday(for: date) // 1=周一 ... 7=周日
        return all.filter { $0.weekday == mine }.sorted { $0.startPeriod < $1.startPeriod }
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
        if entry.courses.isEmpty { return "\(title)，\(emptyText)" }
        let list = entry.courses
            .map { "\($0.name)，第\($0.startPeriod)到\($0.endPeriod)节，\($0.room)" }
            .joined(separator: "；")
        return "\(title)，共\(entry.courses.count)节：\(list)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: "calendar").font(.headline)
                .lineLimit(1).minimumScaleFactor(0.8)
            if entry.courses.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            } else {
                ForEach(entry.courses.prefix(visibleLimit)) { (course: Course) in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(course.name).font(.subheadline.bold())
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text("第\(course.startPeriod)-\(course.endPeriod)节 · \(course.room)")
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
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

@main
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
