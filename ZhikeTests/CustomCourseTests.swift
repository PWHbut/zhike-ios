import XCTest
@testable import Zhike

/// 自加课/画布排课：模型归一化、周次/单双周、冲突检测、合并派生、
/// 画布选区拆段、本地持久化（独立 UserDefaults suite，不碰真实数据）。
final class CustomCourseTests: XCTestCase {

    private func academic(id: String = "a1", name: String = "高等数学",
                          weekday: Int = 1, start: Int = 1, end: Int = 2,
                          weeks: String = "1-16周") -> Course {
        Course(id: id, name: name, teacher: "张老师", room: "一教301",
               weekday: weekday, startPeriod: start, endPeriod: end,
               weeks: weeks, colorIndex: 0)
    }

    private func custom(name: String = "社团活动", weekday: Int = 1,
                        start: Int = 1, end: Int = 2,
                        startWeek: Int = 1, endWeek: Int = 16,
                        parity: CustomCourseWeekParity = .all) -> CustomCourse {
        CustomCourse(name: name, teacher: "", room: "活动室", weekday: weekday,
                     startPeriod: start, endPeriod: end,
                     startWeek: startWeek, endWeek: endWeek, parity: parity,
                     colorIndex: 3)
    }

    // MARK: - 模型归一化与周次

    func testNormalizationClampsAndTrims() {
        let messy = CustomCourse(id: "", name: "  选修课 ", teacher: " 李老师",
                                 room: " 302 ", weekday: 9, startPeriod: 0,
                                 endPeriod: 99, startWeek: 0, endWeek: 99,
                                 parity: .all, colorIndex: 13, note: " 备注 ")
        let normalized = messy.normalized
        XCTAssertTrue(CustomCourse.isCustomID(normalized.id))
        XCTAssertEqual(normalized.name, "选修课")
        XCTAssertEqual(normalized.teacher, "李老师")
        XCTAssertEqual(normalized.weekday, 7)
        XCTAssertEqual(normalized.startPeriod, 1)
        XCTAssertEqual(normalized.endPeriod, CustomCourse.maxPeriod)
        XCTAssertEqual(normalized.startWeek, 1)
        XCTAssertEqual(normalized.endWeek, CustomCourse.maxWeek)
        // 颜色序号不限 12：13 保留原值，由黄金角生成色，不再取模撞回 1
        XCTAssertEqual(normalized.colorIndex, 13)
        // 起止倒置纠正：结束不早于开始
        let inverted = custom(start: 5, end: 3, startWeek: 10, endWeek: 4).normalized
        XCTAssertEqual(inverted.endPeriod, 5)
        XCTAssertEqual(inverted.endWeek, 10)
    }

    func testWeeksDescriptionRoundTripsThroughParseWeeks() {
        XCTAssertEqual(custom().weeksDescription, "1-16周")
        XCTAssertEqual(custom(parity: .odd).weeksDescription, "1-16周单")
        XCTAssertEqual(custom(parity: .even).weeksDescription, "1-16周双")
        XCTAssertEqual(custom(startWeek: 5, endWeek: 5).weeksDescription, "5周")
        for parity in CustomCourseWeekParity.allCases {
            let course = custom(startWeek: 2, endWeek: 15, parity: parity)
            XCTAssertEqual(CourseSchedule.parseWeeks(course.weeksDescription),
                           course.weekSet,
                           "周次串须能被教务口径解析回同一周集合：\(parity)")
        }
        XCTAssertEqual(custom(parity: .odd).weekSet, Set(stride(from: 1, through: 15, by: 2)))
        XCTAssertEqual(custom(parity: .even).weekSet, Set(stride(from: 2, through: 16, by: 2)))
    }

    func testValidation() {
        XCTAssertNil(custom().validationMessage)
        XCTAssertNotNil(custom(name: "   ").validationMessage)
        // 第 2 周 + 单周 = 无实际上课周，须拦下
        XCTAssertNotNil(custom(startWeek: 2, endWeek: 2, parity: .odd).validationMessage)
        XCTAssertNil(custom(startWeek: 2, endWeek: 3, parity: .odd).validationMessage)
    }

    func testAsCourseKeepsCustomIdentity() {
        let course = custom(parity: .odd)
        let merged = course.asCourse
        XCTAssertEqual(merged.id, course.id)
        XCTAssertTrue(CustomCourse.isCustomID(merged.id))
        XCTAssertEqual(merged.weeks, "1-16周单")
        XCTAssertEqual(merged.weekday, course.weekday)
        XCTAssertEqual(course.scheduleDescription, "周一 第1-2节 · 1-16周单")
    }

    func testDecodingToleratesMissingFields() throws {
        let json = #"{"name":"旧数据课","weekday":3}"#
        let decoded = try JSONDecoder().decode(CustomCourse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.name, "旧数据课")
        XCTAssertEqual(decoded.weekday, 3)
        XCTAssertEqual(decoded.parity, .all)
        XCTAssertTrue(CustomCourse.isCustomID(decoded.id))
    }

    // MARK: - 冲突检测

    func testConflictOnSameWeekdayPeriodAndWeeks() {
        let conflicts = CustomCourseSchedule.conflicts(
            for: custom(start: 2, end: 3), against: [academic()])
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.overlapStartPeriod, 2)
        XCTAssertEqual(conflicts.first?.overlapEndPeriod, 2)
        XCTAssertEqual(conflicts.first?.overlappingWeeks, Array(1...16))
        XCTAssertEqual(conflicts.first?.isWithCustomCourse, false)
        XCTAssertTrue(conflicts.first?.summary.contains("高等数学") ?? false)
    }

    func testNoConflictWhenDisjoint() {
        // 不同星期
        XCTAssertTrue(CustomCourseSchedule.conflicts(
            for: custom(weekday: 2), against: [academic()]).isEmpty)
        // 节次相邻不重叠（1-2 节 vs 3-4 节）
        XCTAssertTrue(CustomCourseSchedule.conflicts(
            for: custom(start: 3, end: 4), against: [academic()]).isEmpty)
        // 周次无交集
        XCTAssertTrue(CustomCourseSchedule.conflicts(
            for: custom(startWeek: 17, endWeek: 20), against: [academic()]).isEmpty)
        // 单双周错开并存不冲突
        XCTAssertTrue(CustomCourseSchedule.conflicts(
            for: custom(parity: .even),
            against: [academic(weeks: "1-16周单")]).isEmpty)
        // 单周对单周冲突且只报单周
        let oddConflicts = CustomCourseSchedule.conflicts(
            for: custom(parity: .odd), against: [academic(weeks: "1-16周单")])
        XCTAssertEqual(oddConflicts.first?.overlappingWeeks,
                       Array(stride(from: 1, through: 15, by: 2)))
    }

    func testConflictAgainstEmptyWeeksMeansEveryWeek() {
        // 教务周次串为空视为每周都上（与 isInWeek 口径一致）
        let conflicts = CustomCourseSchedule.conflicts(
            for: custom(startWeek: 20, endWeek: 22),
            against: [academic(weeks: "")])
        XCTAssertEqual(conflicts.first?.overlappingWeeks, [20, 21, 22])
    }

    func testEditingSelfDoesNotConflictWithItself() {
        let mine = custom()
        let merged = CustomCourseSchedule.mergedCourses(
            academic: [academic(weekday: 2)], custom: [mine])
        XCTAssertTrue(CustomCourseSchedule.conflicts(for: mine, against: merged).isEmpty)
        // 与另一门自加课冲突时标明来源
        let other = custom(name: "另一门")
        let conflicts = CustomCourseSchedule.conflicts(
            for: other, against: merged)
        XCTAssertEqual(conflicts.first?.isWithCustomCourse, true)
    }

    func testConflictingCourseIDsForBadges() {
        let courses = [
            academic(id: "a1", weekday: 1, start: 1, end: 2, weeks: "1-16周单"),
            academic(id: "a2", name: "大学英语", weekday: 1, start: 1, end: 2,
                     weeks: "1-16周双"),
            academic(id: "a3", name: "物理", weekday: 1, start: 2, end: 3, weeks: "1-16周"),
            academic(id: "a4", name: "体育", weekday: 3, start: 1, end: 2, weeks: "1-16周")
        ]
        // a1/a2 单双错开不冲突；a3 与两者节次+周次都重叠；a4 独立
        XCTAssertEqual(CustomCourseSchedule.conflictingCourseIDs(in: courses),
                       ["a1", "a2", "a3"])
        XCTAssertTrue(CustomCourseSchedule.conflictingCourseIDs(in: []).isEmpty)
    }

    func testWeekSummaryCompactsRanges() {
        XCTAssertEqual(CustomCourseSchedule.weekSummary([1, 2, 3, 5]), "第1-3、5周")
        XCTAssertEqual(CustomCourseSchedule.weekSummary([4]), "第4周")
        XCTAssertEqual(CustomCourseSchedule.weekSummary([]), "无重叠周")
        XCTAssertEqual(CustomCourseSchedule.weekSummary([3, 1, 2, 2]), "第1-3周")
    }

    // MARK: - 合并派生

    func testMergedCoursesSortingAndToggle() {
        let academicCourses = [academic(id: "a2", name: "英语", weekday: 2),
                               academic(id: "a1", name: "高数", weekday: 1)]
        let customs = [custom(name: "晚课", weekday: 1, start: 9, end: 10),
                       custom(name: "晨读", weekday: 1, start: 1, end: 1)]
        let merged = CustomCourseSchedule.mergedCourses(
            academic: academicCourses, custom: customs)
        XCTAssertEqual(merged.map(\.name), ["晨读", "高数", "晚课", "英语"])
        XCTAssertEqual(merged.filter { CustomCourse.isCustomID($0.id) }.count, 2)
        // 开关关：只回教务课（排序后），自加课不显示但数据保留在 store
        let disabled = CustomCourseSchedule.mergedCourses(
            academic: academicCourses, custom: customs, enabled: false)
        XCTAssertEqual(disabled.map(\.name), ["高数", "英语"])
    }

    // MARK: - 画布选区

    func testCanvasSelectionNormalizesReverseDrag() {
        let forward = CanvasSelection(anchor: CanvasCell(weekday: 1, period: 1),
                                      current: CanvasCell(weekday: 3, period: 2))
        let reverse = CanvasSelection(anchor: CanvasCell(weekday: 3, period: 2),
                                      current: CanvasCell(weekday: 1, period: 1))
        XCTAssertEqual(forward.weekdayRange, reverse.weekdayRange)
        XCTAssertEqual(forward.periodRange, reverse.periodRange)
        XCTAssertEqual(forward.cells.count, 6)
        XCTAssertEqual(forward.spans.map(\.weekday), [1, 2, 3])
        XCTAssertTrue(forward.spans.allSatisfy {
            $0.startPeriod == 1 && $0.endPeriod == 2
        })
        XCTAssertEqual(forward.summary, "周一至周三 · 第1-2节")
        XCTAssertTrue(forward.contains(weekday: 2, period: 2))
        XCTAssertFalse(forward.contains(weekday: 4, period: 1))
    }

    func testCanvasTapSingleCellAndClamping() {
        let tap = CanvasSelection(anchor: CanvasCell(weekday: 5, period: 9),
                                  current: CanvasCell(weekday: 5, period: 9))
        XCTAssertEqual(tap.cells.count, 1)
        XCTAssertEqual(tap.summary, "周五 · 第9节")
        // 越界格钳制进网格
        XCTAssertEqual(CanvasCell(weekday: 99, period: 0).weekday, 7)
        XCTAssertEqual(CanvasCell(weekday: 99, period: 0).period, 1)
    }

    func testCanvasSelectionMakesCustomCourses() {
        let selection = CanvasSelection(anchor: CanvasCell(weekday: 2, period: 3),
                                        current: CanvasCell(weekday: 4, period: 4))
        let made = selection.makeCustomCourses(
            name: "实验课", teacher: "王老师", room: "实验楼",
            startWeek: 3, endWeek: 12, parity: .even, colorIndex: 5)
        XCTAssertEqual(made.count, 3)
        XCTAssertEqual(made.map(\.weekday), [2, 3, 4])
        XCTAssertTrue(made.allSatisfy {
            $0.name == "实验课" && $0.startPeriod == 3 && $0.endPeriod == 4
                && $0.weeksDescription == "3-12周双"
                && CustomCourse.isCustomID($0.id)
        })
        XCTAssertEqual(Set(made.map(\.id)).count, 3, "每段独立 id，可逐门编辑/删除")
        // 画布多段与已有课表的冲突汇总
        let conflicts = CustomCourseSchedule.conflicts(
            for: made,
            against: [academic(weekday: 3, start: 4, end: 5, weeks: "1-16周")])
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.overlapStartPeriod, 4)
    }

    // MARK: - 本地持久化

    @MainActor
    private func makeIsolatedStore() -> (store: CustomCourseStore,
                                         defaults: UserDefaults, suite: String) {
        let suite = "com.zhike.app.tests.custom.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        return (CustomCourseStore(defaults: defaults), defaults, suite)
    }

    @MainActor
    func testStoreCRUDPersistsAcrossInstances() {
        let made = makeIsolatedStore()
        defer { made.defaults.removePersistentDomain(forName: made.suite) }
        let store = made.store
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertFalse(store.loadFailed)

        let added = store.add(custom(name: "选修课"))
        XCTAssertNotNil(added)
        XCTAssertTrue(store.lastSaveSucceeded)
        // 校验不通过不落盘
        XCTAssertNil(store.add(custom(name: "  ")))
        XCTAssertEqual(store.courses.count, 1)

        // 新实例读回（重启/升级保留）
        let reloaded = CustomCourseStore(defaults: made.defaults)
        XCTAssertEqual(reloaded.courses.map(\.name), ["选修课"])
        XCTAssertEqual(reloaded.courses.first?.id, added?.id)

        // 修改
        var edited = reloaded.courses[0]
        edited.room = "新教室"
        edited.weekday = 4
        XCTAssertTrue(reloaded.update(edited))
        XCTAssertEqual(CustomCourseStore(defaults: made.defaults).courses.first?.room,
                       "新教室")
        // 修改不存在的 id 失败
        XCTAssertFalse(reloaded.update(custom(name: "不存在")))
        // upsert 新增路径
        XCTAssertTrue(reloaded.upsert(custom(name: "第二门", weekday: 2)))
        XCTAssertEqual(reloaded.courses.count, 2)

        // 删除
        reloaded.delete(id: edited.id)
        XCTAssertEqual(reloaded.courses.map(\.name), ["第二门"])
        XCTAssertEqual(CustomCourseStore(defaults: made.defaults).courses.count, 1)
        reloaded.delete(ids: Set(reloaded.courses.map(\.id)))
        XCTAssertTrue(reloaded.courses.isEmpty)
        XCTAssertTrue(CustomCourseStore(defaults: made.defaults).courses.isEmpty)
    }

    @MainActor
    func testStoreBatchAddForCanvas() {
        let made = makeIsolatedStore()
        defer { made.defaults.removePersistentDomain(forName: made.suite) }
        let selection = CanvasSelection(anchor: CanvasCell(weekday: 1, period: 9),
                                        current: CanvasCell(weekday: 2, period: 10))
        let batch = selection.makeCustomCourses(name: "晚自习")
        XCTAssertEqual(made.store.add(contentsOf: batch), 2)
        XCTAssertEqual(CustomCourseStore(defaults: made.defaults).courses.count, 2)
        // 全无效批次不落盘、返回 0
        XCTAssertEqual(made.store.add(contentsOf: [custom(name: "")]), 0)
        XCTAssertEqual(made.store.courses.count, 2)
    }

    @MainActor
    func testStoreCorruptDataFlagsAndBacksUpBeforeOverwrite() {
        let made = makeIsolatedStore()
        defer { made.defaults.removePersistentDomain(forName: made.suite) }
        made.defaults.set(Data("not-json".utf8), forKey: CustomCourseStore.storageKey)
        let store = CustomCourseStore(defaults: made.defaults)
        XCTAssertTrue(store.loadFailed)
        XCTAssertTrue(store.courses.isEmpty)
        // 首次写入前把损坏原文备份，不直接覆盖丢数据
        XCTAssertNotNil(store.add(custom(name: "新课")))
        XCTAssertFalse(store.loadFailed)
        let backup = made.defaults.data(
            forKey: CustomCourseStore.storageKey + ".corrupt-backup")
        XCTAssertEqual(backup, Data("not-json".utf8))
        XCTAssertEqual(CustomCourseStore(defaults: made.defaults).courses.map(\.name),
                       ["新课"])
    }
}
