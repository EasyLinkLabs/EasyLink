import 'diagnostics.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'strings.dart';

/// A grant is bound to the exact received track and connection. A renegotiated
/// track (even one with the same wire ID) requires another local click.
typedef CameraSource = ({String connection, String track, Object identity});
typedef CameraFeed = ({CameraSource source, bool mirror});

class CameraStatus {
  const CameraStatus({
    required this.supported,
    this.controlPath,
    this.canInstall = false,
    this.canUninstall = false,
  });
  final bool supported;
  final String? controlPath;
  final bool canInstall;
  final bool canUninstall;
  bool get installed => controlPath != null;
}

abstract interface class CameraHost {
  Future<String> get ready;
  Future<int> get exited;
  Future<bool> close();
}

class _SessionHost implements CameraHost {
  _SessionHost(this._process) {
    // No user-controlled command, arguments, pipe names or paths. Do not log
    // native diagnostics or include a local account path in UI errors.
    unawaited(_process.stderr.drain<void>().catchError((Object _) {}));
    ready = _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .catchError((Object _) => 'ERROR START');
    unawaited(_process.stdin.done.catchError((Object _) {}));
  }

  final Process _process;
  @override
  late final Future<String> ready;

  @override
  Future<int> get exited => _process.exitCode;

  @override
  Future<bool> close() async {
    try {
      _process.stdin.writeln('stop');
      await _process.stdin.close().timeout(const Duration(seconds: 1));
    } catch (_) {
      // A failed startup may have closed stdin already.
    }
    try {
      return await exited.timeout(const Duration(seconds: 5)) == 0;
    } on TimeoutException {
      _process.kill();
      return false;
    }
  }
}

class CameraPlatform {
  const CameraPlatform();
  static const _channel = MethodChannel('io.easylinklabs.easylink/camera');
  static const _rtc = MethodChannel('FlutterWebRTC.Method');

  Future<CameraStatus> status() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('status');
    if (map == null) throw StateError('No component status');
    return CameraStatus(
      supported: map['supported'] == true,
      canInstall: map['canInstall'] == true,
      canUninstall: map['canUninstall'] == true,
      controlPath: map['installed'] == true
          ? map['controlPath'] as String?
          : null,
    );
  }

  Future<String> setup({required bool install}) async =>
      await _channel.invokeMethod<String>(install ? 'install' : 'uninstall') ??
      'failed';

  Future<CameraHost> serve(String path) async =>
      _SessionHost(await Process.start(path, const ['serve']));

  Future<bool> bridge(String action, CameraFeed feed) async {
    return await _rtc.invokeMethod<bool>('easylinkOutput', {
          'action': action,
          'connection': feed.source.connection,
          'track': feed.source.track,
          'kind': 'video',
          'confirmed': action == 'start',
          'mirror': feed.mirror,
        }) ??
        false;
  }
}

String get _unsupported => tr('虚拟摄像头需要 Windows 11 x64 和媒体功能包。仍可在易连内预览。');
String get _busy => tr('虚拟摄像头正在使用中。请先关闭其他易连实例或正在使用它的应用。');
String get _stream => tr('视频连接已中断。请确认预览画面正常后重新开启。');

String _startupError(String response) {
  final parts = response.split(' ');
  return switch (parts.elementAtOrNull(1)) {
    'UNSUPPORTED' => _unsupported,
    'NOT_INSTALLED' => tr('未找到虚拟摄像头组件，请重新安装组件。'),
    'ACCESS_DENIED' => tr('请在 Windows「隐私和安全性 → 相机」中允许相机访问和桌面应用访问。'),
    'BUSY' => _busy,
    'STREAM' => _stream,
    _ => tr('无法启动虚拟摄像头。请检查 Windows 相机权限，或重新安装组件。'),
  };
}

enum CameraPhase { idle, checking, setup, starting, live, stopping }

/// Owned by the preview session page, including while it displays files or
/// Windows is showing a meeting application. No automatic start or restart.
class WindowsCamera extends ChangeNotifier {
  WindowsCamera(this._feed, {this._platform = const CameraPlatform()});

  final CameraFeed? Function() _feed;
  final CameraPlatform _platform;
  CameraStatus? status;
  CameraPhase phase = CameraPhase.idle;
  String? message;
  bool _disposed = false;
  bool _renewing = false;
  Timer? _lease;
  CameraHost? _host;
  CameraFeed? _bound;
  Future<CameraHost>? _launch;
  bool get idle => phase == CameraPhase.idle;
  bool get active => phase == CameraPhase.live || phase == CameraPhase.starting;

  void _set(CameraPhase value) {
    phase = value;
    record(Signal.camera, [phase.index], 1);
    if (!_disposed) notifyListeners();
  }

  Future<void> check({bool? install}) async {
    if (!idle || _disposed) return;
    message = null;
    _set(install == null ? CameraPhase.checking : CameraPhase.setup);
    try {
      if (install != null) {
        final result = await _platform.setup(install: install);
        message = switch (result) {
          'ok' => null,
          'cancelled' => tr('已取消操作，可以继续预览。'),
          'unsupported' => _unsupported,
          'busy' => _busy,
          'missing' => tr('找不到可信的安装程序，请从官网下载并重新安装易连。'),
          _ => tr('操作未完成，请关闭使用相机的应用后重试。'),
        };
      }
      status = await _platform.status();
    } catch (_) {
      status = null;
      message = tr('无法检查组件，请重新检查或更新易连。');
    } finally {
      _set(CameraPhase.idle);
    }
  }

  Future<bool> _bridge(String action, CameraFeed feed) async {
    try {
      return await _platform
          .bridge(action, feed)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return false;
    }
  }

  bool _current(CameraHost host) =>
      identical(host, _host) && active && !_disposed;

  Future<void> start() async {
    final path = status?.controlPath;
    final feed = _feed();
    if (!idle ||
        _disposed ||
        path == null ||
        status?.supported != true ||
        feed == null) {
      return;
    }
    message = null;
    _bound = feed;
    _set(CameraPhase.starting);
    if (!active) return;
    final launch = _launch = _platform.serve(path);
    try {
      final host = await launch;
      if (!identical(launch, _launch)) return;
      _host = host;
      final line = await host.ready.timeout(const Duration(seconds: 15));
      if (!_current(host)) return;
      if (line != 'READY') {
        await stop(_startupError(line));
        return;
      }
      final current = _feed();
      if (current == null || current.source != feed.source) {
        await stop();
        return;
      }
      _bound = current;
      unawaited(
        host.exited.then((_) {
          if (_current(host)) unawaited(stop(tr('虚拟摄像头意外关闭，请重新开启。')));
        }),
      );
      final ok = await _bridge('start', current);
      if (!_current(host)) return;
      if (!ok) {
        await stop(_stream);
        return;
      }
      _lease = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _renew(host),
      );
      _set(CameraPhase.live);
      reconcile();
    } catch (_) {
      if (identical(launch, _launch)) {
        await stop(tr('虚拟摄像头启动失败，请重新检查组件和系统相机权限。'));
      }
    }
  }

  void reconcile() {
    if (!active) return;
    final feed = _feed();
    if (feed == null || feed.source != _bound?.source) {
      unawaited(stop());
    } else if (phase == CameraPhase.live && _bound?.mirror != feed.mirror) {
      unawaited(_renew(_host!));
    }
  }

  Future<void> _renew(CameraHost host) async {
    if (!_current(host) || _renewing) return;
    final feed = _feed();
    if (feed == null || feed.source != _bound?.source) return stop();
    _renewing = true;
    final ok = await _bridge('renew', feed);
    if (!_current(host)) return;
    _renewing = false;
    if (!ok) return stop(_stream);
    _bound = feed;
    reconcile();
  }

  Future<void> stop([String? reason]) async {
    if (!active) return;
    _lease?.cancel();
    _renewing = false;
    final feed = _bound;
    final launch = _launch;
    _launch = null;
    _host = null;
    _bound = null;
    message = reason;
    _set(CameraPhase.stopping);
    // Revoke the feed immediately, even during a pending process launch.
    final revoke = feed == null ? null : _bridge('stop', feed);
    try {
      final host = await launch;
      if (host != null && !await host.close()) {
        message ??= tr('组件清理未完成。请关闭使用相机的应用后重新检查。');
      }
    } catch (_) {
      message ??= tr('请重新检查虚拟摄像头组件。');
    } finally {
      await revoke;
      _set(CameraPhase.idle);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
