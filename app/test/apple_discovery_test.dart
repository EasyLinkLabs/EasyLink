import 'dart:collection';

import 'package:easylink/apple_discovery.dart';
import 'package:easylink/native_job.dart';
import 'package:easylink/transfer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Core implements NativeCore, NativeJob {
  final events = Queue<Event>();
  bool closed = false;
  @override
  NativeJob start(Event request) => this;
  @override
  void close() => closed = true;
  @override
  Event? poll() => events.isEmpty ? null : events.removeFirst();
  @override
  bool command(Event decision) => throw StateError('No automatic acceptance');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final data = {
    'alias': '小林的 iPhone',
    'address': '192.168.8.22',
    'port': 52345,
    'fingerprint': 'A' * 64,
    'icon': 'phone',
  };

  test('Bonjour accepts only bounded LAN metadata, never file information', () {
    final event = AppleDiscovery.parse({
      ...data,
      'files': ['/private/file'],
    })!;
    expect(event.containsKey('files'), isFalse);
    expect(Peer.fromEvent(event).endpoint, '192.168.8.22:52345');
    for (final bad in [
      {'address': '8.8.8.8'},
      {'address': '127.0.0.1'},
      {'address': '172.16.0.255'},
      {'address': '10.00.0.1'},
      {'address': '10.0.0.2:22'},
      {'fingerprint': 'A' * 63},
      {'fingerprint': 'Z' * 64},
      {'fingerprint': null},
      {'port': 65536},
      {'port': 443},
      {'port': '5000'},
      {'alias': 'x\u202efoo'},
      {'alias': ' '},
      {'alias': 'a' * 33},
      {'icon': 'server'},
    ]) {
      expect(AppleDiscovery.parse({...data, ...bad}), isNull, reason: '$bad');
    }
  });

  const channel = MethodChannel('io.easylinklabs.easylink/bonjour');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> found(int id, [Event overrides = const {}]) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('peer', {'id': id, ...data, ...overrides}),
        ),
        (_) {},
      );

  testWidgets('advertise only after HTTPS binds, stop only our publication', (
    tester,
  ) async {
    final core = _Core();
    final receiver = Transfer(
      core: core,
      discovery: AppleDiscovery(),
      deviceName: 'Mac',
      identity: {'private': 'never publish'},
    );
    addTearDown(receiver.dispose);
    await receiver.listen();
    expect(calls, isEmpty);
    core.events.add({
      'type': 'listening',
      'icon': 'laptop',
      'port': 55000,
      'fingerprint': 'F' * 64,
    });
    await tester.pump(const Duration(milliseconds: 100));
    final call = calls.single;
    expect(call.method, 'publish');
    expect(call.arguments, {
      'id': isA<int>(),
      'alias': 'Mac',
      'icon': 'laptop',
      'port': 55000,
      'fingerprint': 'F' * 64,
    });
    receiver.stop();
    await tester.pump();
    expect(calls.last.method, 'unpublish');
    expect(calls.last.arguments, {'id': call.arguments['id']});
    expect(core.closed, isTrue);
  });

  testWidgets(
    'Bonjour survives unavailable multicast, deduplicates and expires',
    (tester) async {
      final core = _Core();
      final tx = Transfer(
        core: core,
        discovery: AppleDiscovery(),
        identity: {'fingerprint': 'B' * 64},
      );
      addTearDown(tx.dispose);
      await tx.scan();
      final id = calls.single.arguments['id'] as int;
      core.events.add({'type': 'failed'});
      await tester.pump(const Duration(milliseconds: 100));
      expect(tx.scanning, isTrue);
      await found(id, {'fingerprint': 'B' * 64});
      await found(id + 1);
      expect(tx.peers, isEmpty);
      await found(id);
      await found(id, {'alias': 'Changed'});
      expect(tx.peers.single.alias, data['alias']);
      await tester.pump(const Duration(seconds: 9));
      expect(tx.scanning, isFalse);
      expect(calls.last.method, 'stopBrowse');
      expect(tx.status, contains('1 台'));
      expect(tx.sending, isFalse);
    },
  );

  testWidgets('a stopped or superseded search ignores late services', (
    tester,
  ) async {
    final core = _Core();
    final tx = Transfer(core: core, discovery: AppleDiscovery());
    await tx.scan();
    final old = calls.single.arguments['id'] as int;
    tx.stop();
    await tx.scan();
    await found(old);
    expect(tx.peers, isEmpty);
    final current = calls.last.arguments['id'] as int;
    final event = AppleDiscovery.parse(data)!;
    core.events.add(event);
    await tester.pump(const Duration(milliseconds: 100));
    await found(current);
    expect(tx.peers.length, 1);
    tx.dispose();
    expect(calls.last.arguments, {'id': current});
  });
}
