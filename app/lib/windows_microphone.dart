import 'diagnostics.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'strings.dart';

/// A user grant never transfers to a different receiver, even with a reused ID.
typedef MicrophoneSource = ({String connection, String track, Object identity});
typedef MicrophoneFeed = ({MicrophoneSource source, bool muted, int muteEpoch});

enum MicrophoneDevice {
  ready,
  missing,
  driverIdentity,
  driverCatalog,
  portName,
  portType,
  pairMissing,
  incompatible,
  ambiguous,
  defaultOutput,
  busy,
  format,
  changed,
  unsupported,
  unavailable,
  defaultPlayback,
  defaultCommunications,
  bridgeMissing;

  static MicrophoneDevice parse(String? response) => switch (response) {
    'ready' => ready,
    'missing' => missing,
    'driver_identity' => driverIdentity,
    'driver_catalog' => driverCatalog,
    'port_name' => portName,
    'port_type' => portType,
    'pair_missing' => pairMissing,
    'incompatible' => incompatible,
    'ambiguous' => ambiguous,
    'default_output' => defaultOutput,
    'default_playback' => defaultPlayback,
    'default_communications' => defaultCommunications,
    'busy' => busy,
    'format' => format,
    'changed' => changed,
    'unsupported' => unsupported,
    _ => unavailable,
  };
}

String get missingAudioBridgeMessage =>
    tr('未加载易连音频插件。请使用 Windows 安装版，或在本地编译时加入该插件。');

class MicrophonePlatform {
  const MicrophonePlatform();
  static const _channel = MethodChannel('FlutterWebRTC.Method');

  Future<MicrophoneDevice> status({bool last = false}) async {
    // Stock flutter_webrtc 1.8.0 reads unknown calls as maps before returning
    // NotImplemented. A null payload aborts the Windows process at startup.
    try {
      final result = await _channel.invokeMethod<String>(
        'easylinkAudioStatus',
        last ? const {'last': true} : const <String, bool>{},
      );
      return MicrophoneDevice.parse(result);
    } on MissingPluginException {
      return MicrophoneDevice.bridgeMissing;
    }
  }

  Future<bool> command(String action, MicrophoneFeed feed) async {
    return await _channel.invokeMethod<bool>('easylinkOutput', {
          'action': action,
          'connection': feed.source.connection,
          'track': feed.source.track,
          'kind': 'audio',
          'confirmed': action == 'start',
          'muted': feed.muted,
        }) ??
        false;
  }
}

enum MicrophonePhase { idle, checking, starting, live, stopping }

/// Owned by the page, not by the card. Switching to the file pane or to a
/// meeting window must not lose the consent checks and lease renewal.
class WindowsMicrophone extends ChangeNotifier {
  WindowsMicrophone(
    this._feed, {
    MicrophonePlatform platform = const MicrophonePlatform(),
  }) : _platform = platform;

  final MicrophoneFeed? Function() _feed;
  final MicrophonePlatform _platform;
  MicrophonePhase phase = MicrophonePhase.idle;
  MicrophoneDevice device = MicrophoneDevice.unavailable;
  String? message;
  Timer? _timer;
  MicrophoneFeed? _bound;
  int _generation = 0;
  int _inFlight = 0;
  bool _disposed = false;

  bool get idle => phase == MicrophonePhase.idle;
  bool get active =>
      phase == MicrophonePhase.starting || phase == MicrophonePhase.live;
  bool get reserved => active || phase == MicrophonePhase.stopping;
  bool get muted => _bound?.muted == true;

  void _set(MicrophonePhase next) {
    phase = next;
    record(Signal.microphone, [phase.index], 1);
    if (!_disposed) notifyListeners();
  }

  Future<MicrophoneDevice> _probe({bool last = false}) async {
    try {
      return await _platform
          .status(last: last)
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      return MicrophoneDevice.unavailable;
    }
  }

  Timer? _debounce;
  MicrophoneFeed? _resumeOnce;
  static const _routes = MethodChannel('io.easylinklabs.easylink/audio-routes');
  bool _watching = false;

  void watchRoutes() {
    _watching = true;
    _routes.setMethodCallHandler((call) async {
      if (call.method == 'changed') routeChanged();
    });
  }

  void routeChanged() {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (_disposed) return;
      if (idle) {
        unawaited(check());
      } else if (phase != MicrophonePhase.live) {
        routeChanged();
      }
      // Live output has its own native fail-closed route watcher.
    });
  }

  Future<void> check() async {
    if (!idle || _disposed) return;
    _debounce?.cancel();
    _set(MicrophonePhase.checking);
    message = null;
    device = await _probe();
    _set(MicrophonePhase.idle);
    // Only resume an interrupted live lease on the exact same unmuted
    // track. A conflict, source change or explicit stop consumes the retry.
    final previous = _resumeOnce;
    _resumeOnce = null;
    if (!_disposed &&
        previous != null &&
        previous == _feed() &&
        !previous.muted &&
        device == MicrophoneDevice.ready) {
      await start();
    }
  }

  Future<bool> _command(String action, MicrophoneFeed feed) async {
    try {
      return await _platform
          .command(action, feed)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return false;
    }
  }

  /// Only the authorized live session may supply a feed.
  Future<void> start() async {
    if (_disposed || !idle || device != MicrophoneDevice.ready) return;
    final feed = _feed();
    if (feed == null ||
        feed.muted ||
        feed.source.connection.isEmpty ||
        feed.source.connection == 'local' ||
        feed.source.track.isEmpty) {
      return;
    }
    final generation = ++_generation;
    _bound = feed;
    message = null;
    _set(MicrophonePhase.starting);
    if (!active) return;
    final ok = await _command('start', feed);
    if (_disposed || generation != _generation) return;
    if (!ok) return _finish(failed: true);
    _timer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _sync(tick: true),
    );
    _set(MicrophonePhase.live);
    reconcile();
  }

  void reconcile() => _sync(tick: false);

  void _sync({required bool tick}) {
    if (_disposed || !active) return;
    final next = _feed();
    final previous = _bound;
    if (next == null || previous == null || next.source != previous.source) {
      unawaited(stop());
      return;
    }
    // A control transition must never wait for a lease response. The plugin
    // receives commands in FIFO order; stale completions cannot revive a feed.
    final changed =
        previous.muted != next.muted || previous.muteEpoch != next.muteEpoch;
    if (!changed && (!tick || _inFlight > 0)) return;
    _bound = next;
    if (changed &&
        !previous.muted &&
        !next.muted &&
        previous.muteEpoch != next.muteEpoch) {
      // A coalesced mute/unmute must still flush old samples before resuming.
      unawaited(
        _renew((source: next.source, muted: true, muteEpoch: next.muteEpoch)),
      );
    }
    unawaited(_renew(next));
    if (changed && !_disposed) notifyListeners();
  }

  Future<void> _renew(MicrophoneFeed feed) async {
    final generation = _generation;
    _inFlight++;
    final ok = await _command('renew', feed);
    if (_disposed || generation != _generation) return;
    _inFlight--;
    if (!ok) await _finish(failed: true);
  }

  Future<void> stop() {
    _resumeOnce = null;
    return _finish(failed: false);
  }

  Future<void> _finish({required bool failed}) async {
    if (!active) return;
    ++_generation;
    _timer?.cancel();
    _timer = null;
    _inFlight = 0;
    final bound = _bound!;
    _resumeOnce = failed && phase == MicrophonePhase.live ? bound : null;
    _bound = null;
    _set(MicrophonePhase.stopping);
    final failure = failed ? _probe(last: true) : null;
    final stopped = await _command('stop', bound);
    if (failure != null) {
      device = await failure;
      if (device == MicrophoneDevice.ready) {
        message = tr('声音传输中断，请检查手机连接和麦克风后重新开启。');
      }
    } else if (!stopped) {
      message = tr('已停止续传，请确认会议软件中的输入状态。');
    }
    if (!stopped || device != MicrophoneDevice.changed) _resumeOnce = null;
    if (failed &&
        (device == MicrophoneDevice.changed ||
            device == MicrophoneDevice.defaultOutput ||
            device == MicrophoneDevice.defaultCommunications ||
            device == MicrophoneDevice.defaultPlayback)) {
      routeChanged();
    }
    record(Signal.audioOutput, [failed ? 1 : 0, device.index, stopped ? 1 : 0]);
    _set(MicrophonePhase.idle);
  }

  @override
  void dispose() {
    _disposed = true;
    if (_watching) _routes.setMethodCallHandler(null);
    _debounce?.cancel();
    unawaited(stop());
    super.dispose();
  }
}
