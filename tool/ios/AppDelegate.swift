import AVFoundation
import Flutter
import Photos
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // iOS 原生通道桥：补齐 Android 原生通道里 iOS 用得到的部分（打开链接、相册保存、WebView Cookie）。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "YunxIOSBridge") {
      YunxIOSBridge.register(with: registrar)
    }
  }
}

/// iOS 原生通道桥。
///
/// Android 侧这些能力写在 MainActivity / 原生插件里；iOS 工程里没有对应的原生模块，
/// 这里用纯 Flutter 通道补齐运行必需的部分：
/// - `yunx/system`：openUrl / systemAccentColor / setAppIconVariant
/// - `yunx/webview_cookie`：getCookie / clearCookies（webview_flutter 不暴露 WKWebView Cookie）
/// - `yunx/download_storage`：saveImage（保存图片到系统相册）/ pickDirectory（选择自定义下载目录）/
///   openFile（弹出系统「存储到文件」导出已下载文件）
/// - `yunx/gopeed`：start / stop（调用 Gopeed.xcframework 里的 Go 内核）
/// - `yunx/deep_links`：ready / open（接收 `yunx://resolve?url=...&pwd=...` 唤起）
/// - `yunx/background_keepalive`：setActive（下载期间进入后台/锁屏时用静音音频保活）
/// - `yunx/download_service`：start / update / stop（下载期间在系统通知中心展示/刷新进度）
///
/// 其余通道（permissions、legacy_crypto、auth_backup 等）
/// Dart 侧已有降级处理，这里不注册。
final class YunxIOSBridge: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate,
  FlutterSceneLifeCycleDelegate, UNUserNotificationCenterDelegate {
  static var shared: YunxIOSBridge?
  private static let downloadFolderBookmarkKey = "yunx.ios.download_folder_bookmark"
  private static let downloadNotificationIdentifier = "yunx.download.progress"

  private let systemChannel: FlutterMethodChannel
  private let cookieChannel: FlutterMethodChannel
  private let storageChannel: FlutterMethodChannel
  private let gopeedChannel: FlutterMethodChannel
  private let deepLinksChannel: FlutterMethodChannel
  private let backgroundChannel: FlutterMethodChannel
  private let downloadServiceChannel: FlutterMethodChannel
  private var pickDirectoryResult: FlutterResult?
  private var exportResult: FlutterResult?
  private var shareResult: FlutterResult?
  private var scopedFolderURL: URL?
  private var scopedFolderActive = false
  private var deepLinksReady = false
  private var pendingDeepLinks: [[String: Any]] = []
  private var downloadNotificationAuthorized = false
  private var downloadNotificationDenied = false
  private var downloadNotificationRequestInFlight = false
  private var downloadNotificationPayload: [String: Any]?
  private var lastDownloadNotificationAt = Date.distantPast

  static func register(with registrar: FlutterPluginRegistrar) {
    let bridge = YunxIOSBridge(messenger: registrar.messenger())
    shared = bridge
    // 提前初始化后台保活监听（锁屏/后台通知、音频中断恢复）。
    _ = BackgroundKeepAlive.shared
    UNUserNotificationCenter.current().delegate = bridge
    if #available(iOS 13.0, *) {
      // Flutter 3.35+ 默认走 UIScene 生命周期，URL 回调由场景代理转发给插件。
      registrar.addSceneDelegate(bridge)
    }
  }

  private init(messenger: FlutterBinaryMessenger) {
    systemChannel = FlutterMethodChannel(name: "yunx/system", binaryMessenger: messenger)
    cookieChannel = FlutterMethodChannel(name: "yunx/webview_cookie", binaryMessenger: messenger)
    storageChannel = FlutterMethodChannel(name: "yunx/download_storage", binaryMessenger: messenger)
    gopeedChannel = FlutterMethodChannel(name: "yunx/gopeed", binaryMessenger: messenger)
    deepLinksChannel = FlutterMethodChannel(name: "yunx/deep_links", binaryMessenger: messenger)
    backgroundChannel = FlutterMethodChannel(
      name: "yunx/background_keepalive",
      binaryMessenger: messenger
    )
    downloadServiceChannel = FlutterMethodChannel(
      name: "yunx/download_service",
      binaryMessenger: messenger
    )
    super.init()

    systemChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleSystem(call, result: result)
    }
    cookieChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleCookie(call, result: result)
    }
    storageChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleStorage(call, result: result)
    }
    gopeedChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleGopeed(call, result: result)
    }
    deepLinksChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleDeepLinks(call, result: result)
    }
    backgroundChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleBackgroundKeepAlive(call, result: result)
    }
    downloadServiceChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleDownloadService(call, result: result)
    }
    restoreScopedFolderAccess()
  }

  // MARK: - yunx/download_service

  private func handleDownloadService(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      downloadNotificationDenied = false
      ensureDownloadNotificationAuthorization { [weak self] granted in
        guard let self, granted, let payload = self.downloadNotificationPayload else { return }
        self.postDownloadNotification(payload, force: true)
      }
      result(nil)
    case "update":
      if let args = call.arguments as? [String: Any] {
        downloadNotificationPayload = args
        ensureDownloadNotificationAuthorization { [weak self] granted in
          guard let self, granted, let payload = self.downloadNotificationPayload else { return }
          self.postDownloadNotification(payload, force: false)
        }
      }
      result(nil)
    case "stop":
      downloadNotificationPayload = nil
      lastDownloadNotificationAt = .distantPast
      let center = UNUserNotificationCenter.current()
      center.removePendingNotificationRequests(withIdentifiers: [Self.downloadNotificationIdentifier])
      center.removeDeliveredNotifications(withIdentifiers: [Self.downloadNotificationIdentifier])
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 首次下载时请求通知权限；已授权直接复用，拒绝后本次运行不再重复弹窗。
  private func ensureDownloadNotificationAuthorization(_ completion: @escaping (Bool) -> Void) {
    if downloadNotificationAuthorized {
      completion(true)
      return
    }
    if downloadNotificationDenied || downloadNotificationRequestInFlight { return }
    downloadNotificationRequestInFlight = true
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { [weak self] settings in
      guard let self else { return }
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        DispatchQueue.main.async {
          self.downloadNotificationRequestInFlight = false
          self.downloadNotificationAuthorized = true
          completion(true)
        }
      case .denied:
        DispatchQueue.main.async {
          self.downloadNotificationRequestInFlight = false
          self.downloadNotificationDenied = true
          completion(false)
        }
      case .notDetermined:
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
          guard let self else { return }
          DispatchQueue.main.async {
            self.downloadNotificationRequestInFlight = false
            self.downloadNotificationAuthorized = granted
            self.downloadNotificationDenied = !granted
            completion(granted)
          }
        }
      @unknown default:
        DispatchQueue.main.async {
          self.downloadNotificationRequestInFlight = false
          self.downloadNotificationDenied = true
          completion(false)
        }
      }
    }
  }

  private func postDownloadNotification(_ args: [String: Any], force: Bool) {
    let now = Date()
    let progress = max(0, min(100, args["progress"] as? Int ?? 0))
    // Dart 侧每秒回调一次，这里限制到约 1.5 秒刷新一次，避免通知中心频繁重建。
    if !force && progress < 100 && now.timeIntervalSince(lastDownloadNotificationAt) < 1.5 {
      return
    }
    lastDownloadNotificationAt = now
    let rawTitle = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let detail = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let content = UNMutableNotificationContent()
    content.title = rawTitle.isEmpty ? "正在下载" : rawTitle
    content.subtitle = "云析 · 正在下载"
    content.body = Self.downloadNotificationBody(progress: progress, detail: detail)
    content.sound = nil
    content.threadIdentifier = "yunx.download"
    if #available(iOS 15.0, *) {
      content.interruptionLevel = .passive
    }
    let request = UNNotificationRequest(
      identifier: Self.downloadNotificationIdentifier,
      content: content,
      trigger: nil
    )
    let center = UNUserNotificationCenter.current()
    // iOS 本地通知没有原地更新已送达通知的接口：先移除同 ID 的旧通知再添加，保持通知中心只有一条进度。
    center.removeDeliveredNotifications(withIdentifiers: [Self.downloadNotificationIdentifier])
    center.add(request)
  }

  private static func downloadNotificationBody(progress: Int, detail: String) -> String {
    let clamped = max(0, min(100, progress))
    let filled = Int((Double(clamped) / 100.0 * 10.0).rounded())
    let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: 10 - filled)
    let percent = "\(clamped)%"
    if detail.isEmpty { return "[\(bar)] \(percent)" }
    if detail.contains("%") { return "[\(bar)] \(detail)" }
    return "[\(bar)] \(detail) · \(percent)"
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.identifier == Self.downloadNotificationIdentifier {
      // 前台时只安静写入通知中心，不弹出横幅打断操作。
      if #available(iOS 14.0, *) {
        completionHandler([.list])
      } else {
        completionHandler([])
      }
      return
    }
    completionHandler([.banner, .sound])
  }

  // MARK: - yunx/background_keepalive

  private func handleBackgroundKeepAlive(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "setActive":
      let active: Bool
      if let value = call.arguments as? Bool {
        active = value
      } else if let args = call.arguments as? [String: Any] {
        active = (args["active"] as? Bool) ?? false
      } else {
        active = false
      }
      BackgroundKeepAlive.shared.setActive(active)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - yunx/deep_links

  private func handleDeepLinks(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "ready":
      deepLinksReady = true
      flushPendingDeepLinks()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 处理 `yunx://resolve?url=<分享链接>&pwd=<提取码>`，冷启动/后台唤起都走这里。
  @discardableResult
  func handleIncomingURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "yunx" else { return false }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return false
    }
    let items = components.queryItems ?? []
    let raw =
      items.first(where: { $0.name.lowercased() == "url" })?.value?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !raw.isEmpty else { return false }
    let pwd =
      items.first(where: {
        let name = $0.name.lowercased()
        return name == "pwd" || name == "password" || name == "passcode"
      })?.value ?? ""
    let payload: [String: Any] = ["text": raw, "pwd": pwd, "source": "link"]
    if deepLinksReady {
      deepLinksChannel.invokeMethod("open", arguments: payload)
    } else {
      pendingDeepLinks.append(payload)
    }
    return true
  }

  private func flushPendingDeepLinks() {
    guard deepLinksReady, !pendingDeepLinks.isEmpty else { return }
    let queued = pendingDeepLinks
    pendingDeepLinks.removeAll()
    for payload in queued {
      deepLinksChannel.invokeMethod("open", arguments: payload)
    }
  }

  // MARK: - FlutterSceneLifeCycleDelegate

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    var handled = false
    for context in connectionOptions?.urlContexts ?? [] where handleIncomingURL(context.url) {
      handled = true
    }
    return handled
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    var handled = false
    for context in URLContexts where handleIncomingURL(context.url) {
      handled = true
    }
    return handled
  }

  // MARK: - yunx/gopeed

  private func handleGopeed(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      guard let args = call.arguments as? [String: Any],
        let config = args["config"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "config required", details: nil))
        return
      }
      // Go 内核启动会做本地监听与数据目录初始化，放到后台队列，避免卡住主线程。
      DispatchQueue.global(qos: .userInitiated).async {
        var port = 0
        var error: NSError?
        let ok = yunxGopeedStart(config as NSString, &port, &error)
        let message = error?.localizedDescription ?? "Gopeed 内核启动失败"
        DispatchQueue.main.async {
          if ok && port > 0 {
            result(port)
          } else {
            result(FlutterError(code: "gopeed_start", message: message, details: nil))
          }
        }
      }
    case "stop":
      DispatchQueue.global(qos: .userInitiated).async {
        yunxGopeedStop()
        DispatchQueue.main.async { result(nil) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - yunx/system

  private func handleSystem(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "openUrl":
      guard let args = call.arguments as? [String: Any],
        let raw = args["url"] as? String,
        let url = URL(string: raw)
      else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
      }
    case "systemAccentColor":
      // iOS 没有系统强调色取色接口，返回 0 让 Dart 侧回退到默认种子色。
      result(0)
    case "setAppIconVariant":
      // iOS 不支持切换应用图标，静默成功（设置项本身仍会保存）。
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - yunx/webview_cookie

  private func handleCookie(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getCookie":
      guard let args = call.arguments as? [String: Any],
        let raw = args["url"] as? String,
        let url = URL(string: raw)
      else {
        result("")
        return
      }
      WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
        let now = Date()
        let matched = cookies.filter { cookie in
          if let expires = cookie.expiresDate, expires <= now { return false }
          if cookie.isSecure && url.scheme?.lowercased() != "https" { return false }
          if !Self.domainMatches(cookie.domain, host: url.host) { return false }
          let path = cookie.path.isEmpty ? "/" : cookie.path
          if !url.path.hasPrefix(path) { return false }
          return true
        }
        let header = matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        DispatchQueue.main.async { result(header) }
      }
    case "clearCookies":
      let store = WKWebsiteDataStore.default().httpCookieStore
      store.getAllCookies { cookies in
        for cookie in cookies {
          // Xcode 26 SDK 起 deleteCookie(_:completionHandler:) 更名为 delete(_:completionHandler:)。
          store.delete(cookie) {}
        }
        DispatchQueue.main.async { result(nil) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func domainMatches(_ rawDomain: String, host: String?) -> Bool {
    guard let host = host?.lowercased(), !host.isEmpty else { return false }
    var domain = rawDomain.lowercased()
    if domain.hasPrefix(".") { domain.removeFirst() }
    if domain.isEmpty { return false }
    return host == domain || host.hasSuffix("." + domain)
  }

  // MARK: - yunx/download_storage (saveImage / pickDirectory / openFile)

  private func handleStorage(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "saveImage":
      handleSaveImage(call, result: result)
    case "pickDirectory":
      handlePickDirectory(result: result)
    case "openFile":
      handleExportFile(call, result: result)
    case "shareFile":
      handleShareFile(call, result: result)
    case "currentDownloadFolder":
      if let url = scopedFolderURL {
        result(["uri": url.path, "name": url.lastPathComponent])
      } else {
        result(nil)
      }
    case "clearDownloadDirectory":
      clearScopedFolder()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handleSaveImage(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let typed = args["bytes"] as? FlutterStandardTypedData
    else {
      result(FlutterError(code: "bad_args", message: "图片内容为空", details: nil))
      return
    }
    let rawName = (args["fileName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fileName =
      rawName.isEmpty ? "yunx_\(Int(Date().timeIntervalSince1970)).jpg" : rawName
    let data = typed.data

    PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
      guard status == .authorized || status == .limited else {
        DispatchQueue.main.async {
          result(FlutterError(code: "permission_required", message: "没有相册写入权限", details: nil))
        }
        return
      }
      PHPhotoLibrary.shared().performChanges(
        {
          let request = PHAssetCreationRequest.forAsset()
          let options = PHAssetResourceCreationOptions()
          options.originalFilename = fileName
          request.addResource(with: .photo, data: data, options: options)
        },
        completionHandler: { success, error in
          DispatchQueue.main.async {
            if success {
              result(["fileName": fileName, "uri": "photos://\(fileName)"])
            } else {
              let message = error?.localizedDescription ?? "保存到相册失败"
              result(FlutterError(code: "save_failed", message: message, details: nil))
            }
          }
        }
      )
    }
  }

  private func handlePickDirectory(result: @escaping FlutterResult) {
    guard pickDirectoryResult == nil && exportResult == nil && shareResult == nil else {
      result(FlutterError(code: "busy", message: "文件选择器已打开", details: nil))
      return
    }
    guard let host = topViewController() else {
      result(FlutterError(code: "no_view_controller", message: "未找到可展示选择器的界面", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: [UTType.folder],
      asCopy: false
    )
    picker.delegate = self
    picker.allowsMultipleSelection = false
    picker.presentationController?.delegate = self
    pickDirectoryResult = result
    host.present(picker, animated: true) { [weak self] in
      DispatchQueue.main.async {
        guard let self, let pending = self.pickDirectoryResult else { return }
        if host.presentedViewController == nil {
          self.pickDirectoryResult = nil
          pending(FlutterError(code: "present_failed", message: "目录选择器展示失败", details: nil))
        }
      }
    }
  }

  private func handleExportFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let rawPath = args["path"] as? String,
      !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      result(FlutterError(code: "bad_args", message: "文件路径为空", details: nil))
      return
    }
    let fileURL = URL(fileURLWithPath: rawPath)
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      result(FlutterError(code: "not_found", message: "文件不存在", details: nil))
      return
    }
    guard pickDirectoryResult == nil && exportResult == nil && shareResult == nil else {
      result(FlutterError(code: "busy", message: "文件选择器已打开", details: nil))
      return
    }
    guard let host = topViewController() else {
      result(FlutterError(code: "no_view_controller", message: "未找到可展示选择器的界面", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
    picker.delegate = self
    picker.presentationController?.delegate = self
    exportResult = result
    host.present(picker, animated: true) { [weak self] in
      DispatchQueue.main.async {
        guard let self, let pending = self.exportResult else { return }
        if host.presentedViewController == nil {
          self.exportResult = nil
          pending(FlutterError(code: "present_failed", message: "文件选择器展示失败", details: nil))
        }
      }
    }
  }

  private func handleShareFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let rawPath = args["path"] as? String,
      !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      result(FlutterError(code: "bad_args", message: "文件路径为空", details: nil))
      return
    }
    let fileURL = URL(fileURLWithPath: rawPath)
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      result(FlutterError(code: "not_found", message: "文件不存在", details: nil))
      return
    }
    guard pickDirectoryResult == nil && exportResult == nil && shareResult == nil else {
      result(FlutterError(code: "busy", message: "文件选择器已打开", details: nil))
      return
    }
    guard let host = topViewController() else {
      result(FlutterError(code: "no_view_controller", message: "未找到可展示分享面板的界面", details: nil))
      return
    }
    let sheet = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = host.view
      popover.sourceRect = CGRect(
        x: host.view.bounds.midX,
        y: host.view.bounds.midY,
        width: 0,
        height: 0
      )
      popover.permittedArrowDirections = []
    }
    shareResult = result
    sheet.presentationController?.delegate = self
    sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in
      DispatchQueue.main.async {
        guard let self, let pending = self.shareResult else { return }
        self.shareResult = nil
        pending(nil)
      }
    }
    host.present(sheet, animated: true) { [weak self] in
      DispatchQueue.main.async {
        guard let self, let pending = self.shareResult else { return }
        if host.presentedViewController == nil {
          self.shareResult = nil
          pending(FlutterError(code: "present_failed", message: "分享面板展示失败", details: nil))
        }
      }
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if let pending = self.shareResult {
        self.shareResult = nil
        pending(nil)
      }
      if let pending = self.exportResult {
        self.exportResult = nil
        pending("cancelled")
      }
      if let pending = self.pickDirectoryResult {
        self.pickDirectoryResult = nil
        pending(nil)
      }
    }
  }

  private func topViewController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    var top =
      windows.first(where: { $0.isKeyWindow })?.rootViewController
      ?? windows.first?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  /// 记录用户选择的下载目录：开启 security-scoped 访问并持久化书签，下次启动自动恢复。
  private func configureScopedFolder(_ url: URL) {
    if let previous = scopedFolderURL, scopedFolderActive {
      previous.stopAccessingSecurityScopedResource()
    }
    scopedFolderURL = url
    scopedFolderActive = url.startAccessingSecurityScopedResource()
    do {
      let bookmark = try url.bookmarkData(
        options: [.minimalBookmark],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      UserDefaults.standard.set(bookmark, forKey: Self.downloadFolderBookmarkKey)
    } catch {
      UserDefaults.standard.removeObject(forKey: Self.downloadFolderBookmarkKey)
    }
  }

  private func restoreScopedFolderAccess() {
    guard let bookmark = UserDefaults.standard.data(forKey: Self.downloadFolderBookmarkKey) else {
      return
    }
    var stale = false
    do {
      let url = try URL(
        resolvingBookmarkData: bookmark,
        options: [.withoutUI],
        relativeTo: nil,
        bookmarkDataIsStale: &stale
      )
      scopedFolderURL = url
      scopedFolderActive = url.startAccessingSecurityScopedResource()
      if stale,
        let fresh = try? url.bookmarkData(
          options: [.minimalBookmark],
          includingResourceValuesForKeys: nil,
          relativeTo: nil
        )
      {
        UserDefaults.standard.set(fresh, forKey: Self.downloadFolderBookmarkKey)
      }
    } catch {
      UserDefaults.standard.removeObject(forKey: Self.downloadFolderBookmarkKey)
    }
  }

  /// 恢复默认下载目录：停掉 security-scoped 访问并删除持久化书签，避免下次启动又恢复旧目录。
  private func clearScopedFolder() {
    if let url = scopedFolderURL, scopedFolderActive {
      url.stopAccessingSecurityScopedResource()
    }
    scopedFolderURL = nil
    scopedFolderActive = false
    UserDefaults.standard.removeObject(forKey: Self.downloadFolderBookmarkKey)
  }

  // MARK: - UIDocumentPickerDelegate

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    if let result = pickDirectoryResult {
      pickDirectoryResult = nil
      guard let url = urls.first else {
        result(nil)
        return
      }
      configureScopedFolder(url)
      result(["uri": url.path, "name": url.lastPathComponent])
      return
    }
    if let result = exportResult {
      exportResult = nil
      result("saved")
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if let result = pickDirectoryResult {
      pickDirectoryResult = nil
      result(nil)
    }
    if let result = exportResult {
      exportResult = nil
      result("cancelled")
    }
  }
}

/// 下载期间进入后台/锁屏时保持进程存活：
/// - Info.plist 开启 `UIBackgroundModes = audio`；
/// - 退到后台且存在活动下载任务时，以 `.playback` 音频会话循环播放极低幅度静音 PCM；
/// - 同时申请一次 `beginBackgroundTask` 兜底，切回前台或下载任务结束后停止音频并释放。
final class BackgroundKeepAlive {
  static let shared = BackgroundKeepAlive()

  private var active = false
  private var player: AVAudioPlayer?
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

  private init() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleDidEnterBackground),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleWillEnterForeground),
      name: UIApplication.willEnterForegroundNotification,
      object: nil
    )
  }

  func setActive(_ on: Bool) {
    DispatchQueue.main.async {
      self.active = on
      if on {
        self.startAudio()
      } else {
        self.stopAudio()
      }
    }
  }

  @objc private func handleDidEnterBackground() {
    DispatchQueue.main.async {
      guard self.active else { return }
      self.startAudio()
    }
  }

  @objc private func handleWillEnterForeground() {
    DispatchQueue.main.async {
      guard !self.active else { return }
      self.stopAudio()
    }
  }

  private func startAudio() {
    guard active else { return }
    if player == nil {
      guard let audio = try? AVAudioPlayer(data: Self.silentPcmWav()) else { return }
      audio.numberOfLoops = -1
      audio.volume = 1
      audio.prepareToPlay()
      player = audio
    }
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try? session.setActive(true)
    if player?.isPlaying != true {
      player?.play()
    }
    if UIApplication.shared.applicationState == .background && backgroundTask == .invalid {
      backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "YunxDownload") {
        [weak self] in
        self?.endBackgroundTask()
      }
    }
  }

  private func stopAudio() {
    player?.stop()
    endBackgroundTask()
    try? AVAudioSession.sharedInstance().setActive(
      false,
      options: [.notifyOthersOnDeactivation]
    )
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    let task = backgroundTask
    backgroundTask = .invalid
    UIApplication.shared.endBackgroundTask(task)
  }

  @objc private func handleInterruption(_ notification: Notification) {
    guard
      let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: raw),
      type == .ended, active
    else { return }
    DispatchQueue.main.async { [weak self] in
      self?.startAudio()
    }
  }

  /// 生成 1 秒 8kHz 单声道 16-bit PCM 的静音 WAV（幅度 ±1，避免全零流被系统按静音优化）。
  private static func silentPcmWav() -> Data {
    let sampleRate: UInt32 = 8000
    let samples = Int(sampleRate)
    let dataSize = samples * 2
    var bytes: [UInt8] = []
    func appendLE32(_ value: UInt32) {
      bytes.append(UInt8(value & 0xFF))
      bytes.append(UInt8((value >> 8) & 0xFF))
      bytes.append(UInt8((value >> 16) & 0xFF))
      bytes.append(UInt8((value >> 24) & 0xFF))
    }
    func appendLE16(_ value: UInt16) {
      bytes.append(UInt8(value & 0xFF))
      bytes.append(UInt8((value >> 8) & 0xFF))
    }
    bytes.append(contentsOf: Array("RIFF".utf8))
    appendLE32(UInt32(36 + dataSize))
    bytes.append(contentsOf: Array("WAVEfmt ".utf8))
    appendLE32(16)
    appendLE16(1)
    appendLE16(1)
    appendLE32(sampleRate)
    appendLE32(sampleRate * 2)
    appendLE16(2)
    appendLE16(16)
    bytes.append(contentsOf: Array("data".utf8))
    appendLE32(UInt32(dataSize))
    for index in 0..<samples {
      let sample: Int16 = index % 2 == 0 ? 1 : -1
      appendLE16(UInt16(bitPattern: sample))
    }
    return Data(bytes)
  }
}

// Gopeed 内核（gomobile bind 产出的静态框架 Gopeed.xcframework）导出的 C 符号：
//   BOOL LibgopeedStart(NSString *config, long *port, NSError **error);
//   void LibgopeedStop(void);
// 这里按 C ABI 直接声明（@_silgen_name），无需桥接头或 Swift 模块导入。
@_silgen_name("LibgopeedStart")
private func yunxGopeedStart(
  _ config: NSString?,
  _ port: UnsafeMutablePointer<Int>?,
  _ error: UnsafeMutablePointer<NSError?>?
) -> Bool

@_silgen_name("LibgopeedStop")
private func yunxGopeedStop()
