import 'dart:async';

import 'package:easylink/camera_card.dart';
import 'package:easylink/windows_camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final first = (
  source: (connection: 'pc', track: 'video-id', identity: Object()),
  mirror: false,
);

class _Host implements CameraHost {
  final start = Completer<String>();
  final exit = Completer<int>();
  bool closed = false;
  @override
  Future<String> get ready => start.future;
  @override
  Future<int> get exited => exit.future;
  @override
  Future<bool> close() async {
    closed = true;
    if (!start.isCompleted) start.complete('ERROR STREAM');
    if (!exit.isCompleted) exit.complete(0);
    return true;
  }
}

class _Platform extends CameraPlatform {
  late final host = _Host();
  final calls = <String>[];
  bool installed = true;
  bool supported = true;
  bool renewOk = true;
  String setupResult = 'ok';
  Completer<void>? launch;

  @override
  Future<CameraStatus> status() async => CameraStatus(
    supported: supported,
    controlPath: installed ? 'verified' : null,
    canInstall: true,
    canUninstall: installed,
  );

  @override
  Future<String> setup({required bool install}) async {
    calls.add(install ? 'install' : 'uninstall');
    if (setupResult == 'ok') installed = install;
    return setupResult;
  }

  @override
  Future<CameraHost> serve(String path) async {
    if (path != 'verified') throw StateError('Unexpected path');
    calls.add('serve');
    await launch?.future;
    return host;
  }

  @override
  Future<bool> bridge(String action, CameraFeed feed) async {
    if (feed.source != first.source) throw StateError('Wrong track');
    calls.add('$action:${feed.mirror}');
    return action != 'renew' || renewOk;
  }
}

void main() {
  late WindowsCamera camera;
  late _Platform platform;
  CameraFeed? feed;
  setUp(() {
    platform = _Platform();
    feed = first;
    camera = WindowsCamera(() => feed, platform: platform);
  });
  tearDown(() => camera.dispose());

  test(
    'no feed, no component or unsupported means no process or RTC command',
    () async {
      await camera.start();
      platform.supported = false;
      await camera.check();
      await camera.start();
      platform.installed = false;
      platform.supported = true;
      await camera.check();
      await camera.start();
      feed = null;
      await camera.check(install: true);
      await camera.start();
      expect(platform.calls, ['install']);
    },
  );

  testWidgets('a single user gesture binds only one received video track', (
    tester,
  ) async {
    await camera.check();
    platform.host.start.complete('READY');
    await camera.start();
    await camera.start();
    expect(camera.phase, CameraPhase.live);
    expect(platform.calls, ['serve', 'start:false']);
    feed = (source: first.source, mirror: true);
    camera.reconcile();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 501));
    expect(platform.calls, [
      'serve',
      'start:false',
      'renew:true',
      'renew:true',
    ]);
    feed = (
      source: (connection: 'pc', track: 'video-id', identity: Object()),
      mirror: true,
    );
    camera.reconcile();
    await tester.pump();
    expect(platform.calls.last, 'stop:true');
    expect(platform.host.closed, isTrue);
    expect(camera.idle, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(platform.calls, hasLength(5));
  });

  testWidgets('revoking while starting discards a late native launch', (
    tester,
  ) async {
    await camera.check();
    platform.launch = Completer();
    final pending = camera.start();
    feed = null;
    camera.reconcile();
    expect(camera.phase, CameraPhase.stopping);
    expect(platform.calls, ['serve', 'stop:false']);
    platform.launch!.complete();
    await pending;
    await tester.pump();
    expect(platform.host.closed, isTrue);
    expect(camera.idle, isTrue);
    expect(platform.calls, hasLength(2));
  });

  testWidgets('a revoked grant never starts even if READY follows', (
    tester,
  ) async {
    await camera.check();
    final pending = camera.start();
    await tester.pump();
    feed = null;
    platform.host.start.complete('READY');
    await pending;
    expect(platform.calls, ['serve', 'stop:false']);
    expect(platform.host.closed, isTrue);
  });

  testWidgets('failed renewal closes both the system device and feed', (
    tester,
  ) async {
    await camera.check();
    platform.host.start.complete('READY');
    await camera.start();
    platform.renewOk = false;
    await tester.pump(const Duration(milliseconds: 550));
    expect(platform.calls.last, 'stop:false');
    expect(platform.host.closed, isTrue);
    expect(camera.message, contains('中断'));
    expect(camera.idle, isTrue);
  });

  testWidgets('unexpected process exit tears down the feed without retry', (
    tester,
  ) async {
    await camera.check();
    platform.host.start.complete('READY');
    await camera.start();
    platform.host.exit.complete(1);
    await tester.pump(const Duration(seconds: 1));
    expect(platform.calls, ['serve', 'start:false', 'stop:false']);
    expect(camera.message, contains('意外'));
  });

  testWidgets('boot timeout cannot start a bridge', (tester) async {
    await camera.check();
    final pending = camera.start();
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await pending;
    expect(platform.calls, ['serve', 'stop:false']);
    expect(platform.host.closed, isTrue);
    expect(camera.idle, isTrue);
  });

  test('access denied gives camera privacy guidance', () async {
    await camera.check();
    platform.host.start.complete('ERROR ACCESS_DENIED 0x80070005');
    await camera.start();
    expect(camera.message, contains('隐私和安全性'));
    expect(platform.calls, ['serve', 'stop:false']);
  });

  testWidgets(
    'install needs confirmation, never grants consent or starts output',
    (tester) async {
      platform.installed = false;
      await camera.check();
      tester.view.physicalSize = const Size(320, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: camera,
                builder: (context, _) => CameraCard(camera: camera),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('安装虚拟摄像头'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(platform.calls, isEmpty);
      await tester.tap(find.text('安装虚拟摄像头'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续安装'));
      await tester.pumpAndSettle();
      expect(platform.calls, ['install']);
      expect(find.text('开启虚拟摄像头'), findsNothing);
      expect(find.text('卸载组件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('local confirmation starts and stops an authorized preview', (
    tester,
  ) async {
    await camera.check();
    platform.host.start.complete('READY');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: camera,
            builder: (context, _) =>
                CameraCard(camera: camera, allowed: true, ready: true),
          ),
        ),
      ),
    );
    expect(platform.calls, isEmpty);
    await tester.tap(find.text('开启虚拟摄像头'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('已开启'), findsOneWidget);
    await tester.tap(find.text('关闭虚拟摄像头'));
    await tester.pumpAndSettle();
    expect(platform.calls, ['serve', 'start:false', 'stop:false']);
    expect(platform.host.closed, isTrue);
  });

  testWidgets('platform commands agree with the native video-only contract', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const setup = MethodChannel('io.easylinklabs.easylink/camera');
    const plugin = MethodChannel('FlutterWebRTC.Method');
    messenger.setMockMethodCallHandler(setup, (call) async {
      expect(call.method, 'status');
      return {
        'supported': true,
        'installed': false,
        'controlPath': 'untrusted',
        'canInstall': true,
      };
    });
    messenger.setMockMethodCallHandler(plugin, (call) async {
      expect(call.method, 'easylinkOutput');
      final args = call.arguments as Map;
      expect(args['connection'], 'pc');
      expect(args['track'], 'video-id');
      expect(args['kind'], 'video');
      expect(args['confirmed'], args['action'] == 'start');
      expect(args['mirror'], isFalse);
      return true;
    });
    const native = CameraPlatform();
    expect((await native.status()).controlPath, isNull);
    for (final command in ['start', 'renew', 'stop']) {
      expect(await native.bridge(command, first), isTrue);
    }
  });
}
