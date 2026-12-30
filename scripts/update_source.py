#!/usr/bin/env python3
"""更新仓库根 source.json（SideStore / AltStore 源）里的知课版本条目。

用法：
  python3 scripts/update_source.py <版本> <更新说明> [--date ISO8601]
                                   [--size 字节数] [--build build号]
                                   [--source 路径] [--only-if-missing-or-incomplete]

行为：
  - 版本条目去重（同版本只保留一条）、按语义版本降序排列，最新在前
    （AltStore 按 versions 顺序判定最新版，顺序不能乱）。
  - downloadURL 固定指向版本永久资产
    https://github.com/PWHbut/zhike-ios/releases/download/v<版本>/Zhike-<版本>-unsigned.ipa
  - 已有条目未传 --date/--size/--build 时保留原值，不被覆盖成空。
  - --only-if-missing-or-incomplete（CI 用）：条目已存在且 size 已填时
    什么都不改直接退出，避免每次构建都改 source.json 产生无谓提交；
    条目缺失则新增，条目在但 size 未填（如发版前预置的条目）则只回填
    size/build，保留预置的详细更新说明与日期。
  - source.json 不存在时按知课元数据新建完整骨架（含 AltStore 必填的
    iconURL / appPermissions）；已存在时只补缺失的元数据字段，不覆盖手改内容。
"""
import argparse
import json
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUNDLE_ID = "com.zhike.app"
ICON_URL = ("https://raw.githubusercontent.com/PWHbut/zhike-ios/main/"
            "Zhike/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
APP_DESCRIPTION = (
    "知课 iOS 版：课表、成绩（学分加权平均分）、考试、空闲教室，"
    "登录教务后本地缓存先画、自动同步，支持上课/考试提醒、桌面小组件与灵动岛上课进度，"
    "Face ID 解锁登录，iPhone / iPad 自适应布局，最低 iOS 17.0。\n"
    "本源分发的是未签名 IPA，需用 SideStore / AltStore 以自己的 Apple ID 重签名安装，"
    "免费账号 7 天需续签。含学习通只读与手动签到、天气多模型合成、电费只读跳官方、自加课/画布排课、成绩预测沙盘与培养修读树。"
)


def version_key(version: str) -> tuple:
    """语义版本排序键：逐段取数字比较，缺段补 0（0.4 == 0.4.0）。"""
    parts = []
    for segment in version.split("."):
        match = re.match(r"\d+", segment)
        parts.append(int(match.group(0)) if match else 0)
    while len(parts) < 4:
        parts.append(0)
    return tuple(parts)


def default_source() -> dict:
    return {
        "name": "知课",
        "identifier": "com.zhike.app.source",
        "subtitle": "知课 iOS 版官方源",
        "description": "知课 iOS 版（侧载）更新源：在 SideStore / AltStore 添加本源后，"
                       "新版本会自动出现在更新列表里。",
        "iconURL": ICON_URL,
        "tintColor": "#2F6BFF",
        "featuredApps": [BUNDLE_ID],
        "apps": [default_app()],
        "news": [],
    }


def default_app() -> dict:
    return {
        "name": "知课",
        "bundleIdentifier": BUNDLE_ID,
        "developerName": "阔海",
        "subtitle": "课表 · 成绩 · 考试 · 空闲教室",
        "localizedDescription": APP_DESCRIPTION,
        "iconURL": ICON_URL,
        "tintColor": "#2F6BFF",
        "category": "utilities",
        "versions": [],
        # AltStore 必填且会与 IPA 实际权限核对：App 与小组件扩展共用
        # App Group（小组件共享课表），Info.plist 只有 Face ID 用途说明。
        "appPermissions": {
            "entitlements": ["com.apple.security.application-groups"],
            "privacy": {"NSFaceIDUsageDescription": "使用 Face ID 快速登录知课"},
        },
    }


def fill_missing(target: dict, defaults: dict) -> None:
    for key, value in defaults.items():
        target.setdefault(key, value)


def main() -> int:
    parser = argparse.ArgumentParser(description="更新 source.json 的知课版本条目")
    parser.add_argument("version", help="版本号，如 0.4.0（可带 v 前缀）")
    parser.add_argument("description", help="该版本更新说明（localizedDescription）")
    parser.add_argument("--date", help="发布日期 ISO 8601，默认现在（东八区）")
    parser.add_argument("--size", type=int, help="IPA 字节数（AltStore 必填）")
    parser.add_argument("--build", help="build 号（CFBundleVersion，AltStore 必填）")
    parser.add_argument("--source", default=str(ROOT / "source.json"),
                        help="source.json 路径，默认仓库根")
    parser.add_argument("--only-if-missing-or-incomplete", action="store_true",
                        help="条目已存在且 size 已填时不做任何修改（CI 用）")
    args = parser.parse_args()

    version = args.version.strip().lstrip("vV")
    if not re.fullmatch(r"\d+(\.\d+){1,3}", version):
        print(f"版本号不合法：{args.version!r}（应为如 0.4.0 的语义版本）", file=sys.stderr)
        return 2
    if args.size is not None and args.size <= 0:
        print(f"--size 必须为正整数：{args.size}", file=sys.stderr)
        return 2

    source_path = Path(args.source)
    if source_path.exists():
        source = json.loads(source_path.read_text(encoding="utf-8"))
    else:
        source = default_source()
    fill_missing(source, default_source())

    app = next((a for a in source["apps"] if a.get("bundleIdentifier") == BUNDLE_ID), None)
    if app is None:
        app = default_app()
        source["apps"].append(app)
    fill_missing(app, default_app())

    versions = app.setdefault("versions", [])
    existing = next((v for v in versions if v.get("version") == version), None)

    if args.only_if_missing_or_incomplete and existing is not None \
            and isinstance(existing.get("size"), int) and existing["size"] > 0:
        print(f"source.json 已含 v{version} 且 size 已填（{existing['size']} 字节），不修改")
        return 0
    if args.only_if_missing_or_incomplete and versions:
        latest = max(version_key(str(v.get("version", "0"))) for v in versions)
        if version_key(version) < latest:
            # 构建的还是旧版本（如发版条目已预置、MARKETING_VERSION 未升），
            # 不给旧版本加条目，避免 size 与已归档的旧版 IPA 对不上。
            print(f"构建版本 v{version} 低于 source.json 最新版，跳过回写")
            return 0

    now = datetime.now(timezone(timedelta(hours=8))).isoformat(timespec="seconds")
    entry = {"version": version}
    if args.build or (existing and existing.get("buildVersion")):
        entry["buildVersion"] = args.build or existing["buildVersion"]
    entry["date"] = args.date or (existing or {}).get("date") or now
    # CI 回填模式下保留预置的详细说明；手动运行则以传入说明为准。
    if args.only_if_missing_or_incomplete and existing \
            and existing.get("localizedDescription"):
        entry["localizedDescription"] = existing["localizedDescription"]
    else:
        entry["localizedDescription"] = args.description
    entry["downloadURL"] = (
        f"https://github.com/PWHbut/zhike-ios/releases/download/"
        f"v{version}/Zhike-{version}-unsigned.ipa")
    size = args.size if args.size is not None else (existing or {}).get("size")
    if size:
        entry["size"] = size
    entry["minOSVersion"] = "17.0"

    # 去重后按语义版本降序，最新在前。
    versions = [v for v in versions if v.get("version") != version]
    versions.append(entry)
    versions.sort(key=lambda v: version_key(str(v.get("version", "0"))), reverse=True)
    app["versions"] = versions

    source_path.write_text(
        json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"source.json 已更新：v{version}（共 {len(versions)} 个版本，最新 "
          f"v{versions[0]['version']}，size={entry.get('size', '未填')}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
