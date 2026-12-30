import WidgetKit
import SwiftUI

// MARK: - 五种小组件（WidgetKit / HIG 原生形态）
//
// 下一节 / 迷你今日 / 今日课程 / 一周课表 / 考试倒计时 + 课程 Live Activity。
// 功能与安卓对齐，形态按 iOS：系统字体、SF Symbols、containerBackground
// 系统背景、深浅色自适应，不照搬安卓排版。
// 数据只从 App Group 共享区读（主 App 写入）：
//   zk.courses  [Course] JSON
//   zk.exams    [Exam] JSON
//   zk.sharedAt Double 时间戳（秒）
// 本 target 只编译本文件 + Models.swift + CourseActivityAttributes.swift，
// 因此课程 12 色色板在本文件自备（数值与主 App Theme.swift 同源），
// 不引用 Theme / FeatureModels 的任何符号。

// MARK: 共享数据状态（三态如实区分，不空白、不冒充没课）

enum WidgetShareState: Equatable {
    /// 已同步到数据（数组可以为空数组，那是「真没课/真没考试」）。
    case ok
    /// 共享区没有这份数据：主 App 还没同步过。
    case noData
    /// App Group 不可用（侧载签名未带 entitlement 等）或数据解码失败。
    case unavailable
}

struct SharedEntry: TimelineEntry {
    let date: Date
    let courses: [Course]
    let exams: [Exam]
    var courseState: WidgetShareState = .ok
    var examState: WidgetShareState = .ok
    var sharedAt: Date? = nil
}

private enum SharedStore {
    static let suiteName = "group.com.zhike.app"

    static func load() -> (courses: [Course], exams: [Exam],
                           courseState: WidgetShareState, examState: WidgetShareState,
                           sharedAt: Date?) {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return ([], [], .unavailable, .unavailable, nil)
        }
        var sharedAt: Date? = nil
        if let stamp = defaults.object(forKey: "zk.sharedAt") as? Double, stamp > 0 {
            sharedAt = Date(timeIntervalSince1970: stamp)
        } else if let date = defaults.object(forKey: "zk.sharedAt") as? Date {
            sharedAt = date
        }

        var courses: [Course] = []
        var courseState: WidgetShareState = .noData
        if let data = defaults.data(forKey: "zk.courses") {
            if let decoded = try? JSONDecoder().decode([Course].self, from: data) {
                courses = decoded
                courseState = .ok
            } else {
                courseState = .unavailable
            }
        }

        var exams: [Exam] = []
        var examState: WidgetShareState = .noData
        if let data = defaults.data(forKey: "zk.exams") {
            // 主 App 默认 JSONEncoder 的日期为参考日期秒数；同时容忍 ISO8601 写法，
            // 两种口径都解不出才算共享失败，不把解码问题显示成「没有考试」。
            if let decoded = try? JSONDecoder().decode([Exam].self, from: data) {
                exams = decoded
                examState = .ok
            } else {
                let isoDecoder = JSONDecoder()
                isoDecoder.dateDecodingStrategy = .iso8601
                if let decoded = try? isoDecoder.decode([Exam].self, from: data) {
                    exams = decoded
                    examState = .ok
                } else {
                    examState = .unavailable
                }
            }
        }
        return (courses, exams, courseState, examState, sharedAt)
    }
}

// MARK: 课程配色（前 12 色与主 App 一致，超出黄金角无限生成，同课同色、不同课不同色）

private enum WidgetPalette {
    private static let lightHex: [UInt32] = [
        0x2F6BFF, 0x0E9F8A, 0xE8762D, 0x8B5CF6, 0xE04A7A, 0x3E9E4F,
        0xC7A008, 0x0E8FC7, 0xD64545, 0x6B7FD7, 0xA85B2A, 0x5B8C5A,
    ]
    private static let darkHex: [UInt32] = [
        0x5B8DEF, 0x2EC4AC, 0xF59A56, 0xA78BFA, 0xF2789C, 0x5CC46E,
        0xE3C33C, 0x38B6E8, 0xF07575, 0x93A5E8, 0xC97F4A, 0x7FB07D,
    ]

    static func color(index: Int, scheme: ColorScheme) -> Color {
        let i = max(index, 0)
        let palette = scheme == .dark ? darkHex : lightHex
        if i < palette.count {
            let hex = palette[i]
            return Color(red: Double((hex >> 16) & 0xFF) / 255,
                         green: Double((hex >> 8) & 0xFF) / 255,
                         blue: Double(hex & 0xFF) / 255)
        }
        // 与主 App ZK.courseColor 同一黄金角公式，序号不同色相必不同。
        let hue = (Double(i) * 137.508).truncatingRemainder(dividingBy: 360) / 360
        let lift = Double((i / palette.count) % 3 - 1) * 0.05
        return scheme == .dark
            ? Color(hue: hue, saturation: 0.55, brightness: 0.92 + lift)
            : Color(hue: hue, saturation: 0.72, brightness: 0.80 + lift)
    }
}

// MARK: 文案与时间格式（zh_CN、24 小时制，不跟系统区域漂移）

private enum WidgetFormat {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = pattern
        return f
    }
    private static let monthDay = formatter("M月d日")
    private static let monthDayTime = formatter("M月d日 HH:mm")
    private static let time = formatter("HH:mm")

    static func monthDayText(_ date: Date) -> String { monthDay.string(from: date) }
    static func monthDayTimeText(_ date: Date) -> String { monthDayTime.string(from: date) }
    static func timeText(_ date: Date) -> String { time.string(from: date) }

    static func periodTimeText(_ time: PeriodTime) -> String {
        String(format: "%02d:%02d", time.hour, time.minute)
    }

    /// appWeekday（1=周一 ... 7=周日）转中文。
    static func weekdayText(_ appWeekday: Int) -> String {
        ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
            .indices.contains(appWeekday - 1)
            ? ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][appWeekday - 1]
            : "周\(appWeekday)"
    }

    /// 相对 entry 当天的日期文案：今天 / 明天 / M月d日 周X。
    static func relativeDayText(_ date: Date, from base: Date,
                                calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: base),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "今天"
        case 1: return "明天"
        default:
            return "\(monthDayText(date)) \(weekdayText(CourseSchedule.appWeekday(for: date, calendar: calendar)))"
        }
    }

    /// 时长文案：45 分钟 / 1 小时 20 分 / 2 天 3 小时。
    static func durationText(_ interval: TimeInterval) -> String {
        let minutes = max(Int((interval / 60).rounded(.up)), 0)
        if minutes < 60 { return "\(minutes) 分钟" }
        if minutes < 24 * 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
        }
        let d = minutes / (24 * 60), h = (minutes % (24 * 60)) / 60
        return h == 0 ? "\(d) 天" : "\(d) 天 \(h) 小时"
    }
}

// MARK: 课程块（连堂合并）与派生计算

/// 连堂合并后的课程块：同名/同教师/同教室且节次相邻（或重叠）的课并成一段显示。
struct CourseBlock: Identifiable, Equatable {
    var id: String
    var name: String
    var teacher: String
    var room: String
    var weekday: Int
    var startPeriod: Int
    var endPeriod: Int
    var colorIndex: Int
    var periodCount: Int { max(endPeriod - startPeriod + 1, 0) }
    var periodText: String {
        startPeriod == endPeriod ? "第\(startPeriod)节" : "第\(startPeriod)-\(endPeriod)节"
    }
    /// 「08:20–11:50」，节次不在作息表内时为空串（只显示节次，不编时间）。
    var timeRangeText: String {
        guard let start = CourseSchedule.periodStart(period: startPeriod),
              let end = CourseSchedule.periodEnd(period: endPeriod) else { return "" }
        return "\(WidgetFormat.periodTimeText(start))–\(WidgetFormat.periodTimeText(end))"
    }
    /// 「第1-4节 08:20–11:50 · 一教 301 · 张老师」，空项自动省略。
    var detailText: String {
        var parts = [periodText]
        if !timeRangeText.isEmpty { parts[0] += " \(timeRangeText)" }
        if !room.isEmpty { parts.append(room) }
        if !teacher.isEmpty { parts.append(teacher) }
        return parts.joined(separator: " · ")
    }
}

/// 带绝对时刻的课程块（下一节/正在上课判定用）。
struct TimedBlock: Identifiable, Equatable {
    var block: CourseBlock
    var start: Date
    var end: Date
    var id: String { block.id + "@\(Int(start.timeIntervalSince1970))" }
    func isOngoing(at date: Date) -> Bool { start <= date && date < end }
}

/// 一周课表的一列（周一至周日）。
struct WeekDay: Identifiable, Equatable {
    var date: Date
    var weekday: Int
    var blocks: [CourseBlock]
    var isToday: Bool
    var id: Int { weekday }
}

private enum WidgetData {
    /// 指定日期上课的课程块（星期 + 教学周次口径与主 App 一致），连堂已合并。
    static func blocks(on date: Date, from courses: [Course],
                       calendar: Calendar = .current) -> [CourseBlock] {
        let dayCourses = courses
            .filter { CourseSchedule.isActive($0, on: date, calendar: calendar) }
            .sorted { ($0.startPeriod, $0.endPeriod) < ($1.startPeriod, $1.endPeriod) }
        var merged: [CourseBlock] = []
        for course in dayCourses {
            if var last = merged.last,
               last.name == course.name, last.teacher == course.teacher,
               last.room == course.room, last.weekday == course.weekday,
               course.startPeriod <= last.endPeriod + 1 {
                last.endPeriod = max(last.endPeriod, course.endPeriod)
                last.id = blockID(last)
                merged[merged.count - 1] = last
            } else {
                var block = CourseBlock(id: "", name: course.name, teacher: course.teacher,
                                        room: course.room, weekday: course.weekday,
                                        startPeriod: course.startPeriod,
                                        endPeriod: course.endPeriod,
                                        colorIndex: course.colorIndex)
                block.id = blockID(block)
                merged.append(block)
            }
        }
        return merged
    }

    private static func blockID(_ block: CourseBlock) -> String {
        "\(block.weekday)-\(block.startPeriod)-\(block.endPeriod)-\(block.name)-\(block.room)"
    }

    /// 某天某节次的绝对时刻；节次不在作息表内返回 nil。
    static func date(on day: Date, periodTime: PeriodTime?,
                     calendar: Calendar = .current) -> Date? {
        guard let periodTime else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = periodTime.hour
        comps.minute = periodTime.minute
        comps.second = 0
        return calendar.date(from: comps)
    }

    static func timed(_ block: CourseBlock, on day: Date,
                      calendar: Calendar = .current) -> TimedBlock? {
        guard let start = date(on: day, periodTime: CourseSchedule.periodStart(period: block.startPeriod), calendar: calendar),
              let end = date(on: day, periodTime: CourseSchedule.periodEnd(period: block.endPeriod), calendar: calendar),
              end > start else { return nil }
        return TimedBlock(block: block, start: start, end: end)
    }

    /// 从指定时刻起未来 14 天内的课程块（正在上的排最前），按开始时刻升序。
    /// 14 天内没有时返回空，文案如实写「未来两周暂无课程」，不宣称永远没课。
    static func upcoming(from date: Date, courses: [Course], limit: Int,
                         calendar: Calendar = .current) -> [TimedBlock] {
        var result: [TimedBlock] = []
        for offset in 0...14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            for block in blocks(on: day, from: courses, calendar: calendar) {
                if let timed = timed(block, on: day, calendar: calendar), timed.end > date {
                    result.append(timed)
                }
            }
            if result.count >= limit, offset >= 1 { break }
        }
        return Array(result.sorted { $0.start < $1.start }.prefix(limit))
    }

    /// 本周（周一至周日）每天的课程块与日期，今天单独标记供高亮。
    static func weekDays(containing date: Date, courses: [Course],
                         calendar: Calendar = .current) -> [WeekDay] {
        let todayWeekday = CourseSchedule.appWeekday(for: date, calendar: calendar)
        let startOfToday = calendar.startOfDay(for: date)
        guard let monday = calendar.date(byAdding: .day, value: -(todayWeekday - 1),
                                         to: startOfToday) else { return [] }
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: monday) else { return nil }
            return WeekDay(date: day, weekday: offset + 1,
                           blocks: blocks(on: day, from: courses, calendar: calendar),
                           isToday: calendar.isDate(day, inSameDayAs: date))
        }
    }

    /// 未考考试（开始时刻晚于 entry 时刻），按时间升序。
    static func upcomingExams(from date: Date, exams: [Exam]) -> [Exam] {
        exams.filter { $0.date > date }.sorted { $0.date < $1.date }
    }

    /// 距考试还有几天（按自然日：0=今天，1=明天）。
    static func examDayDiff(_ exam: Exam, from date: Date,
                            calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                to: calendar.startOfDay(for: exam.date)).day ?? 0
    }
}

// MARK: Provider（五种小组件共用；timeline 每 15 分钟一帧 + 下节课起止时刻）

struct SharedProvider: TimelineProvider {
    func placeholder(in context: Context) -> SharedEntry {
        Self.sampleEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (SharedEntry) -> Void) {
        // 组件库预览用示例数据（WidgetKit 惯例）；桌面上显示真实三态。
        if context.isPreview {
            completion(Self.sampleEntry(date: Date()))
            return
        }
        completion(Self.currentEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SharedEntry>) -> Void) {
        let now = Date()
        let base = Self.currentEntry(date: now)
        // 未来 6 小时每 15 分钟一帧（倒计时/正在上课状态随帧推进），
        // 并插入下节课开始/结束时刻，状态切换不依赖整点刷新；
        // 6 小时后由系统重新拉 timeline（主 App 同步时也会主动 reload）。
        let horizon = now.addingTimeInterval(6 * 3600)
        var dates: [Date] = [now]
        var tick = now.addingTimeInterval(15 * 60)
        while tick <= horizon {
            dates.append(tick)
            tick = tick.addingTimeInterval(15 * 60)
        }
        if base.courseState == .ok {
            for timed in WidgetData.upcoming(from: now, courses: base.courses, limit: 4) {
                if timed.start > now, timed.start <= horizon { dates.append(timed.start) }
                if timed.end > now, timed.end <= horizon { dates.append(timed.end) }
            }
        }
        if base.examState == .ok {
            for exam in WidgetData.upcomingExams(from: now, exams: base.exams).prefix(2)
            where exam.date > now && exam.date <= horizon {
                dates.append(exam.date)
            }
        }
        let uniqueDates = Array(Set(dates.map { Int($0.timeIntervalSince1970) }))
            .sorted().map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let entries = uniqueDates.map { date in
            SharedEntry(date: date, courses: base.courses, exams: base.exams,
                        courseState: base.courseState, examState: base.examState,
                        sharedAt: base.sharedAt)
        }
        completion(Timeline(entries: entries, policy: .after(horizon)))
    }

    private static func currentEntry(date: Date) -> SharedEntry {
        let loaded = SharedStore.load()
        return SharedEntry(date: date, courses: loaded.courses, exams: loaded.exams,
                           courseState: loaded.courseState, examState: loaded.examState,
                           sharedAt: loaded.sharedAt)
    }

    /// 组件库/占位示例：含今天与本周课程、3 天后一场考试，五种组件预览都有内容。
    private static func sampleEntry(date: Date) -> SharedEntry {
        let today = CourseSchedule.appWeekday(for: date)
        func course(_ name: String, _ weekday: Int, _ start: Int, _ end: Int,
                    _ room: String, _ color: Int) -> Course {
            Course(id: "sample-\(weekday)-\(start)-\(name)", name: name, teacher: "",
                   room: room, weekday: weekday, startPeriod: start, endPeriod: end,
                   weeks: "", colorIndex: color)
        }
        let courses = [
            course("高等数学", today, 1, 2, "一教 301", 0),
            course("大学英语", today, 3, 4, "二教 205", 1),
            course("程序设计", 1, 5, 6, "实验楼 402", 3),
            course("工程力学", 2, 1, 2, "一教 118", 2),
            course("马克思主义基本原理", 3, 3, 4, "三教 201", 8),
            course("体育", 4, 7, 8, "体育馆", 5),
            course("线性代数", 5, 1, 2, "一教 301", 6),
        ]
        let examDate = Calendar.current.date(byAdding: .day, value: 3, to: date) ?? date
        let exams = [Exam(id: "sample-exam", courseName: "高等数学",
                          date: examDate, room: "一教 301", seat: "12")]
        return SharedEntry(date: date, courses: courses, exams: exams, sharedAt: date)
    }
}

// MARK: 通用视图件（标题 / 三态 / 新鲜度 / 课程行）

private struct WidgetHeader: View {
    let title: String
    let systemImage: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            if let trailing, !trailing.isEmpty {
                Text(trailing).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

/// 未同步 / 共享失败三态文案（subject 为「课程」或「考试」）。
private struct ShareStateView: View {
    let state: WidgetShareState
    let subject: String

    var body: some View {
        switch state {
        case .unavailable:
            Label("共享数据不可用，请打开知课刷新；若仍如此，可能是侧载签名未包含 App Group 权限",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .noData:
            Label("尚未同步\(subject)，请打开知课登录并刷新",
                  systemImage: "arrow.clockwise")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .ok:
            EmptyView()
        }
    }
}

private struct FreshnessText: View {
    let sharedAt: Date?
    var body: some View {
        if let sharedAt {
            Text("更新于 \(WidgetFormat.monthDayTimeText(sharedAt))")
                .font(.caption2).foregroundStyle(.tertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// 课程块行：左侧 12 色色条 + 课名（宁小勿切：可换行、可缩字号）+ 节次时间教室。
private struct CourseBlockRow: View {
    let block: CourseBlock
    var tag: String? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(WidgetPalette.color(index: block.colorIndex, scheme: scheme))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(block.name).font(.subheadline.bold())
                        .lineLimit(2).minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                    if let tag {
                        Text(tag).font(.caption2.bold())
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    }
                }
                Text(block.detailText)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    /// 小组件统一外壳：系统背景 + 无障碍整读。
    func widgetShell(accessibilityText: String) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .containerBackground(.background, for: .widget)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
    }
}

// MARK: 1. 下一节（systemSmall / systemMedium）

struct NextCourseWidgetView: View {
    let entry: SharedEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var upcoming: [TimedBlock] {
        WidgetData.upcoming(from: entry.date, courses: entry.courses, limit: 2)
    }

    private var accessibilityText: String {
        switch entry.courseState {
        case .unavailable: return "下一节，共享数据不可用，请打开知课刷新"
        case .noData: return "下一节，尚未同步课程，请打开知课登录并刷新"
        case .ok: break
        }
        guard let next = upcoming.first else { return "下一节，未来两周暂无课程" }
        let state = next.isOngoing(at: entry.date) ? "正在上课" : "下一节"
        return "\(state)，\(next.block.name)，\(WidgetFormat.relativeDayText(next.start, from: entry.date)) \(next.block.detailText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "下一节", systemImage: "clock.fill",
                         trailing: "\(WidgetFormat.monthDayText(entry.date)) \(WidgetFormat.weekdayText(CourseSchedule.appWeekday(for: entry.date)))")
            if entry.courseState != .ok {
                ShareStateView(state: entry.courseState, subject: "课程")
            } else if let next = upcoming.first {
                nextContent(next)
                if family == .systemMedium, upcoming.count > 1 {
                    Divider()
                    afterRow(upcoming[1])
                }
            } else {
                Label("未来两周暂无课程", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if family != .systemSmall {
                FreshnessText(sharedAt: entry.sharedAt)
            }
        }
        .widgetShell(accessibilityText: accessibilityText)
    }

    @ViewBuilder
    private func nextContent(_ next: TimedBlock) -> some View {
        let ongoing = next.isOngoing(at: entry.date)
        HStack(spacing: 6) {
            Circle()
                .fill(WidgetPalette.color(index: next.block.colorIndex, scheme: scheme))
                .frame(width: 8, height: 8)
            Text(ongoing ? "正在上课" : WidgetFormat.relativeDayText(next.start, from: entry.date))
                .font(.caption.bold())
                .foregroundStyle(ongoing ? Color.accentColor : Color.secondary)
                .lineLimit(1)
        }
        Text(next.block.name)
            .font(family == .systemSmall ? .title3.bold() : .title2.bold())
            .lineLimit(2).minimumScaleFactor(0.6)
            .fixedSize(horizontal: false, vertical: true)
        Text(next.block.detailText)
            .font(.caption).foregroundStyle(.secondary)
            .lineLimit(2).minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
        Text(ongoing
             ? "还有 \(WidgetFormat.durationText(next.end.timeIntervalSince(entry.date))) 下课"
             : "还有 \(WidgetFormat.durationText(next.start.timeIntervalSince(entry.date))) 开始")
            .font(.subheadline.bold()).foregroundStyle(Color.accentColor)
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func afterRow(_ timed: TimedBlock) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("之后").font(.caption).foregroundStyle(.secondary)
            Text(timed.block.name).font(.caption.bold())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text("\(WidgetFormat.relativeDayText(timed.start, from: entry.date)) \(WidgetFormat.timeText(timed.start))")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
    }
}

struct NextCourseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeNextCourseWidget", provider: SharedProvider()) { entry in
            NextCourseWidgetView(entry: entry)
        }
        .configurationDisplayName("下一节")
        .description("正在上或下一节课的课程、教室与倒计时")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: 2. 迷你今日（systemSmall）

struct MiniTodayWidgetView: View {
    let entry: SharedEntry
    @Environment(\.colorScheme) private var scheme

    private var blocks: [CourseBlock] {
        WidgetData.blocks(on: entry.date, from: entry.courses)
    }
    private var totalPeriods: Int { blocks.reduce(0) { $0 + $1.periodCount } }
    private var ongoingID: String? {
        WidgetData.upcoming(from: entry.date, courses: entry.courses, limit: 1)
            .first(where: { $0.isOngoing(at: entry.date) })?.block.id
    }

    private var accessibilityText: String {
        switch entry.courseState {
        case .unavailable: return "迷你今日，共享数据不可用，请打开知课刷新"
        case .noData: return "迷你今日，尚未同步课程，请打开知课登录并刷新"
        case .ok: break
        }
        if blocks.isEmpty { return "迷你今日，今天没有课" }
        let list = blocks.map { "\($0.name) \($0.periodText)" }.joined(separator: "；")
        return "迷你今日，共 \(totalPeriods) 节：\(list)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetHeader(title: "今日", systemImage: "list.bullet",
                         trailing: "\(WidgetFormat.monthDayText(entry.date)) \(WidgetFormat.weekdayText(CourseSchedule.appWeekday(for: entry.date)))")
            if entry.courseState != .ok {
                ShareStateView(state: entry.courseState, subject: "课程")
            } else if blocks.isEmpty {
                Label("今天没有课", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("共 \(totalPeriods) 节").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(blocks.prefix(3))) { block in
                    miniRow(block)
                }
                if blocks.count > 3 {
                    Text("还有 \(blocks.count - 3) 段课")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .widgetShell(accessibilityText: accessibilityText)
    }

    private func miniRow(_ block: CourseBlock) -> some View {
        let isOngoing = block.id == ongoingID
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(WidgetPalette.color(index: block.colorIndex, scheme: scheme))
                .frame(width: 7, height: 7)
            Text(block.name)
                .font(isOngoing ? .caption.bold() : .caption)
                .lineLimit(2).minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(block.periodText)
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1)
            if isOngoing {
                Text("上课中").font(.caption2.bold()).foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(isOngoing ? Color.accentColor.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

struct MiniTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeMiniTodayWidget", provider: SharedProvider()) { entry in
            MiniTodayWidgetView(entry: entry)
        }
        .configurationDisplayName("迷你今日")
        .description("一屏看完今天的课（小尺寸）")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: 3. 今日课程（systemSmall / systemMedium / systemLarge，保留原 kind）

struct TodayWidgetView: View {
    let entry: SharedEntry
    @Environment(\.widgetFamily) private var family

    private var blocks: [CourseBlock] {
        WidgetData.blocks(on: entry.date, from: entry.courses)
    }
    private var totalPeriods: Int { blocks.reduce(0) { $0 + $1.periodCount } }

    /// small/medium 同高：small 2 段、medium 3 段；large 更高：6 段。超出报数不硬塞。
    private var visibleLimit: Int {
        switch family {
        case .systemSmall: return 2
        case .systemLarge: return 6
        default: return 3
        }
    }

    /// 今天正在上/接下来第一节（算一次，供各行打标）。
    private var firstUpcomingToday: TimedBlock? {
        guard let first = WidgetData.upcoming(from: entry.date, courses: entry.courses, limit: 1).first,
              Calendar.current.isDate(first.start, inSameDayAs: entry.date) else { return nil }
        return first
    }

    /// 正在上的块标「正在上课」，今天接下来第一节标「下一节」。
    private func tag(for block: CourseBlock, first: TimedBlock?) -> String? {
        guard let first, first.block.id == block.id else { return nil }
        return first.isOngoing(at: entry.date) ? "正在上课" : "下一节"
    }

    private var accessibilityText: String {
        switch entry.courseState {
        case .unavailable: return "今日课程，共享数据不可用，请打开知课刷新"
        case .noData: return "今日课程，尚未同步课程，请打开知课登录并刷新"
        case .ok: break
        }
        if blocks.isEmpty { return "今日课程，今天没有课" }
        let list = blocks.map { "\($0.name)，\($0.detailText)" }.joined(separator: "；")
        return "今日课程，共 \(totalPeriods) 节：\(list)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "今日课程", systemImage: "calendar",
                         trailing: "\(WidgetFormat.monthDayText(entry.date)) \(WidgetFormat.weekdayText(CourseSchedule.appWeekday(for: entry.date)))")
            if entry.courseState != .ok {
                ShareStateView(state: entry.courseState, subject: "课程")
            } else if blocks.isEmpty {
                Label("今天没有课", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(Array(blocks.prefix(visibleLimit))) { block in
                    CourseBlockRow(block: block, tag: tag(for: block, first: firstUpcomingToday))
                }
                if blocks.count > visibleLimit {
                    Text("还有 \(blocks.count - visibleLimit) 段课")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if family != .systemSmall {
                FreshnessText(sharedAt: entry.sharedAt)
            }
        }
        .widgetShell(accessibilityText: accessibilityText)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeTodayWidget", provider: SharedProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("今日课程")
        .description("今天的课程安排，连堂合并显示")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: 4. 一周课表（systemMedium / systemLarge，今天高亮）

struct WeekWidgetView: View {
    let entry: SharedEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var days: [WeekDay] {
        WidgetData.weekDays(containing: entry.date, courses: entry.courses)
    }
    private var weekBlockCount: Int { days.reduce(0) { $0 + $1.blocks.count } }
    private var columnLimit: Int { family == .systemLarge ? 5 : 3 }

    private var headerTrailing: String {
        let week = CourseSchedule.currentWeek(on: entry.date)
        return week > 0 ? "第\(week)周" : ""
    }

    private var accessibilityText: String {
        switch entry.courseState {
        case .unavailable: return "一周课表，共享数据不可用，请打开知课刷新"
        case .noData: return "一周课表，尚未同步课程，请打开知课登录并刷新"
        case .ok: break
        }
        if weekBlockCount == 0 { return "一周课表，本周暂无课程" }
        let parts = days.map { day in
            let names = day.blocks.map(\.name).joined(separator: "、")
            return "\(WidgetFormat.weekdayText(day.weekday))\(day.isToday ? "（今天）" : "")：\(names.isEmpty ? "无课" : names)"
        }
        return "一周课表，" + parts.joined(separator: "；")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "一周课表", systemImage: "rectangle.grid.3x2.fill",
                         trailing: headerTrailing)
            if entry.courseState != .ok {
                ShareStateView(state: entry.courseState, subject: "课程")
                Spacer(minLength: 0)
            } else if weekBlockCount == 0 {
                Spacer(minLength: 0)
                Label("本周暂无课程", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(days) { day in
                        dayColumn(day)
                    }
                }
                Spacer(minLength: 0)
            }
            FreshnessText(sharedAt: entry.sharedAt)
        }
        // contentMarginsDisabled 后由本视图自备内边距，给 7 列留足宽度。
        .padding(.horizontal, 12).padding(.vertical, 12)
        .widgetShell(accessibilityText: accessibilityText)
    }

    private func dayColumn(_ day: WeekDay) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            VStack(spacing: 0) {
                Text(WidgetFormat.weekdayText(day.weekday))
                    .font(.caption2.bold())
                    .foregroundStyle(day.isToday ? Color.accentColor : Color.secondary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("\(Calendar.current.component(.day, from: day.date))")
                    .font(.caption2)
                    .foregroundStyle(day.isToday ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            if day.blocks.isEmpty {
                Text("—").font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            } else {
                ForEach(Array(day.blocks.prefix(columnLimit))) { block in
                    blockChip(block)
                }
                if day.blocks.count > columnLimit {
                    Text("+\(day.blocks.count - columnLimit)")
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 3).padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(day.isToday ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(day.isToday ? Color.accentColor.opacity(0.5) : Color.clear,
                              lineWidth: 1)
        )
    }

    /// 列内课程块：课名宁小勿切（多行 + 缩字号），large 额外带节次与教室。
    private func blockChip(_ block: CourseBlock) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(block.name)
                .font(.caption2.bold())
                .lineLimit(3).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            if family == .systemLarge {
                Text(block.periodText)
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if !block.room.isEmpty {
                    Text(block.room)
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(2).minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 3).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WidgetPalette.color(index: block.colorIndex, scheme: scheme).opacity(0.18),
                    in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(WidgetPalette.color(index: block.colorIndex, scheme: scheme))
                .frame(width: 3)
        }
    }
}

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeWeekScheduleWidget", provider: SharedProvider()) { entry in
            WeekWidgetView(entry: entry)
        }
        .configurationDisplayName("一周课表")
        .description("整周课表一览，今天高亮")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: 5. 考试倒计时（systemSmall / systemMedium / systemLarge）

struct ExamWidgetView: View {
    let entry: SharedEntry
    @Environment(\.widgetFamily) private var family

    private var upcoming: [Exam] {
        WidgetData.upcomingExams(from: entry.date, exams: entry.exams)
    }

    private var accessibilityText: String {
        switch entry.examState {
        case .unavailable: return "考试倒计时，共享数据不可用，请打开知课刷新"
        case .noData: return "考试倒计时，尚未同步考试，请打开知课登录并刷新"
        case .ok: break
        }
        guard let first = upcoming.first else {
            return entry.exams.isEmpty ? "考试倒计时，暂无考试安排" : "考试倒计时，考试均已结束"
        }
        let days = WidgetData.examDayDiff(first, from: entry.date)
        let when = days == 0 ? "今天" : days == 1 ? "明天" : "还有 \(days) 天"
        return "考试倒计时，\(when)，\(first.courseName)，\(WidgetFormat.monthDayTimeText(first.date))，\(first.room)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "考试倒计时", systemImage: "timer")
            if entry.examState != .ok {
                ShareStateView(state: entry.examState, subject: "考试")
            } else if upcoming.isEmpty {
                Label(entry.exams.isEmpty ? "暂无考试安排" : "考试均已结束",
                      systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                switch family {
                case .systemSmall:
                    nearestContent(upcoming[0], compact: true)
                case .systemLarge:
                    nearestContent(upcoming[0], compact: false)
                    if upcoming.count > 1 {
                        Divider()
                        ForEach(Array(upcoming.dropFirst().prefix(4))) { exam in
                            examRow(exam)
                        }
                        if upcoming.count > 5 {
                            Text("还有 \(upcoming.count - 5) 场考试")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                default: // systemMedium：左侧最近一场大倒计时，右侧后续场次
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            nearestContent(upcoming[0], compact: true)
                        }
                        if upcoming.count > 1 {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(upcoming.dropFirst().prefix(3))) { exam in
                                    examRow(exam)
                                }
                                if upcoming.count > 4 {
                                    Text("还有 \(upcoming.count - 4) 场")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
            if family != .systemSmall {
                FreshnessText(sharedAt: entry.sharedAt)
            }
        }
        .widgetShell(accessibilityText: accessibilityText)
    }

    /// 最近一场：大字天数 + 课名 + 时间/考场/座位（宁小勿切）。
    @ViewBuilder
    private func nearestContent(_ exam: Exam, compact: Bool) -> some View {
        let days = WidgetData.examDayDiff(exam, from: entry.date)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if days <= 1 {
                Text(days == 0 ? "今天" : "明天")
                    .font(.largeTitle.bold()).foregroundStyle(Color.accentColor)
                    .lineLimit(1).minimumScaleFactor(0.6)
            } else {
                Text("还有").font(.subheadline).foregroundStyle(.secondary)
                Text("\(days)")
                    .font(.largeTitle.bold()).foregroundStyle(Color.accentColor)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("天").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        Text(exam.courseName)
            .font(compact ? .subheadline.bold() : .headline)
            .lineLimit(2).minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
        Text(examDetail(exam))
            .font(.caption).foregroundStyle(.secondary)
            .lineLimit(2).minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
        if days == 0 {
            Text("还有 \(WidgetFormat.durationText(exam.date.timeIntervalSince(entry.date))) 开考")
                .font(.caption.bold()).foregroundStyle(Color.accentColor)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func examRow(_ exam: Exam) -> some View {
        let days = WidgetData.examDayDiff(exam, from: entry.date)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(days == 0 ? "今天" : days == 1 ? "明天" : "\(days) 天后")
                .font(.caption.bold()).foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(exam.courseName).font(.caption.bold())
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                Text(examDetail(exam))
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func examDetail(_ exam: Exam) -> String {
        var parts = [WidgetFormat.monthDayTimeText(exam.date)]
        if !exam.room.isEmpty { parts.append(exam.room) }
        if !exam.seat.isEmpty { parts.append("座位 \(exam.seat)") }
        return parts.joined(separator: " · ")
    }
}

struct ExamWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhikeExamCountdownWidget", provider: SharedProvider()) { entry in
            ExamWidgetView(entry: entry)
        }
        .configurationDisplayName("考试倒计时")
        .description("最近一场考试还有几天、考场与座位")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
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
        NextCourseWidget()
        MiniTodayWidget()
        TodayWidget()
        WeekWidget()
        ExamWidget()
        CourseLiveActivity()
    }
}
