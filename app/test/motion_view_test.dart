import 'dart:io';

import 'package:easylink/main.dart';
import 'package:easylink/motion_photos.dart';
import 'package:easylink/motion_view.dart';
import 'package:easylink/strings.dart';
import 'package:easylink/transfer_views.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  test('input size limits suggest sending the originals', () {
    expect(
      motionError(const FileSystemException('Motion Photo input size limit')),
      contains('64 MiB'),
    );
  });
  testWidgets(
    'two ordinary files offer manual pairing without a Live badge or queue changes',
    (tester) async {
      final files = [
        for (final name in ['cover.jpg', 'clip.mov'])
          XFile.fromData(Uint8List(100), name: name, path: '/chosen/$name'),
      ];
      await tester.pumpWidget(EasyLinkApp(pickFiles: () async => files));
      await tester.pumpAndSettle();
      await tap(tester, '发送');
      await tap(tester, '将文件拖到这里，或点击选择文件');
      expect(find.text('实况'), findsNothing);
      expect(find.text('已选 2 个文件 · 200 B'), findsOneWidget);
      await tap(tester, '配对照片和视频');
      expect(find.text('用系统播放器播放实况'), findsOneWidget);
      expect(find.text('导出为单个动态照片文件。原件保持不变。'), findsOneWidget);
      await tap(tester, '关闭');
      expect(find.text('已选 2 个文件 · 200 B'), findsOneWidget);
      await tester.tap(find.byTooltip('移除 clip.mov'));
      await tester.pumpAndSettle();
      expect(find.text('配对照片和视频'), findsNothing);
      expect(find.text('已选 1 个文件 · 100 B'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows preview checks both resources, export type and removal are explicit',
    (tester) async {
      final checks = <String>[];
      final photo = MotionPhoto(
        '/chosen/IMG.HEIC',
        video: '/chosen/EDIT.MOV',
        check: (path) async {
          checks.add(path);
          return path.endsWith('.HEIC');
        },
      );
      var removed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MotionBadge(photo, removePair: () => removed = true),
          ),
        ),
      );
      await tap(tester, '实况');
      expect(find.text('IMG.HEIC'), findsOneWidget);
      expect(find.text('EDIT.MOV'), findsOneWidget);
      expect(find.text('添加到「照片」'), findsNothing);
      await tap(tester, '用系统播放器播放实况');
      expect(checks, [photo.path, photo.video]);
      expect(find.text('原文件不可用'), findsOneWidget);
      expect(find.textContaining('/chosen'), findsNothing);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tap(tester, 'Apple Live Photo');
      expect(find.text('导出照片和 MOV 两个配对文件。原件保持不变。'), findsOneWidget);
      expect(removed, isFalse);
      await tap(tester, '从列表移除这两个文件');
      expect(removed, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'on iOS failed playback keeps export and adding to Photos available',
    (tester) async {
      useEnglish = true;
      addTearDown(() => useEnglish = false);
      tester.view
        ..physicalSize = const Size(320, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final photo = MotionPhoto(
        '/inbox/long-named-file-for-small-displays.jpg',
        hdr: true,
        check: (_) async => false,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: MotionBadge(photo)),
        ),
      );
      await tap(tester, 'Live · HDR');
      expect(find.textContaining('cannot play'), findsOneWidget);
      expect(find.text('Export a copy'), findsOneWidget);
      await tap(tester, 'Add to Photos');
      expect(find.text('Original file unavailable'), findsOneWidget);
      await tap(tester, 'Close');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'AVIF explains the Apple restriction; Android brands remain available',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MotionBadge(MotionPhoto('/chosen/capture.AVIF')),
          ),
        ),
      );
      await tap(tester, '实况');
      expect(find.textContaining('AVIF'), findsWidgets);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Apple Live Photo'), findsNothing);
      for (final label in [
        '小米',
        '三星',
        'Google Pixel',
        'vivo',
        '华为',
        '荣耀',
        'OPPO',
        '一加',
      ]) {
        expect(find.text(label), findsWidgets);
      }
      await tap(tester, 'OPPO');
      expect(find.textContaining('实验性格式'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'send review keeps raw names, sizes and approval independent of preview',
    (tester) async {
      var sent = false;
      await tester.pumpWidget(
        MaterialApp(
          home: TransferReview(
            name: 'Phone',
            kind: 'phone',
            files: const [
              (name: 'summer.jpg', size: 900),
              (name: 'other.jpg', size: 800),
            ],
            motion: const [MotionPhoto('/source/summer.jpg'), null],
            pin: 'abcd',
            approve: () => sent = true,
            decline: () {},
          ),
        ),
      );
      expect(find.text('实况'), findsOneWidget);
      expect(find.text('900 B'), findsOneWidget);
      expect(find.text('800 B'), findsOneWidget);
      await tap(tester, '实况');
      expect(find.text('导出副本'), findsOneWidget);
      await tap(tester, '关闭');
      expect(sent, isFalse);
      await tap(tester, '发送');
      expect(sent, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  test(
    'native failures get localized guidance without leaking provider paths',
    () {
      expect(
        motionError(PlatformException(code: 'permission')),
        contains('照片'),
      );
      expect(
        motionError(PlatformException(code: 'destination')),
        contains('接收页'),
      );
      expect(
        motionError(PlatformException(code: 'unavailable')),
        contains('iOS 14'),
      );
      expect(
        motionError(
          PlatformException(code: 'other', message: '/private/resource'),
        ),
        isNot(contains('/private')),
      );
    },
  );
}
