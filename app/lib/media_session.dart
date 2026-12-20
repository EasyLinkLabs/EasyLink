import 'dart:async';

import 'package:flutter/foundation.dart';

import 'media_rtc.dart';

enum PreviewPhase { choosing, waiting, review, ready, connecting, live, ended }

typedef SignalMessage = Map<String, dynamic>;

/// The envelope is independent of file transfer. A remote message can offer
/// consent, never turn on a sensor or expand a user's original selection.
class PreviewSession extends ChangeNotifier {
  PreviewSession({
    required this.phone,
    required this.remoteAlias,
    required this.checkCode,
    required Stream<SignalMessage> messages,
    required Future<void> Function(SignalMessage) send,
    required Future<void> Function() disconnect,
  }) : _send = send,
       _disconnect = disconnect,
       phase = phone ? PreviewPhase.choosing : PreviewPhase.waiting {
    _sub = messages.listen(
      _incoming,
      onDone: _lost,
      onError: (Object _) => _lost(),
    );
    _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_elapsed.elapsed >= const Duration(seconds: 15)) {
        _lost();
      } else {
        unawaited(_emit({'type': 'heartbeat'}));
      }
    });
    _limit(const Duration(minutes: 2));
  }

  final bool phone;
  final String remoteAlias;
  final String checkCode;
  final Future<void> Function(SignalMessage) _send;
  final Future<void> Function() _disconnect;
  late final StreamSubscription<SignalMessage> _sub;
  late final Timer _heartbeat;
  final _elapsed = Stopwatch()..start();
  Timer? _timeout;
  PreviewPhase phase;
  PreviewRtc? rtc;
  bool camera = false;
  bool microphone = false;
  bool muted = false;
  bool monitor = false;
  bool busy = false;
  bool showSettings = false;
  bool _answered = false;
  String? reason;

  bool get ended => phase == PreviewPhase.ended;
  bool get active => phase == PreviewPhase.live;
  String get sources => camera ? (microphone ? '摄像头和麦克风' : '摄像头') : '麦克风';

  void _limit(Duration duration) {
    _timeout?.cancel();
    _timeout = Timer(duration, () => end('连接超时，请在同一局域网内重新配对。'));
  }

  void _lost() => end('设备已断开，预览已停止。请确认两端网络后重新连接。');

  Future<void> _emit(SignalMessage message) async {
    if (ended) return;
    try {
      await _send(message).timeout(const Duration(seconds: 5));
    } catch (_) {
      _lost();
    }
  }

  void _changed() {
    if (!ended) notifyListeners();
  }

  void _incoming(SignalMessage message) {
    if (ended) return;
    _elapsed.reset();
    switch (message) {
      case {'type': 'heartbeat'}:
        return;
      case {'type': 'request', 'camera': bool video, 'microphone': bool audio}
          when !phone && phase == PreviewPhase.waiting && (audio || video):
        camera = video;
        microphone = audio;
        phase = PreviewPhase.review;
      case {'type': 'approved'} when phone && phase == PreviewPhase.waiting:
        phase = PreviewPhase.ready;
      case {'type': 'offer', 'sdp': String sdp}
          when !phone && phase == PreviewPhase.ready:
        unawaited(_answer(sdp));
      case {'type': 'answer', 'sdp': String sdp}
          when phone && phase == PreviewPhase.connecting && !_answered:
        _answered = true;
        unawaited(_finish(sdp));
      case {'type': 'mute', 'value': bool value}
          when !phone &&
              microphone &&
              (active || phase == PreviewPhase.connecting):
        muted = value;
      case {'type': 'off', 'kind': String kind}
          when !phone &&
              camera &&
              microphone &&
              (active || phase == PreviewPhase.connecting):
        if (kind == 'audio') {
          microphone = false;
          rtc?.monitor(false);
          monitor = false;
        } else if (kind == 'video') {
          camera = false;
        } else {
          return _lost();
        }
      default:
        return _lost();
    }
    _changed();
  }

  void request(MediaChoice choice) {
    if (!phone ||
        phase != PreviewPhase.choosing ||
        (!choice.camera && !choice.microphone)) {
      return;
    }
    camera = choice.camera;
    microphone = choice.microphone;
    phase = PreviewPhase.waiting;
    _changed();
    unawaited(
      _emit({'type': 'request', 'camera': camera, 'microphone': microphone}),
    );
  }

  void approve() {
    if (phone || phase != PreviewPhase.review) return;
    phase = PreviewPhase.ready;
    _changed();
    unawaited(_emit({'type': 'approved'}));
  }

  PreviewRtc _begin() {
    phase = PreviewPhase.connecting;
    _limit(const Duration(seconds: 60));
    final engine = PreviewRtc(
      phone: phone,
      choice: (camera: camera, microphone: microphone),
      onChange: _changed,
      onLive: () {
        if (ended) return;
        _timeout?.cancel();
        phase = PreviewPhase.live;
        _changed();
      },
      onLost: _lost,
    );
    rtc = engine;
    _changed();
    return engine;
  }

  /// Only this phone-side button handler can request native capture.
  Future<void> startSharing() async {
    if (!phone || phase != PreviewPhase.ready) return;
    try {
      final sdp = await _begin().offer();
      await _emit({'type': 'offer', 'sdp': sdp});
    } on FormatException {
      end('找不到可用的局域网连接。请检查手机 Wi-Fi 和本地网络权限。');
    } catch (_) {
      if (ended) return;
      showSettings = true;
      end('无法开启$sources。请到系统设置允许易连使用$sources，关闭其他占用设备的应用后重试。');
    }
  }

  Future<void> _answer(String sdp) async {
    try {
      final answer = await _begin().answer(sdp);
      await _emit({'type': 'answer', 'sdp': answer});
    } catch (_) {
      _lost();
    }
  }

  Future<void> _finish(String sdp) async {
    try {
      await rtc!.applyAnswer(sdp);
    } catch (_) {
      _lost();
    }
  }

  Future<void> _adjust(Future<void> Function(PreviewRtc) action) async {
    if (!phone || !active || busy) return;
    busy = true;
    _changed();
    try {
      await action(rtc!).timeout(const Duration(seconds: 6));
    } catch (_) {
      end('未能切换设备，已停止共享。请重新连接。');
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> toggleMute() => _adjust((engine) async {
    if (!microphone) return;
    await engine.mute(!muted);
    muted = !muted;
    await _emit({'type': 'mute', 'value': muted});
  });

  Future<void> switchCamera() => _adjust((engine) async {
    if (camera) await engine.switchCamera();
  });

  Future<void> stopOne({required bool video}) => _adjust((engine) async {
    if (!(microphone && camera)) return;
    final kind = video ? 'video' : 'audio';
    await engine.stopTrack(kind);
    if (video) {
      camera = false;
    } else {
      microphone = false;
    }
    await _emit({'type': 'off', 'kind': kind});
  });

  void setMonitor(bool enabled) {
    if (phone || !active || !microphone || rtc?.canMonitor != true) return;
    rtc!.monitor(enabled);
    monitor = enabled;
    _changed();
  }

  void end([String message = '预览已结束。']) {
    if (ended) return;
    _release();
    reason = message;
    notifyListeners();
  }

  void _release() {
    phase = PreviewPhase.ended;
    _timeout?.cancel();
    _heartbeat.cancel();
    rtc?.close();
    rtc = null;
    unawaited(_sub.cancel().catchError((Object _) {}));
    unawaited(_disconnect().catchError((Object _) {}));
  }

  @override
  void dispose() {
    if (!ended) _release();
    super.dispose();
  }
}
