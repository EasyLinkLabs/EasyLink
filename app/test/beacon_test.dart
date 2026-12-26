import 'dart:ui' as ui;
import 'package:easylink/v2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Receive mark separates, orbits and returns without moving layout',
    (tester) async {
      final key = GlobalKey();
      Future<void> show({bool reduced = false, bool dark = false}) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: const Size(480, 800),
              disableAnimations: reduced,
            ),
            child: Theme(
              data: dark ? ThemeData.dark() : ThemeData.light(),
              child: Center(
                child: RepaintBoundary(
                  key: key,
                  child: const SizedBox.square(
                    dimension: 320,
                    child: Beacon(true),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      Future<List<int>> pixels() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        return (await tester.runAsync(() async {
          final image = await box.toImage();
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          return data!.buffer.asUint8List();
        }))!;
      }

      await show();
      final joined = await pixels();
      const center = (160 * 320 + 160) * 4;
      void checkColors(List<int> frame, int upper, int lower) {
        int rgb(int index) =>
            frame[index] << 16 | frame[index + 1] << 8 | frame[index + 2];
        // Sample the centre of the top-right U and the connecting stroke.
        expect(rgb((84 * 320 + 236) * 4), upper);
        expect(rgb(center), lower);
        expect(rgb((236 * 320 + 84) * 4), lower);
      }

      checkColors(joined, 0x107368, 0x1cbaa2);
      expect(joined[center + 3], 255);
      await tester.pump(const Duration(milliseconds: 1900));
      final split = await pixels();
      expect(split[center + 3], 0);
      await tester.pump(const Duration(milliseconds: 500));
      final ring = await pixels();
      expect(ring, isNot(equals(split)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(await pixels(), isNot(equals(ring)));
      await tester.pump(const Duration(milliseconds: 3000));
      expect(await pixels(), equals(joined));
      await tester.pump(const Duration(milliseconds: 1500));
      await show(reduced: true);
      expect(await pixels(), equals(joined));
      expect(tester.binding.transientCallbackCount, 0);
      await show(reduced: true, dark: true);
      checkColors(await pixels(), 0xf6fff8, 0xb9f9a5);
    },
  );
}
