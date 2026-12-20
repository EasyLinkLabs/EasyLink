import 'dart:io';

import 'package:easylink/inbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('only completed regular files are listed for export', () async {
    final root = await Directory.systemTemp.createTemp('easy-inbox-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File(p.join(root.path, '文件.txt')).create();
    await File(p.join(root.path, '.easylink-part-1234')).create();
    await Directory(p.join(root.path, 'folder')).create();
    if (!Platform.isWindows) {
      await Link(p.join(root.path, 'link')).create(file.path);
    }
    expect((await savedFiles(root)).single.path, file.path);
  });
}
