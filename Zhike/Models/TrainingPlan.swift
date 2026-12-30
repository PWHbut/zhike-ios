import Foundation

// MARK: - 培养方案解析 + 选课只读（只依赖 Foundation，可单测）
//
// 口径移植自安卓 urp.py（只读参考）：
// - 培养主源 planCompletion「培养方案课程修读情况」树：分类节点带括号
//   统计（最低修读学分/通过学分/缺修门数…），课程叶节点形如
//   [090078]创新思维与实践[1学分]{(必修,84.0(20260630))}，未修只有裸名；
//   分类归属取「从顶层数第一个带统计的分类祖先」，无统计退最深祖先；
//   同课程号重复只留一条、带成绩优先；认作计划树至少 2 门课程叶。
// - 要求学分取分类「最低修读学分」（次选「要求学分」），为 0 视为未知
//   （安卓求和时同样剔除 0），不编造毕业要求。
// - 选课只读课程池（安卓 get_course_pool）：常见入口逐个试，字段名归一，
//   拿不到如实标注原因，绝不编造可选课程、不代选不提交。
// 解析不出的部分一律留空/未知：无分类记未标注（由修读树构建器处理），
// 无学分/无成绩不猜，已选状态只认接口明示字段。

// MARK: - 培养方案快照

/// 一次成功解析的培养方案（计划课程全集 + 各分类要求学分）。
/// username 为归属学号：本地缓存恢复时须与登录学号一致，防串号。
struct TrainingPlanSnapshot: Codable, Equatable {
    var planCourses: [PlanCourseInput] = []
    var requirements: [CategoryRequirement] = []
    /// 数据来源文案（如「教务培养方案修读情况」），界面如实展示。
    var source: String = ""
    var fetchedAt: Date? = nil
    var username: String? = nil

    var isEmpty: Bool { planCourses.isEmpty }
}

// MARK: - 选课只读模型

/// 一门可选/已选课程的只读信息；未知字段为 nil/空串，不编造。
struct SelectionCourse: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var code: String = ""
    var name: String
    var teacher: String = ""
    var credit: Double? = nil
    var timeText: String = ""
    var room: String = ""
    /// 课程性质/分类原值（必修/选修/公选…）；空 = 未标注。
    var type: String = ""
    var capacity: Int? = nil
    var remaining: Int? = nil
    /// 是否已选：只认接口明示或本地课表证据，未知为 nil，不猜。
    var selected: Bool? = nil
    /// 状态说明（本地推导时标注口径，如「培养计划未修」）。
    var detail: String = ""
}

/// 一次选课课程池查询结果。available=false 时 reason 说明原因
/// （not_open 教务未开放 / network 连不上），界面改走本地推导并标注。
struct CoursePoolSnapshot: Codable, Equatable {
    var available: Bool = false
    var courses: [SelectionCourse] = []
    var reason: String? = nil
    var source: String = ""
    var fetchedAt: Date? = nil
    var username: String? = nil

    var reasonText: String {
        switch reason {
        case "not_open": return "教务选课接口未开放或暂无可选课程数据"
        case "network": return "选课接口暂时连不上（可能仅限校园网或夜间维护）"
        case "expired": return "教务会话已失效，请重新登录"
        default: return "选课接口暂不可用"
        }
    }
}

// MARK: - 培养方案解析

enum TrainingPlanParser {
    /// 认作「计划树」的最低课程叶数（安卓 _PY_TREE_MIN_COURSES，防误采杂表）。
    static let minCourses = 2
    /// 修读树的五个固定课组名（强智方案页实证构成）。
    static let groupNames = ["通识教育课", "学科基础课", "实践环节",
                             "专业核心课", "专业选修课"]
    static let gradeWords: Set<String> = ["优秀", "良好", "中等", "及格", "合格",
                                          "通过", "不及格", "不合格", "未通过", "差"]
    static let statKeys = ["最低修读学分", "要求学分", "通过学分", "已修学分",
                           "已修课程门数", "已修门数", "及格课程门数", "通过门数",
                           "未及格课程门数", "未通过门数", "必修课缺修门数",
                           "选修课缺修门数", "缺修门数", "总学分", "总门数"]

    /// 解析入口：先按 JSON（树/课程行）试，再按 HTML（节点文本序列）试；
    /// 都认不出计划树（课程叶 < 2）返回 nil，由上层保留本地派生并标注。
    static func parse(data: Data, source: String) -> TrainingPlanSnapshot? {
        if let json = try? JSONSerialization.jsonObject(with: data),
           let snapshot = parse(jsonObject: json, source: source) {
            return snapshot
        }
        let html = String(data: data, encoding: .utf8) ?? ""
        return parse(html: html, source: source)
    }

    static func parse(jsonObject json: Any, source: String) -> TrainingPlanSnapshot? {
        let nodes = normalizedNodes(json)
        if !nodes.isEmpty, let snapshot = buildFromTree(nodes, source: source) {
            return snapshot
        }
        return buildFromCourseRows(json, source: source)
    }

    static func parse(html: String, source: String) -> TrainingPlanSnapshot? {
        guard !html.isEmpty else { return nil }
        let cleaned = decodedTextForms(html)
        // 候选节点文本两路：内嵌 JSON 的 text/name/title/label 值、
        // HTML 文本节点；取课程锚点多的一路做顺序扫描（文档序即树序，
        // 分类节点在先、其课程叶随后，与安卓锚点泛提取同口径）。
        let jsonTexts = jsonNodeTexts(cleaned)
        let htmlTexts = htmlTextNodes(cleaned)
        let candidates = [jsonTexts, htmlTexts].sorted {
            courseAnchorCount($0) > courseAnchorCount($1)
        }
        for texts in candidates {
            if let snapshot = buildFromNodeTexts(texts, source: source) {
                return snapshot
            }
        }
        return nil
    }

    // MARK: 课程叶 / 分类节点文本解析（安卓 _py_tree_parse_* 移植）

    struct ParsedCourse {
        var code: String
        var name: String
        var credit: Double?
        var nature: String?
        var score: Double?
        var gradeLevel: String?
        var hasGrade: Bool { score != nil || gradeLevel != nil }
    }

    struct ParsedCategory {
        var name: String
        var nature: String
        var stats: [String: Double]
        var label: String { nature.isEmpty ? name : "\(name)（\(nature)）" }
        /// 要求学分：最低修读学分优先、要求学分次之；0/缺失为未知。
        var requiredCredit: Double? {
            let value = stats["最低修读学分"] ?? stats["要求学分"]
            guard let value, value > 0 else { return nil }
            return value
        }
    }

    private static let courseRegex = try? NSRegularExpression(
        pattern: #"^\s*[\[【［]\s*([0-9A-Za-z][0-9A-Za-z\-]*)\s*[\]】］]\s*(.+)$"#,
        options: [.dotMatchesLineSeparators])
    private static let creditRegex = try? NSRegularExpression(
        pattern: #"[\[【［]\s*([0-9]+(?:\.[0-9]+)?)\s*学分\s*[\]】］]"#)
    private static let scoreIdentRegex = try? NSRegularExpression(
        pattern: #"^(.+?)\s*[\(（]\s*([0-9][0-9\-]{2,15})\s*[\)）]$"#)

    /// 修读树课程叶文本 → 结构化课程；无 [课程号] 前缀返回 nil。
    /// 成绩块 {} 与 () 两种包裹都认，成绩可为等级词，可无学分/无成绩块。
    static func parseCourseText(_ text: String) -> ParsedCourse? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = courseRegex,
              let match = regex.firstMatch(
                in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let codeRange = Range(match.range(at: 1), in: trimmed),
              let restRange = Range(match.range(at: 2), in: trimmed) else { return nil }
        let code = String(trimmed[codeRange]).trimmingCharacters(in: .whitespaces)
        var rest = String(trimmed[restRange]).trimmingCharacters(in: .whitespaces)
        var score: Double?
        var gradeLevel: String?
        var nature: String?
        if let block = tailBlock(rest) {
            var inner = block.inner
            rest = block.head
            if inner.count >= 2, let first = inner.first, let last = inner.last,
               "(（".contains(first), ")）".contains(last) {
                inner = String(inner.dropFirst().dropLast())
                    .trimmingCharacters(in: .whitespaces)
            }
            for segment in inner.split(whereSeparator: { $0 == "," || $0 == "，" }) {
                let part = segment.trimmingCharacters(in: .whitespaces)
                if part.isEmpty { continue }
                if let ident = scoreIdent(part) {
                    applyScoreToken(ident, score: &score, gradeLevel: &gradeLevel)
                } else if gradeWords.contains(part) || Double(part) != nil {
                    applyScoreToken(part, score: &score, gradeLevel: &gradeLevel)
                } else if nature == nil {
                    nature = part
                }
            }
        }
        var credit: Double?
        if let regex = creditRegex,
           let match = regex.firstMatch(
            in: rest, range: NSRange(rest.startIndex..., in: rest)),
           let range = Range(match.range(at: 1), in: rest) {
            credit = Double(rest[range])
            rest = regex.stringByReplacingMatches(
                in: rest, range: NSRange(rest.startIndex..., in: rest),
                withTemplate: "")
        }
        let name = rest.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !name.isEmpty else { return nil }
        return ParsedCourse(code: code, name: name,
                            credit: credit.flatMap { $0 > 0 ? $0 : nil },
                            nature: nature, score: score, gradeLevel: gradeLevel)
    }

    private static func applyScoreToken(_ token: String, score: inout Double?,
                                        gradeLevel: inout String?) {
        if let value = Double(token) {
            score = value
        } else if gradeWords.contains(token) {
            gradeLevel = token
        }
    }

    /// 「成绩(学期标识)」段 → 成绩部分；不像则 nil。
    private static func scoreIdent(_ part: String) -> String? {
        guard let regex = scoreIdentRegex,
              let match = regex.firstMatch(
                in: part, range: NSRange(part.startIndex..., in: part)),
              let range = Range(match.range(at: 1), in: part) else { return nil }
        return String(part[range]).trimmingCharacters(in: .whitespaces)
    }

    /// 剥离尾部成绩块 → (块内文本, 剩余文本)。
    /// {} 块无条件认；() 块须校验内容像成绩块，否则多半是课名自带括号
    /// （如「毕业设计（论文）」），不动它（安卓 _py_tree_tail_block 口径）。
    static func tailBlock(_ rest: String) -> (inner: String, head: String)? {
        let s = rest.trimmingCharacters(in: .whitespaces)
        guard let close = s.last, "}｝)）".contains(close) else { return nil }
        let isBrace = "}｝".contains(close)
        let opens: Set<Character> = isBrace ? ["{", "｛"] : ["(", "（"]
        let closes: Set<Character> = isBrace ? ["}", "｝"] : [")", "）"]
        var depth = 0
        var startIndex: String.Index?
        var index = s.endIndex
        while index > s.startIndex {
            index = s.index(before: index)
            let ch = s[index]
            if closes.contains(ch) {
                depth += 1
            } else if opens.contains(ch) {
                depth -= 1
                if depth == 0 {
                    startIndex = index
                    break
                }
            }
        }
        guard let start = startIndex else { return nil }
        let inner = String(s[s.index(after: start)..<s.index(before: s.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        let head = String(s[..<start]).trimmingCharacters(in: .whitespaces)
        if isBrace { return (inner, head) }
        var probe = inner
        if probe.count >= 2, let first = probe.first, let last = probe.last,
           "(（".contains(first), ")）".contains(last) {
            probe = String(probe.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespaces)
        }
        let segments = probe.split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for part in segments {
            if let token = scoreIdent(part),
               gradeWords.contains(token) || Double(token) != nil {
                return (inner, head)
            }
            if gradeWords.contains(part) { return (inner, head) }
        }
        if segments.count >= 2, segments.contains(where: { Double($0) != nil }) {
            return (inner, head)
        }
        return nil
    }

    /// 修读树分类节点文本 → {name, nature, stats}。
    static func parseCategoryText(_ text: String) -> ParsedCategory {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var stats: [String: Double] = [:]
        for key in statKeys {
            let pattern = NSRegularExpression.escapedPattern(for: key)
                + #"\s*[:：]\s*([0-9]+(?:\.[0-9]+)?)"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(
                in: s, range: NSRange(s.startIndex..., in: s)),
               let range = Range(match.range(at: 1), in: s),
               let value = Double(s[range]) {
                stats[key] = value
            }
        }
        let name = s.split(whereSeparator: { $0 == "(" || $0 == "（" })
            .first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        var nature = ""
        if let regex = try? NSRegularExpression(pattern: #"[\(\（]([^\(\)（）]{1,12})[\)\）]"#),
           let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let range = Range(match.range(at: 1), in: s) {
            let candidate = String(s[range]).trimmingCharacters(in: .whitespaces)
            if !candidate.contains(":"), !candidate.contains("："),
               !candidate.contains("学分"), !candidate.contains("门数") {
                nature = candidate
            }
        }
        return ParsedCategory(name: name, nature: nature, stats: stats)
    }

    /// 是否可作当前分类：带统计、或固定课组名、或带性质括号的短名；
    /// 根节点（培养方案…）与学期分组不作分类，避免吞掉真分类。
    static func isCategoryNode(_ category: ParsedCategory, text: String) -> Bool {
        let name = category.name
        guard !name.isEmpty, name.count <= 40 else { return false }
        let rootWords = ["培养方案", "修读情况", "完成情况", "指导性", "教学计划"]
        if rootWords.contains(where: { name.contains($0) }) { return false }
        if name.contains("学期") || name.contains("学年") { return false }
        if !category.stats.isEmpty { return true }
        if groupNames.contains(name) { return true }
        let natures = ["必修", "选修", "公选", "公共选修", "限选", "任选", "实践"]
        return natures.contains(category.nature)
    }

    // MARK: 节点序列 / 树 → 快照

    private struct Accumulator {
        var courses: [PlanCourseInput] = []
        var indexByCode: [String: Int] = [:]
        var hasGradeByCode: [String: Bool] = [:]
        var requirementByCategory: [String: Double] = [:]
        var categoryOrder: [String] = []

        mutating func recordCategory(_ category: ParsedCategory) {
            if !categoryOrder.contains(category.label) {
                categoryOrder.append(category.label)
            }
            if let required = category.requiredCredit,
               requirementByCategory[category.label] == nil {
                requirementByCategory[category.label] = required
            }
        }

        mutating func add(_ course: ParsedCourse, categoryLabel: String?) {
            let input = PlanCourseInput(
                id: "plan-\(course.code)", name: course.name,
                category: categoryLabel ?? course.nature,
                credit: course.credit, score: course.score,
                gradeLevel: course.gradeLevel, isCurrent: nil)
            if let existing = indexByCode[course.code] {
                // 同课程号重复只留一条，带成绩的优先补齐（安卓口径）。
                if course.hasGrade, hasGradeByCode[course.code] != true {
                    var merged = courses[existing]
                    merged.score = input.score ?? merged.score
                    merged.gradeLevel = input.gradeLevel ?? merged.gradeLevel
                    merged.credit = merged.credit ?? input.credit
                    merged.category = merged.category ?? input.category
                    courses[existing] = merged
                    hasGradeByCode[course.code] = true
                }
                return
            }
            indexByCode[course.code] = courses.count
            hasGradeByCode[course.code] = course.hasGrade
            courses.append(input)
        }

        func snapshot(source: String) -> TrainingPlanSnapshot? {
            guard courses.count >= TrainingPlanParser.minCourses else { return nil }
            let usedCategories = Set(courses.compactMap(\.category))
            let requirements = categoryOrder
                .filter { usedCategories.contains($0) }
                .compactMap { label -> CategoryRequirement? in
                    guard let required = requirementByCategory[label] else { return nil }
                    return CategoryRequirement(category: label, requiredCredit: required)
                }
            return TrainingPlanSnapshot(planCourses: courses,
                                        requirements: requirements,
                                        source: source)
        }
    }

    /// 节点文本顺序扫描：分类节点设定当前分类，后续课程叶归入该分类；
    /// 无分类祖先时退到课程性质，再无则未标注（category=nil）。
    static func buildFromNodeTexts(_ texts: [String],
                                   source: String) -> TrainingPlanSnapshot? {
        var accumulator = Accumulator()
        var current: ParsedCategory?
        for text in texts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 400 else { continue }
            if let course = parseCourseText(trimmed) {
                accumulator.add(course, categoryLabel: current?.label)
                continue
            }
            let category = parseCategoryText(trimmed)
            if isCategoryNode(category, text: trimmed) {
                current = category
                accumulator.recordCategory(category)
            }
        }
        return accumulator.snapshot(source: source)
    }

    struct TreeNode {
        var text: String
        var children: [TreeNode] = []
    }

    /// JSON 树走查：每门课归到第一个带统计的分类祖先，无统计退最深祖先。
    static func buildFromTree(_ nodes: [TreeNode],
                              source: String) -> TrainingPlanSnapshot? {
        var accumulator = Accumulator()
        func walk(_ nodes: [TreeNode], path: [ParsedCategory]) {
            for node in nodes {
                let text = node.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let course = parseCourseText(text) {
                    let chosen = path.first(where: { !$0.stats.isEmpty }) ?? path.last
                    if let chosen { accumulator.recordCategory(chosen) }
                    accumulator.add(course, categoryLabel: chosen?.label)
                    walk(node.children, path: path)
                    continue
                }
                let category = parseCategoryText(text)
                if isCategoryNode(category, text: text) {
                    accumulator.recordCategory(category)
                    walk(node.children, path: path + [category])
                } else {
                    walk(node.children, path: path)
                }
            }
        }
        walk(nodes, path: [])
        return accumulator.snapshot(source: source)
    }

    /// JSON 树节点归一：easyui（text/children）、ztree（name、id/pId 平铺）、
    /// 通用（title/label + nodes/child/items）。
    static func normalizedNodes(_ json: Any) -> [TreeNode] {
        var array: [Any]?
        if let list = json as? [Any] {
            array = list
        } else if let dict = json as? [String: Any] {
            for key in ["rows", "data", "treeData", "list", "result", "nodes", "children"] {
                if let list = dict[key] as? [Any], !list.isEmpty {
                    array = list
                    break
                }
            }
            if array == nil, dict["text"] != nil || dict["name"] != nil {
                array = [dict]
            }
            if array == nil {
                for value in dict.values {
                    if let list = value as? [Any], !list.isEmpty,
                       list.first is [String: Any] {
                        array = list
                        break
                    }
                }
            }
        }
        guard let items = array else { return [] }
        let dicts = items.compactMap { $0 as? [String: Any] }
        if !dicts.isEmpty, dicts.count == items.count,
           dicts.allSatisfy({ $0["id"] != nil && $0["pId"] != nil }) {
            return flatTree(dicts)
        }
        return items.compactMap { normalizedNode($0) }
    }

    private static func normalizedNode(_ raw: Any) -> TreeNode? {
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : TreeNode(text: trimmed)
        }
        guard let dict = raw as? [String: Any] else { return nil }
        var text = ""
        for key in ["text", "name", "title", "label", "courseName", "kcmc"] {
            let value = stringValue(dict[key]).trimmingCharacters(in: .whitespaces)
            if !value.isEmpty {
                text = value
                break
            }
        }
        var children: [TreeNode] = []
        for key in ["children", "child", "nodes", "items"] {
            if let list = dict[key] as? [Any] {
                children = list.compactMap { normalizedNode($0) }
                break
            }
        }
        if text.isEmpty, children.isEmpty { return nil }
        return TreeNode(text: text, children: children)
    }

    private static func flatTree(_ dicts: [[String: Any]]) -> [TreeNode] {
        // ztree simpleData 平铺：按 pId 建父子表后递归组装（值类型节点
        // 不能边挂边拷贝，须自底向上构建；visited 防环）。
        var textByID: [String: String] = [:]
        var childIDsByParent: [String: [String]] = [:]
        var rootIDs: [String] = []
        for dict in dicts {
            let id = stringValue(dict["id"])
            guard !id.isEmpty, textByID[id] == nil,
                  let node = normalizedNode(dict) else { continue }
            textByID[id] = node.text
        }
        for dict in dicts {
            let id = stringValue(dict["id"])
            guard textByID[id] != nil else { continue }
            let parentID = stringValue(dict["pId"])
            if parentID != id, textByID[parentID] != nil {
                if childIDsByParent[parentID]?.contains(id) != true {
                    childIDsByParent[parentID, default: []].append(id)
                }
            } else if !rootIDs.contains(id) {
                rootIDs.append(id)
            }
        }
        func build(_ id: String, visited: Set<String>) -> TreeNode? {
            guard let text = textByID[id], !visited.contains(id) else { return nil }
            var nextVisited = visited
            nextVisited.insert(id)
            let children = (childIDsByParent[id] ?? [])
                .compactMap { build($0, visited: nextVisited) }
            return TreeNode(text: text, children: children)
        }
        return rootIDs.compactMap { build($0, visited: []) }
    }

    /// 课程行 DTO 回退（schemeScores 类接口）：courseName/credit/性质/成绩
    /// 字段归一；无分类要求数据，要求保持未知。
    static func buildFromCourseRows(_ json: Any,
                                    source: String) -> TrainingPlanSnapshot? {
        let rows = CoursePoolParser.rowsFromJSON(json)
        var accumulator = Accumulator()
        for (index, row) in rows.enumerated() {
            let name = CoursePoolParser.pick(
                row, ["courseName", "kcmc", "课程名称", "课程名", "name"])
            guard !name.isEmpty else { continue }
            let code = CoursePoolParser.pick(
                row, ["courseNumber", "kch", "课程号", "courseCode", "code"])
            let nature = CoursePoolParser.pick(
                row, ["coursePropertiesName", "courseType", "课程性质", "type"])
            let creditText = CoursePoolParser.pick(
                row, ["credit", "coursePoint", "学分", "xf"])
            let scoreText = CoursePoolParser.pick(row, ["cj", "score", "成绩"])
            let levelText = CoursePoolParser.pick(row, ["gradeName", "等级"])
            let course = ParsedCourse(
                code: code.isEmpty ? "row\(index)" : code,
                name: name,
                credit: Double(creditText).flatMap { $0 > 0 ? $0 : nil },
                nature: nature.isEmpty ? nil : nature,
                score: Double(scoreText),
                gradeLevel: Double(scoreText) == nil && gradeWords.contains(levelText)
                    ? levelText
                    : (Double(scoreText) == nil && gradeWords.contains(scoreText)
                        ? scoreText : nil))
            accumulator.add(course, categoryLabel: nature.isEmpty ? nil : nature)
        }
        return accumulator.snapshot(source: source)
    }

    // MARK: 文本形态处理

    /// \uXXXX 转义与 HTML 实体解码（教务页两种藏身形态都认）。
    static func decodedTextForms(_ text: String) -> String {
        var out = text
        if let regex = try? NSRegularExpression(pattern: #"\\u([0-9a-fA-F]{4})"#) {
            let matches = regex.matches(
                in: out, range: NSRange(out.startIndex..., in: out)).reversed()
            for match in matches {
                guard let whole = Range(match.range, in: out),
                      let hexRange = Range(match.range(at: 1), in: out),
                      let value = UInt32(out[hexRange], radix: 16),
                      let scalar = UnicodeScalar(value) else { continue }
                out.replaceSubrange(whole, with: String(scalar))
            }
        }
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
                        "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (entity, replacement) in entities {
            out = out.replacingOccurrences(of: entity, with: replacement)
        }
        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let matches = regex.matches(
                in: out, range: NSRange(out.startIndex..., in: out)).reversed()
            for match in matches {
                guard let whole = Range(match.range, in: out),
                      let numRange = Range(match.range(at: 1), in: out),
                      let value = UInt32(out[numRange]),
                      let scalar = UnicodeScalar(value) else { continue }
                out.replaceSubrange(whole, with: String(scalar))
            }
        }
        return out
    }

    private static func courseAnchorCount(_ texts: [String]) -> Int {
        texts.filter { parseCourseText($0) != nil }.count
    }

    /// 内嵌 JSON 里 text/name/title/label 的字符串值（保持文档序）。
    static func jsonNodeTexts(_ html: String) -> [String] {
        let pattern = #""(?:text|name|title|label)"\s*:\s*"((?:\\.|[^"\\])*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            .compactMap { match -> String? in
                guard let range = Range(match.range(at: 1), in: html) else { return nil }
                return unescapeJSONString(String(html[range]))
            }
    }

    private static func unescapeJSONString(_ text: String) -> String {
        text.replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\n", with: " ")
            .replacingOccurrences(of: "\\r", with: " ")
            .replacingOccurrences(of: "\\t", with: " ")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// HTML 文本节点（标签之间的文本，保持文档序，空白折叠）。
    static func htmlTextNodes(_ html: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #">([^<]{2,400})<"#, options: [.dotMatchesLineSeparators])
        else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            .compactMap { match -> String? in
                guard let range = Range(match.range(at: 1), in: html) else { return nil }
                let text = String(html[range])
                    .split(whereSeparator: { $0.isWhitespace })
                    .joined(separator: " ")
                return text.isEmpty ? nil : text
            }
    }

    static func stringValue(_ value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }
}

// MARK: - 选课课程池解析（安卓 _rows_from_json/_norm_pool 移植）

enum CoursePoolParser {
    static let maxRows = 300

    static func pick(_ row: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            let value = TrainingPlanParser.stringValue(row[key])
                .trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { return value }
        }
        return ""
    }

    /// 任意层级 JSON 里找课程列表：第一个足够像课程表的 dict 列表。
    static func rowsFromJSON(_ json: Any) -> [[String: Any]] {
        let nameKeys = ["courseName", "kcmc", "name", "课程名称", "课程名"]
        var found: [[String: Any]] = []
        func walk(_ node: Any, depth: Int) {
            if depth > 6 || !found.isEmpty { return }
            if let list = node as? [Any] {
                let dicts = list.compactMap { $0 as? [String: Any] }
                if !dicts.isEmpty, dicts.count == list.count {
                    let sample = Array(dicts.prefix(5))
                    let hits = sample.filter { row in
                        nameKeys.contains { row[$0] != nil }
                    }.count
                    if hits >= max(1, min(3, sample.count)) {
                        found = dicts
                        return
                    }
                }
                for value in list.prefix(20) { walk(value, depth: depth + 1) }
            } else if let dict = node as? [String: Any] {
                for value in Array(dict.values.prefix(20)) {
                    walk(value, depth: depth + 1)
                }
            }
        }
        walk(json, depth: 0)
        return found
    }

    /// 已选状态只认明示值：布尔或 是/已选/true/1 与 否/未选/false/0；
    /// 其余编码（如未知状态码）记未知，不猜。
    static func selectedValue(_ row: [String: Any]) -> Bool? {
        for key in ["selected", "isSelected", "isSelect", "已选", "选课状态", "xkzt"] {
            guard let raw = row[key] else { continue }
            if let bool = raw as? Bool { return bool }
            let text = TrainingPlanParser.stringValue(raw)
                .trimmingCharacters(in: .whitespaces)
            if ["是", "已选", "true", "1", "Y", "y"].contains(text) { return true }
            if ["否", "未选", "false", "0", "N", "n"].contains(text) { return false }
        }
        return nil
    }

    static func normalize(rows: [[String: Any]]) -> [SelectionCourse] {
        var out: [SelectionCourse] = []
        for row in rows {
            let name = pick(row, ["courseName", "kcmc", "课程名称", "课程名", "name"])
            guard !name.isEmpty else { continue }
            let code = pick(row, ["courseNumber", "kch", "课程号", "courseCode", "code"])
            let creditText = pick(row, ["coursePoint", "credit", "学分", "xf"])
            out.append(SelectionCourse(
                id: "pool-\(code.isEmpty ? name : code)-\(out.count)",
                code: code,
                name: name,
                teacher: pick(row, ["attendClassTeacher", "teacherName",
                                    "jsxm", "教师", "teacher"]),
                credit: Double(creditText).flatMap { $0 > 0 ? $0 : nil },
                timeText: pick(row, ["classTime", "timeText", "sksj",
                                     "上课时间", "time"]),
                room: pick(row, ["classroomName", "roomName", "cdmc",
                                 "上课地点", "room"]),
                type: pick(row, ["coursePropertiesName", "courseType",
                                 "课程性质", "type"]),
                capacity: Int(pick(row, ["maxCount", "capacity", "容量", "totalNum"])),
                remaining: Int(pick(row, ["selectCount", "surplus", "余量", "leftNum"])),
                selected: selectedValue(row)))
            if out.count >= maxRows { break }
        }
        return out
    }

    static func parse(jsonObject json: Any) -> [SelectionCourse] {
        normalize(rows: rowsFromJSON(json))
    }

    /// 服务端渲染表格回退：表头须含课程名称类列，按表头关键词映射字段；
    /// 认不出课程表返回空（上层如实标注未开放，不编造）。
    static func parse(html: String) -> [SelectionCourse] {
        let cleaned = TrainingPlanParser.decodedTextForms(html)
        var out: [SelectionCourse] = []
        for table in matches(#"<table[^>]*>([\s\S]*?)</table>"#, in: cleaned) {
            let headers = matches(#"<th[^>]*>([\s\S]*?)</th>"#, in: table)
                .map { cleanCell($0) }
            guard headers.contains(where: {
                $0.contains("课程名称") || $0.contains("课程名") || $0 == "课程"
            }) else { continue }
            for rowHTML in matches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: table) {
                let cells = matches(#"<td[^>]*>([\s\S]*?)</td>"#, in: rowHTML)
                    .map { cleanCell($0) }
                guard cells.count >= 2 else { continue }
                var fields: [String: String] = [:]
                for (index, cell) in cells.enumerated() where index < headers.count {
                    fields[headers[index]] = cell
                }
                func field(_ keywords: [String]) -> String {
                    for (key, value) in fields
                    where keywords.contains(where: { key.contains($0) }) && !value.isEmpty {
                        return value
                    }
                    return ""
                }
                let name = field(["课程名称", "课程名", "课程"])
                guard !name.isEmpty, name != "课程名称" else { continue }
                let code = field(["课程号", "课程代码", "代码"])
                let selectedText = field(["已选", "选课状态", "状态"])
                let selected: Bool?
                if ["是", "已选"].contains(selectedText) {
                    selected = true
                } else if ["否", "未选"].contains(selectedText) {
                    selected = false
                } else {
                    selected = nil
                }
                out.append(SelectionCourse(
                    id: "pool-\(code.isEmpty ? name : code)-\(out.count)",
                    code: code,
                    name: name,
                    teacher: field(["教师", "任课"]),
                    credit: Double(field(["学分"])).flatMap { $0 > 0 ? $0 : nil },
                    timeText: field(["上课时间", "时间"]),
                    room: field(["上课地点", "地点", "教室"]),
                    type: field(["课程性质", "性质", "类型"]),
                    capacity: Int(field(["容量", "限选人数", "总人数"])),
                    remaining: Int(field(["余量", "剩余"])),
                    selected: selected))
                if out.count >= maxRows { return out }
            }
        }
        return out
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { match in
                guard match.numberOfRanges > 1,
                      let range = Range(match.range(at: 1), in: text) else { return nil }
                return String(text[range])
            }
    }

    private static func cleanCell(_ html: String) -> String {
        let stripped = html.replacingOccurrences(
            of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return stripped.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
}

// MARK: - 选课本地推导（接口不可得时的如实兜底）

/// 接口不可得时基于本地课表/成绩/培养数据展示：
/// - 已选 = 本学期课表课程（同名合并时段），学分只取培养/成绩同名证据；
/// - 可选参考 = 培养计划未修/未通过且不在本学期课表的课程，
///   明示「本地推导，非教务可选池」，不冒充教务可选数据。
enum CourseSelectionLocal {
    struct Derived: Equatable {
        var selected: [SelectionCourse] = []
        var candidates: [SelectionCourse] = []
    }

    private static let weekdayLabels = ["", "周一", "周二", "周三",
                                        "周四", "周五", "周六", "周日"]

    static func derive(courses: [Course], grades: [Grade],
                       planCourses: [PlanCourseInput]) -> Derived {
        let planByName = Dictionary(
            planCourses.map { (StudyTreeBuilder.normalizedName($0.name), $0) },
            uniquingKeysWith: { first, _ in first })
        let gradeCreditByName = Dictionary(
            grades.filter { $0.credit > 0 }.map {
                (StudyTreeBuilder.normalizedName($0.courseName), $0.credit)
            },
            uniquingKeysWith: { first, second in max(first, second) })

        var selected: [SelectionCourse] = []
        var indexByName: [String: Int] = [:]
        var slotsByName: [String: [String]] = [:]
        var roomsByName: [String: [String]] = [:]
        for course in courses {
            let name = StudyTreeBuilder.normalizedName(course.name)
            guard !name.isEmpty else { continue }
            if indexByName[name] == nil {
                indexByName[name] = selected.count
                let plan = planByName[name]
                selected.append(SelectionCourse(
                    id: "local-selected-\(name)",
                    name: name,
                    teacher: course.teacher,
                    credit: plan?.credit ?? gradeCreditByName[name],
                    type: plan?.category ?? "",
                    selected: true,
                    detail: "本学期课表在修"))
            }
            if course.weekday >= 1, course.weekday <= 7, course.startPeriod > 0 {
                let slot = "\(weekdayLabels[course.weekday])"
                    + "第\(course.startPeriod)-\(max(course.endPeriod, course.startPeriod))节"
                    + (course.weeks.isEmpty ? "" : " \(course.weeks)")
                if slotsByName[name]?.contains(slot) != true {
                    slotsByName[name, default: []].append(slot)
                }
            }
            if !course.room.isEmpty,
               roomsByName[name]?.contains(course.room) != true {
                roomsByName[name, default: []].append(course.room)
            }
            if let index = indexByName[name], selected[index].teacher.isEmpty {
                selected[index].teacher = course.teacher
            }
        }
        for index in selected.indices {
            let name = selected[index].name
            selected[index].timeText = (slotsByName[name] ?? []).joined(separator: "；")
            selected[index].room = (roomsByName[name] ?? []).joined(separator: "、")
        }

        let currentNames = Set(selected.map(\.name))
        let passedNames = Set(grades.filter {
            StudyTreeBuilder.passState(score: $0.numericScore,
                                       gradeLevel: $0.gradeLevel) == true
        }.map { StudyTreeBuilder.normalizedName($0.courseName) })
        var candidates: [SelectionCourse] = []
        var seen = Set<String>()
        for plan in planCourses {
            let name = StudyTreeBuilder.normalizedName(plan.name)
            guard !name.isEmpty, !currentNames.contains(name),
                  seen.insert(name).inserted else { continue }
            let planPassed = StudyTreeBuilder.passState(
                score: plan.score, gradeLevel: plan.gradeLevel) == true
            if planPassed || passedNames.contains(name) { continue }
            let failed = StudyTreeBuilder.passState(
                score: plan.score, gradeLevel: plan.gradeLevel) == false
            candidates.append(SelectionCourse(
                id: "local-candidate-\(plan.id)",
                name: name,
                credit: plan.credit,
                type: plan.category ?? "",
                selected: nil,
                detail: failed ? "培养计划未通过（重修参考）" : "培养计划未修"))
        }
        return Derived(selected: selected, candidates: candidates)
    }
}
