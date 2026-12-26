import 'dart:async';

import 'package:easylink/media.dart';
import 'package:easylink/media_rtc.dart';
import 'package:easylink/media_session.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

const mic = (camera: false, microphone: true);
const camera = (camera: true, microphone: false);
const both = (camera: true, microphone: true);

class _Endpoint {
  final input = StreamController<SignalMessage>();
  final sent = <SignalMessage>[];
  var disconnected = 0;
  late PreviewSession session;

  _Endpoint({required bool phone}) {
    session = PreviewSession(
      phone: phone,
      remoteAlias: phone ? '工作电脑' : '安卓手机',
      checkCode: '0123 4567 89AB · 7963',
      messages: input.stream,
      send: (message) async => sent.add(message),
      disconnect: () async {
        disconnected++;
      },
    );
    addTearDown(() async {
      session.dispose();
      await input.close();
    });
  }

  Future<void> receive(SignalMessage message) async {
    input.add(message);
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('a hot phone caps video and recovery is gradual', () {
    final budget = VideoBudget(5000000);
    expect(budget.observe(25, hot: true), 800000);
    for (var i = 0; i < 11; i++) {
      expect(budget.observe(25), isNull);
    }
    expect(budget.observe(25), 1200000);
  });
  test('packet loss uses comparable snapshots and resets on discontinuity', () {
    final w = LossWindow();
    StatsReport r(int received, int lost) => StatsReport(
      'rx',
      'inbound-rtp',
      1,
      {'packetsReceived': received, 'packetsLost': lost},
    );
    w.update([r(1, 0)]);
    expect(w.percent, isNull);
    w.update([r(99, 2)]);
    expect(w.percent, 2);
    w.update([r(0, 0)]);
    expect(w.percent, isNull);
    w.update([]);
    w.update([r(1, 1)]);
    expect(w.percent, isNull);
    expect(
      captureConstraints(camera, lowBandwidth: true)['video']['frameRate'],
      15,
    );
  });
  test(
    'request only selected sensors, including microphone with no camera',
    () {
      expect(captureConstraints(mic), {
        'audio': {
          'mandatory': {
            'googNoiseSuppression': true,
            'googEchoCancellation': true,
            'googAutoGainControl': true,
          },
        },
        'video': false,
      });
      expect(
        captureConstraints(
          mic,
          noiseSuppression: false,
          echoCancellation: true,
          autoGainControl: false,
        )['audio'],
        {
          'mandatory': {
            'googNoiseSuppression': false,
            'googEchoCancellation': true,
            'googAutoGainControl': false,
          },
        },
      );
      expect(captureConstraints(mic, fullHd: true)['video'], false);
      expect(captureConstraints(camera, fullHd: true)['video'], {
        'width': 1920,
        'height': 1080,
        'frameRate': 30,
        'facingMode': 'user',
      });
      expect(captureConstraints(camera)['audio'], false);
      expect(captureConstraints(both)['video'], {
        'width': 1280,
        'height': 720,
        'frameRate': 24,
        'facingMode': 'user',
      });
    },
  );

  test(
    'legacy request or forged approval never grants microphone output',
    () async {
      for (final fields in <SignalMessage>[
        {'outputMicrophone': true},
        {'requestMicrophoneOutput': true},
        {'requestMicrophoneOutput': 1, 'microphoneControls': 1},
        {'requestMicrophoneOutput': true, 'microphoneControls': '1'},
        {'requestMicrophoneOutput': true, 'microphoneControls': true},
      ]) {
        final desktop = _Endpoint(phone: false);
        await desktop.receive({
          'type': 'request',
          'camera': false,
          'microphone': true,
          ...fields,
        });
        expect(desktop.session.allowMicrophone, isFalse);
        desktop.session.approve();
        expect(desktop.sent.single, {'type': 'approved'});
      }
      final phone = _Endpoint(phone: true);
      phone.session.request(mic, outputMicrophone: true);
      expect(phone.sent.single, {
        'type': 'request',
        'camera': false,
        'microphone': true,
        'requestMicrophoneOutput': true,
        'microphoneControls': 1,
      });
      await phone.receive({'type': 'approved', 'outputMicrophone': true});
      expect(phone.session.phase, PreviewPhase.ready);
      expect(phone.session.allowMicrophone, isFalse);
      final preview = _Endpoint(phone: true);
      preview.session.request(mic);
      await preview.receive({'type': 'approved', 'microphoneControls': 1});
      expect(preview.session.allowMicrophone, isFalse);
      final cameraOnly = _Endpoint(phone: true);
      cameraOnly.session.request(camera, outputMicrophone: true);
      expect(cameraOnly.session.allowMicrophone, isFalse);
      expect(
        cameraOnly.sent.single.containsKey('requestMicrophoneOutput'),
        isFalse,
      );
    },
  );

  test(
    'output needs camera and an explicit boolean grant on request',
    () async {
      for (final granted in [
        null,
        false,
        1,
        'true',
        [true],
        true,
      ]) {
        final desktop = _Endpoint(phone: false);
        await desktop.receive({
          'type': 'request',
          'camera': true,
          'microphone': true,
          'outputCamera': ?granted,
          'outputMicrophone': true,
        });
        final s = desktop.session;
        expect(s.allowCamera, granted == true);
        expect(s.canOutputCamera, isFalse);
        s.approve();
        expect(s.canOutputCamera, isFalse);
        expect(desktop.sent.single, {'type': 'approved'});
        await desktop.receive({'type': 'heartbeat', 'outputCamera': true});
        expect(s.allowCamera, granted == true);
        s.end();
        expect(s.allowCamera, isFalse);
      }
      final phone = _Endpoint(phone: true);
      phone.session.request(mic, outputCamera: true, fullHd: true);
      expect(phone.sent.single, {
        'type': 'request',
        'camera': false,
        'microphone': true,
      });
      final desktop = _Endpoint(phone: false);
      await desktop.receive({...phone.sent.single, 'outputCamera': true});
      expect(desktop.session.allowCamera, isFalse);
      expect(desktop.session.fullHd, isFalse);
    },
  );

  test(
    'legacy desktop still previews, cannot silently ignore revocation',
    () async {
      for (final authorized in [false, true]) {
        final phone = _Endpoint(phone: true);
        final s = phone.session;
        s.request(camera, outputCamera: authorized);
        await phone.receive({'type': 'approved', 'outputCamera': true});
        expect(s.allowCamera, authorized);
        expect(s.phase, PreviewPhase.ready);
        expect(s.canMirror, isFalse);
        await s.revokeCameraOutput();
        expect(s.allowCamera, isFalse);
        expect(s.ended, authorized);
      }
    },
  );

  test(
    'both participants decide independently, no capture on remote approval',
    () async {
      final phone = _Endpoint(phone: true);
      final desktop = _Endpoint(phone: false);
      phone.session.request((camera: false, microphone: false));
      expect(phone.sent, isEmpty);
      phone.session.request(mic);
      phone.session.request(both);
      expect(phone.sent.single, {
        'type': 'request',
        'camera': false,
        'microphone': true,
      });
      await desktop.receive(phone.sent.single);
      expect(desktop.session.phase, PreviewPhase.review);
      expect(desktop.session.sources, '麦克风');
      expect(desktop.sent, isEmpty);
      await phone.session.startSharing();
      expect(phone.session.rtc, isNull);
      desktop.session.approve();
      await phone.receive(desktop.sent.single);
      expect(phone.session.phase, PreviewPhase.ready);
      expect(phone.session.rtc, isNull);
      expect(desktop.session.rtc, isNull);
      // A connection that has ended can never be reused to start capture.
      phone.session.end();
      phone.session.end();
      await phone.session.startSharing();
      expect(phone.session.rtc, isNull);
      expect(phone.disconnected, 1);
    },
  );

  test(
    'unexpected remote requests and premature SDP do not start media',
    () async {
      for (final message in <SignalMessage>[
        {'type': 'approved'},
        {'type': 'request', 'camera': true, 'microphone': false},
        {'type': 'start'},
        {'type': 'answer', 'sdp': 'bogus'},
        {'type': 'offer', 'sdp': 'bogus'},
        {'action': 'accept', 'id': 'file-session'},
      ]) {
        final phone = _Endpoint(phone: true);
        await phone.receive(message);
        expect(phone.session.ended, isTrue);
        expect(phone.session.rtc, isNull);
        expect(phone.sent, isEmpty);
        expect(phone.disconnected, 1);
      }
      final desktop = _Endpoint(phone: false);
      await desktop.receive({'type': 'offer', 'sdp': 'bogus'});
      expect(desktop.session.ended, isTrue);
      expect(desktop.session.rtc, isNull);
    },
  );

  test('signal loss ends an approved preview even before capture', () async {
    final phone = _Endpoint(phone: true);
    phone.session.request(camera);
    await phone.receive({'type': 'approved'});
    await phone.input.close();
    expect(phone.session.ended, isTrue);
    expect(phone.disconnected, 1);
  });

  testWidgets('permission denial or late permission cannot start a stream', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const events = MethodChannel('FlutterWebRTC.Event');
    const methods = MethodChannel('FlutterWebRTC.Method');
    final calls = <MethodCall>[];
    final grant = Completer<Map<String, dynamic>>();
    var deny = true;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'getUserMedia') {
        if (deny) throw PlatformException(code: 'NotAllowedError');
        return grant.future;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    final refused = _Endpoint(phone: true);
    refused.session.request(camera);
    refused.input.add({'type': 'approved'});
    await tester.pump();
    expect(calls, isEmpty);
    await refused.session.startSharing();
    expect(refused.session.ended, isTrue);
    expect(refused.session.reason, contains('系统设置'));
    expect(refused.session.showSettings, isTrue);
    expect(refused.disconnected, 1);
    deny = false;
    final phone = _Endpoint(phone: true);
    phone.session.request(mic);
    phone.input.add({'type': 'approved'});
    await tester.pump();
    final pending = phone.session.startSharing();
    await tester.pump();
    expect(calls.last.method, 'getUserMedia');
    expect(calls.last.arguments['constraints'], captureConstraints(mic));
    phone.session.end();
    grant.complete({
      'streamId': 'local',
      'audioTracks': [
        {'id': 'mic', 'label': 'mic', 'enabled': true, 'kind': 'audio'},
      ],
    });
    await pending;
    expect(
      calls.map((call) => call.method),
      containsAllInOrder(['trackDispose', 'streamDispose']),
    );
    expect(
      calls.map((call) => call.method),
      isNot(contains('createPeerConnection')),
    );
    expect(phone.disconnected, 1);
    expect(phone.sent.single['type'], 'request');
    expect(tester.takeException(), isNull);
  });

  test('reject extra media, missing host candidates and wrong directions', () {
    const sdp =
        'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
        'a=sendonly\r\n'
        'a=candidate:123 1 udp 21139 192.168.0.10 58001 typ host\r\n';
    const outside =
        'a=candidate:123 1 udp 21139 203.0.113.42 58001 typ host\r\n';
    const relay = 'a=candidate:33 1 udp 21139 10.1.0.5 51111 typ relay\r\n';
    expect(previewSdp(sdp + outside + relay, mic, offer: true), sdp);
    expect(() => previewSdp(sdp, both, offer: true), throwsFormatException);
    expect(() => previewSdp(sdp, mic, offer: false), throwsFormatException);
    expect(
      () => previewSdp('${sdp}a=sendrecv\r\n', mic, offer: true),
      throwsFormatException,
    );
    expect(
      () => previewSdp(
        sdp.replaceAll('192.168.0.10', '127.0.0.1'),
        mic,
        offer: true,
      ),
      throwsFormatException,
    );
    expect(
      () => previewSdp(
        '${sdp}m=video 9 UDP/TLS/RTP/SAVPF 97\r\n',
        mic,
        offer: true,
      ),
      throwsFormatException,
    );
    final answer = sdp.replaceAll('sendonly', 'recvonly');
    expect(previewSdp(answer, mic, offer: false), answer);
  });

  test('rotation is applied at sender, other RTP extensions are retained', () {
    for (final offer in [true, false]) {
      final sdp =
          'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
          'a=${offer ? "sendonly" : "recvonly"}\r\n'
          'a=extmap:1 urn:ietf:params:rtp-hdrext:sdes:mid\r\n'
          'a=candidate:123 1 udp 21139 192.168.0.10 58001 typ host\r\n';
      expect(
        previewSdp(
          '${sdp}a=extmap:3 urn:3gpp:video-orientation\r\n',
          camera,
          offer: offer,
        ),
        sdp,
      );
    }
  });

  test('statistics use local or remote WebRTC reports, no synthetic data', () {
    final reports = [
      StatsReport('audio', 'inbound-rtp', 0, {
        'kind': 'audio',
        'audioLevel': 0.25,
      }),
      StatsReport('source', 'media-source', 0, {
        'kind': 'audio',
        'audioLevel': '0.42',
      }),
      StatsReport('video', 'inbound-rtp', 0, {
        'kind': 'video',
        'framesDecoded': 82,
        'framesPerSecond': 29,
        'frameWidth': 720,
        'frameHeight': 1280,
      }),
      StatsReport('sent', 'outbound-rtp', 0, {
        'kind': 'video',
        'framesEncoded': 110,
        'frameWidth': '960',
        'frameHeight': '540',
      }),
      StatsReport('sensor', 'media-source', 0, {
        'kind': 'video',
        'framesPerSecond': 30,
        'width': 1920,
        'height': 1080,
      }),
    ];
    final rx = PreviewStats.read(reports, phone: false);
    expect((rx.level, rx.frames, rx.fps), (0.25, 82, 29));
    expect((rx.width, rx.height), (720, 1280));
    final tx = PreviewStats.read(reports, phone: true);
    expect((tx.level, tx.frames, tx.fps), (0.42, 110, null));
    expect((tx.width, tx.height), (960, 540));
    expect(PreviewStats.read([], phone: false).level, isNull);
  });

  test('RMS uses consecutive real energy stats from the same source', () {
    PreviewStats read(
      String id,
      double energy,
      double seconds, [
      PreviewStats? old,
    ]) => PreviewStats.read(
      [
        StatsReport(id, 'inbound-rtp', 0, {
          'kind': 'audio',
          'totalAudioEnergy': energy,
          'totalSamplesDuration': seconds,
        }),
      ],
      phone: false,
      previous: old,
    );
    final first = read('rx', 0.5, 1);
    expect(first.level, isNull);
    expect(read('rx', 0.75, 2, first).level, 0.5);
    expect(read('other', 0.75, 2, first).level, isNull);
    expect(read('rx', 0.5, 2, first).level, 0);
    expect(read('rx', 0.25, 2, first).level, isNull);
    expect(read('rx', double.nan, 2, first).level, isNull);
    expect(read('rx', 0.75, 1, first).level, isNull);
  });

  testWidgets('opening preview needs no permissions or active connection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final phone in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaPreviewPage(alias: '易连 1234', phone: phone),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(phone ? '查找电脑' : '允许手机配对'), findsOneWidget);
      expect(find.text('扫码连接'), phone ? findsOneWidget : findsNothing);
      expect(find.text('停止共享'), findsNothing);
      expect(find.textContaining('手机切到后台或退出预览会停止共享'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
