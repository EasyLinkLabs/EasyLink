part of 'motion_view.dart';

typedef MotionExporter =
    Future<List<String>> Function(
      MotionPhoto photo, {
      required String target,
      required String directory,
      required bool gallery,
    });

/// A batch operates on a snapshot of logical photos. A still and its paired
/// movie are one selection, and neither the transfer queue nor history changes.
class MotionBatchButton extends StatelessWidget {
  const MotionBatchButton({
    super.key,
    required this.photos,
    this.enabled = true,
    this.export = _export,
  });

  final List<MotionPhoto> photos;
  final bool enabled;
  final MotionExporter export;

  @override
  Widget build(BuildContext context) {
    if (photos.length < 2) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: enabled
          ? () {
              final batch = photos.toSet().toList(growable: false);
              showDialog<void>(
                context: context,
                builder: (_) => _BatchDialog(batch, export),
              );
            }
          : null,
      icon: const Icon(Icons.collections_outlined),
      label: Text(tr('批量导出实况')),
    );
  }
}

class _BatchDialog extends StatefulWidget {
  const _BatchDialog(this.photos, this.export);
  final List<MotionPhoto> photos;
  final MotionExporter export;

  @override
  State<_BatchDialog> createState() => _BatchDialogState();
}

class _BatchDialogState extends State<_BatchDialog> {
  late final _selected = widget.photos.toSet();
  late String? _target = _initialTarget(widget.photos);
  final _errors = <MotionPhoto, String>{};
  List<MotionPhoto> _jobs = const [];
  bool _busy = false;
  bool _stop = false;
  int _done = 0;
  String? _location;
  String? _notice;

  Future<void> _run(String target, {required bool gallery}) async {
    if (_busy || _selected.isEmpty) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final directory = await _destination();
      if (!mounted || directory == null) return;
      setState(() {
        _target = target;
        _location = _destinationLabel(directory, gallery: gallery);
        _jobs = widget.photos.where(_selected.contains).toList();
      });
      for (final photo in _jobs) {
        if (!mounted || _stop) break;
        try {
          // Revalidate the two originals just before each conversion, after
          // the folder picker and any preceding work in the batch.
          if (!await photo.available()) throw const FileSystemException();
          if (!mounted) return;
          final paths = await widget.export(
            photo,
            target: target,
            directory: directory,
            gallery: gallery,
          );
          if (paths.isEmpty) throw StateError('Missing output');
        } catch (error) {
          _errors[photo] = motionError(error);
          // Destination-wide failures cannot be fixed by trying another file.
          if (error is PlatformException &&
              const {
                'unavailable_gallery',
                'destination',
                'space',
              }.contains(error.code)) {
            _stop = true;
          }
        }
        if (mounted) setState(() => _done++);
      }
    } catch (error) {
      _notice = motionError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reviewRemaining() => setState(() {
    _selected
      ..clear()
      ..addAll(_errors.keys)
      ..addAll(_jobs.skip(_done));
    _jobs = const [];
    _errors.clear();
    _done = 0;
    _stop = false;
  });

  Widget _list(int count, IndexedWidgetBuilder builder) => SizedBox(
    height: MediaQuery.sizeOf(context).height.clamp(360, 850) * .25,
    child: ListView.builder(
      primary: false,
      itemCount: count,
      itemBuilder: builder,
    ),
  );

  Widget _selection() {
    final all = _selected.length == widget.photos.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('副本保存在本机，原件和发送列表保持不变。'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        CheckboxListTile(
          value: all
              ? true
              : _selected.isEmpty
              ? false
              : null,
          tristate: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(tr('全选')),
              Text(
                tr('已选 {0} 项', [_selected.length]),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
          onChanged: _busy
              ? null
              : (_) => setState(() {
                  if (all) {
                    _selected.clear();
                  } else {
                    _selected.addAll(widget.photos);
                  }
                }),
        ),
        const Divider(height: 1),
        _list(widget.photos.length, (context, index) {
          final photo = widget.photos[index];
          return CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            secondary: FileThumbnail(
              name: p.basename(photo.path),
              path: photo.path,
              dimension: 38,
            ),
            title: Text(
              p.basename(photo.path),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: photo.video == null
                ? null
                : Text(
                    p.basename(photo.video!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            value: _selected.contains(photo),
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    if (value == true) {
                      _selected.add(photo);
                    } else {
                      _selected.remove(photo);
                    }
                  }),
          );
        }),
        const Divider(height: 1),
        const SizedBox(height: 20),
        _ExportOptions(
          initialTarget: _target,
          photos: _selected,
          supportsApple: widget.photos.any((photo) => photo.supportsApple),
          hasAvif: _selected.any((photo) => !photo.supportsApple),
          selected: _selected.isNotEmpty,
          busy: _busy,
          submit: _run,
        ),
        if (_notice != null)
          Text(
            _notice!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Widget _progress() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LinearProgressIndicator(value: _done / _jobs.length),
      const SizedBox(height: 12),
      Text(tr('正在转换第 {0} 张，共 {1} 张', [_done + 1, _jobs.length])),
      Text(
        p.basename(_jobs[_done].path),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      if (_stop) Text(tr('完成当前照片后停止。')),
    ],
  );

  Widget _summary() {
    final failed = _errors.entries.toList();
    final saved = _done - failed.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            tr('已保存 {0} 张，失败 {1} 张，未处理 {2} 张。', [
              saved,
              failed.length,
              _jobs.length - _done,
            ]),
          ),
        ),
        if (saved > 0) Text(tr('已保存到 {0}', [_location])),
        if (failed.isNotEmpty)
          _list(failed.length, (context, index) {
            final entry = failed[index];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                p.basename(entry.key.path),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(entry.value),
              leading: Icon(
                Icons.error_outline,
                color: Theme.of(context).colorScheme.error,
              ),
            );
          }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      title: Text(tr('批量导出实况')),
      content: SizedBox(
        width: 390,
        child: _jobs.isEmpty
            ? _selection()
            : _busy
            ? _progress()
            : _summary(),
      ),
      actions: [
        if (_busy && _jobs.isNotEmpty)
          TextButton(
            onPressed: _stop || _done + 1 == _jobs.length
                ? null
                : () => setState(() => _stop = true),
            child: Text(tr('取消后续转换')),
          )
        else ...[
          if (_errors.isNotEmpty || _done < _jobs.length)
            TextButton(onPressed: _reviewRemaining, child: Text(tr('查看未完成项'))),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
        ],
      ],
    ),
  );
}
