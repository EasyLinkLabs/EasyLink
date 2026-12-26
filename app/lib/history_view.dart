import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';

import 'strings.dart';
import 'history.dart';
import 'inbox.dart';
import 'motion_view.dart';
import 'motion_photos.dart';

Future<void> showHistory(BuildContext context, TransferHistory history) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => HistoryView(history: history)),
    );

enum _Scope {
  all('全部', null, '全部传输记录'),
  received('接收', true, '接收记录'),
  sent('发送', false, '发送记录');

  const _Scope(this._label, this.incoming, this._description);

  final String _label;
  String get label => tr(_label);
  final bool? incoming;
  final String _description;
  String get description => tr(_description);
}

/// The workspace owns [history] and supplies a bounded area when embedded.
class HistoryView extends StatefulWidget {
  const HistoryView({
    super.key,
    required this.history,
    this.trustAction,
    this.resend,
    this.embedded = false,
    this.unified = false,
    this.directory,
  });

  final TransferHistory history;
  final ValueChanged<String>? resend;
  final Future<void> Function()? Function(HistoryEntry)? trustAction;
  final bool embedded, unified;
  final String? directory;

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  _Scope _scope = _Scope.all;
  bool _clearing = false;

  final _selected = <HistoryEntry>{};
  bool selecting = false;
  void _exit() {
    setState(() {
      selecting = false;
      _selected.clear();
    });
  }

  void _toggle(HistoryEntry e) => setState(() {
    if (!_selected.add(e)) _selected.remove(e);
  });
  Future<void> _remove(Set<HistoryEntry> items) async {
    if (items.isEmpty || _clearing) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('删除 {0} 条记录？', [items.length])),
        content: Text(tr('仅删除传输记录，保留原文件。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('取消')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    setState(() => _clearing = true);
    final ok = await widget.history.remove(items);
    if (!mounted) return;
    setState(() => _clearing = false);
    if (ok) {
      _exit();
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('未能清空记录，请稍后重试。'))));
    }
  }

  Future<void> _clean() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    final missing = <HistoryEntry>{};
    for (final e in widget.history.received) {
      if (!mounted) return;
      if (_scope == _Scope.sent ||
          e.files.isEmpty ||
          e.result != HistoryResult.completed) {
        continue;
      }
      var gone = true;
      for (final f in e.files) {
        final path = f.path;
        if (path == null || !isLocalHistoryPath(path)) {
          gone = false;
          break;
        }
        if (receivedHandle(path) != null) {
          if ((await historyInfo(path))?['missing'] != true) {
            gone = false;
            break;
          }
        } else {
          try {
            final parent = Directory(p.dirname(path));
            if (!await parent.exists() ||
                await FileSystemEntity.type(path, followLinks: false) !=
                    FileSystemEntityType.notFound) {
              gone = false;
              break;
            }
          } on FileSystemException {
            gone = false;
            break;
          }
        }
      }
      if (gone) missing.add(e);
    }
    if (!mounted) return;
    setState(() => _clearing = false);
    if (missing.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('未发现失效的接收记录'))));
      return;
    }
    await _remove(missing);
  }

  Future<void> _clear() async {
    if (_clearing) return;
    final scope = _scope;
    final history = widget.history;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr('清空{0}？', [scope.description])),
        content: Text(tr('只清除这台设备上的记录，不会删除原文件或收件箱里的文件。')),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('确认清空')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || history != widget.history) return;
    setState(() => _clearing = true);
    final ok = await history.clear(incoming: scope.incoming);
    if (!mounted) return;
    setState(() => _clearing = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok ? tr('已清空{0}，文件仍保留。', [scope.description]) : tr('未能清空记录，请稍后重试。'),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final history = widget.history;
    final body = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListenableBuilder(
          listenable: history,
          builder: (context, _) {
            final entries = switch (_scope) {
              _Scope.all => history.entries,
              _Scope.received => history.received,
              _Scope.sent => history.sent,
            };
            return ListView.builder(
              key: ValueKey(_scope),
              primary: false,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              itemCount: entries.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) return _header(entries.isEmpty);
                final entry = entries[index - 1];
                final showDate =
                    index == 1 ||
                    !DateUtils.isSameDay(entry.time, entries[index - 2].time);
                return Column(
                  key: ObjectKey(entry),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showDate) _DateLabel(entry.time),
                    if (widget.unified)
                      _HistoryRow(
                        entry,
                        remove: () => _remove({entry}),
                        trust: switch (widget.trustAction?.call(entry)) {
                          final action? => () async {
                            await action();
                            if (mounted) setState(() {});
                          },
                          null => null,
                        },
                        resend: widget.resend,
                        directory: widget.directory,
                        selected: selecting ? _selected.contains(entry) : null,
                        toggle: () => _toggle(entry),
                      )
                    else
                      _EntryCard(entry, widget.directory),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        leading: selecting
            ? IconButton(icon: const Icon(Icons.close), onPressed: _exit)
            : null,
        title: Text(
          selecting
              ? tr('已选 {0} 项', [_selected.length])
              : tr(widget.unified ? '传输历史' : '传输记录'),
        ),
        actions: [
          if (selecting) ...[
            TextButton(
              onPressed: () => setState(
                () => _selected.addAll(
                  history.entries.where(
                    (e) =>
                        _scope.incoming == null ||
                        e.incoming == _scope.incoming,
                  ),
                ),
              ),
              child: Text(tr('全选')),
            ),
            IconButton(
              tooltip: tr('删除记录'),
              onPressed: _selected.isEmpty
                  ? null
                  : () => _remove({..._selected}),
              icon: const Icon(Icons.delete_outline),
            ),
          ] else if (widget.unified)
            PopupMenuButton<String>(
              enabled: !_clearing,
              tooltip: tr('历史选项'),
              icon: Icon(Icons.more_vert, semanticLabel: tr('历史选项')),
              onSelected: (key) {
                if (key == 'select') setState(() => selecting = true);
                if (key == 'clean') _clean();
                if (key == 'clear') _clear();
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'select', child: Text(tr('批量选择'))),
                if (_scope != _Scope.sent)
                  PopupMenuItem(value: 'clean', child: Text(tr('清除失效的接收记录'))),
                PopupMenuItem(value: 'clear', child: Text(tr('清空记录'))),
              ],
            ),
        ],
      ),
      body: SafeArea(child: body),
    );
  }

  Widget _header(bool empty) {
    final theme = Theme.of(context);
    final history = widget.history;
    final warning = history.warning;
    final canClear =
        !history.loading &&
        !_clearing &&
        (!empty || (_scope == _Scope.all && warning != null));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.unified) ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                header: true,
                child: Text(
                  widget.embedded ? tr('传输记录') : tr('本机记录'),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: canClear ? _clear : null,
                icon: const Icon(Icons.delete_outline_rounded, size: 19),
                label: Text(_clearing ? tr('正在清空…') : tr('清空记录')),
              ),
            ],
          ),
          Text(
            tr('仅保存在这台设备上，收发各保留最近 {0} 条。', [TransferHistory.limitPerDirection]),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          children: [
            for (final scope in _Scope.values)
              ChoiceChip(
                label: Text(scope.label),
                selected: scope == _scope,
                showCheckmark: true,
                onSelected: _clearing || selecting
                    ? null
                    : (_) => setState(() => _scope = scope),
              ),
          ],
        ),
        if (warning != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                warning,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        if (history.loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LinearProgressIndicator(semanticsLabel: tr('正在读取传输记录')),
          )
        else if (empty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 60),
            child: Column(
              children: [
                Icon(
                  Icons.history_rounded,
                  color: theme.colorScheme.primary,
                  size: 42,
                ),
                const SizedBox(height: 12),
                Text(
                  _scope == _Scope.all
                      ? tr('还没有传输记录')
                      : tr('还没有{0}', [_scope.description]),
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DateLabel extends StatelessWidget {
  const _DateLabel(this.date);
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final label = DateUtils.isSameDay(now, date)
        ? tr('今天')
        : DateUtils.isSameDay(yesterday, date)
        ? tr('昨天')
        : tr('{0}年{1}月{2}日', [date.year, date.month, date.day]);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

String _direction(HistoryEntry entry) =>
    entry.incoming ? tr('来自 {0}', [entry.peer]) : tr('发往 {0}', [entry.peer]);

// A restored journal alone never authorizes an automatic read outside
// the current download folder. Mobile receipts are validated by the OS bridge.
Widget entryThumbnail(
  HistoryEntry entry, {
  String? directory,
  bool explicit = false,
  double dimension = 46,
}) {
  final file = entry.files.firstOrNull;
  final path = file?.path;
  final source = HistoryEntry.sessionSource[entry];
  final trusted =
      path != null &&
      (receivedHandle(path) != null ||
          explicit ||
          directory != null && p.equals(p.dirname(path), directory));
  // One cover per batch keeps list scrolling independent of the file count.
  final stacked = entry.completed > 1;
  final preview = FileThumbnail(
    name: file?.name ?? (source == null ? entry.title : p.basename(source)),
    path: trusted ? path : source,
    thumbnail: file?.thumbnail,
    size: file?.size,
    folder: file == null && entry.total > 1,
    dimension: stacked ? dimension - 6 : dimension,
  );
  if (!stacked) return preview;
  return SizedBox.square(
    dimension: dimension,
    child: Stack(
      children: [
        Positioned.fill(
          left: 6,
          bottom: 6,
          child: Builder(
            builder: (context) => DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: Theme.of(context).colorScheme.primaryContainer,
              ),
            ),
          ),
        ),
        Align(alignment: Alignment.bottomLeft, child: preview),
      ],
    ),
  );
}

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry, this.directory);
  final String? directory;
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final incoming = entry.incoming;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(entry.time),
      alwaysUse24HourFormat: true,
    );
    final only = entry.completed == 1 ? entry.files.single : null;
    final tone = switch (entry.result) {
      HistoryResult.completed => colors.primary,
      HistoryResult.partial || HistoryResult.failed => colors.error,
      _ => colors.onSurfaceVariant,
    };
    final details = [
      time,
      if (entry.result == HistoryResult.partial)
        tr('已完成 {0}/{1} 个', [entry.completed, entry.total]),
      if (only?.size != null) sizeLabel(only!.size!),
      if (incoming && only != null && only.path == null) tr('保存位置不可用'),
    ];
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Keep the result and peer together when assistive technologies
            // focus the file. A selectable filename creates its own node.
            Semantics(
              container: true,
              identifier:
                  'transfer-${incoming ? "incoming" : "outgoing"}-${entry.result.name}',
              label: '${entry.resultLabel} · ${_direction(entry)}',
              excludeSemantics: true,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: incoming
                              ? colors.primaryContainer
                              : colors.tertiaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(7),
                          child: Icon(
                            incoming
                                ? Icons.south_west_rounded
                                : Icons.north_east_rounded,
                            size: 18,
                            color: incoming
                                ? colors.onPrimaryContainer
                                : colors.onTertiaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          _direction(entry),
                          style: theme.textTheme.bodyMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    entry.resultLabel,
                    style: theme.textTheme.labelLarge?.copyWith(color: tone),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                entryThumbnail(entry, directory: directory),
                const SizedBox(width: 12),
                Expanded(
                  child: SelectableText(
                    entry.title,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              details.join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (entry.hasSentMotion)
              Align(
                alignment: Alignment.centerLeft,
                child: MotionLabel(entry: entry),
              ),
            if (incoming) ReceivedMotion(entry, directory: directory),
            if (incoming && only?.path != null)
              ReceivedFileActions(
                path: only!.path!,
                expectedName: only.name,
                expectedSize: only.size,
              )
            else if (entry.completed > 1)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => BatchView(entry)),
                  ),
                  icon: const Icon(
                    Icons.format_list_bulleted_rounded,
                    size: 20,
                  ),
                  label: Text(tr('查看 {0} 个文件', [entry.completed])),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class BatchView extends StatelessWidget {
  const BatchView(this.entry, {super.key});
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) => ReceivedMotion(
    entry,
    explicit: true,
    builder: (motion) => Scaffold(
      appBar: AppBar(title: Text(entry.incoming ? tr('已收文件') : tr('已发文件'))),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              itemCount: entry.completed + 1,
              itemBuilder: (context, index) {
                if (index == 0) return _header(context, motion);
                final file = entry.files[index - 1];
                return _HistoryRow.file(
                  entry,
                  file,
                  file.path == null ? null : motion?[file.path!],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  Widget _header(BuildContext context, MotionPhotos? motion) {
    final theme = Theme.of(context);
    final photos = motion?.photos.toList() ?? const <MotionPhoto>[];
    final pair = motion?.manualPair(entry.files.map((f) => f.path ?? ''));
    final summary = [
      entry.completed == entry.total
          ? tr('{0} 个文件', [entry.completed])
          : tr('已完成 {0}/{1} 个', [entry.completed, entry.total]),
      if (_totalBytes(entry) case final size?) sizeLabel(size),
      _time(context, entry),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(_mobile ? 0 : 12, 0, _mobile ? 0 : 10, 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _direction(entry),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      summary.join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (photos.length > 1 || pair != null)
                Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: pair != null
                        ? PairMotionButton(pair)
                        : MotionBatchButton(photos: photos),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
        ],
      ),
    );
  }
}

bool get _mobile =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

int? _totalBytes(HistoryEntry entry) =>
    entry.files.isEmpty || entry.files.any((f) => f.size == null)
    ? null
    : entry.files.fold<int>(0, (n, f) => n + f.size!);

String _time(BuildContext context, HistoryEntry entry) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(entry.time),
      alwaysUse24HourFormat: true,
    );

class _HistoryRow extends StatefulWidget {
  const _HistoryRow(
    this.entry, {
    required VoidCallback this.remove,
    required VoidCallback this.toggle,
    this.selected,
    this.trust,
    this.resend,
    this.directory,
  }) : item = null,
       motion = null;

  // Each row in an opened batch represents one acknowledged file. Never
  // grant it actions (such as deleting the transfer) that belong to the batch.
  const _HistoryRow.file(this.entry, HistoryFile this.item, this.motion)
    : remove = null,
      toggle = null,
      selected = null,
      trust = null,
      resend = null,
      directory = null;

  final HistoryEntry entry;
  final HistoryFile? item;
  final MotionPhoto? motion;
  final VoidCallback? remove, toggle;
  final bool? selected;
  final Future<void> Function()? trust;
  final ValueChanged<String>? resend;
  final String? directory;
  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> {
  HistoryEntry get e => widget.entry;
  bool get inBatch => widget.item != null;
  HistoryFile? get file =>
      widget.item ?? (e.total == 1 ? e.files.firstOrNull : null);
  String? get source => inBatch ? null : HistoryEntry.sessionSource[e];
  String? get path => file?.path ?? source;
  String get title =>
      file?.name ??
      (e.total > 1
          ? tr('{0} 个文件', [e.total])
          : source == null
          ? e.title
          : p.basename(source!));
  int? get bytes => inBatch ? file!.size : _totalBytes(e);
  String get clock => _time(context, e);
  Widget _thumb({bool explicit = false}) {
    final item = widget.item;
    if (item == null) {
      return entryThumbnail(e, directory: widget.directory, explicit: explicit);
    }
    return FileThumbnail(
      name: item.name,
      path: item.path,
      thumbnail: item.thumbnail,
      size: item.size,
    );
  }

  void _batch() => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => BatchView(e)),
  );
  Future<void> _details() async {
    String? folder;
    if (file?.path case final value?) {
      folder = receivedHandle(value) == null
          ? p.dirname(value)
          : (await historyInfo(value))?['folder'] as String?;
    }
    if (!mounted) return;
    final date = e.time;
    String two(int n) => n.toString().padLeft(2, '0');
    final fields = {
      if (!inBatch) tr('传输状态'): e.resultLabel,
      tr('对方设备'): e.peer,
      if (!inBatch && e.total > 1) tr('已完成'): '${e.completed} / ${e.total}',
      if (bytes != null) tr('文件大小'): sizeLabel(bytes!),
      tr('传输时间'): '${date.year}-${two(date.month)}-${two(date.day)} $clock',
      if (!inBatch && e.elapsedMs > 0)
        tr('传输耗时'): e.elapsedMs < 100
            ? '< 0.1 s'
            : '${(e.elapsedMs / 1000).toStringAsFixed(1)} s',
      if (!inBatch &&
          e.elapsedMs > 0 &&
          bytes != null &&
          e.result == HistoryResult.completed)
        tr('平均速度'): '${sizeLabel((bytes! * 1000 / e.elapsedMs).round())}/s',
      tr('保存位置'): ?folder,
    };
    // The dialog can outlive its lazy list row (filtering, new transfers).
    final entry = e;
    final displayName = title;
    final preview = _thumb(explicit: true);
    final item = widget.item;
    final photo = widget.motion;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
        title: Row(
          children: [
            Expanded(child: Text(item == null ? tr('传输详情') : tr('文件详情'))),
            IconButton(
              tooltip: tr('关闭'),
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  preview,
                  const SizedBox(width: 12),
                  Expanded(
                    child: SelectableText(
                      displayName,
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              if (item != null) ...[
                if (photo != null) MotionBadge(photo),
                if (item.sentMotion) SentMotionBadge(item),
              ] else if (entry.hasSentMotion)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: entry.completed == 1
                      ? SentMotionBadge(entry.files.single)
                      : MotionLabel(entry: entry),
                ),
              if (item == null && entry.incoming)
                ReceivedMotion(entry, explicit: true),
              const SizedBox(height: 16),
              for (final item in fields.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(
                          item.key,
                          style: TextStyle(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: Text(
                          item.value,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            color: item.key == tr('传输状态')
                                ? _tone(ctx, entry.result)
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('完成')),
            ),
          ),
        ],
      ),
    );
  }

  static Color _tone(BuildContext context, HistoryResult result) {
    final c = Theme.of(context).colorScheme;
    return switch (result) {
      HistoryResult.completed => c.primary,
      HistoryResult.failed || HistoryResult.partial => c.error,
      _ => c.onSurfaceVariant,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return _row(null, false);
    return ReceivedFileActions(
      path: path!,
      expectedName: title,
      expectedSize: file?.size,
      historyBuilder: _row,
    );
  }

  Widget _row(void Function(FileCommand)? run, bool openable) {
    final c = Theme.of(context).colorScheme;
    final mobile = _mobile;
    final active = !inBatch && e.total > 1 && e.files.isNotEmpty;
    final pick = widget.selected != null;
    final sent = file;
    final previewSent = sent != null && canPreviewSentMotion(sent);
    final open = defaultTargetPlatform == TargetPlatform.iOS
        ? FileCommand.preview
        : mobile || openable
        ? FileCommand.open
        : FileCommand.locate;
    Widget content(MotionPhoto? photo) {
      void primary() {
        if (photo != null) {
          showMotion(
            context,
            photo,
            size: bytes,
            share: mobile && run != null && photo.video == null
                ? () => run(FileCommand.share)
                : null,
          );
          return;
        }

        if (active) {
          _batch();
        } else if (previewSent) {
          showSentMotion(context, sent);
        } else if (run != null &&
            (inBatch || e.result == HistoryResult.completed)) {
          run(open);
        } else {
          _details();
        }
      }

      Future<void> menu(Offset point) async {
        final overlay =
            Overlay.of(context).context.findRenderObject()! as RenderBox;
        PopupMenuItem<VoidCallback> action(
          IconData icon,
          String text,
          VoidCallback fn, {
          bool danger = false,
        }) => PopupMenuItem(
          value: fn,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: danger ? c.error : c.onSurface),
              const SizedBox(width: 14),
              Flexible(
                child: Text(
                  text,
                  style: TextStyle(color: danger ? c.error : c.onSurface),
                ),
              ),
            ],
          ),
        );
        final selected = await showMenu<VoidCallback>(
          context: context,
          position: RelativeRect.fromRect(
            overlay.globalToLocal(point) & Size.zero,
            Offset.zero & overlay.size,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          color: c.surface,
          elevation: 5,
          items: [
            if (active) action(Icons.folder_open, tr('查看文件列表'), _batch),
            if (inBatch && photo != null)
              action(Icons.motion_photos_on_rounded, tr('预览和导出实况照片'), primary),
            if (previewSent)
              action(
                Icons.motion_photos_on_rounded,
                sent.hasMotionSource ? tr('预览实况原片') : tr('重新选择实况原片'),
                primary,
              ),
            if (run != null) ...[
              if (mobile || openable)
                action(
                  Icons.open_in_new,
                  inBatch && open == FileCommand.preview
                      ? tr('预览')
                      : tr('打开文件'),
                  () => run(open),
                ),
              if (mobile)
                action(
                  Icons.share_outlined,
                  tr('分享'),
                  () => run(FileCommand.share),
                ),
              if (mobile && e.incoming)
                action(
                  Icons.save_alt,
                  tr('另存为'),
                  () => run(FileCommand.export),
                ),
              if (inBatch && defaultTargetPlatform == TargetPlatform.iOS) ...[
                action(
                  Icons.folder_open,
                  tr('查看位置'),
                  () => run(FileCommand.locate),
                ),
                action(
                  Icons.copy_outlined,
                  tr('复制文件名'),
                  () => run(FileCommand.copy),
                ),
              ],
              if (!mobile)
                action(
                  Icons.folder_open,
                  tr('打开所在文件夹'),
                  () => run(FileCommand.locate),
                ),
              if (!mobile)
                action(
                  Icons.copy_outlined,
                  tr('复制路径'),
                  () => run(FileCommand.copy),
                ),
            ],
            if (source != null && widget.resend != null)
              action(Icons.send_outlined, tr('重新发送'), () async {
                if (await matchesReceivedFile(
                  source!,
                  expectedName: title,
                  expectedSize: file?.size,
                ).onError<FileSystemException>((_, _) => false)) {
                  if (mounted) widget.resend!(source!);
                } else if (mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(tr('原文件不可用'))));
                }
              }),
            action(Icons.info_outline, tr('查看详情'), _details),
            if (widget.trust != null)
              action(Icons.add_moderator_outlined, tr('信任此设备'), () async {
                await widget.trust!();
              }),
            if (widget.remove case final remove?) ...[
              const PopupMenuDivider(),
              action(Icons.delete_outline, tr('删除记录'), remove, danger: true),
            ],
          ],
        );
        if (mounted) selected?.call();
      }

      final size = bytes;
      final status = e.result == HistoryResult.completed || inBatch
          ? size == null
                ? null
                : sizeLabel(size)
          : e.resultLabel;
      final hasMotion =
          photo != null || (inBatch ? file!.sentMotion : e.hasSentMotion);
      return GestureDetector(
        onSecondaryTapUp: pick ? null : (d) => menu(d.globalPosition),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: mobile ? null : c.primary.withValues(alpha: .055),
          onTap: pick ? widget.toggle : primary,
          onDoubleTap: !pick && !mobile ? primary : null,
          child: Padding(
            padding: mobile
                ? const EdgeInsets.symmetric(vertical: 10)
                : const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: [
                if (pick)
                  Checkbox(
                    value: widget.selected,
                    onChanged: (_) => widget.toggle!(),
                  ),
                _thumb(),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Semantics(
                              container: true,
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                          if (hasMotion) ...[
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 112),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: MotionLabel(
                                  entry: inBatch ? null : e,
                                  hdr: inBatch && photo?.hdr == true,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (inBatch) ...[
                        if (status != null || e.incoming && path == null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              [
                                ?status,
                                if (e.incoming && path == null) tr('保存位置不可用'),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: c.onSurfaceVariant),
                            ),
                          ),
                      ] else ...[
                        const SizedBox(height: 4),
                        Semantics(
                          container: true,
                          identifier:
                              'transfer-${e.incoming ? "incoming" : "outgoing"}-${e.result.name}',
                          label: '${e.resultLabel} · ${_direction(e)}',
                          excludeSemantics: true,
                          child: DefaultTextStyle(
                            style: Theme.of(context).textTheme.bodySmall!
                                .copyWith(color: c.onSurfaceVariant),
                            child: Row(
                              children: [
                                Icon(
                                  e.incoming
                                      ? Icons.south_west
                                      : Icons.north_east,
                                  size: 16,
                                  color: c.primary,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    e.peer,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (status != null)
                                  Flexible(
                                    child: Text(
                                      ' · $status',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color:
                                            e.result == HistoryResult.completed
                                            ? null
                                            : _tone(context, e.result),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Builder(
                  builder: (ctx) {
                    void openMenu() {
                      final box = ctx.findRenderObject()! as RenderBox;
                      menu(
                        box.localToGlobal(box.size.bottomRight(Offset.zero)),
                      );
                    }

                    final time = Text(
                      clock,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    );
                    if (!mobile) {
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!inBatch) time,
                          if (!pick) ...[
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: tr('文件操作'),
                              onPressed: openMenu,
                              style: IconButton.styleFrom(
                                shape: const CircleBorder(),
                                foregroundColor: c.onSurfaceVariant,
                                hoverColor: c.primary.withValues(alpha: .09),
                                minimumSize: const Size.square(36),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(Icons.more_vert, size: 21),
                            ),
                          ],
                        ],
                      );
                    }
                    final trailing = ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (!pick) const Icon(Icons.more_vert, size: 21),
                          if (!inBatch) ...[const SizedBox(height: 4), time],
                        ],
                      ),
                    );
                    if (pick) return trailing;
                    return Semantics(
                      container: true,
                      button: true,
                      label: tr('文件操作'),
                      child: Tooltip(
                        excludeFromSemantics: true,
                        message: tr('文件操作'),
                        child: InkWell(onTap: openMenu, child: trailing),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (inBatch) return content(widget.motion);
    if (pick || !e.incoming || e.completed > 2) return content(null);
    return ReceivedMotion(
      e,
      directory: widget.directory,
      builder: (album) => content(album?.photos.singleOrNull),
    );
  }
}
