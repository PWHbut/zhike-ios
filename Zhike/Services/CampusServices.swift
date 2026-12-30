import CoreLocation
import Foundation
import Security
import UIKit

// MARK: - 校园服务（天气 / 定位 / 电费只读 / 官方跳转）
// 边界：电费只读显示 + 跳官方充值，不下单、不碰支付；绑定链接只存
// Keychain（现有 KeychainStore 只存教务账号密码、无通用键值 API，故本
// 文件用 Security 框架自写小封装，service 按 lighting/aircon 区分）。

enum CampusServiceError: LocalizedError {
    case weather(String)
    case electricity(String)

    var errorDescription: String? {
        switch self {
        case .weather(let message), .electricity(let message):
            return message
        }
    }
}

// MARK: - 天气（Open-Meteo 主源 + ECMWF/CMA/GFS/ICON 多模型温度合成）
// 口径同安卓设计文档 §8.2：合成只作用于温度、等权中位数+区间、
// 当前值恒用主源 current；多模型与主源并行请求，失败不阻塞主源，
// 单模型缺失降级并在 snapshot.multiModel 里如实标注。

enum WeatherService {
    private struct Response: Decodable {
        struct Current: Decodable {
            var time: String
            var temperature: Double
            var apparentTemperature: Double
            var humidity: Int
            var weatherCode: Int
            var windSpeed: Double
            // 天气详情附加字段（可选：缺失只降级详情板块，不拖垮主源）。
            var windDirection: Double?
            var windGusts: Double?
            var pressureMSL: Double?
            var cloudCover: Int?
            var isDay: Int?

            enum CodingKeys: String, CodingKey {
                case time
                case temperature = "temperature_2m"
                case apparentTemperature = "apparent_temperature"
                case humidity = "relative_humidity_2m"
                case weatherCode = "weather_code"
                case windSpeed = "wind_speed_10m"
                case windDirection = "wind_direction_10m"
                case windGusts = "wind_gusts_10m"
                case pressureMSL = "pressure_msl"
                case cloudCover = "cloud_cover"
                case isDay = "is_day"
            }
        }

        struct Hourly: Decodable {
            var time: [String]
            var temperature: [Double]
            var precipitationProbability: [Int?]?

            enum CodingKeys: String, CodingKey {
                case time
                case temperature = "temperature_2m"
                case precipitationProbability = "precipitation_probability"
            }
        }

        struct Daily: Decodable {
            var time: [String]
            var weatherCode: [Int]
            var maxTemp: [Double]
            var minTemp: [Double]
            // 天气详情附加字段（可选，逐项容错同 Current）。
            var sunrise: [String]?
            var sunset: [String]?
            var uvIndexMax: [Double?]?
            var precipitationSum: [Double?]?
            var precipitationProbabilityMax: [Int?]?

            enum CodingKeys: String, CodingKey {
                case time
                case weatherCode = "weather_code"
                case maxTemp = "temperature_2m_max"
                case minTemp = "temperature_2m_min"
                case sunrise
                case sunset
                case uvIndexMax = "uv_index_max"
                case precipitationSum = "precipitation_sum"
                case precipitationProbabilityMax = "precipitation_probability_max"
            }
        }

        /// 15 分钟降水（minutely_15；中国地区为逐小时插值，UI 明示）。
        /// 整个段可选：缺失只降级分钟降水板块。
        struct Minutely: Decodable {
            var time: [String]
            var precipitation: [Double?]?
        }

        var current: Current
        var hourly: Hourly
        var daily: Daily
        var minutely15: Minutely?

        enum CodingKeys: String, CodingKey {
            case current
            case hourly
            case daily
            case minutely15 = "minutely_15"
        }
    }

    /// 多模型原始序列（按模型下标对齐 WeatherMultiModel.modelIDs；
    /// 某模型列缺失/全 null 时对应序列为空，合成时计入 modelsFailed）。
    private struct MultiRaw {
        var hourlyTimes: [String] = []
        var hourlySeries: [[Double?]] = []
        var dailyDates: [String] = []
        var dailyMaxSeries: [[Double?]] = []
        var dailyMinSeries: [[Double?]] = []
    }

    /// 多模型响应：2+ 模型时每列带模型后缀（temperature_2m_ecmwf_ifs025
    /// 等），值可为 null（模型时效外），故动态键解码、逐列容错。
    private struct MultiResponse: Decodable {
        var raw = MultiRaw()

        private struct DynamicKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(_ string: String) { stringValue = string }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: DynamicKey.self)
            if let hourly = try? root.nestedContainer(
                keyedBy: DynamicKey.self, forKey: DynamicKey("hourly")) {
                raw.hourlyTimes = (try? hourly.decode(
                    [String].self, forKey: DynamicKey("time"))) ?? []
                raw.hourlySeries = WeatherMultiModel.modelIDs.map { modelID in
                    (try? hourly.decode(
                        [Double?].self,
                        forKey: DynamicKey("temperature_2m_\(modelID)"))) ?? []
                }
            }
            if let daily = try? root.nestedContainer(
                keyedBy: DynamicKey.self, forKey: DynamicKey("daily")) {
                raw.dailyDates = (try? daily.decode(
                    [String].self, forKey: DynamicKey("time"))) ?? []
                raw.dailyMaxSeries = WeatherMultiModel.modelIDs.map { modelID in
                    (try? daily.decode(
                        [Double?].self,
                        forKey: DynamicKey("temperature_2m_max_\(modelID)"))) ?? []
                }
                raw.dailyMinSeries = WeatherMultiModel.modelIDs.map { modelID in
                    (try? daily.decode(
                        [Double?].self,
                        forKey: DynamicKey("temperature_2m_min_\(modelID)"))) ?? []
                }
            }
        }
    }

    /// 拉取四模型温度序列（只请求温度字段，§8.2 合成不用降水）。
    /// 任何失败都返回空序列而非抛错：多模型失败只降级标注，
    /// 绝不阻塞主源上屏。
    private static func fetchMultiRaw(latitude: Double,
                                      longitude: Double) async -> MultiRaw {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.open-meteo.com"
        components.path = "/v1/forecast"
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "hourly", value: "temperature_2m"),
            URLQueryItem(name: "daily",
                         value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "models",
                         value: WeatherMultiModel.modelIDs.joined(separator: ",")),
            URLQueryItem(name: "forecast_days", value: "7"),
            URLQueryItem(name: "timezone", value: "Asia/Shanghai")
        ]
        guard let url = components.url else { return MultiRaw() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(MultiResponse.self, from: data)
        else { return MultiRaw() }
        return decoded.raw
    }

    /// 开关关时不发多模型请求，返回 nil 供上层记录 enabled=false。
    private static func fetchMultiRawIfEnabled(
        enabled: Bool, latitude: Double, longitude: Double) async -> MultiRaw? {
        guard enabled else { return nil }
        return await fetchMultiRaw(latitude: latitude, longitude: longitude)
    }

    /// 把多模型原始序列按时间串对齐到主源窗口（逐时 24 点/逐日 7 天）后
    /// 合成；某模型在窗口内逐时与逐日均无有效值即计入 modelsFailed，
    /// 其序列不参与中位数（缺值模型不计，§8.2）。
    private static func synthesizeMulti(
        raw: MultiRaw, hourlyTimes: [String],
        dailyDates: [String]) -> WeatherSnapshot.MultiModel {
        func aligned(_ series: [Double?], sourceTimes: [String],
                     targetTimes: [String]) -> [Double?] {
            var byTime: [String: Double?] = [:]
            for (index, time) in sourceTimes.enumerated() where index < series.count {
                byTime[time] = series[index]
            }
            return targetTimes.map { byTime[$0] ?? nil }
        }
        var used: [String] = []
        var failed: [String] = []
        var hourlySeries: [[Double?]] = []
        var dailyMaxSeries: [[Double?]] = []
        var dailyMinSeries: [[Double?]] = []
        for (index, name) in WeatherMultiModel.modelNames.enumerated() {
            let hourly = aligned(
                index < raw.hourlySeries.count ? raw.hourlySeries[index] : [],
                sourceTimes: raw.hourlyTimes, targetTimes: hourlyTimes)
            let dailyMax = aligned(
                index < raw.dailyMaxSeries.count ? raw.dailyMaxSeries[index] : [],
                sourceTimes: raw.dailyDates, targetTimes: dailyDates)
            let dailyMin = aligned(
                index < raw.dailyMinSeries.count ? raw.dailyMinSeries[index] : [],
                sourceTimes: raw.dailyDates, targetTimes: dailyDates)
            let hasValue = (hourly + dailyMax + dailyMin).contains {
                $0?.isFinite ?? false
            }
            if hasValue {
                used.append(name)
                hourlySeries.append(hourly)
                dailyMaxSeries.append(dailyMax)
                dailyMinSeries.append(dailyMin)
            } else {
                failed.append(name)
            }
        }
        return WeatherMultiModel.synthesize(
            hourlyTimes: hourlyTimes, hourlySeries: hourlySeries,
            dailyDates: dailyDates, dailyMaxSeries: dailyMaxSeries,
            dailyMinSeries: dailyMinSeries,
            modelsUsed: used, modelsFailed: failed)
    }

    /// 拉取当前天气 + 未来 24 小时逐小时 + 7 日预报（Asia/Shanghai）。
    /// 主源任何一步失败都抛带中文说明的错误，不返回假数据；
    /// 多模型（开关开时）与主源并行请求，失败只降级标注不抛错；
    /// 天气详情（AQI/分钟降水/日出日落/风力，开关开时）同理并行降级。
    static func fetch(latitude: Double, longitude: Double,
                      placeName: String,
                      multiModelEnabled: Bool = WeatherMultiModel.isEnabled,
                      extrasEnabled: Bool = WeatherExtrasLogic.isEnabled)
        async throws -> WeatherSnapshot {
        async let multiRaw = fetchMultiRawIfEnabled(
            enabled: multiModelEnabled, latitude: latitude, longitude: longitude)
        async let airQuality = WeatherAirQualityService.fetchIfEnabled(
            enabled: extrasEnabled, latitude: latitude, longitude: longitude)
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.open-meteo.com"
        components.path = "/v1/forecast"
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current",
                         value: "temperature_2m,apparent_temperature,"
                             + "relative_humidity_2m,weather_code,wind_speed_10m,"
                             + "wind_direction_10m,wind_gusts_10m,pressure_msl,"
                             + "cloud_cover,is_day"),
            URLQueryItem(name: "hourly",
                         value: "temperature_2m,precipitation_probability"),
            URLQueryItem(name: "daily",
                         value: "weather_code,temperature_2m_max,temperature_2m_min,"
                             + "sunrise,sunset,uv_index_max,precipitation_sum,"
                             + "precipitation_probability_max"),
            URLQueryItem(name: "minutely_15", value: "precipitation"),
            URLQueryItem(name: "forecast_days", value: "7"),
            URLQueryItem(name: "timezone", value: "Asia/Shanghai")
        ]
        guard let url = components.url else {
            throw CampusServiceError.weather("天气请求地址拼装失败，请稍后重试")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CampusServiceError.weather("天气获取失败，请检查网络后重试")
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CampusServiceError.weather("天气服务暂时异常（HTTP \(http.statusCode)），请稍后重试")
        }

        let decoded: Response
        do {
            decoded = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw CampusServiceError.weather("天气数据解析失败，请稍后重试")
        }

        // 未来 24 小时：从当前时刻所在小时起取 24 个逐小时点。
        // Open-Meteo 时间为 "yyyy-MM-dd'T'HH:mm" 本地时间串，可直接字典序比较。
        let startIndex = decoded.hourly.time.firstIndex { $0 >= decoded.current.time }
            ?? max(decoded.hourly.time.count - 24, 0)
        var hourly: [WeatherSnapshot.HourPoint] = []
        for index in startIndex..<min(startIndex + 24, decoded.hourly.time.count) {
            guard index < decoded.hourly.temperature.count else { break }
            var probability = 0
            if let probabilities = decoded.hourly.precipitationProbability,
               index < probabilities.count {
                probability = probabilities[index] ?? 0
            }
            hourly.append(WeatherSnapshot.HourPoint(
                time: decoded.hourly.time[index],
                temperature: decoded.hourly.temperature[index],
                precipitationProbability: probability))
        }

        var daily: [WeatherSnapshot.DayPoint] = []
        for index in 0..<min(7, decoded.daily.time.count) {
            guard index < decoded.daily.maxTemp.count,
                  index < decoded.daily.minTemp.count,
                  index < decoded.daily.weatherCode.count else { break }
            daily.append(WeatherSnapshot.DayPoint(
                date: decoded.daily.time[index],
                maxTemp: decoded.daily.maxTemp[index],
                minTemp: decoded.daily.minTemp[index],
                weatherCode: decoded.daily.weatherCode[index]))
        }
        guard let today = daily.first else {
            throw CampusServiceError.weather("天气数据不完整（缺逐日预报），请稍后重试")
        }

        // 多模型合成（开关关时如实记录 enabled=false，不发请求）；
        // 当前温度等 current 值恒为主源，不被中位数替换（§8.2）。
        let multiModel: WeatherSnapshot.MultiModel
        if let raw = await multiRaw {
            multiModel = synthesizeMulti(
                raw: raw, hourlyTimes: hourly.map(\.time),
                dailyDates: daily.map(\.date))
        } else {
            multiModel = WeatherSnapshot.MultiModel(
                enabled: false, modelsUsed: [], modelsFailed: [],
                hourly: [], daily: [], avgWidth: nil)
        }

        // 天气详情（开关关时 extras 为 nil 且未请求空气质量）；
        // 分钟降水取当前时刻起 12 点（约 3 小时），窗口取不到留空
        // 数组由 UI 如实标注，不拿逐小时概率冒充。
        let airResult = await airQuality
        let extras: WeatherExtras?
        if extrasEnabled {
            var minutely: [WeatherExtras.MinutePoint] = []
            if let raw = decoded.minutely15,
               let start = raw.time.firstIndex(where: { $0 >= decoded.current.time }) {
                for index in start..<min(start + 12, raw.time.count) {
                    var value = 0.0
                    if let series = raw.precipitation, index < series.count {
                        value = series[index] ?? 0
                    }
                    if value.isFinite {
                        minutely.append(WeatherExtras.MinutePoint(
                            time: raw.time[index], precipitation: value))
                    }
                }
            }
            extras = WeatherExtras(
                windDirection: decoded.current.windDirection,
                windGusts: decoded.current.windGusts,
                pressureMSL: decoded.current.pressureMSL,
                cloudCover: decoded.current.cloudCover,
                isDay: decoded.current.isDay.map { $0 != 0 },
                sunrise: decoded.daily.sunrise?.first,
                sunset: decoded.daily.sunset?.first,
                uvIndexMax: decoded.daily.uvIndexMax?.first ?? nil,
                precipitationSum: decoded.daily.precipitationSum?.first ?? nil,
                precipitationProbabilityMax:
                    decoded.daily.precipitationProbabilityMax?.first ?? nil,
                minutely: minutely,
                airQuality: airResult.0,
                airQualityNote: airResult.1)
        } else {
            extras = nil
        }

        return WeatherSnapshot(
            temperature: decoded.current.temperature,
            feelsLike: decoded.current.apparentTemperature,
            humidity: decoded.current.humidity,
            windSpeed: decoded.current.windSpeed,
            weatherCode: decoded.current.weatherCode,
            todayMax: today.maxTemp,
            todayMin: today.minTemp,
            hourly: hourly,
            daily: daily,
            placeName: placeName,
            updatedAt: Date(),
            multiModel: multiModel,
            extras: extras)
    }
}

// MARK: - 定位（单次请求；拒绝/超时返回 nil，不崩溃、不伪造坐标）

@MainActor
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var coordinate: CLLocationCoordinate2D?

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// 请求一次真实定位。未授权时先弹系统授权；被拒绝/受限/超时（10 秒）
    /// 一律返回 nil，由上层如实提示，不给假坐标。并发调用时后到者直接
    /// 返回当前已知坐标（可能为 nil），不覆盖正在等待的请求。
    func requestOnce() async -> CLLocationCoordinate2D? {
        switch authorizationStatus {
        case .denied, .restricted:
            return nil
        case .authorizedWhenInUse, .authorizedAlways, .notDetermined:
            break
        @unknown default:
            return nil
        }
        guard continuation == nil else { return coordinate }

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(with: nil)
            }
            if authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    private func finish(with result: CLLocationCoordinate2D?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let result { coordinate = result }
        continuation?.resume(returning: result)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            authorizationStatus = status
            guard continuation != nil else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                finish(with: nil)
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didUpdateLocations locations: [CLLocation]) {
        let result = locations.last?.coordinate
        Task { @MainActor [weak self] in
            self?.finish(with: result)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finish(with: nil)
        }
    }
}

// MARK: - 电费（照明元 / 空调度；只读，充值跳官方）

enum ElectricityStore {
    private static let recordsKey = "zhike.electricity.records.v1"

    // MARK: 记录（UserDefaults JSON，不含绑定链接等凭据）

    static func records() -> [ElectricityRecord] {
        guard let data = UserDefaults.standard.data(forKey: recordsKey),
              let decoded = try? JSONDecoder().decode([ElectricityRecord].self, from: data)
        else { return [] }
        return decoded
    }

    static func record(kind: String) -> ElectricityRecord? {
        records().first { $0.kind == kind }
    }

    static func save(_ record: ElectricityRecord) {
        var all = records()
        if let index = all.firstIndex(where: { $0.kind == record.kind }) {
            all[index] = record
        } else {
            all.append(record)
        }
        saveRecords(all)
    }

    static func saveRecords(_ records: [ElectricityRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: recordsKey)
    }

    // MARK: 绑定链接（Keychain，service 按 kind 区分）

    private static func keychainService(kind: String) -> String {
        "com.zhike.app.electricity.\(kind)"
    }

    /// 保存用户粘贴的官方缴费页链接。只接受 http/https；失败返回 false。
    @discardableResult
    static func bindLink(kind: String, link: String) -> Bool {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return false }
        return CampusKeychain.save(value: trimmed,
                                   service: keychainService(kind: kind),
                                   account: "boundLink")
    }

    static func boundLink(kind: String) -> String? {
        CampusKeychain.load(service: keychainService(kind: kind), account: "boundLink")
    }

    static func unbind(kind: String) {
        CampusKeychain.delete(service: keychainService(kind: kind), account: "boundLink")
    }

    // MARK: 官方页数值提取（提取不到返回 nil，如实失败不编造）

    /// 从官方缴费页 HTML 里提取余额（lighting，元）/剩余度数（aircon，度）。
    /// 只认关键词近旁的数字，避免误取房间号、电话等无关数字。
    static func parseValue(fromHTML html: String, kind: String) -> Double? {
        let text = html
            .replacingOccurrences(of: #"<script[\s\S]*?</script>"#,
                                  with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"<style[\s\S]*?</style>"#,
                                  with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ",
                                  options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
        let patterns: [String]
        if kind == "aircon" {
            patterns = [
                #"(?:剩余电量|剩余度数|可用电量|电量余额|剩余用电)[^0-9\-]{0,20}(-?\d+(?:\.\d+)?)\s*度?"#,
                #"(?:剩余|可用)[^0-9\-]{0,12}(-?\d+(?:\.\d+)?)\s*度"#,
                #"(-?\d+(?:\.\d+)?)\s*度"#
            ]
        } else {
            patterns = [
                #"(?:电费余额|剩余电费|账户余额|可用余额|剩余金额|余额)[^0-9\-]{0,20}(-?\d+(?:\.\d+)?)\s*元?"#,
                #"[¥￥]\s*(-?\d+(?:\.\d+)?)"#,
                #"(-?\d+(?:\.\d+)?)\s*元"#
            ]
        }
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex.firstMatch(in: text, range: range),
               match.numberOfRanges > 1,
               let valueRange = Range(match.range(at: 1), in: text),
               let value = Double(text[valueRange]) {
                return value
            }
        }
        return nil
    }

    /// 只读刷新：GET 用户绑定的官方页链接（域名不限，只 GET、不提交
    /// 任何表单、不下单），提取数值后落本地记录并返回。链接失效、
    /// 页面结构变化提取不到数值时抛中文错误，旧记录不被覆盖。
    static func refreshFromBoundLink(kind: String) async throws -> ElectricityRecord {
        guard let link = boundLink(kind: kind), let url = URL(string: link) else {
            throw CampusServiceError.electricity("尚未绑定官方缴费页链接，请先粘贴绑定或手动记录")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
                             + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                             + "Mobile/15E148 MicroMessenger/8.0",
                         forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CampusServiceError.electricity("官方缴费页打开失败，请检查网络，或链接已失效需重新粘贴绑定")
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CampusServiceError.electricity(
                "官方缴费页返回异常（HTTP \(http.statusCode)），链接可能已失效，请重新粘贴绑定")
        }
        let html = decodeHTML(data)
        guard let value = parseValue(fromHTML: html, kind: kind) else {
            throw CampusServiceError.electricity(
                kind == "aircon"
                    ? "未能从官方页读到剩余度数，链接可能已失效，请重新粘贴绑定或手动记录"
                    : "未能从官方页读到余额，链接可能已失效，请重新粘贴绑定或手动记录")
        }
        var record = record(kind: kind) ?? ElectricityRecord(kind: kind, value: nil)
        record.value = value
        record.updatedAt = Date()
        record.source = "官方页只读刷新"
        if let room = parseRoomText(fromHTML: html) { record.roomText = room }
        save(record)
        return record
    }

    private static func parseRoomText(fromHTML html: String) -> String? {
        let text = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ",
                                             options: .regularExpression)
        let pattern = #"(?:房间|宿舍|房号)[：:\s]*([^\s，。;；]{2,24})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text,
                                           range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let room = String(text[range]).trimmingCharacters(in: .whitespaces)
        return room.isEmpty ? nil : room
    }

    /// 官方页多为 UTF-8，少数 GB 编码；两种都试，解不出按 UTF-8 宽容解。
    private static func decodeHTML(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let gb = String(data: data, encoding: gbEncoding) { return gb }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - 官方跳转（只拉起官方 App，失败返回 false 供上层如实提示）

enum OfficialJump {
    /// 微信扫一扫（乐校通设备码走此进官方小程序流程，每次仍需扫码）。
    @MainActor
    static func openWeChatScan() async -> Bool {
        if await open("weixin://dl/scan") { return true }
        return await open("weixin://")
    }

    /// 支付宝扫一扫。
    @MainActor
    static func openAlipayScan() async -> Bool {
        if await open("alipays://platformapi/startapp?saId=10000007") { return true }
        return await open("alipays://")
    }

    /// 乐校通官方 App（scheme 未经真机校准，失败时上层提示扫码/手动打开）。
    @MainActor
    static func openLexiaotongApp() async -> Bool {
        await open("lexiaotong://")
    }

    /// 拉起微信（公众号 i湖工 无法深链直达，失败/成功后上层提示
    /// 搜索公众号名；不得承诺直达缴费页）。
    @MainActor
    static func openWeChatOfficial() async -> Bool {
        await open("weixin://")
    }

    @MainActor
    private static func open(_ scheme: String) async -> Bool {
        guard let url = URL(string: scheme) else { return false }
        return await UIApplication.shared.open(url)
    }
}

// MARK: - Keychain 小封装（本文件私有；service 区分用途）

private enum CampusKeychain {
    @discardableResult
    static func save(value: String, service: String, account: String) -> Bool {
        delete(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func load(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
