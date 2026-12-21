import 'dart:async';

import 'package:easylink/media_session.dart';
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
  _Call(this.tester, {this.phone = false, this.audio = false}) {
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
    addTearDown(() async {
      session.dispose();
      if (!input.isClosed) await input.close();
    });
  }

  final WidgetTester tester;
  final bool phone;
  final bool audio;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final input = StreamController<SignalMessage>();
  final sent = <SignalMessage>[];
  final calls = <MethodCall>[];
  var disconnected = 0;
  var front = true;
  int? frames;
  String get offer => audio
      ? '${_offer}m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendonly\r\n'
      : _offer;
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
          'videoTracks': [_track],
        };
      case 'createPeerConnection':
        return {'peerConnectionId': 'pc-1'};
      case 'createVideoRenderer':
        return {'textureId': 3};
      case 'mediaStreamTrackSwitchCamera':
        return front = !front;
      case 'mediaStreamTrackHasTorch':
        return !front;
      case 'addTransceiver':
        return {
          'direction': 'sendonly',
          'sender': {
            'senderId': 'tx',
            'track': _track,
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

  Future<void> live({bool grant = true}) async {
    final s = session;
    if (phone) {
      s.request(
        (camera: true, microphone: false),
        outputCamera: grant,
        fullHd: true,
      );
      await receive({'type': 'approved', 'cameraControls': 1});
      expect(calls, isEmpty);
      unawaited(s.startSharing());
      await tester.pump();
    } else {
      await receive({..._request, 'microphone': audio, 'outputCamera': grant});
      s.approve();
      expect(sent.single, {'type': 'approved', 'cameraControls': 1});
      await receive({'type': 'offer', 'sdp': offer});
    }
    expect(s.phase, PreviewPhase.connecting);
    await emit({'event': 'iceGatheringState', 'state': 'complete'});
    expect(sent.last['type'], phone ? 'offer' : 'answer');
    if (phone) {
      await receive({'type': 'answer', 'sdp': answer});
    } else {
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
    expect(s.canOutputCamera, isFalse);
    await emit({'event': 'peerConnectionState', 'state': 'connected'});
    expect(s.active, isTrue);
    expect(s.canOutputCamera, isFalse);
    await emit({'event': 'didFirstFrameRendered'}, channel: _texture);
    expect(s.canOutputCamera, !phone && grant);
  }

  Future<void> finish() async {
    session.end();
    // EventChannel subscription cancellation completes outside the fake clock.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(session.canOutputCamera, isFalse);
    expect(disconnected, 1);
    final methods = calls.map((c) => c.method);
    expect(methods, contains('peerConnectionDispose'));
    expect(methods, contains('videoRendererDispose'));
    if (phone) {
      expect(methods, contains('trackDispose'));
      expect(methods, contains('streamDispose'));
    }
    expect(tester.takeException(), isNull);
  }
}

void main() {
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
