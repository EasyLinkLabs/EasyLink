import 'package:easylink/main.dart';
import 'package:easylink/media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'four read-back groups preserve access to the full certificate pin',
    (tester) async {
      final pin = '01a23b45c6789def${"CAFED00D" * 6}';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SizedBox(width: 208, child: ReceiverCheck(pin))),
        ),
      );
      expect(find.text('01A2 3B45 C678 9DEF'), findsOneWidget);
      await tester.tap(find.text('查看完整指纹'));
      await tester.pumpAndSettle();
      final full = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(full.data!.replaceAll(' ', ''), pin);
      expect(tester.takeException(), isNull);
    },
  );

  for (final phone in [true, false]) {
    testWidgets(
      'live media retains identity and stop action while transferring on ${phone ? "phone" : "desktop"}',
      (tester) async {
        tester.view.physicalSize = Size(phone ? 320 : 1024, 680);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        int exits = 0;
        int stops = 0;
        Widget screen(bool active) => MaterialApp(
          home: PreviewWorkspace(
            phone: phone,
            hasRequest: true,
            onClose: () => exits++,
            liveLabel: active ? '对方 1234 · 摄像头' : null,
            preview: Text(active ? '画面' : '连接已断开'),
            files: const Text('等待同意'),
            controls: active
                ? FilledButton(
                    onPressed: () => stops++,
                    child: const Text('停止'),
                  )
                : null,
          ),
        );
        await tester.pumpWidget(screen(true));
        await tester.tap(find.text('收文件'));
        await tester.pumpAndSettle();
        expect(find.text('对方 1234 · 摄像头'), findsOneWidget);
        expect(find.text('等待同意'), findsOneWidget);
        expect(find.text('停止'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('画面'), findsOneWidget);
        expect(exits, 0);
        await tester.tap(find.text('收文件'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('停止'));
        await tester.pumpWidget(screen(false));
        await tester.pumpAndSettle();
        expect(stops, 1);
        expect(find.text('连接已断开'), findsOneWidget);
        expect(find.text('等待同意'), findsNothing);
        await tester.tap(find.byType(BackButton));
        expect(exits, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
