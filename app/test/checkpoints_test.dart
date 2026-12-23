import 'dart:io';
import 'package:easylink/checkpoints.dart';
import 'package:easylink/transfer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Retention accepts supported intervals and expires inactive files only',
    () async {
      final tmp = await Directory.systemTemp.createTemp();
      addTearDown(() async {
        Transfer.resumeRoot = null;
        Transfer.retentionHours = 24;
        Transfer.receivingParts = false;
        await tmp.delete(recursive: true);
      });
      final root = await Directory('${tmp.path}/checkpoints-v1').create();
      Transfer.resumeRoot = root.path;
      final pref = File('${tmp.path}/resume-hours');
      await pref.writeAsString('0');
      await loadRetention();
      expect(Transfer.retentionHours, 24);
      await pref.writeAsString('6');
      await loadRetention();
      expect(Transfer.retentionHours, 6);
      final partial = await File(
        '${root.path}/${'a' * 64}.part',
      ).writeAsString('test');
      await partial.setLastModified(
        DateTime.now().subtract(const Duration(hours: 7)),
      );
      Transfer.receivingParts = true;
      expect(await inspectParts(root), (1, 4));
      Transfer.receivingParts = false;
      expect(await inspectParts(root), (0, 0));
    },
  );

  test(
    'Only expired or explicitly cleared private checkpoints are removed',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() async {
        Transfer.receivingParts = false;
        await root.delete(recursive: true);
      });
      File part(String name) =>
          File('${root.path}/$name')..writeAsStringSync('abc');
      final old = part('${'a' * 64}.part');
      old.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 25)),
      );
      final current = part('${'b' * 64}.part');
      final map = part('${'b' * 64}.map');
      final unrelated = part('notes.part');
      expect(await inspectParts(root), (1, 3));
      expect(old.existsSync(), false);
      Transfer.receivingParts = true;
      expect(await inspectParts(root, clear: true), (1, 3));
      Transfer.receivingParts = false;
      final other = part('${'c' * 64}.part');
      expect(await inspectParts(root, clear: true, only: 'b' * 64), (1, 3));
      expect(other.existsSync(), true);
      expect(current.existsSync() || map.existsSync(), false);
      expect(await inspectParts(root, clear: true), (0, 0));
      expect(current.existsSync() || map.existsSync(), false);
      expect(unrelated.existsSync(), true);
    },
  );
}
