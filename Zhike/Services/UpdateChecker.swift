import Foundation

/// 检查到的新版本（来自仓库根 source.json 的知课条目）。
struct AvailableUpdate: Identifiable, Equatable {
    var version: String
    /// 该版本更新说明（source.json 的 localizedDescription），可能为空。
    var notes: String?
    /// 版本 IPA 直达地址（仅供展示/兜底，App 内不能覆盖安装，见 ContentView 文案）。
    var downloadURL: String?
    var id: String { version }
}

/// 应用内更新检查：拉取 GitHub 仓库 main 分支的 source.json
/// （SideStore / AltStore 源，与侧载更新共用同一份数据），
/// 与当前版本做语义版本比较。iOS 侧载不能在 App 内覆盖安装，
/// 检查到新版只负责如实弹窗告知并引导去 SideStore / AltStore 更新。
///
/// 节流口径：启动/回前台触发，24 小时内只查一次（时间存 UserDefaults）；
/// 检查失败（断网/解析失败）不记时间，下次回前台重试，不被节流吞掉；
/// 用户选「本版不再提醒」后该版本不再弹窗，更高版本仍会提醒。
enum UpdateChecker {
    static let sourceURLString =
        "https://raw.githubusercontent.com/PWHbut/zhike-ios/main/source.json"
    static let bundleIdentifier = "com.zhike.app"
    /// 两次自动检查的最小间隔（24 小时）。
    static let checkInterval: TimeInterval = 24 * 60 * 60

    private enum Keys {
        static let lastCheckAt = "zk.update.lastCheckAt"
        static let ignoredVersion = "zk.update.ignoredVersion"
    }

    enum Outcome: Equatable {
        /// 已是最新（含源里版本不高于当前）。
        case upToDate
        case updateAvailable(AvailableUpdate)
        /// 拉取/解析失败：不弹窗、不记节流时间，下次回前台再试。
        case failed
    }

    /// 当前 App 版本（CFBundleShortVersionString，如 0.4.0）。
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "0"
    }

    // MARK: - 语义版本比较

    /// 逐段数字比较（缺段补 0，段内只取前导数字，容忍 v 前缀）：
    /// 返回 -1 / 0 / 1。0.10.0 > 0.9.9，不按字符串比大小。
    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let a = components(of: lhs), b = components(of: rhs)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) > 0
    }

    private static func components(of version: String) -> [Int] {
        version.trimmingCharacters(in: .whitespaces)
            .drop(while: { $0 == "v" || $0 == "V" })
            .split(separator: ".")
            .map { segment in
                Int(segment.prefix(while: { $0.isNumber })) ?? 0
            }
    }

    // MARK: - 节流与「本版不再提醒」

    static func shouldCheck(now: Date = Date(),
                            defaults: UserDefaults = .standard) -> Bool {
        guard let last = defaults.object(forKey: Keys.lastCheckAt) as? Date else {
            return true
        }
        return now.timeIntervalSince(last) >= checkInterval
    }

    static func markChecked(now: Date = Date(),
                            defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: Keys.lastCheckAt)
    }

    static func ignoredVersion(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: Keys.ignoredVersion)
    }

    static func ignore(version: String, defaults: UserDefaults = .standard) {
        defaults.set(version, forKey: Keys.ignoredVersion)
    }

    // MARK: - 拉取与解析

    private struct Source: Decodable {
        struct App: Decodable {
            struct Version: Decodable {
                var version: String
                var localizedDescription: String?
                var downloadURL: String?
            }
            var bundleIdentifier: String
            var versions: [Version]
        }
        var apps: [App]
    }

    /// 解析 source.json 数据并判定是否有新版（纯函数，可单测）。
    /// 取知课条目中语义版本最高的一条判定，不只看数组首条，
    /// 源文件顺序被改乱也不会误报/漏报。
    static func evaluate(data: Data, currentVersion: String) -> Outcome {
        guard let source = try? JSONDecoder().decode(Source.self, from: data),
              let app = source.apps.first(where: { $0.bundleIdentifier == bundleIdentifier }),
              let latest = app.versions.max(by: { compare($0.version, $1.version) < 0 })
        else { return .failed }
        guard isNewer(latest.version, than: currentVersion) else { return .upToDate }
        return .updateAvailable(AvailableUpdate(
            version: latest.version,
            notes: latest.localizedDescription,
            downloadURL: latest.downloadURL))
    }

    /// 拉取源文件检查更新。任何失败都返回 .failed（不抛错打扰用户）。
    static func check(currentVersion: String = UpdateChecker.currentVersion,
                      session: URLSession = .shared) async -> Outcome {
        guard let url = URL(string: sourceURLString) else { return .failed }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        // 源文件更新后要尽快看到，不吃本地缓存的旧版。
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return .failed }
        return evaluate(data: data, currentVersion: currentVersion)
    }
}
