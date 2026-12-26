part of 'inbox.dart';

enum _FileKind {
  image(Icons.image_outlined),
  video(Icons.movie_outlined),
  apk(Icons.android_rounded),
  pdf(Icons.picture_as_pdf_rounded),
  audio(Icons.audiotrack_outlined),
  archive(Icons.folder_zip_outlined),
  document(Icons.article_outlined),
  table(Icons.table_chart_outlined),
  slides(Icons.slideshow_rounded),
  folder(Icons.folder_outlined),
  other(Icons.insert_drive_file_outlined);

  const _FileKind(this.icon);
  final IconData icon;
  bool get media => this == image || this == video;

  static _FileKind of(String name) => switch (p.extension(name).toLowerCase()) {
    '.jpg' ||
    '.jpeg' ||
    '.jfif' ||
    '.png' ||
    '.webp' ||
    '.gif' ||
    '.bmp' ||
    '.heic' ||
    '.heif' ||
    '.avif' ||
    '.tif' ||
    '.tiff' => image,
    '.mp4' ||
    '.m4v' ||
    '.mkv' ||
    '.mov' ||
    '.avi' ||
    '.webm' ||
    '.3gp' ||
    '.mpg' ||
    '.mpeg' ||
    '.wmv' ||
    '.flv' ||
    '.ts' => video,
    '.apk' || '.apks' || '.xapk' => apk,
    '.pdf' => pdf,
    '.mp3' ||
    '.wav' ||
    '.aac' ||
    '.m4a' ||
    '.ogg' ||
    '.opus' ||
    '.flac' => audio,
    '.zip' || '.rar' || '.7z' || '.gz' || '.tar' || '.xz' => archive,
    '.doc' || '.docx' || '.txt' || '.rtf' || '.md' || '.odt' => document,
    '.xls' || '.xlsx' || '.csv' || '.ods' => table,
    '.ppt' || '.pptx' || '.odp' => slides,
    _ => other,
  };
}

/// Each live selection owns its small preview, never an open decoder or a
/// persistent source path. Two picks with the same filename remain distinct.
class _SelectionPreview {
  static final _picks = Expando<_SelectionPreview>();
  static _SelectionPreview of(XFile file) =>
      _picks[file] ??= _SelectionPreview();

  Uint8List? bytes;
  Future<Uint8List?>? _loading;
  Future<Uint8List?> load(XFile file, int? size) {
    if (bytes != null) return Future.value(bytes);
    return _loading ??= _preview(file.path, file.name, size).then((data) {
      _loading = null;
      return bytes = data;
    });
  }
}

/// Start while Android still holds the selected descriptor. Do not block the
/// transfer or open hundreds of decoders for an off-screen batch.
Future<void> prepareSentPreviews(
  List<XFile> files,
  bool Function() active,
) async {
  var used = 0;
  for (final file in files) {
    if (!active() || used >= 2 * 1024 * 1024) break;
    if (!_FileKind.of(file.name).media) continue;
    final data = await _SelectionPreview.of(file).load(file, null);
    used += data?.length ?? 0;
  }
}

Uint8List? sentPreview(XFile file) => _SelectionPreview._picks[file]?.bytes;

// Limit concurrent file access across all lists, including rapid scrolling.
final _decoders = [Future<void>.value(), Future<void>.value()];
int _nextDecoder = 0;
const _nativeThumbnails = MethodChannel('io.easylinklabs.easylink/thumbnail');

// Reuse the bounded native still decoder, without the square history crop.
// Only call after the motion photo has passed its availability check.
Future<Uint8List?> motionPoster(
  String path, {
  required bool Function() cancelled,
}) {
  if (!Platform.isAndroid &&
      !Platform.isIOS &&
      !Platform.isWindows &&
      !Platform.isMacOS) {
    return Future.value(null);
  }
  return _preview(
    path,
    p.basename(path),
    null,
    poster: true,
    cancelled: cancelled,
  );
}

Future<Uint8List?> _preview(
  String path,
  String name,
  int? size, {
  bool Function()? cancelled,
  bool poster = false,
}) {
  final slot = _nextDecoder++ % _decoders.length;
  final result = _decoders[slot].then<Uint8List?>((_) async {
    try {
      if (cancelled?.call() == true ||
          !isLocalHistoryPath(path) ||
          p.basename(path) != name) {
        return null;
      }
      final kind = _FileKind.of(name);
      if (!kind.media) return null;
      final handle = receivedHandle(path) != null;
      if (handle) {
        if (!Platform.isAndroid && !Platform.isIOS) return null;
        await waitForSave(path);
      } else if (!Platform.isAndroid &&
          !await matchesReceivedFile(
            path,
            expectedName: name,
            expectedSize: size,
          )) {
        return null;
      }
      if (cancelled?.call() == true) return null;
      final video = kind == _FileKind.video;
      final args = {'path': path, 'size': ?size};
      final Uint8List? bytes;
      if (Platform.isAndroid) {
        // The Android bridge resolves active picks and opaque receipts and
        // validates their size/identity before it opens a decoder.
        bytes = await _files.invokeMethod<Uint8List>('fileThumbnail', {
          ...args,
          'name': name,
          'video': video,
        });
      } else if (poster ||
          video ||
          Platform.isIOS ||
          Platform.isMacOS ||
          (Platform.isWindows &&
              const {
                '.heic',
                '.heif',
                '.avif',
                '.tif',
                '.tiff',
              }.contains(p.extension(name).toLowerCase()))) {
        bytes = await _nativeThumbnails.invokeMethod<Uint8List>(
          video ? 'videoFrame' : 'imageThumbnail',
          args,
        );
      } else {
        // Desktop still images are mapped directly, including JPEG + movie
        // files. Never read the entire file into a Dart byte array.
        return await _square(await ui.ImmutableBuffer.fromFilePath(path));
      }
      if (bytes == null || bytes.isEmpty || cancelled?.call() == true) {
        return null;
      }
      if (poster) return bytes;
      return await _square(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Unsupported codecs, revoked grants and deleted files are normal.
      return null;
    }
  });
  _decoders[slot] = result.then<void>((_) {});
  return result;
}

// Produce a static, metadata-free PNG. Never save the original image, audio,
// motion payload, EXIF, or the path of an outgoing file in the journal.
Future<Uint8List?> _square(ui.ImmutableBuffer buffer) async {
  const edge = HistoryFile.previewEdge;
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final scale = min(1.0, min(edge / min(w, h), 256 / max(w, h)));
      return ui.TargetImageSize(
        width: max(1, (w * scale).round()),
        height: max(1, (h * scale).round()),
      );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final side = min(image.width, image.height).toDouble();
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        image,
        Rect.fromLTWH(
          (image.width - side) / 2,
          (image.height - side) / 2,
          side,
          side,
        ),
        const Rect.fromLTWH(0, 0, edge * 1.0, edge * 1.0),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      try {
        final output = await picture.toImage(edge, edge);
        try {
          final data = await output.toByteData(format: ui.ImageByteFormat.png);
          return data?.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          output.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// Only supply a path from a local selection, a validated receiving folder,
/// or an explicitly opened batch. A remote offer has only a name and size.
class FileThumbnail extends StatefulWidget {
  const FileThumbnail({
    super.key,
    required this.name,
    this.path,
    this.selection,
    this.size,
    this.thumbnail,
    this.folder = false,
    this.dimension = 46,
  });

  final String name;
  final String? path;
  final XFile? selection;
  final int? size;
  final Uint8List? thumbnail;
  final bool folder;
  final double dimension;

  @override
  State<FileThumbnail> createState() => _FileThumbnailState();
}

class _FileThumbnailState extends State<FileThumbnail> {
  _FileKind get kind =>
      widget.folder ? _FileKind.folder : _FileKind.of(widget.name);
  late Future<Uint8List?>? _image = _load();

  Future<Uint8List?>? _load() {
    if (!kind.media || widget.thumbnail != null) return null;
    final selected = widget.selection;
    if (selected != null) {
      return _SelectionPreview.of(selected).load(selected, widget.size);
    }
    final path = widget.path;
    if (path == null) return null;
    final name = widget.name;
    return _preview(
      path,
      name,
      widget.size,
      cancelled: () => !mounted || widget.path != path || widget.name != name,
    );
  }

  @override
  void didUpdateWidget(FileThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.name != widget.name ||
        oldWidget.selection != widget.selection ||
        oldWidget.size != widget.size ||
        oldWidget.thumbnail != widget.thumbnail ||
        oldWidget.folder != widget.folder) {
      _image = _load();
    }
  }

  Widget _icon() {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final tint = switch (kind) {
      _FileKind.apk => dark ? const Color(0xff8be3a1) : const Color(0xff14783d),
      _FileKind.pdf => dark ? const Color(0xffffa69c) : const Color(0xffc23232),
      _ => colors.primary,
    };
    return ColoredBox(
      color: Color.alphaBlend(
        tint.withValues(alpha: dark ? .16 : .1),
        colors.surface,
      ),
      child: kind == _FileKind.apk
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(kind.icon, size: widget.dimension * .5, color: tint),
                Text(
                  'APK',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: tint,
                    fontSize: widget.dimension * .23,
                    height: 1,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            )
          : Icon(kind.icon, size: widget.dimension * .56, color: tint),
    );
  }

  Widget _display(Uint8List? data) {
    if (data == null || !kind.media) return _icon();
    return Image.memory(
      data,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => _icon(),
      frameBuilder: (_, child, frame, _) {
        if (frame == null) return _icon();
        if (kind != _FileKind.video) return child;
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            const Positioned(
              bottom: 3,
              right: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(widget.dimension * .22),
      child: SizedBox.square(
        dimension: widget.dimension,
        child: _image == null
            ? _display(widget.thumbnail)
            : FutureBuilder<Uint8List?>(
                future: _image,
                builder: (_, snapshot) => _display(
                  snapshot.connectionState == ConnectionState.done
                      ? snapshot.data
                      : null,
                ),
              ),
      ),
    ),
  );
}
