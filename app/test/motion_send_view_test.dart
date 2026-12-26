import 'dart:io';

import 'package:easylink/main.dart';
import 'package:easylink/motion_send.dart';
import 'package:easylink/motion_send_view.dart';
import 'package:easylink/transfer.dart';
import 'package:easylink/transfer_views.dart';
import 'package:easylink/v2.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Sender extends Transfer {
  String? hint;
  final sent = <XFile>[];
  @override
  bool get available => true;
  @override
  Future<void> scan() async {}
  @override
  List<Peer> get peers => [
    Peer.fromEvent({
      'alias': 'Receiver',
      'endpoint': '192.168.1.2:1234',
      'fingerprint': 'C' * 64,
      'motionTarget': ?hint,
    }),
  ];

  @override
  Future<void> sendBatch(SendBatch batch) async {
    expect(batch.photos, everyElement(isNotNull));
    sent.addAll(batch.files);
    await StagedMotionFile.release(batch.files);
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final button = find.text(text).last;
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsWidgets);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'compatibility hints apply to Android copies, not Apple pairs or originals',
    () {
      String? message(String? target) => motionReviewMessage(
        MotionSendPlan(
          const [],
          target: target,
          converted: 1,
          hasHeic: true,
          nonstandardAudio: true,
        ),
      );
      expect(message(null), isNull);
      expect(message('apple'), isNot(contains('原音轨')));
      expect(message('honor'), contains('旧机型'));
      expect(message('vivo'), contains('HEIC'));
      expect(message('vivo'), contains('原音轨'));
      expect(message('samsung'), isNot(contains('HEIC')));
    },
  );

  tearDown(() => v2Prefs.motion = const MotionSendPreference.original());

  testWidgets(
    'settings offer all four modes and a persisted format choice on small screens',
    (tester) async {
      tester.view
        ..physicalSize = const Size(320, 560)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(home: FilePage(pickFiles: () async => [])),
      );
      await tester.pumpAndSettle();
      await _tap(tester, '设置');
      expect(find.text('始终保留原件'), findsOneWidget);
      await _tap(tester, '实况照片设置');
      for (final label in ['始终保留原件', '智能适配', '每次询问', '指定目标格式']) {
        expect(
          find.descendant(of: find.byType(Dialog), matching: find.text(label)),
          findsOneWidget,
        );
      }
      await _tap(tester, '指定目标格式');
      await _tap(tester, '三星');
      expect(v2Prefs.motion.mode, MotionSendMode.original);
      await _tap(tester, '保存');
      expect(v2Prefs.motion.mode, MotionSendMode.target);
      expect(v2Prefs.motion.target, 'samsung');
      expect(find.text('三星'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'all conversion modes review effective files before approval and release cancelled copies',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1180, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final mode in ['smart', 'ask', 'unknown', 'target']) {
        final root = Directory.systemTemp.createTempSync('motion-review-');
        addTearDown(() => root.deleteSync(recursive: true));
        final originals = [
          for (final name in ['photo.heic', 'paired.mov'])
            (File(p.join(root.path, name))..writeAsStringSync('original')).path,
        ];
        final converted = p.join(root.path, 'photo_MP.heic');
        const channel = MethodChannel('io.easylinklabs.easylink/motion');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'pickPhotos');
          return originals;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final tx = _Sender()..hint = mode == 'unknown' ? null : 'samsung';
        final stages = <String>[];
        final releases = <String>[];
        v2Prefs.motion = switch (mode) {
          'ask' => const MotionSendPreference(MotionSendMode.ask),
          'target' => const MotionSendPreference(
            MotionSendMode.target,
            target: 'vivo',
          ),
          _ => const MotionSendPreference(MotionSendMode.smart),
        };
        await tester.pumpWidget(
          MaterialApp(
            home: FilePage(
              sender: tx,
              pickFiles: () async => [],
              stageMotion: (source, {video, required target}) async {
                expect([source, video], originals);
                stages.add(target);
                File(converted).writeAsStringSync('copy');
                return [converted];
              },
              releaseMotion: (paths) async {
                releases.addAll(paths);
                for (final path in paths) {
                  File(path).deleteSync();
                }
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, '发送');
        await _tap(tester, '从「照片」选择实况照片');
        await _waitFor(tester, find.text('实况'));
        expect(stages, isEmpty);
        for (final confirm in [false, true]) {
          await tester.tap(find.text('Receiver'));
          await tester.pump();
          if (mode == 'ask') {
            await _waitFor(tester, find.text('本次发送的实况照片格式'));
            expect(find.text('接收设备推荐'), findsOneWidget);
            expect(find.text('保留原件'), findsOneWidget);
            expect(stages.length, confirm ? 1 : 0);
            await tester.tap(find.text('三星'));
            await tester.pump();
          }
          await _waitFor(tester, find.byType(TransferReview));
          final review = tester.widget<TransferReview>(
            find.byType(TransferReview),
          );
          if (mode == 'unknown') {
            expect(review.files.map((f) => f.name), originals.map(p.basename));
            expect(review.motionMessage, contains('将发送原件'));
            expect(stages, isEmpty);
          } else {
            expect(stages.last, mode == 'target' ? 'vivo' : 'samsung');
            expect(review.files.single, (name: 'photo_MP.heic', size: 4));
            expect(find.text(mode == 'target' ? 'vivo' : '三星'), findsOneWidget);
            expect(review.motionMessage, contains('格式的副本'));
            expect(File(converted).existsSync(), isTrue);
          }
          expect(tx.sent, isEmpty);
          await _tap(tester, confirm ? '发送' : '取消');
          if (!confirm) {
            expect(tx.sent, isEmpty);
            expect(find.text('已选 2 个文件 · 16 B'), findsOneWidget);
          }
          expect(File(converted).existsSync(), isFalse);
          expect(originals.map((file) => File(file).readAsStringSync()), [
            'original',
            'original',
          ]);
        }
        expect(
          tx.sent.map((f) => f.path),
          mode == 'unknown' ? originals : [converted],
        );
        expect(releases, mode == 'unknown' ? isEmpty : [converted, converted]);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
