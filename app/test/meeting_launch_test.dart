import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:easylink/main.dart';
import 'package:easylink/media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only the exact Windows setup shortcut opts in', () {
    const flag = '--meeting-setup';
    expect(openMeetingSetup([flag], windows: true), isTrue);
    expect(openMeetingSetup([flag], windows: false), isFalse);
    expect(openMeetingSetup([], windows: true), isFalse);
    expect(openMeetingSetup([flag, 'other'], windows: true), isFalse);
    expect(
      openMeetingSetup(['--meeting-setup=install'], windows: true),
      isFalse,
    );
  });

  testWidgets(
    'setup shortcut opens settings without pairing, permissions or file dialog',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      const webcam = MethodChannel('io.easylinklabs.easylink/camera');
      const audio = MethodChannel('FlutterWebRTC.Method');
      messenger.setMockMethodCallHandler(webcam, (call) async {
        calls.add(call.method);
        return {'supported': true, 'installed': false, 'canInstall': true};
      });
      messenger.setMockMethodCallHandler(audio, (call) async {
        calls.add(call.method);
        return 'missing';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(webcam, null);
        messenger.setMockMethodCallHandler(audio, null);
      });
      await tester.pumpWidget(
        EasyLinkApp(
          meetingSetup: true,
          pickFiles: () async => fail('Unexpected file dialog'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(calls, ['status', 'easylinkAudioStatus']);
      expect(
        find.byType(MediaPreviewPage, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text('允许手机配对'), findsNothing);
      expect(find.text('允许附近手机发现此电脑'), findsOneWidget);
      expect(find.text('会议设备设置'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('停止共享'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
