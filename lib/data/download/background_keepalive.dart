/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:io';

import 'package:flutter/services.dart';

/// 下载保活通道：iOS 在存在活动下载任务时开启后台静音音频，
/// 让应用进入后台或锁屏后仍保持进程运行，Gopeed 内核继续下载。
class BackgroundKeepAlive {
  const BackgroundKeepAlive();

  static const _channel = MethodChannel('yunx/background_keepalive');

  Future<void> setActive(bool active) async {
    if (!Platform.isIOS) return;
    try {
      await _channel.invokeMethod<void>('setActive', active);
    } catch (_) {
      // 旧版原生壳没有该通道时静默降级，不影响前台下载。
    }
  }
}
