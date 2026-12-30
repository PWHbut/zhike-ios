import XCTest
@testable import Zhike

/// 成绩预测沙盘 + 培养修读树纯计算单测（GradePlanModels）。
/// 口径：GPA 段位制同成绩页；等级制不计 GPA/均分但通过计已获；
/// 无培养方案数据时分类未标注、要求/缺口未知、partial，不编造。
final class GradePlanTests: XCTestCase {

    private func grade(_ id: String, _ name: String, _ score: Double,
                       _ credit: Double, term: String = "2026-2027 第1学期") -> Grade {
        Grade(id: id, courseName: name, score: score, credit: credit, term: term)
    }

    private func course(_ id: String, _ name: String, weekday: Int = 1) -> Course {
        Course(id: id, name: name, teacher: "示例教师", room: "一教301",
               weekday: weekday, startPeriod: 1, endPeriod: 2,
               weeks: "1-16周", colorIndex: 0)
    }

    // MARK: - 沙盘重算

    func testSandboxEvaluateBaselineAndProjected() {
        let grades = [
            grade("g1", "高等数学", 90, 5),
            grade("g2", "大学英语", 80, 3),
            Grade(id: "g3", courseName: "体育", score: 0, credit: 1,
                  term: "2026-2027 第1学期", gradeLevel: "优秀",
                  hasNumericScore: false)
        ]
        let hypo = [HypotheticalCourse(name: "大学物理", credit: 4,
                                       assumedScore: 85, source: .current)]
        let result = GradeSandboxMath.evaluate(grades: grades, courses: hypo)
        // 基线：等级制不进 GPA/均分分母，通过学分计已获
        XCTAssertEqual(result.baselineGPA ?? -1, (4.0 * 5 + 3.0 * 3) / 8, accuracy: 0.001)
        XCTAssertEqual(result.baselineAverage ?? -1, (90 * 5 + 80 * 3) / 8, accuracy: 0.001)
        XCTAssertEqual(result.baselineCredit, 8, accuracy: 0.001)
        XCTAssertEqual(result.baselineEarnedCredit, 9, accuracy: 0.001)
        // 预测：85 分段位绩点 3.7
        XCTAssertEqual(result.projectedGPA ?? -1, (29 + 3.7 * 4) / 12, accuracy: 0.001)
        XCTAssertEqual(result.projectedAverage ?? -1, (690 + 340) / 12, accuracy: 0.001)
        XCTAssertEqual(result.projectedEarnedCredit, 13, accuracy: 0.001)
        XCTAssertEqual(result.hypotheticalCredit, 4, accuracy: 0.001)
        XCTAssertEqual(result.gpaDelta ?? -9,
                       (result.projectedGPA ?? 0) - (result.baselineGPA ?? 0),
                       accuracy: 0.001)
    }

    func testSandboxRetakeReplacesFailedGrade() {
        let grades = [grade("f1", "大学物理", 55, 4), grade("g1", "高等数学", 90, 5)]
        let hypo = [HypotheticalCourse(name: "大学物理", credit: 4, assumedScore: 90,
                                       source: .failedRetake, replacesGradeIDs: ["f1"])]
        let result = GradeSandboxMath.evaluate(grades: grades, courses: hypo)
        XCTAssertEqual(result.baselineGPA ?? -1, 20.0 / 9, accuracy: 0.001)
        XCTAssertEqual(result.baselineEarnedCredit, 5, accuracy: 0.001)
        // 旧不及格成绩被剔除，同一门课不算两次
        XCTAssertEqual(result.projectedGPA ?? -1, 4.0, accuracy: 0.001)
        XCTAssertEqual(result.projectedAverage ?? -1, 90, accuracy: 0.001)
        XCTAssertEqual(result.projectedCredit, 9, accuracy: 0.001)
        XCTAssertEqual(result.projectedEarnedCredit, 9, accuracy: 0.001)
    }

    func testSandboxClampsAndExcludesInvalid() {
        let hypo = [
            HypotheticalCourse(name: "甲", credit: 2, assumedScore: 120),
            HypotheticalCourse(name: "乙", credit: 3, assumedScore: 100, included: false),
            HypotheticalCourse(name: "丙", credit: 0, assumedScore: 100),
            HypotheticalCourse(name: "丁", credit: -1, assumedScore: 100)
        ]
        let result = GradeSandboxMath.evaluate(grades: [], courses: hypo)
        XCTAssertNil(result.baselineGPA)
        XCTAssertEqual(result.projectedGPA ?? -1, 4.0, accuracy: 0.001)
        XCTAssertEqual(result.projectedAverage ?? -1, 100, accuracy: 0.001)
        XCTAssertEqual(result.projectedEarnedCredit, 2, accuracy: 0.001)

        let failing = GradeSandboxMath.evaluate(
            grades: [],
            courses: [HypotheticalCourse(name: "甲", credit: 2, assumedScore: 59)])
        XCTAssertEqual(failing.projectedEarnedCredit, 0, accuracy: 0.001)
        XCTAssertEqual(failing.projectedGPA ?? -1, 0, accuracy: 0.001)
    }

    func testProjectedGPAUniformScore() {
        let grades = [grade("g1", "高等数学", 90, 5)]
        let hypo = [HypotheticalCourse(name: "大学物理", credit: 5, assumedScore: 80)]
        let passGPA = GradeSandboxMath.projectedGPA(
            grades: grades, courses: hypo, assumingUniformScore: 60)
        XCTAssertEqual(passGPA ?? -1, (20 + 1.0 * 5) / 10, accuracy: 0.001)
    }

    // MARK: - 目标反推

    func testMinimumScoreForGradePoint() {
        XCTAssertEqual(GradeSandboxMath.minimumScore(forGradePoint: 0), 0)
        XCTAssertEqual(GradeSandboxMath.minimumScore(forGradePoint: 1.0), 60)
        XCTAssertEqual(GradeSandboxMath.minimumScore(forGradePoint: 1.01), 64)
        XCTAssertEqual(GradeSandboxMath.minimumScore(forGradePoint: 3.3), 82)
        XCTAssertEqual(GradeSandboxMath.minimumScore(forGradePoint: 3.6), 85)
        XCTAssertEqual(GradeSandboxMath.minimumScore(forGradePoint: 4.0), 90)
        XCTAssertNil(GradeSandboxMath.minimumScore(forGradePoint: 4.01))
    }

    func testRequiredForTargetGPA() {
        let grades = [grade("g1", "高等数学", 90, 5)]
        let hypo = [HypotheticalCourse(name: "大学物理", credit: 5, assumedScore: 80)]

        // 目标 3.8：假设课平均绩点需 (3.8×10−20)/5=3.6 → 统一至少 85 分
        switch GradeSandboxMath.requiredForTargetGPA(3.8, grades: grades, courses: hypo) {
        case .achievable(let point, let score):
            XCTAssertEqual(point, 3.6, accuracy: 0.001)
            XCTAssertEqual(score, 85, accuracy: 0.001)
        default:
            XCTFail("目标 3.8 应可达")
        }
        // 目标 2.0：假设课全 0 分时 GPA=(20+0)/10=2.0，恰好已达标
        XCTAssertEqual(GradeSandboxMath.requiredForTargetGPA(2.0, grades: grades,
                                                            courses: hypo),
                       .alreadyMet)
        // 目标 3.0 并非已达标：需平均绩点 (3.0×10−20)/5=2.0 → 统一至少 68 分
        switch GradeSandboxMath.requiredForTargetGPA(3.0, grades: grades,
                                                     courses: hypo) {
        case .achievable(let point, let score):
            XCTAssertEqual(point, 2.0, accuracy: 0.001)
            XCTAssertEqual(score, 68, accuracy: 0.001)
        default:
            XCTFail("目标 3.0 应需假设课平均绩点 2.0")
        }
        // 无假设课学分
        XCTAssertEqual(GradeSandboxMath.requiredForTargetGPA(3.5, grades: grades,
                                                            courses: []),
                       .noHypotheticalCredit)

        // 基线太低、全满分也达不到
        let lowGrades = [grade("g2", "大学英语", 60, 5)]
        let smallHypo = [HypotheticalCourse(name: "选修课", credit: 1, assumedScore: 80)]
        switch GradeSandboxMath.requiredForTargetGPA(3.5, grades: lowGrades,
                                                    courses: smallHypo) {
        case .impossible(_, let maxGPA):
            XCTAssertEqual(maxGPA, (5 + 4) / 6, accuracy: 0.001)
        default:
            XCTFail("目标 3.5 应不可达")
        }
    }

    func testRequiredAverageForTarget() {
        let grades = [grade("g1", "高等数学", 80, 5)]
        let hypo = [HypotheticalCourse(name: "大学物理", credit: 5, assumedScore: 80)]
        let needed = GradeSandboxMath.requiredAverageForTarget(
            85, grades: grades, courses: hypo)
        XCTAssertEqual(needed ?? -1, 90, accuracy: 0.001)
        XCTAssertNil(GradeSandboxMath.requiredAverageForTarget(
            85, grades: grades, courses: []))
    }

    // MARK: - 候选派生

    func testCandidatesDerivation() {
        let grades = [
            grade("g1", "高等数学", 90, 5),
            grade("e1", "大学英语", 55, 3),
            Grade(id: "g3", courseName: "体育", score: 0, credit: 1,
                  term: "2026-2027 第1学期", gradeLevel: "优秀",
                  hasNumericScore: false)
        ]
        let courses = [
            course("c1", "高等数学"),                 // 已通过，不重复加入
            course("c2", "大学物理"),                 // 在修新课
            course("c3", "大学物理", weekday: 3),     // 同课多时段只记一次
            course("c4", "大学英语", weekday: 2)      // 未过重修在修
        ]
        let candidates = GradeSandboxMath.candidates(grades: grades, courses: courses)
        XCTAssertEqual(Set(candidates.map(\.name)), ["大学物理", "大学英语"])

        let physics = candidates.first(where: { $0.name == "大学物理" })
        XCTAssertEqual(physics?.source, .current)
        XCTAssertEqual(physics?.creditIsAssumed, true)
        // 估算学分 = 已修平均 (5+3+1)/3 = 3.0
        XCTAssertEqual(physics?.credit ?? -1, 3.0, accuracy: 0.001)

        let english = candidates.first(where: { $0.name == "大学英语" })
        XCTAssertEqual(english?.source, .failedRetake)
        XCTAssertEqual(english?.credit ?? -1, 3, accuracy: 0.001)
        XCTAssertEqual(english?.creditIsAssumed, false)
        XCTAssertEqual(english?.replacesGradeIDs, ["e1"])
    }

    func testEstimatedCredit() {
        XCTAssertEqual(GradeSandboxMath.estimatedCredit(grades: []), 2.0, accuracy: 0.001)
        let grades = [grade("g1", "甲", 90, 4), grade("g2", "乙", 80, 3)]
        XCTAssertEqual(GradeSandboxMath.estimatedCredit(grades: grades), 3.5, accuracy: 0.001)
    }

    // MARK: - 修读树

    func testPassState() {
        XCTAssertEqual(StudyTreeBuilder.passState(score: 60, gradeLevel: nil), true)
        XCTAssertEqual(StudyTreeBuilder.passState(score: 59, gradeLevel: nil), false)
        XCTAssertEqual(StudyTreeBuilder.passState(score: nil, gradeLevel: "优秀"), true)
        XCTAssertEqual(StudyTreeBuilder.passState(score: nil, gradeLevel: "差"), false)
        XCTAssertEqual(StudyTreeBuilder.passState(score: nil, gradeLevel: "不合格"), false)
        XCTAssertEqual(StudyTreeBuilder.passState(score: nil, gradeLevel: "未通过"), false)
        XCTAssertNil(StudyTreeBuilder.passState(score: nil, gradeLevel: nil))
        XCTAssertNil(StudyTreeBuilder.passState(score: nil, gradeLevel: ""))
    }

    func testStudyTreeDerivedPartial() {
        let grades = [
            grade("g1", "高等数学", 90, 5),
            grade("e1", "大学英语", 55, 3),
            Grade(id: "g3", courseName: "大学化学", score: 0, credit: 2,
                  term: "2026-2027 第1学期", gradeLevel: "不合格",
                  hasNumericScore: false)
        ]
        let courses = [course("c1", "大学英语"), course("c2", "大学物理", weekday: 2)]
        let tree = StudyTreeBuilder.build(grades: grades, courses: courses)

        XCTAssertTrue(tree.partial)
        XCTAssertFalse(tree.partialReasons.isEmpty)
        XCTAssertEqual(tree.categories.map(\.name), ["未标注"])
        XCTAssertNil(tree.requiredCredit)
        XCTAssertNil(tree.gapCredit)
        XCTAssertEqual(tree.earnedCredit, 5, accuracy: 0.001)
        XCTAssertEqual(tree.passedCount, 1)
        XCTAssertEqual(tree.failedCount, 1)
        XCTAssertEqual(tree.currentCount, 2)

        let nodes = tree.categories.first?.nodes ?? []
        let byName = Dictionary(uniqueKeysWithValues: nodes.map { ($0.name, $0) })
        XCTAssertEqual(byName["高等数学"]?.state, .passed)
        XCTAssertEqual(byName["大学英语"]?.state, .current)   // 未过重修归在修
        XCTAssertEqual(byName["大学化学"]?.state, .failed)
        XCTAssertEqual(byName["大学物理"]?.state, .current)
        XCTAssertNil(byName["大学物理"]?.credit)              // 课表无学分，不编造
        XCTAssertNil(tree.categories.first?.gapCredit)
        XCTAssertNil(tree.categories.first?.completionRatio)
    }

    func testStudyTreeRetakePassedCountsOnce() {
        let grades = [
            grade("e1", "大学英语", 55, 3, term: "2026-2027 第1学期"),
            grade("e2", "大学英语", 75, 3, term: "2026-2027 第2学期")
        ]
        let tree = StudyTreeBuilder.build(grades: grades, courses: [])
        XCTAssertEqual(tree.passedCount, 1)
        XCTAssertEqual(tree.earnedCredit, 3, accuracy: 0.001)
    }

    func testStudyTreeWithPlanAndRequirements() {
        let plan = [
            PlanCourseInput(id: "p1", name: "高等数学", category: "必修",
                            credit: 4, score: 90),
            PlanCourseInput(id: "p2", name: "线性代数", category: "必修", credit: 3),
            PlanCourseInput(id: "p3", name: "人工智能", category: "选修",
                            credit: 2, isCurrent: true),
            PlanCourseInput(id: "p4", name: "音乐欣赏", category: "公共选修",
                            credit: 1, score: 95)
        ]
        let requirements = [
            CategoryRequirement(category: "必修", requiredCredit: 7),
            CategoryRequirement(category: "选修", requiredCredit: 2),
            CategoryRequirement(category: "公共选修", requiredCredit: 1)
        ]
        let tree = StudyTreeBuilder.build(grades: [], courses: [],
                                          planCourses: plan,
                                          requirements: requirements)
        XCTAssertFalse(tree.partial)
        XCTAssertEqual(tree.categories.map(\.name), ["必修", "选修", "公共选修"])
        XCTAssertEqual(tree.requiredCredit ?? -1, 10, accuracy: 0.001)
        XCTAssertEqual(tree.earnedCredit, 5, accuracy: 0.001)
        XCTAssertEqual(tree.gapCredit ?? -1, 5, accuracy: 0.001)
        XCTAssertEqual(tree.futureCount, 1)
        XCTAssertEqual(tree.currentCount, 1)

        let required = tree.categories.first(where: { $0.name == "必修" })
        XCTAssertEqual(required?.earnedCredit ?? -1, 4, accuracy: 0.001)
        XCTAssertEqual(required?.gapCredit ?? -1, 3, accuracy: 0.001)
        XCTAssertEqual(required?.futureCredit ?? -1, 3, accuracy: 0.001)
        XCTAssertEqual(required?.completionRatio ?? -1, 4.0 / 7, accuracy: 0.001)

        let elective = tree.categories.first(where: { $0.name == "公共选修" })
        XCTAssertEqual(elective?.isPublicElective, true)
    }

    func testStudyTreePlanMergesGradeEvidence() {
        // 计划节点无成绩时用同名成绩补证据；无证据不在修记未修
        let plan = [
            PlanCourseInput(id: "p1", name: "高等数学", category: "必修", credit: 5),
            PlanCourseInput(id: "p2", name: "概率论", category: "必修", credit: 3)
        ]
        let grades = [grade("g1", "高等数学", 88, 5)]
        let tree = StudyTreeBuilder.build(grades: grades, courses: [],
                                          planCourses: plan)
        let nodes = tree.categories.first?.nodes ?? []
        let byName = Dictionary(uniqueKeysWithValues: nodes.map { ($0.name, $0) })
        XCTAssertEqual(byName["高等数学"]?.state, .passed)
        XCTAssertEqual(byName["概率论"]?.state, .future)
        // 无要求数据：仍 partial，缺口未知
        XCTAssertTrue(tree.partial)
        XCTAssertNil(tree.gapCredit)
    }

    // MARK: - 情景存储

    func testScenarioStoreRoundTrip() throws {
        let suite = "zhike.gradePlan.tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SandboxScenarioStore(defaults: defaults)

        XCTAssertTrue(store.load().isEmpty)
        let older = SandboxScenario(
            id: "s1", name: "保 3.0",
            createdAt: Date(timeIntervalSince1970: 1000),
            updatedAt: Date(timeIntervalSince1970: 1000),
            targetGPA: 3.0,
            courses: [HypotheticalCourse(name: "大学物理", credit: 4,
                                         assumedScore: 75, source: .current)])
        let newer = SandboxScenario(
            id: "s2", name: "冲 3.5",
            createdAt: Date(timeIntervalSince1970: 2000),
            updatedAt: Date(timeIntervalSince1970: 2000),
            targetGPA: 3.5, courses: [])
        store.upsert(older)
        store.upsert(newer)
        XCTAssertEqual(store.load().map(\.id), ["s2", "s1"])
        XCTAssertEqual(store.load().last?.courses.first?.name, "大学物理")
        XCTAssertEqual(store.load().last?.targetGPA ?? -1, 3.0, accuracy: 0.001)

        // 同 id 更新不重复
        var updated = older
        updated.name = "保 3.2"
        updated.updatedAt = Date(timeIntervalSince1970: 3000)
        store.upsert(updated)
        XCTAssertEqual(store.load().count, 2)
        XCTAssertEqual(store.load().first?.name, "保 3.2")

        store.delete(id: "s2")
        XCTAssertEqual(store.load().map(\.id), ["s1"])

        // 损坏数据返回空表不崩溃
        defaults.set(Data("not-json".utf8), forKey: SandboxScenarioStore.storageKey)
        XCTAssertTrue(store.load().isEmpty)
    }
}
