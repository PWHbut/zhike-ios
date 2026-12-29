import Foundation
import LocalAuthentication

enum BiometricAuth {
    /// 设备是否支持生物识别（用于决定是否显示 Face ID / Touch ID 入口与开关）。
    static var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    static var kindName: String {
        let ctx = LAContext()
        var error: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "生物识别"
        }
    }

    /// 用 `.deviceOwnerAuthentication`：生物识别失败/不可用时系统自动提供设备密码回退。
    /// （旧实现用 WithBiometrics 策略却设了 localizedFallbackTitle，
    /// 该策略下回退按钮点了只会以 userFallback 失败，等于假按钮。）
    static func authenticate(reason: String = "登录知课") async -> Bool {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        do {
            return try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
