import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yunx/data/db/app_database.dart';
import 'package:yunx/data/settings/app_settings.dart';
import 'package:yunx/features/settings/download_threads_page.dart';

void main() {
  testWidgets('下载线程页只展示线程设置，并可设置到 512', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final settings = AppSettings(db);
    await settings.load();

    await tester.pumpWidget(
      AppSettingsScope(
        settings: settings,
        child: const MaterialApp(home: DownloadThreadsPage()),
      ),
    );
    await tester.pumpAndSettle();

    final cards = tester.widgetList<Card>(find.byType(Card));
    expect(cards, isNotEmpty);
    expect(cards.every((card) => card.elevation == 0), isTrue);
    expect(find.text('Gopeed'), findsNothing);
    expect(find.text('Download'), findsNothing);
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('夸克网盘'), findsOneWidget);

    await tester.tap(find.text('通用'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('512 线程'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('512 线程'));
    await tester.pumpAndSettle();

    expect(settings.downloadThreads, 512);
    expect(find.text('已设置为 512 线程'), findsOneWidget);
  });

  test('各平台默认使用推荐线程，旧版线程设置只迁移一次', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: AppSettings.downloadThreadsKey,
            value: '32',
          ),
        );
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: '${AppSettings.downloadThreadsPrefix}quark',
            value: '8',
          ),
        );

    final settings = AppSettings(db);
    await settings.load();
    expect(settings.downloadThreads, 16);
    expect(settings.downloadThreadsFor('quark'), 16);
    expect(settings.downloadThreadsFor('uc'), 16);
    expect(settings.downloadThreadsFor('xunlei'), 8);
    expect(settings.downloadThreadsFor('baidu'), 16);
    expect(settings.downloadThreadsFor('pan115'), 8);
    expect(settings.downloadThreadsFor('lanzou'), 4);
    expect(settings.downloadThreadsFor('video:douyin'), 16);

    await settings.setDownloadThreads('quark', 32);
    await settings.setDownloadThreads(null, 64);
    final reloaded = AppSettings(db);
    await reloaded.load();
    expect(reloaded.downloadThreads, 64);
    expect(reloaded.downloadThreadsFor('quark'), 32);

    await reloaded.restoreRecommendedDownloadThreads();
    expect(reloaded.downloadThreads, 16);
    expect(reloaded.downloadThreadsFor('quark'), 16);
    final again = AppSettings(db);
    await again.load();
    expect(again.downloadThreads, 16);
    expect(again.downloadThreadsFor('quark'), 16);
  });

  testWidgets('下载线程页展示推荐说明、标记推荐档位并可恢复推荐', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final settings = AppSettings(db);
    await settings.load();
    await settings.setDownloadThreads('quark', 32);

    await tester.pumpWidget(
      AppSettingsScope(
        settings: settings,
        child: const MaterialApp(home: DownloadThreadsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('推荐 16 线程：单连接限速明显'), findsOneWidget);
    expect(find.textContaining('推荐 8 线程：过高可能被 CDN 拒绝 Range'), findsOneWidget);

    await tester.tap(find.text('夸克网盘'));
    await tester.pumpAndSettle();
    expect(find.text('推荐'), findsOneWidget);
    await tester.tap(find.text('16 线程').last);
    await tester.pumpAndSettle();
    expect(settings.downloadThreadsFor('quark'), 16);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await settings.setDownloadThreads('quark', 32);
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('恢复推荐线程'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('恢复推荐线程'));
    await tester.pumpAndSettle();
    expect(settings.downloadThreadsFor('quark'), 16);
    expect(find.text('已恢复推荐线程'), findsOneWidget);
  });
}
