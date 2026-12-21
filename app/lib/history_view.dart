import 'package:flutter/material.dart';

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

  const _Scope(this.label, this.incoming, this.description);

  final String label;
  final bool? incoming;
  final String description;
}

/// The workspace owns [history] and supplies a bounded area when embedded.
class HistoryView extends StatefulWidget {
  const HistoryView({super.key, required this.history, this.embedded = false});

  final TransferHistory history;
  final bool embedded;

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
        title: Text('清空${scope.description}？'),
        content: const Text('只清除这台设备上的记录，不会删除原文件或收件箱里的文件。'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清空'),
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
            ok ? '已清空${scope.description}，文件仍保留。' : '未能清空记录，请稍后重试。',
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
                    _EntryCard(entry),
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
      appBar: AppBar(title: const Text('传输记录')),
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
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(
                widget.embedded ? '传输记录' : '本机记录',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: canClear ? _clear : null,
              icon: const Icon(Icons.delete_outline_rounded, size: 19),
              label: Text(_clearing ? '正在清空…' : '清空记录'),
            ),
          ],
        ),
        Text(
          '仅保存在这台设备上，收发各保留最近 ${TransferHistory.limitPerDirection} 条。',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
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
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LinearProgressIndicator(semanticsLabel: '正在读取传输记录'),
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
                  _scope == _Scope.all ? '还没有传输记录' : '还没有${_scope.description}',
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
        ? '今天'
        : DateUtils.isSameDay(yesterday, date)
        ? '昨天'
        : '${date.year}年${date.month}月${date.day}日';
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
    entry.incoming ? '来自 ${entry.peer}' : '发往 ${entry.peer}';

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry);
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
        '已完成 ${entry.completed}/${entry.total} 个',
      if (only?.size != null) sizeLabel(only!.size!),
      if (incoming && only != null && only.path == null) '保存位置不可用',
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
                    MaterialPageRoute(builder: (_) => _BatchView(entry)),
                  ),
                  icon: const Icon(
                    Icons.format_list_bulleted_rounded,
                    size: 20,
                  ),
                  label: Text('查看 ${entry.completed} 个文件'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BatchView extends StatelessWidget {
  const _BatchView(this.entry);
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(entry.incoming ? '已收文件' : '已发文件')),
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
                    '${_direction(entry)} · 已完成 ${entry.completed}/${entry.total} 个',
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
