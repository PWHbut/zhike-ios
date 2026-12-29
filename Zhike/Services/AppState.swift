import Foundation
import SwiftUI
import WidgetKit

@MainActor
final class AppState: ObservableObject {
    @Published var isLoggedIn = false
    @Published var username = ""
    /// Keychain 里是否有已保存凭据（供登录页决定是否显示生物识别入口）。
    /// 有凭据不等于已登录：启动时不自动登录，必须经密码或生物识别。
    @Published private(set) var hasSavedCredentials = false
    @Published var courses: [Course] = []
    @Published var grades: [Grade] = []
    @Published var exams: [Exam] = []
    @Published var freeRooms: [FreeRoom] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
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
                if liveActivity { Task { await LiveActivityManager.startOrUpdate(courses: courses) } }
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

    private let service: AcademicService
    private let defaults: UserDefaults
    private let keychainService: String

    /// refresh 并发守卫：只有最新一轮 refresh 的结果可以写回状态。
    private var refreshGeneration = 0
    /// 提醒重排守卫：关开关/新一轮重排使旧重排失效，防止取消与排程互相覆盖。
    private var reminderGeneration = 0

    /// 正式运行走 LiveAcademicService 真实教务；演示数据仅测试注入。
    /// service / defaults / keychainService 可注入，单元测试用独立实例隔离真实数据。
    init(service: AcademicService = LiveAcademicService(),
         defaults: UserDefaults = .standard,
         keychainService: String = "com.zhike.app.credentials") {
        self.service = service
        self.defaults = defaults
        self.keychainService = keychainService

        // 读回设置（init 内赋值不触发 didSet，不会误写/误排程）。
        // 上课提醒默认关：开启须经 setClassReminder 请求通知权限，避免"开关开着却没权限"的假开启。
        biometricLogin = defaults.object(forKey: Keys.biometricLogin) as? Bool ?? true
        classReminder = defaults.object(forKey: Keys.classReminder) as? Bool ?? false
        liveActivity = defaults.object(forKey: Keys.liveActivity) as? Bool ?? true
        reminderMinutes = min(max(defaults.object(forKey: Keys.reminderMinutes) as? Int ?? 15, 0), 60)

        // 只预填学号、暴露"有已保存凭据"，不自动登录（否则绕过 Face ID）。
        loadCache()
        if let saved = KeychainStore.load(service: keychainService) {
            username = saved.username
            hasSavedCredentials = true
        }
    }

    func login(username: String, password: String, captcha: String = "") async {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !password.isEmpty else {
            errorMessage = "账号或密码为空"
            return
        }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            try await service.login(username: name, password: password, captcha: captcha)
            let saved = KeychainStore.save(username: name, password: password, service: keychainService)
            hasSavedCredentials = saved
            self.username = name
            isLoggedIn = true
            await refresh()
            if !saved && errorMessage == nil {
                errorMessage = "登录成功，但凭据保存失败，下次打开需重新输入密码"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func fetchCaptcha() async throws -> Data {
        try await service.fetchCaptcha()
    }

    /// 生物识别解锁：验证通过后用已保存凭据真正登录教务，成功才置 isLoggedIn。
    func biometricUnlock() async -> Bool {
        guard biometricLogin, let saved = KeychainStore.load(service: keychainService) else {
            return false
        }
        guard await BiometricAuth.authenticate() else { return false }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            try await service.loginAutoCaptcha(username: saved.username, password: saved.password)
            username = saved.username
            hasSavedCredentials = true
            isLoggedIn = true
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func logout() {
        refreshGeneration += 1        // 使进行中的 refresh 结果作废，不回填已清数据
        reminderGeneration += 1
        KeychainStore.clear(service: keychainService)
        hasSavedCredentials = false
        isLoggedIn = false
        isLoading = false
        username = ""
        updatedAt = nil
        errorMessage = nil
        courses = []; grades = []; exams = []; freeRooms = []
        defaults.removeObject(forKey: Keys.cache)
        Task { await LiveActivityManager.endAll() }
        clearWidgetShared()
        NotificationManager.cancelAll()
    }

    func refresh() async {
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
        do { let value = try await service.fetchCourses()
             guard generation == refreshGeneration else { return }
             courses = value; succeeded += 1
        } catch { failures.append("课表：\(error.localizedDescription)") }
        do { let value = try await service.fetchGrades()
             guard generation == refreshGeneration else { return }
             grades = value; succeeded += 1
        } catch { failures.append("成绩：\(error.localizedDescription)") }
        do { let value = try await service.fetchExams()
             guard generation == refreshGeneration else { return }
             exams = value; succeeded += 1
        } catch { failures.append("考试：\(error.localizedDescription)") }
        do { let value = try await service.fetchFreeRooms()
             guard generation == refreshGeneration else { return }
             freeRooms = value; succeeded += 1
        } catch { failures.append("空闲教室：\(error.localizedDescription)") }
        guard generation == refreshGeneration else { return }
        if succeeded > 0 {
            updatedAt = Date()
            saveCache()
            shareToWidget()
            Task { await LiveActivityManager.startOrUpdate(courses: courses) }
            await rescheduleClassReminders()
        }
        if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
                + (succeeded > 0 ? "\n（其余数据已更新，失败部分保留本地缓存）" : "\n（已保留本地缓存）")
        }
    }

    // MARK: - 本地缓存（冷启动先画缓存，刷新失败不丢）

    private struct Cache: Codable {
        var courses: [Course]; var grades: [Grade]
        var exams: [Exam]; var freeRooms: [FreeRoom]; var updatedAt: Date?
    }

    private func saveCache() {
        let cache = Cache(courses: courses, grades: grades, exams: exams,
                          freeRooms: freeRooms, updatedAt: updatedAt)
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: Keys.cache)
        }
    }

    private func loadCache() {
        guard let data = defaults.data(forKey: Keys.cache),
              let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return }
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

    /// 按当前课表重排未来 7 天的上课提醒：先取消旧的，再按节次时间表排新的。
    /// 开关关/未登录/无通知权限时只取消不排，避免假开启与无权限排程。
    func rescheduleClassReminders() async {
        reminderGeneration += 1
        let generation = reminderGeneration
        await NotificationManager.cancelClassReminders()
        guard generation == reminderGeneration, classReminder, isLoggedIn else { return }
        let status = await NotificationManager.authorizationStatus()
        guard generation == reminderGeneration, classReminder, isLoggedIn,
              status == .authorized || status == .provisional else { return }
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
