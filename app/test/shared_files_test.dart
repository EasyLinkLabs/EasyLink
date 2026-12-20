import 'dart:async';

import 'package:easylink/shared_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.easylinklabs.easylink/share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> signal() => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(const MethodCall('available')),
    null,
  );

  late SharedFiles shares;
  late List<List<String>> batches;
  late List<String> errors;
  late List<String> released;
  late Future<List<dynamic>?> Function() take;
  void start() => shares.start(
    onFiles: (files) async => batches.add(files.map((f) => f.path).toList()),
    onError: errors.add,
  );

  setUp(() {
    shares = SharedFiles();
    released = [];
    errors = [];
    batches = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'take':
          return take();
        case 'release':
          released.addAll((call.arguments as List).cast<String>());
          return null;
      }
      fail('Unexpected method ${call.method}');
    });
  });

  tearDown(() {
    shares.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  final mobile = TargetPlatformVariant(<TargetPlatform>{
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  testWidgets('takes cold and warm shares and only releases imported paths', (
    tester,
  ) async {
    final queue = <List<String>>[
      ['/cache/a', '/cache/b'],
    ];
    take = () async => queue.isEmpty ? null : queue.removeAt(0);
    start();
    await tester.pump();
    queue.add(['/cache/c']);
    await signal();
    await tester.pump();
    expect(batches, [
      ['/cache/a', '/cache/b'],
      ['/cache/c'],
    ]);
    expect(errors, isEmpty);
    shares.release(['/documents/user', '/cache/a', '/cache/a']);
    await tester.pump();
    expect(released, ['/cache/a']);
    shares.dispose();
    await tester.pump();
    expect(released, ['/cache/a', '/cache/b', '/cache/c']);
  }, variant: mobile);

  testWidgets('a wakeup during a pending empty reply cannot be lost', (
    tester,
  ) async {
    final first = Completer<List<String>?>();
    int calls = 0;
    take = () async => switch (++calls) {
      1 => first.future,
      2 => ['/cache/late'],
      _ => null,
    };
    start();
    await signal();
    await signal();
    expect(calls, 1);
    first.complete(null);
    await tester.pump();
    expect(batches, [
      ['/cache/late'],
    ]);
    expect(calls, 3);
  }, variant: mobile);

  testWidgets('failed import is isolated and exposes no provider details', (
    tester,
  ) async {
    int calls = 0;
    take = () async => switch (++calls) {
      1 => throw PlatformException(code: 'too_large', message: 'private URI'),
      2 => ['/cache/valid'],
      _ => null,
    };
    start();
    await tester.pump();
    expect(errors.single, contains('太大'));
    expect(errors.single, isNot(contains('private URI')));
    expect(batches, [
      ['/cache/valid'],
    ]);
  }, variant: mobile);

  testWidgets('releases late result without calling a disposed page', (
    tester,
  ) async {
    final first = Completer<List<String>?>();
    take = () => first.future;
    start();
    shares.dispose();
    first.complete(['/cache/late']);
    await tester.pump();
    expect(batches, isEmpty);
    expect(released, ['/cache/late']);
  }, variant: mobile);

  testWidgets('never forwards a raw URI to the sender', (tester) async {
    take = () async => ['content://example/photos/1'];
    start();
    await tester.pump();
    expect(batches, isEmpty);
    expect(errors, hasLength(1));
  }, variant: mobile);
  testWidgets('permanent platform error does not loop', (tester) async {
    int calls = 0;
    take = () async {
      calls++;
      if (calls > 2) fail('Should not repeatedly request a failed share');
      throw PlatformException(code: 'unreadable');
    };
    start();
    await tester.pump();
    expect(errors, hasLength(1));
    expect(calls, lessThanOrEqualTo(2));
  }, variant: mobile);
}
