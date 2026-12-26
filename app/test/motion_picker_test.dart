import 'dart:io';

import 'package:easylink/main.dart';
import 'package:easylink/transfer.dart';
import 'package:easylink/transfer_views.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

class _Sender extends Transfer {
  final sent = <XFile>[];
  @override
  bool get available => true;
  @override
  Future<void> scan() async {}
  @override
  List<Peer> get peers => [
    Peer.fromEvent({
      'alias': 'Laptop',
      'endpoint': '192.168.1.2:1234',
      'fingerprint': 'C' * 64,
      'icon': 'laptop',
    }),
  ];
  @override
  Future<void> sendBatch(SendBatch batch) async {
    expect(batch.photos.map((p) => p?.video), everyElement(isNotNull));
    sent.addAll(batch.files);
  }
}

void main() {
  testWidgets(
    'PhotoKit sends both exact originals only after review',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1180, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final root = Directory.systemTemp.createTempSync('motion-picker-');
      addTearDown(() => root.deleteSync(recursive: true));
      final still = File(p.join(root.path, 'photo.heic'))
        ..writeAsStringSync('original');
      final video = File(p.join(root.path, 'paired.mov'))
        ..writeAsStringSync('clip');
      final paths = [still.path, video.path];
      const channel = MethodChannel('io.easylinklabs.easylink/motion');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickPhotos');
        return paths;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final tx = _Sender();
      await tester.pumpWidget(
        MaterialApp(
          home: FilePage(sender: tx, pickFiles: () async => []),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, '发送');
      await tap(tester, '从「照片」选择实况照片');
      for (var i = 0; i < 100 && find.text('实况').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('实况'), findsNWidgets(2));
      expect(find.text('已选 2 个文件 · 12 B'), findsOneWidget);
      expect(tx.sent, isEmpty);
      await tap(tester, 'Laptop');
      expect(find.byType(TransferReview), findsOneWidget);
      expect(find.text('实况'), findsNWidgets(2));
      expect(tx.sent, isEmpty);
      await tap(tester, '发送');
      expect(tx.sent.map((f) => f.path), paths);
      await tap(tester, '清空列表');
      expect(still.readAsStringSync(), 'original');
      expect(video.readAsStringSync(), 'clip');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
