import 'diagnostics.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'strings.dart';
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
    _watchSignal();
    _heartbeat = Timer.periodic(const Duration(seconds: 1), (timer) {
      final fast = _fastSignal && (active || phase == PreviewPhase.connecting);
      if (fast || timer.tick % 5 == 0) {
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
  Timer? _silence;
  Timer? _timeout;
  PreviewPhase phase;
  PreviewRtc? rtc;
  bool camera = false;
  bool microphone = false;
  bool muted = false;
  int muteEpoch = 0;
  bool monitor = false;
  bool monitorBusy = false;
  bool _wantMonitor = false;
  String? monitorError;
  Future<void>? _monitorUpdate;
  Timer? _monitorLease;
  bool busy = false;
  bool showSettings = false;
  bool _answered = false;
  bool _controls = false;
  bool _microphoneControls = false;
  bool _allowMicrophone = false;
  bool _noiseSuppression = true;
  bool _echoCancellation = true;
  bool _autoGainControl = true;
  bool _allowCamera = false;
  bool _lowBandwidth = false;
  bool _fullHd = false;
  bool _mirror = false;
  String? reason;

  bool get ended => phase == PreviewPhase.ended;
  bool get active => phase == PreviewPhase.live;
  bool get fullHd => camera && _fullHd;
  bool get mirror => !ended && camera && _mirror;
  bool get canMirror => phone && active && camera && _controls;
  bool get allowCamera => !ended && camera && _allowCamera;
  bool get allowMicrophone => !ended && microphone && _allowMicrophone;
  bool get noiseSuppression => _noiseSuppression;
  bool get echoCancellation => _echoCancellation;
  bool get autoGainControl => _autoGainControl;
  bool get _fastSignal => _controls || _microphoneControls;

  /// Eligibility only. Both desktop clients require a local button press for
  /// this specific received track.
  bool get canOutputCamera =>
      !phone &&
      active &&
      allowCamera &&
      rtc?.firstFrame == true &&
      rtc?.connectionId != null;

  /// A phone mute pauses an already authorized output. The desktop blocks
  /// new starts when muted and sends the mute state to the native bridge.
  bool get canOutputMicrophone =>
      !phone &&
      active &&
      allowMicrophone &&
      !monitor &&
      !monitorBusy &&
      rtc?.isolatedAudio == true &&
      rtc?.audioConnectionId != null;
  String get sources =>
      camera ? (microphone ? tr('摄像头和麦克风') : tr('摄像头')) : tr('麦克风');

  void _limit(Duration duration) {
    _timeout?.cancel();
    _timeout = Timer(duration, () => end(tr('连接超时，请在同一局域网内重新配对。')));
  }

  void _lost() => end(tr('设备已断开，预览已停止。请确认两端网络后重新连接。'));

  void _watchSignal() {
    // A live output must fail closed even if the OS hasn't noticed
    // a dead TCP socket. Older clients only send a heartbeat every 5 s.
    _silence?.cancel();
    _silence = Timer(Duration(seconds: _fastSignal && active ? 4 : 15), _lost);
  }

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
    _watchSignal();
    switch (message) {
      case {'type': 'heartbeat'}:
        return;
      case {'type': 'request', 'camera': bool video, 'microphone': bool audio}
          when !phone && phase == PreviewPhase.waiting && (audio || video):
        camera = video;
        microphone = audio;
        _controls = video && message['cameraControls'] == 1;
        _allowCamera = video && identical(message['outputCamera'], true);
        _microphoneControls =
            audio &&
            identical(message['microphoneControls'], 1) &&
            identical(message['requestMicrophoneOutput'], true);
        _allowMicrophone = _microphoneControls;
        _fullHd = video && identical(message['fullHd'], true);
        phase = PreviewPhase.review;
      case {'type': 'approved'} when phone && phase == PreviewPhase.waiting:
        _controls = camera && message['cameraControls'] == 1;
        // An acknowledgement can never grant permission on its own.
        _microphoneControls =
            microphone && identical(message['microphoneControls'], 1);
        _allowMicrophone = _allowMicrophone && _microphoneControls;
        phase = PreviewPhase.ready;
      case {'type': 'offer', 'sdp': String sdp}
          when !phone && phase == PreviewPhase.ready:
        // Legacy builds used outputMicrophone on request, without support
        // for revocation. Require a new, explicit grant on the actual offer.
        _allowMicrophone =
            _allowMicrophone && identical(message['outputMicrophone'], true);
        unawaited(_answer(sdp));
      case {'type': 'answer', 'sdp': String sdp}
          when phone && phase == PreviewPhase.connecting && !_answered:
        _answered = true;
        unawaited(_finish(sdp));
      case {'type': 'mute', 'value': bool value}
          when !phone &&
              microphone &&
              (active || phase == PreviewPhase.connecting):
        if (value == muted) return;
        muted = value;
        if (muted) muteEpoch++;
        if (monitor || _wantMonitor || monitorBusy) {
          unawaited(_syncMonitor());
        }
      case {'type': 'mirror', 'value': bool value}
          when !phone &&
              _controls &&
              camera &&
              (active || phase == PreviewPhase.connecting):
        _mirror = value;
      case {'type': 'revoke', 'kind': 'video'} when !phone && camera:
        _allowCamera = false;
      case {'type': 'off' || 'revoke', 'kind': 'audio'}
          when !phone &&
              microphone &&
              (active || phase == PreviewPhase.connecting):
        _allowMicrophone = false;
        microphone = false;
        if (!camera) return end(tr('手机已关闭麦克风，共享已结束。'));
        _clearMonitor();
        rtc?.stopReceiving('audio');
      case {'type': 'off', 'kind': 'video'}
          when !phone &&
              camera &&
              microphone &&
              (active || phase == PreviewPhase.connecting):
        camera = false;
        _allowCamera = false;
        rtc?.stopReceiving('video');
      default:
        return _lost();
    }
    _changed();
  }

  void request(
    MediaChoice choice, {
    bool outputCamera = false,
    bool outputMicrophone = false,
    bool fullHd = false,
    bool lowBandwidth = false,
    bool noiseSuppression = true,
    bool echoCancellation = true,
    bool autoGainControl = true,
  }) {
    if (!phone ||
        phase != PreviewPhase.choosing ||
        (!choice.camera && !choice.microphone)) {
      return;
    }
    camera = choice.camera;
    microphone = choice.microphone;
    _allowCamera = camera && outputCamera;
    _allowMicrophone = microphone && outputMicrophone;
    _noiseSuppression = noiseSuppression;
    _echoCancellation = echoCancellation;
    _autoGainControl = autoGainControl;
    _lowBandwidth = camera && lowBandwidth && !fullHd;
    _fullHd = camera && fullHd;
    phase = PreviewPhase.waiting;
    _changed();
    unawaited(
      _emit({
        'type': 'request',
        'camera': camera,
        'microphone': microphone,
        if (camera) 'cameraControls': 1,
        if (_allowCamera) 'outputCamera': true,
        if (_allowMicrophone) ...{
          'microphoneControls': 1,
          'requestMicrophoneOutput': true,
        },
        if (_fullHd) 'fullHd': true,
      }),
    );
  }

  void approve() {
    if (phone || phase != PreviewPhase.review) return;
    phase = PreviewPhase.ready;
    _changed();
    unawaited(
      _emit({
        'type': 'approved',
        if (_controls) 'cameraControls': 1,
        if (_microphoneControls) 'microphoneControls': 1,
      }),
    );
  }

  PreviewRtc _begin() {
    phase = PreviewPhase.connecting;
    _limit(const Duration(seconds: 60));
    final engine = PreviewRtc(
      phone: phone,
      choice: (camera: camera, microphone: microphone),
      fullHd: fullHd,
      lowBandwidth: _lowBandwidth,
      noiseSuppression: noiseSuppression,
      echoCancellation: echoCancellation,
      autoGainControl: autoGainControl,
      onChange: _changed,
      onLive: () {
        if (ended) return;
        _timeout?.cancel();
        phase = PreviewPhase.live;
        _watchSignal();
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
      await _emit({
        'type': 'offer',
        'sdp': sdp,
        if (allowMicrophone && _microphoneControls) 'outputMicrophone': true,
      });
    } on FormatException {
      end(tr('找不到可用的局域网连接。请检查手机 Wi-Fi 和本地网络权限。'));
    } catch (_) {
      if (ended) return;
      showSettings = true;
      end(tr('无法开启{0}。请到系统设置允许易连使用{1}，关闭其他占用设备的应用后重试。', [sources, sources]));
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
      end(tr('未能切换设备，已停止共享。请重新连接。'));
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> toggleMute() => _adjust((engine) async {
    if (!microphone) return;
    if (!muted) {
      // Notify the receiver immediately, even if native detach is slow.
      muted = true;
      muteEpoch++;
      _changed();
      await Future.wait([
        engine.mute(true),
        _emit({'type': 'mute', 'value': true}),
      ], eagerError: true);
    } else {
      await engine.mute(false);
      if (ended) return;
      muted = false;
      _changed();
      await _emit({'type': 'mute', 'value': false});
    }
  });

  Future<void> switchCamera() => _adjust((engine) async {
    if (camera) await engine.switchCamera();
  });

  Future<void> toggleTorch() => _adjust((engine) async {
    if (camera && engine.hasTorch) await engine.toggleTorch();
  });

  Future<void> toggleMirror() => _adjust((_) async {
    if (!canMirror) return;
    _mirror = !_mirror;
    _changed();
    await _emit({'type': 'mirror', 'value': _mirror});
  });

  /// Irreversible in this session, even while other controls are busy.
  Future<void> revokeCameraOutput() async {
    if (!phone || !allowCamera) return;
    _allowCamera = false;
    if (!_controls) {
      // A legacy experimental build may understand the grant but not revoke.
      return end(tr('对方版本不支持单独撤销，已停止共享。'));
    }
    _changed();
    await _emit({'type': 'revoke', 'kind': 'video'});
  }

  Future<void> revokeMicrophoneOutput() async {
    if (!phone || !allowMicrophone) return;
    // Revoke before doing any asynchronous work. Never leave capture running
    // behind an in-flight mute, camera switch or permission prompt.
    _allowMicrophone = false;
    if (!active || !camera || busy || !_microphoneControls || rtc == null) {
      microphone = false;
      return end(tr('已撤销麦克风授权，已停止共享。'));
    }
    // The existing audio-off message revokes output AND stops monitoring.
    // It is sent in parallel with track shutdown, leaving video untouched.
    await stopOne(video: false);
  }

  Future<void> stopOne({required bool video}) => _adjust((engine) async {
    if (!(video ? camera : microphone)) return;
    if (!(microphone && camera)) return end();
    final kind = video ? 'video' : 'audio';
    if (video) {
      _allowCamera = false;
      camera = false;
    } else {
      _allowMicrophone = false;
      microphone = false;
    }
    _changed();
    // Never wait for camera driver shutdown before revoking desktop output.
    await Future.wait([
      _emit({'type': 'off', 'kind': kind}),
      engine.stopTrack(kind),
    ], eagerError: true);
  });

  Future<void> setMonitor(bool enabled) async {
    if (phone || !active || !microphone || rtc?.canMonitor != true) return;
    _wantMonitor = enabled;
    monitorError = null;
    await _syncMonitor();
  }

  Future<void> _syncMonitor() {
    monitorBusy = true;
    final update = _monitorUpdate ??= Future<void>.microtask(_applyMonitor);
    _changed();
    return update;
  }

  // Serialize rapid toggles, lease renewals and phone mute. Enabling the
  // system output must wait until native playout is confirmed to be off.
  Future<void> _applyMonitor() async {
    try {
      while (active && microphone) {
        final listen = _wantMonitor && !muted;
        final ok = await rtc!.monitor(listen);
        if (!active || !microphone) return;
        if (!ok) {
          if (!listen || !await rtc!.monitor(false)) {
            if (microphone) end(tr('未能确认电脑已停止试听，已断开共享。'));
            return;
          }
          if (!active || !microphone) return;
          monitorError = tr('无法试听。请将电脑的声音输出设为耳机或扬声器后重试。');
          _wantMonitor = false;
        } else if (listen != (_wantMonitor && !muted)) {
          continue;
        }
        monitor = _wantMonitor;
        if (monitor && !muted && rtc!.isolatedAudio) {
          _monitorLease ??= Timer.periodic(const Duration(milliseconds: 500), (
            _,
          ) {
            _monitorUpdate ??= Future<void>.microtask(_applyMonitor);
          });
        } else {
          _monitorLease?.cancel();
          _monitorLease = null;
        }
        break;
      }
    } finally {
      _monitorUpdate = null;
      monitorBusy = false;
      _changed();
    }
  }

  void _clearMonitor() {
    _monitorLease?.cancel();
    _monitorLease = null;
    monitor = false;
    _wantMonitor = false;
    monitorBusy = false;
    monitorError = null;
  }

  void end([String? message]) {
    if (ended) return;
    _release();
    reason = message ?? tr('预览已结束。');
    notifyListeners();
  }

  void _release() {
    record(Signal.mediaStopped);
    phase = PreviewPhase.ended;
    _timeout?.cancel();
    _silence?.cancel();
    _heartbeat.cancel();
    _clearMonitor();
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
