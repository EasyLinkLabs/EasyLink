import 'dart:async';

import 'package:easylink/media_call.dart';
import 'package:easylink/media_session.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _pc = 'FlutterWebRTC/peerConnectionEventpc-1';
const _texture = 'FlutterWebRTC/Texture3';
const _track = {
  'kind': 'video',
  'label': 'Camera',
  'id': 'video-1',
  'enabled': true,
};
const _audio = {
  'kind': 'audio',
  'label': 'Microphone',
  'id': 'audio-1',
  'enabled': true,
};
const _rtp = {
  'encodings': [],
  'codecs': [],
  'headerExtensions': [],
  'rtcp': {'reducedSize': true},
};
const _receiver = {'track': _track, 'receiverId': 'rx', 'rtpParameters': _rtp};
const _offer =
    'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly\r\n'
    'a=candidate:123 1 udp 21139 192.168.0.10 58001 typ host\r\n';
const _request = {
  'type': 'request',
  'camera': true,
  'microphone': false,
  'cameraControls': 1,
  'outputCamera': true,
};

// Simulate only native WebRTC channels. Real Dart plugin objects parse track
// IDs, emit events, start/stop hardware and drive the session under test.
class _Call {
  _Call(
    this.tester, {
    this.phone = false,
    this.audio = false,
    this.camera = true,
  }) {
    for (final channel in const [_pc, _texture, 'FlutterWebRTC.Event']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (_) async => null,
      );
    }
    messenger.setMockMethodCallHandler(
      const MethodChannel('FlutterWebRTC.Method'),
      _handle,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('EasyLink.AudioOutput'),
      (call) {
        macAudioCalls.add(call.method);
        return _handle(call);
      },
    );
    addTearDown(() async {
      session.dispose();
      if (!input.isClosed) await input.close();
    });
  }

  final WidgetTester tester;
  final bool phone;
  final bool audio;
  final bool camera;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final input = StreamController<SignalMessage>();
  final sent = <SignalMessage>[];
  final calls = <MethodCall>[];
  final macAudioCalls = <String>[];
  var disconnected = 0;
  var front = true;
  Object? isolation = true;
  bool monitorAllowed = true;
  Completer<bool>? confirmSilent;
  Completer<void>? detach;
  int? frames;
  String get offer {
    if (!camera) return _offer.replaceFirst('video', 'audio');
    return audio
        ? '${_offer}m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendonly\r\n'
        : _offer;
  }

  String get answer => offer.replaceAll('sendonly', 'recvonly');

  late final session = PreviewSession(
    phone: phone,
    remoteAlias: 'Partner',
    checkCode: '0123 4567 89AB · 7963',
    messages: input.stream,
    send: (m) async => sent.add(m),
    disconnect: () async {
      disconnected++;
    },
  );

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'getUserMedia':
        return {
          'streamId': 'local',
          'videoTracks': [if (camera) _track],
          'audioTracks': [if (audio) _audio],
        };
      case 'easylinkIsolatedAudio':
        return isolation;
      case 'easylinkMonitorAudio':
        if (call.arguments['enabled'] == true) return monitorAllowed;
        return confirmSilent?.future ?? true;
      case 'rtpSenderReplaceTrack':
        if (call.arguments['trackId'] == '') await detach?.future;
        return null;
      case 'createPeerConnection':
        return {'peerConnectionId': 'pc-1'};
      case 'createVideoRenderer':
        return {'textureId': 3};
      case 'mediaStreamTrackSwitchCamera':
        return front = !front;
      case 'mediaStreamTrackHasTorch':
        return !front;
      case 'addTransceiver':
        final track = call.arguments['trackId'] == _audio['id']
            ? _audio
            : _track;
        return {
          'direction': 'sendonly',
          'sender': {
            'senderId': 'tx-${track['id']}',
            'track': track,
            'ownsTrack': false,
            'rtpParameters': _rtp,
          },
          'receiver': _receiver,
        };
      case 'rtpSenderSetParameters':
        return {'result': true};
      case 'createOffer':
      case 'createAnswer':
      case 'getLocalDescription':
        return {
          'type': phone ? 'offer' : 'answer',
          'sdp': phone ? offer : answer,
        };
      case 'getStats':
        return {
          'stats': [
            if (frames != null)
              {
                'id': 'rtp',
                'type': 'inbound-rtp',
                'timestamp': 0,
                'values': {'kind': 'video', 'framesDecoded': frames},
              },
          ],
        };
    }
    return null;
  }

  Future<void> emit(SignalMessage map, {String channel = _pc}) async {
    await messenger.handlePlatformMessage(
      channel,
      const StandardMethodCodec().encodeSuccessEnvelope(map),
      null,
    );
    await tester.pump();
  }

  Future<void> receive(SignalMessage map) async {
    input.add(map);
    await tester.pump();
  }

  Future<void> live({
    bool grant = true,
    bool micOutput = false,
    Object? finalGrant = true,
    bool legacy = false,
  }) async {
    final s = session;
    final approval = {
      'type': 'approved',
      if (camera) 'cameraControls': 1,
      if (micOutput && !legacy) 'microphoneControls': 1,
    };
    if (phone) {
      s.request(
        (camera: camera, microphone: audio),
        outputCamera: grant,
        outputMicrophone: micOutput,
        echoCancellation: false,
        autoGainControl: false,
        fullHd: true,
      );
      await receive(approval);
      expect(calls, isEmpty);
      unawaited(s.startSharing());
      await tester.pump();
    } else {
      await receive({
        ..._request,
        'camera': camera,
        'microphone': audio,
        'outputCamera': grant,
        if (micOutput) ...{
          'requestMicrophoneOutput': true,
          'microphoneControls': 1,
        },
      });
      s.approve();
      expect(sent.single, approval);
      await receive({
        'type': 'offer',
        'sdp': offer,
        'outputMicrophone': ?finalGrant,
      });
    }
    expect(s.phase, PreviewPhase.connecting);
    await emit({'event': 'iceGatheringState', 'state': 'complete'});
    expect(sent.last['type'], phone ? 'offer' : 'answer');
    if (phone) {
      await receive({'type': 'answer', 'sdp': answer});
    } else if (camera) {
      await emit({
        'event': 'onTrack',
        'track': _track,
        'receiver': _receiver,
        'streams': [
          {
            'streamId': 'remote',
            'ownerTag': 'untrusted-stream-id',
            'videoTracks': [_track],
            'audioTracks': [],
          },
        ],
      });
      expect(s.rtc!.connectionId, 'pc-1');
      expect(s.rtc!.receivedVideo!.id, 'video-1');
      expect(calls.map((c) => c.method), isNot(contains('getUserMedia')));
    }
    if (!phone && audio) await audioTrack();
    expect(s.canOutputCamera, isFalse);
    expect(s.canOutputMicrophone, isFalse);
    await emit({'event': 'peerConnectionState', 'state': 'connected'});
    expect(s.active, isTrue);
    expect(s.canOutputCamera, isFalse);
    if (camera) {
      await emit({'event': 'didFirstFrameRendered'}, channel: _texture);
    }
    expect(s.canOutputCamera, !phone && grant && camera);
  }

  Future<void> audioTrack() => emit({
    'event': 'onTrack',
    'track': _audio,
    'receiver': {..._receiver, 'track': _audio, 'receiverId': 'rx-audio'},
    'streams': [],
  });

  Future<void> finish() async {
    session.end();
    // EventChannel subscription cancellation completes outside the fake clock.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(session.canOutputCamera, isFalse);
    expect(session.canOutputMicrophone, isFalse);
    expect(disconnected, 1);
    final methods = calls.map((c) => c.method);
    expect(methods, contains('peerConnectionDispose'));
    if (camera) expect(methods, contains('videoRendererDispose'));
    if (phone) {
      expect(methods, contains('trackDispose'));
      expect(methods, contains('streamDispose'));
    }
    expect(tester.takeException(), isNull);
  }
}

void main() {
  const desktops = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });

  testWidgets('Phone controls change the live track, not the whole call', (
    tester,
  ) async {
    final call = _Call(tester, phone: true, audio: true);
    await call.live(micOutput: true);
    final s = call.session;
    final elapsed = Stopwatch()..start();
    final requested = <bool>[];
    var more = 0, minimized = 0;
    double? zoom;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: s,
            builder: (_, _) => !s.active
                ? const SizedBox()
                : PhoneCall(
                    tracks: MediaTracks(s),
                    clock: elapsed,
                    onMore: () => more++,
                    onMinimize: () => minimized++,
                    onLens: (session, {x, y, factor}) {
                      expect(session, same(s));
                      zoom = factor;
                    },
                    onHangUp: s.end,
                    onAdd: requested.add,
                  ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pump();
    }

    await tap('1×');
    await tap('1.5×');
    expect(zoom, 1.5);
    await tap('翻转');
    expect(s.rtc!.front, isFalse);
    await tap('静音');
    expect(s.muted, isTrue);
    expect(call.sent.last, {'type': 'mute', 'value': true});
    await tap('关视频');
    expect(s.active && s.microphone && s.muted, isTrue);
    expect(s.camera, isFalse);
    expect(call.sent.last, {'type': 'off', 'kind': 'video'});
    await tester.pump();
    expect(find.byType(MicrophoneLevel), findsOneWidget);
    expect(find.text('翻转'), findsNothing);
    await tap('取消静音');
    expect(s.muted, isFalse);
    await tap('开视频');
    expect(requested, [true]);
    expect(s.camera, isFalse);
    await tap('更多');
    expect(more, 1);
    await tester.tap(find.byTooltip('收起音视频'));
    expect(minimized, 1);
    expect(call.disconnected, 0);
    await tap('挂断');
    await call.finish();
  });

  testWidgets('Cancel a second source without ending or unmuting the first', (
    tester,
  ) async {
    final call = _Call(tester, phone: true, audio: true, camera: false);
    await call.live(micOutput: true);
    final s = call.session;
    await s.toggleMute();
    final incoming = StreamController<SignalMessage>();
    final extra = PreviewSession(
      phone: true,
      remoteAlias: s.remoteAlias,
      checkCode: s.checkCode,
      messages: incoming.stream,
      send: (_) async {},
      disconnect: incoming.close,
    )..request((camera: true, microphone: false));
    addTearDown(extra.dispose);
    final tracks = MediaTracks(s, extra);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 300);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: PhoneCall(
            tracks: tracks,
            clock: Stopwatch(),
            onAdd: (_) => fail('only one pending request is allowed'),
            onMore: () {},
            onLens: (_, {x, y, factor}) {},
            onHangUp: s.end,
          ),
        ),
      ),
    );
    await tester.tap(find.text('开视频'));
    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(extra.ended, isTrue);
    expect(tracks.pending, isNull);
    expect(s.active && s.muted, isTrue);
    expect(call.disconnected, 0);
    await tester.pumpWidget(const SizedBox());
    await call.finish();
  });

  testWidgets(
    'Desktop can shrink, expand and fall back to the microphone',
    (tester) async {
      final call = _Call(tester, audio: true);
      await call.live(micOutput: true);
      final s = call.session;
      var devices = 0, mutes = 0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(850, 540);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: s,
              builder: (_, _) => !s.active
                  ? const SizedBox()
                  : DesktopCall(
                      tracks: MediaTracks(s),
                      clock: Stopwatch(),
                      onDevices: () => devices++,
                      onMute: () => mutes++,
                      onHangUp: s.end,
                      outputs: [
                        if (s.camera) const Text('camera output'),
                        if (s.microphone) const Text('microphone output'),
                      ],
                    ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('会议设备'));
      expect(devices, 1);
      await tester.tap(find.byTooltip('放大预览'));
      await tester.pump();
      expect(find.text('会议输出'), findsNothing);
      await tester.tap(find.text('静音'));
      expect(mutes, 1);
      expect(s.muted, isFalse);
      await call.receive({'type': 'off', 'kind': 'video'});
      expect(find.text('会议输出'), findsOneWidget);
      expect(find.text('microphone output'), findsOneWidget);
      expect(find.byType(MicrophoneLevel), findsOneWidget);
      tester.view.physicalSize = const Size(480, 380);
      await tester.pump();
      expect(find.text('断开连接').hitTestable(), findsOneWidget);
      expect(s.active && s.microphone, isTrue);
      expect(call.disconnected, 0);
      await tester.tap(find.text('断开连接'));
      await tester.pump();
      await call.finish();
    },
    variant: desktops,
  );

  testWidgets('closing the Android microphone signals before native disposal', (
    tester,
  ) async {
    final call = _Call(tester, phone: true, audio: true);
    await call.live(micOutput: true);
    final s = call.session;
    call.detach = Completer<void>();
    final stopping = s.stopOne(video: false);
    await tester.pump();
    expect(call.sent.last, {'type': 'off', 'kind': 'audio'});
    expect(s.microphone || s.allowMicrophone, isFalse);
    expect(s.active && s.camera && s.allowCamera, isTrue);
    call.detach!.complete();
    await stopping;
    await call.finish();
  });

  testWidgets(
    'revocation immediately closes only the phone microphone during video',
    (tester) async {
      final call = _Call(tester, phone: true, audio: true);
      await call.live(micOutput: true);
      final s = call.session;
      final video = s.rtc!.renderer;
      call.detach = Completer<void>();
      final stopping = s.revokeMicrophoneOutput();
      expect(s.allowMicrophone || s.microphone, isFalse);
      await tester.pump();
      expect(call.sent.last, {'type': 'off', 'kind': 'audio'});
      expect(
        call.calls
            .singleWhere((c) => c.method == 'trackDispose')
            .arguments['trackId'],
        'audio-1',
      );
      expect(s.active && s.camera && s.allowCamera, isTrue);
      expect(s.rtc!.renderer, same(video));
      call.detach!.complete();
      await stopping;
      await s.toggleMute();
      expect(call.sent.last, {'type': 'off', 'kind': 'audio'});
      expect(call.disconnected, 0);
      await call.finish();
    },
  );

  testWidgets(
    'revoking during a native mute cannot be blocked by a busy device',
    (tester) async {
      final call = _Call(tester, phone: true, audio: true);
      await call.live(micOutput: true);
      final s = call.session;
      call.detach = Completer<void>();
      final muting = s.toggleMute();
      await tester.pump();
      expect(s.busy, isTrue);
      await s.revokeMicrophoneOutput();
      expect(s.allowMicrophone || s.microphone || s.allowCamera, isFalse);
      expect(s.ended, isTrue);
      expect(call.disconnected, 1);
      call.detach!.complete();
      await muting;
      await call.finish();
    },
  );

  testWidgets('failed initial playout isolation denies output', (tester) async {
    final call = _Call(tester, audio: true, camera: false)
      ..confirmSilent = Completer<bool>();
    await call.live(micOutput: true);
    expect(call.session.canOutputMicrophone, isFalse);
    call.confirmSilent!.complete(false);
    await tester.pump();
    expect(call.session.ended, isTrue);
    await call.finish();
  }, variant: desktops);

  for (final legacy in [true, false]) {
    testWidgets(
      'Android uses selected processing, never grants legacy peers (legacy=$legacy)',
      (tester) async {
        final call = _Call(tester, phone: true, camera: false, audio: true);
        await call.live(micOutput: true, legacy: legacy);
        final s = call.session;
        expect(call.sent.first.containsKey('outputMicrophone'), isFalse);
        expect(call.sent.last['outputMicrophone'], legacy ? isNull : isTrue);
        expect(s.allowMicrophone, !legacy);
        final capture = call.calls.singleWhere(
          (c) => c.method == 'getUserMedia',
        );
        expect(capture.arguments['constraints'], {
          'video': false,
          'audio': {
            'mandatory': {
              'googEchoCancellation': false,
              'googAutoGainControl': false,
              'googNoiseSuppression': true,
            },
          },
        });
        call.detach = Completer<void>();
        final muting = s.toggleMute();
        await tester.pump();
        expect(s.muted, isTrue);
        expect(call.sent.last, {'type': 'mute', 'value': true});
        call.detach!.complete();
        await muting;
        await s.toggleMute();
        expect(call.sent.last, {'type': 'mute', 'value': false});
        await s.revokeMicrophoneOutput();
        expect(s.allowMicrophone, isFalse);
        expect(s.active, legacy);
        expect(s.microphone, legacy);
        expect(call.disconnected, legacy ? 0 : 1);
        await call.finish();
      },
    );
  }

  testWidgets(
    'mic-only authorization requires real isolated track and silence acknowledgement',
    (tester) async {
      final call = _Call(tester, camera: false, audio: true)
        ..confirmSilent = Completer<bool>();
      await call.live(micOutput: true);
      final s = call.session;
      final rtc = s.rtc!;
      expect(s.canOutputMicrophone, isFalse);
      expect(rtc.isolatedAudio, isFalse);
      expect(
        call.calls
            .singleWhere((c) => c.method == 'easylinkIsolatedAudio')
            .arguments,
        defaultTargetPlatform == TargetPlatform.windows
            ? <String, bool>{}
            : null,
      );
      expect(
        call.macAudioCalls,
        defaultTargetPlatform == TargetPlatform.macOS
            ? ['easylinkIsolatedAudio', 'easylinkMonitorAudio']
            : isEmpty,
      );
      expect(call.calls.last.arguments, {
        'connection': 'pc-1',
        'track': 'audio-1',
        'enabled': false,
      });
      call.confirmSilent!.complete(true);
      await tester.pump();
      expect(s.canOutputMicrophone, isTrue);
      expect(s.canOutputCamera, isFalse);
      expect(rtc.audioConnectionId, 'pc-1');
      expect(rtc.connectionId, isNull);
      expect(rtc.receivedAudio!.enabled, isTrue);
      await call.receive({'type': 'mute', 'value': true});
      expect(s.muted && s.canOutputMicrophone, isTrue);
      expect(s.muteEpoch, 1);
      await call.receive({'type': 'mute', 'value': false});
      expect(s.muted, isFalse);
      expect(s.canOutputMicrophone, isTrue);
      expect(
        call.calls.map((c) => c.method),
        isNot(contains('mediaStreamTrackSetEnable')),
      );
      rtc.receivedAudio!.onEnded!();
      expect(s.ended, isTrue);
      expect(rtc.receivedAudio, isNull);
      await call.finish();
    },
    variant: desktops,
  );

  for (final withVideo in [true, false]) {
    testWidgets(
      'remote audio revoke also stops monitoring (camera=$withVideo)',
      (tester) async {
        final call = _Call(tester, camera: withVideo, audio: true);
        await call.live(micOutput: true);
        final s = call.session;
        final rtc = s.rtc!;
        await s.setMonitor(true);
        expect(s.monitor, isTrue);
        await call.receive({'type': 'revoke', 'kind': 'audio'});
        expect(
          s.microphone || s.allowMicrophone || s.canOutputMicrophone,
          isFalse,
        );
        expect(s.monitor, isFalse);
        expect(rtc.receivedAudio, isNull);
        expect(s.active && s.canOutputCamera, withVideo);
        expect(s.ended, !withVideo);
        await call.finish();
      },
      variant: desktops,
    );
  }

  testWidgets(
    'mute silences monitor, restoration renews, output waits for native silence',
    (tester) async {
      final call = _Call(tester, audio: true);
      await call.live(micOutput: true);
      final s = call.session;
      expect(s.canOutputMicrophone && s.canOutputCamera, isTrue);
      await s.setMonitor(true);
      expect(s.canOutputMicrophone, isFalse);
      expect(s.monitor && s.canOutputCamera, isTrue);
      await call.receive({'type': 'mute', 'value': true});
      expect(s.monitor, isTrue);
      expect(call.calls.last.arguments['enabled'], isFalse);
      await call.receive({'type': 'mute', 'value': false});
      expect(call.calls.last.arguments['enabled'], isTrue);
      call.confirmSilent = Completer<bool>();
      final silenced = s.setMonitor(false);
      await tester.pump();
      expect(s.monitorBusy && s.monitor, isTrue);
      expect(s.canOutputMicrophone, isFalse);
      call.confirmSilent!.complete(true);
      await silenced;
      expect(s.monitorBusy || s.monitor, isFalse);
      expect(s.canOutputMicrophone, isTrue);
      await s.setMonitor(true);
      call.monitorAllowed = false;
      await tester.pump(const Duration(milliseconds: 500));
      expect(s.monitor, isFalse);
      expect(s.monitorError, isNotNull);
      expect(s.canOutputMicrophone, isTrue);
      await call.receive({'type': 'off', 'kind': 'audio'});
      expect(s.allowMicrophone || s.canOutputMicrophone, isFalse);
      expect(s.rtc!.receivedAudio, isNull);
      expect(s.canOutputCamera, isTrue);
      await call.finish();
    },
    variant: desktops,
  );

  testWidgets('duplicate audio track immediately invalidates the call', (
    tester,
  ) async {
    final call = _Call(tester, camera: false, audio: true);
    await call.live(micOutput: true);
    expect(call.session.canOutputMicrophone, isTrue);
    await call.audioTrack();
    expect(call.session.ended, isTrue);
    await call.finish();
  }, variant: desktops);

  for (final grant in [false, null, 'true', true]) {
    testWidgets(
      'no microphone output on missing, invalid or unsolicited grant ($grant)',
      (tester) async {
        final call = _Call(tester, camera: false, audio: true);
        await call.live(micOutput: grant != true, finalGrant: grant);
        expect(call.session.allowMicrophone, isFalse);
        expect(call.session.canOutputMicrophone, isFalse);
        await call.finish();
      },
      variant: desktops,
    );
  }

  testWidgets(
    'unsupported plugin keeps audio track disabled and cannot output',
    (tester) async {
      final call = _Call(tester, audio: true, camera: false)
        ..isolation = 'true';
      await call.live(micOutput: true);
      final s = call.session;
      expect(s.rtc!.receivedAudio!.enabled, isFalse);
      expect(s.canOutputMicrophone, isFalse);
      await s.setMonitor(true);
      expect(s.canOutputMicrophone, isFalse);
      expect(s.rtc!.receivedAudio!.enabled, isTrue);
      expect(
        call.calls.map((c) => c.method),
        isNot(contains('easylinkMonitorAudio')),
      );
      await call.finish();
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('only phone controls mirror and torch, revoke is one way', (
    tester,
  ) async {
    final call = _Call(tester, phone: true);
    await call.live();
    final session = call.session;
    final engine = session.rtc!;
    expect(call.sent.first, {..._request, 'fullHd': true});
    expect(engine.receivedVideo, isNull);
    expect(engine.connectionId, isNull);
    expect(engine.hasTorch, isFalse);
    final parameters = call.calls.singleWhere(
      (c) => c.method == 'rtpSenderSetParameters',
    );
    expect(
      parameters.arguments['parameters']['degradationPreference'],
      'maintain-framerate',
    );
    await session.toggleMirror();
    expect(call.sent.last, {'type': 'mirror', 'value': true});
    expect(session.mirror, isTrue);
    await session.switchCamera();
    expect(engine.front, isFalse);
    expect(engine.hasTorch, isTrue);
    await session.toggleTorch();
    expect(engine.torch, isTrue);
    await session.switchCamera();
    expect(engine.torch, isFalse);
    expect(engine.hasTorch, isFalse);
    await session.revokeCameraOutput();
    expect(call.sent.last, {'type': 'revoke', 'kind': 'video'});
    expect(session.allowCamera, isFalse);
    expect(session.active, isTrue);
    await session.switchCamera();
    await session.toggleTorch();
    await call.finish();
    expect(
      call.calls
          .where((c) => c.method == 'mediaStreamTrackSetTorch')
          .map((c) => c.arguments['torch']),
      [true, false, true, false],
    );
  });

  for (final grant in [false, true]) {
    testWidgets(
      'desktop honors mirror, cannot upgrade after revoke (grant=$grant)',
      (tester) async {
        final call = _Call(tester);
        await call.live(grant: grant);
        final s = call.session;
        await s.toggleMirror();
        expect(s.mirror, isFalse);
        await call.receive({'type': 'mirror', 'value': true});
        expect(s.mirror, isTrue);
        expect(s.canOutputCamera, grant);
        await call.receive({'type': 'revoke', 'kind': 'video'});
        expect(s.canOutputCamera, isFalse);
        await call.receive({
          'type': 'mirror',
          'value': false,
          'outputCamera': true,
        });
        expect(s.canOutputCamera, isFalse);
        expect(s.active, isTrue);
        await call.receive(_request);
        expect(s.ended, isTrue);
        await call.finish();
      },
    );
  }

  testWidgets('camera off releases renderer while microphone stays paired', (
    tester,
  ) async {
    final call = _Call(tester, audio: true);
    await call.live();
    final s = call.session;
    await call.receive({'type': 'off', 'kind': 'video'});
    expect(s.active && s.microphone, isTrue);
    expect(s.allowCamera || s.canOutputCamera, isFalse);
    expect(s.rtc!.receivedVideo, isNull);
    expect(s.rtc!.renderer, isNull);
    await call.receive({'type': 'mirror', 'value': true});
    expect(s.ended, isTrue);
    await call.finish();
  });

  for (final reason in ['ice', 'socket', 'heartbeat', 'stall']) {
    testWidgets('release output on $reason loss', (tester) async {
      final call = _Call(tester);
      await call.live();
      final rtc = call.session.rtc!;
      switch (reason) {
        case 'ice':
          await call.emit({
            'event': 'iceConnectionState',
            'state': 'disconnected',
          });
        case 'socket':
          unawaited(call.input.close());
          await tester.pump();
        case 'heartbeat':
          await tester.pump(const Duration(seconds: 4));
        case 'stall':
          call.frames = 10;
          for (var i = 0; i < 8 && call.session.active; i++) {
            await call.receive({'type': 'heartbeat'});
            await tester.pump(const Duration(seconds: 1));
          }
      }
      expect(call.session.ended, isTrue);
      expect(rtc.receivedVideo, isNull);
      expect(rtc.connectionId, isNull);
      expect(call.session.canOutputCamera, isFalse);
      await call.finish();
    });
  }
}
