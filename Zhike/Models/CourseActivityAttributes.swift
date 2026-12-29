import ActivityKit
import Foundation

/// 课程 Live Activity（锁屏 + 灵动岛）的数据契约。
/// 本文件须同时编译进主 App 与 Widget Extension 两个 target
/// （主 App 负责发起/更新，Widget 负责渲染），且只依赖 ActivityKit/Foundation。
struct CourseActivityAttributes: ActivityAttributes {
    /// 动态状态：课程切换、状态文案变化时由主 App 通过 update 推送新值。
    struct ContentState: Codable, Hashable {
        /// 课程名，如「高等数学」。
        var courseName: String
        /// 教室，如「一教 301」；未知时为空字符串，渲染端须容忍。
        var room: String
        /// 教师姓名；未知时为空字符串，渲染端须容忍。
        var teacher: String
        /// 本次上课开始时刻（绝对时间，含日期）。
        var startDate: Date
        /// 本次上课结束时刻（绝对时间，含日期），应晚于 startDate。
        var endDate: Date
        /// 状态文案，如「即将上课」「正在上课」，由发起端按当前时刻生成。
        var statusText: String
    }

    /// 固定属性：课程标识，Activity 存续期间不变，
    /// 供 LiveActivityManager 判断现有 Activity 是否就是目标课程（更新而非重建）。
    var courseID: String
}
