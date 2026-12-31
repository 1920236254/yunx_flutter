/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'package:flutter/services.dart';

/// 下载前台通知服务。
///
/// Android 走 `DownloadForegroundService` 前台服务进度通知；
/// iOS 走 `UNUserNotificationCenter` 本地通知（首次下载时请求通知权限），
/// 在通知中心/锁屏展示文件名、进度条与速度。缺失通道时静默降级为前台下载。
class DownloadForeground {
  const DownloadForeground();

  static const _channel = MethodChannel('yunx/download_service');

  Future<void> start() async {
    try {
      await _channel.invokeMethod<void>('start');
    } catch (_) {}
  }

  Future<void> update({
    required String title,
    required int progress,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod<void>('update', {
        'title': title,
        'progress': progress,
        'text': text,
      });
    } catch (_) {}
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
