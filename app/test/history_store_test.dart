import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easylink/history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

HistoryEntry record(String peer, {bool incoming = false, String? path}) =>
    HistoryEntry(
      incoming: incoming,
      peer: peer,
      time: DateTime(2026, 8, 1, 20),
      total: 2,
      result: HistoryResult.partial,
      files: [HistoryFile(name: '照片 (1).png', path: path, size: 12)],
    );

Future<Directory> sandbox() async {
  final dir = await Directory.systemTemp.createTemp('easylink-history-');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

void main() {
  test(
    'sent motion flags survive restart without picker paths or access tickets',
    () async {
      final dir = await sandbox();
      final history = TransferHistory(directory: () async => dir);
      addTearDown(history.dispose);
      await history.add(
        HistoryEntry(
          incoming: false,
          peer: '电脑',
          time: DateTime.now(),
          total: 2,
          result: HistoryResult.completed,
          files: [
            HistoryFile(
              name: 'live.jpg',
              sentMotion: true,
              motionTicket: Future.value('session-only'),
              motionVideoTicket: Future.value('session-only-video'),
            ),
            const HistoryFile(name: 'still.jpg'),
          ],
        ),
      );
      expect(
        await history.sent.single.files.first.motionTicket,
        'session-only',
      );
      expect(
        await history.sent.single.files.first.motionVideoTicket,
        'session-only-video',
      );
      final restored = TransferHistory(directory: () async => dir);
      addTearDown(restored.dispose);
      await restored.ready;
      final entry = restored.sent.single;
      expect(entry.files.map((file) => file.sentMotion), [true, false]);
      expect(entry.files.first.motionTicket, isNull);
      expect(entry.files.first.motionVideoTicket, isNull);
      expect(entry.files.first.path, isNull);
      expect(
        await dir.listSync().whereType<File>().single.readAsString(),
        isNot(contains('session-only')),
      );
    },
  );

  test(
    'remove only selected metadata, preserve files and elapsed time after restart',
    () async {
      final dir = await sandbox();
      final file = await File(
        p.join(dir.path, '照片 (1).png'),
      ).writeAsString('keep');
      final history = TransferHistory(directory: () async => dir);
      addTearDown(history.dispose);
      await history.add(record('旧设备', incoming: true, path: file.path));
      final selected = history.entries.single;
      await history.add(
        HistoryEntry(
          incoming: false,
          peer: '电脑',
          time: DateTime.now(),
          elapsedMs: 2350,
          total: 1,
          result: HistoryResult.completed,
          files: const [HistoryFile(name: 'test.txt', size: 850)],
        ),
      );
      expect(await history.remove({selected}), isTrue);
      final reopened = TransferHistory(directory: () async => dir);
      addTearDown(reopened.dispose);
      await reopened.ready;
      expect(reopened.entries.single.elapsedMs, 2350);
      expect(await file.readAsString(), 'keep');
    },
  );

  test(
    'round trip keeps the received destination, never outgoing paths or payloads',
    () async {
      final dir = await sandbox();
      final file = File(p.join(dir.path, '照片 (1).png'));
      await file.writeAsString('secret-file-payload');
      TransferHistory open() => TransferHistory(directory: () async => dir);
      final first = open();
      addTearDown(first.dispose);
      final writes = await Future.wait([
        first.add(record('电脑', incoming: true, path: file.path)),
        first.add(
          record('https://peer?token=sent', path: '/private/照片 (1).png'),
        ),
        first.add(record('A' * 64)),
      ]);
      expect(writes, everyElement(isTrue));
      final json = dir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.json'),
      );
      final raw = await json.readAsString();
      for (final secret in [
        'secret-file-payload',
        '/private',
        'token=sent',
        'A' * 64,
      ]) {
        expect(raw, isNot(contains(secret)));
      }
      final reopened = open();
      addTearDown(reopened.dispose);
      await reopened.ready;
      expect(reopened.sent, hasLength(2));
      expect(reopened.sent.first.files.single.path, isNull);
      final entry = reopened.received.single;
      expect(entry.time, DateTime(2026, 8, 1, 20));
      expect(entry.completed, 1);
      expect(entry.total, 2);
      expect(entry.files.single.path, file.path);
      expect(entry.result, HistoryResult.partial);
      expect(reopened.entries.last.peer, '电脑');
      expect(() => reopened.entries.clear(), throwsUnsupportedError);
      expect(await reopened.clear(incoming: true), isTrue);
      expect(reopened.received, isEmpty);
      expect(reopened.sent.length, 2);
      expect(await json.readAsString(), isNot(contains('电脑')));
      expect(await reopened.clear(), isTrue);
      expect(await json.exists(), isFalse);
      expect(await file.readAsString(), 'secret-file-payload');
    },
  );

  test(
    'queued add and clear cannot restore stale records after a slow initial read',
    () async {
      final dir = await sandbox();
      final first = TransferHistory(directory: () async => dir);
      await first.add(record('before'));
      first.dispose();
      final gate = Completer<Directory>();
      final log = TransferHistory(directory: () => gate.future);
      final a = log.add(record('discard'));
      final b = log.clear();
      final c = log.add(record('after', incoming: true));
      expect(log.loading, isTrue);
      gate.complete(dir);
      await Future.wait([a, b, c]);
      log.dispose();
      final again = TransferHistory(directory: () async => dir);
      addTearDown(again.dispose);
      await again.ready;
      expect(again.entries.single.peer, 'after');
    },
  );

  test('bounded by direction and a clear can target only sent files', () async {
    final log = TransferHistory.memory();
    addTearDown(log.dispose);
    for (int i = 0; i < 125; ++i) {
      await log.add(record('device-$i', incoming: i.isEven));
    }
    expect(log.entries.length, 100);
    expect(log.sent.length, 50);
    expect(log.received.length, 50);
    expect(log.entries.first.peer, 'device-124');
    expect(await log.clear(incoming: false), isTrue);
    expect(log.entries.length, 50);
    expect(log.sent, isEmpty);
  });

  test(
    'recover valid rows independently, refuse traversal and tolerate broken JSON',
    () async {
      final dir = await sandbox();
      final path = p.join(dir.path, '照片 (1).png');
      TransferHistory open() => TransferHistory(directory: () async => dir);
      final first = open();
      await first.add(record('valid', incoming: true, path: path));
      first.dispose();
      final file = dir.listSync().whereType<File>().single;
      final data = jsonDecode(await file.readAsString()) as Map;
      final rows = data['entries'] as List;
      final recordData = rows.single as Map;
      (recordData['files'] as List).first['path'] = p.join(
        dir.path,
        '..',
        '照片 (1).png',
      );
      rows.addAll([
        null,
        {'secret': 'a'},
        {...recordData, 'total': 10000000},
      ]);
      await file.writeAsString(jsonEncode(data));
      final repaired = open();
      await repaired.ready;
      expect(repaired.warning, isNotNull);
      expect(repaired.entries.single.files.single.path, isNull);
      repaired.dispose();
      await file.writeAsString('{"invalid');
      final broken = open();
      await broken.ready;
      expect(broken.warning, isNotNull);
      expect(broken.entries, isEmpty);
      expect(await broken.add(record('back')), isTrue);
      expect(broken.warning, isNull);
      broken.dispose();
    },
  );

  test(
    'failed storage keeps a visible in-memory row and reports unsuccessful clearing',
    () async {
      final log = TransferHistory(
        directory: () async => throw const FileSystemException(),
      );
      addTearDown(log.dispose);
      await log.ready;
      expect(log.warning, isNotNull);
      expect(await log.add(record('本次')), isFalse);
      expect(log.entries.single.peer, '本次');
      expect(await log.clear(), isFalse);
      expect(log.entries, hasLength(1));
    },
  );
}
