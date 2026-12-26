import 'package:easylink/history.dart';
import 'package:easylink/history_view.dart';
import 'package:easylink/inbox.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'history_finders.dart';

Future<void> showBatch(
  WidgetTester tester,
  Size size, {
  int count = 2,
  List<HistoryFile>? sent,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final entry = HistoryEntry(
    incoming: sent == null,
    peer: '百武彗星',
    time: DateTime(2026, 12, 26, 15, 8),
    total: count,
    result: sent == null ? HistoryResult.completed : HistoryResult.partial,
    files:
        sent ??
        [
          for (var i = 1; i <= count; i++)
            HistoryFile(
              name: 'file-$i.pdf',
              path: p.absolute('downloads', 'file-$i.pdf'),
              size: i * 1000,
            ),
        ],
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: sent == null ? null : ThemeData.dark(),
      home: BatchView(entry),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openMenu(WidgetTester tester, int index) async {
  await tester.tap(fileActionTooltips().at(index));
  // Desktop history rows also recognize double clicks.
  await tester.pump(kDoubleTapTimeout);
  await tester.pumpAndSettle();
  expect(find.text('查看详情'), findsOneWidget);
  expect(find.text('删除记录'), findsNothing);
  expect(find.text('查看文件列表'), findsNothing);
}

void main() {
  testWidgets(
    'desktop keeps the list compact and scopes actions to the chosen file',
    (tester) async {
      await showBatch(tester, const Size(1280, 840), count: 16);
      expect(find.textContaining('16 个文件'), findsOneWidget);
      expect(find.textContaining('136.0 KB'), findsOneWidget);
      expect(find.text('file-8.pdf').hitTestable(), findsOneWidget);
      expect(find.text('复制路径'), findsNothing);
      await openMenu(tester, 1);
      expect(find.text('打开文件'), findsOneWidget);
      expect(find.text('打开所在文件夹'), findsOneWidget);
      expect(find.text('复制路径'), findsOneWidget);
      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      for (final label in [
        '文件详情',
        'file-2.pdf',
        '2.0 KB',
        p.absolute('downloads'),
      ]) {
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'phone menus offer only actions supported on the device',
    (tester) async {
      await showBatch(tester, const Size(360, 800));
      await openMenu(tester, 0);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('另存为'), findsOneWidget);
      expect(find.text('复制路径'), findsNothing);
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      expect(find.text('复制文件名'), ios ? findsOneWidget : findsNothing);
      expect(find.text('查看位置'), ios ? findsOneWidget : findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'narrow dark sent batch labels only the motion file without reopening sources',
    (tester) async {
      await showBatch(
        tester,
        const Size(320, 700),
        count: 3,
        sent: [
          HistoryFile(name: '${'长文件名' * 12}.jpg', sentMotion: true, size: 501),
          const HistoryFile(name: 'plain.jpg', size: 800),
        ],
      );
      expect(find.textContaining('已完成 2/3 个'), findsOneWidget);
      expect(find.text('实况'), findsOneWidget);
      expect(find.text('含实况'), findsNothing);
      expect(find.byType(ReceivedFileActions), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('plain.jpg'));
      await tester.pumpAndSettle();
      expect(find.text('文件详情'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('实况'),
        ),
        findsNothing,
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await openMenu(tester, 0);
      expect(find.text('预览实况原片'), findsNothing);
      expect(find.text('重新选择实况原片'), findsOneWidget);
      expect(find.text('分享'), findsNothing);
      expect(find.text('打开文件'), findsNothing);
      await tester.tap(find.text('重新选择实况原片'));
      await tester.pumpAndSettle();
      expect(find.text('选择原片'), findsOneWidget);
      expect(find.text('文件详情'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('实况'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
