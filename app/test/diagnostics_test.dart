import 'dart:io';
import 'package:easylink/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bounded numeric logs rotate, prune old days and clear', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final log = Journal(root, dailyLimit: 180);
    await log.write(Signal.rtc, [
      90,
    ], at: DateTime.now().subtract(const Duration(days: 8)));
    await Future.wait(List.generate(12, (n) => log.write(Signal.send, [n])));
    final report = await log.report();
    expect(report, isNot(contains('rtc')));
    expect(report, contains('send",11'));
    expect(
      await (root.listSync().single as File).length(),
      lessThanOrEqualTo(180),
    );
    await log.clear();
    expect(root.listSync(), isEmpty);
  });
}
