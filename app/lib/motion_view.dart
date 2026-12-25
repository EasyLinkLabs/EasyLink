import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import 'package:video_player_win/video_player_win.dart';

import 'history.dart';
import 'motion_bridge.dart';
import 'motion_photos.dart';
import 'strings.dart';

part 'motion_batch.dart';

/// Larger transfers are inspected when their file list is opened. Don't start
/// hundreds of probes per row just because history scrolled into view.
class ReceivedMotion extends StatefulWidget {
  const ReceivedMotion(
    this.entry, {
    super.key,
    this.directory,
    this.explicit = false,
    this.builder,
  });
  final HistoryEntry entry;
  final String? directory;
  final bool explicit;
  final Widget Function(MotionPhotos? photos)? builder;

  @override
  State<ReceivedMotion> createState() => _ReceivedMotionState();
}

class _ReceivedMotionState extends State<ReceivedMotion> {
  late Future<MotionPhotos>? _photos = _load();

  Future<MotionPhotos>? _load() {
    final entry = widget.entry;
    if (!entry.incoming ||
        entry.completed == 0 ||
        widget.builder == null && entry.completed > 2 ||
        !entry.files.any((f) => f.path != null && motionCandidate(f.name))) {
      return null;
    }
    return MotionPhotos.received(
      entry.files,
      directory: widget.directory,
      explicit: widget.explicit,
      cancelled: () => !mounted || widget.entry != entry,
    );
  }

  @override
  void didUpdateWidget(ReceivedMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entry != oldWidget.entry ||
        widget.directory != oldWidget.directory ||
        widget.explicit != oldWidget.explicit) {
      _photos = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<MotionPhotos>(
    future: _photos,
    builder: (_, result) {
      final data = result.connectionState == ConnectionState.done
          ? result.data
          : null;
      if (widget.builder case final builder?) return builder(data);
      final photo = data?.photos.singleOrNull;
      if (photo == null) return const SizedBox.shrink();
      return MotionBadge(photo);
    },
  );
}

class MotionBadge extends StatelessWidget {
  const MotionBadge(
    this.photo, {
    super.key,
    this.enabled = true,
    this.removePair,
  });
  final VoidCallback? removePair;
  final MotionPhoto photo;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Tooltip(
      message: tr('预览和导出实况照片'),
      child: TextButton.icon(
        onPressed: enabled
            ? () => _showMotion(context, photo, removePair: removePair)
            : null,
        icon: const Icon(Icons.motion_photos_on_rounded, size: 17),
        label: Text([tr('实况'), if (photo.hdr) 'HDR'].join(' · ')),
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 28),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          backgroundColor: c.primaryContainer,
          foregroundColor: c.onPrimaryContainer,
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
      ),
    );
  }
}

class PairMotionButton extends StatelessWidget {
  const PairMotionButton(this.photo, {super.key, this.enabled = true});
  final MotionPhoto photo;
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: enabled ? () => _showMotion(context, photo, manual: true) : null,
    icon: const Icon(Icons.link_rounded),
    label: Text(tr('配对照片和视频')),
  );
}

Future<void> _showMotion(
  BuildContext context,
  MotionPhoto photo, {
  bool manual = false,
  VoidCallback? removePair,
}) => showDialog<void>(
  context: context,
  builder: (_) => _MotionDialog(photo, manual: manual, removePair: removePair),
);

String motionError(Object error) => switch (error) {
  PlatformException(code: 'space') => tr('设备剩余空间不足，请清理空间后再试。'),
  PlatformException(code: 'permission' || 'denied') => tr('请允许易连访问「照片」后重试。'),
  PlatformException(code: 'busy') => tr('请先完成当前的文件操作。'),
  PlatformException(code: 'destination') => tr('请在接收页选择可写入的保存文件夹后重试。'),
  PlatformException(code: 'unavailable') => tr(
    '相册选择需要 iOS 14 或 macOS 13 及以上版本。也可以用「文件」选择照片和视频。',
  ),
  PlatformException(code: 'unsupported') => tr('此设备暂不支持该实况照片格式。'),
  PlatformException(code: 'unavailable_gallery') => tr(
    '直接保存到相册需要 Android 10 或更高版本。请在接收页选择 Pictures 文件夹，再导出副本。',
  ),
  FileSystemException(message: '') => tr('原文件不可用'),
  _ => tr('无法处理实况照片。请确认文件完整，并检查访问权限和剩余空间。'),
};

const motionFormats = {
  'apple': 'Apple Live Photo',
  'google': 'Google Pixel',
  'samsung': '三星',
  'xiaomi': '小米',
  'vivo': 'vivo',
  'huawei': '华为',
  'honor': '荣耀',
  'oppo': 'OPPO',
  'oneplus': '一加',
};

bool get _desktop =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS;

Future<String?> _destination() async =>
    _desktop ? getDirectoryPath(confirmButtonText: tr('保存到这里')) : '';

String _destinationLabel(String directory, {required bool gallery}) => gallery
    ? tr('系统相册')
    : _desktop
    ? directory
    : defaultTargetPlatform == TargetPlatform.iOS
    ? tr('文件 → 浏览 → 我的 iPhone → EasyLink')
    : tr('接收文件夹');

Future<List<String>> _export(
  MotionPhoto photo, {
  required String target,
  required String directory,
  required bool gallery,
}) async {
  if (gallery) {
    return [
      await MotionBridge.saveToGallery(
        photo.path,
        video: photo.video,
        target: target,
      ),
    ];
  }
  return MotionBridge.export(
    photo.path,
    video: photo.video,
    target: target,
    directory: directory,
  );
}

// Android resolves the gallery's preferred profile before offering one-tap save.
String? _initialTarget(Iterable<MotionPhoto> photos) {
  if (defaultTargetPlatform == TargetPlatform.android) return null;
  return photos.every((photo) => photo.video == null && photo.supportsApple)
      ? 'apple'
      : 'google';
}

/// Keep the format, compatibility notes and available destinations consistent
/// between a single preview and a batch.
class _ExportOptions extends StatefulWidget {
  const _ExportOptions({
    required this.initialTarget,
    required this.supportsApple,
    required this.busy,
    required this.submit,
    this.onChanged,
    this.selected = true,
    this.hasAvif = false,
  });

  final String? initialTarget;
  final bool supportsApple, busy, selected, hasAvif;
  final void Function(String target, {required bool gallery}) submit;
  final VoidCallback? onChanged;

  @override
  State<_ExportOptions> createState() => _ExportOptionsState();
}

class _ExportOptionsState extends State<_ExportOptions> {
  late String? _target = widget.initialTarget;

  @override
  void initState() {
    super.initState();
    if (_target == null) unawaited(_detectTarget());
  }

  Future<void> _detectTarget() async {
    final target = await MotionBridge.localTarget();
    if (mounted) setState(() => _target = target ?? 'google');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final note = theme.textTheme.bodySmall;
    final format = _target;
    if (format == null) return const LinearProgressIndicator();
    final apple = format == 'apple';
    final gallery = defaultTargetPlatform == TargetPlatform.android && !apple;
    final blocked = apple && widget.hasAvif;
    final enabled = !widget.busy && widget.selected && !blocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: format,
          decoration: InputDecoration(
            labelText: tr('导出格式'),
            border: const OutlineInputBorder(),
          ),
          isExpanded: true,
          items: [
            for (final target in MotionBridge.targets)
              if (target != 'apple' || widget.supportsApple)
                DropdownMenuItem(
                  value: target,
                  child: Text(tr(motionFormats[target] ?? target)),
                ),
          ],
          onChanged: widget.busy
              ? null
              : (value) {
                  setState(() => _target = value!);
                  widget.onChanged?.call();
                },
        ),
        const SizedBox(height: 10),
        if (const {'oppo', 'oneplus', 'huawei', 'honor'}.contains(format))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              tr('实验性格式。请在目标设备上确认能否播放。'),
              style: note?.copyWith(color: c.primary),
            ),
          ),
        if (!widget.supportsApple)
          Text(tr('Apple 实况照片需要 JPEG 或 HEIC 原片。AVIF 仅支持导出为动态照片。'), style: note),
        if (blocked)
          Text(
            tr('请取消选择 AVIF 照片，或改用安卓格式。'),
            style: note?.copyWith(color: c.error),
          )
        else
          Text(
            apple ? tr('导出照片和 MOV 两个配对文件。原件保持不变。') : tr('导出为单个动态照片文件。原件保持不变。'),
            style: note?.copyWith(color: c.onSurfaceVariant),
          ),
        const SizedBox(height: 10),
        if (gallery) ...[
          FilledButton.icon(
            onPressed: enabled
                ? () => widget.submit(format, gallery: true)
                : null,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(tr('保存到系统相册')),
          ),
          Text(
            tr('能否播放实况取决于相册对所选格式的支持。'),
            style: note?.copyWith(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          style: gallery
              ? FilledButton.styleFrom(
                  foregroundColor: c.onSecondaryContainer,
                  backgroundColor: c.secondaryContainer,
                )
              : null,
          onPressed: enabled
              ? () => widget.submit(format, gallery: false)
              : null,
          icon: const Icon(Icons.save_alt_rounded),
          label: Text(tr('导出副本')),
        ),
        if (widget.busy) LinearProgressIndicator(semanticsLabel: tr('正在处理…')),
      ],
    );
  }
}

class _MotionDialog extends StatefulWidget {
  const _MotionDialog(this.photo, {required this.manual, this.removePair});
  final VoidCallback? removePair;
  final MotionPhoto photo;
  final bool manual;

  @override
  State<_MotionDialog> createState() => _MotionDialogState();
}

class _MotionDialogState extends State<_MotionDialog> {
  MotionPhoto get photo => widget.photo;
  bool get apple =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;
  bool _busy = false;
  String? _notice;
  bool _failed = false;

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
      _failed = false;
    });
    try {
      if (!await photo.available()) throw const FileSystemException();
      if (mounted) _notice = await action();
    } catch (error) {
      _failed = true;
      _notice = motionError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _save(String target, {required bool gallery}) async {
    final directory = await _destination();
    if (!mounted || directory == null) return null;
    if (_desktop && !await photo.available()) throw const FileSystemException();
    final paths = await _export(
      photo,
      target: target,
      directory: directory,
      gallery: gallery,
    );
    if (paths.isEmpty) return null;
    final label = _destinationLabel(directory, gallery: gallery);
    return [
      tr('已保存到 {0}', [label]),
      ...paths.map(p.basename),
    ].join('\n');
  }

  Future<String?> _photos() async {
    await MotionBridge.importPhotos(photo.path, video: photo.video);
    return tr('实况照片已添加到「照片」。');
  }

  Widget _file(String path, IconData icon) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            p.basename(path),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        title: Text(widget.manual ? tr('配对照片和视频') : tr('实况照片')),
        content: SizedBox(
          width: 390,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _file(photo.path, Icons.image_outlined),
              if (photo.video != null)
                _file(photo.video!, Icons.movie_outlined),
              const SizedBox(height: 8),
              MotionPhotoPreview(photo),
              const SizedBox(height: 16),
              if (apple && photo.supportsApple)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _run(_photos),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(tr('添加到「照片」')),
                ),
              if (apple && photo.supportsApple) const SizedBox(height: 16),
              _ExportOptions(
                initialTarget: _initialTarget([photo]),
                supportsApple: photo.supportsApple,
                busy: _busy,
                onChanged: () => setState(() => _notice = null),
                submit: (target, {required gallery}) =>
                    _run(() => _save(target, gallery: gallery)),
              ),
              if (_notice != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _notice!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _failed ? c.error : c.primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (widget.removePair != null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () {
                      Navigator.pop(context);
                      widget.removePair!();
                    },
              child: Text(tr('从列表移除这两个文件')),
            ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
  }
}

class MotionPhotoPreview extends StatefulWidget {
  const MotionPhotoPreview(
    this.photo, {
    super.key,
    this.preview = MotionBridge.preview,
    this.release = MotionBridge.release,
  });

  final MotionPhoto photo;
  final Future<String> Function(String path, {String? video}) preview;
  final Future<void> Function(String path) release;

  @override
  State<MotionPhotoPreview> createState() => _MotionPhotoPreviewState();
}

class _MotionPhotoPreviewState extends State<MotionPhotoPreview> {
  VideoPlayerController? _player;
  WinVideoPlayerController? _windows;
  late final Future<void> _opening;
  String? _clip;
  bool _failed = false;
  late final _release = widget.release;

  @override
  void initState() {
    super.initState();
    _opening = _start();
  }

  Future<void> _start() async {
    final photo = widget.photo;
    final release = _release;
    try {
      if (!await photo.available()) throw const FileSystemException();
      if (!mounted) return;
      final clip = await widget.preview(photo.path, video: photo.video);
      if (!mounted) return release(clip);
      _clip = clip;
      if (defaultTargetPlatform == TargetPlatform.windows) {
        // The Windows controller exposes play/pause state directly. Its
        // video_player adapter currently omits this field from state events.
        final player = _windows = WinVideoPlayerController.file(File(clip));
        await player.initialize();
        if (!mounted) return;
        if (!player.value.isInitialized || player.value.size.isEmpty) {
          setState(() => _failed = true);
          return;
        }
        await player.play();
      } else {
        final player = _player = VideoPlayerController.file(File(clip));
        await player.initialize();
        if (!mounted) return;
        await player.play();
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _control(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _close() async {
    try {
      if (_windows case final player?) {
        // Wait for Media Foundation to return the texture ID before disposal.
        await _opening;
        await player.dispose();
      } else {
        await _player?.dispose();
      }
    } on Exception {
      // The app may have lost the native player during initialization.
    } finally {
      if (_clip != null) await _release(_clip!);
    }
  }

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  Widget _error() => Text(
    _windows != null
        ? tr('Windows 无法播放此视频。请检查系统是否支持该视频编码，或导出副本。')
        : tr('此设备无法播放这段实况视频。仍可尝试导出副本。'),
  );

  @override
  Widget build(BuildContext context) {
    final windows = _windows;
    if (_failed ||
        windows?.value.hasError == true ||
        _player?.value.hasError == true) {
      return _error();
    }
    if (windows != null && windows.value.isInitialized) {
      return ValueListenableBuilder<WinVideoPlayerValue>(
        valueListenable: windows,
        builder: (_, value, child) {
          if (value.hasError) return _error();
          final duration = value.duration.inMilliseconds;
          return _frame(
            aspectRatio: value.aspectRatio,
            playing: value.isPlaying,
            toggle: value.isPlaying ? windows.pause : windows.play,
            clip: child!,
            progress: Slider(
              value: duration > 0
                  ? (value.position.inMilliseconds / duration).clamp(0, 1)
                  : 0,
              onChanged: duration > 0
                  ? (fraction) => _control(
                      () => windows.seekTo(value.duration * fraction),
                    )
                  : null,
            ),
          );
        },
        child: WinVideoPlayer(windows),
      );
    }
    final player = _player;
    if (player == null || !player.value.isInitialized) {
      return LinearProgressIndicator(semanticsLabel: tr('正在准备预览'));
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (_, value, child) {
        if (value.hasError) return _error();
        return _frame(
          aspectRatio: value.aspectRatio,
          playing: value.isPlaying,
          toggle: value.isPlaying ? player.pause : player.play,
          clip: child!,
          progress: VideoProgressIndicator(
            player,
            allowScrubbing: true,
            colors: VideoProgressColors(
              playedColor: Theme.of(context).colorScheme.primary,
            ),
          ),
        );
      },
      child: VideoPlayer(player),
    );
  }

  Widget _frame({
    required double aspectRatio,
    required bool playing,
    required Future<void> Function() toggle,
    required Widget clip,
    required Widget progress,
  }) => Column(
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: Colors.black,
          child: SizedBox(
            width: double.infinity,
            height: MediaQuery.sizeOf(context).height.clamp(340, 900) * .32,
            child: Center(
              child: AspectRatio(aspectRatio: aspectRatio, child: clip),
            ),
          ),
        ),
      ),
      Row(
        children: [
          IconButton(
            tooltip: playing ? tr('暂停') : tr('播放实况'),
            icon: Icon(playing ? Icons.pause : Icons.play_arrow_rounded),
            onPressed: () => _control(toggle),
          ),
          Expanded(child: progress),
        ],
      ),
    ],
  );
}
