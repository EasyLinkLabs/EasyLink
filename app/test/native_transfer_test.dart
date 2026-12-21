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
    'FFI + HTTPS: pin, reject, accept, no clobber, binary and empty files',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(libraryPath));
      final root = await Directory.systemTemp.createTemp('easylink-test-');
      final target = await Directory(p.join(root.path, 'saved')).create();
      var choices = 0;
      final rx = Transfer(
        core: core,
        chooseDirectory: () async {
          choices++;
          return target.path;
        },
      );
      final tx = Transfer(core: core);
      addTearDown(() async {
        tx.dispose();
        rx.dispose();
        await root.delete(recursive: true);
      });

      final source = File(p.join(root.path, '照片.dat'));
      final zero = File(p.join(root.path, '空.txt'));
      final old = File(p.join(target.path, '照片.dat'));
      await old.writeAsString('original');
      await source.writeAsBytes(List.generate(600000, (i) => i % 251));
      await zero.create();
      final files = [XFile(source.path), XFile(zero.path)];
      await rx.listen();
      await waitUntil(() => rx.fingerprint != null, rx);
      Peer peer(String pin) => Peer.fromEvent({
        'alias': rx.alias,
        'endpoint': '127.0.0.1:${rx.listeningPort}',
        'fingerprint': pin,
        'mobile': false,
      });

      await tx.send(
        peer(rx.fingerprint!),
        files,
        expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      expect(tx.sending, isFalse);
      expect(tx.status, contains('过期'));
      await tx.send(peer('0' * 64), files);
      await waitUntil(() => !tx.sending, tx);
      expect(tx.status, isNot(contains('发送完成')));
      expect(rx.offer, isNull);
      expect(tx.retryBatch!.outstanding, files);

      final confirmed = peer(rx.fingerprint!);
      if (const bool.fromEnvironment('EASYLINK_TEST_MULTICAST')) {
        await tx.scan();
        await waitUntil(() => !tx.scanning, tx);
        final discovered = tx.peers.where(
          (p) => p.fingerprint == rx.fingerprint,
        );
        // The app should never list its own receiving service. Use the
        // two-process duplex harness to exercise multicast discovery.
        expect(discovered, isEmpty, reason: tx.status);
      }
      await tx.send(confirmed, files);
      await waitUntil(() => rx.offer != null || !tx.sending, tx);
      expect(rx.offer?.alias, tx.alias, reason: tx.status);
      expect(rx.offer?.files, hasLength(2));
      expect(target.listSync(), hasLength(1));
      rx.reject();
      await waitUntil(() => !tx.sending, tx);
      expect(tx.status, isNot(contains('发送完成')));
      expect(target.listSync(), hasLength(1));

      final retry = tx.retryBatch!;
      expect(retry.outstanding, files);
      await tx.send(retry.peer, retry.outstanding);
      await waitUntil(() => rx.offer != null || !tx.sending, tx);
      expect(rx.offer, isNotNull, reason: tx.status);
      rx.preferredDirectory = target.path;
      await rx.accept();
      expect(choices, 0);
      await waitUntil(() => !tx.sending, tx);
      expect(tx.status, contains('发送完成'), reason: rx.status);
      await waitUntil(() => rx.status!.contains('已收到 2'), rx);
      expect(tx.retryBatch, isNull);
      expect(rx.downloading, isFalse);
      expect(rx.savedDirectory, target.path);
      expect(await old.readAsString(), 'original');
      final copy = File(p.join(target.path, '照片 (1).dat'));
      expect(
        await copy.readAsBytes(),
        orderedEquals(await source.readAsBytes()),
      );
      expect(await File(p.join(target.path, '空.txt')).length(), 0);
      expect(target.listSync(), hasLength(3));
      rx.stop();
      expect(rx.receiving, isFalse);
    },
    skip: libraryPath.isEmpty
        ? 'Requires --dart-define=EASYLINK_TEST_CORE=<path>'
        : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
