import XCTest
@testable import Zhike

/// 时间轴 / 提醒中心 / 设置搜索 / 乐校通付款码纯逻辑与新开关持久化。
final class MoreExtrasTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day,
                                           hour: hour, minute: minute)) ?? Date()
    }

    // 2026-12-30 周三（教学周 18），本周为 12-28 周一至 2027-01-03 周日。
    private var now: Date { date(2026, 12, 30, 12, 0) }

    private func course(id: String, weekday: Int, weeks: String = "1-20周",
                        start: Int = 1, end: Int = 2) -> Course {
        Course(id: id, name: "课程\(id)", teacher: "张老师", room: "一教 301",
               weekday: weekday, startPeriod: start, endPeriod: end,
               weeks: weeks, colorIndex: 0)
    }

    // MARK: - 时间轴

    func testTimelineWeekRangeIsMondayToSunday() {
        let bounds = TimelineBuilder.range(scope: .week, now: now,
                                           calendar: calendar)
        XCTAssertEqual(bounds.start, date(2026, 12, 28))
        XCTAssertEqual(bounds.end, date(2027, 1, 4))
        XCTAssertEqual(TimelineBuilder.monday(of: date(2027, 1, 3, 23, 0),
                                              calendar: calendar),
                       date(2026, 12, 28), "周日仍属本周")
        let today = TimelineBuilder.range(scope: .today, now: now,
                                          calendar: calendar)
        XCTAssertEqual(today.start, date(2026, 12, 30))
        XCTAssertEqual(today.end, date(2026, 12, 31))
    }

    func testTimelineTodayAggregatesCourseExamHomeworkSorted() {
        let entries = TimelineBuilder.build(
            courses: [course(id: "c1", weekday: 3),
                      course(id: "c2", weekday: 4)],
            exams: [Exam(id: "e1", courseName: "高等数学",
                         date: date(2026, 12, 30, 14, 0),
                         room: "二教 201", seat: "12"),
                    Exam(id: "e2", courseName: "大学英语",
                         date: date(2026, 12, 31, 9, 0),
                         room: "二教 202", seat: "")],
            homework: [
                ChaoxingItem(id: "h1", kind: "作业", courseName: "高等数学",
                             title: "习题三", deadline: date(2026, 12, 30, 23, 59),
                             status: "未交"),
                ChaoxingItem(id: "h2", kind: "作业", courseName: "高等数学",
                             title: "已忽略作业", deadline: date(2026, 12, 30, 20, 0),
                             status: "未交", ignored: true),
                ChaoxingItem(id: "h3", kind: "作业", courseName: "高等数学",
                             title: "已完成作业", deadline: date(2026, 12, 30, 21, 0),
                             status: "已完成"),
                ChaoxingItem(id: "n1", kind: "通知", courseName: "高等数学",
                             title: "课程通知", deadline: date(2026, 12, 30, 22, 0))
            ],
            scope: .today, now: now, calendar: calendar)
        XCTAssertEqual(entries.map { $0.id },
                       ["course-c1-\(Int(date(2026, 12, 30, 8, 20).timeIntervalSince1970))",
                        "exam-e1", "homework-h1"],
                       "今日只含当天课程/考试/未忽略未完成作业，按时刻排序")
        XCTAssertEqual(entries.first?.endDate, date(2026, 12, 30, 9, 55))
        XCTAssertTrue(entries[1].subtitle.contains("座位 12"))
    }

    func testTimelineWeekIncludesWholeWeekAndRespectsCourseWeeks() {
        let entries = TimelineBuilder.build(
            courses: [course(id: "mon", weekday: 1),
                      course(id: "sun", weekday: 7),
                      course(id: "ended", weekday: 3, weeks: "1-16周")],
            exams: [Exam(id: "next", courseName: "下周考试",
                         date: date(2027, 1, 4, 9, 0), room: "", seat: "")],
            homework: [ChaoxingItem(id: "hw", kind: "作业", courseName: "课",
                                    title: "周日截止",
                                    deadline: date(2027, 1, 3, 23, 0),
                                    status: "未交")],
            scope: .week, now: now, calendar: calendar)
        let ids = entries.map { $0.id }
        XCTAssertTrue(ids.contains { $0.hasPrefix("course-mon-") })
        XCTAssertTrue(ids.contains { $0.hasPrefix("course-sun-") })
        XCTAssertFalse(ids.contains { $0.hasPrefix("course-ended-") },
                       "第 18 周不在 1-16 周内，本周不上")
        XCTAssertFalse(ids.contains("exam-next"), "下周一考试不进本周")
        XCTAssertTrue(ids.contains("homework-hw"))
        let groups = TimelineBuilder.dayGroups(entries: entries,
                                               calendar: calendar)
        XCTAssertEqual(groups.map { $0.day },
                       [date(2026, 12, 28), date(2027, 1, 3)])
    }

    func testTimelineStatusText() {
        let inClass = DayTimelineEntry(id: "a", kind: .course, title: "课",
                                    subtitle: "", date: date(2026, 12, 30, 11, 0),
                                    endDate: date(2026, 12, 30, 13, 0))
        XCTAssertEqual(TimelineBuilder.statusText(entry: inClass, now: now),
                       "进行中")
        XCTAssertFalse(TimelineBuilder.isPast(entry: inClass, now: now))
        let overdue = DayTimelineEntry(id: "b", kind: .homework, title: "作业",
                                    subtitle: "", date: date(2026, 12, 30, 9, 0))
        XCTAssertEqual(TimelineBuilder.statusText(entry: overdue, now: now),
                       "已逾期")
        let upcoming = DayTimelineEntry(id: "c", kind: .exam, title: "考试",
                                     subtitle: "", date: date(2026, 12, 31, 9, 0))
        XCTAssertNil(TimelineBuilder.statusText(entry: upcoming, now: now))
    }

    // MARK: - 提醒中心

    func testReminderKindClassificationMatchesSchedulers() {
        XCTAssertEqual(ReminderKind.classReminder.prefix,
                       NotificationManager.classReminderPrefix)
        XCTAssertEqual(ReminderKind.exam.prefix, AppState.examReminderPrefix)
        XCTAssertEqual(ReminderCenterLogic.kind(forIdentifier: "class-c1-123"),
                       .classReminder)
        XCTAssertEqual(ReminderCenterLogic.kind(forIdentifier: "zk.exam.e1"),
                       .exam)
        XCTAssertEqual(ReminderCenterLogic.kind(forIdentifier: "zk.homework.h1"),
                       .homework)
        XCTAssertEqual(ReminderCenterLogic.kind(forIdentifier: "zk.change.1"),
                       .change)
        XCTAssertEqual(ReminderCenterLogic.kind(forIdentifier: "something-else"),
                       .other)
    }

    func testReminderGroupingSortingAndManagedIDs() {
        let infos = [
            PendingReminderInfo(identifier: "zk.exam.e2", title: "考试二",
                                body: "", fireDate: date(2027, 1, 2, 9, 0)),
            PendingReminderInfo(identifier: "class-c1-1", title: "上课",
                                body: "", fireDate: date(2026, 12, 31, 8, 0)),
            PendingReminderInfo(identifier: "zk.exam.e1", title: "考试一",
                                body: "", fireDate: date(2027, 1, 1, 9, 0)),
            PendingReminderInfo(identifier: "misc-1", title: "其他",
                                body: "", fireDate: nil)
        ]
        let groups = ReminderCenterLogic.grouped(infos)
        XCTAssertEqual(groups.map { $0.kind },
                       [.classReminder, .exam, .other])
        XCTAssertEqual(groups[1].infos.map { $0.identifier },
                       ["zk.exam.e1", "zk.exam.e2"], "组内按触发时刻升序")
        XCTAssertEqual(
            Set(ReminderCenterLogic.managedIdentifiers(in: infos)),
            ["class-c1-1", "zk.exam.e1", "zk.exam.e2"],
            "批量取消不动未知分类")
        XCTAssertEqual(
            ReminderCenterLogic.identifiers(kind: .exam, in: infos).sorted(),
            ["zk.exam.e1", "zk.exam.e2"])
        XCTAssertTrue(ReminderCenterLogic.summaryText(count: 3)
            .contains("\(NotificationBudget.totalCap)"))
    }

    // MARK: - 设置搜索

    func testSettingsSearchCatalogIntegrity() {
        let ids = SettingsSearchLogic.catalog.map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count, "目录 id 不得重复")
        for entry in SettingsSearchLogic.catalog {
            XCTAssertTrue(SettingsSearchLogic.groups.contains(entry.group),
                          "\(entry.id) 分组不在六分类内")
            XCTAssertFalse(entry.title.isEmpty)
        }
        for group in SettingsSearchLogic.groups {
            XCTAssertTrue(SettingsSearchLogic.catalog
                .contains { $0.group == group }, "\(group) 组无目录条目")
        }
    }

    func testSettingsSearchFilteringAndGroupVisibility() {
        let payment = SettingsSearchLogic.matchedEntries(query: "付款码",
                                                         isLoggedIn: true)
        XCTAssertEqual(payment.map { $0.id }, ["lexiaotongToggle"])
        XCTAssertTrue(SettingsSearchLogic.isGroupVisible(
            group: "学习通与校园", query: "付款码", isLoggedIn: true))
        XCTAssertFalse(SettingsSearchLogic.isGroupVisible(
            group: "外观", query: "付款码", isLoggedIn: true))
        XCTAssertTrue(SettingsSearchLogic.isRowVisible(
            id: "lexiaotongToggle", query: "付款码", isLoggedIn: true))
        XCTAssertFalse(SettingsSearchLogic.isRowVisible(
            id: "haptics", query: "付款码", isLoggedIn: true))
        XCTAssertTrue(SettingsSearchLogic.isRowVisible(
            id: "haptics", query: "", isLoggedIn: true), "未搜索全显")
        XCTAssertEqual(SettingsSearchLogic.firstMatchID(query: "付款码",
                                                        isLoggedIn: true),
                       "lexiaotongToggle")
        XCTAssertNil(SettingsSearchLogic.firstMatchID(query: "不存在的设置xyz",
                                                      isLoggedIn: true))
    }

    func testSettingsSearchAvailabilityAndTitleLookup() {
        XCTAssertTrue(SettingsSearchLogic.matchedEntries(query: "退出",
                                                         isLoggedIn: true)
            .contains { $0.id == "logout" })
        XCTAssertFalse(SettingsSearchLogic.matchedEntries(query: "退出",
                                                          isLoggedIn: false)
            .contains { $0.id == "logout" }, "未登录不搜出退出登录行")
        XCTAssertTrue(SettingsSearchLogic.isTitleVisible(
            title: "解锁登录（Face ID / 设备密码）", query: "Face",
            isLoggedIn: false), "动态后缀标题走前缀查目录")
        XCTAssertFalse(SettingsSearchLogic.isTitleVisible(
            title: "目录外行", query: "提醒", isLoggedIn: true))
        XCTAssertTrue(SettingsSearchLogic.isTitleVisible(
            title: "目录外行", query: "", isLoggedIn: true))
    }

    func testSettingsSearchHighlightSegments() {
        let segments = SettingsSearchLogic.highlightSegments(
            title: "乐校通入口", query: "乐校通")
        XCTAssertEqual(segments.map { $0.text }, ["乐校通", "入口"])
        XCTAssertEqual(segments.map { $0.highlighted }, [true, false])
        let keywordOnly = SettingsSearchLogic.highlightSegments(
            title: "乐校通入口", query: "付款码")
        XCTAssertEqual(keywordOnly.map { $0.highlighted }, [false],
                       "关键词命中但标题无子串时不硬凑高亮")
        XCTAssertEqual(SettingsSearchLogic.highlightSegments(
            title: "深浅模式", query: "").map { $0.text }, ["深浅模式"])
    }

    // MARK: - 乐校通付款码边界

    func testLexiaotongPaymentCopyBoundaries() {
        let all = ([LexiaotongPaymentCopy.banner,
                    LexiaotongPaymentCopy.boundary]
                   + LexiaotongPaymentCopy.steps).joined(separator: " ")
        XCTAssertTrue(all.contains("不承诺免扫"))
        XCTAssertTrue(all.contains("不保存乐校通账号"))
        XCTAssertTrue(all.contains("不读取余额"))
        XCTAssertTrue(all.contains("不参与支付"))
        XCTAssertTrue(all.contains("官方"))
        XCTAssertFalse(all.contains("免扫直达"))
        XCTAssertFalse(all.contains("自动出示"))
    }

    func testGlobalSearchFindsNewEntries() {
        let hits = GlobalSearch.search(query: "付款码", courses: [],
                                       grades: [], exams: [])
        XCTAssertTrue(hits.contains { $0.destination == "lexiaotongpay" })
        let timeline = GlobalSearch.search(query: "时间轴", courses: [],
                                           grades: [], exams: [])
        XCTAssertTrue(timeline.contains { $0.destination == "timeline" })
        let reminders = GlobalSearch.search(query: "提醒中心", courses: [],
                                            grades: [], exams: [])
        XCTAssertTrue(reminders.contains { $0.destination == "remindercenter" })
    }

    // MARK: - 新开关持久化

    @MainActor
    func testNewFeatureTogglesPersist() {
        let suite = "com.zhike.app.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let keychainService = "com.zhike.app.tests.\(UUID().uuidString)"
        defer {
            KeychainStore.clear(service: keychainService)
            defaults.removePersistentDomain(forName: suite)
        }
        let state = AppState(service: MockAcademicService(), defaults: defaults,
                             keychainService: keychainService)
        XCTAssertTrue(state.timelineEnabled)
        XCTAssertTrue(state.reminderCenterEnabled)
        XCTAssertTrue(state.settingsSearchEnabled)
        XCTAssertTrue(state.lexiaotongEnabled)
        XCTAssertTrue(state.examReminderEnabled)

        state.timelineEnabled = false
        state.reminderCenterEnabled = false
        state.settingsSearchEnabled = false
        state.lexiaotongEnabled = false
        state.examReminderEnabled = false

        let reloaded = AppState(service: MockAcademicService(),
                                defaults: defaults,
                                keychainService: keychainService)
        XCTAssertFalse(reloaded.timelineEnabled)
        XCTAssertFalse(reloaded.reminderCenterEnabled)
        XCTAssertFalse(reloaded.settingsSearchEnabled)
        XCTAssertFalse(reloaded.lexiaotongEnabled)
        XCTAssertFalse(reloaded.examReminderEnabled)
    }
}
