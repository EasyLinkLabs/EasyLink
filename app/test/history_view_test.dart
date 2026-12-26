import 'dart:io';

import 'package:easylink/history.dart';
import 'package:easylink/history_view.dart';
import 'package:easylink/inbox.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'history_finders.dart';

HistoryEntry entry({
  bool incoming = true,
  String peer = '手机',
  List<HistoryFile> files = const [HistoryFile(name: '报告.pdf', size: 42)],
  HistoryResult result = HistoryResult.completed,
  int? total,
}) => HistoryEntry(
  incoming: incoming,
  peer: peer,
  time: DateTime(2025, 3, 6, 14, 32),
  total: total ?? files.length,
  result: result,
  files: files,
);

Widget page(TransferHistory history, {bool dark = false, double scale = 1}) =>
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: HistoryView(history: history, embedded: true),
        ),
      ),
    );

Future<void> tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'every overflow stays on history and opens the same details dialog',
    (tester) async {
      tester.view.physicalSize = const Size(360, 810);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final history = TransferHistory.memory([
        entry(incoming: false),
        entry(
          files: const [
            HistoryFile(name: 'a.jpg', path: '/downloads/a.jpg', size: 800),
          ],
        ),
        entry(files: const [], total: 1, result: HistoryResult.failed),
        entry(
          files: const [
            HistoryFile(name: '1'),
            HistoryFile(name: '2'),
          ],
        ),
      ]);
      addTearDown(history.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: HistoryView(history: history, unified: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('文件操作')), findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        await tester.tap(fileActionTooltips().at(i));
        await tester.pumpAndSettle();
        expect(find.byType(BatchView), findsNothing);
        expect(find.text('删除记录'), findsOneWidget);
        if (i == 1) expect(find.text('分享'), findsOneWidget);
        await tap(tester, '查看详情');
        expect(find.text('传输详情'), findsOneWidget);
        await tap(tester, '完成');
      }
      await tap(tester, '2 个文件');
      expect(find.byType(BatchView), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  testWidgets('bulk deletion leaves other records and files intact', (
    tester,
  ) async {
    final history = TransferHistory.memory([
      entry(),
      entry(incoming: false, peer: '电脑'),
    ]);
    addTearDown(history.dispose);
    await tester.pumpWidget(
      MaterialApp(home: HistoryView(history: history, unified: true)),
    );
    await tester.tap(find.byTooltip('历史选项'));
    await tester.pumpAndSettle();
    await tap(tester, '批量选择');
    await tap(tester, '电脑');
    await tester.tap(find.byTooltip('删除记录'));
    await tester.pumpAndSettle();
    await tap(tester, '删除');
    expect(history.sent, isEmpty);
    expect(history.received, hasLength(1));
  });

  testWidgets(
    'history exposes the outcome separately from selectable filenames',
    (tester) async {
      final history = TransferHistory.memory([
        entry(
          peer: '书房电脑',
          files: const [
            HistoryFile(name: '照片.jpg', size: 100, path: '/downloads/照片.jpg'),
          ],
        ),
        entry(
          peer: '客厅电脑',
          incoming: false,
          result: HistoryResult.failed,
          total: 1,
          files: const [],
        ),
      ]);
      addTearDown(history.dispose);
      await tester.pumpWidget(page(history));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('已接收 · 来自 书房电脑'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('transfer-incoming-completed'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('未完成 · 发往 客厅电脑'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('transfer-outgoing-failed'),
        findsOneWidget,
      );
      expect(find.text('照片.jpg'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'empty journal updates live, direction filters and partial batches',
    (tester) async {
      final history = TransferHistory.memory();
      addTearDown(history.dispose);
      await tester.pumpWidget(page(history));
      expect(find.text('还没有传输记录'), findsOneWidget);
      await history.add(entry(incoming: false, peer: '桌面'));
      await history.add(entry(result: HistoryResult.partial, total: 3));
      await tester.pumpAndSettle();
      expect(find.text('来自 手机'), findsOneWidget);
      expect(find.text('发往 桌面'), findsOneWidget);
      expect(find.text('部分完成'), findsOneWidget);
      expect(find.textContaining('已完成 1/3 个'), findsOneWidget);
      expect(find.text('2025年3月6日'), findsOneWidget);
      await tap(tester, '发送');
      expect(find.text('来自 手机'), findsNothing);
      expect(find.text('发往 桌面'), findsOneWidget);
      expect(find.byType(ReceivedFileActions), findsNothing);
      await tap(tester, '接收');
      expect(find.text('发往 桌面'), findsNothing);
      expect(find.text('来自 手机'), findsOneWidget);
    },
  );

  testWidgets('cancel is harmless and clearing only removes scoped metadata', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('easy-records-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final saved = File(p.join(folder.path, '报告 (1).pdf'))
      ..writeAsStringSync('original');
    final history = TransferHistory.memory([
      entry(
        files: [HistoryFile(name: '报告 (1).pdf', path: saved.path)],
      ),
      entry(incoming: false, peer: '平板'),
    ]);
    addTearDown(history.dispose);
    await tester.pumpWidget(page(history));
    await tap(tester, '接收');
    await tap(tester, '清空记录');
    expect(find.text('清空接收记录？'), findsOneWidget);
    expect(find.textContaining('不会删除原文件'), findsOneWidget);
    await tap(tester, '取消');
    expect(history.entries, hasLength(2));
    await tap(tester, '清空记录');
    await tap(tester, '确认清空');
    expect(history.received, isEmpty);
    expect(history.sent, hasLength(1));
    await tap(tester, '全部');
    await tap(tester, '清空记录');
    expect(find.text('清空全部传输记录？'), findsOneWidget);
    await tap(tester, '确认清空');
    expect(history.entries, isEmpty);
    expect(saved.readAsStringSync(), 'original');
  });

  testWidgets('a batch uses final paths and names, not the sender basename', (
    tester,
  ) async {
    final directory = Directory.systemTemp.path;
    final first = p.join(directory, '报告.pdf');
    final second = p.join(directory, '报告 (1).pdf');
    final history = TransferHistory.memory([
      entry(
        files: [
          HistoryFile(name: '报告.pdf', path: first),
          HistoryFile(name: '报告 (1).pdf', path: second),
        ],
      ),
    ]);
    addTearDown(history.dispose);
    await tester.pumpWidget(page(history));
    await tap(tester, '查看 2 个文件');
    expect(find.text('报告.pdf'), findsOneWidget);
    expect(find.text('报告 (1).pdf'), findsOneWidget);
    final actions = tester.widgetList<ReceivedFileActions>(
      find.byType(ReceivedFileActions),
    );
    expect(actions.map((a) => a.path), [first, second]);
    expect(actions.map((a) => a.expectedName), ['报告.pdf', '报告 (1).pdf']);
  });

  testWidgets(
    'dark mode, long text, large font and narrow layout remain usable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      addTearDown(tester.view.reset);
      final history = TransferHistory.memory([
        entry(
          peer: '设备' * 65,
          files: const [],
          total: 3,
          result: HistoryResult.rejected,
        ),
      ]);
      addTearDown(history.dispose);
      await tester.pumpWidget(page(history, dark: true, scale: 2));
      expect(find.text('已拒绝'), findsOneWidget);
      expect(find.byType(ReceivedFileActions), findsNothing);
      await tap(tester, '清空记录');
      expect(find.textContaining('不会删除原文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
