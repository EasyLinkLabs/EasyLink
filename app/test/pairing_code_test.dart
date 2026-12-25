import 'dart:ffi';
import 'dart:io';

import 'package:easylink/native_job.dart';
import 'package:easylink/pairing_code.dart';
import 'package:easylink/transfer.dart';
import 'package:flutter_test/flutter_test.dart';

final _pin = '0123456789ABCDEF' * 4;

class _Probe implements NativeCore, NativeJob {
  _Probe(this.events);
  final List<Event> events;
  Event? request;
  bool closed = false;
  @override
  NativeJob start(Event request) {
    this.request = request;
    return this;
  }

  @override
  Event? poll() => events.isEmpty ? null : events.removeAt(0);
  @override
  bool command(Event decision) =>
      throw StateError('verify cannot approve a transfer');
  @override
  void close() => closed = true;
}

void main() {
  final start = DateTime.now().toUtc();
  String code({String name = '易连 8675'}) => ReceiveCode.encode(
    address: '192.168.5.2',
    port: 44557,
    fingerprint: _pin,
    alias: name,
    now: start,
  );

  test('round-trip, including UTF-8 aliases and boundaries', () {
    final encoded = code(name: '静静的电脑 💻');
    final parsed = ReceiveCode.parse(encoded, start);
    expect(parsed.alias, '静静的电脑 💻');
    expect(parsed.endpoint, '192.168.5.2:44557');
    expect(parsed.fingerprint, _pin);
    expect(
      parsed.expiresAt.millisecondsSinceEpoch,
      start.add(receiveCodeLifetime).millisecondsSinceEpoch,
    );
    expect(
      () => ReceiveCode.parse(encoded, parsed.expiresAt),
      throwsFormatException,
    );
    expect(
      () => ReceiveCode.parse(
        encoded,
        start.subtract(const Duration(minutes: 1)),
      ),
      throwsFormatException,
    );
  });

  test('allow only canonical private IPv4 host addresses', () {
    for (final ip in [
      '10.1.2.1',
      '172.16.0.1',
      '172.31.255.254',
      '192.168.9.5',
    ]) {
      expect(isLanAddress(ip), isTrue, reason: ip);
    }
    for (final ip in [
      '172.32.0.1',
      '172.15.0.1',
      '169.254.169.254',
      '127.0.0.1',
      '1.1.1.1',
      '0.0.0.0',
      '10.0.2.255',
      '10.1.1.0',
      '192.168.5.2@localhost',
      '192.168.005.2',
      '192.168.5.2\u0000',
      '255.255.255.255',
      '224.0.0.1',
      '100.64.0.1',
      'localhost',
      '::1',
      '::ffff:192.168.0.1',
      '10.1',
      '192.168.5.2%2f',
    ]) {
      expect(
        () => ReceiveCode.parse(code().replaceFirst('192.168.5.2', ip), start),
        throwsFormatException,
        reason: ip,
      );
    }
  });

  test(
    'invalid port, pin, version, alias, unrelated QR and extra data fail closed',
    () {
      for (final input in [
        'https://example.com',
        'x' * 600,
        '${code()}:extra',
        code().replaceFirst('files:1', 'files:2'),
        code().replaceFirst(_pin, 'G' * 64),
        code().replaceFirst(_pin, 'ABCD'),
        code().replaceFirst(_pin, 'a' * 64),
        for (final port in ['0', '443', '65536', '-1', '+8080', '05', '0xBEEF'])
          code().replaceFirst('44557', port),
      ]) {
        expect(() => ReceiveCode.parse(input, start), throwsFormatException);
      }
      for (final alias in [
        '',
        '   ',
        'name\u202e.txt',
        'x\n',
        'AB\x00CD',
        '中' * 86,
      ]) {
        expect(() => code(name: alias), throwsFormatException);
      }
    },
  );

  final expected = <String, dynamic>{
    'type': 'peer',
    'endpoint': '192.168.5.2:44557',
    'alias': '易连 8675',
    'fingerprint': _pin,
    'mobile': false,
  };
  test('verify requests only device information, and closes its job', () async {
    final probe = _Probe([expected]);
    final receiver = await ReceiveCode.parse(
      code(),
      start,
    ).verify(core: probe, cancelled: () => false);
    expect(probe.request, {
      'action': 'verify',
      'endpoint': expected['endpoint'],
      'fingerprint': _pin,
    });
    expect(receiver!.peer.alias, expected['alias']);
    expect(probe.closed, isTrue);
  });
  test('failures and mismatches never produce a send target', () async {
    for (final response in [
      {'type': 'failed'},
      {...expected, 'alias': '其他设备'},
      {...expected, 'endpoint': '192.168.5.2:55555'},
      {...expected, 'fingerprint': '0' * 64},
    ]) {
      final probe = _Probe([response]);
      await expectLater(
        ReceiveCode.parse(
          code(),
          start,
        ).verify(core: probe, cancelled: () => false),
        throwsFormatException,
      );
      expect(probe.closed, isTrue);
    }
  });
  test('cancelling the scanner releases an in-flight probe', () async {
    final probe = _Probe([expected]);
    final match = await ReceiveCode.parse(
      code(),
      start,
    ).verify(core: probe, cancelled: () => probe.request != null);
    expect(match, isNull);
    expect(probe.closed, isTrue);
  });

  const path = String.fromEnvironment('EASYLINK_TEST_CORE');
  test(
    'actual mTLS probe against this machine’s private interface',
    () async {
      final host = (await NetworkInterface.list(type: InternetAddressType.IPv4))
          .expand((n) => n.addresses)
          .map((ip) => ip.address)
          .firstWhere(isLanAddress);
      final core = NativeCore.forTesting(DynamicLibrary.open(path));
      final rx = Transfer(core: core, localTarget: () async => 'apple');
      addTearDown(rx.dispose);
      await rx.listen();
      final watch = Stopwatch()..start();
      while (rx.receiving &&
          rx.fingerprint == null &&
          watch.elapsed < const Duration(seconds: 30)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(rx.fingerprint, isNotNull, reason: rx.status);
      final issued = DateTime.now();
      final encoded = ReceiveCode.encode(
        address: host,
        port: rx.listeningPort!,
        fingerprint: rx.fingerprint!,
        alias: rx.alias,
        now: issued,
      );
      final result = await ReceiveCode.parse(
        encoded,
        issued,
      ).verify(core: core, cancelled: () => false);
      expect(result!.peer.fingerprint, rx.fingerprint);
      expect(result.peer.motionTarget, 'apple');
      expect(rx.offer, isNull);
      await expectLater(
        ReceiveCode.parse(
          encoded.replaceFirst(rx.fingerprint!, _pin),
          issued,
        ).verify(core: core, cancelled: () => false),
        throwsFormatException,
      );
      expect(rx.offer, isNull);
    },
    skip: path.isEmpty
        ? 'Requires EASYLINK_TEST_CORE and private interface'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
