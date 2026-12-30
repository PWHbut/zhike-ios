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
                if isLoggedIn { Task { await LiveActivityManager.startOrUpdate(courses: courses) } }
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

    private enum Keys {
        static let biometricLogin = "zk.biometricLogin"
        static let classReminder = "zk.classReminder"
        static let liveActivity = "zk.liveActivity"
        static let reminderMinutes = "zk.reminderMinutes"
        static let widgetCourses = "zk.courses"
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
         screenshotPage: ScreenshotPage? = ScreenshotPage.current) {
        self.screenshotPage = screenshotPage
        if screenshotPage != nil {
            // 截图模式：演示服务 + 独立存储域（先清空），与真实数据完全隔离。
            self.service = MockAcademicService()
            let suite = UserDefaults(suiteName: "com.zhike.app.screenshots") ?? .standard
            suite.removePersistentDomain(forName: "com.zhike.app.screenshots")
            self.defaults = suite
            self.keychainService = "com.zhike.app.screenshots.credentials"
            biometricLogin = true
            classReminder = false
            liveActivity = false
            reminderMinutes = 15
            pendingCache = nil
            username = screenshotPage == .login ? "" : "演示账号"
            return
        }
        self.service = service
        self.defaults = defaults
        self.keychainService = keychainService

        // 读回设置（init 内赋值不触发 didSet，不会误写/误排程）。
        // 上课提醒默认关：开启须经 setClassReminder 请求通知权限，避免"开关开着却没权限"的假开启。
        biometricLogin = defaults.object(forKey: Keys.biometricLogin) as? Bool ?? true
        classReminder = defaults.object(forKey: Keys.classReminder) as? Bool ?? false
        liveActivity = defaults.object(forKey: Keys.liveActivity) as? Bool ?? true
        reminderMinutes = min(max(defaults.object(forKey: Keys.reminderMinutes) as? Int ?? 15, 0), 60)

        // 只预填学号、暴露"有已保存凭据"，不自动登录（否则绕过解锁登录）。
        // 缓存只读进 pendingCache 不发布（S2），未登录不渲染上次的课表/成绩/考试。
        pendingCache = Self.readCache(defaults: defaults, key: Keys.cache)
        if let saved = KeychainStore.load(service: keychainService) {
            username = saved.username
            hasSavedCredentials = true
        }
    }

    /// 截图模式注入演示数据（登录页除外，保持未登录态）。
    /// 只填内存状态：不落缓存、不共享小组件、不排通知、不挂灵动岛。
    func prepareScreenshotDemoData() async {
        guard let screenshotPage, screenshotPage != .login else { return }
        courses = (try? await service.fetchCourses()) ?? []
        grades = (try? await service.fetchGrades()) ?? []
        exams = (try? await service.fetchExams()) ?? []
        freeRooms = (try? await service.fetchFreeRooms()) ?? []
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
        isLoggedIn = false
        isLoading = false
        updatedAt = nil
        errorMessage = nil
        loginErrorMessage = nil
        showLoginPrompt = false
        courses = []; grades = []; exams = []; freeRooms = []
        pendingCache = nil
        defaults.removeObject(forKey: Keys.cache)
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
        do { let value = try await service.fetchCourses()
             guard generation == refreshGeneration else { return }
             courses = value; succeeded += 1
        } catch { note("课表", error) }
        do { let value = try await service.fetchGrades()
             guard generation == refreshGeneration else { return }
             grades = value; succeeded += 1
        } catch { note("成绩", error) }
        do { let value = try await service.fetchExams()
             guard generation == refreshGeneration else { return }
             exams = value; succeeded += 1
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
                    Task { await LiveActivityManager.startOrUpdate(courses: courses) }
                }
                await rescheduleClassReminders()
            }
        }
        if sessionExpired {
            // 会话失效（G5）：落回未登录态（各页随即只显示登录引导、不渲染
            // 缓存，S2），清掉锁屏/小组件/已排提醒等登录态外显，弹登录页
            // 重新登录（凭据已保留，可解锁登录）；原因写进登录页内提示（S3），
            // 不再叠父视图 alert。内存与本地缓存保留，同一学号重登后作兜底。
            pendingCache = Cache(courses: courses, grades: grades, exams: exams,
                                 freeRooms: freeRooms, updatedAt: updatedAt,
                                 username: username.isEmpty ? nil : username)
            courses = []; grades = []; exams = []; freeRooms = []
            updatedAt = nil
            isLoggedIn = false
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
        for item in CourseSchedule.upcomingStarts(courses: courses, from: Date(), days: 7) {
            NotificationManager.scheduleClassReminder(course: item.course, start: item.start,
                                                      minutesBefore: reminderMinutes)
        }
    }

    // MARK: - Widget 共享

    /// 把课程写进 App Group，供 WidgetKit 小组件读取。
    private func shareToWidget() {
        guard let shared = UserDefaults(suiteName: Keys.widgetSuite),
              let data = try? JSONEncoder().encode(courses) else {
            widgetShareOK = false
            return
        }
        shared.set(data, forKey: Keys.widgetCourses)
        shared.set(Date().timeIntervalSince1970, forKey: "zk.sharedAt")
        // 回读校验：App Group entitlement 缺失时写入会静默丢失，这里如实暴露。
        widgetShareOK = shared.data(forKey: Keys.widgetCourses) == data
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func clearWidgetShared() {
        guard let shared = UserDefaults(suiteName: Keys.widgetSuite) else { return }
        shared.removeObject(forKey: Keys.widgetCourses)
        shared.removeObject(forKey: "zk.sharedAt")
        widgetShareOK = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    var todayCourses: [Course] {
        return courses.filter { CourseSchedule.isActive($0, on: Date()) }.sorted { $0.startPeriod < $1.startPeriod }
    }

    /// 学分加权平均分。
    var gpa: Double {
        GradeMath.weightedAverage(grades)
    }
}
