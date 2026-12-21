import 'dart:io';

import 'package:easylink/getting_started.dart';
import 'package:easylink/main.dart';
import 'package:easylink/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Preference extends GuidePreference {
  bool hidden = false;

  @override
  Future<bool> showHint() async => !hidden;

  @override
  Future<void> dismiss() async => hidden = true;
}

void main() {
  test('dismissal survives a restart and stores no personal data', () async {
    final dir = await Directory.systemTemp.createTemp('guide');
    addTearDown(() => dir.delete(recursive: true));
    GuidePreference prefs() => GuidePreference(directory: () async => dir);
    expect(await prefs().showHint(), isTrue);
    await prefs().dismiss();
    expect(await prefs().showHint(), isFalse);
    expect((dir.listSync().single as File).lengthSync(), 0);

    final unavailable = GuidePreference(
      directory: () async => throw FileSystemException(),
    );
    expect(await unavailable.showHint(), isFalse);
    await unavailable.dismiss();
  });

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('hint is optional, dismissible and reachable in settings', (
    tester,
  ) async {
    final prefs = _Preference();
    Future<void> start() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: easyTheme(Brightness.light),
          home: FilePage(
            key: UniqueKey(),
            guidePreference: prefs,
            pickFiles: () async => [],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await start();
    expect(find.text('选择文件').hitTestable(), findsOneWidget);
    expect(find.byType(GettingStarted), findsNothing);
    await tap(
      tester,
      find.descendant(
        of: find.byType(GuideHint),
        matching: find.byType(IconButton),
      ),
    );
    expect(prefs.hidden, isTrue);
    await start();
    expect(find.byType(GuideHint), findsNothing);
    await tap(tester, find.byIcon(Icons.tune_rounded));
    await tap(tester, find.text('新手指南与自检'));
    expect(find.byType(GettingStarted), findsOneWidget);
    await tester.pageBack();
    // Let the real interface lookup reach its bounded timeout under fake time.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('本机设置'), findsOneWidget);
  });

  testWidgets(
    'network hints refresh without overstating reachability on iPhone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      int reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: GettingStarted(
            coreAvailable: false,
            checkNetwork: () async => [false, true, null][reads++],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('未加载文件传输组件'), findsOneWidget);
      expect(find.textContaining('未找到常用'), findsOneWidget);
      expect(find.textContaining('「本地网络」'), findsOneWidget);
      await tap(tester, find.text('重新检查网络'));
      expect(find.textContaining('还要看网络是否允许设备互访'), findsOneWidget);
      await tap(tester, find.text('重新检查网络'));
      expect(find.textContaining('无法读取本机网络'), findsOneWidget);
      expect(find.textContaining('用安卓手机'), findsNothing);
      await tap(tester, find.text('用 iPhone 在 Mac 上开会'));
      expect(find.textContaining('连续互通相机'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
    testWidgets(
      '$platform inspects optional components only on explicit request',
      (tester) async {
        final calls = <String>[];
        void stub(String name, Object result) {
          final messenger = tester.binding.defaultBinaryMessenger;
          final channel = MethodChannel(name);
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return result;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        }

        stub('io.easylinklabs.easylink/camera', {
          'supported': true,
          'canInstall': true,
        });
        stub('FlutterWebRTC.Method', 'missing');
        stub('io.easylinklabs.easylink/macOutput', {
          'camera': 'unsigned',
          'microphone': 'needsApproval',
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            home: GettingStarted(
              coreAvailable: true,
              checkNetwork: () async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tap(tester, find.text('用安卓手机当摄像头或麦克风'));
        expect(calls, isEmpty);
        await tap(tester, find.text('检查会议组件'));
        if (platform == TargetPlatform.windows) {
          expect(calls, ['status', 'easylinkAudioStatus']);
          expect(find.textContaining('安装虚拟摄像头'), findsOneWidget);
          expect(find.textContaining('VB-CABLE'), findsOneWidget);
        } else {
          expect(calls, ['status']);
          expect(find.textContaining('缺少 macOS'), findsOneWidget);
          expect(find.textContaining('批准 EasyLink Microphone'), findsOneWidget);
        }
      },
    );
  }
}
