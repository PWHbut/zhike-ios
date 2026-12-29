import Foundation

/// 教务数据层接口。安卓版对应 Python 的 urp.py / app.py 本地服务；
/// iOS 版需把登录、课表、成绩、考试、空闲教室的请求逻辑逐个移植为 Swift。
protocol AcademicService {
    func login(username: String, password: String) async throws
    func fetchCourses() async throws -> [Course]
    func fetchGrades() async throws -> [Grade]
    func fetchExams() async throws -> [Exam]
    func fetchFreeRooms() async throws -> [FreeRoom]
}

/// 真实教务实现（待移植）：验证码识别、会话保持、串行请求与限流口径
/// 须与安卓正式版一致，移植完成前不假装可用。
struct LiveAcademicService: AcademicService {
    func login(username: String, password: String) async throws { throw AcademicError.notConfigured }
    func fetchCourses() async throws -> [Course] { throw AcademicError.notConfigured }
    func fetchGrades() async throws -> [Grade] { throw AcademicError.notConfigured }
    func fetchExams() async throws -> [Exam] { throw AcademicError.notConfigured }
    func fetchFreeRooms() async throws -> [FreeRoom] { throw AcademicError.notConfigured }
}

/// 演示数据：让第一版在模拟器/真机上能完整走通界面与交互。
struct MockAcademicService: AcademicService {
    func login(username: String, password: String) async throws {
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
