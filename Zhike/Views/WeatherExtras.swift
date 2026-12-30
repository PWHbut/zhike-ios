import Foundation
import SwiftUI

// MARK: - 天气补齐（AQI/污染物、15 分钟降水、生活指数、日出日落弧、风力罗盘）
// 口径与降级原则：
// - AQI/污染物来自 Open-Meteo air-quality API（CAMS 模型估算，非本地
//   监测站实测；us_aqi 为美国 AQI 分级，与中国 AQI 口径不同，UI 明示）。
// - 分钟降水来自主源 forecast 的 minutely_15；中国地区该数据为逐小时
//   插值到 15 分钟，非雷达实测，UI 明示，不冒充分钟级实况。
// - 生活指数为本地派生（穿衣/运动/洗车/紫外线/带伞/晾晒），每项标注
//   派生口径与所用输入；输入缺失时如实写「暂无/未计入」，不编造。
// - 任一附加数据失败只降级对应板块并标注原因，绝不阻塞主源天气上屏；
//   旧缓存无 extras 时提示刷新后显示，不冒充已有数据。

/// 天气附加数据（随 WeatherSnapshot 一起落盘缓存；旧缓存为 nil）。
struct WeatherExtras: Codable, Equatable {
    /// 当前风向（度，气象来向：0/360 为北风、90 为东风）；缺失为 nil。
    var windDirection: Double?
    /// 当前阵风（km/h）。
    var windGusts: Double?
    /// 海平面气压（hPa）。
    var pressureMSL: Double?
    /// 云量（%）。
    var cloudCover: Int?
    /// 是否白天（主源 is_day）。
    var isDay: Bool?
    /// 今日日出/日落（Asia/Shanghai 本地 ISO 串，如 2026-12-30T07:12）。
    var sunrise: String?
    var sunset: String?
    /// 今日紫外线指数最大值（主源 daily uv_index_max）。
    var uvIndexMax: Double?
    /// 今日降水总量预报（mm）与降水概率最大值（%）。
    var precipitationSum: Double?
    var precipitationProbabilityMax: Int?
    /// 未来约 3 小时 15 分钟降水点（mm/15 分钟）；取不到时为空数组，
    /// UI 如实标注暂无，不用逐小时概率冒充。
    var minutely: [MinutePoint]
    /// 空气质量（air-quality API）；请求失败/无有效值时为 nil，
    /// 原因写在 airQualityNote。
    var airQuality: AirQuality?
    var airQualityNote: String?

    struct MinutePoint: Codable, Equatable, Identifiable {
        var id: String { time }
        var time: String
        var precipitation: Double
    }

    struct AirQuality: Codable, Equatable {
        /// 数据时刻（Asia/Shanghai 本地 ISO 串）。
        var time: String?
        /// 美国 AQI / 欧洲 AQI（两套分级不同，UI 分开标注）。
        var usAQI: Int?
        var europeanAQI: Int?
        /// 污染物浓度（µg/m³）。
        var pm25: Double?
        var pm10: Double?
        var ozone: Double?
        var nitrogenDioxide: Double?
        var sulphurDioxide: Double?
        var carbonMonoxide: Double?
        /// 当前紫外线指数（air-quality API 同源返回）。
        var uvIndex: Double?

        var hasAnyValue: Bool {
            usAQI != nil || europeanAQI != nil || pm25 != nil || pm10 != nil
                || ozone != nil || nitrogenDioxide != nil
                || sulphurDioxide != nil || carbonMonoxide != nil
        }
    }
}

// MARK: - 纯逻辑（只依赖 Foundation，可单测）

enum WeatherExtrasLogic {
    /// 天气详情开关落盘键（天气页 Toggle 与 WeatherService 共用，默认开；
    /// 关时不请求空气质量、详情板块收起，主源天气不受影响）。
    static let defaultsKey = "zk.weatherExtras"
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    struct AQILevel: Equatable {
        var label: String
        var advice: String
    }

    /// 美国 AQI 分级（0–50 优、51–100 良、101–150 轻度污染、
    /// 151–200 中度污染、201–300 重度污染、>300 严重污染）；
    /// 缺失/负数返回 nil，不给假等级。
    static func aqiLevel(usAQI: Int?) -> AQILevel? {
        guard let value = usAQI, value >= 0 else { return nil }
        switch value {
        case 0...50:
            return AQILevel(label: "优", advice: "空气质量令人满意，适合户外活动。")
        case 51...100:
            return AQILevel(label: "良", advice: "空气质量可接受，极少数敏感人群应减少户外活动。")
        case 101...150:
            return AQILevel(label: "轻度污染",
                            advice: "敏感人群可能出现不适，建议减少长时间户外活动。")
        case 151...200:
            return AQILevel(label: "中度污染",
                            advice: "建议减少户外活动，外出可佩戴口罩。")
        case 201...300:
            return AQILevel(label: "重度污染",
                            advice: "建议避免户外活动，外出佩戴口罩并关闭门窗。")
        default:
            return AQILevel(label: "严重污染",
                            advice: "建议留在室内，避免一切户外活动。")
        }
    }

    /// 紫外线分级（<3 低、3–5 中等、6–7 高、8–10 很高、≥11 极高）；
    /// 缺失/负数/非有限返回 nil。
    static func uvLevel(uvIndex: Double?) -> String? {
        guard let value = uvIndex, value.isFinite, value >= 0 else { return nil }
        switch value {
        case ..<3: return "低"
        case ..<6: return "中等"
        case ..<8: return "高"
        case ..<11: return "很高"
        default: return "极高"
        }
    }

    /// 16 方位风向文字（气象来向）：0 北、90 东、180 南、270 西，
    /// 每 22.5° 一档；非有限返回 nil。
    static func compassText(degrees: Double?) -> String? {
        guard let value = degrees, value.isFinite else { return nil }
        let names = ["北", "北东北", "东北", "东东北", "东", "东东南",
                     "东南", "南东南", "南", "南西南", "西南", "西西南",
                     "西", "西西北", "西北", "北西北"]
        let normalized = (value.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        let index = Int((normalized + 11.25) / 22.5) % 16
        return names[index]
    }

    struct Beaufort: Equatable {
        var level: Int
        var label: String
    }

    /// 蒲福风力等级（按 km/h 上界分档）；缺失/负数/非有限返回 nil。
    static func beaufort(kmh: Double?) -> Beaufort? {
        guard let value = kmh, value.isFinite, value >= 0 else { return nil }
        let bounds: [(limit: Double, label: String)] = [
            (1, "无风"), (5, "软风"), (11, "轻风"), (19, "微风"),
            (28, "和风"), (38, "清劲风"), (49, "强风"), (61, "疾风"),
            (74, "大风"), (88, "烈风"), (102, "狂风"), (117, "暴风")
        ]
        for (index, bound) in bounds.enumerated() where value < bound.limit {
            return Beaufort(level: index, label: bound.label)
        }
        return Beaufort(level: 12, label: "飓风")
    }

    /// ISO 本地时间串（yyyy-MM-dd'T'HH:mm）取当日分钟数；解析失败 nil。
    static func minutesOfDay(isoTime: String?) -> Int? {
        guard let raw = isoTime, let tIndex = raw.firstIndex(of: "T") else {
            return nil
        }
        let tail = raw[raw.index(after: tIndex)...]
        let parts = tail.prefix(5).split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else {
            return nil
        }
        return hour * 60 + minute
    }

    /// 日出日落弧进度：日出前 0、日落后 1、其间按时间线性；
    /// 日出/日落缺失或日落不晚于日出返回 nil（不画假弧）。
    static func sunProgress(sunrise: String?, sunset: String?,
                            nowMinutes: Int) -> Double? {
        guard let rise = minutesOfDay(isoTime: sunrise),
              let set = minutesOfDay(isoTime: sunset), set > rise else {
            return nil
        }
        if nowMinutes <= rise { return 0 }
        if nowMinutes >= set { return 1 }
        return Double(nowMinutes - rise) / Double(set - rise)
    }

    /// 昼长文案（如「10 小时 23 分」）；数据不完整返回 nil。
    static func daylightText(sunrise: String?, sunset: String?) -> String? {
        guard let rise = minutesOfDay(isoTime: sunrise),
              let set = minutesOfDay(isoTime: sunset), set > rise else {
            return nil
        }
        let total = set - rise
        return "\(total / 60) 小时 \(total % 60) 分"
    }

    struct MinuteSummary: Equatable {
        var total: Double
        var peak: Double
        var firstWetTime: String?
        var text: String
    }

    /// 15 分钟降水汇总：单点 ≥0.1mm 视为有降水；文案写明窗口时长、
    /// 起雨时刻与累计/峰值；空数组如实写暂无数据。
    static func minuteSummary(points: [WeatherExtras.MinutePoint]) -> MinuteSummary {
        guard !points.isEmpty else {
            return MinuteSummary(total: 0, peak: 0, firstWetTime: nil,
                                 text: "暂无 15 分钟降水数据，刷新后重试。")
        }
        let valid = points.filter { $0.precipitation.isFinite }
        let total = valid.reduce(0) { $0 + max($1.precipitation, 0) }
        let peak = valid.map { max($0.precipitation, 0) }.max() ?? 0
        let firstWet = valid.first { $0.precipitation >= 0.1 }
        let windowMinutes = points.count * 15
        let windowText = windowMinutes % 60 == 0
            ? "\(windowMinutes / 60) 小时"
            : "\(windowMinutes) 分钟"
        if let firstWet {
            let start = String(firstWet.time.suffix(5))
            let text = "预计 \(start) 起有降水，未来约 \(windowText)累计约 "
                + "\(String(format: "%.1f", total)) mm，"
                + "峰值 \(String(format: "%.1f", peak)) mm/15 分钟。"
            return MinuteSummary(total: total, peak: peak,
                                 firstWetTime: firstWet.time, text: text)
        }
        let text = "未来约 \(windowText)预计无明显降水（每 15 分钟 < 0.1 mm）。"
        return MinuteSummary(total: total, peak: peak,
                             firstWetTime: nil, text: text)
    }

    struct LifeIndex: Equatable, Identifiable {
        var id: String { name }
        var name: String
        var icon: String
        var level: String
        var advice: String
        /// 派生口径：用了哪些输入、按什么分档；缺失输入在此明示。
        var basis: String
    }

    /// 生活指数本地派生（穿衣/运动/洗车/紫外线/带伞/晾晒）。
    /// 只用 snapshot 已有字段与 extras；extras 为 nil（旧缓存）时
    /// 依赖 AQI/UV/今日降水概率的项如实标注缺失，不编造数值。
    static func lifeIndices(snapshot: WeatherSnapshot) -> [LifeIndex] {
        let extras = snapshot.extras
        let feels = snapshot.feelsLike
        let nextProb = snapshot.hourly.prefix(12)
            .map(\.precipitationProbability).max()
        let todayProb = extras?.precipitationProbabilityMax ?? nextProb
        let usAQI = extras?.airQuality?.usAQI
        let uvNow = extras?.airQuality?.uvIndex
        let uvValue = uvNow ?? extras?.uvIndexMax
        let isWetCode = [51, 53, 55, 56, 57, 61, 63, 65, 66, 67,
                         71, 73, 75, 77, 80, 81, 82, 85, 86,
                         95, 96, 99].contains(snapshot.weatherCode)

        // 穿衣：按体感温度分档。
        let clothing: (level: String, advice: String)
        switch feels {
        case ..<0:
            clothing = ("厚羽绒服", "体感严寒，厚羽绒服加保暖内搭，注意防风。")
        case ..<5:
            clothing = ("厚外套", "体感寒冷，厚外套或羽绒服，配长裤。")
        case ..<10:
            clothing = ("外套", "体感偏冷，外套加长袖，注意早晚温差。")
        case ..<15:
            clothing = ("薄外套", "体感凉爽，薄外套或卫衣即可。")
        case ..<20:
            clothing = ("长袖", "体感舒适，长袖或薄针织。")
        case ..<25:
            clothing = ("短袖", "体感温暖，短袖为主，可备薄外套。")
        case ..<30:
            clothing = ("短袖短裤", "体感偏热，短袖短裤，注意补水。")
        default:
            clothing = ("清凉透气", "体感炎热，穿清凉透气衣物，注意防暑。")
        }

        // 运动：降水/AQI/温度/风速任一不利即降档；AQI 缺失明示未计入。
        var sportLevel = "适宜"
        var sportAdvice = "条件较好，适合户外运动。"
        if isWetCode || (nextProb ?? 0) >= 50 {
            sportLevel = "不适宜"
            sportAdvice = "有降水风险，建议改室内运动。"
        } else if let usAQI, usAQI > 150 {
            sportLevel = "不适宜"
            sportAdvice = "空气质量较差，建议改室内运动。"
        } else if let usAQI, usAQI > 100 {
            sportLevel = "谨慎"
            sportAdvice = "空气质量一般，敏感人群减少户外强度。"
        } else if snapshot.temperature < 0 || snapshot.temperature > 35 {
            sportLevel = "谨慎"
            sportAdvice = "气温极端，缩短户外运动时长并注意防护。"
        } else if snapshot.windSpeed > 38 {
            sportLevel = "谨慎"
            sportAdvice = "风力较大，户外运动注意安全。"
        } else if (nextProb ?? 0) >= 30 || snapshot.humidity >= 85 {
            sportLevel = "较适宜"
            sportAdvice = "基本适宜，注意天气变化。"
        }
        let sportBasis = "本地派生：降水概率/天气码、气温、风速"
            + (usAQI == nil ? "（AQI 缺失，未计入）" : "、美国 AQI")

        // 洗车：今日降水概率/降水量决定；两者皆缺失如实暂无。
        let carWash: LifeIndex
        if let todayProb {
            let sum = extras?.precipitationSum
            if todayProb >= 50 || (sum ?? 0) >= 1 {
                carWash = LifeIndex(
                    name: "洗车", icon: "car.fill", level: "不适宜",
                    advice: "今日降水风险较高，洗后易脏，建议改天。",
                    basis: "本地派生：今日降水概率最大值 \(todayProb)%"
                        + (sum.map { "、降水量约 \(String(format: "%.1f", $0)) mm" } ?? ""))
            } else if todayProb >= 30 {
                carWash = LifeIndex(
                    name: "洗车", icon: "car.fill", level: "较不适宜",
                    advice: "有一定降水概率，洗车后可能很快变脏。",
                    basis: "本地派生：今日降水概率最大值 \(todayProb)%")
            } else {
                carWash = LifeIndex(
                    name: "洗车", icon: "car.fill", level: "适宜",
                    advice: "今日降水概率低，适合洗车。",
                    basis: "本地派生：今日降水概率最大值 \(todayProb)%")
            }
        } else {
            carWash = LifeIndex(
                name: "洗车", icon: "car.fill", level: "暂无",
                advice: "缺少降水概率数据，刷新天气后再看。",
                basis: "本地派生：降水概率缺失，未做判断")
        }

        // 紫外线：优先当前 UV，其次今日最大值；皆缺失如实暂无。
        let uvIndexItem: LifeIndex
        if let uvValue, let level = uvLevel(uvIndex: uvValue) {
            let advice: String
            switch level {
            case "低": advice = "紫外线弱，一般无需特别防护。"
            case "中等": advice = "外出可涂防晒，午间适当遮阳。"
            case "高": advice = "注意防晒，涂防晒霜并戴帽子。"
            default: advice = "紫外线强，避免午间久晒，做好全面防晒。"
            }
            uvIndexItem = LifeIndex(
                name: "紫外线", icon: "sun.max.fill",
                level: "\(level)（\(String(format: "%.0f", uvValue))）",
                advice: advice,
                basis: uvNow != nil
                    ? "本地派生：当前紫外线指数分档（空气质量源）"
                    : "本地派生：今日紫外线指数最大值分档")
        } else {
            uvIndexItem = LifeIndex(
                name: "紫外线", icon: "sun.max.fill", level: "暂无",
                advice: "缺少紫外线数据，刷新天气后再看。",
                basis: "本地派生：紫外线数据缺失，未做判断")
        }

        // 带伞：未来 12 小时降水概率最大值分档。
        let umbrella: LifeIndex
        if let nextProb {
            let level: String
            let advice: String
            switch nextProb {
            case 70...:
                level = "必带"
                advice = "降水概率高，出门务必带伞。"
            case 40..<70:
                level = "建议带"
                advice = "有较大降水可能，建议带伞。"
            case 20..<40:
                level = "可备"
                advice = "有小概率降水，可备一把折叠伞。"
            default:
                level = "不必带"
                advice = "降水概率低，一般不必带伞。"
            }
            umbrella = LifeIndex(
                name: "带伞", icon: "umbrella.fill", level: level,
                advice: advice,
                basis: "本地派生：未来 12 小时降水概率最大值 \(nextProb)%")
        } else {
            umbrella = LifeIndex(
                name: "带伞", icon: "umbrella.fill", level: "暂无",
                advice: "缺少逐小时降水概率，刷新天气后再看。",
                basis: "本地派生：逐小时降水概率缺失，未做判断")
        }

        // 晾晒：湿度/降水概率/气温组合分档。
        let dryingLevel: String
        let dryingAdvice: String
        if snapshot.humidity >= 85 || (todayProb ?? 0) >= 50 || isWetCode {
            dryingLevel = "不适宜"
            dryingAdvice = "湿度高或有降水，衣物不易干，建议室内晾晒。"
        } else if snapshot.humidity <= 60 && (todayProb ?? 0) < 30
                    && snapshot.temperature >= 15 {
            dryingLevel = "适宜"
            dryingAdvice = "湿度适中且无明显降水，适合户外晾晒。"
        } else {
            dryingLevel = "一般"
            dryingAdvice = "可以晾晒，干得可能偏慢，注意收衣时间。"
        }

        return [
            LifeIndex(name: "穿衣", icon: "tshirt.fill",
                      level: clothing.level, advice: clothing.advice,
                      basis: "本地派生：体感温度 \(String(format: "%.0f", feels))° 分档"),
            LifeIndex(name: "运动", icon: "figure.run",
                      level: sportLevel, advice: sportAdvice, basis: sportBasis),
            carWash,
            uvIndexItem,
            umbrella,
            LifeIndex(name: "晾晒", icon: "wind",
                      level: dryingLevel, advice: dryingAdvice,
                      basis: "本地派生：湿度 \(snapshot.humidity)%、气温、降水概率")
        ]
    }
}

// MARK: - 空气质量请求（与主源并行；失败只降级标注，不抛错阻塞）

enum WeatherAirQualityService {
    private struct Response: Decodable {
        struct Current: Decodable {
            var time: String?
            var usAQI: Double?
            var europeanAQI: Double?
            var pm25: Double?
            var pm10: Double?
            var ozone: Double?
            var nitrogenDioxide: Double?
            var sulphurDioxide: Double?
            var carbonMonoxide: Double?
            var uvIndex: Double?

            enum CodingKeys: String, CodingKey {
                case time
                case usAQI = "us_aqi"
                case europeanAQI = "european_aqi"
                case pm25 = "pm2_5"
                case pm10
                case ozone
                case nitrogenDioxide = "nitrogen_dioxide"
                case sulphurDioxide = "sulphur_dioxide"
                case carbonMonoxide = "carbon_monoxide"
                case uvIndex = "uv_index"
            }
        }

        var current: Current?
    }

    /// 开关关时不发请求，返回 (nil, nil)；开关开时失败返回
    /// (nil, 原因)，成功但无任何有效值同样如实标注。
    static func fetchIfEnabled(enabled: Bool, latitude: Double,
                               longitude: Double)
        async -> (WeatherExtras.AirQuality?, String?) {
        guard enabled else { return (nil, nil) }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "air-quality-api.open-meteo.com"
        components.path = "/v1/air-quality"
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current",
                         value: "us_aqi,european_aqi,pm2_5,pm10,ozone,"
                             + "nitrogen_dioxide,sulphur_dioxide,"
                             + "carbon_monoxide,uv_index"),
            URLQueryItem(name: "timezone", value: "Asia/Shanghai")
        ]
        guard let url = components.url else {
            return (nil, "空气质量请求地址拼装失败，其余天气不受影响。")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return (nil, "空气质量获取失败（网络异常），其余天气不受影响。")
        }
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            return (nil, "空气质量服务暂时异常（HTTP \(http.statusCode)），"
                        + "其余天气不受影响。")
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data),
              let current = decoded.current else {
            return (nil, "空气质量数据解析失败，其余天气不受影响。")
        }
        func finite(_ value: Double?) -> Double? {
            guard let value, value.isFinite else { return nil }
            return value
        }
        func roundedInt(_ value: Double?) -> Int? {
            finite(value).map { Int($0.rounded()) }
        }
        let airQuality = WeatherExtras.AirQuality(
            time: current.time,
            usAQI: roundedInt(current.usAQI),
            europeanAQI: roundedInt(current.europeanAQI),
            pm25: finite(current.pm25),
            pm10: finite(current.pm10),
            ozone: finite(current.ozone),
            nitrogenDioxide: finite(current.nitrogenDioxide),
            sulphurDioxide: finite(current.sulphurDioxide),
            carbonMonoxide: finite(current.carbonMonoxide),
            uvIndex: finite(current.uvIndex))
        guard airQuality.hasAnyValue else {
            return (nil, "空气质量暂无有效数值，其余天气不受影响。")
        }
        return (airQuality, nil)
    }
}

// MARK: - 天气详情板块（插入天气页近 7 日之后、多模型合成之前）

struct WeatherExtrasSections: View {
    let snapshot: WeatherSnapshot
    let onRefresh: () async -> Void
    @AppStorage("zk.weatherExtras") private var extrasEnabled = true

    var body: some View {
        Group {
            Section {
                Toggle(isOn: $extrasEnabled) {
                    Text("天气详情（空气质量/分钟降水等）")
                        .fixedSize(horizontal: false, vertical: true)
                }
                    .tint(ZK.primary)
                    .onChange(of: extrasEnabled) { _, newValue in
                        if newValue { Task { await onRefresh() } }
                    }
                airQualityContent
            } header: {
                Text("空气质量")
            } footer: {
                Text("来源：Open-Meteo 空气质量（CAMS 模型估算，非本地监测站实测）；"
                     + "AQI 为美国分级，与中国 AQI 口径不同。")
            }

            if extrasEnabled, let extras = snapshot.extras {
                minuteSection(extras)
                sunSection(extras)
                windSection(extras)
                lifeSection
            }
        }
    }

    @ViewBuilder
    private var airQualityContent: some View {
        if !extrasEnabled {
            Text("已关闭：不请求空气质量，分钟降水/日出日落/风力/生活指数一并收起。")
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if let extras = snapshot.extras {
            if let air = extras.airQuality {
                if let usAQI = air.usAQI,
                   let level = WeatherExtrasLogic.aqiLevel(usAQI: usAQI) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("美国 AQI \(usAQI) · \(level.label)")
                            .font(ZK.fontCardTitle)
                            .foregroundStyle(ZK.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(level.advice)
                            .font(ZK.fontSub)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let european = air.europeanAQI {
                    WXInfoRow(label: "欧洲 AQI", value: "\(european)")
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: ZK.spacing),
                                    GridItem(.flexible(), spacing: ZK.spacing)],
                          alignment: .leading, spacing: ZK.spacing) {
                    ForEach(Array(pollutantRows(air).enumerated()),
                            id: \.offset) { pair in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pair.element.label)
                                .font(ZK.fontCaption)
                                .foregroundStyle(ZK.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(pair.element.value)
                                .font(ZK.fontSubBold)
                                .foregroundStyle(ZK.textPrimary)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 4)
                if let time = air.time {
                    WXInfoRow(label: "数据时刻",
                              value: String(time.suffix(5)))
                }
            } else {
                Text(extras.airQualityNote
                     ?? "空气质量数据暂缺，其余天气不受影响。")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("暂无天气详情数据（可能为旧缓存），刷新天气后显示空气质量、"
                 + "分钟降水、日出日落、风力与生活指数。")
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pollutantRows(_ air: WeatherExtras.AirQuality)
        -> [(label: String, value: String)] {
        let entries: [(label: String, value: Double?, digits: Int)] = [
            ("PM2.5", air.pm25, 1), ("PM10", air.pm10, 1),
            ("臭氧 O₃", air.ozone, 0), ("二氧化氮 NO₂", air.nitrogenDioxide, 0),
            ("二氧化硫 SO₂", air.sulphurDioxide, 0),
            ("一氧化碳 CO", air.carbonMonoxide, 0)
        ]
        return entries.compactMap { entry in
            guard let value = entry.value else { return nil }
            return (label: entry.label,
                    value: "\(String(format: "%.\(entry.digits)f", value)) µg/m³")
        }
    }

    @ViewBuilder
    private func minuteSection(_ extras: WeatherExtras) -> some View {
        Section {
            let summary = WeatherExtrasLogic.minuteSummary(points: extras.minutely)
            Text(summary.text)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !extras.minutely.isEmpty {
                WXMinuteBars(points: extras.minutely, peak: summary.peak)
            }
        } header: {
            Text("分钟降水（15 分钟）")
        } footer: {
            Text("来源：Open-Meteo minutely_15 模型预报；中国地区为逐小时数据"
                 + "插值到 15 分钟，非雷达实测，临近降雨以实况为准。")
        }
    }

    @ViewBuilder
    private func sunSection(_ extras: WeatherExtras) -> some View {
        Section {
            if let progress = WeatherExtrasLogic.sunProgress(
                sunrise: extras.sunrise, sunset: extras.sunset,
                nowMinutes: shanghaiNowMinutes()) {
                WXSunArc(progress: progress)
                if let sunrise = extras.sunrise {
                    WXInfoRow(label: "日出", value: String(sunrise.suffix(5)))
                }
                if let sunset = extras.sunset {
                    WXInfoRow(label: "日落", value: String(sunset.suffix(5)))
                }
                if let daylight = WeatherExtrasLogic.daylightText(
                    sunrise: extras.sunrise, sunset: extras.sunset) {
                    WXInfoRow(label: "昼长", value: daylight)
                }
                WXInfoRow(label: "当前状态", value: sunStateText(extras))
            } else {
                Text("暂无日出日落数据，刷新天气后重试。")
                    .font(ZK.fontSub)
                    .foregroundStyle(ZK.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("日出日落")
        } footer: {
            Text("来源：Open-Meteo 主源 daily（Asia/Shanghai 本地时间）。")
        }
    }

    private func sunStateText(_ extras: WeatherExtras) -> String {
        let now = shanghaiNowMinutes()
        guard let rise = WeatherExtrasLogic.minutesOfDay(isoTime: extras.sunrise),
              let set = WeatherExtrasLogic.minutesOfDay(isoTime: extras.sunset)
        else { return "暂无" }
        if now < rise {
            return "尚未日出，距日出约 \(durationText(rise - now))"
        }
        if now >= set { return "已日落" }
        return "白天，距日落约 \(durationText(set - now))"
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分"
    }

    private func shanghaiNowMinutes() -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let parts = calendar.dateComponents([.hour, .minute], from: Date())
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    @ViewBuilder
    private func windSection(_ extras: WeatherExtras) -> some View {
        Section {
            HStack(alignment: .center, spacing: 12) {
                if let direction = extras.windDirection {
                    WXCompass(direction: direction)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "location.slash")
                            .font(ZK.fontCardTitle)
                            .foregroundStyle(ZK.textSecondary)
                        Text("风向暂缺")
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                    }
                    .frame(width: 104, height: 104)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let text = WeatherExtrasLogic.compassText(
                        degrees: extras.windDirection),
                       let direction = extras.windDirection {
                        WXInfoRow(label: "风向",
                                  value: "\(text)风（来向 \(Int(direction.rounded()))°）")
                    }
                    WXInfoRow(label: "风速",
                              value: "\(String(format: "%.1f", snapshot.windSpeed)) km/h"
                                  + "（\(String(format: "%.1f", snapshot.windSpeed / 3.6)) m/s）")
                    if let gusts = extras.windGusts {
                        WXInfoRow(label: "阵风",
                                  value: "\(String(format: "%.1f", gusts)) km/h")
                    }
                    if let beaufort = WeatherExtrasLogic.beaufort(
                        kmh: snapshot.windSpeed) {
                        WXInfoRow(label: "风力",
                                  value: "\(beaufort.level) 级 · \(beaufort.label)")
                    }
                    if let pressure = extras.pressureMSL {
                        WXInfoRow(label: "气压",
                                  value: "\(String(format: "%.0f", pressure)) hPa")
                    }
                    if let cloud = extras.cloudCover {
                        WXInfoRow(label: "云量", value: "\(cloud)%")
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
            }
        } header: {
            Text("风力")
        } footer: {
            Text("风向为气象来向（如北风指风从北边来），罗盘箭头指向风的去向；"
                 + "风力等级按蒲福风级由风速本地换算。")
        }
    }

    @ViewBuilder
    private var lifeSection: some View {
        Section {
            ForEach(WeatherExtrasLogic.lifeIndices(snapshot: snapshot)) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.icon)
                        .foregroundStyle(ZK.primary)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.name) · \(item.level)")
                            .font(ZK.fontSubBold)
                            .foregroundStyle(ZK.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.advice)
                            .font(ZK.fontSub)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.basis)
                            .font(ZK.fontCaption)
                            .foregroundStyle(ZK.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("生活指数（本地派生）")
        } footer: {
            Text("生活指数由本机按每项标注的口径派生，非气象部门发布；"
                 + "输入缺失的项如实标注暂无或未计入。")
        }
    }
}

/// 本文件信息行（FPInfoRow 为 FeaturePages 私有，不跨文件引用）。
private struct WXInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textSecondary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 8)
            Text(value)
                .font(ZK.fontSub)
                .foregroundStyle(ZK.textPrimary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// 15 分钟降水柱状：高度按峰值归一（全干时只画基线小柱），
/// 每柱标注时刻，湿柱标注 mm 数值，不截断文字。
private struct WXMinuteBars: View {
    let points: [WeatherExtras.MinutePoint]
    let peak: Double

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                VStack(spacing: 4) {
                    // 数值行固定高度：湿/干柱底边与时刻行严格对齐。
                    Text(point.precipitation >= 0.1
                         ? String(format: "%.1f", point.precipitation) : " ")
                        .font(ZK.fontMicro)
                        .foregroundStyle(ZK.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(height: 14)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(point.precipitation >= 0.1
                              ? ZK.primary : ZK.separator)
                        .frame(height: barHeight(point.precipitation))
                    // 时刻只标首/尾与整点，避免 12 个时刻挤成一团截断。
                    Text(showsTimeLabel(index: index)
                         ? String(point.time.suffix(5)) : " ")
                        .font(ZK.fontMicro)
                        .foregroundStyle(ZK.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(height: 14)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(String(point.time.suffix(5))) 降水 "
                                    + "\(String(format: "%.1f", point.precipitation)) 毫米")
            }
        }
        .padding(.vertical, 4)
    }

    private func showsTimeLabel(index: Int) -> Bool {
        index == 0 || index == points.count - 1 || index % 4 == 0
    }

    private func barHeight(_ value: Double) -> CGFloat {
        guard peak > 0, value > 0 else { return 4 }
        return 4 + CGFloat(min(value / peak, 1)) * 52
    }
}

/// 日出日落弧：半圆虚线为全天轨迹，实线为已走过部分，
/// 太阳图标位于当前进度点；进度由纯逻辑按时间算出。
private struct WXSunArc: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            let radius = max(0, min(geo.size.width / 2 - 20,
                                    geo.size.height - 40, 92))
            let center = CGPoint(x: geo.size.width / 2,
                                 y: geo.size.height - 18)
            ZStack {
                wxArcPath(center: center, radius: radius, fraction: 1)
                    .stroke(ZK.separator,
                            style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                wxArcPath(center: center, radius: radius,
                          fraction: min(max(progress, 0), 1))
                    .stroke(ZK.warning, style: StrokeStyle(lineWidth: 3,
                                                           lineCap: .round))
                Path { path in
                    path.move(to: CGPoint(x: center.x - radius - 8, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + radius + 8,
                                             y: center.y))
                }
                .stroke(ZK.separator, lineWidth: 1)
                Image(systemName: "sun.max.fill")
                    .font(ZK.fontCardTitle)
                    .foregroundStyle(ZK.warning)
                    .position(wxSunPoint(center: center, radius: radius))
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 128)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("日出日落弧，白天已走过约 "
                            + "\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
    }

    private func wxSunPoint(center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = Double.pi * (1 - min(max(progress, 0), 1))
        return CGPoint(x: center.x + radius * CGFloat(cos(angle)),
                       y: center.y - radius * CGFloat(sin(angle)))
    }

    private func wxArcPath(center: CGPoint, radius: CGFloat,
                           fraction: Double) -> Path {
        var path = Path()
        let steps = 48
        for step in 0...steps {
            let part = Double(step) / Double(steps) * fraction
            let angle = Double.pi * (1 - part)
            let point = CGPoint(x: center.x + radius * CGFloat(cos(angle)),
                                y: center.y - radius * CGFloat(sin(angle)))
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }
}

/// 风力罗盘：北上东右，箭头指向风的去向（来向 + 180°），
/// 刻度每 30° 一格，方位字不被箭头遮挡（箭头居中短杆）。
private struct WXCompass: View {
    let direction: Double

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(ZK.separator, lineWidth: 1)
            ForEach(0..<12, id: \.self) { tick in
                Capsule()
                    .fill(ZK.textSecondary)
                    .frame(width: 2, height: tick % 3 == 0 ? 8 : 5)
                    .offset(y: -45)
                    .rotationEffect(.degrees(Double(tick) * 30))
            }
            Text("北").offset(y: -34)
            Text("南").offset(y: 34)
            Text("东").offset(x: 34)
            Text("西").offset(x: -34)
            Image(systemName: "arrow.up")
                .font(ZK.fontPageTitle)
                .foregroundStyle(ZK.primary)
                .rotationEffect(.degrees(direction + 180))
                .accessibilityHidden(true)
        }
        .font(ZK.fontCaptionBold)
        .foregroundStyle(ZK.textSecondary)
        .frame(width: 104, height: 104)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风力罗盘，风向来向 \(Int(direction.rounded())) 度")
    }
}
