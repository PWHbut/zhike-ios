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
    /// 数字分；等级制成绩（优秀/良好等）无数字分时为占位 0，
    /// 是否有数字分以 hasNumericScore / numericScore 为准，不要直接显示本字段。
    var score: Double
    var credit: Double
    var term: String
    /// 等级名（优秀/良好/通过等）；数字分课程为 nil。
    /// 可选字段：旧版缓存无此键时解码为 nil，不整包失效。
    var gradeLevel: String? = nil
    /// 是否有数字分；nil 表示旧版缓存未标注（见 numericScore 的兼容口径）。
    var hasNumericScore: Bool? = nil

    /// 可用于显示与平均计算的数字分；等级制/无数字分返回 nil。
    /// 旧缓存兼容：未标注时 score > 0 视为数字分，score == 0 视为无数字分
    /// （旧版等级制成绩正是存 0；真实 0 分刷新后会以 hasNumericScore=true 存回）。
    var numericScore: Double? {
        if hasNumericScore == false { return nil }
        if hasNumericScore == nil, score == 0 { return nil }
        return score
    }

    /// 界面显示文案：数字分显示整数分，等级制显示等级名，无等级名显示 --，
    /// 永不把占位 0 显示成真实 0 分。
    var displayScore: String {
        if let numericScore { return String(format: "%.0f", numericScore) }
        if let gradeLevel, !gradeLevel.isEmpty { return gradeLevel }
        return "--"
    }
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

    /// 界面显示文案：旧缓存写死的「今日空闲」易误读为全天，统一改准确口径
    /// （接口按节次查询、非全天空闲），刷新失败保留旧缓存时也不误导。
    var displayFreePeriods: String {
        freePeriods == "今日空闲" ? "今日节次口径空闲，非全天" : freePeriods
    }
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

    /// 学校正式作息（与安卓版 urp.py SECTION_TIMES/SECTION_END 单一真源一致，
    /// 来源为真实课表作息截图）：全天 10 节，每节 45 分钟。
    static let periodStartTimes: [Int: PeriodTime] = [
        1: PeriodTime(hour: 8, minute: 20), 2: PeriodTime(hour: 9, minute: 10),
        3: PeriodTime(hour: 10, minute: 15), 4: PeriodTime(hour: 11, minute: 5),
        5: PeriodTime(hour: 14, minute: 0), 6: PeriodTime(hour: 14, minute: 50),
        7: PeriodTime(hour: 15, minute: 55), 8: PeriodTime(hour: 16, minute: 45),
        9: PeriodTime(hour: 18, minute: 30), 10: PeriodTime(hour: 19, minute: 20)
    ]
    static let periodEndTimes: [Int: PeriodTime] = [
        1: PeriodTime(hour: 9, minute: 5), 2: PeriodTime(hour: 9, minute: 55),
        3: PeriodTime(hour: 11, minute: 0), 4: PeriodTime(hour: 11, minute: 50),
        5: PeriodTime(hour: 14, minute: 45), 6: PeriodTime(hour: 15, minute: 35),
        7: PeriodTime(hour: 16, minute: 40), 8: PeriodTime(hour: 17, minute: 30),
        9: PeriodTime(hour: 19, minute: 15), 10: PeriodTime(hour: 20, minute: 5)
    ]
    /// 开学第一周周一（与安卓 TERM_FIRST_MONDAY 一致），用于算当前教学周。
    static let termFirstMonday: [String: (Int, Int, Int)] = ["2026-2027-1": (2026, 8, 31)]

    static func periodEnd(period: Int) -> PeriodTime? { periodEndTimes[period] }

    /// 学期总周数自适应：至少 24，课程周次或当前周超出则跟随数据扩展，不写死。
    static func semesterWeeks(courses: [Course]) -> Int {
        max(24, currentWeek(), courses.flatMap { parseWeeks($0.weeks) }.max() ?? 0)
    }

    /// 当前教学周；无开学日数据或未开学返回 0（不封顶 24，学期延长跟随）。
    static func currentWeek(on date: Date = Date(), calendar: Calendar = .current) -> Int {
        let starts = termFirstMonday.values.compactMap {
            calendar.date(from: DateComponents(year: $0.0, month: $0.1, day: $0.2))
        }
        guard let first = starts.min(by: { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }),
              abs(first.timeIntervalSince(date)) <= 200 * 86400 else { return 0 }
        let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                            to: calendar.startOfDay(for: date)).day ?? -1
        guard delta >= 0 else { return 0 }
        return max(delta / 7 + 1, 1)
    }

    /// 周次串解析："1-16周"、"5,7,10-18周" -> 周集合；
    /// 单/双周标记按段生效（如 "1-16周单" 只留单周、"1-8周单,10-16周双" 分段过滤），
    /// 同段同时有单双标记视为每周都上、不做奇偶过滤。
    static func parseWeeks(_ weeks: String) -> Set<Int> {
        var out = Set<Int>()
        for part in weeks.replacingOccurrences(of: "，", with: ",").split(separator: ",") {
            let raw = String(part)
            let oddOnly = raw.contains("单") && !raw.contains("双")
            let evenOnly = raw.contains("双") && !raw.contains("单")
            let cleaned = raw.replacingOccurrences(of: "周", with: "")
                .replacingOccurrences(of: "单", with: "").replacingOccurrences(of: "双", with: "")
                .trimmingCharacters(in: .whitespaces)
            var segment = Set<Int>()
            if cleaned.contains("-") {
                let ab = cleaned.split(separator: "-")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if ab.count == 2, ab[0] <= ab[1], ab[1] - ab[0] < 60 {
                    segment.formUnion(ab[0]...ab[1])
                }
            } else if let n = Int(cleaned) {
                segment.insert(n)
            }
            if oddOnly { segment = segment.filter { $0 % 2 == 1 } }
            if evenOnly { segment = segment.filter { $0 % 2 == 0 } }
            out.formUnion(segment)
        }
        return out
    }

    /// 课程在指定教学周是否上课（只看周次、不看星期，供课表弱化非本周课）；
    /// 周次为空视为每周都上，教学周未知（week <= 0）时不判定为不上。
    static func isInWeek(_ course: Course, week: Int) -> Bool {
        guard week > 0 else { return true }
        let weeks = parseWeeks(course.weeks)
        return weeks.isEmpty || weeks.contains(week)
    }

    /// 课程在指定日期是否上课（星期对 + 周次含当前周；周次为空视为每周）。
    static func isActive(_ course: Course, on date: Date, calendar: Calendar = .current) -> Bool {
        guard course.weekday == appWeekday(for: date, calendar: calendar) else { return false }
        return isInWeek(course, week: currentWeek(on: date, calendar: calendar))
    }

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

    /// 课程在指定日期当天的下课时刻（最后一节结束）；不符返回 nil。
    static func endDate(for course: Course, onDayContaining day: Date,
                        calendar: Calendar = .current) -> Date? {
        guard course.weekday == appWeekday(for: day, calendar: calendar),
              let time = periodEnd(period: course.endPeriod) else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = time.hour; comps.minute = time.minute; comps.second = 0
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
                guard let day = calendar.date(byAdding: .day, value: offset, to: now), isActive(course, on: day, calendar: calendar),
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
    /// 学分加权平均分；只计有数字分且学分 > 0 的成绩——等级制成绩
    /// （优秀/良好等）无数字分，不按 0 分拉低平均，其学分也不进分母；
    /// 无可计成绩时返回 0（界面须以「有无数字分成绩」决定显示 -- 还是数值）。
    static func weightedAverage(_ grades: [Grade]) -> Double {
        var weightedSum = 0.0
        var totalCredit = 0.0
        for grade in grades where grade.credit > 0 {
            guard let score = grade.numericScore else { continue }
            weightedSum += score * grade.credit
            totalCredit += grade.credit
        }
        guard totalCredit > 0 else { return 0 }
        return weightedSum / totalCredit
    }

    static func totalCredit(_ grades: [Grade]) -> Double {
        grades.filter { $0.credit > 0 }.reduce(0) { $0 + $1.credit }
    }
}
