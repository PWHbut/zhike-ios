import Foundation
import Combine

// MARK: - 自加课模型（对齐安卓自加课/画布排课，iOS 本地派生层）
//
// 自加课只存本机（UserDefaults JSON），不回写教务；显示时经
// CustomCourseSchedule.mergedCourses 与教务课表合并成统一 [Course]，
// 概览/课表/小组件/提醒只要消费合并结果即可自适应跟随。
// 本文件只依赖 Foundation/Combine 与 Models.swift 的 Course/CourseSchedule；
// 未加入 Widget target（project.yml 里 Widget 只显式带 Models.swift），
// 小组件要显示自加课时接线方须把本文件加进 Widget sources 并共享存储域。

/// 自加课周次奇偶：每周 / 单周 / 双周。
enum CustomCourseWeekParity: String, Codable, CaseIterable, Hashable {
    case all
    case odd
    case even

    var label: String {
        switch self {
        case .all: return "每周"
        case .odd: return "单周"
        case .even: return "双周"
        }
    }

    /// 周次串后缀（与教务 weekDescription 的「单/双」口径一致，
    /// CourseSchedule.parseWeeks 可直接解析）。
    var weeksSuffix: String {
        switch self {
        case .all: return ""
        case .odd: return "单"
        case .even: return "双"
        }
    }

    func includes(week: Int) -> Bool {
        switch self {
        case .all: return true
        case .odd: return week % 2 == 1
        case .even: return week % 2 == 0
        }
    }
}

/// 一门自加课：名称/教师/教室/星期/节次/周次范围（+单双周）/颜色/备注。
struct CustomCourse: Identifiable, Codable, Hashable {
    /// 自加课 id 前缀：合并进 [Course] 后靠它区分来源（冲突角标、编辑入口）。
    static let idPrefix = "custom-"
    /// 教学周上限（与 CourseSchedule.currentWeek 的 1...24 口径一致）。
    static let maxWeek = 30  // 学期延长自适应上限（与安卓 MAX_TERM_WEEK 一致）
    /// 全天节次上限（学校作息 1...10 节，见 CourseSchedule.periodStartTimes）。
    static let maxPeriod = 10
    /// 课程配色数（与 ZK.coursePalette 的 12 色一致，同课同色）。
    static let paletteCount = 12

    var id: String
    var name: String
    var teacher: String
    var room: String
    var weekday: Int          // 1=周一 ... 7=周日（与 Course.weekday 一致）
    var startPeriod: Int      // 1...10
    var endPeriod: Int        // startPeriod...10
    var startWeek: Int        // 1...24
    var endWeek: Int          // startWeek...24
    var parity: CustomCourseWeekParity
    var colorIndex: Int       // >=0，不限 12：前 12 精选色，超出黄金角生成
    var note: String

    init(id: String = CustomCourse.makeID(),
         name: String = "",
         teacher: String = "",
         room: String = "",
         weekday: Int = 1,
         startPeriod: Int = 1,
         endPeriod: Int = 2,
         startWeek: Int = 1,
         endWeek: Int = 16,
         parity: CustomCourseWeekParity = .all,
         colorIndex: Int = 0,
         note: String = "") {
        self.id = id
        self.name = name
        self.teacher = teacher
        self.room = room
        self.weekday = weekday
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.startWeek = startWeek
        self.endWeek = endWeek
        self.parity = parity
        self.colorIndex = colorIndex
        self.note = note
    }

    static func makeID() -> String {
        idPrefix + UUID().uuidString
    }

    static func isCustomID(_ id: String) -> Bool {
        id.hasPrefix(idPrefix)
    }

    static func weekdayName(_ weekday: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        guard (1...7).contains(weekday) else { return "周?" }
        return names[weekday - 1]
    }

    // 解码容错：缺字段/旧版本数据给默认值，不因新增字段整包失效丢课。
    private enum CodingKeys: String, CodingKey {
        case id, name, teacher, room, weekday, startPeriod, endPeriod
        case startWeek, endWeek, parity, colorIndex, note
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decodeIfPresent(String.self, forKey: .id) ?? CustomCourse.makeID()
        name = try box.decodeIfPresent(String.self, forKey: .name) ?? ""
        teacher = try box.decodeIfPresent(String.self, forKey: .teacher) ?? ""
        room = try box.decodeIfPresent(String.self, forKey: .room) ?? ""
        weekday = try box.decodeIfPresent(Int.self, forKey: .weekday) ?? 1
        startPeriod = try box.decodeIfPresent(Int.self, forKey: .startPeriod) ?? 1
        endPeriod = try box.decodeIfPresent(Int.self, forKey: .endPeriod) ?? 2
        startWeek = try box.decodeIfPresent(Int.self, forKey: .startWeek) ?? 1
        endWeek = try box.decodeIfPresent(Int.self, forKey: .endWeek) ?? 16
        parity = try box.decodeIfPresent(CustomCourseWeekParity.self, forKey: .parity) ?? .all
        colorIndex = try box.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        note = try box.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    /// 归一化副本：去空白、星期/节次/周次钳制到合法范围、起止倒置自动纠正、
    /// 颜色序号只钳下限 0、不限 12。存入 Store 前一律归一化，脏数据不进持久层。
    var normalized: CustomCourse {
        var copy = self
        if copy.id.isEmpty { copy.id = CustomCourse.makeID() }
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.teacher = teacher.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.room = room.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.weekday = min(max(weekday, 1), 7)
        copy.startPeriod = min(max(startPeriod, 1), CustomCourse.maxPeriod)
        copy.endPeriod = min(max(endPeriod, copy.startPeriod), CustomCourse.maxPeriod)
        copy.startWeek = min(max(startWeek, 1), CustomCourse.maxWeek)
        copy.endWeek = min(max(endWeek, copy.startWeek), CustomCourse.maxWeek)
        copy.colorIndex = max(colorIndex, 0)  // 不限 12：超出由黄金角生成色
        return copy
    }

    /// 实际上课周集合（周次范围 ∩ 单双周）；可能为空（如第 2 周 + 单周）。
    var weekSet: Set<Int> {
        let range = normalized
        return Set((range.startWeek...range.endWeek).filter { parity.includes(week: $0) })
    }

    /// 周次串（教务口径，如 "1-16周"、"1-16周单"、"5周"），
    /// CourseSchedule.parseWeeks 解析结果与 weekSet 一致。
    var weeksDescription: String {
        let range = normalized
        let base = range.startWeek == range.endWeek
            ? "\(range.startWeek)周"
            : "\(range.startWeek)-\(range.endWeek)周"
        return base + parity.weeksSuffix
    }

    /// 一行排课摘要，如 "周一 第1-2节 · 1-16周单"。
    var scheduleDescription: String {
        let range = normalized
        let periods = range.startPeriod == range.endPeriod
            ? "第\(range.startPeriod)节"
            : "第\(range.startPeriod)-\(range.endPeriod)节"
        return "\(CustomCourse.weekdayName(range.weekday)) \(periods) · \(weeksDescription)"
    }

    /// 保存前校验：nil 表示可保存；冲突不算校验失败（允许保存、只做角标提醒）。
    var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写课程名称"
        }
        if weekSet.isEmpty {
            return "所选周次与单双周不匹配，没有实际上课周，请调整周次范围或单双周"
        }
        return nil
    }

    /// 转成统一 Course 进入合并课表；id 保留 custom- 前缀标识来源。
    var asCourse: Course {
        let range = normalized
        return Course(id: range.id, name: range.name, teacher: range.teacher,
                      room: range.room, weekday: range.weekday,
                      startPeriod: range.startPeriod, endPeriod: range.endPeriod,
                      weeks: range.weeksDescription, colorIndex: range.colorIndex)
    }
}

// MARK: - 冲突检测与合并派生

/// 一处冲突：候选自加课与已有课同星期、节次重叠且周次有交集。
struct CustomCourseConflict: Identifiable, Hashable {
    var existing: Course
    var overlappingWeeks: [Int]
    var overlapStartPeriod: Int
    var overlapEndPeriod: Int

    var id: String {
        "\(existing.id)-\(overlapStartPeriod)-\(overlapEndPeriod)"
    }

    /// 冲突对方是否也是自加课（false = 与教务课冲突）。
    var isWithCustomCourse: Bool {
        CustomCourse.isCustomID(existing.id)
    }

    /// 冲突摘要，如 "与「高等数学」冲突：第2节 · 第1-16周"。
    var summary: String {
        let periods = overlapStartPeriod == overlapEndPeriod
            ? "第\(overlapStartPeriod)节"
            : "第\(overlapStartPeriod)-\(overlapEndPeriod)节"
        return "与「\(existing.name)」冲突：\(periods) · "
            + CustomCourseSchedule.weekSummary(overlappingWeeks)
    }
}

enum CustomCourseSchedule {
    /// 已有课的实际上课周：周次串为空视为每周都上（与 CourseSchedule.isInWeek 一致）。
    static func weekSet(of course: Course) -> Set<Int> {
        let parsed = CourseSchedule.parseWeeks(course.weeks)
        return parsed.isEmpty ? Set(1...CustomCourse.maxWeek) : parsed
    }

    /// 候选自加课与已有课表（教务课 + 其他自加课的 Course 形态）的全部冲突。
    /// 编辑已有自加课时把合并课表整表传入即可：与自身同 id 的一条自动跳过。
    /// 单双周错开、周次无交集、节次相邻（1-2 节 vs 3-4 节）都不算冲突。
    static func conflicts(for candidate: CustomCourse,
                          against existing: [Course]) -> [CustomCourseConflict] {
        let target = candidate.normalized
        let targetWeeks = target.weekSet
        guard !targetWeeks.isEmpty else { return [] }
        var result: [CustomCourseConflict] = []
        for course in existing where course.id != target.id && course.weekday == target.weekday {
            let overlapStart = max(target.startPeriod, course.startPeriod)
            let overlapEnd = min(target.endPeriod, course.endPeriod)
            guard overlapStart <= overlapEnd else { continue }
            let weeks = targetWeeks.intersection(weekSet(of: course)).sorted()
            guard !weeks.isEmpty else { continue }
            result.append(CustomCourseConflict(
                existing: course, overlappingWeeks: weeks,
                overlapStartPeriod: overlapStart, overlapEndPeriod: overlapEnd))
        }
        return result.sorted {
            ($0.overlapStartPeriod, $0.existing.name) < ($1.overlapStartPeriod, $1.existing.name)
        }
    }

    /// 画布多段一次保存前的冲突汇总（各段星期不同、彼此不会冲突，只查已有课表）。
    static func conflicts(for candidates: [CustomCourse],
                          against existing: [Course]) -> [CustomCourseConflict] {
        candidates.flatMap { conflicts(for: $0, against: existing) }
    }

    /// 教务课表 + 自加课合并派生：enabled=false（设置开关关）时只回教务课，
    /// 自加课数据仍保留在本机、重新开启即恢复显示。结果按星期/节次/名称排序，
    /// 课表网格、概览、提醒排程直接消费即可；自加课靠 custom- 前缀 id 区分。
    static func mergedCourses(academic: [Course],
                              custom: [CustomCourse],
                              enabled: Bool = true) -> [Course] {
        guard enabled else { return sortedCourses(academic) }
        let academicIDs = Set(academic.map(\.id))
        let additions = custom.map(\.asCourse).filter { !academicIDs.contains($0.id) }
        return sortedCourses(academic + additions)
    }

    /// 合并课表里所有互相冲突的课程 id（供课表块冲突角标）；O(n²) 两两比对，
    /// 课表量级（百门内）足够。单双周错开的并存课不误报。
    static func conflictingCourseIDs(in courses: [Course]) -> Set<String> {
        var flagged = Set<String>()
        for i in courses.indices {
            for j in courses.indices where j > i {
                let a = courses[i]
                let b = courses[j]
                guard a.weekday == b.weekday,
                      max(a.startPeriod, b.startPeriod) <= min(a.endPeriod, b.endPeriod),
                      !weekSet(of: a).intersection(weekSet(of: b)).isEmpty else { continue }
                flagged.insert(a.id)
                flagged.insert(b.id)
            }
        }
        return flagged
    }

    static func sortedCourses(_ courses: [Course]) -> [Course] {
        courses.sorted {
            ($0.weekday, $0.startPeriod, $0.endPeriod, $0.name)
                < ($1.weekday, $1.startPeriod, $1.endPeriod, $1.name)
        }
    }

    static func sortedCustomCourses(_ courses: [CustomCourse]) -> [CustomCourse] {
        courses.sorted {
            ($0.weekday, $0.startPeriod, $0.endPeriod, $0.name)
                < ($1.weekday, $1.startPeriod, $1.endPeriod, $1.name)
        }
    }

    /// 周集合紧凑文案：[1,2,3,5] -> "第1-3、5周"；空集 -> "无重叠周"。
    static func weekSummary(_ weeks: [Int]) -> String {
        let sorted = Array(Set(weeks)).sorted()
        guard let first = sorted.first else { return "无重叠周" }
        var parts: [String] = []
        var runStart = first
        var previous = first
        for week in sorted.dropFirst() {
            if week == previous + 1 {
                previous = week
            } else {
                parts.append(runStart == previous ? "\(runStart)" : "\(runStart)-\(previous)")
                runStart = week
                previous = week
            }
        }
        parts.append(runStart == previous ? "\(runStart)" : "\(runStart)-\(previous)")
        return "第" + parts.joined(separator: "、") + "周"
    }
}

// MARK: - 画布排课选区（纯模型，可测）

/// 画布网格一格：星期 × 节次，构造时钳制到网格范围。
struct CanvasCell: Hashable {
    var weekday: Int
    var period: Int

    init(weekday: Int, period: Int) {
        self.weekday = min(max(weekday, 1), 7)
        self.period = min(max(period, 1), CustomCourse.maxPeriod)
    }
}

/// 画布选区的一段：同一星期的连续节次，保存时一段生成一门自加课。
struct CanvasSpan: Identifiable, Hashable {
    var weekday: Int
    var startPeriod: Int
    var endPeriod: Int

    var id: String { "\(weekday)-\(startPeriod)-\(endPeriod)" }

    var summary: String {
        startPeriod == endPeriod
            ? "\(CustomCourse.weekdayName(weekday))第\(startPeriod)节"
            : "\(CustomCourse.weekdayName(weekday))第\(startPeriod)-\(endPeriod)节"
    }
}

/// 画布点选/拖选的矩形选区：anchor 为按下格、current 为当前拖到的格，
/// 反向拖（右下往左上）同样归一化成同一矩形；点选即 1×1 选区。
struct CanvasSelection: Equatable {
    var anchor: CanvasCell
    var current: CanvasCell

    var weekdayRange: ClosedRange<Int> {
        min(anchor.weekday, current.weekday)...max(anchor.weekday, current.weekday)
    }

    var periodRange: ClosedRange<Int> {
        min(anchor.period, current.period)...max(anchor.period, current.period)
    }

    var cells: Set<CanvasCell> {
        var out = Set<CanvasCell>()
        for weekday in weekdayRange {
            for period in periodRange {
                out.insert(CanvasCell(weekday: weekday, period: period))
            }
        }
        return out
    }

    /// 按星期拆段（跨多天拖选生成多门同名自加课，各段节次相同）。
    var spans: [CanvasSpan] {
        weekdayRange.map {
            CanvasSpan(weekday: $0,
                       startPeriod: periodRange.lowerBound,
                       endPeriod: periodRange.upperBound)
        }
    }

    func contains(weekday: Int, period: Int) -> Bool {
        weekdayRange.contains(weekday) && periodRange.contains(period)
    }

    /// 选区摘要，如 "周一第1-2节" / "周一至周三 · 第3-4节"。
    var summary: String {
        let days = weekdayRange.lowerBound == weekdayRange.upperBound
            ? CustomCourse.weekdayName(weekdayRange.lowerBound)
            : "\(CustomCourse.weekdayName(weekdayRange.lowerBound))至"
                + CustomCourse.weekdayName(weekdayRange.upperBound)
        let periods = periodRange.lowerBound == periodRange.upperBound
            ? "第\(periodRange.lowerBound)节"
            : "第\(periodRange.lowerBound)-\(periodRange.upperBound)节"
        return "\(days) · \(periods)"
    }

    /// 选区 -> 自加课（每段一门，共享名称/教师/教室/周次/颜色）。
    func makeCustomCourses(name: String,
                           teacher: String = "",
                           room: String = "",
                           startWeek: Int = 1,
                           endWeek: Int = 16,
                           parity: CustomCourseWeekParity = .all,
                           colorIndex: Int = 0,
                           note: String = "") -> [CustomCourse] {
        spans.map { span in
            CustomCourse(name: name, teacher: teacher, room: room,
                         weekday: span.weekday,
                         startPeriod: span.startPeriod, endPeriod: span.endPeriod,
                         startWeek: startWeek, endWeek: endWeek,
                         parity: parity, colorIndex: colorIndex, note: note).normalized
        }
    }
}

// MARK: - 本地持久化 Store

/// 自加课本地存储：UserDefaults JSON（key zk.customCourses.v1），
/// 与教务缓存分开存——教务刷新/退出登录不清自加课，升级保留。
/// 接线方在 AppState 持有或直接用 shared；开关关闭只影响合并显示、不删数据。
@MainActor
final class CustomCourseStore: ObservableObject {
    static let shared = CustomCourseStore()
    nonisolated static let storageKey = "zk.customCourses.v1"

    @Published private(set) var courses: [CustomCourse] = []
    /// 本地数据损坏读不出时为 true（界面须如实提示，不假装没有自加课）；
    /// 损坏原文在首次写入前备份到 "<key>.corrupt-backup"，不直接覆盖丢数据。
    @Published private(set) var loadFailed = false
    /// 最近一次写入是否成功（写后回读校验）；失败界面如实提示。
    @Published private(set) var lastSaveSucceeded = true

    private let defaults: UserDefaults
    private let key: String
    private var corruptRawData: Data?

    init(defaults: UserDefaults = .standard, key: String = CustomCourseStore.storageKey) {
        self.defaults = defaults
        self.key = key
        load()
    }

    private func load() {
        guard let data = defaults.data(forKey: key) else { return }
        if let decoded = try? JSONDecoder().decode([CustomCourse].self, from: data) {
            courses = CustomCourseSchedule.sortedCustomCourses(decoded.map(\.normalized))
        } else {
            loadFailed = true
            corruptRawData = data
        }
    }

    func course(id: String) -> CustomCourse? {
        courses.first { $0.id == id }
    }

    /// 新增一门（归一化后存）；校验不通过返回 nil 且不落盘。
    @discardableResult
    func add(_ course: CustomCourse) -> CustomCourse? {
        let target = course.normalized
        guard target.validationMessage == nil else { return nil }
        courses = CustomCourseSchedule.sortedCustomCourses(
            courses.filter { $0.id != target.id } + [target])
        persist()
        return target
    }

    /// 画布多段批量新增：一次落盘，返回实际存入的门数。
    @discardableResult
    func add(contentsOf newCourses: [CustomCourse]) -> Int {
        let valid = newCourses.map(\.normalized).filter { $0.validationMessage == nil }
        guard !valid.isEmpty else { return 0 }
        let replacedIDs = Set(valid.map(\.id))
        courses = CustomCourseSchedule.sortedCustomCourses(
            courses.filter { !replacedIDs.contains($0.id) } + valid)
        persist()
        return valid.count
    }

    /// 修改已有自加课（按 id 替换）；不存在或校验不通过返回 false。
    @discardableResult
    func update(_ course: CustomCourse) -> Bool {
        let target = course.normalized
        guard target.validationMessage == nil,
              courses.contains(where: { $0.id == target.id }) else { return false }
        courses = CustomCourseSchedule.sortedCustomCourses(
            courses.map { $0.id == target.id ? target : $0 })
        persist()
        return true
    }

    /// 新增或修改（编辑器保存统一走这里）。
    @discardableResult
    func upsert(_ course: CustomCourse) -> Bool {
        courses.contains(where: { $0.id == course.id })
            ? update(course)
            : add(course) != nil
    }

    func delete(id: String) {
        guard courses.contains(where: { $0.id == id }) else { return }
        courses.removeAll { $0.id == id }
        persist()
    }

    func delete(ids: Set<String>) {
        guard courses.contains(where: { ids.contains($0.id) }) else { return }
        courses.removeAll { ids.contains($0.id) }
        persist()
    }

    private func persist() {
        if let corruptRawData {
            defaults.set(corruptRawData, forKey: key + ".corrupt-backup")
            self.corruptRawData = nil
            loadFailed = false
        }
        guard let data = try? JSONEncoder().encode(courses) else {
            lastSaveSucceeded = false
            return
        }
        defaults.set(data, forKey: key)
        // 写后回读校验：读回能解码且门数一致才算保存成功，不假装已存。
        let readBack = defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([CustomCourse].self, from: $0) }
        lastSaveSucceeded = readBack?.count == courses.count
    }
}
