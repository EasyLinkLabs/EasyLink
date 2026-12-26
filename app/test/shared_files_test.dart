import 'dart:async';

import 'package:easylink/shared_files.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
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
  late Future<List<dynamic>?> Function() pickPhotos;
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
        case 'pickPhotos':
          return pickPhotos();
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

  testWidgets('External Android share keeps the descriptor until release', (
    tester,
  ) async {
    const path = '/proc/self/fd/77/2/93/123456/video.mp4';
    var first = true;
    take = () async {
      if (!first) return null;
      first = false;
      return [path];
    };
    final files = <XFile>[];
    shares.start(
      onFiles: (batch) async => files.addAll(batch),
      onError: errors.add,
    );
    await tester.pump();
    expect(await files.single.length(), 123456);
    shares.release([path]);
    await tester.pump();
    expect(released, [path]);
  });
  testWidgets(
    'Android picker releases cached paths and reports insufficient space',
    (tester) async {
      const files = MethodChannel('io.easylinklabs.easylink/files');
      take = () async => null;
      start();
      await tester.pump();
      var calls = 0;
      messenger.setMockMethodCallHandler(files, (call) async {
        expect(call.method, 'pick');
        if (++calls == 1) return ['/cache/test.apk'];
        if (calls == 2) return null;
        throw PlatformException(code: 'space');
      });
      final paths = await shares.pickAndroid();
      expect(paths.single.path, '/cache/test.apk');
      shares.release([paths.single.path, '/original.apk']);
      expect(await shares.pickAndroid(), isEmpty);
      expect(errors, isEmpty);
      expect(await shares.pickAndroid(), isEmpty);
      expect(errors.single, contains('空间不足'));
      expect(released, ['/cache/test.apk']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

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

  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  testWidgets('iOS defers shares while busy, including an in-flight lease', (
    tester,
  ) async {
    var available = false;
    final first = Completer<List<String>?>();
    var calls = 0;
    take = () async => ++calls == 1 ? first.future : null;
    shares.start(
      onFiles: (files) async => batches.add(files.map((f) => f.path).toList()),
      onError: errors.add,
      canImport: () => available,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 0);
    available = true;
    await signal();
    expect(calls, 1);
    available = false;
    first.complete(['/cache/from-files.pdf']);
    await tester.pump(const Duration(seconds: 1));
    expect(batches, isEmpty);
    expect(released, isEmpty);
    available = true;
    await tester.pump(const Duration(seconds: 1));
    expect(batches.single, ['/cache/from-files.pdf']);
    expect(calls, 2);
    expect(errors, isEmpty);
  }, variant: ios);

  testWidgets('iOS resumes a pending share without a second native event', (
    tester,
  ) async {
    final pending = Completer<List<String>?>();
    int calls = 0;
    take = () async => ++calls == 1 ? pending.future : null;
    start();
    shares.didChangeAppLifecycleState(AppLifecycleState.paused);
    pending.complete(['/cache/incoming.jpg']);
    await signal();
    await tester.pump(const Duration(seconds: 1));
    expect(batches, isEmpty);
    expect(calls, 1);
    shares.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(batches.single, ['/cache/incoming.jpg']);
    expect(calls, 2);
  }, variant: ios);

  Future<List<XFile>> choose(WidgetTester tester, String source) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = shares.pickOnIOS(
      tester.element(find.byType(Scaffold)),
      () async => [XFile('/documents/a.pdf')],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(source));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('iPhone picker owns selected media only, never normal files', (
    tester,
  ) async {
    take = () async => null;
    pickPhotos = () async => ['/cache/a.heic', '/cache/b.mov'];
    start();
    final media = await choose(tester, '照片或视频');
    final docs = await choose(tester, '文件');
    final cancel = await choose(tester, '取消');
    expect(media.map((file) => file.name), ['a.heic', 'b.mov']);
    expect(docs.single.path, '/documents/a.pdf');
    expect(cancel, isEmpty);
    expect(batches, isEmpty);
    shares.release([...media, ...docs].map((file) => file.path));
    await tester.pump();
    expect(released, ['/cache/a.heic', '/cache/b.mov']);
    expect(errors, isEmpty);
  }, variant: ios);

  testWidgets('iPhone photo picker hides provider details and cancellation', (
    tester,
  ) async {
    take = () async => null;
    pickPhotos = () async => null;
    start();
    expect(await choose(tester, '照片或视频'), isEmpty);
    expect(errors, isEmpty);
    pickPhotos = () async =>
        throw PlatformException(code: 'space', message: 'private path');
    expect(await choose(tester, '照片或视频'), isEmpty);
    expect(errors.single, contains('空间不足'));
    expect(errors.single, isNot(contains('private path')));
    pickPhotos = () async => ['/cache/a.jpg', 'file:///cache/b.mov'];
    expect(await choose(tester, '照片或视频'), isEmpty);
    expect(errors, hasLength(2));
    expect(released, isEmpty);
  }, variant: ios);
}
