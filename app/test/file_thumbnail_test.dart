import 'dart:convert';
import 'dart:io';

import 'package:easylink/history.dart';
import 'package:easylink/history_view.dart';
import 'package:easylink/inbox.dart';
import 'package:easylink/transfer_views.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'history_finders.dart';

HistoryEntry entry(List<HistoryFile> files, {bool incoming = false}) =>
    HistoryEntry(
      incoming: incoming,
      peer: 'Phone',
      time: DateTime(2026, 10, 10),
      total: files.length,
      result: HistoryResult.completed,
      files: files,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File image;
  const channel = MethodChannel('io.easylinklabs.easylink/thumbnail');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    root = Directory.systemTemp.createTempSync('easylink-thumbs-');
    image = File(
      'assets/brand/easylink.png',
    ).copySync(p.join(root.path, 'sample.PNG'));
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    root.deleteSync(recursive: true);
  });

  test(
    'sent photo is reduced, survives restart and is removed with history',
    () async {
      final selected = XFile(image.path);
      await prepareSentPreviews([selected], () => true);
      final data = sentPreview(selected)!;
      final header = ByteData.sublistView(data);
      expect(header.getUint32(16), HistoryFile.previewEdge);
      expect(header.getUint32(20), HistoryFile.previewEdge);
      expect(data, isNot(equals(image.readAsBytesSync())));
      final log = TransferHistory(directory: () async => root);
      addTearDown(log.dispose);
      expect(
        await log.add(
          entry([
            HistoryFile(
              name: selected.name,
              path: selected.path,
              thumbnail: data,
            ),
          ]),
        ),
        isTrue,
      );
      final journal = root.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.json'),
      );
      expect(await journal.readAsString(), isNot(contains(root.path)));
      final restored = TransferHistory(directory: () async => root);
      addTearDown(restored.dispose);
      await restored.ready;
      final file = restored.sent.single.files.single;
      expect(file.path, isNull);
      expect(file.thumbnail, data);
      expect(await restored.clear(), isTrue);
      expect(await journal.exists(), isFalse);
      expect(await image.exists(), isTrue);
    },
  );

  test(
    'bad preview metadata does not discard a record or expose its path',
    () async {
      final log = TransferHistory(directory: () async => root);
      addTearDown(log.dispose);
      await log.add(entry([const HistoryFile(name: 'file.mov')]));
      final journal = root.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.json'),
      );
      final content = jsonDecode(await journal.readAsString());
      final record = content['entries'][0]['files'][0];
      record['preview'] = '/bad!';
      record['path'] = image.path;
      await journal.writeAsString(jsonEncode(content));
      final restored = TransferHistory(directory: () async => root);
      addTearDown(restored.dispose);
      await restored.ready;
      final file = restored.sent.single.files.single;
      expect(file.path, isNull);
      expect(file.thumbnail, isNull);
      expect(restored.warning, isNull);
    },
  );

  test(
    'video decoding is shared per selection, rejects missing sources and fails closed',
    () async {
      final movie = XFile(image.copySync(p.join(root.path, 'clip.MP4')).path);
      final unsupported = XFile(
        image.copySync(p.join(root.path, 'other.mkv')).path,
      );
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'videoFrame');
        calls.add(call.arguments['path'] as String);
        if (calls.last == unsupported.path) {
          throw PlatformException(code: 'codec');
        }
        return image.readAsBytesSync();
      });
      await Future.wait([
        prepareSentPreviews([movie], () => true),
        prepareSentPreviews([
          movie,
          unsupported,
          XFile('/missing/clip.mov'),
        ], () => true),
      ]);
      expect(calls, [movie.path, unsupported.path]);
      expect(sentPreview(movie), isNotNull);
      expect(sentPreview(unsupported), isNull);
      expect(sentPreview(XFile(movie.path)), isNull);
    },
  );

  testWidgets(
    'history, detail, sent batch and inbox share APK and PDF artwork',
    (tester) async {
      const apk = HistoryFile(name: 'package.APK');
      const pdf = HistoryFile(name: 'guide.PdF');
      final log = TransferHistory.memory([
        entry([apk]),
        entry([pdf]),
      ]);
      addTearDown(log.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: HistoryView(history: log, unified: true),
        ),
      );
      expect(find.byIcon(Icons.android_rounded), findsOneWidget);
      expect(find.byIcon(Icons.picture_as_pdf_rounded), findsOneWidget);
      await tester.tap(find.text(apk.name));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.android_rounded), findsNWidgets(2));
      await tester.pumpWidget(MaterialApp(home: BatchView(entry([apk, pdf]))));
      await tester.pumpAndSettle();
      // The dialog must still be usable after its lazy source row is removed.
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(FileThumbnail), findsNWidgets(2));
      expect(fileActionTooltips(), findsNWidgets(2));
      expect(find.byIcon(Icons.android_rounded), findsOneWidget);
      expect(find.byIcon(Icons.picture_as_pdf_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'batch cover reads only the first item and respects the receiving folder',
    (tester) async {
      final batch = entry([
        HistoryFile(name: 'sample.PNG', path: image.path),
        const HistoryFile(name: 'second.MP4'),
      ], incoming: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: entryThumbnail(batch, directory: p.join(root.path, 'other')),
          ),
        ),
      );
      final thumb = tester.widget<FileThumbnail>(find.byType(FileThumbnail));
      expect(thumb.path, isNull);
      expect(thumb.name, 'sample.PNG');
      expect(
        (entryThumbnail(
                  entry([batch.files.first], incoming: true),
                  directory: root.path,
                )
                as FileThumbnail)
            .path,
        image.path,
      );
    },
  );

  testWidgets(
    'incoming offer never uses a local path and shows only file types',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TransferReview(
            name: 'Laptop',
            kind: 'desktop',
            destination: 'Downloads',
            files: const [(name: 'a.mp4', size: 12), (name: 'b.jpg', size: 10)],
            selections: [XFile(image.path), XFile(image.path)],
            pin: null,
            approve: () {},
            decline: () {},
          ),
        ),
      );
      final icons = tester.widgetList<FileThumbnail>(
        find.byType(FileThumbnail),
      );
      expect(icons, hasLength(2));
      for (final widget in icons) {
        expect(widget.selection, isNull);
        expect(widget.path, isNull);
      }
      expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    },
  );

  testWidgets(
    'switching file kinds never reuses a previous frame or video badge',
    (tester) async {
      final data = image.readAsBytesSync();
      Future<void> show(String name, Uint8List? bytes) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FileThumbnail(name: name, thumbnail: bytes),
            ),
          ),
        );
        await tester.runAsync(() async {
          await precacheImage(
            MemoryImage(data),
            tester.element(find.byType(FileThumbnail)),
          );
        });
        await tester.pumpAndSettle();
      }

      await show('video.mp4', data);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      await show('photo.jpg', data);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      await show('missing.jpg', null);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    },
  );
}
