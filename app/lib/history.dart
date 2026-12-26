import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'strings.dart';

enum HistoryResult { completed, partial, failed, cancelled, rejected }

// A local record identifier, never an Android content URI or a session
// ticket. Only the app-private Android store can resolve it on a user tap.
class SentMotionLink {
  SentMotionLink._(this._history, Object? saved)
    : id = saved is String && _valid.hasMatch(saved) ? saved : _newId();
  static final _valid = RegExp(r'^[a-f0-9]{32}$');
  static final _random = Random.secure();
  static String _newId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  final String id;
  final TransferHistory _history;
  bool get available => _history._linked.contains(id);

  // Only invoked after the user explicitly reselects and verifies a photo.
  Future<bool> reconnect(List<String> tickets) =>
      _history._reconnect(this, tickets);
}

/// Acknowledged files only. An outgoing entry never keeps a source path.
class HistoryFile {
  const HistoryFile({
    required this.name,
    this.path,
    this.size,
    this.thumbnail,
    this.sentMotion = false,
    this.motionTicket,
    this.motionVideoTicket,
    this.motionLink,
  });

  final String name;
  final String? path;
  final int? size;
  // A property of the acknowledged transfer, not permission to reopen a file.
  final bool sentMotion;
  // Opaque, session-only access to the original. Never read from disk.
  final Future<String?>? motionTicket;
  // A paired original needs both grants, even if sent as a single image.
  final Future<String?>? motionVideoTicket;
  final SentMotionLink? motionLink;
  bool get hasMotionSource =>
      motionTicket != null || motionLink?.available == true;
  // Only a rendered square, never the original sender's file or its metadata.
  static const previewEdge = 88;
  final Uint8List? thumbnail;

  static Uint8List? _preview(Object? encoded) {
    if (encoded is! String || encoded.length > 48 * 1024) return null;
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length < 33) return null;
      final header = ByteData.sublistView(bytes);
      if (header.getUint32(0) != 0x89504e47 ||
          header.getUint32(4) != 0x0d0a1a0a ||
          header.getUint32(12) != 0x49484452 ||
          header.getUint32(16) != previewEdge ||
          header.getUint32(20) != previewEdge) {
        return null;
      }
      return bytes;
    } on FormatException {
      return null;
    }
  }

  // Include base64 padding and JSON punctuation in the journal budget.
  int get _previewSize =>
      thumbnail == null ? 0 : 16 + ((thumbnail!.length + 2) ~/ 3) * 4;

  Map<String, Object?> _encode({bool previews = true}) => {
    'name': name,
    'path': ?path,
    'size': ?size,
    if (sentMotion) 'motion': true,
    if (sentMotion && motionLink != null) 'motionRef': motionLink!.id,
    if (previews && thumbnail != null) 'preview': base64Encode(thumbnail!),
  };
}

class HistoryEntry {
  // Live peer identity only. Never persist fingerprints in transfer history.
  static final sessionSource = Expando<String>();
  static final sessionIdentity = Expando<({String pin, String icon})>();
  HistoryEntry({
    required this.incoming,
    this.elapsedMs = 0,
    required this.peer,
    required this.time,
    required this.total,
    required this.result,
    List<HistoryFile> files = const [],
  }) : files = List.unmodifiable(files);

  final int elapsedMs;
  final bool incoming;
  final String peer;
  final DateTime time;
  final int total;
  final HistoryResult result;
  final List<HistoryFile> files;

  int get completed => files.length;
  bool get hasSentMotion => !incoming && files.any((f) => f.sentMotion);
  String get title => switch (files.length) {
    0 => tr('{0} 个文件', [total]),
    1 => files.first.name,
    _ => tr('{0} 等 {1} 个文件', [files.first.name, completed]),
  };
  String get resultLabel => switch (result) {
    HistoryResult.completed => incoming ? tr('已接收') : tr('已发送'),
    HistoryResult.partial => tr('部分完成'),
    HistoryResult.failed => tr('未完成'),
    HistoryResult.cancelled => tr('已取消'),
    HistoryResult.rejected => tr('已拒绝'),
  };

  // No job, peer, offer, progress or error event is serialized directly.
  Map<String, Object> _encode({bool previews = true}) => {
    'incoming': incoming,
    'peer': peer,
    'time': time.millisecondsSinceEpoch,
    if (elapsedMs > 0) 'elapsedMs': elapsedMs,
    'total': total,
    'result': result.name,
    'files': [
      for (final file in files) file._encode(previews: previews && !incoming),
    ],
  };

  late final int _encodedSize = utf8
      .encode(jsonEncode(_encode(previews: false)))
      .length;
  late final int _previewSize = files.fold(
    0,
    (n, file) => n + file._previewSize,
  );

  HistoryEntry _trimPreviews(int budget) {
    if (_previewSize <= budget) return this;
    final kept = <HistoryFile>[];
    for (final file in files) {
      if (file._previewSize > budget) {
        kept.add(
          HistoryFile(
            name: file.name,
            path: file.path,
            size: file.size,
            sentMotion: file.sentMotion,
            motionTicket: file.motionTicket,
            motionVideoTicket: file.motionVideoTicket,
            motionLink: file.motionLink,
          ),
        );
      } else {
        kept.add(file);
        budget -= file._previewSize;
      }
    }
    final copy = HistoryEntry(
      incoming: incoming,
      elapsedMs: elapsedMs,
      peer: peer,
      time: time,
      total: total,
      result: result,
      files: kept,
    );
    sessionSource[copy] = sessionSource[this];
    sessionIdentity[copy] = sessionIdentity[this];
    return copy;
  }

  static final _control = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
  );
  static final _credential = RegExp(
    r'://|(?:token|fingerprint|password|secret|sessionid|pin)\s*[:=]|[a-f0-9]{64}|-----BEGIN ',
    caseSensitive: false,
  );

  // Bound and revalidate local metadata as well as values loaded from disk.
  // A history path is for display only. Opening it requires a fresh user
  // gesture and validation by the inbox, never an automatic file operation.
  static HistoryEntry _decode(
    Object? data, {
    List<HistoryFile>? live,
    TransferHistory? owner,
  }) {
    final map = data as Map;
    final incoming = map['incoming'] as bool;
    final time = DateTime.fromMillisecondsSinceEpoch(map['time'] as int);
    final peer = (map['peer'] as String).trim();
    final result = HistoryResult.values.byName(map['result'] as String);
    final total = map['total'] as int;
    final raw = map['files'] as List;
    if (total < 1 ||
        total > 512 ||
        raw.length > total ||
        time.year < 1970 ||
        time.year > 9999 ||
        (result == HistoryResult.completed) != (raw.length == total) ||
        (result == HistoryResult.partial) !=
            (raw.isNotEmpty && raw.length < total)) {
      throw const FormatException();
    }
    final files = <HistoryFile>[];
    // Two delivered rows produced by one photo share the same original.
    final links = <Future<String?>, SentMotionLink>{};
    for (final (index, item) in raw.indexed) {
      final file = item as Map;
      final name = file['name'] as String;
      final size = file['size'] as int?;
      if (name.trim().isEmpty ||
          name.length > 512 ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\\') ||
          _control.hasMatch(name) ||
          name.startsWith('.easylink-part-') ||
          (size != null && size < 0)) {
        throw const FormatException();
      }
      final path = incoming ? file['path'] as String? : null;
      final safePath =
          path != null &&
          path.length <= 4096 &&
          !_control.hasMatch(path) &&
          p.isAbsolute(path) &&
          p.normalize(path) == path &&
          p.basename(path) == name &&
          !path.startsWith(r'\\') &&
          !path.startsWith('//');
      final sentMotion = !incoming && file['motion'] == true;
      final original = sentMotion && live != null ? live[index] : null;
      SentMotionLink? link;
      if (sentMotion && owner != null) {
        final ticket = original?.motionTicket;
        link = ticket == null
            ? SentMotionLink._(owner, file['motionRef'])
            : links.putIfAbsent(ticket, () => SentMotionLink._(owner, null));
      }
      files.add(
        HistoryFile(
          name: name,
          path: safePath ? path : null,
          size: size,
          sentMotion: sentMotion,
          motionTicket: original?.motionTicket,
          motionVideoTicket: original?.motionVideoTicket,
          motionLink: link,
          thumbnail: incoming ? null : HistoryFile._preview(file['preview']),
        ),
      );
    }
    final safePeer =
        peer.isNotEmpty &&
        peer.length <= 256 &&
        !_control.hasMatch(peer) &&
        !_credential.hasMatch(peer);
    return HistoryEntry(
      incoming: incoming,
      peer: safePeer ? peer : tr('附近设备'),
      time: time,
      elapsedMs: map['elapsedMs'] as int? ?? 0,
      total: total,
      result: result,
      files: files,
    );
  }
}

/// One owner shares this log between the sending and receiving controllers.
/// Reads, writes and clears are serialized, even during startup or shutdown.
class TransferHistory extends ChangeNotifier {
  TransferHistory({
    Future<Directory> Function()? directory,
    MethodChannel? motionChannel,
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _share =
           motionChannel ??
           (Platform.isAndroid
               ? const MethodChannel('io.easylinklabs.easylink/share')
               : null) {
    _pending = ready = _load();
  }

  TransferHistory.memory([Iterable<HistoryEntry> initial = const []])
    : _directory = null,
      _share = null {
    _items = _bounded(
      initial.map((e) => HistoryEntry._decode(e._encode(), live: e.files)),
    );
    _loading = false;
    _pending = ready = Future.value();
  }

  static const limitPerDirection = 50;
  static const _maxBytes = 8 * 1024 * 1024;
  static const _fileName = 'transfer-history-v1.json';
  final Future<Directory> Function()? _directory;
  final MethodChannel? _share;
  TransferHistory? get _linkOwner => _share == null ? null : this;
  Set<String> _linked = const {};
  late final Future<void> ready;
  late Future<void> _pending;
  bool _loading = true;
  bool _disposed = false;
  bool _readFailed = false;
  String? _warning;
  List<HistoryEntry> _items = const [];

  Future<void> get settled => _pending;
  bool get loading => _loading;
  String? get warning => _warning;
  List<HistoryEntry> get entries => _items;
  List<HistoryEntry> get sent =>
      List.unmodifiable(_items.where((e) => !e.incoming));
  List<HistoryEntry> get received =>
      List.unmodifiable(_items.where((e) => e.incoming));

  static List<HistoryEntry> _bounded(Iterable<HistoryEntry> input) {
    final kept = <HistoryEntry>[];
    int sent = 0, received = 0, bytes = 64;
    for (final item in input) {
      if ((item.incoming ? received : sent) >= limitPerDirection) continue;
      if (bytes + item._encodedSize + 1 > _maxBytes) continue;
      bytes += item._encodedSize + 1;
      kept.add(item);
      if (item.incoming) {
        received++;
      } else {
        sent++;
      }
      if (kept.length == 2 * limitPerDirection) break;
    }
    // Keep the full metadata quota. Evict older previews before they could
    // displace transfer records, even after a large multi-file send.
    var remaining = (_maxBytes - bytes).clamp(0, 3 * 1024 * 1024);
    for (var i = 0; i < kept.length; i++) {
      kept[i] = kept[i]._trimPreviews(remaining);
      remaining -= kept[i]._previewSize;
    }
    return List.unmodifiable(kept);
  }

  Future<File> _target() async {
    final dir = await _directory!();
    await dir.create(recursive: true);
    return File(p.join(dir.path, _fileName));
  }

  Future<void> _load() async {
    try {
      final target = await _target();
      final type = await FileSystemEntity.type(target.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await _syncLinks(const []);
        return;
      }
      if (type != FileSystemEntityType.file) throw const FileSystemException();
      if (await target.length() > _maxBytes) throw const FormatException();
      final data = jsonDecode(await target.readAsString());
      if (data is! Map || data['version'] != 1 || data['entries'] is! List) {
        throw const FormatException();
      }
      final parsed = <HistoryEntry>[];
      for (final item in (data['entries'] as List).take(
        2 * limitPerDirection,
      )) {
        try {
          parsed.add(HistoryEntry._decode(item, owner: _linkOwner));
        } catch (_) {
          _warning = tr('部分本机记录已损坏，已跳过。');
        }
      }
      _items = _bounded(parsed);
      await _syncLinks(_items);
    } on FormatException {
      _warning = tr('本机记录已损坏，将从本次传输重新记录。');
    } catch (_) {
      // Do not overwrite a potentially valid log after a permissions error.
      _readFailed = true;
      _warning = tr('暂时无法读取本机记录，新记录仅在本次使用期间可见。');
    } finally {
      _loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  // Transfer history is authoritative. Update grants only after a successful
  // atomic write (or load), including deletions and automatic history eviction.
  Future<void> _syncLinks(
    List<HistoryEntry> items, {
    HistoryEntry? added,
    Map<String, List<String>>? reconnect,
  }) async {
    if (_share == null) return;
    final keep = {
      for (final entry in items)
        for (final file in entry.files)
          if (file.motionLink case final link?) link.id,
    };
    final bind = <String, List<String>>{...?reconnect};
    try {
      if (added != null) {
        for (final file in added.files) {
          final id = file.motionLink?.id;
          if (id == null || !keep.contains(id) || bind.containsKey(id)) {
            continue;
          }
          final still = await file.motionTicket;
          final clip = await file.motionVideoTicket;
          if (still != null &&
              (clip != null || file.motionVideoTicket == null)) {
            bind[id] = [still, ?clip];
          }
        }
      }
      final saved = await _share.invokeListMethod<String>('syncMotionHistory', {
        'keep': keep.toList(),
        'bind': bind,
      });
      _linked = saved?.where(keep.contains).toSet() ?? const {};
    } on Exception {
      // A provider can refuse long-term access. Keep the transfer and its
      // current-session preview usable. A later tap can request reselection.
      _linked = _linked.intersection(keep)..removeAll(bind.keys);
    }
  }

  Future<bool> _reconnect(SentMotionLink link, List<String> tickets) =>
      _enqueue(() async {
        if (_readFailed ||
            !entries.any(
              (entry) =>
                  entry.files.any((file) => identical(file.motionLink, link)),
            )) {
          return false;
        }
        // Pre-upgrade rows first acquire an ID here. Never bind by filename.
        await _store(_items);
        await _syncLinks(_items, reconnect: {link.id: tickets});
        return link.available;
      });

  Future<void> _store(List<HistoryEntry> items) async {
    if (_directory == null) return;
    final target = await _target();
    final temp = File('${target.path}.new');
    if (await temp.exists()) await temp.delete();
    if (items.isEmpty) {
      final type = await FileSystemEntity.type(target.path, followLinks: false);
      if (type != FileSystemEntityType.notFound) await target.delete();
      return;
    }
    final data = jsonEncode({
      'version': 1,
      'entries': [for (final item in items) item._encode()],
    });
    await temp.create(exclusive: true);
    try {
      await temp.writeAsString(data, flush: true);
      await temp.rename(target.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<bool> _enqueue(Future<bool> Function() work) {
    if (_disposed) return Future.value(false);
    final result = _pending.then((_) async {
      try {
        return await work();
      } catch (_) {
        _warning = tr('无法更新本机记录。请检查剩余空间和保存权限。');
        return false;
      } finally {
        if (!_disposed) notifyListeners();
      }
    });
    _pending = result.then((_) {});
    return result;
  }

  Future<bool> add(HistoryEntry entry) => _enqueue(() async {
    final safe = HistoryEntry._decode(
      entry._encode(),
      live: entry.files,
      owner: _linkOwner,
    );
    if (safe.peer == entry.peer) {
      HistoryEntry.sessionSource[safe] = HistoryEntry.sessionSource[entry];
      HistoryEntry.sessionIdentity[safe] = HistoryEntry.sessionIdentity[entry];
    }
    _items = _bounded([safe, ..._items]);
    if (_readFailed) return false;
    await _store(_items);
    await _syncLinks(_items, added: safe);
    _warning = null;
    return true;
  });

  Future<bool> remove(Set<HistoryEntry> selected) => _enqueue(() async {
    if (_readFailed) return false;
    final kept = List<HistoryEntry>.unmodifiable(
      _items.where((e) => !selected.contains(e)),
    );
    await _store(kept);
    await _syncLinks(kept);
    _items = kept;
    _warning = null;
    return true;
  });

  /// Clears metadata only. File payloads and the inbox are untouched.
  Future<bool> clear({bool? incoming}) => _enqueue(() async {
    if (_readFailed && incoming != null) return false;
    final kept = List<HistoryEntry>.unmodifiable(
      _items.where((item) => incoming != null && item.incoming != incoming),
    );
    await _store(kept);
    await _syncLinks(kept);
    _items = kept;
    _readFailed = false;
    _warning = null;
    return true;
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
