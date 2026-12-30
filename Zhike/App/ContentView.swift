import SwiftUI
import UIKit
import UserNotifications

enum Tab: Int, CaseIterable, Hashable {
    case overview, schedule, freeRooms, grades, more
    var title: String {
        switch self {
        case .overview: return "概览"
        case .schedule: return "课表"
        case .freeRooms: return "空闲教室"
        case .grades: return "成绩"
        case .more: return "更多"
        }
    }
    func icon(selected: Bool) -> String {
        switch self {
        case .overview: return selected ? "house.fill" : "house"
        case .schedule: return "calendar"
        case .freeRooms: return selected ? "building.2.fill" : "building.2"
        case .grades: return selected ? "chart.bar.fill" : "chart.bar"
        case .more: return selected ? "ellipsis.circle.fill" : "ellipsis.circle"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var tab: Tab
    @State private var showLogin: Bool

    init() {
        // 截图模式按指定页面打开（登录页为概览 + 登录 sheet）；正常启动概览页。
        let page = ScreenshotPage.current
        let initialTab: Tab
        switch page {
        case .schedule: initialTab = .schedule
        case .freeRooms: initialTab = .freeRooms
        case .grades: initialTab = .grades
        case .more: initialTab = .more
        case .login, .overview, nil: initialTab = .overview
        }
        _tab = State(initialValue: initialTab)
        _showLogin = State(initialValue: page == .login)
    }
    @State private var showNotifications = false
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var refreshTapCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// iPad 全屏/横屏为 regular 走侧边栏；分屏变窄或 iPhone 为 compact 走胶囊底栏，
    /// 随窗口尺寸自动切换，不做 iPhone 界面放大。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic

    /// 「更新于」只在已登录时显示（S2：未登录不渲染缓存相关信息）。
    private var visibleUpdatedAt: Date? { state.isLoggedIn ? state.updatedAt : nil }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                splitView
            } else {
                compactView
            }
        }
        .sensoryFeedback(.selection, trigger: tab)
        .sensoryFeedback(.impact(weight: .light), trigger: refreshTapCount)
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showNotifications) { notificationSheet }
        // 启动即复核通知权限（G9）：权限已被系统关闭则提醒开关回弹。
        .task { await refreshNotificationStatus() }
        // 回前台复核（G9）：从系统设置改完通知权限回来，铃铛与开关立即对齐。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshNotificationStatus() }
            }
        }
        // 会话失效（G5）：AppState 置位即弹登录页，弹出后复位避免重复触发。
        .onChange(of: state.showLoginPrompt) { _, prompt in
            if prompt {
                showLogin = true
                state.showLoginPrompt = false
            }
        }
        // 登录 sheet 呈现时不叠父视图 alert（S3，iOS 上叠加呈现不可靠）；
        // 登录类错误已改走登录页内联提示，此处只兜登录页外的错误。
        .alert("提示", isPresented: Binding(
            get: { state.errorMessage != nil && !showLogin },
            set: { if !$0 { state.errorMessage = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(state.errorMessage ?? "") }
    }

    /// compact（iPhone / iPad 窄分屏）：保持原有顶栏 + 悬浮胶囊底栏。
    private var compactView: some View {
        VStack(spacing: 0) {
            topBar
            page
        }
        // 底栏走 safeAreaInset 占位，内容区自动避让，不再靠各页底部 padding 硬凑。
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
    }

    /// regular（iPad 全屏/宽分屏）：NavigationSplitView 五栏侧边栏 + 详情。
    /// .automatic 让系统决定竖屏时侧边栏是并排还是浮层（带系统切换按钮），
    /// 横竖屏旋转与分屏拖拽都会自动重排。
    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: Binding<Tab?>(
                get: { tab },
                set: { if let newTab = $0 { tab = newTab } }
            )) {
                Section {
                    ForEach(Tab.allCases, id: \.self) { item in
                        Label(item.title, systemImage: item.icon(selected: tab == item))
                            .tag(item)
                    }
                } footer: {
                    if let updated = visibleUpdatedAt {
                        Text("更新于 \(updated.formatted(date: .omitted, time: .shortened))")
                    }
                }
            }
            .navigationTitle("知课")
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
        } detail: {
            page
                // 详情列在部分 iPad 竖屏/侧边栏并排时会被系统报成 compact，
                // 显式定为 regular，保证各页走 iPad 多列/整周网格布局；
                // 列数与网格列宽仍按详情实际宽度自适应。
                .environment(\.horizontalSizeClass, .regular)
                .navigationTitle(tab.title)
                .toolbar {
                    if let updated = visibleUpdatedAt {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Text("更新于 \(updated.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        refreshButton
                        notificationButton
                    }
                }
        }
    }

    @ViewBuilder
    private var page: some View {
        Group {
            switch tab {
            case .overview: OverviewView(showLogin: $showLogin)
            case .schedule: ScheduleView(showLogin: $showLogin)
            case .freeRooms: FreeRoomsView(showLogin: $showLogin)
            case .grades: GradesView(showLogin: $showLogin)
            case .more: MoreView(showLogin: $showLogin)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.title).font(.title2.bold())
                if let updated = visibleUpdatedAt {
                    Text("更新于 \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            refreshButton
            notificationButton
        }
        .padding(.horizontal).padding(.vertical, 8)
        .zhikeGlass(in: Rectangle())
    }

    private var refreshButton: some View {
        Button {
            // 未登录时刷新无意义，改为直达登录（S6 登录引导），不静默无反应。
            guard state.isLoggedIn else { showLogin = true; return }
            guard !state.isLoading else { return }
            refreshTapCount += 1
            Task { await state.refresh() }
        } label: {
            Group {
                if state.isLoading {
                    ProgressView()
                } else {
                    Image(systemName: state.isLoggedIn ? "arrow.clockwise" : "person.crop.circle")
                }
            }
            .frame(width: 44, height: 44)
            .zhikeGlass(in: Circle())
        }
        .disabled(state.isLoading)
        .accessibilityLabel(!state.isLoggedIn ? "登录教务"
                            : (state.isLoading ? "正在刷新" : "刷新"))
    }

    private var notificationButton: some View {
        Button {
            showNotifications = true
            Task { await refreshNotificationStatus() }
        } label: {
            Image(systemName: notificationIcon)
                .frame(width: 44, height: 44)
                .zhikeGlass(in: Circle())
                .overlay(alignment: .topTrailing) {
                    if state.classReminder && notificationStatus == .denied {
                        Circle().fill(Color.red)
                            .frame(width: 9, height: 9)
                            .offset(x: -6, y: 6)
                    }
                }
        }
        .accessibilityLabel("通知状态")
    }

    private var notificationIcon: String {
        if state.classReminder && notificationStatus == .denied {
            return "bell.slash"
        }
        return state.classReminder ? "bell.badge" : "bell"
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized: return "已授权"
        case .provisional: return "已授权（静默送达）"
        case .ephemeral: return "已临时授权"
        case .denied: return "未授权（系统设置中已关闭）"
        case .notDetermined: return "尚未决定"
        @unknown default: return "未知"
        }
    }

    private var upcomingExamCount: Int {
        // 未登录不渲染缓存考试数（S2）。
        guard state.isLoggedIn else { return 0 }
        return state.exams.filter { $0.date >= Date() }.count
    }

    /// 铃铛打开的是真实的通知状态：提醒开关、提前量、系统权限与近期考试数，
    /// 并给出对应的下一步操作（申请授权 / 去系统设置 / 去「更多」调整）。
    private var notificationSheet: some View {
        NavigationStack {
            List {
                Section("上课提醒") {
                    LabeledContent("提醒", value: state.classReminder ? "已开启" : "已关闭")
                    LabeledContent("提前时间", value: "\(state.reminderMinutes) 分钟")
                    LabeledContent("系统通知权限", value: notificationStatusText)
                    if state.classReminder && notificationStatus == .denied {
                        Label("提醒已开启，但系统通知权限被关闭，上课前不会收到通知。",
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                }
                Section("近期考试") {
                    LabeledContent("未考场次", value: "\(upcomingExamCount) 场")
                }
                Section {
                    if notificationStatus == .notDetermined {
                        Button("申请通知权限") {
                            Task {
                                _ = await NotificationManager.requestAuthorization()
                                await refreshNotificationStatus()
                            }
                        }
                    } else if notificationStatus == .denied {
                        Button("去系统设置开启通知") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                    Button("去「更多」调整提醒设置") {
                        showNotifications = false
                        tab = .more
                    }
                }
            }
            .navigationTitle("通知")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showNotifications = false }
                }
            }
            .task { await refreshNotificationStatus() }
        }
        .presentationDetents([.medium, .large])
    }

    private func refreshNotificationStatus() async {
        // 复核权限并让提醒开关按真实权限回弹（G9），铃铛状态随之对齐。
        notificationStatus = await state.reconcileNotificationPermission()
    }

    /// 悬浮胶囊底栏：五栏（概览/课表/空闲教室/成绩/更多），系统材质+语义字号随 Dynamic Type 缩放。
    private var bottomBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button {
                    if reduceMotion {
                        tab = item
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = item }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon(selected: tab == item)).font(.body)
                        Text(item.title).font(.caption2)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(tab == item ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: Capsule())
                    .foregroundStyle(tab == item ? Color.accentColor : Color.secondary)
                    .contentShape(Capsule())
                }
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? [.isSelected] : [])
            }
        }
        .padding(6)
        .zhikeGlass(in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }
}


/// Liquid Glass 适配：iOS 26 起系统提供 glassEffect，iOS 27 沿用同一 API
/// （材质由系统自动精修，无需改代码）；iOS 17–25 回退系统毛玻璃材质，
/// 最低版本保持 iOS 17 不丢老设备。用 iOS 27 守卫会让 iOS 26 错失玻璃效果。
private struct ZhikeGlassBackground<S: Shape>: ViewModifier {
    let shape: S
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

private extension View {
    func zhikeGlass<S: Shape>(in shape: S) -> some View {
        modifier(ZhikeGlassBackground(shape: shape))
    }
}
