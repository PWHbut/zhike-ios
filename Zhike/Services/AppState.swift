import Foundation
import SwiftUI
import WidgetKit

@MainActor
final class AppState: ObservableObject {
    @Published var isLoggedIn = false
    @Published var username = ""
    @Published var courses: [Course] = []
    @Published var grades: [Grade] = []
    @Published var exams: [Exam] = []
    @Published var freeRooms: [FreeRoom] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var updatedAt: Date?

    @AppStorage("zk.biometricLogin") var biometricLogin = true
    @AppStorage("zk.classReminder") var classReminder = true
    @AppStorage("zk.reminderMinutes") var reminderMinutes = 15

    // 第一版先用演示数据走通界面；教务移植完成后切到 LiveAcademicService。
    private let service: AcademicService = MockAcademicService()

    init() {
        if let saved = KeychainStore.load() {
            username = saved.username
            isLoggedIn = true
        }
    }

    func login(username: String, password: String) async {
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            try await service.login(username: username, password: password)
            KeychainStore.save(username: username, password: password)
            self.username = username
            isLoggedIn = true
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func biometricUnlock() async -> Bool {
        guard biometricLogin, KeychainStore.load() != nil else { return false }
        let ok = await BiometricAuth.authenticate()
        if ok { isLoggedIn = true; await refresh() }
        return ok
    }

    func logout() {
        KeychainStore.clear()
        isLoggedIn = false
        courses = []; grades = []; exams = []; freeRooms = []
        NotificationManager.cancelAll()
    }

    func refresh() async {
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            async let c = service.fetchCourses()
            async let g = service.fetchGrades()
            async let e = service.fetchExams()
            async let r = service.fetchFreeRooms()
            courses = try await c; grades = try await g
            exams = try await e; freeRooms = try await r
            updatedAt = Date()
            shareToWidget()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 把今日课程写进 App Group，供 WidgetKit 小组件读取。
    private func shareToWidget() {
        guard let defaults = UserDefaults(suiteName: "group.com.zhike.app"),
              let data = try? JSONEncoder().encode(courses) else { return }
        defaults.set(data, forKey: "zk.courses")
        WidgetCenter.shared.reloadAllTimelines()
    }

    var todayCourses: [Course] {
        let wd = Calendar.current.component(.weekday, from: Date()) // 1=周日
        let mine = wd == 1 ? 7 : wd - 1
        return courses.filter { $0.weekday == mine }.sorted { $0.startPeriod < $1.startPeriod }
    }

    var gpa: Double {
        let totalCredit = grades.reduce(0) { $0 + $1.credit }
        guard totalCredit > 0 else { return 0 }
        return grades.reduce(0) { $0 + $1.score * $1.credit } / totalCredit
    }
}
