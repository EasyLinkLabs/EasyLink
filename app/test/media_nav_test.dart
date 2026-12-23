import 'package:easylink/v2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [320.0, 1080.0]) {
    testWidgets('Live dots follow both sources across tabs at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var page = 3;
      var mask = 2;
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
                liveMask: mask,
                child: Text('page $page'),
              );
            },
          ),
        ),
      );
      bool live(String name) => tester
          .widget<Badge>(
            find.ancestor(
              of: find.byWidgetPredicate((w) => w is Glyph && w.id == name),
              matching: find.byType(Badge),
            ),
          )
          .isLabelVisible;
      expect(live('video'), isTrue);
      expect(live('mic'), isFalse);
      change(() => mask = 6);
      for (final (name, i) in [
        ('设置', 4),
        ('发送', 0),
        ('接收', 1),
        ('摄像头', 2),
        ('麦克风', 3),
      ]) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
        expect(find.text('page $i'), findsOneWidget);
        expect(live('video') && live('mic'), isTrue);
      }
      change(() => mask = 4);
      await tester.pump();
      expect(live('video'), isFalse);
      expect(live('mic'), isTrue);
      change(() => mask = 0);
      await tester.pump();
      expect(live('mic'), isFalse);
    });
  }
}
