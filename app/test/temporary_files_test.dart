import 'dart:io';
import 'package:easylink/temporary_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'clean interrupted writes and old checkpoints without touching completed files or links',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final done = File('${root.path}/movie.mp4')..writeAsStringSync('ok');
      final partial = File('${root.path}/.easylink-part-ABC123')..createSync();
      final other = File('${root.path}/.easylink-part-family.mp4')
        ..createSync();
      final legacy = File('${root.path}/${"a" * 64}.part')..createSync();
      final map = File('${root.path}/${"a" * 64}.map')..createSync();
      if (!Platform.isWindows) {
        await Link('${root.path}/.easylink-part-xyZ123').create(done.path);
      }
      await cleanParts(root);
      expect(partial.existsSync(), false);
      expect(legacy.existsSync(), true);
      await cleanParts(root, legacy: true);
      expect(legacy.existsSync() || map.existsSync(), false);
      expect(done.readAsStringSync(), 'ok');
      expect(other.existsSync(), true);
    },
  );
  test(
    'startup only removes Windows writes owned by the abandoned session',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final registry = await Directory('${root.path}/registry').create();
      final key = 'c' * 32;
      final marker = File('${registry.path}/write-$key')
        ..writeAsStringSync(root.path);
      final stale = File('${root.path}/.easylink-part-$key-1ab234')
        ..createSync();
      final other = File('${root.path}/.easylink-part-${'d' * 32}-1ab234')
        ..createSync();
      await StagingTicket.recover(registry);
      expect(stale.existsSync(), false);
      expect(marker.existsSync(), false);
      expect(other.existsSync(), true);
      final ticket = await StagingTicket.start(registry, root.path);
      expect(ticket, isNotNull);
      await ticket!.close();
      expect(registry.listSync(), isEmpty);
    },
  );
}
