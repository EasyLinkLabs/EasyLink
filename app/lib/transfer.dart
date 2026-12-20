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

String sizeLabel(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double size = bytes.toDouble();
  int unit = 0;
  while (size >= 1000 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

class TransferProgress {
  TransferProgress.fromEvent(Event e)
    : phase = e['phase'] as String,
      bytes = e['bytes'] as int,
      total = e['total'] as int,
      name = e['name'] as String,
      count = e['count'] as int;
  final String phase;
  final int bytes, total, count;
  final String name;
  double? get fraction => total == 0 ? null : (bytes / total).clamp(0.0, 1.0);
  String get label => switch (phase) {
    'hash' => '正在检查文件',
    'receive' => '正在接收',
    _ => '正在发送',
  };
}

// Preserve the exact approved order. A path may have the same basename as
// another selection. Only a peer acknowledgement retires an entry.
class SendBatch {
  SendBatch(this.peer, List<XFile> files, this.expiresAt)
    : files = List.unmodifiable(files);
  final Peer peer;
  final List<XFile> files;
  final DateTime? expiresAt;
  final _confirmed = <int>{};
  int get confirmed => _confirmed.length;
  bool get complete => confirmed == files.length;
  void acknowledge(int index) {
    RangeError.checkValidIndex(index, files);
    _confirmed.add(index);
  }

  List<XFile> get outstanding => [
    for (final (i, f) in files.indexed)
      if (!_confirmed.contains(i)) f,
  ];
}

enum _Mode { scan, send, listen }

Future<String?> _selectDirectory() async {
  if (!Platform.isAndroid && !Platform.isIOS) {
    return getDirectoryPath(confirmButtonText: '保存到这里');
  }
  return (await inboxFolder()).path;
}

class Transfer extends ChangeNotifier {
  Transfer({
    NativeCore? core,
    Future<String?> Function()? chooseDirectory,
    String? deviceName,
  }) : _core = core ?? NativeCore.load(),
       alias = deviceName ?? '易连 ${1000 + Random.secure().nextInt(9000)}',
       _chooseDirectory = chooseDirectory ?? _selectDirectory;

  final NativeCore? _core;
  final Future<String?> Function() _chooseDirectory;
  final String alias;
  final _peers = <Peer>[];
  _Mode? _mode;
  NativeJob? _job;
  Timer? _ticker;
  bool _disposed = false;
  bool _choosing = false;
  int _received = 0;
  String? _lastPath;
  String? _receivingId;
  int _incomingCount = 0;
  String? _lastConfirmedPeer;
  SendBatch? _batch;
  SendBatch? retryBatch;
  TransferProgress? progress;
  String? status;
  String? fingerprint;
  Offer? offer;
  int? listeningPort;
  bool cancelling = false;

  bool get available => _core != null;
  bool get receiving => _mode == _Mode.listen;
  bool get downloading => _receivingId != null;
  bool get scanning => _mode == _Mode.scan;
  bool get sending => _mode == _Mode.send;
  List<Peer> get peers => List.unmodifiable(_peers);
  String? get savedDirectory =>
      _lastPath == null ? null : p.dirname(_lastPath!);
  int get completedFiles => _batch?.confirmed ?? _received;

  Future<void> listen() => _begin(_Mode.listen, '正在开启接收…');
  Future<void> scan() => _begin(_Mode.scan, '正在查找附近的设备…');
  Future<void> send(Peer peer, List<XFile> files, {DateTime? expiresAt}) async {
    if (_disposed || !available || _mode != null || files.isEmpty) return;
    if (expiresAt != null && !DateTime.now().isBefore(expiresAt)) {
      status = '收件码已过期，请重新扫码。';
      notifyListeners();
      return;
    }
    _batch = SendBatch(peer, files, expiresAt);
    retryBatch = null;
    await _begin(_Mode.send, '正在检查文件…', {
      'endpoint': peer.endpoint,
      'fingerprint': peer.fingerprint,
      'files': [for (final file in files) file.path],
    });
  }

  void selectionChanged() {
    retryBatch = null;
    if (_mode == null) status = null;
  }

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
      _failed('传输组件启动失败，请重试。');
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
      _failed('传输组件响应异常，请重试。');
      changed = true;
    }
    if (changed && !_disposed) notifyListeners();
  }

  void _failed(String message) {
    final batch = _batch;
    if (batch != null && !batch.complete) {
      retryBatch = batch;
      message = '$message。对方已确认 ${batch.confirmed}/${batch.files.length} 个文件。';
    }
    status = message;
    _close();
  }

  void _update(Event e) {
    switch (e['type']) {
      case 'listening':
        listeningPort = e['port'] as int;
        fingerprint = e['fingerprint'] as String;
        status = null;
      case 'peer':
        final peer = Peer.fromEvent(e);
        if (peer.fingerprint == _lastConfirmedPeer) {
          _peers.insert(0, peer);
        } else {
          _peers.add(peer);
        }
      case 'offer':
        offer = Offer.fromEvent(e);
        _received = 0;
        _lastPath = null;
        status = '请核对文件后决定是否接收。';
      case 'progress':
        if (!cancelling &&
            (sending || downloading && e['id'] == _receivingId)) {
          progress = TransferProgress.fromEvent(e);
          status = '${progress!.label} · ${progress!.name}';
        }
      case 'waiting':
        progress = null;
        status = '等待 ${_batch!.peer.alias} 确认接收…';
      case 'sending':
        status = '正在发送 ${e['name']}';
      case 'sent':
        _batch!.acknowledge(e['index'] as int);
        status = '对方已确认 ${_batch!.confirmed} 个文件';
      case 'received':
        if (e['id'] != _receivingId) return;
        _received++;
        _lastPath = e['path'] as String;
        status = '已保存 ${p.basename(_lastPath!)}';
      case 'done':
        if (e['id'] != _receivingId) return;
        _receivingId = null;
        cancelling = false;
        progress = null;
        status = Platform.isAndroid
            ? '已收到 $_received 个文件。点「收件箱」即可打开或另存。'
            : Platform.isIOS
            ? '已收到 $_received 个文件。请在「文件 → 我的 iPhone → EasyLink → EasyLink」查看。'
            : _received == 1
            ? '已保存到 $_lastPath'
            : '已收到 $_received 个文件，保存在 $savedDirectory';
      case 'error':
        final active = e['id'] == _receivingId;
        if (e['id'] == offer?.id) offer = null;
        if (active) {
          _receivingId = null;
          progress = null;
          cancelling = false;
        }
        if (e['code'] == 'insufficient_space') {
          final shortfall = (e['required'] as int) - (e['available'] as int);
          status = '还差 ${sizeLabel(shortfall)} 空间。请清理空间或更换保存位置，再让对方重发。';
        } else {
          status = e['message'] as String;
          if (active && _received > 0) {
            status = '$status。已保存 $_received/$_incomingCount 个文件。';
          }
        }
      case 'failed':
        _failed(scanning ? '无法搜索，请检查局域网权限和网络连接。' : e['message'] as String);
      case 'finished':
        if (sending) {
          if (!_batch!.complete) {
            _failed('部分文件未获接收确认');
            return;
          }
          _lastConfirmedPeer = _batch!.peer.fingerprint;
          status = '发送完成，对方已接收 ${_batch!.confirmed} 个文件。';
        } else if (scanning) {
          status = peers.isEmpty
              ? '没有找到设备。请确认两端在同一网络，且对方已开启接收。'
              : '找到 ${peers.length} 台设备，请核对后发送。';
        } else {
          status = '已停止接收。';
        }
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
    if (ok == true && directory != null) {
      _receivingId = current.id;
      _incomingCount = current.files.length;
    }
    status = ok != true
        ? '请求已失效，请重新发送。'
        : directory == null
        ? '已拒绝接收。'
        : '正在接收文件…';
    notifyListeners();
  }

  void cancelTransfer() {
    if (cancelling || (!sending && !downloading)) return;
    if (_job?.command({'action': 'cancel', 'id': ?_receivingId}) == true) {
      cancelling = true;
      status = '正在取消…';
      notifyListeners();
    } else {
      _poll();
    }
  }

  void stop() {
    if (sending) {
      cancelTransfer();
      return;
    }
    status = scanning ? null : '已停止接收。';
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
    progress = null;
    cancelling = false;
    _receivingId = null;
    _batch = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    super.dispose();
  }
}
