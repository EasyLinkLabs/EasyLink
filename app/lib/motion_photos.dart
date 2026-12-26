import 'dart:io';

import 'package:path/path.dart' as p;

import 'history.dart';
import 'inbox.dart';
import 'motion_bridge.dart';

const _images = {'.jpg', '.jpeg', '.heic', '.heif', '.avif'};
const _clips = {'.mov', '.mp4'};
String _ext(String path) => p.extension(path).toLowerCase();
bool motionCandidate(String path) =>
    _images.contains(_ext(path)) || _clips.contains(_ext(path));

typedef MotionCheck = Future<bool> Function(String path);

/// A logical photo can represent one file or a pair. Acknowledgements and
/// retries always operate on the individual files approved for transfer.
class MotionPhoto {
  const MotionPhoto(
    this.path, {
    this.video,
    this.hdr = false,
    this.check,
    this.format,
    this.staged = false,
    this.directTargets = const {},
    this.still,
    this.nonstandardAudio = false,
  });

  final String path;
  final String? video;
  final String? format;
  final bool hdr, staged;
  final Set<String> directTargets;
  final String? still;
  final bool nonstandardAudio;
  bool get isHeic => still != null
      ? still == 'heic'
      : const {'.heic', '.heif'}.contains(_ext(path));
  final MotionCheck? check;
  bool get supportsApple =>
      still != null ? still != 'avif' : _ext(path) != '.avif';

  Future<bool> available() async {
    final validate = check;
    if (validate == null) return true;
    return await validate(path) && (video == null || await validate(video!));
  }
}

class MotionPhotos {
  MotionPhotos({this.check, this.inspect = MotionBridge.inspect});

  final MotionCheck? check;
  final Future<MotionInfo?> Function(String) inspect;
  final _seen = <String>{};
  final _gallery = <String, String>{};
  final _metadata = <String, MotionInfo>{};
  final _linked = <String, MotionPhoto>{};
  int _inspections = 0;

  bool get inspecting => _inspections != 0;
  MotionPhoto? operator [](String path) => _linked[path];
  Iterable<MotionPhoto> get photos => _linked.values.toSet();

  Future<void> add(
    Iterable<String> paths, {
    bool Function()? cancelled,
    MotionCheck? beforeInspect,
  }) async {
    _inspections++;
    try {
      for (final path in paths.where(motionCandidate)) {
        if (cancelled?.call() == true) return;
        if (_seen.contains(path)) continue;
        if (beforeInspect != null && !await beforeInspect(path)) continue;
        final result = await inspect(path);
        if (cancelled?.call() == true) return;
        _seen.add(path);
        if (result == null) continue;
        _metadata[path] = result;
        // Embedded photos are unambiguous even while a large batch is
        // still being inspected. Wait for the whole set before linking pairs.
        if (result.embedded && _images.contains(_ext(path))) {
          _linked[path] = _embedded(path, result);
        }
      }
      _link();
    } finally {
      _inspections--;
    }
  }

  /// Only for the native Live Photo picker, which exports both resources
  /// from each selected PHAsset. Never infer this trust from a path prefix.
  void fromPhotoKit(List<String> paths) {
    for (var i = 0; i + 1 < paths.length; i += 2) {
      _gallery[paths[i]] = paths[i + 1];
    }
  }

  void remove(Iterable<String> paths) {
    final removed = paths.toSet();
    _gallery.removeWhere(
      (still, clip) => removed.contains(still) || removed.contains(clip),
    );
    _seen.removeAll(removed);
    paths.forEach(_metadata.remove);
    _link();
  }

  MotionPhoto _embedded(String path, MotionInfo info) => MotionPhoto(
    path,
    hdr: info.hdr,
    check: check,
    format: info.format,
    directTargets: info.directTargets,
    still: info.still,
    nonstandardAudio: info.nonstandardAudio,
  );

  void _link() {
    _linked.clear();
    final groups = <String, List<String>>{};
    for (final MapEntry(key: path, value: info) in _metadata.entries) {
      if (info.embedded && _images.contains(_ext(path))) {
        _linked[path] = _embedded(path, info);
      } else if (info.identifier?.isNotEmpty == true) {
        (groups[info.identifier!] ??= []).add(path);
      }
    }
    for (final pair in _gallery.entries) {
      if (!_seen.contains(pair.key) || !_seen.contains(pair.value)) continue;
      final photo = _pair([pair.key, pair.value]);
      if (photo == null) continue;
      _linked[photo.path] = _linked[photo.video!] = photo;
    }
    for (final files in groups.values) {
      // Two copies of the same capture can share an identifier. Do not guess
      // which edit belongs to which version of the clip.
      if (files.length != 2 || files.any(_linked.containsKey)) continue;
      final photo = _pair(files);
      if (photo == null) continue;
      _linked[photo.path] = _linked[photo.video!] = photo;
    }
  }

  MotionPhoto? _pair(List<String> files) {
    if (files.length != 2) return null;
    final image = files.where((f) => _images.contains(_ext(f))).firstOrNull;
    final video = files.where((f) => _clips.contains(_ext(f))).firstOrNull;
    if (image == null || video == null) return null;
    final a = _metadata[image], b = _metadata[video];
    if (a?.embedded == true || b?.embedded == true) return null;
    if (a?.identifier != null &&
        b?.identifier != null &&
        a!.identifier != b!.identifier) {
      return null;
    }
    return MotionPhoto(
      image,
      video: video,
      format: 'apple',
      still: a?.still,
      nonstandardAudio: b?.nonstandardAudio ?? false,
      directTargets:
          a?.identifier?.isNotEmpty == true &&
              a?.identifier == b?.identifier &&
              b?.timestampUs != null &&
              b?.movieMime == 'video/quicktime' &&
              _ext(video) == '.mov'
          ? const {'apple'}
          : const {},
      check: check,
      hdr: a?.hdr == true || b?.hdr == true,
    );
  }

  /// The caller offers an explicit conversion, never a Live badge or an
  /// automatic change to the queue, when original identifiers are absent.
  MotionPhoto? manualPair(Iterable<String> paths) {
    if (paths.length != 2 ||
        paths.any(_linked.containsKey) ||
        !paths.every(_seen.contains)) {
      return null;
    }
    return _pair(paths.toList());
  }

  /// Windows selection only. Probe a few same-stem neighbours, never scan the
  /// directory. Both halves must carry the same content identifier.
  Future<Map<String, int>> companions(
    Iterable<String> added,
    Iterable<String> selected, {
    required int capacity,
    bool Function()? cancelled,
  }) async {
    final known = selected.map((path) => path.toLowerCase()).toSet();
    final found = <String, int>{};
    final pending = <String, MotionInfo>{};
    for (final path in added) {
      if (cancelled?.call() == true) return {};
      if (found.length >= capacity) break;
      final id = _metadata[path]?.identifier;
      if (id == null ||
          id.isEmpty ||
          _linked.containsKey(path) ||
          !isLocalHistoryPath(path)) {
        continue;
      }
      final extensions = _images.contains(_ext(path)) ? _clips : _images;
      for (final suffix in extensions) {
        final candidate = p.setExtension(path, suffix);
        if (!known.add(candidate.toLowerCase())) continue;
        try {
          if (!await matchesReceivedFile(candidate)) continue;
          final info = await inspect(candidate);
          if (info == null || info.embedded || info.identifier != id) continue;
          final file = File(candidate);
          final original = await file.resolveSymbolicLinks();
          if (!p.equals(original, candidate)) continue;
          found[original] = await file.length();
          pending[original] = info;
          break;
        } on FileSystemException {
          // Reading a companion is optional. Keep the user's selected original.
        }
      }
    }
    if (cancelled?.call() == true) return {};
    if (found.isNotEmpty) {
      _metadata.addAll(pending);
      _seen.addAll(pending.keys);
      _link();
    }
    return found;
  }

  /// Restrict background inspection to the current receiving folder, inbox
  /// and platform-managed handles. The completion page and an opened file
  /// list can also supply the actual destinations of that batch.
  static Future<MotionPhotos> received(
    List<HistoryFile> files, {
    String? directory,
    bool explicit = false,
    bool Function()? cancelled,
    Future<MotionInfo?> Function(String) inspect = MotionBridge.inspect,
  }) async {
    final candidates = {
      for (final file in files)
        if (file.path != null && motionCandidate(file.name)) file.path!: file,
    };
    Future<bool> valid(String path) async {
      final file = candidates[path];
      if (file == null ||
          !isLocalHistoryPath(path) ||
          p.basename(path) != file.name) {
        return false;
      }
      if (receivedHandle(path) != null) {
        if (!Platform.isAndroid && !Platform.isIOS) return false;
        await waitForSave(path);
        return true; // The platform revalidates the opaque handle on every use.
      }
      final mobile = Platform.isAndroid || Platform.isIOS;
      if (!mobile &&
          !explicit &&
          (directory == null || !p.equals(p.dirname(path), directory))) {
        return false;
      }
      try {
        return await matchesReceivedFile(
          path,
          expectedName: file.name,
          expectedSize: file.size,
          inbox: mobile ? await inboxFolder() : null,
        );
      } on Exception {
        return false;
      }
    }

    final result = MotionPhotos(check: valid, inspect: inspect);
    await result.add(
      candidates.keys,
      cancelled: cancelled,
      beforeInspect: valid,
    );
    return result;
  }
}
