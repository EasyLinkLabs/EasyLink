import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'strings.dart';

enum MacKind {
  video('camera', '摄像头', 'EasyLink Camera'),
  audio('microphone', '麦克风', 'EasyLink Microphone');

  const MacKind(this.statusKey, this._label, this.nameInApps);
  final String statusKey;
  final String _label;
  String get label => tr(_label);
  final String nameInApps;
}

enum MacDevice {
  ready,
  missing,
  unsigned,
  needsApproval,
  needsRestart,
  unsupported,
  busy,
  unavailable;

  static MacDevice parse(Object? value) {
    for (final status in values) {
      if (value == status.name) return status;
    }
    return unavailable;
  }
}

enum MacPhase { idle, checking, setup, starting, live, stopping }

/// Identity is the actual received track object. Even a second track with
/// identical SDP identifiers needs a fresh user action.
typedef MacSource = ({String connection, String track, Object identity});

class MacFeed {
  const MacFeed(
    this.source, {
    this.mirror = false,
    this.muted = false,
    this.muteEpoch = 0,
  });
  final MacSource source;
  final bool mirror;
  final bool muted;
  final int muteEpoch;

  bool matches(MacFeed? other) =>
      other != null &&
      source.connection == other.source.connection &&
      source.track == other.source.track &&
      identical(source.identity, other.source.identity);
}

/// The app host knows about signature and extension approval. The media
/// plugin independently checks whether the matching device can be opened.
class MacDevices {
  static const host = MethodChannel('io.easylinklabs.easylink/macOutput');
  static const audio = MethodChannel('EasyLink.AudioOutput');
  static const video = MethodChannel('EasyLink.VideoOutput');

  Future<Map<String, dynamic>?>? _pending;

  void onHidden(VoidCallback? callback) {
    host.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method != 'hidden') throw MissingPluginException();
              callback();
            },
    );
  }

  Future<Map<String, dynamic>?> _read() async {
    try {
      return await host
          .invokeMapMethod<String, dynamic>('status')
          .timeout(const Duration(seconds: 12));
    } finally {
      _pending = null;
    }
  }

  Future<MacDevice> installation(MacKind kind) async {
    final bundle = await (_pending ??= _read());
    return MacDevice.parse(bundle?[kind.statusKey]);
  }

  Future<MacDevice> bridgeStatus(MacKind kind, {bool last = false}) async {
    final mic = kind == MacKind.audio;
    final device = await (mic ? audio : video)
        .invokeMethod<String>(
          mic ? 'easylinkAudioStatus' : 'easylinkVideoStatus',
          last ? const {'last': true} : null,
        )
        .timeout(const Duration(seconds: 3));
    final result = MacDevice.parse(device);
    // Only the host can report an extension eligible for installation.
    if (!mic && result == MacDevice.missing) return MacDevice.unavailable;
    return result;
  }

  Future<bool> command(MacKind kind, String action, MacFeed feed) async {
    final mic = kind == MacKind.audio;
    return await (mic ? audio : video)
            .invokeMethod<bool>('easylinkOutput', {
              'action': action,
              'kind': kind.name,
              'confirmed': action == 'start',
              'connection': feed.source.connection,
              'track': feed.source.track,
              if (mic) 'muted': feed.muted else 'mirror': feed.mirror,
            })
            .timeout(const Duration(seconds: 2)) ==
        true;
  }
}

/// Page-owned, independent leases. No status change or setup completion
/// invokes start. Only the live session's start button can request output.
class MacOutput extends ChangeNotifier {
  MacOutput(this.kind, this._devices, this._feed);

  final MacKind kind;
  final MacDevices _devices;
  final MacFeed? Function() _feed;
  MacDevice device = MacDevice.unavailable;
  MacPhase phase = MacPhase.idle;
  String? message;
  Timer? _lease;
  int _generation = 0;
  int _pendingRenewals = 0;
  bool _disposed = false;
  bool _issued = false;
  bool _installed = false;
  MacFeed? _bound;

  bool get idle => phase == MacPhase.idle;
  bool get live => phase == MacPhase.live;
  bool get active => phase == MacPhase.starting || live;
  bool get reserved => active || phase == MacPhase.stopping;
  bool get muted => _bound?.muted == true;
  // Keep the opt-out available even if the signed, installed extension
  // cannot currently open a stream.
  bool get canDisable =>
      kind == MacKind.video && idle && _installed && _feed() == null;

  void _set(MacPhase value) {
    phase = value;
    if (!_disposed) notifyListeners();
  }

  Future<MacDevice> _probe({bool last = false}) async {
    try {
      if (!last) {
        _installed = false;
        final host = await _devices.installation(kind);
        if (host != MacDevice.ready) return host;
        _installed = true;
      }
      return await _devices.bridgeStatus(kind, last: last);
    } catch (_) {
      return MacDevice.unavailable;
    }
  }

  Future<void> check() async {
    if (_disposed || !idle) return;
    message = null;
    _set(MacPhase.checking);
    device = await _probe();
    _set(MacPhase.idle);
  }

  Future<void> configure({required bool enable}) async {
    if (_disposed ||
        !idle ||
        kind != MacKind.video ||
        (enable ? device != MacDevice.missing : !canDisable)) {
      return;
    }
    message = null;
    _installed = false;
    _set(MacPhase.setup);
    try {
      final response = await MacDevices.host
          .invokeMethod<String>(enable ? 'enable' : 'disable', {
            'kind': kind.name,
          })
          .timeout(const Duration(seconds: 12));
      device = MacDevice.parse(response);
      if (!_disposed && device == MacDevice.ready) device = await _probe();
    } catch (_) {
      device = MacDevice.unavailable;
      message = tr('未能确认扩展状态，请完成系统提示后重新检查。');
    }
    _set(MacPhase.idle);
  }

  Future<void> settings() async {
    if (_disposed || !idle) return;
    _set(MacPhase.setup);
    try {
      final response = await MacDevices.host
          .invokeMethod<String>('settings', {'kind': kind.name})
          .timeout(const Duration(seconds: 5));
      if (response != 'opened') throw StateError('No settings pane');
      message = null;
    } catch (_) {
      message = kind == MacKind.audio
          ? tr('请手动打开「系统设置 → 声音 → 输入」。')
          : tr('请打开「系统设置」，搜索「相机扩展」。');
    }
    _set(MacPhase.idle);
  }

  Future<bool> _command(String action, MacFeed feed) async {
    try {
      return await _devices.command(kind, action, feed);
    } catch (_) {
      return false;
    }
  }

  Future<void> start() async {
    if (_disposed || !idle || device != MacDevice.ready) return;
    final feed = _feed();
    if (feed == null ||
        feed.muted ||
        feed.source.connection.isEmpty ||
        feed.source.connection == 'local' ||
        feed.source.track.isEmpty) {
      return;
    }
    final token = ++_generation;
    _bound = feed;
    message = null;
    _set(MacPhase.starting);
    final status = await _probe();
    if (_disposed || token != _generation) return;
    device = status;
    final current = _feed();
    if (device != MacDevice.ready ||
        current == null ||
        !feed.matches(current) ||
        current.muted ||
        feed.muteEpoch != current.muteEpoch) {
      return stop();
    }
    _bound = current;
    _issued = true;
    final ok = await _command('start', current);
    if (_disposed || token != _generation) return;
    if (!ok) return _stop(failed: true);
    _lease = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _sync(tick: true),
    );
    _set(MacPhase.live);
    reconcile();
  }

  void reconcile() => _sync(tick: false);

  void _sync({required bool tick}) {
    if (_disposed || !active) return;
    final feed = _feed();
    final last = _bound;
    if (last == null || feed == null || !last.matches(feed)) {
      unawaited(stop());
      return;
    }
    final epochChanged = last.muteEpoch != feed.muteEpoch;
    if (!_issued) {
      if (feed.muted || epochChanged) unawaited(stop());
      return;
    }
    // Do not hold back a mute, revoke or mirror change behind a pending
    // renewal. MethodChannel sends commands to the native plugin in order.
    final changed =
        last.mirror != feed.mirror || last.muted != feed.muted || epochChanged;
    if (!changed && (!tick || _pendingRenewals != 0)) return;
    _bound = feed;
    if (epochChanged && !last.muted && !feed.muted) {
      unawaited(_renew(MacFeed(feed.source, muted: true)));
    }
    unawaited(_renew(feed));
    if (changed && !_disposed) notifyListeners();
  }

  Future<void> _renew(MacFeed feed) async {
    final token = _generation;
    _pendingRenewals++;
    final ok = await _command('renew', feed);
    if (_disposed || token != _generation) return;
    _pendingRenewals--;
    if (!ok) await _stop(failed: true);
  }

  Future<void> stop() => _stop(failed: false);

  Future<void> _stop({required bool failed}) async {
    if (!active) return;
    ++_generation;
    _lease?.cancel();
    _lease = null;
    _pendingRenewals = 0;
    final previous = _bound!;
    _bound = null;
    if (!_issued) return _set(MacPhase.idle);
    _issued = false;
    _set(MacPhase.stopping);
    final failure = failed ? _probe(last: true) : null;
    final ok = await _command('stop', previous);
    if (failure != null) {
      device = await failure;
      if (device == MacDevice.ready) message = tr('传输已中断。请检查手机连接，再手动开启。');
    } else if (!ok) {
      device = MacDevice.unavailable;
      message = tr('未能确认设备已关闭，请检查会议软件中的输入。');
    }
    _set(MacPhase.idle);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
