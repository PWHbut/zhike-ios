# 知课 iOS 版（独立工程）

与安卓版完全分开：独立工程、独立仓库，不影响安卓正式线。

## 0.2.0 已包含
- SwiftUI 原生外壳：顶栏（标题/更新于/刷新/铃铛）+ 悬浮胶囊底栏五栏
  （概览 / 课表 / 空闲教室 / 成绩 / 更多，与安卓正式版一致）
- 登录页：账号密码存 Keychain，Face ID / Touch ID 解锁
- 概览（今日课程 + 近期考试）、课表（按星期）、空闲教室（按楼栋筛选）、
  成绩（加权平均分/学分）、更多（提醒开关、提前量、生物识别开关）
- 本地通知：上课前提醒
- WidgetKit 小组件：今日课程（App Group 共享数据）
- GitHub Actions macos 云端无签名编译验证

## 当前状态
- 教务真实数据已移植 Swift（LiveAcademicService，协议/解析口径与安卓 urp.py 一致）：
  登录+验证码（Vision OCR 预填、Face ID 自动识别重试）、课表、成绩、考试、空闲教室；
  同一会话串行请求，单域失败保留本地缓存并如实报错，冷启动先画缓存。
- 节次作息按学校正式作息校准（1节 08:20-09:05 … 10节 19:20-20:05），当前教学周/周次过滤已接。
- Live Activity 灵动岛上课进度（设置可关）、WidgetKit 小组件、上课提醒通知。
- iPhone + iPad 原生适配：iPad regular 走 NavigationSplitView 侧边栏、整周多列课表、
  多列卡片，横竖屏/分屏自适应；TARGETED_DEVICE_FAMILY 1,2。
- v0.6.0：通知中心/全局搜索/学分培养/个人信息/学期报告/小组件五种、
  学习通只读+手动签到（守边界）、天气（含多模型温度合成）/电费只读跳官方/乐校通扫码、
  自加课/画布排课（合并课表全域）、成绩预测沙盘/培养修读树（partial 如实标注）；
  新功能各带设置开关。逐页对齐表见 `docs/功能UI补齐清单.md` 第 6 节。
- 本机 Linux 无 Xcode，Swift 编译与模拟器测试以 CI（macos）结果为准；
  Face ID/通知/灵动岛/侧载重签效果只能真机证明。

## 编译
推送前先跑本地静态检查（括号/语法残留/actor 裸调用 static/重复声明/YAML/plist）：
`python3 scripts/precheck.py`，通过再推送，避免 CI 失败邮件。
CI 为单 job（macos-latest，当前 Xcode 26.6、非 Xcode 27；iOS 27 适配靠可用性守卫+新 SDK 时自动采用）顺序跑测试→构建→打包 IPA→模拟器截图，不用多 runner 矩阵抢跑
（被取消的 job 会发失败邮件）。
模拟器截图：CI 在 iPhone 模拟器以演示数据模式（`ZHIKE_SCREENSHOT_PAGE` 指定页面，
不读真实账号、不连教务）逐页截登录/概览/课表/空闲教室/成绩/更多，
打包 `screenshots.zip` 上传滚动 `sideload` Release 资产（不用 Actions artifact）。
本机需 Mac + Xcode，或用 GitHub Actions 云端编译：
`brew install xcodegen && xcodegen generate` 后打开 Zhike.xcodeproj。
真机安装：免费 Apple 账号可装自己手机（7 天过期）；
给别人装需 Apple Developer Program（大陆 688 元/年）走 TestFlight / App Store。
