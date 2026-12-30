import Foundation

/// 模拟器截图模式（仅 CI 截图用）：通过启动环境变量或启动参数指定页面，
/// App 改走演示数据（MockAcademicService）+ 隔离存储，不读真实账号、
/// 不连教务、不写小组件/通知。正常启动（无参数）完全不受影响。
///
/// 用法（simctl）：SIMCTL_CHILD_ZHIKE_SCREENSHOT_PAGE=overview
///   xcrun simctl launch booted com.zhike.app
/// 或启动参数：-zhike-screenshot-page overview / --zhike-screenshot=overview
enum ScreenshotPage: String, CaseIterable {
    case login
    case overview
    case schedule
    case freeRooms = "freerooms"
    case grades
    case more

    /// 当前截图页面；未指定或值不合法时为 nil（正常运行）。
    static var current: ScreenshotPage? {
        parse(environment: ProcessInfo.processInfo.environment,
              arguments: ProcessInfo.processInfo.arguments)
    }

    static func parse(environment: [String: String], arguments: [String]) -> ScreenshotPage? {
        if let raw = environment["ZHIKE_SCREENSHOT_PAGE"],
           let page = ScreenshotPage(rawValue: raw.lowercased()) {
            return page
        }
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix("--zhike-screenshot=") {
                let raw = String(argument.dropFirst("--zhike-screenshot=".count))
                if let page = ScreenshotPage(rawValue: raw.lowercased()) { return page }
            }
            if argument == "-zhike-screenshot-page" || argument == "--zhike-screenshot-page",
               index + 1 < arguments.count,
               let page = ScreenshotPage(rawValue: arguments[index + 1].lowercased()) {
                return page
            }
        }
        return nil
    }
}
