#!/usr/bin/env bash
# 模拟器逐页截图（CI 单 job 内调用）：构建模拟器版 -> 清空并启动 iPhone
# 模拟器 -> 安装 -> 以演示数据模式逐页启动（登录/概览/课表/空闲教室/
# 成绩/更多）-> simctl 截图 -> 打包 screenshots.zip。
# 演示模式不读真实账号、不连教务；模拟器先 erase，杜绝残留数据入镜。
# 用法：SIM_ID=<模拟器 UDID> bash scripts/screenshots.sh
set -euo pipefail

: "${SIM_ID:?需要 SIM_ID（iPhone 模拟器 UDID）}"
BUNDLE_ID="com.zhike.app"
DERIVED="${RUNNER_TEMP:-/tmp}/DerivedDataSim"
OUT_DIR="${GITHUB_WORKSPACE:-$PWD}/screenshots"
ZIP_PATH="${GITHUB_WORKSPACE:-$PWD}/screenshots.zip"

echo "== 构建模拟器版 =="
xcodebuild build \
  -project Zhike.xcodeproj -scheme Zhike \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO

APP="$DERIVED/Build/Products/Debug-iphonesimulator/Zhike.app"
test -d "$APP"
test -x "$APP/Zhike"

echo "== 清空并启动模拟器 =="
xcrun simctl shutdown "$SIM_ID" >/dev/null 2>&1 || true
xcrun simctl erase "$SIM_ID"
xcrun simctl boot "$SIM_ID"
xcrun simctl bootstatus "$SIM_ID" -b

echo "== 安装 =="
xcrun simctl install "$SIM_ID" "$APP"
# 状态栏统一 9:41 / 满电满格，截图口径一致（失败不阻断）。
xcrun simctl status_bar "$SIM_ID" override \
  --time "9:41" --batteryState charged --batteryLevel 100 \
  --cellularBars 4 --wifiBars 3 >/dev/null 2>&1 || true

rm -rf "$OUT_DIR" "$ZIP_PATH"
mkdir -p "$OUT_DIR"

# 页面:文件名（与 ScreenshotPage rawValue 对应）
PAGES=(
  "login:01-login.png"
  "overview:02-overview.png"
  "schedule:03-schedule.png"
  "freerooms:04-freerooms.png"
  "grades:05-grades.png"
  "more:06-more.png"
)

for entry in "${PAGES[@]}"; do
  page="${entry%%:*}"
  file="${entry##*:}"
  echo "== 截图 $page -> $file =="
  xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  SIMCTL_CHILD_ZHIKE_SCREENSHOT_PAGE="$page" \
    xcrun simctl launch "$SIM_ID" "$BUNDLE_ID"
  # 等首帧 + 演示数据注入 + 登录 sheet 动画完成再截。
  sleep 5
  xcrun simctl io "$SIM_ID" screenshot "$OUT_DIR/$file"
  test -s "$OUT_DIR/$file"
done

xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1 || true

{
  echo "知课 iOS 模拟器截图（演示数据，非真实账号）"
  echo "commit: ${GITHUB_SHA:-local}"
  echo "页面: 登录 / 概览 / 课表 / 空闲教室 / 成绩 / 更多"
} > "$OUT_DIR/README.txt"

(cd "$OUT_DIR" && zip -qry "$ZIP_PATH" .)
unzip -l "$ZIP_PATH"
ls -lh "$ZIP_PATH"
shasum -a 256 "$ZIP_PATH"
