import 'dart:ffi';

import 'package:easylink/media_signal.dart';
import 'package:easylink/native_job.dart';
import 'package:flutter_test/flutter_test.dart';

const _library = String.fromEnvironment('EASYLINK_TEST_CORE');

void main() {
  test(
    'paired TLS serializes control changes racing heartbeat and SDP writes',
    () async {
      final host = await MediaHost.create(
        alias: '电脑',
        core: NativeCore.forTesting(DynamicLibrary.open(_library)),
      );
      addTearDown(host.close);
      final accepting = host.accept();
      final phone = await MediaSignal.connect(host.qrText, alias: '手机');
      addTearDown(phone.close);
      final desktop = await accepting;
      addTearDown(desktop.close);
      final events = <Event>[
        {'type': 'heartbeat'},
        {'type': 'offer', 'sdp': 'x' * 64000},
        {'type': 'mirror', 'value': true},
        {'type': 'revoke', 'kind': 'video'},
        {'type': 'off', 'kind': 'video'},
      ];
      final received = desktop.messages.take(events.length).toList();
      await Future.wait(events.map(phone.send));
      expect(await received.timeout(const Duration(seconds: 5)), events);
    },
    skip: _library.isEmpty
        ? 'Requires a native test library and a LAN interface'
        : false,
  );
}
