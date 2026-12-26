import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
    this.directTargets = const {},
    this.still,
    this.nonstandardAudio = false,
    this.movieMime,
  });

  final String? identifier;
  final bool embedded;
  final String format;
  final int? timestampUs;
  final bool hdr;
  final Set<String> directTargets;
  final String? still, movieMime;
  final bool nonstandardAudio;
}

/// All decoding runs on the local core worker. Jobs exchange only metadata
/// with Flutter. Derivatives are tracked separately from originals.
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
  static const _share = MethodChannel('io.easylinklabs.easylink/share');
  static final _previews = <String, Directory>{};
  static Future<void>? _tail;

  // Inject the motion worker independently of the host OS in integration tests.
  @visibleForTesting
  static NativeCore? debugInspectionCore;

  // Only accept the two forms created by Android's ShareBridge. Neither
  // paths nor access tickets are ever taken from the on-disk send journal.
  static bool _androidSource(String path) =>
      p.posix.isAbsolute(path) &&
      !path.startsWith('//') &&
      !path.contains('\u0000') &&
      p.posix.normalize(path) == path &&
      (path.startsWith('/proc/self/fd/') ||
          p.posix.basename(p.posix.dirname(p.posix.dirname(path))) == 'shares');

  // Enqueue before the picker release on the same serialized Android channel.
  static Future<String?>? rememberSent(String path) {
    if (defaultTargetPlatform != TargetPlatform.android ||
        !_androidSource(path)) {
      return null;
    }
    return _share
        .invokeMethod<String>('rememberMotion', path)
        .onError<Exception>((_, _) => null);
  }

  static Future<String?> reopenSent(String ticket) async {
    final path = await _share.invokeMethod<String>('reopenMotion', ticket);
    return path != null && _androidSource(path) ? path : null;
  }

  static Future<List<String>> reopenSaved(String id) async {
    final paths = await _share.invokeListMethod<String>(
      'reopenSavedMotion',
      id,
    );
    return _checkedSelection(paths);
  }

  // A fresh, explicit selection is for history only, never the send queue.
  static Future<List<String>> pickSentPreview() async {
    final paths = await _files.invokeListMethod<String>('pickMedia');
    return _checkedSelection(paths);
  }

  static Future<List<String>> _checkedSelection(List<String>? paths) async {
    if (paths == null) return const [];
    if (!paths.every(_androidSource)) {
      await releaseSent(paths.where(_androidSource).toList());
      throw const FileSystemException();
    }
    return paths;
  }

  static Future<void> releaseSent(List<String> paths) async {
    if (paths.isEmpty) return;
    // The user can close the preview while the worker is still extracting.
    await _tail;
    try {
      await _share.invokeMethod<void>('release', paths);
    } on Exception {
      // The activity also closes any remaining descriptors on teardown.
    }
  }

  // Only format names are exchanged. Never transmit Android Build fields.
  static Future<String?> localTarget() async {
    if (Platform.isIOS || Platform.isMacOS) return 'apple';
    if (!Platform.isAndroid) return null;
    try {
      final value = await _files.invokeMethod<String>('motionTarget');
      return targets.contains(value) && value != 'apple' ? value : null;
    } on Exception {
      return null;
    }
  }

  static Future<String?> peerTarget(String endpoint, String fingerprint) async {
    NativeJob? job;
    try {
      final core = NativeCore.load();
      if (core == null) return null;
      job = core.start({
        'action': 'verify',
        'endpoint': endpoint,
        'fingerprint': fingerprint.toUpperCase(),
      });
      final watch = Stopwatch()..start();
      while (watch.elapsed < const Duration(seconds: 8)) {
        final event = job.poll();
        if (event != null) {
          final value = event['motionTarget'];
          if (event['type'] != 'peer' ||
              event['endpoint'] != endpoint ||
              event['fingerprint'] != fingerprint.toUpperCase() ||
              value is! String ||
              !targets.contains(value)) {
            return null;
          }
          return value;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } on Exception {
      // Old peers and unavailable endpoints retain the original format.
    } finally {
      job?.close();
    }
    return null;
  }

  static Future<T> _serial<T>(Future<T> Function() work) {
    final result = (_tail ?? Future<void>.value()).then((_) => work());
    final done = _tail = result.then<void>((_) {}, onError: (Object _) {});
    // Don't retain a completed worker's zone after the queue drains.
    unawaited(
      done.then((_) {
        if (identical(_tail, done)) _tail = null;
      }),
    );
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
    final core =
        (operation == 'inspect' ? debugInspectionCore : null) ??
        NativeCore.load();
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
      // Keep descriptors and temporary storage alive until the worker ends.
      // A healthy multi-GB export can take minutes on external storage.
      while (true) {
        final event = job.poll();
        if (event != null) {
          if (event['type'] == 'motion') return event;
          throw FileSystemException(
            event['message'] as String? ?? 'Motion Photo',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 12));
      }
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
      // Keep metadata for explicit PhotoKit/manual pairs even if an ID
      // is absent. MotionPhotos still requires evidence to link two files.
      if (event['embedded'] != true &&
          event['identifier'] == null &&
          event['movie'] == null &&
          event['still'] == null) {
        return null;
      }
      return MotionInfo(
        identifier: event['identifier'] as String?,
        embedded: event['embedded'] == true,
        format: event['format'] as String? ?? '',
        directTargets: (event['directTargets'] as List? ?? const [])
            .whereType<String>()
            .where(targets.contains)
            .toSet(),
        still: event['still'] as String?,
        movieMime: event['movie'] as String?,
        nonstandardAudio: event['audio'] == 'nonstandard',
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
    if (NativeCore.load() == null) throw UnsupportedError('Motion Photo');
    final work = await _work();
    try {
      final result = await _run(
        path,
        'preview',
        video: video,
        directory: work.path,
      );
      final file = (result['paths'] as List).single as String;
      if (!p.equals(p.dirname(file), work.path) ||
          !const {'.mp4', '.mov'}.contains(p.extension(file).toLowerCase())) {
        throw const FileSystemException();
      }
      _previews[file] = work;
      return file;
    } catch (_) {
      await _remove(work);
      rethrow;
    }
  }

  static Future<void> release(String temporaryPath) async {
    final work = _previews.remove(temporaryPath);
    if (work != null) await _remove(work);
  }

  /// Reclaim abandoned conversion jobs after a crash or forced shutdown.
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

  static final _staged = <String, Directory>{};

  /// Only paths issued by this method are eligible for release. A two-file
  /// pair may have a single pending retry after its other half was delivered.
  static Future<List<String>> stage(
    String path, {
    String? video,
    required String target,
  }) async {
    final work = await _work();
    try {
      final paths = await _convert(path, video, target, work.path);
      if (paths.length != (target == 'apple' ? 2 : 1) ||
          paths.any((file) => !p.equals(p.dirname(file), work.path))) {
        throw const FileSystemException();
      }
      for (final file in paths) {
        _staged[file] = work;
      }
      return paths;
    } catch (_) {
      await _remove(work);
      rethrow;
    }
  }

  static Future<void> releaseStaged(Iterable<String> paths) async {
    final expired = paths.toSet();
    for (final path in expired) {
      final folder = _staged.remove(path);
      if (folder == null) continue;
      if (_staged.containsValue(folder)) {
        try {
          await File(path).delete();
        } on FileSystemException {
          // The directory is reclaimed on final release or startup.
        }
      } else {
        await _remove(folder);
      }
    }
  }

  static Future<String> saveToGallery(
    String path, {
    String? video,
    required String target,
  }) async {
    if (target == 'apple') throw ArgumentError.value(target);
    final work = await _work();
    try {
      final paths = await _convert(path, video, target, work.path);
      final names = await _files.invokeListMethod<String>('motionPublish', {
        'paths': [paths.single],
        'gallery': true,
      });
      if (names == null || names.length != 1) throw const FileSystemException();
      return names.single;
    } finally {
      await _remove(work);
    }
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
