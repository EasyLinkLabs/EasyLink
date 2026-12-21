import 'dart:io';

import 'package:archive/archive.dart';
import 'package:easylink/folder_package.dart';
import 'package:easylink/media_rtc.dart';
import 'package:easylink/transfer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

void main() {
  test(
    'bitrate avoids oscillation, respects bounds and ignores missing RTT',
    () {
      final budget = VideoBudget(1200000);
      for (var i = 0; i < 3; i++) {
        expect(budget.observe(240), isNull);
      }
      budget.observe(null);
      expect(budget.observe(240), isNull);
      for (var i = 0; i < 3; i++) {
        budget.observe(240);
      }
      expect(budget.current, 800000);
      for (var i = 0; i < 80; i++) {
        budget.observe(240);
      }
      expect(budget.current, 400000);
      for (var i = 0; i < 11; i++) {
        expect(budget.observe(30), isNull);
      }
      expect(budget.observe(30), 800000);
      for (var i = 0; i < 80; i++) {
        budget.observe(30);
      }
      expect(budget.current, 1200000);
    },
  );
  test(
    'folder snapshot keeps hierarchy, Unicode, empty files and original data',
    () async {
      final root = await Directory.systemTemp.createTemp('pack');
      addTearDown(() => root.delete(recursive: true));
      final sub = await Directory('${root.path}/图片').create();
      final original = await File('${sub.path}/样本.txt').writeAsBytes([1, 2, 3]);
      await File('${root.path}/样本.txt').create();
      final zip = await packFolder(root.path);
      final archive = ZipDecoder().decodeBytes(
        await zip.readAsBytes(),
        verify: true,
      );
      final base = root.uri.pathSegments.reversed.skip(1).first;
      expect(archive.findFile('$base/图片/样本.txt')!.content, [1, 2, 3]);
      expect(archive.findFile('$base/样本.txt')!.size, 0);
      await discardPackage(zip);
      expect(await zip.parent.exists(), isFalse);
      expect(await original.readAsBytes(), [1, 2, 3]);
    },
  );
  test('empty folder and symbolic links are rejected', () async {
    final root = await Directory.systemTemp.createTemp('pack');
    addTearDown(() => root.delete(recursive: true));
    await expectLater(
      packFolder(root.path),
      throwsA(isA<FileSystemException>()),
    );
    if (!Platform.isWindows) {
      await Link('${root.path}/link').create(root.parent.path);
      await expectLater(
        packFolder(root.path),
        throwsA(isA<FileSystemException>()),
      );
    }
  });
  test(
    'only matching pins refresh an endpoint, QR retries require new scan',
    () {
      Peer make(String pin, String ip) =>
          Peer.fromEvent({'alias': 'same', 'fingerprint': pin, 'endpoint': ip});
      final old = make('a', '10.0.0.1:1'),
          other = make('b', '10.0.0.2:1'),
          fresh = make('a', '10.0.0.3:1');
      final batch = SendBatch(old, [], null);
      expect(batch.resolve([other]), old);
      expect(batch.resolve([other, fresh]), fresh);
      expect(SendBatch(old, [], DateTime.now()).resolve([fresh]), old);
    },
  );
  test('capture presets and nominated round trip only', () {
    for (final h in [480, 720, 1080]) {
      final spec = captureConstraints(
        (camera: true, microphone: false),
        lowBandwidth: h == 480,
        fullHd: h == 1080,
      );
      expect((spec['video'] as Map)['height'], h);
      expect(spec['audio'], false);
    }
    int? rtt(bool nominated, num v) => PreviewStats.read([
      StatsReport('a', 'candidate-pair', 0, {
        'state': 'succeeded',
        'nominated': nominated,
        'currentRoundTripTime': v,
      }),
    ], phone: true).rttMs;
    expect(rtt(true, 0.043), 43);
    expect(rtt(false, 0.03), isNull);
    expect(rtt(true, double.nan), isNull);
  });
}
