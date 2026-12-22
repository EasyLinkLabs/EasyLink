import 'package:easylink/main.dart';
import 'package:easylink/quick_actions.dart';
import 'package:easylink/meeting_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Send To accepts explicit local files only', () {
    const args = [
      '--send',
      r'C:\My Files\通知.txt',
      r'\\host\share\file',
      r'C:\file:stream',
      '--meeting-setup',
    ];
    expect(windowsSelection(args, windows: true), [args[1]]);
    expect(windowsSelection(args, windows: false), isEmpty);
    expect(windowsSelection(args.sublist(1), windows: true), isEmpty);
  });
  testWidgets('Quick actions stay distinct at 320px with large text', (
    t,
  ) async {
    final taps = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: SizedBox(
              width: 320,
              child: QuickActions(
                files: () => taps.add('files'),
                media: (v) => taps.add(v ? 'camera' : 'mic'),
              ),
            ),
          ),
        ),
      ),
    );
    for (final i in [
      Icons.upload_file_rounded,
      Icons.videocam_outlined,
      Icons.mic_none_rounded,
    ]) {
      await t.tap(find.byIcon(i));
    }
    expect(taps, ['files', 'camera', 'mic']);
    expect(t.takeException(), isNull);
  });
  testWidgets('A measured phone level never implies active meeting output', (
    t,
  ) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MeetingCheck(video: false, live: false, level: 0.35),
          ),
        ),
      ),
    );
    await t.tap(find.byType(ExpansionTile));
    await t.pumpAndSettle();
    expect(find.textContaining('35%'), findsOneWidget);
    expect(find.byIcon(Icons.pause_circle_outline), findsOneWidget);
  });
}
