import 'package:easylink/transfer.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'retry excludes only acknowledged indices, even for identical names',
    () {
      final a = XFile('/one/a.txt');
      final b = XFile('/two/a.txt');
      final c = XFile('/three/c.txt');
      final peer = Peer.fromEvent({
        'alias': '电脑',
        'endpoint': '192.168.1.12:54400',
        'fingerprint': 'AA' * 32,
        'mobile': false,
      });
      final list = [a, b, c];
      final batch = SendBatch(peer, list, null);
      list.clear();
      batch.acknowledge(1);
      batch.acknowledge(1);
      expect(batch.outstanding, [a, c]);
      expect(batch.confirmed, 1);
      expect(() => batch.acknowledge(3), throwsRangeError);
      batch.acknowledge(2);
      batch.acknowledge(0);
      expect(batch.complete, isTrue);
      expect(batch.outstanding, isEmpty);
    },
  );

  test(
    'progress counts actual bytes and leaves empty transfers indeterminate',
    () {
      TransferProgress report(int total, int bytes) =>
          TransferProgress.fromEvent({
            'phase': 'receive',
            'name': '照片',
            'count': 2,
            'total': total,
            'bytes': bytes,
          });
      expect(report(0, 0).fraction, isNull);
      expect(report(400, 100).fraction, 0.25);
      expect(report(400, 400).label, '正在接收');
    },
  );
}
