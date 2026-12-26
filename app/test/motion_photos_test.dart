import 'dart:async';
import 'dart:io';

import 'package:easylink/history.dart';
import 'package:easylink/motion_bridge.dart';
import 'package:easylink/motion_photos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _live = MotionInfo(embedded: true, format: 'google', hdr: true);
MotionInfo _component(String id) =>
    MotionInfo(embedded: false, format: 'apple', identifier: id);

void main() {
  test(
    'trusted pair carries image and audio hints without skipping missing markers',
    () async {
      for (final complete in [true, false]) {
        final album = MotionPhotos(
          inspect: (path) async => MotionInfo(
            embedded: false,
            format: 'apple',
            identifier: 'paired',
            still: path.endsWith('.jpg') ? 'heic' : null,
            movieMime: path.endsWith('.mov') ? 'video/quicktime' : null,
            nonstandardAudio: path.endsWith('.mov'),
            timestampUs: complete ? 0 : null,
          ),
        );
        await album.add(['cover.jpg', 'sound.mov']);
        final photo = album.photos.single;
        expect(photo.isHeic, isTrue);
        expect(photo.nonstandardAudio, isTrue);
        expect(photo.directTargets.contains('apple'), complete);
      }
    },
  );

  test('only embedded images get a badge without a companion', () async {
    final calls = <String>[];
    final album = MotionPhotos(
      inspect: (path) async {
        calls.add(path);
        return switch (path) {
          'still.jpg' => null,
          'one.HEIC' => _component('A'),
          _ => _live,
        };
      },
    );
    await album.add([
      'still.jpg',
      'one.HEIC',
      'sample.MOV',
      'fake.exe',
      'live.JPEG',
      'hdr.avif',
    ]);
    expect(calls, isNot(contains('fake.exe')));
    expect(album.photos.map((f) => f.path), ['live.JPEG', 'hdr.avif']);
    expect(album['live.JPEG']!.hdr, isTrue);
    expect(album['hdr.avif']!.supportsApple, isFalse);
    await album.add(['live.JPEG']);
    expect(calls.where((f) => f == 'live.JPEG'), hasLength(1));
  });

  test(
    'pair by content ID regardless of rename, order or folder, then detach',
    () async {
      final album = MotionPhotos(inspect: (path) async => _component('A'));
      await album.add(['/picked/video.MOV']);
      expect(album.photos, isEmpty);
      await album.add(['/private/sunset (1).HEIF']);
      final photo = album.photos.single;
      expect(photo.path, '/private/sunset (1).HEIF');
      expect(photo.video, '/picked/video.MOV');
      expect(album[photo.video!], same(album[photo.path]));
      await album.add(['/picked/other.mp4']);
      expect(album.photos, isEmpty, reason: 'ambiguous pair');
      album.remove(['/picked/other.mp4']);
      expect(album.photos.single.video, '/picked/video.MOV');
      album.remove(['/private/sunset (1).HEIF']);
      expect(album['/picked/video.MOV'], isNull);
    },
  );

  test(
    'same names cannot override conflicting IDs or turn ordinary files into a pair',
    () async {
      const paths = ['a.jpg', 'a.mov'];
      final mismatch = MotionPhotos(inspect: (path) async => _component(path));
      await mismatch.add(paths);
      expect(mismatch.photos, isEmpty);
      expect(mismatch.manualPair(paths), isNull);
      final plain = MotionPhotos(inspect: (_) async => null);
      expect(plain.manualPair(paths), isNull);
      await plain.add(paths);
      expect(plain.photos, isEmpty);
      expect(plain.manualPair(paths)!.video, 'a.mov');
      expect(plain.photos, isEmpty);
      expect(plain.manualPair([...paths, 'b.mov']), isNull);
    },
  );

  test(
    'PhotoKit associates its own selected resources without guessing filenames',
    () async {
      final album = MotionPhotos(
        inspect: (path) async => path.endsWith('.mov') || path == 'bad.jpg'
            ? _component(path)
            : null,
      );
      const files = ['x.heic', 'y.mov', 'a.jpg', 'b.mov', 'bad.jpg', 'bad.mov'];
      album.fromPhotoKit(files);
      await album.add(files);
      expect(album['a.jpg']!.video, 'b.mov');
      expect(album['x.heic']!.video, 'y.mov');
      expect(album['bad.jpg'], isNull);
      album.remove(['a.jpg']);
      await album.add(['a.jpg']);
      expect(album['b.mov'], isNull);
    },
  );

  test(
    'cancelling an in-flight inspection cannot restore a removed badge',
    () async {
      var cancelled = false;
      final pending = Completer<MotionInfo?>();
      final album = MotionPhotos(inspect: (_) => pending.future);
      final scan = album.add(['a.jpg'], cancelled: () => cancelled);
      cancelled = true;
      album.remove(['a.jpg']);
      pending.complete(_live);
      await scan;
      expect(album.photos, isEmpty);
    },
  );

  test(
    'companion selection adds only a regular matching sibling within capacity',
    () async {
      final dir = await Directory.systemTemp.createTemp('easy-motion-');
      addTearDown(() => dir.delete(recursive: true));
      final still = await File(
        p.join(dir.path, 'a.heic'),
      ).writeAsString('original');
      final clip = await File(
        p.join(dir.path, 'a.mov'),
      ).writeAsString('paired');
      final album = MotionPhotos(inspect: (path) async => _component('A'));
      final selected = [still.path];
      await album.add(selected);
      expect(await album.companions(selected, selected, capacity: 0), isEmpty);
      expect(
        await album.companions(
          selected,
          selected,
          capacity: 1,
          cancelled: () => true,
        ),
        isEmpty,
      );
      expect(
        await album.companions(selected, [...selected, clip.path], capacity: 1),
        isEmpty,
      );
      expect(await album.companions(selected, selected, capacity: 1), {
        clip.path: 6,
      });
      expect(album.photos.single.video, clip.path);
      expect(await still.readAsString(), 'original');
      expect(await clip.readAsString(), 'paired');
      final wrong = MotionPhotos(inspect: (path) async => _component(path));
      await wrong.add(selected);
      expect(await wrong.companions(selected, selected, capacity: 1), isEmpty);
      if (!Platform.isWindows) {
        await clip.delete();
        await Link(clip.path).create(still.path);
        album.remove([clip.path]);
        expect(
          await album.companions(selected, selected, capacity: 1),
          isEmpty,
        );
      }
    },
  );

  test(
    'history restricts background probes and rechecks destination and length on use',
    () async {
      final dir = await Directory.systemTemp.createTemp('easy-motion-history-');
      addTearDown(() => dir.delete(recursive: true));
      final image = await File(
        p.join(dir.path, 'sample.jpg'),
      ).writeAsString('original');
      final files = [
        HistoryFile(name: 'sample.jpg', path: image.path, size: 8),
        HistoryFile(name: 'other.jpg', path: p.join(dir.path, 'mismatch.jpg')),
        const HistoryFile(
          name: 'untouched.jpg',
          path: '//server/untouched.jpg',
        ),
      ];
      final checked = <String>[];
      Future<MotionInfo?> inspect(String path) async {
        checked.add(path);
        return _live;
      }

      final outside = await MotionPhotos.received(
        files,
        directory: dir.parent.path,
        inspect: inspect,
      );
      expect(outside.photos, isEmpty);
      expect(checked, isEmpty);
      final album = await MotionPhotos.received(
        files,
        directory: dir.path,
        inspect: inspect,
      );
      expect(checked, [image.path]);
      expect(await album.photos.single.available(), isTrue);
      await image.writeAsString('changed');
      expect(await album.photos.single.available(), isFalse);
      final stale = await MotionPhotos.received(
        files,
        explicit: true,
        inspect: inspect,
      );
      expect(stale.photos, isEmpty);
      expect(checked, [image.path]);
    },
  );
}
