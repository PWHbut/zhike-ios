import Foundation

// MARK: - 第二/三批补齐共享模型与纯计算（只依赖 Foundation，可单测）
// 口径对齐安卓设计文档：功能与公式同安卓，形态 iOS 适配。
// 本文件不含任何凭据/令牌；电费绑定链接与学习通 cookie 只存 Keychain（见服务层）。

/// 教务通知（/main/showNotice 列表 + showNoticeDetail 正文，安卓同口径）。
struct AcademicNotice: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var dateText: String
    var body: String = ""
    var attachment: String = ""
    var isRead: Bool = false
    /// 本地变动留档（课表/成绩/考试 diff）与教务通知同列通知中心。
    var isChangeLog: Bool = false
}

/// 个人信息字段（学籍卡片解析；敏感字段默认回掩，确认后短暂明文）。
struct ProfileField: Identifiable, Codable, Hashable {
    var id: String { label }
    var label: String
    var value: String
    var sensitive: Bool = false
    var maskedValue: String {
        guard sensitive, value.count > 2 else { return sensitive ? "•••" : value }
        return String(value.prefix(1)) + String(repeating: "•", count: min(value.count - 2, 8)) + String(value.suffix(1))
    }
}

/// 学分/培养派生汇总：教务修读树未移植前，以成绩+本学期课表本地派生，
/// 口径如实标注 partial（只含已出成绩与在修，不编造未修计划全集）。
struct TrainingSummary: Equatable {
    var earnedCredit: Double = 0       // 已通过学分
    var failedCredit: Double = 0       // 未通过学分
    var currentCourseCount: Int = 0    // 本学期在修门数
    var passedCount: Int = 0
    var failedCount: Int = 0
    var levelCount: Int = 0            // 等级制门数
    var partial: Bool = true
    var warningText: String? {
        if failedCount >= 3 { return "未通过 \(failedCount) 门，建议关注学业预警并咨询辅导员" }
        if failedCount > 0 { return "有 \(failedCount) 门未通过，注意补考/重修安排" }
        return nil
    }
}

enum GradeAnalytics {
    /// 绩点换算（与安卓同口径的常用 4.0 段位；等级制不计）。
    static func gradePoint(score: Double) -> Double {
        switch score {
        case 90...: return 4.0
        case 85..<90: return 3.7
        case 82..<85: return 3.3
        case 78..<82: return 3.0
        case 75..<78: return 2.7
        case 72..<75: return 2.3
        case 68..<72: return 2.0
        case 64..<68: return 1.5
        case 60..<64: return 1.0
        default: return 0
        }
    }

    /// GPA = Σ(绩点×学分)/Σ学分，只计数字分且学分>0；无可计返回 nil（显示 --）。
    static func gpa(_ grades: [Grade]) -> Double? {
        var sum = 0.0, credit = 0.0
        for g in grades where g.credit > 0 {
            guard let s = g.numericScore else { continue }
            sum += gradePoint(score: s) * g.credit
            credit += g.credit
        }
        return credit > 0 ? sum / credit : nil
    }

    static func isPassed(_ grade: Grade) -> Bool? {
        if let s = grade.numericScore { return s >= 60 }
        guard let level = grade.gradeLevel, !level.isEmpty else { return nil }
        if level.contains("不及格") || level.contains("不通过") { return false }
        return true
    }

    /// 按学期聚合加权平均（趋势图数据源），学期序按出现顺序稳定排序。
    static func termAverages(_ grades: [Grade]) -> [(term: String, average: Double, credit: Double)] {
        var order: [String] = []
        var grouped: [String: [Grade]] = [:]
        for g in grades {
            let key = g.term.isEmpty ? "未标注学期" : g.term
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(g)
        }
        return order.sorted().compactMap { term in
            let list = grouped[term] ?? []
            guard list.contains(where: { $0.numericScore != nil }) else { return nil }
            return (term, GradeMath.weightedAverage(list),
                    list.reduce(0) { $0 + max($1.credit, 0) })
        }
    }

    /// 分数分布五档：90+ / 80-89 / 70-79 / 60-69 / <60（只计数字分）。
    static func distribution(_ grades: [Grade]) -> [(label: String, count: Int)] {
        let labels = ["90+", "80–89", "70–79", "60–69", "<60"]
        var counts = [0, 0, 0, 0, 0]
        for g in grades {
            guard let s = g.numericScore else { continue }
            switch s {
            case 90...: counts[0] += 1
            case 80..<90: counts[1] += 1
            case 70..<80: counts[2] += 1
            case 60..<70: counts[3] += 1
            default: counts[4] += 1
            }
        }
        return zip(labels, counts).map { (label: $0.0, count: $0.1) }
    }

    static func trainingSummary(grades: [Grade], courses: [Course]) -> TrainingSummary {
        var summary = TrainingSummary()
        for g in grades {
            switch isPassed(g) {
            case .some(true):
                summary.passedCount += 1
                summary.earnedCredit += max(g.credit, 0)
            case .some(false):
                summary.failedCount += 1
                summary.failedCredit += max(g.credit, 0)
            case .none:
                break
            }
            if g.numericScore == nil { summary.levelCount += 1 }
        }
        summary.currentCourseCount = Set(courses.map(\.name)).count
        return summary
    }

    /// 学期报告纯文本（可复制分享；只含本人数据汇总，无学号）。
    static func semesterReport(grades: [Grade], courses: [Course], exams: [Exam]) -> String {
        let summary = trainingSummary(grades: grades, courses: courses)
        var lines = ["知课学期报告"]
        if let gpa = gpa(grades) { lines.append("GPA：\(String(format: "%.2f", gpa))") }
        if grades.contains(where: { $0.numericScore != nil }) {
            lines.append("加权平均：\(String(format: "%.1f", GradeMath.weightedAverage(grades)))")
        }
        lines.append("已通过：\(summary.passedCount) 门 · \(String(format: "%.1f", summary.earnedCredit)) 学分")
        if summary.failedCount > 0 { lines.append("未通过：\(summary.failedCount) 门") }
        lines.append("本学期在修：\(summary.currentCourseCount) 门")
        let upcoming = exams.filter { $0.date >= Date() }.count
        lines.append("未考考试：\(upcoming) 场")
        if let best = grades.compactMap({ g in g.numericScore.map { (g.courseName, $0) } })
            .max(by: { $0.1 < $1.1 }) {
            lines.append("最高分：\(best.0) \(String(format: "%.0f", best.1)) 分")
        }
        return lines.joined(separator: "\n")
    }
}

/// 全局搜索结果（课程/成绩/考试/功能入口）。
struct SearchHit: Identifiable, Hashable {
    var id: String
    var kind: String        // 课程/成绩/考试/功能
    var title: String
    var subtitle: String
    var destination: String // schedule/grades/exams/freerooms/settings/more...
}

enum GlobalSearch {
    static let featureEntries: [(title: String, subtitle: String, dest: String)] = [
        ("考试安排", "倒计时与座位号", "exams"), ("空闲教室", "按教学楼查看", "freerooms"),
        ("成绩概览", "加权平均与已修学分", "grades"), ("课表", "整周网格切周筛选", "schedule"),
        ("通知中心", "教务通知与变动留档", "notices"), ("学分与培养", "完成情况与预警", "training"),
        ("个人信息", "学籍信息与自测", "profile"), ("学期报告", "汇总可复制", "report"),
        ("天气", "定位天气与近7日", "weather"), ("照明电费", "只读余额跳官方", "electricity"),
        ("空调电费", "只读度数跳官方", "electricity"), ("乐校通", "扫码跳官方", "lexiaotong"),
        ("学习通", "作业/通知只读与手动签到", "chaoxing"), ("设置", "六分类开关", "settings"),
        ("自加课", "本地自加课合并课表", "customcourses"),
        ("画布排课", "整周网格点选拖选节次", "canvas"),
        ("成绩预测沙盘", "假设分数试算 GPA 与目标", "sandbox"),
        ("培养修读树", "分类已通过在修与学分缺口", "studytree"),
        ("选课", "只读看可选已选跳教务官方", "courseselection"),
        ("时间轴", "今日本周课程考试作业聚合", "timeline"),
        ("提醒中心", "查看管理本地提醒排程", "remindercenter"),
        ("乐校通付款码", "跳官方 App 或扫一扫出示", "lexiaotongpay")
    ]

    /// 子串命中，或简称子序列命中（如“高数”→“高等数学”、“线代”→“线性代数”）。
    static func matches(_ target: String, query q: String) -> Bool {
        let t = target.lowercased()
        if t.contains(q) { return true }
        var rest = Substring(t)
        for ch in q {
            guard let idx = rest.firstIndex(of: ch) else { return false }
            rest = rest[rest.index(after: idx)...]
        }
        return true
    }

    static func search(query: String, courses: [Course], grades: [Grade],
                       exams: [Exam]) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for c in courses where matches(c.name + c.teacher + c.room, query: q) {
            // 合并课表口径传入：自加课可搜且标注来源，点按进课表看合并显示。
            let source = CustomCourse.isCustomID(c.id) ? "自加 · " : ""
            hits.append(SearchHit(id: "c-\(c.id)", kind: "课程", title: c.name,
                                  subtitle: "\(source)周\(c.weekday) 第\(c.startPeriod)-\(c.endPeriod)节 \(c.room) \(c.teacher)",
                                  destination: "schedule"))
        }
        for g in grades where matches(g.courseName, query: q) {
            hits.append(SearchHit(id: "g-\(g.id)", kind: "成绩", title: g.courseName,
                                  subtitle: "\(g.term) · \(g.displayScore) 分 · \(String(format: "%.1f", g.credit)) 学分",
                                  destination: "grades"))
        }
        for e in exams where matches(e.courseName, query: q) {
            hits.append(SearchHit(id: "e-\(e.id)", kind: "考试", title: e.courseName,
                                  subtitle: e.room, destination: "exams"))
        }
        for f in featureEntries where matches(f.title + f.subtitle, query: q) {
            hits.append(SearchHit(id: "f-\(f.title)", kind: "功能", title: f.title,
                                  subtitle: f.subtitle, destination: f.dest))
        }
        // 同名课程多时段去重保首条，避免刷屏。
        var seen = Set<String>()
        return hits.filter { seen.insert($0.kind + $0.title).inserted }
    }
}

/// 天气（Open-Meteo 免费源主源 + 多模型温度合成，安卓设计文档 §8.2 口径）。
/// 当前温度/体感/湿度/风速/天气码恒为主源 current 值，不被中位数替换；
/// 合成只作用于温度（逐时 + 逐日最高/最低），等权中位数 + 模型区间。
struct WeatherSnapshot: Codable, Equatable {
    var temperature: Double
    var feelsLike: Double
    var humidity: Int
    var windSpeed: Double
    var weatherCode: Int
    var todayMax: Double
    var todayMin: Double
    var hourly: [HourPoint]
    var daily: [DayPoint]
    var placeName: String
    var updatedAt: Date
    /// 多模型合成结果；旧缓存无此字段时为 nil（可选字段保旧缓存可解码），
    /// UI 须如实标注「刷新后合成」，不得冒充已合成。
    var multiModel: MultiModel? = nil
    /// 天气详情（AQI/分钟降水/日出日落/风力/生活指数输入，见
    /// WeatherExtras.swift）；旧缓存或详情开关关时为 nil，UI 如实标注。
    var extras: WeatherExtras? = nil
    struct HourPoint: Codable, Equatable, Identifiable {
        var id: String { time }
        var time: String
        var temperature: Double
        var precipitationProbability: Int
    }
    struct DayPoint: Codable, Equatable, Identifiable {
        var id: String { date }
        var date: String
        var maxTemp: Double
        var minTemp: Double
        var weatherCode: Int
    }
    /// 多模型合成（§8.2）：enabled 为本次拉取时开关状态；
    /// modelsUsed/modelsFailed 为实际参与/缺失的模型显示名，单模型
    /// 失败降级如实标注，绝不把缺失模型算进中位数。
    struct MultiModel: Codable, Equatable {
        var enabled: Bool
        var modelsUsed: [String]
        var modelsFailed: [String]
        var hourly: [HourPoint]
        var daily: [DayPoint]
        /// 逐时区间宽度 hi-lo 的平均（§8.2 avgW）；无逐时合成点时 nil。
        var avgWidth: Double?
        struct HourPoint: Codable, Equatable, Identifiable {
            var id: String { time }
            var time: String
            var median: Double
            var low: Double
            var high: Double
            var modelCount: Int
        }
        struct DayPoint: Codable, Equatable, Identifiable {
            var id: String { date }
            var date: String
            /// 最高温中位数与区间（hiMed/hiLo/hiHi）；有效模型 <2 时 nil。
            var maxMedian: Double?
            var maxLow: Double?
            var maxHigh: Double?
            /// 最低温只给中位数不给区间（§8.2 loMed）；有效模型 <2 时 nil。
            var minMedian: Double?
            var modelCount: Int
        }
        /// 是否真产出了合成值（开关开但全模型失败时为 false，降级单源）。
        var isSynthesized: Bool {
            !hourly.isEmpty || daily.contains { $0.maxMedian != nil }
        }
        /// 一致性（§8.2）：avgW ≤2℃ 高、≤4℃ 中、否则低。
        var consistencyText: String? {
            avgWidth.map { WeatherMultiModel.consistency(avgWidth: $0) }
        }
        /// 降级说明：开关关 / 部分模型缺失 / 全失败 / 模型不足未合成，
        /// 逐种如实标注；全模型齐全且已合成时 nil。
        var degradedNote: String? {
            if !enabled { return "多模型合成已关闭，当前为 Open-Meteo 单源数据。" }
            if modelsUsed.isEmpty {
                return "多模型数据获取失败，已降级为 Open-Meteo 单源（当前值与预报均为主源）。"
            }
            if !isSynthesized {
                return "有效模型不足 2 个（\(modelsUsed.joined(separator: "、"))），未做中位数合成，已降级为单源展示。"
            }
            if !modelsFailed.isEmpty {
                return "\(modelsFailed.joined(separator: "、")) 数据缺失，已用其余 \(modelsUsed.count) 个模型合成。"
            }
            return nil
        }
    }
    var conditionText: String { WeatherText.text(code: weatherCode) }
}

/// 多模型合成纯计算（安卓 §8.2 wxMedian 口径，只依赖 Foundation 可单测）：
/// ECMWF/CMA/GFS/ICON 等权中位数、只合成温度、缺值模型不计、不自创权重。
enum WeatherMultiModel {
    /// 开关落盘键（天气页 Toggle 与 WeatherService 共用，默认开）。
    static let defaultsKey = "zk.weatherMultiModel"
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }
    /// Open-Meteo models 参数与显示名（一一对应，顺序同安卓 §8.2）。
    static let modelIDs = ["ecmwf_ifs025", "cma_grapes_global",
                           "ncep_gfs_seamless", "dwd_icon_seamless"]
    static let modelNames = ["ECMWF", "CMA", "GFS", "ICON"]

    /// 等权中位数：过滤非有限值后排序，奇数取中间、偶数取中间两数平均；
    /// 无有效值返回 nil。
    static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter { $0.isFinite }.sorted()
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[mid] }
        return (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// 一致性分级（§8.2）：avgW ≤2℃ 高、≤4℃ 中、否则低。
    static func consistency(avgWidth: Double) -> String {
        if avgWidth <= 2 { return "高" }
        if avgWidth <= 4 { return "中" }
        return "低"
    }

    /// 合成：series 与 times/dates 按下标对齐（调用方已按时间串对齐主源
    /// 窗口），每条 series 为一个模型的温度序列（nil 为该时刻缺值）。
    /// 逐时需 ≥2 条有效序列才产出（§8.2 tempSeries<2 返回 null），
    /// 且每时刻有效模型 ≥2 才出点；逐日最高给中位数+区间、最低只给
    /// 中位数。modelsUsed/modelsFailed 由调用方按实际取数结果传入。
    static func synthesize(
        hourlyTimes: [String], hourlySeries: [[Double?]],
        dailyDates: [String], dailyMaxSeries: [[Double?]],
        dailyMinSeries: [[Double?]],
        modelsUsed: [String], modelsFailed: [String]
    ) -> WeatherSnapshot.MultiModel {
        var hourly: [WeatherSnapshot.MultiModel.HourPoint] = []
        if hourlySeries.count >= 2 {
            for index in hourlyTimes.indices {
                let values = hourlySeries.compactMap { series -> Double? in
                    guard index < series.count, let value = series[index],
                          value.isFinite else { return nil }
                    return value
                }
                guard values.count >= 2, let med = median(values),
                      let lo = values.min(), let hi = values.max() else { continue }
                hourly.append(WeatherSnapshot.MultiModel.HourPoint(
                    time: hourlyTimes[index], median: med, low: lo, high: hi,
                    modelCount: values.count))
            }
        }
        var daily: [WeatherSnapshot.MultiModel.DayPoint] = []
        for index in dailyDates.indices {
            let maxValues = dailyMaxSeries.compactMap { series -> Double? in
                guard index < series.count, let value = series[index],
                      value.isFinite else { return nil }
                return value
            }
            let minValues = dailyMinSeries.compactMap { series -> Double? in
                guard index < series.count, let value = series[index],
                      value.isFinite else { return nil }
                return value
            }
            daily.append(WeatherSnapshot.MultiModel.DayPoint(
                date: dailyDates[index],
                maxMedian: maxValues.count >= 2 ? median(maxValues) : nil,
                maxLow: maxValues.count >= 2 ? maxValues.min() : nil,
                maxHigh: maxValues.count >= 2 ? maxValues.max() : nil,
                minMedian: minValues.count >= 2 ? median(minValues) : nil,
                modelCount: maxValues.count))
        }
        let avgWidth: Double? = hourly.isEmpty ? nil
            : hourly.reduce(0) { $0 + ($1.high - $1.low) } / Double(hourly.count)
        return WeatherSnapshot.MultiModel(
            enabled: true, modelsUsed: modelsUsed, modelsFailed: modelsFailed,
            hourly: hourly, daily: daily, avgWidth: avgWidth)
    }
}

enum WeatherText {
    static func text(code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1, 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55, 56, 57: return "毛毛雨"
        case 61, 63, 65, 66, 67: return "雨"
        case 71, 73, 75, 77: return "雪"
        case 80, 81, 82: return "阵雨"
        case 85, 86: return "阵雪"
        case 95, 96, 99: return "雷阵雨"
        default: return "天气"
        }
    }
    static func symbol(code: Int) -> String {
        switch code {
        case 0: return "sun.max.fill"
        case 1, 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

/// 电费只读记录（照明元/空调度；绑定链接只存 Keychain，数值手动或只读刷新）。
struct ElectricityRecord: Codable, Equatable {
    var kind: String          // lighting / aircon
    var value: Double?        // 余额元 / 剩余度数
    var roomText: String = ""
    var updatedAt: Date?
    var source: String = "手动记录"
    var threshold: Double { kind == "lighting" ? 10 : 20 }
    var unit: String { kind == "lighting" ? "元" : "度" }
    var isLow: Bool { value.map { $0 < threshold } ?? false }
}

/// 学习通只读条目（作业/考试/通知/课件统一行；忽略名单全域跳过提醒）。
struct ChaoxingItem: Identifiable, Codable, Hashable {
    var id: String
    var kind: String          // 作业/考试/通知/课件/签到
    var courseName: String
    var title: String
    var deadline: Date?
    var status: String = ""
    var ignored: Bool = false
    var courseId: String = ""
    var activeId: String = "" // 签到活动 id（手动签到用，不自动填充码）
    var signKind: String = "" // 普通/位置/二维码/拍照/手势/签到码/验证码/人脸
}

/// iOS 本地通知 64 条上限预算：课程/考试/作业滚动排程只排最近一批，
/// 合计 ≤56 留余量给变动等即时通知；回前台/同步后补齐重排防断档。
enum NotificationBudget {
    static let totalCap = 56
    static let classCap = 36
    static let examCap = 10
    static let homeworkCap = 10
    static var isWithinCap: Bool { classCap + examCap + homeworkCap <= totalCap }
}

/// 提醒计划纯计算：作业截止提醒时刻（忽略/逾期超14天不排，同安卓口径）。
enum ReminderPlan {
    static func homeworkFireDates(items: [ChaoxingItem], now: Date = Date()) -> [(item: ChaoxingItem, fire: Date)] {
        items.compactMap { item in
            guard !item.ignored, let deadline = item.deadline else { return nil }
            if deadline < now.addingTimeInterval(-14 * 24 * 3600) { return nil }
            let fire = deadline.addingTimeInterval(-24 * 3600)
            return fire > now ? (item, fire) : nil
        }.sorted { $0.fire < $1.fire }
    }
}
