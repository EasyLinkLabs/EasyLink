import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:easylink/media_signal.dart';
import 'package:easylink/native_job.dart';
import 'package:flutter_test/flutter_test.dart';

const libraryPath = String.fromEnvironment('EASYLINK_TEST_CORE');

void main() {
  test(
    'media invitation rejects stale, public, ambiguous or file targets',
    () async {
      final valid = {
        'protocol': 'EasyLink/media/1',
        'hosts': ['192.168.1.2'],
        'pin': 'A' * 64,
        'port': 33000,
        'alias': '电脑',
        'expiry': DateTime.now().millisecondsSinceEpoch + 60000,
      };
      final nearby = {'A' * 64: jsonEncode(valid), 'other': 'untouched'};
      final qr = jsonEncode({
        ...valid,
        'hosts': ['192.168.1.2', '192.168.1.3'],
      });
      expect(MediaSignal.takeInvitation(qr, nearby), '电脑');
      expect(nearby, {'other': 'untouched'});
      for (final bad in [
        {
          'hosts': ['8.8.8.8'],
        },
        {
          'hosts': ['127.0.0.1'],
        },
        {
          'hosts': ['::1'],
        },
        {
          'hosts': ['192.168.1.2', 'example.com'],
        },
        {'pin': 'A' * 63},
        {'expiry': 0},
        {'port': 443},
        {'alias': 'a\nb'},
        {'protocol': 'file'},
      ]) {
        expect(
          () => MediaSignal.takeInvitation(
            jsonEncode({...valid, ...bad}),
            nearby,
          ),
          throwsFormatException,
        );
        await expectLater(
          MediaSignal.connect(jsonEncode({...valid, ...bad}), alias: '手机'),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'fresh, single-use pinned TLS invitation and bidirectional messages',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(libraryPath));
      final host = await MediaHost.create(alias: '桌面', core: core);
      addTearDown(host.close);
      final invitation = jsonDecode(host.qrText) as Map;
      final fake = jsonEncode({...invitation, 'pin': '0' * 64});
      await expectLater(
        MediaSignal.connect(fake, alias: '错误凭证'),
        throwsA(isA<SocketException>()),
      );
      final result = host.accept();
      final client = await MediaSignal.connect(host.qrText, alias: '手机');
      addTearDown(client.close);
      final desktop = await result;
      addTearDown(desktop.close);
      expect(client.remoteAlias, '桌面');
      expect(desktop.remoteAlias, '手机');
      expect(client.checkCode, desktop.checkCode);
      await expectLater(
        MediaSignal.connect(host.qrText, alias: '旧邀请'),
        throwsA(isA<SocketException>()),
      );
      final rx = StreamIterator(desktop.messages);
      final tx = StreamIterator(client.messages);
      await client.send({'type': 'request'});
      await client.send({'type': 'sample', 'sdp': 'x' * 50000});
      expect(await rx.moveNext(), isTrue);
      expect(rx.current['type'], 'request');
      expect(await rx.moveNext(), isTrue);
      expect(rx.current['sdp'], 'x' * 50000);
      await desktop.send({'type': 'approve'});
      expect(await tx.moveNext(), isTrue);
      expect(tx.current['type'], 'approve');
      await client.close();
      expect(await rx.moveNext().timeout(const Duration(seconds: 3)), isFalse);
      await tx.cancel();
      await rx.cancel();
    },
    skip: libraryPath.isEmpty
        ? 'Requires a native test library and a LAN interface'
        : false,
  );
}
