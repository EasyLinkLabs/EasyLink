import 'dart:async';

import 'package:easylink/media_call.dart';
import 'package:easylink/media_rtc.dart';
import 'package:easylink/media_session.dart';
import 'package:easylink/v2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [320.0, 1080.0]) {
    testWidgets(
      'One audio/video destination keeps either live badge at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var page = 2;
        var mask = 2;
        var history = 0;
        late StateSetter change;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (_, set) {
                change = set;
                return V2Frame(
                  page: page,
                  select: (i) => set(() => page = i),
                  receiving: false,
                  onHistory: () => history++,
                  liveMask: mask,
                  child: Text('page $page'),
                );
              },
            ),
          ),
        );
        bool live() => tester
            .widget<Badge>(
              find.ancestor(
                of: find.byWidgetPredicate(
                  (w) => w is Glyph && w.id == 'video',
                ),
                matching: find.byType(Badge),
              ),
            )
            .isLabelVisible;
        expect(find.text('音视频'), findsOneWidget);
        expect(find.text('摄像头'), findsNothing);
        expect(find.text('麦克风'), findsNothing);
        expect(live(), isTrue);
        change(() => mask = 6);
        for (final (name, i) in [('设置', 4), ('发送', 0), ('接收', 1), ('音视频', 2)]) {
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
          expect(find.text('page $i'), findsOneWidget);
          expect(live(), isTrue);
          expect(find.text('音视频共享中'), i == 2 ? findsNothing : findsOneWidget);
        }
        if (width > 760) {
          await tester.tap(find.text('传输历史'));
          await tester.pumpAndSettle();
          expect(history, 1);
          expect(find.text('page 2'), findsOneWidget);
        }
        change(() => mask = 4);
        await tester.pump();
        expect(live(), isTrue);
        await tester.tap(find.text('接收'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('麦克风共享中'));
        await tester.pumpAndSettle();
        expect(page, 2);
        change(() => mask = 0);
        await tester.pump();
        expect(live(), isFalse);
      },
    );
  }

  testWidgets('Selection is explicit and can request audio, video or both', (
    tester,
  ) async {
    MediaChoice choice = (camera: false, microphone: true);
    bool withMic = false;
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, set) => MediaSourcePicker(
              choice: choice,
              withMic: withMic,
              onChanged: (v) => set(() => choice = v),
            ),
          ),
        ),
      ),
    );
    Future<void> toggle(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await toggle('摄像头');
    expect(choice, (camera: true, microphone: true));
    await toggle('麦克风');
    expect(choice, (camera: true, microphone: false));
    withMic = true;
    await toggle('摄像头');
    expect(find.text('请至少选择一项'), findsOneWidget);
    await toggle('摄像头');
    expect(choice, (camera: true, microphone: true));
    await toggle('麦克风');
    expect(choice, (camera: true, microphone: false));
    expect(tester.takeException(), isNull);
  });

  for (final videoFirst in [true, false]) {
    test(
      'Only the added source can end separately (video first: $videoFirst)',
      () async {
        final messages = StreamController<SignalMessage>.broadcast();
        PreviewSession active(bool camera) =>
            PreviewSession(
                phone: true,
                remoteAlias: 'Partner',
                checkCode: '0123',
                messages: messages.stream,
                send: (_) async {},
                disconnect: () async {},
              )
              ..camera = camera
              ..microphone = !camera
              ..phase = PreviewPhase.live;
        final first = active(videoFirst);
        final second = active(!videoFirst);
        addTearDown(() async {
          first.dispose();
          second.dispose();
          await messages.close();
        });
        final tracks = MediaTracks(first, second);
        expect(tracks.video, same(videoFirst ? first : second));
        expect(tracks.audio, same(videoFirst ? second : first));
        expect(tracks.canStop(videoFirst), isFalse);
        expect(tracks.canStop(!videoFirst), isTrue);
        tracks.stop(videoFirst);
        expect(first.active && second.active, isTrue);
        tracks.stop(!videoFirst);
        expect(second.ended, isTrue);
        expect(first.active, isTrue);
        expect(videoFirst ? tracks.audio : tracks.video, isNull);
      },
    );
  }

  test('Lens taps account for center crop, front mirror and rotation', () {
    Offset focus(
      Size size,
      double aspect,
      Offset point, [
      bool mirror = false,
    ]) => cameraFocusPoint(size, aspect, point, mirror);
    const portrait = Size(360, 800);
    expect(
      focus(portrait, 9 / 16, const Offset(180, 400)),
      const Offset(.5, .5),
    );
    expect(focus(portrait, 9 / 16, Offset.zero).dx, closeTo(.1, .00001));
    expect(focus(portrait, 9 / 16, Offset.zero, true).dx, closeTo(.9, .00001));
    expect(
      focus(const Size(800, 360), 16 / 9, Offset.zero).dy,
      closeTo(.1, .00001),
    );
    expect(
      focus(const Size(400, 400), 1, const Offset(100, 300)),
      const Offset(.25, .75),
    );
  });
}
