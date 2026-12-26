import 'dart:collection';
import 'dart:io';

import 'package:easylink/history.dart';
import 'package:easylink/native_job.dart';
import 'package:easylink/transfer.dart';
import 'package:easylink/transfer_views.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Core implements NativeCore {
  late _Job job;
  late Event request;

  @override
  NativeJob start(Event request) {
    this.request = request;
    return job = _Job();
  }
}

class _Job implements NativeJob {
  final events = Queue<Event>();
  final commands = <Event>[];
  @override
  void close() {}
  @override
  bool command(Event decision) {
    commands.add(decision);
    return true;
  }

  @override
  Event? poll() => events.isEmpty ? null : events.removeFirst();
}

Event progress(int bytes, {String phase = 'send', int total = 1000000}) => {
  'type': 'progress',
  'name': 'file.txt',
  'count': 2,
  'bytes': bytes,
  'phase': phase,
  'total': total,
};

final peer = Peer.fromEvent({
  'alias': '接收方',
  'endpoint': '192.168.1.1:52000',
  'fingerprint': 'b' * 64,
  'mobile': true,
});

Event offer(String id) => {
  'type': 'offer',
  'alias': '发送方',
  'icon': 'tablet',
  'fingerprint': 'c' * 64,
  'id': id,
  'files': [
    {'name': 'doc.txt', 'size': 10},
    {'name': 'doc.txt', 'size': 12},
  ],
};

Future<void> _tick(WidgetTester tester, _Core core, List<Event> events) async {
  core.job.events.addAll(events);
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets(
    'a visible check reaches 100% before waiting and sending the full batch',
    (tester) async {
      final core = _Core();
      final tx = Transfer(core: core);
      addTearDown(tx.dispose);
      await tx.send(peer, [XFile('movie.mp4'), XFile('file.txt')]);
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: tx,
            builder: (_, _) =>
                TransferActivity(task: tx, send: true, collapse: () {}),
          ),
        ),
      );
      await _tick(tester, core, [progress(500000, phase: 'hash')]);
      expect(find.text('正在检查文件'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.textContaining('已完成'), findsNothing);
      await _tick(tester, core, [
        progress(1000000, phase: 'hash'),
        {'type': 'waiting'},
      ]);
      expect(find.text('100%'), findsOneWidget);
      expect(tx.completedFiles, 0);
      await _tick(tester, core, []);
      expect(tx.progress, isNull);
      expect(tx.status, contains('等待'));
      await _tick(tester, core, [progress(1000000, total: 20000000)]);
      expect(find.text('5%'), findsOneWidget);
      expect(find.textContaining('已完成 0/2'), findsOneWidget);
      await _tick(tester, core, [
        {'type': 'sent', 'index': 0},
        {'type': 'sent', 'index': 1},
        {'type': 'finished'},
      ]);
      expect(tx.lastSentTo, peer);
    },
  );

  testWidgets('a check finished in one poll goes straight to waiting', (
    tester,
  ) async {
    final core = _Core();
    final tx = Transfer(core: core);
    addTearDown(tx.dispose);
    await tx.send(peer, [XFile('movie.mp4'), XFile('file.txt')]);
    await _tick(tester, core, [
      progress(0, phase: 'hash'),
      progress(1000000, phase: 'hash'),
      {'type': 'waiting'},
    ]);
    expect(tx.progress, isNull);
    expect(tx.status, contains('等待'));
    tx.cancelTransfer();
    await _tick(tester, core, [
      {'type': 'failed', 'message': '已取消发送'},
    ]);
    expect(tx.sending, isFalse);
  });

  test(
    'throughput uses monotonic batch bytes, excludes hash and confirmation',
    () {
      final meter = TransferMeter();
      TransferProgress sample(int ms, int bytes, {String phase = 'send'}) =>
          meter.update(
            progress(bytes, phase: phase),
            Duration(milliseconds: ms),
          );
      expect(sample(0, 0, phase: 'hash').speedLabel, isNull);
      expect(sample(1000, 900000, phase: 'hash').detail, isNull);
      expect(meter.checkStall(const Duration(seconds: 10)), isFalse);
      expect(sample(11000, 0).speedLabel, isNull);
      expect(sample(11080, 8000).etaLabel, isNull);
      final moving = sample(11500, 100000);
      expect(moving.speedLabel, '200.0 KB/s');
      expect(moving.etaSeconds, 5);
      expect(moving.detail, contains('预计还需 5 秒'));
      expect(meter.checkStall(const Duration(milliseconds: 14499)), isFalse);
      expect(meter.checkStall(const Duration(milliseconds: 14500)), isTrue);
      expect(moving.stalled, isTrue);
      expect(moving.etaSeconds, isNull);
      expect(moving.speedLabel, isNull);
      expect(sample(16000, 100000).stalled, isTrue);
      expect(sample(17000, 110000).detail, isNull);
      expect(sample(17500, 310000).bytesPerSecond, 400000);
      expect(sample(17580, 1000000).awaitingConfirmation, isTrue);
      expect(meter.checkStall(const Duration(seconds: 30)), isFalse);
      expect(sample(31000, 0, phase: 'receive').speedLabel, isNull);
      expect(sample(32000, 1, phase: 'receive').etaLabel, contains('1 天'));
      expect(sample(33000, 1000000, phase: 'receive').detail, contains('校验'));
      expect(
        meter.update(progress(0, total: 0), Duration.zero).etaSeconds,
        isNull,
      );
    },
  );

  test(
    'a changed total, rollback, phase switch or per-file acknowledgement resets estimates',
    () {
      final meter = TransferMeter();
      TransferProgress sample(int sec, Event event) =>
          meter.update(event, Duration(seconds: sec));
      sample(0, progress(0));
      expect(sample(1, progress(2000)).speedLabel, isNotNull);
      expect(sample(2, progress(1000)).speedLabel, isNull);
      expect(sample(3, progress(2000, total: 4000)).speedLabel, isNull);
      expect(
        sample(4, progress(2400, phase: 'receive', total: 4000)).speedLabel,
        isNull,
      );
      final waiting = sample(6, {
        ...progress(2500),
        'fileTotal': 200,
        'fileBytes': 200,
      });
      expect(waiting.awaitingConfirmation, isTrue);
      expect(waiting.speedLabel, isNull);
      expect(waiting.etaLabel, isNull);
      expect(sample(8, progress(2600)).speedLabel, isNull);
      expect(sample(9, progress(2800)).speedLabel, isNotNull);
      expect(sample(0, progress(3000)).speedLabel, isNull);
    },
  );

  testWidgets(
    'failed or cancelled sends preserve only confirmed indices, never trust before finished',
    (tester) async {
      final log = TransferHistory.memory();
      final core = _Core();
      final tx = Transfer(
        core: core,
        history: log,
        deviceName: '易连',
        icon: 'tablet',
        identity: {'key': 'private-key'},
      );
      addTearDown(tx.dispose);
      addTearDown(log.dispose);
      final files = [
        XFile(p.join('one', 'doc.txt')),
        XFile(p.join('two', 'doc.txt')),
      ];
      await tx.scan();
      expect(core.request, {'action': 'scan', 'alias': '易连'});
      tx.stop();
      expect(tx.alias, '易连');
      expect(peer.icon, 'phone');
      await tx.send(peer, files);
      expect(core.request['identity'], {'key': 'private-key'});
      expect(core.request['icon'], 'tablet');
      await _tick(tester, core, [
        progress(900000, phase: 'hash'),
        {'type': 'waiting'},
      ]);
      expect(tx.progress, isNull);
      expect(tx.status, contains('等待'));
      await _tick(tester, core, [
        {
          ...progress(400000),
          'index': 1,
          'fileTotal': 400000,
          'fileBytes': 400000,
        },
        {'type': 'sent', 'index': 1},
        {'type': 'sent', 'index': 1},
      ]);
      expect(tx.lastSentTo, isNull);
      await _tick(tester, core, [
        {'type': 'failed', 'message': 'https://host?token=private-key'},
      ]);
      expect(tx.status, isNot(contains('private-key')));
      expect(tx.status, contains('1/2'));
      expect(tx.retryBatch!.outstanding, [files.first]);
      expect(tx.lastSentTo, isNull);
      await log.settled;
      expect(log.sent.single.result, HistoryResult.partial);
      expect(log.sent.single.files.single.path, isNull);
      expect(log.sent.single.files.single.size, 400000);
      await tx.send(peer, tx.retryBatch!.outstanding);
      tx.cancelTransfer();
      await _tick(tester, core, [
        progress(500),
        {'type': 'waiting'},
      ]);
      expect(tx.status, contains('取消'));
      expect(tx.progress, isNull);
      await _tick(tester, core, [
        {'type': 'failed', 'message': '已取消发送'},
      ]);
      await log.settled;
      expect(log.sent.first.result, HistoryResult.cancelled);
      await tx.send(peer, tx.retryBatch!.outstanding);
      await _tick(tester, core, [
        {'type': 'sent', 'index': 0},
        {'type': 'finished'},
      ]);
      await log.settled;
      expect(tx.lastSentTo, peer);
      expect(log.sent.first.result, HistoryResult.completed);
      tx.selectionChanged();
      expect(tx.lastSentTo, isNull);
    },
  );

  testWidgets(
    'inbound log uses committed destinations and one row per accepted batch',
    (tester) async {
      final log = TransferHistory.memory();
      final core = _Core();
      final folder = Directory.systemTemp.path;
      final rx = Transfer(
        core: core,
        history: log,
        chooseDirectory: () async => folder,
      );
      addTearDown(rx.dispose);
      addTearDown(log.dispose);
      await rx.listen();
      await _tick(tester, core, [offer('denied')]);
      rx.reject();
      await _tick(tester, core, [
        {'type': 'error', 'id': 'denied', 'message': '已拒绝接收'},
        offer('partial'),
      ]);
      expect(log.entries, isEmpty);
      expect(rx.offer!.icon, 'tablet');
      await rx.accept();
      final saved = p.join(folder, 'doc (1).txt');
      final received = {'type': 'received', 'path': saved, 'index': 1};
      await _tick(tester, core, [
        {...received, 'id': 'old'},
        {...received, 'id': 'partial'},
        {...received, 'id': 'partial'},
        {'type': 'error', 'id': 'partial', 'message': '发送方已断开连接'},
      ]);
      await log.settled;
      expect(rx.status, contains('已保存 1/2'));
      expect(rx.lastReceivedFrom, isNull);
      expect(rx.lastSavedPath, saved);
      final file = log.received.single.files.single;
      expect(file.name, 'doc (1).txt');
      expect(file.path, saved);
      expect(file.size, 12);
      await _tick(tester, core, [offer('complete')]);
      expect(rx.lastSavedPath, isNull);
      final accepted = rx.offer;
      await rx.accept();
      await _tick(tester, core, [
        {...received, 'id': 'complete'},
        {
          'type': 'received',
          'id': 'complete',
          'path': p.join(folder, 'doc.txt'),
          'index': 0,
        },
        {'type': 'done', 'id': 'complete'},
      ]);
      await log.settled;
      expect(rx.lastReceivedFrom, accepted);
      expect(log.received.first.result, HistoryResult.completed);
      expect(log.received.first.completed, 2);
      await _tick(tester, core, [offer('next')]);
      expect(rx.lastReceivedFrom, isNull);
      await rx.accept();
      await _tick(tester, core, [
        {
          'type': 'error',
          'id': 'next',
          'code': 'insufficient_space',
          'available': 0,
          'required': 3000,
        },
      ]);
      expect(rx.status, contains('3.0 KB'));
      await log.settled;
      expect(log.received.first.result, HistoryResult.failed);
      expect(log.received.length, 3);
      rx.stop();
    },
  );
}
