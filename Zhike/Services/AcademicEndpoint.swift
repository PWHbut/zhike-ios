import Foundation

/// 教务地址配置：默认地址 + 用户可配置备用地址，不写死单一 IP。
/// 学校更换地址/域名时，用户可在「更多 → 教务地址」填新地址（建议 HTTPS 域名），
/// 连接失败时按候选顺序自动尝试，并在报错中明确提示检查网络/地址。
enum AcademicEndpoint {
    static let defaultBase = "http://202.114.190.75"
    static let defaultsKey = "zk.academicBaseURL"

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
    static var candidates: [String] {
        var seen = Set<String>()
        return [customBase, defaultBase].compactMap { $0 }.filter { seen.insert($0).inserted }
    }
}
