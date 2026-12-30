import Foundation

// MARK: - 成绩预测沙盘 + 培养修读树（只依赖 Foundation，可单测）
//
// 口径来源：安卓设计文档 §3.1/§3.3/§3.4（GPA/均分/模拟器）、§4.2/§4.3
// （修读树三态、通过判定、毕业缺口）。与安卓的一处已知差异：安卓模拟器
// 用线性换算 gpaOf(s)=s/10-5（5.0 制），iOS 成绩页现行 GPA 是
// GradeAnalytics.gradePoint 的 4.0 段位制且无教务系统绩点字段；沙盘若
// 混用两套口径，预测值与页上 GPA 不可比，故沙盘全程跟 iOS 现页同口径。
// 若日后全 App 统一到安卓口径，只改 GradeSandboxMath.gradePoint 一处。
//
// 数据现实（不编造）：现有 Grade/Course 无课程属性（必修/选修/公选）、
// 无培养方案未修计划、无各类最低修读学分，Course 也无学分。因此：
// - 修读树在无 planCourses/requirements 注入时只能由成绩+本学期课表
//   派生，分类记「未标注」、要求/缺口记未知，partial=true 并逐条说明；
// - 沙盘在修课学分未知时用已修课程平均学分估算并标记 creditIsAssumed，
//   界面明示可改，不冒充真实学分；未修课只能手动添加或由 planCourses 注入；
// - 公选排除（安卓 §3.1）因无属性字段无法执行，基线与成绩页 GPA 一致。

// MARK: - 修读树输入（教务修读树解析落地后的注入面）

/// 培养计划课程输入。category/credit/required 缺失时传 nil，如实未知，
/// 不要用猜测值填充。score/gradeLevel/isCurrent 缺失时构建器会用
/// 成绩与本学期课表按课程名补证据。
struct PlanCourseInput: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    /// 课程属性原值（必修/选修/公选/公共选修…）；nil = 未标注。
    var category: String? = nil
    var credit: Double? = nil
    var score: Double? = nil
    var gradeLevel: String? = nil
    /// 是否在本学期课表；nil = 未知，由课表证据补。
    var isCurrent: Bool? = nil
}

/// 某分类的最低修读学分要求（安卓 §4.2「最低修读学分」）。
struct CategoryRequirement: Codable, Hashable {
    var category: String
    var requiredCredit: Double
}

// MARK: - 修读树结果

enum StudyNodeState: String, Codable, Hashable {
    case passed   // 已通过
    case failed   // 已考未过、不在修
    case current  // 在修（含未过重修）
    case future   // 未修（仅计划注入时出现）
    case unknown  // 有记录但判不了通过与否

    var label: String {
        switch self {
        case .passed: return "已通过"
        case .failed: return "未通过"
        case .current: return "在修"
        case .future: return "未修"
        case .unknown: return "待确认"
        }
    }
}

struct StudyTreeNode: Identifiable, Equatable {
    var id: String
    var name: String
    var category: String
    /// nil = 学分未知（在修课表无学分字段），不编造。
    var credit: Double?
    var state: StudyNodeState
    /// 成绩/学期/重修等补充说明；无则空串。
    var detail: String = ""
}

struct StudyTreeCategory: Identifiable, Equatable {
    var id: String { name }
    var name: String
    /// 最低修读学分；nil = 要求未知（无培养方案数据），缺口随之未知。
    var requiredCredit: Double?
    var earnedCredit: Double = 0        // 已通过学分（已知部分）
    var currentCredit: Double = 0       // 在修学分（已知部分）
    var failedCredit: Double = 0        // 未通过学分（已知部分）
    var futureCredit: Double = 0        // 未修学分（已知部分）
    /// 在修课程中存在学分未知者时为 true，currentCredit 只是下限。
    var currentCreditIncomplete: Bool = false
    var nodes: [StudyTreeNode] = []

    var passedCount: Int { nodes.filter { $0.state == .passed }.count }
    var failedCount: Int { nodes.filter { $0.state == .failed }.count }
    var currentCount: Int { nodes.filter { $0.state == .current }.count }
    var futureCount: Int { nodes.filter { $0.state == .future }.count }

    /// 毕业缺口 = 要求 - 已获（安卓 §4.3，下限 0）；要求未知返回 nil。
    var gapCredit: Double? {
        guard let requiredCredit else { return nil }
        return max(requiredCredit - earnedCredit, 0)
    }

    /// 在修全部通过后仍差的学分（在修学分不全时为上限估计）；要求未知 nil。
    var gapAfterCurrentCredit: Double? {
        guard let requiredCredit else { return nil }
        return max(requiredCredit - earnedCredit - currentCredit, 0)
    }

    /// 已获 / 要求（0...1）；要求未知或为 0 返回 nil，界面不画假进度。
    var completionRatio: Double? {
        guard let requiredCredit, requiredCredit > 0 else { return nil }
        return min(max(earnedCredit / requiredCredit, 0), 1)
    }

    /// 公选类（安卓 §3.1 子串判定：含「公选」或「公共选修」）。
    var isPublicElective: Bool {
        name.contains("公选") || name.contains("公共选修")
    }
}

struct StudyTree: Equatable {
    var categories: [StudyTreeCategory] = []
    /// 数据不全（无计划全集/无分类/无要求/学分未知）时为 true。
    var partial: Bool = true
    /// partial 的逐条原因，界面如实展示，不掩盖缺口。
    var partialReasons: [String] = []

    var earnedCredit: Double { categories.reduce(0) { $0 + $1.earnedCredit } }
    var currentCount: Int { categories.reduce(0) { $0 + $1.currentCount } }
    var failedCount: Int { categories.reduce(0) { $0 + $1.failedCount } }
    var futureCount: Int { categories.reduce(0) { $0 + $1.futureCount } }
    var passedCount: Int { categories.reduce(0) { $0 + $1.passedCount } }
    /// 全部类别要求都已知时才给出总要求，否则 nil（不拿部分和冒充总要求）。
    var requiredCredit: Double? {
        guard !categories.isEmpty,
              categories.allSatisfy({ $0.requiredCredit != nil }) else { return nil }
        return categories.reduce(0) { $0 + ($1.requiredCredit ?? 0) }
    }
    var gapCredit: Double? {
        guard let requiredCredit else { return nil }
        return max(requiredCredit - earnedCredit, 0)
    }
}

enum StudyTreeBuilder {
    /// 失败等级集（安卓 §4.2 _py_grade_state，含「差/不合格/未通过」；
    /// 比 GradeAnalytics.isPassed 的判定更全，修读树按此口径）。
    static let failingLevels: Set<String> = ["不及格", "不合格", "未通过", "不通过", "差"]

    /// 通过判定：数字分 ≥60 通过；等级在失败集未通过；其余有等级从宽通过；
    /// 无分数无等级返回 nil（判不了，不误判未修）。
    static func passState(score: Double?, gradeLevel: String?) -> Bool? {
        if let score { return score >= 60 }
        guard let level = gradeLevel?.trimmingCharacters(in: .whitespaces),
              !level.isEmpty else { return nil }
        if failingLevels.contains(level) { return false }
        if level.contains("不及格") || level.contains("不通过")
            || level.contains("未通过") || level.contains("不合格") { return false }
        return true
    }

    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 分类展示序：必修类在前、选修类次之、公选类再次、未标注最后，
    /// 其余按名称稳定排序。
    static func categoryRank(_ name: String) -> Int {
        if name == "未标注" { return 90 }
        if name.contains("公选") || name.contains("公共选修") { return 30 }
        if name.contains("必修") { return 10 }
        if name.contains("选修") { return 20 }
        return 40
    }

    /// 构建修读树。
    /// - planCourses 非空：以计划课程为节点全集（可含未修），成绩/课表只补证据；
    /// - 为空：由成绩（按课程名合并重修记录）+ 本学期课表派生，partial。
    /// - requirements 按分类名匹配；缺失类别要求未知、缺口未知。
    static func build(grades: [Grade], courses: [Course],
                      planCourses: [PlanCourseInput] = [],
                      requirements: [CategoryRequirement] = []) -> StudyTree {
        let currentNames = Set(courses.map { normalizedName($0.name) })
        let gradesByName = Dictionary(grouping: grades) { normalizedName($0.courseName) }
        var reasons: [String] = []
        var nodes: [StudyTreeNode] = []

        if planCourses.isEmpty {
            reasons.append("尚未接入教务培养方案修读树：只含已出成绩与本学期在修课程，未修计划课程不在内")
            nodes = derivedNodes(gradesByName: gradesByName, currentNames: currentNames)
        } else {
            nodes = planCourses.map { plan in
                planNode(plan, gradesByName: gradesByName, currentNames: currentNames)
            }
        }

        if nodes.contains(where: { $0.category == "未标注" }) {
            reasons.append("现有成绩与课表数据无课程属性，相关课程分类记为「未标注」，不按课名猜测必修/选修/公选")
        }
        if nodes.contains(where: { $0.state == .current && $0.credit == nil }) {
            reasons.append("本学期课表无学分字段，在修学分未知，只统计门数")
        }

        let requirementByCategory = Dictionary(
            requirements.map { (normalizedName($0.category), $0.requiredCredit) },
            uniquingKeysWith: { first, _ in first })
        var categoryMap: [String: StudyTreeCategory] = [:]
        for node in nodes {
            var category = categoryMap[node.category]
                ?? StudyTreeCategory(name: node.category,
                                     requiredCredit: requirementByCategory[node.category])
            category.nodes.append(node)
            let credit = max(node.credit ?? 0, 0)
            switch node.state {
            case .passed: category.earnedCredit += credit
            case .failed: category.failedCredit += credit
            case .future: category.futureCredit += credit
            case .current:
                category.currentCredit += credit
                if node.credit == nil { category.currentCreditIncomplete = true }
            case .unknown: break
            }
            categoryMap[node.category] = category
        }

        var categories = Array(categoryMap.values)
        for index in categories.indices {
            categories[index].nodes.sort {
                let rankA = stateRank($0.state)
                let rankB = stateRank($1.state)
                if rankA != rankB { return rankA < rankB }
                return $0.name < $1.name
            }
        }
        categories.sort {
            let rankA = categoryRank($0.name)
            let rankB = categoryRank($1.name)
            if rankA != rankB { return rankA < rankB }
            return $0.name < $1.name
        }

        if categories.contains(where: { $0.requiredCredit == nil }) {
            reasons.append("缺少各分类最低修读学分要求，要求与缺口记为未知，不编造毕业学分")
        }

        return StudyTree(categories: categories,
                         partial: !reasons.isEmpty,
                         partialReasons: reasons)
    }

    private static func stateRank(_ state: StudyNodeState) -> Int {
        switch state {
        case .current: return 0
        case .failed: return 1
        case .future: return 2
        case .passed: return 3
        case .unknown: return 4
        }
    }

    /// 无计划全集时的派生节点：同名成绩合并为一门课（重修多次只记一节点，
    /// 已获学分只算一次）；任一次通过即已通过，未过且在修记在修（重修）。
    private static func derivedNodes(gradesByName: [String: [Grade]],
                                     currentNames: Set<String>) -> [StudyTreeNode] {
        var nodes: [StudyTreeNode] = []
        var seen = Set<String>()
        for (name, attempts) in gradesByName {
            seen.insert(name)
            let passedAttempts = attempts.filter {
                passState(score: $0.numericScore, gradeLevel: $0.gradeLevel) == true
            }
            let isCurrent = currentNames.contains(name)
            if let best = passedAttempts.max(by: { $0.credit < $1.credit }) {
                var detail = "\(best.term) · \(best.displayScore)"
                if isCurrent { detail += " · 本学期也在课表（再修）" }
                if attempts.count > 1 { detail += " · 共 \(attempts.count) 次记录" }
                nodes.append(StudyTreeNode(id: "grade-\(name)", name: name,
                                           category: "未标注",
                                           credit: best.credit > 0 ? best.credit : nil,
                                           state: .passed, detail: detail))
            } else if attempts.contains(where: {
                passState(score: $0.numericScore, gradeLevel: $0.gradeLevel) == false
            }) {
                let latest = attempts.max(by: { $0.term < $1.term })
                let detail = latest.map { "\($0.term) · \($0.displayScore)" } ?? ""
                nodes.append(StudyTreeNode(
                    id: "grade-\(name)", name: name, category: "未标注",
                    credit: latest.flatMap { $0.credit > 0 ? $0.credit : nil },
                    state: isCurrent ? .current : .failed,
                    detail: isCurrent ? detail + " · 重修在修" : detail))
            } else {
                let latest = attempts.max(by: { $0.term < $1.term })
                nodes.append(StudyTreeNode(
                    id: "grade-\(name)", name: name, category: "未标注",
                    credit: latest.flatMap { $0.credit > 0 ? $0.credit : nil },
                    state: isCurrent ? .current : .unknown,
                    detail: latest.map { "\($0.term) · \($0.displayScore)" } ?? ""))
            }
        }
        for name in currentNames where !seen.contains(name) {
            nodes.append(StudyTreeNode(id: "current-\(name)", name: name,
                                       category: "未标注", credit: nil,
                                       state: .current, detail: "本学期在修"))
        }
        return nodes
    }

    /// 计划节点：计划字段优先，缺失证据用成绩/课表按名补。
    /// 三态口径（安卓 §4.2）：通过→已通过；未过且在修→在修；未过不在修→
    /// 未通过；无成绩在修→在修；无成绩不在修→未修。
    private static func planNode(_ plan: PlanCourseInput,
                                 gradesByName: [String: [Grade]],
                                 currentNames: Set<String>) -> StudyTreeNode {
        let name = normalizedName(plan.name)
        let attempts = gradesByName[name] ?? []
        var score = plan.score
        var level = plan.gradeLevel
        if score == nil, level == nil, let attempt = attempts.max(by: { $0.term < $1.term }) {
            score = attempt.numericScore
            level = attempt.gradeLevel
        }
        // 任一次通过即通过（重修通过后计划节点应为已通过）。
        let anyPassed = attempts.contains {
            passState(score: $0.numericScore, gradeLevel: $0.gradeLevel) == true
        }
        let passed = anyPassed || passState(score: score, gradeLevel: level) == true
        let failed = !passed
            && (passState(score: score, gradeLevel: level) == false
                || attempts.contains {
                    passState(score: $0.numericScore, gradeLevel: $0.gradeLevel) == false
                })
        let isCurrent = plan.isCurrent ?? currentNames.contains(name)
        let state: StudyNodeState
        if passed {
            state = .passed
        } else if isCurrent {
            state = .current
        } else if failed {
            state = .failed
        } else if score == nil, level == nil, attempts.isEmpty {
            state = .future
        } else {
            state = .unknown
        }
        var details: [String] = []
        if let score { details.append(String(format: "%.0f 分", score)) }
        else if let level, !level.isEmpty { details.append(level) }
        if failed, isCurrent { details.append("重修在修") }
        if passed, isCurrent { details.append("本学期也在课表（再修）") }
        let category = plan.category.map(normalizedName).flatMap { $0.isEmpty ? nil : $0 }
            ?? "未标注"
        return StudyTreeNode(id: plan.id, name: name, category: category,
                             credit: plan.credit.flatMap { $0 > 0 ? $0 : nil },
                             state: state,
                             detail: details.joined(separator: " · "))
    }
}

// MARK: - 成绩预测沙盘

enum HypotheticalSource: String, Codable, Hashable {
    case current       // 本学期在修
    case failedRetake  // 未通过、假设重修
    case futurePlan    // 培养计划未修（注入）
    case manual        // 手动添加的未修课

    var label: String {
        switch self {
        case .current: return "在修"
        case .failedRetake: return "重修假设"
        case .futurePlan: return "未修（计划）"
        case .manual: return "未修（手动）"
        }
    }
}

/// 一门假设课程：分数滑杆 + 学分（可改）+ 是否计入。
struct HypotheticalCourse: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var credit: Double
    var assumedScore: Double = 80
    var source: HypotheticalSource = .manual
    var included: Bool = true
    /// 学分是估算值（在修课表无学分）时为 true，界面明示可改。
    var creditIsAssumed: Bool = false
    /// 重修假设替换的基线成绩 id：预测时先剔除旧成绩再计入新分，
    /// 避免同一门课在 GPA 分母里算两次。
    var replacesGradeIDs: [String] = []
}

/// 保存到本地的一个沙盘情景（只存本机 UserDefaults，不上传）。
struct SandboxScenario: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var targetGPA: Double? = nil
    var courses: [HypotheticalCourse] = []
}

struct SandboxResult: Equatable {
    var baselineGPA: Double? = nil
    var baselineAverage: Double? = nil
    /// 基线计入 GPA/均分的学分（数字分且学分>0；等级制不计，同成绩页）。
    var baselineCredit: Double = 0
    /// 基线已获学分（含等级制通过课，同 TrainingSummary 口径的通过判定
    /// 以 StudyTreeBuilder.passState 为准）。
    var baselineEarnedCredit: Double = 0
    var projectedGPA: Double? = nil
    var projectedAverage: Double? = nil
    /// 预测计入 GPA/均分的总学分（基线剔除被替换成绩后 + 假设课）。
    var projectedCredit: Double = 0
    /// 预测已获学分：基线已获 + 假设课中假设通过（≥60）的学分
    /// （重修通过不再重复加已获——基线未获，计入一次）。
    var projectedEarnedCredit: Double = 0
    var hypotheticalCredit: Double = 0

    var gpaDelta: Double? {
        guard let baselineGPA, let projectedGPA else { return nil }
        return projectedGPA - baselineGPA
    }
    var averageDelta: Double? {
        guard let baselineAverage, let projectedAverage else { return nil }
        return projectedAverage - baselineAverage
    }
}

/// 目标 GPA 反推结论。
enum TargetFeasibility: Equatable {
    /// 没有计入的假设课学分，无法反推。
    case noHypotheticalCredit
    /// 即使假设课全 0 分也已达目标。
    case alreadyMet
    /// 假设课需达到的平均绩点与对应的统一分数下限（每门同分时）。
    case achievable(requiredGradePoint: Double, requiredUniformScore: Double)
    /// 假设课全满分也达不到；附全满分时的最高可达 GPA。
    case impossible(requiredGradePoint: Double, maxProjectedGPA: Double)
}

enum GradeSandboxMath {
    /// 沙盘绩点换算：跟 iOS 成绩页 GradeAnalytics.gradePoint 同一口径。
    static func gradePoint(score: Double) -> Double {
        GradeAnalytics.gradePoint(score: clampedScore(score))
    }

    static func clampedScore(_ score: Double) -> Double {
        min(max(score, 0), 100)
    }

    /// 段位绩点的反函数：达到某绩点所需的最低分数。
    /// needed ≤0 返回 0；needed >4.0 返回 nil（满分也达不到）。
    static func minimumScore(forGradePoint needed: Double) -> Double? {
        if needed <= 0 { return 0 }
        // 与 GradeAnalytics.gradePoint 段位表一一对应（下限分 → 绩点）。
        let bands: [(score: Double, point: Double)] = [
            (60, 1.0), (64, 1.5), (68, 2.0), (72, 2.3), (75, 2.7),
            (78, 3.0), (82, 3.3), (85, 3.7), (90, 4.0)
        ]
        for band in bands where needed <= band.point + 1e-9 {
            return band.score
        }
        return nil
    }

    /// 基线汇总：数字分成绩的绩点/分数加权和与学分、已获学分。
    private static func baselineSums(grades: [Grade], excludingIDs: Set<String>)
        -> (points: Double, scoreSum: Double, credit: Double, earned: Double) {
        var points = 0.0
        var scoreSum = 0.0
        var credit = 0.0
        // 已获学分按课程名去重（重修多次通过只算一次，与修读树一致）。
        var earnedByName: [String: Double] = [:]
        for grade in grades where !excludingIDs.contains(grade.id) {
            if StudyTreeBuilder.passState(score: grade.numericScore,
                                          gradeLevel: grade.gradeLevel) == true {
                let name = StudyTreeBuilder.normalizedName(grade.courseName)
                earnedByName[name] = max(earnedByName[name] ?? 0, max(grade.credit, 0))
            }
            guard grade.credit > 0, let score = grade.numericScore else { continue }
            points += gradePoint(score: score) * grade.credit
            scoreSum += score * grade.credit
            credit += grade.credit
        }
        return (points, scoreSum, credit, earnedByName.values.reduce(0, +))
    }

    private static func activeCourses(_ courses: [HypotheticalCourse]) -> [HypotheticalCourse] {
        courses.filter { $0.included && $0.credit > 0 }
    }

    /// 实时重算：基线（现有成绩）→ 预测（基线剔除被重修替换的旧成绩
    /// + 计入的假设课）。无可计学分时 GPA/均分为 nil，界面显示 --。
    static func evaluate(grades: [Grade], courses: [HypotheticalCourse]) -> SandboxResult {
        let active = activeCourses(courses)
        let replacedIDs = Set(active.flatMap(\.replacesGradeIDs))
        let base = baselineSums(grades: grades, excludingIDs: [])
        let kept = baselineSums(grades: grades, excludingIDs: replacedIDs)

        var points = kept.points
        var scoreSum = kept.scoreSum
        var credit = kept.credit
        var earned = kept.earned
        var hypotheticalCredit = 0.0
        for course in active {
            let score = clampedScore(course.assumedScore)
            points += gradePoint(score: score) * course.credit
            scoreSum += score * course.credit
            credit += course.credit
            hypotheticalCredit += course.credit
            if score >= 60 { earned += course.credit }
        }

        return SandboxResult(
            baselineGPA: base.credit > 0 ? base.points / base.credit : nil,
            baselineAverage: base.credit > 0 ? base.scoreSum / base.credit : nil,
            baselineCredit: base.credit,
            baselineEarnedCredit: base.earned,
            projectedGPA: credit > 0 ? points / credit : nil,
            projectedAverage: credit > 0 ? scoreSum / credit : nil,
            projectedCredit: credit,
            projectedEarnedCredit: earned,
            hypotheticalCredit: hypotheticalCredit)
    }

    /// 假设课统一取某分数时的预测 GPA（最高可达/保底估算用）。
    static func projectedGPA(grades: [Grade], courses: [HypotheticalCourse],
                             assumingUniformScore score: Double) -> Double? {
        let uniform = courses.map { course -> HypotheticalCourse in
            var copy = course
            copy.assumedScore = score
            return copy
        }
        return evaluate(grades: grades, courses: uniform).projectedGPA
    }

    /// 目标 GPA 反推：假设课平均绩点至少多少、统一分数至少多少。
    /// 公式：needed = (target × (保留基线学分 + 假设学分) − 保留基线绩点和)
    ///               / 假设学分；分数下限走段位反函数（每门同分口径，
    ///               各门分数可高低搭配，只要加权绩点达标）。
    static func requiredForTargetGPA(_ target: Double, grades: [Grade],
                                     courses: [HypotheticalCourse]) -> TargetFeasibility {
        let active = activeCourses(courses)
        let hypotheticalCredit = active.reduce(0) { $0 + $1.credit }
        guard hypotheticalCredit > 0 else { return .noHypotheticalCredit }
        let replacedIDs = Set(active.flatMap(\.replacesGradeIDs))
        let kept = baselineSums(grades: grades, excludingIDs: replacedIDs)
        let needed = (target * (kept.credit + hypotheticalCredit) - kept.points)
            / hypotheticalCredit
        if needed <= 0 { return .alreadyMet }
        guard let score = minimumScore(forGradePoint: needed) else {
            let maxGPA = projectedGPA(grades: grades, courses: courses,
                                      assumingUniformScore: 100) ?? 0
            return .impossible(requiredGradePoint: needed, maxProjectedGPA: maxGPA)
        }
        return .achievable(requiredGradePoint: needed, requiredUniformScore: score)
    }

    /// 目标加权均分反推（线性精确值）：假设课加权平均分至少多少；
    /// 返回值可 >100（达不到）或 ≤0（已达标），由界面如实呈现。
    static func requiredAverageForTarget(_ targetAverage: Double, grades: [Grade],
                                         courses: [HypotheticalCourse]) -> Double? {
        let active = activeCourses(courses)
        let hypotheticalCredit = active.reduce(0) { $0 + $1.credit }
        guard hypotheticalCredit > 0 else { return nil }
        let replacedIDs = Set(active.flatMap(\.replacesGradeIDs))
        let kept = baselineSums(grades: grades, excludingIDs: replacedIDs)
        return (targetAverage * (kept.credit + hypotheticalCredit) - kept.scoreSum)
            / hypotheticalCredit
    }

    /// 在修课学分未知时的估算值：已修数字分课程的平均学分（取整到 0.5，
    /// 钳在 0.5...6）；无已修数据时 2.0。仅作可改的初始值并标记估算。
    static func estimatedCredit(grades: [Grade]) -> Double {
        let credits = grades.filter { $0.credit > 0 }.map(\.credit)
        guard !credits.isEmpty else { return 2.0 }
        let mean = credits.reduce(0, +) / Double(credits.count)
        return min(max((mean * 2).rounded() / 2, 0.5), 6)
    }

    /// 沙盘候选课派生：在修（未通过者）+ 未通过重修假设 + 计划未修。
    /// 已通过且在修的课不重复加入；同名只出现一次。
    static func candidates(grades: [Grade], courses: [Course],
                           planCourses: [PlanCourseInput] = []) -> [HypotheticalCourse] {
        let tree = StudyTreeBuilder.build(grades: grades, courses: courses,
                                          planCourses: planCourses)
        let estimate = estimatedCredit(grades: grades)
        let gradesByName = Dictionary(grouping: grades) {
            StudyTreeBuilder.normalizedName($0.courseName)
        }
        var result: [HypotheticalCourse] = []
        var seen = Set<String>()
        for category in tree.categories {
            for node in category.nodes where node.state == .current
                || node.state == .failed || node.state == .future {
                guard seen.insert(node.name).inserted else { continue }
                let attempts = gradesByName[node.name] ?? []
                let failedIDs = attempts.filter {
                    StudyTreeBuilder.passState(score: $0.numericScore,
                                               gradeLevel: $0.gradeLevel) == false
                }.map(\.id)
                let source: HypotheticalSource
                switch node.state {
                case .failed: source = .failedRetake
                case .future: source = .futurePlan
                default: source = failedIDs.isEmpty ? .current : .failedRetake
                }
                result.append(HypotheticalCourse(
                    name: node.name,
                    credit: node.credit ?? estimate,
                    assumedScore: 80,
                    source: source,
                    included: true,
                    creditIsAssumed: node.credit == nil,
                    replacesGradeIDs: source == .failedRetake ? failedIDs : []))
            }
        }
        return result
    }
}

// MARK: - 情景本地存储

/// 沙盘情景存本机 UserDefaults（JSON）；损坏数据返回空表不崩溃，
/// 上限 20 个、按更新时间倒序。defaults 可注入便于单测隔离。
struct SandboxScenarioStore {
    static let storageKey = "zhike.gradePlan.scenarios.v1"
    static let maxCount = 20

    var defaults: UserDefaults = .standard

    func load() -> [SandboxScenario] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let scenarios = try? JSONDecoder().decode([SandboxScenario].self, from: data)
        else { return [] }
        return scenarios.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 新增或更新（同 id 覆盖），返回保存后的全表。
    @discardableResult
    func upsert(_ scenario: SandboxScenario) -> [SandboxScenario] {
        var all = load().filter { $0.id != scenario.id }
        all.insert(scenario, at: 0)
        return persist(Array(all.prefix(Self.maxCount)))
    }

    @discardableResult
    func delete(id: String) -> [SandboxScenario] {
        persist(load().filter { $0.id != id })
    }

    @discardableResult
    private func persist(_ scenarios: [SandboxScenario]) -> [SandboxScenario] {
        if let data = try? JSONEncoder().encode(scenarios) {
            defaults.set(data, forKey: Self.storageKey)
        }
        return scenarios
    }
}
