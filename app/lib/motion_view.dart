import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import 'package:video_player_win/video_player_win.dart';

import 'history.dart';
import 'inbox.dart' show FileThumbnail, motionPoster, sizeLabel;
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

/// History can identify a motion photo even after a picker grant expires.
/// Only an available source should expose the interactive MotionBadge.
class MotionLabel extends StatelessWidget {
  const MotionLabel({super.key, this.entry, this.hdr = false});
  final bool hdr;
  final HistoryEntry? entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final mixed =
        entry?.hasSentMotion == true &&
        entry!.files.any((file) => !file.sentMotion);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.primaryContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.motion_photos_on_rounded,
              size: 14,
              color: c.onPrimaryContainer,
            ),
            const SizedBox(width: 4),
            Text(
              [mixed ? tr('含实况') : tr('实况'), if (hdr) 'HDR'].join(' · '),
              style: theme.textTheme.labelSmall?.copyWith(
                color: c.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// A sent record can outlive Android's picker grant. Never treat the
// thumbnail or a different local file with the same name as the original.
bool canPreviewSentMotion(HistoryFile file) =>
    file.sentMotion &&
    (file.motionTicket != null ||
        defaultTargetPlatform == TargetPlatform.android);

Future<MotionPhoto?> _inspectSelectedMotion(List<String> paths) async {
  if (paths.isEmpty ||
      paths.length > 2 ||
      paths.toSet().length != paths.length) {
    return null;
  }
  final album = MotionPhotos();
  await album.add(paths);
  final photo = album.photos.singleOrNull;
  if (photo == null || paths.any((path) => album[path] != photo)) return null;
  return photo;
}

Future<MotionPhoto?> _reopenMotion(
  HistoryFile file,
  List<String> leases,
) async {
  try {
    final link = file.motionLink;
    if (link != null && link.available) {
      leases.addAll(await MotionBridge.reopenSaved(link.id));
      return await _inspectSelectedMotion(leases);
    }
    final ticket = await file.motionTicket;
    if (ticket == null) return null;
    final videoTicket = await file.motionVideoTicket;
    if (file.motionVideoTicket != null && videoTicket == null) return null;
    for (final key in [ticket, ?videoTicket]) {
      final path = await MotionBridge.reopenSent(key);
      if (path == null) return null;
      leases.add(path);
    }
    return await _inspectSelectedMotion(leases);
  } on Exception {
    // A missing provider or an expired grant can be recovered by reselecting.
    return null;
  }
}

// Older rows have neither a grant nor the original content identity.
// A converted filename or a renamed photo may still be the right capture,
// but do not silently remember an unrelated selection.
Future<bool?> _confirmMotionLink(
  BuildContext context,
  HistoryFile file,
  MotionPhoto photo,
) async {
  final paths = [photo.path, ?photo.video];
  final match = paths
      .where((path) => p.posix.basename(path) == file.name)
      .firstOrNull;
  if (match != null) {
    if (file.size == null) return true;
    final size = match.startsWith('/proc/self/fd/')
        ? int.tryParse(p.posix.basename(p.posix.dirname(match)))
        : await File(match).length();
    if (size == file.size) return true;
  }
  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
    return null;
  }
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(tr('关联这张实况照片？')),
      content: Text(
        tr('所选原片与「{0}」的文件名或大小不同。关联后，这条记录将打开「{1}」。', [
          file.name,
          p.posix.basename(photo.path),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('仅本次预览')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('关联并预览')),
        ),
      ],
    ),
  );
}

Future<void> showSentMotion(BuildContext context, HistoryFile file) async {
  if (!canPreviewSentMotion(file)) return;
  final route = ModalRoute.of(context);
  final leases = <String>[];
  try {
    var photo = await _reopenMotion(file, leases);
    if (!context.mounted || route?.isCurrent != true) return;
    if (photo == null && defaultTargetPlatform == TargetPlatform.android) {
      await MotionBridge.releaseSent(leases);
      leases.clear();
      if (!context.mounted || route?.isCurrent != true) return;
      final select = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(tr('重新选择实况原片')),
          content: Text(
            file.motionLink == null
                ? tr('无法再读取「{0}」。请重新选择原片预览，无需发送。', [file.name])
                : tr('请选择「{0}」对应的原片。易连会记住这次选择，方便下次直接预览，无需重新发送。', [file.name]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('选择原片')),
            ),
          ],
        ),
      );
      if (!context.mounted || route?.isCurrent != true || select != true) {
        return;
      }
      leases.addAll(await MotionBridge.pickSentPreview());
      if (!context.mounted || route?.isCurrent != true || leases.isEmpty) {
        return;
      }
      photo = await _inspectSelectedMotion(leases);
      if (!context.mounted || route?.isCurrent != true) return;
      if (photo == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('请选择一张实况照片，或配套的照片和视频。'))));
        return;
      }
      final link = file.motionLink;
      final confirm = link != null
          ? await _confirmMotionLink(context, file, photo)
          : false;
      if (confirm == null || !context.mounted || route?.isCurrent != true) {
        return;
      }
      if (link != null && confirm) {
        final tickets = <String>[];
        for (final path in [photo.path, ?photo.video]) {
          final ticket = await MotionBridge.rememberSent(path);
          if (ticket != null) tickets.add(ticket);
        }
        final linked =
            tickets.length == leases.length && await link.reconnect(tickets);
        if (!context.mounted || route?.isCurrent != true) return;
        if (!linked) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr('未能保留原片访问权限，下次可能需要重新选择。'))));
        }
      }
    }
    if (photo == null) throw const FileSystemException();
    await showMotion(context, photo);
  } on Exception {
    if (context.mounted && route?.isCurrent == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('原文件不可用'))));
    }
  } finally {
    await MotionBridge.releaseSent(leases);
  }
}

class SentMotionBadge extends StatelessWidget {
  const SentMotionBadge(this.file, {super.key});
  final HistoryFile file;

  @override
  Widget build(BuildContext context) {
    if (!canPreviewSentMotion(file)) return const MotionLabel();
    return _MotionButton(
      onPressed: () => showSentMotion(context, file),
      tooltip: file.hasMotionSource ? tr('预览实况原片') : tr('重新选择实况原片'),
    );
  }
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
  Widget build(BuildContext context) => _MotionButton(
    onPressed: enabled
        ? () => showMotion(context, photo, removePair: removePair)
        : null,
    tooltip: tr('预览和导出实况照片'),
    hdr: photo.hdr,
  );
}

class _MotionButton extends StatelessWidget {
  const _MotionButton({
    required this.onPressed,
    required this.tooltip,
    this.hdr = false,
  });
  final VoidCallback? onPressed;
  final String tooltip;
  final bool hdr;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.motion_photos_on_rounded, size: 17),
        label: Text([tr('实况'), if (hdr) 'HDR'].join(' · ')),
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
    onPressed: enabled ? () => showMotion(context, photo, manual: true) : null,
    icon: const Icon(Icons.link_rounded),
    label: Text(tr('配对照片和视频')),
  );
}

Future<void> showMotion(
  BuildContext context,
  MotionPhoto photo, {
  bool manual = false,
  int? size,
  VoidCallback? share,
  VoidCallback? removePair,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _MotionDialog(
      photo,
      manual: manual,
      removePair: removePair,
      size: size,
      share: share,
    ),
  ),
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

Iterable<String> motionCompatibilityNotes(
  String target, {
  required bool heic,
  required bool nonstandardAudio,
}) sync* {
  if (target == 'apple') return;
  if (target == 'honor') {
    yield tr('荣耀优先使用 Google 格式的 JPEG。旧机型可尝试「华为」。');
  }
  if (heic && target != 'samsung') {
    yield tr('将保留 HEIC 原图，部分相册可能只显示静态照片。');
  }
  if (nonstandardAudio) {
    yield tr('将保留原音轨，部分相册可能无法播放声音。');
  }
}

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
    required this.photos,
    required this.supportsApple,
    required this.busy,
    required this.submit,
    this.onChanged,
    this.selected = true,
    this.hasAvif = false,
    this.single = false,
  });

  final String? initialTarget;
  final Iterable<MotionPhoto> photos;
  final bool supportsApple, busy, selected, hasAvif, single;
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
    final apple = format == 'apple';
    final gallery = defaultTargetPlatform == TargetPlatform.android && !apple;
    final blocked = apple && widget.hasAvif;
    final enabled =
        format != null && !widget.busy && widget.selected && !blocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: format,
          disabledHint: format == null ? Text(tr('正在检测…')) : null,
          alignment: AlignmentDirectional.centerEnd,
          icon: const Icon(Icons.chevron_right),
          decoration: InputDecoration(
            prefixIcon: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                widthFactor: 1,
                child: Text(tr('导出格式'), style: theme.textTheme.labelLarge),
              ),
            ),
            filled: true,
            fillColor: c.surfaceContainerLow,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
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
          onChanged: widget.busy || format == null
              ? null
              : (value) {
                  setState(() => _target = value!);
                  widget.onChanged?.call();
                },
        ),
        const SizedBox(height: 10),
        if (format != null)
          for (final text in motionCompatibilityNotes(
            format,
            heic: widget.photos.any((p) => p.isHeic),
            nonstandardAudio: widget.photos.any((p) => p.nonstandardAudio),
          ))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(text, style: note),
            ),
        if (const {'oppo', 'oneplus', 'huawei'}.contains(format))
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
          ),
        if (blocked || !widget.supportsApple) const SizedBox(height: 8),
        Builder(
          builder: (context) {
            final export = FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 50),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                backgroundColor: gallery ? c.secondaryContainer : null,
                foregroundColor: gallery ? c.onSecondaryContainer : null,
              ),
              onPressed: enabled
                  ? () => widget.submit(format, gallery: false)
                  : null,
              icon: const Icon(Icons.save_alt_rounded, size: 20),
              label: Text(tr('导出副本')),
            );
            if (!gallery) return export;
            final save = FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 50),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: enabled
                  ? () => widget.submit(format, gallery: true)
                  : null,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
              label: Text(widget.single ? tr('保存到相册') : tr('保存到系统相册')),
            );
            if (!widget.single ||
                MediaQuery.sizeOf(context).width - 36 <
                    MediaQuery.textScalerOf(
                      context,
                    ).scale(useEnglish ? 360 : 290)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [save, const SizedBox(height: 8), export],
              );
            }
            return Row(
              children: [
                Expanded(child: export),
                const SizedBox(width: 10),
                Expanded(child: save),
              ],
            );
          },
        ),
        if (widget.busy) LinearProgressIndicator(semanticsLabel: tr('正在处理…')),
      ],
    );
  }
}

class _MotionDialog extends StatefulWidget {
  const _MotionDialog(
    this.photo, {
    required this.manual,
    this.removePair,
    this.size,
    this.share,
  });
  final int? size;
  final VoidCallback? share;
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
  final _playerKey = GlobalKey();
  final _optionsKey = GlobalKey();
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final caption = theme.textTheme.bodyMedium?.copyWith(
      color: c.onSurfaceVariant,
    );
    final options = Column(
      key: _optionsKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apple && photo.supportsApple)
          FilledButton.tonalIcon(
            onPressed: _busy ? null : () => _run(_photos),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(tr('添加到「照片」')),
          ),
        if (apple && photo.supportsApple) const SizedBox(height: 16),
        _ExportOptions(
          single: true,
          photos: [photo],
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
      ],
    );
    final header = Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                p.basename(photo.path),
                style: caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (widget.size != null)
              Text(' · ${sizeLabel(widget.size!)}', style: caption),
            if (photo.hdr) Text(' · HDR', style: caption),
          ],
        ),
        if (photo.video != null)
          Text(
            p.basename(photo.video!),
            style: caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        const SizedBox(height: 16),
      ],
    );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          centerTitle: true,
          leading: IconButton(
            tooltip: tr('关闭'),
            onPressed: _busy ? null : () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(widget.manual ? tr('配对照片和视频') : tr('实况照片')),
          actions: [
            if (widget.share != null)
              IconButton(
                tooltip: tr('分享'),
                onPressed: _busy ? null : widget.share,
                icon: const Icon(Icons.share_outlined),
              ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (ctx, box) {
              final wide = box.maxWidth >= 810;
              final video = MotionPhotoPreview(photo, key: _playerKey);
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 1080 : 560),
                    child: Column(
                      children: [
                        header,
                        if (wide)
                          Row(
                            children: [
                              Expanded(flex: 3, child: video),
                              const SizedBox(width: 32),
                              Expanded(flex: 2, child: options),
                            ],
                          )
                        else ...[
                          video,
                          const SizedBox(height: 14),
                          options,
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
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
  Uint8List? _poster;
  Timer? _loadingTimer;
  bool _slow = false;
  bool _ready = false;
  bool muted = false;
  bool _failed = false;
  late final _release = widget.release;

  @override
  void initState() {
    super.initState();
    _loadingTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _slow = true);
    });
    _opening = _start();
  }

  Future<void> _loadPoster(String path) async {
    bool cancelled() => !mounted || _ready || _failed;
    final bytes = await motionPoster(path, cancelled: cancelled);
    if (bytes != null && !cancelled()) setState(() => _poster = bytes);
  }

  Future<void> _start() async {
    final photo = widget.photo;
    final release = _release;
    try {
      if (!await photo.available()) throw const FileSystemException();
      if (!mounted) return;
      unawaited(_loadPoster(photo.path));
      final clip = await widget.preview(photo.path, video: photo.video);
      if (!mounted) {
        await release(clip);
        return;
      }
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
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _loadingTimer?.cancel();
      _poster = null;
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
    _loadingTimer?.cancel();
    unawaited(_close());
    super.dispose();
  }

  Widget _error() => _layout(
    Text(
      _windows != null
          ? tr('Windows 无法播放此视频。请检查系统是否支持该视频编码，或导出副本。')
          : tr('此设备无法播放这段实况视频。仍可尝试导出副本。'),
      textAlign: TextAlign.center,
    ),
  );

  Widget _loading() => _layout(
    Semantics(
      label: tr('正在准备预览'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_poster case final bytes?)
            // Fit the small native thumbnail to the same bounds as playback.
            FittedBox(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(
                  bytes,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          if (_slow)
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(
                    context,
                  ).colorScheme.surface.withValues(alpha: .85),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140),
    child: _content(),
  );

  Widget _content() {
    final windows = _windows;
    if (_failed ||
        windows?.value.hasError == true ||
        _player?.value.hasError == true) {
      return _error();
    }
    if (!_ready) return _loading();
    if (windows != null && windows.value.isInitialized) {
      return ValueListenableBuilder<WinVideoPlayerValue>(
        valueListenable: windows,
        builder: (_, value, child) {
          if (value.hasError) return _error();
          final duration = value.duration.inMilliseconds;
          return _frame(
            aspectRatio: value.aspectRatio,
            position: value.position,
            durationTime: value.duration,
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
      return _error();
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (_, value, child) {
        if (value.hasError) return _error();
        return _frame(
          aspectRatio: value.aspectRatio,
          position: value.position,
          durationTime: value.duration,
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

  String _time(Duration t) =>
      '${t.inMinutes}:${t.inSeconds.remainder(60).toString().padLeft(2, '0')}';

  // Allocate both the player and its controls from the very first frame.
  // Neither the stacked phone actions nor the centered desktop actions move.
  Widget _layout(Widget viewport, {Widget? controls}) {
    final screen = MediaQuery.sizeOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: (screen.height - (screen.width >= 810 ? 190 : 340)).clamp(
            180.0,
            780.0,
          ),
          child: Center(child: viewport),
        ),
        SizedBox(height: kMinInteractiveDimension, child: controls),
      ],
    );
  }

  Widget _frame({
    required double aspectRatio,
    required Duration position,
    required Duration durationTime,
    required bool playing,
    required Future<void> Function() toggle,
    required Widget clip,
    required Widget progress,
  }) => _layout(
    AspectRatio(
      aspectRatio: aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            clip,
            const Positioned(
              left: 12,
              top: 12,
              child: Icon(
                Icons.motion_photos_on_rounded,
                color: Colors.white,
                shadows: [Shadow(blurRadius: 5)],
              ),
            ),
          ],
        ),
      ),
    ),
    controls: Row(
      children: [
        IconButton(
          tooltip: playing ? tr('暂停') : tr('播放实况'),
          icon: Icon(playing ? Icons.pause : Icons.play_arrow_rounded),
          onPressed: () => _control(toggle),
        ),
        Expanded(child: progress),
        const SizedBox(width: 8),
        Text(
          '${_time(position)} / ${_time(durationTime)}',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        IconButton(
          tooltip: muted ? tr('取消静音') : tr('静音'),
          icon: Icon(
            muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
          ),
          onPressed: () => _control(() async {
            final volume = muted ? 1.0 : 0.0;
            await (_windows?.setVolume(volume) ?? _player!.setVolume(volume));
            if (mounted) setState(() => muted = !muted);
          }),
        ),
      ],
    ),
  );
}
