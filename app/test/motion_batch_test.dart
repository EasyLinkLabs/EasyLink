import 'dart:async';

import 'package:easylink/motion_photos.dart';
import 'package:easylink/motion_view.dart';
import 'package:easylink/strings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const first = MotionPhoto('/originals/one.heic', video: '/originals/pair.mov');
const second = MotionPhoto('/originals/two.jpg');
const third = MotionPhoto('/originals/three.avif');

Future<void> tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> open(
  WidgetTester tester,
  MotionExporter export, {
  List<MotionPhoto> photos = const [first, second, third],
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MotionBatchButton(photos: photos, export: export),
      ),
    ),
  );
  await tap(tester, tr('批量导出实况'));
  expect(find.text(tr('副本保存在本机，原件和发送列表保持不变。')), findsOneWidget);
}

Future<void> format(WidgetTester tester, String label) async {
  final dropdown = find.byType(DropdownButtonFormField<String>);
  await tester.ensureVisible(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tap(tester, label);
}

void main() {
  testWidgets(
    'Windows picks one export folder for selected pairs and checks AVIF before export',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return calls.length == 1 ? null : '/copies';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final jobs = <(MotionPhoto, String, String, bool)>[];
      await open(tester, (
        photo, {
        required directory,
        required gallery,
        required target,
      }) async {
        jobs.add((photo, target, directory, gallery));
        return ['still.jpg', 'clip.mov'];
      });
      expect(find.text('已选 3 项'), findsOneWidget);
      expect(find.text('one.heic'), findsOneWidget);
      expect(find.text('pair.mov'), findsOneWidget);
      expect(find.text('保存到系统相册'), findsNothing);
      await tap(tester, '全选');
      expect(find.text('已选 0 项'), findsOneWidget);
      await tap(tester, '导出副本');
      expect(calls, isEmpty);
      await tap(tester, '全选');
      await format(tester, 'Apple Live Photo');
      expect(find.textContaining('请取消选择 AVIF'), findsOneWidget);
      await tap(tester, '导出副本');
      expect(calls, isEmpty);
      await tap(tester, 'three.avif');
      expect(find.text('已选 2 项'), findsOneWidget);
      await tap(tester, '导出副本');
      expect(jobs, isEmpty, reason: 'folder picker cancelled');
      await tap(tester, '导出副本');
      expect(calls, ['getDirectoryPath', 'getDirectoryPath']);
      expect(jobs, [
        (first, 'apple', '/copies', false),
        (second, 'apple', '/copies', false),
      ]);
      expect(find.text('已保存到 /copies'), findsOneWidget);
      expect(find.text('已保存 2 张，失败 0 张，未处理 0 张。'), findsOneWidget);
      expect(find.text('查看未完成项'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Android gallery jobs are sequential and cancellation keeps completed copies',
    (tester) async {
      final jobs = <(MotionPhoto, String, bool)>[];
      final pending = [Completer<List<String>>(), Completer<List<String>>()];
      await open(tester, (
        photo, {
        required directory,
        required gallery,
        required target,
      }) async {
        jobs.add((photo, target, gallery));
        return jobs.length <= 2
            ? pending[jobs.length - 1].future
            : ['copy.jpg'];
      });
      await format(tester, '小米');
      await tap(tester, '保存到系统相册');
      expect(jobs, [(first, 'xiaomi', true)]);
      expect(find.text('正在转换第 1 张，共 3 张'), findsOneWidget);
      pending.first.complete(['copy.jpg']);
      await tester.pumpAndSettle();
      expect(jobs, hasLength(2));
      expect(find.text('正在转换第 2 张，共 3 张'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        1 / 3,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tap(tester, '取消后续转换');
      expect(find.text('完成当前照片后停止。'), findsOneWidget);
      pending.last.complete(['copy2.jpg']);
      await tester.pumpAndSettle();
      expect(jobs, hasLength(2));
      expect(find.text('已保存 2 张，失败 0 张，未处理 1 张。'), findsOneWidget);
      expect(find.text('已保存到 系统相册'), findsOneWidget);
      await tap(tester, '查看未完成项');
      expect(find.text('已选 1 项'), findsOneWidget);
      await tap(tester, '保存到系统相册');
      expect(jobs, [
        (first, 'xiaomi', true),
        (second, 'xiaomi', true),
        (third, 'xiaomi', true),
      ]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'partial failures are safe to review and both paired originals are rechecked',
    (tester) async {
      final checks = <String>[];
      final missing = MotionPhoto(
        '/private/still.jpg',
        video: '/private/lost.mov',
        check: (path) async {
          checks.add(path);
          return !path.endsWith('mov');
        },
      );
      final jobs = <MotionPhoto>[];
      await open(tester, (
        photo, {
        required directory,
        required gallery,
        required target,
      }) async {
        jobs.add(photo);
        if (photo == second) {
          throw PlatformException(code: 'other', message: '/private/provider');
        }
        return ['copy.jpg'];
      }, photos: [missing, second, third]);
      await tap(tester, '导出副本');
      expect(jobs, [second, third]);
      expect(checks, [missing.path, missing.video]);
      expect(find.text('已保存 1 张，失败 2 张，未处理 0 张。'), findsOneWidget);
      expect(find.text('原文件不可用'), findsOneWidget);
      expect(find.textContaining('/private'), findsNothing);
      await tap(tester, '查看未完成项');
      await tap(tester, '导出副本');
      expect(jobs, [second, third, second]);
      expect(checks, [
        missing.path,
        missing.video,
        missing.path,
        missing.video,
      ]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'small Android gallery failure explains the supported version and offers a file retry',
    (tester) async {
      useEnglish = true;
      addTearDown(() => useEnglish = false);
      tester.view
        ..physicalSize = const Size(320, 540)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final galleryJobs = <bool>[];
      await open(tester, (
        photo, {
        required directory,
        required gallery,
        required target,
      }) async {
        galleryJobs.add(gallery);
        if (gallery) throw PlatformException(code: 'unavailable_gallery');
        return ['copy.jpg'];
      });
      await tap(tester, 'Save to gallery');
      expect(find.textContaining('Android 10'), findsOneWidget);
      expect(find.text('0 saved, 1 failed, 2 unprocessed.'), findsOneWidget);
      await tap(tester, 'Review unfinished photos');
      await tap(tester, 'Export a copy');
      expect(galleryJobs, [true, false, false, false]);
      expect(find.text('3 saved, 0 failed, 0 unprocessed.'), findsOneWidget);
      await tap(tester, 'Close');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
