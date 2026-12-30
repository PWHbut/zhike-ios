import SwiftUI
import UIKit
import UserNotifications
import PhotosUI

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

/// 全页统一中文 24 小时制时间格式（zh_CN + HH:mm），考试日期用中文星期。
private enum ZKDateFormat {
    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter
    }
    private static let timeFormatter = makeFormatter("HH:mm")
    private static let examFormatter = makeFormatter("M月d日 EEEE HH:mm")
    private static let updatedFormatter = makeFormatter("M月d日 HH:mm")

    static func time(_ date: Date) -> String { timeFormatter.string(from: date) }
    static func examDateTime(_ date: Date) -> String { examFormatter.string(from: date) }
    static func updated(_ date: Date) -> String { updatedFormatter.string(from: date) }

    /// 节次起止时刻，如 08:20-09:55；节次不在作息表内时返回 nil。
    static func periodRange(startPeriod: Int, endPeriod: Int) -> String? {
        guard let start = CourseSchedule.periodStart(period: startPeriod),
              let end = CourseSchedule.periodEnd(period: endPeriod) else { return nil }
        return String(format: "%02d:%02d-%02d:%02d",
                      start.hour, start.minute, end.hour, end.minute)
    }

    /// 距考试的整天数（按自然日算，今天考为 0，已考为负数）。
    static func daysUntil(_ date: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day],
                                from: calendar.startOfDay(for: Date()),
                                to: calendar.startOfDay(for: date)).day ?? 0
    }

    static func countdownText(for exam: Exam) -> String {
        if exam.date < Date() { return "已考" }
        switch daysUntil(exam.date) {
        case 0: return "今天"
        case 1: return "明天"
        case let days: return "\(days) 天后"
        }
    }
}

private enum ZKInfo {
    static var versionText: String {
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
}

/// 分区标题行：标题 + 右侧辅助信息（数量/口径），紧凑间距。
private struct ZKSectionHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

/// 空态卡：如实说明暂无数据与下一步，不留空白。
private struct ZKEmptyCard: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(ZK.fontCardTitle).foregroundStyle(ZK.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ZK.fontSubBold).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                if let subtitle {
                    Text(subtitle).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

/// 课程来源/冲突小角标（自加课标记、冲突角标共用）。
private struct ZKCourseBadge: View {
    let text: String
    var color: Color = ZK.primary
    var body: some View {
        Text(text)
            .font(ZK.fontMicroBold)
            .foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .lineLimit(1)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

struct CourseRow: View {
    let course: Course
    /// 本周不上的课弱化显示（课表「突出本周」开启时），并标注「本周不上」。
    var dimmed: Bool = false
    /// 与其他课同星期节次周次重叠（合并课表冲突口径），显示冲突角标。
    var isConflict: Bool = false
    @ObservedObject private var scheduleExtras = ScheduleExtrasStore.shared
    private var isCustom: Bool { CustomCourse.isCustomID(course.id) }
    /// 课程配色：自定义色优先于自适应色（概览与课表共用此行，同步生效）。
    private var color: Color {
        ZK.courseColor(scheduleExtras.resolvedColorIndex(for: course))
    }
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(course.name).font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .layoutPriority(1)
                    if isCustom { ZKCourseBadge(text: "自加") }
                    if isConflict { ZKCourseBadge(text: "冲突", color: ZK.danger) }
                    if scheduleExtras.rescheduleMarkEnabled,
                       scheduleExtras.mark(for: course) != nil {
                        ZKCourseBadge(text: "调课", color: ZK.warning)
                    }
                    if scheduleExtras.courseNotesEnabled,
                       scheduleExtras.noteCount(for: course) > 0 {
                        ZKCourseBadge(text: "笔记 \(scheduleExtras.noteCount(for: course))")
                    }
                }
                Text(detailText)
                    .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if !course.weeks.isEmpty || dimmed {
                    HStack(spacing: 6) {
                        if !course.weeks.isEmpty {
                            Text(course.weeks).font(ZK.fontCaption)
                                .foregroundStyle(ZK.textSecondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        if dimmed {
                            Text("本周不上").font(ZK.fontCaptionBold)
                                .foregroundStyle(ZK.warning).lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .zkCard()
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

    private var detailText: String {
        let period = "第\(course.startPeriod)-\(course.endPeriod)节"
        let place = [course.room, course.teacher].filter { !$0.isEmpty }
            .joined(separator: " · ")
        if let range = ZKDateFormat.periodRange(startPeriod: course.startPeriod,
                                                endPeriod: course.endPeriod) {
            return place.isEmpty ? "\(range) · \(period)" : "\(range) · \(period) · \(place)"
        }
        return place.isEmpty ? period : "\(period) · \(place)"
    }
}

/// 未登录引导（S2+S6）：未登录时各数据页只显示此卡 + 登录按钮，
/// 不渲染本地缓存的课表/成绩/考试/空闲教室。
struct LoginGuideView: View {
    @EnvironmentObject var state: AppState
    let onLogin: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "graduationcap.circle")
                .font(ZK.fontPageTitle).foregroundStyle(ZK.primary)
                .accessibilityHidden(true)
            Text("尚未登录教务").font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
            Text("登录后查看课表、成绩、考试与空闲教室。未登录时不显示本地缓存数据。")
                .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("登录教务", action: onLogin)
                .buttonStyle(.borderedProminent)
                .tint(ZK.primary)
                .controlSize(.large)
            if state.hasSavedCredentials && state.biometricLogin && BiometricAuth.canUnlock {
                Text("已保留登录凭据，可用\(BiometricAuth.kindName)或设备密码解锁登录")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 520)
        .padding(24)
        .zkCard()
        .padding(ZK.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ZK.background)
        .contentWidthLimit()
    }
}

/// 概览 KPI 卡：首卡蓝渐变白字，其余走 zkCard；三卡等高紧凑排列。
private struct ZKKPICard: View {
    let title: String
    let value: String
    let subtitle: String
    var highlighted: Bool = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(ZK.fontCaptionBold)
                .foregroundStyle(highlighted ? Color.white.opacity(0.85) : ZK.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(value)
                .font(ZK.fontKPI).monospacedDigit()
                .foregroundStyle(highlighted ? Color.white : ZK.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.55)
            Text(subtitle)
                .font(ZK.fontCaption)
                .foregroundStyle(highlighted ? Color.white.opacity(0.85) : ZK.textSecondary)
                .lineLimit(2).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
        }
        // 三卡等高：内容区固定最小高，副文最多两行不再把单卡撑高。
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .modifier(ZKKPICardBackground(highlighted: highlighted))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(value)，\(subtitle)")
    }
}

private struct ZKKPICardBackground: ViewModifier {
    let highlighted: Bool
    func body(content: Content) -> some View {
        if highlighted {
            content
                .padding(.horizontal, 12).padding(.vertical, 12)
                .background(
                    LinearGradient(colors: [ZK.primary, ZK.primaryDark],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: ZK.radiusCard))
        } else {
            content.padding(.horizontal, 12).padding(.vertical, 12).zkCard()
        }
    }
}

struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    /// 可选导航回调（父级接线后空闲教室卡可真实跳转，字符串同 MoreView：
    /// exams/grades/freerooms/settings）；无回调时卡片只作数量+提示，不假装可点。
    var onNavigate: ((String) -> Void)? = nil
    @ObservedObject private var scheduleExtras = ScheduleExtrasStore.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// regular（iPad）按可用宽度自适应多列；compact 保持单列。
    private var cardColumns: [GridItem] {
        horizontalSizeClass == .regular
            ? [GridItem(.adaptive(minimum: 300), spacing: ZK.spacing)]
            : [GridItem(.flexible())]
    }
    /// 只显示还没考的考试，并按时间从近到远排序（已考完的不再占位）。
    private var upcomingExams: [Exam] {
        state.exams.filter { $0.date >= Date() }.sorted { $0.date < $1.date }
    }
    private var currentWeek: Int { CourseSchedule.currentWeek() }
    private var weekdayNames: [String] { ["周一", "周二", "周三", "周四", "周五", "周六", "周日"] }

    /// 今天下一节（含正在上的课）：结束时刻还没过的第一节。
    private var nextCourse: (course: Course, start: Date, ongoing: Bool)? {
        let now = Date()
        for course in state.todayCourses {
            guard let start = CourseSchedule.startDate(for: course, onDayContaining: now),
                  let end = CourseSchedule.endDate(for: course, onDayContaining: now),
                  end > now else { continue }
            return (course, start, start <= now)
        }
        return nil
    }

    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            overviewBody
        }
    }

    private var overviewBody: some View {
        let conflictIDs = state.conflictingCourseIDs
        return ScrollView {
            VStack(alignment: .leading, spacing: ZK.spacing) {
                kpiRow
                if state.weatherEnabled { weatherEntryCard }
                semesterProgressCard
                ZKSectionHeader(title: "今日课程",
                                trailing: todayTrailingText)
                if state.todayCourses.isEmpty {
                    ZKEmptyCard(icon: "calendar.badge.checkmark",
                                title: "今天没有课",
                                subtitle: "可以去看看空闲教室或近期考试安排")
                } else {
                    LazyVGrid(columns: cardColumns, spacing: ZK.spacing) {
                        ForEach(state.todayCourses) { (course: Course) in
                            CourseRow(course: course,
                                      isConflict: conflictIDs.contains(course.id))
                        }
                    }
                }
                ZKSectionHeader(title: "近期考试",
                                trailing: upcomingExams.isEmpty ? nil : "未考 \(upcomingExams.count) 场")
                if upcomingExams.isEmpty {
                    ZKEmptyCard(icon: "doc.text.magnifyingglass",
                                title: "暂无近期考试",
                                subtitle: "教务公布考试安排后会显示在这里")
                } else {
                    LazyVGrid(columns: cardColumns, spacing: ZK.spacing) {
                        ForEach(Array(upcomingExams.prefix(3))) { (exam: Exam) in
                            ExamCard(exam: exam)
                        }
                    }
                    if upcomingExams.count > 3 {
                        Text("还有 \(upcomingExams.count - 3) 场未考，可在「更多 → 考试安排」查看全部")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    }
                }
                freeRoomsEntryCard
            }
            .padding(ZK.pagePadding)
            .contentWidthLimit()
        }
        .background(ZK.background)
        .refreshable { await state.refresh() }
        // 调课检测随概览出现同步观察，角标不依赖先打开课表页。
        .task {
            scheduleExtras.observeAcademicCourses(
                state.courses, notices: state.notices, owner: state.username)
        }
        .onChange(of: state.courses) { _, courses in
            scheduleExtras.observeAcademicCourses(
                courses, notices: state.notices, owner: state.username)
        }
    }

    @ViewBuilder
    private var weatherEntryCard: some View {
        let content = HStack(spacing: 10) {
            Image(systemName: state.weather.map { WeatherText.symbol(code: $0.weatherCode) }
                  ?? "cloud.sun")
                .font(ZK.fontPageTitle).foregroundStyle(ZK.primary)
                .frame(width: 36, height: 36)
                .background(ZK.primary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.weather.map {
                    "\(String(format: "%.0f", $0.temperature))° \($0.conditionText)"
                } ?? "天气")
                    .font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(state.weather.map {
                    "最高 \(String(format: "%.0f", $0.todayMax))° · 最低 \(String(format: "%.0f", $0.todayMin))° · 更新于 \(ZKFormat.time($0.updatedAt))"
                } ?? (state.weatherMessage ?? "点开查看定位天气与近7日"))
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(ZK.fontCaptionBold)
                .foregroundStyle(ZK.textSecondary).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12).zkCard()
        if let onNavigate {
            Button { onNavigate("weather") } label: { content }
                .buttonStyle(.plain).accessibilityLabel("天气详情")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    private var todayTrailingText: String {
        let weekday = weekdayNames[CourseSchedule.appWeekday(for: Date()) - 1]
        return currentWeek > 0 ? "\(weekday) · 第 \(currentWeek) 周" : weekday
    }

    private var kpiRow: some View {
        HStack(alignment: .top, spacing: 8) {
            ZKKPICard(title: "今日课程",
                      value: "\(state.todayCourses.count) 节",
                      subtitle: state.todayCourses.isEmpty
                          ? "今天没有课"
                          : "第 \(state.todayCourses.first?.startPeriod ?? 0) 节开始",
                      highlighted: true)
            if let next = nextCourse {
                ZKKPICard(title: next.ongoing ? "正在上课" : "下一节",
                          value: ZKDateFormat.time(next.start),
                          subtitle: [next.course.name, next.course.room]
                              .filter { !$0.isEmpty }.joined(separator: "\n"))
            } else if state.grades.contains(where: { $0.numericScore != nil }) {
                // 今天没课了，第二卡改放加权平均，不留空位。
                ZKKPICard(title: "加权平均",
                          value: String(format: "%.1f", state.gpa),
                          subtitle: "按学分加权")
            } else {
                ZKKPICard(title: "下一节", value: "--", subtitle: "今天暂无后续")
            }
            if let exam = upcomingExams.first {
                ZKKPICard(title: "近期考试",
                          value: ZKDateFormat.countdownText(for: exam),
                          subtitle: "\(exam.courseName)\n\(ZKDateFormat.updated(exam.date))")
            } else {
                ZKKPICard(title: "近期考试", value: "暂无", subtitle: "未考 0 场")
            }
        }
    }

    private var semesterWeeks: Int { CourseSchedule.semesterWeeks(courses: state.mergedCourses) }
    private var semesterProgressCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("学期进度").font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(currentWeek > 0
                     ? "第 \(currentWeek) 周 / 共 \(semesterWeeks) 周 · 已过 \(Int((Double(min(currentWeek, semesterWeeks)) / Double(semesterWeeks) * 100).rounded()))%"
                     : "当前周未知 / 共 \(semesterWeeks) 周")
                    .font(ZK.fontSubBold).foregroundStyle(ZK.primary)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
            ProgressView(value: Double(min(max(currentWeek, 0), semesterWeeks)), total: Double(semesterWeeks))
                .tint(ZK.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .zkCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var freeRoomsEntryCard: some View {
        let content = HStack(spacing: 10) {
            Image(systemName: "building.2")
                .font(ZK.fontCardTitle).foregroundStyle(ZK.primary)
                .frame(width: 36, height: 36)
                .background(ZK.primary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("空闲教室").font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1)
                Text(freeRoomsHint)
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(state.freeRooms.count)").font(ZK.fontKPI)
                    .foregroundStyle(ZK.textPrimary).monospacedDigit()
                Text("间可用").font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
            }
            if onNavigate != nil {
                Image(systemName: "chevron.right")
                    .font(ZK.fontCaptionBold).foregroundStyle(ZK.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .zkCard()

        if let onNavigate {
            Button { onNavigate("freerooms") } label: { content }
                .buttonStyle(.plain)
                .accessibilityLabel("空闲教室，\(state.freeRooms.count) 间可用，\(freeRoomsHint)")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    private var freeRoomsHint: String {
        if state.freeRooms.isEmpty {
            return "暂无数据，下拉刷新查看"
        }
        let buildings = Set(state.freeRooms.map(\.building)).count
        return "\(buildings) 栋教学楼 · 今日节次空闲"
    }
}

struct ExamCard: View {
    let exam: Exam
    private var isPast: Bool { exam.date < Date() }
    private var countdownColor: Color {
        if isPast { return ZK.textSecondary }
        return ZKDateFormat.daysUntil(exam.date) <= 3 ? ZK.warning : ZK.primary
    }
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(exam.courseName).font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("\(ZKDateFormat.examDateTime(exam.date)) · \(exam.room) · \(exam.seat.isEmpty ? "座位未公布" : "座位 \(exam.seat)")")
                    .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 8)
            Text(ZKDateFormat.countdownText(for: exam))
                .font(ZK.fontSubBold).foregroundStyle(countdownColor)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(countdownColor.opacity(0.12), in: Capsule())
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .zkCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(exam.courseName)，\(ZKDateFormat.examDateTime(exam.date))，\(exam.room)，\(exam.seat.isEmpty ? "座位号未公布" : "座位号 \(exam.seat)")，\(ZKDateFormat.countdownText(for: exam))")
    }
}

struct ScheduleView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 突出本周（默认开）：本周不上的课弱化并标注，不隐藏，避免误以为没课。
    @State private var highlightCurrentWeek = true
    /// 切周：0 = 跟随当前周；1...学期总周数（自适应）为用户选定周（左右滑/步进切换，HIG 手势）。
    @State private var selectedWeek = 0
    @State private var courseQuery = ""
    @State private var onlySelectedWeek = false
    /// 课表增强：列表/网格模式与五项开关在本地 Store（默认开），
    /// 学期选择空字符串 = 当前学期，点课程块/列表行打开详情。
    @ObservedObject private var scheduleExtras = ScheduleExtrasStore.shared
    @State private var termSelection = ""
    @State private var selectedCourse: Course? = nil
    private var names: [String] { ["周一", "周二", "周三", "周四", "周五", "周六", "周日"] }
    private var currentTermLabel: String? { ScheduleTermFilter.currentTermLabel() }
    private var historicalTerms: [String] {
        ScheduleTermFilter.historicalTerms(grades: state.grades,
                                           currentLabel: currentTermLabel)
    }
    private var isHistoricalTerm: Bool {
        scheduleExtras.termFilterEnabled
            && !ScheduleTermFilter.isCurrentTerm(selection: termSelection,
                                                 currentLabel: currentTermLabel)
    }
    private var isListMode: Bool {
        scheduleExtras.listViewEnabled && scheduleExtras.viewMode == "list"
    }
    private var currentWeek: Int { CourseSchedule.currentWeek() }
    private var displayWeek: Int {
        selectedWeek > 0 ? selectedWeek : max(currentWeek, 1)
    }
    /// 合并课表（教务+自加，开关关只剩教务）再叠搜索/只看该周筛选；
    /// 冲突角标按未筛选的合并全表口径（见 WeekGridView 入参）。
    private var filteredCourses: [Course] {
        let q = courseQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return state.mergedCourses.filter { course in
            if onlySelectedWeek, !CourseSchedule.isInWeek(course, week: displayWeek) {
                return false
            }
            return q.isEmpty
                || (course.name + course.teacher + course.room).lowercased().contains(q)
        }
    }
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    private func stepWeek(_ delta: Int) {
        selectedWeek = min(max(displayWeek + delta, 1), CourseSchedule.semesterWeeks(courses: state.mergedCourses))
    }

    /// 控制卡开关格：两格等分整行，标题单行不挤、开关靠右，整格不溢出。
    private func scheduleToggle(title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Text(title).font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Toggle(title, isOn: isOn)
                .labelsHidden().tint(ZK.primary)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(ZK.cardElevated,
                    in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
    }
    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            schedulePage
        }
    }

    private var schedulePage: some View {
        VStack(spacing: ZK.spacing) {
            if state.classReminder && notificationStatus == .denied {
                HStack(spacing: 8) {
                    Label("通知权限未开启，上课提醒不会送达", systemImage: "bell.slash")
                        .font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                        .lineLimit(2).minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    Button("去开启") { NotificationManager.openSystemSettings() }
                        .font(ZK.fontSubBold).foregroundStyle(ZK.primary)
                        .fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(ZK.warning.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .padding(.horizontal, ZK.pagePadding)
            }
            // 当前教学周 + 切周步进（突出该周开关在下方控制卡）。
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Label("第 \(displayWeek) 周\(displayWeek == currentWeek ? "（本周）" : "")",
                          systemImage: "calendar")
                        .font(ZK.fontSubBold).foregroundStyle(ZK.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(isHistoricalTerm
                         ? "历史学期 · 已出成绩课程"
                         : (isListMode ? "列表 · 点课程看详情"
                            : "整周网格 · 左右滑切周"))
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                Button { stepWeek(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 32, height: 32)
                }
                .accessibilityLabel("上一周")
                Button("本周") { selectedWeek = 0 }
                    .font(ZK.fontSubBold).foregroundStyle(ZK.primary)
                    .fixedSize()
                Button { stepWeek(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 32, height: 32)
                }
                .accessibilityLabel("下一周")
            }
            .padding(.horizontal, ZK.pagePadding)
            // 控制卡三行整齐排布：搜索整行 / 两开关等分 / 网格列表分段+学期菜单同行。
            // 内边距只加一次（旧版横向 padding 叠了两层，内容被挤到溢出）。
            VStack(alignment: .leading, spacing: 8) {
                TextField("搜课程/教师/教室", text: $courseQuery)
                    .font(ZK.fontBody)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(ZK.cardElevated,
                                in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                HStack(spacing: 8) {
                    scheduleToggle(title: "只看该周", isOn: $onlySelectedWeek)
                    scheduleToggle(title: "突出该周", isOn: $highlightCurrentWeek)
                }
                if scheduleExtras.listViewEnabled || scheduleExtras.termFilterEnabled {
                    HStack(spacing: 8) {
                        if scheduleExtras.listViewEnabled {
                            Picker("课表视图", selection: $scheduleExtras.viewMode) {
                                Text("网格").tag("grid")
                                Text("列表").tag("list")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 132)
                            .accessibilityLabel("课表视图切换")
                        }
                        if scheduleExtras.termFilterEnabled {
                            Picker("学年学期", selection: $termSelection) {
                                Text("当前学期").tag("")
                                ForEach(historicalTerms, id: \.self) { term in
                                    Text(term).tag(term)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(ZK.primary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityLabel(currentTermLabel.map {
                                "学年学期筛选，当前学期 \($0)"
                            } ?? "学年学期筛选")
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .zkCard()
            .padding(.horizontal, ZK.pagePadding)
            if state.mergedCourses.isEmpty, !isHistoricalTerm {
                Text("暂无课表数据，下拉刷新重试")
                    .font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                    .padding(.horizontal, ZK.pagePadding)
            }
            if isHistoricalTerm {
                // 历史学期无排课数据，如实展示该学期已出成绩课程。
                TermGradeListView(
                    term: termSelection,
                    grades: ScheduleTermFilter.grades(forTerm: termSelection,
                                                      in: state.grades))
                    .refreshable { await state.refresh() }
            } else if isListMode {
                ScheduleListView(courses: filteredCourses,
                                 displayWeek: displayWeek,
                                 highlightCurrentWeek: highlightCurrentWeek,
                                 conflictingIDs: state.conflictingCourseIDs,
                                 onSelect: { selectedCourse = $0 })
                    .refreshable { await state.refresh() }
            } else {
                // iPhone 与 iPad 统一整周网格：一屏完整 7 天，列宽自适应不横溢。
                WeekGridView(courses: filteredCourses, names: names,
                             currentWeek: displayWeek, highlightCurrentWeek: highlightCurrentWeek,
                             conflictingIDs: state.conflictingCourseIDs,
                             onSelect: { selectedCourse = $0 })
                    .refreshable { await state.refresh() }
                    .gesture(DragGesture(minimumDistance: 60).onEnded { value in
                        // 横向滑动切周（大位移才切周，不与纵向滚动打架）。
                        if abs(value.translation.width) > abs(value.translation.height) * 2 {
                            stepWeek(value.translation.width < 0 ? 1 : -1)
                        }
                    })
            }
        }
        .padding(.top, ZK.spacing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ZK.background)
        .zkAnimation(value: highlightCurrentWeek,
                     bounceEnabled: state.bounceEnabled,
                     reduceMotion: reduceMotion)
        .task { notificationStatus = await state.reconcileNotificationPermission() }
        // 调课检测：出现与每次同步后与上次课表基线对比（本地标记）。
        .task {
            scheduleExtras.observeAcademicCourses(
                state.courses, notices: state.notices, owner: state.username)
        }
        .onChange(of: state.courses) { _, courses in
            scheduleExtras.observeAcademicCourses(
                courses, notices: state.notices, owner: state.username)
        }
        .onChange(of: state.notices) { _, notices in
            scheduleExtras.observeAcademicCourses(
                state.courses, notices: notices, owner: state.username)
        }
        .sheet(item: $selectedCourse) { course in
            CourseDetailView(
                course: state.mergedCourses.first { $0.id == course.id } ?? course,
                isConflict: state.conflictingCourseIDs.contains(course.id))
        }
        // 回前台复核权限（G9）：系统设置里关掉通知后横幅与开关立即对齐。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { notificationStatus = await state.reconcileNotificationPermission() }
            }
        }
    }
}

/// 整周课表网格（iPhone / iPad 共用）：左侧节次栏（节号 + 开始时间），
/// 右侧周一至周日 7 列，课程块按起止节跨行合并。列宽按可用宽度等分，
/// 一屏完整显示 7 天、绝不横向溢出（安卓口径，课名宁小勿切）。
struct WeekGridView: View {
    let courses: [Course]
    let names: [String]
    var currentWeek: Int = 0
    var highlightCurrentWeek: Bool = true
    /// 合并全表冲突课程 id（筛选后仍按全表口径标角标，不因搜索消失）。
    var conflictingIDs: Set<String> = []
    /// 点课程块打开详情（笔记/调课标记/颜色自定义）。
    var onSelect: ((Course) -> Void)? = nil

    // 节次栏/表头/行高随 Dynamic Type 适度缩放；列宽永远由可用宽度等分，
    // 不设保底列宽（旧版保底 112 把周四以后挤出屏幕、只能横滚看 2.5 天）。
    @ScaledMetric(relativeTo: .caption) private var railWidth: CGFloat = 34
    @ScaledMetric(relativeTo: .caption) private var headerHeight: CGFloat = 30
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 58
    private var spacing: CGFloat { 4 }
    /// iPad 大屏列宽上限，防列被拉得过宽；超出部分整表居中。
    private var maxColumnWidth: CGFloat { 160 }

    private var todayWeekday: Int { CourseSchedule.appWeekday(for: Date()) }

    /// 至少展示到第 8 节；有晚课则延伸到最晚一节（异常节次钳制，避免网格失控）。
    private var maxPeriod: Int {
        min(16, max(8, courses.map(\.endPeriod).max() ?? 8))
    }

    var body: some View {
        GeometryReader { geo in
            // 一屏 7 天：列宽 =（可用宽 - 节次栏 - 7 道列距）/ 7，恒不横溢。
            let available = geo.size.width - ZK.pagePadding * 2
            let fitted = (available - railWidth - spacing * 7) / 7
            let columnWidth = max(28, min(maxColumnWidth, fitted))
            let gridWidth = railWidth + spacing * 7 + columnWidth * 7
            let gridHeight = headerHeight + spacing
                + CGFloat(maxPeriod) * rowHeight + CGFloat(maxPeriod - 1) * spacing
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    header(columnWidth: columnWidth)
                    periodRail()
                    backgroundCells(columnWidth: columnWidth)
                    courseBlocks(columnWidth: columnWidth)
                }
                .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
                .frame(maxWidth: .infinity)  // iPad 限宽后居中，iPhone 恰好满宽
                .padding(.horizontal, ZK.pagePadding)
                .padding(.bottom, ZK.pagePadding)
            }
            .scrollIndicators(.hidden)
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
                .font(ZK.fontCaptionBold)
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(weekday == todayWeekday ? Color.white : ZK.textPrimary)
                .frame(width: columnWidth, height: headerHeight)
                .background(
                    weekday == todayWeekday ? ZK.primary : ZK.card,
                    in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .overlay {
                    if weekday != todayWeekday {
                        RoundedRectangle(cornerRadius: ZK.radiusSmall)
                            .stroke(ZK.separator, lineWidth: 0.5)
                    }
                }
                .offset(x: x(forWeekday: weekday, columnWidth: columnWidth), y: 0)
                .accessibilityLabel(weekday == todayWeekday ? "\(names[weekday - 1])，今天" : names[weekday - 1])
        }
    }

    @ViewBuilder
    private func periodRail() -> some View {
        ForEach(1...maxPeriod, id: \.self) { period in
            VStack(spacing: 1) {
                Text("\(period)").font(ZK.fontCaptionBold)
                    .foregroundStyle(ZK.textPrimary).monospacedDigit()
                    .lineLimit(1)
                if let start = CourseSchedule.periodStart(period: period) {
                    Text(String(format: "%02d:%02d", start.hour, start.minute))
                        .font(ZK.fontMicro).foregroundStyle(ZK.textSecondary)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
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
                RoundedRectangle(cornerRadius: ZK.radiusSmall)
                    .fill(ZK.cardElevated.opacity(0.55))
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
                                   && !CourseSchedule.isInWeek(course, week: currentWeek),
                               isConflict: conflictingIDs.contains(course.id),
                               span: span,
                               onSelect: onSelect)
                    .frame(width: columnWidth - CGFloat(min(lane, 3)) * 4,
                           height: CGFloat(span) * rowHeight + CGFloat(span - 1) * spacing)
                    .offset(x: x(forWeekday: course.weekday, columnWidth: columnWidth)
                                + CGFloat(min(lane, 3)) * 4,
                            y: y(forPeriod: start))
            }
        }
    }
}

/// 整周网格里的课程块：课名、教室、教师（节次看左侧节次栏），颜色与列表一致。
struct CourseGridCard: View {
    let course: Course
    /// 本周不上的课弱化显示（与列表同一口径）。
    var dimmed: Bool = false
    /// 与其他课冲突（合并口径），块内显示冲突角标。
    var isConflict: Bool = false
    /// 跨节数：单节块只放课名+地点，多节块再放教师，窄列不挤爆。
    var span: Int = 2
    var onSelect: ((Course) -> Void)? = nil
    @ObservedObject private var scheduleExtras = ScheduleExtrasStore.shared
    private var isCustom: Bool { CustomCourse.isCustomID(course.id) }
    /// 自定义色优先于自适应色（与列表/概览同一口径）。
    private var color: Color {
        ZK.courseColor(scheduleExtras.resolvedColorIndex(for: course))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // 窄列口径（安卓）：课名 10.5 宁小勿切、地点/教师 9；
            // 行数随跨节数封顶，块内绝不溢出重叠，详情点开看全。
            Text(course.name).font(ZK.fontMicroBold).foregroundStyle(ZK.textPrimary)
                .lineLimit(span <= 1 ? 2 : 4).minimumScaleFactor(0.75)
            if isCustom || isConflict
                || (scheduleExtras.rescheduleMarkEnabled
                    && scheduleExtras.mark(for: course) != nil) {
                HStack(spacing: 3) {
                    if isCustom { ZKCourseBadge(text: "自加") }
                    if isConflict { ZKCourseBadge(text: "冲突", color: ZK.danger) }
                    if scheduleExtras.rescheduleMarkEnabled,
                       scheduleExtras.mark(for: course) != nil {
                        ZKCourseBadge(text: "调课", color: ZK.warning)
                    }
                }
            }
            if !course.room.isEmpty {
                Text(course.room)
                    .font(.system(size: 9, relativeTo: .caption2))
                    .foregroundStyle(ZK.textSecondary)
                    .lineLimit(span <= 1 ? 1 : 2).minimumScaleFactor(0.75)
            }
            if span >= 2, !course.teacher.isEmpty {
                Text(course.teacher)
                    .font(.system(size: 9, relativeTo: .caption2))
                    .foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            if dimmed {
                Text("本周不上").font(ZK.fontMicroBold).foregroundStyle(ZK.warning)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .opacity(dimmed ? 0.45 : 1)
        .padding(.leading, 7).padding(.trailing, 3).padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3)
        }
        .clipped()
        .accessibilityElement(children: .combine)
        .contentShape(Rectangle())
        .onTapGesture { onSelect?(course) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("打开课程详情")
        .accessibilityLabel("\(course.name)\(isCustom ? "，自加课" : "")\(isConflict ? "，与其他课程时间冲突" : "")\(scheduleExtras.rescheduleMarkEnabled && scheduleExtras.mark(for: course) != nil ? "，已调课" : "")，第\(course.startPeriod)到\(course.endPeriod)节，\(course.room)，\(course.teacher)\(dimmed ? "，本周不上" : "")")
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
    @State private var roomQuery = ""
    @State private var sortByCapacity = false

    private var buildings: [String] {
        ["全部"] + Array(Set(state.freeRooms.map(\.building))).sorted()
    }

    /// 数据刷新后原选楼栋可能已不存在，此时回退到「全部」，避免筛选失效/空白。
    private var effectiveBuilding: String {
        buildings.contains(building) ? building : "全部"
    }

    private var filteredRooms: [FreeRoom] {
        let q = roomQuery.trimmingCharacters(in: .whitespaces).lowercased()
        let rooms = state.freeRooms.filter {
            (effectiveBuilding == "全部" || $0.building == effectiveBuilding)
                && (q.isEmpty || ($0.building + $0.room).lowercased().contains(q))
        }
        return sortByCapacity ? rooms.sorted { $0.capacity > $1.capacity } : rooms
    }

    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            freeRoomsBody
        }
    }

    private var freeRoomsBody: some View {
        VStack(spacing: ZK.spacing) {
            // 控制区一张卡两行：标题+楼栋菜单 / 搜索+容量开关，不散落不溢出。
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("教学楼").font(ZK.fontCardTitle)
                            .foregroundStyle(ZK.textPrimary).lineLimit(1)
                        Text("共 \(state.freeRooms.count) 间可用 · 今日节次空闲")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 8)
                    // 楼栋数量多时 segmented 会溢出挤压，改用 menu 选择。
                    Picker("教学楼", selection: Binding(
                        get: { effectiveBuilding },
                        set: { building = $0 }
                    )) {
                        ForEach(buildings, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .tint(ZK.primary)
                    .fixedSize()
                }
                HStack(spacing: 8) {
                    TextField("搜教室", text: $roomQuery)
                        .font(ZK.fontBody)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(ZK.cardElevated,
                                    in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                    HStack(spacing: 6) {
                        Text("容量优先").font(ZK.fontSub)
                            .foregroundStyle(ZK.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Toggle("容量优先", isOn: $sortByCapacity)
                            .labelsHidden().tint(ZK.primary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(ZK.cardElevated,
                                in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                    .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .zkCard()
            .padding(.horizontal, ZK.pagePadding)
            if filteredRooms.isEmpty {
                // 空态也包进可滚动容器并支持下拉刷新（G12），与有数据时一致；
                // scrollBounceBehavior 保证内容不满一屏时也能下拉。
                ScrollView {
                    ZKEmptyCard(icon: "building.2",
                                title: state.freeRooms.isEmpty ? "暂无空闲教室数据" : "该教学楼暂无空闲教室",
                                subtitle: "下拉刷新重试")
                        .padding(.horizontal, ZK.pagePadding)
                        .padding(.top, 24)
                        .contentWidthLimit()
                }
                .scrollBounceBehavior(.always)
                .refreshable { await state.refresh() }
            } else {
                ScrollView {
                    LazyVGrid(columns: horizontalSizeClass == .regular
                                  ? [GridItem(.adaptive(minimum: 260), spacing: ZK.spacing)]
                                  : [GridItem(.flexible())],
                              spacing: ZK.spacing) {
                        ForEach(filteredRooms) { (room: FreeRoom) in RoomCard(room: room) }
                    }
                    .padding(.horizontal, ZK.pagePadding)
                    .padding(.bottom, ZK.pagePadding)
                    .contentWidthLimit()
                }
                .refreshable { await state.refresh() }
            }
        }
        .padding(.top, ZK.spacing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ZK.background)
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(room.building) \(room.room)").font(ZK.fontCardTitle)
                    .foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text("空闲：\(room.displayFreePeriods)").font(ZK.fontCaption)
                    .foregroundStyle(ZK.textSecondary)
                    .lineLimit(2).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 8)
            Text("\(room.capacity) 座").font(ZK.fontSubBold)
                .foregroundStyle(ZK.textSecondary)
                .monospacedDigit().lineLimit(1).fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(ZK.cardElevated, in: Capsule())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

struct GradesView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var gradeQuery = ""
    @State private var termFilter = "全部学期"
    private var terms: [String] {
        ["全部学期"] + Array(Set(state.grades.map(\.term).filter { !$0.isEmpty })).sorted()
    }
    private var filteredGrades: [Grade] {
        let q = gradeQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return state.grades.filter { grade in
            (termFilter == "全部学期" || grade.term == termFilter)
                && (q.isEmpty || grade.courseName.lowercased().contains(q))
        }
    }

    private var cardColumns: [GridItem] {
        horizontalSizeClass == .regular
            ? [GridItem(.adaptive(minimum: 300), spacing: ZK.spacing)]
            : [GridItem(.flexible())]
    }
    var body: some View {
        if !state.isLoggedIn {
            LoginGuideView { showLogin = true }
        } else {
            gradesBody
        }
    }

    private var passRateText: String {
        let judged = state.grades.compactMap { GradeAnalytics.isPassed($0) }
        guard !judged.isEmpty else { return "--" }
        let passed = judged.filter { $0 }.count
        return "\(Int((Double(passed) / Double(judged.count) * 100).rounded()))%"
    }

    @ViewBuilder
    private var trendCard: some View {
        let terms = GradeAnalytics.termAverages(state.grades)
        if terms.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                Text("学期趋势（加权平均）").font(ZK.fontCardTitle)
                    .foregroundStyle(ZK.textPrimary).lineLimit(1)
                ForEach(terms, id: \.term) { item in
                    HStack(spacing: 8) {
                        Text(item.term).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .frame(width: 92, alignment: .leading)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(ZK.separator)
                                Capsule().fill(ZK.primary.opacity(0.85))
                                    .frame(width: geo.size.width * CGFloat(min(max(item.average, 0), 100)) / 100)
                            }
                        }
                        .frame(height: 8)
                        Text(String(format: "%.1f", item.average))
                            .font(ZK.fontCaptionBold).monospacedDigit()
                            .foregroundStyle(ZK.textPrimary)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12).zkCard()
        }
    }

    @ViewBuilder
    private var distributionCard: some View {
        let dist = GradeAnalytics.distribution(state.grades)
        // 条长按最大档归一（旧版按总数归一，条普遍很短、卡显得空）。
        let peak = max(dist.map(\.count).max() ?? 1, 1)
        if dist.contains(where: { $0.count > 0 }) {
            VStack(alignment: .leading, spacing: 6) {
                Text("分数分布").font(ZK.fontCardTitle)
                    .foregroundStyle(ZK.textPrimary).lineLimit(1)
                ForEach(dist, id: \.label) { item in
                    HStack(spacing: 8) {
                        Text(item.label).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .frame(width: 44, alignment: .leading).monospacedDigit()
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(ZK.separator)
                                Capsule().fill(item.label == "<60" ? ZK.danger : ZK.success.opacity(0.8))
                                    .frame(width: geo.size.width * CGFloat(item.count) / CGFloat(peak))
                            }
                        }
                        .frame(height: 8)
                        Text("\(item.count)").font(ZK.fontCaptionBold).monospacedDigit()
                            .foregroundStyle(ZK.textPrimary)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12).zkCard()
        }
    }

    private var gradesBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ZK.spacing) {
                // 5 KPI 3+2（安卓口径不改乱）：加权平均/GPA/已修学分 + 课程数/通过率。
                HStack(spacing: 8) {
                    StatCard(title: "加权平均分",
                             value: state.grades.contains { $0.numericScore != nil }
                                 ? String(format: "%.1f", state.gpa) : "--")
                    StatCard(title: "GPA",
                             value: GradeAnalytics.gpa(state.grades)
                                 .map { String(format: "%.2f", $0) } ?? "--")
                    StatCard(title: "已修学分",
                             value: state.grades.isEmpty ? "--"
                                 : String(format: "%.1f", GradeAnalytics.trainingSummary(
                                     grades: state.grades, courses: state.courses).earnedCredit))
                }
                HStack(spacing: 8) {
                    StatCard(title: "课程数", value: "\(state.grades.count)")
                    StatCard(title: "通过率", value: passRateText)
                }
                trendCard
                distributionCard
                HStack(spacing: 8) {
                    TextField("搜课程", text: $gradeQuery)
                        .font(ZK.fontBody)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(ZK.cardElevated,
                                    in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                    Picker("学期", selection: $termFilter) {
                        ForEach(terms, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu).tint(ZK.primary)
                    .frame(maxWidth: 150, alignment: .trailing)
                }
                if filteredGrades.isEmpty {
                    ZKEmptyCard(icon: "chart.bar",
                                title: state.grades.isEmpty ? "暂无成绩数据" : "没有符合筛选的成绩",
                                subtitle: "教务公布成绩后会显示在这里，下拉可刷新")
                }
                LazyVGrid(columns: cardColumns, spacing: ZK.spacing) {
                    ForEach(filteredGrades) { (grade: Grade) in GradeCard(grade: grade) }
                }
            }
            .padding(ZK.pagePadding)
            .contentWidthLimit()
        }
        .background(ZK.background)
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(grade.courseName).font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("\(grade.term) · \(String(format: "%.1f", grade.credit)) 学分")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            // 等级制显示等级名/--，不显示占位 0 分；不及格才标红。
            Text(grade.displayScore)
                .font(ZK.fontPageTitle).monospacedDigit()
                .foregroundStyle(isFailing ? ZK.danger : ZK.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7).fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .zkCard()
        .accessibilityElement(children: .combine)
    }
}

struct StatCard: View {
    let title: String; let value: String
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(ZK.fontKPI).monospacedDigit()
                .foregroundStyle(ZK.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.vertical, 10).padding(.horizontal, 6)
        .zkCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(value)")
    }
}

/// 分组卡：组标题 + 组内行整体一张 zkCard（更多五分组 / 设置六分类共用，
/// 不用 Form，避免截图空白与系统列表样式漂移）。
private struct ZKGroupCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(ZK.fontSubBold).foregroundStyle(ZK.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 2)
            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 2)
            .zkCard()
        }
    }
}

private struct ZKRowDivider: View {
    @Environment(\.zkSettingsQuery) private var settingsQuery
    var body: some View {
        if !SettingsSearchLogic.isSearching(settingsQuery) {
            Rectangle().fill(ZK.separator).frame(height: 0.5)
                .padding(.leading, 42)
        }
    }
}

private struct ZKRowIcon: View {
    let icon: String
    var color: Color = ZK.primary
    var body: some View {
        Image(systemName: icon)
            .font(ZK.fontBody).foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(color.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
            .accessibilityHidden(true)
    }
}

/// 可点击导航行：点击必须真实跳转（回调或 sheet），不做假入口。
private struct ZKNavRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZKRowIcon(icon: icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if let subtitle {
                        Text(subtitle).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                        .monospacedDigit().lineLimit(1).fixedSize()
                }
                Image(systemName: "chevron.right")
                    .font(ZK.fontCaptionBold).foregroundStyle(ZK.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([title, subtitle, value].compactMap { $0 }.joined(separator: "，"))
    }
}

/// 纯信息行（不可点击）：版本、状态等如实展示。
private struct ZKInfoRow: View {
    var icon: String? = nil
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var valueColor: Color = ZK.textSecondary
    @Environment(\.zkSettingsQuery) private var settingsQuery
    @Environment(\.zkSettingsLoggedIn) private var settingsLoggedIn
    var body: some View {
        HStack(spacing: 10) {
            if let icon { ZKRowIcon(icon: icon) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                if let subtitle {
                    Text(subtitle).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value).font(ZK.fontSub).foregroundStyle(valueColor)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2).minimumScaleFactor(0.85)
            }
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        .zkSettingsTitleRow(title: title, query: settingsQuery,
                            isLoggedIn: settingsLoggedIn)
    }
}

/// 更多抽屉的 sheet 目的地（无 onNavigate 回调时内嵌展示，保证可用）。
private enum MoreDestination: String, Identifiable {
    case exams, grades, freerooms, settings, notices, search, training, profile
    case report, weather, electricity, lexiaotong, chaoxing
    case customcourses, canvas, sandbox, studytree, courseselection
    case timeline, remindercenter, lexiaotongpay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .exams: return "考试安排"
        case .grades: return "成绩概览"
        case .freerooms: return "空闲教室"
        case .settings: return "设置"
        case .notices: return "通知中心"
        case .search: return "全局搜索"
        case .training: return "学分与培养"
        case .profile: return "个人信息"
        case .report: return "学期报告"
        case .weather: return "天气"
        case .electricity: return "电费"
        case .lexiaotong: return "乐校通"
        case .chaoxing: return "学习通"
        case .customcourses: return "自加课"
        case .canvas: return "画布排课"
        case .sandbox: return "成绩预测沙盘"
        case .studytree: return "培养修读树"
        case .courseselection: return "选课（只读）"
        case .timeline: return "时间轴"
        case .remindercenter: return "提醒中心"
        case .lexiaotongpay: return "乐校通付款码"
        }
    }
}

struct MoreView: View {
    @EnvironmentObject var state: AppState
    @Binding var showLogin: Bool
    /// 组内行真实跳转回调（父级接线）：字符串为 exams / grades / freerooms / settings。
    /// 无回调时考试/成绩/空闲教室/设置用 sheet 内嵌展示，保证入口可用、不假跳转。
    var onNavigate: ((String) -> Void)? = nil
    @State private var sheetDestination: MoreDestination?
    @State private var sheetShowLogin = false
    @StateObject private var locationProvider = LocationProvider()
    @State private var electricityRecords: [ElectricityRecord] = []
    @State private var chaoxingBound = false
    @State private var showChaoxingBind = false
    @State private var signItem: ChaoxingItem?
    @State private var campusNotice: String?

    private var upcomingExams: [Exam] {
        state.exams.filter { $0.date >= Date() }.sorted { $0.date < $1.date }
    }
    private var currentWeek: Int { CourseSchedule.currentWeek() }
    private var semesterWeeks: Int { CourseSchedule.semesterWeeks(courses: state.mergedCourses) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ZK.spacing) {
                avatarHeader
                commonGroup
                chaoxingGroup
                growthGroup
                campusGroup
                settingsGroup
            }
            .padding(ZK.pagePadding)
            .contentWidthLimit()
        }
        .background(ZK.background)
        .refreshable { await state.refresh() }
        .sheet(item: $sheetDestination) { destination in
            NavigationStack {
                Group {
                    switch destination {
                    case .exams: ExamsView(showLogin: $sheetShowLogin)
                    case .grades: GradesView(showLogin: $sheetShowLogin)
                    case .freerooms: FreeRoomsView(showLogin: $sheetShowLogin)
                    case .settings: SettingsView(showLogin: $sheetShowLogin)
                    case .notices:
                        NoticesView(notices: state.notices,
                                    onRefresh: { await state.refreshNotices() },
                                    onMarkRead: { state.markNoticeRead($0) },
                                    bounceEnabled: state.bounceEnabled)
                    case .search:
                        GlobalSearchView(onNavigate: { key in
                            sheetDestination = nil
                            navigate(key)
                        })
                    case .training: TrainingView()
                    case .profile:
                        ProfileView(fields: state.profileFields + state.cetFields,
                                    onRefresh: { await state.refreshProfile() })
                    case .report: SemesterReportView()
                    case .weather:
                        WeatherView(snapshot: state.weather, message: state.weatherMessage,
                                    onRefresh: { await state.refreshWeather(location: locationProvider) })
                    case .electricity:
                        ElectricityView(
                            records: electricityRecords,
                            onSaveManual: { kind, value, room in
                                ElectricityStore.save(ElectricityRecord(
                                    kind: kind, value: value, roomText: room,
                                    updatedAt: Date(), source: "手动记录"))
                                electricityRecords = ElectricityStore.records()
                            },
                            onBindLink: { kind, link in
                                _ = ElectricityStore.bindLink(kind: kind, link: link)
                                Task {
                                    do {
                                        _ = try await ElectricityStore.refreshFromBoundLink(kind: kind)
                                        electricityRecords = ElectricityStore.records()
                                        campusNotice = "已绑定并只读刷新；失效时重新粘贴链接"
                                    } catch {
                                        campusNotice = error.localizedDescription
                                    }
                                }
                            },
                            onOpenOfficial: { _ in
                                Task { if await !OfficialJump.openWeChatOfficial() {
                                    UIPasteboard.general.string = "i湖工"
                                    campusNotice = "未能自动打开微信，已复制「i湖工」，请在微信搜索公众号进入官方缴费"
                                } }
                            })
                    case .lexiaotong:
                        LexiaotongView(
                            onOpenWeChatScan: {
                                Task { if await !OfficialJump.openWeChatScan() {
                                    campusNotice = "未能自动打开微信扫一扫，请手动打开微信扫设备码"
                                } }
                            },
                            onOpenAlipayScan: {
                                Task { if await !OfficialJump.openAlipayScan() {
                                    campusNotice = "未能自动打开支付宝扫一扫，请手动打开支付宝扫设备码"
                                } }
                            },
                            onOpenOfficialApp: {
                                Task { if await !OfficialJump.openLexiaotongApp() {
                                    campusNotice = "未检测到乐校通官方 App，请先安装后重试"
                                } }
                            })
                    case .customcourses:
                        CustomCoursesView(academicCourses: state.courses,
                                          store: state.customCourseStore,
                                          hapticsEnabled: state.hapticsEnabled)
                    case .canvas:
                        CanvasScheduleView(academicCourses: state.courses,
                                           store: state.customCourseStore,
                                           hapticsEnabled: state.hapticsEnabled)
                    case .timeline: DayTimelineView()
                    case .remindercenter: ReminderCenterView()
                    case .lexiaotongpay:
                        LexiaotongView(
                            onOpenWeChatScan: {
                                Task { if await !OfficialJump.openWeChatScan() {
                                    campusNotice = "未能自动打开微信扫一扫，请手动打开微信扫设备码"
                                } }
                            },
                            onOpenAlipayScan: {
                                Task { if await !OfficialJump.openAlipayScan() {
                                    campusNotice = "未能自动打开支付宝扫一扫，请手动打开支付宝扫设备码"
                                } }
                            },
                            onOpenOfficialApp: {
                                Task { if await !OfficialJump.openLexiaotongApp() {
                                    campusNotice = "未检测到乐校通官方 App，请先安装后重试"
                                } }
                            },
                            focusPayment: true)
                    case .sandbox: GradeSandboxView()
                    case .studytree: StudyTreeView()
                    case .courseselection: CourseSelectionView()
                    case .chaoxing:
                        ChaoxingView(items: state.chaoxingItems, bound: chaoxingBound,
                                     message: state.chaoxingMessage,
                                     onBind: { showChaoxingBind = true },
                                     onRefresh: { await state.refreshChaoxing() },
                                     onToggleIgnore: { state.toggleChaoxingIgnore($0) },
                                     onManualSign: { signItem = $0 })
                    }
                }
                .navigationTitle(destination.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { sheetDestination = nil }
                    }
                }
            }
            .environmentObject(state)
            // sheet 内再弹登录页（嵌套 sheet），不与父级登录 sheet 抢呈现。
            .sheet(isPresented: $sheetShowLogin) {
                LoginView().environmentObject(state)
            }
        }
        .sheet(isPresented: $showChaoxingBind) {
            ChaoxingBindView { bound in
                chaoxingBound = bound
                if bound { Task { await state.refreshChaoxing() } }
            }
        }
        .sheet(item: $signItem) { item in
            ChaoxingSignView(item: item, location: locationProvider) { message in
                campusNotice = message
                Task { await state.refreshChaoxing() }
            }
        }
        .alert("提示", isPresented: Binding(
            get: { campusNotice != nil },
            set: { if !$0 { campusNotice = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(campusNotice ?? "") }
    }

    private func navigate(_ key: String) {
        // 功能开关关闭时入口隐藏，外部跳转同样拦截并如实提示。
        let gated: [String: Bool] = [
            "timeline": state.timelineEnabled,
            "remindercenter": state.reminderCenterEnabled,
            "lexiaotong": state.lexiaotongEnabled,
            "lexiaotongpay": state.lexiaotongEnabled
        ]
        if let enabled = gated[key], !enabled {
            campusNotice = "该功能已在设置中关闭，可在设置里重新开启"
            return
        }
        // 底栏页交父级切 tab；其余功能页走 sheet 原生呈现（HIG）。
        if let onNavigate, ["freerooms", "grades", "schedule", "overview"].contains(key) {
            onNavigate(key)
        } else if let destination = MoreDestination(rawValue: key) {
            if destination == .electricity { electricityRecords = ElectricityStore.records() }
            if destination == .chaoxing {
                chaoxingBound = ChaoxingService.shared.isBound
            }
            if destination == .profile, state.profileFields.isEmpty {
                Task { await state.refreshProfile() }
            }
            if destination == .notices {
                Task { await state.refreshNotices() }
            }
            sheetDestination = destination
        }
    }

    private var avatarHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [ZK.primary, ZK.primaryDark],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                Image(systemName: state.isLoggedIn ? "graduationcap.fill" : "person.fill")
                    .font(ZK.fontPageTitle).foregroundStyle(.white)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(state.isLoggedIn
                     ? (state.username.isEmpty ? "已登录教务" : state.username)
                     : "未登录教务")
                    .font(ZK.fontCardTitle).foregroundStyle(ZK.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 5) {
                    Circle()
                        .fill(state.isLoggedIn ? ZK.success : ZK.textSecondary)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(loginStatusText)
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if !state.isLoggedIn && state.hasSavedCredentials {
                    // 退出只清登录态、凭据保留（G4），如实告知可解锁登录。
                    Text("已保留登录凭据，可在登录页用\(BiometricAuth.kindName)或设备密码解锁登录")
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 8)
            if state.isLoggedIn {
                Button {
                    Task { await state.refresh() }
                } label: {
                    Group {
                        if state.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise").foregroundStyle(ZK.primary)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(ZK.primary.opacity(0.12), in: Circle())
                }
                .disabled(state.isLoading)
                .accessibilityLabel("刷新教务数据")
            } else {
                Button("登录教务") { showLogin = true }
                    .buttonStyle(.borderedProminent)
                    .tint(ZK.primary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .zkCard()
        .accessibilityElement(children: .contain)
    }

    private var loginStatusText: String {
        if state.isLoggedIn {
            if let updatedAt = state.updatedAt {
                return "已登录 · 更新于 \(ZKDateFormat.time(updatedAt))"
            }
            return "已登录 · 尚未更新"
        }
        return "登录后查看课表、成绩与考试"
    }

    private var commonGroup: some View {
        ZKGroupCard(title: "常用") {
            ZKNavRow(icon: "doc.text",
                     title: "考试安排",
                     subtitle: examsSubtitle,
                     value: state.isLoggedIn ? "\(upcomingExams.count) 场" : nil) {
                navigate("exams")
            }
            ZKRowDivider()
            ZKNavRow(icon: "building.2",
                     title: "空闲教室",
                     subtitle: freeRoomsSubtitle,
                     value: state.isLoggedIn ? "\(state.freeRooms.count) 间" : nil) {
                navigate("freerooms")
            }
            ZKRowDivider()
            ZKNavRow(icon: "bell", title: "通知中心",
                     subtitle: "教务通知全量与变动留档",
                     value: state.unreadNoticeCount > 0 ? "\(state.unreadNoticeCount) 未读" : nil) {
                navigate("notices")
            }
            if state.timelineEnabled {
                ZKRowDivider()
                ZKNavRow(icon: "calendar.badge.clock", title: "时间轴",
                         subtitle: "课程、考试与作业截止聚合") {
                    navigate("timeline")
                }
            }
            if state.reminderCenterEnabled {
                ZKRowDivider()
                ZKNavRow(icon: "bell.badge", title: "提醒中心",
                         subtitle: "本地提醒排程与开关") {
                    navigate("remindercenter")
                }
            }
            ZKRowDivider()
            ZKNavRow(icon: "magnifyingglass", title: "全局搜索",
                     subtitle: "搜课程、成绩、考试与功能") {
                navigate("search")
            }
            ZKRowDivider()
            ZKNavRow(icon: "person.crop.circle", title: "个人信息",
                     subtitle: "学籍信息与自测") {
                navigate("profile")
            }
        }
    }

    private var examsSubtitle: String {
        guard state.isLoggedIn else { return "登录后查看考试倒计时与座位号" }
        guard let exam = upcomingExams.first else { return "暂无未考考试" }
        return "最近一场 \(ZKDateFormat.countdownText(for: exam)) · \(exam.courseName)"
    }

    private var freeRoomsSubtitle: String {
        guard state.isLoggedIn else { return "登录后查看今日空闲教室" }
        if state.freeRooms.isEmpty { return "暂无数据，下拉刷新后查看" }
        return "今日节次空闲，按教学楼查看"
    }

    private var chaoxingGroup: some View {
        ZKGroupCard(title: "学习通") {
            if state.chaoxingEnabled {
                ZKNavRow(icon: "list.clipboard", title: "学习通",
                         subtitle: "作业/考试/通知只读 · 手动签到",
                         value: state.chaoxingItems.isEmpty ? nil : "\(state.chaoxingItems.count) 条") {
                    navigate("chaoxing")
                }
            } else {
                ZKInfoRow(icon: "list.clipboard", title: "学习通",
                          subtitle: "已在设置中关闭", value: "已关闭")
            }
        }
    }

    private var growthGroup: some View {
        ZKGroupCard(title: "成长与工具") {
            ZKNavRow(icon: "chart.bar",
                     title: "成绩概览",
                     subtitle: gradesSubtitle) {
                navigate("grades")
            }
            ZKRowDivider()
            ZKNavRow(icon: "graduationcap", title: "学分与培养",
                     subtitle: "完成情况、预警与学期趋势") {
                navigate("training")
            }
            ZKRowDivider()
            ZKNavRow(icon: "doc.text", title: "学期报告",
                     subtitle: "汇总可复制分享") {
                navigate("report")
            }
            if state.customCourseEnabled {
                ZKRowDivider()
                ZKNavRow(icon: "calendar.badge.plus", title: "自加课",
                         subtitle: "合并进课表/概览/提醒",
                         value: state.customCourseStore.courses.isEmpty
                             ? nil : "\(state.customCourseStore.courses.count) 门") {
                    navigate("customcourses")
                }
                ZKRowDivider()
                ZKNavRow(icon: "tablecells", title: "画布排课",
                         subtitle: "整周网格点选/拖选节次生成自加课") {
                    navigate("canvas")
                }
            }
            if state.gradePlanEnabled {
                ZKRowDivider()
                ZKNavRow(icon: "chart.line.uptrend.xyaxis", title: "成绩预测沙盘",
                         subtitle: "试算 GPA 与目标分数") {
                    navigate("sandbox")
                }
                ZKRowDivider()
                ZKNavRow(icon: "list.bullet.indent", title: "培养修读树",
                         subtitle: "已通过/在修/未通过与学分缺口") {
                    navigate("studytree")
                }
            }
            if state.courseSelectionEnabled {
                ZKRowDivider()
                ZKNavRow(icon: "checklist", title: "选课（只读）",
                         subtitle: "可选/已选课程 · 正式选课跳教务",
                         value: state.coursePool?.available == true
                             ? "\(state.coursePool?.courses.count ?? 0) 门" : nil) {
                    navigate("courseselection")
                }
            }
            ZKRowDivider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ZKRowIcon(icon: "calendar")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("学期进度").font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                            .lineLimit(1)
                        Text(currentWeek > 0
                             ? "第 \(currentWeek) 周 / 共 \(semesterWeeks) 周"
                             : "当前周未知 / 共 \(semesterWeeks) 周")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 8)
                    if currentWeek > 0 {
                        Text("\(Int((Double(min(currentWeek, semesterWeeks)) / Double(semesterWeeks) * 100).rounded()))%")
                            .font(ZK.fontSubBold).foregroundStyle(ZK.primary)
                            .monospacedDigit()
                    }
                }
                ProgressView(value: Double(min(max(currentWeek, 0), semesterWeeks)), total: Double(semesterWeeks))
                    .tint(ZK.primary)
                    .padding(.leading, 42)
            }
            .padding(.vertical, 7)
            .accessibilityElement(children: .combine)
        }
    }

    private var gradesSubtitle: String {
        guard state.isLoggedIn else { return "登录后查看加权平均与已修学分" }
        guard state.grades.contains(where: { $0.numericScore != nil }) else {
            return state.grades.isEmpty ? "暂无成绩数据" : "暂无数字分成绩"
        }
        let credit = state.grades.reduce(0) { $0 + $1.credit }
        return "加权平均 \(String(format: "%.1f", state.gpa)) · 已修 \(String(format: "%.1f", credit)) 学分"
    }

    private var campusGroup: some View {
        ZKGroupCard(title: "校园服务") {
            if state.weatherEnabled {
                ZKNavRow(icon: "cloud.sun", title: "天气",
                         subtitle: state.weather.map {
                             "\(String(format: "%.0f", $0.temperature))° \($0.conditionText)"
                         } ?? "定位天气与近7日") {
                    navigate("weather")
                }
                ZKRowDivider()
            }
            if state.electricityEnabled {
                ZKNavRow(icon: "bolt", title: "电费",
                         subtitle: "照明/空调只读，充值跳微信官方") {
                    navigate("electricity")
                }
                ZKRowDivider()
            }
            if state.lexiaotongEnabled {
                ZKNavRow(icon: "qrcode", title: "乐校通",
                         subtitle: "微信/支付宝扫设备码，每次扫码") {
                    navigate("lexiaotong")
                }
                ZKRowDivider()
                ZKNavRow(icon: "qrcode.viewfinder", title: "乐校通付款码",
                         subtitle: "跳官方 App 或扫一扫出示，不承诺免扫") {
                    navigate("lexiaotongpay")
                }
            } else {
                ZKInfoRow(icon: "qrcode", title: "乐校通",
                          subtitle: "已在设置中关闭", value: "已关闭")
            }
        }
    }

    private var settingsGroup: some View {
        ZKGroupCard(title: "设置与关于") {
            ZKNavRow(icon: "gearshape",
                     title: "设置",
                     subtitle: "外观、提醒、账号与数据等") {
                navigate("settings")
            }
            ZKRowDivider()
            ZKInfoRow(icon: "info.circle", title: "关于知课",
                      subtitle: "数据直连教务，只保存在本机",
                      value: ZKInfo.versionText)
        }
    }
}

/// 考试独立页：倒计时分组（未考按近远分段、已考单独分段）、座位号、
/// 提前天数设置。showLogin 可选：父级传绑定则用父级登录页，
/// 不传（如 sheet 内嵌）则本页自带登录 sheet，保证两种接法都可用。
struct ExamsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var showLogin: Binding<Bool>? = nil
    @State private var localShowLogin = false
    /// 0 = 未考，1 = 已考。
    @State private var segment = 0

    private var upcomingExams: [Exam] {
        state.exams.filter { $0.date >= Date() }.sorted { $0.date < $1.date }
    }
    private var pastExams: [Exam] {
        state.exams.filter { $0.date < Date() }.sorted { $0.date > $1.date }
    }

    private struct ExamBucket: Identifiable {
        let title: String
        let exams: [Exam]
        var id: String { title }
    }

    /// 未考按倒计时远近分组，组内仍按时间从近到远。
    private var upcomingBuckets: [ExamBucket] {
        let definitions: [(String, (Int) -> Bool)] = [
            ("今天及明天", { $0 <= 1 }),
            ("2-7 天内", { (2...7).contains($0) }),
            ("8-30 天内", { (8...30).contains($0) }),
            ("30 天后", { $0 > 30 })
        ]
        return definitions.compactMap { title, matches in
            let exams = upcomingExams.filter { matches(ZKDateFormat.daysUntil($0.date)) }
            return exams.isEmpty ? nil : ExamBucket(title: title, exams: exams)
        }
    }

    var body: some View {
        Group {
            if !state.isLoggedIn {
                LoginGuideView { requestLogin() }
            } else {
                examsBody
            }
        }
        .sheet(isPresented: $localShowLogin) {
            LoginView().environmentObject(state)
        }
    }

    private func requestLogin() {
        if let showLogin {
            showLogin.wrappedValue = true
        } else {
            localShowLogin = true
        }
    }

    private var examsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ZK.spacing) {
                HStack(spacing: ZK.spacing) {
                    StatCard(title: "未考场次", value: "\(upcomingExams.count) 场")
                    StatCard(title: "最近一场",
                             value: upcomingExams.first.map { ZKDateFormat.countdownText(for: $0) } ?? "暂无")
                    StatCard(title: "已考场次", value: "\(pastExams.count) 场")
                }
                reminderCard
                Picker("考试状态", selection: $segment) {
                    Text("未考 \(upcomingExams.count)").tag(0)
                    Text("已考 \(pastExams.count)").tag(1)
                }
                .pickerStyle(.segmented)
                if segment == 0 {
                    upcomingList
                } else {
                    pastList
                }
            }
            .padding(ZK.pagePadding)
            .contentWidthLimit()
            .zkAnimation(value: segment, bounceEnabled: state.bounceEnabled,
                         reduceMotion: reduceMotion)
        }
        .background(ZK.background)
        .refreshable { await state.refresh() }
    }

    private var reminderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZKRowIcon(icon: "bell.badge")
                VStack(alignment: .leading, spacing: 2) {
                    Text("考试提醒提前天数").font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                    Text(state.examReminderDays == 0
                         ? "考试当天同一时刻提醒"
                         : "提前 \(state.examReminderDays) 天")
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .monospacedDigit()
                }
                Spacer()
                Stepper("考试提醒提前天数",
                        value: $state.examReminderDays, in: 0...7)
                    .labelsHidden()
                    .accessibilityLabel("考试提醒提前天数，当前提前 \(state.examReminderDays) 天")
            }
            // 如实说明排期条件（与 AppState.rescheduleExamReminders 一致）：
            // 已登录且通知已授权才排本地提醒，未授权只存设置不假装已排。
            Text("改动后自动按新提前天数重排本地考试提醒（最近 10 场，滚动补齐；iOS 通知上限 64 条，课程/考试/作业合计留余量）。需已登录且通知权限已开启；未授权时只保存设置、不排期，可在「设置 → 提醒」申请权限。")
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .zkCard()
    }

    @ViewBuilder
    private var upcomingList: some View {
        if upcomingExams.isEmpty {
            ZKEmptyCard(icon: "doc.text.magnifyingglass",
                        title: "暂无未考考试",
                        subtitle: "教务公布考试安排后会按倒计时分组显示在这里")
        } else {
            ForEach(upcomingBuckets) { bucket in
                ZKSectionHeader(title: bucket.title,
                                trailing: "\(bucket.exams.count) 场")
                ForEach(bucket.exams) { (exam: Exam) in ExamCard(exam: exam) }
            }
        }
    }

    @ViewBuilder
    private var pastList: some View {
        if pastExams.isEmpty {
            ZKEmptyCard(icon: "checkmark.circle",
                        title: "暂无已考考试",
                        subtitle: "考完的考试会按时间从近到远显示在这里")
        } else {
            ForEach(pastExams) { (exam: Exam) in
                ExamCard(exam: exam).opacity(0.75)
            }
        }
    }
}

/// 设置页六分类框架：外观 / 提醒 / 账号与安全 / 教务与数据 /
/// 学习通与校园 / 关于。原 MoreView 的全部真实逻辑（通知权限复核、
/// 教务地址保存、退出保留凭据、解锁登录、提前量重排等）迁入此处，不丢功能。
/// showLogin 可选，口径同 ExamsView。
struct SettingsView: View {
    @EnvironmentObject var state: AppState
    var showLogin: Binding<Bool>? = nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var localShowLogin = false
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var endpointText: String = AcademicEndpoint.customBase ?? ""
    @State private var endpointMessage: String?
    @State private var searchQuery = ""
    @State private var lastLocatedID: String?

    /// 设置搜索进行中（开关开且查询非空）：分组/行按目录过滤、命中行高亮。
    private var isSearchingSettings: Bool {
        state.settingsSearchEnabled
            && SettingsSearchLogic.isSearching(searchQuery)
    }

    private func groupVisible(_ group: String) -> Bool {
        guard state.settingsSearchEnabled else { return true }
        return SettingsSearchLogic.isGroupVisible(
            group: group, query: searchQuery, isLoggedIn: state.isLoggedIn)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: ZK.spacing) {
                    if isSearchingSettings {
                        SettingsSearchSummaryView(
                            query: searchQuery,
                            isLoggedIn: state.isLoggedIn) { id in
                            lastLocatedID = id
                            withAnimation {
                                proxy.scrollTo(id, anchor: .center)
                            }
                        }
                    }
                    if groupVisible("外观") { appearanceGroup }
                    if groupVisible("提醒") { reminderGroup }
                    if groupVisible("账号与安全") { accountGroup }
                    if groupVisible("教务与数据") { dataGroup }
                    if groupVisible("学习通与校园") { chaoxingCampusGroup }
                    if groupVisible("关于") { aboutGroup }
                }
                .padding(ZK.pagePadding)
                .contentWidthLimit()
            }
            .background(ZK.background)
            .refreshable { await state.refresh() }
            .zkSearchable(enabled: state.settingsSearchEnabled,
                          text: $searchQuery,
                          prompt: "搜索设置，如提醒、深色、付款码")
            .environment(\.zkSettingsQuery,
                         state.settingsSearchEnabled ? searchQuery : "")
            .environment(\.zkSettingsLoggedIn, state.isLoggedIn)
            // 首个命中行变化时定位滚动到该行（高亮行即定位目标）。
            .onChange(of: searchQuery) { _, query in
                guard state.settingsSearchEnabled,
                      let first = SettingsSearchLogic.firstMatchID(
                        query: query, isLoggedIn: state.isLoggedIn),
                      first != lastLocatedID else { return }
                lastLocatedID = first
                withAnimation { proxy.scrollTo(first, anchor: .center) }
            }
        }
        .sheet(isPresented: $localShowLogin) {
            LoginView().environmentObject(state)
        }
        .task { notificationStatus = await state.reconcileNotificationPermission() }
        // 回前台复核权限（G9）：从系统设置回来，权限行与提醒开关立即对齐。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { notificationStatus = await state.reconcileNotificationPermission() }
            }
        }
        .onChange(of: state.settingsSearchEnabled) { _, enabled in
            if !enabled { searchQuery = ""; lastLocatedID = nil }
        }
    }

    private func requestLogin() {
        if let showLogin {
            showLogin.wrappedValue = true
        } else {
            localShowLogin = true
        }
    }

    // MARK: 外观

    private var appearanceGroup: some View {
        ZKGroupCard(title: "外观") {
            VStack(alignment: .leading, spacing: 8) {
                Text("深浅模式").font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                Picker("深浅模式", selection: $state.appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("深浅模式")
            }
            .padding(.vertical, 8)
            .zkSettingsRow(id: "appearanceMode", query: searchQuery,
                           isLoggedIn: state.isLoggedIn)
            ZKRowDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("底栏样式").font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                Picker("底栏样式", selection: $state.barStyle) {
                    Text("液态玻璃").tag("glass")
                    Text("毛玻璃").tag("blur")
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("底栏样式")
            }
            .padding(.vertical, 8)
            .zkSettingsRow(id: "barStyle", query: searchQuery,
                           isLoggedIn: state.isLoggedIn)
            ZKRowDivider()
            ZKToggleRow(title: "震动反馈",
                        subtitle: "点击与切换时轻震",
                        isOn: $state.hapticsEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "弹动效果",
                        subtitle: "页面与按钮的弹性过渡",
                        isOn: $state.bounceEnabled)
        }
    }

    // MARK: 提醒

    private var reminderGroup: some View {
        ZKGroupCard(title: "提醒") {
            // 开关状态以服务层结果为准：申请权限被拒时 setClassReminder 不会置为开启，
            // 开关如实保持关闭，不做假开启。
            ZKToggleRow(title: "上课提醒",
                        subtitle: "上课前本地通知提醒",
                        isOn: Binding(
                            get: { state.classReminder },
                            set: { on in Task { await state.setClassReminder(on) } }
                        ))
            ZKRowDivider()
            ZKToggleRow(title: "锁屏/灵动岛上课进度",
                        subtitle: "灵动岛仅 iPhone 14 Pro 及以上机型显示，其余机型与 iPad 在锁屏显示",
                        isOn: $state.liveActivity)
            ZKRowDivider()
            ZKInfoRow(title: "实时活动",
                      value: LiveActivityManager.isEnabledBySystem ? "系统已开启" : "系统已关闭",
                      valueColor: LiveActivityManager.isEnabledBySystem ? ZK.success : ZK.warning)
            if !LiveActivityManager.isEnabledBySystem {
                settingsButton(title: "去系统设置开启实时活动", icon: "gear") {
                    NotificationManager.openSystemSettings()
                }
                .zkSettingsRow(id: "liveActivityStatus", query: searchQuery,
                               isLoggedIn: state.isLoggedIn, scrollID: false)
            }
            ZKRowDivider()
            ZKStepperRow(title: "上课提前提醒",
                         valueText: "提前 \(state.reminderMinutes) 分钟",
                         value: $state.reminderMinutes, range: 0...60, step: 5)
                .onChange(of: state.reminderMinutes) { _, _ in
                    // 提前量变了，已排的提醒要按新提前量重排
                    // （服务层 didSet 也会重排，这里显式再排一次确保生效）。
                    if state.classReminder {
                        Task { await state.rescheduleClassReminders() }
                    }
                }
            ZKRowDivider()
            ZKToggleRow(title: "考试提醒",
                        subtitle: "考试前本地通知提醒，关闭清掉已排考试提醒",
                        isOn: $state.examReminderEnabled)
            ZKRowDivider()
            ZKStepperRow(title: "考试提前提醒",
                         valueText: state.examReminderDays == 0
                             ? "考试当天同一时刻"
                             : "提前 \(state.examReminderDays) 天",
                         value: $state.examReminderDays, range: 0...7, step: 1)
            Text("考试提前天数改动后自动重排本地考试提醒；需已登录且通知权限已开启，未授权时只保存设置、不排期。开启上课提醒时会申请系统通知权限，若被拒绝开关会保持关闭。")
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .zkSettingsRow(id: "examReminder", query: searchQuery,
                               isLoggedIn: state.isLoggedIn, scrollID: false)
            ZKRowDivider()
            ZKToggleRow(title: "提醒中心入口",
                        subtitle: "更多页查看与管理本地提醒排程；关闭只隐藏入口，不关提醒本身",
                        isOn: $state.reminderCenterEnabled)
            ZKRowDivider()
            ZKInfoRow(title: "通知权限",
                      value: NotificationManager.statusText(notificationStatus),
                      valueColor: notificationStatus == .denied ? ZK.warning : ZK.textSecondary)
            if notificationStatus == .denied {
                settingsButton(title: "去系统设置开启通知", icon: "bell") {
                    NotificationManager.openSystemSettings()
                }
                .zkSettingsRow(id: "notificationPermission", query: searchQuery,
                               isLoggedIn: state.isLoggedIn, scrollID: false)
            } else if notificationStatus == .notDetermined {
                settingsButton(title: "申请通知权限", icon: "bell.badge") {
                    Task {
                        _ = await NotificationManager.requestAuthorization()
                        notificationStatus = await state.reconcileNotificationPermission()
                    }
                }
                .zkSettingsRow(id: "notificationPermission", query: searchQuery,
                               isLoggedIn: state.isLoggedIn, scrollID: false)
            }
        }
    }

    // MARK: 账号与安全

    private var accountGroup: some View {
        ZKGroupCard(title: "账号与安全") {
            if state.isLoggedIn {
                ZKInfoRow(icon: "person.crop.circle", title: "学号",
                          subtitle: "已登录教务",
                          value: state.username.isEmpty ? "--" : state.username,
                          valueColor: ZK.textPrimary)
            } else {
                ZKInfoRow(icon: "person.crop.circle", title: "学号",
                          subtitle: "尚未登录教务",
                          value: "未登录")
                settingsButton(title: "登录教务", icon: "arrow.right.circle") {
                    requestLogin()
                }
                .zkSettingsRow(id: "accountID", query: searchQuery,
                               isLoggedIn: state.isLoggedIn, scrollID: false)
                if state.hasSavedCredentials {
                    Text("已保留登录凭据，可在登录页用\(BiometricAuth.kindName)或设备密码解锁登录")
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 6)
                        .zkSettingsRow(id: "accountID", query: searchQuery,
                                       isLoggedIn: state.isLoggedIn,
                                       scrollID: false)
                }
            }
            ZKRowDivider()
            // 解锁登录含设备密码回退（G14）：生物识别不可用但设备密码可用时
            // 仍可解锁；两者皆无才如实显示关闭并禁用，不假装可用。
            ZKToggleRow(title: "解锁登录（\(BiometricAuth.kindName) / 设备密码）",
                        subtitle: biometricSubtitle,
                        isOn: Binding(
                            get: { BiometricAuth.canUnlock && state.biometricLogin },
                            set: { state.biometricLogin = $0 }
                        ),
                        disabled: !BiometricAuth.canUnlock)
            if state.isLoggedIn {
                ZKRowDivider()
                Button(role: .destructive) {
                    state.logout()
                } label: {
                    HStack(spacing: 12) {
                        ZKRowIcon(icon: "rectangle.portrait.and.arrow.right", color: ZK.danger)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("退出登录").font(ZK.fontBody).foregroundStyle(ZK.danger)
                            Text("只清登录态与本机数据，保留登录凭据供下次解锁登录")
                                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出登录，保留登录凭据")
                .zkSettingsRow(id: "logout", query: searchQuery,
                               isLoggedIn: state.isLoggedIn)
            }
        }
    }

    private var biometricSubtitle: String {
        if !BiometricAuth.canUnlock {
            return BiometricAuth.status.message
        } else if !state.hasSavedCredentials {
            return "尚未保存登录凭据，登录一次后才能用\(BiometricAuth.kindName)或设备密码解锁登录。退出登录不会清除凭据。"
        } else if !BiometricAuth.isAvailable {
            return "生物识别暂不可用时，可用设备密码解锁登录。退出登录不会清除凭据。"
        } else {
            return "\(BiometricAuth.kindName)验证失败时可改用设备密码解锁登录。退出登录不会清除凭据。"
        }
    }

    // MARK: 教务与数据

    private var dataGroup: some View {
        ZKGroupCard(title: "教务与数据") {
            VStack(alignment: .leading, spacing: 8) {
                Text("教务地址").font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                TextField("备用地址（留空用默认）", text: $endpointText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                    .foregroundStyle(ZK.textPrimary)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(ZK.cardElevated,
                                in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                    .overlay {
                        RoundedRectangle(cornerRadius: ZK.radiusSmall)
                            .stroke(ZK.separator, lineWidth: 0.5)
                    }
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
                .buttonStyle(.borderedProminent)
                .tint(ZK.primary)
                if let endpointMessage {
                    Text(endpointMessage).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("留空时使用\(AcademicEndpoint.defaultDisplayName)，具体地址不在此展示。学校更换地址时可填新地址（建议 HTTPS 域名）；明文 HTTP 仅默认地址被系统放行，自定义 HTTP 地址可能被系统拦截。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
            .zkSettingsRow(id: "endpoint", query: searchQuery,
                           isLoggedIn: state.isLoggedIn)
            ZKRowDivider()
            ZKToggleRow(title: "自动同步",
                        subtitle: "使用中每 3 分钟同步教务，派生页面/小组件/提醒跟随更新",
                        isOn: $state.autoSyncEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "自加课与画布排课",
                        subtitle: "本地自加课合并进课表/概览/提醒/小组件；关闭只隐藏入口与合并显示，不删数据",
                        isOn: $state.customCourseEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "成绩预测与修读树",
                        subtitle: "预测沙盘试算 GPA、培养修读树看分类缺口；关闭只隐藏入口，不删本地情景",
                        isOn: $state.gradePlanEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "选课（只读）",
                        subtitle: "只读看可选/已选课程，正式选课跳教务官方，不代选不提交；关闭只隐藏入口",
                        isOn: $state.courseSelectionEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "时间轴入口",
                        subtitle: "更多页今日/本周课程、考试与作业截止聚合；关闭只隐藏入口",
                        isOn: $state.timelineEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "设置搜索",
                        subtitle: "设置页顶部搜索过滤并高亮定位设置行",
                        isOn: $state.settingsSearchEnabled)
            ZKRowDivider()
            // 课表增强五项开关（列表视图/学期筛选/笔记/调课标记/颜色自定义，默认开）。
            ScheduleExtrasSettingsRows()
            ZKRowDivider()
            ZKInfoRow(icon: "clock", title: "数据更新于",
                      value: updatedText,
                      valueColor: ZK.textPrimary)
            ZKRowDivider()
            ZKInfoRow(icon: "square.grid.2x2", title: "小组件数据共享",
                      subtitle: "桌面小组件读取的课表共享状态",
                      value: widgetShareText,
                      valueColor: widgetShareColor)
            ZKRowDivider()
            settingsButton(title: state.isLoading ? "刷新中…" : "刷新教务数据",
                           icon: "arrow.clockwise",
                           disabled: !state.isLoggedIn || state.isLoading) {
                Task { await state.refresh() }
            }
            .zkSettingsRow(id: "refreshData", query: searchQuery,
                           isLoggedIn: state.isLoggedIn)
            if !state.isLoggedIn {
                Text("登录后才能刷新教务数据；未登录时不显示本地缓存数据。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .zkSettingsRow(id: "refreshData", query: searchQuery,
                                   isLoggedIn: state.isLoggedIn,
                                   scrollID: false)
            }
        }
    }

    private var updatedText: String {
        guard state.isLoggedIn, let updatedAt = state.updatedAt else { return "尚未更新" }
        return ZKDateFormat.updated(updatedAt)
    }

    private var widgetShareText: String {
        switch state.widgetShareOK {
        case .some(true): return "正常"
        case .some(false): return "失败（签名可能未含 App Group）"
        case .none: return "尚未同步"
        }
    }

    private var widgetShareColor: Color {
        switch state.widgetShareOK {
        case .some(true): return ZK.success
        case .some(false): return ZK.danger
        case .none: return ZK.textSecondary
        }
    }

    // MARK: 学习通与校园

    private var chaoxingCampusGroup: some View {
        ZKGroupCard(title: "学习通与校园") {
            ZKToggleRow(title: "学习通只读同步",
                        subtitle: "作业/考试/通知/课件只读；手动签到本人操作，不自动答题代签",
                        isOn: $state.chaoxingEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "作业截止提醒",
                        subtitle: "提前24小时提醒；已忽略与逾期超14天不提醒",
                        isOn: $state.homeworkReminder)
            ZKRowDivider()
            ZKToggleRow(title: "天气",
                        subtitle: "概览天气卡与详情（定位天气）",
                        isOn: $state.weatherEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "电费只读",
                        subtitle: "照明/空调只读显示，充值跳微信官方",
                        isOn: $state.electricityEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "教务通知中心",
                        subtitle: "铃铛全量通知与变动留档",
                        isOn: $state.noticesEnabled)
            ZKRowDivider()
            ZKToggleRow(title: "教务变动通知",
                        subtitle: "新成绩/调课等变动本地通知（需通知权限）",
                        isOn: $state.changeReminder)
            ZKRowDivider()
            ZKToggleRow(title: "乐校通入口",
                        subtitle: "校园服务乐校通与付款码入口，跳官方完成；关闭隐藏入口",
                        isOn: $state.lexiaotongEnabled)
        }
    }

    // MARK: 关于

    private var aboutGroup: some View {
        ZKGroupCard(title: "关于") {
            ZKToggleRow(title: "检查新版本",
                        subtitle: "发现新版时提示到 SideStore/AltStore 更新（iOS 不能在 App 内覆盖安装）",
                        isOn: $state.updateCheckEnabled)
            ZKRowDivider()
            ZKInfoRow(icon: "info.circle", title: "版本",
                      value: ZKInfo.versionText, valueColor: ZK.textPrimary)
            ZKRowDivider()
            Text("知课 iOS 版与安卓版独立开发；数据直连学校教务系统，只保存在本机，不上传账号密码。")
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
                .zkSettingsRow(id: "aboutText", query: searchQuery,
                               isLoggedIn: state.isLoggedIn)
        }
    }

    private func settingsButton(title: String, icon: String,
                                disabled: Bool = false,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZKRowIcon(icon: icon, color: disabled ? ZK.textSecondary : ZK.primary)
                Text(title).font(ZK.fontBody)
                    .foregroundStyle(disabled ? ZK.textSecondary : ZK.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
    }
}

/// 设置开关行：标题/说明左、开关右同行显示。
private struct ZKToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var disabled: Bool = false
    @Environment(\.zkSettingsQuery) private var settingsQuery
    @Environment(\.zkSettingsLoggedIn) private var settingsLoggedIn
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(ZK.primary)
                .disabled(disabled)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 8)
        .zkSettingsTitleRow(title: title, query: settingsQuery,
                            isLoggedIn: settingsLoggedIn)
    }
}

/// 设置步进器行：标题/当前值左、步进器右同行显示。
private struct ZKStepperRow: View {
    let title: String
    let valueText: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    @Environment(\.zkSettingsQuery) private var settingsQuery
    @Environment(\.zkSettingsLoggedIn) private var settingsLoggedIn
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ZK.fontBody).foregroundStyle(ZK.textPrimary)
                Text(valueText).font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .monospacedDigit()
            }
            Spacer()
            Stepper(title, value: $value, in: range, step: step)
                .labelsHidden()
                .accessibilityLabel("\(title)，\(valueText)")
        }
        .padding(.vertical, 8)
        .zkSettingsTitleRow(title: title, query: settingsQuery,
                            isLoggedIn: settingsLoggedIn)
    }
}

/// 学习通扫码绑定：二维码本人用学习通扫，轮询确认后 cookie 只存 Keychain。
private struct ChaoxingBindView: View {
    let onDone: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var qrImage: UIImage?
    @State private var message = "正在获取二维码…"
    @State private var polling = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let qrImage {
                    Image(uiImage: qrImage).resizable().scaledToFit()
                        .frame(width: 240, height: 240)
                        .accessibilityLabel("学习通登录二维码")
                } else {
                    ProgressView().frame(width: 240, height: 240)
                }
                Text(message).font(ZK.fontSub).foregroundStyle(ZK.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("刷新二维码") { Task { await start() } }
                    .buttonStyle(.bordered).tint(ZK.primary)
                Text("用学习通 App 扫码确认绑定。只读同步作业/通知；不自动答题、代签或刷课。登录态只保存在本机 Keychain。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(ZK.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ZK.background)
            .navigationTitle("绑定学习通")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { polling = false; dismiss() }
                }
            }
            .task { await start() }
            .onDisappear { polling = false }
        }
    }
    private func start() async {
        polling = false
        do {
            let data = try await ChaoxingService.shared.startQRLogin()
            qrImage = UIImage(data: data)
            message = qrImage == nil ? "二维码图片异常，请刷新重试" : "请用学习通扫码确认"
            guard qrImage != nil else { return }
            polling = true
            while polling {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard polling else { return }
                if try await ChaoxingService.shared.pollQRLogin() {
                    polling = false
                    onDone(true)
                    dismiss()
                    return
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// 学习通手动签到：码/手势/验证码本人输入，位置只用真实 GPS，照片本人选/拍；
/// 人脸跳学习通。提交前明确确认，不自动填充、不重试提交。
private struct ChaoxingSignView: View {
    let item: ChaoxingItem
    let location: LocationProvider
    let onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var gesture = ""
    @State private var captcha = ""
    @State private var useLocation = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var submitting = false
    @State private var message: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("签到活动") {
                    LabeledContent("课程", value: item.courseName)
                    LabeledContent("类型", value: item.signKind.isEmpty ? "普通" : item.signKind)
                    if item.signKind.contains("人脸") {
                        Text("人脸签到请到学习通完成，知课不代签。")
                            .foregroundStyle(ZK.warning)
                    }
                }
                Section("本人填写（不自动填充）") {
                    TextField("签到码（无则留空）", text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    TextField("手势（如 12369，无则留空）", text: $gesture)
                        .keyboardType(.numberPad)
                    TextField("验证码令牌（无则留空）", text: $captcha)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    Toggle("附带真实位置", isOn: $useLocation).tint(ZK.primary)
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photoData == nil ? "选择签到照片" : "已选照片（点按更换）",
                              systemImage: "photo")
                    }
                }
                if let message {
                    Section { Text(message).foregroundStyle(ZK.danger)
                        .fixedSize(horizontal: false, vertical: true) }
                }
                Section {
                    Button(submitting ? "提交中…" : "确认手动签到") {
                        Task { await submit() }
                    }
                    .disabled(submitting || item.signKind.contains("人脸"))
                } footer: {
                    Text("每次签到都须本人明确操作；位置只用手机真实 GPS，不伪造不选点。结果未知时不自动重试，请到学习通核对。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(ZK.background)
            .navigationTitle("手动签到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onChange(of: photoItem) { _, newItem in
                Task { photoData = try? await newItem?.loadTransferable(type: Data.self) }
            }
        }
    }
    private func submit() async {
        submitting = true
        defer { submitting = false }
        var latitude: Double?
        var longitude: Double?
        if useLocation {
            guard let coordinate = await location.requestOnce() else {
                message = "未取到真实位置，请开启定位后重试，或到学习通签到"
                return
            }
            latitude = coordinate.latitude
            longitude = coordinate.longitude
        }
        do {
            let result = try await ChaoxingService.shared.manualSign(
                item: item, code: code.trimmingCharacters(in: .whitespaces),
                gesture: gesture.trimmingCharacters(in: .whitespaces),
                captcha: captcha.trimmingCharacters(in: .whitespaces),
                latitude: latitude, longitude: longitude, photoData: photoData)
            onDone(result)
            dismiss()
        } catch {
            message = error.localizedDescription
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
                            .font(ZK.fontSub).foregroundStyle(ZK.danger)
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
                                        .font(ZK.fontSub)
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
                        if let captchaHint { Text(captchaHint).foregroundStyle(ZK.warning) }
                        if !BiometricAuth.canUnlock {
                            Text(BiometricAuth.status.message)
                        } else if state.hasSavedCredentials && state.biometricLogin {
                            Text("解锁登录先验证\(BiometricAuth.kindName)，失败时可改用设备密码；验证通过后用已保存凭据登录教务。")
                        }
                        Text("账号密码只保存在本机 Keychain，不上传；退出登录不会清除凭据。")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ZK.background)
            .tint(ZK.primary)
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
