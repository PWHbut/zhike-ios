import Foundation

struct Course: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var teacher: String
    var room: String
    var weekday: Int          // 1=周一 ... 7=周日
    var startPeriod: Int
    var endPeriod: Int
    var weeks: String
    var colorIndex: Int
}

struct Grade: Identifiable, Codable, Hashable {
    var id: String
    var courseName: String
    var score: Double
    var credit: Double
    var term: String
}

struct Exam: Identifiable, Codable, Hashable {
    var id: String
    var courseName: String
    var date: Date
    var room: String
    var seat: String
}

struct FreeRoom: Identifiable, Codable, Hashable {
    var id: String
    var building: String
    var room: String
    var capacity: Int
    var freePeriods: String
}

enum AcademicError: LocalizedError {
    case notConfigured
    case loginFailed(String)
    case network(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "教务接口尚未接入（待从安卓版移植）"
        case .loginFailed(let m): return "登录失败：\(m)"
        case .network(let m): return "网络错误：\(m)"
        }
    }
}
