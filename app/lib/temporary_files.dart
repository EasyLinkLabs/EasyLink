import 'dart:convert';
import 'dart:math';
import 'package:path/path.dart' as p;
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'update_service.dart' show UpdateTarget;

// Only remove our private, recognisable staging files. Never follow links.
Future<void> cleanParts(
  Directory root, {
  bool legacy = false,
  String? key,
}) async {
  final pattern = legacy
      ? RegExp(r'^[a-f0-9]{64}\.(part|map)$')
      : RegExp(
          r'^\.easylink-part-' +
              (key == null ? '' : '$key-') +
              r'[a-zA-Z0-9]{6}$',
        );
  if (await FileSystemEntity.type(root.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }
  await for (final entry in root.list(followLinks: false)) {
    if (entry is File && pattern.hasMatch(entry.uri.pathSegments.last)) {
      try {
        await entry.delete();
      } on FileSystemException {
        if (key != null) rethrow;
        continue;
      }
    }
  }
}

Future<int> cleanStaleUpdates({bool clear = true}) async {
  if (!Platform.isWindows && !Platform.isAndroid) return 0;
  var size = 0;
  try {
    final root = Platform.isWindows
        ? await getApplicationSupportDirectory()
        : await getTemporaryDirectory();
    final staged = Directory('${root.path}/verified-updates');
    if (!await staged.exists()) return 0;
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    await for (final dir in staged.list(followLinks: false)) {
      if (dir is! Directory ||
          !dir.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('el-update-') ||
          !(await dir.stat()).modified.isBefore(cutoff)) {
        continue;
      }
      final f = File('${dir.path}/${UpdateTarget.local!.fileName}');
      if (await FileSystemEntity.type(f.path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      if (clear) {
        await f.delete();
      } else {
        size += await f.length();
      }
    }
  } on FileSystemException {
    if (!clear) rethrow;
  }
  return size;
}

// Windows can receive into arbitrary folders. Record only the destination
// and a random session prefix, never file names or transfer progress.
class StagingTicket {
  StagingTicket._(this.key, this._marker, this._lock);
  final String key;
  final File _marker;
  final RandomAccessFile _lock;

  static Future<StagingTicket?> start(
    Directory root,
    String destination,
  ) async {
    final random = Random.secure();
    final key = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final marker = File(p.join(root.path, 'write-$key'));
    RandomAccessFile? handle;
    try {
      await root.create(recursive: true);
      await marker.create(exclusive: true);
      handle = await marker.open(mode: FileMode.write);
      await handle.lock(FileLock.exclusive, 0, 1);
      await handle.writeString(destination);
      await handle.flush();
      return StagingTicket._(key, marker, handle);
    } on FileSystemException {
      await handle?.close();
      return null;
    }
  }

  Future<void> close() async {
    try {
      await _lock.close();
      await _marker.delete();
    } on FileSystemException {
      /* Retry at next startup. */
    }
  }

  static Future<void> recover(Directory root) async {
    if (!await root.exists()) return;
    await for (final marker in root.list(followLinks: false)) {
      final match = RegExp(
        r'^write-([a-f0-9]{32})$',
      ).firstMatch(p.basename(marker.path));
      if (marker is! File || match == null) continue;
      try {
        final handle = await marker.open(mode: FileMode.append);
        try {
          // An active receiver in another process holds this range.
          await handle.lock(FileLock.exclusive, 0, 1);
          final length = await handle.length();
          if (length > 0 && length < 131072) {
            await handle.setPosition(0);
            final folder = utf8.decode(await handle.read(length));
            if (p.isAbsolute(folder)) {
              await cleanParts(Directory(folder), key: match[1]);
            }
          }
        } finally {
          await handle.close();
        }
        await marker.delete();
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
    }
  }
}
