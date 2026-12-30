import XCTest
@testable import Zhike

final class ZhikeTests: XCTestCase {

    // MARK: - Mock / Live 服务

    func testMockDataLoads() async throws {
        let service = MockAcademicService()
        let courses = try await service.fetchCourses()
        XCTAssertFalse(courses.isEmpty)
        XCTAssertTrue(courses.allSatisfy { (1...7).contains($0.weekday) })
        // XCTAssert* 参数是 @autoclosure，不能在里面 await，须先取结果
        let grades = try await service.fetchGrades()
        let exams = try await service.fetchExams()
        let freeRooms = try await service.fetchFreeRooms()
        XCTAssertFalse(grades.isEmpty)
        XCTAssertFalse(exams.isEmpty)
        XCTAssertFalse(freeRooms.isEmpty)
    }

    func testScreenshotPageParsing() {
        XCTAssertEqual(
            ScreenshotPage.parse(environment: ["ZHIKE_SCREENSHOT_PAGE": "overview"],
                                 arguments: []),
            .overview)
        XCTAssertEqual(
            ScreenshotPage.parse(environment: [:],
                                 arguments: ["Zhike", "-zhike-screenshot-page", "freerooms"]),
            .freeRooms)
        XCTAssertEqual(
            ScreenshotPage.parse(environment: [:],
                                 arguments: ["Zhike", "--zhike-screenshot=login"]),
            .login)
        XCTAssertNil(ScreenshotPage.parse(environment: [:], arguments: ["Zhike"]))
        XCTAssertNil(ScreenshotPage.parse(
            environment: ["ZHIKE_SCREENSHOT_PAGE": "bogus"], arguments: []))
    }

    @MainActor
    func testScreenshotDemoDataIsolated() async {
        let state = AppState(screenshotPage: .overview)
        await state.prepareScreenshotDemoData()
        XCTAssertTrue(state.isLoggedIn)
        XCTAssertEqual(state.username, "演示账号")
        XCTAssertFalse(state.courses.isEmpty)
        XCTAssertFalse(state.grades.isEmpty)
        XCTAssertFalse(state.hasSavedCredentials)

        let loginState = AppState(screenshotPage: .login)
        await loginState.prepareScreenshotDemoData()
        XCTAssertFalse(loginState.isLoggedIn)
        XCTAssertTrue(loginState.courses.isEmpty)
    }

    func testMockLoginRejectsEmptyCredentials() async {
        let service = MockAcademicService()
        do {
            try await service.login(username: "", password: "", captcha: "")
            XCTFail("空账号密码应登录失败")
        } catch {
            // 预期抛错
        }
    }

    func testLiveParsers() {
        // 课表：xkxx 嵌套结构（安卓实测字段）
        let kb: [String: Any] = ["xkxx": [["K1_1": [
            "courseName": "高等数学", "attendClassTeacher": "张老师",
            "timeAndPlaceList": [["classDay": 1, "classSessions": 1, "continuingSession": 2,
                                  "classroomName": "301", "teachingBuildingName": "一教",
                                  "weekDescription": "1-16周"]]]]]]
        let courses = LiveAcademicService.parseCourses(kb)
        XCTAssertEqual(courses.count, 1)
        XCTAssertEqual(courses.first?.weekday, 1)
        XCTAssertEqual(courses.first?.endPeriod, 2)
        XCTAssertEqual(courses.first?.room, "一教 301")
        XCTAssertTrue(LiveAcademicService.isUseful(kind: "kb", json: kb))
        XCTAssertFalse(LiveAcademicService.isUseful(kind: "kb", json: ["xkxx": [[:]]]))

        // 成绩：lnList[].cjList[]
        let cj: [String: Any] = ["lnList": [["cjList": [[
            "courseName": "大学英语", "cj": 92.0, "credit": 3.0,
            "academicYearCode": "2026", "termCode": "3"]]]]]
        let grades = LiveAcademicService.parseGrades(cj)
        XCTAssertEqual(grades.first?.score, 92)
        XCTAssertEqual(grades.first?.term, "2026-2027 第1学期")

        // 考试 HTML 表格 + 无考试提示
        let html = "<table><tr><th>课程名称</th><th>考试时间</th><th>考场</th><th>座位号</th></tr>"
            + "<tr><td>高等数学</td><td>2027-01-10 09:00-11:00</td><td>一教301</td><td>12</td></tr></table>"
        let exams = LiveAcademicService.parseExams(html)
        XCTAssertEqual(exams.count, 1)
        XCTAssertEqual(exams.first?.room, "一教301")
        XCTAssertEqual(exams.first?.seat, "12")
        XCTAssertTrue(LiveAcademicService.parseExams(
            "<div class=\"alert\">还没有和你相关的考试信息！</div>").isEmpty)

        // 空闲教室 spareroomObjList
        let free: [String: Any] = ["spareroomObjList": [[
            "acmcBuildingName": "工程1号教学楼",
            "claroom": [["classroom": "B608", "classNumberOfSeats": 50]]]]]
        let rooms = LiveAcademicService.parseFreeRooms(free, fallbackBuilding: "")
        XCTAssertEqual(rooms.first?.capacity, 50)

        // 登录密码 MD5 盐与错误码映射（与安卓 urp.py 一致）
        XCTAssertEqual(LiveAcademicService.md5Hex("abc{Urp602019}").count, 32)
        XCTAssertEqual(LiveAcademicService.loginErrorMessage(code: "badCaptcha", body: ""), "验证码错误")
        XCTAssertEqual(LiveAcademicService.errorCode(in: "http://x/login?errorCode=badCredentials"),
                       "badCredentials")
        // 学期默认选择
        let termHTML = "<select id=\"xnm_sel\"><option value=\"2025\">2025-2026</option>"
            + "<option value=\"2026\">2026-2027</option></select>"
            + "<select id=\"xqm_sel\"><option value=\"3\">第1学期</option>"
            + "<option value=\"12\">第2学期</option></select>"
        XCTAssertEqual(LiveAcademicService.pickTerm(html: termHTML, kind: "kb").xnm, "2026")
        XCTAssertEqual(LiveAcademicService.pickTerm(html: termHTML, kind: "kb").xqm, "3")
        XCTAssertEqual(LiveAcademicService.pickTerm(html: termHTML, kind: "cj").xqm, "")
        // 验证码 OCR 归一
        XCTAssertEqual(CaptchaOCR.normalize(["a1c2"]), "a1c2")
        XCTAssertEqual(CaptchaOCR.normalize(["o1i2"]), "0112")
        XCTAssertNil(CaptchaOCR.normalize(["abc"]))
        XCTAssertFalse(CaptchaOCR.Result(code: "a1b2", confidence: 0.2).isReliable)
        XCTAssertTrue(CaptchaOCR.Result(code: "a1b2", confidence: 0.9).isReliable)
        XCTAssertEqual(AcademicEndpoint.normalized(" https://jw.example.edu.cn/ "), "https://jw.example.edu.cn")
        XCTAssertNil(AcademicEndpoint.normalized("jw.example.edu.cn"))
        XCTAssertNil(AcademicEndpoint.normalized("ftp://x.example.cn"))
    }

    // MARK: - Keychain（独立 service，绝不碰真实凭据）

    /// CI 模拟器无签名 entitlement 时 Keychain 存不进（errSecMissingEntitlement），
    /// 先用独立探针 service 实测存取；不可用则 XCTSkip，Keychain 真实存取须真机/签名构建验证。
    /// 探针可用时不跳过，后续断言保持严格，真实回归仍会失败。
    private func requireKeychainAvailable() throws {
        let probe = "com.zhike.app.tests.probe.\(UUID().uuidString)"
        defer { KeychainStore.clear(service: probe) }
        guard KeychainStore.save(username: "probe", password: "probe", service: probe),
              KeychainStore.load(service: probe)?.username == "probe" else {
            throw XCTSkip("Keychain 在当前环境不可用（模拟器无签名 entitlement），须真机/签名构建验证")
        }
    }

    func testKeychainRoundTripWithIsolatedService() throws {
        try requireKeychainAvailable()
        let service = "com.zhike.app.tests.\(UUID().uuidString)"
        defer { KeychainStore.clear(service: service) }
        XCTAssertNil(KeychainStore.load(service: service))
        XCTAssertTrue(KeychainStore.save(username: "test-user", password: "test-pass", service: service))
        XCTAssertEqual(KeychainStore.load(service: service)?.username, "test-user")
        XCTAssertEqual(KeychainStore.load(service: service)?.password, "test-pass")
        KeychainStore.clear(service: service)
        XCTAssertNil(KeychainStore.load(service: service))
    }

    func testKeychainRejectsEmptyValues() throws {
        try requireKeychainAvailable()
        let service = "com.zhike.app.tests.\(UUID().uuidString)"
        defer { KeychainStore.clear(service: service) }
        XCTAssertFalse(KeychainStore.save(username: "", password: "x", service: service))
        XCTAssertFalse(KeychainStore.save(username: "x", password: "", service: service))
        XCTAssertNil(KeychainStore.load(service: service))
        // 空值保存不得覆盖已有凭据
        XCTAssertTrue(KeychainStore.save(username: "keep", password: "keep-pass", service: service))
        XCTAssertFalse(KeychainStore.save(username: "", password: "", service: service))
        XCTAssertEqual(KeychainStore.load(service: service)?.username, "keep")
    }

    // MARK: - Models 纯函数

    func testAppWeekdayConversion() {
        // Calendar: 1=周日 2=周一 ... 7=周六；应用内: 1=周一 ... 7=周日
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 1), 7) // 周日
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 2), 1) // 周一
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 3), 2)
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 4), 3)
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 5), 4)
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 6), 5)
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 7), 6) // 周六
        // 越界输入归一化不崩溃
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 8), 7)
        XCTAssertEqual(CourseSchedule.appWeekday(fromCalendarWeekday: 0), 6)
    }

    func testPeriodStartTimes() {
        // 学校正式作息（与安卓 SECTION_TIMES 一致）：1节08:20，10节19:20-20:05
        XCTAssertEqual(CourseSchedule.periodStart(period: 1), PeriodTime(hour: 8, minute: 20))
        XCTAssertEqual(CourseSchedule.periodStart(period: 10), PeriodTime(hour: 19, minute: 20))
        XCTAssertEqual(CourseSchedule.periodEnd(period: 10), PeriodTime(hour: 20, minute: 5))
        XCTAssertNil(CourseSchedule.periodStart(period: 0))
        XCTAssertNil(CourseSchedule.periodStart(period: 11))
        var previous = -1
        for period in 1...10 {
            let time = CourseSchedule.periodStart(period: period)
            XCTAssertNotNil(time)
            XCTAssertGreaterThan(time?.minutesOfDay ?? -1, previous)
            previous = time?.minutesOfDay ?? previous
        }
    }

    func testWeightedAverage() {
        XCTAssertEqual(GradeMath.weightedAverage([]), 0, accuracy: 0.001)
        let grades = [
            Grade(id: "a", courseName: "高数", score: 88, credit: 5, term: "t"),
            Grade(id: "b", courseName: "英语", score: 92, credit: 3, term: "t")
        ]
        XCTAssertEqual(GradeMath.weightedAverage(grades), 89.5, accuracy: 0.001)
        XCTAssertEqual(GradeMath.totalCredit(grades), 8, accuracy: 0.001)
        // 零/负学分不参与，也不除零
        let zeroCredit = [Grade(id: "c", courseName: "x", score: 100, credit: 0, term: "t")]
        XCTAssertEqual(GradeMath.weightedAverage(zeroCredit), 0, accuracy: 0.001)
    }

    func testSafeColorIndex() {
        XCTAssertEqual(CourseSchedule.safeColorIndex(0, paletteCount: 8), 0)
        XCTAssertEqual(CourseSchedule.safeColorIndex(7, paletteCount: 8), 7)
        XCTAssertEqual(CourseSchedule.safeColorIndex(8, paletteCount: 8), 0)
        XCTAssertEqual(CourseSchedule.safeColorIndex(9, paletteCount: 8), 1)
        XCTAssertEqual(CourseSchedule.safeColorIndex(-1, paletteCount: 8), 7)
        XCTAssertEqual(CourseSchedule.safeColorIndex(-8, paletteCount: 8), 0)
        XCTAssertEqual(CourseSchedule.safeColorIndex(3, paletteCount: 0), 0)
        let course = Course(id: "c", name: "n", teacher: "", room: "", weekday: 1,
                            startPeriod: 1, endPeriod: 2, weeks: "", colorIndex: -2)
        XCTAssertEqual(course.safeColorIndex(paletteCount: 8), 6)
    }

    /// 课程配色无限自适应：100 门课序号 0..<100 颜色两两不同，同序号同色。
    func testCourseColorsNeverCollide() {
        func rgb(_ index: Int) -> String {
            let c = UIColor(ZK.courseColor(index))
                .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            return String(format: "%.3f,%.3f,%.3f", r, g, b)
        }
        let colors = (0..<100).map(rgb)
        XCTAssertEqual(Set(colors).count, 100)
        XCTAssertEqual(rgb(37), rgb(37))
    }

    /// 学期总周数随数据扩展，不封顶 24。
    func testSemesterWeeksAdaptive() {
        let long = Course(id: "c", name: "n", teacher: "", room: "", weekday: 1,
                          startPeriod: 1, endPeriod: 2, weeks: "1-28周", colorIndex: 0)
        XCTAssertGreaterThanOrEqual(CourseSchedule.semesterWeeks(courses: [long]), 28)
        XCTAssertGreaterThanOrEqual(CourseSchedule.semesterWeeks(courses: []), 24)
    }

    func testUpcomingStarts() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        // 2026-12-28 是周一，07:00（UTC）时周一第 1 节（08:20）还没开始
        let mondayMorning = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 28, hour: 7, minute: 0)) ?? Date()
        XCTAssertEqual(CourseSchedule.appWeekday(for: mondayMorning, calendar: calendar), 1)

        let mondayCourse = Course(id: "m", name: "周一课", teacher: "", room: "", weekday: 1,
                                  startPeriod: 1, endPeriod: 2, weeks: "", colorIndex: 0)
        let tuesdayCourse = Course(id: "t", name: "周二课", teacher: "", room: "", weekday: 2,
                                   startPeriod: 3, endPeriod: 4, weeks: "", colorIndex: 1)
        let upcoming = CourseSchedule.upcomingStarts(
            courses: [tuesdayCourse, mondayCourse], from: mondayMorning, days: 7, calendar: calendar)
        XCTAssertEqual(upcoming.count, 2)
        XCTAssertEqual(upcoming.first?.course.id, "m")
        XCTAssertEqual(calendar.component(.day, from: upcoming[0].start), 28)
        XCTAssertEqual(calendar.component(.hour, from: upcoming[0].start), 8)
        XCTAssertEqual(calendar.component(.minute, from: upcoming[0].start), 20)
        XCTAssertEqual(upcoming.last?.course.id, "t")
        XCTAssertEqual(calendar.component(.day, from: upcoming[1].start), 29)

        // 周一 09:00 时今天的课已开始，下一次是下周一（仍在未来 7 天内）
        let mondayLate = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 28, hour: 9, minute: 0)) ?? Date()
        let next = CourseSchedule.upcomingStarts(
            courses: [mondayCourse], from: mondayLate, days: 7, calendar: calendar)
        XCTAssertEqual(next.count, 1)
        XCTAssertEqual(calendar.component(.month, from: next[0].start), 1)
        XCTAssertEqual(calendar.component(.day, from: next[0].start), 4)

        XCTAssertTrue(CourseSchedule.upcomingStarts(
            courses: [mondayCourse], from: mondayMorning, days: 0, calendar: calendar).isEmpty)
    }

    // MARK: - AppState

    @MainActor
    private func makeIsolatedState() -> (state: AppState, defaults: UserDefaults,
                                         suite: String, keychainService: String) {
        let suite = "com.zhike.app.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let keychainService = "com.zhike.app.tests.\(UUID().uuidString)"
        let state = AppState(service: MockAcademicService(), defaults: defaults,
                             keychainService: keychainService)
        return (state, defaults, suite, keychainService)
    }

    @MainActor
    func testInitDoesNotAutoLoginButPrefillsUsername() throws {
        try requireKeychainAvailable()
        let suite = "com.zhike.app.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let keychainService = "com.zhike.app.tests.\(UUID().uuidString)"
        defer {
            KeychainStore.clear(service: keychainService)
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertTrue(KeychainStore.save(username: "2026001", password: "pw", service: keychainService))
        let state = AppState(service: MockAcademicService(), defaults: defaults,
                             keychainService: keychainService)
        XCTAssertFalse(state.isLoggedIn, "有 Keychain 凭据不得自动登录（绕过 Face ID）")
        XCTAssertEqual(state.username, "2026001")
        XCTAssertTrue(state.hasSavedCredentials)
    }

    @MainActor
    func testSettingsPersistAcrossInstances() {
        let made = makeIsolatedState()
        defer {
            KeychainStore.clear(service: made.keychainService)
            made.defaults.removePersistentDomain(forName: made.suite)
        }
        // 默认值：生物识别开、上课提醒关（须经 setClassReminder 请求权限）、提前 15 分钟
        XCTAssertTrue(made.state.biometricLogin)
        XCTAssertFalse(made.state.classReminder)
        XCTAssertEqual(made.state.reminderMinutes, 15)

        made.state.biometricLogin = false
        made.state.reminderMinutes = 30
        made.state.reminderMinutes = 999   // 应钳制到 60
        XCTAssertEqual(made.state.reminderMinutes, 60)
        made.state.reminderMinutes = 30

        let reloaded = AppState(service: MockAcademicService(), defaults: made.defaults,
                                keychainService: made.keychainService)
        XCTAssertFalse(reloaded.biometricLogin)
        XCTAssertEqual(reloaded.reminderMinutes, 30)
    }

    @MainActor
    func testLoginThenLogoutClearsEverything() async throws {
        try requireKeychainAvailable()
        let made = makeIsolatedState()
        defer {
            KeychainStore.clear(service: made.keychainService)
            made.defaults.removePersistentDomain(forName: made.suite)
        }
        let state = made.state
        await state.login(username: "2026001", password: "pw")
        XCTAssertTrue(state.isLoggedIn)
        XCTAssertTrue(state.hasSavedCredentials)
        XCTAssertFalse(state.courses.isEmpty)
        XCTAssertNotNil(state.updatedAt)
        XCTAssertEqual(KeychainStore.load(service: made.keychainService)?.username, "2026001")

        state.logout()
        XCTAssertFalse(state.isLoggedIn)
        XCTAssertTrue(state.hasSavedCredentials)
        XCTAssertEqual(state.username, "2026001")
        XCTAssertNil(state.updatedAt)
        XCTAssertTrue(state.courses.isEmpty)
        XCTAssertTrue(state.grades.isEmpty)
        XCTAssertNil(KeychainStore.load(service: made.keychainService))
    }

    @MainActor
    func testCustomCourseAndGradePlanTogglesAndMergedCourses() {
        let suite = "com.zhike.app.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let keychainService = "com.zhike.app.tests.\(UUID().uuidString)"
        defer {
            KeychainStore.clear(service: keychainService)
            defaults.removePersistentDomain(forName: suite)
        }
        let store = CustomCourseStore(defaults: defaults)
        let state = AppState(service: MockAcademicService(), defaults: defaults,
                             keychainService: keychainService,
                             customCourseStore: store)
        // 新功能开关默认开（本地选择至上，关后持久化、升级不恢复默认）。
        XCTAssertTrue(state.customCourseEnabled)
        XCTAssertTrue(state.gradePlanEnabled)

        state.courses = [Course(id: "a1", name: "高等数学", teacher: "", room: "",
                                weekday: 1, startPeriod: 1, endPeriod: 2,
                                weeks: "1-16周", colorIndex: 0)]
        XCTAssertEqual(state.mergedCourses.map(\.id), ["a1"])
        store.add(CustomCourse(name: "自习课", weekday: 1, startPeriod: 2,
                               endPeriod: 3, startWeek: 1, endWeek: 16))
        XCTAssertEqual(state.mergedCourses.count, 2)
        XCTAssertTrue(state.mergedCourses.contains { CustomCourse.isCustomID($0.id) })
        // 与教务课第2节重叠且周次有交集，冲突集合含两门。
        XCTAssertEqual(state.conflictingCourseIDs.count, 2)

        // 关开关：合并只回教务课，自加课数据保留；重开恢复合并。
        state.customCourseEnabled = false
        state.gradePlanEnabled = false
        XCTAssertEqual(state.mergedCourses.map(\.id), ["a1"])
        XCTAssertEqual(store.courses.count, 1)
        let reloaded = AppState(service: MockAcademicService(), defaults: defaults,
                                keychainService: keychainService,
                                customCourseStore: store)
        XCTAssertFalse(reloaded.customCourseEnabled)
        XCTAssertFalse(reloaded.gradePlanEnabled)
        state.customCourseEnabled = true
        XCTAssertEqual(state.mergedCourses.count, 2)
    }

    @MainActor
    func testSetClassReminderOffPersists() async {
        let made = makeIsolatedState()
        defer {
            KeychainStore.clear(service: made.keychainService)
            made.defaults.removePersistentDomain(forName: made.suite)
        }
        await made.state.setClassReminder(false)
        XCTAssertFalse(made.state.classReminder)
        let reloaded = AppState(service: MockAcademicService(), defaults: made.defaults,
                                keychainService: made.keychainService)
        XCTAssertFalse(reloaded.classReminder)
        // 注：开启路径会弹系统通知权限框，不在单元测试里触发；
        // 被拒回关+报错逻辑由 setClassReminder 保证，真机/模拟器手动验证。
    }

    @MainActor
    func testRefreshGenerationGuardDropsStaleResult() async {
        let suite = "com.zhike.app.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let keychainService = "com.zhike.app.tests.\(UUID().uuidString)"
        defer {
            KeychainStore.clear(service: keychainService)
            defaults.removePersistentDomain(forName: suite)
        }
        let stub = SlowFirstFetchService()
        let state = AppState(service: stub, defaults: defaults, keychainService: keychainService)
        state.isLoggedIn = true  // refresh() 未登录直接返回，须先置登录态才测得到竞态守卫

        let first = Task { await state.refresh() }       // 慢：返回旧数据
        try? await Task.sleep(nanoseconds: 100_000_000) // 确保第一轮已进入 fetch
        await state.refresh()                            // 快：返回新数据
        await first.value                                // 旧结果后到，必须被丢弃
        XCTAssertEqual(state.courses.first?.id, "new")
        XCTAssertFalse(state.isLoading)
    }
}

final class FeatureBatchTests: XCTestCase {
    private func grade(_ name: String, _ score: Double, _ credit: Double,
                       term: String = "2026-2027 第1学期") -> Grade {
        Grade(id: name, courseName: name, score: score, credit: credit, term: term)
    }

    func testGPAExcludesLevelGrades() {
        let grades = [grade("高数", 90, 5), grade("英语", 80, 3),
                      Grade(id: "体育", courseName: "体育", score: 0, credit: 1,
                            term: "2026-2027 第1学期", gradeLevel: "优秀",
                            hasNumericScore: false)]
        let gpa = GradeAnalytics.gpa(grades)
        XCTAssertNotNil(gpa)
        XCTAssertEqual(gpa ?? 0, (4.0 * 5 + 3.0 * 3) / 8, accuracy: 0.001)
        XCTAssertNil(GradeAnalytics.gpa([]))
    }

    func testTrendDistributionTraining() {
        let grades = [grade("高数", 92, 5, term: "2026-2027 第1学期"),
                      grade("英语", 55, 3, term: "2026-2027 第2学期"),
                      grade("物理", 75, 4, term: "2026-2027 第2学期")]
        XCTAssertEqual(GradeAnalytics.termAverages(grades).count, 2)
        let dist = GradeAnalytics.distribution(grades)
        XCTAssertEqual(dist.first { $0.label == "90+" }?.count, 1)
        XCTAssertEqual(dist.first { $0.label == "<60" }?.count, 1)
        let summary = GradeAnalytics.trainingSummary(grades: grades, courses: [])
        XCTAssertEqual(summary.passedCount, 2)
        XCTAssertEqual(summary.failedCount, 1)
        XCTAssertEqual(summary.earnedCredit, 9, accuracy: 0.001)
        XCTAssertTrue(summary.partial)
    }

    func testGlobalSearchAndReminderPlan() {
        let courses = [Course(id: "c1", name: "高等数学", teacher: "示例教师", room: "一教301",
                              weekday: 1, startPeriod: 1, endPeriod: 2, weeks: "1-16周", colorIndex: 0)]
        let hits = GlobalSearch.search(query: "高数", courses: courses, grades: [], exams: [])
        XCTAssertTrue(hits.contains { $0.kind == "课程" })
        XCTAssertTrue(GlobalSearch.search(query: "  ", courses: courses, grades: [], exams: []).isEmpty)
        let now = Date()
        let items = [
            ChaoxingItem(id: "a", kind: "作业", courseName: "高数", title: "作业1",
                         deadline: now.addingTimeInterval(3 * 86400)),
            ChaoxingItem(id: "b", kind: "作业", courseName: "高数", title: "已忽略",
                         deadline: now.addingTimeInterval(3 * 86400), ignored: true),
            ChaoxingItem(id: "c", kind: "作业", courseName: "高数", title: "逾期久",
                         deadline: now.addingTimeInterval(-20 * 86400))
        ]
        XCTAssertEqual(ReminderPlan.homeworkFireDates(items: items, now: now).map(\.item.id), ["a"])
    }

    func testNoticeParsingDedupAndProfileMask() {
        let json: [Any] = [["1", "通知甲", "2026-12-30", 1], ["1", "通知甲", "2026-12-30", 2],
                           ["2", "通知乙", "2026-12-29", 3], ["3", "", "2026-12-29", 4]]
        let notices = LiveAcademicService.parseNotices(json)
        XCTAssertEqual(notices.map(\.id), ["1", "2"])
        let field = ProfileField(label: "学号", value: "2026000001", sensitive: true)
        XCTAssertFalse(field.maskedValue.contains("2026000001"))
        XCTAssertTrue(field.maskedValue.hasPrefix("2"))
    }

    func testNotificationBudgetWithin64() {
        XCTAssertTrue(NotificationBudget.isWithinCap)
        XCTAssertLessThanOrEqual(
            NotificationBudget.classCap + NotificationBudget.examCap
                + NotificationBudget.homeworkCap, 56)
    }

    func testGlobalSearchNewFeatureEntries() {
        for (query, dest) in [("自加课", "customcourses"), ("画布", "canvas"),
                              ("沙盘", "sandbox"), ("修读树", "studytree")] {
            let hits = GlobalSearch.search(query: query, courses: [],
                                           grades: [], exams: [])
            XCTAssertTrue(hits.contains { $0.destination == dest },
                          "搜索「\(query)」应命中 \(dest)")
        }
        // 自加课经合并课表可搜且标注来源。
        let custom = CustomCourse(name: "瑜伽课", weekday: 3, startPeriod: 9,
                                  endPeriod: 10).asCourse
        let hits = GlobalSearch.search(query: "瑜伽", courses: [custom],
                                       grades: [], exams: [])
        XCTAssertEqual(hits.first?.kind, "课程")
        XCTAssertTrue(hits.first?.subtitle.hasPrefix("自加") ?? false)
    }

    func testWeatherMultiModelMedian() {
        // 等权中位数：奇数取中间、偶数取中间两数平均、非有限值过滤。
        XCTAssertEqual(WeatherMultiModel.median([3, 1, 2]), 2)
        XCTAssertEqual(WeatherMultiModel.median([1, 2, 3, 4]), 2.5)
        XCTAssertEqual(WeatherMultiModel.median([10, .nan, .infinity, 20]), 15)
        XCTAssertNil(WeatherMultiModel.median([]))
        XCTAssertNil(WeatherMultiModel.median([.nan]))
        // 一致性分级：avgW ≤2 高、≤4 中、否则低（边界含等号）。
        XCTAssertEqual(WeatherMultiModel.consistency(avgWidth: 2), "高")
        XCTAssertEqual(WeatherMultiModel.consistency(avgWidth: 4), "中")
        XCTAssertEqual(WeatherMultiModel.consistency(avgWidth: 4.1), "低")
    }

    func testWeatherMultiModelSynthesize() {
        // 四模型逐时：第二时刻一模型缺值不计，其余三模型中位数/区间。
        let multi = WeatherMultiModel.synthesize(
            hourlyTimes: ["2026-12-30T13:00", "2026-12-30T14:00"],
            hourlySeries: [[10, 11], [12, nil], [14, 13], [16, 15]],
            dailyDates: ["2026-12-30"],
            dailyMaxSeries: [[20], [22], [24], [26]],
            dailyMinSeries: [[5], [6], [7], [8]],
            modelsUsed: WeatherMultiModel.modelNames, modelsFailed: [])
        XCTAssertEqual(multi.hourly.count, 2)
        XCTAssertEqual(multi.hourly[0].median, 13)   // (12+14)/2
        XCTAssertEqual(multi.hourly[0].low, 10)
        XCTAssertEqual(multi.hourly[0].high, 16)
        XCTAssertEqual(multi.hourly[0].modelCount, 4)
        XCTAssertEqual(multi.hourly[1].median, 13)   // 11/13/15 中间值
        XCTAssertEqual(multi.hourly[1].modelCount, 3)
        XCTAssertEqual(multi.avgWidth ?? 0, 5, accuracy: 0.001)  // (6+4)/2
        XCTAssertEqual(multi.consistencyText, "低")
        XCTAssertEqual(multi.daily.first?.maxMedian, 23)
        XCTAssertEqual(multi.daily.first?.maxLow, 20)
        XCTAssertEqual(multi.daily.first?.maxHigh, 26)
        XCTAssertEqual(multi.daily.first?.minMedian, 6.5)
        XCTAssertTrue(multi.isSynthesized)
        XCTAssertNil(multi.degradedNote)

        // 有效模型不足 2 个：逐时不出点、逐日中位数为 nil，如实降级标注。
        let thin = WeatherMultiModel.synthesize(
            hourlyTimes: ["2026-12-30T13:00"], hourlySeries: [[10]],
            dailyDates: ["2026-12-30"], dailyMaxSeries: [[20]],
            dailyMinSeries: [[5]],
            modelsUsed: ["ECMWF"], modelsFailed: ["CMA", "GFS", "ICON"])
        XCTAssertTrue(thin.hourly.isEmpty)
        XCTAssertNil(thin.daily.first?.maxMedian)
        XCTAssertFalse(thin.isSynthesized)
        XCTAssertNotNil(thin.degradedNote)

        // 部分模型缺失但已合成：降级说明点名缺失模型。
        let partial = WeatherMultiModel.synthesize(
            hourlyTimes: ["2026-12-30T13:00"],
            hourlySeries: [[10], [14]],
            dailyDates: [], dailyMaxSeries: [[], []],
            dailyMinSeries: [[], []],
            modelsUsed: ["ECMWF", "GFS"], modelsFailed: ["CMA", "ICON"])
        XCTAssertEqual(partial.hourly.first?.median, 12)
        XCTAssertTrue(partial.degradedNote?.contains("CMA") ?? false)
    }

    func testElectricityThresholds() {
        XCTAssertTrue(ElectricityRecord(kind: "lighting", value: 9.13).isLow)
        XCTAssertFalse(ElectricityRecord(kind: "lighting", value: 10).isLow)
        XCTAssertTrue(ElectricityRecord(kind: "aircon", value: 19.62).isLow)
        XCTAssertFalse(ElectricityRecord(kind: "aircon", value: nil).isLow)
    }
}

/// 第一次 fetchCourses 慢且返回旧数据，之后返回新数据，用于验证 refresh 竞态守卫。
private final class SlowFirstFetchService: AcademicService {
    private let lock = NSLock()
    private var fetchCount = 0

    func fetchCaptcha() async throws -> Data { Data() }
    func login(username: String, password: String, captcha: String) async throws {}

    func fetchCourses() async throws -> [Course] {
        lock.lock()
        fetchCount += 1
        let count = fetchCount
        lock.unlock()
        if count == 1 {
            try await Task.sleep(nanoseconds: 400_000_000)
            return [Course(id: "old", name: "旧课", teacher: "", room: "", weekday: 1,
                           startPeriod: 1, endPeriod: 2, weeks: "", colorIndex: 0)]
        }
        return [Course(id: "new", name: "新课", teacher: "", room: "", weekday: 1,
                       startPeriod: 1, endPeriod: 2, weeks: "", colorIndex: 0)]
    }

    func fetchGrades() async throws -> [Grade] { [] }
    func fetchExams() async throws -> [Exam] { [] }
    func fetchFreeRooms() async throws -> [FreeRoom] { [] }
}
