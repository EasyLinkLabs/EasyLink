import 'dart:async';

import 'package:easylink/microphone_card.dart';
import 'package:easylink/windows_microphone.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _source = (connection: 'pc-a', track: 'mic-a', identity: Object());
MicrophoneFeed _feed({
  bool muted = false,
  int epoch = 0,
  MicrophoneSource? source,
}) => (source: source ?? _source, muted: muted, muteEpoch: epoch);

class _Bridge extends MicrophonePlatform {
  final calls = <String>[];
  MicrophoneDevice device = MicrophoneDevice.ready;
  MicrophoneDevice failure = MicrophoneDevice.busy;
  bool renewOk = true;
  bool startOk = true;
  Completer<bool>? pendingStart;
  Completer<bool>? pendingRenew;

  @override
  Future<MicrophoneDevice> status({bool last = false}) async =>
      last ? failure : device;
  @override
  Future<bool> command(String action, MicrophoneFeed feed) async {
    if (feed.source != _source) throw StateError('Unapproved track');
    calls.add('$action:${feed.muted}');
    if (action == 'start') return pendingStart?.future ?? Future.value(startOk);
    if (action == 'renew') return pendingRenew?.future ?? Future.value(renewOk);
    return true;
  }
}

void main() {
  late _Bridge bridge;
  late WindowsMicrophone mic;
  MicrophoneFeed? feed;
  setUp(() {
    bridge = _Bridge();
    feed = _feed();
    mic = WindowsMicrophone(() => feed, platform: bridge);
  });
  tearDown(() => mic.dispose());
  testWidgets(
    'Bluetooth route changes refresh without restarting or opening audio',
    (tester) async {
      bridge.device = MicrophoneDevice.parse('default_communications');
      await mic.check();
      expect(mic.device, MicrophoneDevice.defaultCommunications);
      bridge.device = MicrophoneDevice.ready;
      mic.routeChanged();
      await tester.pump(const Duration(milliseconds: 300));
      mic.routeChanged();
      await tester.pump(const Duration(milliseconds: 460));
      expect(mic.device, MicrophoneDevice.ready);
      expect(bridge.calls, isEmpty);
    },
  );

  test(
    'unknown status and an ordinary sound device cannot receive audio',
    () async {
      expect(MicrophoneDevice.parse('READY'), MicrophoneDevice.unavailable);
      expect(
        MicrophoneDevice.parse('default_output'),
        MicrophoneDevice.defaultOutput,
      );
      expect(MicrophoneDevice.parse(null), MicrophoneDevice.unavailable);
      for (final device in MicrophoneDevice.values) {
        if (device == MicrophoneDevice.ready) continue;
        bridge.device = device;
        await mic.check();
        await mic.start();
      }
      expect(bridge.calls, isEmpty);
    },
  );

  test('no grant, local track or initially muted input cannot start', () async {
    await mic.check();
    feed = null;
    await mic.start();
    feed = _feed(
      source: (connection: 'local', track: 'mic-a', identity: Object()),
    );
    await mic.start();
    feed = _feed(muted: true);
    await mic.start();
    expect(bridge.calls, isEmpty);
  });

  testWidgets(
    'permission is bound to the exact receiver and never follows a new one',
    (tester) async {
      await mic.check();
      mic.reconcile();
      expect(bridge.calls, isEmpty);
      await mic.start();
      await mic.start();
      await tester.pump(const Duration(milliseconds: 510));
      expect(bridge.calls, ['start:false', 'renew:false']);
      feed = _feed(
        source: (connection: 'pc-a', track: 'mic-a', identity: Object()),
      );
      mic.reconcile();
      expect(bridge.calls.last, 'stop:false');
      await tester.pump(const Duration(seconds: 2));
      expect(mic.idle, isTrue);
      expect(bridge.calls, hasLength(3));
    },
  );

  testWidgets('mute flushes immediately and resumes only this session', (
    tester,
  ) async {
    await mic.check();
    await mic.start();
    feed = _feed(muted: true, epoch: 1);
    mic.reconcile();
    expect(bridge.calls, ['start:false', 'renew:true']);
    expect(mic.muted, isTrue);
    await tester.pump(const Duration(milliseconds: 550));
    expect(bridge.calls.last, 'renew:true');
    feed = _feed(epoch: 1);
    mic.reconcile();
    expect(bridge.calls.last, 'renew:false');
    expect(mic.muted, isFalse);
    feed = null;
    mic.reconcile();
    await tester.pump();
    expect(bridge.calls.last, 'stop:false');
    feed = _feed();
    await tester.pump(const Duration(seconds: 2));
    expect(bridge.calls.where((c) => c.startsWith('start')), hasLength(1));
  });

  testWidgets('skipped state update still flushes samples during rapid mute', (
    tester,
  ) async {
    await mic.check();
    await mic.start();
    feed = _feed(epoch: 1);
    mic.reconcile();
    expect(bridge.calls, ['start:false', 'renew:true', 'renew:false']);
    await mic.stop();
  });

  testWidgets('late start result after revocation cannot re-enable a feed', (
    tester,
  ) async {
    await mic.check();
    bridge.pendingStart = Completer<bool>();
    final start = mic.start();
    feed = null;
    mic.reconcile();
    expect(bridge.calls, ['start:false', 'stop:false']);
    bridge.pendingStart!.complete(true);
    await start;
    await tester.pump(const Duration(seconds: 1));
    expect(mic.idle, isTrue);
    expect(bridge.calls, hasLength(2));
  });

  testWidgets('mute and stop do not wait on an in-flight heartbeat', (
    tester,
  ) async {
    await mic.check();
    await mic.start();
    bridge.pendingRenew = Completer<bool>();
    await tester.pump(const Duration(milliseconds: 520));
    feed = _feed(muted: true, epoch: 1);
    mic.reconcile();
    await mic.stop();
    expect(bridge.calls, [
      'start:false',
      'renew:false',
      'renew:true',
      'stop:true',
    ]);
    bridge.pendingRenew!.complete(false);
    await tester.pump();
    expect(mic.idle, isTrue);
    expect(mic.message, isNull);
    expect(mic.device, MicrophoneDevice.ready);
  });

  testWidgets('safe route replacement resumes the same active track only', (
    tester,
  ) async {
    await mic.check();
    await mic.start();
    bridge.failure = MicrophoneDevice.changed;
    bridge.renewOk = false;
    await tester.pump(const Duration(milliseconds: 510));
    expect(mic.idle, isTrue);
    bridge.renewOk = true;
    await tester.pump(const Duration(milliseconds: 460));
    expect(mic.phase, MicrophonePhase.live);
    bridge.renewOk = false;
    await tester.pump(const Duration(milliseconds: 510));
    await mic.stop();
    await tester.pump(const Duration(milliseconds: 460));
    expect(mic.idle, isTrue);
  });

  testWidgets('default device changed: stop and require a manual retry', (
    tester,
  ) async {
    await mic.check();
    bridge.failure = MicrophoneDevice.defaultOutput;
    await mic.start();
    bridge.renewOk = false;
    await tester.pump(const Duration(milliseconds: 550));
    expect(bridge.calls, ['start:false', 'renew:false', 'stop:false']);
    expect(mic.idle, isTrue);
    expect(mic.device, MicrophoneDevice.defaultOutput);
    await mic.start();
    expect(bridge.calls, hasLength(3));
    await mic.check();
    expect(bridge.calls, hasLength(3));
  });

  testWidgets('device recovery permits an explicit retry in the same session', (
    tester,
  ) async {
    await mic.check();
    bridge.failure = MicrophoneDevice.changed;
    bridge.startOk = false;
    await mic.start();
    expect(mic.device, MicrophoneDevice.changed);
    bridge.startOk = true;
    await mic.check();
    expect(mic.idle, isTrue);
    expect(bridge.calls, ['start:false', 'stop:false']);
    await mic.start();
    await tester.pump(const Duration(milliseconds: 520));
    expect(mic.phase, MicrophonePhase.live);
    expect(bridge.calls.last, 'renew:false');
    await mic.stop();
  });

  testWidgets(
    'native start failure shows its precise cause and no active state',
    (tester) async {
      await mic.check();
      bridge.startOk = false;
      await mic.start();
      expect(mic.device, MicrophoneDevice.busy);
      expect(mic.active, isFalse);
      expect(bridge.calls.last, 'stop:false');
    },
  );

  testWidgets(
    'the approved endpoint can be started and stopped on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 630);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await mic.check();
      Future<void> show({bool? grant, bool monitor = false}) =>
          tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: mic,
                    builder: (_, _) => MicrophoneCard(
                      microphone: mic,
                      allowed: grant,
                      ready: true,
                      monitoring: monitor,
                    ),
                  ),
                ),
              ),
            ),
          );
      await show();
      expect(find.text('开启虚拟麦克风'), findsNothing);
      await tester.tap(find.text('查看安装步骤'));
      await tester.pumpAndSettle();
      expect(find.text('打开 VB-Audio 官网'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      await show(grant: false);
      expect(find.text('开启虚拟麦克风'), findsNothing);
      await show(grant: true, monitor: true);
      expect(find.text('开启虚拟麦克风'), findsNothing);
      await show(grant: true);
      await tester.tap(find.text('开启虚拟麦克风'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('CABLE Output'), findsOneWidget);
      feed = _feed(muted: true, epoch: 1);
      mic.reconcile();
      await tester.pump();
      expect(find.textContaining('手机已静音'), findsOneWidget);
      await tester.tap(find.text('关闭虚拟麦克风'));
      await tester.pumpAndSettle();
      expect(bridge.calls.last, 'stop:true');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'audio processing defaults on, system output stays separately opt-in',
    (tester) async {
      bool grant = false, noise = true, echo = true, gain = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, update) => PhoneMicrophoneOptions(
                  grant: grant,
                  noise: noise,
                  echo: echo,
                  gain: gain,
                  onGrant: (v) => update(() => grant = v),
                  onProcessing: (n, e, g) => update(() {
                    noise = n;
                    echo = e;
                    gain = g;
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await tester.tap(find.text('声音处理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('回声消除'));
      await tester.pumpAndSettle();
      expect([noise, echo, gain, grant], [true, false, true, false]);
      await tester.tap(find.text('允许用作电脑麦克风'));
      await tester.pumpAndSettle();
      expect(grant, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stock Windows plugin can decline the startup probe without starting audio',
    (tester) async {
      const plugin = MethodChannel('FlutterWebRTC.Method');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(plugin, (call) async {
        calls.add(call);
        throw MissingPluginException();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
      final microphone = WindowsMicrophone(() => null);
      addTearDown(microphone.dispose);
      await microphone.check();
      expect(calls.single.method, 'easylinkAudioStatus');
      expect(calls.single.arguments, <String, bool>{});
      expect(microphone.device, MicrophoneDevice.bridgeMissing);
      expect(microphone.idle, isTrue);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MicrophoneCard(microphone: microphone)),
        ),
      );
      expect(find.text('缺少插件'), findsOneWidget);
      expect(find.textContaining('未加载易连音频插件'), findsOneWidget);
      expect(find.text('打开声音设置'), findsNothing);
      expect(find.text('查看安装步骤'), findsNothing);
      expect(find.text('安装虚拟麦克风'), findsNothing);

      messenger.setMockMethodCallHandler(plugin, (call) async {
        throw PlatformException(code: 'device_error');
      });
      await microphone.check();
      expect(microphone.device, MicrophoneDevice.unavailable);
    },
  );

  testWidgets(
    'the native protocol carries no device selector or speaker command',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const plugin = MethodChannel('FlutterWebRTC.Method');
      final actions = <String>[];
      messenger.setMockMethodCallHandler(plugin, (call) async {
        if (call.method == 'easylinkAudioStatus') {
          final args = call.arguments as Map;
          if (args.isEmpty) return 'ready';
          expect(args, {'last': true});
          return 'format';
        }
        expect(call.method, 'easylinkOutput');
        final args = call.arguments as Map;
        expect(args, {
          'action': args['action'],
          'kind': 'audio',
          'track': 'mic-a',
          'connection': 'pc-a',
          'confirmed': args['action'] == 'start',
          'muted': args['action'] == 'renew',
        });
        actions.add(args['action'] as String);
        return true;
      });
      const platform = MicrophonePlatform();
      expect(await platform.status(), MicrophoneDevice.ready);
      expect(await platform.status(last: true), MicrophoneDevice.format);
      for (final action in ['start', 'renew', 'stop']) {
        expect(
          await platform.command(action, _feed(muted: action == 'renew')),
          isTrue,
        );
      }
      expect(actions, ['start', 'renew', 'stop']);
    },
  );
}
