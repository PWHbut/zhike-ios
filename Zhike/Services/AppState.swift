import Combine
import Foundation
import SwiftUI
import UserNotifications
import WidgetKit

@MainActor
final class AppState: ObservableObject {
    @Published var isLoggedIn = false
    @Published var username = ""
    /// Keychain 里是否有已保存凭据（供登录页决定是否显示解锁登录入口）。
    /// 有凭据不等于已登录：启动时不自动登录，必须经账号密码或解锁登录。
    @Published private(set) var hasSavedCredentials = false
    @Published var courses: [Course] = []
    @Published var grades: [Grade] = []
    @Published var exams: [Exam] = []
    @Published var freeRooms: [FreeRoom] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    /// 登录页内就地显示的错误（S3）：登录 sheet 呈现时父视图 alert 无法叠加，
    /// 登录/验证码/解锁失败一律写这里，由 LoginView 内联呈现，不靠父视图弹窗。
    @Published var loginErrorMessage: String?
    /// 会话失效时置 true，ContentView 观察到即弹出登录页（G5），弹出后复位。
    @Published var showLoginPrompt = false
    @Published var updatedAt: Date?
    /// 小组件共享是否成功（写后回读校验）；失败时界面如实提示，不假装已同步。
    @Published private(set) var widgetShareOK: Bool?

    // 设置项不用 @AppStorage（在 ObservableObject 里不触发 objectWillChange、不可靠），
    // 改 @Published + didSet 手动存 UserDefaults，key 与旧版一致、旧值可迁移读回。
    @Published var biometricLogin: Bool = true {
        didSet { defaults.set(biometricLogin, forKey: Keys.biometricLogin) }
    }
    /// 上课提醒开关。View 不要直接绑定改值，须调用 setClassReminder(_:)，
    /// 才能走"开时请求权限/排程、关时取消"的完整逻辑。
    /// 灵动岛上课进度开关（新功能带开关，默认开）。
    @Published var liveActivity: Bool = true {
        didSet {
            defaults.set(liveActivity, forKey: Keys.liveActivity)
            if liveActivity {
                // 未登录不挂灵动岛（S2：未登录不渲染缓存，锁屏同理）。
                if isLoggedIn { Task { await LiveActivityManager.startOrUpdate(courses: mergedCourses) } }
            } else {
                Task { await LiveActivityManager.endAll() }
            }
        }
    }
    @Published var classReminder: Bool = false {
        didSet { defaults.set(classReminder, forKey: Keys.classReminder) }
    }
    /// 提前提醒分钟数（0...60）。改动后自动按新提前量重排。
    @Published var reminderMinutes: Int = 15 {
        didSet {
            let clamped = min(max(reminderMinutes, 0), 60)
            if clamped != reminderMinutes { reminderMinutes = clamped }
            defaults.set(reminderMinutes, forKey: Keys.reminderMinutes)
            if oldValue != reminderMinutes {
                Task { [weak self] in await self?.rescheduleClassReminders() }
            }
        }
    }

    // 界面骨架设置（第一批）：同为 @Published + didSet 存 defaults，
    // 非法值回落默认、数值钳制，界面层直接绑定即可真实生效。
    /// 外观：system（跟随系统）/ light / dark。
    @Published var appearance: String = "system" {
        didSet {
            if !["system", "light", "dark"].contains(appearance) { appearance = "system" }
            defaults.set(appearance, forKey: Keys.appearance)
        }
    }
    /// 底栏样式：glass（液态玻璃）/ blur（毛玻璃材质）。
    @Published var barStyle: String = "glass" {
        didSet {
            if !["glass", "blur"].contains(barStyle) { barStyle = "glass" }
            defaults.set(barStyle, forKey: Keys.barStyle)
        }
    }
    /// 点击/切页震动反馈开关。
    @Published var hapticsEnabled: Bool = true {
        didSet { defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled) }
    }
    /// 弹动效果开关：关则切页/药丸用平滑过渡不用弹簧。
    @Published var bounceEnabled: Bool = true {
        didSet { defaults.set(bounceEnabled, forKey: Keys.bounceEnabled) }
    }
    /// 考试提前提醒天数（0...7，0 为考试当天同一时刻）。改动后按新提前量重排。
    @Published var examReminderDays: Int = 1 {
        didSet {
            let clamped = min(max(examReminderDays, 0), 7)
            if clamped != examReminderDays { examReminderDays = clamped }
            defaults.set(examReminderDays, forKey: Keys.examReminderDays)
            // 未登录无考试数据可排，下次登录 refresh 成功后自然排上；
            // 截图模式不碰真实通知中心。
            if oldValue != examReminderDays, isLoggedIn, screenshotPage == nil {
                Task { [weak self] in await self?.rescheduleExamReminders() }
            }
        }
    }
    /// 应用内更新检查开关（默认开）：启动/回前台节流检查新版本，
    /// 检查与弹窗逻辑在 UpdateChecker / ContentView，设置页只绑此字段。
    @Published var updateCheckEnabled: Bool = true {
        didSet { defaults.set(updateCheckEnabled, forKey: Keys.updateCheckEnabled) }
    }
    /// 前台自动同步开关（默认开）：登录后在前台每 3 分钟自动同步教务；
    /// 关则立即停掉自动同步循环（手动刷新不受影响），开则由 ContentView
    /// 在前台时重新启动循环（AppState 本身不感知 scenePhase）。
    @Published var autoSyncEnabled: Bool = true {
        didSet {
            defaults.set(autoSyncEnabled, forKey: Keys.autoSyncEnabled)
            if !autoSyncEnabled { stopAutoSync() }
        }
    }
    // 第二/三批功能开关（新功能带开关，默认开，本地选择至上）：
    @Published var weatherEnabled: Bool = true {
        didSet { defaults.set(weatherEnabled, forKey: Keys.weatherEnabled) }
    }
    @Published var electricityEnabled: Bool = true {
        didSet { defaults.set(electricityEnabled, forKey: Keys.electricityEnabled) }
    }
    @Published var chaoxingEnabled: Bool = true {
        didSet { defaults.set(chaoxingEnabled, forKey: Keys.chaoxingEnabled) }
    }
    @Published var noticesEnabled: Bool = true {
        didSet { defaults.set(noticesEnabled, forKey: Keys.noticesEnabled) }
    }
    /// 作业截止提醒开关（默认开；忽略的作业不提醒，逾期超14天不排）。
    @Published var homeworkReminder: Bool = true {
        didSet {
            defaults.set(homeworkReminder, forKey: Keys.homeworkReminder)
            // 开关改动即重排：关时清掉已排作业提醒，开时按当前作业补排，
            // 不留「开关关了提醒还响」的假关闭。
            if oldValue != homeworkReminder, screenshotPage == nil {
                Task { [weak self] in await self?.rescheduleHomeworkReminders() }
            }
        }
    }
    /// 新成绩/教务变动本地通知开关（默认开；未授权不排不假装）。
    @Published var changeReminder: Bool = true {
        didSet { defaults.set(changeReminder, forKey: Keys.changeReminder) }
    }
    /// 自加课/画布排课开关（默认开）：关则更多入口隐藏、合并课表只回教务课，
    /// 概览今日/上课提醒/小组件/灵动岛随即按教务课重排；自加课数据保留不删，
    /// 重新开启即恢复合并显示。
    @Published var customCourseEnabled: Bool = true {
        didSet {
            defaults.set(customCourseEnabled, forKey: Keys.customCourseEnabled)
            syncMergedSurfaces()
        }
    }
    /// 成绩预测沙盘/培养修读树开关（默认开）：关则更多入口与搜索入口隐藏，
    /// 本地情景数据保留不删。
    @Published var gradePlanEnabled: Bool = true {
        didSet { defaults.set(gradePlanEnabled, forKey: Keys.gradePlanEnabled) }
    }
    /// 选课只读页开关（默认开）：关则更多/搜索入口隐藏、不查课程池，
    /// 本地已选/候选推导数据保留；本页永不代选不提交。
    @Published var courseSelectionEnabled: Bool = true {
        didSet { defaults.set(courseSelectionEnabled, forKey: Keys.courseSelectionEnabled) }
    }

    /// 教务培养方案解析快照（分类/要求/课程全集）；nil 时修读树与沙盘
    /// 走本地派生并标注。失败保留上次快照，不被空结果覆盖。
    @Published var trainingPlan: TrainingPlanSnapshot?
    /// 培养方案同步提示（失败原因/保留口径），修读树页如实展示。
    @Published var trainingPlanMessage: String?
    /// 选课只读课程池快照；available=false 时选课页走本地推导并标注。
    @Published var coursePool: CoursePoolSnapshot?
    @Published var coursePoolMessage: String?
    private var lastTrainingPlanFetch: Date?
    private var lastCoursePoolFetch: Date?
    /// 冷启动读到的培养方案缓存先扣住不发布（同 S2），登录学号一致才恢复。
    private var pendingTrainingPlan: TrainingPlanSnapshot?
    /// 时间轴入口开关（默认开）：关则更多页与全局搜索隐藏时间轴入口，
    /// 本地课程/考试/作业数据不受影响。
    @Published var timelineEnabled: Bool = true {
        didSet { defaults.set(timelineEnabled, forKey: Keys.timelineEnabled) }
    }
    /// 提醒中心入口开关（默认开）：关只隐藏更多页/搜索入口，
    /// 已排提醒与各提醒开关照常生效，不假装关闭提醒本身。
    @Published var reminderCenterEnabled: Bool = true {
        didSet { defaults.set(reminderCenterEnabled, forKey: Keys.reminderCenterEnabled) }
    }
    /// 设置搜索开关（默认开）：关则设置页不挂搜索栏、不过滤不高亮。
    @Published var settingsSearchEnabled: Bool = true {
        didSet { defaults.set(settingsSearchEnabled, forKey: Keys.settingsSearchEnabled) }
    }
    /// 乐校通入口开关（默认开）：关则校园服务隐藏乐校通与付款码入口；
    /// 本就不保存账号/余额，关闭不涉及数据删除。
    @Published var lexiaotongEnabled: Bool = true {
        didSet { defaults.set(lexiaotongEnabled, forKey: Keys.lexiaotongEnabled) }
    }
    /// 考试提醒开关（默认开）：关则清掉已排考试提醒且不再排，
    /// 提前天数设置保留，重新开启按当前提前量重排。
    @Published var examReminderEnabled: Bool = true {
        didSet {
            defaults.set(examReminderEnabled, forKey: Keys.examReminderEnabled)
            if oldValue != examReminderEnabled, isLoggedIn, screenshotPage == nil {
                Task { [weak self] in await self?.rescheduleExamReminders() }
            }
        }
    }

    /// 自加课本地存储（与教务缓存分开存，退出登录/教务刷新不清）。
    /// AppState 持有并订阅其变化：自加课增删改后转发 objectWillChange
    /// 让概览/课表重渲染，并同步小组件/提醒/灵动岛（见 observeCustomCourses）。
    let customCourseStore: CustomCourseStore
    private var customCourseCancellable: AnyCancellable?

    /// 合并课表：教务课 + 自加课（开关关时只回教务课）。
    /// 课表网格、概览今日、上课提醒、小组件写入、灵动岛、全局搜索统一消费，
    /// 自加课靠 custom- 前缀 id 区分来源。学分/培养/沙盘基线仍用教务课
    /// （courses），自加课不计学分、不冒充在修课程。
    var mergedCourses: [Course] {
        CustomCourseSchedule.mergedCourses(academic: courses,
                                           custom: customCourseStore.courses,
                                           enabled: customCourseEnabled)
    }

    /// 合并课表里互相冲突的课程 id（课表/概览冲突角标口径，开关关时
    /// 只剩教务课内部冲突，照常如实标注）。
    var conflictingCourseIDs: Set<String> {
        CustomCourseSchedule.conflictingCourseIDs(in: mergedCourses)
    }

    /// 通知中心：教务通知 + 变动留档（本地持久化，未读数供铃铛角标）。
    @Published var notices: [AcademicNotice] = []
    @Published var profileFields: [ProfileField] = []
    @Published var cetFields: [ProfileField] = []
    @Published var chaoxingItems: [ChaoxingItem] = []
    @Published var chaoxingMessage: String?
    @Published var weather: WeatherSnapshot?
    @Published var weatherMessage: String?
    var unreadNoticeCount: Int { notices.filter { !$0.isRead }.count }

    /// 教务变动告知文案：refresh 前后 diff 课表/成绩/考试，
    /// 有新增/变更/减少时写入具体条数，ContentView 弹窗告知；
    /// 数据已正常写入本地、不需用户确认，弹窗关闭后由界面清 nil。
    @Published var changeNotice: String?

    private enum Keys {
        static let biometricLogin = "zk.biometricLogin"
        static let classReminder = "zk.classReminder"
        static let liveActivity = "zk.liveActivity"
        static let reminderMinutes = "zk.reminderMinutes"
        static let appearance = "zk.appearance"
        static let barStyle = "zk.barStyle"
        static let hapticsEnabled = "zk.hapticsEnabled"
        static let bounceEnabled = "zk.bounceEnabled"
        static let examReminderDays = "zk.examReminderDays"
        static let updateCheckEnabled = "zk.updateCheckEnabled"
        static let autoSyncEnabled = "zk.autoSyncEnabled"
        static let weatherEnabled = "zk.weatherEnabled"
        static let electricityEnabled = "zk.electricityEnabled"
        static let chaoxingEnabled = "zk.chaoxingEnabled"
        static let noticesEnabled = "zk.noticesEnabled"
        static let homeworkReminder = "zk.homeworkReminder"
        static let changeReminder = "zk.changeReminder"
        static let customCourseEnabled = "zk.customCourseEnabled"
        static let gradePlanEnabled = "zk.gradePlanEnabled"
        static let courseSelectionEnabled = "zk.courseSelectionEnabled"
        static let trainingPlan = "zk.trainingPlan.v1"
        static let timelineEnabled = "zk.timelineEnabled"
        static let reminderCenterEnabled = "zk.reminderCenterEnabled"
        static let settingsSearchEnabled = "zk.settingsSearchEnabled"
        static let lexiaotongEnabled = "zk.lexiaotongEnabled"
        static let examReminderEnabled = "zk.examReminderEnabled"
        static let notices = "zk.notices.v1"
        static let chaoxingItems = "zk.chaoxingItems.v1"
        static let weatherCache = "zk.weather.v1"
        static let widgetCourses = "zk.courses"
        static let widgetExams = "zk.exams"
        static let widgetSuite = "group.com.zhike.app"
        static let cache = "zk.cache.v1"
    }

    /// 冷启动读到的本地缓存先扣在这里、不进已发布数组（S2）：未登录时各页
    /// 无从渲染缓存；登录成功且学号与缓存归属一致后才恢复作刷新兜底。
    private var pendingCache: Cache?

    private let service: AcademicService
    private let defaults: UserDefaults
    private let keychainService: String
    /// 模拟器截图模式页面（CI 专用）；nil 为正常运行。
    /// 截图模式强制演示数据 + 隔离存储，不读真实账号/缓存/凭据。
    let screenshotPage: ScreenshotPage?

    /// refresh 并发守卫：只有最新一轮 refresh 的结果可以写回状态。
    private var refreshGeneration = 0
    /// 提醒重排守卫：关开关/新一轮重排使旧重排失效，防止取消与排程互相覆盖。
    private var reminderGeneration = 0

    /// 正式运行走 LiveAcademicService 真实教务；演示数据仅测试注入。
    /// service / defaults / keychainService 可注入，单元测试用独立实例隔离真实数据。
    init(service: AcademicService = LiveAcademicService(),
         defaults: UserDefaults = .standard,
         keychainService: String = "com.zhike.app.credentials",
         screenshotPage: ScreenshotPage? = ScreenshotPage.current,
         customCourseStore: CustomCourseStore? = nil) {
        self.screenshotPage = screenshotPage
        if screenshotPage != nil {
            // 截图模式：演示服务 + 独立存储域（先清空），与真实数据完全隔离。
            self.service = MockAcademicService()
            let suite = UserDefaults(suiteName: "com.zhike.app.screenshots") ?? .standard
            suite.removePersistentDomain(forName: "com.zhike.app.screenshots")
            self.defaults = suite
            self.keychainService = "com.zhike.app.screenshots.credentials"
            // 截图模式自加课也走隔离存储域，不读真实自加课污染演示截图。
            self.customCourseStore = customCourseStore
                ?? CustomCourseStore(defaults: suite)
            biometricLogin = true
            classReminder = false
            liveActivity = false
            reminderMinutes = 15
            appearance = "system"
            barStyle = "glass"
            hapticsEnabled = true
            bounceEnabled = true
            examReminderDays = 1
            updateCheckEnabled = true
            autoSyncEnabled = true
            weatherEnabled = true; electricityEnabled = true
            chaoxingEnabled = true; noticesEnabled = true
            homeworkReminder = true; changeReminder = true
            customCourseEnabled = true; gradePlanEnabled = true
            timelineEnabled = true; reminderCenterEnabled = true
            settingsSearchEnabled = true; lexiaotongEnabled = true
            examReminderEnabled = true
            courseSelectionEnabled = true
            pendingCache = nil
            username = screenshotPage == .login ? "" : "演示账号"
            observeCustomCourses()
            return
        }
        self.service = service
        self.defaults = defaults
        self.keychainService = keychainService
        self.customCourseStore = customCourseStore ?? CustomCourseStore.shared

        // 读回设置（init 内赋值不触发 didSet，不会误写/误排程）。
        // 上课提醒默认关：开启须经 setClassReminder 请求通知权限，避免"开关开着却没权限"的假开启。
        biometricLogin = defaults.object(forKey: Keys.biometricLogin) as? Bool ?? true
        classReminder = defaults.object(forKey: Keys.classReminder) as? Bool ?? false
        liveActivity = defaults.object(forKey: Keys.liveActivity) as? Bool ?? true
        reminderMinutes = min(max(defaults.object(forKey: Keys.reminderMinutes) as? Int ?? 15, 0), 60)
        let savedAppearance = defaults.object(forKey: Keys.appearance) as? String ?? "system"
        appearance = ["system", "light", "dark"].contains(savedAppearance) ? savedAppearance : "system"
        let savedBarStyle = defaults.object(forKey: Keys.barStyle) as? String ?? "glass"
        barStyle = ["glass", "blur"].contains(savedBarStyle) ? savedBarStyle : "glass"
        hapticsEnabled = defaults.object(forKey: Keys.hapticsEnabled) as? Bool ?? true
        bounceEnabled = defaults.object(forKey: Keys.bounceEnabled) as? Bool ?? true
        examReminderDays = min(max(defaults.object(forKey: Keys.examReminderDays) as? Int ?? 1, 0), 7)
        updateCheckEnabled = defaults.object(forKey: Keys.updateCheckEnabled) as? Bool ?? true
        autoSyncEnabled = defaults.object(forKey: Keys.autoSyncEnabled) as? Bool ?? true
        weatherEnabled = defaults.object(forKey: Keys.weatherEnabled) as? Bool ?? true
        electricityEnabled = defaults.object(forKey: Keys.electricityEnabled) as? Bool ?? true
        chaoxingEnabled = defaults.object(forKey: Keys.chaoxingEnabled) as? Bool ?? true
        noticesEnabled = defaults.object(forKey: Keys.noticesEnabled) as? Bool ?? true
        homeworkReminder = defaults.object(forKey: Keys.homeworkReminder) as? Bool ?? true
        changeReminder = defaults.object(forKey: Keys.changeReminder) as? Bool ?? true
        customCourseEnabled = defaults.object(forKey: Keys.customCourseEnabled) as? Bool ?? true
        gradePlanEnabled = defaults.object(forKey: Keys.gradePlanEnabled) as? Bool ?? true
        courseSelectionEnabled = defaults.object(forKey: Keys.courseSelectionEnabled) as? Bool ?? true
        pendingTrainingPlan = Self.decode(TrainingPlanSnapshot.self,
                                          defaults: defaults, key: Keys.trainingPlan)
        timelineEnabled = defaults.object(forKey: Keys.timelineEnabled) as? Bool ?? true
        reminderCenterEnabled = defaults.object(forKey: Keys.reminderCenterEnabled) as? Bool ?? true
        settingsSearchEnabled = defaults.object(forKey: Keys.settingsSearchEnabled) as? Bool ?? true
        lexiaotongEnabled = defaults.object(forKey: Keys.lexiaotongEnabled) as? Bool ?? true
        examReminderEnabled = defaults.object(forKey: Keys.examReminderEnabled) as? Bool ?? true
        // 通知/学习通/天气本地缓存先扣住不发布（同 S2：未登录不渲染），
        // 登录成功后在 refreshNotices 等入口恢复；此处仅解码校验不赋值。
        _ = Self.decode([AcademicNotice].self, defaults: defaults, key: Keys.notices)

        // 只预填学号、暴露"有已保存凭据"，不自动登录（否则绕过解锁登录）。
        // 缓存只读进 pendingCache 不发布（S2），未登录不渲染上次的课表/成绩/考试。
        pendingCache = Self.readCache(defaults: defaults, key: Keys.cache)
        if let saved = KeychainStore.load(service: keychainService) {
            username = saved.username
            hasSavedCredentials = true
        }
        observeCustomCourses()
    }

    /// 订阅自加课变化：转发 objectWillChange 让读 mergedCourses 的页面
    /// （概览/课表/更多）即时重渲染；已登录时同步小组件写入、上课提醒
    /// 重排与灵动岛，派生面全跟随不只当前页。未登录/截图模式只转发
    /// 渲染通知，不写小组件、不排提醒（未登录不外显本地数据）。
    private func observeCustomCourses() {
        customCourseCancellable = customCourseStore.$courses
            .dropFirst()
            .sink { [weak self] custom in
                // sink 回调非隔离，跳回主线程再碰 AppState 状态。
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.objectWillChange.send()
                    guard self.isLoggedIn, self.screenshotPage == nil else { return }
                    // $courses 在存储更新前发出新值，合并须用回调参数而非
                    // 回读 store，否则小组件会写进上一版自加课。
                    let merged = CustomCourseSchedule.mergedCourses(
                        academic: self.courses, custom: custom,
                        enabled: self.customCourseEnabled)
                    self.shareToWidget(coursesOverride: merged)
                    if self.liveActivity {
                        Task { await LiveActivityManager.startOrUpdate(courses: merged) }
                    }
                    Task { await self.rescheduleClassReminders() }
                }
            }
    }

    /// 自加课开关切换后同步派生面（小组件/提醒/灵动岛按新合并口径）。
    /// 未登录/截图模式不外显；init 内赋值不触发 didSet，不会误同步。
    private func syncMergedSurfaces() {
        guard isLoggedIn, screenshotPage == nil else { return }
        shareToWidget()
        if liveActivity {
            Task { await LiveActivityManager.startOrUpdate(courses: mergedCourses) }
        }
        Task { await rescheduleClassReminders() }
    }

    /// 截图模式注入演示数据（登录页除外，保持未登录态）。
    /// 只填内存状态：不落缓存、不共享小组件、不排通知、不挂灵动岛。
    func prepareScreenshotDemoData() async {
        guard let screenshotPage, screenshotPage != .login else { return }
        courses = (try? await service.fetchCourses()) ?? []
        grades = (try? await service.fetchGrades()) ?? []
        exams = (try? await service.fetchExams()) ?? []
        freeRooms = (try? await service.fetchFreeRooms()) ?? []
        trainingPlan = try? await service.fetchTrainingPlan()
        coursePool = try? await service.fetchCoursePool()
        username = "演示账号"
        hasSavedCredentials = false
        updatedAt = Date()
        isLoggedIn = true
    }

    func login(username: String, password: String, captcha: String = "") async {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !password.isEmpty else {
            loginErrorMessage = "账号或密码为空"
            return
        }
        isLoading = true; errorMessage = nil; loginErrorMessage = nil
        defer { isLoading = false }
        do {
            try await service.login(username: name, password: password, captcha: captcha)
            let saved = KeychainStore.save(username: name, password: password, service: keychainService)
            hasSavedCredentials = saved
            self.username = name
            isLoggedIn = true
            restorePendingCache(for: name)
            await refresh()
            if !saved && isLoggedIn && errorMessage == nil {
                errorMessage = "登录成功，但凭据保存失败，下次打开需重新输入密码"
            }
        } catch {
            // 登录失败就地显示在登录页内（S3），不写父视图 alert 用的 errorMessage。
            loginErrorMessage = error.localizedDescription
        }
    }

    func fetchCaptcha() async throws -> Data {
        try await service.fetchCaptcha()
    }

    /// 解锁登录：Face ID/Touch ID 验证，失败时系统提供设备密码回退
    /// （.deviceOwnerAuthentication，文案须如实写明含密码回退，G14）；
    /// 验证通过后用已保存凭据真正登录教务，成功才置 isLoggedIn。
    /// 失败/取消一律在登录页内给明确提示（loginErrorMessage），不静默返回。
    func biometricUnlock() async -> Bool {
        guard biometricLogin else {
            loginErrorMessage = "解锁登录已在「更多」中关闭，请输入账号密码登录"
            return false
        }
        guard let saved = KeychainStore.load(service: keychainService) else {
            loginErrorMessage = "尚未保存登录凭据，请先输入账号密码登录一次"
            return false
        }
        switch await BiometricAuth.authenticate() {
        case .success:
            break
        case .cancelled:
            loginErrorMessage = "已取消解锁，可重试，或输入账号密码登录"
            return false
        case .failed(let message):
            loginErrorMessage = message
            return false
        }
        isLoading = true; errorMessage = nil; loginErrorMessage = nil
        defer { isLoading = false }
        do {
            try await service.loginAutoCaptcha(username: saved.username, password: saved.password)
            username = saved.username
            hasSavedCredentials = true
            isLoggedIn = true
            restorePendingCache(for: saved.username)
            await refresh()
            // refresh 若判定会话失效会落回未登录并写登录页提示，此时不算解锁成功。
            return isLoggedIn
        } catch {
            loginErrorMessage = error.localizedDescription
            return false
        }
    }

    /// 退出登录（G4）：只清登录态与本机数据（课表/成绩/考试/空闲教室缓存、
    /// 小组件共享、灵动岛、已排提醒），保留 Keychain 凭据与学号预填，
    /// 供下次解锁登录（Face ID/Touch ID/设备密码）直接使用。
    func logout() {
        refreshGeneration += 1        // 使进行中的 refresh 结果作废，不回填已清数据
        reminderGeneration += 1
        stopAutoSync()
        changeNotice = nil
        isLoggedIn = false
        isLoading = false
        updatedAt = nil
        errorMessage = nil
        loginErrorMessage = nil
        showLoginPrompt = false
        courses = []; grades = []; exams = []; freeRooms = []
        notices = []; profileFields = []; cetFields = []
        trainingPlan = nil; trainingPlanMessage = nil
        coursePool = nil; coursePoolMessage = nil
        lastTrainingPlanFetch = nil; lastCoursePoolFetch = nil
        pendingCache = nil
        pendingTrainingPlan = nil
        defaults.removeObject(forKey: Keys.cache)
        defaults.removeObject(forKey: Keys.notices)
        defaults.removeObject(forKey: Keys.trainingPlan)
        // 凭据保留：以 Keychain 实际内容为准回填预填学号与入口可见性。
        if let saved = KeychainStore.load(service: keychainService) {
            username = saved.username
            hasSavedCredentials = true
        } else {
            username = ""
            hasSavedCredentials = false
        }
        Task { await LiveActivityManager.endAll() }
        clearWidgetShared()
        NotificationManager.cancelAll()
    }

    func refresh() async {
        // 截图模式下拉刷新只重载演示数据，不走真实同步/共享/排程路径。
        if screenshotPage != nil {
            await prepareScreenshotDemoData()
            return
        }
        guard isLoggedIn else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true; errorMessage = nil
        defer {
            if generation == refreshGeneration { isLoading = false }
        }
        // 教务同一会话必须串行（actor 内排队）；逐域抓取，单域失败保留该域本地缓存，
        // 其余域照常更新，不整页陪葬。全部失败才报错且缓存不动。
        var failures: [String] = []
        var succeeded = 0
        // 数据抓取阶段抛 loginFailed 即教务会话失效（服务层口径），
        // 按错误类型分类、不靠文案匹配（G5）。
        var sessionExpired = false
        func note(_ domain: String, _ error: Error) {
            if let academicError = error as? AcademicError,
               case .loginFailed = academicError { sessionExpired = true }
            failures.append("\(domain)：\(error.localizedDescription)")
        }
        // 单数据层：courses/grades/exams/freeRooms 这组 @Published 数组是全 App
        // 唯一数据源，各页派生视图、小组件共享（shareToWidget）、上课/考试提醒
        // 重排都从这里读；refresh 只往这里写一次，派生跟随自动成立，
        // 不允许各页再维护自己的数据副本。
        // 变动告知：抓取前留旧值快照，逐域 diff（新增/变更/减少计数）。
        // 异常缩减隔离：课表/成绩/考试某域抓回为空且旧数据非空，判定教务
        // 异常（真删光一学期课表/成绩不合常理），保留旧数据不写入并记
        // failure 提示，其余域照常更新；空闲教室本就可能全满为空，不适用。
        let oldCourses = courses, oldGrades = grades, oldExams = exams
        var changeParts: [String] = []
        do { let value = try await service.fetchCourses()
             guard generation == refreshGeneration else { return }
             if value.isEmpty, !oldCourses.isEmpty {
                 failures.append("课表：教务返回为空，疑似异常，已保留本地课表（原 \(oldCourses.count) 条），未被空数据覆盖")
             } else {
                 if let part = Self.changeSummary(label: "课表", old: oldCourses, new: value) {
                     changeParts.append(part)
                 }
                 courses = value; succeeded += 1
             }
        } catch { note("课表", error) }
        do { let value = try await service.fetchGrades()
             guard generation == refreshGeneration else { return }
             if value.isEmpty, !oldGrades.isEmpty {
                 failures.append("成绩：教务返回为空，疑似异常，已保留本地成绩（原 \(oldGrades.count) 条），未被空数据覆盖")
             } else {
                 if let part = Self.changeSummary(label: "成绩", old: oldGrades, new: value) {
                     changeParts.append(part)
                 }
                 grades = value; succeeded += 1
             }
        } catch { note("成绩", error) }
        do { let value = try await service.fetchExams()
             guard generation == refreshGeneration else { return }
             if value.isEmpty, !oldExams.isEmpty {
                 failures.append("考试：教务返回为空，疑似异常，已保留本地考试（原 \(oldExams.count) 条），未被空数据覆盖")
             } else {
                 if let part = Self.changeSummary(label: "考试", old: oldExams, new: value) {
                     changeParts.append(part)
                 }
                 exams = value; succeeded += 1
             }
        } catch { note("考试", error) }
        do { let value = try await service.fetchFreeRooms()
             guard generation == refreshGeneration else { return }
             freeRooms = value; succeeded += 1
        } catch { note("空闲教室", error) }
        guard generation == refreshGeneration else { return }
        if succeeded > 0 {
            // 「更新于」只在四域全成功时推进（G3）；部分成功照常落缓存/共享/
            // 重排提醒，但新鲜度时间不冒充全量已更新。
            if failures.isEmpty { updatedAt = Date() }
            saveCache()
            // 会话已失效时不再共享/挂灵动岛/排提醒（随即按未登录清理，见下），
            // 也避免与清理动作竞态把已结束的灵动岛重新挂上。
            if !sessionExpired {
                shareToWidget()
                // 灵动岛开关关则不挂（S1），与回前台路径同一口径。
                if liveActivity {
                    Task { await LiveActivityManager.startOrUpdate(courses: mergedCourses) }
                }
                await rescheduleClassReminders()
                // 考试提醒随刷新重排（内部自查授权，未授权不排不假装）。
                await rescheduleExamReminders()
                // 通知中心随同步更新（失败保留本地，不影响主同步结果）。
                await refreshNotices()
            }
        }
        // 变动告知：数据已正常写入本地（上面逐域赋值 + saveCache），
        // 只弹窗告知具体条数、不需用户确认；会话失效时数据随即清理，不告知。
        if !sessionExpired, !changeParts.isEmpty {
            changeNotice = "教务数据有变动：\n" + changeParts.joined(separator: "\n")
                + "\n已自动写入本地，无需确认。"
            appendChangeLog(changeParts.joined(separator: "；"))
        }
        if sessionExpired {
            // 会话失效（G5）：落回未登录态（各页随即只显示登录引导、不渲染
            // 缓存，S2），清掉锁屏/小组件/已排提醒等登录态外显，弹登录页
            // 重新登录（凭据已保留，可解锁登录）；原因写进登录页内提示（S3），
            // 不再叠父视图 alert。内存与本地缓存保留，同一学号重登后作兜底。
            pendingCache = Cache(courses: courses, grades: grades, exams: exams,
                                 freeRooms: freeRooms, updatedAt: updatedAt,
                                 username: username.isEmpty ? nil : username)
            pendingTrainingPlan = trainingPlan
            trainingPlan = nil; coursePool = nil
            courses = []; grades = []; exams = []; freeRooms = []
            updatedAt = nil
            isLoggedIn = false
            stopAutoSync()
            changeNotice = nil
            reminderGeneration += 1
            Task { await LiveActivityManager.endAll() }
            clearWidgetShared()
            NotificationManager.cancelAll()
            loginErrorMessage = "教务会话已失效，请重新登录"
            showLoginPrompt = true
        } else if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
                + (succeeded > 0
                   ? "\n（其余数据已更新，失败部分保留本地缓存；「更新于」未推进）"
                   : "\n（已保留本地缓存）")
        }
    }

    // MARK: - 前台自动同步与变动 diff

    /// 前台自动同步间隔（3 分钟，与安卓版口径一致）。
    static let autoSyncInterval: TimeInterval = 3 * 60
    private var autoSyncTask: Task<Void, Never>?

    /// 启动前台自动同步循环（ContentView 在 scenePhase 变 active 时调用）。
    /// 未登录/开关关/截图模式不启动；已在跑则不重复启动。
    /// 循环内每轮再查登录态与开关，登出/关开关后即使没停循环也不会抓数据；
    /// 正在手动刷新（isLoading）时跳过本轮，与 refresh 的 generation
    /// 守卫一起防重入，不和手动刷新抢教务串行会话。
    func startAutoSync() {
        guard screenshotPage == nil, autoSyncEnabled, isLoggedIn,
              autoSyncTask == nil else { return }
        let interval = Self.autoSyncInterval
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    nanoseconds: UInt64(interval * 1_000_000_000))
                if Task.isCancelled { return }
                guard let self else { return }
                guard self.isLoggedIn, self.autoSyncEnabled, !self.isLoading else {
                    continue
                }
                await self.refresh()
            }
        }
    }

    /// 停止自动同步循环（进后台/登出/关开关时调用）；前台恢复时重新启动，
    /// 间隔从恢复时刻重新计时，不在后台偷跑、不补跑错过的轮次。
    func stopAutoSync() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
    }

    /// 单域变动摘要（如「成绩新增 1 条、变更 2 条」）；无变动返回 nil。
    /// 旧数据为空视为首次载入（登录后第一拉），不算变动、不弹窗打扰；
    /// 按 id 对比：新 id 为新增、同 id 内容不同为变更、旧 id 消失为减少。
    private static func changeSummary<T: Identifiable & Equatable>(
        label: String, old: [T], new: [T]
    ) -> String? where T.ID == String {
        guard !old.isEmpty else { return nil }
        // id 重复时保留首条，避免 Dictionary(uniqueKeysWithValues:) 崩溃。
        let oldByID = Dictionary(old.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        let newByID = Dictionary(new.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        let added = newByID.keys.filter { oldByID[$0] == nil }.count
        let changed = newByID.filter { oldByID[$0.key] != nil && oldByID[$0.key] != $0.value }.count
        let removed = oldByID.keys.filter { newByID[$0] == nil }.count
        var parts: [String] = []
        if added > 0 { parts.append("新增 \(added) 条") }
        if changed > 0 { parts.append("变更 \(changed) 条") }
        if removed > 0 { parts.append("减少 \(removed) 条") }
        guard !parts.isEmpty else { return nil }
        return label + parts.joined(separator: "、")
    }

    // MARK: - 本地缓存（未登录不发布，登录成功后恢复作刷新兜底）

    private struct Cache: Codable {
        var courses: [Course]; var grades: [Grade]
        var exams: [Exam]; var freeRooms: [FreeRoom]; var updatedAt: Date?
        /// 缓存归属学号；旧版缓存无此字段解码为 nil，归属不明则不恢复（防串号）。
        var username: String?
    }

    private func saveCache() {
        let cache = Cache(courses: courses, grades: grades, exams: exams,
                          freeRooms: freeRooms, updatedAt: updatedAt,
                          username: username.isEmpty ? nil : username)
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: Keys.cache)
        }
    }

    private static func readCache(defaults: UserDefaults, key: String) -> Cache? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: data)
    }

    /// 登录成功后才把扣住的缓存恢复进已发布数组（S2），且仅当学号与缓存
    /// 归属一致；恢复后随即 refresh 全量覆盖，刷新失败时作已登录兜底。
    private func restorePendingCache(for name: String) {
        // 培养方案缓存同口径：学号一致才恢复，不一致丢弃防串号。
        if let plan = pendingTrainingPlan, plan.username == name {
            trainingPlan = plan
        }
        pendingTrainingPlan = nil
        guard let cache = pendingCache, cache.username == name else {
            pendingCache = nil
            return
        }
        pendingCache = nil
        courses = cache.courses; grades = cache.grades
        exams = cache.exams; freeRooms = cache.freeRooms
        updatedAt = cache.updatedAt
    }

    // MARK: - 上课提醒

    /// 开/关上课提醒（供 View 的 Toggle 调用，不要直接给 classReminder 赋值）。
    /// 开：请求通知权限，被拒则开关回关并报错；获准后立即按当前课表排程。
    /// 关：取消全部上课提醒。
    func setClassReminder(_ on: Bool) async {
        if on {
            let granted = await NotificationManager.requestAuthorization()
            guard granted else {
                reminderGeneration += 1
                classReminder = false
                errorMessage = "通知权限未开启，无法使用上课提醒，请在系统设置中允许知课发送通知"
                await NotificationManager.cancelClassReminders()
                return
            }
            classReminder = true
            await rescheduleClassReminders()
        } else {
            reminderGeneration += 1
            classReminder = false
            await NotificationManager.cancelClassReminders()
        }
    }

    /// 回前台/启动时复核通知权限（G9）：用户在系统设置里关掉通知后，
    /// 上课提醒开关回弹为关并取消已排提醒，不留「开关开着却收不到」的假开启。
    /// 返回最新权限状态，供铃铛/横幅同步显示。静默回弹，不弹窗打扰。
    @discardableResult
    func reconcileNotificationPermission() async -> UNAuthorizationStatus {
        let status = await NotificationManager.authorizationStatus()
        if classReminder, status == .denied {
            reminderGeneration += 1
            classReminder = false
            await NotificationManager.cancelClassReminders()
        }
        return status
    }

    /// 按当前课表重排未来 7 天的上课提醒：先取消旧的，再按节次时间表排新的。
    /// 开关关/未登录/无通知权限时只取消不排，避免假开启与无权限排程。
    func rescheduleClassReminders() async {
        reminderGeneration += 1
        let generation = reminderGeneration
        await NotificationManager.cancelClassReminders()
        guard generation == reminderGeneration, classReminder, isLoggedIn else { return }
        let status = await NotificationManager.authorizationStatus()
        guard generation == reminderGeneration, classReminder, isLoggedIn,
              NotificationManager.isAuthorized(status) else { return }
        for item in CourseSchedule.upcomingStarts(courses: mergedCourses, from: Date(), days: 7)
            .prefix(NotificationBudget.classCap) {
            await NotificationManager.scheduleClassReminder(course: item.course, start: item.start,
                                                      minutesBefore: reminderMinutes)
        }
    }

    // MARK: - 考试提醒

    /// 考试提醒通知 identifier 前缀，只清这一类、不误伤上课提醒。
    static let examReminderPrefix = "zk.exam."

    /// 按 examReminderDays 重排未来考试本地通知：先清旧的 zk.exam. 再排新的。
    /// 排期条件：已登录且通知已授权（上课提醒开着必然已授权；上课提醒关
    /// 但权限仍在时考试提醒照常排）。未授权只清不排，不假装已排。
    /// 提前时刻已过的考试跳过（不补发即时通知，避免每次刷新重复打扰）；
    /// 只排最近 10 场（NotificationBudget：课程36+考试10+作业10≤56，留余量防超 iOS 64 条上限；回前台/同步后滚动补齐）。
    func rescheduleExamReminders() async {
        // 截图模式不碰真实通知中心（演示数据不产生真实提醒）。
        guard screenshotPage == nil else { return }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let staleIDs = pending.map { $0.identifier }
            .filter { $0.hasPrefix(Self.examReminderPrefix) }
        if !staleIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: staleIDs)
        }
        guard isLoggedIn, examReminderEnabled else { return }
        let status = await NotificationManager.authorizationStatus()
        guard isLoggedIn, examReminderEnabled,
              NotificationManager.isAuthorized(status) else { return }
        let now = Date()
        let lead = TimeInterval(examReminderDays) * 24 * 60 * 60
        let upcoming = exams.filter { $0.date > now }
            .sorted { $0.date < $1.date }
            .prefix(NotificationBudget.examCap)
        for exam in upcoming {
            let fire = exam.date.addingTimeInterval(-lead)
            guard fire > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "考试提醒：\(exam.courseName)"
            var parts = [ZKFormat.dateTime(exam.date)]
            if !exam.room.isEmpty { parts.append(exam.room) }
            if !exam.seat.isEmpty { parts.append("座位 \(exam.seat)") }
            content.body = parts.joined(separator: " · ")
            content.sound = .default
            let comps = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let request = UNNotificationRequest(
                identifier: "\(Self.examReminderPrefix)\(exam.id)",
                content: content, trigger: trigger)
            try? await center.add(request)
        }
    }

    // MARK: - Widget 共享

    /// 把合并课表（教务+自加）写进 App Group，供 WidgetKit 小组件读取；
    /// 小组件只读 [Course] 形态，自加课随合并结果自然进入五种组件。
    private func shareToWidget(coursesOverride: [Course]? = nil) {
        guard let shared = UserDefaults(suiteName: Keys.widgetSuite),
              let data = try? JSONEncoder().encode(coursesOverride ?? mergedCourses) else {
            widgetShareOK = false
            return
        }
        shared.set(data, forKey: Keys.widgetCourses)
        if let examData = try? JSONEncoder().encode(exams) {
            shared.set(examData, forKey: Keys.widgetExams)
        }
        shared.set(Date().timeIntervalSince1970, forKey: "zk.sharedAt")
        // 回读校验：App Group entitlement 缺失时写入会静默丢失，这里如实暴露。
        widgetShareOK = shared.data(forKey: Keys.widgetCourses) == data
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func clearWidgetShared() {
        guard let shared = UserDefaults(suiteName: Keys.widgetSuite) else { return }
        shared.removeObject(forKey: Keys.widgetCourses)
        shared.removeObject(forKey: Keys.widgetExams)
        shared.removeObject(forKey: "zk.sharedAt")
        widgetShareOK = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - 通知中心 / 个人信息 / 学习通 / 天气（第二/三批）

    private static func decode<T: Decodable>(_ type: T.Type, defaults: UserDefaults,
                                             key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    /// 拉教务通知并与变动留档合并（上限200去重，已读状态保留）。
    func refreshNotices() async {
        guard isLoggedIn, noticesEnabled else { return }
        if screenshotPage != nil {
            notices = (try? await service.fetchNotices()) ?? []
            return
        }
        do {
            let fetched = try await service.fetchNotices()
            let readIDs = Set(notices.filter(\.isRead).map(\.id))
            let logs = notices.filter(\.isChangeLog)
            var merged = fetched.map { notice -> AcademicNotice in
                var n = notice
                n.isRead = readIDs.contains(n.id)
                n.body = notices.first { $0.id == n.id }?.body ?? n.body
                return n
            }
            merged += logs.filter { log in !merged.contains { $0.id == log.id } }
            notices = Array(merged.prefix(200))
            persist(notices, key: Keys.notices)
        } catch {
            // 失败保留本地通知，不清空、不刷屏报错（通知页下拉时由页面提示）。
            if notices.isEmpty {
                notices = Self.decode([AcademicNotice].self, defaults: defaults,
                                      key: Keys.notices) ?? []
            }
        }
    }

    func markNoticeRead(_ id: String) {
        guard let index = notices.firstIndex(where: { $0.id == id }) else { return }
        notices[index].isRead = true
        persist(notices, key: Keys.notices)
        Task { await loadNoticeDetail(id: id) }
    }

    func loadNoticeDetail(id: String) async {
        guard isLoggedIn, let index = notices.firstIndex(where: { $0.id == id }),
              !notices[index].isChangeLog, notices[index].body.isEmpty else { return }
        if let detail = try? await service.fetchNoticeDetail(id: id) {
            notices[index].body = detail.body
            notices[index].attachment = detail.attachment
            if !detail.title.isEmpty { notices[index].title = detail.title }
            persist(notices, key: Keys.notices)
        }
    }

    /// 变动留档进通知中心（上限50条，同安卓）+ 可选本地通知。
    func appendChangeLog(_ text: String) {
        let entry = AcademicNotice(
            id: "change-\(Int(Date().timeIntervalSince1970))",
            title: "教务数据变动", dateText: ZKFormat.dateTime(Date()),
            body: text, isRead: false, isChangeLog: true)
        notices = Array(([entry] + notices).prefix(200))
        persist(notices, key: Keys.notices)
        if changeReminder, screenshotPage == nil {
            Task { await Self.postLocalNotice(title: "教务数据变动", body: text) }
        }
    }

    private static func postLocalNotice(title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        let status = await NotificationManager.authorizationStatus()
        guard NotificationManager.isAuthorized(status) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "zk.change.\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        try? await center.add(request)
    }

    func refreshProfile() async {
        guard isLoggedIn else { return }
        profileFields = (try? await service.fetchProfile()) ?? profileFields
        cetFields = (try? await service.fetchCET()) ?? cetFields
    }

    /// 培养方案同步（修读树/沙盘页进入时调用，10 分钟节流同安卓 TTL）：
    /// 成功写入单数据层并落本地缓存（带学号归属）；失败/空结果保留
    /// 上次快照，无快照时页面走本地派生，原因写 trainingPlanMessage
    /// 如实标注，不把失败伪装成已接入。
    func refreshTrainingPlan(force: Bool = false) async {
        guard gradePlanEnabled else { return }
        if screenshotPage != nil {
            if trainingPlan == nil {
                trainingPlan = try? await service.fetchTrainingPlan()
            }
            return
        }
        guard isLoggedIn else { return }
        if !force, let last = lastTrainingPlanFetch,
           Date().timeIntervalSince(last) < 600 {
            return
        }
        lastTrainingPlanFetch = Date()
        do {
            var snapshot = try await service.fetchTrainingPlan()
            guard isLoggedIn else { return }
            guard !snapshot.planCourses.isEmpty else {
                trainingPlanMessage = "培养方案本次返回为空，已保留"
                    + (trainingPlan == nil ? "本地派生" : "上次培养方案")
                return
            }
            snapshot.username = username.isEmpty ? nil : username
            if snapshot.fetchedAt == nil { snapshot.fetchedAt = Date() }
            trainingPlan = snapshot
            trainingPlanMessage = nil
            persist(snapshot, key: Keys.trainingPlan)
        } catch {
            guard isLoggedIn else { return }
            trainingPlanMessage = error.localizedDescription + "（已保留"
                + (trainingPlan == nil ? "本地派生，分类与要求未知" : "上次培养方案")
                + "）"
        }
    }

    /// 选课课程池同步（只读，90 秒节流同安卓 TTL）：接口不可得时
    /// 保留上次可用池；从未取到则存不可得快照供页面标注原因并走
    /// 本地推导。永不代选、不提交。
    func refreshCoursePool(force: Bool = false) async {
        guard courseSelectionEnabled else { return }
        if screenshotPage != nil {
            if coursePool == nil {
                coursePool = try? await service.fetchCoursePool()
            }
            return
        }
        guard isLoggedIn else { return }
        if !force, let last = lastCoursePoolFetch,
           Date().timeIntervalSince(last) < 90 {
            return
        }
        lastCoursePoolFetch = Date()
        do {
            var snapshot = try await service.fetchCoursePool()
            guard isLoggedIn else { return }
            snapshot.username = username.isEmpty ? nil : username
            if snapshot.available {
                coursePool = snapshot
                coursePoolMessage = nil
            } else if let existing = coursePool, existing.available {
                coursePoolMessage = snapshot.reasonText
                    + "（已保留上次可选课程，只读展示）"
            } else {
                coursePool = snapshot
                coursePoolMessage = snapshot.reasonText
                    + "；下方为本地推导（本学期已选与培养计划未修），非教务可选池"
            }
        } catch {
            guard isLoggedIn else { return }
            coursePoolMessage = error.localizedDescription + "（已保留"
                + (coursePool?.available == true ? "上次可选课程" : "本地推导展示")
                + "）"
        }
    }

    /// 学习通只读同步：失败保留上次条目并如实提示（限流冷却口径）。
    func refreshChaoxing() async {
        guard chaoxingEnabled, screenshotPage == nil else { return }
        do {
            let fetched = try await ChaoxingService.shared.fetchItems()
            let ignoredIDs = Set(chaoxingItems.filter(\.ignored).map(\.id))
            chaoxingItems = fetched.map { item in
                var copy = item
                copy.ignored = ignoredIDs.contains(copy.id)
                return copy
            }
            chaoxingMessage = nil
            persist(chaoxingItems, key: Keys.chaoxingItems)
            await rescheduleHomeworkReminders()
        } catch {
            chaoxingMessage = error.localizedDescription + "（已保留上次数据）"
            if chaoxingItems.isEmpty {
                chaoxingItems = Self.decode([ChaoxingItem].self, defaults: defaults,
                                            key: Keys.chaoxingItems) ?? []
            }
        }
    }

    func toggleChaoxingIgnore(_ id: String) {
        guard let index = chaoxingItems.firstIndex(where: { $0.id == id }) else { return }
        chaoxingItems[index].ignored.toggle()
        persist(chaoxingItems, key: Keys.chaoxingItems)
        Task { await rescheduleHomeworkReminders() }
    }

    /// 作业截止提醒：提前24h，忽略/逾期超14天不排（ReminderPlan 纯计算）。
    func rescheduleHomeworkReminders() async {
        guard screenshotPage == nil else { return }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix("zk.homework.") }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        guard homeworkReminder, chaoxingEnabled else { return }
        let status = await NotificationManager.authorizationStatus()
        guard NotificationManager.isAuthorized(status) else { return }
        for plan in ReminderPlan.homeworkFireDates(items: chaoxingItems).prefix(NotificationBudget.homeworkCap) {
            let content = UNMutableNotificationContent()
            content.title = "作业截止提醒：\(plan.item.title)"
            content.body = plan.item.courseName
            content.sound = .default
            let comps = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: plan.fire)
            let request = UNNotificationRequest(
                identifier: "zk.homework.\(plan.item.id)", content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
        }
    }

    /// 天气刷新：定位失败如实提示并保留缓存，不编造位置。
    func refreshWeather(location: LocationProvider) async {
        guard weatherEnabled else { return }
        if weather == nil {
            weather = Self.decode(WeatherSnapshot.self, defaults: defaults, key: Keys.weatherCache)
        }
        guard let coordinate = await location.requestOnce() else {
            weatherMessage = "定位未开启或暂未取到位置，已保留上次天气；请在系统设置允许定位后重试"
            return
        }
        do {
            let snapshot = try await WeatherService.fetch(
                latitude: coordinate.latitude, longitude: coordinate.longitude,
                placeName: "当前位置")
            weather = snapshot
            weatherMessage = nil
            persist(snapshot, key: Keys.weatherCache)
        } catch {
            weatherMessage = error.localizedDescription + "（已保留上次天气）"
        }
    }

    /// 今日课程（合并口径：含自加课，开关关时只剩教务课），概览 KPI/
    /// 下一节/今日列表统一消费。
    var todayCourses: [Course] {
        return mergedCourses.filter { CourseSchedule.isActive($0, on: Date()) }.sorted { $0.startPeriod < $1.startPeriod }
    }

    /// 学分加权平均分。
    var gpa: Double {
        GradeMath.weightedAverage(grades)
    }
}
