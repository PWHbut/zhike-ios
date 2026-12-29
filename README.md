# 知课 iOS 版（独立工程）

与安卓版完全分开：独立工程、独立仓库，不影响安卓正式线。

## 第一版（0.1.0）已包含
- SwiftUI 原生外壳：顶栏（标题/更新于/刷新/铃铛）+ 悬浮胶囊底栏五栏
  （概览 / 课表 / 空闲教室 / 成绩 / 更多，与安卓正式版一致）
- 登录页：账号密码存 Keychain，Face ID / Touch ID 解锁
- 概览（今日课程 + 近期考试）、课表（按星期）、空闲教室（按楼栋筛选）、
  成绩（加权平均分/学分）、更多（提醒开关、提前量、生物识别开关）
- 本地通知：上课前提醒
- WidgetKit 小组件：今日课程（App Group 共享数据）
- GitHub Actions macos 云端无签名编译验证

## 当前状态（实话）
- 数据层是演示数据（MockAcademicService）。安卓版教务逻辑在 Python
  （urp.py / app.py），iOS 需逐个移植为 Swift：登录+验证码、课表、成绩、
  考试、空闲教室，串行请求与限流口径与安卓一致。接口已留好
  （AcademicService / LiveAcademicService），移植完切换即可。
- 学习通、校园服务（电费/乐校通）、天气、灵动岛尚未做。

## 编译
本机需 Mac + Xcode，或用 GitHub Actions 云端编译：
`brew install xcodegen && xcodegen generate` 后打开 Zhike.xcodeproj。
真机安装：免费 Apple 账号可装自己手机（7 天过期）；
给别人装需 Apple Developer Program（大陆 688 元/年）走 TestFlight / App Store。
