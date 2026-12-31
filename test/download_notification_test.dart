/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yunx/data/download/download_foreground.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('yunx/download_service');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('下载通知通道传递开始、进度与停止事件', () async {
    const foreground = DownloadForeground();

    await foreground.start();
    await foreground.update(
      title: 'BM-Z世代-V1.2.apk',
      progress: 61,
      text: '351 KB/s · 61%',
    );
    await foreground.stop();

    expect(calls.map((call) => call.method).toList(), [
      'start',
      'update',
      'stop',
    ]);
    expect(calls[1].arguments, {
      'title': 'BM-Z世代-V1.2.apk',
      'progress': 61,
      'text': '351 KB/s · 61%',
    });
  });

  test('原生通知通道缺失时下载流程继续', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    const foreground = DownloadForeground();

    await expectLater(foreground.start(), completes);
    await expectLater(
      foreground.update(title: 'a.apk', progress: 10, text: '10%'),
      completes,
    );
    await expectLater(foreground.stop(), completes);
  });
}
