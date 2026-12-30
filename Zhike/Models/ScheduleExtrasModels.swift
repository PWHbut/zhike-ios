import Foundation
import Combine

// MARK: - 课表增强模型（列表视图/学期筛选/课程笔记/调课标记/课程颜色自定义）
//
// 全部本地派生层：笔记、自定义颜色、调课标记与课表基线只存本机
// UserDefaults，不回写教务，教务刷新/退出登录不清（同自加课口径）。
// 教务 Course 无学期字段：学期筛选按现有 grades.term 口径如实处理——
// 当前学期显示课表，历史学期只显示该学期已出成绩课程并注明接口限制，
// 不编造历史排课。调课标记靠与上次同步课表的本地快照 diff +
// 变动留档中点名课程的条目，首次启用只建基线、不追溯标记。

/// 课程稳定键：教务课 id 含序号、刷新后可能漂移，且同课多时段 id 不同，
/// 笔记/颜色/调课标记一律按课名归并（同课同色、调课后笔记不丢）；
/// 自加课 id 本身稳定，按 id 区分同名自加课。
enum ScheduleCourseKey {
    static func key(for course: Course) -> String {
        if CustomCourse.isCustomID(course.id) {
            return "custom:" + course.id
        }
        return "name:" + normalizedName(course.name)
    }

    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isAcademic(_ course: Course) -> Bool {
        !CustomCourse.isCustomID(course.id)
    }
}

/// 一条课程笔记（本地持久化，可增删改）。
struct CourseNote: Identifiable, Codable, Hashable {
    var id: String
    var courseKey: String
    /// 写入时的课名快照，课程改名/消失后笔记仍可辨认归属。
    var courseName: String
    var text: String
    var createdAt: Date
    var updatedAt: Date
}

/// 调课标记：与上次课表对比出的时间/教室/周次/教师变更，
/// 或变动留档中点名该课程的条目。用户在课程详情可清除。
struct RescheduleMark: Identifiable, Codable, Hashable {
    enum Source: String, Codable, Hashable {
        case snapshotDiff
        case changeLog

        var label: String {
            switch self {
            case .snapshotDiff: return "与上次同步课表对比"
            case .changeLog: return "教务变动留档"
            }
        }
    }

    var id: String
    var courseKey: String
    var courseName: String
    /// 人话详情，如「原 周一第1-2节 · 一教301（1-16周）→ 现 周三第3-4节 · 二教205（1-16周）」。
    var detail: String
    var detectedAt: Date
    var source: Source
}

// MARK: - 学年学期筛选（grades.term 口径）

enum ScheduleTermFilter {
    /// 当前学期标签，与 Grade.term 同格式（如「2026-2027 第1学期」）；
    /// 来源为 CourseSchedule.termFirstMonday 的学期键，无数据返回 nil。
    static func currentTermLabel(
        termFirstMonday: [String: (Int, Int, Int)] = CourseSchedule.termFirstMonday,
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        let entries: [(key: String, start: Date)] = termFirstMonday.compactMap { key, ymd in
            guard label(forTermKey: key) != nil,
                  let start = calendar.date(from: DateComponents(
                      year: ymd.0, month: ymd.1, day: ymd.2)) else { return nil }
            return (key: key, start: start)
        }.sorted { $0.start < $1.start }
        guard !entries.isEmpty else { return nil }
        // 已开学（或临近开学 30 天内）的学期里取最近一期；全在未来取最早一期。
        let horizon = date.addingTimeInterval(30 * 24 * 60 * 60)
        let started = entries.filter { $0.start <= horizon }
        let picked = started.last ?? entries.first
        guard let picked else { return nil }
        return label(forTermKey: picked.key)
    }

    /// 学期键「2026-2027-1」→「2026-2027 第1学期」；格式不符返回 nil。
    static func label(forTermKey key: String) -> String? {
        let parts = key.split(separator: "-")
        guard parts.count == 3, Int(parts[0]) != nil, Int(parts[1]) != nil,
              Int(parts[2]) != nil else { return nil }
        return "\(parts[0])-\(parts[1]) 第\(parts[2])学期"
    }

    /// 历史学期选项：成绩里出现过、且不是当前学期的 term，新到旧排序。
    /// 当前学期由界面单独置顶展示，不在此重复。
    static func historicalTerms(grades: [Grade], currentLabel: String?) -> [String] {
        let terms = Set(grades.map { $0.term.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != currentLabel })
        return terms.sorted(by: >)
    }

    /// 选择是否指向当前学期：空选择（默认）或选中当前学期标签都算当前，
    /// 只有选中历史学期才离开当前课表。
    static func isCurrentTerm(selection: String, currentLabel: String?) -> Bool {
        let picked = selection.trimmingCharacters(in: .whitespaces)
        return picked.isEmpty || picked == currentLabel
    }

    /// 历史学期下可如实展示的数据：该学期已出成绩课程（按课名排序）。
    /// 教务课表接口只返回当前学期排课，历史学期无排课数据、不编造。
    static func grades(forTerm term: String, in grades: [Grade]) -> [Grade] {
        grades.filter { $0.term.trimmingCharacters(in: .whitespaces) == term }
            .sorted { $0.courseName < $1.courseName }
    }
}

// MARK: - 列表视图分组

enum ScheduleListGrouping {
    struct Section: Equatable {
        var weekday: Int
        var title: String
        var courses: [Course]
    }

    /// 按周一到周日分组（组内按节次排序）；weekday 不在 1...7 的
    /// 未排时间课程单独成组放最后，网格视图看不到的课在列表不丢。
    static func sections(courses: [Course]) -> [Section] {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        var result: [Section] = []
        for weekday in 1...7 {
            let group = sorted(courses.filter { $0.weekday == weekday })
            if !group.isEmpty {
                result.append(Section(weekday: weekday, title: names[weekday - 1],
                                      courses: group))
            }
        }
        let unscheduled = sorted(courses.filter { !(1...7).contains($0.weekday) })
        if !unscheduled.isEmpty {
            result.append(Section(weekday: 0, title: "未排时间", courses: unscheduled))
        }
        return result
    }

    private static func sorted(_ courses: [Course]) -> [Course] {
        courses.sorted {
            if $0.startPeriod != $1.startPeriod { return $0.startPeriod < $1.startPeriod }
            if $0.endPeriod != $1.endPeriod { return $0.endPeriod < $1.endPeriod }
            return $0.name < $1.name
        }
    }
}

// MARK: - 课程颜色自定义（自定义优先于自适应色）

enum CourseColorResolver {
    /// 可选色数与 ZK.coursePalette 的 12 色精选色板一致，下标稳定。
    static let paletteCount = 12

    /// 解析实际显示的颜色下标：功能开启且教务课有自定义色时用自定义，
    /// 否则回落课程自适应色（colorIndex，超出 12 由黄金角生成）。
    /// 自加课颜色在自加课编辑里维护，不受此处覆盖。
    static func resolvedIndex(course: Course,
                              customColors: [String: Int],
                              enabled: Bool) -> Int {
        guard enabled, ScheduleCourseKey.isAcademic(course),
              let custom = customColors[ScheduleCourseKey.key(for: course)] else {
            return course.colorIndex
        }
        return min(max(custom, 0), paletteCount - 1)
    }

    static func hasCustomColor(course: Course, customColors: [String: Int]) -> Bool {
        ScheduleCourseKey.isAcademic(course)
            && customColors[ScheduleCourseKey.key(for: course)] != nil
    }
}

// MARK: - 调课检测（快照 diff + 变动留档点名）

enum ScheduleChangeDetector {
    /// 单个时段的人话描述，如「周一第1-2节 · 一教301（1-16周）」。
    static func sessionText(_ course: Course) -> String {
        let weekday = (1...7).contains(course.weekday)
            ? ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][course.weekday - 1]
            : "未排时间"
        var parts = ["\(weekday)第\(course.startPeriod)-\(course.endPeriod)节"]
        if !course.room.isEmpty { parts.append(course.room) }
        var text = parts.joined(separator: " · ")
        if !course.weeks.isEmpty { text += "（\(course.weeks)）" }
        return text
    }

    private static func signature(_ course: Course) -> String {
        "\(course.weekday)|\(course.startPeriod)|\(course.endPeriod)"
            + "|\(course.room)|\(course.weeks)"
    }

    private static func groupedByKey(_ courses: [Course]) -> [String: [Course]] {
        Dictionary(grouping: courses.filter { ScheduleCourseKey.isAcademic($0) },
                   by: { ScheduleCourseKey.key(for: $0) })
    }

    /// 对比上次课表与本次课表：同名课程时段集合（星期/节次/教室/周次）
    /// 或教师变化即生成调课标记。新增课程不算调课，消失课程无处标记，
    /// 两者都不生成（新增/减少已由教务变动告知覆盖）。
    static func detect(old: [Course], new: [Course], now: Date = Date()) -> [RescheduleMark] {
        let oldGroups = groupedByKey(old)
        let newGroups = groupedByKey(new)
        var marks: [RescheduleMark] = []
        for (key, newCourses) in newGroups {
            guard let oldCourses = oldGroups[key], !oldCourses.isEmpty,
                  let sample = newCourses.first else { continue }
            let oldSignatures = oldCourses.map { signature($0) }.sorted()
            let newSignatures = newCourses.map { signature($0) }.sorted()
            let oldTeachers = Set(oldCourses.map { $0.teacher }.filter { !$0.isEmpty })
            let newTeachers = Set(newCourses.map { $0.teacher }.filter { !$0.isEmpty })
            guard oldSignatures != newSignatures || oldTeachers != newTeachers else {
                continue
            }
            var detailParts: [String] = []
            if oldSignatures != newSignatures {
                let before = oldCourses.sorted { signature($0) < signature($1) }
                    .map { sessionText($0) }.joined(separator: "；")
                let after = newCourses.sorted { signature($0) < signature($1) }
                    .map { sessionText($0) }.joined(separator: "；")
                detailParts.append("原 \(before) → 现 \(after)")
            }
            if oldTeachers != newTeachers {
                detailParts.append(
                    "教师 \(oldTeachers.sorted().joined(separator: "、"))"
                        + " → \(newTeachers.sorted().joined(separator: "、"))")
            }
            marks.append(RescheduleMark(
                id: "snapshot:" + key,
                courseKey: key,
                courseName: sample.name,
                detail: detailParts.joined(separator: "；"),
                detectedAt: now,
                source: .snapshotDiff))
        }
        return marks.sorted { $0.courseName < $1.courseName }
    }

    /// 变动留档里点名课程的条目转调课标记：须是变动留档、正文提到
    /// 课表/调课且包含课名（单字课名易误命中，要求至少 2 字）。
    /// 现有留档正文只有增减条数时不会命中，不把整表变动误标到每门课。
    static func changeLogMarks(notices: [AcademicNotice],
                               courses: [Course],
                               now: Date = Date()) -> [RescheduleMark] {
        let academic = groupedByKey(courses)
        var marks: [RescheduleMark] = []
        for notice in notices where notice.isChangeLog {
            let body = notice.title + " " + notice.body
            guard body.contains("课表") || body.contains("调课") else { continue }
            for (key, group) in academic {
                guard let sample = group.first,
                      sample.name.count >= 2, body.contains(sample.name) else { continue }
                marks.append(RescheduleMark(
                    id: "changelog:\(notice.id):\(key)",
                    courseKey: key,
                    courseName: sample.name,
                    detail: notice.body.isEmpty ? notice.title : notice.body,
                    detectedAt: now,
                    source: .changeLog))
            }
        }
        return marks
    }
}

// MARK: - 本地持久化 Store（开关默认开，本地选择至上）

@MainActor
final class ScheduleExtrasStore: ObservableObject {
    /// 截图模式走隔离存储域（同 AppState），不读不写真实笔记/颜色/标记。
    static let shared: ScheduleExtrasStore = {
        if ScreenshotPage.current != nil {
            let suite = UserDefaults(suiteName: "com.zhike.app.screenshots") ?? .standard
            return ScheduleExtrasStore(defaults: suite)
        }
        return ScheduleExtrasStore()
    }()

    private enum Keys {
        static let notes = "zk.courseNotes.v1"
        static let customColors = "zk.courseCustomColors.v1"
        static let marks = "zk.rescheduleMarks.v1"
        static let baseline = "zk.scheduleBaseline.v1"
        static let baselineOwner = "zk.scheduleBaselineOwner.v1"
        static let listViewEnabled = "zk.scheduleListViewEnabled"
        static let termFilterEnabled = "zk.scheduleTermFilterEnabled"
        static let courseNotesEnabled = "zk.courseNotesEnabled"
        static let rescheduleMarkEnabled = "zk.rescheduleMarkEnabled"
        static let courseColorEnabled = "zk.courseColorEnabled"
        static let viewMode = "zk.scheduleViewMode"
    }

    @Published private(set) var notes: [CourseNote] = []
    @Published private(set) var customColors: [String: Int] = [:]
    @Published private(set) var rescheduleMarks: [RescheduleMark] = []
    /// 本地数据损坏读不出时为 true，界面如实提示；损坏原文首次写入前备份。
    @Published private(set) var loadFailed = false
    @Published private(set) var lastSaveSucceeded = true

    // 五个新功能开关，默认开；关只隐藏/停用对应呈现，不删本地数据。
    @Published var listViewEnabled: Bool = true {
        didSet { defaults.set(listViewEnabled, forKey: Keys.listViewEnabled) }
    }
    @Published var termFilterEnabled: Bool = true {
        didSet { defaults.set(termFilterEnabled, forKey: Keys.termFilterEnabled) }
    }
    @Published var courseNotesEnabled: Bool = true {
        didSet { defaults.set(courseNotesEnabled, forKey: Keys.courseNotesEnabled) }
    }
    @Published var rescheduleMarkEnabled: Bool = true {
        didSet { defaults.set(rescheduleMarkEnabled, forKey: Keys.rescheduleMarkEnabled) }
    }
    @Published var courseColorEnabled: Bool = true {
        didSet { defaults.set(courseColorEnabled, forKey: Keys.courseColorEnabled) }
    }
    /// 课表视图模式偏好：grid（整周网格）/ list（按星期列表），跨启动保留。
    @Published var viewMode: String = "grid" {
        didSet {
            if !["grid", "list"].contains(viewMode) { viewMode = "grid" }
            defaults.set(viewMode, forKey: Keys.viewMode)
        }
    }

    private let defaults: UserDefaults
    private var baseline: [Course] = []
    private var baselineOwner = ""
    private var corruptBackups: [String: Data] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        notes = loadValue(key: Keys.notes, fallback: [CourseNote]())
        customColors = loadValue(key: Keys.customColors, fallback: [String: Int]())
        rescheduleMarks = loadValue(key: Keys.marks, fallback: [RescheduleMark]())
        baseline = loadValue(key: Keys.baseline, fallback: [Course]())
        baselineOwner = defaults.string(forKey: Keys.baselineOwner) ?? ""
        listViewEnabled = defaults.object(forKey: Keys.listViewEnabled) as? Bool ?? true
        termFilterEnabled = defaults.object(forKey: Keys.termFilterEnabled) as? Bool ?? true
        courseNotesEnabled = defaults.object(forKey: Keys.courseNotesEnabled) as? Bool ?? true
        rescheduleMarkEnabled = defaults.object(forKey: Keys.rescheduleMarkEnabled) as? Bool ?? true
        courseColorEnabled = defaults.object(forKey: Keys.courseColorEnabled) as? Bool ?? true
        let savedMode = defaults.string(forKey: Keys.viewMode) ?? "grid"
        viewMode = ["grid", "list"].contains(savedMode) ? savedMode : "grid"
    }

    // MARK: 笔记增删改

    func notes(for course: Course) -> [CourseNote] {
        let key = ScheduleCourseKey.key(for: course)
        return notes.filter { $0.courseKey == key }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func noteCount(for course: Course) -> Int {
        let key = ScheduleCourseKey.key(for: course)
        return notes.filter { $0.courseKey == key }.count
    }

    @discardableResult
    func addNote(course: Course, text: String, now: Date = Date()) -> CourseNote? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let note = CourseNote(id: UUID().uuidString,
                              courseKey: ScheduleCourseKey.key(for: course),
                              courseName: course.name,
                              text: trimmed,
                              createdAt: now,
                              updatedAt: now)
        notes.append(note)
        persistValue(notes, key: Keys.notes)
        return note
    }

    @discardableResult
    func updateNote(id: String, text: String, now: Date = Date()) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        notes[index].text = trimmed
        notes[index].updatedAt = now
        persistValue(notes, key: Keys.notes)
        return true
    }

    func deleteNote(id: String) {
        guard notes.contains(where: { $0.id == id }) else { return }
        notes.removeAll { $0.id == id }
        persistValue(notes, key: Keys.notes)
    }

    // MARK: 颜色自定义与恢复默认

    func resolvedColorIndex(for course: Course) -> Int {
        CourseColorResolver.resolvedIndex(course: course,
                                          customColors: customColors,
                                          enabled: courseColorEnabled)
    }

    func hasCustomColor(for course: Course) -> Bool {
        CourseColorResolver.hasCustomColor(course: course, customColors: customColors)
    }

    /// 给教务课设自定义色（同名多时段一并生效）；自加课不走此处。
    @discardableResult
    func setCustomColor(course: Course, index: Int) -> Bool {
        guard ScheduleCourseKey.isAcademic(course) else { return false }
        customColors[ScheduleCourseKey.key(for: course)] =
            min(max(index, 0), CourseColorResolver.paletteCount - 1)
        persistValue(customColors, key: Keys.customColors)
        return true
    }

    /// 恢复该课默认（自适应）颜色。
    func resetCustomColor(course: Course) {
        let key = ScheduleCourseKey.key(for: course)
        guard customColors[key] != nil else { return }
        customColors.removeValue(forKey: key)
        persistValue(customColors, key: Keys.customColors)
    }

    /// 恢复全部课程默认颜色。
    func resetAllCustomColors() {
        guard !customColors.isEmpty else { return }
        customColors = [:]
        persistValue(customColors, key: Keys.customColors)
    }

    // MARK: 调课标记

    func mark(for course: Course) -> RescheduleMark? {
        let key = ScheduleCourseKey.key(for: course)
        return rescheduleMarks.filter { $0.courseKey == key }
            .sorted { $0.detectedAt > $1.detectedAt }.first
    }

    func clearMark(for course: Course) {
        let key = ScheduleCourseKey.key(for: course)
        guard rescheduleMarks.contains(where: { $0.courseKey == key }) else { return }
        rescheduleMarks.removeAll { $0.courseKey == key }
        persistValue(rescheduleMarks, key: Keys.marks)
    }

    /// 同步后观察教务课表：与基线 diff 生成调课标记并更新基线。
    /// 首次（无基线）只建基线不追溯；空课表不动基线（防刷新失败误判）；
    /// 换账号重置基线与标记（防串号误标），笔记/颜色同自加课口径保留；
    /// 开关关闭时只跟随更新基线、不生成标记，重新开启从当前课表对比。
    func observeAcademicCourses(_ courses: [Course],
                                notices: [AcademicNotice] = [],
                                owner: String = "",
                                now: Date = Date()) {
        guard !courses.isEmpty else { return }
        let trimmedOwner = owner.trimmingCharacters(in: .whitespaces)
        if !baselineOwner.isEmpty, !trimmedOwner.isEmpty,
           baselineOwner != trimmedOwner {
            baseline = courses
            baselineOwner = trimmedOwner
            rescheduleMarks = []
            persistValue(baseline, key: Keys.baseline)
            persistValue(rescheduleMarks, key: Keys.marks)
            defaults.set(baselineOwner, forKey: Keys.baselineOwner)
            return
        }
        if rescheduleMarkEnabled {
            var merged = rescheduleMarks
            if !baseline.isEmpty {
                let detected = ScheduleChangeDetector.detect(
                    old: baseline, new: courses, now: now)
                let detectedKeys = Set(detected.map { $0.courseKey })
                merged.removeAll {
                    $0.source == .snapshotDiff && detectedKeys.contains($0.courseKey)
                }
                merged.append(contentsOf: detected)
            }
            let logMarks = ScheduleChangeDetector.changeLogMarks(
                notices: notices, courses: courses, now: now)
            let knownIDs = Set(merged.map { $0.id })
            merged.append(contentsOf: logMarks.filter { !knownIDs.contains($0.id) })
            if merged != rescheduleMarks {
                rescheduleMarks = merged
                persistValue(rescheduleMarks, key: Keys.marks)
            }
        }
        if baseline != courses {
            baseline = courses
            persistValue(baseline, key: Keys.baseline)
        }
        if !trimmedOwner.isEmpty, baselineOwner != trimmedOwner {
            baselineOwner = trimmedOwner
            defaults.set(baselineOwner, forKey: Keys.baselineOwner)
        }
    }

    // MARK: 持久化（写后回读校验，损坏原文备份不直接覆盖）

    private func loadValue<T: Decodable>(key: String, fallback: T) -> T {
        guard let data = defaults.data(forKey: key) else { return fallback }
        if let decoded = try? JSONDecoder().decode(T.self, from: data) {
            return decoded
        }
        loadFailed = true
        corruptBackups[key] = data
        return fallback
    }

    private func persistValue<T: Codable & Equatable>(_ value: T, key: String) {
        if let corrupt = corruptBackups[key] {
            defaults.set(corrupt, forKey: key + ".corrupt-backup")
            corruptBackups.removeValue(forKey: key)
            if corruptBackups.isEmpty { loadFailed = false }
        }
        guard let data = try? JSONEncoder().encode(value) else {
            lastSaveSucceeded = false
            return
        }
        defaults.set(data, forKey: key)
        let readBack = defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        lastSaveSucceeded = readBack == value
    }
}
