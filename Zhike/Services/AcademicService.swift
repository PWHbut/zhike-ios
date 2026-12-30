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
    /// 教务通知全量（安卓 /main/showNotice 口径，上限 200 去重）。
    func fetchNotices() async throws -> [AcademicNotice]
    func fetchNoticeDetail(id: String) async throws -> AcademicNotice
    /// 个人信息/学籍字段（敏感字段标记，界面默认回掩）。
    func fetchProfile() async throws -> [ProfileField]
    /// 四六级/等级考试行（标题-内容对）。
    func fetchCET() async throws -> [ProfileField]
}

extension AcademicService {
    func loginAutoCaptcha(username: String, password: String) async throws {
        try await login(username: username, password: password, captcha: "")
    }
    func fetchNotices() async throws -> [AcademicNotice] { [] }
    func fetchNoticeDetail(id: String) async throws -> AcademicNotice {
        AcademicNotice(id: id, title: "", dateText: "")
    }
    func fetchProfile() async throws -> [ProfileField] { [] }
    func fetchCET() async throws -> [ProfileField] { [] }
}

/// 演示数据：仅单元测试/预览/模拟器截图用，正式运行走 LiveAcademicService。
/// 全部为虚构示例（示例教师/演示教室），不含任何真实账号数据；
/// 课程覆盖周一至周日、周次拉满，保证任意日期截图概览/课表都有内容。
struct MockAcademicService: AcademicService {
    func fetchCaptcha() async throws -> Data { Data() }
    func login(username: String, password: String, captcha: String) async throws {
        try await Task.sleep(nanoseconds: 400_000_000)
        if username.isEmpty || password.isEmpty { throw AcademicError.loginFailed("账号或密码为空") }
    }
    func fetchCourses() async throws -> [Course] {
        [
            Course(id: "c1", name: "高等数学", teacher: "示例教师", room: "一教 301", weekday: 1, startPeriod: 1, endPeriod: 2, weeks: "1-24周", colorIndex: 0),
            Course(id: "c2", name: "大学英语", teacher: "示例教师", room: "二教 205", weekday: 1, startPeriod: 3, endPeriod: 4, weeks: "1-24周", colorIndex: 1),
            Course(id: "c3", name: "马克思主义基本原理", teacher: "示例教师", room: "三教 102", weekday: 2, startPeriod: 1, endPeriod: 2, weeks: "1-24周", colorIndex: 2),
            Course(id: "c4", name: "工程力学", teacher: "示例教师", room: "一教 405", weekday: 3, startPeriod: 5, endPeriod: 6, weeks: "1-24周", colorIndex: 3),
            Course(id: "c5", name: "大学生职业核心能力", teacher: "示例教师", room: "二教 310", weekday: 4, startPeriod: 3, endPeriod: 4, weeks: "1-24周", colorIndex: 4),
            Course(id: "c6", name: "大学物理", teacher: "示例教师", room: "实验楼 201", weekday: 5, startPeriod: 1, endPeriod: 2, weeks: "1-24周", colorIndex: 5),
            Course(id: "c7", name: "程序设计基础", teacher: "示例教师", room: "信息楼 502", weekday: 6, startPeriod: 3, endPeriod: 4, weeks: "1-24周", colorIndex: 6),
            Course(id: "c8", name: "体育", teacher: "示例教师", room: "体育馆", weekday: 7, startPeriod: 5, endPeriod: 6, weeks: "1-24周", colorIndex: 7),
            // 每天再补一门晚间课，概览「今日课程」任意星期都至少两门。
            Course(id: "c9", name: "形势与政策", teacher: "示例教师", room: "三教 201", weekday: CourseSchedule.appWeekday(for: Date()), startPeriod: 9, endPeriod: 10, weeks: "1-24周", colorIndex: 2)
        ]
    }
    func fetchGrades() async throws -> [Grade] {
        [
            Grade(id: "g1", courseName: "高等数学", score: 88, credit: 5, term: "2026-2027 第1学期"),
            Grade(id: "g2", courseName: "大学英语", score: 92, credit: 3, term: "2026-2027 第1学期"),
            Grade(id: "g3", courseName: "工程力学", score: 85, credit: 3.5, term: "2026-2027 第1学期"),
            Grade(id: "g4", courseName: "大学物理", score: 90, credit: 4, term: "2026-2027 第1学期"),
            Grade(id: "g5", courseName: "程序设计基础", score: 95, credit: 3, term: "2026-2027 第1学期"),
            Grade(id: "g6", courseName: "体育", score: 0, credit: 1, term: "2026-2027 第1学期",
                  gradeLevel: "优秀", hasNumericScore: false)
        ]
    }
    func fetchExams() async throws -> [Exam] {
        [
            Exam(id: "e1", courseName: "高等数学", date: Date().addingTimeInterval(7 * 86400), room: "一教 301", seat: "12"),
            Exam(id: "e2", courseName: "大学英语", date: Date().addingTimeInterval(10 * 86400), room: "二教 205", seat: "08")
        ]
    }
    func fetchFreeRooms() async throws -> [FreeRoom] {
        [
            FreeRoom(id: "r1", building: "一教", room: "301", capacity: 80, freePeriods: "5-8节"),
            FreeRoom(id: "r2", building: "二教", room: "205", capacity: 60, freePeriods: "全天"),
            FreeRoom(id: "r3", building: "图书馆", room: "自习室 A", capacity: 120, freePeriods: "1-10节"),
            FreeRoom(id: "r4", building: "三教", room: "102", capacity: 100, freePeriods: "3-6节"),
            FreeRoom(id: "r5", building: "实验楼", room: "201", capacity: 48, freePeriods: "7-10节")
        ]
    }
    func fetchNotices() async throws -> [AcademicNotice] {
        [AcademicNotice(id: "n1", title: "演示通知：期末考试安排已发布", dateText: "2026-12-30",
                        body: "演示正文（截图/测试数据，非真实教务通知）。")]
    }
    func fetchProfile() async throws -> [ProfileField] {
        [ProfileField(label: "姓名", value: "演示学生"),
         ProfileField(label: "学号", value: "0000000000", sensitive: true),
         ProfileField(label: "学院", value: "演示学院")]
    }
}
