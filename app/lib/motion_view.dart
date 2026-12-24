import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import 'history.dart';
import 'inbox.dart' show matchesReceivedFile;
import 'motion_bridge.dart';
import 'motion_photos.dart';
import 'strings.dart';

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
  FileSystemException(message: 'Motion Photo input size limit') =>
    tr('文件总大小超过 {0} MiB。请选择更小的照片和视频，或直接发送原件。', [
      defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS
          ? 64
          : 192,
    ]),
  FileSystemException(message: '') => tr('原文件不可用'),
  _ => tr('无法处理实况照片。请确认文件完整，并检查访问权限和剩余空间。'),
};

const _formats = {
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
  bool get desktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS;
  bool _busy = false;
  String? _notice;
  bool _failed = false;
  late final targets = MotionBridge.targets.where(
    (key) => key != 'apple' || photo.supportsApple,
  );
  late String _format = photo.video == null && targets.contains('apple')
      ? 'apple'
      : targets.first;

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

  Future<String?> _external() async {
    final clip = await MotionBridge.preview(photo.path, video: photo.video);
    // Only pass a newly extracted local movie to the Windows file handler.
    // Keep it alive for the external player until stale preview cleanup.
    try {
      if (mounted &&
          const {'.mp4', '.mov'}.contains(p.extension(clip).toLowerCase()) &&
          await matchesReceivedFile(clip) &&
          mounted &&
          await launchUrl(
            Uri.file(clip),
            mode: LaunchMode.externalApplication,
          )) {
        return null;
      }
    } on Exception {
      // An associated player may be absent or no longer available.
    } finally {
      await MotionBridge.release(clip);
    }
    _failed = true;
    return tr('无法播放实况，请检查系统播放器是否支持该视频格式。');
  }

  Future<String?> _save() async {
    final directory = desktop
        ? await getDirectoryPath(confirmButtonText: tr('保存到这里'))
        : '';
    if (!mounted || directory == null) return null;
    if (desktop && !await photo.available()) throw const FileSystemException();
    final paths = await MotionBridge.export(
      photo.path,
      video: photo.video,
      target: _format,
      directory: directory,
    );
    if (paths.isEmpty) return null;
    final label = desktop
        ? directory
        : apple
        ? tr('文件 → 浏览 → 我的 iPhone → EasyLink')
        : tr('接收文件夹');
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
              if (defaultTargetPlatform == TargetPlatform.windows)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _run(_external),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(tr('用系统播放器播放实况')),
                )
              else
                _MotionPlayer(photo),
              const SizedBox(height: 16),
              if (apple && photo.supportsApple)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _run(_photos),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(tr('添加到「照片」')),
                ),
              if (!photo.supportsApple)
                Text(
                  tr('Apple 实况照片需要 JPEG 或 HEIC 原片。AVIF 仅支持导出为动态照片。'),
                  style: theme.textTheme.bodySmall,
                ),
              if (apple || !photo.supportsApple) const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _format,
                decoration: InputDecoration(
                  labelText: tr('导出格式'),
                  border: const OutlineInputBorder(),
                ),
                isExpanded: true,
                items: [
                  for (final target in targets)
                    DropdownMenuItem(
                      value: target,
                      child: Text(tr(_formats[target] ?? target)),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _format = value!;
                        _notice = null;
                      }),
              ),
              const SizedBox(height: 10),
              if (const {
                'oppo',
                'oneplus',
                'huawei',
                'honor',
              }.contains(_format))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    tr('实验性格式。请在目标设备上确认能否播放。'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.primary,
                    ),
                  ),
                ),
              Text(
                _format == 'apple'
                    ? tr('导出照片和 MOV 两个配对文件。原件保持不变。')
                    : tr('导出为单个动态照片文件。原件保持不变。'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _busy ? null : () => _run(_save),
                icon: const Icon(Icons.save_alt_rounded),
                label: Text(_busy ? tr('正在处理…') : tr('导出副本')),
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

class _MotionPlayer extends StatefulWidget {
  const _MotionPlayer(this.photo);
  final MotionPhoto photo;

  @override
  State<_MotionPlayer> createState() => _MotionPlayerState();
}

class _MotionPlayerState extends State<_MotionPlayer> {
  VideoPlayerController? _player;
  String? _clip;
  bool _failed = false;
  String? _issue;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final photo = widget.photo;
    try {
      if (!await photo.available()) throw const FileSystemException();
      if (!mounted) return;
      final clip = await MotionBridge.preview(photo.path, video: photo.video);
      if (!mounted) return MotionBridge.release(clip);
      _clip = clip;
      final player = _player = VideoPlayerController.file(File(clip));
      await player.initialize();
      if (mounted) {
        setState(() {});
        await player.play();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          if (error is FileSystemException &&
              error.message == 'Motion Photo input size limit') {
            _issue = motionError(error);
          }
        });
      }
    }
  }

  Future<void> _toggle() async {
    final player = _player!;
    try {
      if (player.value.isPlaying) {
        await player.pause();
      } else {
        await player.play();
      }
    } on Exception {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _close() async {
    try {
      await _player?.dispose();
    } on Exception {
      // The app may have lost the native player during initialization.
    } finally {
      if (_clip != null) await MotionBridge.release(_clip!);
    }
  }

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    Widget error() => Text(_issue ?? tr('此设备无法播放这段实况视频。仍可尝试导出副本。'));
    if (_failed) return error();
    if (player == null || !player.value.isInitialized) {
      return LinearProgressIndicator(semanticsLabel: tr('正在准备预览'));
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (_, value, child) {
        if (value.hasError) return error();
        return Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: Colors.black,
                child: SizedBox(
                  width: double.infinity,
                  height:
                      MediaQuery.sizeOf(context).height.clamp(340, 900) * .32,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: value.aspectRatio,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                IconButton(
                  tooltip: value.isPlaying ? tr('暂停') : tr('播放实况'),
                  icon: Icon(
                    value.isPlaying ? Icons.pause : Icons.play_arrow_rounded,
                  ),
                  onPressed: _toggle,
                ),
                Expanded(
                  child: VideoProgressIndicator(
                    player,
                    allowScrubbing: true,
                    colors: VideoProgressColors(
                      playedColor: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
      child: VideoPlayer(player),
    );
  }
}
