import Foundation
import LocalAuthentication

enum BiometricAuth {
    /// 生物识别状态细分：不支持 / 未录入 / 未设设备密码 / 被锁定 / 可用，
    /// 界面据此给准确提示，而不是一律「未设置或不支持」。
    enum Status: Equatable {
        case available
        case notSupported      // 设备无 Face ID / Touch ID 硬件
        case notEnrolled       // 有硬件但未录入面容/指纹
        case passcodeNotSet    // 未设置设备密码
        case lockout           // 多次失败被锁定，须先输设备密码
        case unavailable       // 其他原因暂不可用

        var message: String {
            switch self {
            case .available: return "可用"
            case .notSupported: return "此设备不支持生物识别，请输入账号密码登录"
            case .notEnrolled: return "尚未录入面容/指纹，可用设备密码解锁登录，或在系统设置中录入后重试"
            case .passcodeNotSet: return "尚未设置设备密码，无法解锁登录，请输入账号密码登录"
            case .lockout: return "生物识别已被锁定，可用设备密码解锁登录，或输入账号密码登录"
            case .unavailable: return "生物识别暂不可用，请输入账号密码登录"
            }
        }
    }

    static var status: Status {
        var error: NSError?
        let ok = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        if ok { return .available }
        switch LAError.Code(rawValue: error?.code ?? -1) {
        case .biometryNotAvailable: return .notSupported
        case .biometryNotEnrolled: return .notEnrolled
        case .passcodeNotSet: return .passcodeNotSet
        case .biometryLockout: return .lockout
        default: return .unavailable
        }
    }

    static var isAvailable: Bool { status == .available }

    /// 能否走解锁登录：生物识别可用，或至少设备密码可作回退
    /// （.deviceOwnerAuthentication 口径，G14）。两者皆无才不可用。
    static var canUnlock: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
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

    /// 解锁结果三分（G14）：成功 / 用户取消 / 失败（带可直接展示的原因）。
    enum AuthResult: Equatable {
        case success
        case cancelled
        case failed(String)
    }

    /// 用 `.deviceOwnerAuthentication`：生物识别失败/不可用时系统自动提供
    /// 设备密码回退，界面文案统一称「解锁登录（含设备密码回退）」。
    static func authenticate(reason: String = "解锁并登录知课") async -> AuthResult {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .failed(failureMessage(code: error.flatMap { LAError.Code(rawValue: $0.code) }))
        }
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication,
                                                  localizedReason: reason)
            return ok ? .success : .failed("解锁未通过，可重试，或输入账号密码登录")
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel:
                return .cancelled
            default:
                return .failed(failureMessage(code: error.code))
            }
        } catch {
            return .failed("解锁失败，可重试，或输入账号密码登录")
        }
    }

    private static func failureMessage(code: LAError.Code?) -> String {
        switch code ?? .invalidContext {
        case .authenticationFailed:
            return "\(kindName) 验证未通过，可重试，或输入账号密码登录"
        case .biometryLockout:
            return "生物识别已被锁定，可用设备密码解锁登录，或输入账号密码登录"
        case .biometryNotEnrolled:
            return "尚未录入面容/指纹，可用设备密码解锁登录，或输入账号密码登录"
        case .biometryNotAvailable:
            return "此设备不支持生物识别，可用设备密码解锁登录，或输入账号密码登录"
        case .passcodeNotSet:
            return "尚未设置设备密码，无法解锁登录，请输入账号密码登录"
        case .userFallback:
            return "已改用其他方式，请输入账号密码登录"
        default:
            return "解锁失败，可重试，或输入账号密码登录"
        }
    }
}
