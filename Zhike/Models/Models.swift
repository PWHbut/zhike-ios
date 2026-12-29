import Foundation

struct Course: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var teacher: String
    var room: String
    var weekday: Int          // 1=周一 ... 7=周日
    var startPeriod: Int
    var endPeriod: Int
    var weeks: String
    var colorIndex: Int
}

struct Grade: Identifiable, Codable, Hashable {
    var id: String
    var courseName: String
    var score: Double
    var credit: Double
    var term: String
}

struct Exam: Identifiable, Codable, Hashable {
    var id: String
    var courseName: String
    var date: Date
    var room: String
    var seat: String
}

struct FreeRoom: Identifiable, Codable, Hashable {
    var id: String
    var building: String
    var room: String
    var capacity: Int
    var freePeriods: String
}

enum AcademicError: LocalizedError {
    case notConfigured
    case loginFailed(String)
    case network(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "教务接口尚未接入（待从安卓版移植）"
        case .loginFailed(let m): return "登录失败：\(m)"
        case .network(let m): return "网络错误：\(m)"
        }
    }
}

// MARK: - 可测纯函数（本文件被 Widget target 一并编译，只依赖 Foundation）

/// 一节课的开始时刻（时:分）。
struct PeriodTime: Equatable, Hashable {
    var hour: Int
    var minute: Int
    /// 当天内的分钟数，便于比较先后。
    var minutesOfDay: Int { hour * 60 + minute }
}

enum CourseSchedule {
    /// Calendar 的 weekday（1=周日 ... 7=周六）转应用内 weekday（1=周一 ... 7=周日）。
    /// 超出 1...7 的输入按 7 天周期归一化，永不崩溃。
    static func appWeekday(fromCalendarWeekday calendarWeekday: Int) -> Int {
        let normalized = ((calendarWeekday - 1) % 7 + 7) % 7 + 1   // 归一到 1...7
        return normalized == 1 ? 7 : normalized - 1                 // 周日=7，周一=1
    }

    static func appWeekday(for date: Date, calendar: Calendar = .current) -> Int {
        appWeekday(fromCalendarWeekday: calendar.component(.weekday, from: date))
    }

    /// 默认节次开始时间表（第 1...12 节）。教务移植时须按学校正式作息表校准，
    /// 上课提醒的触发时刻以此表为准。
    static let periodStartTimes: [Int: PeriodTime] = [
        1: PeriodTime(hour: 8, minute: 0),
        2: PeriodTime(hour: 8, minute: 55),
        3: PeriodTime(hour: 10, minute: 0),
        4: PeriodTime(hour: 10, minute: 55),
        5: PeriodTime(hour: 14, minute: 0),
        6: PeriodTime(hour: 14, minute: 55),
        7: PeriodTime(hour: 16, minute: 0),
        8: PeriodTime(hour: 16, minute: 55),
        9: PeriodTime(hour: 19, minute: 0),
        10: PeriodTime(hour: 19, minute: 55),
        11: PeriodTime(hour: 20, minute: 50),
        12: PeriodTime(hour: 21, minute: 45)
    ]

    /// 某节次的开始时刻；节次不在时间表内返回 nil。
    static func periodStart(period: Int) -> PeriodTime? {
        periodStartTimes[period]
    }

    /// 课程在指定日期（取其年月日）当天的上课开始时刻；
    /// 课程 weekday 与该日不符或节次无效时返回 nil。
    static func startDate(for course: Course, onDayContaining day: Date,
                          calendar: Calendar = .current) -> Date? {
        guard course.weekday == appWeekday(for: day, calendar: calendar),
              let time = periodStart(period: course.startPeriod) else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = time.hour
        comps.minute = time.minute
        comps.second = 0
        return calendar.date(from: comps)
    }

    /// 未来 `days` 天内每门课的下一次上课开始时刻（已开始/已过的课次顺延到下周），
    /// 按开始时刻升序。供上课提醒排程使用。
    static func upcomingStarts(courses: [Course], from now: Date, days: Int = 7,
                               calendar: Calendar = .current) -> [(course: Course, start: Date)] {
        guard days > 0, let horizon = calendar.date(byAdding: .day, value: days, to: now) else { return [] }
        var result: [(course: Course, start: Date)] = []
        for course in courses {
            // 逐日找这门课在窗口内的第一次开课（含今天与第 days 天，取 >now 且 <=horizon）。
            for offset in 0...days {
                guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                      let start = startDate(for: course, onDayContaining: day, calendar: calendar) else { continue }
                if start > now && start <= horizon {
                    result.append((course: course, start: start))
                    break
                }
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    /// colorIndex 安全取模：负数与越界都落回 [0, paletteCount)；
    /// 调色板为空/非法时返回 0，调用方仍须保证调色板非空再下标访问。
    static func safeColorIndex(_ colorIndex: Int, paletteCount: Int) -> Int {
        guard paletteCount > 0 else { return 0 }
        return ((colorIndex % paletteCount) + paletteCount) % paletteCount
    }
}

extension Course {
    func safeColorIndex(paletteCount: Int) -> Int {
        CourseSchedule.safeColorIndex(colorIndex, paletteCount: paletteCount)
    }
}

enum GradeMath {
    /// 学分加权平均分；学分 <= 0 的成绩不参与；无有效学分时返回 0。
    static func weightedAverage(_ grades: [Grade]) -> Double {
        let valid = grades.filter { $0.credit > 0 }
        let totalCredit = valid.reduce(0) { $0 + $1.credit }
        guard totalCredit > 0 else { return 0 }
        return valid.reduce(0) { $0 + $1.score * $1.credit } / totalCredit
    }

    static func totalCredit(_ grades: [Grade]) -> Double {
        grades.filter { $0.credit > 0 }.reduce(0) { $0 + $1.credit }
    }
}
