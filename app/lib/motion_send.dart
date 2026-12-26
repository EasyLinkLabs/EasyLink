import 'dart:io';

import 'package:file_selector/file_selector.dart';

import 'motion_bridge.dart';
import 'motion_photos.dart';

/// Only canonical format IDs are accepted from peers and saved settings.
String? motionTarget(Object? value) =>
    value is String && MotionBridge.targets.contains(value) ? value : null;

enum MotionSendMode { original, smart, ask, target }

class MotionSendPreference {
  const MotionSendPreference(this.mode, {this.target});
  const MotionSendPreference.original() : this(MotionSendMode.original);

  final MotionSendMode mode;
  final String? target;

  String serialize() =>
      mode == MotionSendMode.target ? 'target=$target' : mode.name;

  static MotionSendPreference parse(String? value) {
    if (value == 'smart') {
      return const MotionSendPreference(MotionSendMode.smart);
    }
    if (value == 'ask') return const MotionSendPreference(MotionSendMode.ask);
    if (value != null && value.startsWith('target=')) {
      final target = motionTarget(value.substring(7));
      if (target != null) {
        return MotionSendPreference(MotionSendMode.target, target: target);
      }
    }
    return const MotionSendPreference.original();
  }
}

typedef MotionStage =
    Future<List<String>> Function(
      String path, {
      String? video,
      required String target,
    });
typedef MotionRelease = Future<void> Function(Iterable<String> paths);

/// A private copy which may outlive the review, including on a partial
/// transfer. Both halves of a converted Apple pair share one cache directory.
class StagedMotionFile extends XFile {
  StagedMotionFile._(
    super.path,
    this.bytes,
    this.source,
    this.photo,
    this._release,
  );

  final int bytes;
  final MotionPhoto source, photo;
  final MotionRelease _release;

  static Future<void> release(
    Iterable<XFile> files, {
    Iterable<XFile> keep = const [],
  }) async {
    final retained = keep
        .whereType<StagedMotionFile>()
        .map((f) => f.photo)
        .toSet();
    for (final file in files.whereType<StagedMotionFile>()) {
      if (!retained.add(file.photo)) continue;
      await file._release([file.photo.path, ?file.photo.video]);
    }
  }

  /// Keep the original selection alive for each outstanding output. In
  /// particular an Apple pair can produce one file, or one input can produce
  /// two separately acknowledged files.
  static Set<String> sources(Iterable<XFile> files) => {
    for (final file in files)
      if (file is StagedMotionFile) ...[
        file.source.path,
        ?file.source.video,
      ] else
        file.path,
  };
}

class MotionSendPlan {
  const MotionSendPlan(
    this.files, {
    this.target,
    this.converted = 0,
    this.failed = 0,
    this.hasHeic = false,
    this.nonstandardAudio = false,
  });
  final List<XFile> files;
  final String? target;
  final int converted, failed;
  final bool hasHeic, nonstandardAudio;

  /// Replace only complete, identified groups in a new list. Never append
  /// unselected companions, mutate the source queue, or convert on retry.
  static Future<MotionSendPlan?> prepare(
    List<XFile> originals,
    MotionPhotos photos,
    String target, {
    required bool Function() cancelled,
    MotionStage stage = MotionBridge.stage,
    MotionRelease release = MotionBridge.releaseStaged,
  }) async {
    if (motionTarget(target) == null) return MotionSendPlan(originals);
    final selected = {for (final f in originals) f.path: photos[f.path]};
    final pending = <MotionPhoto, List<StagedMotionFile>>{};
    var failed = 0;
    var hasHeic = false, nonstandardAudio = false;
    var outputCount = originals.length;
    final apple = target == 'apple';
    for (final photo in selected.values.whereType<MotionPhoto>().toSet()) {
      if (cancelled()) break;
      if (!selected.containsKey(photo.path) ||
          photo.video != null && !selected.containsKey(photo.video)) {
        continue;
      }
      hasHeic |= photo.isHeic;
      nonstandardAudio |= photo.nonstandardAudio;
      // A recovered clip can be locally playable while its vendor offset
      // is missing or invalid. Only the verified media layout can skip export.
      if (photo.directTargets.contains(target) &&
          (!apple || photo.supportsApple)) {
        continue;
      }
      final delta = (apple ? 2 : 1) - (photo.video == null ? 1 : 2);
      if ((apple && !photo.supportsApple) || outputCount + delta > 512) {
        failed++;
        continue;
      }
      List<String> paths = const [];
      try {
        if (!await photo.available()) throw const FileSystemException();
        if (cancelled()) break;
        paths = await stage(photo.path, video: photo.video, target: target);
        if (paths.length != (apple ? 2 : 1) ||
            paths.toSet().length != paths.length ||
            paths.any(selected.containsKey)) {
          throw const FileSystemException();
        }
        final copy = MotionPhoto(
          paths.first,
          video: apple ? paths.last : null,
          format: target,
          hdr: photo.hdr,
          staged: true,
          still: photo.still,
          nonstandardAudio: photo.nonstandardAudio,
        );
        final copies = <StagedMotionFile>[];
        for (final path in paths) {
          final size = await File(path).length();
          if (size <= 0) throw const FileSystemException();
          copies.add(StagedMotionFile._(path, size, photo, copy, release));
        }
        pending[photo] = copies;
        outputCount += delta;
      } catch (_) {
        if (paths.isNotEmpty) {
          await release(paths.where((path) => !selected.containsKey(path)));
        }
        failed++;
      }
    }
    if (cancelled()) {
      await StagedMotionFile.release(pending.values.expand((files) => files));
      return null;
    }
    // Preserve the order of unchanged files, even for non-adjacent pairs.
    final inserted = <MotionPhoto>{};
    final files = <XFile>[];
    for (final original in originals) {
      final photo = selected[original.path];
      final copies = pending[photo];
      if (copies == null || photo == null) {
        files.add(original);
      } else if (inserted.add(photo)) {
        files.addAll(copies);
      }
    }
    return MotionSendPlan(
      files,
      target: target,
      converted: pending.length,
      failed: failed,
      hasHeic: hasHeic,
      nonstandardAudio: nonstandardAudio,
    );
  }
}
