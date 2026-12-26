import 'dart:io';

import 'package:easylink/inbox.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const documents = MethodChannel('plugins.flutter.io/path_provider');
const files = MethodChannel('io.easylinklabs.easylink/files');
const finder = MethodChannel('io.easylinklabs.easylink/finder');
const urls = MethodChannel('plugins.flutter.io/url_launcher');

// Allow real temporary-directory IO to complete while advancing fake frames.
Future<void> waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 120; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (done()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('The expected file operation did not finish');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late Directory folder;
  late File received;
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    root = Directory.systemTemp.createTempSync('easy-actions-');
    folder = Directory(p.join(root.path, 'EasyLink'))..createSync();
    received = File(p.join(folder.path, '报告 (1).pdf'))
      ..writeAsStringSync('new');
    messenger.setMockMethodCallHandler(documents, (call) async {
      expect(call.method, 'getApplicationDocumentsDirectory');
      return root.path;
    });
    for (final channel in [files, urls, finder]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
    }
  });

  tearDown(() {
    for (final channel in [files, urls, documents, finder]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    root.deleteSync(recursive: true);
  });

  test(
    'local path guard rejects shares, device paths, ambiguous components and temp files',
    () {
      for (final path in [
        r'\\server\drop\test.pdf',
        r'\\?\C:\files\a.txt',
        r'C:\files\a.txt:stream',
        r'C:\files\..\a.txt',
        r'C:\folder.\file.txt',
        r'C:\files\.easylink-part-01',
        'file:///C:/files/a.txt',
      ]) {
        expect(localFilePath(path, windows: true), isFalse, reason: path);
      }
      expect(localFilePath(r'C:\files\目录 (1).txt', windows: true), isTrue);
      for (final path in [
        'ftp://site/path',
        '//network/file',
        '/foo/../x',
        '/a/.easylink-part-x',
      ]) {
        expect(localFilePath(path, windows: false), isFalse, reason: path);
      }
    },
  );

  test('name, size, current inbox and regular file must still match', () async {
    expect(
      await matchesReceivedFile(
        received.path,
        expectedName: '报告 (1).pdf',
        expectedSize: 3,
        inbox: folder,
      ),
      isTrue,
    );
    expect(
      await matchesReceivedFile(received.path, expectedName: '报告.pdf'),
      isFalse,
    );
    expect(await matchesReceivedFile(received.path, expectedSize: 10), isFalse);
    expect(await matchesReceivedFile(received.path, inbox: root), isFalse);
    expect(await matchesReceivedFile(folder.path), isFalse);
    if (!Platform.isWindows) {
      final link = await Link(
        p.join(folder.path, 'link'),
      ).create(received.path);
      expect(await matchesReceivedFile(link.path, inbox: folder), isFalse);
      final alias = await Link(p.join(root.path, 'alias')).create(folder.path);
      expect(
        savedFiles(Directory(alias.path)),
        throwsA(isA<FileSystemException>()),
      );
    }
    received.deleteSync();
    expect(await matchesReceivedFile(received.path, inbox: folder), isFalse);
  });

  testWidgets(
    'Android inbox shows newest first, opens and exports final basename only',
    (tester) async {
      final old = File(p.join(folder.path, '报告.pdf'))..createSync();
      old.setLastModifiedSync(DateTime(2000));
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: InboxView(embedded: true))),
      );
      await waitFor(
        tester,
        () => find.text('报告 (1).pdf').evaluate().isNotEmpty,
      );
      expect(find.text('已收文件'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('报告 (1).pdf')).dy,
        lessThan(tester.getTopLeft(find.text('报告.pdf')).dy),
      );
      expect(tester.getSemantics(find.text('另存为').first).label, '另存为');
      await tester.tap(find.text('另存为').first);
      await waitFor(tester, () => calls.isNotEmpty);
      await tester.pumpAndSettle();
      expect(calls.single.method, 'export');
      expect(calls.single.arguments, '报告 (1).pdf');
      expect(find.text('文件已另存到所选位置。'), findsOneWidget);
      await tester.tap(find.text('打开').first);
      await waitFor(tester, () => calls.length == 2);
      expect(calls.last.method, 'open');
      expect(calls.last.arguments, '报告 (1).pdf');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'active inbox refreshes after a transfer, cancellation has no success message',
    (tester) async {
      Widget page(String? path) => MaterialApp(
        home: Scaffold(body: InboxView(embedded: true, latestPath: path)),
      );
      await tester.pumpWidget(page(null));
      await waitFor(
        tester,
        () => find.text('报告 (1).pdf').evaluate().isNotEmpty,
      );
      final next = File(p.join(folder.path, '报告 (2).pdf'))..createSync();
      final stamp = DateTime(2025);
      next.setLastModifiedSync(stamp);
      received.setLastModifiedSync(stamp);
      await tester.pumpWidget(page(next.path));
      await waitFor(
        tester,
        () => find.text('报告 (2).pdf').evaluate().isNotEmpty,
      );
      expect(
        tester.getTopLeft(find.text('报告 (2).pdf')).dy,
        lessThan(tester.getTopLeft(find.text('报告 (1).pdf')).dy),
      );
      messenger.setMockMethodCallHandler(files, (call) async {
        calls.add(call);
        return false;
      });
      await tester.tap(find.text('另存为').first);
      await waitFor(tester, () => calls.isNotEmpty);
      await tester.pumpAndSettle();
      expect(calls.single.arguments, '报告 (2).pdf');
      expect(find.textContaining('文件已另存'), findsNothing);
      expect(find.text('正在处理…'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'a missing viewer offers export as the next step',
    (tester) async {
      messenger.setMockMethodCallHandler(files, (call) async {
        throw PlatformException(code: 'open');
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReceivedFileActions(path: received.path)),
        ),
      );
      expect(find.text('报告 (1).pdf'), findsOneWidget);
      await tester.tap(find.text('打开'));
      await waitFor(
        tester,
        () => find.textContaining('没有可打开此文件的应用').evaluate().isNotEmpty,
      );
      expect(find.text('另存为'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android does not accidentally open an identically named file from another folder',
    (tester) async {
      final outside = File(p.join(root.path, '报告 (1).pdf'))..createSync();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReceivedFileActions(path: outside.path)),
        ),
      );
      await tester.tap(find.text('打开'));
      await waitFor(
        tester,
        () => find.textContaining('找不到已收文件').evaluate().isNotEmpty,
      );
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Result actions omit duplicate labels and open an image on Windows',
    (tester) async {
      final photo = File(p.join(folder.path, 'image.png'))..createSync();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceivedFileActions(
              path: photo.path,
              expectedName: 'image.png',
              expectedSize: 0,
              centered: true,
            ),
          ),
        ),
      );
      expect(find.text('image.png'), findsNothing);
      await tester.tap(find.text('打开'));
      await waitFor(tester, () => calls.isNotEmpty);
      expect(calls.single.arguments['url'], Uri.file(photo.path).toString());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'desktop never passes an executable to the external handler',
    (tester) async {
      final exe = File(p.join(folder.path, 'untrusted.exe'))..createSync();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceivedFileActions(path: exe.path, centered: true),
          ),
        ),
      );
      expect(find.text('打开'), findsNothing);
      await tester.tap(find.text('打开所在文件夹'));
      await waitFor(tester, () => calls.isNotEmpty);
      expect(calls.single.method, 'launch');
      expect(
        calls.single.arguments['url'],
        Uri.directory(folder.path).toString(),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'iPhone explains the actual Files location and never opens a third-party scheme',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReceivedFileActions(path: received.path)),
        ),
      );
      await tester.tap(find.text('查看位置'));
      await waitFor(tester, () => find.text('在「文件」中查找').evaluate().isNotEmpty);
      expect(
        find.textContaining('我的 iPhone → EasyLink → EasyLink'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('报告 (1).pdf'),
        ),
        findsOneWidget,
      );
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Finder only receives a validated final path for reveal',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceivedFileActions(path: received.path, expectedSize: 3),
          ),
        ),
      );
      await tester.tap(find.text('打开所在文件夹'));
      await waitFor(tester, () => calls.isNotEmpty);
      expect(calls.single.method, 'reveal');
      expect(calls.single.arguments, received.path);
      await tester.pumpAndSettle();
      received.writeAsStringSync('replacement');
      await tester.tap(find.text('打开所在文件夹'));
      await waitFor(
        tester,
        () => find.textContaining('找不到已收文件').evaluate().isNotEmpty,
      );
      expect(calls, hasLength(1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'iOS preview, share and export pass only the received basename',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: InboxView(embedded: true))),
      );
      await waitFor(tester, () => find.text('预览').evaluate().isNotEmpty);
      for (final action in [
        ('预览', 'preview'),
        ('分享', 'share'),
        ('另存为', 'export'),
      ]) {
        calls.clear();
        await tester.tap(find.text(action.$1));
        await waitFor(tester, () => calls.isNotEmpty);
        await tester.pumpAndSettle();
        expect(calls.single.method, action.$2);
        expect(calls.single.arguments, '报告 (1).pdf');
      }
      expect(find.text('文件已另存到所选位置。'), findsOneWidget);
      expect(received.readAsStringSync(), 'new');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'iOS dismissing export is silent, unsupported preview offers an alternative',
    (tester) async {
      messenger.setMockMethodCallHandler(files, (call) async {
        calls.add(call);
        if (call.method == 'preview') {
          throw PlatformException(code: 'preview', message: 'private path');
        }
        return false;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReceivedFileActions(path: received.path)),
        ),
      );
      await tester.tap(find.text('另存为'));
      await waitFor(tester, () => calls.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.text('预览'));
      await waitFor(
        tester,
        () => find.textContaining('暂不支持预览').evaluate().isNotEmpty,
      );
      expect(find.textContaining('private path'), findsNothing);
      expect(calls.last.method, 'preview');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'iOS refuses an alternative file outside the inbox before showing any sheet',
    (tester) async {
      final outside = File(p.join(root.path, '报告 (1).pdf'))..createSync();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReceivedFileActions(path: outside.path)),
        ),
      );
      await tester.tap(find.text('分享'));
      await waitFor(
        tester,
        () => find.textContaining('找不到已收文件').evaluate().isNotEmpty,
      );
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
