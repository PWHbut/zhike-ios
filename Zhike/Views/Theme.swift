import SwiftUI
import UIKit

/// 知课统一主题：动态深浅色（UIColor trait 解析），深色底约 #161E29、
/// 卡片逐级提亮分层，主蓝克制不刺眼。各页只引用这里，不再散写颜色。
enum ZK {
    // MARK: - 颜色（浅色 / 深色）

    /// 主色：克制的蓝，深色下略提亮保证对比度。
    static let primary = dynamic(light: 0x2F6BFF, dark: 0x5B8DEF)
    /// 主色深一档（渐变收尾、按压态）。
    static let primaryDark = dynamic(light: 0x1D4FD1, dark: 0x3D6FD6)
    /// 页面底色：浅色浅灰蓝，深色 #161E29（不太深、层次靠卡片提亮）。
    static let background = dynamic(light: 0xF2F4F7, dark: 0x161E29)
    /// 卡片底色：比页面底亮一档。
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1E2938)
    /// 浮起卡片（弹窗内卡片、选中块）：再亮一档。
    static let cardElevated = dynamic(light: 0xFFFFFF, dark: 0x27344A)
    static let textPrimary = dynamic(light: 0x14181F, dark: 0xF2F5F9)
    static let textSecondary = dynamic(light: 0x5B6572, dark: 0x9AA7B8)
    /// 分隔线/细边框：浅色黑 8%，深色白 10%。
    static let separator = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.08)
    })
    static let success = dynamic(light: 0x1E9E5A, dark: 0x3ECF7E)
    static let warning = dynamic(light: 0xD9820B, dark: 0xF5A83D)
    static let danger = dynamic(light: 0xD92D20, dark: 0xFF6B5E)

    // MARK: - 尺寸与动效

    static let radiusCard: CGFloat = 14
    static let radiusSmall: CGFloat = 10
    static let spacing: CGFloat = 10
    static let pagePadding: CGFloat = 13

    /// 全 App 共用 iOS 原生弹簧：切页、药丸、展开与分段切换统一手感。
    static let spring: Animation = .spring(response: 0.35, dampingFraction: 0.8)
    /// 弹动效果关闭时的平滑原生过渡（不回弹，仍流畅自然）。
    static let smooth: Animation = .easeInOut(duration: 0.2)

    /// 统一动画口径：系统「减弱动态效果」优先（无动画），
    /// 其次弹动开关决定弹簧或平滑过渡。各页禁止散写动画参数。
    static func animation(bounceEnabled: Bool, reduceMotion: Bool) -> Animation? {
        if reduceMotion { return nil }
        return bounceEnabled ? spring : smooth
    }

    // MARK: - 字号（对齐安卓正式版：页标题20/卡标题15/正文14/次文12.5/辅助11.5）
    // Font.system(size:weight:) 没有 relativeTo 参数（那是 Font.custom 的），
    // 写了即编译报错；改经 UIFontMetrics 按文本样式缩放，保留系统字号
    // （Dynamic Type）缩放，大字号下仍自适应不截断。计算属性每次取用
    // 现算，系统字号变化触发重绘时自动跟随。
    static var fontPageTitle: Font { scaledFont(size: 20, weight: .semibold, relativeTo: .title2) }
    static var fontCardTitle: Font { scaledFont(size: 15, weight: .semibold, relativeTo: .headline) }
    static var fontBody: Font { scaledFont(size: 14, weight: .regular, relativeTo: .body) }
    static var fontBodyBold: Font { scaledFont(size: 14, weight: .semibold, relativeTo: .body) }
    static var fontSub: Font { scaledFont(size: 12.5, weight: .regular, relativeTo: .subheadline) }
    static var fontSubBold: Font { scaledFont(size: 12.5, weight: .semibold, relativeTo: .subheadline) }
    static var fontCaption: Font { scaledFont(size: 11.5, weight: .regular, relativeTo: .caption1) }
    static var fontCaptionBold: Font { scaledFont(size: 11.5, weight: .semibold, relativeTo: .caption1) }
    static var fontMicro: Font { scaledFont(size: 10.5, weight: .regular, relativeTo: .caption2) }
    static var fontMicroBold: Font { scaledFont(size: 10.5, weight: .semibold, relativeTo: .caption2) }
    static var fontKPI: Font { scaledFont(size: 21, weight: .bold, relativeTo: .title2) }
    /// 课表网格地点/教师 9pt（宁小勿切），同样随系统字号缩放。
    static var fontGridMeta: Font { scaledFont(size: 9, weight: .regular, relativeTo: .caption2) }

    private static func scaledFont(size: CGFloat, weight: UIFont.Weight,
                                   relativeTo style: UIFont.TextStyle) -> Font {
        Font(UIFontMetrics(forTextStyle: style)
            .scaledFont(for: UIFont.systemFont(ofSize: size, weight: weight)))
    }

    // MARK: - 课程配色（前 12 色精选色板，超出黄金角无限生成，同课同色、不同课不同色）

    static let coursePalette: [Color] = [
        dynamic(light: 0x2F6BFF, dark: 0x5B8DEF), // 蓝
        dynamic(light: 0x0E9F8A, dark: 0x2EC4AC), // 青绿
        dynamic(light: 0xE8762D, dark: 0xF59A56), // 橙
        dynamic(light: 0x8B5CF6, dark: 0xA78BFA), // 紫
        dynamic(light: 0xE04A7A, dark: 0xF2789C), // 粉红
        dynamic(light: 0x3E9E4F, dark: 0x5CC46E), // 绿
        dynamic(light: 0xC7A008, dark: 0xE3C33C), // 黄（压暗保对比）
        dynamic(light: 0x0E8FC7, dark: 0x38B6E8), // 天蓝
        dynamic(light: 0xD64545, dark: 0xF07575), // 红
        dynamic(light: 0x6B7FD7, dark: 0x93A5E8), // 靛蓝
        dynamic(light: 0xA85B2A, dark: 0xC97F4A), // 棕橙
        dynamic(light: 0x5B8C5A, dark: 0x7FB07D), // 灰绿
    ]

    /// 取色：0..<12 用精选色板（自定义选色下标稳定）；>=12 按黄金角
    /// 137.508° 色相均布无限生成，序号不同色相必不同，课程再多不撞色；
    /// 负数按 0 处理。明度随轮次微调，进一步拉开相近色相。
    static func courseColor(_ index: Int) -> Color {
        let i = max(index, 0)
        if i < coursePalette.count { return coursePalette[i] }
        let hue = (Double(i) * 137.508).truncatingRemainder(dividingBy: 360) / 360
        let lift = Double((i / coursePalette.count) % 3 - 1) * 0.05
        return Color(UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(hue: hue, saturation: 0.55, brightness: 0.92 + lift, alpha: 1)
                : UIColor(hue: hue, saturation: 0.72, brightness: 0.80 + lift, alpha: 1)
        })
    }

    /// 0xRRGGBB 动态色：按当前界面风格解析，深浅切换即时跟随。
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { trait in
            UIColor(rgb: trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: 1)
    }
}

extension View {
    /// 按统一口径给状态变化加原生动画（减弱动态效果时自动无动画）。
    func zkAnimation<Value: Equatable>(value: Value, bounceEnabled: Bool,
                                       reduceMotion: Bool) -> some View {
        animation(ZK.animation(bounceEnabled: bounceEnabled,
                               reduceMotion: reduceMotion), value: value)
    }

    /// 统一卡片外观：卡片底色 + 16 圆角 + 细边框（内边距由调用方决定）。
    func zkCard() -> some View {
        background(ZK.card, in: RoundedRectangle(cornerRadius: ZK.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ZK.radiusCard, style: .continuous)
                    .strokeBorder(ZK.separator, lineWidth: 0.5)
            )
    }
}

/// 中文时间文案：统一 zh_CN、24 小时制，不跟系统区域漂移。
enum ZKFormat {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = pattern
        return f
    }

    /// "10:57"（24 小时制）。
    static func time(_ date: Date) -> String {
        formatter("HH:mm").string(from: date)
    }

    /// "12月30日 10:57"。
    static func dateTime(_ date: Date) -> String {
        formatter("M月d日 HH:mm").string(from: date)
    }

    /// "12月30日 星期三"（顶栏问候副标题）。
    static func date(_ date: Date) -> String {
        formatter("M月d日 EEEE").string(from: date)
    }

    /// 时段问候：hour 为 0...23，越界按深夜兜底不崩溃。
    static func greeting(hour: Int) -> String {
        switch hour {
        case 5..<9: return "早上好"
        case 9..<12: return "上午好"
        case 12..<14: return "中午好"
        case 14..<18: return "下午好"
        case 18..<23: return "晚上好"
        default: return "夜深了"
        }
    }
}
