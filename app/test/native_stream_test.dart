// Run explicitly against the development CDylib. No device or internet required.
import 'dart:ffi';
import 'dart:io';

import 'package:easylink/native_job.dart';
import 'package:easylink/transfer.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const libraryPath = String.fromEnvironment('EASYLINK_TEST_CORE');

Future<void> waitUntil(bool Function() condition, Transfer controller) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 30)) {
      fail('Timed out. Last event: ${controller.status}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  test(
    'large streaming transfer publishes one verified file without checkpoints',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(libraryPath));
      final root = await Directory.systemTemp.createTemp('el-stream');
      final target = await Directory(p.join(root.path, 'saved')).create();
      final parts = Directory(p.join(root.path, 'cache'));

      final rx = Transfer(core: core, chooseDirectory: () async => target.path);
      final job = core.start({'action': 'fileIdentity'});
      Event? id;
      await waitUntil(() => (id = job.poll()) != null, rx);
      job.close();
      expect(id?['type'], 'fileIdentity');
      final tx = Transfer(core: core, identity: id);
      addTearDown(() async {
        tx.dispose();
        rx.dispose();

        await root.delete(recursive: true);
      });
      final file = File(p.join(root.path, 'movie'));
      final handle = await file.open(mode: FileMode.write);
      await handle.truncate(64 << 20);
      await handle.close();
      await rx.listen();
      await waitUntil(() => rx.fingerprint != null, rx);
      final peer = Peer.fromEvent({
        'alias': rx.alias,
        'endpoint': '127.0.0.1:${rx.listeningPort}',
        'fingerprint': rx.fingerprint,
        'mobile': false,
        'streaming': true,
      });
      await tx.send(peer, [XFile(file.path)]);
      await waitUntil(() => rx.offer != null, rx);
      await rx.accept();
      await waitUntil(() => !tx.sending, tx);
      await waitUntil(() => !rx.downloading, rx);
      expect(tx.retryBatch, isNull, reason: tx.status);
      expect(target.listSync(), hasLength(1));
      expect(File(p.join(target.path, 'movie')).lengthSync(), 64 << 20);
      expect(parts.existsSync(), false);
    },
    skip: libraryPath.isEmpty ? 'Run with EASYLINK_TEST_CORE' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
