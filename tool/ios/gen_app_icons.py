#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从 assets/icon/app_icon.png 生成 iOS 工程需要的 AppIcon 与 LaunchImage 占位图。

Flutter 的 `flutter create --platforms=ios` 模板只带 Contents.json，不带实际 PNG。
仓库里不提交二进制图标，由构建脚本（或本地开发者）运行本脚本重新生成：

    python3 -m pip install pillow
    python3 tool/ios/gen_app_icons.py
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:  # pragma: no cover - 仅在缺少 Pillow 时触发
    sys.stderr.write("缺少 Pillow，请先执行：python3 -m pip install pillow\n")
    raise

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "assets" / "icon" / "app_icon.png"
ASSETS = ROOT / "ios" / "Runner" / "Assets.xcassets"
ICON_DIR = ASSETS / "AppIcon.appiconset"
LAUNCH_DIR = ASSETS / "LaunchImage.imageset"


def generate_app_icons() -> int:
    contents = json.loads((ICON_DIR / "Contents.json").read_text(encoding="utf-8"))
    icon = Image.open(SOURCE).convert("RGBA")
    width, height = icon.size
    side = min(width, height)
    left = (width - side) // 2
    top = (height - side) // 2
    icon = icon.crop((left, top, left + side, top + side))
    # iOS 应用图标不允许带透明通道：铺白底后转成 RGB。
    canvas = Image.new("RGB", (side, side), (255, 255, 255))
    canvas.paste(icon, mask=icon.split()[3])

    count = 0
    for item in contents.get("images", []):
        filename = item.get("filename")
        if not filename:
            continue
        size = float(item["size"].split("x")[0])
        scale = int(item["scale"].replace("x", ""))
        pixels = int(round(size * scale))
        out = canvas.resize((pixels, pixels), Image.LANCZOS)
        out.save(ICON_DIR / filename, "PNG", optimize=True)
        count += 1
    return count


def generate_launch_images() -> int:
    contents = json.loads((LAUNCH_DIR / "Contents.json").read_text(encoding="utf-8"))
    count = 0
    for item in contents.get("images", []):
        filename = item.get("filename")
        if not filename:
            continue
        # 模板默认就是 1x1 透明占位图，启动页内容由 LaunchScreen.storyboard 决定。
        Image.new("RGBA", (1, 1), (0, 0, 0, 0)).save(
            LAUNCH_DIR / filename, "PNG", optimize=True
        )
        count += 1
    return count


def main() -> None:
    icons = generate_app_icons()
    launches = generate_launch_images()
    print(f"AppIcon: {icons} 张，LaunchImage: {launches} 张（源图 {SOURCE.relative_to(ROOT)}）")


if __name__ == "__main__":
    main()
