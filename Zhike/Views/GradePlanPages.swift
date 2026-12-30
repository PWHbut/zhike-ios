import SwiftUI
import UIKit

// MARK: - 成绩预测沙盘 + 培养修读树（iOS 原生 List 形态）
//
// 数据由 AppState 的成绩/课表本地派生（GradePlanModels 纯计算）；
// planCourses/requirements 为教务修读树解析落地后的注入面，默认空 =
// partial 如实标注，不编造未修计划、分类与毕业要求。
// 只引用 Theme.swift 的 ZK 令牌与 zkCard()，不引用其他页面的 private 组件。

// MARK: - 本文件私有小组件（GP 前缀，避免撞名）

private struct GPBanner: View {
    let icon: String
    let text: String
    var tint: Color = ZK.warning

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

private struct GPKPICard: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    let icon: String
    var tint: Color = ZK.primary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(ZK.fontCaption)
                .foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(ZK.fontCardTitle)
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let subtitle {
                Text(subtitle)
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

private struct GPBadge: View {
    let text: String
    var tint: Color = ZK.primary

    var body: some View {
        Text(text)
            .font(ZK.fontMicroBold)
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}

private enum GPFormat {
    static func number(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", value)
    }

    static func optional(_ value: Double?, digits: Int = 2) -> String {
        value.map { number($0, digits: digits) } ?? "--"
    }

    static func delta(_ value: Double?, digits: Int = 2) -> String {
        guard let value else { return "" }
        let sign = value > 0 ? "+" : ""
        return "\(sign)\(number(value, digits: digits))"
    }
}

private extension View {
    /// 原生 List 统一外观：insetGrouped 分组 + 主题底色透出（同功能页）。
    func gpListStyle() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ZK.background)
    }

    /// 仅独立呈现时设标题；嵌进 GradePlanView 容器时不覆盖容器标题。
    @ViewBuilder
    func gpNavigationTitle(_ title: String, shows: Bool) -> some View {
        if shows {
            navigationTitle(title)
        } else {
            self
        }
    }

    /// 横幅/卡片整行：去掉 List 默认行底与内边距，卡片自带外观。
    func gpCardRow() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
    }
}

// MARK: - 容器（单入口接线：分段切换沙盘 / 修读树）

struct GradePlanView: View {
    var planCourses: [PlanCourseInput] = []
    var requirements: [CategoryRequirement] = []

    @State private var tab = 0 // 0 预测沙盘 / 1 培养修读树

    var body: some View {
        VStack(spacing: 0) {
            Picker("页面", selection: $tab) {
                Text("预测沙盘").tag(0)
                Text("培养修读树").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, ZK.pagePadding)
            .padding(.vertical, 10)
            .background(ZK.background)
            .accessibilityLabel("在预测沙盘与培养修读树之间切换")

            if tab == 0 {
                GradeSandboxView(planCourses: planCourses, showsTitle: false)
            } else {
                StudyTreeView(planCourses: planCourses,
                              requirements: requirements,
                              showsTitle: false)
            }
        }
        .background(ZK.background)
        .navigationTitle("成绩预测与修读树")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 成绩预测沙盘

/// 假设在修/未修/重修课程分数，GPA、加权均分、已获学分实时重算；
/// 目标 GPA 反推假设课所需平均分；情景只存本机。
struct GradeSandboxView: View {
    var planCourses: [PlanCourseInput] = []
    var showsTitle: Bool = true

    @EnvironmentObject var state: AppState
    @State private var courses: [HypotheticalCourse] = []
    @State private var seeded = false
    @State private var userModified = false
    @State private var targetGPA: Double = 3.5
    @State private var scenarios: [SandboxScenario] = []
    @State private var scenarioName: String = ""
    @State private var loadedScenarioID: String?
    @State private var newCourseName: String = ""
    @State private var newCourseCredit: Double = 2
    @State private var notice: String?

    private var store: SandboxScenarioStore { SandboxScenarioStore() }

    /// 计划课程：显式注入优先，否则用 AppState 的教务培养方案快照；
    /// 快照未取到时为空，候选只含在修/未通过并如实标注。
    private var effectivePlanCourses: [PlanCourseInput] {
        planCourses.isEmpty ? (state.trainingPlan?.planCourses ?? []) : planCourses
    }

    private var result: SandboxResult {
        GradeSandboxMath.evaluate(grades: state.grades, courses: courses)
    }

    private var feasibility: TargetFeasibility {
        GradeSandboxMath.requiredForTargetGPA(targetGPA, grades: state.grades,
                                             courses: courses)
    }

    var body: some View {
        List {
            if !state.isLoggedIn {
                Section {
                    GPBanner(icon: "person.crop.circle.badge.exclamationmark",
                             text: "尚未登录，暂无成绩与在修课程可作基线。仍可手动添加未修课程试算；登录同步后自动载入在修与未通过课程。")
                        .gpCardRow()
                }
            }

            resultSection
            targetSection
            coursesSection
            addCourseSection
            scenarioSection
            caliberSection
        }
        .gpListStyle()
        .gpNavigationTitle("成绩预测沙盘", shows: showsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            scenarios = store.load()
            seedIfNeeded()
        }
        .onChange(of: state.grades) { _, _ in seedIfNeeded() }
        .onChange(of: state.courses) { _, _ in seedIfNeeded() }
        .task { await state.refreshTrainingPlan() }
        .onChange(of: state.trainingPlan?.planCourses.count ?? 0) { _, _ in
            // 培养方案到达后，未手动改过假设列表时补入未修计划课程。
            if !userModified { seed(force: false) }
        }
    }

    // MARK: 结果

    private var resultSection: some View {
        Section("预测结果（实时重算）") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: ZK.spacing)],
                      spacing: ZK.spacing) {
                GPKPICard(title: "预测 GPA",
                          value: GPFormat.optional(result.projectedGPA),
                          subtitle: "当前 \(GPFormat.optional(result.baselineGPA))"
                              + (result.gpaDelta.map { " · \(GPFormat.delta($0))" } ?? ""),
                          icon: "chart.bar.fill")
                GPKPICard(title: "预测加权均分",
                          value: GPFormat.optional(result.projectedAverage, digits: 1),
                          subtitle: "当前 \(GPFormat.optional(result.baselineAverage, digits: 1))"
                              + (result.averageDelta.map { " · \(GPFormat.delta($0, digits: 1))" } ?? ""),
                          icon: "function")
                GPKPICard(title: "预计已获学分",
                          value: "\(GPFormat.number(result.projectedEarnedCredit)) 学分",
                          subtitle: "当前已获 \(GPFormat.number(result.baselineEarnedCredit)) 学分",
                          icon: "checkmark.seal.fill", tint: ZK.success)
                GPKPICard(title: "计入 GPA 学分",
                          value: "\(GPFormat.number(result.projectedCredit)) 学分",
                          subtitle: "基线 \(GPFormat.number(result.baselineCredit)) + 假设 \(GPFormat.number(result.hypotheticalCredit))",
                          icon: "sum", tint: ZK.textSecondary)
            }
            .gpCardRow()
            .padding(.vertical, 4)
        }
    }

    // MARK: 目标反推

    private var targetSection: some View {
        Section("目标 GPA 反推") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("目标 GPA")
                        .font(ZK.fontSub)
                        .foregroundStyle(ZK.textPrimary)
                    Spacer(minLength: 8)
                    Text(GPFormat.number(targetGPA, digits: 2))
                        .font(ZK.fontCardTitle)
                        .monospacedDigit()
                        .foregroundStyle(ZK.primary)
                }
                Slider(value: $targetGPA, in: 2.0...4.0, step: 0.05)
                    .tint(ZK.primary)
                    .accessibilityLabel("目标 GPA")
                    .accessibilityValue(GPFormat.number(targetGPA, digits: 2))
                Text(feasibilityText)
                    .font(ZK.fontSub)
                    .foregroundStyle(feasibilityTint)
                    .fixedSize(horizontal: false, vertical: true)
                if let maxGPA = GradeSandboxMath.projectedGPA(
                    grades: state.grades, courses: courses, assumingUniformScore: 100),
                   let passGPA = GradeSandboxMath.projectedGPA(
                    grades: state.grades, courses: courses, assumingUniformScore: 60) {
                    Text("假设课全满分最高 GPA \(GPFormat.number(maxGPA, digits: 2)) · 全 60 分 GPA \(GPFormat.number(passGPA, digits: 2))")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var feasibilityText: String {
        switch feasibility {
        case .noHypotheticalCredit:
            return "还没有计入的假设课程（或学分为 0），加入课程后这里反推所需平均分。"
        case .alreadyMet:
            return "即使假设课程全为 0 分，GPA 也已达到 \(GPFormat.number(targetGPA, digits: 2))。"
        case .achievable(let requiredPoint, let requiredScore):
            return "假设课程平均绩点至少 \(GPFormat.number(requiredPoint, digits: 2))，"
                + "即每门同分时平均至少 \(GPFormat.number(requiredScore, digits: 0)) 分"
                + "（各门可高低搭配，加权绩点达标即可）。"
        case .impossible(_, let maxGPA):
            return "假设课程全满分最高只能到 GPA \(GPFormat.number(maxGPA, digits: 2))，"
                + "达不到 \(GPFormat.number(targetGPA, digits: 2))；可降低目标或增加假设课程学分再试。"
        }
    }

    private var feasibilityTint: Color {
        switch feasibility {
        case .impossible: return ZK.danger
        case .alreadyMet: return ZK.success
        default: return ZK.textPrimary
        }
    }

    // MARK: 假设课程

    private var coursesSection: some View {
        Section {
            if courses.isEmpty {
                GPBanner(icon: "slider.horizontal.3",
                         text: "暂无假设课程。登录同步后自动载入在修与未通过课程，也可在下方手动添加未修课程。",
                         tint: ZK.textSecondary)
                    .gpCardRow()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("全部设为")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                    HStack(spacing: 8) {
                        ForEach([60, 75, 85, 95], id: \.self) { score in
                            Button("\(score) 分") { setAllScores(Double(score)) }
                                .font(ZK.fontCaptionBold)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .buttonStyle(.bordered)
                                .accessibilityLabel("全部假设课程设为 \(score) 分")
                        }
                    }
                }
                ForEach(courses) { course in
                    courseRow(course)
                }
                .onDelete { offsets in
                    courses.remove(atOffsets: offsets)
                    userModified = true
                }
            }
            Button {
                seed(force: true)
            } label: {
                Label("重新载入在修与未通过课程", systemImage: "arrow.clockwise")
            }
            .accessibilityHint("会替换当前假设课程列表，手动添加与已保存情景不受影响")
        } header: {
            Text("假设课程 · \(courses.filter(\.included).count)/\(courses.count) 门计入")
        } footer: {
            Text("拖动分数滑杆实时重算；学分可改，标「估算」的学分是按已修课程平均学分给的初始值，不是教务数据。")
        }
    }

    private func courseRow(_ course: HypotheticalCourse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: includedBinding(course.id)) {
                    HStack(spacing: 8) {
                        Text(course.name)
                            .font(ZK.fontSubBold)
                            .foregroundStyle(ZK.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        GPBadge(text: course.source.label,
                                tint: course.source == .failedRetake ? ZK.danger : ZK.primary)
                    }
                }
                .accessibilityLabel("\(course.name)，\(course.source.label)，是否计入预测")
            }
            HStack(spacing: 12) {
                Text("假设分数")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize()
                Slider(value: scoreBinding(course.id), in: 0...100, step: 1)
                    .tint(course.assumedScore >= 60 ? ZK.primary : ZK.danger)
                    .accessibilityLabel("\(course.name)假设分数")
                    .accessibilityValue("\(Int(course.assumedScore.rounded())) 分")
                Text("\(Int(course.assumedScore.rounded()))")
                    .font(ZK.fontCardTitle)
                    .monospacedDigit()
                    .foregroundStyle(course.assumedScore >= 60 ? ZK.textPrimary : ZK.danger)
                    .frame(minWidth: 36, alignment: .trailing)
            }
            Stepper(value: creditBinding(course.id), in: 0...10, step: 0.5) {
                Text("学分 \(GPFormat.number(course.credit))"
                     + (course.creditIsAssumed ? "（估算，可改）" : ""))
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityLabel("\(course.name)学分")
            .accessibilityValue("\(GPFormat.number(course.credit)) 学分")
        }
        .padding(.vertical, 4)
        .opacity(course.included ? 1 : 0.45)
    }

    private var addCourseSection: some View {
        Section("添加未修课程") {
            TextField("课程名称", text: $newCourseName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
            Stepper(value: $newCourseCredit, in: 0.5...10, step: 0.5) {
                Text("学分 \(GPFormat.number(newCourseCredit))")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textPrimary)
            }
            Button {
                addManualCourse()
            } label: {
                Label("加入沙盘", systemImage: "plus.circle.fill")
            }
            .disabled(newCourseName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: 情景保存

    private var scenarioSection: some View {
        Section {
            TextField("情景名称（如：冲 3.5）", text: $scenarioName)
                .textInputAutocapitalization(.never)
            Button {
                saveScenario()
            } label: {
                Label(loadedScenarioID == nil ? "保存情景到本机" : "更新已载入情景",
                      systemImage: "square.and.arrow.down")
            }
            .disabled(courses.isEmpty)
            if let notice {
                Text(notice)
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.success)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(scenarios) { scenario in
                Button {
                    loadScenario(scenario)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scenario.name)
                                .font(ZK.fontSubBold)
                                .foregroundStyle(ZK.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            Text("\(scenario.courses.count) 门假设课"
                                 + (scenario.targetGPA.map {
                                     " · 目标 GPA \(GPFormat.number($0, digits: 2))"
                                 } ?? "")
                                 + " · \(ZKFormat.dateTime(scenario.updatedAt))")
                                .font(ZK.fontCaption)
                                .foregroundStyle(ZK.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        if scenario.id == loadedScenarioID {
                            GPBadge(text: "已载入", tint: ZK.success)
                        }
                        Image(systemName: "chevron.right")
                            .font(ZK.fontCaptionBold)
                            .foregroundStyle(ZK.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("载入情景 \(scenario.name)")
            }
            .onDelete { offsets in
                // 先收集 id 再删，避免边删边移位删错情景。
                let ids = offsets.map { scenarios[$0].id }
                for id in ids {
                    scenarios = store.delete(id: id)
                }
                if let loadedScenarioID, ids.contains(loadedScenarioID) {
                    self.loadedScenarioID = nil
                }
            }
        } header: {
            Text("保存的情景（只存本机）")
        } footer: {
            Text("点按情景载入，左滑删除；最多保留 \(SandboxScenarioStore.maxCount) 个。情景不上传、不改变真实成绩。")
        }
    }

    private var caliberSection: some View {
        Section("计算口径") {
            Label {
                Text("绩点换算与成绩页 GPA 同一口径（90+ 为 4.0 的段位制）；等级制成绩不计入 GPA 与均分，其通过学分计入已获。未通过课程按重修假设时，预测会先剔除旧成绩再计入假设分，同一门课不算两次。现有数据无课程属性，无法像教务口径那样排除公选，基线与成绩页保持一致。")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "info.circle")
                    .foregroundStyle(ZK.textSecondary)
            }
        }
    }

    // MARK: 绑定与动作

    private func includedBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { courses.first(where: { $0.id == id })?.included ?? false },
                set: { value in updateCourse(id) { $0.included = value } })
    }

    private func scoreBinding(_ id: String) -> Binding<Double> {
        Binding(get: { courses.first(where: { $0.id == id })?.assumedScore ?? 0 },
                set: { value in updateCourse(id) { $0.assumedScore = value } })
    }

    private func creditBinding(_ id: String) -> Binding<Double> {
        Binding(get: { courses.first(where: { $0.id == id })?.credit ?? 0 },
                set: { value in
                    updateCourse(id) {
                        $0.credit = value
                        $0.creditIsAssumed = false
                    }
                })
    }

    private func updateCourse(_ id: String, _ mutate: (inout HypotheticalCourse) -> Void) {
        guard let index = courses.firstIndex(where: { $0.id == id }) else { return }
        mutate(&courses[index])
        userModified = true
    }

    private func seedIfNeeded() {
        guard !seeded || (courses.isEmpty && !userModified) else { return }
        seed(force: false)
    }

    private func seed(force: Bool) {
        let candidates = GradeSandboxMath.candidates(
            grades: state.grades, courses: state.courses,
            planCourses: effectivePlanCourses)
        if force || !candidates.isEmpty || courses.isEmpty {
            courses = candidates
        }
        seeded = true
        if force {
            userModified = false
            loadedScenarioID = nil
            notice = candidates.isEmpty
                ? "暂无在修或未通过课程可载入"
                : "已重新载入 \(candidates.count) 门假设课程"
        }
    }

    private func setAllScores(_ score: Double) {
        for index in courses.indices where courses[index].included {
            courses[index].assumedScore = score
        }
        userModified = true
    }

    private func addManualCourse() {
        let name = newCourseName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        courses.append(HypotheticalCourse(name: name, credit: newCourseCredit,
                                          assumedScore: 80, source: .manual))
        newCourseName = ""
        userModified = true
        notice = "已加入未修课程「\(name)」"
    }

    private func saveScenario() {
        let trimmed = scenarioName.trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "情景 \(ZKFormat.dateTime(Date()))" : trimmed
        let now = Date()
        let existing = scenarios.first(where: { $0.id == loadedScenarioID })
        let scenario = SandboxScenario(
            id: existing?.id ?? UUID().uuidString,
            name: name,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now,
            targetGPA: targetGPA,
            courses: courses)
        scenarios = store.upsert(scenario)
        loadedScenarioID = scenario.id
        scenarioName = name
        notice = "已保存情景「\(name)」到本机"
        if state.hapticsEnabled {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func loadScenario(_ scenario: SandboxScenario) {
        courses = scenario.courses
        if let target = scenario.targetGPA { targetGPA = target }
        scenarioName = scenario.name
        loadedScenarioID = scenario.id
        userModified = true
        notice = "已载入情景「\(scenario.name)」，基线仍按当前真实成绩计算"
    }
}

// MARK: - 培养修读树

/// 分类树：每类要求/已获/在修/缺口 + 课程节点状态。
/// 无培养方案注入时分类为「未标注」、要求与缺口未知，partial 逐条说明。
struct StudyTreeView: View {
    var planCourses: [PlanCourseInput] = []
    var requirements: [CategoryRequirement] = []
    var showsTitle: Bool = true

    @EnvironmentObject var state: AppState
    @State private var filter: StudyNodeState?
    @State private var expandedCategories: Set<String> = []
    @State private var seenCategories: Set<String> = []

    /// 计划课程/要求：显式注入优先，否则用 AppState 的教务培养方案
    /// 快照；快照未取到时为空，修读树走本地派生并 partial 标注。
    private var effectivePlanCourses: [PlanCourseInput] {
        planCourses.isEmpty ? (state.trainingPlan?.planCourses ?? []) : planCourses
    }

    private var effectiveRequirements: [CategoryRequirement] {
        requirements.isEmpty ? (state.trainingPlan?.requirements ?? []) : requirements
    }

    private var tree: StudyTree {
        StudyTreeBuilder.build(grades: state.grades, courses: state.courses,
                               planCourses: effectivePlanCourses,
                               requirements: effectiveRequirements)
    }

    var body: some View {
        List {
            if !state.isLoggedIn {
                Section {
                    GPBanner(icon: "person.crop.circle.badge.exclamationmark",
                             text: "尚未登录，暂无成绩与课表数据可派生修读树。登录同步后自动生成。")
                        .gpCardRow()
                }
            }

            sourceSection
            summarySection(tree)
            if tree.partial {
                partialSection(tree)
            }
            filterSection
            if tree.categories.isEmpty {
                Section {
                    GPBanner(icon: "list.bullet.indent",
                             text: "暂无课程节点。成绩或课表同步后，这里按分类展示已通过、在修、未通过与未修课程。",
                             tint: ZK.textSecondary)
                        .gpCardRow()
                }
            } else {
                ForEach(tree.categories) { category in
                    categorySection(category)
                }
            }
        }
        .gpListStyle()
        .gpNavigationTitle("培养修读树", shows: showsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { seedExpansion(tree) }
        .onChange(of: tree.categories.map(\.name)) { _, _ in seedExpansion(tree) }
        .task { await state.refreshTrainingPlan() }
        .refreshable { await state.refreshTrainingPlan(force: true) }
    }

    /// 数据来源如实标注：教务培养方案快照（含更新时间）或本地派生；
    /// 同步失败原因一并展示，不把本地派生伪装成培养方案全集。
    private var sourceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let plan = state.trainingPlan, !plan.planCourses.isEmpty {
                    Label("数据来源：\(plan.source.isEmpty ? "教务培养方案" : plan.source)",
                          systemImage: "checkmark.seal.fill")
                        .font(ZK.fontSubBold)
                        .foregroundStyle(ZK.success)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("计划课程 \(plan.planCourses.count) 门"
                         + (plan.fetchedAt.map {
                             " · 更新于 \(ZKFormat.dateTime($0))"
                         } ?? ""))
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                } else {
                    Label("数据来源：本地派生（成绩 + 本学期课表）",
                          systemImage: "info.circle.fill")
                        .font(ZK.fontSubBold)
                        .foregroundStyle(ZK.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("尚未取到教务培养方案修读树，未修计划与分类要求未知，下拉可重新同步。")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message = state.trainingPlanMessage {
                    Text(message)
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .zkCard()
            .gpCardRow()
        }
    }

    private func summarySection(_ tree: StudyTree) -> some View {
        Section("修读总览") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: ZK.spacing)],
                      spacing: ZK.spacing) {
                GPKPICard(title: "已获学分",
                          value: "\(GPFormat.number(tree.earnedCredit)) 学分",
                          subtitle: "已通过 \(tree.passedCount) 门",
                          icon: "checkmark.seal.fill", tint: ZK.success)
                GPKPICard(title: "要求总学分",
                          value: tree.requiredCredit.map {
                              "\(GPFormat.number($0)) 学分"
                          } ?? "未知",
                          subtitle: tree.requiredCredit == nil
                              ? "缺培养方案要求数据" : nil,
                          icon: "target")
                GPKPICard(title: "毕业缺口",
                          value: tree.gapCredit.map {
                              "\(GPFormat.number($0)) 学分"
                          } ?? "未知",
                          subtitle: tree.gapCredit == nil
                              ? "要求未知，缺口不编造" : "要求减已获",
                          icon: "flag.fill",
                          tint: (tree.gapCredit ?? 0) > 0 ? ZK.warning : ZK.success)
                GPKPICard(title: "在修 / 未通过",
                          value: "\(tree.currentCount) 门 / \(tree.failedCount) 门",
                          subtitle: effectivePlanCourses.isEmpty
                              ? "未修计划未知（未取到培养方案）"
                              : "未修 \(tree.futureCount) 门",
                          icon: "book.fill",
                          tint: tree.failedCount > 0 ? ZK.danger : ZK.primary)
            }
            .gpCardRow()
            .padding(.vertical, 4)
        }
    }

    private func partialSection(_ tree: StudyTree) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("数据不完整（partial）", systemImage: "exclamationmark.triangle.fill")
                    .font(ZK.fontSubBold)
                    .foregroundStyle(ZK.warning)
                ForEach(tree.partialReasons, id: \.self) { reason in
                    Text("· \(reason)")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("毕业学分结论请以教务培养方案核对为准。")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .zkCard()
            .gpCardRow()
        }
    }

    private var filterSection: some View {
        Section {
            Picker("状态筛选", selection: $filter) {
                Text("全部").tag(StudyNodeState?.none)
                Text("在修").tag(StudyNodeState?.some(.current))
                Text("未通过").tag(StudyNodeState?.some(.failed))
                Text("未修").tag(StudyNodeState?.some(.future))
                Text("已通过").tag(StudyNodeState?.some(.passed))
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("按课程状态筛选修读树")
        }
    }

    @ViewBuilder
    private func categorySection(_ category: StudyTreeCategory) -> some View {
        let nodes = category.nodes.filter { filter == nil || $0.state == filter }
        if filter == nil || !nodes.isEmpty {
            Section {
                DisclosureGroup(isExpanded: expansionBinding(category.name)) {
                    if nodes.isEmpty {
                        Text("该分类暂无课程节点")
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                    } else {
                        ForEach(nodes) { node in
                            nodeRow(node)
                        }
                    }
                } label: {
                    categoryHeader(category)
                }
            }
        }
    }

    private func categoryHeader(_ category: StudyTreeCategory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(category.name)
                    .font(ZK.fontCardTitle)
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                if category.isPublicElective {
                    GPBadge(text: "公选不计 GPA", tint: ZK.textSecondary)
                }
                Spacer(minLength: 0)
            }
            Text(categoryStatsText(category))
                .font(ZK.fontCaption)
                .foregroundStyle(ZK.textSecondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            if let ratio = category.completionRatio {
                ProgressView(value: ratio)
                    .tint(ZK.primary)
                    .accessibilityLabel("\(category.name)已获学分占要求 \(Int((ratio * 100).rounded()))%")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(category.name)，\(categoryStatsText(category))")
    }

    private func categoryStatsText(_ category: StudyTreeCategory) -> String {
        let required = category.requiredCredit.map { GPFormat.number($0) } ?? "未知"
        let gap = category.gapCredit.map { GPFormat.number($0) } ?? "未知"
        var current = "在修 \(category.currentCount) 门"
        if category.currentCount > 0 {
            current += category.currentCreditIncomplete
                ? "（学分未知）"
                : " · \(GPFormat.number(category.currentCredit)) 学分"
        }
        var text = "要求 \(required) · 已获 \(GPFormat.number(category.earnedCredit))"
            + " · \(current) · 缺口 \(gap)"
        if category.futureCount > 0 {
            text += " · 未修 \(category.futureCount) 门"
        }
        if category.failedCount > 0 {
            text += " · 未通过 \(category.failedCount) 门"
        }
        return text
    }

    private func nodeRow(_ node: StudyTreeNode) -> some View {
        HStack(spacing: 10) {
            Image(systemName: stateIcon(node.state))
                .foregroundStyle(stateTint(node.state))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                if !node.detail.isEmpty {
                    Text(node.detail)
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(node.state.label)
                    .font(ZK.fontCaptionBold)
                    .foregroundStyle(stateTint(node.state))
                Text(node.credit.map { "\(GPFormat.number($0)) 学分" } ?? "学分未知")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .monospacedDigit()
            }
            .fixedSize()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(node.name)，\(node.state.label)，"
                            + (node.credit.map { "\(GPFormat.number($0)) 学分" } ?? "学分未知")
                            + (node.detail.isEmpty ? "" : "，\(node.detail)"))
    }

    private func stateIcon(_ state: StudyNodeState) -> String {
        switch state {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .current: return "book.fill"
        case .future: return "calendar.badge.clock"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    private func stateTint(_ state: StudyNodeState) -> Color {
        switch state {
        case .passed: return ZK.success
        case .failed: return ZK.danger
        case .current: return ZK.primary
        case .future: return ZK.textSecondary
        case .unknown: return ZK.warning
        }
    }

    private func expansionBinding(_ categoryName: String) -> Binding<Bool> {
        Binding(get: { expandedCategories.contains(categoryName) },
                set: { expanded in
                    if expanded {
                        expandedCategories.insert(categoryName)
                    } else {
                        expandedCategories.remove(categoryName)
                    }
                })
    }

    private func seedExpansion(_ tree: StudyTree) {
        // 新出现的分类默认展开；已见分类尊重用户折叠，不反复撑开。
        let names = Set(tree.categories.map(\.name))
        expandedCategories.formUnion(names.subtracting(seenCategories))
        seenCategories.formUnion(names)
    }
}
