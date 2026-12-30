import SwiftUI
import UIKit
import UserNotifications

enum AppTab: Int, CaseIterable, Hashable {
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
    @State private var tab: AppTab
    @State private var showLogin: Bool

    init() {
        // 截图模式按指定页面打开（登录页为概览 + 登录 sheet）；正常启动概览页。
        let page = ScreenshotPage.current
        let initialTab: AppTab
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
    @State private var showWeather = false
    @StateObject private var locationProvider = LocationProvider()
    /// 检查到的新版本（非 nil 时弹窗引导去 SideStore/AltStore 更新）。
    @State private var availableUpdate: AvailableUpdate?
    /// 更新相关操作反馈（复制成功/打开失败），单独弹窗如实告知。
    @State private var updateNotice: String?
    /// 更新检查防重入（启动与回前台可能并发触发）。
    @State private var updateCheckInFlight = false
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var refreshTapCount = 0
    /// 底栏内宽（量测后药丸按格宽定位/跟手拖动）。
    @State private var barInnerWidth: CGFloat = 0
    /// 药丸拖动偏移（跟手，未松手不切页）。
    @State private var pillDragOffset: CGFloat = 0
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
        // 外观设置真实生效：system 跟随系统，light/dark 强制。
        .preferredColorScheme(state.appearance == "light" ? .light
                              : state.appearance == "dark" ? .dark : nil)
        .tint(ZK.primary)
        // 震动开关真实控制反馈（关则切页/刷新都不震）。
        .sensoryFeedback(.selection, trigger: tab) { _, _ in state.hapticsEnabled }
        .sensoryFeedback(.impact(weight: .light), trigger: refreshTapCount) { _, _ in state.hapticsEnabled }
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showNotifications) { notificationSheet }
        .sheet(isPresented: $showWeather) {
            NavigationStack {
                WeatherView(snapshot: state.weather, message: state.weatherMessage,
                            onRefresh: { await state.refreshWeather(location: locationProvider) })
                    .navigationTitle("天气")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showWeather = false }
                        }
                    }
            }
            .environmentObject(state)
            .task { await state.refreshWeather(location: locationProvider) }
        }
        // 启动即复核通知权限（G9）：权限已被系统关闭则提醒开关回弹；
        // 同时节流检查新版本、启动前台自动同步（已登录时）。
        .task {
            await refreshNotificationStatus()
            await checkForUpdate()
            state.startAutoSync()
        }
        // 回前台复核（G9）：从系统设置改完通知权限回来，铃铛与开关立即对齐；
        // 回前台节流检查更新并恢复自动同步，进后台停自动同步不偷跑。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshNotificationStatus() }
                Task { await checkForUpdate() }
                state.startAutoSync()
                // 通知64条上限滚动补齐：回前台重排最近一批防断档。
                if state.isLoggedIn {
                    Task {
                        await state.rescheduleClassReminders()
                        await state.rescheduleExamReminders()
                        await state.rescheduleHomeworkReminders()
                    }
                }
            } else if phase == .background {
                state.stopAutoSync()
            }
        }
        // 登录成功后启动自动同步（启动时未登录，循环要等登录后才起）；
        // 自动同步开关重新打开时若在前台立即恢复（关闭时 AppState 已停循环）。
        .onChange(of: state.isLoggedIn) { _, loggedIn in
            if loggedIn { state.startAutoSync() }
        }
        .onChange(of: state.autoSyncEnabled) { _, enabled in
            if enabled, scenePhase == .active { state.startAutoSync() }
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
        // 以下弹窗与错误弹窗互斥排队（错误 > 变动告知 > 新版本 > 操作反馈），
        // 任一时刻只呈现一个，关掉前一个后下一个自动接上，不叠加不丢失；
        // 登录 sheet 呈现时全部让位（S3）。
        // 教务变动告知：数据已写入本地，只告知条数、不需确认。
        .alert("教务数据变动", isPresented: Binding(
            get: { state.changeNotice != nil && state.errorMessage == nil && !showLogin },
            set: { if !$0 { state.changeNotice = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(state.changeNotice ?? "") }
        // 新版本：iOS 不能在 App 内覆盖安装，如实引导去 SideStore/AltStore。
        .alert("发现新版本", isPresented: Binding(
            get: {
                availableUpdate != nil && state.errorMessage == nil
                    && state.changeNotice == nil && !showLogin
            },
            set: { if !$0 { availableUpdate = nil } }
        ), presenting: availableUpdate) { update in
            Button("打开 SideStore") { openSideStore() }
            Button("复制源地址") { copySourceAddress() }
            Button("本版不再提醒") { UpdateChecker.ignore(version: update.version) }
            Button("稍后", role: .cancel) {}
        } message: { update in
            Text(updateAlertMessage(for: update))
        }
        // 更新操作反馈（复制成功/未能自动打开等）。
        .alert("提示", isPresented: Binding(
            get: {
                updateNotice != nil && availableUpdate == nil
                    && state.errorMessage == nil && state.changeNotice == nil
                    && !showLogin
            },
            set: { if !$0 { updateNotice = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(updateNotice ?? "") }
    }

    /// 节流检查新版本（24 小时一次，见 UpdateChecker）：
    /// 开关关/截图模式不查；失败不记节流时间，下次回前台重试；
    /// 用户已选「本版不再提醒」的版本不弹窗。
    private func checkForUpdate() async {
        guard state.screenshotPage == nil, state.updateCheckEnabled,
              !updateCheckInFlight, UpdateChecker.shouldCheck() else { return }
        updateCheckInFlight = true
        defer { updateCheckInFlight = false }
        switch await UpdateChecker.check() {
        case .failed:
            return
        case .upToDate:
            UpdateChecker.markChecked()
        case .updateAvailable(let update):
            UpdateChecker.markChecked()
            if UpdateChecker.ignoredVersion() != update.version {
                availableUpdate = update
            }
        }
    }

    private func updateAlertMessage(for update: AvailableUpdate) -> String {
        var lines = ["知课 v\(update.version) 已发布（当前 v\(UpdateChecker.currentVersion)）。"]
        if let notes = update.notes, !notes.isEmpty {
            // 更新说明可能较长，弹窗里截断展示，完整说明在 SideStore/AltStore 源里。
            lines.append(notes.count > 300 ? String(notes.prefix(300)) + "…" : notes)
        }
        lines.append("iOS 不能在 App 内覆盖安装，请到 SideStore/AltStore 更新"
                     + "（已添加知课源则直接更新，未添加先添加源）。")
        return lines.joined(separator: "\n\n")
    }

    /// 尝试打开 SideStore（失败再试 AltStore），都打不开则如实提示手动打开，
    /// 不假装已跳转。用 open 的成功回调判定（canOpenURL 需在 Info.plist
    /// 预先声明 scheme，未声明会永远返回 false，不能用）。
    private func openSideStore(attempt: Int = 0) {
        let schemes = ["sidestore://", "altstore://"]
        guard attempt < schemes.count, let url = URL(string: schemes[attempt]) else {
            updateNotice = "未能自动打开 SideStore/AltStore，请手动打开后刷新源，"
                + "在更新列表里更新知课；未添加知课源的先添加源：\n"
                + UpdateChecker.sourceURLString
            return
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success { openSideStore(attempt: attempt + 1) }
        }
    }

    private func copySourceAddress() {
        UIPasteboard.general.string = UpdateChecker.sourceURLString
        updateNotice = "知课源地址已复制：\n\(UpdateChecker.sourceURLString)\n"
            + "在 SideStore/AltStore 的「源」中添加后，即可在更新列表里更新知课。"
    }

    /// compact（iPhone / iPad 窄分屏）：保持原有顶栏 + 悬浮胶囊底栏。
    private var compactView: some View {
        // 边到边：背景与顶/底栏玻璃铺满全屏（含状态栏与 Home 指示区），
        // 内容严格在安全区内排版；底栏走布局占位（非悬浮覆盖），
        // 滚动内容永不钻到底栏下重叠错位。
        VStack(spacing: 0) {
            topBar
            page
            bottomBar
                .padding(.top, 6)
                .background(ZK.background.opacity(0.001))
        }
        .background(ZK.background.ignoresSafeArea())
    }

    /// 切页/药丸动画：减弱动态效果时无动画；弹动开用弹簧，关用平滑过渡。
    private var switchAnimation: Animation? {
        ZK.animation(bounceEnabled: state.bounceEnabled, reduceMotion: reduceMotion)
    }

    private func selectTab(_ item: AppTab) {
        if let animation = switchAnimation {
            withAnimation(animation) { tab = item }
        } else {
            tab = item
        }
    }

    /// regular（iPad 全屏/宽分屏）：NavigationSplitView 五栏侧边栏 + 详情。
    /// .automatic 让系统决定竖屏时侧边栏是并排还是浮层（带系统切换按钮），
    /// 横竖屏旋转与分屏拖拽都会自动重排。
    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: Binding<AppTab?>(
                get: { tab },
                set: { if let newTab = $0 { tab = newTab } }
            )) {
                Section {
                    ForEach(AppTab.allCases, id: \.self) { item in
                        Label(item.title, systemImage: item.icon(selected: tab == item))
                            .tag(item)
                    }
                } footer: {
                    if let updated = visibleUpdatedAt {
                        Text("更新于 \(ZKFormat.time(updated))")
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
                            Text("更新于 \(ZKFormat.time(updated))")
                                .font(ZK.fontCaption).foregroundStyle(.secondary)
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
            case .overview: OverviewView(showLogin: $showLogin, onNavigate: navigate)
            case .schedule: ScheduleView(showLogin: $showLogin)
            case .freeRooms: FreeRoomsView(showLogin: $showLogin)
            case .grades: GradesView(showLogin: $showLogin)
            case .more: MoreView(showLogin: $showLogin, onNavigate: navigate)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ZK.background)
        // 切页动效：淡入 + 轻位移（减弱动态效果时 switchAnimation 为 nil 直接切换）。
        // id 随 tab 变，入场/离场过渡才成立；各页本就互斥重建，无状态回归。
        .id(tab)
        .transition(reduceMotion ? .opacity
                    : .opacity.combined(with: .offset(y: 8)))
        .zkAnimation(value: tab, bounceEnabled: state.bounceEnabled,
                     reduceMotion: reduceMotion)
    }

    /// 顶栏：概览页时段问候 + 中文日期，其余页页标题；
    /// 副标题「更新于 HH:mm」中文 24 小时制。TimelineView 每分钟刷新，
    /// 跨时段/跨午夜问候与日期自动跟上，不停在启动时刻。
    private func navigate(_ dest: String) {
        switch dest {
        case "freerooms": tab = .freeRooms
        case "grades": tab = .grades
        case "schedule": tab = .schedule
        case "overview": tab = .overview
        case "weather": showWeather = true
        default: tab = .more // 其余功能入口在更多页（真实入口，不假跳转）
        }
    }

    private var topBar: some View {
        TimelineView(.everyMinute) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(topBarTitle(now: context.date))
                        .font(ZK.fontPageTitle)
                        .foregroundStyle(ZK.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if let subtitle = topBarSubtitle(now: context.date) {
                        Text(subtitle)
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer()
                refreshButton
                notificationButton
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
        .zhikeGlass(in: Rectangle())
        // 边到边：顶栏玻璃材质向上延伸铺满状态栏区，标题仍在安全区内。
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .ignoresSafeArea(edges: .top)
        }
    }

    private func topBarTitle(now: Date) -> String {
        tab == .overview
            ? ZKFormat.greeting(hour: Calendar.current.component(.hour, from: now))
            : tab.title
    }

    private func topBarSubtitle(now: Date) -> String? {
        var parts: [String] = []
        if tab == .overview { parts.append(ZKFormat.date(now)) }
        if let updated = visibleUpdatedAt {
            parts.append("更新于 \(ZKFormat.time(updated))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
            .frame(width: 40, height: 40)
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
                .frame(width: 40, height: 40)
                .zhikeGlass(in: Circle())
                .overlay(alignment: .topTrailing) {
                    // 角标口径：未读通知数 + 近7天考试数红色数字角标；
                    // 无角标但提醒开着且权限被拒，显示红点示警。
                    if bellBadgeCount > 0 {
                        Text(bellBadgeCount > 9 ? "9+" : "\(bellBadgeCount)")
                            .font(ZK.fontMicroBold).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(ZK.danger, in: Capsule())
                            .offset(x: -2, y: 2)
                    } else if state.classReminder && notificationStatus == .denied {
                        Circle().fill(ZK.danger)
                            .frame(width: 9, height: 9)
                            .offset(x: -6, y: 6)
                    }
                }
        }
        .accessibilityLabel("通知中心，未读 \(state.isLoggedIn ? state.unreadNoticeCount : 0) 条，近 7 天有 \(nearExamCount) 场考试")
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

    /// 近期考试数（未来 7 天内），供铃铛数字角标；未登录不渲染（S2）。
    private var nearExamCount: Int {
        guard state.isLoggedIn else { return 0 }
        let now = Date()
        let horizon = now.addingTimeInterval(7 * 24 * 60 * 60)
        return state.exams.filter { $0.date >= now && $0.date <= horizon }.count
    }

    private var bellBadgeCount: Int {
        guard state.isLoggedIn else { return 0 }
        return state.unreadNoticeCount + nearExamCount
    }

    /// 铃铛打开通知中心：教务通知全量+变动留档（NoticesView）+ 提醒状态区。
    /// 并给出对应的下一步操作（申请授权 / 去系统设置 / 去「更多」调整）。
    private var notificationSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if state.isLoggedIn && state.noticesEnabled {
                    NoticesView(notices: state.notices,
                                onRefresh: { await state.refreshNotices() },
                                onMarkRead: { state.markNoticeRead($0) },
                                bounceEnabled: state.bounceEnabled)
                } else {
                    List {
                        Section("通知中心") {
                            Text(state.isLoggedIn
                                 ? "通知中心已在设置中关闭"
                                 : "登录教务后查看通知中心")
                                .foregroundStyle(ZK.textSecondary)
                        }
                    }
                }
                Divider()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("上课提醒\(state.classReminder ? "已开启" : "已关闭") · 提前\(state.reminderMinutes)分钟")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                        Text("通知权限：\(notificationStatusText) · 近7天考试 \(nearExamCount) 场")
                            .font(ZK.fontCaption).foregroundStyle(ZK.textSecondary)
                    }
                    Spacer()
                    if notificationStatus == .denied {
                        Button("去开启") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }.font(ZK.fontCaptionBold)
                    } else if notificationStatus == .notDetermined {
                        Button("申请权限") {
                            Task {
                                _ = await NotificationManager.requestAuthorization()
                                await refreshNotificationStatus()
                            }
                        }.font(ZK.fontCaptionBold)
                    }
                    Button("提醒设置") {
                        showNotifications = false
                        tab = .more
                    }.font(ZK.fontCaptionBold)
                }
                .padding(.horizontal).padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
            .navigationTitle("通知中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showNotifications = false }
                }
            }
            .task {
                await refreshNotificationStatus()
                await state.refreshNotices()
            }
        }
        .presentationDetents([.large])
    }

    private func refreshNotificationStatus() async {
        // 复核权限并让提醒开关按真实权限回弹（G9），铃铛状态随之对齐。
        notificationStatus = await state.reconcileNotificationPermission()
    }

    /// 悬浮胶囊底栏：五栏（概览/课表/空闲教室/成绩/更多）。
    /// 选中药丸可横向拖动跟手、松手按落点切页，点击切页保留；
    /// barStyle=blur 时整栏毛玻璃材质、不用 glassEffect。
    private var bottomBar: some View {
        let tabs = AppTab.allCases
        let itemWidth = barInnerWidth > 0 ? barInnerWidth / CGFloat(tabs.count) : 0
        // 药丸位置：当前格 + 拖动偏移，钳在首末格之间不飞出栏外。
        let pillX = itemWidth > 0
            ? min(max(CGFloat(tab.rawValue) * itemWidth + pillDragOffset, 0),
                  CGFloat(tabs.count - 1) * itemWidth)
            : 0
        // 拖动中按药丸落点预览选中态（图标/字色跟手变）。
        let previewIndex = itemWidth > 0
            ? min(max(Int((pillX / itemWidth).rounded()), 0), tabs.count - 1)
            : tab.rawValue
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { item in
                let selected = item.rawValue == previewIndex
                VStack(spacing: 2) {
                    Image(systemName: item.icon(selected: selected)).font(.system(size: 20))
                    Text(item.title).font(.system(size: 11.5))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .foregroundStyle(selected ? ZK.primary : ZK.textSecondary)
                .contentShape(Capsule())
                .onTapGesture { selectTab(item) }
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? [.isButton, .isSelected] : [.isButton])
            }
        }
        // 量内宽供药丸定位（旋转/分屏变宽时 onChange 同步）。
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { barInnerWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, width in barInnerWidth = width }
            }
        }
        // 选中药丸：单块跟手滑动，不再是每格各自显隐。
        .background(alignment: .leading) {
            if itemWidth > 0 {
                Capsule()
                    .fill(ZK.primary.opacity(0.18))
                    .frame(width: itemWidth)
                    .offset(x: pillX)
            }
        }
        .padding(6)
        .zhikeGlass(in: Capsule(), forceBlur: state.barStyle == "blur")
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        // 横向拖动药丸：拖动中只跟手不切页，松手按落点切页并回弹归位；
        // minimumDistance 与单格点击区分，轻点仍走上面的 onTapGesture。
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard itemWidth > 0 else { return }
                    pillDragOffset = value.translation.width
                }
                .onEnded { value in
                    guard itemWidth > 0 else { pillDragOffset = 0; return }
                    let targetX = CGFloat(tab.rawValue) * itemWidth + value.translation.width
                    let target = min(max(Int((targetX / itemWidth).rounded()), 0),
                                     tabs.count - 1)
                    if let animation = switchAnimation {
                        withAnimation(animation) {
                            pillDragOffset = 0
                            tab = tabs[target]
                        }
                    } else {
                        pillDragOffset = 0
                        tab = tabs[target]
                    }
                }
        )
    }
}


/// Liquid Glass 适配：iOS 26 起系统提供 glassEffect，iOS 27 沿用同一 API
/// （材质由系统自动精修，无需改代码）；iOS 17–25 回退系统毛玻璃材质，
/// 最低版本保持 iOS 17 不丢老设备。用 iOS 27 守卫会让 iOS 26 错失玻璃效果。
private struct ZhikeGlassBackground<S: Shape>: ViewModifier {
    let shape: S
    /// barStyle=blur 时强制毛玻璃材质，不用 glassEffect（底栏样式设置）。
    var forceBlur: Bool = false
    func body(content: Content) -> some View {
        if !forceBlur, #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

private extension View {
    func zhikeGlass<S: Shape>(in shape: S, forceBlur: Bool = false) -> some View {
        modifier(ZhikeGlassBackground(shape: shape, forceBlur: forceBlur))
    }
}
