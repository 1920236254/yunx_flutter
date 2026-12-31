/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:yunx/data/db/app_database.dart';
import 'package:yunx/data/download/download_models.dart';
import 'package:yunx/data/download/download_repository.dart';
import 'package:yunx/data/download/download_storage.dart';
import 'package:yunx/features/download/download_controller.dart';
import 'package:yunx/features/download/download_page.dart';
import 'package:yunx/features/preview/preview_page.dart';
import 'package:yunx/features/settings/settings_page.dart';

Future<({AppDatabase db, DownloadRepository repository, DownloadController controller})>
_createController({DownloadStorage storage = const DownloadStorage()}) async {
  final db = AppDatabase.memory();
  final repository = DownloadRepository(db);
  final controller = DownloadController(
    repository: repository,
    storage: storage,
  );
  await controller.start();
  addTearDown(() {
    controller.dispose();
    db.close();
  });
  return (db: db, repository: repository, controller: controller);
}

Widget _downloadApp(DownloadController controller) => DownloadScope(
  controller: controller,
  child: const MaterialApp(home: Scaffold(body: DownloadPage())),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('iOS 保存到本地显示 loading 与成功/取消提示', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    const channel = MethodChannel('yunx/download_storage');
    Completer<String?> pending = Completer<String?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'openFile') {
            return pending.future;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final env = await _createController(
      storage: const DownloadStorage(iosOverride: true),
    );
    final id = await env.repository.insert(
      const DownloadRequest(
        url: 'https://e.test/电影.mp4',
        fileName: '电影.mp4',
        platform: 'quark',
      ),
      workDir: '/tmp/yunx-save-test',
    );
    await env.repository.complete(
      id,
      saveUri: '/tmp/云析/电影.mp4',
      downloaded: 2048,
      total: 2048,
      avgSpeed: 1024,
    );
    await env.controller.reload();

    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_downloadApp(env.controller));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('保存到本地'), findsOneWidget);
    await tester.tap(find.text('保存到本地'));
    await tester.pump();
    expect(find.text('保存中…'), findsOneWidget);

    pending.complete('saved');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('已保存到所选文件夹'), findsOneWidget);

    ScaffoldMessenger.of(
      tester.element(find.byType(DownloadPage)),
    ).clearSnackBars();
    await tester.pump(const Duration(milliseconds: 300));
    pending = Completer<String?>();
    await tester.tap(find.text('保存到本地'));
    await tester.pump();
    pending.complete('cancelled');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('已取消保存'), findsOneWidget);
  });

  testWidgets('已完成任务长按面板显示详情与在线预览', (tester) async {
    final env = await _createController();
    final id = await env.repository.insert(
      const DownloadRequest(
        url: 'https://pan.quark.cn/s/abc123',
        fileName: '演示电影.mp4',
        platform: 'quark',
      ),
      workDir: '/tmp/yunx-detail-test',
    );
    await env.repository.complete(
      id,
      saveUri: '/tmp/云析/演示电影.mp4',
      downloaded: 2048,
      total: 2048,
      avgSpeed: 1024,
    );
    await env.controller.reload();

    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_downloadApp(env.controller));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.longPress(find.text('演示电影.mp4'));
    await tester.pumpAndSettle();
    expect(find.text('详情'), findsOneWidget);
    expect(find.text('在线预览'), findsOneWidget);
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('发送到电脑'), findsOneWidget);
    expect(find.text('删除'), findsWidgets);

    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(find.text('任务详情'), findsOneWidget);
    expect(find.text('保存路径'), findsOneWidget);
    expect(find.text('/tmp/云析/演示电影.mp4'), findsOneWidget);
    expect(find.text('下载耗时'), findsOneWidget);
    expect(find.text('平均速度'), findsOneWidget);
    expect(find.text('来源平台'), findsOneWidget);
    expect(find.text('夸克网盘'), findsOneWidget);
    expect(find.text('原始链接'), findsOneWidget);
    expect(find.text('https://pan.quark.cn/s/abc123'), findsOneWidget);
  });

  testWidgets('本地文本文件可在线预览', (tester) async {
    late Directory temp;
    late File file;
    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('yunx-preview-test-');
      file = File('${temp.path}/说明.txt');
      await file.writeAsString('本地预览内容：云析');
    });
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    final env = await _createController();
    final id = await env.repository.insert(
      const DownloadRequest(
        url: 'https://e.test/说明.txt',
        fileName: '说明.txt',
      ),
      workDir: temp.path,
    );
    await env.repository.complete(
      id,
      saveUri: file.path,
      downloaded: 15,
      total: 15,
      avgSpeed: 10,
    );
    await env.controller.reload();

    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_downloadApp(env.controller));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.longPress(find.text('说明.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在线预览'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(PreviewPage), findsOneWidget);
    expect(find.text('本地预览内容：云析'), findsOneWidget);
  });

  testWidgets('发送到电脑弹窗展示二维码', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SendToComputerDialog(
            url: 'http://192.168.1.8:8080/video.mp4',
            fileName: 'video.mp4',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('也可用电脑扫码打开'), findsOneWidget);
    expect(find.text('http://192.168.1.8:8080/video.mp4'), findsOneWidget);
  });

  testWidgets('iOS 设置页隐藏语言/检查更新/网络与更新占位入口', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    tester.view.physicalSize = const Size(400, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SettingsPage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('语言'), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('网络与更新'), findsNothing);
    expect(find.text('链接唤起'), findsNothing);
    expect(find.text('下载线程'), findsOneWidget);
  });
}
