import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'pairing_code.dart' show isLanAddress;

/// A single offer and answer are exchanged over the paired channel. There is
/// no renegotiation, remote request for a device, public STUN or TURN server.
typedef MediaChoice = ({bool camera, bool microphone});

Map<String, dynamic> captureConstraints(MediaChoice choice) => {
  'audio': choice.microphone,
  'video': choice.camera
      ? {'facingMode': 'user', 'width': 1280, 'height': 720, 'frameRate': 30}
      : false,
};

// Keep only direct UDP routes on the same kinds of networks as the QR code.
// Both descriptions must cover exactly the tracks the two people agreed on.
String previewSdp(String sdp, MediaChoice choice, {required bool offer}) {
  if (sdp.length > 65536) throw const FormatException();
  final expected = {if (choice.camera) 'video', if (choice.microphone) 'audio'};
  final result = <String>[];
  var expectDirection = false;
  var candidates = 0;
  final direction = offer ? 'a=sendonly' : 'a=recvonly';
  const directions = {'a=sendonly', 'a=recvonly', 'a=inactive', 'a=sendrecv'};
  for (final line in sdp.split(RegExp(r'\r?\n'))) {
    if (line.isEmpty) continue;
    if (line.contains('\r') || line.contains('\x00')) {
      throw const FormatException();
    }
    if (line.startsWith('m=')) {
      if (expectDirection ||
          !expected.remove(line.substring(2).split(' ').first)) {
        throw const FormatException();
      }
      expectDirection = true;
    }
    if (directions.contains(line)) {
      if (!expectDirection || line != direction) throw const FormatException();
      expectDirection = false;
    }
    if (line.startsWith('a=candidate:')) {
      final fields = line.split(' ');
      if (fields.length < 8 ||
          fields[2].toLowerCase() != 'udp' ||
          fields[6] != 'typ' ||
          fields[7] != 'host' ||
          !isLanAddress(fields[4])) {
        continue;
      }
      candidates++;
    }
    result.add(line);
  }
  if (expected.isNotEmpty || expectDirection || candidates == 0) {
    throw const FormatException();
  }
  return '${result.join('\r\n')}\r\n';
}

/// No estimates from time or file sizes. Missing native statistics remain null.
class PreviewStats {
  const PreviewStats({this.level, this.frames, this.fps});
  final double? level;
  final int? frames;
  final int? fps;

  static PreviewStats read(List<StatsReport> reports, {required bool phone}) {
    double? level;
    int? frames;
    int? fps;
    for (final r in reports) {
      if (phone
          ? r.type != 'media-source' && r.type != 'outbound-rtp'
          : r.type != 'inbound-rtp') {
        continue;
      }
      final kind = r.values['kind'] ?? r.values['mediaType'];
      num? value(String key) => num.tryParse('${r.values[key]}');
      if (kind == 'audio') {
        final v = value('audioLevel');
        if (v != null && v.isFinite) level = v.clamp(0, 1).toDouble();
      }
      if (kind == 'video') {
        frames =
            value(phone ? 'framesEncoded' : 'framesDecoded')?.toInt() ?? frames;
        fps = value('framesPerSecond')?.round() ?? fps;
      }
    }
    return PreviewStats(level: level, frames: frames, fps: fps);
  }
}

// Teardown continues even when part of the native stack has already shut down.
Future<void> _release(Future<void> Function() action) async {
  try {
    await action().timeout(const Duration(seconds: 2));
  } catch (_) {
    // Already closed or no longer attached.
  }
}

Future<void> _stopCapture(MediaStream stream) async {
  await Future.wait(stream.getTracks().map((track) => _release(track.stop)));
  await _release(stream.dispose);
}

class PreviewRtc {
  PreviewRtc({
    required this.choice,
    required this.phone,
    required this.onChange,
    required this.onLive,
    required this.onLost,
  });

  final MediaChoice choice;
  final bool phone;
  final void Function() onChange;
  final void Function() onLive;
  final void Function() onLost;

  RTCPeerConnection? _pc;
  MediaStream? _capture;
  final _senders = <String, RTCRtpSender>{};
  MediaStreamTrack? _incomingAudio;
  RTCVideoRenderer? renderer;
  PreviewStats stats = const PreviewStats();
  bool _closed = false;
  bool _sampling = false;
  Timer? _timer;
  bool front = true;
  bool firstFrame = false;

  void _check() {
    if (_closed) throw StateError('Preview ended');
  }

  Future<void> _display(MediaStream stream, MediaStreamTrack track) async {
    try {
      final view = renderer;
      if (_closed || view == null) return;
      // The Windows renderer treats the plugin's default '0' as a literal ID.
      await view.setSrcObject(stream: stream, trackId: track.id);
      if (!_closed) onChange();
    } catch (_) {
      if (!_closed) onLost();
    }
  }

  Future<void> _prepare() async {
    if (choice.camera) {
      final view = RTCVideoRenderer();
      await view.initialize();
      if (_closed) {
        await _release(view.dispose);
        return;
      }
      renderer = view;
      view.onFirstFrameRendered = () {
        if (_closed) return;
        firstFrame = true;
        onChange();
      };
    }
    final pc = await createPeerConnection({
      'iceServers': <Map<String, dynamic>>[],
      'sdpSemantics': 'unified-plan',
    });
    if (_closed) {
      await _release(pc.dispose);
      return;
    }
    _pc = pc;
    pc.onConnectionState = (state) {
      if (_closed) return;
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          onLive();
          _timer ??= Timer.periodic(
            const Duration(milliseconds: 500),
            (_) => _sample(pc),
          );
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          onLost();
        default:
          break;
      }
    };
    pc.onTrack = (event) {
      if (_closed) return;
      if (phone) return onLost();
      if (event.track.kind == 'audio' && choice.microphone) {
        // Keep the speaker off before the answer goes to the phone.
        event.track.enabled = false;
        _incomingAudio = event.track;
        onChange();
      } else if (event.track.kind == 'video' &&
          choice.camera &&
          event.streams.isNotEmpty) {
        unawaited(_display(event.streams.first, event.track));
      } else {
        onLost();
      }
    };
  }

  Future<void> _sample(RTCPeerConnection pc) async {
    if (_closed || _sampling) return;
    _sampling = true;
    try {
      final reports = await pc.getStats().timeout(const Duration(seconds: 2));
      if (!_closed) {
        stats = PreviewStats.read(reports, phone: phone);
        onChange();
      }
    } catch (_) {
      // Some native WebRTC versions do not expose every statistic.
      if (!_closed) {
        stats = const PreviewStats();
        onChange();
      }
    } finally {
      _sampling = false;
    }
  }

  Future<String> _localDescription(RTCSessionDescription description) async {
    _check();
    final pc = _pc!;
    final ready = Completer<void>();
    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    await pc.setLocalDescription(description);
    // No trickle. Some interfaces never finish gathering, even after a usable
    // host candidate is available. Take the current local description then.
    await ready.future.timeout(const Duration(seconds: 4), onTimeout: () {});
    _check();
    final local = await pc.getLocalDescription();
    return previewSdp(local!.sdp!, choice, offer: phone);
  }

  /// Called *only* from a foreground button on the phone, after both checks.
  Future<String> offer() async {
    if (!phone || _closed) throw StateError('Not a sender');
    final stream = await navigator.mediaDevices.getUserMedia(
      captureConstraints(choice),
    );
    // A permission prompt can outlive the page or the remote connection.
    if (_closed) {
      await _stopCapture(stream);
      throw StateError('Capture cancelled');
    }
    _capture = stream;
    if (stream.getVideoTracks().length != (choice.camera ? 1 : 0) ||
        stream.getAudioTracks().length != (choice.microphone ? 1 : 0)) {
      throw StateError('Unexpected capture tracks');
    }
    await _prepare();
    _check();
    if (choice.camera) await _display(stream, stream.getVideoTracks().single);
    for (final track in stream.getTracks()) {
      _check();
      track.onEnded = () {
        if (!_closed && _senders.containsKey(track.kind)) onLost();
      };
      final transceiver = await _pc!.addTransceiver(
        track: track,
        init: RTCRtpTransceiverInit(
          direction: TransceiverDirection.SendOnly,
          streams: [stream],
        ),
      );
      _senders[track.kind!] = transceiver.sender;
    }
    _check();
    return _localDescription(await _pc!.createOffer({}));
  }

  Future<String> answer(String offer) async {
    if (phone || _closed) throw StateError('Not a receiver');
    final sdp = previewSdp(offer, choice, offer: true);
    await _prepare();
    _check();
    await _pc!.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    _check();
    return _localDescription(await _pc!.createAnswer({}));
  }

  Future<void> applyAnswer(String answer) async {
    _check();
    final sdp = previewSdp(answer, choice, offer: false);
    await _pc!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
  }

  bool get canMonitor => _incomingAudio != null;
  void monitor(bool listen) => _incomingAudio?.enabled = listen;

  Future<void> switchCamera() async {
    front = await Helper.switchCamera(_capture!.getVideoTracks().single);
  }

  Future<void> mute(bool muted) async {
    final track = _capture!.getAudioTracks().single;
    // Detach the sender as well as silencing the track. No system-wide mute.
    track.enabled = !muted;
    await _senders['audio']!.replaceTrack(muted ? null : track);
  }

  Future<void> stopTrack(String kind) async {
    final track = _capture!.getTracks().singleWhere((t) => t.kind == kind);
    track.enabled = false;
    final sender = _senders.remove(kind)!;
    await sender.replaceTrack(null);
    await track.stop();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    final stream = _capture;
    if (stream != null) unawaited(_stopCapture(stream));
    final view = renderer;
    if (view != null) unawaited(_release(view.dispose));
    final pc = _pc;
    if (pc != null) unawaited(_release(pc.dispose));
  }
}
