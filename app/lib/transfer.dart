import 'diagnostics.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'strings.dart';
import 'apple_discovery.dart';
import 'history.dart';
import 'inbox.dart';
import 'motion_bridge.dart';
import 'motion_photos.dart';
import 'motion_send.dart' as motion;
import 'temporary_files.dart';
import 'native_job.dart';

export 'inbox.dart' show sizeLabel;

String _deviceIcon(Event event) {
  final icon = event['icon'];
  if (icon is String && icon.trim().isNotEmpty) return icon.trim();
  return event['mobile'] == true ? 'phone' : 'desktop';
}

class Peer {
  Peer.fromEvent(Event e)
    : alias = e['alias'] as String,
      endpoint = e['endpoint'] as String,
      fingerprint = e['fingerprint'] as String,
      icon = _deviceIcon(e),
      streaming = e['streaming'] == true,
      motionTarget = motion.motionTarget(e['motionTarget']),
      mobile = e['mobile'] == true;

  final String alias;
  final String endpoint;
  final String fingerprint;
  final String icon;
  final bool streaming;
  final String? motionTarget;
  final bool mobile;
}

class Offer {
  Offer.fromEvent(Event e)
    : id = e['id'] as String,
      alias = e['alias'] as String,
      fingerprint = e['fingerprint'] as String?,
      icon = _deviceIcon(e),
      mobile = e['mobile'] == true,
      files = [
        for (final file in e['files'] as List)
          (name: file['name'] as String, size: file['size'] as int),
      ];

  final String id;
  final String alias;
  final String? fingerprint;
  final String icon;
  final bool mobile;
  final List<({String name, int size})> files;
}

class TransferProgress {
  TransferProgress.fromEvent(Event e)
    : phase = e['phase'] as String,
      bytes = e['bytes'] as int,
      total = e['total'] as int,
      name = e['name'] as String,
      count = e['count'] as int,
      _fileSent =
          e['phase'] == 'send' &&
          e['fileTotal'] is int &&
          e['fileBytes'] == e['fileTotal'];

  int? itemBytes, itemTotal;
  double? average;
  final String phase;
  final int bytes, total, count;
  final String name;
  final bool _fileSent;
  double? _rate;
  bool _stalled = false;

  double? get fraction => total == 0 ? null : (bytes / total).clamp(0.0, 1.0);
  String get label => switch (phase) {
    'hash' => tr('正在检查文件'),
    'receive' => tr('正在接收'),
    _ => tr('正在发送'),
  };

  bool get stalled => _stalled;
  bool get awaitingConfirmation =>
      phase != 'hash' && (bytes >= total || _fileSent);
  double? get bytesPerSecond => _stalled ? null : _rate;
  int? get etaSeconds {
    final rate = bytesPerSecond;
    if (rate == null || total <= bytes) return null;
    return ((total - bytes) / rate).ceil();
  }

  String? get speedLabel {
    final rate = bytesPerSecond;
    if (rate == null) return null;
    return rate < 1 ? tr('不到 1 B/s') : '${sizeLabel(rate.round())}/s';
  }

  String? get etaLabel {
    final seconds = etaSeconds;
    if (seconds == null) return null;
    if (seconds < 60) return tr('预计还需 {0} 秒', [seconds]);
    if (seconds < 3600) return tr('预计还需 {0} 分钟', [(seconds / 60).ceil()]);
    if (seconds >= 86400) return tr('预计还需至少 1 天');
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    return minutes == 0
        ? tr('预计还需 {0} 小时', [hours])
        : tr('预计还需 {0} 小时 {1} 分钟', [hours, minutes]);
  }

  String? get detail {
    if (awaitingConfirmation) {
      return phase == 'receive' ? tr('正在校验并保存文件…') : tr('等待对方确认保存…');
    }
    if (stalled) return tr('暂时没有新进度，请检查两台设备的网络。');
    if (speedLabel == null) return null;
    return '$speedLabel · $etaLabel';
  }
}

/// Whole-batch counters, sampled using a monotonic clock. Hashing, permission
/// waits and writing the final file are not network throughput measurements.
class TransferMeter {
  final _samples = <({int us, int bytes})>[];
  TransferProgress? _last;
  ({int us, int bytes})? _origin;
  static const _window = 3000000;
  static const _minimum = 350000;

  void reset() {
    _origin = null;
    _last = null;
    _samples.clear();
  }

  TransferProgress update(Event event, Duration now) {
    final report = TransferProgress.fromEvent(event);
    report.itemBytes = event['fileBytes'] as int?;
    report.itemTotal = event['fileTotal'] as int?;
    final us = now.inMicroseconds;
    if (_last?.phase != report.phase || report.bytes < (_last?.bytes ?? 0)) {
      _origin = null;
    }
    final start = _origin ??= (us: us, bytes: report.bytes);
    if (us - start.us >= _minimum) {
      report.average = (report.bytes - start.bytes) * 1000000 / (us - start.us);
    }
    final last = _last;
    if (report.phase == 'hash' || report.awaitingConfirmation) {
      reset();
      return report;
    }
    if (last != null &&
        last.phase == report.phase &&
        last.total == report.total &&
        last.count == report.count &&
        report.bytes == last.bytes &&
        us >= _samples.last.us) {
      report._rate = last._rate;
      report._stalled = last.stalled || us - _samples.last.us >= _window;
      return _last = report;
    }
    if (last == null ||
        last.stalled ||
        last.phase != report.phase ||
        last.total != report.total ||
        last.count != report.count ||
        report.bytes < last.bytes ||
        us < _samples.last.us ||
        us - _samples.last.us >= _window) {
      _samples.clear();
    }
    if (_samples.isEmpty || _samples.last.bytes != report.bytes) {
      _samples.add((us: us, bytes: report.bytes));
    }
    while (_samples.length > 1 && us - _samples.first.us > _window) {
      _samples.removeAt(0);
    }
    final elapsed = _samples.last.us - _samples.first.us;
    if (elapsed >= _minimum) {
      final bytes = report.bytes - _samples.first.bytes;
      if (bytes > 0) report._rate = bytes * 1000000.0 / elapsed;
    }
    _last = report;
    return report;
  }

  bool checkStall(Duration now) {
    final last = _last;
    if (last == null ||
        last.stalled ||
        now.inMicroseconds - _samples.last.us < _window) {
      return false;
    }
    last._stalled = true;
    return true;
  }
}

// Preserve the exact approved order. A path may have the same basename as
// another selection. Only a peer acknowledgement retires an entry.
class SendBatch {
  SendBatch(
    this.peer,
    List<XFile> files,
    this.expiresAt, {
    MotionPhotos? selection,
  }) : files = List.unmodifiable(files),
       photos = List.unmodifiable([
         for (final file in files)
           file is motion.StagedMotionFile ? file.photo : selection?[file.path],
       ]),
       _pending = selection?.inspecting == true ? selection : null;
  final Peer peer;
  final List<XFile> files;
  final DateTime? expiresAt;
  // The review, acknowledgements and history all use the same file indices.
  // Never look up a reviewed photo again after the picker has been released.
  final List<MotionPhoto?> photos;
  final MotionPhotos? _pending;
  final _confirmed = <int>{};
  final _inspectionGrace = Stopwatch();

  // Inspection runs alongside original transfers. A fast peer can acknowledge
  // before it finishes. Only defer the final journal snapshot, never the send.
  bool awaitingMotion() {
    if (_pending?.inspecting != true ||
        !_confirmed.any(
          (i) => photos[i] == null && motionCandidate(files[i].path),
        )) {
      return false;
    }
    if (!_inspectionGrace.isRunning) _inspectionGrace.start();
    return _inspectionGrace.elapsed < const Duration(seconds: 2);
  }

  Map<int, MotionPhoto> confirmedMotion() {
    final delivered = {for (final i in _confirmed) files[i].path};
    final marked = <int, MotionPhoto>{};
    for (final i in _confirmed) {
      final photo = photos[i] ?? _pending?[files[i].path];
      if (photo == null) continue;
      // A missing half of an Apple pair is not a playable Live Photo.
      final video = photo.video;
      if (video != null &&
          (!delivered.contains(photo.path) || !delivered.contains(video))) {
        continue;
      }
      marked[i] = photo;
    }
    return marked;
  }

  // Discovery can refresh an address, never the approved identity.
  Peer resolve(Iterable<Peer> nearby) {
    if (expiresAt != null || peer.fingerprint.isEmpty) return peer;
    return nearby.firstWhere(
      (item) => item.fingerprint == peer.fingerprint,
      orElse: () => peer,
    );
  }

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
    return getDirectoryPath(confirmButtonText: tr('保存到这里'));
  }
  return (await inboxFolder()).path;
}

class Transfer extends ChangeNotifier {
  Transfer({
    NativeCore? core,
    AppleDiscovery? discovery,
    Future<String?> Function()? chooseDirectory,
    Future<String?> Function() localTarget = MotionBridge.localTarget,
    String? deviceName,
    this.icon,
    this.identity,
    this.history,
  }) : _core = core ?? NativeCore.load(),
       _discovery = discovery ?? AppleDiscovery.current,
       _localTarget = localTarget,
       alias =
           deviceName ?? tr('易连 {0}', [1000 + Random.secure().nextInt(9000)]),
       _chooseDirectory = chooseDirectory ?? _selectDirectory;

  final NativeCore? _core;
  final AppleDiscovery? _discovery;
  final Future<String?> Function() _localTarget;
  int _generation = 0;
  Timer? _bonjourDeadline;
  final Future<String?> Function() _chooseDirectory;
  String alias;
  String? icon;
  Event? identity;
  final TransferHistory? history;
  final _clock = Stopwatch();
  final _meter = TransferMeter();
  final _fileSizes = <int, int>{};
  final _saved = <int, HistoryFile>{};
  Offer? _incoming;
  Peer? lastSentTo;
  Offer? lastReceivedFrom;
  String? get lastSavedPath => _lastPath;
  final _peers = <Peer>[];
  final _seen = <String>{};
  Timer? _scanTimer;
  _Mode? _mode;
  NativeJob? _job;
  Timer? _ticker;
  bool _disposed = false;
  bool _choosing = false;
  int get _received => _saved.length;
  String? _lastPath;
  String? _receivingId;

  String? _lastConfirmedPeer;
  SendBatch? _batch;
  HistoryEntry? latestResult;
  final _elapsed = Stopwatch();
  Map<int, PendingDownload> _downloads = {};
  Event? _waitingResult;
  final _saving = <String>{};
  static Directory? stagingRoot;
  StagingTicket? _ticket;
  void _discardPending() {
    unawaited(_ticket?.close());
    _ticket = null;
    for (final file in _downloads.values) {
      unawaited(file.finish(false));
    }
    _downloads = {};
    _waitingResult = null;
    _saving.clear();
  }

  Future<void> _prepare(int index, String id) async {
    final incoming = _incoming!;
    final handles = <Map<String, int>?>[];
    final pending = await prepareDownloads([incoming.files[index]], handles);
    final file = pending[0];
    if (_disposed ||
        cancelling ||
        _receivingId != id ||
        incoming != _incoming) {
      if (file != null) await file.finish(false);
      return;
    }
    if (file != null) _downloads[index] = file;
    _job?.command({
      'action': 'prepared',
      'id': id,
      'index': index,
      'handle': handles.firstOrNull,
    });
  }

  Future<void> _publish(int index, String id) async {
    final file = _downloads[index];
    final ok = file != null && await file.finish(true);
    if (!_disposed && _receivingId == id) {
      _job?.command({
        'action': 'published',
        'id': id,
        'index': index,
        'ok': ok,
      });
    }
  }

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

  Future<void> listen() => _begin(_Mode.listen, tr('正在开启接收…'));
  Future<void> scan() => _begin(_Mode.scan, tr('正在查找附近的设备…'));
  Future<void> send(Peer peer, List<XFile> files, {DateTime? expiresAt}) =>
      sendBatch(SendBatch(peer, files, expiresAt));

  Future<void> sendBatch(SendBatch batch) async {
    final SendBatch(:peer, :files, :expiresAt) = batch;
    void discard() => unawaited(
      motion.StagedMotionFile.release(
        files,
        keep: _batch?.files ?? retryBatch?.outstanding ?? const [],
      ),
    );
    if (_disposed || !available || _mode != null || files.isEmpty) {
      return discard();
    }
    lastSentTo = null;
    if (files.length > 512) {
      discard();
      status = tr('一次最多发送 512 个文件，请分批选择。');
      notifyListeners();
      return;
    }
    if (expiresAt != null && !DateTime.now().isBefore(expiresAt)) {
      discard();
      status = tr('收件码已过期，请重新扫码。');
      notifyListeners();
      return;
    }
    _elapsed
      ..reset()
      ..start();
    _batch = batch;
    unawaited(
      prepareSentPreviews(batch.files, () => _batch == batch && !_disposed),
    );
    _discardRetry(keep: files);
    await _begin(_Mode.send, tr('正在检查文件…'), {
      'endpoint': peer.endpoint,
      if (peer.streaming) 'streaming': true,
      'fingerprint': peer.fingerprint,
      'files': [for (final file in files) file.path],
    });
  }

  void _discardRetry({List<XFile> keep = const []}) {
    final old = retryBatch;
    retryBatch = null;
    if (old != null) {
      unawaited(motion.StagedMotionFile.release(old.outstanding, keep: keep));
    }
  }

  void selectionChanged() {
    lastSentTo = null;
    _discardRetry();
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
    final generation = ++_generation;
    record(
      scanning
          ? Signal.discovery
          : sending
          ? Signal.send
          : Signal.listen,
    );
    _clock
      ..reset()
      ..start();
    lastSentTo = null;
    lastReceivedFrom = null;
    _lastPath = null;
    if (receiving) _peers.clear();
    if (scanning) {
      _seen.clear();
      _scanTimer = Timer(const Duration(seconds: 4), () {
        if (!scanning || _disposed) return;
        _update({'type': 'finished'});
        notifyListeners();
      });
    }
    status = message;
    try {
      String? target;
      if (receiving) {
        try {
          target = motion.motionTarget(await _localTarget());
        } catch (_) {
          // Missing platform support must never prevent normal file transfers.
        }
        if (_disposed || _mode != mode || _generation != generation) return;
      }
      if (scanning) unawaited(_setMulticast(true));
      _job = _core!.start({
        'action': mode.name,
        'motionTarget': ?target,
        'alias': alias,
        if (!scanning) ...{'icon': ?icon, 'identity': ?identity},
        ...data,
      });
      if (scanning && _discovery != null) {
        _discovery.browse((event) {
          if (!scanning ||
              _disposed ||
              event['fingerprint'] == identity?['fingerprint']) {
            return;
          }
          _update(event);
          notifyListeners();
        });
      }
      _ticker = Timer.periodic(
        const Duration(milliseconds: 80),
        (_) => _poll(),
      );
    } catch (_) {
      _failed(tr('传输组件启动失败，请重试。'));
    }
    notifyListeners();
  }

  void _poll() {
    bool changed = false;
    final checking = progress?.phase == 'hash';
    try {
      for (int i = 0; i < 32; i++) {
        final e = _waitingResult ?? _job?.poll();
        if (e == null) break;
        final terminal = const {
          'done',
          'error',
          'failed',
          'finished',
        }.contains(e['type']);
        if (e['type'] == 'finished' &&
            !cancelling &&
            _batch?.awaitingMotion() == true) {
          _elapsed.stop();
          _waitingResult = e;
          break;
        }
        if (terminal && _saving.isNotEmpty) {
          _waitingResult = e;
          status = tr('正在保存文件…');
          break;
        }
        _waitingResult = null;
        changed = true;
        _update(e);
        // A completed check and "waiting" often arrive together. Give a
        // visible check one final frame, but don't flash checks that all
        // fit in one poll. The native transfer continues independently.
        if (checking && e['phase'] == 'hash' && progress?.fraction == 1) {
          break;
        }
      }
    } catch (_) {
      _failed(tr('传输组件响应异常，请重试。'));
      changed = true;
    }
    if (_meter.checkStall(_clock.elapsed)) changed = true;
    if (changed && !_disposed) notifyListeners();
  }

  void _clearProgress() {
    progress = null;
    _meter.reset();
  }

  void _record({
    required bool incoming,
    required String peer,
    required int total,
    required List<HistoryFile> confirmed,
    required HistoryResult fallback,
    String? source,
  }) {
    final log = history;
    final result = confirmed.length == total
        ? HistoryResult.completed
        : confirmed.isNotEmpty
        ? HistoryResult.partial
        : fallback;
    latestResult = HistoryEntry(
      elapsedMs: (_elapsed..stop()).elapsedMilliseconds,
      incoming: incoming,
      peer: peer,
      time: DateTime.now(),
      total: total,
      result: result,
      files: confirmed,
    );
    if (result == HistoryResult.completed) {
      final pin = incoming ? _incoming?.fingerprint : lastSentTo?.fingerprint;
      final icon = incoming ? _incoming?.icon : lastSentTo?.icon;
      if (pin != null && icon != null && pin.isNotEmpty) {
        HistoryEntry.sessionIdentity[latestResult!] = (pin: pin, icon: icon);
      }
    }
    if (source != null) HistoryEntry.sessionSource[latestResult!] = source;
    if (log != null) unawaited(log.add(latestResult!));
  }

  void _endSend(HistoryResult fallback) {
    final batch = _batch;
    if (batch == null) return;
    _batch = null;
    final sentMotion = batch.confirmedMotion();
    if (kDebugMode && batch.files.any((file) => motionCandidate(file.path))) {
      debugPrint(
        '[EasyLink 实况] 确认页标记 ${batch.photos.whereType<MotionPhoto>().length}，'
        '已送达 ${batch.confirmed}/${batch.files.length}，'
        '写入发送结果的实况文件 ${sentMotion.length}',
      );
    }
    // Capture the exact selection before the completion page releases it.
    // Both rows of a delivered pair share one set of original access tickets.
    final tickets = <String, Future<String?>?>{};
    Future<String?>? ticket(String? path) => path == null
        ? null
        : tickets.putIfAbsent(path, () => MotionBridge.rememberSent(path));

    HistoryFile sentFile(int index, XFile file) {
      final photo = sentMotion[index];
      final source = photo != null && file is motion.StagedMotionFile
          ? file.source
          : photo;
      return HistoryFile(
        name: file.name,
        sentMotion: photo != null,
        motionTicket: ticket(source?.path),
        motionVideoTicket: ticket(source?.video),
        thumbnail: sentPreview(file),
        size:
            _fileSizes[index] ??
            (file is motion.StagedMotionFile ? file.bytes : null),
      );
    }

    _record(
      incoming: false,
      peer: batch.peer.alias,
      source:
          Platform.isWindows &&
              batch.files.length == 1 &&
              batch.files.single is! motion.StagedMotionFile
          ? batch.files.single.path
          : null,
      total: batch.files.length,
      confirmed: [
        for (final (index, file) in batch.files.indexed)
          if (batch._confirmed.contains(index)) sentFile(index, file),
      ],
      fallback: fallback,
    );
    _fileSizes.clear();
    unawaited(
      motion.StagedMotionFile.release(
        batch.files,
        keep: retryBatch?.outstanding ?? const [],
      ),
    );
  }

  void _endReceive(HistoryResult fallback) {
    final current = _incoming;
    if (current == null) return;
    _record(
      incoming: true,
      peer: current.alias,
      total: current.files.length,
      confirmed: _saved.values.toList(),
      fallback: fallback,
    );
    _incoming = null;
    _discardPending();
    _receivingId = null;
    cancelling = false;
    _clearProgress();
  }

  String _savedSummary() {
    final total = _incoming?.files.length;
    if (_received == 0 || total == null) return '';
    return tr('已保存 {0}/{1} 个文件。', [_received, total]);
  }

  void _failed(String message, {HistoryResult result = HistoryResult.failed}) {
    final batch = _batch;
    if (batch != null && !batch.complete) {
      retryBatch = batch;
      if (batch.confirmed > 0) {
        message = tr('{0} 对方已确认 {1}/{2} 个文件，仅需重传未确认的文件。', [
          message,
          batch.confirmed,
          batch.files.length,
        ]);
      }
    } else if (batch != null) {
      message = tr('对方已确认全部 {0} 个文件，但连接已中断。请与对方核对。', [batch.confirmed]);
    } else if (_incoming != null) {
      message = '$message${_savedSummary()}';
    }
    lastReceivedFrom = null;
    status = message;
    _close(result);
  }

  // Keep raw native errors, file paths and transport URLs out of notices.
  void _nativeFailure(Object? reason) {
    final text = reason.toString();
    record(
      text.contains('超时')
          ? Signal.timeout
          : text.contains('校验')
          ? Signal.checksum
          : text.contains('空间')
          ? Signal.space
          : Signal.failure,
      [_clock.elapsedMilliseconds],
    );
    if (scanning && _discovery != null) {
      // iOS multicast can fail immediately even when Bonjour is permitted.
      // Give DNS-SD the rest of the normal four-second discovery window.
      _job?.close();
      _job = null;
      _scanTimer?.cancel();
      _bonjourDeadline = Timer(const Duration(seconds: 4) - _clock.elapsed, () {
        if (!scanning || _disposed) return;
        if (_seen.isEmpty) {
          _failed(tr('没有找到设备。请允许易连访问本地网络，或尝试扫码。'));
        } else {
          _update({'type': 'finished'});
        }
        notifyListeners();
      });
      return;
    }
    if (scanning) return _failed(tr('无法搜索，请检查局域网权限和网络连接。'));
    if (reason == '保存的文件传输身份无效，请检查安全存储或重新创建设备身份') {
      return _failed(tr('无法验证本机身份。请解锁设备，检查易连的安全存储权限后重试。'));
    }
    if (reason == '无法创建设备证书' || reason == '无法初始化安全连接') {
      return _failed(tr('无法建立安全连接。请检查设备时间，重新打开易连后再试。'));
    }
    if (reason == '设备名称无效') return _failed(tr('设备名称无效。请修改本机名称后再试。'));
    if (receiving) return _failed(tr('接收服务已中断。请检查网络并重新开启接收。'));
    if (reason == '已取消发送' || cancelling) {
      return _failed(tr('已取消发送。'), result: HistoryResult.cancelled);
    }
    if (reason == '对方已拒绝或终止本次传输') {
      return _failed(
        tr('对方拒绝或停止了接收。请与对方确认后再发送。'),
        result: HistoryResult.rejected,
      );
    }
    final message = switch (reason) {
      '等待对方确认超时，请重新发送' => tr('等待接收确认超时。请让对方打开接收页面后重试。'),
      '发送超时，请检查网络连接' => tr('发送超时。请检查两台设备的网络，核对对方已收到的文件后再重试。'),
      '对方正在接收其他文件，请稍后重试' => tr('对方正在接收其他文件，请稍后重试。'),
      '对方要求输入 PIN，当前版本暂不支持' => tr('对方要求输入 PIN，当前版本暂不支持。请让对方使用易链接收。'),
      '请求过于频繁，请稍后重试' => tr('请求过于频繁，请稍后再试。'),
      '文件名无效' || '文件名不适用于其他系统，请重命名后再试' => tr('文件名不适用于接收设备，请重命名后重新选择。'),
      '只支持普通文件' || '只支持普通文件，请勿选择文件夹或链接' => tr('请只选择普通文件，不要选择文件夹或快捷方式。'),
      '无法访问所选文件' ||
      '无法打开所选文件，请检查读取权限' ||
      '无法读取文件信息' ||
      '无法重新读取所选文件' => tr('无法读取文件。请确认文件仍在原处并允许易连读取，再重新选择。'),
      '文件读取失败或已更改，请重新选择' || '文件校验失败，请重新选择并发送' => tr('文件可能已更改。请重新选择文件后发送。'),
      '设备校验码无效' || '对方设备指纹无效，请重新搜索' => tr('无法核对接收设备。请重新查找设备或重新扫码。'),
      '所选文件过大' => tr('所选文件过大，请分批发送。'),
      String text when text.startsWith('对方只接收了 ') => tr('对方只接受了部分文件。'),
      _ => tr('发送中断。请确认两台设备仍在同一网络，并重新核对接收设备和文件。'),
    };
    _failed(message);
  }

  void _receiveFailure(Event event) {
    final id = event['id'];
    final active = downloading && id == _receivingId;
    if (!active && id != offer?.id) return;
    if (offer?.id == id) offer = null;
    final message = event['message'];
    final cancelled = message == '发送方已取消' || message == '已取消接收' || cancelling;
    if (event['code'] == 'insufficient_space') {
      final shortfall =
          (event['required'] as int) - (event['available'] as int);
      status = tr('还差 {0} 空间。请清理空间或更换保存位置，再让对方重发。', [sizeLabel(shortfall)]);
    } else {
      status = switch (message) {
        '发送方已取消' || '发送方已撤回请求' => tr('发送方已取消传输。'),
        '已取消接收' => tr('已取消接收。'),
        '已拒绝接收' => tr('已拒绝接收。'),
        '无法检查所选文件夹的剩余空间，请重新选择' ||
        '无法在接收文件夹中创建临时文件' ||
        '无法写入文件，请确认剩余空间' ||
        '无法保存文件，请确认剩余空间' ||
        '无法保存文件' ||
        '无法保存到所选文件夹，请检查权限和剩余空间' => tr('无法保存文件。请检查文件夹权限和剩余空间，再让对方重发。'),
        '文件名过长或包含无效字符' || '无效文件名' => tr('文件名不合适，请让对方重命名后再发。'),
        '同名文件过多，请选择其他文件夹' => tr('同名文件过多，请更换保存位置后让对方重发。'),
        '文件校验失败，请重新发送' ||
        '收到的数据超过声明大小' ||
        '文件接收不完整' => tr('文件未通过完整性检查，未保存该文件。请让对方重新发送。'),
        '等待文件超时' || '接收文件超时' || '接收请求已过期' => tr('接收超时。请保持两台设备在线，再让对方重发。'),
        _ => tr('接收中断。请检查两台设备的网络，再让对方重发未收到的文件。'),
      };
    }
    if (active) {
      status = '$status${_savedSummary()}';
      _endReceive(cancelled ? HistoryResult.cancelled : HistoryResult.failed);
    }
  }

  void _update(Event e) {
    switch (e['type']) {
      case 'done' || 'finished' || 'sent':
        record(Signal.complete, [_clock.elapsedMilliseconds]);
      case 'offer':
        record(Signal.offer, [_clock.elapsedMilliseconds]);
      case 'error' || 'failed':
        record(Signal.failure, [_clock.elapsedMilliseconds]);
    }
    switch (e['type']) {
      case 'listening':
        listeningPort = e['port'] as int;
        fingerprint = e['fingerprint'] as String;
        _discovery?.publish(
          alias,
          _deviceIcon(e),
          fingerprint!,
          listeningPort!,
        );
        status = null;
      case 'peer':
        final peer = Peer.fromEvent(e);
        if (!_seen.add(peer.fingerprint)) return;
        _peers.removeWhere((e) => e.fingerprint == peer.fingerprint);
        if (_peers.length >= 128) _peers.removeLast();
        if (peer.fingerprint == _lastConfirmedPeer) {
          _peers.insert(0, peer);
        } else {
          _peers.add(peer);
        }
      case 'offer':
        if (downloading) return;
        offer = Offer.fromEvent(e);
        lastReceivedFrom = null;
        _saved.clear();
        _lastPath = null;
        status = tr('请核对文件后决定是否接收。');
      case 'progress':
        if (!cancelling &&
            (sending || downloading && e['id'] == _receivingId)) {
          if (e case {'index': int index, 'fileTotal': int size} when sending) {
            if (index >= 0 && index < _batch!.files.length && size >= 0) {
              _fileSizes[index] = size;
            }
          }
          progress = _meter.update(e, _clock.elapsed);
          record(
            progress!.phase == 'hash'
                ? Signal.hashing
                : sending
                ? Signal.transferring
                : Signal.receiving,
            [
              _clock.elapsedMilliseconds,
              progress!.bytes,
              progress!.total,
              progress!.count,
              progress!.bytesPerSecond?.round(),
            ],
            5,
          );
          status = '${progress!.label} · ${progress!.name}';
        }
      case 'waiting':
        _clearProgress();
        if (!cancelling) status = tr('等待 {0} 确认接收…', [_batch!.peer.alias]);
      case 'sending':
        if (cancelling) return;
        if (progress?.awaitingConfirmation == true) _clearProgress();
        status = tr('正在发送 {0}', [e['name']]);
      case 'sent':
        _batch!.acknowledge(e['index'] as int);
        if (_batch!.complete || progress?.awaitingConfirmation == true) {
          _clearProgress();
        }
        if (!cancelling) status = tr('对方已确认 {0} 个文件', [_batch!.confirmed]);
      case 'prepare':
        if (downloading && e['id'] == _receivingId && !cancelling) {
          unawaited(_prepare(e['index'] as int, _receivingId!));
        }
      case 'publish':
        if (downloading && e['id'] == _receivingId && !cancelling) {
          unawaited(_publish(e['index'] as int, _receivingId!));
        }
      case 'received':
        if (!downloading || e['id'] != _receivingId) return;
        final index = e['index'] as int;
        final item = _incoming!.files[index];
        if (_saved.containsKey(index)) return;
        final download = _downloads.remove(index);
        final String location;
        final String name;
        if (e['direct'] == true) {
          name = item.name;
          location = download!.location;
        } else {
          if (download != null) unawaited(download.finish(false));
          final path = e['path'] as String;
          name = p.basename(path);
          if (Platform.isAndroid || (Platform.isIOS && externalFolder)) {
            location = stageReceived(
              path,
              onFailure: () {
                if (!_disposed) copyFailed?.call();
              },
            );
            _saving.add(location);
            unawaited(
              waitForSave(
                location,
              ).whenComplete(() => _saving.remove(location)),
            );
          } else {
            location = path;
          }
        }
        _saved[index] = HistoryFile(
          name: name,
          path: location,
          size: item.size,
        );
        _lastPath = location;
        if (!cancelling) {
          status = _saving.isEmpty ? tr('已保存 {0}', [name]) : tr('正在保存文件…');
        }
      case 'done':
        if (!downloading || e['id'] != _receivingId) return;
        if (_received != _incoming!.files.length) {
          _receiveFailure({'id': _receivingId, 'message': tr('部分文件未收到')});
          return;
        }
        lastReceivedFrom = _incoming;
        _endReceive(HistoryResult.completed);
        status = Platform.isAndroid || Platform.isIOS
            ? tr('已收到 {0} 个文件，可在传输历史中查看。', [_received])
            : _received == 1
            ? tr('已保存到 {0}', [_lastPath])
            : tr('已收到 {0} 个文件，保存在 {1}', [_received, savedDirectory]);
      case 'error':
        _receiveFailure(e);
      case 'failed':
        _nativeFailure(e['message']);
      case 'finished':
        if (sending) {
          if (!_batch!.complete) {
            _failed(tr('部分文件未获接收确认。请与对方核对后重试。'));
            return;
          }
          lastSentTo = _batch!.peer;
          _lastConfirmedPeer = _batch!.peer.fingerprint;
          status = tr('发送完成，对方已接收 {0} 个文件。', [_batch!.confirmed]);
        } else if (scanning) {
          _peers.removeWhere((peer) => !_seen.contains(peer.fingerprint));
          status = peers.isEmpty
              ? tr('没有找到设备。请确认两端在同一网络，且对方已开启接收。')
              : tr('找到 {0} 台设备，请核对后发送。', [peers.length]);
        } else {
          status = tr('已停止接收。');
        }
        _close();
    }
  }

  String? preferredDirectory;
  VoidCallback? copyFailed;
  bool externalFolder = false;
  Future<void> accept() async {
    final current = offer;
    if (current == null || _choosing) return;
    _choosing = true;
    try {
      final preferred = preferredDirectory;
      if (preferred != null &&
          await FileSystemEntity.type(preferred, followLinks: false) !=
              FileSystemEntityType.directory) {
        preferredDirectory = null;
      }
      if (_disposed || current != offer) return;
      final directory = preferredDirectory ?? await _chooseDirectory();
      if (directory == null || current != offer || _disposed) return;
      if (stagingRoot != null) {
        final ticket = await StagingTicket.start(stagingRoot!, directory);
        if (_disposed || current != offer) {
          await ticket?.close();
          return;
        }
        _ticket = ticket;
      }
      _decide(current, directory);
    } on Exception {
      if (!_disposed && current == offer) {
        status = tr('无法选择保存位置，请检查权限并重试。');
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
      'stagingKey': ?_ticket?.key,
      if (Platform.isAndroid && directory != null) 'onDemand': true,
    });
    offer = null;
    if (ok == true && directory != null) {
      _receivingId = current.id;
      _elapsed
        ..reset()
        ..start();
      _incoming = current;
      _clearProgress();
    }
    if (ok != true) _discardPending();
    status = ok != true
        ? tr('请求已失效，请重新发送。')
        : directory == null
        ? tr('已拒绝接收。')
        : tr('正在接收文件…');
    notifyListeners();
  }

  void cancelTransfer() {
    if (cancelling || (!sending && !downloading)) return;
    if (_job?.command({'action': 'cancel', 'id': ?_receivingId}) == true) {
      cancelling = true;
      _clearProgress();
      status = tr('正在取消…');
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
    lastReceivedFrom = null;
    status = scanning ? null : tr('已停止接收。');
    _close();
    notifyListeners();
  }

  void _close([HistoryResult fallback = HistoryResult.cancelled]) {
    _bonjourDeadline?.cancel();
    _bonjourDeadline = null;
    if (receiving) _discovery?.unpublish();
    _scanTimer?.cancel();
    if (scanning) {
      _peers.removeWhere((p) => !_seen.contains(p.fingerprint));
      _discovery?.stopBrowsing();
    }
    _ticker?.cancel();
    _clock.stop();
    _endSend(fallback);
    _endReceive(fallback);
    _job?.close();
    _job = null;
    if (scanning) unawaited(_setMulticast(false));
    _mode = null;
    fingerprint = null;
    listeningPort = null;
    offer = null;
    _clearProgress();
    cancelling = false;
    _discardPending();
    _receivingId = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    _discardRetry();
    super.dispose();
  }
}
