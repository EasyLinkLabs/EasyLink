import 'dart:async';

import 'package:easylink/media.dart';
import 'package:easylink/microphone_card.dart';
import 'package:easylink/windows_cable_setup.dart';
import 'package:easylink/windows_microphone.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Audio extends MicrophonePlatform {
  int probes = 0;
  MicrophoneDevice device = MicrophoneDevice.missing;

  @override
  Future<MicrophoneDevice> status({bool last = false}) async {
    probes++;
    return device;
  }

  @override
  Future<bool> command(String action, MicrophoneFeed feed) =>
      throw StateError('Setup must never start output');
}

class _Download implements WindowsCableSetup {
  int starts = 0;
  int cancellations = 0;
  late void Function(CableStage) stage;
  final result = Completer<CableResult>();

  @override
  Future<CableResult> run(void Function(CableStage) update) {
    starts++;
    stage = update;
    stage(CableStage.downloading);
    return result.future;
  }

  @override
  void cancel() {
    cancellations++;
    result.complete(CableResult.cancelled);
  }
}

void main() {
  testWidgets(
    'Windows checks both devices before pairing and after returning, no media starts',
    (tester) async {
      const webcam = MethodChannel('io.easylinklabs.easylink/camera');
      const audio = MethodChannel('FlutterWebRTC.Method');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      bool configured = false;
      messenger.setMockMethodCallHandler(webcam, (call) async {
        calls.add(call.method);
        return {
          'supported': true,
          'installed': configured,
          'controlPath': configured ? 'verified' : null,
          'canInstall': true,
          'canUninstall': configured,
        };
      });
      messenger.setMockMethodCallHandler(audio, (call) async {
        calls.add(call.method);
        return configured ? 'ready' : 'missing';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(webcam, null);
        messenger.setMockMethodCallHandler(audio, null);
      });
      await tester.pumpWidget(
        const MaterialApp(home: MediaPreviewPage(alias: '电脑', phone: false)),
      );
      await tester.pumpAndSettle();
      expect(find.text('会议设备设置'), findsOneWidget);
      expect(find.text('安装虚拟摄像头').hitTestable(), findsOneWidget);
      expect(find.text('安装虚拟麦克风').hitTestable(), findsOneWidget);
      expect(calls, ['status', 'easylinkAudioStatus']);
      await tester.tap(find.text('全部检测'));
      await tester.pumpAndSettle();
      configured = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(calls, [
        for (int i = 0; i < 3; i++) ...['status', 'easylinkAudioStatus'],
      ]);
      expect(find.text('已安装'), findsOneWidget);
      expect(find.text('已就绪'), findsOneWidget);
      expect(find.text('安装虚拟麦克风'), findsNothing);
      expect(find.text('开启虚拟麦克风'), findsNothing);
      expect(find.text('开启虚拟摄像头'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  late _Download download;
  late WindowsMicrophone mic;
  late _Audio audio;

  Future<void> show(WidgetTester tester, {bool? allowed}) async {
    download = _Download();
    audio = _Audio();
    mic = WindowsMicrophone(() => null, platform: audio);
    addTearDown(mic.dispose);
    await mic.check();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: mic,
              builder: (_, _) => MicrophoneCard(
                microphone: mic,
                allowed: allowed,
                createSetup: () => download,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> dialog(WidgetTester tester) async {
    await tester.tap(find.text('安装虚拟麦克风'));
    await tester.pumpAndSettle();
    expect(download.starts, 0);
    expect(find.textContaining('专业使用'), findsOneWidget);
    expect(find.textContaining('download.vb-audio.com'), findsOneWidget);
    expect(find.textContaining('Install Driver'), findsOneWidget);
  }

  testWidgets('small window consent and cancel do not fetch or run a driver', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester);
    await dialog(tester);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(download.starts, 0);
    expect(mic.active, false);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recheck can supersede an outdated install prompt', (
    tester,
  ) async {
    await show(tester);
    await dialog(tester);
    audio.device = MicrophoneDevice.ready;
    await mic.check();
    await tester.pumpAndSettle();
    expect(find.text('下载并打开安装程序'), findsNothing);
    await tester.tap(find.text('返回查看设备状态'));
    await tester.pumpAndSettle();
    expect(download.starts, 0);
    expect(mic.active, false);
  });

  testWidgets('cancel remains available while verifying the download', (
    tester,
  ) async {
    await show(tester);
    await dialog(tester);
    await tester.tap(find.text('下载并打开安装程序'));
    await tester.pump();
    expect(download.starts, 1);
    download.stage(CableStage.verifying);
    await tester.pump();
    await tester.tap(find.text('取消下载'));
    await tester.pumpAndSettle();
    expect(download.cancellations, 1);
    expect(find.textContaining('已取消'), findsOneWidget);
    expect(mic.active, false);
  });

  testWidgets(
    'a closed vendor dialog never implies the audio endpoint is ready',
    (tester) async {
      await show(tester);
      await dialog(tester);
      await tester.tap(find.text('下载并打开安装程序'));
      await tester.pump();
      download.stage(CableStage.installing);
      await tester.pump();
      expect(find.text('取消下载'), findsNothing);
      expect(find.textContaining('Install Driver'), findsOneWidget);
      download.result.complete(CableResult.closed);
      await tester.pumpAndSettle();
      audio.device = MicrophoneDevice.defaultOutput;
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('重新检测'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('打开声音设置'), findsOneWidget);
      expect(find.textContaining('默认通信输出'), findsOneWidget);
      expect(find.text('已就绪'), findsNothing);
      expect(audio.probes, 2);
      expect(mic.active, false);
    },
  );

  testWidgets('untrusted driver fails closed without automatic fallback', (
    tester,
  ) async {
    await show(tester);
    await dialog(tester);
    download.result.complete(CableResult.untrusted);
    await tester.tap(find.text('下载并打开安装程序'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法核实发布者'), findsOneWidget);
    expect(find.text('下载并打开安装程序'), findsNothing);
    expect(download.starts, 1);
    expect(mic.active, false);
  });

  testWidgets('in-call settings never offer the third-party installer', (
    tester,
  ) async {
    await show(tester, allowed: true);
    expect(find.text('安装虚拟麦克风'), findsNothing);
    expect(find.textContaining('结束共享'), findsOneWidget);
    expect(download.starts, 0);
  });
}
