import SwiftUI

// MARK: - 选课（只读）
//
// 只读展示可选/已选课程信息：优先教务选课接口课程池（安卓只读口径），
// 接口不可得时基于本地课表/成绩/培养数据推导并如实标注来源。
// 本页不代选、不退选、不提交任何选课操作；真正选课跳教务官方页，
// 由用户本人在官方页面完成（浏览器内需重新登录教务）。

private struct CSBanner: View {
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

private struct CSBadge: View {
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

private extension View {
    func csListStyle() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ZK.background)
    }

    func csCardRow() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
    }
}

struct CourseSelectionView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var isRefreshing = false

    /// 教务官方选课页地址：候选首选地址 + 官方路径；界面不展示具体地址。
    private var officialURL: URL? {
        guard let base = AcademicEndpoint.candidates.first else { return nil }
        return URL(string: base + "/student/courseSelect/courseSelect/index")
    }

    private var local: CourseSelectionLocal.Derived {
        CourseSelectionLocal.derive(
            courses: state.courses, grades: state.grades,
            planCourses: state.trainingPlan?.planCourses ?? [])
    }

    /// 课程池可用时以接口为准：明示已选归已选，其余归可选；
    /// 接口未明示已选状态时，已选段改用本学期课表本地证据并标注。
    private var poolAvailable: Bool {
        state.coursePool?.available == true
            && !(state.coursePool?.courses.isEmpty ?? true)
    }

    private var selectedCourses: [SelectionCourse] {
        if poolAvailable {
            let marked = (state.coursePool?.courses ?? [])
                .filter { $0.selected == true }
            if !marked.isEmpty { return marked }
        }
        return local.selected
    }

    private var selectedIsLocal: Bool {
        if poolAvailable {
            return (state.coursePool?.courses ?? [])
                .allSatisfy { $0.selected != true }
        }
        return true
    }

    private var candidateCourses: [SelectionCourse] {
        if poolAvailable {
            return (state.coursePool?.courses ?? [])
                .filter { $0.selected != true }
        }
        return local.candidates
    }

    private func filtered(_ courses: [SelectionCourse]) -> [SelectionCourse] {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return courses }
        return courses.filter {
            $0.name.contains(keyword) || $0.teacher.contains(keyword)
                || $0.type.contains(keyword) || $0.code.contains(keyword)
        }
    }

    var body: some View {
        List {
            if !state.isLoggedIn {
                Section {
                    CSBanner(icon: "person.crop.circle.badge.exclamationmark",
                             text: "尚未登录，暂无课表与培养数据可展示已选/可选参考。登录同步后自动生成；选课本身请到教务官方页完成。")
                        .csCardRow()
                }
            }

            sourceSection
            officialSection
            courseSection(
                title: selectedIsLocal ? "已选（本学期课表）" : "已选（教务接口）",
                courses: filtered(selectedCourses),
                emptyText: "暂无已选课程数据。课表同步后，这里展示本学期在修课程。")
            courseSection(
                title: poolAvailable ? "可选课程（教务接口，只读）"
                    : "可选参考（本地推导，非教务可选池）",
                courses: filtered(candidateCourses),
                emptyText: poolAvailable
                    ? "教务接口本次未返回可选课程。"
                    : "暂无本地候选：培养方案未修课程同步后，这里按培养计划列出未修/未通过课程供参考。")
            caliberSection
        }
        .csListStyle()
        .navigationTitle("选课（只读）")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query,
                    placement: .navigationBarDrawer(displayMode: .automatic),
                    prompt: "搜索课程、教师或性质")
        .refreshable { await refresh(force: true) }
        .task { await refresh(force: false) }
    }

    private var sourceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(poolAvailable ? "数据来源：教务选课接口（只读）"
                        : "数据来源：本地推导（课表/成绩/培养计划）",
                      systemImage: poolAvailable ? "checkmark.seal.fill"
                        : "info.circle.fill")
                    .font(ZK.fontSubBold)
                    .foregroundStyle(poolAvailable ? ZK.success : ZK.warning)
                    .fixedSize(horizontal: false, vertical: true)
                if let pool = state.coursePool, poolAvailable,
                   let fetchedAt = pool.fetchedAt {
                    Text("更新于 \(ZKFormat.dateTime(fetchedAt)) · 共 \(pool.courses.count) 门")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                }
                if let message = state.coursePoolMessage {
                    Text(message)
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !poolAvailable, state.isLoggedIn {
                    Text("教务选课接口暂未取到可选池，下方已选来自本学期课表、可选参考来自培养计划未修课程，不冒充教务可选数据。")
                        .font(ZK.fontCaption)
                        .foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    Task { await refresh(force: true) }
                } label: {
                    if isRefreshing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在查询教务选课接口…")
                        }
                    } else {
                        Label("重新查询可选课程（只读）", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshing || !state.isLoggedIn)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .zkCard()
            .csCardRow()
        }
    }

    private var officialSection: some View {
        Section {
            Button {
                if let officialURL { openURL(officialURL) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "safari.fill")
                        .foregroundStyle(ZK.primary)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("打开教务官方选课页")
                            .font(ZK.fontBodyBold)
                            .foregroundStyle(ZK.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("在浏览器打开学校教务选课页面，需本人登录后选课；知课不代选、不提交")
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right.square")
                        .foregroundStyle(ZK.textSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(officialURL == nil)
            .accessibilityLabel("打开教务官方选课页，在浏览器本人登录后选课，知课不代选不提交")
        }
    }

    @ViewBuilder
    private func courseSection(title: String, courses: [SelectionCourse],
                               emptyText: String) -> some View {
        Section("\(title) · \(courses.count) 门") {
            if courses.isEmpty {
                CSBanner(icon: "list.bullet",
                         text: query.trimmingCharacters(in: .whitespaces).isEmpty
                            ? emptyText
                            : "没有匹配「\(query)」的课程，可换个关键词。",
                         tint: ZK.textSecondary)
                    .csCardRow()
            } else {
                ForEach(courses) { course in
                    courseRow(course)
                }
            }
        }
    }

    private func courseRow(_ course: SelectionCourse) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(course.name)
                    .font(ZK.fontSubBold)
                    .foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(course.credit.map { "\(creditText($0)) 学分" } ?? "学分未知")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .monospacedDigit()
                    .fixedSize()
            }
            if !course.type.isEmpty || course.selected == true {
                HStack(spacing: 6) {
                    if !course.type.isEmpty {
                        CSBadge(text: course.type)
                    }
                    if course.selected == true {
                        CSBadge(text: "已选", tint: ZK.success)
                    }
                    Spacer(minLength: 0)
                }
            }
            let details = detailLines(course)
            ForEach(Array(details.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(course))
    }

    private func detailLines(_ course: SelectionCourse) -> [String] {
        var lines: [String] = []
        var first: [String] = []
        if !course.code.isEmpty { first.append("课程号 \(course.code)") }
        if !course.teacher.isEmpty { first.append(course.teacher) }
        if !first.isEmpty { lines.append(first.joined(separator: " · ")) }
        var second: [String] = []
        if !course.timeText.isEmpty { second.append(course.timeText) }
        if !course.room.isEmpty { second.append(course.room) }
        if !second.isEmpty { lines.append(second.joined(separator: " · ")) }
        var third: [String] = []
        if let capacity = course.capacity { third.append("容量 \(capacity)") }
        if let remaining = course.remaining { third.append("余量 \(remaining)") }
        if !course.detail.isEmpty { third.append(course.detail) }
        if !third.isEmpty { lines.append(third.joined(separator: " · ")) }
        return lines
    }

    private func accessibilityText(_ course: SelectionCourse) -> String {
        var parts = [course.name]
        if !course.type.isEmpty { parts.append(course.type) }
        parts.append(course.credit.map { "\(creditText($0)) 学分" } ?? "学分未知")
        parts.append(contentsOf: detailLines(course))
        return parts.joined(separator: "，")
    }

    private func creditText(_ credit: Double) -> String {
        credit == credit.rounded()
            ? String(format: "%.0f", credit)
            : String(format: "%.1f", credit)
    }

    private var caliberSection: some View {
        Section("说明") {
            Label {
                Text("本页只读：只查询展示，不代选、不退选、不提交，也不改变你的真实课表。可选课程的容量/余量以教务接口返回为准，未返回的字段记未知；本地推导的可选参考只是培养计划未修课程，不代表本学期一定开课或可选。正式选课请打开上方教务官方页，由本人登录完成。")
                    .font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(ZK.textSecondary)
            }
        }
    }

    private func refresh(force: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        // 培养计划供本地候选推导，与课程池一起按各自节流同步。
        await state.refreshTrainingPlan(force: false)
        await state.refreshCoursePool(force: force)
        isRefreshing = false
    }
}
