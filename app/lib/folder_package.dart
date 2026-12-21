import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'strings.dart';

/// A private, disposable snapshot. Never write into the selected directory.
Future<File> packFolder(String source) => Isolate.run(() async {
  if (await FileSystemEntity.type(source, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw FileSystemException(tr('请选择普通文件夹。'));
  }
  final root = Directory(await Directory(source).resolveSymbolicLinks());
  final scratch = await Directory.systemTemp.createTemp('easylink-folder-');
  try {
    final name = p.basename(root.path);
    if (name.isEmpty ||
        name.contains(RegExp(r'[/\\:]')) ||
        p.isWithin(root.path, await scratch.resolveSymbolicLinks())) {
      throw FileSystemException(tr('请选择临时目录以外的普通文件夹。'));
    }
    final zip = File(p.join(scratch.path, '$name.zip'));
    final encoder = ZipFileEncoder()..create(zip.path, level: 1);
    var count = 0;
    try {
      await encoder.addDirectory(
        root,
        followLinks: false,
        level: 1,
        filter: (entry, _) {
          if (++count > 20000) throw FileSystemException(tr('文件过多，请分批发送。'));
          if (entry is Link) {
            throw FileSystemException(tr('文件夹中包含链接，请移除链接后再试。'));
          }
          if (p.basename(entry.path).contains(RegExp(r'[\\:]'))) {
            throw FileSystemException(tr('文件名包含不支持的字符。'));
          }
          return ZipFileOperation.include;
        },
      );
    } finally {
      await encoder.close();
    }
    if (count == 0) throw FileSystemException(tr('文件夹是空的。'));
    return zip;
  } catch (_) {
    await scratch.delete(recursive: true);
    rethrow;
  }
});

Future<void> discardPackage(File zip) async {
  try {
    await zip.delete();
    await zip.parent.delete();
  } on FileSystemException {
    // The OS may already have reclaimed the temporary file.
  }
}
