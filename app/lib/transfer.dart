import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'inbox.dart';
import 'native_job.dart';

class Peer {
  Peer.fromEvent(Event e)
    : alias = e['alias'] as String,
      endpoint = e['endpoint'] as String,
      fingerprint = e['fingerprint'] as String,
      mobile = e['mobile'] as bool;

  final String alias;
  final String endpoint;
  final String fingerprint;
  final bool mobile;
}

class Offer {
  Offer.fromEvent(Event e)
    : id = e['id'] as String,
      alias = e['alias'] as String,
      fingerprint = e['fingerprint'] as String?,
      files = [
        for (final file in e['files'] as List)
          (name: file['name'] as String, size: file['size'] as int),
      ];

  final String id;
  final String alias;
  final String? fingerprint;
  final List<({String name, int size})> files;
}

enum _Mode { scan, send, listen }

Future<String?> _selectDirectory() async {
  if (!Platform.isAndroid && !Platform.isIOS) {
    return getDirectoryPath(confirmButtonText: '保存到这里');
  }
  return (await inboxFolder()).path;
}

class Transfer extends ChangeNotifier {
  Transfer({NativeCore? core, Future<String?> Function()? chooseDirectory})
    : _core = core ?? NativeCore.load(),
      _chooseDirectory = chooseDirectory ?? _selectDirectory;

  final NativeCore? _core;
  final Future<String?> Function() _chooseDirectory;
  final String alias = '易连 ${1000 + Random.secure().nextInt(9000)}';
  final _peers = <Peer>[];
  _Mode? _mode;
  NativeJob? _job;
  Timer? _ticker;
  bool _disposed = false;
  bool _choosing = false;
  int _sent = 0;
  int _received = 0;
  String? _lastPath;
  String? status;
  String? fingerprint;
  Offer? offer;
  @visibleForTesting
  int? listeningPort;

  bool get available => _core != null;
  bool get receiving => _mode == _Mode.listen;
  bool get scanning => _mode == _Mode.scan;
  bool get sending => _mode == _Mode.send;
  List<Peer> get peers => List.unmodifiable(_peers);

  Future<void> listen() => _begin(_Mode.listen, '正在开启接收…');
  Future<void> scan() => _begin(_Mode.scan, '正在查找附近的设备…');
  Future<void> send(Peer peer, List<XFile> files) =>
      _begin(_Mode.send, '正在检查文件并等待对方确认…', {
        'endpoint': peer.endpoint,
        'fingerprint': peer.fingerprint,
        'files': [for (final file in files) file.path],
      });

  Future<void> _setMulticast(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await const MethodChannel(
        'io.easylinklabs.easylink/discovery',
      ).invokeMethod<void>('setMulticast', enabled);
    } on MissingPluginException {
      // A multicast lock is an Android Wi-Fi optimization.
    } on PlatformException {
      // Try discovery even if a device disallows a multicast lock.
    }
  }

  Future<void> _begin(
    _Mode mode,
    String message, [
    Event data = const {},
  ]) async {
    if (_disposed || !available || _mode != null) return;
    _mode = mode;
    _sent = 0;
    if (scanning || receiving) _peers.clear();
    status = message;
    try {
      if (scanning) unawaited(_setMulticast(true));
      _job = _core!.start({'action': mode.name, 'alias': alias, ...data});
      _ticker = Timer.periodic(
        const Duration(milliseconds: 80),
        (_) => _poll(),
      );
    } catch (_) {
      _close();
      status = '传输组件启动失败，请重试。';
    }
    notifyListeners();
  }

  void _poll() {
    bool changed = false;
    try {
      for (int i = 0; i < 32; i++) {
        final e = _job?.poll();
        if (e == null) break;
        changed = true;
        _update(e);
      }
    } catch (_) {
      _close();
      status = '传输组件响应异常，请重试。';
      changed = true;
    }
    if (changed && !_disposed) notifyListeners();
  }

  void _update(Event e) {
    switch (e['type']) {
      case 'listening':
        listeningPort = e['port'] as int;
        fingerprint = e['fingerprint'] as String;
        status = '接收已开启，等待对方发送文件。';
      case 'peer':
        _peers.add(Peer.fromEvent(e));
      case 'offer':
        offer = Offer.fromEvent(e);
        _received = 0;
        _lastPath = null;
        status = '请核对文件后决定是否接收。';
      case 'sending':
        status = '正在发送 ${e['name']}';
      case 'sent':
        _sent++;
        status = '已发送 $_sent 个文件';
      case 'received':
        _received++;
        _lastPath = e['path'] as String;
        status = '已保存 ${p.basename(_lastPath!)}';
      case 'done':
        offer = null;
        status = Platform.isAndroid
            ? '已收到 $_received 个文件。点「另存已收文件」可保存到下载目录。'
            : _received == 1
            ? '已保存到 $_lastPath'
            : '已收到 $_received 个文件，保存在 ${p.dirname(_lastPath!)}';
      case 'error':
        if (e['id'] == offer?.id) offer = null;
        status = e['message'] as String;
      case 'failed':
        status = scanning ? '无法搜索，请检查局域网权限和网络连接。' : e['message'] as String;
        _close();
      case 'finished':
        status = switch (_mode) {
          _Mode.scan =>
            peers.isEmpty
                ? '没有找到设备。请确认两端在同一网络，且对方已开启接收。'
                : '找到 ${peers.length} 台设备，请核对后发送。',
          _Mode.send => '发送完成，对方已接收 $_sent 个文件。',
          _ => '已停止接收。',
        };
        _close();
    }
  }

  Future<void> accept() async {
    final current = offer;
    if (current == null || _choosing) return;
    _choosing = true;
    try {
      final directory = await _chooseDirectory();
      if (directory == null || current != offer || _disposed) return;
      _decide(current, directory);
    } on Exception {
      if (!_disposed && current == offer) {
        status = '无法选择保存位置，请检查权限并重试。';
        notifyListeners();
      }
    } finally {
      _choosing = false;
    }
  }

  void reject() {
    final current = offer;
    if (current != null) _decide(current, null);
  }

  void _decide(Offer current, String? directory) {
    final ok = _job?.command({
      'action': directory == null ? 'reject' : 'accept',
      'id': current.id,
      'directory': ?directory,
    });
    offer = null;
    status = ok != true
        ? '请求已失效，请重新发送。'
        : directory == null
        ? '已拒绝接收。'
        : '正在接收文件…';
    notifyListeners();
  }

  void stop() {
    status = sending ? '已停止发送。对方可能已收到部分文件。' : '已停止接收。';
    _close();
    notifyListeners();
  }

  void _close() {
    _ticker?.cancel();
    _job?.close();
    _job = null;
    if (scanning) unawaited(_setMulticast(false));
    _mode = null;
    fingerprint = null;
    listeningPort = null;
    offer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    super.dispose();
  }
}
