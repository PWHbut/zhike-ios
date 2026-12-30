import XCTest
@testable import Zhike

/// 天气补齐纯逻辑单测：AQI/UV 分级、罗盘方位、蒲福风级、日出日落弧、
/// 分钟降水汇总、生活指数派生与缺失降级、旧缓存兼容解码。
final class WeatherExtrasTests: XCTestCase {

    func testAQILevelBands() {
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 0)?.label, "优")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 50)?.label, "优")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 51)?.label, "良")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 100)?.label, "良")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 101)?.label, "轻度污染")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 150)?.label, "轻度污染")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 151)?.label, "中度污染")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 200)?.label, "中度污染")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 201)?.label, "重度污染")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 300)?.label, "重度污染")
        XCTAssertEqual(WeatherExtrasLogic.aqiLevel(usAQI: 301)?.label, "严重污染")
        XCTAssertNil(WeatherExtrasLogic.aqiLevel(usAQI: nil))
        XCTAssertNil(WeatherExtrasLogic.aqiLevel(usAQI: -1))
    }

    func testUVLevelBands() {
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 0), "低")
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 2.9), "低")
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 3), "中等")
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 5.9), "中等")
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 6), "高")
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 8), "很高")
        XCTAssertEqual(WeatherExtrasLogic.uvLevel(uvIndex: 11), "极高")
        XCTAssertNil(WeatherExtrasLogic.uvLevel(uvIndex: nil))
        XCTAssertNil(WeatherExtrasLogic.uvLevel(uvIndex: -1))
        XCTAssertNil(WeatherExtrasLogic.uvLevel(uvIndex: .nan))
    }

    func testCompassText() {
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 0), "北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 45), "东北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 90), "东")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 180), "南")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 270), "西")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 359), "北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 360), "北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: -90), "西")
        // 16 方位：22.5° 是「北东北」中心（非 8 方位的东北边界），
        // 11.25° 起入北东北、33.75° 起入东北。
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 11.24), "北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 11.25), "北东北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 22.5), "北东北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 33.74), "北东北")
        XCTAssertEqual(WeatherExtrasLogic.compassText(degrees: 33.75), "东北")
        XCTAssertNil(WeatherExtrasLogic.compassText(degrees: nil))
        XCTAssertNil(WeatherExtrasLogic.compassText(degrees: .infinity))
    }

    func testBeaufort() {
        XCTAssertEqual(WeatherExtrasLogic.beaufort(kmh: 0)?.level, 0)
        XCTAssertEqual(WeatherExtrasLogic.beaufort(kmh: 0)?.label, "无风")
        XCTAssertEqual(WeatherExtrasLogic.beaufort(kmh: 10)?.level, 2)
        XCTAssertEqual(WeatherExtrasLogic.beaufort(kmh: 20)?.level, 4)
        XCTAssertEqual(WeatherExtrasLogic.beaufort(kmh: 50)?.level, 7)
        XCTAssertEqual(WeatherExtrasLogic.beaufort(kmh: 118)?.level, 12)
        XCTAssertNil(WeatherExtrasLogic.beaufort(kmh: nil))
        XCTAssertNil(WeatherExtrasLogic.beaufort(kmh: -5))
    }

    func testSunProgressAndDaylight() {
        let sunrise = "2026-12-30T07:12"
        let sunset = "2026-12-30T17:35"
        XCTAssertEqual(WeatherExtrasLogic.minutesOfDay(isoTime: sunrise),
                       7 * 60 + 12)
        XCTAssertNil(WeatherExtrasLogic.minutesOfDay(isoTime: nil))
        XCTAssertNil(WeatherExtrasLogic.minutesOfDay(isoTime: "07:12"))
        XCTAssertNil(WeatherExtrasLogic.minutesOfDay(isoTime: "2026-12-30T25:00"))

        // 日出前 0、日落后 1、正午约一半（07:12–17:35 中点约 12:23）。
        XCTAssertEqual(WeatherExtrasLogic.sunProgress(
            sunrise: sunrise, sunset: sunset, nowMinutes: 6 * 60), 0)
        XCTAssertEqual(WeatherExtrasLogic.sunProgress(
            sunrise: sunrise, sunset: sunset, nowMinutes: 18 * 60), 1)
        let noon = WeatherExtrasLogic.sunProgress(
            sunrise: sunrise, sunset: sunset, nowMinutes: 12 * 60 + 23)
        XCTAssertEqual(noon ?? -1, 0.5, accuracy: 0.01)
        XCTAssertNil(WeatherExtrasLogic.sunProgress(
            sunrise: nil, sunset: sunset, nowMinutes: 720))
        XCTAssertNil(WeatherExtrasLogic.sunProgress(
            sunrise: sunset, sunset: sunrise, nowMinutes: 720))

        XCTAssertEqual(WeatherExtrasLogic.daylightText(
            sunrise: sunrise, sunset: sunset), "10 小时 23 分")
        XCTAssertNil(WeatherExtrasLogic.daylightText(
            sunrise: nil, sunset: sunset))
    }

    func testMinuteSummary() {
        let empty = WeatherExtrasLogic.minuteSummary(points: [])
        XCTAssertTrue(empty.text.contains("暂无"))
        XCTAssertNil(empty.firstWetTime)

        let dry = WeatherExtrasLogic.minuteSummary(points: (0..<12).map {
            WeatherExtras.MinutePoint(time: "2026-12-30T1\($0 / 4):00",
                                      precipitation: 0)
        })
        XCTAssertTrue(dry.text.contains("无明显降水"))
        XCTAssertTrue(dry.text.contains("3 小时"))
        XCTAssertEqual(dry.total, 0)
        XCTAssertNil(dry.firstWetTime)

        let wet = WeatherExtrasLogic.minuteSummary(points: [
            WeatherExtras.MinutePoint(time: "2026-12-30T14:00",
                                      precipitation: 0),
            WeatherExtras.MinutePoint(time: "2026-12-30T14:15",
                                      precipitation: 0.4),
            WeatherExtras.MinutePoint(time: "2026-12-30T14:30",
                                      precipitation: 1.2),
            WeatherExtras.MinutePoint(time: "2026-12-30T14:45",
                                      precipitation: 0.2)
        ])
        XCTAssertEqual(wet.firstWetTime, "2026-12-30T14:15")
        XCTAssertEqual(wet.total, 1.8, accuracy: 0.001)
        XCTAssertEqual(wet.peak, 1.2, accuracy: 0.001)
        XCTAssertTrue(wet.text.contains("14:15"))
    }

    private func makeSnapshot(feelsLike: Double = 18,
                              temperature: Double = 19,
                              humidity: Int = 50,
                              windSpeed: Double = 10,
                              weatherCode: Int = 1,
                              precipProb: Int = 10,
                              extras: WeatherExtras?) -> WeatherSnapshot {
        WeatherSnapshot(
            temperature: temperature, feelsLike: feelsLike,
            humidity: humidity, windSpeed: windSpeed,
            weatherCode: weatherCode, todayMax: 22, todayMin: 12,
            hourly: [WeatherSnapshot.HourPoint(
                time: "2026-12-30T14:00", temperature: temperature,
                precipitationProbability: precipProb)],
            daily: [], placeName: "当前位置", updatedAt: Date(),
            extras: extras)
    }

    func testLifeIndicesDerived() {
        let extras = WeatherExtras(
            windDirection: 350, windGusts: 20, pressureMSL: 1015,
            cloudCover: 30, isDay: true,
            sunrise: "2026-12-30T07:12", sunset: "2026-12-30T17:35",
            uvIndexMax: 4, precipitationSum: 0,
            precipitationProbabilityMax: 10, minutely: [],
            airQuality: WeatherExtras.AirQuality(
                time: "2026-12-30T14:00", usAQI: 60, europeanAQI: 30,
                pm25: 18, pm10: 30, ozone: 50, nitrogenDioxide: 20,
                sulphurDioxide: 5, carbonMonoxide: 400, uvIndex: 3),
            airQualityNote: nil)
        let items = WeatherExtrasLogic.lifeIndices(
            snapshot: makeSnapshot(extras: extras))
        XCTAssertEqual(items.map(\.name),
                       ["穿衣", "运动", "洗车", "紫外线", "带伞", "晾晒"])
        XCTAssertEqual(items[0].level, "长袖")          // 体感 18°
        XCTAssertEqual(items[1].level, "适宜")
        XCTAssertEqual(items[2].level, "适宜")          // 今日概率 10%
        XCTAssertEqual(items[3].level, "中等（3）")     // 当前 UV 优先
        XCTAssertEqual(items[4].level, "不必带")        // 未来概率 10%
        XCTAssertEqual(items[5].level, "适宜")
        XCTAssertTrue(items.allSatisfy { $0.basis.contains("本地派生") })
    }

    func testLifeIndicesDegradedAndMissing() {
        // 雨天 + 高 AQI：运动/洗车/带伞/晾晒全降档。
        let rainy = WeatherExtras(
            windDirection: nil, windGusts: nil, pressureMSL: nil,
            cloudCover: nil, isDay: nil, sunrise: nil, sunset: nil,
            uvIndexMax: nil, precipitationSum: 8,
            precipitationProbabilityMax: 90, minutely: [],
            airQuality: WeatherExtras.AirQuality(
                time: nil, usAQI: 180, europeanAQI: nil, pm25: 120,
                pm10: nil, ozone: nil, nitrogenDioxide: nil,
                sulphurDioxide: nil, carbonMonoxide: nil, uvIndex: nil),
            airQualityNote: nil)
        let rainyItems = WeatherExtrasLogic.lifeIndices(snapshot: makeSnapshot(
            feelsLike: 3, temperature: 5, humidity: 92, weatherCode: 63,
            precipProb: 90, extras: rainy))
        XCTAssertEqual(rainyItems[0].level, "厚外套")
        XCTAssertEqual(rainyItems[1].level, "不适宜")
        XCTAssertEqual(rainyItems[2].level, "不适宜")
        XCTAssertEqual(rainyItems[3].level, "暂无")     // UV 全缺失不编造
        XCTAssertEqual(rainyItems[4].level, "必带")
        XCTAssertEqual(rainyItems[5].level, "不适宜")

        // 旧缓存 extras 为 nil：紫外线暂无、运动口径明示 AQI 未计入，
        // 洗车退回逐小时概率口径（有数据才判断）。
        let legacyItems = WeatherExtrasLogic.lifeIndices(
            snapshot: makeSnapshot(extras: nil))
        XCTAssertEqual(legacyItems[3].level, "暂无")
        XCTAssertTrue(legacyItems[1].basis.contains("AQI 缺失"))
        XCTAssertEqual(legacyItems[2].level, "适宜")
    }

    func testExtrasCodableAndLegacyCacheDecode() throws {
        let extras = WeatherExtras(
            windDirection: 90, windGusts: nil, pressureMSL: 1008,
            cloudCover: 80, isDay: false, sunrise: "2026-12-30T07:12",
            sunset: "2026-12-30T17:35", uvIndexMax: 2.5,
            precipitationSum: 1.2, precipitationProbabilityMax: 60,
            minutely: [WeatherExtras.MinutePoint(
                time: "2026-12-30T14:00", precipitation: 0.3)],
            airQuality: nil, airQualityNote: "空气质量获取失败，其余天气不受影响。")
        let snapshot = makeSnapshot(extras: extras)
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(WeatherSnapshot.self, from: data)
        XCTAssertEqual(decoded.extras, extras)

        // 旧缓存 JSON（无 multiModel/extras 字段）仍可解码，extras 为 nil。
        let legacyJSON = """
        {"temperature":10,"feelsLike":8,"humidity":60,"windSpeed":12,
         "weatherCode":3,"todayMax":14,"todayMin":6,"hourly":[],"daily":[],
         "placeName":"当前位置","updatedAt":0}
        """
        let legacy = try JSONDecoder().decode(
            WeatherSnapshot.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.extras)
        XCTAssertNil(legacy.multiModel)
        XCTAssertEqual(legacy.temperature, 10)
    }
}
