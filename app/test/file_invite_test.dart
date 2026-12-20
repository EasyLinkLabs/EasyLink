import 'dart:ffi';

import 'package:easylink/file_invite.dart';
import 'package:easylink/native_job.dart';
import 'package:easylink/transfer.dart';
import 'package:flutter_test/flutter_test.dart';

const libraryPath = String.fromEnvironment('EASYLINK_TEST_CORE');

void main() {
  test('invite validation is separate from file and media codes', () {
    final now = DateTime.now();
    final valid =
        'easylink:sender:1:${"a" * 48}:192.168.1.3,10.0.0.2:23456:${"A" * 64}:${now.millisecondsSinceEpoch + 115000}:cGM=';
    expect(FileInvite.parse(valid, now).targets.length, 2);
    for (final value in [
      valid.replaceFirst('sender', 'files'),
      valid.replaceFirst('sender', 'media'),
      valid.replaceFirst('10.0.0.2', '8.8.8.8'),
      valid.replaceFirst('10.0.0.2', 'localhost'),
      valid.replaceFirst('23456', '443'),
      valid.replaceFirst('a' * 48, 'a' * 47),
    ]) {
      expect(() => FileInvite.parse(value, now), throwsFormatException);
    }
    expect(
      () => FileInvite.parse(valid, now.add(const Duration(minutes: 2))),
      throwsFormatException,
    );
  });
  test(
    'one-use desktop invite verifies the phone over mTLS and never auto-sends',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(libraryPath));
      final rx = Transfer(core: core, deviceName: '手机');
      addTearDown(rx.dispose);
      await rx.listen();
      final clock = Stopwatch()..start();
      while (rx.fingerprint == null && clock.elapsed.inSeconds < 15) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      expect(rx.fingerprint, isNotNull);
      final host = await FileInviteHost.create('电脑', core: core);
      addTearDown(host.close);
      Future<String?> reply(String text, {bool skip = false}) =>
          FileInvite.parse(text, DateTime.now()).reply(
            fingerprint: rx.fingerprint!,
            port: rx.listeningPort!,
            alias: rx.alias,
            cancelled: () => skip,
          );
      final invite = FileInvite.parse(host.qrText, DateTime.now());
      expect(await reply(host.qrText, skip: true), isNull);
      await expectLater(
        reply(host.qrText.replaceFirst(invite.secret, '0' * 48)),
        throwsFormatException,
      );
      await expectLater(
        reply(
          host.qrText.replaceFirst(invite.targets.first.fingerprint, '0' * 64),
        ),
        throwsFormatException,
      );
      expect(await reply(host.qrText), '电脑');
      final result = await host.match;
      expect(result!.peer.alias, rx.alias);
      expect(result.peer.fingerprint, rx.fingerprint);
      expect(result.peer.endpoint, endsWith(':${rx.listeningPort}'));
      expect(rx.offer, isNull);
      await expectLater(reply(host.qrText), throwsFormatException);
      final waiting = await FileInviteHost.create('电脑', core: core);
      await waiting.close();
      expect(await waiting.match, isNull);
    },
    skip: libraryPath.isEmpty
        ? 'Needs native test library and private IPv4'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
