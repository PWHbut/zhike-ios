import SwiftUI
import UIKit
import UserNotifications

// MARK: - 更多页补齐：时间轴 / 提醒中心 / 设置搜索 / 乐校通付款码入口
// 纯逻辑（TimelineBuilder / ReminderCenterLogic / SettingsSearchLogic /
// LexiaotongPaymentCopy）只依赖 Foundation + 本地模型，可单测；
// 视图只聚合本地数据（合并课表 / 教务考试 / 学习通作业 / 本地通知排程），
// 不新增网络请求。乐校通守边界：不碰账号、余额、蓝牙与支付，不承诺免扫。

// MARK: - 时间轴纯逻辑

enum TimelineScope: String, CaseIterable, Identifiable {
    case today
    case week
    var id: String { rawValue }
    var title: String { self == .today ? "今日" : "本周" }
}

enum TimelineKind: String, CaseIterable, Identifiable {
    case course
    case exam
    case homework
    var id: String { rawValue }
    var title: String {
        switch self {
        case .course: return "课程"
        case .exam: return "考试"
        case .homework: return "作业"
        }
    }
    var icon: String {
        switch self {
        case .course: return "book.fill"
        case .exam: return "doc.text.fill"
        case .homework: return "list.clipboard.fill"
        }
    }
    /// 同一时刻排序：考试最靠前，其次课程、作业截止。
    var sortOrder: Int {
        switch self {
        case .exam: return 0
        case .course: return 1
        case .homework: return 2
        }
    }
}

struct DayTimelineEntry: Identifiable, Equatable {
    var id: String
    var kind: TimelineKind
    var title: String
    var subtitle: String
    /// 课程开始 / 考试开始 / 作业截止时刻。
    var date: Date
    /// 课程下课时刻；考试与作业为 nil。
    var endDate: Date? = nil
}

enum TimelineBuilder {
    /// 本周周一 00:00（应用内 weekday 1=周一 ... 7=周日）。
    static func monday(of date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        let offset = CourseSchedule.appWeekday(for: date, calendar: calendar) - 1
        return calendar.date(byAdding: .day, value: -offset, to: start) ?? start
    }

    /// 范围 [start, end)：今日为自然日，本周为周一至下周一（整周，含已过天）。
    static func range(scope: TimelineScope, now: Date,
                      calendar: Calendar = .current) -> (start: Date, end: Date) {
        switch scope {
        case .today:
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return (start, end)
        case .week:
            let start = monday(of: now, calendar: calendar)
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
            return (start, end)
        }
    }

    /// 聚合本地数据：合并课表（自加课标注来源）+ 教务考试 + 学习通作业。
    /// 已忽略、已完成的作业不进时间轴（忽略全域跳过口径）；无截止的作业
    /// 无法定位时刻，不编造时间、不进时间轴。
    static func build(courses: [Course], exams: [Exam], homework: [ChaoxingItem],
                      scope: TimelineScope, now: Date = Date(),
                      calendar: Calendar = .current) -> [DayTimelineEntry] {
        let bounds = range(scope: scope, now: now, calendar: calendar)
        var entries: [DayTimelineEntry] = []

        let dayCount = scope == .today ? 1 : 7
        for offset in 0..<dayCount {
            guard let day = calendar.date(byAdding: .day, value: offset,
                                          to: bounds.start) else { continue }
            for course in courses
            where CourseSchedule.isActive(course, on: day, calendar: calendar) {
                guard let start = CourseSchedule.startDate(
                        for: course, onDayContaining: day, calendar: calendar)
                else { continue }
                var parts = ["第\(course.startPeriod)-\(course.endPeriod)节"]
                if CustomCourse.isCustomID(course.id) { parts.append("自加") }
                if !course.room.isEmpty { parts.append(course.room) }
                if !course.teacher.isEmpty { parts.append(course.teacher) }
                entries.append(DayTimelineEntry(
                    id: "course-\(course.id)-\(Int(start.timeIntervalSince1970))",
                    kind: .course, title: course.name,
                    subtitle: parts.joined(separator: " · "),
                    date: start,
                    endDate: CourseSchedule.endDate(
                        for: course, onDayContaining: day, calendar: calendar)))
            }
        }

        for exam in exams where exam.date >= bounds.start && exam.date < bounds.end {
            var parts: [String] = []
            if !exam.room.isEmpty { parts.append(exam.room) }
            parts.append(exam.seat.isEmpty ? "座位号未公布" : "座位 \(exam.seat)")
            entries.append(DayTimelineEntry(
                id: "exam-\(exam.id)", kind: .exam, title: exam.courseName,
                subtitle: parts.joined(separator: " · "), date: exam.date))
        }

        for item in homework {
            guard item.kind.contains("作业"), !item.ignored,
                  item.status != "已完成",
                  let deadline = item.deadline,
                  deadline >= bounds.start, deadline < bounds.end else { continue }
            var parts: [String] = []
            if !item.courseName.isEmpty { parts.append(item.courseName) }
            if !item.status.isEmpty { parts.append(item.status) }
            entries.append(DayTimelineEntry(
                id: "homework-\(item.id)", kind: .homework, title: item.title,
                subtitle: parts.joined(separator: " · "), date: deadline))
        }

        var seen = Set<String>()
        return entries
            .filter { seen.insert($0.id).inserted }
            .sorted {
                if $0.date != $1.date { return $0.date < $1.date }
                if $0.kind.sortOrder != $1.kind.sortOrder {
                    return $0.kind.sortOrder < $1.kind.sortOrder
                }
                return $0.title < $1.title
            }
    }

    /// 按自然日分组（本周视图分段），组内保持时间序，组间按日期升序。
    static func dayGroups(entries: [DayTimelineEntry],
                          calendar: Calendar = .current)
        -> [(day: Date, entries: [DayTimelineEntry])] {
        var order: [Date] = []
        var grouped: [Date: [DayTimelineEntry]] = [:]
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            if grouped[day] == nil { order.append(day) }
            grouped[day, default: []].append(entry)
        }
        return order.sorted().map { (day: $0, entries: grouped[$0] ?? []) }
    }

    /// 状态文案：课程进行中/已结束，作业已逾期；未到时刻返回 nil 不打扰。
    static func statusText(entry: DayTimelineEntry, now: Date) -> String? {
        switch entry.kind {
        case .course:
            if let end = entry.endDate, entry.date <= now, now < end {
                return "进行中"
            }
            if let end = entry.endDate, now >= end { return "已结束" }
            return nil
        case .exam:
            return now >= entry.date ? "已开始/已考" : nil
        case .homework:
            return now > entry.date ? "已逾期" : nil
        }
    }

    static func isPast(entry: DayTimelineEntry, now: Date) -> Bool {
        if let end = entry.endDate { return now >= end }
        return now > entry.date
    }
}

// MARK: - 提醒中心纯逻辑

enum ReminderKind: String, CaseIterable, Identifiable {
    case classReminder
    case exam
    case homework
    case change
    case other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classReminder: return "上课提醒"
        case .exam: return "考试提醒"
        case .homework: return "作业截止提醒"
        case .change: return "教务变动通知"
        case .other: return "其他本地提醒"
        }
    }
    var icon: String {
        switch self {
        case .classReminder: return "book.fill"
        case .exam: return "doc.text.fill"
        case .homework: return "list.clipboard.fill"
        case .change: return "arrow.triangle.2.circlepath"
        case .other: return "bell.fill"
        }
    }
    /// identifier 前缀，与排程方一致：上课 NotificationManager、考试
    /// AppState.examReminderPrefix、作业/变动 AppState 排程处。
    var prefix: String {
        switch self {
        case .classReminder: return "class-"
        case .exam: return "zk.exam."
        case .homework: return "zk.homework."
        case .change: return "zk.change."
        case .other: return ""
        }
    }
    /// 是否为提醒中心可批量管理的已知分类（other 只逐条取消、不批量清）。
    var isManaged: Bool { self != .other }
}

struct PendingReminderInfo: Identifiable, Equatable {
    var identifier: String
    var title: String
    var body: String
    var fireDate: Date?
    var id: String { identifier }
    var kind: ReminderKind { ReminderCenterLogic.kind(forIdentifier: identifier) }
}

enum ReminderCenterLogic {
    static func kind(forIdentifier identifier: String) -> ReminderKind {
        for kind in ReminderKind.allCases where kind.isManaged {
            if identifier.hasPrefix(kind.prefix) { return kind }
        }
        return .other
    }

    /// 按触发时刻升序，无触发时刻的排最后，同刻按标题稳定排序。
    static func sorted(_ infos: [PendingReminderInfo]) -> [PendingReminderInfo] {
        infos.sorted {
            switch ($0.fireDate, $1.fireDate) {
            case let (a?, b?) where a != b: return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.title < $1.title
            }
        }
    }

    /// 按分类分组（分类顺序固定，空组不出现），组内按触发时刻升序。
    static func grouped(_ infos: [PendingReminderInfo])
        -> [(kind: ReminderKind, infos: [PendingReminderInfo])] {
        ReminderKind.allCases.compactMap { kind in
            let list = sorted(infos.filter { $0.kind == kind })
            return list.isEmpty ? nil : (kind: kind, infos: list)
        }
    }

    static func identifiers(kind: ReminderKind,
                            in infos: [PendingReminderInfo]) -> [String] {
        infos.filter { $0.kind == kind }.map { $0.identifier }
    }

    /// 批量取消只动已知分类，不误清未知来源的本地提醒。
    static func managedIdentifiers(in infos: [PendingReminderInfo]) -> [String] {
        infos.filter { $0.kind.isManaged }.map { $0.identifier }
    }

    static func summaryText(count: Int) -> String {
        "已排 \(count) 条 · 预算上限 \(NotificationBudget.totalCap) 条（系统上限 64 条，留余量防超限）"
    }
}

// MARK: - 设置搜索纯逻辑

struct SettingsSearchEntry: Identifiable, Equatable {
    enum Availability: Equatable {
        case always
        case loggedIn
        case loggedOut
    }
    var id: String
    var group: String
    var title: String
    var subtitle: String
    var keywords: String
    var availability: Availability = .always
}

enum SettingsSearchLogic {
    static let groups = ["外观", "提醒", "账号与安全", "教务与数据",
                         "学习通与校园", "关于"]

    /// 设置目录：与 SettingsView 实际行一一对应（标题须与行标题一致，
    /// 行靠标题查目录决定过滤/高亮；解锁登录标题带动态后缀走前缀匹配）。
    static let catalog: [SettingsSearchEntry] = [
        .init(id: "appearanceMode", group: "外观", title: "深浅模式",
              subtitle: "跟随系统 / 浅色 / 深色", keywords: "深色 浅色 黑暗 夜间 主题 外观"),
        .init(id: "barStyle", group: "外观", title: "底栏样式",
              subtitle: "液态玻璃 / 毛玻璃", keywords: "底栏 导航 玻璃 毛玻璃 外观"),
        .init(id: "haptics", group: "外观", title: "震动反馈",
              subtitle: "点击与切换时轻震", keywords: "震动 触感 反馈 外观"),
        .init(id: "bounce", group: "外观", title: "弹动效果",
              subtitle: "页面与按钮的弹性过渡", keywords: "动画 弹性 过渡 外观"),
        .init(id: "classReminder", group: "提醒", title: "上课提醒",
              subtitle: "上课前本地通知提醒", keywords: "上课 通知 提醒 课程"),
        .init(id: "liveActivity", group: "提醒", title: "锁屏/灵动岛上课进度",
              subtitle: "锁屏与灵动岛显示上课进度", keywords: "灵动岛 锁屏 实时活动 提醒"),
        .init(id: "liveActivityStatus", group: "提醒", title: "实时活动",
              subtitle: "系统实时活动开关状态", keywords: "灵动岛 锁屏 系统设置 提醒"),
        .init(id: "reminderMinutes", group: "提醒", title: "上课提前提醒",
              subtitle: "提前多少分钟提醒上课", keywords: "提前 分钟 上课 提醒"),
        .init(id: "examReminder", group: "提醒", title: "考试提醒",
              subtitle: "考试前本地通知提醒", keywords: "考试 通知 提醒"),
        .init(id: "examReminderDays", group: "提醒", title: "考试提前提醒",
              subtitle: "提前多少天提醒考试", keywords: "提前 天 考试 提醒"),
        .init(id: "reminderCenterToggle", group: "提醒", title: "提醒中心入口",
              subtitle: "更多页查看与管理本地提醒排程", keywords: "提醒中心 排程 管理 通知"),
        .init(id: "notificationPermission", group: "提醒", title: "通知权限",
              subtitle: "系统通知授权状态", keywords: "通知 权限 授权 系统设置 提醒"),
        .init(id: "accountID", group: "账号与安全", title: "学号",
              subtitle: "教务登录状态", keywords: "学号 账号 登录 教务 安全"),
        .init(id: "biometric", group: "账号与安全", title: "解锁登录",
              subtitle: "生物识别或设备密码解锁登录",
              keywords: "Face ID 指纹 人脸 解锁 密码 安全 登录"),
        .init(id: "logout", group: "账号与安全", title: "退出登录",
              subtitle: "只清登录态，保留凭据", keywords: "退出 注销 账号 安全",
              availability: .loggedIn),
        .init(id: "endpoint", group: "教务与数据", title: "教务地址",
              subtitle: "备用教务服务器地址", keywords: "地址 服务器 域名 教务 数据"),
        .init(id: "autoSync", group: "教务与数据", title: "自动同步",
              subtitle: "使用中每 3 分钟同步教务", keywords: "同步 刷新 自动 教务 数据"),
        .init(id: "customCourse", group: "教务与数据", title: "自加课与画布排课",
              subtitle: "本地自加课合并进课表", keywords: "自加课 画布 排课 课表 数据"),
        .init(id: "gradePlan", group: "教务与数据", title: "成绩预测与修读树",
              subtitle: "沙盘试算与培养修读树", keywords: "成绩 预测 沙盘 修读树 GPA 数据"),
        .init(id: "courseSelection", group: "教务与数据", title: "选课（只读）",
              subtitle: "只读看可选已选课程，正式选课跳教务官方",
              keywords: "选课 可选 已选 教务 数据"),
        .init(id: "timelineToggle", group: "教务与数据", title: "时间轴入口",
              subtitle: "更多页今日/本周课程考试作业聚合",
              keywords: "时间轴 日程 今日 本周 课程 考试 作业"),
        .init(id: "settingsSearchToggle", group: "教务与数据", title: "设置搜索",
              subtitle: "设置页搜索过滤与高亮定位", keywords: "搜索 设置 查找 定位 高亮"),
        .init(id: "scheduleListView", group: "教务与数据", title: "课表列表视图",
              subtitle: "整周网格与按星期列表切换", keywords: "课表 列表 网格 视图 数据"),
        .init(id: "termFilter", group: "教务与数据", title: "学年学期筛选",
              subtitle: "按成绩学期查看历史学期课程", keywords: "学期 筛选 历史 课表 数据"),
        .init(id: "courseNotes", group: "教务与数据", title: "课程笔记",
              subtitle: "课程详情记笔记，只存本机", keywords: "笔记 课程 详情 数据"),
        .init(id: "rescheduleMark", group: "教务与数据", title: "调课标记",
              subtitle: "课表变化时标记", keywords: "调课 标记 变化 课表 数据"),
        .init(id: "courseColor", group: "教务与数据", title: "课程颜色自定义",
              subtitle: "教务课选色，课表与概览同步", keywords: "颜色 自定义 课程 数据"),
        .init(id: "resetCourseColors", group: "教务与数据",
              title: "恢复全部课程默认颜色",
              subtitle: "恢复后用自适应色", keywords: "颜色 恢复 默认 课程 数据"),
        .init(id: "dataUpdated", group: "教务与数据", title: "数据更新于",
              subtitle: "教务数据最近更新时刻", keywords: "更新 时间 数据 同步"),
        .init(id: "widgetShare", group: "教务与数据", title: "小组件数据共享",
              subtitle: "桌面小组件课表共享状态", keywords: "小组件 桌面 共享 数据"),
        .init(id: "refreshData", group: "教务与数据", title: "刷新教务数据",
              subtitle: "手动同步课表成绩考试", keywords: "刷新 同步 教务 数据"),
        .init(id: "chaoxingSync", group: "学习通与校园", title: "学习通只读同步",
              subtitle: "作业考试通知课件只读", keywords: "学习通 作业 签到 校园"),
        .init(id: "homeworkReminder", group: "学习通与校园", title: "作业截止提醒",
              subtitle: "提前 24 小时提醒作业截止", keywords: "作业 截止 提醒 学习通 校园"),
        .init(id: "weatherToggle", group: "学习通与校园", title: "天气",
              subtitle: "定位天气与近 7 日", keywords: "天气 定位 校园"),
        .init(id: "electricityToggle", group: "学习通与校园", title: "电费只读",
              subtitle: "照明与空调电费只读显示", keywords: "电费 照明 空调 校园"),
        .init(id: "noticesToggle", group: "学习通与校园", title: "教务通知中心",
              subtitle: "铃铛全量通知与变动留档", keywords: "通知中心 铃铛 教务 校园"),
        .init(id: "changeReminder", group: "学习通与校园", title: "教务变动通知",
              subtitle: "新成绩调课等变动本地通知", keywords: "变动 通知 新成绩 调课 校园"),
        .init(id: "lexiaotongToggle", group: "学习通与校园", title: "乐校通入口",
              subtitle: "扫码与付款码入口，跳官方完成",
              keywords: "乐校通 付款码 扫码 支付 校园"),
        .init(id: "updateCheck", group: "关于", title: "检查新版本",
              subtitle: "发现新版时提示更新", keywords: "更新 版本 升级 关于"),
        .init(id: "version", group: "关于", title: "版本",
              subtitle: "当前知课 iOS 版本", keywords: "版本 关于"),
        .init(id: "aboutText", group: "关于", title: "关于知课说明",
              subtitle: "数据直连教务，只保存在本机", keywords: "关于 说明 本机 数据")
    ]

    static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isSearching(_ query: String) -> Bool {
        !normalizedQuery(query).isEmpty
    }

    private static func isAvailable(_ entry: SettingsSearchEntry,
                                    isLoggedIn: Bool) -> Bool {
        switch entry.availability {
        case .always: return true
        case .loggedIn: return isLoggedIn
        case .loggedOut: return !isLoggedIn
        }
    }

    /// 命中：标题/说明/关键词/分组子串命中，或简称子序列命中
    /// （复用全局搜索口径，如「付款码」命中乐校通入口）。
    static func matches(entry: SettingsSearchEntry, query: String) -> Bool {
        let q = normalizedQuery(query)
        guard !q.isEmpty else { return true }
        let haystack = entry.title + entry.subtitle + entry.keywords + entry.group
        return GlobalSearch.matches(haystack, query: q)
    }

    static func matchedEntries(query: String, isLoggedIn: Bool)
        -> [SettingsSearchEntry] {
        guard isSearching(query) else {
            return catalog.filter { isAvailable($0, isLoggedIn: isLoggedIn) }
        }
        return catalog.filter {
            isAvailable($0, isLoggedIn: isLoggedIn) && matches(entry: $0, query: query)
        }
    }

    static func matchedIDs(query: String, isLoggedIn: Bool) -> Set<String> {
        Set(matchedEntries(query: query, isLoggedIn: isLoggedIn).map { $0.id })
    }

    /// 分组是否显示：未搜索全显；搜索时组内有命中行才显，不留空组卡。
    static func isGroupVisible(group: String, query: String,
                               isLoggedIn: Bool) -> Bool {
        guard isSearching(query) else { return true }
        return matchedEntries(query: query, isLoggedIn: isLoggedIn)
            .contains { $0.group == group }
    }

    /// 行是否显示（按目录 id）：未搜索全显；搜索时只显命中行。
    static func isRowVisible(id: String, query: String, isLoggedIn: Bool) -> Bool {
        guard isSearching(query) else { return true }
        return matchedIDs(query: query, isLoggedIn: isLoggedIn).contains(id)
    }

    /// 行标题查目录：精确标题优先，其次目录标题为行标题前缀
    /// （解锁登录带 Face ID 后缀）；查不到返回 nil。
    static func entry(forTitle title: String) -> SettingsSearchEntry? {
        if let exact = catalog.first(where: { $0.title == title }) { return exact }
        return catalog.first { title.hasPrefix($0.title) }
    }

    /// 通用行组件（开关/步进/信息行）靠标题过滤：目录外行搜索时隐藏，
    /// 未搜索时照常显示（更多页等非设置场景查询恒空，不受影响）。
    static func isTitleVisible(title: String, query: String,
                               isLoggedIn: Bool) -> Bool {
        guard isSearching(query) else { return true }
        guard let entry = entry(forTitle: title) else { return false }
        return isAvailable(entry, isLoggedIn: isLoggedIn)
            && matches(entry: entry, query: query)
    }

    static func firstMatchID(query: String, isLoggedIn: Bool) -> String? {
        guard isSearching(query) else { return nil }
        return matchedEntries(query: query, isLoggedIn: isLoggedIn).first?.id
    }

    /// 标题高亮分段：命中子串（不分大小写）标 highlighted，
    /// 无子串命中（如关键词命中）整段不高亮，如实不硬凑。
    static func highlightSegments(title: String, query: String)
        -> [(text: String, highlighted: Bool)] {
        let q = normalizedQuery(query)
        guard !q.isEmpty else { return [(title, false)] }
        var segments: [(text: String, highlighted: Bool)] = []
        var rest = Substring(title)
        while let range = rest.range(of: q, options: .caseInsensitive) {
            if range.lowerBound > rest.startIndex {
                segments.append((String(rest[..<range.lowerBound]), false))
            }
            segments.append((String(rest[range]), true))
            rest = rest[range.upperBound...]
        }
        if segments.isEmpty { return [(title, false)] }
        if !rest.isEmpty { segments.append((String(rest), false)) }
        return segments
    }
}

// MARK: - 设置搜索环境与行修饰（SettingsView 注入，通用行组件读取）

private struct ZKSettingsQueryKey: EnvironmentKey {
    static let defaultValue = ""
}

private struct ZKSettingsLoggedInKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var zkSettingsQuery: String {
        get { self[ZKSettingsQueryKey.self] }
        set { self[ZKSettingsQueryKey.self] = newValue }
    }
    var zkSettingsLoggedIn: Bool {
        get { self[ZKSettingsLoggedInKey.self] }
        set { self[ZKSettingsLoggedInKey.self] = newValue }
    }
}

/// 匹配行高亮：搜索命中行加浅底 + 描边，并挂 id 供定位滚动。
private struct ZKSettingsHighlight: ViewModifier {
    let highlighted: Bool
    let scrollID: String?
    @ViewBuilder
    func body(content: Content) -> some View {
        let decorated = content
            .background {
                if highlighted {
                    RoundedRectangle(cornerRadius: ZK.radiusSmall,
                                     style: .continuous)
                        .fill(ZK.primary.opacity(0.12))
                        .padding(.horizontal, -8)
                        .padding(.vertical, -3)
                }
            }
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: ZK.radiusSmall,
                                     style: .continuous)
                        .strokeBorder(ZK.primary.opacity(0.45), lineWidth: 1)
                        .padding(.horizontal, -8)
                        .padding(.vertical, -3)
                }
            }
        // 只在有定位 id 时挂 id，避免多行共用 nil id 造成身份冲突。
        if let scrollID {
            decorated.id(scrollID)
        } else {
            decorated
        }
    }
}

extension View {
    /// 非通用行区块（选择器/输入框/按钮/说明文案）按目录 id 过滤 + 高亮。
    @ViewBuilder
    func zkSettingsRow(id: String, query: String, isLoggedIn: Bool,
                       scrollID: Bool = true) -> some View {
        if SettingsSearchLogic.isRowVisible(id: id, query: query,
                                            isLoggedIn: isLoggedIn) {
            modifier(ZKSettingsHighlight(
                highlighted: SettingsSearchLogic.isSearching(query),
                scrollID: scrollID ? id : nil))
        }
    }

    /// 通用行组件内部用：按标题过滤 + 高亮（id 取目录条目）。
    @ViewBuilder
    func zkSettingsTitleRow(title: String, query: String,
                            isLoggedIn: Bool) -> some View {
        if SettingsSearchLogic.isTitleVisible(title: title, query: query,
                                              isLoggedIn: isLoggedIn) {
            modifier(ZKSettingsHighlight(
                highlighted: SettingsSearchLogic.isSearching(query),
                scrollID: SettingsSearchLogic.entry(forTitle: title)?.id))
        }
    }

    /// 条件 searchable：设置搜索开关关时不挂搜索栏（开关真实有效）。
    @ViewBuilder
    func zkSearchable(enabled: Bool, text: Binding<String>,
                      prompt: String) -> some View {
        if enabled {
            searchable(text: text,
                       placement: .navigationBarDrawer(displayMode: .always),
                       prompt: prompt)
        } else {
            self
        }
    }
}

/// 搜索结果摘要：命中条数 + 逐条标题（命中子串高亮）+ 所属分组，
/// 点按定位滚动到对应设置行。
struct SettingsSearchSummaryView: View {
    let query: String
    let isLoggedIn: Bool
    let onLocate: (String) -> Void

    private var matched: [SettingsSearchEntry] {
        SettingsSearchLogic.matchedEntries(query: query, isLoggedIn: isLoggedIn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(matched.isEmpty
                 ? "没有找到匹配的设置"
                 : "匹配 \(matched.count) 项，点按定位到设置行")
                .font(ZK.fontSubBold).foregroundStyle(ZK.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if matched.isEmpty {
                Text("可换个关键词试试，例如「提醒」「深色」「付款码」「同步」。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(matched) { entry in
                Button {
                    onLocate(entry.id)
                } label: {
                    HStack(spacing: 8) {
                        highlightedTitle(entry.title)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.group)
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: true, vertical: true)
                        Image(systemName: "chevron.right")
                            .font(ZK.fontCaptionBold)
                            .foregroundStyle(ZK.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(entry.title)，\(entry.group)，点按定位")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .zkCard()
    }

    private func highlightedTitle(_ title: String) -> Text {
        SettingsSearchLogic.highlightSegments(title: title, query: query)
            .reduce(Text("")) { partial, segment in
                partial + Text(segment.text)
                    .font(segment.highlighted ? ZK.fontSubBold : ZK.fontSub)
                    .foregroundColor(segment.highlighted ? ZK.primary : ZK.textPrimary)
            }
    }
}

// MARK: - 乐校通付款码入口（只跳官方，守边界）

/// 付款码文案单一真源：只跳官方 App / 微信支付宝扫一扫，
/// 不生成不保存付款码，不碰账号余额支付，不承诺免扫。
enum LexiaotongPaymentCopy {
    static let banner = "付款码只能在乐校通官方 App 或微信/支付宝官方小程序内出示，知课不生成、不保存付款码。每次使用都要打开官方 App 或用扫一扫扫描设备码，知课不承诺免扫、免打开。"
    static let boundary = "知课不保存乐校通账号，不读取余额，不连接蓝牙，不参与支付，也无法代为出示付款码或操作设备。若未安装对应 App 或扫码失败，请在乐校通官方 App 或小程序内重试。"
    static let steps = [
        "点按「打开乐校通官方 App」，在官方 App 内出示付款码；或点按微信/支付宝扫一扫。",
        "扫码时扫描设备上的乐校通二维码，进入官方小程序后按官方流程出示付款码。",
        "付款在官方 App/小程序内完成；下次使用仍需重新打开官方 App 或重新扫码。"
    ]
}

/// 付款码分区（乐校通页内嵌）：三个官方跳转入口 + 步骤 + 边界说明。
struct LexiaotongPaymentSection: View {
    let onOpenWeChatScan: () -> Void
    let onOpenAlipayScan: () -> Void
    let onOpenOfficialApp: () -> Void

    var body: some View {
        Section("付款码（官方出示）") {
            Label {
                Text(LexiaotongPaymentCopy.banner)
                    .font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "qrcode")
                    .foregroundStyle(ZK.warning)
            }
            Button(action: onOpenOfficialApp) {
                Label("打开乐校通官方 App 出示付款码",
                      systemImage: "arrow.up.forward.app.fill")
            }
            Button(action: onOpenWeChatScan) {
                Label("微信扫一扫（进官方小程序）", systemImage: "qrcode.viewfinder")
            }
            Button(action: onOpenAlipayScan) {
                Label("支付宝扫一扫（进官方小程序）", systemImage: "qrcode.viewfinder")
            }
            ForEach(Array(LexiaotongPaymentCopy.steps.enumerated()),
                    id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(ZK.fontCaptionBold).foregroundStyle(Color.white)
                        .frame(width: 22, height: 22)
                        .background(ZK.primary, in: Circle())
                        .accessibilityHidden(true)
                    Text(step)
                        .font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 2)
                .listRowInsets(EdgeInsets(top: 8, leading: 16,
                                          bottom: 8, trailing: 16))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("第 \(index + 1) 步：\(step)")
            }
            Label {
                Text(LexiaotongPaymentCopy.boundary)
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "info.circle")
                    .foregroundStyle(ZK.textSecondary)
            }
        }
    }
}

// MARK: - 时间轴页

/// 今日/本周课程、考试、作业截止本地聚合（合并课表 + 教务考试 +
/// 学习通作业），只读本地数据，下拉刷新走既有同步。
struct DayTimelineView: View {
    @EnvironmentObject var state: AppState
    @State private var scope: TimelineScope = .today
    @State private var kindFilter: TimelineKind?

    private var allEntries: [DayTimelineEntry] {
        TimelineBuilder.build(
            courses: state.isLoggedIn ? state.mergedCourses : [],
            exams: state.isLoggedIn ? state.exams : [],
            homework: state.chaoxingEnabled ? state.chaoxingItems : [],
            scope: scope)
    }

    private var entries: [DayTimelineEntry] {
        guard let kindFilter else { return allEntries }
        return allEntries.filter { $0.kind == kindFilter }
    }

    var body: some View {
        List {
            Section {
                Picker("范围", selection: $scope) {
                    ForEach(TimelineScope.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("时间轴范围")
                Picker("类型", selection: $kindFilter) {
                    Text("全部").tag(TimelineKind?.none)
                    ForEach(TimelineKind.allCases) { kind in
                        Text(kind.title).tag(TimelineKind?.some(kind))
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("时间轴类型筛选")
                Text(sourceNote)
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if entries.isEmpty {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(emptyTitle)
                                .font(ZK.fontSubBold)
                                .foregroundStyle(ZK.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(emptySubtitle)
                                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(ZK.textSecondary)
                    }
                }
            } else if scope == .today {
                Section("今日 · \(entries.count) 项") {
                    ForEach(entries) { entry in
                        timelineRow(entry)
                    }
                }
            } else {
                ForEach(TimelineBuilder.dayGroups(entries: entries),
                        id: \.day) { group in
                    Section(dayTitle(group.day)) {
                        ForEach(group.entries) { entry in
                            timelineRow(entry)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .environment(\.defaultMinListRowHeight, 40)
        .scrollContentBackground(.hidden)
        .background(ZK.background)
        .refreshable {
            await state.refresh()
            if state.chaoxingEnabled { await state.refreshChaoxing() }
        }
        .navigationTitle("时间轴")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var sourceNote: String {
        var note = "本地聚合：合并课表（含自加课）· 教务考试 · 学习通作业截止（已忽略与已完成不显示）。"
        if !state.isLoggedIn {
            note += "尚未登录教务，课程与考试暂不显示；登录同步后自动补齐。"
        } else if let updatedAt = state.updatedAt {
            note += "教务更新于 \(ZKFormat.time(updatedAt))。"
        }
        if !state.chaoxingEnabled {
            note += "学习通同步已关闭，作业不显示。"
        }
        return note
    }

    private var emptyTitle: String {
        scope == .today ? "今日暂无安排" : "本周暂无安排"
    }

    private var emptySubtitle: String {
        if !state.isLoggedIn {
            return "登录教务并同步学习通后，这里按时间聚合课程、考试与作业截止。"
        }
        return "当前筛选下没有课程、考试或作业截止；下拉可刷新本地数据。"
    }

    private func dayTitle(_ day: Date) -> String {
        let today = Calendar.current.isDateInToday(day) ? " · 今天" : ""
        return "\(ZKFormat.date(day))\(today)"
    }

    private func kindColor(_ kind: TimelineKind) -> Color {
        switch kind {
        case .course: return ZK.primary
        case .exam: return ZK.danger
        case .homework: return ZK.warning
        }
    }

    @ViewBuilder
    private func timelineRow(_ entry: DayTimelineEntry) -> some View {
        let now = Date()
        let status = TimelineBuilder.statusText(entry: entry, now: now)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(ZKFormat.time(entry.date))
                    .font(ZK.fontSubBold).monospacedDigit()
                    .foregroundStyle(ZK.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let end = entry.endDate {
                    Text(ZKFormat.time(end))
                        .font(ZK.fontCaption).monospacedDigit()
                        .foregroundStyle(ZK.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else if entry.kind == .homework {
                    Text("截止")
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                }
            }
            .frame(width: 54, alignment: .trailing)
            Image(systemName: entry.kind.icon)
                .font(ZK.fontBody).foregroundStyle(kindColor(entry.kind))
                .frame(width: 32, height: 32)
                .background(kindColor(entry.kind).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: ZK.radiusSmall))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(ZK.fontBodyBold).foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(entry.kind.title)
                        .font(ZK.fontMicroBold)
                        .foregroundStyle(kindColor(entry.kind))
                        .lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(kindColor(entry.kind).opacity(0.14),
                                    in: Capsule())
                        .fixedSize()
                    if let status {
                        Text(status)
                            .font(ZK.fontMicroBold)
                            .foregroundStyle(status == "进行中"
                                             ? ZK.success : ZK.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .opacity(TimelineBuilder.isPast(entry: entry, now: now) ? 0.55 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(ZKFormat.dateTime(entry.date))，\(entry.kind.title)，\(entry.title)，\(entry.subtitle)\(status.map { "，\($0)" } ?? "")")
    }
}

// MARK: - 提醒中心页

/// 查看与管理本地提醒：开关状态（与设置同源）、已排程列表（按分类）、
/// 逐条/按类/批量取消、按当前开关与提前量重新排程。
/// 逐条取消只取消这一次排程，下次同步重排时开关仍开的提醒会重新排上，
/// 页面如实说明，不假装永久关闭单条。
struct ReminderCenterView: View {
    @EnvironmentObject var state: AppState
    @State private var pending: [PendingReminderInfo] = []
    @State private var permission: UNAuthorizationStatus = .notDetermined
    @State private var message: String?
    @State private var confirmCancelManaged = false
    @State private var confirmCancelKind: ReminderKind?
    @State private var isWorking = false

    var body: some View {
        List {
            permissionSection
            switchesSection
            scheduleSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .environment(\.defaultMinListRowHeight, 40)
        .scrollContentBackground(.hidden)
        .background(ZK.background)
        .refreshable { await loadPending() }
        .task { await loadPending() }
        .navigationTitle("提醒中心")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("取消全部已知分类提醒？",
                            isPresented: $confirmCancelManaged,
                            titleVisibility: .visible) {
            Button("取消全部", role: .destructive) {
                Task { await cancelManaged() }
            }
            Button("保留", role: .cancel) {}
        } message: {
            Text("只取消上课、考试、作业与教务变动四类已排提醒，不动其他本地提醒。开关仍开启的类别会在下次同步重排时重新排上；要长期关闭请关对应开关。")
        }
        .confirmationDialog(
            "取消\(confirmCancelKind?.title ?? "")已排提醒？",
            isPresented: Binding(
                get: { confirmCancelKind != nil },
                set: { if !$0 { confirmCancelKind = nil } }),
            titleVisibility: .visible) {
            Button("取消这一类", role: .destructive) {
                if let kind = confirmCancelKind {
                    Task { await cancelKind(kind) }
                }
                confirmCancelKind = nil
            }
            Button("保留", role: .cancel) { confirmCancelKind = nil }
        } message: {
            Text("只取消当前已排的这一类提醒；开关仍开启时，下次同步重排会重新排上。")
        }
    }

    private var permissionSection: some View {
        Section("通知权限") {
            HStack(spacing: 12) {
                Label("通知权限", systemImage: "bell")
                    .layoutPriority(1)
                Text(NotificationManager.statusText(permission))
                    .foregroundStyle(permission == .denied
                                     ? ZK.warning : ZK.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
            if permission == .denied {
                Button {
                    NotificationManager.openSystemSettings()
                } label: {
                    Label("去系统设置开启通知", systemImage: "gear")
                }
            } else if permission == .notDetermined {
                Button {
                    Task {
                        _ = await NotificationManager.requestAuthorization()
                        permission = await state.reconcileNotificationPermission()
                        await loadPending()
                    }
                } label: {
                    Label("申请通知权限", systemImage: "bell.badge")
                }
            }
            Text(ReminderCenterLogic.summaryText(count: pending.count))
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if pending.count > NotificationBudget.totalCap {
                Text("已排条数超过预算上限，下次重排会按预算滚动收敛到最近一批。")
                    .font(ZK.fontCaption).foregroundStyle(ZK.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message)
                    .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var switchesSection: some View {
        Section("提醒开关（与设置同源）") {
            Toggle(isOn: Binding(
                get: { state.classReminder },
                set: { on in
                    Task {
                        await state.setClassReminder(on)
                        await loadPending()
                    }
                })) {
                Label("上课提醒", systemImage: "book.fill")
            }
            .tint(ZK.primary)
            Stepper(value: $state.reminderMinutes, in: 0...60, step: 5) {
                Label("上课提前 \(state.reminderMinutes) 分钟",
                      systemImage: "clock")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onChange(of: state.reminderMinutes) { _, _ in
                Task { await loadPendingAfterReschedule() }
            }
            Toggle(isOn: Binding(
                get: { state.examReminderEnabled },
                set: { on in
                    state.examReminderEnabled = on
                    Task {
                        await state.rescheduleExamReminders()
                        await loadPending()
                    }
                })) {
                Label("考试提醒", systemImage: "doc.text.fill")
            }
            .tint(ZK.primary)
            Stepper(value: $state.examReminderDays, in: 0...7, step: 1) {
                Label(state.examReminderDays == 0
                      ? "考试当天同一时刻提醒"
                      : "考试提前 \(state.examReminderDays) 天",
                      systemImage: "calendar")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onChange(of: state.examReminderDays) { _, _ in
                Task { await loadPendingAfterReschedule() }
            }
            Toggle(isOn: Binding(
                get: { state.homeworkReminder },
                set: { on in
                    state.homeworkReminder = on
                    Task {
                        await state.rescheduleHomeworkReminders()
                        await loadPending()
                    }
                })) {
                Label("作业截止提醒（提前 24 小时）",
                      systemImage: "list.clipboard.fill")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(ZK.primary)
            Toggle(isOn: $state.changeReminder) {
                Label("教务变动通知", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(ZK.primary)
            Text("作业已忽略或逾期超 14 天不排；考试只排最近 \(NotificationBudget.examCap) 场、上课只排未来 7 天最近 \(NotificationBudget.classCap) 节，同步后滚动补齐。未授权时开关如实保持关闭或只保存设置不排期。")
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        Section("已排程提醒") {
            Button {
                Task { await rescheduleAll() }
            } label: {
                Label(isWorking ? "重新排程中…" : "按当前开关重新排程",
                      systemImage: "arrow.clockwise")
            }
            .disabled(isWorking)
            if !ReminderCenterLogic.managedIdentifiers(in: pending).isEmpty {
                Button(role: .destructive) {
                    confirmCancelManaged = true
                } label: {
                    Label("取消全部已知分类提醒", systemImage: "bell.slash")
                }
            }
            Text("逐条取消只取消这一次排程；对应开关仍开启时，下次同步重排会重新排上。要长期关闭某一类，请关上方对应开关。")
                .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if pending.isEmpty {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("暂无已排程提醒")
                            .font(ZK.fontSubBold)
                            .foregroundStyle(ZK.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(emptyScheduleNote)
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: "bell.slash")
                        .foregroundStyle(ZK.textSecondary)
                }
            }
        } else {
            ForEach(ReminderCenterLogic.grouped(pending),
                    id: \.kind) { group in
                Section {
                    ForEach(group.infos) { info in
                        pendingRow(info)
                    }
                } header: {
                    HStack(spacing: 12) {
                        Text("\(group.kind.title) · \(group.infos.count) 条")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if group.kind.isManaged {
                            Button("取消这一类") {
                                confirmCancelKind = group.kind
                            }
                            .font(ZK.fontCaption)
                            .fixedSize()
                        }
                    }
                }
            }
        }
    }

    private var emptyScheduleNote: String {
        if state.screenshotPage != nil {
            return "演示模式不读取真实通知中心。"
        }
        if !NotificationManager.isAuthorized(permission) {
            return "通知未授权时不排期；开启权限并打开对应开关后，这里会列出已排提醒。"
        }
        if !state.isLoggedIn {
            return "尚未登录教务，课程与考试提醒未排；登录同步后自动排程。"
        }
        return "对应开关开启且有未来课程、考试或作业截止时，这里会列出已排提醒。"
    }

    @ViewBuilder
    private func pendingRow(_ info: PendingReminderInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: info.kind.icon)
                .foregroundStyle(ZK.primary)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title.isEmpty ? info.kind.title : info.title)
                    .font(ZK.fontSub).foregroundStyle(ZK.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if !info.body.isEmpty {
                    Text(info.body)
                        .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(info.fireDate.map { "触发于 \(ZKFormat.dateTime($0))" }
                     ?? "触发时刻未知")
                    .font(ZK.fontCaption).monospacedDigit()
                    .foregroundStyle(ZK.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(role: .destructive) {
                Task { await cancelOne(info) }
            } label: {
                Image(systemName: "trash")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消这条提醒：\(info.title)")
        }
        .padding(.vertical, 2)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await cancelOne(info) }
            } label: {
                Label("取消", systemImage: "trash")
            }
        }
    }

    // MARK: 排程读写（只碰本机通知中心）

    private func loadPending() async {
        permission = await NotificationManager.authorizationStatus()
        guard state.screenshotPage == nil else {
            pending = []
            return
        }
        let requests = await UNUserNotificationCenter.current()
            .pendingNotificationRequests()
        pending = ReminderCenterLogic.sorted(requests.map { request in
            let fire = (request.trigger as? UNCalendarNotificationTrigger)?
                .nextTriggerDate()
                ?? (request.trigger as? UNTimeIntervalNotificationTrigger)?
                .nextTriggerDate()
            return PendingReminderInfo(
                identifier: request.identifier,
                title: request.content.title,
                body: request.content.body,
                fireDate: fire)
        })
    }

    /// 步进器改提前量后服务层异步重排，稍等再回读，避免读到重排前列表。
    private func loadPendingAfterReschedule() async {
        try? await Task.sleep(nanoseconds: 400_000_000)
        await loadPending()
    }

    private func cancelOne(_ info: PendingReminderInfo) async {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [info.identifier])
        message = "已取消这条提醒；对应开关仍开启时，下次同步重排会重新排上。"
        await loadPending()
    }

    private func cancelKind(_ kind: ReminderKind) async {
        let ids = ReminderCenterLogic.identifiers(kind: kind, in: pending)
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ids)
        message = "已取消\(kind.title) \(ids.count) 条已排提醒；开关仍开启时下次重排会重新排上。"
        await loadPending()
    }

    private func cancelManaged() async {
        let ids = ReminderCenterLogic.managedIdentifiers(in: pending)
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ids)
        message = "已取消 \(ids.count) 条已知分类提醒；开关仍开启的类别下次重排会重新排上。"
        await loadPending()
    }

    private func rescheduleAll() async {
        guard !isWorking else { return }
        isWorking = true
        await state.rescheduleClassReminders()
        await state.rescheduleExamReminders()
        await state.rescheduleHomeworkReminders()
        isWorking = false
        await loadPending()
        message = "已按当前开关与提前量重新排程，当前已排 \(pending.count) 条。"
    }
}
