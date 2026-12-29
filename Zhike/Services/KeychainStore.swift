import Foundation
import Security

/// 凭据只存 Keychain，不落 UserDefaults / 文件。
/// `service` 可注入：单元测试必须传独立 service，绝不覆盖真实凭据。
enum KeychainStore {
    /// 默认 service；下面各方法的默认参数字面量须与此保持一致。
    static let defaultService = "com.zhike.app.credentials"

    /// 保存凭据，成功返回 true。空用户名/空密码不存并返回 false；
    /// 任一项写入失败时清掉半成品，避免留下一半凭据。
    @discardableResult
    static func save(username: String, password: String,
                     service: String = "com.zhike.app.credentials") -> Bool {
        guard !username.isEmpty, !password.isEmpty else { return false }
        guard save(key: "username", value: username, service: service),
              save(key: "password", value: password, service: service) else {
            clear(service: service)
            return false
        }
        return true
    }

    static func load(service: String = "com.zhike.app.credentials") -> (username: String, password: String)? {
        guard let u = load(key: "username", service: service),
              let p = load(key: "password", service: service),
              !u.isEmpty, !p.isEmpty else { return nil }
        return (u, p)
    }

    static func clear(service: String = "com.zhike.app.credentials") {
        delete(key: "username", service: service)
        delete(key: "password", service: service)
    }

    private static func save(key: String, value: String, service: String) -> Bool {
        // 先删旧值；删失败（且不是"本来就没有"）时直接失败，避免重复项导致写入异常。
        let deleteStatus = delete(key: key, service: service)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private static func load(key: String, service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func delete(key: String, service: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        return SecItemDelete(query as CFDictionary)
    }
}
