import Foundation

/// 教务数据层接口。安卓版对应 Python urp.py；真实实现见 LiveAcademicService。
protocol AcademicService {
    /// 取验证码图片（绑定当前会话，登录前调用）。
    func fetchCaptcha() async throws -> Data
    func login(username: String, password: String, captcha: String) async throws
    /// 生物识别解锁用：自动识别验证码登录（失败重试），无需用户手输。
    func loginAutoCaptcha(username: String, password: String) async throws
    func fetchCourses() async throws -> [Course]
    func fetchGrades() async throws -> [Grade]
    func fetchExams() async throws -> [Exam]
    func fetchFreeRooms() async throws -> [FreeRoom]
}

extension AcademicService {
    func loginAutoCaptcha(username: String, password: String) async throws {
        try await login(username: username, password: password, captcha: "")
    }
}

/// 演示数据：仅单元测试/预览用，正式运行走 LiveAcademicService。
struct MockAcademicService: AcademicService {
    func fetchCaptcha() async throws -> Data { Data() }
    func login(username: String, password: String, captcha: String) async throws {
        try await Task.sleep(nanoseconds: 400_000_000)
        if username.isEmpty || password.isEmpty { throw AcademicError.loginFailed("账号或密码为空") }
    }
    func fetchCourses() async throws -> [Course] {
        [
            Course(id: "c1", name: "高等数学", teacher: "示例教师", room: "一教 301", weekday: 1, startPeriod: 1, endPeriod: 2, weeks: "1-16周", colorIndex: 0),
            Course(id: "c2", name: "大学英语", teacher: "示例教师", room: "二教 205", weekday: 1, startPeriod: 3, endPeriod: 4, weeks: "1-16周", colorIndex: 1),
            Course(id: "c3", name: "马克思主义基本原理", teacher: "示例教师", room: "三教 102", weekday: 2, startPeriod: 1, endPeriod: 2, weeks: "1-16周", colorIndex: 2),
            Course(id: "c4", name: "工程力学", teacher: "示例教师", room: "一教 405", weekday: 3, startPeriod: 5, endPeriod: 6, weeks: "1-12周", colorIndex: 3),
            Course(id: "c5", name: "大学生职业核心能力", teacher: "示例教师", room: "二教 310", weekday: 4, startPeriod: 3, endPeriod: 4, weeks: "1-8周", colorIndex: 4)
        ]
    }
    func fetchGrades() async throws -> [Grade] {
        [
            Grade(id: "g1", courseName: "高等数学", score: 88, credit: 5, term: "2026-2027 第1学期"),
            Grade(id: "g2", courseName: "大学英语", score: 92, credit: 3, term: "2026-2027 第1学期"),
            Grade(id: "g3", courseName: "工程力学", score: 85, credit: 3.5, term: "2026-2027 第1学期")
        ]
    }
    func fetchExams() async throws -> [Exam] {
        [Exam(id: "e1", courseName: "高等数学", date: Date().addingTimeInterval(7 * 86400), room: "一教 301", seat: "12")]
    }
    func fetchFreeRooms() async throws -> [FreeRoom] {
        [
            FreeRoom(id: "r1", building: "一教", room: "301", capacity: 80, freePeriods: "5-8节"),
            FreeRoom(id: "r2", building: "二教", room: "205", capacity: 60, freePeriods: "全天"),
            FreeRoom(id: "r3", building: "图书馆", room: "自习室 A", capacity: 120, freePeriods: "1-10节")
        ]
    }
}
