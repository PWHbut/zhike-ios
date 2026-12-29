import Foundation

/// 教务地址配置：默认地址 + 用户可配置备用地址，不写死单一 IP。
/// 学校更换地址/域名时，用户可在「更多 → 教务地址」填新地址（建议 HTTPS 域名），
/// 连接失败时按候选顺序自动尝试。默认地址具体值只用于发请求，
/// 不在界面与报错里明文展示（对外文案统一写 defaultDisplayName）。
enum AcademicEndpoint {
    static let defaultBase = "http://202.114.190.75"
    static let defaultsKey = "zk.academicBaseURL"
    /// 默认地址的对外称呼，界面/报错只写这个、不写具体地址。
    static let defaultDisplayName = "默认地址（学校教务）"

    /// 校验并归一用户输入：须为 http/https 且有主机名，去掉尾部斜杠与路径。
    static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        var out = "\(scheme)://\(host)"
        if let port = comps.port { out += ":\(port)" }
        return out
    }

    static var customBase: String? {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey) else { return nil }
        return normalized(raw)
    }

    static func setCustomBase(_ raw: String?) {
        if let raw, let value = normalized(raw) {
            UserDefaults.standard.set(value, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    /// 候选地址（去重、保序）：用户配置优先，其次默认地址。
    /// 每次请求都重新取，用户改了备用地址立即生效、不走旧地址。
    static var candidates: [String] {
        var seen = Set<String>()
        return [customBase, defaultBase].compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// 本次请求的尝试顺序：
    /// - 候选集合与上次不同（用户刚改/清备用地址）-> 按候选原序，新地址优先；
    /// - 候选未变且上次成功地址仍在候选中 -> 先用它，避免每个请求都先
    ///   撞一次连不上的首选地址（会话 cookie 也在成功地址上）；
    /// - 其余情况按候选原序。
    static func orderedCandidates(current: [String], previous: [String],
                                  lastSuccessful: String?) -> [String] {
        guard current == previous, let lastSuccessful, current.contains(lastSuccessful) else {
            return current
        }
        return [lastSuccessful] + current.filter { $0 != lastSuccessful }
    }
}
