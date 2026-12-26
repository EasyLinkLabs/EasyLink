import 'dart:typed_data';

import 'package:easylink/main.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

XFile sample(String path, int size) =>
    XFile.fromData(Uint8List(size), path: path, name: path.split('/').last);

Future<void> pick(WidgetTester tester, String button) async {
  await tester.tap(find.text(button));
  await tester.pumpAndSettle();
}

void main() {
  test('decimal size labels include empty and large files', () {
    expect(sizeLabel(0), '0 B');
    expect(sizeLabel(1500000000), '1.5 GB');
  });
  testWidgets('separate same names, deduplicate paths, remove and clear', (
    tester,
  ) async {
    final items = [sample('/a/报告.pdf', 999), sample('/b/报告.pdf', 1)];
    await tester.pumpWidget(EasyLinkApp(pickFiles: () async => items));
    await tester.pumpAndSettle();
    await pick(tester, '发送');
    await pick(tester, '文件');
    await pick(tester, '文件');
    expect(find.text('已选 2 个文件 · 1.0 KB'), findsOneWidget);
    expect(find.text('报告.pdf'), findsNWidgets(2));
    await tester.tap(find.byTooltip('移除 报告.pdf').first);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 个文件 · 1 B'), findsOneWidget);
    await pick(tester, '清空列表');
    expect(find.text('尚未选择文件'), findsOneWidget);
  });
  testWidgets('cancel preserves queue on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var count = 0;
    await tester.pumpWidget(
      EasyLinkApp(
        pickFiles: () async => count++ == 0 ? [sample('/a/空白.txt', 0)] : [],
      ),
    );
    await tester.pumpAndSettle();
    await pick(tester, '发送');
    await pick(tester, '文件');
    await pick(tester, '文件');
    expect(find.text('已选 1 个文件 · 0 B'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('picker failure can be retried', (tester) async {
    await tester.pumpWidget(
      EasyLinkApp(pickFiles: () async => throw Exception()),
    );
    await tester.pumpAndSettle();
    await pick(tester, '发送');
    await pick(tester, '文件');
    expect(find.text('无法打开文件选择器，请重试。'), findsOneWidget);
    expect(
      tester
          .widget<ButtonStyleButton>(find.bySubtype<ButtonStyleButton>().first)
          .enabled,
      isTrue,
    );
  });
}
