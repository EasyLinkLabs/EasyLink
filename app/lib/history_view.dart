import 'dart:io';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';

import 'strings.dart';
import 'history.dart';
import 'inbox.dart';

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
    this.embedded = false,
    this.unified = false,
    this.directory,
  });

  final TransferHistory history;
  final Future<void> Function()? Function(HistoryEntry)? trustAction;
  final bool embedded, unified;
  final String? directory;

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  _Scope _scope = _Scope.all;
  bool _clearing = false;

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
                    _EntryCard(entry, compact: widget.unified),
                    if (widget.trustAction?.call(entry) case final action?)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () async {
                            await action();
                            if (mounted) setState(() {});
                          },
                          icon: const Icon(Icons.add_moderator_outlined),
                          label: Text(tr('信任此设备')),
                        ),
                      ),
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
        title: Text(tr(widget.unified ? '传输历史' : '传输记录')),
        actions: [
          if (widget.unified)
            PopupMenuButton<String>(
              tooltip: tr('历史选项'),
              icon: Icon(Icons.more_vert, semanticLabel: tr('历史选项')),
              onSelected: (key) async {
                if (key == 'clear') {
                  await _clear();
                  return;
                }
                try {
                  if (await launchUrl(Uri.directory(widget.directory!))) return;
                } catch (_) {}
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('无法打开文件夹，请复制路径后在文件管理器中查看。'))),
                  );
                }
              },
              itemBuilder: (_) => [
                if (!Platform.isAndroid &&
                    !Platform.isIOS &&
                    widget.directory != null)
                  PopupMenuItem(value: 'folder', child: Text(tr('打开保存目录'))),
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
                onSelected: _clearing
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

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry, {required this.compact});
  final bool compact;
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
    if (compact) {
      final subtitle = '${_direction(entry)} · ${entry.resultLabel} · $time';
      if (incoming && only?.path != null) {
        return ReceivedFileActions(
          path: only!.path!,
          expectedName: only.name,
          expectedSize: only.size,
          compactSubtitle: subtitle,
          identifier: 'transfer-incoming-${entry.result.name}',
        );
      }
      void showDetails() => Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => BatchView(entry)));
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          incoming ? Icons.south_west : Icons.north_east,
          color: tone,
        ),
        title: Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle),
        trailing: IconButton(
          icon: const Icon(Icons.more_vert),
          onPressed: showDetails,
        ),
        onTap: showDetails,
      );
    }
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
            SelectableText(entry.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              details.join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(entry.incoming ? tr('已收文件') : tr('已发文件'))),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: entry.completed + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    tr('{0} · 已完成 {1}/{2} 个', [
                      _direction(entry),
                      entry.completed,
                      entry.total,
                    ]),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                );
              }
              final file = entry.files[index - 1];
              return ReceivedFileTile(
                name: file.name,
                path: file.path,
                size: file.size,
                incoming: entry.incoming,
              );
            },
          ),
        ),
      ),
    ),
  );
}
