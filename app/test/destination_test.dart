import 'package:easylink/inbox.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('same-name transfers have independent provider handles', (
    tester,
  ) async {
    const bridge = MethodChannel('io.easylinklabs.easylink/files');
    final messenger = tester.binding.defaultBinaryMessenger;
    final ids = <String>[];
    messenger.setMockMethodCallHandler(bridge, (call) async {
      ids.add(call.arguments['id'] as String);
      return ids.length == 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    var failures = 0;
    final keys = List.generate(
      2,
      (_) => stageReceived('/private/sample.jpg', onFailure: () => failures++),
    );
    await tester.pump();
    expect(keys.map(receivedHandle), ids);
    expect(ids.toSet(), hasLength(2));
    expect(failures, 1);
    expect(receivedHandle('/private/sample.jpg'), isNull);
    expect(receivedHandle('/.easylink-received/../sample.jpg'), isNull);
  });
  testWidgets(
    'Android only publishes prepared downloads and can discard partials',
    (tester) async {
      const bridge = MethodChannel('io.easylinklabs.easylink/files');
      final messenger = tester.binding.defaultBinaryMessenger;
      final states = <bool>[];
      messenger.setMockMethodCallHandler(bridge, (call) async {
        if (call.method == 'prepareDownloads') {
          return [
            {'fd': 9, 'dev': 1, 'ino': 3},
            null,
            {'fd': 10, 'dev': 1, 'ino': 4},
          ];
        }
        states.add(call.arguments['publish'] as bool);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
      final handles = <Map<String, int>?>[];
      final data = await prepareDownloads(
        List.generate(3, (i) => (name: 'sample.jpg', size: 20)),
        handles,
      );
      expect(handles[1], isNull);
      expect(data.keys, [0, 2]);
      expect(data[0]!.location, isNot(data[2]!.location));
      await data[0]!.finish(true);
      await data[2]!.finish(false);
      expect(states, [true, false]);
    },
  );
}
