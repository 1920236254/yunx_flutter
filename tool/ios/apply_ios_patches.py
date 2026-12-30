#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""在 `flutter create --platforms=ios` 生成模板后，给 iOS 工程打上云析的补丁。

仓库里不提交整个 ios/ 目录（模板文件较多且含二进制图标），CI 与本地构建前执行：

    flutter create --platforms=ios --org com.yunx --project-name yunx .
    python3 tool/ios/apply_ios_patches.py

本脚本做三件事：
1. `Runner.xcodeproj` 的 Bundle ID 从 `com.yunx.yunx` 改为 `com.yunx.flutter`（与 Android 一致）；
2. `Info.plist` 写入显示名「云析」、URL Scheme、ATS、相册/文件共享等权限说明；
3. 用 `tool/ios/AppDelegate.swift` 覆盖模板的 AppDelegate（含 `yunx/system`、`yunx/webview_cookie`、
   `yunx/download_storage` 的原生通道桥）。
"""

from __future__ import annotations

import plistlib
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
IOS = ROOT / "ios"
PBXPROJ = IOS / "Runner.xcodeproj" / "project.pbxproj"
INFO_PLIST = IOS / "Runner" / "Info.plist"
APP_DELEGATE = IOS / "Runner" / "AppDelegate.swift"

OLD_BUNDLE_ID = "com.yunx.yunx"
NEW_BUNDLE_ID = "com.yunx.flutter"


def patch_pbxproj() -> None:
    with PBXPROJ.open("r", encoding="utf-8", newline="") as fh:
        text = fh.read()
    if OLD_BUNDLE_ID not in text and NEW_BUNDLE_ID in text:
        print("pbxproj: Bundle ID 已是", NEW_BUNDLE_ID)
        return
    count = text.count(OLD_BUNDLE_ID)
    if count == 0:
        raise SystemExit("pbxproj 中既没有 com.yunx.yunx 也没有 com.yunx.flutter，模板可能已变化")
    text = text.replace(OLD_BUNDLE_ID, NEW_BUNDLE_ID)
    with PBXPROJ.open("w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    print(f"pbxproj: 替换 Bundle ID {count} 处 -> {NEW_BUNDLE_ID}")


def patch_info_plist() -> None:
    with INFO_PLIST.open("rb") as fh:
        info = plistlib.load(fh)

    info["CFBundleDisplayName"] = "云析"
    info["CFBundleURLTypes"] = [
        {
            "CFBundleTypeRole": "Viewer",
            "CFBundleURLName": "com.yunx.flutter.yunx",
            "CFBundleURLSchemes": ["yunx"],
        }
    ]
    info["ITSAppUsesNonExemptEncryption"] = False
    info["LSSupportsOpeningDocumentsInPlace"] = True
    info["NSAppTransportSecurity"] = {"NSAllowsArbitraryLoads": True}
    info["NSPhotoLibraryAddUsageDescription"] = "用于把下载的图片和视频保存到系统相册。"
    info["UIFileSharingEnabled"] = True

    with INFO_PLIST.open("wb") as fh:
        plistlib.dump(info, fh, sort_keys=True)
    print("Info.plist: 已写入显示名、URL Scheme、ATS、相册与文件共享配置")


def patch_app_delegate() -> None:
    source = HERE / "AppDelegate.swift"
    shutil.copyfile(source, APP_DELEGATE)
    print("AppDelegate.swift: 已替换为带原生通道桥的版本")


def main() -> None:
    if not PBXPROJ.exists():
        sys.exit("未找到 ios/Runner.xcodeproj，请先执行 flutter create --platforms=ios --org com.yunx --project-name yunx .")
    patch_pbxproj()
    patch_info_plist()
    patch_app_delegate()
    print("iOS 工程补丁完成")


if __name__ == "__main__":
    main()
