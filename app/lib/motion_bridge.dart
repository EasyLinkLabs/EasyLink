import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'inbox.dart' show receivedHandle, waitForSave;
import 'native_job.dart';

class MotionInfo {
  const MotionInfo({
    this.identifier,
    required this.embedded,
    required this.format,
    this.timestampUs,
    this.hdr = false,
  });

  final String? identifier;
  final bool embedded;
  final String format;
  final int? timestampUs;
  final bool hdr;
}

/// All decoding runs on the local core worker. Jobs exchange only metadata
/// with Flutter. Never replace a transfer path with a converted copy.
abstract final class MotionBridge {
  static const targets = <String>[
    'google',
    'xiaomi',
    'samsung',
    'vivo',
    'apple',
    'oppo',
    'oneplus',
    'huawei',
    'honor',
  ];
  static const _apple = MethodChannel('io.easylinklabs.easylink/motion');
  static const _files = MethodChannel('io.easylinklabs.easylink/files');
  static final _previews = <String, Directory>{};
  static Future<void> _tail = Future.value();

  static Future<T> _serial<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<String> _source(String path, List<String> leases) async {
    final id = receivedHandle(path);
    if (id == null) return path;
    await waitForSave(path);
    final value = await (Platform.isAndroid ? _files : _apple)
        .invokeMethod<String>('motionSource', {
          'path': path,
          'id': id,
          'name': p.basename(path),
        });
    if (value == null || !p.isAbsolute(value)) {
      throw const FileSystemException();
    }
    if (Platform.isIOS ||
        (Platform.isAndroid && value.startsWith('/proc/self/fd/'))) {
      leases.add(value);
    }
    return value;
  }

  static Future<Event> _run(
    String path,
    String operation, {
    String? video,
    String? target,
    String? directory,
  }) => _serial(() async {
    final core = NativeCore.load();
    if (core == null) throw UnsupportedError('Motion Photo');
    final leases = <String>[];
    NativeJob? job;
    try {
      job = core.start({
        'action': 'motion',
        'operation': operation,
        'path': await _source(path, leases),
        if (video != null) 'video': await _source(video, leases),
        'target': ?target,
        'directory': ?directory,
      });
      final watch = Stopwatch()..start();
      while (watch.elapsed.inMinutes < 2) {
        final event = job.poll();
        if (event != null) {
          if (event['type'] == 'motion') return event;
          throw FileSystemException(
            event['message'] as String? ?? 'Motion Photo',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 12));
      }
      throw TimeoutException('Motion Photo');
    } finally {
      job?.close();
      for (final path in leases) {
        try {
          if (Platform.isIOS) {
            await _discardPick(path);
          } else {
            await _files.invokeMethod<void>('motionRelease', {'path': path});
          }
        } catch (_) {}
      }
    }
  });

  static Future<MotionInfo?> inspect(String path) async {
    try {
      final event = await _run(path, 'inspect');
      if (event['embedded'] != true && event['identifier'] == null) return null;
      return MotionInfo(
        identifier: event['identifier'] as String?,
        embedded: event['embedded'] == true,
        format: event['format'] as String,
        timestampUs: event['timestampUs'] as int?,
        hdr: event['hdr'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Directory> _work() async {
    final parent = await getApplicationCacheDirectory();
    return parent.createTemp('EasyLinkMotion-');
  }

  static Future<void> _remove(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } catch (_) {}
  }

  static Future<String> preview(String path, {String? video}) async {
    final work = await _work();
    try {
      final result = await _run(
        path,
        'preview',
        video: video,
        directory: work.path,
      );
      final file = (result['paths'] as List).single as String;
      _previews[file] = work;
      return file;
    } catch (_) {
      await _remove(work);
      rethrow;
    }
  }

  static Future<void> release(String temporaryPath) async {
    final work = _previews.remove(temporaryPath);
    if (work != null && !Platform.isWindows) await _remove(work);
  }

  /// External Windows players can hold a preview after the UI returns.
  static Future<void> cleanup() async {
    try {
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      for (final root in [
        await getApplicationCacheDirectory(),
        if (Platform.isIOS || Platform.isMacOS)
          Directory(p.join(Directory.systemTemp.path, 'EasyLinkMotion-Picks')),
      ]) {
        if (!await root.exists()) continue;
        await for (final item in root.list(followLinks: false)) {
          if (item is! Directory) continue;
          final name = p.basename(item.path);
          final picks = p.basename(root.path) == 'EasyLinkMotion-Picks';
          if (picks
              ? !RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(name)
              : !RegExp(r'^EasyLinkMotion-[A-Za-z0-9]{6,}$').hasMatch(name)) {
            continue;
          }
          if ((await item.stat()).modified.isBefore(cutoff)) {
            await _remove(item);
          }
        }
      }
    } catch (_) {}
  }

  static Future<List<String>> _convert(
    String path,
    String? video,
    String target,
    String directory,
  ) async {
    if (!targets.contains(target)) throw ArgumentError.value(target);
    final result = await _run(
      path,
      'export',
      video: video,
      target: target,
      directory: directory,
    );
    return List<String>.from(result['paths'] as List);
  }

  static Future<List<String>> export(
    String path, {
    String? video,
    required String target,
    required String directory,
  }) async {
    if (Platform.isAndroid) {
      final work = await _work();
      try {
        final paths = await _convert(path, video, target, work.path);
        final names = await _files.invokeListMethod<String>('motionPublish', {
          'paths': paths,
        });
        if (names == null || names.length != paths.length) {
          throw const FileSystemException();
        }
        return names;
      } finally {
        await _remove(work);
      }
    }
    final destination = directory.isNotEmpty
        ? directory
        : (await getApplicationDocumentsDirectory()).path;
    return _convert(path, video, target, destination);
  }

  static Future<void> importPhotos(String path, {String? video}) async {
    final work = await _work();
    try {
      final pair = await _convert(path, video, 'apple', work.path);
      await _apple.invokeMethod<void>('importPhotos', {
        'still': pair[0],
        'video': pair[1],
      });
    } finally {
      await _remove(work);
    }
  }

  static final _picks = <String>{};

  static Future<List<String>> pickPhotos() async {
    final paths =
        await _apple.invokeListMethod<String>('pickPhotos') ?? const <String>[];
    _picks.addAll(paths);
    return paths;
  }

  static Future<void> _discardPick(String path) async {
    try {
      final folder = File(path).parent;
      final root = Directory(
        p.join(Directory.systemTemp.path, 'EasyLinkMotion-Picks'),
      );
      if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(p.basename(folder.path)) ||
          !await FileSystemEntity.identical(folder.parent.path, root.path) ||
          await FileSystemEntity.isLink(folder.path)) {
        return;
      }
      await File(path).delete();
      // The other resource of a Live Photo may still be in the transfer queue.
      if (await folder.list().isEmpty) await folder.delete();
    } catch (_) {}
  }

  static Future<void> releasePicked(Iterable<String> paths) {
    if (_picks.isEmpty) return Future.value();
    final selected = paths.where(_picks.remove).toList();
    return _serial(() async {
      for (final path in selected) {
        await _discardPick(path);
      }
    });
  }
}
