import SwiftUI
import UIKit
import UserNotifications

/// iPad 大屏内容限宽居中，防卡片被拉得过宽、留白失衡；compact 不受影响。
private struct ContentWidthLimit: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: sizeClass == .regular ? 1100 : .infinity)
            .frame(maxWidth: .infinity)
    }
}
private extension View {
    func contentWidthLimit() -> some View { modifier(ContentWidthLimit()) }
}

private let courseColors: [Color] = [.blue, .teal, .orange, .purple, .pink, .green, .indigo, .red]

struct CourseRow: View {
    let course: Course
    /// 本周不上的课弱化显示（课表「突出本周」开启时），并标注「本周不上」。
    var dimmed: Bool = false
    /// colorIndex 可能为负数（服务端/旧数据），直接取模会得到负下标崩溃，做安全取模。
    private var color: Color {
        courseColors[course.safeColorIndex(paletteCount: courseColors.count)]
    }
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(course.name).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("第\(course.startPeriod)-\(course.endPeriod)节 · \(course.room) · \(course.teacher)")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(course.weeks).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if dimmed {
                    Text("本周不上").font(.caption.bold()).foregroundStyle(.orange)
                }
            }
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button {
                UIPasteboard.general.string =
                    "\(course.name) 第\(course.startPeriod)-\(course.endPeriod)节 \(course.room) \(course.teacher)"
            } label: {
                Label("复制课程信息", systemImage: "doc.on.doc")
            }
            Button {
                UIPasteboard.general.string = course.room
            } label: {
                Label("复制教室", systemImage: "mappin.and.ellipse")
            }
        }
    }
}

/// 未登录引导（S2+S6）：未登录时各数据页只显示此卡 + 登录按钮，
/// 不渲染本地缓存的课表/成绩/考试/空闲教室。
struct LoginGuideView: View {
    @EnvironmentObject var state: AppState
    let onLogin: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "graduationcap.circle")
                .font(.largeTitle).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("尚未登录教务").font(.headline)
            Text("登录后查看课表、成绩、考试与空闲教室。未登录时不显示本地缓存数据。")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("登录教务", action: onLogin)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if state.hasSavedCredentials && state.biometricLogin && BiometricAuth.canUnlock {
                Text("已保留登录凭据，可用\(BiometricAuth.kindName)或设备密码解锁登录")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentWidthLimit()
    }
}

struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// regular（iPad）按可用宽度自适应多列；compact 保持单列。
    /// 列数随横竖屏/分屏宽度变化，不写死。
    private var cardColumns: [GridItem] {
        horizontalSizeClass == .regular
            ? [GridItem(.adaptive(minimum: 300), spacing: 12)]
            : [GridItem(.flexible())]
    }
    /// 只显示还没考的考试，并按时间从近到远排序（已考完的不再占位）。
    private var upcomingExams: [Exam] {
        state.exams.filter { $0.date >= Date() }.sorted { $0.date < $1.date }
    }
    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            overviewBody
        }
    }

    private var overviewBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("今日课程").font(.headline)
                if state.todayCourses.isEmpty {
                    Text("今天没有课").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: cardColumns,
                              spacing: horizontalSizeClass == .regular ? 12 : 16) {
                        ForEach(state.todayCourses) { (course: Course) in CourseRow(course: course) }
                    }
                }
                Text("近期考试").font(.headline)
                if upcomingExams.isEmpty {
                    Text("暂无近期考试").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: cardColumns,
                              spacing: horizontalSizeClass == .regular ? 12 : 16) {
                    ForEach(upcomingExams) { (exam: Exam) in ExamCard(exam: exam) }
                }
            }
            .padding()
            .contentWidthLimit()
        }
        .refreshable { await state.refresh() }
    }
}

struct ExamCard: View {
    let exam: Exam
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(exam.courseName).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(exam.date.formatted(date: .abbreviated, time: .shortened)) · \(exam.room)")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text("\(max(0, Calendar.current.dateComponents([.day], from: Date(), to: exam.date).day ?? 0)) 天")
                .font(.headline).foregroundStyle(.orange)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct ScheduleView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// 默认选中今天（1=周一 ... 7=周日），而不是写死周一。
    @State private var weekday: Int = CourseSchedule.appWeekday(for: Date())
    /// 突出本周（默认开）：本周不上的课弱化并标注，不隐藏，避免误以为没课。
    @State private var highlightCurrentWeek = true
    private let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    private var currentWeek: Int { CourseSchedule.currentWeek() }
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            schedulePage
        }
    }

    private var schedulePage: some View {
        VStack(spacing: 0) {
            if state.classReminder && notificationStatus == .denied {
                HStack(spacing: 8) {
                    Label("通知权限未开启，上课提醒不会送达", systemImage: "bell.slash")
                        .font(.subheadline)
                    Spacer()
                    Button("去开启") { NotificationManager.openSystemSettings() }
                        .font(.subheadline.bold())
                }
                .padding(.horizontal).padding(.vertical, 10)
                .background(Color.orange.opacity(0.15))
            }
            // 当前教学周 + 突出本周开关（默认开，弱化非本周课）。
            HStack(spacing: 12) {
                Label(currentWeek > 0 ? "当前第 \(currentWeek) 周" : "当前教学周未知",
                      systemImage: "calendar")
                    .font(.subheadline.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("突出本周", isOn: $highlightCurrentWeek)
                    .font(.subheadline)
                    .fixedSize()
                    .disabled(currentWeek == 0)
            }
            .padding(.horizontal).padding(.vertical, 8)
            scheduleBody
        }
        .task { notificationStatus = await state.reconcileNotificationPermission() }
        // 回前台复核权限（G9）：系统设置里关掉通知后横幅与开关立即对齐。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { notificationStatus = await state.reconcileNotificationPermission() }
            }
        }
    }

    @ViewBuilder
    private var scheduleBody: some View {
        if horizontalSizeClass == .regular {
            // iPad：周一至周日整周网格一屏看全，不再逐日切换。
            WeekGridView(courses: state.courses, names: names,
                         currentWeek: currentWeek, highlightCurrentWeek: highlightCurrentWeek)
                .refreshable { await state.refresh() }
        } else {
            compactBody
        }
    }

    private var compactBody: some View {
        VStack(spacing: 12) {
            Picker("星期", selection: $weekday) {
                ForEach(1...7, id: \.self) { Text(names[$0 - 1]).tag($0) }
            }
            .pickerStyle(.segmented).padding(.horizontal)
            ScrollView {
                VStack(spacing: 12) {
                    let list = state.courses.filter { $0.weekday == weekday }
                        .sorted { $0.startPeriod < $1.startPeriod }
                    if list.isEmpty { Text("这一天没有课").foregroundStyle(.secondary).padding(.top, 40) }
                    ForEach(list) { (course: Course) in
                        CourseRow(course: course,
                                  dimmed: highlightCurrentWeek
                                      && !CourseSchedule.isInWeek(course, week: currentWeek))
                    }
                }
                .padding()
            }
            .refreshable { await state.refresh() }
        }
        .padding(.top, 12)
    }
}

/// iPad 整周课表：左侧节次栏（节号 + 开始时间），右侧周一至周日 7 列，
/// 课程块按起止节跨行合并。列宽按详情区实际宽度计算（侧边栏开合、横竖屏、
/// 分屏拖拽都会重算）；宽度不足时列宽保底并可横向滚动，不挤压到不可读。
struct WeekGridView: View {
    let courses: [Course]
    let names: [String]
    var currentWeek: Int = 0
    var highlightCurrentWeek: Bool = true

    // 尺寸随 Dynamic Type 缩放（ScaledMetric），大字号下行高/列宽跟着长，
    // 课程块文字不被写死行高裁掉；宽度不足时横向滚动兜底（见 body）。
    @ScaledMetric(relativeTo: .caption) private var railWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight: CGFloat = 38
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 66
    private let spacing: CGFloat = 6
    @ScaledMetric(relativeTo: .caption) private var minColumnWidth: CGFloat = 112
    @ScaledMetric(relativeTo: .caption) private var maxColumnWidth: CGFloat = 180

    private var todayWeekday: Int { CourseSchedule.appWeekday(for: Date()) }

    /// 至少展示到第 8 节；有晚课则延伸到最晚一节（异常节次钳制，避免网格失控）。
    private var maxPeriod: Int {
        min(16, max(8, courses.map(\.endPeriod).max() ?? 8))
    }

    var body: some View {
        GeometryReader { geo in
            let available = geo.size.width - 32  // 左右各 16 padding
            let fitted = (available - railWidth - spacing * 7) / 7
            let columnWidth = min(maxColumnWidth, max(minColumnWidth, fitted))  // 大屏限宽，防列被拉伸
            let gridWidth = railWidth + spacing * 7 + columnWidth * 7
            let gridHeight = headerHeight + spacing
                + CGFloat(maxPeriod) * rowHeight + CGFloat(maxPeriod - 1) * spacing
            ScrollView([.vertical, .horizontal]) {
                ZStack(alignment: .topLeading) {
                    header(columnWidth: columnWidth)
                    periodRail()
                    backgroundCells(columnWidth: columnWidth)
                    courseBlocks(columnWidth: columnWidth)
                }
                .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
                .padding(16)
                .frame(minWidth: geo.size.width)  // 窄于屏幕时居中，不贴左留大片空白
            }
        }
    }

    private func x(forWeekday weekday: Int, columnWidth: CGFloat) -> CGFloat {
        railWidth + spacing + CGFloat(weekday - 1) * (columnWidth + spacing)
    }

    private func y(forPeriod period: Int) -> CGFloat {
        headerHeight + spacing + CGFloat(period - 1) * (rowHeight + spacing)
    }

    @ViewBuilder
    private func header(columnWidth: CGFloat) -> some View {
        ForEach(1...7, id: \.self) { weekday in
            Text(names[weekday - 1])
                .font(.subheadline.bold())
                .foregroundStyle(weekday == todayWeekday ? Color.white : Color.primary)
                .frame(width: columnWidth, height: headerHeight)
                .background(
                    weekday == todayWeekday ? Color.accentColor : Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 10))
                .offset(x: x(forWeekday: weekday, columnWidth: columnWidth), y: 0)
                .accessibilityLabel(weekday == todayWeekday ? "\(names[weekday - 1])，今天" : names[weekday - 1])
        }
    }

    @ViewBuilder
    private func periodRail() -> some View {
        ForEach(1...maxPeriod, id: \.self) { period in
            VStack(spacing: 2) {
                Text("\(period)").font(.subheadline.bold()).monospacedDigit()
                if let start = CourseSchedule.periodStart(period: period) {
                    Text(String(format: "%d:%02d", start.hour, start.minute))
                        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .frame(width: railWidth, height: rowHeight)
            .offset(x: 0, y: y(forPeriod: period))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func backgroundCells(columnWidth: CGFloat) -> some View {
        ForEach(1...maxPeriod, id: \.self) { period in
            ForEach(1...7, id: \.self) { weekday in
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.tertiarySystemFill).opacity(0.5))
                    .frame(width: columnWidth, height: rowHeight)
                    .offset(x: x(forWeekday: weekday, columnWidth: columnWidth),
                            y: y(forPeriod: period))
            }
        }
    }

    @ViewBuilder
    private func courseBlocks(columnWidth: CGFloat) -> some View {
        ForEach(courses) { (course: Course) in
            if (1...7).contains(course.weekday) {
                let start = min(max(1, course.startPeriod), maxPeriod)
                let end = min(max(start, course.endPeriod), maxPeriod)
                let span = end - start + 1
                // 同日同节多门课（冲突/单双周并存）逐门错开，避免完全遮挡。
                let lane = courses.filter {
                    $0.weekday == course.weekday && $0.startPeriod == course.startPeriod
                        && $0.id < course.id
                }.count
                CourseGridCard(course: course,
                               dimmed: highlightCurrentWeek
                                   && !CourseSchedule.isInWeek(course, week: currentWeek))
                    .frame(width: columnWidth - CGFloat(min(lane, 3)) * 6,
                           height: CGFloat(span) * rowHeight + CGFloat(span - 1) * spacing)
                    .offset(x: x(forWeekday: course.weekday, columnWidth: columnWidth)
                                + CGFloat(min(lane, 3)) * 6,
                            y: y(forPeriod: start))
            }
        }
    }
}

/// 整周网格里的课程块：课名、教室、教师、节次，颜色与列表一致（同课同色）。
struct CourseGridCard: View {
    let course: Course
    /// 本周不上的课弱化显示（与 compact 列表同一口径）。
    var dimmed: Bool = false
    private var color: Color {
        courseColors[course.safeColorIndex(paletteCount: courseColors.count)]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 宁小勿切：课名/教室/教师允许换行 + 缩小字号，不单行截断；
            // 行高已随字阶缩放（WeekGridView 的 ScaledMetric）。
            Text(course.name).font(.caption.bold())
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            Text(course.room).font(.caption2).foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(course.teacher) · 第\(course.startPeriod)-\(course.endPeriod)节")
                .font(.caption2).foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            if dimmed {
                Text("本周不上").font(.caption2.bold()).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .opacity(dimmed ? 0.45 : 1)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
        }
        .clipped()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(course.name)，第\(course.startPeriod)到\(course.endPeriod)节，\(course.room)，\(course.teacher)\(dimmed ? "，本周不上" : "")")
        .contextMenu {
            Button {
                UIPasteboard.general.string =
                    "\(course.name) 第\(course.startPeriod)-\(course.endPeriod)节 \(course.room) \(course.teacher)"
            } label: {
                Label("复制课程信息", systemImage: "doc.on.doc")
            }
            Button {
                UIPasteboard.general.string = course.room
            } label: {
                Label("复制教室", systemImage: "mappin.and.ellipse")
            }
        }
    }
}

struct FreeRoomsView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var building = "全部"

    private var buildings: [String] {
        ["全部"] + Array(Set(state.freeRooms.map(\.building))).sorted()
    }

    /// 数据刷新后原选楼栋可能已不存在，此时回退到「全部」，避免筛选失效/空白。
    private var effectiveBuilding: String {
        buildings.contains(building) ? building : "全部"
    }

    private var filteredRooms: [FreeRoom] {
        state.freeRooms.filter { effectiveBuilding == "全部" || $0.building == effectiveBuilding }
    }

    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            freeRoomsBody
        }
    }

    private var freeRoomsBody: some View {
        VStack(spacing: 12) {
            HStack {
                Text("教学楼").font(.headline)
                Spacer()
                // 楼栋数量多时 segmented 会溢出挤压，改用 menu 选择。
                Picker("教学楼", selection: Binding(
                    get: { effectiveBuilding },
                    set: { building = $0 }
                )) {
                    ForEach(buildings, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            }
            .padding(.horizontal)
            if filteredRooms.isEmpty {
                // 空态也包进可滚动容器并支持下拉刷新（G12），与有数据时一致；
                // scrollBounceBehavior 保证内容不满一屏时也能下拉。
                ScrollView {
                    VStack(spacing: 12) {
                        Text(state.freeRooms.isEmpty ? "暂无空闲教室数据" : "该教学楼暂无空闲教室")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Text("下拉刷新重试")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal).padding(.top, 80)
                }
                .scrollBounceBehavior(.always)
                .refreshable { await state.refresh() }
            } else if horizontalSizeClass == .regular {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)],
                              spacing: 12) {
                        ForEach(filteredRooms) { (room: FreeRoom) in RoomCard(room: room) }
                    }
                    .padding()
                }
                .refreshable { await state.refresh() }
            } else {
                List(filteredRooms) { (room: FreeRoom) in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(room.building) \(room.room)").font(.headline)
                            Text("空闲：\(room.displayFreePeriods)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(room.capacity) 座").foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
                .refreshable { await state.refresh() }
            }
        }
        .padding(.top, 12)
        .onChange(of: state.freeRooms) { _, rooms in
            if building != "全部" && !rooms.contains(where: { $0.building == building }) {
                building = "全部"
            }
        }
    }
}

struct RoomCard: View {
    let room: FreeRoom
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(room.building) \(room.room)").font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("空闲：\(room.displayFreePeriods)").font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text("\(room.capacity) 座").foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct GradesView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var cardColumns: [GridItem] {
        horizontalSizeClass == .regular
            ? [GridItem(.adaptive(minimum: 300), spacing: 12)]
            : [GridItem(.flexible())]
    }
    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            gradesBody
        }
    }

    private var gradesBody: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    // 无数字分成绩（全是等级制/无成绩）时显示 --，避免 0.0 误读；
                    // 等级制成绩不计入加权平均（GradeMath 已排除）。
                    StatCard(title: "加权平均分",
                             value: state.grades.contains { $0.numericScore != nil }
                                 ? String(format: "%.1f", state.gpa) : "--")
                    StatCard(title: "已修学分",
                             value: state.grades.isEmpty ? "--"
                                 : String(format: "%.1f", state.grades.reduce(0) { $0 + $1.credit }))
                    StatCard(title: "课程数", value: "\(state.grades.count)")
                }
                if state.grades.isEmpty {
                    Text("暂无成绩数据").foregroundStyle(.secondary).padding(.top, 24)
                }
                LazyVGrid(columns: cardColumns,
                              spacing: horizontalSizeClass == .regular ? 12 : 16) {
                    ForEach(state.grades) { (grade: Grade) in GradeCard(grade: grade) }
                }
            }
            .padding()
            .contentWidthLimit()
        }
        .refreshable { await state.refresh() }
    }
}

struct GradeCard: View {
    let grade: Grade
    private var isFailing: Bool {
        if let score = grade.numericScore { return score < 60 }
        return grade.gradeLevel?.contains("不及格") == true
            || grade.gradeLevel?.contains("不通过") == true
    }
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(grade.courseName).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(grade.term) · \(String(format: "%.1f", grade.credit)) 学分")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            // 等级制显示等级名/--，不显示占位 0 分；不及格才标红。
            Text(grade.displayScore)
                .font(.title3.bold())
                .foregroundStyle(isFailing ? Color.red : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct StatCard: View {
    let title: String; let value: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.title2.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct MoreView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var endpointText: String = AcademicEndpoint.customBase ?? ""
    @State private var endpointMessage: String?

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case let (version?, build?) where !version.isEmpty && !build.isEmpty:
            return "iOS \(version)（\(build)）"
        case let (version?, _) where !version.isEmpty:
            return "iOS \(version)"
        default:
            return "--"
        }
    }

    var body: some View {
        Form {
            Section("账号") {
                if state.isLoggedIn {
                    LabeledContent("学号", value: state.username)
                    Button("退出登录", role: .destructive) { state.logout() }
                } else {
                    Button("登录教务") { showLogin = true }
                    if state.hasSavedCredentials {
                        // 退出只清登录态、凭据保留（G4），如实告知可解锁登录。
                        Text("已保留登录凭据，可在登录页用\(BiometricAuth.kindName)或设备密码解锁登录")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section {
                // 开关状态以服务层结果为准：申请权限被拒时 setClassReminder 不会置为开启，
                // 开关如实保持关闭，不做假开启。
                Toggle("上课提醒", isOn: Binding(
                    get: { state.classReminder },
                    set: { on in Task { await state.setClassReminder(on) } }
                ))
                Toggle("锁屏/灵动岛上课进度", isOn: $state.liveActivity)
                LabeledContent("实时活动", value: LiveActivityManager.isEnabledBySystem ? "系统已开启" : "系统已关闭")
                if !LiveActivityManager.isEnabledBySystem {
                    Button("去系统设置开启实时活动") { NotificationManager.openSystemSettings() }
                }
                LabeledContent("通知权限", value: NotificationManager.statusText(notificationStatus))
                if notificationStatus == .denied {
                    Button("去系统设置开启通知") { NotificationManager.openSystemSettings() }
                } else if notificationStatus == .notDetermined {
                    Button("申请通知权限") {
                        Task {
                            _ = await NotificationManager.requestAuthorization()
                            notificationStatus = await state.reconcileNotificationPermission()
                        }
                    }
                }
                if let shareOK = state.widgetShareOK {
                    LabeledContent("小组件数据共享", value: shareOK ? "正常" : "失败（签名可能未含 App Group）")
                }
                Stepper("提前 \(state.reminderMinutes) 分钟",
                        value: $state.reminderMinutes, in: 0...60, step: 5)
                    .onChange(of: state.reminderMinutes) { _, _ in
                        // 提前量变了，已排的提醒要按新提前量重排
                        // （服务层 didSet 也会重排，这里显式再排一次确保生效）。
                        if state.classReminder {
                            Task { await state.rescheduleClassReminders() }
                        }
                    }
            } header: {
                Text("提醒")
            } footer: {
                Text("开启时会申请系统通知权限；若被拒绝，开关会保持关闭。灵动岛仅 iPhone 14 Pro 及以上机型显示，其余机型与 iPad 在锁屏显示。")
            }
            Section {
                // 解锁登录含设备密码回退（G14）：生物识别不可用但设备密码可用时
                // 仍可解锁；两者皆无才如实显示关闭并禁用，不假装可用。
                Toggle("解锁登录（\(BiometricAuth.kindName) / 设备密码）", isOn: Binding(
                    get: { BiometricAuth.canUnlock && state.biometricLogin },
                    set: { state.biometricLogin = $0 }
                ))
                .disabled(!BiometricAuth.canUnlock)
            } header: {
                Text("安全")
            } footer: {
                if !BiometricAuth.canUnlock {
                    Text(BiometricAuth.status.message)
                } else if !state.hasSavedCredentials {
                    Text("尚未保存登录凭据，登录一次后才能用\(BiometricAuth.kindName)或设备密码解锁登录。退出登录不会清除凭据。")
                } else if !BiometricAuth.isAvailable {
                    Text("生物识别暂不可用时，可用设备密码解锁登录。退出登录不会清除凭据。")
                } else {
                    Text("\(BiometricAuth.kindName)验证失败时可改用设备密码解锁登录。退出登录不会清除凭据。")
                }
            }
            Section {
                TextField("备用地址（留空用默认）", text: $endpointText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                Button("保存教务地址") {
                    if endpointText.trimmingCharacters(in: .whitespaces).isEmpty {
                        AcademicEndpoint.setCustomBase(nil)
                        endpointMessage = "已恢复默认地址"
                    } else if AcademicEndpoint.normalized(endpointText) != nil {
                        AcademicEndpoint.setCustomBase(endpointText)
                        endpointText = AcademicEndpoint.customBase ?? endpointText
                        endpointMessage = "已保存，连接失败时会自动尝试备用与默认地址"
                    } else {
                        endpointMessage = "地址无效，请填写 http:// 或 https:// 开头的完整地址"
                    }
                }
                if let endpointMessage {
                    Text(endpointMessage).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("教务地址")
            } footer: {
                Text("留空时使用\(AcademicEndpoint.defaultDisplayName)，具体地址不在此展示。学校更换地址时可填新地址（建议 HTTPS 域名）；明文 HTTP 仅默认地址被系统放行，自定义 HTTP 地址可能被系统拦截。")
            }
            Section("关于") {
                LabeledContent("版本", value: versionText)
                Text("与安卓版独立开发；数据直连学校教务系统，只保存在本机。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .refreshable { await state.refresh() }
        .task { notificationStatus = await state.reconcileNotificationPermission() }
        // 回前台复核权限（G9）：从系统设置回来，权限行与提醒开关立即对齐。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { notificationStatus = await state.reconcileNotificationPermission() }
            }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var captcha = ""
    @State private var captchaImage: UIImage?
    @State private var captchaLoading = false
    @State private var captchaHint: String?

    private var trimmedUsername: String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 取验证码并自动识别；识别失败/置信度不足时自动换图重试（最多 3 张），
    /// 仍失败则明确提示手输，不把不可靠结果预填进去。
    private func loadCaptcha() async {
        captchaLoading = true
        defer { captchaLoading = false }
        captchaHint = nil
        for attempt in 0..<3 {
            do {
                let data = try await state.fetchCaptcha()
                captchaImage = UIImage(data: data)
                if let result = await CaptchaOCR.recognizeDetailed(imageData: data),
                   result.isReliable {
                    captcha = result.code
                    return
                }
                if attempt == 2 {
                    captcha = ""
                    captchaHint = "验证码自动识别失败，请手动输入，或点击图片刷新"
                }
            } catch {
                // 验证码获取失败就地显示在登录页内（S3）；已有提示（如会话
                // 失效）时追加而非覆盖，两条原因都看得见。
                let message = error.localizedDescription
                if let existing = state.loginErrorMessage, !existing.contains(message) {
                    state.loginErrorMessage = existing + "\n" + message
                } else if state.loginErrorMessage == nil {
                    state.loginErrorMessage = message
                }
                return
            }
        }
    }

    private var biometricIcon: String {
        guard BiometricAuth.isAvailable else { return "lock.shield" }
        switch BiometricAuth.kindName {
        case "Face ID": return "faceid"
        case "Touch ID": return "touchid"
        default: return "lock.shield"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // 登录/验证码/解锁错误就地显示（S3），不靠被 sheet 挡住的父视图 alert。
                if let loginError = state.loginErrorMessage {
                    Section {
                        Label(loginError, systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("登录提示：\(loginError)")
                    }
                }
                Section("教务账号") {
                    TextField("学号", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    SecureField("密码", text: $password).textContentType(.password)
                    HStack(spacing: 12) {
                        TextField("验证码", text: $captcha)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.asciiCapable)
                        Button {
                            Task { await loadCaptcha() }
                        } label: {
                            Group {
                                if let captchaImage {
                                    Image(uiImage: captchaImage)
                                        .resizable().scaledToFit()
                                } else if captchaLoading {
                                    ProgressView()
                                } else {
                                    Label("获取验证码", systemImage: "arrow.clockwise")
                                        .font(.subheadline)
                                }
                            }
                            .frame(width: 110, height: 40)
                        }
                        .accessibilityLabel("验证码图片，点击刷新")
                    }
                }
                Section {
                    Button(state.isLoading ? "登录中…" : "登录") {
                        Task {
                            await state.login(username: trimmedUsername, password: password, captcha: captcha)
                            if state.isLoggedIn {
                                dismiss()
                            } else {
                                // 失败原因已内联显示（S3）；验证码多半已被消费，
                                // 自动换一张新的，改完即可重试。
                                captcha = ""
                                await loadCaptcha()
                            }
                        }
                    }
                    .disabled(state.isLoading || trimmedUsername.isEmpty || password.isEmpty || captcha.count != 4)
                    if BiometricAuth.canUnlock && state.hasSavedCredentials
                        && state.biometricLogin {
                        Button {
                            Task {
                                if await state.biometricUnlock() {
                                    dismiss()
                                } else {
                                    // 失败/取消原因已内联显示（G14/S3）；
                                    // 手输验证码可能已被解锁流程消费，换一张新的。
                                    captcha = ""
                                    await loadCaptcha()
                                }
                            }
                        } label: {
                            // 含设备密码回退，文案如实写明（G14）。
                            Label("用\(BiometricAuth.kindName)或设备密码解锁登录",
                                  systemImage: biometricIcon)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .disabled(state.isLoading)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let captchaHint { Text(captchaHint).foregroundStyle(.orange) }
                        if !BiometricAuth.canUnlock {
                            Text(BiometricAuth.status.message)
                        } else if state.hasSavedCredentials && state.biometricLogin {
                            Text("解锁登录先验证\(BiometricAuth.kindName)，失败时可改用设备密码；验证通过后用已保存凭据登录教务。")
                        }
                        Text("账号密码只保存在本机 Keychain，不上传；退出登录不会清除凭据。")
                    }
                }
            }
            .navigationTitle("登录知课")
            .task {
                if ScreenshotPage.current == .login {
                    // 截图模式：预填演示账号，不请求真实验证码、不连教务。
                    username = "演示账号"
                    return
                }
                if username.isEmpty { username = state.username }
                await loadCaptcha()
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onDisappear { state.loginErrorMessage = nil }
        }
    }
}
