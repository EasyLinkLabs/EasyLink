import 'diagnostics.dart';
import 'dart:async';
import 'dart:math' show sqrt, Point;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
// Only 1.8.0's native track exposes the owning connection. Never derive the
// ID from a peer-supplied SDP attribute or the stream's ownerTag.
// ignore: implementation_imports
import 'package:flutter_webrtc/src/native/media_stream_track_impl.dart'
    show MediaStreamTrackNative;

import 'mac_output.dart' show MacDevices;
import 'pairing_code.dart' show isLanAddress;

/// A single offer and answer are exchanged over the paired channel. There is
/// no renegotiation, remote request for a device, public STUN or TURN server.
typedef MediaChoice = ({bool camera, bool microphone});

Map<String, dynamic> captureConstraints(
  MediaChoice choice, {
  bool fullHd = false,
  bool lowBandwidth = false,
  bool noiseSuppression = true,
  bool echoCancellation = true,
  bool autoGainControl = true,
}) => {
  // flutter_webrtc 1.8.0's Android MediaConstraintsUtils only parses
  // mandatory/optional. Top-level Web constraints would be silently ignored.
  'audio': choice.microphone
      ? {
          'mandatory': {
            'googNoiseSuppression': noiseSuppression,
            'googEchoCancellation': echoCancellation,
            'googAutoGainControl': autoGainControl,
          },
        }
      : false,
  'video': choice.camera
      ? {
          'facingMode': 'user',
          'width': fullHd
              ? 1920
              : lowBandwidth
              ? 854
              : 1280,
          'height': fullHd
              ? 1080
              : lowBandwidth
              ? 480
              : 720,
          'frameRate': fullHd
              ? 30
              : lowBandwidth
              ? 15
              : 24,
        }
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
    // The Windows texture renderer doesn't apply CVO rotation metadata.
    // Without that extension WebRTC rotates the pixels on the sending side,
    // so preview and camera output see the same upright frames.
    if (line.startsWith('a=extmap:') &&
        line.contains('urn:3gpp:video-orientation')) {
      continue;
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

typedef AudioEnergySample = ({String id, double energy, double seconds});

/// Only use native levels or the RMS of consecutive WebRTC energy samples.
/// Missing data, mixed tracks or a reset counter cannot invent a level.
class PreviewStats {
  const PreviewStats({
    this.level,
    this.rttMs,
    this.frames,
    this.fps,
    this.width,
    this.height,
    this.audioSample,
  });
  final double? level;
  final int? rttMs;
  final int? frames;
  final int? fps;
  final int? width;
  final int? height;
  final AudioEnergySample? audioSample;

  static PreviewStats read(
    List<StatsReport> reports, {
    required bool phone,
    PreviewStats? previous,
  }) {
    double? level;
    int? rttMs;
    AudioEnergySample? audioSample;
    int? frames;
    int? fps;
    int? width;
    int? height;
    for (final r in reports) {
      if (r.type == 'candidate-pair' &&
          r.values['state'] == 'succeeded' &&
          '${r.values['nominated']}' == 'true') {
        final seconds = double.tryParse('${r.values['currentRoundTripTime']}');
        if (seconds != null &&
            seconds.isFinite &&
            seconds >= 0 &&
            seconds <= 120) {
          rttMs = (seconds * 1000).round();
        }
      }
      if (phone
          ? r.type != 'media-source' && r.type != 'outbound-rtp'
          : r.type != 'inbound-rtp') {
        continue;
      }
      final kind = r.values['kind'] ?? r.values['mediaType'];
      num? value(String key) {
        final v = num.tryParse('${r.values[key]}');
        return v != null && v.isFinite && v >= 0 ? v : null;
      }

      if (kind == 'audio' && (!phone || r.type == 'media-source')) {
        final v = value('audioLevel');
        if (v != null && v <= 1) level = v.toDouble();
        final energy = value('totalAudioEnergy')?.toDouble();
        final seconds = value('totalSamplesDuration')?.toDouble();
        if (energy != null && seconds != null) {
          audioSample = (id: r.id, energy: energy, seconds: seconds);
          final old = previous?.audioSample;
          if (old != null &&
              old.id == r.id &&
              seconds > old.seconds &&
              energy >= old.energy) {
            final power = (energy - old.energy) / (seconds - old.seconds);
            if (power <= 1) level ??= sqrt(power);
          }
        }
      }
      if (kind == 'video' && r.type != 'media-source') {
        frames =
            value(phone ? 'framesEncoded' : 'framesDecoded')?.toInt() ?? frames;
        fps = value('framesPerSecond')?.round() ?? fps;
        final w = value('frameWidth')?.toInt();
        final h = value('frameHeight')?.toInt();
        if (w != null && h != null && w > 0 && h > 0) {
          width = w;
          height = h;
        }
      }
    }
    return PreviewStats(
      level: level,
      rttMs: rttMs,
      audioSample: audioSample,
      frames: frames,
      fps: fps,
      width: width,
      height: height,
    );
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

/// An upper bound only. WebRTC retains congestion control below this ceiling.
/// Statistics arrive at 500 ms intervals. Recover more slowly than we back off.
class VideoBudget {
  VideoBudget(this.ceiling) : current = ceiling;
  final int ceiling;
  int current;
  int _slow = 0;
  int _fast = 0;

  int? observe(int? ms, {bool hot = false}) {
    if (hot) {
      _slow = _fast = 0;
      if (current <= 800000) return null;
      return current = 800000;
    }
    _slow = ms != null && ms >= 200 ? _slow + 1 : 0;
    _fast = ms != null && ms <= 80 ? _fast + 1 : 0;
    final next = _slow >= 4
        ? (current * 2 ~/ 3).clamp(400000, ceiling)
        : _fast >= 12
        ? (current + 400000).clamp(400000, ceiling)
        : current;
    if (next == current) return null;
    _slow = _fast = 0;
    return current = next;
  }
}

class LossWindow {
  final _prior = <String, (int, int)>{};
  double? percent;
  void update(List<StatsReport> reports) {
    var received = 0, lost = 0;
    final seen = <String>{};
    for (final r in reports) {
      if (r.type != 'inbound-rtp' && r.type != 'remote-inbound-rtp') continue;
      final a = int.tryParse(r.values['packetsReceived'].toString());
      final b = int.tryParse(r.values['packetsLost'].toString());
      if (a == null || b == null || a < 0 || b < 0 || !seen.add(r.id)) continue;
      final before = _prior[r.id];
      _prior[r.id] = (a, b);
      if (before != null && a >= before.$1 && b >= before.$2) {
        received += a - before.$1;
        lost += b - before.$2;
      }
    }
    _prior.removeWhere((id, _) => !seen.contains(id));
    percent = lost + received == 0 ? null : 100 * lost / (lost + received);
  }
}

class PreviewRtc {
  PreviewRtc({
    required this.choice,
    required this.phone,
    required this.onChange,
    required this.onLive,
    required this.onLost,
    this.fullHd = false,
    this.lowBandwidth = false,
    this.noiseSuppression = true,
    this.echoCancellation = true,
    this.autoGainControl = true,
  });

  final MediaChoice choice;
  final bool phone;
  final bool fullHd;
  final bool lowBandwidth;
  final bool noiseSuppression;
  final bool echoCancellation;
  final bool autoGainControl;
  final void Function() onChange;
  final void Function() onLive;
  final void Function() onLost;

  late final _budget = VideoBudget(
    lowBandwidth
        ? 1200000
        : fullHd
        ? 5000000
        : 2500000,
  );
  bool hot = false;
  DateTime? _thermalRead;
  bool _adapt = false;
  RTCPeerConnection? _pc;
  MediaStream? _capture;
  final _senders = <String, RTCRtpSender>{};
  MediaStreamTrack? _incomingAudio;
  MediaStreamTrack? _incomingVideo;
  bool _videoStopped = false;
  bool _audioStopped = false;
  bool _hasMonitorBridge = false;
  bool _isolatedAudio = false;
  final _audioBridge = switch (defaultTargetPlatform) {
    TargetPlatform.windows => const MethodChannel('FlutterWebRTC.Method'),
    TargetPlatform.macOS => MacDevices.audio,
    _ => null,
  };
  RTCVideoRenderer? renderer;
  final levels = <double>[];
  final meterTick = ValueNotifier<int>(0);
  Timer? _meterTimer;
  bool _readingMeter = false;
  double? get displayLevel =>
      _meterTimer == null ? stats.level : levels.lastOrNull;

  // Keep voice samples separate from connection diagnostics and video timing.
  PreviewStats? _localSample;
  Future<void> _pollLocalMeter(Timer timer) async {
    final sender = _senders['audio'];
    if (_closed ||
        _readingMeter ||
        sender == null ||
        sender.track?.enabled != true) {
      return;
    }
    _readingMeter = true;
    try {
      final reports = await sender.getStats().timeout(
        const Duration(seconds: 1),
      );
      if (!timer.isActive || _closed || sender.track?.enabled != true) return;
      final sample = PreviewStats.read(
        reports,
        phone: true,
        previous: _localSample,
      );
      _localSample = sample;
      if (sample.level case final level?) {
        if (levels.length >= 24) levels.removeAt(0);
        levels.add(level);
      } else if (sample.audioSample == null) {
        // Some backends expose media-source only in full connection stats.
        timer.cancel();
        _meterTimer = null;
        levels.clear();
      }
      meterTick.value++;
    } catch (_) {
      if (timer.isActive) {
        timer.cancel();
        _meterTimer = null;
        levels.clear();
      }
    } finally {
      _readingMeter = false;
    }
  }

  // Remote playout gain is zero outside explicit monitoring. Its inbound
  // stats can be zero even when the PCM delivered to VB-CABLE is audible.
  Future<void> _pollMeter(Timer timer) async {
    final connection = audioConnectionId;
    if (_readingMeter || connection == null || !isolatedAudio) return;
    _readingMeter = true;
    try {
      final sample = await _audioBridge!
          .invokeMethod<double>('easylinkAudioLevel', {
            'connection': connection,
            'track': receivedAudio!.id,
          })
          .timeout(const Duration(seconds: 1));
      if (!timer.isActive ||
          !isolatedAudio ||
          audioConnectionId != connection) {
        return;
      }
      if (sample != null && sample >= 0 && sample <= 1) {
        if (levels.length >= 24) levels.removeAt(0);
        levels.add(sample);
      } else {
        levels.clear();
      }
      meterTick.value++;
    } on Exception {
      timer.cancel();
      _meterTimer = null;
      levels.clear();
    } finally {
      _readingMeter = false;
    }
  }

  final loss = LossWindow();
  bool _adjustingLens = false;
  double zoom = 1;
  Future<bool> lens({double? x, double? y, double? factor}) async {
    if (_closed || _videoStopped || !phone || _adjustingLens) return false;
    _adjustingLens = true;
    try {
      final track = _capture!.getVideoTracks().single;
      if (factor != null) {
        await Helper.setZoom(track, factor).timeout(const Duration(seconds: 2));
        if (!_closed && !_videoStopped) zoom = factor;
      } else {
        await Helper.setFocusPoint(
          track,
          x == null || y == null ? null : Point(x, y),
        ).timeout(const Duration(seconds: 2));
      }
      return !_closed && !_videoStopped;
    } catch (_) {
      return false;
    } finally {
      _adjustingLens = false;
    }
  }

  PreviewStats stats = const PreviewStats();
  bool _closed = false;
  bool _sampling = false;
  Timer? _timer;
  Timer? _videoTimeout;
  bool front = true;
  bool hasTorch = false;
  bool torch = false;
  bool firstFrame = false;

  MediaStreamTrack? get receivedVideo => _closed ? null : _incomingVideo;
  MediaStreamTrack? get receivedAudio => _closed ? null : _incomingAudio;
  String? get connectionId => _connectionFor(receivedVideo, 'video');
  String? get audioConnectionId => _connectionFor(receivedAudio, 'audio');
  bool get isolatedAudio => !_closed && !_audioStopped && _isolatedAudio;

  String? _connectionFor(MediaStreamTrack? track, String kind) {
    if (track is! MediaStreamTrackNative ||
        !track.enabled ||
        track.kind != kind ||
        track.id.isEmpty ||
        track.peerConnectionId == 'local' ||
        track.peerConnectionId.isEmpty) {
      return null;
    }
    return track.peerConnectionId;
  }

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
      if (!_closed && !_videoStopped) onLost();
    }
  }

  Future<void> _prepare() async {
    if (!phone && choice.microphone && _audioBridge != null) {
      try {
        _hasMonitorBridge =
            await _audioBridge
                .invokeMethod<bool>(
                  'easylinkIsolatedAudio',
                  // Stock Windows WebRTC expects a map even for unknown calls.
                  defaultTargetPlatform == TargetPlatform.windows
                      ? const <String, bool>{}
                      : null,
                )
                .timeout(const Duration(seconds: 2)) ==
            true;
      } catch (_) {
        // Unpatched desktop builds must keep the remote track disabled.
        _hasMonitorBridge = false;
      }
      _check();
    }
    if (choice.camera) {
      final view = RTCVideoRenderer();
      await view.initialize();
      if (_closed) {
        await _release(view.dispose);
        return;
      }
      renderer = view;
      view.onResize = () {
        if (!_closed && !_videoStopped) onChange();
      };
      view.onFirstFrameRendered = () {
        if (_closed || _videoStopped) return;
        firstFrame = true;
        _videoTimeout?.cancel();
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
    pc.onIceConnectionState = (state) {
      if (_closed) return;
      if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateClosed ||
          state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        onLost();
      }
    };
    pc.onConnectionState = (state) {
      if (_closed) return;
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          if (_timer != null) return;
          if (choice.camera && !_videoStopped && !firstFrame) {
            _videoTimeout = Timer(const Duration(seconds: 12), onLost);
          }
          onLive();
          if (_closed) return;
          if (phone && choice.microphone && _senders.containsKey('audio')) {
            _meterTimer = Timer.periodic(
              const Duration(milliseconds: 100),
              _pollLocalMeter,
            );
          }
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
    pc.onRemoveTrack = (_, track) {
      if (!_closed &&
          (track.id == _incomingVideo?.id || track.id == _incomingAudio?.id)) {
        onLost();
      }
    };
    pc.onTrack = (event) {
      if (_closed) return;
      if (phone) return onLost();
      if (event.track.kind == 'audio' && choice.microphone) {
        if (_audioStopped || _incomingAudio != null) return onLost();
        _incomingAudio = event.track;
        event.track.onEnded = () {
          if (!_closed && !_audioStopped) onLost();
        };
        if (_hasMonitorBridge) {
          // The patched plugin silences playout in native OnTrack, before
          // delivering the event. Confirm that policy on THIS track too.
          unawaited(_confirmIsolation());
        } else {
          event.track.enabled = false;
          onChange();
        }
      } else if (event.track.kind == 'video' &&
          choice.camera &&
          event.streams.isNotEmpty) {
        if (_videoStopped || _incomingVideo != null) return onLost();
        _incomingVideo = event.track;
        event.track.onEnded = () {
          if (!_closed && !_videoStopped) onLost();
        };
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
        final sample = PreviewStats.read(
          reports,
          phone: phone,
          previous: stats,
        );
        // A live TCP channel doesn't guarantee the camera is still sending.
        // Arm the stall timer only after this build supplies an RTP counter.
        if (firstFrame &&
            !_videoStopped &&
            sample.frames != null &&
            (sample.frames != stats.frames ||
                _videoTimeout?.isActive != true)) {
          _videoTimeout?.cancel();
          _videoTimeout = Timer(const Duration(seconds: 6), onLost);
        }
        record(Signal.rtc, [
          sample.width,
          sample.height,
          sample.fps,
          sample.rttMs,
          reports.fold<int>(
            0,
            (n, r) =>
                n + (int.tryParse(r.values['packetsLost'].toString()) ?? 0),
          ),
        ], 10);
        if (phone &&
            defaultTargetPlatform == TargetPlatform.android &&
            (_thermalRead == null ||
                DateTime.now().difference(_thermalRead!).inSeconds >= 10)) {
          _thermalRead = DateTime.now();
          try {
            final state = await const MethodChannel(
              'easylink/tasks',
            ).invokeMethod<int>('thermal').timeout(const Duration(seconds: 1));
            hot = (state ?? 0) >= 3;
          } on Exception {
            /* Thermal status is optional. */
          }
          if (_closed) return;
        }
        loss.update(reports);
        if (choice.microphone && !_audioStopped) {
          for (final report in reports) {
            final values = report.values;
            if (report.type != (phone ? 'outbound-rtp' : 'inbound-rtp') ||
                (values['kind'] ?? values['mediaType']) != 'audio') {
              continue;
            }
            record(Signal.audioRtp, [
              phone ? 1 : 0,
              int.tryParse(
                "${values[phone ? 'packetsSent' : 'packetsReceived']}",
              ),
              int.tryParse("${values[phone ? 'bytesSent' : 'bytesReceived']}"),
              ((displayLevel ?? sample.level ?? -1) * 1000).round(),
            ], 10);
            break;
          }
        }
        if (_meterTimer == null) {
          if (sample.level case final level?) {
            if (levels.length >= 24) levels.removeAt(0);
            levels.add(level);
          } else {
            levels.clear();
          }
        }
        stats = sample;
        onChange();
        final sender = _senders['video'];
        if (!_closed && !_videoStopped && _adapt && sender != null) {
          final cap = _budget.observe(sample.rttMs, hot: hot);
          if (cap != null) {
            try {
              final params = sender.parameters;
              params.encodings!.single.maxBitrate = cap;
              _adapt = await sender
                  .setParameters(params)
                  .timeout(const Duration(seconds: 2));
            } catch (_) {
              _adapt = false;
            }
          }
        }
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
    if (defaultTargetPlatform == TargetPlatform.android &&
        !WebRTC.initialized) {
      // The Android audio device is process-wide. Leave AEC and NS to
      // WebRTC so the user can change them per call, including after a
      // camera-only session initialized the device.
      await WebRTC.initialize(
        options: {'androidUseHardwareAudioProcessing': false},
      );
      _check();
    }
    final stream = await navigator.mediaDevices.getUserMedia(
      captureConstraints(
        choice,
        fullHd: fullHd,
        lowBandwidth: lowBandwidth,
        noiseSuppression: noiseSuppression,
        echoCancellation: echoCancellation,
        autoGainControl: autoGainControl,
      ),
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
    if (choice.camera) {
      final video = stream.getVideoTracks().single;
      await _display(stream, video);
      _check();
      await _checkTorch(video);
    }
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
      _check();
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
    // Android picks the closest available capture format. WebRTC can still
    // scale the encoded frames down as bandwidth or CPU availability drops.
    final video = _senders['video'];
    if (!_closed && video != null) {
      try {
        final parameters = video.parameters
          ..degradationPreference = RTCDegradationPreference.MAINTAIN_FRAMERATE;
        final single = parameters.encodings?.length == 1;
        if (single) parameters.encodings!.single.maxBitrate = _budget.current;
        _adapt = await video.setParameters(parameters) && single;
      } catch (_) {
        // Older encoders may only support the default congestion controller.
      }
    }
  }

  Future<bool> _setNativeMonitor(bool enabled) async {
    final connection = audioConnectionId;
    if (connection == null || _audioBridge == null) return false;
    try {
      return await _audioBridge
              .invokeMethod<bool>('easylinkMonitorAudio', {
                'connection': connection,
                'track': receivedAudio!.id,
                'enabled': enabled,
              })
              .timeout(const Duration(seconds: 2)) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _confirmIsolation() async {
    final silenced = await _setNativeMonitor(false);
    if (_closed || _audioStopped) return;
    if (!silenced) return onLost();
    _isolatedAudio = true;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      levels.clear();
      _meterTimer = Timer.periodic(
        const Duration(milliseconds: 50),
        _pollMeter,
      );
    }
    onChange();
  }

  bool get canMonitor =>
      receivedAudio != null && (!_hasMonitorBridge || isolatedAudio);

  Future<bool> monitor(bool listen) async {
    if (!canMonitor) return false;
    if (isolatedAudio) return _setNativeMonitor(listen);
    receivedAudio!.enabled = listen;
    return true;
  }

  Future<void> _checkTorch(MediaStreamTrack video) async {
    // Front cameras and some Android camera drivers do not expose a torch.
    try {
      final supported = await video.hasTorch().timeout(
        const Duration(seconds: 2),
      );
      if (!_closed && !_videoStopped) hasTorch = supported;
    } catch (_) {
      hasTorch = false;
    }
  }

  Future<void> toggleTorch() async {
    if (_closed || !phone || _videoStopped || !hasTorch) return;
    final next = !torch;
    await _capture!.getVideoTracks().single.setTorch(next);
    if (!_closed && !_videoStopped) torch = next;
  }

  Future<void> switchCamera() async {
    _check();
    final video = _capture!.getVideoTracks().single;
    if (torch) await toggleTorch();
    _check();
    hasTorch = false;
    front = await Helper.switchCamera(video);
    _check();
    zoom = 1;
    await _checkTorch(video);
  }

  Future<void> mute(bool muted) async {
    _localSample = null;
    levels.clear();
    final track = _capture!.getAudioTracks().single;
    // Detach the sender as well as silencing the track. No system-wide mute.
    track.enabled = !muted;
    await _senders['audio']!.replaceTrack(muted ? null : track);
  }

  Future<void> stopTrack(String kind) async {
    final track = _capture!.getTracks().singleWhere((t) => t.kind == kind);
    track.enabled = false;
    final sender = _senders.remove(kind)!;
    if (kind == 'video') {
      _releaseVideo();
    } else {
      _meterTimer?.cancel();
      levels.clear();
      _audioStopped = true;
    }
    await Future.wait([
      sender.replaceTrack(null),
      track.stop(),
    ], eagerError: true);
  }

  void stopReceiving(String kind) {
    if (_closed || phone) return;
    if (kind == 'video') {
      _incomingVideo?.enabled = false;
      _releaseVideo();
    } else {
      _audioStopped = true;
      _meterTimer?.cancel();
      levels.clear();
      _incomingAudio?.enabled = false;
      _incomingAudio = null;
    }
  }

  void _releaseVideo() {
    if (_videoStopped) return;
    _videoStopped = true;
    _videoTimeout?.cancel();
    if (torch && _capture != null) {
      final track = _capture!.getVideoTracks().single;
      unawaited(_release(() => track.setTorch(false)));
    }
    torch = false;
    hasTorch = false;
    firstFrame = false;
    _incomingVideo = null;
    final view = renderer;
    renderer = null;
    if (view != null) unawaited(_release(view.dispose));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _meterTimer?.cancel();
    meterTick.dispose();
    _timer?.cancel();
    _releaseVideo();
    if (_incomingAudio?.enabled == true) _incomingAudio!.enabled = false;
    _incomingAudio = null;
    final stream = _capture;
    if (stream != null) unawaited(_stopCapture(stream));
    final pc = _pc;
    if (pc != null) unawaited(_release(pc.dispose));
  }
}
