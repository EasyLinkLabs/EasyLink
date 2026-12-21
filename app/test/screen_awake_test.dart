import 'package:easylink/screen_awake.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'overlapping transfer and media hold the screen until both end',
    (tester) async {
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      final channel = MethodChannel(
        'io.easylinklabs.easylink/${ios ? "settings" : "files"}',
      );
      final calls = <bool>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'keepScreenOn');
        calls.add(call.arguments as bool);
        return null;
      });
      final transfer = ScreenAwake();
      final media = ScreenAwake();
      transfer.set(true);
      transfer.set(true);
      media.set(true);
      transfer.set(false);
      expect(calls, [true]);
      media.set(false);
      media.set(false);
      expect(calls, [true, false]);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
