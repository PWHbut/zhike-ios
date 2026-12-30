import XCTest
@testable import Zhike

/// 培养方案解析 + 选课只读单测（TrainingPlan.swift）。
/// 口径：分类/要求学分/课程节点按安卓修读树形态解析，未知不编造；
/// 选课只读归一，已选只认明示；接口不可得走本地推导并标注。
final class TrainingSelectionTests: XCTestCase {

    // MARK: - 课程叶 / 分类节点文本

    func testParseCourseTextVariants() {
        let graded = TrainingPlanParser.parseCourseText(
            "[090078]创新思维与实践[1学分]{(必修,84.0(20260630))}")
        XCTAssertEqual(graded?.code, "090078")
        XCTAssertEqual(graded?.name, "创新思维与实践")
        XCTAssertEqual(graded?.credit ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(graded?.nature, "必修")
        XCTAssertEqual(graded?.score ?? -1, 84, accuracy: 0.001)
        XCTAssertNil(graded?.gradeLevel)

        let level = TrainingPlanParser.parseCourseText(
            "[120005]军训[1学分]{(实践,良好(20250130))}")
        XCTAssertEqual(level?.gradeLevel, "良好")
        XCTAssertNil(level?.score)
        XCTAssertEqual(level?.nature, "实践")

        let future = TrainingPlanParser.parseCourseText("[070165]大学英语3")
        XCTAssertEqual(future?.name, "大学英语3")
        XCTAssertNil(future?.credit)
        XCTAssertNil(future?.score)
        XCTAssertNil(future?.nature)

        // 课名自带括号不是成绩块，不剥
        let thesis = TrainingPlanParser.parseCourseText(
            "[080001]毕业设计（论文）[8学分]")
        XCTAssertEqual(thesis?.name, "毕业设计（论文）")
        XCTAssertEqual(thesis?.credit ?? -1, 8, accuracy: 0.001)
        XCTAssertNil(thesis?.score)

        // () 包裹成绩块同样认
        let paren = TrainingPlanParser.parseCourseText(
            "[060001]高等数学[5学分](必修,90.0(2025-2026-1))")
        XCTAssertEqual(paren?.score ?? -1, 90, accuracy: 0.001)
        XCTAssertEqual(paren?.nature, "必修")

        XCTAssertNil(TrainingPlanParser.parseCourseText("学科基础课(必修)"))
        XCTAssertNil(TrainingPlanParser.parseCourseText(""))
    }

    func testParseCategoryTextAndRequirement() {
        let category = TrainingPlanParser.parseCategoryText(
            "学科基础课(必修)(最低修读学分:12,通过学分:25.5,已修课程门数:8,必修课缺修门数:7)")
        XCTAssertEqual(category.name, "学科基础课")
        XCTAssertEqual(category.nature, "必修")
        XCTAssertEqual(category.label, "学科基础课（必修）")
        XCTAssertEqual(category.requiredCredit ?? -1, 12, accuracy: 0.001)
        XCTAssertEqual(category.stats["通过学分"] ?? -1, 25.5, accuracy: 0.001)

        // 最低修读学分为 0 视为未知，不编造要求（安卓求和同样剔除 0）
        let zero = TrainingPlanParser.parseCategoryText(
            "通识教育课(选修)(最低修读学分:0,通过学分:4)")
        XCTAssertNil(zero.requiredCredit)

        let fallback = TrainingPlanParser.parseCategoryText(
            "专业选修课（要求学分：6）")
        XCTAssertEqual(fallback.requiredCredit ?? -1, 6, accuracy: 0.001)
    }

    // MARK: - HTML / JSON 树解析

    func testParseHTMLTreeIntoSnapshot() {
        let html = """
        <html><body><ul>
        <li><span>培养方案课程修读情况</span><ul>
        <li><span>学科基础课(必修)(最低修读学分:9,通过学分:5,已修课程门数:1)</span><ul>
        <li><span>[060001]高等数学[5学分]{(必修,88.0(20250130))}</span></li>
        <li><span>[060002]大学物理[4学分]</span></li>
        </ul></li>
        <li><span>通识教育课(选修)(最低修读学分:2,通过学分:0)</span><ul>
        <li><span>[090001]音乐欣赏[1学分]{(公共选修,良好(20250130))}</span></li>
        <li><span>[090002]美术鉴赏[1学分]</span></li>
        </ul></li>
        </ul></li></ul></body></html>
        """
        let snapshot = TrainingPlanParser.parse(html: html, source: "教务培养方案修读情况")
        XCTAssertEqual(snapshot?.planCourses.count, 4)
        let byName = Dictionary(
            uniqueKeysWithValues: (snapshot?.planCourses ?? []).map { ($0.name, $0) })
        XCTAssertEqual(byName["高等数学"]?.category, "学科基础课（必修）")
        XCTAssertEqual(byName["高等数学"]?.score ?? -1, 88, accuracy: 0.001)
        XCTAssertEqual(byName["大学物理"]?.category, "学科基础课（必修）")
        XCTAssertNil(byName["大学物理"]?.score)
        XCTAssertEqual(byName["音乐欣赏"]?.category, "通识教育课（选修）")
        XCTAssertEqual(byName["音乐欣赏"]?.gradeLevel, "良好")
        let requirements = Dictionary(
            uniqueKeysWithValues: (snapshot?.requirements ?? []).map {
                ($0.category, $0.requiredCredit)
            })
        XCTAssertEqual(requirements["学科基础课（必修）"] ?? -1, 9, accuracy: 0.001)
        XCTAssertEqual(requirements["通识教育课（选修）"] ?? -1, 2, accuracy: 0.001)

        // 接入修读树：分类/要求/未修节点齐全，不再 partial 于分类要求
        let tree = StudyTreeBuilder.build(
            grades: [], courses: [],
            planCourses: snapshot?.planCourses ?? [],
            requirements: snapshot?.requirements ?? [])
        XCTAssertEqual(tree.categories.map(\.name),
                       ["学科基础课（必修）", "通识教育课（选修）"])
        XCTAssertEqual(tree.requiredCredit ?? -1, 11, accuracy: 0.001)
        XCTAssertEqual(tree.futureCount, 2)
        XCTAssertEqual(tree.passedCount, 2)
    }

    func testParseEmbeddedJSONAndUnicodeEscapes() {
        let html = """
        <script>var treeData = [{"text":"专业核心课(必修)(最低修读学分:6)",
        "children":[{"text":"[070001]\\u6570\\u636e\\u7ed3\\u6784[3\\u5b66\\u5206]{(\\u5fc5\\u4fee,92.0(20260630))}"},
        {"text":"[070002]操作系统[3学分]"}]}];</script>
        """
        let snapshot = TrainingPlanParser.parse(html: html, source: "教务培养方案修读情况")
        XCTAssertEqual(snapshot?.planCourses.count, 2)
        XCTAssertEqual(snapshot?.planCourses.first?.name, "数据结构")
        XCTAssertEqual(snapshot?.planCourses.first?.category, "专业核心课（必修）")
        XCTAssertEqual(snapshot?.requirements.first?.requiredCredit ?? -1, 6,
                       accuracy: 0.001)
    }

    func testParseJSONTreeAndFlatZtree() {
        let json: [String: Any] = [
            "data": [
                ["text": "实践环节(必修)(最低修读学分:4)",
                 "children": [
                    ["text": "[120005]军训[1学分]{(实践,良好(20250130))}"],
                    ["text": "[120006]毕业实习[3学分]"]
                 ]]
            ]
        ]
        let snapshot = TrainingPlanParser.parse(jsonObject: json, source: "教务")
        XCTAssertEqual(snapshot?.planCourses.count, 2)
        XCTAssertEqual(snapshot?.planCourses.first?.category, "实践环节（必修）")
        XCTAssertEqual(snapshot?.requirements.first?.requiredCredit ?? -1, 4,
                       accuracy: 0.001)

        let flat: [[String: Any]] = [
            ["id": "1", "pId": "0", "name": "专业选修课(选修)(最低修读学分:4)"],
            ["id": "2", "pId": "1", "name": "[080001]人工智能[2学分]"],
            ["id": "3", "pId": "1", "name": "[080002]机器学习[2学分]{(选修,55.0(20260630))}"]
        ]
        let flatSnapshot = TrainingPlanParser.parse(jsonObject: flat, source: "教务")
        XCTAssertEqual(flatSnapshot?.planCourses.count, 2)
        XCTAssertEqual(flatSnapshot?.planCourses.last?.score ?? -1, 55, accuracy: 0.001)
        XCTAssertEqual(flatSnapshot?.planCourses.last?.category, "专业选修课（选修）")
    }

    func testParseRejectsNonPlanAndDedupes() {
        // 课程叶不足 2 门不认作计划树（防误采杂表）
        XCTAssertNil(TrainingPlanParser.parse(
            html: "<ul><li>[060001]高等数学[5学分]</li></ul>", source: "教务"))
        XCTAssertNil(TrainingPlanParser.parse(html: "<p>暂无数据</p>", source: "教务"))

        // 同课程号重复只留一条，带成绩优先
        let html = """
        <ul><li>学科基础课(必修)(最低修读学分:5)<ul>
        <li>[060001]高等数学[5学分]</li>
        <li>[060001]高等数学[5学分]{(必修,88.0(20250130))}</li>
        <li>[060002]大学物理[4学分]</li>
        </ul></li></ul>
        """
        let snapshot = TrainingPlanParser.parse(html: html, source: "教务")
        XCTAssertEqual(snapshot?.planCourses.count, 2)
        XCTAssertEqual(snapshot?.planCourses.first?.score ?? -1, 88, accuracy: 0.001)
    }

    func testParseCourseRowsFallback() {
        let json: [String: Any] = ["rows": [
            ["courseName": "高等数学", "courseNumber": "060001", "credit": "5",
             "coursePropertiesName": "必修", "cj": "88"],
            ["courseName": "音乐欣赏", "courseNumber": "090001", "credit": 1,
             "coursePropertiesName": "公共选修", "cj": "良好"]
        ]]
        let snapshot = TrainingPlanParser.parse(jsonObject: json, source: "教务")
        XCTAssertEqual(snapshot?.planCourses.count, 2)
        XCTAssertEqual(snapshot?.planCourses.first?.category, "必修")
        XCTAssertEqual(snapshot?.planCourses.last?.gradeLevel, "良好")
        // 课程行源无分类要求数据，要求保持未知不编造
        XCTAssertTrue(snapshot?.requirements.isEmpty ?? false)
    }

    // MARK: - 选课课程池解析

    func testCoursePoolJSONNormalize() {
        let json: [String: Any] = ["data": ["list": [
            ["courseName": "音乐欣赏", "courseNumber": "090001",
             "attendClassTeacher": "示例教师", "coursePoint": "1",
             "classTime": "周五9-10节", "classroomName": "一教301",
             "coursePropertiesName": "公共选修", "maxCount": "120",
             "surplus": "30", "selected": false],
            ["kcmc": "高等数学", "kch": "060001", "xf": 5, "xkzt": "已选"],
            ["kcmc": "神秘课程", "xkzt": "2"]
        ]]]
        let courses = CoursePoolParser.parse(jsonObject: json)
        XCTAssertEqual(courses.count, 3)
        XCTAssertEqual(courses[0].name, "音乐欣赏")
        XCTAssertEqual(courses[0].credit ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(courses[0].capacity, 120)
        XCTAssertEqual(courses[0].remaining, 30)
        XCTAssertEqual(courses[0].selected, false)
        XCTAssertEqual(courses[1].selected, true)
        // 未知状态码不猜已选
        XCTAssertNil(courses[2].selected)
        XCTAssertNil(courses[2].credit)
    }

    func testCoursePoolHTMLTable() {
        let html = """
        <table><tr><th>课程号</th><th>课程名称</th><th>教师</th><th>学分</th>
        <th>上课时间</th><th>上课地点</th><th>课程性质</th><th>已选</th></tr>
        <tr><td>090001</td><td>音乐欣赏</td><td>示例教师</td><td>1</td>
        <td>周五9-10节</td><td>一教301</td><td>公共选修</td><td>否</td></tr>
        <tr><td>060001</td><td>高等数学</td><td>示例教师</td><td>5</td>
        <td>周一1-2节</td><td>一教101</td><td>必修</td><td>是</td></tr></table>
        """
        let courses = CoursePoolParser.parse(html: html)
        XCTAssertEqual(courses.count, 2)
        XCTAssertEqual(courses[0].selected, false)
        XCTAssertEqual(courses[1].selected, true)
        XCTAssertEqual(courses[1].credit ?? -1, 5, accuracy: 0.001)
        XCTAssertTrue(CoursePoolParser.parse(html: "<p>选课未开放</p>").isEmpty)
    }

    // MARK: - 本地推导

    func testLocalDeriveSelectedAndCandidates() {
        let courses = [
            Course(id: "c1", name: "高等数学", teacher: "示例教师", room: "一教101",
                   weekday: 1, startPeriod: 1, endPeriod: 2, weeks: "1-16周",
                   colorIndex: 0),
            Course(id: "c2", name: "高等数学", teacher: "示例教师", room: "一教101",
                   weekday: 3, startPeriod: 1, endPeriod: 2, weeks: "1-16周",
                   colorIndex: 0),
            Course(id: "c3", name: "大学英语", teacher: "示例教师", room: "二教205",
                   weekday: 2, startPeriod: 3, endPeriod: 4, weeks: "1-16周",
                   colorIndex: 1)
        ]
        let grades = [
            Grade(id: "g1", courseName: "大学物理", score: 55, credit: 4,
                  term: "2026-2027 第1学期"),
            Grade(id: "g2", courseName: "程序设计", score: 90, credit: 3,
                  term: "2026-2027 第1学期")
        ]
        let plan = [
            PlanCourseInput(id: "p1", name: "高等数学", category: "必修", credit: 5),
            PlanCourseInput(id: "p2", name: "大学物理", category: "必修",
                            credit: 4, score: 55),
            PlanCourseInput(id: "p3", name: "程序设计", category: "必修",
                            credit: 3, score: 90),
            PlanCourseInput(id: "p4", name: "音乐欣赏", category: "公共选修", credit: 1)
        ]
        let derived = CourseSelectionLocal.derive(
            courses: courses, grades: grades, planCourses: plan)
        // 已选同名合并时段，学分取培养证据
        XCTAssertEqual(derived.selected.map(\.name), ["高等数学", "大学英语"])
        XCTAssertEqual(derived.selected.first?.credit ?? -1, 5, accuracy: 0.001)
        XCTAssertTrue(derived.selected.first?.timeText.contains("周一") ?? false)
        XCTAssertTrue(derived.selected.first?.timeText.contains("周三") ?? false)
        XCTAssertEqual(derived.selected.first?.selected, true)
        // 大学英语无培养/成绩学分证据，学分未知不编造
        XCTAssertNil(derived.selected.last?.credit)
        // 候选：未通过 + 未修；已通过与在修不入候选
        XCTAssertEqual(derived.candidates.map(\.name), ["大学物理", "音乐欣赏"])
        XCTAssertEqual(derived.candidates.first?.detail, "培养计划未通过（重修参考）")
        XCTAssertNil(derived.candidates.first?.selected)
    }

    func testSnapshotCodableRoundTrip() throws {
        let snapshot = TrainingPlanSnapshot(
            planCourses: [PlanCourseInput(id: "p1", name: "高等数学",
                                          category: "必修", credit: 5, score: 88)],
            requirements: [CategoryRequirement(category: "必修", requiredCredit: 5)],
            source: "教务培养方案修读情况",
            fetchedAt: Date(timeIntervalSince1970: 1000),
            username: "demo")
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(TrainingPlanSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
    }

    // MARK: - AppState 接线（开关默认开 / 失败保留）

    private struct StubService: AcademicService {
        var planResult: Result<TrainingPlanSnapshot, Error>
        var poolResult: Result<CoursePoolSnapshot, Error>
        func fetchCaptcha() async throws -> Data { Data() }
        func login(username: String, password: String, captcha: String) async throws {}
        func fetchCourses() async throws -> [Course] { [] }
        func fetchGrades() async throws -> [Grade] { [] }
        func fetchExams() async throws -> [Exam] { [] }
        func fetchFreeRooms() async throws -> [FreeRoom] { [] }
        func fetchTrainingPlan() async throws -> TrainingPlanSnapshot {
            try planResult.get()
        }
        func fetchCoursePool() async throws -> CoursePoolSnapshot {
            try poolResult.get()
        }
    }

    @MainActor
    func testAppStateToggleDefaultAndFailureKeepsLocal() async throws {
        let suite = "zhike.trainingSelection.tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let failing = StubService(
            planResult: .failure(AcademicError.network("培养方案未取到")),
            poolResult: .success(CoursePoolSnapshot(
                available: false, reason: "not_open", source: "教务选课接口")))
        let state = AppState(service: failing, defaults: defaults,
                             keychainService: "zhike.trainingSelection.tests",
                             screenshotPage: nil)
        XCTAssertTrue(state.courseSelectionEnabled)
        XCTAssertTrue(state.gradePlanEnabled)

        state.isLoggedIn = true
        state.username = "demo"
        await state.refreshTrainingPlan(force: true)
        XCTAssertNil(state.trainingPlan)
        XCTAssertTrue(state.trainingPlanMessage?.contains("本地派生") ?? false)

        await state.refreshCoursePool(force: true)
        XCTAssertEqual(state.coursePool?.available, false)
        XCTAssertTrue(state.coursePoolMessage?.contains("本地推导") ?? false)

        // 已有快照时失败保留旧快照，不被覆盖
        let existing = TrainingPlanSnapshot(
            planCourses: [PlanCourseInput(id: "p1", name: "高等数学", credit: 5)],
            source: "教务培养方案修读情况", username: "demo")
        state.trainingPlan = existing
        await state.refreshTrainingPlan(force: true)
        XCTAssertEqual(state.trainingPlan, existing)
        XCTAssertTrue(state.trainingPlanMessage?.contains("上次培养方案") ?? false)

        // 开关关后不再查询（节流外也拦）
        state.courseSelectionEnabled = false
        state.coursePool = nil
        await state.refreshCoursePool(force: true)
        XCTAssertNil(state.coursePool)
        let reloaded = AppState(service: failing, defaults: defaults,
                                keychainService: "zhike.trainingSelection.tests",
                                screenshotPage: nil)
        XCTAssertFalse(reloaded.courseSelectionEnabled)
    }

    @MainActor
    func testAppStateTrainingPlanSuccessPersists() async throws {
        let suite = "zhike.trainingSelection.success.tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let snapshot = TrainingPlanSnapshot(
            planCourses: [
                PlanCourseInput(id: "p1", name: "高等数学",
                                category: "学科基础课（必修）", credit: 5, score: 88),
                PlanCourseInput(id: "p2", name: "大学物理",
                                category: "学科基础课（必修）", credit: 4)
            ],
            requirements: [CategoryRequirement(
                category: "学科基础课（必修）", requiredCredit: 9)],
            source: "教务培养方案修读情况")
        let service = StubService(
            planResult: .success(snapshot),
            poolResult: .success(CoursePoolSnapshot(available: true, courses: [
                SelectionCourse(id: "pool-1", name: "音乐欣赏", selected: false)
            ], source: "教务选课接口（只读）")))
        let state = AppState(service: service, defaults: defaults,
                             keychainService: "zhike.trainingSelection.success",
                             screenshotPage: nil)
        state.isLoggedIn = true
        state.username = "demo"
        await state.refreshTrainingPlan(force: true)
        XCTAssertEqual(state.trainingPlan?.planCourses.count, 2)
        XCTAssertEqual(state.trainingPlan?.username, "demo")
        XCTAssertNil(state.trainingPlanMessage)
        // 落本地缓存且带学号归属（冷启动扣住、登录一致才恢复）
        let cached = defaults.data(forKey: "zk.trainingPlan.v1")
        XCTAssertNotNil(cached)

        await state.refreshCoursePool(force: true)
        XCTAssertEqual(state.coursePool?.available, true)
        XCTAssertEqual(state.coursePool?.courses.first?.name, "音乐欣赏")
    }
}
