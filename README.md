<div align="center">

# 云析 · YunX（Flutter 版）

**网盘分享链接解析与高速下载 —— Flutter 重写**

![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter)
![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows%20%7C%20iOS-3DDC84)
![License](https://img.shields.io/badge/license-AGPL--3.0-blue)

</div>

***

## 这是什么

本仓库是 [云析 YunX](https://github.com/CYQawa/YunX) Android 版（Kotlin / Jetpack Compose）的 **Flutter 重写工程**。

> **状态：主要功能已完成迁移。** 解析、账号、云盘、上传、下载、在线播放、书签、公告、设置等链路均已接入，仍在持续对齐 Android 原版细节。Android 版已可直接安装；Windows 桌面版已适配布局、下载目录、网页登录、内置播放器与桌面设置；iOS 已接入 Gopeed 下载内核、后台/锁屏保活、下载进度通知、链接唤起和保存到本地。

下载引擎使用 [Gopeed](https://github.com/GopeedLab/gopeed) 内核。

## 功能

- **分享解析**：夸克、UC、迅雷、百度、139、123 云盘、115、光鸭、蓝奏云、蓝奏云优享版；支持提取码与剪贴板识别。
- **视频解析与播放**：抖音、快手、微博、AcFun、哔哩哔哩、小红书、Pixiv；支持视频直链、图集原图、AcFun HLS，以及按「作品标题/图片」分组的批量下载。解析出的视频和音频可在结果页直接在线播放，支持倍速、音量、全屏、手势与键盘快捷键。抖音通过内置隐藏 WebView 运行页面挑战，首次解析可能需要 20–30 秒。
  > 哔哩哔哩 DASH 分轨合轨尚未接入，当前走单文件直链；微博/抖音动图按静态图保存。
- **多账号**：网页登录、Cookie、Token 三种方式，多账号切换与凭证失效标记。
- **个人网盘**：目录浏览、缩略图、新建文件夹、重命名、移动、删除、取直链、上传、转存与创建分享（按平台能力）。
- **下载**：Gopeed 内核，多线程分片与断点续传；并发数与线程数设置、自定义下载目录、前台通知、锁屏继续；完成后可打开、删除或直接安装 APK。iOS 端已接入 Gopeed 静态内核，下载期间通过 `UIBackgroundModes=audio` 静音音频保活，首次下载会请求通知权限，并在通知中心/锁屏持续更新文件名、进度条与下载速度；支持保存到「文件」App、自定义下载目录（security-scoped bookmark 跨重启恢复）、长按操作、系统分享、发送到电脑（Range/206 + 二维码）与迅雷视频通道首包探测；Android 端支持系统分享面板与文本唤起。
- **预览**：图片与文本在线查看；视频、音频使用内置 media_kit 播放器，自动携带与下载一致的 Referer / User-Agent / Cookie，支持 HLS。下载完成任务的长按面板可直接查看详情与在线预览。
- **解析历史**：成功解析的视频与网盘分享自动保存在本机，支持关键词搜索、分类筛选、复制链接/提取码、再次解析、删除与清空；最多保留 200 条。
- **链接唤起**：Android 上可从浏览器「打开方式」、系统分享或长按选中文字直接进入解析；iOS 通过 URL Scheme `yunx://resolve?url=...&pwd=...` 唤起；设置页可按平台启停。
- **桌面端**：Windows 使用双栏欢迎页、固定侧边导航、WebView2 网页登录、内置在线播放器和桌面设置；下载保存位置可选择文件夹，支持完成后在资源管理器中定位文件。
- **认证备份**：使用 PBKDF2-HMAC-SHA256 + AES-256-GCM 加密导出，Android 与 Windows 生成的 `.yunx` 文件可以互相导入恢复。
- **其他**：书签、公告、运行日志、深色模式与主题色、应用图标变体、首次启动引导。

## 平台

| 平台 | 状态 |
|---|---|
| Android | 主要功能已迁移，持续对齐原版 |
| Windows | 已适配桌面布局、WebView2 网页登录、文件保存目录与桌面设置 |
| iOS | 已接入 Gopeed 下载内核（从 Gopeed 源码经 gomobile bind 构建 `Gopeed.xcframework`）、WKWebView 网页登录 Cookie 桥、相册保存图片、保存到本地/自定义目录、后台锁屏下载保活、下载进度本地通知、`yunx://` 链接唤起；IPA 未签名，需自行签名安装 |

## 构建

需要 Flutter 3.50 / Dart 3.14 及以上。

```bash
flutter pub get
flutter build apk --release
flutter build windows --release
```

APK 产物为 `build/app/outputs/flutter-apk/app-release.apk`。本地直接构建且未提供签名环境变量时产物**未签名**，安装前需要自行签名：

```bash
apksigner sign --ks your-release.jks \
  --ks-key-alias <alias> \
  --ks-pass pass:<密钥库口令> --key-pass pass:<密钥口令> \
  --out yunx-signed.apk app-release.apk
```

GitHub Actions 的 Android 发布包只包含 `arm64-v8a`（约 40 MB，不打 universal 包），仓库配置 `KEYSTORE_BASE64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD` 四个 Secrets 后会自动用正式证书签名，产物名为 `yunx-release-signed.apk`；Secrets 未配置时才输出 `yunx-release-unsigned.apk`。签名证书与口令只保存在 GitHub Secrets，不要提交到仓库或写进日志。

iOS 需要在 macOS 上构建。仓库不提交整个 `ios/` 目录（模板文件多、还含二进制图标），构建前先准备 Gopeed iOS 静态内核，再用官方模板生成工程、打上云析补丁并生成图标：

```bash
# 1. 从 Gopeed 源码构建云析定制的 iOS 静态内核（gomobile bind -> Gopeed.xcframework）
git clone --depth 1 https://github.com/GopeedLab/gopeed.git gopeed-src
mkdir -p gopeed-src/bind/yunxios
cat > gopeed-src/bind/yunxios/main.go <<'GO'
package libgopeed

import (
	"encoding/json"
	"errors"

	"github.com/GopeedLab/gopeed/pkg/rest"
	"github.com/GopeedLab/gopeed/pkg/rest/model"
)

func Start(cfg string) (int, error) {
	var config model.StartConfig
	if err := json.Unmarshal([]byte(cfg), &config); err != nil {
		return 0, err
	}
	config.ProductionMode = true
	config.NativeMode = false
	port, err := rest.Start(&config)
	if err != nil {
		return 0, err
	}
	if port <= 0 {
		return 0, errors.New("gopeed: API server did not start (port 0)")
	}
	return port, nil
}

func Stop() {
	rest.Stop()
}
GO

export PATH="$(go env GOPATH)/bin:$PATH"
go install golang.org/x/mobile/cmd/gomobile@latest
go install golang.org/x/mobile/cmd/gobind@latest
cd gopeed-src
gomobile init
go get golang.org/x/mobile/bind
gomobile bind \
  -tags nosqlite \
  -ldflags="-w -s -checklinkname=0" \
  -target=ios \
  -o "$PWD/../Gopeed.xcframework" \
  github.com/GopeedLab/gopeed/bind/yunxios
cd ..

# 2. 生成 iOS 工程、打补丁、放入 Gopeed 内核并构建未签名 IPA
flutter create --platforms=ios --org com.yunx --project-name yunx .
rm -f test/widget_test.dart yunx.iml flutter_*.log
python3 tool/ios/apply_ios_patches.py
mkdir -p ios/Frameworks
cp -R Gopeed.xcframework ios/Frameworks/Gopeed.xcframework
python3 -m pip install pillow
python3 tool/ios/gen_app_icons.py
flutter build ios --release --no-codesign
```

`tool/ios/apply_ios_patches.py` 会把 Bundle ID 改为 `com.yunx.flutter`、写入显示名「云析」与权限说明、注册 `yunx` URL Scheme、开启 `UIBackgroundModes=audio` 和 ATS 白名单例外，并用 `tool/ios/AppDelegate.swift` 覆盖模板 AppDelegate（含 `yunx/system`、`yunx/webview_cookie`、`yunx/download_storage`、`yunx/gopeed`、`yunx/deep_links`、`yunx/background_keepalive`、`yunx/download_service` 原生通道桥）。补丁还会在 xcconfig 中追加 `ios/Frameworks/Gopeed.xcframework/ios-arm64` 搜索路径和 `-framework Gopeed -lresolv` 链接参数。

GitHub Actions 的 `build.yml` 中 `quality` 任务会在 push / pull_request 时运行 `flutter analyze` 与 `flutter test`；`workflow_dispatch` 触发构建时，`iOS 未签名 IPA` job 会自动完成 Gopeed 内核构建、工程生成、补丁、图标、编译与打包（产物 `yunx-ios-unsigned.ipa`，勾选 release 时上传到 GitHub Release）。该 IPA 未签名，需用证书重签（Sideloadly、AltStore 等）后才能安装到真机。真机验收步骤见 [docs/ios-smoke-test.md](docs/ios-smoke-test.md)。

## 本地开发

```bash
flutter run
flutter analyze
flutter test
```

CI 的 `quality` 任务会执行 `flutter analyze --no-fatal-infos` 与 `flutter test --reporter expanded`。本地 Windows 运行测试时，涉及原生通道的用例通过 `DownloadStorage(desktopOverride: false, iosOverride: false)` 强制走 Android 分支；`download_engine_test` 在所有平台校验断点续传清单落盘。iOS 真机功能验收按 [docs/ios-smoke-test.md](docs/ios-smoke-test.md) 清单逐项勾选。

Windows 桌面版使用与 Android 相同的 Dart 业务层，并内置基于 Microsoft Edge WebView2 的网页登录与基于 media_kit / libmpv 的在线播放器。Windows 安装包会携带 `libmpv-2.dll` 和 ANGLE 运行库。Windows 10/11 通常自带 WebView2 Runtime；缺失时应用会提示安装，也可改用手动 Cookie / Token 登录。认证信息的加密导出/导入在 Android 与 Windows 通用，双方备份文件可互相恢复。Android 专属的通知、电池优化和应用图标变体设置不会出现在 Windows 设置页。

## 包名与版本

| 项 | 值 | 说明 |
|---|---|---|
| applicationId | `com.yunx.flutter` | 独立包名，不能覆盖升级 `com.yunx.app`；debug 变体带 `.debug` 后缀 |
| versionName / Code | `1.0.0-beta` / `1` | 见 `pubspec.yaml` 与 `android/app/build.gradle.kts` |
| minSdk / targetSdk | 24 / 34 | 与 Android 版一致 |
| 主分支 | `flutter` | `master` 留给 Android 版 |

## 目录结构

```
lib/
├── main.dart                入口与全局错误捕获
├── app/                     根 Widget、导航、MD3 主题
├── core/                    全局常量
├── data/
│   ├── auth/                多账号、书签、旧版数据库迁移
│   ├── cloud/               各网盘 provider 与能力注册
│   ├── db/                  Drift 表、迁移、生成码
│   ├── download/            Gopeed 接入、下载任务、文件保存/打开/安装
│   ├── history/             本机解析历史
│   ├── network/             各平台接口、Cookie、分享链接解析
│   ├── upload/              上传编排与模型
│   └── ...                  公告、设置、系统能力、日志、备份
├── features/                页面与 controller（解析、账号、下载、设置、登录、预览等）
└── ui/                      跨页面复用组件
android/                     Kotlin 原生桥、前台下载服务
windows/                     Windows 桌面工程（Gopeed 运行库与桌面窗口）
tool/                        图标生成脚本
tool/ios/                    iOS 工程补丁脚本（AppDelegate 原生桥、Info.plist/pbxproj 补丁、图标生成）
docs/                        iOS 真机 smoke test 清单等文档
assets/                      平台图标与应用图标
test/                        单元与 Widget 测试
```

## 开源协议

本项目沿用上游 **GNU AGPL-3.0** 协议，版权归 **CYQawa** 所有，详见 [LICENSE](LICENSE)。

如果你使用了本项目的代码，请同样以 AGPL-3.0 开放源代码。

> 云析永远免费开源。如果你是在任何地方"花钱买到"的，说明你被骗了，请立即退款。

### 第三方组件

- **[Gopeed](https://github.com/GopeedLab/gopeed)** —— 下载内核，GPL-3.0。
  本应用以独立内核形式集成，其源代码与许可证见上游仓库；分发时须一并提供获取方式。
- **[media_kit](https://github.com/media-kit/media-kit)** —— 跨平台音视频播放库，MIT；其预编译的 libmpv / FFmpeg / ANGLE 运行库来源与许可证以上游发布为准，分发时须保留来源说明。
