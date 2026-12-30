import XCTest
@testable import Zhike

/// 课表增强：列表分组、学期筛选口径、课程笔记增删改、调课检测、
/// 颜色自定义优先与恢复默认、开关默认开与本地持久化
/// （独立 UserDefaults suite，不碰真实数据）。
final class ScheduleExtrasTests: XCTestCase {

    private func course(id: String = "a1", name: String = "高等数学",
                        teacher: String = "张老师", room: String = "一教301",
                        weekday: Int = 1, start: Int = 1, end: Int = 2,
                        weeks: String = "1-16周", colorIndex: Int = 0) -> Course {
        Course(id: id, name: name, teacher: teacher, room: room,
               weekday: weekday, startPeriod: start, endPeriod: end,
               weeks: weeks, colorIndex: colorIndex)
    }

    private func grade(name: String, term: String) -> Grade {
        Grade(id: name + term, courseName: name, score: 88, credit: 3, term: term)
    }

    @MainActor
    private func makeStore() -> (store: ScheduleExtrasStore, defaults: UserDefaults) {
        let suite = "com.zhike.tests.scheduleExtras." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return (ScheduleExtrasStore(defaults: defaults), defaults)
    }

    // MARK: - 学年学期筛选

    func testTermLabelParsingAndCurrentTerm() {
        XCTAssertEqual(ScheduleTermFilter.label(forTermKey: "2026-2027-1"),
                       "2026-2027 第1学期")
        XCTAssertEqual(ScheduleTermFilter.label(forTermKey: "2025-2026-2"),
                       "2025-2026 第2学期")
        XCTAssertNil(ScheduleTermFilter.label(forTermKey: "2026"))
        XCTAssertNil(ScheduleTermFilter.label(forTermKey: "x-y-z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let during = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))
        let label = ScheduleTermFilter.currentTermLabel(
            termFirstMonday: ["2026-2027-1": (2026, 8, 31)],
            on: during ?? Date(), calendar: calendar)
        XCTAssertEqual(label, "2026-2027 第1学期")
        XCTAssertNil(ScheduleTermFilter.currentTermLabel(
            termFirstMonday: [:], on: during ?? Date(), calendar: calendar))
    }

    func testHistoricalTermsExcludeCurrentAndSortDescending() {
        let grades = [
            grade(name: "高等数学", term: "2026-2027 第1学期"),
            grade(name: "大学英语", term: "2025-2026 第2学期"),
            grade(name: "体育", term: "2025-2026 第1学期"),
            grade(name: "物理", term: "2025-2026 第2学期"),
            grade(name: "无学期", term: "  "),
        ]
        XCTAssertEqual(
            ScheduleTermFilter.historicalTerms(
                grades: grades, currentLabel: "2026-2027 第1学期"),
            ["2025-2026 第2学期", "2025-2026 第1学期"])
        XCTAssertTrue(ScheduleTermFilter.isCurrentTerm(
            selection: "", currentLabel: "2026-2027 第1学期"))
        XCTAssertTrue(ScheduleTermFilter.isCurrentTerm(
            selection: "2026-2027 第1学期", currentLabel: "2026-2027 第1学期"))
        XCTAssertFalse(ScheduleTermFilter.isCurrentTerm(
            selection: "2025-2026 第2学期", currentLabel: "2026-2027 第1学期"))
        let picked = ScheduleTermFilter.grades(
            forTerm: "2025-2026 第2学期", in: grades)
        XCTAssertEqual(picked.map { $0.courseName }, ["大学英语", "物理"])
    }

    // MARK: - 列表分组

    func testListGroupingOrdersWeekdaysAndKeepsUnscheduled() {
        let courses = [
            course(id: "c3", name: "晚课", weekday: 3, start: 9, end: 10),
            course(id: "c1", name: "早课", weekday: 1, start: 3, end: 4),
            course(id: "c2", name: "晨课", weekday: 1, start: 1, end: 2),
            course(id: "c4", name: "待定课", weekday: 0, start: 0, end: 0),
        ]
        let sections = ScheduleListGrouping.sections(courses: courses)
        XCTAssertEqual(sections.map { $0.title }, ["周一", "周三", "未排时间"])
        XCTAssertEqual(sections.first?.courses.map { $0.name }, ["晨课", "早课"])
        XCTAssertEqual(sections.last?.courses.map { $0.name }, ["待定课"])
        XCTAssertTrue(ScheduleListGrouping.sections(courses: []).isEmpty)
    }

    // MARK: - 颜色解析

    func testColorResolverCustomWinsOverAdaptive() {
        let target = course(colorIndex: 2)
        let key = ScheduleCourseKey.key(for: target)
        XCTAssertEqual(CourseColorResolver.resolvedIndex(
            course: target, customColors: [key: 7], enabled: true), 7)
        // 开关关回落自适应色，自定义值保留不删
        XCTAssertEqual(CourseColorResolver.resolvedIndex(
            course: target, customColors: [key: 7], enabled: false), 2)
        XCTAssertEqual(CourseColorResolver.resolvedIndex(
            course: target, customColors: [:], enabled: true), 2)
        // 越界自定义下标钳制到色板内
        XCTAssertEqual(CourseColorResolver.resolvedIndex(
            course: target, customColors: [key: 99], enabled: true),
            CourseColorResolver.paletteCount - 1)
        // 自加课不被教务颜色自定义覆盖
        let custom = course(id: "custom-1", name: "社团", colorIndex: 5)
        let customKey = ScheduleCourseKey.key(for: custom)
        XCTAssertEqual(CourseColorResolver.resolvedIndex(
            course: custom, customColors: [customKey: 1], enabled: true), 5)
        XCTAssertFalse(CourseColorResolver.hasCustomColor(
            course: custom, customColors: [customKey: 1]))
    }

    // MARK: - 调课检测

    func testDetectorMarksTimeAndRoomChange() {
        let old = [course()]
        let moved = [course(room: "二教205", weekday: 3, start: 3, end: 4)]
        let marks = ScheduleChangeDetector.detect(old: old, new: moved)
        XCTAssertEqual(marks.count, 1)
        XCTAssertEqual(marks.first?.courseName, "高等数学")
        XCTAssertEqual(marks.first?.source, .snapshotDiff)
        let detail = marks.first?.detail ?? ""
        XCTAssertTrue(detail.contains("原 周一第1-2节"))
        XCTAssertTrue(detail.contains("现 周三第3-4节"))
        XCTAssertTrue(detail.contains("二教205"))
    }

    func testDetectorIgnoresUnchangedNewAndRemovedCourses() {
        let base = [course(), course(id: "a2", name: "大学英语", weekday: 2)]
        XCTAssertTrue(ScheduleChangeDetector.detect(old: base, new: base).isEmpty)
        // 新增课程不算调课
        let added = base + [course(id: "a3", name: "新课", weekday: 4)]
        XCTAssertTrue(ScheduleChangeDetector.detect(old: base, new: added).isEmpty)
        // 课程消失无处标记
        XCTAssertTrue(ScheduleChangeDetector.detect(
            old: base, new: [course()]).isEmpty)
        // 同课多时段顺序变化不算调课
        let twoSessions = [course(id: "a1"), course(id: "a9", weekday: 3, start: 5, end: 6)]
        XCTAssertTrue(ScheduleChangeDetector.detect(
            old: twoSessions, new: Array(twoSessions.reversed())).isEmpty)
    }

    func testDetectorMarksTeacherChange() {
        let marks = ScheduleChangeDetector.detect(
            old: [course()], new: [course(teacher: "李老师")])
        XCTAssertEqual(marks.count, 1)
        XCTAssertTrue((marks.first?.detail ?? "").contains("教师 张老师 → 李老师"))
    }

    func testChangeLogMarksOnlyNamedScheduleEntries() {
        let named = AcademicNotice(
            id: "change-1", title: "教务数据变动", dateText: "12月30日 10:00",
            body: "课表调课：高等数学改到周三", isChangeLog: true)
        let countOnly = AcademicNotice(
            id: "change-2", title: "教务数据变动", dateText: "12月30日 10:00",
            body: "课表变更 2 条", isChangeLog: true)
        let gradeOnly = AcademicNotice(
            id: "change-3", title: "教务数据变动", dateText: "12月30日 10:00",
            body: "成绩新增 1 条：高等数学", isChangeLog: true)
        let marks = ScheduleChangeDetector.changeLogMarks(
            notices: [named, countOnly, gradeOnly], courses: [course()])
        XCTAssertEqual(marks.count, 1)
        XCTAssertEqual(marks.first?.source, .changeLog)
        XCTAssertTrue((marks.first?.detail ?? "").contains("高等数学"))
    }

    // MARK: - Store：开关与视图模式

    @MainActor
    func testSwitchesDefaultOnAndPersist() {
        let (store, defaults) = makeStore()
        XCTAssertTrue(store.listViewEnabled)
        XCTAssertTrue(store.termFilterEnabled)
        XCTAssertTrue(store.courseNotesEnabled)
        XCTAssertTrue(store.rescheduleMarkEnabled)
        XCTAssertTrue(store.courseColorEnabled)
        XCTAssertEqual(store.viewMode, "grid")
        store.listViewEnabled = false
        store.viewMode = "list"
        store.viewMode = "bogus"
        XCTAssertEqual(store.viewMode, "grid")
        store.viewMode = "list"
        let reloaded = ScheduleExtrasStore(defaults: defaults)
        XCTAssertFalse(reloaded.listViewEnabled)
        XCTAssertTrue(reloaded.termFilterEnabled)
        XCTAssertEqual(reloaded.viewMode, "list")
    }

    // MARK: - Store：笔记增删改与持久化

    @MainActor
    func testNotesCRUDAndPersistence() {
        let (store, defaults) = makeStore()
        let monday = course(id: "a1")
        let wednesday = course(id: "a9", weekday: 3, start: 5, end: 6)
        XCTAssertNil(store.addNote(course: monday, text: "   "))
        let first = store.addNote(course: monday, text: "作业第三章")
        XCTAssertNotNil(first)
        // 同名课程不同时段共享笔记（按课名归并，调课不丢）
        XCTAssertEqual(store.noteCount(for: wednesday), 1)
        let second = store.addNote(course: wednesday, text: "复习重点")
        XCTAssertEqual(store.notes(for: monday).count, 2)
        guard let first, let second else { return }
        XCTAssertTrue(store.updateNote(id: first.id, text: "作业第三、四章"))
        XCTAssertFalse(store.updateNote(id: first.id, text: "  "))
        XCTAssertFalse(store.updateNote(id: "missing", text: "x"))
        store.deleteNote(id: second.id)
        XCTAssertEqual(store.notes(for: monday).map { $0.text }, ["作业第三、四章"])
        let reloaded = ScheduleExtrasStore(defaults: defaults)
        XCTAssertEqual(reloaded.notes(for: monday).map { $0.text }, ["作业第三、四章"])
        XCTAssertTrue(reloaded.lastSaveSucceeded)
    }

    // MARK: - Store：颜色自定义与恢复默认

    @MainActor
    func testCustomColorSetResetAndPersistence() {
        let (store, defaults) = makeStore()
        let target = course(colorIndex: 2)
        let otherSession = course(id: "a9", weekday: 3, colorIndex: 2)
        XCTAssertEqual(store.resolvedColorIndex(for: target), 2)
        XCTAssertTrue(store.setCustomColor(course: target, index: 7))
        XCTAssertEqual(store.resolvedColorIndex(for: target), 7)
        XCTAssertEqual(store.resolvedColorIndex(for: otherSession), 7)
        // 关开关回落自适应，重新开启自定义仍在
        store.courseColorEnabled = false
        XCTAssertEqual(store.resolvedColorIndex(for: target), 2)
        store.courseColorEnabled = true
        XCTAssertEqual(store.resolvedColorIndex(for: target), 7)
        // 自加课拒绝走教务颜色自定义
        XCTAssertFalse(store.setCustomColor(
            course: course(id: "custom-1", name: "社团"), index: 1))
        let reloaded = ScheduleExtrasStore(defaults: defaults)
        XCTAssertEqual(reloaded.resolvedColorIndex(for: target), 7)
        reloaded.resetCustomColor(course: target)
        XCTAssertEqual(reloaded.resolvedColorIndex(for: target), 2)
        XCTAssertFalse(reloaded.hasCustomColor(for: target))
        reloaded.setCustomColor(course: target, index: 3)
        reloaded.setCustomColor(course: course(id: "b1", name: "大学英语"), index: 4)
        XCTAssertEqual(reloaded.customColors.count, 2)
        reloaded.resetAllCustomColors()
        XCTAssertTrue(reloaded.customColors.isEmpty)
    }

    // MARK: - Store：调课观察基线

    @MainActor
    func testObserveBaselineThenMarkAndClear() {
        let (store, defaults) = makeStore()
        let original = [course()]
        // 首次只建基线，不追溯标记
        store.observeAcademicCourses(original, owner: "2026001")
        XCTAssertNil(store.mark(for: course()))
        // 空课表不动基线（刷新失败不误判）
        store.observeAcademicCourses([], owner: "2026001")
        let moved = [course(room: "二教205", weekday: 3, start: 3, end: 4)]
        store.observeAcademicCourses(moved, owner: "2026001")
        XCTAssertNotNil(store.mark(for: moved[0]))
        // 标记持久化，重启后仍在；清除后消失
        let reloaded = ScheduleExtrasStore(defaults: defaults)
        XCTAssertNotNil(reloaded.mark(for: moved[0]))
        reloaded.clearMark(for: moved[0])
        XCTAssertNil(reloaded.mark(for: moved[0]))
        // 基线已跟随到新课表，同一数据再观察不重复标记
        reloaded.observeAcademicCourses(moved, owner: "2026001")
        XCTAssertNil(reloaded.mark(for: moved[0]))
    }

    @MainActor
    func testObserveOwnerChangeResetsBaselineAndMarks() {
        let (store, _) = makeStore()
        store.observeAcademicCourses([course()], owner: "2026001")
        store.observeAcademicCourses(
            [course(room: "二教205", weekday: 3)], owner: "2026001")
        XCTAssertNotNil(store.mark(for: course()))
        // 换账号：重置基线与标记，不把上一账号课表差异误标
        store.observeAcademicCourses([course(room: "三教101")], owner: "2026002")
        XCTAssertNil(store.mark(for: course()))
    }

    @MainActor
    func testObserveSwitchOffFollowsBaselineWithoutMarking() {
        let (store, _) = makeStore()
        store.observeAcademicCourses([course()], owner: "2026001")
        store.rescheduleMarkEnabled = false
        let moved = [course(room: "二教205", weekday: 3, start: 3, end: 4)]
        store.observeAcademicCourses(moved, owner: "2026001")
        XCTAssertNil(store.mark(for: moved[0]))
        // 重新开启后从当前课表对比，关闭期间的变化不补标
        store.rescheduleMarkEnabled = true
        store.observeAcademicCourses(moved, owner: "2026001")
        XCTAssertNil(store.mark(for: moved[0]))
    }

    @MainActor
    func testCorruptNotesDataIsFlaggedAndBackedUp() {
        let (store, defaults) = makeStore()
        defaults.set(Data("not-json".utf8), forKey: "zk.courseNotes.v1")
        let corrupted = ScheduleExtrasStore(defaults: defaults)
        XCTAssertTrue(corrupted.loadFailed)
        XCTAssertTrue(corrupted.notes.isEmpty)
        _ = store
        corrupted.addNote(course: course(), text: "新笔记")
        XCTAssertFalse(corrupted.loadFailed)
        XCTAssertNotNil(defaults.data(forKey: "zk.courseNotes.v1.corrupt-backup"))
        XCTAssertEqual(corrupted.noteCount(for: course()), 1)
    }
}
