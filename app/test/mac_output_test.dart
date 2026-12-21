import 'dart:async';

import 'package:easylink/mac_output.dart';
import 'package:easylink/mac_output_card.dart';
import 'package:easylink/media.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Plugin {
  final devices = MacDevices();
  final calls = <MethodCall>[];
  final commands = <Map<Object?, Object?>>[];
  final installed = <String, Object?>{'camera': 'ready', 'microphone': 'ready'};
  String bridgeStatus = 'ready';
  Completer<Map<String, Object?>>? pendingCheck;
  Completer<bool>? pendingStart;
  Completer<bool>? pendingRenew;
  bool renew = true;

  _Plugin() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(MacDevices.host, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          return pendingCheck?.future ?? installed;
        case 'enable':
          return 'needsApproval';
        case 'disable':
          return 'missing';
        case 'settings':
          return 'opened';
        default:
          throw MissingPluginException();
      }
    });
    final errors = <String>[];
    addTearDown(() => expect(errors, isEmpty));
    for (final kind in MacKind.values) {
      final mic = kind == MacKind.audio;
      final channel = mic ? MacDevices.audio : MacDevices.video;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method ==
            (mic ? 'easylinkAudioStatus' : 'easylinkVideoStatus')) {
          return bridgeStatus;
        }
        final args = call.arguments as Map<Object?, Object?>;
        if (call.method != 'easylinkOutput' ||
            args['kind'] != kind.name ||
            args['confirmed'] != (args['action'] == 'start') ||
            args.containsKey('mirror') == mic ||
            args.containsKey('muted') != mic) {
          errors.add('$kind received $call');
        }
        commands.add(args);
        switch (args['action']) {
          case 'start':
            return pendingStart?.future ?? true;
          case 'renew':
            return pendingRenew?.future ?? renew;
          case 'stop':
            return true;
          default:
            throw MissingPluginException();
        }
      });
    }
  }

  Iterable<Object?> get actions => commands.map((args) => args['action']);
}

MacSource source(String id) =>
    (connection: 'peer-1', track: id, identity: Object());

void main() {
  testWidgets('both outputs require valid installation and a separate click', (
    tester,
  ) async {
    final plugin = _Plugin();
    final camera = source('video-1');
    final mic = source('audio-1');
    MacFeed? audio;
    MacFeed? video;
    final a = MacOutput(MacKind.audio, plugin.devices, () => audio);
    final v = MacOutput(MacKind.video, plugin.devices, () => video);
    await Future.wait([a.check(), v.check()]);
    expect(plugin.calls.where((call) => call.method == 'status'), hasLength(1));
    await a.start();
    await v.start();
    expect(plugin.commands, isEmpty);
    video = MacFeed(camera);
    audio = MacFeed(mic, muted: true);
    await a.start();
    await v.start();
    expect(v.live, isTrue);
    expect(a.live, isFalse);
    expect(plugin.commands.single, {
      'action': 'start',
      'connection': 'peer-1',
      'track': 'video-1',
      'kind': 'video',
      'confirmed': true,
      'mirror': false,
    });
    audio = MacFeed(mic);
    a.reconcile();
    expect(a.live, isFalse);
    await a.start();
    expect(plugin.commands.last['track'], 'audio-1');
    expect(plugin.commands.last['muted'], false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(plugin.actions, ['start', 'start', 'renew', 'renew']);
    video = MacFeed(camera, mirror: true);
    v.reconcile();
    expect(plugin.commands.last['mirror'], true);
    // Reusing the wire IDs with a different track never transfers consent.
    video = MacFeed(source('video-1'));
    v.reconcile();
    await tester.pump();
    expect(v.idle && a.live, isTrue);
    expect(plugin.commands.last['action'], 'stop');
    expect(plugin.commands.last['track'], 'video-1');
    audio = null;
    a.reconcile();
    await tester.pump();
    expect(a.idle, isTrue);
    expect(plugin.commands.last['track'], 'audio-1');
    expect(plugin.commands.last['action'], 'stop');
    a.dispose();
    v.dispose();
  });

  testWidgets(
    'untrusted host or unavailable plugin cannot start, including after status changed',
    (tester) async {
      final plugin = _Plugin();
      final feed = MacFeed(source('track'));
      final output = MacOutput(MacKind.video, plugin.devices, () => feed);
      for (final state in [
        'missing',
        'unsigned',
        'needsApproval',
        'needsRestart',
        'busy',
        'unsupported',
        'unavailable',
        true,
        null,
      ]) {
        plugin.installed['camera'] = state;
        await output.check();
        await output.start();
        expect(output.device, isNot(MacDevice.ready));
      }
      expect(plugin.calls.every((call) => call.method == 'status'), isTrue);
      plugin.installed['camera'] = 'ready';
      plugin.bridgeStatus = 'unavailable';
      await output.check();
      expect(output.device, MacDevice.unavailable);
      plugin.bridgeStatus = 'ready';
      await output.check();
      expect(output.device, MacDevice.ready);
      plugin.installed['camera'] = 'unsigned';
      await output.start();
      expect(output.device, MacDevice.unsigned);
      expect(plugin.commands, isEmpty);
      output.dispose();
    },
  );

  testWidgets(
    'revocation before and during startup blocks a late start response',
    (tester) async {
      final plugin = _Plugin();
      final track = source('camera');
      MacFeed? video = MacFeed(track);
      final output = MacOutput(MacKind.video, plugin.devices, () => video);
      await output.check();
      plugin.pendingCheck = Completer();
      final checking = output.start();
      await tester.pump();
      video = null;
      output.reconcile();
      plugin.pendingCheck!.complete(plugin.installed);
      await checking;
      expect(output.idle, isTrue);
      expect(plugin.commands, isEmpty);
      plugin.pendingCheck = null;
      plugin.pendingStart = Completer();
      video = MacFeed(track);
      final pending = output.start();
      await tester.pump();
      expect(plugin.actions, ['start']);
      video = null;
      output.reconcile();
      expect(plugin.actions, ['start', 'stop']);
      plugin.pendingStart!.complete(true);
      await pending;
      await tester.pump(const Duration(seconds: 2));
      expect(output.idle, isTrue);
      expect(plugin.actions, ['start', 'stop']);
      output.dispose();
    },
  );

  testWidgets(
    'mute bypasses outstanding renewal and coalesced mutes flush audio',
    (tester) async {
      final plugin = _Plugin();
      final mic = source('mic');
      var feed = MacFeed(mic);
      final output = MacOutput(MacKind.audio, plugin.devices, () => feed);
      await output.check();
      await output.start();
      plugin.pendingRenew = Completer();
      await tester.pump(const Duration(milliseconds: 500));
      feed = MacFeed(mic, muted: true, muteEpoch: 1);
      output.reconcile();
      expect(output.muted, isTrue);
      feed = MacFeed(mic, muteEpoch: 1);
      output.reconcile();
      feed = MacFeed(mic, muteEpoch: 2);
      output.reconcile();
      expect(plugin.commands.map((args) => args['muted']), [
        false,
        false,
        true,
        false,
        true,
        false,
      ]);
      plugin.pendingRenew!.complete(true);
      plugin.pendingRenew = null;
      await tester.pump();
      plugin.renew = false;
      plugin.bridgeStatus = 'busy';
      await tester.pump(const Duration(milliseconds: 500));
      expect(output.idle, isTrue);
      expect(output.device, MacDevice.busy);
      expect(plugin.actions.last, 'stop');
      expect(
        plugin.calls.any(
          (c) =>
              c.method == 'easylinkAudioStatus' && c.arguments?['last'] == true,
        ),
        isTrue,
      );
      final count = plugin.commands.length;
      await tester.pump(const Duration(seconds: 3));
      expect(plugin.commands, hasLength(count));
      output.dispose();
    },
  );

  testWidgets(
    'microphone needs permission, no monitor and unmuted input to start',
    (tester) async {
      final plugin = _Plugin();
      final feed = MacFeed(source('audio'));
      final output = MacOutput(MacKind.audio, plugin.devices, () => feed);
      await output.check();
      Future<void> showCard({
        bool allowed = true,
        bool muted = false,
        bool monitoring = false,
        bool ready = true,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MacOutputCard(
                output: output,
                allowed: allowed,
                ready: ready,
                muted: muted,
                monitoring: monitoring,
              ),
            ),
          ),
        );
      }

      final start = find.text('开启虚拟麦克风');
      await showCard(allowed: false);
      expect(start, findsNothing);
      await showCard(monitoring: true);
      expect(start, findsNothing);
      await showCard(muted: true);
      expect(start, findsNothing);
      await showCard(ready: false);
      expect(start, findsNothing);
      await showCard();
      expect(start, findsOneWidget);
      expect(plugin.commands, isEmpty);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(output.live, isTrue);
      output.dispose();
      await tester.pump(const Duration(seconds: 3));
      expect(plugin.actions, ['start', 'stop']);
    },
  );

  testWidgets('only the explicit native hide message cancels active output', (
    tester,
  ) async {
    final plugin = _Plugin();
    final feed = MacFeed(source('audio'));
    final output = MacOutput(MacKind.audio, plugin.devices, () => feed);
    plugin.devices.onHidden(output.stop);
    await output.check();
    await output.start();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(milliseconds: 500));
    expect(output.live, isTrue);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          MacDevices.host.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('hidden'),
          ),
          null,
        );
    await tester.pump();
    expect(plugin.actions.last, 'stop');
    expect(output.idle, isTrue);
    plugin.devices.onHidden(null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(output.idle, isTrue);
    output.dispose();
  });

  testWidgets(
    'Mac pairing offers iPhone help and explains unsigned and missing components',
    (tester) async {
      final plugin = _Plugin();
      plugin.installed.addAll({'camera': 'unsigned', 'microphone': 'missing'});
      tester.view.physicalSize = const Size(360, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(home: MediaPreviewPage(alias: 'Mac', phone: false)),
      );
      await tester.pumpAndSettle();
      expect(find.text('允许手机配对'), findsOneWidget);
      expect(find.textContaining('缺少 macOS 要求的签名'), findsOneWidget);
      expect(find.textContaining('尚未安装 EasyLink Microphone'), findsOneWidget);
      expect(find.text('启用相机扩展'), findsNothing);
      expect(find.textContaining('开启虚拟'), findsNothing);
      await tester.tap(find.text('想用 iPhone 开会？'));
      await tester.pumpAndSettle();
      expect(find.text('查看 Apple 官方指南'), findsOneWidget);
      expect(plugin.commands, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('extension prompts, approval and recheck never start output', (
    tester,
  ) async {
    final plugin = _Plugin();
    plugin.installed['camera'] = 'missing';
    final camera = MacOutput(MacKind.video, plugin.devices, () => null);
    await camera.check();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: camera,
            builder: (context, child) => MacOutputCard(output: camera),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('启用相机扩展');
    await tap('取消');
    expect(plugin.calls.any((call) => call.method == 'enable'), isFalse);
    await tap('启用相机扩展');
    await tap('继续启用');
    expect(camera.device, MacDevice.needsApproval);
    expect(plugin.calls.last.arguments, {'kind': 'video'});
    await tap('打开系统设置');
    expect(plugin.calls.last.method, 'settings');
    plugin.installed['camera'] = 'ready';
    await tap('重新检查');
    expect(camera.device, MacDevice.ready);
    expect(find.text('开启虚拟摄像头'), findsNothing);
    plugin.bridgeStatus = 'unavailable';
    await tap('重新检查');
    expect(camera.device, MacDevice.unavailable);
    expect(find.text('启用相机扩展'), findsNothing);
    await tap('停用相机扩展');
    await tap('确认停用');
    expect(plugin.calls.last.method, 'disable');
    expect(camera.device, MacDevice.missing);
    expect(plugin.commands, isEmpty);
    camera.dispose();
  });
}
