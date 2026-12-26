import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:easylink/inbox.dart' show FileThumbnail;
import 'package:easylink/history.dart';
import 'package:easylink/history_view.dart';
import 'package:easylink/main.dart' show FilePage;
import 'package:easylink/motion_bridge.dart';
import 'package:easylink/motion_photos.dart';
import 'package:easylink/motion_send.dart';
import 'package:easylink/motion_view.dart'
    show SentMotionBadge, MotionPhotoPreview;
import 'package:easylink/native_job.dart';
import 'package:easylink/transfer.dart';
import 'package:easylink/v2.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Jobs implements NativeCore, NativeJob {
  final requests = <Event>[];
  final events = Queue<Event>();
  @override
  NativeJob start(Event request) {
    requests.add(request);
    return this;
  }

  @override
  void close() {}
  @override
  Event? poll() => events.isEmpty ? null : events.removeFirst();
  @override
  bool command(Event decision) => true;
}

class _AndroidPicker {
  _AndroidPicker(WidgetTester tester, Map<String, String> leases) {
    const channel = MethodChannel('io.easylinklabs.easylink/share');
    const files = MethodChannel('io.easylinklabs.easylink/files');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(files, (call) async {
      if (call.method != 'pickMedia') throw MissingPluginException();
      picks++;
      return selection;
    });
    String? resolveTicket(String ticket) {
      final index = int.parse(ticket.split('-').last);
      return leases[remembered[index]];
    }

    MotionBridge.debugInspectionCore = inspection;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'rememberMotion':
          remembered.add(call.arguments as String);
          return 'ticket-${remembered.length - 1}';
        case 'reopenMotion':
          return resolveTicket(call.arguments as String);
        case 'syncMotionHistory':
          final args = call.arguments as Map;
          final keep = (args['keep'] as List).cast<String>().toSet();
          saved.removeWhere((id, _) => !keep.contains(id));
          for (final entry in (args['bind'] as Map).entries) {
            final tickets = (entry.value as List).cast<String>();
            final sources = tickets
                .map(resolveTicket)
                .whereType<String>()
                .toList();
            if (sources.length == tickets.length && keep.contains(entry.key)) {
              saved[entry.key as String] = sources;
            }
          }
          return saved.keys.toList();
        case 'reopenSavedMotion':
          return saved[call.arguments];
        case 'release':
          released.addAll((call.arguments as List).cast<String>());
          return null;
        default:
          throw MissingPluginException();
      }
    });
    addTearDown(() {
      MotionBridge.debugInspectionCore = null;
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(files, null);
    });
  }
  final saved = <String, List<String>>{};
  int picks = 0;
  List<String> selection = [];
  final remembered = <String>[];
  final released = <String>[];
  final inspection = _Jobs();
}

Peer _peer([Object? target]) => Peer.fromEvent({
  'alias': 'Phone',
  'endpoint': '192.168.1.2:1234',
  'fingerprint': 'C' * 64,
  'motionTarget': ?target,
});

const _live = MotionInfo(embedded: true, format: 'google', hdr: true);
const _part = MotionInfo(embedded: false, format: 'apple', identifier: 'I');
Future<MotionPhotos> _photos(
  List<String> files, [
  MotionInfo info = _live,
]) async {
  final album = MotionPhotos(inspect: (_) async => info);
  await album.add(files);
  return album;
}

void main() {
  testWidgets(
    'the Live label stays visible when Android preview becomes available',
    (tester) async {
      final ticket = Completer<String?>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SentMotionBadge(
              HistoryFile(
                name: 'live.jpg',
                sentMotion: true,
                motionTicket: ticket.future,
              ),
            ),
          ),
        ),
      );
      expect(find.text('实况'), findsOneWidget);
      ticket.complete('authorized');
      await tester.pumpAndSettle();
      expect(find.text('实况'), findsOneWidget);
      expect(find.byTooltip('预览实况原片'), findsOneWidget);
    },
  );

  for (final (source, reopened) in const [
    ('/proc/self/fd/12/345/678/1234', '/proc/self/fd/19/345/678/1234'),
    (
      '/data/user/0/app/cache/shares/session',
      '/data/user/0/app/cache/shares/replay',
    ),
  ]) {
    testWidgets(
      'Android sent history reopens a released original from $source',
      (tester) async {
        tester.view
          ..physicalSize = const Size(360, 800)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final path = '$source/IMG_001.jpg';
        final lease = '$reopened/IMG_001.jpg';
        final picker = _AndroidPicker(tester, {path: lease});
        final album = await _photos([path]);
        final batch = SendBatch(_peer(), [XFile(path)], null, selection: album);
        expect(batch.photos.single, isNotNull);
        final history = TransferHistory.memory();
        addTearDown(history.dispose);
        final jobs = _Jobs();
        final tx = Transfer(core: jobs, history: history);
        await tester.pumpWidget(
          MaterialApp(
            home: FilePage(sender: tx, pickFiles: () async => []),
          ),
        );
        await tester.pumpAndSettle();
        await tx.sendBatch(batch);
        album.remove([path]);
        jobs.events.addAll([
          {'type': 'sent', 'index': 0},
          {'type': 'finished'},
        ]);
        await tester.pump(const Duration(milliseconds: 100));
        await history.settled;
        expect(find.text('发送完成'), findsOneWidget);
        expect(find.text('实况'), findsOneWidget);
        expect(history.sent.single.files.single.sentMotion, isTrue);
        expect(history.sent.single.files.single.path, isNull);
        expect(picker.remembered, [path]);
        await tester.pumpWidget(
          MaterialApp(home: HistoryView(history: history, unified: true)),
        );
        await tester.pumpAndSettle();
        for (final target in [
          find.text('实况'),
          find.text('IMG_001.jpg'),
          find.byType(FileThumbnail),
        ]) {
          picker.inspection.events.add({
            'type': 'motion',
            'embedded': true,
            'format': 'xiaomi',
          });
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(find.text('文件详情'), findsNothing);
          expect(find.byType(MotionPhotoPreview), findsOneWidget);
          expect(
            tester
                .widget<MotionPhotoPreview>(find.byType(MotionPhotoPreview))
                .photo
                .path,
            lease,
          );
          expect(picker.inspection.requests.last['path'], lease);
          expect(picker.released, isEmpty);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
          expect(picker.released, [lease]);
          picker.released.clear();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'both rows of an Android sent pair open the original still and clip together',
    (tester) async {
      const source = '/data/user/0/app/cache/shares/session';
      const leases = {
        '$source/image.jpg': '$source/again.jpg',
        '$source/image.mov': '$source/again.mov',
      };
      final picker = _AndroidPicker(tester, leases);
      final paths = leases.keys.toList();
      final album = await _photos(paths, _part);
      final batch = SendBatch(
        _peer(),
        paths.map(XFile.new).toList(),
        null,
        selection: album,
      );
      final history = TransferHistory.memory();
      addTearDown(history.dispose);
      final jobs = _Jobs();
      final tx = Transfer(core: jobs, history: history);
      addTearDown(tx.dispose);
      await tx.sendBatch(batch);
      album.remove(paths);
      jobs.events.addAll([
        {'type': 'sent', 'index': 0},
        {'type': 'sent', 'index': 1},
        {'type': 'finished'},
      ]);
      await tester.pump(const Duration(milliseconds: 100));
      await history.settled;
      expect(picker.remembered, paths);
      await tester.pumpWidget(
        MaterialApp(home: BatchView(history.sent.single)),
      );
      await tester.pumpAndSettle();
      for (final path in paths) {
        for (final _ in paths) {
          picker.inspection.events.add({
            'type': 'motion',
            'identifier': 'pair',
            'embedded': false,
          });
        }
        await tester.tap(find.text(p.basename(path)));
        await tester.pumpAndSettle();
        final photo = tester
            .widget<MotionPhotoPreview>(find.byType(MotionPhotoPreview))
            .photo;
        expect([photo.path, photo.video], leases.values);
        expect(picker.released, isEmpty);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(picker.released, leases.values);
        picker.released.clear();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final paired in [false, true]) {
    testWidgets(
      'Android sent history reopens after a cold start (paired: $paired)',
      (tester) async {
        const still = '/proc/self/fd/12/345/678/1234/live.jpg';
        const reopened = '/proc/self/fd/65/345/678/1234/live.jpg';
        const clip = '/data/user/0/app/cache/shares/session/live.mov';
        const reopenedClip = '/data/user/0/app/cache/shares/new/live.mov';
        final picker = _AndroidPicker(tester, {
          still: reopened,
          clip: reopenedClip,
        });
        final directory = Directory.systemTemp.createTempSync(
          'el-motion-cold-',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        TransferHistory open() => TransferHistory(
          directory: () async => directory,
          motionChannel: const MethodChannel('io.easylinklabs.easylink/share'),
        );
        late TransferHistory history;
        await tester.runAsync(() async {
          final first = open();
          final ticket = MotionBridge.rememberSent(still);
          final videoTicket = paired ? MotionBridge.rememberSent(clip) : null;
          final files = [
            for (final name in ['live.jpg', if (paired) 'live.mov'])
              HistoryFile(
                name: name,
                sentMotion: true,
                motionTicket: ticket,
                motionVideoTicket: videoTicket,
              ),
          ];
          final stored = await first.add(
            HistoryEntry(
              incoming: false,
              peer: 'Phone',
              time: DateTime.now(),
              total: files.length,
              result: HistoryResult.completed,
              files: files,
            ),
          );
          expect(stored, isTrue);
          expect(picker.saved, hasLength(1));
          final json = directory
              .listSync()
              .whereType<File>()
              .single
              .readAsStringSync();
          expect(json, contains('motionRef'));
          for (final secret in [
            '/proc/self',
            '/data/user',
            'ticket-',
            'content://',
          ]) {
            expect(json, isNot(contains(secret)));
          }
          first.dispose();
          picker.remembered.clear();
          history = open();
          await history.ready;
        });
        addTearDown(history.dispose);
        final file = history.sent.single.files.last;
        expect(file.motionTicket, isNull);
        expect(file.motionVideoTicket, isNull);
        expect(file.motionLink!.available, isTrue);
        expect(picker.inspection.requests, isEmpty);
        await tester.pumpWidget(
          MaterialApp(home: HistoryView(history: history, unified: true)),
        );
        await tester.pumpAndSettle();
        if (paired) {
          await tester.tap(find.text('2 个文件'));
          await tester.pumpAndSettle();
          expect(find.byType(BatchView), findsOneWidget);
        }
        for (final _ in history.sent.single.files) {
          picker.inspection.events.add({
            'type': 'motion',
            'embedded': !paired,
            if (paired) 'identifier': 'paired-clip',
          });
        }
        await tester.tap(find.text(file.name));
        await tester.pumpAndSettle();
        final photo = tester
            .widget<MotionPhotoPreview>(find.byType(MotionPhotoPreview))
            .photo;
        expect(photo.path, reopened);
        expect(photo.video, paired ? reopenedClip : null);
        expect(find.byType(AlertDialog), findsNothing);
        expect(picker.picks, 0);
        expect(picker.remembered, isEmpty);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(picker.released, [reopened, if (paired) reopenedClip]);
        await tester.runAsync(() async {
          expect(await history.clear(incoming: true), isTrue);
          expect(picker.saved, hasLength(1));
          expect(await history.remove({history.sent.single}), isTrue);
          expect(picker.saved, isEmpty);
          expect(await file.motionLink!.reconnect(['stale-ticket']), isFalse);
        });
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'reselecting one legacy row survives relaunch without linking a same-name file',
    (tester) async {
      const path = '/proc/self/fd/12/345/678/1234/old.jpg';
      final picker = _AndroidPicker(tester, {path: path});
      final directory = Directory.systemTemp.createTempSync(
        'el-motion-legacy-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final journal = File(p.join(directory.path, 'transfer-history-v1.json'));
      journal.writeAsStringSync(
        '{"version":1,"entries":[{"incoming":false,'
        '"time":1700000000000,"peer":"Phone","total":2,"result":"completed",'
        '"files":[{"name":"old.jpg","motion":true},{"name":"old.jpg","motion":true}]}]}',
      );
      await tester.runAsync(() async {
        final first = TransferHistory(
          directory: () async => directory,
          motionChannel: const MethodChannel('io.easylinklabs.easylink/share'),
        );
        await first.ready;
        final firstLink = first.sent.single.files.first.motionLink!;
        expect(firstLink.available, isFalse);
        expect(
          await firstLink.reconnect([(await MotionBridge.rememberSent(path))!]),
          isTrue,
        );
        first.dispose();
        picker.remembered.clear();
        final second = TransferHistory(
          directory: () async => directory,
          motionChannel: const MethodChannel('io.easylinklabs.easylink/share'),
        );
        await second.ready;
        final rows = second.sent.single.files;
        expect(rows.first.motionLink!.available, isTrue);
        expect(rows.last.motionLink!.available, isFalse);
        expect(await MotionBridge.reopenSaved(rows.first.motionLink!.id), [
          path,
        ]);
        expect(await second.clear(incoming: false), isTrue);
        expect(picker.saved, isEmpty);
        second.dispose();
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'a different original can be previewed without changing an old history entry',
    (tester) async {
      const candidate = '/proc/self/fd/43/345/678/1000/other.jpg';
      final picker = _AndroidPicker(tester, {candidate: candidate});
      final directory = Directory.systemTemp.createTempSync(
        'el-motion-mismatch-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      late TransferHistory history;
      await tester.runAsync(() async {
        history = TransferHistory(
          directory: () async => directory,
          motionChannel: const MethodChannel('io.easylinklabs.easylink/share'),
        );
        await history.add(
          HistoryEntry(
            incoming: false,
            peer: 'Phone',
            time: DateTime.now(),
            total: 1,
            result: HistoryResult.completed,
            files: const [
              HistoryFile(name: 'original.jpg', sentMotion: true, size: 1000),
            ],
          ),
        );
      });
      addTearDown(history.dispose);
      picker.selection = [candidate];
      picker.inspection.events.add({'type': 'motion', 'embedded': true});
      await tester.pumpWidget(
        MaterialApp(home: HistoryView(history: history, unified: true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('original.jpg'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择原片'));
      await tester.pumpAndSettle();
      expect(find.text('关联并预览'), findsOneWidget);
      await tester.tap(find.text('仅本次预览'));
      await tester.pumpAndSettle();
      expect(find.byType(MotionPhotoPreview), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(picker.saved, isEmpty);
      expect(picker.remembered, isEmpty);
      expect(picker.released, [candidate]);
      expect(history.sent.single.files.single.motionLink!.available, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'an expired Android source prompts before picking and never sends or binds the new selection',
    (tester) async {
      const still = '/data/user/0/app/cache/shares/temp/pair.jpg';
      const clip = '/data/user/0/app/cache/shares/temp/pair.mov';
      const picked = '/proc/self/fd/43/345/678/1234/live.jpg';
      final picker = _AndroidPicker(tester, {still: still});
      final history = TransferHistory.memory([
        HistoryEntry(
          incoming: false,
          peer: 'Phone',
          time: DateTime.now(),
          total: 1,
          result: HistoryResult.completed,
          files: [
            HistoryFile(
              name: 'pair.jpg',
              sentMotion: true,
              motionTicket: MotionBridge.rememberSent(still),
              motionVideoTicket: MotionBridge.rememberSent(clip),
            ),
          ],
        ),
      ]);
      addTearDown(history.dispose);
      await tester.pumpWidget(
        MaterialApp(home: HistoryView(history: history, unified: true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('pair.jpg'));
      await tester.pumpAndSettle();
      expect(find.text('文件详情'), findsNothing);
      expect(find.text('重新选择实况原片'), findsOneWidget);
      expect(picker.released, [still]);
      expect(picker.picks, 0);
      expect(picker.inspection.requests, isEmpty);
      picker.selection = [picked];
      picker.inspection.events.add({'type': 'motion', 'embedded': true});
      await tester.tap(find.text('选择原片'));
      await tester.pumpAndSettle();
      expect(picker.picks, 1);
      expect(
        tester
            .widget<MotionPhotoPreview>(find.byType(MotionPhotoPreview))
            .photo
            .path,
        picked,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(picker.released, [still, picked]);
      expect(picker.remembered, [still, clip]);
      expect(history.sent.single.files.single.name, 'pair.jpg');
      expect(history.sent.single.files.single.path, isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'an old Android marker cannot open details or turn an ordinary photo into a Live photo',
    (tester) async {
      final picker = _AndroidPicker(tester, {});
      const path = '/data/user/0/app/cache/shares/selected/not-live.jpg';
      picker.selection = [path];
      picker.inspection.events.add({'type': 'motion', 'embedded': false});
      final history = TransferHistory.memory([
        HistoryEntry(
          incoming: false,
          peer: 'Phone',
          time: DateTime.now(),
          total: 1,
          result: HistoryResult.completed,
          files: const [HistoryFile(name: 'old.jpg', sentMotion: true)],
        ),
      ]);
      addTearDown(history.dispose);
      await tester.pumpWidget(
        MaterialApp(home: HistoryView(history: history, unified: true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('实况'));
      await tester.pumpAndSettle();
      expect(find.text('重新选择实况原片'), findsOneWidget);
      expect(find.text('文件详情'), findsNothing);
      expect(picker.picks, 0);
      await tester.tap(find.text('选择原片'));
      await tester.pumpAndSettle();
      expect(picker.picks, 1);
      expect(find.byType(MotionPhotoPreview), findsNothing);
      expect(find.text('请选择一张实况照片，或配套的照片和视频。'), findsOneWidget);
      expect(picker.released, [path]);
      expect(picker.remembered, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  test(
    'same names, late inspection and partial pairs keep the right markers',
    () async {
      final album = await _photos(['a/photo.jpg']);
      final batch = SendBatch(
        _peer(),
        [XFile('a/photo.jpg'), XFile('b/photo.jpg')],
        null,
        selection: album,
      );
      batch
        ..acknowledge(1)
        ..acknowledge(0);
      expect(batch.confirmedMotion().keys, [0]);

      final delayed = MotionPhotos(inspect: (_) async => _live);
      final inspection = delayed.add(['later.jpg']);
      final early = SendBatch(
        _peer(),
        [XFile('later.jpg')],
        null,
        selection: delayed,
      )..acknowledge(0);
      expect(early.awaitingMotion(), isTrue);
      await inspection;
      expect(early.confirmedMotion().keys, [0]);

      final pair = await _photos(['x.jpg', 'x.mov'], _part);
      final paired = SendBatch(
        _peer(),
        [XFile('x.jpg'), XFile('x.mov')],
        null,
        selection: pair,
      )..acknowledge(0);
      expect(paired.confirmedMotion(), isEmpty);
      paired.acknowledge(1);
      expect(paired.confirmedMotion().keys, [0, 1]);
    },
  );

  test(
    'settings survive restart, old or invalid preferences keep originals',
    () {
      final prefs = Preferences();
      expect(prefs.motion.mode, MotionSendMode.original);
      final old = prefs.serialize().split('\n')..removeLast();
      for (final mode in MotionSendMode.values) {
        prefs.motion = MotionSendPreference(
          mode,
          target: mode == MotionSendMode.target ? 'apple' : null,
        );
        final restored = Preferences()
          ..restoreMedia(prefs.serialize().split('\n'));
        expect(restored.motion.mode, mode);
        expect(restored.motion.target, prefs.motion.target);
      }
      for (final value in [
        null,
        'target=',
        'target=unknown',
        'auto',
        'smart=apple',
      ]) {
        prefs.restoreMedia([...old, ?value]);
        expect(prefs.motion.mode, MotionSendMode.original);
      }
    },
  );

  test('ignore malformed, unknown and absent receiver formats', () {
    for (final target in [
      null,
      true,
      15,
      'apple ',
      'Apple',
      '../google',
      'unrecognized',
    ]) {
      expect(_peer(target).motionTarget, isNull);
    }
    for (final target in MotionBridge.targets) {
      expect(_peer(target).motionTarget, target);
    }
  });

  testWidgets(
    'receiver hints go to listen only and late lookups cannot reopen a stopped listener',
    (tester) async {
      final jobs = _Jobs();
      final first = Completer<String?>();
      var calls = 0;
      final tx = Transfer(
        core: jobs,
        localTarget: () async => ++calls == 1 ? first.future : 'apple',
      );
      final pending = tx.listen();
      tx.stop();
      await tx.listen();
      first.complete('vivo');
      await pending;
      expect(jobs.requests.single['motionTarget'], 'apple');
      tx.stop();
      await tx.scan();
      expect(jobs.requests.last.containsKey('motionTarget'), isFalse);
      tx.stop();
      await tx.send(_peer('apple'), [XFile('x.jpg')]);
      expect(jobs.requests.last.containsKey('motionTarget'), isFalse);
      expect(calls, 2);
      tx.dispose();
    },
  );

  test('unsupported devices still listen with no target', () async {
    final jobs = _Jobs();
    for (final value in [null, 'bad']) {
      final rx = Transfer(core: jobs, localTarget: () async => value);
      await rx.listen();
      expect(jobs.requests.last.containsKey('motionTarget'), isFalse);
      rx.dispose();
    }
  });

  test(
    'verified targets, unselected companions and unsupported targets never stage',
    () async {
      var calls = 0;
      for (final (format, target) in [
        ('google', 'google'),
        ('microvideo', 'xiaomi'),
        ('oplus', 'oneplus'),
        ('oplus', 'oppo'),
        ('google', 'honor'),
        ('google', 'bad'),
        ('apple', 'samsung'),
      ]) {
        final album = format == 'apple'
            ? await _photos(['a.jpg', 'a.mov'], _part)
            : await _photos(
                ['a.jpg'],
                MotionInfo(
                  embedded: true,
                  format: format,
                  directTargets: {target},
                ),
              );
        final original = XFile('a.jpg');
        final plan = await MotionSendPlan.prepare(
          [original],
          album,
          target,
          cancelled: () => false,
          stage: (path, {video, required target}) async {
            calls++;
            return [];
          },
        );
        expect(plan!.files.single, same(original));
      }
      expect(calls, 0);
    },
  );

  test(
    'recovered vivo and generic MicroVideo never skip a required repair',
    () async {
      final dir = await Directory.systemTemp.createTemp('motion-repair-');
      addTearDown(() => dir.delete(recursive: true));
      final copy = await File(
        p.join(dir.path, 'repaired.jpg'),
      ).writeAsString('new');
      for (final (format, target, direct) in [
        ('vivo', 'vivo', <String>{}),
        ('microvideo', 'xiaomi', {'vivo'}),
        ('huawei', 'honor', {'huawei'}),
        ('google', 'google', <String>{}),
      ]) {
        final album = await _photos(
          ['a.jpg'],
          MotionInfo(
            embedded: true,
            format: format,
            directTargets: direct,
            still: 'heic',
            nonstandardAudio: true,
          ),
        );
        final plan = await MotionSendPlan.prepare(
          [XFile('a.jpg')],
          album,
          target,
          cancelled: () => false,
          stage: (path, {video, required target}) async => [copy.path],
          release: (_) async {},
        );
        expect(plan!.converted, 1);
        expect(plan.hasHeic, isTrue);
        expect(plan.nonstandardAudio, isTrue);
        expect(plan.files.single.path, copy.path);
      }
    },
  );

  test(
    'conversion failure, Apple AVIF and file-count limits keep originals visible',
    () async {
      final photos = await _photos(['a.jpg', 'b.avif']);
      final files = [XFile('a.jpg'), XFile('b.avif')];
      var calls = 0;
      Future<MotionSendPlan?> run() => MotionSendPlan.prepare(
        files,
        photos,
        'apple',
        cancelled: () => false,
        stage: (path, {video, required target}) async {
          calls++;
          throw const FileSystemException();
        },
      );
      final plan = (await run())!;
      expect(plan.files, files);
      expect(plan.failed, 2);
      expect(calls, 1);
      files.addAll(List.generate(510, (i) => XFile('$i.txt')));
      final full = (await run())!;
      expect(full.files, files);
      expect(calls, 1);
    },
  );

  test(
    'a private copy replaces both members in place, cancelled work frees only copies',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'motion-stage-test-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final path = p.join(folder.path, 'converted.jpg');
      final album = await _photos(['still.jpg', 'clip.mov'], _part);
      final files = [
        'before',
        'clip.mov',
        'between',
        'still.jpg',
        'after',
      ].map(XFile.new).toList();
      final released = <String>[];
      var cancelled = false;
      Future<MotionSendPlan?> run(bool cancel) => MotionSendPlan.prepare(
        files,
        album,
        'vivo',
        cancelled: () => cancelled,
        stage: (source, {video, required target}) async {
          expect([source, video, target], ['still.jpg', 'clip.mov', 'vivo']);
          await File(path).writeAsString('new');
          cancelled = cancel;
          return [path];
        },
        release: (paths) async => released.addAll(paths),
      );
      final result = (await run(false))!;
      expect(result.files.map((f) => f.path), [
        'before',
        path,
        'between',
        'after',
      ]);
      expect(result.converted, 1);
      expect((result.files[1] as StagedMotionFile).bytes, 3);
      expect(
        StagedMotionFile.sources(result.files),
        files.map((f) => f.path).toSet(),
      );
      expect(files, hasLength(5));
      expect(released, isEmpty);
      await StagedMotionFile.release(result.files);
      expect(released, [path]);
      expect(await run(true), isNull);
      expect(released, [path, path]);
    },
  );

  test(
    'an incomplete conversion releases both outputs and keeps original files',
    () async {
      final dir = await Directory.systemTemp.createTemp('motion-incomplete-');
      addTearDown(() => dir.delete(recursive: true));
      final paths = [
        (await File(p.join(dir.path, 'a.jpg')).writeAsString('still')).path,
        (await File(p.join(dir.path, 'a.mov')).create()).path,
      ];
      final album = await _photos(['original.jpg']);
      final released = <String>[];
      final original = XFile('original.jpg');
      final plan = await MotionSendPlan.prepare(
        [original],
        album,
        'apple',
        cancelled: () => false,
        stage: (path, {video, required target}) async => paths,
        release: (files) async => released.addAll(files),
      );
      expect(plan!.failed, 1);
      expect(plan.files.single, same(original));
      expect(released, paths);
    },
  );

  for (final outcome in ['retry', 'change', 'dispose']) {
    testWidgets(
      'partial Apple output preserves exact retry and cleanup on $outcome',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('motion-ack-test-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final paths = [
          for (final name in ['live.jpg', 'live.mov'])
            (File(p.join(dir.path, name))..writeAsStringSync('copy')).path,
        ];
        final album = await _photos(['original.jpg']);
        final released = <String>[];
        final plan = await tester.runAsync(
          () => MotionSendPlan.prepare(
            [XFile('original.jpg')],
            album,
            'apple',
            cancelled: () => false,
            stage: (path, {video, required target}) async => paths,
            release: (files) async => released.addAll(files),
          ),
        );
        final jobs = _Jobs();
        final tx = Transfer(core: jobs);
        await tx.send(_peer(), plan!.files);
        expect(jobs.requests.single['files'], paths);
        jobs.events.addAll([
          {'type': 'sent', 'index': 0},
          {'type': 'failed', 'message': 'disconnect'},
        ]);
        await tester.pump(const Duration(milliseconds: 100));
        final result = tx.latestResult!;
        expect(result.result, HistoryResult.partial);
        expect(result.total, 2);
        expect(result.files.single.name, 'live.jpg');
        expect(result.files.single.sentMotion, isFalse);
        expect(result.files.single.size, 4);
        expect(result.files.single.path, isNull);
        expect(HistoryEntry.sessionSource[result], isNull);
        final pending = tx.retryBatch!.outstanding;
        expect(pending.single, same(plan.files.last));
        expect(StagedMotionFile.sources(pending), {'original.jpg'});
        expect(released, isEmpty);
        if (outcome == 'retry') {
          await tx.send(_peer(), pending);
          expect(jobs.requests.last['files'], [paths.last]);
          expect(released, isEmpty);
          jobs.events.addAll([
            {'type': 'sent', 'index': 0},
            {'type': 'finished'},
          ]);
          await tester.pump(const Duration(milliseconds: 100));
          expect(tx.latestResult!.result, HistoryResult.completed);
          expect(tx.latestResult!.files.single.name, 'live.mov');
          expect(tx.latestResult!.files.single.sentMotion, isFalse);
          expect(HistoryEntry.sessionSource[tx.latestResult!], isNull);
          expect(released, paths);
        } else if (outcome == 'change') {
          tx.selectionChanged();
          expect(tx.retryBatch, isNull);
          expect(released, paths);
        }
        tx.dispose();
        expect(released, paths);
      },
    );
  }
}
