import 'dart:async';

import 'package:easylink/main.dart';
import 'package:easylink/motion_photos.dart';
import 'package:easylink/motion_view.dart';
import 'package:easylink/strings.dart';
import 'package:easylink/transfer_views.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'preview reserves its player and controls before the first frame',
    (tester) async {
      final desktop = defaultTargetPlatform == TargetPlatform.windows;
      tester.view
        ..physicalSize = desktop ? const Size(1240, 840) : const Size(390, 820)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final available = Completer<bool>();
      final photo = MotionPhoto(
        '/picked/photo.jpg',
        check: (_) => available.future,
      );
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: MotionBadge(photo))),
      );
      await tester.tap(find.text('实况'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final player = find.byType(MotionPhotoPreview);
      final export = find.text('导出副本');
      final area = tester.getRect(player);
      final button = tester.getRect(export);
      expect(area.height, greaterThan(400));
      available.complete(false);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('此设备无法播放'), findsOneWidget);
      expect(tester.getRect(player), area);
      expect(tester.getRect(export), button);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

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
      // The dialog remains usable while the sender validates the originals.
      await tester.tap(find.text('配对照片和视频'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(MotionPhotoPreview), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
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
      expect(find.byType(MotionPhotoPreview), findsOneWidget);
      expect(checks, [photo.path, photo.video]);
      expect(find.textContaining('此设备无法播放'), findsOneWidget);
      await tap(tester, '导出副本');
      expect(checks, [photo.path, photo.video, photo.path, photo.video]);
      expect(find.text('原文件不可用'), findsOneWidget);
      expect(find.textContaining('/chosen'), findsNothing);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tap(tester, 'Apple Live Photo');
      expect(find.text('Apple Live Photo'), findsOneWidget);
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
      await tester.tap(find.byTooltip('Close'));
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
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(sent, isFalse);
      await tap(tester, '发送');
      expect(sent, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows decodes a local preview in the dialog and releases it after shutdown',
    (tester) async {
      const channel = MethodChannel('video_player_win');
      final preview = Completer<String>();
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'openVideo') {
          expect(call.arguments['path'], '/cache/preview.mp4');
          return {
            'result': true,
            'textureId': 47,
            'duration': 3200,
            'videoWidth': 1280,
            'videoHeight': 720,
            'volume': 1.0,
          };
        }
        if (call.method == 'getCurrentPosition') return 500;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MotionPhotoPreview(
              const MotionPhoto('/original/live.jpg'),
              preview: (path, {video}) => preview.future,
              release: (clip) async => calls.add('release $clip'),
            ),
          ),
        ),
      );
      await tester.pump();
      final loadingArea = tester.getRect(find.byType(MotionPhotoPreview));
      expect(loadingArea.height, greaterThan(200));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      preview.complete('/cache/preview.mp4');
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(MotionPhotoPreview)), loadingArea);
      expect(calls, containsAllInOrder(['openVideo', 'play']));
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 47);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('OnPlaybackEvent', {'textureId': 47, 'state': 3}),
        ),
        (_) {},
      );
      await tester.pump();
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(calls, contains('pause'));
      await tester.tap(find.byTooltip('静音'));
      await tester.pump();
      expect(calls, contains('setVolume'));
      expect(find.byTooltip('取消静音'), findsOneWidget);
      await tester.tap(find.byType(Slider));
      await tester.pump();
      expect(calls, contains('seekTo'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        calls,
        containsAllInOrder([
          'shutdown',
          'dispose',
          'release /cache/preview.mp4',
        ]),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'an unsupported Windows codec never starts playback or spins indefinitely',
    (tester) async {
      const channel = MethodChannel('video_player_win');
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'openVideo') return {'result': false};
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: MotionPhotoPreview(
            const MotionPhoto('/original/live.jpg'),
            preview: (path, {video}) async => '/cache/unsupported.mov',
            release: (clip) async => calls.add('release'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, isNot(contains('play')));
      expect(find.textContaining('Windows 无法播放此视频'), findsOneWidget);
      expect(find.byType(Texture), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      expect(calls.last, 'release');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'closing while preview extraction is pending still releases the clip',
    (tester) async {
      final preview = Completer<String>();
      final released = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: MotionPhotoPreview(
            const MotionPhoto('/original/image.jpg'),
            preview: (path, {video}) => preview.future,
            release: (clip) async => released.add(clip),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      preview.complete('/cache/preview.mov');
      await tester.pump();
      expect(released, ['/cache/preview.mov']);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'gallery defaults to Android and is unavailable for paired Apple output',
    (tester) async {
      final photo = MotionPhoto('/source/still.jpg', check: (_) async => false);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: MotionBadge(photo))),
      );
      await tap(tester, '实况');
      expect(find.text('保存到相册'), findsOneWidget);
      expect(find.text('Google Pixel'), findsOneWidget);
      await tap(tester, '保存到相册');
      expect(find.text('原文件不可用'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tap(tester, 'Apple Live Photo');
      expect(find.text('保存到相册'), findsNothing);
      expect(find.text('导出副本'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  test(
    'native failures get localized guidance without leaking provider paths',
    () {
      expect(
        motionError(PlatformException(code: 'unavailable_gallery')),
        contains('Android 10'),
      );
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
