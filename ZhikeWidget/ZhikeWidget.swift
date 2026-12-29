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
        completion(TodayEntry(date: Date(), courses: loadToday()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let entry = TodayEntry(date: Date(), courses: loadToday())
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func loadToday() -> [Course] {
        guard let defaults = UserDefaults(suiteName: "group.com.zhike.app"),
              let data = defaults.data(forKey: "zk.courses"),
              let all = try? JSONDecoder().decode([Course].self, from: data) else { return [] }
        let wd = Calendar.current.component(.weekday, from: Date())
        let mine = wd == 1 ? 7 : wd - 1
        return all.filter { $0.weekday == mine }.sorted { $0.startPeriod < $1.startPeriod }
    }
}

struct ZhikeWidgetView: View {
    let entry: TodayEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("今日课程", systemImage: "calendar").font(.headline)
            if entry.courses.isEmpty {
                Text("今天没有课").foregroundStyle(.secondary)
            } else {
                ForEach(entry.courses.prefix(3)) { (course: Course) in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(course.name).font(.subheadline.bold()).lineLimit(1)
                        Text("第\(course.startPeriod)-\(course.endPeriod)节 · \(course.room)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.background, for: .widget)
    }
}

@main
struct ZhikeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeTodayWidget", provider: Provider()) { entry in
            ZhikeWidgetView(entry: entry)
        }
        .configurationDisplayName("今日课程")
        .description("查看今天的课程安排")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
