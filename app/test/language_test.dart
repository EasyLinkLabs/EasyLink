import 'dart:io';
import 'package:easylink/english.dart';
import 'package:easylink/language.dart';
import 'package:easylink/main.dart';
import 'package:easylink/strings.dart';
import 'package:easylink/workspace.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('English messages cover UI calls and preserve placeholders', () {
    final slot = RegExp(r'\{\d+\}');
    for (final entry in englishMessages.entries) {
      expect(
        slot.allMatches(entry.value).map((m) => m[0]),
        unorderedEquals(slot.allMatches(entry.key).map((m) => m[0])),
        reason: entry.key,
      );
    }
    for (final f in Directory('lib').listSync().whereType<File>()) {
      final calls = RegExp(
        r"\btr\(\s*'([^']+)'",
      ).allMatches(f.readAsStringSync());
      for (final call in calls) {
        final key = call[1]!.replaceAll(r'\n', '\n');
        expect(englishMessages.containsKey(key), isTrue, reason: '$f $key');
      }
    }
    useEnglish = true;
    addTearDown(() => useEnglish = false);
    expect(tr('移除 {0}', ['报告{1}.txt']), 'Remove 报告{1}.txt');
    expect(Section.preview.label, 'Audio & Video');
  });
  testWidgets('English UI fits phone and switches to Chinese', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lang = AppLanguage.instance;
    lang.apply('en');
    await tester.pumpWidget(EasyLinkApp(pickFiles: () async => []));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsNothing);
    expect(find.text('Audio & Video'), findsOneWidget);
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsOneWidget);
    await tester.tap(find.text('简体中文').last);
    await tester.pumpAndSettle();
    expect(find.text('简体中文'), findsWidgets);
    expect(find.text('音视频'), findsOneWidget);
    expect(find.text('Audio & Video'), findsNothing);
    expect(find.byType(SimpleDialog), findsNothing);
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(find.text('文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
